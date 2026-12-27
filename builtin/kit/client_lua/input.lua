-- Buildat: builtin/kit/client_lua/input.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [KIT_INPUT_ACTIONS] (stage 4m) Input as named actions: Kit's keys, one
-- set for the editor and play, with the app's own and the world's (the
-- components' `actions`, "kit:actions"), in the client's key store
-- (client/api.lua's declare_keys: the player's own, the pause menu's
-- Settings, "Key bindings"). module.lua runs it before editor.lua and
-- controls.lua. An app's or a part's code:
--   kit.declare_keys(label, keys) -> {id = key name}: the app's own keys
--     ({{id =, label =, default =, shared =}...}, as buildat.declare_keys
--     takes them) declared with Kit's and the world's, the store's entry
--     called label. kit.declare_keys() again after the settings window:
--     the keys may have changed. One declaring for the app: the store
--     keeps an app's last list only
--   kit.key(id, key) -> whether the key code (a KeyDown's) is the action's
--   kit.key_down(id) -> whether the action's key or gamepad button is held
--     ([KIT_UI_KEYS] both false while a screen of Kit's UI has the keys,
--     kit.ui_keys(), but for Edit mode's key)
--   kit.key_name(id) -> the action's key ("" unbound; nil: no such action)
--   kit.key_text(s) -> s with ([KIT_TEXT_PLACEHOLDER]) each "{key:id}" of
--     an action its key bare, "(unbound)" with none (a touchscreen: the
--     on-screen control's label, kit.touch_label), as signs and the HUD
--     show it, every frame: a
--     rebind shows at once. An id no action has stays as written
--   kit.world_actions() -> {{name =, key =, label =}...}, the world's
--   kit.press_action(name, down): a world action pressed (true) or let go,
--     sent to the server (its keys, its touch button, a gamepad's; a UI's)
-- A world action named as one of Kit's or the app's (jump, use) has that
-- key. Escape and the mouse's buttons are not actions; [KIT_SMALL_PIECES] a
-- world action's mouse ("left", "right", "middle") is a button doing it too,
-- held as its key is (not rebound: the keys page names it, as use's left
-- click), off a touchscreen.
return function(K)
local M, E, O = K.M, K.E, K.O
local magic = require("buildat/extension/urho3d")
local ui_utils = require("buildat/extension/ui_utils")
local network = require("buildat/extension/network")
local log = K.log
local TOUCH = buildat.get_env("BUILDAT_TOUCH") == "1"

-- Kit's, the editor's and play's: id, label, default key, the store's
-- shared name (every app's), the gamepad's button (SDL's game controller:
-- A 0, B 1, X 2, Y 3), the mouse's button doing it too (shown unbound)
local KIT_KEYS = {
	{id = "forward", label = "Forward (play and the editor)", default = "W",
		shared = "move.forward"},
	{id = "back", label = "Back", default = "S", shared = "move.back"},
	{id = "left", label = "Left", default = "A", shared = "move.left"},
	{id = "right", label = "Right", default = "D", shared = "move.right"},
	{id = "jump", label = "Jump, or up in the editor's 3D view",
		default = "Space", shared = "jump", pad = 0},
	{id = "down", label = "Down in the editor's 3D view", default = "C"},
	-- No key by default: the left click uses ([KIT] stage 4e2: E no longer
	-- did), the text's {key:use} says so; a key bound uses too
	{id = "use", label = "Use what you point at (also the left click)",
		pad = 2, mouse = "Left click"},
	{id = "exit", label = "Leave a seat", default = "F", pad = 1},
	-- [KIT_TOOLS_1] the hotbar (and the wheel in first person); no key by
	-- default: an app's own (skeldat's E and Q) may be there
	{id = "item_next", label = "Next item in hand"},
	{id = "item_prev", label = "Previous item in hand"},
	-- [KIT_TOOLS_2] a ranged item's magazine
	{id = "reload", label = "Reload what is in hand", default = "R"},
	-- [KIT_INVENTORY_PLAY] the inventory screen, a drop, the hotbar's
	-- slots (in "inventory" building; the app's palette keys otherwise)
	{id = "inventory", label = "Open the inventory", default = "E"},
	{id = "drop", label = "Drop one held item (Ctrl: all)",
		default = "Q"},
	{id = "edit", label = "Turn edit mode on or off", default = "F6"},
	-- [KIT_PLAYTEST_REC] (rec.lua)
	{id = "mark", label = "Mark this moment for the game's agent (a builder's)",
		default = "F8"},
	{id = "view_2d", label = "Editor: the 2D view", default = "F1"},
	{id = "view_3d", label = "Editor: the 3D view", default = "F2"},
	{id = "view_walk", label = "Editor: the Walk view", default = "F3"},
	{id = "view_hud", label = "Editor: the HUD view", default = "F4"},
	{id = "view_signals", label = "Editor: the Signals view", default = "F5"},
	{id = "next", label = "Editor: the next object (Shift: previous)",
		default = "Tab"},
	{id = "undo", label = "Editor: undo, with Ctrl", default = "Z"},
	{id = "copy", label = "Editor: copy, with Ctrl", default = "C"},
	{id = "paste", label = "Editor: paste, with Ctrl", default = "V"},
	{id = "duplicate", label = "Editor: duplicate, with Ctrl", default = "D"},
	{id = "delete", label = "Editor: delete", default = "Delete"},
	{id = "terrain", label = "Editor: the terrain brush", default = "T"},
	{id = "voxels", label = "Editor: the voxel brush", default = "N"},
	{id = "box", label = "Editor: the box", default = "B"},
	{id = "smaller", label = "Editor: a smaller brush (Shift: weaker)",
		default = "["},
	{id = "larger", label = "Editor: a larger brush (Shift: stronger)",
		default = "]"},
	{id = "grid", label = "Editor: the next grid size", default = "G"},
	{id = "angle", label = "Editor: the next angle step", default = "H"},
	{id = "turn_left", label = "Editor: turn the selection left",
		default = "Z"},
	{id = "turn_right", label = "Editor: turn the selection right",
		default = "X"},
	{id = "nudge_left", label = "Editor: nudge left, or turn the 3D view",
		default = "Left"},
	{id = "nudge_right", label = "Editor: nudge right, or turn the 3D view",
		default = "Right"},
	{id = "nudge_forward", label = "Editor: nudge forward, or tilt the 3D view",
		default = "Up"},
	{id = "nudge_back", label = "Editor: nudge back, or tilt the 3D view",
		default = "Down"},
	{id = "nudge_up", label = "Editor: nudge up", default = "PageUp"},
	{id = "nudge_down", label = "Editor: nudge down", default = "PageDown"},
}
for i = 1, 10 do
	KIT_KEYS[#KIT_KEYS + 1] = {id = "hotbar" .. i, label = "Hotbar slot " .. i,
		default = tostring(i % 10)}
end
-- The world's actions take the gamepad's free buttons in order: Y, LB, RB
local PAD_FREE = {3, 9, 10}
-- [KIT_SMALL_PIECES] A world action's mouse (its `mouse`): the button, its
-- name where the key is unbound
local MOUSE = {left = {magic.MOUSEB_LEFT, "Left click"},
	right = {magic.MOUSEB_RIGHT, "Right click"},
	middle = {magic.MOUSEB_MIDDLE, "Middle click"}}

local S = {label = nil, app = {}, world = {}, list = {}, by_id = {},
	code = {}, name = {}, pad = {}, button = {}, held = {}, pad_was = {},
	version = 0}

local function declare()
	local list, by_id = {}, {}
	local function add(k)
		if type(k) == "table" and type(k.id) == "string" and not by_id[k.id] then
			list[#list + 1] = k
			by_id[k.id] = k
		end
	end
	for _, k in ipairs(KIT_KEYS) do add(k) end
	for _, k in ipairs(S.app) do add(k) end
	local free = 1
	for _, a in ipairs(S.world) do
		if not by_id[a.name] then
			local m = MOUSE[a.mouse]
			add({id = a.name, label = "This world: " .. (a.label ~= "" and
					a.label or a.name) .. (m and " (also " .. m[2] .. ")" or ""),
					default = a.key, pad = PAD_FREE[free],
					world = true, mouse = m and m[2], button = m and m[1]})
			free = free + 1
		end
	end
	local names = buildat.declare_keys and
			buildat.declare_keys(nil, S.label, list) or nil
	S.list, S.by_id, S.code, S.name, S.pad = list, by_id, {}, {}, {}
	S.button = {}
	for _, k in ipairs(list) do
		local n = type(names) == "table" and names[k.id] or nil
		if type(names) ~= "table" then
			n = k.default
		end
		S.name[k.id] = n or ""
		S.code[k.id] = n and magic.input:GetKeyFromName(n) or 0
		S.pad[k.id] = k.pad
		S.button[k.id] = k.button
	end
	S.version = S.version + 1
	return names
end

function M.declare_keys(label, keys)
	if label ~= nil then
		S.label = label
	end
	if keys ~= nil then
		S.app = type(keys) == "table" and keys or {}
	end
	local names = declare()
	local out = {}
	for _, k in ipairs(S.app) do
		out[k.id] = S.name[k.id]
	end
	log:info("kit: keys: " .. #S.list .. " actions, use " ..
			tostring(S.name.use) .. ", jump " .. tostring(S.name.jump))
	return type(names) == "table" and out or nil
end

-- ---- [KIT_UI_INPUT_GATE] **The UI's or the view's**: one test for each
-- reader of the mouse, the wheel, a finger and the keys (the editor, play's
-- look and clicks, the rts camera, the Signals view, the hands, the
-- hotbar): Urho3D's UI takes its own events, but the raw input reaches
-- every reader.
--   kit.over_ui(x, y) -> whether x, y (pixels) is the UI's, the top
--     element there (nil: none), and whether it is the UI's whatever the
--     top is: what a click there would go to (ui:GetTopElementAt, an
--     enabled element's top: a window, a dialog, a menu, a HUD's button);
--     whatever the top, an open dropdown, a screen that wants clicks
--     (ui_utils.clicks_wanted), the pause menu, the app's
--     O.on_ui(x, y). A layer to be seen and not clicked is not enabled
--     (Urho3D's default for a UIElement, a Text, a BorderImage); one that
--     must be, a picture of the world (the Signals view's), has the var
--     "kit_view" set on its top: the pointer there is the view's
--   kit.pointer_ui() -> whether the pointer is the UI's now: a button held,
--     whose its press was (a drag off a window stays the window's, one from
--     the view over a window the view's); with the cursor hidden never
--   kit.mouse_held(b) -> button b held by a press the view had
--   kit.keys_ui(key) -> whether the key is the UI's: a field has the focus
--     (a button keeps the focus after a click, and takes no keys; so does
--     a list or a panel's ScrollView, clicked on a label or a gap, and the
--     editor's nudges and the view's arrow turn keep their keys)
local HAS_AT = select(2, pcall(function()
	return magic.ui.GetTopElementAt ~= nil
end)) == true
-- simplified: a client older than GetTopElementAt sees the root's own
-- enabled children by their rects (a hotbar's slots under a plain layer
-- missed, priority ignored); the client's update is the upgrade
local function top_at(x, y)
	if HAS_AT then
		return magic.ui:GetTopElementAt(x, y)
	end
	local r, sc = magic.ui.root, magic.ui.scale
	for i = r:GetNumChildren() - 1, 0, -1 do
		-- (nil: a child the sandbox does not hand out, the trusted overlay's)
		local c = r:GetChild(i)
		if c and c.visible and c.enabled then
			local p, s = c.screenPosition, c.size
			if x >= p.x * sc and y >= p.y * sc and
					x < (p.x + s.x) * sc and y < (p.y + s.y) * sc then
				return c
			end
		end
	end
	return nil
end
function M.over_ui(x, y)
	local t = top_at(x, y)
	local more = ui_utils.dropdown_open() or ui_utils.clicks_wanted() or
			(E.menu ~= nil and E.menu.held()) or
			(O.on_ui ~= nil and O.on_ui(x, y)) or false
	return (t ~= nil and t:GetVar("kit_view") == "") or more, t, more
end
local press_ui = {}
magic.SubscribeToEvent("MouseButtonDown", function(_, data)
	local mp = magic.input:GetMousePosition()
	press_ui[data:GetInt("Button")] = magic.input.mouseVisible and
			M.over_ui(mp.x, mp.y)
end)
-- (the buttons held, begun on the view: the UI's now)
function M.press_let_go()
	for b in pairs(press_ui) do
		press_ui[b] = true
	end
end
function M.pointer_ui()
	if not magic.input.mouseVisible then
		return false
	end
	for b, ui in pairs(press_ui) do
		if magic.input:GetMouseButtonDown(b) then
			return ui
		end
	end
	local mp = magic.input:GetMousePosition()
	return M.over_ui(mp.x, mp.y)
end
function M.mouse_held(b)
	return magic.input:GetMouseButtonDown(b) and not press_ui[b]
end
function M.keys_ui()
	local f = magic.ui.focusElement
	return f ~= nil and f:GetTypeName() == "LineEdit"
end
log:info("kit: the UI's pointer by " .. (HAS_AT and "GetTopElementAt" or
		"the root's children (an older client)"))
-- A check's older client: "event kit_ui_by_children" has the pointer by
-- the root's children from then on
magic.SubscribeToEvent("command_seq:kit_ui_by_children", function()
	HAS_AT = false
	log:info("kit: the UI's pointer by the root's children (the check's)")
end)
-- A check's window, in none of Kit's lists, with a field ("kit test
-- field") and under it a panel's gap (a ScrollView, 140 down to 8 above
-- its bottom): "event kit_test_window x y w h" (pixels) puts it up, with
-- no parameter takes it down
local test_window = nil
magic.SubscribeToEvent("command_seq:kit_test_window", function(_, data)
	if test_window then
		test_window:Remove()
		test_window = nil
	end
	local p = {}
	for v in data:GetString("Param"):gmatch("%d+") do
		p[#p + 1] = math.floor(tonumber(v) / magic.ui.scale)
	end
	if #p == 4 then
		test_window = magic.ui.root:CreateChild("Window")
		test_window:SetStyleAuto()
		test_window:SetPosition(p[1], p[2])
		test_window:SetFixedSize(p[3], p[4])
		local f = test_window:CreateChild("LineEdit")
		f:SetStyleAuto()
		f:SetName("kit test field")
		f:SetPosition(8, 8)
		f:SetFixedSize(math.max(8, p[3] - 16), 24)
		local g = test_window:CreateChild("ScrollView")
		g:SetStyleAuto()
		g:SetPosition(8, 140)
		g:SetFixedSize(math.max(8, p[3] - 16), math.max(8, p[4] - 148))
	end
	log:info("kit: the test window " .. (#p == 4 and "up" or "down"))
end)

-- [KIT_UI_KEYS] While a screen of Kit's UI has the keys (ui.lua's
-- kit.ui_keys) play gets none: only Edit mode's key goes
local function withheld(id)
	return id ~= "edit" and M.ui_keys ~= nil and M.ui_keys()
end

local function is_key(id, key)
	local c = S.code[id]
	return c ~= nil and c ~= 0 and c == key
end

function M.key(id, key)
	return is_key(id, key) and not withheld(id)
end
-- A world action is on the key (Kit's own keys give way to the game's:
-- rec.lua's mark)
function M.world_key(key)
	for _, k in ipairs(S.list or {}) do
		if k.world and is_key(k.id, key) then
			return true
		end
	end
	return false
end

-- ---- The gamepad: the first game controller (SDL's layout), read
-- through the sandbox's Input:GetControllerButtonDown and
-- GetControllerAxis (client/core/urho3d/safe_classes.lua).
-- simplified: its buttons fixed (pad above), not rebindable: the key
-- store keeps key names; a pad column in it is the upgrade
local HAS_PAD = select(2, pcall(function()
	return magic.input.GetControllerAxis ~= nil
end)) == true
log:info("kit: the gamepad " .. (HAS_PAD and "read" or
		"not read (no Input:GetControllerAxis)"))
local function pad_button(b)
	return b ~= nil and HAS_PAD and magic.input:GetControllerButtonDown(b)
end
-- [KIT_SMALL_PIECES] a world action's mouse button held (not on a touchscreen:
-- a tap reads as the left button)
local function mouse_button(b)
	return b ~= nil and not TOUCH and M.mouse_held(b)
end
-- An axis (0, 1: the left stick's x and y; 2, 3: the right's), -1..1, 0
-- inside a dead zone
function M.pad_axis(i)
	if not HAS_PAD then
		return 0
	end
	local v = magic.input:GetControllerAxis(i)
	return math.abs(v) > 0.2 and v or 0
end

function M.key_down(id)
	local c = S.code[id]
	return not withheld(id) and ((c ~= nil and c ~= 0 and
			magic.input:GetKeyDown(c) and not M.keys_ui(c)) or
			pad_button(S.pad[id]) or false)
end

-- Whether the action's key went down since the last frame
function M.key_press(id)
	local c = S.code[id]
	return c ~= nil and c ~= 0 and not withheld(id) and
			magic.input:GetKeyPress(c) and not M.keys_ui(c)
end

function M.key_name(id)
	local k = S.by_id[id]
	if not k then
		return nil
	end
	return S.name[id]
end

function M.key_text(s)
	if type(s) ~= "string" or not s:find("{key:", 1, true) then
		return s
	end
	-- [KIT_TEXT_PLACEHOLDER] {key:<action>}: its key, bare (a touchscreen:
	-- the on-screen control's label, controls.lua's); "(unbound)"; an
	-- unknown action as written
	return (s:gsub("{key:([%w_]+)}", function(id)
		local k = S.by_id[id]
		if not k then
			return nil
		end
		return TOUCH and M.touch_label and M.touch_label(id) or
				(S.name[id] ~= "" and S.name[id]) or k.mouse or "(unbound)"
	end))
end

function M.world_actions()
	return S.world
end
-- Changes as the keys or the world's actions do (the touch bar's again)
function M.keys_version()
	return S.version
end

-- ---- The world's actions sent: pressed in play, let go
function M.press_action(name, down)
	down = down and true or false
	if (S.held[name] or false) == down then
		return
	end
	S.held[name] = down or nil
	log:info("kit: action " .. name .. (down and " pressed" or " released"))
	buildat.send_packet("kit:action", name .. (down and " 1" or " 0"))
end

local function playing()
	return not E.editing and not M.keys_ui() and not (O.paused and O.paused())
			and not ui_utils.mouse_look_paused() and not withheld()
end

buildat.sub_packet("kit:actions", function(data)
	local l = network.parse_json(data)
	local w = {}
	for _, a in ipairs(type(l) == "table" and l or {}) do
		if type(a) == "table" and type(a.name) == "string" then
			w[#w + 1] = {name = a.name, key = tostring(a.key or ""),
				label = tostring(a.label or ""), mouse = a.mouse}
		end
	end
	S.world = w
	-- Gone ones let go
	local known = {}
	for _, a in ipairs(w) do known[a.name] = true end
	for name in pairs(S.held) do
		if not known[name] then
			S.held[name] = nil
		end
	end
	declare()
	log:info("kit: the world's actions: " .. #w)
end)

magic.SubscribeToEvent("KeyDown", function(_, data)
	if data:GetBool("Repeat") or not playing() then
		return
	end
	local key = data:GetInt("Key")
	for _, a in ipairs(S.world) do
		if M.key(a.name, key) then
			M.press_action(a.name, true)
		end
	end
end)

magic.SubscribeToEvent("KeyUp", function(_, data)
	local key = data:GetInt("Key")
	for _, a in ipairs(S.world) do
		-- (let go while a screen has the keys too)
		if is_key(a.name, key) and not pad_button(S.pad[a.name]) and
				not mouse_button(S.button[a.name]) then
			M.press_action(a.name, false)
		end
	end
end)

-- Play's presses on the gamepad (as a key's KeyDown would be), the world's
-- held ones let go out of play
local pad_cbs = {}
function M.on_pad_press(id, fn)
	pad_cbs[id] = fn
end
magic.SubscribeToEvent("Update", function()
	local play = playing()
	for _, k in ipairs(S.list) do
		local b, m = S.pad[k.id], S.button[k.id]
		if b or m then
			local down = (pad_button(b) or mouse_button(m)) and play
			if down ~= (S.pad_was[k.id] or false) then
				S.pad_was[k.id] = down
				if k.world then
					M.press_action(k.id, down)
				elseif down and pad_cbs[k.id] then
					pad_cbs[k.id]()
				end
			end
		end
	end
	if not play then
		for name in pairs(S.held) do
			M.press_action(name, false)
		end
	end
end)

-- Kit's own until the app declares (Workbench, skeldat: kit.declare_keys)
declare()
end
-- vim: set noet ts=4 sw=4:
