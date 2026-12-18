-- Buildat: apps/floorplanner/main/client_lua/overlay.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- What is drawn over the scene each frame: the plan's lines, the grid,
-- the selection, the guides, the other users ([FP_EDITOR_MODULES]: out
-- of editor.lua, over its E). Answers draw_overlay.
return function(E)
local S, M, magic, geom, scene, debug = E.S, E.M, E.magic, E.geom, E.scene,
		E.debug
local place = E.place
local W, settings, mm_per_px, grid_step = E.W, E.settings, E.mm_per_px, E.grid_step
local screen_size, flat_material, world_label, m2 = E.screen_size, E.flat_material, E.world_label, E.m2
local wall_span, plan_symbol, draw_guide, mm_text = E.wall_span, E.plan_symbol, E.draw_guide, E.mm_text
local room_ceiling, wall_gaps, user_color = E.room_ceiling, E.wall_gaps, E.user_color
local of_type, node_pos, over_ui, snapped_point = E.of_type, E.node_pos, E.over_ui, E.snapped_point

-- **What the plan view draws that changes only with the plan or the zoom**
-- (user, 2026-10-01: panning a big plan in Firefox was slow; the dashes
-- over what is above the cut alone were some 2000 debug lines a frame,
-- each two sandboxed vectors): the walls and objects above the cut, the
-- objects' outlines and the doors' and windows' symbols, as a line list on
-- a node, made again when the plan, the zoom, the cut or the floor edited
-- change, or the view leaves the dashes' window (dashed). Drawn a frame at
-- a time as before during a drag that moves things without a rebuild (not
-- a box selection's or an electrical one's).
local plan_lines_node = scene:CreateChild("PlanLines")
-- And the grid, over three times the view each way, made again when the
-- view leaves that or the step changes
local grid_node = scene:CreateChild("PlanGrid")
-- And the branch point's ghost ([FP_GHOST])
local ghost_node = scene:CreateChild("PlanGhost")
-- And the selection's outlines (draw_overlay)
M.sel_lines_node = scene:CreateChild("SelLines")
-- And the nodes' crosses in 3D (draw_overlay)
M.crosses_node = scene:CreateChild("NodeCrosses")
-- (a node's cross neither selected nor hovered)
local NODE_COL = magic.Color(0.1, 0.3, 0.8)
M.build_gen = 0
M.sel_gen = 0

local function draw_overlay()
	local y = S.view == "2d" and W(settings().cut) - 0.001 or 0.004
	plan_lines_node.enabled = false
	grid_node.enabled = false
	ghost_node.enabled = false
	M.sel_lines_node.enabled = false
	-- [FP_ENERGY] Structure's Colour by (energy.lua)
	E.energy_colour()
	-- [FP_FRAMING_VIEW] the walls' studs (framing.lua)
	E.framing_2d()
	local function P(x, z, yy)
		return magic.Vector3(W(x), yy or y, W(z))
	end
	-- Where the lines go instead of the debug renderer, while one is set
	local sink
	local function line(ax, az, bx, bz, col)
		if sink then
			return sink(ax, az, bx, bz, col)
		end
		debug:AddLine(P(ax, az), P(bx, bz), col, false)
	end
	-- **Dashes only near the view** in the plan view ([FP_EL_2D_PERF]; the
	-- user: a zoom step and a drag ~1 FPS zoomed in, where a plan's dashes
	-- are tens of thousands): those of each edge's part in M.dash_win,
	-- three times the view each way, made again (its n the next) when the
	-- zoom changes or the view leaves it; each the same piece as before
	local w, h = screen_size()
	local hx, hz = S.span * w / h / 2, S.span / 2
	local dw = M.dash_win
	if S.view ~= "2d" or E.picturing then
		dw = nil
	elseif not (dw and dw.k == mm_per_px() and S.cx - hx >= dw.x0 and
			S.cx + hx <= dw.x1 and S.cz - hz >= dw.z0 and S.cz + hz <= dw.z1) then
		dw = {n = dw and dw.n + 1 or 1, k = mm_per_px(), x0 = S.cx - 3 * hx,
				x1 = S.cx + 3 * hx, z0 = S.cz - 3 * hz, z1 = S.cz + 3 * hz}
		M.dash_win = dw
	end
	local function dashed(pts, col, ln)
		ln = ln or line
		for i = 1, #pts do
			local p, q = pts[i], pts[i % #pts + 1]
			local l = geom.len(q[1] - p[1], q[2] - p[2])
			local n = math.max(1, math.floor(l / (6 * mm_per_px())))
			-- (the edge's t in the window, 0..1 at most: Liang-Barsky)
			local t0, t1 = 0, 1
			if dw and not E.picturing then
				for _, c in ipairs({{p[1] - q[1], p[1] - dw.x0}, {q[1] - p[1], dw.x1 - p[1]},
						{p[2] - q[2], p[2] - dw.z0}, {q[2] - p[2], dw.z1 - p[2]}}) do
					if c[1] == 0 then
						if c[2] < 0 then
							t0 = 2
						end
					elseif c[1] < 0 then
						t0 = math.max(t0, c[2] / c[1])
					else
						t1 = math.min(t1, c[2] / c[1])
					end
				end
			end
			local j0 = math.floor(t0 * n)
			for j = j0 - j0 % 2, math.min(n - 1, math.ceil(t1 * n)), 2 do
				ln(p[1] + (q[1] - p[1]) * j / n, p[2] + (q[2] - p[2]) * j / n,
						p[1] + (q[1] - p[1]) * (j + 1) / n,
						p[2] + (q[2] - p[2]) * (j + 1) / n, col)
			end
		end
	end
	local function outline(pts, col, ys)
		for _, yy in ipairs(ys or {y}) do
			for i = 1, #pts do
				local p, q = pts[i], pts[i % #pts + 1]
				if sink and yy == y then
					sink(p[1], p[2], q[1], q[2], col)
				else
					debug:AddLine(P(p[1], p[2], yy), P(q[1], q[2], yy), col, false)
				end
			end
		end
	end
	-- **A selection's lines thicker** in the plan view (a playtest,
	-- 2026-10-06): each three times, a pixel apart across it
	local function thick(pts, col, ys)
		if S.view ~= "2d" then
			return outline(pts, col, ys)
		end
		local k = mm_per_px()
		for i = 1, #pts do
			local p, q = pts[i], pts[i % #pts + 1]
			local l = geom.len(q[1] - p[1], q[2] - p[2])
			if l > 0 then
				local nx, nz = -(q[2] - p[2]) / l * k, (q[1] - p[1]) / l * k
				for o = -1, 1 do
					line(p[1] + nx * o, p[2] + nz * o, q[1] + nx * o, q[2] + nz * o,
							col)
				end
			end
		end
	end
	local dark = magic.Color(0.2, 0.2, 0.25)
	local AMBER = magic.Color(1.0, 0.6, 0.1)
	-- The grid, in the plan view: the snap step where it is at least 8
	-- pixels, coarser where it is not, and every metre darker
	if S.view == "2d" then
		local k = mm_per_px()
		local step = grid_step()
		while step / k < 8 do
			step = step * 10
		end
		local w, h = screen_size()
		local x0, x1 = S.cx - S.span * w / h / 2, S.cx + S.span * w / h / 2
		local z0, z1 = S.cz - S.span / 2, S.cz + S.span / 2
		local fine = magic.Color(0.62, 0.62, 0.62)
		local major = magic.Color(0.45, 0.45, 0.48)
		-- 30 mm up, over the floors (2 mm) by enough for a 16 bit depth
		-- buffer over the plan camera's 100 m (a browser's may be; user:
		-- the grid went under the floors in Firefox when it became
		-- geometry, where the debug lines drawn last had won the tie); the
		-- camera looks straight down, so the height shows nowhere else
		local gy = 0.03
		local g = M.grid_cache
		if not (g and g.step == step and x0 >= g.x0 and x1 <= g.x1 and
				z0 >= g.z0 and z1 <= g.z1) then
			local dx, dz = x1 - x0, z1 - z0
			g = {step = step, x0 = x0 - dx, x1 = x1 + dx, z0 = z0 - dz,
					z1 = z1 + dz}
			M.grid_cache = g
			local out = {}
			local function add(ax, az, bx, bz, c)
				local k = #out
				out[k + 1], out[k + 2], out[k + 3] = W(ax), gy, W(az)
				out[k + 4], out[k + 5], out[k + 6], out[k + 7] = c.r, c.g, c.b, 1
				out[k + 8], out[k + 9], out[k + 10] = W(bx), gy, W(bz)
				out[k + 11], out[k + 12], out[k + 13], out[k + 14] = c.r, c.g, c.b, 1
			end
			for gx = math.floor(g.x0 / step) * step, g.x1, step do
				add(gx, g.z0, gx, g.z1, gx % 1000 == 0 and major or fine)
			end
			for gz = math.floor(g.z0 / step) * step, g.z1, step do
				add(g.x0, gz, g.x1, gz, gz % 1000 == 0 and major or fine)
			end
			buildat.set_line_geometry(grid_node, out)
			grid_node:GetComponent("CustomGeometry"):SetMaterial(0,
					flat_material)
		end
		-- (an exported picture: the plan without the grid or the ghost,
		-- agent.lua)
		grid_node.enabled = not E.picturing
		-- **The branch point's ghost** ([FP_GHOST]): its walls' outlines
		-- and its rooms' edges on this layout (matched by id), one faded
		-- colour, just over the floors so the plan's own walls cover it;
		-- nothing picks or snaps to it, and 3D draws none of it
		-- simplified: no doors, windows or objects of it
		local gh = not E.picturing and E.doc.ghost
		if gh then
			local key = E.doc.ghost_gen .. ":" .. tostring(S.layout)
			if key ~= M.ghost_key then
				M.ghost_key = key
				local function on(id)
					local n = gh[id]
					return n and n.type == "node" and n.ints.layout == S.layout and
							n.ints
				end
				local walls, segs = {}, {}
				local function poly(pts)
					for i = 1, #pts do
						local p, q = pts[i], pts[i % #pts + 1]
						segs[#segs + 1] = {p[1], p[2], q[1], q[2]}
					end
				end
				for id, e in pairs(gh) do
					local a, b = on(e.ints.a), on(e.ints.b)
					if e.type == "wall" and a and b then
						walls[id] = {ax = a.x, az = a.z, bx = b.x, bz = b.z,
								a_node = e.ints.a, b_node = e.ints.b,
								thickness = geom.wall_thickness(gh, e),
								justify = e.ints.justify, shift = e.ints.shift,
								group = wall_span(e.ints) > 0 and 1 or 0}
					elseif e.type == "room" and e.lists.nodes then
						local pts = {}
						for _, nid in ipairs(e.lists.nodes) do
							local n = on(nid)
							if not n then
								pts = {}
								break
							end
							pts[#pts + 1] = {n.x, n.z}
						end
						poly(pts)
					end
				end
				for _, o in pairs(geom.wall_outlines(walls)) do
					poly(o.pts)
				end
				M.ghost_segs = segs
				M.ghost_built = false
			end
			local col = magic.Color(0.25, 0.4, 0.9, 0.55)
			local gy = 0.035
			if not M.ghost_built then
				M.ghost_built = true
				local out = {}
				for _, sg in ipairs(M.ghost_segs) do
					for j = 0, 1 do
						local k = #out
						out[k + 1], out[k + 2], out[k + 3] =
								W(sg[1 + 2 * j]), gy, W(sg[2 + 2 * j])
						out[k + 4], out[k + 5], out[k + 6], out[k + 7] =
								col.r, col.g, col.b, col.a
					end
				end
				buildat.set_line_geometry(ghost_node, out)
				ghost_node:GetComponent("CustomGeometry"):SetMaterial(0,
						flat_material)
			end
			ghost_node.enabled = true
		end
		-- The rooms' names and areas
		for id, r in pairs(E.room_data) do
			local cx, cz = geom.centroid(r.pts)
			world_label(cx, 0, cz, E.doc.ents[id].strs.name .. "\n" .. m2(r.net),
					S.sel[id] == "room" and AMBER or nil)
		end
		-- What is above the cut, dashed; the objects below it outlined
		local st = settings()
		local cut = st.cut
		-- (the Electrical view: in the background, medium grey, or none as
		-- its View panel says; the objects' none while they are hidden)
		local ol = S.electrical and magic.Color(0.55, 0.55, 0.58) or dark
		local no_lines = S.electrical and st.el_outline == 0
		local no_objects = S.electrical and st.el_objects == 3
		-- (ln's sixth argument true on an object's lines, "symbol" on a door's
		-- or window's: [FP_PDF_OBJECTS_FAINT] the PDF's fainter, and grey)
		local function plan_lines(ln)
			if no_lines then
				return
			end
			local function oln(ax, az, bx, bz, c)
				ln(ax, az, bx, bz, c, true)
			end
			for id, o in pairs(E.outlines) do
				if wall_span(E.doc.ents[id].ints) >= cut then
					dashed(o.pts, ol, ln)
				end
			end
			for id, it in pairs(E.inst_data) do
				if it.hosted then
					plan_symbol(id, it, function(ax, az, bx, bz, c)
						ln(ax, az, bx, bz, c, "symbol")
					end)
				elseif no_objects then
					-- (hidden)
				else
					-- (a profile lying flat its outline, [FP_PROFILE]; a
					-- curtain its cloth's lines, [FP_CURTAIN]; a furniture
					-- piece its outlines, [FP_FURNITURE_PARAM])
					for _, f in ipairs(it.lines or it.outlines or {it.plan or it.foot}) do
						if it.lines then
							-- (open, every other segment above the cut)
							for i = 1, #f - 1, it.y0 >= cut and 2 or 1 do
								oln(f[i][1], f[i][2], f[i + 1][1], f[i + 1][2], ol)
							end
						elseif it.y0 >= cut then
							dashed(f, ol, oln)
						else
							for i = 1, #f do
								local p, q = f[i], f[i % #f + 1]
								oln(p[1], p[2], q[1], q[2], ol)
							end
						end
					end
				end
			end
		end
		-- ([FP_PDF_EXPORT] for a PDF's pages, export_pdf.lua)
		M.plan_lines = plan_lines
		if not (S.drag and S.drag.kind ~= "box" and S.drag.kind ~= "elec") then
			local key = M.build_gen .. ":" .. (dw and dw.n or "") .. ":" ..
					mm_per_px() .. ":" .. cut ..
					":" .. tostring(S.layout) .. ":" .. S.plan_look .. ":" ..
					tostring(S.electrical) .. ":" .. tostring(no_lines) .. ":" ..
					tostring(no_objects)
			if key ~= M.plan_lines_key then
				M.plan_lines_key = key
				local out = {}
				-- (a colour's components read once: each read is a call
				-- into the engine)
				local rgbas = {}
				plan_lines(function(ax, az, bx, bz, c)
					local v = rgbas[c]
					if not v then
						v = {c.r, c.g, c.b, c.a}
						rgbas[c] = v
					end
					local r, g, b, a = v[1], v[2], v[3], v[4]
					local k = #out
					out[k + 1], out[k + 2], out[k + 3] = W(ax), y, W(az)
					out[k + 4], out[k + 5], out[k + 6], out[k + 7] = r, g, b, a
					out[k + 8], out[k + 9], out[k + 10] = W(bx), y, W(bz)
					out[k + 11], out[k + 12], out[k + 13], out[k + 14] = r, g, b, a
				end)
				buildat.set_line_geometry(plan_lines_node, out)
				plan_lines_node:GetComponent("CustomGeometry"):SetMaterial(0,
						S.electrical and E.top_materials.plan or flat_material)
			end
			plan_lines_node.enabled = true
		else
			plan_lines(line)
		end
	end
	-- An exported picture: the Electrical layer, and none of the selection,
	-- the pointer, the tools or the others
	if E.picturing then
		return E.elec_overlay(line, dashed)
	end
	local accent = magic.Color(1.0, 0.6, 0.1)
	-- **The selection's outlines, kept on a node** in the plan view while
	-- nothing is dragged ([FRAME_WORK]): a wall's outline three times over
	-- was some 60 sandboxed lines, over a millisecond a frame
	local sel_out, sel_kept
	if S.view == "2d" and not S.drag then
		local ks = {}
		for id, kind in pairs(S.sel) do
			ks[#ks + 1] = id .. kind
		end
		table.sort(ks)
		-- (dw.n: a group's dashed box is clipped to the dash window)
		local key = M.build_gen .. ":" .. (dw and dw.n or "") .. ":" ..
				mm_per_px() .. ":" .. y .. ":" .. tostring(S.electrical) .. ":" ..
				tostring(S.layout) .. ":" .. table.concat(ks, " ")
		sel_kept = key == M.sel_lines_key
		if not sel_kept then
			M.sel_lines_key, sel_out = key, {}
		end
		M.sel_lines_node.enabled = true
	else
		M.sel_lines_key = nil
	end
	local function sel(fn, ...)
		if sel_kept then
			return
		end
		sink = sel_out and function(ax, az, bx, bz, c)
			local k = #sel_out
			sel_out[k + 1], sel_out[k + 2], sel_out[k + 3] = W(ax), y, W(az)
			sel_out[k + 4], sel_out[k + 5], sel_out[k + 6], sel_out[k + 7] =
					c.r, c.g, c.b, 1
			sel_out[k + 8], sel_out[k + 9], sel_out[k + 10] = W(bx), y, W(bz)
			sel_out[k + 11], sel_out[k + 12], sel_out[k + 13], sel_out[k + 14] =
					c.r, c.g, c.b, 1
		end
		fn(...)
		sink = nil
	end
	for id, kind in pairs(S.sel) do
		if kind == "wall" and E.outlines[id] then
			local y0, y1 = wall_span(E.doc.ents[id].ints)
			sel(thick, E.outlines[id].pts, accent, S.view ~= "2d" and
					{W(y0) + 0.004, W(y1) + 0.004} or nil)
			-- The face it was selected by, brighter
			if S.sel_face[id] then
				draw_guide({hl = {{kind = "face", id = id, side = S.sel_face[id],
						col = magic.Color(1.0, 0.95, 0.4)}}}, P, line, outline)
			end
			local w = E.wall_data[id]
			world_label((w.ax + w.bx) / 2, 0, (w.az + w.bz) / 2,
					mm_text(geom.len(w.bx - w.ax, w.bz - w.az)))
		elseif kind == "room" and E.room_data[id] then
			sel(thick, E.room_data[id].pts, accent, S.sel_face[id] == "ceiling" and
					S.view ~= "2d" and {W(room_ceiling(E.doc.ents[id])) - 0.004} or nil)
			sel(outline, E.room_data[id].inner, magic.Color(0.2, 0.6, 1.0))
		elseif kind == "image" and E.image_data[id] then
			sel(thick, E.image_data[id].foot, accent)
		elseif kind == "instance" and E.inst_data[id] and not (S.alone and
				S.alone.tool == "profile") then
			-- (a profile's outline is its tool's to draw, [FP_PROFILE])
			-- simplified: a sphere's ([FP_ROUND_SHAPES]) its footprint's
			-- ellipse at its bottom and top, as a cylinder's
			local it = E.inst_data[id]
			sel(thick, it.plan or it.foot, accent, S.view ~= "2d" and
					{W(it.y0) + 0.004, W(it.y1) + 0.004} or nil)
		elseif kind == "ebox" and S.view ~= "2d" then
			-- [FP_ELEC_PICK_3D] A box's cuboid in 3D (the plan view's ring is
			-- tool_electrical.lua's)
			draw_guide({hl = {{kind = "ebox", id = id, col = accent}}}, P, line, outline)
		end
	end
	-- [FP_OBJ_GROUPS] A group selected whole, dashed round all of it
	if not sel_kept then
		for _, pts in ipairs(M.group_boxes()) do
			sel(dashed, pts, accent)
		end
	end
	if sel_out then
		buildat.set_line_geometry(M.sel_lines_node, sel_out)
		M.sel_lines_node:GetComponent("CustomGeometry"):SetMaterial(0,
				S.electrical and E.top_materials.sel or flat_material)
	end
	-- **The rooms on a dragged node, outlined** (a playtest, 2026-10-06)
	local dg = S.drag
	if dg and (dg.kind == "node" or dg.kind == "move" and next(dg.nodes)) then
		for id, r in pairs(E.room_data) do
			local e = E.doc.ents[id]
			for _, n in ipairs(e and e.lists.nodes or {}) do
				if (dg.kind == "node" and n == dg.id) or
						(dg.kind == "move" and dg.nodes[n]) then
					outline(r.pts, magic.Color(1.0, 0.8, 0.3))
					break
				end
			end
		end
	end
	-- The calibration's two points
	if S.calib then
		local c = S.calib
		for i, p in ipairs(c.pts) do
			debug:AddCross(P(p[1], p[2]), W(10 * mm_per_px()), accent, false)
			if i == 2 then
				line(c.pts[1][1], c.pts[1][2], p[1], p[2], accent)
			end
		end
	end
	-- A box's lamps, joined to it by dashed lines
	local cb = S.primary and E.doc.ents[S.primary]
	if cb and cb.type == "ebox" and #(cb.lists.lamps or {}) > 0 then
		local ax, az = E.electrical.box_xz(E.doc.ents, cb, geom)
		for _, l in ipairs(cb.lists.lamps) do
			local b = E.inst_data[l]
			if b then
				dashed({{ax, az}, {b.x, b.z}}, magic.Color(0.9, 0.7, 0.1))
			end
		end
	end
	-- [FP_VOXEL_ALONE] A volume on its own: its width, height and depth as
	-- lines along the edges from its corner nearest the camera, in place
	-- of the gaps to the walls
	local box = S.alone and M.voxel_size_box(S.alone.id)
	if box then
		local c = {}
		for a, k in ipairs({"x", "y", "z"}) do
			c[a] = math.abs(W(box[a]) - S.pos[k]) < math.abs(W(box[a + 3]) - S.pos[k])
					and box[a] or box[a + 3]
		end
		local sizes = {}
		for a = 1, 3 do
			local e = {c[1], c[2], c[3]}
			e[a] = c[a] == box[a] and box[a + 3] or box[a]
			local mid = {(c[1] + e[1]) / 2, (c[2] + e[2]) / 2, (c[3] + e[3]) / 2}
			sizes[a] = math.floor(math.abs(e[a] - c[a]) + 0.5)
			debug:AddLine(magic.Vector3(W(c[1]), W(c[2]), W(c[3])),
					magic.Vector3(W(e[1]), W(e[2]), W(e[3])), magic.Color(0.2, 0.6, 1.0), false)
			world_label(mid[1], mid[2], mid[3], mm_text(sizes[a]))
		end
		local t = string.format("%d x %d x %d mm", sizes[1], sizes[2], sizes[3])
		if M.alone_lines ~= t then
			M.alone_lines = t
			E.log:info("voxel alone: size lines " .. t)
		end
	else
		M.alone_lines = nil
	end
	-- The primary object's gaps to the walls (logged, as a count, when they
	-- change)
	local gaps = 0
	if S.primary and S.sel[S.primary] == "instance" and E.inst_data[S.primary] and
			not E.inst_data[S.primary].hosted and not S.drag and not S.alone then
		local it = E.inst_data[S.primary]
		for _, g in ipairs(wall_gaps(S.primary)) do
			if g.gap and g.gap > 0 then
				gaps = gaps + 1
				local ax, az = it.x + g.dir[1] * g.half, it.z + g.dir[2] * g.half
				local bx, bz = ax + g.dir[1] * g.gap, az + g.dir[2] * g.gap
				line(ax, az, bx, bz, magic.Color(0.2, 0.6, 1.0))
				world_label((ax + bx) / 2, 0, (az + bz) / 2, mm_text(g.gap))
			end
		end
	end
	if M.gaps_shown ~= gaps then
		M.gaps_shown = gaps
		E.log:info("fp gaps: " .. gaps .. " shown")
	end
	-- The lines a dragged node was straightened onto (M.angle_snap), each
	-- wall's angle and length on it
	if S.drag and S.drag.kind == "node" and S.drag.angle_lines and S.drag.x then
		local d = S.drag
		for _, c in ipairs(d.angle_lines) do
			dashed({{c.p[1], c.p[2]}, {d.x, d.z}}, magic.Color(1.0, 0.55, 0.1))
			local a = math.deg(math.atan2(d.z - c.p[2], d.x - c.p[1]))
			world_label((c.p[1] + d.x) / 2, 0, (c.p[2] + d.z) / 2,
					string.format("%d deg, ", math.floor((a % 360) + 0.5) % 360) ..
					mm_text(geom.len(d.x - c.p[1], d.z - c.p[2])))
		end
	end
	-- **A door, window or opening moved along its wall, or selected**
	-- (user; a playtest, 2026-10-06): what is left of the wall each way,
	-- from the hole's edge to the nearest wall meeting this one
	-- (M.opening_gaps), numbered as the panel's Gap fields are
	local dr = S.drag
	local shown = {}
	if dr and dr.kind == "move" and dr.moved and dr.inst then
		shown = dr.inst
	elseif not dr and S.primary and S.sel[S.primary] == "instance" then
		shown = {[S.primary] = true}
	end
	for id in pairs(shown) do
		local g = M.opening_gaps(id)
		local f = g and E.inst_data[id].frame
		for k = 1, g and 2 or 0 do
			local a, b = g[k].face, g[k].edge
			if (b - a) * (k == 1 and 1 or -1) > 0 then
				local t = (a + b) / 2
				local blue = magic.Color(0.2, 0.6, 1.0)
				line(f.ax + f.ux * a, f.az + f.uz * a, f.ax + f.ux * b,
						f.az + f.uz * b, blue)
				world_label(f.ax + f.ux * t, 0, f.az + f.uz * t,
						k .. ": " .. mm_text(math.abs(b - a)))
			end
		end
	end
	-- A new selection, by what is in it, for doc.merge_tag
	local ids = {}
	for id in pairs(S.tool == "node" and S.nodes or S.sel) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	local key = table.concat(ids, " ")
	if key ~= M.sel_key then
		M.sel_key, M.sel_gen = key, M.sel_gen + 1
	end
	-- **How far the selected thing has moved since it was selected** (user,
	-- 2026-10-06), by drags and the movement keys alike, in X and Z
	local pk = S.primary and S.sel[S.primary]
	local px, pz
	if pk then
		px, pz = M.sel_pos(S.primary, pk)
	end
	local so = M.sel_origin
	if not px then
		M.sel_origin = nil
	elseif not so or so.id ~= S.primary then
		M.sel_origin = {id = S.primary, x = px, z = pz}
	else
		local dx, dz = px - so.x, pz - so.z
		if math.abs(dx) >= 0.5 or math.abs(dz) >= 0.5 then
			-- Off the middle, where a wall's length and a door's gap are
			world_label(px, 0, pz + M.px(40), string.format("X %+d mm\nZ %+d mm",
					math.floor(dx + 0.5), math.floor(dz + 0.5)))
		end
	end
	E.elec_overlay(line, dashed)
	E.roof_overlay(line, dashed)
	-- The registered tools' own drawing
	local tl = S.tool and E.tools[S.tool]
	if tl and tl.overlay then
		tl.overlay(thick)
	end
	-- What the pointer is on
	draw_guide(S.guide, P, line, outline)
	-- The others: their cursors, their cameras, what they have selected
	-- (not in the server's camera's pictures, [FP_MCP])
	for _, o in pairs(E.camera and {} or E.doc.others) do
		local p = o.p and place.presence(o.p, true)
		if p and o.name then
			local col = user_color(o.name)
			local size = S.view == "2d" and W(10 * mm_per_px()) or 0.15
			if p.view == 1 then
				-- Their camera, as a small frustum where it is
				local ex = magic.Vector3(W(p.px), W(p.py), W(p.pz))
				local function at(fx, fy)
					local x, y, z = geom.rot(fx * 0.3, fy * 0.2, 0.5, p.pitch / 1000,
							p.yaw / 1000, 0)
					return magic.Vector3(ex.x + x, ex.y + y, ex.z + z)
				end
				local c = {at(-1, -1), at(1, -1), at(1, 1), at(-1, 1)}
				for i = 1, 4 do
					debug:AddLine(ex, c[i], col, false)
					debug:AddLine(c[i], c[i % 4 + 1], col, false)
				end
				world_label(p.px, S.view ~= "2d" and p.py or 0, p.pz, o.name)
			else
				debug:AddCross(P(p.cx, p.cz), size, col, false)
				world_label(p.cx, 0, p.cz, o.name)
			end
			for _, id in ipairs(p.sel) do
				if E.outlines[id] then
					outline(E.outlines[id].pts, col)
				elseif E.inst_data[id] then
					outline(E.inst_data[id].foot, col)
				elseif E.room_data[id] then
					outline(E.room_data[id].pts, col)
				end
			end
		end
	end
	-- Nodes, for the tools that pick them or snap to them. The Nodes, Wall
	-- and Room tools draw them 10x the Select tool's size with 3x its
	-- stroke ([FP_NODES]; user, 2026-10-07): three crosses a pixel apart
	-- along x = z, which puts each arm's lines side by side.
	-- simplified: in 3D "a pixel" is 1 cm whatever the distance
	-- [FP_NODES_SHOWN] Select too while its filter picks nodes, and the
	-- node a click acts on (the guide's, none on a touchscreen) in HOVER
	local big = S.tool == "node" or S.tool == "wall" or S.tool == "room" or
			S.tool == "select" and M.sel_filter().nodes
	local hover
	for _, h in ipairs(S.guide and S.guide.hl or {}) do
		hover = h.kind == "node" and h.id or hover
	end
	local said = tostring(big) .. " " .. tostring(hover)
	if S.tool and M.nodes_said ~= said then
		M.nodes_said = said
		E.log:info("fp nodes: " .. (big and "big" or "small") .. ", hover " ..
				tostring(hover or "none"))
	end
	if S.tool == "select" or big then
		local size = S.view == "2d" and W(6 * mm_per_px()) or 0.08
		local px = S.view == "2d" and mm_per_px() or 10
		local strokes = big and {-px, 0, px} or {0}
		if big then
			size = size * 10
		end
		-- (in the plan view those in it alone: a big plan's are thousands of
		-- debug lines a frame)
		local m = S.view == "2d" and 60 * mm_per_px() or math.huge
		-- [FP_RUNS3D_PERF] In 3D a line list (as Electrical's box labels),
		-- made again when what it shows may have changed: a debug cross a
		-- frame each was ~40 % of the 3D view's Lua
		-- (the others' drags move nodes: M.others_gen, editor.lua's others_changed)
		local out, key = S.view ~= "2d" and {}, M.build_gen .. ":" .. M.sel_gen .. ":" ..
				tostring(hover) .. ":" .. tostring(big) .. ":" .. tostring(S.layout) .. ":" ..
				tostring(M.others_gen)
		if out and not S.drag and key == M.crosses_key then
			out = nil
		end
		M.crosses_key = out ~= false and key or nil
		for _, n in ipairs((S.view == "2d" or out) and of_type("node") or {}) do
			local x, z = node_pos(n.id)
			local shown = math.abs(x - S.cx) <= hx + m and math.abs(z - S.cz) <= hz + m
			local col, cr, cg, cb
			if shown then
				col = n.id == hover and E.HOVER or (S.sel[n.id] or S.nodes[n.id]) and accent or
						NODE_COL
				if out then
					cr, cg, cb = col.r, col.g, col.b
				end
			end
			for _, d in ipairs(shown and strokes or {}) do
				if out then
					-- (Urho3D's AddCross: a line along each axis)
					local cx, cz, h = W(x + d), W(z + d), size / 2
					for _, a in ipairs({{h, 0, 0}, {0, h, 0}, {0, 0, h}}) do
						for _, v in ipairs({{cx - a[1], y - a[2], cz - a[3]},
								{cx + a[1], y + a[2], cz + a[3]}}) do
							local k = #out
							out[k + 1], out[k + 2], out[k + 3] = v[1], v[2], v[3]
							out[k + 4], out[k + 5], out[k + 6], out[k + 7] = cr, cg, cb, 1
						end
					end
				else
					debug:AddCross(P(x + d, z + d), size, col, S.view ~= "2d")
				end
			end
		end
		if out then
			M.crosses_n, E.lines3d_made = #out, (E.lines3d_made or 0) + 1
			if #out > 0 then
				buildat.set_line_geometry(M.crosses_node, out)
				M.crosses_node:GetComponent("CustomGeometry"):SetMaterial(0, E.lines3d_material)
			end
		end
		M.crosses_node.enabled = out ~= false and M.crosses_n > 0
	else
		M.crosses_node.enabled, M.crosses_key = false, nil
	end
	-- The box being dragged out, and a box's footprint being drawn
	local d = S.drag
	if d and d.kind == "box" and S.view == "2d" then
		local w, h = screen_size()
		local function pz(px, py)
			return S.cx + (px / w - 0.5) * S.span * w / h,
					S.cz - (py / h - 0.5) * S.span
		end
		local ax, az = pz(E.world_xy(S.press.mx, S.press.my))
		local bx, bz = pz(E.world_xy(S.mx, S.my))
		outline({{ax, az}, {bx, az}, {bx, bz}, {ax, bz}}, accent)
	elseif d and d.kind == "footprint" and S.shape == "curtain" then
		-- [FP_CURTAIN] its rail, off the walls
		local r = d.rail or {d.x0, d.z0, d.x1, d.z1}
		local x0, z0, x1, z1 = r[1], r[2], r[3], r[4]
		line(x0, z0, x1, z1, accent)
		world_label(x1, 0, z1, mm_text(geom.len(x1 - x0, z1 - z0)))
	elseif d and d.kind == "footprint" then
		outline({{d.x0, d.z0}, {d.x1, d.z0}, {d.x1, d.z1}, {d.x0, d.z1}},
				accent)
		world_label(d.x1, 0, d.z1, mm_text(math.abs(d.x1 - d.x0)) .. " x " ..
				mm_text(math.abs(d.z1 - d.z0)))
	end
	-- What the wall and room tools would do on a click
	if (S.tool == "wall" or S.tool == "room") and not over_ui() then
		local from = S.draw or (S.corners and S.corners[#S.corners])
		local x, z, ref = snapped_point(from)
		if x then
			local col = ref.node and magic.Color(0.1, 0.8, 0.2) or ref.edge and
					magic.Color(0.9, 0.3, 0.9) or E.PLACE
			local size = S.view == "2d" and W(8 * mm_per_px()) or 0.12
			debug:AddCross(P(x, z), size, col, false)
			-- (a node's a square round it too: its green near the free point's)
			if ref.node then
				local h = S.view == "2d" and 6 * mm_per_px() or 60
				for _, s in ipairs({{-h, -h, h, -h}, {h, -h, h, h}, {h, h, -h, h},
						{-h, h, -h, -h}}) do
					line(x + s[1], z + s[2], x + s[3], z + s[4], col)
				end
			end
			if S.corners then
				for i = 2, #S.corners do
					line(S.corners[i - 1].x, S.corners[i - 1].z,
							S.corners[i].x, S.corners[i].z, accent)
				end
				line(S.corners[1].x, S.corners[1].z, x, z,
						magic.Color(0.9, 0.6, 0.3, 0.5))
			end
			if from then
				line(from.x, from.z, x, z, accent)
				local l = geom.len(x - from.x, z - from.z)
				world_label(x, 0, z, S.typed ~= "" and S.typed .. "_ mm" or
						mm_text(l))
			end
		end
	end
end

return draw_overlay
end
-- vim: set noet ts=4 sw=4:
