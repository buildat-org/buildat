-- Buildat: apps/floorplanner/main/client_lua/panel.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- The few widgets the editor's panels are made of, on the default style
-- init.lua sets. A panel is rebuilt whole when what it shows changes.
local magic = require("buildat/extension/urho3d")
local ui_utils = require("buildat/extension/ui_utils")
local M = {}

-- A control's press (Released) or entry (TextFinished): M.used(e) first,
-- when set (an action of the user's: notices.lua's, [FP_NOTICES])
local function on_use(e, event, f)
	magic.SubscribeToEvent(e, event, function(...)
		if M.used then
			M.used(e)
		end
		return f(...)
	end)
end

-- **The editor's text size** ([KIT_EDITOR_FONT]): the client's preference
-- floorplanner_font, a percent (default 80), set in the game settings;
-- every window and text the editor puts on the screen is drawn at it,
-- by M.scale() each frame (only what is new or changed is scaled)
local font = buildat.declare_preference and
		buildat.declare_preference("floorplanner_font", function(v)
			font = v
			-- Made again at it: a panel rescaled would keep what its code
			-- set on it since at the old one
			if M.font_changed then
				M.font_changed()
			end
		end) or 80
local scaled = {}
function M.track(e)
	scaled[#scaled + 1] = e
	return e
end
function M.share()
	return font / 100
end
function M.scale()
	if not magic.ui_text_scale then
		return
	end
	local kept = {}
	for _, e in ipairs(scaled) do
		-- Gone (removed) reads as an error
		if pcall(magic.ui_text_scale, e, font / 100) then
			kept[#kept + 1] = e
		end
	end
	scaled = kept
end

-- A window at a corner of the screen: halign/valign as SetAlignment takes.
-- pane (a pane's window: the editor's own): in the touch mode a body in a
-- view that scrolls is given instead (shell.lua's M.pane_wrap), and M.top
-- of it is the window
M.outer = {}
function M.top(w)
	return M.outer[w] or w
end
function M.window(halign, valign, x, y, horizontal, pane)
	local w = M.window_of(halign, valign, x, y, horizontal)
	local body = pane and M.pane_wrap and M.pane_wrap(w, pane)
	if body then
		M.outer[body] = w
		return body
	end
	return w
end
function M.window_of(halign, valign, x, y, horizontal)
	local w = M.track(magic.ui.root:CreateChild("Window"))
	w:SetStyleAuto()
	w:SetLayout(horizontal and magic.LM_HORIZONTAL or magic.LM_VERTICAL, 4,
			magic.IntRect(6, 6, 6, 6))
	w:SetAlignment(halign, valign)
	w:SetPosition(x, y)
	w.opacity = 0.92
	-- A click on the panel itself, not on a control, takes the focus from
	-- a field, as a click on the view does (user)
	w:SetFocusMode(magic.FM_FOCUSABLE)
	-- A click leaves it where it is, under the menu ([FP_MENU_BEHIND])
	w.bringToFront = false
	return w
end

-- **Panels folded away on a small screen** ([FP_TOUCH] 2): a phone's is
-- too narrow in portrait, and too low in landscape, for the palette and the
-- properties beside the view. There they start folded, a toolbar button opens one, and one opened
-- folds the others; on a wide screen none is ever folded.
M.folds = {}
function M.narrow()
	return magic.ui.root.width < 700 or magic.ui.root.height < 500
end

function M.folded(key)
	-- (the touch mode's panes never are: shell.lua)
	if not M.narrow() or M.no_folds then
		return false
	end
	if M.folds[key] == nil then
		M.folds[key] = true
	end
	return M.folds[key]
end

function M.toggle_fold(key)
	local opening = M.folded(key)
	M.folds[key] = not opening
	if opening then
		for k in pairs(M.folds) do
			if k ~= key then
				M.folds[k] = true
			end
		end
	end
end

function M.row(parent)
	local r = parent:CreateChild("UIElement")
	r:SetLayout(magic.LM_HORIZONTAL, 4, magic.IntRect(0, 0, 0, 0))
	-- (spread across a touch mode's pane, shell.lua's touch_size)
	r:SetVar("FpRow", "1")
	return r
end

-- Things one under another, inside a row
function M.column(parent)
	local c = parent:CreateChild("UIElement")
	c:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	c:SetAlignment(magic.HA_LEFT, magic.VA_TOP)
	return c
end

function M.label(parent, text, color)
	local t = parent:CreateChild("Text")
	t:SetStyleAuto()
	t:SetText(text)
	if color then
		t:SetColor(color)
	end
	return t
end

-- **View only** ([FP_VIEW_EDIT], user): while set, what is made shows
-- and does not change: a field is read-only, a dropdown is its text, a
-- checkbox shows its tick and a colour chip its colour, and a button is not
-- there (M.keep() makes one that only shows something)
M.view_only = false

-- A button made whatever view_only says: one that edits nothing
function M.keep(fn)
	local was = M.view_only
	M.view_only = false
	local r = fn()
	M.view_only = was
	return r
end

-- on_click(); `down` draws it pressed (the current tool, a set toggle)
function M.button(parent, text, on_click, down, min_width)
	local b = parent:CreateChild("Button")
	b:SetStyleAuto()
	b.minHeight = 24
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	t:SetText(text)
	t:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	b.minWidth = math.max(min_width or 24, t.width + 16)
	if down then
		t:SetColor(magic.Color(1.0, 0.85, 0.3))
		b.selected = true
	end
	on_use(b, "Released", function()
		on_click()
	end)
	if M.view_only then
		b.visible = false
	end
	return b
end

-- **A tab row** ([FP_STRUCT_SLABS]): tabs {{text, key}, ...} as buttons,
-- the current one (cur, a key) pressed; on_pick(key). Shown when viewing
-- too.
function M.tabs(parent, tabs, cur, on_pick)
	local r = M.row(parent)
	for _, t in ipairs(tabs) do
		M.keep(function() return M.button(r, t[1], function() on_pick(t[2]) end,
				t[2] == cur) end)
	end
	return r
end

-- **A dropdown** (user): ui_utils' ([UI_DROPDOWN]), its label before it.
-- choices: {{text, value}, ...}; on_choose(value); on_dismiss(), when
-- given, when it is closed with nothing chosen
-- A button's mark at its right end, its text centred in what is left:
-- the dropdown's (Overpass has U+25BC and U+25B2, not the smaller ones)
function M.mark(b, mark)
	local t = b:GetChild(0)
	local m = b:CreateChild("Text")
	m:SetStyleAuto()
	m:SetText(mark)
	m:SetAlignment(magic.HA_RIGHT, magic.VA_CENTER)
	m:SetPosition(-6, 0)
	m:SetColor(t.color)
	local room = m.width + 16
	t:SetPosition(-room / 2, 0)
	b.minWidth = b.minWidth + room
	return b
end

-- A button's text ended with "…" where it is wider than w, b's least
-- width to match (before mark)
function M.clip(b, w)
	local t = b:GetChild(0)
	local s = tostring(t.text)
	while t.width > w and #s > 1 do
		-- (a whole UTF-8 character off its end)
		s = s:gsub("[\128-\191]*$", ""):sub(1, -2)
		t:SetText(s .. "…")
	end
	b.minWidth = t.width + 16
	return b
end

-- name: its, for a drive (ui_utils' dropdown_<n> when nil)
function M.dropdown(parent, label, choices, current, on_choose, min_width,
		on_dismiss, name)
	if M.view_only then
		local shown = "?"
		for _, c in ipairs(choices) do
			if c[2] == current then
				shown = c[1]
			end
		end
		return M.label(parent, (label and label .. ": " or "") .. shown)
	end
	local drop, row = ui_utils.dropdown(parent, choices, current, on_choose,
			{label = label, min_width = min_width, height = 24,
			on_dismiss = on_dismiss, fill = true, name = name})
	return row or drop
end

-- A dropdown lit as a button down ([FP_MODE_DROPDOWN]): its item i's
-- text (the one shown) as a down button's, nil none; the dropdown back.
-- One lit by key ("toolbar", "bar") at a time: Urho3D's Menu clears
-- `selected` as its popup opens and closes (a pick of the same one, Esc,
-- a press outside), which M.relight puts back each frame.
local lit = {}
function M.dropdown_lit(drop, i, key)
	if M.view_only then
		return drop
	end
	for k = 1, drop.numItems do
		drop:GetItem(k - 1):GetChild(0):SetColor(k == i and
				magic.Color(1.0, 0.85, 0.3) or magic.Color(ui_utils.rgb("text")))
	end
	drop.selected = i ~= nil
	lit[key] = i and drop or nil
	return drop
end

-- One no longer lit, taken down with its window
function M.unlight(key)
	lit[key] = nil
end

function M.relight()
	for key, d in pairs(lit) do
		local ok, sel, up = pcall(function() return d.selected, d.showPopup end)
		if not ok then
			lit[key] = nil
		elseif not sel and not up then
			d.selected = true
		end
	end
end

-- Whether a dropdown's popup is up, which takes a press or Esc
function M.popup_open()
	return ui_utils.dropdown_open()
end

-- Whether one is up now, opened by a press this frame too
function M.popup_up()
	return ui_utils.dropdown_up()
end

function M.close_popup()
	ui_utils.close_dropdowns()
end

-- **A menu by the keyboard** (user, 2026-10-01): ui_utils' keyboard
-- page ([MENU_KEYS]) -- the arrows, Tab, Enter or Space. Only for windows that are menus: a toolbar button kept focused
-- would be pressed again by the next Space.
function M.keyboard_menu(win)
	require("buildat/extension/ui_utils").keyboard_page(win)
end

-- Up or Down in win: taken, since the keyboard page moves the focus.
-- True when the key was taken.
function M.menu_key(win, key)
	return key == magic.KEY_UP or key == magic.KEY_DOWN
end

-- **A checkbox** (user): one thing on or off, ticked when on. The box and
-- its text are one button, drawn without a button's frame.
function M.check(parent, text, checked, on_click)
	local b = parent:CreateChild("Button")
	b.color = magic.Color(0, 0, 0, 0)
	b:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(4, 2, 4, 2))
	local c = b:CreateChild("CheckBox")
	c:SetStyleAuto()
	c.verticalAlignment = magic.VA_CENTER
	c.checked = checked
	-- The button takes the click, not the box
	c.enabled = false
	b.enabled = not M.view_only
	-- (read-only reads as such: dimmed, [FP_TOUCH_VIEWING])
	if M.view_only then
		b.opacity = 0.45
	end
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	t:SetText(text)
	t.verticalAlignment = magic.VA_CENTER
	on_use(b, "Released", function()
		on_click()
	end)
	return b
end

-- **Numeric fields step** (user): the wheel over one, or Up and Down in
-- it, adds its step to the number and commits it as Enter would. A field
-- given a number is one, found again by its element's name: no element is
-- kept here, since a removed one still answers where it was.
-- By the label: 10 for millimetres, 100 for kelvin, else 1, unless the
-- field was given its step; Shift x10.
local numeric = {} -- element name -> {on_finish, step}
local numeric_n = 0

local function nudge(edit, dir, shift)
	local entry = numeric[edit:GetName()]
	local v = entry and tonumber(edit:GetText())
	if not v then
		return false
	end
	v = v + dir * entry.step * (shift and 10 or 1)
	local text = v == math.floor(v) and string.format("%d", v) or tostring(v)
	edit:SetText(text)
	entry.on_finish(text)
	return true
end

-- Up or Down in the field that has the focus; whether it was a numeric one
function M.nudge_focused(dir, shift)
	local f = magic.ui.focusElement
	return f ~= nil and nudge(f, dir, shift)
end

-- The wheel at a point in UI coordinates over the windows up now; whether
-- a numeric field was there. What the walk does not meet is forgotten.
-- ([FP_ELEC_VIEW_SCROLL] one scrolled out of a ScrollView is not there: it
-- was under the Electrical panel's fixed tab rows)
function M.nudge_at(windows, ux, uy, dir, shift)
	local live, hit = {}, nil
	local function inside(el)
		local p, s = el.screenPosition, el.size
		return ux >= p.x and uy >= p.y and ux < p.x + s.x and uy < p.y + s.y
	end
	local function walk(el, shown)
		local name = el:GetName()
		if numeric[name] then
			live[name] = numeric[name]
			if shown and inside(el) then
				hit = el
			end
		end
		shown = shown and (el:GetTypeName() ~= "ScrollView" or inside(el))
		for i = 0, el:GetNumChildren() - 1 do
			walk(el:GetChild(i), shown)
		end
	end
	for _, w in pairs(windows) do
		walk(w, true)
	end
	numeric = live
	return hit ~= nil and nudge(hit, dir, shift)
end

-- A labelled text field; on_finish(text) when Enter is pressed in it
-- **Leaving a field keeps what was typed** (user: Enter alone was obscure):
-- a click elsewhere, Back or Tab does what Enter does, for a field that
-- holds a value -- a number, or `keep`. A field that does something (a
-- copy's name, a password) still waits for Enter. The action runs at the
-- next flush(): the defocus comes while the UI is moving the focus, and a
-- panel rebuilt there would pull the next element from under it.
local leaving = {}
function M.flush()
	local l = leaving
	leaving = {}
	for _, f in ipairs(l) do
		f()
	end
end

-- fixed: the field no wider than width, whatever its text
function M.field(parent, label, value, on_finish, width, keep, step, fixed)
	local r = M.row(parent)
	local l = M.label(r, label)
	l.minWidth = 112
	local e = r:CreateChild("LineEdit")
	e:SetStyleAuto()
	e.minHeight = 22
	e.minWidth = width or 90
	if fixed then
		e.maxWidth = e.minWidth
	end
	e.textCopyable = true
	e.textSelectable = true
	e:SetText(tostring(value))
	if M.view_only then
		e.editable = false
		-- Read-only reads as such (user): no field behind the text, which
		-- is its own element and stays
		e.color = magic.Color(1, 1, 1, 0)
		return e, r
	end
	if type(value) == "number" then
		numeric_n = numeric_n + 1
		local name = "fp_number_" .. numeric_n
		e:SetName(name)
		numeric[name] = {on_finish = on_finish, step = step or
				label:find("mm") and 10 or label:find("Kelvin") and 100 or 1}
	end
	-- (the touch mode's field entry mode's, field_entry.lua)
	if M.on_field then
		M.on_field(e, parent, label, value, on_finish,
				numeric[e:GetName()] and numeric[e:GetName()].step)
	end
	local done = e:GetText()
	if keep or type(value) == "number" then
		magic.SubscribeToEvent(e, "Defocused", function()
			local t = e:GetText()
			if t ~= done then
				done = t
				leaving[#leaving + 1] = function() on_finish(t) end
			end
		end)
	end
	on_use(e, "TextFinished", function()
		done = e:GetText()
		on_finish(done)
		-- Unless on_finish moved it on, to the next field of a form
		if e:HasFocus() then
			magic.ui:SetFocusElement(nil)
		end
	end)
	return e, r
end

-- A button of a picture over its name: rect of texture, 48 px square;
-- `down` draws it as the one chosen
function M.preview_button(parent, texture, rect, text, on_click, down)
	local b = parent:CreateChild("Button")
	b:SetStyleAuto()
	b:SetLayout(magic.LM_VERTICAL, 2, magic.IntRect(3, 3, 3, 3))
	b:SetFixedWidth(70)
	local face = b:CreateChild("BorderImage")
	face:SetFixedSize(48, 48)
	face.texture = texture
	face.imageRect = rect
	face:SetAlignment(magic.HA_CENTER, magic.VA_TOP)
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	t:SetText(text)
	t:SetFontSize(10)
	t:SetAlignment(magic.HA_CENTER, magic.VA_TOP)
	if down then
		t:SetColor(magic.Color(1.0, 0.85, 0.3))
		b.selected = true
	end
	on_use(b, "Released", function() on_click() end)
	return b
end

-- A palette row: one button with the colour and the label on it, so the
-- label is as much the thing to click as the colour is
-- wrap: the text's widest, its words wrapped onto more lines past it and
-- the row as tall as they are ([FP_PALETTE_NAMES], user: a long name has
-- information in it; the second value returned, whether it did)
function M.swatch_row(parent, rgb, text, on_click, down, text_color, wrap)
	local b = parent:CreateChild("Button")
	b:SetStyleAuto()
	b:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(4, 3, 6, 3))
	b.minHeight = 24
	-- A column beside a longer one would stretch it
	b.maxHeight = 30
	local face = b:CreateChild("BorderImage")
	face:SetFixedSize(16, 16)
	face.color = magic.Color(math.floor(rgb / 65536) % 256 / 255,
			math.floor(rgb / 256) % 256 / 255, rgb % 256 / 255)
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	-- (hidden while it is measured: a layout grows to a child and does not
	-- shrink, and its column kept a long name's width)
	t.visible = false
	t:SetText(text)
	wrap = wrap and t.width > wrap and wrap
	if wrap then
		t:SetFixedWidth(wrap)
		t:SetWordwrap(true)
		b.maxHeight = t.height + 6
	end
	t.visible = true
	-- As wide as its words, which a narrow column would otherwise clip
	b.minWidth = t.width + 36
	if text_color then
		t:SetColor(text_color)
	end
	if down then
		b.selected = true
	end
	on_use(b, "Released", function()
		on_click()
	end)
	return b, wrap
end

local function to_color(rgb, a)
	return magic.Color(math.floor(rgb / 65536) % 256 / 255,
			math.floor(rgb / 256) % 256 / 255, rgb % 256 / 255, a or 1)
end

-- h, s, v in 0..1 to 0xrrggbb and back
function M.hsv_rgb(h, s, v)
	local i = math.floor(h * 6) % 6
	local f = h * 6 - math.floor(h * 6)
	local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
	local c = ({{v, t, p}, {q, v, p}, {p, v, t}, {p, q, v}, {t, p, v},
			{v, p, q}})[i + 1]
	local function b(x) return math.floor(x * 255 + 0.5) end
	return b(c[1]) * 65536 + b(c[2]) * 256 + b(c[3])
end

function M.rgb_hsv(rgb)
	local r = math.floor(rgb / 65536) % 256 / 255
	local g = math.floor(rgb / 256) % 256 / 255
	local b = rgb % 256 / 255
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local d = mx - mn
	local h = 0
	if d > 0 then
		if mx == r then
			h = ((g - b) / d) % 6
		elseif mx == g then
			h = (b - r) / d + 2
		else
			h = (r - g) / d + 4
		end
		h = h / 6
	end
	return h, mx > 0 and d / mx or 0, mx
end

for _, rgb in ipairs({0x000000, 0xffffff, 0xff0000, 0x00ff00, 0x0000ff,
		0xc49a6c, 0x4f5357, 0x123456}) do
	assert(M.hsv_rgb(M.rgb_hsv(rgb)) == rgb,
			string.format("hsv round trip %06x", rgb))
end

-- The wheel: hue around, saturation outwards, at full value; the picker
-- dims it by the value it has. The image is made once and a texture of it
-- for each window: the engine frees a texture made in Lua with the last
-- element that used it, and a kept handle then points at nothing.
local WHEEL = 144
local wheel_image = nil
local function wheel()
	if wheel_image then
		local t = magic.Texture2D:new()
		t:SetNumLevels(1)
		assert(t:SetData(wheel_image), "Texture2D:SetData")
		return t
	end
	local image = magic.Image:new()
	assert(image:SetSize(WHEEL, WHEEL, 4), "Image:SetSize")
	local c = (WHEEL - 1) / 2
	for y = 0, WHEEL - 1 do
		for x = 0, WHEEL - 1 do
			local dx, dy = x - c, y - c
			local s = math.sqrt(dx * dx + dy * dy) / c
			if s <= 1 then
				local rgb = M.hsv_rgb((math.atan2(-dy, dx) / (2 * math.pi)) % 1,
						s, 1)
				image:SetPixel(x, y, to_color(rgb))
			else
				image:SetPixel(x, y, magic.Color(0, 0, 0, 0))
			end
		end
	end
	wheel_image = image
	return wheel()
end

-- A small button of one colour; on_hover(text) as the pointer comes on it
function M.chip(parent, rgb, size, on_click, on_hover, text)
	local b = parent:CreateChild("Button")
	b:SetStyleAuto()
	b:SetFixedSize(size + 4, size + 4)
	b:SetLayout(magic.LM_HORIZONTAL, 0, magic.IntRect(2, 2, 2, 2))
	local face = b:CreateChild("BorderImage")
	face:SetFixedSize(size, size)
	face.color = to_color(rgb)
	b.enabled = not M.view_only
	on_use(b, "Released", function() on_click() end)
	if on_hover then
		magic.SubscribeToEvent(b, "HoverBegin", function() on_hover(text) end)
	end
	return b
end

-- Many named colours at a glance: a column per row of `rows` (a paint
-- maker's hue family, lightest at the top), BAND columns to a band. One
-- texel a colour, drawn TILE px big with nearest filtering, so two thousand
-- are one small image; a click picks by the pointer, as the wheel does.
local SHEET_BAND, SHEET_TILE = 95, 8

-- The pointer in UI coordinates
local function pointer()
	local p = magic.input:GetMousePosition()
	local sc = magic.ui.scale
	return p.x / sc, p.y / sc
end

-- The sheet's entry under the pointer, or nil. The tile by the sheet's
-- size as drawn over its texels: the editor's text size scales the sheet
-- ([FP_COLOR_SCALE]: by SHEET_TILE the pick drifted from the corner)
local sheet = nil -- {button, cols, w, h (texels), say(text)} of the window up now
local function sheet_entry()
	local at, size = sheet.button.screenPosition, sheet.button.size
	local px, py = pointer()
	local x = math.floor((px - at.x) * sheet.w / size.x)
	local y = math.floor((py - at.y) * sheet.h / size.y)
	if x < 0 or y < 0 or x >= sheet.w or y >= sheet.h then
		return nil
	end
	local col = sheet.cols[math.floor(y / 13) * SHEET_BAND + x + 1]
	return col and col[y % 13 + 1]
end
-- The name of the tile under the pointer, as a chip says its own
magic.SubscribeToEvent("MouseMove", function()
	if sheet then
		-- A window taken down some other way (a plan closed under it) is
		-- forgotten rather than asked again
		local ok, n = pcall(sheet_entry)
		if not ok then
			sheet = nil
		elseif n then
			sheet.say(string.format("%s  %06x", n.name, n.rgb))
		end
	end
end)

-- A window built anew: hidden now, removed on the next M.sweep. A dropdown's
-- pick rebuilds a panel while its popup is modal, and the engine then puts
-- the window it was in back in the root (UI::SetElementModal's revert):
-- removed at once, it stayed there, a second panel on top of the palette
local discarded = {}
function M.discard(w)
	local o = M.outer[w]
	if o then
		M.outer[w] = nil
		w = o
	end
	w.visible = false
	discarded[#discarded + 1] = w
end
function M.sweep()
	for i = #discarded, 1, -1 do
		discarded[i]:Remove()
		discarded[i] = nil
	end
end

-- Takes the picker's window down; what is in it is not asked again.
-- Removed at the sweep: the Find field's Enter rebuilds the window from
-- inside that field's handler, which reads the field after
function M.close_picker(w)
	sheet = nil
	M.discard(w)
end

function M.color_sheet(parent, cols, o)
	local bands = math.ceil(#cols / SHEET_BAND)
	local w = math.min(#cols, SHEET_BAND)
	local h = bands * 13 - 1
	local image = magic.Image:new()
	assert(image:SetSize(w, h, 4), "Image:SetSize")
	local none = magic.Color(0, 0, 0, 0)
	for y = 0, h - 1 do
		for x = 0, w - 1 do
			image:SetPixel(x, y, none)
		end
	end
	local at_col, at_row = nil, nil
	for ci, col in ipairs(cols) do
		local x = (ci - 1) % SHEET_BAND
		local y0 = math.floor((ci - 1) / SHEET_BAND) * 13
		for ri, n in ipairs(col) do
			image:SetPixel(x, y0 + ri - 1, to_color(n.rgb))
			if n.rgb == o.rgb and not at_col then
				at_col, at_row = x, y0 + ri - 1
			end
		end
	end
	local t = magic.Texture2D:new()
	t:SetNumLevels(1)
	-- Before the data: after it the tiles were drawn smeared together
	t.filterMode = magic.FILTER_NEAREST
	assert(t:SetData(image), "Texture2D:SetData")
	local b = parent:CreateChild("Button")
	b:SetFixedSize(w * SHEET_TILE, h * SHEET_TILE)
	b.color = magic.Color(1, 1, 1, 0)
	local face = b:CreateChild("BorderImage")
	face:SetFixedSize(w * SHEET_TILE, h * SHEET_TILE)
	face.texture = t
	face.blendMode = magic.BLEND_ALPHA
	-- The value's own tile, framed. Its sizes are scaled with the sheet
	-- (M.scale), its places here
	if at_col then
		local T, k = SHEET_TILE, M.share()
		-- 2 px: at a UI scale under one a 1 px line can round to nothing
		for _, r in ipairs({{-2, -2, T + 4, 2}, {-2, T, T + 4, 2},
				{-2, 0, 2, T}, {T, 0, 2, T}}) do
			local line = face:CreateChild("BorderImage")
			line:SetPosition(math.floor((at_col * T + r[1]) * k + 0.5),
					math.floor((at_row * T + r[2]) * k + 0.5))
			line:SetFixedSize(r[3], r[4])
			line.color = magic.Color(1, 1, 1)
		end
	end
	sheet = {button = b, cols = cols, w = w, h = h, say = o.say}
	on_use(b, "Released", function()
		local n = sheet and sheet_entry()
		if n then
			o.on_pick(n.rgb)
		end
	end)
	return b
end

-- The colour picker ([FP_COLOR]): a window over the middle of the screen.
-- o.title, o.rgb (the value now), o.named ({name, rgb} that fit this
-- field), o.query (what the named ones are narrowed by), o.on_pick(rgb),
-- o.on_query(text), o.on_close(). A pick is a whole new value; the window
-- is drawn again from the value that comes back.
local NAMED_SHOWN = 72
function M.color_picker(o)
	local w = M.window(magic.HA_CENTER, magic.VA_CENTER, 0, 0, false, true)
	w.minWidth = 340
	M.label(w, o.title)
	sheet = nil
	local h, s, v = M.rgb_hsv(o.rgb)
	local name_line
	local function hover(text)
		name_line:SetText(text or "")
	end

	local top = M.row(w)
	-- A button for its Released, with the wheel as a picture on it
	local disk = top:CreateChild("Button")
	disk:SetFixedSize(WHEEL, WHEEL)
	-- A button with no style is a plain white quad under the picture
	disk.color = magic.Color(1, 1, 1, 0)
	local face = disk:CreateChild("BorderImage")
	face:SetFixedSize(WHEEL, WHEEL)
	face.texture = wheel()
	face.color = magic.Color(v, v, v)
	face.blendMode = magic.BLEND_ALPHA
	on_use(disk, "Released", function()
		-- By the disk as drawn: the editor's text size scales it
		local at, size = disk.screenPosition, disk.size
		local cx, cy = (size.x - 1) / 2, (size.y - 1) / 2
		local px, py = pointer()
		local dx = (px - at.x - cx) / cx
		local dy = (py - at.y - cy) / cy
		local r = math.sqrt(dx * dx + dy * dy)
		if r <= 1.02 then
			-- A black one has no hue to keep; the wheel's pick is seen
			o.on_pick(M.hsv_rgb((math.atan2(-dy, dx) / (2 * math.pi)) % 1,
					math.min(1, r), v > 0.02 and v or 1))
		end
	end)
	-- The value, top bright to bottom dark, in this hue and saturation
	local values = top:CreateChild("UIElement")
	values:SetLayout(magic.LM_VERTICAL, 0, magic.IntRect(0, 0, 0, 0))
	for i = 0, 8 do
		local vv = 1 - i / 8
		M.chip(values, M.hsv_rgb(h, s, vv), 12, function()
			o.on_pick(M.hsv_rgb(h, s, vv))
		end, hover, string.format("Brightness %d %%", vv * 100 + 0.5))
	end
	local side = top:CreateChild("UIElement")
	side:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(4, 0, 0, 0))
	local now = side:CreateChild("BorderImage")
	now:SetFixedSize(64, 40)
	now.color = to_color(o.rgb)
	local hex = side:CreateChild("LineEdit")
	hex:SetStyleAuto()
	hex.minHeight = 22
	hex:SetFixedWidth(84)
	hex.textSelectable = true
	hex.textCopyable = true
	hex:SetText(string.format("%06x", o.rgb))
	on_use(hex, "TextFinished", function()
		local t = hex:GetText():gsub("^#", "")
		local x = #t == 6 and tonumber(t, 16)
		magic.ui:SetFocusElement(nil)
		if x then o.on_pick(x) end
	end)
	M.button(side, "Done (Esc)", function() o.on_close() end)

	if #o.named > 0 then
		local q = (o.query or ""):lower()
		-- In rows: a family of its own ({family} from the file's fourth
		-- column, a paint maker's hue with its lightnesses), else twelve
		local rows, row, matches = {}, nil, 0
		for _, n in ipairs(o.named) do
			if q == "" or n.name:lower():find(q, 1, true) then
				matches = matches + 1
				if not row or #row == 12 or n.family ~= row.family then
					row = {family = n.family}
					rows[#rows + 1] = row
				end
				row[#row + 1] = n
			end
		end
		-- Narrowing is worth offering only when there is more than a page.
		-- Enter on what leaves one colour, a code typed whole, takes it.
		if #o.named > NAMED_SHOWN or q ~= "" then
			M.field(w, "Find", o.query or "", function(t)
				local one, count = nil, 0
				for _, n in ipairs(o.named) do
					if t ~= "" and n.name:lower():find(t:lower(), 1, true) then
						one, count = n, count + 1
						if n.name:lower():sub(-#t - 1) == " " .. t:lower() then
							count = 1
							break
						end
					end
				end
				o.on_query(t)
				if count == 1 then
					o.on_pick(one.rgb)
				end
			end, 160)
		end
		if matches > NAMED_SHOWN then
			M.color_sheet(w, rows, {rgb = o.rgb, on_pick = o.on_pick,
					say = hover})
		else
			for _, r in ipairs(rows) do
				local line = M.row(w)
				for _, n in ipairs(r) do
					M.chip(line, n.rgb, 18, function() o.on_pick(n.rgb) end, hover,
							string.format("%s  %06x", n.name, n.rgb))
				end
			end
		end
		if matches == 0 then
			M.label(w, "Nothing matches")
		end
	end
	name_line = M.label(w, "")
	-- What the value is called, when it is one of the named ones
	for _, n in ipairs(o.named) do
		if n.rgb == o.rgb then
			name_line:SetText(n.name)
			break
		end
	end
	return w
end

-- Whether a point in UI coordinates is on one of the elements. pairs, not
-- ipairs: a window that is not up is a nil in the list, and ipairs stopped
-- at it -- a click on the colour picker, after the pause menu's nil, went
-- through to the view behind.
local function inside(el, ux, uy)
	local p, s = el.screenPosition, el.size
	return ux >= p.x and uy >= p.y and ux < p.x + s.x and uy < p.y + s.y
end
function M.over(elements, ux, uy)
	for _, el in pairs(elements) do
		-- (a pane's body by its window, which is what is hidden and what
		-- clips it: a body scrolled up reaches over the world, out of
		-- sight, [FP_TOUCH_PANE_TAPS])
		local w = el and M.top(el)
		if el and el.visible and w.visible and inside(el, ux, uy) and
				inside(w, ux, uy) then
			return true
		end
	end
	return false
end

return M
-- vim: set noet ts=4 sw=4:
