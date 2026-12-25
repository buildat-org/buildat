-- The players' controls ([KIT] stage 4h), game-wide, on the app root
-- ([KIT_SCENE_TREE] or on a scene: its players' and those of the scenes
-- under it, the nearest copy from a player's scene up winning, whole; a
-- movement's own parameters likewise, its nearest copy's): the
-- camera (first_person: the eye; chase: behind the player, distance away;
-- [KIT_CHASE_HEADING] chase_follow above 0: behind the way the body points
-- (a movement's s.yaw, as drawn), following it with chase_follow seconds of
-- lag at most half a turn a second, chase_pitch degrees down, the mouse not
-- turning it; in a seat as with 0, a body with no heading (kit/walker)
-- turned by the mouse; [KIT_PARAM_AUDIT] first_person with chase_follow
-- above 0 likewise: the eye turned with the heading, level; top_down: from height above at a fixed angle and yaw, ortho a flat
-- view; [KIT_TOP_DOWN] (6) following with dead_zone, look_ahead and
-- look_velocity as side does, in the view's axes on the ground (across the
-- screen and up it; the lead the way the body faces, s.yaw, else the way it
-- goes); [KIT_PLANE] side: distance across the plane looking along +z, x
-- right and y up, following once the body is dead_zone m off the middle
-- (0: always), never turning, ortho flat, what is nearer than side_clip m
-- in front of the plane clipped (0.55: all in front of the plane's layer;
-- more for kit/polygon's foreground); [KIT_SIDE_LEAD] the point followed
-- led look_ahead m along x the way the body faces and its velocity times
-- look_velocity s, eased over half a second, at most half the view's half
-- width and height (the body stays in the view's middle half); left and
-- right walk along x, the body facing that way, the pointer aims in the
-- plane), the pointer (crosshair: the
-- view's middle and
-- mouse look; cursor: a free mouse pointer, the view turned with the right
-- button; auto: a cursor for top_down, side and a chase following the
-- heading), camera_frame (a walker
-- standing on a free voxel object: world keeps the horizon level, object
-- tilts the first person and chase views with the deck; [KIT_STUNTS] (G12)
-- body: with the body's own up, its state's s.up a movement's step sets, a car
-- round a loop upside down, the heading the body's in that frame), the movement (a type
-- stepping the players' bodies: kit/walker, kit/click_to_move, any other
-- with a step but a creature's or a course's; "none"), [KIT_PLANE] plane
-- (vertical: the players' bodies held at one z, the depth of the spawn a
-- joining player ends on, a whole z, both sides stepping so; [KIT_TOP_DOWN]
-- horizontal: held at one height, the feet on the bottom of the spawn's cell,
-- moving in x and z, no gravity or jump for kit/walker; none) and the
-- view's detail:
-- fov, an offset, smoothing (seconds), roll (degrees), and the effects
-- tint (#rrggbb) at tint_amount, vignette, blur and glitch (0...1). The
-- inputs play for everyone (to = player: the player who set them off):
-- shake (an amount, decaying at shake_decay a second; [KIT_FEEDBACK_EFFECTS]
-- a position: shake_amount, on each client full within shake_near m of its
-- camera, nothing from shake_far, 0 everywhere full), fov (to a value
-- over fov_time; 0: back), glitch (for seconds), tint (a flash of a
-- colour) and camera (a mode: "" the camera's own). [KIT_SPECTATE_CAMERA]
-- camera_target (an entity id or a position; 0 none): side, top_down and
-- chase follow it in place of the body, first_person looks at it; for the
-- player who set it off, else everyone, `to` or not. [KIT_EDIT_VIEW]
-- edit_view: the editor's view at a client's first edit mode (auto: the
-- editor's own, a remembered one, [RACER_FEEL] (4) with a plane 2d; 2d, 3d; [KIT_CRAG_PLAYTEST_1] 2d is the
-- Front view where the camera is side), over the remembered,
-- the builder's picks standing after it. Without it an app
-- with Kit's controls walks with kit/walker in first person.
-- [KIT_RTS] camera rts: a player who is a camera alone (no body: no movement
-- stepped on either side, not drawn, not hit, in no zone; the movement
-- param unused), an orbit round a point on the ground: height m from it
-- (the wheel zooms), angle degrees down, yaw its first turn; panned by the
-- movement keys, a middle drag or one finger, turned by a right drag; a depth
-- cut (cut m over the point at the start, 0 none; PageUp, PageDown, Shift
-- and the wheel move it, Home takes it off) hides the voxels and the looks
-- above it. The pointer: kit/unit's selection and orders (client_lua/rts.lua).
-- [KIT_RTS_PLAYTEST_1] help: the game's own sections of the rts camera's
-- Getting started window, after its Keys.
-- [KIT_CAMERA_FRAME] frame (an entity: its look's box; with no look what its
-- client part draws; [KIT_PART_FRAME] the box its client part set,
-- e:frame_box, over either), or the input frame (an entity id, a box [x0, y0, z0,
-- x1, y1, z1] or a point [x, y, z]; the sender's, else
-- everyone's, as camera_target; 0 back to the param's): the top_down camera
-- (at its angle and yaw, ortho or not) and side fit that box and
-- frame_margin m round it to each client's screen every frame, the body not
-- followed; frame_turn: top_down turned a quarter where that shows it larger;
-- a change eased over frame_time s, pulled back by frame_arc of the way at its
-- middle; [KIT_FRAME_HUD] a change of the box within a framing (a drawing
-- grown) eased over it too; frame_turn turns once the other way fits 15%
-- better; frame_hud: fitted into the room the HUD's elements at the screen's
-- edges and corners leave (client_lua/controls.lua's hud_room). [KIT_NO_BODY] body false: no body, as rts's (any camera; its
-- point the frame's, else camera_target's, else the spawn; no walking hints,
-- stick, jump, health bar, hotbar nor inventory; no seat taken), the clicks on usable entities
-- reaching them from anywhere.
local function signal(c, input, value, by)
	local s = c.state[input]
	local n = type(s) == "table" and (tonumber(s.n) or 0) + 1 or 1
	local who = tostring(by or ""):match("^player:") and c:name(by) or ""
	local v = {n = n, by = who}
	if input == "shake" then
		if type(value) == "table" then
			v.amount = c.params.shake_amount
			v.at = {tonumber(value[1]) or 0, tonumber(value[2]) or 0,
				tonumber(value[3]) or 0}
		else
			v.amount = math.max(0, math.min(5, tonumber(value) or 1))
		end
	elseif input == "fov" then
		v.value = math.max(0, math.min(170, tonumber(value) or 0))
	elseif input == "glitch" then
		v.seconds = math.max(0, math.min(30, tonumber(value) or 1))
	elseif input == "tint" then
		v.color = type(value) == "string" and value or "#ffffff"
	elseif input == "camera" then
		v.mode = type(value) == "string" and value or ""
	elseif input == "camera_target" or input == "frame" then
		-- [KIT_SPECTATE_CAMERA] Each player's (by player id; "": all of them),
		-- whatever `to` says: one by a player sets theirs, one by nobody
		-- everyone's. 0: none. by stays empty, so the server sends it to all.
		-- ([KIT_CAMERA_FRAME] frame's the same: an id, a box of 6 numbers or
		-- a point of 3, {x, y, z, x, y, z})
		-- simplified: a gone player's entry stays till the next one by nobody
		local t = 0
		if type(value) == "table" then
			if input == "frame" and #value ~= 3 and #value ~= 6 then
				c:log("frame: not a point [x, y, z] nor a box [x0, y0, z0, x1, y1, z1]")
				return
			end
			t = {}
			for i = 1, input == "frame" and 6 or 3 do
				t[i] = tonumber(value[i] or value[i - 3]) or 0
			end
		elseif tonumber(value) then
			t = math.max(0, math.floor(tonumber(value)))
		end
		local id = tostring(by or ""):match("^player:(%d+)$")
		v.targets = id and type(s) == "table" and type(s.targets) == "table" and
				s.targets or {}
		v.targets[id or ""] = t
		v.by = ""
		value = type(t) == "table" and table.concat(t, ",") or t
	end
	c.state[input] = v
	c:log(input, tostring(value), who ~= "" and "for " .. who or "")
end

return {
	version = 1,
	root = true,
	-- [KIT_SINGLE] the nearest copy is used: one a holder (the root, a scene)
	single = true,
	controls = true,
	params = {
		camera = {type = "string", default = "first_person",
			choices = {"first_person", "chase", "top_down", "side", "rts"}},
		pointer = {type = "string", default = "auto",
			choices = {"auto", "crosshair", "cursor"}},
		camera_frame = {type = "string", default = "world",
			choices = {"world", "object", "body"}},
		movement = {type = "string", default = "kit/walker",
			choices_from = "movements"},
		-- ([KIT_NO_BODY] false: a camera alone, as rts's)
		body = {type = "bool", default = true},
		plane = {type = "string", default = "none",
			choices = {"none", "vertical", "horizontal"}},
		fov = {cat = "look", type = "number", default = 75, min = 20,
			max = 150},
		distance = {cat = "look", type = "number", default = 6, min = 1,
			max = 60},
		height = {cat = "look", type = "number", default = 14, min = 2,
			max = 200},
		angle = {cat = "look", type = "number", default = 60, min = 10,
			max = 90},
		-- ([KIT_CHASE_HEADING] chase: 0 mouse look; more: the body's heading
		-- followed with that lag in seconds, looking chase_pitch degrees down;
		-- first_person: the heading followed so, looking level)
		chase_follow = {cat = "look", type = "number", default = 0, min = 0,
			max = 5},
		chase_pitch = {cat = "look", type = "number", default = 15, min = -10,
			max = 80},
		yaw = {cat = "look", type = "number", default = 0, min = -360,
			max = 360},
		-- ([KIT_RTS] the rts camera's depth cut at the start, m over its point)
		cut = {cat = "look", type = "number", default = 0, min = 0, max = 100},
		-- ([KIT_RTS_PLAYTEST_1] the rts camera's Getting started window's own
		-- sections after its Keys)
		help = {type = "string", default = ""},
		ortho = {cat = "look", type = "bool", default = false},
		dead_zone = {cat = "look", type = "number", default = 0, min = 0,
			max = 20},
		look_ahead = {cat = "look", type = "number", default = 0, min = 0,
			max = 20},
		look_velocity = {cat = "look", type = "number", default = 0, min = 0,
			max = 5},
		side_clip = {cat = "look", type = "number", default = 0.55, min = 0.05,
			max = 60},
		smoothing = {cat = "look", type = "number", default = 0.1, min = 0,
			max = 2},
		offset_x = {cat = "look", type = "number", default = 0, min = -10,
			max = 10},
		offset_y = {cat = "look", type = "number", default = 0, min = -10,
			max = 10},
		offset_z = {cat = "look", type = "number", default = 0, min = -10,
			max = 10},
		roll = {cat = "look", type = "number", default = 0, min = -180,
			max = 180},
		tint = {cat = "look", type = "string", default = "#ff4020"},
		tint_amount = {cat = "look", type = "number", default = 0, min = 0,
			max = 1},
		vignette = {cat = "look", type = "number", default = 0, min = 0,
			max = 1},
		blur = {cat = "look", type = "number", default = 0, min = 0, max = 1},
		glitch = {cat = "look", type = "number", default = 0, min = 0, max = 1},
		shake_decay = {cat = "look", type = "number", default = 3, min = 0.1,
			max = 30},
		shake_amount = {cat = "look", type = "number", default = 1, min = 0,
			max = 5},
		shake_near = {cat = "look", type = "number", default = 2, min = 0,
			max = 200},
		shake_far = {cat = "look", type = "number", default = 0, min = 0,
			max = 500},
		fov_time = {cat = "look", type = "number", default = 0.3, min = 0,
			max = 10},
		-- ([KIT_CAMERA_FRAME] the area framed: an entity's look, 0 none)
		frame = {cat = "look", type = "entity", default = 0},
		frame_margin = {cat = "look", type = "number", default = 0.5, min = 0,
			max = 20},
		frame_time = {cat = "look", type = "number", default = 1, min = 0,
			max = 10},
		frame_arc = {cat = "look", type = "number", default = 0.3, min = 0,
			max = 2},
		frame_turn = {cat = "look", type = "bool", default = false},
		-- ([KIT_FRAME_HUD] the room the HUD leaves)
		frame_hud = {cat = "look", type = "bool", default = true},
		-- ([WEB_FRAME_CAP] 0: the player's own limit alone)
		max_fps = {cat = "look", type = "number", default = 0, min = 0, max = 240},
		to = {type = "string", default = "all", choices = {"all", "player"}},
		edit_view = {type = "string", default = "auto",
			choices = {"auto", "2d", "3d"}},
	},
	-- Any signal: one without a value is shake 1, fov back, glitch 1 s,
	-- tint white, the camera's own
	about = {
		group = "Players",
		what = "The players' camera, pointer and movement, for the whole game.",
		inputs = {
			shake = "Shakes the camera. Value: an amount (none: 1), or a position to shake from.",
			fov = "Changes the view's angle over its fov time. Value: the angle; 0 goes back.",
			glitch = "Shows a glitch on the screen. Value: its length in seconds (none: 1).",
			tint = "Flashes a colour on the screen. Value: #rrggbb (none: white).",
			camera = "Changes the camera's mode. Value: first_person, chase, top_down, side or rts; \"\" for its own.",
			camera_target = "Aims the sender's camera (no sender: all), whatever `to` says. Value: an entity id or [x, y, z]; 0 resets.",
			frame = "Frames an area with the sender's top_down or side camera (no sender: all), whatever `to` says. Value: an entity id, a box [x0, y0, z0, x1, y1, z1] or a point [x, y, z]; 0 goes back to the frame param.",
		},
		params = {
			camera = "first_person (the eye), chase (behind the player), top_down (from above), side (across a plane) or rts (a camera alone, no body: an orbit round a point, units selected and ordered).",
			pointer = "crosshair (mouse look), cursor (a free pointer, the right button turns) or auto (by the camera).",
			camera_frame = "On a moving voxel object: world keeps the horizon level, object tilts the view with the deck; body tilts it with the body's own up (its state's up, as a stunt car sets it in a loop).",
			movement = "The type that moves the players' bodies (kit/walker, kit/click_to_move, a custom one) or none.",
			body = "Whether the players have a body. Off: a camera alone (a board game's): not drawn, not hit, in no zone, no walking controls, the camera on the frame, else camera_target, else the spawn; clicks use what they point at from anywhere.",
			plane = "vertical holds the bodies at one z (a side game), horizontal at one height (top-down), or none.",
			fov = "The view's angle in degrees.",
			distance = "How far behind (chase) or across (side) the camera is, in metres.",
			height = "The top-down camera's height over the player in metres (rts: its distance from the point it turns round).",
			angle = "The top-down or rts camera's angle down from level, in degrees.",
			chase_follow = "Above 0: the camera follows the body's heading with this lag in seconds (0: mouse look).",
			chase_pitch = "Degrees the following chase camera looks down.",
			yaw = "The top-down camera's fixed direction in degrees (rts: its first).",
			cut = "The rts camera's depth cut at the start, metres over the point it turns round: what is above is hidden (0: none).",
			help = "The rts camera's Getting started window's own sections after its Keys: \"Title: line|line||Title: line\" (\"|\" a new line, \"||\" a new section; at most 256 bytes).",
			ortho = "A flat view with no perspective (top_down and side).",
			dead_zone = "Metres the body moves off the view's middle before the camera follows (0: always).",
			look_ahead = "Metres the view leads the body the way it faces.",
			look_velocity = "Seconds of the body's velocity the view leads by.",
			side_clip = "In side view, what is nearer than this many metres in front of the plane is not drawn.",
			smoothing = "Seconds the camera takes to catch up with the body.",
			offset_x = "The camera moved sideways from its place, in metres.",
			offset_y = "The camera moved up from its place, in metres.",
			offset_z = "The camera moved forward from its place, in metres.",
			roll = "The view tilted by this many degrees.",
			tint = "The colour the screen is tinted, #rrggbb.",
			tint_amount = "How strong the tint is, 0 to 1.",
			vignette = "How dark the screen's edges are, 0 to 1.",
			blur = "How blurred the view is, 0 to 1.",
			glitch = "How much the view glitches all the time, 0 to 1.",
			shake_decay = "How fast a shake dies down each second.",
			shake_amount = "A shake from a position: its strength.",
			shake_near = "A shake from a position is full within this many metres of a camera.",
			shake_far = "A shake from a position does nothing past this many metres (0: full everywhere).",
			fov_time = "Seconds an fov input takes to reach its angle.",
			frame = "An entity the top_down or side camera fits to the screen: its look's box, else what its client part draws (0: none, the camera follows the body).",
			frame_margin = "Metres kept round the framed area.",
			frame_time = "Seconds the camera takes from one framing to the next.",
			frame_arc = "How far the camera pulls back halfway from one framing to the next, a fraction of the way it goes (0: straight).",
			frame_turn = "Turns the top_down camera a quarter round when the framed area fills the screen more that way (a wide board on a tall screen).",
			frame_hud = "Fits the framed area into the part of the screen the HUD leaves (texts, buttons and bars at the screen's edges and corners, the hotbar, the touch buttons), not under them.",
			max_fps = "The most frames a second a player's client draws (0: the player's own setting alone; a lower one of the player's stands; under 10 is 10). A game with nothing moving draws none on its own.",
			to = "Who its inputs' effects play for: all, or the player who set them off.",
			edit_view = "The editor's view at a builder's first edit mode: auto, 2d or 3d.",
		},
	},
	inputs = {shake = "any", fov = "any", glitch = "any", tint = "any",
		camera = "any", camera_target = "any", frame = "any"},
	on_input = signal,
}
