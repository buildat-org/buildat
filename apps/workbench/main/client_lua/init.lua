-- Buildat: apps/workbench/main/client_lua/init.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
-- [KIT] Workbench's client: Kit's controls (a body the server moves,
-- kit/controls on the app root: the camera, the pointer, the movement;
-- kit/walker's by default), Kit's editor, and the voxels to build with.
--   W A S D, Space: walk, jump; the mouse looks (a top-down camera's
--   cursor: the right button held turns the view, the wheel zooms)
--   ([KIT] stage 4e2) what a click would do is shown on what the
--   crosshair (or cursor) is on (Kit's play_target: floorplanner's
--   colours): the left button uses an object with a click action, else
--   digs (with edit rights, or where a component grants it); the right one
--   places. kit/click_to_move takes the left button: a click walks there
--   (The keys are the defaults: Kit's and these, the player's to rebind
--   in the pause menu's Settings, Key bindings; [KIT_INPUT_ACTIONS])
--   1...9, 0 the voxel placed (Kit's stone, Workbench's glass, Kit's
--   planks, Workbench's brick, Kit's grass, dirt, sand, log, leaves, water)
--   in edit mode and under kit/game_rules' building "creative"; in play
--   under "inventory" (the default) the hotbar's slot, a place putting
--   down the held slot's voxel ([KIT_INVENTORY_PLAY]); E the inventory
--   screen, Q a drop
--   F: out of a seat (kit/car, kit/ball: a use takes it)
--   M: the sound muted and unmuted, the client settings' Mute
--   ([WB_MUTE_KEY]; not while typing, nor where the world's action has M)
--   ([KIT_TOOLS_1]) the wheel (first person): the item in hand, Kit's
--   hotbar; a melee item's left click hits a player or an entity with
--   health, a dig that takes time goes on while the button is held
--   ([KIT_TOOLS_2]) a ranged item's left click shoots (held: auto, a
--   bow's draw), R reloads; the held item drawn in first person
--   F6 or the menu's "Edit": Kit's editor, floorplanner's (its 2D, 3D and
--   walking views: here the walk); walking in it, the pointer is free and
--   the right button held looks round, a click goes up into the crosshair
--   (Escape back down). The menu's "Run" and "End" (a builder's): the
--   server Running or Ended, the start put back ([KIT] 4c)
--   Escape: the pause menu (extensions/pause_menu: Continue, Kit's Edit
--   and Run/End, Chat, My account (the Server window: Open to LAN for the
--   launcher's own user, an admin's pages), an admin's Games... (the
--   games, the running one switched or closed), Settings, Leave); in the tools
--   Kit's first (a pending link, a drag, the crosshair)
-- A touchscreen (BUILDAT_TOUCH=1, Kit's controls.lua): a stick at the
-- lower left, a drag elsewhere turns the view, a tap is the left click at
-- the finger and a finger held still the right click; Jump (a car's Gas
-- and Brake, a seat's Exit) and Menu a stack at the lower right
local log = buildat.Logger("workbench")
local magic = require("buildat/extension/urho3d")
local replicate = require("buildat/extension/replicate")
local ui_utils = require("buildat/extension/ui_utils")
local voxelworld = require("buildat/module/voxelworld")
local kit = require("buildat/module/kit").internal
-- The server's copy (meta.json's client_extensions), whatever the client's
local _, pm_err, pause_menu = buildat.run_script_file("pause_menu/init.lua")
assert(type(pause_menu) == "table", "pause_menu: " .. tostring(pm_err))

local REACH = 6
local MATERIALS = {"kit/stone", "workbench/glass", "kit/planks",
	"workbench/brick", "kit/grass", "kit/dirt", "kit/sand", "kit/log",
	"kit/leaves", "kit/water"}
-- [KIT] stage 4e: a World on a heightmap surface (builtin/heightmap's
-- client, loaded by Kit's dependency)
local heightmap = require("buildat/module/heightmap")

local scene = replicate.main_scene
-- The voxel in hand: one of MATERIALS by its key, or any by Kit's
-- editor's Voxel list ([KIT] stage 4g, a builder's own types too)
local hand = MATERIALS[1]
local TOUCH = buildat.get_env("BUILDAT_TOUCH") == "1"
-- [KIT_INPUT_ACTIONS] Workbench's own keys, declared with Kit's (one set
-- for edit mode and play, the pause menu's Settings, Key bindings)
local KEYS = {}
for i = 1, 10 do
	KEYS[#KEYS + 1] = {id = "voxel" .. i, label = "Voxel in hand: " ..
		MATERIALS[i], default = tostring(i % 10)}
end
KEYS[#KEYS + 1] = {id = "mute", label = "Mute and unmute the sound",
	default = "M"}
kit.declare_keys("Workbench", KEYS)

-- The login was join.lua's ([WB_LAN]); this instance has the account's
-- packets from here on (main:account "1"). Its console is builtin/chat's,
-- the menu's Chat
local accounts = nil
-- ([KIT_LOBBY] Kit's too: kit/ui_chat, the lines while editing)
local chat = require("buildat/module/chat")
kit.use_chat(chat)
do
	local _, err, acc = buildat.run_script_file("accounts/accounts.lua")
	if type(acc) == "table" then
		accounts = acc
		chat.attach(accounts)
	else
		log:warning("workbench: no accounts.lua: " .. tostring(err))
	end
end
buildat.sub_packet("main:account", function(data)
	if data ~= "" and accounts then
		accounts.logged_in = true
		accounts.guest = data == "guest"
	end
end)
-- [KIT_SERVER_PUBLISH] The Server window's Admin / Publishing: Kit's page
-- (the server's key, its Aittas, who may publish as it, the log)
if accounts then
	accounts.server_menu = function(add)
		if accounts.users and accounts.users.level >= 40 then
			add("Admin", "Publishing", "publishing", function()
				kit.publishing_page(accounts)
			end)
		end
	end
end

-- A plain light: the world is a workshop, not a scenery
do
	local zone = scene:CreateChild("Zone"):CreateComponent("Zone")
	zone.boundingBox = magic.BoundingBox(-1000, 1000)
	zone.ambientColor = magic.Color(0.45, 0.45, 0.5)
	zone.fogColor = magic.Color(0.55, 0.68, 0.85)
	zone.fogStart = 120
	zone.fogEnd = 200
	local sun = scene:CreateChild("Sun")
	sun.direction = magic.Vector3(-0.5, -1.0, 0.7)
	local light = sun:CreateComponent("Light")
	light.lightType = magic.LIGHT_DIRECTIONAL
	light.brightness = 0.8
end

-- The camera: Kit's controls place it ([KIT] stage 4h)
local camera_node = scene:CreateChild("Camera")
do
	local camera = camera_node:CreateComponent("Camera")
	camera.nearClip = 0.1
	camera.farClip = 250
	camera.fov = magic.fov_for(75)
	magic.set_preferred_viewports({kit.viewport(scene, camera)})
end
voxelworld.set_camera(camera_node)

-- Kit's voxels' look (module.lua's voxel_look): water blended, leaves and
-- plants cut out, the tint and the World's sky light; a heightmap's
-- decorations (voxel objects) drawn as the voxels are
local voxel_look = kit.voxel_look
voxelworld.sub_material_update(voxel_look)
require("buildat/module/voxel_objects").set_material_cb(voxel_look)

-- The HUD: what the app is, the voxel in hand, the crosshair
local function hud_text(y, size)
	local t = magic.ui.root:CreateChild("Text")
	t:SetFont(magic.cache:GetResource("Font", buildat.font_mono), size)
	t.horizontalAlignment = magic.HA_LEFT
	t.verticalAlignment = magic.VA_BOTTOM
	t:SetPosition(10, y)
	return t
end
local help_text = hud_text(-10, 13)
-- [KIT_TOUCH_HELP_JUMP] Wrapped to end before the touch bars (it ran
-- under Jump at 1024 px), the status line kept above it
help_text:SetWordwrap(true)
local status_text = hud_text(-30, 15)
local said_status = nil -- (logged as it changes, the first too)
local crosshair = {}
for _, s in ipairs({{15, 1}, {1, 15}}) do
	local bar = magic.ui.root:CreateChild("BorderImage")
	bar.width, bar.height = s[1], s[2]
	bar.horizontalAlignment = magic.HA_CENTER
	bar.verticalAlignment = magic.VA_CENTER
	bar.color = magic.Color(1, 1, 1)
	crosshair[#crosshair + 1] = bar
end

-- [KIT_VOXEL_FORMAT] a placing carries the shape in hand's facing and
-- Kit's tint in hand (the editor's palette)
local function build(p, voxel, param)
	if not p then
		return
	end
	local extra = ""
	if voxel ~= "air" then
		voxel = kit.hand_voxel(voxel)
		extra = ', "param": ' .. (kit.hand.shape ~= "" and param or 0) ..
				', "tint": ' .. (kit.hand.tint or 0)
	end
	buildat.send_packet("main:build", '{"p": [' .. p.x .. ', ' .. p.y .. ', ' ..
			p.z .. '], "voxel": "' .. voxel .. '"' .. extra .. '}')
end

-- The voxels a click digs and places on (the heightmap's surface none)
local function voxel_at(x, y, z)
	-- 0: not there, 1: air
	-- the id's bits only ([KIT_VOXEL_FORMAT]: param, tint and light above)
	return voxelworld.get_voxel_registry():id_of(
			voxelworld.get_static_voxel(buildat.Vector3(x, y, z))) > 1
end

-- For a drive ([KIT_HM_NO_SEA]): "event wb_column" logs the voxels of
-- the column (5, 5) from y -8 to 0 (on a heightmap all air, no sea)
magic.SubscribeToEvent("command_seq:wb_column", function()
	local reg, n = voxelworld.get_voxel_registry(), {0, 0, 0}
	for y = -8, 0 do
		local id = reg:id_of(voxelworld.get_static_voxel(
				magic.Vector3(5, y, 5)))
		local k = id == 0 and 1 or id == 1 and 2 or 3
		n[k] = n[k] + 1
	end
	log:info("workbench: column 5,5: " .. n[1] .. " not loaded, " ..
			n[2] .. " air, " .. n[3] .. " voxels")
end)

-- What a click would do in play ([KIT] stage 4e2, Kit's play_target): at
-- the crosshair, or a touchscreen's finger (x, y: its pixels); a camera
-- away from the eye (chase, top-down) reaches as far past the player
local function target(x, y)
	local o, d = kit.pointer_ray(x, y)
	local b = kit.body_pos()
	local far = b and math.sqrt((o.x - b.x) ^ 2 + (o.y - b.y - 1.5) ^ 2 +
			(o.z - b.z) ^ 2) or 0
	return kit.play_target(o, d, REACH + (far > 1 and far or 0), voxel_at)
end

-- For a drive: "event workbench_build {"p": [x, y, z], "voxel": "air"}"
-- sends a build the pointing would not (the server's refusal)
magic.SubscribeToEvent("command_seq:workbench_build", function(_, data)
	buildat.send_packet("main:build", data:GetString("Param"))
end)

local function act(t, left)
	local a = t and (left and t.left or not left and t.right)
	if not a then
		return
	end
	if a.kind == "refused" then
		-- [KIT] stage 4j: a region's rule (or no grant): why, shown
		kit.refused(a.why)
	elseif a.kind == "use" then
		kit.use(a.id)
	elseif a.kind == "hit" or a.kind == "swing" then
		-- [KIT_TOOLS_1] a melee item's
		kit.swing(a.id)
	elseif a.kind == "item" then
		kit.use_item(a.id)
	elseif a.kind == "dig" and a.object then
		-- [KIT_AIRSHIPS] a free voxel object's cell, in its frame
		kit.object_build(a, "air")
	elseif a.kind == "dig" then
		build(magic.Vector3(a.cell[1], a.cell[2], a.cell[3]), "air")
	elseif a.kind == "place" then
		-- [KIT_INVENTORY_PLAY] in play under "inventory" building, the held
		-- slot's voxel (the server takes it from there), else the palette's
		local v = hand
		if not kit.editing() and kit.building() == "inventory" then
			local _, item = kit.held_item()
			if item == "" then
				kit.refused("Nothing in hand to place")
				return
			end
			v = item
		end
		if a.object then
			kit.object_build(a, v)
		else
			build(magic.Vector3(a.cell[1], a.cell[2], a.cell[3]), v, a.param)
		end
	end
end

-- [KIT_TOOLS_1] A dig that takes time, asked again when due
kit.on_digging(function(c)
	build(magic.Vector3(c[1], c[2], c[3]), "air")
end)

-- Kit's items in the pause menu in place of its top bar
kit.editor{scene = scene, camera = camera_node, ground_y = 1, bar = false,
	mouse_look = true, set_camera = voxelworld.set_camera,
	pick_voxel = function(name)
		hand = name
	end,
	-- [KIT_PHONE_EDITING] stage 4: the touch mode's "..." has Server
	server = accounts and function()
		accounts.server_window("account", function() end)
	end,
	-- The heightmap's ground (Kit's cells under it, [KIT_HM_VOXELS]) and
	-- the voxels
	solid = function(x, y, z)
		return kit.terrain_cell(x, y, z) or voxel_at(x, y, z)
	end}

-- The mouse turns the view in play and in the editor's crosshair; the
-- menu, the tools at the pointer and a touchscreen free it. On the web a
-- lost pointer lock opens the menu (the editor's crosshair goes down to
-- the pointer instead), whose click takes it back
-- The pointer taken once Kit knows play or edit mode (kit.mode_settled():
-- a Create's edit mode comes seconds into the world's load, and on the web
-- a lock asked for in play and not given in 0.5 s opened the menu over the
-- editor), or after 10 s without its state; and once its load is over: a
-- lock not given (a page loaded again, no click yet) opens the menu, and
-- that over the whole game ([WEB_LOAD_TIDY])
local editing, looking, settled, whole = false, false, false, false
local menu
-- ([KIT_RTS_PLAYTEST_1] the rts camera's held pointer, "Prefer pointer
-- lock": Kit draws its own)
local function capture(on)
	ui_utils.mouse_look(on and settled and whole and not TOUCH and
			(not editing or looking) and
			(not kit.pointer_free() or kit.pointer_lock()),
			function()
		if not kit.drop_crosshair() then
			menu.open()
		end
	end)
end
menu = pause_menu.new{capture = capture, accounts = accounts,
	on_settings_closed = function() kit.declare_keys() end}
-- [WB_EDITOR_VIEW_MEMORY] How this user left the editor in this project,
-- kept on this machine (Kit's editor's memory), never in the project
local project = ""
-- [WEB_LOAD_TIDY] The loading screen on till Kit's load is over
local function load_cover(name)
	if ui_utils.load_cover and not kit.whole() then -- (an older client's none)
		ui_utils.load_cover(kit.whole, name)
	end
end
load_cover()
buildat.sub_packet("main:project", function(name)
	project = name
	kit.remember("workbench_" .. name)
	load_cover(name)
end)
kit.add_menu_items(menu)
-- [WB_LAN] The Server window at My account (as skeldat's): Open to LAN
-- there for the launcher's own user; its Close, a click off it or Escape
-- back to the menu
if accounts then
	accounts.add_invite_item(menu)
	menu.add(function()
		if accounts.guest then -- (no account to show)
			return nil
		end
		local me = accounts.who()
		return "My account" .. (me and " (" .. me .. ")" or "") .. "..."
	end, function()
		menu.hold(function() accounts.server_close() end)
		log:info("pause: my account shown")
		accounts.account_page(function() menu.back() end)
	end, {order = 30, page = true})
end
-- [KIT_TEMPLATE_RESET] A builder's: the game's template (main.cpp's
-- header), {title, hash, changed, edited, notice, said}: Games...' Reset
-- types to template and Reset game to template, each confirmed, and the
-- notice once the mode is settled (over the pause menu: the pointer free)
local template, template_notice = nil, false
local function reset_confirm(what)
	local t = template
	-- (short lines: a dialog's wrap of a long one ran off the screen)
	local edited = #(t.edited or {}) > 0 and "\nEdited here, and lost: " ..
			table.concat(t.edited, ", ") .. "." or ""
	ui_utils.show_confirm_dialog((what == "types" and
			"Reset the types to the template " .. t.title .. "?\nIts types " ..
			"replace this game's of the same names; the rest stays." ..
			edited or
			"Reset the game to the template " .. t.title .. "?\nThe game is " ..
			"made again from it: everything made here is replaced.") ..
			"\nA backup copy of the game goes to the trash first\n(an " ..
			"admin's Games... restores it).", function()
		log:info("workbench: reset the " .. what .. " to the template")
		buildat.send_packet("main:template_reset", what)
	end, function() end, what == "types" and "Reset types" or "Reset game",
			"Cancel")
end
buildat.sub_packet("main:template", function(data)
	template = buildat.parse_json(data)
	template_notice = template.notice == true
	if (template.said or "") ~= "" then
		ui_utils.show_notification(template.said, 15)
		log:info("workbench: said: " .. template.said)
	end
end)
magic.SubscribeToEvent("Update", function()
	if not template_notice or not settled then
		return
	end
	template_notice = false
	local t = template
	menu.open()
	ui_utils.show_confirm_dialog("The template " .. t.title .. " has " ..
			"changed since this game was made from it." ..
			(#(t.edited or {}) > 0 and "\nIts types edited here: " ..
			table.concat(t.edited, ", ") .. "." or "") ..
			"\nReset types: the template's types replace this game's." ..
			"\nReset game: the game is made again from the template, its " ..
			"composition too.\nEither puts a backup copy of the game into the " ..
			"trash first.",
			function() reset_confirm("types") end, function()
		buildat.send_packet("main:template_reset", "later " .. t.hash)
		log:info("workbench: the template notice: not now")
		menu.close()
	end, "Reset types...", "Not now",
			{also = {"Reset game...", function() reset_confirm("game") end}})
end)
-- [WORKBENCH_SWITCH_PROJECT] An admin's: Manage over the running project
-- (world_menu's client; its Back, or Play on the running one, is play)
local picker = false
buildat.sub_packet("main:picker", function(data)
	picker = data == "1"
	menu.refresh()
end)
menu.add(function() return picker and "Games..." or nil end, function()
	local world_menu = require("buildat/module/world_menu")
	world_menu.on_close = function()
		world_menu.on_close = nil
		log:info("pause: the projects closed")
		menu.close()
	end
	-- (kit_plan 4z37i) The running game's Export and Publish, the editor's
	-- (Publish closes the list: its form is the editor's)
	world_menu.running_panel = function(add, close)
		add("Export this game", function() kit.export_game(true) end)
		add("Publish this game...", function()
			close()
			kit.publish_game()
		end)
		-- [KIT_TEMPLATE_RESET] a game from a template's
		if template and template.title then
			add("Reset types to template...", function() reset_confirm("types") end)
			add("Reset game to template...", function() reset_confirm("game") end)
		end
	end
	menu.hold(function() end)
	buildat.send_packet("main:projects", "")
	log:info("pause: projects asked")
end, {order = 40, page = true})
-- For a drive: "event workbench_projects" asks without the menu (the
-- server's refusal of a non-admin)
magic.SubscribeToEvent("command_seq:workbench_projects", function()
	buildat.send_packet("main:projects", "")
end)
-- The controls: their clicks the app's where the movement takes none
kit.controls{camera = camera_node, capture = capture,
	paused = function() return menu.held() end,
	act = function(x, y, left) act(target(x, y), left) end,
	buttons = {{"Menu", function() menu.open() end}}}
-- [KIT_BOARD_START] What to do next, for who made a board game (template.
-- board_game) and may edit it: a bar at the bottom in play, over the touch
-- bars, what is framed clear of it (kit.set_app_bar). Its × puts it away for
-- this game on this machine (template.made: a new one of the same name has it
-- again); the pause menu has both all the same
local next_bar, next_key, next_off, inviting = nil, nil, nil, false
local next_seen = false
local function next_name()
	return "next_off_" .. project:gsub("[^%w_%-]", function(c)
		return string.format(".%02x", c:byte())
	end)
end
local function next_steps()
	local want = template and template.board_game and kit.can_edit() and
			not editing and settled and not menu.held() and not inviting and
			project ~= ""
	if want and next_off == nil then
		next_off = buildat.storage_read(next_name()) == template.made
	end
	local invite = accounts and accounts.can_invite() or false
	local r = magic.ui.root
	local key = want and not next_off and (invite and "invite " or "") ..
			r.width .. "x" .. r.height or nil
	if key == next_key then
		return
	end
	next_key = key
	if next_bar then
		next_bar:Remove()
		next_bar = nil
		kit.set_app_bar(nil)
	end
	if not key then
		return
	end
	-- (Kit's "You may edit here" is the bar's own to say)
	if (template.said or "") == "" and not next_seen then
		ui_utils.close_notification()
	end
	next_seen = true
	local w = magic.ui.root:CreateChild("Window")
	w.defaultStyle = magic.cache:GetResource("XMLFile",
			"ui_utils/res/style.xml")
	w:SetStyleAuto()
	w:SetName("next steps")
	w:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(6, 6, 6, 6))
	local function add(label, fn)
		local b = w:CreateChild("Button")
		b:SetStyleAuto()
		b:SetName("Button")
		b:SetLayout(magic.LM_VERTICAL, 0, magic.IntRect(10, 0, 10, 0))
		b:SetFixedHeight(TOUCH and 40 or 32)
		local t = b:CreateChild("Text")
		t:SetName("ButtonText")
		t:SetStyleAuto()
		t:SetText(label)
		t:SetTextAlignment(magic.HA_CENTER)
		magic.SubscribeToEvent(b, "Released", function()
			log:info("workbench: next step: " .. label)
			fn()
		end)
	end
	if invite then
		add("Invite friends", function()
			local function back()
				inviting = false
				accounts.close_page()
				magic.ui:SetFocusElement(nil)
				menu.hold(nil)
			end
			inviting = true
			menu.hold(back)
			accounts.open_invite(back)
		end)
	end
	add("Change this game", function() kit.edit_first("kit/board") end)
	add("×", function()
		next_off = true
		buildat.storage_write(next_name(), template.made)
	end)
	w:SetAlignment(magic.HA_CENTER, magic.VA_BOTTOM)
	local x = (r.width - w.width) / 2
	w:SetPosition(0, (kit.touch_bar_top(x, x + w.width) or r.height) -
			r.height - 8)
	next_bar = w
	kit.set_app_bar(w)
	log:info("workbench: next steps shown" .. (invite and ", invite" or ""))
end

-- (the pointer taken once Kit knows play or edit mode: below)
magic.ui:SetFocusElement(nil)

magic.SubscribeToEvent("KeyDown", function(_, data)
	local key = data:GetInt("Key")
	local f = magic.ui.focusElement
	if f ~= nil and f:GetTypeName() == "LineEdit" then
		return
	end
	if key == magic.KEY_ESCAPE then
		-- [KIT_INVENTORY_PLAY] Kit's inventory screen closed first
		if not ui_utils.mouse_look_escape() and not kit.close_screens() then
			menu.escape()
		end
		return
	elseif menu.held() then
		return
	end
	-- [WB_MUTE_KEY] As kit/ui_button's "mute" (the preference, saved as from
	-- the client settings): a Kit screen's keys too (the lobby's mute
	-- button is there); in play a world action on the key has it
	local mk = kit.key_name("mute") or ""
	if mk ~= "" and magic.input:GetKeyFromName(mk) == key and
			not data:GetBool("Repeat") then
		local clash = false
		for _, a in ipairs(kit.editing() and {} or kit.world_actions()) do
			clash = clash or kit.key(a.name, key)
		end
		if not clash then
			local mute, db = buildat.get_sound()
			local ok, err = buildat.set_sound(not mute, db)
			log:info("workbench: the mute key: sound " .. (not ok and
					"not set: " .. tostring(err) or mute and "on" or "muted"))
			return
		end
	end
	if kit.editing() or kit.building() ~= "inventory" then
		-- [KIT_INVENTORY_PLAY] the palette's keys (in "inventory" building
		-- Kit's hotbar has them in play)
		for i = 1, 10 do
			if kit.key("voxel" .. i, key) then
				hand = MATERIALS[i]
			end
		end
	end
end)

-- What a click would do, shown on what is pointed at (play; the editor
-- shows its own); a touchscreen's at the finger down, held still the right
-- click's
local function show_pointed()
	if editing or menu.held() or ui_utils.mouse_look_paused() or
			ui_utils.clicks_wanted() then
		kit.show_target(nil)
		return
	end
	if not TOUCH then
		kit.show_target(target())
		return
	end
	local f = kit.touch_finger()
	kit.show_target(f and target(f.x, f.y) or nil)
end

-- (the pointer taken once the mode is settled: capture() above)
local waited = 0
magic.SubscribeToEvent("Update", function(_, d)
	if not settled then
		waited = waited + d:GetFloat("TimeStep")
		if kit.mode_settled() or waited >= 10 then
			settled = true
			editing, looking = kit.editing(), kit.looking()
			log:info("workbench: the mode settled: " .. (editing and "edit" or
					"play") .. (kit.mode_settled() and "" or " (no state in 10 s)"))
		end
	end
	if settled and not whole and kit.whole() then
		whole = true
		if not menu.held() then
			capture(true)
		end
	end
	-- Edit mode frees the pointer for the editor's clicks, but in its
	-- crosshair
	if kit.editing() ~= editing or kit.looking() ~= looking then
		editing, looking = kit.editing(), kit.looking()
		if not menu.held() then
			capture(true)
		end
	end
	-- [KIT_UI_CROSSHAIR] None while a window wants clicks (a Kit panel
	-- with a button, the Server window): the pointer is the screen's then
	local cross = not TOUCH and (not editing or looking) and
			not kit.pointer_free() and not ui_utils.clicks_wanted()
	if cross ~= crosshair.shown then
		crosshair.shown = cross
		log:info("workbench: the crosshair " .. (cross and "shown" or "hidden"))
	end
	-- ([KIT_PHONE_EDITING] in the middle of the world's rect: Kit's touch
	-- mode walking by mouse)
	local a = cross and editing and kit.hud_area and kit.hud_area()
	local r = magic.ui.root
	local ox = a and math.floor(a.x + a.w / 2 - r.width / 2) or 0
	local oy = a and math.floor(a.y + a.h / 2 - r.height / 2) or 0
	for _, bar in ipairs(crosshair) do
		bar.visible = cross
		if bar.position.x ~= ox or bar.position.y ~= oy then
			bar:SetPosition(ox, oy)
		end
	end
	show_pointed()
	next_steps()
	-- [KIT_PLAY_HINTS] None of the lines under the pause menu or its pages
	-- (they were drawn over it); in play the voxel in hand only where Kit's
	-- hotbar does not show it, no coordinates; [KIT_LOBBY] none under a full
	-- screen (a lobby) nor a cover
	local up = not menu.held() and not kit.full_screen() and not kit.cover()
	if help_text.visible ~= up then
		help_text.visible, status_text.visible = up, up
		log:info("workbench: the HUD lines " .. (up and "shown" or "hidden"))
	end
	local status = not editing and kit.building() ~= "inventory" and
			"in hand: " .. hand or ""
	if status ~= said_status then
		said_status = status
		status_text:SetText(status)
		log:info('workbench: the status line "' .. status .. '"')
	end
	local seated = kit.seated()
	-- The movement's hints, those not used yet ([KIT_PLAY_HINTS]), else
	-- [KIT_INPUT_ACTIONS] the keys as bound
	local hint = editing and "" or kit.movement_help() or TOUCH and (seated and
			"Stick: move  Exit: leave the seat" or
			"Stick: walk  drag: look  tap: use/dig  hold: place") or
			kit.key_text(seated and "{key:forward}{key:left}{key:back}" ..
			"{key:right} {key:jump}: move  {key:exit}: leave the seat  Esc: " ..
			"menu" or "{key:forward}{key:left}{key:back}{key:right} " ..
			"{key:jump}: walk, jump  left: use or dig  right: place  " ..
			(kit.building() == "inventory" and "{key:inventory}: inventory  " or
			"{key:voxel1}-{key:voxel10}: voxel  ") .. "{key:edit}: edit  Esc: menu")
	if hint ~= help_text.text then
		help_text:SetText(hint)
		log:info('workbench: the hint "' .. hint .. '"')
	end
	-- [KIT_PHONE_EDITING] A touchscreen's over the hotbar and what stands on
	-- it, the bars' width free (the sweep of 2026-11-12: it ran into the
	-- hotbar's slots)
	-- ([KIT_TOUCH_THUMBS] left of Kit's stack at the lower right, over its
	-- stack at the lower left)
	local lt, lr = nil, nil
	if TOUCH and kit.touch_left_top then
		lt, lr = kit.touch_left_top()
	end
	local right = kit.touch_bar_left() or magic.ui.root.width
	local top = TOUCH and kit.own_stack_top and kit.own_stack_top(lr or 10, right)
	if lt then
		top = math.min(top or lt, lt)
	end
	local w = math.max(100, right - 10 - 12)
	if help_text.width ~= w then
		help_text:SetFixedWidth(w)
	end
	-- ([KIT_RTS] over the game's own bottom panels and buttons: Deepcore's
	-- build bar was half under it)
	local rh = magic.ui.root.height
	local gt = kit.own_frames_top and kit.own_frames_top(10, 10 + w,
			(top or rh - 10) - help_text.height, true)
	if gt then
		top = math.min(top or gt, gt)
	end
	local bottom = top and top - rh - 4 or -10
	if help_text.position.y ~= bottom then
		help_text:SetPosition(10, bottom)
		log:info("the hint's bottom at " .. bottom .. " (UI units)")
	end
	status_text:SetPosition(10, bottom - help_text.height - 5)
end)
-- vim: set noet ts=4 sw=4:
