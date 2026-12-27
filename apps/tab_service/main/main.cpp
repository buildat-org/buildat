// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// **The introduction service of games in a browser's tab** ([TAB_HOST],
// doc/tab_service.txt). A tab cannot listen, so its friends reach it by
// WebRTC, and somebody has to pass the first messages: a host's page keeps
// a WebSocket open here under the hash of its secret token, a guest's page
// asks for that game, and this passes sealed boxes between the two. It
// never sees a game, a name or the key of a box.
//
//   WebSocket /v1/tab     hosts and guests: one JSON object a message
//   GET  /v1/health       whether it is up, and the relay's state
//   GET  /v1/stats        counts, with the stats_key
//   POST /v1/relay/usage  what the relay carried, from the helper beside
//                         it, with the relay_key; answers whom to cut
//   GET  /                a page saying what this is and whom to write to
//
// /v1/agent/ and the ops agent, agent_answer and agent_end are kept for an
// agent's way into a game; until then they are 404 and bad_message, as
// anything unknown is.
//
// Everything is in memory and bounded: a host registers again after a
// restart. On disk (<user>/apps/tab_service/) are the settings, the relay's
// totals, a line of counts a day and the log of the last log_days.
//
// The times go by the game's clock, which a check runs faster than the
// wall's; the rates and dates by the calendar.
#include "core/log.h"
#include "core/json.h"
#include "interface/module.h"
#include "interface/server.h"
#include "interface/server_config.h"
#include "interface/event.h"
#include "interface/bignum.h"
#include "interface/fs.h"
#include "interface/os.h"
#include "interface/sha1.h"
#include "interface/sha256.h"
#include "interface/web_brand.h"
#include "network/api.h"
#include <algorithm>
#include <ctime>
#include <fstream>
#include <set>
#include <sstream>
#define MODULE "main"

using interface::Event;
using json::jint;
using json::jstr;
using network::PeerId;

namespace tab_service {

static const int64_t S = 1000000;
static const size_t MAX_MESSAGE = 16 * 1024;
static const size_t MAX_BOX = 512; // a knock's and an accept's
static const size_t MAX_SIGNAL_BOX = 12 * 1024;
static const int MAX_SIGNALS = 40; // each side of an attempt
static const size_t MAX_SIGNAL_BYTES = 48 * 1024;
// In 10 s: the signals of 8 guests at once and the rest
static const int MAX_HOST_MESSAGES = 400;
static const int MAX_GUEST_MESSAGES = 60; // in all
static const size_t MAX_UNSENT = 256 * 1024;
static const int64_t FIRST_MESSAGE_US = 10 * S;
static const int64_t GUEST_US = 60 * S;
static const int64_t ANSWER_US = 15 * S;
static const int64_t CONNECT_US = 30 * S;
static const int64_t PING_US = 25 * S;
static const int64_t SILENCE_US = 75 * S;
// The relay without a good report of its helper's, which caps it; and the
// first one after the start
static const int64_t REPORT_US = 180 * S;
static const int64_t FIRST_REPORT_US = 30 * S;
// Of the 900 the network module takes: hosts, everybody else, and the rest
// for HTTP and those just refused
static const size_t MAX_GAMES = 400;
static const size_t MAX_OTHERS = 450;
// A day's log: no more is written
static const int64_t MAX_LOG_BYTES = 64 * 1024 * 1024;
// Games and addresses whose relayed bytes are counted in one day
static const size_t MAX_COUNTED = 50000;

static const char *BASE32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
static const char *BASE64 =
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static const char *BASE64URL =
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

// Bytes as characters of `bits` bits each, the last filled up with zeros
static ss_ in_base(const ss_ &in, int bits, const char *alphabet)
{
	unsigned acc = 0;
	int n = 0;
	ss_ out;
	for(unsigned char c : in){
		acc = acc << 8 | c;
		for(n += 8; n >= bits; n -= bits)
			out += alphabet[acc >> (n - bits) & ((1u << bits) - 1)];
	}
	if(n > 0)
		out += alphabet[acc << (bits - n) & ((1u << bits) - 1)];
	return out;
}

// 1 to max characters, all of the alphabet
static bool made_of(const ss_ &s, const char *alphabet, size_t max)
{
	return !s.empty() && s.size() <= max &&
			s.find_first_not_of(alphabet) == ss_::npos;
}

// An IPv6 address's /48, which one customer may have all 65536 /64s of; an
// IPv4 address as it is, so that the caps by it change nothing for one
static ss_ network_of(const ss_ &a)
{
	return network::address_key(a) == a ? a : network::address_bin(a, 3);
}

static bool is_game(const ss_ &s)
{
	return s.size() == 26 && made_of(s, BASE32, 26);
}

static ss_ hmac_sha1(ss_ key, const ss_ &msg)
{
	if(key.size() > 64)
		key = interface::sha1::calculate(key);
	key.resize(64, '\0');
	ss_ in = key, out = key;
	for(size_t i = 0; i < 64; i++){
		in[i] ^= 0x36;
		out[i] ^= 0x5c;
	}
	return interface::sha1::calculate(out+interface::sha1::calculate(in+msg));
}

static int64_t now_us(){ return interface::os::game_us(); }
static int64_t wall_s(){ return interface::os::wall_us() / S; }
static ss_ date(int64_t t, const char *format)
{
	const struct tm tm = interface::os::utc_tm(t);
	char buf[32];
	strftime(buf, sizeof buf, format, &tm);
	return buf;
}

// The settings that are numbers, with their defaults: settings.json's keys
static const sm_<ss_, int64_t> CAPS = {
	{"games", MAX_GAMES},
	{"games_per_address", 10},
	{"games_per_network", 40},
	{"registrations_per_address_hour", 60},
	{"joins_per_game", 8},
	{"joins_per_game_minute", 30},
	{"joins_per_address_minute", 20},
	{"connections_per_address", 32},
	{"connections_per_network", 100},
	{"relay_game_mb_day", 2048},
	{"relay_address_mb_day", 4096},
	{"relay_network_mb_day", 8192},
	{"relay_mb_day", 40 * 1024},
	{"relay_mb_month", 1024 * 1024},
	{"relay_credential_hours", 6},
	{"relay_offers_per_address_hour", 60},
	{"relay_offers_per_network_hour", 120},
	{"log_days", 7},
};

// What a client that does not know a code can show
static ss_ text_of(const ss_ &code)
{
	static const sm_<ss_, ss_> texts = {
		{"bad_message", "The service did not understand this page. "
				"Reload it."},
		{"old_version", "Reload the page to update."},
		{"bad_token", "This is not a host's token."},
		{"replaced", "This game was opened in another tab."},
		{"no_host", "The host's game is not open right now. Trying again..."},
		{"refused", "The host's game takes nobody more now."},
		{"no_answer", "This link does not work any more, or the host's tab "
				"is asleep. Ask for a new link."},
		{"timeout", "The two browsers could not connect."},
		{"busy", "The service that connects friends is full right now. "
				"Try again later."},
		{"too_many_games", "Too many games are hosted from your network "
				"right now."},
		{"busy_game", "Many are joining this game right now. "
				"Trying again..."},
		{"slow_down", "Too many tries from your network. Wait a moment."},
	};
	auto it = texts.find(code);
	return it == texts.end() ? code : it->second;
}

// One WebSocket
struct Conn
{
	enum Kind { NEW, HOST, GUEST };
	Kind kind = NEW;
	// As it came, and as the limits count it: address_key(), network_of()
	ss_ address, key, net;
	int64_t opened_us = 0, heard_us = 0, pinged_us = 0;
	bool spoken = false; // has asked for something
	int messages = 0;
	int64_t window_us = 0; // a host's messages are counted from here
	bool behind = false; // MAX_UNSENT waits for it
	ss_ game; // a host's, or the one a guest last asked for
	ss_ conn; // a guest's attempt, which may have ended
};

// A guest's attempt. One whose host is not there waits for it, whether or
// not there has ever been one: a guest is told the same in either case.
struct Attempt
{
	ss_ game, box;
	PeerId guest = 0; // 0: gone after the accept, as one that got in does
	ss_ key; // the guest's address
	ss_ address;
	enum State { WAITING, KNOCKED, ACCEPTED };
	State state = WAITING;
	int64_t since_us = 0; // in the state
	// KNOCKED: the host has said something since, so it is awake; and the
	// guest knows that it is not
	bool heard = false, told = false;
	int signals[2] = {0, 0}; // from the host, from the guest
	size_t signal_bytes[2] = {0, 0};
};

struct Module: public interface::Module
{
	interface::Server *m_server;
	ss_ m_dir;

	ss_ m_settings_text = "?"; // as last read
	int64_t m_settings_next_us = 0;
	json::Value m_settings = json::object();
	sm_<ss_, int64_t> m_caps = CAPS;
	ss_ m_relay = "on"; // "drain": no new credentials; "off": and cut
	sv_<ss_> m_stun, m_turn; // URLs

	sm_<PeerId, Conn> m_conns;
	sm_<ss_, PeerId> m_games; // by the game's id, its host's connection
	// What guests' addresses are made tags with, new at each start
	const ss_ m_tag_key = interface::bignum::random_bytes(32);
	sm_<ss_, Attempt> m_attempts; // by conn
	network::RateTable m_rates;

	// The day's counts, by name; what of them is relayed is kept on disk
	int64_t m_day = 0;
	ss_ m_month;
	sm_<ss_, int64_t> m_counts;
	int64_t m_relay_day = 0, m_relay_month = 0; // bytes
	struct Used { ss_ key, net; int64_t bytes = 0, offered_s = 0; };
	sm_<ss_, Used> m_used; // by game, today
	sm_<ss_, int64_t> m_used_from; // by the host's address and network, today
	int64_t m_start_us = 0;
	int64_t m_report_us = 0; // the last good one
	bool m_unreported = false; // as last logged
	ss_ m_report; // the last one counted
	std::ofstream m_log; // the day's
	int64_t m_failed_s = 0; // when a failed event was last logged

	Module(interface::Server *server):
		interface::Module(MODULE),
		m_server(server)
	{}

	void init()
	{
		m_server->sub_event(this, Event::t("core:start"));
		m_server->sub_event(this, Event::t("core:tick"));
		m_server->sub_event(this, Event::t("core:shutdown"));
		m_server->sub_event(this, Event::t("network:ws_open"));
		m_server->sub_event(this, Event::t("network:ws_message"));
		m_server->sub_event(this, Event::t("network:ws_closed"));
		m_server->sub_event(this, Event::t("network:http_request"));
	}

	void event(const Event::Type &type, const Event::Private *p)
	{
		EVENT_VOIDN("core:start", on_start)
		EVENT_VOIDN("core:tick", on_tick)
		EVENT_VOIDN("core:shutdown", write_day)
		// What anybody sends: the server shuts down on what gets past here
		try {
			EVENT_TYPEN("network:ws_open", on_open, network::HttpRequest)
			EVENT_TYPEN("network:ws_message", on_message, network::Packet)
			EVENT_TYPEN("network:ws_closed", on_closed, network::OldClient)
			EVENT_TYPEN("network:http_request", on_http, network::HttpRequest)
		} catch(std::exception &e){
			if(wall_s() - m_failed_s >= 60){
				m_failed_s = wall_s();
				log_w(MODULE, "A connection's event failed: %s", e.what());
			}
		}
	}

	void on_start()
	{
		m_dir = m_server->get_config().get<ss_>("user_path")+"/apps/"+
				m_server->get_app_id();
		interface::fs::create_directories(m_dir);
		network::access(m_server, [&](network::Interface *i){
			i->claim_http_path("/");
			i->claim_http_path("/v1/");
			i->set_page_title("Tab service", false);
		});
		m_start_us = now_us();
		m_day = wall_s() / 86400;
		m_month = date(wall_s(), "%Y-%m");
		const ss_ path = m_dir+"/relay.json";
		const json::Value v = json::load_file(path.c_str());
		if(!v.is_object() && std::ifstream(path).good()){
			interface::fs::rename(path, path+".broken");
			log_w(MODULE, "%s cannot be read: the relay's day and month begin "
					"from 0. The file is kept as relay.json.broken; to have "
					"its counts back, stop the server and put it right",
					cs(path));
		}
		if(v.is_object() && jint(v, "day") == m_day)
			m_relay_day = std::max((int64_t)0, jint(v, "day_bytes"));
		if(v.is_object() && jstr(v, "month") == m_month)
			m_relay_month = std::max((int64_t)0, jint(v, "month_bytes"));
		if(v.is_object())
			m_report = jstr(v, "report");
		read_settings();
	}

	// ------------------------------------------------------------------
	// Settings, read again when they change

	void read_settings()
	{
		const ss_ path = m_dir+"/settings.json";
		ss_ text;
		{
			std::ifstream f(path);
			std::ostringstream os;
			os<<f.rdbuf();
			text = os.str();
		}
		if(text == m_settings_text)
			return;
		const bool first = m_settings_text == "?";
		m_settings_text = text;
		if(text.empty() && !first){
			log_w(MODULE, "%s is empty or gone: the settings before it stay",
					cs(path));
			return;
		}
		json::json_error_t e;
		json::Value s = json::load_string(text.empty() ? "{}" : text.c_str(),
				&e);
		if(!s.is_object()){
			log_w(MODULE, "%s: not a JSON object (line %i: %s): %s", cs(path),
					e.line, e.text, first ? "every setting has its default, "
					"and there is no relay" : "the settings before it stay");
			if(!first)
				return;
			s = json::object();
		}
		m_settings = s;
		for(auto &c : CAPS){
			const json::Value &given = s.get(c.first);
			if(!given.is_undefined() && !given.is_number())
				log_w(MODULE, "%s is not a number: taken as %lld",
						cs(c.first), (long long)c.second);
			const int64_t v = jint(s, c.first.c_str(), c.second);
			// 1 << 40 MB in bytes is still an int64
			m_caps[c.first] = std::min(std::max(v, (int64_t)0),
					c.first == "games" ? (int64_t)MAX_GAMES :
					c.first == "log_days" ? (int64_t)10000 :
					(int64_t)1 << 40);
		}
		const json::Value &relay = s.get("relay");
		m_relay = relay.is_undefined() ? ss_("on") : jstr(s, "relay");
		if(m_relay != "on" && m_relay != "drain" && m_relay != "off"){
			log_w(MODULE, "relay is \"on\", \"drain\" or \"off\", not %s: "
					"taken as off", cs(relay.stringify()));
			m_relay = "off";
		}
		m_stun.clear();
		m_turn.clear();
		for(const ss_ &u : strings("relay_urls")){
			if(u.compare(0, 5, "stun:") == 0)
				m_stun.push_back(u);
			else if(u.compare(0, 5, "turn:") == 0 ||
					u.compare(0, 6, "turns:") == 0)
				m_turn.push_back(u);
			else
				log_w(MODULE, "relay_urls: %s is not stun:, turn: or turns:",
						cs(u));
		}
		if(m_stun.size() + m_turn.size() > 4)
			log_w(MODULE, "relay_urls: a page takes 4 at most");
		if(jstr(s, "relay_secret").size() < 16)
			m_turn.clear();
		for(const char *k : {"stats_key", "relay_key", "relay_secret"}){
			const size_t n = jstr(s, k).size();
			if(n > 0 && n < 16)
				log_w(MODULE, "%s is shorter than 16 characters: not used", k);
		}
		if(!m_turn.empty() && s.get("relay_key").is_undefined())
			log_w(MODULE, "There is no relay_key: nothing counts or caps what "
					"the relay carries");
		const sv_<ss_> origins = strings("origins");
		network::access(m_server, [&](network::Interface *i){
			i->set_ws_origins("tab_service", origins);
			// Every path, so that nothing here is a game's WebSocket
			i->claim_ws_path("/", MAX_MESSAGE,
					std::max((int64_t)1, cap("connections_per_address")));
		});
		log_i(MODULE, "Settings: %zu origins, %i games at most, relay %s",
				origins.size(), (int)cap("games"),
				m_turn.empty() ? "none" : cs(m_relay));
		open_log();
	}

	int64_t cap(const char *name){ return m_caps[name]; }

	sv_<ss_> strings(const char *key)
	{
		sv_<ss_> r;
		const json::Value &l = m_settings.get(key);
		for(unsigned i = 0; l.is_array() && i < l.size(); i++)
			if(l.at(i).is_string())
				r.push_back(l.at(i).as_string());
		return r;
	}

	// Whether a request has the key of that setting: "Authorization: Bearer
	// <key>". By hashes, so that the time says nothing of the key
	bool has_key(const network::HttpRequest &r, const char *setting)
	{
		const ss_ key = jstr(m_settings, setting);
		return key.size() >= 16 &&
				interface::sha256::calculate(r.header("authorization")) ==
				interface::sha256::calculate("Bearer "+key);
	}

	// ------------------------------------------------------------------
	// Sending and ending

	void send(PeerId peer, const json::Value &v)
	{
		size_t unsent = 0;
		network::access(m_server, [&](network::Interface *i){
			i->ws_send(peer, v.stringify());
			unsent = i->pending_bytes(peer);
		});
		auto it = m_conns.find(peer);
		if(it != m_conns.end() && unsent > MAX_UNSENT)
			it->second.behind = true;
	}

	static json::Value op(const char *name)
	{
		json::Value v = json::object();
		v.set("op", name);
		return v;
	}

	// retry: seconds, 0 for none; conn: the attempt a host is told of
	void error(PeerId peer, const ss_ &code, int64_t retry = 0,
			const ss_ &conn = "", const ss_ &why = "")
	{
		m_counts[code]++;
		json::Value v = op("error");
		v.set("code", code);
		v.set("text", text_of(code));
		if(retry > 0)
			v.set("retry", retry);
		if(!conn.empty())
			v.set("conn", conn);
		if(!why.empty())
			v.set("why", why);
		send(peer, v);
	}

	// The error, and the connection closed after it
	void fatal(PeerId peer, const ss_ &code, const ss_ &why = "")
	{
		error(peer, code, 0, "", why);
		drop(peer, code);
	}

	// how: what the log and the close frame say
	void drop(PeerId peer, const ss_ &how)
	{
		gone(peer, how);
		network::access(m_server, [&](network::Interface *i){
			i->ws_close(peer, how);
		});
	}

	// **The log**, a file a day and its own because it has addresses, which
	// go after log_days (0: no log). It has the first six characters of a
	// game's id and how a thing ended: never a token, a box, a credential
	// or a whole id
	void open_log()
	{
		m_log.close();
		const ss_ dir = m_dir+"/log";
		const ss_ last = date((m_day - cap("log_days")) * 86400,
				"%Y-%m-%d.txt");
		for(const interface::fs::Node &n : interface::fs::list_directory(dir))
			if(!n.is_directory && n.name <= last)
				interface::fs::remove_all(dir+"/"+n.name);
		if(cap("log_days") == 0)
			return;
		interface::fs::create_directories(dir);
		m_log.clear();
		m_log.open(dir+"/"+date(m_day * 86400, "%Y-%m-%d.txt"),
				std::ios::app);
		if(!m_log.good())
			log_w(MODULE, "Could not write to %s", cs(dir));
	}

	void log_end(const char *what, const ss_ &game, const ss_ &address,
			const ss_ &how)
	{
		if(m_log.is_open() && m_log.tellp() < MAX_LOG_BYTES)
			m_log<<date(wall_s(), "%H:%M:%S")<<" "<<what<<" "<<
					game.substr(0, 6)<<" "<<address<<" "<<how<<std::endl;
	}

	void end_attempt(const ss_ &conn, const ss_ &how)
	{
		auto it = m_attempts.find(conn);
		if(it == m_attempts.end())
			return;
		log_end("join", it->second.game, it->second.address, how);
		m_attempts.erase(it);
	}

	// A connection that is no more: its game's guests wait for the host to
	// come back, and its attempt ends
	void gone(PeerId peer, const ss_ &how)
	{
		auto it = m_conns.find(peer);
		if(it == m_conns.end())
			return;
		const Conn c = it->second;
		m_conns.erase(it);
		if(c.kind == Conn::HOST){
			log_end("host", c.game, c.address, how);
			auto g = m_games.find(c.game);
			// Not when another connection has taken the game over
			if(g == m_games.end() || g->second != peer)
				return;
			m_games.erase(g);
			for(auto &a : m_attempts){
				if(a.second.game != c.game ||
						a.second.state != Attempt::KNOCKED)
					continue;
				a.second.state = Attempt::WAITING;
				tell_no_host(a.second);
			}
			return;
		}
		auto a = m_attempts.find(c.conn);
		if(a == m_attempts.end())
			return;
		// A guest leaves when its data channel opens; the host says done
		if(a->second.state == Attempt::ACCEPTED && how == "closed")
			a->second.guest = 0;
		else
			end_attempt(c.conn, how);
	}

	// The guest stays connected: it is let in when the host comes, and
	// asks again after `retry` if its connection ends before
	void tell_no_host(Attempt &a)
	{
		if(!a.told)
			error(a.guest, "no_host", 5);
		a.told = true;
	}

	// ------------------------------------------------------------------
	// Connections

	void on_open(const network::HttpRequest &r)
	{
		const sv_<ss_> origins = strings("origins");
		const char *why = r.path != "/v1/tab" ? "not here" :
				!r.origin.empty() && std::find(origins.begin(), origins.end(),
				r.origin) == origins.end() ? "origin" : nullptr;
		const ss_ net = network_of(r.address);
		int64_t mine = 0;
		for(auto &c : m_conns)
			mine += c.second.kind != Conn::HOST && c.second.net == net;
		if(!why && mine >= cap("connections_per_network"))
			why = "busy";
		if(!why && m_conns.size() - m_games.size() >= MAX_OTHERS){
			// **Silent ones give way**: the oldest that has asked for
			// nothing in its first second
			PeerId oldest = 0;
			int64_t opened = now_us() - S;
			for(auto &c : m_conns){
				if(!c.second.spoken && c.second.opened_us < opened){
					oldest = c.first;
					opened = c.second.opened_us;
				}
			}
			if(oldest)
				drop(oldest, "busy");
			else
				why = "busy";
		}
		if(why){
			if(ss_(why) == "busy")
				error(r.peer, why, 60);
			else
				m_counts[why]++;
			network::access(m_server, [&](network::Interface *i){
				i->ws_close(r.peer, why);
			});
			return;
		}
		Conn &c = m_conns[r.peer];
		c.address = r.address;
		c.key = network::address_key(r.address);
		c.net = net;
		c.opened_us = c.heard_us = c.pinged_us = now_us();
	}

	void on_closed(const network::OldClient &c)
	{
		gone(c.info.id, "closed");
	}

	void on_message(const network::Packet &p)
	{
		auto it = m_conns.find(p.sender);
		if(it == m_conns.end())
			return;
		Conn &c = it->second;
		const int64_t now = now_us();
		if(c.kind == Conn::HOST && now - c.window_us >= 10 * S){
			c.window_us = now;
			c.messages = 0;
		}
		if(++c.messages > (c.kind == Conn::HOST ? MAX_HOST_MESSAGES :
				MAX_GUEST_MESSAGES))
			return fatal(p.sender, "bad_message");
		// A NUL would end the text where the parser looks, not here
		const json::Value m = p.data.size() > MAX_MESSAGE ||
				p.data.find('\0') != ss_::npos ? json::Value() :
				json::load_string(p.data.c_str());
		if(!m.is_object())
			return fatal(p.sender, "bad_message");
		c.heard_us = now;
		if(c.kind == Conn::HOST)
			host_heard(c.game);
		const ss_ op = jstr(m, "op");
		bool ok = true;
		if(op == "pong")
			;
		else if((op == "host" || op == "join") && c.kind == Conn::NEW &&
				m.get("v").is_integer()){
			c.spoken = true;
			if(jint(m, "v") != 1)
				return fatal(p.sender, "old_version");
			ok = op == "host" ? host(p.sender, c, m) : join(p.sender, c, m);
		}
		else if(op == "join" && c.kind == Conn::GUEST &&
				!m_attempts.count(c.conn))
			ok = join(p.sender, c, m);
		else if(op == "signal")
			ok = signal(c, m);
		else if(c.kind == Conn::HOST && op == "accept")
			ok = accept(p.sender, c, m);
		else if(c.kind == Conn::HOST && op == "refuse")
			ok = refuse(c, m);
		else if(c.kind == Conn::HOST && op == "done"){
			auto a = m_attempts.find(jstr(m, "conn"));
			if(a != m_attempts.end() && a->second.game == c.game &&
					a->second.state == Attempt::ACCEPTED){
				m_counts["joined"]++;
				end_attempt(ss_(a->first), "joined");
			}
		}
		else if(c.kind == Conn::HOST && op == "unhost")
			return drop(p.sender, "unhosted");
		else
			ok = false;
		// c may be gone by now
		if(!ok)
			fatal(p.sender, "bad_message");
	}

	// Seconds until a rate's window is over
	int64_t rate_left(const ss_ &what, const ss_ &who)
	{
		auto it = m_rates.rates.find(what+"|"+who);
		return it == m_rates.rates.end() ? 60 : std::max((int64_t)1,
				it->second.start + it->second.per - wall_s());
	}

	// ------------------------------------------------------------------
	// Hosts

	// {op: host, v, token}. This and the other ops: false for a message
	// that is wrong
	bool host(PeerId peer, Conn &c, const json::Value &m)
	{
		const ss_ token = jstr(m, "token");
		if(token.size() != 43 || !made_of(token, BASE64URL, 43)){
			fatal(peer, "bad_token");
			return true;
		}
		if(!m_rates.ok("host", c.key, cap("registrations_per_address_hour"),
				3600)){
			error(peer, "slow_down", rate_left("host", c.key));
			return true;
		}
		// **The id proves itself**: only who has the token can register it
		const ss_ game = in_base(interface::sha256::calculate(
				ss_("buildat-tab-game")+'\0'+token), 5, BASE32).substr(0, 26);
		int64_t mine = 0, nets = 0;
		for(auto &g : m_games){
			const Conn &h = m_conns[g.second];
			mine += g.first != game && h.key == c.key;
			nets += g.first != game && h.net == c.net;
		}
		if(mine >= cap("games_per_address") ||
				nets >= cap("games_per_network")){
			error(peer, "too_many_games", 60);
			return true;
		}
		auto old = m_games.find(game);
		if(old == m_games.end() && (int64_t)m_games.size() >= cap("games")){
			error(peer, "busy", 60);
			return true;
		}
		// The host came back, or opened a second tab: the newest has it
		const PeerId replaced = old == m_games.end() ? 0 : old->second;
		c.kind = Conn::HOST;
		c.game = game;
		c.messages = 0;
		c.window_us = now_us();
		m_games[game] = peer;
		m_counts["games"]++;
		log_end("host", game, c.address, "hosting");
		if(replaced)
			fatal(replaced, "replaced");

		json::Value r = op("hosting");
		r.set("game", game);
		r.set("relay", json::Value(relay_why(c).empty()));
		json::Value caps = json::object();
		caps.set("joining", cap("joins_per_game"));
		caps.set("relay_mb", cap("relay_game_mb_day"));
		caps.set("relay_mb_left", relay_left(game) >> 20);
		r.set("caps", caps);
		send(peer, r);
		// Those that came while it was away, or that the connection before
		// this one left unanswered
		for(auto &a : m_attempts)
			if(a.second.game == game && a.second.state != Attempt::ACCEPTED)
				knock(a.first, a.second);
		return true;
	}

	// The guests' knocks were in the connection before what it just said:
	// their time to be answered begins
	void host_heard(const ss_ &game)
	{
		for(auto &a : m_attempts){
			if(a.second.game == game && a.second.state == Attempt::KNOCKED &&
					!a.second.heard){
				a.second.heard = true;
				a.second.since_us = now_us();
			}
		}
	}

	void knock(const ss_ &conn, Attempt &a)
	{
		const PeerId host = m_games[a.game];
		a.state = Attempt::KNOCKED;
		a.since_us = now_us();
		a.heard = false;
		json::Value v = op("knock");
		v.set("conn", conn);
		// **The guest's network as a tag**, which the host counts it by: the
		// same for the same network as long as the game is the same, also
		// when its host comes back, another in another game, and nothing
		// the address could be found out from without m_tag_key
		// simplified: a restart of the service changes the tags
		v.set("from", in_base(interface::sha256::hmac(m_tag_key,
				a.game+a.key), 5, BASE32).substr(0, 16));
		v.set("box", a.box);
		send(host, v);
		// A page that is awake answers it: how a sleeping one is told from
		// one that drops the knock
		ping(host);
	}

	void ping(PeerId peer)
	{
		auto it = m_conns.find(peer);
		if(it == m_conns.end())
			return;
		it->second.pinged_us = now_us();
		send(peer, op("ping"));
	}

	// {op: accept, conn, box}
	bool accept(PeerId peer, Conn &c, const json::Value &m)
	{
		const ss_ conn = jstr(m, "conn"), box = jstr(m, "box");
		if(!made_of(conn, BASE32, 16) || !made_of(box, BASE64URL, MAX_BOX))
			return false;
		auto it = m_attempts.find(conn);
		if(it == m_attempts.end() || it->second.game != c.game){
			// The guest gave up meanwhile
			error(peer, "timeout", 0, conn);
			return true;
		}
		Attempt &a = it->second;
		if(a.state == Attempt::ACCEPTED)
			return true;
		a.state = Attempt::ACCEPTED;
		a.since_us = now_us();
		const ss_ why = relay_why(c);
		if(why.empty()){
			offers_left(c, true);
			Used &u = m_used[a.game];
			u.key = c.key;
			u.net = c.net;
			u.offered_s = wall_s();
			m_counts["relay_offered"]++;
		}
		json::Value ice = op("ice"), accepted = op("accepted");
		for(json::Value *v : {&ice, &accepted}){
			v->set("conn", conn);
			set_servers(*v, a.game, v == &ice ? "h" : "g", conn, why);
		}
		accepted.set("box", box);
		const PeerId guest = a.guest;
		send(peer, ice);
		send(guest, accepted);
		return true;
	}

	// {op: refuse, conn, why}
	bool refuse(Conn &c, const json::Value &m)
	{
		const ss_ why = jstr(m, "why");
		if(why != "full" && why != "closed")
			return false;
		auto it = m_attempts.find(jstr(m, "conn"));
		if(it == m_attempts.end() || it->second.game != c.game ||
				it->second.state == Attempt::ACCEPTED)
			return true;
		const PeerId guest = it->second.guest;
		fatal(guest, "refused", why);
		return true;
	}

	// ------------------------------------------------------------------
	// Guests

	// {op: join, v, game, box}
	bool join(PeerId peer, Conn &c, const json::Value &m)
	{
		const ss_ game = jstr(m, "game"), box = jstr(m, "box");
		if(!is_game(game) || !made_of(box, BASE64URL, MAX_BOX))
			return false;
		c.kind = Conn::GUEST;
		c.game = game;
		if(!m_rates.ok("join", c.key, cap("joins_per_address_minute"), 60)){
			error(peer, "slow_down", rate_left("join", c.key));
			return true;
		}
		// Half of a game's places at most from one address, so that nobody
		// alone keeps the others out
		int64_t all = 0, mine = 0;
		for(auto &a : m_attempts){
			all += a.second.game == game;
			mine += a.second.game == game && a.second.key == c.key;
		}
		const int64_t most = cap("joins_per_game");
		if(all >= most || mine >= (most + 1) / 2 || !m_rates.ok("game", game,
				cap("joins_per_game_minute"), 60)){
			error(peer, "busy_game", 10);
			return true;
		}
		m_counts["joins"]++;
		const ss_ conn = in_base(interface::bignum::random_bytes(10), 5, BASE32);
		c.conn = conn;
		Attempt &a = m_attempts[conn];
		a.game = game;
		a.box = box;
		a.guest = peer;
		a.key = c.key;
		a.address = c.address;
		a.since_us = now_us();
		if(m_games.count(game))
			knock(conn, a);
		else
			tell_no_host(a);
		return true;
	}

	// {op: signal, conn, box}, from either
	bool signal(Conn &c, const json::Value &m)
	{
		const ss_ conn = jstr(m, "conn"), box = jstr(m, "box");
		const bool guest = c.kind == Conn::GUEST;
		if(c.kind == Conn::NEW || !made_of(box, BASE64URL, MAX_SIGNAL_BOX) ||
				(guest && conn != c.conn))
			return false;
		auto it = m_attempts.find(conn);
		// One that has just ended: what was on its way is let be
		if(it == m_attempts.end() || it->second.game != c.game)
			return true;
		Attempt &a = it->second;
		if(a.state != Attempt::ACCEPTED || ++a.signals[guest] > MAX_SIGNALS ||
				(a.signal_bytes[guest] += box.size()) > MAX_SIGNAL_BYTES)
			return false;
		auto g = m_games.find(a.game);
		// The host left between its accept and now, and this would be lost:
		// the guest's page begins anew
		if(guest && g == m_games.end()){
			fatal(a.guest, "timeout");
			return true;
		}
		const PeerId to = guest ? g->second : a.guest;
		if(to == 0)
			return true;
		json::Value v = op("signal");
		v.set("conn", conn);
		v.set("box", box);
		send(to, v);
		return true;
	}

	// ------------------------------------------------------------------
	// The relay: a TURN server of its own (coturn, use-auth-secret), which
	// this only hands out short-lived credentials for

	// Bytes the game may still relay today
	int64_t relay_left(const ss_ &game)
	{
		auto u = m_used.find(game);
		Used used = u == m_used.end() ? Used() : u->second;
		auto g = m_games.find(game);
		if(g != m_games.end()){
			used.key = m_conns[g->second].key;
			used.net = m_conns[g->second].net;
		}
		auto from = [&](const ss_ &who){
			auto f = m_used_from.find(who);
			return f == m_used_from.end() ? 0 : f->second;
		};
		return std::max((int64_t)0, std::min({
				(cap("relay_game_mb_day") << 20) - used.bytes,
				(cap("relay_address_mb_day") << 20) - from(used.key),
				(cap("relay_network_mb_day") << 20) - from(used.net)}));
	}

	bool relay_spent()
	{
		return m_relay_day >= cap("relay_mb_day") << 20 ||
				m_relay_month >= cap("relay_mb_month") << 20;
	}

	// Whether a helper is to cap the relay and has not been heard of. A
	// relay_key that will not do is one too: its reports are refused
	bool unreported()
	{
		return !m_turn.empty() && !m_settings.get("relay_key").is_undefined() &&
				now_us() >= (m_report_us ? m_report_us + REPORT_US :
				m_start_us + FIRST_REPORT_US);
	}

	ss_ relay_state()
	{
		return m_turn.empty() ? "none" : m_relay != "on" ? m_relay :
				unreported() ? "unreported" : "on";
	}

	// Each offer is two credentials, with allocations of the relay's total to
	// hold with them
	bool offers_left(const Conn &host, bool count)
	{
		return m_rates.ok("relay", host.key,
				cap("relay_offers_per_address_hour"), 3600, count) &&
				m_rates.ok("relaynet", host.net,
				cap("relay_offers_per_network_hour"), 3600, count);
	}

	// Why the host's game gets no relay; "" when it does
	ss_ relay_why(const Conn &host)
	{
		const ss_ &game = host.game;
		if(relay_state() != "on" || relay_spent() ||
				(m_used.size() >= MAX_COUNTED && !m_used.count(game)))
			return "relay_off";
		if(relay_left(game) == 0)
			return "relay_game_cap";
		return offers_left(host, false) ? "" : "relay_off";
	}

	void set_servers(json::Value &v, const ss_ &game, const char *side,
			const ss_ &conn, const ss_ &why)
	{
		auto urls = [](const sv_<ss_> &l){
			json::Value a = json::array();
			for(const ss_ &u : l)
				a.append(u);
			return a;
		};
		json::Value servers = json::array();
		if(!m_stun.empty()){
			json::Value s = json::object();
			s.set("urls", urls(m_stun));
			servers.append(s);
		}
		if(why.empty()){
			const int64_t until = wall_s() + cap("relay_credential_hours") *
					3600;
			const ss_ name = itos(until)+":"+game+"."+side+"."+conn;
			json::Value s = json::object();
			s.set("urls", urls(m_turn));
			s.set("username", name);
			// 20 bytes are 27 characters and one of padding
			s.set("credential", in_base(hmac_sha1(jstr(m_settings,
					"relay_secret"), name), 6, BASE64)+"=");
			servers.append(s);
			v.set("until", until);
		} else {
			v.set("relay_why", why);
		}
		v.set("servers", servers);
	}

	// {report, use: [{game, bytes}], ok}: bytes since the report before.
	// One whose answer was lost comes again, with the same name, and is not
	// counted twice. ok: false when the helper cannot count or cut now,
	// which is as no report for the relay's state. The answer: the games
	// to cut, or "all", and the caps to go on by when this does not answer
	json::Value relay_usage(const json::Value &m)
	{
		const json::Value &use = m.get("use");
		json::Value cut = json::array();
		const ss_ report = jstr(m, "report");
		const bool again = !report.empty() && report == m_report;
		m_report = report;
		int64_t total = 0;
		for(unsigned i = 0; use.is_array() && i < use.size(); i++){
			const ss_ game = jstr(use.at(i), "game");
			const int64_t bytes = again ? 0 : std::min(std::max(
					jint(use.at(i), "bytes"), (int64_t)0), (int64_t)1 << 40);
			if(!is_game(game))
				continue;
			total += bytes;
			auto g = m_games.find(game);
			if(!m_used.count(game) && (m_used.size() >= MAX_COUNTED ||
					(bytes == 0 && g == m_games.end())))
				continue;
			Used &u = m_used[game];
			if(g != m_games.end()){
				u.key = m_conns[g->second].key;
				u.net = m_conns[g->second].net;
			}
			u.bytes += bytes;
			// One of before a restart whose host has not come back has no
			// address to count it by
			for(const ss_ &who : std::set<ss_>{u.key, u.net})
				if(m_used_from.count(who) || (!who.empty() &&
						m_used_from.size() < MAX_COUNTED))
					m_used_from[who] += bytes;
			if(relay_left(game) == 0)
				cut.append(game);
		}
		m_relay_day += total;
		m_relay_month += total;
		m_counts["relay_bytes"] += total;
		const json::Value &ok = m.get("ok");
		if(ok.is_undefined() || ok.is_true())
			m_report_us = now_us();
		if(total > 0)
			save_relay();
		json::Value caps = json::object();
		for(const char *k : {"relay_game_mb_day", "relay_address_mb_day",
				"relay_mb_day", "relay_mb_month"})
			caps.set(k, cap(k));
		json::Value r = json::object();
		r.set("cut", m_relay == "off" || relay_spent() ? json::Value("all") :
				cut);
		r.set("caps", caps);
		return r;
	}

	void save_relay()
	{
		json::Value v = json::object();
		v.set("day", m_day);
		v.set("day_bytes", m_relay_day);
		v.set("month", m_month);
		v.set("month_bytes", m_relay_month);
		v.set("report", m_report);
		if(!interface::fs::write_file(m_dir+"/relay.json", v.stringify()+"\n"))
			log_w(MODULE, "Could not write %s/relay.json", cs(m_dir));
	}

	// ------------------------------------------------------------------
	// HTTP

	void on_http(const network::HttpRequest &r)
	{
		int status = 200;
		ss_ type = "application/json", body;
		if(r.method == "GET" && r.path == "/"){
			type = "text/html; charset=utf-8";
			body = page();
		} else if(r.method == "GET" && r.path == "/v1/health"){
			body = "{\"ok\":true,\"relay\":\""+relay_state()+"\"}\n";
		} else if(r.method == "GET" && r.path == "/v1/stats"){
			if(has_key(r, "stats_key"))
				body = stats().stringify()+"\n";
			else
				status = 403;
		} else if(r.method == "POST" && r.path == "/v1/relay/usage"){
			const bool may = has_key(r, "relay_key");
			const json::Value m = may ? json::load_string(r.body.c_str()) :
					json::Value();
			if(!m.is_object() || !m.get("use").is_array())
				status = may ? 400 : 403;
			else
				body = relay_usage(m).stringify()+"\n";
		} else {
			status = 404;
		}
		if(status != 200)
			body = "{\"ok\":false}\n";
		network::access(m_server, [&](network::Interface *i){
			i->http_respond(r.peer, status, type, body);
		});
	}

	ss_ page()
	{
		const ss_ contact = jstr(m_settings, "abuse_contact");
		return "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\">"
				"<meta name=\"viewport\" content=\"width=device-width, "
				"initial-scale=1\"><title>Buildat tab service</title></head>"
				"<body><h1>Buildat tab service</h1>\n<p>This introduces the "
				"players of a <a href=\"https://www.buildat.org/\">Buildat</a> "
				"game that runs in its host's browser to each other. It does "
				"not see the game, the players' names or what they say.</p>\n"+
				(contact.empty() ? ss_() : "<p>To report abuse: "+
				interface::web_brand::html(contact)+"</p>\n")+
				"</body></html>\n";
	}

	json::Value stats()
	{
		json::Value today = json::object();
		for(auto &c : m_counts)
			today.set(c.first, c.second);
		json::Value relay = json::object();
		relay.set("state", relay_state());
		relay.set("day_bytes", m_relay_day);
		relay.set("month_bytes", m_relay_month);
		// Seconds since the helper's last good report
		if(m_report_us)
			relay.set("report_age", (now_us() - m_report_us) / S);
		json::Value v = json::object();
		v.set("games", (int64_t)m_games.size());
		v.set("joining", (int64_t)m_attempts.size());
		v.set("connections", (int64_t)m_conns.size());
		v.set("memory_bytes", interface::os::memory_bytes());
		v.set("today", today);
		v.set("relay", relay);
		return v;
	}

	// ------------------------------------------------------------------
	// Time

	// The day's counts as a line of days.txt, which has nobody in it; a
	// day the service stopped in has a line for each part
	void write_day()
	{
		if(m_counts.empty())
			return;
		json::Value v = json::object();
		for(auto &c : m_counts)
			v.set(c.first, c.second);
		v.set("day", date(m_day * 86400, "%Y-%m-%d"));
		std::ofstream f(m_dir+"/days.txt", std::ios::app);
		f<<v.stringify()<<"\n";
		m_counts.clear();
	}

	void on_tick()
	{
		const int64_t now = now_us();
		if(now >= m_settings_next_us){
			m_settings_next_us = now + 5 * S;
			read_settings();
		}
		if(unreported() != m_unreported){
			m_unreported = !m_unreported;
			if(m_unreported)
				log_w(MODULE, "The relay's helper sends no good report: no new "
						"relay credentials until one comes");
			else
				log_i(MODULE, "Relay credentials are given again");
		}
		if(wall_s() / 86400 != m_day){
			write_day();
			m_day = wall_s() / 86400;
			m_relay_day = 0;
			// A game that is still relayed, or has a credential to be,
			// keeps whose it is, though its host may be gone
			const int64_t old = wall_s() - cap("relay_credential_hours") * 3600;
			for(auto it = m_used.begin(); it != m_used.end();){
				if(it->second.bytes == 0 && it->second.offered_s < old){
					it = m_used.erase(it);
				} else {
					it->second.bytes = 0;
					++it;
				}
			}
			m_used_from.clear();
			const ss_ month = date(wall_s(), "%Y-%m");
			if(month != m_month)
				m_relay_month = 0;
			m_month = month;
			save_relay();
			open_log();
		}

		// Attempts that nobody answered in time
		sv_<ss_> late;
		for(auto &a : m_attempts){
			const int64_t age = now - a.second.since_us;
			if(a.second.state == Attempt::ACCEPTED ? age >= CONNECT_US :
					a.second.state == Attempt::KNOCKED && age >= ANSWER_US)
				late.push_back(a.first);
		}
		for(const ss_ &conn : late){
			Attempt &a = m_attempts[conn];
			const PeerId guest = a.guest;
			if(a.state == Attempt::KNOCKED){
				// The host's page is asleep: it has the knock and answers
				// when it wakes
				if(!a.heard)
					tell_no_host(a);
				else
					fatal(guest, "no_answer");
				continue;
			}
			auto g = m_games.find(a.game);
			if(g != m_games.end())
				error(g->second, "timeout", 0, conn);
			if(guest)
				fatal(guest, "timeout");
			else
				end_attempt(conn, "timeout");
		}

		sv_<std::pair<PeerId, const char*>> ended;
		sv_<PeerId> pinged;
		for(auto &pair : m_conns){
			const Conn &c = pair.second;
			const int64_t age = now - c.opened_us;
			auto a = m_attempts.find(c.conn);
			if(c.behind)
				ended.emplace_back(pair.first, "too far behind");
			else if(now - c.heard_us >= SILENCE_US)
				ended.emplace_back(pair.first, "silent");
			else if(!c.spoken && age >= FIRST_MESSAGE_US)
				ended.emplace_back(pair.first, "said nothing");
			// An attempt a host is at has its own limits
			else if(c.kind != Conn::HOST && age >= GUEST_US &&
					(a == m_attempts.end() ||
					a->second.state == Attempt::WAITING ||
					(a->second.state == Attempt::KNOCKED && !a->second.heard)))
				ended.emplace_back(pair.first, a == m_attempts.end() ?
						"over" : "no_host");
			else if(now - c.pinged_us >= PING_US)
				pinged.push_back(pair.first);
		}
		for(auto &e : ended)
			drop(e.first, e.second);
		for(PeerId peer : pinged)
			ping(peer);
	}
};

extern "C" {
	BUILDAT_EXPORT void* createModule_main(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
