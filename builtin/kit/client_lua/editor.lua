-- Buildat: builtin/kit/client_lua/editor.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [KIT] stage 3, Kit's editor on the client (builtin/kit/api.h says what
-- the server takes); its UX apps/floorplanner's ([KIT] stage 4e2: "do what
-- floorplanner does"). module.lua runs this file with what it shares.
-- ([KIT_EDITOR_LOCALS] its second half, input and drawing: editor_input.lua)
--   kit.editor{scene = scene, camera = camera_node, ground_y = 1,
--       solid = function(x, y, z) return <a voxel there> end,
--       bar = false, menu = function() <the app's pause menu> end,
--       set_camera = function(node) <the app's camera for its world> end}
-- An entity's cell is the voxel at its position (centred on it, as
-- voxelworld's are). solid (optional) is the app's voxels, which a click
-- points at; ground_y the cells' y where no voxel is met; camera the
-- app's own (walking's); set_camera tells the app which camera draws
-- (voxelworld.set_camera); menu opens the app's menu (a touchscreen's
-- Menu button; Escape's otherwise). ([KIT] stage 6a) viewport (optional):
-- a function giving the app's own viewport for the walk view (its render
-- path: skeldat's sky), else Kit's (its controls' effects).
-- The keys below are the defaults: each is an action of input.lua's, the
-- player's to rebind ([KIT_INPUT_ACTIONS]); Ctrl, Shift and Escape fixed.
-- F6 or "Edit" asks the server for edit mode; with edit rights (the
-- server's admin, a builder) the server answers with the palette and the
-- authored tree. Floorplanner's, here:
--   - **Three views**, the top bar's dropdown or F1, F2, F3: 2D (an
--     orthographic camera looking down from the cut height, which the
--     bar's Cut - and + move, north up), 3D (a free camera: WASD, Space
--     and C, faster the higher it is, as the plan's zoom, Shift faster;
--     the arrows turn it with nothing selected), and
--     walking (the app's own camera and its walk). 2D: the middle drag
--     and WASD pan, the wheel zooms about the pointer; a right drag goes
--     into 3D orbiting, let go north-up straight down back into the plan.
--     3D: the right drag orbits round what the pointer is on, the middle
--     drag pans in the world-axis plane nearest the view's ([KIT_PAN_PLANE]:
--     looking down XZ, from the side XY or YZ; the point grabbed kept under
--     the pointer), the wheel goes toward it. Walking at the pointer, the
--     right drag turns; a click on the view goes up into the crosshair
--     (the mouse looks, the clicks act at the crosshair) and Escape comes
--     back down. Walking with the voxels tool on, the wheel steps the
--     voxel in hand through the Voxel list, Shift+wheel its shape,
--     Ctrl+Shift+wheel its tint ([KIT_WALK_WHEEL])
--   - **The same tools in every view**: what a click would do is shown on
--     what is pointed at (kit.HOVER's frame) and said at the bottom
--     ("Left: ... Right: ..."), nothing where a click does nothing; a click
--     selects (Shift: adds or takes out), a click on nothing lets go; a
--     drag from nothing (or from what is not selected) selects by a box
--     (as floorplanner, in every view); a drag of the selection moves it
--     on the ground by the grid (the bar's Grid, G), one edit; the
--     selection's knob (the circle's) turns it by the angle step (the
--     bar's Angle, H; Z and X turn it a step), one edit; the arrows nudge
--     it a grid step (Shift: a quarter), Page Up and Down up and down;
--     Delete deletes it, Ctrl+D duplicates it, Ctrl+Z undoes this
--     editor's last edit, Tab selects the next entity in the order last
--     accessed (clicked on, edited, made or duplicated: the top; Tab's
--     own selection moves nothing), Shift+Tab the other way
--   - **The panel** (left; [KIT_EDITOR_PANELS]): its tabs are the tools,
--     each tab's body (it scrolls) the tool's options -- Place,
--     Terrain (T), Voxels (N; V is push-to-talk, [VOICE_CHAT]); Box (B), Entities, Items and Sounds, in
--     two rows
--     ([KIT_TABS_TWO_ROWS]); the tabs and the 3D camera as the builder
--     left them in the project, kit.remember ([WB_EDITOR_VIEW_MEMORY]).
--     Place: a type or
--     prefab dragged onto the view goes where it is let go (its ghost
--     there meanwhile), or clicked it is placed by the clicks on the view
--     until Escape, a right click or a click on it again (floorplanner's
--     Object tool); a type with no position, clicked, has a menu instead:
--     Place (in the scene edited, at once), Favourite, Cancel
--     ([KIT_PALETTE_MENU]). [KIT_CUSTOM_TYPES] "New type..." over the
--     list, and the inspector's "Edit type" on a local/<name> component:
--     the custom type's files in two fields, Save putting it live (its
--     error said under them). Voxels: its Voxel list puts a voxel type in hand
--     (O.pick_voxel(name), the app's placing) and the voxels tool on,
--     "none" away; and "New voxel type..." makes a builder's own: a
--     texture (Kit's or an uploaded PNG), kind, solid, transparent, light,
--     friction, surface. Entities: the entities listed to select (tabs:
--     Game-wide, Scene, Positioned). [KIT_ITEMS_TAB] Items: the item
--     types by group (a search), one selected its sheet in the inspector,
--     each copied as new, given to oneself in play, deleted (the
--     project's own), dragged into the view as a kit/pickup of it.
--     [KIT_SOUNDS] Sounds: the
--     project's named sounds (blip's parameters), each played, edited in
--     blip's designer (its Save writes it back), copied as new or deleted;
--     "New sound..." names one and opens the designer
--   - **The voxels tool** (N, or the panel's Voxels; an app
--     with solid): a left click places the voxel in hand on the face
--     pointed at, Shift+left digs the voxel pointed at, each one undo;
--     walking as play ([KIT_PLAYTEST_TWEAKS]): the left button digs, the
--     right one places (a touchscreen: a tap digs, a finger held places),
--     at the crosshair within play's reach (reach, 6 cells by default),
--     Escape out of the crosshair first; the other views at the pointer
--   - **Links dragged**: the selected entity's outputs are ports beside
--     it; one dragged onto another entity's input (its ports show as the
--     drag is over it) links them, onto the entity a link to its one
--     input. The inspector's "Link <output>" and then "To <input>" too
--   - **What a click picks** ([KIT_SELECT_BURIED], user): an entity
--     anywhere along the ray, through voxels (one under the ground too),
--     to select, for its menu, to link to and in the hover; voxels hide
--     what is behind them only while they are worked on (pick's
--     voxel_work()) and for the camera's pivot
--   - **A right click** (held, it looks) on an entity: its menu -- Delete,
--     Duplicate, Make prefab..., Restart this (Running) -- for the
--     selection if it is in it; on nothing it lets go of the selection
--   - the inspector (right): the selected entity's instances, their
--     parameters in ui_utils' settings_form, "Apply" sends them; its x, y
--     and z typed in and "Move" (the selection by as much), "Delete"
--     (the selection, a game-wide entity too); ([KIT_TRY_INPUTS]) "Try:"
--     a button per input (a value field beside one that takes a value)
--     sends it to the entity as a link would, running the game first
--     while Ended; what it emitted is shown a moment ("→ opened");
--     ([KIT_REPARENT_BUTTONS]) "Switch parent" and then an entity clicked
--     (the view's or the list's; Escape or the button again cancels) puts
--     it under that one, "Un-parent" back under the scene; a UI element's
--     new parent may be a panel ([KIT_PANEL_PARENT]), which it is then in;
--     ([KIT_ROOT_EDIT]) one with no position "Onto the app root" (every
--     scene's: the Game-wide list's) and "Into this scene" back; a
--     no-position type's palette menu "Place on the app root"
--   - every entity drawn as a box, the selected ones yellow, links as
--     lines, and a type's gizmo (a sphere or a box), in edit mode only
--   - the admin's: who is here, each "Builder: yes/no" to grant or take
--     edit rights; ([KIT] stage 4c) the builders with the tools on, each
--     in a colour: another's selection outlined in theirs with their name
--     over it (the builders' panel, below at the
--     left); "Save as start" (the bar, Running); the builds the last End
--     discarded until the next Run: "Keep them", or "Choose..." a
--     player's; "Always keep builds" (the game's settings window's Kit
--     section)
--   - **A touchscreen** (BUILDAT_TOUCH=1, [FP_TOUCH]'s): a tap is a click,
--     a finger dragged on the selection moves it (on a port links, on the
--     knob turns), elsewhere it moves the view (2D: pans; 3D: pans; two
--     fingers pinch to zoom, in 2D pan together and in 3D orbit round the
--     middle; walking: the app's), held still it is the right click; the
--     bar at the lower right: Undo, Delete, Cancel (Escape); the top bar's
--     Menu; the panels folded on a narrow screen, the bar's Tools and
--     Inspector open one
-- Kit's top bar, for a builder: the tools ("Edit", "Play mode" while they
-- are on; F6; play mode Runs the game if it has Ended) and the server's
-- state ("Run" while Ended, "End" while Running: End puts the start
-- back; [KIT_PLAYTEST_TWEAKS], Play and Stop before; none of it, nor
-- Save as start, the discarded builds or "Always keep builds", in a
-- persistent world, [KIT] stage 6a2);
-- kit.editor{bar = false} leaves it out of play for an app's own menu
-- (the tools always have theirs): kit.can_edit(), kit.editing(),
-- kit.running() (and kit.by(), who), and kit.set_tools(on),
-- kit.toggle_tools(), kit.play(), kit.stop(), kit.save_as_start() do what
-- the bar does; kit.on_change(fn) calls fn() as any of the states changes.
-- kit.add_menu_items(menu) puts Edit and Run/End (a builder's) and
-- Credits... (everyone's) in extensions/
-- pause_menu's menu and Kit's Escape first (kit.escape(): the context
-- menu, a drag, placing, a pending link, the crosshair; true when taken).
-- [KIT_SIGNALS_VIEW] F5 or the dropdown: Signals, the composition's links as a
-- table over the whole window (signals.lua).
-- kit.view() ("2d", "3d", "front", "walk", "hud" or "signals": the app walks only in
-- "walk" while editing), kit.looking() (the editor's crosshair: the app's mouse looks).
-- [KIT_PLANE] The Front view ("front"): [KIT_CRAG_PLAYTEST_1] 2D (F1, the
-- dropdown's 2D) in a game whose kit/controls camera is side, no entry of
-- its own (game-wide; a scene's own later). Flat along +z at kit/controls' plane
-- (the server's plane_depth: the spawn's, a whole z), what is nearer than
-- kit/controls' side_clip in front of it clipped (0.55: its layer's front);
-- a placing goes in the plane's cell under the pointer (the
-- first free one up), a drag moves in x and y; it pans and zooms as 2D does
-- (and pans with the right drag), the voxels tool digs the plane's cell under
-- the pointer and places in it or the first free one over it. kit/polygon is
-- drawn and edited there (polygon_edit.lua).
-- simplified: no caps as the plan's (caps.lua): a cell of the layer with a
-- solid one in front of it has no face toward the view (Workbench's floor
-- shows nothing in the layer); caps.lua cutting along z is the upgrade
-- kit.selected(): the id last selected, kept after edit mode.
-- simplified: one edit per entity for a Delete of several; a duplicate
-- one cell along +x; the windows rebuilt whole on each state
return function(K)
local M, E, O, P = K.M, K.E, K.O, K.P
local magic = require("buildat/extension/urho3d")
local ui_utils = require("buildat/extension/ui_utils")
local network = require("buildat/extension/network")
local aitta = require("buildat/extension/aitta")
local log = K.log
local send, color, row, text, label, button, edit, v3 = K.send, K.color,
		K.row, K.text, K.label, K.button, K.edit, K.v3
local WARN, DIM, STYLE = K.WARN, K.DIM, K.STYLE

-- The editor's own state: E's beside the shared
local function init(t, k, v)
	if t[k] == nil then
		t[k] = v
	end
end
for k, v in pairs({state = nil, link = nil, pending = {},
		status = "", windows = {}, builders = {}, seen = {}, labels = {},
		label_text = {}, listeners = {}, discarded = {}, always_keep = false,
		choose = false, prefab_name = "", logs = {}, flows = {},
		package_name = "my_prefabs", credits = {}, try_values = {},
		voxel_form = {name = "my_voxel", texture = "kit/stone.png", kind = "solid",
			solid = true, transparent = false, light = 0, friction = 1,
			blast_resist = 0,
			surface = "", group = "", level = 0, drop = ""}}) do
	init(E, k, v)
end
-- Floorplanner's S: the view, the cameras and what the pointer is doing
local S = {view = "walk", sel = {}, primary = nil, grid = 1, angle = 4,
	pos = nil, yaw = 0, pitch = 30, cx = 0, cz = 0, span = 24, cut = nil,
	press = nil, drag = nil, right_click = nil, mx = 0, my = 0,
	placing = nil, crosshair = false, fingers = {}, folds = {},
	touch = buildat.get_env("BUILDAT_TOUCH") == "1"}
M.S = S

-- [KIT_PLAYTEST_TWEAKS] Tab's order: the entities last clicked on, edited,
-- made or duplicated first (S.recent, ids), the rest after them by id;
-- S.tab_at where Tab walks from, the top again at each of those
S.recent = {}
-- **The editor's text size** ([KIT_EDITOR_FONT]): the client's preference
-- kit_editor_font, a percent (default 80) set in the game settings, as a
-- share; editor_input.lua scales the panels (W) to it each frame, and what
-- is laid out against the screen's room divides the room by it
S.font = (buildat.declare_preference and
		buildat.declare_preference("kit_editor_font", function(v)
			S.font = v / 100
			if M.font_changed then
				M.font_changed()
			end
		end) or 80) / 100
local function touch(id)
	for i, x in ipairs(S.recent) do
		if x == id then
			table.remove(S.recent, i)
			break
		end
	end
	table.insert(S.recent, 1, id)
	S.tab_at = 1
end
do
	local send_ = send
	local EDITS = {set = true, move = true, link = true, unlink = true,
		rename = true}
	send = function(j)
		if EDITS[j.op] then
			for _, id in ipairs(j.ids or {j.id}) do
				touch(id)
			end
		end
		-- [KIT_PREFAB_ROOT] prefabs.lua
		if j.op == "move" or j.op == "set" then
			K.prefab_moving(j)
		end
		K.prefab_bench_sent(j)
		return send_(j)
	end
end

-- Floorplanner's: the grid steps (cells) and the angle steps (degrees, its
-- for objects 15), the pixels a press may move and still be a click, a
-- knob or port is pointed within, a right press may move and be a click
local GRID_STEPS = {1, 0.5, 0.25, 1 / 16}
local ANGLE_STEPS = {false, 1, 5, 15, 45, 90}
local DRAG_PX = 4
local SNAP_PX = 12
local RIGHT_CLICK_PX = 5
-- [KIT_PLAN_3D_SKY] How high over the cut a plan's 3D view starts at most
local PLAN_3D_MAX_H = 100
local LONG_PRESS_US = 500000
local VIEW_NAMES = {["2d"] = "2D", ["3d"] = "3D", walk = "Walk", hud = "HUD",
	signals = "Signals", front = "2D (front)"}
-- [KIT_INPUT_ACTIONS] each view's key's action (input.lua)
local VIEW_KEYS = {["2d"] = "view_2d", ["3d"] = "view_3d", walk = "view_walk",
	hud = "view_hud", signals = "view_signals"}
-- The views in the bar's list (the Front view is 2D's in a side game)
local VIEW_ORDER = {"2d", "3d", "walk", "hud", "signals"}
-- How far a click looks for a voxel, in cells
local MAX_RAY = 128

-- [FP_TOUCH] 4: a finger is broader than a pointer, and a pixel a device's
local function px(n)
	return S.touch and n * 2 * magic.ui.scale or n
end

function M.selected()
	return S.primary
end

-- Whether this player is in edit mode now: an app with a mouse look lets
-- the pointer go for the editor's clicks
function M.editing()
	return E.editing
end

function M.can_edit()
	return E.can_edit
end

function M.running()
	return E.running
end

function M.by()
	return E.by
end

function M.view()
	return S.view
end

-- The editor's crosshair: walking, the mouse held for the view
function M.looking()
	return E.editing and S.view == "walk" and S.crosshair and not S.touch
end

function M.on_change(fn)
	E.listeners[#E.listeners + 1] = fn
end

local function changed()
	for _, fn in ipairs(E.listeners) do
		fn()
	end
end

function M.set_tools(on)
	if not on and E.editing and S.primary and M.ask_unapplied(S.primary,
			function() M.set_tools(on) end) then
		return
	end
	-- [KIT_PLAYTEST_TWEAKS] play mode runs the game if it has ended
	if not on and E.editing and not E.running then
		M.play()
	end
	send({op = "mode", on = on == true})
end

function M.toggle_tools()
	M.set_tools(not E.editing)
end

function M.play()
	send({op = "play"})
end

function M.stop()
	send({op = "stop"})
end

local people, people_key, people_rows
-- [KIT_TRY_INPUTS] The inspector's Try: entity id's input sent to it, the
-- value typed (s) read as the input's type ty takes it; Ended, the game
-- Run first (as play mode does)
function M.try(id, input, ty, s)
	s = s or ""
	local v, ok = nil, true
	if ty == "number" or ty == "entity" then
		v = tonumber(s)
		ok = v ~= nil
	elseif ty == "bool" then
		ok = s == "true" or s == "false"
		v = s == "true"
	elseif ty == "position" then
		local x, y, z = s:match(
				"^%s*(%-?[%d.]+)[%s,]+(%-?[%d.]+)[%s,]+(%-?[%d.]+)%s*$")
		v = x and {tonumber(x), tonumber(y), tonumber(z)}
		ok = v ~= nil
	elseif ty == "string" then
		v = s
	elseif ty == "any" and s ~= "" then
		v = tonumber(s) or s
	end
	if not ok then
		E.status = "Try " .. input .. ": " .. (ty == "position" and
				"needs three numbers" or ty == "bool" and "needs true or false" or
				"needs a " .. ty)
		return people()
	end
	if not E.running then
		M.play()
	end
	log:info("kit editor: try " .. id .. "'s " .. input .. (v ~= nil and
			" " .. tostring(type(v) == "table" and table.concat(v, ",") or v) or
			""))
	send({op = "try", id = id, input = input, value = v})
end

function M.save_as_start()
	send({op = "save_start"})
end

-- What this builder has selected, for the others
local function focus()
	send({op = "focus", sel = S.primary or 0})
end

-- Every authored entity, of every scene
local function all_entities()
	local r = {}
	for _, e in ipairs(E.state and E.state.authored and
			E.state.authored.entities or {}) do
		r[#r + 1] = e
	end
	return r
end

-- [KIT_SCENES] The scene an entity is in (its scene entity's name; nil
-- for the root's and the scenes themselves)
local scene_cache = {state = nil, by = {}, of = {}}
local function scene_name(e)
	if scene_cache.state ~= E.state then
		scene_cache = {state = E.state, by = {}, of = {}}
		for _, x in ipairs(all_entities()) do
			scene_cache.by[x.id] = x
		end
	end
	local by = scene_cache.by
	if e.id and scene_cache.of[e.id] ~= nil then
		return scene_cache.of[e.id] or nil
	end
	local found = false
	local id = e.parent
	for _ = 1, 64 do
		local x = by[id]
		if not x then
			return nil
		end
		if x.kind == "scene" then
			found = x.name
			break
		end
		id = x.parent
	end
	if e.id then
		scene_cache.of[e.id] = found
	end
	return found or nil
end

-- The scene the editor is in
local function current_scene()
	return E.state and E.state.scene or ""
end

-- The authored entities the editor sees: the root's, the scenes, and
-- those of the scene it is in
-- (kept while the state is the same table, as scene_cache: a new list a
-- call was a pass over Brimstone's 575 a call, several a frame. Callers
-- read it, none changes it)
local ents_cache = {}
local function entities()
	local cur = current_scene()
	if ents_cache.state == E.state and ents_cache.cur == cur then
		return ents_cache.r
	end
	local r = {}
	for _, e in ipairs(all_entities()) do
		local s = scene_name(e)
		if s == nil or s == cur then
			r[#r + 1] = e
		end
	end
	ents_cache = {state = E.state, cur = cur, r = r}
	return r
end

-- [KIT] stage 4d: the round's own entities (made in play) and the players,
-- shown and selected, not edited (those of the scene it is in)
local function made()
	local r = {}
	local cur = current_scene()
	for _, e in ipairs(E.state and E.state.made or {}) do
		local s = scene_name(e)
		if s == nil or s == cur then
			r[#r + 1] = e
		end
	end
	return r
end

local function find(id)
	for _, e in ipairs(all_entities()) do
		if e.id == id then
			return e
		end
	end
	for _, e in ipairs(made()) do
		if e.id == id then
			return e, true
		end
	end
end

local function type_of(t)
	return E.state and E.state.types and E.state.types[t] or {}
end

-- [KIT_NESTING] The tree of the positioned entities: each one's children
-- (by its id), in the order they were added. A row's pos and yaw are the
-- world's (the server's edit_state; the save keeps them in the parent's
-- frame). In one table: the file's locals are at Lua's 200
local NT = {cache = {}}

-- [KIT_PHONE_EDITING] The root's width at the client's UI fit x1 (its
-- FitFactor): what a panel is laid out to does not follow the fit, which
-- it would push down further as the root grew
function NT.fit1_w()
	return math.floor(magic.ui.root.width *
			(tonumber(magic.ui.root:GetVar("FitFactor")) or 1) + 0.5)
end

-- [KIT_PHONE_EDITING] On a touchscreen a panel at most the screen's width
-- at the fit x1 less margin: one wider (the builders' box, the inspector,
-- for a frame before the editor's text size scales them) fitted the UI down
function NT.cap_w(margin)
	return S.touch and NT.fit1_w() - margin or nil
end

-- [KIT_BOARD_START] Edit mode with the scene's first entity that has a
-- component of type t selected, seen as in play (the Walk view: a tabletop's
-- camera over its board): an app's way in for who never edited
function M.edit_first(t)
	NT.edit_first = t
	M.set_tools(true)
end

-- [KIT_SIGNALS_VIEW] Whether the Signals table has the window now
function NT.sig()
	return E.editing and S.view == "signals"
end

-- The views with the world's clicks and keys not taken
function NT.world_off()
	return E.editing and (S.view == "hud" or S.view == "signals")
end
-- [KIT_HUD_STYLE] kit/game_rules' entity and component: the scene's own,
-- else the root's (nil: none)
function M.rules_entity()
	local cur, id, comp = current_scene(), nil, nil
	for _, e in ipairs(all_entities()) do
		if not e.pos then
			for i, c in ipairs(e.components or {}) do
				if c.type == "kit/game_rules" then
					local s = scene_name(e)
					if s == cur then
						return e.id, i - 1
					elseif s == nil then
						id, comp = e.id, i - 1
					end
				end
			end
		end
	end
	return id, comp
end

-- [KIT_HUD_STYLE] "Copy style from...": a UI element's style parameters
-- (never its position, text or wiring) onto another's. A type's own prefix
-- where they live beside others (its parameters' names start with it)
NT.STYLE_KEYS = {"style", "form", "direction", "color", "background", "border",
	"size", "blink_below", "width", "height", "appear", "on_change",
	"pulse_below"}
NT.STYLE_PREFIX = {["kit/game_rules"] = "health_", ["kit/arena"] = "hud_",
	["kit/flag"] = "hud_", ["kit/goal"] = "hud_"}

-- The prefix of a component with a style (nil: it has none)
function NT.style_prefix(ctype)
	local pre = NT.STYLE_PREFIX[ctype] or ""
	return (type_of(ctype).params or {})[pre .. "style"] and pre or nil
end

-- Those with a style but the component `id`, `ci` ({label, "<id> <comp>"})
function NT.style_sources(id, ci)
	local list = {{"pick one", ""}}
	for _, e in ipairs(entities()) do
		for i, c in ipairs(e.components or {}) do
			if NT.style_prefix(c.type) and (e.id ~= id or i ~= ci) then
				list[#list + 1] = {NT.entity_label(e), e.id .. " " .. i}
			end
		end
	end
	return list
end

-- [KIT_COMPONENTS] A movement with no seat does nothing: said where it is added;
-- [KIT_TABLE_IN_WORLD] a seat with none is a chair
function NT.component_hint(w, e, t, c)
	-- [KIT_BOARD_START] A board: its pieces' kinds, each a click away, and
	-- what its size is
	if c.type == "kit/board" then
		local kinds = {}
		for _, p in ipairs(NT.tree().kids[e.id] or {}) do
			for _, pc in ipairs(p.components or {}) do
				if pc.type == "kit/piece" then
					kinds[#kinds + 1] = {p, (pc.params or {}).key or ""}
				end
			end
		end
		if #kinds > 0 then
			text(w, "Pieces:", DIM)
		end
		local r
		for i, p in ipairs(kinds) do
			r = i % 2 == 1 and row(w) or r
			button(r, p[1].name .. " (" .. p[2] .. ")", function()
				M.select(p[1].id)
			end):SetName("kind " .. p[1].name)
		end
		if ((c.params or {}).setup or "") ~= "" then
			text(w, "setup: one row after another from the far", DIM)
			text(w, "side; a letter is a piece, a number that", DIM)
			text(w, "many empty cells", DIM)
		end
		return
	end
	if not t.seat and not (t.movement and not t.root) then
		return
	end
	local seat, movement = false, false
	for _, c in ipairs(e.components or {}) do
		local o = type_of(c.type)
		seat, movement = seat or o.seat, movement or o.movement
	end
	if t.seat and not movement then
		text(w, "A chair to sit on; with a movement (kit/car) a driver's seat")
	elseif t.movement and not seat then
		text(w, "No one drives it: it needs a kit/seat", WARN)
	end
end

-- [KIT_COMPONENTS] "Add component": the types without a place not on it yet (the
-- server's refusals, a second movement, come back as the status)
function NT.add_component(w, e)
	local on, list = {}, {{"pick one", ""}}
	for _, c in ipairs(e.components or {}) do
		on[c.type] = true
	end
	local names = {}
	for name, t in pairs(E.state.types or {}) do
		if t.addable and not on[name] then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	for _, name in ipairs(names) do
		list[#list + 1] = {name, name}
	end
	if #names == 0 then
		return
	end
	-- ([KIT_PHONE_EDITING] stage 4: the touch mode's at least a narrow one, not
	-- the longest type's: that widened a portrait pane's inspector body past it)
	ui_utils.dropdown(row(w), list, "", function(x)
		if x and x ~= "" then
			log:info("kit editor: add " .. tostring(x) .. " to " .. e.id)
			send({op = "add_component", id = e.id, type = x})
		end
	end, {label = "Add component...", fill = true,
		width = NT.sh.on() and 100 or nil})
end

function NT.copy_style(from, from_ci, to, to_ci)
	local f, t = find(from), find(to)
	local fc = f and f.components and f.components[from_ci]
	local tc = t and t.components and t.components[to_ci]
	local fp = fc and NT.style_prefix(fc.type)
	local tp = tc and NT.style_prefix(tc.type)
	if not fp or not tp then
		return
	end
	local fd, td = type_of(fc.type).params, type_of(tc.type).params
	local n = 0
	for _, k in ipairs(NT.STYLE_KEYS) do
		local d, dt = fd[fp .. k], td[tp .. k]
		if d and dt then
			local v = (fc.params or {})[fp .. k]
			if v == nil then
				v = d.default
			end
			local now = (tc.params or {})[tp .. k]
			if now == nil then
				now = dt.default
			end
			if v ~= now then
				send({op = "set", id = to, comp = to_ci - 1, param = tp .. k,
					value = v})
				n = n + 1
			end
		end
	end
	log:info("kit editor: copied the style of " .. from .. " to " .. to .. ": " ..
			n .. " parameters")
end

-- For a drive: "event kit_copy_style <from id> <to id>" (the first
-- component of each), as the sheet's dropdown does
magic.SubscribeToEvent("command_seq:kit_copy_style", function(_, data)
	local from, to = data:GetString("Param"):match("^(%d+) (%d+)$")
	if from then
		NT.copy_style(tonumber(from), 1, tonumber(to), 1)
	end
end)

-- [KIT_PANEL_PARENT] A panel: its first component's type of ui kind "panel"
-- (kit/ui_panel, a builder's own), as the server and the screen take one
-- ([KIT_PANEL_LEFTOVERS])
function NT.is_panel(e)
	local c1 = e and e.components and e.components[1]
	local u = c1 and type_of(c1.type).ui
	return type(u) == "table" and u.kind == "panel"
end

-- p, if x stands in its tree: a positioned one under a positioned one, or
-- ([KIT_PANEL_PARENT]) one with no position in a panel
function NT.tree_parent(x, p)
	return p and ((x.pos and p.pos) or (not x.pos and NT.is_panel(p))) and p or
			nil
end

function NT.tree()
	local tree_cache = NT.cache
	if tree_cache.state ~= E.state then
		local by, kids = {}, {}
		for _, x in ipairs(all_entities()) do
			by[x.id] = x
		end
		for _, x in ipairs(all_entities()) do
			local p = NT.tree_parent(x, by[x.parent])
			if p then
				kids[p.id] = kids[p.id] or {}
				table.insert(kids[p.id], x)
			end
		end
		tree_cache = {state = E.state, by = by, kids = kids}
		NT.cache = tree_cache
	end
	return tree_cache
end

-- The positioned entity or the panel e is under, or nil (a scene)
function NT.parent_of(e)
	return e and NT.tree_parent(e, NT.tree().by[e.parent]) or nil
end

-- Every entity under id, parents first
function NT.under(id)
	local r, kids = {}, NT.tree().kids
	local function walk(x, d)
		for _, c in ipairs(kids[x] or {}) do
			r[#r + 1] = c
			if d < 16 then
				walk(c.id, d + 1)
			end
		end
	end
	walk(id, 0)
	return r
end

-- [KIT_SIDE_SCENERY] (8) The inspector's note on a kit/parallax layer (a
-- type with `parallax`) or what is under one: the editor's views draw it
-- where authored (module.lua's parallax pass has no camera in edit mode),
-- play from its camera. nil for others. Where authored, not as play draws
-- it: what is selected, dragged and pointed at stays what is drawn, and a
-- backdrop does not slide under the cursor as the view pans
function NT.parallax_note(e)
	local x, under = e, false
	for _ = 1, 17 do
		if not x then
			return nil
		end
		for _, c in ipairs(x.components or {}) do
			if type_of(c.type).parallax then
				local p = c.params or {}
				local f, fy = tonumber(p.follow) or 0.5, tonumber(p.follow_y) or 1
				local r, lx = tonumber(p["repeat"]) or 0, x.pos and x.pos[1] or 0
				return (under and "Under parallax layer " .. NT.entity_label(x) ..
						": in play it is drawn" or "A parallax layer: in play, what is " ..
						"under it is drawn") .. string.format(" moving with the camera by " ..
						"%g of its travel from x %g%s%s, never touched. " ..
						"Shown here where it was placed, as play draws it with the camera " ..
						"at x %g.", 1 - f, lx, fy < 1 and string.format(" (%g up and " ..
						"down)", 1 - fy) or "", r > 0 and ", repeated every " ..
						r .. " m" or "", lx)
			end
		end
		x, under = NT.tree().by[x.parent], true
	end
end

-- Whether e is under one of the ids (a set)
function NT.under_one_of(e, ids)
	local p = NT.parent_of(e)
	for _ = 1, 18 do
		if not p then
			return false
		end
		if ids[p.id] then
			return true
		end
		p = NT.parent_of(p)
	end
	return false
end

-- An entity's cell is the voxel at its position, centred on it
local function center(e)
	return magic.Vector3(e.pos[1], e.pos[2], e.pos[3])
end

-- Where it is drawn: an edit's preview (P.preview[id] = {x, y, z, yaw, q = its
-- turn, angles = {yaw, pitch, roll} of a selection's handles, till: let go,
-- until the node is there), else its node's, else its row's
-- drawn_xyz(e): the same as numbers; a look's from its node's place as
-- Kit's play pass last read it (n.raw: read again as the server updates
-- the node), not read through the sandbox again: the editor asks it of
-- every entity each frame (its marks, the pointer's pick)
local function drawn_xyz(e)
	local pv = P.preview[e.id]
	if pv then
		return pv[1], pv[2], pv[3]
	end
	local n = P.nodes[e.id]
	local r = n and n.look and n.raw
	if r then
		return r[1], r[2], r[3]
	end
	if n then
		local p = n.node.position
		return p.x, p.y, p.z
	end
	return e.pos[1], e.pos[2], e.pos[3]
end
local function drawn_at(e)
	return magic.Vector3(drawn_xyz(e))
end
NT.drawn_xyz = drawn_xyz

-- [KIT_FREE_ROTATION] A row's turn in the world, as drawn
function NT.drawn_turn(e)
	local pv = P.preview[e.id]
	if pv then
		return pv.q or magic.Quaternion(0, pv[4], 0)
	end
	return magic.Quaternion(e.pitch or 0, e.yaw or 0, e.roll or 0)
end

-- A drag's preview of an entity: moved by d, turned by turn about mid (a
-- Vector3; its own position without one), as the server's move_group
-- ([KIT_GROUP_TURN_JUMP]: its place on the 1/16 grid; [KIT_NESTING] what
-- is under it with it, turned round the same middle). h: the handle turning
-- (knobs() of editor_input.lua), its axis in the world and which angle; none:
-- round y
local function preview(e, d, turn, mid, h)
	local c = center(e)
	local q
	if h then
		local half, a = math.rad(turn) / 2, h.axis
		local sn = math.sin(half)
		q = magic.Quaternion(math.cos(half), a.x * sn, a.y * sn, a.z * sn)
	else
		q = magic.Quaternion(0, turn, 0)
	end
	local which = h and h.which or 1
	local function row_q(x)
		return q * magic.Quaternion(x.pitch or 0, x.yaw or 0, x.roll or 0)
	end
	mid = mid or c
	local p = mid + q * (c - mid)
	local function g(v)
		return math.floor(v * 16 + 0.5) / 16
	end
	local at = magic.Vector3(g(p.x + d[1]), g(p.y + d[2]), g(p.z + d[3]))
	local angles = {e.yaw or 0, e.pitch or 0, e.roll or 0}
	angles[which] = angles[which] + turn
	P.preview[e.id] = {at.x, at.y, at.z, angles[1], q = row_q(e), angles = angles}
	for _, x in ipairs(NT.under(e.id)) do
		local px = at + q * (center(x) - c)
		P.preview[x.id] = {px.x, px.y, px.z, (x.yaw or 0) + (which == 1 and turn or 0),
			q = row_q(x)}
	end
end

-- The previews let go of: shown until the server's nodes are there
local function release_preview()
	local till = buildat.get_time_us() + 2000000
	for _, pv in pairs(P.preview) do
		pv.till = pv.till or till
	end
end

local function name_of(e)
	return e and NT.entity_label(e) or "?"
end

local function sel_ids()
	local ids = {}
	for id in pairs(S.sel) do
		if find(id) then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	return ids
end

-- ---- The cameras ([FP] Views), made in the app's scene by kit.editor
local cam2d_node, cam2d, cam3d_node, cam3d, camf_node, camf
local function make_cameras()
	cam2d_node = O.scene:CreateChild("kit_camera_2d")
	cam2d = cam2d_node:CreateComponent("Camera")
	cam2d.orthographic = true
	cam2d.nearClip = 0.001
	cam2d.farClip = 200
	cam2d_node.rotation = magic.Quaternion(90, 0, 0)
	-- [KIT_PLANE] The Front view's: flat, along +z, a hair in front of the
	-- plane's layer (what is in front of it clipped)
	camf_node = O.scene:CreateChild("kit_camera_front")
	camf = camf_node:CreateComponent("Camera")
	camf.orthographic = true
	camf.nearClip = 0.001
	camf.farClip = 200
	cam3d_node = O.scene:CreateChild("kit_camera_3d")
	cam3d = cam3d_node:CreateComponent("Camera")
	cam3d.nearClip = 0.05
	cam3d.farClip = 300
	cam3d.fov = 60
	-- [KIT_FAR_CLIP] past the environment's fog_end (environment.lua)
	M.reach_camera("editor", cam3d)
	return cam3d_node, cam3d
end

-- The world's view in pixels: its width, height and left top ([KIT_PHONE_EDITING]
-- the touch mode's rect beside the UI half, shell.lua; else the window)
local function screen_size()
	local r = NT.sh.world_px()
	if r then
		return r[3], r[4], r[1], r[2]
	end
	local sc = magic.ui.scale
	return magic.ui.root.width * sc, magic.ui.root.height * sc, 0, 0
end

local function active_camera()
	if not E.editing or S.view == "walk" or S.view == "hud" or
			S.view == "signals" then
		return O.camera, O.camera:GetComponent("Camera")
	elseif S.view == "2d" then
		return cam2d_node, cam2d
	elseif S.view == "front" then
		return camf_node, camf
	end
	return cam3d_node, cam3d
end
-- [KIT_AGENT_VISUALS] the view the window draws, for get_view (module.lua)
M.view_camera = active_camera

-- [KIT_PLANE] The plane's depth (the server's plane_depth: the spawn's, a whole z)
local function plane_z()
	return E.state and tonumber(E.state.plane_depth) or 0
end

-- [KIT_PLANE] Where a ray meets the plane z (the Front view's), nil: along it
local function front_at(o, v, z)
	if math.abs(v.z) < 1e-6 then
		return nil
	end
	return o + v * ((z - o.z) / v.z)
end

local function rot3d()
	return magic.Quaternion(S.pitch, S.yaw, 0)
end

-- The camera's ray through a point of the screen (pixels): its origin and
-- direction, Vector3s; the crosshair's the middle
function M.screen_ray(mx, my, node, cam)
	if not node then
		node, cam = active_camera()
	end
	local w, h, ox, oy = screen_size()
	local fx, fy = (mx - ox) / w, (my - oy) / h
	if M.looking() then
		fx, fy = 0.5, 0.5
	end
	local d, r, u
	if node == cam3d_node then
		local q = rot3d()
		d, r, u = q * magic.Vector3(0, 0, 1), q * magic.Vector3(1, 0, 0),
				q * magic.Vector3(0, 1, 0)
	else
		d = node.worldDirection
		local rx, rz = d.z, -d.x
		local rl = math.sqrt(rx * rx + rz * rz)
		if rl < 1e-6 then
			rx, rz, rl = 1, 0, 1
		end
		r = magic.Vector3(rx / rl, 0, rz / rl)
		u = magic.Vector3(d.y * r.z, d.z * r.x - d.x * r.z, -d.y * r.x)
	end
	local o = node.worldPosition
	local aspect = w / math.max(1, h)
	if cam.orthographic then
		local hh = cam.orthoSize / 2
		return o + r * ((2 * fx - 1) * hh * aspect) + u * ((1 - 2 * fy) * hh), d
	end
	local t = math.tan(math.rad(cam.fov / 2))
	local a, b = (2 * fx - 1) * t * aspect, (1 - 2 * fy) * t
	return o, (d + r * a + u * b):Normalized()
end

-- A point of the world on the screen, in pixels (nil behind the camera)
local function to_screen(p)
	local node, cam = active_camera()
	local d = node == cam3d_node and rot3d() * magic.Vector3(0, 0, 1) or
			node.worldDirection
	local o = node.worldPosition
	if not cam.orthographic and (p.x - o.x) * d.x + (p.y - o.y) * d.y +
			(p.z - o.z) * d.z <= 0.01 then
		return nil
	end
	local s = cam:WorldToScreenPoint(p)
	local w, h, ox, oy = screen_size()
	return s.x * w + ox, s.y * h + oy
end

local function round(x)
	return math.floor(x + 0.5)
end

-- The ground cell (y = ground_y, standing on the plane half a cell below)
-- the ray meets
local function ground_at(o, v)
	local t = math.abs(v.y) > 1e-6 and (O.ground_y - 0.5 - o.y) / v.y or -1
	if t <= 0 or t > 500 then
		return nil
	end
	return {round(o.x + v.x * t), O.ground_y, round(o.z + v.z * t)}
end

-- Where the ray meets the level plane at y ([KIT_PAN_PLANE] or the plane
-- whose ax ("x", "y", "z") is y)
local function plane_at(o, v, y, ax)
	ax = ax or "y"
	local t = math.abs(v[ax]) > 1e-6 and (y - o[ax]) / v[ax] or -1
	if t <= 0 or t > 300 then
		return nil
	end
	return o + v * t
end

-- Whether voxels are what is being worked on ([KIT_SELECT_BURIED], user):
-- the voxels and terrain tools, a palette item armed or dragged, an entity
-- dragged (where it lands)
local function voxel_work()
	local d = S.drag and S.drag.kind
	return S.tool == "voxels" or S.tool == "terrain" or S.tool == "box" or
			S.placing ~= nil or
			d == "palette" or d == "move" or d == "turn"
end

-- What the pointer is on: an entity (the nearest along the ray: its look,
-- or a box round its cell), else a voxel (and the cell before its face),
-- else the ground. {id, t} or {cell, front, t} or {ground} or nil.
-- Voxels hide an entity behind them only in voxel_work() or with nearest
-- (the camera's pivot): otherwise (select, the menu, a link, the hover) an
-- entity anywhere along the ray wins, so one under the ground is clicked
local function pick(mx, my, skip, nearest)
	local o, v = M.screen_ray(mx, my)
	local id, et = nil, nil
	local oo, dd = {o.x, o.y, o.z}, {v.x, v.y, v.z}
	-- A box round a point, as drawn in edit mode: its whole cell (a voxel
	-- in it, such as one the entity owns, is the entity)
	local function cell_t(x, y, z)
		local c = {x, y, z}
		local t0, t1 = 0, math.huge
		for i = 1, 3 do
			local lo, hi = c[i] - 0.5, c[i] + 0.5
			if math.abs(dd[i]) < 1e-9 then
				if oo[i] < lo or oo[i] > hi then
					return nil
				end
			else
				local a, b = (lo - oo[i]) / dd[i], (hi - oo[i]) / dd[i]
				if a > b then a, b = b, a end
				t0, t1 = math.max(t0, a), math.min(t1, b)
			end
		end
		return t0 <= t1 and t0 or nil
	end
	local all = {}
	for i, e in ipairs(entities()) do
		all[i] = e
	end
	for _, e in ipairs(made()) do
		if e.kind ~= "player" then
			all[#all + 1] = e
		end
	end
	local free_id, ft_at
	-- (the looks met, of how many: a check's, kit_cam_where)
	local met = 0
	for _, e in ipairs(all) do
		if e.pos and not (skip and skip[e.id]) then
			local n = P.nodes[e.id]
			-- Its look as drawn, else its cell (its node's, or its row's
			-- before the node has come)
			local t
			-- (the plan: its cell, the box drawn round it there. A look
			-- far off the ray by its box's reach round where it is drawn not
			-- met: entity_t is a dozen sandbox calls. [KIT_EDITOR_PAN_ZOOM]
			-- One under a parent too (a Brimstone game's 261 of 305 were
			-- each met, 50-90 ms a pick on the web: the hover's each frame,
			-- the wheel's again))
			if S.view ~= "2d" and n and not P.preview[e.id] and n.box and
					n.look then
				local r, b = n.at_xyz, n.box
				local far = false
				if r and not P.pose[e.id] and not n.slide_to then
					local wx, wy, wz = r[1] - oo[1], r[2] - oo[2], r[3] - oo[3]
					local tt = wx * dd[1] + wy * dd[2] + wz * dd[3]
					local qx, qy, qz = wx - dd[1] * tt, wy - dd[2] * tt, wz - dd[3] * tt
					local reach = 0.5 + math.sqrt(b.off[1] ^ 2 + b.off[2] ^ 2 +
							b.off[3] ^ 2) + math.sqrt(b.size[1] ^ 2 + b.size[2] ^ 2 +
							b.size[3] ^ 2) / 2
					far = qx * qx + qy * qy + qz * qz > reach * reach
				end
				if not far then
					t = K.entity_t(n, o, v)
					met = met + 1
				end
			else
				t = cell_t(drawn_xyz(e))
			end
			if t and (not et or t < et) then
				id, et = e.id, t
			end
			local ft = NT.pf.pick_t(e, oo, dd)
			if ft and (not ft_at or ft < ft_at) then
				free_id, ft_at = e.id, ft
			end
		end
	end
	-- [KIT_FREE_PREFAB] A free copy's box: not over what is in it, its members
	if free_id and free_id ~= id and (not id or ft_at < et) then
		local got = find(id)
		if not (got and type(got.built) == "table" and got.built.by == free_id) then
			id, et = free_id, ft_at
		end
	end
	S.pick_met = {met, #all}
	local hit, front, vt
	if O.solid then
		hit, front, vt = M.voxel_ray({o.x, o.y, o.z}, {v.x, v.y, v.z}, O.solid,
				MAX_RAY)
	end
	if id and (not hit or et <= vt + 0.05 or not (nearest or voxel_work())) then
		return {id = id, t = et}
	end
	if hit then
		return {cell = hit, front = front, t = vt}
	end
	local g = ground_at(o, v)
	return g and {ground = g} or nil
end

-- Where a placement goes: the cell before the pointed voxel's face, or the
-- ground's (entities left out)
local function place_cell(mx, my)
	local o, v = M.screen_ray(mx, my)
	-- [KIT_PLANE] The Front view's: the plane's cell under the pointer, or
	-- the first free one over it (on what is there)
	-- simplified: 64 cells up at most; a solid cell past that is placed in
	if S.view == "front" then
		local z = plane_z()
		local p = front_at(o, v, z)
		if not p then
			return nil
		end
		local c = {round(p.x), round(p.y), z}
		local solid = O.solid and M.with_terrain(O.solid)
		for _ = 1, 64 do
			if not (solid and solid(c[1], c[2], c[3])) then
				break
			end
			c[2] = c[2] + 1
		end
		return c
	end
	if O.solid then
		local solid = M.with_terrain(O.solid)
		local hit, front, t = M.voxel_ray({o.x, o.y, o.z}, {v.x, v.y, v.z},
				solid, MAX_RAY)
		if hit then
			return M.place_front(hit, front, {o.x, o.y, o.z}, {v.x, v.y, v.z},
					t, solid)
		end
	end
	return ground_at(o, v)
end

-- ---- The panels: floorplanner's -- a slim bar at the top, the palette at
-- the left and the inspector at the right under it, folded away on a
-- narrow screen ([FP_TOUCH] 2) and opened from the bar, one at a time
local W = {} -- the windows: bar, palette, inspector, people, log, ctx, dialog, touch
-- The screen's own size in UI units is the root's smallest at the
-- screen's pixels: the client's fit only shrinks the UI, and its root
-- under the open palette (470 tall in a phone's 400) read as no longer
-- narrow, the fold buttons gone ([KIT_NARROW_RESCALE]).
-- simplified: a UI scale turned down keeps the smaller root until the
-- screen's size changes; the client giving Lua its scale before the fit
-- is the upgrade
local screen_ui = {}
local function narrow()
	local r, g, u = magic.ui.root, magic.graphics, screen_ui
	if u.gw ~= g.width or u.gh ~= g.height then
		u.gw, u.gh, u.w, u.h = g.width, g.height, r.width, r.height
	end
	u.w, u.h = math.min(u.w, r.width), math.min(u.h, r.height)
	return u.w < 700 or u.h < 500
end

local function folded(key)
	-- [KIT_PHONE_EDITING] The touch mode's: the pane shown only (shell.lua)
	if NT.sh.on() then
		return NT.sh.pane ~= key
	end
	if not narrow() then
		return false
	end
	if S.folds[key] == nil then
		S.folds[key] = true
	end
	return S.folds[key]
end

local function toggle_fold(key)
	local opening = folded(key)
	S.folds[key] = not opening
	if opening then
		for k in pairs(S.folds) do
			if k ~= key then
				S.folds[k] = true
			end
		end
	end
end

local function window(halign, valign, x, y, horizontal)
	local w = magic.ui.root:CreateChild("Window")
	if not magic.ui.root.defaultStyle then
		magic.ui.root.defaultStyle = STYLE
	end
	w:SetStyleAuto()
	w:SetLayout(horizontal and magic.LM_HORIZONTAL or magic.LM_VERTICAL, 4,
			magic.IntRect(6, 6, 6, 6))
	w:SetAlignment(halign, valign)
	w:SetPosition(x, y)
	w.opacity = 0.92
	-- [KIT_HUD_VIEW] No panels there; one rebuilt there stays out of the way
	-- ([KIT_PARAM_CATEGORIES] but for NT.hud_panel's)
	w.visible = S.view ~= "hud"
	-- Under the menus (the pause menu over a wide inspector)
	w.priority = -1
	w.bringToFront = false
	return w
end

local function drop(key)
	if W[key] then
		W[key]:Remove()
		W[key] = nil
	end
end

local function inside(w, x, y)
	local p, s = w.screenPosition, w.size
	return x >= p.x and y >= p.y and x < p.x + s.x and y < p.y + s.y
end

-- Whether the pointer (pixels) is on a panel, a menu or a dialog: not the
-- view's ([KIT_UI_INPUT_GATE] input.lua's one test)
local over_ui = M.over_ui

local refresh, show_log, rebuild_bar, set_view, terrain_panel, walk_here
local inspector_window
local voxel_names

-- [KIT_EDITOR_FONT] A new text size: the panels made again at it (each
-- build drops its window; one rescaled would keep what its code set on it
-- since at the old size)
function M.font_changed()
	S.bar_key = nil
	refresh()
end

-- [KIT] stage 4f: the terrain tool's state: the brush, its size (cells)
-- and strength, the biome (nil: the World's), the stroke being drawn
-- (its id, the last dab and when, a fill's corner, the level)
local T = {brush = "raise", size = 3, strength = 2, biome = nil,
	stroke = nil}
-- [KIT_HEIGHTMAP_REGEN_LOSS] reset: a heightmap's samples back to the
-- generator's, no longer edited
-- [KIT_AIRSHIPS_2] seed: a ball of the biome's ground on the voxel pointed
-- at, or in the air in front (an island's start)
-- [KIT_DEDECORATE] dedecorate: the World's decorations under the brush
-- taken away
local BRUSHES = {"raise", "lower", "smooth", "flatten", "paint", "fill",
	"decorate", "dedecorate", "reset", "seed"}
local BRUSH_NAMES = {raise = "Raise", lower = "Lower", smooth = "Smooth",
	flatten = "Flatten", paint = "Paint", fill = "Fill", decorate = "Decorate",
	dedecorate = "De-decorate", reset = "Reset", seed = "Seed"}
local MAX_BRUSH = 12
M.T = T
-- [KIT_VOXEL_EDITS] The edited sections ("kit:edited": list), the
-- terrain tab's rows of them ({el, s}), and the section hovered
local ED = {list = nil, rows = {}, hover = nil}

-- The bar: Edit and Run/End in play (an app's own menu can have them:
-- bar = false); in the tools floorplanner's toolbar -- Menu, the views,
-- the grid, the angle step, the cut, Undo, Run/End, Play mode, on a
-- narrow screen the panels' toggles, and Save as start (Running) last:
-- Run and End one place, one width, so nothing moves as they swap
-- The bar's buttons in rows, as many as the screen's width needs
-- ([FP_TOUCH] 2, floorplanner's build_toolbar): place(make) puts what
-- make(parent) makes in the row it fits in
local bar_row, bar_used, bar_room, bar_first
-- The bar's buttons {label, element}, their places logged once laid out
-- (as they change)
local bar_items, bar_log, bar_logged = {}, false, nil
local function place(make)
	-- Measured before it is put in a row (floorplanner's probe)
	local probe = make(magic.ui.root)
	local wd = probe.minWidth + 4
	probe:Remove()
	-- The first row clear of the server button at the top right
	-- (builtin/accounts')
	if bar_used > 0 and bar_used + wd > bar_room - (bar_first and 110 or 0) then
		bar_row, bar_used, bar_first = row(S.bar_body or W.bar), 0, false
	end
	local e = make(bar_row)
	e.maxWidth = e.minWidth
	bar_used = bar_used + wd
	return e
end

local function bar_button(s, key, fn, down)
	if key and not S.touch then
		s = s .. " (" .. key .. ")"
	end
	local e = place(function(parent) return button(parent, s, fn, down) end)
	bar_items[#bar_items + 1] = {s, e}
	return e
end

-- Run while Ended, End while Running, as wide as the wider of them
local function run_end(parent)
	local wd = 0
	for _, s in ipairs({"Run", "End"}) do
		local p = button(magic.ui.root, s, function() end)
		wd = math.max(wd, p.minWidth)
		p:Remove()
	end
	local b = button(parent, E.running and "End" or "Run", function()
		if E.running then M.stop() else M.play() end
	end)
	b.minWidth = wd
	return b
end

local function grid_text()
	local g = GRID_STEPS[S.grid]
	return g >= 1 and tostring(g) or g == 0.5 and "1/2" or g == 0.25 and "1/4" or
			"1/16"
end

local function angle_text()
	local a = ANGLE_STEPS[S.angle]
	return a and a .. " deg" or "free"
end

-- [KIT_EDIT_MODE_FPS] What the bar shows, all of it: built again (8-17 ms)
-- only as it changes, by refresh()
local function bar_key()
	local st = E.state or {}
	local ses = E.session or {}
	local keys = {}
	for _, v in ipairs(VIEW_ORDER) do
		keys[#keys + 1] = tostring(M.key_name(VIEW_KEYS[v]))
	end
	return table.concat({tostring(E.can_edit), tostring(E.editing), tostring(O.bar),
		tostring(ses.kind), tostring(ses.prefab), tostring(ses.can), tostring(E.persistent),
		tostring(E.running), tostring(magic.ui.root.width), tostring(S.touch), S.view,
		table.concat(st.scenes or {}, "\1"), tostring(st.can_make_scenes),
		-- ([KIT_SCENE_TREE] a scene moved under another: indented anew)
		M.scene_tree_key(),
		tostring(current_scene()), grid_text(), angle_text(), tostring(S.tool),
		tostring(st.clipboard ~= nil), tostring(NT.sig() and NT.sg.bar_key()),
		tostring(narrow()), tostring(folded("palette")), tostring(folded("inspector")),
		tostring(NT.sh.on() and NT.sh.pane .. " " .. NT.sh.pane_w()),
		table.concat(keys, " "), tostring(M.key_name("copy")),
		tostring(M.key_name("paste")), NT.sh.on() and people_key() or ""}, "\0")
end

rebuild_bar = function(if_changed)
	local key = bar_key()
	if if_changed and key == S.bar_key and (W.bar or not E.can_edit) then
		return false
	end
	S.bar_key = key
	drop("bar")
	bar_items, bar_log = {}, false
	if not E.can_edit or (not E.editing and O.bar == false) then
		return
	end
	-- [KIT_PHONE_EDITING] The touch mode's Tools pane (shell.lua places it)
	local sh = NT.sh.on()
	if sh and NT.sh.pane ~= "tools" then
		return
	end
	-- The tools' at the top left, as floorplanner's toolbar
	local w = E.editing and window(magic.HA_LEFT, magic.VA_TOP, 8, 4, true) or
			window(magic.HA_CENTER, magic.VA_TOP, 0, 4, true)
	W.bar = w
	-- ui_utils' notices go under it
	w:SetName("kit: bar")
	-- [KIT_SESSIONS_1] the round's: the default's only
	local kind = (E.session or {}).kind or "default"
	local rounds = not E.persistent and kind == "default"
	if not E.editing then
		button(w, "Edit", M.toggle_tools)
		if rounds then
			run_end(w)
		end
		return
	end
	w:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(6, 6, 6, 6))
	-- ([KIT_PHONE_EDITING] stage 4: the Tools pane's rows scroll)
	S.bar_body = NT.sh.scroll(w)
	bar_row, bar_used, bar_first = row(S.bar_body), 0, true
	-- [KIT_PHONE_EDITING] Wrapped to the root's width at the client's fit
	-- x1, not the current one: the root grows as the fit shrinks, and a bar
	-- wrapped wider at each fit down ratcheted the UI down on a phone
	S.bar_root_w = NT.fit1_w()
	-- (the client's fit leaves 2 % of the screen; 8 to the left, 12 border)
	bar_room = (math.floor(S.bar_root_w * 0.98) - 16 - 12) / S.font
	if sh then
		-- (its window's border, and a target's width more than probed)
		bar_room, bar_first = (NT.sh.pane_w() - 12 - 24) / S.font, false
	end
	-- ([KIT_PHONE_EDITING] the touch mode's Server too, first: "..." had
	-- them, gone after the phone test of 2026-11-12)
	if sh and O.server then
		bar_button("Server", nil, O.server)
	end
	if O.menu then
		bar_button("Menu", "Esc", function()
			O.menu()
		end)
	end
	-- ([KIT_PHONE_EDITING] stage 4b: the touch mode's views are its
	-- header's dropdown; here Walk here and the 3D camera's To the surface,
	-- out of a cave or the ground, where a pinch had no room)
	if sh and (S.view == "2d" or S.view == "3d") then
		bar_button("Walk here", nil, function()
			walk_here()
		end)
	end
	if sh and S.view == "3d" then
		bar_button("To the surface", nil, NT.to_surface)
	end
	local views = {}
	for _, v in ipairs(VIEW_ORDER) do
		views[#views + 1] = {VIEW_NAMES[v] .. (S.touch and "" or
				" (" .. M.key_name(VIEW_KEYS[v]) .. ")"), v}
	end
	-- [KIT_WALK_HERE] last: the walker put where this view's camera is
	views[#views + 1] = {"Walk here", "\0walk_here"}
	-- Not measured on the side (a dropdown made is kept by ui_utils): the
	-- second thing in the first row
	local d, sv = nil, S.view == "front" and "2d" or S.view
	d = not sh and ui_utils.dropdown(bar_row, views, sv, function(v)
		if v ~= "\0walk_here" then
			set_view(v)
		elseif not walk_here() then
			ui_utils.dropdown_set(d, sv)
		end
	end, {height = 24})
	if d then
		bar_used = bar_used + math.max(d.minWidth, 90) + 4
	end
	-- [KIT_SCENES] the scene edited, switched by the list; New scene...
	local scenes = E.state and E.state.scenes or {}
	-- [KIT_PREFAB_BENCH] a prefab's temporary scene: its name and its two buttons
	-- in the scene list's place
	if kind == "bench" then
		place(function(parent)
			return label(parent, "Editing prefab " .. tostring(E.session.prefab) ..
					":")
		end)
		bar_button("Save", nil, NT.pf.bench_save)
		bar_button("Close", nil, NT.pf.bench_close)
	elseif not sh and (#scenes > 1 or (E.state and E.state.can_make_scenes)) then
		-- ([KIT_SCENE_TREE] indented as they are under each other)
		local choices = {}
		for _, s in ipairs(M.scene_rows()) do
			choices[#choices + 1] = {"Scene: " .. M.scene_label(s), s.name}
		end
		if E.state.can_make_scenes then
			choices[#choices + 1] = {"New scene...", "\0new"}
			-- [KIT_SCENE_PACKAGES] (short: the list is as wide as its longest
			-- choice, and the bar's one row at 1280x800 holds it so)
			choices[#choices + 1] = {"Add from a file...", "\0file"}
		end
		-- [KIT_SCENE_ADD_LIVE] (4z37i: one scene too, for its Import,
		-- Export and Publish)
		choices[#choices + 1] = {"Scenes...", "\0scenes"}
		-- (in the first row as the view's: a dropdown is not probed)
		local sd
		sd = ui_utils.dropdown(bar_row, choices, current_scene(),
				function(v)
			if v == "\0new" then
				M.scene_dialog()
			elseif v == "\0file" then
				-- (the scene shown again: a second pick of it is one)
				ui_utils.dropdown_set(sd, current_scene())
				M.add_scene_file()
			elseif v == "\0scenes" then
				ui_utils.dropdown_set(sd, current_scene())
				M.scenes_dialog()
			elseif v ~= current_scene() then
				M.switch_scene(v)
			end
		end, {height = 24})
		bar_used = bar_used + math.max(sd.minWidth, 120) + 4
	end
	bar_button("Grid " .. grid_text(), "G", function()
		M.next_grid()
	end)
	bar_button("Angle " .. angle_text(), "H", function()
		M.next_angle()
	end)
	if S.view == "2d" then
		bar_button("Cut -", nil, function()
			S.cut = S.cut - 1
			log:info("kit editor: cut at " .. S.cut)
		end)
		bar_button("Cut +", nil, function()
			S.cut = S.cut + 1
			log:info("kit editor: cut at " .. S.cut)
		end)
	end
	if not sh then
		bar_button("Undo", nil, function()
			send({op = "undo"})
		end)
	end
	-- [KIT_PREFAB_VOXELS] the Box tool's: the box (and the selection)
	-- copied or a prefab, the copy pasted ([KIT_PHONE_EDITING] the touch
	-- mode's in the Box pane, BX.box_section)
	if S.tool == "box" and not sh then
		bar_button("Copy", "Ctrl+" .. M.key_name("copy"), M.copy)
		bar_button("Make prefab...", nil, function()
			M.prefab_dialog(sel_ids())
		end)
	end
	if E.state and E.state.clipboard and not sh then
		bar_button("Paste", "Ctrl+" .. M.key_name("paste"), M.paste)
	end
	if rounds then
		bar_items[#bar_items + 1] = {E.running and "End" or "Run", place(run_end)}
	end
	-- [KIT_SESSIONS_1] a private draft of the start: made, published, left
	if kind == "draft" then
		bar_button("Publish", nil, function()
			NT.publish_checked("this draft", function()
				send({op = "publish"})
			end)
		end)
		bar_button("Leave draft", nil, function()
			send({op = "leave_draft"})
		end)
	elseif kind == "default" and (E.session or {}).can then
		bar_button("Draft", nil, function()
			send({op = "draft"})
		end)
	end
	if kind ~= "bench" then
		bar_button("Play mode", nil, M.toggle_tools)
	end
	if NT.sig() then
		NT.sg.bar(bar_button)
	elseif narrow() and not sh then
		for _, p in ipairs({{"palette", "Tools"}, {"inspector", "Inspector"}}) do
			bar_button(p[2], nil, function()
				toggle_fold(p[1])
				refresh()
			end, not folded(p[1]))
		end
	end
	if E.running and rounds then
		bar_button("Save as start", nil, M.save_as_start)
	end
	-- ([KIT_PHONE_EDITING] the touch mode's builders' box: Tools' last
	-- section, the Builders pane gone after the phone test of 2026-11-12)
	if sh and not NT.sig() then
		people(S.bar_body)
	end
	bar_log = true
end

-- The bar's buttons' places, once laid out (a check compares them)
local function log_bar()
	if not bar_log or not W.bar then
		return
	end
	bar_log = false
	local t = {}
	for _, it in ipairs(bar_items) do
		local p = it[2].screenPosition
		t[#t + 1] = string.format("%s %d,%d", it[1], p.x, p.y)
	end
	local s = table.concat(t, "; ")
	if s ~= bar_logged then
		bar_logged = s
		log:info("kit editor: bar: " .. s)
		-- [KIT_BAR_SERVER_OVERLAP] the first row's right end and the
		-- server button's left (builtin/accounts'), for a check
		local y0, x1 = t[1] and bar_items[1][2].screenPosition.y, 0
		for _, it in ipairs(bar_items) do
			local p = it[2].screenPosition
			if p.y == y0 then
				x1 = math.max(x1, p.x + it[2].width)
			end
		end
		local root = magic.ui.root
		for i = 0, root:GetNumChildren() - 1 do
			-- nil for the client's own hidden UI
			local c = root:GetChild(i)
			local t = c and c:GetTypeName() == "Button" and c.visible and
					c:GetNumChildren() > 0 and c:GetChild(0)
			if t and t:GetTypeName() == "Text" and t.text == "Server" then
				log:info(string.format("kit editor: bar's first row ends at "
						.. "%d, the Server button from %d", x1,
						c.screenPosition.x))
			end
		end
	end
end

function M.next_grid()
	S.grid = S.grid % #GRID_STEPS + 1
	log:info("kit editor: grid " .. grid_text())
	rebuild_bar()
end

function M.next_angle()
	S.angle = S.angle % #ANGLE_STEPS + 1
	log:info("kit editor: angle step " .. angle_text())
	rebuild_bar()
end

-- The palette: the types and the prefabs, a click arms one (placed by the
-- clicks on the view) or, with no position, opens its menu; a drag puts one
-- where it is let go
local palette_buttons = {}
local palette

-- [KIT_EDITOR_PANELS] The left panel (user, 2026-11-03): one window,
-- its tabs the tools -- Place (the types and the prefabs to place),
-- Terrain, Voxels, Box and Entities (the list) -- each tab's body the
-- tool's options, in a view that scrolls (NT.view), bounded each frame
-- above the builders' panel or the screen's foot (NT.fit_panel). A tab
-- chosen is its tool on; a tool on (its key: T, N, B) is its tab; put away
-- (Escape, a right click) the panel goes back to Place or Entities,
-- whichever was last (S.panel_tab)
-- [KIT_TABS_TWO_ROWS] in two rows, the panel as narrow as its content
NT.TABS = {{"Place", "Terrain", "Voxels"},
	{"Box", "Entities", "Items", "Sounds"}}
NT.TOOL_TAB = {terrain = "Terrain", voxels = "Voxels", box = "Box"}
NT.TAB_KEY = {Terrain = "terrain", Voxels = "voxels", Box = "box"}
-- Where each tab's body was scrolled
NT.y = {}

function NT.tab_shown(name)
	local st = E.state or {}
	if name == "Terrain" then
		return st.terrain ~= nil
	elseif name == "Voxels" then
		return st.voxels ~= nil and (O.solid ~= nil or O.pick_voxel ~= nil)
	elseif name == "Box" then
		return O.solid ~= nil
	end
	return true
end

function NT.tab()
	local t = NT.TOOL_TAB[S.tool or ""] or S.panel_tab or "Place"
	return NT.tab_shown(t) and t or "Place"
end

function NT.choose(name)
	if name ~= NT.tab() then
		log:info("kit editor: the panel's " .. name .. " tab")
		S.placing = nil
	end
	if name == "Terrain" then
		return M.set_tool("terrain")
	elseif name == "Box" then
		return M.set_tool("box")
	elseif name == "Voxels" and O.solid then
		if S.tool ~= "voxels" then
			return M.toggle_voxels()
		end
		return palette()
	end
	-- (Voxels without the app's voxels: the voxel in hand for its placing)
	S.panel_tab = name
	if S.tool then
		return M.set_tool(nil)
	end
	refresh()
end

-- The Voxels tab: the voxel in hand (the app's, O.pick_voxel), its shape
-- and tint, and a builder's own voxel type
function NT.voxels(w)
	if O.pick_voxel or O.solid then
		local names = {{"none", ""}}
		for _, n in ipairs(voxel_names()) do
			names[#names + 1] = n
		end
		ui_utils.dropdown(row(w), names, S.voxel or "", function(name)
			M.pick_voxel(name ~= "" and name or nil)
		end, {label = "Voxel", fill = true})
		-- [KIT_VOXEL_FORMAT] its shape (a solid cube's; the facing
		-- from the view as it is placed) and tint
		local entry = nil
		for _, v in ipairs(E.state.voxels or {}) do
			if v.name == S.voxel then
				entry = v
			end
		end
		if entry and entry.shapes then
			local shapes = {{"cube", ""}}
			for _, sh in ipairs(M.SHAPES) do
				shapes[#shapes + 1] = {sh:gsub("_", " "), sh}
			end
			ui_utils.dropdown(row(w), shapes, M.hand.shape, function(sh)
				M.hand.shape = sh
				log:info("kit editor: shape " .. (sh ~= "" and sh or "cube"))
				if S.voxel and O.pick_voxel then
					O.pick_voxel(S.voxel)
				end
			end, {label = "Shape", fill = true})
		end
		if entry then
			-- [KIT_TINT_PALETTE] its palette's entries, by name
			local tints = M.tints_of(S.voxel)
			if M.hand.tint >= #tints then
				M.hand.tint = 0
			end
			ui_utils.dropdown(row(w), tints, M.hand.tint, function(t)
				M.hand.tint = tonumber(t) or 0
				log:info("kit editor: tint " .. M.tint_label(S.voxel,
						M.hand.tint))
			end, {label = "Tint", fill = true})
		end
	end
	-- (by name for a check: kit_inspector_show)
	local nv = button(w, "New voxel type...", function()
		M.voxel_dialog()
	end)
	nv:SetName("voxel new")
	if O.solid then
		-- ([KIT_PHONE_EDITING] the touch mode's in each view)
		text(w, NT.sh.on() and "A tap digs, a finger held places" or
				S.touch and "Walking: a tap digs, a finger held places" or
				"Left: place, Shift+left: dig; walking: left digs, right places",
				DIM)
	end
end

-- [KIT_ITEMS_TAB] The Items tab: Kit's item types, the project's own
-- and its packages', grouped by their use -- Tools (a dig speed, or the
-- use kind "use"), Weapons (melee, ranged), Ammo (another's ammo), Other
-- -- and searched by name. A row's name selects it (its sheet in the
-- inspector, IT.sheet) or, dragged into the world, places a kit/pickup
-- of it; Copy as new (a type of the builder's own from it, the next free
-- "<name>_<n>"), Give to me (in play: one, into the slots as a dig's
-- drop) and Delete (the project's own). "New item type..." at its top: a
-- new sheet in the inspector. IT.choices() is the same list for every
-- field that names an item
local IT = {GROUPS = {"Tools", "Weapons", "Ammo", "Other"}, sel = nil}
NT.IT = IT

-- The item types by name, the project's own first
function IT.names()
	local out = {}
	for n in pairs(M.item_types or {}) do
		out[#out + 1] = n
	end
	table.sort(out, function(a, b)
		local oa, ob = IT.own(a), IT.own(b)
		if oa ~= ob then
			return oa
		end
		return a < b
	end)
	return out
end

-- The project's own (a builder's; not Kit's nor a package's)
function IT.own(n)
	local s = M.item_types[n]
	return type(s) == "table" and s.author ~= nil and s.package == nil
end

function IT.group(n, ammo)
	local s = M.item_types[n] or {}
	if ammo[n] then
		return "Ammo"
	elseif (type(s.dig) == "table" and next(s.dig)) or s.use == "use" then
		return "Tools"
	elseif s.use == "melee" or s.use == "ranged" then
		return "Weapons"
	end
	return "Other"
end

-- A picker's choices ({label, value}): none (""), the item types, then
-- the voxels (a dig's drops, placed from the hands); the value too when
-- it is none of them
function IT.choices(value)
	local out, has = {{"none", ""}}, value == nil or value == ""
	for _, n in ipairs(IT.names()) do
		out[#out + 1] = {M.shown(n), n}
		has = has or n == value
	end
	for _, n in ipairs(voxel_names()) do
		out[#out + 1] = {n, n}
		has = has or n == value
	end
	if not has and type(value) == "string" then
		out[#out + 1] = {value, value}
	end
	return out
end

-- The builder's own author name (kit.cpp's builder_author)
function IT.me()
	return (tostring(P.my_name or ""):sub(1, 64):gsub("%W", "_"))
end

-- A copy of n as the builder's own, the sheet's fields f over it
function IT.copy(n, f)
	local base = n:match("[^/]*$")
	local cand, i = base, 1
	while M.item_types[IT.me() .. "/" .. cand] do
		i = i + 1
		cand = base .. "_" .. i
	end
	local j = {}
	for k, v in pairs(f or {}) do
		j[k] = v
	end
	j.format, j.author, j.version, j.look_data, j.package = nil, nil, nil,
			nil, nil
	j.op, j.name, j.preset = "item", cand, n
	send(j)
	IT.sel, IT.form = IT.me() .. "/" .. cand, nil
	log:info("kit editor: item " .. n .. " copied as " .. IT.sel)
end

-- The rows shown by the search (and their groups' headings)
function IT.filter()
	local q, seen, n = (IT.search or ""):lower(), {}, 0
	for _, r in ipairs(IT.rows or {}) do
		local on = q == "" or r.label:lower():find(q, 1, true) ~= nil
		r.row.visible = on
		seen[r.group] = seen[r.group] or on
		n = n + (on and 1 or 0)
	end
	for g, h in pairs(IT.heads or {}) do
		h.visible = seen[g] == true
	end
	-- (a layout only grows: the body shrunk to what it shows, the panel
	-- after it, NT.fit_panel)
	if NT.view and NT.view.contentElement then
		NT.view.contentElement.height = 0
	end
	if q ~= (IT.searched or "") then
		IT.searched = q
		log:info("kit editor: items for \"" .. q .. "\": " .. n)
	end
end

function NT.items(w)
	button(w, "New item type...", function()
		IT.sel, IT.form = "", nil
		log:info("kit editor: a new item type")
		refresh()
	end)
	-- (the touch mode's beside the palette's tabs, palette())
	if not NT.sh.on() then
		local sr = row(w)
		label(sr, "Search", 60)
		edit(sr, IT.search or "", function(s)
			IT.search = s
			IT.filter()
		end):SetName("item search")
	end
	local ammo, groups = {}, {}
	for _, sh in pairs(M.item_types or {}) do
		if type(sh.ammo) == "string" and sh.ammo ~= "" then
			ammo[sh.ammo] = true
		end
	end
	for _, n in ipairs(IT.names()) do
		local g = IT.group(n, ammo)
		groups[g] = groups[g] or {}
		table.insert(groups[g], n)
	end
	IT.rows, IT.heads = {}, {}
	local said = {}
	for _, g in ipairs(IT.GROUPS) do
		if groups[g] then
			IT.heads[g] = text(w, g, magic.Color(1.0, 0.85, 0.3))
		end
		for _, n in ipairs(groups[g] or {}) do
			local r = row(w)
			local b = button(r, M.shown(n), function()
				-- (a drag into the world was not a click)
				if S.palette_dragged then
					S.palette_dragged = nil
					return
				end
				IT.sel, IT.form = n, nil
				log:info("kit editor: item " .. n .. " selected")
				refresh()
			end, IT.sel == n)
			b:SetName("item " .. n)
			palette_buttons[#palette_buttons + 1] = {button = b,
				item = {label = M.shown(n), pickup = n}}
			button(r, "Copy as new", function()
				IT.copy(n)
			end):SetName("copy " .. n)
			if E.running then
				button(r, "Give to me", function()
					send({op = "give", item = n})
					log:info("kit editor: give me " .. n)
				end):SetName("give " .. n)
			end
			if IT.own(n) then
				button(r, "Delete", function()
					send({op = "item_delete", name = n})
					if IT.sel == n then
						IT.sel = nil
					end
					log:info("kit editor: item " .. n .. " deleted")
				end):SetName("delete " .. n)
			end
			IT.rows[#IT.rows + 1] = {row = r, label = M.shown(n), group = g}
			said[#said + 1] = g .. " " .. n
		end
	end
	if #IT.rows == 0 then
		text(w, "No item types", DIM)
	end
	text(w, "Drag one into the world to place it as a pickup", DIM)
	IT.filter()
	-- For a check: the list as it changes
	local line = "kit editor: items (" .. #said .. "): " ..
			table.concat(said, ", ")
	if line ~= IT.said then
		IT.said = line
		log:info(line)
	end
end

function M.items_changed()
	if E.editing and NT.tab() == "Items" then
		palette()
		inspector_window()
	end
end

-- The Entities tab: the entities, to select ([KIT_SELECT_BURIED]: one
-- under the ground too), in three tabs ([KIT_LIST_TABS], user): Game-wide
-- (the root's, no position), Scene (the scene's with no position: its
-- World, an environment) and Positioned (the scene's, or the root's,
-- placed), each in the order they were added; the tab kept for the
-- session. [KIT_NESTING] Positioned in the tree's order, each one under
-- its parent indented, [KIT_PANEL_PARENT] and a panel's elements under it
-- ([KIT_REPARENT_BUTTONS]: a Select with Switch parent armed picks the
-- parent)
-- The Entities tab's lists, and how deep in the tree each one is
function NT.entity_lists()
	local tabs = {["Game-wide"] = {}, Scene = {}, Positioned = {}}
	local indent = {}
	local function add_tree(t, e, d)
		table.insert(tabs[t], e)
		indent[e.id] = d
		for _, c in ipairs(NT.tree().kids[e.id] or {}) do
			if d < 16 then
				add_tree(t, c, d + 1)
			end
		end
	end
	for _, e in ipairs(entities()) do
		if e.kind ~= "scene" then
			local t = e.pos and "Positioned" or scene_name(e) and "Scene" or
					"Game-wide"
			if not NT.parent_of(e) then
				add_tree(t, e, 0)
			end
		end
	end
	return tabs, indent
end

-- (4z37h) A list's fitter: fit(s) is a row's name s cut to "..." so that
-- its button fits the palette's width (NT.room): on a phone a generator's
-- long line put a scroll bar across the list. Measured on the side before
-- the row is made (a row once wider keeps the list wider); done() when the
-- list is made
local function name_fitter()
	local p, t = button(magic.ui.root, "", function() end)
	local function width(s)
		t:SetText(s)
		return t.width + 16
	end
	local function fit(s)
		local room = NT.room or 1e9
		if width(s) <= room then
			return s
		end
		local cs = {}
		for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
			cs[#cs + 1] = ch
		end
		-- (the most characters that fit, by halves)
		local lo, hi = 0, #cs
		while lo < hi do
			local mid = math.ceil((lo + hi) / 2)
			if width(table.concat(cs, "", 1, mid) .. "...") <= room then
				lo = mid
			else
				hi = mid - 1
			end
		end
		return table.concat(cs, "", 1, lo) .. "..."
	end
	return fit, function() p:Remove() end
end

function NT.entities(w)
	local tabs, indent = NT.entity_lists()
	local tab = S.list_tab or "Game-wide"
	local fit_name, fitted = name_fitter()
	-- [KIT_GENERATORS] (4z37f) this scene's generators first (Run and its
	-- params in the inspector; 4z37h no Run here, the user's)
	local gens = {}
	for _, g in ipairs(E.state and E.state.generators or {}) do
		if g.scene == (E.state.scene or "") then
			gens[#gens + 1] = g
		end
	end
	if #gens > 0 then
		label(row(w), "Generators")
		for _, g in ipairs(gens) do
			local gr = row(w)
			NT.name_item(gr, "palette", find(g.id) or {id = g.id, name = g.name},
					fit_name((g.name ~= "" and g.name or g.type) .. ": " ..
					NT.gen_line(g)), function()
						M.select(g.id)
					end, nil, S.sel[g.id] ~= nil):SetName("generator " .. g.id)
		end
	end
	local tr = row(w)
	-- ([KIT_PHONE_EDITING] a dropdown: the three ran off a phone's pane;
	-- 4z37h the desktop mode's on a phone too, measured as the bar's)
	local drop_tabs = NT.sh.on()
	if not drop_tabs then
		local used = 0
		for _, name in ipairs({"Game-wide", "Scene", "Positioned"}) do
			local probe = button(magic.ui.root, name .. " (" .. #tabs[name] .. ")",
					function() end)
			used = used + probe.minWidth + 4
			probe:Remove()
		end
		drop_tabs = used > (NT.room or 1e9)
	end
	if drop_tabs then
		local c = {}
		for _, name in ipairs({"Game-wide", "Scene", "Positioned"}) do
			c[#c + 1] = {name .. " (" .. #tabs[name] .. ")", name}
		end
		ui_utils.dropdown(tr, c, tab, function(name)
			S.list_tab = name
			palette()
		end, {name = "entity lists", fill = true})
	else
		for _, name in ipairs({"Game-wide", "Scene", "Positioned"}) do
			button(tr, name .. " (" .. #tabs[name] .. ")", function()
				S.list_tab = name
				palette()
			end, name == tab)
		end
	end
	local n, ids = 0, {}
	for _, e in ipairs(tabs[tab]) do
		local gr = row(w)
		-- (to a hundredth: a member under a turned parent showed 1.0124,5,-3.02947)
		local at = {}
		for i, v in ipairs(e.pos or {}) do
			at[i] = string.format("%.10g", math.floor(v * 100 + 0.5) / 100)
		end
		local function pick()
			if not NT.pick_parent(e.id) then
				M.select(e.id)
			end
		end
		-- (4z37h) the row is its button: no Select, selected by its look
		local sb = NT.name_item(gr, "palette", e, fit_name(string.rep("    ",
				indent[e.id] or 0) .. NT.entity_label(e) .. (e.pos and " at " ..
				table.concat(at, ",") or "")), pick, nil, S.sel[e.id] ~= nil)
		-- For a driven click by whose it is
		sb:SetName("select " .. e.id)
		n = n + 1
		ids[#ids + 1] = (indent[e.id] or 0) > 0 and
				string.rep(">", indent[e.id]) .. e.id or e.id
	end
	fitted()
	if n == 0 then
		text(w, "None", DIM)
	end
	-- For a check: the tab and what it lists, as it changes
	local said = "kit editor: list " .. tab .. " (" .. n .. "): " ..
			table.concat(ids, ", ")
	if said ~= NT.list_said then
		NT.list_said = said
		log:info(said)
	end
end

-- The panel's body, each frame: as tall as it is, or the room there is
-- (a scroll bar then), and as wide, or the screen's (a bar across)
function NT.fit_panel()
	local w, view = W.palette, NT.view
	if not w or not view then
		return
	end
	local body = view.contentElement
	local foot = W.touch and W.touch.visible and W.touch.height + 16 or 12
	-- The screen's size at the unfitted scale (as fit_inspector's)
	narrow()
	local bottom = screen_ui.h - foot
	if W.people and W.people.visible then
		bottom = math.min(bottom, W.people.screenPosition.y - 8)
	end
	local sb = view.verticalScrollBar.width + 4
	-- The body as the view shows it: inside its panel's clip border
	-- (DefaultStyle's 2 a side)
	local bw, bh = body.width + 4, body.height + 4
	local room_w = (math.min(screen_ui.w, magic.ui.root.width) - 16 - 12 - 8) /
			S.font
	-- [KIT_PHONE_EDITING] The touch mode's pane: its rect (shell.lua)
	local pr = NT.sh.on() and NT.sh.pane_rect
	if pr then
		bottom, room_w = pr[2] + pr[4], pr[3] - 12
	end
	local hbar = bw > room_w and not pr
	-- [KIT_PALETTE_FOOT] What the window has under the view: its border,
	-- the palette's foot. The touch mode's view is its window's only child,
	-- the border as wide under it as above: the window held at the pane's
	-- height read it short, and the view shrank 2 px a frame (the sweep of
	-- 2026-11-12)
	local under = pr and view.position.y or
			w.height - view.position.y - view.height
	local room_h = bottom - view.screenPosition.y - under - 2 -
			(hbar and view.horizontalScrollBar.height + 4 or 0)
	local h = math.max(40, math.min(bh, room_h))
	local vbar = h < bh
	local vw = pr and room_w or math.min(bw + (vbar and sb or 0), room_w)
	local vh = h + (hbar and view.horizontalScrollBar.height + 4 or 0)
	-- The touch mode's: the body the view's width, its rows' targets spread
	-- across it (shell.lua's touch_size), no scrolling sideways
	local inner = pr and vw - 4 - (vbar and sb or 0)
	if inner and body.width ~= inner then
		body:SetFixedWidth(inner)
	end
	if view.height ~= vh or view.width ~= vw then
		view:SetScrollBarsVisible(hbar, vbar)
		view:SetFixedSize(vw, vh)
		-- A layout only grows the window (and stretches its rows to
		-- fill it): shrunk to what it holds
		w.width, w.height = 0, 0
		log:info(string.format("kit editor: the panel %d of %d tall, %d of " ..
				"%d wide, its window down to %d of %d", h, bh, vw, bw,
				w.screenPosition.y + w.height, bottom))
	end
	-- The touch mode's scroll put back once its window is at the touch size:
	-- palette()'s was clamped to the body before it grew (the sweep of
	-- 2026-11-12: a Favourite scrolled the list to its top)
	if pr and NT.want_y and w:GetVar("KitTouch") == "1" then
		view.viewPosition = magic.IntVector2(0, NT.want_y)
		if NT.want_y > 0 then
			log:info(string.format("kit editor: the panel scrolled back to " ..
					"%d (%d)", NT.want_y, view.viewPosition.y))
		end
		NT.want_y = nil
	end
end

-- [KIT] stage 5: the New tab, Kit packages from the Aittas in the
-- settings: each with Install (Upgrade where an older version is
-- installed here), which fetches it with what it needs and sends each to
-- the server; and Publish..., the builder's own prefabs and voxel types
-- written into a package for the publish screen (native)
function M.fetch_packages()
	-- [KIT_SERVER_PUBLISH] through the server where it lists Aittas (the
	-- web client too): its answer kit:aitta_list
	if (E.state and tonumber(E.state.server_aittas) or 0) > 0 then
		E.packages_status = "Asking the server's Aittas..."
		send({op = "aitta_list", kind = "kit"})
		send({op = "aitta_list", kind = "scene"})
		return
	end
	E.packages_status = "Asking the Aittas..."
	aitta.kit_packages(function(list)
		E.packages = list
		E.packages_status = #list == 0 and "No Kit packages on the Aittas " ..
				"in the settings" or nil
		log:info("kit editor: " .. #list .. " packages listed")
		for _, p in ipairs(list) do
			log:info("kit editor: package " .. tostring(p.label or p.key) ..
					" " .. p.version)
		end
		if S.tab == "New" then
			palette()
		end
	end)
	-- [KIT_SCENE_PACKAGES] and the scene packages
	aitta.kit_packages(function(list)
		E.scene_packages = list
		log:info("kit editor: " .. #list .. " scene packages listed")
		for _, p in ipairs(list) do
			log:info("kit editor: scene package " .. tostring(p.label) .. " " ..
					p.version .. " for " .. p.game)
		end
		if S.tab == "New" then
			palette()
		end
	end, "scene")
end

-- [AITTA_KEY_IDENTITY] A package's thing ("<fp>/<n>") as people read it:
-- its author's name, and its Aitta's host where that is ambiguous or
-- unverified (the server's word)
local function shown(n)
	local names = E.state and type(E.state.names) == "table" and
			E.state.names or {}
	return names[n] or n
end
M.shown = shown

-- server_aitta: the server fetches it from there ([KIT_SERVER_PUBLISH])
local function install(key, label, server_aitta)
	E.status = "Fetching " .. (label or key) .. "..."
	log:info("kit editor: fetching " .. key)
	people()
	if server_aitta then
		return send({op = "aitta_install", kind = "kit", key = key,
			aitta = server_aitta})
	end
	aitta.kit_fetch(key, function(list, why)
		if not list then
			E.status = "Not installed: " .. tostring(why)
			log:info("kit editor: " .. E.status)
			return people()
		end
		for _, p in ipairs(list) do
			log:info("kit editor: sending " .. p.key .. " " .. p.version)
			-- The Aitta it came from first, which the server asks whose
			-- key it is
			buildat.send_packet("kit:package", p.aitta .. "\0" .. p.data)
		end
	end)
end

local function new_tab(w)
	local have = E.state.packages or {}
	if E.packages_status then
		text(w, E.packages_status, DIM)
	end
	for i, p in ipairs(E.packages or {}) do
		if i > 12 then
			break
		end
		local r = row(w)
		local t = text(r, tostring(p.label or p.key) .. " " .. p.version)
		t.minWidth = 220
		local cur = have[p.key]
		if cur == p.version then
			text(r, "installed", DIM)
		else
			button(r, cur and "Upgrade" or "Install", function()
				install(p.key, p.label, p.server and p.aitta)
			end):SetName("install " .. tostring(p.name))
		end
		if p.description ~= "" then
			text(w, p.description:sub(1, 80), DIM)
		end
	end
	local r = row(w)
	label(r, "Package:")
	edit(r, E.package_name, function(s)
		E.package_name = s
	end)
	-- [KIT_SERVER_PUBLISH] each Publish as this server or with the
	-- builder's own key (NT.publish_as)
	button(w, "Publish my prefabs...", function()
		NT.publish_checked("my prefabs", function()
			NT.publish_as("prefabs", nil, function()
				send({op = "export"})
			end)
		end)
	end):SetName("publish prefabs")
	-- [KIT_PROJECT_EXPORT] The game's start as a template file, which
	-- New's "From a file..." makes a game of on another server. Here for a
	-- builder; Workbench's Games list (an admin's) has them too (4z37i)
	if (E.state.project or "") ~= "" then
		local r = row(w)
		button(r, "Export this game", function() M.export_game() end)
		button(r, "Publish this game...", M.publish_game):SetName("publish project")
	end
	-- [KIT_CHECKPOINT_WHOLE]
	button(row(w), "Checkpoints...", function()
		NT.checkpoints("list")
	end):SetName("checkpoints")
	-- [KIT_SCENE_PACKAGES] The Aittas' scene packages, this project's
	-- game's first, each added as a new scene; this scene exported as a
	-- file (the scene list's Add from a file... takes it) or published
	if not E.state.can_make_scenes then
		return
	end
	local game = E.state.game or ""
	local list = {}
	for _, p in ipairs(E.scene_packages or {}) do
		list[#list + 1] = p
	end
	table.sort(list, function(a, b)
		if (a.game == game) ~= (b.game == game) then
			return a.game == game
		end
		return a.time > b.time
	end)
	if #list > 0 then
		text(w, "Scenes:", DIM)
	end
	for i, p in ipairs(list) do
		if i > 8 then
			break
		end
		local r = row(w)
		button(r, "Add " .. (p.title ~= "" and p.title or p.name), function()
			M.add_scene(p)
		end)
		text(r, tostring(p.label) .. " " .. p.version, DIM)
		if p.game ~= game then
			text(w, "made for " .. p.game, DIM)
		end
	end
	if (E.state.project or "") ~= "" then
		local r = row(w)
		button(r, "Export this scene", function()
			M.export_scene(current_scene())
		end)
		button(r, "Publish this scene...", function()
			M.publish_scene(current_scene())
		end):SetName("publish scene")
	end
end

-- (kit_plan 4z37i) Also Workbench's Games list (note: the answer a
-- notification, the editor's status line being under the list) and the
-- Scenes window's
function M.export_game(note)
	log:info("kit editor: export this project")
	E.export_note = note
	send({op = "export_project"})
end

-- (as the server only: a template with one's own key is the launcher's,
-- from the exported file; the form the editor's, so the tools on)
function M.publish_game()
	if not E.editing then
		M.set_tools(true)
	end
	NT.publish_checked("this game", function()
		NT.publish_as("project")
	end)
end

function M.export_scene(scene)
	log:info("kit editor: export the scene " .. scene)
	send({op = "export_scene", scene = scene})
end

function M.publish_scene(scene)
	NT.publish_checked("this scene", function()
		NT.publish_as("scene", scene, function()
			send({op = "export_scene", scene = scene, publish = true})
		end)
	end)
end

-- The Place tab ([KIT_PALETTE_SECTIONS] was Components): the types and the
-- prefabs, a click arms one (placed by the clicks on the view) or, with no
-- position, opens its menu; a drag puts one where it is let go
function NT.components(w)
	-- [KIT] stage 5: its tabs at its foot (what is above them stays where
	-- it was): all, the favourites and the New tab, and the credits
	-- (a player's in the pause menu)
	-- [KIT_PALETTE_FOOT] The foot, the armed one's Favourite and the tabs,
	-- in the panel's window under the view (created after it), not in the
	-- body: the list scrolls, they stay in view (NT.fit_panel leaves them
	-- their room)
	-- simplified: the foot's rows do not wrap; a screen narrower than the
	-- tabs or a long name's Favourite runs off it (wrap as palette()'s tabs)
	-- [KIT_PHONE_EDITING] The touch mode's pane: in the body, after the list
	-- (a short pane has no room for a foot beside it: the list was squeezed
	-- under its rows)
	local foot = NT.sh.on() and w or W.palette
	NT.pal_new = nil
	local function tabs()
		-- (the touch mode's in the palette's dropdown, palette())
		if NT.sh.on() then
			return
		end
		local tr = row(foot)
		for _, tab in ipairs({"All", "Favourites", "New"}) do
			button(tr, tab, function()
				S.tab = tab
				log:info("kit editor: the palette's " .. tab .. " tab")
				if tab == "New" then
					M.fetch_packages()
				end
				palette()
			end, (S.tab or "All") == tab)
		end
		button(tr, "Credits", M.show_credits)
	end
	if S.tab == "New" then
		new_tab(w)
		return tabs()
	end
	local items = NT.palette_items(S.tab)
	if #items == 0 and S.tab == "Favourites" then
		text(w, "None yet: click one, then \"Favourite\"", DIM)
	end
	-- [KIT_CUSTOM_TYPES] a type of the project's own, local/<name>; not
	-- while the filter finds (the entries where they were)
	if (S.tab or "All") == "All" then
		NT.pal_new = button(w, "New type...", function()
			NT.type_dialog(nil)
		end)
		NT.pal_new:SetName("type new")
	end
	-- [KIT_PALETTE_SECTIONS] Each section (the type's about.group, a
	-- prefab's group) under its header, which folds it; in Favourites one
	-- list. The filter is above the view (palette())
	local sections = {}
	for _, it in ipairs(items) do
		local g = S.tab == "Favourites" and "" or it.group
		if not sections[g] then
			sections[g] = {}
		end
		table.insert(sections[g], it)
	end
	NT.pal_rows, NT.pal_heads, NT.pal_body = {}, {}, w
	local said = {}
	local r
	-- [KIT_PHONE_EDITING] The touch mode's pane: two to a row where they fit
	-- its width (its view's body, scroll bar out), else one (two long names
	-- held the body wider than the pane, the rows off its right)
	local room = NT.sh.on() and (NT.sh.pane_w() - 36) / S.font
	for _, g in ipairs(S.tab == "Favourites" and {""} or NT.GROUPS) do
		local closed = S.palette_closed[g]
		if sections[g] and g ~= "" then
			NT.pal_heads[g] = button(w, (closed and "+ " or "- ") .. g ..
					" (" .. #sections[g] .. ")", function()
				S.palette_closed[g] = not closed or nil
				log:info("kit editor: the palette's section " .. g ..
						(closed and " open" or " closed"))
				palette()
			end)
			NT.pal_heads[g]:SetName("section " .. g)
			said[#said + 1] = g .. " " .. #sections[g]
		end
		local used
		for i, it in ipairs(sections[g] or {}) do
			if room then
				if i == 1 or used == nil then
					r = row(w)
				end
			elseif i % 2 == 1 then
				r = row(w)
			end
			local armed = S.placing ~= nil and S.placing.label == it.label
			local b
			local function make(r)
			b = button(r, it.label, function()
				-- A click: armed, or no longer (a drag was not a click)
				if S.palette_dragged then
					S.palette_dragged = nil
					return
				end
				-- [KIT_PALETTE_MENU] No click on the view to wait for: a menu
				if NT.positionless(it) then
					local p = b.screenPosition
					return NT.palette_menu(it, p.x, p.y + b.height)
				end
				-- [KIT_PREFAB_ROOT] A prefab: Place (arms), Rename, Delete
				-- ([KIT_PALETTE_MENU_CHOICE] one with no more than Place
				-- and Favourite armed as a type is, its Favourite the foot's)
				if it.prefab and NT.pf.has_menu(it) then
					local p = b.screenPosition
					return NT.pf.menu(it, p.x, p.y + b.height, palette)
				end
				if armed then
					S.placing = nil
					log:info("kit editor: placing nothing")
					palette()
				else
					NT.arm(it)
				end
			end, armed)
			end
			make(r)
			if room and used and used + 4 + b.minWidth > room then
				b:Remove()
				r = row(w)
				make(r)
				used = nil
			end
			-- (the second of a row ends it)
			used = room and not used and b.minWidth or nil
			local pb = {button = b, item = it, row = r, group = g}
			palette_buttons[#palette_buttons + 1] = pb
			NT.pal_rows[#NT.pal_rows + 1] = pb
		end
	end
	NT.palette_filter()
	local line = "kit editor: the palette's sections: " ..
			table.concat(said, ", ")
	if #said > 0 and line ~= NT.sections_said then
		NT.sections_said = line
		log:info(line)
	end
	-- The armed one starred or not
	if S.placing then
		local label = S.placing.label
		-- [KIT] stage 4l: the type's average cost, its instances' now
		if S.placing.type then
			text(foot, NT.cost_line(S.placing.type), DIM)
		end
		local fs, fn = NT.favourite(S.placing.key or label, label, palette)
		button(foot, fs, fn)
	end
	tabs()
end

-- [KIT_PALETTE_SECTIONS] The palette's sections in order: a type's
-- about.group, a stock prefab's group; a builder's own prefabs are
-- Prefabs, a type that names none (or another) Other
NT.GROUPS = {"World", "Building", "Logic", "Game", "Players", "Creatures",
	"Vehicles", "Items", "UI", "Prefabs", "Other"}
local GROUP_KNOWN = {}
for _, g in ipairs(NT.GROUPS) do
	GROUP_KNOWN[g] = true
end
-- The sections folded (by the header), this session's
-- simplified: not remembered over a rejoin (MEM's lines are the upgrade)
S.palette_closed = {}

-- What the palette lists, in a tab: {key, label, type or prefab, group,
-- find: the lower case text the filter looks in}
function NT.palette_items(tab)
	local fav = {}
	if tab == "Favourites" then
		for _, n in ipairs(aitta.kit_favourites()) do
			fav[n] = true
		end
	end
	local items = {}
	-- Each by its name (a favourite's), shown as people read it
	for _, t in ipairs(E.state.palette or {}) do
		if tab ~= "Favourites" or fav[t] then
			local about = type_of(t).about
			about = type(about) == "table" and about or {}
			local g = GROUP_KNOWN[about.group] and about.group or "Other"
			items[#items + 1] = {key = t, label = shown(t), type = t, group = g,
				find = (t .. " " .. shown(t) .. " " .. tostring(about.what or "") ..
						" " .. tostring(about.keywords or "")):lower()}
		end
	end
	local info = E.state.prefabs_info or {}
	for _, p in ipairs(E.state.prefabs or {}) do
		if tab ~= "Favourites" or fav["[" .. p .. "]"] then
			local g = (info[p] or {}).group
			items[#items + 1] = {key = "[" .. p .. "]",
					label = "[" .. shown(p) .. "]", prefab = p,
					group = GROUP_KNOWN[g] and g or "Prefabs",
					find = (p .. " " .. shown(p)):lower()}
		end
	end
	return items
end

-- [KIT_PALETTE_SECTIONS] The entries the filter finds (all of an open
-- section's with none typed), a row with none hidden, the headers with
-- anything typed (what it finds one list). simplified: an entry found keeps its row's place, so a
-- row may show one of its two
function NT.palette_filter()
	local q = (S.palette_filter or ""):lower()
	local n, names = 0, {}
	for _, pb in ipairs(NT.pal_rows or {}) do
		local on
		if q == "" then
			on = not S.palette_closed[pb.group]
		else
			on = pb.item.find:find(q, 1, true) ~= nil
		end
		pb.hidden = not on
		pb.button.visible = on
		if on then
			n = n + 1
			names[#names + 1] = pb.item.label
		end
	end
	local rows = {}
	for _, pb in ipairs(NT.pal_rows or {}) do
		rows[pb.row] = rows[pb.row] or not pb.hidden
	end
	for r, any in pairs(rows) do
		r.visible = any
	end
	for _, h in pairs(NT.pal_heads or {}) do
		h.visible = q == ""
	end
	if NT.pal_new then
		NT.pal_new.visible = q == ""
	end
	-- (a layout only grows, stretching what is left: the body shrunk to
	-- what it shows, the panel after it, NT.fit_panel)
	if NT.pal_body then
		NT.pal_body.height = 0
	end
	local line = "kit editor: the palette for \"" .. q .. "\": " .. n ..
			(n > 0 and n <= 12 and ": " .. table.concat(names, ", ") or "")
	if line ~= NT.filtered then
		NT.filtered = line
		log:info(line)
	end
end

-- [KIT_PALETTE_MENU] A type that says no_position: no click on the view
-- places it. [KIT_POSITIONLESS_PLACE] Nor a root type (the rules, the
-- terrain, the environment, the controls, the movements...): the server
-- puts it on the root or the scene and keeps no position
function NT.positionless(it)
	local t = it.type ~= nil and type_of(it.type)
	return t and (t.no_position == true or t.root == true) or false
end

-- [KIT_POSITIONLESS_PLACE] The inspector unfolded (a narrow screen's) for
-- an entity just placed
function NT.show_inspector()
	if NT.sh.on() then
		return NT.sh.show("inspector")
	end
	if folded("inspector") then
		toggle_fold("inspector")
		refresh()
	end
end

function NT.arm(it, free)
	M.set_tool(nil)
	S.reparent = nil
	S.placing = {type = it.type, prefab = it.prefab, label = it.label,
			key = it.key, free = free}
	log:info("kit editor: placing " .. it.label)
	NT.palette_chosen(it)
	palette()
end

-- The type's average cost, its instances' now ([KIT] stage 4l)
function NT.cost_line(t)
	local c = E.costs and E.costs.types and E.costs.types[t]
	return c and string.format("Cost: %.2f%% of Kit's budget each", c) or
			"Cost: unknown until one runs"
end

-- A favourite's button: its text and what it does, redraw after
function NT.favourite(name, label, redraw)
	local on = false
	for _, n in ipairs(aitta.kit_favourites()) do
		on = on or n == name
	end
	return (on and "Unfavourite " or "Favourite ") .. label, function()
		aitta.kit_favourite(name, not on)
		log:info("kit editor: " .. label .. (on and " not" or "") ..
				" a favourite")
		redraw()
	end
end

-- [KIT_PALETTE_MENU] A positionless type's menu, in UI units; what the
-- palette's foot has for an armed one is here, it is never armed
function NT.palette_menu(it, x, y)
	local fs, fn = NT.favourite(it.key, it.label, function()
		palette()
		-- (the touch mode's closed: it was opened again over the pane, the
		-- sweep of 2026-11-12)
		if not NT.sh.on() then
			NT.palette_menu(it, x, y)
		end
	end)
	local items = {it.label, NT.cost_line(it.type), {"Place", function()
		NT.palette_chosen(it)
		NT.place_now(it)
	end}}
	-- [KIT_ROOT_EDIT] one with no position on the app root (a root type
	-- goes there by Place; [KIT_SIDE_SCENERY] (1) an environment on the
	-- scene edited in a game of several scenes)
	local t = type_of(it.type)
	if it.type and ((t.no_position and not t.root) or t.environment) then
		items[#items + 1] = {"Place on the app root", function()
			NT.palette_chosen(it)
			NT.place_now(it, "root")
		end}
	end
	items[#items + 1] = {fs, fn}
	items[#items + 1] = {"Cancel", function() end}
	NT.menu(items, x, y)
	log:info("kit editor: the palette's menu of " .. it.label)
end

palette = function()
	if NT.view then
		NT.y[NT.shown or ""] = NT.want_y or NT.view.viewPosition.y
	end
	NT.view, ED.rows, ED.hover = nil, {}, nil
	drop("palette")
	palette_buttons = {}
	if not E.editing or folded("palette") or NT.sig() then
		return
	end
	local y = W.bar and W.bar.height + 12 or 40
	local w = window(magic.HA_LEFT, magic.VA_TOP, 8, y)
	W.palette = w
	local tab = NT.tab()
	NT.shown = tab == "Entities" and "Entities/" .. (S.list_tab or "") or tab
	-- [KIT_PALETTE_HIDE] Hidden to its title, as floorplanner's palette: the
	-- world the room; open again by the title or a tab chosen (a tool's key).
	-- This session's. The touch mode's pane and a narrow screen's Tools fold
	-- it already
	if not NT.sh.on() and not narrow() then
		if tab ~= S.palette_tab then
			if S.palette_hidden then
				log:info("kit editor: the palette shown by the " .. tab .. " tab")
			end
			S.palette_tab, S.palette_hidden = tab, nil
		end
		local hb, ht = button(w, S.palette_hidden and "Palette: " .. tab or "Palette",
				function()
			S.palette_hidden = not S.palette_hidden or nil
			log:info("kit editor: the palette " .. (S.palette_hidden and "hidden" or "shown"))
			palette()
		end)
		hb:SetName("palette hide")
		-- (its mark at the right end, floorplanner's panel.mark)
		local m = text(hb, S.palette_hidden and "▼" or "▲")
		m:SetAlignment(magic.HA_RIGHT, magic.VA_CENTER)
		m:SetPosition(-6, 0)
		ht:SetPosition(-(m.width + 16) / 2, 0)
		hb.minWidth = hb.minWidth + m.width + 16
		if S.palette_hidden then
			return
		end
	end
	-- The tabs, NT.TABS's rows, each in as many as the screen's width
	-- needs (with room for the row's spacing and the scroll bar's)
	local room = (math.min(screen_ui.w or 1e9, magic.ui.root.width) - 16 - 12 -
			24) / S.font
	-- [KIT_PHONE_EDITING] The touch mode's pane is one view that scrolls: the
	-- tabs and the filter in it too, the list given the pane's height (the
	-- phone test of 2026-11-12: two rows of it showed under them)
	local sh = NT.sh.on()
	local view, body
	if sh then
		room = (NT.sh.pane_w() - 12 - 24) / S.font
		view = w:CreateChild("ScrollView")
		body = view:CreateChild("UIElement")
		body:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	end
	local top = body or w
	-- (the touch mode's: the tabs, the Place tab's own and Credits... one
	-- dropdown, the filter beside it: the sweep of 2026-11-12, two rows of
	-- tabs and the Place tab's under its list)
	local fr = sh and row(top)
	if sh then
		local c = {}
		for _, names in ipairs(NT.TABS) do
			for _, name in ipairs(names) do
				if NT.tab_shown(name) then
					c[#c + 1] = {name, name}
					if name == "Place" then
						c[#c + 1] = {"Place: Favourites", "\1Favourites"}
						c[#c + 1] = {"Place: New", "\1New"}
					end
				end
			end
		end
		c[#c + 1] = {"Credits...", "\0credits"}
		local cur = tab ~= "Place" and tab or (S.tab == "Favourites" or
				S.tab == "New") and "\1" .. S.tab or "Place"
		local d = ui_utils.dropdown(fr, c, cur, function(v)
			if v == "\0credits" then
				palette()
				return M.show_credits()
			end
			local sub = v:sub(1, 1) == "\1" and v:sub(2) or "All"
			if S.tab ~= sub then
				S.tab = sub
				log:info("kit editor: the palette's " .. sub .. " tab")
				if sub == "New" then
					M.fetch_packages()
				end
			end
			if sub ~= "All" or v == "Place" then
				v = "Place"
			end
			if v ~= tab then
				NT.choose(v)
			else
				palette()
			end
		end, {name = "palette tabs"})
		-- (the filter the rest of the row: the dropdown's own width, its
		-- longest choice's, left the field 120 and pushed x off the pane)
		d:SetVar("KitNarrow", "1")
		d:SetFixedWidth(math.floor(room * 0.45))
	end
	for _, names in ipairs(sh and {} or NT.TABS) do
		local r, used = nil, 0
		for _, name in ipairs(names) do
			if NT.tab_shown(name) then
				local key = NT.TAB_KEY[name]
				local s = name .. ((key and not S.touch) and
						" (" .. M.key_name(key) .. ")" or "")
				-- Measured on the side, as the bar's (place())
				local probe = button(magic.ui.root, s, function() end)
				local bw = probe.minWidth + 4
				probe:Remove()
				if not r or used > 0 and used + bw > room then
					r, used = row(top), 0
				end
				button(r, s, function() NT.choose(name) end, name == tab)
				used = used + bw
			end
		end
	end
	-- [KIT_PALETTE_SECTIONS] The filter over the list, out of its scroll:
	-- in sight in a window with room for a row of it. ([KIT_PHONE_EDITING]
	-- The touch mode's Items' search the same, beside the tabs: the sweep of
	-- 2026-11-12 had it a labelled row in the list)
	local items = sh and tab == "Items"
	if (tab == "Place" and S.tab ~= "New") or items then
		fr = fr or row(top)
		if not sh then
			label(fr, "Filter", 50)
		end
		local name = items and "item search" or "palette filter"
		local fe = edit(fr, items and (IT.search or "") or S.palette_filter or "",
				function(s)
			if items then
				IT.search = s
				return IT.filter()
			end
			S.palette_filter = s
			NT.palette_filter()
		end)
		fe:SetName(name)
		local x = button(fr, "x", function()
			fe:SetText("")
		end)
		x:SetName(name .. " clear")
		x:SetVar("KitNarrow", "1")
		if sh then
			x:SetFixedWidth(math.ceil(NT.sh.TOUCH / S.font))
		end
	end
	if not sh then
		view = w:CreateChild("ScrollView")
		body = view:CreateChild("UIElement")
		body:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	end
	NT.names_list("palette", view)
	-- (a list's rows fit this: name_fitter)
	NT.room = room
	local fill = tab == "Items" and NT.items or
			tab == "Terrain" and terrain_panel or tab == "Voxels" and
			NT.voxels or tab == "Box" and NT.box_section or
			tab == "Entities" and NT.entities or
			tab == "Sounds" and NT.sounds or NT.components
	fill(body)
	view:SetStyleAuto()
	view:SetFocusMode(magic.FM_NOTFOCUSABLE)
	view.scrollBarsAutoVisible = false
	view:SetScrollBarsVisible(false, false)
	view.contentElement = body
	body:SetPosition(0, 0)
	view:SetFixedSize(body.width, body.height)
	NT.view = view
	NT.fit_panel()
	view.viewPosition = magic.IntVector2(0, NT.y[NT.shown] or 0)
	-- (the touch mode's again at the touch size, NT.fit_panel)
	NT.want_y = sh and NT.y[NT.shown] or nil
end

-- The voxels to place: the World's material set's first
-- ([KIT_MATERIAL_SETS]), then the builders' own, then by name
voxel_names = function()
	local names, own, set = {}, {}, {}
	for _, v in ipairs(E.state and E.state.voxels or {}) do
		names[#names + 1] = v.name
		own[v.name] = v.author ~= nil
		set[v.name] = v.set == true
	end
	table.sort(names, function(a, b)
		if set[a] ~= set[b] then
			return set[a]
		end
		if own[a] ~= own[b] then
			return own[a]
		end
		return a < b
	end)
	return names
end

-- [KIT_EDIT_VOXELS] The voxel in hand (nil: none): the app's
-- (O.pick_voxel) and the voxels tool's, on with one and away with none
-- Whether a material of the palette has shapes (module.lua's hand_voxel)
-- [KIT_TINT_PALETTE] A material's tints as the dropdown and the log name
-- them: {{label, index}...}, its palette's length (an index past it draws
-- as 0), its entries' names where it has them
function M.tints_of(name)
	local entry
	for _, v in ipairs(E.state and E.state.voxels or {}) do
		if v.name == name then
			entry = v
		end
	end
	local colors = entry and type(entry.tint) == "table" and entry.tint or {}
	local names = entry and type(entry.tint_names) == "table" and
			entry.tint_names or {}
	local n = math.max(1, math.min(16, #colors > 0 and #colors or 16))
	local out = {}
	for i = 0, n - 1 do
		local nm = names[i + 1]
		out[#out + 1] = {type(nm) == "string" and nm ~= "" and nm or
				(i == 0 and "default" or tostring(i)), i}
	end
	return out
end

-- "3 (very muddy)": the log's tint, its name after it when named
function M.tint_label(name, i)
	local t = M.tints_of(name)[i + 1]
	return tostring(i) .. (t and t[1] ~= tostring(i) and " (" .. t[1] .. ")"
			or "")
end

-- A check's look at a material's tints as the dropdown has them:
-- `event kit_tints <material>` logs "kit editor: tints of <material>:
-- default, dusty, ..."
magic.SubscribeToEvent("command_seq:kit_tints", function(_, data)
	local name = data:GetString("Param")
	local labels = {}
	for _, t in ipairs(M.tints_of(name)) do
		labels[#labels + 1] = t[1]
	end
	log:info("kit editor: tints of " .. name .. ": " ..
			table.concat(labels, ", "))
end)

function M.material_has_shapes(name)
	for _, v in ipairs(E.state and E.state.voxels or {}) do
		if v.name == name then
			return v.shapes == true
		end
	end
	return false
end

function M.pick_voxel(name)
	-- A material without shapes is placed as its cube
	if name ~= S.voxel and not M.material_has_shapes(name) then
		M.hand.shape = ""
	end
	S.voxel = name
	log:info("kit editor: in hand " .. tostring(name or "none"))
	if name and O.pick_voxel then
		O.pick_voxel(name)
	end
	if name and O.solid then
		M.set_tool("voxels")
	elseif S.tool == "voxels" then
		M.set_tool(nil)
	end
	palette()
end

-- N or Voxels: the tool on (with the list's first in hand if none is) or
-- away
function M.toggle_voxels()
	if S.tool == "voxels" then
		return M.set_tool(nil)
	end
	if not S.voxel then
		return M.pick_voxel(voxel_names()[1])
	end
	M.set_tool("voxels")
end

-- The palette's entry the pointer is on
local function palette_at(mx, my)
	local sc = magic.ui.scale
	-- (one scrolled out of the panel's view is not there, nor one under a menu)
	if not NT.view or not inside(NT.view, mx / sc, my / sc) or
			(W.ctx and inside(W.ctx, mx / sc, my / sc)) then
		return nil
	end
	for _, pb in ipairs(palette_buttons) do
		if not pb.hidden and inside(pb.button, mx / sc, my / sc) then
			return pb.item
		end
	end
end

local WIDGETS = {row = row, label = label, text = text, warn = WARN,
	edit = edit, dropdown = function(parent, choices, current, on_choose)
		return ui_utils.dropdown(parent, choices, current, on_choose)
	end}

-- A parameter as settings_form's field: Kit's types on the form's
local function field(name, d, values)
	local f = {name = name, label = name, default = d.default,
		min = d.min, max = d.max}
	local t = d.type
	if type(d.choices) == "table" then
		f.type = "choice"
		f.choices = {}
		for _, c in ipairs(d.choices) do
			f.choices[#f.choices + 1] = {tostring(c), c}
		end
	elseif d.choices_from == "items" then
		-- [KIT_ITEMS_TAB] an item: the Items tab's list
		f.type = "choice"
		f.choices = IT.choices(values[name])
	elseif d.choices_from == "biomes" and E.state and E.state.terrain then
		-- The material set's biomes, as the Terrain tool's (the value
		-- there too when it is none of them, the server's refusal named)
		f.type = "choice"
		f.choices = {}
		local has = false
		for _, b in ipairs(E.state.terrain.biomes or {}) do
			f.choices[#f.choices + 1] = {b, b}
			has = has or b == values[name]
		end
		if not has and type(values[name]) == "string" then
			f.choices[#f.choices + 1] = {values[name], values[name]}
		end
	elseif d.choices_from == "material_sets" and E.state and E.state.terrain then
		-- [KIT_MATERIAL_SETS] the sets a World may be made of ({label, id})
		f.type = "choice"
		f.choices = {}
		local has = false
		for _, s in ipairs(E.state.terrain.material_sets or {}) do
			f.choices[#f.choices + 1] = {s[1], s[2]}
			has = has or s[2] == values[name]
		end
		if not has and type(values[name]) == "string" then
			f.choices[#f.choices + 1] = {values[name], values[name]}
		end
	elseif d.choices_from == "movements" then
		-- [KIT_PLANE] The types stepping players' bodies (a `movement` and not a
		-- creature's or a course's: kit_play.cpp's check_set_param), and none; the
		-- value too when it is none of them
		f.type = "choice"
		local names = {}
		for t, o in pairs(E.state and E.state.types or {}) do
			local mv = type(o) == "table" and o.movement
			if type(mv) == "table" and not mv.steered and not mv.timed then
				names[#names + 1] = t
			end
		end
		table.sort(names)
		names[#names + 1] = "none"
		-- (said once as it changes: a check's, a custom movement in it)
		local said = "kit editor: the movements: " .. table.concat(names, ", ")
		if said ~= NT.movements_said then
			NT.movements_said = said
			log:info(said)
		end
		f.choices = {}
		local has = values[name] == nil
		for _, t in ipairs(names) do
			f.choices[#f.choices + 1] = {t, t}
			has = has or t == values[name]
		end
		if not has and type(values[name]) == "string" then
			f.choices[#f.choices + 1] = {values[name], values[name]}
		end
	elseif d.choices_from == "scenes" then
		-- [KIT_TP_SCENE_CHOICE] The composition's scenes ("" none; the value
		-- too when it names none of them)
		f.type = "choice"
		f.choices = {{"none", ""}}
		local has = values[name] == "" or values[name] == nil
		for _, sn in ipairs(E.state and E.state.scenes or {}) do
			f.choices[#f.choices + 1] = {sn, sn}
			has = has or sn == values[name]
		end
		if not has and type(values[name]) == "string" then
			f.choices[#f.choices + 1] = {values[name], values[name]}
		end
	elseif d.choices_from == "voxels" then
		-- [KIT_LOOK_MATERIAL] The voxel materials, as the voxels tool's (the
		-- value too when it is none of them)
		f.type = "choice"
		f.choices = {{"none", ""}}
		local has = values[name] == ""
		for _, v in ipairs(voxel_names()) do
			f.choices[#f.choices + 1] = {v, v}
			has = has or v == values[name]
		end
		if not has and type(values[name]) == "string" then
			f.choices[#f.choices + 1] = {values[name], values[name]}
		end
	elseif t == "sound" then
		-- [KIT_SOUNDS] the project's sounds and "none"
		f.type = "choice"
		f.choices = M.sound_choices(values[name])
	elseif t == "prefab" then
		f.type = "choice"
		f.choices = {{"none", ""}}
		for _, p in ipairs(E.state.prefabs or {}) do
			f.choices[#f.choices + 1] = {shown(p), p}
		end
	elseif t == "number" or t == "bool" then
		f.type = t
	elseif t == "entity" then
		f.type = "choice"
		f.choices = {{"none", 0}}
		-- [KIT_SCENES] every scene's, another's named (a portal's target)
		local cur = current_scene()
		for _, e in ipairs(all_entities()) do
			if e.kind ~= "scene" then
				local s = scene_name(e)
				f.choices[#f.choices + 1] = {NT.entity_label(e) ..
						((s and s ~= cur) and " (" .. s .. ")" or ""), e.id}
			end
		end
	else
		f.type = "text"
		f.max_length = t == "voxel" and 64 or 256
		if t == "position" and type(values[name]) == "table" then
			values[name] = table.concat(values[name], " ")
		end
	end
	return f
end

-- A signal's value's type as a label says it ("" for any)
-- A signal's type as the editor calls it: "string:player" reads as player
local function signal_kind(t, kind, name)
	local labels, types = t[kind .. "_labels"], t[kind .. "_types"]
	return type(labels) == "table" and labels[name] or
			type(types) == "table" and types[name] or nil
end

local function typed(t, kind, name)
	local ty = signal_kind(t, kind, name)
	return (ty and ty ~= "any") and " (" .. ty .. ")" or ""
end

-- [KIT] stage 4d: an entity of the round's own (made in play) or a
-- player's, shown and not edited
local function inspect_made(w, e)
	NT.name_item(w, "inspector", e, NT.entity_label(e), function() end)
	-- [KIT] stage 4l: what it costs, changed in place as "kit:costs" comes
	S.cost_text = text(w, M.cost_line(e.id), DIM)
	S.cost_id = e.id
	text(w, e.kind == "player" and "A player" or ("Made in play" ..
			(e.made == "b" and " by " .. tostring(e.made_by) or "") ..
			", by entity " .. tostring(e.maker) .. ": gone at End"), DIM)
	for _, c in ipairs(e.components or {}) do
		text(w, c.type, magic.Color(1.0, 0.85, 0.3))
	end
end

-- A link begun (the inspector's "Link <output>", or a port's drag)
local function begin_link(id, comp, output)
	E.link = {id = id, comp = comp, output = output}
	local e = find(id)
	local t = e and e.components and e.components[comp + 1] and
			type_of(e.components[comp + 1].type) or {}
	E.status = "Linking " .. id .. "'s " .. output ..
			typed(t, "outputs", output) .. ": select the entity to link to"
	log:info("kit editor: linking from " .. id .. " " .. output)
end

-- [KIT_PARAM_CATEGORIES] The inspector's categories of a component's parameters,
-- a parameter's `cat` in its type (undeclared: Behaviour). The chip chosen
-- (S.param_cat; "all", or nil: the type's "main", without any All) is kept
-- between entities: a type without it shows All and it is chosen again on the
-- next that has it. Kit's own HUD element
-- selected narrows kit/game_rules to its <name>_*, until a chip is pressed
-- (S.cat_released). A chip holding an edit not applied says so with a " *".
-- simplified: the marks are read as the inspector is drawn: a value being typed
-- marks its own chip, the one in view, only on the next draw
NT.CATS = {{"main", "Main"}, {"behaviour", "Behaviour"}, {"hud", "HUD"}, {"look", "Look"},
	{"physics", "Physics"}, {"advanced", "Advanced"}}
NT.CAT_ROW_MIN = 8
NT.OWN_NAMES = {health = "Health bar", hotbar = "Hotbar", feed = "Kill feed",
	hint = "Spectate hint", item_line = "Item line"}

function NT.cat_of(d)
	for _, c in ipairs(NT.CATS) do
		if d.cat == c[1] then
			return c[1]
		end
	end
	return "behaviour"
end

function NT.own_keep(own)
	local prefix = own .. "_"
	return function(k)
		return k:sub(1, #prefix) == prefix
	end
end

-- A chip pressed: the parameters drawn again, from the top; what is pending
-- stays in E.pending
function NT.cat_pick(cat, own)
	S.param_cat, S.cat_released, S.cat_top = cat, own, true
	log:info("kit editor: the chip " .. tostring(cat or "all"))
	inspector_window()
end

-- The row at the top of a component's parameters, none on a type with few or
-- with one category. Returns keep(name, decl) for params_form
function NT.cat_row(w, e, ci, c, t)
	local decl, has, n, kinds = t.params or {}, {}, 0, 0
	for _, d in pairs(decl) do
		local cat = NT.cat_of(d)
		n = n + 1
		kinds = kinds + (has[cat] and 0 or 1)
		has[cat] = true
	end
	local sel_own = c.type == "kit/game_rules" and M.own_selected and
			M.own_selected(e.id) or nil
	local own = sel_own ~= S.cat_released and sel_own or nil
	local keep, cur = nil, not own and (has[S.param_cat] and S.param_cat or
			S.param_cat ~= "all" and has.main and "main") or nil
	local chips, held = {}, {}
	for k in pairs(E.pending[e.id .. "/" .. ci] or {}) do
		if decl[k] then
			held[NT.cat_of(decl[k])] = " *"
		end
	end
	if own or (n >= NT.CAT_ROW_MIN and kinds >= 2) then
		local r = row(w)
		if own then
			button(r, NT.OWN_NAMES[own] or own, function() end, true)
			chips[1] = "[" .. own .. "]"
			keep = NT.own_keep(own)
		end
		button(r, "All", function() NT.cat_pick("all", sel_own) end,
				not own and not cur)
		chips[#chips + 1] = "All"
		for _, k in ipairs(NT.CATS) do
			if has[k[1]] then
				local name = k[2] .. (held[k[1]] or "")
				button(r, name, function() NT.cat_pick(k[1], sel_own) end,
						not own and cur == k[1])
				chips[#chips + 1] = name
			end
		end
		if cur then
			keep = function(_, d)
				return NT.cat_of(d) == cur
			end
		end
	end
	-- Said as it changes: the chips and what they show
	local shown = {}
	for k, d in pairs(decl) do
		if not keep or keep(k, d) then
			shown[#shown + 1] = k
		end
	end
	table.sort(shown)
	local line = e.id .. "/" .. ci .. " " .. c.type .. ": " .. (#chips > 0 and
			"chips " .. table.concat(chips, " ") .. ", showing " ..
			(own and own .. "_*" or cur or "all") or "no chips") .. ", " .. #shown ..
			" of " .. n .. ": " .. table.concat(shown, " ")
	S.cat_log = S.cat_log or {}
	if S.cat_log[ci] ~= line then
		S.cat_log[ci] = line
		log:info("kit editor: parameters " .. line)
	end
	return keep
end

-- [KIT_PARAM_CATEGORIES] A click on a HUD element: the HUD chip, Kit's own
-- narrowed to its parameters, its panel open in the HUD view
function M.hud_picked()
	S.param_cat, S.cat_released, S.hud_panel_off, S.cat_top = "hud", nil, nil, true
	inspector_window()
	NT.hud_panel(true)
end

-- A position parameter's text as three numbers, nil when it is not
function NT.position_of(v)
	local x, y, z = tostring(v):match(
			"^%s*(%-?[%d.]+)[%s,]+(%-?[%d.]+)[%s,]+(%-?[%d.]+)%s*$")
	return x and {tonumber(x), tonumber(y), tonumber(z)}
end

-- A points param's text (a point a line) as its list
function NT.points_of(s)
	local pts = {}
	for line in tostring(s):gmatch("[^\n]+") do
		local p = {}
		for x in line:gmatch("%S+") do
			p[#p + 1] = tonumber(x)
		end
		if #p > 0 then
			pts[#pts + 1] = p
		end
	end
	return pts
end

-- What Apply does: e's component ci's pending values sent and dropped.
-- Returns the client's own refusal (a position not three numbers), if any
function NT.apply_params(e, ci, decl)
	local key, bad = e.id .. "/" .. ci, nil
	for k, v in pairs(E.pending[key] or {}) do
		if decl[k] and decl[k].type == "position" then
			v = NT.position_of(v)
		elseif decl[k] and decl[k].type == "points" and type(v) == "string" then
			v = NT.points_of(v)
		end
		if v == nil then
			bad = k .. ": needs three numbers"
			E.status = bad
		else
			send({op = "set", id = e.id, comp = ci - 1, param = k, value = v})
		end
	end
	E.pending[key] = nil
	return bad
end

-- [MUSIC_SYNTH] A song parameter (kit/music's) k of e's component (its
-- pending values' key): its text in a field of many lines, read by jam as
-- it is typed (the first error by its line under it), Play/Stop a preview
-- through jam as the players hear it (the music volume), and the song's
-- moods to hear it in. Apply sends it with the rest; mark() marks Apply.
-- [JAM_EDITOR] Edit... opens the music editor on it (jam's music_edit.lua, NT.mu)
function NT.song_section(w, e, key, k, values, mark)
	local jam = require("buildat/extension/jam")
	local status
	local function check(s)
		local song, err = jam.song(s)
		local info = song and song:info()
		local line = s == "" and "No song" or song and string.format(
				"%s: %g bpm, %d tracks, moods: %s", info.title, info.tempo,
				#info.tracks, #info.moods > 0 and table.concat(info.moods, ", ")
				or "none") or "Error: " .. tostring(err)
		if status then
			status:SetText(line)
			status:SetColor(song and DIM or WARN)
		end
		if line .. #s ~= NT.song_said then
			NT.song_said = line .. #s
			log:info("kit editor: song " .. k .. ": " .. line .. " (" .. #s .. " bytes)")
		end
		return song
	end
	local now = tostring(values[k] or "")
	label(row(w), k)
	local fr = row(w)
	local f = edit(fr, now, function(s)
		E.pending[key] = E.pending[key] or {}
		E.pending[key][k] = s
		now = s
		mark()
		check(s)
	end)
	f:SetName("song " .. k)
	f.multiLine = true
	f.textSelectable = true
	f.textCopyable = true
	f.maxLength = 65536
	f:SetFixedHeight(220)
	f.cursorPosition = 0
	NT.text_bar(fr, f, "song")
	NT.long_entry(f, NT.entity_label(e) .. " · " .. k, 65536, function(s)
		E.pending[key] = E.pending[key] or {}
		E.pending[key][k] = s
		inspector_window()
	end)
	status = text(w, "", DIM)
	local song = check(now)
	local pr = row(w)
	local b = button(pr, NT.song_player and "Stop" or "Play", function()
		if NT.song_player then
			NT.song_player:stop()
			NT.song_player = nil
			log:info("kit editor: song preview stopped")
		else
			local s = check(now)
			NT.song_player = s and jam.play(s)
			if NT.song_player and NT.song_mood then
				NT.song_player:mood(NT.song_mood, true)
			end
			log:info("kit editor: song preview " .. (NT.song_player and
					"of " .. s:info().title .. ", mood " .. (NT.song_mood or
					"all") or "not played"))
		end
		inspector_window()
	end)
	b:SetName("song play")
	button(pr, "Edit...", function()
		if NT.song_player then
			NT.song_player:stop()
			NT.song_player = nil
		end
		NT.mu.open({text = now, title = "entity " .. e.id, on_text = function(s)
			E.pending[key] = E.pending[key] or {}
			E.pending[key][k] = s
			now = s
		end, apply = function(s)
			send({op = "set", id = e.id, comp = tonumber(key:match("/(%d+)$")) - 1,
				param = k, value = s})
			if E.pending[key] then
				E.pending[key][k] = nil
			end
		end, on_close = function() inspector_window() end})
	end):SetName("song edit")
	local moods = {"all"}
	for _, m in ipairs(song and song:info().moods or {}) do
		moods[#moods + 1] = m
	end
	for _, m in ipairs(moods) do
		local mb, mt = button(pr, m, function()
			NT.song_mood = m
			local ok = NT.song_player and NT.song_player:mood(m)
			log:info("kit editor: song preview mood " .. m ..
					(ok and "" or ok == false and ": not in the song" or ", not playing"))
			inspector_window()
		end)
		mb:SetName("song mood " .. m)
		if m == (NT.song_mood or "all") then
			mt:SetColor(magic.Color(ui_utils.rgb("focus")))
		end
	end
end

-- [KIT_LIGHTING_SCENE] What an environment's lighting inherit is on the
-- entity e: the environment's above it that says other (kit.cpp's
-- env_lighting), inherit on the root's fast_physical, none there cartoon
-- [KIT_ENV_INHERIT] The environments above the entity e's scene: each
-- scene's over it, the root's last, {c (nil: none there), name, root}
local function env_chain(e)
	local by, env = {}, {}
	for _, x in ipairs(all_entities()) do
		by[x.id] = x
		for _, c in ipairs(x.pos == nil and x.kind == nil and
				x.components or {}) do
			if c.type == "kit/environment" and not c.disabled then
				env[x.parent or 1] = env[x.parent or 1] or c
			end
		end
	end
	local out, h = {}, e.parent or 1
	for _ = 1, 64 do
		if h == 1 then
			break
		end
		h = by[h] and by[h].parent or 1
		if h == 1 or by[h] and by[h].kind == "scene" then
			out[#out + 1] = {c = env[h], root = h == 1,
				name = h ~= 1 and by[h].name or "root"}
		end
	end
	return out
end
-- Whether an environment's parameter k is its own: the root's all, a
-- scene's those set on it (module.h's env_own)
local function env_own(c, k, root)
	if root then
		return true
	end
	for _, o in ipairs(c.overrides or {}) do
		if o == k then
			return true
		end
	end
	return false
end
-- A scene's environment's parameter k from above: its value and whose it
-- is (nil, nil: no environment above sets it, the default)
local function env_above(e, k)
	for _, a in ipairs(env_chain(e)) do
		if a.c and env_own(a.c, k, a.root) then
			return (a.c.params or {})[k], a.name
		end
	end
end

local function inherited_lighting(e)
	for _, a in ipairs(env_chain(e)) do
		local c = a.c
		local l = c and env_own(c, "lighting", a.root) and
				(c.params or {}).lighting or "inherit"
		if a.root then
			return not c and "cartoon" or l == "inherit" and
					"fast_physical" or l
		elseif l ~= "inherit" then
			return l
		end
	end
	return "fast_physical"
end

-- [KIT_PARAM_CATEGORIES] A component's parameters, keep(name, decl) saying which
-- (all without one), with Apply. Pending values and Apply cover every parameter
-- of it, shown or not: the inspector's and the HUD view's panel's share them
function NT.params_form(w, e, ci, c, t, keep)
	local names, decl = {}, t.params or {}
	for k in pairs(decl) do
		if not keep or keep(k, decl[k]) then
				names[#names + 1] = k
			end
	end
	table.sort(names)
	local fields, values = {}, {}
	local key = e.id .. "/" .. ci
	for k, v in pairs(c.params or {}) do
		values[k] = v
	end
	-- [KIT_ENV_INHERIT] a scene's environment: a parameter not set on it
	-- shown with the value it has from above, "(root's)"; edited, its own
	local env_scene = c.type == "kit/environment" and e.pos == nil and
			e.kind == nil and (e.parent or 1) ~= 1
	local from = {}
	for k in pairs(env_scene and decl or {}) do
		if not env_own(c, k) then
			local v, whose = env_above(e, k)
			if v == nil then
				v = decl[k].default
			end
			values[k], from[k] = v, whose or "default"
		end
	end
	-- What is picked and not applied yet stays picked: the inspector is
	-- drawn again on the state's packets (user, 2026-10-31: the camera
	-- dropdown went back to first_person at once)
	for k, v in pairs(E.pending[key] or {}) do
		values[k] = v
	end
	local patterns, points, songs = {}, {}, {}
	for _, k in ipairs(names) do
		-- [KIT_VOXEL_STATES] A pattern of voxels is no text to type:
		-- its buttons below
		if decl[k].type == "voxels" then
			patterns[#patterns + 1] = k
		elseif decl[k].type == "song" then
			-- [MUSIC_SYNTH] its own section above Apply
			songs[#songs + 1] = k
		elseif decl[k].type == "points" then
			-- ([KIT_PLANE] stage 3: kit/polygon's, edited in the Front view;
			-- [KIT_POLYGON_ROW] its row below)
			points[#points + 1] = k
		else
			local f = field(k, decl[k], values)
			if from[k] then
				f.label = k .. " (" .. (from[k] == "default" and "default" or
						from[k] .. "'s") .. ")"
			end
			if k == "lighting" and c.type == "kit/environment" then
				local l = inherited_lighting(e)
				for _, ch in ipairs(f.choices or {}) do
					if ch[2] == "inherit" then
						ch[1] = "inherit (" .. l .. ")"
					end
				end
			end
			-- [KIT_SIDE_SCENERY] (8) under a parallax layer nothing is met
			-- (kit_play.cpp's under_parallax()): its collision says so
			if k == "collision" and (NT.parallax_note(e) or ""):find("^Under") then
				f.label = "collision (none: under a parallax layer)"
				if NT.col_said ~= e.id then
					NT.col_said = e.id
					log:info("kit editor: " .. e.id .. ": " .. f.label)
				end
			end
			fields[#fields + 1] = f
		end
	end
	if #fields > 0 then
		-- [KIT_APPLY_AMBER] Apply's label amber ([MENU_BRAND]'s main)
		-- while an edit waits for it (user, 2026-11-02)
		local apply_text
		local function mark()
			if apply_text then
				apply_text:SetColor(next(E.pending[key] or {}) and
						magic.Color(ui_utils.rgb("main")) or
						magic.Color(ui_utils.rgb("text")))
			end
		end
		-- [KIT_PHONE_EDITING] The touch mode's: choices as a list and number
		-- steppers, each field reached by the field entry mode (field_entry.lua)
		-- [KIT_PARAM_ABOUT] A parameter's about.params line: the tip of its row
		-- (a pointer's rest), and of its name (a finger's tap or hold)
		local wd = NT.sh.on() and NT.fe.widgets(e, ci, c, decl, fields, WIDGETS) or
				WIDGETS
		-- (the window's key in W: the inspector's while build_inspector draws
		-- it; the sandbox shows no parent to find it by. simplified: none in
		-- the HUD view's panel)
		local win = NT.tip_win
		local at, tipped = 0, {}
		for k, f in pairs(wd) do
			tipped[k] = f
		end
		tipped.label = function(r, s, width)
			at = at + 1
			local l = wd.label(r, s, width)
			local k = fields[at] and fields[at].name
			if win and k then
				NT.sg.tip(r, "param " .. key .. " " .. k,
						NT.sg.about_of(t, "params", k), win, l)
			end
			return l
		end
		ui_utils.settings_form(w, fields, values, function(k, v)
			E.pending[key] = E.pending[key] or {}
			-- (typed back to the stored value: no edit left for Apply or
			-- for leaving the inspector to ask of. A scene's inherited one
			-- stays: Apply makes it its own)
			local was = (c.params or {})[k]
			if was == nil then
				was = decl[k].default
			end
			if not from[k] and type(v) ~= "table" and type(was) ~= "table" and
					tostring(v) == tostring(was) then
				E.pending[key][k] = nil
			else
				E.pending[key][k] = v
			end
			log:info("kit editor: " .. key .. " " .. k .. " = " .. tostring(v))
			mark()
		end, tipped)
		-- [KIT_WAVE_PIVOT_CENTER] a parameter's `button = "center"`: the object's
		-- centre set again (the server's, one edit)
		for _, k in ipairs(names) do
			if decl[k].button == "center" then
				button(w, "Center " .. k, function()
					log:info("kit editor: " .. key .. " " .. k .. " centred")
					if E.pending[key] then
						E.pending[key][k] = nil
					end
					send({op = "set", id = e.id, comp = ci - 1, param = k, center = true})
				end)
			end
		end
		-- [KIT_ITEMS_TAB] a list of items: one added from the Items
		-- tab's list (a count typed after it)
		-- [KIT_MAP_ROTATION] a list of scenes the same way
		for _, k in ipairs(names) do
			local list = decl[k].choices_from == "item_list" and IT.choices()
			if decl[k].choices_from == "scene_list" then
				-- ([KIT_SCENE_PACKAGES] "*": the listed ones)
				list = {{"none", ""}, {"every listed scene", "*"}}
				for _, sn in ipairs(E.state and E.state.scenes or {}) do
					list[#list + 1] = {sn, sn}
				end
			end
			if list then
				ui_utils.dropdown(row(w), list, "", function(x)
					local cur = tostring(values[k] or decl[k].default or "")
					if x == "" then
						return
					end
					E.pending[key] = E.pending[key] or {}
					E.pending[key][k] = cur:match("%S") and cur .. ", " ..
							x or x
					log:info("kit editor: " .. key .. " " .. k .. " = " ..
							E.pending[key][k])
					inspector_window()
				end, {label = "Add to " .. k, fill = true})
			end
		end
		for _, k in ipairs(songs) do
			NT.song_section(w, e, key, k, values, mark)
		end
		local apply_b
		apply_b, apply_text = button(w, "Apply", function()
			NT.sh.let_go("Apply")
			NT.apply_params(e, ci, decl)
			refresh()
		end)
		-- [KIT_PHONE_EDITING] what fit_inspector keeps above the keyboard
		apply_b:SetName("kit apply")
		mark()
		NT.pf.overrides(w, e, ci)
		-- [KIT_ENV_INHERIT] each one set on it, and back to the one above's
		for _, k in ipairs(env_scene and c.overrides or {}) do
			local r = row(w)
			label(r, k .. ": this scene's")
			button(r, "Inherit " .. k, function()
				if E.pending[key] then
					E.pending[key][k] = nil
				end
				send({op = "set", id = e.id, comp = ci - 1, param = k,
					inherit = true})
				log:info("kit editor: " .. key .. " " .. k .. " inherited")
			end)
		end
	end
	-- [KIT_VOXEL_STATES] Each pattern: Capture (the box as it is now),
	-- Show (written into the world, an edit undone as one) and Fill (all
	-- of the box one voxel: the one picked here, the one in hand first)
	if #patterns > 0 then
		E.fill = E.fill or {}
		local names = {{"air", "air"}}
		for _, n in ipairs(voxel_names()) do
			names[#names + 1] = n
		end
		E.fill[key] = E.fill[key] or S.voxel or "air"
		ui_utils.dropdown(row(w), names, E.fill[key], function(name)
			E.fill[key] = name
			log:info("kit editor: " .. key .. " fill with " .. name)
		end, {label = "Fill with", fill = true})
	end
	for _, k in ipairs(patterns) do
		local r, v = row(w), values[k]
		local cells = type(v) == "string" and v:match("^(%d+ %d+ %d+);")
		label(r, k:upper() .. (cells and "" or " (empty)"))
		for _, a in ipairs({{"Capture", "capture"}, {"Show", "show"},
				{"Fill", "fill"}}) do
			button(r, a[1] .. " " .. k:upper(), function()
				send({op = "pattern", id = e.id, comp = ci - 1, param = k,
					action = a[2], voxel = a[2] == "fill" and E.fill[key] or
					nil})
				log:info("kit editor: " .. a[2] .. " " .. e.id .. " " .. k)
			end)
		end
	end
	-- [KIT_POLYGON_ROW] Points: how many, and the Front view round them, where
	-- they are edited (polygon_edit.lua): a side game's 2D view; [KIT_TOP_DOWN] (4)
	-- one lying flat in another game's plan.
	-- simplified: no point editing of a standing one in other games (their 2D is
	-- the plan)
	for _, k in ipairs(points) do
		-- (the params' own: a typed list not set yet is pending's text)
		local r, v = row(w), (c.params or {})[k] or decl[k].default
		label(r, k:upper() .. ": " .. (type(v) == "table" and #v or 0))
		if M.side_game() or e.pos and (decl[k].level or
				NT.pg.flat(NT.drawn_turn(e))) then
			button(r, "Edit in 2D view", function()
				NT.pg.show(e)
			end)
		end
		-- [KIT_GENERATORS] (4z37f) a point's further values (a corner's
		-- radius) typed: a point a line, its numbers in the order named
		if type(decl[k].values) == "table" and type(v) == "table" then
			local cols = {"x", decl[k].level and "z" or "y"}
			for _, d in ipairs(decl[k].values) do
				cols[#cols + 1] = tostring(d.name)
			end
			text(w, table.concat(cols, " ") .. ", one point per line", DIM)
			local lines = {}
			for _, p in ipairs(v) do
				local ns = {}
				for i, x in ipairs(p) do
					ns[i] = string.format("%g", x)
				end
				lines[#lines + 1] = table.concat(ns, " ")
			end
			-- (4z37h) typed and not set: pending, as a field's, which leaving
			-- the inspector asks of (M.ask_unapplied)
			local was = table.concat(lines, "\n")
			local now = type(values[k]) == "string" and values[k] or was
			local fr = row(w)
			local function typed(s)
				now = s
				E.pending[key] = E.pending[key] or {}
				E.pending[key][k] = s ~= was and s or nil
			end
			local f = edit(fr, now, typed)
			f:SetName("points " .. k)
			f.multiLine = true
			f.textSelectable = true
			f.textCopyable = true
			f.maxLength = 8192
			f:SetFixedHeight(160)
			f.cursorPosition = 0
			NT.text_bar(fr, f, "points " .. k)
			NT.long_entry(f, NT.entity_label(e) .. " · " .. k, 8192, function(s)
				typed(s)
				inspector_window()
			end)
			button(w, "Set " .. k, function()
				local pts = NT.points_of(now)
				if E.pending[key] then
					E.pending[key][k] = nil
				end
				log:info("kit editor: " .. key .. " " .. k .. " set, " .. #pts ..
						" points")
				send({op = "set", id = e.id, comp = ci - 1, param = k, value = pts})
			end):SetName("set points " .. k)
		end
	end
	-- [KIT_GENERATORS] (4z37f) a generator's Run and its last run
	local g = NT.generator(e.id)
	if g and g.comp == ci - 1 then
		local gr = row(w)
		button(gr, "Run", function()
			log:info("kit editor: run generator " .. e.id)
			send({op = "build", id = e.id, comp = ci - 1})
		end):SetName("run generator " .. e.id)
		label(gr, NT.gen_line(g))
	end
return names
end

-- [KIT_GENERATORS] (4z37f) The edit state's generator of an entity (nil: none)
function NT.generator(id)
	for _, g in ipairs(E.state and E.state.generators or {}) do
		if g.id == id then
			return g
		end
	end
end

-- Its last run in a line
function NT.gen_line(g)
	local l = g.last
	if not l then
		return g.children .. " children, not run here yet"
	end
	return l.ok and string.format("%d children (%d kept, %d gone), %d ms, %s%s",
			l.children, l.kept or 0, l.gone or 0, l.ms or 0, l.by or "",
			l.live and ", live" or "") or "refused: " .. tostring(l.why)
end

-- [KIT_GOALS] What the links say of the goals (kit/goal; of every scene):
-- {warned = {id = {lines}}, list = {"<goal>: <line>"...}, final = {id = true},
-- reachable = {id = "<line>"}}, worked out once a state. An edge is a link into
-- a goal's activate or into anything else, whatever its output or input: a path
-- of links, not that it can happen.
-- simplified: "nothing activates" looks at one goal's links alone: a closed
-- loop of goals no way in leads to is not warned of; only a named final goal's
-- walk sees that. c:send from a script counts for nothing (a false warning)
local function goal_of(e)
	for _, c in ipairs(e.components or {}) do
		if c.type == "kit/goal" then
			return c
		end
	end
end
-- Each id's depth from `from` along `next_` ({id = {id...}})
local function walk(next_, from)
	local depth, queue = {[from] = 0}, {from}
	for _, id in ipairs(queue) do
		for _, to in ipairs(next_[id] or {}) do
			if not depth[to] then
				depth[to] = depth[id] + 1
				queue[#queue + 1] = to
			end
		end
	end
	return depth
end
function NT.goal_check()
	if NT.goal_checked and NT.goal_checked.state == E.state then
		return NT.goal_checked
	end
	local r = {state = E.state, warned = {}, list = {}, final = {}, reachable = {}}
	NT.goal_checked = r
	local by, into, from_, activated = {}, {}, {}, {}
	local all = all_entities()
	for _, e in ipairs(all) do
		by[e.id] = e
	end
	for _, e in ipairs(all) do
		for _, c in ipairs(e.components or {}) do
			for _, l in ipairs(c.links or {}) do
				local to = by[l.to]
				local is_goal = to and goal_of(to)
				if to and l.to ~= e.id and (not is_goal or l.input == "activate") then
					from_[e.id] = from_[e.id] or {}
					table.insert(from_[e.id], l.to)
					into[l.to] = into[l.to] or {}
					table.insert(into[l.to], e.id)
				end
				if is_goal and l.input == "activate" and l.to ~= e.id then
					activated[l.to] = true
				end
			end
		end
	end
	local function warn(e, line)
		r.warned[e.id] = r.warned[e.id] or {}
		table.insert(r.warned[e.id], line)
		r.list[#r.list + 1] = NT.entity_label(e) .. ": " .. line
	end
	-- The deepest goal in a walk, the lowest id of those
	local function deepest(depth)
		local best
		for _, e in ipairs(all) do
			local d = depth[e.id]
			if d and goal_of(e) and (not best or d > depth[best.id]) then
				best = e
			end
		end
		return best
	end
	for _, e in ipairs(all) do
		local c = goal_of(e)
		local p = c and c.params or {}
		if c and not activated[e.id] and p.autostart ~= true then
			warn(e, "nothing activates it: no link into its activate, and autostart is off")
		end
		if c and p.kind == "use" and not by[tonumber(p.target) or 0] then
			warn(e, "a use goal with no object to use (target)")
		end
		-- [KIT_GUIDE_BOTS_2]
		if c and p.kind == "place_item" and (p.pick or "entity") == "entity" and
				not by[tonumber(p.target) or 0] then
			warn(e, "a place_item goal with nowhere to put it (target or pick)")
		end
		-- [KIT_GOAL_PRIORITIES]
		if c and p.kind == "attack" and (p.pick or "entity") == "entity" and
				not by[tonumber(p.target) or 0] then
			warn(e, "an attack goal with no one to attack (target or pick)")
		end
		-- [KIT_GUIDE_BOTS] a bot stuck on it
		if c and p.kind == "signal" and p.audience ~= "players" and
				not by[tonumber(p.via) or 0] then
			warn(e, "a signal goal with nothing for bots to use (via)")
		end
		local fin = tonumber(p.validate_reachable) or 0
		if c and fin ~= 0 then
			local fe = by[fin]
			if not (fe and goal_of(fe)) then
				warn(e, "validate_reachable names no goal")
			else
				r.final[fin] = true
				local depth = walk(from_, e.id)
				if depth[fin] then
					r.reachable[e.id] = "Links lead from here to " ..
							NT.entity_label(fe)
				else
					warn(e, "no chain of links reaches " .. NT.entity_label(fe) ..
							": last reached " .. NT.entity_label(deepest(depth)) ..
							", first cut off " ..
							NT.entity_label(deepest(walk(into, fin))))
				end
			end
		end
	end
	local said = table.concat(r.list, "\n")
	if NT.goal_said ~= said then
		NT.goal_said = said
		log:info("kit editor: goal warnings: " .. #r.list)
		for _, line in ipairs(r.list) do
			log:info("kit editor: goal warning: " .. line)
		end
	end
	return r
end

-- [KIT_GOALS] Publish: the goals' warnings listed first, go() when answered
-- (not a refusal: the builder decides). simplified: a draft's Publish and
-- Publish my prefabs...; the launcher's publishing of a whole app sees no
-- composition
-- A warning in lines of about 52 bytes: a long one otherwise sets the width of
-- the whole inspector
function NT.warn_text(w, line, col)
	local cur = ""
	for word in line:gmatch("%S+") do
		if cur ~= "" and #cur + #word > 52 then
			text(w, cur, col or WARN)
			cur = word
		else
			cur = cur == "" and word or cur .. " " .. word
		end
	end
	text(w, cur, col or WARN)
end

function NT.publish_checked(what, go)
	local list = NT.goal_check().list
	log:info("kit editor: publish " .. what .. ": " .. #list .. " goal warnings")
	if #list == 0 then
		return go()
	end
	NT.publish_ask("Publish " .. what .. "? " .. #list .. " goal warnings:",
			list, "with goal warnings", go)
end
-- title and the lines under it, go() if published anyway (how: the log's)
function NT.publish_ask(title, list, how, go)
	if W.goal_dialog then
		W.goal_dialog:Remove()
	end
	local d = window(magic.HA_CENTER, magic.VA_CENTER, 0, 0)
	W.goal_dialog = d
	d.priority = 10
	text(d, title)
	for _, line in ipairs(list) do
		log:info("kit editor: at publish: " .. line)
		NT.warn_text(d, line)
	end
	local function close()
		d:Remove()
		W.goal_dialog = nil
	end
	local r = row(d)
	button(r, "Publish anyway", function()
		close()
		log:info("kit editor: published " .. how)
		go()
	end)
	button(r, "Cancel", function()
		close()
		log:info("kit editor: publish cancelled")
	end)
end

-- [KIT_DRAFT_TYPES] A draft's Publish not done: custom types it changed were
-- changed in the game meanwhile (["local/x (changed by bob)"...])
buildat.sub_packet("kit:publish_clash", function(data)
	local list = network.parse_json(data)
	NT.publish_ask("Changed in the game too since your draft changed it:",
			type(list) == "table" and list or {}, "over the game's types", function()
		send({op = "publish", anyway = true})
	end)
end)

-- ---- [KIT_SYMMETRY] stage 3, the editor's view of kit/symmetry (the server's
-- state.symmetry: kit.cpp's sym_state)

-- A kit/symmetry's copy: its built ({by, source, slice}), or nil
function NT.sym_copy(e)
	local b = type(e) == "table" and e.built
	if type(b) ~= "table" or type(b.slice) ~= "number" then
		return nil
	end
	local g = find(b.by)
	for _, c in ipairs(g and g.components or {}) do
		if c.type == "kit/symmetry" then
			return b
		end
	end
end

-- The state of the kit/symmetry `id` in this scene, or nil
function NT.sym_state(id)
	for _, s in ipairs(E.state and E.state.symmetry or {}) do
		if s.id == id then
			return s
		end
	end
end

-- A convex polygon {{x, z}...} cut to its part where a x + b z >= 0
function NT.sym_clip(poly, a, b)
	local out = {}
	for i = 1, #poly do
		local p, q = poly[i], poly[i % #poly + 1]
		local dp, dq = a * p[1] + b * p[2], a * q[1] + b * q[2]
		if dp >= 0 then
			out[#out + 1] = p
		end
		if (dp >= 0) ~= (dq >= 0) then
			local t = dp / (dp - dq)
			out[#out + 1] = {p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t}
		end
	end
	return out
end

-- Its seams (the lines a x + b z = 0 across the map) and each slice's polygon,
-- [1] the authored one: the map's rectangle (cells' edges) cut by the authored
-- slice's half-planes, those turned by each slice's map for the others
function NT.sym_shapes(st)
	local x0, z0 = st.x0 - 0.5, st.z0 - 0.5
	local x1, z1 = x0 + st.width, z0 + st.depth
	local rect = {{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}}
	local seams, slices = {}, {}
	for _, pl in ipairs(st.planes or {}) do
		-- Along (-b, a) from the origin, within the rectangle
		local d = {-pl[2], pl[1]}
		local lo, hi = -math.huge, math.huge
		for k, range in ipairs({{x0, x1}, {z0, z1}}) do
			if d[k] ~= 0 then
				local ta, tb = range[1] / d[k], range[2] / d[k]
				lo, hi = math.max(lo, math.min(ta, tb)), math.min(hi, math.max(ta, tb))
			end
		end
		if lo < hi then
			seams[#seams + 1] = {{d[1] * lo, d[2] * lo}, {d[1] * hi, d[2] * hi}}
		end
	end
	for i, m in ipairs(st.maps or {}) do
		local poly = rect
		for _, pl in ipairs(st.planes or {}) do
			-- The normal's image: x' = a x + b z, z' = c x + d z
			poly = NT.sym_clip(poly, m[1] * pl[1] + m[2] * pl[2],
					m[3] * pl[1] + m[4] * pl[2])
		end
		slices[i] = poly
	end
	return seams, slices
end

-- In edit mode: the seams, and a shade over the slices not to be edited (drawn
-- over everything, at the kit/symmetry's ground)
function NT.sym_draw(dbg)
	for _, st in ipairs(E.state and E.state.symmetry or {}) do
		local se = find(st.id)
		if st.on and st.planes and se and se.pos then
			local y = se.pos[2] - 0.45
			local seams, slices = NT.sym_shapes(st)
			local V = magic.Vector3
			-- (three lines a tenth of a cell apart: one is lost in the plan)
			local seam = magic.Color(1, 0.9, 0.4)
			for _, s in ipairs(seams) do
				local dx, dz = s[2][1] - s[1][1], s[2][2] - s[1][2]
				local l = math.sqrt(dx * dx + dz * dz)
				for o = -0.1, 0.11, 0.1 do
					local ox, oz = -dz / l * o, dx / l * o
					dbg:AddLine(V(s[1][1] + ox, y, s[1][2] + oz),
							V(s[2][1] + ox, y, s[2][2] + oz), seam, false)
				end
			end
			local shade = magic.Color(0.55, 0.2, 0.6, 0.28)
			for i = 2, #slices do
				local p = slices[i]
				for k = 2, #p - 1 do
					dbg:AddTriangle(V(p[1][1], y, p[1][2]), V(p[k][1], y, p[k][2]),
							V(p[k + 1][1], y, p[k + 1][2]), shade, false)
				end
			end
			local said = st.id .. " " .. #seams .. " seams, " .. (#slices - 1) ..
					" shaded"
			if NT.sym_drawn ~= said then
				NT.sym_drawn = said
				log:info("kit editor: symmetry " .. said)
			end
		end
	end
end

-- A copy's inspector: what it is a copy of and the way to it
function NT.sym_copy_section(w, e, b)
	local src = find(b.source)
	text(w, "Copy of " .. (src and NT.entity_label(src) or tostring(b.source)) ..
			", slice " .. b.slice .. ": only its parameters can be changed", DIM)
	button(w, "Go to source " .. b.source, function()
		local from = drawn_at(e)
		local fx, fy, fz = from.x, from.y, from.z
		log:info("kit editor: to copy " .. e.id .. "'s source " .. b.source)
		M.select(b.source)
		-- The view moved by what lies between them
		local s = src and drawn_at(src)
		if s then
			local dx, dy, dz = s.x - fx, s.y - fy, s.z - fz
			S.cx, S.cz = S.cx + dx, S.cz + dz
			if S.pos then
				S.pos = {x = S.pos.x + dx, y = S.pos.y + dy, z = S.pos.z + dz}
			end
		end
	end)
end

-- A kit/symmetry's inspector: why it copies nothing, every override on its
-- copies, the parity warnings
function NT.sym_section(w, e)
	local st = NT.sym_state(e.id)
	if not st then
		return
	end
	if st.why then
		NT.warn_text(w, "It copies nothing: " .. st.why)
	end
	if not st.on or st.why then
		return
	end
	local lines = {}
	for _, x in ipairs(entities()) do
		local b = NT.sym_copy(x)
		for _, c in ipairs(b and b.by == e.id and x.components or {}) do
			for _, k in ipairs(c.overrides or {}) do
				local v = (c.params or {})[k]
				lines[#lines + 1] = {id = x.id, text = "Copy " .. x.id .. " of " ..
						b.source .. " (slice " .. b.slice .. "): " .. k .. " = " ..
						(type(v) == "table" and table.concat(v, ", ") or tostring(v))}
			end
		end
	end
	table.sort(lines, function(a, b) return a.text < b.text end)
	local ov = #lines == 1 and "1 override" or #lines .. " overrides"
	text(w, #lines == 0 and "No overrides: each copy matches its source" or
			ov .. ":", DIM)
	for _, l in ipairs(lines) do
		local r = row(w)
		label(r, l.text)
		button(r, "Select " .. l.id, function()
			M.select(l.id)
		end)
	end
	if (st.parity or "") ~= "" then
		NT.warn_text(w, "Parity: " .. st.parity)
	end
	local said = ov .. "; parity: " .. (st.parity ~= "" and
			st.parity or "none")
	for _, l in ipairs(lines) do
		said = said .. "\n  " .. l.text
	end
	if NT.sym_said ~= said then
		NT.sym_said = said
		log:info("kit editor: symmetry " .. e.id .. ": " .. said)
	end
end

-- [KIT_ROOT_EDIT] Where e may go of the app root: "root" (onto it, from
-- its scene) or 0 (into the scene edited, from the root); nil neither.
-- The root's have no position: a type with none (a lobby, a panel and
-- what is in it) or a root type, no World
function NT.root_move(e)
	local c1 = e.components and e.components[1]
	if e.pos or e.kind or not c1 then
		return nil
	end
	local t = type_of(c1.type)
	if not t.no_position and not t.root then
		return nil
	end
	for _, c in ipairs(e.components) do
		if type_of(c.type).world then
			return nil
		end
	end
	return scene_name(e) and "root" or 0
end

function NT.root_move_label(rm)
	return rm == 0 and "Into this scene" or "Onto the app root"
end

function NT.to_root(e, rm)
	log:info("kit editor: " .. (rm == 0 and "into the scene " or
			"onto the app root ") .. e.id)
	send({op = "parent", id = e.id, parent = rm})
end

-- [KIT_PHONE_EDITING] The touch mode's inspector's rare buttons as one
-- dropdown: Switch parent (Un-parent), Place under this, each component's
-- Restart (the sweep of 2026-11-12). parented: whether it may have a
-- parent, pe the one it has, under: whether it may take placings, rm
-- NT.root_move's
function NT.actions(w, e, parented, pe, under, rm)
	local c, fns = {{"Actions...", 0}}, {}
	local function add(label, fn)
		fns[#fns + 1] = fn
		c[#c + 1] = {label, #fns}
	end
	if rm then
		add(NT.root_move_label(rm), function()
			NT.to_root(e, rm)
		end)
	end
	if parented then
		local armed = S.reparent == e.id
		add(armed and "Switch parent: Cancel" or "Switch parent", function()
			NT.arm_parent(not armed and e.id or nil)
		end)
	end
	if pe then
		add("Un-parent", function()
			log:info("kit editor: un-parent " .. e.id)
			send({op = "parent", id = e.id, parent = 0})
		end)
	end
	if under then
		local on = S.under == e.id
		add(on and "Stop placing under this" or "Place under this", function()
			S.under = not on and e.id or nil
			log:info("kit editor: placing under " .. tostring(S.under or "the scene"))
			refresh()
		end)
	end
	for ci, cc in ipairs(E.running and e.components or {}) do
		add("Restart " .. cc.type, function()
			send({op = "restart", id = e.id, comp = ci - 1})
		end)
	end
	if #fns == 0 then
		return
	end
	local d
	d = ui_utils.dropdown(row(w), c, 0, function(i)
		ui_utils.dropdown_set(d, 0)
		if fns[i] then
			fns[i]()
		end
	end, {name = "inspector actions", fill = true})
end

-- [KIT_AGENT_VISUALS] An entity's comments, the builders' notes on it (the
-- server sends them to editors alone): "Comments" beside the name (the rows
-- under it where they were), its text cyan when there are some, shows the
-- field under the name (hidden at first, the choice kept from entity to
-- entity). What is typed is a draft kept by the entity's id until
-- the state has it; Save (amber while it differs) or Ctrl+Enter sends it,
-- one undo. Enter breaks the line. The touch mode types it in the field
-- entry mode, its Apply the Save. The field a fixed height whose text
-- scrolls by the wheel, a finger, the caret and ([KIT_AGENT_FEEDBACK_1117])
-- a scroll bar beside it (NT.text_bar).
local MAX_COMMENTS = 4096

-- [KIT_AGENT_FEEDBACK_1117] A scroll bar right of the multi-line field f,
-- in its row r (ui_utils.text_bar; a client before 0.8.48 has none, and
-- this plain one)
function NT.text_bar(r, f, name)
	local width = NT.sh.on() and NT.sh.TOUCH or 16
	if ui_utils.text_bar then
		return ui_utils.text_bar(r, f, name, width)
	end
	if not pcall(function() return f.childOffset.y end) then
		return nil
	end
	local b = r:CreateChild("ScrollBar")
	b:SetStyleAuto()
	b.orientation = magic.O_VERTICAL
	b:SetFixedWidth(width)
	b:SetName(name .. " bar")
	-- (in views: the text's height over the field's, as a ScrollView's)
	magic.SubscribeToEvent(b, "ScrollBarChanged", function(_, _, data)
		f.childOffset = magic.IntVector2(f.childOffset.x,
				-math.floor(data:GetFloat("Value") * f.height + 0.5))
	end)
	local sub
	sub = magic.SubscribeToEvent("Update", function()
		if not pcall(function()
			b.range = math.max(0, f.textElement.height / f.height - 1)
			b.value = -f.childOffset.y / f.height
		end) then
			magic.UnsubscribeFromEvent("Update", sub)
		end
	end)
	return b
end
-- [KIT_TYPE_EDITOR] The touch mode's: the multi-line field f only shows the
-- text, a tap on it opens the field entry mode on it (field_entry.lua),
-- whose Apply calls apply(text). rec: more of its fields
function NT.long_entry(f, title, max, apply, rec)
	local name = f:GetName()
	if not NT.sh.on() then
		NT.fe.extra[name] = nil
		return
	end
	f.editable = false
	rec = rec or {}
	for k, v in pairs({name = name, key = name, k = name, e = {}, d = {},
			title = title, kind = "text", long = true, field = f,
			f = {max_length = max}, old = f:GetText(), apply = apply}) do
		rec[k] = v
	end
	NT.fe.extra[name] = rec
end
local function comments_item(w, e, title_row)
	E.comment_drafts = E.comment_drafts or {}
	local now = e.comments or ""
	if E.comment_drafts[e.id] == now then
		E.comment_drafts[e.id] = nil
	end
	local b, t = button(title_row, "Comments", function()
		S.comments_open = not S.comments_open
		log:info("kit editor: comments " .. (S.comments_open and "shown" or
				"hidden"))
		inspector_window()
	end)
	b:SetName("inspector comments")
	b.maxWidth = b.minWidth
	b:SetVar("KitNarrow", "1")
	if now ~= "" then
		t:SetColor(magic.Color(ui_utils.rgb("focus")))
	end
	-- (for a check: each change of what is shown)
	local shown = e.id .. ": " .. #now .. " bytes, the button " .. (now ~= "" and
			"cyan" or "plain") .. ", the field " .. (S.comments_open and "shown"
			or "hidden")
	if E.comments_shown ~= shown then
		E.comments_shown = shown
		log:info("kit editor: comments of " .. shown)
	end
	if not S.comments_open then
		return
	end
	local save_text
	local function mark()
		local d = E.comment_drafts[e.id]
		save_text:SetColor(d and d ~= now and magic.Color(ui_utils.rgb("main"))
				or magic.Color(ui_utils.rgb("text")))
	end
	local function save(s)
		s = s or E.comment_drafts[e.id] or now
		if #s > MAX_COMMENTS then
			E.status = "Comments too long: " .. #s .. " bytes, at most " ..
					MAX_COMMENTS
			return people()
		end
		log:info("kit editor: comments of " .. e.id .. " saved, " .. #s ..
				" bytes")
		send({op = "comments", id = e.id, text = s})
	end
	local fr = row(w)
	local f = edit(fr, E.comment_drafts[e.id] or now, function(s)
		E.comment_drafts[e.id] = s
		if save_text then
			mark()
		end
	end)
	f:SetName("comments")
	f.multiLine = true
	f.textSelectable = true
	f.textCopyable = true
	f.maxLength = MAX_COMMENTS
	f:SetFixedHeight(NT.sh.on() and 160 or 120)
	f.cursorPosition = 0
	NT.text_bar(fr, f, "comments")
	magic.SubscribeToEvent(f, "TextFinished", function()
		save()
	end)
	local sb
	sb, save_text = button(row(w), "Save comments", function()
		NT.sh.let_go("Save comments")
		save()
	end)
	sb:SetName("comments save")
	mark()
	-- The touch mode's: the field entry mode on it, its Apply the Save
	NT.long_entry(f, NT.entity_label(e) .. " · comments", MAX_COMMENTS,
			function(s)
		E.comment_drafts[e.id] = s
		save(s)
	end)
end

local function inspector(w, e, is_made)
	if is_made then
		return inspect_made(w, e)
	end
	local n = #sel_ids()
	if n > 1 then
		text(w, n .. " selected", DIM)
	end
	local tr = row(w)
	NT.name_item(tr, "inspector", e, NT.entity_label(e), function() end)
	comments_item(w, e, tr)
	-- [KIT_SYMMETRY] a copy: its parameters alone, the rest its source's
	local copy = NT.sym_copy(e)
	if copy then
		NT.sym_copy_section(w, e, copy)
	end
	-- [KIT_GOALS]
	local gc = goal_of(e) and NT.goal_check()
	for _, line in ipairs(gc and gc.warned[e.id] or {}) do
		NT.warn_text(w, "Warning: " .. line)
	end
	if gc and gc.reachable[e.id] then
		text(w, gc.reachable[e.id], DIM)
	end
	if gc and gc.final[e.id] then
		text(w, "A final goal: drawn in gold on the map", DIM)
	end
	-- [KIT] stage 4l: what it costs, changed in place as "kit:costs" comes
	S.cost_text = text(w, M.cost_line(e.id), DIM)
	S.cost_id = e.id
	-- [KIT_SIDE_SCENERY] (8) a parallax layer's, or under one: drawn where
	-- authored here
	local pn = NT.parallax_note(e)
	if pn then
		NT.warn_text(w, pn, DIM)
		if NT.par_said ~= e.id .. pn then
			NT.par_said = e.id .. pn
			log:info("kit editor: " .. e.id .. ": " .. pn)
		end
	end
	-- [KIT_SIGNALS_VIEW] In the Signals view its position, its parameters, its
	-- parent's buttons and Try alone: the links are the view's own table
	local sig = NT.sig()
	-- [KIT_PHONE_EDITING] The touch mode's: its parameters first, its
	-- position after them, the rare buttons one dropdown (the sweep of
	-- 2026-11-12: the parameters started 450 px down); Delete the foot's
	local sh = NT.sh.on()
	-- Its position typed in (fine tuning, and where keys are not at hand:
	-- a touchscreen), Move one edit; with several selected they move by
	-- what this one moves
	local function pos_rows()
	-- [KIT_PHONE_EDITING] The touch mode's field entry rules for the fields
	-- below (field_entry.lua; the sweep of 2026-11-12: a wide screen's
	-- keyboard covered them): its Apply moves or turns at once
	local function entry(f, vals, i, go)
		local name = f:GetName()
		NT.fe.extra[name] = sh and {name = name, key = name, k = name, e = e,
			kind = "number", d = {}, long = false,
			f = {name = name, type = "number"}, old = vals[i], apply = function(v)
				vals[i] = tonumber(v)
				f:SetText(v)
				go()
			end} or nil
	end
	if e.pos and not copy then
		local r, at = row(w), {e.pos[1], e.pos[2], e.pos[3]}
		local function move()
			if not (at[1] and at[2] and at[3]) then
				E.status = "Move: needs three numbers"
				return people()
			end
			local by = {at[1] - e.pos[1], at[2] - e.pos[2], at[3] - e.pos[3]}
			if n > 1 then
				send({op = "move", ids = sel_ids(), by = by})
			else
				send({op = "move", id = e.id, pos = at})
			end
			log:info(string.format("kit editor: moved %d by %g, %g, %g from "
					.. "the inspector", n, by[1], by[2], by[3]))
		end
		-- [KIT_PHONE_EDITING] The touch mode's: Move and Turn on a row of their
		-- own under the three, which share the pane's width (a field's 120 cut
		-- Move off at 412 wide; the row stretches them, shell.lua)
		for i, axis in ipairs({"x", "y", "z"}) do
			-- One letter's room: the row's layout has already widened it
			label(r, axis):SetFixedWidth(12)
			-- ([KIT_FREE_ROTATION_LEFTOVERS] Shown to a thousandth and from its
			-- start: a member under a turned parent has a long one, which the
			-- field showed by its end, "4055" of -7.4055. Moved unedited, the
			-- exact value goes)
			local f = edit(r, string.format("%.10g",
					math.floor(at[i] * 1000 + 0.5) / 1000), function(s)
				at[i] = tonumber(s)
			end)
			f.cursorPosition = 0
			f.minWidth = 56
			-- For a driven click, and kit_ui_where
			f:SetName("position " .. axis)
			entry(f, at, i, move)
		end
		local mv = button(sh and row(w) or r, "Move", function()
			NT.sh.let_go("Move")
			move()
		end)
		mv:SetName("position move")
		-- (its own width: a wide inspector stretched it past the pane)
		if sh then
			mv.maxWidth = mv.minWidth
		end
		-- [KIT_FREE_ROTATION] Its turn typed in, once it has one or may well get
		-- one (the rows' angles: in the world, as the position's)
		if (e.yaw or 0) ~= 0 or (e.pitch or 0) ~= 0 or (e.roll or 0) ~= 0 or
				NT.pf.is_free(e) then
			local tr = row(w)
			local a = {e.yaw or 0, e.pitch or 0, e.roll or 0}
			local function turn()
				if not (a[1] and a[2] and a[3]) then
					E.status = "Turn: needs three numbers"
					return people()
				end
				send({op = "move", id = e.id, pos = e.pos, yaw = a[1], pitch = a[2],
					roll = a[3]})
				log:info(string.format("kit editor: turned %d to %g, %g, %g from "
						.. "the inspector", e.id, a[1], a[2], a[3]))
			end
			-- (the touch mode's row named: its y beside the position's y read
			-- as one, the sweep of 2026-11-12)
			if sh then
				label(tr, "turn")
			end
			for i, axis in ipairs({"yaw", "pitch", "roll"}) do
				label(tr, axis:sub(1, 1)):SetFixedWidth(12)
				-- (a place in the field's width; the rows are on a 1/16's grid, a
				-- parent's turn makes it long)
				local f = edit(tr, string.format("%.4g", a[i]), function(s)
					a[i] = tonumber(s)
				end)
				f.cursorPosition = 0
				f.minWidth = 56
				f:SetName("turn " .. axis)
				entry(f, a, i, turn)
			end
			local tb = button(sh and row(w) or tr, "Turn", function()
				NT.sh.let_go("Turn")
				turn()
			end)
			if sh then
				tb.maxWidth = tb.minWidth
			end
		end
	end
	end
	-- ([KIT_NO_WORLD_TYPES] one with no position too: kit/starting_kit under a
	-- kit/team)
	local c1 = e.components and e.components[1]
	local parented = not copy and (e.pos or (c1 and type_of(c1.type).no_position))
	local pe = parented and NT.tree().by[e.parent]
	pe = pe and (pe.pos or NT.is_panel(pe)) and pe
	local under = (e.pos or NT.is_panel(e)) and not sig and not copy
	-- [KIT_ROOT_EDIT] onto the app root and back
	local rm = not sig and not copy and NT.root_move(e)
	if sh then
		if pe then
			text(w, "Under " .. NT.entity_label(pe), DIM)
		end
		NT.actions(w, e, parented, pe, under, rm)
	else
		pos_rows()
	end
	if not sh and parented then
		-- [KIT_NESTING] what it is under; what is placed next under it.
		-- [KIT_REPARENT_BUTTONS] Switch parent arms: the next entity clicked
		-- (the view's or the list's, [KIT_SIGNALS_PARENT_BUTTONS] the Signals
		-- list's) is its parent; Un-parent puts it back under the scene. The
		-- server keeps its place in the world
		if pe then
			text(w, "Under " .. NT.entity_label(pe), DIM)
		end
		local pr, armed = row(w), S.reparent == e.id
		button(pr, armed and "Switch parent: Cancel" or "Switch parent",
				function()
			NT.arm_parent(not armed and e.id or nil)
		end, armed)
		if pe then
			button(pr, "Un-parent", function()
				log:info("kit editor: un-parent " .. e.id)
				send({op = "parent", id = e.id, parent = 0})
			end)
		end
	end
	if under and not sh then
		local on = S.under == e.id
		button(w, on and "Stop placing under this" or "Place under this",
				function()
			S.under = not on and e.id or nil
			log:info("kit editor: placing under " ..
					tostring(S.under or "the scene"))
			refresh()
		end, on)
	end
	if not sig and not copy and not sh then
		-- ([KIT_ROOT_EDIT] onto the app root and back beside it: a row of
		-- its own would move the parameters down)
		local dr = rm and row(w) or w
		button(dr, "Delete", function()
			M.delete_selected()
		end)
		if rm then
			button(dr, NT.root_move_label(rm), function()
				NT.to_root(e, rm)
			end):SetName("root move")
		end
	end
	-- [KIT_COMPONENTS] A built child's are its prefab's. (Over the components: a
	-- movement's parameters are longer than the screen)
	local may_compose = not sig and type(e.built) ~= "table" and not e.kind
	if may_compose and not sh then
		NT.add_component(w, e)
	end
	for ci, c in ipairs(e.components or {}) do
		local t = type_of(c.type)
		if may_compose and t.addable and #e.components > 1 then
			local tr = row(w)
			label(tr, c.type).color = magic.Color(1.0, 0.85, 0.3)
			button(tr, "Remove", function()
				log:info("kit editor: remove " .. c.type .. " from " .. e.id)
				send({op = "remove_component", id = e.id, comp = ci - 1})
			end)
			-- [KIT_COMPONENT_ORDER] Swapped with a neighbour that is also
			-- addable: the order is the behaviours' priority (the first to
			-- propose a move wins)
			for _, mv in ipairs({{"up", -1}, {"down", 1}}) do
				local nb = e.components[ci + mv[2]]
				if nb and type_of(nb.type).addable then
					button(tr, "Move " .. mv[1], function()
						log:info("kit editor: move " .. mv[1] .. " " .. c.type ..
								" on " .. e.id)
						send({op = "move_component", id = e.id, comp = ci - 1,
								by = mv[2]})
					end):SetName("move " .. mv[1] .. " " .. c.type)
				end
			end
		else
			text(w, c.type, magic.Color(1.0, 0.85, 0.3))
		end
		NT.component_hint(w, e, t, c)
		-- [KIT_CUSTOM_TYPES] the project's own: its files
		local author = tostring(c.type):match("^[^/]*")
		if author == "local" then
			button(w, "Edit type", function()
				NT.type_dialog(c.type)
			end):SetName("edit type " .. c.type)
		end
		if E.running and not sh then
			button(w, "Restart this", function()
				send({op = "restart", id = e.id, comp = ci - 1})
			end)
		end
		-- [CRAG_BEST_RESET] What play never resets (best times): a builder's
		-- clear, asked first, one undo
		if t.kept and not copy then
			local key = e.id .. " " .. ci
			if E.kept_ask == key then
				text(w, "Clear what play keeps (best times)? Undo brings it back.",
						DIM)
				local r = row(w)
				button(r, "Clear it", function()
					E.kept_ask = nil
					send({op = "clear_kept", id = e.id, comp = ci - 1})
					log:info("kit editor: " .. c.type .. "'s kept state on " ..
							e.id .. " cleared")
					refresh()
				end):SetName("clear kept yes")
				button(r, "Cancel", function()
					E.kept_ask = nil
					refresh()
				end)
			else
				button(w, "Clear kept state...", function()
					E.kept_ask = key
					log:info("kit editor: clear " .. c.type .. "'s kept state?")
					refresh()
				end):SetName("clear kept " .. c.type)
			end
		end
		-- [KIT_HUD_STYLE] "Copy style from..."
		if NT.style_prefix(c.type) then
			ui_utils.dropdown(row(w), NT.style_sources(e.id, ci), "", function(x)
				local fid, fci = tostring(x):match("^(%d+) (%d+)$")
				if fid then
					NT.copy_style(tonumber(fid), tonumber(fci), e.id, ci)
				end
			end, {label = "Copy style from...", fill = true})
		end
		-- [KIT_HEIGHTMAP_REGEN_LOSS] A heightmap World: its edited samples,
		-- kept over every regeneration; generating all anew (discarding
		-- them) asks first; the map before the last regeneration back
		local tr = E.state.terrain
		if c.type == "kit/terrain" and tr and tr.surface == "heightmap" then
			text(w, (tr.edited_samples or 0) .. " edited heightmap samples",
					DIM)
			if E.regen_ask then
				local r = row(w)
				button(r, "Discard edits, regenerate all", function()
					E.regen_ask = nil
					send({op = "hm_regenerate"})
					log:info("kit editor: the heightmap regenerated, edits "
							.. "discarded")
				end)
				button(r, "Cancel", function()
					E.regen_ask = nil
					refresh()
				end)
			else
				button(w, "Regenerate all...", function()
					E.regen_ask = true
					log:info("kit editor: regenerate all? " ..
							(tr.edited_samples or 0) .. " edited samples")
					refresh()
				end)
			end
			if tr.previous then
				button(w, "Restore the previous heightmap", function()
					send({op = "hm_restore"})
					log:info("kit editor: the previous heightmap asked back")
				end)
			end
		end
		NT.params_form(w, e, ci, c, t, NT.cat_row(w, e, ci, c, t))
		for _, l in ipairs(not sig and not copy and c.links or {}) do
			local r = row(w)
			label(r, l.output .. " ->")
			-- [KIT_SCENE_PACKAGES] one by name: the entity of that name in the
			-- scene of the player who set it off
			local named = type(l.to_name) == "string" and l.to_name ~= ""
			local to_s = named and "\"" .. l.to_name .. "\"" or tostring(l.to)
			if named then
				label(r, "in the player's scene: " .. l.to_name)
			else
				local to = find(l.to)
				-- ([KIT_ENTITY_NAMES] the other's name as the Signals view's: its
				-- mark, its type on a hover, its menu; a click goes to it)
				local nb = NT.name_item(r, "inspector", to or {id = l.to}, to and
						NT.entity_label(to) or K.ENTITY .. l.to .. " ?", function()
					M.select(l.to)
				end)
				nb.maxWidth = nb.minWidth
				nb:SetVar("KitNarrow", "1")
				nb:SetName("link to " .. l.to)
			end
			label(r, ": " .. l.input)
			-- ([KIT_PHONE_EDITING] stage 4: the touch mode's buttons under the
			-- text, which made a portrait pane's body wider than the pane)
			r = NT.sh.on() and row(w) or r
			button(r, "Unlink", function()
				send({op = "unlink", id = e.id, comp = ci - 1,
					output = l.output, to = l.to, to_name = l.to_name,
					input = l.input})
			end)
			-- [KIT] stage 4l: drawn for players in play too
			-- ([KIT_PARAM_CATEGORIES] as short as the Signals view's: a long link's
			-- row is what sets the inspector's width)
			button(r, l.visible and "Shown" or "Hidden",
					function()
				send({op = "link_visible", id = e.id, comp = ci - 1,
					output = l.output, to = l.to, to_name = l.to_name,
					input = l.input, visible = not l.visible})
				log:info("kit editor: link " .. e.id .. "." .. l.output ..
						" -> " .. to_s .. "." .. l.input .. " " ..
						(l.visible and "hidden" or "shown") .. " in play")
			end)
		end
		-- [KIT_PARAM_CATEGORIES] Three a row, as Try's: kit/flag's eight in one
		-- made the whole inspector over 1000 wide
		local r
		for i, o in ipairs(not sig and not copy and t.outputs or {}) do
			if i % 3 == 1 then
				r = row(w)
			end
			button(r, "Link " .. o, function()
				begin_link(e.id, ci - 1, o)
				refresh()
			end)
		end
		-- [KIT_TYPE_EDITOR] Kit's or a package's: its files to read (the
		-- app's own may be private)
		if author == "kit" or t.packaged then
			button(w, "View source of " .. c.type, function()
				NT.type_dialog(c.type)
			end):SetName("view source " .. c.type)
		end
		-- [KIT_TRY_INPUTS] Try: each input sent to it as a link would (by
		-- this builder), a value typed beside one that takes one, three a
		-- row
		local tr
		for i, input in ipairs(t.inputs or {}) do
			if i % 3 == 1 then
				tr = row(w)
				label(tr, i == 1 and "Try:" or "", 32)
			end
			local ty = type(t.inputs_types) == "table" and
					t.inputs_types[input] or "any"
			local vk = e.id .. "/" .. input
			if ty ~= "none" then
				edit(tr, E.try_values[vk] or "", function(s)
					E.try_values[vk] = s
				end).minWidth = 48
			end
			button(tr, input, function()
				M.try(e.id, input, ty, E.try_values[vk])
			end)
		end
	end
	if sh then
		pos_rows()
		if may_compose then
			NT.add_component(w, e)
		end
	end
	-- What the last Try's runs emitted, for a while
	local a = E.tried
	if a and a.id == e.id and buildat.get_time_us() < a.till then
		text(w, a.text, magic.Color(0.5, 1, 0.6))
	end
	if E.link and E.link.id ~= e.id then
		text(w, "Link " .. E.link.id .. "'s " .. E.link.output .. " to:")
		local r, m = nil, 0
		local seen = {}
		for _, c in ipairs(e.components or {}) do
			for _, i in ipairs(type_of(c.type).inputs or {}) do
				if not seen[i] then
					seen[i] = true
					m = m + 1
					if m % 3 == 1 then
						r = row(w)
					end
					button(r, "To " .. i, function()
						send({op = "link", id = E.link.id, comp = E.link.comp,
							output = E.link.output, to = e.id, input = i})
						E.link = nil
						E.status = ""
					end)
				end
			end
		end
		if not next(seen) then
			text(w, "It has no inputs", WARN)
		end
		-- [KIT_SCENE_PACKAGES] by its name: to the entity of that name in the
		-- scene of the player who sets it off (a root's link into each
		-- scene's own, a track's run), for one a builder named
		local nm = tostring(e.name or "")
		if next(seen) and nm ~= "" and not nm:match("^[%w_]+/[%w_]+ %d+$") then
			text(w, "Or to \"" .. nm .. "\" in the player's scene:")
			m = 0
			for _, c in ipairs(e.components or {}) do
				for _, i in ipairs(type_of(c.type).inputs or {}) do
					if seen[i] then
						seen[i] = nil
						m = m + 1
						if m % 3 == 1 then
							r = row(w)
						end
						button(r, "By name " .. i, function()
							send({op = "link", id = E.link.id, comp = E.link.comp,
								output = E.link.output, to_name = nm, input = i})
							E.link = nil
							E.status = ""
						end)
					end
				end
			end
		end
	end
	if E.link then
		button(w, "Cancel link", function()
			E.link = nil
			E.status = ""
			refresh()
		end)
	end
	-- [KIT_SYMMETRY] a kit/symmetry's overrides and parity warnings
	NT.sym_section(w, e)
	-- [KIT_PREFAB_ROOT] a prefab's copy, its root
	if type(e.prefab) == "table" then
		NT.pf.section(w, e)
	end
	-- [KIT_GENERATORS] a generator's child: built again as it changes,
	-- what is set here kept
	if type(e.built) == "table" and not copy then
		local g = find(e.built.by)
		text(w, "Built by " .. (g and name_of(g) or tostring(e.built.by)) ..
				" (its " .. tostring(e.built.member) .. ")", DIM)
	end
	-- [KIT_HUD_BUTTONS_MOUSE_LOOK] a button out of a panel (ui.lua)
	local c1 = e.components and e.components[1]
	if c1 and c1.type == "kit/ui_button" and not NT.is_panel(NT.parent_of(e)) then
		NT.warn_text(w, "Not in a panel: shown only on a touchscreen or with " ..
				"a free pointer (top-down). In mouse look, players reach it with " ..
				"a key (a kit/action) or through a panel a key opens.")
	end
end

-- [KIT_BOX_ADJUST] The Box tool's box adjusted once its two corners are
-- in: typed (its low corner and its size, in the panel's Box tab) or by
-- the handles on its six faces (a drag moves that face; Shift, the whole
-- box along the axis). The box is the tool's: put away, it goes (a
-- selection made first is kept, so entities and voxels copy together)
local BX = {MAX = 64, AXES = {"x", "y", "z"}}

-- Its low and high cells, or nil while it has no second corner
function BX.box_lh()
	local b = S.vbox
	if not b or not b.a or not b.b then
		return nil
	end
	local lo, hi = {}, {}
	for k = 1, 3 do
		lo[k], hi[k] = math.min(b.a[k], b.b[k]), math.max(b.a[k], b.b[k])
	end
	return lo, hi
end

function BX.set_box(lo, hi, how)
	S.vbox = {a = {lo[1], lo[2], lo[3]}, b = {hi[1], hi[2], hi[3]}}
	if how then
		log:info(string.format("kit editor: box %d,%d,%d,%d,%d,%d (%s)",
				lo[1], lo[2], lo[3], hi[1], hi[2], hi[3], how))
	end
end

-- The handles: a small cube out from each face's middle
function BX.box_handles()
	local lo, hi = BX.box_lh()
	if not lo or S.tool ~= "box" then
		return {}
	end
	local hs = {}
	for k = 1, 3 do
		for _, side in ipairs({-1, 1}) do
			local c = {(lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2,
				(lo[3] + hi[3]) / 2}
			c[k] = side < 0 and lo[k] - 0.9 or hi[k] + 0.9
			hs[#hs + 1] = {k = k, side = side,
				name = (side < 0 and "-" or "+") .. BX.AXES[k],
				at = magic.Vector3(c[1], c[2], c[3])}
		end
	end
	return hs
end

-- The handle under the pointer (the nearest on the screen), or nil
function BX.box_handle_at(mx, my)
	local best, bd = nil, nil
	for _, h in ipairs(BX.box_handles()) do
		local sx, sy = to_screen(h.at)
		if sx then
			local d = (sx - mx) ^ 2 + (sy - my) ^ 2
			if d <= px(SNAP_PX * 1.5) ^ 2 and (not bd or d < bd) then
				best, bd = h, d
			end
		end
	end
	return best
end

-- Where along a handle's axis the ray through the screen point (sx, sy)
-- passes nearest: the axis's line through the handle, in cells from it
function BX.box_axis_t(h, sx, sy)
	local o, v = M.screen_ray(sx, sy)
	local w = {h.at.x - o.x, h.at.y - o.y, h.at.z - o.z}
	local vv = {v.x, v.y, v.z}
	local b = vv[h.k]
	local denom = 1 - b * b
	if denom < 1e-4 then
		return nil
	end
	local e = vv[1] * w[1] + vv[2] * w[2] + vv[3] * w[3]
	return (b * e - w[h.k]) / denom
end

-- A press on a handle: the drag follows the pointer's moves from here,
-- the handle where it was on the screen
function BX.box_grab(h, sx, sy, shift)
	local lo, hi = BX.box_lh()
	S.box_drag = {h = h, lo = lo, hi = hi, shift = shift, m0 = {S.mx, S.my},
		s0 = {sx, sy}, t0 = BX.box_axis_t(h, sx, sy), delta = 0}
	log:info("kit editor: box handle " .. h.name .. (shift and
			", moving the box" or ""))
end

function BX.box_drag_move(x, y)
	local d = S.box_drag
	local t = d.t0 and BX.box_axis_t(d.h, d.s0[1] + x - d.m0[1],
			d.s0[2] + y - d.m0[2])
	if not t then
		return
	end
	local delta = round(t - d.t0)
	if delta == d.delta then
		return
	end
	d.delta = delta
	local k = d.h.k
	local lo = {d.lo[1], d.lo[2], d.lo[3]}
	local hi = {d.hi[1], d.hi[2], d.hi[3]}
	if d.shift then
		lo[k], hi[k] = lo[k] + delta, hi[k] + delta
	elseif d.h.side > 0 then
		hi[k] = math.max(lo[k], math.min(lo[k] + BX.MAX - 1, hi[k] + delta))
	else
		lo[k] = math.min(hi[k], math.max(hi[k] - BX.MAX + 1, lo[k] + delta))
	end
	BX.set_box(lo, hi)
	palette()
end

function BX.box_drop()
	local d = S.box_drag
	S.box_drag = nil
	local lo, hi = BX.box_lh()
	if lo then
		BX.set_box(lo, hi, (d.shift and "moved " or "face ") .. d.h.name ..
				" by " .. d.delta)
	end
	refresh()
end

-- The Box tab's box: its low corner and its size typed, each change
-- taken as it is a whole number (a size 1 to 64)
function BX.box_section(w)
	local lo, hi = BX.box_lh()
	text(w, "Box")
	-- [KIT_PHONE_EDITING] The touch mode's Copy, Paste and Make prefab of
	-- the box (the bar's elsewhere act on the selection too, out of sight
	-- here: the sweep of 2026-11-12 made a prefab of "1 entity")
	local paste = E.state and E.state.clipboard
	local acts = NT.sh.on() and (lo or paste) and row(w)
	if acts and lo then
		button(acts, "Copy", function() M.copy(true) end):SetName("box copy")
		button(acts, "Make prefab...", function()
			M.prefab_dialog({})
		end):SetName("box prefab")
	end
	if acts and paste then
		button(acts, "Paste", M.paste):SetName("box paste")
	end
	local verb = S.touch and "Tap" or "Click"
	if not lo then
		text(w, verb .. (S.vbox and " its second corner." or
				" its first corner."), DIM)
		return
	end
	local at = {lo[1], lo[2], lo[3]}
	local size = {hi[1] - lo[1] + 1, hi[2] - lo[2] + 1, hi[3] - lo[3] + 1}
	local function apply(what)
		BX.set_box(at, {at[1] + size[1] - 1, at[2] + size[2] - 1,
			at[3] + size[3] - 1}, "typed " .. what)
	end
	for _, part in ipairs({{"at", at, {"x", "y", "z"}},
			{"size", size, {"w", "h", "d"}}}) do
		local r = row(w)
		label(r, part[1]):SetFixedWidth(40)
		for i, axis in ipairs(part[3]) do
			label(r, axis):SetFixedWidth(12)
			local f = edit(r, tostring(part[2][i]), function(s)
				local n = tonumber(s)
				if not n or n ~= math.floor(n) or n == part[2][i] or
						(part[1] == "size" and (n < 1 or n > BX.MAX)) or
						math.abs(n) > 30000 then
					return
				end
				part[2][i] = n
				apply(part[1] .. " " .. axis)
			end)
			f.minWidth = 48
		end
	end
	-- (no Shift under a finger)
	text(w, S.touch and "Drag a face's handle" or
			"Drag a face's handle; Shift: the whole box", DIM)
end
NT.box_section = BX.box_section

-- A check's two corner clicks: "x y z x y z", the Box tool's box
magic.SubscribeToEvent("command_seq:kit_box", function(_, data)
	local c = {}
	for n in data:GetString("Param"):gmatch("%-?%d+") do
		c[#c + 1] = tonumber(n)
	end
	if #c ~= 6 or S.tool ~= "box" then
		log:info("kit editor: kit_box: x y z x y z, the Box tool on")
		return
	end
	S.vbox = {a = {c[1], c[2], c[3]}, b = {c[4], c[5], c[6]}}
	log:info("kit editor: box " .. table.concat(c, ","))
	refresh()
end)

-- A check's 3d view camera: "x y z x y z", where it is and a point it
-- looks at
magic.SubscribeToEvent("command_seq:kit_cam3d", function(_, data)
	local c = {}
	for n in data:GetString("Param"):gmatch("%-?[%d.]+") do
		c[#c + 1] = tonumber(n)
	end
	if #c ~= 6 then
		log:info("kit editor: kit_cam3d: x y z x y z")
		return
	end
	local dx, dy, dz = c[4] - c[1], c[5] - c[2], c[6] - c[3]
	local l = math.sqrt(dx * dx + dy * dy + dz * dz)
	if l < 0.001 then
		return
	end
	S.pos = {x = c[1], y = c[2], z = c[3]}
	S.yaw = math.deg(math.atan2(dx, dz))
	S.pitch = math.deg(math.asin(-dy / l))
	set_view("3d")
end)

-- [KIT_PLAN_CAPS] A check's plan: "x z span cut", its middle, how far
-- across it is high and the cut
magic.SubscribeToEvent("command_seq:kit_plan", function(_, data)
	local c = {}
	for n in data:GetString("Param"):gmatch("%-?[%d.]+") do
		c[#c + 1] = tonumber(n)
	end
	if #c ~= 4 then
		log:info("kit editor: kit_plan: x z span cut")
		return
	end
	S.cx, S.cz, S.span, S.cut = c[1], c[2], c[3], c[4]
	set_view("2d")
end)

-- [KIT_DRAFT_LEAVE_PLAY] A check's question: edit mode or play now
magic.SubscribeToEvent("command_seq:kit_mode", function(_, data)
	log:info("kit editor: the mode: " .. (E.editing and "edit" or "play") ..
			" (" .. data:GetString("Param") .. ")")
end)

-- [WB_EDITOR_VIEW_MEMORY] A check's question: the view and the tabs
magic.SubscribeToEvent("command_seq:kit_tabs", function(_, data)
	log:info("kit editor: the view " .. S.view .. ", the tabs " .. NT.tab() ..
			", " .. tostring(S.list_tab) .. ", " .. tostring(S.tab) .. " (" ..
			data:GetString("Param") .. ")")
	NT.log_shown()
end)

-- A check's question: where the editor's windows are on the screen, in
-- pixels ("<name> x y w h" each), for a mask over a frame compared
magic.SubscribeToEvent("command_seq:kit_ui_where", function(_, data)
	local sc, r = magic.ui.scale, {}
	for _, k in ipairs({"bar", "palette", "inspector", "people", "sg_list",
			"sg_links", "sg_view", "hud_panel", "ctx", "shell", "log", "dialog"}) do
		local w = W[k]
		if w and w.visible then
			local p = w.screenPosition
			r[#r + 1] = string.format("%s %d %d %d %d", k, p.x * sc, p.y * sc,
					w.width * sc, w.height * sc)
		end
	end
	log:info("kit editor: the windows at " .. table.concat(r, ", ") ..
			" (" .. data:GetString("Param") .. ")")
	-- The inspector's position fields: the text and how far it is scrolled
	-- (0: shown from its start)
	local function fields(el)
		for i = 0, el:GetNumChildren() - 1 do
			local f = el:GetChild(i)
			local axis = f and f:GetName():match("^position (%a)$")
			-- [KIT_PHONE_EDITING] the touch mode's row: where each is (pixels)
			local pn = f and NT.sh.on() and f:GetName():match("^position (%a+)$")
			if pn then
				local p = f.screenPosition
				log:info(string.format("kit editor: the position row's %s at %d %d "
						.. "%d %d", pn, p.x * sc, p.y * sc, f.width * sc, f.height * sc))
			end
			-- [KIT_AGENT_VISUALS] the comments' button, field and Save
			local cn = f and f:GetName()
			if cn == "inspector comments" or cn == "comments" or cn == "comments save" then
				local p = f.screenPosition
				log:info(string.format("kit editor: the %s at %d %d %d %d", cn,
						p.x * sc, p.y * sc, f.width * sc, f.height * sc))
			end
			if axis then
				log:info(string.format("kit editor: the field position %s shows "
						.. "\"%s\" scrolled %d", axis, f:GetText(),
						f.textElement.position.x - f.clipBorder.left))
			elseif f then
				fields(f)
			end
		end
	end
	if W.inspector and W.inspector.visible then
		fields(W.inspector)
	end
end)

-- A check's question: where the 3D camera is
magic.SubscribeToEvent("command_seq:kit_cam_where", function(_, data)
	local p = S.pos or {x = 0, y = 0, z = 0}
	log:info(string.format("kit editor: the 3D camera at %.2f %.2f %.2f "
			.. "(%s)", p.x, p.y, p.z, data:GetString("Param")))
	log:info(string.format("kit editor: the plan %.2f across (%s)", S.span or 0,
			data:GetString("Param")))
	log:info(string.format("kit editor: the 3D view's yaw %.2f, pitch %.2f (%s)",
			S.yaw or 0, S.pitch or 0, data:GetString("Param")))
	local pm = S.pick_met or {0, 0}
	log:info(string.format("kit editor: the last pick met %d looks of %d (%s)",
			pm[1], pm[2], data:GetString("Param")))
	-- [KIT_WALK_HERE] and the walker's
	local w, d = O.camera.worldPosition, O.camera.worldDirection
	log:info(string.format("kit editor: the walk camera at %.2f %.2f %.2f looking "
			.. "%.3f %.3f %.3f (%s)", w.x, w.y, w.z, d.x, d.y, d.z, data:GetString("Param")))
end)

-- A check's look for a handle by its name ("+y", "-x"): where it is on
-- the screen, and whether a press there takes it
magic.SubscribeToEvent("command_seq:kit_box_where", function(_, data)
	local name = data:GetString("Param")
	for _, h in ipairs(BX.box_handles()) do
		local sx, sy = to_screen(h.at)
		if h.name == name and sx then
			local found = BX.box_handle_at(sx, sy)
			log:info(string.format("kit editor: box handle %s on the screen "
					.. "at %d, %d%s", name, sx, sy, found and found.name == name
					and "" or ", not the one picked there"))
			return
		end
	end
	log:info("kit editor: no box handle " .. name .. " on the screen")
end)

-- [KIT_INSPECTOR_OFF_SCREEN] The inspector's body scrolls (a ScrollView:
-- the wheel, its bar, a finger dragged), bounded each frame above the
-- screen's foot and the touch bar: kit/region's ran off a phone's screen
-- at the UI fit's floor, Apply out of reach. Where it was scrolled is kept
-- as it is drawn again on the state's packets.
-- simplified: the title, Delete and Apply scroll with the rest; held in
-- sight they would need inspector() to build into a head and a foot
local IV = {view = nil, y = 0}

-- [KIT_LAST_ROW_CLIP] For kit_tabs: how far down each unscrolled body is shown
function NT.log_shown()
	for _, v in ipairs({{"inspector", IV.view}, {"HUD panel", S.hud_panel_view}}) do
		local view = v[2]
		if view and view.visible and not view.verticalScrollBar.visible then
			local b = view.contentElement
			log:info(string.format("kit editor: the %s's body ends at %d, shown to %d",
					v[1], b.screenPosition.y + b.height,
					view.screenPosition.y + view.height - 2))
		end
	end
end

local function fit_inspector()
	local w, view = W.inspector, IV.view
	-- ([KIT_SIGNALS_VIEW] the view's own column there, NT.sg.layout)
	if not w or not view or NT.sig() then
		return
	end
	local body = view.contentElement
	local foot = W.touch and W.touch.visible and W.touch.height + 16 or 16
	-- The screen's height at the unfitted scale (narrow()'s): bounded by
	-- the root's, the inspector followed the fit and the fit it
	narrow()
	local room = screen_ui.h - w.position.y - 12 - foot
	-- [KIT_PHONE_EDITING] Above a narrow screen's refusal box (people()), and
	-- above the on-screen keyboard while one of its fields is typed in
	local p, f = W.people, magic.ui.focusElement
	-- The touch mode's pane: its rect, which a tall screen's keyboard moved
	-- already (shell.lua)
	local pr = NT.sh.on() and NT.sh.pane_rect
	if pr then
		room = pr[4] - (w.height - view.height)
	elseif p and p.visible and narrow() then
		room = math.min(room, p.screenPosition.y - w.screenPosition.y - 12)
	end
	local kb = f ~= nil and f:GetTypeName() == "LineEdit" and
			inside(body, f.screenPosition.x, f.screenPosition.y) and
			buildat.keyboard_height() or 0
	if kb > 0 and not (pr and NT.sh.tall) then
		room = math.min(room, magic.ui.root.height - kb - w.position.y - 16)
	end
	-- A field's warning grows the body and a layout never shrinks it again by
	-- itself: asked to, while it is over the height it was built at
	if body.height > S.inspector_h0 then
		body.height = 1
	end
	-- ([KIT_PARAM_CATEGORIES] 4, [KIT_LAST_ROW_CLIP]: the view's clip border, 2 a
	-- side, cut the fields' right edge and the last row's foot)
	local bh = body.height + 4
	local h = math.max(40, math.min(bh, room))
	local bw = body.width + 4 + (h < bh and view.verticalScrollBar.width + 4 or 0)
	-- (its window 12 wider, 8 from the right; NT.cap_w)
	-- (and the window itself: a layout does not shrink it by itself)
	if pr then
		bw = pr[3] - 12
		-- The body the view's width (its rows' targets then spread across,
		-- shell.lua's touch_size)
		local inner = bw - 4 - (h < bh and view.verticalScrollBar.width + 4 or 0)
		if body.width ~= inner then
			body:SetFixedWidth(inner)
		end
	else
		bw = math.min(bw, NT.cap_w(28) or bw)
		w.maxWidth = NT.cap_w(16) or w.maxWidth
	end	if view.height ~= h or view.width ~= bw then
		view:SetScrollBarsVisible(false, h < bh)
		view:SetFixedSize(bw, h)
		log:info(string.format("kit editor: the inspector %d of %d tall", h, bh))
	end
	-- [KIT_PHONE_EDITING] stage 4: for a check, whether the body fits the
	-- pane's view (pixels)
	if pr then
		local sc = magic.ui.scale
		local said = string.format("kit editor: touch shell: the inspector's " ..
				"body %d wide in its view's %d (pixels)", body.width * sc,
				view.width * sc)
		if said ~= IV.body_said then
			IV.body_said = said
			log:info(said)
		end
	end
	-- The typed field scrolled into the view once (a finger's own scroll
	-- after is left alone), with the Apply under it where both fit, else the
	-- field at the top and the rows after it
	-- simplified: Apply out of the view when it is more than a view below
	local key = kb > 0 and (f.screenPosition.y - body.screenPosition.y) .. " " .. kb
	if key and IV.kb_key ~= key then
		IV.kb_key, IV.kb_told = key, false
		local fy = f.screenPosition.y - body.screenPosition.y
		local ay
		for i = 0, body:GetNumChildren() - 1 do
			local c = body:GetChild(i)
			local cy = c.screenPosition.y - body.screenPosition.y
			if c:GetName() == "kit apply" and cy > fy and (not ay or cy < ay) then
				ay = cy + c.height
			end
		end
		local y = ay and ay - fy <= h - 8 and ay - h + 6 or fy - 6
		view.viewPosition = magic.IntVector2(0,
				math.max(0, math.min(y, bh - h)))
	elseif key and not IV.kb_told then
		-- A frame on, where they are drawn, for a check (pixels)
		IV.kb_told = true
		local sc, a = magic.ui.scale, nil
		for i = 0, body:GetNumChildren() - 1 do
			local c = body:GetChild(i)
			if c:GetName() == "kit apply" and c.screenPosition.y > f.screenPosition.y and
					(not a or c.screenPosition.y < a.screenPosition.y) then
				a = c
			end
		end
		local vy = view.screenPosition.y
		log:info(string.format("kit editor: typing in the inspector: the field "
				.. "%d to %d, its Apply %s, the view %d to %d, the keyboard from %d",
				f.screenPosition.y * sc, (f.screenPosition.y + f.height) * sc,
				a and string.format("%d to %d", a.screenPosition.y * sc,
				(a.screenPosition.y + a.height) * sc) or "none",
				vy * sc, (vy + view.height) * sc,
				(magic.ui.root.height - kb) * sc))
	elseif not key then
		IV.kb_key = nil
	end
end

-- [KIT_INSPECTOR_REBUILD] A state is mostly an edit: drawn again only when
-- it changed more than the authored entities (and the undo count, the
-- credits, the round's own, the session's clock: the bar's), or changed the selected entity, one it links
-- to or that links to it, its parent or a child. A copy's and a kit/
-- symmetry's sheets read further: built on every state as before, as is
-- everything after a selection, a click or another packet (a build is
-- 17-60 ms).
local IR = {}
local QUIET = {authored = true, undo = true, credits = true, made = true,
	session = true}
local function sel_key()
	local id = S.primary
	local e, is_made = find(id)
	if not e or e.built then
		return nil
	end
	local mine = {}
	for _, c in ipairs(e.components or {}) do
		if c.type == "kit/symmetry" then
			return nil
		end
		for _, l in ipairs(c.links or {}) do
			-- ([KIT_SCENE_PACKAGES] one by name has no to)
			if l.to then
				mine[l.to] = true
			end
		end
	end
	local out = {network.write_json(e), tostring(is_made)}
	for _, o in ipairs(all_entities()) do
		local near = o.id ~= id and (mine[o.id] or o.parent == id or
				o.id == e.parent or (type(o.built) == "table" and
				(o.built.source == id or o.built.by == id)))
		for _, c in ipairs(not near and o.components or {}) do
			for _, l in ipairs(c.links or {}) do
				near = near or l.to == id
			end
		end
		if near then
			out[#out + 1] = network.write_json(o)
		end
	end
	return table.concat(out, "\n")
end

local build_inspector
-- The selected entity's last log lines, under a title (show_log's).
-- [KIT_LOG_PANE] The title folds it to itself, as the Palette's does (the
-- user: it got in the way); kept on this machine for every game
S.log_folded = buildat.storage_read and
		buildat.storage_read("kit_editor_log") == "minimized" or nil
local function log_rows(b, lines)
	local hb, ht = button(b, "Log of " .. S.primary, function()
		S.log_folded = not S.log_folded or nil
		log:info("kit editor: the log " .. (S.log_folded and "minimized" or
				"shown"))
		if buildat.storage_write then
			buildat.storage_write("kit_editor_log",
					S.log_folded and "minimized" or "visible")
		end
		if NT.sh.on() then
			build_inspector()
		else
			show_log()
		end
	end)
	hb:SetName("log fold")
	local m = text(hb, S.log_folded and "▲" or "▼")
	m:SetAlignment(magic.HA_RIGHT, magic.VA_CENTER)
	m:SetPosition(-6, 0)
	ht:SetPosition(-(m.width + 16) / 2, 0)
	hb.minWidth = hb.minWidth + m.width + 16
	if S.log_folded then
		return
	end
	for i = math.max(1, #lines - 7), #lines do
		text(b, tostring(lines[i]))
	end
end

-- on_state: from a state (refresh("state")), kept when it changed nothing
-- the inspector shows
inspector_window = function(on_state)
	local now = buildat.get_time_us()
	if on_state and W.inspector and IR.key and IR.of == S.primary and
			not (IR.tried and now >= IR.tried) then
		local quiet = true
		for k in pairs(NT.state_changed or {}) do
			quiet = quiet and QUIET[k] == true
		end
		if quiet and sel_key() == IR.key then
			log:info("kit editor: the inspector kept over a state")
			return
		end
	end
	build_inspector()
	IR.of = S.primary
	IR.key = W.inspector and S.primary and sel_key() or nil
	IR.tried = E.tried and E.tried.till > now and E.tried.till or nil
end

build_inspector = function()
	if W.inspector and IV.view then
		IV.y = IV.view.viewPosition.y
	end
	if S.cat_top then
		S.cat_top, IV.y = nil, 0
	end
	-- [KIT_TOUCH_RULES_INSPECTOR] Another entity's sheet starts at its head: the
	-- last one's scroll hid kit/game_rules' chips, past the last sheet's rows
	if IV.of ~= S.primary then
		IV.of, IV.y = S.primary, 0
	end
	IV.view = nil
	drop("inspector")
	NT.fe.list = {}
	S.cost_text, S.cost_id = nil, nil
	local e, is_made = nil, false
	if S.primary then
		e, is_made = find(S.primary)
	end
	-- [KIT_ITEMS_TAB] the Items tab's item type's sheet instead
	local sig = NT.sig()
	local item = not sig and NT.tab() == "Items" and IT.sel
	if not E.editing or (folded("inspector") and not sig) or
			not (e or item) then
		return
	end
	local y = W.bar and W.bar.height + 12 or 40
	W.inspector = sig and window(magic.HA_LEFT, magic.VA_TOP, 0, 0) or
			window(magic.HA_RIGHT, magic.VA_TOP, -8, y)
	local view = W.inspector:CreateChild("ScrollView")
	NT.names_list("inspector", view)
	local body = view:CreateChild("UIElement")
	body:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	-- ([KIT_PHONE_EDITING] the touch mode's Signals view: its links' pane
	-- from here, "..." gone after the phone test of 2026-11-12)
	if sig and NT.sh.on() then
		button(body, "Links", function()
			NT.sh.show("sg_links")
		end):SetName("inspector links")
	end
	if item then
		IT.sheet(body)
	else
		NT.tip_win = "inspector"
		inspector(body, e, is_made)
		NT.tip_win = nil
	end
	-- ([KIT_PHONE_EDITING] the touch mode's log of it, show_log)
	local lines = NT.sh.on() and not item and not sig and E.logs[S.primary] or {}
	if #lines > 0 then
		log_rows(body, lines)
	end
	S.log_last = lines[#lines]
	view:SetStyleAuto()
	view:SetFocusMode(magic.FM_NOTFOCUSABLE)
	view.scrollBarsAutoVisible = false
	view:SetScrollBarsVisible(false, false)
	view.contentElement = body
	body:SetPosition(0, 0)
	view:SetFixedSize(body.width, body.height)
	S.inspector_h0 = body.height
	IV.view = view
	if sig then
		NT.sg.inspector(W.inspector, view)
	end
	fit_inspector()
	view.viewPosition = magic.IntVector2(0, IV.y)
end

-- A check's ("event kit_inspector_show <name>"): the inspector (else the
-- palette) scrolled to its element of that name, as a finger would
magic.SubscribeToEvent("command_seq:kit_inspector_show", function(_, data)
	local name, view = data:GetString("Param"), IV.view
	local body = view and view.contentElement
	local function at(el)
		for i = 0, el:GetNumChildren() - 1 do
			local c = el:GetChild(i)
			if c:GetName() == name then
				return c
			end
			c = at(c)
			if c then
				return c
			end
		end
	end
	local el = body and at(body)
	if not el and NT.view then
		view = NT.view
		body = view.contentElement
		el = at(body)
	end
	if el then
		view.viewPosition = magic.IntVector2(0, math.max(0, math.min(
				el.screenPosition.y - body.screenPosition.y - 8,
				body.height - view.height)))
	end
	log:info("kit editor: the inspector shows " .. name .. (el and "" or
			": none"))
end)

-- [KIT_PARAM_CATEGORIES] The HUD view's one panel: the selected HUD element's
-- HUD parameters ([KIT_LOBBY] on a desktop in the tool panel at the right;
-- the touch shell's HUD pane, where a tap on the background closes them,
-- S.hud_panel_off, and one on an element opens them again). On each state it
-- is drawn again, as the inspector
function NT.hud_panel_said(names)
	local line = table.concat(names, " ")
	if line ~= S.hud_panel_said then
		S.hud_panel_said = line
		log:info("kit editor: the HUD panel's parameters: " .. line)
	end
end

function NT.hud_panel_body(body, own)
	local keep = function(_, d)
		return NT.cat_of(d) == "hud"
	end
	if own then
		text(body, NT.OWN_NAMES[own] or own, magic.Color(1.0, 0.85, 0.3))
		local rid, comp = M.rules_entity()
		local re = rid and find(rid)
		local rc = re and re.components and re.components[comp + 1]
		if not rc then
			button(body, "Place kit/game_rules", function()
				send({op = "place", type = "kit/game_rules", pos = {0, 0, 0}})
			end)
			return
		end
		return NT.hud_panel_said(NT.params_form(body, re, comp + 1, rc,
				type_of(rc.type), NT.own_keep(own)))
	end
	local e = find(S.primary)
	if not e then
		return
	end
	text(body, NT.entity_label(e), magic.Color(1.0, 0.85, 0.3))
	local any = false
	for ci, c in ipairs(e.components or {}) do
		local t = type_of(c.type)
		for _, d in pairs(t.params or {}) do
			if NT.cat_of(d) == "hud" then
				any = true
				NT.hud_panel_said(NT.params_form(body, e, ci, c, t, keep))
				break
			end
		end
	end
	if not any then
		text(body, "No HUD parameters", DIM)
	end
end

-- [KIT_LOBBY] The desktop HUD view: the play view in a frame, a slim tool
-- panel on the right (the views, the screen and the shape pickers, the
-- selected element's parameters, the elements and the screens), nothing over
-- the frame. Its shape: the room left of the panel, or a desktop's or a
-- phone's fitted in it (the HUD laid out in it as on that screen: its units
-- are of the shorter side)
local HUD_SHAPES = {{"Available space", "fit"}, {"Desktop 1920x1080", "1920x1080"},
	{"Phone 412x915", "412x915"}, {"Phone 915x412", "915x412"}}

-- (390: Kit's own elements' rows, health_blink_below's, at a desktop's
-- font; wider for rows that need it, a touchscreen's in the desktop mode,
-- the widest kept: the frame moves once; half the room at most)
local function tool_w()
	local w = magic.ui.root.width
	return math.min(math.floor(w / 2), math.max(S.hud_tool_need or 0,
			math.min(390, math.floor(w * 0.4))))
end

-- The frame {x, y, w, h} (UI units); nil but in the desktop HUD view
function NT.hud_frame()
	if S.view ~= "hud" or not E.editing or NT.sh.on() then
		return nil
	end
	local root = magic.ui.root
	local aw, ah = math.max(1, root.width - tool_w()), math.max(1, root.height)
	local sw, sh = tostring(S.hud_shape or "fit"):match("^(%d+)x(%d+)$")
	if not sw then
		return {0, 0, aw, ah}
	end
	local k = math.min(aw / tonumber(sw), ah / tonumber(sh))
	local w, h = math.max(1, math.floor(sw * k)), math.max(1, math.floor(sh * k))
	return {math.floor((aw - w) / 2), math.floor((ah - h) / 2), w, h}
end

-- [KIT_BOARD_START] What the desktop's bar, palette and inspector cover (UI
-- units, x0, y0, x1, y1 each): a framed area is fitted beside them (controls.lua's
-- hud_room). The inspector's place is kept with nothing selected: the view would
-- jump at each selection
function M.edit_rects()
	local l = {}
	for _, k in ipairs(S.view == "walk" and {"bar", "palette", "inspector"} or {}) do
		local w = W[k]
		local p = w and w.visible and w.screenPosition
		S["rect_" .. k] = p and {p.x, p.y, p.x + w.width, p.y + w.height} or
				k == "inspector" and not folded(k) and S["rect_" .. k] or nil
		l[#l + 1] = S["rect_" .. k]
	end
	return l
end

-- The layer edit mode draws (ui.lua): the HUD view's screen, else the
-- selected element's
function M.hud_layer()
	if S.view == "hud" then
		local s = S.hud_screen
		return s and M.layer_of(s) == s and s or "hud"
	end
	return M.layer_of(S.primary) or "hud"
end

-- The screens there are (kit/ui_panels whose `screen` is full, over or cover)
local function hud_screens()
	local l = {}
	for _, e in ipairs(entities()) do
		if M.layer_of(e.id) == e.id then
			l[#l + 1] = e
		end
	end
	table.sort(l, function(a, b) return a.id < b.id end)
	return l
end

function NT.hud_screen(id)
	S.hud_screen = id
	log:info("kit editor: the HUD view shows " .. (id and "screen " .. id or
			"the HUD"))
	-- (one selected on another layer is not drawn: let go)
	local l = S.primary and M.layer_of(S.primary)
	if l and l ~= M.hud_layer() then
		M.select(nil)
	else
		refresh()
	end
end

-- The tool panel's head: the views (out of the HUD view by it), the screen,
-- the shape; the touch shell's pane the screen alone
local function hud_pickers(win, desk)
	local h = desk and 24 or NT.sh.TOUCH
	if desk then
		local views = {}
		for _, v in ipairs(VIEW_ORDER) do
			views[#views + 1] = {VIEW_NAMES[v] .. " (" .. M.key_name(VIEW_KEYS[v]) ..
					")", v}
		end
		ui_utils.dropdown(win, views, "hud", function(v)
			set_view(v)
		end, {height = h, fill = true, name = "hud views"})
	end
	local screens = {{"The HUD", "hud"}}
	for _, e in ipairs(hud_screens()) do
		screens[#screens + 1] = {NT.entity_label(e), tostring(e.id)}
	end
	ui_utils.dropdown(win, screens, tostring(M.hud_layer()), function(v)
		NT.hud_screen(tonumber(v))
	end, {height = h, fill = true, label = "Screen", name = "hud screen"})
	if desk then
		ui_utils.dropdown(win, HUD_SHAPES, S.hud_shape or "fit", function(v)
			S.hud_shape = v
			log:info("kit editor: the HUD view's shape is " .. v)
		end, {height = h, fill = true, label = "Shape", name = "hud shape"})
	end
end

-- The elements by layer, the HUD's, then each screen's (the screen first);
-- a click selects one, its layer shown
local function hud_list(body)
	local groups = {hud = {}}
	for _, e in ipairs(entities()) do
		local ui = false
		for _, c in ipairs(e.components or {}) do
			ui = ui or NT.is_ui(c.type)
		end
		local l = ui and (M.layer_of(e.id) or "hud")
		if l then
			groups[l] = groups[l] or {}
			table.insert(groups[l], e)
		end
	end
	local function order(e)
		return M.layer_of(e.id) == e.id and -1 or e.id
	end
	local function list(title, l)
		text(body, title, DIM)
		table.sort(l, function(a, b) return order(a) < order(b) end)
		for _, e in ipairs(l) do
			NT.name_item(body, "hud_panel", e, NT.entity_label(e), function()
				local layer = M.layer_of(e.id)
				S.hud_screen = layer ~= "hud" and layer or nil
				M.select(e.id)
				M.hud_picked()
			end, nil, e.id == S.primary)
		end
	end
	list("The HUD", groups.hud)
	for _, s in ipairs(hud_screens()) do
		list("Screen " .. NT.entity_label(s), groups[s.id] or {})
	end
end

function NT.hud_panel_build(key, own)
	local view_y = S.hud_panel_key == key and W.hud_panel and
			S.hud_panel_view.viewPosition.y or 0
	if key ~= S.hud_panel_key then
		log:info("kit editor: the HUD panel shows " .. (key ~= "" and key or "nothing"))
	end
	drop("hud_panel")
	local desk = not NT.sh.on()
	local win = window(desk and magic.HA_RIGHT or magic.HA_LEFT, magic.VA_TOP, 0, 0)
	win.visible = true
	W.hud_panel = win
	hud_pickers(win, desk)
	local view = win:CreateChild("ScrollView")
	local body = view:CreateChild("UIElement")
	body:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	NT.names_list("hud_panel", view)
	if key ~= "" then
		NT.hud_panel_body(body, own)
	else
		text(body, desk and "Click a HUD element in the frame" or
				"Tap a HUD element in the world", DIM)
	end
	if desk then
		hud_list(body)
	end
	view:SetStyleAuto()
	view:SetFocusMode(magic.FM_NOTFOCUSABLE)
	view.scrollBarsAutoVisible = false
	view.contentElement = body
	body:SetPosition(0, 0)
	S.hud_panel_h0 = body.height
	-- (the rows' own width, the view's border and a scroll bar's room)
	if desk then
		S.hud_tool_need = math.max(S.hud_tool_need or 0, body.width + 36)
	end
	view:SetFixedSize(1, 1)
	S.hud_panel_view, S.hud_panel_key = view, key
	NT.hud_panel_fit(view)
	view.viewPosition = magic.IntVector2(0, view_y)
end

-- Its height the body's, at most the screen's, the rest scrolled. A field's
-- warning grows the body and a layout never shrinks it again by itself: asked
-- to, while it is over the height it was built at
function NT.hud_panel_fit(view)
	local body = view.contentElement
	if body.height > S.hud_panel_h0 then
		body.height = 1
	end
	-- (the view's clip border, 2 a side: [KIT_LAST_ROW_CLIP])
	local bh = body.height + 4
	-- ([KIT_PHONE_EDITING] stage 4: the touch mode's HUD pane, shell.lua)
	local pr = NT.sh.on() and NT.sh.pane_rect
	local h = pr and math.max(40, math.min(bh, pr[4] - 12)) or 0
	-- ([KIT_LOBBY] the desktop's tool panel the screen's height at the right)
	local win, tw, rh = W.hud_panel, tool_w(), magic.ui.root.height
	if not pr then
		h = math.max(40, rh - view.position.y - 6)
		if win.width ~= tw or win.height ~= rh then
			win:SetFixedSize(tw, rh)
		end
	end
	local tall = h < bh
	local bw = pr and pr[3] - 12 or tw - 12
	if view.height ~= h or view.width ~= bw then
		view:SetScrollBarsVisible(false, tall)
		if not pr then
			body:SetFixedWidth(bw - 4 - (tall and view.verticalScrollBar.width + 4 or 0))
		end
		view:SetFixedSize(bw, h)
	end
	local line = not pr and string.format("kit editor: the HUD tool panel %dx%d, " ..
			"the frame %s", tw, rh, table.concat(NT.hud_frame() or {}, " "))
	if line and line ~= S.hud_frame_said then
		S.hud_frame_said = line
		log:info(line)
	end
end

-- [KIT_LOBBY] Round the frame, the rest of the room: dark bars, under the HUD
-- and the editor's panels (a client drawing the world whole, a check's,
-- still shows the frame's alone)
local function hud_bars(f)
	S.hud_bars = S.hud_bars or {}
	local root = magic.ui.root
	local aw = f and root.width - tool_w() or 0
	local rects = f and {{0, 0, aw, f[2]},
		{0, f[2] + f[4], aw, root.height - f[2] - f[4]},
		{0, f[2], f[1], f[4]}, {f[1] + f[3], f[2], aw - f[1] - f[3], f[4]}} or {}
	for i = 1, 4 do
		local b, r = S.hud_bars[i], rects[i]
		if not b and r then
			b = root:CreateChild("BorderImage")
			b.color = magic.Color(0.1, 0.1, 0.11)
			b.priority = -1200
			b.bringToFront = false
			b.enabled = false
			S.hud_bars[i] = b
		end
		if b then
			b.visible = r ~= nil and r[3] > 0 and r[4] > 0
			if b.visible then
				b:SetPosition(r[1], r[2])
				b:SetFixedSize(r[3], r[4])
			end
		end
	end
end

-- The frame in pixels {x, y, w, h} (apply_viewport's), nil with none
function NT.hud_frame_px()
	local f = NT.hud_frame()
	if not f then
		return nil
	end
	local sc = magic.ui.scale
	return {math.floor(f[1] * sc + 0.5), math.floor(f[2] * sc + 0.5),
		math.max(1, math.floor(f[3] * sc + 0.5)),
		math.max(1, math.floor(f[4] * sc + 0.5))}
end

-- Up to date with the view and the selection; rebuild: its values too.
-- ([KIT_LOBBY] in the HUD view always: the desktop's tool panel, the touch
-- shell's pane with its screen picker)
function NT.hud_panel(rebuild)
	local on = S.view == "hud" and E.editing
	hud_bars(on and NT.hud_frame())
	-- builtin/accounts' Server button (the top right) away meanwhile: the
	-- tool panel's head is there
	local sb = not NT.sh.on() and magic.ui.root:GetChild("accounts: server button")
	if sb and on and sb.visible then
		sb.visible, S.hud_server_hidden = false, true
	elseif sb and not on and S.hud_server_hidden then
		sb.visible, S.hud_server_hidden = true, nil
	end
	if not on then
		if W.hud_panel then
			drop("hud_panel")
			S.hud_panel_view, S.hud_panel_key = nil, nil
			log:info("kit editor: the HUD panel closed")
		end
		return
	end
	local x, own
	if not S.hud_panel_off and M.hud_selected_rect then
		local a, _, _, _, o = M.hud_selected_rect()
		x, own = a, o
	end
	local key = not x and "" or own and "own:" .. own or tostring(S.primary)
	-- (not under an open dropdown, its popup lost: once it closes)
	if ui_utils.dropdown_open() and W.hud_panel then
		S.hud_rebuild = S.hud_rebuild or rebuild or key ~= S.hud_panel_key
		rebuild, key = false, S.hud_panel_key
	elseif S.hud_rebuild then
		rebuild, S.hud_rebuild = true, nil
	end
	if rebuild or not W.hud_panel or key ~= S.hud_panel_key then
		NT.hud_panel_build(key, own)
	end
	NT.hud_panel_fit(S.hud_panel_view)
end

-- A touchscreen's keys ([FP_TOUCH] 4): Undo, Delete and Escape's Cancel, at
-- the lower right
local function touch_bar()
	drop("touch")
	-- ([KIT_PHONE_EDITING] the touch mode's are its UI half's, shell.lua)
	if not E.editing or not S.touch or NT.sig() or NT.sh.on() then
		return
	end
	local b = window(magic.HA_RIGHT, magic.VA_BOTTOM, -8, -8, true)
	W.touch = b
	button(b, "Undo", function() send({op = "undo"}) end)
	button(b, "Delete", function() M.delete_selected() end)
	button(b, "Cancel", function() M.escape() end)
end

-- [KIT_EDIT_MODE_FPS] Whether the left panel shows nothing a refresh for why
-- changes: a selection ("select") or a state ("state", NT.state_changed its
-- keys) leave the Place tab as it is (17 ms to build again)
local function palette_stays(why)
	if not W.palette or not why or NT.tab() ~= "Place" or S.tab == "New" then
		return false
	end
	if why == "select" then
		return true
	end
	local c = NT.state_changed or {}
	return why == "state" and not (c.palette or c.prefabs or c.names or c.editing or
			c.can_edit)
end

-- Every panel drawn again ([KIT_EDIT_MODE_FPS] why: "select" or "state", what
-- stays the same not: the bar unless what it shows changed)
refresh = function(why)
	local bar = rebuild_bar(true) ~= false
	if bar or not palette_stays(why) then
		palette()
	end
	touch_bar()
	inspector_window(why == "state")
	NT.hud_panel(true)
	NT.sg.refresh()
	people()
	show_log()
end

-- [KIT] stage 4l: an entity's cost, the last few seconds' share of Kit's
-- budget its components spent
function M.cost_line(id)
	local ents = E.costs and E.costs.entities
	if not ents then
		return "Cost: measuring"
	end
	local c = tonumber(ents[tostring(id)]) or 0
	return string.format("Cost: %.2f%% of Kit's budget", c)
end

-- The selected entity's log ([KIT] stage 4d): its c:log lines and Kit's
-- about it, its last ones, below on the right. Rebuilt alone as it grows
show_log = function()
	drop("log")
	-- ([KIT_PHONE_EDITING] the touch mode's at the inspector's foot,
	-- build_inspector: the phone test of 2026-11-12 found a Log pane of its
	-- own mostly empty. Not while a field is typed in, which it would lose)
	local lines = E.editing and not NT.sig() and S.primary and
			E.logs[S.primary] or {}
	if NT.sh.on() then
		local f = magic.ui.focusElement
		if W.inspector and lines[#lines] ~= S.log_last and
				not (f and f:GetTypeName() == "LineEdit") then
			build_inspector()
		end
		return
	end
	if #lines == 0 then
		return
	end
	-- Beside the inspector, not over its lower rows. A narrow screen has no
	-- room beside it: none while the inspector is open there
	-- ([KIT_ROOT_LEFTOVERS]: at 1000x500 it covered the inspector's rows and
	-- its scrollbar)
	local ins = W.inspector and W.inspector.visible
	if ins and narrow() and not NT.sh.on() then
		return
	end
	local lw = window(magic.HA_RIGHT, magic.VA_BOTTOM,
			ins and -(W.inspector.width + 20) or -10,
			W.touch and -(W.touch.height + 16) or -50)
	W.log = lw
	log_rows(lw, lines)
end

-- Below at the left, out of the view's way ([KIT_EDITOR_PANELS]: the
-- builders' panel, small): the server's state, a refusal, the builds the
-- last End discarded, who edits and who may. Rebuilt alone as the
-- builders move (the inspector being typed in is left as it is)
people = function(into)
	if into then
		return people_rows(into)
	end
	drop("people")
	-- [KIT_SIGNALS_VIEW] A refusal over the table; the rest not in that view
	if NT.sig() then
		return NT.sg.status()
	end
	-- ([KIT_PHONE_EDITING] the touch mode's: Tools' last section, made again
	-- as what it shows changes, people_key)
	if NT.sh.on() then
		return rebuild_bar(true)
	end
	-- A narrow screen's panel opened is where it was
	if not E.editing or (narrow() and not folded("palette")) then
		return
	end
	-- [KIT_PHONE_EDITING] Under a narrow screen's open inspector only a
	-- refusal, its lower rows kept clear of it (fit_inspector)
	-- simplified: the builders and the rest come back as the inspector folds
	local slim = narrow() and W.inspector ~= nil and W.inspector.visible
	if slim and E.status == "" then
		return
	end
	local b = window(magic.HA_LEFT, magic.VA_BOTTOM, 10, -50)
	W.people = b
	b.maxWidth = NT.cap_w(20) or b.maxWidth
	b.clipChildren = true
	if slim then
		text(b, E.status, WARN)
		return
	end
	people_rows(b)
end

-- What the builders' box shows, for the touch mode's Tools to be made again
-- by (bar_key)
people_key = function()
	local t = {tostring((E.session or {}).kind), tostring(E.persistent),
		tostring(E.running), tostring(E.status), tostring(S.under),
		tostring(E.choose)}
	local names = {}
	for name in pairs(E.discarded) do
		names[#names + 1] = name
	end
	table.sort(names)
	for _, n in ipairs(names) do
		t[#t + 1] = n .. " " .. tostring(E.discarded[n])
	end
	for _, bd in ipairs(E.builders or {}) do
		t[#t + 1] = table.concat({tostring(bd.name), tostring(bd.color),
			tostring(bd.you), tostring(bd.sel)}, " ")
	end
	for _, p in ipairs(E.state and E.state.admin and E.state.people or {}) do
		t[#t + 1] = table.concat({tostring(p.name), tostring(p.admin),
			tostring(p.builder), tostring(p.guest), tostring(p.away)}, " ")
	end
	return table.concat(t, "\1")
end

-- The builders' box's rows, into b
people_rows = function(b)
	-- (the touch mode's Tools: wrapped to the pane; a longer line widened
	-- the scroll's body, and the rows over it ran off the pane)
	local function para(s, c)
		local t = text(b, s, c)
		if NT.sh.on() then
			t:SetWordwrap(true)
			t:SetFixedWidth((NT.sh.pane_w() - 36) / S.font)
		end
	end
	para((E.session or {}).kind == "bench" and "Only Save changes the prefab" or
			E.persistent and "Edits change the world" or E.running and
			"Running: edits change the start and the round" or
			"Ended: edits change the start", DIM)
	if E.status ~= "" then
		para(E.status, WARN)
	end
	if S.under and find(S.under) then
		para("New entities go under " .. S.under .. " (its inspector's " ..
				"Place under this)", DIM)
	end
	-- The builds the last End discarded, to keep until the next Run: all,
	-- or by player ("Choose...")
	local names = {}
	for name in pairs(E.discarded) do
		names[#names + 1] = name
	end
	table.sort(names)
	if #names > 0 and not E.running then
		local list = {}
		for _, name in ipairs(names) do
			list[#list + 1] = name .. " " .. tostring(E.discarded[name])
		end
		local dr = row(b)
		label(dr, "Builds discarded at End: " .. table.concat(list, ", "))
		button(dr, "Keep them", function()
			send({op = "keep"})
		end)
		button(dr, E.choose and "Done" or "Choose...", function()
			E.choose = not E.choose
			people()
		end)
		for _, name in ipairs(E.choose and names or {}) do
			local cr = row(b)
			label(cr, name .. ": " .. tostring(E.discarded[name]) .. " cells", 140)
			button(cr, "Keep " .. name .. "'s", function()
				send({op = "keep", names = {name}})
			end)
		end
	end
	-- The builders with the tools on, each by a blob in their colour (user,
	-- 2026-10-31: coloured text reads as a meaning, red as an error;
	-- Hearth's larger blob) and the text plain
	for _, bd in ipairs(E.builders) do
		local br = row(b)
		local dot = text(br, "●", color(bd.color, DIM))
		dot:SetFixedWidth(dot.minWidth)
		text(br, "Builder: " .. tostring(bd.name) .. (bd.you and " (you)" or
				"") .. ((tonumber(bd.sel) or 0) > 0 and ", on " .. bd.sel or "")
				):SetTextAlignment(magic.HA_LEFT)
	end
	-- The admin's: who here may edit
	for _, p in ipairs(E.state and E.state.admin and E.state.people or {}) do
		local pr = row(b)
		label(pr, p.name .. (p.admin and ": admin" or p.guest and ": guest" or
				"") .. (p.away and " (away)" or ""), 100)
		if not p.admin and not p.guest then
			button(pr, p.builder and "Builder: yes" or "Builder: no", function()
				send({op = "builder", name = p.name, on = not p.builder})
			end)
		end
	end
end

-- The selection: a click's, Shift's adding or taking out, a box's
-- [KIT_HUD_WALK_ONLY] The HUD is the Walk view's: to choose a UI component
-- is to go there.
-- simplified: kit/ui_* by name; kit/flag and kit/arena declare a ui too but
-- stand in the world, and so would a builder's type (no way to say yet)
function NT.walk_for_ui(ui)
	if ui and (S.view == "2d" or S.view == "3d") then
		set_view("walk")
	end
end

function NT.is_ui(t)
	return type(t) == "string" and t:sub(1, 7) == "kit/ui_"
end

function NT.palette_chosen(item)
	local ui = NT.is_ui(item.type)
	for _, n in ipairs(item.prefab and E.state.prefabs_ui or {}) do
		ui = ui or n == item.prefab
	end
	NT.walk_for_ui(ui)
end

local function select(id, add, by_tab)
	-- (4z37h) the inspector left with edits not applied: asked first
	if not add and S.primary and S.primary ~= id and M.ask_unapplied(
			S.primary, function() select(id, add, by_tab) end) then
		return
	end
	if not add then
		S.sel = {}
	end
	local out = false
	if id then
		if add and S.sel[id] then
			S.sel[id] = nil
			out = true
			if S.primary == id then
				S.primary = next(S.sel)
			end
		else
			S.sel[id] = true
			S.primary = id
			-- (the touch shell's pane follows a selection made again too)
			NT.sh.was_primary = nil
			if not by_tab then
				touch(id)
			end
		end
	elseif not add then
		S.primary = nil
	end
	local e = id and find(id)
	local n = #sel_ids()
	log:info("kit editor: " .. (out and "took out " or "selected ") ..
			tostring(id or "none") .. " (" .. tostring(e and e.name) .. ")" ..
			(n > 1 and ", " .. n .. " in the selection" or ""))
	-- (not while Tab goes through them, nor a click adding to a selection)
	if e and not add and not by_tab then
		for _, c in ipairs(e.components or {}) do
			NT.walk_for_ui(NT.is_ui(c.type))
			-- [KIT_PARAM_CATEGORIES] one chosen in the list too
			if NT.is_ui(c.type) and (S.view == "walk" or S.view == "hud") then
				S.param_cat = "hud"
			end
		end
	end
	focus()
	refresh("select")
end
M.select = function(id, add)
	select(id, add)
end

-- The context menu ([KIT] stage 4e2): an entity's, a right click's or a
-- long press's, for the selection when it is in it
local function close_menu()
	drop("ctx")
end

-- A menu at x, y (UI units), kept on the screen whole. entries: a string is a
-- dim line, {text, fn} a button that closes the menu and calls fn
function NT.menu(entries, x, y)
	close_menu()
	local w = window(magic.HA_LEFT, magic.VA_TOP, x, y)
	W.ctx = w
	w.priority = 10
	ui_utils.dim_behind(w, "kit menu")
	for _, en in ipairs(entries) do
		if type(en) == "string" then
			text(w, en, DIM)
		else
			-- (named "menu <label>": the Place tab's button reads as the
			-- palette menu's Place, a drive's click by name tells them apart)
			button(w, en[1], function()
				close_menu()
				en[2]()
			end):SetName("menu " .. en[1])
		end
	end
	local rw, rh = magic.ui.root.width, magic.ui.root.height
	w:SetPosition(math.max(0, math.min(x, rw - w.width)),
			math.max(0, math.min(y, rh - w.height)))
end

-- A press on a panel, past the menu, closes it (in the Signals view
-- SG.pressed's). A press on the view has its own: it closes the menu and
-- is swallowed
function NT.menu_press(mx, my)
	local sc = magic.ui.scale
	if W.ctx and not NT.sig() and not inside(W.ctx, mx / sc, my / sc) then
		close_menu()
	end
end

function M.delete_selected()
	for _, id in ipairs(sel_ids()) do
		local e, is_made = find(id)
		-- [KIT_NESTING] one under another selected goes with it
		if e and not is_made and not NT.under_one_of(e, S.sel) then
			send({op = "delete", id = id})
		end
	end
end

-- [KIT_PREFAB_VOXELS] The voxel box (the Box tool's two corners) as
-- the server takes it, or nil
local function vbox()
	local b = S.vbox
	if not b or not b.a or not b.b then
		return nil
	end
	return {b.a[1], b.a[2], b.a[3], b.b[1], b.b[2], b.b[3]}
end

-- A dialog's window, W.dialog: on the desktop centred, its form and
-- buttons in it. ([KIT_PHONE_EDITING] stage 4) The touch mode's dialog pane
-- (shell.lua), title its "..." entry: its buttons' row first (above a
-- keyboard) and the form after it in a view that scrolls. Returns where the
-- form goes and the buttons' row (nil: one made after the form)
local function dialog(title, width)
	drop("dialog")
	local w
	if NT.sh.on() then
		w = window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
		W.dialog = w
		NT.sh.dialog_title = title
		local br = row(w)
		br:SetName("dialog buttons")
		return NT.sh.scroll(w), br
	end
	w = window(magic.HA_CENTER, magic.VA_CENTER, 0, 0)
	W.dialog = w
	w.priority = 10
	-- (shown in the HUD view too, which window() hides: the unapplied
	-- edits' ask of a click on the frame was there unseen, a click's next
	-- press its Cancel)
	w.visible = true
	ui_utils.dim_behind(w, "kit dialog " .. tostring(title))
	if width then
		w:SetFixedWidth(math.min(width, magic.ui.root.width / S.font - 16))
	end
	return w, nil
end

local function prefab_dialog(ids)
	local w, br = dialog("Make a prefab")
	-- [KIT_PREFAB_VOXELS] the Box tool's voxels too, their air replacing
	-- what is there or not
	local box = vbox()
	text(w, #ids == 0 and box and "Make a prefab of the box's voxels" or
			"Make a prefab of " .. #ids .. (#ids == 1 and " entity" or
			" entities") .. (box and " and the box's voxels" or ""))
	local r = row(w)
	label(r, "Prefab name:")
	edit(r, E.prefab_name, function(s)
		E.prefab_name = s
	end):SetName("prefab name")
	if box then
		button(row(w), "Air replaces: " .. (E.prefab_air and "on" or "off"),
				function()
			E.prefab_air = not E.prefab_air
			prefab_dialog(ids)
		end, E.prefab_air)
	end
	br = br or row(w)
	button(br, "Save prefab", function()
		send({op = "save_prefab", ids = #ids > 0 and ids or nil,
			box = box, air = box and (E.prefab_air or false) or nil,
			name = E.prefab_name})
		drop("dialog")
	end)
	button(br, "Cancel", function()
		drop("dialog")
	end)
end

M.prefab_dialog = prefab_dialog

-- (4z37h) The inspector left (another selection, none, play mode) with an
-- entity's edits not applied (E.pending: fields, a points list typed):
-- Save (applied), Discard or Cancel, then go() for the first two. False
-- (go not called) when there is nothing to ask of. The user's: "asking
-- with a dialog whether to save or discard when leaving the inspector"
function M.ask_unapplied(id, go)
	local e = find(id)
	local keys, n = {}, 0
	for key, t in pairs(E.pending) do
		local kid = tonumber(tostring(key):match("^(%d+)/"))
		if kid == id and next(t) then
			keys[#keys + 1] = key
			for _ in pairs(t) do
				n = n + 1
			end
		end
	end
	if not e or n == 0 then
		return false
	end
	local function done(save)
		drop("dialog")
		for _, key in ipairs(keys) do
			local ci = tonumber(key:match("/(%d+)$"))
			local c = ci and (e.components or {})[ci]
			if save and c then
				NT.apply_params(e, ci, type_of(c.type).params or {})
			end
			E.pending[key] = nil
		end
		log:info("kit editor: unapplied edits of " .. id ..
				(save and " saved" or " discarded"))
		go()
	end
	local w, br = dialog("Unapplied edits")
	text(w, NT.entity_label(e) .. ": " ..
			n .. (n == 1 and " edit" or " edits") .. " not applied")
	br = br or row(w)
	button(br, "Save", function() done(true) end):SetName("unapplied save")
	button(br, "Discard", function() done(false) end):SetName("unapplied discard")
	button(br, "Cancel", function()
		drop("dialog")
		log:info("kit editor: unapplied edits of " .. id .. " kept")
	end):SetName("unapplied cancel")
	log:info("kit editor: unapplied edits of " .. id .. ": " .. n .. " asked")
	return true
end

-- [KIT_SCENES] The scene edited switched (the server takes the builder
-- there), and a new one made: its World the current one's copied, or none
-- ([KIT_NO_WORLD]: no kit/terrain, no ground)
function M.switch_scene(name)
	log:info("kit editor: to the scene " .. tostring(name))
	send({op = "scene", name = name})
end

function M.new_scene(name, copy, under)
	log:info("kit editor: a new scene " .. tostring(name) ..
			(copy and ", its World copied" or ", no World") ..
			((under or "") ~= "" and ", under " .. under or ""))
	send({op = "new_scene", name = name, copy = copy and true or false,
		parent = under or ""})
end

-- [KIT_SCENE_TREE] The scenes, each before those under it: {name, id, up
-- (the scene it is under, "" the root), depth}
function M.scene_rows()
	local st = E.state or {}
	if type(st.scene_tree) == "table" then
		return st.scene_tree
	end
	local r = {}
	for _, n in ipairs(st.scenes or {}) do
		r[#r + 1] = {name = n, id = 0, up = "", depth = 0}
	end
	return r
end

-- A scene's path in the tree: "racing/t1" ("t1" under "racing")
function M.scene_label(s)
	local up = {}
	for _, o in ipairs(M.scene_rows()) do
		up[o.name] = o.up
	end
	local path, n = s.name, s.up
	for _ = 1, 64 do
		if (n or "") == "" then
			break
		end
		path, n = n .. "/" .. path, up[n]
	end
	return path
end

function M.scene_tree_key()
	local k = {}
	for _, s in ipairs(M.scene_rows()) do
		k[#k + 1] = s.name .. "<" .. tostring(s.up)
	end
	return table.concat(k, "\1")
end

-- [KIT_SCENE_TREE] (none, an empty scene: [KIT_NO_WORLD], the new scene
-- empty as the user asked of 4z23)
E.scene_name = E.scene_name or ""
E.scene_copy = E.scene_copy == true
E.scene_under = E.scene_under or ""
function M.scene_dialog()
	local w, br = dialog("New scene")
	text(w, "A new scene, with its own World and entities")
	local r = row(w)
	label(r, "Scene name:")
	edit(r, E.scene_name, function(s)
		E.scene_name = s
	end):SetName("scene name")
	button(row(w), E.scene_copy and "World: a copy of " .. current_scene() ..
			"'s" or "World: none (empty, no ground)", function()
		E.scene_copy = not E.scene_copy
		M.scene_dialog()
	end, E.scene_copy)
	-- [KIT_SCENE_TREE] the scene it goes under, the root first, each
	-- click the next
	local unders, at = {""}, 1
	for _, s in ipairs(M.scene_rows()) do
		unders[#unders + 1] = s.name
		if s.name == E.scene_under then
			at = #unders
		end
	end
	E.scene_under = unders[at]
	button(row(w), E.scene_under == "" and "Under: the root (top level)" or
			"Under: " .. E.scene_under, function()
		E.scene_under = unders[at % #unders + 1]
		M.scene_dialog()
	end):SetName("scene under")
	br = br or row(w)
	button(br, "Make scene", function()
		M.new_scene(E.scene_name, E.scene_copy, E.scene_under)
		drop("dialog")
	end)
	button(br, "Cancel", function()
		drop("dialog")
	end)
end

-- [KIT_SCENE_PACKAGES] A scene package added (the server's kit:scene):
-- from a file the builder picks (the zip sent, picked_file() polled in
-- editor_input.lua), or from the New tab's list of the Aittas' (fetched,
-- its signature sent with it), the latter after a yes where it is made
-- for another game
-- ([KIT_SCENE_TREE] under: the scene it goes under, "" or none the root)
function M.add_scene_file(under)
	S.scene_pick_under = under or ""
	log:info("kit editor: add a scene from a file" .. (S.scene_pick_under ~= ""
			and " under " .. S.scene_pick_under or ""))
	S.scene_pick = buildat.pick_file(".zip")
end

function M.add_scene(p)
	local function go()
		drop("dialog")
		E.status = "Fetching the scene " .. tostring(p.label) .. "..."
		log:info("kit editor: fetching the scene " .. p.key)
		people()
		-- [KIT_SERVER_PUBLISH] the server fetches it (a kit:scene answer)
		if p.server then
			return send({op = "aitta_install", kind = "scene", key = p.key,
				aitta = p.aitta})
		end
		aitta.kit_fetch(p.key, function(list, why)
			if not list or not list[1] then
				E.status = "Not added: " .. tostring(why)
				log:info("kit editor: " .. E.status)
				return people()
			end
			log:info("kit editor: sending the scene " .. p.key .. " " ..
					list[1].version)
			buildat.send_packet("kit:scene", list[1].aitta .. "\0" .. list[1].data)
		end, "scene")
	end
	local game = E.state and E.state.game or ""
	if p.game == game then
		return go()
	end
	log:info("kit editor: the scene " .. p.key .. " is made for " ..
			tostring(p.game) .. ", this project " .. game)
	local w, br = dialog("Add a scene")
	text(w, "Add " .. tostring(p.title ~= "" and p.title or p.name) ..
			"? It is made for " .. tostring(p.game) .. ": its types may differ")
	br = br or row(w)
	button(br, "Add anyway", go)
	button(br, "Cancel", function()
		drop("dialog")
	end)
end

-- [KIT_SCENE_ADD_LIVE] The scenes: each listed or not (its kit/scene_info,
-- for the players' list), and removed (one undo; the server refuses one
-- with players on it, and the one the builder is in; [KIT_SCENES_REMOVE_TIP]
-- the first, one with scenes under it and the builder's own a dimmed Remove
-- saying why)
-- ([KIT_SCENE_TREE] indented as they are under each other; Move... puts
-- one under another, Add here... adds a scene package under it)
function M.scenes_dialog()
	local w, br = dialog("Scenes", 600)
	local listed = {}
	for _, n in ipairs(E.state and E.state.listed or {}) do
		listed[n] = true
	end
	-- (for a drive: each under the one before it with a ">" a level)
	local shown, under = {}, {}
	for _, s in ipairs(M.scene_rows()) do
		shown[#shown + 1] = string.rep(">", tonumber(s.depth) or 0) .. s.name
		under[s.up or ""] = true
	end
	log:info("kit editor: the Scenes window: " .. table.concat(shown, ", "))
	-- (columns: each cell as wide as its column's widest, the name's with
	-- its indent, so the buttons line up; the touch mode's panes stretch
	-- the buttons again)
	local cols = {}
	local function cell(i, e, indent)
		cols[i] = cols[i] or {}
		table.insert(cols[i], {e = e, indent = indent or 0})
		return e
	end
	-- (4z37i) a phone's: each scene's buttons on a row under its name (they
	-- ran off the right edge)
	local two, removes = narrow() or NT.sh.on(), {}
	for _, s in ipairs(M.scene_rows()) do
		local n = s.name
		local r = row(w)
		-- (the font's spaces too narrow to indent by)
		local depth = math.min(tonumber(s.depth) or 0, 8)
		if depth > 0 then
			r:CreateChild("UIElement"):SetFixedWidth(20 * depth)
		end
		-- (4z37h) the name a thing to pick: to that scene, the one edited
		-- selected
		local nb, nt = button(r, n .. (listed[n] and " (listed)" or
				" (not listed)"), function()
			drop("dialog")
			if n ~= current_scene() then
				M.switch_scene(n)
			end
		end)
		ui_utils.selectable(nb, nt, n == current_scene())
		nb:SetName("scene " .. n)
		cell(1, nb, depth > 0 and 20 * depth + 4 or 0)
		if two then
			r = row(w)
			-- (simplified: a deeper scene's buttons as a third level's; the
			-- name above says where it is)
			if depth > 0 then
				r:CreateChild("UIElement"):SetFixedWidth(10 * math.min(depth, 3))
			end
		end
		-- (button() returns its Text too: one value into cell)
		cell(2, (button(r, listed[n] and "Unlist" or "List", function()
			log:info("kit editor: " .. (listed[n] and "unlist " or "list ") .. n)
			send({op = "list_scene", name = n, on = not listed[n]})
			drop("dialog")
		end))):SetName("list " .. n)
		cell(3, (button(r, "Move...", function()
			M.scene_move_dialog(s)
		end))):SetName("move " .. n)
		if E.state.can_make_scenes then
			cell(4, (button(r, "Add here...", function()
				drop("dialog")
				M.add_scene_file(n)
			end))):SetName("add under " .. n)
		end
		-- [KIT_SCENES_REMOVE_TIP] One that cannot go: dimmed, its click
		-- nothing, why on a pointer's rest or a finger held (Kit's tip,
		-- signals.lua); the server's other refusals (a player on it) its own
		local why = (n == E.state.world_scene and "The first scene is always kept")
				or (under[n] and "Has scenes under it") or (n == current_scene()
				and "The scene you're editing: switch to another first") or nil
		local b, t = button(r, "Remove", function()
			if why then
				return
			end
			log:info("kit editor: remove the scene " .. n)
			send({op = "remove_scene", name = n})
			drop("dialog")
		end)
		b:SetName("remove " .. n)
		removes[#removes + 1] = b
		if why then
			t:SetColor(DIM)
			NT.sg.tip(b, "remove " .. n, why, "dialog")
		end
	end
	for _, c in pairs(cols) do
		local most = 0
		for _, x in ipairs(c) do
			most = math.max(most, x.e.minWidth + x.indent)
		end
		-- (fixed: the window's room spread over the cells moved them a
		-- pixel or three a row)
		for _, x in ipairs(c) do
			x.e:SetFixedWidth(most - x.indent)
		end
	end
	-- (4z37i) a scene package from a file at the root (each row's Add
	-- here... under it), the selected one (the one edited) as a file or
	-- published: the palette's New tab's
	local cur = current_scene()
	local r = row(w)
	if E.state.can_make_scenes then
		button(r, "Import a scene...", function()
			drop("dialog")
			M.add_scene_file("")
		end):SetName("import scene")
		-- [KIT_SCENE_DUPLICATE] the selected one copied beside it (the
		-- server takes the builder to the copy)
		if (E.state.project or "") ~= "" then
			button(r, "Duplicate " .. cur, function()
				drop("dialog")
				log:info("kit editor: duplicate the scene " .. cur)
				send({op = "duplicate_scene", name = cur})
			end):SetName("duplicate scene")
		end
	end
	if (E.state.project or "") ~= "" then
		r = two and row(w) or r
		button(r, "Export " .. cur, function()
			M.export_scene(cur)
		end):SetName("export scene")
		button(r, "Publish " .. cur .. "...", function()
			drop("dialog")
			M.publish_scene(cur)
		end):SetName("publish selected scene")
	end
	br = br or row(w)
	button(br, "Close", function()
		drop("dialog")
	end)
	-- (for a drive: the rows' width to each row's last, a Remove, and the
	-- room, the window's or the touch pane's, in UI units; the touch pane
	-- is sized after this, so its room the pane's less its view's border:
	-- no scroll bar, scrollBarsAutoVisible off)
	local need = 0
	for _, b in ipairs(removes) do
		need = math.max(need, b.screenPosition.x + b.width - w.screenPosition.x)
	end
	log:info("kit editor: the Scenes window's rows " .. need .. " wide of " ..
			math.floor(NT.sh.on() and (NT.sh.pane_w() - 12) / S.font or
			math.min(W.dialog.width, magic.ui.root.width) - 6))
end

-- [KIT_SCENE_TREE] A scene put under another (or the root): each it may go
-- under, not itself, one under it or where it is
function M.scene_move_dialog(s)
	log:info("kit editor: the dialog Move " .. s.name)
	local w, br = dialog("Move " .. s.name, 360)
	-- (the scenes under it go with it)
	text(w, "Put " .. s.name .. " under:")
	local function go(id, to)
		log:info("kit editor: the scene " .. s.name .. " under " .. to)
		send({op = "parent", id = s.id, parent = id})
		drop("dialog")
	end
	if s.up ~= "" then
		button(row(w), "The root (top level)", function()
			go(0, "the root")
		end):SetName("under the root")
	end
	local below = {[s.name] = true}
	for _, o in ipairs(M.scene_rows()) do
		if o.name == s.name or below[o.up] then
			below[o.name] = true
		elseif o.name ~= s.up then
			button(row(w), o.name .. (o.up ~= "" and " (under " .. o.up .. ")"
					or ""), function()
				go(o.id, o.name)
			end):SetName("under " .. o.name)
		end
	end
	br = br or row(w)
	button(br, "Cancel", function()
		drop("dialog")
	end)
end

-- What the server left out of an added scene (its links and entity
-- parameters onto entities this project has no one of that name of, its
-- types this project's own were kept over)
function M.scene_added(a)
	local dropped = type(a.dropped) == "table" and a.dropped or {}
	local kept = type(a.kept) == "table" and a.kept or {}
	for _, d in ipairs(dropped) do
		log:info("kit editor: left out: " .. tostring(d))
	end
	if #dropped == 0 and #kept == 0 and not a.unlisted then
		return
	end
	local w, br = dialog("Scene added", 480)
	local function para(s, c)
		local t = text(w, s, c)
		t:SetWordwrap(true)
		t:SetFixedWidth(NT.sh.on() and (NT.sh.pane_w() - 36) / S.font or 460)
	end
	-- [KIT_SCENE_ADD_LIVE] Running: in unlisted
	if a.unlisted then
		para("Added but not listed: try it, then list it (Scenes... in the " ..
				"scene list).")
	end
	para("The scene " .. tostring(a.scene) .. " was added." ..
			(#dropped > 0 and " Left out, as this game has no entity of " ..
			"that name:" or ""))
	for i, d in ipairs(dropped) do
		if i > 12 then
			para("and " .. (#dropped - 12) .. " more (see the log)", DIM)
			break
		end
		para(tostring(d), DIM)
	end
	if #kept > 0 then
		para("Kept this game's own types: " ..
				table.concat(kept, ", "))
	end
	br = br or row(w)
	button(br, "OK", function()
		drop("dialog")
		log:info("kit editor: the scene added closed")
	end)
end

-- ---- [KIT_SERVER_PUBLISH] Publishing as the server (kit.cpp's
-- send_publishing(), which keeps the key, the Aittas and the log): the
-- Server window's Publishing page, an admin's (Workbench's
-- accounts.server_menu adds it), and the editor's Publish entries' "As
-- this server (<author>)" form beside "With my own key" (native; on the
-- web the form alone). NT.pub: info (the server's last word), accounts
-- (the page's module), form, templates (Install a template's list).
-- (A function of its own: this one is at Lua's 200 locals)
NT.pub = {form = {}}
NT.pub_init = function()
local PB = NT.pub
local WEB = buildat.get_env("BUILDAT_PAGE_HTTPS") ~= nil
local LICENCES = {"CC0-1.0", "CC-BY-4.0", "CC-BY-SA-4.0", "MIT",
	"LicenseRef-All-rights-reserved"}

local function publishing(t)
	local s = network.write_json(t)
	log:info("kit editor: publishing " .. s)
	-- (a refusal stays on the page until the next ask: the server's
	-- answer to a refused op comes after it and draws the page again)
	PB.message = nil
	buildat.send_packet("kit:publishing", s)
end
M.publishing = publishing

local function raise(v)
	local a, b, c = tostring(v):match("^(%d+)%.(%d+)%.(%d+)")
	return a and a .. "." .. b .. "." .. (tonumber(c) + 1) or "1.0.0"
end

-- The page: opened from the Server window's entry (accounts, the server
-- asked again), drawn again as the server says more where it is open
function M.publishing_page(accounts)
	PB.accounts = accounts or PB.accounts
	local acc = PB.accounts
	if not acc or acc.server_current() ~= "publishing" then
		return
	end
	if accounts then
		publishing({op = "get"})
	end
	local I = PB.info
	local w = acc.server_open("Publishing as the server")
	if PB.message then
		acc.page_text(w, PB.message, WARN)
	end
	if not I then
		return acc.page_text(w, "Asking the server...", DIM)
	end
	if I.key == "" then
		acc.page_text(w, "The server has no publishing key. Its releases " ..
				"go out under the author name that an Aitta binds the key to. " ..
				"Neither can be changed later.", DIM)
		local a = acc.page_field(w, "Author name (a-z, 0-9, _)")
		a:SetName("publishing author")
		acc.page_button(w, "Make the key", function()
			publishing({op = "keygen", author = a:GetText()})
		end):SetName("publishing keygen")
	else
		acc.page_text(w, "Releases go out as " .. I.author .. ", signed with " ..
				"the server's key (kept on the server, never sent). Bind it on " ..
				"each Aitta below: join the Aitta, log in there, and bind this " ..
				"author name and key.")
		acc.page_field(w, "Author name", false, nil, I.author)
		acc.page_field(w, "Public key", false, nil, I.key):SetName(
				"publishing key")
	end
	acc.page_text(w, "The Aittas the server publishes to and installs from " ..
			"(no others):", DIM)
	-- The whole list goes with each Add and Remove (the server's urls are
	-- origins, default_aitta too: compared as they are)
	local urls, has_default = {}, false
	for _, a in ipairs(I.aittas or {}) do
		urls[#urls + 1] = a.url
		has_default = has_default or a.url == I.default_aitta
	end
	-- simplified: "Bind on <Aitta>..." is said, not a button: a server's
	-- code may not move the user to another server (api.lua refuses it
	-- join_server); the user joins the Aitta from the launcher
	for i, a in ipairs(I.aittas or {}) do
		acc.page_text(w, a.url .. ": " .. (I.key == "" and "no key yet" or
				a.bound == "" and "the key is bound to " .. I.author or
				"Bind on " .. a.url .. "...: join it, log in, and bind the " ..
				"author " .. I.author .. " and the public key above (" ..
				a.bound .. ")"), (I.key == "" or a.bound ~= "") and WARN or
				nil):SetName(
				"publishing aitta " .. a.url)
		acc.page_button(w, "Remove " .. a.url, function()
			local list = {}
			for k, u in ipairs(urls) do
				list[#list + 1] = k ~= i and u or nil
			end
			publishing({op = "aittas", list = list})
		end):SetName("publishing remove " .. a.url)
	end
	local add_default = not has_default and I.default_aitta or "https://"
	local f = acc.page_field(w, "Add an Aitta", false, nil, add_default)
	f:SetName("publishing add aitta")
	acc.page_button(w, "Add", function()
		local list = {}
		for _, u in ipairs(urls) do
			list[#list + 1] = u
		end
		list[#list + 1] = f:GetText():match("^%s*(.-)%s*$")
		publishing({op = "aittas", list = list})
	end):SetName("publishing add aitta button")
	if I.key ~= "" and #(I.aittas or {}) > 0 then
		acc.page_button(w, "Check again", function()
			publishing({op = "check"})
		end)
	end
	-- Who may publish as the server
	acc.page_text(w, "Who may publish as the server (their name goes in " ..
			"each release; an admin always may):", DIM)
	for _, p in ipairs(I.people or {}) do
		local r = acc.page_row(w)
		acc.page_text(r, p.name .. (p.admin and " (admin)" or
				p.builder and " (builder)" or ""))
		if not p.admin then
			acc.page_button(r, p.publisher and "May publish: on" or
					"May publish: off", function()
				publishing({op = "publisher", name = p.name, on = not p.publisher})
			end):SetName("publisher " .. p.name)
		end
	end
	-- [KIT_SERVER_PUBLISH] Install a template from an Aitta...: into New's
	-- Start from
	acc.page_button(w, "Install a template from an Aitta...", function()
		PB.templates = {}
		publishing({op = "templates"})
	end):SetName("publishing templates")
	for _, t in ipairs(PB.templates or {}) do
		local r = acc.page_row(w)
		acc.page_text(r, (t.title ~= "" and t.title or t.name) .. " (" ..
				t.author .. "/" .. t.name .. " " .. t.version .. ", " .. t.aitta .. ")")
		acc.page_button(r, "Install", function()
			publishing({op = "install_template", aitta = t.aitta, key = t.key})
		end):SetName("install template " .. t.name)
	end
	acc.page_text(w, "Published so far (a private log):", DIM)
	local log_rows = I.log or {}
	for i = #log_rows, math.max(1, #log_rows - 19), -1 do
		local l = log_rows[i]
		acc.page_text(w, tostring(l.package) .. " " .. tostring(l.version) ..
				" by " .. tostring(type(l.builder) == "table" and
				l.builder.account) .. " on " .. tostring(l.aitta) .. ", sha256 " ..
				tostring(l.sha256):sub(1, 12), DIM)
	end
	log:info("kit editor: the Publishing page, key " .. (I.key ~= "" and
			"made" or "none") .. ", " .. #(I.aittas or {}) .. " Aittas, " ..
			#log_rows .. " published, add " .. tostring(add_default))
end

-- The form: what "scene" (scene its name), "project" or "prefabs"
function M.server_publish_form(what, scene)
	local F = PB.form
	if F.what ~= what or F.scene ~= scene then
		local pid = function(s)
			s = tostring(s or ""):lower():gsub("[^a-z0-9_]", "_"):sub(1, 40)
			return s
		end
		F.what, F.scene = what, scene
		F.name = what == "scene" and pid(scene) or what == "project" and
				pid(E.state and E.state.project) or pid(E.package_name)
		F.title = ""
	end
	-- (the next of the last published, as the server says it now)
	F.version, F.version_typed = nil, nil
	F.licence = F.licence or LICENCES[1]
	F.description = F.description or ""
	PB.form_open = true
	M.draw_publish_form()
end

function M.draw_publish_form()
	if not PB.form_open then
		return
	end
	local F, I = PB.form, PB.info or {aittas = {}}
	-- The next of the name's last published, until the version is typed
	local function next_of(name)
		return I.last and I.last[name] and raise(I.last[name]) or "1.0.0"
	end
	F.version = F.version or next_of(F.name)
	local bound = {}
	for _, a in ipairs(I.aittas or {}) do
		if a.bound == "" then
			bound[#bound + 1] = a.url
		end
	end
	local found = false
	for _, a in ipairs(bound) do
		found = found or a == F.aitta
	end
	F.aitta = found and F.aitta or bound[1]
	local w, br = dialog("Publish as this server", 520)
	local t = text(w, "Published as " .. tostring(I.author) .. ", by " ..
			tostring(I.you) .. ": your name shows in the release")
	t:SetWordwrap(true)
	t:SetFixedWidth(NT.sh.on() and (NT.sh.pane_w() - 36) / S.font or 500)
	local version, setting
	local function field(l, k, on_text)
		local r = row(w)
		label(r, l)
		local e = edit(r, F[k], function(s)
			F[k] = s
			if on_text then
				on_text(s)
			end
		end)
		e:SetName("publish " .. k)
		return r, e
	end
	field("Name:", "name", function(s)
		if not F.version_typed then
			setting = true
			version:SetText(next_of(s))
			setting = false
		end
	end)
	local vr
	vr, version = field("Version:", "version", function()
		F.version_typed = F.version_typed or not setting
	end)
	button(vr, "Raise the version", function()
		F.version = raise(F.version)
		M.draw_publish_form()
	end)
	if F.what ~= "prefabs" then
		field("Title (empty: unchanged):", "title")
	end
	button(row(w), "Licence: " .. F.licence, function()
		for i, l in ipairs(LICENCES) do
			if l == F.licence then
				F.licence = LICENCES[i % #LICENCES + 1]
				break
			end
		end
		M.draw_publish_form()
	end):SetName("publish licence")
	field("Description:", "description")
	button(row(w), "Aitta: " .. tostring(F.aitta or "none bound"), function()
		for i, a in ipairs(bound) do
			if a == F.aitta then
				F.aitta = bound[i % #bound + 1]
				break
			end
		end
		M.draw_publish_form()
	end):SetName("publish aitta")
	br = br or row(w)
	button(br, "Publish", function()
		PB.form_open = false
		drop("dialog")
		E.status = "Publishing " .. tostring(F.name) .. " " ..
				tostring(F.version) .. " as the server..."
		people()
		send({op = "server_publish", what = F.what, scene = F.scene,
			name = F.name, version = F.version, license = F.licence,
			description = F.description, title = F.title ~= "" and F.title or nil,
			aitta = F.aitta})
	end):SetName("publish go")
	button(br, "Cancel", function()
		PB.form_open = false
		drop("dialog")
	end)
	log:info("kit editor: the publish form, " .. tostring(F.what) .. " " ..
			tostring(F.name) .. " " .. tostring(F.version) .. " to " ..
			tostring(F.aitta) .. ", " .. F.licence .. ", as " ..
			tostring(I.author) .. " by " .. tostring(I.you))
end

-- A Publish entry: as the server (with the right and a bound key) or with
-- the builder's own key (own: native, where there is one). The server
-- asked first; this goes on when its Aittas have answered
-- (kit:publishing's PB.pending)
function NT.publish_as(what, scene, own)
	-- [KIT_WORKBENCH_WEB_LOCAL] a server in the page publishes nowhere
	if E.state and E.state.no_publish then
		E.status = E.state.no_publish
		log:info("kit editor: " .. E.status)
		return people()
	end
	PB.pending = function()
		local I = PB.info
		local can = I.may and I.key ~= "" and I.bound
		own = not WEB and own or nil
		if not can and own then
			return own()
		end
		if not can then
			E.status = "Here you can publish only as this server, which needs the " ..
					"Host's permission and its key bound on an Aitta (the Publishing page)"
			log:info("kit editor: " .. E.status)
			return people()
		end
		if not own then
			return M.server_publish_form(what, scene)
		end
		local w, br = dialog("Publish")
		log:info("kit editor: publish as: this server (" .. I.author ..
				") or my own key")
		br = br or row(w)
		button(br, "As this server (" .. I.author .. ")", function()
			M.server_publish_form(what, scene)
		end):SetName("publish as server")
		button(br, "With my own key", function()
			drop("dialog")
			own()
		end):SetName("publish own key")
		button(br, "Cancel", function()
			drop("dialog")
		end)
	end
	publishing({op = "get"})
end

buildat.sub_packet("kit:publishing", function(data)
	local a = network.parse_json(data)
	if type(a) ~= "table" then
		return
	end
	PB.info = a
	M.publishing_page()
	local asking = false
	for _, x in ipairs(a.aittas or {}) do
		asking = asking or x.bound == "asking..."
	end
	if PB.pending and (a.bound or not asking) then
		local f = PB.pending
		PB.pending = nil
		f()
	end
end)
buildat.sub_packet("kit:publishing_refused", function(data)
	local a = network.parse_json(data) or {}
	PB.pending = nil
	PB.message = "Refused: " .. tostring(a.why)
	E.status = PB.message
	log:info("kit editor: publishing: " .. PB.message)
	people()
	M.publishing_page()
end)
buildat.sub_packet("kit:server_publish", function(data)
	local a = network.parse_json(data) or {}
	E.status = tostring(a.ok and a.what or a.why)
	log:info("kit editor: " .. E.status)
	people()
end)
-- The server's lists of the Aittas' packages: the New tab's, the
-- Publishing page's templates
buildat.sub_packet("kit:aitta_list", function(data)
	local a = network.parse_json(data)
	if type(a) ~= "table" then
		return
	end
	for _, f in ipairs(a.failed or {}) do
		log:info("kit editor: an Aitta failed: " .. tostring(f))
	end
	local list = {}
	for _, p in ipairs(a.items or {}) do
		p.label = tostring(p.author) .. "/" .. tostring(p.name)
		p.server = true
		p.time = 0
		list[#list + 1] = p
		log:info("kit editor: " .. tostring(a.kind) .. " package " .. p.label ..
				" " .. tostring(p.version) .. " on " .. tostring(p.aitta) ..
				(p.game ~= "" and " for " .. tostring(p.game) or ""))
	end
	if a.kind == "template" then
		PB.templates = list
		return M.publishing_page()
	end
	if a.kind == "kit" then
		E.packages = list
		E.packages_status = #list == 0 and "No Kit packages on the server's " ..
				"Aittas" or nil
	else
		E.scene_packages = list
	end
	if S.tab == "New" then
		palette()
	end
end)
buildat.sub_packet("kit:aitta_install", function(data)
	local a = network.parse_json(data) or {}
	E.status = a.ok and "Installed " .. tostring(a.what) or
			"Not installed: " .. tostring(a.why)
	PB.message = not a.ok and E.status or nil
	log:info("kit editor: " .. E.status)
	people()
	M.publishing_page()
end)
end
NT.pub_init()

-- ---- [KIT_SOUNDS] The project's sounds (sounds.lua's M.sounds)

-- A dropdown's choices: "none" (""), the project's own by name, then
-- Kit's and the packages'; the value too when it names none of them (a
-- deleted one)
function M.sound_choices(value)
	local own, other = {}, {}
	for n, s in pairs(M.sounds or {}) do
		local list = (s.author == "kit" or s.package) and other or own
		list[#list + 1] = n
	end
	table.sort(own)
	table.sort(other)
	local out, has = {{"none", ""}}, value == nil or value == ""
	for _, list in ipairs({own, other}) do
		for _, n in ipairs(list) do
			out[#out + 1] = {n, n}
			has = has or n == value
		end
	end
	if not has and type(value) == "string" then
		out[#out + 1] = {value, value}
	end
	return out
end

-- A form's fields, each of type "sound" a dropdown of sound_choices()
function M.with_sounds(fields, values)
	local out = {}
	for i, f in ipairs(fields) do
		if f.type == "sound" then
			f = {name = f.name, label = f.label, type = "choice",
				choices = M.sound_choices(values[f.name])}
		end
		out[i] = f
	end
	return out
end

-- A name asked (a builder's sound, "<their name>/<name>"), then ok(name)
function NT.sound_name_dialog(title, name, ok)
	local w, br = dialog("Sound name", 360)
	text(w, title)
	local f = {name = name}
	ui_utils.settings_form(w, {{name = "name", type = "text",
		max_length = 64}}, f, function(k, v) f[k] = v end, WIDGETS)
	br = br or row(w)
	button(br, "OK", function()
		drop("dialog")
		ok(f.name)
	end)
	button(br, "Cancel", function()
		drop("dialog")
	end)
end

-- [KIT_ENTITY_NAMES] An entity's name asked, by its name's menu
-- (signals.lua's), sent as the Signals view's Name field sends it
function NT.rename_dialog(e, name)
	local w, br = dialog("Rename", 360)
	text(w, "Rename " .. NT.entity_label(e))
	edit(w, name, function(s)
		name = s
	end):SetName("rename name")
	br = br or row(w)
	button(br, "OK", function()
		drop("dialog")
		log:info("kit editor: renamed " .. e.id .. " to \"" .. name .. "\" by its menu")
		send({op = "rename", id = e.id, name = name})
	end)
	button(br, "Cancel", function()
		drop("dialog")
	end)
end

-- The designer (blip's) on a sound; its Save sends it as name
function NT.design(name, params)
	log:info("kit editor: designing sound " .. name)
	-- ([KIT_PHONE_EDITING] stage 4: the touch mode's controls in the UI half,
	-- the code in the world's rect)
	local sh = NT.sh.on() and NT.sh.ui
	require("buildat/extension/blip").design(params, function(packed)
		send({op = "sound", name = name, params = packed})
	end, sh and {rect = sh, world = NT.sh.world})
end

-- A short name for a copy of `of`, one no sound has: <name>_2, _3...
function NT.copy_name(of)
	local base = tostring(of):match("[^/]*$")
	local taken = {}
	for n in pairs(M.sounds) do
		taken[n:match("[^/]*$")] = true
	end
	local i, cand = 2, base .. "_2"
	while taken[cand] do
		i = i + 1
		cand = base .. "_" .. i
	end
	return cand
end

M.on_sounds(function()
	if E.editing and NT.tab() == "Sounds" then
		palette()
	end
end)

-- The Sounds tab: "New sound..." (a name, then the designer; its Save
-- makes it), then each sound: Play, Edit (the designer; its Save writes
-- it back) and Delete for the project's own, Copy as new for every one
-- (Kit's and a package's are copied, not changed)
function NT.sounds(w)
	button(w, "New sound...", function()
		NT.sound_name_dialog("A new sound of yours", "my_sound", function(n)
			-- blip's own first sound (its pickup)
			NT.design(n, "blip1:AAAAVgDHjZmAAf_f_AAAAf_AAAAf_AAf_f___f_AAAAf_gAwG2s")
		end)
	end)
	local list = M.sound_choices()
	if #list == 1 then
		text(w, "No sounds", DIM)
	end
	for i = 2, #list do
		local n = list[i][2]
		local s = M.sounds[n]
		local own = s.author ~= "kit" and not s.package
		local r = row(w)
		label(r, n .. (own and "" or s.author == "kit" and " (Kit's)" or
				" (a package's)"), 150)
		-- Named for a drive: "sound play <name>"...
		button(r, "Play", function() M.play_sound(n) end):SetName(
				"sound play " .. n)
		if own then
			button(r, "Edit", function() NT.design(n, s.params) end):SetName(
					"sound edit " .. n)
		end
		button(r, "Copy as new", function()
			NT.sound_name_dialog("A copy of " .. n, NT.copy_name(n), function(c)
				send({op = "sound", name = c, params = s.params})
			end)
		end):SetName("sound copy " .. n)
		if own then
			button(r, "Delete", function()
				send({op = "sound_delete", name = n})
			end):SetName("sound delete " .. n)
		end
	end
end

-- ---- [KIT_CUSTOM_TYPES] A custom type's files (api.h): its name, its
-- server part and its client part in multi-line fields (the touch mode's
-- through the field entry mode), Save putting it ("kit:type") and the
-- answer under them: what it did or the error, the version before running
-- on. type_dialog(nil): a new one, from a starter; (name): its files asked
-- first. [KIT_TYPE_EDITOR] Kit's and the packages' types the same, to read:
-- Make a copy makes it a new one. Lua in colours, each field with a scroll
-- bar; the caret's line and column under them; Tab indents (Escape leaves
-- the field); Check tries it without a Save; an error's line gets the caret.
-- [KIT_AI_COPY_GUIDE] "Ask an AI chat..." its page (NT.ai_window()).
-- simplified: no line numbers or search; a file's tabs come as four spaces
-- (the field draws none), and a Save keeps them so
E.type_form = E.type_form or {name = "my_type", source = "", client = "",
	status = ""}
-- What a new type starts from: {name, server part, client part}
NT.TYPE_STARTERS = {
	{"Component", [[
-- A type of this project's: what the file returns (View source on a
-- placed kit/counter and the others for more)
return {
	version = 1,
	about = {group = "Logic", what = "Counts the times it is used.",
		outputs = {used = "Used. Value: how many times."}},
	usable = true,
	look = {shape = "box", size = 0.25, color = "#40c0e0", text = "n"},
	state = {n = {default = 0, shared = true}},
	outputs = {used = "number"},
	on_use = function(c, by)
		c.state.n = c.state.n + 1
		c:log("used by", c:name(by))
		c:emit("used", c.state.n)
	end,
}
]], ""},
	{"Table rules", [[
-- The rules of a board or card game: a component beside kit/table on its
-- entity (mode "order"), which seats the players and sends its outputs
-- here. A player's move on their turn is a point; the target wins.
return {
	version = 1,
	component = true,
	about = {group = "Game", what = "A turn game's rules.",
		inputs = {move = "The player's move: link a kit/button's pressed."}},
	params = {target = {type = "number", default = 5, min = 1, max = 100}},
	state = {
		points = {default = {}, shared = true}, -- by player
		turn = {default = "", shared = true}, -- whose
	},
	inputs = {began = "any", turn = "string", move = "none"},
	on_input = function(c, input, value, by)
		if input == "began" then
			c.state.points = {}
		elseif input == "turn" then
			c.state.turn = value
			c:log("the turn of", c:name(value))
		elseif by == c.state.turn then
			c.state.points[by] = (c.state.points[by] or 0) + 1
			if c.state.points[by] >= c.params.target then
				c:log(c:name(by), "won")
				c:send(c.id, "stop", "over", by)
			else
				c:send(c.id, "done", nil, by)
			end
		end
	end,
}
]], ""},
	{"With a client part", [[
-- A type each player's client draws and hears the clicks of (the client
-- part); here is what everyone shares
return {
	version = 1,
	about = {group = "Game", what = "A tile: a click changes its colour."},
	state = {n = {default = 0, shared = true}},
	on_report = function(c, by, value)
		-- (a player's client sent it: check it before using it)
		if value == "click" then
			c.state.n = c.state.n + 1
		end
	end,
}
]], [[
local kit = require("buildat/module/kit")
local COLORS = {"#40c0e0", "#e0c040", "#e06060"}
local function draw(e)
	kit.shapes(e.node, {{pts = {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}},
		y = 0.05, color = COLORS[e.state.n % #COLORS + 1]}})
end
return {
	on_add = draw,
	on_state = draw,
	on_click = function(e, hit)
		if math.abs(hit.at[1]) < 1 and math.abs(hit.at[3]) < 1 then
			kit.report("click")
			return true
		end
	end,
}
]]},
}
function NT.type_start(i)
	local f, t = E.type_form, NT.TYPE_STARTERS[i]
	f.starter = i
	f.source, f.client = t[2]:gsub("\t", "    "), (t[3]:gsub("\t", "    "))
	f.started, f.started_client = f.source .. f.client, f.client
	f.was = f.source
end
function NT.type_dialog(name)
	local f = E.type_form
	f.existing, f.status, f.ok, f.readonly = name ~= nil, "", true, false
	f.ai, f.err, f.before, f.note, f.replaces = false, nil, nil, nil, nil
	f.answer = ""
	if name then
		f.wish = ""
		f.name, f.source, f.client, f.status = name, "", "", "Reading..."
		buildat.send_packet("kit:type", network.write_json({op = "get",
			name = name}))
	else
		f.name = "my_type"
		NT.type_start(1)
	end
	log:info("kit editor: the type dialog, " .. tostring(name or "new"))
	NT.type_window()
end

-- Lua in colours in the field e; on_at("Line 3 of 20, column 5") as its
-- caret moves (ui_utils.code_field; neither on a client before 0.8.48)
function NT.code_field(e, on_at)
	return ui_utils.code_field and ui_utils.code_field(e, function(line, col, n)
		on_at("Line " .. line .. " of " .. n .. ", column " .. col)
	end)
end

-- [KIT_CRAG_PLAYTEST_1] The whole window (its room divided by the text
-- size, as the panels' is): the client part left of the server part where
-- both are about 80 characters wide, else one at a time under the tabs
-- Client and Server (f.tab). simplified: a tab rebuilds the window, so the
-- field left loses its cursor; the touch mode's pane always has the tabs
function NT.type_window()
	local f = E.type_form
	if f.ai then
		return NT.ai_window()
	end
	local touch = NT.sh.on()
	local rw = math.floor(magic.ui.root.width / S.font) - 16
	local w, br = dialog(f.readonly and "Source" or f.existing and "Edit type"
			or "New type", rw)
	f.win = W.dialog
	text(w, f.readonly and f.name .. ", to read" or f.existing and
			"The game's type " .. f.name or
			"A type of this game's own, local/<name>: Lua that runs in Kit's box")
	if not f.readonly and (E.session or {}).kind == "draft" then
		text(w, "Saved in this draft only, until you publish it")
	end
	if not f.readonly then
		local r = row(w)
		label(r, "Name:")
		edit(r, f.name, function(s)
			f.name = s
		end):SetName("type name")
	end
	if not f.existing and f.started then
		local r = touch and w or row(w)
		if not touch then
			label(r, "Start from:")
		end
		for i, t in ipairs(NT.TYPE_STARTERS) do
			button(r, (touch and "Start from: " or "") .. t[1], function()
				-- What was typed is not thrown away
				if f.source .. f.client ~= f.started then
					f.status, f.ok = "Not replaced: the text has your changes",
							false
				else
					f.status, f.ok = "", true
					NT.type_start(i)
				end
				NT.type_window()
			end, f.starter == i):SetName("type starter " .. i)
		end
	end
	local m = text(w, string.rep("abcdefghij", 8))
	local side = not touch and rw >= 2 * m.minWidth + 40
	m:Remove()
	-- (most of Kit's have no client part: nothing to read there)
	local only = f.readonly and f.client == ""
	f.tab = not only and f.tab or "source"
	local tr = not side and not only and row(w)
	local cols = side and row(w) or w
	local edits = {}
	f.edits, f.code = {}, {}
	local function field(key, title, tab)
		if tr then
			button(tr, tab, function()
				f.tab = key
				log:info("kit editor: type: the " .. tab .. " tab")
				NT.type_window()
			end, f.tab == key):SetName("type tab " .. tab)
			if f.tab ~= key then
				return
			end
		end
		local c = cols:CreateChild("UIElement")
		c:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
		text(c, title, DIM)
		local fr = row(c)
		local e = edit(fr, f[key], function(s)
			f[key] = s
		end)
		e:SetName("type " .. key)
		e.multiLine = true
		e.textSelectable = true
		e.textCopyable = true
		e.editable = not f.readonly
		-- (not on a client before 0.8.48)
		pcall(function() e.tabSpaces = 4 end)
		-- (its height the window's room left, below)
		e:SetFixedHeight(touch and 280 or 100)
		-- The text's top shown, not its end
		e.cursorPosition = 0
		edits[#edits + 1] = e
		NT.text_bar(fr, e, "type " .. key)
		f.edits[key] = e
		f.code[key] = NT.code_field(e, function(at)
			if f.at_text and (e:HasFocus() or not side) then
				f.at_text:SetText(tab .. ": " .. at)
			end
		end)
		-- The touch mode's: the field entry mode on it, its Apply the text
		NT.long_entry(e, tostring(f.name) .. " · " .. tab .. " part", 65536,
				function(t)
			f[key] = t
			NT.type_window()
		end, {code = true, readonly = f.readonly})
	end
	f.at_text = nil
	if not only then
		field("client", "Client part (none if empty): the clients' handlers",
				"Client")
	end
	field("source", "Server part: returns the type's table", "Server")
	f.at_text = text(w, " ", DIM)
	f.status_text = NT.type_para(w, f.status ~= "" and f.status or " ",
			f.ok and DIM or WARN)
	br = br or row(w)
	if f.readonly then
		button(br, "Make a copy", function()
			f.name = f.name:match("[^/]*$")
			f.readonly, f.existing, f.started = false, false, nil
			f.status, f.ok = "A new type, not saved yet", true
			NT.type_window()
		end):SetName("type copy")
	else
		button(br, "Save", function()
			NT.type_ask("put", "Saving...")
		end):SetName("type save")
		button(br, "Check", function()
			NT.type_ask("check", "Checking...")
		end):SetName("type check")
		NT.type_fixes(touch and row(w) or br, touch and w)
		button(br, touch and "AI chat" or "Ask an AI chat...", function()
			f.ai = true
			buildat.send_packet("kit:type", network.write_json({op = "guide"}))
			NT.type_window()
		end):SetName("type ai")
	end
	button(br, "Close", function()
		drop("dialog")
	end):SetName("type close")
	-- The fields down to the window's foot
	local grow = math.floor(magic.ui.root.height / S.font) - 16 - w.height
	for _, e in ipairs(touch and {} or edits) do
		e:SetFixedHeight(100 + math.max(grow, 0))
	end
	log:info("kit editor: type: " .. (side and "side by side" or "tabs, " ..
			f.tab))
end

-- A line of the type dialog's as wide as it, wrapped
function NT.type_para(w, s, c)
	local t = text(w, s, c)
	t:SetWordwrap(true)
	t:SetFixedWidth(NT.sh.on() and (NT.sh.pane_w() - 36) / S.font or
			math.min(620, magic.ui.root.width / S.font - 36))
	return t
end

-- The two buttons in r that come and go with an error and an answer taken:
-- there always, shown or not, as the window made again would lose the
-- field's undo, scroll and caret (own: the column, r theirs alone in it)
function NT.type_fixes(r, own)
	local f = E.type_form
	f.fix_row, f.fix_col = own and r or nil, own
	f.fix_err = button(r, "Copy error", NT.ai_copy_error)
	f.fix_err:SetName("type copy error")
	f.fix_undo = button(r, "Put the old text back", function()
		f.source, f.client, f.name = f.before[1], f.before[2], f.before[3]
		f.before, f.err, f.note = nil, nil, nil
		f.status, f.ok = "The code is as it was before the answer", true
		NT.type_window()
	end)
	f.fix_undo:SetName("ai undo")
	NT.type_fixes_shown()
end
function NT.type_fixes_shown()
	local f = E.type_form
	f.fix_err.visible = f.err ~= nil
	f.fix_undo.visible = f.before ~= nil
	if f.fix_row then
		f.fix_row.visible = f.err ~= nil or f.before ~= nil
		-- (the column shrinks to what is left: its other rows would stretch)
		f.fix_col.height = 0
	end
end

-- The dialog's status line, if it is open still
function NT.type_say(s, ok)
	local f = E.type_form
	f.status, f.ok = s, ok
	if not (W.dialog and W.dialog == f.win) then
		return
	end
	-- (the AI page lays itself out anew by it)
	if f.ai then
		return NT.type_window()
	end
	f.status_text:SetText(s)
	f.status_text:SetColor(ok and DIM or WARN)
	NT.type_fixes_shown()
end

-- The game's type that a Save of a new one would replace (nil: none)
function NT.type_replaces()
	local f = E.type_form
	local name = tostring(f.name):match("[^/]*$")
	for _, t in ipairs(not f.existing and E.state.palette or {}) do
		if t == "local/" .. name then
			return name
		end
	end
end

-- The form's files sent to be put or checked
function NT.type_ask(op, doing)
	local f = E.type_form
	-- (an answer not checked yet is what is saved; or an AI chat's whole
	-- answer pasted over the code)
	if f.ai and (f.answer or ""):find("%S") then
		if not NT.ai_take(f.answer) then
			return NT.ai_none()
		end
		f.answer = ""
		NT.type_window()
	elseif NT.ai_fenced(f.source) and NT.ai_take(f.source, true) then
		NT.type_window()
	end
	local other = op == "put" and NT.type_replaces()
	if other and f.replaces ~= other then
		f.replaces = other
		log:info("kit editor: type: a Save would replace " .. other)
		return NT.type_say("Not saved yet: this game has a type " .. other ..
				" already. Save again replaces it; another name keeps both",
				false)
	end
	f.status, f.ok = doing, true
	f.status_text:SetText(f.status)
	f.status_text:SetColor(DIM)
	buildat.send_packet("kit:type", network.write_json({op = op,
		name = f.name, source = f.source, client = f.client}))
	log:info("kit editor: type: " .. op .. " " .. tostring(f.name) .. ", " ..
			#f.source .. " bytes")
end

-- ---- [KIT_AI_COPY_GUIDE] Help from any AI chat, for who has no agent
-- connected: the dialog's other face (f.ai). The wish typed, a guide copied
-- for the chat (the server's texts, "kit:type"'s op guide, E.ai; the
-- example, the file open, its last error and the wish added here), the
-- chat's answer pasted back, its code taken out of it and checked, nothing
-- saved; an error copied for the chat. The clipboard is written on the
-- user's own click and never read: pasting is the field's.

-- A type's two parts as the one code block the guide asks for
function NT.ai_file(source, client)
	local function part(s)
		return (s:gsub("\t", "    "):match("^.*%S") or "") .. "\n"
	end
	return "```lua\n" .. part(source) .. (client:find("%S") and
			"\n-- CLIENT PART\n" .. part(client) or "") .. "```\n"
end

function NT.ai_guide()
	local f = E.type_form
	local own = f.source:find("%S") and f.source .. f.client ~= f.started
	local eg = NT.TYPE_STARTERS[3]
	local t = {E.ai.text, "## Examples\n" .. NT.ai_file(eg[2], eg[3])}
	if not own and f.starter ~= 3 then
		eg = NT.TYPE_STARTERS[f.starter or 1]
		t[#t + 1] = NT.ai_file(eg[2], eg[3])
	end
	t[#t + 1] = "## My game so far\n" .. E.ai.game
	if own then
		t[#t + 1] = "## The file so far, local/" .. f.name:match("[^/]*$") ..
				"\n" .. NT.ai_file(f.source, f.client)
		if f.err then
			t[#t + 1] = "Kit refuses it as it is: " .. f.err .. "\n"
		end
	end
	t[#t + 1] = "## What I want\n" .. (own and "Change the file so far; what " ..
			"I do not mention stays as it is. " or "") .. "Answer with the " ..
			"whole file in one code block and nothing else.\n\nI want: " ..
			(f.wish or "")
	return table.concat(t, "\n")
end

-- Whether t is a chat's answer with its code in fenced blocks: its first
-- fence comes before any Lua (a type may have ``` in a comment or a string).
-- A line of dashes alone is the chat's ruler
function NT.ai_fenced(t)
	for l in (t .. "\n"):gmatch("(.-)\n") do
		if l:match("^%s*```") then
			return true
		elseif l:match("^%s*%-%-") and not l:match("^%s*%-%-%-+%s*$") or
				l:match("^%s*local ") or l:match("^%s*return") then
			return false
		end
	end
	return false
end

-- An answer's code -> server part ("": it has only a client part), client
-- part (nil: it has none); nil: no code found. The code is in its fenced
-- blocks, or with none from its first line of Lua to its last; a line
-- "-- CLIENT PART" (the last one: a comment above may name it) parts the two.
-- simplified: told by a few words of the code; of several files the first
-- is taken, no matching of names
function NT.ai_parts(t)
	t = t:gsub("\r\n?", "\n"):gsub("\194\160", " "):gsub("\t", "    ")
	local KIT = "buildat/module/kit"
	local blocks, fenced = {}, NT.ai_fenced(t)
	local cur, at, open, last = {}, nil, not fenced, 0
	local function done(n)
		local s = table.concat(cur, "\n", 1, (at or n + 1) - 1) .. "\n"
		local c = at and table.concat(cur, "\n", at + 1, n) .. "\n"
		if (s .. (c or "")):find("return", 1, true) then
			blocks[#blocks + 1] = {s = s, c = c, kit = s:find(KIT, 1, true),
					ret = ("\n" .. s):find("\nreturn", 1, true)}
		end
	end
	for l in (t .. "\n"):gmatch("(.-)\n") do
		if fenced and l:match("^%s*```") then
			if open then
				done(#cur)
			end
			open, cur, at = not open, {}, nil
		elseif open and (fenced or #cur > 0 or l:match("^%s*%-%-") or
				l:match("^%s*local [%w_, ]+=") or l:match("^%s*return%s*{") or
				l:match("^%s*local function ")) then
			cur[#cur + 1] = l
			local said = l:match("^%s*%-%-[%s%-=*#]*(.*)$") or ""
			local rest = said:lower():match("^client part(.*)$")
			if rest and (rest:match("^[%s%-=*#:.]*$") or
					rest:match("^%s*%b()[%s%-=*#:.]*$") or
					said:match("^CLIENT PART%s*[^%s%w]")) then
				at = #cur
			end
			if l:match("^%s*}%s*$") or l:match("^return ") then
				last = #cur
			end
		end
	end
	if open then
		done(fenced and #cur or last)
	end
	-- The server part: a whole file before a snippet of one
	local main
	for i, b in ipairs(blocks) do
		if not main and b.ret and (b.c or not b.kit) then
			main = i
		end
	end
	for i, b in ipairs(blocks) do
		if not main and not b.c and not b.kit then
			main = i
		end
	end
	local c = main and blocks[main].c
	for i, b in ipairs(blocks) do
		if not c and i ~= main then
			c = b.c or b.kit and b.s
			for _, k in ipairs(i > (main or 0) and {"on_add", "on_state",
					"on_update", "on_click", "on_press"} or {}) do
				c = c or b.s:find(k, 1, true) and b.s or nil
			end
		end
	end
	if main or c then
		return main and blocks[main].s or "", c or nil
	end
end

-- The answer's code into the form (its old text kept for "Put the old text
-- back"; pasted: the answer is where the server part was), a new type's name
-- from its first line, what it left as it was in f.note; false: no code in it
function NT.ai_take(t, pasted)
	local f = E.type_form
	local source, client = NT.ai_parts(t)
	if not source then
		return false
	end
	local old = pasted and (f.was or "") or f.source
	f.before = f.before or {old, f.client, f.name}
	-- (a client part the answer does not have stays, but for a starter's)
	local kept = not client and f.client:find("%S") and not
			(f.started and f.client == f.started_client)
	f.note = kept and "The answer had no client part: the one from before stays"
			or nil
	if not source:find("%S") then
		source = old
		f.note = "The answer had only a client part: the server part is the " ..
				"one from before"
	end
	f.source, f.client = source, client or kept and f.client or ""
	local name = source:match("^%s*%-%-%s*name:%s*([%w_/]+)")
	if name and not f.existing then
		f.name = name:match("[^/]*$")
	end
	log:info("kit editor: type: an answer taken: " .. f.name .. ", " ..
			#f.source .. " bytes, its client part " .. #f.client ..
			(kept and ", kept" or ""))
	return true
end

-- The answer field's text checked; what is said where it has no code
function NT.ai_answer(t)
	E.type_form.answer = t
	if not t:find("%S") then
		return NT.ai_none()
	end
	NT.type_ask("check", "Checking...")
end
function NT.ai_none()
	NT.type_say((E.type_form.answer or ""):find("%S") and "No code found in " ..
			"it: paste the chat's whole answer" or
			"Paste the chat's answer first", false)
	log:info("kit editor: type: no answer: " .. E.type_form.status)
end

-- text on the clipboard; said, once it is there (a web page's browser may
-- refuse: the page's own box then asks for one more tap)
function NT.ai_copy(text, said)
	local function told(ok)
		log:info("kit editor: type: copied: " .. tostring(ok))
		NT.type_say(ok and said or "Not copied yet: tap Copy in the box at " ..
				"the top", ok)
	end
	-- (told by a client from 0.8.48 on)
	if not buildat.page_clipboard then
		ui_utils.copy(text)
		return told(true)
	end
	NT.type_say("Copying...", true)
	ui_utils.copy(text, told)
end

-- The last error with its line's text, for the chat
function NT.ai_copy_error()
	local f = E.type_form
	local t = {"Kit refused the file: " .. f.err}
	local n = tonumber(f.err:match(":(%d+):"))
	if n then
		local part = f.err:find(".client:" .. n .. ":", 1, true) and "client" or
				"server"
		local i = 0
		for l in ((part == "client" and f.client or f.source) .. "\n"):gmatch(
				"(.-)\n") do
			i = i + 1
			if i == n then
				t[2] = "Line " .. n .. " of the " .. part .. " part is: " .. l
			end
		end
	end
	t[#t + 1] = "Correct it and answer with the whole file again, in one " ..
			"code block and nothing else."
	NT.ai_copy(table.concat(t, "\n"), "Copied: paste it into the same AI chat")
	log:info("kit editor: type: the error copied")
end

function NT.ai_window()
	local f, touch = E.type_form, NT.sh.on()
	local w, br = dialog("Ask an AI chat", 640)
	f.win = W.dialog
	local function para(s, c)
		return NT.type_para(w, s, c)
	end
	local function field(name, title, height, value, on_text, apply)
		local r = row(w)
		local e = edit(r, value, on_text)
		e:SetName(name)
		e.multiLine = true
		e.textSelectable = true
		e.textCopyable = true
		e:SetFixedHeight(height)
		NT.text_bar(r, e, name)
		NT.long_entry(e, title, 131072, apply)
	end
	-- (first: a phone's page shows no more than its top half unscrolled)
	f.status_text = para(f.status ~= "" and f.status or "Any AI chat can " ..
			"write this for you, free ones too.", f.ok and DIM or WARN)
	NT.type_fixes(row(w), w)
	if f.existing then
		para("This changes the game's type " .. f.name .. ".", DIM)
	else
		local r = row(w)
		label(r, "Its name:")
		edit(r, f.name, function(s)
			f.name = s
		end):SetName("type name")
	end
	para("1. What should it do?")
	field("ai wish", "What should it do?", 56, f.wish or "", function(s)
		f.wish = s
	end, function(s)
		f.wish = s
		NT.type_window()
	end)
	para("2. Copy the guide and paste it into the chat.")
	button(row(w), "Copy the guide", function()
		if not E.ai then
			return NT.type_say("Still reading the guide: try again", false)
		end
		local g = NT.ai_guide()
		NT.ai_copy(g, "Copied, " .. math.ceil(#g / 1024) .. " KB: paste it " ..
				"into the chat")
		log:info("kit editor: type: the guide copied, " .. #g .. " bytes")
	end):SetName("ai copy guide")
	para("It has this game's types and things by name, your file and your " ..
			"wish; no players' names, chat or addresses. Buildat sends it " ..
			"nowhere.", DIM)
	para("3. Paste the chat's whole answer here.")
	field("ai answer", "The chat's answer", 84, f.answer or "", function(s)
		f.answer = s
	end, NT.ai_answer)
	if not touch then
		button(row(w), "Check the answer", function()
			NT.ai_answer(f.answer or "")
		end):SetName("ai check")
	end
	br = br or row(w)
	button(br, "Save", function()
		NT.type_ask("put", "Saving...")
	end):SetName("type save")
	button(br, "See the code", function()
		f.ai = false
		NT.type_window()
	end):SetName("ai back")
	button(br, "Close", function()
		drop("dialog")
	end):SetName("type close")
	log:info("kit editor: type: the AI chat's page")
end

-- The caret at the line an error names ("local/x:12: ...", its client
-- part's "local/x.client:12: ..."), its part's tab shown
function NT.type_go_to_error(why)
	local f = E.type_form
	local line = tonumber(why:match(":(%d+):"))
	if not line then
		return
	end
	local key = why:find(".client:" .. line .. ":", 1, true) and "client" or
			"source"
	if not f.edits[key] then
		f.tab = key
		NT.type_window()
	end
	if f.code[key] then
		f.code[key].go_to(line)
	end
	if not NT.sh.on() then
		f.edits[key]:SetFocus(true)
	end
	log:info("kit editor: type: the error's line " .. line .. " of the " .. key)
end

-- [KIT_CHECKPOINT_WHOLE] The game's checkpoints (the agents' too): op done
-- by the server on name, its answer ("kit:checkpoints", E.ck) the list
-- again with the op's text under it
function NT.checkpoints(op, name)
	log:info("kit editor: checkpoints: " .. op .. " " .. tostring(name or ""))
	E.ck = {text = op == "list" and "Reading..." or "Working..."}
	buildat.send_packet("kit:checkpoints", network.write_json({op = op,
			name = name}))
	NT.checkpoints_window()
end

function NT.checkpoints_window()
	-- (a checkpoint's row in two where its name, by and time, and buttons do
	-- not fit beside each other)
	local a, two = E.ck, NT.sh.on() or magic.ui.root.width / S.font < 880
	local w, br = dialog("Checkpoints", two and 480 or 860)
	a.win = W.dialog
	local function para(p, s, c)
		local t = text(p, s, c)
		t:SetWordwrap(true)
		t:SetFixedWidth(NT.sh.on() and (NT.sh.pane_w() - 36) / S.font or
				math.min(two and 460 or 840, magic.ui.root.width / S.font - 36))
	end
	local function cut(s, n)
		return #s > n and s:sub(1, n):gsub("[\192-\255][\128-\191]*$", "") ..
				"..." or s
	end
	para(w, NT.sh.on() and "The game's start, kept under a name" or
			"The game's start kept under a name: its entities, voxels, " ..
			"types, prefabs, items and sounds.", DIM)
	-- (over the list: the touch mode's pane shows a few rows)
	local has, form = {}, row(w)
	label(form, "Name:")
	edit(form, E.ck_name or "", function(s)
		E.ck_name = s
	end):SetName("checkpoint name")
	button(form, "Make", function()
		local n = E.ck_name or ""
		if has[n] then
			NT.checkpoint_ask("make", n)
		else
			NT.checkpoints("make", n)
		end
	end):SetName("make checkpoint")
	if (a.text or "") ~= "" then
		para(w, a.text, a.ok == false and WARN or DIM)
	end
	local list = a.checkpoints or {}
	table.sort(list, function(x, y)
		return tostring(x.time) > tostring(y.time)
	end)
	for _, c in ipairs(list) do
		local n = tostring(c.name)
		has[n] = true
		local r = row(w)
		local t = text(r, cut(n, 36))
		if two then
			r = row(w)
		else
			t:SetFixedWidth(330)
		end
		t = text(r, cut(tostring(c.by), two and not NT.sh.on() and 14 or 20) .. ", " ..
				tostring(c.time):sub(1, 16):gsub("T", " "), DIM)
		if NT.sh.on() then
			r = row(w)
		else
			t:SetFixedWidth(two and 270 or 320)
		end
		button(r, "Restore", function()
			NT.checkpoint_ask("restore", n, c)
		end):SetName("restore " .. n)
		button(r, "Delete", function()
			NT.checkpoint_ask("delete", n, c)
		end):SetName("delete " .. n)
	end
	if a.checkpoints and #a.checkpoints == 0 then
		text(w, "None yet", DIM)
	end
	br = br or row(w)
	button(br, "Close", function()
		drop("dialog")
	end):SetName("checkpoints close")
end

function NT.checkpoint_ask(op, n, c)
	-- (the server cuts the name at 128 bytes)
	local again = false
	for _, x in ipairs(E.ck.checkpoints or {}) do
		again = again or x.name == ("before restore " .. n):sub(1, 128)
	end
	log:info("kit editor: checkpoints: ask " .. op .. " " .. n ..
			(op == "restore" and again and ", replacing its before" or ""))
	local w, br = dialog(op == "make" and "Replace a checkpoint" or
			op == "restore" and "Restore a checkpoint" or
			"Delete a checkpoint", 480)
	for _, s in ipairs(op == "make" and {"Replace the checkpoint \"" .. n ..
			"\" with the game's start as it is now?"} or op == "delete" and
			{"Delete the checkpoint \"" .. n .. "\"? This can't be undone."} or
			{"Put the game's start back to \"" .. n .. "\"?",
			c.own and "Its types, prefabs, items and sounds go back too; what " ..
			"was added since stays." or "It is from an older Buildat: the " ..
			"game's types, prefabs, items and sounds stay as they are now.",
			"The start as it is now is kept as \"before restore " .. n ..
			"\"" .. (again and ", in place of the one there." or ".")}) do
		local t = text(w, s)
		t:SetWordwrap(true)
		t:SetFixedWidth(NT.sh.on() and (NT.sh.pane_w() - 36) / S.font or
				math.min(460, magic.ui.root.width / S.font - 36))
	end
	br = br or row(w)
	button(br, op == "make" and "Replace" or op == "restore" and "Restore" or
			"Delete", function()
		NT.checkpoints(op, n)
	end):SetName("checkpoint yes")
	button(br, "Cancel", function()
		NT.checkpoints_window()
	end):SetName("checkpoint no")
end

buildat.sub_packet("kit:checkpoints", function(data)
	local a = network.parse_json(data)
	if type(a) ~= "table" then
		return
	end
	log:info("kit editor: checkpoints: " .. tostring(a.op) .. ": " ..
			(a.ok and "ok " or "no ") .. tostring(a.text or ""))
	local open = E.ck and E.ck.win and W.dialog == E.ck.win
	E.ck = a
	if open then
		NT.checkpoints_window()
	elseif a.op ~= "list" then
		E.status = tostring(a.text)
	end
end)

-- The server's answer ("kit:type"): a get's files into the form, a put's
-- or delete's text under it
buildat.sub_packet("kit:type", function(data)
	local a = network.parse_json(data)
	if type(a) ~= "table" then
		return
	end
	local f = E.type_form
	if a.op == "guide" and a.ok then
		E.ai = {text = tostring(a.text), game = tostring(a.game)}
		return log:info("kit editor: type: the guide read, " .. #E.ai.text ..
				" and " .. #E.ai.game .. " bytes")
	end
	if a.op ~= "guide" then
		f.err = nil
	end
	if a.op == "get" and a.ok then
		-- (a field draws no tab: shown, and saved, as four spaces)
		f.name, f.source, f.client, f.status, f.ok = tostring(a.type),
				tostring(a.source or ""):gsub("\t", "    "),
				(tostring(a.client or ""):gsub("\t", "    ")),
				"", true
		f.existing, f.readonly, f.started = true, not a.custom, nil
		f.was = f.source
	else
		f.ok = a.ok == true
		f.status = a.ok and (a.op == "check" and "Checked: " or "Saved: ") ..
				tostring(a.what) or "Refused: " .. tostring(a.why)
		if f.note and a.op ~= "guide" then
			f.status = f.status .. ". " .. f.note
		end
		if a.ok and a.op == "put" then
			f.existing, f.name, f.before = true, tostring(a.name), nil
			f.was, f.note = f.source, nil
			f.status = f.status .. (f.ai and ". Close this and " ..
					"place it from the palette" or "")
			if f.ai then
				buildat.send_packet("kit:type", network.write_json({op = "guide"}))
			end
		end
		if a.ok and a.op == "check" then
			f.replaces = NT.type_replaces()
			f.status = f.status .. (f.replaces and ". Save replaces this " ..
					"game's type " .. f.replaces or f.ai and
					". Save puts it in the game" or "")
		end
		-- (a refusal the code cannot help, a draft's, has no error to copy)
		if a.code then
			f.err = tostring(a.why)
		end
	end
	log:info("kit editor: type: " .. tostring(a.op) .. " " .. tostring(a.name) ..
			": " .. (f.status ~= "" and f.status or "read"))
	if W.dialog and W.dialog == f.win then
		if a.op == "get" then
			return NT.type_window()
		end
		NT.type_say(f.status, f.ok)
		if f.err and not f.ai then
			NT.type_go_to_error(f.err)
		end
	end
end)

-- [KIT] stage 4g: a builder's voxel type ("<their name>/<name>"), made or
-- its next version: a registered voxel's texture or an uploaded PNG's
local VOXEL_FIELDS = {
	{name = "name", type = "text", max_length = 64},
	{name = "texture", type = "texture"},
	-- [KIT_TEXTURE_DESIGNER] its top's and bottom's ("" the texture's)
	{name = "top", type = "texture", default = ""},
	{name = "bottom", type = "texture", default = ""},
	{name = "kind", type = "choice",
		choices = {"solid", "leaves", "plant", "water"}},
	{name = "solid", type = "bool"},
	{name = "transparent", type = "bool"},
	{name = "light", type = "number", integer = true, min = 0, max = 15},
	{name = "friction", type = "number", min = 0, max = 10},
	-- [KIT_CTF] the blast strength it stands (0: any blast's; c:explode)
	{name = "blast_resist", type = "number", min = 0, max = 1000},
	{name = "surface", type = "text", max_length = 32},
	-- [KIT_TOOLS_1] its material group ("" none: dug at once, no drop) and
	-- the level a tool needs for the drop; both only under kit/game_rules'
	-- dig_by_tools
	{name = "group", type = "text", max_length = 32},
	{name = "level", type = "number", integer = true, min = 0, max = 15},
	-- [KIT_SOUNDS] its dig's and place's sounds
	{name = "sound_dig", type = "sound"},
	{name = "sound_place", type = "sound"},
	-- [KIT_CTF] what its dig drops ("" itself): a voxel or item type
	{name = "drop", type = "text", max_length = 129},
}

-- [KIT_TEXTURE_DESIGNER] A texture's label: a recipe texture by its name in
-- the project, one not named there as "recipe" and its first characters
function M.texture_label(t)
	if type(t) ~= "string" or t:sub(1, 23) ~= "generated/weave/weave1/" then
		return t
	end
	for n, wv in pairs(E.state.weaves or {}) do
		if t == "generated/weave/weave1/" .. tostring(wv.recipe):sub(8) then
			return n .. " (recipe)"
		end
	end
	return "recipe " .. t:sub(24, 33) .. "..."
end

-- [KIT_TEXTURE_DESIGNER] weave's designer on the voxel form's texture for
-- E.weave_face (texture, top or bottom), its recipe when it wears one. Save
-- names it in the project -- a named one's own name again, the voxel's
-- (_top, _bottom) otherwise -- and the form wears it
function NT.design_texture()
	local weave = require("buildat/extension/weave")
	local f = E.voxel_form
	local k = E.weave_face or "texture"
	local cur = f[k] ~= nil and f[k] ~= "" and f[k] or f.texture
	local name
	for n, wv in pairs(E.state.weaves or {}) do
		if cur == "generated/weave/weave1/" .. tostring(wv.recipe):sub(8) then
			name = n:match("[^/]*$")
		end
	end
	name = name or tostring(f.name) .. (k == "texture" and "" or "_" .. k)
	log:info("kit editor: designing texture " .. name .. " for " .. k)
	-- ([KIT_PHONE_EDITING] the touch mode's: the controls in the UI half,
	-- the preview in the world's rect, as the sound designer's)
	local sh = NT.sh.on() and NT.sh.ui
	-- The form out of the designer's way, back at Save
	-- simplified: Cancel leaves it closed; "New voxel type..." opens it
	-- again as it was (E.voxel_form). An on_close of weave.design's would
	-- bring it back
	drop("dialog")
	weave.design(weave.from_name(cur), function(packed)
		send({op = "weave", name = name, recipe = packed})
		f[k] = weave.name(packed)
		log:info("kit editor: the voxel form's " .. k .. ": texture " .. name)
		M.voxel_dialog()
	end, sh and {rect = sh, world = NT.sh.world})
end

function M.voxel_dialog()
	-- A fixed width: the form's rows widen it past the screen otherwise
	local w, br = dialog("New voxel type", 480)
	local f = E.voxel_form
	text(w, "A voxel type of yours")
	-- The textures by their labels, the form's own too (a recipe just
	-- designed, before the state names it); top and bottom also the
	-- texture's ("")
	local tex, seen = {}, {}
	for _, t in ipairs(E.state.textures or {}) do
		tex[#tex + 1], seen[t] = t, true
	end
	for _, k in ipairs({"texture", "top", "bottom"}) do
		if f[k] and f[k] ~= "" and not seen[f[k]] then
			tex[#tex + 1], seen[f[k]] = f[k], true
		end
	end
	local fields = {}
	for i, fd in ipairs(M.with_sounds(VOXEL_FIELDS, f)) do
		if fd.type == "texture" then
			local ch = fd.name == "texture" and {} or {{"(the texture's)", ""}}
			for _, t in ipairs(tex) do
				ch[#ch + 1] = {M.texture_label(t), t}
			end
			fd = {name = fd.name, type = "choice", choices = ch,
				default = fd.default}
		end
		fields[i] = fd
	end
	fields[#fields + 1] = {name = "design_face", label = "Design for",
		type = "choice", default = E.weave_face or "texture", choices = {
			{"texture (every face)", "texture"}, {"top", "top"},
			{"bottom", "bottom"}}}
	ui_utils.settings_form(w, fields, f, function(k, v)
		if k == "design_face" then
			E.weave_face = v
		else
			f[k] = v
		end
	end, WIDGETS)
	br = br or row(w)
	button(br, "Upload a PNG...", function()
		S.uploading = buildat.pick_file(".png")
	end)
	button(br, "Design a texture...", function()
		NT.design_texture()
	end):SetName("voxel design")
	button(br, "Make", function()
		local j = {op = "voxel"}
		for k, v in pairs(f) do
			j[k] = v
		end
		send(j)
		drop("dialog")
	end)
	button(br, "Cancel", function()
		drop("dialog")
	end)
end

-- [KIT_TOOLS_1] A builder's item type ("<their name>/<name>"), made or
-- its next version: a preset's sheet (Kit's kit/sword, kit/pickaxe; any
-- item type) under the fields set here. dig is "group speed, ..."
local ITEM_FIELDS = {
	{name = "name", type = "text", max_length = 64},
	{name = "icon", type = "texture"},
	{name = "stack", type = "number", integer = true, min = 1, max = 999},
	{name = "use", type = "choice", choices = {"none", "melee", "use",
		"ranged"}},
	{name = "cooldown", type = "number", min = 0, max = 60},
	{name = "mode", type = "choice", choices = {"single", "auto", "burst"}},
	{name = "burst", type = "number", integer = true, min = 1, max = 20},
	{name = "charge", type = "number", min = 0, max = 10},
	{name = "damage", type = "number", min = 0, max = 1000000},
	{name = "damage_type", type = "text", max_length = 64},
	{name = "crit", type = "number", min = 1, max = 100},
	{name = "falloff", type = "number", min = 0, max = 1},
	{name = "knockback", type = "number", min = 0, max = 50},
	{name = "reach", type = "number", min = 0.5, max = 16},
	{name = "dig", type = "text", max_length = 200},
	{name = "level", type = "number", integer = true, min = 0, max = 15},
	{name = "uses", type = "number", integer = true, min = 0, max = 1000000},
	{name = "wear_dig", type = "number", integer = true, min = 0, max = 1000},
	{name = "wear_hit", type = "number", integer = true, min = 0, max = 1000},
	{name = "wear_shot", type = "number", integer = true, min = 0, max = 1000},
	{name = "repair", type = "text", max_length = 129},
	-- [KIT_TOOLS_2] ranged, loading, the look (a prefab's name: its parts
	-- and voxels) and its colour
	{name = "shot", type = "choice", choices = {"hitscan", "projectile"}},
	{name = "speed", type = "number", min = 1, max = 500},
	{name = "gravity", type = "number", min = 0, max = 100},
	{name = "lifetime", type = "number", min = 0.1, max = 30},
	{name = "spread", type = "number", min = 0, max = 45},
	{name = "pellets", type = "number", integer = true, min = 1, max = 32},
	{name = "range", type = "number", min = 1, max = 1000},
	{name = "recoil", type = "number", min = 0, max = 45},
	{name = "magazine", type = "number", integer = true, min = 0, max = 1000},
	{name = "reload", type = "number", min = 0, max = 60},
	{name = "reload_mode", type = "choice", choices = {"whole", "one"}},
	{name = "ammo", type = "text", max_length = 129},
	{name = "look", type = "text", max_length = 129},
	{name = "color", type = "text", max_length = 7},
	-- [KIT_SOUNDS] its sounds by action
	{name = "sound_swing", type = "sound"},
	{name = "sound_shot", type = "sound"},
	{name = "sound_hit", type = "sound"},
	{name = "sound_reload", type = "sound"},
	{name = "sound_break", type = "sound"},
}

-- The form from an item type's sheet (its dig as text)
local function item_form(preset, name)
	local f = {preset = preset, name = name or "my_item"}
	for k, v in pairs(M.item_types[preset] or {}) do
		f[k] = v
	end
	local dig = {}
	for g, sp in pairs(type(f.dig) == "table" and f.dig or {}) do
		dig[#dig + 1] = g .. " " .. tostring(sp)
	end
	table.sort(dig)
	f.dig = table.concat(dig, ", ")
	f.preset, f.name = preset, name or "my_item"
	return f
end

-- [KIT_ITEMS_TAB] An item type's sheet in the inspector (the Items tab's
-- selection), its buttons at the top, its fields in sections, each folded
-- by its button (at first the basics and its use's own open): Kit's and a package's copied as new (the
-- edits made here go into the copy), the project's own saved as its next
-- version, a new one ("New item type...") made from a preset
IT.SECTIONS = {
	{"Basics", {"icon", "stack", "use", "color", "look"}},
	{"Timing", {"cooldown", "mode", "burst", "charge"}},
	{"Damage", {"damage", "damage_type", "crit", "falloff", "knockback",
		"reach"}},
	{"Ranged", {"shot", "speed", "gravity", "lifetime", "spread", "pellets",
		"range", "recoil"}},
	{"Loading", {"magazine", "reload", "reload_mode", "ammo"}},
	{"Digging", {"dig", "level"}},
	{"Wear", {"uses", "wear_dig", "wear_hit", "wear_shot", "repair"}},
}
IT.open = {}

function IT.needs(sec, f)
	if sec == "Damage" then
		return f.use == "melee"
	elseif sec == "Ranged" then
		return f.use == "ranged"
	elseif sec == "Digging" then
		return (f.dig or "") ~= ""
	end
	return sec == "Basics"
end

-- ITEM_FIELDS' as the sheet shows them: ammo and repair the item picker,
-- look a prefab's
function IT.fields(list, f)
	local out = {}
	for i, fd in ipairs(list) do
		if fd.name == "ammo" or fd.name == "repair" then
			fd = {name = fd.name, type = "choice",
				choices = IT.choices(f[fd.name])}
		elseif fd.name == "look" then
			fd = {name = "look", type = "choice", choices = {{"none", ""}}}
			for _, p in ipairs(E.state.prefabs or {}) do
				fd.choices[#fd.choices + 1] = {M.shown(p), p}
			end
		end
		out[i] = fd
	end
	return M.with_sounds and M.with_sounds(out, f) or out
end

-- A sheet's form sent: Make, Save, a copy
function IT.send(f, name)
	local j = {}
	for k, v in pairs(f) do
		j[k] = v
	end
	j.format, j.author, j.version, j.look_data, j.package = nil, nil, nil,
			nil, nil
	j.op, j.name = "item", name
	send(j)
end

function IT.sheet(w)
	local n = IT.sel
	local new, sheet = n == "", M.item_types[n]
	if not new and not sheet then
		text(w, "Item type " .. n .. ": not here (yet)", DIM)
		return
	end
	if not IT.form then
		IT.preset = IT.preset or "kit/sword"
		IT.form = item_form(new and IT.preset or n, new and "my_item" or
				n:match("[^/]*$"))
		IT.form.preset = new and IT.preset or sheet.preset
	end
	local f, own = IT.form, not new and IT.own(n)
	text(w, new and "A new item type of yours" or "Item type " ..
			M.shown(n))
	text(w, new and "Starts from a preset: change its fields here" or own and
			"The game's own: Save makes its next version" or
			(sheet.package and "A package's" or "Kit's") ..
			": Copy as new to change it", DIM)
	local br = row(w)
	if new then
		button(br, "Make", function()
			IT.send(f, f.name)
			IT.sel, IT.form = IT.me() .. "/" .. tostring(f.name), nil
			log:info("kit editor: item " .. IT.sel .. " made")
		end)
	elseif own then
		button(br, "Save", function()
			IT.send(f, n:match("[^/]*$"))
			IT.form = nil
			log:info("kit editor: item " .. n .. " saved")
		end)
	end
	if not new then
		button(br, "Copy as new", function()
			IT.copy(n, f)
		end)
	end
	if new then
		local presets = {}
		for _, p in ipairs(IT.names()) do
			presets[#presets + 1] = {M.shown(p), p}
		end
		ui_utils.settings_form(w, {{name = "name", type = "text",
				max_length = 64}, {name = "preset", type = "choice",
				choices = presets}}, f, function(k, v)
			if k == "preset" then
				IT.preset, IT.form = v, item_form(v, f.name)
				return inspector_window()
			end
			f[k] = v
		end, WIDGETS)
	end
	-- The icon: a voxel's or an upload's texture, "" none (a text label)
	local tex = {""}
	for _, t in ipairs(E.state.textures or {}) do tex[#tex + 1] = t end
	local by, placed, secs = {}, {name = true}, {}
	for _, fd in ipairs(ITEM_FIELDS) do
		by[fd.name] = fd
	end
	for _, sec in ipairs(IT.SECTIONS) do
		local list = {}
		for _, k in ipairs(sec[2]) do
			list[#list + 1] = by[k]
			placed[k] = true
		end
		secs[#secs + 1] = {sec[1], list}
	end
	-- The fields no section names (its sounds, [KIT_SOUNDS]) last
	local rest = {}
	for _, fd in ipairs(ITEM_FIELDS) do
		if not placed[fd.name] then
			rest[#rest + 1] = fd
		end
	end
	if #rest > 0 then
		secs[#secs + 1] = {"More", rest}
	end
	for _, sec in ipairs(secs) do
		local name, open = sec[1], IT.open[sec[1]]
		if open == nil then
			open = IT.needs(name, f)
		end
		button(w, (open and "- " or "+ ") .. name, function()
			IT.open[name] = not open
			log:info("kit editor: item section " .. name ..
					(open and " folded" or " open"))
			inspector_window()
		end, open):SetName("section " .. name)
		if open then
			ui_utils.settings_form(w, IT.fields(sec[2], f), f,
					function(k, v)
				f[k] = v
				log:info("kit editor: item " .. (new and "(new)" or n) ..
						" " .. k .. " = " .. tostring(v))
				if k == "use" then
					inspector_window()
				end
			end, WIDGETS, {texture = tex})
		end
	end
end

local function context_menu(id, mx, my)
	close_menu()
	local e, is_made = find(id)
	if not e or is_made then
		return
	end
	if not S.sel[id] then
		select(id)
	end
	local ids = sel_ids()
	local sc = magic.ui.scale
	local entries = {#ids > 1 and #ids .. " selected" or name_of(e),
		{"Delete", M.delete_selected},
		{"Duplicate", function()
			send({op = "duplicate", ids = ids, by = {1, 0, 0}})
		end},
		{"Make prefab...", function() prefab_dialog(ids) end}}
	if E.running then
		entries[#entries + 1] = {"Restart this", function()
			for _, sid in ipairs(ids) do
				local se = find(sid)
				for ci in ipairs(se and se.components or {}) do
					send({op = "restart", id = sid, comp = ci - 1})
				end
			end
		end}
	end
	NT.menu(entries, math.floor(mx / sc), math.floor(my / sc))
	log:info("kit editor: the menu of " .. id .. " (" .. #ids .. " selected)")
end

-- ---- The views ([FP] Views): set_view, the cameras placed each frame
-- ([KIT_PHONE_EDITING] each frame too: the touch mode's world in its rect,
-- shell.lua; the whole window's otherwise)
local function apply_viewport()
	local want = E.editing and S.view or "walk"
	if want == "hud" then
		want = "walk"
	end
	-- ([KIT_LOBBY] the desktop HUD view's frame; a full screen up in play: no
	-- world drawn, a pixel; [KIT_STUNTS_PERF] and not given to the renderer:
	-- the pixel was culled and drawn still, Brimstone Stunts' whole track)
	local r = NT.sh.world_px() or NT.hud_frame_px()
	local full = M.full_screen and M.full_screen()
	if full then
		r = {0, 0, 1, 1}
	end
	local rect = r and magic.IntRect(r[1], r[2], r[1] + r[3], r[2] + r[4]) or
			magic.IntRect(0, 0, 0, 0)
	local rk = r and table.concat(r, " ") or ""
	if S.shown_view == want then
		if S.vp and S.vp_rect ~= rk then
			S.vp_rect = rk
			S.vp:SetRect(rect)
			magic.set_preferred_viewports(full and {} or {S.vp})
		end
		return
	end
	S.shown_view, S.vp = want, nil
	-- [KIT_SIGNALS_VIEW] The world in the view's own View3D
	if want == "signals" then
		magic.set_preferred_viewports({NT.sg.world_viewport()})
		if O.set_camera then
			O.set_camera(NT.sg.node())
		end
		return
	end
	local node, cam = active_camera()
	-- The walk view with the controls' effects (controls.lua).
	-- [KIT_EDITOR_VIEW_HDR] The 3D and 2D views draw by the app's walk
	-- view's render path (skeldat's HDR one: its exposure and tonemap);
	-- the default path under an app's HDR was a frame of raw radiance,
	-- white at noon. [KIT_SK_2D_EMPTY] HDR off for 2D (floorplanner's) is
	-- as white: skeldat's light is in the reference's radiances.
	local vp
	if want == "walk" then
		vp = O.viewport and O.viewport() or M.viewport(O.scene, cam)
	else
		vp = magic.Viewport:new(O.scene, cam)
		if O.viewport then
			vp.renderPath = O.viewport().renderPath
		else
			-- [KIT_LIGHTING] the composition's lighting's (environment.lua)
			M.lit_viewport(vp, "editor", nil, node)
		end
	end
	vp:SetRect(rect)
	S.vp, S.vp_rect = vp, rk
	magic.set_preferred_viewports(full and {} or {vp})
	if O.set_camera then
		O.set_camera(node)
	end
end

-- [KIT_SK_2D_EMPTY] The ground's cell y under a point: the first cell
-- over the app's voxels (or the heightmap) below it, else ground_y. The
-- plan's first cut is from it: skeldat's ground is at 6, under the
-- constant ground_y's cut of 1.5, and its plan was empty.
-- simplified: 64 cells down at most (or depth)
local function ground_under(p, depth)
	if O.solid then
		local solid = M.with_terrain(O.solid)
		local x, z = math.floor(p.x + 0.5), math.floor(p.z + 0.5)
		local y0 = math.floor(p.y + 0.5)
		for y = y0, y0 - (depth or 64), -1 do
			if solid(x, y, z) then
				return y + 1
			end
		end
	end
	return O.ground_y
end

-- [KIT_PHONE_EDITING] The touch shell's "To the surface": the 3D camera
-- out of a cave or the ground, where a pinch has no room to zoom from (the
-- phone test of 2026-11-12): 8 over the first solid cell down from 128
-- over it (else ground_y), looking down at 45, its yaw kept
-- simplified: the camera's column only; a mountain over 128 above it is
-- landed in (the pinch then backs out)
function NT.to_surface()
	local p = S.pos or {x = 0, y = 0, z = 0}
	local y = ground_under({x = p.x, y = p.y + 128, z = p.z}, 192) + 8
	S.pos, S.pitch = {x = p.x, y = y, z = p.z}, 45
	log:info(string.format("kit editor: to the surface: the 3D camera at " ..
			"%.2f %.2f %.2f", p.x, y, p.z))
	changed()
end

-- The free camera from the app's: where it is, looking as it does
local function cam3d_from_app()
	local p, d = O.camera.worldPosition, O.camera.worldDirection
	S.pos = {x = p.x, y = p.y, z = p.z}
	S.yaw = math.deg(math.atan2(d.x, d.z))
	S.pitch = math.deg(math.asin(math.max(-1, math.min(1, -d.y))))
end

set_view = function(v)
	if not VIEW_NAMES[v] then
		return
	end
	-- [KIT_CRAG_PLAYTEST_1] 2D is the Front view in a side game, and only there
	if v == "2d" or v == "front" then
		v = M.side_game() and "front" or "2d"
	end
	-- [KIT_HUD_VIEW] Adjusting the HUD: the walk camera held still, no
	-- panels, the world not to be clicked; out to the view it came from
	if v == "hud" and S.view ~= "hud" then
		S.before_hud = S.view
		S.hud_panel_off = nil
		-- ([KIT_LOBBY] the selected element's screen shown)
		local l = M.layer_of and M.layer_of(S.primary)
		S.hud_screen = l ~= "hud" and l or nil
		close_menu()
		drop("dialog")
	end
	-- [KIT_SIGNALS_VIEW] Out to the view it came from, past a HUD view
	if v == "signals" and S.view ~= "signals" then
		S.before_signals = S.view == "hud" and S.before_hud or S.view
		close_menu()
		drop("dialog")
		E.link, S.placing = nil, nil
	end
	-- (a link's menu or the palette's popup do not outlive the view)
	if S.view == "signals" and v ~= "signals" then
		close_menu()
	end
	for _, w in pairs(W) do
		w.visible = v ~= "hud"
	end
	if v == "3d" and not S.pos then
		cam3d_from_app()
	end
	if v == "2d" and not S.cut then
		local p = O.camera.worldPosition
		S.cx, S.cz = p.x, p.z
		S.cut = ground_under(p) + 1.5
	end
	-- [KIT_PLANE] the Front view first round the walk camera, 16 m high
	if v == "front" and not S.fx then
		local p = O.camera.worldPosition
		S.fx, S.fy, S.fspan = p.x, p.y, 16
	end
	if v ~= S.view then
		S.crosshair = false
		S.from_plan = nil
	end
	S.view = v
	apply_viewport()
	log:info("kit editor: the view is " .. VIEW_NAMES[v])
	refresh()
	changed()
end
M.set_view = function(v)
	set_view(v)
end

-- [KIT_WALK_HERE] The walker put where the view's camera is, looking as it
-- does, and the Walk view; in 2D on the ground under the plan's middle,
-- the walker's yaw kept, level. In Walk and HUD nothing (false).
-- simplified: the 3D or Signals camera's place as it is, in the air or in a
-- wall too (the walker falls or is pushed out as the server puts it)
walk_here = function()
	local v = S.view
	if v ~= "2d" and v ~= "3d" and v ~= "signals" then
		log:info("kit editor: walk here: nothing in " .. VIEW_NAMES[v])
		return false
	end
	local feet
	if v == "2d" then
		local p = magic.Vector3(S.cx or 0, S.cut or 0, S.cz or 0)
		feet = M.walk_here(p, nil, 0)
		feet[2] = ground_under(p) - 0.5
	else
		local node = v == "signals" and NT.sg.node() or active_camera()
		local p, d = node.worldPosition, node.worldDirection
		feet = M.walk_here(p, math.deg(math.atan2(d.x, d.z)),
				math.deg(math.asin(math.max(-1, math.min(1, -d.y)))))
	end
	send({op = "walk_here", pos = feet})
	log:info(string.format("kit editor: walk here from %s at %.2f,%.2f,%.2f",
			VIEW_NAMES[v], feet[1], feet[2], feet[3]))
	set_view("walk")
	return true
end

-- [WB_EDITOR_VIEW_MEMORY] kit.remember(key): how this user left the
-- editor, kept on this machine under key (the app's: Workbench's
-- project), in the storage of the server's game (buildat.storage_*, the
-- client's user directory; never the server's, so never in a published
-- project): edit mode or play, the view, the 3D camera, the tabs (the
-- panel's, the palette's, the list's), the parameters' chip and whether the
-- Signals view hides its descriptions. Edit mode is asked for again
-- once the rights are known; the view and the tab put back as edit mode
-- comes on. Running or Stopped is not kept here: it is the server's (the
-- save's session, which a restart resumes), and a Stop asked by a memory
-- would throw a round away.
-- Written at most once a second (MEM.every), at once when edit mode changes,
-- and at the client's exit.
-- simplified: leaving for the launcher within a second of a change of view,
-- tab or camera loses that change (the game gets no word of a leave; a hook
-- in leave_to_menu if it matters); the palette's New tab not restored (its
-- fetch asks about the network)
local MEM = {every = 1}
function MEM.name()
	return "kit_editor_" .. MEM.key:gsub("[^%w_%-]", function(c)
		return string.format(".%02x", c:byte())
	end)
end

-- After an edit state (was: edit mode before it), and as the key comes
function MEM.restore(was)
	if not MEM.key then
		return
	end
	if MEM.edit == "asked" then
		MEM.edit = nil -- the server's answer
	elseif MEM.edit == "want" and E.state_seen then
		MEM.edit = E.can_edit and not E.editing and "asked" or nil
		if MEM.edit then
			log:info("kit editor: remembered: edit mode")
			M.set_tools(true)
		end
	end
	local t = MEM.view
	if t and E.editing and not was then
		MEM.view = nil
		-- ([KIT_EDIT_VIEW] kit/controls' edit_view wins)
		if VIEW_NAMES[t.view or ""] and (S.edit_view or "auto") == "auto" then
			set_view(t.view)
		end
		-- (a tab of that name still: "Components" is Place now)
		local known = false
		for _, names in ipairs(NT.TABS) do
			for _, n in ipairs(names) do
				known = known or n == t.tab
			end
		end
		if known and NT.tab_shown(t.tab) and t.tab ~= NT.tab() then
			NT.choose(t.tab)
		end
	end
end

-- Whether play or edit mode is known: the server's first state came, and
-- no remembered edit mode waits for its answer. An app with a mouse look
-- takes the pointer after this: on the web a lock asked for and not given
-- in 0.5 s pauses the game, and a Create's first state comes seconds into
-- the world's load (Firefox, 2026-11-19: the menu up over the editor)
function M.mode_settled()
	return E.state_seen == true and MEM.edit ~= "asked"
end

function M.remember(key)
	MEM.key = key
	local t = {}
	for k, v in (buildat.storage_read(MEM.name()) or ""):gmatch(
			"([%w_]+) ([^\n]*)") do
		t[k] = v
	end
	MEM.saved, MEM.at = nil, 0
	MEM.edit = t.mode == "edit" and "want" or nil
	MEM.view = t
	local x, y, z = tonumber(t.x), tonumber(t.y), tonumber(t.z)
	local yaw, pitch = tonumber(t.yaw), tonumber(t.pitch)
	if x and y and z and yaw and pitch then
		S.pos, S.yaw, S.pitch = {x = x, y = y, z = z}, yaw, pitch
	end
	if t.list_tab == "Game-wide" or t.list_tab == "Scene" or
			t.list_tab == "Positioned" then
		S.list_tab = t.list_tab
	end
	if t.palette_tab == "All" or t.palette_tab == "Favourites" then
		S.tab = t.palette_tab
	end
	S.sg_about_hidden = t.sg_about == "hidden" or nil
	for _, c in ipairs(NT.CATS) do
		if t.param_cat == c[1] then
			S.param_cat = c[1]
		end
	end
	log:info("kit editor: remembered for " .. key .. ": " ..
			(next(t) and (t.mode or "play") .. ", " .. tostring(t.view) ..
			", " .. tostring(t.tab) .. (S.pos and string.format(
			", the 3D camera at %.2f %.2f %.2f", S.pos.x, S.pos.y, S.pos.z) or
			"") or "nothing"))
	MEM.restore(false)
end

-- Each frame: written when it changed, at most every MEM.every seconds
-- unless edit mode changed or now (the client's exit)
function MEM.tick(dt, now)
	MEM.at = (MEM.at or 0) + dt
	local old = MEM.last or {}
	local mode = (E.editing or MEM.edit) and "edit" or "play"
	-- ([KIT_STILL_FRAMES] the last change's too, with no frame after it)
	local woken = MEM.key and buildat.woken and buildat.woken()
	if MEM.woken ~= woken and MEM.at < MEM.every then
		M.wake(MEM.every - MEM.at)
	end
	if not MEM.key or not now and MEM.at < MEM.every and
			mode == (old.mode or mode) then
		return
	end
	MEM.at, MEM.woken = 0, woken
	local t = {mode = mode}
	-- Until edit mode put them back, the remembered; out of it, the last
	local live = E.editing and not MEM.view
	t.view = live and (S.view == "hud" and S.before_hud or S.view) or
			(MEM.view or {}).view or old.view
	t.tab = live and NT.tab() or (MEM.view or {}).tab or old.tab
	t.list_tab = S.list_tab
	t.palette_tab = S.tab
	t.param_cat = S.param_cat
	t.sg_about = S.sg_about_hidden and "hidden" or nil
	if S.pos then
		t.x, t.y, t.z = string.format("%.3f", S.pos.x),
				string.format("%.3f", S.pos.y), string.format("%.3f", S.pos.z)
		t.yaw, t.pitch = string.format("%.3f", S.yaw),
				string.format("%.3f", S.pitch)
	end
	local lines = {}
	for _, k in ipairs({"mode", "view", "tab", "list_tab", "palette_tab",
			"param_cat", "sg_about", "x", "y", "z", "yaw", "pitch"}) do
		if t[k] then
			lines[#lines + 1] = k .. " " .. t[k]
		end
	end
	local data = table.concat(lines, "\n") .. "\n"
	if data ~= MEM.saved then
		MEM.saved, MEM.last = data, t
		local ok, err = buildat.storage_write(MEM.name(), data)
		if not ok then
			log:warning("kit editor: the editor's memory: " .. tostring(err))
		end
	end
end

-- [KIT_PLAN_CAPS] What the plan's cut goes through, drawn in 2D (caps.lua)
local caps
do
	local ok, err, install = buildat.run_script_file("kit/caps.lua")
	assert(ok and type(install) == "function", "kit: caps.lua: " ..
			tostring(err))
	caps = install({M = M, O = O, S = S, P = P, color = color, log = log})
end

-- [KIT_SIGNALS_VIEW] The Signals view's table and viewport (signals.lua)
do
	local ok, err, install = buildat.run_script_file("kit/signals.lua")
	assert(ok and type(install) == "function", "kit: signals.lua: " ..
			tostring(err))
	install({K = K, S = S, W = W, NT = NT, IV = IV, send = send, window = window,
		find = find, entities = entities, all_entities = all_entities,
		type_of = type_of, typed = typed, signal_kind = signal_kind,
		drawn_at = drawn_at, narrow = narrow, LONG_PRESS_US = LONG_PRESS_US,
		refresh = function() refresh() end})
end

-- [KIT_PHONE_EDITING] The touch mode's split screen (shell.lua)
do
	local ok, err, install = buildat.run_script_file("kit/shell.lua")
	assert(ok and type(install) == "function", "kit: shell.lua: " ..
			tostring(err))
	install({S = S, W = W, E = E, NT = NT, M = M, O = O, magic = magic,
		log = log, send = send, window = window, drop = drop, button = button,
		text = text, row = row, DIM = DIM, apply_viewport = apply_viewport,
		find = find,
		refresh = function() refresh() end, set_view = function(v) set_view(v) end,
		ui_utils = ui_utils, VIEW_NAMES = VIEW_NAMES})
end
-- Its field entry mode (field_entry.lua)
do
	local ok, err, install = buildat.run_script_file("kit/field_entry.lua")
	assert(ok and type(install) == "function", "kit: field_entry.lua: " ..
			tostring(err))
	install({S = S, W = W, E = E, NT = NT, magic = magic, ui_utils = ui_utils,
		log = log, window = window, drop = drop, button = button, text = text,
		edit = edit, row = row, DIM = DIM, WARN = WARN, find = find,
		refresh = function() refresh() end})
end

-- [KIT_PREFAB_ROOT] A placed prefab's root, the palette's menu on a prefab, the
-- stamp's dialog (prefabs.lua)
do
	local ok, err, install = buildat.run_script_file("kit/prefabs.lua")
	assert(ok and type(install) == "function", "kit: prefabs.lua: " ..
			tostring(err))
	install({K = K, S = S, W = W, NT = NT, send = send, window = window,
		find = find, drop = drop, drawn_at = drawn_at, vbox = vbox, BX = BX})
end

local function place_cameras()
	local w, h = screen_size()
	cam2d.orthoSize = S.span
	cam2d.aspectRatio = w / math.max(1, h)
	-- [KIT_PLAN_CAPS] A hair under the cut: an orthographic camera's near
	-- clip is 0 in Urho3D, and a voxel's top at the cut (the cut's layer's,
	-- capped) showed through its cap in patches
	cam2d_node.position = magic.Vector3(S.cx,
			(S.cut or (O.ground_y + 1.5)) - caps.CAM_UNDER, S.cz)
	if S.pos then
		cam3d.aspectRatio = w / math.max(1, h)
		cam3d_node.position = magic.Vector3(S.pos.x, S.pos.y, S.pos.z)
		cam3d_node.rotation = rot3d()
	end
	-- [KIT_PLANE] the Front view's (S.fx, S.fy its middle, S.fspan its height)
	if S.fx then
		camf.orthoSize = S.fspan
		camf.aspectRatio = w / math.max(1, h)
		-- (as near as kit/controls' side_clip has the side camera's view begin)
		camf_node.position = magic.Vector3(S.fx, S.fy, plane_z() -
				(E.state and tonumber(E.state.plane_clip) or 0.55))
	end
end

local function typing()
	return M.keys_ui()
end

local function key_held(k)
	return magic.input:GetKeyDown(k)
end

-- The movement keys ([FP]'s move_camera): 2D pans (with a selection the
-- keys move it, a press at a time), 3D flies (the faster the higher), the
-- arrows turn it with nothing selected; walking is the app's
local function move_camera(dt)
	-- [KIT_DROPDOWN_ARROWS_MOVE] an open dropdown's popup has the arrows
	-- ([JAM_EDITOR] the music editor has the arrows)
	if typing() or key_held(magic.KEY_LCTRL) or key_held(magic.KEY_RCTRL) or
			(E.menu and E.menu.held()) or ui_utils.dropdown_open() or NT.mu.on() then
		return
	end
	local shift = key_held(magic.KEY_LSHIFT) or key_held(magic.KEY_RSHIFT)
	local f, r, u = 0, 0, 0
	-- [KIT_INPUT_ACTIONS] the keys play's (input.lua)
	local held = M.key_down
	if held("forward") then f = f + 1 end
	if held("back") then f = f - 1 end
	if held("right") then r = r + 1 end
	if held("left") then r = r - 1 end
	if S.view == "2d" then
		if next(S.sel) then
			return
		end
		local k = S.span * dt
		S.cx, S.cz = S.cx + r * k, S.cz + f * k
		return
	end
	-- [KIT_PLANE] the Front view pans as the plan does, forward up
	if S.view == "front" then
		if next(S.sel) then
			return
		end
		local k = S.fspan * dt
		S.fx, S.fy = S.fx + r * k, S.fy + f * k
		return
	end
	if S.view ~= "3d" then
		return
	end
	if not next(S.sel) then
		local turn, tilt = 0, 0
		if held("nudge_right") then turn = turn + 1 end
		if held("nudge_left") then turn = turn - 1 end
		if held("nudge_forward") then tilt = tilt + 1 end
		if held("nudge_back") then tilt = tilt - 1 end
		local rate = (shift and 180 or 60) * dt
		S.yaw = S.yaw + turn * rate
		S.pitch = math.max(-89, math.min(89, S.pitch - tilt * rate))
	end
	if held("jump") then u = u + 1 end
	if held("down") then u = u - 1 end
	-- [KIT_PLAYTEST_TWEAKS] as fast as the plan pans at the zoom that sees
	-- as much: the ground's width across the view from the camera's height
	-- simplified: the height above the ground's level, not the voxels or
	-- the heightmap under it
	local h = S.pos.y - (O.ground_y - 0.5)
	local speed = math.max(4, 2 * h * math.tan(math.rad(cam3d.fov) / 2)) *
			(shift and 3 or 1) * dt
	local yaw = math.rad(S.yaw)
	S.pos = {x = S.pos.x + (math.sin(yaw) * f + math.cos(yaw) * r) * speed,
		y = S.pos.y + u * speed,
		z = S.pos.z + (math.cos(yaw) * f - math.sin(yaw) * r) * speed}
end

-- What a right or middle drag in 3D turns about or pans by: the point the
-- pointer is on, or where its ray meets the ground
local function camera_pivot(mx, my)
	local o, v = M.screen_ray(mx, my)
	local p = pick(mx, my, nil, true)
	if p and p.t then
		return o + v * p.t
	end
	return plane_at(o, v, O.ground_y - 0.5)
end

-- A 3D pan's start: the plane it slides in, through the pointer's point
-- (user's playtest, 2026-10-31: in the XZ plane, as floorplanner's).
-- [KIT_PAN_PLANE] The world-axis plane nearest the view's: its normal
-- (ax) the axis the camera looks most along -- down or up: XZ; along z: XY
-- (the gameplay plane's, seen from the side); along x: YZ. at: its ax's
-- value; with nothing under the pointer the ground (XZ), the gameplay
-- plane's depth (XY) or x 0 (YZ)
local function pan3d_start(mx, my)
	local f = rot3d() * magic.Vector3(0, 0, 1)
	local x, y, z = math.abs(f.x), math.abs(f.y), math.abs(f.z)
	local ax = y >= x and y >= z and "y" or z >= x and "z" or "x"
	local o, v = M.screen_ray(mx, my)
	local hit = pick(mx, my, nil, true)
	local c0 = ax == "y" and O.ground_y - 0.5 or ax == "z" and plane_z() or 0
	local p = hit and hit.t and o + v * hit.t or plane_at(o, v, c0, ax)
	-- ([KIT_EDITOR_PAN_ZOOM] on the sky: as far as the camera is above the
	-- ground, not 5: from high up a drag there hardly moved)
	return {dist = p and (p - cam3d_node.position):Length() or
			math.max(5, S.pos.y - (O.ground_y - 0.5)), ax = ax,
		at = p and p[ax] or c0, from = {x = S.pos.x, y = S.pos.y, z = S.pos.z}}
end

-- Whether the 3D camera looks as the plan does: straight down, north up
-- within 10 degrees
local function plan_aligned()
	local off = (S.yaw % 360 + 180) % 360 - 180
	return S.pitch >= 89.5 and math.abs(off) <= 10
end

-- [KIT_PLANE] stage 3: kit/polygon drawn and edited in the Front view
-- (polygon_edit.lua, NT.pg)
do
	local ok, err, install = buildat.run_script_file("kit/polygon_edit.lua")
	assert(ok and type(install) == "function", "kit: polygon_edit.lua: " ..
			tostring(err))
	install({S = S, E = E, NT = NT, M = M, magic = magic, log = log, send = send,
		find = find, front_at = front_at, GRID_STEPS = GRID_STEPS,
		to_screen = to_screen, px = px, SNAP_PX = SNAP_PX, drawn_at = drawn_at,
		plane_z = plane_z, type_of = type_of, palette = function() palette() end,
		plane_at = plane_at})
end

-- [JAM_EDITOR] The music editor on a song parameter (NT.mu): jam's
-- (extensions/jam/music_edit.lua), the jam app's too
require("buildat/extension/jam").editor({K = K, NT = NT, magic = magic,
	ui_utils = ui_utils, log = log})

-- [KIT_EDITOR_LOCALS] The rest of the editor: ports, press and drag, the
-- terrain and voxels tools, mouse, fingers and keys, guides, drawing and
-- M.editor (editor_input.lua)
do
	local ok, err, install = buildat.run_script_file("kit/editor_input.lua")
	assert(ok and type(install) == "function", "kit: editor_input.lua: " ..
			tostring(err))
	terrain_panel = install({aitta = aitta, ANGLE_STEPS = ANGLE_STEPS,
		angle_text = angle_text, apply_viewport = apply_viewport,
		begin_link = begin_link, BRUSH_NAMES = BRUSH_NAMES, BRUSHES = BRUSHES,
		button = button, BX = BX, camera_pivot = camera_pivot, caps = caps,
		changed = changed, close_menu = close_menu, color = color,
		context_menu = context_menu, DIM = DIM, DRAG_PX = DRAG_PX,
		drawn_at = drawn_at, drop = drop, E = E, ED = ED, entities = entities,
		find = find, fit_inspector = fit_inspector, focus = focus,
		front_at = front_at, GRID_STEPS = GRID_STEPS, grid_text = grid_text, ground_at = ground_at,
		inside = inside, inspector_window = inspector_window, K = K,
		key_held = key_held, label = label, log = log, log_bar = log_bar,
		LONG_PRESS_US = LONG_PRESS_US, M = M, made = made, magic = magic,
		make_cameras = make_cameras, MAX_BRUSH = MAX_BRUSH, MAX_RAY = MAX_RAY,
		MEM = MEM, move_camera = move_camera, name_of = name_of,
		narrow = narrow, network = network, NT = NT, O = O, over_ui = over_ui,
		P = P, palette = palette, palette_at = palette_at,
		pan3d_start = pan3d_start, people = people, pick = pick,
		place_cameras = place_cameras, place_cell = place_cell,
		PLAN_3D_MAX_H = PLAN_3D_MAX_H, plan_aligned = plan_aligned,
		plane_at = plane_at, preview = preview, px = px,
		rebuild_bar = rebuild_bar, refresh = refresh,
		release_preview = release_preview, RIGHT_CLICK_PX = RIGHT_CLICK_PX,
		rot3d = rot3d, round = round, row = row, S = S,
		screen_size = screen_size, sel_ids = sel_ids, select = select,
		send = send, set_view = set_view, show_log = show_log,
		SNAP_PX = SNAP_PX, STYLE = STYLE, T = T, text = text,
		to_screen = to_screen, touch = touch, type_of = type_of,
		typing = typing, ui_utils = ui_utils, v3 = v3, vbox = vbox,
		VIEW_KEYS = VIEW_KEYS, voxel_names = voxel_names, W = W,
		window = window})
end
end
-- vim: set noet ts=4 sw=4:
