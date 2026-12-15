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
-- simplified: a cavity run in its wall a quarter of the wall's thickness
-- in from the face on the boxes' side, in a floor's or ceiling's cavity
-- at the middle of electrical.lua's 300 mm structures; a surface run on
-- the face; [FP_ELEC_RUNS_3D_ROUTE] a wall route round its room's walls
-- (wall_path) and round its walls' items and other boxes (around), runs
-- on one stretch in lanes (finish); every run the View panel's Circuits
-- shows, whatever its other filters; no end caps; the tubes not masked by room
-- ([FP_LAMP_ROOMS]): every lamp lights them
return function(E)
local S, M, magic, geom, scene, log, W = E.S, E.M, E.magic, E.geom, E.scene, E.log, E.W
local place, el = E.place, E.electrical

local SIDES, ALPHA = 8, 0.2
-- A conduit in a cavity, a cable on a surface: radius, bend radius (mm)
local CAVITY_R, SURFACE_R, BENDS = 10, 4, 3
local root = scene:CreateChild("ElecRuns3D")
-- What is made: each layout's node; each run's line for a check; the
-- drawables whose material is swapped; the keys they were made for
local R3 = {nodes = {}, runs = {}, swapped = {}, builds = 0}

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
-- degrees; the smallest radius used, nil with no bend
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
				out[#out + 1] = V(c0.x + d1.x * k1 + d2.x * k2, c0.y + d1.y * k1 + d2.y * k2,
						c0.z + d1.z * k1 + d2.z * k2)
			end
		end
	end
	out[#out + 1] = pts[#pts]
	return out, least
end

-- A vertex {p, n} into list (set_triangle_geometry's 12 numbers, metres)
-- in the boxes' white plastic tinted col
local function vert(list, col, v)
	local k = #list
	list[k + 1], list[k + 2], list[k + 3] = W(v.p.x), W(v.p.y), W(v.p.z)
	list[k + 4], list[k + 5], list[k + 6] = v.n.x, v.n.y, v.n.z
	list[k + 7], list[k + 8], list[k + 9], list[k + 10] = col.r, col.g, col.b, 1
	list[k + 11], list[k + 12] = M.plastic_row, 0
end
-- (front faces clockwise as seen: cross(b - a, c - a) towards the
-- viewer, editor.lua's tri())
local function tri(list, col, a, b, c)
	local nn = V(a.n.x + b.n.x + c.n.x, a.n.y + b.n.y + c.n.y, a.n.z + b.n.z + c.n.z)
	if dot(cross(sub(b.p, a.p), sub(c.p, a.p)), nn) < 0 then
		b, c = c, b
	end
	vert(list, col, a)
	vert(list, col, b)
	vert(list, col, c)
end

-- A tube of radius r along pts (mm) into list (set_triangle_geometry's 12
-- numbers a vertex, metres), in the boxes' white plastic (tinted col, a
-- magic.Color: [FP_ELEC_RUNS_3D_ROUTE] its circuit's): a ring of SIDES
-- about each point, turned along the line (each ring's frame the last
-- one's taken square to the new direction)
local function sweep(list, pts, r, col)
	local n = #pts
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
	for i = 1, n - 1 do
		local p, q = rings[i], rings[i + 1]
		for k = 1, SIDES do
			local k2 = k % SIDES + 1
			tri(list, col, p[k], q[k], q[k2])
			tri(list, col, p[k], q[k2], p[k2])
		end
	end
end

-- [FP_ELEC_RUNS_3D_ROUTE] A flush box's mounting box into list: a cuboid
-- of the install size (framing.lua's E.install_size) about the box's face
-- point p (its layout's), across u by v, install_d in from the face
-- (against its normal n), through rel to the scene; in MOUNT's plastic
local MOUNT = magic.Color(0.45, 0.55, 0.72)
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

-- Each layout's walls' lines, for a wall route's points ([FP_ELEC_RUNS_3D_ROUTE]
-- not a hanging one's: a bulkhead)
-- simplified: a standing wall short of the ceiling one as the others
local function walls_of(d)
	local out = {}
	for _, w in ipairs(d.of_type("wall")) do
		local a = w.ints.hang == 0 and d.ents[w.ints.a]
		local f = a and el.wall_line(d.ents, w.id, geom)
		if f then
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
-- of the face; Q[i] where edge i starts
local function outline(R, cavity, r)
	local k = cavity and "c" or "s"
	if not R[k] then
		local offs = {}
		for i, p in ipairs(R.pts) do
			local ed = R.edges[i]
			local f = ed and ed.f
			offs[i] = f and (f.ax - p[1]) * -ed.ez + (f.az - p[2]) * ed.ex +
					(ed.s > 0 and f.lo or f.ro) + (cavity and -(f.lo + f.ro) / 4 or r) or 0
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
-- length; nil past an edge with no wall (a gap)
local function way(R, Q, i, t, j, u, dir)
	local n, cs = #Q, {}
	local function el_(k)
		local p, q = Q[k], Q[k % n + 1]
		return geom.len(q[1] - p[1], q[2] - p[2])
	end
	local len = el_(i) * (dir > 0 and 1 - t or t)
	local k = i
	while k ~= j do
		if not R.edges[k] then
			return nil
		end
		local v = dir > 0 and k % n + 1 or k
		k = dir > 0 and v or (k - 2) % n + 1
		cs[#cs + 1] = {Q[v][1], Q[v][2], e = k}
		len = len + (k ~= j and el_(k) or el_(k) * (dir > 0 and u or 1 - u))
	end
	return R.edges[j] and cs, len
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
-- simplified: past a gap in a room's walls straight across; a crossing
-- where the rooms are nearest, not at a door; with no room with walls a
-- point onto its nearest wall's face (on the side it is on), on from there
-- straight
local NEAR = 300
local function wall_path(plan, rooms, walls, cavity, r, y, offs)
	local out, last = {}, nil
	local function key(f, s)
		return string.format("w%d:%d%s:%d", f.wall.id, s, cavity and "c" or "s",
				math.floor(y / 50 + 0.5))
	end
	-- (a point onto R's outline, nil with no walls)
	local function on(R, x, z)
		local i, t, px, pz = project(R, outline(R, cavity, r), x, z)
		local e = i and R.edges[i]
		return e and {px, pz, k = key(e.f, e.s), f = e.f, s = e.s, R = R, i = i, t = t}
	end
	-- (the corners from p to q round their room the shorter way put out;
	-- false past a gap)
	local function walk(p, q)
		if p.i == q.i then
			return true
		end
		local R = p.R
		local Q = outline(R, cavity, r)
		local fw, lf = way(R, Q, p.i, p.t, q.i, q.t, 1)
		local bw, lb = way(R, Q, p.i, p.t, q.i, q.t, -1)
		local cs = fw and (not bw or lf <= lb) and fw or bw
		for _, c in ipairs(cs or {}) do
			local e = R.edges[c.e]
			out[#out + 1] = {c[1], c[2], k = key(e.f, e.s), f = e.f, s = e.s}
		end
		return cs and true or false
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
			if not walk(prev, q) then
				prev.k = nil
			end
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
			if not walk(prev, c) then
				prev.k = nil
			end
			c.k = nil
			out[#out + 1] = c
			out[#out + 1] = e
			if not walk(e, q) then
				e.k = nil
			end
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
-- rise) is no route, and a reversal has no bend to round
local function straighten(l, xyz)
	local i = 2
	while i < #l do
		local ax, ay, az = xyz(l[i - 1])
		local bx, by, bz = xyz(l[i])
		local cx, cy, cz = xyz(l[i + 1])
		local u, v = V(bx - ax, by - ay, bz - az), V(cx - bx, cy - by, cz - bz)
		local lu, lv = len3(u), len3(v)
		if lu < 0.5 or lv >= 0.5 and dot(u, v) < -0.999 * lu * lv then
			if lu < 0.5 then
				l[i - 1].k = l[i].k
			end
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
-- wall), the boxes (box: id; nx, nz: the face they are on)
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
		if a then
			seen[id] = true
			put(a.ints.layout, {f.ax + f.ux * it.along, f.az + f.uz * it.along, ux = f.ux,
				uz = f.uz, hw = it.ex / 2, y0 = it.y0, y1 = it.y1})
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
			put(b.ints.layout, {f.ax + f.ux * b.ints.along, f.az + f.uz * b.ints.along,
				ux = f.ux, uz = f.uz, hw = w / 2, y0 = y - h / 2, y1 = y + h / 2, box = b.id,
				nx = -f.uz * s, nz = f.ux * s})
		end
	end
	return out
end

-- The items (items_of's, a layout's) in the way of a stretch from p
-- (on wall line f, its face s) L long towards q, between heights ya and
-- yb: each {u0, u1 along the stretch from p, CLEAR off the item, within
-- 0..L, bottom, top}, overlapping ones as one. An item on a wall in line
-- with f counts (two walls along one room edge); not the run's own boxes
-- (a, b) nor boxes on the other face.
local CLEAR = 50
local function spans(items, p, q, L, ya, yb, a, b)
	local f, out = p.f, {}
	local tp = (p[1] - f.ax) * f.ux + (p[2] - f.az) * f.uz
	local dir = ((q[1] - p[1]) * f.ux + (q[2] - p[2]) * f.uz) / L
	local nx, nz = -f.uz * p.s, f.ux * p.s
	for _, o in ipairs(items) do
		if o.box ~= a and o.box ~= b and math.abs(o.ux * f.uz - o.uz * f.ux) < 0.02 and
				math.abs((o[1] - f.ax) * -f.uz + (o[2] - f.az) * f.ux) <= (f.lo + f.ro) / 2 and
				(not o.box or o.nx * nx + o.nz * nz > 0) and
				ya < o.y1 + CLEAR and yb > o.y0 - CLEAR then
			local t = (o[1] - f.ax) * f.ux + (o[2] - f.az) * f.uz
			local u0, u1 = (t - o.hw - CLEAR - tp) * dir, (t + o.hw + CLEAR - tp) * dir
			u0, u1 = math.max(math.min(u0, u1), 0), math.min(math.max(u0, u1), L)
			if u1 > u0 then
				out[#out + 1] = {u0, u1, o.y0, o.y1}
			end
		end
	end
	table.sort(out, function(x, z) return x[1] < z[1] end)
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

-- A box's own leg (from its height h to the route's y, at its end of the
-- path: first, or the last) clear of its wall's items: with one in the
-- way, along the end's stretch at h to CLEAR past it, there up or down
-- (an outlet under a window rises beside it).
-- simplified: not past the end's stretch (a corner first: up there)
local function leg(path, items, y, h, a, b, first)
	local n = #path
	local p, q = path[first and 1 or n], path[first and 2 or n - 1]
	local s = first and p or q
	if not (q and s.k and s.f) or math.abs(h - y) < 1 then
		return
	end
	-- (the stretch from the box's end: p's frame, q's key)
	local pp = {p[1], p[2], f = s.f, s = s.s, k = s.k}
	local L = geom.len(q[1] - p[1], q[2] - p[2])
	local sp = L > 1 and spans(items, pp, q, L, math.min(h, y), math.max(h, y), a, b)[1]
	if not (sp and sp[1] == 0) then
		return
	end
	p.y = h
	local u1, u2 = along(pp, q, L, sp[2], h), along(pp, q, L, sp[2], nil)
	if first then
		table.insert(path, 2, u2)
		table.insert(path, 2, u1)
	else
		table.insert(path, n, u1)
		table.insert(path, n, u2)
	end
end

-- A wall route's stretches (path's, wall_path's) round what is in their
-- wall (spans) at their height (a point's y, else the route's y), CLEAR
-- off it: up at CLEAR before it, over it and down after (under it, where
-- that is nearer). CLEAR a wish: by the floor or the ceiling (top) less,
-- the tube (r) touching them; with no room for the tube either side,
-- through the item's edge (the user: wood can be carved, the run still
-- shown)
-- simplified: square, the bends' rounding (fillet) all of the curve
local function around(path, items, y, a, b, r, top)
	local out = {}
	for n, p in ipairs(path) do
		out[#out + 1] = p
		local q = path[n + 1]
		local L = p.k and p.f and q and geom.len(q[1] - p[1], q[2] - p[2]) or 0
		local yy = p.y or y
		for _, sp in ipairs(L > 1 and spans(items, p, q, L, yy, yy, a, b) or {}) do
			local hu, ho = math.max(sp[3] - CLEAR, r), math.min(sp[4] + CLEAR, top - r)
			local fu, fo = sp[3] - r >= 0, sp[4] + r <= top
			local h = hu
			if fo and not fu or fo == fu and math.abs(ho - yy) < math.abs(yy - hu) then
				h = ho
			end
			for _, uy in ipairs({{sp[1], yy}, {sp[1], h}, {sp[2], h}, {sp[2], yy}}) do
				out[#out + 1] = along(p, q, L, uy[1], uy[2])
			end
		end
	end
	return out
end

-- A slab route's stretch from a to b: by its room, its direction (5
-- degree steps) and its line's place across (300 mm steps) and height;
-- its lanes across it
local function slab_key(rooms, a, b, y)
	local dx, dz = b[1] - a[1], b[2] - a[2]
	if geom.len(dx, dz) < 1 then
		return nil
	end
	local ab = math.floor((math.atan2(dz, dx) % math.pi) / (math.pi / 36) + 0.5) % 36
	local nx, nz = -math.sin(ab * math.pi / 36), math.cos(ab * math.pi / 36)
	local mx, mz = (a[1] + b[1]) / 2, (a[2] + b[2]) / 2
	local R = room_at(rooms, mx, mz)
	return string.format("s%s:%d:%d:%d", R and R.id or "-", ab,
			math.floor((mx * nx + mz * nz) / 300 + 0.5), math.floor(y / 50 + 0.5)), nx, nz
end

-- A run's plan in the scene's frame, its stretches' keys put in K
-- (K[key] = {n =, at = {run id = its lane}, dx, dy, dz: the lanes'
-- direction}); its line made by finish once every run's are in
local function run_line(d, e, walls, rooms, items, ceil, cur, K)
	local a, b = d.ents[e.ints.a], d.ents[e.ints.b]
	local route = e.ints.route
	local cavity = route <= 2
	local r = cavity and CAVITY_R or SURFACE_R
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
			path = straighten(wall_path(plan, lrooms, walls[a.ints.layout] or {}, cavity, r, y,
					offs), plan_xyz)
			top = el.ceiling_at(d.ents, a.ints.layout, ax, az, geom, ceil)
			local its = items[a.ints.layout] or {}
			leg(path, its, y, ha, a.id, b.id, true)
			if la == lb then
				leg(path, its, y, hb, a.id, b.id, false)
			end
			path = around(path, its, y, a.id, b.id, r, top)
		else
			path[1] = {ax, az}
			for i = 2, #pts - 1 do
				path[i] = {pts[i][1], pts[i][2]}
			end
			path[#path + 1] = {fx, fz}
			for i = 1, #path - 1 do
				local k, nx, nz = slab_key(lrooms, path[i], path[i + 1], y)
				path[i].k = k
				if k and not K[k] then
					K[k] = {n = 0, at = {}, nx, 0, nz}
				end
			end
		end
		for _, p in ipairs(path) do
			if p.k and not K[p.k] then
				K[p.k] = {n = 0, at = {}, 0, 1, 0}
			end
			local l = p.k and K[p.k]
			if l and not l.at[e.id] then
				l.n = l.n + 1
				l.at[e.id] = l.n
			end
		end
	end
	-- (the ends' own wall points too, for a check)
	for _, bx_ in ipairs({a, b}) do
		local f = bx_.ints.wall ~= 0 and el.wall_line(d.ents, bx_.ints.wall, geom)
		if f then
			local _, _, off = on_wall(f, bx_.ints.along, 1, cavity, r)
			offs[#offs + 1] = {off, f.lo + f.ro}
		end
	end
	return {layout = a.ints.layout, r = r, route = route, offs = offs, a = a.id, b = b.id,
		id = e.id, ra = ra, rb = rb, ends = {ax, ha, az, bx, hb, bz}, path = path, y = y,
		top = top}
end

-- [FP_ELEC_RUNS_3D_ROUTE] A run's line (mm) from its plan, each stretch
-- in its lane: the runs on it (K's, by their ids) SPACE radii apart,
-- centred on it (on a wall up and down, on a slab across); a point
-- between two stretches in each one's (a short jog there). On a wall the
-- spacing a wish: closer where the floor or the ceiling leaves less room
-- (touching, then on top of each other). The line's bends rounded
-- (rl.smooth, rl.bend)
-- simplified: lanes by run id along a whole stretch, wherever along it a
-- run is; a jog, not a mitre, where two lanes meet; a slab's lanes as
-- wide as they want
local SPACE = 3
local function finish(rl, K)
	local line, en = {}, rl.ends
	local function add(r_, x, y, z)
		local px, py, pz = place.point(r_, x, y, z)
		local p = V(px, py, pz)
		local q = line[#line]
		if not q or len3(sub(p, q)) > 0.5 then
			line[#line + 1] = p
		end
	end
	add(rl.ra, en[1], en[2], en[3])
	for n, p in ipairs(rl.path) do
		local prev, any = rl.path[n - 1], false
		for _, k in ipairs({prev and prev.k or false, p.k or false}) do
			local l = k and K[k]
			if l then
				local y, sp = p.y or rl.y, SPACE * rl.r
				if l[2] == 1 and rl.top and l.n > 1 then
					sp = math.max(0, math.min(sp, 2 * math.min(y - rl.r, rl.top - rl.r - y) /
							(l.n - 1)))
				end
				local o = (l.at[rl.id] - (l.n + 1) / 2) * sp
				add(rl.ra, p[1] + l[1] * o, y + l[2] * o, p[2] + l[3] * o)
				any = true
			end
		end
		if not any then
			add(rl.ra, p[1], p.y or rl.y, p[2])
		end
	end
	add(rl.rb, en[4], en[5], en[6])
	straighten(line, function(p) return p.x, p.y, p.z end)
	if #line < 2 then
		return nil
	end
	rl.line = line
	rl.smooth, rl.bend = fillet(line, BENDS * 2 * rl.r)
	return rl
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
	local ceil, walls, cur = el.ceilings(d.ents), walls_of(d), place.current()
	local rooms = with_tubes and rooms_of(ceil, walls)
	local items, K, made = with_tubes and items_of(d, ceil), {}, {}
	local lists, tubes, verts = {}, 0, 0
	-- (by id: the lanes' order)
	local runs = d.of_type("erun")
	table.sort(runs, function(x, y) return x.id < y.id end)
	-- (Structure's framing: every box, white)
	local cols = S.electrical and E.settings().el_tube_col == 1
	for _, e in ipairs(runs) do
		local a, b, c = d.ents[e.ints.a], d.ents[e.ints.b], d.ents[e.ints.circuit]
		local rl = a and b and with_tubes and E.el_circuit_shown(c) and
				run_line(d, e, walls, rooms, items, ceil, cur, K)
		if rl then
			-- (none: as 2D's, circuit_color(nil))
			rl.col = cols and E.el_circuit_color(c) or WHITE
			made[#made + 1] = rl
		end
	end
	for _, rl in ipairs(made) do
		if finish(rl, K) then
			runs3d[rl.id] = rl
			local list = lists[rl.layout] or {}
			lists[rl.layout] = list
			-- (its first vertex's colour, for a check)
			local v = #list + 7
			sweep(list, rl.smooth, rl.r, rl.col)
			rl.rgb = string.format("%.2f %.2f %.2f", list[v], list[v + 1], list[v + 2])
			tubes = tubes + 1
		end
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
		log:info(string.format("fp runs3d run %s: %s-%s route %d r %d: ends %.0f %.0f, " ..
				"%d points, bend %s, offs %s", tag, el.box_name(d.ents, rl.a),
				el.box_name(d.ents, rl.b), rl.route, rl.r, len3(sub(s[1], at(d.ents[rl.a]))),
				len3(sub(s[#s], at(d.ents[rl.b]))), #rl.line,
				rl.bend and string.format("%.0f", rl.bend) or "none", table.concat(offs, " ")))
		-- [FP_ELEC_RUNS_3D_ROUTE] its tube's first vertex's colour
		local c = d.ents[id] and d.ents[d.ents[id].ints.circuit]
		log:info(string.format("fp runs3d colour %s: %s-%s circuit %d: %s", tag,
				el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b), c and c.ints.number or 0,
				rl.rgb))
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
					"%.1f from a face, far %.1f, sfar %.1f", tag, el.box_name(d.ents, rl.a),
					el.box_name(d.ents, rl.b), rl.route, inside, #l, least, far, sfar))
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
