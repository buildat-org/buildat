-- Buildat: apps/floorplanner/client_lua/keys.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **The key bindings**: the table the editor's keys are read from, so a
-- key cannot be bound here and missed there. They are the client's key
-- store's ([FP_KEYS_STORE]): declared there, bound on its keys page (the
-- pause menu's Keys...), and read again here after it. The movement keys,
-- noclip and chat under the store's shared names. LISTED are fixed, shown
-- for the user's sake in the Client settings.
local magic = require("buildat/extension/urho3d")

local M = {}

M.BINDINGS = {
	{action = "forward", key = magic.KEY_W, what = "Forward",
		shared = "move.forward"},
	{action = "back", key = magic.KEY_S, what = "Back",
		shared = "move.back"},
	{action = "left", key = magic.KEY_A, what = "Left",
		shared = "move.left"},
	{action = "right", key = magic.KEY_D, what = "Right",
		shared = "move.right"},
	{action = "up", key = magic.KEY_SPACE, what = "Up (3D; noclip)"},
	{action = "down", key = magic.KEY_C, what = "Down"},
	{action = "use", key = magic.KEY_E, what = "Open, close or switch"},
	{action = "noclip", key = magic.KEY_F, what = "Noclip (walking)",
		shared = "noclip"},
	{action = "sit", key = magic.KEY_P, what = "Sit and stand (walking)"},
	{action = "turn_view_left", key = magic.KEY_LEFT, what = "Turn the view left"},
	{action = "turn_view_right", key = magic.KEY_RIGHT, what = "Turn the view right"},
	{action = "tilt_up", key = magic.KEY_UP, what = "Tilt the view up"},
	{action = "tilt_down", key = magic.KEY_DOWN, what = "Tilt the view down"},
	{action = "view_2d", key = magic.KEY_F1, what = "2D view"},
	{action = "view_3d", key = magic.KEY_F2, what = "3D view"},
	{action = "view_walk", key = magic.KEY_F3, what = "Walk"},
	{action = "select", key = magic.KEY_V, what = "Select tool"},
	{action = "node", key = magic.KEY_N, what = "Nodes tool"},
	{action = "wall", key = magic.KEY_B, what = "Wall tool"},
	{action = "room", key = magic.KEY_R, what = "Room tool"},
	{action = "box", key = magic.KEY_O, what = "Object tool"},
	{action = "hosted", key = magic.KEY_I,
			what = "Wall items tool"},
	{action = "voxel", key = magic.KEY_K, what = "Voxels tool"},
	{action = "paint", key = magic.KEY_M, what = "Material tool"},
	{action = "measure", key = magic.KEY_Q, what = "Measure tool"},
	{action = "turn_left", key = magic.KEY_Z, what = "Turn the selection left"},
	{action = "turn_right", key = magic.KEY_X, what = "Turn the selection right"},
	{action = "delete", key = magic.KEY_DELETE, what = "Delete the selection"},
	{action = "grid", key = magic.KEY_G, what = "Next grid size"},
	{action = "angle", key = magic.KEY_H, what = "Next angle step"},
	{action = "flat", key = magic.KEY_L, what = "The plan's look: lit, flat, technical"},
	{action = "electrical", key = magic.KEY_J, what = "The Electrical view"},
	{action = "next_user", key = magic.KEY_U, what = "To the next user's view"},
	{action = "chat", key = magic.KEY_T, what = "Chat",
		shared = "chat"},
}
M.LISTED = {
	"Escape: the menu, or cancel",
	"Ctrl+Z: undo, Ctrl+Y: redo",
	"Ctrl+D: copy, Ctrl+L: linked clone",
	"Ctrl+C, Ctrl+V: copy and paste, also between plans",
	"Ctrl+G: group objects, Ctrl+Shift+G: ungroup",
	"Double click or Alt+click: one object of a group",
	"Shift: faster; the angle step. Ctrl: a free node drag",
	"0 - 9, Enter: a typed length",
}

M.BIND = {}
for _, b in ipairs(M.BINDINGS) do
	M.BIND[b.action] = b
end

-- simplified: an unknown action errors here rather than reading as no key
function M.key(action)
	return M.BIND[action].key
end
function M.name(action)
	return magic.input:GetKeyName(M.BIND[action].key)
end
function M.down(action)
	return magic.input:GetKeyDown(M.BIND[action].key)
end

-- Declared to the store and each one's key read back: at start, and after
-- the keys page. An action the store has no key for has none (0).
function M.load()
	local list = {}
	for i, b in ipairs(M.BINDINGS) do
		b.default = b.default or magic.input:GetKeyName(b.key)
		list[i] = {id = b.action, label = b.what, default = b.default,
			shared = b.shared}
	end
	local names = buildat.declare_keys(nil, "Floor planner", list)
	for _, b in ipairs(M.BINDINGS) do
		local name = type(names) == "table" and names[b.action] or b.default
		b.key = magic.input:GetKeyFromName(name or "")
	end
end

M.load()

return M
