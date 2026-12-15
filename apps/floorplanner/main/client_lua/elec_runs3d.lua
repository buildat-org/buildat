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
-- the face; a wall route's points onto the nearest wall within 300 mm,
-- the boxes' ends at their own wall's point; every run, whatever the
-- View panel's filters; no end caps; the tubes not masked by room
-- ([FP_LAMP_ROOMS]): every lamp lights them
return function(E)
local S, M, magic, geom, scene, log, W = E.S, E.M, E.magic, E.geom, E.scene, E.log, E.W
local place, el = E.place, E.electrical

local SIDES, SNAP, ALPHA = 8, 300, 0.2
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
		if turn < 0.01 or la < 1 or lc < 1 then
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

-- A tube of radius r along pts (mm) into list (set_triangle_geometry's 12
-- numbers a vertex, metres), in the boxes' white plastic: a ring of SIDES
-- about each point, turned along the line (each ring's frame the last
-- one's taken square to the new direction)
local function sweep(list, pts, r)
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
	local row = M.plastic_row
	local function vert(v)
		local k = #list
		list[k + 1], list[k + 2], list[k + 3] = W(v.p.x), W(v.p.y), W(v.p.z)
		list[k + 4], list[k + 5], list[k + 6] = v.n.x, v.n.y, v.n.z
		list[k + 7], list[k + 8], list[k + 9], list[k + 10] = 1, 1, 1, 1
		list[k + 11], list[k + 12] = row, 0
	end
	-- (front faces clockwise as seen: cross(b - a, c - a) towards the
	-- viewer, editor.lua's tri())
	local function tri(a, b, c)
		local nn = V(a.n.x + b.n.x + c.n.x, a.n.y + b.n.y + c.n.y, a.n.z + b.n.z + c.n.z)
		if dot(cross(sub(b.p, a.p), sub(c.p, a.p)), nn) < 0 then
			b, c = c, b
		end
		vert(a)
		vert(b)
		vert(c)
	end
	for i = 1, n - 1 do
		local p, q = rings[i], rings[i + 1]
		for k = 1, SIDES do
			local k2 = k % SIDES + 1
			tri(p[k], q[k], q[k2])
			tri(p[k], q[k2], p[k2])
		end
	end
end

-- Each layout's walls' lines, for a wall route's points
local function walls_of(d)
	local out = {}
	for _, w in ipairs(d.of_type("wall")) do
		local a = d.ents[w.ints.a]
		local f = a and el.wall_line(d.ents, w.id, geom)
		if f then
			local l = a.ints.layout
			out[l] = out[l] or {}
			table.insert(out[l], f)
		end
	end
	return out
end

-- A run's line in the scene's frame (mm), and what a check reads of it
local function run_line(d, e, walls, ceil, cur)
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
	local offs = {}
	local line = {}
	local function add(r_, x, y, z)
		local px, py, pz = place.point(r_, x, y, z)
		local p = V(px, py, pz)
		local q = line[#line]
		if not q or len3(sub(p, q)) > 0.5 then
			line[#line + 1] = p
		end
	end
	if stack then
		add(ra, ax, ha, az)
		add(rb, bx, hb, bz)
	else
		local y = elev
		if route == 1 then
			y = -el.CRAWL_MM / 2
		elseif route == 2 then
			y = elev + el.ATTIC_MM / 2
		elseif route == 4 then
			y = elev - r
		end
		add(ra, ax, ha, az)
		add(ra, ax, y, az)
		for i = 2, #pts - 1 do
			local x, z = pts[i][1], pts[i][2]
			if route == 0 or route == 3 then
				-- onto the nearest wall's side the point is on
				local best, bd, bt = nil, SNAP, 0
				for _, f in ipairs(walls[a.ints.layout] or {}) do
					local _, _, t, dd = geom.nearest_on_segment(x, z, f.ax, f.az,
							f.ax + f.ux * f.len, f.az + f.uz * f.len)
					if dd < bd then
						best, bd, bt = f, dd, t * f.len
					end
				end
				if best then
					local s = (x - best.ax) * -best.uz + (z - best.az) * best.ux >=
							(best.lo - best.ro) / 2 and 1 or -1
					local off
					x, z, off = on_wall(best, bt, s, cavity, r)
					offs[#offs + 1] = {off, best.lo + best.ro}
				end
			end
			add(ra, x, y, z)
		end
		-- b's end where the route's height is, in a's frame, then up or
		-- down to it in its own (a riser: the floors between)
		local ex, _, ez = place.point(rb, bx, 0, bz)
		local fx, _, fz = place.unpoint(ra, ex, 0, ez)
		add(ra, fx, y, fz)
		add(rb, bx, hb, bz)
	end
	if #line < 2 then
		return nil
	end
	-- (the ends' own wall points too, for a check)
	for _, bx_ in ipairs({a, b}) do
		local f = bx_.ints.wall ~= 0 and el.wall_line(d.ents, bx_.ints.wall, geom)
		if f then
			local _, _, off = on_wall(f, bx_.ints.along, 1, cavity, r)
			offs[#offs + 1] = {off, f.lo + f.ro}
		end
	end
	local smooth, least = fillet(line, BENDS * 2 * r)
	return {layout = a.ints.layout, line = line, smooth = smooth, r = r, route = route,
		bend = least, offs = offs, a = a.id, b = b.id}
end

-- The tubes made again: each layout's runs (by their a box's) one drawable
local function build()
	local t0 = buildat.get_time_us()
	local d = E.doc
	for _, n in pairs(R3.nodes) do
		n:Remove()
	end
	R3.nodes, R3.runs = {}, {}
	local ceil, walls, cur = el.ceilings(d.ents), walls_of(d), place.current()
	local lists, tubes, verts = {}, 0, 0
	for _, e in ipairs(d.of_type("erun")) do
		local a, b = d.ents[e.ints.a], d.ents[e.ints.b]
		local rl = a and b and run_line(d, e, walls, ceil, cur)
		if rl then
			R3.runs[e.id] = rl
			local list = lists[rl.layout] or {}
			lists[rl.layout] = list
			sweep(list, rl.smooth, rl.r)
			tubes = tubes + 1
		end
	end
	for id, list in pairs(lists) do
		local node = root:CreateChild("layout")
		buildat.set_triangle_geometry(node, list)
		node:GetComponent("CustomGeometry"):SetMaterial(0, E.lit_material)
		R3.nodes[id] = node
		verts = verts + #list / 12
	end
	R3.builds = R3.builds + 1
	log:info(string.format("fp runs3d: built %d tubes, %d vertices in %.1f ms (build %d)",
			tubes, verts, (buildat.get_time_us() - t0) / 1000, R3.builds))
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
	return #diff == 1 and (diff[1] == "el_show" or diff[1] == "st_framing" or
			diff[1] == "el_framing")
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

-- Each frame (elec_overlay): made when stale and shown, the walls swapped,
-- every layout's objects, voxel volumes, pictures and door leaves hidden
-- (again after the layouts' pass shows them, editor.lua: place.shown_n);
-- all back when not (that pass made to run again)
function E.runs3d_frame()
	if not R3.set_copy and E.doc then
		copy_set()
	end
	local on, tubes = E.runs3d_on(), tubes_on()
	if on then
		local key = M.build_gen .. ":" .. tostring(S.layout)
		if tubes and key ~= R3.key then
			R3.key = key
			build()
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
		n.enabled = tubes and place.shown[id] ~= false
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
		-- A wall route's points against the walls' own outlines (their
		-- faces as built): how many inside one, the least distance to a face
		if (rl.route == 0 or rl.route == 3) and rl.layout == S.layout then
			local inside, least = 0, math.huge
			for _, p in ipairs(rl.line) do
				for _, o in pairs(E.outlines) do
					local pts = o.pts
					inside = inside + (geom.point_in_polygon(p.x, p.z, pts) and 1 or 0)
					for i = 1, #pts do
						local q = pts[i % #pts + 1]
						least = math.min(least, select(4, geom.nearest_on_segment(p.x, p.z,
								pts[i][1], pts[i][2], q[1], q[2])))
					end
				end
			end
			log:info(string.format("fp runs3d faces %s: %s-%s route %d: %d of %d in a wall, " ..
					"%.1f from a face", tag, el.box_name(d.ents, rl.a), el.box_name(d.ents, rl.b),
					rl.route, inside, #rl.line, least))
		end
	end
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
