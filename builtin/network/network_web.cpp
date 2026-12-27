// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// The network module of the server built for the web ([WEB_LOCAL_SERVER]),
// in place of network.cpp, which listens on a socket a browser does not
// have. util/web_server.cmake builds this one; the native server never does.
//
// **The page's own client**: its byte stream is carried by postMessage
// between the page and the worker the server runs in (src/server/web/pre.js;
// the client's end is src/client/pipe_stream.cpp). The stream is the native
// one, a core:hello first each way. The page's "open" is a new peer, a
// reconnect's "close" its going. **This is a trust boundary**
// (accounts_web.cpp makes this peer the admin): the only way in is
// buildat_stream_in(), which only the worker's own message handler calls,
// and a dedicated worker hears only the page that made it. The peer's
// address is "page", which no other peer's is.
//
// **Guests** ([TAB_HOST]): other browsers' clients, whose data channels the
// page holds, by a number the page gives each. They come by functions of
// their own (buildat_guest_in()), so nothing a guest sends, and no order of
// arrival, makes one the page's client. None gets in before the page has
// turned hosting on (buildat_page_hosts()), accounts lets them by an invite
// link (let_guests()) and the page's own client is here. **All a guest
// sends is hostile input**: its limits are below, and a guest over one, or
// whose input throws, is dropped alone. A guest's address is "tab-<tag>",
// the tag the introduction service's.
//
// To a guest go messages of GUEST_MESSAGE at most, as far as the page has
// room: the page says how much of what it was given has left the channel's
// own buffer (buildat_stream_gone()), and the rest waits here, the bulk lane
// behind the game's packets as in network.cpp.
// simplified: a guest's LatestOnly names go in order (no app that lets
// guests in declares one); the page's own client is sent to as it comes,
// with no lane and no in-flight cap
//
// **A guest's input is read in turns** (guest_turn()), each a time of this
// module's of its own, GUEST_TURN_US long at most: a guest sending all it
// can has the game wait for a turn and not for all it sent. Every packet
// counts, whatever becomes of it, against the rate a guest is let send at.
#include "network/api.h"
#include "core/log.h"
#include "interface/module.h"
#include "interface/server.h"
#include "interface/event.h"
#include "interface/packet_stream.h"
#include "interface/protocol.h"
#include "interface/thread.h"
#include "interface/os.h"
#include <atomic>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <malloc.h> // mallinfo()
#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#include <emscripten/heap.h>
#else
#define EMSCRIPTEN_KEEPALIVE
#define MAIN_THREAD_ASYNC_EM_ASM(...)
#endif
#define MODULE "network"

namespace network {

static const size_t MAX_GUESTS = 8;
// Of them from one address (tag). Not fewer: a family's devices are behind
// one, as those in the host's own home are
static const size_t MAX_GUESTS_FROM = 4;
static const size_t GUEST_MAX_PACKET = 1024 * 1024;
// Its packets handed to the modules and not handled yet: over either,
// nothing more of it is read until they are
static const int GUEST_IN_FLIGHT = 100;
static const size_t GUEST_IN_FLIGHT_BYTES = 4 * 1024 * 1024;
// Come from it and not read: over this it is dropped
static const size_t GUEST_MAX_UNREAD = 4 * 1024 * 1024;
// A guest's turn at most, and the pause after one that left something
static const int64_t GUEST_TURN_US = 1000;
static const size_t GUEST_TURN_PACKETS = 200;
static const size_t GUEST_TURN_BYTES = 256 * 1024;
static const int64_t GUEST_TURN_PAUSE_US = 10 * 1000;
// What it may send a second on and on, and at once over that: messages and
// packets together, and bytes. A client's play is some hundred a second and
// a few KB (Kit's, 2026-12-26)
static const double GUEST_PACKETS_S = 2000, GUEST_PACKETS_BURST = 20000;
static const double GUEST_BYTES_S = 1024 * 1024,
		GUEST_BYTES_BURST = 16 * 1024 * 1024;
// Its address is let in again this long after it was dropped for sending over
// that or over GUEST_MAX_UNREAD, or a new connection would have a burst of
// its own at once. simplified: a player behind that address who comes in the
// meantime is refused too; those in play on
static const int64_t GUEST_FLOODED_US = 10 * 1000000LL;
static const int64_t GUEST_HELLO_US = 10 * 1000000LL;
// To join, from when what it was sent has come (its client's files, over a
// slow link; somebody then thinks of a name), and in all
static const int64_t GUEST_LOGIN_US = 180 * 1000000LL;
static const int64_t GUEST_LOGIN_ALL_US = 300 * 1000000LL;
static const int64_t GUEST_SILENCE_US = 60 * 1000000LL;
// The ticks this far apart: the server did not run (a page in the
// background, a laptop shut), and the guests' clocks did not either
static const int64_t FROZEN_US = 2 * 1000000LL;
// To a guest: a message's size, how much the page and the channel hold of
// it at once, and how much with bulk in it (what a packet of the game's
// waits behind); the game's packets waiting here, over which it is
// dropped; and how long it may take nothing
static const size_t GUEST_MESSAGE = 16 * 1024;
static const size_t GUEST_WINDOW = 1024 * 1024;
static const size_t GUEST_BULK_WINDOW = 128 * 1024;
static const size_t GUEST_MAX_QUEUE = 16 * 1024 * 1024;
static const int64_t GUEST_STALL_US = 30 * 1000000LL;
// The page's own client, while the page hosts: what it has not taken
static const size_t PAGE_MAX_UNTAKEN = 64 * 1024 * 1024;

// What came from the page and its own client, in order
enum { IN_DATA = 0, IN_OPEN = 1, IN_CLOSE = 2, IN_GONE = 3, IN_HOSTING = 4 };
struct In { int op; ss_ data; uint64_t gone; };
static std::mutex g_mutex;
static std::condition_variable g_cv;
static std::deque<In> g_in;
static bool g_hosting = false;
// The guests there are, by the page's number, from their open until the
// module has dropped them, and what has come from each and is not taken.
// All that is held of a guest is counted here: closed or over, its data is
// let go at once, and its place is not free before the module knows
struct GuestIn {
	ss_ from; // its tag
	bool opened = false; // the module has it
	bool closed = false, over = false;
	ss_ data;
	size_t messages = 0; // in data
	size_t unread = 0; // of data, and of what the module took of it
	uint64_t gone = 0; // see buildat_stream_gone()
	bool gone_new = false;
	// Something is left of its input, for its next turn, not before this
	bool left = false;
	int64_t pause_until_us = 0;
};
static sm_<int, GuestIn> g_guests;
// The tags no guest is let in from, until when (GUEST_FLOODED_US). A few: one
// comes of a guest dropped, and those that are over go as it does
static sm_<ss_, int64_t> g_flooded;
// What goes to the page, taken by the worker's thread
static ss_ g_out;
static bool g_out_close = false;
static uint64_t g_out_bytes = 0; // to its client in all
// Its client's stream opened anew, which the module has not come to yet:
// what it still sends is the old one's
static int g_out_reopened = 0;
struct GuestOut { int slot; ss_ data; bool close; };
static std::deque<GuestOut> g_guest_out;
static int g_guest_taken = 0;
static bool g_out_told = false;
static ss_ g_taken;

// These are called on the worker's own thread, by pre.js
extern "C" EMSCRIPTEN_KEEPALIVE void buildat_stream_in(int op,
		const char *data, int size)
{
	if(op < IN_DATA || op > IN_CLOSE || size < 0)
		return;
	std::lock_guard<std::mutex> lock(g_mutex);
	if(op == IN_OPEN){
		g_out_reopened++;
		g_out_bytes -= g_out.size();
		g_out.clear();
		g_out_close = false;
	}
	g_in.push_back(In{op, ss_(data, size), 0});
	g_cv.notify_one();
}

// The bytes for the page: their count, g_taken holding them; 0 none, and
// -1 once after them when the peer was disconnected
extern "C" EMSCRIPTEN_KEEPALIVE int buildat_stream_take()
{
	std::lock_guard<std::mutex> lock(g_mutex);
	g_taken.clear();
	if(!g_out.empty()){
		g_taken.swap(g_out);
		return (int)g_taken.size();
	}
	if(g_out_close){
		g_out_close = false;
		return -1;
	}
	g_out_told = false;
	return 0;
}

extern "C" EMSCRIPTEN_KEEPALIVE const char* buildat_stream_taken()
{
	return g_taken.data();
}

// Whether the page hosts: brings guests in. Off drops those there are
extern "C" EMSCRIPTEN_KEEPALIVE void buildat_page_hosts(int on)
{
	std::lock_guard<std::mutex> lock(g_mutex);
	g_hosting = on != 0;
	g_in.push_back(In{IN_HOSTING, ss_(), (uint64_t)(on != 0)});
	g_cv.notify_one();
}

static void stream_out_tell();

// A guest's tag as the page gives it, or "unknown"
static ss_ tag_of(const char *data, int size)
{
	const ss_ tag(data, std::min(size, 100));
	return !tag.empty() && tag.size() <= 32 &&
			tag.find_first_not_of("abcdefghijklmnopqrstuvwxyz"
			"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-") == ss_::npos ?
			tag : "unknown";
}

// A guest's stream: op 0 bytes, 1 open (the data its tag), 2 close. slot is
// the page's number for it, 1 and up, never given twice
extern "C" EMSCRIPTEN_KEEPALIVE void buildat_guest_in(int slot, int op,
		const char *data, int size)
{
	if(slot < 1 || op < IN_DATA || op > IN_CLOSE || size < 0)
		return;
	std::lock_guard<std::mutex> lock(g_mutex);
	auto it = g_guests.find(slot);
	if(op == IN_OPEN){
		const ss_ from = tag_of(data, size);
		auto flooded = g_flooded.find(from);
		size_t same = 0;
		for(auto &pair : g_guests)
			same += pair.second.from == from;
		if(!g_hosting || it != g_guests.end() ||
				g_guests.size() >= MAX_GUESTS || same >= MAX_GUESTS_FROM ||
				(flooded != g_flooded.end() &&
				interface::os::time_us() < flooded->second)){
			g_guest_out.push_back(GuestOut{slot, ss_(), true});
			stream_out_tell();
			return;
		}
		g_guests[slot].from = from;
		g_cv.notify_one();
		return;
	}
	if(it == g_guests.end() || it->second.closed || it->second.over)
		return; // dropped already
	GuestIn &g = it->second;
	if(op == IN_CLOSE)
		g.closed = true;
	else if(g.unread + size > GUEST_MAX_UNREAD)
		g.over = true;
	else try {
		g.data.append(data, size);
		g.messages++;
		g.unread += size;
	} catch(std::exception &e){ // (no memory for it)
		g.over = true;
	}
	if(g.closed || g.over)
		ss_().swap(g.data);
	g_cv.notify_one();
}

// How many bytes of what the page was given for a guest have left its
// channel's buffer, in all; and, slot 0, how many its own client has taken
extern "C" EMSCRIPTEN_KEEPALIVE void buildat_stream_gone(int slot, double gone)
{
	if(slot < 0 || !(gone >= 0 && gone < 9e15))
		return;
	std::lock_guard<std::mutex> lock(g_mutex);
	if(slot == 0){
		g_in.push_back(In{IN_GONE, ss_(), (uint64_t)gone});
	} else {
		auto it = g_guests.find(slot);
		if(it == g_guests.end())
			return;
		it->second.gone = (uint64_t)gone;
		it->second.gone_new = true;
	}
	g_cv.notify_one();
}

// A message for a guest: its size, buildat_stream_taken() giving it and
// buildat_guest_slot() whose; -1 the guest was disconnected, 0 none. Slot 0:
// for the page itself, what let_guests() was given, "null" for none
extern "C" EMSCRIPTEN_KEEPALIVE int buildat_guest_take()
{
	std::lock_guard<std::mutex> lock(g_mutex);
	g_taken.clear();
	if(g_guest_out.empty())
		return 0;
	GuestOut o = std::move(g_guest_out.front());
	g_guest_out.pop_front();
	g_guest_taken = o.slot;
	g_taken.swap(o.data);
	return o.close ? -1 : (int)g_taken.size();
}

extern "C" EMSCRIPTEN_KEEPALIVE int buildat_guest_slot()
{
	return g_guest_taken;
}

// To the page: the worker's thread is told once until it has taken all.
// The call proxied there only schedules the take ([WEBKIT_HC_SILENT]): a
// proxied call also runs inside any wait of that thread's for a lock
// (Emscripten's main thread works its queue while it waits), and run in
// a wait inside buildat_stream_in() (a contended malloc while it holds
// g_mutex), the take waited for g_mutex, held by its own thread, for good.
// Called with g_mutex held
static void stream_out_tell()
{
	if(g_out_told)
		return;
	g_out_told = true;
	MAIN_THREAD_ASYNC_EM_ASM({
		setTimeout(function(){
			if(Module['buildatStreamOut'])
				Module['buildatStreamOut']();
		});
	});
}

static void stream_out(const ss_ &data, bool close)
{
	std::lock_guard<std::mutex> lock(g_mutex);
	if(g_out_reopened > 0)
		return;
	g_out += data;
	g_out_bytes += data.size();
	g_out_close = g_out_close || close;
	stream_out_tell();
}

static void guest_out(int slot, ss_ &&data, bool close)
{
	std::lock_guard<std::mutex> lock(g_mutex);
	g_guest_out.push_back(GuestOut{slot, std::move(data), close});
	stream_out_tell();
}

struct Module;

struct PumpThread: public interface::ThreadedThing
{
	Module *m_module;
	PumpThread(Module *module): m_module(module){}
	void run(interface::Thread *thread);
	void on_crash(interface::Thread *thread);
};

// A guest's packet, counted while the modules have it
struct InFlight { std::atomic<int> packets{0}; std::atomic<size_t> bytes{0}; };
struct GuestPacket: public Packet
{
	sp_<InFlight> in_flight;
	GuestPacket(const sp_<InFlight> &in_flight, PeerInfo::Id sender,
			const ss_ &name, const ss_ &data):
		Packet(sender, name, data), in_flight(in_flight)
	{
		++in_flight->packets;
		in_flight->bytes += data.size();
	}
	~GuestPacket()
	{
		--in_flight->packets;
		in_flight->bytes -= data.size();
	}
};

struct Peer
{
	PeerInfo::Id id = 0;
	int slot = 0; // 0: the page's own client
	ss_ address;
	interface::InputBuffer buffer;
	interface::PacketStream stream;
	bool hello_sent = false;
	bool hello_seen = false;
	int64_t last_send_us = 0;

	// The rest a guest's
	// It has a name (guest_named())
	bool named = false;
	bool nameless_said = false;
	int64_t opened_us = 0, hello_us = 0, last_recv_us = 0;
	// When something was last on its way to it before it had a name
	int64_t fed_us = 0;
	sp_<InFlight> in_flight = std::make_shared<InFlight>();
	bool held() const {
		return in_flight->packets > GUEST_IN_FLIGHT ||
				in_flight->bytes > GUEST_IN_FLIGHT_BYTES;
	}
	// The game's packets that wait, and behind them the bulk lane
	interface::InputBuffer out;
	struct Bulk {
		sp_<const ss_> data;
		interface::PacketStream::FragmentSequence seq;
		size_t next = 0;
	};
	std::deque<Bulk> bulk;
	size_t bulk_bytes = 0; // of it not made into fragments yet
	bool bulk_room_owed = false;
	// Bytes given to the page, and those it says have gone on
	uint64_t handed = 0, gone = 0;
	size_t in_page() const { return handed - gone; }
	int64_t progress_us = 0;
	// What the client says it has read and not handled (network:backlog)
	size_t client_backlog = 0;
	size_t bytes_in = 0; // since the last log line
	// What it has sent over the rate it may, until now
	double packets_over = 0, bytes_over = 0;
	int64_t rate_us = 0;
	bool flooded = false; // see GUEST_FLOODED_US
	int most_in_flight = 0; // since the last log line
	// Why it is to go at the next tick: it could not be sent to
	ss_ failed;

	PeerInfo info() const {
		PeerInfo info;
		info.id = id;
		info.address = address;
		info.web = slot != 0;
		return info;
	}
};

// What a guest with no name yet may send: what a join takes
static bool nameless_may(const ss_ &name)
{
	return name.compare(0, 8, "network:") == 0 ||
			name.compare(0, 9, "accounts:") == 0 ||
			name == "core:request_files" ||
			name == "core:all_files_transferred";
}

struct Module: public interface::Module, public network::Interface
{
	interface::Server *m_server;
	sp_<interface::Thread> m_thread;
	sm_<PeerInfo::Id, sp_<Peer>> m_peers;
	PeerInfo::Id m_next_peer = 1;
	// Whether the page hosts, and the invite link guests come by
	bool m_hosting = false;
	ss_ m_link;
	uint64_t m_page_gone = 0;
	// Said every 10 s: the ticks and the page's stream's bytes since
	int64_t m_said_us = 0;
	int m_ticks = 0;
	int64_t m_tick_us = 0, m_tick_max_us = 0;
	size_t m_bytes_in = 0, m_bytes_out = 0;

	Module(interface::Server *server):
		interface::Module(MODULE),
		m_server(server)
	{}

	~Module()
	{
		if(m_thread){
			m_thread->request_stop();
			g_cv.notify_one();
			m_thread->join();
		}
	}

	void init()
	{
		m_server->sub_event(this, interface::Event::t("core:start"));
		m_server->sub_event(this, interface::Event::t("core:tick"));
		m_server->sub_event(this, interface::Event::t("core:shutdown"));
		m_server->sub_event(this, interface::Event::t("network:sync_through"));
	}

	void event(const interface::Event::Type &type,
			const interface::Event::Private *p)
	{
		EVENT_VOIDN("core:start", on_start)
		EVENT_VOIDN("core:tick", on_tick)
		EVENT_VOIDN("core:shutdown", on_shutdown)
		EVENT_TYPEN("network:sync_through", on_sync_through, Packet)
	}

	// [DRIVE_WAITS] as network.cpp's
	void on_sync_through(const Packet &packet)
	{
		if(find(packet.sender))
			send(packet.sender, "network:sync", packet.data);
	}

	// The page's stream is taken from the start on, when every module
	// listens for its peer
	void on_start()
	{
		log_i(MODULE, "network: the web server's, the page's stream its "
				"one peer");
		m_thread.reset(interface::createThread(new PumpThread(this)));
		m_thread->set_name("network/page");
		m_thread->start();
	}

	void on_tick()
	{
		m_ticks++;
		const int64_t now = interface::os::time_us();
		if(m_said_us == 0)
			m_said_us = m_tick_us = now;
		const int64_t since = now - m_tick_us;
		m_tick_us = now;
		m_tick_max_us = std::max(m_tick_max_us, since);
		if(now - m_said_us >= 10000000){
			// [WEB_LOCAL_MEMORY] The worker's memory: the wasm's (it only
			// grows; the cap is MAXIMUM_MEMORY in util/web_server.cmake)
			// and what malloc has handed out of it
			size_t heap = 0;
#ifdef __EMSCRIPTEN__
			heap = emscripten_get_heap_size();
#endif
			log_i(MODULE, "network: %.1f ticks/s, %.0f ms the longest; the "
					"page's stream %zu bytes in, %zu out; memory %zu MiB, "
					"%zu MiB in use", m_ticks * 1e6 / (now - m_said_us),
					m_tick_max_us / 1e3, m_bytes_in, m_bytes_out,
					heap >> 20, (size_t)mallinfo().uordblks >> 20);
			for(auto &pair : m_peers){
				Peer &p = *pair.second;
				if(p.slot != 0)
					log_i(MODULE, "network: guest %zu: %zu bytes in, %i "
							"packets at the modules at most; %zu in the page, "
							"%zu waiting", p.id, p.bytes_in, p.most_in_flight,
							p.in_page(), p.out.size() + p.bulk_bytes);
				p.bytes_in = 0;
				p.most_in_flight = 0;
			}
			m_said_us = now;
			m_ticks = 0;
			m_tick_max_us = 0;
			m_bytes_in = m_bytes_out = 0;
		}
		sm_<PeerInfo::Id, ss_> drops;
		for(auto &pair : m_peers){
			Peer &p = *pair.second;
			if(since >= FROZEN_US)
				for(int64_t *t : {&p.opened_us, &p.hello_us, &p.last_recv_us,
						&p.fed_us, &p.progress_us})
					*t = std::min(*t + since, now);
			// The client takes a server silent for some seconds as gone
			if(p.hello_seen && now - p.last_send_us >= 5000000)
				send_u(p, "network:keepalive", "");
			const ss_ why = p.slot == 0 ? page_over() :
					guarded([&]{ return guest_tick(p, now); });
			if(!why.empty())
				drops[p.id] = why;
		}
		for(auto &pair : drops)
			drop_for(pair.first, pair.second);
	}

	// What fn gives, or the message of what it threw
	ss_ guarded(const std::function<ss_()> &fn,
			const char *failed = "its input failed")
	{
		try {
			return fn();
		} catch(std::exception &e){
			return ss_(failed)+": "+e.what();
		} catch(...){
			return failed;
		}
	}

	void drop_for(PeerInfo::Id id, const ss_ &why)
	{
		log_w(MODULE, "Client %zu: %s; dropping it", id, cs(why));
		// (one refused was told its own)
		auto it = m_peers.find(id);
		if(it != m_peers.end() && it->second->slot != 0 &&
				it->second->hello_sent && why != "refused")
			send_u(*it->second, "network:goodbye",
					"0The game dropped this client: "+why);
		disconnect(id);
	}

	// Why the page's client is to go: its page hosts and has not run for a
	// long time, while the guests play on
	ss_ page_over()
	{
		std::lock_guard<std::mutex> lock(g_mutex);
		const uint64_t n = g_out_bytes - std::min(g_out_bytes, m_page_gone);
		return m_hosting && n > PAGE_MAX_UNTAKEN ?
				itos(n)+" bytes not taken by the page" : "";
	}

	// A guest's clocks; why it is to go
	ss_ guest_tick(Peer &p, int64_t now)
	{
		if(!p.failed.empty())
			return p.failed;
		if(!p.hello_seen && now - p.opened_us >= GUEST_HELLO_US)
			return "no hello";
		if(now - p.last_recv_us >= GUEST_SILENCE_US)
			return "nothing from it in "+itos(GUEST_SILENCE_US / 1000000)+
					" s";
		if(p.hello_seen && !p.named){
			if(!p.bulk.empty() || p.out.size() + p.in_page() >= GUEST_MESSAGE)
				p.fed_us = now;
			if(now - std::max(p.hello_us, p.fed_us) >= GUEST_LOGIN_US ||
					now - p.hello_us >= GUEST_LOGIN_ALL_US)
				return "it has not joined in time";
		}
		if(p.in_page() > 0 && now - p.progress_us >= GUEST_STALL_US)
			return "it has taken nothing in "+
					itos(GUEST_STALL_US / 1000000)+" s";
		if(p.out.size() > GUEST_MAX_QUEUE)
			return itos(p.out.size())+" bytes wait for it";
		return "";
	}

	void on_shutdown()
	{
		for(auto &pair : m_peers)
			if(pair.second->hello_sent)
				send_u(*pair.second, "network:goodbye",
						"0The server is shutting down");
	}

	Peer* find(PeerInfo::Id id)
	{
		auto it = m_peers.find(id);
		return it == m_peers.end() || !it->second->hello_seen ? nullptr :
				it->second.get();
	}
	Peer* find_slot(int slot)
	{
		for(auto &pair : m_peers)
			if(pair.second->slot == slot)
				return pair.second.get();
		return nullptr;
	}

	// These two on the pump thread, in this module's turn: what came from the
	// page and its own client
	void take(const In &in)
	{
		if(in.op == IN_HOSTING){
			m_hosting = in.gone != 0;
			if(m_hosting)
				return tell_link();
			sv_<PeerInfo::Id> ids;
			for(auto &pair : m_peers)
				if(pair.second->slot != 0)
					ids.push_back(pair.first);
			for(PeerInfo::Id id : ids){
				send_u(*m_peers[id], "network:goodbye",
						"0The host does not share the game any more");
				disconnect(id);
			}
			return;
		}
		if(in.op == IN_GONE){
			m_page_gone = in.gone;
			return;
		}
		Peer *p = find_slot(0);
		if(p && (in.op == IN_OPEN || in.op == IN_CLOSE)){
			drop(p->id);
			p = nullptr;
		}
		if(in.op == IN_OPEN)
			return open(0, "");
		if(!p)
			return;
		m_bytes_in += in.data.size();
		p->last_recv_us = interface::os::time_us();
		const ss_ why = guarded([&]{
			p->buffer.append(in.data);
			return input(*p);
		});
		// Not inside input(), whose stream it resets
		if(!why.empty())
			drop_for(p->id, why);
	}

	// A guest's turn: what has come from it, and what was left of that
	void guest_turn(int slot)
	{
		GuestIn in;
		{
			std::lock_guard<std::mutex> lock(g_mutex);
			auto it = g_guests.find(slot);
			if(it == g_guests.end())
				return;
			GuestIn &g = it->second;
			in.from = g.from;
			in.opened = g.opened;
			in.closed = g.closed;
			in.over = g.over;
			in.gone = g.gone;
			in.messages = g.messages;
			in.data.swap(g.data);
			g.opened = true;
			g.gone_new = g.left = false;
			g.messages = 0;
			// Closed before the module had it, or as the hosting ended
			if(!in.opened && (in.closed || !m_hosting)){
				g_guests.erase(it);
				g_guest_out.push_back(GuestOut{slot, ss_(), true});
				stream_out_tell();
				return;
			}
		}
		if(!in.opened)
			open(slot, in.from);
		Peer *p = find_slot(slot);
		if(!p)
			return;
		if(in.closed)
			return drop(p->id);
		if(in.over){
			p->flooded = true;
			return drop_for(p->id, "over "+itos(GUEST_MAX_UNREAD)+
					" bytes from it not read yet");
		}
		// (never back, and no more than it was given)
		const uint64_t gone = std::min(in.gone, p->handed);
		if(gone > p->gone){
			p->gone = gone;
			p->progress_us = interface::os::time_us();
			to_guest(*p, [&]{ flush(*p); });
		}
		p->bytes_in += in.data.size();
		if(in.messages > 0)
			p->last_recv_us = interface::os::time_us();
		const ss_ why = guarded([&]{
			p->buffer.append(in.data);
			ss_ why = rated(*p, in.messages, in.data.size());
			return why.empty() && !p->buffer.empty() ? input(*p) : why;
		});
		if(!why.empty())
			drop_for(p->id, why);
	}

	// Whether the guest is over the rate it may send at, n packets and
	// messages and so many bytes more: why it is to go, or ""
	ss_ rated(Peer &p, size_t n, size_t bytes)
	{
		const int64_t now = interface::os::time_us();
		const double s = p.rate_us == 0 ? 0 : (now - p.rate_us) / 1e6;
		p.rate_us = now;
		p.packets_over = std::max(0.0, p.packets_over -
				s * GUEST_PACKETS_S) + n;
		p.bytes_over = std::max(0.0, p.bytes_over - s * GUEST_BYTES_S) + bytes;
		p.flooded = p.packets_over > GUEST_PACKETS_BURST ||
				p.bytes_over > GUEST_BYTES_BURST;
		return p.flooded ? "it sends more than a guest may" : "";
	}

	void open(int slot, const ss_ &tag)
	{
		sp_<Peer> p(new Peer());
		p->id = m_next_peer++;
		p->slot = slot;
		p->address = "page";
		p->opened_us = p->last_recv_us = interface::os::time_us();
		if(slot != 0){
			p->address = "tab-"+tag;
			p->stream.m_max_packet_bytes = GUEST_MAX_PACKET;
			log_i(MODULE, "Client %zu: a guest's stream opened, %s", p->id,
					cs(p->address));
		} else {
			std::lock_guard<std::mutex> lock(g_mutex);
			g_out_reopened--;
			log_i(MODULE, "Client %zu: the page's stream opened", p->id);
		}
		m_peers[p->id] = p;
	}

	// n of what came from a guest is not waiting any more
	void read(Peer &p, size_t n)
	{
		if(p.slot == 0)
			return;
		std::lock_guard<std::mutex> lock(g_mutex);
		auto it = g_guests.find(p.slot);
		if(it != g_guests.end())
			it->second.unread -= std::min(it->second.unread, n);
	}

	// The peer's packets to the modules, a guest's a turn of them and as far
	// as it may have them there; why the peer is to go, or ""
	ss_ input(Peer &p)
	{
		if(!p.hello_sent){
			p.hello_sent = true;
			send_u(p, "core:hello",
					interface::hello_data(interface::Hello::own()));
		}
		bool refused = false;
		auto packet = [&](const ss_ &name, const ss_ &data){
			if(refused)
				return;
			if(!p.hello_seen){
				if(name != "core:hello")
					throw interface::UnknownPacketReceived(
							name+" before a hello");
				refused = !take_hello(p, data);
				return;
			}
			auto made = [&](const ss_ &data) -> Packet* {
				return p.slot == 0 ? new Packet(p.id, name, data) :
						new GuestPacket(p.in_flight, p.id, name, data);
			};
			if(name == "network:sync"){
				m_server->emit_event_after_queued(interface::Event(
						"network:sync_through", made(data.substr(0, 20))));
				return;
			}
			if(p.slot != 0 && name == "network:backlog"){
				p.client_backlog = data.size() <= 10 &&
						data.find_first_not_of("0123456789") == ss_::npos ?
						strtoull(data.c_str(), nullptr, 10) : 0;
				return;
			}
			if(p.slot != 0 && !p.named && !nameless_may(name)){
				if(!p.nameless_said)
					log_i(MODULE, "Client %zu: a packet before it has "
							"joined, dropped as the next ones are", p.id);
				p.nameless_said = true;
				return;
			}
			const interface::Event::Type t =
					interface::getGlobalEventRegistry()->find(
							"network:packet_received/"+name);
			if(t != 0)
				m_server->emit_event(t, made(data));
		};
		if(p.slot == 0){
			p.stream.input(p.buffer, packet);
			return refused ? "refused" : "";
		}
		const int64_t started = interface::os::time_us();
		size_t packets = 0, bytes = 0;
		for(;;){
			if(p.held() || packets >= GUEST_TURN_PACKETS ||
					bytes >= GUEST_TURN_BYTES ||
					interface::os::time_us() - started >= GUEST_TURN_US)
				break;
			const size_t before = p.buffer.size();
			const size_t n = p.stream.input(p.buffer, packet, 0, 1);
			if(refused)
				return "refused";
			if(n == 0)
				return rated(p, packets, 0);
			packets += n;
			bytes += before - p.buffer.size();
			p.most_in_flight = std::max(p.most_in_flight,
					p.in_flight->packets.load());
			read(p, before - p.buffer.size());
		}
		if(!p.buffer.empty()){
			std::lock_guard<std::mutex> lock(g_mutex);
			auto it = g_guests.find(p.slot);
			if(it != g_guests.end()){
				it->second.left = true;
				it->second.pause_until_us = interface::os::time_us() +
						GUEST_TURN_PAUSE_US;
			}
		}
		return rated(p, packets, 0);
	}

	// Whether the client plays with this end; told why not if it does not
	bool take_hello(Peer &p, const ss_ &data)
	{
		ss_ refusal;
		try {
			refusal = interface::hello_refusal(interface::hello_of(data),
					"client");
		} catch(interface::RecordError &e){
			refusal = e.what();
		}
		const Peer *host = find_slot(0);
		if(refusal.empty() && p.slot != 0 && (m_link.empty() || !host ||
				!host->hello_seen))
			refusal = "The host is not in the game, or takes no guests";
		if(!refusal.empty()){
			log_i(MODULE, "Client %zu refused: %s", p.id, cs(refusal));
			send_u(p, "network:goodbye", "0"+refusal);
			return false;
		}
		p.hello_seen = true;
		p.hello_us = interface::os::time_us();
		log_i(MODULE, "Client %zu from %s connected", p.id,
				p.slot == 0 ? "the page" : cs(p.address));
		m_server->emit_event("network:client_connected",
				new NewClient(p.info()));
		return true;
	}

	// The peer gone; the game told if it had heard of it
	void drop(PeerInfo::Id id)
	{
		auto it = m_peers.find(id);
		if(it == m_peers.end())
			return;
		const sp_<Peer> p = it->second;
		m_peers.erase(it);
		log_i(MODULE, "Client %zu from %s disconnected", id,
				p->slot == 0 ? "the page" : cs(p->address));
		if(p->slot != 0){
			std::lock_guard<std::mutex> lock(g_mutex);
			if(p->flooded){
				const int64_t now = interface::os::time_us();
				for(auto it = g_flooded.begin(); it != g_flooded.end();)
					it = it->second <= now ? g_flooded.erase(it) : std::next(it);
				g_flooded[g_guests[p->slot].from] = now + GUEST_FLOODED_US;
			}
			g_guests.erase(p->slot);
		}
		if(p->hello_seen)
			m_server->emit_event("network:client_disconnected",
					new OldClient(p->info()));
	}

	// Something for a guest: what throws in it ends that guest, at the next
	// tick, and nothing else
	void to_guest(Peer &p, const std::function<void()> &fn)
	{
		if(!p.failed.empty())
			return;
		p.failed = guarded([&]{ fn(); return ss_(); }, "sending to it failed");
	}

	void send_u(Peer &p, const ss_ &name, const ss_ &data)
	{
		if(p.slot != 0)
			return to_guest(p, [&]{
				p.stream.output(name, data, [&](ss_ &&packet, bool droppable){
					p.out.append(packet);
				});
				p.last_send_us = interface::os::time_us();
				flush(p);
			});
		ss_ out;
		p.stream.output(name, data, [&](ss_ &&packet, bool droppable){
			out += packet;
		});
		p.last_send_us = interface::os::time_us();
		m_bytes_out += out.size();
		stream_out(out, false);
	}

	// A guest's queue to the page, as far as it has room
	void flush(Peer &p)
	{
		for(;;){
			if(p.out.empty()){
				p.out.clear();
				if(p.bulk.empty() || p.in_page() >= GUEST_BULK_WINDOW)
					return;
				next_bulk(p);
			}
			if(p.in_page() >= GUEST_WINDOW)
				return;
			hand(p);
		}
	}
	void hand(Peer &p)
	{
		const size_t n = std::min(p.out.size(), GUEST_MESSAGE);
		if(p.in_page() == 0)
			p.progress_us = interface::os::time_us();
		guest_out(p.slot, ss_(p.out.begin(), n), false);
		p.out.at += n;
		p.handed += n;
	}
	// The bulk lane's next fragment into the queue
	void next_bulk(Peer &p)
	{
		Peer::Bulk &b = p.bulk.front();
		const size_t at = std::min(b.data->size(),
				b.next * interface::PacketStream::FRAGMENT_BYTES);
		p.bulk_bytes -= std::min(b.data->size() - at,
				interface::PacketStream::FRAGMENT_BYTES);
		p.out.append(p.stream.fragment(b.seq, b.next, *b.data));
		if(++b.next >= b.seq.count)
			p.bulk.pop_front();
		if(p.bulk_room_owed && p.bulk_bytes < BULK_LOW){
			p.bulk_room_owed = false;
			m_server->emit_event("network:bulk_room", new BulkRoom(p.id));
		}
	}

	void* get_interface()
	{
		return dynamic_cast<Interface*>(this);
	}

	void send(PeerInfo::Id recipient, const ss_ &name, const ss_ &data)
	{
		Peer *p = find(recipient);
		if(!p){
			log_w(MODULE, "network::send(): Peer %i doesn't exist",
					(int)recipient);
			return;
		}
		send_u(*p, name, data);
	}
	sv_<PeerInfo::Id> list_peers()
	{
		sv_<PeerInfo::Id> ids;
		for(auto &pair : m_peers)
			if(pair.second->hello_seen)
				ids.push_back(pair.first);
		return ids;
	}
	bool has_peer(PeerInfo::Id peer){ return find(peer) != nullptr; }
	size_t pending_bytes(PeerInfo::Id peer)
	{
		Peer *p = find(peer);
		return !p || p->slot == 0 ? 0 :
				p->out.size() + p->in_page() + p->client_backlog;
	}
	// To the page's own client in order with the rest
	void send_bulk(PeerInfo::Id recipient, const ss_ &name,
			const sp_<const ss_> &data)
	{
		Peer *p = find(recipient);
		if(!data)
			return;
		if(!p || p->slot == 0)
			return send(recipient, name, *data);
		to_guest(*p, [&]{
			Peer::Bulk b;
			b.data = data;
			// A new name's definition goes ahead, with the game's packets
			b.seq = p->stream.begin_fragments(name, data->size(),
					[&](ss_ &&packet, bool){ p->out.append(packet); });
			p->bulk.push_back(std::move(b));
			p->bulk_bytes += data->size();
			if(p->bulk_bytes >= BULK_LOW)
				p->bulk_room_owed = true;
			p->last_send_us = interface::os::time_us();
			flush(*p);
		});
	}
	size_t bulk_bytes(PeerInfo::Id peer)
	{
		Peer *p = find(peer);
		return p ? p->bulk_bytes : SIZE_MAX;
	}
	void set_send_policy(SendPolicy policy, size_t max_queue_bytes,
			int64_t grace_us){}
	void declare(const ss_ &packet_name, Channel channel){}
	// The page is told the stream closed, after what was sent; to a guest,
	// of that what it has room for, a last packet (why) most often
	void disconnect(PeerInfo::Id peer, const ss_ &why = "")
	{
		auto it = m_peers.find(peer);
		if(it == m_peers.end())
			return;
		const sp_<Peer> p = it->second;
		drop(peer);
		if(p->slot == 0)
			return stream_out("", true);
		to_guest(*p, [&]{
			while(!p->out.empty() && p->in_page() < GUEST_WINDOW)
				hand(*p);
		});
		guest_out(p->slot, ss_(), true);
	}
	bool page_hosts(){ return m_hosting; }
	void let_guests(const ss_ &link)
	{
		if(link == m_link)
			return;
		m_link = link;
		if(m_hosting)
			tell_link();
	}
	void tell_link()
	{
		guest_out(0, m_link.empty() ? ss_("null") : ss_(m_link), false);
	}
	void guest_named(PeerInfo::Id peer)
	{
		if(Peer *p = find(peer))
			p->named = true;
	}
	void http_respond(PeerInfo::Id peer, int status, const ss_ &content_type,
			const ss_ &body, const ss_ &extra_headers){}
	bool listen_on(const ss_ &address, ss_ *error)
	{
		*error = "a server in a browser listens on nothing";
		return false;
	}
	void claim_http_path(const ss_ &prefix){}
	void claim_ws_path(const ss_ &prefix, size_t max_message,
			size_t max_per_address){}
	void set_page_has_no_game(){}
	void ws_send(PeerInfo::Id peer, const ss_ &data){}
	void ws_close(PeerInfo::Id peer, const ss_ &reason){}
	void set_favicon(const ss_ &png){}
	void set_page_title(const ss_ &name, bool admin){}
	void lan_announce(const ss_ &name, bool account){}
	void set_ws_origins(const ss_ &by, const sv_<ss_> &origins){}
	ss_ health_json(){ return "{}"; }
	void set_has_admin(bool admin){}
	void set_uncounted(PeerInfo::Id peer){}
	// simplified: no HTTP here, so no agent peers ([KIT_AGENTS]); 0 is no peer
	PeerInfo::Id add_local_peer(Sink sink){ return 0; }
	void remove_local_peer(PeerInfo::Id peer){}
	void http_again(const ss_ &path){}
	bool http_take(PeerInfo::Id peer, bool *again){ return true; }
};

// Whether a guest's turn has something to do
static bool guest_waits(const GuestIn &g, int64_t now)
{
	return !g.opened || g.closed || g.over || g.gone_new ||
			((g.left || g.messages > 0) && now >= g.pause_until_us);
}

void PumpThread::run(interface::Thread *thread)
{
	while(!thread->stop_requested()){
		std::deque<In> ops;
		sv_<int> turns;
		{
			std::unique_lock<std::mutex> lock(g_mutex);
			auto due = [&]{
				const int64_t now = interface::os::time_us();
				turns.clear();
				for(auto &pair : g_guests)
					if(guest_waits(pair.second, now))
						turns.push_back(pair.first);
				return !g_in.empty() || !turns.empty() ||
						thread->stop_requested();
			};
			if(!due()){
				bool left = false;
				for(auto &pair : g_guests)
					left |= pair.second.left || pair.second.messages > 0;
				g_cv.wait_for(lock, left ? std::chrono::microseconds(
						GUEST_TURN_PAUSE_US) : std::chrono::milliseconds(500));
				due();
			}
			ops.swap(g_in);
		}
		if(!ops.empty())
			network::access(m_module->m_server, [&](network::Interface *){
				for(auto &op : ops)
					m_module->take(op);
			});
		for(int slot : turns)
			network::access(m_module->m_server, [&](network::Interface *){
				m_module->guest_turn(slot);
			});
	}
}

void PumpThread::on_crash(interface::Thread *thread)
{
	m_module->m_server->shutdown(1, "network: the page's stream crashed");
}

extern "C" {
	BUILDAT_EXPORT void* createModule_network(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
