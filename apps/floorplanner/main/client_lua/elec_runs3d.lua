-- Buildat: apps/floorplanner/main/client_lua/elec_runs3d.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_ELEC_RUNS_3D] **The runs in 3D** (Electrical's View panel's "Show:
-- the runs", main.cpp's el_show 1; [FP_FRAMING_VIEW] its see-through
-- view the framing's too, framing.lua), in 3D and walking: each run a white
-- tube along its route (electrical.lua's run_path and ROUTES), its bends
-- radiused; the walls, floors and ceilings (windows with them)
-- semi-transparent, the objects (not stairs; a lamp's light kept),
-- pictures and door leaves hidden, and neither picked (pick.lua) nor
-- walked into (editor.lua's collide), the boxes as they are. An example
-- install, nothing to adjust.
-- Lazy (the user: not to slow down editing in 2D): the tubes are made
-- only in a frame that shows them, again after a rebuild (an edit) only
-- when shown next; switching shows and hides what is made, the walls'
-- material swapped on their drawables (no rebuild). Each layout's tubes
-- one drawable. E.runs3d_on, E.runs3d_frame (elec_overlay's, each frame);
-- "event fp_runs3d probe <tag>" for a check.
-- simplified: a cavity run in its wall in the middle of the cavity behind
-- the boxes' face (framing.lua's depth; a wall with none: a quarter of
-- its thickness in), in a floor's or ceiling's cavity at the middle of
-- electrical.lua's 300 mm structures; a surface run on the face;
-- [FP_ELEC_RUNS_3D_ROUTE] a wall route round its room's walls
-- (wall_path) at a height clear of its walls' items and other boxes and
-- of the other tubes (place_wall); [FP_ELEC_RUNS_3D_SPACE] each tube at
-- its real size (radius), never squeezed: side by side, in more layers
-- in a deep enough cavity, else where it has no room in a warning colour
-- (nothing of it in the plan view); [FP_ELEC_RUNS_3D_VERTICALS] the
-- vertical pieces side by side along their walls, in stud bays
-- (verticals), a stud one still runs inside see-through (framing.lua);
-- [FP_ELEC_RUNS_3D_DEPTH] a wall cavity's depth in up to three slots,
-- the legs at the boxes in another than the runs along the wall where it
-- has two or more, a leg crossing a run in one slot where it has no room
-- (crossings); [FP_ELEC_RUNS_3D_ENDS] each tube's end in its flush wall
-- box's mounting box through a side (ends), the box and its ends kept
-- clear by the other runs on its wall; [FP_ELEC_RUNS_3D_LEGS_CROSS] the
-- other runs' legs and stacks in a wall's tubes (place_wall: a height
-- clear of them, else its own legs kept off the tubes there);
-- every run the View panel's Circuits shows, whatever its other filters;
-- no end caps; the tubes not masked by room ([FP_LAMP_ROOMS]): every lamp
-- lights them
return function(E)
local S, M, magic, geom, scene, log, W = E.S, E.M, E.magic, E.geom, E.scene, E.log, E.W
local place, el = E.place, E.electrical

local SIDES, ALPHA = 8, 0.2
-- The radius of a run with no size (none derived, no cables), bend radii
-- in diameters (mm)
local CAVITY_R, SURFACE_R, BENDS = 10, 4, 3
-- [FP_ELEC_RUNS_3D_SPACE] (the user: to see each run and to estimate how
-- much space they need; tubes bunched tighter would look as if they fit)
-- The gap between two tubes side by side (mm); a piece with no room (past
-- the floor, the ceiling or a slab's room, through an item or its CLEAR,
-- out of the cavity) in WARN, with Circuit colours striped WARN and DARK
-- every STRIPE mm
local GAP, STRIPE = 5, 40
-- [FP_ELEC_RUNS_3D_GAPS] a wall route's straight piece across a gap (no
-- wall to install it in, the user's rule) in the overflow colour; false:
-- as any other piece
local GAP_OVER = true
local WARN, DARK = magic.Color(1, 0.3, 0.05), magic.Color(0.08, 0.08, 0.08)
local root = scene:CreateChild("ElecRuns3D")
-- What is made: each layout's node; each run's line for a check; the
-- drawables whose material is swapped; the keys they were made for
local R3 = {nodes = {}, runs = {}, swapped = {}, builds = 0, hits_sig = ""}

local function V(x, y, z)
	return {x = x, y = y, z = z}
end
local function sub(a, b)
	return V(a.x - b.x, a.y - b.y, a.z - b.z)
end
local function len3(a)
	return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
end
local function norm(a)
	local l = len3(a)
	return l > 0 and V(a.x / l, a.y / l, a.z / l) or V(0, 0, 0)
end
local function dot(a, b)
	return a.x * b.x + a.y * b.y + a.z * b.z
end
local function cross(a, b)
	return V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
end
local function mad(a, b, k)
	return V(a.x + b.x * k, a.y + b.y * k, a.z + b.z * k)
end

-- A plan point (x, z) put on wall f's side s (1 its left face's, -1 the
-- right's): in the cavity (a quarter of the thickness in from the face)
-- or on the face, r out; and its distance out of that face (in: negative)
local function on_wall(f, t, s, cavity, r)
	local nx, nz = -f.uz, f.ux
	local face = s > 0 and f.lo or f.ro
	local off = cavity and -(f.lo + f.ro) / 4 or r
	local lx, lz = f.ax + f.ux * t, f.az + f.uz * t
	return lx + nx * s * (face + off), lz + nz * s * (face + off), off
end

-- A box's end in its layout: (x, z) on its wall's route side, its height
local function box_end(d, b, cavity, r, ceil)
	local h = el.box_height(d.ents, b, geom, ceil)
	local f = b.ints.wall ~= 0 and el.wall_line(d.ents, b.ints.wall, geom)
	if not f then
		local x, z = el.box_xz(d.ents, b, geom)
		return x, z, h
	end
	local x, z = on_wall(f, b.ints.along, b.ints.side == 0 and 1 or -1, cavity, r)
	return x, z, h
end

-- The polyline's corners rounded at radius br (less where its legs are
-- short: at most half of each), each arc in steps of at most 22.5
-- degrees; the smallest radius used, nil with no bend. [FP_ELEC_RUNS_3D_SPACE]
-- A point's over (the piece after it has no room) kept: an arc's first
-- half the leg before its corner's, its second half the one after it
local function fillet(pts, br)
	local out, least = {pts[1]}, nil
	for i = 2, #pts - 1 do
		local a, b, c = pts[i - 1], pts[i], pts[i + 1]
		local la, lc = len3(sub(a, b)), len3(sub(c, b))
		local u, v = norm(sub(a, b)), norm(sub(c, b))
		local turn = math.pi - math.acos(math.max(-1, math.min(1, dot(u, v))))
		-- (a reversal a plain corner: straighten takes them out)
		if turn < 0.01 or turn > math.pi - 0.01 or la < 1 or lc < 1 then
			out[#out + 1] = b
		else
			local th = math.tan(turn / 2)
			local t = math.min(br * th, la / 2, lc / 2)
			local rr = t / th
			least = math.min(least or math.huge, rr)
			local p1, p2 = mad(b, u, t), mad(b, v, t)
			local c0 = mad(b, norm(V(u.x + v.x, u.y + v.y, u.z + v.z)),
					rr / math.cos(turn / 2))
			local d1, d2 = sub(p1, c0), sub(p2, c0)
			local n = math.max(2, math.ceil(turn / (math.pi / 8)))
			local st = math.sin(turn)
			for k = 0, n do
				local s = k / n
				local k1, k2 = math.sin((1 - s) * turn) / st, math.sin(s * turn) / st
				local q = V(c0.x + d1.x * k1 + d2.x * k2, c0.y + d1.y * k1 + d2.y * k2,
						c0.z + d1.z * k1 + d2.z * k2)
				if 2 * k < n then
					q.over = a.over
				else
					q.over = b.over
				end
				out[#out + 1] = q
			end
		end
	end
	out[#out + 1] = pts[#pts]
	return out, least
end

-- A vertex {p, n} into list at k (set_triangle_geometry's 12 numbers,
-- metres) in the boxes' white plastic tinted col ({r, g, b}:
-- [FP_RUNS3D_PERF] a plain table, a magic.Color's fields read a vertex at
-- a time were most of a build); its first six numbers kept on it (v.w: a
-- ring's corner is six triangles')
local function vert(list, k, col, v)
	local w = v.w
	if not w then
		w = {W(v.p.x), W(v.p.y), W(v.p.z), v.n.x, v.n.y, v.n.z}
		v.w = w
	end
	list[k + 1], list[k + 2], list[k + 3], list[k + 4], list[k + 5], list[k + 6] =
			w[1], w[2], w[3], w[4], w[5], w[6]
	list[k + 7], list[k + 8], list[k + 9], list[k + 10], list[k + 11], list[k + 12] =
			col[1], col[2], col[3], 1, M.plastic_row, 0
end
local function rgb(c)
	return {c.r, c.g, c.b}
end
-- (front faces clockwise as seen: cross(b - a, c - a) towards the
-- viewer, editor.lua's tri(); in numbers, no tables)
local function tri(list, col, a, b, c)
	local ap, bp, cp, an, bn, cn = a.p, b.p, c.p, a.n, b.n, c.n
	local ux, uy, uz = bp.x - ap.x, bp.y - ap.y, bp.z - ap.z
	local vx, vy, vz = cp.x - ap.x, cp.y - ap.y, cp.z - ap.z
	if (uy * vz - uz * vy) * (an.x + bn.x + cn.x) + (uz * vx - ux * vz) *
			(an.y + bn.y + cn.y) + (ux * vy - uy * vx) * (an.z + bn.z + cn.z) < 0 then
		b, c = c, b
	end
	local k = #list
	vert(list, k, col, a)
	vert(list, k + 12, col, b)
	vert(list, k + 24, col, c)
end

-- A tube of radius r along pts (mm) into list (set_triangle_geometry's 12
-- numbers a vertex, metres), in the boxes' white plastic (tinted col, a
-- magic.Color: [FP_ELEC_RUNS_3D_ROUTE] its circuit's): a ring of SIDES
-- about each point, turned along the line (each ring's frame the last
-- one's taken square to the new direction). [FP_ELEC_RUNS_3D_SPACE] A
-- piece with no room (its first point's over) in WARN, or with stripes
-- (Circuit colours: a circuit's red too near WARN) WARN and DARK; the
-- list's index of the first such piece's first vertex returned
local function sweep(list, pts, r, col, stripes)
	local n = #pts
	local warn, dark
	col, warn, dark = rgb(col), rgb(WARN), rgb(DARK)
	local t0 = norm(sub(pts[math.min(2, n)], pts[1]))
	local up = math.abs(t0.y) < 0.9 and V(0, 1, 0) or V(1, 0, 0)
	local nv = norm(mad(up, t0, -dot(up, t0)))
	local rings = {}
	for i = 1, n do
		local t = norm(sub(pts[math.min(i + 1, n)], pts[math.max(i - 1, 1)]))
		nv = norm(mad(nv, t, -dot(nv, t)))
		local bv = cross(t, nv)
		local ring = {}
		for k = 0, SIDES - 1 do
			local a = 2 * math.pi * k / SIDES
			local d = V(nv.x * math.cos(a) + bv.x * math.sin(a), nv.y * math.cos(a) +
					bv.y * math.sin(a), nv.z * math.cos(a) + bv.z * math.sin(a))
			ring[k + 1] = {p = mad(pts[i], d, r), n = d}
		end
		rings[i] = ring
	end
	local first
	-- (ring p to q from s to e of the way)
	local function at(p, q, s)
		local out = {}
		for k = 1, SIDES do
			out[k] = {p = mad(p[k].p, sub(q[k].p, p[k].p), s), n = p[k].n}
		end
		return out
	end
	for i = 1, n - 1 do
		local over = pts[i].over
		local m = over and stripes and math.max(1, math.ceil(len3(sub(pts[i + 1], pts[i])) /
				STRIPE)) or 1
		first = first or over and #list + 1 or nil
		for j = 0, m - 1 do
			local p, q = rings[i], rings[i + 1]
			if m > 1 then
				p, q = at(rings[i], rings[i + 1], j / m), at(rings[i], rings[i + 1], (j + 1) / m)
			end
			local c = over and (j % 2 == 1 and dark or warn) or col
			for k = 1, SIDES do
				local k2 = k % SIDES + 1
				tri(list, c, p[k], q[k], q[k2])
				tri(list, c, p[k], q[k2], p[k2])
			end
		end
	end
	return first
end

-- [FP_ELEC_RUNS_3D_ROUTE] A flush box's mounting box into list: a cuboid
-- of the install size (framing.lua's E.install_size) about the box's face
-- point p (its layout's), across u by v, install_d in from the face
-- (against its normal n), through rel to the scene; in MOUNT's plastic
local MOUNT = {0.45, 0.55, 0.72}
local function mount(list, rel, p, u, v, n, w, h, dd)
	local c, ps = V(0, 0, 0), {}
	for k, s in ipairs({{-1, -1, 0}, {1, -1, 0}, {1, 1, 0}, {-1, 1, 0},
			{-1, -1, 1}, {1, -1, 1}, {1, 1, 1}, {-1, 1, 1}}) do
		local q = mad(mad(mad(p, u, s[1] * w / 2), v, s[2] * h / 2), n, -s[3] * dd)
		local x, y, z = place.point(rel, q.x, q.y, q.z)
		ps[k] = V(x, y, z)
		c = mad(c, ps[k], 1 / 8)
	end
	for _, f in ipairs({{1, 2, 3, 4}, {5, 6, 7, 8}, {1, 2, 6, 5}, {2, 3, 7, 6}, {3, 4, 8, 7},
			{4, 1, 5, 8}}) do
		local a, b, cc, d = ps[f[1]], ps[f[2]], ps[f[3]], ps[f[4]]
		local nn = norm(sub(mad(mad(mad(a, b, 1), cc, 1), d, 1), mad(c, c, 3)))
		tri(list, MOUNT, {p = a, n = nn}, {p = b, n = nn}, {p = cc, n = nn})
		tri(list, MOUNT, {p = a, n = nn}, {p = cc, n = nn}, {p = d, n = nn})
	end
end

-- Each layout's walls' lines, for a wall route's points; [FP_ELEC_RUNS_3D_GAPS]
-- a hanging one's the span it covers (f.y0, f.y1: the plan's ceiling top
-- less its height, to top), a run wall only for the runs within it (a
-- bulkhead); one hanging its full height (height 0 or at the ceiling: the
-- user, "always an accident") an ordinary wall
-- simplified: a standing wall short of the ceiling one as the others
local function walls_of(d, top)
	local out = {}
	for _, w in ipairs(d.of_type("wall")) do
		local a = d.ents[w.ints.a]
		local f = a and el.wall_line(d.ents, w.id, geom)
		if f then
			local h = w.ints.height
			if w.ints.hang == 1 and h > 0 and h < top then
				f.y0, f.y1 = top - h, top
			end
			local l = a.ints.layout
			out[l] = out[l] or {}
			table.insert(out[l], f)
		end
	end
	return out
end

-- [FP_ELEC_RUNS_3D_ROUTE] Each layout's rooms, counter-clockwise, each
-- edge's wall (the one along it: parallel, its middle within the wall's
-- thickness of the wall's line) and the side its face to the room is on
local function rooms_of(ceil, walls)
	local out = {}
	for l, list in pairs(ceil.rooms) do
		out[l] = {}
		for _, r in ipairs(list) do
			local pts = {}
			for i, p in ipairs(r.pts) do
				pts[i] = p
			end
			if not geom.is_ccw(pts) then
				for i = 1, #pts / 2 do
					pts[i], pts[#pts + 1 - i] = pts[#pts + 1 - i], pts[i]
				end
			end
			local edges = {}
			for i, p in ipairs(pts) do
				local q = pts[i % #pts + 1]
				local n = geom.len(q[1] - p[1], q[2] - p[2])
				local ex, ez = (q[1] - p[1]) / math.max(n, 1), (q[2] - p[2]) / math.max(n, 1)
				local mx, mz, bd = (p[1] + q[1]) / 2, (p[2] + q[2]) / 2, nil
				for _, f in ipairs(n > 0 and walls[l] or {}) do
					local t = (mx - f.ax) * f.ux + (mz - f.az) * f.uz
					local dd = math.abs((mx - f.ax) * -f.uz + (mz - f.az) * f.ux)
					if math.abs(f.ux * ez - f.uz * ex) < 0.02 and t >= 0 and t <= f.len and
							dd <= f.lo + f.ro + 10 and not (bd and dd >= bd) then
						bd = dd
						edges[i] = {f = f, s = f.ux * ex + f.uz * ez > 0 and 1 or -1, ex = ex, ez = ez}
					end
				end
			end
			table.insert(out[l], {id = r.id, pts = pts, edges = edges,
				area = math.abs(geom.area(pts))})
		end
	end
	return out
end

-- [FP_ELEC_RUNS_3D_GAPS] The rooms (rooms_of's) and walls a wall route at
-- height y goes by: without the hanging walls it is not within, each such
-- set made once (cache)
local function rooms_at(cache, ceil, walls, y)
	local key, sub = {}, {}
	for l, list in pairs(walls) do
		sub[l] = {}
		for _, f in ipairs(list) do
			if f.y0 and (y < f.y0 or y > f.y1) then
				key[#key + 1] = f.wall.id
			else
				table.insert(sub[l], f)
			end
		end
	end
	table.sort(key)
	key = table.concat(key, ",")
	cache[key] = cache[key] or {rooms_of(ceil, sub), sub}
	return cache[key][1], cache[key][2]
end

-- The smallest room a point is in
local function room_at(rooms, x, z)
	local best
	for _, R in ipairs(rooms) do
		if (not best or R.area < best.area) and geom.point_in_polygon(x, z, R.pts) then
			best = R
		end
	end
	return best
end

-- A room's outline a route goes round: each walled edge moved onto its
-- wall's face, then into the cavity (a quarter of the thickness) or r out
-- of the face; [FP_ELEC_RUNS_3D_GAPS] an edge with no wall (a gap) in
-- line with a walled one next to it as far in as that (straight on past
-- it), else on the room's edge; Q[i] where edge i starts
local function outline(R, cavity, r)
	local k = cavity and "c" or "s"
	if not R[k] then
		local offs, pts, n = {}, R.pts, #R.pts
		for i, p in ipairs(pts) do
			local ed = R.edges[i]
			local f = ed and ed.f
			offs[i] = f and (f.ax - p[1]) * -ed.ez + (f.az - p[2]) * ed.ex +
					(ed.s > 0 and f.lo or f.ro) + (cavity and -(f.lo + f.ro) / 4 or r)
		end
		for i = 1, n do
			local dx, dz = pts[i % n + 1][1] - pts[i][1], pts[i % n + 1][2] - pts[i][2]
			for _, j in ipairs(offs[i] and {} or {(i - 2) % n + 1, i % n + 1}) do
				local ed = R.edges[j]
				if ed and not offs[i] and math.abs(dx * ed.ez - dz * ed.ex) < 0.02 * geom.len(dx, dz) then
					offs[i] = offs[j]
				end
			end
		end
		for i = 1, n do
			offs[i] = offs[i] or 0
		end
		R[k] = geom.inset(R.pts, offs)
	end
	return R[k]
end

-- The nearest point on Q's walled edges: edge, along it 0..1, x, z, distance
local function project(R, Q, x, z)
	local bi, bt, bx, bz, bd
	for i = 1, #Q do
		if R.edges[i] then
			local p, q = Q[i], Q[i % #Q + 1]
			local px, pz, t, dd = geom.nearest_on_segment(x, z, p[1], p[2], q[1], q[2])
			if not bd or dd < bd then
				bi, bt, bx, bz, bd = i, t, px, pz, dd
			end
		end
	end
	return bi, bt, bx, bz, bd
end

-- The corners from edge i at t to edge j at u (i ~= j) one way round Q
-- (dir 1 forward, -1 back), each {x, z, e = the edge after it}, and the
-- length; [FP_ELEC_RUNS_3D_GAPS] an edge with no wall (a gap) crossed
-- straight, its length counted twice (no wall to run in)
local function way(R, Q, i, t, j, u, dir)
	local n, cs = #Q, {}
	local function el_(k)
		local p, q = Q[k], Q[k % n + 1]
		return geom.len(q[1] - p[1], q[2] - p[2])
	end
	local len = el_(i) * (dir > 0 and 1 - t or t)
	local k = i
	while k ~= j do
		local v = dir > 0 and k % n + 1 or k
		k = dir > 0 and v or (k - 2) % n + 1
		cs[#cs + 1] = {Q[v][1], Q[v][2], e = k}
		len = len + (k ~= j and el_(k) * (R.edges[k] and 1 or 2) or
				el_(k) * (dir > 0 and u or 1 - u))
	end
	return cs, len
end

-- The nearest point on a polygon's outline
local function on_polygon(pts, x, z)
	local bx, bz, bd
	for i = 1, #pts do
		local q = pts[i % #pts + 1]
		local px, pz, _, dd = geom.nearest_on_segment(x, z, pts[i][1], pts[i][2], q[1], q[2])
		if not bd or dd < bd then
			bx, bz, bd = px, pz, dd
		end
	end
	return bx, bz, bd
end

-- The room whose outline is nearest a point (for one in none: a box on an
-- outside face)
local function room_near(rooms, x, z)
	local best, bd
	for _, R in ipairs(rooms) do
		local _, _, dd = on_polygon(R.pts, x, z)
		if not bd or dd < bd then
			best, bd = R, dd
		end
	end
	return best
end

-- [FP_ELEC_RUNS_3D_ROUTE] A wall route's plan points, {x, z, k} (k the
-- stretch after the point, a wall's face at the route's height, for the
-- lanes; nil across a room or a wall), from plan ({x, z, at}: at an end's
-- point 50 mm out of its face): each point on its room's outline at the
-- route's depth (a handle off the walls is for the 2D view only), its room
-- the last point's unless it is in another one and over NEAR from the
-- last one's walls (a point in none: the last one's, or the nearest);
-- consecutive points the shorter way round their room through its
-- corners. Into another room: round the last one's walls to the point
-- nearest the new one's outline, across the wall there, round the new
-- one's walls. offs gets the handles' distances out of their faces.
-- simplified: a crossing
-- where the rooms are nearest, not at a door; with no room with walls a
-- point onto its nearest wall's face (on the side it is on), on from there
-- straight
local NEAR = 300
local function wall_path(plan, rooms, walls, cavity, r, y, offs)
	local out, last = {}, nil
	-- ([FP_ELEC_RUNS_3D_SPACE] a face's, whatever the height: place_wall
	-- keeps the tubes on it apart)
	local function key(f, s)
		return string.format("w%d:%d%s", f.wall.id, s, cavity and "c" or "s")
	end
	-- (a point onto R's outline, nil with no walls)
	local function on(R, x, z)
		local i, t, px, pz = project(R, outline(R, cavity, r), x, z)
		local e = i and R.edges[i]
		return e and {px, pz, k = key(e.f, e.s), f = e.f, s = e.s, R = R, i = i, t = t}
	end
	-- (the corners from p to q round their room the shorter way put out;
	-- one before a gap with no stretch key)
	local function walk(p, q)
		if p.i == q.i then
			return
		end
		local R = p.R
		local Q = outline(R, cavity, r)
		local fw, lf = way(R, Q, p.i, p.t, q.i, q.t, 1)
		local bw, lb = way(R, Q, p.i, p.t, q.i, q.t, -1)
		for _, c in ipairs(lf <= lb and fw or bw) do
			local e = R.edges[c.e]
			out[#out + 1] = {c[1], c[2], k = e and key(e.f, e.s), f = e and e.f, s = e and e.s,
				gap = not e}
		end
	end
	for n, p in ipairs(plan) do
		local x, z = p[1], p[2]
		local R = last
		if p.at then
			R = room_at(rooms, p.at[1], p.at[2]) or room_near(rooms, p.at[1], p.at[2])
		elseif not R or not geom.point_in_polygon(x, z, R.pts) and
				(select(5, project(R, outline(R, cavity, r), x, z)) or NEAR + 1) > NEAR then
			R = room_at(rooms, x, z) or R or room_near(rooms, x, z)
		end
		local q = R and on(R, x, z)
		if not q then
			-- (no room with walls: the nearest wall's face)
			local f, bd, t
			for _, w in ipairs(walls) do
				local _, _, tt, dd = geom.nearest_on_segment(x, z, w.ax, w.az,
						w.ax + w.ux * w.len, w.az + w.uz * w.len)
				if not bd or dd < bd then
					f, bd, t = w, dd, tt * w.len
				end
			end
			q = {x, z}
			if f then
				local s = (x - f.ax) * -f.uz + (z - f.az) * f.ux >= (f.lo - f.ro) / 2 and 1 or -1
				q[1], q[2] = on_wall(f, t, s, cavity, r)
				q.k, q.f, q.s = key(f, s), f, s
			end
		end
		if q.f and not p.at then
			offs[#offs + 1] = {cavity and -(q.f.lo + q.f.ro) / 4 or r, q.f.lo + q.f.ro}
		end
		local prev = out[#out]
		if n == 1 and geom.len(q[1] - x, q[2] - z) > 1 then
			out[#out + 1] = {x, z}
		elseif prev and prev.R and q.R == prev.R then
			walk(prev, q)
		elseif prev and prev.R and q.R then
			-- (the crossing: the last room's outline point nearest the new
			-- room's outline, by the last room's point nearest q or by prev,
			-- the one with the shorter way from prev to q as the crow flies)
			local c, cd
			for _, s0 in ipairs({on(prev.R, q[1], q[2]), prev}) do
				local tx, tz = on_polygon(q.R.pts, s0[1], s0[2])
				local c1 = on(prev.R, tx, tz)
				local d1 = geom.len(c1[1] - prev[1], c1[2] - prev[2]) +
						geom.len(q[1] - c1[1], q[2] - c1[2])
				if not cd or d1 < cd - 1 then
					c, cd = c1, d1
				end
			end
			local e = on(q.R, c[1], c[2])
			walk(prev, c)
			c.k = nil
			out[#out + 1] = c
			out[#out + 1] = e
			walk(e, q)
		elseif prev then
			prev.k = nil
		end
		out[#out + 1] = q
		last = q.R or last
		if n == #plan and geom.len(q[1] - x, q[2] - z) > 1 then
			q.k = nil
			out[#out + 1] = {x, z}
		end
	end
	return out
end

-- Points where a line turns back on itself, or repeats one, taken out,
-- again till none (a stretch's key kept on the point before): an
-- out-and-back spur (a handle off the walls put onto one, a drop then a
-- rise) is no route, and a reversal has no bend to round. [FP_ELEC_RUNS_3D_SPACE]
-- flat: a point in a straight line taken out too (as much room either
-- side of it)
local function straighten(l, xyz, flat)
	local i = 2
	while i < #l do
		local ax, ay, az = xyz(l[i - 1])
		local bx, by, bz = xyz(l[i])
		local cx, cy, cz = xyz(l[i + 1])
		local u, v = V(bx - ax, by - ay, bz - az), V(cx - bx, cy - by, cz - bz)
		local lu, lv = len3(u), len3(v)
		if lu < 0.5 or lv >= 0.5 and (dot(u, v) < -0.999 * lu * lv or flat and
				dot(u, v) > 0.99999 * lu * lv and not l[i - 1].over == not l[i].over) then
			if lu < 0.5 then
				l[i - 1].k, l[i - 1].gap = l[i].k, l[i].gap
			end
			-- ([FP_ELEC_RUNS_3D_SPACE] a piece with no room stays one)
			l[i - 1].over = l[i - 1].over or l[i].over
			table.remove(l, i)
			i = math.max(2, i - 1)
		else
			i = i + 1
		end
	end
	return l
end
local function plan_xyz(p)
	return p[1], p.y or 0, p[2]
end

-- [FP_ELEC_RUNS_3D_ROUTE] What a wall route goes round, by layout, each
-- {x, z on its wall's line, ux, uz its direction, hw its half width, y0,
-- y1}: the wall items of every layout (windows, doors, ...: across the
-- wall), the boxes (box: id; nx, nz: the face they are on;
-- [FP_ELEC_RUNS_3D_SPACE] a flush one's c0, c1: its install depth across
-- its wall, left of its line positive; surface); [FP_ELEC_RUNS_3D_STEPS]
-- an opening's width in the cavity (ext's) its rough opening's (cw half
-- of it: framing.lua's, its frame and install gap; the trims are on the
-- faces)
local function items_of(d, ceil)
	local out, seen = {}, {}
	local function put(l, t)
		out[l] = out[l] or {}
		table.insert(out[l], t)
	end
	local function inst(id, it)
		local e = it.hosted and not seen[id] and d.ents[id]
		local f = e and el.wall_line(d.ents, e.ints.host, geom)
		local a = f and d.ents[f.wall.ints.a]
		local df = a and d.ents[e.ints.def]
		if df then
			seen[id] = true
			local g = df.ints.kind == E.KIND.opening and 0 or df.ints.install_gap
			put(a.ints.layout, {f.ax + f.ux * it.along, f.az + f.uz * it.along, ux = f.ux,
				uz = f.uz, hw = it.ex / 2, y0 = it.y0, y1 = it.y1, cw = df.ints.w / 2 + g})
		end
	end
	for id, it in pairs(E.inst_data) do
		inst(id, it)
	end
	for _, ly in ipairs(place.layers) do
		for id, it in pairs(ly.insts) do
			inst(id, it)
		end
	end
	for _, b in ipairs(d.of_type("ebox")) do
		local f = b.ints.wall ~= 0 and el.wall_line(d.ents, b.ints.wall, geom)
		if f then
			local w, h = el.box_size(b)
			local y = el.box_height(d.ents, b, geom, ceil)
			local s = b.ints.side == 0 and 1 or -1
			local face, dd = s > 0 and f.lo or -f.ro, select(3, E.install_size(b))
			local c0, c1 = math.min(face, face - s * dd), math.max(face, face - s * dd)
			put(b.ints.layout, {f.ax + f.ux * b.ints.along, f.az + f.uz * b.ints.along,
				ux = f.ux, uz = f.uz, hw = w / 2, y0 = y - h / 2, y1 = y + h / 2, box = b.id,
				nx = -f.uz * s, nz = f.ux * s, surface = b.ints.surface == 1,
				c0 = c0, c1 = c1, i0 = c0, i1 = c1, f = f, s = s, lay = b.ints.layout})
		end
	end
	return out
end

-- [FP_ELEC_RUNS_3D_STEPS] Item o's half width and heights for a cavity
-- run (cav) or a surface one
-- simplified: an opening's height its frame's (the install gap over it
-- and under a window not counted)
local function ext(o, cav)
	return cav and o.cw or o.hw, o.y0, o.y1
end

-- The items (items_of's, a layout's) in the way of a stretch from p
-- (on wall line f, its face s) L long towards q, between heights ya and
-- yb: each {u0, u1 along the stretch from p, CLEAR off the item, within
-- 0..L, bottom, top}, overlapping ones as one (raw: each its own). An
-- item on a wall in line with f counts (two walls along one room edge);
-- not the run's own boxes (a, b) nor boxes on the other face.
-- [FP_ELEC_RUNS_3D_SPACE] cav (a cavity run's): the flush boxes of both
-- faces, not the surface ones, each with its install depth (c0, c1)
local CLEAR = 50
-- (ends()'s: the zone about a box in radii, an end's depth in its box)
local ZONE, IN = 4, 10
local function spans(items, p, q, L, ya, yb, a, b, raw, cav)
	local f, out = p.f, {}
	local tp = (p[1] - f.ax) * f.ux + (p[2] - f.az) * f.uz
	local dir = ((q[1] - p[1]) * f.ux + (q[2] - p[2]) * f.uz) / L
	local nx, nz = -f.uz * p.s, f.ux * p.s
	for _, o in ipairs(items) do
		local hw, y0, y1 = ext(o, cav)
		if o.box ~= a and o.box ~= b and math.abs(o.ux * f.uz - o.uz * f.ux) < 0.02 and
				math.abs((o[1] - f.ax) * -f.uz + (o[2] - f.az) * f.ux) <= (f.lo + f.ro) / 2 and
				(not o.box or cav and not o.surface or not cav and o.nx * nx + o.nz * nz > 0) and
				ya < y1 + CLEAR and yb > y0 - CLEAR then
			local t = (o[1] - f.ax) * f.ux + (o[2] - f.az) * f.uz
			local u0, u1 = (t - hw - CLEAR - tp) * dir, (t + hw + CLEAR - tp) * dir
			u0, u1 = math.max(math.min(u0, u1), 0), math.min(math.max(u0, u1), L)
			if u1 > u0 then
				out[#out + 1] = {u0, u1, y0, y1, cav and o.c0, cav and o.c1}
			end
		end
	end
	table.sort(out, function(x, z) return x[1] < z[1] end)
	if raw then
		return out
	end
	local m = {}
	for _, sp in ipairs(out) do
		local l = m[#m]
		if l and sp[1] <= l[2] then
			l[2], l[3], l[4] = math.max(l[2], sp[2]), math.min(l[3], sp[3]), math.max(l[4], sp[4])
		else
			m[#m + 1] = sp
		end
	end
	return m
end

-- A point u along the stretch p to q (L long), at height y, of p's stretch
local function along(p, q, L, u, y)
	return {p[1] + (q[1] - p[1]) * u / L, p[2] + (q[2] - p[2]) * u / L, y = y, k = p.k,
		f = p.f, s = p.s}
end

-- A box's own leg (from its height h to its end stretch s's height, at
-- its end of the line out: first, or the last) clear of its wall's items:
-- with one in the way, along the stretch at h to CLEAR past it, there up
-- or down (an outlet under a window rises beside it): true then.
-- [FP_ELEC_RUNS_3D_STEPS] Only where the level piece at h to there
-- crosses no item (r off it) nor a tube along the wall (s.o's, GAP off;
-- not of its box): the side towards the stretch first, else the other
-- one; else none (through the item: inside marks it).
-- simplified: not past the end's stretch (a corner first: up there); the
-- other side within its wall's line less its thickness at the end; the
-- tubes in any depth slot
local function leg(out, s, items, h, a, b, first, r, cav)
	local n = #out
	local p, q = out[first and 1 or n], out[first and 2 or n - 1]
	if not (s and q) or math.abs(h - s.H) < 1 then
		return
	end
	-- (the stretch's frame: its face)
	local f = s.p.f
	local pp = {p[1], p[2], f = f, s = s.p.s}
	local L = geom.len(q[1] - p[1], q[2] - p[2])
	local tp = (p[1] - f.ax) * f.ux + (p[2] - f.az) * f.uz
	local dir = L > 1 and ((q[1] - p[1]) * f.ux + (q[2] - p[2]) * f.uz) / L or 1
	local box = first and a or b
	local function try(qq, LL)
		local sp = LL > 1 and spans(items, pp, qq, LL, math.min(h, s.H), math.max(h, s.H), a, b,
				false, cav)[1]
		if not (sp and sp[1] == 0) then
			return nil, true
		end
		for _, x in ipairs(spans(items, pp, qq, LL, h, h, a, b, true, cav)) do
			if x[1] > 0 and x[1] + CLEAR - r < sp[2] and x[3] - r < h and h < x[4] + r then
				return
			end
		end
		local ta, tb = tp, tp + dir * sp[2] * (qq == q and 1 or -1)
		ta, tb = math.min(ta, tb), math.max(ta, tb)
		for _, x in ipairs(s.o) do
			local m = (x.r or r) + r + GAP
			if x.t0 and x.a ~= box and x.b ~= box and x.leg ~= box and x.t0 < tb and x.t1 > ta and
					(x.v and math.abs(x.v - h) < m or x.leg and h > x.y0 - m and h < x.y1 + m) then
				return
			end
		end
		return along(pp, qq, LL, sp[2], h), along(pp, qq, LL, sp[2], s.H)
	end
	local u1, u2, none = try(q, L)
	if none then
		return
	end
	if not u1 then
		local L2 = (dir > 0 and tp or f.len - tp) - (f.lo + f.ro)
		u1, u2 = try({p[1] - (q[1] - p[1]) / L * L2, p[2] - (q[2] - p[2]) / L * L2}, L2)
	end
	if not u1 then
		return
	end
	p.y = h
	if first then
		table.insert(out, 2, u2)
		table.insert(out, 2, u1)
	else
		table.insert(out, n, u1)
		table.insert(out, n, u2)
	end
	return true
end

-- [FP_ELEC_RUNS_3D_SPACE] Whether v is inside one of bad's open intervals
local function blocked(v, bad)
	for _, b in ipairs(bad) do
		if v > b[1] + 0.01 and v < b[2] - 0.01 then
			return true
		end
	end
	return false
end
-- The value nearest want in lo..hi outside bad's intervals (of two as
-- near the lower), nil with none
local function nearest_free(want, lo, hi, bad)
	local best
	local function try(v)
		if v >= lo - 0.01 and v <= hi + 0.01 and not blocked(v, bad) then
			local dv, db = math.abs(v - want), best and math.abs(best - want)
			if not best or dv < db - 0.01 or dv < db + 0.01 and v < best then
				best = v
			end
		end
	end
	try(math.max(lo, math.min(hi, want)))
	for _, b in ipairs(bad) do
		try(b[1])
		try(b[2])
	end
	return best
end
local function copy(t)
	local c = {}
	for i, v in ipairs(t) do
		c[i] = v
	end
	return c
end
-- What the tubes along one stretch (o: a key's, {t0, t1 along it, v its
-- height or place across, r, w its depth}) leave no room for, for one of
-- radius r at depth w over t0..t1: into bad, GAP apart; [FP_ELEC_RUNS_3D_DEPTH]
-- one in another depth slot (their radii apart in depth) none;
-- [FP_ELEC_RUNS_3D_LEGS_CROSS] with own (a run: its boxes a, b) a leg's
-- ({leg its box, y0, y1}: up or down from a box over its width) heights,
-- not one at own's boxes (spread keeps those off its runs)
local function tubes(o, w, t0, t1, r, bad, own)
	for _, x in ipairs(o) do
		local m = x.r + r + GAP
		local dw = x.w and math.abs(x.w - w)
		if dw and dw < x.r + r - 0.01 and x.t0 < t1 - 1 and x.t1 > t0 + 1 then
			if not x.leg then
				local h = math.sqrt(m * m - dw * dw)
				bad[#bad + 1] = {x.v - h, x.v + h}
			elseif own and x.leg ~= own.a and x.leg ~= own.b then
				bad[#bad + 1] = {x.y0 - m, x.y1 + m}
			end
		end
	end
	return bad
end
-- [FP_ELEC_RUNS_3D_DEPTH] A wall cavity's depth slots (D deep; nil: a
-- surface's, one) for a tube of radius r (the user: a tight wall's depth
-- used in full, so that runs can cross): as many of its diameter as fit,
-- three at most; slot L's depth off its middle towards the route's face:
-- one, the middle; two, the back and the front; three, the middle, the
-- back and the front (each touching the cavity's side). The horizontals
-- take them in that order, the vertical pieces at a box (a leg, a riser)
-- the last: the front where there are two or more
local SLOTS = {{0}, {-1, 1}, {0, -1, 1}}
local function layers(D, r)
	return D and math.max(1, math.min(3, math.floor(D / (2 * r) + 0.001))) or 1
end
local function loff(L, D, r)
	local n = layers(D, r)
	return n > 1 and SLOTS[n][L] * (D / 2 - r) or 0
end
-- (a slab's (a floor's or a ceiling's cavity) layers: as many as fit,
-- GAP apart about its middle, the middle first, then either side)
local function slayers(D, r)
	local n = 1
	while D and math.floor((n + 1) / 2) * (2 * r + GAP) + r <= D / 2 + 0.01 do
		n = n + 1
	end
	return n
end
local function sloff(L, r)
	return (L % 2 == 0 and 1 or -1) * math.floor(L / 2) * (2 * r + GAP)
end

-- [FP_ELEC_RUNS_3D_SPACE] The cavity behind face s of wall f (wl its
-- framing, framing.lua's): its extent across the wall (c0, c1: left of
-- the wall's line positive, the same from either face) and its key: a
-- framed core's both faces' (one cavity), an extra framing layer's its
-- own; with no framing half the wall behind the face (GAP off it)
local function cavity_of(f, s, wl)
	local best, bi
	for i, row in ipairs(wl and wl.rows or {}) do
		if not best or s > 0 and row.c1 > best.c1 or s < 0 and row.c0 < best.c0 then
			best, bi = row, i
		end
	end
	if not best then
		local face = s > 0 and f.lo or -f.ro
		local back = face - s * (f.lo + f.ro) / 2
		-- ([FP_ELEC_RUNS_3D_DEPTH] its front slot off the face)
		face = face - s * GAP
		return math.min(face, back), math.max(face, back), "s" .. s
	end
	if not best.plates then
		return best.c0, best.c1, "r" .. bi
	end
	local c0, c1 = math.huge, -math.huge
	for _, row in ipairs(wl.rows) do
		if row.plates then
			c0, c1 = math.min(c0, row.c0), math.max(c1, row.c1)
		end
	end
	return c0, c1, "core"
end

-- [FP_ELEC_RUNS_3D_SPACE] A wall route's heights (the user: one height
-- clear of the boxes along the way, not snaking round each one; a run's
-- height kept round its corners): its path's stretches (each on one
-- face, between its corners) {H, L its cavity's layer, det its detours}
-- at one height, nearest the route's (y), clear of every item and other
-- box on them (CLEAR off; a cavity run: the flush boxes of both faces
-- where their install depth is) and of the tubes already there (occ: a
-- cavity's (cavity_of) or a face's, GAP apart), between the floor and
-- the ceiling ([FP_ELEC_RUNS_3D_GAPS] a hanging wall's span: past it in
-- the overflow colour), in the first layer with room for it on all of
-- them; else
-- each stretch its own, nearest the last one's, in its first layer with
-- room; else at the height clear of the tubes that is across the fewest
-- items, round each of those over or under (the way of the stretch's
-- first detour while it has room), a detour's risers outside the earlier
-- ones', with no room by the ceiling or the floor through the item's
-- clearance, its edge (over where in the item); with no height clear of
-- the tubes, past the floor or the ceiling (over). Its points (rl.pts) at
-- their heights and depths (a cavity's layers about the middle of its
-- depth: out of it over), a box's leg (leg) at each end.
-- simplified: a stretch's height held along all of it; the tubes kept
-- apart where they run along and ([FP_ELEC_RUNS_3D_LEGS_CROSS]) off the
-- legs (a box's width up or down from it), not where they jog (a corner,
-- a detour's risers, kept off the other detours' risers alone: they may
-- cross there); a leg against a later detour not checked; a detour in the first layer; one stretch's way; a box's
-- install depth across its own wall's line (one in line with it the same)
local function place_wall(rl, items, occ, fr)
	local path, r, y, top = rl.path, rl.r, rl.y, rl.top or math.huge
	local its = items[rl.layout] or {}
	local st = {}
	for i = 1, #path - 1 do
		local p, q = path[i], path[i + 1]
		local L = p.k and p.f and geom.len(q[1] - p[1], q[2] - p[2]) or 0
		if L > 1 then
			local f = p.f
			local ta = (p[1] - f.ax) * f.ux + (p[2] - f.az) * f.uz
			local tb = (q[1] - f.ax) * f.ux + (q[2] - f.az) * f.uz
			local s = {p = p, q = q, len = L, ta = ta, dir = tb >= ta and 1 or -1,
				t0 = math.min(ta, tb), t1 = math.max(ta, tb), det = {},
				sp = spans(its, p, q, L, -math.huge, math.huge, rl.a, rl.b, true, rl.cavity)}
			-- (its place across the wall, c (cq at its end: an outline's
			-- corner where two walls in line differ is off the first one's
			-- line), and its depth's middle: the cavity's, or a surface run's
			-- own)
			s.c = (p[1] - f.ax) * -f.uz + (p[2] - f.az) * f.ux
			s.cq = (q[1] - f.ax) * -f.uz + (q[2] - f.az) * f.ux
			local key, c0, c1 = p.k, nil, nil
			if rl.cavity then
				c0, c1, key = cavity_of(f, p.s, fr and fr.walls[f.wall.id])
				key = "w" .. f.wall.id .. ":" .. key
				s.D = c1 - c0
			end
			s.w0 = c0 and (c0 + c1) / 2 or s.c
			-- ([FP_ELEC_RUNS_3D_GAPS] its heights: a hanging wall's within its
			-- span)
			s.lo, s.hi = math.max(r, (f.y0 or -math.huge) + r), math.min(top - r, (f.y1 or math.huge) - r)
			occ[key] = occ[key] or {}
			s.o, s.m = occ[key], layers(s.D, r)
			-- ([FP_ELEC_RUNS_3D_DEPTH] its first slot's depth: a detour's)
			s.w1 = s.w0 + p.s * loff(1, s.D, r)
			p.st = s
			st[#st + 1] = s
		end
	end
	-- ([FP_ELEC_RUNS_3D_LEGS_CROSS] its legs: at box a on the first
	-- stretch, b on the last, each its box, height, along, half width,
	-- depth (line_of's slot) where that stretch is on its box's wall)
	local function leg_at(k, s)
		local t, b = rl.tags[k], E.doc.ents[k == 1 and rl.a or rl.b]
		return s and t.cv and b and s.p.f.wall.id == t.f.wall.id and {box = b.id,
			h = rl.ends[k == 1 and 2 or 5], t = b.ints.along, hw = E.install_size(b) / 2, cw = t.cv}
	end
	local legs = {{leg_at(1, path[1] and path[1].st), path[1] and path[1].st},
		{rl.same and leg_at(2, #path > 1 and path[#path - 1].st), #path > 1 and path[#path - 1].st}}
	-- (what its legs at stretch s would cross, the tubes along it already
	-- there: no height past them (the leg kept off them), into bad)
	local function legbad(s, bad)
		for _, lg in ipairs(legs) do
			local e = lg[2] == s and lg[1]
			for _, x in ipairs(e and s.o or {}) do
				local m = x.r + r + GAP
				if x.v and not x.leg and x.a ~= e.box and x.b ~= e.box and
						math.abs(x.w - e.cw) < x.r + r - 0.01 and x.t0 < e.t + e.hw and x.t1 > e.t - e.hw then
					if e.h < x.v - m then
						bad[#bad + 1] = {x.v - m, math.huge}
					elseif e.h > x.v + m then
						bad[#bad + 1] = {-math.huge, x.v + m}
					end
				end
			end
		end
		return bad
	end
	-- (what stretch s's items leave no room for at depth w, into bad, each
	-- its item's index k: a box's where its install depth is)
	local function sbad(s, w, bad)
		for k, x in ipairs(s.sp) do
			if not x[5] or w - r < x[6] and w + r > x[5] then
				bad[#bad + 1] = {x[3] - CLEAR - r, x[4] + CLEAR + r, k = k}
			end
		end
		return bad
	end
	-- (round item x, a merged span of s's: its riser at u moved out (way)
	-- past the risers there)
	local function detour(s, x)
		local function t(u)
			return s.ta + s.dir * u
		end
		local t0, t1 = math.min(t(x[1]), t(x[2])), math.max(t(x[1]), t(x[2]))
		local tb = tubes(s.o, s.w1, t0, t1, r, {})
		local bad = copy(tb)
		bad[#bad + 1] = {x[3] - CLEAR - r, x[4] + CLEAR + r}
		local up = nearest_free(x[4] + CLEAR + r, x[4] + CLEAR + r, s.hi, bad)
		local dn = nearest_free(x[3] - CLEAR - r, s.lo, x[3] - CLEAR - r, bad)
		local hd = s.way == 1 and up or s.way == -1 and dn or
				up and dn and (up - s.H <= s.H - dn and up or dn) or up or dn
		local ov = false
		if hd then
			s.way = hd == up and 1 or -1
		elseif s.hi - x[4] > x[3] - s.lo then
			hd = nearest_free(s.hi, -math.huge, s.hi, tb)
			ov = hd - r < x[4] - 0.5
		else
			hd = nearest_free(s.lo, s.lo, math.huge, tb)
			ov = hd + r > x[3] + 0.5
		end
		local function nest(u, way)
			for _ = 1, 20 do
				local moved = false
				for _, z in ipairs(s.o) do
					local zu = (z.t or 0) * s.dir - s.ta * s.dir
					if z.rise and math.abs(zu - u) < z.r + r + GAP - 0.01 and
							math.min(z.y0, z.y1) < math.max(s.H, hd) and
							math.max(z.y0, z.y1) > math.min(s.H, hd) then
						u, moved = zu + way * (z.r + r + GAP), true
					end
				end
				if not moved then
					break
				end
			end
			return math.max(0, math.min(s.len, u))
		end
		local u0, u1 = nest(x[1], -1), nest(x[2], 1)
		s.o[#s.o + 1] = {rise = true, t = t(u0), y0 = s.H, y1 = hd, r = r}
		s.o[#s.o + 1] = {rise = true, t = t(u1), y0 = s.H, y1 = hd, r = r}
		s.o[#s.o + 1] = {t0 = math.min(t(u0), t(u1)), t1 = math.max(t(u0), t(u1)), v = hd,
			r = r, w = s.w1, a = rl.a, b = rl.b}
		s.det[#s.det + 1] = {u0, u1, hd, ov}
	end
	-- (one height for all, in the first layer with room on all of them)
	local H, HL = nil, 1
	local m, lo, hi = math.huge, r, top - r
	for _, s in ipairs(st) do
		m, lo, hi = math.min(m, s.m), math.max(lo, s.lo), math.min(hi, s.hi)
	end
	for L = 1, #st > 0 and m or 0 do
		local all = {}
		for _, s in ipairs(st) do
			local w = s.w0 + s.p.s * loff(L, s.D, r)
			legbad(s, tubes(s.o, w, s.t0, s.t1, r, sbad(s, w, all), rl))
		end
		H = nearest_free(y, lo, hi, all)
		if H then
			HL = L
			break
		end
	end
	local want = y
	for _, s in ipairs(st) do
		s.H, s.L = H, HL
		-- ([FP_ELEC_RUNS_3D_LEGS_CROSS] clear of the legs, else across them:
		-- crossings marks it where it has no room)
		for pass = 1, H and 0 or 2 do
			for L = 1, s.H and 0 or s.m do
				local w = s.w0 + s.p.s * loff(L, s.D, r)
				local bad = sbad(s, w, {})
				if pass == 1 then
					legbad(s, tubes(s.o, w, s.t0, s.t1, r, bad, rl))
				else
					tubes(s.o, w, s.t0, s.t1, r, bad)
				end
				s.H = nearest_free(want, s.lo, s.hi, bad)
				if s.H then
					s.L = L
					break
				end
			end
		end
		if not s.H then
			s.L = 1
			local bad = sbad(s, s.w1, {})
			local tb, bn = tubes(s.o, s.w1, s.t0, s.t1, r, {}), nil
			local cs = {want}
			for _, l in ipairs({bad, tb}) do
				for _, b in ipairs(l) do
					cs[#cs + 1] = b[1]
					cs[#cs + 1] = b[2]
				end
			end
			for _, v in ipairs(cs) do
				v = math.max(s.lo, math.min(s.hi, v))
				if not blocked(v, tb) then
					local n = 0
					for _, b in ipairs(bad) do
						n = n + (blocked(v, {b}) and 1 or 0)
					end
					if not s.H or n < bn or n == bn and math.abs(v - want) < math.abs(s.H - want) then
						s.H, bn = v, n
					end
				end
			end
			if not s.H then
				s.H, s.over = nearest_free(want, -math.huge, math.huge, tb), true
			end
			-- (the items across it, overlapping ones as one)
			local ms = {}
			for _, b in ipairs(bad) do
				local x = s.sp[b.k]
				if blocked(s.H, {b}) then
					local l = ms[#ms]
					if l and x[1] <= l[2] then
						l[2], l[3], l[4] = math.max(l[2], x[2]), math.min(l[3], x[3]), math.max(l[4], x[4])
					else
						ms[#ms + 1] = {x[1], x[2], x[3], x[4]}
					end
				end
			end
			for _, x in ipairs(ms) do
				detour(s, x)
			end
		end
		s.o[#s.o + 1] = {t0 = s.t0, t1 = s.t1, v = s.H, r = r,
			w = s.w0 + s.p.s * loff(s.L, s.D, r), a = rl.a, b = rl.b}
		want = s.H
	end
	-- ([FP_ELEC_RUNS_3D_LEGS_CROSS] its legs for the runs after it)
	for _, lg in ipairs(legs) do
		local e, s = lg[1], lg[2]
		if e and math.abs(e.h - s.H) >= 1 then
			s.o[#s.o + 1] = {leg = e.box, t0 = e.t - e.hw, t1 = e.t + e.hw, y0 = math.min(e.h, s.H),
				y1 = math.max(e.h, s.H), r = r, w = e.cw}
		end
	end
	local out, last = {}, st[1]
	for i, p in ipairs(path) do
		local s = p.st
		if s then
			local f, o = p.f, p.s * loff(s.L, s.D, r)
			s.over = s.over or s.D and math.abs(o) + r > s.D / 2 + 0.5 or
					s.H < s.lo - 0.5 or s.H > s.hi + 0.5
			-- (across the wall from its place to its depth)
			local function pt(u, h, ov)
				local k = s.w0 + o - s.c - (s.cq - s.c) * u / s.len
				out[#out + 1] = {p[1] + (s.q[1] - p[1]) * u / s.len - f.uz * k,
					p[2] + (s.q[2] - p[2]) * u / s.len + f.ux * k, y = h, over = ov, f = f, s = p.s}
			end
			pt(0, s.H, s.over)
			-- ([FP_ELEC_RUNS_3D_DEPTH] the corner from the last stretch where
			-- their lines meet: each its own depth, the jog there upright)
			local a, b = out[#out - 1], out[#out]
			if i > 1 and path[i - 1].st and a.f ~= b.f then
				local A = out[#out - 2]
				local ax, az, bx, bz = a[1] - A[1], a[2] - A[2], s.q[1] - p[1], s.q[2] - p[2]
				local den = ax * bz - az * bx
				local k = math.abs(den) > 1e-6 * geom.len(ax, az) * s.len and
						((b[1] - a[1]) * bz - (b[2] - a[2]) * bx) / den
				if k and math.abs(k) * geom.len(ax, az) < 2 * (f.lo + f.ro) then
					a[1], a[2] = a[1] + ax * k, a[2] + az * k
					b[1], b[2] = a[1], a[2]
				end
			end
			for _, dt in ipairs(s.det) do
				pt(dt[1], s.H, s.over)
				pt(dt[1], dt[3], dt[4] or s.over)
				pt(dt[2], dt[3], s.over)
				pt(dt[2], s.H, s.over)
			end
			pt(s.len, s.H, false)
			last = s
		elseif not (i > 1 and path[i - 1].st) then
			out[#out + 1] = {p[1], p[2], y = last and last.H or y, f = p.f, s = p.s}
		end
		-- ([FP_ELEC_RUNS_3D_GAPS] a gap crossed straight: no install space)
		if p.gap and not s and i < #path then
			out[#out].over = out[#out].over or GAP_OVER
		end
	end
	-- (each leg's top tagged with its box (lt): line_of's leg)
	for k, lg in ipairs(legs) do
		local s, first = lg[2], k == 1
		local h = rl.ends[first and 2 or 5]
		if (first or rl.same) and s and math.abs(h - s.H) >= 1 then
			local beside = leg(out, s, its, h, rl.a, rl.b, first, r, rl.cavity)
			out[first and (beside and 3 or 1) or #out - (beside and 2 or 0)].lt = first and rl.a or rl.b
		end
	end
	rl.pts, rl.e1 = out, path[1] and path[1].st
	rl.e2 = rl.same and #path > 1 and path[#path - 1].st
end

-- [FP_ELEC_RUNS_3D_SPACE] The legs at a wall box side by side (the user:
-- to see each run; one leg for all of them looks like one run): the wall
-- runs leaving a box (place_wall's rl.e1, e2: their end stretches) from
-- its height for their own, each leg at its own place along the wall,
-- its diameter and GAP from the next, the lot about the box; of those
-- going the same way the one going farthest up or down behind the others
-- (no leg across another's run)
-- simplified: the legs' own pieces at the box's height not kept off the
-- other tubes there
local function spread(made)
	local at = {}
	for _, rl in ipairs(made) do
		for k, e in ipairs({rl.e1 or false, rl.e2 or false}) do
			local pts, first = rl.pts, k == 1
			local p, q = pts[first and 1 or #pts], pts[first and 2 or #pts - 1]
			local h = rl.ends[first and 2 or 5]
			if e and q and math.abs(p.y - h) >= 1 then
				local f = e.p.f
				local id = first and rl.a or rl.b
				at[id] = at[id] or {}
				table.insert(at[id], {rl = rl, first = first, f = f, h = h,
					dir = (q[1] - p[1]) * f.ux + (q[2] - p[2]) * f.uz >= 0 and 1 or -1,
					far = math.abs(p.y - h)})
			end
		end
	end
	for _, l in pairs(at) do
		table.sort(l, function(x, y)
			if x.dir ~= y.dir then
				return x.dir < y.dir
			end
			local a, b = -x.dir * x.far, -y.dir * y.far
			return a < b or a == b and x.rl.id < y.rl.id
		end)
		local c = GAP / 2
		for _, x in ipairs(l) do
			c = c - x.rl.r - GAP / 2
		end
		for _, x in ipairs(#l > 1 and l or {}) do
			local o, pts = c + x.rl.r, x.rl.pts
			c = c + 2 * x.rl.r + GAP
			local i = x.first and 1 or #pts
			local p = pts[i]
			pts[i] = {p[1] + x.f.ux * o, p[2] + x.f.uz * o, y = p.y, over = x.first and p.over,
				f = p.f, s = p.s, lt = p.lt}
			table.insert(pts, x.first and 1 or #pts + 1, {pts[i][1], pts[i][2], y = x.h, f = p.f,
				s = p.s})
		end
	end
end

-- A slab route's stretch from a to b in layout l: by its room (the one
-- 1 mm across from its middle first: a stretch on a wall's line is in
-- that one) and its direction (5 degree steps); [FP_ELEC_RUNS_3D_SPACE]
-- the normal across it and the room (place_slab keeps the tubes on it
-- apart, by their real heights)
local function slab_key(rooms, a, b, l)
	local dx, dz = b[1] - a[1], b[2] - a[2]
	if geom.len(dx, dz) < 1 then
		return nil
	end
	local ab = math.floor((math.atan2(dz, dx) % math.pi) / (math.pi / 36) + 0.5) % 36
	local nx, nz = -math.sin(ab * math.pi / 36), math.cos(ab * math.pi / 36)
	local mx, mz = (a[1] + b[1]) / 2, (a[2] + b[2]) / 2
	local R = room_at(rooms, mx + nx, mz + nz) or room_at(rooms, mx - nx, mz - nz) or
			room_at(rooms, mx, mz)
	return string.format("s%d:%s:%d", l, R and R.id or "-", ab), nx, nz, R
end

-- [FP_ELEC_RUNS_3D_SPACE] Where the line from (x, z) along (nx, nz)
-- crosses room R's outline: the nearest crossing back and ahead (no room:
-- none, huge); (x, z) on the outline: 0 on the side out of the room
local function across(R, x, z, nx, nz)
	local lo, hi = -math.huge, math.huge
	local pts = R and R.pts or {}
	for i, p in ipairs(pts) do
		local q = pts[i % #pts + 1]
		local ex, ez = q[1] - p[1], q[2] - p[2]
		local den = nx * ez - nz * ex
		if math.abs(den) > 1e-9 then
			local wx, wz = p[1] - x, p[2] - z
			local v, w = (wx * ez - wz * ex) / den, (wx * nz - wz * nx) / den
			if w >= 0 and w <= 1 then
				if math.abs(v) < 0.5 then
					if geom.point_in_polygon(x + nx, z + nz, pts) then
						lo = math.max(lo, 0)
					else
						hi = math.min(hi, 0)
					end
				elseif v < 0 then
					lo = math.max(lo, v)
				else
					hi = math.min(hi, v)
				end
			end
		end
	end
	return lo, hi
end

-- [FP_ELEC_RUNS_3D_SPACE] A floor's or a ceiling's route: each stretch
-- (slab_key's) at the place across nearest its own clear of the tubes
-- there (GAP apart) within its room's outline, in the first layer of the
-- cavity (el.CRAWL_MM, ATTIC_MM deep; on the ceiling's surface one) with
-- room; else at the nearest clear place past the outline (over). Its
-- points (rl.pts).
-- simplified: a jog where two stretches meet; the room's outline its
-- walls' lines, not their faces, across the stretch's middle; the tubes
-- of one room and direction kept apart, a crossing one not
local function place_slab(rl, occ)
	local path, r, out = rl.path, rl.r, {}
	local D = rl.route == 1 and el.CRAWL_MM or rl.route == 2 and el.ATTIC_MM or nil
	for i = 1, #path - 1 do
		local p, q = path[i], path[i + 1]
		if p.k then
			local nx, nz = p.nx, p.nz
			local mx, mz = (p[1] + q[1]) / 2, (p[2] + q[2]) / 2
			local want = mx * nx + mz * nz
			local ta, tb = p[1] * nz - p[2] * nx, q[1] * nz - q[2] * nx
			local t0, t1 = math.min(ta, tb), math.max(ta, tb)
			local lo, hi = across(p.R, mx, mz, nx, nz)
			occ[p.k] = occ[p.k] or {}
			local o, v, L, over = occ[p.k], nil, 1, false
			for l = 1, slayers(D, r) do
				v = nearest_free(want, want + lo + r, want + hi - r, tubes(o, rl.y + sloff(l, r), t0,
						t1, r, {}))
				if v then
					L = l
					break
				end
			end
			if not v then
				v, over = nearest_free(want, -math.huge, math.huge, tubes(o, rl.y, t0, t1, r, {})),
						true
			end
			local off, k = sloff(L, r), v - want
			o[#o + 1] = {t0 = t0, t1 = t1, v = v, r = r, w = rl.y + off}
			over = over or D and math.abs(off) + r > D / 2 + 0.5 or false
			out[#out + 1] = {p[1] + nx * k, p[2] + nz * k, y = rl.y + off, over = over}
			out[#out + 1] = {q[1] + nx * k, q[2] + nz * k, y = rl.y + off}
		end
	end
	if #out == 0 then
		for i, p in ipairs(path) do
			out[i] = {p[1], p[2], y = rl.y}
		end
	end
	rl.pts = out
end

-- A run's plan in the scene's frame, its stretches' keys on its points
-- (k); its tube r in radius; its points placed by place_wall or
-- place_slab once every run's plan is made, its line made by finish
local function run_line(d, e, walls, rooms, ceil, cur, r, cache)
	local a, b = d.ents[e.ints.a], d.ents[e.ints.b]
	local route = e.ints.route
	local cavity = route <= 2
	local pts, _, _, elev, stack = el.run_path(d.ents, e, geom, ceil)
	local la, lb = d.ents[a.ints.layout], d.ents[b.ints.layout]
	if not (la and lb) then
		return nil
	end
	local ra, rb = place.rel(la.ints, cur), place.rel(lb.ints, cur)
	local ax, az, ha = box_end(d, a, cavity, r, ceil)
	local bx, bz, hb = box_end(d, b, cavity, r, ceil)
	local offs, path, y, top = {}, {}, elev, nil
	if not stack then
		if route == 1 then
			y = -el.CRAWL_MM / 2
		elseif route == 2 then
			y = elev + el.ATTIC_MM / 2
		elseif route == 4 then
			y = elev - r
		end
		-- b's end where the route's height is, in a's frame (a riser: up
		-- or down to it in its own)
		local ex, _, ez = place.point(rb, bx, 0, bz)
		local fx, _, fz = place.unpoint(ra, ex, 0, ez)
		local lrooms = rooms[a.ints.layout] or {}
		if route == 0 or route == 3 then
			-- (each end's point 50 mm into its room from its face)
			local function at(bb, rr)
				local f = bb.ints.wall ~= 0 and el.wall_line(d.ents, bb.ints.wall, geom)
				if not f then
					return nil
				end
				local s = bb.ints.side == 0 and 1 or -1
				local k = (s > 0 and f.lo or f.ro) + 50
				local x, z = f.ax + f.ux * bb.ints.along - f.uz * s * k,
						f.az + f.uz * bb.ints.along + f.ux * s * k
				x, _, z = place.unpoint(ra, place.point(rr, x, 0, z))
				return {x, z}
			end
			local plan = {{ax, az, at = at(a, ra) or {ax, az}}}
			for i = 2, #pts - 1 do
				plan[#plan + 1] = pts[i]
			end
			plan[#plan + 1] = {fx, fz, at = at(b, rb) or {fx, fz}}
			local rs, ws = rooms_at(cache, ceil, walls, y)
			path = straighten(wall_path(plan, rs[a.ints.layout] or {}, ws[a.ints.layout] or {},
					cavity, r, y, offs), plan_xyz)
			top = el.ceiling_at(d.ents, a.ints.layout, ax, az, geom, ceil)
		else
			path[1] = {ax, az}
			for i = 2, #pts - 1 do
				path[i] = {pts[i][1], pts[i][2]}
			end
			path[#path + 1] = {fx, fz}
			for i = 1, #path - 1 do
				path[i].k, path[i].nx, path[i].nz, path[i].R = slab_key(lrooms, path[i],
						path[i + 1], a.ints.layout)
			end
		end
	end
	-- (the ends' own wall points too, for a check; [FP_ELEC_RUNS_3D_VERTICALS]
	-- each end's wall and face, frame and layout, its line's ends' tags;
	-- [FP_ELEC_RUNS_3D_DEPTH] a cavity route's its wall's vertical slot,
	-- cv across it)
	local tags = {}
	for k, bx_ in ipairs({a, b}) do
		local f = bx_.ints.wall ~= 0 and el.wall_line(d.ents, bx_.ints.wall, geom)
		local s = bx_.ints.side == 0 and 1 or -1
		local cv
		if f then
			local _, _, off = on_wall(f, bx_.ints.along, 1, cavity, r)
			offs[#offs + 1] = {off, f.lo + f.ro}
			local wl = cavity and E.framing(bx_.ints.layout).walls[f.wall.id]
			local c0, c1 = cavity_of(f, s, wl)
			cv = cavity and (c0 + c1) / 2 + s * loff(layers(c1 - c0, r), c1 - c0, r) or nil
		end
		tags[k] = {f = f or nil, s = s, rel = k == 1 and ra or rb, lay = bx_.ints.layout, cv = cv,
			box = bx_.id, flush = cv and bx_.ints.surface == 0}
	end
	return {layout = a.ints.layout, r = r, route = route, offs = offs, a = a.id, b = b.id,
		id = e.id, ra = ra, rb = rb, ends = {ax, ha, az, bx, hb, bz}, path = path, y = y,
		top = top, cavity = cavity, same = la == lb, tags = tags}
end

-- [FP_ELEC_RUNS_3D_VERTICALS] A line point's wall's direction in the
-- scene (level, unit), nil off the walls
local function wall_dir(p)
	local f = p.f
	if not f then
		return nil
	end
	local x0, _, z0 = place.point(p.rel, f.ax, 0, f.az)
	local x1, _, z1 = place.point(p.rel, f.ax + f.ux, 0, f.az + f.uz)
	return norm(V(x1 - x0, 0, z1 - z0))
end
local function hlen(p, q)
	return geom.len(q.x - p.x, q.z - p.z)
end
-- (a copy of p moved by m, at height y or its own, its tags kept)
local function moved(p, m, y)
	local q = V(p.x + m.x, y or p.y, p.z + m.z)
	q.over, q.f, q.s, q.rel, q.lay, q.leg = p.over, p.f, p.s, p.rel, p.lay, p.leg
	return q
end

-- A run's line (mm, the scene's) from its placed points (rl.pts), from
-- its a box's end to its b's (rl.line), each point tagged with its wall
-- (f, its face s: none off the walls), frame (rel) and layout (lay).
-- [FP_ELEC_RUNS_3D_VERTICALS] The piece from a box to the line's height a
-- vertical leg: the step to the line's place (a wall cavity's layer, a
-- slab's lane) at the box's height; a slab route's step across its wall
-- at the line's (the leg in the wall). [FP_ELEC_RUNS_3D_DEPTH] A cavity
-- route's leg (the first vertical piece from a wall box, after level ones
-- at its height) in its wall's vertical slot (cv), a step at its top to
-- the line's place; its points tagged leg
local function line_of(rl)
	local line, en, tg = {}, rl.ends, rl.tags
	local function add(t, x, y, z, src)
		local px, py, pz = place.point(t.rel, x, y, z)
		local p = V(px, py, pz)
		p.over, p.f, p.s, p.rel, p.lay, p.lt = src.over, src.f, src.s, t.rel, t.lay, src.lt
		local q = line[#line]
		if not q or len3(sub(p, q)) > 0.5 then
			line[#line + 1] = p
		else
			q.over = p.over
			if not q.f then
				q.f, q.s, q.rel, q.lay = p.f, p.s, p.rel, p.lay
			end
		end
	end
	add(tg[1], en[1], en[2], en[3], tg[1])
	local own = {rel = rl.ra, lay = rl.layout}
	for _, p in ipairs(rl.pts) do
		add(own, p[1], p.y, p[2], p)
	end
	add(tg[2], en[4], en[5], en[6], tg[2])
	local wall = rl.route == 0 or rl.route == 3
	for _, e in ipairs({1, -1}) do
		local k = e > 0 and 1 or #line
		local A, N = line[k], line[k + e]
		if N and math.abs(N.y - A.y) > 1 and hlen(A, N) > 0.5 then
			local m, U = sub(N, A), wall_dir(A)
			m.y = 0
			local b = not wall and U and mad(V(0, 0, 0), U, dot(m, U)) or m
			local ins = {}
			if geom.len(b.x, b.z) > 0.5 then
				ins[#ins + 1] = moved(A, b)
			end
			if geom.len(m.x - b.x, m.z - b.z) > 0.5 then
				ins[#ins + 1] = moved(A, b, N.y)
			end
			for j, p in ipairs(ins) do
				p.over = (e > 0 and A or N).over
				table.insert(line, e > 0 and 1 + j or #line - j + 1, p)
			end
		end
	end
	for k, e in ipairs({1, -1}) do
		local t, i = tg[k], e > 0 and 1 or #line
		local h = line[i].y
		while line[i + e] and math.abs(line[i + e].y - h) < 1 do
			i = i + e
		end
		local p, q = line[i], line[i + e]
		-- (a wall route's: the leg place_wall made for this box (its top
		-- tagged), none where the box is at the line's height: not another
		-- box's leg, a detour's riser or a corner's jog farther on)
		if t.cv and q and hlen(p, q) < 0.5 and not (wall and #rl.path > 0 and q.lt ~= t.box) then
			local f = t.f
			local x, _, z = place.unpoint(t.rel, p.x, p.y, p.z)
			local dc = t.cv - ((x - f.ax) * -f.uz + (z - f.az) * f.ux)
			local m = sub(V(place.point(t.rel, x - f.uz * dc, 0, z + f.ux * dc)),
					V(place.point(t.rel, x, 0, z)))
			line[i], line[i + e] = moved(p, m), moved(q, m)
			line[i].leg, line[i + e].leg = t.box, t.box
			-- (q kept where the line goes on along the wall from it, not where
			-- it turns back or is near: a slab's lane)
			local n, a = line[i + 2 * e], sub(q, line[i + e])
			local b = n and sub(n, q)
			if b and hlen(q, n) > 4 * rl.r and a.x * b.x + a.z * b.z > -0.5 * hlen(a, V(0, 0, 0)) *
					hlen(b, V(0, 0, 0)) then
				table.insert(line, e > 0 and i + 2 or i - 1, q)
			end
		end
	end
	-- [FP_ELEC_RUNS_3D_STEPS] (flush boxes back to back, the line between
	-- them: under them (over them with no room), each end through its
	-- bottom (top), not through their backs)
	local A, B = tg[1], tg[2]
	if #line == 2 and A.flush and B.flush and A.f.wall.id == B.f.wall.id and A.s ~= B.s then
		local ih = math.max(select(2, E.install_size(E.doc.ents[A.box])),
				select(2, E.install_size(E.doc.ents[B.box])))
		local m = ih / 2 + (ZONE + 2) * rl.r
		local y = math.min(line[1].y, line[2].y) - m
		y = y > rl.r and y or math.max(line[1].y, line[2].y) + m
		table.insert(line, 2, moved(line[2], V(0, 0, 0), y))
		table.insert(line, 2, moved(line[1], V(0, 0, 0), y))
	end
	rl.line = straighten(line, function(p) return p.x, p.y, p.z end, true)
end

-- [FP_ELEC_RUNS_3D_VERTICALS] A vertical's end L[k] moved level by m, the
-- line away from it (dirn) taken along: a level piece along m (its wall)
-- or a long one off the walls (a slab's: its slope slight) stretched; a
-- short one off the walls, or one along m it would overshoot, moved
-- whole, on to the next (to the line's end at most); else (the line's
-- end, a box; a vertical; a wall's corner) a step at that height from the
-- moved place back to it. The vertical's new end
local function push(L, k, dirn, m)
	local mm, e = len3(m), nil
	while true do
		local p, n = L[k], L[k + dirn]
		local dl = n and hlen(p, n) or 0
		local level = n and math.abs(n.y - p.y) < 1 and dl > 0.5
		local free = level and not (p.f and n.f)
		local along = level and math.abs((n.x - p.x) * m.z - (n.z - p.z) * m.x) < 0.035 * dl * mm
		local over = along and (n.x - p.x) * m.x + (n.z - p.z) * m.z > 0 and mm > dl - 0.5
		if along or free then
			p.x, p.z = p.x + m.x, p.z + m.z
			e = e or p
			if along and not over or not along and dl > 10 * mm then
				return e
			end
			k = k + dirn
		else
			local q = moved(p, m)
			q.over = (dirn > 0 and L[k - 1] or p).over
			table.insert(L, dirn > 0 and k or k + 1, q)
			return e or q
		end
	end
end

-- [FP_ELEC_RUNS_3D_VERTICALS] The lines' vertical pieces kept apart (the
-- user: they shared one place too often): in run id order each where it
-- is if clear, else at the nearest place along its wall (off the walls:
-- along its line's next piece, away from it) clear of those before it
-- that it overlaps in height (radii and GAP apart), of its wall's items
-- and other boxes where their install depth reaches it (CLEAR off), of a
-- framed wall's studs and battens in its cavity (in a bay, its whole
-- diameter clear), within its room's face and the openings either side
-- of it; else in an item's clearance; else as if no stud were there (the
-- user: studs may be placed otherwise, the box's framing warning says
-- so); a corner's jog the same along its other wall next; else the
-- nearest place along its wall clear of the other verticals alone, over
-- (WARN). The line follows it (push). Each run's verticals (rl.verts: x,
-- z, y0, y1, over, the least room off a stud: spare).
-- [FP_ELEC_RUNS_3D_STEPS] First between the level pieces either side of
-- it (no out and back), then anywhere; never where a level piece at one
-- of its ends would cross an item (path); with no place, where it is
-- simplified: side by side along the wall, not in the cavity's depth; the
-- steps it makes kept off the items, not the other tubes
local function verticals(made, items, rooms)
	local placed, list = {}, {}
	for _, rl in ipairs(made) do
		rl.verts = {}
		local L = rl.line
		for i = 1, #L - 1 do
			if hlen(L[i], L[i + 1]) < 0.5 and math.abs(L[i + 1].y - L[i].y) > 1 then
				list[#list + 1] = {rl = rl, p = L[i], q = L[i + 1]}
			end
		end
	end
	-- (where vertical p..q of rl may go along src's wall: {U its way in the
	-- scene, t0 where it is, lo, hi, soft, hard, studs: what it is kept off,
	-- ly0, ly1 its heights in its layout})
	local function frame(rl, src, p, q)
		local f, r = src.f, rl.r
		local x, ya, z = place.unpoint(src.rel, p.x, p.y, p.z)
		local _, yb = place.unpoint(src.rel, q.x, q.y, q.z)
		local w = {U = wall_dir(src), src = src, ly0 = math.min(ya, yb), ly1 = math.max(ya, yb),
			t0 = (x - f.ax) * f.ux + (z - f.az) * f.uz, soft = {}, hard = {}, studs = {}, path = {}}
		local c = (x - f.ax) * -f.uz + (z - f.az) * f.ux
		-- (its room's face on its wall, the nearest)
		local bd
		w.lo, w.hi = 0, f.len
		for _, R in ipairs(rooms[src.lay] or {}) do
			local Q = outline(R, rl.cavity, r)
			for j = 1, #Q do
				local ed, a, b = R.edges[j], Q[j], Q[j % #Q + 1]
				local dd = ed and ed.f.wall.id == f.wall.id and
						select(4, geom.nearest_on_segment(x, z, a[1], a[2], b[1], b[2]))
				if dd and not (bd and dd >= bd) then
					local ta = (a[1] - f.ax) * f.ux + (a[2] - f.az) * f.uz
					local tb = (b[1] - f.ax) * f.ux + (b[2] - f.az) * f.uz
					w.lo, w.hi, bd = math.min(ta, tb), math.max(ta, tb), dd
				end
			end
		end
		w.lo, w.hi = w.lo + r, w.hi - r
		local s = src.s or 1
		local nx, nz = -f.uz * s, f.ux * s
		for _, o in ipairs(items[src.lay] or {}) do
			local to = (o[1] - f.ax) * f.ux + (o[2] - f.az) * f.uz
			-- (a cavity's: a flush box where its install depth reaches it,
			-- place_wall's)
			local hw, y0, y1 = ext(o, rl.cavity)
			if o.box ~= rl.a and o.box ~= rl.b and math.abs(o.ux * f.uz - o.uz * f.ux) < 0.02 and
					math.abs((o[1] - f.ax) * -f.uz + (o[2] - f.az) * f.ux) <= (f.lo + f.ro) / 2 and
					(not o.box or rl.cavity and not o.surface and c - r < o.c1 and c + r > o.c0 or
					not rl.cavity and o.nx * nx + o.nz * nz > 0) and
					w.ly0 < y1 + r and w.ly1 > y0 - r then
				-- (an opening not where it is bounds it)
				if not o.box and to + hw < w.t0 then
					w.lo = math.max(w.lo, to + hw + r)
				elseif not o.box and to - hw > w.t0 then
					w.hi = math.min(w.hi, to - hw - r)
				end
				w.soft[#w.soft + 1] = {to - hw - CLEAR, to + hw + CLEAR}
				w.hard[#w.hard + 1] = {to - hw - r, to + hw + r}
				-- ([FP_ELEC_RUNS_3D_STEPS] one at an end's height: no level
				-- piece there across it)
				for _, ye in ipairs({ya, yb}) do
					if ye > y0 - r and ye < y1 + r and math.abs(to - w.t0) > hw then
						w.path[#w.path + 1] = to < w.t0 and {-math.huge, to + hw + r} or
								{to - hw - r, math.huge}
					end
				end
			end
		end
		w.lo, w.hi = math.min(w.lo, w.t0), math.max(w.hi, w.t0)
		local wl = E.framing(src.lay).walls[f.wall.id]
		for j, mb in ipairs(wl and wl.members or {}) do
			if (mb.k == "stud" or mb.k == "batten") and c > mb.c0 - r and c < mb.c1 + r and
					w.ly0 < mb.y1 - 0.5 and w.ly1 > mb.y0 + 0.5 then
				w.studs[#w.studs + 1] = {mb.a0 - r, mb.a1 + r, j = j, m = mb}
			end
		end
		return w
	end
	for _, v in ipairs(list) do
		local rl, p, q, i = v.rl, v.p, v.q, nil
		local r, L = rl.r, rl.line
		for k = 1, #L - 1 do
			i = L[k] == p and L[k + 1] == q and k or i
		end
		if i and hlen(p, q) < 0.5 then
			local y0, y1 = math.min(p.y, q.y), math.max(p.y, q.y)
			-- (along U from t0: where the others leave no room)
			local function vbad(U, t0)
				local vb = {}
				for _, w in ipairs(placed) do
					local R = r + w.r + GAP
					local dx, dz = w.x - p.x, w.z - p.z
					local cc, dd = dx * U.x + dz * U.z, math.abs(dx * U.z - dz * U.x)
					if y0 < w.y1 - 0.5 and y1 > w.y0 + 0.5 and dd < R - 0.01 then
						local h = math.sqrt(R * R - dd * dd)
						vb[#vb + 1] = {t0 + cc - h, t0 + cc + h}
					end
				end
				return vb
			end
			local function all(...)
				local out = {}
				for _, l in ipairs({...}) do
					for _, b in ipairs(l) do
						out[#out + 1] = b
					end
				end
				return out
			end
			-- (its walls: the one it is on, a corner's other one; off the
			-- walls along the piece next to it, away from it, or any)
			local ws = {}
			for _, src in ipairs({p, q}) do
				if src.f and not (ws[1] and ws[1].src.f.wall.id == src.f.wall.id) then
					ws[#ws + 1] = frame(rl, src, p, q)
				end
			end
			if #ws == 0 then
				local U = V(1, 0, 0)
				for _, nb in ipairs({{q, L[i + 2]}, {p, L[i - 1]}}) do
					local a, b = nb[1], nb[2]
					if b and hlen(a, b) > 0.5 then
						U = norm(V(b.x - a.x, 0, b.z - a.z))
						break
					end
				end
				ws[1] = {U = U, t0 = 0, lo = 0, hi = math.huge, soft = {}, hard = {}, studs = {},
					path = {}}
			end
			-- ([FP_ELEC_RUNS_3D_STEPS] along U, the far end of the level piece
			-- along it from end k of the vertical (dirn: the line's way from
			-- it), past steps across the wall; nil with none)
			local function far(U, k, dirn)
				local a, n, j = L[k], L[k + dirn], k + dirn
				while n and math.abs(n.y - a.y) < 1 and hlen(a, n) > 0.5 do
					local dx, dz = n.x - a.x, n.z - a.z
					-- (a step across: on past it)
					if math.abs(dx * U.z - dz * U.x) <= math.abs(dx * U.x + dz * U.z) or
							hlen(a, n) > 400 then
						return (n.x - L[k].x) * U.x + (n.z - L[k].z) * U.z
					end
					a, j = n, j + dirn
					n = L[j]
				end
			end
			local w, t, over
			for _, x in ipairs(ws) do
				local vb = vbad(x.U, x.t0)
				-- (first between the level pieces either side: no out and back)
				local da, db = x.src and far(x.U, i, -1), x.src and far(x.U, i + 1, 1)
				da = da or db and -db * math.huge
				db = db or da and -da * math.huge
				local lo, hi = x.lo, x.hi
				if da and da == da and db == db then
					lo, hi = math.max(lo, x.t0 + math.min(da, db)), math.min(hi, x.t0 + math.max(da, db))
				end
				t = nearest_free(x.t0, lo, hi, all(vb, x.soft, x.studs, x.path)) or
						nearest_free(x.t0, lo, hi, all(vb, x.hard, x.studs, x.path)) or
						nearest_free(x.t0, x.lo, x.hi, all(vb, x.soft, x.studs, x.path)) or
						nearest_free(x.t0, x.lo, x.hi, all(vb, x.hard, x.studs, x.path)) or
						nearest_free(x.t0, x.lo, x.hi, all(vb, x.hard, x.path))
				if t then
					w = x
					break
				end
			end
			-- (else where it is, or the nearest place off the other
			-- verticals with no level piece across an item: no room)
			if not t then
				w, over = ws[1], true
				t = nearest_free(w.t0, w.lo, w.hi, all(vbad(w.U, w.t0), w.path)) or w.t0
			end
			local m = mad(V(0, 0, 0), w.U, t - w.t0)
			local px, pz, e = p.x + m.x, p.z + m.z, p
			if math.abs(t - w.t0) > 0.01 then
				push(L, i + 1, 1, m)
				e = push(L, i, -1, m)
			end
			e.over = e.over or over
			placed[#placed + 1] = {x = px, z = pz, y0 = y0, y1 = y1, r = r}
			-- (the studs it runs inside, the least room off them)
			local spare
			for _, sd in ipairs(w.studs) do
				local mb = sd.m
				spare = math.min(spare or math.huge, math.abs(t - (mb.a0 + mb.a1) / 2) -
						(mb.a1 - mb.a0) / 2 - r)
			end
			rl.verts[#rl.verts + 1] = {px, pz, y0, y1, over, spare}
		end
	end
end

-- [FP_ELEC_RUNS_3D_STEPS] An out and back along a wall at one height (a
-- vertical moved past where its level piece came from, push's step back
-- to it) folded: points past both their neighbours along the wall (a step
-- across it with them) moved back to the nearer one, till none is
local function unfold(L)
	local again = true
	while again do
		again = false
		for i = 2, #L - 1 do
			local a, p, j = L[i - 1], L[i], i
			local U = p.f and wall_dir(p)
			local function on(q)
				return q and q.f and q.f.wall.id == p.f.wall.id and math.abs(q.y - p.y) < 1
			end
			local function t(q)
				return (q.x - p.x) * U.x + (q.z - p.z) * U.z
			end
			if U and on(a) then
				while on(L[j + 1]) and j + 1 < #L and math.abs(t(L[j + 1])) < 0.5 do
					j = j + 1
				end
				local ta, tb = t(a), on(L[j + 1]) and t(L[j + 1])
				if tb and ta * tb > 0 and math.abs(ta) > 0.5 and math.abs(tb) > 0.5 then
					local k = ta < 0 and math.max(ta, tb) or math.min(ta, tb)
					for m = i, j do
						L[m].x, L[m].z = L[m].x + U.x * k, L[m].z + U.z * k
					end
					again = true
					break
				end
			end
		end
	end
end

-- [FP_ELEC_RUNS_3D_VERTICALS] The framing members a tube runs inside
-- along them, for framing.lua to draw see-through (the user: to see the
-- runs there): [FP_ELEC_RUNS_3D_STEPS] of any orientation (studs,
-- plates, headers, sills, battens; joists by a piece off the walls), the
-- tube's middle within its radius of one over 2 of its diameters along
-- the member's length (not across it: a crossing).
-- {[layout] = {[wall id] = {[member index] = member}, joists = {...}}}
local function members_hit(made)
	local hits = {}
	-- (piece A..B (a point: {along, up, across}) in box lim, its long axis
	-- not widened by r: into hits[lay][key][j])
	local function test(A, B, lim, r, lay, key, j, m)
		local long, s0, s1 = 1, 0, 1
		for ax = 2, 3 do
			long = lim[ax][2] - lim[ax][1] > lim[long][2] - lim[long][1] and ax or long
		end
		for ax = 1, 3 do
			local e = ax == long and 0 or r
			local a, dv = A[ax], B[ax] - A[ax]
			if math.abs(dv) < 1e-9 then
				s0 = (a <= lim[ax][1] - e or a >= lim[ax][2] + e) and 2 or s0
			else
				local u0, u1 = (lim[ax][1] - e - a) / dv, (lim[ax][2] + e - a) / dv
				s0, s1 = math.max(s0, math.min(u0, u1)), math.min(s1, math.max(u0, u1))
			end
		end
		if (s1 - s0) * math.abs(B[long] - A[long]) > 4 * r then
			hits[lay] = hits[lay] or {}
			hits[lay][key] = hits[lay][key] or {}
			hits[lay][key][j] = m
		end
	end
	for _, rl in ipairs(made) do
		local L, r = rl.line, rl.r - 0.5
		for i = 1, #L - 1 do
			local p, q = L[i], L[i + 1]
			local lay = p.lay or rl.layout
			local fr = E.framing(lay)
			local x0, y0, z0 = place.unpoint(p.rel or rl.ra, p.x, p.y, p.z)
			local x1, y1, z1 = place.unpoint(q.rel or rl.ra, q.x, q.y, q.z)
			local seen = {}
			for _, pt in ipairs({p, q}) do
				local id = pt.f and pt.f.wall.id
				local wl = id and not seen[id] and fr.walls[id]
				seen[id or 0] = true
				for j, m in ipairs(wl and wl.members or {}) do
					local f = wl.f
					test({(x0 - f.ax) * f.ux + (z0 - f.az) * f.uz, y0, (x0 - f.ax) * f.nx + (z0 - f.az) * f.nz},
						{(x1 - f.ax) * f.ux + (z1 - f.az) * f.uz, y1, (x1 - f.ax) * f.nx + (z1 - f.az) * f.nz},
						{{m.a0, m.a1}, {m.y0, m.y1}, {m.c0, m.c1}}, r, lay, id, j, m)
				end
			end
			for j, m in ipairs(not (p.f or q.f) and fr.joists or {}) do
				test({x0, y0, z0}, {x1, y1, z1}, {{m.x0, m.x1}, {m.y0, m.y1}, {m.z0, m.z1}}, r, lay,
						"joists", j, m)
			end
		end
	end
	return hits
end

-- [FP_ELEC_RUNS_3D_ENDS] Each tube's end in its flush wall box's mounting
-- box through a side (the user: "Favour side termination into boxes
-- instead of back termination. It's usually what flush boxes are best set
-- up for"): where the line leaves the zone about the box (ZONE radii past
-- its install size, in its wall's thickness) its side, top or bottom for
-- a leg up or down, left or right for one along the wall (or round a
-- corner off it: to the last point on the wall); there the line comes forward from its
-- slot to the middle of the box's depth in the cavity, out of the side
-- and its end IN mm in. A side's entries side by side (diameter and GAP
-- apart) in the order they leave, those it has no room for (the
-- outermost) through the next side they are towards, else the other one,
-- else through the back. Each end's side and place in its box (rl.entry)
-- simplified: a box's entries kept off each other only, where the line
-- leaves the zone it goes straight to its entry (a bend)
local function ends(made)
	local d, at = E.doc, {}
	for _, rl in ipairs(made) do
		rl.entry = {}
		for k, e in ipairs({1, -1}) do
			local t = rl.tags[k]
			local b = t.flush and d.ents[t.box]
			local L, r = rl.line, rl.r
			if b then
				local f, s, w, ih, dd = t.f, t.s, E.install_size(b)
				local h, along = rl.ends[k == 1 and 2 or 5], b.ints.along
				local face = s > 0 and f.lo or -f.ro
				local box = {f = f, s = s, rel = t.rel, lay = t.lay, h = h, along = along, face = face,
					w = w, ih = ih, dd = dd}
				-- (a point in the box's frame: along from its middle, depth
				-- from its face, up from its middle)
				local function loc(p)
					local x, y, z = place.unpoint(t.rel, p.x, p.y, p.z)
					return {(x - f.ax) * f.ux + (z - f.az) * f.uz - along,
						(face - ((x - f.ax) * -f.uz + (z - f.az) * f.ux)) * s, y - h}
				end
				-- (the zone: along, in the wall's thickness (a point round a
				-- corner off it outside), up)
				local lim = {{-w / 2 - ZONE * r, w / 2 + ZONE * r}, {-r, f.lo + f.ro + r},
					{-ih / 2 - ZONE * r, ih / 2 + ZONE * r}}
				local function out(q, ax)
					return q[ax] < lim[ax][1] and 1 or q[ax] > lim[ax][2] and 2 or nil
				end
				local j = e > 0 and 1 or #L
				local q = loc(L[j])
				while L[j] and not (out(q, 1) or out(q, 2) or out(q, 3)) do
					j = j + e
					q = L[j] and loc(L[j])
				end
				if L[j] and L[j - e] then
					local pa, u, side, via = loc(L[j - e]), 1, nil, nil
					for ax = 1, 3 do
						local o = out(q, ax)
						if o then
							local v = (lim[ax][o] - pa[ax]) / (q[ax] - pa[ax])
							if v < u then
								u, via = v, ax
								side = ax == 1 and (o == 2 and "right" or "left") or
										(o == 2 and "top" or "bottom")
							end
						end
					end
					local X = {}
					for ax = 1, 3 do
						X[ax] = pa[ax] + (q[ax] - pa[ax]) * u
					end
					-- (off the wall (a corner in the zone): through the side
					-- towards it, to the last point on the wall)
					if via == 2 then
						side = pa[1] >= 0 and "right" or "left"
						X = j - e ~= (e > 0 and 1 or #L) and pa or X
					end
					-- ([FP_ELEC_RUNS_3D_STEPS] out of its top or bottom beside it:
					-- through the side it is beside)
					if via == 3 and math.abs(X[1]) >= w / 2 + r - 0.5 then
						side = X[1] > 0 and "right" or "left"
					end
					at[b.id] = at[b.id] or {box = box}
					table.insert(at[b.id], {rl = rl, k = k, e = e, j = j, X = X, side = side})
				end
			end
		end
	end
	local function glob(bx, src, a, dep, dy)
		local f = bx.f
		local c = bx.face - bx.s * dep
		local x, y, z = place.point(bx.rel, f.ax + f.ux * (bx.along + a) - f.uz * c, bx.h + dy,
				f.az + f.uz * (bx.along + a) + f.ux * c)
		local p = V(x, y, z)
		p.f, p.s, p.rel, p.lay, p.leg, p.over = src.f, src.s, src.rel, src.lay, src.leg, src.over
		return p
	end
	local todo = {}
	for _, list in pairs(at) do
		local bx = list.box
		local wl = E.framing(bx.lay).walls[bx.f.wall.id]
		local c0, c1 = cavity_of(bx.f, bx.s, wl)
		local fd = (bx.face - (bx.s > 0 and c1 or c0)) * bx.s
		-- (by side; those a side has no room for, the outermost, to the next
		-- side they are towards, then the other, then the back)
		local by = {top = {}, bottom = {}, left = {}, right = {}, back = {}}
		for _, x in ipairs(list) do
			table.insert(by[x.side], x)
		end
		local function fit(sd)
			local l, ax = by[sd], (sd == "top" or sd == "bottom") and 1 or 3
			local rm = 0
			for _, x in ipairs(l) do
				rm = math.max(rm, x.rl.r)
			end
			local n = math.floor(((ax == 1 and bx.w or bx.ih) - 2 + GAP) / (2 * rm + GAP))
			table.sort(l, function(a, b)
				return a.X[ax] < b.X[ax] or a.X[ax] == b.X[ax] and a.rl.id < b.rl.id
			end)
			local moved = #l > n
			while #l > n do
				local x = table.remove(l, math.abs(l[1].X[ax]) > math.abs(l[#l].X[ax]) and 1 or #l)
				x.tried = x.tried or {}
				x.tried[sd] = true
				local a, b = "right", "left"
				if ax == 3 then
					a, b = "top", "bottom"
				end
				if x.X[ax] < 0 then
					a, b = b, a
				end
				table.insert(by[not x.tried[a] and a or not x.tried[b] and b or "back"], x)
			end
			for i, x in ipairs(l) do
				x.at = (i - (#l + 1) / 2) * (2 * rm + GAP)
			end
			return moved
		end
		-- (till none moves: each tries a side once, then the back)
		local again = true
		while again do
			again = false
			for _, sd in ipairs({"top", "bottom", "left", "right"}) do
				again = fit(sd) or again
			end
		end
		for sd, l in pairs(by) do
			for _, x in ipairs(l) do
				local r, X = x.rl.r, x.X
				-- (the middle of its depth behind the board)
				local en = bx.dd > 2 * r and math.max(r, math.min(bx.dd - r, (fd + bx.dd) / 2)) or
						bx.dd / 2
				local function cl(v, half)
					return math.max(-half + r + 1, math.min(half - r - 1, v))
				end
				local a, dy, out
				if sd == "top" or sd == "bottom" then
					local sg = sd == "top" and 1 or -1
					a, dy, out = x.at, sg * (bx.ih / 2 - IN), sg * (bx.ih / 2 + r)
				elseif sd == "left" or sd == "right" then
					local sg = sd == "right" and 1 or -1
					a, dy, out = sg * (bx.w / 2 - IN), x.at, sg * (bx.w / 2 + r)
				else
					a, dy = cl(X[1], bx.w / 2), cl(X[3], bx.ih / 2)
				end
				local L = x.rl.line
				local src = L[x.j - x.e]
				local E0 = glob(bx, src, a, sd == "back" and bx.dd - IN or en, dy)
				local E1 = (sd == "top" or sd == "bottom") and glob(bx, src, a, en, out) or
						sd == "back" and glob(bx, src, a, bx.dd + r, dy) or glob(bx, src, out, en, dy)
				local XP = glob(bx, src, X[1], X[2], X[3])
				E0.leg, E1.leg, E0.over, E1.over = nil, nil, false, false
				-- ([FP_ELEC_RUNS_3D_STEPS] from beyond its side: level, or
				-- upright, into it; a corner at its depth)
				local C
				if out and (sd == "left" or sd == "right") and X[1] * out > 0 and
						math.abs(X[1]) > math.abs(out) and math.abs(X[3] - dy) > 0.5 then
					C = glob(bx, src, X[1], en, dy)
				elseif (sd == "top" or sd == "bottom") and X[3] * out > 0 and math.abs(X[3]) > math.abs(out) and
						math.abs(X[1] - a) > 0.5 then
					C = glob(bx, src, a, en, X[3])
				end
				if C then
					C.leg, C.over = nil, false
				end
				XP.over = x.e > 0 and src.over or false
				-- (and the box's frame: its face's middle, along, in)
				local o = glob(bx, src, 0, 0, 0)
				x.rl.entry[x.k] = {sd, a, sd == "back" and bx.dd - IN or en, dy, bx.w, bx.ih, bx.dd, o,
					sub(glob(bx, src, 1, 0, 0), o), sub(glob(bx, src, 0, 1, 0), o)}
				todo[#todo + 1] = {x = x, pts = {E0, E1, C or XP, C and XP or nil}}
			end
		end
	end
	-- (each line's tail first: its head's indices kept)
	table.sort(todo, function(a, b)
		return a.x.e < b.x.e or a.x.e == b.x.e and a.x.rl.id < b.x.rl.id
	end)
	for _, w in ipairs(todo) do
		local x, L = w.x, w.x.rl.line
		local out = {}
		-- (a line with no room between its ends' zones: its head as it is)
		x.rl.tail = x.e < 0 and x.j or x.rl.tail
		if x.e > 0 and x.rl.tail and x.j > x.rl.tail + 1 then
			out, x.rl.entry[x.k] = L, nil
		elseif x.e > 0 then
			for i, p in ipairs(w.pts) do
				out[i] = p
			end
			for i = x.j, #L do
				out[#out + 1] = L[i]
			end
		else
			for i = 1, x.j do
				out[#out + 1] = L[i]
			end
			for i = #w.pts, 1, -1 do
				out[#out + 1] = w.pts[i]
			end
		end
		x.rl.line = out
	end
end

-- Piece i of line L (p to q) with no room (over) on the parts in cut
-- ({from, to}: its fractions), split there; the next piece's index
local function cut_over(L, i, cut)
	local p, q = L[i], L[i + 1]
	local len, u, was = len3(sub(q, p)), 0, p.over
	table.sort(cut, function(x, y) return x[1] < y[1] end)
	for _, c in ipairs(cut) do
		if c[2] > u then
			local k = math.max(c[1], u)
			local function at(w)
				local a = moved(p, V((q.x - p.x) * w, 0, (q.z - p.z) * w), p.y + (q.y - p.y) * w)
				i = i + 1
				table.insert(L, i, a)
				return a
			end
			if k * len < 0.5 and u == 0 then
				p.over = true
			else
				at(k).over = true
			end
			if (1 - c[2]) * len > 0.5 then
				at(c[2]).over = was
			end
			u = c[2]
		end
	end
	return i + 1
end

-- [FP_ELEC_RUNS_3D_DEPTH] The level pieces of the wall routes that a leg
-- of another run (line_of's; not at one of its own boxes: spread's) crosses
-- in its depth (the one slot of a tight wall), with no room there (the
-- user: in a wall that thin no runs can cross): the crossing alone, its
-- radii and GAP either side
-- simplified: the other vertical pieces (a corner's jog, a detour's
-- risers) may cross unmarked
local function crossings(made)
	local vs = {}
	for _, rl in ipairs(made) do
		local L = rl.line
		for i = 1, #L - 1 do
			if L[i].leg and L[i + 1].leg and hlen(L[i], L[i + 1]) < 0.5 then
				vs[#vs + 1] = {rl = rl, p = L[i], y0 = math.min(L[i].y, L[i + 1].y),
					y1 = math.max(L[i].y, L[i + 1].y)}
			end
		end
	end
	for _, rl in ipairs(made) do
		local L, i = rl.line, 1
		while i < #L do
			local p, q = L[i], L[i + 1]
			local len, cut = hlen(p, q), {}
			if (rl.route == 0 or rl.route == 3) and p.f and q.f and not (p.leg or q.leg) and
					len > 0.5 and math.abs(q.y - p.y) < 1 then
				local ux, uz = (q.x - p.x) / len, (q.z - p.z) / len
				for _, v in ipairs(vs) do
					local m = v.rl.r + rl.r
					local dx, dz = v.p.x - p.x, v.p.z - p.z
					local a = dx * ux + dz * uz
					if v.rl ~= rl and v.p.leg ~= rl.a and v.p.leg ~= rl.b and
							math.abs(dx * uz - dz * ux) < m - 0.01 and a > -m and a < len + m and
							p.y > v.y0 - m and p.y < v.y1 + m then
						cut[#cut + 1] = {math.max(0, a - m - GAP) / len, math.min(len, a + m + GAP) / len}
					end
				end
			end
			i = cut_over(L, i, cut)
		end
	end
end

-- [FP_ELEC_RUNS_3D_STEPS] The pieces of the lines inside an item of their
-- wall (an opening's, ext's; another flush box's install size, a cavity
-- run's; a surface box on its face, a surface run's) in the overflow colour
-- (the user's: a piece through a window drawn as if it had room), r - 0.5
-- into it
-- simplified: the items of the wall the piece's start is on
local function inside(made, items)
	for _, rl in ipairs(made) do
		local L, i = rl.line, 1
		while i < #L do
			local p, q, cut = L[i], L[i + 1], {}
			local f = p.f and q.f and p.f.wall.id == q.f.wall.id and p.f
			local r = rl.r - 0.5
			local x0, y0, z0 = place.unpoint(p.rel or rl.ra, p.x, p.y, p.z)
			local x1, y1, z1 = place.unpoint(q.rel or rl.ra, q.x, q.y, q.z)
			local nx, nz = f and -f.uz * (p.s or 1), f and f.ux * (p.s or 1)
			for _, o in ipairs(f and items[p.lay or rl.layout] or {}) do
				local g = o.f or f
				local hw, oy0, oy1 = ext(o, rl.cavity)
				if o.box ~= rl.a and o.box ~= rl.b and math.abs(o.ux * f.uz - o.uz * f.ux) < 0.02 and
						math.abs((o[1] - f.ax) * -f.uz + (o[2] - f.az) * f.ux) <= (f.lo + f.ro) / 2 and
						(not o.box or rl.cavity and not o.surface or
						not rl.cavity and o.surface and o.nx * nx + o.nz * nz > 0) then
					local to = (o[1] - g.ax) * g.ux + (o[2] - g.az) * g.uz
					local A = {(x0 - g.ax) * g.ux + (z0 - g.az) * g.uz, y0,
						(x0 - g.ax) * -g.uz + (z0 - g.az) * g.ux}
					local B = {(x1 - g.ax) * g.ux + (z1 - g.az) * g.uz, y1,
						(x1 - g.ax) * -g.uz + (z1 - g.az) * g.ux}
					local lim = {{to - hw - r, to + hw + r}, {oy0 - r, oy1 + r},
						o.box and rl.cavity and {o.i0 - r, o.i1 + r} or nil}
					local s0, s1 = 0, 1
					for ax = 1, #lim do
						local a, dv = A[ax], B[ax] - A[ax]
						if math.abs(dv) < 1e-9 then
							s0 = (a < lim[ax][1] or a > lim[ax][2]) and 2 or s0
						else
							local u0, u1 = (lim[ax][1] - a) / dv, (lim[ax][2] - a) / dv
							s0, s1 = math.max(s0, math.min(u0, u1)), math.min(s1, math.max(u0, u1))
						end
					end
					if s1 > s0 then
						cut[#cut + 1] = {s0, s1}
					end
				end
			end
			i = cut_over(L, i, cut)
		end
	end
end

-- A run's line's pieces with no room counted (rl.pieces), its bends
-- rounded (rl.smooth, rl.bend); nil with no line
local function finish(rl)
	local line = straighten(rl.line, function(p) return p.x, p.y, p.z end, true)
	if #line < 2 then
		return nil
	end
	rl.line, rl.pieces = line, 0
	for i = 1, #line - 1 do
		if line[i].over and not (i > 1 and line[i - 1].over) then
			rl.pieces = rl.pieces + 1
		end
	end
	rl.smooth, rl.bend = fillet(line, BENDS * 2 * rl.r)
	return rl
end

-- [FP_ELEC_RUNS_3D_SPACE] A run's tube radius (o: electrical.lua's derived
-- run): in conduit its conduit's (set or auto sized, the listing's), else
-- its cable's, several cables a bundle
-- simplified: a bundle as round as one of as many cables as its largest
-- (the circle about n equal ones: BUNDLE, past 7 about 1.15 sqrt(n)
-- diameters)
local BUNDLE = {1, 2, 2.155, 2.414, 2.701, 3, 3}
local function radius(o, cavity)
	if not o then
		return cavity and CAVITY_R or SURFACE_R
	end
	if o.conduit and (o.conduit_d or 0) > 0 then
		return o.conduit_d / 2
	end
	local n, big = #o.ods, 0
	for _, dd in ipairs(o.ods) do
		big = math.max(big, dd)
	end
	return n == 0 and SURFACE_R or big / 2 * (BUNDLE[n] or 1.15 * math.sqrt(n))
end

-- The tubes made again (with_tubes; else the mounting boxes alone): each
-- layout's runs (by their a box's) one drawable; [FP_ELEC_RUNS_3D_ROUTE]
-- those the View panel's Circuits shows, white or with Circuit colours
-- (el_tube_col) in their circuits' (tool_electrical's); each flush box's
-- mounting box (mount) in its layout's, the boxes of the runs shown (with
-- every circuit shown, every flush box)
local WHITE = magic.Color(1, 1, 1)
local function build(with_tubes)
	local t0 = buildat.get_time_us()
	local d = E.doc
	-- (what was made kept till the new is: an error leaves it)
	local runs3d, mounts3d = {}, {}
	local ceil, cur = el.ceilings(d.ents), place.current()
	local walls, cache = walls_of(d, ceil.ceiling), {}
	local rooms = with_tubes and rooms_at(cache, ceil, walls, math.huge)
	local items, made = with_tubes and items_of(d, ceil), {}
	local lists, tubes, verts = {}, 0, 0
	-- (by id: the order they take their places in)
	local runs = d.of_type("erun")
	table.sort(runs, function(x, y) return x.id < y.id end)
	-- (Structure's framing: every box, white)
	local cols = S.electrical and E.settings().el_tube_col == 1
	-- [FP_ELEC_RUNS_3D_SPACE] (each run's size, electrical.lua's derived;
	-- runs in one conduit, [FP_CONDUIT_AUTO_SIZE]'s twins, one tube)
	local der, seen = with_tubes and E.elec_derived(), {}
	for _, e in ipairs(runs) do
		local a, b, c = d.ents[e.ints.a], d.ents[e.ints.b], d.ents[e.ints.circuit]
		local o = der and der.runs[e.id]
		local rl = a and b and with_tubes and E.el_circuit_shown(c) and
				not (o and o.tube and seen[o.tube]) and
				run_line(d, e, walls, rooms, ceil, cur, radius(o, e.ints.route <= 2), cache)
		if rl then
			if o and o.tube then
				seen[o.tube] = true
			end
			-- (none: as 2D's, circuit_color(nil))
			rl.col = cols and E.el_circuit_color(c) or WHITE
			made[#made + 1] = rl
		end
	end
	-- [FP_ELEC_RUNS_3D_ENDS] (a flush box with runs and their ends in it
	-- reaches across its cavity, for the other runs on its wall)
	local served = {}
	for _, rl in ipairs(made) do
		served[rl.a], served[rl.b] = true, true
	end
	for _, list in pairs(items or {}) do
		for _, o in ipairs(list) do
			if o.box and served[o.box] and not o.surface then
				local c0, c1 = cavity_of(o.f, o.s, E.framing(o.lay).walls[o.f.wall.id])
				o.c0, o.c1 = math.min(o.c0, c0), math.max(o.c1, c1)
			end
		end
	end
	-- (each face's or slab stretch's tubes; each layout's framing, for
	-- its walls' cavities)
	local occ, frs = {}, {}
	-- [FP_ELEC_RUNS_3D_LEGS_CROSS] (first the legs in the walls the runs
	-- along them keep off: a floor's or a ceiling's run's at its boxes in
	-- its layout, a stack's between its boxes; place_wall's own after it)
	-- simplified: each over its box's width in its wall's vertical slot, not
	-- where it is drawn (spread side by side, line_of's step, a stud bay):
	-- those come after the placing; record them then and place again for
	-- the exact place
	for _, rl in ipairs(made) do
		local stack = #rl.path == 0
		for k = 1, (stack or not rl.same) and 1 or 2 do
			local t, b = rl.tags[k], d.ents[k == 1 and rl.a or rl.b]
			if t.cv and (stack or rl.route == 1 or rl.route == 2) then
				local h, to = rl.ends[k == 1 and 2 or 5], stack and rl.ends[5] or rl.y
				local key = "w" .. t.f.wall.id .. ":" ..
						select(3, cavity_of(t.f, t.s, E.framing(t.lay).walls[t.f.wall.id]))
				occ[key] = occ[key] or {}
				table.insert(occ[key], {leg = b.id, t0 = b.ints.along - E.install_size(b) / 2,
					t1 = b.ints.along + E.install_size(b) / 2, y0 = math.min(h, to),
					y1 = math.max(h, to), r = rl.r, w = t.cv})
			end
		end
	end
	for _, rl in ipairs(made) do
		if rl.route == 0 or rl.route == 3 then
			frs[rl.layout] = frs[rl.layout] or E.framing(rl.layout)
			place_wall(rl, items, occ, frs[rl.layout])
		else
			place_slab(rl, occ)
		end
	end
	spread(made)
	for _, rl in ipairs(made) do
		line_of(rl)
	end
	if with_tubes then
		verticals(made, items, rooms)
	end
	for _, rl in ipairs(made) do
		unfold(rl.line)
	end
	ends(made)
	crossings(made)
	inside(made, items)
	-- [FP_ELEC_RUNS_3D_VERTICALS] (the framing members tubes run inside,
	-- for the framing's build: see-through; made again only when they
	-- change)
	local hits, sig = members_hit(made), {}
	for l, h in pairs(hits) do
		for w, ms in pairs(h) do
			for j in pairs(ms) do
				sig[#sig + 1] = l .. ":" .. w .. ":" .. j
			end
		end
	end
	table.sort(sig)
	sig = table.concat(sig, " ")
	if sig ~= R3.hits_sig then
		R3.hits_sig, E.runs3d_hits_gen = sig, (E.runs3d_hits_gen or 0) + 1
	end
	E.runs3d_stud_hits = hits
	local over = {}
	for _, rl in ipairs(made) do
		if finish(rl) then
			runs3d[rl.id] = rl
			local list = lists[rl.layout] or {}
			lists[rl.layout] = list
			-- (its first vertex's colour, and its first piece with no
			-- room's, for a check)
			local v = #list + 7
			local w = sweep(list, rl.smooth, rl.r, rl.col, cols)
			rl.rgb = string.format("%.2f %.2f %.2f", list[v], list[v + 1], list[v + 2])
			rl.orgb = w and string.format("%.2f %.2f %.2f", list[w + 6], list[w + 7], list[w + 8])
			tubes = tubes + 1
			local ov = over[rl.layout] or {0, 0, 0}
			over[rl.layout] = ov
			ov[1], ov[2], ov[3] = ov[1] + (rl.pieces > 0 and 1 or 0), ov[2] + 1, ov[3] + rl.pieces
		end
	end
	-- [FP_ELEC_RUNS_3D_SPACE] (each layout's runs with no room somewhere)
	for l, ov in pairs(over) do
		log:info(string.format("fp runs3d: layout %d: %d of %d runs with no room, %d pieces",
				l, ov[1], ov[2], ov[3]))
	end
	-- (the boxes 2D's filter shows: tool_electrical's boxes_shown; a board
	-- or a cabinet its own size, framing.lua's install_size)
	local shown = S.electrical and E.el_boxes_shown()
	for _, b in ipairs(d.of_type("ebox")) do
		local l = d.ents[b.ints.layout]
		if b.ints.surface == 0 and l and (not shown or shown[b.id]) then
			local x, z = el.box_xz(d.ents, b, geom)
			local sd = el.box_solid(d.ents, b, geom, ceil)
			local f = b.ints.wall ~= 0 and el.wall_line(d.ents, b.ints.wall, geom)
			local w, h, dd = E.install_size(b)
			local list = lists[b.ints.layout] or {}
			lists[b.ints.layout] = list
			mount(list, place.rel(l.ints, cur), V(x, el.box_height(d.ents, b, geom, ceil), z),
					f and V(f.ux, 0, f.uz) or V(1, 0, 0), f and V(0, 1, 0) or V(0, 0, 1),
					V(sd.nx, sd.ny, sd.nz), w, h, dd)
			mounts3d[#mounts3d + 1] = {b.id, w, h, dd}
		end
	end
	for _, n in pairs(R3.nodes) do
		n:Remove()
	end
	R3.nodes, R3.runs, R3.mounts = {}, runs3d, mounts3d
	for id, list in pairs(lists) do
		local node = root:CreateChild("layout")
		buildat.set_triangle_geometry(node, list)
		node:GetComponent("CustomGeometry"):SetMaterial(0, E.lit_material)
		R3.nodes[id] = node
		verts = verts + #list / 12
	end
	R3.builds = R3.builds + 1
	log:info(string.format("fp runs3d: built %d tubes, %d mounting boxes, %d vertices in " ..
			"%.1f ms (build %d)", tubes, #R3.mounts, verts, (buildat.get_time_us() - t0) / 1000,
			R3.builds))
end

-- The walls', floors' and ceilings' drawables (the palette's material, of
-- what a rebuild made: E.built; not the boxes') in the see-through one,
-- a copy of it drawn blended and lit (fp_runs_walls_tech.xml) at ALPHA
-- (Palette.glsl's alpha times MatDiffColor's); kept on the palette's
-- materials' list (M.palette_mats) so its textures and knobs follow; an
-- image entry's faces (rebuild.lua's M.image_geos, by node id) the same in
-- a see-through copy of its own material (fp_runs_walls_image_tech.xml,
-- made again each swap: M.runs3d_images). A glass or lamp entry's faces,
-- a node's "no_shadow" child, too. The shadow slabs (shadow_only.xml,
-- rebuild.lua's: what stands for the roof) cast none meanwhile: the tubes
-- in the sun, not in the house's shadow. R3.swapped: {drawable, geometry,
-- its material} to put back; {drawable} a shadow slab's
local function see_through(m, tech)
	local c = m:Clone()
	c:SetTechnique(0, magic.cache:GetResource("Technique", tech))
	c:SetShaderParameter("MatDiffColor", magic.Color(1, 1, 1, ALPHA))
	return c
end
local function swap()
	M.runs3d_material = M.runs3d_material or see_through(E.lit_material,
			"main/fp_runs_walls_tech.xml")
	local mat, see = M.runs3d_material, {}
	M.runs3d_images = see
	local boxes = {}
	for _, c in ipairs(E.ebox_nodes or {}) do
		boxes[c.node:GetID()] = true
	end
	R3.swapped = {}
	local function one(n)
		local cg = n and not boxes[n:GetID()] and n:GetComponent("CustomGeometry")
		local ig = cg and M.image_geos[n:GetID()] or {}
		for i = 0, cg and 63 or -1 do
			local m = cg:GetMaterial(i)
			if not m then
				break
			end
			if m.name == "main/palette.xml" then
				cg:SetMaterial(i, mat)
				R3.swapped[#R3.swapped + 1] = {cg, i, E.lit_material}
			elseif ig[i] then
				see[ig[i]] = see[ig[i]] or see_through(ig[i],
						"main/fp_runs_walls_image_tech.xml")
				cg:SetMaterial(i, see[ig[i]])
				R3.swapped[#R3.swapped + 1] = {cg, i, ig[i]}
			elseif m.name == "main/shadow_only.xml" and cg.castShadows then
				cg.castShadows = false
				R3.swapped[#R3.swapped + 1] = {cg}
			end
		end
	end
	for _, n in ipairs(E.built) do
		one(n)
		one(n:GetChild("no_shadow"))
	end
	R3.swap_gen = M.build_gen
end

-- Whether an instance is hidden with the runs shown: an object (not a
-- window's or a door's frame, nor stairs, walked up); a door's leaves
-- are hidden apart (M.door_leaves)
function E.runs3d_hides(it)
	local def = E.doc.ents[it.def]
	return not it.hosted and not (def and def.ints.kind == E.KIND.stairs)
end

-- Whether a change (editor.lua's listener's) is the settings' el_show
-- alone, by a copy of the settings' fields as they were (kept from the
-- first frame, again at each change of them)
local function copy_set()
	local s, t = E.doc.settings(), {}
	if not s then
		return
	end
	for k, v in pairs(s.ints) do
		t[k] = v
	end
	R3.set_copy = t
end
function E.runs3d_switch_only(changed, deleted)
	local s = E.doc.settings()
	local was, sid = R3.set_copy, s and s.id
	local mine = false
	for _, id in ipairs(changed) do
		mine = mine or id == sid
	end
	if not mine then
		return false
	end
	copy_set()
	if #changed > 1 or #deleted > 0 or not (was and R3.set_copy) then
		return false
	end
	local diff = {}
	for k, v in pairs(R3.set_copy) do
		diff[#diff + 1] = was[k] ~= v and k or nil
	end
	for k in pairs(was) do
		diff[#diff + 1] = R3.set_copy[k] == nil and k or nil
	end
	-- ([FP_FRAMING_VIEW] and the framing's switches, framing.lua)
	-- ([FP_ELEC_RUNS_3D_ROUTE] Circuit colours: the tubes alone made again;
	-- the Circuits filter too away from the plan view, whose drawing is
	-- made by a rebuild: one on going back to it, editor.lua's pick_view)
	return #diff == 1 and (diff[1] == "el_show" or diff[1] == "st_framing" or
			diff[1] == "el_framing" or diff[1] == "el_tube_col" or
			diff[1] == "el_circuit" and S.view ~= "2d")
end

-- Whether the runs are shown: Electrical's, in 3D or walking; the
-- see-through view (its walls, its hidden objects) with them, or with
-- [FP_FRAMING_VIEW] the framing (el_show 2, 3; Structure's st_framing,
-- framing.lua)
function E.runs3d_on()
	local st = E.settings()
	return S.view ~= "2d" and (S.electrical and st.el_show ~= 0 or
			S.mode == "structure" and st.st_framing == 1) or false
end
local function tubes_on()
	return S.electrical and S.view ~= "2d" and E.settings().el_show % 2 == 1
end
-- ([FP_ELEC_RUNS_3D_ROUTE] the flush boxes' mounting boxes: with the runs,
-- the framing or both)
local function mounts_on()
	local st = E.settings()
	return S.view ~= "2d" and (S.electrical and st.el_show ~= 0 or
			S.mode == "structure" and st.st_framing == 1)
end

-- Each frame (elec_overlay): made when stale and shown, the walls swapped,
-- every layout's objects, voxel volumes, pictures and door leaves hidden
-- (again after the layouts' pass shows them, editor.lua: place.shown_n);
-- all back when not (that pass made to run again)
function E.runs3d_frame()
	if not R3.set_copy and E.doc then
		copy_set()
	end
	local pf = R3.perf
	if pf then
		-- (its frames counted: they go on, [CLIENT_IDLE_FRAMES])
		buildat.redraw()
		local now, rd = buildat.get_time_us(), magic.renderer
		if pf.t then
			pf.f[#pf.f + 1] = (now - pf.t) / 1000
			pf.b, pf.p = pf.b + rd.numBatches, pf.p + rd.numPrimitives
		end
		pf.t = now
		if #pf.f >= pf.n then
			table.sort(pf.f)
			log:info(string.format("fp runs3d perf %s: frames p50 %.1f p95 %.1f ms, " ..
					"batches %d, primitives %d, lines made %d, overlay %.2f ms a frame", pf.tag,
					pf.f[math.ceil(#pf.f * 0.5)], pf.f[math.ceil(#pf.f * 0.95)], pf.b / #pf.f,
					pf.p / #pf.f, (E.lines3d_made or 0) - pf.made,
					((E.overlay_us or 0) - pf.us) / 1000 / #pf.f))
			R3.perf = nil
		end
	end
	local on, tubes, mounts = E.runs3d_on(), tubes_on(), mounts_on()
	if on then
		local key = M.build_gen .. ":" .. tostring(S.layout) .. ":" ..
				E.settings().el_tube_col .. ":" .. E.el_filter() .. ":" .. tostring(tubes) ..
				":" .. tostring(S.electrical)
		if mounts and key ~= R3.key then
			-- (an error logged once, what was made before kept)
			R3.key = key
			local ok, err = pcall(build, tubes)
			if not ok then
				log:warning("fp runs3d: build failed: " .. tostring(err))
			end
		end
		if R3.swap_gen ~= M.build_gen then
			local t0 = buildat.get_time_us()
			swap()
			log:info(string.format("fp runs3d: walls %d drawables see-through in %.1f ms",
					#R3.swapped, (buildat.get_time_us() - t0) / 1000))
		end
		local hk = M.build_gen .. ":" .. tostring(place.shown_n)
		if hk ~= R3.hide_key then
			R3.hide_key = hk
			for _, n in ipairs(M.door_leaves or {}) do
				n:SetDeepEnabled(false)
			end
			for _, parts in pairs(place.parts) do
				parts.images:SetDeepEnabled(false)
			end
			-- (every layout's objects: elec_overlay's [FP_EL_OBJECTS_HIDDEN]
			-- pass hides the current one's)
			-- (a lamp's light kept: its body hidden)
			for _, ly in ipairs(place.layers) do
				for id, it in pairs(ly.insts) do
					for _, n in ipairs(E.runs3d_hides(it) and ly.nodes[id] or {}) do
						if not n:GetComponent("Light") then
							n:SetDeepEnabled(false)
						end
					end
				end
			end
			for _, vm in pairs(E.voxel_meshes) do
				vm.node:SetDeepEnabled(false)
			end
		end
	elseif R3.hide_key then
		-- (a rebuild since made the swapped ones anew: none to put back)
		if R3.swap_gen == M.build_gen then
			for _, s in ipairs(R3.swapped) do
				if s[2] then
					s[1]:SetMaterial(s[2], s[3])
				else
					s[1].castShadows = true
				end
			end
		end
		R3.swapped, R3.swap_gen, R3.hide_key = {}, nil, nil
		place.shown = {}
		log:info("fp runs3d: the finished install")
	end
	for id, n in pairs(R3.nodes) do
		n.enabled = mounts and place.shown[id] ~= false
	end
	-- [FP_FRAMING_VIEW] (framing.lua)
	E.framing3d(on and (not S.electrical or E.settings().el_show >= 2))
end

-- For a check: "event fp_runs3d probe <tag>": whether shown, the builds,
-- the tubes and runs; each run's ends from its boxes' points (mm), its
-- bends' least radius, its wall points' distances out of their faces
-- with the walls' thicknesses; the drawables in the see-through
-- material and in the palette's; the objects, door leaves and tube nodes
-- enabled
magic.SubscribeToEvent("command_seq:fp_runs3d", function(_, ev)
	local cmd, tag = ev:GetString("Param"):match("^(%S+) ?(.*)$")
	local d = E.doc
	if cmd == "route" then
		-- "route <a>|<b>|<route>": the run between the boxes named so (the
		-- floor's cavity: its layout's floors given one)
		local an, bn, route = tag:match("^(.-)|(.-)|(%d)$")
		for _, e in ipairs(d.of_type("erun")) do
			if el.box_name(d.ents, e.ints.a) == an and el.box_name(d.ents, e.ints.b) == bn then
				E.send({{op = "set", ent = {id = d.ents[e.ints.a].ints.layout,
						ints = {cavity_floor = 1}}},
						{op = "set", ent = {id = e.id, ints = {route = tonumber(route)}}}},
						function(err)
					log:info("fp runs3d: route " .. tag .. " " .. err)
				end)
			end
		end
		return
	elseif cmd == "lamp" then
		-- "lamp x z": a lit lamp box on the ceiling at (x, z) mm
		local x, z = tag:match("^(%-?%d+) (%-?%d+)$")
		local pe, pd = d.placeholder(), d.placeholder()
		E.send({{op = "create", ent = {id = pe, type = "palette", ints = {kind = 4,
				base = 0xffffff}, strs = {name = "Lamp"}}},
				{op = "create", ent = {id = pd, type = "definition", ints = {
				kind = E.KIND.box, w = 300, h = 100, d = 300, mat = pe}}},
				{op = "create", ent = {id = d.placeholder(), type = "instance", ints = {
				def = pd, layout = S.layout, x = tonumber(x), z = tonumber(z), align = 1,
				on = 1}}}}, function(err)
			log:info("fp runs3d: lamp " .. tag .. " " .. err)
		end)
		return
	elseif cmd == "case" then
		-- "case <name>": a case of tool_electrical_check's (E.check_r3case)
		E.check_r3case(tag)
		return
	elseif cmd == "perfcase" then
		-- [FP_RUNS3D_PERF] "perfcase": every wall of the current layout of
		-- a framed type (framing.lua's fixture's single), a lit lamp box
		-- at two points of each room
		local ops, ty = {}, d.placeholder()
		ops[1] = {op = "create", ent = {id = ty, type = "definition", ints = {kind = 10,
				core = 0, core_w = 148, cc = 600, stud_w = 148, stud_h = 48},
				strs = {name = "Framed"}, lists = {layers = {0, 0, 50000, 0, 600, 48,
				0, 3, 13000, 0, 0, 0, 1, 6, 22000, 0, 0, 0}}}}
		local walls, lamps = 0, 0
		for _, w in ipairs(d.of_type("wall")) do
			if d.ents[w.ints.a].ints.layout == S.layout then
				ops[#ops + 1] = {op = "set", ent = {id = w.id, ints = {structure = ty}}}
				walls = walls + 1
			end
		end
		local pe, pd = d.placeholder(), d.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = pe, type = "palette", ints = {kind = 4,
				base = 0xffffff}, strs = {name = "Lamp"}}}
		ops[#ops + 1] = {op = "create", ent = {id = pd, type = "definition", ints = {
				kind = E.KIND.box, w = 300, h = 100, d = 300, mat = pe}}}
		for _, r in ipairs(d.of_type("room")) do
			local ns = r.lists.nodes or {}
			local n0 = ns[1] and d.ents[ns[1]]
			if n0 and n0.ints.layout == S.layout then
				local x, z = 0, 0
				for _, id in ipairs(ns) do
					x, z = x + d.ents[id].ints.x / #ns, z + d.ents[id].ints.z / #ns
				end
				for _, dx in ipairs({-400, 400}) do
					ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(),
							type = "instance", ints = {def = pd, layout = S.layout,
							x = math.floor(x + dx), z = math.floor(z), align = 1, on = 1}}}
					lamps = lamps + 1
				end
			end
		end
		E.send(ops, function(err)
			log:info(string.format("fp runs3d: perfcase %d walls, %d lamps, %d boxes, %d runs %s",
					walls, lamps, #d.of_type("ebox"), #d.of_type("erun"), err))
		end)
		return
	elseif cmd == "perf" then
		-- [FP_RUNS3D_PERF] "perf <tag> <n>": the next n frames' times, what
		-- the renderer drew in them, the 3D lines made (none while nothing
		-- moves) and the overlay's Lua a frame (editor.lua's update)
		-- (runs3d_frame)
		local t, n = tag:match("^(%S+) (%d+)$")
		R3.perf = {tag = t, n = tonumber(n), f = {}, b = 0, p = 0, made = E.lines3d_made or 0,
				us = E.overlay_us or 0}
		return
	elseif cmd == "mode" then
		-- "mode floor": the toolbar's mode, as its dropdown sets it
		E.set_mode(tag)
		return
	elseif cmd ~= "probe" then
		return
	end
	local ceil, cur, n = el.ceilings(d.ents), place.current(), 0
	local function at(b)
		local l = d.ents[b.ints.layout]
		local x, z = el.box_xz(d.ents, b, geom)
		local px, py, pz = place.point(place.rel(l.ints, cur), x,
				el.box_height(d.ents, b, geom, ceil), z)
		return V(px, py, pz)
	end
	local ids = {}
	for id in pairs(R3.runs) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local rl = R3.runs[id]
		n = n + 1
		local s = rl.smooth
		local offs = {}
		for _, o in ipairs(rl.offs) do
			offs[#offs + 1] = string.format("%.0f/%d", o[1], o[2])
		end
		log:info(string.format("fp runs3d run %s: %s-%s route %d r %.1f: ends %.0f %.0f, " ..
				"%d points, bend %s, offs %s", tag, el.box_name(d.ents, rl.a),
				el.box_name(d.ents, rl.b), rl.route, rl.r, len3(sub(s[1], at(d.ents[rl.a]))),
				len3(sub(s[#s], at(d.ents[rl.b]))), #rl.line,
				rl.bend and string.format("%.0f", rl.bend) or "none", table.concat(offs, " ")))
		-- [FP_ELEC_RUNS_3D_ROUTE] its tube's first vertex's colour
		local c = d.ents[id] and d.ents[d.ents[id].ints.circuit]
		log:info(string.format("fp runs3d colour %s: %s-%s circuit %d: %s", tag,
				el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), c and c.ints.number or 0,
				rl.rgb))
		-- [FP_ELEC_RUNS_3D_SPACE] its pieces with no room, the first one's
		-- first vertex's colour
		if rl.pieces > 0 then
			log:info(string.format("fp runs3d over %s: %s-%s: %d pieces, %s", tag,
					el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), rl.pieces, rl.orgb))
			-- [FP_ELEC_RUNS_3D_DEPTH] (where: "x,y,z-x,y,z" each piece)
			local at = {}
			for k = 1, #rl.line - 1 do
				local p, q = rl.line[k], rl.line[k + 1]
				at[#at + 1] = p.over and string.format("%.0f,%.0f,%.0f-%.0f,%.0f,%.0f", p.x, p.y,
						p.z, q.x, q.y, q.z) or nil
			end
			log:info(string.format("fp runs3d overat %s: %s-%s: %s", tag, el.box_name(d.ents, rl.a),
					el.box_name(d.ents, rl.b), table.concat(at, " ")))
		end
		-- [FP_ELEC_RUNS_3D_ENDS] each end in a mounting box: its side, where in
		-- the box (along, in from its face, up), the box's install size, its
		-- frame (its face's middle, along, in) and the drawn line's points
		-- from that end (12 at most)
		for k = 1, 2 do
			local en = rl.entry and rl.entry[k]
			if en then
				local o, u, n, ps, l = en[8], en[9], en[10], {}, rl.smooth
				for i = 1, math.min(12, #l) do
					local p = l[k == 1 and i or #l + 1 - i]
					ps[i] = string.format("%.1f,%.1f,%.1f", p.x, p.y, p.z)
				end
				log:info(string.format("fp runs3d end %s: %s-%s %d: %s %.1f,%.1f,%.1f of %dx%dx%d " ..
						"box %.1f,%.1f,%.1f %.4f,%.4f,%.4f %.4f,%.4f,%.4f: %s", tag,
						el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), k, en[1], en[2], en[3],
						en[4], en[5], en[6], en[7], o.x, o.y, o.z, u.x, u.y, u.z, n.x, n.y, n.z,
						table.concat(ps, " ")))
			end
		end
		-- [FP_ELEC_RUNS_3D_VERTICALS] its vertical pieces: "x,z,y0,y1,over,
		-- the least room off a stud (- none)" each
		local vs = {}
		for k, v in ipairs(rl.verts or {}) do
			vs[k] = string.format("%.1f,%.1f,%.0f,%.0f,%d,%s", v[1], v[2], v[3], v[4],
					v[5] and 1 or 0, v[6] and string.format("%.1f", v[6]) or "-")
		end
		log:info(string.format("fp runs3d verts %s: %s-%s r %.1f: %s", tag,
				el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), rl.r, table.concat(vs, " ")))
		-- (and its line's as drawn, "x,z,y0,y1" each)
		vs = {}
		for k = 1, #rl.line - 1 do
			local p, q = rl.line[k], rl.line[k + 1]
			if hlen(p, q) < 0.5 and math.abs(q.y - p.y) > 1 then
				vs[#vs + 1] = string.format("%.1f,%.1f,%.0f,%.0f", p.x, p.z, math.min(p.y, q.y),
						math.max(p.y, q.y))
			end
		end
		log:info(string.format("fp runs3d vlines %s: %s-%s r %.1f: %s", tag,
				el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), rl.r, table.concat(vs, " ")))
		-- A wall route's points against the walls' own outlines (their
		-- faces as built): how many inside one, the least distance to a
		-- face; [FP_ELEC_RUNS_3D_ROUTE] the farthest of them and of the
		-- legs' middles from a wall (0 in one: none across a room), of
		-- the rounded line's points (sfar: no bend thrown out of the room),
		-- and the line itself
		if (rl.route == 0 or rl.route == 3) and rl.layout == S.layout then
			local inside, least, far, l = 0, math.huge, 0, rl.line
			local function at(x, z)
				local isin, dd = false, math.huge
				for _, o in pairs(E.outlines) do
					local pts = o.pts
					isin = isin or geom.point_in_polygon(x, z, pts)
					for i = 1, #pts do
						local q = pts[i % #pts + 1]
						dd = math.min(dd, select(4, geom.nearest_on_segment(x, z,
								pts[i][1], pts[i][2], q[1], q[2])))
					end
				end
				far = math.max(far, isin and 0 or dd)
				return isin, dd
			end
			for _, p in ipairs(rl.smooth) do
				at(p.x, p.z)
			end
			local sfar = far
			far = 0
			local xyz = {}
			for k, p in ipairs(l) do
				local isin, dd = at(p.x, p.z)
				inside, least = inside + (isin and 1 or 0), math.min(least, dd)
				if k > 1 then
					at((p.x + l[k - 1].x) / 2, (p.z + l[k - 1].z) / 2)
				end
				xyz[k] = string.format("%.0f,%.0f,%.0f", p.x, p.y, p.z)
			end
			log:info(string.format("fp runs3d faces %s: %s-%s route %d: %d of %d in a wall, " ..
					"%.1f from a face, far %.1f, sfar %.1f, r %.1f, top %.0f", tag,
					el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), rl.route, inside, #l,
					least, far, sfar, rl.r, rl.top or 0))
			log:info(string.format("fp runs3d line %s: %s-%s: %s", tag,
					el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), table.concat(xyz, " ")))
		end
	end
	-- (the wall items, by their hosts, where they are along them)
	for id, it in pairs(E.inst_data) do
		local e = it.hosted and d.ents[id]
		if e and d.ents[e.ints.host] and d.ents[d.ents[e.ints.host].ints.a].ints.layout ==
				S.layout then
			log:info(string.format("fp runs3d item %s: wall %d along %.0f-%.0f up %.0f-%.0f",
					tag, e.ints.host, it.along - it.ex / 2, it.along + it.ex / 2, it.y0, it.y1))
		end
	end
	log:info(string.format("fp runs3d gen %s: %d", tag, M.build_gen))
	-- [FP_ELEC_RUNS_3D_VERTICALS] the studs made see-through, "<wall>:<member
	-- index>:<from>-<to along>"
	local sh = {}
	for _, h in pairs(E.runs3d_stud_hits or {}) do
		for w, ms in pairs(h) do
			for j, mb in pairs(ms) do
				sh[#sh + 1] = string.format("%s:%d:%s:%.0f-%.0f", w, j, mb.k, mb.a0 or mb.x0,
						mb.a1 or mb.x1)
			end
		end
	end
	table.sort(sh)
	log:info(string.format("fp runs3d studs %s: %d: %s", tag, #sh, table.concat(sh, " ")))
	-- [FP_ELEC_RUNS_3D_ROUTE] the mounting boxes made, "<box> WxHxD"
	local ms = {}
	for k, m in ipairs(R3.mounts or {}) do
		ms[k] = string.format("%s %dx%dx%d", d.ents[m[1]] and el.box_name(d.ents, m[1]) or "-",
				m[2], m[3], m[4])
	end
	log:info(string.format("fp runs3d mounts %s: %d: %s", tag, #ms, table.concat(ms, "; ")))
	local see, lit = 0, 0
	for _, nd in ipairs(E.built) do
		local cg = nd:GetComponent("CustomGeometry")
		for i = 0, cg and 63 or -1 do
			local m = cg:GetMaterial(i)
			if not m then
				break
			end
			-- (a picture's material is a nameless copy too: none here)
			if m.name == "main/palette.xml" then
				lit = lit + 1
			elseif m.name == "" then
				see = see + 1
			end
		end
	end
	local objs, objs_on, leaves_on, tubes_on, lights, lights_on = 0, 0, 0, 0, 0, 0
	for _, ly in ipairs(place.layers) do
		for id, it in pairs(ly.insts) do
			for _, nd in ipairs(E.runs3d_hides(it) and ly.nodes[id] or {}) do
				if nd:GetComponent("Light") then
					lights, lights_on = lights + 1, lights_on + (nd.enabled and 1 or 0)
				else
					objs, objs_on = objs + 1, objs_on + (nd.enabled and 1 or 0)
				end
			end
		end
	end
	for _, vm in pairs(E.voxel_meshes) do
		objs, objs_on = objs + 1, objs_on + (vm.node.enabled and 1 or 0)
	end
	for _, nd in ipairs(M.door_leaves or {}) do
		leaves_on = leaves_on + (nd.enabled and 1 or 0)
	end
	for _, nd in pairs(R3.nodes) do
		tubes_on = tubes_on + (nd.enabled and 1 or 0)
	end
	log:info(string.format("fp runs3d probe %s: on %s show %s view %s, builds %d, " ..
			"%d tubes of %d runs, see-through %d, palette %d, objects %d/%d on, " ..
			"leaves %d/%d on, tube nodes %d on, lights %d/%d on", tag, tostring(E.runs3d_on()),
			tostring(E.settings().el_show), S.view, R3.builds, n, #d.of_type("erun"),
			see, lit, objs_on, objs, leaves_on, #(M.door_leaves or {}), tubes_on, lights_on,
			lights))
end)
end
-- vim: set noet ts=4 sw=4:
