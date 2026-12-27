	// [KIT_AI_COPY_GUIDE] What a type's file is, in one place: the texts of the
	// agents' put_type and get_guide, and of the guide the editor copies for
	// an AI chat that has no tools (type_guide()). Part of kit_agents.cpp

	// put_type's description is these: its head, TYPE_FILE_TEXT, TYPE_STEP_TEXT,
	// TYPE_CLIENT_TEXT, its tail
	static const ss_ PUT_TYPE_HEAD =
		"Puts a custom type of this game, "
		"local/<name> (any builder may edit any; one undo), loaded at "
		"once, Running or not; it is the game's, so not in a draft "
		"(leave_draft first). On an error (syntax, load) the answer is "
		"the error and the version before runs on. Once taken, the "
		"entities of the type keep their params and state and run its "
		"new handlers; a movement's bodies step with its new step. ";

	// The server part: the file's table, its handlers and c
	static const ss_ TYPE_FILE_TEXT =
		"source: Lua 5.1 run in Kit's box (base, string, table, math; no "
		"os, io, require, pcall or loadstring), returning a table: "
		"version = n (raise it to migrate placed ones: migrate(params, "
		"from)); about = {what, group = \"Logic\" (or World, Building, "
		"Game, Players, Vehicles, Items, UI), inputs = {name = \"what it "
		"does\"}, outputs = {...}, params = {name = \"what it is, one "
		"line\"} (the inspector's tooltip)}; params = {name = {type = "
		"\"number\"|\"string\"|\"bool\"|\"voxel\"|\"entity\"|\"position\", "
		"default, min, max, choices = {...}}}; state = {name = {default "
		"= v, shared = true (sent to the clients), per_player = true (with "
		"default = {}, not shared: {[by] = value}, each client sent its "
		"own, nil in a client part until that player has a value; write "
		"c.state.<key>[by] = value), neither of the two (the server's alone: "
		"a secret), secret = true (no agent is told it either), kept = "
		"true (not with per_player; play never resets it: Play, Stop, rounds and restarts keep it, only "
		"clear_kept clears it, or one key of it; a game's best times by "
		"c:name(by))}}, a value a number, string, bool or table (number "
		"keys with gaps come back as text: use tostring(n)) "
		"(one changed in place is written too); "
		"linked_in = true: c.linked_in = {input = {id...}}, the entities "
		"linking to it, which it reaches (c:send); inputs = {name = "
		"\"none\"|\"number\"|\"string\"|\"bool\"|\"entity\"|\"position\"|\"any\"}, "
		"outputs likewise; usable = true (players use it: on_use); "
		"component = true (no place of its own: it goes beside another on an "
		"entity, as a game's rules beside kit/table); hud = \"<shared state "
		"key>\" (not a per_player one; that text at the top "
		"right of every player's screen); "
		"reads_players = true (c.players, nil without it), reads_teams = "
		"true (c.teams), "
		"reads_children = true (c.children: its entity's children, {{id, "
		"types = {[type] = true}}...}); "
		"single = true (one on the app root and one a scene at most: "
		"a second's place there refused); no other field or function (a helper goes in a local), no kit_ "
		"param or state name (Kit's); look "
		"= {shape = \"box\"|\"sphere\", size = n (half its "
		"side) or {x, y, z} (its sides; centred on its place), color = "
		"\"#rrggbb\", solid = true, text = \"<shared state key>\"}; zone "
		"= \"<a position param>\" (a box of cells from its place) or "
		"\"look\" (the entity's own look as drawn and turned: a "
		"kit/polygon's outline over its depth, a part's box; a spike "
		"hazard: component = true, zone = \"look\" on the polygon), "
		"on_enter(c, by) and on_leave(c, by) as a body enters and leaves "
		"it. Handlers: on_start(c) (the round starts or it is placed "
		"Running), on_input(c, input, value, by), on_use(c, by), "
		"on_timer(c, name, player) (player: \"player:<id>\" when "
		"c:after(s, name, {player = by}) set it, else nil), "
		"on_report(c, by, value) (its client part's kit.report: a "
		"player's word, check it), "
		"on_params(c, changed), on_remove(c); beside a kit/board, its "
		"rules (below). c: "
		"c.id (its entity's), c.pos, c.params, c.state (read and write; a "
		"round's start puts back every default but kept's), "
		"c:send(id, input, value, by) (an input of an entity it reaches: its "
		"own, c.linked_in's, c.children's), "
		"c:params_of(type) (the params of the same entity's component of "
		"that type, a copy read at use, so always current; nil: none; "
		"c:params_of(\"kit/polygon\").points), c:emit(output, value), "
		"c:after(seconds, name, {player = by}) (then on_timer; one a name "
		"and player), c:sound(name, {everywhere = true, to = by}) (to: that "
		"player alone hears it), c:vibrate(by, ms) (their phone, 400 at most "
		"or {on, off, on}; Android's Chrome only, so never the only sign), "
		"c:log(...) (get_log), "
		"c:name(by), c:teleport({x, y, z}) (who set the run off). by: who "
		"set it off, \"player:<id>\", \"bot:<id>\" or \"app\" (nobody). ";

	// [KIT_PIECE_RULES] put_type's, get_guide's and the AI chat's
	static const ss_ TYPE_BOARD_TEXT =
		"A board game's rules: component = true, on the kit/board's "
		"entity, added after the board. spots_for(c, piece, by) -> the "
		"spots it may go to, {\"3,4\"...} ({}: none; nil: no opinion; "
		"one not in the list is refused; asked of every piece there but "
		"those on taken_to, a top card and one won too: check "
		"piece.seat, piece.spot, piece.x; where one piece alone may go "
		"anywhere it is picked "
		"by itself; a bot's move and the one at a timeout are the "
		"board's own, a random one of these) and/or may_move(c, m, by) "
		"-> false, \"why\" (m = {piece, does = "
		"\"move\"|\"flip\"|\"rotate\"|\"roll\", from, to}); they only answer "
		"(no state set, no act). What was done comes as inputs, with "
		"no links: inputs = {moved = \"any\", taken = \"any\", flipped = "
		"\"any\", rotated = \"any\", rolled = \"any\", dealt = \"any\", "
		"shuffled = \"string\", stuck = \"string\", turn = \"string\"} "
		"(those needed), by who did it, the value {piece = its id, "
		"kind, from, to (spots), x, y, from_x, from_y, seat} (rolled: "
		"{spot, faces = {\"3\", \"5\"}}; dealt: {from, to, n = the most "
		"one got}; shuffled: the spot); onto another's cell: taken "
		"(that one), then moved; stuck: the turn's player (its value) "
		"has no move, nor dice it may roll. Dice: may_move refuses a "
		"second roll (keep it in your state); a button's link to "
		"kit/board's roll or deal does not ask it, so link it to an "
		"input of yours that calls b:roll. c.board, b, in every "
		"handler: b.pieces (all in play), b:piece(id or spot), b:at(x, "
		"y) (nil: empty), b:all(spot) (from the bottom up): {id, kind "
		"(its key), name (its entity's), side (its seat), spot, x, y "
		"(1, 1 the near left cell, seat 1's side; nil not on a cell), "
		"seat, rot, face (rank and suit too; nil in a question from "
		"one who may not see it), up, mark}; b:spot(x, y) -> its name, "
		"nil off the board; b:near(spot), b:lines(dir), b:spots(); "
		"b:hand(by), a spot, b:seat(by) (0: watching), b:name(seat), "
		"b.seats (how many), b.stock[spot] (left in a supply); "
		"b:move(piece, spot), b:take(piece), b:add(kind, spot), "
		"b:flip(piece) (into its kind's flips_to, a man a king), "
		"b:rotate(piece), b:shuffle(spot), b:deal(from, to, n), "
		"b:roll(spot) -> {\"3\", \"5\"}, not told back to this type. "
		"b:mark(piece, or a spot's name, \"#rrggbb\") lights it for all "
		"(nil: no more); b:label(seat, \"12 points\") by their own board, "
		"with no each_seat by their hand (60 bytes). A face is drawn as "
		"its word, a card's as a playing "
		"card's, or by this type's client part: draw_face(e, face, "
		"node, kind's name, mark: any word b:mark gave it), with "
		"kit.shapes and kit.text on node. Turns (a kit/table there): "
		"kit/board's who \"turn\"; its turn_ends \"move\", or \"done\" where "
		"a turn may have more moves (a second jump): the rules end "
		"each by c:send(c.id, \"done\", nil, by). One may run out in "
		"mid-jump: clear your own state on turn; the limit runs on in "
		"a pause of your own, so clear a trick on the next turn, "
		"kit/table's settle the pause. All at once (mode all), each "
		"unseen till all are done: kit/board's hide_moves (but for a "
		"spot of nobody's); score and mark on all_done; its take_back "
		"lets one who is done change their mind while others are not (a "
		"tap on their piece; your input moved_back: undo there what "
		"you did on moved); confirm asks for a second tap (your input "
		"laid tells of a piece laid and not confirmed, unlaid that it "
		"is back, moved that it is confirmed: a laid one is on its new "
		"spot in b:at and b:lines, tentative, its old one `from`; "
		"b:laid(by) is it; on laid c:sound(name, {to = by}) and "
		"b:mark(piece or spot, \"#404040\", by), b:label(seat, text, "
		"by) show that player alone what the move would do, and go by "
		"themselves), "
		"confirm_after gives it for them so many seconds after their "
		"last tap (they see the time run at the piece), "
		"confirm_beside also lets a tap beside the board confirm, "
		"dots false leaves the places it can go to unmarked, "
		"on_timeout \"laid\" makes no random move for one who "
		"laid nothing. A bot: "
		"place_prefab kit/bot, kit/table's "
		"bots on (no chairs). The game's end: c:send(c.id, \"stop\", "
		"\"over\"). A table with a board and two chairs to start from in "
		"a world: place_prefab kit/board_table.";

	// A movement
	static const ss_ TYPE_STEP_TEXT =
		"A movement (a seat's: seat = true, usable = true; or "
		"kit/controls' movement): movement = {body = {r = 0.45, h = 1.7, "
		"eye = 1.55}, camera = \"chase\"} and step = function(s, i, dt, "
		"w, p): s its state (s.pos {x, y, z} the feet, s.vel, kept "
		"between steps; s.vars what a component's c:body_var(by, key, "
		"value) set on the body: a number, boolean or short string, 16 "
		"keys, read only, the server's on both sides: a step reacts to "
		"the run's state, such as an open finish; set {public = true} "
		"also in every client's draw, other players' too), i the input "
		"(i.f, i.r forward and right -1...1, i.jump 1 when held, i.yaw "
		"degrees, i.out_of_play true while out of play: dead waiting, a "
		"kit/lobby's lobby or result, i.speed c:speed's factor: 1, 0 "
		"frozen), w the world (w:move({x, y, z, r, "
		"h}, dx, dy, dz, step_up) -> mx, my, mz, hits; w.sin, w.cos, "
		"w.sqrt, w.PI; Kit API 1's methods: w:cell, walk, move, ray, "
		"down, under, contacts, circle, segment, unbury, the rest "
		"internal: move.lua's head), p its params; it runs on the "
		"server and on each "
		"client (get_type kit/ball). [KIT_PLANE] The side view's: "
		"w:circle(x, y, r) -> {{depth, nx, ny, info}...}, w:segment(x0, "
		"y0, x1, y1) -> t, nx, ny, info (info.surface, info.friction: a "
		"voxel's, a kit/polygon's surface and friction params; "
		"\"spikes\" a step reacts to itself). [KIT_TOP_DOWN] With "
		"kit/controls' plane horizontal (w.horizontal; w.plane the y of "
		"the spawn's cell, the feet held at w.plane - 0.5, no speed up) "
		"their x, y are the world's x and z, nx, ny the normal's x and "
		"z; a kit/polygon lying flat (pitch 90) is walls there, "
		"w:under(x, y, z) -> info a floor polygon's (floor on, collision "
		"off) over its area. [KIT_TOP_DOWN] (8) movement.bodies = true "
		"there: w:circle meets the other players' bodies in the scene "
		"(in play, not seated) as circles of their body's r, info.body "
		"their by, info.vel {vx, vz}; the step pushes its own body out "
		"(the server's place is the answer, a client predicting against "
		"the others' last known places), each only where its feet's "
		"height and body h span the circle's slice; none without it. "
		"movement.own_height = true there: no height held, the step's "
		"own (s.pos[2], s.vel[2]: a car's jumps on w:down's floor), its "
		"w:circle asked at its own y (the last argument). Its file's "
		"math is w's on both sides (floor, ceil, sqrt, abs, fmod, min, "
		"max, sin, cos, atan, atan2; no random). s.events = {\"name\" | "
		"{\"name\", value}...} set in a step: outputs of its component "
		"on the app root (declare them), as by the player; s.pose = "
		"{n...} (16): what the other clients draw by (movement.pose = "
		"{\"a\", \"dir\"...} names the slots: s.pose.a written and "
		"read by name or index). A put (a teleport, a respawn) starts s "
		"afresh. s.spheres = {{x, y, "
		"z, r}...} (8; from s.pos along the world's axes, within 16, r "
		"0.01 to 8): the body's shape the zones meet (a bike's wheels "
		"and head; get_state's and play_input's shape); none: "
		"movement.zone = \"box\" its body box (kit/walker's), else its "
		"point. A step of more than 200000 Lua instructions is too slow: "
		"a put with such a step is refused (the version before runs on); "
		"in play, the body is throttled (stepped less often, logged). "
		"movement.raw_keys = true: the side "
		"camera's keys as they are (f, r); touch = \"drive\" (Gas, "
		"Brake, the stick's r), touch_buttons = {{\"Turn\", \"jump\"}} "
		"(above Brake; a third \"low\": under Gas), touch_axes "
		"(experimental) = "
		"{{\"Left\", \"r\", -1}, {\"Right\", \"r\", 1}} (a stack at the "
		"lower left, each holding f or r at that value); help = "
		"{{\"{key:forward}/{key:back}\", \"gas, brake\", \"f\"}...} and "
		"touch_help alike: the help line in play (keys, what, the input "
		"f, r, jump or down), each item gone once its input is used. ";

	// A client part in short
	static const ss_ TYPE_CLIENT_TEXT =
		"client: an optional client part the clients run (sandboxed): a "
		"table of on_add(e) (e.state is filled, but for a per_player state "
		"until this player has a value: read e:shown(\"x\") or <its "
		"default>), on_state(e, key), "
		"on_update(e, dt) "
		"(return false while nothing it draws moves, or the seconds to "
		"the next frame it wants: a still board then costs a phone no "
		"frames; nothing returned: each frame), "
		"on_remove(e), on_click(e, hit) (a click or tap on the board it "
		"draws: hit.at {x, y, z} in e.node's frame; true: taken), "
		"on_press(e, hit), on_drag(e, hit), on_release(e, hit) (a piece "
		"dragged, a swipe: get_guide), "
		"on_enter(e) and on_leave(e) (this client's own "
		"predicted body in its zone, tested on the client in the "
		"server's shapes, before the server's on_enter: "
		"e:predict(\"taken\", true, 1) a gem gone at once), "
		"on_input(e, input) (this client's player pressed a kit/ui_button "
		"linked to that input, before the server's on_input: e:predict); "
		"e.state, "
		"e.node, e:shown(key) (a state as this client has it, its own of a "
		"per_player one), e:frame_box({x0, y0, z0, x1, y1, z1}) (what a "
		"kit/controls frame of it fits), e:view_area() (what the camera "
		"shows of e.node's plane), e:log(text); kit = "
		"require(\"buildat/module/kit\"): kit.report(value) to on_report, "
		"kit.shapes(node, list) flat shapes and kit.text(node, str, "
		"opts) drawn on a node made under e.node, kit.shared one "
		"table every client part on that client shares (keys: your "
		"type's name); no node:GetScene(), no globals set in a handler; "
		"a handler that errs is off for that entity on that client, its "
		"first failure in get_log (get_guide: all a client part "
		"reaches)";

	static const ss_ PUT_TYPE_TAIL =
		"; a movement's draw(s, node, yaw, p) draws each player's "
		"body (node at its feet, made anew when the part is put again; s "
		"its state; another's {pos, pose, vars: the public ones}; yaw "
		"the own body's as drawn between its steps, degrees; p the "
		"params, so no size is copied from the step; scenery is "
		"kit/parallax's, not a client part's; kit.shake(a), "
		"kit.effect{at, ...}, kit.mark{at, yaw, size, color} and "
		"kit.material(hex, {unlit, texture}) from any of them: get_guide); with client left out, the type's "
		"client part stays as it is; \"\" takes it away. A few lines "
		"changed: edit_type.";

	// get_guide's: a table's rules
	static const ss_ TYPE_TABLE_TEXT =
		"Board and card games: kit/table keeps seats and turns (mode "
		"all: everyone acts each round; order: a turn each; free: "
		"every seat plays its rounds at its own pace, or your rules "
		"pick who acts by c:send(c.id, \"act\", ...): a by, a list, "
		"\"all\", nil for nobody, or {who =, except = a by, limit = "
		"seconds}, for an auction or an answer to a move, all_done as "
		"they are done; to pick from the start, do it on began; param "
		"order: seated by join, random or name), its children the seat entities "
		"(seat_type: only those with a component of that type, so a "
		"deck or dice under it are no seats); your rules type goes on "
		"the table's entity (add_component): it gets the table's "
		"outputs as its own inputs, no links (began {{by, name, seat, "
		"entity}...}, round n, turn by, all_done, timeout by: make "
		"that seat's move (a kit/board makes its own; param away: a "
		"player who is away is timed out so, skip: skipped by comes "
		"instead, no move, or wait: the game waits for them), ended \"over\" or \"stopped\"; act on "
		"turn's and timeout's value, as they are by \"app\" for a "
		"seat whose player is not here), sends c:send(c.id, \"done\", "
		"nil, by) when a player's move is made, next (a seated by: "
		"the next turn theirs, a trick's winner leading) and stop "
		"\"over\" when the game is won, and its client part reads "
		"e.state.seats ({by, name, seat, state: acting, waiting, done, "
		"away, gone, watching}), phase, round and turn. Link the "
		"table's outputs by id (a name link is dropped: they are by "
		"\"app\"): its frame to kit/controls' frame for each player's "
		"camera on their seat (follow own) or everyone's on the acting "
		"one (turn); a button's pressed to its start; its param "
		"new_game: a small New game button of its own for each seated "
		"player; ready: between games a Ready button each and Start for "
		"the ready, who alone play (ready_buttons false: draw your own, "
		"by the inputs ready, unready and start, e.state.ready the bys); "
		"start with a list of bys as its value seats those alone. "
		"The others' boards small (a kit/board's each_seat does it itself): a "
		"kit/ui_view (bottom_right) with target the table's entity (its "
		"input target: the sender's own). Tables in a world one "
		"walks in (first_person, chase), several at once: the table's "
		"param who \"chairs\", order \"chair\" and a kit/seat on each "
		"child to sit on (at the floor, facing +z of its yaw to the "
		"table; its own frame param for a view of that seat's board; "
		"pitch 30 under a low ceiling, else the view is over it): "
		"using a chair joins that table alone, its view and cursor on "
		"it, F or Exit gets up (left; sitting down again is back). The "
		"same prefab is a whole game with kit/controls' body false "
		"and frame linked. A kit/seat under no table, on nothing "
		"that moves, is a bench.";

	// get_guide's: c.players and a per_player state
	static const ss_ TYPE_PLAYERS_TEXT =
		"c.players (nil without reads_players = true), {{id, by, name, "
		"label (what to show: a bot's name without its id), here (false: "
		"left), alive, pos, scene, away}...}, lists every scene's "
		"players, each p.scene theirs and p.away true outside the "
		"component's own scene: a scene's run or HUD keeps to those not p.away. "
		"State per_player = true is a table by `by` (\"player:<id>\"): "
		"for by, v in pairs(c.state.<key>) lists it, c.state.<key>[by] = "
		"nil clears one; a body's entry is dropped when the body goes "
		"(play_leave, a guest leaving, a bot removed).";

	// get_guide's: a client part in full
	static const ss_ TYPE_CLIENT_PART_TEXT =
		"A type's client part (put_type's client) runs on each client, "
		"in its sandbox. Its handlers get e: e.id, e.node (its "
		"replicated node: children and components of your own under "
		"it), e.state (the shared state), e:shown(key) (as drawn: a "
		"per_player state this player's own), e:predict(key, v, secs) "
		"(shown so at once, a per_player state too, till the server's "
		"value changes or secs, 1, pass; no on_state for it nor for its "
		"end: draw again yourself), "
		"e.mine, e.you, e:near(d), e:log(text) (that client's own log, "
		"not get_log), e:frame_box and e:view_area (a board's framing, "
		"below). local kit = require(\"buildat/module/kit\") has "
		"19 names: shared, pointed, use, body_state, body_pos, seated, "
		"shake, effect, mark, clear_marks, ui_keys, press_action, "
		"key_down, key_name, key_text, material, report, shapes and "
		"text (any other is nil; "
		"kit.internal, the whole client module, is outside Kit API 1 "
		"and may change in any release). "
		"kit.shared is one table all client parts on that client share "
		"(by convention keyed by your type's name; a part's reload, a "
		"scene switch, Play and Stop keep it; clear your keys in "
		"on_remove), kit.body_state() is this client's predicted body. "
		// [RACER_FEEL] (2), (3)
		"From a handler or a movement's draw(s, node, yaw, p), on that client "
		"alone, at once: kit.shake(amount) shakes the camera (0 to 5, "
		"decaying at kit/controls' shake_decay; a crash felt the frame "
		"it is predicted); kit.effect{at = {x, y, z}, count, ...} a "
		"burst of c:effect's particles (its particle fields, clamped "
		"the same; keep a description fixed, vary at, dir and count; "
		"64 bursts live and 240 a second from all parts, the rest "
		"dropped: a stream is a small count every 0.1 s, ttl under 1 s); "
		"kit.mark{at = {x, y, z}, yaw, size, color, alpha} a flat quad on the "
		"ground (a tyre's mark: size {across, along} m, yaw as s.yaw, "
		"0.02 m above y; the newest 1024 kept, shown within 0.1 s; ~60 "
		"us each: one a wheel every metre or so, not every frame), "
		"kit.clear_marks() takes them away. "
		// [KIT_REPORT] [KIT_PART_FLAT]
		"A board the part draws: kit.shapes(node, list[, {lit = true}]) "
		"makes a node of yours one flat drawable (each call replaces it), "
		"in its frame: {pts = {{x, z}...}} a convex polygon, {at = {x, z}, "
		"r, sides = 6, angle = 0} a regular one, {tris = {{x, z}...}} "
		"triangles, each with y and color \"#rrggbb\", unlit (as given "
		"under any lighting), two-sided; "
		"kit.text(node, str, {at = {x, y, z}, size (m), color, align, "
		"valign (center), face = \"up\" (flat, its top towards +z)|"
		"\"camera\"}) a new text node under it, "
		"returned (its :Remove() before the text is drawn again). Draw on "
		"e.node, or on a node of yours, e.node:CreateChild(\"board\"). "
		"on_click(e, hit): a click or tap in play that no usable entity "
		"or nearer voxel takes, hit.at where it meets the plane through "
		"e.node square to its up, in e.node's frame (a turned board too); "
		"return true to take it. Walking, a click is at the crosshair; a board "
		"all look down on, no body walking: a kit/controls beside it with "
		"camera top_down, angle 90, body false and its param frame the "
		"board's entity. A player's own number (a per_player state) is "
		"drawn by the part, not by hud. Dragging (a piece, a swipe): "
		"on_press(e, hit), the button or finger going down, asked before "
		"on_click by the same rules; return true and the part has the "
		"pointer till it lifts, the camera still: on_drag(e, hit) as it "
		"moves, once past a tap's 8 pixels, on_release(e, hit) at the "
		"end, with hit.from (where it began, as hit.at), hit.secs (since "
		"then), hit.moved (false: a tap) and hit.cancelled (a second "
		"finger, a menu, the round stopping: put the piece back). A press "
		"it takes is no on_click; one it does not is, as without "
		"on_press. hit.at goes on past the board's edge. A swipe: "
		"hit.moved and hit.secs under 0.3 or so. Report at on_release, "
		"not each on_drag. A type's use_when = \"<state>\": while that "
		"state is false (a per_player one: that player's own) a click "
		"goes through its entity. "
		"kit.report(value) from a handler (a "
		"number, string, bool or table, 1 KB of JSON at most) runs the "
		"server type's on_report(c, by, value): by the sender, a player "
		"of the running round (a lobby's too); within their actions' 20 "
		"a second (a burst of 40, shared with uses), the rest dropped. "
		"The value is a player's: check it as input (a handler past its "
		"budget on it is disabled for everyone). The shapes' material "
		"is shared. A board game needs no cell entities and no raw "
		"packets. "
		// [KIT_STILL_FRAMES]
		"on_update(e, dt) returns when it wants its next frame: false, "
		"nothing it draws moves; a number, in so many seconds (a blink, "
		"a count's tenth); nothing, each frame. Where no body walks "
		"(kit/controls' body = false, a full screen, Ended) a client "
		"draws only when something changes (input, a state, a handler of "
		"the part, anything moving), so a board's part returns false "
		"once its tween is done, or a phone draws the same picture 60 "
		"times a second. After a still stretch dt is a frame's: count "
		"time by buildat.get_time_us(). A movement's draw answers alike. "
		// [KIT_PART_FRAME]
		"A board laid out by the screen's shape sets the box "
		"kit/controls' frame fits for it: e:frame_box({x0, y0, z0, x1, "
		"y1, z1}) in e.node's frame (nil: its look or drawing again; "
		"frame_margin still added), from magic.ui.root's width / height "
		"as that changes: local hx = hz * width / height, box {-hx, 0, "
		"-hz, hx, 0, hz}; on_add forgets the last ratio (e.ratio = nil): "
		"put_type again takes the box away, e's own fields stay. "
		"e:view_area() is what the camera shows now of "
		"e.node's plane y = 0 (x0, z0, x1, z1 and the four corners "
		"[1]...[4] as {x, z}; nil: the plane not across the view), "
		"e:view_area(true) the part the HUD leaves: read it, do not size "
		"the box by it. "
		"Urho3D: require(\"buildat/extension/urho3d\"), the sandbox's "
		"classes; change only what you made under e.node, never Kit's "
		"own nodes. Refused: node:GetScene(), a global set in a handler "
		"(locals of the part's file, fields on e or kit.shared instead). "
		"A handler that errs is switched off "
		"for that part on that entity on that client; its first failure "
		"there is in the entity's get_log and the builders' Log (\"the "
		"client part of <type>: <handler> failed on <player>'s client: "
		"<error>\"; before your body plays, the server's camera's: "
		"\"failed on the server's camera\").";

	// A type's line in a guide: what it is, its inputs, outputs and params
	ss_ Module::type_line(const ss_ &t)
	{
		auto ports = [](const sm_<ss_, ss_> &typed){
			ss_ r;
			for(auto &x : typed)
				r += (r.empty() ? "" : ", ")+x.first+(x.second != "none" ?
						" ("+x.second+")" : ss_());
			return r;
		};
		const Type &ty = m_types[t];
		ss_ params;
		const json::Value &ps = ty.decl.get("params");
		for(json::Iterator it(ps); ps.is_object() && it; ++it)
			params += (params.empty() ? "" : ", ")+it.key();
		ss_ s = "- "+t+(addable(t) ? " (addable)" : "")+
				(m_local_types.count(t) ? " (custom)" : "")+
				// [KIT_API_1] (item 10)
				(ty.decl.get("experimental").is_true() ?
				" (experimental)" : "")+": "+
				jstr(ty.decl.get("about"), "what");
		for(auto &k : {std::make_pair(" In: ", ports(ty.in_types)),
				std::make_pair(" Out: ", ports(ty.out_types)),
				std::make_pair(" Params: ", params)})
			if(!k.second.empty())
				s += k.first+k.second+".";
		return s+"\n";
	}

	// The editor's guide for an AI chat with no tools ("kit:type"'s op
	// guide): text, what a type is and how to answer; game, this game's types
	// and things. The client adds an example, the file open, the last error
	// and the wish (editor.lua's NT.ai_guide()). It goes to a third party:
	// no state, comments or param values (a text may hold anything), and no
	// text or entity's name with a player's name in it
	void Module::type_guide(json::Value &out)
	{
		static const ss_ text =
				"# Write a file for my game\n"
				"My friends and I are making a multiplayer game in Kit, the "
				"game builder of Buildat. In Kit I place things (entities) in "
				"the world; each has one or more components, and a component's "
				"type says how it behaves. An output of one thing can be linked "
				"to an input of another. A type is a Lua file. Please write one "
				"for me, from this guide alone. What I want is at the end. I may "
				"not know Lua.\n\n"
				"## How to answer\n"
				"Answer with the whole file in one code block and nothing else. "
				"I paste the answer into Kit, which checks it.\n"
				"- Begin the file with comments in plain words. The first line "
				"is `-- name: ` and a short name for the type (small letters, "
				"digits and _). Then say what I do in the editor: what to place "
				"and which output to link to which input, if any; then what the "
				"players do.\n"
				"- The file is the server part: it ends with `return { ... }`, "
				"the type's table.\n"
				"- Only if the players' screens need something drawn or clicked "
				"that the table's look and hud cannot do, a client part follows "
				"in the same code block, under a line that says exactly\n"
				"-- CLIENT PART\n"
				"It is a Lua file of its own, which returns its own table and "
				"shares no locals with the server part.\n"
				"- Use only the fields, handlers and functions named in this "
				"guide: Kit refuses a field it does not know. A helper function "
				"is a local above the `return`.\n"
				"- When the game is won, show it (hud, the look's text, an output "
				"I can link) and take no more moves. A new round starts every "
				"state from its default.\n"
				"- If I send back an error, answer the same way: the whole file "
				"again, corrected.\n\n"
				"The next parts are Kit's own reference, written for agents "
				"with tools, which you are not: put_type is me saving your "
				"file, get_log the entity's Log I see in the editor, get_guide "
				"this guide; movements (step, draw) are left out.\n\n"
				"## The server part\n"+TYPE_FILE_TEXT+"\n"+
				TYPE_PLAYERS_TEXT+"\n\n"
				"## The client part\n"+TYPE_CLIENT_TEXT+"\n"+
				TYPE_CLIENT_PART_TEXT+"\n\n"
				"## Board and card games\n"+TYPE_TABLE_TEXT+"\n"+
				TYPE_BOARD_TEXT+"\n";
		std::set<ss_> people;
		auto low = [](ss_ s){
			for(char &c : s)
				c = (char)tolower((unsigned char)c);
			return s;
		};
		for(auto &p : m_players)
			people.insert(low(p.first));
		for(auto &p : m_peers){
			people.insert(low(p.second.name));
			people.insert(low(p.second.account));
		}
		for(auto &p : m_gone_guests)
			people.insert(low(p.second));
		people.erase("");
		// words: a name as whole words only, a type's own prefix (kit/,
		// local/) none (a player called kit or the is in most texts); else
		// within a word too, from three letters on (KitBossLamp)
		auto named = [&](const ss_ &s, bool words){
			ss_ l = " "+low(s)+" ";
			for(const char *pre : {"kit/", "local/"})
				for(size_t i; words && (i = l.find(pre)) != ss_::npos;)
					l.replace(i, strlen(pre), " ");
			auto letter = [&](char c){
				return isalnum((unsigned char)c) || (unsigned char)c >= 128;
			};
			for(const ss_ &p : people)
				for(size_t i = l.find(p); i != ss_::npos; i = l.find(p, i + 1))
					if((!words && p.size() > 2) || (!letter(l[i - 1]) &&
							!letter(l[i + p.size()])))
						return true;
			return false;
		};
		// Each type's things, by name
		std::map<ss_, std::pair<int, sv_<ss_>>> used;
		for(auto &e : m_entities){
			if(!e.second.kind.empty() || e.second.made)
				continue;
			for(const Instance &in : e.second.comps){
				auto &u = used[in.type];
				u.first++;
				if(u.second.size() < 6 && !named(e.second.name, false))
					u.second.push_back("\""+cut_utf8(e.second.name, 40)+"\"");
			}
		}
		// simplified: past MAX_GAME the rest is counted, not chosen by what
		// the wish needs
		static const size_t MAX_GAME = 6000;
		ss_ s;
		size_t left = 0;
		auto add = [&](const ss_ &line){
			if(s.size() + line.size() <= MAX_GAME)
				s += line;
			else
				left++;
		};
		add("The types made for this game:\n");
		for(auto &t : m_local_types){
			const ss_ line = type_line(t.first);
			add(!named(line, true) ? line : named(t.first, true) ? ss_() :
					"- "+t.first+"\n");
		}
		if(m_local_types.empty())
			add("- none yet\n");
		add("What is placed in it, by type:\n");
		for(auto &u : used){
			// (Kit's own texts have no player in them; a package's may)
			const bool own = u.first.compare(0, 4, "kit/") == 0;
			if(!own && named(u.first, true))
				continue;
			ss_ line = type_line(u.first);
			if(!own && (m_local_types.count(u.first) || named(line, true)))
				line = "- "+u.first+"\n";
			line.pop_back();
			line += " Placed: "+itos(u.second.first);
			for(size_t i = 0; i < u.second.second.size(); i++)
				line += (i ? ", " : " (")+u.second.second[i];
			add(line+(u.second.second.empty() ? "" : u.second.first >
					(int)u.second.second.size() ? "...)" : ")")+"\n");
		}
		if(left)
			s += "(and "+itos(left)+" more, left out for length)\n";
		s += "Kit's other types I can place and link to yours:";
		for(const ss_ &t : m_palette)
			if(t.compare(0, 4, "kit/") == 0 && !used.count(t))
				s += " "+t.substr(4);
		out.set("text", text);
		out.set("game", s+"\n");
	}
