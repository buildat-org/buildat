// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
#include "core/log.h"
#include "client/state.h"
#include "client/app.h"
#include "client/config.h"
#include "client/wss.h"
#include "interface/tcpsocket.h"
#include "interface/address.h"
#include "interface/packet_stream.h"
#include "interface/protocol.h"
#include "interface/sha1.h"
#include "interface/fs.h"
#include "interface/os.h"
#include "interface/compress.h"
#include "interface/thread_pool.h"
#include "lua_bindings/replicate.h"
#include "lua_bindings/tree_depth.h"
#include <c55/string_util.h>
#include <c55/os.h> // get_timeofday_us()
#include <cstdlib>
#include <cstdio>
#include <mutex>
#include <cereal/archives/portable_binary.hpp>
#include <cereal/types/string.hpp>
#include <cereal/types/vector.hpp>
#include <cereal/types/tuple.hpp>
#include <Node.h>
#include <Scene.h>
#include <MemoryBuffer.h>
#include <SmoothedTransform.h>
#include <cstring>
#include <fstream>
#include <algorithm>
#include <deque>
#include <set>
#include <thread>
#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#endif
#include <atomic>

#ifdef _WIN32
	#ifndef WIN32_LEAN_AND_MEAN
		#define WIN32_LEAN_AND_MEAN
	#endif
// Without this some of the network functions are not found on mingw
	#ifndef _WIN32_WINNT
		#define _WIN32_WINNT 0x0501
	#endif
	#include <windows.h>
	#include <winsock2.h>
	#include <ws2tcpip.h>
	#ifdef _MSC_VER
		#pragma comment(lib, "ws2_32.lib")
	#endif
typedef int socklen_t;
#else
	#include <sys/socket.h>
#endif

#define MODULE "__state"
namespace magic = Urho3D;

using magic::Node;
using magic::Component;
using magic::SmoothedTransform;

extern client::Config g_client_config;

namespace client {

// A packet body the server may have compressed; see pack_packet() in
// builtin/client_file. A flag byte says which it is, because zstd on
// incompressible data is larger than the data, so the server sends whichever
// of the two is smaller and says which it sent.
static ss_ unpack_packet(const ss_ &data)
{
	if(data.empty())
		return data;
	if(data[0] == interface::PACKET_PLAIN)
		return data.substr(1);
	if(data[0] != interface::PACKET_ZSTD)
		throw interface::RecordError("The server compressed its files with "
				"method "+itos((int64_t)(uint8_t)data[0])+
				", which this client does not know");
	std::ostringstream os(std::ios::binary);
	interface::decompress_zstd(data.substr(1), os);
	return os.str();
}


// Only components that draw, sound, collide or hold the scene: a component
// is made by the type hash the server sends and its network attributes
// applied, and a LuaScriptInstance's script file runs in the client's own
// Lua state, outside the sandbox ([SECURITY_RUN_1])
static bool replicable(magic::StringHash type)
{
	static const std::set<magic::StringHash> s = []{
		std::set<magic::StringHash> s;
		for(const char *n : {"Octree", "PhysicsWorld", "Zone",
				"Light", "Camera", "StaticModel", "AnimatedModel",
				"AnimationController", "StaticModelGroup",
				"CustomGeometry", "BillboardSet", "ParticleEmitter",
				"RibbonTrail", "DecalSet", "Text3D", "Skybox",
				"Terrain", "RigidBody", "CollisionShape", "Constraint",
				"SoundSource", "SoundSource3D", "SmoothedTransform"})
			s.insert(magic::StringHash(n));
		return s;
	}();
	return s.count(type) != 0;
}

struct CState;

// **The cached files are looked up on a worker** ([CLIENT_FRAME]).
// A game announces thousands of them and this is the only thing in a join
// that is pure disk (it was hashing too, [LOAD_SHOWN]); what it hands back
// to the main thread is which of them have to be asked for and which were
// already there.
struct CheckAnnouncedTask: public interface::thread_pool::Task
{
	CState *state;
	sv_<std::tuple<ss_, ss_>> files;
	ss_ cache_path;
	// Filled by the worker
	sv_<std::tuple<ss_, ss_>> wanted;
	sv_<std::tuple<ss_, ss_, ss_>> cached; // name, hash, path

	CheckAnnouncedTask(CState *state, sv_<std::tuple<ss_, ss_>> &&files,
			const ss_ &cache_path):
		state(state), files(std::move(files)), cache_path(cache_path)
	{}

	bool pre(){ return true; }
	bool thread();
	bool post();
};

struct CState: public State
{
	sp_<interface::TCPSocket> m_socket;
	// A server behind a proxy with TLS: the stream is in a WebSocket over
	// TLS on m_socket (client/wss.h)
	std::unique_ptr<client::Wss> m_wss;
	// The LAN port this client keeps for the local server it started
	// ([LAN_PLAY]), while connected to it
	std::unique_ptr<client::LanRelay> m_lan_relay;
	// And the one on 127.0.0.1 ([MCP_LOCAL_WINDOWS]), its port and the
	// server's address. Not reset()'s: an agent's calls wait through a
	// switch of the game, which this client leaves and rejoins
	std::unique_ptr<client::LanRelay> m_loopback_relay;
	ss_ m_loopback_port;
	ss_ m_loopback_address;
	// m_wss is a pipe, not TLS over m_socket
	bool m_pipe = false;
	interface::InputBuffer m_socket_buffer;
	interface::PacketStream m_packet_stream;
	sp_<app::App> m_app;
	ss_ m_remote_cache_path;
	// What this connection has written into it, against REMOTE_WRITE_MAX
	uint64_t m_remote_written = 0;
	// **A file cache of its own per server** ([CACHE_PER_SERVER], user
	// 2026-11-03, the preference cache_per_server): on, a stored file
	// counts as cached only if its hash is in m_sent, what this server has
	// sent this client (remote/servers/<server>, a hex hash a line), or in
	// m_local, the client's own (add_local_files). Else it is asked for
	// again, into the same store file. See sent_here()
	bool m_per_server = false;
	ss_ m_sent_path;
	set_<ss_> m_sent; // hex
	set_<ss_> m_local; // raw
	ss_ m_tmp_path;
	sm_<ss_, ss_> m_file_hashes; // name -> hash
	set_<ss_> m_waiting_files; // name
	// **What the server says may be handled out of order**
	// (core:unordered, its LatestOnly names), and what has been read off
	// the socket and not yet handled: see handle_socket_buffer()
	set_<ss_> m_unordered;
	std::deque<std::pair<ss_, ss_>> m_parsed;
	// How many at the front of m_parsed the out-of-order pass has looked
	// at; at a core: packet it stops and stays there until that is drained
	size_t m_unordered_scanned = 0;
	// How many were asked for since the wait began, for the progress line
	size_t m_files_asked = 0;
	bool m_tell_after_all_files_transferred_requested = false;
	// The announced files are being read and hashed on a worker; see the
	// core:announce_files handler
	bool m_announce_checking = false;
	// core:run_script that came while announced files were still on their
	// way: a file the server announces alone after connect (luanti's shared
	// client Lua, at its module's start) is not in the wait the server's
	// first scripts are sent after, and a script ran before the file it
	// loads was in ([VL_INV_PARITY])
	sv_<ss_> m_held_scripts;
	// [LOAD_SHOWN]: the connection's first scripts are seconds of one frame
	// on a phone, so they wait m_script_frames frames for the status line
	// saying so to be drawn first
	bool m_scripts_started = false;
	int m_script_frames = 0;
	// And what came after it for the handlers it starts, kept in order
	// until it has run: a game's packets with nobody to take them were lost
	std::deque<std::pair<ss_, ss_>> m_deferred;
	// Connecting is possible only once. After that has happened, the whole
	// state has to be recreated for making a new connection.
	// In actuality the whole client application has to be recreated because
	// otherwise unwanted Lua state remains.
	bool m_connected = false;
	// Set once the connection is gone; see lost_connection()
	bool m_disconnected = false;
	// [SERVE_UPDATE_SMOOTH] 4: the server's network:goodbye, said in place
	// of the connection's end: "1" when it restarts, then why
	ss_ m_goodbye;
	// [DRIVE_WAITS] the last network:sync answer's number
	int64_t m_synced = 0;
	// [COMPAT_BREAK_07] 8a: the server's core:hello, its first packet
	bool m_hello_seen = false;
	// [SERVER_VERSION_SHOWN] its version, for buildat.server_version()
	ss_ m_server_version;
	// **A connection that died without closing** (user, 2026-09-30: the
	// web client froze, saying nothing): a server that sends
	// network:keepalive to an idle peer is heard from every few seconds,
	// so nothing at all for this long is a dead link. Once it has said
	// hello: a connection nothing was sent on yet (the web page's launcher)
	// hears nothing until it says its own
	static const int64_t SILENCE_US = 30000000;
	int64_t m_last_data_us = 0;
	// [JOIN_PROGRESS]'s: what came, and when it last did
	size_t m_received_bytes = 0;
	int64_t m_received_us = 0;
	Arrival m_last_arrival;
	// **And the server hears from this end** ([PEER_TIMEOUT], user
	// 2026-10-04): the same empty packet when nothing has gone for this
	// long, so that the server can drop a peer silent for 60 s (a crashed
	// client, a dropped NAT mapping) and keep an idle one
	// simplified: from update(), so a main thread stalled for a minute is
	// dropped too; a browser's background tab, whose frames stop, is
	// that case
	static const int64_t KEEPALIVE_US = 5000000;
	int64_t m_last_send_us = 0;
	// **What this end has read and not handled, told to the server**
	// ([CHUNK_RELOAD]): the read-ahead below takes the socket dry, so the
	// server's queue for this client looked empty while 64 MB of it waited
	// here, and replicate never held back. The view range stepped up and
	// down for a minute sent every chunk's create and remove, and the
	// client played them back for minutes after, clearing and reloading
	// the world around a player standing still. With the backlog counted
	// the server holds the nodes dirty, and a chunk dropped and wanted
	// again before it goes is not sent at all.
	static const int64_t BACKLOG_REPORT_US = 100000;
	size_t m_backlog_said = 0;
	int64_t m_backlog_said_us = 0;
	// [CLIENT_RESUME] **The server keeps this client's place after a lost
	// connection** (interface/protocol.h): once it has given a token, a lost
	// connection makes the client away (m_away_us) in place of
	// lost_connection(): the app draws nothing and hands on no input
	// (CApp::away_step()), what is read and not handled stays, what is sent
	// waits, and new connections are tried until one goes on where the last
	// was cut, the server refuses, or its time is out.
	// The token stays in here: never logged, stored or given to Lua.
	static const int64_t RESUME_SILENCE_US = 12000000;
	static const int64_t ASK_AGAIN_US = 3000000;
	static const int64_t RESUME_TRY_US = 10000000;
	static const size_t RESUME_UNSENT_BYTES = 256 * 1024;
	interface::ReceivedPackets m_link_got;
	interface::SentPackets m_link_sent;
	ss_ m_token;
	uint64_t m_peer = 0;
	int64_t m_hold_us = 0;
	uint64_t m_got_said = 0; // m_link_got.bytes at the last network:got
	int64_t m_away_us = 0; // since when, or 0
	ss_ m_away_why;
	uint64_t m_tries = 0; // on this token, ever: the proofs' number
	int m_tries_failed = 0; // since m_away_us
	int64_t m_next_try_us = 0;
	int64_t m_last_update_us = 0;
	int64_t m_probe_us = 0; // when an answer was asked for, or 0
	// One new connection, made on a thread that may outlive its use
	struct Attempt
	{
		sp_<interface::TCPSocket> socket;
		std::unique_ptr<client::Wss> wss;
		int64_t start_us = 0;
		// (the thread's, m_connect_result's rule)
		std::atomic<int> result{0};
		ss_ error;
		bool asked = false;
		interface::PacketStream stream;
		interface::InputBuffer in;
	};
	sp_<Attempt> m_attempt;
	// The connect running on a worker ([BOX_PLAYTEST_2] 12). The thread
	// touches m_socket and nothing else of this, and the main thread keeps
	// off the socket while m_connect_result says 0; the result is stored
	// last, so a main thread that reads it as done sees the error with it.
	std::thread m_connect_thread;
	std::atomic<int> m_connect_result{0};
	// Set by connect(), which connect_start() runs on a thread
	std::mutex m_address_mutex;
	ss_ m_address;
	ss_ m_invite; // [KIT_INVITE_LINK] the address's "#invite=", or ""
	ss_ m_connect_error;
	sm_<ss_, std::function<void(const ss_ &, const ss_ &)>> m_packet_handlers;

	CState(sp_<app::App> app):
		m_socket(interface::createTCPSocket()),
		m_app(app),
		m_remote_cache_path(g_client_config.get<ss_>("cache_path")+"/remote"),
		m_tmp_path(g_client_config.get<ss_>("cache_path")+"/tmp")
	{
		m_link_sent.keep = true;
		// Create directory for cached files
		interface::fs::create_directories(m_remote_cache_path);
		interface::fs::create_directories(m_tmp_path);

		setup_packet_handlers();
	}

	~CState()
	{
		leave();
		if(m_connect_thread.joinable())
			m_connect_thread.join();
	}

	// The connect on a worker, so that the frame loop carries on
	// ([BOX_PLAYTEST_2] 12)
	void connect_start(const ss_ &address)
	{
		if(address != m_loopback_address)
			drop_loopback();
		// **A failed connect leaves nothing connected**, so it is not a
		// state to stay in: the result sits at -1 after the caller has
		// read it, and every later attempt was refused as "one is
		// already running" -- so a launcher could start nothing at all
		// after one server that was not there (2026-09-24, the room
		// launching a game after a failed connect to localhost).
		if(m_connect_result.load() < 0 && !m_connected)
			reset();
		if(m_connect_result.load() != 0 || m_connect_thread.joinable()){
			log_w(MODULE, "connect_start(): one is already running");
			return;
		}
		m_connect_error = "";
#ifdef __EMSCRIPTEN__
		// No threads in the web client ([WEB_CLIENT]), and no need of one:
		// its socket is a WebSocket that connect() only starts opening, and
		// what is sent before it is open waits in the browser
		{
			ss_ error;
			const bool ok = connect(address, &error);
			m_connect_error = ok ? ss_() : error;
			m_connect_result.store(ok ? 1 : -1);
			return;
		}
#endif
		m_connect_thread = std::thread([this, address](){
			ss_ error;
			const bool ok = connect(address, &error);
			// The error first, the result last: a main thread that reads
			// the result as done has the error already written
			m_connect_error = ok ? ss_() : error;
			m_connect_result.store(ok ? 1 : -1);
		});
	}

	int connect_poll(ss_ *error)
	{
		const int r = m_connect_result.load();
		if(r == 0)
			return 0;
		if(m_connect_thread.joinable())
			m_connect_thread.join();
		if(error)
			*error = m_connect_error;
		return r;
	}

	void reset()
	{
		log_i(MODULE, "client::State: reset for another connection");
		// Not connected anywhere any more: the address read as the left
		// server's, and what keys on "not connected" -- the launcher's
		// trust colour sample ([TRUST_OVERLAY_LEAVE]) -- never came back
		{
			std::lock_guard<std::mutex> lock(m_address_mutex);
			m_address.clear();
			m_invite.clear();
		}
		if(m_connect_thread.joinable())
			m_connect_thread.join();
		leave();
		resume_over();
		m_link_got = interface::ReceivedPackets();
		m_link_sent = interface::SentPackets();
		m_link_sent.keep = true;
		m_goodbye.clear();
		m_connect_result.store(0);
		m_connect_error = "";
		m_lan_relay.reset();
		m_wss.reset();
		m_pipe = false;
		m_socket = sp_<interface::TCPSocket>(interface::createTCPSocket());
		m_socket_buffer.clear();
		m_parsed.clear();
		m_parsed_bytes = 0;
		m_unordered.clear();
		m_unordered_scanned = 0;
		m_packet_stream = interface::PacketStream();
		// **What the server served under a bundled resource's name goes
		// back to the bundled file** ([SECURITY_RUN_6]): a texture or a
		// style it served as launch_menu's or ui_utils' stayed loaded, and
		// the launcher and its trusted screens drew it after leaving
		sv_<ss_> served;
		for(auto &pair : m_file_hashes)
			served.push_back(pair.first);
		m_file_hashes.clear();
		m_local.clear();
		for(const ss_ &name : served)
			m_app->served_file_forgotten(name);
		m_waiting_files.clear();
		m_held_scripts.clear();
		m_scripts_started = false;
		m_script_frames = 0;
		m_deferred.clear();
		m_tell_after_all_files_transferred_requested = false;
		m_connected = false;
		m_disconnected = false;
		m_hello_seen = false;
		m_server_version.clear();
		m_last_data_us = 0;
		m_received_bytes = 0;
		m_received_us = 0;
		m_last_arrival = Arrival();
		m_last_send_us = 0;
		m_backlog_said = 0;
		m_backlog_said_us = 0;
	}

	void update()
	{
		if(m_disconnected)
			return;
		if(m_away_us != 0)
			return resume_step();
		if(m_script_frames > 0 && --m_script_frames == 0){
			m_scripts_started = true;
			run_held_scripts();
		}
		// The worker owns the socket while a connect runs
		if(m_connect_result.load() == 0 && m_connect_thread.joinable())
			return;
		// **All there is, up to a backlog** (user, 2026-09-30: an answer
		// to a menu came a minute late): a read a frame was 100 KB, a few
		// megabytes a second, and a world arriving faster than that waited
		// in the socket, where nothing can go ahead of it. What is read is
		// handled out of order where the server allows (see
		// handle_socket_buffer()); past READ_AHEAD_BYTES of it not yet
		// handled, the socket is left alone and the server waits, as
		// before.
		for(int i = 0; i < 1000 && backlog_bytes() < READ_AHEAD_BYTES &&
				((m_wss && m_wss->pending()) || m_socket->wait_data(0)); i++){
			if(!read_socket())
				break;
		}
		if(m_disconnected)
			return;
		// A backlog this end has not got round to is not the server's
		// silence
		const int64_t now = get_timeofday_us();
		if(m_last_data_us == 0 || backlog_bytes() >= READ_AHEAD_BYTES)
			m_last_data_us = now;
		const int64_t silence = m_token.empty() ? SILENCE_US : RESUME_SILENCE_US;
		if(m_hello_seen && now - m_last_data_us >= silence)
			return link_lost(ss_()+"nothing from the server in "+
					itos(silence / 1000000)+" s");
		// [CLIENT_RESUME] **Asleep a while** (a phone's page behind
		// another app): a connection the network has since forgotten looks
		// open, so the server is asked for an answer: its network module's
		// own, as its other modules may be busy
		if(!m_token.empty()){
			if(m_last_update_us != 0 && now - m_last_update_us > ASK_AGAIN_US){
				m_probe_us = now;
				send_packet("network:probe", "");
			} else if(m_last_data_us < m_probe_us &&
					now - m_probe_us >= ASK_AGAIN_US)
				return link_lost("no answer from the server");
		}
		m_last_update_us = now;
		if(m_connected && now - m_last_send_us >= KEEPALIVE_US)
			send_packet("network:keepalive", "");
		// **Nothing after the announce is read until it has been checked**
		// ([CLIENT_FRAME]): the packets that follow it -- the scripts that
		// a module's client half is made of -- expect the files to have
		// been asked for, which cannot happen until the worker has said
		// which are missing. The bytes wait in the buffer, and the frame
		// goes on being drawn meanwhile, which is the whole point.
		if(m_announce_checking)
			return;
		// **Whether or not anything new arrived** ([PACKET_STALL]): the
		// drain has a budget now and can leave packets in the buffer, and
		// a buffer that is only drained when the socket has more to say
		// would sit on them until the server spoke again.
		if(!m_socket_buffer.empty() || !m_parsed.empty())
			handle_socket_buffer();
		if(m_connected && !m_disconnected &&
				backlog_bytes() != m_backlog_said &&
				now - m_backlog_said_us >= BACKLOG_REPORT_US){
			m_backlog_said = backlog_bytes();
			m_backlog_said_us = now;
			send_packet("network:backlog", itos(m_backlog_said));
		}
	}

	int64_t away_since_us()
	{
		return m_away_us;
	}

	void give_up()
	{
		if(m_away_us != 0)
			lost_connection(m_away_why);
	}

	// Gone for good: the server need not keep the place
	void leave()
	{
		if(m_token.empty())
			return;
		if(m_away_us == 0 && !m_disconnected){
			interface::send_at_once_fd(m_socket->fd());
			send_packet("network:leaving", "");
		}
		m_token.clear();
	}

	void resume_over()
	{
		m_attempt.reset();
		m_away_us = m_probe_us = m_last_update_us = 0;
		m_token.clear();
		m_tries = m_got_said = 0;
	}

	// The connection is gone, or nothing comes through it
	void link_lost(const ss_ &why)
	{
		// What came before the end first: a goodbye, a refusal's
		if(!parse_socket_buffer())
			return;
		if(m_token.empty() || !m_goodbye.empty()){
			handle_socket_buffer();
			return lost_connection(why);
		}
		m_link_got.drop_partial(m_socket_buffer);
		m_wss.reset();
		m_socket->close_fd();
		m_away_us = m_next_try_us = get_timeofday_us();
		m_away_why = why;
		m_tries_failed = 0;
		m_probe_us = m_last_update_us = 0;
		log_i(MODULE, "The connection is lost (%s): trying another, for %i s",
				cs(why), (int)(m_hold_us / 1000000));
	}

	void send_got()
	{
		m_got_said = m_link_got.bytes;
		send_packet("network:got", interface::u64s({m_link_got.packets}));
	}

	// An attempt's connect; blocks but on the web
	static void attempt_connect(Attempt &a, const ss_ &host, const ss_ &port,
			const ss_ &ca_path)
	{
		if(!a.socket->connect_fd(host, port))
			a.error = "connect failed";
		else if(a.wss)
			a.error = a.wss->start(host, port, ca_path);
		a.result.store(a.error.empty() ? 1 : -1);
	}

	void attempt_start()
	{
		const ss_ address = get_address();
		ss_ host, port;
		sp_<Attempt> a = std::make_shared<Attempt>();
		a->start_us = get_timeofday_us();
		a->socket.reset(interface::createTCPSocket());
		m_attempt = a;
		if(client::parse_secure_address(address, &host, &port)){
#ifndef __EMSCRIPTEN__
			a->wss.reset(client::create_wss(a->socket.get()));
#endif
		} else {
			interface::split_host_port(address, &host, &port, "29500");
		}
#ifdef __EMSCRIPTEN__
		attempt_connect(*a, host, port, "");
#else
		const char *ca = getenv("BUILDAT_CA_FILE");
		const ss_ ca_path = ca ? ss_(ca) : g_client_config.get<ss_>(
				"share_path")+"/client/core/network/ca-bundle.pem";
		std::thread([a, host, port, ca_path](){
			attempt_connect(*a, host, port, ca_path);
		}).detach();
#endif
	}

	// Its hello, and whose place it asks for
	void attempt_ask(Attempt &a)
	{
		interface::Hello hello = interface::Hello::own();
		hello.features.push_back(interface::RESUMING);
		const ss_ fields = interface::u64s({m_peer, ++m_tries,
				m_link_got.packets, m_link_got.bytes});
		auto send = [&](const ss_ &packet, bool droppable){
			write_link(*a.socket, a.wss.get(), packet);
		};
		a.stream.output("core:hello", interface::hello_data(hello), send);
		a.stream.output("network:resume", fields+
				interface::resume_proof(m_token, fields), send);
	}

	// Away: the attempt under way, or the next
	void resume_step()
	{
		const int64_t now = get_timeofday_us();
		if(now - m_away_us >= m_hold_us ||
				m_link_sent.waiting_bytes() > RESUME_UNSENT_BYTES)
			return give_up();
		if(!m_attempt){
			if(now < m_next_try_us)
				return;
			// (the web's asks in this turn: a hidden page has one a minute)
			attempt_start();
		}
		sp_<Attempt> a = m_attempt;
		ss_ why; // this one failed
		ss_ answer, data;
		const int result = a->result.load();
		if(result < 0){
			why = a->error;
		} else if(result > 0){
			if(!a->asked){
				a->asked = true;
				a->start_us = now;
				attempt_ask(*a);
			}
			ss_ got;
			if((a->wss && a->wss->pending()) || a->socket->wait_data(0))
				read_link(*a->socket, a->wss.get(), got, &why);
			a->in.append(got);
			try {
				// One at a time: past the answer it is the old stream
				while(answer.empty() && a->stream.input(a->in,
						[&](const ss_ &name, const ss_ &d){
					if(name != "core:hello"){
						answer = name;
						data = d;
					}
				}, 0, 1) > 0);
			} catch(std::exception &e){
				answer = "unreadable";
			}
		}
		if(answer == "network:resumed"){
			sv_<uint64_t> f;
			if(interface::read_u64s(data, 2, 0, &f) &&
					m_link_sent.resume(f[0], f[1]))
				return resumed(*a);
			log_w(MODULE, "The server's count of what it got cannot be gone on "
					"from");
		}
		if(!answer.empty()){
			log_i(MODULE, "The server does not take this client back: %s",
					answer != "network:goodbye" ? cs(answer) : data.size() > 1 ?
					cs(data.substr(1, 256)) : "it does not know it");
			// (no reason in it: the connection's end is it)
			if(answer == "network:goodbye" && data.size() > 1)
				m_goodbye = data.substr(0, 256);
			return give_up();
		}
		if(why.empty() && now - a->start_us >= RESUME_TRY_US)
			why = "no answer";
		if(why.empty())
			return;
		// 1, 2, 4, 4, ... s
		m_next_try_us = now + (int64_t)1000000 *
				(1 << std::min(m_tries_failed, 2));
		m_tries_failed++;
		log_v(MODULE, "Not back yet: %s", cs(why));
		m_attempt.reset();
	}

	// The attempt's connection is this client's now
	void resumed(Attempt &a)
	{
		const int64_t now = get_timeofday_us();
		log_i(MODULE, "Back on the server after %.1f s; %zu bytes sent again",
				(now - m_away_us) / 1e6, m_link_sent.waiting_bytes());
		m_socket = a.socket;
		m_wss = std::move(a.wss);
		if(a.in.size() > 0){
			m_link_got.take(a.in.begin(), a.in.size());
			m_socket_buffer.append(a.in.begin(), a.in.size());
		}
		m_attempt.reset();
		m_away_us = 0;
		m_last_data_us = m_last_send_us = now;
		while(const ss_ *packet = m_link_sent.next())
			write_link(*m_socket, m_wss.get(), *packet);
	}

	// The server is gone: the app goes back to the launcher with why, or
	// shuts down with none under it; see lost_connection() in app.cpp.
	// Without this the socket stays readable at end of file and every frame
	// reads zero bytes and says so, forever.
	void lost_connection(const ss_ &reason)
	{
		if(m_disconnected)
			return;
		m_disconnected = true;
		resume_over();
		const bool restarting = !m_goodbye.empty() && m_goodbye[0] == '1';
		// A server from before the hello reads this client's as a packet it
		// does not know, and drops it, or says its own first, which this
		// cannot read
		const ss_ why = !m_goodbye.empty() ? m_goodbye.substr(1) :
				m_hello_seen ? reason : "The server did not say hello ("+
				reason+"): it may run a Buildat older than 0.7";
		log_w(MODULE, "Disconnected from server: %s", cs(why));
		if(m_app)
			m_app->lost_connection(why, restarting);
	}

	bool connect_host_port(const ss_ &address, const ss_ &port, ss_ *error)
	{
		if(m_connected){
			log_i(MODULE, "client::State: Cannot re-use state for new connection");
			if(error)
				*error = "Cannot re-use state for new connection";
			return false;
		}

		bool ok = m_pipe || m_socket->connect_fd(address, port);
		if(ok && m_wss){
			// BUILDAT_CA_FILE: a check's own CA, as for HTTP (impl/http.cpp)
			const char *ca = getenv("BUILDAT_CA_FILE");
			const ss_ why = m_wss->start(address, port, ca ? ss_(ca) :
					g_client_config.get<ss_>("share_path")+
					"/client/core/network/ca-bundle.pem");
			if(!why.empty()){
				log_w(MODULE, "client::State: %s", cs(why));
				if(error)
					*error = why;
				m_socket->close_fd();
				return false;
			}
		}
		if(ok){
			log_i(MODULE, "client::State: Connect succeeded (%s:%s)",
					cs(address), cs(port));
			m_connected = true;
			// Speak first, so that the server's network module knows this
			// for a native client at once instead of after its quiet wait
			// for a browser's request ([WEB_CLIENT]): the hello. On the
			// connect worker this is safe for the reason m_socket is: the
			// main thread keeps off until the result is stored.
			send_packet("core:hello",
					interface::hello_data(interface::Hello::own()));
			// What this end sends by itself, named before a game's Lua
			// runs: one that used the names up (MAX_PACKET_TYPES) would
			// make these sends throw, with nobody to catch it. Defined to
			// the server with the next packet.
			for(const char *name : {"network:keepalive", "network:backlog",
					"network:sync", "core:request_files",
					"core:all_files_transferred", "accounts:owner_token",
					"launch:untrusted", "accounts:agent_token",
					"network:got", "network:leaving", "network:probe"})
				m_packet_stream.m_outgoing_types.get(name);
		} else {
			log_i(MODULE, "client::State: Connect failed (%s:%s)",
					cs(address), cs(port));
			if(error)
				*error = "Connect failed";
		}
		return ok;
	}

	ss_ get_address()
	{
		std::lock_guard<std::mutex> lock(m_address_mutex);
		return m_address;
	}

	ss_ get_server_version()
	{
		return m_server_version;
	}

	// accounts:owner_token sent on this connection
	bool m_owner_sent = false;

	ss_ get_loopback_port()
	{
		return m_loopback_port;
	}

	void drop_loopback()
	{
		m_loopback_relay.reset();
		m_loopback_port.clear();
		m_loopback_address.clear();
	}

	ss_ take_invite()
	{
		std::lock_guard<std::mutex> lock(m_address_mutex);
		ss_ s;
		s.swap(m_invite);
		return s;
	}

	// [KIT_INVITE_LINK] "http://host[:port]/#invite=<SECRET>", what a server
	// hands out, is an address too: its secret is kept apart from the
	// address, which is logged, shown and sent to a Starport
	bool connect(const ss_ &given, ss_ *error)
	{
		ss_ address = given, invite;
		const size_t hash = address.find('#');
		if(hash != ss_::npos){
			if(address.compare(hash, 8, "#invite=") == 0)
				invite = address.substr(hash + 8);
			address.resize(hash);
		}
		interface::Url url;
		if(interface::parse_url(address, &url) && url.scheme == "http")
			address = interface::join_host_port(url.host, url.port);
		{
			std::lock_guard<std::mutex> lock(m_address_mutex);
			m_address = address;
			m_invite = invite;
		}
		m_owner_sent = false;
		// **One store for every server** ([CACHE_GC], user 2026-11-03:
		// servers reuse media, and per address the same 95 MB was kept up
		// to five times): a file is kept under its sha1 only once its
		// content was checked against it (file_contents), so a server
		// cannot put a wrong file under another's hash. It was a store per
		// server ([SECURITY_RUN_1]): a client asks only for what it does
		// not have, so a server can tell which of another server's files
		// this client holds. What a connection may write is bounded
		// (file_contents)
		m_remote_written = 0;
		// [CACHE_PER_SERVER] Named as the store per server was: this
		// machine's own servers are one, the launcher's game being on a new
		// port each time
		m_per_server = m_app && m_app->cache_per_server();
		m_sent.clear();
		if(m_per_server){
			ss_ name = "local";
			if(address.compare(0, 10, "localhost:") != 0 &&
					address.compare(0, 10, "127.0.0.1:") != 0 &&
					address.compare(0, 6, "[::1]:") != 0 &&
					address.compare(0, 5, "pipe:") != 0){ // (a "tab:" is not)
				name = "server_"+address;
				for(char &c : name)
					if(!(isalnum((unsigned char)c) || c == '-' || c == '.'))
						c = '_';
			}
			interface::fs::create_directories(m_remote_cache_path+"/servers");
			m_sent_path = m_remote_cache_path+"/servers/"+name;
			std::ifstream f(m_sent_path);
			for(ss_ line; std::getline(f, line);)
				m_sent.insert(line);
			interface::fs::touch(m_sent_path); // [CACHE_GC] used
		}
		if(address.empty()){
			if(error)
				*error = "Cannot connect to an empty address";
			return false;
		}
		ss_ host;
		ss_ port;
#if defined(_WIN32) || defined(__EMSCRIPTEN__)
		// "pipe:<path>": a local server boxed in an AppContainer
		// ([PROCESS_SANDBOX] B 2), which loopback does not reach; on the
		// web the page's own server ([WEB_LOCAL_SERVER])
		if(address.compare(0, 5, "pipe:") == 0){
			m_pipe = true;
			m_wss.reset(client::create_pipe_stream());
			return connect_host_port(address.substr(5), "", error);
		}
#endif
#ifdef __EMSCRIPTEN__
		// [TAB_HOST] "tab:<the game's id>": a server in another browser's
		// page, by the stream the page has opened to it (tab_host.js)
		if(address.compare(0, 4, "tab:") == 0){
			m_pipe = true;
			m_wss.reset(client::create_pipe_stream());
			return connect_host_port(address.substr(4), "", error);
		}
#endif
		// "https://host": a server behind a proxy with TLS. The web
		// client's socket is a secure WebSocket on an https page already.
		if(client::parse_secure_address(address, &host, &port)){
#ifndef __EMSCRIPTEN__
			m_wss.reset(client::create_wss(m_socket.get()));
#endif
			return connect_host_port(host, port, error);
		}
		if(!interface::split_host_port(address, &host, &port, "29500")){
			if(error)
				*error = "Not an address: \""+address+"\"";
			return false;
		}
		return connect_host_port(host, port, error);
	}

	static void write_link(interface::TCPSocket &socket, client::Wss *wss,
			const ss_ &data)
	{
		if(wss)
			wss->send(data);
		else
			socket.send_fd(data);
	}

	void send_raw(const ss_ &packet)
	{
		m_link_sent.add(packet);
		if(m_away_us != 0)
			return; // resumed() sends it
		m_link_sent.next();
		m_link_sent.limit(RESUME_UNSENT_BYTES);
		m_last_send_us = get_timeofday_us();
		write_link(*m_socket, m_wss.get(), packet);
	}

	void send_packet(const ss_ &name, const ss_ &data)
	{
		log_v(MODULE, "send_packet(): name=%s", cs(name));
		m_packet_stream.output(name, data,
				[&](const ss_ &packet_data, bool droppable){
			// Nothing is dropped here: the client's socket write blocks and
			// the server is the end that has a queue policy
			send_raw(packet_data);
		});
	}

	// What the worker found: the cached files go to the resource cache and
	// the rest are asked for. See CheckAnnouncedTask.
	// **What the wait for the files is at** (user, 2026-09-30): a game of
	// thousands of files is a minute on a phone of a screen nothing draws
	// on, since nothing runs until they are in. The client's loading
	// screen says how far it is ([JOIN_STRIPES]), on both builds.
	void show_file_progress()
	{
		const size_t left = m_waiting_files.size();
		if(left != 0 && left % 100 != 0 && left != m_files_asked)
			return;
		const size_t got = m_files_asked - left;
		// Not over the game once it runs: a file a module announces then
		// waits behind the map, and the line stood over the world
		// ("0 of 1 files", a minute)
		if(!m_scripts_started && left != 0)
			join_screen("'files', "+itos((int)got)+", "+
					itos((int)m_files_asked));
		if(left != 0)
			log_v(MODULE, "files: %zu of %zu", got, m_files_asked);
	}

	// The client's loading screen (ui_utils' join_screen, through
	// client/api.lua); args is the Lua argument list
	void join_screen(const ss_ &args)
	{
		if(m_app)
			m_app->run_script_no_sandbox("__buildat_join_screen("+args+")");
	}

	void run_held_scripts()
	{
		if(!m_waiting_files.empty() || m_announce_checking ||
				m_held_scripts.empty())
			return;
		// update() calls this again when the frames are counted down
		if(!m_scripts_started){
			if(m_script_frames == 0){
				join_screen("'starting'");
				m_script_frames = 2;
			}
			return;
		}
		sv_<ss_> scripts;
		scripts.swap(m_held_scripts);
		for(const ss_ &script : scripts){
			if(m_app)
				m_app->run_script(script);
		}
		join_screen("'done'");
		// Ahead of what has been read since, in the order they came
		for(auto it = m_deferred.rbegin(); it != m_deferred.rend(); ++it){
			m_parsed_bytes += it->second.size();
			m_parsed.push_front(std::move(*it));
		}
		m_deferred.clear();
		m_unordered_scanned = 0;
	}

	void announce_checked(CheckAnnouncedTask &task)
	{
		m_announce_checking = false;
		for(const auto &entry : task.cached){
			// Let Lua resource wrapper know that this happened so it can
			// update the copy made for Urho3D's resource cache
			m_app->file_updated_in_cache(std::get<0>(entry),
					std::get<1>(entry), std::get<2>(entry));
		}
		if(m_waiting_files.empty())
			m_files_asked = 0;
		// [LOAD_SHOWN]: not what an earlier announce's request still waits
		// for. A server announces its files at the connect and a module's
		// again as it loads them (the Luanti media, thousands), all before
		// the first arrives, and each was sent twice: on a phone a minute
		// of a status line that did not move.
		// simplified: a file changed between the two comes as it is now,
		// under the hash its packet says
		sv_<interface::FileHash> wanted;
		for(const auto &pair : task.wanted){
			if(m_waiting_files.insert(std::get<0>(pair)).second)
				wanted.push_back(interface::FileHash{std::get<0>(pair),
						std::get<1>(pair)});
		}
		m_files_asked += wanted.size();
		show_file_progress();
		log_i(MODULE, "%zu of %zu announced files are cached, %zu asked for",
				task.cached.size(), task.cached.size() + task.wanted.size(),
				wanted.size());
		if(!wanted.empty()){
			std::ostringstream os(std::ios::binary);
			{
				cereal::PortableBinaryOutputArchive ar(os);
				ar(wanted);
			}
			send_packet("core:request_files", os.str());
		}
		// The answer that was held back while this was being checked
		if(m_tell_after_all_files_transferred_requested &&
				m_waiting_files.empty())
			send_packet("core:all_files_transferred", "");
		run_held_scripts();
	}

	// [CACHE_PER_SERVER] Whether a stored file of this hash may count as
	// this server's
	bool sent_here(const ss_ &file_hash)
	{
		return !m_per_server || m_local.count(file_hash) ||
				m_sent.count(interface::sha1::hex(file_hash));
	}

	ss_ get_file_path(const ss_ &name, ss_ *dst_file_hash)
	{
		auto it = m_file_hashes.find(name);
		if(it == m_file_hashes.end())
			return "";
		const ss_ &file_hash = it->second;
		ss_ file_hash_hex = interface::sha1::hex(file_hash);
		ss_ path = m_remote_cache_path+"/"+file_hash_hex;
		// [CACHE_PER_SERVER] Not sent by this server yet: a path that is
		// never there, as the store's would be for a file on its way, so
		// neither the resource route nor get_file_content reads another
		// server's copy
		if(!sent_here(file_hash))
			path += ".unsent";
		if(dst_file_hash != nullptr)
			*dst_file_hash = file_hash;
		return path;
	}

	void get_received(size_t *bytes, int64_t *last_us)
	{
		*bytes = m_received_bytes;
		*last_us = m_received_us;
	}

	Arrival get_last_arrival()
	{
		return m_last_arrival;
	}

	size_t get_backlog_bytes()
	{
		return backlog_bytes();
	}

	ss_ get_pending()
	{
		ss_ r;
		auto add = [&](const char *what, size_t n){
			if(n)
				r += ss_(r.empty() ? "" : ", ")+what+" "+itos((int)n);
		};
		add("files asked for", m_waiting_files.size());
		add("announced files being checked", m_announce_checking ? 1 : 0);
		add("scripts held for files", m_held_scripts.size());
		add("packets read and not handled", m_parsed.size() + m_deferred.size());
		add("bytes of a packet arriving", m_socket_buffer.size());
		return r;
	}

	int64_t get_synced()
	{
		return m_synced;
	}

	bool get_in_flight(ss_ *name, size_t *have, size_t *size)
	{
		return m_packet_stream.in_flight(m_socket_buffer, name, have, size);
	}

	void arrived(const ss_ &kind, const ss_ &name)
	{
		m_last_arrival = Arrival();
		m_last_arrival.t = get_timeofday_us();
		m_last_arrival.kind = kind;
		m_last_arrival.name = name;
	}

	// A chunk's node is "static_(x, y, z)" (voxelworld's create_chunk_node)
	// A replicated node's attributes read, and the node put back under its
	// old parent if they moved it past MAX_TREE_DEPTH
	// ([REPLICATE_TREE_DEPTH]): a server's chain, or a deep subtree moved,
	// overflowed the stack in the engine's recursions over a tree. Logged
	// once a packet kind; a chain past the cap is refused a node at a time.
	bool m_deep_create_logged = false;
	bool m_deep_move_logged = false;
	void read_node_delta(Node *node, magic::MemoryBuffer &msg,
			const char *packet, bool &logged)
	{
		magic::WeakPtr<Node> old_parent(node->GetParent());
		node->ReadDeltaUpdate(msg);
		if(node->GetParent() == old_parent.Get())
			return;
		if(lua_bindings::tree_depth(node, MAX_TREE_DEPTH) +
				lua_bindings::tree_height(node, MAX_TREE_DEPTH) <=
				MAX_TREE_DEPTH)
			return;
		Node *back = old_parent.Get();
		(back ? back : m_app->get_scene())->AddChild(node);
		if(!logged)
			log_w(MODULE, "%s: node %u refused: past %i levels deep; later"
					" ones not logged", packet, node->GetID(), MAX_TREE_DEPTH);
		logged = true;
	}

	void node_arrived(Node *node)
	{
		int x, y, z;
		if(sscanf(node->GetName().CString(), "static_(%d, %d, %d)",
				&x, &y, &z) != 3)
			return;
		arrived("chunk", "");
		m_last_arrival.x = x;
		m_last_arrival.y = y;
		m_last_arrival.z = z;
	}

	void add_local_files(const sv_<std::pair<ss_, ss_>> &name_paths)
	{
		// Under the hash of what was read, as a server's file is
		for(const auto &np : name_paths){
			std::ifstream f(np.second, std::ios::binary);
			if(!f.good())
				throw Exception(ss_()+"Could not open file: "+np.second);
			const ss_ content((std::istreambuf_iterator<char>(f)),
					std::istreambuf_iterator<char>());
			const ss_ hash = interface::sha1::calculate(content);
			const ss_ path = m_remote_cache_path+"/"+
					interface::sha1::hex(hash);
			// Whole or not at all: CheckAnnouncedTask takes it as it is
			interface::fs::write_file(path, content);
			m_file_hashes[np.first] = hash;
			m_local.insert(hash); // [CACHE_PER_SERVER] no list
			m_app->file_updated_in_cache(np.first, hash, path);
		}
	}

	ss_ get_file_content(const ss_ &name)
	{
		ss_ file_hash;
		ss_ path = get_file_path(name, &file_hash);
		std::ifstream f(path, std::ios::binary | std::ios::ate);
		if(!f.good())
			throw Exception(ss_()+"Could not open file: "+path);
		// In one read of its size: through a stream iterator VoxeLibre's
		// 30 MB voxel registry was seconds on the web ([REGISTRY_FILE])
		ss_ file_content((size_t)f.tellg(), '\0');
		f.seekg(0);
		if(!f.read(&file_content[0], file_content.size()))
			throw Exception(ss_()+"Could not read file: "+path);
		ss_ file_hash2 = interface::sha1::calculate(file_content);
		if(file_hash != file_hash2){
			log_e(MODULE, "Opened file differs in hash: \"%s\": "
					"requested %s, actual %s", cs(name),
					cs(interface::sha1::hex(file_hash)),
					cs(interface::sha1::hex(file_hash2)));
			throw Exception(ss_()+"Invalid file content: "+path);
		}
		return file_content;
	}

	static const size_t READ_AHEAD_BYTES = 64 * 1024 * 1024;
	size_t m_parsed_bytes = 0;

	size_t backlog_bytes() const
	{
		return m_socket_buffer.size() + m_parsed_bytes;
	}

	// What came onto `got`: > 0 some, 0 none now, < 0 the connection is gone
	// and `why` says why
	static int read_link(interface::TCPSocket &socket, client::Wss *wss,
			ss_ &got, ss_ *why)
	{
		if(wss)
			return wss->read(got, why);
		char buf[100000];
		const ssize_t r = recv(socket.fd(), buf, sizeof buf, 0);
		if(r > 0){
			got.append(buf, r);
			return 1;
		}
		if(r == -1 && (errno == EINTR || errno == EAGAIN ||
				errno == EWOULDBLOCK))
			return 0;
		*why = r == 0 ? ss_("the server closed the connection") :
				ss_()+"receive failed: "+strerror(errno);
		return -1;
	}

	// Whether something was read and more may be waiting
	bool read_socket()
	{
		ss_ got, why;
		const int n = read_link(*m_socket, m_wss.get(), got, &why);
		if(n < 0)
			link_lost(why);
		if(n <= 0)
			return false;
		log_d(MODULE, "Received %zu bytes", got.size());
		m_last_data_us = m_received_us = get_timeofday_us();
		m_received_bytes += got.size();
		m_link_got.take(got.data(), got.size());
		m_socket_buffer.append(got);
		if(!m_token.empty() && m_link_got.bytes - m_got_said >=
				interface::RESUME_GOT_BYTES)
			send_got();
		return !m_disconnected;
	}

	// What has come, into packets; false where that ended the session
	bool parse_socket_buffer()
	{
		// A packet whose type this end cannot name used to come out of
		// input() uncaught and abort the client, where the server logs a
		// warning for the same event: one side's oddity was the other side's
		// SIGABRT. It cannot be read past -- the type numbers are defined on
		// the wire before first use, so an unknown one means the stream is
		// no longer being read where packets start -- so the session ends
		// and says why, and the client itself lives.
		// **Read all of it, handle what may go first first** (user,
		// 2026-09-30: an answer to a menu waited a minute): a world arriving
		// faster than this handles it is a backlog here, where the server's
		// queue for this client is empty and cannot put anything ahead.
		// Reading is cheap and in order; handling is what the budget is for.
		// What the server named unordered is handled at once, in its own
		// order, and the rest in theirs, as far as the budget goes.
		try {
			m_packet_stream.input(m_socket_buffer,
			[&](const ss_ &name, const ss_ &data){
				if(!m_hello_seen){
					// The server's hello first, or it is not one this plays
					// with; the goodbye it sends after says why
					if(name != "core:hello")
						throw interface::UnknownPacketReceived(
								name+" before a hello");
					const interface::Hello h = interface::hello_of(data);
					m_hello_seen = true;
					// The server's own words: as long as the refusal
					// quotes them
					m_server_version = h.version.substr(0, 40);
					log_i(MODULE, "The server: Buildat %s, protocol %u-%u",
							cs(h.version), h.protocol_min, h.protocol_max);
					const ss_ refusal = interface::hello_refusal(h, "server");
					if(!refusal.empty())
						throw interface::RecordError(refusal);
					// Nothing to go on with there
					if(std::find(h.features.begin(), h.features.end(),
							"resume") == h.features.end()){
						m_link_sent.keep = false;
						m_link_sent.forget();
					}
					return;
				}
				// The stream's own, no handler's and in no record of what
				// came
				sv_<uint64_t> f;
				if(name == "network:resume_token"){
					if(m_pipe || !interface::read_u64s(data, 2,
							interface::RESUME_TOKEN_BYTES, &f))
						return;
					m_peer = f[0];
					m_hold_us = std::min<uint64_t>(f[1], 3600000) * 1000;
					m_token = data.substr(2 * 8);
					send_got();
					return;
				}
				if(name == "network:got"){
					if(!interface::read_u64s(data, 1, 0, &f) ||
							!m_link_sent.confirm(f[0]))
						throw interface::UnknownPacketReceived(
								"it got what was not sent");
					return;
				}
				// (known before its turn: link_lost())
				if(name == "network:goodbye")
					m_goodbye = data.substr(0, 256);
				m_parsed.emplace_back(name, data);
				m_parsed_bytes += data.size();
			});
		} catch(interface::UnknownPacketReceived &e){
			m_socket_buffer.clear();
			lost_connection(ss_()+"the server sent something this cannot "
					"read: "+e.what());
			return false;
		} catch(interface::RecordError &e){
			m_socket_buffer.clear();
			lost_connection(e.what());
			return false;
		}
		return true;
	}

	void handle_socket_buffer()
	{
		if(!parse_socket_buffer())
			return;
		auto dispatch = [&](std::pair<ss_, ss_> &p){
			// A sync's answer is behind what it followed, held ones too
			if(!m_held_scripts.empty() &&
					p.first.compare(0, 5, "core:") != 0 &&
					(p.first.compare(0, 8, "network:") != 0 ||
					(p.first == "network:sync" && !m_deferred.empty()))){
				m_deferred.push_back(std::move(p));
				return;
			}
			try {
				handle_packet(p.first, p.second);
			} catch(interface::RecordError &e){
				// Another major of a record, or a hash or a compression
				// this does not know: the join cannot go on
				lost_connection(e.what());
			} catch(std::exception &e){
				log_w(MODULE, "Exception on handling packet: %s", e.what());
			}
		};
		// **Never past a core: packet**: a run_script starts the handlers of
		// what follows it, and an unordered packet taken ahead of it found
		// nobody (the first placement, luanti:player_pos, was lost). Up to
		// the first one, then, and in order from there. Only what arrived
		// since the last pass is looked at: what it left in front holds
		// nothing unordered, and a fence it stopped at is where it stays.
		if(!m_unordered.empty() && m_parsed.size() > 1){
			auto b = m_parsed.begin() + std::min(m_unordered_scanned,
					m_parsed.size());
			auto fence = std::find_if(b, m_parsed.end(),
					[](const std::pair<ss_, ss_> &p){
						return p.first.compare(0, 5, "core:") == 0; });
			auto mid = std::stable_partition(b, fence,
					[&](const std::pair<ss_, ss_> &p){
						return !m_unordered.count(p.first); });
			std::deque<std::pair<ss_, ss_>> first(
					std::make_move_iterator(mid), std::make_move_iterator(fence));
			m_unordered_scanned = mid - m_parsed.begin();
			m_parsed.erase(mid, fence);
			for(auto &p : first){
				m_parsed_bytes -= p.second.size();
				dispatch(p);
			}
		}
		const int64_t budget = packet_drain_us();
		const int64_t t0 = get_timeofday_us();
		while(!m_parsed.empty()){
			std::pair<ss_, ss_> p = std::move(m_parsed.front());
			m_parsed.pop_front();
			if(m_unordered_scanned > 0)
				m_unordered_scanned--;
			m_parsed_bytes -= p.second.size();
			dispatch(p);
			if(m_disconnected)
				break;
			// **An announce stops the drain** until it has been checked:
			// what follows it -- a run_script -- expects its files asked
			// for. The guard in update() is a frame late for packets read
			// in the same go, which a pipe's one big read is (the Wine
			// smoke, 2026-10-03: main/init.lua run with nothing cached)
			if(m_announce_checking)
				break;
			if(budget > 0 && get_timeofday_us() - t0 >= budget)
				break;
		}
	}

	void setup_packet_handlers();

	// **A handler that eats the frame says so, by name**
	// ([PACKET_STALL]): the worst frame on the box is one packet and the
	// profile block over the Lua dispatch names none of them. Five
	// milliseconds is a third of a frame at 60 -- under it nothing is
	// worth a line, over it the name and the byte count are what say
	// which handler to take off the frame.
	static const int64_t SLOW_PACKET_US = 5000;

	// **And how long one update may spend on the buffer** ([PACKET_STALL]):
	// handle_socket_buffer() took every packet the socket had, so a burst
	// of them -- a world arriving, or the object state that comes several
	// times a second -- was one frame however many it was. Twenty
	// milliseconds is a frame at 50 and about a third of what the worst
	// single packet costs on the box; what is left over waits for the next
	// update, which now runs whether or not the socket has more to say.
	// BUILDAT_PACKET_DRAIN_US overrides it and 0 turns the budget off.
	static int64_t packet_drain_us()
	{
		static const int64_t us = []{
			const char *s = getenv("BUILDAT_PACKET_DRAIN_US");
			return s ? (int64_t)atoll(s) : (int64_t)20000;
		}();
		return us;
	}

	void handle_packet(const ss_ &packet_name, const ss_ &data)
	{
		int64_t t0 = get_timeofday_us();
		handle_packet_(packet_name, data);
		int64_t took = get_timeofday_us() - t0;
		if(took >= SLOW_PACKET_US)
			log_w(MODULE, "slow packet: %s took %i ms (%zu bytes)",
					cs(packet_name), (int)(took / 1000), data.size());
	}

	void handle_packet_(const ss_ &packet_name, const ss_ &data)
	{
		// A check's record of what came ([KIT_AGENT_VISUALS]: a visitor is
		// never sent an entity's comments): BUILDAT_PACKET_DUMP=<file>
		// appends each packet's name, size and body as it came
		static FILE *dump = []{
			const char *p = getenv("BUILDAT_PACKET_DUMP");
			return p && *p ? fopen(p, "ab") : nullptr;
		}();
		if(dump){
			fprintf(dump, "\n%s %zu\n", packet_name.c_str(), data.size());
			fwrite(data.data(), 1, data.size(), dump);
			fflush(dump);
		}
		// The connection's own (keepalives) are not something that came,
		// and another packet does not hide a file or a chunk for a second:
		// a Luanti world's object packets come every tick. The handlers
		// below say what a file or a chunk was.
		if(packet_name.compare(0, 8, "network:") != 0 &&
				(m_last_arrival.kind == "" || m_last_arrival.kind == "other" ||
				get_timeofday_us() - m_last_arrival.t > 1000000))
			arrived("other", packet_name);
		auto it = m_packet_handlers.find(packet_name);
		if(it == m_packet_handlers.end()){
			// Pass forward
			m_app->handle_packet(packet_name, data);
		} else {
			// Use handler
			auto &handler = it->second;
			handler(packet_name, data);
			// ([KIT_STILL_FRAMES] what changes the scene or a resource with
			// no script's handler)
			if(packet_name.compare(0, 10, "replicate:") == 0 ||
					packet_name == "core:file_contents")
				m_app->wake();
		}
	}
};

void CState::setup_packet_handlers()
{
	m_packet_handlers["network:keepalive"] =
			[](const ss_ &packet_name, const ss_ &data){};

	// [DRIVE_WAITS] the server's answer to a drive's network:sync: what
	// either end sent before it has been handled
	m_packet_handlers["network:sync"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		m_synced = atoll(data.substr(0, 20).c_str());
	};

	m_packet_handlers["network:goodbye"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		m_goodbye = data.substr(0, 256);
	};

	m_packet_handlers["core:unordered"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		sv_<ss_> names;
		std::istringstream is(data, std::ios::binary);
		{
			cereal::PortableBinaryInputArchive ar(is);
			ar(names);
		}
		m_unordered = set_<ss_>(names.begin(), names.end());
		m_unordered_scanned = 0;
		log_v(MODULE, "%zu packet names may be handled out of order",
				names.size());
	};

	// **Its LAN port is this client's** ([LAN_PLAY]): the local server,
	// boxed and reached by its pipe, opened to the LAN; "<address> <port>".
	// Only from that server, and only this machine's LAN address and the
	// pipe's own port. Or 127.0.0.1, for an agent's tool on this machine
	// ([MCP_LOCAL_WINDOWS], accounts.cpp's open_loopback()): the pipe's port,
	// or the next one that is free if another program has taken it.
	m_packet_handlers["core:lan_relay"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		const ss_ address = get_address();
		const size_t sp = data.find(' ');
		if(!m_pipe || address.compare(0, 5, "pipe:") != 0 ||
				sp == ss_::npos)
			return;
		const ss_ lan = data.substr(0, sp);
		const ss_ port = data.substr(sp + 1);
		const ss_ tail = "buildat-"+port;
		const bool loopback = lan == "127.0.0.1";
		if((!loopback && lan != interface::local_lan_address()) || port.empty() ||
				address.size() < tail.size() ||
				address.compare(address.size() - tail.size(), ss_::npos,
						tail) != 0){
			log_w(MODULE, "core:lan_relay \"%s\" refused", cs(data));
			return;
		}
		ss_ error;
		for(int i = 0; loopback && !m_loopback_relay && i < 10; i++){
			m_loopback_port = itos(atoi(port.c_str()) + i);
			m_loopback_relay.reset(client::start_lan_relay(lan,
					m_loopback_port, address.substr(5), &error));
			if(m_loopback_relay)
				log_i(MODULE, "Listening at %s:%s for the local server",
						cs(lan), cs(m_loopback_port));
			else
				log_w(MODULE, "Loopback relay: %s", cs(error));
		}
		if(loopback){
			if(m_loopback_relay)
				m_loopback_address = address;
			else
				m_loopback_port.clear();
			return;
		}
		m_lan_relay.reset(client::start_lan_relay(lan, port,
				address.substr(5), &error));
		if(m_lan_relay)
			log_i(MODULE, "Listening at %s:%s for the local server",
					cs(lan), cs(port));
		else
			log_w(MODULE, "LAN relay: %s", cs(error));
	};

	m_packet_handlers["core:run_script"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		log_i(MODULE, "Asked to run script:\n----\n%s\n----", cs(data));
		if(!m_waiting_files.empty() || m_announce_checking ||
				!m_held_scripts.empty() || !m_scripts_started){
			log_i(MODULE, "The script waits for %zu files still coming",
					m_waiting_files.size());
			m_held_scripts.push_back(data);
			run_held_scripts();
			return;
		}
		if(m_app)
			m_app->run_script(data);
	};

	// Every file the server has, in one packet: the whole set at connect, and
	// one entry when a file changes while connected. What is not cached is
	// asked for in one packet back, so that a game of a few thousand files is
	// a handful of packets and not a few thousand.
	m_packet_handlers["core:announce_files"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		sv_<interface::FileHash> announced;
		std::istringstream is(unpack_packet(data), std::ios::binary);
		{
			cereal::PortableBinaryInputArchive ar(is);
			ar(announced);
		}
		sv_<std::tuple<ss_, ss_>> files;
		for(interface::FileHash &f : announced)
			files.emplace_back(std::move(f.name), std::move(f.hash));
		log_v(MODULE, "Server announces %zu files", files.size());
		// Our own server: say so, once per connection, with the token it
		// was started with. The server's first packet is this one, so the
		// connection is up by now.
		if(!m_owner_sent){
			m_owner_sent = true;
			const ss_ token = m_app->owner_token_for(get_address());
			if(!token.empty()){
				send_packet("accounts:owner_token", token);
				send_packet("launch:untrusted", m_app->local_server_launch());
			}
			// [KIT_AGENT_VISUALS] 3: to the server it was given for only
			if(!g_agent_token.empty() && get_address() == g_agent_address)
				send_packet("accounts:agent_token", g_agent_token);
		}
		// The names and their hashes are the main thread's, because
		// get_file_path() answers out of this the moment anything asks
		for(const auto &pair : files)
			m_file_hashes[std::get<0>(pair)] = std::get<1>(pair);
		// **Reading and hashing the cache is not the frame's work**
		// ([CLIENT_FRAME]): a VoxeLibre server announces five and a half
		// thousand files and checking them took **975 ms of one frame**
		// at every join. It is disk and arithmetic and nothing else, so it
		// goes to a worker; what comes back to the main thread is the list
		// to ask for and the cached ones to tell the resource cache about.
		m_announce_checking = true;
		interface::thread_pool::ThreadPool *pool =
				m_app ? m_app->get_thread_pool() : nullptr;
		// [CACHE_PER_SERVER] What this server has not sent is asked for,
		// whatever is in the store
		sv_<std::tuple<ss_, ss_>> unsent;
		if(m_per_server){
			sv_<std::tuple<ss_, ss_>> rest;
			for(auto &pair : files)
				(sent_here(std::get<1>(pair)) ? rest : unsent).push_back(
						std::move(pair));
			files.swap(rest);
		}
		up_<CheckAnnouncedTask> task(new CheckAnnouncedTask(
				this, std::move(files), m_remote_cache_path));
		task->wanted = std::move(unsent);
		if(pool){
			pool->add_task(std::move(task));
		} else {
			// No pool (a client that never started one): the old way,
			// which is correct and slow
			while(!task->thread());
			while(!task->post());
		}
	};

	m_packet_handlers["core:tell_after_all_files_transferred"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		// While the announced files are still being checked nothing is
		// known to be missing yet, and answering now would be answering
		// for a list that has not been made
		if(m_waiting_files.empty() && !m_announce_checking){
			send_packet("core:all_files_transferred", "");
		} else {
			m_tell_after_all_files_transferred_requested = true;
		}
	};

	// A bunch of files rather than one: the server packs them to a few
	// kilobytes a packet, because most of a game's files are smaller than the
	// overhead of carrying them one at a time.
	m_packet_handlers["core:file_contents"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		sv_<interface::FileContent> files;
		std::istringstream is(unpack_packet(data), std::ios::binary);
		{
			cereal::PortableBinaryInputArchive ar(is);
			ar(files);
		}
		sv_<interface::FileHash> again;
		for(const interface::FileContent &entry : files){
			const ss_ &file_name = entry.name;
			const ss_ &file_hash = entry.hash;
			const ss_ &file_content = entry.content;
			if(m_waiting_files.count(file_name) == 0){
				log_w(MODULE, "Received file was not requested: %s %s",
						cs(interface::sha1::hex(file_hash)), cs(file_name));
				continue;
			}
			m_waiting_files.erase(file_name);
			arrived("file", file_name);
			show_file_progress();
			// The server does not hash what it reads off disk before sending
			// it, so this is the check that a file is what it was announced
			// as -- and it has to be here anyway, since a file can change
			// between the announce and the request
			ss_ file_hash2 = interface::sha1::calculate(file_content);
			if(file_hash != file_hash2){
				log_w(MODULE, "Requested file differs in hash: \"%s\": "
						"requested %s, actual %s", cs(file_name),
						cs(interface::sha1::hex(file_hash)),
						cs(interface::sha1::hex(file_hash2)));
				continue;
			}
			// simplified: a ceiling per connection, not on the cache: a
			// server sends at most this much a session, and what goes
			// unused is swept ([CACHE_GC])
			static const uint64_t REMOTE_WRITE_MAX =
					(uint64_t)2 * 1024 * 1024 * 1024;
			if(m_remote_written + file_content.size() > REMOTE_WRITE_MAX){
				log_w(MODULE, "The server has sent %s of files this "
						"connection; \"%s\" is not kept", "2 GiB",
						cs(file_name));
				continue;
			}
			m_remote_written += file_content.size();
			ss_ file_hash_hex = interface::sha1::hex(file_hash);
			ss_ path = m_remote_cache_path+"/"+file_hash_hex;
			log_d(MODULE, "Saving %s to %s", cs(file_name), cs(path));
			// Whole or not at all: CheckAnnouncedTask takes it as it is
			if(!interface::fs::write_file(path, file_content)){
				log_w(MODULE, "Could not save \"%s\" to %s", cs(file_name),
						cs(path));
			} else if(m_per_server && m_sent.insert(file_hash_hex).second){
				// [CACHE_PER_SERVER] Sent by this server from now on
				std::ofstream(m_sent_path, std::ios::app) << file_hash_hex
						<< "\n";
			}
			// Let Lua resource wrapper know that this happened so it can
			// update the copy made for Urho3D's resource cache
			m_app->file_updated_in_cache(file_name, file_hash, path);
			// [FILE_TRANSFER_LATENCY] An announce of the file as it is now
			// came ahead of it: file contents go behind the game's packets
			// on a server since then, and an announce does not. Asked
			// again, as the announce would have had it been the later.
			auto h = m_file_hashes.find(file_name);
			if(h != m_file_hashes.end() && h->second != file_hash){
				m_waiting_files.insert(file_name);
				again.push_back(interface::FileHash{file_name, h->second});
			}
		}
		if(!again.empty()){
			std::ostringstream os(std::ios::binary);
			{
				cereal::PortableBinaryOutputArchive ar(os);
				ar(again);
			}
			send_packet("core:request_files", os.str());
		}
		if(m_tell_after_all_files_transferred_requested &&
				m_waiting_files.empty()){
			send_packet("core:all_files_transferred", "");
			m_tell_after_all_files_transferred_requested = false;
		}
		run_held_scripts();
	};

	m_packet_handlers["replicate:create_node"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		// For a reference implementation of this kind of network
		// synchronization, see Urho3D's Network/Connection.cpp

		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint node_id = msg.ReadNetID();
		Node *node = scene->GetNode(node_id);
		if(node && node_id == 1){
			// This is the scene
		} else if(node){
			log_w(MODULE, "replicate:create_node: Node %i (old name=\"%s\")"
					" already exists. This could be due to a node having been"
					" accidentally created on the client side without mode=LOCAL."
					" If a node seems to mysteriously disappear, this is the"
					" reason.",
					node_id, node->GetName().CString());
		} else {
			log_v(MODULE, "Creating node %i", node_id);
			// Add to the root level; it may be moved as we receive the parent
			// attribute
			node = scene->CreateChild(node_id, magic::REPLICATED);
			node->CreateComponent<SmoothedTransform>(magic::LOCAL);
		}
		// Read initial attributes
		read_node_delta(node, msg, "replicate:create_node",
				m_deep_create_logged);
		node_arrived(node);
		// Skip transition to first position
		SmoothedTransform *transform = node->GetComponent<SmoothedTransform>();
		if(transform)
			transform->Update(1.0f, 0.0f);

		// Read initial user variables
		uint num_vars = msg.ReadVLE();
		while(num_vars && !msg.IsEof()){
			auto key = msg.ReadStringHash();
			node->SetVar(key, msg.ReadVariant());
			num_vars--;
		}

		// Read components
		uint num_c = msg.ReadVLE();
		while(num_c && !msg.IsEof()){
			num_c--;

			auto type = msg.ReadStringHash();
			uint c_id = msg.ReadNetID();
			// The rest of the node is not readable past a refused one, so
			// the node ends there
			if(!replicable(type)){
				log_w(MODULE, "replicate:create_node: component type %s is"
						" not one a server may create; node %i ends there",
						type.ToString().CString(), node_id);
				return;
			}

			Component *c = scene->GetComponent(c_id);
			if(!c || c->GetType() != type || c->GetNode() != node){
				if(c){
					log_w(MODULE, "replicate:create_node: Component %i already"
							" exists. This could be due to a component having"
							" been accidentally created on the client side"
							" without mode=LOCAL."
							" If a component seems to mysteriously disappear,"
							" this is the reason.", c_id);
					c->Remove();
				}
				log_v(MODULE, "Creating component %i", c_id);
				c = node->CreateComponent(type, magic::REPLICATED, c_id);
				if(!c){
					log_e(MODULE, "Could not create component %i", c_id);
					return;
				}
			}
			c->ReadDeltaUpdate(msg);
			c->ApplyAttributes();
		}

		lua_State *L = m_app->get_lua();
		lua_bindings::replicate::on_node_created(L, node_id);
	};

	// A component added to a node the client has
	m_packet_handlers["replicate:create_component"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint node_id = msg.ReadNetID();
		auto type = msg.ReadStringHash();
		uint c_id = msg.ReadNetID();
		Node *node = scene->GetNode(node_id);
		if(!node){
			log_w(MODULE, "Out-of-order component %i ignored for node %i",
					c_id, node_id);
			return;
		}
		if(!replicable(type)){
			log_w(MODULE, "replicate:create_component: component type %s is"
					" not one a server may create", type.ToString().CString());
			return;
		}
		Component *c = scene->GetComponent(c_id);
		if(!c || c->GetType() != type || c->GetNode() != node){
			if(c)
				c->Remove();
			c = node->CreateComponent(type, magic::REPLICATED, c_id);
			if(!c){
				log_e(MODULE, "Could not create component %i", c_id);
				return;
			}
		}
		c->ReadDeltaUpdate(msg);
		c->ApplyAttributes();
	};

	m_packet_handlers["replicate:latest_node_data"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint node_id = msg.ReadNetID();
		Node *node = scene->GetNode(node_id);
		if(node){
			log_d(MODULE, "Updating node %i (LatestDataUpdate)", node_id);
			node->ReadLatestDataUpdate(msg);
			node_arrived(node);
			lua_bindings::replicate::on_node_updated(m_app->get_lua(), node_id);
		} else {
			log_w(MODULE, "Out-of-order node data ignored for %i", node_id);
			// Note: Network/Connection.cpp would buffer this
		}
	};

	m_packet_handlers["replicate:latest_component_data"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint c_id = msg.ReadNetID();
		Component *c = scene->GetComponent(c_id);
		if(c){
			log_d(MODULE, "Updating component %i (LatestDataUpdate)", c_id);
			c->ReadLatestDataUpdate(msg);
			c->ApplyAttributes();
		} else {
			log_w(MODULE, "Out-of-order component data ignored for %i", c_id);
			// Note: Network/Connection.cpp would buffer this
		}
	};

	m_packet_handlers["replicate:node_delta_update"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint node_id = msg.ReadNetID();
		Node *node = scene->GetNode(node_id);
		if(node){
			log_d(MODULE, "Updating node %i (DeltaUpdate)", node_id);
			read_node_delta(node, msg, "replicate:node_delta_update",
					m_deep_move_logged);
			node_arrived(node);
			uint num_vars = msg.ReadVLE();
			while(num_vars && !msg.IsEof()){
				auto key = msg.ReadStringHash();
				node->SetVar(key, msg.ReadVariant());
				num_vars--;
			}
			lua_bindings::replicate::on_node_updated(m_app->get_lua(), node_id);
		} else {
			log_w(MODULE, "Out-of-order node data ignored for %i", node_id);
			// Note: Network/Connection.cpp would NOT buffer this
		}
	};

	m_packet_handlers["replicate:component_delta_update"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint c_id = msg.ReadNetID();
		Component *c = scene->GetComponent(c_id);
		if(c){
			c->ReadDeltaUpdate(msg);
			c->ApplyAttributes();
		} else {
			log_w(MODULE, "Out-of-order component data ignored for %i", c_id);
			// Note: Network/Connection.cpp would NOT buffer this
		}
	};

	m_packet_handlers["replicate:remove_node"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint node_id = msg.ReadNetID();
		lua_State *L = m_app->get_lua();
		lua_bindings::replicate::on_node_removed(L, node_id);
		Node *node = scene->GetNode(node_id);
		if(node)
			node->Remove();
	};

	m_packet_handlers["replicate:remove_component"] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
		magic::Scene *scene = m_app->get_scene();
		magic::MemoryBuffer msg(data.c_str(), data.size());
		uint c_id = msg.ReadNetID();
		Component *c = scene->GetComponent(c_id);
		if(c)
			c->Remove();
	};

	m_packet_handlers[""] =
			[this](const ss_ &packet_name, const ss_ &data)
	{
	};
}

bool CheckAnnouncedTask::thread()
{
	for(const auto &pair : files){
		const ss_ &file_name = std::get<0>(pair);
		const ss_ &file_hash = std::get<1>(pair);
		const ss_ path = cache_path+"/"+interface::sha1::hex(file_hash);
		// [LOAD_SHOWN]: there, not read and hashed again. A file is saved
		// under its hash only after its content was checked against it, and
		// whole (fs::write_file); hashing them all was 975 ms natively, and
		// on the web, where there is no worker, a phone's black screen of
		// 15 s at each join.
		// simplified: a copy changed on the disk afterwards is used as it
		// is; deleting the cache directory is the way out
		// A hit marks it used ([CACHE_GC]); one the sweep took in between
		// is asked for again
		const bool cached_is_ok = interface::fs::touch(path) ||
				interface::fs::path_exists(path);
		if(cached_is_ok)
			cached.push_back(std::make_tuple(file_name, file_hash, path));
		else
			wanted.push_back(pair);
	}
	return true;
}

bool CheckAnnouncedTask::post()
{
	state->announce_checked(*this);
	return true;
}

State* createState(sp_<app::App> app)
{
	return new CState(app);
}

ss_ g_agent_token, g_agent_address;
}
// vim: set noet ts=4 sw=4:
