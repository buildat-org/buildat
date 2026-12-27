-- Buildat: builtin/kit/client_lua/controls.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [KIT] stage 4h, the players' controls on the client: the body the
-- server moves (Host::controls, builtin/kit/api.h) predicted here with
-- its movement's own step (move.lua's world over this client's voxels),
-- the camera, the pointer and the touch mapping as the app root's
-- kit/controls says. module.lua runs this file with what it shares. An
-- app that hosts Kit with controls:
--   kit.controls{camera = camera_node, paused = function() <menu> end,
--       act = function(x, y, left) <a click the movement does not take:
--         the app's at the pixel x, y, nil: the pointer> end,
--       capture = function(on) <the mouse look, as kit.pointer_free()>,
--       on_ui = function(x, y) <a finger on the app's UI> end,
--       buttons = {{"Menu", fn}...} <the touch bar's, after Kit's>}
--   ([KIT_STILL_FRAMES] such an app's frames are drawn only when something
--   changes where no body is stepped: what it moves by itself asks for its
--   frames, kit.wake() or kit.wake(seconds))
--   kit.pointer_ray(x, y) -> origin, direction: the pointer's ray (x, y
--     pixels; nil: the crosshair's middle, or the cursor where it is)
--   kit.pointer_free(): the pointer is a cursor (no mouse look)
--   kit.body_pos() -> the body's feet as drawn (nil before it is put)
--   kit.seated() -> the seat's entity id (nil: none)
--   kit.movement_help() -> the movement's hints not used yet ("" none
--     left), nil: it declares none ([KIT_PLAY_HINTS], below)
--   kit.touch_bar_left() -> where the touch bars begin (UI x; nil: none)
--   kit.viewport(scene, camera) -> a Viewport with Kit's effects
--   [RACER_FEEL] (2) kit.shake(amount): the camera shaken from a client part
--     (its own prediction of a crash) as kit/controls' shake input does it
--     (amount 0...5, decaying at shake_decay), from this frame: called before
--     the camera is placed it is placed shaken, after (a draw hook) the
--     camera is moved now. This client's camera only; nothing sent
-- The keys (input.lua's actions, the player's to rebind; these the
-- defaults): W A S D (a car: throttle, brake and steering), Space jumps,
-- F leaves a seat (a key bound to use uses what is pointed at, the left
-- click's use without its dig); a gamepad's left stick
-- moves, its right one looks, A jumps, X uses, B leaves a seat; a free
-- cursor turns the view with the right button held, the wheel zooms a
-- chase or top-down camera, kept per camera mode and movement on this client
-- (Kit's storage kit_zoom: across races, rounds and rejoins). A touchscreen
-- (BUILDAT_TOUCH=1, floorplanner's walking): a stick at the lower left
-- walks (a car: steers), a drag elsewhere turns, two fingers pinch the zoom
-- as the wheel does, a tap is the left click
-- at the finger and a finger held still the right; [KIT_TOUCH_THUMBS] a
-- stack at the lower right, thumb-sized (thumb()): from the top the app's
-- (Menu) and Exit in a seat half as high, the movement's touch_buttons, Jump
-- (a car: Brake, Gas, then a touch_buttons' "low" one); the world's actions (held while pressed) a
-- stack above it, or left of it where that does not fit; the movement's
-- touch_axes a stack at the lower left, the stick beside it.
-- For a drive: "event kit_body" logs the body and the corrections (and the
-- side or top_down camera's followed point and lead).
-- [KIT_TOP_DOWN] kit/controls' plane horizontal (C.ctl.horizontal, M.level_plane):
-- the body held at one height (move.lua), the pointer and the camera as without a
-- plane; the top_down camera follows with a dead zone and a lead as side does
-- (follow_point); kit/parallax's follow_y along z (module.lua).
return function(K)
local M, E, O, P = K.M, K.E, K.O, K.P
local magic = require("buildat/extension/urho3d")
local ui_utils = require("buildat/extension/ui_utils")
local network = require("buildat/extension/network")
local voxelworld = require("buildat/module/voxelworld")
local heightmap = require("buildat/module/heightmap")
local replicate = require("buildat/extension/replicate")
local log = K.log
local _, mv_err, MV = buildat.run_script_file("kit/move.lua")
assert(type(MV) == "table", "kit: move.lua: " .. tostring(mv_err))
M.move_lib = MV

-- The controls as the server sent them, the movement's file, the body
-- (its state as predicted, the inputs the server has not answered), the
-- view's turn and the effects
local C = {on = false, ctl = nil, def = nil, src = nil, s = nil, seq = 0,
	put = 0, pending = {}, out = {}, acc = 0, ready = false, prev = nil,
	offset = {0, 0, 0}, yaw = 0, pitch = 0, zoom = 1, acks = 0,
	corrections = 0, signals = {}, shake = 0, fov = nil, fov_tween = nil,
	glitch = 0, glitch_s = 0, flash = 0, flash_color = nil, cam = nil,
	route = nil, use_at = nil, fingers = {}, stick = nil, gas = 0,
	touch_jump = false, touch_held = {}, touch_axis = {}, rows = {}, bar = nil, bar_kind = nil,
	classes = {}}
local TOUCH = buildat.get_env("BUILDAT_TOUCH") == "1"
local PI = math.pi

local function params()
	return C.ctl and type(C.ctl.params) == "table" and C.ctl.params or {}
end
local function move()
	return C.ctl and type(C.ctl.move) == "table" and C.ctl.move or nil
end
local function decl()
	local m = move()
	return m and type(m.decl) == "table" and m.decl or {}
end
local function body_decl()
	local b = decl().body
	return type(b) == "table" and b or {}
end
local function rate()
	local m = move()
	local r = m and type(m.params) == "table" and tonumber(m.params.rate) or 60
	return math.max(10, math.min(120, r))
end

-- The camera mode now: a seat's (a vehicle's chase), a signal's, the
-- controls'
local function camera_mode()
	local d = decl()
	if C.ctl and (tonumber(C.ctl.seat) or 0) > 0 and type(d.camera) == "string" then
		return d.camera
	end
	local s = C.signals.camera
	if type(s) == "table" and type(s.mode) == "string" and s.mode ~= "" then
		return s.mode
	end
	return params().camera or "first_person"
end

-- [KIT_TOOLS_1] hands.lua's wheel picks in first person
M.camera_mode = function() return camera_mode() end
-- [KIT_EDIT_VIEW] The editor's first view (nil: the controls not here yet);
-- [RACER_FEEL] (4) a plane game's auto is 2d
function M.edit_view()
	local v = C.ctl and (params().edit_view or "auto")
	return v == "auto" and M.plane_game() and "2d" or v or nil
end
-- [RACER_FEEL] (4) kit/controls' plane, level or upright: the editor's 2D view
-- first, its right drag panning
function M.plane_game()
	return C.ctl ~= nil and (C.ctl.horizontal == true or tonumber(C.ctl.plane) ~= nil)
end
-- [KIT_CRAG_PLAYTEST_1] kit/controls' camera side, game-wide: the editor's
-- 2D view is the Front view
function M.side_game()
	return params().camera == "side"
end
-- [KIT_TOP_DOWN] (5) kit/controls' plane horizontal (the server's word)
function M.level_plane()
	return C.ctl ~= nil and C.ctl.horizontal == true
end
-- [KIT_CHASE_HEADING] A chase camera following the body's heading:
-- kit/controls' chase_follow (its lag, seconds; 0: mouse look), out of a seat
-- (a seat's chase as before); heading: its body has one (s.yaw).
-- [KIT_PARAM_AUDIT] first_person likewise: the eye turned with the body
local function chase_follow(heading)
	local lag = tonumber(params().chase_follow) or 0
	local m = camera_mode()
	if lag > 0 and (m == "chase" or m == "first_person") and not M.seated() and
			(not heading or C.s and tonumber(C.s.yaw)) then
		return lag
	end
	return nil
end
-- Whether the mouse or a drag turns the view (a top-down's, [KIT_PLANE] a
-- side camera's and a chase or first person following the heading never turn)
function M.view_turns()
	local m = camera_mode()
	return m ~= "top_down" and m ~= "side" and m ~= "rts" and not chase_follow(true)
end
-- [KIT_TOOLS_2] A shot's recoil: the view kicked up by deg degrees
function M.kick(deg)
	C.pitch = math.max(-89, C.pitch - (tonumber(deg) or 0))
end

function M.pointer_free()
	local p = params().pointer or "auto"
	if p == "auto" then
		return camera_mode() == "top_down" or camera_mode() == "side" or
				camera_mode() == "rts" or chase_follow() ~= nil
	end
	return p == "cursor"
end

-- [KIT_STILL_FRAMES] Whether a body is stepped here that wants every frame: not
-- with a camera alone or in a chair (no movement), paused, under a full screen,
-- while Ended or in the editor -- a body still moving there asks as anything
-- moving does (players.lua)
function M.body_stepped()
	if not C.on or not C.hosted then
		return true -- (an app that gave no kit.controls draws its own way)
	elseif not (C.s and (C.def or M.riding())) or C.ctl.paused == true then
		return false
	end
	return not C.ready or E.running and not E.editing and
			not (M.full_screen and M.full_screen())
end

-- [KIT_NO_BODY] A camera alone: rts, or kit/controls' body false (the
-- server's Body::camera: not stepped, drawn, hit, nor in a zone)
function M.no_body()
	return camera_mode() == "rts" or params().body == false
end

function M.seated()
	local s = C.ctl and tonumber(C.ctl.seat) or 0
	return s > 0 and s or nil
end

-- [KIT_TABLE_IN_WORLD] In a chair: {at = its table, frame = what its view
-- frames} (either nil: none), nil in none; chair_view: one with a view (the
-- server sends it as kit/controls' frame, top_down, the pointer a cursor)
function M.chair()
	return C.ctl and type(C.ctl.chair) == "table" and C.ctl.chair or nil
end
function M.chair_view()
	local ch = M.chair()
	return ch and tonumber(ch.frame) ~= nil and ch or nil
end

-- [KIT_VEHICLE_MOVEMENTS] What a seat held drives: it or what it is on
function M.vehicle_of(seat)
	return C.ctl and tonumber(C.ctl.vehicle) or seat
end
-- (below: a node's kit_frame and kit_parent, kept till the server changes it)
local frame_parent
-- Whether a node is the vehicle held or under it (the body meets none of them)
local function on_vehicle(id, n)
	local v = M.seated() and M.vehicle_of(M.seated())
	for _ = 1, 17 do
		if not v or not n then
			return false
		end
		if id == v then
			return true
		end
		id = select(2, frame_parent(n))
		n = P.nodes[id]
	end
	return false
end
M.on_vehicle = on_vehicle

-- [KIT_SHIP_VIEW] The craft ridden: the topmost of the seat, what it is on that
-- moves (a free object or a member of one) and the vehicle it drives (nil: no seat)
local function craft()
	local seat = M.seated()
	if not seat then
		return nil
	end
	local v = M.vehicle_of(seat)
	local root, id, n = v, seat, P.nodes[seat]
	for _ = 1, 17 do
		if not n then
			break
		end
		if id == v or (C.turned_by and C.turned_by[id]) or (C.links and C.links[id]) then
			root = id
		end
		id = select(2, frame_parent(n))
		n = P.nodes[id]
	end
	return root
end
-- Whether an entity is the root or under it
local function under(root, id, n)
	for _ = 1, 17 do
		if id == root then
			return true
		end
		if not n then
			return false
		end
		id = select(2, frame_parent(n))
		n = P.nodes[id]
	end
	return false
end

-- [KIT_VEHICLE_MOVEMENTS] The steered vehicle ridden (its id; nil: none): the server
-- steps it, this client sends its inputs and draws it from its track
function M.riding()
	local r = C.ctl and tonumber(C.ctl.ride) or 0
	return r > 0 and r or nil
end

-- ---- The world: this client's voxels (not loaded: solid), the solid
-- looks (the seat held none), a heightmap's samples
-- ([KIT_VOXEL_FORMAT]) a shape's class is its facing's too: keyed by the
-- id and param bits (Kit's format: the low 24), its boxes the variant's
local function voxel_info(id, v)
	local reg = voxelworld.get_voxel_registry()
	local key = v and v.data % 16777216 or id
	local c = C.classes[key]
	if c == nil then
		local def = reg:get_by_id(id)
		c = false
		if def and def.physically_solid then
			local name = def.name and def.name.block_name or ""
			local mat = name:match("^(.*):[%w_]+$") or name
			local x = C.ctl and type(C.ctl.voxels) == "table" and
					C.ctl.voxels[mat] or {}
			local boxes = nil
			local bl = v and reg:collision_boxes_of(v)
			if type(bl) == "table" then
				boxes = {}
				for _, b in ipairs(bl) do
					for q = 1, 6 do
						boxes[#boxes + 1] = b[q]
					end
				end
			end
			c = MV.voxel_info(name, true, x.friction, x.surface, boxes)
		end
		C.classes[key] = c
	end
	return c or nil
end

-- [KIT_PLANE] The z a vertical plane holds (nil: none, [KIT_TOP_DOWN] or level)
local function plane_z()
	return C.ctl and not C.ctl.horizontal and tonumber(C.ctl.plane) or nil
end

-- [KIT_STUNTS_PERF] Whether two lists hold the same, one by one
local function same_list(a, b)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

-- (skip: what is left out, a function of an entity's id and node; the vehicle held)
local function world(skip)
	local reg = voxelworld.get_voxel_registry()
	local boxes, polys = {}, {}
	local kept_as = skip and "skip" or "all"
	local moving_looks = nil
	local turned = C.turned
	local skip_given = skip ~= nil
	if skip and turned then
		turned = {}
		for _, t in ipairs(C.turned) do
			if not skip(t.id, P.nodes[t.id]) then
				turned[#turned + 1] = t
			end
		end
	end
	skip = skip or on_vehicle
	for id, n in pairs(P.nodes) do
		local show = type(n.show) == "table" and n.show or {}
		-- ([KIT_SIDE_SCENERY] (8) what is under a kit/parallax layer is never
		-- met: kit_play.cpp's snapshot leaves it out too)
		if type(show.look) == "table" and not show.player and not skip(id, n) and
				not M.parallax_layer(id, n) then
			local on = show.look.state and K.value(n, show.look.state) == true
			local links = M.links_of(id, n)
			local r = links and n.rest
			-- ([KIT_ENT_PERF] a moving look no step meets is left out: posed each step it
			-- was 5.5-8.2 ms a step at 100 moving units, to no box; the steps are the same)
			if r and not MV.box_solid(show.look, on == true) then
				-- (left out)
			elseif r then
				-- [KIT_MOVING_OBJECTS] As each step's time has it, from where it rests
				-- ([RACER_FEEL] (1) the angles as the server's Turn::angles has them)
				local qy, qp, qr = MV.turn_angles(r[4], r[5], r[6], r[7])
				moving_looks = moving_looks or {}
				moving_looks[#moving_looks + 1] = {show.look, on == true, {r[1], r[2], r[3]},
					qy, qp, qr, links}
			else
				-- [KIT_STILL_LOOKS] kept till its place, turn or show change
				-- (module.lua's n.gen) or its state turns
				local c = n.world_made
				if not (c and n.gen and c.gen == n.gen and n.look and c.on == on) then
					local p = n.node.position
					local q = n.node.rotation
					local tilted = q.x ~= 0 or q.z ~= 0
					local qy, qp, qr = MV.turn_angles(q.w, q.x, q.y, q.z)
					c = {gen = n.gen, on = on, box = MV.look_box(show.look, on, {p.x, p.y, p.z}, qy,
							tilted and qp or 0, tilted and qr or 0),
						-- [KIT_PLANE] stage 3: a polygon's prism
						poly = show.look.shape == "polygon" and MV.look_poly(show.look, on,
							{p.x, p.y, p.z}, qy, tilted and qp or 0, tilted and qr or 0) or nil}
					n.world_made = c
				end
				boxes[#boxes + 1] = c.box
				polys[#polys + 1] = c.poly
			end
		end
	end
	local ground = nil
	local hm = C.ctl and C.ctl.hm
	if type(hm) == "table" and heightmap.terrain then
		local samples = {}
		local function sample(ix, iz)
			-- [KIT_HM_ORIGIN] hm: {sx, sz, the origin's world x, z}
			local ox, oz = hm[3] or 0, hm[4] or 0
			if ix < ox or iz < oz or ix >= ox + hm[1] or iz >= oz + hm[2] then
				return nil
			end
			local k = ix * 65536 + iz
			local h = samples[k]
			if h == nil then
				h = heightmap.height_at(ix, iz)
				samples[k] = h
			end
			return h
		end
		ground = function(x, z)
			return MV.height(sample, x, z)
		end
	end
	-- [KIT_STUNTS_PERF] the lists kept while they hold the same (its own for a
	-- skip of the caller's), so move.lua's index of them is made once, not each
	-- world
	C.kept = C.kept or {}
	local kl = C.kept[kept_as]
	if not (kl and same_list(kl.boxes, boxes) and same_list(kl.polys, polys)) then
		kl = {boxes = boxes, polys = polys, index = {}}
		C.kept[kept_as] = kl
	end
	-- ([KIT_STUNTS_PERF] and the cells read kept while the voxels, their
	-- classes and the ground's presence are: a read through voxelworld
	-- some 20 us)
	local vg = voxelworld.static_gen and voxelworld.static_gen()
	local ck = C.cells_key
	if not (vg and ck and ck[1] == vg and ck[2] == reg and ck[3] == C.classes and
			ck[4] == C.ctl and ck[5] == (ground ~= nil)) then
		C.cells, C.cells_key = {}, vg and {vg, reg, C.classes, C.ctl, ground ~= nil}
	end
	local w = MV.world{cell = function(i, j, k)
		local v = voxelworld.get_static_voxel(magic.Vector3(i, j, k))
		local id = reg:id_of(v)
		if id == 0 then
			-- ([KIT_NO_WORLD] no ground: air)
			return not (C.ctl and C.ctl.void) and MV.UNKNOWN or nil
		end
		return voxel_info(id, v)
	end, boxes = kl.boxes, turned = turned, ground = ground, index = kl.index,
		cache = C.cells,
		edge = ground and {hm[3] or 0, hm[4] or 0, (hm[3] or 0) + hm[1] - 1,
			(hm[4] or 0) + hm[2] - 1} or nil,
		moving_looks = moving_looks, t = C.draw_t, polys = kl.polys,
		-- [KIT_PLANE] the body's z held ([KIT_TOP_DOWN] or y: horizontal)
		plane = C.ctl and tonumber(C.ctl.plane), horizontal = C.ctl and C.ctl.horizontal,
		-- [KIT_TOP_DOWN] (8) the others, for a movement that meets them
		bodies = C.ctl and C.ctl.horizontal and decl().bodies == true and
			(tonumber(C.ctl.seat) or 0) == 0 and M.others_bodies and
			M.others_bodies(tonumber(body_decl().r) or 0.45, tonumber(body_decl().h) or 1.7) or nil}
	-- (the frame's, place_camera's to reuse)
	if not skip_given then
		C.frame_w, C.frame_w_at = w, C.frame_no
	end
	return w
end

-- ---- The body
local function copy(t)
	if type(t) ~= "table" then
		return t
	end
	local r = {}
	for k, v in pairs(t) do
		r[k] = copy(v)
	end
	return r
end

-- Whether a and b hold the same: strings, booleans and tables of them, and
-- numbers to a billionth (the box's Lua and the client's differ in the last
-- bits of some: 57.772970860263 either way)
local function same(a, b)
	if type(a) == "number" and type(b) == "number" then
		local d, m = a - b, math.max(a < 0 and -a or a, b < 0 and -b or b)
		return (d < 0 and -d or d) <= 1e-9 * m + 1e-12
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, v in pairs(a) do
		if not same(v, b[k]) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function pos_of(s)
	local p = s and s.pos
	if type(p) ~= "table" then
		return nil
	end
	return {tonumber(p[1]) or 0, tonumber(p[2]) or 0, tonumber(p[3]) or 0}
end

-- [KIT_PLANE] stage 4: three steps in a row longer than this stop the
-- prediction (the server's places only) till the movement's next version (a
-- hitch's one is not the step's)
-- simplified: by the clock after the step (no count hook in the client's
-- sandbox); one that never returns is the watchdog's (app.cpp)
local SLOW_US = 50000
local function step(s, i, w)
	local m = move()
	if not C.def or not m or C.slow then
		return
	end
	-- [KIT_MOVE_DRAW] c:speed's factor now, as the server's batch has it
	i.speed = tonumber(m.speed) or 1
	local sub = math.max(1, math.min(8, tonumber(m.params.substeps) or 1))
	local t0 = buildat.get_time_us()
	local ok, err = pcall(MV.steps, C.def, s, {i}, 1 / rate(), sub, w,
			m.params)
	local us = buildat.get_time_us() - t0
	C.slow_n = ok and us > SLOW_US * sub and (C.slow_n or 0) + 1 or 0
	if C.slow_n >= 3 then
		C.slow = true
		log:warning(string.format("kit: the movement %s: too slow: a step of %d ms," ..
				" its prediction off", tostring(m.type), us / 1000 / sub))
	end
	if not ok and not C.failed then
		C.failed = true
		log:warning("kit: the movement " .. tostring(m.type) .. ": " ..
				tostring(err))
	end
end

-- An input as it is sent, the numbers it is sent with
local function fmt(v, digits)
	return tonumber(string.format("%." .. digits .. "f", v))
end

-- The floor under a put body loaded (a heightmap's built): it steps
local function floor_ready()
	local p = pos_of(C.s)
	if not p then
		return false
	end
	if C.ctl and (C.ctl.hm and heightmap.terrain or C.ctl.void) then
		return true
	end
	-- [KIT_VEHICLE_MOVEMENTS] put on a deck (out of a seat): the deck's boxes are there
	if C.s and C.s.frame then
		return true
	end
	local v = voxelworld.get_static_voxel(magic.Vector3(p[1], p[2] - 0.6,
			p[3]))
	return voxelworld.get_voxel_registry():id_of(v) ~= 0
end

-- [KIT_STILL_FRAMES] An answer to each step sent: a frame by it only where it
-- moves the body, or a body standing in the editor kept the frames coming
buildat.sub_packet("kit:body", function(data)
	local b = network.parse_json(data)
	if type(b) ~= "table" or type(b.s) ~= "table" then
		return
	end
	if b.put then
		M.wake()
		C.put = tonumber(b.put) or 0
		C.s = b.s
		if M.rts_put then
			M.rts_put()
		end
		C.pending = {}
		C.out = {}
		C.seq = math.max(C.seq, tonumber(b.ack) or 0)
		C.prev = pos_of(C.s)
		C.prev_at, C.prev_frame = nil, nil
		C.prev_yaw = tonumber(C.s.yaw)
		-- ([KIT_CHASE_HEADING] the chase's turn taken at once, not swung to)
		C.chase_yaw = nil
		C.offset = {0, 0, 0}
		C.acc = 0
		C.ready = false
		C.route, C.use_at = nil, nil
		local p = pos_of(C.s)
		local h = tonumber(body_decl().h) or 1.7
		-- A vehicle's facing; a walker's view kept, or turned the way the
		-- server says, level ([KIT_SPAWNER_PLAYERS]: a spawner's facing)
		local look, facing = tonumber(b.look), ""
		-- ([KIT_TABLE_IN_WORLD] a framed table's chair: kept for when they rise)
		if M.seated() and tonumber(C.s.yaw) then
			if not M.chair_view() then
				C.yaw = tonumber(C.s.yaw)
			end
		elseif look and look == look then
			C.yaw = look % 360
			C.pitch = 0
			facing = " facing " .. C.yaw
		end
		log:info("the server put the player at (" .. p[1] .. ", " ..
				(p[2] + h / 2) .. ", " .. p[3] .. ")" .. facing)
		return
	end
	if not C.s then
		return
	end
	local ack = tonumber(b.ack) or 0
	-- [KIT_VEHICLE_MOVEMENTS] Riding: nothing predicted, the seat is where it is drawn
	if M.riding() then
		C.acks = C.acks + 1
		C.pending = {}
		return
	end
	local before = pos_of(C.s)
	local keep, acked = {}, nil
	for _, q in ipairs(C.pending) do
		if q[1] > ack then
			keep[#keep + 1] = q
		elseif q[1] == ack then
			acked = q
		end
	end
	C.pending = keep
	-- [KIT_SAME_STATE] The server's state after the input acknowledged the
	-- one this client predicted after it: the steps since stand as they are
	-- (stepped again, each was the steps' cost again a body packet, a round
	-- trip's worth of them)
	if acked and same(acked[3], b.s) then
		C.acks = C.acks + 1
		return
	end
	M.wake()
	C.s = b.s
	C.replays = (C.replays or 0) + (#keep > 0 and 1 or 0)
	local w = #keep > 0 and world() or nil
	for _, q in ipairs(keep) do
		step(C.s, q[2], w)
		q[3] = copy(C.s)
	end
	C.acks = C.acks + 1
	local after = pos_of(C.s)
	if before and after then
		local d = {before[1] - after[1], before[2] - after[2],
			before[3] - after[3]}
		local l = math.sqrt(d[1] * d[1] + d[2] * d[2] + d[3] * d[3])
		if l > 0.01 then
			-- [KIT_PUT_COUNTED_CORRECTION] Play or Stop moved what is under it
			-- before this client heard: taken, not a correction
			if b.settle then
				log:info(string.format("kit: the body settled by %.3f m after Play or Stop", l))
			else
				C.corrections = C.corrections + 1
				log:info(string.format("kit: the body corrected by %.3f m (%d of %d)",
						l, C.corrections, C.acks))
			end
			-- Drawn where it was, the difference going in a tenth of a second
			if l < 2 then
				for k = 1, 3 do
					C.offset[k] = C.offset[k] + d[k]
				end
			end
			C.prev = after
			C.prev_at, C.prev_frame = nil, nil
		end
	end
end, 3600)

-- [KIT_FREE_ROTATION] For a page's drive, which has no look_dir: "event kit_face
-- <yaw> <pitch>"
magic.SubscribeToEvent("command_seq:kit_face", function(_, data)
	local y, p = data:GetString("Param"):match("(%S+) (%S+)")
	C.yaw, C.pitch = tonumber(y) % 360, tonumber(p)
end)
-- [KIT_WALK_HERE] The view turned to yaw and pitch (degrees; nil: kept),
-- and the feet {x, y, z} for an eye at eye (a Vector3): the editor's
-- "Walk here" asks the server to put the body there (a put keeps the view)
function M.walk_here(eye, yaw, pitch)
	C.yaw = yaw and yaw % 360 or C.yaw
	C.pitch = pitch and math.max(-89, math.min(89, pitch)) or C.pitch
	return {eye.x, eye.y - (tonumber(body_decl().eye) or 1.5487), eye.z}
end
local function log_body()
	local p = pos_of(C.s) or {0, 0, 0}
	log:info(string.format("kit: body at %.2f,%.2f,%.2f, %d acks, %d " ..
			"corrections, %d pending, %d jumps, %d arrivals", p[1], p[2], p[3],
			C.acks, C.corrections, #C.pending, tonumber(C.s and C.s.jumps) or 0,
			tonumber(C.s and C.s.arrived) or 0))
	-- [KIT_WALKER_FRAME] To the tenth of a millimetre, for measuring a deck
	-- (kit_free_prefab_check reads it on the line after the one above)
	log:info(string.format("kit: feet at %.4f,%.4f,%.4f, frame %s", p[1], p[2],
			p[3], tostring(C.s and C.s.frame or "none")))
	-- ([KIT_TOP_DOWN] (2) what the step says it stands on: a floor polygon's)
	log:info(string.format("kit: body on %s, friction %s",
			tostring(C.s and C.s.surface or "none"), tostring(C.s and C.s.friction)))
	-- [KIT_SAME_STATE] the body packets whose steps were taken again
	log:info(string.format("kit: body replayed %d of %d acks", C.replays or 0, C.acks))
	-- ([KIT_TOUCH_THUMBS] (4) the camera's zoom, the input held)
	log:info(string.format("kit: zoom %.3f (%s), input f %s r %s, yaw %s", C.zoom,
			tostring(C.zoom_key), tostring(C.last_i and C.last_i.f),
			tostring(C.last_i and C.last_i.r), tostring(C.s and C.s.yaw)))
	-- [KIT_STUNTS] (G12) the step's up (a loop's: camera_frame "body" follows it)
	local up = C.s and type(C.s.up) == "table" and C.s.up
	if up then
		log:info(string.format("kit: body up %.3f,%.3f,%.3f", tonumber(up[1]) or 0,
				tonumber(up[2]) or 0, tonumber(up[3]) or 0))
	end
	-- [KIT_SIDE_LEAD] the side camera's middle and its lead
	if C.side_at and C.side_lead then
		log:info(string.format("kit: side camera at %.2f,%.2f, lead %.2f,%.2f",
				C.side_at[1], C.side_at[2], C.side_lead[1], C.side_lead[2]))
	end
	-- ([KIT_TOP_DOWN] (6) the top_down camera's, its view's axes on the ground)
	if C.top_at and C.top_lead then
		log:info(string.format("kit: top_down camera at %.2f,%.2f, lead %.2f,%.2f",
				C.top_at[1], C.top_at[2], C.top_lead[1], C.top_lead[2]))
	end
	-- [KIT_SPECTATE_CAMERA] The camera: its place, turn and fov, and how far
	-- a shake has it off its place
	if O.camera and C.cam then
		local p, q = O.camera.position, O.camera.rotation
		log:info(string.format("kit: camera at %.2f,%.2f,%.2f turn %.4f,%.4f,%.4f,%.4f, " ..
				"fov %.1f, shaken %.3f", p.x, p.y, p.z, q.w, q.x, q.y, q.z,
				O.camera:GetComponent("Camera").fov, (p - C.cam):Length()))
	end
	log:info("kit: own body " .. (M.own_body_shown() and "shown" or "not shown"))
	-- [KIT_CAMERA_FRAME] Where the framed box's corners are on the screen (0...1)
	local fit = C.fit
	if fit and O.camera then
		local cam = O.camera:GetComponent("Camera")
		local x0, y0, x1, y1 = 9, 9, -9, -9
		for i = 0, 7 do
			local b = fit.b
			local sp = cam:WorldToScreenPoint(b.c + b.rot * magic.Vector3(
					i % 2 == 0 and -b.half.x or b.half.x, i % 4 < 2 and -b.half.y or
					b.half.y, i < 4 and -b.half.z or b.half.z))
			x0, y0, x1, y1 = math.min(x0, sp.x), math.min(y0, sp.y),
					math.max(x1, sp.x), math.max(y1, sp.y)
		end
		log:info(string.format("kit: frame %s on the screen x %.3f...%.3f, y " ..
				"%.3f...%.3f, yaw %g%s", fit.key, x0, x1, y0, y1, fit.yaw % 360,
				C.fblend and ", blending" or ""))
	end
	-- [KIT_SHIP_VIEW] A chase view's distance from what it looks at
	if C.chase_dist then
		log:info(string.format("kit: camera %.2f m behind", C.chase_dist))
	end
	if C.chase_dist or C.fp_follow then
		-- ([KIT_CHASE_HEADING] its turn and the body's as drawn)
		log:info(string.format("kit: chase yaw %.2f, the body's %s", C.chase_yaw or
				C.yaw, C.draw_yaw and string.format("%.2f", C.draw_yaw) or "none"))
	end
	-- [KIT_COMPONENTS] What a vehicle's numbers are compared by
	local v = C.s and type(C.s.vel) == "table" and C.s.vel
	if v then
		log:info(string.format("kit: vehicle speed %.4f,%.4f,%.4f, yaw %.3f", v[1], v[2], v[3],
				tonumber(C.s.yaw) or 0))
	end
	-- [KIT_MOVING_OBJECTS] The time they were stepped at, and as drawn this frame:
	-- the time, the body's feet and each moving object's node
	if C.draw_t then
		local d = C.draw or p
		local parts = {string.format("kit: moving: stepped at %.3f, drawn at %.3f, drawn "
				.. "feet %.4f,%.4f,%.4f, offset of the shared time %.3f", C.last_t or 0,
				C.draw_t, d[1], d[2], d[3], C.clock_off or 0)}
		for _, o in ipairs(C.moving_nodes) do
			local n = replicate.main_scene:GetNode(o.node)
			if n then
				local a, q = n.position, n.rotation
				parts[#parts + 1] = string.format("%d node %.4f,%.4f,%.4f turn "
						.. "%.5f,%.5f,%.5f,%.5f", o.id, a.x, a.y, a.z, q.w, q.x, q.y, q.z)
			end
		end
		-- [KIT_VEHICLE_MOVEMENTS] and the steered entities' nodes (a turret)
		for _, o in ipairs(C.ctl and type(C.ctl.steered) == "table" and C.ctl.steered or {}) do
			local n = P.nodes[o[1]]
			if n then
				local a, q = n.node.worldPosition, n.node.worldDirection
				parts[#parts + 1] = string.format("%d entity %.4f,%.4f,%.4f facing %.4f,%.4f,%.4f",
						o[1], a.x, a.y, a.z, q.x, q.y, q.z)
			end
		end
		log:info(table.concat(parts, "; "))
	end
end
magic.SubscribeToEvent("command_seq:kit_body", log_body)
-- [KIT_COMPONENTS] For a drive: "event kit_body_in <ms>", the same that much later, a
-- key still held (a page's held key is one step of its sequence)
local body_logs = {}
magic.SubscribeToEvent("command_seq:kit_body_in", function(_, data)
	body_logs[#body_logs + 1] = buildat.get_time_us() + tonumber(data:GetString("Param")) * 1000
end)

-- ---- The controls: the movement's file, the signals as they come
local function signal(key, v)
	local par = params()
	if key == "shake" then
		local a = tonumber(v.amount) or 0
		-- [KIT_FEEDBACK_EFFECTS] From a place: weaker with the distance
		local far = tonumber(par.shake_far) or 0
		if type(v.at) == "table" and far > 0 and O.camera then
			local p = O.camera.worldPosition
			local dx, dy, dz = p.x - (tonumber(v.at[1]) or 0), p.y -
					(tonumber(v.at[2]) or 0), p.z - (tonumber(v.at[3]) or 0)
			local near = tonumber(par.shake_near) or 0
			local d = math.sqrt(dx * dx + dy * dy + dz * dz)
			a = a * math.max(0, math.min(1, (far - d) / math.max(far - near, 1e-3)))
			log:info(string.format("kit: camera shake from %.1f m", d))
		end
		C.shake = math.max(C.shake, a)
		log:info("kit: camera shake " .. tostring(a))
	elseif key == "fov" then
		local to = tonumber(v.value) or 0
		if to <= 0 then
			to = tonumber(par.fov) or 75
		end
		C.fov_tween = {from = C.fov or tonumber(par.fov) or 75, to = to,
			t = 0, len = math.max(0, tonumber(v.time) or tonumber(par.fov_time) or
				0.3)}
		log:info("kit: camera fov " .. to .. " over " .. C.fov_tween.len .. " s")
	elseif key == "glitch" then
		C.glitch_s = math.max(0, tonumber(v.seconds) or 0)
		C.glitch = C.glitch_s
		log:info("kit: camera glitch " .. C.glitch_s .. " s")
	elseif key == "tint" then
		C.flash, C.flash_color = 1, tostring(v.color or "#ffffff")
		log:info("kit: camera tint " .. C.flash_color)
	elseif key == "camera" then
		log:info("kit: camera mode " .. camera_mode())
	end
end

-- [RACER_FEEL] (2) A client part's shake (the header's kit.shake): the server's
-- shake input's, this frame (the engine's frame number; C.placed the frame the
-- camera was last placed in)
function M.shake(amount)
	local a = math.max(0, math.min(5, tonumber(amount) or 0))
	if a <= 0 or not O.camera then
		return
	end
	signal("shake", {amount = a})
	local f = magic.time.frameNumber
	if C.placed == f then
		-- Placed already this frame: moved now as place_camera moves it
		local function jitter(k)
			return (math.random() * 2 - 1) * k
		end
		local node = O.camera
		node.position = node.position + magic.Vector3(jitter(a * 0.3), jitter(a * 0.3),
				jitter(a * 0.3))
		node.rotation = node.rotation * magic.Quaternion(0, 0, jitter(a * 4))
		log:info(string.format("kit: a client part's shake %g, the camera moved in " ..
				"frame %d", a, f))
	else
		C.shake_frame = f
		log:info(string.format("kit: a client part's shake %g in frame %d", a, f))
	end
end

-- [KIT_FREE_PREFAB] The controls' free objects ({boxes, x, y, z, yaw, pitch, roll,
-- id, node, links}...) and each boxes name's boxes in its object's frame, as the
-- server's body meets them ([KIT_AIRSHIPS] a copy with its own voxels: a new name
-- each rebuild).
-- simplified: the names a rebuild left behind stay in object_boxes till the client
-- goes, a few hundred bytes each [KIT_MOVING_OBJECTS] C.links by entity: what moves each one that
-- moves; C.moving_nodes their voxel nodes
local object_boxes = {}
C.links, C.moving_nodes = {}, {}
local function update_turned()
	local l = {}
	local list = C.ctl and C.ctl.objects
	local links, nodes = {}, {}
	C.turned_by = {}
	for _, o in ipairs(type(list) == "table" and list or {}) do
		local li = type(o[10]) == "table" and #o[10] > 0 and o[10] or nil
		if li then
			links[o[8]] = li
			nodes[#nodes + 1] = {id = o[8], node = o[9], links = li}
		end
		if object_boxes[o[1]] then
			l[#l + 1] = {o[2], o[3], o[4], o[5], o[6], o[7], object_boxes[o[1]], o[8], li}
		end
	end
	-- [KIT_VEHICLE_MOVEMENTS] the steered ones that are no free object: their nodes
	-- moved as an object's members are
	-- ([KIT_STILL_FRAMES] C.may_go: some may start by the clock alone, not one
	-- that its own track alone moves: its keys bring a frame)
	C.may_go = next(links) ~= nil
	local st = C.ctl and C.ctl.steered
	for _, o in ipairs(type(st) == "table" and st or {}) do
		if type(o[2]) == "table" and #o[2] > 0 then
			links[o[1]] = o[2]
			C.may_go = C.may_go or #o[2] > 1
		end
	end
	-- (what was moved and is no more goes back in M.moving_tick)
	C.gone_nodes = C.gone_nodes or {}
	for _, o in ipairs(C.moving_nodes) do
		C.gone_nodes[o.node] = o
	end
	for _, o in ipairs(nodes) do
		local was = C.gone_nodes[o.node]
		if was then
			o.rest, o.sx, o.sy, o.sz, o.sw, o.sa, o.sb, o.sc = was.rest, was.sx, was.sy, was.sz,
					was.sw, was.sa, was.sb, was.sc
			C.gone_nodes[o.node] = nil
		end
	end
	C.links, C.moving_nodes = links, nodes
	C.turned = MV.turned(l)
	for _, t in ipairs(C.turned) do
		C.turned_by[t.id] = t
	end
	C.pose_world = MV.world{turned = C.turned}
end

-- ---- [KIT_MOVING_OBJECTS] The shared time: the server's now and then ("kit:clock",
-- ms and its rate), the network's delay in it held low (each client draws a little
-- behind the server, by its own delay; what matters is that a step and the server's
-- stepping of it share its stamp).
-- simplified: no round trip measured: two clients differ by the difference of their
-- delays, a matter of how a deck's phase looks from outside
buildat.sub_packet("kit:clock", function(data)
	local t, rate = data:match("^(%S+) (%S+)")
	t, rate = tonumber(t), tonumber(rate)
	if not t or not rate then
		return
	end
	local s = t / 1000 - buildat.get_time_us() / 1e6 * rate
	local off = C.clock_off
	if not off or rate ~= C.clock_rate or math.abs(s - off) > 0.5 then
		C.clock_off, C.clock_rate = s, rate
		log:info(string.format("kit: the shared time is %.3f", t / 1000))
	elseif s > off then
		C.clock_off = off + (s - off) * 0.5
	else
		C.clock_off = off + (s - off) * 0.05
	end
end, 3600) -- (once a second while anything can move: no frame by it)

-- [KIT_VEHICLE_MOVEMENTS] A steered one's keys (move.lua's M.tracks), as kit.cpp's
-- send_tracks: "<id> <gen> <t> <x> <y> <z> <yaw> <pitch> <roll>...;..." (a new gen
-- starts it over); kept for 5 s. ([KIT_STILL_FRAMES] ten a second also of one that
-- stands: a frame only where the last key is elsewhere)
C.track_gen = {}
buildat.sub_packet("kit:track", function(data)
	for part in data:gmatch("[^;]+") do
		local nums = {}
		for v in part:gmatch("%S+") do
			nums[#nums + 1] = tonumber(v)
		end
		local id, gen = nums[1], nums[2]
		if id and gen then
			local k = MV.tracks[id]
			if C.track_gen[id] ~= gen or not k then
				k = {}
				MV.tracks[id] = k
				C.track_gen[id] = gen
				log:info("kit: a track for entity " .. id)
			end
			local was = k[#k]
			for i = 3, #nums - 6, 7 do
				k[#k + 1] = {nums[i], nums[i + 1], nums[i + 2], nums[i + 3], nums[i + 4],
					nums[i + 5], nums[i + 6]}
			end
			for i = 2, 7 do
				if not was or was[i] ~= k[#k][i] then
					M.wake()
					break
				end
			end
			local last = k[#k] and k[#k][1] or 0
			local drop = 0
			while drop + 2 < #k and k[drop + 2][1] < last - 5000 do
				drop = drop + 1
			end
			if drop > 0 then
				local n = {}
				for i = drop + 1, #k do
					n[#n + 1] = k[i]
				end
				MV.tracks[id] = n
			end
		end
	end
end, 3600)

local function shared_time()
	return (C.clock_off or 0) + buildat.get_time_us() / 1e6 * (C.clock_rate or 1)
end

-- [KIT_RECORDS] (ui.lua's running kit/stopwatch times) nil before the first
-- kit:clock
function M.shared_time()
	return C.clock_off and shared_time()
end

-- [KIT_AIRSHIPS] The free object a ray meets first, where it is drawn now: {id,
-- t, cell, normal, dir} (move.lua's W:ray_objects, in its frame), centre (the
-- cell's middle in the world, a Vector3) and rot (its turn, a Quaternion); nil none
function M.object_target(origin, dir, len)
	if not C.pose_world or not C.turned or #C.turned == 0 then
		return nil
	end
	if C.draw_t then
		C.pose_world:pose_at(C.draw_t)
	end
	local t, ob, cell, n, ld = C.pose_world:ray_objects(origin.x, origin.y, origin.z,
			dir.x, dir.y, dir.z, len)
	if not t then
		return nil
	end
	local R = ob.R
	local c = {ob.x + R[1] * cell[1] + R[2] * cell[2] + R[3] * cell[3],
		ob.y + R[4] * cell[1] + R[5] * cell[2] + R[6] * cell[3],
		ob.z + R[7] * cell[1] + R[8] * cell[2] + R[9] * cell[3]}
	local w, x, y, z = MV.matrix_quat(R)
	return {id = ob.id, t = t, cell = cell, normal = n, dir = ld,
		centre = magic.Vector3(c[1], c[2], c[3]), rot = magic.Quaternion(w, x, y, z)}
end

-- A node's "kit_frame" and "kit_parent" (0: none), read again only once the server
-- has changed the node (module.lua drops n.fp then: [KIT_3D_GAINS_1] (4z38) a read
-- through the sandbox for each of a scene's nodes each frame was 10 ms of a frame)
function frame_parent(n)
	if not n.fp then
		local v = n.node:GetVar("kit_frame")
		local w = n.node:GetVar("kit_parent")
		local fp = {v:IsEmpty() and 0 or v:GetInt(), w:IsEmpty() and 0 or w:GetInt()}
		-- ([KIT_STUNTS_PERF] a node's frame or parent changed: every node's
		-- links_kept found again)
		local was = n.fp_was
		if was and (was[1] ~= fp[1] or was[2] ~= fp[2]) then
			C.fp_gen = (C.fp_gen or 0) + 1
		end
		n.fp, n.fp_was = fp, fp
	end
	return n.fp[1], n.fp[2]
end

-- [KIT_TABLE_IN_WORLD] Whether a click may reach entity id by the chairs, as
-- the server's chair_reach has it: from a chair with a view, what is at its table
-- alone; standing, nothing at a table that is its chairs' only
function M.chair_reach(id)
	local ch, view = M.chair(), M.chair_view()
	local n = P.nodes[id]
	if not n or not view and (M.no_body() or type(n.show) == "table" and n.show.chair) then
		return true
	end
	for _ = 1, 17 do
		if not n then
			break
		end
		if view and (id == view.at or id == view.frame) then
			return true
		elseif not view and type(n.show) == "table" and n.show.chairs then
			return ch ~= nil and ch.at == id
		end
		id = select(2, frame_parent(n))
		n = P.nodes[id]
	end
	return not view
end

-- What moves an entity's node: its own object's links, those of what it is under, or
-- a body's deck ("kit_frame", kit_play.cpp's place_player); nil: nothing
function M.links_of(id, n)
	if not next(C.links) then
		return nil
	end
	if C.links[id] then
		return C.links[id]
	end
	local pid, parent = frame_parent(n)
	if pid == 0 then
		pid = parent
	end
	for _ = 1, 16 do
		if pid == 0 then
			return nil
		end
		if C.links[pid] then
			return C.links[pid]
		end
		local pn = P.nodes[pid]
		if not pn then
			return nil
		end
		local _, pp = frame_parent(pn)
		pid = pp
	end
	return nil
end

-- [KIT_STUNTS_PERF] M.links_of kept per node till the links, the node, the
-- nodes there or any node's frame or parent change (a walk up its parents
-- for each of a scene's nodes each frame was ~1.8 ms of a Stunts lap's).
-- simplified: a frame or parent changed is seen as frame_parent reads it
-- again, the nodes after it that frame at the next
local function links_kept(id, n)
	local k = n.lk_key
	if not (k and k[1] == C.links and k[2] == n.fp and k[3] == P.nodes_gen and
			k[4] == C.fp_gen) then
		n.lk = M.links_of(id, n)
		n.lk_key = {C.links, n.fp, P.nodes_gen, C.fp_gen}
	end
	return n.lk
end

-- A link's change at the draw's time, once a frame: where its origin is (xt, yt,
-- zt) and the world's turn it makes round it, l.D (move.lua's link_at's) and as a
-- quaternion (qw, qx, qy, qz). ([KIT_ENT_PERF] plain numbers: a Quaternion made or
-- multiplied in the sandbox is ~8 us, and placing a moving node took some 20)
local function link_now(l)
	if l.now_t ~= C.draw_t then
		local xt, yt, zt, D, wp, wy, wr, ky, kp, kr = MV.link_at(l, C.draw_t)
		l.now_t = C.draw_t
		-- ([KIT_3D_GAINS_1] (4z38) l.ver: a new one only as it moves; place_moving
		-- leaves a node be while none of its links has)
		local was = l.was or {}
		if was[1] == xt and was[2] == yt and was[3] == zt and was[4] == wp and
				was[5] == wy and was[6] == wr and was[7] == ky and was[8] == kp and
				was[9] == kr then
			return l
		end
		l.was, l.ver = {xt, yt, zt, wp, wy, wr, ky, kp, kr}, (l.ver or 0) + 1
		-- ([KIT_VEHICLE_MOVEMENTS] steered: its parent's frame, its track's turn there,
		-- all in D)
		l.xt, l.yt, l.zt, l.D = xt, yt, zt, D
		l.qw, l.qx, l.qy, l.qz = MV.matrix_quat(D)
	end
	return l
end

-- A place at rest, as the links have it now
local function moved_xyz(links, x, y, z)
	for _, l in ipairs(links) do
		link_now(l)
		local D, dx, dy, dz = l.D, x - l[1], y - l[2], z - l[3]
		x = l.xt + D[1] * dx + D[2] * dy + D[3] * dz
		y = l.yt + D[4] * dx + D[5] * dy + D[6] * dz
		z = l.zt + D[7] * dx + D[8] * dy + D[9] * dz
	end
	return x, y, z
end
local function moved_point(links, x, y, z)
	return magic.Vector3(moved_xyz(links, x, y, z))
end

-- ([KIT_ENT_PERF] a node's turn written through one Quaternion kept for it, its
-- numbers set: a new one is ~8 us in the sandbox)
local TURN = magic.Quaternion(1, 0, 0, 0)
local function set_turn(node, w, x, y, z)
	TURN.w, TURN.x, TURN.y, TURN.z = w, x, y, z
	node.rotation = TURN
end
-- (a read float against the double written: other than it, past a float's error)
local function differs(a, b)
	local d = a - b
	return (d < 0 and -d or d) > 1e-6 * ((b < 0 and -b or b) + 1)
end
local function rest_moved(rec, p, q)
	return not rec.sx or differs(p.x, rec.sx) or differs(p.y, rec.sy) or
			differs(p.z, rec.sz) or differs(q.w, rec.sw) or differs(q.x, rec.sa) or
			differs(q.y, rec.sb) or differs(q.z, rec.sc)
end

-- A node (rec: what is kept of it: n, or a row's) where its links have it now. What
-- it rests at is what the server last set (a value not the one written here): the
-- server's nodes stay at rest, and nothing but this moves them.
-- simplified: a node the server moves during play under a moving object (a kit/mover
-- on a deck) comes through the client's SmoothedTransform, whose blend reads as a new
-- rest here. The way out is a rest in a variable as a body has it, or a client that
-- can take the smoothing off a node (no binding for it yet).
-- [KIT_ENT_PERF] The node is read (~4 us a property) only as the server has changed
-- it (P.changed, nid its node's id; each frame without replicate.take_changed) and
-- for READ_ON frames after each read that found it set or changed, as its
-- SmoothedTransform blends it. What was written is kept as numbers (rec.sx... and
-- rec.moved, the frame's P.moved_frame) for module.lua's draw, not read back
local READ_ON = 3
local function place_moving(rec, node, links, nid)
	local same = rec.rest and rec.lk == links
	local ch = P.changed and P.changed[nid]
	local set = false
	if not (rec.rest and P.changed) or ch or (rec.reread or 0) > 0 then
		local p, q = node.position, node.rotation
		if not rec.rest or rest_moved(rec, p, q) then
			rec.rest, same, set = {p.x, p.y, p.z, q.w, q.x, q.y, q.z}, false, true
			rec.reread = READ_ON
		else
			rec.reread = ch and READ_ON or (rec.reread or 1) - 1
		end
	end
	-- (where it was put, while neither its rest nor a link has moved since: a
	-- barrel at rest, a deck stopped)
	rec.vers = same and rec.vers or {}
	for i, l in ipairs(links) do
		link_now(l)
		same = same and rec.vers[i] == l.ver
		rec.vers[i] = l.ver
	end
	-- (rec.parked: nothing moved it this frame, for module.lua's still())
	rec.moved, rec.parked = P.moved_frame, same
	if same then
		return
	end
	if not C.link_moved then
		C.link_moved = true
		M.wake(nil, "movers") -- (seen first by a look ten times a second: moving_tick())
	end
	rec.lk = links
	local r = rec.rest
	local x, y, z = moved_xyz(links, r[1], r[2], r[3])
	-- (each link's turn over it: l.q * turn)
	local w, a, b, c = r[4], r[5], r[6], r[7]
	for _, l in ipairs(links) do
		local lw, lx, ly, lz = l.qw, l.qx, l.qy, l.qz
		w, a, b, c = lw * w - lx * a - ly * b - lz * c, lw * a + lx * w + ly * c - lz * b,
				lw * b - lx * c + ly * w + lz * a, lw * c + lx * b - ly * a + lz * w
	end
	-- ([VECTOR_NAMES] a table where a Vector3 goes: no sandbox value made; the turn
	-- only as it changes, a unit going straight keeping it to the bit)
	node.position = {x = x, y = y, z = z}
	if set or w ~= rec.sw or a ~= rec.sa or b ~= rec.sb or c ~= rec.sc then
		set_turn(node, w, a, b, c)
	end
	rec.sx, rec.sy, rec.sz, rec.sw, rec.sa, rec.sb, rec.sc = x, y, z, w, a, b, c
end

-- No longer moved: at rest, unless the server has since set it
local function place_rest(rec, node)
	local p, q = node.position, node.rotation
	local r = rec.rest
	if not rest_moved(rec, p, q) then
		node.position = {x = r[1], y = r[2], z = r[3]}
		set_turn(node, r[4], r[5], r[6], r[7])
	end
	rec.rest, rec.moved, rec.parked = nil, nil, nil
end

-- Each frame, first: the time everything is drawn at; each moved node there
function M.moving_tick()
	P.moved_frame = (P.moved_frame or 0) + 1
	-- ([KIT_STILL_FRAMES] what the frame before moved; all at rest: looked at
	-- ten times a second, a track may wait and go on)
	if C.link_moved then
		M.wake(nil, "movers")
	elseif C.may_go then
		M.wake(0.1, "movers")
	end
	C.link_moved = false
	if not next(C.links) and not next(C.gone_nodes or {}) and not C.were_moving then
		C.draw_t = nil
		return
	end
	local any = next(C.links) ~= nil
	C.draw_t = any and shared_time() or nil
	C.were_moving = any
	if any then
		C.pose_world:pose_at(C.draw_t)
	end
	-- ([KIT_STUNTS_PERF] the nodes something moves or moved, C.mt: found among
	-- every node again once the links, the nodes or a frame or parent change,
	-- else among those the server changed (module.lua's P.changed); a walk of
	-- every node each frame was ~1.5 ms of a Brimstone Stunts lap)
	local k = C.mt_key
	if not (P.changed and k and k[1] == C.links and k[2] == P.nodes_gen and
			k[3] == C.fp_gen) then
		C.mt = {}
		for id, n in pairs(P.nodes) do
			if links_kept(id, n) or n.rest or n.body_rest_s then
				C.mt[id] = n
			end
		end
		C.mt_key = {C.links, P.nodes_gen, C.fp_gen}
	else
		for nid in pairs(P.changed) do
			local id = P.by_nid[nid]
			local n = id and P.nodes[id]
			if n and (links_kept(id, n) or n.rest or n.body_rest_s) then
				C.mt[id] = n
			end
		end
	end
	for id, n in pairs(C.mt) do
		local links = links_kept(id, n)
		-- A body on a deck: its rest in "kit_rest" (kit_play.cpp's place_player)
		if links and frame_parent(n) ~= 0 then
			local rs = n.node:GetVar("kit_rest"):GetString()
			if rs ~= n.body_rest_s then
				local x, y, z = rs:match("^(%S+) (%S+) (%S+)$")
				n.body_rest_s = rs
				n.body_rest = x and magic.Vector3(tonumber(x), tonumber(y), tonumber(z)) or nil
			end
			if n.body_rest then
				local r = n.body_rest
				local x, y, z = moved_xyz(links, r.x, r.y, r.z)
				n.node.position = {x = x, y = y, z = z}
			end
		else
			n.body_rest, n.body_rest_s = nil, nil
			if links then
				place_moving(n, n.node, links, n.nid)
			elseif n.rest then
				place_rest(n, n.node)
			end
		end
		if not (links or n.rest or n.body_rest_s) then
			C.mt[id] = nil
		end
	end
	for _, o in ipairs(C.moving_nodes) do
		local node = replicate.main_scene:GetNode(o.node)
		if node then
			place_moving(o, node, o.links, o.node)
		end
	end
	for id, o in pairs(C.gone_nodes or {}) do
		local node = replicate.main_scene:GetNode(id)
		if node and o.rest then
			place_rest(o, node)
		end
		C.gone_nodes[id] = nil
	end
end

-- For players.lua: a body's place at rest, what a moved point is as drawn; the time
function M.rest_position(n)
	return n.body_rest or n.node.position
end
function M.moved_body(id, n, at)
	local links = M.links_of(id, n)
	return links and C.draw_t and moved_point(links, at.x, at.y, at.z) or at
end
function M.draw_time()
	return C.draw_t
end

buildat.sub_packet("kit:object_boxes", function(data)
	local name, list = data:match("^(%S+) (.*)$")
	local b = list and network.parse_json(list)
	if type(b) == "table" then
		object_boxes[name] = b
		log:info("kit: object boxes " .. name .. ": " .. #b / 6)
		update_turned()
	end
end)

buildat.sub_packet("kit:controls", function(data)
	local c = network.parse_json(data)
	if type(c) ~= "table" then
		return
	end
	local had = C.ctl
	local was_free = M.pointer_free()
	-- [KIT_PAUSE_ALONE] (for a drive)
	if (c.paused == true) ~= (had ~= nil and had.paused == true) then
		log:info("kit: the scene " .. (c.paused and "paused" or "runs"))
	end
	C.ctl = c
	C.on = true
	-- [WEB_FRAME_CAP] (sandbox.lua takes it off at leaving the game)
	if buildat.max_fps then
		buildat.max_fps(tonumber(params().max_fps) or 0)
	end
	P.controlled = true
	C.classes = {}
	update_turned()
	local m = move()
	if m and type(m.src) == "string" and (m.src ~= C.src or m.type ~= C.type) then
		-- [KIT_PLANE] stage 4: with move.lua's math, as box.c's define runs it
		local ok, def = buildat.eval("return function(math) " .. m.src .. "\nend",
				tostring(m.type) .. ".movement")
		if ok and type(def) == "function" then
			ok, def = pcall(def, copy(MV.math))
		end
		if ok and type(def) == "table" and type(def.step) == "function" then
			C.def, C.src, C.type, C.failed, C.slow = def, m.src, m.type, false, false
			log:info("kit: the movement " .. tostring(m.type))
		else
			C.def, C.src, C.type = nil, nil, nil
			log:warning("kit: the movement " .. tostring(m.type) ..
					" does not load: " .. tostring(def))
		end
	elseif not m then
		C.def, C.src, C.type = nil, nil, nil
	end
	-- The signals: each counted, the new ones played
	local sig = type(c.signals) == "table" and c.signals or {}
	for k, v in pairs(sig) do
		if type(v) == "table" then
			local seen = C.signals[k]
			if had and (not seen or seen.n ~= v.n) then
				C.signals[k] = v
				signal(k, v)
			end
			C.signals[k] = v
		end
	end
	-- ([KIT_SPECTATE_CAMERA] one gone, a Stop's or another scene's: none, as a
	-- camera_target or a mode left over would stay)
	for k in pairs(C.signals) do
		if sig[k] == nil then
			C.signals[k] = nil
		end
	end
	if was_free ~= M.pointer_free() and O.capture then
		O.capture(true)
	end
	log:info("kit: controls: camera " .. camera_mode() .. ", pointer " ..
			(M.pointer_free() and "cursor" or "crosshair") .. ", movement " ..
			tostring(m and m.type or "none") .. (M.seated() and ", seat " ..
			M.seated() or "") .. (c.plane and ", plane " .. (c.horizontal and "y " or "z ") ..
			tostring(c.plane) or ""))
	-- [KIT_PLAYER_PARAMS] the view's and the movement's numbers as they change
	-- (a player's own parameters among them)
	local p, mp = params(), m and type(m.params) == "table" and m.params or {}
	local view = string.format("distance %s, fov %s, offset %s,%s,%s, frame %s, " ..
			"gravity %s", tostring(p.distance), tostring(p.fov), tostring(p.offset_x),
			tostring(p.offset_y), tostring(p.offset_z), tostring(p.camera_frame),
			tostring(mp.gravity))
	if view ~= C.view_logged then
		C.view_logged = view
		log:info("kit: controls: view " .. view)
	end
end)

-- ---- Effects: Kit's render path (kit_effects.xml), on a viewport of
-- the play view; off while none is on. [KIT_LIGHTING] On the lighting's
-- path (environment.lua's: physical's HDR), made again when it changes
function M.viewport(scene, cam)
	local vp = magic.Viewport:new(scene, cam)
	M.lit_viewport(vp, "play", function(rp)
		rp:Append(magic.cache:GetResource("XMLFile", "kit/kit_effects.xml"))
		rp:SetEnabled("KitEffects", false)
		C.rp, C.rp_on = rp, false
	end)
	return vp
end

local function hex_color(s)
	local r, g, b, a = tostring(s or ""):match(
			"^#(%x%x)(%x%x)(%x%x)(%x?%x?)$")
	if not r then
		return nil
	end
	return tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255,
			a ~= "" and tonumber(a, 16) / 255 or 1
end

local function effects(dt)
	if not C.rp then
		return
	end
	local par = params()
	C.flash = math.max(0, C.flash - dt)
	C.glitch = math.max(0, C.glitch - dt)
	local tr, tg, tb, ta = hex_color(par.tint)
	ta = (ta or 0) * (tonumber(par.tint_amount) or 0)
	if C.flash > 0 then
		local fr, fg, fb = hex_color(C.flash_color)
		if fr then
			tr, tg, tb, ta = fr, fg, fb, math.max(ta, 0.6 * C.flash)
		end
	end
	local vig = tonumber(par.vignette) or 0
	local blur = tonumber(par.blur) or 0
	local glitch = math.max(tonumber(par.glitch) or 0, C.glitch_s > 0 and
			C.glitch / C.glitch_s or 0)
	if C.flash > 0 or C.glitch > 0 or glitch > 0.001 then
		M.wake(nil, "controls")
	end
	local on = ta > 0.001 or vig > 0.001 or blur > 0.001 or glitch > 0.001
	if on ~= C.rp_on then
		C.rp_on = on
		C.rp:SetEnabled("KitEffects", on)
		log:info("kit: effects " .. (on and "on" or "off"))
	end
	if on then
		C.rp:SetShaderParameter("KitTint", magic.Color(tr or 0, tg or 0,
				tb or 0, ta))
		C.rp:SetShaderParameter("KitFx", magic.Color(vig, blur, glitch,
				buildat.get_time_us() % 100000000 / 1000000))
	end
end

-- ---- Input: the keys (input.lua's actions), the stick, the touch bar's,
-- the gamepad's
local key = M.key_down

local function walking()
	if O.walking then
		return O.walking()
	end
	return not E.editing or M.view() == "walk"
end

local function paused()
	return (O.paused and O.paused()) or ui_utils.mouse_look_paused()
end

-- [KIT_WALKER_FRAME] kit/controls' camera_frame: "object" turns the view with the
-- deck under the body: C.tilt the turn from level to the deck's up, eased; nil
-- level (the world's). Only its tilt: the mouse's yaw stays the world's heading on
-- a static object, so nothing jumps on entering; [KIT_MOVING_OBJECTS] one turning
-- round its own up adds that to C.yaw.
-- [KIT_STUNTS] (G12) "body": toward the predicted state's s.up (a unit vector the
-- step sets: a car round a loop), past upside down: C.tilt carried on from the
-- last frame's by the shortest turn between their ups (from level the shortest
-- turn is undefined upside down), pulled back to the shortest from level while
-- the up is above the horizon (no twist left once level). The heading (s.yaw,
-- the chase's) is the body's in that frame.
local function qmul(a, b)
	return {a[1] * b[1] - a[2] * b[2] - a[3] * b[3] - a[4] * b[4],
		a[1] * b[2] + a[2] * b[1] + a[3] * b[4] - a[4] * b[3],
		a[1] * b[3] - a[2] * b[4] + a[3] * b[1] + a[4] * b[2],
		a[1] * b[4] + a[2] * b[3] - a[3] * b[2] + a[4] * b[1]}
end
local function qnorm(q)
	local l = math.sqrt(q[1] * q[1] + q[2] * q[2] + q[3] * q[3] + q[4] * q[4])
	return {q[1] / l, q[2] / l, q[3] / l, q[4] / l}
end
-- (w, x, y, z: the shortest turn from unit a to unit b; nil: opposite)
local function qarc(a, b)
	local w = 1 + a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
	if w < 1e-9 then
		return nil
	end
	return qnorm({w, a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3],
		a[1] * b[2] - a[2] * b[1]})
end
local function qup(q)
	-- (q's turn of (0, 1, 0))
	local w, x, y, z = q[1], q[2], q[3], q[4]
	return {2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)}
end
local function update_tilt(dt)
	local nx, ny, nz = 0, 1, 0
	local heading = nil
	local body = params().camera_frame == "body"
	local su = body and C.s and type(C.s.up) == "table" and C.s.up
	if su and tonumber(su[1]) and tonumber(su[2]) and tonumber(su[3]) then
		nx, ny, nz = su[1], su[2], su[3]
	end
	if params().camera_frame == "object" and C.s and C.s.frame then
		for _, o in ipairs(C.turned or {}) do
			if o.id == C.s.frame then
				nx, ny, nz = o.R[2], o.R[5], o.R[8]
				-- [KIT_MOVING_OBJECTS] An object turning under the body: the view with it
				if o.links then
					heading = {o.id, math.atan2(o.R[3], o.R[9]) * 180 / PI}
				end
			end
		end
	end
	if heading and C.heading and C.heading[1] == heading[1] then
		C.yaw = C.yaw + ((heading[2] - C.heading[2] + 180) % 360 - 180)
	end
	C.heading = heading
	local u = C.up or {0, 1, 0}
	local k = 1 - math.exp(-dt / 0.15)
	u = {u[1] + (nx - u[1]) * k, u[2] + (ny - u[2]) * k, u[3] + (nz - u[3]) * k}
	local l = math.sqrt(u[1] * u[1] + u[2] * u[2] + u[3] * u[3])
	-- (an up turned round at once: the new one)
	u = l > 1e-6 and {u[1] / l, u[2] / l, u[3] / l} or {nx, ny, nz}
	C.up = u
	if u[2] > 0.9999999 then
		C.tilt, C.body_q = nil, nil
		return
	end
	if body then
		local q = C.body_q or {1, 0, 0, 0}
		local a = qarc(qup(q), u)
		q = a and qnorm(qmul(a, q)) or q
		local level = u[2] > 0 and qarc({0, 1, 0}, u)
		if level then
			local d = q[1] * level[1] + q[2] * level[2] + q[3] * level[3] + q[4] * level[4]
			local s = d < 0 and -1 or 1
			local kk = k * u[2]
			q = qnorm({q[1] + (s * level[1] - q[1]) * kk, q[2] + (s * level[2] - q[2]) * kk,
				q[3] + (s * level[3] - q[3]) * kk, q[4] + (s * level[4] - q[4]) * kk})
		end
		C.body_q = q
		C.tilt = magic.Quaternion(q[1], q[2], q[3], q[4])
		return
	end
	-- Round up x u, the half angle's: the shortest way from up to u
	local w, x, z = 1 + u[2], u[3], -u[1]
	local q = math.sqrt(w * w + x * x + z * z)
	C.tilt = magic.Quaternion(w / q, x / q, 0, z / q)
end

-- The heading the view looks along in the world: its yaw, or under a tilt where
-- that forward goes, level. move.lua's W:walk_on takes it back onto the deck
local function view_yaw()
	if not C.tilt then
		return C.yaw
	end
	local a = C.yaw * PI / 180
	local f = C.tilt * magic.Vector3(math.sin(a), 0, math.cos(a))
	return math.atan2(f.x, f.z) * 180 / PI
end

-- The input yaw: the view's (a top-down camera's own; [KIT_PLANE] a side camera's
-- the way the body faces, gather()'s)
local function input_yaw()
	if camera_mode() == "top_down" then
		-- ([KIT_CAMERA_FRAME] a framed one's as turned, frame_turn)
		return C.fit and C.fit.yaw or tonumber(params().yaw) or 0
	end
	if camera_mode() == "side" then
		return C.face or 90
	end
	return view_yaw()
end

-- [KIT_CTF] Whether this player is dead and waiting to respawn (their
-- kit/health's shared "waiting"): they stay where they fell (the server
-- steps them so too) and Kit's HUD says so
function M.waiting()
	local me = P.nodes[P.you]
	local v = me and me.node:GetVar("kit:waiting")
	return v ~= nil and not v:IsEmpty() and v:GetString() == "true"
end

-- [KIT_LOBBY_OUT_OF_PLAY] Whether this player is out of play: waiting, or
-- in a kit/lobby's lobby or result (their pose's flag 4, the server's)
local function own_flags()
	local me = P.nodes[P.you]
	local v = me and me.node:GetVar("kit_pose")
	return v and not v:IsEmpty() and
			tonumber(v:GetString():match("^%S+ %S+ %S+ (%S+)")) or 0
end
function M.out_of_play()
	return M.waiting() or own_flags() % 8 >= 4
end
-- [KIT_CLIENT_REACT] (9) Out of play with the body kept drawn here (a
-- kit/lobby's keep_own_body: the pose's flag 8): no spectating
function M.own_body_kept()
	return own_flags() % 16 >= 8 and not M.waiting()
end

local go_next = nil -- a target to send in the next step
-- [KIT_SHIP] For a drive, what a gunman and a helmsman do by their keys, as drawn
-- here: "event kit_aim <id> [<speed> <gravity> [fire]]" turns the turret ridden at
-- that entity (0: off), its facing on its parent against the target's place there
-- (raised by a shot's fall at that speed and gravity); "kit: aimed at <id>" once
-- within a degree, and with "fire" its trigger held while within it. "event kit_steer <x> <z>" ("off": off) steers the vehicle
-- ridden there, slowing to stop on it; "kit: steered to <x> <z>" within 3 m, slow
local function angles(v)
	return math.deg(math.atan2(v.x, v.z)),
			-math.deg(math.atan2(v.y, math.sqrt(v.x * v.x + v.z * v.z)))
end

local function drive_aid(f, r)
	local vn = M.riding() and P.nodes[M.riding()]
	if not vn then
		return f, r
	end
	local n = vn.node
	if C.steer then
		local p = n.position
		local px, pz = p.x, p.z
		local s = C.steer
		local dx, dz = s.x - px, s.z - pz
		local dist = math.sqrt(dx * dx + dz * dz)
		local fw = n.rotation * magic.Vector3(0, 0, 1)
		-- (its speed along it as drawn, over a tenth of a second at least)
		local now = buildat.get_time_us() / 1e6
		if not s.pt then
			s.px, s.pz, s.pt, s.along = px, pz, now, 0
		elseif now - s.pt >= 0.1 then
			s.along = ((px - s.px) * fw.x + (pz - s.pz) * fw.z) / (now - s.pt)
			s.px, s.pz, s.pt = px, pz, now
		end
		local along = s.along
		if dist < 3 and math.abs(along) < 0.7 then
			if not s.done then
				s.done = true
				log:info(string.format("kit: steered to %.1f %.1f (%.2f m off)", s.x, s.z, dist))
			end
			return 0, 0
		end
		local want = math.min(7, dist * 0.4)
		local hy = angles(fw)
		local err = (math.deg(math.atan2(dx, dz)) - hy + 180) % 360 - 180
		return (want - along) * 0.5, err / 20
	end
	local gn = C.gun and P.nodes[C.gun.id]
	if not gn then
		return f, r
	end
	local pv = n:GetVar("kit_parent")
	local pn = P.nodes[pv:IsEmpty() and 0 or pv:GetInt()]
	local q = pn and pn.node.rotation or magic.Quaternion(1, 0, 0, 0)
	local inv = magic.Quaternion(q.w, -q.x, -q.y, -q.z)
	local to = gn.node.position - n.position
	if C.gun.speed > 0 then
		local t = to:Length() / C.gun.speed
		to = to + magic.Vector3(0, 0.5 * C.gun.gravity * t * t, 0)
	end
	local wy, wp = angles(inv * to)
	local y, p = angles(inv * (n.rotation * magic.Vector3(0, 0, 1)))
	local dy, dp = (wy - y + 180) % 360 - 180, wp - p
	if math.abs(dy) < 1 and math.abs(dp) < 1 then
		if not C.gun.done then
			C.gun.done = true
			log:info(string.format("kit: aimed at %d (%.2f, %.2f degrees off)", C.gun.id, dy, dp))
		end
	else
		C.gun.done = false
	end
	-- (up is W: its pitch falls)
	return -dp / 15, dy / 15, C.gun.fire and C.gun.done
end

magic.SubscribeToEvent("command_seq:kit_aim", function(_, data)
	local id, speed, g, fire = data:GetString("Param"):match(
			"^(%d+)%s*([%d.]*)%s*([%d.]*)%s*(%a*)$")
	id = tonumber(id) or 0
	C.gun = id > 0 and {id = id, speed = tonumber(speed) or 0, gravity = tonumber(g) or 0,
		fire = fire == "fire"} or nil
	log:info("kit: aiming at " .. id)
end)

magic.SubscribeToEvent("command_seq:kit_steer", function(_, data)
	local x, z = data:GetString("Param"):match("^(%-?[%d.]+) (%-?[%d.]+)$")
	C.steer = x and {x = tonumber(x), z = tonumber(z)} or nil
	log:info("kit: steering to " .. data:GetString("Param"))
end)

-- [KIT_PLAY_HINTS] The movement's hints for an app's help line: its
-- movement.help (the keys) or touch_help (a touchscreen's), {{keys, what,
-- input}...}, keys as key_text's {key:<action>}, input f, r, jump or down.
-- Each item is gone once its input was used in play, kept on this client
-- per movement type (Kit's storage kit_hints, "<type> <input>" lines).
-- kit.movement_help() -> "keys: what  ..." ("" all used), nil: none declared
local HINTS = nil
local function hints()
	if not HINTS then
		HINTS = {}
		for ty, k in (buildat.storage_read("kit_hints") or ""):gmatch("(%S+) (%S+)") do
			HINTS[ty] = HINTS[ty] or {}
			HINTS[ty][k] = true
		end
	end
	return HINTS
end
local function hint_used(ty, k)
	local h = hints()
	h[ty] = h[ty] or {}
	if h[ty][k] then
		return
	end
	h[ty][k] = true
	local l = {}
	for t, ks in pairs(h) do
		for i in pairs(ks) do
			l[#l + 1] = t .. " " .. i
		end
	end
	local ok, err = buildat.storage_write("kit_hints", table.concat(l, "\n"))
	log:info("kit: the hint of " .. ty .. "'s " .. k .. " used" ..
			(ok and "" or ", not kept: " .. tostring(err)))
end
function M.movement_help()
	-- [KIT_RTS] (4z37zzo) a camera alone: [KIT_RTS_PLAYTEST_1] its keys in
	-- rts.lua's Getting started window, no line ([KIT_NO_BODY] body false:
	-- nothing to walk)
	if M.no_body() then
		return ""
	end
	if M.chair() then
		return TOUCH and "Exit: get up" or M.key_text("{key:exit}: get up  Esc: menu")
	end
	local m, list = move(), decl()[TOUCH and "touch_help" or "help"]
	if not m or type(list) ~= "table" then
		return nil
	end
	local used, out = hints()[tostring(m.type)] or {}, {}
	for _, it in ipairs(list) do
		if type(it) == "table" and type(it[1]) == "string" and
				type(it[2]) == "string" and not used[it[3]] then
			out[#out + 1] = M.key_text(it[1]) .. ": " .. it[2]
		end
	end
	return table.concat(out, "  ")
end

local function gather()
	local f, r, jump, down = 0, 0, 0, 0
	if walking() and not paused() and not M.out_of_play() and
			not (ui_utils.clicks_wanted() and
			not M.looking()) then
		-- [KIT_VEHICLE_MOVEMENTS] down (an airship's descent)
		if key("down") then down = 1 end
		if key("forward") then f = f + 1 end
		if key("back") then f = f - 1 end
		if key("right") then r = r + 1 end
		if key("left") then r = r - 1 end
		if key("jump") or M.key_press("jump") then
			jump = 1
		end
		-- The gamepad's left stick (its y down)
		r = r + M.pad_axis(0)
		f = f - M.pad_axis(1)
		if C.stick then
			r = r + C.stick.r
			if (decl().touch or "stick") ~= "drive" then
				f = f + C.stick.f
			end
		end
		f = f + C.gas
		-- [KIT_TOUCH_THUMBS] the movement's touch_axes, held
		f = f + (C.touch_axis.f or 0)
		r = r + (C.touch_axis.r or 0)
		if C.touch_jump or C.touch_held.jump then
			jump = 1
		end
		-- [KIT_TOUCH_SEAT_BUTTONS] the movement's buttons, held
		if C.touch_held.down then
			down = 1
		end
	end
	local fire
	f, r, fire = drive_aid(f, r)
	if fire then
		jump = 1
	end
	f = math.max(-1, math.min(1, f))
	r = math.max(-1, math.min(1, r))
	-- [KIT_PLANE] The side camera looks along +z: left and right go along x, the
	-- body facing the way it last went (yaw 90: +x, 270: -x); forward and back,
	-- across the plane, go nowhere ([KIT_PLANE] stage 4: a movement's raw_keys
	-- takes them as they are, a bike's throttle and lean)
	if camera_mode() == "side" and not M.riding() and decl().raw_keys ~= true then
		if r ~= 0 then
			C.face = r > 0 and 90 or 270
		end
		f, r = math.abs(r), 0
	end
	local i = {f = fmt(f, 3), r = fmt(r, 3), yaw = fmt(input_yaw() % 360, 2),
		jump = jump, go = 0, tx = 0, ty = 0, tz = 0, down = down}
	if go_next then
		i.go, i.tx, i.ty, i.tz = 1, fmt(go_next[1], 2), fmt(go_next[2], 2),
				fmt(go_next[3], 2)
		go_next = nil
	end
	-- [KIT_CLIENT_REACT] (10) out of play, the step told (as kit_play.cpp's on_input_u
	-- tells the server's)
	if M.out_of_play() then
		i.out_of_play = true
	end
	if C.oop_said ~= (i.out_of_play == true) then
		C.oop_said = i.out_of_play == true
		log:info("kit: the steps' input: out of play " .. tostring(C.oop_said))
	end
	-- [KIT_AUTO_JUMP] the movement's auto_jump (kit/walker's): all, or
	-- touchscreen on a touch client; a touch builder's Walk view always
	local m = move()
	local aj = m and type(m.params) == "table" and m.params.auto_jump
	if aj == "all" or (TOUCH and (aj == "touchscreen" or
			(E.editing and M.view() == "walk"))) then
		i.auto = 1
	end
	if C.auto_said ~= (i.auto == 1) then
		C.auto_said = i.auto == 1
		log:info("kit: auto jump " .. (C.auto_said and "on" or "off"))
	end
	-- [KIT_PLAY_HINTS] the inputs used in play, of a movement with hints
	if m and not E.editing and (decl().help or decl().touch_help) then
		for _, k in ipairs({"f", "r", "jump", "down"}) do
			if i[k] ~= 0 then
				hint_used(tostring(m.type), k)
			end
		end
	end
	C.last_i = i
	return i
end

-- ---- Click to move: a click on the ground goes there, on an object
-- walks to it and uses it ([KIT] stage 4h); a simple path when the
-- movement plans one (its plan(w, from, to, p))
local function clicks_move()
	return decl().click == true
end
M.clicks_move = clicks_move

local function go_to(target)
	local m = move()
	local w = world()
	C.route = nil
	if C.def and type(C.def.plan) == "function" and m and
			m.params.path == "simple" then
		local ok, route = pcall(C.def.plan, w, pos_of(C.s), target, m.params)
		if ok and type(route) == "table" and #route > 0 then
			C.route = route
			log:info("kit: a path of " .. #route .. " steps")
		end
	end
	if C.route then
		go_next = table.remove(C.route, 1)
	else
		go_next = target
	end
	C.going = true
	log:info(string.format("kit: going to %.2f,%.2f,%.2f", target[1],
			target[2], target[3]))
end

-- A click the movement takes: true
local function move_click(x, y, left)
	if not left or not clicks_move() or not C.s then
		return false
	end
	local o, d = M.pointer_ray(x, y)
	local id, et = M.pick_entity(o, d, 64)
	local w = world()
	local t = w:ray(o.x, o.y, o.z, d.x, d.y, d.z, 128)
	if id and (not t or et <= t + 0.05) then
		local p = P.nodes[id].node.position
		C.use_at = {id = id, x = p.x, z = p.z}
		go_to({p.x, p.y - 0.5, p.z})
		return true
	end
	if not t then
		return false
	end
	C.use_at = nil
	go_to({o.x + d.x * t, o.y + d.y * t, o.z + d.z * t})
	return true
end

-- The next leg, the use on arrival
local function route_tick()
	if not C.s or C.s.target or go_next then
		return
	end
	if C.route and #C.route > 0 then
		go_next = table.remove(C.route, 1)
		return
	end
	C.route = nil
	if C.going then
		-- There, or given up (the body's arrivals say which)
		C.going = false
		local p = pos_of(C.s) or {0, 0, 0}
		log:info(string.format("kit: stopped at %.2f,%.2f,%.2f", p[1], p[2],
				p[3]))
	end
	if C.use_at then
		local p = pos_of(C.s)
		local dx, dz = p[1] - C.use_at.x, p[3] - C.use_at.z
		if dx * dx + dz * dz < 4 * 4 then
			log:info("kit: arrived at " .. C.use_at.id)
			M.use(C.use_at.id)
		end
		C.use_at = nil
	end
end

-- [KIT_RTS] For rts.lua: the zoom (the wheel's, a pinch's), the touch stick
-- ({f, r}, nil: none), the player's team's name ("" none), the steps sent
function M.view_zoom()
	return C.zoom
end
function M.touch_stick()
	return C.stick
end
function M.my_team()
	return C.ctl and type(C.ctl.team) == "string" and C.ctl.team or ""
end
-- [KIT_RTS] under fog of war (kit:controls' fog): rts.lua darkens
function M.fog_on()
	return C.ctl ~= nil and C.ctl.fog == true
end
function M.steps_sent()
	return C.seq
end
function M.controls_paused()
	return paused()
end
-- [KIT_RTS_PLAYTEST_1] kit/controls' parameters (rts.lua's help)
function M.controls_params()
	return params()
end

-- The app's click, or the movement's ([KIT_RTS] a tap with the rts camera
-- rts.lua's)
local function click(x, y, left)
	-- [KIT_SPECTATE] the clicks pick whom to watch (players.lua; not the rts
	-- camera's)
	if camera_mode() ~= "rts" and M.spectate_click(left) then
		return
	end
	-- [KIT_REPORT] then a client part's own board (module.lua's part_click)
	if left and M.part_click(M.pointer_ray(x, y)) then
		return
	end
	if camera_mode() == "rts" then
		return M.rts_tap(x, y, left, TOUCH)
	end
	if move_click(x, y, left) then
		return
	end
	if O.act then
		O.act(x, y, left)
	end
end

-- [KIT_PART_DRAG] The left button or a finger going down in play: whether a
-- client part has it till it lifts (module.lua's part_press), after a
-- spectator's pick as the click; at(): its pixels each frame
function M.play_press(x, y, at)
	return not (camera_mode() ~= "rts" and M.spectating() or paused() or
			ui_utils.clicks_wanted()) and M.part_press(x, y, at)
end

magic.SubscribeToEvent("MouseButtonUp", function(_, data)
	if not TOUCH and data:GetInt("Button") == magic.MOUSEB_LEFT then
		M.part_up()
	end
end)

magic.SubscribeToEvent("MouseButtonDown", function(_, data)
	-- ([KIT_RTS] the rts camera's clicks are rts.lua's; P.press: a client
	-- part has the pointer)
	if not C.on or TOUCH or E.editing or paused() or ui_utils.clicks_wanted() or
			not O.act or camera_mode() == "rts" or M.part_has() then
		return
	end
	local b = data:GetInt("Button")
	if b ~= magic.MOUSEB_LEFT and b ~= magic.MOUSEB_RIGHT then
		return
	end
	local x, y = nil, nil
	if M.pointer_free() then
		local mp = magic.input:GetMousePosition()
		x, y = mp.x, mp.y
		-- [KIT_UI_COMPONENTS] a UI button's, not the world's
		if M.over_ui(x, y) then
			return
		end
	end
	-- (the crosshair's: from the screen's middle by the mouse's moves, C.hold
	-- (Update), the view still)
	C.hold = not x and {0, 0} or nil
	if b == magic.MOUSEB_LEFT and M.play_press(x, y, function()
		if C.hold then
			local w, h = magic.ui.root.width, magic.ui.root.height
			return w * magic.ui.scale / 2 + C.hold[1], h * magic.ui.scale / 2 + C.hold[2]
		end
		local mp = magic.input:GetMousePosition()
		return mp.x, mp.y
	end) then
		return
	end
	click(x, y, b == magic.MOUSEB_LEFT)
end)

-- [KIT_TOUCH_THUMBS] (4) The zoom the player chose, kept per camera mode and
-- movement ("<mode>:<type> <zoom>" lines in Kit's storage kit_zoom: the game's
-- on this client), so a race, a round or a rejoin starts where they left it.
-- Written half a second after the last change (zoom_tick)
local ZOOMS = nil
local function zoom_key()
	return camera_mode() .. ":" .. tostring(C.type or "none")
end
local function zooms()
	if not ZOOMS then
		ZOOMS = {}
		for k, v in (buildat.storage_read("kit_zoom") or ""):gmatch("(%S+) (%S+)") do
			ZOOMS[k] = tonumber(v)
		end
	end
	return ZOOMS
end
local function set_zoom(z)
	C.zoom = math.max(0.3, math.min(3, z))
	zooms()[C.zoom_key or zoom_key()] = C.zoom
	C.zoom_save = buildat.get_time_us() + 500000
end
local function zoom_tick()
	local k = zoom_key()
	if k ~= C.zoom_key then
		C.zoom_key = k
		C.zoom = zooms()[k] or 1
		log:info(string.format("kit: the zoom %.3f for %s", C.zoom, k))
	end
	if C.zoom_save and buildat.get_time_us() > C.zoom_save then
		C.zoom_save = nil
		local l = {}
		for key, v in pairs(zooms()) do
			l[#l + 1] = key .. " " .. string.format("%.3f", v)
		end
		local ok, err = buildat.storage_write("kit_zoom", table.concat(l, "\n"))
		log:info(string.format("kit: the zoom %.3f kept for %s", C.zoom, k) ..
				(ok and "" or ", not: " .. tostring(err)))
	elseif C.zoom_save then
		M.wake((C.zoom_save - buildat.get_time_us()) / 1e6)
	end
end

magic.SubscribeToEvent("MouseWheel", function(_, data)
	-- ([KIT_RTS] the rts camera's with Shift moves its cut: rts.lua's)
	-- ([KIT_UI_INPUT_GATE] over the UI a list's: kit.pointer_ui)
	if not C.on or E.editing or paused() or camera_mode() == "first_person" or
			camera_mode() == "rts" and magic.input:GetQualifierDown(magic.QUAL_SHIFT) or
			M.pointer_ui() or P.press then
		return
	end
	-- ([KIT_WHEEL_TRACKPAD] by the notch, the web's in tenths: a trackpad's
	-- many small events zoom as far as a notch's)
	local w = data:GetInt("Wheel")
	local notches = math.max(-10, math.min(10, M.wheel_left.web and w / 10 or w))
	set_zoom(C.zoom * 0.9 ^ notches)
end)

local function exit_seat()
	if M.seated() then
		log:info("kit: leaving the seat")
		buildat.send_packet("kit:exit", "")
	end
end

-- [KIT_INPUT_ACTIONS] "use": the object pointed at used (a left click's
-- use, never its dig), within the app's reach past the camera's distance
local function use_pointed()
	if not C.s or E.editing then
		return
	end
	local o, d = M.pointer_ray()
	local b = M.body_pos()
	local far = b and math.sqrt((o.x - b.x) ^ 2 + (o.y - b.y - 1.5) ^ 2 +
			(o.z - b.z) ^ 2) or 0
	local t = M.play_target(o, d, 6 + (far > 1 and far or 0))
	local l = t and t.left
	if l and l.kind == "use" then
		M.use(l.id)
	elseif l and l.kind == "refused" then
		M.refused(l.why)
	end
end
M.on_pad_press("exit", function() if C.on then exit_seat() end end)
M.on_pad_press("use", function() if C.on then use_pointed() end end)

magic.SubscribeToEvent("KeyDown", function(_, data)
	if not C.on or paused() then
		return
	end
	local k = data:GetInt("Key")
	if M.keys_ui(k) then
		return
	end
	if M.key("exit", k) then
		exit_seat()
	elseif M.key("use", k) and not data:GetBool("Repeat") then
		use_pointed()
	end
end)

-- ---- The pointer
local function screen()
	local sc = magic.ui.scale
	return magic.ui.root.width * sc, magic.ui.root.height * sc
end

function M.pointer_ray(x, y)
	local node = O.camera
	local cam = node:GetComponent("Camera")
	local w, h = screen()
	local aim = C.aim
	local ob = C.aim_obj and C.turned_by and C.turned_by[C.aim_obj[1]]
	if ob then
		if C.draw_t then
			C.pose_world:pose_at(C.draw_t)
		end
		local R, a = ob.R, C.aim_obj
		aim = magic.Vector3(ob.x + R[1] * a[2] + R[2] * a[3] + R[3] * a[4],
				ob.y + R[4] * a[2] + R[5] * a[3] + R[6] * a[4],
				ob.z + R[7] * a[2] + R[8] * a[3] + R[9] * a[4])
		-- (straight from the camera, wherever it looks)
		if not x then
			local o = node.worldPosition
			return o, (aim - o):Normalized()
		end
	end
	if not x and aim then
		local sp = cam:WorldToScreenPoint(aim)
		x, y = sp.x * w, sp.y * h
	elseif not x then
		if M.pointer_free() and not TOUCH then
			local mp = magic.input:GetMousePosition()
			x, y = mp.x, mp.y
		else
			x, y = w / 2, h / 2
		end
	end
	local o, d = M.screen_ray(x, y, node, cam)
	-- [KIT_PLANE] A side camera's from a hair inside the plane's layer: what is
	-- clipped in front of it is not met, a voxel of the layer is (to dig), and a
	-- free cell of it is placed in against what is behind it.
	-- simplified: a solid cell of the layer pointed at has no place (before its
	-- face is off the plane)
	local pz = camera_mode() == "side" and plane_z()
	if pz and d.z > 1e-6 and o.z < pz - 0.499 then
		o = o + d * ((pz - 0.499 - o.z) / d.z)
	end
	return o, d
end

-- [KIT_PLANE] A side camera's aim (hands.lua's shots): from the body's eye to where
-- the pointer meets the plane, along it (nil: no side camera)
function M.side_aim()
	local pz = plane_z()
	if camera_mode() ~= "side" or not C.draw or not pz then
		return nil
	end
	local o, d = M.pointer_ray()
	if d.z < 1e-6 then
		return nil
	end
	local t = (pz - o.z) / d.z
	local v = magic.Vector3(o.x + d.x * t - C.draw[1], o.y + d.y * t - C.draw[2] -
			(tonumber(body_decl().eye) or 1.5487), 0)
	return v:Length() > 1e-6 and v:Normalized() or nil
end

function M.body_pos()
	return C.draw and magic.Vector3(C.draw[1], C.draw[2], C.draw[3]) or nil
end

-- [KIT_ZONE_SHAPES] The body's spheres as the zones meet them (its movement's
-- s.spheres from the feet, 8 at most): {{x, y, z, r}...} in the world as drawn
function M.body_spheres()
	local s, out = C.s, {}
	if not C.draw or type(s) ~= "table" or type(s.spheres) ~= "table" then
		return out
	end
	for i, c in ipairs(s.spheres) do
		local x, y, z, r = type(c) == "table" and tonumber(c[1]), type(c) == "table" and
				tonumber(c[2]), type(c) == "table" and tonumber(c[3]),
				type(c) == "table" and tonumber(c[4])
		if i > 8 then
			break
		end
		if x and y and z and r and r > 0 then
			out[#out + 1] = {C.draw[1] + x, C.draw[2] + y, C.draw[3] + z, r}
		end
	end
	return out
end

-- [KIT_CLIENT_REACT] (1) This client's own predicted body as the zones meet
-- it (move.lua's zone_body, the server's body_shape: its step's spheres, else
-- a movement.zone = "box" body's box, else its point); nil: none yet. A
-- seat's rider: nil too (the server meets the seat's point, not predicted
-- here). M.zone_math: move.lua's zone shapes and tests (module.lua's
-- update_zones)
M.zone_math = MV
function M.zone_body()
	local feet = pos_of(C.s)
	if not feet or not MV or M.riding() then
		return nil
	end
	return MV.zone_body(feet, C.s.spheres, decl().zone == "box" and body_decl() or nil)
end

-- [KIT_SPECTATE_CAMERA] The feet the camera follows (the body's, a watched
-- player's, a camera_target's less half a body); nil before the first view
function M.camera_follows()
	return C.follow and magic.Vector3(C.follow[1], C.follow[2], C.follow[3]) or nil
end

-- ---- The touchscreen ([FP_TOUCH] 3, floorplanner's walking)
local function touch_kind()
	if M.seated() then
		return M.chair() and "tap" or decl().touch or "drive"
	end
	-- ([KIT_NO_BODY] body false: taps, no stick nor Jump; rts.lua pans by
	-- the stick)
	return params().body == false and "tap" or decl().touch or "stick"
end

-- ([KIT_UI_INPUT_GATE] the touch bars are windows: kit.over_ui's)
local function on_ui(x, y)
	return paused() or M.over_ui(x, y)
end

-- [KIT_TOUCH_THUMBS] A thumb's button side, UI pixels: a pitch (a button's
-- edge to the same edge of the next) of 12 mm less the stacks' 4 px gap, at
-- a phone's 160 CSS pixels an inch (a CSS pixel about as big to the eye on
-- any screen: app.cpp's apply_ui_scale; natively under BUILDAT_TOUCH=1 one
-- to a device pixel). The 12 mm: the user's phone, 2026-11-19, alpha.46's
-- buttons in a wide landscape (address bar shown), edge to edge; 16 mm
-- before was too big in portrait
local THUMB_PITCH_MM, THUMB_GAP = 12, 4
local function thumb()
	local density = tonumber(buildat.display_density and buildat.display_density()) or 1
	local css = magic.ui.scale / math.max(0.1, density)
	return math.floor(THUMB_PITCH_MM / 25.4 * 160 / css) - THUMB_GAP
end

-- A row of buttons {label, pressed or nil, released} at the lower right,
-- y up from the bottom; [KIT_TOUCH_THUMBS] side s: a column of them s wide,
-- each s high ({..., half = true}: half that), in parent (default the root)
local function button_row(list, y, least, s, parent)
	local bar = (parent or magic.ui.root):CreateChild("Window")
	bar:SetVar("kit_bar", "1")
	bar.defaultStyle = K.STYLE
	bar:SetStyleAuto()
	bar:SetLayout(s and magic.LM_VERTICAL or magic.LM_HORIZONTAL, THUMB_GAP,
			magic.IntRect(6, 6, 6, 6))
	bar:SetAlignment(magic.HA_RIGHT, magic.VA_BOTTOM)
	bar:SetPosition(-8, -y)
	bar.opacity = 0.92
	bar.visible = #list > 0
	for _, b in ipairs(list) do
		local btn = bar:CreateChild("Button")
		btn:SetStyleAuto()
		btn.minHeight = least or 24
		local t = btn:CreateChild("Text")
		t:SetStyleAuto()
		t:SetText(b[1])
		t:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		btn.minWidth = math.max(least or 0, t.width + 16)
		if s then
			btn:SetFixedSize(s, b.half and math.floor(s / 2) or s)
			-- (a fifth of the side, less where the label is wider)
			local px = math.max(8, math.floor(s / 5))
			t:SetFontSize(px)
			if t.width > s - 10 then
				t:SetFontSize(math.max(8, math.floor(px * (s - 10) / t.width)))
			end
		end
		btn:SetName("touch bar " .. b[1])
	end
	if s then
		-- (a column no wider than its buttons: the labels' widths before
		-- their font was set widened it)
		bar:SetFixedWidth(s + 12)
	end
	-- (pressed and released by the finger: touch_button)
	C.rows[#C.rows + 1] = {bar = bar, list = list}
	return bar
end

-- [KIT_TOUCH_THUMBS] The bars' button under x, y (pixels) {label, pressed or
-- nil, released}, nil: none. A press is the finger's that made it, not the
-- button's under it (the phone test of 2026-11-19: Gas held, the finger slid
-- off it and lifted, stayed pressed): pressed as it goes down, released as
-- that finger lifts wherever it is (Urho3D's Button lets go as the finger
-- leaves it and sends no Released for a finger lifted off it), so two
-- fingers hold two buttons, each its own. The second value: its side,
-- "left" (the touch_axes stack) or "right"
local function touch_button(x, y)
	local sc = magic.ui.scale
	for _, row in ipairs(C.rows) do
		local bar = row.bar
		local list = bar.visible and (not row.outer or row.outer.visible) and row.list
		for i = 1, list and bar:GetNumChildren() or 0 do
			local btn = bar:GetChild(i - 1)
			local p, s = btn.screenPosition, btn.size
			if x / sc >= p.x and y / sc >= p.y and x / sc < p.x + s.x and
					y / sc < p.y + s.y then
				return list[i], bar == C.lbar and "left" or "right"
			end
		end
	end
	return nil
end

local function labels(list)
	local l = {}
	for i, b in ipairs(list) do
		l[i] = b[1]
	end
	return table.concat(l, ", ")
end

-- [KIT_TOUCH_SEAT_BUTTONS] The movement's touch_buttons {{label, input}...}
-- (input jump or down; (4z37i) a third "low": under Gas, lowest), nil: none
-- declared
local function touch_buttons()
	local tb = decl().touch_buttons
	if type(tb) ~= "table" then
		return nil
	end
	local l = {}
	for _, b in ipairs(tb) do
		if type(b) == "table" and type(b[1]) == "string" and
				(b[2] == "jump" or b[2] == "down") then
			l[#l + 1] = {b[1], b[2], low = b[3] == "low"}
		end
	end
	return l
end

-- [KIT_TOUCH_THUMBS] The movement's touch_axes {{label, "f" | "r", value}...}:
-- a stack at the lower left, top to bottom, each holding that input at that
-- value (-1 to 1) while pressed, on top of the stick's
local function touch_axes()
	local l = {}
	for _, b in ipairs(type(decl().touch_axes) == "table" and decl().touch_axes or {}) do
		if type(b) == "table" and type(b[1]) == "string" and
				(b[2] == "f" or b[2] == "r") and tonumber(b[3]) then
			l[#l + 1] = {b[1], b[2], math.max(-1, math.min(1, tonumber(b[3])))}
		end
	end
	return l
end

-- [KIT_PHONE_EDITING] stage 4b: edit, the editor's touch mode walking
-- (wr, the world's rect in pixels): the movement's own buttons only, at
-- the world's lower right; (4z37i) in play's stack (thumb(), fitted to the
-- world's height)
local function make_bar(wr)
	local tb = touch_buttons()
	local tb_kind = ""
	for _, b in ipairs(tb or {}) do
		tb_kind = tb_kind .. ":" .. b[1] .. "=" .. b[2] .. (b.low and "_" or "")
	end
	local ax = touch_axes()
	for _, b in ipairs(ax) do
		tb_kind = tb_kind .. ":" .. b[1] .. "=" .. b[2] .. b[3]
	end
	local edit = wr ~= nil
	local root = magic.ui.root
	local base = touch_kind() .. (M.seated() and ":seat" or "") .. ":" ..
			M.keys_version() .. (tb and ":tb" or "") .. tb_kind ..
			(edit and ":edit" .. math.floor(wr[4]) or
			string.format(":%dx%d", root.width, root.height))
	-- [KIT_TOUCH_MENU_OWN] The game shows a button to the pause menu: the
	-- app's Menu not on the bar (but where the bars without it were found over
	-- that button: menu_under())
	local own_menu = not edit and M.own_menu_button and M.own_menu_button()
	own_menu = own_menu and own_menu .. " " .. base
	if own_menu == C.menu_under then
		own_menu = nil
	end
	C.own_menu = own_menu
	local kind = (own_menu and "own_menu:" or "") .. base
	if C.bar and C.bar_kind == kind then
		return
	end
	if C.bar then
		local kept = {}
		for _, row in ipairs(C.rows) do
			if row.menu then
				kept[#kept + 1] = row
			end
		end
		C.rows = kept
		C.bar:Remove()
		C.abar:Remove()
		C.lbar:Remove()
	end
	C.bar_kind = kind
	-- (held through the Menu alone coming or going)
	if C.bar_base ~= base then
		C.bar_base, C.touch_held, C.touch_axis = base, {}, {}
	end
	-- (the stack's order, top to bottom: rank 1 the app's and Exit, half
	-- high; 2 the movement's; 3 Brake; 4 Gas, under the thumb; 5 the
	-- movement's low ones)
	local list = {}
	if touch_kind() == "drive" then
		list[#list + 1] = {"Brake", function() C.gas = -1 end,
			function() C.gas = 0 end, rank = 3}
		list[#list + 1] = {"Gas", function() C.gas = 1 end,
			function() C.gas = 0 end, rank = 4}
	end
	if tb then
		for _, b in ipairs(tb) do
			local input = b[2]
			list[#list + 1] = {b[1], function() C.touch_held[input] = true end,
				function() C.touch_held[input] = nil end, rank = b.low and 5 or 2}
		end
	elseif touch_kind() ~= "tap" and touch_kind() ~= "drive" then
		list[#list + 1] = {"Jump", nil, function() C.touch_jump = true end, rank = 2}
	end
	if M.seated() then
		list[#list + 1] = {"Exit", nil, exit_seat, rank = 1, half = true}
	end
	for _, b in ipairs(not edit and O.buttons or {}) do
		if not (own_menu and b[1] == "Menu") then
			list[#list + 1] = {b[1], nil, b[2], rank = 1, half = true}
		end
	end
	-- [KIT_INPUT_ACTIONS] the world's actions, held while pressed: a row
	-- of their own above (the bar not reaching into the app's help line)
	local acts = {}
	for _, a in ipairs(not edit and M.world_actions() or {}) do
		local name = a.name
		acts[#acts + 1] = {a.label ~= "" and a.label or name,
			function() M.press_action(name, true) end,
			function() M.press_action(name, false) end}
	end
	local lefts = {}
	for _, b in ipairs(not edit and ax or {}) do
		local input, v = b[2], b[3]
		lefts[#lefts + 1] = {b[1], function() C.touch_axis[input] = v end,
			function() if C.touch_axis[input] == v then C.touch_axis[input] = nil end end}
	end
	-- [KIT_TOUCH_THUMBS] The thumbs' side: thumb(), less where the stack
	-- would be over 0.92 of the height (a landscape phone's; (4z37i) in
	-- edit, the world's), 40 at least
	local col = {}
	for rank = 1, 5 do
		for _, b in ipairs(list) do
			if b.rank == rank then
				col[#col + 1] = b
			end
		end
	end
	local full, half = 0, 0
	for _, b in ipairs(col) do
		if b.half then half = half + 1 else full = full + 1 end
	end
	local high = edit and wr[4] / magic.ui.scale or root.height
	local room = high * 0.92 - 16 - 12 - 4 * math.max(0, #col - 1)
	local s = math.max(40, math.floor(math.min(thumb(),
			room / math.max(1, full + half / 2))))
	C.thumb = s
	C.bar = button_row(col, 8, nil, s)
	if edit then
		C.abar = button_row({}, 8)
		C.lbar = button_row({}, 8)
	else
		-- (the world's actions over it where they fit, else beside it in
		-- as many columns as they take, the first rightmost)
		local avail = root.height * 0.92 - 16
		-- (in the bar's place with nothing on it: [KIT_TOUCH_MENU_OWN])
		local tall = #col > 0 and C.bar.height + 6 or 0
		local over = tall + 12 + #acts * (s + 4) - 4 <= avail
		local per = math.max(1, math.floor((avail - 8) / (s + 4)))
		C.abar = magic.ui.root:CreateChild("UIElement")
		C.abar:SetVar("kit_bar", "1")
		C.abar:SetAlignment(magic.HA_RIGHT, magic.VA_BOTTOM)
		C.abar:SetPosition((over or tall == 0) and -8 or -8 - C.bar.width - 6,
				over and -(8 + tall) or -8)
		C.abar.visible = #acts > 0
		local w, h = 0, 0
		for i = 1, #acts, per do
			local part = {}
			for j = i, math.min(#acts, i + per - 1) do
				part[#part + 1] = acts[j]
			end
			local col = button_row(part, 0, nil, s, C.abar)
			C.rows[#C.rows].outer = C.abar
			col:SetPosition(-w, 0)
			w, h = w + col.width + 6, math.max(h, col.height)
		end
		C.abar:SetFixedSize(math.max(0, w - 6), h)
		C.lbar = button_row(lefts, 8, nil, s)
		C.lbar:SetAlignment(magic.HA_LEFT, magic.VA_BOTTOM)
		C.lbar:SetPosition(8, -8)
	end
	C.bar_at = nil
	log:info("kit: the touch bar: " .. labels(list) .. "; the world's: " ..
			labels(acts) .. (#lefts > 0 and "; the left: " .. labels(lefts) or ""))
end

-- [KIT_TOUCH_MENU_OWN] The top element at x, y (pixels) but for Kit's own
-- touch bars (kit_bar's), which come and go by the answer
function M.under_bars(x, y)
	local hid = {}
	for _, b in ipairs({C.bar or false, C.abar or false, C.lbar or false,
			C.mbar or false}) do
		if b and b.visible then
			b.visible = false
			hid[#hid + 1] = b
		end
	end
	local _, t = M.over_ui(x, y)
	for _, b in ipairs(hid) do
		b.visible = true
	end
	return t
end

-- The bars without the Menu over the game's own button for it (three frames in
-- a row: a new bar lifts what stands on it a frame later): theirs on them
-- after all, for that button and those bars, so looked for once
local function menu_under()
	local _, x, y = M.own_menu_button()
	local under = false
	for _, b in ipairs(C.own_menu and x and {C.bar, C.abar, C.lbar} or {}) do
		local p = b.screenPosition
		under = under or b.visible and x >= p.x and y >= p.y and
				x < p.x + b.width and y < p.y + b.height
	end
	C.menu_n = under and (C.menu_n or 0) + 1 or 0
	if under then
		M.wake()
	end
	if C.menu_n >= 3 then
		C.menu_under = C.own_menu
		log:info("kit: the game's own Menu button under the touch bars: Kit's stays")
	end
end

-- [KIT_UI_COVER] A cover came up: what a finger or the mouse began on the game
-- under it ends with no tap, no drop and no order. (A bar's button: its
-- finger's till it lifts, as under a full screen)
function M.let_go()
	M.part_up("a cover is up")
	M.press_let_go()
	M.rts_let_go()
	for _, g in pairs(C.fingers) do
		if g.stick then
			C.stick = nil
		end
		if not g.btn then
			g.ui, g.stick = true, nil
		end
	end
	C.pinch = nil
end

-- [KIT_TEXT_PLACEHOLDER] The on-screen control an action is on in play, as
-- make_bar() labels it (nil: none), for kit.key_text's {key:<action>} on
-- a touchscreen: the movement's touch_buttons and touch_axes,
-- Gas and Brake, Jump, Exit, the world's actions; the stick for walking
function M.touch_label(id)
	local kind = touch_kind()
	if id == "use" then
		return "Tap"
	elseif id == "exit" then
		return M.seated() and "Exit" or nil
	end
	local tb = touch_buttons()
	for _, b in ipairs(tb or {}) do
		if b[2] == id then
			return b[1]
		end
	end
	if id == "jump" then
		return not tb and kind ~= "tap" and kind ~= "drive" and "Jump" or nil
	end
	local axis = ({forward = {"f", 1}, back = {"f", -1}, right = {"r", 1},
		left = {"r", -1}})[id]
	if axis then
		for _, b in ipairs(touch_axes()) do
			if b[2] == axis[1] and b[3] * axis[2] > 0 then
				return b[1]
			end
		end
		if kind == "drive" and axis[1] == "f" then
			return axis[2] > 0 and "Gas" or "Brake"
		end
		return kind ~= "tap" and "the stick" or nil
	end
	for _, a in ipairs(M.world_actions()) do
		if a.name == id then
			return a.label ~= "" and a.label or a.name
		end
	end
	return nil
end

-- [KIT_UI_COMPONENTS] Their top (UI y; nil: none): a UI component at the
-- bottom stays over them; [KIT_TOUCH_THUMBS] with x0, x1 (UI) those over
-- that stretch only (the stacks stand in the corners)
local function bars()
	return {C.bar or false, C.abar or false, C.lbar or false, C.mbar or false,
		C.app_bar or false}
end
-- [KIT_BOARD_START] The app's own bar at the screen's bottom (an element; nil:
-- none): what is framed and the game's UI keep off it as off the touch bars
function M.set_app_bar(el)
	C.app_bar = el
end
function M.touch_bar_top(x0, x1)
	local y = nil
	-- ([KIT_SCENE_PACKAGES] the Menu over a full screen too: the screen above it)
	for _, b in ipairs(bars()) do
		local p = b and b.visible and b.screenPosition
		if p and (not x0 or (p.x < x1 and p.x + b.width > x0)) then
			y = math.min(y or p.y, p.y)
		end
	end
	return y
end

-- [KIT_TOUCH_HELP_JUMP] Where the touch bars begin at the lower right
-- (UI units), the leftmost of those shown; nil with none: an app's help
-- line ends before it ([KIT_TOUCH_THUMBS] and the stack at the lower left:
-- kit.touch_left_top())
function M.touch_bar_left()
	local x = nil
	for _, b in ipairs({C.bar or false, C.abar or false, C.mbar or false}) do
		if b and b.visible then
			x = math.min(x or b.screenPosition.x, b.screenPosition.x)
		end
	end
	return x
end
-- [KIT_TOUCH_THUMBS] The top and the right (UI) of the stack at the lower
-- left, nil: none
function M.touch_left_top()
	if not (C.lbar and C.lbar.visible) then
		return nil
	end
	local p = C.lbar.screenPosition
	return p.y, p.x + C.lbar.width
end

if TOUCH then
	-- [KIT_TOUCH_THUMBS] A mouse's left button on a bar's button (a touch
	-- screen with a mouse, a scripted click), not a finger's mouse the
	-- platform makes of it: none within half a second of a finger
	magic.SubscribeToEvent("MouseButtonDown", function(_, data)
		if data:GetInt("Button") ~= magic.MOUSEB_LEFT or
				buildat.get_time_us() - (C.touch_us or -1e9) < 500000 then
			return
		end
		local mp = magic.input:GetMousePosition()
		C.mouse_btn = touch_button(mp.x, mp.y)
		if C.mouse_btn and C.mouse_btn[2] then
			C.mouse_btn[2]()
		end
	end)
	magic.SubscribeToEvent("MouseButtonUp", function(_, data)
		local b = data:GetInt("Button") == magic.MOUSEB_LEFT and C.mouse_btn
		if b then
			C.mouse_btn = nil
			b[3]()
		end
	end)
	magic.SubscribeToEvent("TouchBegin", function(_, data)
		C.touch_us = buildat.get_time_us()
		if not C.on then
			return
		end
		local id, x, y = data:GetInt("TouchID"), data:GetInt("X"),
				data:GetInt("Y")
		local f = {x = x, y = y, x0 = x, y0 = y, t0 = buildat.get_time_us(),
			ui = on_ui(x, y)}
		C.fingers[id] = f
		-- [KIT_TOUCH_THUMBS] a bar's button: this finger's till it lifts
		f.btn, f.side = touch_button(x, y)
		if f.btn then
			f.ui = true
			log:info("kit: touch button " .. f.btn[1] .. " down by finger " .. id)
			if f.btn[2] then
				f.btn[2]()
			end
			return
		end
		if f.ui or (E.editing and M.view() ~= "walk") then
			f.ui = true
			return
		end
		-- [KIT_PHONE_EDITING] stage 4b: walking in the editor's touch mode,
		-- the stick in the world's lower left, a finger on the selection
		-- the editor's (editor_input.lua's walk_finger)
		local wk = E.editing and M.walk_finger(x, y)
		if wk == "edit" then
			f.ui = true
			return
		elseif wk then
			if wk == "stick" and not C.stick and touch_kind() ~= "tap" then
				f.stick = true
				C.stick = {f = 0, r = 0}
				local p = pos_of(C.s)
				log:info(string.format("kit: the stick down, the body at %s",
						p and string.format("%.2f,%.2f,%.2f", p[1], p[2], p[3]) or "none"))
			end
			return
		end
		-- ([KIT_TOUCH_THUMBS] the stick's room right of the stack at the lower
		-- left: a finger on the stack is its button's, on_ui)
		local w, h = screen()
		local lw = C.lbar and C.lbar.visible and C.lbar.width * magic.ui.scale or 0
		if not C.stick and touch_kind() ~= "tap" and x < w * 0.45 + lw and
				y > h * 0.55 then
			f.stick = true
			C.stick = {f = 0, r = 0}
			return
		end
		-- [KIT_PART_DRAG] A client part's press: a second finger ends it (the
		-- two pinch or look), the only one may be one
		local only = true
		for oid, g in pairs(C.fingers) do
			if g.press and g.press == P.press then
				M.part_up("a second finger")
				g.ui, g.moved = false, true
			end
			only = only and (oid == id or g.ui or g.stick or false)
		end
		if only and not E.editing and M.play_press(x, y, function()
			return f.x, f.y
		end) then
			f.ui, f.press = true, P.press
			return
		end
		-- [KIT_TOUCH_THUMBS] (4) A second free finger: the two pinch the zoom
		-- (a chase, top-down or side camera's, as the wheel)
		if camera_mode() ~= "first_person" and not E.editing then
			for oid, g in pairs(C.fingers) do
				if oid ~= id and not g.ui and not g.stick then
					C.pinch = {a = oid, b = id, d0 = math.max(1, math.sqrt(
						(x - g.x) ^ 2 + (y - g.y) ^ 2)), z0 = C.zoom}
					f.moved, g.moved = true, true
					break
				end
			end
		end
	end)
	magic.SubscribeToEvent("TouchMove", function(_, data)
		local f = C.fingers[data:GetInt("TouchID")]
		if not f then
			return
		end
		local x, y = data:GetInt("X"), data:GetInt("Y")
		f.x, f.y = x, y
		-- [KIT_TOUCH_THUMBS] A held button's finger slid onto another held
		-- button of its stack (Gas to Brake, Left to Right): that one's now;
		-- onto nothing, still the old one's. Only buttons held while pressed
		-- (a press handler): Jump, Exit and the app's act as they lift
		if f.btn and f.btn[2] then
			local b, side = touch_button(x, y)
			if b and b[1] ~= f.btn[1] and b[2] and side == f.side then
				local id = data:GetInt("TouchID")
				log:info(string.format("kit: touch button %s up by finger %d at %d,%d " ..
						"(slid onto %s)", f.btn[1], id, x, y, b[1]))
				f.btn[3]()
				f.btn = b
				log:info("kit: touch button " .. b[1] .. " down by finger " .. id)
				b[2]()
			end
		end
		if f.ui then
			return
		end
		if math.abs(x - f.x0) + math.abs(y - f.y0) > 8 * magic.ui.scale then
			f.moved = true
		end
		local w, h = screen()
		if f.stick then
			-- A tenth of the screen's short side is full speed
			local r = math.min(w, h) * 0.1
			C.stick.r = math.max(-1, math.min(1, (x - f.x0) / r))
			C.stick.f = math.max(-1, math.min(1, -(y - f.y0) / r))
			return
		end
		local pn = C.pinch
		local a, b = pn and C.fingers[pn.a], pn and C.fingers[pn.b]
		if a and b then
			-- (spread: nearer, as the wheel up)
			set_zoom(pn.z0 * pn.d0 / math.max(1, math.sqrt((a.x - b.x) ^ 2 +
					(a.y - b.y) ^ 2)))
			return
		end
		-- The mouse sensitivity's, at half of 0.2 (floorplanner's)
		-- ([KIT_RTS] one finger pans the rts camera)
		if camera_mode() == "rts" then
			M.rts_pan_pixels(data:GetInt("DX"), data:GetInt("DY"))
		elseif M.view_turns() then
			C.yaw = C.yaw + data:GetInt("DX") * 0.1
			C.pitch = math.max(-89, math.min(89, C.pitch + data:GetInt("DY") * 0.1))
		end
	end)
	magic.SubscribeToEvent("TouchEnd", function(_, data)
		C.touch_us = buildat.get_time_us()
		local id = data:GetInt("TouchID")
		local f = C.fingers[id]
		C.fingers[id] = nil
		if not f then
			return
		end
		if f.press and f.press == P.press then
			M.part_up()
		end
		if f.btn then
			log:info(string.format("kit: touch button %s up by finger %d at %d,%d",
					f.btn[1], id, f.x, f.y))
			f.btn[3]()
		end
		if f.stick then
			C.stick = nil
		end
		if C.pinch and (C.pinch.a == id or C.pinch.b == id) then
			C.pinch = nil
			log:info(string.format("kit: pinched the zoom to %.3f", C.zoom))
		end
		-- (the editor's touch mode walking: for a check)
		if E.editing and (f.stick or (f.moved and not f.ui)) then
			local p = pos_of(C.s)
			log:info(string.format("kit: %s let go: the body at %s, the view's yaw %.1f, pitch %.1f",
					f.stick and "the stick" or "a look", p and string.format(
					"%.2f,%.2f,%.2f", p[1], p[2], p[3]) or "none", C.yaw % 360, C.pitch))
		end
		-- A tap: the left click at the finger, in play (Kit's editor takes
		-- its own)
		if not f.ui and not f.stick and not f.moved and not f.held and
				not E.editing and buildat.get_time_us() - f.t0 < 500000 then
			click(f.x, f.y, true)
		end
	end)
end

-- The finger that points (a touchscreen's, down and not moved), held
-- still the right click; nil: none
function M.touch_finger()
	for _, g in pairs(C.fingers) do
		if not g.ui and not g.stick and not g.moved then
			if not g.held and buildat.get_time_us() - g.t0 > 500000 then
				g.held = true
				click(g.x, g.y, false)
			elseif not g.held then
				M.wake() -- ([KIT_STILL_FRAMES] a finger still sends nothing)
			end
			return g
		end
	end
	return nil
end

-- ---- The view: the camera placed each frame as the mode has it
local function body_at(dt, alpha)
	local p = pos_of(C.s)
	if not p then
		return nil
	end
	local q = C.prev or p
	-- The correction's offset goes in a tenth of a second
	local k = math.exp(-dt / 0.1)
	for i = 1, 3 do
		C.offset[i] = C.offset[i] * k
	end
	-- [KIT_MOVING_OBJECTS] On a moving deck: its own steps' place on the deck as the
	-- deck is drawn, so nothing is between the view and the deck
	local fr = C.s.frame
	local o = fr and C.draw_t and C.turned_by and C.turned_by[fr]
	if o and o.links and type(C.s.at) == "table" then
		local a = C.s.at
		local b = C.prev_frame == fr and C.prev_at or a
		local lx, ly, lz = b[1] + (a[1] - b[1]) * alpha, b[2] + (a[2] - b[2]) * alpha,
				b[3] + (a[3] - b[3]) * alpha
		local R = o.R
		return {o.x + R[1] * lx + R[2] * ly + R[3] * lz + C.offset[1],
			o.y + R[4] * lx + R[5] * ly + R[6] * lz + C.offset[2],
			o.z + R[7] * lx + R[8] * ly + R[9] * lz + C.offset[3]}
	end
	return {q[1] + (p[1] - q[1]) * alpha + C.offset[1],
		q[2] + (p[2] - q[2]) * alpha + C.offset[2],
		q[3] + (p[3] - q[3]) * alpha + C.offset[3]}
end

local function bd_h()
	return tonumber(body_decl().h) or 1.7
end

local function lerp_yaw(a, b, t)
	local d = ((b - a) % 360 + 540) % 360 - 180
	return a + d * t
end

-- [KIT_SHIP_VIEW] A seated player's lines of sight ({from, direction...}; nil:
-- none) through the craft ridden: its looks within SEE_MARGIN m of one, up to
-- SEE_LEN m ahead, drawn faded (module.lua's own_look), but for the seat and the
-- vehicle it drives (a ship's sail over the captain's view, not the gunner's cannon)
local SEE_LEN, SEE_MARGIN = 40, 0.5
local seen = {}
-- Whether a line from o along dir crosses the box of half sizes h about 0
local function crosses(o, dir, h)
	local t0, t1 = 0, SEE_LEN
	for _, k in ipairs({"x", "y", "z"}) do
		local lo, hi = -h[k] - SEE_MARGIN, h[k] + SEE_MARGIN
		if math.abs(dir[k]) < 1e-6 then
			if o[k] < lo or o[k] > hi then
				return false
			end
		else
			local a, b = (lo - o[k]) / dir[k], (hi - o[k]) / dir[k]
			if a > b then
				a, b = b, a
			end
			t0, t1 = math.max(t0, a), math.min(t1, b)
		end
	end
	return t0 <= t1
end
local function see_through(sight)
	local root = sight and craft()
	local seat = M.seated()
	local v = seat and M.vehicle_of(seat)
	local now = {}
	for id, n in pairs(root and P.nodes or {}) do
		if n.body and id ~= seat and id ~= v and not (type(n.show) == "table" and
				n.show.player) and under(root, id, n) then
			local m = n.body.worldTransform
			local q = m:Rotation()
			local inv = magic.Quaternion(q.w, -q.x, -q.y, -q.z)
			local o = inv * (sight[1] - m:Translation())
			local h = m:Scale() * 0.5
			for i = 2, #sight do
				if crosses(o, inv * sight[i], h) then
					now[id] = true
					break
				end
			end
		end
	end
	for id in pairs(seen) do
		local n = P.nodes[id]
		if n and not now[id] then
			n.see_through = nil
		end
	end
	for id in pairs(now) do
		P.nodes[id].see_through = true
	end
	seen = now
end

-- [KIT_SPECTATE_CAMERA] kit/controls' camera_target for this player (their
-- own, else everyone's): the point the camera follows or looks at, an
-- entity's (a player's body's middle as drawn, else its look's or node's
-- place) or a position; nil none, or the entity not here (another scene,
-- gone): the normal follow
local function target_point()
	local s = C.signals.camera_target
	local t = type(s) == "table" and type(s.targets) == "table" and s.targets or {}
	local v = t[tostring(P.you)]
	if v == nil then
		v = t[""]
	end
	local p, what = nil, "none"
	if type(v) == "table" then
		p = magic.Vector3(tonumber(v[1]) or 0, tonumber(v[2]) or 0, tonumber(v[3]) or 0)
		what = string.format("position %g,%g,%g", p.x, p.y, p.z)
	elseif (tonumber(v) or 0) > 0 then
		local id = tonumber(v)
		local n = P.nodes[id]
		local show = n and type(n.show) == "table" and n.show or {}
		if show.player then
			local f = M.body_at(id)
			p = f and f + magic.Vector3(0, bd_h() / 2, 0)
		elseif n then
			p = (n.look or n.node).worldPosition
		end
		what = "entity " .. id .. (p and "" or " not here")
	end
	if what ~= C.target_said then
		log:info("kit: camera target " .. what .. (p and string.format(
				" at %.2f,%.2f,%.2f", p.x, p.y, p.z) or "") ..
				(C.target_said and ", was " .. C.target_said or ""))
		C.target_said = what
	end
	return p
end

-- The view turned toward p from eye (camera_target's: the mouse's look held)
local function look_at(eye, p)
	local d = p - eye
	local l = math.sqrt(d.x * d.x + d.z * d.z)
	if l + math.abs(d.y) > 1e-3 then
		C.yaw = math.deg(math.atan2(d.x, d.z)) % 360
		C.pitch = math.max(-89, math.min(89, -math.deg(math.atan2(d.y, l))))
	end
end

-- [KIT_SIDE_LEAD] [KIT_TOP_DOWN] (6) The point the side or top_down camera
-- follows, in the view's two axes (u across the screen, v up it): the body's (bu,
-- bv) led by (lu, lv), at most half the view's half width hw and height hh off it,
-- the lead eased (most of the way in half a second); the view's middle held within
-- dead_zone of that (half of it along v). C[key .. "_at"] and C[key .. "_lead"]
-- kept between frames (log_body's)
local function follow_point(key, par, dt, bu, bv, lu, lv, hw, hh)
	lu = math.max(-hw / 2, math.min(hw / 2, lu))
	lv = math.max(-hh / 2, math.min(hh / 2, lv))
	local lead = C[key .. "_lead"] or {lu, lv}
	local k = 1 - math.exp(-dt / 0.15)
	lead = {lead[1] + (lu - lead[1]) * k, lead[2] + (lv - lead[2]) * k}
	C[key .. "_lead"] = lead
	local bx, by = bu + lead[1], bv + lead[2]
	local dz = tonumber(par.dead_zone) or 0
	local f = C[key .. "_at"]
	if not f or math.abs(bx - f[1]) > 30 or math.abs(by - f[2]) > 30 then
		f = {bx, by}
	end
	f[1] = math.max(bx - dz, math.min(bx + dz, f[1]))
	f[2] = math.max(by - dz * 0.5, math.min(by + dz * 0.5, f[2]))
	C[key .. "_at"] = f
	return f
end

-- [KIT_CHASE_HEADING] Behind the way the body points as drawn (no 30 Hz
-- steps), lag seconds behind it, at most half a turn a second: a spin
-- does not whip the view round. The heading, not the way it goes: in
-- reverse the view stays behind the nose. Another's body followed
-- (a target, spectating, own false): the turn kept. The view's yaw (C.yaw:
-- the input's and the body drawn) set and returned.
-- simplified: that body's own heading if a spectator wants it
local function follow_heading(dt, lag, own)
	if own then
		local want = C.draw_yaw or tonumber(C.s.yaw)
		local was = C.chase_yaw or want
		local d = ((want - was) % 360 + 540) % 360 - 180
		local most = 180 * dt
		C.chase_yaw = (was + math.max(-most, math.min(most,
				d * (1 - math.exp(-dt / lag))))) % 360
	end
	C.yaw = C.chase_yaw or C.yaw
	return C.yaw
end

-- [KIT_BOARD_GAMES] Entity v's P.nodes entry and those of the entities under it
-- (kit_parent: a client's entity nodes are all the scene's children), found
-- again once a node comes or goes or one's parent changes: C.fnodes[v], {list,
-- ids (by entity id)}, entity_box's measure kept on it
local function framed_nodes(v)
	for nid in pairs(P.changed or {}) do
		local n = P.nodes[P.by_nid[nid] or 0]
		if n then
			frame_parent(n)
		end
	end
	-- ([KIT_VIEW_FRAME] one a framed entity: kit/ui_view's beside the camera's)
	C.fnodes = C.fnodes or {}
	local k = C.fnodes[v]
	if P.changed and k and k.gen == P.nodes_gen and k.fp == C.fp_gen then
		return k
	end
	local list, ids = {}, {}
	for id, n in pairs(P.nodes) do
		local up = id
		for _ = 1, 16 do
			local pn = up ~= v and P.nodes[up]
			if not pn then
				break
			end
			up = select(2, frame_parent(pn))
		end
		if up == v then
			list[#list + 1] = n
			ids[id] = true
		end
	end
	k = {gen = P.nodes_gen, fp = C.fp_gen, list = list, ids = ids, still = 0,
		said = k and k.said, n = 0, frames = 0, since = 0}
	C.fnodes[v] = k
	return k
end

-- [KIT_PART_FRAME] Entity id's drawing may have changed (its client part's
-- kit.shapes, kit.text or a handler other than on_update ran, or its
-- e:frame_box): what frames it is measured again at once
function M.frame_stir(id)
	for _, k in pairs(C.fnodes or {}) do
		if k.ids[id] then
			k.still = 0
		end
	end
end

-- [KIT_CAMERA_FRAME] Entity v's box: [KIT_PART_FRAME] the one its client part
-- set (e:frame_box, n.fbox, in its node's frame), else its look's
-- (M.look_frame: its middle, half sides and turn), one with none what is drawn
-- under its node and those of the entities under it (a client part's drawing;
-- one with a box of its own: that), else its place; mv added round it. nil: v
-- not here.
-- What is drawn is measured (each node under them walked) at once as Kit knows
-- of a change: the server changed one of them, one came or went, M.frame_stir,
-- the screen's shape; then each frame till 10 measures in a row are alike, and
-- from there 5 times a second.
-- simplified: a part's change by plain Urho3D calls in on_update after a still
-- while is seen up to 0.2 s late (nothing tells of it)
local function entity_box(v, mv)
	local n = P.nodes[v]
	if not n then
		return nil
	end
	if n.fbox then
		local q, f = n.node.rotation, n.fbox
		return {c = n.node.worldPosition + q * magic.Vector3(f[1], f[2], f[3]),
			half = magic.Vector3(f[4], f[5], f[6]) + mv,
			rot = magic.Quaternion(q.w, q.x, q.y, q.z)}
	end
	local c, half, rot = M.look_frame(n)
	if c then
		return {c = c, half = half + mv, rot = rot}
	end
	local k = framed_nodes(v)
	local now, frame = buildat.get_time_us(), magic.time.frameNumber
	local shape = magic.ui.root.width / math.max(1, magic.ui.root.height)
	for nid in pairs(P.changed or {}) do
		if k.ids[P.by_nid[nid] or 0] then
			k.still = 0
		end
	end
	if k.shape ~= shape or not P.changed then
		k.shape, k.still = shape, 0
	end
	if not k.a or k.frame ~= frame and (k.still < 10 or now >= k.next or
			now < (C.reshaped or 0)) then
		-- (the drawables' boxes' union, as module.lua's cull walks them)
		local p = n.node.worldPosition
		local a, b = {p.x, p.y, p.z}, {p.x, p.y, p.z}
		local any = false
		local function walk(node)
			for _, kind in ipairs({"StaticModel", "CustomGeometry", "Text3D"}) do
				local d = node:GetComponent(kind)
				local bb = d and d.enabled and d.worldBoundingBox
				local lo, hi = bb and bb.min, bb and bb.max
				if lo and hi.x >= lo.x then
					local l, h = {lo.x, lo.y, lo.z}, {hi.x, hi.y, hi.z}
					for i = 1, 3 do
						a[i] = any and math.min(a[i], l[i]) or l[i]
						b[i] = any and math.max(b[i], h[i]) or h[i]
					end
					any = true
				end
			end
			for i = 0, node:GetNumChildren() - 1 do
				walk(node:GetChild(i))
			end
		end
		for _, en in ipairs(k.list) do
			local f = en.fbox
			if f then
				local q, w = en.node.rotation, en.node.worldPosition
				for i = 0, 7 do
					local o = w + q * magic.Vector3(f[1] + (i % 2 * 2 - 1) * f[4],
							f[2] + (math.floor(i / 2) % 2 * 2 - 1) * f[5],
							f[3] + (i < 4 and -1 or 1) * f[6])
					for j, x in ipairs({o.x, o.y, o.z}) do
						a[j] = any and math.min(a[j], x) or x
						b[j] = any and math.max(b[j], x) or x
					end
					any = true
				end
			else
				walk(en.node)
			end
		end
		local same = k.a ~= nil
		for i = 1, 3 do
			same = same and math.abs(a[i] - k.a[i]) < 1e-5 and
					math.abs(b[i] - k.b[i]) < 1e-5
		end
		k.a, k.b, k.still = a, b, same and k.still + 1 or 0
		k.next, k.n = now + 200000, k.n + 1
	end
	-- (a second's count said as it goes from most frames to few or back)
	if k.frame ~= frame then
		k.frame, k.frames = frame, k.frames + 1
		if now - k.since >= 1000000 then
			local still = k.n * 2 < k.frames
			if k.since > 0 and still ~= k.said then
				k.said = still
				log:info(string.format("kit: framed entity %d measured %d times in " ..
						"%d frames", v, k.n, k.frames))
			end
			k.since, k.n, k.frames = now, 0, 0
		end
	end
	local a, b = k.a, k.b
	return {c = magic.Vector3((a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2),
		half = magic.Vector3((b[1] - a[1]) / 2, (b[2] - a[2]) / 2, (b[3] - a[3]) / 2) + mv,
		rot = magic.Quaternion(1, 0, 0, 0)}
end

-- [KIT_CAMERA_FRAME] The area framed for this player: kit/controls' input
-- frame (their own, else everyone's; 0 or none: the param frame), an
-- entity's box (entity_box) or a box [x0, y0, z0, x1, y1, z1]; frame_margin
-- m added round it.
-- Returns {c, half, rot} or nil (none, the entity not here yet) and a key
-- naming it ("": none): a new key is a new framing, eased to
local function frame_box()
	local s = C.signals.frame
	local t = type(s) == "table" and type(s.targets) == "table" and s.targets or {}
	local v = t[tostring(P.you)]
	if v == nil then
		v = t[""]
	end
	if type(v) == "table" and #v ~= 6 or type(v) ~= "table" and
			(tonumber(v) or 0) <= 0 then
		v = math.floor(tonumber(params().frame) or 0)
	end
	local m = math.max(0, tonumber(params().frame_margin) or 0.5)
	local mv = magic.Vector3(m, m, m)
	if type(v) == "table" then
		local a, b = {}, {}
		for i = 1, 3 do
			local x0, x1 = tonumber(v[i]) or 0, tonumber(v[i + 3]) or 0
			a[i], b[i] = math.min(x0, x1), math.max(x0, x1)
		end
		return {c = magic.Vector3((a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2),
			half = magic.Vector3((b[1] - a[1]) / 2, (b[2] - a[2]) / 2, (b[3] - a[3]) / 2) + mv,
			rot = magic.Quaternion(1, 0, 0, 0)}, "box " .. table.concat(v, ",")
	end
	if v <= 0 then
		return nil, ""
	end
	local b = entity_box(v, M.chair_view() and mv * 0 or mv)
	if b and M.chair_view() then
		-- ([KIT_TABLE_IN_WORLD] a board in a room is small: a tenth of it at most)
		m = math.min(m, 0.2 * math.min(b.half.x, b.half.z))
		b.half = b.half + magic.Vector3(m, m, m)
	end
	return b, "entity " .. v
end

-- [KIT_CAMERA_FRAME] The camera fitting box b to a screen of aspect asp at
-- pitch and yaw. In the view's axes (x across, y up, z ahead; the box's
-- middle 0) a corner is in the view when |x - X| <= th (z - Z) and |y - Y| <=
-- tv (z - Z) (th, tv: the half fov's tangents): Z the nearer of the two axes'
-- least (Y - tv Z >= max(y - tv z), -Y - tv Z >= max(-y - tv z), x so), then
-- X and Y with as much room on the screen's one side as the other; ortho: its
-- sides across and up the view, the camera dist m behind its nearest corner.
-- [KIT_FRAME_HUD] room {x0, y0, x1, y1} (0...1 of the screen, y down; nil:
-- all of it): the box fitted in that part and centred there. Perspective: the
-- corners sheared by the room's middle's tangents (x - mx z), the fit as for a
-- whole screen with the room's half tangents, the place sheared back.
-- Returns the place, the turn, the ortho size (nil: perspective) and the fit's
-- measure (smaller: the box larger on the screen)
local function frame_fit(b, pitch, yaw, asp, ortho, fov, dist, room)
	local q = magic.Quaternion(pitch, yaw, 0)
	local r, u, f = q * magic.Vector3(1, 0, 0), q * magic.Vector3(0, 1, 0),
			q * magic.Vector3(0, 0, 1)
	local x0, y0, x1, y1 = 0, 0, 1, 1
	if room then
		x0, y0, x1, y1 = room[1], room[2], room[3], room[4]
	end
	local tv = math.tan(math.rad(fov) / 2)
	local th = tv * asp
	local mx, my = (x0 + x1 - 1) * th, (1 - y0 - y1) * tv
	th, tv = th * (x1 - x0), tv * (y1 - y0)
	local hx, hy, zmin, ox, oy = 0, 0, 0, 0, 0
	local ay, by, ax, bx = -1e9, -1e9, -1e9, -1e9
	local cs = {}
	for i = 0, 7 do
		local p = b.rot * magic.Vector3(i % 2 == 0 and -b.half.x or b.half.x,
				i % 4 < 2 and -b.half.y or b.half.y, i < 4 and -b.half.z or b.half.z)
		local z = p.x * f.x + p.y * f.y + p.z * f.z
		local x = p.x * r.x + p.y * r.y + p.z * r.z
		local y = p.x * u.x + p.y * u.y + p.z * u.z
		ox, oy = math.max(ox, math.abs(x)), math.max(oy, math.abs(y))
		x, y = x - mx * z, y - my * z
		cs[#cs + 1] = {x, y, z}
		hx, hy, zmin = math.max(hx, math.abs(x)), math.max(hy, math.abs(y)), math.min(zmin, z)
		ay, by = math.max(ay, y - tv * z), math.max(by, -y - tv * z)
		ax, bx = math.max(ax, x - th * z), math.max(bx, -x - th * z)
	end
	if ortho then
		local size = math.max(0.01, 2 * math.max(oy / (y1 - y0), ox / (asp * (x1 - x0))))
		return b.c - f * (dist - zmin) - r * (((x0 + x1) / 2 - 0.5) * size * asp) +
				u * (((y0 + y1) / 2 - 0.5) * size), q, size, size
	end
	local Z = math.min(-(ay + by) / (2 * tv), -(ax + bx) / (2 * th), zmin - 0.5)
	-- (the middle where the farthest corner past it on the screen is as far
	-- as the farthest short of it: halved 30 times)
	local function middle(k, h)
		local lo, hi = -h, h
		for _ = 1, 30 do
			local m, over, under = (lo + hi) / 2, -1e9, -1e9
			for _, c in ipairs(cs) do
				local d = c[3] - Z
				over, under = math.max(over, (c[k] - m) / d), math.max(under, (m - c[k]) / d)
			end
			if over > under then
				lo = m
			else
				hi = m
			end
		end
		return (lo + hi) / 2
	end
	return b.c + r * (middle(1, hx) + mx * Z) + u * (middle(2, hy) + my * Z) + f * Z,
			q, nil, -Z
end

-- [KIT_VIEW_FRAME] Entity v framed as the frame param frames it (its box,
-- frame_margin round it; side's angle or top_down's angle and yaw, whatever
-- the camera is) on a picture of aspect asp at fov, the whole of it (no HUD
-- room): kit/ui_view's target. ortho nil: the controls' own. Returns the
-- place, the turn, the ortho size (nil: perspective) and the fit's measure;
-- nil: v not here
function M.frame_view(v, asp, ortho, fov)
	local par = params()
	local m = math.max(0, tonumber(par.frame_margin) or 0.5)
	local b = entity_box(v, magic.Vector3(m, m, m))
	if not b then
		return nil
	end
	local side = camera_mode() == "side"
	if ortho == nil then
		ortho = par.ortho == true
	end
	return frame_fit(b, side and 0 or tonumber(par.angle) or 60,
			side and 0 or tonumber(par.yaw) or 0, asp, ortho, fov,
			tonumber(par.height) or 14, nil)
end

-- [KIT_PART_FRAME] What the play camera shows, where it is now, of the plane y
-- = 0 of node's frame (a client part's e:view_area): its corners there, [1] the
-- screen's top left and on clockwise, each {x, z}, and x0, z0, x1, z1, the box
-- within them for a camera whole quarter turns from the node (a tilted
-- camera's area is a trapezium). free: the room the HUD leaves a framed box
-- alone (hud_room's as last worked out; nothing framed: the whole screen). nil:
-- the plane not across the whole view (a level camera's)
function M.view_area(node, free)
	local eye = O.camera
	if not eye then
		return nil
	end
	local cam = eye:GetComponent("Camera")
	local ortho = cam.orthographic
	local th = ortho and cam.orthoSize / 2 or math.tan(math.rad(cam.fov) / 2)
	local asp = magic.ui.root.width / math.max(1, magic.ui.root.height)
	local r = free and C.fit and C.rooms and C.rooms[C.fit.yaw % 360] or {0, 0, 1, 1}
	local q = node.rotation
	local inv = magic.Quaternion(q.w, -q.x, -q.y, -q.z)
	local o, rot = inv * (eye.worldPosition - node.worldPosition), inv * eye.rotation
	local t, xs, zs = {}, {}, {}
	for i, s in ipairs({{r[1], r[2]}, {r[3], r[2]}, {r[3], r[4]}, {r[1], r[4]}}) do
		local x, y = (s[1] * 2 - 1) * th * asp, (1 - s[2] * 2) * th
		local p = ortho and o + rot * magic.Vector3(x, y, 0) or o
		local d = rot * magic.Vector3(ortho and 0 or x, ortho and 0 or y, 1)
		local k = math.abs(d.y) > 1e-6 and -p.y / d.y or 0
		if k <= 0 then
			return nil
		end
		xs[i], zs[i] = p.x + d.x * k, p.z + d.z * k
		t[i] = {xs[i], zs[i]}
	end
	table.sort(xs)
	table.sort(zs)
	t.x0, t.z0, t.x1, t.z1 = xs[2], zs[2], xs[3], zs[3]
	return t
end

-- [KIT_FRAME_HUD] The room the shown HUD leaves for framed box b at yaw (frame_fit's
-- room): each element at an edge (ui.lua's M.hud_rects; Kit's touch bars,
-- Menu and hotbar) moves that edge of the room to its far side, one in a
-- corner the edge of its two that leaves b
-- the larger fit (fit(room): frame_fit's measure). Worked out again only as the
-- rects, the screen, the framing or the yaw change; nil with frame_hud false.
-- simplified: the corners one after another, not every combination; an edge
-- moved no further than the screen's middle (a tall side panel: the box
-- over it there)
local function hud_room(b, fkey, yaw, fit)
	if not M.hud_rects or params().frame_hud == false then
		C.rooms_key, C.rooms = nil, nil -- (view_area's: none from before)
		return nil
	end
	local list, ver = M.hud_rects()
	local ro = magic.ui.root
	local W, H = math.max(1, ro.width), math.max(1, ro.height)
	-- (and Kit's own: the touch bars, the Menu, the hotbar, UI units; their
	-- anchor by the side they stand on)
	local own = {}
	for _, b in ipairs(bars()) do
		if b and b.visible then
			local p = b.screenPosition
			own[#own + 1] = {p.x, p.y, p.x + b.width, p.y + b.height}
		end
	end
	if M.hotbar_rect and M.hotbar_rect() then
		own[#own + 1] = {M.hotbar_rect()}
	end
	for _, r in ipairs(E.editing and M.edit_rects() or {}) do
		own[#own + 1] = r
	end
	local k = ver .. " " .. W .. "x" .. H .. " " .. fkey
	if #own > 0 then
		local all = {}
		for i, e in ipairs(list) do
			all[i] = e
		end
		list = all
		for _, r in ipairs(own) do
			local x0, y0, x1, y1 = r[1] / W, r[2] / H, r[3] / W, r[4] / H
			list[#list + 1] = {((y0 + y1) / 2 < 0.5 and "top" or "bottom") ..
					(x1 <= 0.5 and "_left" or x0 >= 0.5 and "_right" or ""),
					x0, y0, x1, y1}
			k = k .. string.format(" %.0f,%.0f,%.0f,%.0f", r[1], r[2], r[3], r[4])
		end
	end
	if C.rooms_key ~= k then
		C.rooms_key, C.rooms = k, {}
	end
	local room = C.rooms[yaw % 360]
	if room then
		return room
	end
	room = {0, 0, 1, 1}
	for _, e in ipairs(list) do
		local a, x0, y0, x1, y1 = e[1], e[2], e[3], e[4], e[5]
		if x1 > room[1] and x0 < room[3] and y1 > room[2] and y0 < room[4] then
			local best, bm = nil, nil
			for _, o in ipairs({{"left", 1, x1, x1 <= 0.5}, {"right", 3, x0, x0 >= 0.5},
					{"top", 2, y1, y1 <= 0.5}, {"bottom", 4, y0, y0 >= 0.5}}) do
				if o[4] and a:find(o[1]) then
					local t = {room[1], room[2], room[3], room[4]}
					t[o[2]] = o[3]
					local m = select(4, fit(t))
					if not bm or m < bm then
						best, bm = t, m
					end
				end
			end
			room = best or room
		end
	end
	C.rooms[yaw % 360] = room
	log:info(string.format("kit: frame room x %.3f...%.3f, y %.3f...%.3f by %d " ..
			"HUD elements (%d Kit's own), yaw %g", room[1], room[3], room[2], room[4],
			#list, #own, yaw % 360))
	return room
end

-- [KIT_FRAME_HUD] Box b of framing fkey as drawn this frame: a change of it
-- within the same framing (a drawing grown, a label's width) eased over
-- frame_time (98% of the way), a new framing's at once (its blend eases);
-- [KIT_FIRST_PICTURE] at once too for half a second after the screen's size
-- changed (C.reshaped): a board laying itself out for the new screen, which a
-- part may look at 4 times a second, is not eased to; and [WEB_LOAD_TIDY] at
-- once till the load is over (M.whole(), under its cover)
function M.frame_said()
	return C.fit_said
end
local function eased_box(b, fkey, dt, len)
	local e = C.fease
	if not e or e.key ~= fkey or len <= 0 or not M.whole() or
			buildat.get_time_us() < (C.reshaped or 0) then
		C.fease = {key = fkey, c = magic.Vector3(b.c.x, b.c.y, b.c.z),
			half = magic.Vector3(b.half.x, b.half.y, b.half.z)}
		return b
	end
	local off = (b.c - e.c):Length() + (b.half - e.half):Length()
	if off < 0.005 then
		-- (there: said once, for a drive)
		if e.moving then
			e.moving = false
			log:info("kit: frame box eased to " .. fkey .. "'s new size")
		end
		e.c, e.half = magic.Vector3(b.c.x, b.c.y, b.c.z),
				magic.Vector3(b.half.x, b.half.y, b.half.z)
		return b
	end
	e.moving = true
	local k = 1 - math.exp(-4 * dt / len)
	e.c = e.c + (b.c - e.c) * k
	e.half = e.half + (b.half - e.half) * k
	return {c = e.c, half = e.half, rot = b.rot}
end

local function place_camera(dt, at)
	local node = O.camera
	local cam = node:GetComponent("Camera")
	local par = params()
	local mode = camera_mode()
	C.placed = magic.time.frameNumber
	if C.shake_frame then
		log:info(string.format("kit: the camera placed shaken %.3f in frame %d " ..
				"(asked in frame %d)", C.shake, C.placed, C.shake_frame))
		C.shake_frame = nil
	end
	-- (the near clip a side camera moved)
	if C.near0 then
		cam.nearClip, C.near0 = C.near0, nil
	end
	local bd = body_decl()
	local ox, oy, oz = tonumber(par.offset_x) or 0, tonumber(par.offset_y) or 0,
			tonumber(par.offset_z) or 0
	-- The fov: the controls', a signal's tween over it
	local fov = tonumber(par.fov) or 75
	if C.fov_tween then
		local t = C.fov_tween
		t.t = t.t + dt
		local k = t.len > 0 and math.min(1, t.t / t.len) or 1
		k = k * k * (3 - 2 * k)
		C.fov = t.from + (t.to - t.from) * k
		if k >= 1 and t.to == fov then
			C.fov_tween, C.fov = nil, nil
		end
	end
	-- ([KIT_TABLE_IN_WORLD] a chair's view is fitted: no wider for a tall screen)
	cam.fov = M.chair_view() and (C.fov or fov) or magic.fov_for(C.fov or fov)
	-- The shake: decays
	C.shake = C.shake * math.exp(-(tonumber(par.shake_decay) or 3) * dt)
	if C.shake < 0.001 then
		C.shake = 0
	end
	local sh = C.shake
	local function jitter(a)
		return (math.random() * 2 - 1) * a
	end
	local roll = (tonumber(par.roll) or 0) + jitter(sh * 4)
	-- [KIT_SPECTATE_CAMERA] What the camera follows: the body; a game's
	-- camera_target (first person: looked at from the eye); out of play
	-- ([KIT_SPECTATE], players.lua) the one watched, or in first person a free
	-- camera or the watched one's eyes
	local follows = mode ~= "first_person"
	local tp = target_point()
	local who, sp, sr = M.spectate_view(dt, node.position, node.rotation, C.yaw,
			C.pitch, follows)
	local own = true
	if follows and tp then
		at, own = {tp.x, tp.y - bd_h() / 2, tp.z}, false
	elseif who and who ~= P.you then
		local f = M.body_at(who)
		if f then
			at, own = {f.x, f.y, f.z}, false
		end
	end
	C.follow = at
	C.chase_dist, C.fp_follow = nil, nil
	-- ([KIT_CAMERA_FRAME] the last frame's, a blend's start; the size set
	-- once at the end, fsize)
	local was_ortho, size0 = cam.orthographic, cam.orthoSize
	cam.orthographic = false
	-- [KIT_CAMERA_FRAME] (top_down and side: what they follow left alone)
	local fb, fkey = nil, ""
	local size = magic.ui.root.width .. "x" .. magic.ui.root.height
	if C.screen ~= size then
		-- ([KIT_FIRST_PICTURE] a blend under way ends there too: the new
		-- screen's first picture is the framing it goes to)
		if C.screen then
			C.fblend = nil
		end
		C.screen, C.reshaped = size, buildat.get_time_us() + 500000
	end
	if mode == "top_down" or mode == "side" then
		fb, fkey = frame_box()
	end
	if sp and not fb then
		if tp then
			look_at(sp, tp)
			sr = magic.Quaternion(C.pitch, C.yaw, 0)
		end
		C.cam = sp
		node.position = sh > 0 and sp + magic.Vector3(jitter(sh * 0.3),
				jitter(sh * 0.3), jitter(sh * 0.3)) or sp
		node.rotation = sr * magic.Quaternion(0, 0, roll)
		return mode
	end
	local want_pos, rot, sight
	-- ([KIT_STUNTS] a chase camera's world and what it looks at, for its
	-- smoothed place too)
	local chase_w, chase_at
	local la, lvel = tonumber(par.look_ahead) or 0, tonumber(par.look_velocity) or 0
	-- ([KIT_SPECTATE_CAMERA] no lead for another's body or a target)
	local leads = (la ~= 0 or lvel ~= 0) and C.s and own
	local vel = leads and type(C.s.vel) == "table" and C.s.vel or {}
	-- ([KIT_BOARD_START] the phone editor's Walk: its world's rect, the HUD
	-- scaled into it)
	local tw = M.touch_world and M.touch_world()
	local aspect = tw and tw[3] / tw[4] or
			magic.ui.root.width / math.max(1, magic.ui.root.height)
	local fsize = nil
	if fb then
		-- [KIT_CAMERA_FRAME] Fitted to this screen (the UI root's shape, as
		-- the view's: a resize's at once; a scripted client's world stays its
		-- -w size in a letterbox), at top_down's angle and yaw (frame_turn: a
		-- quarter round where that shows it larger), side's level along +z
		local g, asp = magic.graphics, aspect
		local pitch = mode == "side" and 0 or tonumber(par.angle) or 60
		local yaw = mode == "side" and 0 or tonumber(par.yaw) or 0
		local ortho, h = par.ortho == true, tonumber(par.height) or 14
		fb = eased_box(fb, fkey, dt, tonumber(par.frame_time) or 1)
		local function fit(y, room)
			return frame_fit(fb, pitch, y, asp, ortho, cam.fov, h, room)
		end
		local function fit_hud(y)
			return fit(y, not tw and hud_room(fb, fkey, y, function(room)
				return fit(y, room)
			end) or nil)
		end
		local q, m
		want_pos, q, fsize, m = fit_hud(yaw)
		if mode == "top_down" and par.frame_turn == true then
			-- ([KIT_FRAME_HUD] the other way once it fits 15% better, kept
			-- till this way does: a drawing's shape changing flipped it)
			local p2, q2, s2, m2 = fit_hud(yaw + 90)
			local turned, a, a2 = C.fturn, m, m2
			if E.editing then -- (the editor's panels turn nothing)
				a, a2 = select(4, fit(yaw)), (select(4, fit(yaw + 90)))
			end
			if C.fturn_key ~= fkey then
				C.fturn_key, turned = fkey, a2 < a * 0.99
			elseif turned and a < a2 * 0.85 then
				turned = false
			elseif not turned and a2 < a * 0.85 then
				turned = true
			end
			C.fturn = turned
			if turned then
				want_pos, q, fsize, m, yaw = p2, q2, s2, m2, yaw + 90
			end
		end
		-- [KIT_TABLE_IN_WORLD] From a chair: not out through a wall or the
		-- ceiling, there with a wider view instead (to 110 degrees). A board's box
		-- alone (e:frame_box): another's middle may be inside the table top
		local dv = want_pos - fb.c
		local l, key = dv:Length(), string.format("%s %.2f %.2f", tostring(want_pos), cam.fov, m)
		local n = P.nodes[tonumber(fkey:match("^entity (%d+)$")) or 0]
		local inside = M.chair_view() and not ortho and n and n.fbox
		local k = inside and C.in_room
		if k and k.key == key and buildat.get_time_us() < k.till then
			cam.fov, want_pos, m = k.fov, k.pos, k.m
		elseif inside then
			local t = world():ray(fb.c.x, fb.c.y + 0.1, fb.c.z, dv.x / l, dv.y / l, dv.z / l, l + 0.2)
			for _ = 1, t and 5 or 0 do
				if l > t - 0.2 and cam.fov < 110 then
					cam.fov = math.min(110, 2 * math.deg(math.atan(
							math.tan(math.rad(cam.fov) / 2) * l / math.max(0.3, t - 0.2))))
					want_pos, q, fsize, m = fit_hud(yaw)
					l = (want_pos - fb.c):Length()
				end
			end
			if t and l > t - 0.2 then
				want_pos = fb.c + (want_pos - fb.c) * (math.max(0.3, t - 0.2) / l)
			end
			local said = t and string.format("%.1f, fov %.0f", l, cam.fov)
			if said and said ~= (C.in_room or {}).said then
				log:info("kit: the chair's view kept inside at " .. said)
			end
			C.in_room = {key = key, fov = cam.fov, pos = want_pos, m = m, said = said,
				till = buildat.get_time_us() + 1e6}
		end
		rot = q * magic.Quaternion(0, 0, roll)
		cam.orthographic = ortho
		C.fit = {b = fb, key = fkey, yaw = yaw}
		local said = string.format("%s on %dx%d: %s yaw %g, %s %.2f", fkey, g.width,
				g.height, mode, yaw % 360, ortho and "ortho size" or "distance", m)
		if said ~= C.fit_said then
			C.fit_said = said
			log:info("kit: framed " .. said)
		end
	elseif mode == "top_down" then
		-- [KIT_TOP_DOWN] (6) Following as the side camera does (follow_point) in
		-- the view's axes on the ground: across the screen (cos yaw, -sin yaw)
		-- and up it (sin yaw, cos yaw) in x, z; led the way the body faces
		-- (s.yaw; none: the way it goes) and goes
		local h = (tonumber(par.height) or 14) * C.zoom
		local pitch = tonumber(par.angle) or 60
		local yaw = tonumber(par.yaw) or 0
		rot = magic.Quaternion(pitch, yaw, roll)
		local d = rot * magic.Vector3(0, 0, 1)
		local c, s = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
		local lx, lz = 0, 0
		if leads then
			local vx, vz = tonumber(vel[1]) or 0, tonumber(vel[3]) or 0
			local sp = math.sqrt(vx * vx + vz * vz)
			local a = tonumber(C.s.yaw) and math.rad(tonumber(C.s.yaw))
			local fx = a and math.sin(a) or sp > 0.1 and vx / sp or 0
			local fz = a and math.cos(a) or sp > 0.1 and vz / sp or 0
			lx, lz = fx * la + vx * lvel, fz * la + vz * lvel
		end
		local hh = par.ortho == true and h / 2 or h * math.tan(math.rad(cam.fov) / 2)
		local f = follow_point("top", par, dt, at[1] * c - at[3] * s,
				at[1] * s + at[3] * c, lx * c - lz * s, lx * s + lz * c, hh * aspect, hh)
		local target = magic.Vector3(f[1] * c + f[2] * s + ox, at[2] + oy + 1,
				-f[1] * s + f[2] * c + oz)
		want_pos = target - d * h
		if par.ortho == true then
			cam.orthographic, fsize = true, h
		end
	elseif mode == "side" then
		-- [KIT_PLANE] Across the plane from the body, looking along +z (x right, y
		-- up), level, never turning; following once the body is dead_zone m off
		-- the view's middle (half that up and down); what is nearer than side_clip
		-- in front of the plane clipped (the near clip there; 0.55: the plane's
		-- layer's front, stage 3's foreground polygons want more). Ortho: the
		-- height perspective shows at the plane.
		-- simplified: as the editor's Front view, no caps: a cell of the layer
		-- behind a solid one has no face toward the view
		local dist = (tonumber(par.distance) or 6) * C.zoom
		-- [KIT_SIDE_LEAD] the point followed led the way the body faces
		-- (s.yaw: degrees from +z toward +x) and goes (s.vel) (follow_point)
		-- simplified: the view's size from its perspective at the plane (ortho's
		-- is the same)
		local lx, ly = 0, 0
		if leads then
			lx = math.sin(math.rad(tonumber(C.s.yaw) or 0)) * la +
					(tonumber(vel[1]) or 0) * lvel
			ly = (tonumber(vel[2]) or 0) * lvel
		end
		local hh = dist * math.tan(math.rad(cam.fov) / 2)
		local f = follow_point("side", par, dt, at[1], at[2] + (tonumber(bd.h) or 1.7) *
				0.5, lx, ly, hh * aspect, hh)
		local pz = plane_z() or at[3]
		local clip = math.min(dist, tonumber(par.side_clip) or 0.55)
		rot = magic.Quaternion(0, 0, roll)
		want_pos = magic.Vector3(f[1] + ox, f[2] + oy, pz - dist + oz)
		if par.ortho == true then
			-- (an ortho camera's near clip is 0 in Urho3D: it sits at the clip.
			-- Its size set only as it changes: a set makes its aspect 1 until the
			-- next frame's view, and kit_point_at's WorldToScreenPoint was off)
			cam.orthographic = true
			fsize = 2 * dist * math.tan(math.rad(cam.fov) / 2)
			want_pos = magic.Vector3(want_pos.x, want_pos.y, pz - clip)
		else
			C.near0 = cam.nearClip
			cam.nearClip = math.max(C.near0, dist - oz - clip)
		end
	elseif mode == "chase" then
		local dist = (tonumber(decl().camera_distance) or tonumber(par.distance) or 6) *
				C.zoom
		local yaw = C.yaw
		local pitch = math.max(-10, math.min(80, C.pitch + 15))
		local lag = chase_follow(true)
		-- A vehicle's view behind it, turning as it turns
		if own and M.seated() and C.s and tonumber(C.s.yaw) then
			C.chase_yaw = lerp_yaw(C.chase_yaw or C.s.yaw, C.draw_yaw or C.s.yaw,
					1 - math.exp(-dt / 0.25))
			yaw = C.chase_yaw
		elseif lag then
			yaw = follow_heading(dt, lag, own)
			pitch = tonumber(par.chase_pitch) or 15
		end
		rot = magic.Quaternion(pitch, yaw, roll)
		if C.tilt then
			rot = C.tilt * rot
		end
		local d = rot * magic.Vector3(0, 0, 1)
		local h = tonumber(bd.h) or 1.7
		local off = magic.Vector3(ox, h * 0.8 + oy + (tonumber(decl().camera_up) or 0), oz)
		if C.tilt then
			off = C.tilt * off
		end
		local target = magic.Vector3(at[1] + off.x, at[2] + off.y, at[3] + off.z)
		-- Not through a wall: in front of what is between ([KIT_SHIP_VIEW] the craft
		-- ridden not counted: a ship's rail put the gunner's view in at the gun)
		local root = craft()
		-- ([KIT_STUNTS_PERF] the steps' world of this frame where it leaves out
		-- the same: the craft the vehicle held, no free object under it.
		-- simplified: its moving looks where the last step had them)
		local w = nil
		if root == (M.seated() and M.vehicle_of(M.seated())) then
			local free = false
			for _, t in ipairs(root and C.turned or {}) do
				free = free or under(root, t.id, P.nodes[t.id])
			end
			w = not free and (C.frame_w_at == C.frame_no and C.frame_w or world())
		end
		w = w or world(root and function(id, n) return under(root, id, n) end)
		local t = w:ray(target.x, target.y, target.z, -d.x, -d.y, -d.z, dist)
		if t then
			dist = math.max(0.3, t - 0.2)
		end
		want_pos = target - d * dist
		chase_w, chase_at = w, target
		-- (where the camera looks, and level ahead: where a ship goes)
		sight = {target, d, magic.Vector3(d.x, 0, d.z):Normalized()}
		C.chase_dist = dist
	else
		local off = magic.Vector3(ox, (tonumber(bd.eye) or 1.5487) + oy, oz)
		if C.tilt then
			off = C.tilt * off
		end
		want_pos = magic.Vector3(at[1] + off.x, at[2] + off.y, at[3] + off.z)
		-- ([KIT_SPECTATE_CAMERA] a camera_target looked at, untilted)
		if tp then
			look_at(want_pos, tp)
		elseif chase_follow(true) then
			-- [KIT_PARAM_AUDIT] the eye turned as the chase is, looking level
			follow_heading(dt, chase_follow(true), own)
			C.pitch, C.fp_follow = 0, true
		end
		rot = magic.Quaternion(C.pitch, C.yaw, roll)
		if C.tilt and not tp then
			rot = C.tilt * rot
		end
		local d = rot * magic.Vector3(0, 0, 1)
		sight = {want_pos, d, magic.Vector3(d.x, 0, d.z):Normalized()}
	end
	see_through(sight)
	-- Smoothed where the camera is not an eye
	local sm = tonumber(par.smoothing) or 0
	if not fb then
		C.fit = nil
	end
	if mode ~= "first_person" and sm > 0 and C.cam and not fb then
		local k = 1 - math.exp(-dt / sm)
		want_pos = C.cam + (want_pos - C.cam) * k
		-- [KIT_STUNTS] (G4) a chase camera catching up is not through a wall
		-- either (a car into a tunnel under a deck: the camera above it came
		-- down through the deck)
		local dv = chase_w and want_pos - chase_at
		local l = dv and dv:Length() or 0
		if l > 0.3 then
			local t = chase_w:ray(chase_at.x, chase_at.y, chase_at.z, dv.x / l, dv.y / l,
					dv.z / l, l)
			if t then
				want_pos = chase_at + dv * (math.max(0.3, t - 0.2) / l)
			end
		end
	end
	-- [KIT_CAMERA_FRAME] A new framing (or none after one) eased to over
	-- frame_time from where the camera is, pulled back by frame_arc of the way
	-- at the middle; the first (a join's) at once.
	-- simplified: ortho to perspective or back switches at the start
	if C.ctl and fkey ~= C.fkey then
		local len = tonumber(par.frame_time) or 1
		if C.fkey ~= nil and C.cam and len > 0 then
			local q = node.rotation
			C.fblend = {t = 0, len = len, p = magic.Vector3(C.cam.x, C.cam.y, C.cam.z),
				q = magic.Quaternion(q.w, q.x, q.y, q.z),
				s = was_ortho and size0 or nil}
			log:info("kit: frame blend to " .. (fkey ~= "" and fkey or "none") ..
					" from " .. (C.fkey ~= "" and C.fkey or "none") ..
					string.format(" over %.2f s", len))
		end
		C.fkey = fkey
	end
	local fbl = C.fblend
	if fbl then
		fbl.t = fbl.t + dt
		local k = math.min(1, fbl.t / fbl.len)
		k = k * k * (3 - 2 * k)
		local lift = (tonumber(par.frame_arc) or 0) * (want_pos - fbl.p):Length() *
				4 * k * (1 - k)
		rot = fbl.q:Slerp(rot, k)
		want_pos = fbl.p + (want_pos - fbl.p) * k - rot * magic.Vector3(0, 0, lift)
		if fsize then
			fsize = (fbl.s and fbl.s + (fsize - fbl.s) * k or fsize) + lift
		end
		if k >= 1 then
			C.fblend = nil
			log:info("kit: frame blend done")
		elseif fbl.t - (fbl.said or 0) >= fbl.len / 2 then
			fbl.said = fbl.t
			log:info(string.format("kit: frame blend halfway at %.2f,%.2f,%.2f, lifted %.2f",
					want_pos.x, want_pos.y, want_pos.z, lift))
		end
	end
	-- (set only as it changes: a set makes its aspect 1 until the next
	-- frame's view, and kit_point_at's WorldToScreenPoint was off)
	if fsize and math.abs(cam.orthoSize - fsize) > 1e-4 then
		cam.orthoSize = fsize
	end
	C.cam = want_pos
	if sh > 0 then
		want_pos = want_pos + magic.Vector3(jitter(sh * 0.3), jitter(sh * 0.3),
				jitter(sh * 0.3))
	end
	node.position = want_pos
	node.rotation = rot
	return mode
end

-- ---- [KIT_GUIDE_STATIONS] The impact marker: riding a gun (its movement's
-- station "gun", kit/turret), where its shot would land from the gun as drawn,
-- its shot_speed and shot_gravity (move.lua's M.impact, by the arc kit/bot
-- aims with): a disc there, grey where the arc ends meeting nothing, and dots
-- along the arc. "event kit_impact" logs it: "kit: impact at <x> <y> <z>
-- (hit|none)". [KIT_STATIONS_LEFTOVERS] As kit.cpp's projectiles: a solid
-- voxel or water stops it, a cell not loaded does not (past the server's
-- loaded terrain the shot flies on: no hit), nor does the gun's own ship;
-- another ship's hull and an entity with health or a player do (kit.cpp
-- ray_target's boxes). simplified: a player or bot standing on the gun's own
-- ship stops the marker (the server's shot passes them); add kit.cpp's
-- aboard() here if crews stand in front of their guns
local IMPACT_DOTS, IMPACT_EVERY = 12, 0.1
local impact = nil
local impact_water = {}
local function impact_solid(i, j, k)
	local v = voxelworld.get_static_voxel(magic.Vector3(i, j, k))
	local reg = voxelworld.get_voxel_registry()
	local id = reg:id_of(v)
	if id == 0 then
		return false
	end
	if impact_water[id] == nil then
		-- Kit's water kind: edge material 10 (terrain.h)
		local def = reg:get_by_id(id)
		impact_water[id] = def ~= nil and def.edge_material_id == 10
	end
	return impact_water[id] or voxel_info(id, v) ~= nil
end
-- What else a shot meets on a chord from a to b: its fraction 0...1 or nil
local function impact_seg()
	local root = craft()
	local boxes = {}
	for id, n in pairs(P.nodes) do
		local s = type(n.show) == "table" and n.show or {}
		if (s.health or s.player) and id ~= P.you and
				not (root and under(root, id, n)) then
			local p = n.node.worldPosition
			local r = s.player and 0.35 or 0.5
			boxes[#boxes + 1] = {p.x - r, p.y - (s.player and 0.5 or r), p.z - r,
				p.x + r, p.y + (s.player and 1.2 or r), p.z + r}
		end
	end
	local w = C.pose_world
	if w and C.draw_t then
		w:pose_at(C.draw_t)
	end
	return function(ax, ay, az, bx, by, bz)
		local o, d = {ax, ay, az}, {bx - ax, by - ay, bz - az}
		local len = math.sqrt(d[1] * d[1] + d[2] * d[2] + d[3] * d[3])
		local best = nil
		if w and #w.turned > 0 and len > 1e-9 then
			local t = w:ray_objects(ax, ay, az, d[1], d[2], d[3], len, root)
			best = t and t / len
		end
		for _, b in ipairs(boxes) do
			-- The chord's entry into the box (slabs: t along d, 0...1)
			local t0, t1 = 0, 1
			for q = 1, 3 do
				if math.abs(d[q]) < 1e-9 then
					if o[q] < b[q] or o[q] > b[q + 3] then
						t0 = 2
					end
				else
					local a1, a2 = (b[q] - o[q]) / d[q], (b[q + 3] - o[q]) / d[q]
					if a1 > a2 then
						a1, a2 = a2, a1
					end
					t0, t1 = math.max(t0, a1), math.min(t1, a2)
				end
			end
			if t0 <= t1 and (not best or t0 < best) then
				best = t0
			end
		end
		return best
	end
end
-- The gun ridden's shot: its muzzle (a metre out of its front, kit.cpp's
-- drive_shot), facing, the point and whether it hit; nil: no gun ridden
local function impact_now()
	local r = M.riding()
	local n = r and decl().station == "gun" and P.nodes[r]
	if not n then
		return nil
	end
	local p = move().params or {}
	local d = n.node.worldDirection
	local o = n.node.worldPosition + d
	local v, g = tonumber(p.shot_speed) or 40, tonumber(p.shot_gravity) or 9.8
	local x, y, z, hit = MV.impact(v, g, 4, {o.x, o.y, o.z}, {d.x, d.y, d.z},
			impact_solid, 0.25, impact_seg())
	return {o = o, d = d, v = v, g = g, at = magic.Vector3(x, y, z), hit = hit}
end
local function impact_marker(dt)
	local scene = replicate.main_scene
	if impact and impact.t > 0 and M.riding() then
		impact.t = impact.t - dt
		return
	end
	local i = scene and impact_now()
	if not i then
		if impact then
			impact.node:Remove()
			impact = nil
			log:info("kit: impact marker off")
		end
		return
	end
	if not impact then
		local node = scene:CreateChild("kit_impact")
		local function part(size, col)
			local c = node:CreateChild("part")
			c.scale = magic.Vector3(size[1], size[2], size[3])
			local m = c:CreateComponent("StaticModel")
			m.model = magic.cache:GetResource("Model", size[4] or "Models/Box.mdl")
			m.material = K.material("glow")
			m.material:SetShaderParameter("MatDiffColor", col)
			m.castShadows = false
			return c, m
		end
		impact = {node = node, t = 0, dots = {}}
		impact.disc, impact.disc_m = part({1.4, 0.06, 1.4, "Models/Cylinder.mdl"},
				magic.Color(1, 0.6, 0.1))
		for k = 1, IMPACT_DOTS do
			impact.dots[k] = part({0.12, 0.12, 0.12}, magic.Color(1, 0.85, 0.4))
		end
		log:info("kit: impact marker on")
	end
	impact.t = IMPACT_EVERY
	impact.disc.position = i.at + magic.Vector3(0, 0.05, 0)
	impact.disc_m.material:SetShaderParameter("MatDiffColor", i.hit and
			magic.Color(1, 0.6, 0.1) or magic.Color(0.45, 0.45, 0.45))
	-- The dots along the arc to it
	local h = math.sqrt(i.d.x * i.d.x + i.d.z * i.d.z)
	local a = MV.atan2(i.d.y, h)
	local far = math.sqrt((i.at.x - i.o.x) ^ 2 + (i.at.z - i.o.z) ^ 2)
	for k, dot in ipairs(impact.dots) do
		local s = far * k / (IMPACT_DOTS + 1)
		local y = h > 1e-6 and MV.arc(i.v, i.g, a, s) or 0
		dot.position = magic.Vector3(i.o.x + i.d.x / math.max(h, 1e-6) * s,
				i.o.y + y, i.o.z + i.d.z / math.max(h, 1e-6) * s)
	end
end

magic.SubscribeToEvent("command_seq:kit_impact", function()
	local i = impact_now()
	if not i then
		log:info("kit: impact: no gun ridden")
		return
	end
	log:info(string.format("kit: impact at %.2f %.2f %.2f (%s) from %.2f %.2f %.2f",
			i.at.x, i.at.y, i.at.z, i.hit and "hit" or "none", i.o.x, i.o.y, i.o.z))
end)

-- ---- Each frame: the look turned, the steps at the movement's rate, the
-- view
local was_ready = false
magic.SubscribeToEvent("Update", function(_, data)
	for i = #body_logs, 1, -1 do
		if buildat.get_time_us() >= body_logs[i] then
			table.remove(body_logs, i)
			log_body()
		else
			M.wake((body_logs[i] - buildat.get_time_us()) / 1e6)
		end
	end
	if not C.on or not O.camera then
		return
	end
	local dt = data:GetFloat("TimeStep")
	C.frame_no = (C.frame_no or 0) + 1
	-- The look: the mouse in the crosshair, the right drag with a cursor
	local mx, my = 0, 0
	if walking() and not paused() and not TOUCH and M.view_turns() then
		if not M.pointer_free() and (not E.editing or M.looking()) then
			mx, my = ui_utils.mouse_look_move()
		elseif M.mouse_held(magic.MOUSEB_RIGHT) then
			-- ([KIT_UI_INPUT_GATE] a drag the view's: none begun on a window)
			local m = magic.input:GetMouseMove()
			mx, my = m.x, m.y
		end
	end
	-- The gamepad's right stick: 120 degrees a second at full
	if walking() and not paused() and M.view_turns() then
		mx = mx + M.pad_axis(2) * 1200 * dt
		my = my + M.pad_axis(3) * 1200 * dt
	end
	-- [KIT_PART_DRAG] a client part has the pointer: the view still, the
	-- crosshair's press moved on the screen
	if P.press then
		if C.hold then
			local w, h = screen()
			local dx, dy = ui_utils.mouse_look_move()
			C.hold[1] = math.max(-w / 2, math.min(w / 2, C.hold[1] + dx))
			C.hold[2] = math.max(-h / 2, math.min(h / 2, C.hold[2] + dy))
		end
		mx, my = 0, 0
	end
	C.yaw = (C.yaw + mx * 0.1) % 360
	C.pitch = math.max(-89, math.min(89, C.pitch + my * 0.1))
	if TOUCH then
		local wr = E.editing and M.view() == "walk" and M.touch_world and
				M.touch_world() or nil
		make_bar(wr)
		-- ([KIT_LOBBY] none over a full screen, [KIT_UI_COVER] nor a cover)
		local full = M.full_screen and (M.full_screen() or M.cover())
		C.bar.visible = ((not E.editing and not full) or wr ~= nil) and
				C.bar:GetNumChildren() > 0
		C.abar.visible = not E.editing and not full and #M.world_actions() > 0
		C.lbar.visible = not E.editing and not full and C.lbar:GetNumChildren() > 0
		menu_under()
		-- [KIT_SCENE_PACKAGES] Over a full screen (the touch bar hidden) the
		-- app's pause menu a Menu button of Kit's own at the bar's corner,
		-- unless the screen has a button of its own for it
		local mo = full and not E.editing and E.menu and not E.menu.shown() and
				not (M.own_menu_button and M.own_menu_button()) and true or false
		if mo and not C.mbar then
			C.mbar = button_row({{"Menu", nil, function()
				if E.menu then
					log:info("kit: the touch Menu over the full screen pressed")
					E.menu.open()
				end
			end}}, 8)
			C.rows[#C.rows].menu = true
			C.mbar.visible = false
		end
		if C.mbar and C.mbar.visible ~= mo then
			C.mbar.visible = mo
			log:info("kit: the touch Menu over the full screen " ..
					(mo and "shown" or "hidden"))
		end
		-- (alignment right and bottom: from the root's corner, UI units)
		local sc, r = magic.ui.scale, magic.ui.root
		local at = wr and string.format("%d %d",
				-math.floor(r.width - (wr[1] + wr[3]) / sc + 8),
				-math.floor(r.height - (wr[2] + wr[4]) / sc + 8)) or "-8 -8"
		if C.bar_at ~= at then
			C.bar_at = at
			local bx, by = at:match("(%S+) (%S+)")
			C.bar:SetPosition(tonumber(bx), tonumber(by))
			if wr then
				local p = C.bar.screenPosition
				local mm = C.thumb * sc / math.max(0.1, tonumber(buildat.display_density and
						buildat.display_density()) or 1) / 160 * 25.4
				log:info(string.format("kit: the touch bar in the world at %d %d %d %d, " ..
						"side %d (%.1f mm)", p.x * sc, p.y * sc, C.bar.width * sc,
						C.bar.height * sc, C.thumb * sc, mm))
			else
				-- (for a check: the stacks' rects, pixels, and the side in
				-- CSS pixels and in mm at thumb()'s 160 an inch)
				local function rect(b)
					local p = b.screenPosition
					return string.format("%d %d %d %d", p.x * sc, p.y * sc,
							b.width * sc, b.height * sc)
				end
				local per = sc / math.max(0.1, tonumber(
						buildat.display_density and buildat.display_density()) or 1)
				local css, pitch = C.thumb * per, (C.thumb + THUMB_GAP) * per
				log:info(string.format("kit: the touch stacks of %dx%d: side %d " ..
						"(%.0f CSS px, %.1f mm), pitch %.0f CSS px (%.1f mm); " ..
						"right %s; world's %s; left %s",
						r.width * sc, r.height * sc, C.thumb * sc, css,
						css / 160 * 25.4, pitch, pitch / 160 * 25.4, rect(C.bar),
						rect(C.abar), rect(C.lbar)))
			end
		end
	end
	zoom_tick()
	-- The steps
	local riding = M.riding()
	if C.s and not C.ready and (riding or floor_ready()) then
		C.ready = true
		log:info("player physics enabled")
	end
	local step_len = 1 / rate()
	-- [KIT_PAUSE_ALONE] the scene paused (its server steps nothing): none
	local held = C.ctl and C.ctl.paused == true
	if held then
		C.acc = 0
	end
	if C.s and C.ready and (C.def or riding) and not held then
		-- [KIT_TEMPLATE_ROUGH_EDGES] A jump pressed (down and up) in a frame
		-- with no step is kept for the next step, as a touch's is
		if M.key_press("jump") then
			C.touch_jump = true
		end
		C.acc = C.acc + dt
		local n = 0
		local w = nil
		while C.acc >= step_len and n < 8 do
			C.acc = C.acc - step_len
			n = n + 1
			w = w or (not riding and world() or nil)
			C.prev = pos_of(C.s)
			C.prev_at = type(C.s.at) == "table" and {C.s.at[1], C.s.at[2], C.s.at[3]} or nil
			C.prev_frame = C.s.frame
			C.prev_yaw = tonumber(C.s.yaw)
			local i = gather()
			-- [KIT_MOVING_OBJECTS] The time of this step: both sides step it there
			if C.draw_t then
				i.t = math.floor((C.draw_t - C.acc * (C.clock_rate or 1)) * 1000)
				C.last_t = i.t / 1000
			end
			C.seq = C.seq + 1
			if not riding then
				step(C.s, i, w)
				C.pending[#C.pending + 1] = {C.seq, i, copy(C.s)}
			end
			-- [KIT_PLAYER_MODEL] and the pitch, the swings and the dig
			-- others see on this body
			C.out[#C.out + 1] = string.format("%d %s %s %s %d %d %s %s %s " ..
					"%s %d %d", C.seq, i.f, i.r, i.yaw, i.jump, i.go, i.tx, i.ty,
					i.tz, fmt(C.pitch, 1), M.pose_swings or 0,
					M.dig_progress and M.dig_progress() and 1 or 0) ..
					(i.t and string.format(" %.0f", i.t) or ((i.down == 1 or
					i.auto == 1) and " 0" or "")) ..
					((i.down == 1 or i.auto == 1) and " " .. (i.down or 0) or "") ..
					(i.auto == 1 and " 1" or "")
			route_tick()
		end
		if C.acc > step_len then
			C.acc = 0
		end
		if n > 0 then
			C.touch_jump = false
		end
		-- [KIT_CLIENT_REACT] (1) the zones met where the steps left the body,
		-- before the server hears of the steps
		if n > 0 and M.update_zones then
			M.update_zones()
		end
		if #C.out > 0 then
			buildat.send_packet("kit:input", C.put .. ";" ..
					table.concat(C.out, ";"))
			C.out = {}
		end
	end
	-- (a step left what moves at its stamp)
	if C.draw_t then
		C.pose_world:pose_at(C.draw_t)
	end
	update_tilt(dt)
	-- [KIT_WALKER_FRAME] For a drive: when the frame changes
	local fr = C.s and C.s.frame or nil
	if fr ~= C.was_frame then
		C.was_frame = fr
		log:info("kit: the body's frame: " .. tostring(fr or "the world"))
	end
	-- [KIT_VEHICLE_MOVEMENTS] Riding: the body where the seat is drawn
	local sn = riding and C.s and P.nodes[M.seated()]
	if sn then
		local p = sn.node.worldPosition
		C.s.pos = {p.x, p.y - 0.5, p.z}
		local d = sn.node.worldDirection
		C.s.yaw = math.deg(math.atan2(d.x, d.z)) % 360
		C.s.frame, C.s.at = nil, nil
		C.prev, C.prev_yaw = C.s.pos, C.s.yaw
	end
	local at = body_at(dt, C.ready and C.acc / step_len or 1)
	C.draw = at
	if C.s and tonumber(C.s.yaw) then
		C.draw_yaw = lerp_yaw(C.prev_yaw or C.s.yaw, C.s.yaw, C.ready and
				C.acc / step_len or 1)
	end
	-- The seat held drawn where it is predicted
	P.pose = {}
	local seat = M.seated()
	if seat and at and not riding then
		-- [KIT_VEHICLE_MOVEMENTS] the vehicle the seat is on or under
		P.pose[M.vehicle_of(seat)] = {at[1], at[2] + 0.5, at[3], C.draw_yaw or 0}
	end
	local mode = camera_mode()
	-- ([KIT_RTS] the rts camera rts.lua's, no body of its own drawn)
	if mode == "rts" then
		M.rts_camera(dt, at, O.camera, params())
		at = nil
	elseif at or C.ctl and M.no_body() then
		-- ([KIT_NO_BODY] none put yet: the camera framed or at the origin)
		place_camera(dt, at or {0, 0, 0})
	end
	-- [KIT_PLAYER_MODEL] the players' bodies (players.lua): this one's
	-- where it is predicted, shown but in first person or in a seat
	-- ([KIT_PLANE] a side camera's facing the way it last went;
	-- [KIT_NO_BODY] none for a camera alone)
	M.draw_players(not M.no_body() and at or nil,
			mode == "side" and input_yaw() or view_yaw(), C.pitch, bd_h(),
			mode ~= "first_person" and
			(not seat or M.chair() and not M.chair_view()) and not M.spectating())
	impact_marker(dt)
	effects(dt)
end)

-- [KIT_PLANE] stage 4: the movement's draw hook (its client part's draw(s,
-- node, yaw, p): players.lua calls it for each body) and this body's state as
-- predicted, for it; [KIT_DRAWN_YAW] its yaw as drawn (degrees), between its
-- last two steps as its place is
function M.movement_draw()
	local part = C.type and P.parts[C.type]
	return type(part) == "table" and type(part.draw) == "function" and part.draw or nil
end
function M.body_state()
	return C.s
end
-- [KIT_MOVE_DRAW] the draw's p: the movement's parameters (the step's); the
-- pose's slot names (movement.pose, nil: none)
function M.movement_params()
	local m = move()
	return m and type(m.params) == "table" and m.params or {}
end
function M.movement_pose_names()
	return MV.pose_names(decl().pose)
end
function M.drawn_yaw()
	return C.draw_yaw
end

-- For a drive: "event kit_click_at <x> <y> <z> [right]" clicks (the left
-- button; the right one) where that point is on the screen
magic.SubscribeToEvent("command_seq:kit_click_at", function(_, data)
	local x, y, z, b = data:GetString("Param"):match(
			"^(%S+) (%S+) (%S+) ?(%S*)")
	local cam = O.camera:GetComponent("Camera")
	local sp = cam:WorldToScreenPoint(magic.Vector3(tonumber(x) or 0,
			tonumber(y) or 0, tonumber(z) or 0))
	local w, h = screen()
	log:info(string.format("kit: a click at %d,%d", sp.x * w, sp.y * h))
	if b ~= "right" and M.play_press(sp.x * w, sp.y * h, function()
		return sp.x * w, sp.y * h
	end) then
		return M.part_up()
	end
	click(sp.x * w, sp.y * h, b ~= "right")
end)

-- For a drive: "event kit_point_at <x> <y> <z>" points the pointer (the
-- crosshair or the cursor) where that point is on the screen, following
-- it as the camera moves; "event kit_point_at" lets go
magic.SubscribeToEvent("command_seq:kit_point_at", function(_, data)
	local x, y, z = data:GetString("Param"):match("^(%S+) (%S+) (%S+)")
	C.aim = x and magic.Vector3(tonumber(x) or 0, tonumber(y) or 0,
			tonumber(z) or 0) or nil
	log:info("kit: pointing at " .. (x and x .. "," .. y .. "," .. z or
			"the pointer's own"))
end)
-- [KIT_AIRSHIPS] For a check: "event kit_obj_cell <id> <x> <y> <z>" logs whether that
-- cell of a free object's frame is solid in the boxes this client has
magic.SubscribeToEvent("command_seq:kit_obj_cell", function(_, data)
	local id, x, y, z = data:GetString("Param"):match("^(%d+) (%S+) (%S+) (%S+)")
	local ob = C.turned_by and C.turned_by[tonumber(id)]
	local c, solid = {tonumber(x), tonumber(y), tonumber(z)}, false
	for _, b in ipairs(ob and ob.b or {}) do
		if c[1] > b[1] and c[1] < b[4] and c[2] > b[2] and c[2] < b[5] and
				c[3] > b[3] and c[3] < b[6] then
			solid = true
		end
	end
	log:info(string.format("kit: object %s cell %s,%s,%s %s", tostring(id), x, y, z,
			not ob and "unknown" or solid and "solid" or "empty"))
end)
-- [KIT_AIRSHIPS] "event kit_point_obj <id> <x> <y> <z>": the same at a point in a
-- free object's frame (a deck's cell), followed as it moves; "event kit_point_obj"
-- lets go
magic.SubscribeToEvent("command_seq:kit_point_obj", function(_, data)
	local id, x, y, z = data:GetString("Param"):match("^(%d+) (%S+) (%S+) (%S+)")
	C.aim_obj = id and {tonumber(id), tonumber(x) or 0, tonumber(y) or 0,
		tonumber(z) or 0} or nil
	local ob = id and C.turned_by and C.turned_by[tonumber(id)]
	log:info("kit: pointing at " .. (id and x .. "," .. y .. "," .. z .. " on " .. id ..
			(ob and string.format(" (at %.2f,%.2f,%.2f)", ob.x, ob.y, ob.z) or
			" (unknown)") or "the pointer's own"))
end)

-- The app's options
function M.controls(o)
	for k, v in pairs(o) do
		O[k] = v
	end
	C.hosted = true
	if TOUCH then
		make_bar()
	end
end
end
-- vim: set noet ts=4 sw=4:
