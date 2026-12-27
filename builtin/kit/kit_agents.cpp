// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [KIT_CPP_SPLIT] Kit's agents (MCP, [KIT_AGENTS]) and their playtest
// recording ([KIT_PLAYTEST_REC]), out of kit.cpp: module.h declares these
#include "kit/module.h"

namespace kit {

	#include "kit/kit_agents_rec.h"
	#include "kit/kit_agents_types.h"

	void Module::history(const ss_ &by, const ss_ &what)
	{
		if(m_batch)
			return;
		const int64_t t = time(nullptr);
		const ss_ where = session_where(m_active), w = cut_utf8(what, 300);
		if(!m_history.empty()){
			Change1 &l = m_history.back();
			if(l.by == by && l.what == w && l.where == where && t - l.t < 60){
				l.t = t;
				l.times++;
				return;
			}
		}
		Change1 c;
		c.t = t;
		c.by = by;
		c.what = w;
		c.where = where;
		m_history.push_back(c);
		while(m_history.size() > HISTORY_MAX)
			m_history.pop_front();
	}

	ss_ Module::utc_text(int64_t t)
	{
		char s[32] = "";
		const struct tm tmv = interface::os::utc_tm(t);
		strftime(s, sizeof s, "%Y-%m-%dT%H:%M:%SZ", &tmv);
		return s;
	}

	// get_history {since, limit}
	ss_ Module::agent_history(const json::Value &a, bool &failed)
	{
		// (as text: the entries' times sort as they read)
		ss_ since;
		const json::Value &sv = a.get("since"), &lv = a.get("limit");
		if(sv.is_number() && std::fabs(sv.as_number()) < 1e11)
			since = utc_text((int64_t)sv.as_number());
		else if(sv.is_string() && sv.as_string().size() >= 4 &&
				isdigit((unsigned char)sv.as_string()[0]))
			since = sv.as_string();
		else if(!sv.is_undefined()){
			failed = true;
			return "since: a time as the entries' (2026-11-17T10:00:00Z, or "
					"its start: 2026-11-17T10) or seconds since 1970";
		}
		const int64_t limit = lv.is_number() ? std::max<int64_t>(1,
				std::min<int64_t>(200, (int64_t)lv.as_number())) : 50;
		json::Value out = json::array();
		size_t first = m_history.size();
		while(first > 0 && (int64_t)(m_history.size() - first) < limit &&
				utc_text(m_history[first - 1].t) >= since)
			first--;
		for(size_t i = first; i < m_history.size(); i++){
			const Change1 &c = m_history[i];
			json::Value o = json::object();
			o.set("time", utc_text(c.t));
			o.set("by", c.by);
			o.set("what", c.what);
			o.set("where", c.where);
			if(c.times > 1)
				o.set("times", c.times);
			out.append(o);
		}
		return out.stringify();
	}

	const sv_<Module::AgentTool> &Module::agent_tools()
	{
		static const ss_ put_about = PUT_TYPE_HEAD+TYPE_FILE_TEXT+
				TYPE_BOARD_TEXT+" "+
				TYPE_STEP_TEXT+TYPE_CLIENT_TEXT+PUT_TYPE_TAIL;
		static const sv_<AgentTool> t = {
			{"get_state", "=state", "The composition as built: each authored "
				"entity's id, parent, name, position (x, y, z; y up, 1 per cell) "
				"and components (type, params, links to other entities' inputs; "
				"a scene's kit/environment's overrides: those set on it, "
				"inherited: the rest's values from above), its comments "
				"(builders' notes); whether the round is Running, and then each "
				"component's state; round: its state (Running, "
				"Ended), who started it, its phase (ended or playing; with a "
				"kit/lobby, each player's: lobby, playing or over), bodies (each "
				"player's body's c:body_var values, keyed by its by); your scene "
				"and the scenes; scenes_from: where each scene's kit/controls, "
				"kit/game_rules and kit/environment come from (own, the scene it "
				"is under that has one, root or none); how many of your edits "
				"there are to undo; the game's name (\"<author>/<name>\", "
				"list_aitta's filter) and its save; session: where you are (the "
				"main round or your draft); buildat_version: the server's "
				"Buildat version; voice_talking: who is talking in voice chat "
				"now (names; you hear nothing; experimental). main: true reads "
				"the main round's state from "
				"your draft. An entity on the app root (every scene's: the "
				"game-wide rules, a lobby and its screens) has app_root: true. "
				"scene, ids, type: only those entities (scene \"\": the app "
				"root's); state: false leaves the components' state out.",
				R"J({"type": "object", "properties": {"main": {"type": "boolean",
				"description": "From your draft: the main round's state"},
				"scene": {"type": "string", "description":
					"Only the entities in this scene (its own entity among them); \"\": the app root's"},
				"ids": {"type": "array", "items": {"type": "integer"},
					"description": "Only these entities"},
				"type": {"type": "string", "description":
					"Only the entities with a component of this type"},
				"state": {"type": "boolean", "description":
					"false: no component's state (Running)"}}})J", ""},
			{"list_types", "=types", "The types an entity can be placed as: "
				"each one's name, group and what it is. With type: its "
				"declaration, its params (each one's type, default, min, max, "
				"choices; about.params what each is), its inputs and outputs "
				"(their values' types) and what each does.",
				R"J({"type": "object", "properties": {"type": {"type": "string",
				"description": "A type, as \"kit/counter\""}}})J", ""},
			// [KIT_CUSTOM_TYPES]
			{"get_type", "=type", "A type's files (Kit's own, an installed "
				"package's or a custom one's): {type, custom, source, client "
				"(its client part; \"\": none)}, and a custom type's by (who put "
				"it last). Kit's own types serve as examples: kit/counter, "
				"kit/timer, kit/door, kit/walker (a movement), kit/ball (a seat "
				"that rolls).",
				R"J({"type": "object", "properties": {"type": {"type": "string",
				"description": "As \"kit/counter\"; \"bike\" is local/bike"}},
				"required": ["type"]})J", ""},
			// The reads (agent_read())
			{"get_guide", "=guide", "How Kit's compositions are built and run, "
				"and every type of this server's with the names of its inputs, "
				"outputs and params. Read it first. topic \"visuals\": how a "
				"game looks (camera, sky, light, ground, voxels, textures, "
				"effects), what you can and cannot see of it; read it before "
				"changing a look. topic \"music\": kit/music and the song format "
				"(jam1), every line and parameter; read it before writing a "
				"song. topic \"tools\": every tool of this server's that you may "
				"call, as they are now (it may have got some since you "
				"connected), each one's arguments and what it does; with tool, "
				"one of them whole.",
				R"J({"type": "object", "properties": {"topic": {"type": "string",
				"enum": ["visuals", "music", "tools"], "description": "None: the main guide"},
				"tool": {"type": "string", "description": "topic tools: this one's whole description and schema"}}})J", ""},
			{"analyze_music", "=music", "Your ears for music: renders a song "
				"on the server and measures it, since you cannot listen. It "
				"renders the whole play order plus 0.1 s past the loop's join, "
				"or seconds of it (at most 120) from its start; in a mood (\"\": "
				"every track) or one track alone. Gives loudness (integrated "
				"LUFS; about -14 is the norm here), short-term loudness's range, "
				"peak dBFS, the energy in sub/low/mid/high/air bands (%), the "
				"same for each track (after its inserts, before the buses), the "
				"loop's join (the step there against the median step: a click is "
				"a big one), peak voices and the render's cost. The song: entity "
				"(a kit/music's) or text (a song not set yet; a parse error "
				"comes back with its line). It stalls the round while it renders "
				"(about 2 s for a minute).",
				R"J({"type": "object", "properties": {"entity": {"type": "integer",
				"description": "A kit/music entity's id"},
				"text": {"type": "string", "description": "A song's text instead"},
				"seconds": {"type": "number", "description": "From the start; none: the play order"},
				"mood": {"type": "string", "description": "A mood of the song"},
				"track": {"type": "string", "description": "One track alone"}}})J", ""},
			{"get_links", "=links", "The links: each one's entity, component, "
				"output, the entity it goes to and its input, with their value "
				"types. With id: those from it and to it.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}}})J",
				""},
			{"get_log", "=log", "An entity's log, the last 50 lines: what its "
				"components logged (c:log) and what came to it, with the game "
				"clock's minutes and seconds; and its client part's first "
				"failure on each client (which handler, the error, whose "
				"client).",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}},
				"required": ["id"]})J", ""},
			// [KIT_AGENT_VISUALS] 2 (agent_view())
			{"get_view", "view", "Pictures of the game as it is drawn (PNGs): "
				"a client of your own account in your session draws them from a "
				"camera of its own and sends them; its window's view is left as "
				"it is, and it shows \"Your agent took a picture\". With none of "
				"yours there, the server's camera draws (a client of the "
				"server's own, started when first needed: the first call may "
				"answer that it is starting; call again), from what the server "
				"has loaded around the pose. pos and look_at, or pos, yaw and "
				"pitch (degrees: yaw 0 looks along +z, 90 along +x; pitch down), "
				"positions in cells (y up); none: that client's own view (the "
				"server's camera's: over your last place, else the spawn; your "
				"body's screen, its UI too, while you play one). "
				"views: several poses in one call. preset: \"map\" (top-down, "
				"orthographic, +z up; over area [x0, z0, x1, z1] or the scene's "
				"extent), \"turn\" (count pictures around entity id, 4 unless "
				"given), \"frame\" (one on entity id's box). compare: each "
				"pose's last picture before the new one (before and after a "
				"change). width and height 512x384 unless given, 1024x768 at "
				"most; 8 views and 1572864 pixels a call at most. The scene "
				"drawn is the one that client is in (scene: refused unless one "
				"is; the server's camera goes there), as far as it has loaded "
				"it. Look before and after a change of looks, and say so when "
				"you could not. With no client of yours and no server camera it "
				"is refused. A client of yours is your builder's own, or one you "
				"run yourself on Linux with no display, from a release "
				"(https://github.com/celeron55/buildat/releases, the "
				"linux-x86_64-portable archive), unpacked, drawing off-screen "
				"with no X server and a software GL (Debian: apt-get install "
				"libgl1 libegl1 libegl-mesa0 libgl1-mesa-dri libcurl4): "
				"BUILDAT_AGENT_TOKEN=<your token> SDL_VIDEODRIVER=offscreen "
				"bin/buildat -s <host:port, or https://host> -w 640x480 -o "
				"sound_mute=1; it logs in as your account (\"Joined as <name>\") "
				"while your builder's own client is not here (a builder token "
				"works only for an account that is neither a Host nor a "
				"Steward). The token: My account, Connect an agent... (a "
				"sign-in's token stays inside your tool).",
				R"J({"type": "object", "properties": {
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3, "description": "The camera, x, y, z"},
				"look_at": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3, "description": "What it looks at"},
				"yaw": {"type": "number"}, "pitch": {"type": "number"},
				"width": {"type": "integer"}, "height": {"type": "integer"},
				"scene": {"type": "string", "description":
					"Refused unless a client of yours is in it, or the server's camera"},
				"views": {"type": "array", "maxItems": 8, "items": {"type": "object",
					"description": "A pose: pos, and look_at or yaw and pitch; width, height"}},
				"preset": {"type": "string", "enum": ["map", "turn", "frame"]},
				"id": {"type": "integer", "description": "turn's and frame's entity"},
				"count": {"type": "integer", "description": "turn's pictures, 2 to 8"},
				"area": {"type": "array", "items": {"type": "number"}, "minItems": 4,
					"maxItems": 4, "description": "map's [x0, z0, x1, z1]"},
				"compare": {"type": "boolean"}}})J", ""},
			// [KIT_AGENT_NEXT_2] 5 (agent_show())
			{"show", "show", "Shows your builder where you work, drawn in the "
				"clients of your account (in play and in the editor): a marker "
				"(a post) at `at`, a wire box (two corners), the entities ids "
				"outlined, and label over them. Each call replaces the last; a "
				"call with none of them clears it; it is gone when you leave "
				"(idle or revoked). Every builder's editor shows your selection "
				"(the first of ids) with your name. The "
				"answer says how many clients of yours it reached.",
				R"J({"type": "object", "properties": {
				"at": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"box": {"type": "array", "items": {"type": "number"},
					"minItems": 6, "maxItems": 6,
					"description": "x0, y0, z0, x1, y1, z1: two corners (cells)"},
				"ids": {"type": "array", "items": {"type": "integer"},
					"maxItems": 32},
				"label": {"type": "string", "description": "80 bytes at most"}}})J",
				""},
			// [KIT_AGENT_NEXT_1] 3a: the server's camera plays a body
			// (agent_play())
			{"play_join", "play_join", "Play the game yourself: the server's "
				"camera (get_view's) takes a player body in the scene you edit "
				"(switch_scene's), a guest's, named \"<account>'s agent\", put "
				"by the scene's spawner of players (kit/spawner with players: "
				"true) as a joining player would be, else at the scene's spawn. "
				"If you already play in another scene, the body moves to yours. "
				"The round must be Running (start). Its answer waits while the "
				"camera starts or goes to your scene, up to 7 s, then says "
				"\"Still starting\" (an error): call again. One agent plays at "
				"a time. Its answer names the body's by (\"player:<id>\"): the "
				"key of per_player state, not the body's name; and its screen's "
				"buttons and texts, as play_input's. body: 2 to 4 joins another "
				"body beside the first (\"<account>'s agent 2\", with its own by, "
				"per_player state, items and seat: a game for two tried alone), "
				"or goes back to one you have: the server's camera plays one at "
				"a time, the others stand where they are, still in the game.",
				R"J({"type": "object", "properties": {"body": {"type": "integer",
				"minimum": 1, "maximum": 4, "description": "Which body of yours, 1 unless given"}}})J", ""},
			{"play_input", "play_input", "Plays your body as a player's client "
				"does (keys predicted and all): steps, up to 16, in order: "
				"{keys, seconds, yaw, pitch, jump, use, actions}: keys held "
				"(SDL's names: W, A, S, D, Space, Left Shift, ...; up to 6) and "
				"the game's input actions (up to 4) for seconds (0.1 to 4, 1 "
				"unless given), yaw and pitch looked to first (degrees as "
				"get_view's), jump, use (an entity's id, as a click on it); "
				"{press, row}: a button on your body's screen pressed, as a "
				"click (a kit/ui_button, a pause menu item, a kit/ui_scene_list's "
				"row: Play in a lobby), by its id or label (a list's row by its "
				"title, or row from 1; an action's button: held till the end); "
				"{try_input: {id, input, value}}: try_input as your body; {wait: "
				"s}; {picture: true, width, height}: its screen then, its UI laid "
				"out as a screen of that size shows it, client parts reading "
				"magic.ui.root too (a fade, a pop: a wait between two); {tap: "
				"[x, y], width, height}: a touch's tap at that pixel of a screen "
				"of that size (the last picture's unless given): a kit/ui_button "
				"there pressed and let go at once (an action's held one tick), "
				"else as a player's click: a client part's (its on_press and "
				"on_release, or on_click), else the usable entity there used; "
				"{drag: [x0, y0, x1, y1], seconds, width, height}: a finger "
				"down, moved and lifted in seconds (0.05 to 4, 0.3 unless "
				"given: a swipe), for the client part whose on_press takes it "
				"(none: nothing; it turns no camera, scrolls no list); {chat: "
				"text}: a line in the server's chat as your body (\"<you>'s "
				"agent\"), read by everyone in it, whatever their game, scene or "
				"draft; under your own mute and level, 400 bytes, 5 at once and "
				"then one a second, all your bodies together. At most "
				"6 s of keys, waits and drags, each new screen size 0.3 s of "
				"them (for client parts to redraw; the first before the steps), "
				"4 pictures. "
				"Without steps, one step's fields as parameters (press first, "
				"picture: true one at the end). Answers your body's place before "
				"and after, how far it moved, its components' states (health, "
				"score, inventory...), alive, its by and vars (c:body_var's), the "
				"outputs entities emitted meanwhile (by \"you\" when your body "
				"did it), the screen's buttons (id, label; a list's rows) and "
				"texts (each UI text up for your body, as its client shows it, "
				"{value} filled), pictures: each one's step and t (s from "
				"the start, when it was drawn), and taps: each tap's and drag's "
				"step, t and what it hit (pressed: a button's id; part: the id "
				"of the entity whose client part took it, by handler, and "
				"cancelled: why, for a press ended otherwise; used: an "
				"entity's id; refused: why; ui: other UI; nothing; error), and "
				"drawn: for each step that takes time, the frames the server's "
				"camera drew in it (its own client, 20 a second at most, not a "
				"player's phone; but a client draws only when something asks, so "
				"a game that rests here at 0 rests there too), and by: what asked, "
				"in how many of them: \"entity <id>\" (its look, or its client "
				"part's on_update not answering false), \"part <type>\" (its own "
				"Update handler or particles: every frame), body (a body stepped: "
				"every frame), change (input, a packet or a state, drawn on for "
				"0.3 s), ui (a clock, a blink), sky, players, movers (a track that "
				"moves), controls (a flash, a glitch), effects, hands, camera, "
				"picture, tap, loading (seconds after a scene or another body), "
				"kit (else Kit's), other (a part's own redraw, a step's own "
				"command, one each 5 s); of more than 8 the first 7 and others. An "
				"output emitted again is one entry: count, the "
				"first value and t, last_value and last_t; mute: outputs left "
				"out (\"<output>\" or \"<id>:<output>\", up to 16; muted: how "
				"many were). body: which of your bodies plays it (play_join's), "
				"its screen the pictures' and taps'; get_view then shows that "
				"one's too.",
				R"J({"type": "object", "properties": {
				"body": {"type": "integer", "minimum": 1, "maximum": 4,
					"description": "Which body of yours plays, 1 unless given"},
				"steps": {"type": "array", "maxItems": 16, "items": {"type": "object",
					"description": "One of: keys...; press, row; try_input; wait; picture, width, height; tap, width, height; drag, seconds, width, height; chat",
					"properties": {
					"keys": {"type": "array", "items": {"type": "string"}, "maxItems": 6},
					"actions": {"type": "array", "items": {"type": "string"}, "maxItems": 4},
					"seconds": {"type": "number"}, "yaw": {"type": "number"},
					"pitch": {"type": "number"}, "jump": {"type": "boolean"},
					"use": {"type": "integer"},
					"press": {"description": "A button's entity id or its label"},
					"row": {"type": "integer", "description": "press's list's row, from 1"},
					"try_input": {"type": "object", "properties": {"id": {"type": "integer"},
						"input": {"type": "string"}, "value": {"description": "As the input's type is"}},
					"required": ["id", "input"]},
					"wait": {"type": "number", "description": "Seconds"},
					"picture": {"type": "boolean"},
					"tap": {"type": "array", "items": {"type": "number"}, "minItems": 2,
						"maxItems": 2, "description": "[x, y]: pixels from the top left"},
					"drag": {"type": "array", "items": {"type": "number"}, "minItems": 4,
						"maxItems": 4, "description": "[x0, y0, x1, y1]: pixels, from and to"},
					"chat": {"type": "string", "description": "A line in the server's chat"},
					"width": {"type": "integer"}, "height": {"type": "integer"}}}},
				"keys": {"type": "array", "items": {"type": "string"}, "maxItems": 6},
				"actions": {"type": "array", "items": {"type": "string"}, "maxItems": 4},
				"seconds": {"type": "number"}, "yaw": {"type": "number"},
				"pitch": {"type": "number"}, "jump": {"type": "boolean"},
				"use": {"type": "integer"}, "picture": {"type": "boolean"},
				"width": {"type": "integer"}, "height": {"type": "integer"},
				"press": {"description": "A button's entity id or its label"},
				"row": {"type": "integer", "description": "press's list's row, from 1"},
				"mute": {"type": "array", "items": {"type": "string"}, "maxItems": 16,
					"description": "Outputs left out: \"<output>\" or \"<id>:<output>\""}}})J",
				""},
			{"play_leave", "play_leave", "Takes your body away: the server's "
				"camera stops playing (as it does after 120 s unused). body: that "
				"one of several alone; else all of them.",
				R"J({"type": "object", "properties": {"body": {"type": "integer",
				"minimum": 1, "maximum": 4}}})J", ""},
			{"get_events", "=events", "What came for you since you last asked "
				"(the last 50): try_input's answers (what its runs emitted), "
				"what the entity you watch emitted (at most every 0.2 s: each "
				"output's last value and count), and warnings.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"get_goal_warnings", "=goals", "What a kit/goal's links leave "
				"missing, as the editor warns at Publish: nothing activates it, "
				"no target, no via, no chain of links to its validate_reachable. "
				"Then the level's warnings (publish asks about none of these): "
				"entities still with a default name (type and id); scenes with "
				"no way in (not where players join, not listed, named by no "
				"parameter or custom type); entities lacking a link from an "
				"output or to an input that at least 3 in 4 of their type have "
				"(of 4 or more); in a side view (kit/controls camera side), "
				"scenery wholly in front of the plane by more than side_clip "
				"(lower z, the foreground), which is never drawn; a text's "
				"{<word>:...} of a word Kit has no meaning for (drawn as "
				"written: {<word>:...} is reserved, Kit has {key:<action>} and "
				"{value:time}, {value:time1}, {value:int}, {value:name}); a link into a "
				"kit/ui_text's or kit/sign's value whose text has no {value}, "
				"which drops every value.",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_AGENT_FEEDBACK_1117] 11 (history())
			{"get_history", "=history", "Who changed the game and when, the "
				"newest last: builders' and agents' edits, undos, custom types, "
				"voxels and terrain (repeats counted in times), draft publishes, "
				"checkpoint restores, scenes added; each {time (UTC), by, what, "
				"where (the main round or a draft), times}. since: from that "
				"time on (as an entry's time, or seconds since 1970); limit: the "
				"last that many (50 unless given, 200 at most). Kept since the "
				"server started, the last 500 at most.",
				R"J({"type": "object", "properties": {
				"since": {"description": "A time as the entries' or seconds since 1970"},
				"limit": {"type": "integer"}}})J", ""},
			// [KIT_PLAYTEST_REC] (agent_session())
			{"get_session", "=session", "Builders' playtests as they were "
				"played (every player with edit rights is recorded, one session "
				"a connection; 1 MB a game, the oldest dropped, 7 days at most). "
				"None: the recent sessions, the newest first, each with a "
				"summary (player, start, length, scenes, median fps with the "
				"frames' draw calls, triangles, Kit ms and 3D size, time idle, "
				"marks, errors, the client's browser, OS and GPU); player: only "
				"theirs. session: its rows, each {t "
				"(seconds from its start), kind, ...}: session (start, client: "
				"platform, screen, input, renderer, api, os, browser, msaa, "
				"vsync, max_fps, render_scale, ui_scale, mesh_threads, "
				"memory_mb; end), pos (1 Hz: pos, speed, scene), "
				"event (emit: an output by them; ui, menu: a button's press; "
				"scene: a switch), perf (every 5 s: the client's median fps, "
				"fps5 its 5th percentile, the worst frame's ms and place, draws "
				"and tris (draw calls, triangles) and kit_ms (Kit's Lua) a "
				"frame, render (the 3D's size), battery (percent) and charging "
				"where the browser tells them; idle_s: seconds at the idle "
				"rate (the page hidden, unfocused or a minute untouched, the "
				"window unfocused) or with nothing to draw, left out of the "
				"figures, none if all idle; "
				"the server's tick_ms and tick_max_ms), error (client_part, type, "
				"budget, movement), mark (the builder's note at a moment, F8 "
				"or the pause menu's \"Mark this moment\": pos, scene and the "
				"picture their client drew then, an image after the text, 4 a "
				"call); one repeated within a second or so counted in n. kinds: "
				"only those; since: from that t; 300 rows a call (more: where "
				"to go on). Read the marks first: they are what the builder "
				"wants you to see.",
				R"J({"type": "object", "properties": {
				"player": {"type": "string", "description": "Only this player's sessions"},
				"session": {"type": "integer", "description": "A session's number, from the list"},
				"kinds": {"type": "array", "items": {"type": "string", "enum":
					["session", "pos", "event", "perf", "error", "mark"]}},
				"since": {"type": "number", "description": "Seconds from the session's start"}}})J",
				""},
			{"list_prefabs", "=prefabs", "The prefabs to place: each one's "
				"version, number of copies placed, voxel box and whether it is "
				"yours (save_prefab makes a new version). With prefab: its "
				"entities.",
				R"J({"type": "object", "properties": {"prefab": {"type": "string",
				"description": "A prefab, as \"kit/hut\""}}})J", ""},
			{"list_items", "=items", "The item types (what a kit/pickup, a shop "
				"or a starting kit gives): each one's declaration.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"list_voxel_types", "=voxel_types", "The voxels set_voxels "
				"places: each one's name, kind and whether it is solid; for a "
				"builder's voxel type, also its textures.",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_AGENT_NEXT_2] 6
			{"list_sounds", "=sounds", "The sounds a type's sound parameter "
				"or an item's sound_<action> names: each one's name, author, "
				"version and params (blip1's compact form). With sound: that "
				"one's parameters as put_sound takes them.",
				R"J({"type": "object", "properties": {"sound": {"type": "string",
				"description": "A sound's name, as \"kit/click\""}}})J", ""},
			{"get_voxels", "=voxels", "The voxels of a box of your scene, at "
				"most 4096 cells: a key from characters to voxel names (\".\": "
				"air, \"?\": not loaded), then each layer from y up, each of its "
				"rows from z up, each character one x from at's. The sections "
				"(64 cells a side) it reads are loaded for it, 8 a call at most "
				"(not_loaded says why a \"?\" is left). For the ground's height "
				"over a wide area, use get_ground.",
				R"J({"type": "object", "properties": {
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "Its lowest corner"},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "Cells each way"}},
				"required": ["at", "size"]})J", ""},
			// [KIT_AGENT_VISUALS]
			{"get_ground", "=ground", "The ground's height over an area of "
				"your scene, from its kit/terrain, without loading or generating "
				"anything: rows (from z up) of heights every step cells (from x "
				"up) (a heightmap's surface, or a voxel World's generated top "
				"cell; null past a finite map), at most 1024 cells a side and "
				"4096 heights (step unless given: the least that fits); the sea "
				"level, the map's x, z, width and depth, and the voxel sections "
				"(64 cells a side, [x, y, z]) loaded there. Hand edits, caves "
				"and decorations are only in get_voxels.",
				R"J({"type": "object", "properties": {
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 2, "maxItems": 2, "description": "x, z: its corner"},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 2, "maxItems": 2, "description": "Width (x) and depth (z)"},
				"step": {"type": "integer", "description": "Cells between samples, 1...64"}},
				"required": ["at", "size"]})J", ""},
			{"place", "place", "Places an entity of a type at pos (the "
				"world's, under a parent too), its params set at once if given, "
				"under parent if given. The answer names its new id. A type with "
				"no_position takes a pos too, but has no position. A root type "
				"(list_types: root) goes on the app root; on \"scene\" puts it "
				"on your scene (its own copy). A single type (list_types: "
				"single; kit/environment, kit/controls, kit/game_rules, the "
				"World) is one on the app root and one a scene at most: a "
				"second is refused naming the one there (set its params). kit/environment goes on your "
				"scene in a game of more than one scene (in a one-scene game, on "
				"the app root while it has none); on \"root\" (or parent "
				"\"root\") puts it on the app root: the sky of every scene "
				"without its own. The answer says which. parent \"root\" also "
				"puts a type with no_position on the app root, in every scene: a "
				"game-wide lobby (kit/lobby) and its screens (a kit/ui_panel, "
				"then a kit/ui_scene_list or buttons placed under it), each "
				"linking by to_name into the scene of the player who set it off "
				"(each scene's \"the run\"); a scene's own lobby stays in its "
				"scene.",
				R"J({"type": "object", "properties": {
				"type": {"type": "string", "description": "From list_types"},
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3, "description": "x, y, z"},
				"params": {"type": "object",
					"description": "Parameter values by name"},
				"parent": {"description":
					"An entity's id to put it under (0 or the scene's own id: the scene), or \"root\": the app root"},
				"on": {"type": "string", "enum": ["scene", "root"], "description":
					"A root type's place: your scene's own copy, or the app root"},
				"name": {"type": "string", "description": "Its name (64 bytes at most; none: its type's and id)"},
				"yaw": {"type": "number", "description": "Degrees about y in the world"},
				"pitch": {"type": "number", "description":
					"Degrees about x in the world (90: a kit/polygon lying flat, its points the world's x and z)"}},
				"required": ["type", "pos"]})J", ""},
			{"set_param", "set", "Sets a parameter of an entity's component to "
				"value, checked against its type's declaration. Or params: "
				"several of that component's parameters at once, each checked "
				"first, all or none set, one undo. A scene's kit/environment has "
				"each parameter not set on it from the one above (get_state: "
				"overrides lists those set on it, inherited what the rest are); "
				"inherit: true instead of value makes param inherited again.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer"},
				"comp": {"type": "integer", "description":
					"The component's index on the entity, 0 (the first) unless given"},
				"param": {"type": "string"},
				"value": {"description":
					"A number, string, boolean, array or object, as the parameter's type is"},
				"params": {"type": "object", "description":
					"Instead of param and value: {param: value, ...}"},
				"inherit": {"type": "boolean", "description":
					"Instead of value: a scene's kit/environment's param from the one above again"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			// [KIT_GENERATORS] (4z37f)
			{"run_generator", "build", "Runs a generator (experimental; an "
				"entity whose type "
				"has on_build; get_state's generators lists them, with their last "
				"run): params (some of its parameters' values) set first, then its "
				"children built again: those it made last time replaced, "
				"hand-placed ones kept, one undo. The answer says how many were "
				"kept, new and gone; a refusal (its own error) says why.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer", "description": "The generator's entity"},
				"comp": {"type": "integer", "description":
					"Its component's index, 0 (the first) unless given"},
				"params": {"type": "object", "description":
					"Parameter values by name, set first"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			{"link", "link", "Links an output of an entity's component to an "
				"input of entity `to`: each time the output signals, the input "
				"gets its value. Their value types must be compatible. Or "
				"to_name, by name: each signal reaches the entity of that name "
				"in the scene of the player who set it off (if there is none, "
				"the signal is dropped), so one entity on the root (a vehicle, a "
				"lobby) reaches only that player's scene's entity (each track's "
				"\"the run\"), whereas a link by id reaches the entity it names "
				"whoever set it off.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer", "description": "The entity whose output it is"},
				"comp": {"type": "integer", "description":
					"Its component's index, 0 (the first) unless given"},
				"output": {"type": "string"},
				"to": {"type": "integer", "description": "The entity whose input it is"},
				"to_name": {"type": "string", "description":
					"Instead of to: a name, resolved in the scene of whoever set it off"},
				"input": {"type": "string"}},
				"required": ["id", "output", "input"]})J", R"J({"comp": 0})J"},
			{"delete", "delete", "Deletes an entity, those under it and the "
				"links to them.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}},
				"required": ["id"]})J", ""},
			{"unlink", "unlink", "Removes a link (named as link names it).",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer"}, "comp": {"type": "integer"},
				"output": {"type": "string"}, "to": {"type": "integer"},
				"to_name": {"type": "string"}, "input": {"type": "string"}},
				"required": ["id", "output", "input"]})J", R"J({"comp": 0})J"},
			{"move", "move", "Moves entity id to pos (the world's), turned to "
				"yaw, pitch and roll (degrees; each one left out is kept); or "
				"moves entities ids together by [dx, dy, dz] and turns them turn "
				"degrees around axis (y unless given) about their middle. What "
				"is under them moves along.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer"},
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"yaw": {"type": "number"}, "pitch": {"type": "number"},
				"roll": {"type": "number"},
				"ids": {"type": "array", "items": {"type": "integer"}},
				"by": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"turn": {"type": "number"},
				"axis": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3}}})J", ""},
			{"rename", "rename", "Names an entity as builders see it (\"\": "
				"back to its type and id).",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"name": {"type": "string"}}, "required": ["id", "name"]})J", ""},
			// [KIT_AGENT_VISUALS]
			{"set_comments", "comments", "Sets an entity's comments (a scene's "
				"entity too): notes for builders, like code comments, never sent "
				"to players. Newlines are kept; 4096 bytes at most; \"\": none. "
				"One undo. get_state shows them.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"text": {"type": "string"}}, "required": ["id", "text"]})J", ""},
			{"add_component", "add_component", "Adds a component of an addable "
				"type (list_types with type says) to an entity, its params at "
				"their defaults. One component of each type per entity.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"type": {"type": "string"}}, "required": ["id", "type"]})J", ""},
			{"remove_component", "remove_component", "Removes component comp "
				"(its index) from an entity; not the first, which is what the "
				"entity is.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"comp": {"type": "integer"}}, "required": ["id", "comp"]})J", ""},
			{"set_parent", "parent", "Puts an entity (and what is under it) "
				"under parent, a positioned entity of your scene (0: the scene), "
				"keeping its place in the world; it then moves with its parent "
				"(under a kit/parallax it is drawn as a backdrop by the "
				"parallax's follow and repeat, never met). \"root\" moves an "
				"entity with no position (a kit/lobby, a kit/ui_panel with what "
				"is in it, a root type) onto the app root, into every scene from "
				"then on, its links kept; 0 moves one on the root into your "
				"scene (no position needed). A scene's entity goes under another "
				"scene (0: the root), taking the scenes under it along; it then "
				"has that scene's game-wide types where it has none of its own.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"parent": {"description": "An entity's id, 0 or \"root\""}},
				"required": ["id", "parent"]})J",
				""},
			{"duplicate", "duplicate", "Copies entities ids (each with what is "
				"under it) offset by [dx, dy, dz]; links and entity params among "
				"them point to the copies. The answer names the new ids.",
				R"J({"type": "object", "properties": {
				"ids": {"type": "array", "items": {"type": "integer"}},
				"by": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3}},
				"required": ["ids", "by"]})J", ""},
			{"place_prefab", "place", "Places a copy of a prefab "
				"(list_prefabs) at pos, turned turn degrees (a multiple of 90), "
				"its voxels written into the world; it follows the prefab's new "
				"versions. free: its voxels as a moving object instead; "
				"detached: plain entities that follow nothing.",
				R"J({"type": "object", "properties": {
				"prefab": {"type": "string"},
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"turn": {"type": "number"}, "parent": {"type": "integer",
					"description": "0 or the scene's own id: the scene"},
				"free": {"type": "boolean"}, "detached": {"type": "boolean"}},
				"required": ["prefab", "pos"]})J", ""},
			// [KIT_AGENT_NEXT_2] 4 (scatter_ops(), agent_batch())
			{"scatter_prefab", "scatter", "Places copies of a prefab, each as "
				"place_prefab places one, all one undo (if one is refused, none "
				"is placed): count copies (8 unless given) at random (seed) in "
				"area [x0, z0, x1, z1], at least spacing cells apart (4 unless "
				"given), or along path (2 to 64 points [x, y, z]) every spacing "
				"cells from its first point; each on the ground (a heightmap's "
				"surface; a voxel World's generated top, hand edits not seen; "
				"none past a map) unless ground: false (then the path's own y). "
				"turn: degrees, a multiple of 90, or \"random\". 64 copies a "
				"call at most.",
				R"J({"type": "object", "properties": {
				"prefab": {"type": "string"},
				"area": {"type": "array", "items": {"type": "number"},
					"minItems": 4, "maxItems": 4},
				"count": {"type": "integer"}, "spacing": {"type": "number"},
				"seed": {"type": "integer"},
				"path": {"type": "array", "items": {"type": "array"},
					"minItems": 2, "maxItems": 64},
				"ground": {"type": "boolean"},
				"turn": {"description": "Degrees (a multiple of 90) or \"random\""},
				"free": {"type": "boolean"}, "detached": {"type": "boolean"}},
				"required": ["prefab"]})J", ""},
			{"save_prefab", "save_prefab", "Saves entities ids as the prefab "
				"\"<your account>/<name>\" (a new version if there is one), "
				"placeable from then on; they stay as they are. Or root, a "
				"placed copy of a prefab of yours: what is under it becomes the "
				"prefab's new version, and every copy follows. Either way with "
				"the voxels of box (air: its air cells too, clearing where it is "
				"placed).",
				R"J({"type": "object", "properties": {
				"ids": {"type": "array", "items": {"type": "integer"}},
				"name": {"type": "string", "description": "Letters, digits and _"},
				"root": {"type": "integer"},
				"box": {"type": "array", "items": {"type": "integer"},
					"minItems": 6, "maxItems": 6,
					"description": "x0, y0, z0, x1, y1, z1: two corners"},
				"air": {"type": "boolean"}}})J", ""},
			{"set_voxels", "set_voxel", "Places voxel (list_voxel_types; "
				"\"air\" digs) in each cell of a box of your scene, at most 512 "
				"cells, one undo. param: a shape's facing; tint: 0...15. Stops "
				"at a refused cell (one not loaded: no player near it).",
				R"J({"type": "object", "properties": {
				"voxel": {"type": "string"},
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "[1, 1, 1] unless given"},
				"param": {"type": "integer"}, "tint": {"type": "integer"}},
				"required": ["voxel", "at"]})J", ""},
			// [KIT_AGENT_NEXT_2] 4 (region_op())
			{"edit_voxels", "region", "Edits a box of voxels of your scene at "
				"once, one undo. action fill (voxel; param, tint as "
				"set_voxels'), hollow (the inside made air; voxel: the shell "
				"made of it, else left as it is), clear (air), replace (voxel's "
				"cells with `with`), copy (the box into your clipboard), paste "
				"(the copy, its low corner at `at`, turned turn degrees, a "
				"multiple of 90; air: its air cells too, else what is there "
				"stays), move (the box's cells to `to`, likewise; the box "
				"cleared first). size: 32 a side at most. The sections it "
				"touches are loaded for it, 8 a call at most: while one is being "
				"generated, it is refused with nothing changed; call again. "
				"Cells past a heightmap's map are skipped. get_voxels reads the "
				"result.",
				R"J({"type": "object", "properties": {
				"action": {"type": "string", "enum": ["fill", "hollow", "clear",
					"replace", "copy", "paste", "move"]},
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3,
					"description": "The box's low corner (paste: the copy's)"},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "Cells each way"},
				"voxel": {"type": "string"},
				"with": {"type": "string", "description": "replace's new voxel"},
				"to": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "move's low corner"},
				"turn": {"type": "number"}, "air": {"type": "boolean"},
				"param": {"type": "integer"}, "tint": {"type": "integer"}},
				"required": ["action", "at"]})J", ""},
			{"edit_terrain", "terrain", "Edits a heightmap World's ground over "
				"an area of your scene at once (the editor's brushes on a "
				"rectangle, no falloff), one undo: tool raise or lower (by "
				"amount cells, 1 unless given, 64 at most), flatten (to level), "
				"smooth (toward the neighbours' mean, strength 1 to 5, 2 unless "
				"given; again for more). area [x0, z0, x1, z1], 256 cells a side "
				"at most. The ground's layers follow (stone where steep). "
				"get_ground reads it back. For a voxel World's ground, use "
				"edit_voxels.",
				R"J({"type": "object", "properties": {
				"tool": {"type": "string", "enum": ["raise", "lower", "flatten",
					"smooth"]},
				"area": {"type": "array", "items": {"type": "number"},
					"minItems": 4, "maxItems": 4},
				"amount": {"type": "number"}, "level": {"type": "number"},
				"strength": {"type": "integer"}},
				"required": ["tool", "area"]})J", ""},
			// [KIT_AGENT_VISUALS]
			{"put_texture", "texture_put", "Uploads a texture, as the editor's "
				"Upload does: a square PNG, its side a power of two 8...128, 64 "
				"KiB at most, decoded and saved again; it is named "
				"\"kit/up/<hash>.png\" (the same image gets the same name). Or "
				"makes a recipe texture as the editor's texture designer does: "
				"recipe, saved as \"<your account>/<name>\" (a new version if "
				"there is one); it is named \"generated/weave/weave1/...\", and "
				"every client draws it from that. The answer is its name. voxel: "
				"also makes a voxel type of yours wearing it, \"<your "
				"account>/<name>\" (a new version if there is one), placeable "
				"with set_voxels and a kit/part's or kit/polygon's voxel "
				"parameter.",
				R"J({"type": "object", "properties": {
				"png": {"type": "string", "description": "The PNG's bytes in base64"},
				"recipe": {"description": "\"weave1:...\" (list_textures: the project's and the presets'), or a table {size (16, 32, 64), pattern (none, bricks, tiles, planks, cobbles, stripes), seed (0...1048575), color_a, color_b, gap_color, speckle_color (\"#rrggbb\"), grain, contrast, balance, ridge, relief, gap, offset, jitter, variation, bevel, speckle (0...1), stretch (-1...1), octaves (1...4), count (1...16), levels (0...16)}, those not given their defaults"},
				"name": {"type": "string", "description": "A recipe's: letters, digits and _"},
				"voxel": {"type": "object", "description":
					"{name (letters, digits and _), face (all, top or bottom: which this texture is; all unless given), texture, top, bottom (the other faces': a texture's name or a recipe), kind (solid, leaves, plant, water; solid unless given), solid (true unless given), transparent, light (0...15), friction (0...10, 1 unless given), surface (a tag)}"}}})J", ""},
			// [KIT_TEXTURE_DESIGNER]
			{"list_textures", "=textures", "The textures a voxel type may "
				"wear: uploads, the project's recipe textures (name, version, "
				"recipe, texture: the name a voxel wears) and the presets' "
				"recipes. With texture (a recipe texture's name or a recipe): "
				"its recipe as put_texture's table.",
				R"J({"type": "object", "properties": {"texture": {"type": "string"}}})J", ""},
			// [KIT_AGENT_NEXT_2] 6 (agent_put_sound())
			{"put_sound", "sound", "Makes or changes a sound as the editor's "
				"sound designer does: name, made as \"<your account>/<name>\", "
				"or the whole name of a builder's sound (a new version; not "
				"Kit's or a package's: list_sounds gives its params to copy); "
				"256 sounds a game, no undo, not in a draft. The whole name is "
				"what a type's sound parameter names. sound: blip1's compact "
				"form (list_sounds), or a table {wave (square, saw, sine, noise, "
				"triangle), seed, env_attack, env_sustain, env_punch, env_decay, "
				"base_freq, freq_limit, freq_ramp, freq_dramp, vib_strength, "
				"vib_speed, arp_mod, arp_speed, duty, duty_ramp, repeat_speed, "
				"pha_offset, pha_ramp, lpf_freq, lpf_ramp, lpf_resonance, "
				"hpf_freq, hpf_ramp, volume, trem_depth, trem_speed, crackle, "
				"pluck, layers: [{at (s), wave, ...}] (15 at most)}: each 0...1 "
				"(the ramps, arp_mod and pha_offset -1...1), clamped; those not "
				"given take the designer's defaults. delete: true deletes sound "
				"name (its whole name; not Kit's or a package's). The answer is "
				"its name, version and compact form.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "Letters, digits and _"},
				"sound": {"description": "\"blip1:...\" or a table"},
				"delete": {"type": "boolean"}},
				"required": ["name"]})J", ""},
			// [KIT_CUSTOM_TYPES]
			{"put_type", "type_put", put_about.c_str(),
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description":
					"local/<name> or <name>: letters, digits and _"},
				"source": {"type": "string", "description":
					"The type's file, 64 KiB at most"},
				"client": {"type": "string", "description":
					"Its client part, 32 KiB at most (left out: kept as it is; \"\": none)"},
				"check": {"type": "boolean", "description":
					"Only tried (syntax, load), nothing changed or saved"}},
				"required": ["name", "source"]})J", ""},
			// [KIT_AGENT_FEEDBACK_1117] 1 (type_edits())
			{"edit_type", "type_edit", "Changes a custom type in place: each "
				"of edits replaces its find with its replace, in order, in the "
				"type's source or (client: true) its client part; each find must "
				"be there exactly once at its turn, else nothing is changed and "
				"the answer names the edit. Then the type is put as put_type "
				"puts it (its checks, loaded at once, one undo; in a draft: there "
				"only, until publish). "
				"get_type reads the files.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "local/<name> or <name>"},
				"edits": {"type": "array", "minItems": 1, "maxItems": 32, "items": {
					"type": "object", "properties": {
					"find": {"type": "string", "description": "Text found there exactly once"},
					"replace": {"type": "string"},
					"client": {"type": "boolean", "description":
						"In its client part (the source unless given)"}},
					"required": ["find", "replace"]}},
				"check": {"type": "boolean", "description":
					"Only tried (syntax, load), nothing changed or saved"}},
				"required": ["name", "edits"]})J", ""},
			{"delete_type", "type_delete", "Deletes a custom type nothing uses "
				"(no entity, prefab or round's start has it). One undo; in a "
				"draft: there only, until publish.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"new_scene", "new_scene", "Makes a scene (letters, digits and _) "
				"and takes your edits there; copy: true copies your scene's "
				"World into it (without it: empty, no ground). parent: the scene "
				"it goes under (none: the root). Not in a draft: scenes are the "
				"game's.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"copy": {"type": "boolean"}, "parent": {"type": "string"}},
				"required": ["name"]})J", ""},
			// [KIT_SCENE_DUPLICATE]
			{"duplicate_scene", "duplicate_scene", "Copies scene name (none: "
				"yours) as a new scene beside it, as the Scenes window's "
				"Duplicate does, and takes your edits there: the next free name "
				"(track_2...), its entities new ids, the links and entity "
				"parameters among them onto the copy's, those onto entities "
				"outside it as they are, its World's voxels, heightmap and "
				"decorations. Its kit/scene_info title gets \" (<name>)\" "
				"after it; a scene list naming the scene (kit/arena's maps) "
				"gets the copy too, with that entity's links into the scene "
				"also into the copy. One undo; not in a draft. While Running "
				"it is added unlisted. Answers as import_scene.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}}})J",
				""},
			// [KIT_ROOT_EDIT] the editor's Remove scene
			{"delete_scene", "remove_scene", "Removes scene name, all its "
				"entities and the links to them, one undo (its World's voxels "
				"stay), as the editor's Remove scene does. Refused for the "
				"game's first scene, one with scenes under it, one with a player "
				"in it (unlist it: they leave as they finish) and in a draft "
				"(scenes are the game's). Your edits there go to the game's "
				"first scene.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"switch_scene", "scene", "Takes your edits to another scene "
				"(get_state lists them).",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"undo", "undo", "Takes back your last edit (yours only).",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_AGENT_NEXT_2] 4 (agent_batch())
			{"batch", "batch", "Many edits in one call, one "
				"undo: ops [{tool, args}] (64 at most), each as that tool alone "
				"would do it, in order. One op alone: any tool of this server's, "
				"in your own list or not (get_guide topic \"tools\" lists them), "
				"called and answered as itself, and as whole as that tool is. "
				"More, all or nothing: place, place_prefab, set_param, "
				"link, unlink, delete, move, rename, set_comments, "
				"add_component, remove_component, set_parent, duplicate, "
				"set_voxels, edit_voxels, edit_terrain. Every op is checked "
				"before any runs (its tool, its required args); if one is "
				"refused while they run, those before it are taken back and "
				"nothing is changed. An arg {\"id_of\": k} is the id op k (from "
				"0) made. The answer is each op's answer.",
				R"J({"type": "object", "properties": {
				"ops": {"type": "array", "maxItems": 64, "items": {"type": "object",
					"properties": {"tool": {"type": "string"},
					"args": {"type": "object"}}, "required": ["tool"]}}},
				"required": ["ops"]})J", ""},
			// [KIT_AGENT_NEXT_1] 2: the sandbox (agent_draft() and on)
			{"draft", "draft", "Moves you into a draft of your own, as the "
				"editor's Draft does: a copy of the game's start, running, for "
				"you alone; the main round (the builders' and players') is left "
				"as it is. Your edits, start and stop (in a draft: its round "
				"from its start again), get_view (the server's camera follows), "
				"get_state (its session says where you are) and playtest go "
				"there; edits to what is the game's (custom types, scenes, voxel "
				"types, items, sounds, the World, the app root's environment) "
				"are refused there; a scene's own kit/environment is the draft's "
				"(place puts one there). publish puts what you changed into the "
				"game's start; leave_draft drops it. It ends on leave_draft or "
				"after 5 minutes without a call of yours, never for lack of a "
				"connection; 8 sessions a server at most, drafts and rounds "
				"together. Your builder's Draft button takes them into it to see "
				"it.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"publish", "publish", "In your draft: writes it over the game's "
				"start, as the editor's Publish does: the entities you changed "
				"as the draft has them, the voxels you set and the custom types "
				"you put, changed or deleted (live at once, Running too; a "
				"deleted one the game still uses stays, and the answer says so), "
				"one edit (undo in the main round takes it back, the voxels "
				"not); the draft goes on. Refused while the draft has goal "
				"warnings (get_goal_warnings, which the editor's Publish asks "
				"about), or when a custom type you changed was changed in the "
				"game too since (it says which and by whom), unless anyway: "
				"true; and when a type does not load, nothing changed.",
				R"J({"type": "object", "properties": {"anyway": {"type": "boolean",
				"description": "Publish with goal warnings, and over custom types changed in the game meanwhile"}}})J", ""},
			{"leave_draft", "leave_draft", "Goes back to the main round: your "
				"draft ends, and what publish did not take goes with it, custom "
				"types too (a builder in it goes back too).",
				R"J({"type": "object", "properties": {}})J", ""},
			{"checkpoint", "checkpoint", "Saves the game's start (what stop "
				"goes back to: the main round's, from a draft too) as checkpoint "
				"name, in the game's save: the composition (entities, "
				"components, params, links, comments), each component's start "
				"state, each World's edited voxels, heightmap samples and "
				"placed decorations, and the game's own types (local/...), "
				"prefabs, items, sounds, voxel types and recipe textures. The "
				"same name again replaces it; delete: true deletes it (or the "
				"builder: Checkpoints... in the editor's New tab). At most 16 "
				"checkpoints and 32 MiB a game (list_checkpoints): past either, "
				"it is refused: delete one first.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "1 to 64 bytes"},
				"delete": {"type": "boolean"}}, "required": ["name"]})J", ""},
			{"list_checkpoints", "=checkpoints", "The checkpoints: each one's "
				"name, by, time (UTC), bytes, entities, edited voxel cells and "
				"own (how many types, prefabs and so on; none: made by an older "
				"Buildat, without them); their total and the caps.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"restore_checkpoint", "restore", "Puts checkpoint name back as "
				"the game's start: the composition (one edit, which undo takes "
				"back, though not the voxels), the start states and the edited "
				"voxels (each section edited now or then generated again, its "
				"cells over it), a heightmap's edited samples and placed "
				"decorations (the map generated again under them where they "
				"differ), and first the game's own types, prefabs, items, sounds "
				"and voxel types that changed or were deleted since. Those added "
				"since stay, listed in the answer, as is what was put back. A "
				"type of its that no longer loads refuses it, nothing changed. "
				"Undo does not take the types and the rest back: restoring "
				"\"before restore <name>\" does. Players' kept state (kept = "
				"true: best times) is in no checkpoint: what an older type does "
				"not declare, and an entity's that goes, is lost for good. "
				"Refused while an open draft has an entity on a type it changes "
				"(a type the draft has changed itself stays as it is there). "
				"Only in the main "
				"round and Stopped: it is refused from a draft (the draft is a "
				"copy and stays as it is: leave_draft first) and while Running "
				"(stop first, asking the builder). The start as it was is "
				"kept first as the checkpoint \"before restore <name>\" "
				"(replacing one so named); refused if that passes the caps.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"diff", "=diff", "What changed. In a draft: the draft against the "
				"game's start as it is now (what publish brings). With "
				"checkpoint: that checkpoint against the start now. entities: "
				"added, removed, moved (pos in its parent's frame, yaw, pitch, "
				"roll), renamed, params (was and now), components added or "
				"removed, links, comments; voxels: the cells changed, counted "
				"per 16-cell box (its min and max cell); with checkpoint, types, "
				"prefabs, items, sounds, voxel types and recipe textures too: "
				"{name, change: added, removed or changed since}. Each list 40 "
				"at most, "
				"the rest counted (<list>_more); summary sums it up.",
				R"J({"type": "object", "properties": {"checkpoint": {"type": "string",
				"description": "None: the draft against the start"}}})J", ""},
			// [KIT_AGENT_NEXT_1] 3b (playtest_start())
			{"playtest", "playtest", "Runs bots in your draft for seconds (the "
				"game's: real time on most servers), from its start again, then "
				"puts it back at its start (as stop: what play made gone; the "
				"voxels play wrote stay). The bots are the kit/bot prefab's (a "
				"walker that does the kit/goals a player would, one at a time) "
				"and join as players do (a kit/spawner of players places them, "
				"spread around it). Outside a draft it is refused, unless main: "
				"true and the main round is Stopped (it is started for the "
				"playtest, every player in it, and stopped after). One playtest "
				"at a time on a server. Answers at once: playtest_report reads "
				"the report.",
				R"J({"type": "object", "properties": {
				"bots": {"type": "integer", "description": "1 to 8, 2 unless given"},
				"seconds": {"type": "integer", "description": "5 to 120, 30 unless given"},
				"main": {"type": "boolean", "description": "The main round, Stopped"}}})J",
				""},
			{"playtest_report", "=playtest", "The last playtest's report (while "
				"it runs, so far): each bot's finish time (a kit/goal done whose "
				"done links to no other goal) or outcome, its goals done, deaths "
				"(time, cause: the damage type and by what, place) and stuck "
				"(kit/bot's stuck output, why); stuck spots (where bots moved "
				"under 1.5 cells in 4 s, clustered within 3 cells: place, bots, "
				"times); the goal warnings at its start; a summary.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"start", "play", "Starts the round (Play): the composition runs, "
				"live, with the players in it. Edits go on while it runs. In "
				"your draft (which always runs): its round from its start again.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"stop", "stop", "Ends the round (Stop): the world goes back to "
				"its start, and what play made is gone. In your draft: its round "
				"from its start again (your edits kept, the voxels play wrote "
				"too).",
				R"J({"type": "object", "properties": {}})J", ""},
			{"try_input", "try", "Running: sends value to entity id's input "
				"as a link would; what its runs emit comes in get_events. as: who "
				"set it off (the `by` its handlers get, whose scene a link by "
				"name goes to): \"nobody\" unless given (as a link from no "
				"player: a timer's), \"me\" (your body: play_join's, a player as "
				"any other), or a player's name in the round (\"this rider "
				"crashed\"). body: 2 to 4: as that body of yours (play_join's).",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"input": {"type": "string"}, "value": {"description":
					"As the input's type is; none for a \"none\" input"},
				"as": {"type": "string", "description":
					"\"nobody\" (unless given), \"me\" or a player's name"},
				"body": {"type": "integer", "minimum": 1, "maximum": 4,
					"description": "As that body of yours (as me)"}},
				"required": ["id", "input"]})J", R"J({"as": "nobody"})J"},
			{"watch", "watch", "Watches entity id's outputs (one entity at a "
				"time; 0 stops): what they emit comes in get_events.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}},
				"required": ["id"]})J", ""},
			{"clear_kept", "clear_kept", "Resets the kept state (a type's "
				"state with kept = true: what play never resets, a game's best "
				"times) of entity id's component comp to its defaults; with key, "
				"only removes that key from each kept table that has it (one "
				"player's best from kit/records' bests, by their name; refused "
				"if none has it), the rest kept. One undo.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"comp": {"type": "integer", "description": "From 0"},
				"key": {"type": "string", "description": "Only this key of the kept tables (a player's name)"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			// [KIT_API_1]
			{"clear_old_params", "clear_old_params", "Removes the old_params "
				"of entity id's component comp: the values an upgrade of its "
				"type left out (shown in get_state, logged). One undo.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"comp": {"type": "integer", "description": "From 0"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			{"keep", "keep", "When Stopped: puts the builds the last Stop "
				"discarded (what players built and made in play) into the start: "
				"all of them, or those named in names.",
				R"J({"type": "object", "properties": {"names": {"type": "array",
				"items": {"type": "string"}}}})J", ""},
			{"set_builder", "builder", "Grants (on: true) or removes an "
				"account's edit rights. The Host's only: needs an admin token.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "The account"},
				"on": {"type": "boolean"}}, "required": ["name", "on"]})J", "",
				"admin"},
			// [KIT_PROJECT_EXPORT]
			{"export_template", "=export", "The game's start (what stop goes "
				"back to) as a Workbench template, the files the editor's Export "
				"this game zips: {of (the game's start; in a draft: the "
				"draft), game (its name), files: {path: text}, base64: "
				"{path: its bytes}}. meta.json, LICENSE (all rights reserved), "
				"composition.json, types/<name>.lua and .client.lua, items.json, "
				"sounds.json, voxels.json, prefabs.json, weaves.json; "
				"textures/<hash>.png and edits.bin (the World's hand-edited "
				"voxels and heightmap, zlib) in base64. Zipped, they are what "
				"New's Start from: From a file... takes; as a directory, what "
				"the repo's templates/ holds. warning: the experimental parts "
				"of Kit it uses (outside Kit API 1; get_guide), as publishing "
				"says them.",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_SCENE_PACKAGES]
			{"export_scene", "=export_scene", "One scene of the game's start "
				"as a scene package, the files the editor's Export this scene "
				"zips, as export_template gives them: meta.json (kind scene, its "
				"game), LICENSE, composition.json (the scene entity and those "
				"under it, the scenes under it among them; the rules it has from "
				"above on an entity \"Rules from above\"; \"outside\": by name, "
				"the entities outside it that its links and entity parameters "
				"name), the custom types, rows and textures it uses, edits.bin "
				"(each scene's World's). The Scenes window's Import a scene... "
				"takes the zip into another game; import_scene takes these "
				"files.",
				R"J({"type": "object", "properties": {"scene": {"type": "string",
				"description": "Its name; none: the scene the agent is in"}}})J",
				""},
			// (kit_plan 4z37i)
			{"import_scene", "import_scene", "Adds a scene package as a new "
				"scene, as the Scenes window's Import a scene... adds a file: "
				"export_scene's files and base64 (of this game or another), "
				"checked as a file is (its files, sizes, meta.json's kind and "
				"version). It gets the next free name (track, track_2...) and "
				"its entities new ids; a link or entity parameter onto an entity "
				"outside it goes to this game's entity of that name, or is left "
				"out if there is none (dropped); its custom types and rows that "
				"this game already has stay as this game's (kept). While "
				"Running, it is added unlisted. Answers {what, scene, dropped, "
				"kept}.",
				R"J({"type": "object", "properties": {
				"files": {"type": "object", "description": "export_scene's files: {path: text}"},
				"base64": {"type": "object", "description": "export_scene's base64: {path: bytes}"},
				"parent": {"type": "string", "description": "The scene it goes under; none: the root"}},
				"required": ["files"]})J", ""},
			{"list_games", "=projects", "The app's games (its saves): each "
				"one's name, bytes on disk and whether it runs. Needs an admin "
				"token, as the Games page is an admin's.",
				R"J({"type": "object", "properties": {}})J", "", "admin"},
			{"copy_game", "=copy_project", "Copies game name as a new game, "
				"to: all of it, as saved now (a running one's round and kept "
				"state too). Needs an admin token.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"to": {"type": "string"}}, "required": ["name", "to"]})J", "",
				"admin"},
			{"rename_game", "=rename_project", "Renames game name to to; not "
				"the running one. Needs an admin token.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"to": {"type": "string"}}, "required": ["name", "to"]})J", "",
				"admin"},
			// [KIT_AGENT_OPEN_GAME]
			{"open_game", "=open_project", "Opens game name on the server in "
				"place of the running one, which is saved as it is and left (its "
				"drafts end). Everyone in it is sent to the new one, so with "
				"other people in it this is refused, saying how many: ask your "
				"user before anyway: true. The answer comes before the switch; "
				"then get_state: it waits for the new game, and its save is the "
				"game's name, or it says why the game did not load. Needs an "
				"admin token.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"anyway": {"type": "boolean", "description": "With other people in the running game too"}},
				"required": ["name"]})J", "", "admin"},
			{"new_game", "=new_project", "Makes a new game called name and "
				"opens it, as open_game does: ground to build on and nothing "
				"else, or a copy of a template. Needs an admin token.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"template": {"type": "string", "description": "crag_trial, chess, ...: one not there is refused with the names of all. None: empty"},
				"anyway": {"type": "boolean", "description": "With other people in the running game too"}},
				"required": ["name"]})J", "", "admin"},
			// [KIT_SERVER_PUBLISH]
			{"publish_game", "server_publish", "Publishes the game's start as "
				"a template on an Aitta the server lists, as the server: its "
				"author name and key, published_by your account (shown in the "
				"release), the LICENSE naming you. Needs the right to publish as "
				"the server (the Host's to give; an admin has it). Answers when "
				"the Aitta has taken it, naming the experimental parts of Kit "
				"it uses (outside Kit API 1: they may change).",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "The package's name: a-z, 0-9 and _"},
				"version": {"type": "string", "description": "SemVer; none: the one after the last published"},
				"license": {"type": "string", "enum": ["CC0-1.0", "CC-BY-4.0",
				"CC-BY-SA-4.0", "MIT", "LicenseRef-All-rights-reserved"]},
				"description": {"type": "string", "description": "300 characters at most"},
				"title": {"type": "string", "description": "40 bytes at most; none: the game's"},
				"aitta": {"type": "string", "description": "One of list_aitta's Aittas"}},
				"required": ["name", "license", "aitta"]})J", R"J({"what": "project"})J",
				"publisher"},
			{"publish_scene", "server_publish", "Publishes one scene as a scene "
				"package (export_scene's files) on an Aitta the server lists, as "
				"the server, as publish_game does.",
				R"J({"type": "object", "properties": {
				"scene": {"type": "string", "description": "Its name; none: the scene the agent is in"},
				"name": {"type": "string"}, "version": {"type": "string"},
				"license": {"type": "string", "enum": ["CC0-1.0", "CC-BY-4.0",
				"CC-BY-SA-4.0", "MIT", "LicenseRef-All-rights-reserved"]},
				"description": {"type": "string"}, "title": {"type": "string"},
				"aitta": {"type": "string"}},
				"required": ["name", "license", "aitta"]})J", R"J({"what": "scene"})J",
				"publisher"},
			{"publish_kit_package", "server_publish", "Publishes your prefabs, "
				"voxel types, item types and sounds (as Publish my prefabs... "
				"does) as a Kit package on an Aitta the server lists, as the "
				"server, its names changed to the server author's, as "
				"publish_game does.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string"}, "version": {"type": "string"},
				"license": {"type": "string", "enum": ["CC0-1.0", "CC-BY-4.0",
				"CC-BY-SA-4.0", "MIT", "LicenseRef-All-rights-reserved"]},
				"description": {"type": "string"}, "aitta": {"type": "string"}},
				"required": ["name", "license", "aitta"]})J", R"J({"what": "prefabs"})J",
				"publisher"},
			{"list_aitta", "aitta_list", "The packages of a kind on the Aittas "
				"the server lists (the Host's list; no others), the newest "
				"release of each: [{aitta, key, author, name, version, title, "
				"description, game, sha256, review, buildat_version}]. game "
				"(\"<author>/<name>\", get_state's): only those made for it.",
				R"J({"type": "object", "properties": {
				"kind": {"type": "string", "enum": ["scene", "kit", "template"]},
				"game": {"type": "string"}}, "required": ["kind"]})J", ""},
			{"install_from_aitta", "aitta_install", "Fetches a package that "
				"list_aitta lists, by its key and Aitta; the server checks its "
				"signature and asks its Aitta whose key it is. A scene is added "
				"to the game as a new scene (unlisted while Running) with the "
				"scenes under it, under parent (none: the root), a Kit package "
				"(and those it depends on) is installed into it; a template "
				"(needs an admin token) goes into New's Start from.",
				R"J({"type": "object", "properties": {
				"kind": {"type": "string", "enum": ["scene", "kit", "template"]},
				"key": {"type": "string", "description": "list_aitta's key, <fp>/<name>"},
				"aitta": {"type": "string"},
				"parent": {"type": "string", "description": "A scene's: the scene it goes under"}},
				"required": ["kind", "key", "aitta"]})J",
				""},
			{"publish_log", "=publish_log", "What was published as the server: "
				"[{time, builder: {account, starport_id}, package, kind, "
				"version, sha256, aitta}], the oldest first. Needs an admin "
				"token.",
				R"J({"type": "object", "properties": {}})J", "", "admin"},
		};
		return t;
	}

	// [KIT_AGENT_OPEN_GAME] What a request that waited over a switch may
	// still do, not having seen the game it comes to: the reads, and the
	// tools that name their game (open_game and new_game only where no game
	// was before). An edit's ids are the game before's
	static const std::set<ss_> ANY_GAME = {
		"get_state", "list_types", "get_type", "get_guide", "analyze_music",
		"get_links", "get_log", "get_view", "get_events", "get_goal_warnings",
		"get_history", "get_session", "list_prefabs", "list_items",
		"list_voxel_types", "list_sounds", "get_voxels", "get_ground",
		"list_textures", "list_checkpoints", "diff", "playtest_report",
		"export_template", "export_scene", "publish_log",
		"list_games", "copy_game", "rename_game", "open_game", "new_game",
	};

	const Module::Agent *Module::agent_of(size_t peer)
	{
		auto it = m_agent_peers.find(peer);
		auto a = it == m_agent_peers.end() ? m_agents.end() :
				m_agents.find(it->second);
		return a == m_agents.end() ? nullptr : &a->second;
	}

	void Module::on_http(const network::HttpRequest &r)
	{
		if(r.path != "/api/v1/mcp" || m_switching)
			return;
		// (told twice around a switch: once handled)
		bool mine = false;
		network::access(m_server, [&](network::Interface *i){
			mine = i->http_take(r.peer, &m_mcp_held);
		});
		if(!mine)
			return;
		if(!m_mcp.call){
			m_mcp.module = MODULE;
			m_mcp.server_name = "buildat-kit";
			m_mcp.calls_per_min = AGENT_CALLS;
			m_mcp.fails_per_min = AGENT_FAILS;
			m_mcp.on_off = [this](){
				while(!m_agents.empty())
					drop_agent(m_agents.begin()->first, "agent access is off");
			};
			m_mcp.on_banned = [this](const ss_ &id){
				drop_agent(id, "its account is banned");
			};
			// The guide, as Claude Code puts it into the model's context (a
			// resource it only lists): get_guide has it whole
			m_mcp.instructions = [this](const accounts::Interface::AgentToken &at){
				return m_hosted ? agent_guide(at.name+"'s agent", false) :
						ss_("Buildat ")+BUILDAT_VERSION+" server. Its tools "
						"refuse: "+not_hosted_text();
			};
			m_mcp.list = [this](const accounts::Interface::AgentToken &at,
					json::Value &list){
				// [KIT_AGENT_FEEDBACK_1117] 14: as account_of() and
				// may_publish() see the token's agent
				bool admin = false, publisher = false;
				accounts::access(m_server, [&](accounts::Interface *i){
					admin = at.scope == "admin" && i->is_admin(at.name);
					publisher = i->is_admin(at.name) || i->has_priv(at.name,
							"publisher");
				});
				for(const AgentTool &t : agent_tools()){
					if(t.who && !(ss_(t.who) == "admin" ? admin : admin || publisher))
						continue;
					json::Value o = json::object();
					o.set("name", t.name);
					o.set("description", t.about);
					o.set("inputSchema", json::load_string(t.schema));
					list.append(o);
				}
			};
			m_mcp.has_tool = [this](const ss_ &name){
				for(const AgentTool &x : agent_tools())
					if(name == x.name)
						return true;
				return false;
			};
			m_mcp.call = [this](const accounts::Interface::AgentToken &at,
					const ss_ &called, const json::Value &given,
					accounts::mcp::Call &c){
				// [MCP_NEW_TOOLS] A batch of one op is that tool, called by
				// this token as by its own name: how a tool newer than the
				// list an agent read as it connected is reached
				ss_ name = called;
				json::Value args = given;
				const json::Value &ops = given.get("ops");
				if(name == "batch" && given.size() == 1 && ops.is_array() &&
						ops.size() == 1){
					const json::Value one = ops.at(0u);
					const ss_ tool = jstr(one, "tool");
					const json::Value &oa = one.get("args");
					if(tool != "batch" && m_mcp.has_tool(tool) &&
							(oa.is_undefined() || oa.is_object())){
						name = tool;
						args = oa;
					}
				}
				const AgentTool *t = nullptr;
				for(const AgentTool &x : agent_tools())
					if(name == x.name)
						t = &x;
				m_mcp_defer = 0;
				m_mcp_late.clear();
				m_mcp_pngs.clear();
				if(m_mcp_held && m_hosted && can_edit_account(at.name)){
					auto game = [](const ss_ &n){
						return n.empty() ? ss_("no game") : "the game "+n;
					};
					const ss_ went = "the server went from "+game(m_switched_from)+
							" to "+game(m_host.project);
					// (open_game's and new_game's `anyway`, or its not being
					// needed, was about the people of the game before)
					if(!ANY_GAME.count(name) || (!m_switched_from.empty() &&
							(name == "open_game" || name == "new_game"))){
						c.failed = true;
						c.text = "Refused: "+went+" while this waited, so nothing "
								"was done. Look with get_state, then send it again "
								"if it is meant for this one";
						return;
					}
					c.note = "("+went+" while this waited: the answer is of "+
							game(m_host.project)+")";
				}
				c.text = agent_tool(at, *t, args, c.failed);
				// [KIT_SERVER_PUBLISH] its answer from a thread (mcp_answer());
				// [KIT_PLAYTEST_REC] get_session's marks' pictures
				c.defer = m_mcp_defer;
				c.late = m_mcp_late;
				c.pngs.swap(m_mcp_pngs);
				m_mcp_defer = 0;
			};
		}
		m_mcp.serve(m_server, r, m_mcp_waits);
	}

	// The agent's peer, made at its first call
	size_t Module::agent_peer(const accounts::Interface::AgentToken &at)
	{
		Agent &a = m_agents[at.id];
		a.account = at.name;
		a.scope = at.scope;
		a.label = at.label;
		a.last_us = interface::os::time_us();
		if(a.peer)
			return a.peer;
		sp_<AgentBox> box = m_agent_box;
		sp_<size_t> self = std::make_shared<size_t>(0);
		network::access(m_server, [&](network::Interface *i){
			a.peer = i->add_local_peer([box, self](const ss_ &name,
					const ss_ &data){
				std::lock_guard<std::mutex> lock(box->m);
				if(!*self)
					return;
				const bool now = box->want == *self;
				if(now && name != "kit:tried" && name != "kit:fired"){
					box->got.push_back(std::make_pair(name, data));
				} else if(name == "kit:tried" || name == "kit:fired" ||
						name == "kit:warning"){
					auto &q = box->later[*self];
					q.push_back(std::make_pair(name.substr(4),
							data.substr(0, AGENT_EVENT_BYTES)));
					while(q.size() > AGENT_EVENTS)
						q.pop_front();
				}
			});
		});
		if(!a.peer){
			m_agents.erase(at.id);
			return 0;
		}
		{
			std::lock_guard<std::mutex> lock(box->m);
			*self = a.peer;
		}
		m_agent_peers[a.peer] = at.id;
		Peer &p = m_peers[a.peer];
		p.name = at.name+"'s agent";
		p.account = at.name;
		p.scene = !m_host.world_scene.empty() || m_host.scenes.empty() ?
				m_host.world_scene : m_host.scenes.begin()->first;
		log_i(MODULE, "%s (\"%s\", %s token) is here, peer %zu", cs(p.name),
				cs(at.label), cs(at.scope), a.peer);
		return a.peer;
	}

	// A token revoked, all of them (agent access off) or an account's
	// (deleted): their agents gone at once
	void Module::on_agent_revoked(const accounts::Login &l)
	{
		drop_agents(l.name.empty() ? "agent access is off" :
				"its token was revoked", [&](const ss_ &id, const Agent &){
			return l.name.empty() || id == l.name;
		});
	}

	void Module::drop_agents(const char *why,
			const std::function<bool(const ss_&, const Agent&)> &which)
	{
		sv_<ss_> ids;
		for(auto &a : m_agents)
			if(which(a.first, a.second))
				ids.push_back(a.first);
		for(const ss_ &id : ids)
			drop_agent(id, why);
	}

	void Module::drop_agent(const ss_ &id, const char *why)
	{
		auto it = m_agents.find(id);
		if(it == m_agents.end())
			return;
		const size_t peer = it->second.peer;
		// [KIT_AGENT_NEXT_2] 5: its marker cleared, its copy gone
		json::Value shown = json::object();
		shown.set("from", it->second.account+"'s agent");
		show_to(it->second.account, shown);
		m_clipboard.erase(it->second.account+"'s agent");
		// [KIT_AGENT_NEXT_1] 2: its draft ends with it (who is in it back in
		// the default), and it is back there to leave
		{
			SessionScope sc(*this, 0);
			const uint64_t sid = session_of_peer(peer);
			auto si = m_sessions.find(sid);
			if(si != m_sessions.end() && si->second->draft &&
					si->second->by == it->second.account+"'s agent")
				end_session(sid, it->second.account+"'s agent ("+why+")");
			agent_move(peer, 0);
		}
		m_agents.erase(it);
		m_agent_peers.erase(peer);
		if(peer && peer == m_cam.play_agent)
			play_end("its agent left");
		{
			SessionScope sc(*this, 0);
			auto pi = m_peers.find(peer);
			if(pi != m_peers.end()){
				log_i(MODULE, "%s left: %s", cs(pi->second.name), why);
				leave_round(peer, false);
			}
		}
		network::access(m_server, [&](network::Interface *i){
			i->remove_local_peer(peer);
		});
		m_watches.erase(peer);
		std::lock_guard<std::mutex> lock(m_agent_box->m);
		m_agent_box->later.erase(peer);
	}

	// (kit_plan 4z37i) import_scene: export_scene's files and base64 zipped
	// and added as the editor's Import a scene... adds a file
	// (add_scene_data()'s checks); the answer kit:scene's
	ss_ Module::agent_import_scene(size_t peer, const json::Value &a, bool &failed)
	{
		failed = true;
		sv_<std::pair<ss_, ss_>> files;
		size_t total = 0;
		for(const char *k : {"files", "base64"}){
			const json::Value &o = a.get(k);
			if(!o.is_undefined() && !o.is_object())
				return ss_("Refused: ")+k+" is not an object";
			for(json::Iterator it(o); o.is_object() && it; ++it){
				const ss_ name = it.key().substr(0, 201);
				if(name.empty() || name.size() > 200 || !(*it).is_string())
					return ss_("Refused: ")+k+": "+name.substr(0, 80)+": not text, "
							"or a name past 200 bytes";
				ss_ data = (*it).as_string();
				if(k[0] == 'b' && !unbase64((*it).as_string(), data))
					return "Refused: base64: "+name+" is not base64";
				total += data.size();
				if(files.size() >= 4096 || total > MAX_SCENE_UNPACKED)
					return "Refused: past 4096 files or "+
							itos(MAX_SCENE_UNPACKED >> 20)+" MiB";
				files.push_back({name, data});
			}
		}
		if(files.empty())
			return "Refused: no files (export_scene's files and base64)";
		json::Value s = json::object();
		const ss_ why = add_scene_data(peer, interface::aitta::zip_files(files),
				s, jstr(a, "parent").substr(0, 64));
		log_i(MODULE, "A scene by agent peer %zu %s: %s", peer, why.empty() ?
				"added" : "refused", cs(why.empty() ? jstr(s, "what") : why));
		if(!why.empty())
			return "Refused: "+why;
		failed = false;
		return s.stringify();
	}

	// What the agents are told while Kit is not hosted: [KIT_GAME_NOT_HOSTED]
	// no game, why the last did not load
	ss_ Module::not_hosted_text()
	{
		if(m_not_hosted.empty() && !m_host.projects)
			return "Kit is not hosted by this server's app";
		ss_ s = m_not_hosted.empty() ? "" : ": "+m_not_hosted;
		while(!s.empty() && s.back() == '.')
			s.pop_back();
		return "No game is loaded on this server"+s+". An admin joining the "
				"server opens another game or makes one, or an admin's agent "
				"does (an admin token: list_games, open_game, new_game)";
	}

	// An argument the tool does not have, with those it has; "": none. (Left
	// alone it was dropped unsaid: a yaw that never turned anything)
	ss_ Module::unknown_arg(const AgentTool &t, const json::Value &args)
	{
		const json::Value schema = json::load_string(t.schema);
		const json::Value &has = schema.get("properties");
		for(json::Iterator it(args); it; ++it){
			if(!has.get(it.key()).is_undefined())
				continue;
			ss_ l;
			for(json::Iterator p(has); p; ++p)
				l += (l.empty() ? "" : ", ")+ss_(p.key());
			return ss_(t.name)+" has no argument \""+it.key().substr(0, 64)+
					"\" (its: "+(l.empty() ? "none" : l)+")";
		}
		return "";
	}

	ss_ Module::agent_tool(const accounts::Interface::AgentToken &at,
			const AgentTool &t, const json::Value &args, bool &failed)
	{
		SessionScope top(*this, 0);
		failed = true;
		const bool games = t.op == ss_("=projects") || strstr(t.op, "_project");
		if(!m_hosted && !(games && m_host.projects))
			return not_hosted_text();
		// Before agent_peer(): a refused token makes no peer
		if(!can_edit_account(at.name))
			return "No edit rights here: "+at.name+" is not a builder";
		// [KIT_AGENT_OPEN_GAME] With no game open: no agent's peer
		if(!m_hosted){
			bool admin = false;
			accounts::access(m_server, [&](accounts::Interface *i){
				admin = at.scope == "admin" && i->is_admin(at.name);
			});
			const json::Value a = args.is_object() ? args : json::object();
			const ss_ unknown = unknown_arg(t, a);
			return unknown.empty() ? agent_projects(at.name, admin, t.op, a,
					failed) : "Refused: "+unknown+"; nothing changed";
		}
		const size_t peer = agent_peer(at);
		if(!peer)
			return "This server runs no agents";
		const ss_ op = t.op;
		const json::Value a = args.is_object() ? args : json::object();
		const ss_ unknown = unknown_arg(t, a);
		if(!unknown.empty())
			return "Refused: "+unknown+"; nothing changed";
		// [KIT_AGENT_NEXT_1] 2: a draft made or left at the top; the rest in
		// its session (its draft's)
		if(op == "draft" || op == "leave_draft")
			return agent_draft(op == "draft", peer, failed);
		SessionScope sc(*this, session_of_peer(peer));
		Peer &p = m_peers[peer];
		if(!p.editing){
			tools(p, peer, true);
			send_builders();
		}
		failed = false;
		// [KIT_AGENT_NEXT_1] its last place
		const json::Value &lp = a.get("pos").is_array() ? a.get("pos") :
				a.get("at");
		if(op != "view" && op[0] != '=' && lp.is_array() && lp.size() == 3 &&
				lp.at(0).is_number() && lp.at(1).is_number() &&
				lp.at(2).is_number()){
			Agent &ag = m_agents[at.id];
			for(unsigned k = 0; k < 3; k++)
				ag.at[k] = std::max(-MAX_COORD, std::min(MAX_COORD,
						lp.at(k).as_number()));
			ag.has_at = true;
			ag.at_scene = p.scene;
		}
		if(op[0] == '=')
			return agent_read(p, peer, op, a, failed);
		if(op == "import_scene")
			return agent_import_scene(peer, a, failed);
		if(op == "duplicate_scene"){
			json::Value s = json::object();
			const ss_ why = duplicate_scene(peer, jstr(a, "name").substr(0, 64),
					s);
			failed = !why.empty();
			return failed ? "Refused: "+why : s.stringify();
		}
		if(op == "view")
			return agent_view(p, peer, a, failed);
		if(op.compare(0, 5, "play_") == 0)
			return agent_play(op, p, peer, a, failed);
		if(op == "set_voxel")
			return agent_voxels(p, peer, a, failed);
		// [KIT_AGENT_NEXT_1] 2, 3b
		if(op == "publish")
			return agent_publish(peer, a, failed);
		if(op == "checkpoint" || op == "restore")
			return agent_checkpoint(op == "restore", p, a, failed);
		if(op == "playtest")
			return playtest_start(p, a, failed);
		if((op == "play" || op == "stop") && in_draft() &&
				!active_session()->bench){
			if(m_test.on && m_test.session == m_active){
				failed = true;
				return "Refused: a playtest runs in your draft (playtest_report)";
			}
			draft_again();
			return "Your draft's round runs from its start again (a draft always "
					"runs): what play made is gone, each component is at its "
					"start, and your edits are kept";
		}
		// [KIT_CUSTOM_TYPES] outside kit:edit (its 4096 bytes)
		if(op == "type_put" || op == "type_delete" || op == "type_edit"){
			const ss_ name = local_name(jstr(a, "name"));
			auto had = m_local_types.find(name);
			ss_ source = jstr(a, "source"), client = jstr(a, "client"), what,
					why;
			// [KIT_AGENT_FEEDBACK_1117] 2: a put's client left out keeps the
			// type's; 1: an edit's find-and-replace over its files
			if(had != m_local_types.end() && (op == "type_edit" ||
					!a.get("client").is_string()))
				client = jstr(had->second, "client");
			if(op == "type_edit"){
				failed = true;
				if(had == m_local_types.end())
					return "Refused: no custom type "+name.substr(0, 80)+
							" (put_type makes one)";
				source = jstr(had->second, "source");
				why = type_edits(a.get("edits"), source, client);
				if(!why.empty())
					return "Refused: "+why+"; nothing changed";
			}
			m_edit_what.clear();
			// [KIT_DRAFT_TYPES] check: the editor's Check
			failed = !put_local(p, name, op == "type_delete", source, client,
					what, why, op != "type_delete" && a.get("check").is_true());
			return failed ? "Refused: "+why : what;
		}
		// [KIT_AGENT_VISUALS] a texture as a client's "kit:texture" uploads
		// it (store_texture()'s checks), and a voxel type wearing it if asked
		if(op == "texture_put"){
			failed = true;
			ss_ name, made;
			const json::Value &rj = a.get("recipe");
			if(!rj.is_undefined()){
				// [KIT_TEXTURE_DESIGNER] a recipe texture, as the designer's
				// Save makes one (its "weave" op)
				ss_ recipe, why;
				if(rj.is_string())
					recipe = rj.as_string();
				else if(!weave_pack(rj, recipe, why))
					return "Refused: recipe: "+why;
				if(!weave_ok(recipe))
					return "Refused: recipe: weave1's compact form or a table";
				json::Value e = json::object();
				e.set("op", "weave");
				e.set("name", jstr(a, "name"));
				e.set("recipe", recipe);
				m_edit_what.clear();
				ss_ refused, warnings;
				if(!agent_edit(peer, e, refused, warnings))
					return "Refused: "+refused+warnings;
				name = weave_texture(recipe);
				made = m_edit_what+": "+name;
			} else {
				ss_ b64 = jstr(a, "png"), png, why;
				// (a data URL's head too)
				if(b64.compare(0, 5, "data:") == 0 && b64.find(',') != ss_::npos)
					b64 = b64.substr(b64.find(',') + 1);
				if(b64.size() > (MAX_TEXTURE_BYTES + 2) / 3 * 4 + 4096 ||
						!unbase64(b64, png))
					return "Refused: png: a PNG's bytes in base64, "+
							itos(MAX_TEXTURE_BYTES >> 10)+" KiB at most; or "
							"a recipe";
				name = store_texture(png, why);
				if(name.empty())
					return "Refused: "+why;
				log_i(MODULE, "%s uploaded texture %s", cs(p.name), cs(name));
				send_state_all();
				made = "Texture "+name;
			}
			failed = false;
			const json::Value &v = a.get("voxel");
			if(!v.is_object())
				return rj.is_undefined() ? name : made+" (a voxel type's "
						"texture, top or bottom)";
			json::Value e = v.deepcopy();
			const ss_ face = jstr(v, "face", "all");
			e.del_key("face");
			e.set("op", "voxel");
			e.set(face == "top" || face == "bottom" ? face : ss_("texture"),
					name);
			ss_ refused, warnings;
			if(!agent_edit(peer, e, refused, warnings)){
				failed = true;
				return made+"; the voxel type refused: "+refused+warnings;
			}
			return made+"; voxel type "+builder_author(author_of(p))+"/"+
					jstr(v, "name")+" wears it"+(face == "top" ||
					face == "bottom" ? " on its "+face : ss_())+warnings;
		}
		// [KIT_AGENT_NEXT_2]
		if(op == "batch" || op == "scatter"){
			// ([KIT_BUILD_SLICED] its builds one call each: one answer)
			m_build_sync++;
			const ss_ r = agent_batch(op == "scatter", p, peer, a, failed);
			m_build_sync--;
			return r;
		}
		if(op == "show")
			return agent_show(p, peer, a, failed);
		if(op == "sound")
			return agent_put_sound(p, peer, a, failed);
		return agent_op(p, peer, t, a, failed);
	}

	// The edit as an editor's client sends it
	ss_ Module::agent_op(Peer &p, size_t peer, const AgentTool &t,
			const json::Value &a, bool &failed)
	{
		const ss_ op = t.op;
		json::Value e = t.defaults[0] ? json::load_string(t.defaults) :
				json::object();
		const json::Value schema = json::load_string(t.schema);
		for(json::Iterator it(schema.get("properties")); it; ++it)
			if(!a.get(it.key()).is_undefined())
				e.set(it.key(), a.get(it.key()));
		e.set("op", op);
		m_edit_what.clear();
		const bool ran = m_session.running;
		ss_ refused, warnings;
		if(!agent_edit(peer, e, refused, warnings)){
			failed = true;
			return "Refused: "+refused+warnings;
		}
		// [KIT_BUILD_SLICED] a build it started under way: the answer as it
		// ends (build_land()), the edit's as one call's
		for(SlicedBuild &b : m_sliced)
			if(!b.live && b.peer == peer && b.bound && !b.mcp && !m_build_sync){
				b.mcp = true;
				m_mcp_defer = peer;
				m_mcp_late = "Still going after 8 s: "+itos(b.id)+"'s build under "
						"way; get_state's generators say when it ends (building, "
						"last)";
			}
		return (!m_edit_what.empty() ? m_edit_what : m_session.running != ran ?
				ss_(m_session.running ? "Running" : "Ended: the world at its "
				"start") : op == "scene" ? "In the scene "+p.scene :
				op == "try" || op == "watch" ? ss_("Done: get_events reads "
				"what comes") : ss_("Done"))+warnings;
	}

	// An edit through on_edit() as the agent's peer, what Kit sends it then
	// (its refusal, warnings) read back
	bool Module::agent_edit(size_t peer, const json::Value &e, ss_ &refused,
			ss_ &warnings)
	{
		{
			std::lock_guard<std::mutex> lock(m_agent_box->m);
			m_agent_box->want = peer;
			m_agent_box->got.clear();
		}
		on_edit(network::Packet(peer, "kit:edit", e.stringify()));
		sv_<std::pair<ss_, ss_>> got;
		{
			std::lock_guard<std::mutex> lock(m_agent_box->m);
			m_agent_box->want = 0;
			got.swap(m_agent_box->got);
		}
		for(auto &g : got){
			if(g.first == "kit:edit_refused")
				refused += (refused.empty() ? "" : "\n")+g.second;
			else if(g.first == "kit:warning")
				warnings += "\n"+g.second;
			// [KIT_AGENT_NEXT_2] a terrain edit's text (it has no m_edit_what)
			else if(g.first == "kit:terrain")
				m_edit_what = jstr(json::load_string(g.second.c_str()), "what");
		}
		return refused.empty();
	}

	// set_voxels: Kit's set_voxel each cell of the box, its undos one
	// ([KIT_AGENT_NEXT_2] all: a cell refused fails it, for a batch)
	ss_ Module::agent_voxels(Peer &p, size_t peer, const json::Value &a, bool &failed,
			bool all)
	{
		static const int64_t MAX_CELLS = 512;
		failed = true;
		int at[3], n[3] = {1, 1, 1};
		const json::Value &aj = a.get("at"), &nj = a.get("size");
		for(unsigned k = 0; k < 3; k++){
			if(!aj.is_array() || aj.size() != 3 || !aj.at(k).is_number() ||
					std::fabs(aj.at(k).as_number()) > MAX_COORD)
				return "at: three whole numbers within "+itos((int)MAX_COORD);
			at[k] = (int)std::floor(aj.at(k).as_number());
			if(nj.is_undefined())
				continue;
			if(!nj.is_array() || nj.size() != 3 || !nj.at(k).is_number() ||
					nj.at(k).as_number() < 1 || nj.at(k).as_number() > MAX_CELLS)
				return "size: three whole numbers 1 or more";
			n[k] = (int)nj.at(k).as_number();
		}
		if((int64_t)n[0] * n[1] * n[2] > MAX_CELLS)
			return "size: "+itos(MAX_CELLS)+" cells at most";
		json::Value e = json::object();
		e.set("op", "set_voxel");
		e.set("voxel", jstr(a, "voxel").substr(0, 130));
		for(const char *k : {"param", "tint"})
			if(!a.get(k).is_undefined())
				e.set(k, a.get(k));
		std::deque<Change> &u = m_undo[p.name];
		const Change *mine = nullptr;
		ss_ refused, warnings;
		int64_t done = 0;
		for(int y = 0; y < n[1] && refused.empty(); y++)
		for(int z = 0; z < n[2] && refused.empty(); z++)
		for(int x = 0; x < n[0] && refused.empty(); x++){
			json::Value pos = json::array();
			for(int c : {at[0] + x, at[1] + y, at[2] + z})
				pos.append((int64_t)c);
			e.set("pos", pos);
			const Change *was = u.empty() ? nullptr : &u.back();
			if(!agent_edit(peer, e, refused, warnings))
				break;
			done++;
			// (none if routed to an owner)
			Change *now = u.empty() || &u.back() == was ? nullptr : &u.back();
			if(!now)
				continue;
			if(!mine){
				mine = now;
				continue;
			}
			// The older one of a cell kept (its images may meet this box)
			Change &m = u[u.size() - 2];
			for(auto &c : now->cells)
				m.cells.insert(c);
			u.pop_back();
		}
		failed = done == 0 || (all && !refused.empty());
		json::Value from = json::array(), size = json::array();
		for(int k = 0; k < 3; k++){
			from.append((int64_t)at[k]);
			size.append((int64_t)n[k]);
		}
		const ss_ voxel = jstr(e, "voxel");
		const ss_ what = (voxel == "air" ? ss_("dug ") : "placed "+voxel+
				" in ")+itos(done)+" of "+itos((int64_t)n[0] * n[1] * n[2])+
				" cells of the box "+size.stringify()+" at "+from.stringify()+
				(done ? ", one undo" : ss_());
		if(done)
			log_i(MODULE, "%s: %s", cs(p.name), cs(what));
		return what+(refused.empty() ? ss_() : "; refused: "+refused)+warnings;
	}

	ss_ Module::agent_batch(bool scatter, Peer &p, size_t peer, const json::Value &a,
			bool &failed)
	{
		static const std::set<ss_> OK = {"place", "place_prefab",
			"set_param", "link", "unlink", "delete", "move", "rename",
			"set_comments", "add_component", "remove_component", "set_parent",
			"duplicate", "set_voxels", "edit_voxels", "edit_terrain"};
		failed = true;
		sv_<std::pair<const AgentTool*, json::Value>> ops;
		ss_ why, title;
		if(scatter && !scatter_ops(p, a, ops, title, why))
			return "Refused: "+why;
		const json::Value &oj = a.get("ops");
		if(!scatter && (!oj.is_array() || oj.size() == 0 ||
				oj.size() > MAX_BATCH))
			return "Refused: ops: a list of 1 to "+itos(MAX_BATCH)+
					" {tool, args}";
		for(unsigned i = 0; !scatter && i < oj.size(); i++){
			const json::Value &o = oj.at(i);
			const ss_ name = jstr(o, "tool"), k = "op "+itos(i)+": ";
			const AgentTool *t = nullptr;
			for(const AgentTool &x : agent_tools())
				if(name == x.name)
					t = &x;
			if(!t)
				return "Refused: "+k+"no tool \""+name.substr(0, 64)+"\"; nothing "
						"changed";
			if(!OK.count(name))
				return "Refused: "+k+"a batch has no "+name+" (its tools: place, "
						"place_prefab, set_param, link, unlink, delete, move, "
						"rename, set_comments, add_component, remove_component, "
						"set_parent, duplicate, set_voxels, edit_voxels, "
						"edit_terrain; another tool: the one op of a batch); "
						"nothing changed";
			const json::Value args = o.get("args").is_object() ?
					o.get("args") : json::object();
			if(!o.get("args").is_undefined() && !o.get("args").is_object())
				return "Refused: "+k+"args: an object; nothing changed";
			const json::Value schema = json::load_string(t->schema);
			const json::Value &req = schema.get("required");
			for(unsigned r = 0; r < req.size(); r++)
				if(args.get(req.at(r).as_string()).is_undefined())
					return "Refused: "+k+name+" needs "+req.at(r).as_string()+
							"; nothing changed";
			why = unknown_arg(*t, args);
			if(why.empty())
				with_ids(args, i, nullptr, why);
			if(!why.empty())
				return "Refused: "+k+why+"; nothing changed";
			ops.push_back(std::make_pair(t, args));
		}
		if(!scatter)
			title = "batch of "+itos(ops.size())+" edits";
		// The cells and samples it writes at most, each op's box
		auto vol = [](const json::Value &s){
			int64_t c = 1;
			for(unsigned k = 0; k < 3; k++)
				c *= s.is_array() && s.size() == 3 && s.at(k).is_number() ?
						(int64_t)std::max(1.0, std::min(1e4,
						std::fabs(s.at(k).as_number()))) : 1;
			return c;
		};
		auto ci = m_clipboard.find(p.name);
		int64_t cells = 0, samples = 0, clip = ci == m_clipboard.end() ? 0 :
				vol(ci->second.get("voxels").get("size"));
		for(auto &o : ops){
			const ss_ n = o.first->name, act = jstr(o.second, "action");
			const json::Value &ar = o.second.get("area");
			if(n == "set_voxels" || (n == "edit_voxels" && act != "copy" &&
					act != "paste"))
				cells += vol(o.second.get("size")) * (act == "move" ? 2 : 1);
			if(n == "edit_voxels" && act == "copy")
				clip = vol(o.second.get("size"));
			if(n == "edit_voxels" && act == "paste")
				cells += clip;
			if(n == "place_prefab" && prefab(jstr(o.second, "prefab")))
				cells += vol(prefab(jstr(o.second, "prefab"))->get("voxels").
						get("size"));
			if(n == "edit_terrain" && ar.is_array() && ar.size() == 4)
				samples += (int64_t)(std::min(1e4, std::fabs(ar.at(2u).as_number() -
						ar.at(0u).as_number())) + 1) * (int64_t)(std::min(1e4,
						std::fabs(ar.at(3u).as_number() - ar.at(1u).as_number())) + 1);
		}
		if(cells > MAX_REGION_CELLS || samples > (int64_t)MAX_AREA * MAX_AREA)
			return "Refused: the "+ss_(scatter ? "copies" : "ops")+" write up to "+
					itos(cells)+" cells and "+itos(samples)+" ground samples; one "
					"call writes "+itos(MAX_REGION_CELLS)+" and "+itos((int64_t)MAX_AREA *
					MAX_AREA)+" at most; nothing changed";
		// Run on an undo stack of their own
		std::deque<Change> &u = m_undo[p.name], kept;
		kept.swap(u);
		Change all;
		std::set<uint64_t> had;
		auto take = [&]{
			for(const Change &c : u){
				for(auto &b : c.before)
					if(had.insert(b.first).second)
						all.before.push_back(b);
				all.cells.insert(c.cells.begin(), c.cells.end());
				all.samples.insert(c.samples.begin(), c.samples.end());
				all.hm_marks.insert(c.hm_marks.begin(), c.hm_marks.end());
				all.decor.insert(all.decor.end(), c.decor.begin(), c.decor.end());
				all.decor_gone.insert(all.decor_gone.end(), c.decor_gone.begin(),
						c.decor_gone.end());
				if(!all.scene)
					all.scene = c.scene;
			}
			u.clear();
		};
		sv_<uint64_t> made;
		ss_ out, refused;
		m_batch = true;
		for(size_t i = 0; i < ops.size() && refused.empty(); i++){
			why.clear();
			const json::Value args = with_ids(ops[i].second, i, &made, why);
			const uint64_t next0 = m_next_id;
			bool f = false;
			ss_ text = !why.empty() ? why : ss_(ops[i].first->op) == "set_voxel" ?
					agent_voxels(p, peer, args, f, true) :
					agent_op(p, peer, *ops[i].first, args, f);
			take();
			made.push_back(m_next_id > next0 ? next0 : 0);
			if(text.compare(0, 9, "Refused: ") == 0)
				text = text.substr(9);
			if(f || !why.empty())
				refused = "op "+itos(i)+" ("+ops[i].first->name+") refused: "+text;
			else
				out += "\n"+itos(i)+" "+ops[i].first->name+": "+text;
		}
		m_batch = false;
		const bool voxels = !all.cells.empty() || !all.samples.empty() ||
				!all.decor.empty() || !all.decor_gone.empty();
		if(!refused.empty()){
			// Those before it taken back, as an undo does
			if(voxels)
				undo_terrain(all, p);
			if(!all.before.empty())
				commit(all.before, nullptr);
			u.swap(kept);
			log_i(MODULE, "%s's %s: %s; taken back", cs(p.name), cs(title),
					cs(refused));
			return "Refused: "+refused+"; those before it taken back, nothing "
					"changed";
		}
		u.swap(kept);
		if(!all.before.empty() || voxels){
			all.stroke = all.before.empty() ? -2 : voxels ? -3 : -1;
			u.push_back(all);
			while(u.size() > UNDO_MAX)
				u.pop_front();
		}
		failed = false;
		history(p.name, title);
		log_i(MODULE, "%s: %s, %zu entities and %zu cells, one undo", cs(p.name),
				cs(title), all.before.size(), all.cells.size());
		return title+", one undo:"+out;
	}

	// A batch op's args with each {"id_of": k} as the id op k made (made
	// null: only checked); why set if one is wrong
	json::Value Module::with_ids(const json::Value &v, size_t i,
			const sv_<uint64_t> *made, ss_ &why)
	{
		if(v.is_object() && !v.get("id_of").is_undefined()){
			const json::Value &k = v.get("id_of");
			if(v.size() != 1 || !k.is_number() || k.as_number() < 0 ||
					k.as_number() >= i || k.as_number() != std::floor(k.as_number())){
				why = "{\"id_of\": k}: k an op before this one";
				return v;
			}
			const size_t n = (size_t)k.as_number();
			if(made && !(*made)[n])
				why = "op "+itos(n)+" made no entity";
			return made ? json::Value((int64_t)(*made)[n]) : v;
		}
		if(v.is_array()){
			json::Value out = json::array();
			for(unsigned n = 0; n < v.size(); n++)
				out.append(with_ids(v.at(n), i, made, why));
			return out;
		}
		if(v.is_object()){
			json::Value out = json::object();
			for(json::Iterator it(v); it; ++it)
				out.set(it.key(), with_ids(*it, i, made, why));
			return out;
		}
		return v;
	}

	// scatter_prefab's places as place_prefab ops: count at random in area
	// (spacing apart; seeded) or along path every spacing, each on the
	// ground unless ground: false
	// simplified: a voxel World's ground is its generator's (get_ground's),
	// hand edits not seen
	bool Module::scatter_ops(const Peer &p, const json::Value &a,
			sv_<std::pair<const AgentTool*, json::Value>> &ops, ss_ &title,
			ss_ &why)
	{
		const AgentTool *t = nullptr;
		for(const AgentTool &x : agent_tools())
			if(ss_(x.name) == "place_prefab")
				t = &x;
		const ss_ name = jstr(a, "prefab");
		if(!prefab(name)){
			why = "no prefab \""+name.substr(0, 130)+"\" (list_prefabs)";
			return false;
		}
		const json::Value &area = a.get("area"), &path = a.get("path"),
				&tj = a.get("turn");
		if(area.is_undefined() == path.is_undefined()){
			why = "area or path, one of them";
			return false;
		}
		auto num = [&](const char *k, double lo, double hi, double def,
				double &out){
			const json::Value &v = a.get(k);
			out = v.is_undefined() ? def : v.is_number() ? v.as_number() : NAN;
			if(!(out >= lo && out <= hi))
				why = ss_(k)+": "+dtos(lo)+" to "+dtos(hi);
			return why.empty();
		};
		double count, spacing, seed;
		if(!num("count", 1, MAX_BATCH, area.is_undefined() ? MAX_BATCH : 8,
				count) || !num("spacing", 0.5, 1024, 4, spacing) ||
				!num("seed", 0, 4294967295.0, 0, seed))
			return false;
		const bool any_turn = tj.is_string() && tj.as_string() == "random";
		if(!tj.is_undefined() && !any_turn && !(tj.is_number() &&
				std::fabs(tj.as_number()) <= 3600 &&
				std::fmod(tj.as_number(), 90.0) == 0)){
			why = "turn: a multiple of 90 degrees, or \"random\"";
			return false;
		}
		std::mt19937 rng((uint32_t)seed);
		sv_<std::array<double, 3>> at;
		auto coords = [&](const json::Value &v, unsigned n){
			bool ok = v.is_array() && v.size() == n;
			for(unsigned k = 0; ok && k < n; k++)
				ok = v.at(k).is_number() && std::fabs(v.at(k).as_number()) <=
						MAX_COORD;
			return ok;
		};
		if(!area.is_undefined()){
			if(!coords(area, 4)){
				why = "area: [x0, z0, x1, z1] within "+itos((int)MAX_COORD);
				return false;
			}
			const int x0 = (int)std::ceil(std::min(area.at(0u).as_number(),
					area.at(2u).as_number())), x1 = (int)std::floor(std::max(
					area.at(0u).as_number(), area.at(2u).as_number())),
					z0 = (int)std::ceil(std::min(area.at(1u).as_number(),
					area.at(3u).as_number())), z1 = (int)std::floor(std::max(
					area.at(1u).as_number(), area.at(3u).as_number()));
			for(int tries = 0; x0 <= x1 && z0 <= z1 && at.size() < count &&
					tries < 64 * count; tries++){
				const double x = x0 + (int)(rng() % (uint32_t)(x1 - x0 + 1)),
						z = z0 + (int)(rng() % (uint32_t)(z1 - z0 + 1));
				bool near = false;
				for(auto &q : at)
					near = near || (q[0] - x) * (q[0] - x) + (q[2] - z) *
							(q[2] - z) < spacing * spacing;
				if(!near)
					at.push_back({{x, 0, z}});
			}
		} else {
			bool ok = path.is_array() && path.size() >= 2 && path.size() <= 64;
			for(unsigned i = 0; ok && i < path.size(); i++)
				ok = coords(path.at(i), 3);
			if(!ok){
				why = "path: 2 to 64 points [x, y, z] within "+itos((int)MAX_COORD);
				return false;
			}
			// Every spacing along it from its first point
			double d = 0;
			for(unsigned i = 0; i + 1 < path.size() && at.size() < count; i++){
				double s[3], e[3];
				for(unsigned k = 0; k < 3; k++){
					s[k] = path.at(i).at(k).as_number();
					e[k] = path.at(i + 1).at(k).as_number();
				}
				const double len = std::sqrt((e[0] - s[0]) * (e[0] - s[0]) +
						(e[1] - s[1]) * (e[1] - s[1]) + (e[2] - s[2]) * (e[2] - s[2]));
				for(; d <= len + 1e-9 && at.size() < count; d += spacing){
					const double f = len > 0 ? d / len : 0;
					at.push_back({{s[0] + (e[0] - s[0]) * f, s[1] + (e[1] - s[1]) * f,
							s[2] + (e[2] - s[2]) * f}});
				}
				d -= len;
			}
		}
		// On the ground: a heightmap's surface, else the top cell's face
		size_t past = 0;
		if(!a.get("ground").is_false()){
			World *pw = world_named(p.scene);
			if(!pw || !pw->world_scene || pw->wp.none() || (!pw->wp.heightmap() &&
					pw->wp.generator == "empty")){
				why = "the scene has no ground (ground: false places at the "
						"path's own heights)";
				return false;
			}
			const world::Params &wp = pw->wp;
			sv_<std::array<double, 3>> on;
			if(wp.heightmap()){
				heightmap::access(m_server, pw->world_scene,
						[&](heightmap::Instance *map){
					for(auto &q : at){
						const int sx = (int)std::floor(q[0] + 0.5) - hm_ox(map),
								sz = (int)std::floor(q[2] + 0.5) - hm_oz(map);
						if(sx < 0 || sz < 0 || sx >= map->samples_x() ||
								sz >= map->samples_z())
							continue;
						on.push_back({{q[0], map->get_height(sx, sz), q[2]}});
					}
				});
			} else {
				world::Heights h;
				h.p = wp;
				valleys_query(h);
				if(h.p.generator == "valleys" && !h.valleys){
					why = "the valleys generator needs builtin/luanti_mapgen";
					return false;
				}
				sv_<int> top;
				for(auto &q : at){
					const int wx = (int)std::floor(q[0] + 0.5),
							wz = (int)std::floor(q[2] + 0.5);
					if(wp.finite() && !wp.in_map(wx, wz))
						continue;
					h.tops(wx, wz, 1, 1, top);
					on.push_back({{q[0], top[0] + 0.5, q[2]}});
				}
			}
			past = at.size() - on.size();
			at.swap(on);
		}
		if(at.empty()){
			why = "no place for a copy (the area past the map, or spacing "
					"wider than it)";
			return false;
		}
		for(auto &q : at){
			json::Value o = json::object(), pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append(std::round(q[k] * 100) / 100);
			o.set("prefab", name);
			o.set("pos", pos);
			if(any_turn)
				o.set("turn", (int64_t)(rng() % 4 * 90));
			else if(tj.is_number())
				o.set("turn", tj);
			for(const char *k : {"free", "detached"})
				if(a.get(k).is_boolean())
					o.set(k, a.get(k));
			ops.push_back(std::make_pair(t, o));
		}
		title = "scatter_prefab "+name+": "+itos(ops.size())+" copies"+
				(ops.size() < count && !area.is_undefined() ? " of "+
				itos((int64_t)count)+" (no room for more "+dtos(spacing)+
				" apart)" : ss_())+(past ? ", "+itos(past)+" places past the "
				"map skipped" : ss_());
		return true;
	}

	// ---- [KIT_AGENT_NEXT_2] 5: show, the agent's marker in its builder's
	// clients: "kit:agent_show" {from, color, at, box, ids: [{id, at}],
	// label} (none of them: cleared); and its cursor and selection in every
	// builder's editor (focus)
	// simplified: a client joining later has none of it until the next show
	ss_ Module::agent_show(Peer &p, size_t peer, const json::Value &a, bool &failed)
	{
		failed = true;
		const json::Value &at = a.get("at"), &box = a.get("box"),
				&ids = a.get("ids"), &label = a.get("label");
		if(!at.is_undefined() && !pos_ok(at))
			return "Refused: at: three numbers within "+itos((int)MAX_COORD);
		bool ok = box.is_undefined() || (box.is_array() && box.size() == 6);
		for(unsigned k = 0; ok && !box.is_undefined() && k < 6; k++)
			ok = box.at(k).is_number() && std::fabs(box.at(k).as_number()) <=
					MAX_COORD;
		if(!ok)
			return "Refused: box: [x0, y0, z0, x1, y1, z1] within "+
					itos((int)MAX_COORD);
		if(!ids.is_undefined() && !(ids.is_array() && ids.size() <= 32))
			return "Refused: ids: 32 entities' ids at most";
		if(!label.is_undefined() && !(label.is_string() &&
				label.as_string().size() <= 80))
			return "Refused: label: 80 bytes at most";
		json::Value m = json::object(), il = json::array();
		m.set("from", p.name);
		m.set("color", COLORS[std::max(0, p.color) % NUM_COLORS]);
		for(unsigned k = 0; k < ids.size(); k++){
			const json::Value &v = ids.at(k);
			auto e = v.is_number() && v.as_number() >= 0 ?
					m_entities.find((uint64_t)v.as_number()) : m_entities.end();
			if(e == m_entities.end())
				return "Refused: ids: no entity "+v.stringify().substr(0, 40);
			double w[3];
			world_of(e->second, w);
			json::Value o = json::object();
			o.set("id", (int64_t)e->first);
			o.set("at", vec1(w));
			il.append(o);
		}
		if(!at.is_undefined())
			m.set("at", at);
		if(!box.is_undefined())
			m.set("box", box);
		if(il.size())
			m.set("ids", il);
		if(!label.is_undefined())
			m.set("label", label);
		const bool clear = m.size() == 2;
		json::Value f = json::object();
		f.set("op", "focus");
		f.set("sel", il.size() ? il.at(0u).get("id") : json::Value((int64_t)0));
		f.set("cursor", at.is_undefined() ? json::null() : at);
		ss_ refused, warnings;
		agent_edit(peer, f, refused, warnings);
		const size_t n = show_to(p.account, m);
		failed = false;
		log_i(MODULE, "%s %s: %zu clients of %s's", cs(p.name), clear ?
				"cleared its marker" : "shows a marker", n, cs(p.account));
		return ss_(clear ? "Cleared" : "Shown")+" in "+itos(n)+" client(s) of "+
				p.account+"'s"+(n ? ss_() : " (none connected: the builders' "
				"editors still show your selection)");
	}

	// "kit:agent_show" m to an account's clients (not its agents', not the
	// server's camera); how many
	size_t Module::show_to(const ss_ &account, const json::Value &m)
	{
		sv_<size_t> theirs;
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				theirs = i->find_peers(account);
			});
		size_t n = 0;
		const ss_ data = m.stringify();
		network::access(m_server, [&](network::Interface *i){
			for(size_t c : theirs)
				if(c != m_cam.peer && !agent_of(c)){
					i->send(c, "kit:agent_show", data);
					n++;
				}
		});
		return n;
	}

	// ---- [KIT_AGENT_NEXT_2] 6: put_sound, a sound made as the editor's
	// sound designer makes one (its "sound" op), from blip1's compact form or
	// its table (packed here as extensions/blip/blip_gen.lua packs it)
	ss_ Module::agent_put_sound(Peer &p, size_t peer, const json::Value &a,
			bool &failed)
	{
		failed = true;
		const ss_ name = jstr(a, "name");
		json::Value e = json::object(), t;
		e.set("name", name);
		ss_ params, why;
		if(a.get("delete").is_true()){
			e.set("op", "sound_delete");
		} else {
			const json::Value &s = a.get("sound");
			if(s.is_string())
				params = s.as_string();
			else if(!s.is_object() || !blip_pack(s, params, why))
				return "Refused: sound: "+(why.empty() ? ss_("blip1's compact "
						"form or a table") : why);
			if(params.size() > MAX_SOUND || !blip_unpack(params, t, why))
				return "Refused: sound: "+(why.empty() ? "at most "+
						itos(MAX_SOUND)+" characters" : why);
			e.set("op", "sound");
			e.set("params", params);
		}
		m_edit_what.clear();
		ss_ refused, warnings;
		if(!agent_edit(peer, e, refused, warnings))
			return "Refused: "+refused+warnings;
		failed = false;
		return m_edit_what+(params.empty() ? ss_() : ": "+params)+warnings;
	}

	const sv_<Module::BlipParam> &Module::blip_params()
	{
		static const sv_<BlipParam> t = {
			{"env_attack", 0, 1, 0}, {"env_sustain", 0, 1, 0.3},
			{"env_punch", 0, 1, 0}, {"env_decay", 0, 1, 0.4},
			{"base_freq", 0, 1, 0.3}, {"freq_limit", 0, 1, 0},
			{"freq_ramp", -1, 1, 0}, {"freq_dramp", -1, 1, 0},
			{"vib_strength", 0, 1, 0}, {"vib_speed", 0, 1, 0},
			{"arp_mod", -1, 1, 0}, {"arp_speed", 0, 1, 0}, {"duty", 0, 1, 0},
			{"duty_ramp", -1, 1, 0}, {"repeat_speed", 0, 1, 0},
			{"pha_offset", -1, 1, 0}, {"pha_ramp", -1, 1, 0},
			{"lpf_freq", 0, 1, 1}, {"lpf_ramp", -1, 1, 0},
			{"lpf_resonance", 0, 1, 0}, {"hpf_freq", 0, 1, 0},
			{"hpf_ramp", -1, 1, 0}, {"volume", 0, 1, 0.5},
			{"trem_depth", 0, 1, 0}, {"trem_speed", 0, 1, 0},
			{"crackle", 0, 1, 0}, {"pluck", 0, 1, 0}};
		return t;
	}

	// A sound's table (blip_gen.lua's G.params() of one: wave, seed, the
	// parameters by name, clamped, the others the defaults; layers: up to
	// 15 more, each with at) packed as G.pack() packs it
	bool Module::blip_pack(const json::Value &t, ss_ &out, ss_ &why,
			bool layer)
	{
		auto put = [&](int64_t v, int chars){
			for(int i = chars - 1; i >= 0; i--)
				out += blip_b64()[(v >> (6 * i)) & 63];
		};
		int wave = 0;
		double at = 0;
		int64_t seed = 0;
		sv_<double> v;
		for(const BlipParam &d : blip_params())
			v.push_back(d.def);
		for(json::Iterator it(t); it; ++it){
			const ss_ k = it.key();
			const json::Value &x = *it;
			size_t i = 0;
			while(i < v.size() && k != blip_params()[i].name)
				i++;
			if(k == "v" && !(x.is_number() && x.as_number() == 1)){
				why = "v: 1 (blip1)";
			} else if(k == "wave"){
				while(wave < 5 && !(x.is_string() && x.as_string() ==
						blip_waves()[wave]))
					wave++;
				if(wave == 5)
					why = "wave: square, saw, sine, noise or triangle";
			} else if(k == "seed"){
				if(!(x.is_number() && x.as_number() == std::floor(x.as_number()) &&
						x.as_number() >= 0 && x.as_number() <= 16777215))
					why = "seed: a whole number 0...16777215";
				else
					seed = (int64_t)x.as_number();
			} else if(k == "at" && layer){
				if(!x.is_number())
					why = "a layer's at: a number (seconds)";
				else
					at = std::max(0.0, std::min(4.095, x.as_number()));
			} else if(k == "layers" && !layer){
				if(!x.is_array() || x.size() > 15)
					why = "layers: a list of 15 at most";
			} else if(k != "v" && i == v.size()){
				why = "no parameter "+k.substr(0, 40);
			} else if(i < v.size()){
				if(!x.is_number())
					why = k+": a number";
				else
					v[i] = std::max(blip_params()[i].lo, std::min(
							blip_params()[i].hi, x.as_number()));
			}
			if(!why.empty())
				return false;
		}
		if(layer){
			out += "+";
			put((int64_t)std::floor(at * 1000 + 0.5), 2);
		} else {
			out = "blip1:";
		}
		put(wave, 1);
		bool ext = false;
		for(size_t i = 0; i < v.size(); i++){
			if(i < BLIP_SFXR)
				put(blip_q(blip_params()[i], v[i]), 2);
			else
				ext = ext || blip_q(blip_params()[i], v[i]) !=
						blip_q(blip_params()[i], blip_params()[i].def);
		}
		put(seed, 4);
		for(size_t i = BLIP_SFXR; ext && i < v.size(); i++)
			put(blip_q(blip_params()[i], v[i]), 2);
		const json::Value &ls = t.get("layers");
		for(unsigned i = 0; !layer && i < ls.size(); i++){
			if(!ls.at(i).is_object()){
				why = "layers: tables";
				return false;
			}
			if(!ls.at(i).get("layers").is_undefined()){
				why = "a layer with layers of its own";
				return false;
			}
			if(!blip_pack(ls.at(i), out, why, true))
				return false;
		}
		return true;
	}

	// The compact form as a table (blip_gen.lua's G.unpack(), its numbers
	// to 4 places: packed again, the same); false with why if it is none
	bool Module::blip_unpack(const ss_ &s, json::Value &t, ss_ &why)
	{
		const size_t VOICE = 1 + 2 * BLIP_SFXR + 4,
				VOICE_EXT = VOICE + 2 * (blip_params().size() - BLIP_SFXR);
		why = "not blip1's compact form";
		if(s.compare(0, 6, "blip1:") != 0)
			return false;
		sv_<ss_> parts;
		size_t from = 6;
		for(;;){
			const size_t plus = s.find('+', from);
			parts.push_back(s.substr(from, plus == ss_::npos ? ss_::npos :
					plus - from));
			if(plus == ss_::npos)
				break;
			from = plus + 1;
		}
		if(parts.size() > 16){
			why = "more than 16 layers";
			return false;
		}
		auto value = [](char c) -> int {
			const char *p = strchr(blip_b64(), c);
			return c && p ? (int)(p - blip_b64()) : -1;
		};
		json::Value layers = json::array();
		for(size_t li = 0; li < parts.size(); li++){
			const ss_ &part = parts[li];
			const size_t skip = li ? 2 : 0;
			if(part.size() != VOICE + skip && part.size() != VOICE_EXT + skip)
				return false;
			for(char c : part)
				if(value(c) < 0)
					return false;
			size_t pos = 0;
			auto get = [&](int chars){
				int64_t r = 0;
				for(int i = 0; i < chars; i++)
					r = r * 64 + value(part[pos++]);
				return r;
			};
			json::Value o = json::object();
			if(li)
				o.set("at", std::min(4.095, get(2) / 1000.0));
			const int64_t w = get(1);
			if(w >= 5)
				return false;
			o.set("wave", blip_waves()[w]);
			const bool ext = part.size() == VOICE_EXT + skip;
			for(size_t i = 0; i < blip_params().size(); i++){
				const BlipParam &d = blip_params()[i];
				if(i == BLIP_SFXR)
					o.set("seed", get(4));
				const double q = i < BLIP_SFXR || ext ? (double)get(2) : -1;
				const double x = q < 0 ? d.def : d.lo < 0 ? std::max(-1.0,
						std::min(1.0, (q - 2047) / 2047)) : q / 4095;
				o.set(d.name, std::round(x * 1e4) / 1e4);
			}
			if(li)
				layers.append(o);
			else
				t = o;
		}
		if(layers.size())
			t.set("layers", layers);
		why.clear();
		return true;
	}

	#include "kit/kit_agents_view.h"

	ss_ Module::agent_state(const Peer &p, const json::Value &a, bool &failed)
	{
		json::Value s = json::object(), scenes = json::array();
		// [SERVER_VERSION_SHOWN]
		s.set("buildat_version", ss_(BUILDAT_VERSION));
		s.set("running", m_session.running);
		s.set("scene", p.scene);
		// [VOICE_CHAT] who is talking now (an agent hears nothing)
		json::Value talking = json::array();
		voice::access(m_server, [&](voice::Interface *v){
			for(const ss_ &n : v->talking())
				talking.append(n);
		});
		s.set("voice_talking", talking);
		// [KIT_AGENT_VISUALS] its entity (a parent as 0 is)
		s.set("scene_id", (int64_t)scene_entity(p.scene));
		// [KIT_SCENE_TREE] each before those under it; under: the scene
		// each is under
		json::Value under = json::object();
		const json::Value tree = scene_tree();
		for(unsigned i = 0; i < tree.size(); i++){
			scenes.append(tree.at(i).get("name"));
			if(!jstr(tree.at(i), "up").empty())
				under.set(jstr(tree.at(i), "name"), tree.at(i).get("up"));
		}
		s.set("scenes", scenes);
		if(under.size())
			s.set("scenes_under", under);
		s.set("can_make_scenes", (bool)m_host.make_scene);
		// [KIT_AGENT_VISUALS] where each scene's controls, rules and
		// environment come from: its own, a scene's it is under, the root's
		// or none
		json::Value from = json::object();
		auto source = [&](uint64_t holder, const ss_ &scene) -> ss_ {
			auto h = m_entities.find(holder);
			if(!holder || h == m_entities.end())
				return "none";
			auto up = m_entities.find(h->second.parent);
			if(h->second.parent == 1 || up == m_entities.end())
				return "root";
			return up->second.name == scene ? ss_("own") : up->second.name;
		};
		for(unsigned i = 0; i < tree.size(); i++){
			const ss_ name = jstr(tree.at(i), "name");
			json::Value f = json::object();
			uint64_t holder = 0;
			scene_instance("kit/controls", name, &holder);
			f.set("controls", source(holder, name));
			holder = 0;
			scene_instance("kit/game_rules", name, &holder);
			f.set("rules", source(holder, name));
			holder = 0;
			env_of(name, &holder);
			f.set("environment", source(holder, name));
			from.set(name, f);
		}
		s.set("scenes_from", from);
		// The default round: Running or Ended (Stop), a kit/lobby's players'
		// states (lobby, playing, over); the arenas' rounds beside it
		json::Value round = json::object(), lobby = json::object();
		round.set("state", m_session.running ? "Running" : "Ended");
		if(m_session.running && !m_session.by.empty())
			round.set("by", m_session.by);
		std::map<uint64_t, ss_> named;
		for(auto &pp : m_peers)
			if(pp.second.player)
				named[pp.second.player] = pp.second.name;
		for(auto &e : m_entities)
			for(const Instance &in : e.second.comps){
				const json::Value &st = in.state.get("states");
				if(in.type != LOBBY_TYPE || !in.disabled.empty() || !st.is_object())
					continue;
				for(json::Iterator it(st); it; ++it){
					const ss_ k = it.key();
					const uint64_t pl = k.compare(0, 7, "player:") == 0 ?
							(uint64_t)atoll(k.c_str() + 7) : 0;
					if((*it).is_string())
						lobby.set(named.count(pl) ? named[pl] : k, *it);
				}
			}
		ss_ phase = m_session.running ? "playing" : "ended";
		if(m_session.running && lobby.size()){
			bool playing = false, over = false;
			for(json::Iterator it(lobby); it; ++it){
				playing = playing || (*it).as_string() == "playing";
				over = over || (*it).as_string() == "over";
			}
			phase = playing ? "playing" : over ? "over" : "lobby";
		}
		round.set("phase", phase);
		if(lobby.size())
			round.set("lobby", lobby);
		// [KIT_BODY_VARS] the bodies with c:body_var's values, by their by
		json::Value bodies = json::object();
		for(auto &bp : m_bodies){
			auto pp = m_peers.find(bp.first);
			if(!bp.second.vars.size() || pp == m_peers.end() || !pp->second.player)
				continue;
			json::Value o = json::object();
			o.set("name", pp->second.name);
			o.set("vars", bp.second.vars);
			bodies.set("player:"+itos(pp->second.player), o);
		}
		if(bodies.size())
			round.set("bodies", bodies);
		// [MUSIC_SYNTH] what each player hears
		json::Value music = json::object();
		for(auto &pp : m_peers){
			json::Value h = pp.second.player ? music_heard(pp.second) :
					json::null();
			if(!h.is_null())
				music.set("player:"+itos(pp.second.player), h);
		}
		if(music.size())
			round.set("music", music);
		int64_t rounds = 0;
		for(auto &gs : m_sessions)
			rounds += !gs.second->draft && !gs.second->bench;
		if(rounds)
			round.set("arena_rounds", rounds);
		s.set("round", round);
		// [KIT_AGENT_NEXT_1] 2: the session it is in: the main round or its
		// draft
		{
			GameSession *gs = active_session();
			json::Value se = json::object();
			se.set("id", (int64_t)m_active);
			se.set("kind", ss_(!gs ? "main" : gs->bench ? "bench" : gs->draft ?
					"draft" : "game"));
			se.set("where", session_where(m_active));
			s.set("session", se);
		}
		// [WB_RENAME_LEFTOVERS] list_aitta's game filter, as kit:edit_state's
		if(!m_host.project.empty())
			s.set("game", game_of(author_of(p)));
		// [KIT_AGENT_VISUALS] the save it is
		if(!m_host.project.empty())
			s.set("save", m_host.project);
		s.set("undo", (int64_t)m_undo[p.name].size());
		// [KIT_GENERATORS] (4z37f) the generators and their last runs
		const json::Value gens = generators_json(a.get("scene").is_string() ?
				a.get("scene").as_string() : ss_("*"));
		if(gens.size())
			s.set("generators", gens);
		// [KIT_AGENT_FEEDBACK_1117] 10: only a scene's, some ids' or a type's
		// entities; state false: no component's state
		const json::Value &fs = a.get("scene"), &fi = a.get("ids"),
				&ft = a.get("type");
		const bool with_state = !a.get("state").is_false();
		std::set<uint64_t> ids;
		for(unsigned i = 0; fi.is_array() && i < fi.size(); i++)
			if(fi.at(i).is_number())
				ids.insert((uint64_t)fi.at(i).as_number());
		failed = true;
		if(!fi.is_undefined() && (!fi.is_array() || fi.size() > 1000))
			return "ids: a list of entity ids, 1000 at most";
		// ([KIT_ROOT_EDIT] scene "": the app root's)
		if(!fs.is_undefined() && (!fs.is_string() || (!fs.as_string().empty() &&
				!scene_entity(fs.as_string()))))
			return "scene: no scene named "+fs.stringify().substr(0, 80)+
					" (get_state's scenes; \"\": the app root's)";
		if(!ft.is_undefined() && !ft.is_string())
			return "type: a type's name (kit/part, local/...)";
		failed = false;
		json::Value es = authored_json(true).get("entities"), kept = json::array();
		for(unsigned i = 0; i < es.size(); i++){
			const uint64_t id = (uint64_t)json::jint(es.at(i), "id", 0);
			auto it = m_entities.find(id);
			ss_ sc;
			const bool in_scene = it != m_entities.end() &&
					scene_of(it->second, &sc);
			const bool root = it != m_entities.end() && on_root(it->second);
			if((fi.is_array() && !ids.count(id)) || (fs.is_string() &&
					(it == m_entities.end() || !(fs.as_string().empty() ? root :
					(it->second.kind == "scene" && it->second.name ==
					fs.as_string()) || (in_scene && sc == fs.as_string())))))
				continue;
			// [KIT_ROOT_EDIT] the app root's marked: every scene's
			if(root)
				es[i].set("app_root", true);
			json::Value &cs_ = es[i]["components"];
			bool typed = !ft.is_string();
			for(unsigned c = 0; c < cs_.size(); c++)
				typed = typed || jstr(cs_.at(c), "type") == ft.as_string();
			if(!typed)
				continue;
			for(unsigned c = 0; with_state && m_session.running &&
					it != m_entities.end() && c < cs_.size() &&
					c < it->second.comps.size(); c++)
				cs_[c].set("state", told_state(it->second.comps[c]));
			// [KIT_ZONE_SHAPES] a zone's kind and shape
			for(unsigned c = 0; it != m_entities.end() && it->second.has_pos &&
					c < cs_.size() && c < it->second.comps.size(); c++)
				if(!m_types[it->second.comps[c].type].zone.empty())
					cs_[c].set("zone", zone_json(it->second, it->second.comps[c]));
			// [KIT_ENV_INHERIT] a scene's environment's parameters from above
			for(unsigned c = 0; it != m_entities.end() && c < cs_.size() &&
					c < it->second.comps.size(); c++){
				const json::Value inh = env_inherited(it->second,
						it->second.comps[c]);
				if(inh.size())
					cs_[c].set("inherited", inh);
			}
			kept.append(es.at(i));
		}
		s.set("entities", kept);
		return s.stringify();
	}

	ss_ Module::agent_types(const ss_ &type, bool &failed)
	{
		if(!type.empty()){
			if(!m_palette.count(type)){
				failed = true;
				return "No type \""+type.substr(0, 64)+"\" in the palette";
			}
			json::Value o = json::object();
			const json::Value &d = m_types[type].decl;
			o.set("type", type);
			for(const char *k : {"about", "params", "inputs", "outputs",
					"no_position", "component", "root", "single", "player",
					"zone"})
				if(!d.get(k).is_undefined())
					o.set(k, d.get(k));
			o.set("addable", addable(type));
			// [KIT_CUSTOM_TYPES] the project's own (get_type, put_type)
			if(m_local_types.count(type))
				o.set("custom", true);
			return o.stringify();
		}
		json::Value list = json::array();
		for(const ss_ &t : m_palette){
			const json::Value &about = m_types[t].decl.get("about");
			json::Value o = json::object();
			o.set("type", t);
			o.set("group", jstr(about, "group"));
			o.set("what", jstr(about, "what"));
			if(m_local_types.count(t))
				o.set("custom", true);
			list.append(o);
		}
		return list.stringify();
	}

	// [KIT_PROJECT_EXPORT] The app's games (Host::projects), an admin's; op
	// "=projects" or "=<what>_project". [KIT_AGENT_OPEN_GAME] With no game
	// open too
	ss_ Module::agent_projects(const ss_ &account, bool admin, const ss_ &op,
			const json::Value &a, bool &failed)
	{
		const ss_ what = op == "=projects" ? ss_("list") : op.substr(1,
				op.find('_') - 1);
		const bool opens = what == "open" || what == "new";
		json::Value out = json::object(), args = a.deepcopy();
		args.set("by", account+"'s agent");
		ss_ why = !admin ? "the games are an admin's: an admin token's "
				"(an admin's account, its scope Admin)" : !m_host.projects ?
				"this app has no games" : "";
		// Whom an opened game would take from this one: the caller's own
		// clients, the agents and the server's camera are nobody; two
		// clients of one account are one. One still loading in counts too,
		// without a name until logged in; and what another account's agent
		// has not published of its draft would be lost
		if(why.empty() && opens && m_hosted && !a.get("anyway").is_true()){
			std::set<ss_> others, drafts;
			std::set<size_t> seen;
			size_t loading = 0;
			each_session([&](){
				const GameSession *gs = active_session();
				const bool draft = gs && gs->draft && !gs->bench &&
						!(gs->touched.empty() && m_marks.empty());
				for(auto &p : m_peers){
					if(p.second.name.empty())
						continue;
					seen.insert(p.first);
					if(camera_peer(p.first) || account_of(p.first) == account)
						continue;
					if(!agent_of(p.first))
						others.insert(p.second.name);
					else if(draft)
						drafts.insert(p.second.name);
				}
			});
			sv_<network::PeerInfo::Id> in;
			network::access(m_server, [&](network::Interface *i){
				in = i->list_peers();
			});
			accounts::access(m_server, [&](accounts::Interface *i){
				for(size_t p : in){
					const ss_ n = i->name_of(p);
					if(seen.count(p) || n == account ||
							n == accounts::CAMERA_NAME)
						continue;
					if(n.empty())
						loading++;
					else
						others.insert(n);
				}
			});
			auto list = [](const std::set<ss_> &l){
				ss_ s;
				for(const ss_ &n : l)
					s += (s.empty() ? "" : ", ")+n;
				return s.substr(0, 200);
			};
			const size_t n = others.size() + loading;
			if(n)
				why = (n == 1 ? ss_("1 other person is") : itos(n)+" other "
						"people are")+" in the running game ("+list(others)+
						(loading ? ss_(others.empty() ? "" : ", ")+itos(loading)+
						" loading in" : ss_())+") and would be taken along";
			if(!drafts.empty())
				why += (n ? ss_("; ") : ss_())+"what is not published of a draft "
						"would be lost ("+list(drafts)+")";
			if(!why.empty())
				why += ": anyway: true does it all the same";
		}
		if(m_hosted){
			// [KIT_EDIT_TICK] a copy of this game has its last edits
			SessionScope sc(*this, 0);
			save_authored(true);
		}
		// (a save that is not one, or a full disk, throws)
		try {
			failed = !why.empty() || !m_host.projects(what, args, out, why);
		} catch(std::exception &e){
			failed = true;
			why = e.what();
		}
		log_i(MODULE, "%s's agent: %s %s: %s", cs(account), cs(what),
				cs(a.stringify().substr(0, 200)), failed ? cs("refused, "+why) :
				"done");
		if(!failed && opens)
			switching();
		return failed ? "Refused: "+why : opens ? out.as_string() :
				out.stringify();
	}

	// The reads ("=..." tools): what the account's editor shows, of its
	// session and the agent's scene
	ss_ Module::agent_read(Peer &p, size_t peer, const ss_ &op, const json::Value &a,
			bool &failed)
	{
		// [KIT_AGENT_NEXT_1] 2: from a draft, the main round's
		if(op == "=state" && a.get("main").is_true() && m_active){
			SessionScope sc(*this, 0);
			return agent_state(p, a, failed);
		}
		WorldScope ws(m_w, world_named(p.scene));
		uint64_t id = 0;
		const json::Value &iv = a.get("id");
		const bool id_ok = iv.is_number() && iv.as_number() >= 1 &&
				iv.as_number() <= 9e15 && iv.as_number() == std::floor(iv.as_number());
		if(id_ok)
			id = (uint64_t)iv.as_number();
		if(op == "=state")
			return agent_state(p, a, failed);
		// [KIT_AGENT_NEXT_1] 2, 3b
		if(op == "=checkpoints")
			return checkpoint_list().stringify();
		if(op == "=diff")
			return agent_diff(a, failed);
		if(op == "=playtest")
			return playtest_report(failed);
		if(op == "=types")
			return agent_types(jstr(a, "type"), failed);
		// [KIT_PROJECT_EXPORT]
		// [KIT_SCENE_PACKAGES] and =export_scene, one scene's
		if(op == "=export" || op == "=export_scene"){
			sv_<std::pair<ss_, ss_>> files;
			ss_ why;
			failed = op == "=export" ? !project_files(p, files, why) :
					!scene_files(author_of(p), jstr(a, "scene").empty() ? p.scene :
					jstr(a, "scene").substr(0, 64), files, why);
			if(failed)
				return "Refused: "+why;
			json::Value o = json::object(), t = json::object(),
					b = json::object();
			// [KIT_DRAFT_TYPES]
			o.set("of", in_draft() ? "your draft as it is now, its custom types "
					"too, not the game's start (publish, or leave the draft, for "
					"that)" : "the game's start");
			for(auto &f : files)
				if(f.first == "edits.bin" || f.first.compare(0, 9, "textures/") == 0)
					b.set(f.first, base64(f.second));
				else
					t.set(f.first, f.second);
			o.set("game", m_host.project);
			o.set("files", t);
			o.set("base64", b);
			// [KIT_API_1] (item 10) as a publish's
			const ss_ w = pub_experimental(files);
			if(!w.empty())
				o.set("warning", w);
			return o.stringify();
		}
		if(op == "=projects" || op.find("_project") != ss_::npos){
			bool admin = false;
			const ss_ account = account_of(peer, &admin);
			return agent_projects(account, admin, op, a, failed);
		}
		if(op == "=type"){
			json::Value o = json::object();
			ss_ why;
			if(!get_local(local_name(jstr(a, "type")), o, why)){
				failed = true;
				return why;
			}
			return o.stringify();
		}
		if(op == "=publish_log")
			return agent_publish_log(peer, failed);
		if(op == "=guide"){
			// [KIT_AGENT_VISUALS]
			const ss_ topic = jstr(a, "topic");
			if(topic == "visuals")
				return agent_visuals();
			if(topic == "music")
				return agent_music();
			if(topic == "tools")
				return agent_tools_text(peer, jstr(a, "tool"), failed);
			if(!topic.empty()){
				failed = true;
				return "topic: \"visuals\", \"music\", \"tools\" or none (the "
						"main guide)";
			}
			return agent_guide(p.name, true);
		}
		// [MUSIC_SYNTH]
		if(op == "=music"){
			ss_ text = jstr(a, "text");
			if(a.get("entity").is_number()){
				auto it = m_entities.find((uint64_t)a.get("entity").as_number());
				const Instance *in = it == m_entities.end() ? nullptr :
						music_of(it->second);
				if(!in){
					failed = true;
					return "entity: a kit/music's id";
				}
				text = jstr(in->params, "song");
			}
			ss_ why;
			auto song = interface::jam::parse(text, &why);
			if(!song){
				failed = true;
				return text.empty() ? "entity or text: a song" : why;
			}
			const double sec = a.get("seconds").is_number() ?
					a.get("seconds").as_number() : 0;
			if(!(sec >= 0 && sec <= 120)){
				failed = true;
				return "seconds: 0...120";
			}
			// simplified: rendered on Kit's thread, the round waiting
			// (~33 ms a second of music); a worker thread is the upgrade
			// if agents analyze while others play
			const interface::jam::Info info = interface::jam::info(*song);
			const double whole = (double)info.end / interface::jam::RATE + 0.1;
			ss_ out = interface::jam::analyze(*song, sec > 0 ? sec :
					std::min(whole, 120.0), jstr(a, "mood"), jstr(a, "track"));
			failed = out.compare(0, 9, "{\"error\":") == 0;
			return out;
		}
		if(op == "=goals"){
			json::Value w = agent_goals();
			level_warnings(w);
			return w.stringify();
		}
		if(op == "=history")
			return agent_history(a, failed);
		if(op == "=session")
			return agent_session(a, failed);
		if(op == "=voxels")
			return agent_get_voxels(p, a, failed);
		if(op == "=ground")
			return agent_get_ground(p, a, failed);
		if(op == "=links"){
			if(!iv.is_undefined() && !id_ok){
				failed = true;
				return "id: an entity's";
			}
			auto takes = [&](uint64_t to, const ss_ &input){
				auto e = m_entities.find(to);
				for(size_t c = 0; e != m_entities.end() && c < e->second.comps.size(); c++){
					auto t = m_types.find(e->second.comps[c].type);
					if(t != m_types.end() && t->second.in_types.count(input))
						return t->second.in_types.at(input);
				}
				return ss_("?");
			};
			json::Value out = json::array();
			for(auto &x : m_entities){
				if(!authored(x.second))
					continue;
				for(size_t c = 0; c < x.second.comps.size(); c++){
					const Instance &in = x.second.comps[c];
					auto t = m_types.find(in.type);
					for(const Link &l : in.links){
						if(id && x.first != id && l.to != id)
							continue;
						json::Value o = json::object();
						o.set("id", (int64_t)x.first);
						o.set("comp", (int64_t)c);
						o.set("output", l.output);
						o.set("to", (int64_t)l.to);
						// [KIT_SCENE_PACKAGES] by name, in the player's scene
						if(!l.name.empty())
							o.set("to_name", l.name);
						o.set("input", l.input);
						o.set("sends", t != m_types.end() &&
								t->second.out_types.count(l.output) ?
								t->second.out_types.at(l.output) : ss_("?"));
						o.set("takes", takes(l.to, l.input));
						out.append(o);
					}
				}
			}
			return out.stringify();
		}
		if(op == "=log"){
			auto it = m_logs.find(id);
			if(!id_ok || (!m_entities.count(id) && it == m_logs.end())){
				failed = true;
				return "id: an entity's";
			}
			json::Value lines = json::array();
			for(size_t i = 0; it != m_logs.end() && i < it->second.size(); i++)
				lines.append(it->second[i]);
			return lines.stringify();
		}
		if(op == "=events"){
			std::deque<std::pair<ss_, ss_>> q;
			{
				std::lock_guard<std::mutex> lock(m_agent_box->m);
				auto it = m_agent_box->later.find(peer);
				if(it != m_agent_box->later.end()){
					q.swap(it->second);
					m_agent_box->later.erase(it);
				}
			}
			json::Value out = json::array();
			for(auto &e : q){
				json::Value o = json::object();
				o.set("event", e.first);
				const json::Value v = e.first == "warning" ? json::Value() :
						json::load_string(e.second.c_str());
				if(v.is_undefined())
					o.set("text", e.second);
				else
					o.set("data", v);
				out.append(o);
			}
			return out.stringify();
		}
		if(op == "=prefabs"){
			const ss_ name = jstr(a, "prefab");
			if(!name.empty()){
				const json::Value *pf = m_prefab_palette.count(name) ?
						prefab(name) : nullptr;
				if(!pf){
					failed = true;
					return "No prefab \""+name.substr(0, 130)+"\" in the palette";
				}
				json::Value o = json::object(), v = json::object();
				o.set("prefab", name);
				for(const char *k : {"version", "group", "entities"})
					if(!pf->get(k).is_undefined())
						o.set(k, pf->get(k));
				const json::Value &vx = pf->get("voxels");
				for(const char *k : {"at", "size", "air"})
					if(vx.is_object() && !vx.get(k).is_undefined())
						v.set(k, vx.get(k));
				if(vx.is_object())
					o.set("voxels", v);
				return o.stringify();
			}
			const ss_ author = prefab_author(p);
			std::map<ss_, int64_t> copies;
			for(auto &e : m_entities)
				if(authored(e.second) && is_root(e.second))
					copies[jstr(e.second.prefab, "of")]++;
			json::Value out = json::array();
			for(const ss_ &n : m_prefab_palette){
				const json::Value *pf = prefab(n);
				if(!pf)
					continue;
				json::Value o = json::object();
				o.set("prefab", n);
				o.set("version", json::jint(*pf, "version", 1));
				o.set("entities", (int64_t)pf->get("entities").size());
				o.set("copies", copies[n]);
				if(pf->get("group").is_string())
					o.set("group", pf->get("group"));
				if(pf->get("voxels").is_object())
					o.set("voxels", pf->get("voxels").get("size"));
				if(!author.empty() && jstr(*pf, "package").empty() &&
						n.compare(0, author.size() + 1, author+"/") == 0)
					o.set("own", true);
				out.append(o);
			}
			return out.stringify();
		}
		if(op == "=items"){
			json::Value out = json::object();
			for(auto &it : m_item_types)
				out.set(it.first, it.second);
			return out.stringify();
		}
		if(op == "=voxel_types"){
			const json::Value all = voxel_palette();
			json::Value out = json::array();
			for(unsigned i = 0; i < all.size(); i++){
				json::Value o = json::object();
				for(const char *k : {"name", "kind", "solid", "transparent",
						"light", "top", "bottom"})
					if(!all.at(i).get(k).is_undefined())
						o.set(k, all.at(i).get(k));
				// [KIT_TEXTURE_DESIGNER] a builder's type's texture, to edit
				if(!all.at(i).get("author").is_undefined())
					o.set("texture", all.at(i).get("texture"));
				out.append(o);
			}
			return out.stringify();
		}
		// [KIT_AGENT_NEXT_2] 6
		if(op == "=sounds"){
			const ss_ one = jstr(a, "sound");
			if(!one.empty()){
				auto it = m_sounds.find(one);
				json::Value t;
				ss_ why;
				if(it == m_sounds.end() || !blip_unpack(jstr(it->second, "params"),
						t, why)){
					failed = true;
					return it == m_sounds.end() ? "No sound "+one.substr(0, 129) :
							"Its params: "+why;
				}
				return t.stringify();
			}
			json::Value out = json::array();
			for(auto &it : m_sounds){
				json::Value o = json::object();
				o.set("name", it.first);
				for(const char *k : {"author", "version", "params", "package"})
					if(!it.second.get(k).is_undefined())
						o.set(k, it.second.get(k));
				out.append(o);
			}
			return out.stringify();
		}
		// [KIT_TEXTURE_DESIGNER]
		if(op == "=textures"){
			// The designer's presets at seed 1 (weave.preset(name, 1))
			static const char *const PRESETS[][2] = {
				{"grass", "weave1:00000g4l2936b99n4kgq97veq0mo1bsdefv00c1399f5aga3bl765"},
				{"dirt", "weave1:00000g7akpb5if134kgq98qraegb2a9f2fv00dl399f5aga3bl5j5"},
				{"stone", "weave1:00000g8f2s36iqrf4kgq94qjak9u3dfdefvaee238pgta38ebv2n5"},
				{"cobble", "weave1:04000g8b2c16eqbd4gga9164omeo272f2fv00ae2asf5k3gfl8005"},
				{"bricks", "weave1:01000g9ei997idp5ctftn164omhu172f2fv008r3ahf544d9d8005"},
				{"planks", "weave1:03000ga6u9v8an9n58dp9164omd52a9f2ub00783ahacgtbma2005"},
				{"sand", "weave1:00000gdfhs7c7bbn4kgq9a72qul415ff2nv00ae399f5aga3bl404"},
				{"regolith", "weave1:00000g9b4s37esrd4kgq94uiqabi3bsdefv00n8399f5aga3bl8p5"},
				{"metal", "weave1:02000g9vad78f3sl5kmb5164om5513sf2pi00421ah00003vqg006"},
				{"ice", "weave1:00000g8vgure7svp4kgq9164om552i82tfvvv4f38pgta38ebv005"},
			};
			const ss_ one = jstr(a, "texture");
			if(!one.empty()){
				auto it = m_weaves.find(one);
				const ss_ recipe = it != m_weaves.end() ? jstr(it->second,
						"recipe") : weave_texture_ok(one) ? "weave1:"+one.substr(23) :
						one;
				json::Value t;
				failed = !weave_unpack(recipe, &t);
				return failed ? "No recipe texture "+one.substr(0, 129) :
						t.stringify();
			}
			json::Value out = json::object(), up = json::array(),
					rs = json::array(), ps = json::object();
			for(const ss_ &t : m_textures)
				up.append(t);
			for(auto &it : m_weaves){
				json::Value o = json::object();
				o.set("name", it.first);
				o.set("version", it.second.get("version"));
				o.set("recipe", it.second.get("recipe"));
				o.set("texture", weave_texture(jstr(it.second, "recipe")));
				rs.append(o);
			}
			for(auto &pr : PRESETS)
				ps.set(pr[0], ss_(pr[1]));
			out.set("uploads", up);
			out.set("recipes", rs);
			out.set("presets", ps);
			return out.stringify();
		}
		failed = true;
		return "No read "+op;
	}

	// get_voxels: a box's voxels as characters, a key of them to names
	ss_ Module::agent_get_voxels(const Peer &p, const json::Value &a, bool &failed)
	{
		static const int64_t MAX_CELLS = 4096;
		static const char KEYS[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOP"
				"QRSTUVWXYZ0123456789";
		failed = true;
		int at[3], n[3];
		const json::Value &aj = a.get("at"), &nj = a.get("size");
		for(unsigned k = 0; k < 3; k++){
			if(!aj.is_array() || aj.size() != 3 || !aj.at(k).is_number() ||
					std::fabs(aj.at(k).as_number()) > MAX_COORD)
				return "at: three whole numbers within "+itos((int)MAX_COORD);
			if(!nj.is_array() || nj.size() != 3 || !nj.at(k).is_number() ||
					nj.at(k).as_number() < 1 || nj.at(k).as_number() > MAX_CELLS)
				return "size: three whole numbers 1 or more";
			at[k] = (int)std::floor(aj.at(k).as_number());
			n[k] = (int)nj.at(k).as_number();
		}
		if((int64_t)n[0] * n[1] * n[2] > MAX_CELLS)
			return "size: "+itos(MAX_CELLS)+" cells at most";
		auto si = m_host.scenes.find(p.scene);
		if(si == m_host.scenes.end())
			return "not in a scene of the app's";
		std::map<ss_, char> key = {{"air", '.'}};
		json::Value layers = json::array();
		bool any = false;
		// [KIT_AGENT_VISUALS] the sections it reads loaded (generated), as a
		// player near them would, MAX_LOADS a call (each takes a moment)
		static const int MAX_LOADS = 8;
		const World *pw = world_named(p.scene);
		const bool may_load = !(pw && pw->world_scene && pw->wp.none());
		std::set<std::tuple<int, int, int>> tried;
		int loads = 0, unloaded = 0, generating = 0;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			any = true;
			const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
			for(int y = 0; y < n[1]; y++){
				json::Value rows = json::array();
				for(int z = 0; z < n[2]; z++){
					ss_ row;
					for(int x = 0; x < n[0]; x++){
						const pv::Vector3DInt32 q(at[0] + x, at[1] + y, at[2] + z);
						const pv::Vector3DInt16 sp = section_of(w, q);
						if(may_load && !loaded(w, q) && loads < MAX_LOADS &&
								sp.getY() >= WORLD_SECTION_Y0 &&
								sp.getY() <= WORLD_SECTION_Y1 &&
								tried.insert(std::make_tuple(sp.getX(), sp.getY(),
								sp.getZ())).second){
							if(!hm_section(w, q) && !loaded(w, q))
								w->load_or_generate_section(sp);
							loads++;
						}
						char ch = '?';
						const interface::VoxelDefinition *d = !loaded(w, q) ?
								nullptr : w->get_voxel_reg()->get(
								f.id.get(w->get_voxel(q, true).data));
						// [KIT_SCENES_EMPTY_CELL] id 0, nameless: loaded and
						// not generated yet ("?" as unloaded is)
						if(d && d->name.block_name.empty()){
							d = nullptr;
							generating++;
						}
						if(d){
							const ss_ &name = d->name.block_name;
							auto ki = key.find(name);
							if(ki != key.end()){
								ch = ki->second;
							} else if(key.size() - 1 < sizeof KEYS - 1){
								ch = KEYS[key.size() - 1];
								key[name] = ch;
							} else {
								ch = '*';
							}
						}
						unloaded += ch == '?';
						row += ch;
					}
					rows.append(row);
				}
				layers.append(rows);
			}
		});
		if(!any)
			return "the scene has no voxels";
		failed = false;
		json::Value o = json::object(), from = json::array(), size = json::array(),
				names = json::object();
		for(int k = 0; k < 3; k++){
			from.append((int64_t)at[k]);
			size.append((int64_t)n[k]);
		}
		for(auto &k : key)
			names.set(ss_(1, k.second), k.first);
		if(key.size() - 1 >= sizeof KEYS - 1)
			names.set("*", "another voxel (more than "+itos(sizeof KEYS - 1)+
					" in the box)");
		o.set("at", from);
		o.set("size", size);
		o.set("key", names);
		o.set("layers", layers);
		if(loads)
			o.set("sections_loaded", (int64_t)loads);
		if(unloaded)
			o.set("not_loaded", itos(unloaded)+" cells (\"?\"): "+(generating ?
					ss_("being generated; ask again in a moment") : !may_load ?
					ss_("the scene's kit/terrain surface is none") : loads >=
					MAX_LOADS ? "more sections than "+itos(MAX_LOADS)+" a call "
					"loads; ask again" : ss_("above or below the world's "
					"sections")));
		return o.stringify();
	}

	// [KIT_AGENT_VISUALS] get_ground: the ground's height over an area of the
	// agent's scene, every step cells, from its World (the heightmap's
	// samples, or the generator's ground), nothing loaded; and the voxel
	// sections loaded there
	// simplified: a voxel World's is the generator's alone (edits, caves,
	// decorations and kit/terrain_region's islands not in it); get_voxels
	// reads those
	ss_ Module::agent_get_ground(const Peer &p, const json::Value &a, bool &failed)
	{
		static const int MAX_SIDE = 1024, MAX_SAMPLES = 4096, MAX_STEP = 64;
		failed = true;
		const json::Value &aj = a.get("at"), &nj = a.get("size"),
				&sj = a.get("step");
		int at[2], n[2];
		for(unsigned k = 0; k < 2; k++){
			if(!aj.is_array() || aj.size() != 2 || !aj.at(k).is_number() ||
					std::fabs(aj.at(k).as_number()) > MAX_COORD)
				return "at: [x, z], whole numbers within "+itos((int)MAX_COORD);
			if(!nj.is_array() || nj.size() != 2 || !nj.at(k).is_number() ||
					nj.at(k).as_number() < 1 || nj.at(k).as_number() > MAX_SIDE)
				return "size: [width, depth], each 1..."+itos(MAX_SIDE);
			at[k] = (int)std::floor(aj.at(k).as_number());
			n[k] = (int)nj.at(k).as_number();
		}
		auto samples = [&](int s){
			return (int64_t)((n[0] + s - 1) / s) * ((n[1] + s - 1) / s);
		};
		int step = 1;
		if(!sj.is_undefined()){
			if(!sj.is_number() || sj.as_number() < 1 || sj.as_number() > MAX_STEP)
				return "step: 1..."+itos(MAX_STEP);
			step = (int)sj.as_number();
		} else {
			while(step < MAX_STEP && samples(step) > MAX_SAMPLES)
				step++;
		}
		if(samples(step) > MAX_SAMPLES)
			return "size and step: "+itos(MAX_SAMPLES)+" samples at most (a "
					"larger step)";
		World *pw = world_named(p.scene);
		auto si = m_host.scenes.find(p.scene);
		if(!pw || !pw->world_scene || si == m_host.scenes.end())
			return "the scene has no World";
		const world::Params &wp = pw->wp;
		if(wp.none() || (!wp.heightmap() && wp.generator == "empty"))
			return "the scene has no ground: its kit/terrain's surface is none "
					"or its generator empty";
		json::Value rows = json::array();
		if(wp.heightmap()){
			bool any = false;
			heightmap::access(m_server, pw->world_scene,
					[&](heightmap::Instance *map){
				any = true;
				const int ox = hm_ox(map), oz = hm_oz(map);
				for(int z = 0; z < n[1]; z += step){
					json::Value row = json::array();
					for(int x = 0; x < n[0]; x += step){
						const int sx = at[0] + x - ox, sz = at[1] + z - oz;
						if(sx < 0 || sz < 0 || sx >= map->samples_x() ||
								sz >= map->samples_z())
							row.append(json::null());
						else
							row.append(std::round(map->get_height(sx, sz) * 100) /
									100);
					}
					rows.append(row);
				}
			});
			if(!any)
				return "the scene's heightmap is not there";
		} else {
			world::Heights h;
			h.p = wp;
			valleys_query(h);
			if(h.p.generator == "valleys" && !h.valleys)
				return "the valleys generator needs builtin/luanti_mapgen";
			sv_<int> top;
			for(int z = 0; z < n[1]; z += step){
				json::Value row = json::array();
				for(int x = 0; x < n[0]; x += step){
					const int wx = at[0] + x, wz = at[1] + z;
					if(wp.finite() && !wp.in_map(wx, wz)){
						row.append(json::null());
						continue;
					}
					h.tops(wx, wz, 1, 1, top);
					row.append((int64_t)top[0]);
				}
				rows.append(row);
			}
		}
		// The sections loaded over the area (players near, edits, get_voxels)
		json::Value secs = json::array();
		size_t more = 0;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			for(const pv::Vector3DInt16 &s : w->get_loaded_sections()){
				const int x0 = s.getX() * ss.getX(), z0 = s.getZ() * ss.getZ();
				if(x0 + ss.getX() <= at[0] || x0 >= at[0] + n[0] ||
						z0 + ss.getZ() <= at[1] || z0 >= at[1] + n[1])
					continue;
				if(secs.size() >= 256){
					more++;
					continue;
				}
				json::Value sv = json::array();
				sv.append((int64_t)s.getX());
				sv.append((int64_t)s.getY());
				sv.append((int64_t)s.getZ());
				secs.append(sv);
			}
		});
		failed = false;
		json::Value o = json::object(), from = json::array(), size = json::array();
		for(int k = 0; k < 2; k++){
			from.append((int64_t)at[k]);
			size.append((int64_t)n[k]);
		}
		o.set("at", from);
		o.set("size", size);
		o.set("step", (int64_t)step);
		o.set("surface", wp.heightmap() ? "heightmap" : "voxels");
		o.set("generator", wp.generator);
		o.set("sea_level", (int64_t)wp.sea_level);
		if(wp.finite()){
			json::Value m = json::array();
			for(int64_t v : {(int64_t)wp.x0(), (int64_t)wp.z0(),
					(int64_t)wp.width, (int64_t)wp.depth})
				m.append(v);
			o.set("map", m);
		}
		o.set("heights", rows);
		o.set("about", wp.heightmap() ? "each row z from at's up, each "
				"height x from at's, every step cells: the heightmap's surface "
				"(null: past it)" : "each row z from at's up, each value x from "
				"at's, every step cells: the top cell of the generated ground "
				"(null: past the map; water over it up to sea_level). Hand "
				"edits, caves, decorations and islands are not in it: "
				"get_voxels reads them");
		o.set("section_size", (int64_t)WORLD_SECTION);
		o.set("loaded_sections", secs);
		if(more)
			o.set("loaded_sections_more", (int64_t)more);
		return o.stringify();
	}

	// [KIT_GOALS] The editor's goal warnings (editor.lua's NT.goal_check(), of
	// the authored entities of every scene)
	json::Value Module::agent_goals()
	{
		auto goal_of = [&](uint64_t id) -> const Instance* {
			auto it = m_entities.find(id);
			for(size_t c = 0; it != m_entities.end() && authored(it->second) &&
					c < it->second.comps.size(); c++)
				if(it->second.comps[c].type == "kit/goal")
					return &it->second.comps[c];
			return nullptr;
		};
		auto there = [&](const json::Value &v){
			if(!v.is_number() || v.as_number() < 1 || v.as_number() > 9e15)
				return false;
			auto it = m_entities.find((uint64_t)v.as_number());
			return it != m_entities.end() && authored(it->second);
		};
		typedef std::map<uint64_t, sv_<uint64_t>> Next;
		Next from, into;
		std::set<uint64_t> activated;
		for(auto &x : m_entities){
			if(!authored(x.second))
				continue;
			for(const Instance &c : x.second.comps)
				for(const Link &l : c.links){
					auto to = m_entities.find(l.to);
					if(to == m_entities.end() || !authored(to->second) ||
							l.to == x.first)
						continue;
					const bool goal = goal_of(l.to);
					if(!goal || l.input == "activate"){
						from[x.first].push_back(l.to);
						into[l.to].push_back(x.first);
					}
					if(goal && l.input == "activate")
						activated.insert(l.to);
				}
		}
		auto walk = [](Next &next, uint64_t start){
			std::map<uint64_t, int> depth = {{start, 0}};
			std::deque<uint64_t> q = {start};
			while(!q.empty()){
				const uint64_t id = q.front();
				q.pop_front();
				const int d = depth[id] + 1;
				for(uint64_t to : next[id])
					if(depth.emplace(to, d).second)
						q.push_back(to);
			}
			return depth;
		};
		// The deepest goal of a walk, the lowest id of those
		auto deepest = [&](const std::map<uint64_t, int> &depth){
			uint64_t best = 0;
			int bd = -1;
			for(auto &x : depth)
				if(goal_of(x.first) && x.second > bd){
					best = x.first;
					bd = x.second;
				}
			return best;
		};
		auto label = [&](uint64_t id){
			auto it = m_entities.find(id);
			return "entity "+itos(id)+(it == m_entities.end() ? ss_() :
					" ("+it->second.name+")");
		};
		json::Value out = json::array();
		for(auto &x : m_entities){
			const Instance *c = goal_of(x.first);
			if(!c)
				continue;
			const json::Value &ps = c->params;
			const ss_ kind = jstr(ps, "kind"), pick = jstr(ps, "pick", "entity");
			auto warn = [&](const ss_ &line){
				out.append(label(x.first)+": "+line);
			};
			if(!activated.count(x.first) && !ps.get("autostart").is_true())
				warn("nothing activates it: no link to its activate, autostart off");
			if(kind == "use" && !there(ps.get("target")))
				warn("a use goal with no object to use (target)");
			if(kind == "place_item" && pick == "entity" && !there(ps.get("target")))
				warn("a place_item goal with nowhere to put it (target or pick)");
			if(kind == "attack" && pick == "entity" && !there(ps.get("target")))
				warn("an attack goal with no one to attack (target or pick)");
			if(kind == "signal" && jstr(ps, "audience") != "players" &&
					!there(ps.get("via")))
				warn("a signal goal with nothing for bots to use (via)");
			const json::Value &vr = ps.get("validate_reachable");
			if(!vr.is_number() || vr.as_number() == 0)
				continue;
			const uint64_t fin = there(vr) ? (uint64_t)vr.as_number() : 0;
			if(!goal_of(fin)){
				warn("validate reachable names no goal");
				continue;
			}
			const std::map<uint64_t, int> depth = walk(from, x.first);
			if(!depth.count(fin))
				warn("no chain of links reaches "+label(fin)+": last reached "+
						label(deepest(depth))+", first cut off "+
						label(deepest(walk(into, fin))));
		}
		return out;
	}

	// [KIT_SIDE_SCENERY] (3) Whether an authored entity's look lies wholly in
	// front of its scene's side camera's clip: kit/controls camera side, the
	// camera at lower z than the plane (lower z the foreground), what is
	// nearer than side_clip in front of the plane never drawn (controls.lua).
	// front: the farthest z its look reaches; clip: the z the view begins at.
	// simplified: a look's box (a polygon's points and depth, a size, a
	// sphere's radius) turned with the entity; a look with its own rotation or
	// an extent by a sphere round all of it, so such a one may go unwarned
	// clips: the scenes' clips found so far (a scan's), NaN where not side
	bool Module::side_clipped(const Entity &e, double &front, double &clip,
			std::map<ss_, double> *clips)
	{
		auto num = [](const json::Value &v, double def){
			return v.is_number() && std::isfinite(v.as_number()) ? v.as_number() : def;
		};
		// (scenery: not one with a movement, which goes where it steps)
		ss_ scene;
		if(!e.has_pos || !e.kind.empty() || !authored(e) || movement_on(e) ||
				!scene_of(e, &scene))
			return false;
		auto ci = clips ? clips->find(scene) : std::map<ss_, double>::iterator();
		if(clips && ci != clips->end()){
			clip = ci->second;
		} else {
			const json::Value cp = controls_params(scene);
			clip = jstr(cp, "camera") != "side" ? NAN : plane_depth(scene) -
					std::min(num(cp.get("distance"), 6), num(cp.get("side_clip"), 0.55));
			if(clips)
				(*clips)[scene] = clip;
		}
		if(std::isnan(clip))
			return false;
		double w[3];
		Turn q;
		world_of(e, w, &q);
		bool any = false;
		front = -1e300;
		for(const Instance &in : e.comps){
			const json::Value &d = m_types[in.type].decl.get("look");
			if(!d.is_object())
				continue;
			const json::Value look = look_of(in, d);
			double c[3] = {0, 0, 0}, h[3] = {0.4, 0.4, 0.4};
			const json::Value &pts = look.get("points"), &sz = look.get("size"),
					&off = look.get("offset");
			if(jstr(look, "shape") == "polygon" && pts.is_array() && pts.size()){
				double lo[2] = {1e300, 1e300}, hi[2] = {-1e300, -1e300};
				for(unsigned i = 0; i < pts.size(); i++)
					for(unsigned k = 0; k < 2; k++){
						const double v = num(pts.at(i).at(k), 0);
						lo[k] = std::min(lo[k], v);
						hi[k] = std::max(hi[k], v);
					}
				for(int k = 0; k < 2; k++){
					c[k] = (lo[k] + hi[k]) / 2;
					h[k] = (hi[k] - lo[k]) / 2;
				}
				h[2] = num(look.get("depth"), 1) / 2;
			} else if(sz.is_array()){
				for(unsigned k = 0; k < 3; k++)
					h[k] = std::fabs(num(sz.at(k), 1)) / 2;
			} else if(sz.is_number()){
				h[0] = h[1] = h[2] = std::fabs(num(sz, 0.4));
			}
			for(unsigned k = 0; k < 3 && off.is_array(); k++)
				c[k] += num(off.at(k), 0);
			const json::Value &rot = look.get("rotation");
			const bool round = !look.get("extent").is_undefined() ||
					!look.get("when").is_undefined() || (rot.is_array() &&
					(num(rot.at(0u), 0) || num(rot.at(1u), 0) || num(rot.at(2u), 0)));
			double z = w[2];
			if(round){
				z += std::sqrt(c[0] * c[0] + c[1] * c[1] + c[2] * c[2]) +
						std::sqrt(h[0] * h[0] + h[1] * h[1] + h[2] * h[2]) +
						(look.get("extent").is_undefined() ? 0 : 1e6);
			} else {
				q.apply(c);
				z += c[2];
				for(int k = 0; k < 3; k++){
					double a[3] = {0, 0, 0};
					a[k] = 1;
					q.apply(a);
					z += std::fabs(a[2]) * h[k];
				}
			}
			front = std::max(front, z);
			any = true;
		}
		return any && front < clip;
	}

	// [KIT_SIDE_SCENERY] (3) The entities a change left wholly in front of
	// the side view's clip: a line for the editor's notification and the
	// agent's answer ("": none)
	ss_ Module::side_clip_note(const sv_<std::pair<uint64_t, json::Value>> &change)
	{
		ss_ ids;
		double front = 0, clip = 0;
		size_t n = 0;
		std::map<ss_, double> clips;
		for(const auto &c : change){
			auto it = m_entities.find(c.first);
			double f, cl;
			if(it == m_entities.end() || !side_clipped(it->second, f, cl, &clips))
				continue;
			ids += (n ? ", " : "")+itos(c.first);
			if(!n++)
				front = f, clip = cl;
		}
		if(!n)
			return "";
		auto z = [](double v){
			return json::Value(std::round(v * 100) / 100).stringify();
		};
		// (a line the editor's notification shows whole at 1024 wide)
		return (n == 1 ? "Entity "+ids+" is" : "Entities "+ids+" are")+
				" wholly in front of the side view's clip (z "+z(clip)+(n == 1 ?
				"; it reaches "+z(front) : ss_())+"), never drawn: lower z is the "
				"foreground. Move "+(n == 1 ? "it" : "them")+" to z "+z(clip)+
				" or more, or raise side_clip";
	}

	// [KIT_AGENT_FEEDBACK_1117] 12: get_goal_warnings' level checks after
	// the goals' (publish asks about none): entities on a default name
	// (place's "<type> <id>"), scenes with no way in, and per type the
	// entities with no link out (in) where at least 3 of 4 of 4 or more of
	// that type have one; [KIT_SIDE_SCENERY] (3) scenery a side view clips.
	// simplified: a way in is any parameter or custom type's source naming
	// the scene, a listing or players joining there; whether that
	// teleport is ever reached is not followed
	void Module::level_warnings(json::Value &out)
	{
		auto ids = [](const sv_<uint64_t> &v){
			ss_ s;
			for(size_t i = 0; i < v.size() && i < 12; i++)
				s += (i ? ", " : "")+itos(v[i]);
			return s+(v.size() > 12 ? ", ..." : "");
		};
		sv_<uint64_t> unnamed;
		// type -> {with a link out, without}, {with one in, without}
		std::map<ss_, std::pair<sv_<uint64_t>, sv_<uint64_t>>> outs, ins;
		std::set<uint64_t> linked_to;
		std::set<ss_> named_to, mentioned;
		for(auto &x : m_entities){
			const Entity &e = x.second;
			if(!authored(e) || !e.kind.empty())
				continue;
			for(const Instance &in : e.comps){
				for(const Link &l : in.links)
					if(l.name.empty())
						linked_to.insert(l.to);
					else
						named_to.insert(l.name);
				for(json::Iterator it(in.params); it; ++it)
					if((*it).is_string() && !(*it).as_string().empty())
						mentioned.insert((*it).as_string());
			}
		}
		for(auto &x : m_entities){
			const Entity &e = x.second;
			if(!authored(e) || !e.kind.empty() || e.comps.empty())
				continue;
			if(e.name == e.comps[0].type+" "+itos(e.id))
				unnamed.push_back(e.id);
			const ss_ &t = e.comps[0].type;
			const bool in = linked_to.count(e.id) || named_to.count(e.name);
			(in ? ins[t].first : ins[t].second).push_back(e.id);
			bool o = false;
			for(const Instance &c : e.comps)
				o = o || !c.links.empty();
			(o ? outs[t].first : outs[t].second).push_back(e.id);
		}
		if(!unnamed.empty())
			out.append(itos(unnamed.size())+" entities still on a default name "
					"(type and id; rename names them): "+ids(unnamed));
		const json::Value tree = scene_tree(), listed = listed_scenes();
		std::set<ss_> ups, listed_names;
		for(unsigned i = 0; i < tree.size(); i++)
			ups.insert(jstr(tree.at(i), "up"));
		for(unsigned i = 0; i < listed.size(); i++)
			listed_names.insert(jstr(listed.at(i), "scene"));
		for(unsigned i = 0; i < tree.size(); i++){
			const ss_ s = jstr(tree.at(i), "name");
			bool in_source = false;
			for(auto &lt : m_local_types)
				in_source = in_source || jstr(lt.second, "source").find("\""+s+
						"\"") != ss_::npos;
			if(s == m_host.world_scene || ups.count(s) || listed_names.count(s) ||
					mentioned.count(s) || in_source)
				continue;
			out.append("scene "+s+": no way in (players join "+(
					m_host.world_scene.empty() ? ss_("elsewhere") :
					"in "+m_host.world_scene)+"; it is not listed by a "
					"kit/scene_info, and no parameter or custom type names it)");
		}
		auto few = [&](const char *what,
				const std::map<ss_, std::pair<sv_<uint64_t>, sv_<uint64_t>>> &m){
			for(auto &x : m){
				const size_t yes = x.second.first.size(), no = x.second.second.size();
				if(no && yes + no >= 4 && yes * 4 >= (yes + no) * 3)
					out.append(x.first+": "+itos(no)+" of "+itos(yes + no)+" have no "+
							what+" (the others do): "+ids(x.second.second));
			}
		};
		few("link out", outs);
		few("link in", ins);
		// [KIT_SIDE_SCENERY] (3) scenery a side view never draws
		std::map<ss_, double> clips;
		std::map<ss_, sv_<uint64_t>> clipped;
		for(auto &x : m_entities){
			double f, cl;
			ss_ sn;
			if(side_clipped(x.second, f, cl, &clips) && scene_of(x.second, &sn))
				clipped[sn].push_back(x.first);
		}
		for(auto &c : clipped)
			out.append("scene "+c.first+": "+itos(c.second.size())+" entities "
					"wholly in front of the side view's clip (z "+json::Value(
					std::round(clips[c.first] * 100) / 100).stringify()+": the "
					"plane less kit/controls' side_clip), never drawn; lower z is "
					"the foreground: "+ids(c.second));
		for(const ss_ &w : placeholder_warnings())
			out.append(w);
	}

	// [KIT_TEXT_PLACEHOLDER] The authored texts' {<word>:...} of a word Kit
	// has no meaning for: drawn as written, the word Kit's to give one later;
	// [KIT_LINK_DROPPED] a value linked into a text with no {value}.
	// At Play, in get_goal_warnings and (only: those) after an edit.
	// simplified: every string parameter read as a text, drawn or not
	sv_<ss_> Module::placeholder_warnings(const std::set<uint64_t> *only)
	{
		ss_ known;
		for(const char *k : TEXT_PLACEHOLDERS)
			known += ss_(known.empty() ? "" : ", ")+"{"+k+":...}";
		sv_<ss_> out;
		for(auto &x : m_entities){
			if(!authored(x.second) || (only && !only->count(x.first)))
				continue;
			for(const Instance &in : x.second.comps)
				for(json::Iterator it(in.params); it; ++it)
					if((*it).is_string())
						for(const ss_ &w : unknown_placeholders(
								(*it).as_string()))
							out.push_back("entity "+itos(x.first)+"'s "+in.type+
									" "+it.key()+": {"+w+":...} is no text "
									"placeholder of Kit's, shown as written ("
									"{<word>:...} is reserved; Kit has "+known+")");
		}
		// [KIT_LINK_DROPPED] a link into the value of a type that shows it
		// only in its text (an input value and a string param text: kit/
		// ui_text, kit/sign), its text with no {value...}: every value
		// dropped. Warned for an entity in `only` at either end of the link.
		// simplified: links by id; a to_name link is not followed
		std::map<uint64_t, std::set<uint64_t>> into;
		for(auto &x : m_entities)
			if(authored(x.second))
				for(const Instance &in : x.second.comps)
					for(const Link &l : in.links)
						if(l.input == "value" && l.name.empty())
							into[l.to].insert(x.first);
		for(auto &v : into){
			auto e = m_entities.find(v.first);
			bool asked = !only || only->count(v.first);
			for(uint64_t f : v.second)
				asked = asked || only->count(f);
			if(e == m_entities.end() || !authored(e->second) || !asked)
				continue;
			for(const Instance &in : e->second.comps){
				auto t = m_types.find(in.type);
				if(t == m_types.end() || !t->second.inputs.count("value") ||
						jstr(t->second.decl.get("params").get("text"), "type") !=
						"string" || jstr(in.params, "text").find("{value") !=
						ss_::npos)
					continue;
				ss_ from;
				for(uint64_t f : v.second)
					from += (from.empty() ? "" : ", ")+itos(f);
				out.push_back("entity "+itos(v.first)+" takes value, but its "
						"text has no {value} ("+in.type+", linked from "+from+
						"): every value is dropped; put {value} in its text");
				break;
			}
		}
		return out;
	}

	// [MCP_NEW_TOOLS] get_guide's topic "tools": the agent's tools/list as it
	// is now, a line each: its arguments (?: may be left out) and its
	// description's first sentence; one: that one whole
	ss_ Module::agent_tools_text(size_t peer, const ss_ &one, bool &failed)
	{
		json::Value list = json::array();
		if(const Agent *ag = agent_of(peer)){
			accounts::Interface::AgentToken at;
			at.name = ag->account;
			at.scope = ag->scope;
			m_mcp.list(at, list);
		}
		ss_ s = "The tools you may call now. One not in your own list: batch "
				"{\"ops\": [{\"tool\": \"<name>\", \"args\": {...}}]}. topic tools "
				"with tool <name>: its whole description and arguments.\n";
		for(unsigned i = 0; i < list.size(); i++){
			const json::Value t = list.at(i);
			const ss_ name = jstr(t, "name"), about = jstr(t, "description");
			const json::Value schema = t.get("inputSchema");
			if(name == one)
				return name+": "+about+"\nArguments: "+schema.stringify();
			std::set<ss_> need;
			const json::Value &req = schema.get("required");
			for(unsigned k = 0; k < req.size(); k++)
				need.insert(req.at(k).as_string());
			ss_ args;
			for(json::Iterator it(schema.get("properties")); it; ++it){
				const json::Value v = *it;
				ss_ type = jstr(v, "type", "any");
				const json::Value &en = v.get("enum");
				for(unsigned k = 0; k < en.size(); k++)
					type = (k ? type+"|" : ss_())+en.at(k).as_string();
				args += (args.empty() ? "" : ", ")+ss_(it.key())+
						(need.count(it.key()) ? ": " : "?: ")+type;
			}
			s += "- "+name+"("+args+"): "+cut_utf8(about.substr(0,
					about.find(". ")), 300)+"\n";
		}
		if(one.empty())
			return s;
		failed = true;
		return "no tool \""+one.substr(0, 64)+"\" that you may call (topic tools "
				"without tool lists them)";
	}

	// The guide: how a composition is built and run, then the palette's
	// types by group; full (get_guide) with each one's what, inputs, outputs
	// and params' names, else (initialize's instructions, which Claude Code
	// cuts at 4096 characters) their names only, cut to fit
	// ---- [KIT_AGENT_NEXT_1] 2: the agent's sandbox. draft: its peer into a
	// draft of its own (make_draft(), the editor's Draft), where its edits,
	// start and stop (draft_again()), get_view (the server's camera follows
	// its session) and playtest go. The draft ends on leave_draft and as the
	// agent leaves (agent_idle_us() without a call, its token revoked:
	// drop_agent()), never for want of a connection: its peer is the
	// server's own and in the session as long as it is (the sweep's "nobody
	// in it" never holds). Its builder's Draft takes them into it
	// (make_draft()); their Leave draft takes them back alone.

	// The agent's peer into session `to` (0: the default) at once: no client
	// places it (the app's change_scene knows its own peers only), so its
	// Peer is made there as agent_peer() made it, in the scene of the same
	// name (else the World's), its tools on. At the top
	void Module::agent_move(size_t peer, uint64_t to)
	{
		const uint64_t from = session_of_peer(peer);
		if(from == to || (to && !m_sessions.count(to)))
			return;
		ss_ name, account, scene;
		{
			SessionScope sc(*this, from);
			auto pi = m_peers.find(peer);
			if(pi == m_peers.end())
				return;
			name = pi->second.name;
			account = pi->second.account;
			scene = pi->second.scene;
			leave_round(peer, false);
		}
		if(to)
			m_peer_session[peer] = to;
		else
			m_peer_session.erase(peer);
		SessionScope sc(*this, to);
		if(!m_host.scenes.count(scene))
			scene = !m_host.world_scene.empty() || m_host.scenes.empty() ?
					m_host.world_scene : m_host.scenes.begin()->first;
		Peer &p = m_peers[peer];
		p.name = name;
		p.account = account;
		p.scene = scene;
		if(can_edit_u(peer))
			tools(p, peer, true);
		send_builders();
		log_i(MODULE, "%s from session %s to session %s (scene %s)", cs(name),
				cs(itos(from)), cs(itos(to)), cs(scene));
	}

	// draft and leave_draft, at the top
	ss_ Module::agent_draft(bool make, size_t peer, bool &failed)
	{
		failed = true;
		const uint64_t sid = session_of_peer(peer);
		if(make){
			if(sid)
				return "Refused: you are "+session_where(sid)+" already "
						"(leave_draft first)";
			json::Value e = json::object();
			e.set("op", "draft");
			ss_ refused, warnings;
			if(!agent_edit(peer, e, refused, warnings))
				return "Refused: "+refused;
			const uint64_t id = session_of_peer(peer);
			if(!id)
				return "Refused: no draft was made";
			failed = false;
			return "In your draft (session "+itos(id)+"): a copy of the game's "
					"start, running, yours alone; the main round goes on as it "
					"is. diff says what you changed, publish puts it into the "
					"start, leave_draft drops it"+warnings;
		}
		if(!m_sessions.count(sid))
			return "Refused: not in a draft";
		const Agent *ag = agent_of(peer);
		const ss_ by = m_sessions[sid]->by;
		if(ag && by == ag->account+"'s agent")
			end_session(sid, by);
		else
			agent_move(peer, 0);
		failed = false;
		return "Back in the main round: your draft ended, what publish did not "
				"take gone with it";
	}

	// publish: the editor's Publish, refused with goal warnings unless
	// anyway (its dialog's "Publish anyway"). In the draft
	ss_ Module::agent_publish(size_t peer, const json::Value &a, bool &failed)
	{
		failed = true;
		GameSession *gs = active_session();
		if(!gs || !gs->draft || gs->bench)
			return "Refused: not in a draft (draft makes one)";
		const json::Value gw = agent_goals(), tc = type_clashes(*gs);
		ss_ over;
		for(unsigned i = 0; i < tc.size(); i++)
			over += (i ? ", " : "")+tc.at(i).as_string();
		if((gw.size() || tc.size()) && !a.get("anyway").is_true())
			return "Refused: "+(tc.size() ? "changed in the game too since your "
					"draft changed it: "+over+"; anyway: true puts the draft's "
					"over it" : ss_())+(tc.size() && gw.size() ? " and publishes "
					"with " : "")+(gw.size() ? itos(gw.size())+" goal warnings, "
					"which the editor's Publish asks about"+(tc.size() ? "" :
					" (anyway: true publishes with them)")+": "+gw.stringify() :
					ss_());
		size_t cells = 0;
		for(auto &s : m_marks)
			cells += s.second.size();
		const size_t ents = gs->touched.size(), types = type_changes(*gs).size();
		json::Value e = json::object();
		e.set("op", "publish");
		e.set("anyway", a.get("anyway").is_true());
		ss_ refused, warnings;
		if(!agent_edit(peer, e, refused, warnings))
			return "Refused: "+refused+warnings;
		failed = false;
		return "Published into the game's start: "+itos(ents)+" entities, "+
				itos(cells)+" voxel cells"+(types ? ", "+itos(types)+" custom "
				"types" : ss_())+" (one edit; undo in the main round takes the "
				"entities"+(types ? " and types" : "")+" back); your draft goes "
				"on"+(tc.size() ? "; over the game's own since: "+over : ss_())+
				(gw.size() ? "; with "+itos(gw.size())+" goal warnings" :
				ss_())+warnings;
	}

	// A draft's round from its start again (its start and stop; a playtest's
	// before and after), entered: what play made gone and what it removed
	// back (end_round_entities()), each component at its start and its
	// on_start run, as the draft began; its edits kept.
	// simplified: the cells play wrote stay (a draft's play and edits write
	// one World); leave_draft and draft again is the clean start
	void Module::draft_again()
	{
		rise_from(nullptr); // [KIT_TABLE_IN_WORLD]
		m_queue.clear();
		end_round_entities();
		m_discarded.clear();
		m_drives.clear();
		m_play_params.clear();
		m_player_params.clear(); // [KIT_PLAYER_PARAMS]
		m_bot_seats.clear();
		for(auto &pe : m_entities)
			for(size_t i = 0; i < pe.second.comps.size(); i++){
				to_start(pe.second, i);
				Run r;
				r.entity = pe.first;
				r.comp = i;
				r.handler = "on_start";
				queue_run(r);
			}
		if(GameSession *gs = active_session())
			gs->bots = 0;
		m_runtime_dirty = true;
		settle_bodies();
		own_voxels();
		pick_provider();
		log_i(MODULE, "Draft %s: its round from its start again",
				cs(itos(m_active)));
	}

	#include "kit/kit_agents_checkpoints.h"

}
// vim: set noet ts=4 sw=4:
