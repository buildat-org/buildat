// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// struct Module's members for builders' agents ([KIT_AGENTS]): MCP,
// batch and scatter_prefab, get_view, the server's camera, Play, diff
// and playtests. Included by module.h inside struct Module
// ([FILE_SPLITS_1203]: moved out as it was).

	// ---- [KIT_AGENTS] A builder's agent, by MCP (apps/workbench/README.txt)
	//
	// POST /api/v1/mcp: JSON-RPC 2.0 as MCP's Streamable HTTP transport has
	// it, protocol 2025-11-25 and the two before, a JSON answer to each
	// request (no SSE stream, no session id), from a builder's own agentic
	// tool with an agent token of theirs (accounts/api.h) as its bearer
	// token. Its tools are Kit's edit ops, run as a peer of the network's
	// with no socket (add_local_peer()) named "<account>'s agent": its edits
	// logged and undone as that name's, in the default session's live round
	// ([KIT_AGENT_NEXT_1] 2: or its draft's); in the builders' list from its
	// first call to agent_idle_us() after its last. Its rights are its
	// account's at each call, an admin's only with an admin token
	// (account_of(), can_edit_u()); what Kit refuses it is the tool's error
	// text. No CORS: a request with an Origin (a page in a
	// browser) is refused. Its reads are what the account's editor shows;
	// its prefabs and voxel types are under the account's name. The guide
	// (agent_guide()) is the initialize answer's instructions, which Claude
	// Code puts into the model's context (a resource it only lists), cut to
	// its 4096 characters; get_guide gives it whole.
	// A revoked token's agent leaves at once (accounts:agent_revoked), and a
	// deleted account's.
	// simplified: an account's tokens share one agent name, so one undo
	// stack. An agent has no body: voxels are edited and read only where a
	// player has their sections loaded
	struct Agent
	{
		size_t peer = 0;
		ss_ account, scope, label;
		int64_t last_us = 0;
		// [KIT_AGENT_NEXT_1] its last place (an edit's pos or at, and its
		// scene): where the server's camera looks with no pose given
		bool has_at = false;
		double at[3] = {0, 0, 0};
		ss_ at_scene;
	};
	// (BUILDAT_AGENT_IDLE_S for a check, 300)
	static int64_t agent_idle_us()
	{
		const char *e = getenv("BUILDAT_AGENT_IDLE_S");
		const int s = e ? atoi(e) : 0;
		return (s > 0 ? s : 300) * 1000000LL;
	}
	// Requests a token makes a minute; tokens matching nothing an address's
	// network sends
	static const int AGENT_CALLS = 120, AGENT_FAILS = 30;
	// By the token's id (its sha256), and the peers' token ids
	sm_<ss_, Agent> m_agents;
	sm_<size_t, ss_> m_agent_peers;
	// What the network sends an agent's peer during its call (on the
	// sender's thread); between its calls, its Try's answers, its watch's
	// emits and warnings (get_events), the last AGENT_EVENTS of them
	struct AgentBox
	{
		std::mutex m;
		size_t want = 0;
		sv_<std::pair<ss_, ss_>> got;
		std::map<size_t, std::deque<std::pair<ss_, ss_>>> later;
	};
	static const size_t AGENT_EVENTS = 50, AGENT_EVENT_BYTES = 2000;
	sp_<AgentBox> m_agent_box = std::make_shared<AgentBox>();
	// The last edit's or undo's text, as its log line says it
	ss_ m_edit_what;

	// [KIT_AGENT_FEEDBACK_1117] 11: who changed the game, what and when
	// (get_history), the newest last; the same again within a minute
	// counted in times. Recorded where an edit is said: on_edit()'s
	// m_edit_what, put_local(), edit_voxel(), terrain(), publish(),
	// checkpoint_restore(), import_scene(), keep(), save_as_start()
	// simplified: in memory, the last HISTORY_MAX; gone at a restart (the
	// log keeps the lines)
	struct Change1
	{
		int64_t t = 0;
		ss_ by, what, where;
		int64_t times = 1;
	};
	std::deque<Change1> m_history;
	static const size_t HISTORY_MAX = 500;
	// [KIT_AGENT_NEXT_2] a batch running: its ops one line, after
	bool m_batch = false;
	void history(const ss_ &by, const ss_ &what);
	static ss_ utc_text(int64_t t);
	ss_ agent_history(const json::Value &a, bool &failed);

	// A tool: Kit's edit op it is and the arguments it passes on (its
	// schema's properties, over the defaults), or a read ("=...")
	struct AgentTool
	{
		const char *name, *op, *about, *schema, *defaults;
		// [KIT_AGENT_FEEDBACK_1117] 14: listed only for a token that may use
		// it: "admin" (an admin token's), "publisher" (publishes as the
		// server); the dispatch refuses the others as ever
		const char *who;
	};
	static const sv_<AgentTool> &agent_tools();
	static ss_ unknown_arg(const AgentTool &t, const json::Value &args);
	const Agent *agent_of(size_t peer);

	// The endpoint (accounts/mcp.h): Kit's tools and its agents
	accounts::mcp::Endpoint m_mcp;
	void on_http(const network::HttpRequest &r);
	size_t agent_peer(const accounts::Interface::AgentToken &at);
	void on_agent_revoked(const accounts::Login &l);

	void on_account_deleted(const accounts::Login &l)
	{
		drop_agents("its account was deleted", [&](const ss_ &, const Agent &a){
			return a.account == l.name;
		});
	}
	void drop_agents(const char *why,
			const std::function<bool(const ss_&, const Agent&)> &which);
	void drop_agent(const ss_ &id, const char *why);
	ss_ agent_projects(const ss_ &account, bool admin, const ss_ &op,
			const json::Value &a, bool &failed);
	ss_ agent_import_scene(size_t peer, const json::Value &a, bool &failed);
	ss_ not_hosted_text();
	ss_ agent_tool(const accounts::Interface::AgentToken &at,
			const AgentTool &t, const json::Value &args, bool &failed);
	ss_ agent_op(Peer &p, size_t peer, const AgentTool &t,
			const json::Value &a, bool &failed);
	bool agent_edit(size_t peer, const json::Value &e, ss_ &refused,
			ss_ &warnings);
	ss_ agent_voxels(Peer &p, size_t peer, const json::Value &a, bool &failed,
			bool all = false);

	// ---- [KIT_AGENT_NEXT_2] 4: batch and scatter_prefab. A batch's ops run
	// as their tools alone run them (agent_op(), agent_voxels()), in order,
	// on an undo stack of their own whose changes are merged into one; one
	// refused: those before it taken back as an undo does, nothing kept and
	// nothing in the history. Its writes are capped as one call's: cells as
	// one edit_voxels writes, samples as one edit_terrain. A batch of one op
	// is any tool called by itself ([MCP_NEW_TOOLS], m_mcp.call's)
	static const size_t MAX_BATCH = 64;
	ss_ agent_batch(bool scatter, Peer &p, size_t peer, const json::Value &a,
			bool &failed);
	static json::Value with_ids(const json::Value &v, size_t i,
			const sv_<uint64_t> *made, ss_ &why);
	bool scatter_ops(const Peer &p, const json::Value &a,
			sv_<std::pair<const AgentTool*, json::Value>> &ops, ss_ &title,
			ss_ &why);
	ss_ agent_show(Peer &p, size_t peer, const json::Value &a, bool &failed);
	size_t show_to(const ss_ &account, const json::Value &m);
	ss_ agent_put_sound(Peer &p, size_t peer, const json::Value &a,
			bool &failed);

	// blip1's parameters: name, range and default, in the compact form's
	// order (blip_gen.lua's G.PARAMS; sfxr's 23 first)
	struct BlipParam
	{
		const char *name;
		double lo, hi, def;
	};
	static const sv_<BlipParam> &blip_params();
	static const size_t BLIP_SFXR = 23;
	static const char *blip_b64()
	{
		return "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
	}
	static const char *const *blip_waves()
	{
		static const char *const w[] = {"square", "saw", "sine", "noise",
			"triangle"};
		return w;
	}
	static int64_t blip_q(const BlipParam &d, double x)
	{
		return d.lo < 0 ? (int64_t)std::floor(x * 2047 + 0.5) + 2047 :
				(int64_t)std::floor(x * 4095 + 0.5);
	}
	static bool blip_pack(const json::Value &t, ss_ &out, ss_ &why,
			bool layer = false);
	static bool blip_unpack(const ss_ &s, json::Value &t, ss_ &why);

	// ---- [KIT_AGENT_VISUALS] 2: **get_view**, an agent's pictures. A
	// client of the agent's own account (joined as it in accounts: the
	// builder's own, or one the agent runs itself by its token, accounts.cpp's
	// agent_login()) in the agent's session, else ([KIT_AGENT_NEXT_1]) the
	// server's camera (below), is sent "kit:view" {id, camera, budget, views:
	// [{w, h, pos, look_at or yaw and pitch, ortho, far}]}; it draws each view
	// with an off-screen camera of its own (client_lua/module.lua) and
	// answers "kit:view" "<id> <k> <settled>\n<PNG>" a view (or why not in
	// place of the PNG); all in, they answer the agent's call (MCP image
	// content, m_mcp_defer). An answer is taken only from the client asked,
	// for the id it was given (a random one), within VIEW_TIMEOUT_US (the
	// camera's: CAMERA_CALL_US from the call); a PNG of the size asked,
	// MAX_VIEW_BYTES at most, its IHDR read before it is decoded, decoded and
	// made again (the agent gets only what decoded). Another account's
	// client is never asked. One call an agent at a time.
	// simplified: the client in the agent's scene first, else the first
	struct ViewWait
	{
		size_t client = 0, agent = 0;
		ss_ account, scene, who;
		uint64_t session = 0;
		int64_t since = 0, deadline = 0;
		// The request (sent once a client is there: the camera's when it is
		// in), each view's words, PNG or why not, its compare key, whether
		// it was drawn before its loading settled
		json::Value q;
		sv_<ss_> what, png, why, key;
		std::vector<bool> early;
		size_t done = 0;
		bool camera = false, compare = false;
		// Where the camera loads round
		double at[3] = {0, 0, 0};
		// [KIT_REPORT_1123] the play_input run whose picture step it is;
		// when the camera drew it ([KIT_AGENT_PICTURE_SIZE] its answer's
		// ms ago)
		ss_ run;
		int64_t drawn = 0;
	};
	std::map<ss_, ViewWait> m_view_waits; // by the request's id
	static const int VIEW_MAX_W = 1024, VIEW_MAX_H = 768;
	static const int64_t VIEW_TIMEOUT_US = 5000000;
	static const size_t MAX_VIEW_BYTES = 4 << 20;
	// [KIT_AGENT_NEXT_1] The views of a call and their pixels together
	static const size_t VIEWS_MAX = 8;
	static const int64_t VIEW_CALL_PIXELS = 1024 * 768 * 2;
	// compare's: an account's last pictures, the newest last
	struct LastView
	{
		ss_ key, png;
		int64_t at = 0;
	};
	std::map<ss_, std::deque<LastView>> m_view_last;
	static const size_t VIEW_LAST = 8;
	ss_ view_pose(const json::Value &a, json::Value &o);
	static ss_ view_size(const json::Value &a, int wh[2]);
	static ss_ view_what(const json::Value &v);
	bool view_bounds(uint64_t id, double c[3], double &r);
	void view_extent(const ss_ &scene, double a[4], double &top);
	ss_ session_where(uint64_t id);
	ss_ agent_view(Peer &p, size_t peer, const json::Value &a, bool &failed);
	ss_ view_png(const ViewWait &w, size_t k, const ss_ &body, ss_ &png);
	void on_view(const network::Packet &packet);
	void view_answer(std::map<ss_, ViewWait>::iterator it, const ss_ &late);
	void view_tick(size_t left = 0);

	// ---- [KIT_AGENT_NEXT_1] **The server's camera**: a headless client of
	// the server's own, which draws an agent's get_view when no client of
	// its account is in the agent's session, and plays a body for it
	// (play_join, 3a below). src/server/confine.h's launcher, forked before
	// the server's box, starts it in a box of its own: on SDL's offscreen
	// driver (tried first; EGL and a GL, Mesa's llvmpipe with no GPU), else
	// on the X display the host gave (--camera-display), else
	// refused saying what the host needs. One a server (Host::camera: the
	// app's), started at the first need, stopped unused for
	// camera_idle_us() (BUILDAT_CAMERA_IDLE_S, 180) and when the Host turns
	// it off (accounts' camera_on(), the Accounts page). It logs in by a
	// secret made here for that start (accounts' expect_camera(): once,
	// from loopback): no account, no rights, no body unless it plays
	// (Peer::still), not in the counts. It goes to the agent's session and
	// scene before it draws, and loads round the pose (world_peer).
	struct ServerCamera: accounts::mcp::Camera
	{
		ServerCamera(): accounts::mcp::Camera(MODULE){}
		int64_t moved = 0;
		// [3a] whose agent it plays for ("": none) and that agent's peer;
		// play_input's emits while it runs
		ss_ play;
		size_t play_agent = 0;
		// [KIT_AGENT_SECOND_PLAYER] Its bodies, 1 to PLAY_BODIES: the one it
		// plays now (its peer's) and the others by number, each parked under
		// a local peer of its own, standing (body_park(), body_back()); the
		// most puts of a body's; the "kit:you"s it has not answered
		// ("kit:camera_ready": what play_input's steps wait for), and the
		// parked ones' places to come (change_scene())
		int body = 1;
		std::map<int, size_t> parked;
		int64_t puts = 0;
		int you_sent = 0;
		sv_<sp_<ChangeScene>> moves;
		bool rec = false;
		uint64_t rec_session = 0, rec_player = 0;
		json::Value events = json::array();
		// An entity's output again: counted on its first entry (its index in
		// events by "<id>:<output>"); outputs muted ("<output>" or
		// "<id>:<output>") and the emits they left out
		std::map<ss_, unsigned> event_at;
		sv_<ss_> mute;
		int64_t muted = 0;
		// [KIT_AGENT_TAP] the screen size its UI was last laid out at (a
		// picture's or a tap's; 0: none), a tap's default
		int ui_wh[2] = {0, 0};
	} m_cam;
	// A call's answer within the network's 10 s (take_pub_jobs' 8)
	static const int64_t CAMERA_CALL_US = accounts::mcp::Camera::CALL_US;
	static const int64_t CAMERA_JOIN_US = accounts::mcp::Camera::JOIN_US;
	static const int64_t PLAY_IDLE_US = 120000000;

	static int64_t camera_idle_us()
	{
		return accounts::mcp::Camera::idle_us();
	}

	void camera_say(const ss_ &line)
	{
		m_cam.say(line);
	}

	void camera_pace(bool slow)
	{
		m_cam.pace(slow);
	}

	// "" when it may run, else why not
	ss_ camera_allowed()
	{
		return m_cam.allowed(m_server, m_host.camera);
	}

	// Started unless it runs: "" or why not
	ss_ camera_start()
	{
		return m_cam.start(m_server, m_host.camera);
	}

	void camera_stop(const ss_ &why)
	{
		m_cam.stop(m_server, why, [&](){ play_end(why); });
	}

	// The launcher's answers
	void camera_read()
	{
		m_cam.read_answers(m_server);
	}
	bool camera_busy();
	void camera_tick();

	// The joined client named CAMERA_NAME that accounts says is the
	// camera; its name: its own, or while it plays its agent's
	ss_ camera_name(size_t peer, const ss_ &app_name)
	{
		if(!m_cam.joined(m_server, peer, app_name))
			return app_name;
		return m_cam.play.empty() ? app_name : body_name(m_cam.body);
	}
	// [KIT_AGENT_SECOND_PLAYER]
	static const int PLAY_BODIES = 4;
	ss_ body_name(int n)
	{
		return m_cam.play+"'s agent"+(n > 1 ? " "+itos(n) : ss_());
	}
	// Whether a peer is the server's camera's: its own, or a parked body's
	bool camera_peer(size_t peer) const
	{
		if(peer == m_cam.peer)
			return true;
		for(auto &b : m_cam.parked)
			if(b.second == peer)
				return true;
		return false;
	}
	// The peer of the agent's body n (0: none)
	size_t body_peer(int n) const
	{
		auto it = m_cam.parked.find(n);
		return m_cam.play.empty() ? 0 : n == m_cam.body ? m_cam.peer :
				it == m_cam.parked.end() ? 0 : it->second;
	}
	static int body_arg(const json::Value &a, ss_ &why);
	json::Value body_list();
	void body_park();
	void body_back(int n);
	void body_drop(int n);
	void change_scene(ChangeScene *c);
	void on_camera_ready(const network::Packet &packet);
	bool camera_place(ViewWait &w);
	void camera_send(ViewWait &w);

	// ---- [KIT_AGENT_NEXT_1] 3a: **Play**: the server's camera plays a
	// body for an agent (play_join) as a player's client does, its inputs
	// the client's drive commands (doc/client_commands.txt) sent through
	// the launcher, so the body moves as a player's would, predicted and
	// all; Kit's input actions are pressed here, as its client's
	// "kit:action" would. The round must run in the agent's session. Its
	// body is "<account>'s agent", a guest's (gone as it leaves): play_leave,
	// PLAY_IDLE_US unused or its agent gone give it back
	// [KIT_REPORT_1123] (2) play_input's steps, run in order on the
	// server's ticks: keys held for seconds (looks, jumps, uses first), a
	// press on the body's screen, a try_input as the body, a wait, a
	// picture of its screen ([KIT_PLAY_PICTURE_UI] its UI drawn over it)
	struct PlayStep
	{
		char kind = 'k'; // keys, press, try_input (t), wait, picture (i), tap (a), chat
		sv_<ss_> cmds, actions; // keys': its drive commands, actions held
		double secs = 0; // keys', wait's or drag's
		double xy[2] = {0, 0}; // tap's, in its screen's wh (the last laid out's unless given)
		double to[2] = {0, 0}; // [KIT_PART_DRAG] a drag's end: a tap (a) with secs
		json::Value arg; // press's id or label; try_input's arguments; chat's line
		int64_t row = 0;
		int wh[2] = {512, 384};
		bool settle = false; // (the flat picture: once its loading settled)
	};
	struct PlayPicture
	{
		size_t step = 0;
		double t = 0;
		int wh[2] = {0, 0};
		ss_ png, why;
		bool early = false;
	};
	struct PlayWait
	{
		size_t agent = 0;
		ss_ id;
		int64_t since = 0, deadline = 0;
		double from[3] = {0, 0, 0};
		sv_<ss_> actions; // held till the end (a press's action)
		double secs = 0; // its keys' and waits' time
		bool flat = false;
		sv_<PlayStep> steps;
		size_t k = 0; // the step running
		int64_t until = 0; // a wait's end
		ss_ view, note; // a picture's request; why a step could not run
		std::vector<PlayPicture> pics;
		json::Value taps = json::array(); // each {step, t, x, y (x1, y1), width, height} and what it hit
		// [KIT_AGENT_PICTURE_SIZE] the first picture's or tap's screen size,
		// new: the camera's UI laid out at it before step 0 (0: none, done)
		int lay[2] = {0, 0};
		// [KIT_AGENT_DRAWN] each step's start and the last one's end; when
		// the camera's client was asked what it drew, and its answer
		sv_<int64_t> began;
		int64_t ended = 0, asked = 0;
		bool told = false;
		json::Value drawn;
		// Its steps over (play_over()): its body then, as answered
		bool over = false;
		json::Value body;
		// [KIT_AGENT_SECOND_PLAYER] its body's just now: its steps start as
		// the camera's client has it (on_camera_ready())
		bool held = false;
	};
	PlayWait m_play; // id "": none
	static const size_t PLAY_STEPS = 16, PLAY_PICTURES = 4;
	// The keys' and waits' seconds, each new screen size PLAY_RELAY_S of
	// them (client_lua/module.lua's VIEW.RELAY_US: its client parts redraw)
	static constexpr double PLAY_SECONDS = 6, PLAY_RELAY_S = 0.3;
	json::Value play_body();
	json::Value screen_buttons(const Peer &pe);
	ss_ shown_text(ss_ s, const json::Value &value, const ss_ &scene);
	json::Value screen_texts(const Peer &pe);
	ss_ press_target(const Peer &pe, const json::Value &press, int64_t &id,
			int64_t &row, ss_ &action);

	// [KIT_AGENT_PLAY_TEXTS] play_join held while the camera starts or goes
	// to the agent's scene (its answer later, as a publish's: m_mcp_defer),
	// tried again each tick (play_retry()) and answered once it plays, or
	// after CAMERA_CALL_US "Still starting" (an error: call again); the
	// scene the body left said in the answer. The other play ops need no
	// hold: play_input and play_leave have a body only once the camera is in
	struct PlayHold
	{
		size_t agent = 0;
		ss_ moved, why;
		int body = 1;
	};
	PlayHold m_hold;
	ss_ play_hold(size_t peer, int body, const ss_ &moved, const ss_ &why,
			bool &failed);
	void play_retry();
	ss_ agent_play(const ss_ &op, Peer &p, size_t peer, const json::Value &a,
			bool &failed);
	ss_ play_keys(const json::Value &a, PlayStep &st, uint64_t sid);
	ss_ play_step(const json::Value &s, PlayStep &st, Peer &p, size_t peer,
			uint64_t sid, int body);
	ss_ play_next();
	ss_ body_play(int n, bool go = false);

	// A step that could not run: the run ends there (on the next tick)
	void play_stop(const ss_ &why)
	{
		m_play.note = "steps["+itos(m_play.k)+"] did not run: "+why;
		m_play.k = m_play.steps.size();
	}

	// [KIT_AGENT_PICTURE_SIZE] a new size laid out first (its answer
	// on_play_done()'s, the steps then), else its steps
	void play_start()
	{
		if(!m_play.lay[0])
			return play_go();
		m_cam.ui_wh[0] = m_play.lay[0];
		m_cam.ui_wh[1] = m_play.lay[1];
		camera_say("cmd event kit_tap "+m_play.id+"_lay - - "+
				itos(m_play.lay[0])+" "+itos(m_play.lay[1]));
	}

	void play_go()
	{
		const ss_ why = play_next();
		if(!why.empty())
			play_stop(why);
	}
	void play_picture_ask(const PlayStep &st);
	void play_picture(const ViewWait &v, const ss_ &late);
	void play_fired(const Entity &e, const ss_ &output, const json::Value &value,
			const ss_ &by);
	void on_play_done(const network::Packet &packet);
	void play_over();
	bool play_drawn(int64_t now);
	void on_play_drawn(const json::Value &a);
	void play_finish(ss_ note, bool failed = false);
	void play_wait_end(const ss_ &why);
	void play_end(const ss_ &why);
	ss_ agent_state(const Peer &p, const json::Value &a, bool &failed);
	ss_ agent_types(const ss_ &type, bool &failed);
	ss_ agent_read(Peer &p, size_t peer, const ss_ &op, const json::Value &a,
			bool &failed);
	ss_ agent_get_voxels(const Peer &p, const json::Value &a, bool &failed);
	ss_ agent_get_ground(const Peer &p, const json::Value &a, bool &failed);
	json::Value agent_goals();
	bool side_clipped(const Entity &e, double &front, double &clip,
			std::map<ss_, double> *clips = nullptr);
	ss_ side_clip_note(const sv_<std::pair<uint64_t, json::Value>> &change);
	void level_warnings(json::Value &out);
	sv_<ss_> placeholder_warnings(const std::set<uint64_t> *only = nullptr);
	void agent_move(size_t peer, uint64_t to);
	ss_ agent_draft(bool make, size_t peer, bool &failed);
	ss_ agent_publish(size_t peer, const json::Value &a, bool &failed);
	void draft_again();
	static void checkpoint_caps(size_t &count, size_t &bytes);
	std::map<ss_, size_t> checkpoints();
	ss_ checkpoint_row(const ss_ &by, size_t &ents, size_t &cells);
	bool checkpoint_put(const ss_ &name, const ss_ &by, ss_ &why, size_t &bytes,
			size_t &ents, size_t &cells);
	static bool checkpoint_edits(const json::Value &c, json::Value &edits,
			ss_ &why);
	json::Value checkpoint_list();
	// [KIT_CHECKPOINT_WHOLE] a checkpoint's own rows against the game's now:
	// the keys added since, gone since, and that differ
	struct OwnDiff
	{
		sv_<ss_> added, gone, changed;
	};
	OwnDiff own_diff(const json::Value &c);
	static ss_ own_text(const sv_<ss_> &keys);
	void on_checkpoints(const network::Packet &packet);
	ss_ agent_checkpoint(bool restore, Peer &p, const json::Value &a,
			bool &failed);
	ss_ checkpoint_restore(const ss_ &who, const ss_ &name, bool &failed);

	// ---- diff: two compositions (load_composition()'s form), was -> now,
	// and the voxel cells changed, each list DIFF_LIST at most (the rest
	// counted in "<list>_more")
	static const unsigned DIFF_LIST = 40;
	struct DiffOut
	{
		json::Value o = json::object();
		std::map<ss_, size_t> n;
		void add(const ss_ &list, const json::Value &v)
		{
			if(n[list]++ < DIFF_LIST){
				if(!o.get(list).is_array())
					o.set(list, json::array());
				o[list].append(v);
			} else {
				o.set(list+"_more", (int64_t)(n[list] - DIFF_LIST));
			}
		}
	};
	typedef sv_<std::pair<ss_, std::array<int, 3>>> DiffCells;

	static ss_ jtext(const json::Value &v)
	{
		return v.is_undefined() ? ss_() : v.stringify();
	}
	void diff_entities(const json::Value &was, const json::Value &now,
			DiffOut &d);
	static void edit_map(const json::Value &sj,
			std::map<std::array<int, 3>, ss_> &m);
	void diff_cells(const DiffCells &cells, DiffOut &d);
	ss_ agent_diff(const json::Value &a, bool &failed);

	// ---- [KIT_AGENT_NEXT_1] 3b: a playtest. N bots (the kit/bot prefab's)
	// made in play, joining as players do (bot_joins(): a spawner of players
	// puts them), in the agent's draft from its start again (draft_again()),
	// or in the main round started for it (main, Stopped only), for M seconds
	// of game time (game_us(): real time, unless the server runs with a
	// --sim-rate; Kit has no rate of its own); then the world back at its
	// start (the draft's again, the main round's Stop). One at a time a
	// server. Each bot's goals done (a kit/goal's done by it: its finish one
	// whose done links to no other goal), deaths (player_death()), stuck
	// outputs (kit/bot's), and its place every 0.5 s: a stuck spell where it
	// moved under STUCK_M in STUCK_US, the spells clustered within 3 cells
	// as the report's stuck spots; the goal warnings at its start.
	// simplified: no map picture with the spots marked (get_view's preset
	// map of the area shows the place)
	static constexpr double STUCK_M = 1.5;
	static const int64_t STUCK_US = 4000000;
	static const unsigned TEST_LIST = 20;
	struct Playtest
	{
		struct Bot
		{
			ss_ name, outcome;
			json::Value goals = json::array(), deaths = json::array(),
					stuck = json::array();
			size_t n_goals = 0, n_deaths = 0, n_stuck = 0;
			double finished = -1;
			// Its last place, and where and when it last moved STUCK_M
			double at[3] = {0, 0, 0}, from[3] = {0, 0, 0};
			int64_t from_us = 0;
			bool held = false, seen = false;
		};
		struct Spot
		{
			double p[3];
			double t;
			uint64_t bot;
		};
		bool on = false, main = false;
		uint64_t session = 0;
		ss_ by, scene, ended;
		int64_t started = 0, until = 0, next = 0, stopped = 0;
		int seconds = 0;
		json::Value warnings = json::array();
		std::map<uint64_t, Bot> bots;
		sv_<Spot> spots;
	};
	Playtest m_test;

	static double round1(double v){ return std::round(v * 10) / 10; }
	static json::Value vec1(const double p[3]);
	double test_t()
	{
		return round1((interface::os::game_us() - m_test.started) / 1e6);
	}
	static void test_add(json::Value &list, size_t &n, const json::Value &v)
	{
		if(n++ < TEST_LIST)
			list.append(v);
	}
	ss_ playtest_start(Peer &p, const json::Value &a, bool &failed);
	uint64_t test_bot(const ss_ &scene);
	void playtest_tick();
	void playtest_sample(int64_t now);
	ss_ playtest_outcome(uint64_t id, const Playtest::Bot &tb);
	static ss_ ftos1(double v)
	{
		char b[32];
		snprintf(b, sizeof b, "%.1f", v);
		return b;
	}
	void playtest_end(const ss_ &why);
	void playtest_fired(const Entity &e, const Instance &in, const ss_ &output,
			const json::Value &value, const ss_ &by);
	void playtest_death(uint64_t bot, const ss_ &by, const ss_ &type);
	json::Value playtest_json();
	ss_ playtest_report(bool &failed);
	static bool has_view();
	static ss_ agent_music();
	ss_ agent_visuals();
	ss_ agent_tools_text(size_t peer, const ss_ &one, bool &failed);
	ss_ agent_guide(const ss_ &who, bool full);
	ss_ type_line(const ss_ &t);
	void type_guide(json::Value &out);
	void set_editor(const ss_ &player, bool can);
	ss_ account_of(size_t peer, bool *admin = nullptr);
	bool is_builder(const ss_ &account);

	// Edit rights: the app's word for the name it gave the player, else
	// builtin/accounts': the admin, and the accounts the admin made
	// builders. By the peer's account, not the app's name for it: a name
	// the app makes up may be someone's account
	bool can_edit(size_t peer)
	{
		SessionScope sc(*this, session_of_peer(peer));
		return can_edit_u(peer);
	}
	bool can_edit_u(size_t peer);
	bool can_edit_account(const ss_ &account);

	// [KIT_BUILDER_PLAY_RULES] In edit mode now (api.h)
	bool is_editing(size_t peer)
	{
		SessionScope sc(*this, session_of_peer(peer));
		return is_editing_u(peer);
	}

	bool is_editing_u(size_t peer)
	{
		auto pi = m_peers.find(peer);
		return pi != m_peers.end() && pi->second.editing && can_edit(peer);
	}
	void recheck_rights();

	// The player is told, so a new builder's client says it may edit now
	void on_privs(const accounts::Login &login)
	{
		each_session([&]{ on_privs_u(login); });
	}
	void on_privs_u(const accounts::Login &login);
	ss_ scene_name(main_context::SceneReference ref);
	static uint32_t state_mask(const interface::VoxelFormat &f);
	bool voxel_id(voxelworld::Instance *w, const pv::Vector3DInt32 &p,
			uint32_t &id);

	// The type id alone of a state voxel_id() gave
	static uint32_t type_of(voxelworld::Instance *w, uint32_t state)
	{
		return w->get_voxel_reg()->get_format().id.get(state);
	}

	static void set_id(voxelworld::Instance *w, const pv::Vector3DInt32 &p,
			uint32_t state)
	{
		w->set_voxel(p, interface::VoxelInstance(
				state & state_mask(w->get_voxel_reg()->get_format())));
	}
	static ss_ section_key(const ss_ &scene, voxelworld::Instance *w,
			const pv::Vector3DInt32 &p);
	ss_ cell_key(const ss_ &scene, int x, int y, int z);
	bool session_room(const ss_ &key, bool take);
	bool always_keep();
	void mark(voxelworld::Instance *w, main_context::SceneReference ref,
			const pv::Vector3DInt32 &p, char origin, const ss_ &who);

	// The app's write for a player, their own dig or place: a build, or a
	// game change (build false), or with their tools on a live edit
	void player_wrote(size_t peer, int x, int y, int z, bool build)
	{
		SessionScope sc(*this, session_of_peer(peer));
		player_wrote_u(peer, x, y, z, build);
	}
	void player_wrote_u(size_t peer, int x, int y, int z, bool build);
	void save_marks();
	void load_marks();

	static ss_ jstr_at(const json::Value &a, unsigned i)
	{
		return a.at(i).is_string() ? a.at(i).as_string() : ss_();
	}

	// Each builder's discarded builds, {name: cells}
	json::Value discarded_counts()
	{
		return discarded_counts(m_discarded);
	}
	static json::Value discarded_counts(const sv_<Discarded> &l);
	static ss_ counts_text(const json::Value &n);
	void save_discarded();
	void discarded_from(const json::Value &a);
	size_t put_cells(const sv_<Discarded> &cells);
	void sort_marks(sv_<Discarded> &kept);
	void drop_marks();
	void send_discarded();
	void keep(const Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse);
	void set_always_keep(Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse);
// vim: set noet ts=4 sw=4:
