-- Buildat: apps/floorplanner/main/client_lua/rebuild.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- The scene built from the replica: the instances, voxels, openings,
-- pictures and lamps, the layouts' nodes, the room table and
-- probes the light reads, and the daylight ([FP_EDITOR_MODULES]: out
-- of editor.lua, over its E). Puts rebuild, instances_of, voxel_meshes
-- and open_amount in E.
return function(E)
local FRAME_W, IMAGE_MATERIALS, KIND, LEAF_GAP = E.FRAME_W, E.IMAGE_MATERIALS, E.KIND, E.LEAF_GAP
local LEAF_T, M, S, TRI_LISTS = E.LEAF_T, E.M, E.S, E.TRI_LISTS
local UNLIT, UP, V3, W = E.UNLIT, E.UP, E.V3, E.W
local WHITE, box_geometry, build_room_data, caps_node = E.WHITE, E.box_geometry, E.build_room_data, E.caps_node
local copy_fields, fill, flat_material = E.copy_fields, E.fill, E.flat_material
local flat_polygon, geom, glass_material, grid_step = E.flat_polygon, E.geom, E.glass_material, E.grid_step
local images_node, is_lamp_entry, kelvin_rgb = E.images_node, E.is_lamp_entry, E.kelvin_rgb
local lamp_on, lamps_node, lit_material, log = E.lamp_on, E.lamps_node, E.lit_material, E.log
local magic, node_pos, of_type, overhead_node = E.magic, E.node_pos, E.of_type, E.overhead_node
local palette_texture, pieces_node, place, rgb_color = E.palette_texture, E.pieces_node, E.place, E.rgb_color
local room_at, room_ceiling, row, scene = E.room_at, E.room_ceiling, E.row, E.scene
local settings, sun, sun_node, tri = E.settings, E.sun, E.sun_node, E.tri
local voxel_bounds, wall_between, wall_frame, wall_span = E.voxel_bounds, E.wall_between, E.wall_frame, E.wall_span
local walls_node, zone = E.walls_node, E.zone

-- Each layout's own node under each of the parts, placing it ([FP_LAYOUTS]):
-- place.parts: layout id -> {walls = node, ...}, and P the one rebuild()
-- builds
local P = nil
-- [FP_FACADE] The building's facade (a palette entry, 0 none): what a
-- wall face with no material of its own (0) is drawn in. Set by rebuild()
-- for each layout.
local facade = 0
-- [FP_FACADE_BAND] The next floor up of the building, over this one's y
-- (mm), or nil: house walls' outside faces go up to it. Set as facade,
-- with band_over: the floors at that level, {r = place.rel of it from this
-- one, rooms = {outline, ...} in its own frame}
local band, band_over = nil, {}
-- Whether a floor above stands over a point of this one, to within tol mm
local function band_covers(x, z, tol)
	for _, a in ipairs(band_over) do
		local ux, _, uz = place.unpoint(a.r, x, 0, z)
		for _, pts in ipairs(a.rooms) do
			if geom.point_in_polygon(ux, uz, pts) then
				return true
			end
			for i = 1, #pts do
				local q = pts[i % #pts + 1]
				if select(4, geom.nearest_on_segment(ux, uz, pts[i][1], pts[i][2],
						q[1], q[2])) <= tol then
					return true
				end
			end
		end
	end
	return false
end
-- [FP_FACADE_BAND] Each room's shadow slab edges as built (mm past its
-- outline), for a check
M.slab_offs = {}
-- The material each picture file has: file -> one of IMAGE_MATERIALS
local image_materials = {}
local images_used = 0

local function build_inst_data()
	E.inst_data = {}
	local d = S.drag
	for _, e in ipairs(of_type("instance")) do
		local i = e.ints
		-- Where somebody else's drag has it
		local pv = E.doc.previewed(e.id)
		if pv then
			i = copy_fields(i)
			for k, v in pairs(pv) do
				i[k] = v
			end
		end
		local def = E.doc.ents[i.def]
		local moved = d and d.moved and d.kind == "move" and d.inst[e.id]
		local it
		if def and i.host ~= 0 then
			-- In a wall: across its whole thickness and trim, at its sill;
			-- dragged onto another, in that one (the drag's rehost)
			local rh = moved and d.rehost
			local f = wall_frame(rh and rh.wall or i.host)
			local p = def.ints
			if f then
				local along = i.along
				if rh then
					along = rh.along
				elseif moved then
					along = geom.snap(along + d.dx * f.ux + d.dz * f.uz,
							grid_step())
				elseif not (pv and pv.along) then
					along = M.kept_along(along, i.host, p.w)
				end
				local mid = (f.lo - f.ro) / 2
				local trim, td = E.casing_size(p)
				if p.kind == KIND.opening then
					trim, td = 0, 0
				end
				-- simplified: a window's the larger face's; its board's
				-- ends and a frame out of the wall are outside it
				if p.kind == KIND.window then
					local ot, otd = E.casing_size(p, true)
					trim, td = math.max(trim, ot), math.max(td, otd)
				end
				local thick = f.lo + f.ro + 2 * td
				it = {x = f.ax + f.ux * along + f.nx * mid,
						z = f.az + f.uz * along + f.nz * mid,
						y = i.sill + p.h / 2, yaw = f.yaw, pitch = 0, roll = 0,
						ex = p.w + 2 * trim, ey = p.h, ez = thick,
						hosted = true, along = along, frame = f}
			end
		elseif def and (def.ints.kind == KIND.voxel or def.ints.kind == KIND.profile) then
			-- About its origin cell's corner, which is where it is placed:
			-- its extent is what its voxels make it. [FP_PROFILE] A
			-- profile's the same about its outline's origin, its outline's
			-- extent d deep.
			local p = def.ints
			local sz = p.voxel_size
			local lx0, ly0, lz0, lx1, ly1, lz1
			if p.kind == KIND.profile then
				lx0, ly0, lx1, ly1 = E.profile_extent(i.def)
				lz0, lz1 = -p.d / 2, p.d / 2
			else
				local b = voxel_bounds(i.def) or {0, 0, 0, 0, 0, 0}
				lx0, ly0, lz0 = b[1] * sz, b[2] * sz, b[3] * sz
				lx1, ly1, lz1 = (b[4] + 1) * sz, (b[5] + 1) * sz, (b[6] + 1) * sz
			end
			local pitch, roll, yaw = i.pitch * 90, i.roll * 90, i.yaw / 1000
			-- A profile's outline edited on its own faces the camera, unturned
			if S.alone and S.alone.id == e.id and S.alone.tool == "profile" then
				pitch, roll, yaw = 0, 0, 0
			end
			local ox, oz = i.x, i.z
			if moved then
				ox, oz = ox + d.dx, oz + d.dz
			end
			local oy = i.align == 1 and M.ceiling_at(i.x, i.z) - i.offset or i.offset
			local cx, cy, cz = geom.rot((lx0 + lx1) / 2, (ly0 + ly1) / 2,
					(lz0 + lz1) / 2, pitch, yaw, roll)
			local ex, ey, ez = geom.rot(lx1 - lx0, ly1 - ly0, lz1 - lz0, pitch, 0,
					roll)
			-- A profile's box on the floor or under the ceiling, as a box's
			if p.kind == KIND.profile then
				oy = oy - cy + (i.align == 1 and -1 or 1) * math.abs(ey) / 2
			end
			-- [FP_VOXEL_ALONE] On its own: its bottom ALONE_LIFT over the
			-- ground, for everything that reads where it is
			if S.alone and S.alone.id == e.id then
				local bottom = oy + cy - math.abs(ey) / 2
				oy = oy + (-place.current().y + M.ALONE_LIFT - bottom)
			end
			it = {x = ox + cx, y = oy + cy, z = oz + cz, yaw = yaw, pitch = pitch,
					roll = roll, ex = math.abs(ex), ey = math.abs(ey),
					ez = math.abs(ez), hx = (lx1 - lx0) / 2, hy = (ly1 - ly0) / 2,
					hz = (lz1 - lz0) / 2, voxel = p.kind == KIND.voxel,
					profile = p.kind == KIND.profile, ox = ox, oy = oy, oz = oz,
					size = sz}
			if it.profile then
				it.plan = E.profile_plan(it, E.profile_points(i.def))
			end
		elseif def then
			local p = def.ints
			local pitch, roll = i.pitch * 90, i.roll * 90
			local ex, ey, ez = geom.rot(p.w, p.h, p.d, pitch, 0, roll)
			ex, ey, ez = math.abs(ex), math.abs(ey), math.abs(ez)
			local x, z = i.x, i.z
			if moved then
				x, z = x + d.dx, z + d.dz
			end
			local y
			if i.align == 1 then
				y = M.ceiling_at(i.x, i.z) - i.offset - ey / 2
			else
				y = i.offset + ey / 2
			end
			it = {x = x, y = y, z = z, yaw = i.yaw / 1000, pitch = pitch,
					roll = roll, ex = ex, ey = ey, ez = ez,
					-- The box's own half sizes, before its rotation
					hx = p.w / 2, hy = p.h / 2, hz = p.d / 2}
			if p.kind == KIND.box and (p.round or 0) > 0 then
				-- [FP_ROUND_SHAPES] A cylinder (1) or a sphere (2): its
				-- footprint an ellipse where its section across y is one (a
				-- sphere, a cylinder still upright), else its box's
				local _, ay = geom.rot(0, 1, 0, pitch, 0, roll)
				it.round, it.ellipse = p.round, p.round == 2 or math.abs(ay) > 0.5
			end
			if p.kind == KIND.curtain then
				-- [FP_CURTAIN] Its cloth, and its lines in the plan: a half
				-- each, cut at the plan's cut height (its nearest row above
				-- or below it)
				local c = geom.curtain(p, M.drape_of(e.id))
				local cy = math.max(0, math.min(c.h, settings().cut - y + c.h / 2))
				it.curtain, it.lines, it.cut_y = c, {}, cy
				for _, side in ipairs({-1, 1}) do
					local l = {}
					for k, q in ipairs(geom.curtain_line(c, cy, side)) do
						local px, _, pz = geom.rot(q[1], cy - c.h / 2, q[2], pitch,
								it.yaw, roll)
						l[k] = {x + px, z + pz}
					end
					it.lines[#it.lines + 1] = l
				end
			end
			if p.kind == KIND.furniture then
				-- [FP_FURNITURE_PARAM] Its boxes, and in the plan its
				-- footprint (first, below) and each box's outline but those
				-- under a top
				it.parts, it.outlines = geom.furniture(p.piece, p.w, p.h, p.d), {}
				-- [FP_FURNITURE_GLB] a model's: its footprint alone
				if M.model(def.strs.model or "") then
					it.parts = {}
				end
				for _, b in ipairs(it.parts) do
					if not b[7] then
						local l = {}
						for k, q in ipairs({{1, 3}, {4, 3}, {4, 6}, {1, 6}}) do
							local px, _, pz = geom.rot(b[q[1]], 0, b[q[2]], pitch,
									it.yaw, roll)
							l[k] = {x + px, z + pz}
						end
						it.outlines[#it.outlines + 1] = l
					end
				end
			end
		end
		if it then
			it.hx = it.hx or it.ex / 2
			it.hy = it.hy or it.ey / 2
			it.hz = it.hz or it.ez / 2
			it.y0, it.y1, it.def = it.y - it.ey / 2, it.y + it.ey / 2, i.def
			-- (the offset y0 is of, for one set since: objgroup.lua)
			it.offset = i.offset
			local foot, cs = {}, {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
			if it.ellipse then
				cs = {}
				for k = 1, M.ROUND_SIDES do
					local a = 2 * math.pi * (k - 1) / M.ROUND_SIDES
					cs[k] = {math.cos(a), math.sin(a)}
				end
			end
			for k, c in ipairs(cs) do
				local fx, _, fz = geom.rot(c[1] * it.ex / 2, 0, c[2] * it.ez / 2,
						0, it.yaw, 0)
				foot[k] = {it.x + fx, it.z + fz}
			end
			if not geom.is_ccw(foot) then
				for k = 1, #foot / 2 do
					foot[k], foot[#foot + 1 - k] = foot[#foot + 1 - k], foot[k]
				end
			end
			it.foot = foot
			if it.outlines then
				table.insert(it.outlines, 1, foot)
			end
			E.inst_data[e.id] = it
		end
	end
end

-- Where a selected thing is in the plan, as its X and Z fields have it:
-- an instance's middle, a wall's or a room's nodes' average, a node; nil
-- for anything else
function M.sel_pos(id, kind)
	local e = E.doc.ents[id]
	if not e then
		return nil
	end
	if kind == "instance" then
		local it = E.inst_data[id]
		return it and it.x, it and it.z
	elseif kind == "node" then
		return node_pos(id)
	end
	local ns = kind == "wall" and {e.ints.a, e.ints.b} or
			kind == "room" and e.lists.nodes
	if not ns or #ns == 0 then
		return nil
	end
	local sx, sz = 0, 0
	for _, n in ipairs(ns) do
		local x, z = node_pos(n)
		sx, sz = sx + x, sz + z
	end
	return sx / #ns, sz / #ns
end

local function instances_of(def)
	local n = 0
	for _, e in ipairs(E.doc.of_type("instance")) do
		if e.ints.def == def then
			n = n + 1
		end
	end
	return n
end

-- The voxel volumes' meshes, kept between rebuilds: an instance's is made
-- again only when its voxels, its size or the palette's rows change, and
-- otherwise only moved. instance id -> {node, key}
local voxel_meshes = {}

-- [FP_ROUND_SHAPES] A cylinder's sides and a sphere's segments, and their
-- footprints' points in the plan
M.ROUND_SIDES = 32

local FACES = {
	{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1},
}

-- A volume's cells as the node's geometry: a face wherever a neighbour is
-- empty, built in the engine from one list of cells and palette rows
-- (buildat.set_cell_geometry; a face at a time from here was a freeze on
-- the web, user 2026-09-30)
-- simplified: a quad per exposed face; the upgrade is a greedy mesher,
-- which the same call can do inside
-- [FP_IMAGE_MATERIAL] An image entry's cells are a child node of their own
-- under its material (M.image_rows).
-- simplified: each part's faces are by its own cells only, so a face
-- between an image cell and another is drawn twice, inside the solid; the
-- upgrade is set_cell_geometry taking a material a row
local function voxel_geometry(node, def, sz, tint, occ)
	local parts = {[lit_material] = {}}
	for key, mat in pairs(E.doc.voxels[def] or {}) do
		local r = row(mat)
		-- [FP_GLASS_NO_SHADOW] A glass or lamp entry's cells a child node
		-- of their own too, which casts no shadow
		local m = M.no_shadow_rows[r] and "no_shadow" or M.image_rows[r] or
				lit_material
		local cells = parts[m] or {}
		parts[m] = cells
		cells[#cells + 1] = key
		cells[#cells + 1] = r
	end
	local c = tint or WHITE
	local out = {}
	for m, cells in pairs(parts) do
		local clear = m == "no_shadow"
		local n = m == lit_material and node or node:CreateChild(clear and m or "image")
		buildat.set_cell_geometry(n, cells, W(sz), c.r, c.g, c.b, c.a, occ or 0)
		local g = n:GetComponent("CustomGeometry")
		g:SetMaterial(0, clear and lit_material or m)
		g.castShadows = not clear
		out[#out + 1] = g
	end
	return out
end

local function update_voxel_meshes(seen)
	for id, it in pairs(E.inst_data) do
		if it.voxel then
			seen[id] = true
			local e = E.doc.ents[id].ints
			local def = e.def
			local on = lamp_on(id)
			-- and the room it stands in, for the sky's share ([FP_DAYLIGHT]);
			-- on its own outdoors ([FP_VOXEL_ALONE])
			local occ = (S.alone and S.alone.id == id) and 0 or M.inst_occlusion(it)
			local key = (E.doc.voxel_version[def] or 0) .. ":" .. E.palette_gen ..
					":" .. it.size .. ":" .. def .. ":" .. e.align .. ":" ..
					tostring(on) .. ":" .. occ .. ":" .. M.image_key
			local m = voxel_meshes[id]
			if not m or m.key ~= key then
				if m then
					m.node:Remove()
				end
				local parent = e.align == 1 and P.overhead or P.walls
				local node = parent:CreateChild("voxels")
				m = {node = node, key = key,
						geos = voxel_geometry(node, def, it.size, not on and UNLIT or nil, occ)}
				voxel_meshes[id] = m
			end
			m.node.position = magic.Vector3(W(it.ox), W(it.oy), W(it.oz))
			m.node.rotation = magic.Quaternion(it.pitch, it.yaw, it.roll)
			-- [FP_LAMP_ROOMS] Its rooms' lamps'
			local mk = M.lamp_reach and M.inst_mask(it) or 4294967295
			for _, g in ipairs(m.geos) do
				g.lightMask = mk
				g.shadowMask = M.lamp_reach and M.body_shadow_mask(id, mk) or 4294967295
			end
		end
	end
end

-- How open a door or window is, in thousandths of a right angle (to 1889,
-- 170 degrees): a viewer's own opening wins over the plan's
local function open_amount(id)
	return S.local_open[id] or E.doc.ents[id].ints.open
end
-- How far down a window's blind is, in thousandths: a viewer's own wins
function M.blinds_amount(id)
	return S.local_blinds[id] or E.doc.ents[id].ints.blinds or 0
end
-- [FP_CURTAIN] How a curtain hangs: 0 closed, 1 slid open, 2 tied back;
-- a viewer's own wins
function M.drape_of(id)
	return S.local_drape[id] or E.doc.ents[id].ints.drape or 0
end
-- What a blind lets through, down that far: an almost shut venetian
-- blind's tenth or so where it is down
-- simplified: the light that comes through the slats, not their glow
M.BLIND_THROUGH = 0.08
function M.blinds_through(id)
	return 1 - (1 - M.BLIND_THROUGH) * M.blinds_amount(id) / 1000
end

-- [FP_WINDOWS_FRAME] A window's frame: one profile all round, WIN_FW wide
-- through its depth (a constant aperture), and at its outer end a lip
-- LIP_W more, LIP_D deep, that the outer sash shuts against. The inner
-- sash: a room-side flange (the 60 mm face) on the frame's room face, its
-- sealing surface, and behind it a body SASH_IN narrower all round, in the
-- aperture 4 clear of it. The outer sash ([FP_WINDOWS_OUTER]) the body's
-- size in plan (36 mm members, 60 % of the inner face), OUTER_D deep, its
-- glass the inner glass's size and place ([FP_WINDOWS_OUTER2])
local WIN_FW, LIP_W, LIP_D, OUTER_D, SASH_IN, OUTER_LAG = 30, 20, 10, 40, 24, 10

-- A door's or window's parts, in the frame of the wall at its centre: X
-- along the wall, Y up from the floor, Z to the wall's left
local function build_hosted(id, it, def, e, geometry, commit)
	if def.kind == KIND.opening then
		return
	end
	local f = it.frame
	local ox, oz = f.ax + f.ux * it.along, f.az + f.uz * it.along
	local function part()
		local g, node = geometry(P.pieces)
		node.position = magic.Vector3(W(ox), 0, W(oz))
		node.rotation = magic.Quaternion(0, f.yaw, 0)
		return g, node
	end
	local function B(g, x0, y0, z0, x1, y1, z1, col)
		box_geometry(g, W(x1 - x0) / 2, W(y1 - y0) / 2, W(z1 - z0) / 2, col,
				W(x0 + x1) / 2, W(y0 + y1) / 2, W(z0 + z1) / 2)
	end
	local frame_col = row(def.mat)
	local leaf_col = row(def.mat_leaf ~= 0 and def.mat_leaf or def.mat)
	-- [FP_DOOR_SIDES] The leaf's and the trim's back: the face away from
	-- the swing, which is to +Z, or -Z when the swing is flipped
	local sign = math.floor(e.flip / 2) % 2 == 1 and -1 or 1
	local leaf_back = def.mat_leaf_back ~= 0 and row(def.mat_leaf_back) or leaf_col
	local front = sign
	-- simplified: only a window's glass is drawn see-through; a glass
	-- entry on a wall or a box is drawn opaque in its tint
	local glass_col = def.mat_glass ~= 0 and row(def.mat_glass) or 1
	-- ([FP_TRIMS] a casing's sizes its trim's when it has one, tpts)
	local hw = def.w / 2
	local t, td, tpts = E.casing_size(def)
	local y0, y1 = e.sill, e.sill + def.h
	local window = def.kind == KIND.window
	-- [FP_WINDOWS_FI] A window's room side zs (the side a room is on;
	-- between two or none, the side the sashes swing to), its frame from
	-- zf_in (the room face, inset in from the wall's) out to zf_out, its
	-- sashes sd deep on the room side of it
	local zs, z_in, zf_in, zf_out, sd, inset, fd, sp, lap = sign, 0, 0, 0, 0, 0, 0, 0, 0
	if window then
		local off = f.lo + f.ro + 100
		local plus = room_at(it.x + f.nx * off, it.z + f.nz * off)
		local minus = room_at(it.x - f.nx * off, it.z - f.nz * off)
		zs = plus and not minus and 1 or minus and not plus and -1 or sign
		-- [FP_WINDOWS_SASH] Sashes open into the room (user: every Finnish
		-- window does); with a room on one side, Other side means outward
		if not plus ~= not minus then
			sign = sign * zs
		end
		z_in = zs > 0 and f.lo or -f.ro
		-- simplified: the frame is kept inside the wall (an inset or a
		-- frame deeper than the wall drawn as deep as the wall has room for)
		local thick = f.lo + f.ro
		inset = math.min(def.inset, thick)
		fd = math.max(1, math.min(def.frame_depth, thick - inset))
		zf_in = z_in - zs * inset
		zf_out = zf_in - zs * fd
		-- [FP_WINDOWS_SASH] the sash's room face sp in front of the
		-- frame's, 2 proud of the casing's (an inward-opening rebated sash
		-- lapping the frame) but at most SASH_D, the sash SASH_D deep, its
		-- back sd into the frame (kept within the frame's depth). With an
		-- inset its lap takes the lining's 12 too, so it clears the lining.
		-- [FP_WINDOWS_OUTER] the outer sash: see the leaves
		sp = math.min(inset + math.max(0, td) + 2, E.SASH_D)
		sd = math.min(fd, E.SASH_D - sp)
		lap = E.SASH_LAP + (inset > 0 and 12 or 0)
		-- A window's trim is the room side's (mat_trim) and the outside's
		-- (mat_trim_back), a door's the swing's front and back
		front = zs
	end
	it.zs = window and zs or nil
	it.swing = window and sign or nil
	-- ([FP_TRIMS] its own, its trim's, the frame's: M.casing_mat)
	local cm, cb = M.casing_mat(def), M.casing_mat(def, true)
	local trim_cols = {[front] = row(cm ~= 0 and cm or def.mat),
			[-front] = row(cb ~= 0 and cb or def.mat)}

	-- The trim on both faces
	local g = part()
	if window then
		-- Inside: casings on four sides ([FP_WINDOWS_SASH]), with a window
		-- board on the bottom one ([FP_WINDOWS_OUTER]), the reveal in from
		-- the wall's face lined 12 thick
		local col, sb = trim_cols[zs], def.sill_board
		if sb > 0 then
			local zb = z_in + zs * 25
			B(g, -hw - t - 20, y0, math.min(zf_in, zb), hw + t + 20, y0 + sb,
					math.max(zf_in, zb), col)
		end
		if tpts then
			E.casings[#E.casings + 1] = {inst = id, host = e.host, trim = def.trim_prof,
					len = E.trim_casing(g, tpts, hw, y0, y1, z_in, zs, true, col)}
		elseif t > 0 and td > 0 then
			local za, zb = math.min(z_in, z_in + zs * td), math.max(z_in, z_in + zs * td)
			B(g, -hw - t, y0 - t, za, -hw, y1 + t, zb, col)
			B(g, hw, y0 - t, za, hw + t, y1 + t, zb, col)
			B(g, -hw, y1, za, hw, y1 + t, zb, col)
			B(g, -hw, y0 - t, za, hw, y0, zb, col)
		end
		if inset > 0 then
			local za, zb = math.min(z_in, zf_in), math.max(z_in, zf_in)
			B(g, -hw, y0 + sb, za, -hw + 12, y1, zb, col)
			B(g, hw - 12, y0 + sb, za, hw, y1, zb, col)
			B(g, -hw + 12, y1 - 12, za, hw - 12, y1, zb, col)
		end
		-- Outside: the boards at the sides and the head, standing on a
		-- flashing that slopes down outwards from the frame to 30 past the
		-- wall's face, a drip folded down at its edge, its ends turned up.
		-- simplified: the wall's hole is square, so in a reveal the sheet
		-- rises from the hole's bottom at the wall's face to the frame (up
		-- to 25 there), at 20 degrees past the face
		local zo = zs > 0 and -f.ro or f.lo
		local to, tod, opts = E.casing_size(def, true)
		col = trim_cols[-zs]
		if opts then
			E.casings[#E.casings + 1] = {inst = id, host = e.host, trim = def.trim_out_prof,
					len = E.trim_casing(g, opts, hw, y0, y1, zo, -zs, false, col)}
		elseif to > 0 and tod > 0 then
			local za, zb = math.min(zo, zo - zs * tod), math.max(zo, zo - zs * tod)
			B(g, -hw - to, y0, za, -hw, y1 + to, zb, col)
			B(g, hw, y0, za, hw + to, y1 + to, zb, col)
			B(g, -hw, y1, za, hw, y1 + to, zb, col)
		end
		-- Distances out from the room's wall face
		local d_f, d_w = inset + fd, f.lo + f.ro
		local d1 = math.max(d_f, d_w) + 30
		local rise = d_w > d_f and math.min(25, 0.364 * (d_w - d_f)) or 0
		local slope = d_w > d_f and rise / (d_w - d_f) or 0.364
		local function y_at(d)
			return y0 + rise - slope * (d - d_f)
		end
		local function V(x, d, y)
			return V3(W(x), W(y), W(z_in - zs * d))
		end
		local fc = def.mat_flashing ~= 0 and row(def.mat_flashing) or frame_col
		local xa, xb = -hw + 2, hw - 2
		for _, s in ipairs({{0, UP}, {-2, V3(0, -1, 0)}}) do
			local a, b = V(xa, d_f, y_at(d_f) + s[1]), V(xb, d_f, y_at(d_f) + s[1])
			local c, d = V(xb, d1, y_at(d1) + s[1]), V(xa, d1, y_at(d1) + s[1])
			tri(g, a, b, c, s[2], fc)
			tri(g, a, c, d, s[2], fc)
		end
		for _, x in ipairs({xa, xb}) do
			local a, b = V(x, d_f, y_at(d_f) + 15), V(x, d1, y_at(d1) + 15)
			local c, d = V(x, d1, y_at(d1) - 2), V(x, d_f, y0)
			for _, nx in ipairs({1, -1}) do
				tri(g, a, b, c, V3(nx, 0, 0), fc)
				tri(g, a, c, d, V3(nx, 0, 0), fc)
			end
		end
		local zd = z_in - zs * d1
		B(g, xa, y_at(d1) - 12, math.min(zd, zd - zs * 2), xb, y_at(d1),
				math.max(zd, zd - zs * 2), fc)
	elseif tpts then
		for _, face in ipairs({{f.lo, 1}, {-f.ro, -1}}) do
			E.casings[#E.casings + 1] = {inst = id, host = e.host, trim = def.trim_prof,
					len = E.trim_casing(g, tpts, hw, y0, y1, face[1], face[2], false,
					trim_cols[face[2]])}
		end
	elseif t > 0 and td > 0 then
		for _, face in ipairs({{f.lo, f.lo + td, 1}, {-f.ro - td, -f.ro, -1}}) do
			local z0, z1, col = face[1], face[2], trim_cols[face[3]]
			B(g, -hw - t, y0, z0, -hw, y1 + t, z1, col)
			B(g, hw, y0, z0, hw + t, y1 + t, z1, col)
			B(g, -hw, y1, z0, hw, y1 + t, z1, col)
		end
	end
	-- A window's frame in the opening ([FP_WINDOWS_FRAME]); no lip on an
	-- outward window, whose sash's flange seals on the frame's outer face
	local blind, down
	if window then
		local jambs = {}
		local function frame(z0, z1, fw)
			local za, zb = math.min(z0, z1), math.max(z0, z1)
			B(g, -hw, y0, za, -hw + fw, y1, zb, frame_col)
			B(g, hw - fw, y0, za, hw, y1, zb, frame_col)
			B(g, -hw + fw, y0, za, hw - fw, y0 + fw, zb, frame_col)
			B(g, -hw + fw, y1 - fw, za, hw - fw, y1, zb, frame_col)
			jambs[#jambs + 1] = {-hw, za, -hw + fw, zb}
			jambs[#jambs + 1] = {hw - fw, za, hw, zb}
		end
		frame(zf_in, zf_out, WIN_FW)
		if sign == zs then
			frame(zf_out + zs * math.min(LIP_D, fd), zf_out, WIN_FW + LIP_W)
		end
		-- For a check: the frame, the lining and the casings in plan, and
		-- the sashes' parts (the leaves add them)
		local function plan(xa, za, xb, zb)
			jambs[#jambs + 1] = {xa, math.min(za, zb), xb, math.max(za, zb)}
			jambs[#jambs + 1] = {-xb, math.min(za, zb), -xa, math.max(za, zb)}
		end
		if inset > 0 then
			plan(-hw, z_in, -hw + 12, zf_in)
		end
		if t > 0 and td > 0 then
			plan(-hw - t, z_in, -hw, z_in + zs * td)
		end
		it.sash_plan = {zf_in = zf_in, zf_out = zf_out, jambs = jambs, inward = sign == zs,
				open = def.leaf == 0 and 0 or open_amount(id) / 1000 * 90}
		-- **Its blind** (user, 2026-10-02): a venetian blind almost shut,
		-- down from the top of the glass as far as it is drawn: slats a
		-- little apart, each a little out from the next, under a head rail,
		-- in the frame's colour. The sun comes through the gaps as the
		-- shadow map has them, a patch of dots (user: fine as it is); the
		-- worked out light goes by BLIND_THROUGH. Between the sashes, on
		-- the inner sash's back ([FP_WINDOWS_FI], [FP_WINDOWS_FRAME]);
		-- on the room side of a sash that swings out
		down = M.blinds_amount(id) / 1000
		blind = function(g, xa, xb, zc)
			local top = y1 - FRAME_W
			local bottom = top - (top - (y0 + FRAME_W)) * down
			B(g, xa, top - 30, zc - 6, xb, top, zc + 6, frame_col)
			local PITCH, SLAT = 25, 23
			local k = 0
			local y = top - 30
			while y - SLAT >= bottom - 1 do
				local dz = (k % 2 == 0) and 1.5 or -1.5
				B(g, xa + 2, y - SLAT, zc + dz - 1.5, xb - 2, y, zc + dz + 1.5,
						frame_col)
				y = y - PITCH
				k = k + 1
			end
		end
		if sign ~= zs and down > 0 then
			blind(g, -hw + FRAME_W, hw - FRAME_W, zf_in + zs * 10)
		end
	end
	commit(g, lit_material)

	-- The leaves, each on its own node at its hinge, turned by how open it
	-- is: towards +Z, or -Z when the swing is flipped
	local angle = open_amount(id) / 1000 * 90
	local right = e.flip % 2 == 1
	local leaves = {}
	local inner = math.max(2, hw - math.min(lap, hw / 4))
	if window and def.leaf == 2 then
		-- Double casement (user): two sashes meeting in the middle
		leaves[1] = {x = -inner, w = inner, dir = 1}
		leaves[2] = {x = inner, w = inner, dir = -1}
	elseif window then
		leaves[1] = {x = right and inner or -inner, w = 2 * inner,
				dir = right and -1 or 1}
	elseif def.leaf == 1 then
		leaves[1] = {x = -hw + LEAF_GAP, w = hw - 1.5 * LEAF_GAP, dir = 1}
		leaves[2] = {x = hw - LEAF_GAP, w = hw - 1.5 * LEAF_GAP, dir = -1}
	else
		leaves[1] = {x = right and hw - LEAF_GAP or -hw + LEAF_GAP,
				w = 2 * hw - 2 * LEAF_GAP, dir = right and -1 or 1}
	end
	-- A fixed window does not open
	if window and def.leaf == 0 then
		angle = 0
	end
	-- **Where each leaf is, for a click on it** (user): its box in its own
	-- frame, and the hinge and the turn that frame is at, in the layout's
	-- metres as the picking ray is (ray_instance)
	it.leaves = {}
	for _, lf in ipairs(leaves) do
		-- A leaf's node at its hinge, x along the wall and zl across it,
		-- turned a degrees
		local function hinge(x, zl, a)
			local lg, node = part()
			local hx, _, hz = geom.rot(x, 0, zl, 0, f.yaw, 0)
			local yaw = f.yaw - lf.dir * sign * a
			node.position = magic.Vector3(W(ox + hx), 0, W(oz + hz))
			node.rotation = magic.Quaternion(0, yaw, 0)
			return lg, node, {x = W(ox + hx), z = W(oz + hz), yaw = yaw, turn = a}
		end
		-- Its pick box: u along it from the hinge, d deep away from the swing
		local function pickable(pk, ua, ub, ya, yb, d)
			local xa, xb = lf.dir * ua, lf.dir * ub
			pk.lo = {W(math.min(xa, xb)), W(ya), W(math.min(0, -sign * d))}
			pk.hi = {W(math.max(xa, xb)), W(yb), W(math.max(0, -sign * d))}
			it.leaves[#it.leaves + 1] = pk
		end
		if window then
			-- [FP_WINDOWS_SASH] A sash turns about its outer corner on the face
			-- it swings to (the room face of one opening in), so its other
			-- face's corners swing away from the jamb.
			-- [FP_WINDOWS_FRAME] The inner sash: its flange sp deep in front
			-- of the frame's room face, its body sd behind; one swinging out
			-- the same on the frame's outer face. Its glass at the frame's
			-- face ([FP_WINDOWS_SASH], user)
			local yl = math.min(lap, (y1 - y0) / 4)
			local ya, yb = y0 + yl, y1 - yl
			local sw = math.max(0, math.min(E.SASH_W, lf.w / 2 - 1, (yb - ya) / 2 - 1))
			local bw = sw - SASH_IN
			local out = sign ~= zs
			local hzl = out and zf_out - zs * sp or zf_in + zs * sp
			local lg, node, pk = hinge(lf.x, hzl, angle)
			local gg, gnode = part()
			gnode.position = node.position
			gnode.rotation = node.rotation
			-- For a check: a part's plan, u0..u1 along from its hinge at x,
			-- zl (the wall's mm), d0..d1 deep, turning lag degrees less
			local function plan(name, x, zl, u0, u1, d0, d1, lag)
				table.insert(it.sash_plan, {name, x, zl, lf.dir, sign, u0, u1, d0, d1, lag})
			end
			-- A sash's members around u0..u1, y0..y1, m wide, d0 to d1 deep
			local function members(g, u0, u1, ra, rb, m, d0, d1, col)
				local xa, xb = lf.dir * u0, lf.dir * u1
				xa, xb = math.min(xa, xb), math.max(xa, xb)
				local za, zb = math.min(-sign * d0, -sign * d1), math.max(-sign * d0, -sign * d1)
				B(g, xa, ra, za, xa + m, rb, zb, col)
				B(g, xb - m, ra, za, xb, rb, zb, col)
				B(g, xa + m, rb - m, za, xb - m, rb, zb, col)
				B(g, xa + m, ra, za, xb - m, ra + m, zb, col)
			end
			local u0, u1, hx = 0, lf.w, lf.x
			members(lg, u0, u1, ya, yb, sw, 0, sp, frame_col)
			plan("flange", hx, hzl, u0, u1, 0, sp, 0)
			if bw > 0 and sd > 0 then
				members(lg, u0 + SASH_IN, u1 - SASH_IN, ya + SASH_IN, yb - SASH_IN, bw,
						sp, sp + sd, frame_col)
				plan("body", hx, hzl, u0 + SASH_IN, u1 - SASH_IN, sp, sp + sd, 0)
			end
			pickable(pk, u0, u1, y0, y1, sp + sd)
			local gt = math.min(4, (sp + sd) / 2)
			local dg = math.max(gt, math.min(sp + sd - gt, sp))
			local ga, gb = lf.dir * (u0 + sw), lf.dir * (u1 - sw)
			B(gg, math.min(ga, gb), ya + sw, -sign * dg - gt, math.max(ga, gb), yb - sw,
					-sign * dg + gt, glass_col)
			plan("glass", hx, hzl, u0 + sw, u1 - sw, dg - gt, dg + gt, 0)
			commit(gg, glass_material)
			-- The outer sash of a 2+1 window, inward only, on its own hinge
			-- at its own room-face outer corner; its outer face on the lip.
			-- It turns OUTER_LAG less than the inner sash, at most 90 (user:
			-- the inner one opens past 90 where there is room, the outer one
			-- not; simplified: the two may overlap at some angles). A double
			-- casement's meet 4 apart in the middle,
			-- their middle stiles wider. Its bottom rail metal (the
			-- flashing's), its top sloping out and down 12, so the glass
			-- sheds onto the flashing
			local d_out = fd - math.min(LIP_D, fd)
			local d_in = d_out - OUTER_D
			local ext = def.leaf == 2 and SASH_IN - 2 or 0
			local ow = lf.w - 2 * SASH_IN + ext
			if not out and d_in - sd >= 20 and bw >= 20 and ow >= 4 * E.SASH_W and
					y1 - y0 - 2 * lap >= 4 * E.SASH_W then
				local ohx, ohz = lf.x + lf.dir * SASH_IN, zf_in - zs * d_in
				local og, onode, opk = hinge(ohx, ohz, math.max(0, math.min(angle - OUTER_LAG, 90)))
				local oy0, oy1 = ya + SASH_IN, yb - SASH_IN
				-- the glass between its stiles, u ga..gb
				local ga, gb = lf.dir * bw, lf.dir * (ow - bw - ext)
				local ox0, ox1 = math.min(0, lf.dir * ow), math.max(0, lf.dir * ow)
				local gx0, gx1 = math.min(ga, gb), math.max(ga, gb)
				local oa, ob = math.min(0, -sign * OUTER_D), math.max(0, -sign * OUTER_D)
				B(og, ox0, oy0, oa, gx0, oy1, ob, frame_col)
				B(og, gx1, oy0, oa, ox1, oy1, ob, frame_col)
				B(og, gx0, oy1 - bw, oa, gx1, oy1, ob, frame_col)
				local metal = def.mat_flashing ~= 0 and row(def.mat_flashing) or frame_col
				local yr = oy0 + bw - 12
				B(og, gx0, oy0, oa, gx1, yr, ob, metal)
				local function V(x, d, y)
					return V3(W(x), W(y), W(-sign * d))
				end
				local a, b = V(gx0, 0, yr + 12), V(gx1, 0, yr + 12)
				local c, d = V(gx1, OUTER_D, yr), V(gx0, OUTER_D, yr)
				tri(og, a, b, c, UP, metal)
				tri(og, a, c, d, UP, metal)
				local a2, b2 = V(gx0, 0, yr), V(gx1, 0, yr)
				tri(og, a, b, b2, V3(0, 0, sign), metal)
				tri(og, a, b2, a2, V3(0, 0, sign), metal)
				for _, x in ipairs({gx0, gx1}) do
					for _, nx in ipairs({1, -1}) do
						tri(og, V(x, 0, yr + 12), V(x, OUTER_D, yr), V(x, 0, yr),
								V3(nx, 0, 0), metal)
					end
				end
				plan("outer", ohx, ohz, 0, ow, 0, OUTER_D, OUTER_LAG)
				if down > 0 then
					local ba, bb = lf.dir * (u0 + sw), lf.dir * (u1 - sw)
					blind(lg, math.min(ba, bb), math.max(ba, bb), -sign * (sp + sd + 8))
					plan("blind", hx, hzl, u0 + sw, u1 - sw, sp + sd + 2, sp + sd + 14, 0)
				end
				pickable(opk, 0, ow, oy0, oy1, OUTER_D)
				commit(og, lit_material)
				local og2, onode2 = part()
				onode2.position = onode.position
				onode2.rotation = onode.rotation
				local zg = -sign * (OUTER_D - 12)
				B(og2, gx0, oy0 + bw - 8, zg - 2, gx1, oy1 - bw, zg + 2, glass_col)
				plan("oglass", ohx, ohz, bw, ow - bw - ext, OUTER_D - 14, OUTER_D - 10, OUTER_LAG)
				commit(og2, glass_material)
			end
			commit(lg, lit_material)
		else
			local lg, node, pk = hinge(lf.x, 0, angle)
			-- ([FP_ELEC_RUNS_3D] hidden with the runs shown)
			M.door_leaves[#M.door_leaves + 1] = node
			local x0, x1 = 0, lf.dir * lf.w
			if x1 < x0 then
				x0, x1 = x1, x0
			end
			pk.lo, pk.hi = {W(x0), W(y0), W(-LEAF_T / 2)}, {W(x1), W(y1), W(LEAF_T / 2)}
			it.leaves[#it.leaves + 1] = pk
			-- **A glazed leaf** (user): stiles and rails around a pane, the
			-- bottom rail a panel to 900 mm; a leaf too small for a pane
			-- is solid
			local st, top, bot = 120, 150, 900
			local ly1 = y1 - LEAF_GAP
			local lt = LEAF_T / 2
			-- A piece of it, its front half and back half each its side's
			local function LB(xa, ya, xb, yb)
				if leaf_back == leaf_col then
					B(lg, xa, ya, -lt, xb, yb, lt, leaf_col)
				else
					local plus, minus = leaf_col, leaf_back
					if sign < 0 then
						plus, minus = minus, plus
					end
					B(lg, xa, ya, 0, xb, yb, lt, plus)
					B(lg, xa, ya, -lt, xb, yb, 0, minus)
				end
			end
			if def.glazed == 1 and x1 - x0 > 2 * st + 100 and
					ly1 - y0 > top + bot + 200 then
				LB(x0, y0, x0 + st, ly1)
				LB(x1 - st, y0, x1, ly1)
				LB(x0 + st, y0, x1 - st, y0 + bot)
				LB(x0 + st, ly1 - top, x1 - st, ly1)
				commit(lg, lit_material)
				local gg, gnode = part()
				gnode.position = node.position
				gnode.rotation = node.rotation
				M.door_leaves[#M.door_leaves + 1] = gnode
				B(gg, x0 + st, y0 + bot, -4, x1 - st, ly1 - top, 4, glass_col)
				commit(gg, glass_material)
			else
				LB(x0, y0, x1, ly1)
				commit(lg, lit_material)
			end
		end
	end
end

-- The pictures: a quad each over the floors, its size its pixels times
-- its scale, drawn in the plan view and, if asked, in 3D
local function build_images()
	E.image_data = {}
	local d = S.drag
	for _, e in ipairs(of_type("image")) do
		local i = e.ints
		-- The plan's own images/ ([FP_PLANS] 3)
		local tex = e.strs.file ~= "" and magic.cache:GetResource("Texture2D",
				"main/images/" .. E.doc.plan_name .. "/" .. e.strs.file)
		if tex then
			local mat = image_materials[e.strs.file]
			if not mat and images_used < IMAGE_MATERIALS then
				images_used = images_used + 1
				mat = magic.cache:GetResource("Material", "main/image" ..
						images_used .. ".xml")
				mat:SetTexture(magic.TU_DIFFUSE, tex)
				image_materials[e.strs.file] = mat
			end
			local x, z = i.x, i.z
			if d and d.moved and d.kind == "move" and d.inst[e.id] then
				x, z = x + d.dx, z + d.dz
			end
			local hw, hh = tex.width * i.scale / 2000, tex.height * i.scale / 2000
			local foot, uv = {}, {{0, 1}, {1, 1}, {1, 0}, {0, 0}}
			for k, c in ipairs({{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) do
				local fx, _, fz = geom.rot(c[1] * hw, 0, c[2] * hh, 0, i.yaw / 1000, 0)
				foot[k] = {x + fx, z + fz}
			end
			E.image_data[e.id] = {foot = foot, locked = i.locked == 1}
			if mat and (S.view == "2d" or i.show3d == 1) then
				local node = P.images:CreateChild("image")
				E.built[#E.built + 1] = node
				local g = node:CreateComponent("CustomGeometry")
				g:SetNumGeometries(1)
				g:BeginGeometry(0, magic.TRIANGLE_LIST)
				local col = magic.Color(1, 1, 1, i.opacity / 1000)
				-- Over the floors, under everything else
				for _, t in ipairs({{1, 3, 2}, {1, 4, 3}}) do
					for _, k in ipairs(t) do
						g:DefineVertex(magic.Vector3(W(foot[k][1]), W(3), W(foot[k][2])))
						g:DefineNormal(UP)
						g:DefineColor(col)
						g:DefineTexCoord(magic.Vector2(uv[k][1], uv[k][2]))
					end
				end
				g:Commit()
				g:SetMaterial(0, mat)
			end
		end
	end
end

-- [FP_PROFILE_LAMP] Where a profile's light is (mm): its outline's
-- centroid, or its largest triangle's where a concave outline's is
-- outside it; turned as the instance. nil with no outline.
function M.profile_light(it)
	local pts = E.profile_points(it.def)
	if #pts < 3 then
		return nil
	end
	local cx, cy = geom.centroid(pts)
	if not geom.point_in_polygon(cx, cy, pts) then
		local best = -1
		for _, t in ipairs(geom.triangulate(pts)) do
			local a, b, c = pts[t[1]], pts[t[2]], pts[t[3]]
			local area = math.abs((b[1] - a[1]) * (c[2] - a[2]) -
					(c[1] - a[1]) * (b[2] - a[2]))
			if area > best then
				best = area
				cx, cy = (a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3
			end
		end
	end
	local lx, ly, lz = geom.rot(cx, cy, 0, it.pitch, it.yaw, it.roll)
	return it.ox + lx, it.oy + ly, it.oz + lz
end
-- A lamp's light's point (mm) but a volume's: a profile's above, else
-- its middle
function M.lamp_point(it)
	if it.profile then
		return M.profile_light(it)
	end
	return it.x, it.y, it.z
end
-- **An object group's lit lamps are one light** (user: "One light per
-- group"): at the middle of their points, in the brightest one's
-- material. A volume's regions are its own lights. Returns x, y, z, the
-- entry, or nil with none lit.
function M.group_light(g)
	local sx, sy, sz, n, best, bb = 0, 0, 0, 0, nil, -1
	for _, m in ipairs(g.lists.members) do
		local it = E.inst_data[m]
		if it and not it.voxel and not it.hosted and E.is_lamp(m) and lamp_on(m) then
			local x, y, z = M.lamp_point(it)
			if x then
				local mat = E.doc.ents[it.def].ints.mat
				sx, sy, sz, n = sx + x, sy + y, sz + z, n + 1
				if E.doc.ents[mat].ints.brightness > bb then
					best, bb = mat, E.doc.ents[mat].ints.brightness
				end
			end
		end
	end
	if n > 0 then
		return sx / n, sy / n, sz / n, best
	end
end
-- The point a lamp's light is at: its group's, if lit, else its own
function M.light_point(id)
	local it = E.inst_data[id]
	if it and not it.voxel then
		for _, g in ipairs(E.doc.of_type("objgroup")) do
			for _, m in ipairs(g.lists.members) do
				if m == id then
					local x, y, z = M.group_light(g)
					if x then
						return x, y, z
					end
				end
			end
		end
	end
	if it then
		return M.lamp_point(it)
	end
end

-- **An object's vertex tint**: the technical plan look's; a glass's
-- ([FP_GLASS_FROST], user: "0 = no glow, 100 = glow about as bright as the
-- lamp's lamp material itself", "take the average of those"): its lamps'
-- (its group's) lit lamp members' lamp entries (a volume's each lamp
-- cell, a piece's its own): their colour weighted by brightness, alpha 1
-- less the root of a tenth of their average brightness times frost %, as
-- Palette.glsl reads it; else plain, never a lamp's off look; a lamp's off
-- look. M.group_of, each member's group, made once a rebuild.
-- simplified: a volume's glass cells do not glow (one tint, the volume's,
-- for all its cells); the upgrade is a part of its own a glass entry in
-- voxel_geometry, its tint in the mesh's key. A glass curtain (blended,
-- glass_material) shows about its opacity's share of the glow; stairs
-- take no tint, so none
function M.obj_tint(id, mat)
	local t = M.tech_tint()
	local p = E.doc.ents[mat]
	if t or not (p and p.type == "palette" and p.ints.kind == 5) then
		return t or not lamp_on(id) and UNLIT or nil
	end
	if p.ints.frost == 0 then
		return WHITE
	end
	if not M.group_of then
		M.group_of = {}
		for _, gr in ipairs(E.doc.of_type("objgroup")) do
			for _, m in ipairs(gr.lists.members) do
				M.group_of[m] = gr
			end
		end
	end
	-- The lit lamp entries, by how many cells or pieces
	local count = {}
	for _, l in ipairs(M.group_of[id] and M.group_of[id].lists.members or {}) do
		if E.is_lamp(l) and lamp_on(l) then
			local d = E.doc.ents[l].ints.def
			local def = E.doc.ents[d].ints
			for _, m in pairs(def.kind == KIND.voxel and E.doc.voxels[d] or {def.mat}) do
				if is_lamp_entry(m) then
					count[m] = (count[m] or 0) + 1
				end
			end
		end
	end
	local r, g, b, br, n = 0, 0, 0, 0, 0
	for m, k in pairs(count) do
		local q = E.doc.ents[m].ints
		local c, w = rgb_color(kelvin_rgb(q.temperature)), q.brightness / 1000 * k
		r, g, b, br, n = r + c.r * w, g + c.g * w, b + c.b * w, br + w, n + k
	end
	if br == 0 then
		return WHITE
	end
	local glow = math.min(10, br / n * p.ints.frost / 100)
	return magic.Color(r / br, g / br, b / br, math.max(1 / 255, 1 - math.sqrt(glow / 10)))
end

local build_lamps
do
	-- A point light at (x, y, z) mm in a lamp entry's colour and brightness
	local function lamp_light(x, y, z, entry)
		local p = E.doc.ents[entry].ints
		local node = P.lamps:CreateChild("lamp")
		E.built[#E.built + 1] = node
		M.own_node(node)
		node.position = magic.Vector3(W(x), W(y), W(z))
		local light = node:CreateComponent("Light")
		light.lightType = magic.LIGHT_POINT
		light.color = rgb_color(kelvin_rgb(p.temperature))
		-- 1 is 100 %, a lamp's beside the sun (user, 2026-10-02); in
		-- proportion to it, as the lamp's surface is (Palette.glsl)
		local b = p.brightness / 1000
		light.brightness = 0.65 * b * M.daylight.PHYS.lamp
		light.range = 2 + 0.8 * b
		-- [FP_LAMP_ROOMS] Its room's alone; under "Shadows" it casts them
		light.lightMask = M.mask_near(x, z)
		light.castShadows = S.lighting == "pbr_shadow"
		M.lamps_built[#M.lamps_built + 1] = light
		return node
end

-- The lamps that are on: each connected region of a volume's lamp voxels
-- is one light at its middle, not one per voxel; a box, furniture or a
-- curtain of a lamp material is one at its centre, a profile one at its
-- outline's centroid ([FP_PROFILE_LAMP]); a group's lit ones, one
-- (M.group_light), which a drag puts again (M.group_lights, rebuild_light).
-- Only under PBR (user): in the unlit look, and so in the plan view, a
-- lamp's light only oversaturates.
build_lamps = function()
	M.lamps_built, M.group_lights = {}, {}
	if not M.pbr_now() then
		return
	end
	local grouped = {}
	M.geo_owner = nil
	for _, g in ipairs(E.doc.of_type("objgroup")) do
		for _, m in ipairs(g.lists.members) do
			grouped[m] = true
		end
		local x, y, z, entry = M.group_light(g)
		if x then
			M.group_lights[#M.group_lights + 1] = {node = lamp_light(x, y, z, entry),
					id = g.id}
		end
	end
	for id, it in pairs(E.inst_data) do
		M.geo_owner = id
		if lamp_on(id) and not it.hosted then
			local def = E.doc.ents[it.def].ints
			if it.voxel then
				local vox = E.doc.voxels[it.def] or {}
				local lit = {}
				for key, m in pairs(vox) do
					if is_lamp_entry(m) then
						lit[key] = m
					end
				end
				local seen = {}
				for key, m in pairs(lit) do
					if not seen[key] then
						-- The region this voxel is in, by its six neighbours
						local stack, n, sx, sy, sz = {key}, 0, 0, 0, 0
						seen[key] = true
						while #stack > 0 do
							local k = table.remove(stack)
							local x, y, z = E.doc.voxel_cell(k)
							n, sx, sy, sz = n + 1, sx + x + 0.5, sy + y + 0.5, sz + z + 0.5
							for _, f in ipairs(FACES) do
								local nk = E.doc.voxel_key(x + f[1], y + f[2], z + f[3])
								if lit[nk] and not seen[nk] then
									seen[nk] = true
									stack[#stack + 1] = nk
								end
							end
						end
						local lx, ly, lz = geom.rot(sx / n * it.size, sy / n * it.size,
								sz / n * it.size, it.pitch, it.yaw, it.roll)
						lamp_light(it.ox + lx, it.oy + ly, it.oz + lz, m)
					end
				end
			elseif not grouped[id] and E.is_lamp(id) then
				local x, y, z = M.lamp_point(it)
				if x then
					lamp_light(x, y, z, def.mat)
				end
			end
		end
	end
	M.geo_owner = nil
end

end

-- simplified: everything is rebuilt on any change, which at a few hundred
-- walls is milliseconds; the upgrade is rebuilding only what is at the
-- nodes that moved
local rebuild
do
-- Stairwells ([FP_LAYOUTS]): stairs whose top is within STAIRWELL mm of
-- another layout's floor cut their footprint out of that floor and out of
-- the ceilings of their own. layouts: every layout, cur the current one's
-- fields. Returns layout id -> {floor = {pts, ...}, ceiling = {...}}.
local STAIRWELL = 200
function place.stairwells(layouts, cur)
	local out, rels, list = {}, {}, {}
	for _, l in ipairs(layouts) do
		out[l.id] = {floor = {}, ceiling = {}}
		rels[l.id] = place.rel(l.ints, cur)
		S.view_layout = l.id
		for _, e in ipairs(of_type("instance")) do
			local i = e.ints
			local def = E.doc.ents[i.def]
			if def and def.ints.kind == KIND.stairs and i.pitch == 0 and
					i.roll == 0 then
				local p = def.ints
				local top = i.align == 1 and M.ceiling_at(i.x, i.z) - i.offset or
						i.offset + p.h
				local foot = {}
				for k, c in ipairs({{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) do
					local fx, _, fz = geom.rot(c[1] * p.w / 2, 0, c[2] * p.d / 2, 0,
							i.yaw / 1000, 0)
					foot[k] = {i.x + fx, i.z + fz}
				end
				if not geom.is_ccw(foot) then
					foot = {foot[4], foot[3], foot[2], foot[1]}
				end
				list[#list + 1] = {layout = l.id, top = top, foot = foot}
			end
		end
	end
	S.view_layout = S.layout
	for _, st in ipairs(list) do
		local r = rels[st.layout]
		for id, u in pairs(rels) do
			if id ~= st.layout and math.abs(st.top + r.y - u.y) <= STAIRWELL then
				local pts = {}
				for k, q in ipairs(st.foot) do
					local x, _, z = place.point(r, q[1], 0, q[2])
					local ux, _, uz = place.unpoint(u, x, 0, z)
					pts[k] = {ux, uz}
				end
				table.insert(out[id].floor, pts)
				table.insert(out[st.layout].ceiling, st.foot)
			end
		end
	end
	return out
end

-- Walking changes the current layout (geom.pick_floor)
function place.follow(w)
	local floors = {}
	for _, l in ipairs(place.layers) do
		local lx, _, lz = place.unpoint(l.rel, w.x, 0, w.z)
		local under = false
		for _, r in pairs(l.rooms) do
			if geom.point_in_polygon(lx, lz, r.pts) then
				under = true
				break
			end
		end
		floors[#floors + 1] = {id = l.id, y = l.rel.y, under = under}
	end
	local id = geom.pick_floor(floors, S.layout, w.feet)
	if id then
		place.switch(id)
		-- Stale until the rebuild the switch asks for
		place.layers = {}
		E.doc.notice("On " .. E.doc.ents[id].strs.name)
	end
end

-- **What of the open sky's light each room gets** ([FP_DAYLIGHT]): its
-- daylight factor from the glass it has -- windows, glazed doors and
-- openings, found on either side of their walls -- over its floor
-- (daylight.lua), kept as 1 - it by room id, and the lookup tri() makes
-- for a face in the layout's own frame. simplified: the sky's share only;
-- the sun a room's windows let in lights the floor it falls on and not
-- the rest of the room, which a bounce term would.
-- **Each room's slot**, 1 to 255, over the whole rebuild (0: outdoors,
-- or no slot left): its row in the room table, which the texture
-- coordinate's y carries as slot + 1 - daylight factor. And what its
-- sunlight bounce is worked out from (M.room_bounce): the glass to the
-- outside with which way it faces, in the scene's frame, and the room's
-- floor colour and surfaces.
-- Kept over rebuilds, so that a room keeps its row and its probe; a room
-- gone frees its slot at the end of the rebuild
M.room_slot, M.slot_owner, M.room_light, M.room_seen = {}, {}, {}, {}
-- And each slot's probes (M.room_probes): the rows of the probes' atlas
-- they are drawn in, {first, n, and the first's and the last's x and z in
-- the scene's frame, m}; each row's slot, where its probe stands (the
-- scene's frame, mm) and whether its six faces have been drawn
-- (M.probes_tick)
M.probe_rows, M.row_owner, M.probe_pos, M.probe_ready = {}, {}, {}, {}
local function entry_albedo(id)
	local e = id and E.doc.ents[id]
	if not e or e.type ~= "palette" then
		return {r = 0.5, g = 0.5, b = 0.5}
	end
	local p = e.ints
	local function lin(rgb)
		return {r = (math.floor(rgb / 65536) / 255) ^ 2.2,
				g = (math.floor(rgb / 256) % 256 / 255) ^ 2.2,
				b = (rgb % 256 / 255) ^ 2.2}
	end
	local base, paint = lin(p.base), lin(p.color)
	local k = p.finish == 1 and 1 or p.finish == 2 and p.opacity / 1000 or 0
	local function ch(c)
		local nat = base[c]
		return p.finish == 0 and nat * paint[c] or nat + (paint[c] - nat) * k
	end
	return {r = ch("r"), g = ch("g"), b = ch("b")}
end
M.entry_albedo = entry_albedo

-- A room's walls' albedo: their faces' to it, by their length
function M.wall_albedo(rd)
	local sum, len = {r = 0, g = 0, b = 0}, 0
	for i = 1, #rd.ids do
		local wid, forward = wall_between(rd.ids[i], rd.ids[i % #rd.ids + 1])
		local p, q = rd.pts[i], rd.pts[i % #rd.pts + 1]
		local l = geom.len(q[1] - p[1], q[2] - p[2])
		local w = wid and E.doc.ents[wid]
		-- The room is left of its counter-clockwise edges
		local m = w and (forward and w.ints.mat_left or w.ints.mat_right)
		local a = entry_albedo(m == 0 and facade or m)
		sum.r, sum.g, sum.b = sum.r + a.r * l, sum.g + a.g * l, sum.b + a.b * l
		len = len + l
	end
	if len <= 0 then
		return {r = 0.5, g = 0.5, b = 0.5}
	end
	return {r = sum.r / len, g = sum.g / len, b = sum.b / len}
end

-- **A room's probes** (user, 2026-10-01: one in the middle of a long room
-- lit its far wall as if it were by the sun's patch at the other end; the
-- path-traced reference had that wall at under half): along the room's
-- longest edge, one every 2 m or so, up to four, at a standing eye's
-- height or half the ceiling's. Rows of the atlas (PROBE_ROWS) for them,
-- next to each other, kept while their number is; fewer when there are
-- not enough, none past that.
-- simplified: on the line through the middle of the room across that
-- edge; a probe that is not in the room (an L) is put in its first
-- triangle's middle
M.PROBE_GAP, M.PROBES_MAX = 2000, 4
function M.free_rows(slot)
	local pr = M.probe_rows[slot]
	if not pr then
		return
	end
	for row = pr.first, pr.first + pr.n - 1 do
		M.row_owner[row], M.probe_pos[row], M.probe_ready[row] = nil, nil, nil
	end
	M.probe_rows[slot] = nil
end
function M.room_probes(slot, rd, e)
	local pts = #rd.inner >= 3 and rd.inner or rd.pts
	local ux, uz, best = 1, 0, 0
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		local l = geom.len(q[1] - p[1], q[2] - p[2])
		if l > best then
			best, ux, uz = l, (q[1] - p[1]) / l, (q[2] - p[2]) / l
		end
	end
	local t0, t1, s0, s1 = math.huge, -math.huge, math.huge, -math.huge
	for _, p in ipairs(pts) do
		local t, sv = p[1] * ux + p[2] * uz, -p[1] * uz + p[2] * ux
		t0, t1 = math.min(t0, t), math.max(t1, t)
		s0, s1 = math.min(s0, sv), math.max(s1, sv)
	end
	local n = math.max(1, math.min(M.PROBES_MAX, math.ceil((t1 - t0) / M.PROBE_GAP)))
	-- The rows: the same ones while the number is the same
	local pr = M.probe_rows[slot]
	if not pr or pr.n ~= n then
		M.free_rows(slot)
		pr = nil
		for want = n, 1, -1 do
			for first = 1, M.PROBE_ROWS - want do
				local free = true
				for row = first, first + want - 1 do
					free = free and not M.row_owner[row]
				end
				if free then
					pr = {first = first, n = want}
					break
				end
			end
			if pr then
				break
			end
		end
		if not pr then
			return
		end
		for row = pr.first, pr.first + pr.n - 1 do
			M.row_owner[row] = slot
		end
		M.probe_rows[slot] = pr
	end
	n = pr.n
	local y = math.min(1500, room_ceiling(e) / 2)
	local sm = (s0 + s1) / 2
	local r = M.cur_rel or place.WORLD
	for i = 1, n do
		local t = t0 + (t1 - t0) * (i - 0.5) / n
		local x, z = t * ux - sm * uz, t * uz + sm * ux
		if not geom.point_in_polygon(x, z, pts) then
			local tri = geom.triangulate(pts)[1]
			if tri then
				x = (pts[tri[1]][1] + pts[tri[2]][1] + pts[tri[3]][1]) / 3
				z = (pts[tri[1]][2] + pts[tri[2]][2] + pts[tri[3]][2]) / 3
			end
		end
		local px, py, pz = place.point(r, x, y, z)
		M.probe_pos[pr.first + i - 1] = {x = px, y = py, z = pz}
	end
	local a, b = M.probe_pos[pr.first], M.probe_pos[pr.first + n - 1]
	pr.x0, pr.z0, pr.x1, pr.z1 = W(a.x), W(a.z), W(b.x), W(b.z)
	-- and the room's box, which the probes' light is put back on
	-- (Palette.glsl's RoomAmbient): a corner, the along axis, the extents
	-- along it and across, the floor's and the ceiling's height; m
	local ox, oy, oz = place.point(r, t0 * ux - s0 * uz, 0, t0 * uz + s0 * ux)
	local ax, _, az = place.point(r, ux, 0, uz)
	local zx, _, zz = place.point(r, 0, 0, 0)
	pr.box = {ox = W(ox), oz = W(oz), ux = ax - zx, uz = az - zz,
			lu = W(t1 - t0), lv = W(s1 - s0), y0 = W(oy), y1 = W(oy + room_ceiling(e))}
end

-- Where along a room's probes a point (the scene's frame, m) is: the row
-- before it, the row after and how far between
function M.probe_at(pr, x, z)
	if pr.n < 2 then
		return pr.first, pr.first, 0
	end
	local dx, dz = pr.x1 - pr.x0, pr.z1 - pr.z0
	local t = ((x - pr.x0) * dx + (z - pr.z0) * dz) / (dx * dx + dz * dz)
	t = math.max(0, math.min(1, t)) * (pr.n - 1)
	local i = math.min(math.floor(t), pr.n - 2)
	return pr.first + i, pr.first + i + 1, t - i
end
function M.room_occlusion()
	local glass = {}
	local sunward = {}
	for iid, it in pairs(E.inst_data) do
		local def = it.hosted and it.frame and E.doc.ents[it.def]
		local d = def and def.ints
		local a = 0
		if d and d.kind == KIND.window then
			-- less what its blind keeps out
			-- (a double casement's two middle stiles too)
			a = math.max(0, d.w - 2 * E.GLASS_IN - (d.leaf == 2 and 2 * E.SASH_W or 0)) *
					math.max(0, d.h - 2 * E.GLASS_IN) *
					M.blinds_through(iid)
		elseif d and d.kind == KIND.opening then
			a = d.w * d.h
		elseif d and d.kind == KIND.door and d.glazed == 1 then
			a = math.max(0, d.w - 240) * math.max(0, d.h - 1050)
		end
		if a > 0 then
			local f = it.frame
			local off = f.lo + f.ro + 100
			local side = {}
			for _, sgn in ipairs({1, -1}) do
				side[sgn] = room_at(it.x + f.nx * off * sgn, it.z + f.nz * off * sgn)
				local rid = side[sgn]
				if rid then
					glass[rid] = (glass[rid] or 0) + a
				end
			end
			-- Glass with the outside behind it lets the sun in: facing
			-- away from the room, in the scene's frame
			local through = d.kind == KIND.opening and 1 or 0.75
			for _, sgn in ipairs({1, -1}) do
				local rid = side[sgn]
				if rid and not side[-sgn] then
					local r = M.cur_rel or place.WORLD
					local x0, _, z0 = place.point(r, 0, 0, 0)
					local x1, _, z1 = place.point(r, -f.nx * sgn, 0, -f.nz * sgn)
					local l = sunward[rid] or {}
					sunward[rid] = l
					-- and its middle in the scene's frame, in metres, for the
					-- light the probes see from it (M.cpu_cubes)
					local cx, cy, cz = place.point(r, it.x, (it.y0 + it.y1) / 2, it.z)
					l[#l + 1] = {a = a / 1e6 * through, ox = x1 - x0, oz = z1 - z0,
							x = W(cx), y = W(cy), z = W(cz), through = through}
				end
			end
		end
	end
	M.room_occ = {}
	for id, rd in pairs(E.room_data) do
		local occ = 1 - M.daylight.daylight_factor(glass[id] or 0, rd.net)
		local slot = M.room_slot[id]
		if not slot then
			for k = 1, 255 do
				if not M.slot_owner[k] then
					slot = k
					M.slot_owner[k] = id
					M.room_slot[id] = slot
					break
				end
			end
		end
		M.room_seen[id] = true
		-- Packed: slot + occ, occ under 1
		M.room_occ[id] = (slot or 0) + math.min(occ, 0.995)
		if slot then
			local e = E.doc.ents[id]
			local perim = 0
			for i = 1, #rd.pts do
				local p, q = rd.pts[i], rd.pts[i % #rd.pts + 1]
				perim = perim + geom.len(q[1] - p[1], q[2] - p[2])
			end
			local floor = rd.net / 1e6
			local height = room_ceiling(e) / 1000
			local _, fy = place.point(M.cur_rel or place.WORLD, 0, 0, 0)
			M.room_light[slot] = {wins = sunward[id] or {},
					area = 2 * floor + perim / 1000 * height,
					floor_area = floor, wall_area = perim / 1000 * height,
					floor = entry_albedo(e.ints.mat_floor),
					ceiling = entry_albedo(e.ints.mat_ceiling),
					wall = M.wall_albedo(rd), height = height,
					floor_y = W(fy)}
			M.room_probes(slot, rd, e)
		end
	end
	M.tri_occ, M.tri_occ_fn = 0, function(xm, zm)
		local id = room_at(xm * 1000, zm * 1000)
		return id and M.room_occ[id] or 0
	end
end

-- **The sun a room's windows let in, bounced** (user, 2026-10-01): what
-- comes through the glass facing the sun lands on the floor, which sends
-- its colour of it back into the room; spread over the room's surfaces
-- and taken up again by them, half each time (1 / (1 - 0.5)). As the
-- shader's ambient adds it: irradiance over pi. For a room without
-- probes; with them, the probes' light is the ambient (M.cpu_cubes, or
-- the cube mode's drawn ones).
-- simplified: the patch is taken to land on the floor, whatever the
-- sun's height, and nothing outside shades a window
--
-- **The room table**, eight texels a row (Palette.glsl's RoomTexel). By
-- the room's slot: the bounce as sqrt(L / 16) and whether the room's
-- probes are there to light it (alpha); its first probe row and their
-- number (/ 255); its box (M.room_probes): the corner's x and z, the
-- extents along and across, the along axis's x and z, the floor's and the
-- ceiling's height. By a probe's row: its x and z, and its y and its
-- room's slot (/ 255). A length is
-- 16 bits in two bytes, 4 mm a step from -131 m; the axis 16 bits from -1
-- to 1.
M.ROOM_TABLE_ROWS = 256
-- The table's image and texture, the texture held by the cache and read by
-- name by the grid's pass (fp_grid.xml): made, empty, before the grid's
-- view is, which drops a name it does not find on its first frame for
-- good ([FP_WHITE_CONNECT])
function M.room_table_init()
	if not M.room_table then
		local image = magic.Image:new()
		assert(image:SetSize(8, M.ROOM_TABLE_ROWS, 4), "room table image")
		image:Clear(magic.Color(0, 0, 0, 0))
		assert(magic.cache:AddManualResource(image, "fp_room_table_image"),
				"room table image in the cache")
		local texture = magic.Texture2D:new()
		texture:SetNumLevels(1)
		assert(texture:SetData(image), "room table texture")
		texture.filterMode = magic.FILTER_NEAREST
		assert(magic.cache:AddManualResource(texture, "fp_room_table"),
				"room table in the cache")
		M.room_table_image, M.room_table = image, texture
	end
	return M.room_table_image, M.room_table
end
function M.room_bounce(tx, h, tz, light)
	M.bounce_args = {tx, h, tz, light}
	local image, texture = M.room_table_init()
	-- The texels as one list (buildat.set_image_data), four numbers each
	local W8 = 8
	local v = {}
	for i = 1, W8 * M.ROOM_TABLE_ROWS * 4 do
		v[i] = 0
	end
	local function put(x, y, r, g, b, a)
		local i = (y * W8 + x) * 4
		v[i + 1], v[i + 2], v[i + 3], v[i + 4] = r, g, b, a
	end
	local function c16(x, y, a, b, unit)
		local function k(val)
			if unit then
				return math.max(0, math.min(65535, math.floor((val + 1) * 32767.5 + 0.5)))
			end
			return math.max(0, math.min(65535, math.floor(val / 0.004 + 0.5) + 32768))
		end
		local ka, kb = k(a), k(b)
		put(x, y, math.floor(ka / 256) / 255, ka % 256 / 255,
				math.floor(kb / 256) / 255, kb % 256 / 255)
	end
	local e = h > 0 and light.sun or 0
	local sc = light.sun_color
	local drawn = S.lighting == "pbr_cube" or S.lighting == "pbr_shadow"
	for slot, rl in pairs(M.room_light) do
		local c = {0, 0, 0}
		if e > 0 then
			local flux = 0
			for _, w in ipairs(rl.wins) do
				flux = flux + w.a * e * math.max(0, w.ox * tx + w.oz * tz)
			end
			local k = flux / math.max(rl.area, 1) / 0.5 / math.pi
			c = {k * rl.floor.r * sc.r, k * rl.floor.g * sc.g, k * rl.floor.b * sc.b}
		end
		local pr = M.probe_rows[slot]
		local ready = pr ~= nil
		if pr and drawn then
			for row = pr.first, pr.first + pr.n - 1 do
				ready = ready and M.probe_ready[row] == true
			end
		end
		put(0, slot, math.sqrt(math.min(c[1], 16) / 16),
				math.sqrt(math.min(c[2], 16) / 16),
				math.sqrt(math.min(c[3], 16) / 16), ready and 1 or 0)
		if pr then
			put(1, slot, pr.first / 255, pr.n / 255, 0, 0)
			local b = pr.box
			c16(2, slot, b.ox, b.oz)
			c16(3, slot, b.lu, b.lv)
			c16(4, slot, b.ux, b.uz, true)
			c16(5, slot, b.y0, b.y1)
		end
	end
	-- By a probe's row: its place, and its room's slot
	for row, at in pairs(M.probe_pos) do
		c16(6, row, W(at.x), W(at.z))
		c16(7, row, W(at.y), 0)
		v[(row * W8 + 7) * 4 + 3] = (M.row_owner[row] or 0) / 255
	end
	buildat.set_image_data(image, v)
	-- False when the device is lost: a probe's last frame after quit
	-- ([CHECK_TIMING_LIMITS]); a later bounce sets it again
	if not texture:SetData(image) then return end
	texture.filterMode = magic.FILTER_NEAREST
	for _, m in ipairs(M.palette_mats()) do
		m:SetTexture(magic.TU_SPECULAR, texture)
	end
	M.cpu_cubes(tx, h, tz, light)
end

-- **The probes' light worked out here** (plain PBR, user 2026-10-01: the
-- mode without the drawn probes, to come close to the path-traced
-- reference too): each probe's cells (M.PROBE_K by M.PROBE_K a face, as
-- the reduce pass has the drawn ones) as they would have seen the room's
-- box. Where a cell's middle looks, the box is the room's surfaces -- the
-- ceiling up, the floor down, the walls round -- at their albedo times
-- the room's light, as an integrating sphere has it: the sky's flux
-- through the glass spread over the surfaces, and what they and the
-- sun's patches send on, again and again (1 / (1 - the mean albedo), a
-- channel at a time, which is the room's colour cast); and on them the
-- sources, by the share of the cell that sees them: each window's view
-- of half sky and half ground, and each sun's patch, the window's area
-- where the sun through its middle lands on the box, at that face's
-- albedo times the sun on it. Palette.glsl puts the cells back on the box
-- for each surface, near and far as they are. In a 6 * K * K by
-- PROBE_ROWS texture as sqrt(L / 16).
-- simplified: a window and a patch are discs; glass between rooms lets
-- nothing through; a source is not shaded; the surfaces are lit evenly
M.PROBE_K = 2
M.FACE_AXES = {{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1},
		{0, 0, -1}}
-- Each face's right and up, as Palette.glsl's ProbeSample has the face
-- cameras' (PROBE_FACES)
M.FACE_RU = {{{0, 0, -1}, {0, 1, 0}}, {{0, 0, 1}, {0, 1, 0}},
		{{1, 0, 0}, {0, 0, -1}}, {{1, 0, 0}, {0, 0, 1}},
		{{1, 0, 0}, {0, 1, 0}}, {{-1, 0, 0}, {0, 1, 0}}}
-- Where a ray from p (local to the box: along, up, across) leaves the box,
-- and the face's inward normal
function M.box_exit(b, p, d)
	local lo, hi = {0, b.y0, 0}, {b.lu, b.y1, b.lv}
	local tmin, axis = math.huge, 1
	for i = 1, 3 do
		if math.abs(d[i]) > 1e-9 then
			local t = ((d[i] > 0 and hi[i] or lo[i]) - p[i]) / d[i]
			if t < tmin then
				tmin, axis = t, i
			end
		end
	end
	local n = {0, 0, 0}
	n[axis] = d[axis] > 0 and -1 or 1
	tmin = math.max(tmin, 0)
	return {p[1] + d[1] * tmin, p[2] + d[2] * tmin, p[3] + d[3] * tmin}, n
end
function M.cpu_cubes(tx, h, tz, light)
	local K = M.PROBE_K
	local image = M.cpu_cells_init()
	M.cpu_cube = {}
	-- The texels as one list (buildat.set_image_data)
	local cw = 6 * K * K
	local v = {}
	for i = 1, cw * M.PROBE_ROWS * 4 do
		v[i] = 0
	end
	local rgb = M.ground_rgb()
	local function lin(v)
		return (v / 255) ^ 2.2
	end
	local ground = {lin(math.floor(rgb / 65536)), lin(math.floor(rgb / 256) % 256),
			lin(rgb % 256)}
	local sky = {light.ambient.r, light.ambient.g, light.ambient.b}
	local sc = {light.sun_color.r, light.sun_color.g, light.sun_color.b}
	local e_sun = h > 0 and light.sun or 0
	local view = {}
	for c = 1, 3 do
		view[c] = 0.5 * sky[c] + 0.5 * ground[c] * (e_sun * math.max(h, 0) / math.pi + sky[c])
	end
	for slot, pr in pairs(M.probe_rows) do
		local rl = M.room_light[slot]
		local b = pr.box
		if rl and b then
			local function ch(t)
				return {t.r, t.g, t.b}
			end
			local rf, rc, rw = ch(rl.floor), ch(rl.ceiling), ch(rl.wall)
			local function albedo(n)
				return n[2] > 0.5 and rf or n[2] < -0.5 and rc or rw
			end
			-- The scene's frame to the box's: along, up, across
			local function loc(x, y, z)
				local dx, dz = x - b.ox, z - b.oz
				return {dx * b.ux + dz * b.uz, y, -dx * b.uz + dz * b.ux}
			end
			local function dir(x, y, z)
				return {x * b.ux + z * b.uz, y, -x * b.uz + z * b.ux}
			end
			local A = math.max(rl.area, 1)
			-- The sources, discs on the box: middle, inward normal, area,
			-- radiance
			local sources = {}
			local phi_win, phi_ref = {0, 0, 0}, {0, 0, 0}
			local s = dir(tx, h, tz)
			for _, w in ipairs(rl.wins) do
				-- The window on its wall's face of the box: its middle (on
				-- the wall's line) brought onto the box, facing in
				local c = loc(w.x, w.y, w.z)
				local at = {math.max(0, math.min(b.lu, c[1])),
						math.max(b.y0, math.min(b.y1, c[2])), math.max(0, math.min(b.lv, c[3]))}
				local inward = dir(-w.ox, 0, -w.oz)
				local n = math.abs(inward[1]) > math.abs(inward[3]) and
						{inward[1] > 0 and 1 or -1, 0, 0} or {0, 0, inward[3] > 0 and 1 or -1}
				sources[#sources + 1] = {p = at, n = n, a = w.a, l = view}
				for i = 1, 3 do
					phi_win[i] = phi_win[i] + math.pi * view[i] * w.a
				end
				local cosw = w.ox * tx + w.oz * tz
				if e_sun > 0 and cosw > 0 then
					local pp, pn = M.box_exit(b, at, {-s[1], -s[2], -s[3]})
					local cosf = math.max(0.05, s[1] * pn[1] + s[2] * pn[2] + s[3] * pn[3])
					local alb = albedo(pn)
					local lp = {}
					for i = 1, 3 do
						phi_ref[i] = phi_ref[i] + alb[i] * e_sun * cosw * w.a * sc[i]
						lp[i] = alb[i] * e_sun * cosf * w.through * sc[i] / math.pi
					end
					sources[#sources + 1] = {p = pp, n = pn,
							a = math.min(w.a / w.through * cosw / cosf, rl.floor_area), l = lp}
				end
			end
			-- The surfaces' irradiance: the sky's direct, spread, and what
			-- has been reflected once or more
			local eu = {}
			for i = 1, 3 do
				local mean = (rl.floor_area * (rf[i] + rc[i]) + rl.wall_area * rw[i]) / A
				eu[i] = phi_win[i] / A + (phi_ref[i] + mean * phi_win[i]) /
						(A * (1 - math.min(mean, 0.95)))
			end
			for row = pr.first, pr.first + pr.n - 1 do
				local pw = M.probe_pos[row]
				local q = loc(W(pw.x), W(pw.y), W(pw.z))
				local cells = {}
				for f = 1, 6 do
					local fa, ru = M.FACE_AXES[f], M.FACE_RU[f]
					for cy = 0, K - 1 do
						for cx = 0, K - 1 do
							-- Three by three looks in the cell, at what the box
							-- is there
							local sum = {0, 0, 0}
							for sy = 0, 2 do
								for sx = 0, 2 do
									local a = 2 * (cx + (sx + 0.5) / 3) / K - 1
									local bb = 1 - 2 * (cy + (sy + 0.5) / 3) / K
									local d = dir(fa[1] + ru[1][1] * a + ru[2][1] * bb,
											fa[2] + ru[1][2] * a + ru[2][2] * bb,
											fa[3] + ru[1][3] * a + ru[2][3] * bb)
									local hp, hn = M.box_exit(b, q, d)
									local alb = albedo(hn)
									local l = {alb[1] * eu[1] / math.pi,
											alb[2] * eu[2] / math.pi, alb[3] * eu[3] / math.pi}
									for _, src in ipairs(sources) do
										local dx, dy, dz = hp[1] - src.p[1], hp[2] - src.p[2],
												hp[3] - src.p[3]
										if hn[1] * src.n[1] + hn[2] * src.n[2] +
												hn[3] * src.n[3] > 0.9 and
												dx * dx + dy * dy + dz * dz < src.a / math.pi then
											l = src.l
										end
									end
									for i = 1, 3 do
										sum[i] = sum[i] + l[i] / 9
									end
								end
							end
							cells[#cells + 1] = sum
						end
					end
				end
				M.cpu_cube[row] = cells
				for i, c in ipairs(cells) do
					local o = (row * cw + i - 1) * 4
					v[o + 1] = math.sqrt(math.min(c[1], 16) / 16)
					v[o + 2] = math.sqrt(math.min(c[2], 16) / 16)
					v[o + 3] = math.sqrt(math.min(c[3], 16) / 16)
					v[o + 4] = 1
				end
			end
		end
	end
	buildat.set_image_data(image, v)
	assert(M.cpu_cube_texture:SetData(image), "cpu cubes texture")
	M.cpu_cube_texture.filterMode = magic.FILTER_NEAREST
	M.grid_bake()
end
-- The worked out cells' image and texture, by name for the grid's pass:
-- held by the cache, as one nothing holds is freed under the next SetData
function M.cpu_cells_init()
	if not M.cpu_cube_image then
		local image = magic.Image:new()
		assert(image:SetSize(6 * M.PROBE_K * M.PROBE_K, M.PROBE_ROWS, 4),
				"cpu cubes image")
		local texture = magic.Texture2D:new()
		texture:SetNumLevels(1)
		assert(magic.cache:AddManualResource(image, "fp_cpu_cubes_image"),
				"cpu cubes image in the cache")
		assert(magic.cache:AddManualResource(texture, "fp_cpu_cubes"),
				"cpu cubes in the cache")
		assert(texture:SetData(image), "cpu cubes texture")
		M.cpu_cube_image, M.cpu_cube_texture = image, texture
	end
	return M.cpu_cube_image
end
-- The rooms' grid drawn again, at the next frame, when what it is from has
-- changed: the room table, the worked out cells, the mode
function M.grid_bake()
	if M.probe then
		M.probe.grid_surface:QueueUpdate()
	end
end

-- **A probe in each room** (3D lighting "PBR with room cube maps", user,
-- 2026-10-01): the room seen from its middle in six 90 degree faces,
-- drawn in HDR into a row of an atlas, PROBE_T a face, a row a room slot;
-- and each face averaged into a texel of a 6 by PROBE_ROWS table by the
-- reduce pass (probe_reduce.xml), which is the ambient cube a surface
-- takes its indirect light from (Palette.glsl). One face is drawn a
-- frame, round all the rooms, so a change in the light reaches a room's
-- probe in a second or so for ten rooms. Each face sees the probes of the
-- frames before, so the light bounces on.
-- simplified: one probe a room, so all of a room is lit as from its
-- middle; a slot over PROBE_ROWS - 1 has none, and its room is lit as
-- without the cubes. A float16 render target has no mips on the driver
-- this was written on (extensions/launch_world's [PBR_HDR] finding), so
-- the average is the reduce pass's and a reflection is sharp.
local PROBE_T, PROBE_ROWS = 32, 64
M.PROBE_ROWS = PROBE_ROWS
-- Pitch and yaw of each face's camera: +X, -X, +Y, -Y, +Z, -Z, which is
-- the order and the axes Palette.glsl's ProbeUV reads them in
local PROBE_FACES = {{0, 90}, {0, -90}, {-90, 0}, {90, 0}, {0, 0}, {0, 180}}
local function probes_init()
	if M.probe then
		return M.probe
	end
	local p = {i = 0}
	local f16 = magic.Graphics.GetRGBAFloat16Format()
	local atlas = magic.Texture2D:new()
	atlas:SetNumLevels(1)
	assert(atlas:SetSize(6 * PROBE_T, PROBE_ROWS * PROBE_T, f16,
			magic.TEXTURE_RENDERTARGET), "the probes' atlas")
	atlas.filterMode = magic.FILTER_BILINEAR
	-- By name, for the reduce pass's render path to read
	assert(magic.cache:AddManualResource(atlas, "fp_probe_atlas"),
			"the probes' atlas in the cache")
	local reduce = magic.Texture2D:new()
	reduce:SetNumLevels(1)
	assert(reduce:SetSize(6 * M.PROBE_K * M.PROBE_K, PROBE_ROWS, f16,
			magic.TEXTURE_RENDERTARGET),
			"the probes' ambient cubes")
	reduce.filterMode = magic.FILTER_NEAREST
	-- and for the frame's white (FpFrame.glsl)
	assert(magic.cache:AddManualResource(reduce, "fp_probe_reduce"),
			"the probes' ambient cubes in the cache")
	local function view(texture, xml, fov)
		local node = scene:CreateChild("probe camera")
		local cam = node:CreateComponent("Camera")
		cam.fov = fov
		cam.aspectRatio = 1
		cam.nearClip = 0.05
		cam.farClip = 500
		local vp = magic.Viewport:new(scene, cam)
		local rp = vp.renderPath:Clone()
		rp:Load(magic.cache:GetResource("XMLFile", xml))
		vp.renderPath = rp
		-- Without the scene's debug lines (the hover outline, the
		-- overlay's): drawn into a probe's face they lit a dark room
		vp.drawDebug = false
		local surface = texture:GetRenderSurface()
		surface:SetViewport(0, vp)
		surface.updateMode = magic.SURFACE_MANUALUPDATE
		M.kept[#M.kept + 1] = vp
		return node, vp, surface
	end
	p.node, p.vp, p.surface = view(atlas, "RenderPaths/Deferred.xml", 90)
	local _, _, rsurface = view(reduce, "main/probe_reduce.xml", 90)
	p.reduce_surface = rsurface
	p.atlas, p.reduce = atlas, reduce
	M.kept[#M.kept + 1] = atlas
	M.kept[#M.kept + 1] = reduce
	-- **The rooms' grid** (GridBake.glsl): GRID_U * 6 by 64 rooms'
	-- GRID_Y * GRID_V, what a surface's light is read from in both modes;
	-- drawn from either mode's cells, which are there by name before
	M.cpu_cells_init()
	M.room_table_init()
	local grid = magic.Texture2D:new()
	grid:SetNumLevels(1)
	assert(grid:SetSize(48, PROBE_ROWS * 24, f16, magic.TEXTURE_RENDERTARGET),
			"the rooms' grid")
	grid.filterMode = magic.FILTER_BILINEAR
	assert(magic.cache:AddManualResource(grid, "fp_room_grid"),
			"the rooms' grid in the cache")
	local _, gvp, gsurface = view(grid, "main/fp_grid.xml", 90)
	p.grid, p.grid_vp, p.grid_surface = grid, gvp, gsurface
	for _, m in ipairs(M.palette_mats()) do
		m:SetTexture(magic.TU_NORMAL, atlas)
		m:SetTexture(magic.TU_EMISSIVE, grid)
	end
	M.probe = p
	return p
end
M.probes_init = probes_init

-- Each frame: which probes light the rooms (the shader's RoomCubes: 0
-- none, 1 the drawn ones, 2 M.cpu_cubes'), and under the cube mode the
-- next face of the next probe
function M.probes_tick()
	local mode = not M.pbr_now() and 0 or (S.lighting == "pbr_cube" or
			S.lighting == "pbr_shadow") and 1 or 2
	if mode ~= M.cube_mode then
		M.cube_mode = mode
		local p = mode > 0 and probes_init()
		for _, m in ipairs(M.palette_mats()) do
			m:SetShaderParameter("RoomCubes", mode)
		end
		if p then
			-- The grid from this mode's cells
			p.grid_vp.renderPath:SetShaderParameter("RoomCubes", mode)
			M.grid_bake()
		end
		-- The room table's readiness is the mode's
		S.daylight_key = nil
	end
	if mode ~= 1 then
		return
	end
	local p = probes_init()
	local rows = {}
	for row in pairs(M.probe_pos) do
		rows[#rows + 1] = row
	end
	if #rows == 0 then
		return
	end
	table.sort(rows)
	p.i = p.i % (#rows * 6)
	local row = rows[math.floor(p.i / 6) + 1]
	local face = p.i % 6
	p.i = p.i + 1
	-- (the faces left of a round after a change: editor.lua's M.want_frames)
	M.probe_round = (M.probe_round or 0) - 1
	if M.probe_round == 0 then
		log:info(string.format("fp probes: a round after a change, %d faces in %.0f ms",
				#rows * 6, (buildat.get_time_us() - M.probe_round_t) / 1000))
	end
	local at = M.probe_pos[row]
	p.node.position = magic.Vector3(W(at.x), W(at.y), W(at.z))
	p.node.rotation = magic.Quaternion(PROBE_FACES[face + 1][1],
			PROBE_FACES[face + 1][2], 0)
	p.vp:SetRect(magic.IntRect(face * PROBE_T, row * PROBE_T,
			(face + 1) * PROBE_T, (row + 1) * PROBE_T))
	p.surface:QueueUpdate()
	p.reduce_surface:QueueUpdate()
	p.grid_surface:QueueUpdate()
	if face == 5 and not M.probe_ready[row] then
		M.probe_ready[row] = true
		if M.bounce_args then
			local a = M.bounce_args
			M.room_bounce(a[1], a[2], a[3], a[4])
		end
	end
end
-- [FP_LAMP_ROOMS] **Lamps light their own room.** The lamps are unshadowed
-- point lights, which lit through the walls. Each room gets a bit of the
-- drawables' and the lights' light mask, rooms that one lamp could
-- reach both (their boxes nearer than the farthest-reaching lamp entry's
-- range) never the same one, coloured greedily over the layouts; the last
-- bit, M.OUTSIDE, is what is in no room. A face takes its room's bit; a
-- lamp its room's or M.OUTSIDE. The sun, the fill and the zone light all.
-- **Only the mask's low 8 bits** ([FP_GROUND_UPHILL_CHECK]): the 3D view
-- is deferred, where Urho3D's stencil carries those alone; bit 31 for
-- M.OUTSIDE left the lawn, out of every room, unlit by the sun.
-- simplified: an 8th colour wraps onto the first 7 (a lamp then lights
-- the far room that shares its bit, as before); the boxes are axis-aligned
M.OUTSIDE = 128
local bor
function bor(a, b)
	local r, p = 0, 1
	while a > 0 or b > 0 do
		if a % 2 == 1 or b % 2 == 1 then
			r = r + p
		end
		a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
	end
	return r
end
M.bor = bor
-- The current layout's rooms their bits, beside those coloured already
-- (M.room_boxes, in the current layout's frame), the layout at rel
function M.color_rooms(rel)
	local reach = M.lamp_reach
	local ids = {}
	for id in pairs(E.room_data) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local b = {x0 = math.huge, z0 = math.huge, x1 = -math.huge, z1 = -math.huge,
				y0 = rel.y, y1 = rel.y + room_ceiling(E.doc.ents[id])}
		for _, q in ipairs(E.room_data[id].pts) do
			local x, _, z = place.point(rel, q[1], 0, q[2])
			b.x0, b.x1 = math.min(b.x0, x), math.max(b.x1, x)
			b.z0, b.z1 = math.min(b.z0, z), math.max(b.z1, z)
		end
		local used = {}
		for _, o in ipairs(M.room_boxes) do
			if o.x0 < b.x1 + reach and b.x0 < o.x1 + reach and o.z0 < b.z1 + reach and
					b.z0 < o.z1 + reach and o.y0 < b.y1 + reach and b.y0 < o.y1 + reach then
				used[o.bit] = true
			end
		end
		b.bit = 0
		while used[b.bit] and b.bit < 7 do
			b.bit = b.bit + 1
		end
		if b.bit == 7 then
			b.bit = #M.room_boxes % 7
		end
		M.room_boxes[#M.room_boxes + 1] = b
		M.room_mask[id] = 2 ^ b.bit
	end
end
-- The mask at (x, z) mm in the current layout: its room's, or M.OUTSIDE
function M.mask_at(x, z)
	local id = room_at(x, z)
	return id and M.room_mask[id] or M.OUTSIDE
end
-- A point's rooms: its own, or for one in no room or in a wall's
-- thickness (E.outlines) every room 400 mm
-- to either side
function M.mask_near(x, z)
	local id = room_at(x, z)
	local inside = false
	for _, o in pairs(E.outlines) do
		inside = inside or geom.point_in_polygon(x, z, o.pts)
	end
	if id and not inside then
		return M.room_mask[id]
	end
	local m = id and M.room_mask[id] or 0
	for _, d in ipairs({{400, 0}, {-400, 0}, {0, 400}, {0, -400}}) do
		m = M.bor(m, M.mask_at(x + d[1], z + d[2]))
	end
	return m
end
-- An instance's: every room its footprint (corners a tenth in) and its
-- middle are in
function M.inst_mask(it)
	local m = M.mask_at(it.x, it.z)
	for _, c in ipairs(it.foot or {}) do
		m = M.bor(m, M.mask_at(c[1] + (it.x - c[1]) * 0.1, c[2] + (it.z - c[2]) * 0.1))
	end
	return m
end
-- What the lamps' shadows leave out: a lamp's own body, its light being
-- inside it (its rooms' bits and its light's off; the sun's still in)
function M.body_shadow_mask(id, mask)
	if not E.is_lamp(id) then
		return 4294967295
	end
	local x, _, z = M.light_point(id)
	return 4294967295 - (x and bor(mask, M.mask_near(x, z)) or mask)
end
-- A triangle list's faces by light mask, for commit(): {{list, mask}, ...},
-- one part unless split. A face's room is the one a little in front of
-- it; one in none (a reveal, a wall's top or end, a door's leaf) every
-- room 0.4 m to either side of it along its plane, and with across (an
-- object's face) in front and behind, M.OUTSIDE when a side has none.
function M.mask_parts(node, list, split, across)
	local d, o = node.direction, node.position
	local dx, dz = d.x, d.z
	local parts, of = {}, {}
	local whole
	-- A face's room once a part for each probe point to 0.1 m (a room
	-- lookup a triangle was most of the masks' cost in a 3D rebuild); a
	-- face in no room is worked out each time
	local by_normal = {}
	for k = 0, #list - 36, 36 do
		local nx, nz = list[k + 4], list[k + 6]
		local wx, wz = nx * dz + nz * dx, nz * dz - nx * dx
		local lx = (list[k + 1] + list[k + 13] + list[k + 25]) / 3
		local lz = (list[k + 3] + list[k + 15] + list[k + 27]) / 3
		local px = o.x + lx * dz + lz * dx
		local pz = o.z + lz * dz - lx * dx
		local qx, qz = px + wx * 0.05, pz + wz * 0.05
		local key = math.floor(qx * 10 + 0.5) * 1e6 + math.floor(qz * 10 + 0.5)
		local m = by_normal[key]
		if not m then
			local id = room_at(qx * 1000, qz * 1000)
			m = id and M.room_mask[id]
			by_normal[key] = m
		end
		if not m then
			m = 0
			local function probe(ax, az)
				m = bor(m, M.mask_at((px + ax) * 1000, (pz + az) * 1000))
			end
			local l = math.sqrt(wx * wx + wz * wz)
			if l < 0.1 then
				probe(0.4, 0); probe(-0.4, 0); probe(0, 0.4); probe(0, -0.4)
			else
				probe(-wz / l * 0.4, wx / l * 0.4); probe(wz / l * 0.4, -wx / l * 0.4)
				if across then
					probe(wx / l * 0.4, wz / l * 0.4); probe(-wx / l * 0.4, -wz / l * 0.4)
				end
			end
		end
		if not split then
			whole = whole and bor(whole, m) or m
		else
			local out = of[m]
			if not out then
				out = {}
				of[m] = out
				parts[#parts + 1] = {list = out, mask = m}
			end
			local n = #out
			for i = 1, 36 do
				out[n + i] = list[k + i]
			end
		end
	end
	if not split then
		return {{list = list, mask = whole or M.OUTSIDE}}
	end
	return parts
end
-- One value for what is built in its own frame: the room it stands in, or
-- for a door or a window the darker of the two it is between; and for
-- those, the two, on the side of the frame's normal first
function M.inst_occlusion(it)
	local function at(x, z)
		local id = room_at(x, z)
		return id and M.room_occ[id] or 0
	end
	if it.hosted and it.frame then
		local f = it.frame
		local off = f.lo + f.ro + 100
		-- The darker of the two by the occ part (slot + occ, packed)
		local a = at(it.x + f.nx * off, it.z + f.nz * off)
		local b = at(it.x - f.nx * off, it.z - f.nz * off)
		return (a % 1) >= (b % 1) and a or b, a, b
	end
	return at(it.x, it.z)
end

-- wells: {floor = {pts, ...}, ceiling = {pts, ...}}, the stairwells cut in
-- this layout's rooms
-- **A foundation from the ground up to the floor** (user): set by
-- rebuild() for a building's lowest layout, {mat = the palette entry, y =
-- the floor's, rel = its frame in the world's, drop = [FP_FACADE_DROP]
-- its top that many mm below the floor under the outer walls, whose
-- outside faces go down to it}, else nil
-- ([FP_GROUND_LEVELS] down to M.ground_y, none where that is above)
local foundation = nil
-- [FP_FACADE] M.wall_faces: wall -> {left, right (the materials drawn),
-- out_left, out_right (M.face_outside), house (its wall group has a
-- room), group}, over the last rebuild's
-- layouts
M.wall_faces = {}

-- The time since the last lap into M.laps[name], in ms, over a rebuild
M.lap_order = {"ground", "data", "walls", "rooms", "skirting", "openings", "objects",
		"voxels", "lamps", "images", "rest"}
function M.lap(name)
	local t = buildat.get_time_us()
	M.laps[name] = (M.laps[name] or 0) + (t - M.lap_t) / 1000
	M.lap_t = t
end
-- [FP_MOVE_FAST] The nodes built for an instance alone, which a drag of it
-- moves (M.rebuild_light): its box or stairs, its caps and its lamp's
-- light; M.geo_owner the instance being built, for geometry()
function M.own_node(node)
	local id = M.geo_owner
	if id then
		local l = E.inst_nodes[id] or {}
		l[#l + 1] = node
		E.inst_nodes[id] = l
	end
end
-- [FP_CURTAIN] A curtain's cloth (geom.curtain) about its middle, both
-- sides of it: a quad between each two rows' neighbouring points
-- simplified: a flat normal a quad
function M.curtain_mesh(g, c, col, tint)
	local ys = geom.curtain_heights(c)
	local function v(p, y)
		return V3(W(p[1]), W(y - c.h / 2), W(p[2]))
	end
	for _, side in ipairs({-1, 1}) do
		local low = geom.curtain_line(c, ys[1], side)
		for r = 2, #ys do
			local high = geom.curtain_line(c, ys[r], side)
			for j = 1, c.cols do
				local a, b = v(low[j], ys[r - 1]), v(low[j + 1], ys[r - 1])
				local d, e = v(high[j + 1], ys[r]), v(high[j], ys[r])
				-- across (a to d) by up (a to e and b to d)
				local ux, uz = d.x - a.x + b.x - e.x, d.z - a.z + b.z - e.z
				local vx, vy, vz = e.x - a.x + d.x - b.x, e.y - a.y + d.y - b.y,
						e.z - a.z + d.z - b.z
				local nx, ny, nz = -uz * vy, uz * vx - ux * vz, ux * vy
				local l = math.sqrt(nx * nx + ny * ny + nz * nz)
				if l > 0 then
					for _, s in ipairs({1, -1}) do
						local n = V3(s * nx / l, s * ny / l, s * nz / l)
						tri(g, a, b, d, n, col, tint)
						tri(g, a, d, e, n, col, tint)
					end
				end
			end
			low = high
		end
	end
end

-- [FP_TRIMS_ROOM_WALLS] **Each wall face's room** for kind ("skirt",
-- "mould"; nil: the smallest, the one under the pointer), the layout's
-- last built (the current one's): wall id .. side -> {wall, side, room,
-- edge}. Its rooms: those with it on their outline (edge: the room's
-- corner whose edge to the next is the wall, as its net floor has it) and
-- those its middle, 10 mm out from it, is in (as room_at); the smallest
-- that has kind (a height, a trim, or the face's own trim), else the
-- smallest: a small room in a big one with no skirting of its own leaves
-- the big one's on its walls
function M.face_rooms(kind)
	local between, cand, out = {}, {}, {}
	for id, w in pairs(E.wall_data) do
		between[w.a_node .. ":" .. w.b_node] = between[w.a_node .. ":" .. w.b_node] or
				{id, "left"}
		between[w.b_node .. ":" .. w.a_node] = between[w.b_node .. ":" .. w.a_node] or
				{id, "right"}
	end
	local function add(wid, side, rid, edge)
		local c = cand[wid .. side] or {wall = wid, side = side, rooms = {}}
		cand[wid .. side] = c
		c.rooms[rid] = c.rooms[rid] or edge or false
	end
	for rid, r in pairs(E.room_data) do
		for i = 1, #r.ids do
			local b = between[r.ids[i] .. ":" .. r.ids[i % #r.ids + 1]]
			if b then
				add(b[1], b[2], rid, i)
			end
		end
	end
	for id in pairs(E.wall_data) do
		local f = wall_frame(id)
		for side, o in pairs(f and {left = f.lo + 10, right = -f.ro - 10} or {}) do
			local x, z = f.ax + f.ux * f.len / 2 + f.nx * o, f.az + f.uz * f.len / 2 + f.nz * o
			for rid, r in pairs(E.room_data) do
				if geom.point_in_polygon(x, z, r.pts) then
					add(id, side, rid)
				end
			end
		end
	end
	for k, c in pairs(cand) do
		local best, bh, ba
		for rid in pairs(c.rooms) do
			local e, a = E.doc.ents[rid].ints, E.room_data[rid].gross
			local h = kind and (e[kind .. "_h"] > 0 or e[kind .. "_trim"] ~= 0 or
					E.doc.ents[c.wall].ints[kind .. "_trim_" .. c.side] ~= 0) or false
			if not best or h and not bh or h == bh and (a < ba or a == ba and rid < best) then
				best, bh, ba = rid, h, a
			end
		end
		out[k] = {wall = c.wall, side = c.side, room = best, edge = c.rooms[best] or nil}
	end
	return out
end

local function build_layout(seen_voxels, wells)
	E.solids = {}
	E.wall_data = {}
	E.inst_nodes = {}
	E.inst_caps = {}
	-- ([FP_PDF_EXPORT] the cut faces as cap() makes them, for a PDF:
	-- {pts, h, col, object}; the current layout's, built last)
	E.plan_caps = {}
	E.profile_nodes = {}
	for _, e in ipairs(of_type("wall")) do
		local w = e.ints
		local ax, az = node_pos(w.a)
		local bx, bz = node_pos(w.b)
		E.wall_data[e.id] = {ax = ax, az = az, bx = bx, bz = bz,
				a_node = w.a, b_node = w.b, thickness = geom.wall_thickness(E.doc.ents, e),
				justify = w.justify, shift = w.shift,
				-- Joined with what is at its height: one that hangs clear
				-- of the floor apart from the standing ones, but one hung
				-- from the ceiling all the way down is standing (user:
				-- such a corner was open outside)
				group = (wall_span(w)) > 0 and 1 or 0}
	end
	E.outlines = geom.wall_outlines(E.wall_data)
	build_room_data()
	build_inst_data()
	M.room_occlusion()
	if M.lamp_reach then
		M.color_rooms(M.cur_rel)
	end
	M.lap("data")
	local cut = settings().cut
	-- A part's triangles, gathered in Lua and handed to the engine by
	-- commit() in one call (see tri())
	local function geometry(parent)
		local node = parent:CreateChild("")
		-- [FP_PIECES_IN_2D] Pieces 3D's only from the frame they are made in,
		-- as cap() has the caps (the per-frame pass comes before a rebuild)
		node.enabled = parent ~= P.pieces or S.view ~= "2d"
		-- [FP_WALK_ROOF] the roof's and what stands for it, the same way
		if parent == P.roof or parent == P.roofless then
			node.enabled = (parent == P.roof) == M.roof_shown()
		end
		E.built[#E.built + 1] = node
		M.own_node(node)
		local g = {node = node, parent = parent}
		TRI_LISTS[g] = {}
		return g, node
	end
	-- A list's triangles to the engine on node, under material
	local function put(node, list, material, mask, clear)
		-- [FP_GLASS_NO_SHADOW] A glass or lamp entry's faces a drawable of
		-- their own, a child node, that casts no shadow: a lamp in a glass
		-- shade lights the room, a lamp's body is not in the way of its
		-- own light nor the sun's, and the sun comes through glass. Looked
		-- for first, so a plan's with none are not copied: under the
		-- palette's material only (a model's 11th is a texture's u); an
		-- object's list is of its one entry, its first face says
		local rows = M.no_shadow_rows
		local some = false
		if not clear and material == lit_material and next(rows) then
			local last = M.geo_owner and 0 or #list - 36
			for k = 0, math.min(last, #list - 36), 36 do
				if rows[list[k + 11]] then
					some = true
					break
				end
			end
		end
		if some and M.geo_owner then
			clear = true
		elseif some then
			local of, rest = {}, {}
			for k = 0, #list - 36, 36 do
				local out = rows[list[k + 11]] and of or rest
				local n = #out
				for i = 1, 36 do
					out[n + i] = list[k + i]
				end
			end
			if #rest == 0 then
				clear = true
			else
				-- (enabled as its node: a node's own enabled is not its
				-- children's, a roof's hidden at once by geometry())
				local child = node:CreateChild("no_shadow")
				child.enabled = node.enabled
				put(child, of, material, mask, true)
				list = rest
			end
		end
		-- [FP_IMAGE_MATERIAL] An image entry's triangles a geometry of their
		-- own under its material (M.image_rows, by the palette row each
		-- vertex carries)
		local lists, mats = {list}, {material}
		if material == lit_material and next(M.image_rows) then
			local rest, of = {}, {}
			for k = 0, #list - 36, 36 do
				local m = M.image_rows[list[k + 11]]
				local out = rest
				if m then
					out = of[m]
					if not out then
						out = {}
						of[m] = out
						lists[#lists + 1], mats[#mats + 1] = out, m
					end
				end
				local n = #out
				for i = 1, 36 do
					out[n + i] = list[k + i]
				end
			end
			lists[1] = rest
		end
		buildat.set_triangle_geometry(node, #lists > 1 and lists or list)
		local cg = node:GetComponent("CustomGeometry")
		for i, m in ipairs(mats) do
			cg:SetMaterial(i - 1, m)
			-- ([FP_ELEC_RUNS_3D] an image entry's, by its node's id and
			-- geometry: elec_runs3d.lua's see-through copy of it)
			if i > 1 then
				local ig = M.image_geos[node:GetID()] or {}
				M.image_geos[node:GetID()], ig[i - 1] = ig, m
			end
		end
		-- Everything in the sun's way casts its shadow but the glass, which
		-- is how daylight comes in ([FP_DAYLIGHT]), and the glass and lamp
		-- entries' faces (above)
		cg.castShadows = material ~= glass_material and not clear
		if mask then
			cg.lightMask = mask
			cg.shadowMask = M.geo_owner and M.body_shadow_mask(M.geo_owner, mask) or
					4294967295
		end
	end
	local function commit(g, material)
		-- A door's or a window's face takes the room it is in front of, as
		-- a wall's does (tri_occ_fn), by where it is in the layout's frame
		-- with the node's turn about Y; one inside the wall, the side of
		-- the wall it faces or, square to the wall in the opening, is on
		local sides, list = M.tri_sides, TRI_LISTS[g]
		if sides then
			local d, o = g.node.direction, g.node.position
			local dx, dz = d.x, d.z
			for k = 0, #list - 36, 36 do
				local nx, nz = list[k + 4], list[k + 6]
				local wx, wz = nx * dz + nz * dx, nz * dz - nx * dx
				local lx = (list[k + 1] + list[k + 13] + list[k + 25]) / 3
				local lz = (list[k + 3] + list[k + 15] + list[k + 27]) / 3
				local px = o.x + lx * dz + lz * dx
				local pz = o.z + lz * dz - lx * dx
				local id = room_at((px + wx * 0.05) * 1000, (pz + wz * 0.05) * 1000)
				local s = wx * sides.nx + wz * sides.nz
				if math.abs(s) <= 0.01 then
					s = (px * 1000 - sides.x) * sides.nx + (pz * 1000 - sides.z) * sides.nz
				end
				local occ = id and M.room_occ[id] or (s > 0 and sides.a or sides.b)
				list[k + 12], list[k + 24], list[k + 36] = occ, occ, occ
			end
		end
		M.lap_tris = M.lap_tris + #list / 36
		TRI_LISTS[g] = nil
		-- [FP_LAMP_ROOMS] Each face lit by its own room's lamps: a wall's
		-- two faces split into a drawable each (and the floor's, ...) by
		-- the light mask; an object's, a door's or a piece's one drawable
		-- lit by every room it touches
		local masked = M.lamp_reach and material ~= flat_material and
				material ~= M.shadow_material
		local parts
		local sides, owner = M.tri_sides, M.geo_owner
		local key = owner or sides
		if masked and key and not M.mask_of[key] then
			-- (once an object, not a face, nor a part of it, at a time:
			-- that was 20 ms of a large plan's 3D rebuild)
			M.mask_of[key] = owner and M.inst_mask(E.inst_data[owner]) or
					bor(M.mask_near(sides.x, sides.z),
					bor(M.mask_at(sides.x + sides.nx * 400, sides.z + sides.nz * 400),
					M.mask_at(sides.x - sides.nx * 400, sides.z - sides.nz * 400)))
		end
		if masked and key then
			parts = {{list = list, mask = M.mask_of[key]}}
		elseif masked then
			local split = M.tri_occ_fn ~= nil and g.parent ~= P.pieces
			parts = M.mask_parts(g.node, list, split, not M.tri_occ_fn)
			if split then
				-- The walls', floors' and ceilings' faces (at the layout's
				-- origin) gathered by parent, material and mask, one drawable
				-- each at flush_walls(): a node a face's room was 5 ms more
				-- a large plan's rebuild
				for _, pt in ipairs(parts) do
					local k = tostring(g.parent) .. tostring(material) .. pt.mask
					local b = M.wall_batch[k]
					if not b then
						b = {parent = g.parent, material = material, mask = pt.mask, list = {}}
						M.wall_batch[k] = b
						M.wall_batch[#M.wall_batch + 1] = b
					end
					local out, n = b.list, #b.list
					for i = 1, #pt.list do
						out[n + i] = pt.list[i]
					end
				end
				return
			end
		end
		if not parts then
			put(g.node, list, material)
			return
		end
		put(g.node, list, material, parts[1].mask)
	end
	-- [FP_ROUND_SHAPES] An object's one buildat.set_shapes entry (its
	-- palette row its u) as put() puts its list: lit by its rooms' lamps, a
	-- glass or lamp entry's casting no shadow, an image entry's under its
	-- image's material
	local function put_shape(node, s)
		local id, mask = M.geo_owner, nil
		if M.lamp_reach then
			M.mask_of[id] = M.mask_of[id] or M.inst_mask(E.inst_data[id])
			mask = M.mask_of[id]
		end
		local n = buildat.set_shapes(node, {s})
		local cg, img = node:GetComponent("CustomGeometry"), M.image_rows[s.u]
		cg:SetMaterial(0, img or lit_material)
		if img then
			M.image_geos[node:GetID()] = {[0] = img}
		end
		cg.castShadows = not M.no_shadow_rows[s.u]
		if mask then
			cg.lightMask, cg.shadowMask = mask, M.body_shadow_mask(id, mask)
		end
		return n
	end
	local function flush_walls()
		for _, b in ipairs(M.wall_batch) do
			local g, node = geometry(b.parent)
			TRI_LISTS[g] = nil
			put(node, b.list, b.material, b.mask)
		end
		M.wall_batch = {}
	end
	-- What the plan view shows where the cut goes through something: dark
	-- where it is cut, lighter for what is below the cut
	local function cap(pts, y0, y1, cut_col, low_col)
		if y0 < cut then
			local cg = geometry(P.caps)
			-- Only in the plan view, from the frame it is made in: the
			-- per-frame pass (editor.lua, the floors shown) comes before a
			-- rebuild in a frame, and a drag rebuilds each frame
			cg.node.enabled = S.view == "2d"
			-- (an instance's, for a check)
			local id = M.geo_owner
			if id then
				E.inst_caps[id] = E.inst_caps[id] or {}
				table.insert(E.inst_caps[id], cg.node)
			end
			flat_polygon(cg, pts, math.min(y1, cut) - 3, M.UP3, y1 >= cut and
					cut_col or low_col)
			commit(cg, flat_material)
			-- (cut: through the cut, [FP_PDF_OBJECTS_FAINT] an Electrical
			-- PDF's object its technical colour by it)
			table.insert(E.plan_caps, {pts = pts, h = math.min(y1, cut) - 3,
					col = y1 >= cut and cut_col or low_col, object = id ~= nil, cut = y1 >= cut})
		end
	end

	-- An outline extruded between y0 and y1, its faces coloured by label
	local function extrude(g, pts, labels, y0, y1, cols, bottom, no_top)
		if not no_top then
			flat_polygon(g, pts, y1, M.UP3, cols.core)
		end
		if bottom then
			flat_polygon(g, pts, y0, M.DOWN3, cols.core)
		end
		local function v(p, y)
			return V3(W(p[1]), W(y), W(p[2]))
		end
		for i = 1, #pts do
			local p, q = pts[i], pts[i % #pts + 1]
			local dx, dz = q[1] - p[1], q[2] - p[2]
			local l = geom.len(dx, dz)
			if l > 0.01 then
				-- Outward of a counter-clockwise outline is to the right
				local n = V3(dz / l, 0, -dx / l)
				local col = cols[labels[i]]
				tri(g, v(p, y0), v(q, y0), v(q, y1), n, col)
				tri(g, v(p, y0), v(q, y1), v(p, y1), n, col)
			end
		end
	end

	-- The openings in each wall, by where they are along it
	local holes = {}
	for id, it in pairs(E.inst_data) do
		if it.hosted then
			local host = E.doc.ents[id].ints.host
			local p = E.doc.ents[it.def].ints
			holes[host] = holes[host] or {}
			table.insert(holes[host], {c = it.along, w = p.w,
					sill = E.doc.ents[id].ints.sill, h = p.h})
		end
	end

	-- A wall is cut along its length into slabs: whole ones between the
	-- openings, and at each opening the part below its sill and the part
	-- above its head. The faces the cuts make are the reveals.
	-- [FP_FACADE] The wall groups (a building's, a fence's), which have a
	-- room, and the blockers, for the faces' outside test
	local walls = {}
	for wid, wd in pairs(E.wall_data) do
		walls[wid] = {a = wd.a_node, b = wd.b_node, ax = wd.ax, az = wd.az, bx = wd.bx,
				bz = wd.bz}
	end
	local grp_of, find = M.wall_groups(walls)
	local house = {}
	for _, r in pairs(E.room_data) do
		for _, n in ipairs(r.ids) do
			house[find("n" .. n)] = true
		end
	end
	local seg_list = M.wall_segs(E.outlines)
	M.segs[S.view_layout] = {list = seg_list, grp_of = grp_of}
	for id, o in pairs(E.outlines) do
		local w = E.doc.ents[id].ints
		local y0, y1 = wall_span(w)
		local left = w.mat_left ~= 0 and w.mat_left or facade
		local right = w.mat_right ~= 0 and w.mat_right or facade
		local cols = {
			left = row(left),
			right = row(right),
			core = row(w.mat_core ~= 0 and w.mat_core or left),
		}
		local wd = E.wall_data[id]
		local function out(sgn)
			return not M.room_past(wd.ax, wd.az, wd.bx, wd.bz, wd.thickness, sgn) and
					M.face_outside(wd.ax, wd.az, wd.bx, wd.bz, sgn, seg_list, grp_of,
					grp_of[id], id)
		end
		M.wall_faces[id] = {left = left, right = right, out_left = out(1),
				out_right = out(-1), house = house[grp_of[id]],
				group = E.doc.ents[S.view_layout].strs.group}
		-- [FP_FACADE_BAND] The strip between floors, as the wall goes on up
		-- (its inside face hidden over the ceiling); full-height house walls
		-- with a face outside only, where a room of the floor above stands
		-- over the wall's middle
		-- simplified: a wall partly under the floor above is all banded or
		-- not by its middle; a room's own ceiling over the plan's is not
		-- looked at (the band starts at the wall's top)
		local wf = M.wall_faces[id]
		if band and wf.house and y1 >= settings().ceiling and y1 < band and
				(wf.out_left or wf.out_right) and band_covers((wd.ax + wd.bx) / 2,
				(wd.az + wd.bz) / 2, wd.thickness + 20) then
			local g = geometry(P.walls)
			extrude(g, o.pts, o.sides, y1, band, cols, false)
			commit(g, lit_material)
			wf.band = {y1, band}
			E.solids[#E.solids + 1] = {pts = o.pts, y0 = y1, y1 = band}
		end
		local f = wall_frame(id)
		local list = holes[id] or {}
		table.sort(list, function(a, b) return a.c < b.c end)
		local slabs, prev = {}, -math.huge
		for _, h in ipairs(list) do
			local s0, e0 = h.c - h.w / 2, h.c + h.w / 2
			if s0 > prev then
				slabs[#slabs + 1] = {prev, s0}
			end
			slabs[#slabs + 1] = {math.max(s0, prev), e0, h}
			prev = math.max(prev, e0)
		end
		slabs[#slabs + 1] = {prev, math.huge}
		local d0 = f and f.ax * f.ux + f.az * f.uz or 0
		if foundation then
			-- [FP_FACADE_DROP] The building's outer wall (of a wall group
			-- with a room, as the band's) standing on the floor: its outline
			-- down to the foundation's top, under its openings too; garden
			-- walls, fences and room-less loops (a garage of four walls)
			-- keep their foundation up to the floor
			-- simplified: 3D only; not a solid for the walker
			local drop = 0
			if foundation.drop > 0 and y0 <= 0 and wf.house and
					(wf.out_left or wf.out_right) then
				drop = foundation.drop
				local g = geometry(P.walls)
				extrude(g, o.pts, o.sides, y0 - drop, y0, cols, false, true)
				commit(g, lit_material)
				M.drops[id] = y0 - drop
			end
			M.skirts[#M.skirts + 1] = {P.walls, o.pts, foundation, id, -drop}
		end
		for _, sl in ipairs(slabs) do
			local pts, labels = o.pts, o.sides
			if f and sl[1] > -math.huge then
				pts, labels = geom.clip(pts, labels, -f.ux, -f.uz, -(d0 + sl[1]),
						"core")
			end
			if f and sl[2] < math.huge then
				pts, labels = geom.clip(pts, labels, f.ux, f.uz, d0 + sl[2], "core")
			end
			local parts = {{y0, y1}}
			if sl[3] then
				parts = {{y0, math.min(y1, sl[3].sill)},
						{math.max(y0, sl[3].sill + sl[3].h), y1}}
			end
			if #pts >= 3 then
				for _, part in ipairs(parts) do
					if part[2] - part[1] > 0.5 then
						local g = geometry(P.walls)
						extrude(g, pts, labels, part[1], part[2], cols, part[1] > 0)
						commit(g, lit_material)
						cap(pts, part[1], part[2], magic.Color(0.16, 0.16, 0.18),
								magic.Color(0.55, 0.55, 0.58))
						E.solids[#E.solids + 1] = {pts = pts, y0 = part[1],
								y1 = part[2]}
					end
				end
			end
		end
	end

	M.lap("walls")
	for id, r in pairs(E.room_data) do
		local e = E.doc.ents[id]
		-- The foundation under the floor too, where a room has no walls
		-- simplified: [FP_FACADE_DROP] its top at the floor, a room edge
		-- with no wall having no facade to go down
		if foundation and #r.pts >= 3 then
			M.skirts[#M.skirts + 1] = {P.walls, r.pts, foundation}
		end
		if #r.pts >= 3 then
			local g = geometry(P.walls)
			r.floor = geom.minus(r.pts, wells.floor)
			for _, pts in ipairs(r.floor) do
				flat_polygon(g, pts, 2, M.UP3, row(e.ints.mat_floor))
			end
			commit(g, lit_material)
			local cg = geometry(P.overhead)
			for _, pts in ipairs(geom.minus(r.pts, wells.ceiling)) do
				flat_polygon(cg, pts, room_ceiling(e), M.DOWN3,
						row(e.ints.mat_ceiling))
			end
			commit(cg, lit_material)
			-- A slab over it for the sun's shadow alone, 300 mm thick and
			-- out past the walls: the thin wall tops and the ceiling
			-- leaked a line of daylight where they meet ([FP_DAYLIGHT]);
			-- [FP_FACADE_BAND] on an edge whose wall has a band, the wall
			-- goes on up past that seam, so the slab stays inside its outer
			-- face (out past it it shaded the band)
			-- simplified: 20 mm into the wall, as thin as walls go
			local offs = {}
			for i = 1, #r.pts do
				local wid = wall_between(r.ids[i], r.ids[i % #r.ids + 1])
				local wf = wid and M.wall_faces[wid]
				offs[i] = wf and wf.band and -20 or -300
			end
			M.slab_offs[id] = offs
			local slab_pts = geom.inset(r.pts, offs)
			-- (none under a roof part shown, [FP_ROOF_PARTS]: it stood
			-- through a slope near the eaves, a dark line on it; the part
			-- shades the seam instead, a flat one too, its slab on the
			-- walls' tops. [FP_WALK_ROOF] So one under a part is in
			-- P.roofless, drawn while the roof is not)
			local covered = M.roof_covers(r.pts)
			if #slab_pts >= 3 then
				M.shadow_slabs = M.shadow_slabs + (covered and 0 or 1)
				local sg = geometry(covered and P.roofless or P.overhead)
				local c0 = room_ceiling(e)
				local labels = {}
				for i = 1, #slab_pts do
					labels[i] = "core"
				end
				extrude(sg, slab_pts, labels, c0, c0 + 300, {core = 0}, true)
				commit(sg, M.shadow_material)
			end
		end
	end

	M.lap("rooms")
	-- [FP_SKIRTING] Each room's skirting on the floor and moulding under
	-- its ceiling along its walls' faces: its net outline's edge with a
	-- wall, mitred along the line from its corner to where the edges'
	-- backs (the outline inset by their depths) meet, so two meet mitred
	-- and one ends square at a face with none. Each stops at an opening it
	-- meets, at its trim: the skirting at one that comes down into it, the
	-- moulding at a head (its trim) that goes up into it. [FP_TRIMS] Its
	-- cross-section a trim's outline swept along it, the face's own or the
	-- room's, else a box H x D (a 4-point outline).
	-- E.skirting: room -> {kind, wall, side, pieces, len, area, h, mat,
	-- trim, from, to} a face (every floor's: rebuild() empties it; from, to:
	-- its run's ends at the face, {x, z}). A room with its
	-- ceiling above its walls' tops (a ceiling over the plan's) has no
	-- moulding: none of its walls reach it.
	-- [FP_TRIMS_ROOM_WALLS] A room's faces are every wall face facing into
	-- it (M.face_rooms): its outline's edges' as before, a wall standing in
	-- it or along part of an edge too. The skirting where the wall reaches
	-- the floor, the moulding where it reaches the room's ceiling (a wall
	-- hung from the ceiling gets it at a room's lower one). A face meets the
	-- next one round the room at its node (the next wall clockwise there
	-- that reaches the height): an edge's next edge as before, a wall
	-- standing into the room at a T; at a wall's free end (its own the next)
	-- the trim goes round its end face, along its wall outline's end (a
	-- mitre with a lower wall there), when both its faces have one and the
	-- end is not in another wall. An outline edge's face ends at the inset
	-- outline's corner with no face next to it, another at its wall
	-- outline's.
	-- simplified: a face's room by its middle (a wall along two rooms gets
	-- one's); a free end's face its first face's trim; an end of two lines
	-- (lower walls on both sides at a node of three) wrapped straight
	-- between its corners. A cut at an opening within a mitre goes by the
	-- outline's points (a corner of it off by a mm)
	local gaps = {}
	for id, it in pairs(E.inst_data) do
		if it.hosted then
			local e, p = E.doc.ents[id].ints, E.doc.ents[it.def].ints
			local ct, ctd = E.casing_size(p)
			local t = p.kind ~= KIND.opening and ctd > 0 and ct or 0
			-- (a window's board reaches 20 past its trim, build_hosted above)
			if p.kind == KIND.window then
				local ot, otd = E.casing_size(p, true)
				t = math.max(t, p.sill_board > 0 and ct + 20 or 0, otd > 0 and ot or 0)
			end
			gaps[e.host] = gaps[e.host] or {}
			-- (a window's casing under it when it has no board)
			local under = p.kind == KIND.window and p.sill_board == 0 and
					ctd > 0 and ct or 0
			table.insert(gaps[e.host], {it.along - p.w / 2 - t,
					it.along + p.w / 2 + t, e.sill - under, e.sill + p.h + t})
		end
	end
	-- (a kind looked for, the faces gathered, only with a height, a trim or
	-- a face of a trim of its own somewhere: an old plan pays nothing)
	local face_trims = {}
	for _, w in ipairs(E.doc.of_type("wall")) do
		for _, kind in ipairs({"skirt", "mould"}) do
			if w.ints[kind .. "_trim_left"] ~= 0 or w.ints[kind .. "_trim_right"] ~= 0 then
				face_trims[kind] = true
			end
		end
	end
	local any = face_trims.skirt or face_trims.mould
	for id in pairs(E.room_data) do
		local e = E.doc.ents[id].ints
		any = any or e.skirt_h > 0 or e.mould_h > 0 or e.skirt_trim ~= 0 or e.mould_trim ~= 0
	end
	-- Each kind's room's faces, its outline's in its edges' order first;
	-- each node's walls' ends by the angle they leave at, each with its
	-- face that starts there (the room on its left)
	local room_faces, ends = {skirt = {}, mould = {}}, {}
	for kind, rf in pairs(any and room_faces or {}) do
		for _, fr in pairs(M.face_rooms(kind)) do
			rf[fr.room] = rf[fr.room] or {}
			table.insert(rf[fr.room], fr)
		end
		for _, l in pairs(rf) do
			table.sort(l, function(p, q)
				if (p.edge or math.huge) ~= (q.edge or math.huge) then
					return (p.edge or math.huge) < (q.edge or math.huge)
				end
				return p.wall < q.wall or p.wall == q.wall and p.side < q.side
			end)
		end
	end
	for id, wd in pairs(any and E.wall_data or {}) do
		local f = wall_frame(id)
		if f then
			for _, en in ipairs({{wd.a_node, 1, "left"}, {wd.b_node, -1, "right"}}) do
				ends[en[1]] = ends[en[1]] or {}
				table.insert(ends[en[1]], {wall = id, side = en[3],
						ang = math.atan2(f.uz * en[2], f.ux * en[2])})
			end
		end
	end
	for _, l in pairs(ends) do
		table.sort(l, function(p, q) return p.ang < q.ang end)
	end
	-- Where lines a and b ({x, z} a point, ux, uz), each moved da and db
	-- to its left, cross; else b's point so moved (geom.inset's way)
	local function meet(a, b, da, db)
		local ax, az = a.x - a.uz * da, a.z + a.ux * da
		local bx, bz = b.x - b.uz * db, b.z + b.ux * db
		local d = a.ux * b.uz - a.uz * b.ux
		if math.abs(d) < 1e-9 then
			return {bx, bz}
		end
		local s = ((bx - ax) * b.uz - (bz - az) * b.ux) / d
		return {ax + a.ux * s, az + a.uz * s}
	end
	-- Face F's wall outline's point at its start or end ({x, z}, by its side)
	local function wend(F, at_end)
		local o = E.outlines[F.wall]
		for i, sd in ipairs(o and o.sides or {}) do
			if sd == F.side then
				return o.pts[at_end and i or i % #o.pts + 1]
			end
		end
		return at_end and {F.x + F.ux * F.f.len, F.z + F.uz * F.f.len} or {F.x, F.z}
	end
	for id, r in pairs(E.room_data) do
		local e = E.doc.ents[id].ints
		local c0 = room_ceiling(E.doc.ents[id])
		local n, faces = #r.ids, {}
		E.skirting[id] = faces
		for _, kind in ipairs({"skirt", "mould"}) do
			local h = e[kind .. "_h"]
			local function reach(wid)
				local wy0, wy1 = wall_span(E.doc.ents[wid].ints)
				return kind == "skirt" and wy0 <= 0 or kind == "mould" and wy0 < c0 and c0 <= wy1
			end
			-- fs: its faces whose walls reach the height, by: by wall and
			-- side; a face's run from node n0 to n1 along ux, uz from its
			-- point x, z (at n0), the room on its left, on: its record
			local fs, by, offs = {}, {}, {}
			local some = h > 0 or e[kind .. "_trim"] ~= 0 or face_trims[kind]
			for _, fr in ipairs(some and room_faces[kind][id] or {}) do
				local wid, side = fr.wall, fr.side
				local w, f, wd = E.doc.ents[wid].ints, wall_frame(wid), E.wall_data[wid]
				if f and reach(wid) then
					local s, o = side == "left" and 1 or -1, side == "left" and f.lo or -f.ro
					local F = {wall = wid, side = side, edge = fr.edge, f = f, D = 0,
						o = math.abs(o), ux = f.ux * s, uz = f.uz * s,
						n0 = s > 0 and wd.a_node or wd.b_node,
						n1 = s > 0 and wd.b_node or wd.a_node,
						x = (s > 0 and wd.ax or wd.bx) + f.nx * o,
						z = (s > 0 and wd.az or wd.bz) + f.nz * o}
					local tid = w[kind .. "_trim_" .. side]
					tid = tid ~= 0 and tid or e[kind .. "_trim"]
					local pts, te = E.trim_pts(tid)
					if not pts and h > 0 then
						local d = e[kind .. "_d"]
						pts = {{0, 0}, {d, 0}, {d, h}, {0, h}}
					end
					if pts and w[kind .. "_none_" .. side] == 0 then
						local dx, dy = E.trim_extent(pts)
						local m = w["mat_" .. kind .. "_" .. side]
						m = m ~= 0 and m or te and te.ints.mat ~= 0 and te.ints.mat or
								e["mat_" .. kind]
						F.D = dx
						F.on = {kind = kind, wall = wid, side = side, pieces = 0, len = 0,
								area = 0, h = dy, mat = m, trim = te and tid or 0, pts = pts}
					end
					if fr.edge then
						offs[fr.edge] = F.D
					end
					fs[#fs + 1] = F
					by[wid .. side] = F
				end
			end
			-- Each face's next at its n1: the next wall's end clockwise there
			-- that reaches, its face that starts there if the room's; its own
			-- (a free end): its end face between its two, as a run of the first's
			for i = 1, #fs do
				local F = fs[i]
				local l = ends[F.n1]
				local k = 1
				while l[k].wall ~= F.wall do
					k = k + 1
				end
				local G
				for s = 1, #l do
					G = l[(k - 1 - s) % #l + 1]
					if reach(G.wall) then
						break
					end
				end
				local nx = by[G.wall .. G.side]
				if nx and G.wall == F.wall then
					-- (along its wall outline's end, as mitred with a lower wall
					-- there; none where the end is in another wall's outline, one
					-- ending on its face with no node, which it would poke into)
					local p, q = wend(F, true), wend(nx, false)
					local l = geom.len(q[1] - p[1], q[2] - p[2])
					local x, z = node_pos(F.n1)
					local into = not (F.on and nx.on and l > 0)
					for wid, o in pairs(into and {} or E.outlines) do
						local wd = E.wall_data[wid]
						into = into or wd.a_node ~= F.n1 and wd.b_node ~= F.n1 and
								geom.point_in_polygon(x + F.ux, z + F.uz, o.pts)
					end
					if not into then
						local R = {x = p[1], z = p[2], ux = (q[1] - p[1]) / l,
								uz = (q[2] - p[2]) / l, D = F.D, on = F.on, prv = F, nxt = nx}
						F.nxt, nx.prv = R, R
						fs[#fs + 1] = R
					end
				elseif nx then
					F.nxt, nx.prv = nx, F
				end
			end
			local back = #fs > 0 and geom.inset(r.inner, offs)
			-- Where a ends and b starts: their faces' corner and their backs'
			-- (an edge and the next one's as the outline's inset by them);
			-- none (both square at their wall outlines) where two walls' faces
			-- cross over 4 offsets or depths from their node: nearly in line
			-- with unequal offsets (metres away), a sharp V's outside
			local function corner(a, b)
				if a.edge and b.edge and b.edge == a.edge % n + 1 then
					return r.inner[b.edge], back[b.edge]
				end
				local c = meet(a, b, 0, 0)
				local x, z = node_pos(a.n1 or b.n0)
				if a.wall and b.wall and geom.len(c[1] - x, c[2] - z) >
						4 * math.max(a.o, b.o, a.D, b.D) then
					return
				end
				return c, meet(a, b, a.D, b.D)
			end
			-- Mitred where the next face has one too, else square: a mitre
			-- with a face of none is a wedge, or a spike off a split wall
			-- whose halves are a rounded mm off straight; so is one whose
			-- backs meet over 4 depths from the corner (two depths on a
			-- split wall a mm off straight meet metres away; an equal
			-- pair's mitre stays)
			local function mitred(a, b, c, bk)
				return a.on and b.on and geom.len(bk[1] - c[1], bk[2] - c[2]) <=
						4 * math.max(a.D, b.D)
			end
			-- A face with none next to it: an edge's at the inset outline's
			-- corner, another's at its wall outline's ({x, z}, by its side)
			local function lone(F, at_end)
				return F.edge and r.inner[at_end and F.edge % n + 1 or F.edge] or wend(F, at_end)
			end
			local g
			for _, F in ipairs(fs) do
				local face, D = F.on, F.D
				if face then
					local p, pb, q, qb
					if F.prv then
						p, pb = corner(F.prv, F)
					end
					if F.nxt then
						q, qb = corner(F, F.nxt)
					end
					p, q = p or lone(F, false), q or lone(F, true)
					if F.wall then
						face.from, face.to = p, q
					end
					local l = geom.len(q[1] - p[1], q[2] - p[2])
					local ux, uz = (q[1] - p[1]) / l, (q[2] - p[2]) / l
					-- s0, s1: the mitres' run along per mm out
					local s0 = pb and mitred(F.prv, F, p, pb) and ((pb[1] - p[1]) * ux +
							(pb[2] - p[2]) * uz) / D or 0
					local s1 = qb and mitred(F, F.nxt, q, qb) and ((qb[1] - q[1]) * ux +
							(qb[2] - q[2]) * uz) / D or 0
					local y0, y1 = 0, face.h
					if kind == "mould" then
						y0, y1 = c0 - face.h, c0
					end
					-- The openings' gaps along this face from p (an end face none)
					local f, cuts = F.f, {}
					local d0 = f and f.ax * f.ux + f.az * f.uz
					for _, gp in ipairs(f and gaps[F.wall] or {}) do
						local sg = ux * f.ux + uz * f.uz
						local pa = p[1] * f.ux + p[2] * f.uz - d0
						if gp[3] < y1 and gp[4] > y0 then
							local ta, tb = (gp[1] - pa) * sg, (gp[2] - pa) * sg
							cuts[#cuts + 1] = {math.min(ta, tb), math.max(ta, tb)}
						end
					end
					table.sort(cuts, function(x, y) return x[1] < y[1] end)
					local pieces, c = {}, -math.huge
					for _, ct in ipairs(cuts) do
						pieces[#pieces + 1] = {c, ct[1]}
						c = math.max(c, ct[2])
					end
					pieces[#pieces + 1] = {c, math.huge}
					-- simplified: an edge shorter than its mitres (its back edge
					-- turned round, a bowtie) gets none; so does one of no length
					if not (l + (s1 - s0) * D > 0) then
						pieces = {}
					end
					local o = V3(p[1], kind == "mould" and c0 or 0, p[2])
					local u, nv = V3(ux, 0, uz), V3(-uz, 0, ux)
					local v = kind == "mould" and M.DOWN3 or M.UP3
					for _, pc in ipairs(pieces) do
						local function st(x) return math.max(s0 * x, pc[1]) end
						local function en(x) return math.max(st(x), math.min(l + s1 * x, pc[2])) end
						local a0, a1 = math.huge, -math.huge
						for _, pt in ipairs(face.pts) do
							a0, a1 = math.min(a0, st(pt[1])), math.max(a1, en(pt[1]))
						end
						if a1 - a0 > 0.5 then
							-- (not in the plan view: pieces is 3D's only; the moulding
							-- without its top, seen from over the walls in 3D)
							g = g or geometry(kind == "skirt" and P.pieces or P.overhead)
							E.trim_sweep(g, face.pts, o, u, nv, v, st, en, row(face.mat), true)
							face.pieces, face.len = face.pieces + 1, face.len + a1 - a0
							face.area = face.area + (en(0) - st(0) + en(D) - st(D)) / 2 * D
						end
					end
					if F.wall then
						faces[#faces + 1] = face
					end
				end
			end
			for _, F in ipairs(fs) do
				if F.on then
					F.on.pts = nil
				end
			end
			if g then
				commit(g, lit_material)
			end
		end
	end
	M.lap("skirting")
	flush_walls()
	local occ_fn = M.tri_occ_fn
	M.tri_occ_fn = nil
	local kind
	for id, it in pairs(E.inst_data) do
		if kind then
			M.lap(kind)
		end
		kind = it.hosted and "openings" or "objects"
		local def = E.doc.ents[it.def].ints
		local n0 = #E.solids
		local e = E.doc.ents[id].ints
		M.geo_owner = (def.kind == KIND.box or def.kind == KIND.stairs or
				def.kind == KIND.profile or def.kind == KIND.curtain or
				def.kind == KIND.furniture) and id or nil
		local occ, a, b = M.inst_occlusion(it)
		M.tri_occ = occ
		-- A door's or a window's faces each their own room (commit):
		-- the darker one's was black on the lit side of a door to a room
		-- with no window and its lamp off
		M.tri_sides = a and {a = a, b = b, nx = it.frame.nx, nz = it.frame.nz,
				x = it.x, z = it.z}
		if it.hosted then
			build_hosted(id, it, def, e, geometry, commit)
			-- A window and a shut door are in the way; an open door is not
			-- simplified: the opening, not the leaf where it has swung to
			if def.kind == KIND.window or (def.kind == KIND.door and
					open_amount(id) < 300) then
				E.solids[#E.solids + 1] = {pts = it.foot, y0 = it.y0, y1 = it.y1}
			end
		elseif def.kind == KIND.box then
			local g, node = geometry(e.align == 1 and P.overhead or P.walls)
			node.position = magic.Vector3(W(it.x), W(it.y), W(it.z))
			node.rotation = magic.Quaternion(it.pitch, it.yaw, it.roll)
			local rgb = M.cap_rgb(def.mat)
			if it.round then
				-- [FP_ROUND_SHAPES] A cylinder upright in its own frame, or
				-- an ellipsoid, made by the engine
				TRI_LISTS[g] = nil
				local hx, hy, hz = W(def.w) / 2, W(def.h) / 2, W(def.d) / 2
				local t = M.obj_tint(id, def.mat) or WHITE
				local s = it.round == 1 and {"cylinder", base = {0, -hy, 0},
						axis = {0, 2 * hy, 0}, rx = hx, rz = hz, sides = M.ROUND_SIDES} or
						{"sphere", center = {0, 0, 0}, rx = hx, ry = hy, rz = hz,
						segments = M.ROUND_SIDES}
				s.r, s.g, s.b, s.a, s.u, s.v = t.r, t.g, t.b, t.a, row(def.mat), M.tri_occ or 0
				-- (for a check: its tint's alpha, its vertices)
				it.tint_a = t.a
				it.round_verts = put_shape(node, s)
			else
				box_geometry(g, W(def.w) / 2, W(def.h) / 2, W(def.d) / 2,
						row(def.mat), nil, nil, nil,
						M.obj_tint(id, def.mat))
				-- (for a check: its first vertex's tint's alpha)
				it.tint_a = TRI_LISTS[g][10]
				commit(g, lit_material)
			end
			-- [FP_ROUND_SHAPES] A sphere's cap over its top (the plan view
			-- sees what is over a cap: its top's dome in the middle)
			-- simplified: a sphere's cap where the cut is through it its
			-- widest section's, and it is walked into as a cylinder of
			-- its footprint
			cap(it.foot, it.y0, it.y1 + (it.round == 2 and 4 or 0), rgb_color(rgb, 0.7),
					rgb_color(rgb, 0.9))
			E.solids[#E.solids + 1] = {pts = it.foot, y0 = it.y0, y1 = it.y1}
		elseif def.kind == KIND.furniture then
			-- [FP_FURNITURE_PARAM] Its boxes (it.parts), walked as its box
			local g, node = geometry(e.align == 1 and P.overhead or P.walls)
			node.position = magic.Vector3(W(it.x), W(it.y), W(it.z))
			node.rotation = magic.Quaternion(it.pitch, it.yaw, it.roll)
			local file = E.doc.ents[it.def].strs.model or ""
			local m = M.model(file)
			if m then
				-- [FP_FURNITURE_GLB] An imported model, stretched to it
				TRI_LISTS[g] = M.model_list(file, m, def.w, def.h, def.d)
				commit(g, M.model_material(id, m, M.tri_occ))
			else
				local tint = M.obj_tint(id, def.mat)
				for _, b in ipairs(it.parts) do
					box_geometry(g, W(b[4] - b[1]) / 2, W(b[5] - b[2]) / 2,
							W(b[6] - b[3]) / 2, row(def.mat), W(b[1] + b[4]) / 2,
							W(b[2] + b[5]) / 2, W(b[3] + b[6]) / 2, tint)
				end
				-- (for a check: its first vertex's tint's alpha, 0 unlit)
				it.tint_a = TRI_LISTS[g][10]
				commit(g, lit_material)
			end
			local rgb = M.cap_rgb(def.mat)
			cap(it.foot, it.y0, it.y1, rgb_color(rgb, 0.7), rgb_color(rgb, 0.9))
			E.solids[#E.solids + 1] = {pts = it.foot, y0 = it.y0, y1 = it.y1}
		elseif def.kind == KIND.stairs then
			-- A box a step, and a solid a step to walk up
			local g, node = geometry(e.align == 1 and P.overhead or P.walls)
			node.position = magic.Vector3(W(it.x), W(it.y), W(it.z))
			node.rotation = magic.Quaternion(it.pitch, it.yaw, it.roll)
			local rgb = M.cap_rgb(def.mat)
			local flat = it.pitch % 360 == 0 and it.roll % 360 == 0
			for _, b in ipairs(geom.stair_steps(def.w, def.h, def.d, def.steps)) do
				box_geometry(g, W(b[4] - b[1]) / 2, W(b[5] - b[2]) / 2,
						W(b[6] - b[3]) / 2, row(def.mat), W(b[1] + b[4]) / 2,
						W(b[2] + b[5]) / 2, W(b[3] + b[6]) / 2, M.tech_tint())
				-- simplified: stairs pitched or rolled are walked as their box
				if flat then
					local pts = {}
					for k, c in ipairs({{b[1], b[3]}, {b[4], b[3]}, {b[4], b[6]},
							{b[1], b[6]}}) do
						local px, _, pz = geom.rot(c[1], 0, c[2], 0, it.yaw, 0)
						pts[k] = {it.x + px, it.z + pz}
					end
					if not geom.is_ccw(pts) then
						pts = {pts[4], pts[3], pts[2], pts[1]}
					end
					E.solids[#E.solids + 1] = {pts = pts, y0 = it.y + b[2],
							y1 = it.y + b[5]}
					-- A cap a step, inside it: one over the whole footprint
					-- floated over the low steps
					cap(pts, it.y + b[2], it.y + b[5], rgb_color(rgb, 0.7),
							rgb_color(rgb, 0.9))
				end
			end
			commit(g, lit_material)
			if not flat then
				E.solids[#E.solids + 1] = {pts = it.foot, y0 = it.y0, y1 = it.y1}
			end
		elseif def.kind == KIND.profile then
			-- [FP_PROFILE] Its outline extruded about its origin; the plan
			-- view's cap and lines its outline when it lies flat, else its
			-- box; walked as its outline ([FP_PROFILE_WALK])
			local g, node = geometry(e.align == 1 and P.overhead or P.walls)
			node.position = magic.Vector3(W(it.ox), W(it.oy), W(it.oz))
			node.rotation = magic.Quaternion(it.pitch, it.yaw, it.roll)
			E.profile_nodes[id] = node
			if S.alone and S.alone.id == id then
				M.tri_occ = 0
			end
			local pts = E.profile_points(it.def)
			E.profile_mesh(g, pts, def.d, row(def.mat),
					M.obj_tint(id, def.mat), it.def)
			-- (for a check: its first vertex's tint's alpha, 0 unlit)
			it.tint_a = TRI_LISTS[g][10]
			commit(g, lit_material)
			local rgb = M.cap_rgb(def.mat)
			cap(it.plan or it.foot, it.y0, it.y1, rgb_color(rgb, 0.7),
					rgb_color(rgb, 0.9))
			for _, sd in ipairs(E.profile_solids(it, pts, def.d, it.def)) do
				E.solids[#E.solids + 1] = sd
			end
		elseif def.kind == KIND.curtain then
			-- [FP_CURTAIN] Its cloth about its middle, a glass entry's
			-- see-through; drawn in the plan as its line (it.lines), no cap
			local g, node = geometry(e.align == 1 and P.overhead or P.walls)
			node.position = magic.Vector3(W(it.x), W(it.y), W(it.z))
			node.rotation = magic.Quaternion(it.pitch, it.yaw, it.roll)
			local c = it.curtain
			M.curtain_mesh(g, c, row(def.mat),
					M.obj_tint(id, def.mat))
			-- (for a check: its triangles, its first vertex's tint's alpha)
			it.tris, it.tint_a = #TRI_LISTS[g] / 36, TRI_LISTS[g][10]
			local m = E.doc.ents[def.mat]
			commit(g, m and m.ints.kind == 5 and glass_material or lit_material)
			-- **Closed it is in the way, as a wall it stands in for; open,
			-- its stacks are**
			-- simplified: a tied-back one's drape over the way through is
			-- walked under
			if c.drape == 0 then
				E.solids[#E.solids + 1] = {pts = it.foot, y0 = it.y0, y1 = it.y1}
			else
				for _, side in ipairs({-1, 1}) do
					local pts = {}
					for k, q in ipairs({{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) do
						local px, _, pz = geom.rot(side * (c.w - c.stack) / 2 +
								q[1] * c.stack / 2, 0, q[2] * c.d / 2, it.pitch,
								it.yaw, it.roll)
						pts[k] = {it.x + px, it.z + pz}
					end
					if not geom.is_ccw(pts) then
						pts = {pts[4], pts[3], pts[2], pts[1]}
					end
					E.solids[#E.solids + 1] = {pts = pts, y0 = it.y0, y1 = it.y1}
				end
			end
		end
		-- [FP_ELEC_RUNS_3D] An object's and a shut door's: hidden with the
		-- runs shown, not walked into then (editor.lua's collide)
		for k = n0 + 1, #E.solids do
			E.solids[k].hides = def.kind == KIND.door or not it.hosted and
					def.kind ~= KIND.stairs
		end
	end
	M.geo_owner, M.tri_sides = nil, nil
	-- [FP_ELECTRICAL] **The electrical boxes**, plain cuboids of their size
	-- and material (electrical.lua's box_solid), Electrical on or off; in
	-- 3D only, as the doors' parts (the plan view draws their symbols)
	local el = E.electrical
	local ceil
	for _, b in ipairs(el and of_type("ebox") or {}) do
		if b.ints.layout == S.view_layout then
			ceil = ceil or el.ceilings(E.doc.ents)
			local s = el.box_solid(E.doc.ents, b, geom, ceil)
			local g, node = geometry(P.pieces)
			node.position = magic.Vector3(W(s.x), W(s.y), W(s.z))
			node.rotation = magic.Quaternion(0, s.yaw, 0)
			node.enabled = S.view ~= "2d"
			E.ebox_nodes[#E.ebox_nodes + 1] = {node = node, layout = S.view_layout,
					role = b.ints.role}
			M.tri_occ = M.inst_occlusion({x = s.fx + s.nx * 100, z = s.fz + s.nz * 100})
			box_geometry(g, W(s.hx), W(s.hy), W(s.hz), b.ints.mat ~= 0 and
					row(b.ints.mat) or M.plastic_row)
			commit(g, lit_material)
		end
	end
	-- [FP_ROOF_PARTS] The roof parts, lit as walls; a gable's end triangles
	-- in the building's facade (E.roof_context). M.roofs: id -> what was
	-- built of it, for a check: {n = faces by part, the top's highest
	-- point, the infill's entry, the eaves' height, the faces}
	M.tri_occ = 0
	-- [FP_WALK_ROOF] In every mode, in P.roof: shown by M.roof_shown; no
	-- mesh in the plan view outside Exterior (never drawn there, and a drag
	-- rebuilds each frame), its info and walker's box all the same
	local mesh = S.view ~= "2d" or S.mode == "exterior"
	for _, e in ipairs(of_type("roof")) do
		local g = mesh and geometry(P.roof)
		local ctx = E.roof_context(e.ints, facade)
		local info = {n = {}, gable_mat = ctx.mat, eave = ctx.eave,
				faces = E.roof_faces(e.ints, ctx)}
		for _, f in ipairs(info.faces) do
			-- the slab's sides in mat_side, its underside and soffit in
			-- mat_bottom, 0: the top's ([FP_ROOF_EAVE_CUT])
			local m = f.part == "edge" and e.ints.mat_side or
					(f.part == "under" or f.part == "soffit") and e.ints.mat_bottom or 0
			f.drawn = f.part == "gable" and (f.mat or ctx.mat) or
					m ~= 0 and m or e.ints.mat
			local col = row(f.drawn)
			local p = {}
			for k, q in ipairs(f.pts) do
				p[k] = V3(W(q[1]), W(q[2]), W(q[3]))
				if f.part == "top" and (not info.top or q[2] > info.top[2]) then
					info.top = q
				end
			end
			local n = V3(f.n[1], f.n[2], f.n[3])
			if g then
				tri(g, p[1], p[2], p[3], n, col)
				if p[4] then
					tri(g, p[1], p[3], p[4], n, col)
				end
			end
			info.n[f.part] = (info.n[f.part] or 0) + 1
		end
		if g then
			commit(g, lit_material)
		end
		M.roofs[e.id] = info
		-- What the walker bumps into: the rectangle from the eaves up, or
		-- from the highest ceiling under it when that is higher (an attic's
		-- knee wall under low eaves: the box from them pushed the walker
		-- out of the attic)
		-- simplified: a box to the ridge's top: walked under, not into the
		-- roof's space, nor on the slope or the overhang; per-slope prisms
		-- when someone walks up there
		local y1, i = -math.huge, e.ints
		for _, f in ipairs(info.faces) do
			for _, q in ipairs(f.pts) do
				y1 = math.max(y1, q[2])
			end
		end
		-- (the walls' outer faces' rectangle, [FP_ROOF_WALL_FACE])
		local x0, z0, x1, z1 = E.roof_outer(i, ctx)
		info.solid = {pts = {{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}},
				y0 = math.max(ctx.eave, ctx.ceil), y1 = y1}
		E.solids[#E.solids + 1] = info.solid
	end
	M.tri_occ, M.tri_occ_fn = 0, occ_fn
	-- A floor is something to stand on, when walking up to another layout
	for _, r in pairs(E.room_data) do
		for _, pts in ipairs(r.floor or {}) do
			E.solids[#E.solids + 1] = {pts = pts, y0 = 0, y1 = 0, floor = true}
		end
	end
	M.lap(kind or "objects")
	update_voxel_meshes(seen_voxels)
	M.lap("voxels")
	build_lamps(geometry)
	M.lap("lamps")
	-- The pictures traced over are the current layout's; seen from above
	-- another's are clutter
	E.image_data = {}
	if S.view_layout == S.layout then
		build_images()
	end
	M.lap("images")
end

-- [FP_GROUND_LEVELS] The foundations (rebuild's M.skirts: {parent node,
-- outline (counter-clockwise), foundation, wall id, top (mm, 0 the
-- floor)}), after the ground's mesh: from the top down to 50 mm under the
-- lawn as drawn (M.ground_at), sampled every ~1 m; M.found: wall -> its
-- deepest under the floor, mm; M.found_top: wall -> a top under the floor
local function build_skirts()
	for _, sk in ipairs(M.skirts) do
		local parent, pts, fd = sk[1], sk[2], sk[3]
		local col, deep, list, top = row(fd.mat), 0, {}, sk[5] or 0
		TRI_LISTS[list] = list
		local function at(x, z)
			local wx, _, wz = place.point(fd.rel, x, 0, z)
			local b = M.ground_at(wx, wz) - fd.y
			local under = b < top
			b = under and b - 50 or top
			deep = under and math.max(deep, -b) or deep
			return V3(W(x), W(b), W(z)), V3(W(x), W(top), W(z)), under
		end
		for i = 1, #pts do
			local p, q = pts[i], pts[i % #pts + 1]
			local dx, dz = q[1] - p[1], q[2] - p[2]
			local l = geom.len(dx, dz)
			if l > 0.01 then
				local n = V3(dz / l, 0, -dx / l)
				local k = math.ceil(l / 1000)
				local a0, a1, au = at(p[1], p[2])
				for j = 1, k do
					local b0, b1, bu = at(p[1] + dx * j / k, p[2] + dz * j / k)
					if au or bu then
						tri(list, a0, b0, b1, n, col)
						tri(list, a0, b1, a1, n, col)
					end
					a0, a1, au = b0, b1, bu
				end
			end
		end
		TRI_LISTS[list] = nil
		if sk[4] then
			M.found[sk[4]] = deep
			M.found_top[sk[4]] = top ~= 0 and top or nil
		end
		if #list > 0 then
			local node = parent:CreateChild("")
			E.built[#E.built + 1] = node
			M.own_node(node)
			buildat.set_triangle_geometry(node, list)
			local cg = node:GetComponent("CustomGeometry")
			cg:SetMaterial(0, lit_material)
			cg.castShadows = true
			cg.lightMask = M.OUTSIDE
		end
	end
end

-- [FP_WALK_ROOF] Whether the roof parts are drawn (place.parts' roof, the
-- shadow slabs under them in roofless when not): Exterior's in every view,
-- the other modes' while walking, not from above in 3D nor in the plan view
function M.roof_shown()
	return S.mode == "exterior" or S.view == "walk"
end

-- The layouts' own inst_data and where each is, for the walker's voxels:
-- {{insts, rel}, ...}
place.layers = {}

-- simplified: every layout is rebuilt on any change
rebuild = function()
	M.build_gen = M.build_gen + 1
	M.lap_t, M.laps, M.lap_tris = buildat.get_time_us(), {}, 0
	local t0 = M.lap_t
	palette_texture()
	M.image_materials()
	M.sites, M.found, M.skirts, M.drops, M.found_top = nil, {}, {}, {}, {}
	for _, n in ipairs(E.built) do
		n:Remove()
	end
	E.built, E.ebox_nodes = {}, {}
	-- (M.shadow_slabs: the rooms' shadow slabs built under no roof part,
	-- for a check)
	M.wall_faces, M.slab_offs, M.roofs, M.shadow_slabs = {}, {}, {}, 0
	-- [FP_LAMP_ROOMS] The farthest a lamp entry's light reaches (mm), nil
	-- with no lamps lit (unlit, the plan view): no masks then
	M.lamp_reach, M.room_boxes, M.room_mask, M.mask_of = nil, {}, {}, {}
	M.wall_batch, M.group_of = {}, nil
	-- [FP_ELEC_RUNS_3D] The doors' leaves' nodes (build_hosted), the image
	-- entries' geometries (put)
	M.door_leaves, M.image_geos = {}, {}
	-- [FP_SKIRTING] [FP_TRIMS] every floor's skirting and casings
	E.skirting, E.casings = {}, {}
	if M.pbr_now() then
		for _, p in ipairs(of_type("palette")) do
			if p.ints.kind == 4 then
				M.lamp_reach = math.max(M.lamp_reach or 0,
						(2 + 0.8 * p.ints.brightness / 1000) * 1000)
			end
		end
	end
	local cur = place.current()
	local order = {}
	for _, l in ipairs(E.doc.of_type("layout")) do
		if l.id ~= S.layout then
			order[#order + 1] = l
		end
	end
	-- The current one last, so what the tools read is its
	if S.layout then
		order[#order + 1] = E.doc.ents[S.layout]
	end
	local seen_voxels, all_solids = {}, {}
	place.layers = {}
	-- [FP_FLOOR_AREA] Each layout's rooms' net floor, summed: what their
	-- labels on the plan add up to (none for a layout with no rooms)
	local areas = {}
	M.room_light, M.room_seen = {}, {}
	-- Which layouts are above the current one, for S.hide_above; what is
	-- built new is shown, so the hiding is done again
	place.above, place.shown = {}, {}
	local wells = place.stairwells(order, cur)
	-- Each building's lowest floor, which a foundation goes under
	local lowest = {}
	for _, l in ipairs(order) do
		local g = l.strs.group
		lowest[g] = math.min(lowest[g] or math.huge, l.ints.y)
	end
	for _, l in ipairs(order) do
		local r = place.rel(l.ints, cur)
		local parts = place.parts[l.id]
		if not parts then
			parts = {}
			for k, n in pairs({walls = walls_node, caps = caps_node,
					overhead = overhead_node, pieces = pieces_node,
					roof = walls_node, roofless = overhead_node,
					images = images_node, lamps = lamps_node}) do
				parts[k] = n:CreateChild("layout")
			end
			place.parts[l.id] = parts
		end
		for _, n in pairs(parts) do
			n.position = magic.Vector3(W(r.x), W(r.y), W(r.z))
			n.rotation = magic.Quaternion(0, r.yaw, 0)
		end
		place.above[l.id] = r.y > 0
		P, S.view_layout = parts, l.id
		M.cur_rel = r
		foundation = l.ints.y == lowest[l.strs.group] and {mat = l.ints.mat_foundation,
				y = l.ints.y, rel = place.rel(l.ints, place.WORLD),
				drop = M.drop_of(l.strs.group).ints.foundation_drop} or nil
		facade = M.facade_of(l.strs.group).ints.mat_facade
		for _, u in ipairs(order) do
			if u.strs.group == l.strs.group and u.ints.y > l.ints.y then
				band = math.min(band or math.huge, u.ints.y - l.ints.y)
			end
		end
		for _, u in ipairs(order) do
			if band and u.strs.group == l.strs.group and u.ints.y == l.ints.y + band then
				local rooms = {}
				for _, rm in ipairs(E.doc.of_type("room")) do
					local ns = rm.lists.nodes
					if #ns >= 3 and E.doc.ents[ns[1]].ints.layout == u.id then
						local pts = {}
						for k, n in ipairs(ns) do
							pts[k] = {E.doc.ents[n].ints.x, E.doc.ents[n].ints.z}
						end
						rooms[#rooms + 1] = pts
					end
				end
				band_over[#band_over + 1] = {r = place.rel(u.ints, l.ints), rooms = rooms}
			end
		end
		build_layout(seen_voxels, wells[l.id])
		-- [FP_GROUND_LEVELS] No ground under the lowest floor
		if foundation then
			for _, o in pairs(E.outlines) do
				M.ground_hole(l.strs.group, o.pts, foundation.rel)
			end
			for _, rd in pairs(E.room_data) do
				M.ground_hole(l.strs.group, rd.pts, foundation.rel)
			end
			M.ground_loops(l.id, l.strs.group, foundation.rel)
		end
		foundation, facade, band, band_over = nil, 0, nil, {}
		for _, sd in ipairs(E.solids) do
			local pts = {}
			for k, q in ipairs(sd.pts) do
				local x, _, z = place.point(r, q[1], 0, q[2])
				pts[k] = {x, z}
			end
			all_solids[#all_solids + 1] = {pts = pts, y0 = sd.y0 + r.y,
					y1 = sd.y1 + r.y, floor = sd.floor, hides = sd.hides}
		end
		place.layers[#place.layers + 1] = {id = l.id, insts = E.inst_data, rel = r,
				rooms = E.room_data, nodes = E.inst_nodes}
		for _, rd in pairs(E.room_data) do
			areas[l.id] = (areas[l.id] or 0) + rd.net
		end
	end
	-- The layouts menu shows them: drawn again when one changed
	local changed = false
	for id in pairs(areas) do
		changed = changed or areas[id] ~= place.areas[id]
	end
	for id in pairs(place.areas) do
		changed = changed or areas[id] == nil
	end
	place.areas = areas
	if changed and S.layouts_open then
		place.build_window()
	end
	E.solids = all_solids
	-- The slots of rooms that are gone
	for id, slot in pairs(M.room_slot) do
		if not M.room_seen[id] then
			M.room_slot[id], M.slot_owner[slot] = nil, nil
			M.free_rows(slot)
		end
	end
	for id, m in pairs(voxel_meshes) do
		if not seen_voxels[id] then
			m.node:Remove()
			voxel_meshes[id] = nil
		end
	end
	for id, parts in pairs(place.parts) do
		local e = E.doc.ents[id]
		if not e or e.type ~= "layout" then
			for _, n in pairs(parts) do
				n:Remove()
			end
			place.parts[id] = nil
		end
	end
	-- The ground is the world's, under every layout
	M.ground_rebuilt()
	build_skirts()
	M.lap("ground")
	pieces_node.enabled = S.view ~= "2d"
	caps_node.enabled = S.view == "2d"
	if S.alone then
		S.alone.hidden = nil
		M.apply_alone()
	end
	S.daylight_key = nil
	S.dirty = false
	M.lap("rest")
	-- A slow one in the log, by its parts, for what a drag costs
	-- ([FP_DRAG_COST]); a drag rebuilds each frame
	local ms = (buildat.get_time_us() - t0) / 1000
	local light = M.drag_is_light(S.drag)
	if light == "moved" or (light and ms > 30) then
		S.drag.light = true
	end
	if M.probe_what then
		M.probe_add("rebuild", ms)
	end
	if ms > 30 then
		local parts = {}
		for _, k in ipairs(M.lap_order) do
			parts[#parts + 1] = string.format("%s %.1f", k, M.laps[k] or 0)
		end
		log:info(string.format("rebuild %.1f ms%s, %d triangles: %s", ms,
				S.drag and " (drag " .. tostring(S.drag.kind) .. ")" or "",
				M.lap_tris, table.concat(parts, ", ")))
	end
end
-- **A slow drag of doors and windows rebuilds on release** ([FP_DRAG_COST],
-- user 2026-10-06): once a rebuild of the drag takes over 30 ms, the rest
-- of it only places the instances again, which the plan view's symbols,
-- the outlines and the gaps are drawn from; the walls' holes and the 3D
-- meshes stay where they were until the release (end_drag rebuilds)
-- **[FP_MOVE_FAST] A drag of boxes, stairs and voxel volumes alone moves
-- their nodes** ("moved", at once): each frame the instances placed again
-- and their own nodes (E.inst_nodes, a volume's mesh) put by how far they
-- went, the rest of the scene kept until the release. "hosted" with a
-- door or a window among them, the rule above.
-- simplified: a moved stair does not cut the floors over it again until
-- the release; another client's preview still rebuilds in full
function M.drag_is_light(d)
	if not d or d.kind ~= "move" or next(d.nodes) or not next(d.inst) then
		return false
	end
	local hosted = false
	for id in pairs(d.inst) do
		local it = E.inst_data[id]
		local kind = it and E.doc.ents[it.def].ints.kind
		if not it or not (it.hosted or kind == KIND.box or kind == KIND.stairs or
				kind == KIND.voxel or kind == KIND.profile or kind == KIND.curtain or
				kind == KIND.furniture) then
			return false
		end
		hosted = hosted or it.hosted
	end
	return hosted and "hosted" or "moved"
end
function M.rebuild_light()
	local d = S.drag
	-- Where the moved ones' nodes were built, before the drag's first
	-- light frame (a position copied: the property follows the node)
	if d and not d.bases then
		d.bases = {}
		for id in pairs(d.inst or {}) do
			local it = E.inst_data[id]
			local nodes = {}
			for _, n in ipairs(E.inst_nodes and E.inst_nodes[id] or {}) do
				local p = n.position
				nodes[#nodes + 1] = {n, magic.Vector3(p.x, p.y, p.z)}
			end
			d.bases[id] = it and {x = it.x, z = it.z, nodes = nodes}
		end
	end
	-- The current layout's, which rebuild() made last
	build_inst_data()
	place.layers[#place.layers].insts = E.inst_data
	for id, b in pairs(d and d.bases or {}) do
		local it = E.inst_data[id]
		if it then
			local ox, oz = W(it.x - b.x), W(it.z - b.z)
			for _, nb in ipairs(b.nodes) do
				nb[1].position = magic.Vector3(nb[2].x + ox, nb[2].y, nb[2].z + oz)
			end
			local vm = voxel_meshes[id]
			if vm and it.ox then
				vm.node.position = magic.Vector3(W(it.ox), W(it.oy), W(it.oz))
			end
		end
	end
	-- A group's light (owned by none) at its lit members' middle again,
	-- the whole group or one of them moved
	for _, gl in ipairs(M.group_lights or {}) do
		local g, x, y, z = E.doc.ents[gl.id], nil, nil, nil
		if g then
			x, y, z = M.group_light(g)
		end
		if x then
			gl.node.position = magic.Vector3(W(x), W(y), W(z))
		end
	end
	S.dirty = false
end
end

-- **The plan's daylight** on the 3D view and walking ([FP_DAYLIGHT],
-- daylight.lua): the sun where the plan's place and hour put it, at its
-- irradiance and colour, the sky's ambient and fog, the sky drawn and its
-- cube reflected; or, unlit and in the plan view, the plain look. Each
-- frame, recomputed when the minute (to a tenth), the settings or the
-- mode change.
M.UNLIT = {ambient = magic.Color(0.55, 0.55, 0.58),
		fog = magic.Color(0.55, 0.62, 0.72)}
-- **The moment's settings, saved or this client's** (user, 2026-09-30):
-- the date, the hour, the time-lapse and the ground as the plan has them
-- ("Saved"), or a copy of them this client changes for its own view and
-- sends nowhere ("Temporary", S.sun_temp, for the plan it was made in),
-- which a viewer may change too
M.ALONE_LIFT = 5000
function M.sun()
	local t = S.sun_temp
	local base = (t and t.plan == E.doc.plan_name) and t or settings()
	-- [FP_VOXEL_ALONE] A volume on its own: overcast at noon, still
	if S.alone then
		local t2 = {}
		for k, v in pairs(base) do
			t2[k] = v
		end
		t2.sky, t2.minute, t2.lapse = 1, 720, 0
		return t2
	end
	-- A viewport that recalls its moment: its day and minute, still
	local vp = S.vp and E.doc.ents[S.vp]
	if vp and vp.ints.recall == 1 then
		local t2 = {}
		for k, v in pairs(base) do
			t2[k] = v
		end
		t2.day, t2.minute, t2.lapse = vp.ints.day, vp.ints.minute, 0
		return t2
	end
	return base
end
-- The plan's minute now: its own, or on from it at the time-lapse's
-- speed since this client saw it set
-- simplified: from when this client saw it, so two clients that joined
-- apart see a time-lapse apart; the upgrade is the server's clock
function M.plan_minute()
	local st = M.sun()
	-- Real time (user): each viewer's own wall clock, as the solar hour
	-- simplified: the clock's hour, not the sun's at the plan's longitude
	-- (the plan has none) and with summer time in it
	if st.lapse < 0 then
		local _, h, m, sec = buildat.get_local_time()
		return h * 60 + m + sec / 60
	end
	local key = st.minute .. ":" .. st.lapse
	if S.lapse_key ~= key then
		S.lapse_key, S.lapse_t0 = key, buildat.get_time_us()
	end
	if st.lapse == 0 then
		return st.minute
	end
	return (st.minute + st.lapse * (buildat.get_time_us() - S.lapse_t0) / 1e6) % 1440
end
-- The plan's day of the year now: its own, or the viewer's calendar's
-- under "real date and time"
function M.plan_day()
	local st = M.sun()
	if st.lapse == -2 then
		return math.min(365, (buildat.get_local_time()))
	end
	return st.day
end
-- The ground's colour now, as the palette's row and the light's albedo
function M.ground_rgb()
	local st = settings()
	return M.daylight.ground(st.latitude, M.plan_day(), M.sun().ground)
end
-- Whether what is drawn now is PBR: the setting's, and never the plan view
function M.pbr_now()
	return S.lighting ~= "unlit" and S.view ~= "2d"
end
M.MOVE_LIGHT_WAIT = 0.3
-- The treeline's foot (ground.lua's M.tree_ground and M.tree_feet)
function M.set_tree_ground(mat)
	local f = M.tree_feet or {0, 0, 0, 0, 0, 0, 0, 0}
	mat:SetShaderParameter("TreeGround", M.tree_ground or 0)
	mat:SetShaderParameter("TreeFoot0", magic.Color(f[1], f[2], f[3], f[4]))
	mat:SetShaderParameter("TreeFoot1", magic.Color(f[5], f[6], f[7], f[8]))
	mat:SetShaderParameter("TreeBodyDown", 1)
	-- The cube again (daylight.lua's flush()) when these change: a new
	-- cell, or the camera's height by a metre (its cameras stand there)
	if M.sky then
		M.sky.cam_y = math.floor(S.pos.y + 0.5)
		M.sky.extra = string.format("%s %.2f %d %s", tostring(M.sky.treeline),
				M.tree_ground or 0, M.sky.cam_y, table.concat(f, " "))
	end
end
function M.apply_daylight()
	local pbr = M.pbr_now()
	local st = settings()
	local minute = pbr and M.plan_minute() or 0
	local day = M.plan_day()
	-- The trees' foot is the ground's, which moves with the floor edited,
	-- and the ground's disc is under the camera
	M.build_ground()
	if M.sky then
		M.set_tree_ground(M.sky.material)
	end
	local key = string.format("%s %.1f %d %d %d %d %d %d", tostring(pbr), minute,
			st.north, st.latitude, day, M.sun().ground, st.treeline, M.sun().sky or 0)
	-- [FP_MOVE_FAST] While things move -- a drag, or key steps less than
	-- MOVE_LIGHT_WAIT apart -- the lighting stays as it was (the rooms'
	-- bounce and the bake are the cost), redone that long after the last
	if key == S.daylight_key or (pbr and M.sky and M.move_t and
			buildat.get_time_us() - M.move_t < M.MOVE_LIGHT_WAIT * 1e6) then
		if pbr and M.sky then
			M.sky:flush()
		end
		return
	end
	S.daylight_key = key
	if pbr and M.probe_what then
		log:info("fp daylight: computed in " .. S.view)
	end
	for _, m in ipairs(M.palette_mats()) do
		m:SetShaderParameter("Pbr", pbr and 1 or 0)
	end
	if not pbr then
		sun.enabled, fill.enabled = false, true
		zone.ambientColor, zone.fogColor = M.UNLIT.ambient, M.UNLIT.fog
		if M.sky then
			M.sky:show(false)
		end
		return
	end
	if not M.sky then
		-- Its cube drawn on the next frame, by the treeline set below
		M.sky = M.daylight.new_sky(scene)
		M.sky.treeline = st.treeline
		M.set_tree_ground(M.sky.material)
		log:info("fp sky cube: drawn")
	end
	M.sky:show(true)
	zone.zoneTexture = M.sky.texture
	local tx, h, tz = M.daylight.sun_toward(st.latitude, st.north, day, minute)
	local rgb = M.ground_rgb()
	local function lin(v)
		return (v / 255) ^ 2.2
	end
	local light = M.daylight.light(h, {r = lin(math.floor(rgb / 65536)),
			g = lin(math.floor(rgb / 256) % 256), b = lin(rgb % 256)},
			M.sun().sky == 1)
	sun.enabled, fill.enabled = light.sun > 0, false
	sun_node.direction = magic.Vector3(-tx, -h, -tz)
	-- The shader's Lambert has no 1/pi, which the irradiance carries here
	sun.brightness = light.sun / math.pi
	local sc = light.sun_color
	sun.color = magic.Color(sc.r, sc.g, sc.b)
	local a, f = light.ambient, light.horizon
	-- The white outdoors (M.wb_tick): a grey card's light, a quarter of
	-- the sun's irradiance over its sphere and half of the sky's
	M.wb_outdoor = {r = sc.r * light.sun / 4 / math.pi + a.r / 2,
			g = sc.g * light.sun / 4 / math.pi + a.g / 2,
			b = sc.b * light.sun / 4 / math.pi + a.b / 2}
	zone.ambientColor = magic.Color(a.r, a.g, a.b)
	zone.fogColor = magic.Color(f.r, f.g, f.b)
	M.sky.material:SetShaderParameter("Treeline", st.treeline / 1000)
	M.room_bounce(tx, h, tz, light)
	M.sky:set(tx, h, tz, h, light)
	-- A changed treeline is in the reflections at once, not when the sun
	-- next moves (flush()'s extra)
	if M.sky.treeline ~= st.treeline then
		M.sky.treeline = st.treeline
		M.set_tree_ground(M.sky.material)
		M.sky:flush()
	end
	for _, m in ipairs(M.palette_mats()) do
		m:SetShaderParameter("SunToward", magic.Vector3(tx, h, tz))
	end
end

E.rebuild, E.instances_of, E.voxel_meshes, E.open_amount =
		rebuild, instances_of, voxel_meshes, open_amount
end
-- vim: set noet ts=4 sw=4:
