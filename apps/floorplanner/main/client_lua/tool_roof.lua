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
-- of the selected one from near a corner or an edge resizes it there
-- ([FP_ROOF_HANDLES], handles drawn in 2D), from its middle moves it; Del
-- deletes it (editor.lua's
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

-- Whether a part's rectangle holds the point
local function inside(i, x, z)
	local a, b, c, d = rect(i)
	return x >= a and x <= c and z >= b and z <= d
end
-- A point inside an outline (an L's or a U's too): its first
-- triangle's middle
local function middle(pts)
	local t = geom.triangulate(pts)[1]
	if not t then
		return pts[1][1], pts[1][2]
	end
	local a, b, c = pts[t[1]], pts[t[2]], pts[t[3]]
	return (a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3
end
-- Whether a room's outline is under a part of the layout being built (by
-- a point inside it), for rebuild.lua's shadow slab
function M.roof_covers(pts)
	local roofs = E.of_type("roof")
	if #roofs == 0 then
		return false
	end
	local x, z = middle(pts)
	for _, r in ipairs(roofs) do
		if inside(r.ints, x, z) then
			return true
		end
	end
	return false
end

-- What a part stands on in the layout being built (E.wall_data,
-- E.room_data, M.wall_faces): {eave = its own, else the highest ceiling of
-- the rooms under it, else the plan's; ceil = that highest ceiling, 0 with
-- no rooms under it; mat = the infill's where a side has no wall: the
-- facade, else the outside face of the longest wall along an end (a
-- gable's, a shed's), else 0; sides = "x0"|"x1"|"z0"|"z1" -> {walls =
-- {{a, b (its span along the side, in the rectangle), top, mat (its
-- outside face as drawn)}, ...}, mat = the longest's, banded = one of them
-- has [FP_FACADE_BAND]'s band (a floor above over it), face = how far out
-- of the side's line the walls' outer face is (the furthest one's, from
-- justify and shift; 0 or less when the wall is inside)}}
-- simplified: a wall is along a side when both its ends are within 5 mm
-- of the side's line and it overlaps the side; one further off is not
function E.roof_context(i, facade)
	local x0, z0, x1, z1 = rect(i)
	local eave = 0
	for id, r in pairs(E.room_data) do
		if #r.pts >= 3 and inside(i, middle(r.pts)) then
			eave = math.max(eave, E.room_ceiling(E.doc.ents[id]))
		end
	end
	local ctx = {eave = i.eave > 0 and i.eave or eave > 0 and eave or
			settings().ceiling, ceil = eave, mat = facade, sides = {}}
	local best = 0
	for id, w in pairs(E.wall_data) do
		local function on(a, b, c)
			return math.abs(a - c) < 5 and math.abs(b - c) < 5
		end
		local f = M.wall_faces[id]
		-- (none: deleted since the last rebuild, the overlay's call)
		local ent = E.doc.ents[id]
		-- the faces' offsets left and right of a->b ([FP_ROOF_WALL_FACE]);
		-- left is (-uz, ux)
		local lo, ro = geom.offsets(w.thickness, w.justify, w.shift)
		local l = geom.len(w.bx - w.ax, w.bz - w.az)
		for _, sd in ipairs({{"z0", w.az, w.bz, z0, w.ax, w.bx, x0, x1, w.ax - w.bx},
				{"z1", w.az, w.bz, z1, w.ax, w.bx, x0, x1, w.bx - w.ax},
				{"x0", w.ax, w.bx, x0, w.az, w.bz, z0, z1, w.bz - w.az},
				{"x1", w.ax, w.bx, x1, w.az, w.bz, z0, z1, w.az - w.bz}}) do
			local a = math.max(math.min(sd[5], sd[6]), sd[7])
			local b = math.min(math.max(sd[5], sd[6]), sd[8])
			if f and ent and on(sd[2], sd[3], sd[4]) and b > a and l > 0 then
				local _, top = E.wall_span(ent.ints)
				local m = M.face_mat(id, f.out_left and "left" or "right")
				local s = ctx.sides[sd[1]] or {walls = {}, len = 0, face = -math.huge}
				ctx.sides[sd[1]] = s
				-- (sd[9]: left's outward part, times l)
				local wf = sd[9] > 0 and lo or ro
				s.walls[#s.walls + 1] = {a = a, b = b, top = top, mat = m, face = wf}
				s.face = math.max(s.face, wf)
				s.banded = s.banded or f.band ~= nil
				if b - a > s.len then
					s.len, s.mat = b - a, m
				end
				-- (an end: square to the ridge, or to a shed's slope)
				local is_end = sd[1]:sub(1, 1) == (i.axis == 0 and "x" or "z")
				if facade == 0 and is_end and b - a > best then
					best, ctx.mat = b - a, m
				end
			end
		end
	end
	return ctx
end

-- A part's faces in its layout's frame, mm: {pts = {{x, y, z}, ...} (3 or
-- 4), n = {x, y, z}, part = "top"|"under"|"edge"|"gable", mat = a gable
-- face's own entry, if any}. Each slope a slab: its top, underside and
-- four edges (the fascia at the eave, the verges at the gables). The
-- walls' infill up to the underside ("gable"): a gable's two end
-- triangles, a shed's two and its high side's strip, both directions,
-- each in its side's wall's outside material (ctx.mat on a side with
-- none); along each wall under eaves higher than its top, the band
-- between. A side with [FP_FACADE_BAND]'s band (a floor above goes on up
-- there) gets neither.
-- The eaves' height ctx.eave is at the walls' outer faces, the overhang
-- out from them ([FP_ROOF_WALL_FACE]).
-- ctx: E.roof_context's
function E.roof_faces(i, ctx)
	local x0, z0, x1, z1 = rect(i)
	-- u along the ridge, v across it; the sides' names by them; F the
	-- outer faces' lines
	local u0, u1, v0, v1 = x0, x1, z0, z1
	local SIDE = {u0 = "x0", u1 = "x1", v0 = "z0", v1 = "z1"}
	if i.axis == 1 then
		u0, u1, v0, v1 = z0, z1, x0, x1
		SIDE = {u0 = "z0", u1 = "z1", v0 = "x0", v1 = "x1"}
	end
	local fx0, fz0, fx1, fz1 = E.roof_outer(i, ctx)
	local F = {u0 = fx0, u1 = fx1, v0 = fz0, v1 = fz1}
	if i.axis == 1 then
		F = {u0 = fz0, u1 = fz1, v0 = fx0, v1 = fx1}
	end
	local function P(u, y, v)
		if i.axis == 1 then
			return {v, y, u}
		end
		return {u, y, v}
	end
	local o, k, e = i.overhang, math.tan(math.rad(i.pitch)), ctx.eave
	local dy = i.thickness / math.cos(math.rad(i.pitch))
	local faces = {}
	local function face(part, n, ...)
		faces[#faces + 1] = {part = part, n = P(n[1], n[2], n[3]), pts = {...}}
		return faces[#faces]
	end
	local function side(name)
		return ctx.sides[SIDE[name]] or {walls = {}}
	end
	-- An infill face on a side: none where banded, else in its material
	local function infill(name, n, ...)
		local s = side(name)
		if not s.banded then
			face("gable", n, ...).mat = s.mat or ctx.mat
		end
	end
	-- Each wall's top up to the underside, where it is higher, on the
	-- wall's own face (one d inside the side's furthest: the eaves' slope
	-- k d higher there), along its span (out to the corner at the
	-- rectangle's ends)
	-- simplified: eaves under the walls' tops leave the walls through
	-- the roof; on an end (a gable's, a shed's high side) the band up to
	-- the eaves only, the infill above it on the furthest face (a step
	-- over a nearer wall)
	local eaves = i.shape == 1 and {[i.high == 1 and "v0" or "v1"] = true} or
			{v0 = true, v1 = true}
	for _, sd in ipairs({{"u0", u0, "v", -1}, {"u1", u1, "v", 1},
			{"v0", v0, "u", -1}, {"v1", v1, "u", 1}}) do
		local s = side(sd[1])
		local off = sd[4] * (F[sd[1]] - sd[2])
		local lo, hi = sd[3] == "v" and v0 or u0, sd[3] == "v" and v1 or u1
		local flo, fhi = sd[3] == "v" and F.v0 or F.u0, sd[3] == "v" and F.v1 or F.u1
		for _, w in ipairs(s.banded and {} or s.walls) do
			local h = eaves[sd[1]] and e + k * (off - w.face) or e
			if w.top < h then
				local a = w.a - lo < 5 and flo or w.a
				local b = hi - w.b < 5 and fhi or w.b
				local at = sd[2] + sd[4] * w.face
				local function Q(t, y)
					return sd[3] == "v" and P(at, y, t) or P(t, y, at)
				end
				for _, s2 in ipairs({-1, 1}) do
					local n = sd[3] == "v" and {s2, 0, 0} or {0, 0, s2}
					face("gable", n, Q(a, w.top), Q(b, w.top), Q(b, h), Q(a, h)).mat = w.mat
				end
			end
		end
	end
	-- A slab from its low edge vl to its high edge vh, the underside at
	-- height yl at vl, rising k per mm
	-- The eave cut square ([FP_ROOF_EAVE_CUT]): from the top's edge down c,
	-- then level in c to the underside: yl + dy - c = yl + k c, so
	-- c = dy / (1 + k); flat, none (the plain edge)
	-- simplified: the soffit no deeper than the overhang (else a slit
	-- between it and the wall's top), the vertical then longer: the two
	-- equal only with the overhang at least c
	local function slab(vl, vh, yl)
		local d = vh > vl and 1 or -1
		local yh = yl + k * math.abs(vh - vl)
		local ua, ub = F.u0 - o, F.u1 + o
		local l = math.sqrt(1 + k * k)
		local up = {0, 1 / l, -k * d / l}
		local c = k > 0 and math.min(dy / (1 + k), o) or 0
		local vc, yc = vl + d * c, yl + k * c
		face("top", up, P(ua, yl + dy, vl), P(ub, yl + dy, vl), P(ub, yh + dy, vh),
				P(ua, yh + dy, vh))
		face("under", {0, -up[2], -up[3]}, P(ua, yc, vc), P(ub, yc, vc),
				P(ub, yh, vh), P(ua, yh, vh))
		if c > 0 then
			face("soffit", {0, -1, 0}, P(ua, yc, vl), P(ub, yc, vl), P(ub, yc, vc),
					P(ua, yc, vc))
		end
		face("edge", {0, 0, -d}, P(ua, yc, vl), P(ub, yc, vl), P(ub, yl + dy, vl),
				P(ua, yl + dy, vl))
		face("edge", {0, 0, d}, P(ua, yh, vh), P(ub, yh, vh), P(ub, yh + dy, vh),
				P(ua, yh + dy, vh))
		for _, u in ipairs({{ua, -1}, {ub, 1}}) do
			face("edge", {u[2], 0, 0}, P(u[1], yc, vc), P(u[1], yh, vh),
					P(u[1], yh + dy, vh), P(u[1], yl + dy, vl))
			if c > 0 then
				face("edge", {u[2], 0, 0}, P(u[1], yl + dy, vl), P(u[1], yc, vl),
						P(u[1], yc, vc))
			end
		end
	end
	if i.shape == 1 then
		local lo, hi = F.v1 + o, F.v0 - o
		if i.high == 1 then
			lo, hi = hi, lo
		end
		slab(lo, hi, e - o * k)
		local wl, wh = i.high == 1 and F.v0 or F.v1, i.high == 1 and F.v1 or F.v0
		local high = i.high == 1 and "v1" or "v0"
		local top = e + (F.v1 - F.v0) * k
		if k > 0 then
			for _, s in ipairs({-1, 1}) do
				for _, u in ipairs({"u0", "u1"}) do
					infill(u, {s, 0, 0}, P(F[u], e, wl), P(F[u], e, wh), P(F[u], top, wh))
				end
				infill(high, {0, 0, s}, P(F.u0, e, wh), P(F.u1, e, wh),
						P(F.u1, top, wh), P(F.u0, top, wh))
			end
		end
	else
		local c = (F.v0 + F.v1) / 2
		slab(F.v0 - o, c, e - o * k)
		slab(F.v1 + o, c, e - o * k)
		if k > 0 then
			local top = e + (c - F.v0) * k
			for _, u in ipairs({"u0", "u1"}) do
				for _, s in ipairs({-1, 1}) do
					infill(u, {s, 0, 0}, P(F[u], e, F.v0), P(F[u], e, F.v1),
							P(F[u], top, c))
				end
			end
		end
	end
	return faces
end

-- The outer faces' rectangle (x0, z0, x1, z1): each side moved out by its
-- walls' face (E.roof_context's), a side with none on its line; faces
-- far inside leaving under 100 mm a way: that way on the lines
function E.roof_outer(i, ctx)
	local x0, z0, x1, z1 = rect(i)
	local function f(n)
		local s = ctx.sides[n]
		return s and s.face or 0
	end
	local a0, a1, b0, b1 = x0 - f("x0"), x1 + f("x1"), z0 - f("z0"), z1 + f("z1")
	if a1 - a0 < 100 then
		a0, a1 = x0, x1
	end
	if b1 - b0 < 100 then
		b0, b1 = z0, z1
	end
	return a0, b0, a1, b1
end

-- A rectangle under 100 mm a side (main.cpp refuses it too), noticed
local function small(i)
	if math.abs(i.x1 - i.x0) < 100 or math.abs(i.z1 - i.z0) < 100 then
		E.doc.notice("A roof part is 100 mm a side at least", "error")
		return true
	end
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

-- [FP_ROOF_HANDLES] The selected part's handles in the plan view: its
-- wall line's corners and edge middles; sx, sz which side each moves (-1
-- the low, 1 the high, 0 none)
local function handles(i)
	local a, b, c, d = rect(i)
	local out = {}
	for sz = -1, 1 do
		for sx = -1, 1 do
			if sx ~= 0 or sz ~= 0 then
				out[#out + 1] = {x = sx < 0 and a or sx > 0 and c or (a + c) / 2,
						z = sz < 0 and b or sz > 0 and d or (b + d) / 2, sx = sx, sz = sz}
			end
		end
	end
	return out
end

-- The selected part's corner or edge at x, z (2D only: 3D draws no
-- handles): the user, "rarely you're moving the whole roof part and more
-- often a corner of it": a corner or an edge within 15% of the part's
-- size (1 m at most) plus a handle's size; only the inner area moves it
-- A handle's half size in mm and its stroke in pixels: 6 px squares with
-- a pointer; by touch 20 CSS pixels across, a CSS pixel's stroke
local function handle_size()
	local k = E.mm_per_px()
	if S.touch then
		local u = buildat.display_density()
		return 10 * u * k, math.max(1, math.floor(u + 0.5))
	end
	return 6 * k, 1
end

local function handle_at(x, z)
	local e = S.view == "2d" and S.primary and S.sel[S.primary] == "roof" and
			E.doc.ents[S.primary]
	if not (x and e) then
		return nil
	end
	local a, b, c, d = rect(e.ints)
	-- (outside the part only as far as a handle is drawn)
	local r = handle_size()
	if x < a - r or x > c + r or z < b - r or z > d + r then
		return nil
	end
	local function side(v, lo, hi)
		local zone = math.min(0.15 * (hi - lo), 1000) + r
		-- (a middle left to move it by, small or zoomed out)
		if 2 * zone >= hi - lo then
			zone = (hi - lo) / 3
		end
		if v - lo < zone and v - lo <= hi - v then
			return -1
		end
		return hi - v < zone and 1 or 0
	end
	local sx, sz = side(x, a, c), side(z, b, d)
	return (sx ~= 0 or sz ~= 0) and {id = e.id, sx = sx, sz = sz} or nil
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
		local x, z = cursor_floor()
		-- (a click just outside the selected part, on a handle, keeps it;
		-- one over another part selects that)
		local r = part_at(x, z)
		if not r and handle_at(x, z) then
			return
		end
		select(r and r.id)
		log:info("fp roof: " .. (r and "selected " .. r.id or "none selected"))
	end,
	drag = function()
		if not E.doc.can("edit") then
			return nil
		end
		-- (a handle resizes; the selected part moves; on another one a new
		-- part is drawn)
		local h = handle_at(S.press.x, S.press.z)
		if h then
			local i = E.doc.ents[h.id].ints
			local a, b, c, e = rect(i)
			return {kind = "roof_size", id = h.id, x0 = a, z0 = b, x1 = c, z1 = e,
					update = function(d)
				-- (the side by the pointer's move, snapped where it lands
				-- as a room's corner: a node, a wall's corner, the grid)
				local px, pz = cursor_floor()
				if not px then
					return
				end
				local ox = h.sx < 0 and a or h.sx > 0 and c or nil
				local oz = h.sz < 0 and b or h.sz > 0 and e or nil
				local tx = ox and ox + px - S.press.x or px
				local tz = oz and oz + pz - S.press.z or pz
				local r = E.snap_radius()
				local n = E.nearest_node(tx, tz, r) or M.corner_node(tx, tz, r)
				if n then
					tx, tz = E.node_pos(n)
				else
					tx, tz = geom.snap(tx, grid_step()), geom.snap(tz, grid_step())
				end
				if h.sx < 0 then d.x0 = tx elseif h.sx > 0 then d.x1 = tx end
				if h.sz < 0 then d.z0 = tz elseif h.sz > 0 then d.z1 = tz end
			end, finish = function(d)
				if not E.doc.ents[d.id] or small(d) then
					return
				end
				local x0, z0, x1, z1 = rect(d)
				x0, z0 = math.floor(x0 + 0.5), math.floor(z0 + 0.5)
				x1, z1 = math.floor(x1 + 0.5), math.floor(z1 + 0.5)
				local o0, p0, o1, p1 = rect(E.doc.ents[d.id].ints)
				if x0 ~= o0 or z0 ~= p0 or x1 ~= o1 or z1 ~= p1 then
					send({{op = "set", ent = {id = d.id, ints = {x0 = x0, z0 = z0,
							x1 = x1, z1 = z1}}}})
				end
			end}
		end
		local r = part_at(S.press.x, S.press.z)
		if r and S.sel[r.id] then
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
			if not S.layout or small(d) then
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
		local h = handle_at(x, z)
		-- (a handle's drag wins over another part; a click there selects
		-- that part, as press does)
		g.left = h and (h.sx ~= 0 and h.sz ~= 0 and "drag: move the corner" or
				"drag: move the edge") .. (r and not S.sel[r.id] and
				"; click: select that part" or "") or
				r and S.sel[r.id] and "drag: move it" or
				r and "click: select it; drag: draw a new part" or "drag: draw a part"
		-- ([FP_TOUCH_NO_HOVER_GUIDE])
		g.note = S.touch and ("Drag: draw a part; tap one: select it; the selected one: " ..
				(S.view == "2d" and "drag its corners or edges to resize it, its middle to move it"
				or "drag to move it")) or nil
		if x and not r then
			local sx, sz = snapped_point(nil)
			if sx then
				hl({kind = "point", x = sx, z = sz, col = E.PLACE})
			end
		end
	end,
}

-- The handles drawn as a selected electrical run's ([FP_TOUCH_RUN_HANDLES]):
-- 6 px squares with a pointer; by touch 20 CSS pixels across, a CSS
-- pixel's stroke edged in white
local function handle_marks(line, i)
	local k = E.mm_per_px()
	local h, w = handle_size()
	local function square(p, col, sw)
		for t = 0, sw - 1 do
			local o = h + (t - (sw - 1) / 2) * k
			local q = {{p.x - o, p.z - o}, {p.x + o, p.z - o}, {p.x + o, p.z + o},
					{p.x - o, p.z + o}}
			for j = 1, 4 do
				local a, b = q[j], q[j % 4 + 1]
				line(a[1], a[2], b[1], b[2], col)
			end
		end
	end
	local hs = handles(i)
	for _, p in ipairs(S.touch and hs or {}) do
		square(p, magic.Color(1, 1, 1), 3 * w)
	end
	for _, p in ipairs(hs) do
		square(p, SEL_COL, w)
	end
end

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
		elseif d and d.kind == "roof_size" and d.id == r.id then
			x0, z0, x1, z1 = rect(d)
		end
		-- (the drag's shape against the walls where it is now)
		local ctx = E.roof_context({x0 = x0, z0 = z0, x1 = x1, z1 = z1,
				eave = 1, axis = i.axis}, 0)
		local fx0, fz0, fx1, fz1 = E.roof_outer({x0 = x0, z0 = z0, x1 = x1, z1 = z1}, ctx)
		local o = i.overhang
		local pts = {{fx0 - o, fz0 - o}, {fx1 + o, fz0 - o}, {fx1 + o, fz1 + o},
				{fx0 - o, fz1 + o}}
		if S.sel[r.id] then
			for k = 1, 4 do
				local p, q = pts[k], pts[k % 4 + 1]
				line(p[1], p[2], q[1], q[2], SEL_COL)
			end
		else
			dashed(pts, ROOF_COL)
		end
		dashed({{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}}, ROOF_COL)
		if S.sel[r.id] and S.tool == "roof" then
			handle_marks(line, {x0 = x0, z0 = z0, x1 = x1, z1 = z1})
		end
		if i.shape == 0 then
			if i.axis == 0 then
				dashed({{fx0 - o, (fz0 + fz1) / 2}, {fx1 + o, (fz0 + fz1) / 2}}, ROOF_COL)
			else
				dashed({{(fx0 + fx1) / 2, fz0 - o}, {(fx0 + fx1) / 2, fz1 + o}}, ROOF_COL)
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
		panel.label(props, "click a part to select it; drag the selected")
		-- (resized in 2D only: 3D has no handles)
		panel.label(props, S.view == "2d" and
				"one's corners or edges to resize, middle to move" or "one to move it")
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
	pick(i.shape == 1 and "Ridge/eaves along" or "Ridge along", "axis", {{"X", 0}, {"Z", 1}})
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
		panel.field(props, k:upper() .. " mm", i[k], function(t)
			local v = tonumber(t)
			local c = {x0 = i.x0, z0 = i.z0, x1 = i.x1, z1 = i.z1}
			c[k] = v and math.floor(v + 0.5)
			if v and not small(c) then
				set(id, {ints = {[k] = c[k]}})
			end
		end)
	end
	for _, r in ipairs({{"Material", "mat", "plain"}, {"Side", "mat_side", "the roof's"},
			{"Bottom", "mat_bottom", "the roof's"}}) do
		local m = E.doc.ents[i[r[2]]]
		panel.label(props, r[1] .. ": " .. (m and m.strs.name or r[3]))
		panel.button(props, r[1] .. ": the palette entry", function()
			set(id, {ints = {[r[2]] = E.default_material()}})
		end)
	end
	panel.button(props, "Delete (" .. E.keys.name("delete") .. ")", delete_selected)
	return true
end

-- For a check (roof_check.sh): "event fp_roof make", entries Paint, Brick
-- (the current layout's building's facade) and Tile, and on the current
-- layout a T-shaped house (its walls Paint inside, 0 outside: the facade;
-- 0,0 to 10000,6000 and 3500,6000 to 6500,12000) under two gable parts of
-- 30 deg in Tile (A along X over 0,0 to 10000,6000; B along Z over 3500,
-- 3000 to 6500,12000), a 4 x 4 m box (20000,0) under a shed of 15 deg along
-- X, high to +z, a flat (0 deg) gable over a room of a 2800 mm ceiling
-- (30000,0 to 34000,4000), a 2 x 2 m room under none (50000,0) with a
-- room on a floor above over it ("Upper"; its walls banded) and a lean-to
-- against its north wall (three walls, a shed high to -z); and on a
-- layout of a building "Garage" (no facade) a box at 40000,0 to 44000,4000,
-- its walls Wood outside, under a shed along Z high to -x, eaves 3000.
-- "event fp_roof thin": a part 50 mm wide sent ("fp_roof: thin: <error>").
-- "event fp_roof", each part as the last rebuild built it, by x0: "roof
-- <field>=<value> ... faces top <n> under <n> edge <n> gable <n> gable_mat
-- <name> top <x> <y> <z> rise <mm>" (the top's highest vertex, rounded
-- to mm; how far its edge strips rise above its top surface, at most)
-- eave_built <mm> solid_y0 <the walker's box's foot> infill_y0 <the
-- infill's lowest point, -1 none>", then "slabs <the rooms' shadow slabs built>
-- ceiling <mm> roof <enabled>/<nodes> roofless <enabled>/<nodes> gen
-- <rebuilds>" ([FP_WALK_ROOF]: the current layout's roof part's nodes and
-- the shadow slabs under it, as drawn).
-- "event fp_roof view <x> <z> <span>": the plan view there.
-- "event fp_roof eave <x0> <mm>": the current layout's part at x0's eaves.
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
	-- [FP_WALK_ROOF] "eave <x0> <mm>": the part at x0's eaves set
	local x0, mm = p:match("^eave (%-?%d+) (%d+)$")
	if x0 then
		for _, r in ipairs(E.of_type("roof")) do
			if r.ints.x0 == tonumber(x0) then
				send({{op = "set", ent = {id = r.id, ints = {eave = tonumber(mm)}}}})
			end
		end
		log:info("fp_roof: eave")
		return
	end
	if p == "guide" then
		log:info("fp_roof: guide: " .. settings().grid .. " " .. (S.guide and S.guide.left or ""))
		return
	end
	if p == "thin" then
		-- (main.cpp's refusal of a part under 100 mm a side)
		local cur = doc.ents[S.layout]
		send({{op = "create", ent = {id = doc.placeholder(), type = "roof", ints = {
				layout = cur.id, x0 = 60000, z0 = 0, x1 = 60050, z1 = 4000}}}},
				function(err)
			log:info("fp_roof: thin: " .. err)
		end)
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
		local wood, garage = doc.placeholder(), doc.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = wood, type = "palette",
				ints = {kind = 0, base = 0xd0a040}, strs = {name = "Wood"}}}
		ops[#ops + 1] = {op = "create", ent = {id = garage, type = "layout",
				ints = {x = cur.ints.x, y = cur.ints.y, z = cur.ints.z},
				strs = {name = "Garage", group = "Garage"}}}
		local function loop(pts, lay, out, ceiling, js)
			lay = lay or cur.id
			local n = {}
			for k, p in ipairs(pts) do
				n[k] = doc.placeholder()
				ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
						ints = {layout = lay, x = p[1], z = p[2]}}}
			end
			for k = 1, #n do
				ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(),
						type = "wall", ints = {a = n[k], b = n[k % #n + 1], thickness = 200,
						justify = js and js[k] or 0, mat_left = ent[1], mat_right = out or 0}}}
			end
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "room",
					ints = {mat_floor = ent[1], mat_ceiling = ent[1], ceiling = ceiling or 0},
					strs = {name = "Room"}, lists = {nodes = n}}}
		end
		loop({{0, 0}, {10000, 0}, {10000, 6000}, {6500, 6000}, {6500, 12000},
				{3500, 12000}, {3500, 6000}, {0, 6000}})
		loop({{20000, 0}, {24000, 0}, {24000, 4000}, {20000, 4000}})
		loop({{30000, 0}, {34000, 0}, {34000, 4000}, {30000, 4000}}, nil, nil, 2800)
		loop({{50000, 0}, {52000, 0}, {52000, 2000}, {50000, 2000}})
		-- a floor above over that room alone (its walls banded), and a
		-- lean-to's three walls on its north side (300 mm off it: a wall group
		-- of their own, its face outside)
		local up = doc.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = up, type = "layout",
				ints = {x = cur.ints.x, y = cur.ints.y + settings().floor_step,
				z = cur.ints.z}, strs = {name = "Upper", group = cur.strs.group}}}
		local un = {}
		for k, q in ipairs({{50000, 0}, {52000, 0}, {52000, 2000}, {50000, 2000}}) do
			un[k] = doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = un[k], type = "node",
					ints = {layout = up, x = q[1], z = q[2]}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "room",
				ints = {mat_floor = ent[1], mat_ceiling = ent[1]}, strs = {name = "Up"},
				lists = {nodes = un}}}
		local ln = {}
		for k, q in ipairs({{52000, 2300}, {52000, 4000}, {50000, 4000}, {50000, 2300}}) do
			ln[k] = doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = ln[k], type = "node",
					ints = {layout = cur.id, x = q[1], z = q[2]}}}
		end
		for k = 1, 3 do
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "wall",
					ints = {a = ln[k], b = ln[k + 1], thickness = 200, mat_left = ent[1],
					mat_right = ent[1]}}}
		end
		loop({{40000, 0}, {44000, 0}, {44000, 4000}, {40000, 4000}}, garage, wood)
		-- [FP_ROOF_WALL_FACE] walls off their lines: south and west out
		-- (right), east in (left), north centred
		loop({{80000, 0}, {84000, 0}, {84000, 4000}, {80000, 4000}}, nil, nil, nil,
				{2, 1, 0, 2})
		-- and drawn clockwise (b->a of the others): east and the south's
		-- east half out (left), the south's west half centred
		loop({{90000, 0}, {90000, 4000}, {94000, 4000}, {94000, 0}, {92000, 0}}, nil, nil,
				nil, {0, 0, 1, 1, 0})
		for _, r in ipairs({{0, 0, 10000, 6000, 0, 30, 0, 0},
				{3500, 3000, 6500, 12000, 0, 30, 1, 0},
				{20000, 0, 24000, 4000, 1, 15, 0, 1},
				{30000, 0, 34000, 4000, 0, 0, 0, 0},
				{40000, 0, 44000, 4000, 1, 15, 1, 0, garage, 3000},
				{50000, 2000, 52000, 4000, 1, 15, 0, 0},
				-- (no overhang, no walls: no eave cut)
				{70000, 0, 74000, 4000, 0, 30, 0, 0, nil, nil, 0},
				{80000, 0, 84000, 4000, 0, 30, 0, 0},
				{90000, 0, 94000, 4000, 0, 30, 0, 0}}) do
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "roof",
					ints = {layout = r[9] or cur.id, x0 = r[1], z0 = r[2], x1 = r[3],
					z1 = r[4], shape = r[5], pitch = r[6], axis = r[7], high = r[8],
					eave = r[10] or 0, overhang = r[11] or 500, mat = ent[3]}}}
			-- (the shed: its sides Brick, its bottom Paint)
			if r[1] == 20000 then
				ops[#ops].ent.ints.mat_side, ops[#ops].ent.ints.mat_bottom = ent[2], ent[1]
			end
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
		-- (0 with no faces: Floor mode builds none)
		return math.max(rise, 0)
	end
	-- The infill's lowest point (-1 none)
	local function infill_y0(faces)
		local y = math.huge
		for _, fc in ipairs(faces) do
			for _, q in ipairs(fc.part == "gable" and fc.pts or {}) do
				y = math.min(y, q[2])
			end
		end
		return y < math.huge and y or -1
	end
	-- [FP_ROOF_EAVE_CUT] The eave cut: "cut <its vertical> <its soffit's
	-- depth> <how far a slab vertex is under the soffit, at most>" (-1 -1 0
	-- without a soffit), "cover <the underside's and soffits' extent across
	-- the slopes> <the tops'>", "y0 <the slab's lowest point>", then "mats <top> <side> <bottom>": the slab's
	-- faces' drawn materials by their normal (up, level, down; "," between
	-- several)
	local function cut(faces, axis)
		local ys, d, v, y0 = math.huge, -1, -1, math.huge
		for _, fc in ipairs(faces) do
			local a = fc.pts
			if fc.part == "soffit" then
				ys = math.min(ys, a[1][2])
				local ex, ez = 0, 0
				for _, q in ipairs(a) do
					ex = math.max(ex, math.abs(q[1] - a[1][1]))
					ez = math.max(ez, math.abs(q[3] - a[1][3]))
				end
				d = math.max(d, math.min(ex, ez))
			end
			for _, q in ipairs(fc.part ~= "gable" and a or {}) do
				y0 = math.min(y0, q[2])
			end
		end
		for _, fc in ipairs(ys < math.huge and faces or {}) do
			if fc.part == "edge" then
				local lo, hi = math.huge, -math.huge
				for _, q in ipairs(fc.pts) do
					lo, hi = math.min(lo, q[2]), math.max(hi, q[2])
				end
				if math.abs(lo - ys) < 0.5 then
					v = v < 0 and hi - lo or math.min(v, hi - lo)
				end
			end
		end
		-- how far across the slopes the underside and soffits reach, and
		-- the tops (equal: no hole)
		local span = {under = 0, soffit = 0, top = 0}
		local j = axis == 1 and 1 or 3
		for _, fc in ipairs(faces) do
			if span[fc.part] then
				local lo, hi = math.huge, -math.huge
				for _, q in ipairs(fc.pts) do
					lo, hi = math.min(lo, q[j]), math.max(hi, q[j])
				end
				span[fc.part] = span[fc.part] + hi - lo
			end
		end
		return string.format(" cut %.1f %.1f %.1f cover %.1f %.1f y0 %.1f", v, d,
				ys < math.huge and ys - y0 or 0, span.under + span.soffit, span.top,
				y0 < math.huge and y0 or -1)
	end
	-- [FP_ROOF_WALL_FACE] " ext <x0> <x1> <z0> <z1> gx <x0> <x1>": the slab's
	-- extent, the end infill's x
	local function ext(faces)
		local e, g = {math.huge, -math.huge, math.huge, -math.huge}, {math.huge, -math.huge}
		for _, fc in ipairs(faces) do
			for _, q in ipairs(fc.pts) do
				if fc.part ~= "gable" then
					e = {math.min(e[1], q[1]), math.max(e[2], q[1]),
							math.min(e[3], q[3]), math.max(e[4], q[3])}
				elseif fc.n[1] ~= 0 then
					g = {math.min(g[1], q[1]), math.max(g[2], q[1])}
				end
			end
		end
		-- (none: 0)
		local function v(x)
			return math.abs(x) < math.huge and x or 0
		end
		-- " zb <z>:<its highest y>,...": the infill and bands facing z, by z
		local zb, zs = {}, {}
		for _, fc in ipairs(faces) do
			if fc.part == "gable" and fc.n[3] ~= 0 then
				local z = math.floor(fc.pts[1][3] + 0.5)
				if not zb[z] then
					zs[#zs + 1] = z
				end
				for _, q in ipairs(fc.pts) do
					zb[z] = math.max(zb[z] or -math.huge, q[2])
				end
			end
		end
		table.sort(zs)
		for k, z in ipairs(zs) do
			zs[k] = string.format("%d:%.1f", z, zb[z])
		end
		return string.format(" ext %.1f %.1f %.1f %.1f gx %.1f %.1f zb %s", v(e[1]), v(e[2]),
				v(e[3]), v(e[4]), v(g[1]), v(g[2]), #zs > 0 and table.concat(zs, ",") or "-")
	end
	local function mats(faces)
		local by = {{}, {}, {}}
		for _, fc in ipairs(faces) do
			if fc.part ~= "gable" then
				local c = fc.n[2] > 0.1 and 1 or fc.n[2] < -0.1 and 3 or 2
				by[c][name(fc.drawn)] = true
			end
		end
		for k, s in ipairs(by) do
			local l = {}
			for m in pairs(s) do
				l[#l + 1] = m
			end
			table.sort(l)
			by[k] = #l > 0 and table.concat(l, ",") or "-"
		end
		return " mats " .. table.concat(by, " ")
	end
	for _, r in ipairs(doc.of_type("roof")) do
		local b, f = M.roofs[r.id] or {n = {}}, {}
		for _, k in ipairs({"x0", "z0", "x1", "z1", "shape", "pitch", "axis", "high",
				"overhang", "eave", "thickness"}) do
			f[#f + 1] = k .. "=" .. r.ints[k]
		end
		local t = b.top or {0, 0, 0}
		out[#out + 1] = {r.ints.x0, string.format("roof %s mat=%s faces top %d under %d"
				.. " edge %d gable %d gable_mat %s top %d %d %d rise %.1f eave_built %d"
				.. " solid_y0 %d infill_y0 %d", table.concat(f, " "),
				name(r.ints.mat), b.n.top or 0, b.n.under or 0, b.n.edge or 0,
				b.n.gable or 0, name(b.gable_mat), math.floor(t[1] + 0.5),
				math.floor(t[2] + 0.5), math.floor(t[3] + 0.5),
				edge_rise(b.faces or {}), b.eave or 0, b.solid and b.solid.y0 or -1,
				infill_y0(b.faces or {})) .. cut(b.faces or {}, r.ints.axis) .. mats(b.faces or {}) .. ext(b.faces or {})}
	end
	table.sort(out, function(a, b) return a[1] < b[1] end)
	for k, o in ipairs(out) do
		out[k] = o[2]
	end
	local function on(n)
		local k = 0
		for i = 0, n and n:GetNumChildren() - 1 or -1 do
			k = k + (n:GetChild(i).enabled and 1 or 0)
		end
		return k .. "/" .. (n and n:GetNumChildren() or 0)
	end
	local parts = E.place.parts[S.layout] or {}
	log:info("fp_roof: " .. table.concat(out, "; ") .. " slabs " .. M.shadow_slabs ..
			" ceiling " .. settings().ceiling .. " roof " .. on(parts.roof) ..
			" roofless " .. on(parts.roofless) .. " gen " .. M.build_gen)
end)
end
-- vim: set noet ts=4 sw=4:
