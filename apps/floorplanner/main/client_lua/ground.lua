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
local SIDES = {{"slope_px", 1, 0}, {"slope_nx", -1, 0}, {"slope_pz", 0, 1},
		{"slope_nz", 0, -1}}

-- The layout holding a building's ground: its lowest floor with a corner
-- off 0, else its lowest (M.facade_of's rule)
function M.ground_of(group)
	local best, bk
	for _, l in ipairs(E.doc.of_type("layout")) do
		if l.strs.group == group then
			local set = false
			for _, k in ipairs(CORNERS) do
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

-- The buildings: {group, x0, z0, x1, z1 (their nodes' box in the world),
-- c (the corners, CORNERS' order), floor (the lowest floor's y), holes
-- (that floor's footprint as world triangles, rebuild.lua's)}, made again
-- after M.sites = nil (each rebuild)
function M.ground_sites()
	if M.sites then
		return M.sites
	end
	local by, list, rel = {}, {}, {}
	for _, l in ipairs(E.doc.of_type("layout")) do
		rel[l.id] = l
	end
	for _, n in ipairs(E.doc.of_type("node")) do
		local l = rel[n.ints.layout]
		if l then
			l.rel_w = l.rel_w or place.rel(l.ints, place.WORLD)
			local x, _, z = place.point(l.rel_w, n.ints.x, 0, n.ints.z)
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
	for _, l in pairs(rel) do
		l.rel_w = nil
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

-- The plan's slopes beyond (+X, -X, +Z, -Z) as fractions
local function slopes()
	local st = settings()
	return {st.slope_px / 1000, st.slope_nx / 1000, st.slope_pz / 1000,
		st.slope_nz / 1000}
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
	return y, geom.len(x - cx, z - cz)
end

-- **The ground's Y (mm) at world x, z**: in a building's box its own (two
-- overlapping: the lower), outside the boxes the buildings' blended by
-- 1/d^2 from each box; 0 with no building
function M.ground_y(x, z, sl)
	sl = sl or slopes()
	local inside, ws, wy = nil, 0, 0
	for _, s in ipairs(M.ground_sites()) do
		local y, d = site_y(s, x, z, sl)
		if d <= 0 then
			inside = math.min(inside or y, y)
		else
			ws, wy = ws + 1 / (d * d), wy + y / (d * d)
		end
	end
	return inside or ws > 0 and wy / ws or 0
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

-- The walker's ground at x, z of the current layout's frame, in that
-- frame: the ground's, or over a building's lowest floor its floor (the
-- floors stand on that; a basement under the ground is walked in)
function M.walk_ground(x, z)
	local cur = place.current()
	local wx, _, wz = place.point(place.rel(cur, place.WORLD), x, 0, z)
	local s = site_under(wx, wz)
	return (s and s.floor or M.ground_y(wx, wz)) - cur.y
end

-- The current layout's x, z the cursor's ray meets the ground at
-- (ray_at_height), and the ground's Y there in that frame; nil off it
-- simplified: a few fixed-point steps, fine for slopes under ~50 %
function M.cursor_ground()
	local cur = place.current()
	local r = place.rel(cur, place.WORLD)
	local h, x, z = 0, nil, nil
	for _ = 1, 6 do
		x, z = E.ray_at_height(h)
		if not x then
			return nil
		end
		local wx, _, wz = place.point(r, x, 0, z)
		h = M.ground_y(wx, wz) - cur.y
	end
	return x, z, h
end

-- What an object or a voxel volume put in at x, z of the current layout
-- in Exterior in 3D stands at over its floor: the ground there (a plain
-- offset after: changing the ground moves nothing); nil elsewhere
function M.exterior_offset(x, z)
	if S.mode ~= "exterior" or S.view == "2d" then
		return nil
	end
	local cur = place.current()
	local wx, _, wz = place.point(place.rel(cur, place.WORLD), x, 0, z)
	return math.floor(M.ground_y(wx, wz) - cur.y + 0.5)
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
	local w = {}
	for k, p in ipairs(pts) do
		local x, _, z = place.point(r, p[1], 0, p[2])
		w[k] = {x, z}
	end
	for _, t in ipairs(geom.triangulate(w)) do
		s.holes[#s.holes + 1] = {w[t[1]], w[t[2]], w[t[3]]}
	end
end

-- The grid's lines along one axis: the disc's every 25 m, each box's
-- edges and every 5 m across it, and from each edge outward 2, 4, 8 ... m
-- (the blend curves near the buildings), within c +- R
-- simplified: each triangle costs (a rebuild ~15 us), so coarse; finer
-- where a hillside's bilinear twist shows
local function lines(c, R, a0, a1)
	local v = {}
	for x = c - R, c + R, 25000 do
		v[#v + 1] = x
	end
	for _, s in ipairs(M.ground_sites()) do
		local e0, e1 = s[a0], s[a1]
		for x = e0, e1, 5000 do
			v[#v + 1] = x
		end
		v[#v + 1] = e1
		for k = 1, 7 do
			local d = 1000 * 2 ^ k
			v[#v + 1], v[#v + 2] = e0 - d, e1 + d
		end
	end
	table.sort(v)
	local out = {}
	for _, x in ipairs(v) do
		if x >= c - R and x <= c + R and (#out == 0 or x - out[#out] > 500) then
			out[#out + 1] = x
		end
	end
	return out
end

-- What the 3D mesh is made of, once a rebuild (the holes made)
local function sig()
	local sites = M.ground_sites()
	if not sites.sig then
		local t = {}
		for _, s in ipairs(sites) do
			local h = 0
			for _, q in ipairs(s.holes) do
				h = h + q[1][1] + 3 * q[1][2] + 5 * q[2][1] + 7 * q[3][2]
			end
			t[#t + 1] = table.concat({s.x0, s.z0, s.x1, s.z1, s.floor, #s.holes, h,
				table.concat(s.c, " ")}, " ")
		end
		sites.sig = table.concat(t, ";")
	end
	return sites.sig
end

-- The ground: the plain grey, or under PBR the season's colour in its own
-- palette row ([FP_DAYLIGHT]). In 3D a grid following M.ground_y over a
-- disc of 200 m round the camera, whose edge is where the sky's treeline
-- stands (PhysicalSky.glsl, TREE_DISTANCE), made again as the camera
-- crosses 10 m squares; in 2D flat at 0. The node is the world's frame
-- in the current layout's.
-- (M.ground_tris: the 3D mesh's triangles' middles {x, z}, for a check)
function M.build_ground()
	if not M.ground_row then
		return
	end
	local pbr = M.pbr_now()
	-- The technical plan look's ground darker than its floors
	local tech = S.view == "2d" and S.plan_look == 2
	local flat = S.view == "2d"
	local cur = place.current()
	local R, STEP = 200000, 10000
	local sl = slopes()
	local cx, cz = 0, 0
	if not flat then
		local wx, _, wz = place.point(place.rel(cur, place.WORLD), S.pos.x * 1000, 0,
				S.pos.z * 1000)
		cx, cz = math.floor(wx / STEP + 0.5) * STEP, math.floor(wz / STEP + 0.5) * STEP
	end
	local wr = place.rel(place.WORLD, cur)
	ground_node.position = magic.Vector3(W(wr.x), W(wr.y), W(wr.z))
	ground_node.rotation = magic.Quaternion(0, wr.yaw, 0)
	-- The trees' foot (rebuild.lua's apply_daylight): the ground's under
	-- the camera, in the current layout's frame
	M.tree_ground = W((flat and 0 or M.ground_y(cx, cz, sl)) + wr.y)
	local key = table.concat({tostring(pbr), tostring(M.ground_row), tostring(tech),
		tostring(flat), cx, cz, table.concat(sl, " "), flat and "" or sig()}, ":")
	if key == M.ground_key then
		return
	end
	M.ground_key = key
	local col = pbr and M.ground_row or tech and magic.Color(0.6, 0.6, 0.6) or
			magic.Color(0.85, 0.85, 0.83)
	local list = {}
	TRI_LISTS[list] = list
	local occ, occ_fn = M.tri_occ, M.tri_occ_fn
	M.tri_occ, M.tri_occ_fn = nil, nil
	local function put(a, b, c)
		local p = {}
		for k, q in ipairs({a, b, c}) do
			p[k] = {q[1], flat and 0 or M.ground_y(q[1], q[2], sl), q[2]}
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
		M.ground_tris[#M.ground_tris + 1] = {(a[1] + b[1] + c[1]) / 3,
			(a[2] + b[2] + c[2]) / 3}
	end
	local function poly(pts)
		for _, t in ipairs(geom.triangulate(pts)) do
			put(pts[t[1]], pts[t[2]], pts[t[3]])
		end
	end
	M.ground_tris = {}
	if flat then
		poly({{-R, -R}, {R, -R}, {R, R}, {-R, R}})
	else
		local xs, zs = lines(cx, R, "x0", "x1"), lines(cz, R, "z0", "z1")
		local holes = {}
		for _, s in ipairs(M.ground_sites()) do
			for _, t in ipairs(s.holes) do
				holes[#holes + 1] = {t, math.min(t[1][1], t[2][1], t[3][1]),
					math.max(t[1][1], t[2][1], t[3][1]), math.min(t[1][2], t[2][2], t[3][2]),
					math.max(t[1][2], t[2][2], t[3][2])}
			end
		end
		for i = 1, #xs - 1 do
			local x0, x1 = xs[i], xs[i + 1]
			for j = 1, #zs - 1 do
				local z0, z1 = zs[j], zs[j + 1]
				local nx = math.max(x0, math.min(x1, cx)) - cx
				local nz = math.max(z0, math.min(z1, cz)) - cz
				if nx * nx + nz * nz < R * R then
					local pts = {{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}}
					-- Past the disc's edge: cut square to the direction out
					local fx, fz = math.max(math.abs(x0 - cx), math.abs(x1 - cx)),
							math.max(math.abs(z0 - cz), math.abs(z1 - cz))
					if fx * fx + fz * fz > R * R then
						local mx, mz = (x0 + x1) / 2 - cx, (z0 + z1) / 2 - cz
						local l = geom.len(mx, mz)
						pts = geom.clip(pts, {}, mx / l, mz / l, mx / l * cx + mz / l * cz + R)
					end
					local hs = {}
					for _, h in ipairs(holes) do
						if h[2] < x1 and h[3] > x0 and h[4] < z1 and h[5] > z0 then
							hs[#hs + 1] = h[1]
						end
					end
					if #pts >= 3 then
						for _, p in ipairs(#hs > 0 and geom.minus(pts, hs) or {pts}) do
							poly(p)
						end
					end
				end
			end
		end
	end
	M.tri_occ, M.tri_occ_fn = occ, occ_fn
	TRI_LISTS[list] = nil
	buildat.set_triangle_geometry(ground_node, list)
	local g = ground_node:GetComponent("CustomGeometry")
	g:SetMaterial(0, lit_material)
	g.castShadows = false
end

-- The compass point of a direction on the plan's axes, north rounded to
-- the nearest axis (labels only: the data is by axis)
local function point_of(dx, dz)
	local n = math.floor(settings().north / 90 + 0.5) * 90 % 360
	return M.daylight.compass(n, dx, dz)
end

-- The Ground panel's edit, as the panel sends it: a corner of the current
-- layout's building (on M.ground_of's floor) or a slope of the plan's
-- (field: a CORNERS or SIDES name, v: mm or tenths of a percent)
function E.ground_set(field, v)
	local id
	if field:sub(1, 6) == "slope_" then
		id = E.doc.settings().id
		v = math.max(-100, math.min(100, v))
	else
		local l = E.doc.ents[S.layout]
		id = l and M.ground_of(l.strs.group).id
	end
	if id then
		E.send({{op = "set", ent = {id = id, ints = {[field] = v}}}})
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
	log:info("fp_ground: panel " .. table.concat(seen, " "))
end

-- For a check (ground_check.sh): "event fp_ground make": on the current
-- layout a 10 x 6 m house (0,0 to 10000,6000, a room) whose ground is
-- -600 at -X and 1400 at +X (a hillside); a building "Cellar" at x 20000
-- (a 4 x 4 m room, its floor at -2700, its ground 0); slopes +X 10, -X
-- -5, +Z 2, -Z -3 %. "event fp_ground set <field> <v>": E.ground_set.
-- "event fp_ground y <x> <z> ...": "fp_ground: y <M.ground_y> ..." (mm,
-- rounded). "event fp_ground": "fp_ground: found <the lowest floors'
-- walls' foundation depth, by wall: ax,az-bx,bz=depth; ...> tris <the 3D
-- ground's> in <its triangles' middles in a building's footprint>
-- objects <x,z,offset of each instance>".
magic.SubscribeToEvent("command_seq:fp_ground", function(_, d)
	local doc = E.doc
	local p = d:GetString("Param")
	local v = {}
	for w in p:gmatch("%S+") do
		v[#v + 1] = w
	end
	if v[1] == "make" then
		local cur = doc.ents[S.layout]
		local ops = {{op = "set", ent = {id = cur.id, ints = {ground_nn = -600,
				ground_np = -600, ground_pn = 1400, ground_pp = 1400}}},
			{op = "set", ent = {id = E.doc.settings().id, ints = {slope_px = 100,
				slope_nx = -50, slope_pz = 20, slope_nz = -30}}}}
		local cel = doc.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = cel, type = "layout",
				ints = {x = 20000, y = -2700, z = 0}, strs = {name = "Cellar",
				group = "Cellar"}}}
		local mat = doc.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = mat, type = "palette",
				ints = {kind = 0, base = 0xc0c0c0}, strs = {name = "Concrete"}}}
		local function loop(pts, lay)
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
			ops[#ops + 1] = {op = "create", ent = {id = doc.placeholder(), type = "room",
					ints = {mat_floor = mat, mat_ceiling = mat}, strs = {name = "Room"},
					lists = {nodes = n}}}
		end
		loop({{0, 0}, {10000, 0}, {10000, 6000}, {0, 6000}}, cur.id)
		loop({{0, 0}, {4000, 0}, {4000, 4000}, {0, 4000}}, cel)
		E.send(ops, function(err)
			log:info("fp_ground: made " .. err)
		end)
		return
	end
	if v[1] == "set" and v[2] == "north" then
		E.send({{op = "set", ent = {id = E.doc.settings().id, ints = {north = tonumber(v[3])}}}},
				function() E.refresh_panels() end)
		return
	elseif v[1] == "set" then
		E.ground_set(v[2], tonumber(v[3]))
		return
	end
	if v[1] == "walk" then
		local out = {}
		for k = 2, #v - 1, 2 do
			out[#out + 1] = math.floor(M.walk_ground(tonumber(v[k]), tonumber(v[k + 1])) + 0.5)
		end
		log:info("fp_ground: walk " .. table.concat(out, " "))
		return
	end
	if v[1] == "y" then
		local out = {}
		for k = 2, #v - 1, 2 do
			out[#out + 1] = math.floor(M.ground_y(tonumber(v[k]), tonumber(v[k + 1])) + 0.5)
		end
		log:info("fp_ground: y " .. table.concat(out, " "))
		return
	end
	local found = {}
	for id, deep in pairs(M.found or {}) do
		local w = doc.ents[id]
		local a, b = w and doc.ents[w.ints.a], w and doc.ents[w.ints.b]
		if a and b then
			found[#found + 1] = string.format("%d,%d-%d,%d=%d", a.ints.x, a.ints.z,
					b.ints.x, b.ints.z, math.floor(deep + 0.5))
		end
	end
	table.sort(found)
	local inside = 0
	for _, c in ipairs(M.ground_tris or {}) do
		inside = inside + (site_under(c[1], c[2]) and 1 or 0)
	end
	local objs = {}
	for _, e in ipairs(doc.of_type("instance")) do
		objs[#objs + 1] = e.ints.x .. "," .. e.ints.z .. "," .. e.ints.offset
	end
	log:info("fp_ground: found " .. table.concat(found, "; ") .. " tris " ..
			#(M.ground_tris or {}) .. " in " .. inside .. " objects " ..
			table.concat(objs, " "))
end)
end
-- vim: set noet ts=4 sw=4:
