-- Buildat: apps/floorplanner/main/client_lua/objgroup.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **Object groups** ([FP_OBJ_GROUPS]): free objects (boxes, voxel
-- volumes, stairs; not doors, windows or electrical) that move as one.
-- A group is an "objgroup" entity listing its members (main.cpp). A click
-- on a member selects them all, so everything the selection does --
-- moves by drag and key, turns, copies, delete, undo -- takes the whole
-- group; a double click or Alt+click takes the member alone. Ctrl+G
-- groups the selection, Ctrl+Shift+G ungroups it.
-- simplified: no groups in groups (grouping takes members out of the
-- groups they were in); a group turns as any selection does, about its
-- members' middle and by yaw only
return function(E)
local S, M, magic = E.S, E.M, E.magic
local function doc()
	return E.doc
end

-- The objgroup entities
local function groups()
	return doc().of_type("objgroup")
end

-- How a click on t takes it alone, not its group: "double" (a second
-- click on it soon), "alt" or nil (a lamp's linking's too, [FP_LAMP_BOXES])
local last_click
function M.click_alone(t)
	local now = buildat.get_time_us()
	local double = last_click and last_click.id == t.id and
			now - last_click.t < 400000
	last_click = {id = t.id, t = now}
	return double and "double" or (magic.input:GetKeyDown(magic.KEY_LALT) or
			magic.input:GetKeyDown(magic.KEY_RALT)) and "alt" or nil
end

-- The ids a click on target t selects: all its group's members, or t
-- alone on a double click on it or with Alt held. ([FP_REVIEW_0814] took
-- only the members Select's filter takes; the user reversed that,
-- 2026-12-18: a group of objects and lamps picked by "Objects" was
-- selected in part, which is no group, so its panel had none of the
-- group's fields. A member the filter takes takes its whole group.)
function M.group_click(t)
	local alone = M.click_alone(t)
	if t.kind ~= "instance" or alone then
		return {t.id}
	end
	for _, g in ipairs(groups()) do
		for _, m in ipairs(g.lists.members) do
			if m == t.id then
				return g.lists.members
			end
		end
	end
	return {t.id}
end

-- Every group with a member in sel, whole in it (a box selection; and
-- Select's filter changed, pick.lua's M.sel_drop_filtered)
function M.group_whole(sel)
	for _, g in ipairs(groups()) do
		local any = false
		for _, m in ipairs(g.lists.members) do
			any = any or sel[m] == "instance"
		end
		for _, m in ipairs(any and g.lists.members or {}) do
			sel[m] = "instance"
		end
	end
end

-- The free objects selected, sorted
local function free_selected()
	local ids = {}
	for id, kind in pairs(S.sel) do
		local e = kind == "instance" and doc().ents[id]
		if e and e.ints.host == 0 then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	return ids
end

-- The group the selection is, whole and alone, or nil
local function sel_group()
	local ids = free_selected()
	local n = 0
	for _ in pairs(S.sel) do
		n = n + 1
	end
	for _, g in ipairs(groups()) do
		local m = g.lists.members
		if #m == n and #ids == n then
			local all = true
			for _, id in ipairs(m) do
				all = all and S.sel[id] ~= nil
			end
			if all then
				return g
			end
		end
	end
end

function M.group_selected()
	local ids = free_selected()
	if #ids < 2 then
		doc().notice("Select two objects or more to group (doors and windows " ..
				"are not grouped)", "error")
		return
	elseif sel_group() then
		doc().notice("That is a group already", "error")
		return
	end
	local new, ops = {}, {}
	for _, id in ipairs(ids) do
		new[id] = true
	end
	-- Out of the groups they were in; one left alone is no group
	for _, g in ipairs(groups()) do
		local left, hit = {}, false
		for _, m in ipairs(g.lists.members) do
			if new[m] then
				hit = true
			else
				left[#left + 1] = m
			end
		end
		if hit and #left >= 2 then
			ops[#ops + 1] = {op = "set", ent = {id = g.id, lists = {members = left}}}
		elseif hit then
			ops[#ops + 1] = {op = "delete", ent = {id = g.id}}
		end
	end
	ops[#ops + 1] = {op = "create", ent = {id = doc().placeholder(),
			type = "objgroup", lists = {members = ids}}}
	doc().say = "Grouped " .. #ids .. " objects"
	E.send(ops, function(err)
		if err == "" then
			E.log:info("fp objgroup: grouped " .. #ids)
			M.refresh_panels()
		end
	end)
end

function M.ungroup_selected()
	local ops = {}
	for _, g in ipairs(groups()) do
		for _, m in ipairs(g.lists.members) do
			if S.sel[m] then
				ops[#ops + 1] = {op = "delete", ent = {id = g.id}}
				break
			end
		end
	end
	if #ops == 0 then
		doc().notice("No group selected", "error")
		return
	end
	doc().say = "Ungrouped"
	E.send(ops, function(err)
		if err == "" then
			E.log:info("fp objgroup: ungrouped " .. #ops)
			M.refresh_panels()
		end
	end)
end

-- The groups all of whose members are keys of insts, as lists of their
-- ids (Ctrl+C's, [FP_PLAN_PASTE])
function M.group_clip(insts)
	local out = {}
	for _, g in ipairs(groups()) do
		local all = true
		for _, m in ipairs(g.lists.members) do
			all = all and insts[m] ~= nil
		end
		if all then
			local l = {}
			for k, m in ipairs(g.lists.members) do
				l[k] = m
			end
			out[#out + 1] = l
		end
	end
	return out
end

-- A copy's groups, as create ops into ops: each of lists (default: the
-- groups map has whole) made again of the copies, map being old id -> the
-- copy's placeholder
function M.group_copy(map, ops, lists)
	for _, g in ipairs(lists or M.group_clip(map)) do
		local l = {}
		for k, m in ipairs(g) do
			l[k] = map[m]
		end
		ops[#ops + 1] = {op = "create", ent = {id = doc().placeholder(),
				type = "objgroup", lists = {members = l}}}
	end
end

-- The panel's heading for a selection of count, when it is one group
function M.group_title(count)
	return sel_group() and "Group of " .. count .. " objects" or nil
end

-- The panel's Group and Ungroup buttons, as they apply
function M.group_buttons(win)
	local g = sel_group()
	if not g and #free_selected() >= 2 then
		E.panel.button(win, "Group (Ctrl+G)", M.group_selected)
	end
	local any = g ~= nil
	for _, gg in ipairs(any and {} or groups()) do
		for _, m in ipairs(gg.lists.members) do
			any = any or S.sel[m] ~= nil
		end
	end
	if any then
		E.panel.button(win, "Ungroup (Ctrl+Shift+G)", M.ungroup_selected)
	end
end

-- Group g's box round its members' footprints, x0, z0, x1, z1; nil
-- unless every member is selected and built
local function box_of(g)
	local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
	for _, m in ipairs(g.lists.members) do
		local it = S.sel[m] and E.inst_data[m]
		if not it then
			return nil
		end
		for _, p in ipairs(it.foot) do
			x0, z0 = math.min(x0, p[1]), math.min(z0, p[2])
			x1, z1 = math.max(x1, p[1]), math.max(z1, p[2])
		end
	end
	return x0, z0, x1, z1
end

-- **A group selected whole is outlined round all of it** (the overlay):
-- each such group's box, a little out
function M.group_boxes()
	local out = {}
	if not next(S.sel) then
		return out
	end
	for _, g in ipairs(groups()) do
		local x0, z0, x1, z1 = box_of(g)
		if x0 then
			local d = 6 * E.mm_per_px()
			x0, z0, x1, z1 = x0 - d, z0 - d, x1 + d, z1 + d
			out[#out + 1] = {{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}}
		end
	end
	return out
end

-- **A group's place typed in its panel** ([FP_GROUP_MOVE], user): X and Z
-- its box's middle, Y its lowest bottom over the floor, the gaps from
-- its box to the walls (as a single object's, E.wall_gaps). A value moves
-- every member by the difference, one batch and one undo, refused whole as
-- a move by key is (M.move_selection, M.send_shown). Turning stays the
-- Turn buttons (a group has no yaw of its own).
function M.group_fields(win)
	local g = sel_group()
	local x0, z0, x1, z1
	if g then
		x0, z0, x1, z1 = box_of(g)
	end
	if not x0 then
		return
	end
	-- Each field moves by the value typed less the one it would show now,
	-- both whole mm (an untouched one moves nothing): its base is read
	-- again when the value comes, as the panel is not built again while a
	-- field is typed in, and a nudge, a Tab on or another's edit moved the
	-- group since
	local function r(v)
		return math.floor(v + 0.5)
	end
	local function field(label, value, on_value)
		E.panel.field(win, label, r(value), function(t)
			local v = tonumber(t)
			-- (inf, nan and past the plan's coordinates, main.cpp's
			-- MAX_COORD, would reach the server's integers undefined)
			if v and v == v and math.abs(v) < 1e8 then
				on_value(r(v))
			end
		end)
	end
	-- The group's box now, as E.wall_gaps takes one; nil when no longer
	-- selected whole
	local function box()
		local a, b, c, d = box_of(g)
		return a and {x = (a + c) / 2, z = (b + d) / 2, ex = c - a, ez = d - b, yaw = 0}
	end
	local function move(dx, dz)
		if dx ~= 0 or dz ~= 0 then
			M.move_selection(dx, dz, true)
		end
	end
	field("X mm", (x0 + x1) / 2, function(v)
		local b = box()
		if b then move(v - r(b.x), 0) end
	end)
	field("Z mm", (z0 + z1) / 2, function(v)
		local b = box()
		if b then move(0, v - r(b.z)) end
	end)
	-- The lowest bottom now: inst_data's, which is built again next frame,
	-- each member's offset set since then (the replica's at once) added;
	-- a member hung from the ceiling counts its offset down from it.
	-- simplified: one hung or set down since the build reads off by its
	-- ceiling for that frame; inst_data built at once would be the fix
	local function low()
		local l = math.huge
		for _, m in ipairs(g.lists.members) do
			local it, i = E.inst_data[m], doc().ents[m]
			if not (it and i) then
				return nil
			end
			l = math.min(l, it.y0 + (i.ints.align == 1 and -1 or 1) *
					(i.ints.offset - it.offset))
		end
		return l
	end
	field("Y mm", low(), function(v)
		local l = low()
		local dy = l and v - r(l) or 0
		if dy == 0 then
			return
		end
		local ops = {}
		for _, m in ipairs(g.lists.members) do
			local i = doc().ents[m].ints
			ops[#ops + 1] = {op = "set", ent = {id = m, ints = {
					offset = i.offset + (i.align == 1 and -dy or dy)}}}
		end
		doc().say = "Moved " .. #ops .. " things " .. (dy > 0 and "up" or "down") ..
				" by " .. math.abs(dy) .. " mm"
		M.send_shown(ops)
	end)
	-- simplified: as an object's, each gap is a ray from the box's middle,
	-- so a wall beside the box that misses that line is not met; casting
	-- from the box's whole edge would be the fix for both
	for k, gap in ipairs(E.wall_gaps(box())) do
		if gap.gap then
			field("Gap " .. ({"+X", "-X", "+Z", "-Z"})[k] .. " mm", gap.gap,
					function(v)
				local b = box()
				local now = b and E.wall_gaps(b)[k].gap
				if now then
					move(gap.dir[1] * (r(now) - v), gap.dir[2] * (r(now) - v))
				end
			end)
		end
	end
end

-- For obj_groups_check.sh: "event fp_objgroup fixture [x z]", two 600 mm
-- boxes at (0, 0) and (1500, 0) and a volume of two 150 mm voxels at (0,
-- 1500), each moved by x, z (export_pdf_check.sh's),
-- all three selected, the plan view on (0, 0) 8000 mm tall ("fp_objgroup:
-- fixture done <box> <box> <volume>", their ids); "event
-- fp_objgroup view3d", the 3D camera 6 m over the primary looking down;
-- "event fp_objgroup select", the first group selected as by a click;
-- "event fp_objgroup dump <label>": the selection, the groups and every
-- free object's place on the floor edited, "fp_objgroup <label>: sel
-- <ids> groups <ids,..> ... pos <id> <x> <z> <yaw> <offset> ..."
magic.SubscribeToEvent("command_seq:fp_objgroup", function(_, ev)
	local cmd, arg = ev:GetString("Param"):match("^(%S+) ?(.*)$")
	local d = doc()
	if cmd == "fixture" then
		local ops, insts = {}, {}
		local ox, oz = arg:match("^(%-?%d+) (%-?%d+)$")
		ox, oz = tonumber(ox) or 0, tonumber(oz) or 0
		for _, p in ipairs({{0, 0}, {1500, 0}}) do
			local def, inst = d.placeholder(), d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = def, type = "definition",
					ints = {kind = E.KIND.box, w = 600, h = 750, d = 600}}}
			ops[#ops + 1] = {op = "create", ent = {id = inst, type = "instance",
					ints = {def = def, x = p[1] + ox, z = p[2] + oz}}}
			insts[#insts + 1] = inst
		end
		local vdef, vol = d.placeholder(), d.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = vdef, type = "definition",
				ints = {kind = E.KIND.voxel, voxel_size = 150}}}
		ops[#ops + 1] = {op = "create", ent = {id = vol, type = "instance",
				ints = {def = vdef, x = ox, z = 1500 + oz}}}
		insts[#insts + 1] = vol
		E.send(ops, function(err)
			if err ~= "" then
				return
			end
			local p = d.of_type("palette")[1]
			d.set_voxels(S.real[vdef], {[d.voxel_key(0, 0, 0)] = p.id,
					[d.voxel_key(1, 0, 0)] = p.id})
			M.pick_view("2d")
			E.set_tool("select")
			S.cx, S.cz, S.span = 0, 0, 8000
			S.sel, S.sel_face = {}, {}
			for _, ph in ipairs(insts) do
				S.sel[S.real[ph]] = "instance"
			end
			S.primary = S.real[insts[1]]
			S.dirty = true
			M.refresh_panels()
			E.log:info("fp_objgroup: fixture done " .. S.real[insts[1]] .. " " ..
					S.real[insts[2]] .. " " .. S.real[insts[3]])
		end)
	elseif cmd == "lampgroup" then
		-- [FP_GROUP_OFFSET] A group of a 600 mm box at (0, 0) and one of a
		-- "Lamp" entry at (1000, 0), nothing selected, the plan view as the
		-- fixture's: "fp_objgroup lampgroup: <err> <box> <lamp box>"
		local ops, insts = {}, {}
		local lamp = d.placeholder()
		ops[1] = {op = "create", ent = {id = lamp, type = "palette",
				ints = {kind = 4}, strs = {name = "Lamp"}}}
		for k, mat in ipairs({0, lamp}) do
			local def = d.placeholder()
			insts[k] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = def, type = "definition",
					ints = {kind = E.KIND.box, w = 600, h = 600, d = 600, mat = mat}}}
			ops[#ops + 1] = {op = "create", ent = {id = insts[k], type = "instance",
					ints = {def = def, x = (k - 1) * 1000, z = 0}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "objgroup",
				lists = {members = insts}}}
		E.send(ops, function(err)
			M.pick_view("2d")
			E.set_tool("select")
			S.cx, S.cz, S.span = 0, 0, 8000
			S.sel, S.sel_face, S.primary = {}, {}, nil
			S.dirty = true
			M.refresh_panels()
			E.log:info("fp_objgroup lampgroup: " .. err .. " " ..
					tostring(S.real[insts[1]]) .. " " .. tostring(S.real[insts[2]]))
		end)
	elseif cmd == "filter" then
		-- Select's filter taking the kind arg alone, as its check boxes would
		for _, k in ipairs(M.SEL_KINDS) do
			M.sel_filter()[k[1]] = k[1] == arg
		end
		M.set_sel_filter(arg, true)
	elseif cmd == "lampglass" then
		-- [FP_GLASS_NO_SHADOW] For lamp_rooms_check.sh: a 12 x 4 m room,
		-- its north wall's inside face "Glass"; lamps of "Lamp", 100 mm
		-- boxes, their middles 1250 up: at x 2000 in a closed 400 mm
		-- "Glass" box, the two a group; at 6000 in a "Shade" (opaque) one;
		-- at 10000 bare; and a volume of two 150 mm cells, one "Glass", one
		-- "Shade", at (6000, 3500); [FP_GLASS_FROST] a lone 200 mm "Glass"
		-- box at (8000, 1000). "fp_objgroup lampglass: <err>"
		local ops = {}
		local function ent(t, ints, strs, lists)
			local id = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = id, type = t, ints = ints,
					strs = strs, lists = lists}}
			return id
		end
		local lamp = ent("palette", {kind = 4}, {name = "Lamp"})
		local glass = ent("palette", {kind = 5}, {name = "Glass"})
		local shade = ent("palette", {kind = 0, base = 0x606060}, {name = "Shade"})
		local n = {}
		for k, p in ipairs({{0, 0}, {12000, 0}, {12000, 4000}, {0, 4000}}) do
			n[k] = ent("node", {x = p[1], z = p[2]})
		end
		for k = 1, 4 do
			ent("wall", {a = n[k], b = n[k % 4 + 1], thickness = 100,
					mat_left = k == 3 and glass or 0})
		end
		ent("room", {}, {name = "Lamp room"}, {nodes = n})
		local function box(mat, size, x, z)
			local def = ent("definition", {kind = E.KIND.box, w = size, h = size,
					d = size, mat = mat})
			return ent("instance", {def = def, x = x, z = z or 2000,
					offset = 1250 - size / 2})
		end
		ent("objgroup", {}, {}, {members = {box(glass, 400, 2000),
				box(lamp, 100, 2000)}})
		box(shade, 400, 6000)
		box(lamp, 100, 6000)
		box(lamp, 100, 10000)
		box(glass, 200, 8000, 1000)
		local vdef = ent("definition", {kind = E.KIND.voxel, voxel_size = 150})
		ent("instance", {def = vdef, x = 6000, z = 3500})
		E.send(ops, function(err)
			if err == "" then
				d.set_voxels(S.real[vdef], {[d.voxel_key(0, 0, 0)] = S.real[glass],
						[d.voxel_key(1, 0, 0)] = S.real[shade]})
			end
			E.log:info("fp_objgroup lampglass: " .. err)
		end)
	elseif cmd == "shadows" then
		-- [FP_GLASS_NO_SHADOW] Whether each drawable casts shadows: a box's
		-- by its entry, "<entry> <bool>"; a volume's, "volume <bool> /
		-- <its no_shadow child's>"; then "<n> no_shadow children cast
		-- <bools>"
		local out = {}
		local function cast(node)
			local g = node and node:GetComponent("CustomGeometry")
			return g and tostring(g.castShadows) or "none"
		end
		for id, it in pairs(E.inst_data) do
			local def = d.ents[it.def]
			if it.voxel then
				local node = E.voxel_meshes[id] and E.voxel_meshes[id].node
				out[#out + 1] = "volume " .. cast(node) .. " / " ..
						cast(node and node:GetChild("no_shadow"))
			elseif def.ints.kind == E.KIND.box then
				for _, node in ipairs(E.inst_nodes[id] or {}) do
					-- (its mesh: not its cap, hidden in 3D, nor its light)
					if node.enabled and cast(node) ~= "none" then
						local m = d.ents[def.ints.mat]
						out[#out + 1] = (m and m.strs.name or "none") .. " " .. cast(node)
					end
				end
			end
		end
		local walls = {}
		for _, node in ipairs(E.built) do
			local c = node:GetChild("no_shadow")
			if c then
				walls[#walls + 1] = cast(c)
			end
		end
		table.sort(out)
		E.log:info("fp_objgroup shadows " .. arg .. ": " .. table.concat(out, ", ") ..
				"; " .. #walls .. " no_shadow children cast " .. table.concat(walls, " "))
	elseif cmd == "frost" then
		-- [FP_GLASS_FROST] "frost <n>": the "Glass" entry's frost %;
		-- "fp_objgroup frost <n>: <err>"
		for _, p in ipairs(d.of_type("palette")) do
			if p.strs.name == "Glass" then
				E.send({{op = "set", ent = {id = p.id, ints = {frost = tonumber(arg)}}}},
						function(err)
					E.log:info("fp_objgroup frost " .. arg .. ": " .. err)
				end)
			end
		end
	elseif cmd == "glow" then
		-- Each glass box's built tint (its first vertex's alpha), by x:
		-- "fp_objgroup glow <label>: <x> <alpha>, ..."
		local out = {}
		for _, it in pairs(E.inst_data) do
			local m = d.ents[d.ents[it.def].ints.mat or 0]
			if m and m.ints.kind == 5 then
				out[#out + 1] = string.format("%d %.4f", it.x, it.tint_a or -1)
			end
		end
		table.sort(out)
		E.log:info("fp_objgroup glow " .. arg .. ": " .. table.concat(out, ", "))
	elseif cmd == "round" then
		-- [FP_ROUND_SHAPES] A cylinder 800 x 900 x 400 at (3000, 0) and a
		-- sphere 600 x 600 x 1000 at (4500, 0) 100 up, the plan view on
		-- them, the sphere selected: "fp_objgroup round: <err> <cylinder>
		-- <sphere>"
		local ops, ids = {}, {}
		for k, p in ipairs({{1, 800, 900, 400, 3000, 0}, {2, 600, 600, 1000, 4500, 100}}) do
			local def, inst = d.placeholder(), d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = def, type = "definition",
					ints = {kind = E.KIND.box, round = p[1], w = p[2], h = p[3], d = p[4]}}}
			ops[#ops + 1] = {op = "create", ent = {id = inst, type = "instance",
					ints = {def = def, x = p[5], z = 0, offset = p[6]}}}
			ids[k] = inst
		end
		E.send(ops, function(err)
			M.pick_view("2d")
			S.cx, S.cz, S.span = 3750, 0, 4000
			-- (the sphere selected: its panel's Form)
			S.sel, S.primary = {[S.real[ids[2]] or 0] = "instance"}, S.real[ids[2]]
			S.dirty = true
			M.refresh_panels()
			E.log:info("fp_objgroup round: " .. err .. " " .. (S.real[ids[1]] or 0) .. " " ..
					(S.real[ids[2]] or 0))
		end)
	elseif cmd == "roundprobe" then
		-- Each round object's footprint's points and extent, its height,
		-- vertices and drawn box (mm), and whether a ray down through its
		-- box's corner (outside its footprint) and its middle pick it:
		-- "fp_objgroup roundprobe <id> <round> <points> <x0> <x1> <z0>
		-- <z1> <y0> <y1> <verts> <box x0 y0 z0 x1 y1 z1> <corner> <middle>"
		for id, it in pairs(E.inst_data) do
			if it.round then
				local x0, x1, z0, z1 = math.huge, -math.huge, math.huge, -math.huge
				for _, q in ipairs(it.foot) do
					x0, x1 = math.min(x0, q[1]), math.max(x1, q[1])
					z0, z1 = math.min(z0, q[2]), math.max(z1, q[2])
				end
				local b = {}
				for _, node in ipairs(E.inst_nodes[id] or {}) do
					local cg = node.enabled and node:GetComponent("CustomGeometry")
					if cg and S.view ~= "2d" then
						local bb = cg.worldBoundingBox
						b = {bb.min.x, bb.min.y, bb.min.z, bb.max.x, bb.max.y, bb.max.z}
					end
				end
				local function ray(fx, fz)
					return E.M.ray_instance_box(it, {x = (it.x + fx * it.hx) / 1000, y = 20,
							z = (it.z + fz * it.hz) / 1000}, {x = 0, y = -1, z = 0}) and "hit" or "miss"
				end
				local bs = {}
				for k = 1, 6 do
					bs[k] = b[k] and string.format("%.0f", b[k] * 1000) or "-"
				end
				E.log:info(string.format("fp_objgroup roundprobe %d %d %d %.0f %.0f %.0f %.0f " ..
						"%.0f %.0f %d %s %s %s", id, it.round, #it.foot, x0, x1, z0, z1, it.y0,
						it.y1, it.round_verts or 0, table.concat(bs, " "), ray(0.95, 0.95),
						ray(0, 0)))
			end
		end
	elseif cmd == "view3d" then
		local it = E.inst_data[S.primary or 0]
		M.pick_view("3d")
		S.pos = {x = it and it.x / 1000 or 0, y = 6, z = it and it.z / 1000 or 0}
		S.yaw, S.pitch = 0, 89.9
		S.dirty = true
		E.log:info("fp_objgroup: view3d")
	elseif cmd == "select" then
		-- As a click on the first group's first member (not a double one)
		local g = groups()[1]
		last_click = nil
		S.sel, S.sel_face = {}, {}
		for _, id in ipairs(g and M.group_click({kind = "instance",
				id = g.lists.members[1]}) or {}) do
			S.sel[id] = "instance"
			S.primary = id
		end
		M.refresh_panels()
	elseif cmd == "walls" then
		-- [FP_GROUP_MOVE] Four walls 2000 mm out from the first group's box
		-- (no room: a click off the objects still selects nothing)
		local x0, z0, x1, z1 = box_of(groups()[1])
		local ops, n = {}, {}
		for k, p in ipairs({{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}}) do
			n[k] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node", ints = {
					x = math.floor(p[1] + ((k == 1 or k == 4) and -2000 or 2000)),
					z = math.floor(p[2] + (k <= 2 and -2000 or 2000))}}}
		end
		for k = 1, 4 do
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "wall",
					ints = {a = n[k], b = n[k % 4 + 1], thickness = 100}}}
		end
		E.send(ops, function(err)
			E.log:info("fp_objgroup walls: " .. err)
		end)
	elseif cmd == "ceiling" then
		-- The first group's last member hung from the ceiling, where it is:
		-- "fp_objgroup hung <id>: <the answer>"
		local m = groups()[1].lists.members
		local id = m[#m]
		local it = E.inst_data[id]
		E.send({{op = "set", ent = {id = id, ints = {align = 1,
				offset = math.floor(M.ceiling_at(d.ents[id].ints.x,
				d.ents[id].ints.z) - it.y1 + 0.5)}}}}, function(err)
			E.log:info("fp_objgroup hung " .. id .. ": " .. err)
		end)
	elseif cmd == "field" then
		-- The panel's field labelled arg focused, for the drive to type
		-- into: "fp_objgroup field <arg>: <its text>"
		local function walk(el)
			for i = 0, el:GetNumChildren() - 1 do
				local c = el:GetChild(i)
				local e = c and c:GetTypeName() == "Text" and c.text == arg and
						el:GetChild(i + 1)
				if e and e:GetTypeName() == "LineEdit" then
					return e
				end
				e = c and walk(c)
				if e then
					return e
				end
			end
		end
		local e = walk(magic.ui.root)
		if e then
			magic.ui:SetFocusElement(e)
		end
		E.log:info("fp_objgroup field " .. arg .. ": " .. (e and e:GetText() or "none"))
	elseif cmd == "tofloor" then
		-- The first group's first member set on another layout, alone
		-- (import_rules_check.sh): "fp_objgroup tofloor: <the answer>"
		local g = groups()[1]
		local other
		for _, l in ipairs(d.of_type("layout")) do
			other = other or (l.id ~= d.ents[g.lists.members[1]].ints.layout and l.id)
		end
		E.send({{op = "set", ent = {id = g.lists.members[1], ints = {layout = other}}}},
				function(err)
			E.log:info("fp_objgroup tofloor: " .. err)
		end)
	elseif cmd == "dump" then
		local sel = {}
		for id in pairs(S.sel) do
			sel[#sel + 1] = id
		end
		table.sort(sel)
		local gs = {}
		for _, g in ipairs(groups()) do
			local m = {}
			for k, id in ipairs(g.lists.members) do
				m[k] = id
			end
			table.sort(m)
			gs[#gs + 1] = table.concat(m, ",")
		end
		local pos = {}
		for _, e in ipairs(d.of_type("instance")) do
			if e.ints.host == 0 and (e.ints.layout or 0) == (d.layout or 0) then
				pos[#pos + 1] = e.id .. " " .. e.ints.x .. " " .. e.ints.z .. " " ..
						e.ints.yaw .. " " .. e.ints.offset
			end
		end
		E.log:info("fp_objgroup " .. arg .. ": sel " .. table.concat(sel, " ") ..
				" groups " .. table.concat(gs, " ") .. " pos " ..
				table.concat(pos, " ") .. " title " ..
				tostring(M.group_title(#sel)))
	end
end)
end
