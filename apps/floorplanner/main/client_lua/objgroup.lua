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

-- The ids a click on target t selects: its group's members Select's
-- filter takes, or t alone on a double click on it or with Alt held
local last_click
function M.group_click(t)
	local now = buildat.get_time_us()
	local double = last_click and last_click.id == t.id and
			now - last_click.t < 400000
	last_click = {id = t.id, t = now}
	local alt = magic.input:GetKeyDown(magic.KEY_LALT) or
			magic.input:GetKeyDown(magic.KEY_RALT)
	if t.kind ~= "instance" or double or alt then
		return {t.id}
	end
	for _, g in ipairs(groups()) do
		for _, m in ipairs(g.lists.members) do
			if m == t.id then
				local ids = {}
				for _, id in ipairs(g.lists.members) do
					if id == t.id or M.sel_accept("instance", id) then
						ids[#ids + 1] = id
					end
				end
				return ids
			end
		end
	end
	return {t.id}
end

-- Every group with a member in sel, whole in it (a box selection), but
-- for the members Select's filter leaves out
function M.group_whole(sel)
	for _, g in ipairs(groups()) do
		local any = false
		for _, m in ipairs(g.lists.members) do
			any = any or sel[m] == "instance"
		end
		for _, m in ipairs(any and g.lists.members or {}) do
			if M.sel_accept("instance", m) then
				sel[m] = "instance"
			end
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

-- **A group selected whole is outlined round all of it** (the overlay):
-- each such group's box round its members' footprints, a little out
function M.group_boxes()
	local out = {}
	if not next(S.sel) then
		return out
	end
	for _, g in ipairs(groups()) do
		local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
		for _, m in ipairs(g.lists.members) do
			local it = S.sel[m] and E.inst_data[m]
			if not it then
				x0 = nil
				break
			end
			for _, p in ipairs(it.foot) do
				x0, z0 = math.min(x0, p[1]), math.min(z0, p[2])
				x1, z1 = math.max(x1, p[1]), math.max(z1, p[2])
			end
		end
		if x0 then
			local d = 6 * E.mm_per_px()
			x0, z0, x1, z1 = x0 - d, z0 - d, x1 + d, z1 + d
			out[#out + 1] = {{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}}
		end
	end
	return out
end

-- For obj_groups_check.sh: "event fp_objgroup fixture", two 600 mm boxes
-- at (0, 0) and (1500, 0) and a volume of two 150 mm voxels at (0, 1500),
-- all three selected, the plan view on (0, 0) 8000 mm tall; "event
-- fp_objgroup view3d", the 3D camera 6 m over the primary looking down;
-- "event fp_objgroup select", the first group selected as by a click;
-- "event fp_objgroup dump <label>": the selection, the groups and every
-- free object's place on the floor edited, "fp_objgroup <label>: sel
-- <ids> groups <ids,..> ... pos <id> <x> <z> <yaw> ..."
magic.SubscribeToEvent("command_seq:fp_objgroup", function(_, ev)
	local cmd, arg = ev:GetString("Param"):match("^(%S+) ?(.*)$")
	local d = doc()
	if cmd == "fixture" then
		local ops, insts = {}, {}
		for _, p in ipairs({{0, 0}, {1500, 0}}) do
			local def, inst = d.placeholder(), d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = def, type = "definition",
					ints = {kind = E.KIND.box, w = 600, h = 750, d = 600}}}
			ops[#ops + 1] = {op = "create", ent = {id = inst, type = "instance",
					ints = {def = def, x = p[1], z = p[2]}}}
			insts[#insts + 1] = inst
		end
		local vdef, vol = d.placeholder(), d.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = vdef, type = "definition",
				ints = {kind = E.KIND.voxel, voxel_size = 150}}}
		ops[#ops + 1] = {op = "create", ent = {id = vol, type = "instance",
				ints = {def = vdef, x = 0, z = 1500}}}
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
			E.log:info("fp_objgroup: fixture done")
		end)
	elseif cmd == "view3d" then
		local it = E.inst_data[S.primary or 0]
		M.pick_view("3d")
		S.pos = {x = it and it.x / 1000 or 0, y = 6, z = it and it.z / 1000 or 0}
		S.yaw, S.pitch = 0, 89.9
		S.dirty = true
		E.log:info("fp_objgroup: view3d")
	elseif cmd == "select" then
		-- As a click on the first group's first member
		local g = groups()[1]
		S.sel, S.sel_face = {}, {}
		for _, id in ipairs(g and M.group_click({kind = "instance",
				id = g.lists.members[1]}) or {}) do
			S.sel[id] = "instance"
			S.primary = id
		end
		M.refresh_panels()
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
						e.ints.yaw
			end
		end
		E.log:info("fp_objgroup " .. arg .. ": sel " .. table.concat(sel, " ") ..
				" groups " .. table.concat(gs, " ") .. " pos " ..
				table.concat(pos, " ") .. " title " ..
				tostring(M.group_title(#sel)))
	end
end)
end
