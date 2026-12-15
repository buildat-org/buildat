-- Buildat: apps/floorplanner/main/client_lua/electrical.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_ELECTRICAL] The electrical design read off the document: where each
-- box is, how long each run is, and what conductors each run carries,
-- derived from what the switches control. Nothing here touches the
-- engine or the scene: M.derive(ents, geom) is the whole of it, for the
-- inspector, the plan view's symbols and a check's log alike.
--
-- A power circuit's runs are a tree from its board (main.cpp refuses a
-- loop). Its loads are the power outlet (Schuko, 3-phase), device,
-- ceiling, wall lamp and equipment boxes on it (and a mains powered
-- cabinet, unswitched, on its one supply circuit: [FP_CABINET_MAINS]). A controller's output (a switch's gang, a thermostat, a
-- cabinet's contactor: CONTROLLERS) controls a list of loads; the outputs
-- that control the same list are a control group, combined 2-way (below),
-- in parallel or in series (power_circuit). A group of switches is 2-way
-- unless set otherwise: one gang one-way, two in different boxes two-way,
-- more with intermediate switches between them. Each run then carries:
--   PE and N towards every load past it;
--   the permanent live (each of the circuit's phases) towards every load
--   no switch controls, and towards each group's first switch (its feed);
--   two travellers along the tree path between each two switches of a
--   group next to each other in its chain;
--   a switched live from the group's last switch to each of its loads,
--   over the union of the tree paths;
--   the circuit's custom wires, on every run of it.
-- A group's chain (which switch is fed, which is last, the intermediates'
-- order) is the one of least conductor length.
local M = {}

-- (a wall lamp box a ceiling box on a wall: [FP_SYMBOLS_LAMPS_3PH])
M.ROLE = {junction = 0, switch = 1, outlet = 2, device = 3, ceiling = 4,
	equipment = 5, board = 6, thermostat = 7, cabinet = 8, wall_lamp = 9, sensor = 10}
M.ROLE_NAMES = {[0] = "Junction box", "Switch box", "Outlet box",
	"Device box", "Ceiling box", "Equipment", "Board", "Thermostat box",
	"Automation cabinet", "Wall lamp box", "Sensor box"}
-- An outlet box's kinds (its `outlet`): a 3-phase one's 5 pins L1 L2 L3 N PE
M.OUTLETS = {[0] = "Schuko", "RJ45", "3-phase"}
-- [FP_SENSORS] A sensor box's kinds (its `sensor`) and the letters its
-- symbol has (an instrument bubble's: RH relative humidity, M a magnetic
-- door contact)
M.SENSORS = {[0] = "temperature", "humidity", "presence", "door contact", "other"}
M.SENSOR_CODES = {[0] = "T", "RH", "P", "M", "S"}
-- A circuit's kinds
M.KINDS = {[0] = "power", "data", "sensor"}
-- Its signal (its `signal`): on the sensor bus (its circuit's
-- conductors), else point-to-point, a cable of its own to the cabinet:
-- resistive (an NTC's two wires), a 4-20 mA loop's two, or a 24 V
-- supply and `count` voltage outputs
M.SIGNALS = {[0] = "bus", "resistive (NTC)", "4-20 mA", "voltage"}
M.SENSOR_CHOICES, M.SIGNAL_CHOICES = {}, {}
for k = 0, #M.SENSORS do
	M.SENSOR_CHOICES[k + 1] = {M.SENSORS[k], k}
end
for k = 0, #M.SIGNALS do
	M.SIGNAL_CHOICES[k + 1] = {M.SIGNALS[k], k}
end
-- A point-to-point sensor's conductors (a bus sensor's none: its bus's)
function M.sensor_wires(i)
	if i.signal == 1 then
		return {"R1", "R2"}
	elseif i.signal == 2 then
		return {"+24V", "4-20mA"}
	elseif i.signal == 3 then
		local w = {"GND", "24V"}
		for k = 1, i.count do
			w[#w + 1] = "OUT" .. k
		end
		return w
	end
end
-- What a sensor is, as the listing and the PDF say it: "temperature
-- sensor, 4-20 mA, 2 wires"
function M.sensor_text(i)
	local w = M.sensor_wires(i)
	return M.SENSORS[i.sensor] .. " sensor, " .. M.SIGNALS[i.signal] ..
			(i.signal == 3 and " x" .. i.count or "") .. (w and ", " .. #w .. " wires" or "")
end

-- **The controllers**: the roles whose outputs switch loads, an output's
-- loads its list controls<n>. outputs, their count (nil: the box's gangs,
-- up to max); n, it takes the circuit's PE and N as a load does; poles, an
-- output switches a pole on each circuit its loads are on (else it has
-- one, and over two circuits warns); spares, an output linked to nothing
-- is no warning; output, what the panel calls one; insert, its kind for
-- the listing and the inspector (a switch's in a 2-way group by its
-- chain); short, the plan's insert label, in Finnish as "vaihto" and
-- "risti" are. Each role's symbol is tool_electrical.lua's symbol(). A
-- timer, a motion sensor or a dimmer would be one more line.
-- simplified: a cabinet takes neither PE nor N: its contactors' coils and
-- the automation system's supply are out of scope (the user), unless
-- mains powered ([FP_CABINET_MAINS] its `mains`): then a 1-phase load on
-- its supply circuit as a socket outlet is, PE, N and L to it (its other
-- circuits' runs to it as unchecked)
M.OUTPUTS = 24 -- main.cpp's EB_OUTPUTS
M.CONTROLLERS = {
	[M.ROLE.switch] = {max = 2, output = "gang", insert = "1-way"},
	[M.ROLE.thermostat] = {outputs = 1, n = true, output = "output",
		insert = "thermostat", short = "termostaatti"},
	[M.ROLE.cabinet] = {max = M.OUTPUTS, poles = true, spares = true,
		output = "contactor", insert = "contactor", short = "kontaktori"},
}
function M.outputs(b)
	local k = M.CONTROLLERS[b.ints.role]
	return k and (k.outputs or b.ints.gangs) or 0
end
-- **How a group's outputs combine** (the loads several outputs share), by
-- an output's `mode`: 2-way (switches only) with travellers and
-- intermediates; parallel, any output closes the loads; series, all must,
-- in the group's order
M.MODES = {"2-way", "parallel", "series"}
-- ([FP_SENSORS] 4 to 13 a sensor circuit's cable (a run's own too), CAT5E
-- a data circuit's; 7 to 12 instrumentation cable insulated for mains,
-- 300/500 V, by pairs)
M.SECTIONS = {"1.5 mm2", "2.5 mm2", "6.0 mm2", "CAT5E", "J-Y(St)Y 2x2x0.8",
	"alarm 4x0.22+2x0.5", "300/500 V 1x2x0.75", "300/500 V 2x2x0.75",
	"300/500 V 4x2x0.75", "300/500 V 1x2x0.75 screened",
	"300/500 V 2x2x0.75 screened", "300/500 V 4x2x0.75 screened",
	"KNX bus cable (4 kV sheath, EN 50090)"}
-- [FP_SENSORS] Beside mains (SFS 6000-5-52 528.1, SELV/PELV 414.4) a
-- signal cable is insulated for it (rated: in a conduit and, its
-- terminals apart from the mains ones, in a box); a KNX cable's 4 kV
-- sheath in a conduit only (spliced in a box it separates nothing).
-- CAT5E, J-Y(St)Y and the alarm cable are telecom cables: neither.
-- screened: against interference only (EMC), a foil not a protective
-- screen
local RATED = {[7] = true, [8] = true, [9] = true, [10] = true, [11] = true, [12] = true}
local SCREENED = {[5] = true, [10] = true, [11] = true, [12] = true, [13] = true}
-- [FP_SENSORS] A sensor bus's conductors where its circuit names none:
-- the supply and an RS-485 pair, daisy-chained and branched between the
-- sensor boxes (a 2x2 twisted pair cable carries them, CAT5E too)
M.SENSOR_BUS = "GND,24V,RS485A,RS485B"
-- The conductors each sensor cable has (CAT5E's four pairs)
local CORES = {[4] = 8, [5] = 4, [6] = 6, [7] = 2, [8] = 4, [9] = 8, [10] = 2, [11] = 4,
	[12] = 8, [13] = 4}
-- As a cable's name has them
local SECTION_MM = {"1.5", "2.5", "6"}
M.ROUTES = {[0] = "in the wall's cavity", "in the floor's cavity",
	"in the ceiling's cavity", "on the wall's surface",
	"on the ceiling's surface"}
M.CABLES = {[0] = "by the conductors", "ML", "MMJ", "MCMK", "CAT5E"}
M.CONDUCTORS = {{1, "PE"}, {2, "N"}, {4, "L1"}, {8, "L2"}, {16, "L3"}}

local function bit(v, b)
	return math.floor(v / b) % 2 == 1
end
M.bit = bit

local function settings(ents)
	for _, e in pairs(ents) do
		if e.type == "settings" then
			return e.ints
		end
	end
	return {}
end

local function is_load(b)
	local r = b.ints.role
	return r == M.ROLE.device or r == M.ROLE.ceiling or r == M.ROLE.equipment or
			r == M.ROLE.wall_lamp or r == M.ROLE.outlet and b.ints.outlet ~= 1
end
M.is_load = is_load

-- A wall's a end, direction, length and face offsets
function M.wall_line(ents, id, geom)
	local w = ents[id]
	local a, b = w and ents[w.ints.a], w and ents[w.ints.b]
	if not (a and b) then
		return nil
	end
	local dx, dz = b.ints.x - a.ints.x, b.ints.z - a.ints.z
	local l = geom.len(dx, dz)
	if l == 0 then
		return nil
	end
	local lo, ro = geom.offsets(geom.wall_thickness(ents, w), w.ints.justify, w.ints.shift)
	return {ax = a.ints.x, az = a.ints.z, ux = dx / l, uz = dz / l, len = l,
			lo = lo, ro = ro, wall = w}
end

-- Where a box is in its layout's plan: on its wall's face (and the point
-- on the wall's line), or its own x, z on the ceiling
function M.box_xz(ents, b, geom)
	local i = b.ints
	local f = i.wall ~= 0 and M.wall_line(ents, i.wall, geom)
	if not f then
		return i.x, i.z, i.x, i.z
	end
	local lx, lz = f.ax + f.ux * i.along, f.az + f.uz * i.along
	local off = i.side == 0 and f.lo or -f.ro
	return lx - f.uz * off, lz + f.ux * off, lx, lz
end

-- **The ceiling over a point**, the one rule (editor.lua's M.ceiling_at
-- too): the smallest of the rooms ({pts =, ceiling =}, by id) the point
-- is in, its own ceiling if it has one; else the plan's (def)
function M.ceiling_in(rooms, x, z, geom, def)
	local best, area = nil, math.huge
	for _, r in ipairs(rooms) do
		if #r.pts >= 3 and geom.point_in_polygon(x, z, r.pts) then
			local a = math.abs(geom.area(r.pts))
			if a < area then
				best, area = r, a
			end
		end
	end
	return best and best.ceiling > 0 and best.ceiling or def
end

-- Each layout's rooms with their outlines, and the plan's ceiling: for
-- ceiling_at, made once by a caller that asks it many times (derive, the
-- 3D boxes)
function M.ceilings(ents)
	local out = {}
	for _, e in pairs(ents) do
		if e.type == "room" then
			local pts, lay = {}, nil
			for _, n in ipairs(e.lists.nodes) do
				local ne = ents[n]
				if not ne or lay and ne.ints.layout ~= lay then
					pts = {}
					break
				end
				lay = ne.ints.layout
				pts[#pts + 1] = {ne.ints.x, ne.ints.z}
			end
			if #pts >= 3 then
				out[lay] = out[lay] or {}
				table.insert(out[lay], {id = e.id, pts = pts, ceiling = e.ints.ceiling})
			end
		end
	end
	for _, l in pairs(out) do
		table.sort(l, function(a, b) return a.id < b.id end)
	end
	return {rooms = out, ceiling = settings(ents).ceiling or 2600}
end

-- The ceiling over a point of a layout: the smallest room's there, else
-- the plan's; c from ceilings(ents), else made here
function M.ceiling_at(ents, layout, x, z, geom, c)
	c = c or M.ceilings(ents)
	return M.ceiling_in(c.rooms[layout] or {}, x, z, geom, c.ceiling)
end

-- **A stack**: boxes on one face of a wall at one point, at different
-- heights (the user: "an outlet near the floor, and a switch box at hand
-- level, right on top of each other")
-- simplified: within 50 mm along, two at a time
M.STACK_MM = 50
function M.stacked(a, b)
	local i, j = a.ints, b.ints
	return i.wall ~= 0 and i.wall == j.wall and i.side == j.side and
			i.layout == j.layout and math.abs(i.along - j.along) <= M.STACK_MM
end

-- **A box off the walls** ([FP_ELEC_CRAWL]) is on the ceiling, in the
-- attic or in the crawl space (`place` 0, 1, 2): its height, so its runs'
-- lengths, through the ceiling up or through the floor down.
-- simplified: one depth for every plan: the attic box on top of a 300 mm
-- ceiling structure, the crawl space one under a 300 mm floor structure;
-- a plan setting each if real plans need others
M.PLACES = {[0] = "On the ceiling", "In the attic", "In the crawl space"}
M.ATTIC_MM, M.CRAWL_MM = 300, 300
function M.box_height(ents, b, geom, c)
	if b.ints.wall ~= 0 then
		return b.ints.height
	elseif b.ints.place == 2 then
		return -M.CRAWL_MM
	end
	local x, z = M.box_xz(ents, b, geom)
	return M.ceiling_at(ents, b.ints.layout, x, z, geom, c) +
			(b.ints.place == 1 and M.ATTIC_MM or 0)
end

-- **A box's cuboid in 3D** (a tester: "boxes with no details on them,
-- with a selectable material and dimensions"): w along its wall (a
-- ceiling box's along x), h up it (along z), d out of its face, mm; a
-- field's 0 its role's
-- simplified: picks (the user accepted): flush 80 x 80 and 10 proud of
-- the face, surface 45 deep, the board 400 x 500 x 100; a ceiling box as
-- a wall box of its kind
function M.box_size(b)
	local i = b.ints
	local w, h, d = 80, 80, i.surface == 1 and 45 or 10
	-- simplified: a cabinet the board's size
	if i.role == M.ROLE.board or i.role == M.ROLE.cabinet then
		w, h, d = 400, 500, 100
	end
	local function f(v, def)
		return (v or 0) > 0 and v or def
	end
	return f(i.size_w, w), f(i.size_h, h), f(i.size_d, d)
end

-- Where its cuboid is in its layout: the middle (x, y, z), turned yaw
-- degrees about the vertical, half sizes (hx, hy, hz) in that frame; the
-- front face's middle (fx, fy, fz), its normal (nx, ny, nz) and size (fw
-- by fh). A wall box's back on the wall's face, its middle at its height;
-- a ceiling box's top on the ceiling (an attic one's bottom over it, a
-- crawl space one's top under the floor, box_height).
function M.box_solid(ents, b, geom, c)
	local w, h, d = M.box_size(b)
	local x, z = M.box_xz(ents, b, geom)
	local y = M.box_height(ents, b, geom, c)
	local f = b.ints.wall ~= 0 and M.wall_line(ents, b.ints.wall, geom)
	local s = {fw = w, fh = h}
	if f then
		local nx, nz = -f.uz, f.ux
		if b.ints.side == 1 then
			nx, nz = -nx, -nz
		end
		s.nx, s.ny, s.nz = nx, 0, nz
		s.yaw = math.deg(math.atan2(-f.uz, f.ux))
		s.hx, s.hy, s.hz = w / 2, h / 2, d / 2
	else
		-- (an attic one's bottom on the ceiling structure, facing up)
		s.nx, s.ny, s.nz = 0, b.ints.place == 1 and 1 or -1, 0
		s.yaw, s.hx, s.hy, s.hz = 0, w / 2, d / 2, h / 2
	end
	s.x, s.y, s.z = x + s.nx * d / 2, y + s.ny * d / 2, z + s.nz * d / 2
	s.fx, s.fy, s.fz = x + s.nx * d, y + s.ny * d, z + s.nz * d
	return s
end

local function placement(ents, layout)
	local l = ents[layout]
	return l and l.ints or {x = 0, y = 0, z = 0, yaw = 0}
end

-- A point of one layout in another's frame
local function between(ents, from, to, x, y, z, geom)
	if from == to then
		return x, y, z
	end
	local f, t = placement(ents, from), placement(ents, to)
	local wx, wy, wz = geom.rot(x, y, z, 0, f.yaw / 1000, 0)
	wx, wy, wz = wx + f.x - t.x, wy + f.y - t.y, wz + f.z - t.z
	return geom.unrot(wx, wy, wz, 0, t.yaw / 1000, 0)
end

-- A run's path in its a box's layout: {{x, z}, ...} from a's face through
-- its points to b's, b's height there, and the height of the route's
-- horizontal part. Its length is the path's plus the drops from each box
-- to that height: a riser's is the floors' difference. A run within a
-- stack, with no points, goes up the wall from one box to the other,
-- whatever its route (the floor's or the ceiling's took it down or up and
-- back), and the fifth value says so.
function M.run_path(ents, r, geom, c)
	local a, b = ents[r.ints.a], ents[r.ints.b]
	local la = a.ints.layout
	local ax, az = M.box_xz(ents, a, geom)
	local pts = {{ax, az}}
	local p = r.lists.pts or {}
	for i = 1, #p - 1, 2 do
		pts[#pts + 1] = {p[i], p[i + 1]}
	end
	local bx, bz = M.box_xz(ents, b, geom)
	local hb = M.box_height(ents, b, geom, c)
	bx, hb, bz = between(ents, b.ints.layout, la, bx, hb, bz, geom)
	pts[#pts + 1] = {bx, bz}
	local ha = M.box_height(ents, a, geom, c)
	if #p == 0 and M.stacked(a, b) then
		return pts, 0, math.abs(ha - hb), math.max(ha, hb), true
	end
	local route = r.ints.route
	local e
	if route == 1 then
		e = 0
	elseif route == 2 or route == 4 then
		e = M.ceiling_at(ents, la, ax, az, geom, c)
	elseif r.ints.elev > 0 then
		e = r.ints.elev
	else
		e = b.ints.layout == la and math.max(ha, hb) or ha
	end
	local horiz = 0
	for i = 2, #pts do
		horiz = horiz + geom.len(pts[i][1] - pts[i - 1][1], pts[i][2] - pts[i - 1][2])
	end
	return pts, horiz, math.abs(ha - e) + math.abs(hb - e), e
end

-- [FP_BOX_LABEL] A box's label as written in it: "<circuits>-<label>", the
-- numbers of the circuits whose runs reach it sorted ("5,7-J1"); the label
-- alone with no run; "" with no label ([FP_AUTO_BOX_LABEL] auto: its auto
-- label, [FP_PDF_TABLE_EXISTING] its circuits and "*" its id, "4-*257",
-- "*257" with no run or on a board or a cabinet: the "*" says the user
-- set none)
-- simplified: a scan of the plan a labelled box (an auto one's too); a
-- box-to-circuits map kept by the document's generation if a big plan's
-- lists get slow
-- [FP_MULTI_BOARD] Each board's prefix to its circuits' numbers: its
-- number and "." where its building (its layout's group) has more boards,
-- else ""; bld[id] its building, many: boards in more than one;
-- derive keeps the last for circuit_label
function M.board_prefixes(ents)
	local by, out, n = {}, {bld = {}}, 0
	for _, e in pairs(ents) do
		if e.type == "ebox" and e.ints.role == M.ROLE.board then
			local l = ents[e.ints.layout]
			local g = l and l.strs.group or ""
			n = n + (by[g] and 0 or 1)
			by[g] = by[g] or {}
			table.insert(by[g], e)
			out.bld[e.id] = M.building_name(ents, e.ints.layout, g)
		end
	end
	-- (buildings with boards: an old plan's one board lists as before)
	out.many = n > 1
	for _, bs in pairs(by) do
		for _, b in ipairs(bs) do
			out[b.id] = #bs > 1 and b.ints.number .. "." or ""
		end
	end
	return out
end
local pre_ents, pre
-- A circuit's label, "<board>.<circuit>" or its number alone ("?" none)
function M.circuit_label(ents, c)
	if not c then
		return "?"
	end
	local p = (pre_ents == ents and pre or M.board_prefixes(ents))[c.ints.board]
	return (p or "") .. c.ints.number
end
-- [FP_MULTI_BOARD] A circuit named plan-wide (lists, warnings): its
-- building first where the plan has more than one, "Annex 1.3"
function M.circuit_ref(ents, c)
	local p = pre_ents == ents and pre or M.board_prefixes(ents)
	local b = c and p.many and p.bld[c.ints.board]
	return (b and b .. " " or "") .. M.circuit_label(ents, c)
end
-- A control group's building, by its key's first box ("12,15"), or a box's
-- (the most of its boxes', the first's of a tie; across: on more than one)
function M.group_building(ents, key)
	local n, best, bn, k = {}, nil, 0, 0
	for id in tostring(key):gmatch("%d+") do
		local b = ents[tonumber(id)]
		local l = b and ents[b.ints.layout]
		local g = l and l.strs.group or ""
		k = k + (n[g] and 0 or 1)
		n[g] = (n[g] or 0) + 1
		if n[g] > bn then
			best, bn = g, n[g]
		end
	end
	return best or "", k > 1
end
-- A building's name: its group, an ungrouped layout's its floor's name
function M.building_name(ents, layout, group)
	local l = ents[layout]
	return group ~= "" and group or l and l.strs.name or "?"
end
-- A board's building (its layout's group)
function M.building_of(ents, board)
	local b, l = ents[board], nil
	l = b and ents[b.ints.layout]
	return l and l.strs.group
end
-- A label's sort key: 2.3 after 1.12, a plain one by its number
function M.label_key(l)
	local b, n = tostring(l):match("(%d+)%.(%d+)$")
	return b and tonumber(b) * 1000 + tonumber(n) or
			tonumber(tostring(l):match("(%d+)$")) or 0
end
-- (by building, then by number)
local function by_label(a, b)
	local ga, gb = tostring(a):match("^(.*) [%d.]+$") or "",
			tostring(b):match("^(.*) [%d.]+$") or ""
	if ga ~= gb then
		return ga < gb
	end
	return M.label_key(a) < M.label_key(b)
end
M.by_label = by_label

function M.box_label(ents, id, auto)
	local l = ents[id] and ents[id].strs.label or ""
	if l == "" then
		if not (auto and ents[id]) then
			return ""
		end
		-- (a board's and a cabinet's alone: on most circuits, a long list)
		local r = ents[id].ints.role
		l = "*" .. id
		if r == M.ROLE.board or r == M.ROLE.cabinet then
			return l
		end
	end
	local seen, nums = {}, {}
	for _, e in pairs(ents) do
		local c = e.type == "erun" and (e.ints.a == id or e.ints.b == id) and
				ents[e.ints.circuit]
		local n = c and M.circuit_label(ents, c)
		if n and not seen[n] then
			seen[n] = true
			nums[#nums + 1] = n
		end
	end
	table.sort(nums, by_label)
	return #nums > 0 and table.concat(nums, ",") .. "-" .. l or l
end
-- [FP_LABEL_PLUS] A label typed as "H30+": "H<n>", n the smallest from 30
-- (no digits: 1) no other box in the plan has; typed leading zeros keep
-- their width. Any other text as it is.
-- simplified: past 15 digits (a double's exact range) the text as typed
function M.next_label(ents, id, text)
	local p, d = text:match("^(.-)(%d*)%+$")
	if not p or #d > 15 then
		return text
	end
	local used = {}
	for eid, e in pairs(ents) do
		if e.type == "ebox" and eid ~= id then
			used[e.strs.label or ""] = true
		end
	end
	local n, f = tonumber(d) or 1, "%0" .. math.max(#d, 1) .. "d"
	while used[p .. f:format(n)] do
		n = n + 1
	end
	return p .. f:format(n)
end

-- A box's name in the lists: its label and its own name ("5-K1 Living
-- room"), the label alone, the name alone, else its role's and id
-- (plain: without the label, the view's "Box name" alone)
function M.box_name(ents, id, plain)
	local b = ents[id]
	if not b then
		return "box " .. tostring(id)
	end
	local l = not plain and M.box_label(ents, id) or ""
	-- ([FP_MULTI_BOARD] a board's number first where its building has more:
	-- "2: Board 2")
	local p = b.ints.role == M.ROLE.board and
			(pre_ents == ents and pre or M.board_prefixes(ents))[id] or ""
	p = p ~= "" and p:sub(1, -2) .. ": " or ""
	if b.strs.name ~= "" then
		return p .. (l ~= "" and l .. " " .. b.strs.name or b.strs.name)
	end
	return p .. (l ~= "" and l or M.ROLE_NAMES[b.ints.role]:lower() .. " " .. id)
end

-- [FP_ELEC_LOOP_ASK] The runs of the circuit on its tree path from box a
-- to box b, from b's end: what a run a-b would make a loop with; nil
-- when a and b are not joined by its runs
function M.loop_path(ents, circuit, a, b)
	local adj = {}
	for id, e in pairs(ents) do
		if e.type == "erun" and e.ints.circuit == circuit and e.ints.unchecked ~= 1 then
			for _, p in ipairs({{e.ints.a, e.ints.b}, {e.ints.b, e.ints.a}}) do
				adj[p[1]] = adj[p[1]] or {}
				table.insert(adj[p[1]], {from = p[1], to = p[2], run = id})
			end
		end
	end
	local par, queue, qi = {[a] = false}, {a}, 1
	while queue[qi] do
		for _, e in ipairs(adj[queue[qi]] or {}) do
			if par[e.to] == nil then
				par[e.to] = e
				queue[#queue + 1] = e.to
			end
		end
		qi = qi + 1
	end
	if par[b] == nil then
		return nil
	end
	local out, v = {}, b
	while par[v] do
		out[#out + 1] = par[v].run
		v = par[v].from
	end
	return out
end

local function run_name(ents, r, c)
	return "Run " .. M.box_name(ents, r.ints.a) .. " - " .. M.box_name(ents, r.ints.b) ..
			" (circuit " .. M.circuit_ref(ents, c) .. ")"
end

-- **A warning** (the user: "like a box not being connected to any
-- circuit, or a circuit not being connected to the main panel"): what it
-- says, the box, run or circuit it is about, its kind. The kinds, in the
-- order the list has them:
M.WARN_KINDS = {"circuit_runs", "circuit_board", "box_circuit", "data_power",
	"phase3", "data_open", "data_mixed", "sensor_line", "gang_nothing", "switch_circuit", "switch_other",
	"pole", "run_board", "section", "conduit_full", "exist_stale", "exist_cable",
	"signal_name", "box_label",
	-- ([FP_STRUCT_WALLS] a wall's face and its structure's surface, added
	-- by tool_structure.lua; [FP_FRAMING_VIEW] a flush box on the framing
	-- or deeper than its cavity, by framing.lua)
	"wall_surface", "box_framing"}
-- [FP_EL_UNCHECKED] A run's or a box's checkbox (and the Run tool's): none
-- of the server's route and circuit rules, none of these warnings
M.UNCHECKED = "Unchecked (no rules, no warnings)"
-- (circuit: of a box's warning about one, so that each is hidden alone)
local function warn(out, kind, id, text, circuit)
	out.warnings[#out.warnings + 1] = {text = text, id = id, kind = kind,
			circuit = circuit}
end
-- The largest fuse each cross section is behind (SFS 6000 in practice: 1.5
-- mm2 10 A, 2.5 mm2 16 A in cavities)
-- simplified: 6.0 mm2 25 A, the user's pick; one table for every route
-- and installation method
M.SECTION_FUSE = {10, 16, 25}

-- [FP_EL_SIGNAL_NAMES] A controller's kept signal names, one an output
-- ("" automatic), from its `signals`; and back, for its n outputs
function M.signals(b)
	local t = {}
	for w in ((b.strs.signals or "") .. ","):gmatch("([^,]*),") do
		t[#t + 1] = w:match("^%s*(.-)%s*$")
	end
	return t
end
function M.signals_text(t, n)
	local l = {}
	for g = 1, n do
		l[g] = t[g] or ""
	end
	return (table.concat(l, ","):gsub(",+$", ""))
end

-- The outputs that control the same loads, by that list: {key, loads
-- (ids, sorted), name, mode (M.MODES' index), gangs = {{box, gang, kind
-- (its CONTROLLERS entry), mode, pos, signal}, ...} in the group's order,
-- signal, names, twice}. The
-- mode is the first output's that has one (in box order), else 2-way for
-- switches only and parallel with any other; 2-way with another, parallel.
-- The order: by place (`order`; none last), then box and output.
-- [FP_EL_SIGNAL_NAMES] signal: its kept name, the first output's in its
-- order that has one (nil: automatic); names: its outputs' names, each
-- once ("" none), more than one when they disagree; twice: another group
-- keeps the same name.
-- simplified: outputs that disagree on the mode take the first's
local function control_groups(ents)
	local groups, list = {}, {}
	local ids = {}
	for id, e in pairs(ents) do
		if e.type == "ebox" and M.CONTROLLERS[e.ints.role] then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local e = ents[id]
		local sig = M.signals(e)
		for g = 1, M.outputs(e) do
			local loads = {}
			for _, l in ipairs(e.lists["controls" .. g] or {}) do
				if ents[l] then
					loads[#loads + 1] = l
				end
			end
			if #loads > 0 then
				table.sort(loads)
				local key = table.concat(loads, ",")
				local gr = groups[key]
				if not gr then
					local names = {}
					for k, l in ipairs(loads) do
						names[k] = M.box_name(ents, l)
					end
					gr = {key = key, loads = loads, gangs = {},
							name = table.concat(names, " + ")}
					groups[key] = gr
					list[#list + 1] = gr
				end
				gr.gangs[#gr.gangs + 1] = {box = id, gang = g,
						kind = M.CONTROLLERS[e.ints.role], mode = (e.lists.mode or {})[g] or 0,
						pos = (e.lists.order or {})[g] or 0, signal = sig[g] or ""}
			end
		end
	end
	for _, gr in ipairs(list) do
		local switches, mode = true, 0
		for _, s in ipairs(gr.gangs) do
			switches = switches and ents[s.box].ints.role == M.ROLE.switch
			mode = mode ~= 0 and mode or s.mode
		end
		gr.mode = (mode == 0 or mode == 1 and not switches) and
				(switches and 1 or 2) or mode
		table.sort(gr.gangs, function(x, y)
			local px, py = x.pos > 0 and x.pos or math.huge, y.pos > 0 and y.pos or
					math.huge
			if px ~= py then
				return px < py
			end
			return x.box * 100 + x.gang < y.box * 100 + y.gang
		end)
		local seen = {}
		gr.names = {}
		for _, s in ipairs(gr.gangs) do
			gr.signal = gr.signal or s.signal ~= "" and s.signal or nil
			if not seen[s.signal] then
				seen[s.signal] = true
				gr.names[#gr.names + 1] = s.signal
			end
		end
	end
	-- (names compared ignoring case: "a" and "A" are one on site; in a
	-- building: [FP_MULTI_BOARD])
	local kept = {}
	for _, gr in ipairs(list) do
		local k = M.group_building(ents, gr.key) .. "\0" .. (gr.signal or ""):upper()
		kept[k] = (kept[k] or 0) + 1
	end
	for _, gr in ipairs(list) do
		gr.twice = gr.signal and kept[M.group_building(ents, gr.key) .. "\0" ..
				gr.signal:upper()] > 1
	end
	table.sort(list, function(x, y) return x.key < y.key end)
	return list
end
M.control_groups = control_groups

-- The orders a chain of switches may take: every one up to 5, else
-- nearest the board first
-- simplified: past five switches in a group, one order
local function orders(sw, depth)
	if #sw > 5 then
		local o = {}
		for i, s in ipairs(sw) do
			o[i] = s
		end
		table.sort(o, function(x, y)
			if depth[x.box] ~= depth[y.box] then
				return depth[x.box] < depth[y.box]
			end
			return x.box * 10 + x.gang < y.box * 10 + y.gang
		end)
		return {o}
	end
	local out = {}
	local function perm(prefix, rest)
		if #rest == 0 then
			out[#out + 1] = prefix
			return
		end
		for i = 1, #rest do
			local p, r = {}, {}
			for _, v in ipairs(prefix) do
				p[#p + 1] = v
			end
			p[#p + 1] = rest[i]
			for j, v in ipairs(rest) do
				if j ~= i then
					r[#r + 1] = v
				end
			end
			perm(p, r)
		end
	end
	perm({}, sw)
	return out
end

-- One power circuit's runs: each run's conductors, into out
local function power_circuit(ents, c, runs, groups, out)
	local adj = {}
	for _, r in ipairs(runs) do
		for _, e in ipairs({{r.ints.a, r.ints.b}, {r.ints.b, r.ints.a}}) do
			adj[e[1]] = adj[e[1]] or {}
			table.insert(adj[e[1]], {run = r.id, to = e[2]})
		end
	end
	-- The tree from the board: each box's parent and the run to it
	local root = c.ints.board
	local par, par_run, depth = {}, {}, {[root] = 0}
	local queue, qi = {root}, 1
	while queue[qi] do
		local v = queue[qi]
		qi = qi + 1
		table.sort(adj[v] or {}, function(x, y) return x.run < y.run end)
		for _, e in ipairs(adj[v] or {}) do
			if depth[e.to] == nil then
				depth[e.to] = depth[v] + 1
				par[e.to], par_run[e.to] = v, e.run
				queue[#queue + 1] = e.to
			end
		end
	end
	local cr = out.circuits[c.id]
	-- ([FP_EL_UNCHECKED] unchecked runs only: none of their warnings)
	local checked = false
	for _, r in ipairs(runs) do
		checked = checked or r.ints.unchecked ~= 1
	end
	if #runs == 0 then
		warn(out, "circuit_runs", c.id, "Circuit " .. M.circuit_ref(ents, c) .. ": no runs")
	elseif qi == 2 and checked then
		warn(out, "circuit_board", c.id, "Circuit " .. M.circuit_ref(ents, c) ..
				": no run reaches the board")
	end
	local data, through = {}, {}
	for _, r in ipairs(runs) do
		if depth[r.ints.a] == nil and r.ints.unchecked ~= 1 then
			out.runs[r.id].warn = "not connected to the board"
			warn(out, "run_board", r.id, run_name(ents, r, c) ..
					": not connected to the board")
		end
		-- Its end b toward the board
		out.runs[r.id].rev = par_run[r.ints.a] == r.id
		for _, x in ipairs(r.ints.unchecked ~= 1 and {r.ints.a, r.ints.b} or {}) do
			local i = ents[x].ints
			if i.role == M.ROLE.outlet and i.outlet == 1 and not data[x] then
				data[x] = true
				warn(out, "data_power", x, M.box_name(ents, x) ..
						": a data outlet on power circuit " .. M.circuit_ref(ents, c), c.id)
			end
			-- [FP_SENSORS] A sensor box fed by a power circuit is its supply
			-- (its data by wifi, or a bus or data circuit's); the circuit
			-- going on from it to another box is mains passing through
			through[x] = (through[x] or 0) + (i.role == M.ROLE.sensor and 1 or 0)
			if through[x] == 2 then
				warn(out, "data_power", x, M.box_name(ents, x) .. ": power circuit " ..
						M.circuit_ref(ents, c) .. " passes through a sensor box", c.id)
			end
			-- [FP_SYMBOLS_LAMPS_3PH] A 3-phase outlet's L1 L2 L3 N PE
			if i.role == M.ROLE.outlet and i.outlet == 2 and not data[x] then
				data[x] = true
				local miss = {}
				for _, p in ipairs(M.CONDUCTORS) do
					if not bit(c.ints.cond, p[1]) then
						miss[#miss + 1] = p[2]
					end
				end
				if #miss > 0 then
					warn(out, "phase3", x, M.box_name(ents, x) .. ": a 3-phase outlet on circuit " ..
							M.circuit_ref(ents, c) .. ", which has no " .. table.concat(miss, ", "), c.id)
				end
			end
		end
	end
	local function path(u, v)
		local edges = {}
		while depth[u] > depth[v] do
			edges[#edges + 1] = par_run[u]
			u = par[u]
		end
		while depth[v] > depth[u] do
			edges[#edges + 1] = par_run[v]
			v = par[v]
		end
		while u ~= v do
			edges[#edges + 1] = par_run[u]
			edges[#edges + 1] = par_run[v]
			u, v = par[u], par[v]
		end
		return edges
	end
	local len = function(id) return out.runs[id].len end
	local function add(set, edges, n)
		for _, e in ipairs(edges) do
			set[e] = (set[e] or 0) + (n or 1)
		end
	end
	local pe, live = {}, {}
	-- This circuit's groups: their loads and switches on its tree
	local switched, mine = {}, {}
	for _, g in ipairs(groups) do
		local loads = {}
		for _, l in ipairs(g.loads) do
			if depth[l] and is_load(ents[l]) and not switched[l] then
				loads[#loads + 1] = l
			end
		end
		if #loads > 0 then
			-- (its loads on this circuit, which a group over several is not)
			local sw, names = {}, {}
			for k, l in ipairs(loads) do
				names[k] = M.box_name(ents, l)
			end
			for _, s in ipairs(g.gangs) do
				if depth[s.box] then
					sw[#sw + 1] = s
				else
					-- ([FP_EL_UNCHECKED] an unchecked box's not)
					cr.warn[#cr.warn + 1] = ents[s.box].ints.unchecked ~= 1 and
							"group '" .. g.name .. "': " .. M.box_name(ents, s.box) ..
							" is not on this circuit's runs" or nil
					-- (listed once every circuit's tree is known)
					out.off[#out.off + 1] = {box = s.box, name = table.concat(names, " + "),
							c = c}
				end
			end
			if #sw > 0 then
				for _, l in ipairs(loads) do
					switched[l] = true
				end
				mine[#mine + 1] = {g = g, loads = loads, sw = sw}
			end
		end
	end
	-- ([FP_SENSORS] a sensor box fed by a power circuit an unswitched load:
	-- its supply; not is_load, which a switch or a lamp links to; a mains
	-- powered cabinet's the same on its supply circuit, [FP_CABINET_MAINS])
	local loads = {}
	for v in pairs(depth) do
		if is_load(ents[v]) or ents[v].ints.role == M.ROLE.sensor or
				out.supply[v] and out.supply[v].c == c.id then
			loads[#loads + 1] = v
		end
	end
	table.sort(loads)
	for _, l in ipairs(loads) do
		local p = path(root, l)
		add(pe, p)
		if not switched[l] then
			for _, e in ipairs(p) do
				live[e] = 1
			end
		end
	end
	-- A parallel group's switched live: one conductor on each run of the
	-- tree that joins its outputs and its loads. On a run with a single
	-- output on one side of it and the rest on the other, that output's own
	-- before the join (s[run] its place in the group's order), else the
	-- joined one (0).
	local function parallel(o, loads, s)
		local terms, below = {}, {}
		for i, x in ipairs(o) do
			terms[#terms + 1] = {v = x.box, i = #o > 1 and i or 0}
		end
		for _, l in ipairs(loads) do
			terms[#terms + 1] = {v = l, i = 0}
		end
		-- below[v]: the ones at v or past it from the board
		for k, t in ipairs(terms) do
			local v = t.v
			while v do
				below[v] = below[v] or {}
				table.insert(below[v], k)
				v = par[v]
			end
		end
		for v, ks in pairs(below) do
			if par_run[v] and #ks < #terms then
				local own, inside = 0, {}
				for _, k in ipairs(ks) do
					inside[k] = true
				end
				for k, t in ipairs(terms) do
					if #ks == 1 and inside[k] or #ks == #terms - 1 and not inside[k] then
						own = t.i
					end
				end
				s[par_run[v]] = own
			end
		end
	end
	-- Each group's conductors by its mode. 2-way: the chain the cheapest
	-- in conductor length, its feed's live where none runs yet, two
	-- travellers between each pair, the switched live from the last to the
	-- loads. Parallel: each output fed, its switched live to the loads,
	-- joined (above). Series: the first fed, a link from each output to the
	-- next's input, the last's switched live to the loads. An output whose
	-- kind needs N gets PE and N as a load does.
	-- simplified: the groups one at a time, each given the live the ones
	-- before it brought; exact for one group
	local trav, sl, link = {}, {}, {}
	for _, m in ipairs(mine) do
		local best, best_cost = m.sw, nil
		for _, o in ipairs(m.g.mode == 1 and orders(m.sw, depth) or {}) do
			local cost = 0
			for _, e in ipairs(path(root, o[1].box)) do
				if not live[e] then
					cost = cost + len(e)
				end
			end
			for i = 2, #o do
				for _, e in ipairs(path(o[i - 1].box, o[i].box)) do
					cost = cost + 2 * len(e)
				end
			end
			local u = {}
			for _, l in ipairs(m.loads) do
				add(u, path(o[#o].box, l))
			end
			for e in pairs(u) do
				cost = cost + len(e)
			end
			if not best_cost or cost < best_cost - 1e-6 then
				best, best_cost = o, cost
			end
		end
		m.chain = best
		local t, s, x = {}, {}, {}
		for i, o in ipairs(best) do
			if i == 1 or m.g.mode == 2 then
				for _, e in ipairs(path(root, o.box)) do
					live[e] = 1
				end
			end
			if o.kind.n then
				add(pe, path(root, o.box))
			end
		end
		if m.g.mode == 2 then
			parallel(best, m.loads, s)
		else
			for i = 2, #best do
				local p = path(best[i - 1].box, best[i].box)
				if m.g.mode == 1 then
					add(t, p, 2)
				end
				for _, e in ipairs(m.g.mode == 3 and p or {}) do
					x[e] = x[e] or {}
					table.insert(x[e], i - 1)
				end
			end
			for _, l in ipairs(m.loads) do
				for _, e in ipairs(path(best[#best].box, l)) do
					s[e] = 0
				end
			end
		end
		trav[m], sl[m], link[m] = t, s, x
		local chain = {}
		for i, s in ipairs(best) do
			local kind = m.g.mode ~= 1 and s.kind.insert or #best == 1 and "1-way" or
					(i == 1 or i == #best) and "2-way (vaihto)" or "intermediate (risti)"
			out.gangs[s.box .. ":" .. s.gang] = kind
			chain[i] = s.box .. "/" .. s.gang
		end
		out.groups[#out.groups + 1] = {name = m.g.name, circuit = c.id,
				chain = chain, loads = m.loads, feed = best[1].box,
				last = best[#best].box, key = m.g.key, mode = m.g.mode,
				signal = m.g.signal, twice = m.g.twice}
	end
	-- Each run's conductors
	local cond = c.ints.cond
	local phases, lname = {}, nil
	for _, p in ipairs(M.CONDUCTORS) do
		if p[1] >= 4 and bit(cond, p[1]) then
			phases[#phases + 1] = p[2]
			lname = lname or p[2]
		end
	end
	lname = lname or "L1"
	local wires = {}
	for w in (c.strs.wires or ""):gmatch("[^,]+") do
		w = w:match("^%s*(.-)%s*$")
		if w ~= "" then
			wires[#wires + 1] = w
		end
	end
	for _, r in ipairs(runs) do
		local items = {}
		-- (group: its control group's key, gname its name: [FP_EL_SIGNAL_NAMES]
		-- two groups' loads may have one name)
		local function item(name, n, g)
			items[#items + 1] = {name = name, n = n or 1, group = g and g.key,
					gname = g and g.name}
		end
		if pe[r.id] then
			if bit(cond, 1) then item("PE") end
			if bit(cond, 2) then item("N") end
		end
		if live[r.id] then
			for _, p in ipairs(phases) do
				item(p)
			end
		end
		for _, m in ipairs(mine) do
			if trav[m][r.id] then
				item(lname .. " travellers", trav[m][r.id], m.g)
			end
		end
		for _, m in ipairs(mine) do
			for _, i in ipairs(link[m][r.id] or {}) do
				item(lname .. " link " .. i, 1, m.g)
			end
		end
		for _, m in ipairs(mine) do
			local i = sl[m][r.id]
			if i then
				item(lname .. " switched" .. (i > 0 and " " .. i or ""), 1, m.g)
			end
		end
		for _, w in ipairs(wires) do
			item(w)
		end
		out.runs[r.id].items = items
	end
	return depth
end

-- The cables a run needs for its conductors: ML one wire each, MMJ and
-- MCMK as many cores as they carry and their protective earth, several
-- cables past the biggest
-- simplified: an MMJ's green-yellow core is never a live one, so a run
-- with no PE still takes a core for it; past five cores (MCMK four and
-- its concentric earth) the conductors are shared out over the fewest
-- cables. Second, their outer diameters, mm ([FP_CONDUIT_AUTO_SIZE]):
-- a sheathed cable's by its cores and section, the nearest larger entry
-- (an MCMK's concentric earth a core), the largest if none; a data cable
-- (CAT5E/CAT6 U/UTP) 5.5 mm; [FP_SENSORS] a bus cable (J-Y(St)Y
-- 2x2x0.8) 5.0 mm, an alarm cable (4x0.22+2x0.5) 5.0 mm, a 300/500 V
-- instrumentation cable of 1, 2 or 4 pairs 6.0, 7.5 or 9.5 mm, 0.5 mm
-- more screened, a KNX bus cable 5.5 mm (simplified: picks, a product's
-- may differ by a mm)
-- simplified: one product line's sizes (H07V-U/R wires, MMJ cables, an
-- MCMK taken as the MMJ of its cores); another's differ by a millimetre
-- or so; the upgrade a per-plan table
local WIRE_OD = {["1.5"] = 3.0, ["2.5"] = 3.6, ["4"] = 4.2, ["6"] = 4.8,
	["10"] = 6.0}
-- (the largest last)
local CABLE_OD = {{3, 1.5, 9}, {4, 1.5, 9.8}, {5, 1.5, 10.5}, {3, 2.5, 10},
	{5, 2.5, 11.5}, {3, 6, 13}, {5, 6, 15.5}}
local function cable_od(cores, mm)
	local best = CABLE_OD[#CABLE_OD][3]
	for _, c in ipairs(CABLE_OD) do
		if c[1] >= cores and c[2] >= tonumber(mm) and c[3] < best then
			best = c[3]
		end
	end
	return best
end
local function cables(kind, n_pe, n, section)
	local mm = SECTION_MM[section] or "1.5"
	if n == 0 then
		return "none", {}
	end
	if kind >= 4 then
		return M.SECTIONS[kind], {({5.5, 5.0, 5.0, 6.0, 7.5, 9.5, 6.5, 8.0, 10.0, 5.5})[kind - 3]}
	elseif kind == 1 then
		local d = {}
		for i = 1, n do
			d[i] = WIRE_OD[mm]
		end
		return "ML " .. mm .. " mm2 x" .. n, d
	end
	local live = n - n_pe
	local k = math.max(1, math.ceil(live / 4))
	local out, d = {}, {}
	for i = 1, k do
		local q = math.floor(live / k) + (i <= live % k and 1 or 0)
		if kind == 3 then
			out[i] = "MCMK " .. math.max(2, q) .. "x" .. mm .. "/" .. mm
			d[i] = cable_od(math.max(2, q) + 1, mm)
		else
			out[i] = "MMJ " .. math.max(3, q + 1) .. "x" .. mm .. "S"
			d[i] = cable_od(math.max(3, q + 1), mm)
		end
	end
	return table.concat(out, " + "), d
end
M.cables = cables

-- [FP_CONDUIT_AUTO_SIZE] A conduit's size for cables and wires of these
-- outer diameters: a run's own size (own > 0) as is, else the smallest
-- standard one in [min, max] they fit: one alone at most 75 % of its
-- inner diameter, several at most 35 % of its inner area (4 x 1.5 mm2
-- wires 16 mm, 5 x 20 mm); none, max ([FP_CONDUIT_RANGE], a max under
-- min counts as min). Second, a warning: an own size too small for them
-- (exist: an existing conduit's, said so), or none in the range big
-- enough. Inner diameters of flexible PVC conduit (EN 61386-22, light).
-- simplified: a size over the largest standard one is taken to fit
-- anything, unchecked (its inner diameter unknown)
local CONDUITS = {{16, 10.7}, {20, 14.1}, {25, 18.3}, {32, 24.3}, {40, 31.2},
	{50, 39.6}}
-- [FP_EXIST_CONDUIT_MIN] An existing one with no size: the smallest in
-- [min, max] taken, said so (one in the wall can't grow)
function M.conduit_size(ods, own, min, max, exist)
	local a, big = 0, CONDUITS[#CONDUITS][1]
	local taken = exist and own == 0 and M.conduit_size({}, 0, min, max)
	own = taken or own
	for _, d in ipairs(ods) do
		a = a + d * d
	end
	local function pick(lo)
		for _, c in ipairs(CONDUITS) do
			if c[1] >= lo and (#ods == 1 and ods[1] <= 0.75 * c[2] or
					#ods ~= 1 and a <= 0.35 * c[2] * c[2]) then
				return c[1]
			end
		end
	end
	local need = pick(0)
	if own > 0 then
		if own > big or need and own >= need then
			return own
		end
		return own, (taken and "existing conduit, size not set (" .. own .. " mm assumed)" or
				(exist and "existing " or "set ") .. own .. " mm") .. ", needs " ..
				(need and need .. " mm" or "over " .. big .. " mm")
	end
	max = math.max(min, max)
	local d = min > big and min or pick(min)
	if d and d <= max then
		return d
	end
	-- (a min between standard sizes and a max under the one it rounds to)
	if max > big or need and need <= max then
		return max
	end
	return max, "too full for a " .. max .. " mm conduit"
end

function M.items_text(items)
	local t = {}
	for i, it in ipairs(items or {}) do
		t[i] = it.name .. (it.n > 1 and " x" .. it.n or "") ..
				(it.gname and " (group '" .. it.gname .. "')" or "")
	end
	return #t > 0 and table.concat(t, ", ") or "nothing (no load past it)"
end

local function group_letters(der)
	local letter = {}
	for _, g in ipairs(der.groups) do
		letter[g.key] = g.letter
	end
	return letter
end
-- One conductor's name in the notation below (a run's `exist` marks it
-- by that); quoted, a custom name with a space
local function token(it, letter, quote)
	local g = it.group and (letter[it.group] or "?")
	local k = it.name:match(" %a+ (%d+)$") or ""
	if it.name:find(" travellers$") then
		return it.n .. "T(" .. g .. ")"
	elseif it.name:find(" switched") then
		return (it.n > 1 and it.n or "") .. "S(" .. g .. k .. ")"
	elseif it.name:find(" link %d+$") then
		return "X(" .. g .. k .. ")"
	end
	return (it.n > 1 and it.n .. "×" or "") .. ((quote and it.name:find(" ")) and
			'"' .. it.name .. '"' or it.name)
end

-- **A run's conductors as the Electrical view's label says them**,
-- short enough to sit beside the run: PE, N and the phases by name; nT(A)
-- n travellers of control group A; S(A) group A's switched live, S(A2)
-- its parallel output 2's before they join; X(A1) the series link from
-- its output 1 to output 2 (all on the circuit's first phase); a
-- circuit's own wires by name, quoted when
-- there is a space in one and more than one wire; "-" for none. The
-- groups' letters are derive()'s (groups[i].letter). On a run partly
-- there already (a renovation's), the existing ones first, then each new
-- one with a "+": "N L1 +PE"; all there or all new, as before.
-- simplified: a traveller's or a switched live's phase is not said: the
-- first phase is the only one the derivation switches.
-- [FP_PDF_SIGNALS] ctl: the control tokens alone (nT, S, X; a PDF's run
-- label), "" for none
function M.items_short(items, der, ctl)
	local letter = group_letters(der)
	local old, new, part = {}, {}, false
	for _, it in ipairs(items or {}) do
		part = part or it.exist
		if not ctl or it.group then
			local l = it.exist and old or new
			l[#l + 1] = token(it, letter, #items > 1)
		end
	end
	for _, t in ipairs(part and new or {}) do
		old[#old + 1] = "+" .. t
	end
	local t = part and old or new
	return #t > 0 and table.concat(t, " ") or ctl and "" or "-"
end

-- [FP_EL_SIGNAL_NAMES] **The legend's group lines**, "A: its loads (its
-- switches; its mode)", a group over two circuits once, sorted by name
-- (numbers in numeric order: M2 before M10); printouts are often
-- greyscale, so text marks: "*" on an automatic name and a line saying
-- what it means, "-- name used twice" on a duplicate's. shown(circuit
-- id): of the circuits shown (nil every one).
-- ([FP_MULTI_BOARD] where they are in more than one building, by
-- building, each under its name)
function M.group_legend(ents, der, shown)
	local rows, said, auto, bs, nb = {}, {}, false, {}, 0
	for _, g in ipairs(der.groups) do
		if (not shown or shown(g.circuit)) and not said[g.key] then
			said[g.key] = true
			local sw = {}
			for j, ch in ipairs(g.chain) do
				sw[j] = M.box_name(ents, tonumber(ch:match("^(%d+)")))
			end
			auto = auto or g.auto
			local b = M.group_building(ents, g.key)
			nb = nb + (bs[b] and 0 or 1)
			bs[b] = true
			local first = ents[tonumber(g.key:match("^(%d+)")) or 0]
			rows[#rows + 1] = {b = b, bn = M.building_name(ents, first and
					first.ints.layout, b), sort = g.letter:gsub("%d+", function(d)
				return ("0"):rep(12 - #d) .. d
			end), text = g.letter .. (g.auto and "*" or "") .. ": " .. g.name .. " (" ..
					table.concat(sw, ", ") .. (g.mode == 1 and "" or "; " .. M.MODES[g.mode]) ..
					")" .. (g.twice and " -- name used twice" or "")}
		end
	end
	table.sort(rows, function(a, b)
		if nb > 1 and a.b ~= b.b then
			return a.b < b.b
		end
		return a.sort ~= b.sort and a.sort < b.sort or a.sort == b.sort and a.text < b.text
	end)
	local t, last = {}, nil
	for _, r in ipairs(rows) do
		if nb > 1 and r.b ~= last then
			last, t[#t + 1] = r.b, r.bn .. ":"
		end
		t[#t + 1] = r.text
	end
	t[#t + 1] = auto and "*: not kept, may change" or nil
	return t
end

-- Everything derived: runs[id] = {pts, on, len, horiz, vert, elev, items,
-- count, text, cable, ods (its cables' outer diameters), section, conduit,
-- conduit_d, tube (its conduit's key), warn, stack (within one), rev (b
-- toward the board), conduit_exist, exist, partial, buy, buy_cable};
-- gangs["box:gang"]
-- = the insert's kind; boxes[id] = {inserts}; groups = {{name, circuit,
-- chain, loads, feed, last, key, mode, letter}} a group's on each circuit;
-- control = the control groups (control_groups); circuits[id] = {warn = {...}};
-- warnings = {{text, id, kind}, ...} in WARN_KINDS order; any_exist (a box
-- or a whole run there already), any_partial (a run partly)
function M.derive(ents, geom)
	local st = settings(ents)
	local out = {runs = {}, gangs = {}, boxes = {}, groups = {}, circuits = {},
			warnings = {}, off = {}}
	pre_ents, pre = ents, M.board_prefixes(ents)
	local reach = {}
	local by_circuit = {}
	local cids = {}
	for id, e in pairs(ents) do
		if e.type == "circuit" then
			by_circuit[id] = {}
			cids[#cids + 1] = id
			out.circuits[id] = {warn = {}}
		end
	end
	table.sort(cids)
	local rids = {}
	for id, e in pairs(ents) do
		if e.type == "erun" and ents[e.ints.a] and ents[e.ints.b] and
				by_circuit[e.ints.circuit] then
			rids[#rids + 1] = id
		end
	end
	table.sort(rids)
	local ceil = M.ceilings(ents)
	for _, id in ipairs(rids) do
		local r = ents[id]
		local pts, horiz, vert, elev, stack = M.run_path(ents, r, geom, ceil)
		-- Where each floor's plan draws it: a riser on both its floors
		local la, lb = ents[r.ints.a].ints.layout, ents[r.ints.b].ints.layout
		local on = {[la] = pts}
		if lb ~= la then
			on[lb] = {}
			for k, p in ipairs(pts) do
				local x, _, z = between(ents, la, lb, p[1], 0, p[2], geom)
				on[lb][k] = {x, z}
			end
		end
		out.runs[id] = {pts = pts, on = on, horiz = horiz, vert = vert,
				elev = elev, len = horiz + vert, items = {}, stack = stack}
		table.insert(by_circuit[r.ints.circuit], r)
	end
	-- [FP_CABINET_MAINS] A mains powered cabinet's supply ({c, choices,
	-- lost}): of the power circuits with a run to it (choices, by label),
	-- the one picked (lists.supply), else the lowest-numbered, one with a
	-- checked run first (lost: the one picked has none, or is no power
	-- circuit since)
	out.supply = {}
	for _, id in ipairs(rids) do
		local r = ents[id].ints
		for _, x in ipairs(ents[r.circuit].ints.kind == 0 and {r.a, r.b} or {}) do
			local s = ents[x].ints.mains == 1 and
					(out.supply[x] or {choices = {}, on = {}, checked = {}})
			if s and not s.on[r.circuit] then
				out.supply[x], s.on[r.circuit] = s, true
				table.insert(s.choices, r.circuit)
			end
			if s then
				s.checked[r.circuit] = s.checked[r.circuit] or r.unchecked ~= 1
			end
		end
	end
	for x, s in pairs(out.supply) do
		local ref = {}
		for _, c in ipairs(s.choices) do
			ref[c] = M.circuit_ref(ents, ents[c])
		end
		table.sort(s.choices, function(a, b)
			return by_label(ref[a], ref[b]) or not by_label(ref[b], ref[a]) and a < b
		end)
		local def = s.choices[1]
		for i = #s.choices, 1, -1 do
			def = s.checked[s.choices[i]] and s.choices[i] or def
		end
		local own = (ents[x].lists.supply or {})[1]
		s.c, s.lost = s.on[own] and own or def, own and not s.on[own] and own
	end
	local groups = control_groups(ents)
	local short = {}
	for _, cid in ipairs(cids) do
		local c = ents[cid]
		-- ([FP_SENSORS] a sensor circuit's line as a data circuit's cable,
		-- branching as power's)
		if c.ints.kind ~= 0 then
			-- [FP_SENSORS] Its sensor boxes (of its checked runs); a
			-- point-to-point one's (the lowest id's) conductors the line's
			local sensors, seen, p2p = {}, {}, nil
			for _, r in ipairs(c.ints.kind == 2 and by_circuit[cid] or {}) do
				for _, x in ipairs(r.ints.unchecked ~= 1 and {r.ints.a, r.ints.b} or {}) do
					if ents[x].ints.role == M.ROLE.sensor and not seen[x] then
						seen[x], sensors[#sensors + 1] = true, x
					end
				end
			end
			table.sort(sensors)
			for _, x in ipairs(sensors) do
				p2p = p2p or ents[x].ints.signal ~= 0 and x or nil
			end
			-- (its own names; none but spaces and commas none)
			local own = c.strs.wires:find("[^%s,]") and c.strs.wires
			local wires = own or c.ints.kind == 1 and "data" or
					p2p and table.concat(M.sensor_wires(ents[p2p].ints), ",") or M.SENSOR_BUS
			out.circuits[cid].p2p = p2p
			-- (an analog one's: EMC, below)
			local analog = p2p and ents[p2p].ints.signal ~= 2
			-- (of its checked runs, as the server's rules: [FP_EL_UNCHECKED])
			local at, boxes, n = {}, 0, 0
			for _, r in ipairs(by_circuit[cid]) do
				-- (a sensor bus's each conductor, a data cable's label one)
				local items = {}
				for w in (c.ints.kind == 1 and wires or wires .. ","):gmatch(
						c.ints.kind == 1 and ".+" or "%s*([^,]-)%s*,") do
					items[#items + 1] = w ~= "" and {name = w, n = 1} or nil
				end
				out.runs[r.id].items, out.runs[r.id].analog = items, analog
				local ends = r.ints.unchecked ~= 1 and {r.ints.a, r.ints.b} or {}
				n = n + (#ends > 0 and 1 or 0)
				for _, x in ipairs(ends) do
					boxes = boxes + (at[x] and 0 or 1)
					at[x] = (at[x] or 0) + 1
				end
			end
			if #by_circuit[cid] == 0 then
				warn(out, "circuit_runs", cid, "Circuit " .. M.circuit_ref(ents, c) .. ": no runs")
			end
			-- [FP_DATA_THROUGH] A chain the server lets stand while it is
			-- drawn: an end at a junction box (the marker there), or pieces
			-- (no loops: boxes - runs of them)
			local function open(id, text, kind)
				warn(out, kind or "data_open", id, "Circuit " .. M.circuit_ref(ents, c) ..
						": " .. text, cid)
				table.insert(out.circuits[cid].warn, text)
			end
			-- [FP_SENSORS] A sensor line reaches an automation cabinet or its
			-- board (a point-to-point one a thermostat too: a floor sensor's)
			local function home(x)
				local role = ents[x].ints.role
				return role == M.ROLE.cabinet or x == c.ints.board or
						p2p and role == M.ROLE.thermostat
			end
			local reached = false
			for x in pairs(c.ints.kind == 2 and at or {}) do
				reached = reached or home(x)
			end
			if c.ints.kind == 2 and n > 0 and not reached then
				open(cid, "no run reaches an automation cabinet or its board",
						"circuit_board")
			end
			-- A point-to-point sensor's cable its own, from it to its home
			-- (once: the line going on from it, else other sensors on it, else
			-- its far end elsewhere)
			local t = {}
			for k, x in ipairs(p2p and sensors or {}) do
				t[k] = M.box_name(ents, x)
			end
			if p2p and (at[p2p] or 0) > 1 then
				open(p2p, "the line goes on from " .. M.box_name(ents, p2p) ..
						", a point-to-point sensor", "sensor_line")
			elseif #t > 1 then
				open(p2p, "sensors " .. table.concat(t, ", ") ..
						" share the cable of a point-to-point sensor", "sensor_line")
			end
			for x, k in pairs(p2p and #t < 2 and (at[p2p] or 0) < 2 and at or {}) do
				if k == 1 and x ~= p2p and not home(x) then
					open(x, "the line of point-to-point sensor " .. M.box_name(ents, p2p) ..
							" ends at " .. M.box_name(ents, x) .. ", not at a cabinet or its board",
							"sensor_line")
				end
			end
			for x, k in pairs(not p2p and at or {}) do
				if k == 1 and ents[x].ints.role == M.ROLE.junction and
						ents[x].ints.unchecked ~= 1 then
					open(x, "the cable ends at " .. M.box_name(ents, x) ..
							(c.ints.kind == 1 and ", not at an RJ45 outlet" or
							", not at a sensor box"))
				end
			end
			if boxes - n > 1 then
				open(cid, "the cable in " .. boxes - n .. " pieces")
			end
		else
			reach[#reach + 1] = {c = c, depth = power_circuit(ents, c, by_circuit[cid],
					groups, out)}
		end
		for _, r in ipairs(by_circuit[cid]) do
			local o, i = out.runs[r.id], r.ints
			local n, n_pe = 0, 0
			for _, it in ipairs(o.items) do
				n = n + it.n
				n_pe = n_pe + (it.name == "PE" and 1 or 0)
			end
			o.count = n
			o.text = M.items_text(o.items)
			-- (an existing conduit is one)
			o.conduit = i.conduit == 1 or i.conduit == 0 and c.ints.conduit == 1 or
					i.exist_conduit == 1
			o.conduit_d = 0
			-- ([FP_SENSORS] a data or sensor run's cable the circuit's, or its
			-- own signal cable: a 300/500 V one on a stretch beside mains)
			local sec = c.ints.kind ~= 0 and (i.cable >= 4 and i.cable or c.ints.section) or
					i.section > 0 and i.section or c.ints.section
			o.section = M.SECTIONS[sec]
			local max = c.ints.kind == 0 and M.SECTION_FUSE[sec]
			if max and c.ints.fuse > max then
				warn(out, "section", r.id, run_name(ents, r, c) .. ": " .. o.section ..
						" is too small for a " .. c.ints.fuse .. " A fuse (" .. max ..
						" A at most)")
			end
			local kind = c.ints.kind ~= 0 and sec or i.cable > 0 and i.cable or
					o.conduit and 1 or 2
			o.cable, o.ods = cables(kind, n_pe, n, sec)
			o.kind, o.sec = kind, sec
			-- [FP_SENSORS] its cable's conductors enough (once a circuit and
			-- cable)
			local key = cid .. ":" .. kind
			if c.ints.kind == 2 and n > (CORES[kind] or 99) and not short[key] then
				short[key] = true
				local t = n .. " conductors, a " .. o.section .. " has " .. CORES[kind]
				warn(out, "sensor_line", cid, "Circuit " .. M.circuit_ref(ents, c) .. ": " ..
						t, cid)
				table.insert(out.circuits[cid].warn, t)
			end
		end
	end
	-- [FP_CONDUIT_AUTO_SIZE] **A conduit's size**: runs of the same two
	-- boxes, route and points, new or existing, one conduit (twins,
	-- [FP_DATA_THROUGH]: data cables through two junction boxes), the
	-- largest size a run of it sets (used as is, "sized up for the
	-- future"; [FP_CONDUIT_RANGE] warned when too small), else sized by
	-- all their cables and wires together within the plan's smallest and
	-- largest
	local tubes, tids = {}, {}
	for _, id in ipairs(rids) do
		local o, i = out.runs[id], ents[id].ints
		if o.conduit then
			local p = {}
			for k, v in ipairs(o.pts) do
				p[i.a > i.b and #o.pts + 1 - k or k] = string.format("%.0f %.0f",
						v[1], v[2])
			end
			o.tube = math.min(i.a, i.b) .. ":" .. math.max(i.a, i.b) .. ":" .. i.route ..
					":" .. i.exist_conduit .. ":" .. table.concat(p, " ")
			if not tubes[o.tube] then
				tubes[o.tube], tids[#tids + 1] = {}, o.tube
			end
			table.insert(tubes[o.tube], id)
		end
	end
	for _, k in ipairs(tids) do
		local ods, own = {}, 0
		for _, id in ipairs(tubes[k]) do
			own = math.max(own, ents[id].ints.conduit_d)
			for _, d in ipairs(out.runs[id].ods) do
				ods[#ods + 1] = d
			end
		end
		local d, w = M.conduit_size(ods, own, st.el_conduit_d or 16,
				st.el_conduit_max or 50, ents[tubes[k][1]].ints.exist_conduit == 1)
		-- (on a checked run of it: an unchecked one's warnings are dropped)
		local r = ents[tubes[k][1]]
		for _, id in ipairs(tubes[k]) do
			if ents[id].ints.unchecked ~= 1 then
				r = ents[id]
				break
			end
		end
		if w then
			warn(out, "conduit_full", r.id, run_name(ents, r, ents[r.ints.circuit]) ..
					": " .. w)
		end
		for _, id in ipairs(tubes[k]) do
			out.runs[id].conduit_d = d
		end
	end
	-- The groups' letters, A to Z, then A2 on; a group over several
	-- circuits one letter. [FP_EL_SIGNAL_NAMES] A kept name for the letter
	-- (auto false); the automatic ones skip every name kept on any output,
	-- so that a group in flux never takes a kept one, and every one a kept
	-- name is followed by digits (a kept A2 keeps A off: A's parallel
	-- output 2 is S(A2) too); ignoring case. (A kept A does not keep the
	-- automatic A2 off: past Z every letter has a stem, so with A..Z all
	-- kept nothing would be left; a real clash is warned of below.)
	-- ([FP_MULTI_BOARD] each building its own: its boxes' names, its
	-- letters from A, its warnings; a name kept in two buildings is fine)
	local used = {}
	for _, e in pairs(ents) do
		for _, w in ipairs(e.type == "ebox" and M.signals(e) or {}) do
			local u = used[M.group_building(ents, e.id)] or {}
			used[M.group_building(ents, e.id)] = u
			w = w:upper()
			u[w] = true
			while w:find("%d$") do
				w = w:sub(1, -2)
				u[w] = true
			end
		end
	end
	local letters, ns = {}, {}
	for _, g in ipairs(out.groups) do
		local l = letters[g.key] or g.signal
		local b = M.group_building(ents, g.key)
		local u = used[b] or {}
		while not l do
			ns[b] = (ns[b] or 0) + 1
			local n = ns[b]
			l = string.char(65 + (n - 1) % 26) ..
					(n > 26 and tostring(math.floor((n - 1) / 26) + 1) or "")
			l = not u[l] and l or nil
		end
		letters[g.key] = l
		g.letter, g.auto = l, not g.signal
	end
	-- Never renamed silently: a name two groups keep, a group whose
	-- outputs keep different names (or some none: a split, a merge, an
	-- output added; the boxes not keeping the one used named), two
	-- groups' wires with one label (S(M1): M's parallel output 1 and M1's
	-- switched live; X(M11): M's series link 11 and M1's link 1)
	-- simplified: a group's outputs counted over all its circuits; one
	-- split over two may be warned of with no label shared
	local keepers, labels, said = {}, {}, {}
	for _, g in ipairs(groups) do
		local gb, across = M.group_building(ents, g.key)
		local bk = gb .. "\0"
		if across then
			warn(out, "signal_name", g.gangs[1].box, "Group '" .. g.name ..
					"': a switch group across buildings")
		end
		if g.signal then
			local k = bk .. g.signal:upper()
			keepers[k] = keepers[k] or {box = g.gangs[1].box, name = g.signal}
			table.insert(keepers[k], "'" .. g.name .. "'")
		end
		if #g.names > 1 then
			local t, lack, said = {}, {}, {}
			for k, w in ipairs(g.names) do
				t[k] = w ~= "" and w or "none"
			end
			for _, s in ipairs(g.gangs) do
				if s.signal ~= g.signal and not said[s.box] then
					said[s.box] = true
					lack[#lack + 1] = M.box_name(ents, s.box)
				end
			end
			warn(out, "signal_name", g.gangs[1].box, "Group '" .. g.name ..
					"': its outputs keep different signal names (" .. table.concat(t, ", ") ..
					"), " .. g.signal .. " used, missing on " .. table.concat(lack, ", "))
		end
		local l, n = letters[g.key] or "", #g.gangs
		local t = {"S(" .. l .. ")"}
		for k = 1, g.mode == 2 and n > 1 and n or g.mode == 3 and n - 1 or 0 do
			t[k + 1] = (g.mode == 2 and "S(" or "X(") .. l .. k .. ")"
		end
		for _, s in ipairs(l ~= "" and t or {}) do
			local o = labels[bk .. s:upper()]
			if o and o:upper() ~= l:upper() and not said[o .. " " .. l] then
				said[o .. " " .. l] = true
				warn(out, "signal_name", g.gangs[1].box, "Names " .. o .. " and " .. l ..
						": " .. s .. " may mean either")
			end
			labels[bk .. s:upper()] = o or l
		end
	end
	for _, l in pairs(keepers) do
		if #l > 1 then
			warn(out, "signal_name", l.box, "Signal name " .. l.name .. " kept by groups " ..
					table.concat(l, ", "))
		end
	end
	-- **What of a run is there already** (a renovation's): its conductors
	-- marked by their names (`exist`; an item's key and exist), its conduit
	-- (conduit_exist). exist: all of it, grey in the plan. What is bought
	-- (buy, buy_cable): ML only the new wires; a cable lacking one a new
	-- cable whole, as one cannot be extended (a warning). A name marked
	-- that the run no longer has (controls changed) warns, to be marked
	-- again; the run's panel drops it when it next saves.
	-- simplified: names between commas, so a comma in one (a data
	-- circuit's cable label) is a ";" there
	local letter = group_letters(out)
	for _, id in ipairs(rids) do
		local o, r = out.runs[id], ents[id]
		local have, new, n, stale = {}, {}, 0, {}
		for w in (r.strs.exist or ""):gmatch("[^,]+") do
			have[w] = true
		end
		for _, it in ipairs(o.items) do
			it.key = (token(it, letter):gsub(",", ";"))
			it.exist = have[it.key]
			have[it.key] = nil
			if not it.exist then
				new[#new + 1], n = it, n + it.n
			end
		end
		for w in (r.strs.exist or ""):gmatch("[^,]+") do
			stale[#stale + 1] = have[w] and w or nil
		end
		o.conduit_exist = o.conduit and r.ints.exist_conduit == 1
		o.exist = #new == 0 and (o.conduit_exist or not o.conduit and #o.items > 0)
		o.partial = #new > 0 and #new < #o.items
		out.any_exist = out.any_exist or o.exist
		out.any_partial = out.any_partial or o.partial
		local c = ents[r.ints.circuit]
		if o.kind == 1 then
			o.buy, o.buy_cable = new, cables(1, 0, n, o.sec)
		elseif #new == 0 then
			o.buy, o.buy_cable = {}, "none"
		else
			o.buy, o.buy_cable = o.items, o.cable
			if o.partial then
				local t = {}
				for k, it in ipairs(new) do
					t[k] = it.key
				end
				warn(out, "exist_cable", id, run_name(ents, r, c) .. ": existing cable lacks " ..
						table.concat(t, ", ") .. ": replaced")
			end
		end
		if #stale > 0 then
			warn(out, "exist_stale", id, run_name(ents, r, c) .. ": marked existing " ..
					table.concat(stale, ", ") .. " no longer derived")
		end
	end
	for _, e in pairs(ents) do
		out.any_exist = out.any_exist or e.type == "ebox" and e.ints.exist == 1
	end
	out.control = groups
	-- **A single pole over circuits**: a switch's gang or a thermostat
	-- switches one live, so loads on two circuits (two neutrals, maybe
	-- behind two RCDs) cannot both be on it; a contactor switches a pole a
	-- circuit
	for _, g in ipairs(groups) do
		local on, ns = {}, {}
		for _, rc in ipairs(reach) do
			for _, l in ipairs(g.loads) do
				local n = M.circuit_ref(ents, rc.c)
				if rc.depth[l] and is_load(ents[l]) and not on[n] then
					on[n] = true
					ns[#ns + 1] = n
				end
			end
		end
		table.sort(ns, by_label)
		for _, s in ipairs(#ns > 1 and g.gangs or {}) do
			if not s.kind.poles then
				warn(out, "pole", s.box, M.box_name(ents, s.box) ..
						(M.outputs(ents[s.box]) > 1 and " " .. s.kind.output .. " " .. s.gang or
						"") .. ": one pole switches circuits " ..
						table.concat(ns, ", ", 1, #ns - 1) .. " and " .. ns[#ns])
			end
		end
	end
	-- Each controller box's inserts, for the listing: a switch's per gang
	-- its kind, from the chains above, a gang that controls nothing on a
	-- circuit unlinked; a thermostat's, a cabinet's contactors
	for id, e in pairs(ents) do
		local k = e.type == "ebox" and e.ints.role ~= M.ROLE.switch and
				M.CONTROLLERS[e.ints.role]
		if k then
			local n = M.outputs(e)
			out.boxes[id] = {inserts = (n > 1 and n .. " " .. k.insert .. "s" or
					k.insert) .. (e.ints.mains == 1 and ", mains powered" or ""),
					supply = out.supply[id] and out.supply[id].c}
		end
		if e.type == "ebox" and e.ints.role == M.ROLE.switch then
			local kinds = {}
			for g = 1, e.ints.gangs do
				kinds[g] = out.gangs[id .. ":" .. g] or
						(#(e.lists["controls" .. g] or {}) > 0 and
						"1-way (not on its circuit)" or "1-way (controls nothing)")
			end
			out.boxes[id] = {inserts = (e.ints.gangs == 2 and "two-gang: " or
					"single: ") .. table.concat(kinds, " + ")}
		end
	end
	-- The boxes and switches the warnings are about: a box with no run, a
	-- gang with no load, a switch off its loads' circuit (on another one's
	-- or on none), a junction box of power and data or sensor lines both
	-- (kept apart)
	-- [FP_BOX_LABEL_UNIQUE] and a label two checked boxes have, anywhere
	-- in the plan (labels compared as typed)
	local ran, labelled = {}, {}
	for id in pairs(out.runs) do
		local r = ents[id].ints
		-- (an unchecked run's kind not, for data_mixed)
		local k = ents[r.circuit].ints.kind
		for _, x in ipairs({r.a, r.b}) do
			ran[x] = ran[x] or {}
			ran[x][k] = ran[x][k] or r.unchecked ~= 1
		end
	end
	for id, e in pairs(ents) do
		local l = e.type == "ebox" and e.ints.unchecked ~= 1 and e.strs.label or ""
		if l ~= "" then
			labelled[l] = labelled[l] or {}
			table.insert(labelled[l], id)
		end
	end
	for l, ids in pairs(labelled) do
		if #ids > 1 then
			table.sort(ids)
			local names = {}
			for j, x in ipairs(ids) do
				names[j] = M.box_name(ents, x)
			end
			-- (at the first box; hidden until the boxes clashing change too)
			warn(out, "box_label", ids[1], "Label " .. l .. " on " .. #ids ..
					" boxes: " .. table.concat(names, ", "), table.concat(ids, ","))
		end
	end
	-- [FP_SENSORS] **A signal cable beside mains** (SFS 6000-5-52 528.1,
	-- SELV/PELV 414.4): in a conduit with a checked power run, a 300/500 V
	-- cable or a KNX one (its 4 kV sheath); at a junction box one reaches,
	-- a 300/500 V one, on terminals of its own (spliced there a sheath or
	-- a foil separates nothing); else warned, a conduit at a run of it, a
	-- box once. Allowed, said on the run (mains, its notes between "; ");
	-- and at a sensor box fed by mains (its supply; a board's, a cabinet's
	-- and a thermostat's terminals apart) its terminals noted. An analog
	-- sensor's line without an EMC screen there noted (emc), no warning.
	local NOTE_TUBE = "beside mains in a conduit: "
	local LAW, APART = " (SFS 6000-5-52 528.1)", "separate terminals / partition from the mains ones"
	local mains, unsafe, said = {}, {}, {}
	for id, o in pairs(out.runs) do
		local r = ents[id].ints
		if o.conduit then
			mains[o.tube] = mains[o.tube] or r.unchecked ~= 1 and ents[r.circuit].ints.kind == 0
		end
	end
	for _, id in ipairs(rids) do
		local o, r = out.runs[id], ents[id].ints
		local kind, box, fed = ents[r.circuit].ints.kind, false, false
		for _, x in ipairs({r.a, r.b}) do
			local role = ents[x].ints.role
			if ran[x][0] and role == M.ROLE.junction then
				box = true
				unsafe[x] = kind ~= 0 and r.unchecked ~= 1 and not RATED[o.kind] and
						(unsafe[x] == 1 and 1 or kind) or unsafe[x]
			end
			fed = fed or ran[x][0] and role == M.ROLE.sensor
		end
		local tube = o.conduit and mains[o.tube]
		if kind ~= 0 and r.unchecked ~= 1 and (tube or box or fed) then
			local notes = {}
			if tube and (RATED[o.kind] or o.kind == 13) then
				notes[1] = NOTE_TUBE .. (RATED[o.kind] and "300/500 V insulation" .. LAW or
						"KNX 4 kV sheath (EN 50090)")
			elseif tube and not said[o.tube] then
				said[o.tube] = true
				warn(out, "data_mixed", id, run_name(ents, ents[id], ents[r.circuit]) ..
						": power and " .. (kind == 1 and "data" or "sensor lines") ..
						" in one conduit")
			end
			if box and RATED[o.kind] then
				notes[#notes + 1] = "beside mains in a junction box: 300/500 V insulation, " ..
						APART .. LAW
			end
			if fed then
				notes[#notes + 1] = "at a sensor box fed by mains: " .. APART
			end
			o.mains = #notes > 0 and table.concat(notes, "; ") or nil
			o.emc = o.analog and not SCREENED[o.kind] and "EMC: an analog signal beside " ..
					"mains, unscreened: keep it apart or screen it" or nil
		end
	end
	for id, e in pairs(ents) do
		if e.type == "ebox" and e.ints.role ~= M.ROLE.board and not ran[id] then
			warn(out, "box_circuit", id, M.box_name(ents, id) .. ": on no circuit")
		elseif e.type == "ebox" and e.ints.mains == 1 and not out.supply[id] then
			-- [FP_CABINET_MAINS] (its sensor lines only)
			warn(out, "box_circuit", id, M.box_name(ents, id) ..
					": mains powered, on no power circuit")
		elseif e.type == "ebox" and e.ints.mains == 1 and out.supply[id].lost then
			local s = out.supply[id]
			warn(out, "box_circuit", id, M.box_name(ents, id) .. ": its supply circuit " ..
					M.circuit_ref(ents, ents[s.lost]) .. (ents[s.lost].ints.kind ~= 0 and
					" is not a power circuit" or " does not reach it") .. ", fed by " ..
					M.circuit_ref(ents, ents[s.c]))
		end
		if unsafe[id] then
			warn(out, "data_mixed", id, M.box_name(ents, id) .. ": power and " ..
					(unsafe[id] == 1 and "data" or "sensor lines") .. " in one box")
		end
		local k = e.type == "ebox" and M.CONTROLLERS[e.ints.role]
		for g = 1, k and not k.spares and M.outputs(e) or 0 do
			local n = 0
			for _, l in ipairs(e.lists["controls" .. g] or {}) do
				n = n + (ents[l] and is_load(ents[l]) and 1 or 0)
				-- [FP_SYMBOLS_LAMPS_3PH] simplified: a switched 3-phase outlet
				-- derives one switched live, as a 1-phase load's; a contactor's
				-- three when asked for
				local x = ents[l] and ents[l].ints
				if x and x.role == M.ROLE.outlet and x.outlet == 2 then
					warn(out, "phase3", id, M.box_name(ents, id) .. ": switches 3-phase outlet " ..
							M.box_name(ents, l) .. ", one switched live only")
				end
			end
			if n == 0 then
				warn(out, "gang_nothing", id, M.box_name(ents, id) .. ": " ..
						(M.outputs(e) > 1 and k.output .. " " .. g .. " " or "") ..
						"controls nothing")
			end
		end
	end
	for _, o in ipairs(out.off) do
		local on
		for _, rc in ipairs(reach) do
			on = on or rc.depth[o.box] and rc.c
		end
		local n = "circuit " .. M.circuit_ref(ents, o.c)
		warn(out, on and "switch_other" or "switch_circuit", o.box,
				M.box_name(ents, o.box) .. (on and ": on circuit " .. M.circuit_ref(ents, on) ..
				", its loads (" .. o.name .. ") on " .. n or ": not on " .. n ..
				", which its loads (" .. o.name .. ") are on"))
	end
	out.off = nil
	-- [FP_EL_UNCHECKED] Nothing of an unchecked run's or box's
	for k = #out.warnings, 1, -1 do
		local e = ents[out.warnings[k].id]
		if e and (e.type == "erun" or e.type == "ebox") and e.ints.unchecked == 1 then
			table.remove(out.warnings, k)
		end
	end
	local rank = {}
	for k, v in ipairs(M.WARN_KINDS) do
		rank[v] = k
	end
	table.sort(out.warnings, function(a, b)
		if a.kind ~= b.kind then
			return rank[a.kind] < rank[b.kind]
		end
		return a.text < b.text
	end)
	return out
end

-- **The listing**: what to buy, as rows {kind, item, qty, unit, notes},
-- notes the circuits a line is for. The board; the boxes by role and
-- mounting; the inserts (outlets by kind and count a box, switches by
-- their gangs' kinds, equipment connections by label, sensors by kind);
-- each cable; ML wire by section and colour; conduit by diameter. A
-- run's cable is its length, the slack at both ends and the waste on
-- top, a conduit's its length and the waste; each line's metres rounded
-- up.
-- simplified: ML colours by IEC 60445 for PE, N and the phases (L1 brown,
-- L2 black, L3 grey); travellers black and a switched live or a series
-- link grey are picks, as is a circuit's own wire listed by its name
-- simplified: the slack and the waste, 300 mm a box end and 10 %, are
-- picks in the Sizes tab
local COLOURS = {PE = "yellow-green", N = "blue", L1 = "brown", L2 = "black",
	L3 = "grey"}
local KINDS = {"Board", "Box", "Outlet", "Switch", "Control", "Equipment",
	"Sensor", "Cable", "ML wire", "Conduit"}

-- An outlet box's insert, its kind and count: "Schuko x2" (and the PDF's
-- box table's)
function M.outlet_text(i)
	return M.OUTLETS[i.outlet] .. " x" .. i.count
end

function M.listing(ents, geom, der)
	der = der or M.derive(ents, geom)
	local st = settings(ents)
	local slack, waste = st.el_slack or 300, (st.el_waste or 10) / 100
	local lines = {}
	-- ([FP_SENSORS] note: a run's beside mains, its notes after the circuits)
	local function add(kind, item, qty, unit, cs, note)
		local key = kind .. "\0" .. item
		local l = lines[key]
		if not l then
			l = {kind = kind, item = item, qty = 0, unit = unit, cs = {}, notes = {}}
			lines[key] = l
		end
		l.qty = l.qty + qty
		for c in pairs(cs) do
			l.cs[c] = true
		end
		l.notes[note or ""] = note
	end
	-- Each box's circuits, by its runs
	local box_cs = {}
	for id in pairs(der.runs) do
		local r = ents[id].ints
		for _, b in ipairs({r.a, r.b}) do
			box_cs[b] = box_cs[b] or {}
			box_cs[b][M.circuit_ref(ents, ents[r.circuit])] = true
		end
	end
	-- (an existing box, its inserts and all, none)
	for id, b in pairs(ents) do
		local i = b.type == "ebox" and b.ints.exist ~= 1 and b.ints
		local cs = box_cs[id] or {}
		if i and i.role == M.ROLE.board then
			add("Board", (b.strs.name ~= "" and b.strs.name or "Board") ..
					", main fuse " .. i.fuse .. " A", 1, "pcs", cs)
		elseif i and i.role == M.ROLE.cabinet then
			-- (its own enclosure, as the board is)
			add("Control", "Automation cabinet, " .. i.gangs ..
					(i.gangs == 1 and " contactor" or " contactors") ..
					(i.mains == 1 and ", mains powered" or ""), 1, "pcs", cs)
		elseif i then
			if i.role == M.ROLE.thermostat then
				add("Control", "Thermostat", 1, "pcs", cs)
			end
			add("Box", M.ROLE_NAMES[i.role] .. (i.surface == 1 and ", surface" or
					", flush"), 1, "pcs", cs)
			if i.role == M.ROLE.outlet then
				add("Outlet", M.outlet_text(i), 1, "pcs", cs)
			elseif i.role == M.ROLE.switch then
				local k = {}
				for g = 1, i.gangs do
					k[g] = der.gangs[id .. ":" .. g] or "1-way"
				end
				add("Switch", (i.gangs == 2 and "two-gang " or "single ") ..
						table.concat(k, " + "), 1, "pcs", cs)
			elseif i.role == M.ROLE.equipment then
				add("Equipment", "connection " .. (b.strs.name ~= "" and "'" ..
						b.strs.name .. "'" or "(no label)"), 1, "pcs", cs)
			elseif i.role == M.ROLE.sensor then
				add("Sensor", M.sensor_text(i), 1, "pcs", cs)
			end
		end
	end
	local tubes = {}
	for id, r in pairs(der.runs) do
		local c = ents[ents[id].ints.circuit]
		local cs = {[M.circuit_ref(ents, c)] = true}
		local mm = (r.len + 2 * slack) * (1 + waste)
		-- (what is bought of it: derive's buy)
		for part in (r.buy_cable .. " + "):gmatch("(.-) %+ ") do
			if part:sub(1, 3) == "ML " then
				for _, it in ipairs(r.buy) do
					local col = COLOURS[it.name] or
							it.name:find(" travellers$") and "black" or
							(it.name:find(" switched") or it.name:find(" link %d+$")) and
						"grey" or "'" .. it.name .. "'"
					add("ML wire", "ML " .. r.section .. " " .. col, mm * it.n, "m", cs)
				end
			elseif part ~= "none" then
				add("Cable", part, mm, "m", cs, r.mains)
			end
		end
		-- Each conduit (derive's tube) once; one there already is not bought
		if r.conduit and not r.conduit_exist then
			local t = tubes[r.tube] or {d = r.conduit_d, len = r.len, cs = {}}
			tubes[r.tube], t.cs[M.circuit_ref(ents, c)] = t, true
		end
	end
	for _, t in pairs(tubes) do
		add("Conduit", t.d .. " mm", t.len * (1 + waste), "m", t.cs)
	end
	local rank = {}
	for k, v in ipairs(KINDS) do
		rank[v] = k
	end
	local rows = {}
	for key, l in pairs(lines) do
		local cs = {}
		for c in pairs(l.cs) do
			cs[#cs + 1] = c
		end
		table.sort(cs, by_label)
		local ns = {}
		for n in pairs(l.notes) do
			ns[#ns + 1] = n
		end
		table.sort(ns)
		rows[#rows + 1] = {kind = l.kind, item = l.item, key = key, unit = l.unit,
				qty = l.unit == "m" and math.ceil(l.qty / 1000 - 1e-6) or l.qty,
				notes = (#cs > 0 and (#cs > 1 and "circuits " or "circuit ") ..
				table.concat(cs, ", ") or "") .. (#ns > 0 and "; " .. table.concat(ns, "; ") or "")}
	end
	table.sort(rows, function(x, y)
		if x.kind ~= y.kind then
			return rank[x.kind] < rank[y.kind]
		end
		return x.key < y.key
	end)
	return rows
end

-- The listing as CSV: kind, item, quantity, unit, notes
function M.listing_csv(rows)
	local function q(v)
		v = tostring(v)
		return v:find('[,"\n]') and '"' .. v:gsub('"', '""') .. '"' or v
	end
	local out = {"kind,item,quantity,unit,notes"}
	for _, r in ipairs(rows) do
		out[#out + 1] = table.concat({q(r.kind), q(r.item), q(r.qty), q(r.unit),
				q(r.notes)}, ",")
	end
	return table.concat(out, "\n") .. "\n"
end

return M
-- vim: set noet ts=4 sw=4:
