-- Buildat: apps/floorplanner/main/client_lua/ground.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_GROUND_LEVELS] The ground round the buildings**: each building's
-- (layout group's) ground Y at its bounding box's four corners (layout
-- fields ground_nn, ground_pn, ground_pp, ground_np: -X-Z, +X-Z, +X+Z,
-- -X+Z, on M.ground_of's floor), and the plan's slope beyond per axis
-- side (settings slope_px, slope_nx, slope_pz, slope_nz, tenths of a
-- percent, positive rising away from the building). Here: M.ground_y,
-- the ground's mesh (M.build_ground: a grid following it with a hole
-- under each building's lowest floor), the walker's ground
-- (M.walk_ground) and Exterior's Ground tool and its panel.
-- simplified: not in 2D or the PDF (the 2D ground is flat at 0); no
-- freehand terrain or retaining walls; nothing drawn above the treeline,
-- whose foot is the ground's under the camera
return function(E)
local S, M, geom, magic, panel, place = E.S, E.M, E.geom, E.magic, E.panel, E.place
local tri, V3, W, ground_node, log = E.tri, E.V3, E.W, E.ground_node, E.log
local settings, lit_material, TRI_LISTS = E.settings, E.lit_material, E.TRI_LISTS

local CORNERS = {"ground_nn", "ground_pn", "ground_pp", "ground_np"}
local CORNER_DIRS = {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
-- [FP_FACADE_DROP] The foundation's top, mm below the lowest floor
-- (rebuild.lua), on M.drop_of's floor
local DROP = {"foundation_drop"}
local SIDES = {{"slope_px", 1, 0}, {"slope_nx", -1, 0}, {"slope_pz", 0, 1},
		{"slope_nz", 0, -1}}
-- The blend (1/(d^2 + EPS2)): a box's own surface dominates inside it
-- (its corners exact: another 10 m off weighs 1/1000), two overlapping
-- boxes average (the plan's "the lower" given up: it steps). The mesh
-- does not follow it closely between buildings: what stands on the ground
-- takes the mesh's height (M.ground_at).
local EPS2 = 300 * 300
-- The mesh's tiles (mm), and how far from a box its finer cells reach
local TILE, NEAR, FINE = 25000, 12500, 6250

-- The layout holding a building's fields: its lowest floor with one of
-- them off 0, else its lowest (M.facade_of's rule; E.ground_set clears the
-- others, so one floor holds them); with no fields its lowest, the first
-- made of a level
local function holder(group, fields)
	local best, bk
	for _, l in ipairs(E.doc.of_type("layout")) do
		if l.strs.group == group then
			local set = false
			for _, k in ipairs(fields) do
				set = set or l.ints[k] ~= 0
			end
			local k = (set and 0 or 1e9) + l.ints.y
			if not best or k < bk or k == bk and l.id < best.id then
				best, bk = l, k
			end
		end
	end
	return best
end
-- The layout holding a building's ground corners
function M.ground_of(group)
	return holder(group, CORNERS)
end
-- [FP_FACADE_DROP] The layout holding its foundation_drop (set by
-- E.ground_set on its lowest floor; one set by MCP on another counts too)
function M.drop_of(group)
	return holder(group, DROP)
end

-- The plan's slopes beyond (+X, -X, +Z, -Z) as fractions
local function slopes()
	local st = settings()
	return {st.slope_px / 1000, st.slope_nx / 1000, st.slope_pz / 1000,
		st.slope_nz / 1000}
end

-- The buildings: {group, x0, z0, x1, z1 (their nodes' box in the world),
-- c (the corners, CORNERS' order), floor (the lowest floor's y), holes
-- (that floor's footprint as world triangles, rebuild.lua's)}, and sl
-- (the slopes); made again after M.sites = nil (each rebuild)
function M.ground_sites()
	if M.sites then
		return M.sites
	end
	local by, list, lay, rel = {}, {sl = slopes()}, {}, {}
	for _, l in ipairs(E.doc.of_type("layout")) do
		lay[l.id] = l
	end
	for _, n in ipairs(E.doc.of_type("node")) do
		local l = lay[n.ints.layout]
		if l then
			rel[l.id] = rel[l.id] or place.rel(l.ints, place.WORLD)
			local x, _, z = place.point(rel[l.id], n.ints.x, 0, n.ints.z)
			local s = by[l.strs.group]
			if not s then
				s = {group = l.strs.group, x0 = x, x1 = x, z0 = z, z1 = z, holes = {}}
				by[l.strs.group] = s
				list[#list + 1] = s
			end
			s.x0, s.x1 = math.min(s.x0, x), math.max(s.x1, x)
			s.z0, s.z1 = math.min(s.z0, z), math.max(s.z1, z)
		end
	end
	table.sort(list, function(a, b) return a.group < b.group end)
	for _, s in ipairs(list) do
		local h = M.ground_of(s.group)
		s.c = {}
		for k, f in ipairs(CORNERS) do
			s.c[k] = h.ints[f]
		end
		for _, l in ipairs(E.doc.of_type("layout")) do
			if l.strs.group == s.group then
				s.floor = math.min(s.floor or math.huge, l.ints.y)
			end
		end
	end
	M.sites = list
	return list
end

-- One building's surface at x, z: bilinear in its box, past a side the
-- side's edge at that side's slope, past a corner both; and how far x, z
-- is from the box
local function site_y(s, x, z, sl)
	local cx, cz = math.max(s.x0, math.min(s.x1, x)), math.max(s.z0, math.min(s.z1, z))
	local u = s.x1 > s.x0 and (cx - s.x0) / (s.x1 - s.x0) or 0
	local v = s.z1 > s.z0 and (cz - s.z0) / (s.z1 - s.z0) or 0
	local c = s.c
	local y = (c[1] * (1 - u) + c[2] * u) * (1 - v) + (c[4] * (1 - u) + c[3] * u) * v
	y = y + (x > s.x1 and (x - s.x1) * sl[1] or x < s.x0 and (s.x0 - x) * sl[2] or 0) +
			(z > s.z1 and (z - s.z1) * sl[3] or z < s.z0 and (s.z0 - z) * sl[4] or 0)
	return y, (x - cx) * (x - cx) + (z - cz) * (z - cz)
end

-- **The ground's Y (mm) at world x, z**: the buildings' surfaces blended
-- by 1/(d^2 + EPS2), d from each box (0 inside it): in a box its own,
-- overlapping boxes averaged, no step anywhere; 0 with no building
function M.ground_y(x, z)
	local sites = M.ground_sites()
	local ws, wy = 0, 0
	for _, s in ipairs(sites) do
		local y, d2 = site_y(s, x, z, sites.sl)
		local w = 1 / (d2 + EPS2)
		ws, wy = ws + w, wy + w * y
	end
	return ws > 0 and wy / ws or 0
end

-- The building whose lowest floor's footprint x, z (world) is in
local function site_under(x, z)
	for _, s in ipairs(M.ground_sites()) do
		if x >= s.x0 - 2000 and x <= s.x1 + 2000 and z >= s.z0 - 2000 and z <= s.z1 + 2000 then
			for _, t in ipairs(s.holes) do
				if geom.point_in_polygon(x, z, t) then
					return s
				end
			end
		end
	end
	return nil
end

-- What stands at world x, z stands on (mm): the lawn as drawn, or over a
-- building's lowest floor (its footprint, a hole in the lawn) that floor
function M.stand_y(x, z)
	local s = site_under(x, z)
	return s and s.floor or M.ground_at(x, z)
end

-- The walker's ground at x, z of the current layout's frame, in that
-- frame: the ground's, or over a building's lowest floor its floor (the
-- floors stand on that; a basement under the ground is walked in)
function M.walk_ground(x, z)
	local cur = place.current()
	local wx, _, wz = place.point(place.rel(cur, place.WORLD), x, 0, z)
	return M.stand_y(wx, wz) - cur.y
end

-- The current layout's x, z the cursor's ray meets the ground at, and
-- the ground's Y there in that frame: marched along the ray in growing
-- steps, then halved down to under a millimetre; a ray that never meets
-- it within the ground's disc (200 m) takes the floor's plane
-- (ray_at_height); over a footprint its floor (M.stand_y)
function M.cursor_ground()
	local cur = place.current()
	local r = place.rel(cur, place.WORLD)
	local o, d = E.cursor_ray()
	local function above(t)
		local x, y, z = (o.x + d.x * t) * 1000, (o.y + d.y * t) * 1000, (o.z + d.z * t) * 1000
		local wx, _, wz = place.point(r, x, 0, z)
		local h = M.stand_y(wx, wz) - cur.y
		return y - h, x, z, h
	end
	local t0, t, dt = 0, 0, 0.1
	if above(0) > 0 then
		while t < 200 do
			t0, t, dt = t, t + dt, dt * 1.15
			if above(t) <= 0 then
				for _ = 1, 30 do
					local m = (t0 + t) / 2
					if above(m) > 0 then
						t0 = m
					else
						t = m
					end
				end
				local _, x, z, h = above(t)
				return x, z, h
			end
		end
	end
	local x, z = E.ray_at_height(0)
	return x, z, 0
end

-- What an object or a voxel volume put in at x, z of the current layout
-- in Exterior in 3D stands at over its floor: M.stand_y there (a plain
-- offset after: changing the ground moves nothing), within main.cpp's
-- range (a notice when not); nil elsewhere
function M.exterior_offset(x, z)
	if S.mode ~= "exterior" or S.view == "2d" then
		return nil
	end
	local cur = place.current()
	local wx, _, wz = place.point(place.rel(cur, place.WORLD), x, 0, z)
	local v = math.floor(M.stand_y(wx, wz) - cur.y + 0.5)
	if math.abs(v) > 20000 then
		v = math.max(-20000, math.min(20000, v))
		E.doc.notice("The ground is over 20 m from the floor: put at " .. v .. " mm")
	end
	return v
end

-- The record of the holes' triangles for one floor (rebuild.lua: the
-- lowest one's walls' and rooms' outlines, in its frame r)
function M.ground_hole(group, pts, r)
	local s
	for _, q in ipairs(M.ground_sites()) do
		s = q.group == group and q or s
	end
	if not s or #pts < 3 then
		return
	end
	local w, axis = {}, true
	for k, p in ipairs(pts) do
		local x, _, z = place.point(r, p[1], 0, p[2])
		w[k] = {x, z}
	end
	for k, p in ipairs(w) do
		local q = w[k % #w + 1]
		axis = axis and (math.abs(p[1] - q[1]) < 0.5 or math.abs(p[2] - q[2]) < 0.5)
	end
	-- (axis: its edges on the plan's axes, build_tile's cheap way)
	for _, t in ipairs(geom.triangulate(w)) do
		s.holes[#s.holes + 1] = {w[t[1]], w[t[2]], w[t[3]], axis = axis}
	end
end

-- The holes of a floor's closed wall loops, rooms or not (a garage of
-- walls alone): its standing walls' graph less its dead ends, each part's
-- outer boundary (walked from its leftmost node turning always the one
-- way, then the other: the larger)
-- simplified: two loops joined by a wall walk as one outline through it,
-- which may triangulate as nothing
function M.ground_loops(layout, group, r)
	local doc, adj, n = E.doc, {}, 0
	for _, w in ipairs(doc.of_type("wall")) do
		local a, b = doc.ents[w.ints.a], doc.ents[w.ints.b]
		if w.ints.hang == 0 and a and b and a.ints.layout == layout then
			adj[a.id], adj[b.id] = adj[a.id] or {}, adj[b.id] or {}
			adj[a.id][b.id], adj[b.id][a.id] = true, true
			n = n + 1
		end
	end
	local function degree(id)
		local k = 0
		for _ in pairs(adj[id]) do
			k = k + 1
		end
		return k
	end
	local pruned = true
	while pruned do
		pruned = false
		for id, nb in pairs(adj) do
			if degree(id) <= 1 then
				for o in pairs(nb) do
					adj[o][id] = nil
				end
				adj[id], pruned = nil, true
			end
		end
	end
	local function pos(id)
		return doc.ents[id].ints.x, doc.ents[id].ints.z
	end
	local seen = {}
	for id in pairs(adj) do
		if not seen[id] then
			-- The part, and its leftmost node
			local stack, start = {id}, id
			seen[id] = true
			while #stack > 0 do
				local c = table.remove(stack)
				local cx, cz = pos(c)
				local sx, sz = pos(start)
				if cx < sx or cx == sx and cz < sz then
					start = c
				end
				for o in pairs(adj[c]) do
					if not seen[o] then
						seen[o] = true
						stack[#stack + 1] = o
					end
				end
			end
			local best, ba = nil, 0
			for _, sign in ipairs({1, -1}) do
				local sx, sz = pos(start)
				local px, pz, cur, pts = sx - 1, sz, start, {}
				for _ = 1, 2 * n + 2 do
					local cx, cz = pos(cur)
					pts[#pts + 1] = {cx, cz}
					local back = math.atan2(pz - cz, px - cx)
					local nxt, na
					for o in pairs(adj[cur]) do
						local ox, oz = pos(o)
						local a = sign * (math.atan2(oz - cz, ox - cx) - back) % (2 * math.pi)
						if a == 0 then
							a = 2 * math.pi
						end
						if not nxt or a < na then
							nxt, na = o, a
						end
					end
					px, pz, cur = cx, cz, nxt
					if cur == start then
						local a = geom.area(pts)
						if a > ba then
							best, ba = pts, a
						end
						break
					end
				end
			end
			if best then
				if not geom.is_ccw(best) then
					local rev = {}
					for k = #best, 1, -1 do
						rev[#rev + 1] = best[k]
					end
					best = rev
				end
				M.ground_hole(group, best, r)
			end
		end
	end
end

-- After a rebuild made the holes: the mesh's cache dropped when what it is
-- made of changed (M.ground_ver), then the mesh
function M.ground_rebuilt()
	local sites = M.ground_sites()
	local t = {table.concat(sites.sl, " ")}
	for _, s in ipairs(sites) do
		local h = 0
		for _, q in ipairs(s.holes) do
			h = h + q[1][1] + 3 * q[1][2] + 5 * q[2][1] + 7 * q[3][2] + 11 * q[3][1]
		end
		t[#t + 1] = table.concat({s.x0, s.z0, s.x1, s.z1, s.floor, #s.holes, h,
			table.concat(s.c, " ")}, " ")
	end
	local sig = table.concat(t, ";")
	-- (not during a drag: a node's drags rebuild every frame; the tiles
	-- kept, the hole lagging, until the rebuild after it)
	-- simplified: a camera step mid-drag makes its new edge tiles from the
	-- new outline beside the kept ones; the rebuild after evens them
	-- simplified: the foundations built mid-drag meet the kept tiles, the
	-- old lawn, until the rebuild after
	M.ground_stale = sig ~= M.ground_sig and S.drag and true
	if sig ~= M.ground_sig and not S.drag then
		M.ground_sig, M.ground_ver, M.ground_tiles = sig, (M.ground_ver or 0) + 1, {}
	end
	M.build_ground()
end

-- A tile's lines (its cells' edges) along X and Z and the holes over it:
-- its edges, or near a box (NEAR) every FINE, each box's edges and each
-- square outline's corners (its cells in it or out of it whole)
local function tile_lines(i, j)
	local x0, z0 = i * TILE, j * TILE
	local x1, z1 = x0 + TILE, z0 + TILE
	local xs, zs, holes = {x0, x1}, {z0, z1}, {}
	local sites = M.ground_sites()
	for _, s in ipairs(sites) do
		if s.x0 - NEAR < x1 and s.x1 + NEAR > x0 and s.z0 - NEAR < z1 and
				s.z1 + NEAR > z0 then
			if #xs == 2 then
				for k = FINE, TILE - FINE, FINE do
					xs[#xs + 1], zs[#zs + 1] = x0 + k, z0 + k
				end
			end
			xs[#xs + 1], xs[#xs + 2], zs[#zs + 1], zs[#zs + 2] = s.x0, s.x1, s.z0, s.z1
			for _, t in ipairs(s.holes) do
				local a, b = math.min(t[1][1], t[2][1], t[3][1]), math.max(t[1][1], t[2][1], t[3][1])
				local c, d = math.min(t[1][2], t[2][2], t[3][2]), math.max(t[1][2], t[2][2], t[3][2])
				if a < x1 and b > x0 and c < z1 and d > z0 then
					holes[#holes + 1] = {t, a, b, c, d}
					for k = 1, t.axis and 3 or 0 do
						xs[#xs + 1], zs[#zs + 1] = t[k][1], t[k][2]
					end
				end
			end
		end
	end
	local function lines(v, lo, hi)
		table.sort(v)
		local out = {}
		for _, x in ipairs(v) do
			if x >= lo and x <= hi and (#out == 0 or x - out[#out] > 5) then
				out[#out + 1] = x
			end
		end
		return out
	end
	return lines(xs, x0, x1), lines(zs, z0, z1), holes
end

-- One tile's triangles (12 numbers a vertex, as tri() makes them) and
-- their middles: its cells (tile_lines), the holes cut out, clipped to
-- the disc by clip ({nx, nz, d}) when given. An edge cell takes in the
-- points its neighbour tile has on their edge (a fan from its middle), so
-- that no slit opens where the neighbour's edge bends.
local function build_tile(i, j, col, clip)
	local x0, z0 = i * TILE, j * TILE
	local x1, z1 = x0 + TILE, z0 + TILE
	local xs, zs, holes = tile_lines(i, j)
	-- (the neighbours' points on each edge: -X, +X along Z; -Z, +Z along X)
	local _, nl = tile_lines(i - 1, j)
	local _, nr = tile_lines(i + 1, j)
	local nb = tile_lines(i, j - 1)
	local nt = tile_lines(i, j + 1)
	local list, mids, ys = {}, {}, {}
	TRI_LISTS[list] = list
	-- (the grid's points' Y once each)
	local function y_at(x, z)
		local row = ys[x]
		if not row then
			row = {}
			ys[x] = row
		end
		local y = row[z]
		if not y then
			y = M.ground_y(x, z)
			row[z] = y
		end
		return y
	end
	local function put(a, b, c)
		local p = {}
		for k, q in ipairs({a, b, c}) do
			p[k] = {q[1], y_at(q[1], q[2]), q[2]}
		end
		local ux, uy, uz = p[2][1] - p[1][1], p[2][2] - p[1][2], p[2][3] - p[1][3]
		local vx, vy, vz = p[3][1] - p[1][1], p[3][2] - p[1][2], p[3][3] - p[1][3]
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
		local l = math.sqrt(nx * nx + ny * ny + nz * nz)
		if l <= 0 then
			return
		end
		if ny < 0 then
			l = -l
		end
		tri(list, V3(W(p[1][1]), W(p[1][2]), W(p[1][3])), V3(W(p[2][1]), W(p[2][2]),
				W(p[2][3])), V3(W(p[3][1]), W(p[3][2]), W(p[3][3])),
				V3(nx / l, ny / l, nz / l), col)
		mids[#mids + 1] = {(a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3}
	end
	-- The points of v strictly between a and b, from a to b
	local function between(v, a, b, fixed, along_x, pts)
		local lo, hi = math.min(a, b), math.max(a, b)
		local from, to, step = 1, #v, 1
		if a > b then
			from, to, step = #v, 1, -1
		end
		for k = from, to, step do
			if v[k] > lo + 5 and v[k] < hi - 5 then
				pts[#pts + 1] = along_x and {v[k], fixed} or {fixed, v[k]}
			end
		end
	end
	for a = 1, #xs - 1 do
		local cx0, cx1 = xs[a], xs[a + 1]
		for b = 1, #zs - 1 do
			local cz0, cz1 = zs[b], zs[b + 1]
			-- (counter-clockwise: -Z edge, +X, +Z, -X)
			local pts = {{cx0, cz0}}
			if b == 1 then
				between(nb, cx0, cx1, z0, true, pts)
			end
			pts[#pts + 1] = {cx1, cz0}
			if a == #xs - 1 then
				between(nr, cz0, cz1, x1, false, pts)
			end
			pts[#pts + 1] = {cx1, cz1}
			if b == #zs - 1 then
				between(nt, cx1, cx0, z1, true, pts)
			end
			pts[#pts + 1] = {cx0, cz1}
			if a == 1 then
				between(nl, cz1, cz0, x0, false, pts)
			end
			if clip then
				pts = geom.clip(pts, {}, clip[1], clip[2], clip[3])
			end
			-- A square outline's cell by its middle, others' cut by geom.minus
			local hs, mx, mz, gone = {}, (cx0 + cx1) / 2, (cz0 + cz1) / 2, false
			for _, h in ipairs(holes) do
				if h[2] < cx1 and h[3] > cx0 and h[4] < cz1 and h[5] > cz0 then
					if not h[1].axis then
						hs[#hs + 1] = h[1]
					elseif geom.point_in_polygon(mx, mz, h[1]) then
						gone = true
						break
					end
				end
			end
			if #pts >= 3 and not gone then
				if #hs == 0 and #pts > 4 and not clip then
					local m = {mx, mz}
					for k = 1, #pts do
						put(m, pts[k], pts[k % #pts + 1])
					end
				else
					for _, q in ipairs(#hs > 0 and geom.minus(pts, hs) or {pts}) do
						for _, t in ipairs(geom.triangulate(q)) do
							put(q[t[1]], q[t[2]], q[t[3]])
						end
					end
				end
			end
		end
	end
	TRI_LISTS[list] = nil
	return {list = list, mids = mids, col = col}
end

-- **The ground's height (mm) at world x, z as drawn**: the mesh's
-- triangle there in its tile (made now when not yet), barycentric;
-- M.ground_y where there is none (in a hole), or nil when strict
function M.ground_at(x, z, strict)
	M.ground_tiles = M.ground_tiles or {}
	local i, j = math.floor(x / TILE), math.floor(z / TILE)
	local k = i .. "," .. j
	local t = M.ground_tiles[k]
	if not t then
		local occ, occ_fn = M.tri_occ, M.tri_occ_fn
		M.tri_occ, M.tri_occ_fn = nil, nil
		t = build_tile(i, j, M.ground_col_v or E.WHITE)
		M.tri_occ, M.tri_occ_fn = occ, occ_fn
		t.ck = M.ground_col
		M.ground_tiles[k] = t
	end
	local l, px, pz = t.list, x / 1000, z / 1000
	for o = 0, #l - 36, 36 do
		local ax, az, bx, bz = l[o + 1], l[o + 3], l[o + 13], l[o + 15]
		local cx, cz = l[o + 25], l[o + 27]
		if px >= math.min(ax, bx, cx) - 1e-6 and px <= math.max(ax, bx, cx) + 1e-6 and
				pz >= math.min(az, bz, cz) - 1e-6 and pz <= math.max(az, bz, cz) + 1e-6 then
			local d = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
			if d ~= 0 then
				local u = ((bz - cz) * (px - cx) + (cx - bx) * (pz - cz)) / d
				local w = ((cz - az) * (px - cx) + (ax - cx) * (pz - cz)) / d
				if u >= -1e-6 and w >= -1e-6 and u + w <= 1 + 1e-6 then
					return (u * l[o + 2] + w * l[o + 14] + (1 - u - w) * l[o + 26]) * 1000
				end
			end
		end
	end
	if strict then
		return nil
	end
	return M.ground_y(x, z)
end


-- The ground: the plain grey, or under PBR the season's colour in its own
-- palette row ([FP_DAYLIGHT]). In 3D the tiles of TILE following
-- M.ground_y over a disc of 200 m round the camera, whose edge is where
-- the sky's treeline stands (PhysicalSky.glsl, TREE_DISTANCE): kept
-- (M.ground_tiles) until the buildings or the slopes change, put
-- together again as the camera crosses 10 m squares, the edge's tiles cut
-- to the disc then; in 2D flat at 0. The node is the world's frame in the
-- current layout's. Every frame: a key compared.
-- (M.ground_tris: the 3D mesh's triangles' middles {x, z}, for a check;
-- M.ground_log: log each mesh's time)
function M.build_ground()
	if not M.ground_row then
		return
	end
	-- (a drag's end: what it left out)
	if M.ground_stale and not S.drag then
		M.ground_stale = false
		return M.ground_rebuilt()
	end
	local pbr = M.pbr_now()
	-- The technical plan look's ground darker than its floors
	local tech = S.view == "2d" and S.plan_look == 2
	local flat = S.view == "2d"
	local cur = place.current()
	local R, STEP = 200000, 10000
	local cx, cz = 0, 0
	local wr = place.rel(place.WORLD, cur)
	if not flat then
		local wx, _, wz = place.point(place.rel(cur, place.WORLD), S.pos.x * 1000, 0,
				S.pos.z * 1000)
		cx, cz = math.floor(wx / STEP + 0.5) * STEP, math.floor(wz / STEP + 0.5) * STEP
	end
	local key = string.format("%s %s %s %s %d %d %d %d %d %d %d", tostring(pbr),
			tostring(M.ground_row), tostring(tech), tostring(flat), cx, cz,
			M.ground_ver or 0, cur.x, cur.y, cur.z, cur.yaw)
	if key == M.ground_key then
		return
	end
	local t0 = buildat.get_time_us()
	M.ground_key = key
	ground_node.position = magic.Vector3(W(wr.x), W(wr.y), W(wr.z))
	ground_node.rotation = magic.Quaternion(0, wr.yaw, 0)
	-- The trees' foot (rebuild.lua's apply_daylight): the ground's under
	-- the camera, in the current layout's frame
	M.tree_ground = W((flat and 0 or M.ground_y(cx, cz)) + wr.y)
	-- [FP_TREELINE_SLOPE] And over it the ground's at the disc's edge in
	-- the sky's 8 directions (PhysicalSky.glsl's cTreeFoot0/1), in the
	-- current layout's frame: angle -pi + i * pi / 4 from +X toward +Z.
	-- simplified: the directions are the current layout's (the sky turns
	-- with it), so a turned layout's feet are taken along its own axes;
	-- checked with an unturned one only
	-- round the disc's middle (cx, cz)
	local feet = {}
	local mx, _, mz = place.point(place.rel(place.WORLD, cur), cx, 0, cz)
	for i = 0, 7 do
		local a = -math.pi + i * math.pi / 4
		local fy = 0
		if not flat then
			local wx, _, wz = place.point(place.rel(cur, place.WORLD),
					mx + math.cos(a) * R, 0, mz + math.sin(a) * R)
			fy = W(M.ground_y(wx, wz) + wr.y) - M.tree_ground
		end
		feet[i + 1] = fy
	end
	M.tree_feet = feet
	local col = pbr and M.ground_row or tech and magic.Color(0.6, 0.6, 0.6) or
			magic.Color(0.85, 0.85, 0.83)
	M.ground_col_v = col
	-- (the tiles' colour is in their numbers)
	local ck = pbr and tostring(M.ground_row) or tech and "tech" or "plain"
	if M.ground_col ~= ck then
		M.ground_col, M.ground_tiles = ck, {}
	end
	M.ground_tiles = M.ground_tiles or {}
	local list, mids, made = {}, {}, 0
	local function add(t)
		local n = #list
		for k = 1, #t.list do
			list[n + k] = t.list[k]
		end
		for _, m in ipairs(t.mids) do
			mids[#mids + 1] = m
		end
	end
	if flat then
		local occ, occ_fn = M.tri_occ, M.tri_occ_fn
		M.tri_occ, M.tri_occ_fn = nil, nil
		TRI_LISTS[list] = list
		local function P(x, y)
			return V3(W(x), 0, W(y))
		end
		tri(list, P(-R, -R), P(R, R), P(R, -R), M.UP3, col)
		tri(list, P(-R, -R), P(-R, R), P(R, R), M.UP3, col)
		TRI_LISTS[list] = nil
		M.tri_occ, M.tri_occ_fn = occ, occ_fn
	else
		local occ, occ_fn = M.tri_occ, M.tri_occ_fn
		M.tri_occ, M.tri_occ_fn = nil, nil
		for i = math.floor((cx - R) / TILE), math.floor((cx + R) / TILE) do
			for j = math.floor((cz - R) / TILE), math.floor((cz + R) / TILE) do
				local x0, z0 = i * TILE, j * TILE
				local nx = math.max(x0, math.min(x0 + TILE, cx)) - cx
				local nz = math.max(z0, math.min(z0 + TILE, cz)) - cz
				if nx * nx + nz * nz < R * R then
					local fx = math.max(math.abs(x0 - cx), math.abs(x0 + TILE - cx))
					local fz = math.max(math.abs(z0 - cz), math.abs(z0 + TILE - cz))
					if fx * fx + fz * fz > R * R then
						-- On the disc's edge: cut square to the direction out
						local mx, mz = x0 + TILE / 2 - cx, z0 + TILE / 2 - cz
						local l = geom.len(mx, mz)
						add(build_tile(i, j, col, {mx / l, mz / l, mx / l * cx + mz / l * cz + R}))
					else
						local k = i .. "," .. j
						local t = M.ground_tiles[k]
						if not t or t.ck ~= ck then
							t = build_tile(i, j, col)
							t.ck = ck
							M.ground_tiles[k], made = t, made + 1
						end
						add(t)
					end
				end
			end
		end
		M.tri_occ, M.tri_occ_fn = occ, occ_fn
		-- (tiles past ~300 m dropped: ground_at made them for far points)
		for k in pairs(M.ground_tiles) do
			local i, j = k:match("^(-?%d+),(-?%d+)$")
			local dx, dz = (tonumber(i) + 0.5) * TILE - cx, (tonumber(j) + 0.5) * TILE - cz
			if dx * dx + dz * dz > 300000 * 300000 then
				M.ground_tiles[k] = nil
			end
		end
	end
	M.ground_tris = mids
	buildat.set_triangle_geometry(ground_node, list)
	local g = ground_node:GetComponent("CustomGeometry")
	g:SetMaterial(0, lit_material)
	g.castShadows = false
	-- [FP_LAMP_ROOMS] In no room: lit by the lamps outside (M.OUTSIDE)
	g.lightMask = 128
	if M.ground_log then
		log:info(string.format("fp_ground: mesh %.1f ms tris %d tiles made %d",
				(buildat.get_time_us() - t0) / 1000, #list / 36, made))
	end
end

-- The compass point of a direction on the plan's axes, north rounded to
-- the nearest axis (labels only: the data is by axis)
local function point_of(dx, dz)
	local n = math.floor(settings().north / 90 + 0.5) * 90 % 360
	return M.daylight.compass(n, dx, dz)
end

-- The Ground panel's edit, as the panel sends it: a corner of the current
-- layout's building or a slope of the plan's (field: a CORNERS, DROP or
-- SIDES name, v: mm or tenths of a percent). A corner goes on
-- M.ground_of's floor with its other corners, the drop on the building's
-- lowest floor, and off the building's other floors, in one edit (as
-- M.facade_ops)
function E.ground_set(field, v)
	if field:sub(1, 6) == "slope_" then
		E.send({{op = "set", ent = {id = E.doc.settings().id,
				ints = {[field] = math.max(-100, math.min(100, v))}}}})
		return
	end
	local l = E.doc.ents[S.layout]
	if not l then
		return
	end
	local fields = field == DROP[1] and DROP or CORNERS
	local h = fields == DROP and holder(l.strs.group, {}) or M.ground_of(l.strs.group)
	local ops = {}
	for _, o in ipairs(E.doc.of_type("layout")) do
		if o.strs.group == l.strs.group then
			local ints, any = {}, false
			for _, f in ipairs(fields) do
				local want = o == h and (f == field and v or o.ints[f]) or 0
				if o.ints[f] ~= want then
					ints[f], any = want, true
				end
			end
			if any then
				ops[#ops + 1] = {op = "set", ent = {id = o.id, ints = ints}}
			end
		end
	end
	if #ops > 0 then
		E.send(ops)
	end
end

-- Exterior's Ground tool: nothing in the view, its panel the building's
-- corners and the plan's slopes
E.tools.ground = {label = "Ground"}

function E.ground_props(props, heading)
	local l = E.doc.ents[S.layout]
	if not l then
		return
	end
	local h = M.ground_of(l.strs.group)
	heading("Ground round " .. l.strs.group)
	local seen = {}
	for k, f in ipairs(CORNERS) do
		local d = CORNER_DIRS[k]
		local p = point_of(d[1], d[2])
		seen[#seen + 1] = p
		panel.field(props, "Corner " .. p .. " mm", h.ints[f], function(t)
			local v = tonumber(t)
			if v and math.abs(v) < 1e8 then
				E.ground_set(f, math.floor(v + 0.5))
			end
		end)
	end
	panel.label(props, "(its absolute Y; the floors stand as they are)")
	local st = settings()
	for _, sd in ipairs(SIDES) do
		local p = point_of(sd[2], sd[3])
		seen[#seen + 1] = p
		panel.field(props, "Slope " .. p .. " %", st[sd[1]] / 10, function(t)
			local v = tonumber(t)
			if v and v == v then
				E.ground_set(sd[1], math.floor(v * 10 + 0.5))
			end
		end)
	end
	panel.label(props, "(beyond the buildings, + rising away, -10..10)")
	-- The foundation's material, on the building's lowest floors (rebuild.lua
	-- draws one under each at the lowest Y, each in its own)
	local low, lows = math.huge, {}
	for _, o in ipairs(E.doc.of_type("layout")) do
		if o.strs.group == l.strs.group and o.ints.y <= low then
			if o.ints.y < low then
				low, lows = o.ints.y, {}
			end
			lows[#lows + 1] = o
		end
	end
	local fid = lows[1].ints.mat_foundation
	local fm = E.doc.ents[fid]
	local txt = fid == 0 and "none" or fm and "'" .. fm.strs.name .. "' #" .. fid or
			"#" .. fid
	for _, o in ipairs(lows) do
		txt = o.ints.mat_foundation == fid and txt or "mixed"
	end
	panel.label(props, "Foundation: " .. txt)
	log:info("fp_ground: foundation " .. txt)
	local function found(v)
		local ops = {}
		for _, o in ipairs(lows) do
			ops[#ops + 1] = {op = "set", ent = {id = o.id, ints = {mat_foundation = v}}}
		end
		E.send(ops)
	end
	panel.button(props, "Foundation: the palette entry", function()
		found(E.default_material())
	end)
	panel.button(props, "Foundation: none", function() found(0) end)
	-- [FP_FACADE_DROP] (0..5000 as the server's schema)
	local drop = M.drop_of(l.strs.group).ints.foundation_drop
	panel.field(props, "Foundation top mm", drop, function(t)
		local v = tonumber(t)
		if v and v >= 0 and v <= 5000 then
			E.ground_set("foundation_drop", math.floor(v + 0.5))
		end
	end)
	panel.label(props, "(below the floor, the facade down to it)")
	log:info("fp_ground: drop " .. drop)
	log:info("fp_ground: panel " .. table.concat(seen, " "))
end

-- For a check (ground_check.sh): "event fp_ground make": on the current
-- layout a 10 x 6 m house (0,0 to 10000,6000, a room) whose ground is
-- -600 at -X and 1400 at +X (a hillside); a building "Cellar" at x 20000
-- (a 4 x 4 m room, its floor at -2700, its ground 0); an L "Ell" (40000,
-- 20000 to 50000,30000 less its +X+Z quarter; its ground 0 at -X, 1000
-- at +X) with a "Shed" in its notch (46000,26000 to 49000,29000, ground
-- 300); a "Garage" of four walls and no room (60000,0 to 64000,4000,
-- ground -400); slopes +X 10, -X -5, +Z 2, -Z -3 %. "event fp_ground
-- many": ten 8 x 8 m houses in two rows at x 100000, 15 m apart.
-- "event fp_ground set <field> <v>": E.ground_set ("north": the plan's).
-- "event fp_ground y|walk <x> <z> ...": "fp_ground: y|walk <M.ground_y|
-- M.walk_ground> ..." (mm, rounded). "event fp_ground in <x0> <z0> <x1>
-- <z1> ...": "fp_ground: in <the 3D ground's triangles' middles in each
-- rectangle> ...". "event fp_ground": "fp_ground: found <the lowest
-- floors' walls' foundation depth, by wall: ax,az-bx,bz=depth; ...> tris
-- <the 3D ground's> objects <x,z,offset of each instance> mats <the
-- foundations'> drops <[FP_FACADE_DROP] the walls' outside faces'
-- bottom, by wall> tops <their foundation's top under the floor>". "event fp_ground
-- door": a door on the house's -X wall at 3000 and that wall Red both
-- sides, the house's foundation Blue. "event fp_ground twin [drop]": a
-- second floor at the current one's Y (its foundation_drop). Any of them
-- turns M.ground_log on.
magic.SubscribeToEvent("command_seq:fp_ground", function(_, d)
	local doc = E.doc
	M.ground_log = true
	local p = d:GetString("Param")
	local v = {}
	for w in p:gmatch("%S+") do
		v[#v + 1] = w
	end
	local mat
	local ops = {}
	local function loop(pts, lay, room)
		local n = {}
		for k, q in ipairs(pts) do
			n[k] = doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
					ints = {layout = lay, x = q[1], z = q[2]}}}
		end
		for k = 1, #n do
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(),
					type = "wall", ints = {a = n[k], b = n[k % #n + 1], thickness = 200,
					mat_left = mat, mat_right = mat}}}
		end
		if room ~= false then
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "room",
					ints = {mat_floor = mat, mat_ceiling = mat}, strs = {name = "Room"},
					lists = {nodes = n}}}
		end
	end
	local function building(name, y, c)
		local id = doc.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = id, type = "layout",
				ints = {y = y, ground_nn = c[1], ground_pn = c[2], ground_pp = c[3],
				ground_np = c[4]}, strs = {name = name, group = name}}}
		return id
	end
	if v[1] == "make" or v[1] == "many" then
		mat = doc.placeholder()
		ops[1] = {op = "create", ent = {id = mat, type = "palette",
				ints = {kind = 0, base = 0xc0c0c0}, strs = {name = "Concrete"}}}
	end
	if v[1] == "make" then
		local cur = doc.ents[S.layout]
		ops[#ops + 1] = {op = "set", ent = {id = cur.id, ints = {ground_nn = -600,
				ground_np = -600, ground_pn = 1400, ground_pp = 1400}}}
		ops[#ops + 1] = {op = "set", ent = {id = doc.settings().id, ints = {slope_px = 100,
				slope_nx = -50, slope_pz = 20, slope_nz = -30}}}
		local cel = doc.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = cel, type = "layout",
				ints = {x = 20000, y = -2700, z = 0}, strs = {name = "Cellar",
				group = "Cellar"}}}
		loop({{0, 0}, {10000, 0}, {10000, 6000}, {0, 6000}}, cur.id)
		loop({{0, 0}, {4000, 0}, {4000, 4000}, {0, 4000}}, cel)
		loop({{40000, 20000}, {50000, 20000}, {50000, 25000}, {45000, 25000},
				{45000, 30000}, {40000, 30000}}, building("Ell", 0, {0, 1000, 1000, 0}))
		loop({{46000, 26000}, {49000, 26000}, {49000, 29000}, {46000, 29000}},
				building("Shed", 0, {300, 300, 300, 300}))
		loop({{60000, 0}, {64000, 0}, {64000, 4000}, {60000, 4000}},
				building("Garage", 0, {-400, -400, -400, -400}), false)
	elseif v[1] == "twin" then
		-- a second floor of the current building at its Y (a room at 1..2 m)
		local cur, id = doc.ents[S.layout], doc.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = id, type = "layout",
				ints = {x = cur.ints.x, y = cur.ints.y, z = cur.ints.z,
				foundation_drop = tonumber(v[2]) or 0},
				strs = {name = "Twin", group = cur.strs.group}}}
		loop({{1000, 1000}, {2000, 1000}, {2000, 2000}, {1000, 2000}}, id)
	elseif v[1] == "door" then
		-- [FP_FACADE_DROP] the house's -X wall (0,6000 to 0,0) Red, a door
		-- in it at 3000; the house's foundation Blue
		local red, blue = doc.placeholder(), doc.placeholder()
		ops[1] = {op = "create", ent = {id = red, type = "palette",
				ints = {kind = 0, base = 0xc03030}, strs = {name = "Red"}}}
		ops[5] = {op = "create", ent = {id = blue, type = "palette",
				ints = {kind = 0, base = 0x3050d0}, strs = {name = "Blue"}}}
		ops[6] = {op = "set", ent = {id = S.layout, ints = {mat_foundation = blue}}}
		for _, w in ipairs(doc.of_type("wall")) do
			local a, b = doc.ents[w.ints.a], doc.ents[w.ints.b]
			if a.ints.layout == S.layout and a.ints.x == 0 and a.ints.z == 6000 and
					b.ints.x == 0 and b.ints.z == 0 then
				local dd = doc.placeholder()
				ops[2] = {op = "set", ent = {id = w.id, ints = {mat_left = red, mat_right = red}}}
				ops[3] = {op = "create", ent = {id = dd, type = "definition",
						ints = {kind = E.KIND.door, w = 900, h = 2100}}}
				ops[4] = {op = "create", ent = {id = doc.placeholder(), type = "instance",
						ints = {def = dd, host = w.id, along = 3000}}}
			end
		end
	elseif v[1] == "many" then
		for k = 0, 9 do
			local x, z = 100000 + (k % 5) * 15000, (k < 5 and 0 or 15000)
			loop({{x, z}, {x + 8000, z}, {x + 8000, z + 8000}, {x, z + 8000}},
					building("House " .. k, 0, {k * 100, -k * 50, k * 80, 0}))
		end
	end
	if #ops > 0 then
		E.send(ops, function(err)
			log:info("fp_ground: made " .. err)
		end)
		return
	end
	local function nums(f)
		local out = {}
		for k = 2, #v - 1, 2 do
			out[#out + 1] = math.floor(f(tonumber(v[k]), tonumber(v[k + 1])) + 0.5)
		end
		return table.concat(out, " ")
	end
	if v[1] == "set" and v[2] == "north" then
		E.send({{op = "set", ent = {id = doc.settings().id, ints = {north = tonumber(v[3])}}}},
				function() E.refresh_panels() end)
	elseif v[1] == "set" then
		E.ground_set(v[2], tonumber(v[3]))
	elseif v[1] == "walk" then
		log:info("fp_ground: walk " .. nums(M.walk_ground))
	elseif v[1] == "mesh" then
		-- (the built mesh's height at x, z: its triangle there, barycentric;
		-- -99999 none)
		log:info("fp_ground: mesh y " .. nums(function(x, z)
			return M.ground_at(x, z)
		end))
	elseif v[1] == "y" then
		log:info("fp_ground: y " .. nums(M.ground_y))
	elseif v[1] == "feet" then
		-- [FP_TREELINE_SLOPE] the treeline's foot in its 8 directions, mm
		local out = {}
		for i, f in ipairs(M.tree_feet or {}) do
			out[i] = math.floor((M.tree_ground + f) * 1000 + 0.5)
		end
		log:info("fp_ground: feet " .. table.concat(out, " "))
	elseif v[1] == "in" then
		local out = {}
		for k = 2, #v - 3, 4 do
			local x0, z0, x1, z1 = tonumber(v[k]), tonumber(v[k + 1]), tonumber(v[k + 2]),
					tonumber(v[k + 3])
			local n = 0
			for _, c in ipairs(M.ground_tris or {}) do
				if c[1] > x0 and c[1] < x1 and c[2] > z0 and c[2] < z1 then
					n = n + 1
				end
			end
			out[#out + 1] = n
		end
		log:info("fp_ground: in " .. table.concat(out, " "))
	else
		local function by_wall(t)
			local out = {}
			for id, mm in pairs(t or {}) do
				local w = doc.ents[id]
				local a, b = w and doc.ents[w.ints.a], w and doc.ents[w.ints.b]
				if a and b then
					out[#out + 1] = string.format("%d,%d-%d,%d=%d", a.ints.x, a.ints.z,
							b.ints.x, b.ints.z, math.floor(mm + 0.5))
				end
			end
			table.sort(out)
			return table.concat(out, "; ")
		end
		local objs = {}
		for _, e in ipairs(doc.of_type("instance")) do
			objs[#objs + 1] = e.ints.x .. "," .. e.ints.z .. "," .. e.ints.offset
		end
		-- (the foundations' materials, as built: rebuild's M.skirts)
		-- (one per floor with a foundation)
		local mats, seen = {}, {}
		for _, sk in ipairs(M.skirts or {}) do
			if not seen[sk[3]] then
				seen[sk[3]] = true
				mats[#mats + 1] = sk[3].mat
			end
		end
		table.sort(mats)
		log:info("fp_ground: found " .. by_wall(M.found) .. " tris " ..
				#(M.ground_tris or {}) .. " objects " .. table.concat(objs, " ") ..
				" mats " .. table.concat(mats, " ") .. " drops " .. by_wall(M.drops) ..
				" tops " .. by_wall(M.found_top))
	end
end)
end
-- vim: set noet ts=4 sw=4:
