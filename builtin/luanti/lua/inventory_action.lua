-- Buildat: builtin/luanti/lua/inventory_action.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
-- SPDX-License-Identifier: Apache-2.0 OR MIT
--
-- An inventory action. Run by entity.lua with the five of its locals this
-- reads ([FILE_SPLITS_1203]: moved out as it was).

local players, form_nodes, player_actions, player_allowed, player_told = ...

--
-- An inventory action
--
-- What picking a stack up in one slot and putting it down in another comes
-- to. Luanti's own client sends the move when the stack is put down rather
-- than when it is picked up, so this is one message and the client's "held"
-- is only a drawing.
--
-- Three kinds of inventory can be either end of it: the player's own, a
-- node's, and one that belongs to nobody. The last two carry callbacks that
-- say how much of a move they allow and are told once it has happened.

-- The inventory a formspec location names, the node position if it is a
-- node's and the name if it is a detached one. "current_name" and "context"
-- are the node the open form is about.
local function inventory_at(ref, playername, location)
	if location == "current_player" or
			string.sub(location, 1, 7) == "player:" then
		return ref:get_inventory(), nil
	end
	local detached = string.match(location, "^detached:(.*)$")
	if detached then
		return core.get_inventory({type = "detached", name = detached}),
				nil, detached
	end
	local pos = nil
	if location == "current_name" or location == "context" then
		pos = form_nodes[playername]
	else
		local x, y, z = string.match(location,
				"^nodemeta:(-?%d+),(-?%d+),(-?%d+)$")
		if x then
			pos = {x = tonumber(x), y = tonumber(y), z = tonumber(z)}
		end
	end
	if not pos then
		return nil, nil
	end
	local meta = core.get_meta(pos)
	return meta and meta:get_inventory() or nil, pos
end

-- Whether a player may move items in or out of an inventory that is not
-- their own, as Luanti's server decides it (handleCommand_InventoryAction):
-- not at all without interact; a node's only within reach -- from the eye,
-- the wielded tool's range (or the hand's, or 4) and 2.6 for the node's
-- extent, checkInteractDistance's numbers -- and a detached one only if it
-- is for everyone or for them. A client says which inventory, and any
-- position or name was taken as given ([SECURITY_RUN_1]).
local function may_reach(ref, playername, pos, detached)
	if not pos and not detached then
		return true
	end
	if not core.check_player_privs(playername, {interact = true}) then
		return false
	end
	if detached then
		local for_whom = core.__detached_players[detached]
		if for_whom and for_whom ~= playername then
			return false
		end
	end
	if pos then
		local p = ref:get_pos()
		local props = ref:get_properties() or {}
		local eye = {x = p.x, y = p.y + (props.eye_height or 1.625), z = p.z}
		local def = ref:get_wielded_item():get_definition()
		local range = def and def.range
		if type(range) ~= "number" or range < 0 then
			local hand = core.registered_items[""]
			range = hand and type(hand.range) == "number" and hand.range or 4
		end
		if vector.distance(eye, pos) > range + 2.6 then
			return false
		end
	end
	return true
end

-- The same rule for what a player does to the world: dig, punch, place
-- and punch an object all need interact and to be within reach, as in
-- Luanti's handleCommand_Interact. Called from bootstrap.lua's dig and
-- punch, and below.
function core.__may_interact(ref, pos)
	if not ref or not ref.is_player or not ref:is_player() then
		return true -- nobody: a mod's own dig_node()
	end
	return may_reach(ref, ref:get_player_name(), pos, nil)
end

local function same_pos(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

-- How much of a move the nodes it touches allow. Luanti asks the node a
-- stack leaves and the node it goes to; a number is a limit and anything
-- below zero is none at all.
local function allowed_count(ref, playername, from_pos, from_list, from_i,
		to_pos, to_list, to_i, count, stack)
	local function ask(f, ...)
		if not f then
			return count
		end
		local ok, n = pcall(f, ...)
		if not ok then
			core.log("error", "allow_metadata_inventory: " .. tostring(n))
			return 0
		end
		if type(n) ~= "number" then
			return count
		end
		if n < 0 then
			-- Luanti's own "no limit"
			return count
		end
		return math.min(count, n)
	end
	if same_pos(from_pos, to_pos) then
		local def = core.registered_nodes[core.get_node(from_pos).name]
		return ask(def and def.allow_metadata_inventory_move, from_pos,
				from_list, from_i, to_list, to_i, count, ref)
	end
	if from_pos then
		local def = core.registered_nodes[core.get_node(from_pos).name]
		count = ask(def and def.allow_metadata_inventory_take, from_pos,
				from_list, from_i, stack, ref)
	end
	if to_pos and count > 0 then
		local def = core.registered_nodes[core.get_node(to_pos).name]
		count = ask(def and def.allow_metadata_inventory_put, to_pos, to_list,
				to_i, stack, ref)
	end
	return count
end

-- The same two questions for a detached inventory, whose callbacks belong to
-- whoever created it rather than to a node. Luanti asks allow_move when both
-- ends are the same inventory and allow_take/allow_put otherwise, and a
-- number below zero is none at all.
local function detached_allowed(ref, from_name, from_inv, from_list, from_i,
		to_name, to_inv, to_list, to_i, count, stack)
	local function ask(name, f, ...)
		if not f then
			return count
		end
		local ok, n = pcall(f, ...)
		if not ok then
			core.log("error", "detached inventory " .. name .. ": " ..
					tostring(n))
			return 0
		end
		if type(n) ~= "number" then
			return count
		end
		if n < 0 then
			return count
		end
		return math.min(count, n)
	end
	if from_name and from_name == to_name then
		local cb = core.detached_inventories[from_name] or {}
		return ask(from_name, cb.allow_move, from_inv, from_list, from_i,
				to_list, to_i, count, ref)
	end
	if from_name then
		local cb = core.detached_inventories[from_name] or {}
		count = ask(from_name, cb.allow_take, from_inv, from_list, from_i,
				stack, ref)
	end
	if to_name and count > 0 then
		local cb = core.detached_inventories[to_name] or {}
		count = ask(to_name, cb.allow_put, to_inv, to_list, to_i, stack, ref)
	end
	return count
end

local function detached_moved(ref, from_name, from_inv, from_list, from_i,
		to_name, to_inv, to_list, to_i, count, stack)
	local function tell(name, f, ...)
		if not f then
			return
		end
		local ok, err = pcall(f, ...)
		if not ok then
			core.log("error", "detached inventory " .. name .. ": " ..
					tostring(err))
		end
	end
	if from_name and from_name == to_name then
		local cb = core.detached_inventories[from_name] or {}
		tell(from_name, cb.on_move, from_inv, from_list, from_i, to_list,
				to_i, count, ref)
		return
	end
	if from_name then
		local cb = core.detached_inventories[from_name] or {}
		tell(from_name, cb.on_take, from_inv, from_list, from_i, stack, ref)
	end
	if to_name then
		local cb = core.detached_inventories[to_name] or {}
		tell(to_name, cb.on_put, to_inv, to_list, to_i, stack, ref)
	end
end

-- And what the nodes are told once it has happened
local function moved(ref, from_pos, from_list, from_i, to_pos, to_list, to_i,
		count, stack)
	local function tell(f, ...)
		if not f then
			return
		end
		local ok, err = pcall(f, ...)
		if not ok then
			core.log("error", "on_metadata_inventory: " .. tostring(err))
		end
	end
	if same_pos(from_pos, to_pos) then
		local def = core.registered_nodes[core.get_node(from_pos).name]
		tell(def and def.on_metadata_inventory_move, from_pos, from_list,
				from_i, to_list, to_i, count, ref)
		return
	end
	if from_pos then
		local def = core.registered_nodes[core.get_node(from_pos).name]
		tell(def and def.on_metadata_inventory_take, from_pos, from_list,
				from_i, stack, ref)
	end
	if to_pos then
		local def = core.registered_nodes[core.get_node(to_pos).name]
		tell(def and def.on_metadata_inventory_put, to_pos, to_list, to_i,
				stack, ref)
	end
end

-- Returns whether anything moved. count of zero is the whole stack.
local function move_stack(from_inv, from_list, from_i, to_inv, to_list, to_i,
		count)
	if from_inv == to_inv and from_list == to_list and from_i == to_i then
		return false
	end
	local src = from_inv:get_stack(from_list, from_i)
	if src:is_empty() then
		return false
	end
	if count <= 0 or count > src:get_count() then
		count = src:get_count()
	end
	local taken = src:take_item(count)
	local dst = to_inv:get_stack(to_list, to_i)
	local leftover = dst:add_item(taken)
	if leftover:get_count() == taken:get_count() and src:is_empty() and
			not dst:is_empty() then
		-- Nothing fitted and the whole source stack was moving: the two slots
		-- swap, which is what Luanti does with a stack put down on a
		-- different item
		from_inv:set_stack(from_list, from_i, dst)
		to_inv:set_stack(to_list, to_i, taken)
		return true
	end
	-- What did not fit goes back where it came from
	src:add_item(leftover)
	from_inv:set_stack(from_list, from_i, src)
	to_inv:set_stack(to_list, to_i, dst)
	return true
end

-- The round trip is the client's; what can be wrong here is the arithmetic,
-- which is checked at a start under BUILDAT_LUANTI_SELFCHECKS=1
function core.__check_inventory_move()
	local inv = core.__new_inventory({type = "player", name = "__check"})
	inv:set_size("main", 4)
	inv:set_stack("main", 1, ItemStack("__check_item 10"))
	inv:set_stack("main", 2, ItemStack("__check_other 1"))
	local function count_at(i)
		local s = inv:get_stack("main", i)
		return s:get_name(), s:get_count()
	end
	assert(move_stack(inv, "main", 1, inv, "main", 3, 4),
			"inventory move: half a stack onto an empty slot")
	local _, n = count_at(1)
	assert(n == 6, "inventory move: the source keeps the rest")
	local name3, n3 = count_at(3)
	assert(name3 == "__check_item" and n3 == 4,
			"inventory move: the destination gets what was taken")
	assert(move_stack(inv, "main", 3, inv, "main", 1, 0),
			"inventory move: onto the same item")
	local _, n1 = count_at(1)
	assert(n1 == 10 and inv:get_stack("main", 3):is_empty(),
			"inventory move: the same item merges")
	assert(move_stack(inv, "main", 1, inv, "main", 2, 0),
			"inventory move: onto a different item")
	local name1 = count_at(1)
	local name2, n2 = count_at(2)
	assert(name1 == "__check_other" and name2 == "__check_item" and n2 == 10,
			"inventory move: a different item swaps")
	assert(not move_stack(inv, "main", 2, inv, "main", 2, 0),
			"inventory move: onto itself is nothing")
	core.log("verbose", "check_inventory_move: the slots add up")
end

-- What the client sends when a stack is put down: the move, as strings.
-- The craft grid's answer, Luanti's own way (Server::... craftpreview):
-- after anything moves in or out of the player's craft list, the
-- craftpreview slot is what the grid would make, through the mods'
-- craft_predict; and a craft action takes it -- the grid's items one
-- each, the result into craftresult for the client to move from, the
-- on_craft callbacks run -- count times or until nothing fits. The
-- preview was never computed before 2026-09-19: the first driven run's
-- craft put a log in the grid and the preview stayed empty.
local function craft_input(inv)
	return {method = "normal", width = inv:get_width("craft"),
			items = inv:get_list("craft")}
end

local function update_craft_preview(ref)
	local inv = ref:get_inventory()
	if inv:get_size("craft") == 0 or inv:get_size("craftpreview") == 0 then
		return
	end
	local old = inv:get_list("craft")
	local out = core.get_craft_result(craft_input(inv))
	local item = core.craft_predict(out.item, ref, old, inv)
	inv:set_stack("craftpreview", 1, item)
end

local function do_craft(ref, count)
	local inv = ref:get_inventory()
	if inv:get_size("craft") == 0 or inv:get_size("craftresult") == 0 then
		return
	end
	for _ = 1, math.max(1, count) do
		local old = inv:get_list("craft")
		local out, left = core.get_craft_result(craft_input(inv))
		if out.item:is_empty() or not inv:room_for_item("craftresult", out.item) then
			break
		end
		local item = core.on_craft(out.item, ref, old, inv)
		inv:set_list("craft", left.items)
		inv:add_item("craftresult", item)
		-- simplified: a recipe's replacements (a bucket back from the
		-- milk) go to the main list rather than the grid's own slot
		for _, r in ipairs(out.replacements or {}) do
			inv:add_item("main", r)
		end
	end
	update_craft_preview(ref)
end

function core.__inventory_action(playername, a)
	local id = players[playername]
	local ref = id and core.object_refs[id]
	if not ref or type(a) ~= "table" then
		return
	end
	if a[1] == "craft" then
		if core.check_player_privs(playername, {interact = true}) then
			do_craft(ref, tonumber(a[2]) or 1)
		end
		return
	end
	if a[1] ~= "move" then
		return
	end
	local from_inv, from_pos, from_detached =
			inventory_at(ref, playername, a[2] or "")
	local to_inv, to_pos, to_detached =
			inventory_at(ref, playername, a[5] or "")
	if not from_inv or not to_inv then
		core.log("verbose", "inventory action: " .. tostring(a[2]) .. " -> " ..
				tostring(a[5]) .. " is not an inventory this player has")
		return
	end
	local from_list, from_i = a[3] or "", tonumber(a[4]) or 0
	local to_list, to_i = a[6] or "", tonumber(a[7]) or 0
	-- The grid's answer is taken by a craft action, never moved, and
	-- nothing is put into it or into craftresult (Luanti refuses the same)
	if from_list == "craftpreview" or to_list == "craftpreview" or
			to_list == "craftresult" then
		return
	end
	if not may_reach(ref, playername, from_pos, from_detached) or
			not may_reach(ref, playername, to_pos, to_detached) then
		core.log("action", playername .. " may not reach " ..
				tostring(a[2]) .. " -> " .. tostring(a[5]))
		return
	end
	local count = tonumber(a[8]) or 0
	local stack = from_inv:get_stack(from_list, from_i)
	if stack:is_empty() then
		return
	end
	if count <= 0 or count > stack:get_count() then
		count = stack:get_count()
	end
	if from_pos or to_pos or from_detached or to_detached then
		local moving = ItemStack(stack)
		moving:set_count(count)
		if from_pos or to_pos then
			count = allowed_count(ref, playername, from_pos, from_list,
					from_i, to_pos, to_list, to_i, count, moving)
		end
		if count > 0 and (from_detached or to_detached) then
			count = detached_allowed(ref, from_detached, from_inv, from_list,
					from_i, to_detached, to_inv, to_list, to_i, count, moving)
		end
		if count <= 0 then
			return
		end
	end
	local from_mine = not from_pos and not from_detached
	local to_mine = not to_pos and not to_detached
	if from_mine or to_mine then
		local moving = ItemStack(stack)
		moving:set_count(count)
		count = player_allowed(ref, player_actions(ref, from_mine, to_mine,
				from_list, from_i, to_list, to_i, count, moving), count)
		if count <= 0 then
			return
		end
	end
	if not move_stack(from_inv, from_list, from_i, to_inv, to_list, to_i,
			count) then
		return
	end
	if (from_inv == ref:get_inventory() and from_list == "craft") or
			(to_inv == ref:get_inventory() and to_list == "craft") then
		update_craft_preview(ref)
	end
	if from_pos or to_pos or from_detached or to_detached then
		local moved_stack = ItemStack(stack)
		moved_stack:set_count(count)
		if from_pos or to_pos then
			moved(ref, from_pos, from_list, from_i, to_pos, to_list, to_i,
					count, moved_stack)
		end
		if from_detached or to_detached then
			detached_moved(ref, from_detached, from_inv, from_list, from_i,
					to_detached, to_inv, to_list, to_i, count, moved_stack)
		end
	end
	if from_mine or to_mine then
		local moved_stack = ItemStack(stack)
		moved_stack:set_count(count)
		player_told(ref, player_actions(ref, from_mine, to_mine, from_list,
				from_i, to_list, to_i, count, moved_stack))
	end
end
-- vim: set noet ts=4 sw=4:
