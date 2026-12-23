-- Buildat: apps/floorplanner/main/client_lua/tool_trim.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_TRIMS] Trims**: a definition of kind 12, a cross-section (its
-- lists.pts as a profile's, x out from the face it is on, y along the
-- face away from the edge it starts at: the floor for a skirting, the
-- ceiling for a moulding, the opening for a casing) swept along a room's
-- skirting and moulding (rebuild.lua) and round an opening (its casings,
-- build_hosted), mitred where today's boxes mitre and a casing's corners
-- at 45. Here: the outline and its sweep, the panels' trim choices, the
-- Trim tool (its palette the plan's trims; a click on a wall face the
-- room's skirting or moulding, the face's lower or upper half, Alt+click
-- that face's own; on a casing its definition's) and the outline edited
-- in tool_profile.lua's alone view.
return function(E)
local S, M, geom, magic, W = E.S, E.M, E.geom, E.magic, E.W
local panel, send, refresh_panels, log = E.panel, E.send, E.refresh_panels, E.log
local KIND = E.KIND

-- The ints that name a trim, for copying ([FP_TRIMS]): a room's, a wall
-- face's, an opening definition's
E.TRIM_REFS = {skirt_trim = true, mould_trim = true, skirt_trim_left = true,
	skirt_trim_right = true, mould_trim_left = true, mould_trim_right = true,
	trim_prof = true, trim_out_prof = true}

-- A trim's outline and its entity, or nil when id is none. Made again
-- only when its points change (a pick asks for each opening's, pick.lua):
-- cache[id] {key = its points as text, pts}, the sweep's triangles kept
-- in pts (pts.tris)
local cache = {}
function E.trim_pts(id)
	local e = E.doc.ents[id or 0]
	if not (e and e.type == "definition" and e.ints.kind == KIND.trim) then
		cache[id or 0] = nil
		return nil
	end
	local key = table.concat(e.lists.pts or {}, ",")
	local c = cache[id]
	if not (c and c.key == key) then
		local pts = E.profile_points(id)
		c = {key = key, pts = #pts >= 3 and pts or nil}
		cache[id] = c
	end
	return c.pts, e
end

-- Its depth (x) and width (y) out from 0, at least 1
function E.trim_extent(pts)
	local x, y = 1, 1
	for _, p in ipairs(pts) do
		x, y = math.max(x, p[1]), math.max(y, p[2])
	end
	return x, y
end

-- An opening definition's (ints) casing on its room face, or with out its
-- outer face ([FP_WINDOWS_FI]): its width out from the opening, its depth
-- out from the wall, and its trim's outline (nil: a box)
function E.casing_size(p, out)
	local pts = E.trim_pts(out and p.trim_out_prof or p.trim_prof)
	if pts then
		local x, y = E.trim_extent(pts)
		return y, x, pts
	end
	if out then
		return p.trim_out, p.trim_out_depth
	end
	return p.trim, p.trim_depth
end

-- A casing's palette entry (definition ints; back: its other face's, a
-- window's outside): its own, else its trim's (a window's outer one's
-- outside), 0 none (then the frame's). On M: editor.lua's part_mat, above
-- E, reports it
function M.casing_mat(p, back)
	local own = back and p.mat_trim_back or p.mat_trim
	if own ~= 0 then
		return own
	end
	local pts, te = E.trim_pts(back and p.kind == KIND.window and p.trim_out_prof or
			p.trim_prof)
	return pts and te.ints.mat or 0
end

-- **The sweep**: pts (mm) at o (mm, in g's frame) along u, its x along n
-- and its y along v (unit vectors, {x, y, z}); a point x, y from st(x, y)
-- to en(x, y) mm along u, so a mitre is a start or end that goes with x
-- or y. With on_edge its edge along the edge (y 0) lies on the floor or
-- the ceiling and is not drawn; a casing's faces the opening, drawn. The
-- one along the face (x 0) is drawn, for the see-through walls
-- (elec_runs3d.lua). Both ends capped.
-- simplified: flat shaded, a rounded outline in facets (the triangles take
-- one normal; the upgrade a vertex normal each)
function E.trim_sweep(g, pts, o, u, n, v, st, en, col, on_edge)
	local function P(x, y, t)
		return E.V3(W(o.x + n.x * x + v.x * y + u.x * t),
				W(o.y + n.y * x + v.y * y + u.y * t),
				W(o.z + n.z * x + v.z * y + u.z * t))
	end
	local a, b = {}, {}
	for k, p in ipairs(pts) do
		a[k], b[k] = P(p[1], p[2], st(p[1], p[2])), P(p[1], p[2], en(p[1], p[2]))
	end
	local out = geom.is_ccw(pts) and 1 or -1
	for i = 1, #pts do
		local j = i % #pts + 1
		local p, q = pts[i], pts[j]
		local dx, dy = q[1] - p[1], q[2] - p[2]
		local l = geom.len(dx, dy)
		if l > 0.01 and not (on_edge and p[2] == 0 and q[2] == 0) then
			-- (outward of a counter-clockwise outline is to the right)
			local ox, oy = out * dy / l, -out * dx / l
			local nn = E.V3(n.x * ox + v.x * oy, n.y * ox + v.y * oy, n.z * ox + v.z * oy)
			E.tri(g, a[i], a[j], b[j], nn, col)
			E.tri(g, a[i], b[j], b[i], nn, col)
		end
	end
	pts.tris = pts.tris or geom.triangulate(pts)
	local back, front = E.V3(-u.x, -u.y, -u.z), E.V3(u.x, u.y, u.z)
	for _, t in ipairs(pts.tris) do
		E.tri(g, a[t[1]], a[t[2]], a[t[3]], back, col)
		E.tri(g, b[t[1]], b[t[2]], b[t[3]], front, col)
	end
end

-- **A casing** round an opening w = 2 hw wide from y0 to y1 (its part's
-- frame: x along the wall, y up), on the face at z, out to nz (1 or -1):
-- its sides and head, and with bottom its sill's, mitred at 45; the sides
-- without one stand on y0. Its length the pieces' outer edges', mm.
function E.trim_casing(g, pts, hw, y0, y1, z, nz, bottom, col)
	local X, Y = E.V3(1, 0, 0), E.V3(0, 1, 0)
	local n = E.V3(0, 0, nz)
	local _, wy = E.trim_extent(pts)
	local function mitre(_, y) return -y end
	local function stand() return 0 end
	local function side_end(_, y) return y1 - y0 + y end
	local function across(_, y) return 2 * hw + y end
	local len = 2 * (y1 - y0 + wy + (bottom and wy or 0)) + 2 * (hw + wy) *
			(bottom and 2 or 1)
	for _, s in ipairs({-1, 1}) do
		E.trim_sweep(g, pts, E.V3(s * hw, y0, z), Y, n, E.V3(s, 0, 0),
				bottom and mitre or stand, side_end, col)
	end
	E.trim_sweep(g, pts, E.V3(-hw, y1, z), X, n, Y, mitre, across, col)
	if bottom then
		E.trim_sweep(g, pts, E.V3(-hw, y0, z), X, n, E.V3(0, -1, 0), mitre, across,
				col)
	end
	return len
end

-- **A trim's choice** in a panel: a dropdown of the plan's trims after
-- first ({text, 0}: a box, the room's, ...); on_set(id)
function E.trim_choice(props, label, cur, first, on_set)
	local choices = {first}
	for _, e in ipairs(E.doc.of_type("definition")) do
		if e.ints.kind == KIND.trim then
			choices[#choices + 1] = {e.strs.name ~= "" and e.strs.name or "Trim " .. e.id,
					e.id}
		end
	end
	panel.dropdown(props, label, choices, cur, on_set)
end

--
-- The Trim tool
--
-- S.trim: the trim it puts (0 a box); S.trim_face: a click is a face's
-- own, as Alt+click (on a touchscreen, which has no Alt)
local function trims()
	local list = {}
	for _, e in ipairs(E.doc.of_type("definition")) do
		if e.ints.kind == KIND.trim then
			list[#list + 1] = e
		end
	end
	return list
end

local function name_of(e)
	return e.strs.name ~= "" and e.strs.name or "Trim " .. e.id
end

-- The room whose face of wall id is side ("left", "right"): the smallest
-- it faces into, the one under the pointer (rebuild.lua's M.face_rooms;
-- a bigger one's trim runs on where the smallest has none of the kind)
local function room_of_face(id, side)
	local fr = M.face_rooms()[id .. side]
	return fr and fr.room
end

local function set(id, ints, what)
	log:info("fp trim: " .. what)
	send({{op = "set", ent = {id = id, ints = ints}}})
end

E.tools.trim = {
	label = "Trim",
	press = function()
		local s = E.pick_surface()
		if not (s and E.doc.can("edit")) then
			return
		end
		local tid = S.trim or 0
		if s.kind == "instance" and (s.side == "mat_trim" or s.side == "mat_trim_back") then
			-- A casing: its definition's, a window's outer one by its face
			local def = E.doc.ents[s.id].ints.def
			local f = s.side == "mat_trim_back" and E.doc.ents[def].ints.kind ==
					KIND.window and "trim_out_prof" or "trim_prof"
			set(def, {[f] = tid}, "definition " .. def .. " " .. f .. " " .. tid)
		elseif s.kind == "wall" and (s.side == "left" or s.side == "right") then
			-- The face's lower half its skirting, the upper its moulding
			-- (the plan view's always the skirting)
			local w = E.doc.ents[s.id].ints
			local kind = "skirt"
			if S.view ~= "2d" and s.t then
				local o, d = E.cursor_ray()
				local y0, y1 = E.wall_span(w)
				kind = (o.y + d.y * s.t) * 1000 > (y0 + y1) / 2 and
						"mould" or "skirt"
			end
			local alt = S.trim_face or magic.input:GetKeyDown(magic.KEY_LALT) or
					magic.input:GetKeyDown(magic.KEY_RALT)
			local rid = room_of_face(s.id, s.side)
			if alt then
				set(s.id, {[kind .. "_trim_" .. s.side] = tid, [kind .. "_none_" .. s.side] = 0},
						"wall " .. s.id .. " " .. kind .. "_trim_" .. s.side .. " " .. tid)
			elseif rid then
				-- (the room's other faces take it; this one has none where its
				-- wall does not reach the floor or the room's ceiling)
				local y0, y1 = E.wall_span(w)
				local c0 = E.room_ceiling(E.doc.ents[rid])
				if kind == "skirt" and y0 > 0 or
						kind == "mould" and not (y0 < c0 and c0 <= y1) then
					E.doc.notice(kind == "skirt" and
							"This wall does not reach the floor: no skirting on it" or
							"This wall does not reach the room's ceiling: no moulding on it",
							nil, true)
				end
				set(rid, {[kind .. "_trim"] = tid}, "room " .. rid .. " " .. kind ..
						"_trim " .. tid)
			else
				E.doc.notice("No room on that face: Alt+click gives the face its own")
			end
		end
	end,
	guide = function(g)
		g.left = "a wall face: its room's skirting (lower half) or moulding " ..
				"(upper); a door's or window's trim: its definition's"
		g.note = (S.touch and "" or "Alt+click: that face only" ..
				((S.trim or 0) == 0 and " (Plain box: as the room)" or "") .. "; ") ..
				"the palette: the trim put"
	end,
}

-- A new trim: a rectangle 15 x 60, its name the next free number's
local function new_trim()
	local ph = E.doc.placeholder()
	send({{op = "create", ent = {id = ph, type = "definition",
			ints = {kind = KIND.trim}, strs = {name = "Trim " .. (#trims() + 1)},
			lists = {pts = {0, 0, 15, 0, 15, 60, 0, 60}}}}}, function(err)
		if err == "" then
			S.trim = S.real[ph]
			log:info("fp trim: new " .. S.trim)
			refresh_panels()
		end
	end)
end

-- **Its outline edited** in the alone view ([FP_VOXEL_ALONE]) with
-- tool_profile.lua's Outline tool: no instance, so its place is made up
-- here (S.alone.trim; E.trim_it), the face (x 0) and the edge (y 0)
-- drawn as references
function E.trim_it(id)
	local x0, y0, x1, y1 = E.profile_extent(id)
	local lift = 1000
	return {ox = 0, oy = lift, oz = 0, x = (x0 + x1) / 2, y = lift + (y0 + y1) / 2,
		z = 0, ex = math.max(x1 - x0, 60), ey = math.max(y1 - y0, 60), ez = 0,
		trim = true}
end

function E.trim_edit(id)
	if M.leave_alone and S.alone then
		M.leave_alone()
	end
	S.trim = id
	S.sel, S.sel_face, S.primary = {}, {}, nil
	E.set_tool("profile")
	M.enter_alone(id, true)
	if S.alone then
		S.yaw, S.pitch = 0, 0
	end
	refresh_panels()
end

-- **Its palette**: the trims, the one put lit (a box first); New, and the
-- lit one's name, material and outline (its outline edited: the outline
-- editor's panel, tool_profile.lua's M.outline_props)
function E.trim_palette(win)
	local w = win
	panel.label(w, "Trims: what a click puts")
	local cur = S.trim or 0
	-- (a face's own 0 is as its room's: one face only puts that)
	panel.keep(function() return panel.button(w, S.trim_face and "As the room" or
			"Plain box (the room's H x D)",
			function()
		S.trim = 0
		refresh_panels()
	end, cur == 0) end)
	for _, e in ipairs(trims()) do
		local tw, th = E.trim_extent(E.profile_points(e.id))
		panel.keep(function() return panel.button(w, name_of(e) .. "  " .. th .. " x " ..
				tw .. " mm", function()
			S.trim = e.id
			refresh_panels()
		end, cur == e.id) end)
	end
	if S.touch then
		panel.check(w, "One face only (as Alt+click)", S.trim_face == true, function()
			S.trim_face = not S.trim_face
			refresh_panels()
		end)
	end
	local r = panel.row(w)
	panel.button(r, "New", new_trim)
	local e = E.doc.ents[cur]
	if not (e and e.type == "definition" and e.ints.kind == KIND.trim) then
		return
	end
	panel.button(r, "Edit outline", function() E.trim_edit(e.id) end)
	panel.button(r, "Delete", function()
		send({{op = "delete", ent = {id = e.id}}}, function(err)
			if err == "" then
				S.trim = 0
				refresh_panels()
			end
		end)
	end)
	panel.field(w, "Name", e.strs.name, function(t)
		send({{op = "set", ent = {id = e.id, strs = {name = t}}}})
	end, 120, true)
	local mats = {{"its room's or opening's", 0}}
	for _, p in ipairs(E.doc.of_type("palette")) do
		mats[#mats + 1] = {p.strs.name, p.id}
	end
	panel.dropdown(w, "Material", mats, e.ints.mat, function(v)
		send({{op = "set", ent = {id = e.id, ints = {mat = v}}}})
	end)
	panel.label(w, string.format("Outline %d x %d mm (wide x deep), %d points",
			e.ints.h, e.ints.w, math.floor(#e.lists.pts / 2)))
end

-- For a check: "event fp_trim pick <name|0>", the Trim tool and that trim
-- put; "edit <name>", its outline edited; "pts <name> x y ...", that
-- trim's outline set; "lroom", an L-shaped room east of the others, x
-- 5000-8000, z 0-3000 less its x < 6500, z > 1500 quarter (its outer
-- corner at 6500, 1500), 100 mm walls round it a->b counter-clockwise from
-- 5000, 0, its skirting and moulding in "Skirt red" when there is one, a
-- 1200 x 1200 window at sill 900 in its east wall's middle; "inner"
-- ([FP_TRIMS_ROOM_WALLS]), a room x 9000-13000, z 0-4000 with its ceiling
-- at 2400, its skirting "Skirting 12 x 58, rounded" in "Skirt red", its
-- moulding "Cove moulding 40" in "Skirt blue", 100 mm walls a->b: its
-- south, east, north-east to a node at 11500, 4000 and north-west from it
-- (its outline's), its west edge two from 9000, 4000 by 9000, 2000 (not
-- its node), one standing free at x 10000 from z 800 to 2200, one hung
-- 600 from the plan's ceiling at z 1500 from x 11000 to 12500, one from
-- the north node to 11500, 3000 (a T), logged "fp_trim: inner <err> room
-- <id> walls <ids>" in that order; "nest", east of it a hall x
-- 14000-20000, z 0-4000 as the inner room (its ceiling, trims, 100 mm
-- walls a->b round it, the south one split at x 15500, not its node), an
-- entry x 14000-15500, z 0-1500 in it with the moulding only, walls
-- standing in the hall: 100 from 16000, 2000 to 17000, 2001 and 150 on
-- to 18000, 2000; 100 from 16000, 3000 to 17000, 3000 and 1000 high on
-- at 45 degrees to 17707, 3707; 100 from 19000, 3000 to the north wall's
-- face (19000, 3950, no node), logged "fp_trim: nest <err> rooms <hall>
-- <entry> walls <ids>" in that order; "room <kind>
-- <name|0>", every room's skirting or moulding; "def <door|window>
-- <in|out> <name|0>", every door's or window's definition's trim (in its
-- colour "Skirt blue" when there is one); "split <wall> <name>", the
-- wall's b node 1 mm north and a copy of that trim (as a paste makes it,
-- the same name) its left face's skirting; "tmat <name> <entry>", that
-- trim's material, every door's and window's mat_trim and mat_trim_back
-- 0; "dump": each face's skirting or
-- moulding "fp_trim: face <room> <kind> <wall> <side> trim <id> pieces <n>
-- len <mm> from <x> <z> to <x> <z>" (its run's ends at the face), each
-- trim "fp_trim: trim <id> <name>", each casing "fp_trim:
-- casing <inst> <trim> len <mm>", then "fp_trim: end"
magic.SubscribeToEvent("command_seq:fp_trim", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local function by_name(s)
		for _, e in ipairs(trims()) do
			if name_of(e) == s:gsub("_", " ") then
				return e.id
			end
		end
		return 0
	end
	local function entry(name)
		for _, p in ipairs(E.doc.of_type("palette")) do
			if p.strs.name == name then
				return p.id
			end
		end
		return 0
	end
	if a[1] == "pick" then
		E.set_tool("trim")
		S.trim = by_name(a[2])
		refresh_panels()
		log:info("fp_trim: picked " .. S.trim)
	elseif a[1] == "edit" then
		E.trim_edit(by_name(a[2]))
	elseif a[1] == "pts" then
		local l = {}
		for k = 3, #a do
			l[#l + 1] = tonumber(a[k])
		end
		send({{op = "set", ent = {id = by_name(a[2]), lists = {pts = l}}}}, function(err)
			log:info("fp_trim: pts " .. (err == "" and "set" or err))
		end)
	elseif a[1] == "lroom" then
		local white, n, ops = E.doc.of_type("palette")[1].id, {}, {}
		for k, p in ipairs({{5000, 0}, {8000, 0}, {8000, 3000}, {6500, 3000},
				{6500, 1500}, {5000, 1500}}) do
			n[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
					ints = {x = p[1], z = p[2]}}}
		end
		local w, def = {}, E.doc.placeholder()
		for k = 1, 6 do
			w[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = w[k], type = "wall",
					ints = {a = n[k], b = n[k % 6 + 1], thickness = 100, mat_left = white,
					mat_right = white}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = def, type = "definition",
				ints = {kind = KIND.window, w = 1200, h = 1200, mat = white, leaf = 1}}}
		ops[#ops + 1] = {op = "create", ent = {id = E.doc.placeholder(),
				type = "instance", ints = {def = def, host = w[2], along = 1500, sill = 900}}}
		ops[#ops + 1] = {op = "create", ent = {id = E.doc.placeholder(), type = "room",
				ints = {mat_floor = white, mat_ceiling = white, mat_skirt = entry("Skirt red"),
				mat_mould = entry("Skirt red")}, strs = {name = "L"},
				lists = {nodes = n}}}
		send(ops, function(err) log:info("fp_trim: lroom " .. err) end)
	elseif a[1] == "inner" then
		local white, n, ops = E.doc.of_type("palette")[1].id, {}, {}
		for k, p in ipairs({{9000, 0}, {13000, 0}, {13000, 4000}, {11500, 4000},
				{9000, 4000}, {9000, 2000}, {10000, 800}, {10000, 2200}, {11000, 1500},
				{12500, 1500}, {11500, 3000}}) do
			n[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
					ints = {x = p[1], z = p[2]}}}
		end
		local w, rm = {}, E.doc.placeholder()
		for k, ab in ipairs({{1, 2}, {2, 3}, {3, 4}, {4, 5}, {5, 6}, {6, 1}, {7, 8},
				{9, 10}, {4, 11}}) do
			w[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = w[k], type = "wall",
					ints = {a = n[ab[1]], b = n[ab[2]], thickness = 100, mat_left = white,
					mat_right = white, hang = k == 8 and 1 or 0, height = k == 8 and 600 or 0}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = rm, type = "room",
				ints = {mat_floor = white, mat_ceiling = white, ceiling = 2400,
				skirt_trim = by_name("Skirting_12_x_58,_rounded"),
				mould_trim = by_name("Cove_moulding_40"), mat_skirt = entry("Skirt red"),
				mat_mould = entry("Skirt blue")}, strs = {name = "Inner"},
				lists = {nodes = {n[1], n[2], n[3], n[4], n[5]}}}}
		send(ops, function(err)
			for k = 1, #w do
				w[k] = S.real[w[k]] or 0
			end
			log:info("fp_trim: inner " .. err .. " room " .. tostring(S.real[rm]) .. " walls " ..
					table.concat(w, " "))
		end)
	elseif a[1] == "nest" then
		local white, n, ops = E.doc.of_type("palette")[1].id, {}, {}
		for k, p in ipairs({{14000, 0}, {15500, 0}, {20000, 0}, {20000, 4000}, {14000, 4000},
				{15500, 1500}, {14000, 1500}, {16000, 2000}, {17000, 2001}, {18000, 2000},
				{16000, 3000}, {17000, 3000}, {17707, 3707}, {19000, 3000}, {19000, 3950}}) do
			n[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
					ints = {x = p[1], z = p[2]}}}
		end
		local w, rm = {}, {E.doc.placeholder(), E.doc.placeholder()}
		for k, ab in ipairs({{1, 2}, {2, 3}, {3, 4}, {4, 5}, {5, 1}, {8, 9}, {9, 10},
				{11, 12}, {12, 13}, {14, 15}}) do
			w[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = w[k], type = "wall",
					ints = {a = n[ab[1]], b = n[ab[2]], thickness = k == 7 and 150 or 100,
					mat_left = white, mat_right = white, height = k == 9 and 1000 or 0}}}
		end
		for k, nodes in ipairs({{n[1], n[3], n[4], n[5]}, {n[1], n[2], n[6], n[7]}}) do
			ops[#ops + 1] = {op = "create", ent = {id = rm[k], type = "room",
					ints = {mat_floor = white, mat_ceiling = white, ceiling = 2400,
					skirt_trim = k == 1 and by_name("Skirting_12_x_58,_rounded") or 0,
					mould_trim = by_name("Cove_moulding_40"), mat_skirt = entry("Skirt red"),
					mat_mould = entry("Skirt blue")}, strs = {name = k == 1 and "Hall" or "Entry"},
					lists = {nodes = nodes}}}
		end
		send(ops, function(err)
			for k = 1, #w do
				w[k] = S.real[w[k]] or 0
			end
			log:info("fp_trim: nest " .. err .. " rooms " .. tostring(S.real[rm[1]]) .. " " ..
					tostring(S.real[rm[2]]) .. " walls " .. table.concat(w, " "))
		end)
	elseif a[1] == "room" then
		local ops = {}
		for _, r in ipairs(E.doc.of_type("room")) do
			ops[#ops + 1] = {op = "set", ent = {id = r.id, ints = {[a[2] .. "_trim"] =
					by_name(a[3])}}}
		end
		send(ops, function(err) log:info("fp_trim: room " .. (err == "" and "set" or err)) end)
	elseif a[1] == "def" then
		local ops = {}
		for _, e in ipairs(E.doc.of_type("definition")) do
			if e.ints.kind == KIND[a[2]] then
				ops[#ops + 1] = {op = "set", ent = {id = e.id, ints = {
						[a[3] == "out" and "trim_out_prof" or "trim_prof"] = by_name(a[4]),
						[a[3] == "out" and "mat_trim_back" or "mat_trim"] = entry("Skirt blue")}}}
			end
		end
		send(ops, function(err) log:info("fp_trim: def " .. (err == "" and "set" or err)) end)
	elseif a[1] == "split" then
		local w, t = E.doc.ents[tonumber(a[2])], E.doc.ents[by_name(a[3])]
		local n = E.doc.ents[w.ints.b]
		local ph = E.doc.placeholder()
		send({{op = "create", ent = {id = ph, type = "definition", ints = {kind = KIND.trim,
				mat = t.ints.mat}, strs = {name = t.strs.name}, lists = {pts = t.lists.pts}}}},
				function()
			send({{op = "set", ent = {id = n.id, ints = {z = n.ints.z + 1}}},
				{op = "set", ent = {id = w.id, ints = {skirt_trim_left = S.real[ph]}}}},
					function(err)
				log:info("fp_trim: split " .. (err == "" and S.real[ph] or err))
			end)
		end)
	elseif a[1] == "tmat" then
		local ops = {{op = "set", ent = {id = by_name(a[2]), ints = {mat = entry(a[3]:gsub("_", " "))}}}}
		for _, e in ipairs(E.doc.of_type("definition")) do
			if e.ints.kind == KIND.door or e.ints.kind == KIND.window then
				ops[#ops + 1] = {op = "set", ent = {id = e.id, ints = {mat_trim = 0, mat_trim_back = 0}}}
			end
		end
		send(ops, function(err) log:info("fp_trim: tmat " .. (err == "" and "set" or err)) end)
	elseif a[1] == "dump" then
		for rid, faces in pairs(E.skirting or {}) do
			for _, f in ipairs(faces) do
				log:info(string.format("fp_trim: face %d %s %d %s trim %d pieces %d len %d " ..
						"from %d %d to %d %d", rid, f.kind, f.wall, f.side, f.trim, f.pieces,
						math.floor(f.len + 0.5), f.from[1], f.from[2], f.to[1], f.to[2]))
			end
		end
		for _, e in ipairs(trims()) do
			log:info("fp_trim: trim " .. e.id .. " " .. name_of(e))
		end
		for _, c in ipairs(E.casings or {}) do
			log:info(string.format("fp_trim: casing %d %d len %d", c.inst, c.trim,
					math.floor(c.len + 0.5)))
		end
		log:info("fp_trim: end")
	end
end)
end
-- vim: set noet ts=4 sw=4:
