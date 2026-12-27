// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// [VOICE_CHAT] builtin/voice/api.h says what this is.
#include "voice/api.h"
#include "accounts/api.h"
#include "network/api.h"
#include "storage/api.h"
#include "core/log.h"
#include "core/json.h"
#include "interface/event.h"
#include "interface/os.h"
#include <cmath>
#include <map>
#include <set>
#define MODULE "voice"

using interface::Event;
using json::jstr;

namespace voice {

static const size_t FRAME_BYTES = 327; // codec 1's
static const int64_t TALK_US = 300000; // talking: a frame this recent
// A frame for a listener with this much waiting for them is dropped: past
// it a frame would be heard late (at 64 kbit/s a second is 8 KB)
static const size_t MAX_PENDING = 32 * 1024;
// A speaker's frames: 25 a second, a burst of 10 over that
static const double RATE = 30, BURST = 10;
static const int64_t STATS_US = 10000000;

struct Module: public interface::Module, public Interface
{
	interface::Server *m_server;
	storage::Save *m_save = nullptr;
	storage::Store *m_store = nullptr;
	std::map<size_t, Place> m_places;
	// Whether a peer plays what it is sent (voice:hello)
	std::map<size_t, bool> m_listen;
	std::set<size_t> m_started;
	std::map<size_t, ss_> m_state_sent;
	// Each listener's own mutes, by speaker
	std::map<size_t, std::set<size_t>> m_mutes;
	std::set<ss_> m_muted;
	// Each speaker's last frame, and whom voice:who told they talk
	std::map<size_t, int64_t> m_last;
	std::map<size_t, std::set<size_t>> m_told;
	std::map<size_t, std::pair<double, int64_t>> m_bucket;
	// The counts since the last stats line
	struct Stats {
		int64_t since = 0, in = 0, in_bytes = 0, out = 0, out_bytes = 0,
				muted = 0, slow = 0, rate = 0, bad = 0, cpu_us = 0;
		std::set<size_t> talkers, listeners;
	} m_stats;

	Module(interface::Server *server):
		interface::Module(MODULE), m_server(server)
	{}

	~Module()
	{
		if(m_save)
			storage::access(m_server, [&](storage::Interface *i){
				i->close(m_save);
			});
	}

	void init()
	{
		m_server->sub_event(this, Event::t("core:start"));
		m_server->sub_event(this, Event::t("core:tick"));
		m_server->sub_event(this, Event::t("network:client_disconnected"));
		m_server->sub_event(this, Event::t("accounts:privs"));
		m_server->sub_event(this, Event::t("accounts:guest_gone"));
		for(const char *n : {"hello", "up", "mute", "admin_mute"})
			m_server->sub_event(this, Event::t(
					ss_("network:packet_received/voice:")+n));
	}

	void event(const Event::Type &type, const Event::Private *p)
	{
		EVENT_VOIDN("core:start", on_start)
		EVENT_VOIDN("core:tick", on_tick)
		EVENT_TYPEN("network:client_disconnected", on_disconnected,
				network::OldClient)
		// A level changed (a moderator made or unmade): asked again
		EVENT_TYPEN("accounts:privs", on_privs, accounts::Login)
		EVENT_TYPEN("accounts:guest_gone", on_guest_gone, accounts::Login)
		static const ss_ PREFIX = "network:packet_received/voice:";
		for(const char *n : {"hello", "up", "mute", "admin_mute"}){
			if(type == Event::t(PREFIX+n)){
				on_packet(n, *dynamic_cast<const network::Packet*>(p));
				return;
			}
		}
	}

	void* get_interface()
	{
		return dynamic_cast<Interface*>(this);
	}

	void on_start()
	{
		storage::access(m_server, [&](storage::Interface *i){
			m_save = i->open("_voice");
			if(!m_save)
				m_save = i->create("_voice");
		});
		if(!m_save){
			log_e(MODULE, "The save _voice cannot be opened");
			return;
		}
		m_store = m_save->store("voice");
		for(const ss_ &key : m_store->list("mute/"))
			m_muted.insert(key.substr(5));
	}

	void send(size_t peer, const ss_ &name, const ss_ &data)
	{
		network::send(m_server, peer, name, data);
	}

	// Asked at a hello and as their name changes (a login), kept: the
	// places come ten times a second
	std::map<size_t, std::pair<ss_, bool>> m_moderator;
	bool moderator(size_t peer)
	{
		const ss_ name = m_places.count(peer) ? m_places[peer].name : "";
		auto it = m_moderator.find(peer);
		if(it != m_moderator.end() && it->second.first == name)
			return it->second.second;
		bool m = false;
		accounts::access(m_server, [&](accounts::Interface *a){
			m = a->is_local(peer) ||
					a->level(a->name_of(peer)) >= accounts::LV_MODERATOR;
		});
		m_moderator[peer] = std::make_pair(name, m);
		return m;
	}

	// voice:state to a placed peer, when it changed
	void send_state(size_t peer)
	{
		auto it = m_places.find(peer);
		if(it == m_places.end())
			return;
		const Place &p = it->second;
		json::Value s = json::object();
		s.set("on", p.on);
		s.set("channel", p.channel);
		s.set("range", p.range);
		s.set("muted", m_muted.count(p.name) != 0);
		s.set("moderator", moderator(peer));
		const ss_ text = s.stringify();
		if(m_state_sent[peer] == text)
			return;
		m_state_sent[peer] = text;
		send(peer, "voice:state", text);
	}

	// Interface

	void set_places(const sv_<Place> &places)
	{
		// Those gone left out: on_disconnected() may have been before Kit's
		// own hears of it
		std::set<size_t> here;
		network::access(m_server, [&](network::Interface *i){
			for(const Place &p : places)
				if(p.peer && i->has_peer(p.peer))
					here.insert(p.peer);
		});
		for(const Place &p : places){
			if(!here.count(p.peer))
				continue;
			m_places[p.peer] = p;
			if(p.on && m_started.insert(p.peer).second)
				send(p.peer, "core:run_script",
						"require(\"buildat/module/voice\")");
			send_state(p.peer);
		}
	}

	void remove(size_t peer)
	{
		stop_talk(peer);
		m_places.erase(peer);
		m_state_sent.erase(peer);
		for(auto &t : m_told)
			t.second.erase(peer);
	}

	sv_<ss_> talking()
	{
		sv_<ss_> out;
		for(auto &l : m_last){
			auto it = m_places.find(l.first);
			if(it != m_places.end())
				out.push_back(it->second.name);
		}
		return out;
	}

	void set_muted(const ss_ &name, bool muted)
	{
		if(name.empty() || !m_store || (m_muted.count(name) != 0) == muted)
			return;
		if(muted){
			m_muted.insert(name);
			m_store->set("mute/"+name, "1");
		} else {
			m_muted.erase(name);
			m_store->remove("mute/"+name);
		}
		for(auto &p : m_places)
			if(p.second.name == name){
				if(muted)
					stop_talk(p.first);
				send_state(p.first);
			}
	}

	bool is_muted(const ss_ &name)
	{
		return m_muted.count(name) != 0;
	}

	// Events

	void on_disconnected(const network::OldClient &old)
	{
		const size_t peer = old.info.id;
		remove(peer);
		m_listen.erase(peer);
		m_started.erase(peer);
		m_moderator.erase(peer);
		m_mutes.erase(peer);
		for(auto &m : m_mutes)
			m.second.erase(peer);
		m_bucket.erase(peer);
		m_told.erase(peer);
	}

	// The name is free for another now ([KIT_INVITE_LINK])
	void on_guest_gone(const accounts::Login &guest)
	{
		set_muted(guest.name, false);
	}

	void on_privs(const accounts::Login &login)
	{
		m_moderator.erase(login.peer);
		send_state(login.peer);
	}

	// Speaker `peer` stopped: told to those told it began
	void stop_talk(size_t peer)
	{
		if(!m_last.erase(peer))
			return;
		auto it = m_told.find(peer);
		if(it == m_told.end())
			return;
		json::Value w = json::object();
		w.set("peer", (int64_t)peer);
		w.set("name", m_places.count(peer) ? m_places[peer].name : "");
		w.set("talking", false);
		const ss_ text = w.stringify();
		for(size_t l : it->second)
			send(l, "voice:who", text);
		m_told.erase(it);
	}

	void on_tick()
	{
		const int64_t now = interface::os::time_us();
		sv_<size_t> quiet;
		for(auto &l : m_last)
			if(now - l.second > TALK_US)
				quiet.push_back(l.first);
		for(size_t p : quiet)
			stop_talk(p);
		Stats &s = m_stats;
		if(!s.since)
			s.since = now;
		if(now - s.since < STATS_US)
			return;
		if(s.in || s.bad || s.rate){
			const double secs = (now - s.since) / 1e6;
			// Per talker while talking: a frame is 40 ms of it
			log_i(MODULE, "voice: %.0f s: %zu talking, %lld frames in (%.1f "
					"kbit/s; %.1f kbit/s a talker while talking), %lld out to %zu "
					"listeners (%.1f kbit/s); dropped %lld muted, %lld slow, %lld "
					"over the rate, %lld malformed; %.2f ms CPU",
					secs, s.talkers.size(), (long long)s.in,
					s.in_bytes * 8 / 1000.0 / secs,
					s.in ? s.in_bytes * 8 / 1000.0 / (s.in * 0.04) : 0.0,
					(long long)s.out, s.listeners.size(),
					s.out_bytes * 8 / 1000.0 / secs, (long long)s.muted,
					(long long)s.slow, (long long)s.rate, (long long)s.bad,
					s.cpu_us / 1000.0);
		}
		s = Stats();
		s.since = now;
	}

	// The gain (0: not heard) and pan of `sp`'s voice for `l`
	static double hear(const Place &sp, const Place &l, double *pan)
	{
		*pan = 0;
		if(sp.channel == "global")
			return 1;
		if(sp.channel == "team" && !sp.team.empty())
			return l.team == sp.team ? 1 : 0;
		const double dx = sp.pos[0] - l.pos[0], dy = sp.pos[1] - l.pos[1],
				dz = sp.pos[2] - l.pos[2];
		const double d = std::sqrt(dx * dx + dy * dy + dz * dz);
		if(d >= sp.range)
			return 0;
		const double near = sp.range / 4;
		// simplified: no occlusion (walls between are not heard through
		// less); a ray through the voxels per pair is the upgrade
		const double g = d <= near ? 1 : (sp.range - d) / (sp.range - near);
		const double flat = std::sqrt(dx * dx + dz * dz);
		if(flat > 0.01){
			const double y = l.yaw * 3.14159265358979323846 / 180;
			*pan = (dx * std::cos(y) - dz * std::sin(y)) / flat;
		}
		return g;
	}

	void on_packet(const ss_ &what, const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		if(what == "up"){
			const int64_t t0 = interface::os::time_us();
			up(peer, packet.data);
			m_stats.cpu_us += interface::os::time_us() - t0;
			return;
		}
		const json::Value q = json::load_string(packet.data.c_str());
		if(what == "hello"){
			m_listen[peer] = q.get("listen").is_true();
			m_moderator.erase(peer);
			m_state_sent.erase(peer);
			send_state(peer);
		} else if(what == "mute"){
			const json::Value &sp = q.get("peer");
			if(!sp.is_integer())
				return;
			std::set<size_t> &m = m_mutes[peer];
			if(q.get("mute").is_true()){
				// (at most the room's speakers: a bound on the set)
				if(m.size() < 1000)
					m.insert((size_t)sp.as_integer());
			} else
				m.erase((size_t)sp.as_integer());
		} else if(what == "admin_mute"){
			const ss_ who = jstr(q, "name");
			const auto me = m_places.find(peer);
			// At most 64 bytes, a name voice:who shows (the client's cut),
			// before it goes into the save
			if(!moderator(peer) || who.empty() || who.size() > 64 ||
					(me != m_places.end() && me->second.name == who) ||
					accounts::level(m_server, who) >= accounts::LV_MODERATOR)
				return;
			const bool mute = q.get("mute").is_true();
			log_i(MODULE, "voice: %s %s %s", me != m_places.end() ?
					cs(me->second.name) : "a moderator",
					mute ? "mutes" : "unmutes", cs(who));
			set_muted(who, mute);
		}
	}

	void up(size_t peer, const ss_ &data)
	{
		Stats &s = m_stats;
		auto pi = m_places.find(peer);
		if(data.size() != FRAME_BYTES || (uint8_t)data[0] != 1 ||
				pi == m_places.end() || !pi->second.on ||
				pi->second.room.empty()){
			s.bad++;
			return;
		}
		const Place &sp = pi->second;
		if(m_muted.count(sp.name)){
			s.muted++;
			return;
		}
		const int64_t now = interface::os::time_us();
		auto &b = m_bucket[peer];
		b.first = std::max(0.0, b.first - (now - b.second) / 1e6 * RATE);
		b.second = now;
		if(b.first + 1 > BURST){
			s.rate++;
			return;
		}
		b.first += 1;
		s.in++;
		s.in_bytes += data.size();
		s.talkers.insert(peer);
		m_last[peer] = now;
		std::set<size_t> &told = m_told[peer];
		ss_ pkt(6, '\0');
		pkt[0] = (char)(peer & 0xff);
		pkt[1] = (char)((peer >> 8) & 0xff);
		pkt[2] = (char)((peer >> 16) & 0xff);
		pkt[3] = (char)((peer >> 24) & 0xff);
		pkt += data;
		json::Value w = json::object();
		w.set("peer", (int64_t)peer);
		w.set("name", sp.name);
		w.set("talking", true);
		const ss_ who = w.stringify();
		network::access(m_server, [&](network::Interface *net){
			for(auto &lp : m_places){
				const size_t l = lp.first;
				const Place &lis = lp.second;
				if(l == peer || lis.room != sp.room || !lis.on ||
						!m_listen[l] || (m_mutes.count(l) &&
						m_mutes[l].count(peer)))
					continue;
				double pan;
				const double g = hear(sp, lis, &pan);
				if(g <= 0)
					continue;
				if(net->pending_bytes(l) > MAX_PENDING){
					s.slow++;
					continue;
				}
				if(told.insert(l).second)
					net->send(l, "voice:who", who);
				pkt[4] = (char)std::min(255.0, std::floor(g * 128 + 0.5));
				pkt[5] = (char)(int8_t)std::floor(pan * 127 + 0.5);
				net->send(l, "voice:down", pkt);
				s.out++;
				s.out_bytes += pkt.size();
				s.listeners.insert(l);
			}
		});
	}
};

extern "C" {
	BUILDAT_EXPORT void* createModule_voice(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
