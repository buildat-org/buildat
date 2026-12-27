// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "core/types.h"

namespace interface {
	struct TCPSocket;
}
namespace app {
	struct App;
}

namespace client
{
	typedef size_t PacketType;

	// [LOADING_STRIPES]: the last thing received from the server. kind is
	// "" before anything, "file" (name), "chunk" (x, y, z, its chunk
	// coordinates) or "other" (name, the packet's)
	struct Arrival
	{
		int64_t t = 0; // get_timeofday_us()
		ss_ kind;
		ss_ name;
		int x = 0, y = 0, z = 0;
	};

	struct State
	{
		virtual ~State(){}
		virtual void update() = 0;
		virtual bool connect(const ss_ &address, ss_ *error = nullptr) = 0;
		// The same connect on a worker thread, so that the frame keeps
		// drawing while it runs ([BOX_PLAYTEST_2] 12: the box's watchdog
		// caught the main thread inside connect's select, and the waiting
		// screen froze on whatever it had last drawn). One is in flight at
		// a time -- a client connects once.
		virtual void connect_start(const ss_ &address) = 0;
		// The address connect() or connect_start() was last given, as
		// given: what names the server a game's own storage belongs to
		virtual ss_ get_address() = 0;
		// [KIT_INVITE_LINK] The secret after "#invite=" in the address given
		// to connect(), once; "" after that or without one. get_address()
		// is without it
		virtual ss_ take_invite() = 0;
		// [SERVER_VERSION_SHOWN] The server's Buildat version, as its hello
		// said it; "" before one
		virtual ss_ get_server_version() = 0;
		// [MCP_LOCAL_WINDOWS] The port on 127.0.0.1 this client listens at for
		// the local server it is connected to by a pipe; "" without one
		virtual ss_ get_loopback_port() = 0;
		// Closed: the server goes, or is not to be rejoined
		virtual void drop_loopback() = 0;
		// 0 while it runs, 1 when it is connected, -1 when it failed, with
		// the reason in error. The connect's thread is joined here.
		virtual int connect_poll(ss_ *error = nullptr) = 0;
		virtual void send_packet(const ss_ &name, const ss_ &data) = 0;
		// Returns "" if not found
		virtual ss_ get_file_path(const ss_ &name, ss_ *dst_file_hash = NULL) = 0;
		// Throws exception if not found
		virtual ss_ get_file_content(const ss_ &name) = 0;
		// The connection dropped and the state made ready for another: a
		// menu-only connection left for the launcher ([MENU_CONTEXT]); what
		// the sandbox kept is client/sandbox.lua's __buildat_reset_sandbox
		virtual void reset() = 0;
		// [SERVERLESS_PLAY] An app's client files with no server to send
		// them, {name, path}: into the cache by hash as a server's, under
		// the names a server announces. Throws on a file it cannot read.
		virtual void add_local_files(
				const sv_<std::pair<ss_, ss_>> &name_paths) = 0;
		// [JOIN_PROGRESS]: the bytes read from the server since the
		// connect, and when the last came (get_timeofday_us(); 0 before)
		virtual void get_received(size_t *bytes, int64_t *last_us) = 0;
		virtual Arrival get_last_arrival() = 0;
		// [LOAD_IN_FLIGHT] PacketStream::in_flight() on what has been read
		virtual bool get_in_flight(ss_ *name, size_t *have, size_t *size) = 0;
		// [WEB_LINK_BEHIND] what has been read from the server and not yet
		// handled
		virtual size_t get_backlog_bytes() = 0;
		// [DRIVE_WAITS] What the connection still has to do on its own --
		// files asked for, announced files being checked, scripts held
		// for them, packets read and not handled, one partly read -- as
		// "what N, ..."; empty when nothing
		virtual ss_ get_pending() = 0;
		// The number in the last network:sync the server answered; 0
		// before one
		virtual int64_t get_synced() = 0;
		// [CLIENT_RESUME] Since when (get_timeofday_us()) the connection is
		// gone and update() tries to take it up again, or 0
		virtual int64_t away_since_us() = 0;
		// The user stops waiting for that: a lost connection
		virtual void give_up() = 0;
		// The client leaves for good: the server is told, if it would keep
		// its place
		virtual void leave() = 0;
	};

	State* createState(sp_<app::App> app);

	// [KIT_AGENT_VISUALS] 3: an agent's MCP token the client was started
	// with (-T or BUILDAT_AGENT_TOKEN; main.cpp) and the -s address it is
	// for: sent as accounts:agent_token to that address only, once a
	// connection, and nowhere else -- never logged, never written, never
	// where a server's Lua reads it (get_env)
	extern ss_ g_agent_token, g_agent_address;
}

// vim: set noet ts=4 sw=4:
