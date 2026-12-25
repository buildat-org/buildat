-- Buildat: builtin/kit/client_lua/signals.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [KIT_SIGNALS_VIEW] The editor's Signals view (F5): a composition's links as
-- a table, over the whole window under the top bar (a flag with 18 links did
-- not fit the inspector). editor.lua runs this file and puts it at NT.sg.
--   - Left: the entities as a tree, as the Entities tab's (all three of its
--     lists in one; [KIT_SIGNALS_UI_GROUP] the Scene tab's UI elements, what is
--     under a panel with it, in a group of their own), a filter over them (id,
--     name, type); the symbol of one with
--     a link, either way, in the signals' cyan. "Add from palette" above them
--     pops up the palette's items ([KIT_PALETTE_MENU], SG.palette_popup)
--   - Middle: the selected one's name to edit, and its links, in both
--     directions, Inputs first: a row a link, flowing left to right as
--     object.member on both sides, the arrow after what it carries (the type,
--     none for a trigger), a gap between entities. Either signal, by either button, opens the link's menu
--     (Delete); the checkbox is whether it is shown in play; an entity's name
--     selects it. "+ Add link" picks an output, a target and an input here
--     (dropdowns)
--   - Right: the inspector (editor.lua's: in this view its parameters, Switch
--     parent and Un-parent, its position, and Try alone; armed, a click in the
--     list picks the parent, over the list what it says), under it a View3D of
--     the scene from a camera of its own, on the selected entity
--     ([KIT_SIGNALS_VIEWPORT] orbited by the right drag or a finger and zoomed by
--     the wheel or a pinch begun on it; the angle and the distance kept from one
--     entity to the next); one with no position (or none): what the walk camera
--     sees, no orbit. With an entity of a HUD element selected, Kit's HUD is laid
--     out in that rectangle (ui.lua's hud_box, by kit.hud_area()) and over it,
--     shown and not clicked, the element on an amber rectangle
--   - [KIT_SIGNALS_DOCS] Under each section's links its whole set of signals,
--     from the types (signal_rows): "Linked" and, dim, "Not linked", each with
--     its type, and the first sentence of the type's about for it unless the
--     view's button hides those (kept with the editor's memory). A pointer resting
--     on a signal, here or in a link's row, or a finger held on it, shows its whole
--     about (SG.hover_tick). A signal's row pressed opens the Add link form with it
--   - [KIT_SIGNALS_LIVE] While the game runs an output's row, and its link's, flash
--     when it fires, the row keeping its last value (from any player); only the
--     selected entity's, by the server's "watch" (nothing is sent otherwise). An
--     input's row has Test, with a field for its value when it takes one: M.try,
--     the inspector's Try, which Runs an Ended game first
--   - Where an entity is listed its name stands after its id; one still
--     named as placed ("kit/flag 16", or nothing) reads as its type
--   - [KIT_SIGNALS_TOGGLE] Under 1500 UI pixels of width the links and the
--     inspector with its viewport share one slot beside the list, the bar's
--     Links and Inspector buttons saying which
--   - A narrow window (a phone): one column at a time, by the bar's buttons
--     (S.touch too); the viewport under the inspector, or none in a short window.
--     Fingers scroll them
-- The world's clicks and keys are not taken here (NT.world_off()), as in the
-- HUD view; Ctrl+Z undoes, Escape goes back. The panels fill the window, so the
-- world is drawn once, in the View3D; under the panels a viewport of an empty
-- scene, on the same render path: what reads the renderer's first viewport
-- (voxel_light's, the sky's parameters) reaches the View3D's picture through it.
-- simplified: the orbit's camera may stand in a wall or under the ground; a ray
-- from the entity shortening its distance is the upgrade.
-- The View3D's texture is in UI units, soft under a UI scale above 1.
-- The entity's log window is not shown in this view.
-- The HUD in the viewport is shown, not clicked or dragged; the HUD view is for
-- that. A dropdown's list has no scrollbar past half a window: the wheel scrolls
-- it; a scrollbar or a filter of its own is the upgrade.
return function(A)
local K, S, W, NT, IV = A.K, A.S, A.W, A.NT, A.IV
local M, E, O, P = K.M, K.E, K.O, K.P
local magic = require("buildat/extension/urho3d")
local ui_utils = require("buildat/extension/ui_utils")
local log = K.log
local send, window, find, type_of, typed = A.send, A.window, A.find, A.type_of,
		A.typed
local row, text, label, button, edit = K.row, K.text, K.label, K.button, K.edit
local WARN, DIM = K.WARN, K.DIM

-- filter: the list's; hud: the HUD in the viewport as logged; add: the Add link form ({id, out, to,
-- input}); tab: the column in the slot of a window too narrow for all; area: where the viewport is
local SG = {filter = "", hud = false, add = nil, tab = "links", area = nil}
NT.sg = SG

local MARGIN = 6
-- A ScrollView's bar, shown
local BAR_W = 16
-- [KIT_SIGNALS_DOCS] The most of a type's about shown, for a package's long text
local ABOUT_BYTES = 200
-- A description beside its signal's row, under it with less room than this
local ABOUT_BESIDE = 220
-- How long the pointer rests on a signal before its text (a finger: LONG_PRESS_US)
local HOVER_US = 300000
-- A finger further than this from where it came down is scrolling
local FINGER_PX = 12
-- [KIT_SIGNALS_LIVE] An output's flash, its last value's column and the most of it
-- shown; the width of an input's value field
local FLASH_US = 600000
local LIVE_W = 96
local LIVE_CHARS = 12
local VALUE_W = 72
local LIVE_COLOR = magic.Color(1.0, 0.85, 0.3)
-- The longest name a list writes
local NAME_CHARS = 22
-- Under this root width the links and the inspector take turns
-- ([KIT_SIGNALS_DESKTOP_COLUMNS] 1500 until 2026-11-15: a desktop browser of
-- 1280-1499 CSS px had two, once the UI fit stopped shrinking the UI there)
local THREE_COLUMNS = 1200

local function kit_short(ty)
	return (tostring(ty):gsub("^kit/", ""))
end

local function main_type(e)
	return e.components and e.components[1] and e.components[1].type or
			e.kind or "?"
end

-- The name a builder gave it, nil for the one it was placed with
local function own_name(e)
	local n, ty = tostring(e.name or ""), main_type(e)
	if n == "" or n == ty or n:match("^(.*) %d+$") == ty then
		return nil
	end
	return n
end

-- "26 ui_bar" or "26 Home's bar"
local function short_name(e)
	return e.id .. " " .. (own_name(e) or kit_short(main_type(e)))
end

-- The first n bytes, not ending inside a character, and ".."
local function cut(s, n)
	return (s:sub(1, n):gsub("[\192-\255][\128-\191]*$", "")) .. ".."
end

local function clipped(s)
	return #s > NAME_CHARS and cut(s, NAME_CHARS - 2) or s
end

-- How an entity reads wherever it is shown: "◆ 21 ui_text", "◆ 21 Prep text"
function NT.entity_label(e)
	return K.ENTITY .. short_name(e)
end

-- As it is shown: its mark, and no longer than a list writes
local function shown_name(e)
	return K.ENTITY .. clipped(short_name(e))
end

-- A column: a window with a ScrollView; its body put in by put_body
local function column(key)
	local w = window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
	W[key] = w
	return w
end

local function new_view(w)
	local view = w:CreateChild("ScrollView")
	view:SetStyleAuto()
	view:SetFocusMode(magic.FM_NOTFOCUSABLE)
	view.scrollBarsAutoVisible = true
	return view
end

-- A new body for the view, kept scrolled where it was
local function put_body(view, build)
	local y = view.viewPosition.y
	local body = view:CreateChild("UIElement")
	body:SetLayout(magic.LM_VERTICAL, 3, magic.IntRect(0, 0, 2, 0))
	build(body)
	-- ([KIT_PHONE_EDITING] stage 4: a body built again in a window the touch
	-- mode sized already)
	if NT.sh.on() then
		NT.sh.touch_size(body)
	end
	-- Its width first: wider than the view, a sideways bar comes for a moment
	-- and leaves the view's position past the top
	SG.body_w(view, body)
	view.contentElement = body
	body:SetPosition(0, 0)
	view.viewPosition = magic.IntVector2(0, y)
	if view.viewPosition.x ~= 0 then
		log:warning("kit editor: signals: a body off by " .. view.viewPosition.x)
	end
	return body
end

-- A button no wider than its text, its text at the left
local function tight(parent, s, fn, down)
	local b, t = button(parent, s, fn, down)
	b.maxWidth = b.minWidth
	return b, t
end

-- A thing in a list rather than an action: no button's bevel, a fill under the
-- pointer, the selected one's fill of its own
local function item(parent, s, fn, color, selected)
	local b, t = button(parent, s, fn)
	b:SetStyle(selected and "ListItemSelected" or "ListItem")
	b.blendMode = magic.BLEND_ALPHA
	t:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
	t:SetPosition(4, 0)
	if color then
		t:SetColor(color)
	end
	return b, t
end

-- ---- [KIT_ENTITY_NAMES] An entity's name where a list shows it (4z15 (6)):
-- the hover look; its type(s) on a pointer's rest (SG.hover_tick); its menu
-- (the type, Go to, Rename) by a right click or a finger held; fn on a click.
-- The Entities tab, the inspector's title and links, Signals' list and links.
-- A list says first which window (W[key]) and view its names are in, each
-- time it is made
local NAMES = {}

local function at(e, x, y)
	local p = e.screenPosition
	return x >= p.x and y >= p.y and x < p.x + e.width and y < p.y + e.height
end

function NT.names_list(key, view)
	NAMES[key] = {w = W[key], view = view, items = {}}
end

function NT.name_item(parent, key, e, s, fn, color, selected)
	local b, t = button(parent, s, function()
		-- (the finger held for the menu: not a click)
		if not SG.tip_used() then
			fn()
		end
	end)
	-- (4z37h) a thing to pick, selected amber: Kit's lists alike
	ui_utils.selectable(b, t, selected)
	if color then
		t:SetColor(color)
	end
	local l = NAMES[key]
	if l then
		l.items[#l.items + 1] = {b = b, id = e.id, key = key}
	end
	return b, t
end

local function types_of(e)
	local t = {}
	for _, c in ipairs(e.components or {}) do
		t[#t + 1] = c.type
	end
	return #t > 0 and table.concat(t, ", ") or tostring(e.kind or "?")
end

-- The name at x, y (UI units): one of a list whose window is shown, in its
-- view, not under a menu or a dialog
local function name_at(x, y)
	if (W.ctx and at(W.ctx, x, y)) or (W.dialog and at(W.dialog, x, y)) then
		return nil
	end
	for key, l in pairs(NAMES) do
		if l.w and W[key] == l.w and l.w.visible and at(l.view or l.w, x, y) then
			for _, it in ipairs(l.items) do
				if it.b.visible and at(it.b, x, y) then
					local e = find(it.id)
					return e and {b = it.b, id = it.id, s = types_of(e),
						name = "name " .. key .. " " .. it.id,
						say = "kit editor: the type of " .. it.id .. " (" .. key .. ")"}
				end
			end
		end
	end
end

function SG.go_to(id)
	if NT.sig() then
		SG.tab = "inspector"
	end
	log:info("kit editor: to " .. id .. " by its name's menu")
	M.select(id)
	if NT.sh.on() then
		NT.sh.show("inspector")
	end
end

-- x, y: UI units
function SG.name_menu(id, x, y)
	local e, made = find(id)
	if not e then
		return
	end
	local entries = {types_of(e), {"Go to", function() SG.go_to(id) end}}
	if not made then
		entries[3] = {"Rename", function() NT.rename_dialog(e, own_name(e) or "") end}
	end
	NT.menu(entries, math.floor(x), math.floor(y))
	log:info("kit editor: the name menu of " .. id .. ": " .. types_of(e))
end

-- ---- The list
local function matches(e)
	local f = SG.filter:lower()
	if f == "" then
		return true
	end
	local s = (e.id .. " " .. tostring(e.name) .. " " ..
			main_type(e)):lower()
	return s:find(f, 1, true) ~= nil
end

-- The ids with a link, from or to them, in order
local function linked_ids()
	local set, ids = {}, {}
	for _, e in ipairs(A.all_entities()) do
		for _, c in ipairs(e.components or {}) do
			for _, l in ipairs(c.links or {}) do
				set[e.id] = true
				if l.to then
					set[l.to] = true
				end
			end
		end
	end
	for id in pairs(set) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	return set, ids
end

-- [KIT_SIGNALS_UI_GROUP] A UI element as the server's is_ui_element has it: no
-- position and a type with a `ui`
local function is_ui_element(e)
	if e.pos then
		return false
	end
	for _, c in ipairs(e.components or {}) do
		if type(type_of(c.type).ui) == "table" then
			return true
		end
	end
	return false
end

-- The Entities tab's lists, the Scene one's UI elements in a list of their own,
-- each with what is under it
local function groups()
	local tabs, indent = NT.entity_lists()
	local scene, ui = {}, {}
	local to = scene
	for _, e in ipairs(tabs.Scene) do
		if (indent[e.id] or 0) == 0 then
			to = is_ui_element(e) and ui or scene
		end
		to[#to + 1] = e
	end
	tabs.Scene, tabs.UI = scene, ui
	return tabs, indent
end

function SG.rows()
	local tabs, indent = groups()
	local ids = {}
	local linked, linked_list = linked_ids()
	NT.names_list("sg_list", SG.list_view)
	SG.list_body = put_body(SG.list_view, function(body)
		for _, name in ipairs({"Game-wide", "Scene", "UI", "Positioned"}) do
			local head = false
			for _, e in ipairs(tabs[name]) do
				if matches(e) then
					if not head then
						text(body, name, DIM)
						head = true
					end
					local d = indent[e.id] or 0
					local on = e.id == S.primary
					local own_color = on and magic.Color(1.0, 0.85, 0.3) or nil
					local b, t = NT.name_item(body, "sg_list", e,
							clipped(short_name(e)), function()
						if not NT.pick_parent(e.id) then
							M.select(e.id)
						end
					end, own_color, on)
					-- The symbol a Text of its own, for its own colour
					local m = text(b, K.ENTITY, linked[e.id] and
							magic.Color(ui_utils.rgb("focus")) or own_color)
					m:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
					m:SetPosition(4 + d * 12, 0)
					t:SetPosition(4 + d * 12 + m.width, 0)
					b.minWidth = m.width + t.width + 12 + d * 12
					-- For a driven click by whose it is
					b:SetName("select " .. e.id)
					ids[#ids + 1] = d > 0 and string.rep(">", d) .. e.id or e.id
				end
			end
		end
		if #ids == 0 then
			text(body, "None", DIM)
		end
	end)
	-- One just placed from the popup: in view
	local new = SG.reveal and SG.list_body:GetChild("select " .. SG.reveal, true)
	if new then
		SG.reveal = nil
		SG.list_view.viewPosition = magic.IntVector2(0, math.max(0,
				new.screenPosition.y - SG.list_body.screenPosition.y -
				math.floor(SG.list_view.height / 2)))
	end
	local said = "kit editor: signals: list \"" .. SG.filter .. "\" (" .. #ids ..
			"): " .. table.concat(ids, ", ")
	if said ~= SG.list_said then
		SG.list_said = said
		log:info(said)
	end
	-- For a check: what each group holds, by name
	SG.groups_said = SG.groups_said or {}
	for _, name in ipairs(SG.filter == "" and {"Game-wide", "Scene", "UI",
			"Positioned"} or {}) do
		local names = {}
		for _, e in ipairs(tabs[name]) do
			names[#names + 1] = short_name(e)
		end
		said = "kit editor: signals: group " .. name .. ": " ..
				table.concat(names, ", ")
		if said ~= SG.groups_said[name] then
			SG.groups_said[name] = said
			log:info(said)
		end
	end
	said = "kit editor: signals: linked marks: " .. table.concat(linked_list, ", ")
	if said ~= SG.marks_said then
		SG.marks_said = said
		log:info(said)
	end
end

-- ---- The links
-- [KIT_SCENE_PACKAGES] Its target: an id, or "<name>" (to_name: that name in
-- the player's scene)
local function to_of(l)
	return l.to or "\"" .. tostring(l.to_name) .. "\""
end

local function link_key(id, l)
	return id .. "." .. l.output .. " " .. to_of(l) .. "." .. l.input
end

local function unlink(id, ci, l)
	log:info("kit editor: signals: unlinked " .. id .. "." .. l.output ..
			" -> " .. to_of(l) .. "." .. l.input)
	send({op = "unlink", id = id, comp = ci - 1, output = l.output, to = l.to,
		to_name = l.to_name, input = l.input})
end

local function toggle_visible(id, ci, l)
	log:info("kit editor: signals: " .. id .. "." .. l.output .. " -> " ..
			to_of(l) .. "." .. l.input .. (l.visible and " hidden" or " shown") ..
			" in play")
	send({op = "link_visible", id = id, comp = ci - 1, output = l.output,
		to = l.to, to_name = l.to_name, input = l.input, visible = not l.visible})
end

-- A link's menu, under the signal: both of a row's signals open it, by either
-- button (the right one's press in SG.pressed)
local function link_menu(c)
	if W.ctx then
		W.ctx:Remove()
	end
	local p = c.b.screenPosition
	local w = window(magic.HA_LEFT, magic.VA_TOP, p.x, p.y + c.b.height)
	W.ctx = w
	w.priority = 10
	ui_utils.dim_behind(w, "kit link menu")
	text(w, c.l.output .. " → " .. c.l.input, DIM)
	button(w, "Delete", function()
		W.ctx:Remove()
		W.ctx = nil
		unlink(c.id, c.ci, c.l)
	end)
	-- On the screen whole
	local root = magic.ui.root
	w:SetPosition(math.max(0, math.min(p.x, root.width - w.width)),
			math.max(0, math.min(p.y + c.b.height, root.height - w.height)))
	log:info("kit editor: signals: the menu of " .. link_key(c.id, c.l))
end

-- A press anywhere: past the menu it closes it; the right button on a signal
-- opens that link's (a Button's Released is the left button's alone)
function SG.pressed(x, y, right)
	local sc = magic.ui.scale
	x, y = x / sc, y / sc
	SG.tip_held = nil
	-- [KIT_ENTITY_NAMES] (in any view; past a menu the editor closes it,
	-- NT.menu_press, here below)
	local name = right and E.editing and name_at(x, y)
	if not NT.sig() then
		return name and SG.name_menu(name.id, x, y)
	end
	-- (on its button a click after this does not open the popup again)
	SG.popup_was_up = W.ctx ~= nil and W.ctx == SG.popup
	if W.ctx and not at(W.ctx, x, y) then
		W.ctx:Remove()
		W.ctx = nil
	end
	if name then
		return SG.name_menu(name.id, x, y)
	end
	if right and SG.links_view and at(SG.links_view, x, y) then
		for _, c in ipairs(SG.cells or {}) do
			if at(c.b, x, y) then
				return link_menu(c)
			end
		end
	end
end
magic.SubscribeToEvent("MouseButtonDown", function(_, data)
	local m = magic.input:GetMousePosition()
	SG.pressed(m.x, m.y, data:GetInt("Button") == magic.MOUSEB_RIGHT)
end)
-- The fingers down, for the one held on a signal (the editor's are the world's)
SG.fingers = {}
local win_tip_at
magic.SubscribeToEvent("TouchBegin", function(_, data)
	local x, y = data:GetInt("X"), data:GetInt("Y")
	SG.pressed(x, y, false)
	-- [KIT_PARAM_ABOUT] any touch takes a tapped tip away; one on a tap
	-- element puts its tip up at its end, if it did not move
	if SG.stuck then
		log:info("kit editor: the tapped tip hidden: " .. SG.stuck.name)
		SG.stuck = nil
		SG.tip_hide()
	end
	local sc = magic.ui.scale
	SG.fingers[data:GetInt("TouchID")] = {x = x, y = y, x0 = x, y0 = y,
		t0 = buildat.get_time_us(), tip = E.editing and not W.ctx and
		win_tip_at(x / sc, y / sc, true) or nil}
end)
magic.SubscribeToEvent("TouchMove", function(_, data)
	local f = SG.fingers[data:GetInt("TouchID")]
	if f then
		f.x, f.y = data:GetInt("X"), data:GetInt("Y")
		f.moved = f.moved or math.abs(f.x - f.x0) + math.abs(f.y - f.y0) > FINGER_PX *
				magic.ui.scale
	end
end)
magic.SubscribeToEvent("TouchEnd", function(_, data)
	local f = SG.fingers[data:GetInt("TouchID")]
	if f and f.tip and not f.moved then
		SG.stuck = f.tip
		log:info("kit editor: tapped " .. f.tip.name)
	end
	SG.fingers[data:GetInt("TouchID")] = nil
end)

-- Shown in play: a checkbox and its label, both the button
local function shown_check(r, id, ci, l)
	local b, t = item(r, "Shown", function() toggle_visible(id, ci, l) end)
	b:SetName("visible " .. link_key(id, l))
	local c = b:CreateChild("CheckBox")
	c:SetStyleAuto()
	c.checked = l.visible and true or false
	-- The button under it takes the click
	c.enabled = false
	c:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
	c:SetPosition(4, 0)
	-- The touch mode's box at the touch size (the sweep of 2026-11-12: 13
	-- pixels; touch_size does not go into a button)
	local T = NT.sh.on() and NT.sh.TOUCH
	if T then
		c:SetFixedSize(T, T)
	end
	local cw = T and T + 4 or 20
	t:SetPosition(cw + 4, 0)
	return b, t, t.width + cw + 8, cw + 6
end

-- What a link passes on: the output's type, or the input's where the output
-- says any; "" where the input takes no value (a trigger, whatever is sent)
local function carries(x)
	local c = x.from and x.from.components and x.from.components[x.ci]
	local out = c and A.signal_kind(type_of(c.type), "outputs", x.l.output) or
			"any"
	local inn = "any"
	for _, tc in ipairs(x.to and x.to.components or {}) do
		local kind = A.signal_kind(type_of(tc.type), "inputs", x.l.input)
		if kind then
			inn = kind
			break
		end
	end
	if inn == "none" then
		return ""
	end
	return out == "any" and inn or out
end

-- The links as a table, a link to a row, flowing left to right, as
-- object.member: "◆ 18 timer.done  number →  ◆ 16 bar.value  [ ] Shown". Inputs and
-- outputs alike, the selected entity repeated on each. The names stand against
-- their dots, the dots in a column; the arrow has spare room on both sides and
-- the checkbox the right edge. rows: {first = a new other entity, from, from_id,
-- to, to_id, ci, l}.
-- simplified: a window too narrow for that writes the selected entity as its id
-- alone, drops the checkbox's label and shortens the other names, then scrolls
-- sideways.
local function link_table(body, rows, self_id)
	local DOT, ARROW, INDENT = 5, 20, 8
	local widest = {lname = 0, lsig = 0, kind = 0, rname = 0, rsig = 0, check = 0}
	local built = {}
	for i, x in ipairs(rows) do
		if x.first and i > 1 then
			body:CreateChild("UIElement"):SetFixedHeight(10)
		end
		local r = row(body)
		r:SetLayout(magic.LM_HORIZONTAL, 0, magic.IntRect(INDENT, 0, 0, 0))
		local cells = {}
		local function entity(e, id, key)
			local goal = e and e.id or id
			local c = {s = e and NT.entity_label(e) or K.ENTITY .. tostring(id),
				own = goal == self_id, short = K.ENTITY .. tostring(goal)}
			c.b, c.t = NT.name_item(r, "sg_links", e or {id = goal},
					e and shown_name(e) or c.s, function()
				-- ([KIT_SCENE_PACKAGES] a name in the player's scene: no one
				-- entity to go to)
				if type(goal) ~= "number" then
					return
				end
				-- ([KIT_SIGNALS_PARENT_LEFTOVERS] Switch parent armed: picked)
				if not NT.pick_parent(goal) then
					M.select(goal)
				end
			end)
			c.t:SetAlignment(magic.HA_RIGHT, magic.VA_CENTER)
			c.t:SetPosition(-1, 0)
			if goal == self_id then
				-- It is what the page is about: nothing to go to
				c.b.enabled = false
			else
				c.b:SetName("goto " .. tostring(goal))
			end
			cells[key] = c
			widest[key] = math.max(widest[key], c.t.width + 5)
		end
		local function signal(s, key, name, about)
			local c = {id = x.from_id, ci = x.ci, l = x.l}
			c.b, c.t = item(r, s, function()
				if not SG.tip_used() then
					link_menu(c)
				end
			end, magic.Color(ui_utils.rgb("focus")))
			c.t:SetPosition(1, 0)
			c.b:SetName(name .. link_key(x.from_id, x.l))
			SG.cells[#SG.cells + 1] = c
			if key == "lsig" and x.from_id == self_id then
				SG.flasher((x.ci - 1) .. " " .. x.l.output, c.b, c.t,
						magic.Color(ui_utils.rgb("focus")))
			end
			SG.tip(c.b, name .. link_key(x.from_id, x.l), about)
			cells[key] = c
			widest[key] = math.max(widest[key], c.t.width + 5)
		end
		local function dot()
			text(r, "."):SetFixedWidth(DOT)
		end
		entity(x.from, x.from_id, "lname")
		dot()
		local fc = x.from and x.from.components and x.from.components[x.ci]
		signal(x.l.output, "lsig", "signal ", fc and
				SG.about_of(type_of(fc.type), "outputs", x.l.output))
		cells.gap1 = r:CreateChild("UIElement")
		x.kind = carries(x)
		-- (a space's width from the arrow)
		cells.kind = text(r, x.kind == "" and "" or x.kind .. " ", DIM)
		cells.kind:SetTextAlignment(magic.HA_RIGHT)
		if x.kind ~= "" then
			-- (minWidth: its text's own, the row may have stretched it)
			widest.kind = math.max(widest.kind, cells.kind.minWidth + 4)
		end
		text(r, "→"):SetFixedWidth(ARROW)
		cells.gap2 = r:CreateChild("UIElement")
		entity(x.to, x.to_id, "rname")
		dot()
		local into
		for _, tc in ipairs(x.to and x.to.components or {}) do
			into = into or SG.about_of(type_of(tc.type), "inputs", x.l.input)
		end
		signal(x.l.input, "rsig", "signal in ", into)
		cells.gap3 = r:CreateChild("UIElement")
		local check, t, w, box_w = shown_check(r, x.from_id, x.ci, x.l)
		cells.check, cells.check_t, cells.box_w = check, t, box_w
		widest.check = math.max(widest.check, w)
		built[i] = cells
		if x.kind ~= "" then
			SG.kinds[#SG.kinds + 1] = x.l.output .. ">" .. x.l.input .. " " .. x.kind
		end
	end
	local function spare_now()
		return SG.links_w - (INDENT + widest.lname + widest.lsig + widest.kind +
				widest.rname + widest.rsig + 2 * DOT + ARROW + widest.check)
	end
	-- Too narrow: the selected entity's name, on every row, as its id alone
	if spare_now() < 0 then
		for _, key in ipairs({"lname", "rname"}) do
			if built[1][key].own then
				widest[key] = 0
				for _, cells in ipairs(built) do
					local c = cells[key]
					c.t:SetText(c.short)
					widest[key] = math.max(widest[key], c.t.width + 5)
				end
			end
		end
	end
	-- Then the checkbox alone: a name says more than a label on every row
	if spare_now() < 0 then
		widest.check = built[1].box_w
		for _, cells in ipairs(built) do
			cells.check_t.visible = false
		end
	end
	-- Then the other names shorter, down to what still tells them apart
	local over = -spare_now()
	if over > 0 then
		local key = built[1].lname.own and "rname" or "lname"
		local w = math.max(60, widest[key] - over)
		for _, cells in ipairs(built) do
			local c = cells[key]
			for n = #c.s - 2, 4, -1 do
				if c.t.width + 5 <= w then
					break
				end
				c.t:SetText(cut(c.s, n))
			end
		end
		widest[key] = w
	end
	local spare = math.max(0, spare_now())
	local around = math.floor(spare * 0.25)
	for _, cells in ipairs(built) do
		for _, key in ipairs({"lname", "lsig", "rname", "rsig"}) do
			cells[key].b:SetFixedWidth(widest[key])
		end
		cells.gap1:SetFixedWidth(around)
		cells.kind:SetFixedWidth(widest.kind)
		cells.gap2:SetFixedWidth(around)
		cells.gap3:SetFixedWidth(spare - 2 * around)
		cells.check:SetFixedWidth(widest.check)
	end
	return #rows
end

-- This entity's links, by target and then by input, in the order first met
local function outputs(body, e)
	local order, targets = {}, {}
	for ci, c in ipairs(e.components or {}) do
		for _, l in ipairs(c.links or {}) do
			local g = targets[to_of(l)]
			if not g then
				g = {to = to_of(l), inputs = {}, by = {}}
				targets[to_of(l)] = g
				order[#order + 1] = g
			end
			local i = g.by[l.input]
			if not i then
				i = {}
				g.by[l.input] = i
				g.inputs[#g.inputs + 1] = i
			end
			i[#i + 1] = {ci = ci, l = l}
		end
	end
	local rows = {}
	for _, g in ipairs(order) do
		local to, first = find(g.to), true
		for _, i in ipairs(g.inputs) do
			for _, x in ipairs(i) do
				rows[#rows + 1] = {first = first, from = e, from_id = e.id, to = to,
					to_id = g.to, ci = x.ci, l = x.l}
				first = false
			end
		end
	end
	return link_table(body, rows, e.id)
end

-- The links into this entity, by source
local function inputs(body, e)
	local rows = {}
	for _, src in ipairs(A.all_entities()) do
		local first = true
		for ci, c in ipairs(src.components or {}) do
			for _, l in ipairs(c.links or {}) do
				if l.to == e.id then
					rows[#rows + 1] = {first = first, from = src, from_id = src.id,
						to = e, to_id = e.id, ci = ci, l = l}
					first = false
				end
			end
		end
	end
	return link_table(body, rows, e.id)
end

-- The outputs it has, {label, "<comp index> <output>"}
local function output_choices(e)
	local r = {}
	for ci, c in ipairs(e.components or {}) do
		local t = type_of(c.type)
		for _, o in ipairs(t.outputs or {}) do
			r[#r + 1] = {o .. typed(t, "outputs", o), (ci - 1) .. " " .. o}
		end
	end
	return r
end

local function input_choices(e)
	local r, seen = {}, {}
	for _, c in ipairs(e and e.components or {}) do
		local t = type_of(c.type)
		for _, i in ipairs(t.inputs or {}) do
			if not seen[i] then
				seen[i] = true
				r[#r + 1] = {i .. typed(t, "inputs", i), i}
			end
		end
	end
	return r
end

local function pick(body, what, choices, current, fn)
	local d = ui_utils.dropdown(body, choices, current, fn, {label = what,
		fill = true, label_width = 62, none = #choices > 0 and "Choose" or nil})
	-- A popup goes as tall as its list and past the window's edge: the list
	-- scrolled within half a window
	d.listView.maxHeight = math.floor(magic.ui.root.height / 2)
	-- For a driven click by which it is
	d:SetName("signals " .. what)
end

-- [KIT_PHONE_EDITING] stage 4, the touch mode's form: steps, each a list of
-- buttons (named "link <step> <value>", an entity's "link <step> <type> <id>",
-- for a drive): an output, its target,
-- the target's input, which links them; from an input's row (a.into) a
-- source, then its output
local function add_steps(body, e)
	local a = SG.add
	SG.form_at = body:CreateChild("UIElement")
	local function others(choices)
		local r = {}
		for _, x in ipairs(A.entities()) do
			if x.id ~= e.id and x.kind ~= "scene" and #choices(x) > 0 then
				r[#r + 1] = {NT.entity_label(x), x.id,
					kit_short(main_type(x)) .. " " .. x.id}
			end
		end
		return r
	end
	local other = a.other and find(a.other)
	local steps = a.into and {
		{"source", "pick a source", function() return others(output_choices) end,
			"other"},
		{"output", "pick the source's output", function()
			return output_choices(other or {})
		end, "out"},
	} or {
		{"output", "pick an output", function() return output_choices(e) end, "out"},
		{"target", "pick a target", function() return others(input_choices) end,
			"other"},
		{"input", "pick the target's input", function()
			return input_choices(other)
		end, "input"},
	}
	local n, step = 0, nil
	for i, st in ipairs(steps) do
		if a[st[4]] == nil then
			n, step = i, st
			break
		end
	end
	local function link()
		local comp, output = tostring(a.out):match("^(%d+) (.*)$")
		local from, to = a.into and a.other or e.id, a.into and e.id or a.other
		SG.add = nil
		if comp and from and to and a.input then
			log:info("kit editor: signals: linked " .. from .. "." .. output ..
					" -> " .. to .. "." .. a.input)
			send({op = "link", id = from, comp = tonumber(comp), output = output,
				to = to, input = a.input})
		end
		SG.links()
	end
	if not step then
		SG.add = nil
		return
	end
	text(body, "Add link, step " .. n .. " of " .. #steps .. ": " .. step[2],
			LIVE_COLOR)
	local choices = step[3]()
	for _, c in ipairs(choices) do
		button(body, c[1], function()
			a[step[4]] = c[2]
			log:info("kit editor: signals: add link: " .. step[1] .. " " ..
					tostring(c[2]))
			if n == #steps then
				return link()
			end
			SG.form_new = true
			SG.links()
		end):SetName("link " .. step[1] .. " " .. tostring(c[3] or c[2]))
	end
	if #choices == 0 then
		text(body, "None", DIM)
	end
	tight(row(body), "Cancel", function()
		SG.add = nil
		SG.links()
	end):SetName("link cancel")
end

-- [KIT_SIGNALS_DOCS] The form either way: from the selected entity (its output,
-- a target and its input), or with a.into into it (a source and its output, its
-- input). a.other: the target or the source
local function add_form(body, e)
	if NT.sh.on() then
		return add_steps(body, e)
	end
	local a = SG.add
	SG.form_at = body:CreateChild("UIElement")
	local function others(what, choices)
		local r = {}
		for _, x in ipairs(A.entities()) do
			if x.id ~= e.id and x.kind ~= "scene" and #choices(x) > 0 then
				r[#r + 1] = {NT.entity_label(x), x.id}
			end
		end
		pick(body, what, r, a.other, function(v)
			a.other = v
			a[what == "From" and "out" or "input"] = nil
			log:info("kit editor: signals: add link: " .. what:lower() .. " " ..
					tostring(v))
			SG.links()
		end)
	end
	local other = a.other and find(a.other)
	local outs = output_choices(a.into and (other or {}) or e)
	local inns = input_choices(a.into and e or other)
	a.out = a.out or (outs[1] and outs[1][2])
	a.input = a.input or (inns[1] and inns[1][2])
	local function pick_out()
		pick(body, "Output", outs, a.out, function(v)
			a.out = v
			log:info("kit editor: signals: add link: output " .. tostring(v))
		end)
	end
	if a.into then
		others("From", output_choices)
		pick_out()
	else
		pick_out()
		others("Target", input_choices)
	end
	pick(body, "Input", inns, a.input, function(v)
		a.input = v
		log:info("kit editor: signals: add link: input " .. tostring(v))
	end)
	local r = row(body)
	tight(r, "Link", function()
		local comp, output = tostring(a.out):match("^(%d+) (.*)$")
		if not (comp and a.other and a.input) then
			E.status = "Add link: pick an output, " .. (a.into and "a source" or "a target") ..
					" and an input"
			return SG.status()
		end
		E.status = ""
		local from, to = a.into and a.other or e.id, a.into and e.id or a.other
		log:info("kit editor: signals: linked " .. from .. "." .. output .. " -> " ..
				to .. "." .. a.input)
		send({op = "link", id = from, comp = tonumber(comp), output = output,
			to = to, input = a.input})
	end)
	tight(r, "Done", function()
		SG.add = nil
		SG.links()
	end)
end

-- ---- [KIT_SIGNALS_DOCS] What a type says of itself and its signals
-- key "what" with no name, or "inputs"/"outputs" and the signal's. Text a package
-- wrote: read as strings only, clipped
function SG.about_of(t, key, name)
	local s = type(t.about) == "table" and t.about[key]
	if name then
		s = type(s) == "table" and s[name]
	end
	if type(s) ~= "string" or s == "" then
		return nil
	end
	return #s > ABOUT_BYTES and cut(s, ABOUT_BYTES) or s
end

local function first_sentence(s)
	return s:match("^(.-[.!?])%s") or s
end

-- An entity's signals of a side as its types declare them (sorted; that is what
-- the client is sent), each {name, ci, kind, about, owner, linked}. Outputs a
-- component's own, as a link's; inputs by name, as a link's, as input_choices.
-- simplified: an input two components share reads as the first's that has one
function SG.declared(e, key)
	local r, seen, into = {}, {}, {}
	if key == "inputs" then
		for _, src in ipairs(A.all_entities()) do
			for _, c in ipairs(src.components or {}) do
				for _, l in ipairs(c.links or {}) do
					if l.to == e.id then
						into[l.input] = true
					end
				end
			end
		end
	end
	for ci, c in ipairs(e.components or {}) do
		local t, out = type_of(c.type), {}
		for _, l in ipairs(key == "outputs" and c.links or {}) do
			out[l.output] = true
		end
		for _, name in ipairs(t[key] or {}) do
			local about = SG.about_of(t, key, name)
			local s = key == "inputs" and seen[name]
			if s then
				s.about = s.about or about
			else
				s = {name = name, ci = ci, about = about, owner = kit_short(c.type),
					kind = A.signal_kind(t, key, name) or "any",
					linked = (key == "inputs" and into[name] or out[name]) or false}
				seen[name] = s
				r[#r + 1] = s
			end
		end
	end
	return r
end

-- A row's click: the form, with this signal on the selected entity's side
local function row_pressed(e, key, s)
	if SG.tip_used() then
		return
	end
	if key == "inputs" then
		SG.add = {id = e.id, into = true, input = s.name}
	else
		SG.add = {id = e.id, out = (s.ci - 1) .. " " .. s.name}
	end
	SG.form_new = true
	log:info("kit editor: signals: add link: " .. (key == "inputs" and "into " or
			"out of ") .. e.id .. " by its " .. s.name)
	SG.links()
end

-- [KIT_SIGNALS_LIVE] An output's last value while the game runs; an input's Test
-- and value field. Their width
local function row_extras(e, key, x, typed_in)
	local s = x.s
	if key == "outputs" then
		if not E.running then
			return 0
		end
		local k = (s.ci - 1) .. " " .. s.name
		x.live = text(x.r, "", magic.Color(ui_utils.rgb("text")))
		x.live:SetFixedWidth(LIVE_W)
		x.live:SetName("signals live " .. k)
		SG.live_text[k] = x.live
		SG.flasher(k, x.b, x.t, s.linked and magic.Color(ui_utils.rgb("focus")) or DIM)
		return LIVE_W
	end
	local vk = e.id .. "/" .. s.name
	local w = 0
	if s.kind ~= "none" then
		local f = edit(x.r, E.try_values[vk] or "", function(v)
			E.try_values[vk] = v
		end)
		f:SetName("signals value " .. s.name)
		f:SetFixedWidth(VALUE_W)
	elseif typed_in then
		x.r:CreateChild("UIElement"):SetFixedWidth(VALUE_W)
	end
	if typed_in then
		w = VALUE_W
	end
	local b = tight(x.r, "Test", function()
		M.try(e.id, s.name, s.kind, E.try_values[vk])
	end)
	b:SetName("test " .. s.name)
	return w + b.minWidth + 4
end

-- Rows of signals: its name and type in columns, its first sentence beside them
-- where that leaves room for it, else under them, both wrapped
local function signal_rows(body, e, key, list, head)
	if #list == 0 then
		return
	end
	text(body, head, DIM)
	local INDENT, GAP = 8, 6
	local several = #(e.components or {}) > 1
	local built, name_w, kind_w, extra_w = {}, 0, 0, 0
	local typed_in = false
	for _, s in ipairs(list) do
		typed_in = typed_in or s.kind ~= "none"
	end
	for _, s in ipairs(list) do
		local x = {s = s}
		x.r = row(body)
		x.r:SetLayout(magic.LM_HORIZONTAL, 0, magic.IntRect(INDENT, 0, 0, 0))
		x.b, x.t = item(x.r, s.name, function() row_pressed(e, key, s) end,
				s.linked and magic.Color(ui_utils.rgb("focus")) or DIM)
		local name = "row " .. (key == "inputs" and "in " or "out " .. (s.ci - 1) ..
				" ") .. s.name
		x.b:SetName(name)
		x.t:SetPosition(1, 0)
		SG.tip(x.b, name, s.about)
		x.kind = text(x.r, s.kind .. (several and " " .. s.owner or ""), DIM)
		-- A row for its description under it, hidden (out of the layout) when
		-- that goes beside it (the sweep of 2026-11-12: made after all the rows,
		-- the descriptions were listed after them)
		x.under = row(body)
		x.under:SetLayout(magic.LM_HORIZONTAL, 0, magic.IntRect(INDENT * 2, 0, 0, 0))
		x.under.visible = false
		name_w = math.max(name_w, x.t.width + 10)
		kind_w = math.max(kind_w, x.kind.minWidth + GAP)
		built[#built + 1] = x
		extra_w = math.max(extra_w, row_extras(e, key, x, typed_in))
	end
	local room = SG.links_w - INDENT - name_w - kind_w - extra_w
	local show = not S.sg_about_hidden
	for _, x in ipairs(built) do
		x.b:SetFixedWidth(name_w)
		x.kind:SetFixedWidth(kind_w)
		if show and x.s.about then
			local beside = room >= ABOUT_BESIDE
			local parent = beside and x.r or x.under
			x.under.visible = not beside
			local d = text(parent, first_sentence(x.s.about), DIM)
			d:SetWordwrap(true)
			d:SetFixedWidth(beside and room or SG.links_w - INDENT * 2)
			SG.about_lines = SG.about_lines + 1
			SG.about_rows[#SG.about_rows + 1] = d
		end
		SG.about_rows[#SG.about_rows + 1] = x.kind
	end
end

-- A side's signals, linked and not; its not linked ones for the log
local function declared_rows(body, e, key, none_either)
	local list = SG.declared(e, key)
	local on, off, said = {}, {}, {}
	for _, s in ipairs(list) do
		local l = s.linked and on or off
		l[#l + 1] = s
		if not s.linked then
			said[#said + 1] = s.name .. " " .. s.kind
		end
	end
	signal_rows(body, e, key, on, "Linked")
	signal_rows(body, e, key, off, "Not linked")
	if #list == 0 and none_either then
		text(body, "None", DIM)
	end
	return table.concat(said, ", ")
end

-- ---- [KIT_SIGNALS_LIVE] What the selected entity's outputs do
-- What flashes for an output (key "<comp index> <output>"): built with the table
function SG.flasher(key, b, t, color)
	SG.flashers[key] = SG.flashers[key] or {}
	table.insert(SG.flashers[key], {b = b, t = t, color = color})
end

local function flash(key, on)
	for _, f in ipairs(SG.flashers[key] or {}) do
		local w = f.b.width
		f.b:SetStyle(on and "ListItemSelected" or "ListItem")
		f.b.blendMode = magic.BLEND_ALPHA
		f.b:SetFixedWidth(w)
		f.t:SetColor(on and LIVE_COLOR or f.color)
	end
end

local function show_live(key)
	local l, t = SG.live[key], SG.live_text[key]
	if l and t then
		t.text = #l.v > LIVE_CHARS and cut(l.v, LIVE_CHARS) or l.v
	end
	if l and l.till then
		flash(key, true)
	end
end

-- The server told only while this view shows an entity it may watch: again on
-- each state (force), the server ignoring what it knows; it drops one that left
-- a session
function SG.watch(force)
	local want = 0
	if E.editing and NT.sig() and S.primary then
		local e, made = find(S.primary)
		want = e and not made and e.kind ~= "scene" and e.id or 0
	end
	if want ~= (SG.watching or 0) then
		SG.live = {}
	elseif not (force and want ~= 0) then
		return
	end
	SG.watching = want
	-- [KIT_WATCH_REFUSED_PLAY] Out of edit mode the server refuses it and
	-- has dropped the watch itself (watch_flush)
	if E.editing then
		send({op = "watch", id = want})
	end
end

function SG.fired(a)
	if type(a) ~= "table" or tonumber(a.id) ~= SG.watching then
		return
	end
	local now = buildat.get_time_us()
	for _, o in ipairs(type(a.fired) == "table" and a.fired or {}) do
		if type(o) == "table" then
			local key = tostring(o[1]) .. " " .. tostring(o[2])
			local v = tostring(o[3] or "")
			SG.live[key] = {v = v == "" and "fired" or v, till = now + FLASH_US}
			log:info("kit editor: signals: fired " .. tostring(a.id) .. " " .. key ..
					": \"" .. v .. "\" x" .. tostring(o[4]))
			show_live(key)
		end
	end
end

local function live_tick()
	local now = buildat.get_time_us()
	for key, l in pairs(SG.live or {}) do
		if l.till and now >= l.till then
			l.till = nil
			flash(key, false)
		elseif l.till then
			M.wake((l.till - now) / 1e6)
		end
	end
end

-- ---- A signal's whole text, on a pointer's rest or a finger held
-- ([KIT_SCENES_REMOVE_TIP] win: the key in W of another window, the Scenes
-- dialog's dimmed Remove: a list of that window's, gone with it; a list a
-- window, each drawn anew when its content is). [KIT_PARAM_ABOUT] tap: an
-- element in b a finger's tap on shows the text until the next touch (the
-- inspector's parameter's name)
function SG.tip(b, name, about, win, tap)
	if not about then
		return
	elseif win then
		SG.win_tips = SG.win_tips or {}
		local wt = SG.win_tips[win]
		if not (wt and wt.w == W[win]) then
			wt = {key = win, w = W[win], list = {}}
			SG.win_tips[win] = wt
		end
		wt.list[#wt.list + 1] = {b = b, s = about, name = name,
			tap = tap, key = win, w = W[win], say = "kit editor: the tip of " .. name}
	else
		SG.tips[#SG.tips + 1] = {b = b, s = about, name = name}
	end
end

-- A click after a finger held to read: not a click. True once
function SG.tip_used()
	local used = SG.tip_held
	SG.tip_held = nil
	return used
end

function SG.tip_hide()
	if SG.tip_win then
		SG.tip_win:Remove()
		SG.tip_win, SG.tip_on = nil, nil
	end
end

local function tip_show(c)
	SG.tip_hide()
	local root = magic.ui.root
	local w = window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
	SG.tip_win, SG.tip_on = w, c.name
	-- ([KIT_PARAM_ABOUT] over the tool's hint, editor_input.lua's guide_hud:
	-- it covered a tapped parameter's text)
	w.priority = 95
	w.opacity = 1
	w:SetVar("FollowsRoot", "1")
	local t = text(w, c.s)
	-- (a name's type as wide as it is)
	local width = math.min(c.id and t.width + 12 or 360, 360, root.width - 2 * MARGIN)
	t:SetWordwrap(true)
	t:SetFixedWidth(width - 12)
	w:SetFixedWidth(width)
	local p = c.b.screenPosition
	local y = p.y + c.b.height + 2
	if y + w.height > root.height - MARGIN then
		y = math.max(MARGIN, p.y - w.height - 2)
	end
	w:SetPosition(math.max(MARGIN, math.min(p.x, root.width - width - MARGIN)), y)
	log:info((c.say or "kit editor: signals: the text of " .. c.name) .. " at " ..
			w.position.x ..
			" " .. w.position.y .. " " .. w.width .. " " .. w.height .. " in " ..
			root.width .. "x" .. root.height .. ": " .. c.s)
end

-- A window's tip at x, y (UI units; tap: its tap element there), not under a
-- dialog of another window
win_tip_at = function(x, y, tap)
	for key, wt in pairs(SG.win_tips or {}) do
		if W[key] ~= wt.w then
			SG.win_tips[key] = nil
		elseif wt.w.visible and at(wt.w, x, y) and (key == "dialog" or
				not (W.dialog and at(W.dialog, x, y))) then
			for _, k in ipairs(wt.list) do
				local b = tap and k.tap or not tap and k.b
				if b and b.visible and at(b, x, y) then
					return k
				end
			end
		end
	end
end

-- [KIT_PARAM_ABOUT] A tap on a tip's tap element: its text up until the next
-- touch
local function stuck_tick()
	local k = SG.stuck
	if k and W[k.key] == k.w and k.w.visible and k.b.visible then
		if SG.tip_on ~= k.name then
			tip_show(k)
		end
		return true
	end
	SG.stuck = nil
end

-- Each frame: which signal the pointer rests on, or the one finger holds still
function SG.hover_tick()
	if stuck_tick() then
		return
	end
	local x, y, need, t0
	local f, n = nil, 0
	for _, g in pairs(SG.fingers) do
		f, n = g, n + 1
	end
	if n == 1 and not f.moved then
		x, y, need, t0 = f.x, f.y, A.LONG_PRESS_US, f.t0
	elseif n == 0 and not S.touch then
		local m = magic.input:GetMousePosition()
		x, y, need = m.x, m.y, HOVER_US
	end
	local c
	if x and E.editing and not W.ctx and not ui_utils.dropdown_open() then
		local sc = magic.ui.scale
		x, y = x / sc, y / sc
		if NT.sig() and SG.links_view and W.sg_links and W.sg_links.visible and
				at(SG.links_view, x, y) then
			for _, k in ipairs(SG.tips or {}) do
				if at(k.b, x, y) then
					c = k
					break
				end
			end
		end
		c = c or win_tip_at(x, y) or name_at(x, y)
	end
	if not c then
		SG.tip_at, SG.tip_since = nil, nil
		return SG.tip_hide()
	end
	local now = buildat.get_time_us()
	if SG.tip_at ~= c.name then
		SG.tip_at, SG.tip_since = c.name, t0 or now
		SG.tip_hide()
	end
	if SG.tip_on ~= c.name and now - SG.tip_since >= need then
		SG.tip_held = t0 and true or nil
		-- [KIT_ENTITY_NAMES] A finger held on a name: its menu, which says the
		-- type (the touch mode's long press is the context menu)
		if t0 and c.id then
			SG.tip_hide()
			return SG.name_menu(c.id, x, y)
		end
		tip_show(c)
	elseif SG.tip_on ~= c.name then
		M.wake((need - (now - SG.tip_since)) / 1e6)
	end
end

-- The form's top at the view's, again each frame until it stays put: the
-- body's new texts are scaled to the text size in the frame after (the sweep
-- of 2026-11-12: the touch mode's step heading half above the view)
function SG.form_in_view()
	local at, body = SG.form_at, SG.links_body
	if not (SG.form_scroll and at and body and SG.links_view) then
		SG.form_scroll = nil
		return
	end
	local y = math.max(0, at.screenPosition.y - body.screenPosition.y)
	SG.links_view.viewPosition = magic.IntVector2(0, y)
	if y == SG.form_y then
		SG.form_scroll = nil
		log:info("kit editor: signals: the form in view, from " .. y .. ", scrolled to " ..
				SG.links_view.viewPosition.y)
	end
	SG.form_y = y
end

function SG.links()
	local e, is_made = nil, false
	if S.primary then
		e, is_made = find(S.primary)
	end
	local title = "Select an entity on the left"
	if e then
		local own = own_name(e)
		title = "Signals of " .. K.ENTITY .. e.id .. " " .. (own and own .. " (" ..
				main_type(e) .. ")" or main_type(e))
	end
	if SG.add and (not e or SG.add.id ~= e.id) then
		SG.add = nil
	end
	SG.cells, SG.links_drawn_w, SG.kinds = {}, SG.links_w, {}
	SG.tips, SG.about_lines, SG.about_rows, SG.form_at = {}, 0, {}, nil
	SG.flashers, SG.live_text = {}, {}
	SG.watch()
	if not E.running then
		SG.live = {}
	end
	NT.names_list("sg_links", SG.links_view)
	SG.links_body = put_body(SG.links_view, function(body)
		local tr = row(body)
		local tt = text(tr, title, magic.Color(1.0, 0.85, 0.3))
		if e then
			local tb = tight(tr, S.sg_about_hidden and "Show descriptions" or
					"Hide descriptions", function()
				S.sg_about_hidden = not S.sg_about_hidden or nil
				log:info("kit editor: signals: descriptions " ..
						(S.sg_about_hidden and "hidden" or "shown"))
				SG.links()
			end)
			tb:SetName("signals about")
			tt:SetWordwrap(true)
			tt:SetFixedWidth(SG.links_w - tb.minWidth - 8)
			if not S.sg_about_hidden then
				local several = #(e.components or {}) > 1
				for _, c in ipairs(e.components or {}) do
					local what = SG.about_of(type_of(c.type), "what")
					if what then
						local d = text(body, (several and kit_short(c.type) .. ": " or "") ..
								what, DIM)
						d:SetWordwrap(true)
						d:SetFixedWidth(SG.links_w)
						SG.about_lines = SG.about_lines + 1
					end
				end
			end
		end
		SG.status_text = text(body, E.status or "", WARN)
		SG.status_text.visible = (E.status or "") ~= "" and not S.reparent
		if not e then
			return
		end
		if is_made then
			text(body, "Made in play, or a player: its links can't be edited", DIM)
			return
		end
		-- Its name, what is typed kept as the table is drawn again
		local nr = row(body)
		local nl = label(nr, "Name")
		nl:SetFixedWidth(nl.minWidth + 6)
		if SG.name_of ~= e.id then
			SG.name_of, SG.name_text = e.id, nil
		end
		local function rename()
			log:info("kit editor: signals: renamed " .. e.id .. " to \"" ..
					tostring(SG.name_text or own_name(e) or "") .. "\"")
			send({op = "rename", id = e.id,
				name = SG.name_text or own_name(e) or ""})
			SG.name_text = nil
		end
		local f = edit(nr, SG.name_text or own_name(e) or "", function(s)
			SG.name_text = s
		end)
		f:SetName("signals name")
		-- ([KIT_PHONE_EDITING] stage 4: the touch mode's field entry rules)
		NT.fe.extra["signals name"] = NT.sh.on() and {name = "signals name",
			key = "signals name", k = "name", e = e, kind = "text", d = {},
			long = false,
			f = {name = "name", type = "text", max_length = 64},
			old = own_name(e) or "", apply = function(v)
				SG.name_text = v
				rename()
			end} or nil
		magic.SubscribeToEvent(f, "TextFinished", rename)
		tight(nr, "Rename", rename)
		body:CreateChild("UIElement"):SetFixedHeight(8)
		text(body, "Inputs", magic.Color(ui_utils.rgb("text")))
		if SG.add and SG.add.into then
			add_form(body, e)
		end
		local inn = inputs(body, e)
		local unused_in = declared_rows(body, e, "inputs", inn == 0)
		body:CreateChild("UIElement"):SetFixedHeight(12)
		local head = row(body)
		local ol = label(head, "Outputs")
		ol:SetFixedWidth(ol.minWidth + 12)
		local b = tight(head, SG.add and "+ Add link: close" or "+ Add link",
				function()
			SG.add = not SG.add and {id = e.id} or nil
			-- (the touch mode's steps below a pane's foot: in view)
			SG.form_new = SG.add ~= nil and NT.sh.on() or nil
			log:info("kit editor: signals: add link " ..
					(SG.add and "open" or "closed"))
			SG.links()
		end, SG.add ~= nil)
		b:SetName("add link")
		if SG.add and not SG.add.into then
			add_form(body, e)
		end
		local out = outputs(body, e)
		local unused_out = declared_rows(body, e, "outputs", out == 0)
		local said = "kit editor: signals: " .. e.id .. " " .. short_name(e) ..
				": " .. out .. " out, " .. inn .. " in; " ..
				table.concat(SG.kinds, ", ")
		if said ~= SG.links_said then
			SG.links_said = said
			log:info(said)
		end
		said = "kit editor: signals: " .. e.id .. " not linked: in " .. unused_in ..
				"; out " .. unused_out
		if said ~= SG.unused_said then
			SG.unused_said = said
			log:info(said)
		end
	end)
	for key in pairs(SG.live or {}) do
		show_live(key)
	end
	-- A form asked for by a row further down: in view
	if SG.form_new and SG.form_at then
		SG.form_scroll, SG.form_y = true, nil
		SG.form_in_view()
	end
	SG.form_new = nil
	-- For a drive: what the column came to, and whether anything left its width
	local right, left = 0, SG.links_view.screenPosition.x
	for _, d in ipairs(SG.about_rows) do
		right = math.max(right, d.screenPosition.x + d.width - left)
	end
	local said = "kit editor: signals: rows of " .. tostring(e and e.id) .. ": " ..
			SG.about_lines .. " descriptions, " .. #SG.tips .. " texts, to " .. right ..
			" of " .. SG.links_w + 20 .. ", body " .. SG.links_body.width
	if said ~= SG.rows_said then
		SG.rows_said = said
		log:info(said)
	end
end

-- A refusal or what a form lacks, as people() would have said it. With Switch
-- parent armed over the list, which it is picked from: the one column up
-- whichever others take turns
function SG.status()
	if SG.status_text then
		SG.status_text.text = E.status or ""
		SG.status_text.visible = (E.status or "") ~= "" and not S.reparent
	end
	local t = SG.armed_text
	if t then
		local was = SG.filter_h
		t.visible = S.reparent ~= nil
		t.text = S.reparent and E.status or ""
		t:SetFixedWidth(W.sg_list.width - 12)
		SG.filter_h = 60 + (S.reparent and t.height + 4 or 0)
		if SG.filter_h ~= was then
			SG.layout(true)
		end
	end
end

-- Escape: a Switch parent armed, the form; true when taken
function SG.escape()
	if S.reparent then
		NT.arm_parent(nil)
		return true
	end
	if SG.add then
		SG.add = nil
		SG.links()
		return true
	end
	return false
end

-- A view's key while typing in the filter
function SG.view_key(key, keys)
	if not NT.sig() then
		return false
	end
	for _, action in pairs(keys) do
		if M.key(action, key) then
			return true
		end
	end
	return false
end

-- ---- The viewport
function SG.node()
	if not SG.cam_node then
		SG.cam_node = O.scene:CreateChild("kit_camera_signals")
		SG.cam = SG.cam_node:CreateComponent("Camera")
	end
	return SG.cam_node
end

-- Made once and kept, hidden out of this view (hidden it draws nothing): the
-- lighting (kit.lit_viewport) holds on to the viewports. What the window's
-- viewports are to be in this view
function SG.world_viewport()
	if SG.under then
		return SG.under
	end
	local w = window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
	w.visible = false
	-- Under the HUD drawn over it (kit/ui_*: down to -1040; markers -1500),
	-- over the client's own picture of the world (-10000)
	w.priority = -9000
	w.opacity = 1
	-- ([KIT_UI_INPUT_GATE] the pointer on it the view's, kit.over_ui)
	w:SetVar("kit_view", "1")
	SG.view_win = w
	local v = w:CreateChild("View3D")
	v:SetFixedSize(160, 120)
	-- For a driven press by whose it is
	v:SetName("signals view")
	v:SetView(O.scene, (SG.node() and SG.cam), false)
	SG.view3d = v
	local vp = v:GetViewport()
	local scene = magic.Scene.new()
	scene:CreateComponent("Octree")
	local zone = scene:CreateChild("zone"):CreateComponent("Zone")
	zone.boundingBox = magic.BoundingBox(-1000, 1000)
	zone.fogColor = magic.Color(0, 0, 0)
	SG.under_scene = scene
	SG.under = magic.Viewport:new(scene,
			scene:CreateChild("camera"):CreateComponent("Camera"))
	if O.viewport then
		local rp = O.viewport().renderPath
		SG.under.renderPath = rp
		vp.renderPath = rp
	else
		M.lit_viewport(SG.under, "signals", function(rp)
			vp.renderPath = rp
		end, SG.cam_node)
	end
	return SG.under
end

function M.hud_area()
	local n = SG.area and M.selected and P.nodes[M.selected()]
	local on = n and type(n.show) == "table" and type(n.show.ui) == "table"
	if (on or false) ~= SG.hud then
		SG.hud = on or false
		log:info("kit editor: signals: the HUD in the viewport " ..
				(SG.hud and "on" or "off"))
	end
	return on and SG.area or nil
end

-- [KIT_SIGNALS_VIEWPORT] The camera round the selected entity, as the 3D view's
-- orbit reads: the pointer's right drag and fingers, begun on the viewport alone
-- (nothing over it, an entity with a position shown); the wheel over it. The
-- angle and the distance stay as another entity is selected
SG.orbit = {yaw = 40, pitch = 32, dist = 6}
SG.orbit_fingers = {}
local WEB = buildat.get_env("BUILDAT_PAGE_HTTPS") ~= nil

-- [KIT_PHONE_EDITING] The touch mode's viewport with no entity of a position
-- selected: round the middle of those placed, back far enough for them all
-- (the sweep of 2026-11-12: the walk camera's picture read as the Walk view).
-- The middle and the box's diagonal, or nil
local function scene_middle()
	local lo, hi
	for _, x in ipairs(A.entities()) do
		if x.pos then
			local p = A.drawn_at(x)
			local v = {p.x, p.y, p.z}
			lo, hi = lo or {v[1], v[2], v[3]}, hi or {v[1], v[2], v[3]}
			for i = 1, 3 do
				lo[i], hi[i] = math.min(lo[i], v[i]), math.max(hi[i], v[i])
			end
		end
	end
	if not lo then
		return nil
	end
	return magic.Vector3((lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2,
			(lo[3] + hi[3]) / 2), math.sqrt((hi[1] - lo[1]) ^ 2 +
			(hi[2] - lo[2]) ^ 2 + (hi[3] - lo[3]) ^ 2)
end

-- Pixels
local function orbit_at(x, y)
	local sc, a = magic.ui.scale, SG.area
	local e = NT.sig() and S.primary and find(S.primary)
	x, y = x / sc, y / sc
	local round = e and e.pos or NT.sig() and NT.sh.on() and scene_middle()
	-- ([KIT_UI_INPUT_GATE] the viewport's window is the view's: kit_view;
	-- none while a menu or a dialog of the view's is up)
	return a and round and not W.ctx and not W.dialog and
			not M.over_ui(x * sc, y * sc) and
			x >= a.x and y >= a.y and x < a.x + a.w and y < a.y + a.h
end

local function orbit_turn(dx, dy, k)
	local o = SG.orbit
	o.yaw = (o.yaw + dx * k) % 360
	-- Short of straight up and down: the view does not flip
	o.pitch = math.max(-89, math.min(89, o.pitch + dy * k))
end

local function orbit_zoom(f)
	SG.orbit.dist = math.max(1, math.min(100, SG.orbit.dist * f))
end

magic.SubscribeToEvent("MouseButtonDown", function(_, data)
	if data:GetInt("Button") == magic.MOUSEB_RIGHT then
		local m = magic.input:GetMousePosition()
		SG.dragging = orbit_at(m.x, m.y)
	end
end)
magic.SubscribeToEvent("MouseButtonUp", function(_, data)
	if data:GetInt("Button") == magic.MOUSEB_RIGHT then
		SG.dragging = nil
	end
end)
magic.SubscribeToEvent("MouseMove", function(_, data)
	if SG.dragging then
		-- (let go outside the window, the Up may not come)
		SG.dragging = M.mouse_held(magic.MOUSEB_RIGHT)
		orbit_turn(data:GetInt("DX"), data:GetInt("DY"), 0.3)
	end
end)
magic.SubscribeToEvent("MouseWheel", function(_, data)
	local m = magic.input:GetMousePosition()
	if orbit_at(m.x, m.y) then
		-- In notches; the web's in tenths (its SDL port counts them so)
		local w = data:GetInt("Wheel")
		orbit_zoom(0.8 ^ math.max(-10, math.min(10, WEB and w / 10 or w)))
	end
end)
-- One finger orbits, as slowly as a finger does in 3D; two pinch, and what is left
-- of a pinch moves nothing until all are up
magic.SubscribeToEvent("TouchBegin", function(_, data)
	local x, y = data:GetInt("X"), data:GetInt("Y")
	if orbit_at(x, y) then
		SG.orbit_fingers[data:GetInt("TouchID")] = {x = x, y = y}
	end
end)
magic.SubscribeToEvent("TouchMove", function(_, data)
	local id = data:GetInt("TouchID")
	local f = SG.orbit_fingers[id]
	if not f then
		return
	end
	local x, y = data:GetInt("X"), data:GetInt("Y")
	local o
	for oid, of in pairs(SG.orbit_fingers) do
		if oid ~= id then
			o = of
		end
	end
	if o then
		SG.pinched = true
		orbit_zoom(math.max(1, math.sqrt((f.x - o.x) ^ 2 + (f.y - o.y) ^ 2)) /
				math.max(1, math.sqrt((x - o.x) ^ 2 + (y - o.y) ^ 2)))
	elseif not SG.pinched then
		orbit_turn(x - f.x, y - f.y, 0.15)
	end
	f.x, f.y = x, y
end)
magic.SubscribeToEvent("TouchEnd", function(_, data)
	SG.orbit_fingers[data:GetInt("TouchID")] = nil
	if not next(SG.orbit_fingers) then
		SG.pinched = nil
	end
end)

-- A check's question: how far the list and the links are scrolled
magic.SubscribeToEvent("command_seq:kit_sg_scroll", function(_, data)
	log:info(string.format("kit editor: signals: scrolled: list %d, links %d (%s)",
			SG.list_view and SG.list_view.viewPosition.y or -1,
			SG.links_view and SG.links_view.viewPosition.y or -1,
			data:GetString("Param")))
end)

-- Each frame: the camera; the layout as the window or the bar changes
function SG.tick()
	-- (a name's type in any view, [KIT_ENTITY_NAMES])
	SG.hover_tick()
	if not NT.sig() or not SG.view3d then
		return
	end
	SG.layout()
	SG.form_in_view()
	live_tick()
	local sideways = SG.links_view and SG.links_view.horizontalScrollBar.visible
	if sideways ~= SG.sideways_said then
		SG.sideways_said = sideways
		log:info("kit editor: signals: a sideways bar: " .. tostring(sideways) .. " of " ..
				tostring(S.primary))
	end
	-- [KIT_SIGNALS_HSCROLL] the inspector's, for a check
	local iv = W.inspector and W.inspector.visible and IV.view
	local isw = iv and iv.horizontalScrollBar.visible
	if tostring(isw) .. " " .. tostring(S.primary) ~= SG.insp_sideways_said then
		SG.insp_sideways_said = tostring(isw) .. " " .. tostring(S.primary)
		local b = iv and iv.contentElement
		log:info("kit editor: signals: the inspector's sideways bar: " .. tostring(isw) ..
				" of " .. tostring(S.primary) .. (b and string.format(", body %d in %d",
				b.width, iv.width) or ""))
	end
	local walk = O.camera
	local wc = walk:GetComponent("Camera")
	SG.cam.fov, SG.cam.nearClip, SG.cam.farClip = wc.fov, wc.nearClip, wc.farClip
	-- [KIT_SIGNALS_NEAR_CLIP] Round an entity, a near clip of its distance's:
	-- the walk camera's was a side camera's (controls.lua's, metres off in the
	-- Crag Trial, 4z15 (9)) and an entity zoomed up to was gone
	local function near(d)
		SG.cam.nearClip = math.max(0.01, d / 100)
	end	local e = S.primary and find(S.primary)
	local shows
	local mid, size
	if not (e and e.pos) and NT.sh.on() then
		mid, size = scene_middle()
	end
	if mid then
		local o = SG.orbit
		local q = magic.Quaternion(o.pitch, o.yaw, 0)
		SG.cam_node.rotation = q
		SG.cam_node.position = mid + q * magic.Vector3(0, 0, -math.max(o.dist, size))
		near(math.max(o.dist, size))
		shows = "the middle of the scene"
	elseif e and e.pos then
		local at = A.drawn_at(e)
		local o = SG.orbit
		local q = magic.Quaternion(o.pitch, o.yaw, 0)
		SG.cam_node.rotation = q
		SG.cam_node.position = at + q * magic.Vector3(0, 0, -o.dist)
		near(o.dist)
		shows = "entity " .. e.id
		-- For a check: as a gesture ends, and as the entity moves
		if not (SG.dragging or next(SG.orbit_fingers)) then
			local said = string.format("kit editor: signals: the camera on %d at " ..
					"%.2f %.2f %.2f: yaw %.1f, pitch %.1f, distance %.2f, near %.3f",
					e.id, at.x, at.y, at.z, o.yaw, o.pitch, o.dist, SG.cam.nearClip)
			if said ~= SG.camera_said then
				SG.camera_said = said
				log:info(said)
			end
		end
	else
		SG.cam_node.position = walk.worldPosition
		SG.cam_node.direction = walk.worldDirection
		shows = "what the walk camera shows"
	end
	if shows ~= SG.shows then
		SG.shows = shows
		local p = SG.cam_node.worldPosition
		log:info(string.format("kit editor: signals: the viewport shows %s, " ..
				"from %.2f %.2f %.2f", shows, p.x, p.y, p.z))
	end
end

-- ---- The columns
-- simplified: the columns' shares fixed; dragging their edges is the upgrade
local function fit(win, view, body, x, y, w, h, above)
	-- [KIT_SIGNALS_FONT_FIT] What is new in it scaled to the editor's text
	-- size first (as the frame would after this), so the sizes below,
	-- the screen's room and right at any text size, are not scaled again
	-- (a new column was 80 % of its room at a text size of 80 % until the
	-- next layout)
	if magic.ui_text_scale then
		magic.ui_text_scale(win, S.font or 1)
	end
	win:SetPosition(x, y)
	win:SetFixedSize(w, h)
	-- Sized from the root: not to hold the client's fit down (update_ui_fit)
	win:SetVar("FollowsRoot", "1")
	if view then
		-- The body first: wider than a narrowed view, a sideways bar comes for
		-- a moment and leaves the view's position past the top
		SG.body_w(view, body, w - 12)
		view:SetFixedSize(w - 12, h - 12 - (above or 0))
	end
end

function SG.body_w(view, body, view_w)
	if body then
		-- Room for its bar (hidden, the bar's width is not yet what it is shown at)
		local w = (view_w or view.width) - math.max(view.verticalScrollBar.width, BAR_W) - 8
		body.minWidth = w
		-- A narrower window: the layout keeps a width it had
		body.width = w
	end
end

-- What the window has room for: "wide" all three columns, "two" the list and
-- one of the others, "narrow" one column
local function mode_now()
	if A.narrow() then
		return "narrow"
	end
	return magic.ui.root.width < THREE_COLUMNS and "two" or "wide"
end

-- The column in the slot: "two" has the list up anyway
local function tab_now(mode)
	return mode == "two" and SG.tab == "list" and "links" or SG.tab
end

-- Whether a column is up
local function shown(tab)
	local mode = SG.mode
	return mode == "wide" or (mode == "two" and tab == "list") or
			tab_now(mode) == tab
end

function SG.layout(force)
	local root, bar = magic.ui.root, W.bar
	local top = bar and bar.screenPosition.y + bar.height + MARGIN or 40
	local rw, rh = root.width, root.height
	local was_mode = SG.mode
	SG.mode = mode_now()
	SG.is_narrow = SG.mode == "narrow"
	-- [KIT_PHONE_EDITING] stage 4, the touch mode's: the list, the links and
	-- the inspector each the shell's pane (one at a time), the viewport the
	-- world's rect (shell.lua)
	local pr = NT.sh.on() and NT.sh.pane_rect
	local key = table.concat({rw, rh, top, SG.mode, tab_now(SG.mode)}, " ")
	if pr then
		key = table.concat(pr, " ") .. " " .. table.concat(NT.sh.world, " ") ..
				" " .. NT.sh.pane
	end
	if key == SG.laid and not force then
		SG.area_update()
		return
	end
	SG.laid = key
	local h = rh - top - MARGIN
	local lx, lw, mx, mw, rx, rcw
	if pr then
		local pane, wr = NT.sh.pane, NT.sh.world
		local x, y, pw, ph = pr[1], pr[2], pr[3], pr[4]
		rcw = pw
		SG.links_w = pw - 12 - BAR_W - 8
		if W.sg_list then
			W.sg_list.visible = pane == "sg_list"
			fit(W.sg_list, SG.list_view, SG.list_body, x, y, pw, ph, SG.filter_h)
		end
		if W.sg_links then
			W.sg_links.visible = pane == "sg_links"
			fit(W.sg_links, SG.links_view, SG.links_body, x, y, pw, ph)
		end
		if W.sg_view then
			W.sg_view.visible = wr[4] > 12
			fit(W.sg_view, nil, nil, wr[1], wr[2], wr[3], math.max(13, wr[4]))
			SG.view3d:SetFixedSize(math.max(1, wr[3] - 12), math.max(1, wr[4] - 12))
		end
		if W.inspector and IV.view then
			W.inspector.visible = pane == "inspector"
			IV.view.contentElement.maxWidth = 2147483647
			fit(W.inspector, IV.view, IV.view.contentElement, x, y, pw, ph)
			local b = IV.view.contentElement
			b.maxWidth = b.minWidth
		end
	else
		if SG.is_narrow then
			lx, mx, rx = MARGIN, MARGIN, MARGIN
			lw, mw, rcw = rw - 2 * MARGIN, rw - 2 * MARGIN, rw - 2 * MARGIN
		elseif SG.mode == "two" then
			lw = math.floor(math.max(180, math.min(360, rw * 0.18)))
			mw = rw - lw - 3 * MARGIN
			rcw = mw
			lx, mx, rx = MARGIN, 2 * MARGIN + lw, 2 * MARGIN + lw
		else
			lw = math.floor(math.max(180, math.min(360, rw * 0.18)))
			rcw = math.floor(math.max(420, math.min(640, rw * 0.36)))
			mw = rw - lw - rcw - 4 * MARGIN
			lx, mx, rx = MARGIN, 2 * MARGIN + lw, 3 * MARGIN + lw + mw
		end
		SG.links_w = mw - 12 - BAR_W - 8
		if W.sg_list then
			W.sg_list.visible = shown("list")
			fit(W.sg_list, SG.list_view, SG.list_body, lx, top, lw, h, SG.filter_h)
		end
		if W.sg_links then
			W.sg_links.visible = shown("links")
			fit(W.sg_links, SG.links_view, SG.links_body, mx, top, mw, h)
		end
		-- The viewport's height: a 4:3 picture of the column, at most 45 percent
		local vh = math.floor(math.min(h * 0.45, (rcw - 12) * 0.75)) + 12
		local on_right = shown("inspector")
		-- A short narrow window (a phone held sideways): the inspector alone
		local no_view = SG.is_narrow and h < 320
		if no_view then
			vh = -MARGIN
		end
		if W.sg_view then
			W.sg_view.visible = on_right and not no_view
			fit(W.sg_view, nil, nil, rx, top + h - vh, rcw, vh)
			SG.view3d:SetFixedSize(rcw - 12, math.max(1, vh - 12))
		end
		if W.inspector and IV.view then
			W.inspector.visible = on_right
			-- (free while fit sets its least, which may have grown)
			IV.view.contentElement.maxWidth = 2147483647
			fit(W.inspector, IV.view, IV.view.contentElement, rx, top, rcw, h - vh - MARGIN)
			-- [KIT_SIGNALS_HSCROLL] The inspector's body no wider either: the layout
			-- grew it a frame later to the view's inner width, its fields under
			-- the vertical bar and a sideways bar for them (the links' table may
			-- scroll sideways, its body stays free)
			local b = IV.view.contentElement
			b.maxWidth = b.minWidth
		end
	end
	SG.area_update()
	if SG.links_view and SG.links_drawn_w and SG.links_drawn_w ~= SG.links_w then
		SG.links()
	end
	-- The inspector's fields are made at a width: made again at a new one
	local was = SG.inspector_w
	SG.inspector_w = rcw
	-- A new mode too: the bar's buttons with it (the refresh's layout finds both
	-- the same)
	if (was and was ~= rcw) or (was_mode and was_mode ~= SG.mode) then
		A.refresh()
	end
	local r = {}
	for _, k in ipairs({"sg_list", "sg_links", "inspector", "sg_view"}) do
		local w = W[k]
		if w and w.visible then
			r[#r + 1] = string.format("%s %d %d %d %d", k, w.position.x, w.position.y,
					w.width, w.height)
		end
	end
	local said = "kit editor: signals: columns in " .. rw .. "x" .. rh ..
			" under " .. top .. ": " .. table.concat(r, ", ")
	if said ~= SG.columns_said then
		SG.columns_said = said
		log:info(said)
	end
end

function SG.area_update()
	local w = SG.view_win
	if not (NT.sig() and w and w.visible) then
		SG.area = nil
		return
	end
	local v, a = SG.view3d, SG.area or {}
	local p = v.screenPosition
	a.x, a.y, a.w, a.h, a.node, a.cam = p.x, p.y, v.width, v.height, SG.cam_node,
			SG.cam
	-- (ui.lua's clickable: the HUD drawn here takes no clicks)
	a.signals = true
	SG.area = a
end

-- The inspector just built into its window (editor.lua's inspector_window)
function SG.inspector(win, view)
	view.scrollBarsAutoVisible = true
	SG.laid = nil
	SG.layout(true)
end

-- [KIT_EDIT_MODE_FPS] What SG.bar's buttons depend on
function SG.bar_key()
	local mode = mode_now()
	return mode .. " " .. tostring(tab_now(mode))
end

-- The columns that take turns, in the bar
function SG.bar(bar_button)
	local mode = mode_now()
	-- (the touch mode's are panes, its "...")
	if mode == "wide" or NT.sh.on() then
		return
	end
	for _, c in ipairs({{"list", "Entities"}, {"links", "Links"},
			{"inspector", "Inspector"}}) do
		if mode == "narrow" or c[1] ~= "list" then
			bar_button(c[2], nil, function()
				SG.tab = c[1]
				log:info("kit editor: signals: the column " .. c[2])
				A.refresh()
			end, tab_now(mode) == c[1])
		end
	end
end

local function close()
	-- The ordinary inspector counts for the fit again
	if W.inspector then
		W.inspector:SetVar("FollowsRoot", "")
	end
	if W.sg_list then
		W.sg_list:Remove()
		W.sg_list, SG.list_view, SG.list_body, SG.armed_text = nil, nil, nil, nil
	end
	if W.sg_links then
		W.sg_links:Remove()
		W.sg_links, SG.links_view, SG.links_body, SG.status_text = nil, nil, nil,
				nil
	end
	if SG.view_win then
		SG.view_win.visible = false
		W.sg_view = nil
	end
	SG.tip_hide()
	SG.tips, SG.tip_at, SG.tip_since = nil, nil, nil
	SG.watch()
	SG.flashers, SG.live_text = {}, {}
	SG.area, SG.laid, SG.shows, SG.cells, SG.links_drawn_w = nil, nil, nil, nil, nil
	SG.inspector_w, SG.mode = nil, nil
	SG.add = nil
	SG.dragging, SG.orbit_fingers, SG.pinched = nil, {}, nil
end

-- [KIT_PALETTE_MENU] The palette as a big dropdown under the list's button, W.ctx
-- as any menu here (Escape, a press outside close it): what is picked closes it.
-- A type with no position is placed and selected, here; another is armed as by
-- the palette, in the view this one came from for the click on the world.
-- simplified: 3 columns, fewer where they do not fit; a label wider than a window
-- scrolls sideways
function SG.palette_popup(cols)
	if W.ctx then
		W.ctx:Remove()
	end
	local w = window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
	W.ctx, SG.popup = w, w
	w.priority = 10
	ui_utils.dim_behind(w, "kit palette menu")
	-- Sized from the root: not to hold the client's fit down (update_ui_fit)
	w:SetVar("FollowsRoot", "1")
	local items = NT.palette_items("All")
	local view = new_view(w)
	local body = put_body(view, function(b)
		local r
		for i, it in ipairs(items) do
			if i % cols == 1 % cols then
				r = row(b)
			end
			button(r, it.label, function()
				W.ctx:Remove()
				W.ctx = nil
				log:info("kit editor: signals: picked " .. it.label)
				if NT.positionless(it) then
					return NT.place_now(it)
				end
				M.set_view(S.before_signals or "walk")
				NT.choose("Place")
				NT.arm(it)
			end)
		end
		if #items == 0 then
			text(b, "None", DIM)
		end
	end)
	local root, a = magic.ui.root, SG.add_button
	local side = 12 + view.verticalScrollBar.width + 8
	local fw, fh = body.width + side, body.height + 16
	local room_w, room_h = root.width - 2 * MARGIN, root.height - 2 * MARGIN
	if fw > room_w and cols > 1 then
		return SG.palette_popup(cols - 1)
	end
	local p = a.screenPosition
	-- Under the button, scrolled in the room there; a short window: all of it
	local x, y = math.min(p.x, root.width - fw - MARGIN), p.y + a.height
	local below = root.height - y - MARGIN
	if below < 200 then
		y, below = MARGIN, room_h
	end
	fw, fh = math.min(fw, room_w), math.min(fh, below)
	fit(w, view, body, math.max(MARGIN, x), y, fw, fh)
	view.viewPosition = magic.IntVector2(0, 0)
	log:info(string.format("kit editor: signals: the palette's popup, %d items " ..
			"in %d columns, %d %d %d %d in %dx%d", #items, cols, w.position.x,
			w.position.y, fw, fh, root.width, root.height))
end

-- With the editor's other windows, on every state
function SG.refresh()
	if not NT.sig() then
		return close()
	end
	if not W.sg_list then
		local w = column("sg_list")
		SG.add_button = button(w, "Add from palette", function()
			if not SG.popup_was_up then
				SG.palette_popup(3)
			end
		end)
		SG.add_button:SetFixedHeight(26)
		local r = row(w)
		r:SetFixedHeight(26)
		local fl = label(r, "Filter")
		fl:SetFixedWidth(fl.minWidth + 6)
		local f = edit(r, SG.filter, function(s)
			SG.filter = s
			SG.rows()
		end)
		f:SetName("signals filter")
		f.minWidth = 40
		SG.filter_h = 60
		SG.armed_text = text(w, "", WARN)
		SG.armed_text:SetWordwrap(true)
		SG.armed_text.visible = false
		SG.list_view = new_view(w)
	end
	if not W.sg_links then
		SG.links_view = new_view(column("sg_links"))
	end
	SG.world_viewport()
	W.sg_view = SG.view_win
	SG.view_win.visible = true
	SG.layout(true)
	SG.rows()
	SG.links()
	SG.watch(true)
	SG.status()
	SG.layout(true)
end
end
-- vim: set noet ts=4 sw=4:
