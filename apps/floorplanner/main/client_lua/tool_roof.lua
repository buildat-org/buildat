-- Buildat: apps/floorplanner/main/client_lua/tool_roof.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_ROOF_PARTS] Roof parts**: main.cpp's "roof" entity, a rectangle
-- over a building's top floor with a shape (gable or shed). Here: its
-- faces for rebuild.lua (E.roof_faces), its dashed outline and ridge in
-- the plan view in the Exterior mode (E.roof_overlay), its properties
-- (E.roof_props), and Exterior's Roof tool: a drag off a part draws a new
-- one (its corners snapped as a room's), a click on one selects it, a drag
-- of the selected one moves it; Del deletes it (editor.lua's
-- delete_selected).
-- simplified: no hip roofs, dormers or gable openings; the Select tool
-- does not pick parts (the Roof tool does, as Electrical's tools pick
-- their boxes)
return function(E)
local S, M, geom, magic, panel = E.S, E.M, E.geom, E.magic, E.panel
local send, refresh_panels, cursor_floor = E.send, E.refresh_panels, E.cursor_floor
local snapped_point, grid_step, settings, log = E.snapped_point, E.grid_step, E.settings, E.log

local ROOF_COL = magic.Color(0.75, 0.3, 0.1)
local SEL_COL = magic.Color(0.2, 0.6, 1.0)

local function rect(i)
	return math.min(i.x0, i.x1), math.min(i.z0, i.z1), math.max(i.x0, i.x1),
			math.max(i.z0, i.z1)
end

-- The eaves' height: its own, or the plan's ceiling
function E.roof_eave(i)
	return i.eave > 0 and i.eave or settings().ceiling
end

-- A part's faces in its layout's frame, mm: {pts = {{x, y, z}, ...} (3 or
-- 4), n = {x, y, z}, part = "top"|"under"|"edge"|"gable"}. Each slope a
-- slab: its top, underside and four edges (the fascia at the eave, the
-- verges at the gables); a gable's two end triangles from the eaves up to
-- the ridge, in both directions.
function E.roof_faces(i)
	local x0, z0, x1, z1 = rect(i)
	-- u along the ridge, v across it
	local u0, u1, v0, v1 = x0, x1, z0, z1
	if i.axis == 1 then
		u0, u1, v0, v1 = z0, z1, x0, x1
	end
	local function P(u, y, v)
		if i.axis == 1 then
			return {v, y, u}
		end
		return {u, y, v}
	end
	local o, k, e = i.overhang, math.tan(math.rad(i.pitch)), E.roof_eave(i)
	local dy = i.thickness / math.cos(math.rad(i.pitch))
	local faces = {}
	local function face(part, n, ...)
		faces[#faces + 1] = {part = part, n = P(n[1], n[2], n[3]), pts = {...}}
	end
	-- A slab from its low edge vl to its high edge vh, the underside at
	-- height yl at vl, rising k per mm
	local function slab(vl, vh, yl)
		local d = vh > vl and 1 or -1
		local yh = yl + k * math.abs(vh - vl)
		local ua, ub = u0 - o, u1 + o
		local l = math.sqrt(1 + k * k)
		local up = {0, 1 / l, -k * d / l}
		face("top", up, P(ua, yl + dy, vl), P(ub, yl + dy, vl), P(ub, yh + dy, vh),
				P(ua, yh + dy, vh))
		face("under", {0, -up[2], -up[3]}, P(ua, yl, vl), P(ub, yl, vl),
				P(ub, yh, vh), P(ua, yh, vh))
		face("edge", {0, 0, -d}, P(ua, yl, vl), P(ub, yl, vl), P(ub, yl + dy, vl),
				P(ua, yl + dy, vl))
		face("edge", {0, 0, d}, P(ua, yh, vh), P(ub, yh, vh), P(ub, yh + dy, vh),
				P(ua, yh + dy, vh))
		for _, u in ipairs({{ua, -1}, {ub, 1}}) do
			face("edge", {u[2], 0, 0}, P(u[1], yl, vl), P(u[1], yh, vh),
					P(u[1], yh + dy, vh), P(u[1], yl + dy, vl))
		end
	end
	if i.shape == 1 then
		local lo, hi = v1 + o, v0 - o
		if i.high == 1 then
			lo, hi = hi, lo
		end
		slab(lo, hi, e - o * k)
		-- The walls' infill up to the underside, in the facade: the ends'
		-- triangles and the high side's strip
		local wl, wh = i.high == 1 and v0 or v1, i.high == 1 and v1 or v0
		local top = e + (v1 - v0) * k
		if k > 0 then
			for _, s in ipairs({-1, 1}) do
				for _, u in ipairs({u0, u1}) do
					face("gable", {s, 0, 0}, P(u, e, wl), P(u, e, wh), P(u, top, wh))
				end
				face("gable", {0, 0, s}, P(u0, e, wh), P(u1, e, wh), P(u1, top, wh),
						P(u0, top, wh))
			end
		end
	else
		local c = (v0 + v1) / 2
		slab(v0 - o, c, e - o * k)
		slab(v1 + o, c, e - o * k)
		if k > 0 then
			local top = e + (c - v0) * k
			for _, u in ipairs({u0, u1}) do
				for _, s in ipairs({-1, 1}) do
					face("gable", {s, 0, 0}, P(u, e, v0), P(u, e, v1), P(u, top, c))
				end
			end
		end
	end
	return faces
end

-- The part under x, z in the current layout, the selected one first
local function part_at(x, z)
	if not x then
		return nil
	end
	local found
	for _, r in ipairs(E.of_type("roof")) do
		local a, b, c, d = rect(r.ints)
		if x >= a and x <= c and z >= b and z <= d then
			if S.sel[r.id] then
				return r
			end
			found = found or r
		end
	end
	return found
end

local function select(id)
	S.sel, S.sel_face, S.primary = {}, {}, id
	if id then
		S.sel[id] = "roof"
	end
	S.dirty = true
	refresh_panels()
end

-- The start of a drag: where it was pressed, snapped as a room's corner
local function press_point()
	local mx, my = S.mx, S.my
	S.mx, S.my = S.press.mx, S.press.my
	local x, z = snapped_point(nil)
	S.mx, S.my = mx, my
	return x, z
end

E.tools.roof = {
	label = "Roof",
	press = function()
		local r = part_at(cursor_floor())
		select(r and r.id)
		log:info("fp roof: " .. (r and "selected " .. r.id or "none selected"))
	end,
	drag = function()
		if not E.doc.can("edit") then
			return nil
		end
		local r = part_at(S.press.x, S.press.z)
		if r then
			select(r.id)
			return {kind = "roof_move", id = r.id, dx = 0, dz = 0, update = function(d)
				local x, z = cursor_floor()
				if x then
					d.dx = geom.snap(x - S.press.x, grid_step())
					d.dz = geom.snap(z - S.press.z, grid_step())
				end
			end, finish = function(d)
				local e = E.doc.ents[d.id]
				if e and (d.dx ~= 0 or d.dz ~= 0) then
					local i = e.ints
					send({{op = "set", ent = {id = d.id, ints = {x0 = i.x0 + d.dx,
							x1 = i.x1 + d.dx, z0 = i.z0 + d.dz, z1 = i.z1 + d.dz}}}})
				end
			end}
		end
		local x, z = press_point()
		if not x then
			return nil
		end
		return {kind = "roof_new", x0 = x, z0 = z, x1 = x, z1 = z, update = function(d)
			local px, pz = snapped_point(nil)
			if px then
				d.x1, d.z1 = px, pz
			end
		end, finish = function(d)
			if d.x0 == d.x1 or d.z0 == d.z1 or not S.layout then
				return
			end
			local ph = E.doc.placeholder()
			local x0, z0, x1, z1 = rect(d)
			send({{op = "create", ent = {id = ph, type = "roof", ints = {
					layout = S.layout, x0 = math.floor(x0 + 0.5),
					z0 = math.floor(z0 + 0.5), x1 = math.floor(x1 + 0.5),
					z1 = math.floor(z1 + 0.5)}}}}, function(err)
				if err == "" and S.real[ph] then
					select(S.real[ph])
					log:info("fp roof: made " .. S.real[ph])
				end
			end)
		end}
	end,
	escape = function()
		if S.primary and S.sel[S.primary] == "roof" then
			select(nil)
			return true
		end
	end,
	guide = function(g, hl)
		local x, z = cursor_floor()
		local r = part_at(x, z)
		g.left = r and "select the roof part; drag: move it" or
				"drag: a roof part's rectangle"
		if x and not r then
			local sx, sz = snapped_point(nil)
			if sx then
				hl({kind = "point", x = sx, z = sz, col = E.PLACE})
			end
		end
	end,
}

-- The plan view's, in the Exterior mode: each part's outline with its
-- overhang and a gable's ridge, dashed; the selected one's solid; the drag
function E.roof_overlay(line, dashed)
	if S.view ~= "2d" or S.mode ~= "exterior" then
		return
	end
	local d = S.drag
	for _, r in ipairs(E.of_type("roof")) do
		local i = r.ints
		local x0, z0, x1, z1 = rect(i)
		if d and d.kind == "roof_move" and d.id == r.id then
			x0, z0, x1, z1 = x0 + d.dx, z0 + d.dz, x1 + d.dx, z1 + d.dz
		end
		local o = i.overhang
		local pts = {{x0 - o, z0 - o}, {x1 + o, z0 - o}, {x1 + o, z1 + o}, {x0 - o, z1 + o}}
		if S.sel[r.id] then
			for k = 1, 4 do
				local p, q = pts[k], pts[k % 4 + 1]
				line(p[1], p[2], q[1], q[2], SEL_COL)
			end
		else
			dashed(pts, ROOF_COL)
		end
		dashed({{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}}, ROOF_COL)
		if i.shape == 0 then
			if i.axis == 0 then
				dashed({{x0 - o, (z0 + z1) / 2}, {x1 + o, (z0 + z1) / 2}}, ROOF_COL)
			else
				dashed({{(x0 + x1) / 2, z0 - o}, {(x0 + x1) / 2, z1 + o}}, ROOF_COL)
			end
		end
	end
	if d and d.kind == "roof_new" then
		for _, p in ipairs({{d.x0, d.z0, d.x1, d.z0}, {d.x1, d.z0, d.x1, d.z1},
				{d.x1, d.z1, d.x0, d.z1}, {d.x0, d.z1, d.x0, d.z0}}) do
			line(p[1], p[2], p[3], p[4], E.PLACE)
		end
	end
end

-- The properties of the selected part, or the tool's line with none: true
-- when it is the panel's
function E.roof_props(props, sel, heading, set, int_field, delete_selected)
	if not (sel and sel.type == "roof") then
		if S.tool ~= "roof" then
			return false
		end
		panel.label(props, "Roof: drag a rectangle over the top floor,")
		panel.label(props, "click a part to select it, drag it to move")
		return true
	end
	local i, id = sel.ints, sel.id
	heading("Roof part")
	local function pick(label, name, choices)
		panel.dropdown(props, label, choices, i[name], function(v)
			set(id, {ints = {[name] = v}})
		end)
	end
	pick("Shape", "shape", {{"gable", 0}, {"shed", 1}})
	pick(i.shape == 1 and "Slope along" or "Ridge along", "axis", {{"X", 0}, {"Z", 1}})
	if i.shape == 1 then
		pick("High side", "high", i.axis == 0 and {{"-Z", 0}, {"+Z", 1}} or
				{{"-X", 0}, {"+X", 1}})
	end
	int_field(id, "Pitch deg", "pitch", i.pitch)
	int_field(id, "Overhang mm", "overhang", i.overhang)
	int_field(id, "Eaves mm", "eave", i.eave)
	panel.label(props, "(pitch 0-60, flat at 0; eaves 0: the ceiling's)")
	int_field(id, "Thickness mm", "thickness", i.thickness)
	for _, k in ipairs({"x0", "z0", "x1", "z1"}) do
		int_field(id, k:upper() .. " mm", k, i[k])
	end
	local m = E.doc.ents[i.mat]
	panel.label(props, "Material: " .. (m and m.strs.name or "plain"))
	panel.button(props, "Material: the palette entry", function()
		set(id, {ints = {mat = E.default_material()}})
	end)
	panel.button(props, "Delete (" .. E.keys.name("delete") .. ")", delete_selected)
	return true
end

-- For a check (roof_check.sh): "event fp_roof make", entries Paint, Brick
-- (the current layout's building's facade) and Tile, and on the current
-- layout a T-shaped house (its walls Paint inside, 0 outside: the facade;
-- 0,0 to 10000,6000 and 3500,6000 to 6500,12000) under two gable parts of
-- 30 deg in Tile (A along X over 0,0 to 10000,6000; B along Z over 3500,
-- 3000 to 6500,12000), a 4 x 4 m box (20000,0) under a shed of 15 deg along
-- X, high to +z, and a flat (0 deg) gable at 30000,0 to 34000,4000.
-- "event fp_roof", each part as the last rebuild built it, by x0: "roof
-- <field>=<value> ... faces top <n> under <n> edge <n> gable <n> gable_mat
-- <name> top <x> <y> <z> rise <mm>" (the top's highest vertex, rounded
-- to mm; how far its edge strips rise above its top surface, at most).
-- "event fp_roof view <x> <z> <span>": the plan view there.
magic.SubscribeToEvent("command_seq:fp_roof", function(_, d)
	local doc = E.doc
	local function name(m)
		local p = doc.ents[m]
		return p and p.strs.name or "-"
	end
	local p = d:GetString("Param")
	if p:sub(1, 5) == "view " then
		local v = {}
		for w in p:sub(6):gmatch("%S+") do
			v[#v + 1] = tonumber(w)
		end
		M.pick_view("2d")
		S.cx, S.cz, S.span, S.dirty = v[1], v[2], v[3], true
		log:info("fp_roof: view")
		return
	end
	if p == "make" then
		local cur = doc.ents[S.layout]
		local ent, ops = {}, {}
		for k, c in ipairs({{"Paint", 0xe8e8e8}, {"Brick", 0xb04030},
				{"Tile", 0x303844}}) do
			ent[k] = doc.placeholder()
			ops[k] = {op = "create", ent = {id = ent[k], type = "palette",
					ints = {kind = 0, base = c[2]}, strs = {name = c[1]}}}
		end
		ops[#ops + 1] = {op = "set", ent = {id = cur.id, ints = {mat_facade = ent[2]}}}
		local function loop(pts)
			local n = {}
			for k, p in ipairs(pts) do
				n[k] = doc.placeholder()
				ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
						ints = {layout = cur.id, x = p[1], z = p[2]}}}
			end
			for k = 1, #n do
				ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(),
						type = "wall", ints = {a = n[k], b = n[k % #n + 1], thickness = 200,
						mat_left = ent[1], mat_right = 0}}}
			end
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "room",
					ints = {mat_floor = ent[1], mat_ceiling = ent[1]},
					strs = {name = "Room"}, lists = {nodes = n}}}
		end
		loop({{0, 0}, {10000, 0}, {10000, 6000}, {6500, 6000}, {6500, 12000},
				{3500, 12000}, {3500, 6000}, {0, 6000}})
		loop({{20000, 0}, {24000, 0}, {24000, 4000}, {20000, 4000}})
		for _, r in ipairs({{0, 0, 10000, 6000, 0, 30, 0, 0},
				{3500, 3000, 6500, 12000, 0, 30, 1, 0},
				{20000, 0, 24000, 4000, 1, 15, 0, 1},
				{30000, 0, 34000, 4000, 0, 0, 0, 0}}) do
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "roof",
					ints = {layout = cur.id, x0 = r[1], z0 = r[2], x1 = r[3], z1 = r[4],
					shape = r[5], pitch = r[6], axis = r[7], high = r[8], mat = ent[3]}}}
		end
		send(ops, function(err)
			log:info("fp_roof: made " .. err)
		end)
		return
	end
	local out = {}
	-- How far an edge strip's vertex rises above its part's top surface
	-- (the top face over it, by its plane), at most
	local function edge_rise(faces)
		local rise = -math.huge
		for _, f in ipairs(faces) do
			for _, q in ipairs(f.part == "edge" and f.pts or {}) do
				for _, t in ipairs(faces) do
					local a = t.pts
					local x0, x1 = math.min(a[1][1], a[3][1]), math.max(a[1][1], a[3][1])
					local z0, z1 = math.min(a[1][3], a[3][3]), math.max(a[1][3], a[3][3])
					if t.part == "top" and q[1] >= x0 - 0.5 and q[1] <= x1 + 0.5 and
							q[3] >= z0 - 0.5 and q[3] <= z1 + 0.5 then
						local n = t.n
						local y = a[1][2] - (n[1] * (q[1] - a[1][1]) + n[3] * (q[3] - a[1][3])) / n[2]
						rise = math.max(rise, q[2] - y)
					end
				end
			end
		end
		return rise
	end
	for _, r in ipairs(doc.of_type("roof")) do
		local b, f = M.roofs[r.id] or {n = {}}, {}
		for _, k in ipairs({"x0", "z0", "x1", "z1", "shape", "pitch", "axis", "high",
				"overhang", "eave", "thickness"}) do
			f[#f + 1] = k .. "=" .. r.ints[k]
		end
		local t = b.top or {0, 0, 0}
		out[#out + 1] = {r.ints.x0, string.format("roof %s mat=%s faces top %d under %d"
				.. " edge %d gable %d gable_mat %s top %d %d %d rise %.1f", table.concat(f, " "),
				name(r.ints.mat), b.n.top or 0, b.n.under or 0, b.n.edge or 0,
				b.n.gable or 0, name(b.gable_mat), math.floor(t[1] + 0.5),
				math.floor(t[2] + 0.5), math.floor(t[3] + 0.5),
				edge_rise(E.roof_faces(r.ints)))}
	end
	table.sort(out, function(a, b) return a[1] < b[1] end)
	for k, o in ipairs(out) do
		out[k] = o[2]
	end
	log:info("fp_roof: " .. table.concat(out, "; ") .. " ceiling " .. settings().ceiling)
end)
end
-- vim: set noet ts=4 sw=4:
