-- Buildat: apps/floorplanner/main/client_lua/shell.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [KIT_PHONE_EDITING] 4z11 stage 5a, **the touch mode's split screen** of
-- floorplanner's editor: builtin/kit/client_lua/shell.lua's layout, world
-- rect, divider, panes, header and foot, copied and put over panel.lua's
-- windows (the two share no code). The client's preference fp_ui_mode (the
-- game settings' "Editor UI mode") picks it: 0 the device's (touch on a
-- touchscreen), 1 desktop (the floating windows, as before), 2 touch with
-- the UI half on the right in landscape, 3 on the left. While editing only
-- (Start editing); viewing, the join and the plans are as on the desktop.
--   - The screen's aspect picks the split: tall, the world above and the UI
--     half below (45 % / 55 %); wide, side by side (50 %), the UI half on
--     the handed side. The header dragged (its title or its empty part)
--     moves the divider, 0.2-0.8, remembered on this device (the app
--     preference fp_ui_split).
--   - The world is the viewport's rect; the rays, the plan's scale, the
--     field of view and the labels go by it (E.world_rect, pick.lua's
--     screen_size). Over it only the plan's own and the tool's guide line.
--   - The UI half: a header ("< <the pane's title>" for Back, the title
--     alone where Back goes nowhere, the view's dropdown (2D, 3D, Walk),
--     "..."), the pane, the touch bar's buttons (Undo, Redo, Delete, Picks
--     with Select and Angle with another tool, Use and Sit in Walk,
--     Cancel) and a status line; Angle in "..." too ([FP_VIEW_BAR]). The panes are the editor's
--     windows: Tools (the toolbar less its views and Menu), Palette,
--     Properties, Layouts (in Electrical the Palette is Electrical: its View
--     panel and Lists tabs, [FP_TOUCH_ELEC], [FP_ELEC_TABS]) and a
--     dialog (the colour picker, Replace, Fit to samples); "..." lists them
--     and Menu (the pause menu). The pane follows what is done: Properties
--     as something is selected or a tool other than Material is taken, the
--     Palette for Material, the dialog while it is up. A pane's window is
--     made in a view that scrolls (panel.window's pane, SH.wrap), kept
--     where it was scrolled to over a rebuild showing the same, its rows
--     spread across it, its targets at least SH.TOUCH UI pixels; out of
--     the client's UI fit (FollowsRoot).
--   - Tall, a field typed in with the on-screen keyboard up: the UI half
--     moves up by the keyboard's height, unresized, and the world loses as
--     much (Kit's); a keyboard taller than the world shortens the UI half,
--     its view scrolled to the field. Wide: the field entry mode
--     (field_entry.lua).
--   - Stage 5b: the world's gestures are [FP_TOUCH] 3's in its rect, a
--     press begun in the UI half none (editor.lua); the mouse is a finger's
--     (left a finger, a right drag two fingers', the middle a pinch, the
--     wheel zooming in 2D and 3D, not in Walk; Walk's mouse the desktop's).
--     A pane's field takes the focus on a tap, and a drag from it scrolls
--     the pane ([FP_TOUCH_PANE_TAPS]). A swipe begun on a button, a
--     panel.check or a dropdown in it presses nothing: Urho3D's (the
--     fork's) ScrollView disables what is in it once a touch has moved 8
--     UI px, until after the UI's end of the touch; a Button acts on its
--     release and a Menu opens on a touch's release ([TAP_DROPDOWN]). (A
--     raw CheckBox toggles at the touch's begin, CheckBox::OnClickBegin:
--     the panes use panel.check, a Button.)
--   - [FP_TOUCH_EDIT] On a touchscreen, viewing too, Start/Stop editing is
--     the corner button at the screen's top right: over the world in the
--     tall split, at the header's right end where the header is there
--     ("..." left of it). Start editing opens on what was being looked
--     at: Properties for a selection with its properties shown, the bar
--     for one without (a drag moves it), else the split as it was; Stop
--     editing from Properties folds them away in viewing. A tap on the
--     header's empty part (the grip) toggles the bar: the header's row
--     alone (Undo, the view's and the mode's dropdowns, Picks with Select
--     if it fits), the world the rest, and
--     back to the last dragged split. Undo carries the count of the
--     user's edits since editing began (init.lua's doc.edit_count).
--   - The notices (notices.lua, [FP_NOTICES]): toasts at the world's top
--     left, the first beside the corner button; edits' with Undo.
--   - [FP_TOUCH_VIEWING] **Viewing** in the touch mode (SH.viewing): the
--     world all but a bar at the foot ([FP_VIEW_BAR]: the view's and the
--     mode's dropdowns, "Picks: <kinds>" with Select, its tap the Filter
--     sheet, "..."; the corner button at the top right). A selection shows a chip at the world's foot:
--     its Properties' heading and two values, Details. A pane is a sheet
--     over the world's lower part (a wide screen's handed half), as tall
--     as it needs up to 60 % of the screen, a head with its title and X
--     over it: Details (Properties, read-only), Filter (Select's, the
--     Properties with nothing selected), Electrical (its View panel),
--     Palette in Structure (its tabs read-only, [FP_VIEW_PALETTE]),
--     Layouts, Tools, from "..." with Menu. A sheet that comes over the
--     selection moves the view so it is beside or above it; a rotation
--     keeps it, placed again. A sheet closes by X,
--     a swipe down begun on its head or on its pane scrolled to the top,
--     a tap on the world (which does nothing else), Esc. Start editing
--     opens on the sheet's pane in the split (Details: Properties), the
--     bar for a selection with no sheet, else as last; editing ends with
--     no sheet. The notices under the bar, off the sheet and the chip.
-- simplified: the chat's lines at the world's lower left are as wide as on
-- the desktop (a long one runs over the UI half); a viewport's hidden menus
-- are as on the desktop; the colour sheet is wider than a phone's pane (it clips); a
-- world of no height is drawn a pixel high under the UI half (a rect of
-- nothing is the whole screen)
return function(A)
local S, E, M, magic, log, panel = A.S, A.E, A.M, A.magic, A.log, A.panel
local SH = {pane = "tools", stack = {}, views = {}, placed = {}, bar = false}
M.sh = SH

-- A target's least side, UI pixels (the user's 48, as Kit's)
SH.TOUCH = 48
local PAD = 6
local TITLES = {tools = "Tools", palette = "Palette", props = "Properties",
	layouts = "Layouts"}
local VIEWS = {{"2D", "2d"}, {"3D", "3d"}, {"Walk", "walk"}}
local PANES = {"tools","palette", "props", "layouts", "dialog"}
-- (viewing's: "filter" is the props pane showing Select's filter)
local SHEETS = {"props", "filter", "palette", "layouts", "tools",
	"dialog"}

local mode = buildat.declare_preference and
		buildat.declare_preference("fp_ui_mode", function(v)
			mode = v
			log:info("fp shell: UI mode " .. SH.mode())
		end) or 0

do
	local t, w = tostring(buildat.get_app_preference and
			buildat.get_app_preference("fp_ui_split") or ""):match(
			"^([%d.]+) ([%d.]+)")
	SH.split = {tall = tonumber(t) or 0.45, wide = tonumber(w) or 0.5}
end

function SH.mode()
	local m = tonumber(mode) or 0
	if m == 0 then
		return S.touch and "rh" or "desktop"
	end
	return m == 1 and "desktop" or m == 3 and "lh" or "rh"
end

function SH.on()
	local d = E.doc
	return d ~= nil and not S.suspended and d.can("edit") and
			SH.mode() ~= "desktop"
end

-- [FP_TOUCH_VIEWING] Viewing in the touch mode (a viewport shown clean is
-- the whole screen's, not this)
function SH.viewing()
	local d = E.doc
	return d ~= nil and not S.suspended and not d.can("edit") and
			not d.ui_hidden and SH.mode() ~= "desktop"
end

-- Either: the panes made in views that scroll
function SH.shell()
	return SH.on() or SH.viewing()
end

-- The pane shown: viewing's sheet's (nil with none)
local function cur()
	if SH.viewing() then
		return SH.sheet == "filter" and "props" or SH.sheet
	end
	return SH.pane
end

-- Whether a point in pixels is off the world's rect (nothing is with the
-- shell off): the UI half's, and anywhere under the field entry mode
function SH.off_world(x, y)
	local r = E.world_rect
	return r ~= nil and (M.fe.s ~= nil or x < r[1] or y < r[2] or
			x >= r[1] + r[3] or y >= r[2] + r[4])
end

local function available(p)
	if p == "dialog" then
		return S.picker ~= nil or S.replace ~= nil
	elseif p == "filter" then
		return S.tool == "select"
	elseif p == "props" and SH.viewing() then
		return S.primary ~= nil
	elseif p == "palette" and SH.viewing() then
		-- (a viewer's palette is Electrical's View and Lists, Structure's
		-- types and results, read-only ([FP_VIEW_PALETTE]); materials are an
		-- edit's)
		return S.electrical or S.mode == "structure"
	end
	return true
end

-- Viewing's sheet's most: its pane's rect under its head (UI units)
local function sheet_rect()
	local r = magic.ui.root
	local rw, rh, hh = r.width, r.height, SH.TOUCH + 2 * PAD
	local x, w, top = 0, rw, hh
	if rh >= rw then
		top = math.max(hh, math.floor(rh * 0.4))
	else
		w = math.floor(rw * SH.split.wide + 0.5)
		x = SH.mode() == "lh" and 0 or rw - w
		-- (under the corner button at the top right; the left half's to the
		-- top)
		top = x == 0 and 0 or hh
	end
	-- (above the bar at the foot, [FP_VIEW_BAR])
	return {x + PAD, top + hh, w - 2 * PAD, rh - top - 2 * hh - PAD}
end

-- The world's and the UI half's rects ({x, y, w, h}, UI units), whether the
-- screen is tall, the keyboard's height taken. The bar: the header's row at
-- the foot of a tall screen, at the top of a wide one
function SH.layout()
	local r = magic.ui.root
	local rw, rh = r.width, r.height
	if SH.viewing() then
		-- ([FP_VIEW_BAR] at the foot, as editing's bar on a tall screen)
		local bh = SH.TOUCH + 2 * PAD
		return {0, 0, rw, rh - bh}, {0, rh - bh, rw, bh}, rh >= rw, 0
	end
	if SH.bar then
		local bh = SH.TOUCH + 2 * PAD
		if rh >= rw then
			return {0, 0, rw, rh - bh}, {0, rh - bh, rw, bh}, true, 0
		end
		return {0, bh, rw, rh - bh}, {0, 0, rw, bh}, false, 0
	end
	if rh >= rw then
		local wh = math.floor(rh * SH.split.tall + 0.5)
		local world, ui = {0, 0, rw, wh}, {0, wh, rw, rh - wh}
		local f = magic.ui.focusElement
		local kb = f ~= nil and f:GetTypeName() == "LineEdit" and
				buildat.keyboard_height() or 0
		if kb > 0 and kb <= wh then
			world[4], ui[2] = wh - kb, wh - kb
		elseif kb > 0 then
			world[4], ui[2], ui[4] = 0, 0, math.max(SH.TOUCH * 3, rh - kb)
		end
		return world, ui, true, kb
	end
	local uw = math.floor(rw * SH.split.wide + 0.5)
	if SH.mode() == "lh" then
		return {uw, 0, rw - uw, rh}, {0, 0, uw, rh}, false, 0
	end
	return {0, 0, rw - uw, rh}, {rw - uw, 0, uw, rh}, false, 0
end

-- The width a pane's window has (UI units)
-- (the split's, the bar's too: the panes are made for when it is gone)
function SH.pane_w()
	if SH.viewing() then
		return sheet_rect()[3]
	end
	local bar = SH.bar
	SH.bar = false
	local _, ui = SH.layout()
	SH.bar = bar
	return ui[3] - 2 * PAD
end

local function world_px(r)
	local sc = magic.ui.scale
	return {math.floor(r[1] * sc + 0.5), math.floor(r[2] * sc + 0.5),
		math.max(1, math.floor(r[3] * sc + 0.5)),
		math.max(1, math.floor(r[4] * sc + 0.5))}
end

local function drop_more()
	if SH.more_w then
		SH.more_w:Remove()
		SH.more_w = nil
	end
end
SH.drop_more = drop_more

-- Pane p shown: the Layouts window is up only as its pane
local function set_pane(p)
	SH.pane, SH.placed = p, {}
	drop_more()
	S.layouts_open = p == "layouts"
	A.refresh()
end

-- Viewing's sheet closed (why: for the log); whether one was up
function SH.close(why)
	local was = SH.sheet
	if not was then
		return false
	end
	SH.sheet, SH.pan_due = nil, nil
	log:info("fp shell: the sheet closed (" .. why .. ")")
	S.layouts_open = false
	if was == "filter" or was == "layouts" then
		A.refresh()
	end
	return true
end

-- A tap on the world (editor.lua's, before its click): with a sheet up it
-- closes it and is nothing else
function SH.world_tap()
	return SH.viewing() and SH.close("a tap on the world")
end

-- [FP_TOUCH_SELECT] A tap that selected one thing (editor.lua's, its
-- kind S.sel's): its Properties, viewing any; editing, the kinds here only
-- (the others are moved by a drag: the bar stays for it)
SH.TAP_PROPS = {room = true, wall = true, erun = true}
function SH.tap_select(kind)
	if SH.viewing() or SH.on() and SH.TAP_PROPS[kind] then
		SH.bar = false
		log:info("fp shell: a tap selected " .. tostring(S.primary) .. " (" ..
				tostring(kind) .. "): Properties")
		SH.show("props")
	end
end

function SH.show(p)
	if SH.viewing() then
		drop_more()
		if p ~= SH.sheet then
			log:info("fp shell: the " .. p .. " sheet")
			SH.sheet, SH.placed, SH.pan_due = p, {}, true
			S.layouts_open = p == "layouts"
			A.refresh()
		end
		return
	end
	if p == SH.pane then
		drop_more()
		return
	end
	SH.stack[#SH.stack + 1] = SH.pane
	if #SH.stack > 16 then
		table.remove(SH.stack, 1)
	end
	log:info("fp shell: the " .. p .. " pane")
	set_pane(p)
end

local function fallback()
	return S.primary and "props" or "tools"
end

-- Where Back goes now (SH.back's), nil where it would do nothing
function SH.back_to()
	for i = #SH.stack, 1, -1 do
		local p = SH.stack[i]
		if p ~= SH.pane and available(p) then
			return p
		end
	end
	local p = fallback()
	return p ~= SH.pane and p or nil
end

function SH.back()
	if SH.viewing() then
		SH.close("back")
		return
	end
	local p
	repeat
		p = table.remove(SH.stack)
	until not p or (p ~= SH.pane and available(p))
	if not p then
		p = fallback()
		if p == SH.pane then
			return
		end
	end
	log:info("fp shell: back to the " .. p .. " pane")
	set_pane(p)
end

-- What a pane shows, for its scroll kept over a rebuild ([FP_TOUCH_ELEC]):
-- Properties the same thing selected (or tool, with nothing), a dialog the
-- same one, the rest (Circuits after a warning's thing shown in
-- Properties and Back) the Electrical view on or off (Exterior's panes
-- Floor's, [FP_MODE_DROPDOWN]), the palette's its tab ([FP_ELEC_TABS])
local function scroll_key(p)
	return p .. " " .. tostring(p == "props" and (SH.sheet == "filter" and
			"filter" or S.primary or S.tool) or
			p == "dialog" and (S.picker or S.replace) or
			p == "palette" and S.electrical and (S.elec.page or "view") or S.electrical)
end
-- (the pane -> {key, y} its view was last scrolled to, fit_view's)
SH.scrolled = {}

-- panel.window's for a pane's window ({pane = ...}): a view that scrolls
-- in it, whose body the window's builder fills; nil off the touch mode
-- (the shell sizes the view each frame, fit_view). Rebuilt showing the
-- same, it is scrolled to where the one before it was (a tap on a check
-- far down a run's panel left it at the top)
function SH.wrap(w, p)
	if not SH.shell() then
		return nil
	end
	local view = w:CreateChild("ScrollView")
	view:SetStyleAuto()
	view:SetFocusMode(magic.FM_NOTFOCUSABLE)
	view.scrollBarsAutoVisible = false
	view:SetScrollBarsVisible(false, false)
	local body = view:CreateChild("UIElement")
	body:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	view.contentElement = body
	body:SetPosition(0, 0)
	view:SetFixedSize(SH.TOUCH, SH.TOUCH)
	local key, was = scroll_key(p), SH.scrolled[p]
	SH.views[w] = {view = view, win = w, pane = p, key = key,
		keep = was and was.key == key and was.y > 0 and was.y or nil}
	return body
end
panel.pane_wrap = SH.wrap

local function angle_label()
	return "Angle " .. (S.touch_angle and M.angle_text(S.angle) or "90 deg")
end

-- [FP_VIEW_BAR] Select's filter in short: "Picks: all", "Picks: walls,
-- rooms"
-- or "all but walls"; else the count on. Shorter for a narrow bar: short
-- 1 the count for a list of names, 2 "Picks" alone
function SH.picks_label(short)
	if short == 2 then
		return "Picks"
	end
	local f, on, off = M.sel_filter(), {}, {}
	for _, k in ipairs(M.SEL_KINDS) do
		local t = f[k[1]] and on or off
		t[#t + 1] = k[2]:lower()
	end
	return "Picks: " .. (#off == 0 and "all" or #on == 0 and "nothing" or
			short ~= 1 and #on <= 2 and table.concat(on, ", ") or
			short ~= 1 and #off <= 2 and "all but " .. table.concat(off, ", ") or
			#on .. " kinds")
end

-- Its tap: viewing's Filter sheet (up: closed; another up: the Filter in
-- its place); editing's Properties with the filter unfolded over the
-- selection's
function SH.picks()
	if SH.viewing() then
		if SH.sheet == "filter" then
			SH.close("Picks")
		else
			SH.show("filter")
		end
		return
	end
	local ids = {}
	for id in pairs(S.sel) do ids[#ids + 1] = id end
	table.sort(ids)
	S.sel_filter_open = table.concat(ids, " ")
	SH.bar = false
	SH.show("props")
	A.refresh()
end

-- "...": the panes and the pause menu, under the header at the UI half's
-- right, above it at the screen's foot (tick). [FP_MORE_MENU] With the
-- actions only a key does on the desktop (editor.lua's M.more_actions):
-- editing, less the foot's (Undo, Redo, Use, Sit); viewing, less the
-- edits; in a column of their own left of the rest (one column ran past
-- a landscape phone's height). On the desktop (the toolbar's "...", at)
-- those alone, under at.
function SH.more(at)
	if SH.more_w then
		drop_more()
		return
	end
	local sh = SH.shell()
	local e = {}
	-- ([FP_VIEW_BAR] editing's Angle, the foot's before)
	if SH.on() then
		e[1] = {angle_label(), function() S.touch_angle = not S.touch_angle end,
			S.touch_angle}
	end
	for _, p in ipairs(not sh and {} or SH.viewing() and SHEETS or PANES) do
		if available(p) then
			e[#e + 1] = {SH.title_of(p),
				function() SH.show(p) end}
		end
	end
	e[#e + 1] = sh and {"Menu", function() A.open_pause() end} or nil
	local own = #e
	for _, a in ipairs(M.more_actions()) do
		if not (a.bar and SH.on() or a.edit and SH.viewing()) then
			e[#e + 1] = a
		end
	end
	local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0, sh)
	local cols = sh and {panel.column(w), panel.column(w)} or {w, w}
	w.priority = 10
	w.opacity = 1
	require("buildat/extension/ui_utils").dim_behind(w, "... menu")
	-- Hidden until sized and placed (tick): it showed at the top left at the
	-- text size for a frame (the sweep of 2026-11-12)
	w.visible = false
	local names = {}
	for i, en in ipairs(e) do
		-- (named "menu <label>" as Kit's, for a drive; greyed, it does
		-- nothing, by the keyboard either)
		local b = panel.button(cols[i > own and 1 or 2], en[1], function()
			drop_more()
			if not en.off then
				en[2]()
			end
		end, en[3])
		b:SetName("menu " .. en[1])
		-- (not stretched to the other column's height: touch_size raises
		-- it to the touch size)
		b.maxHeight = sh and b.minHeight or b.maxHeight
		if en.off then
			b.enabled = false
			b:GetChild(0):SetColor(magic.Color(0.5, 0.5, 0.5))
		end
		names[i] = en[1] .. (en[3] and " (on)" or "") .. (en.off and " (greyed)" or "")
	end
	SH.more_w, SH.more_at = w, at or SH.more_b
	log:info("fp shell: the ... menu: " .. table.concat(names, ", "))
	if not sh then
		-- Under the toolbar's button, at the text size now, by the keyboard
		-- too
		if magic.ui_text_scale then
			magic.ui_text_scale(w, panel.share())
		end
		w:SetPosition(at.screenPosition.x, at.screenPosition.y + at.height)
		w.visible = true
		panel.keyboard_menu(w)
	end
end

-- The shell's window: the UI half's background, header, foot and status
function SH.build()
	-- (the bar's mode dropdown goes with the window)
	panel.unlight("bar")
	for _, k in ipairs({"win", "head", "chip"}) do
		if SH[k] then
			SH[k]:Remove()
			SH[k] = nil
		end
	end
	drop_more()
	SH.placed = {}
	if not SH.shell() then
		return
	end
	-- Viewing's sheet's head (its title and X; a swipe down from it closes
	-- it) and the selection's chip, over the world, placed by view_tick
	if SH.viewing() then
		local h = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
		h:SetName("fp: sheet head")
		h:SetLayout(magic.LM_FREE, 0, magic.IntRect(0, 0, 0, 0))
		h.priority, h.opacity = -1, 1
		SH.head, SH.head_t = h, panel.label(h, "")
		SH.head_x = panel.button(h, "X", function() SH.close("X") end)
		SH.head_x:SetName("sheet close")
		local c = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
		c:SetName("fp: chip")
		c:SetLayout(magic.LM_FREE, 0, magic.IntRect(0, 0, 0, 0))
		c.priority, c.opacity = -1, 1
		SH.chip, SH.chip_t = c, panel.label(c, "")
		SH.chip_b = panel.button(c, "Details", function() SH.show("props") end)
		SH.chip_b:SetName("shell details")
		SH.chip_of, SH.head_at, SH.chip_at = nil, nil, nil
	end
	local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
	SH.win = w
	SH.laid, SH.gap = nil, nil
	w:SetName("fp: touch shell")
	w:SetLayout(magic.LM_FREE, 0, magic.IntRect(0, 0, 0, 0))
	-- Under the panes, opaque: the world is not under it
	w.priority = -2
	w.opacity = 1
	w.clipChildren = true
	-- The header: Back carries the pane's title; a press on it or on the
	-- row's empty part may drag the divider, and a drag is then no Back
	SH.back_b = panel.button(w, "<", function()
		if not SH.divider_moved then
			SH.back()
		end
	end)
	SH.title = SH.back_b:GetChild(0)
	SH.back_b:SetName("shell back")
	SH.label = panel.label(w, "")
	magic.SubscribeToEvent(SH.back_b, "Pressed", function()
		SH.drag, SH.divider_moved = "back", nil
	end)
	local UU = require("buildat/extension/ui_utils")
	-- [FP_VIEW_BAR] 2D / 3D / Walk one dropdown, as the mode's; Picks
	SH.bar_view = UU.dropdown(w, VIEWS, S.view, M.pick_view,
			{height = SH.TOUCH, name = "shell view"})
	SH.bar_view_w = SH.bar_view.width
	SH.picks_b = panel.button(w, SH.picks_label(), SH.picks)
	SH.picks_b:SetName("shell picks")
	SH.header_said, SH.title_set = nil, nil
	SH.more_b = panel.button(w, "...", SH.more)
	SH.more_b:SetName("shell more")
	-- The bar's own: Undo first, the mode ([FP_MODE_DROPDOWN]) after the
	-- views
	SH.bar_undo = panel.button(w, "Undo", function() E.doc.undo() end)
	SH.bar_undo:SetName("shell bar undo")
	-- (a touch size tall, its rows too; narrowed by the bar from its
	-- longest choice's width and 48 for the arrow)
	SH.bar_mode = UU.dropdown(w, E.MODES,
			S.mode, E.set_mode, {height = SH.TOUCH, name = "shell bar mode"})
	SH.bar_mode_w = SH.bar_mode.width
	-- (their arrows, ui_utils' "▼" after the shown choice, at the middle)
	for _, d in ipairs({SH.bar_mode, SH.bar_view}) do
		local arrow = d:GetChild(1)
		arrow:SetFixedHeight(arrow.minHeight)
		arrow.verticalAlignment = magic.VA_CENTER
	end
	SH.empty = panel.label(w, "")
	-- The foot: the touch bar's (editor.lua's build_toolbar off the shell)
	SH.acts = {}
	for _, a in ipairs({
			{"undo", "Undo", function() E.doc.undo() end},
			{"redo", "Redo", function() E.doc.redo() end},
			{"delete", "Delete", function() A.delete_selected() end},
			-- ([FP_VIEW_BAR] Picks with Select, Angle with the rest; Angle in
			-- "..." too)
			{"picks", SH.picks_label(), function()
				if S.tool == "select" then
					SH.picks()
				else
					S.touch_angle = not S.touch_angle
				end
			end},
			{"use", "Use", function() M.use_button() end},
			{"sit", "Sit", function() M.sit() end},
			{"cancel", "Cancel", function() M.escape() end}}) do
		local b = panel.button(w, a[2], a[3])
		b:SetName("shell " .. a[1])
		SH.acts[#SH.acts + 1] = {b = b, t = b:GetChild(0),
			use = a[1] == "use" or a[1] == "sit", esc = a[1] == "cancel",
			picks = a[1] == "picks"}
	end
	SH.status = panel.label(w, "")
	SH.status_said = nil
end

-- Its parts where the UI half is now (after the text size's scaling)
local function place_shell()
	local u, w, T = SH.ui, SH.win, SH.TOUCH
	w:SetPosition(u[1], u[2])
	w:SetFixedSize(u[3], u[4])
	local sy = u[4] - PAD - SH.status.height
	SH.status:SetPosition(PAD, sy)
	-- (the bar, and viewing's: the header alone)
	local foot = SH.on() and not SH.bar
	SH.status.visible, SH.empty.visible = foot, foot
	-- The buttons in rows as they fit (each its label's width, at least the
	-- touch size), each row stretched across; Use and Sit in Walk only
	local room, rows = u[3] - 2 * PAD, {{used = -4}}
	for _, a in ipairs(SH.acts) do
		local b, tw = a.b, a.t.width
		if a.esc then
			-- (Cancel's width as Menu too: a flip moves nothing)
			local s = a.t.text
			a.t.text = "Cancel"
			tw = math.max(tw, a.t.width)
			a.t.text = s
		elseif a.picks then
			-- (Picks' or Angle's, as wide as the wider: a tool taken moves
			-- nothing)
			local s = a.t.text
			a.t.text = SH.picks_label()
			tw = a.t.width
			a.t.text = angle_label()
			tw = math.max(tw, a.t.width)
			a.t.text = s
		end
		local bw, r = math.max(T, tw + 16), rows[#rows]
		b.visible = foot and (not a.use or S.view == "walk")
		if not b.visible then
			bw = nil
		elseif #r > 0 and r.used + 4 + bw > room then
			r = {used = -4}
			rows[#rows + 1] = r
		end
		if bw then
			r[#r + 1], r.used = {b = b, w = bw}, r.used + 4 + bw
		end
	end
	if SH.viewing() then
		SH.pane_rect = sheet_rect()
		return
	end
	local ay = sy - #rows * (T + 4)
	for i, r in ipairs(rows) do
		local x, extra = PAD, math.floor((room - r.used) / #r)
		for _, c in ipairs(r) do
			c.b:SetFixedSize(c.w + extra, T)
			c.b:SetPosition(x, ay + (i - 1) * (T + 4))
			x = x + c.w + extra + 4
		end
	end
	local top = PAD + T + 4
	SH.empty:SetPosition(PAD, top + 4)
	SH.pane_rect = {u[1] + PAD, u[2] + top, u[3] - 2 * PAD, ay - 4 - top}
end

-- The header: "< <title>" at the left, as wide as its text, the title cut
-- to leave the rest their room; the row's empty part (gap) after it;
-- the view's dropdown and "..." at the right
-- simplified: a header under about 340 UI px across (the corner button
-- not counted; the back button and the grip keep a touch size) has the view buttons
-- narrower than the touch size, not in a second row (Kit's)
-- [FP_TOUCH_EDIT] The corner button's room at its right end, where the
-- header reaches the screen's top right. The bar: Undo, the views and
-- the mode dropdown from the left, the rest of the row its empty part
local function place_header(t)
	local u, T = SH.ui, SH.TOUCH
	local right = u[3] - PAD - (SH.corner_in_header() and SH.corner_w() + 4 or 0)
	local x = right - T
	SH.more_b:SetFixedSize(T, T)
	SH.more_b:SetPosition(x, PAD)
	-- ([FP_TOUCH_VIEWING] viewing's: the bar's less Undo, "..." kept)
	local vw = SH.viewing()
	local bar = SH.bar and not vw
	SH.more_b.visible, SH.bar_undo.visible, SH.bar_mode.visible = not bar, bar,
			bar or vw
	-- ([FP_VIEW_BAR] Picks with Select: viewing's always, the bar's if it
	-- fits with the touch size kept)
	SH.picks_b.visible = (bar or vw) and S.tool == "select"
	if bar or vw then
		SH.back_b.visible, SH.label.visible = false, false
		SH.shown_title = ""
		-- (narrowed as the views are, to leave the grip a touch target)
		local bs, ws, need = {SH.bar_view, SH.bar_mode}, {}, 0
		if bar then
			table.insert(bs, 1, SH.bar_undo)
		end
		if SH.picks_b.visible then
			bs[#bs + 1] = SH.picks_b
		end
		-- (short of room, less padding first, then Picks' label shorter
		-- (the bar's: then none), then under the touch size: 412 px of a
		-- phone ran Walk into Electrical)
		-- simplified: past that the labels overlap; shorter ones (Elec.) if
		-- a phone narrower than 360 px needs them
		local room = (vw and x or right - T) - 2 * PAD
		local has = SH.picks_b.visible
		local passes = {{T, 16, 0}, {T, 8, 0}, {T, 2, 0}, {T, 2, 1}, {T, 2, 2}}
		passes[#passes + 1] = bar and {T, 2, "none"} or nil
		passes[#passes + 1] = {0, 2, bar and "none" or 2}
		for _, lp in ipairs(passes) do
			if has and lp[3] == "none" and SH.picks_b.visible then
				SH.picks_b.visible = false
				bs[#bs], ws[#ws] = nil, nil
			elseif has and lp[3] ~= "none" then
				SH.picks_b:GetChild(0).text = SH.picks_label(lp[3])
			end
			need = 0
			for i, b in ipairs(bs) do
				-- (a dropdown's: its longest choice and the arrow's room)
				local tw = b == SH.bar_mode and SH.bar_mode_w - 28 or
						b == SH.bar_view and SH.bar_view_w - 28 or
						b:GetChild(0).width
				ws[i] = math.max(lp[1], tw + lp[2])
				need = need + ws[i] + 4
			end
			if need <= room then
				break
			end
		end
		local k = math.min(1, room / need)
		local end_x = vw and x or right
		x = PAD
		for i, b in ipairs(bs) do
			local bw = math.floor(ws[i] * k)
			b:SetFixedSize(bw, T)
			b:SetPosition(x, PAD)
			x = x + bw + 4
		end
		-- (the mode's arrow where it has its room; a phone's portrait 412 px
		-- has not, and the choice's text ran under it)
		SH.bar_mode:GetChild(1).visible = SH.bar_mode.width >= SH.bar_mode_w - 20
		SH.bar_view:GetChild(1).visible = SH.bar_view.width >= SH.bar_view_w - 20
		SH.gap = {x - 4, end_x}
		return
	end
	-- The view's dropdown left of "...", narrowed to leave the back button
	-- and the grip their room ([FP_TOUCH_EDIT]): the corner button left a
	-- landscape phone's UI half little
	local bw = math.max(T, math.min(SH.bar_view_w, x - 2 * PAD - 2 * T - 12))
	x = x - 4 - bw
	SH.bar_view:SetFixedSize(bw, T)
	SH.bar_view:SetPosition(x, PAD)
	SH.bar_view:GetChild(1).visible = bw >= SH.bar_view_w - 20
	-- (the title cut to leave the grip a touch target, [FP_TOUCH_EDIT])
	local most, n = x - 4 - PAD - T, #t
	local can = SH.back_to() ~= nil
	local tx, pre = can and SH.title or SH.label, can and "< " or ""
	tx.text = pre .. t
	while tx.width + 16 > most and n > 0 do
		n = n - 1
		tx.text = pre .. t:sub(1, n) .. ".."
	end
	if tx.width + 16 > most then
		tx.text = can and "<" or ""
	end
	SH.back_b.visible, SH.label.visible = can, not can
	SH.shown_title = tx.text
	if not can then
		SH.label:SetPosition(PAD + 8, PAD + math.floor((T - SH.label.height) / 2))
		SH.gap = {PAD - 1, x}
		return
	end
	local bw = math.max(T, math.min(most, SH.title.width + 16))
	SH.back_b:SetFixedSize(bw, T)
	SH.back_b:SetPosition(PAD, PAD)
	SH.gap = {PAD + bw, x}
end

-- Each target in a window at the touch size: a button, a field, a dropdown
-- at least SH.TOUCH high (a button as wide), a check box SH.TOUCH square;
-- in a row (panel.row's, its var FpRow) in a scroll view free to grow, so
-- the row's layout spreads them across it (Kit's touch_size)
local function touch_size(el, depth, scrolled)
	local T = SH.TOUCH
	local in_row = scrolled and el:GetVar("FpRow") == "1"
	for i = 0, el:GetNumChildren() - 1 do
		local c = el:GetChild(i)
		local t = c and c:GetTypeName()
		if t == "CheckBox" then
			c:SetFixedSize(T, T)
		elseif t == "Button" or t == "LineEdit" or t == "DropDownList" then
			-- (a pane's field focused by a tap only, [FP_TOUCH_PANE_TAPS])
			if t == "LineEdit" and scrolled and S.touch then
				c:SetFocusMode(magic.FM_NOTFOCUSABLE)
			end
			if c.maxHeight < T then
				c.maxHeight = T
			end
			if c.minHeight < T then
				c.minHeight = T
			end
			-- (a ui_utils label row fixed at its dropdown's height as tall:
			-- its least height over its most, a column laid out again gave
			-- the excess to its flexible rows, [FP_TOUCH_PROPS_WIDE])
			if el.maxHeight < c.minHeight then
				el:SetFixedHeight(c.minHeight)
			end
			if t == "Button" and c.minWidth < T then
				if c.maxWidth < T then
					c.maxWidth = T
				end
				c.minWidth = T
			end
			if in_row then
				c.maxWidth = 100000
			end
		elseif c and t ~= "ScrollBar" and t ~= "Text" and depth < 40 then
			touch_size(c, depth + 1, scrolled or t == "ScrollView")
		end
	end
	-- (laid out again as panel.row's: a target's new maximum is not applied
	-- by itself)
	if in_row then
		el:SetLayout(magic.LM_HORIZONTAL, 4, magic.IntRect(0, 0, 0, 0))
	end
end

function SH.title_of(p)
	if p == "dialog" then
		return S.replace and "Replace" or S.picker and (S.picker.fit and
				"Fit to samples" or S.picker.title) or "Dialog"
	end
	if p == "filter" or p == "props" and SH.viewing() then
		return p == "filter" and "Filter" or "Details"
	end
	-- (Electrical's View panel and Lists tabs are in the palette's place)
	return p == "palette" and S.electrical and "Electrical" or TITLES[p]
end

local function status_text()
	local d, n = E.doc, 1
	for _ in pairs(d.others) do
		n = n + 1
	end
	return (d.plan_name or "") .. " · Editing · " .. n .. " here"
end

-- [FP_TOUCH_EDIT] **The corner button** (see the top): a button of the
-- root's, out of the UI fit, over the panes
local function corner()
	local b = SH.corner
	if not b then
		b = panel.button(magic.ui.root, "Start editing", function()
			SH.corner_tap()
		end)
		b:SetName("shell corner")
		b:SetVar("FollowsRoot", "1")
		b:SetAlignment(magic.HA_LEFT, magic.VA_TOP)
		b.priority = 50
		b.visible = false
		SH.corner = b
	end
	return b
end
local function corner_text()
	return E.doc and E.doc.can("edit") and "Stop editing" or "Start editing"
end
-- Its width (UI units), the label it has now
function SH.corner_w()
	local t, s = corner():GetChild(0), corner_text()
	if t.text ~= s then
		t.text = s
	end
	return math.max(SH.TOUCH, t.width + 24)
end
-- Whether it is at the header's right end: the UI half's top right is the
-- screen's
function SH.corner_in_header()
	local u = SH.ui
	return SH.shell() and u ~= nil and u[2] == 0 and
			u[1] + u[3] >= magic.ui.root.width
end
function SH.corner_tap()
	local d = E.doc
	if d.can("edit") then
		-- Done with the properties: viewing shows the selection without them
		if SH.on() and not SH.bar and SH.pane == "props" then
			panel.folds.props = true
		end
		log:info("fp shell: the corner: to viewing")
		d.set_editing(false)
		return
	end
	-- What the view shows is what editing opens on ([FP_TOUCH_VIEWING]
	-- viewing's: the sheet's pane)
	if SH.viewing() then
		SH.want = cur() or S.primary and "bar" or "split"
	else
		local p = A.wins().props
		local shown = p and panel.top(p).visible and not panel.folded("props")
		SH.want = S.primary and (shown and "props" or "bar") or "split"
	end
	SH.want_until = buildat.get_time_us() + 5000000
	log:info("fp shell: the corner: to editing, " .. SH.want)
	d.set_editing(true)
end
-- Each frame: shown on a touchscreen whenever the plan's mode can change,
-- at the top right
local function corner_tick()
	local d = E.doc
	-- (a mouse's touch mode too: viewing's bar has no other way to editing)
	local up = (S.touch or SH.mode() ~= "desktop") and d ~= nil and
			not S.suspended and not S.paused and
			not d.ui_hidden and M.fe.s == nil and
			(d.can("edit") or d.can("can_edit"))
	local b = (up or SH.corner) and corner()
	if not b then
		return
	end
	if b.visible ~= up then
		b.visible = up
	end
	if not up then
		return
	end
	local w = SH.corner_w()
	local x = magic.ui.root.width - PAD - w
	if b.width ~= w or b.position.x ~= x or b.position.y ~= PAD then
		b:SetFixedSize(w, SH.TOUCH)
		b:SetPosition(x, PAD)
		local sc = magic.ui.scale
		log:info(string.format("fp shell: the corner \"%s\" at %d %d %d %d",
				b:GetChild(0).text, x * sc, PAD * sc, w * sc, SH.TOUCH * sc))
	end
end

-- Whether a point (UI units) is on the corner button or a toast's button
-- (notices.lua), viewing's chip or a sheet's head, which are over the world
-- ([FP_TOUCH_MENU_THROUGH] all of it while the "..." menu is up: in viewing
-- it hangs over the world, and a finger on its item reached the plan)
function SH.over(x, y)
	return SH.more_w ~= nil or
			panel.over({SH.corner, SH.chip or false, SH.head or false}, x, y) or
			M.notices.over(x, y)
end

-- The divider dragged by the header: by as much as the pointer moved since
-- it was pressed (a finger is the left button too), once that is a quarter
-- of the touch size; let go, kept. A press on the empty part let go without
-- a drag (the grip's tap) toggles the bar; a drag from the bar starts at
-- the bar's height on a tall screen, at the split's on a wide one.
-- [FP_TOUCH_EDIT] A step is cheap: the world's rect and the shell's parts
-- move, the pane only moves (made again for its width once let go, as
-- before), nothing is logged until let go, and the plan keeps its scale
-- (tick)
local function drag_divider()
	local input = magic.input
	local p = input:GetMousePosition()
	local d = SH.drag
	local r, sc = magic.ui.root, magic.ui.scale
	if type(d) ~= "table" then
		d = {x = p.x, y = p.y, tall = SH.split.tall, wide = SH.split.wide,
			grip = d == true}
		SH.drag = d
	end
	if not SH.divider_moved and math.abs(p.x - d.x) + math.abs(p.y - d.y) >
			SH.TOUCH / 4 * sc then
		SH.divider_moved = true
		if SH.bar then
			SH.bar = false
			if SH.tall then
				d.tall = 1 - (SH.TOUCH + 2 * PAD) / r.height
			end
		end
	end
	-- (each frame's time while it moves, logged let go: a check's measure)
	local now = buildat.get_time_us()
	if SH.divider_moved and d.t then
		d.frames = d.frames or {}
		d.frames[#d.frames + 1] = (now - d.t) / 1000
	end
	d.t = now
	if not input:GetMouseButtonDown(magic.MOUSEB_LEFT) then
		SH.drag = nil
		-- (laid out and logged as it is now)
		SH.laid, SH.title_set = nil, nil
		if not SH.divider_moved then
			if d.grip then
				SH.bar = not SH.bar
				log:info("fp shell: the grip tapped: " .. (SH.bar and "the bar" or
						"the split"))
			end
			return
		end
		local f = d.frames or {0}
		table.sort(f)
		log:info(string.format("fp shell: the divider dragged: frames p50 %.1f " ..
				"p95 %.1f ms (%d frames)", f[math.ceil(#f * 0.5)],
				f[math.ceil(#f * 0.95)], #f))
		if buildat.set_app_preference then
			buildat.set_app_preference("fp_ui_split", string.format("%.3f %.3f",
					SH.split.tall, SH.split.wide))
		end
		log:info(string.format("fp shell: the split %.2f %.2f", SH.split.tall,
				SH.split.wide))
		return
	end
	if not SH.divider_moved then
		return
	end
	local dx, dy = (p.x - d.x) / sc / r.width, (p.y - d.y) / sc / r.height
	local function clamp(v)
		return math.max(0.2, math.min(0.8, v))
	end
	if SH.tall then
		SH.split.tall = clamp(d.tall + dy)
	else
		SH.split.wide = clamp(d.wide + (SH.mode() == "lh" and dx or -dx))
	end
end

-- (rounded: %d cut 400 UI units at a scale of 1.03 to 411 px)
local function px_rect(r)
	local sc = magic.ui.scale
	local function p(v) return math.floor(v * sc + 0.5) end
	return string.format("%d %d %d %d", p(r[1]), p(r[2]), p(r[3]), p(r[4]))
end

-- A text wrapped at w (its width first and its text laid out again: a
-- Text's height follows its lines then, not on a resize; notices.lua's)
local function wrap(text, w)
	text:SetFixedWidth(w)
	text:SetWordwrap(true)
	text.text = text.text
end

-- An element's least width as laid out: a layout's own minWidth is 0
-- (Urho3D does not set it), so its shown children's, summed where they are
-- side by side (a ui_utils label row: its label and dropdown, which in a
-- tab row ran Structure's palette past a phone's pane, [FP_VIEW_PALETTE]),
-- else the widest; recursively where theirs is 0.
-- simplified: counted at 4 px spacing and no border (the layout's are not
-- readable here)
local function least_w(el)
	local sum, most, across, px = -4, 0, true, nil
	for i = 0, el:GetNumChildren() - 1 do
		local c = el:GetChild(i)
		if c.visible then
			local w = c.minWidth > 0 and c.minWidth or least_w(c)
			sum, most = sum + w + 4, math.max(most, w)
			across = across and (px == nil or c.position.x >= px)
			px = c.position.x + c.width
		end
	end
	return math.max(el.minWidth, across and sum or most)
end

-- [FP_TOUCH_PROPS_WIDE] Nothing in a pane's body wider than it (bw): a
-- text of its own or a button's wrapped (a curtain's Material line, "The
-- palette entry on that face (double click)" at 100 %), a row of
-- panel.row's or a labelled dropdown laid out down (a label, its field and
-- presets: [FP_ENERGY]'s U row; a run's Cable at 100 %). The body took its
-- widest child's width, clipped by the screen.
-- simplified: not laid back across when the pane widens (a rebuild of the
-- panel is); a dropdown wider than the pane, its choices' width, is left
local function fit_rows(el, bw, depth)
	local row = el:GetVar("FpRow") == "1"
	local w = -4
	for i = 0, el:GetNumChildren() - 1 do
		local c = el:GetChild(i)
		local t = c:GetTypeName()
		if t == "Text" and not row and c.minWidth > bw then
			wrap(c, bw)
		elseif t == "Button" and not row then
			-- (a button's widest text, beside what else it has, a check's box,
			-- and 16 for its borders: the button as tall)
			local l, rest = nil, 16
			for j = 0, c:GetNumChildren() - 1 do
				local g = c:GetChild(j)
				if g:GetTypeName() == "Text" and (not l or g.minWidth > l.minWidth) then
					rest, l = rest + (l and l.minWidth or 0), g
				else
					rest = rest + g.minWidth
				end
			end
			if l and l.minWidth + rest > bw then
				wrap(l, bw - rest)
				l:SetTextAlignment(magic.HA_CENTER)
				c.minWidth = math.min(c.minWidth, bw)
				c.minHeight = math.max(c.minHeight, l.height + 8)
				c.maxHeight = math.max(c.maxHeight, c.minHeight)
			end
		elseif t == "UIElement" and depth < 40 then
			fit_rows(c, bw, depth + 1)
		end
		-- (shown ones: viewing hides buttons; counted as fitted)
		if c.visible then
			w = w + least_w(c) + 4
		end
	end
	-- (a ui_utils label row, fixed at its dropdown's height: its label in
	-- a box of its text's height above it. simplified: counted at 4 px
	-- spacing, not its 10; laid down, its label's box keeps its fixed width
	-- and ui_utils' drops_update still measures and fixes it (and a row
	-- not filled at label + dropdown) as if side by side, which can
	-- overhang the label's line: ui_utils laying its rows down would not)
	local fixed = el.minHeight > 0 and el.minHeight == el.maxHeight
	if (row or fixed) and w > bw then
		if fixed then
			el.minHeight, el.maxHeight = 0, 100000
			local b = el:GetChild(0)
			if b.minHeight == 0 and b:GetNumChildren() > 0 then
				b:SetFixedHeight(b:GetChild(0).height)
			end
		end
		el:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	end
end

-- A pane's view in the pane: as tall as its body, at most to the pane's
-- foot and, with a wide screen's keyboard up, to above it; its body the
-- view's width. The field typed in scrolled into it once (Kit's fit_view);
-- a rebuilt one's scroll put back, and where it is kept (SH.wrap)
local function fit_view(rec, pr, tall, moving)
	local view = rec.view
	local body = view.contentElement
	local f = magic.ui.focusElement
	local typing = f ~= nil and f:GetTypeName() == "LineEdit"
	local kb = typing and buildat.keyboard_height() or 0
	local vy = view.screenPosition.y
	-- (by the view's place in its window, which viewing's sheet moves)
	local room = pr[4] - (vy - rec.win.screenPosition.y) - 8
	if kb > 0 and not tall then
		room = math.min(room, magic.ui.root.height - kb - vy - 4)
	end
	local vw = pr[3] - 12
	local bh, h, more, bw, key
	local function measure()
		bh = body.height + 4
		h = math.max(SH.TOUCH, math.min(bh, room))
		more = h < bh
		bw = vw - 4 - (more and view.verticalScrollBar.width + 4 or 0)
		key = h .. " " .. vw .. " " .. bw .. " " .. tostring(more)
	end
	measure()
	if rec.fitted ~= key then
		-- Its rows fitted to the width first ([FP_TOUCH_PROPS_WIDE]), then
		-- measured again: laid down and wrapped they make it taller, which
		-- the view's height, its scroll bar and a kept scroll go by; a
		-- scroll bar come with that, fitted once more at the narrower width.
		-- Not while a divider's drag moves the pane (let go makes it again)
		for _ = 1, moving and 0 or 2 do
			local was = more
			fit_rows(body, bw, 0)
			body:SetFixedWidth(bw)
			measure()
			if more == was then
				break
			end
		end
		rec.fitted = not moving and key or nil
		view:SetScrollBarsVisible(false, more)
		body:SetFixedWidth(bw)
		view:SetFixedSize(vw, h)
	end
	if rec.keep then
		view.viewPosition = magic.IntVector2(0, math.min(rec.keep,
				math.max(0, bh - h)))
		-- (for a check)
		log:info("fp shell: the " .. rec.pane .. " pane kept scrolled at " ..
				view.viewPosition.y .. " (was " .. rec.keep .. ")")
		rec.keep = nil
	end
	-- (the palette's picked entry where its row was clicked, or in view:
	-- editor.lua's build_palette)
	if rec.show then
		view.viewPosition = magic.IntVector2(0, M.palette_show(
				view.viewPosition.y, h, bh, vy, rec.show))
		rec.show = nil
	end
	SH.scrolled[rec.pane] = {key = rec.key, y = view.viewPosition.y}
	if kb == 0 then
		return
	end
	local fp, bp = f.screenPosition, body.screenPosition
	if fp.x < bp.x or fp.x >= bp.x + body.width or fp.y < bp.y or
			fp.y >= bp.y + body.height then
		return
	end
	local fy = fp.y - bp.y
	local k = fy .. " " .. kb
	if SH.kb_key ~= k then
		SH.kb_key = k
		view.viewPosition = magic.IntVector2(0, math.max(0, math.min(fy - 8,
				bh - h)))
	end
	-- (for a check, as it moves: pixels)
	local sc = magic.ui.scale
	local said = string.format("fp shell: typing: the field %d to %d, the " ..
			"keyboard from %d", fp.y * sc, (fp.y + f.height) * sc,
			(magic.ui.root.height - kb) * sc)
	if said ~= SH.typing_said then
		SH.typing_said = said
		log:info(said)
	end
end

-- [FP_TOUCH_PANE_TAPS] **A pane's field takes the focus on a tap only**
-- (user: a swipe on Properties begun on a field opened the keyboard): on a
-- touchscreen a pane's fields are not focusable (touch_size), so a finger
-- put on one focuses nothing; let go within slop() of where it went
-- down, it focuses the field, and dragged further it scrolls the pane as a
-- drag begun anywhere else in it does (Urho3D's ScrollView leaves a touch
-- begun on a text field to the field), not selecting its text meanwhile.
-- The field is focusable while it has the focus (Escape, the phone's Back,
-- leaves it), and not again after (field_tick)
-- (SLOP_CSS CSS pixels, a straight line's: index.html's touchend takes
-- the same for a tap that focuses a field's stand-in; natively a CSS pixel
-- is a device pixel)
local SLOP_CSS = 10
local function slop()
	return SLOP_CSS * buildat.display_density() / magic.ui.scale
end
local held
local function field_at(el, x, y, depth)
	for i = 0, el:GetNumChildren() - 1 do
		local c = el:GetChild(i)
		if c.visible then
			if c:GetTypeName() == "LineEdit" then
				if panel.over({c}, x, y) then
					return c
				end
			elseif depth < 20 then
				local f = field_at(c, x, y, depth + 1)
				if f then
					return f
				end
			end
		end
	end
	return nil
end
local function touch_xy(d)
	local sc = magic.ui.scale
	return d:GetInt("X") / sc, d:GetInt("Y") / sc
end
local function pane_view()
	return SH.shell() and SH.placed.w and SH.views[SH.placed.w]
end
-- The touch let go of (its own end, a second finger's, its pane made
-- again): its field's text selectable again (a pane made again meanwhile
-- has it gone: pcall)
local function release()
	local h = held
	held = nil
	if h then
		pcall(function() h.f.textSelectable = h.sel end)
	end
end
-- The touch held, unless its pane was made again meanwhile (its field gone)
local function holding(d)
	local h, rec = held, pane_view()
	if h and not (rec and rec.view == h.view) then
		release()
	end
	return held and d:GetInt("TouchID") == held.id and held
end
-- [FP_TOUCH_VIEWING] A swipe down closes viewing's sheet: begun on its
-- head, or on its pane while that is scrolled to the top (and still is at
-- its end), a TOUCH down and mostly down
local swipe
magic.SubscribeToEvent("TouchBegin", function(_, d)
	local rec = S.touch and pane_view()
	local x, y = touch_xy(d)
	release()
	swipe = nil
	-- ([FP_TOUCH_MENU_THROUGH] with the "..." menu up a touch is the menu's:
	-- no field under it focused, no pane scrolled, no sheet swiped away)
	if SH.more_w then
		return
	end
	local body = rec and panel.over({rec.view}, x, y)
	if SH.viewing() and SH.sheet and (panel.over({SH.head}, x, y) or body and
			rec.view.viewPosition.y == 0) then
		swipe = {id = d:GetInt("TouchID"), x = x, y = y, body = body}
	end
	if not rec or not panel.over({rec.view}, x, y) then
		return
	end
	local f = field_at(rec.view.contentElement, x, y, 0)
	if f and not f:HasFocus() then
		held = {id = d:GetInt("TouchID"), f = f, view = rec.view, x = x, y = y,
			vy = rec.view.viewPosition.y, sel = f.textSelectable,
			-- A multi-line one, the Notes, scrolls its own text by a finger,
			-- or leaves the drag to the pane's view where its text fits (a
			-- client before 0.8.47, with no text_bar, does neither)
			own = f.multiLine and require("buildat/extension/ui_utils").text_bar,
			-- (the finger on the one that glides: a tap that stops it)
			stop = select(2, pcall(function()
				return SH.glide.moving and panel.over({SH.glide.f}, x, y)
			end)) == true}
		f.textSelectable = false
	end
end)
magic.SubscribeToEvent("TouchMove", function(_, d)
	local h = holding(d)
	if not h then
		return
	end
	local x, y = touch_xy(d)
	local k = slop()
	h.moved = h.moved or (x - h.x) ^ 2 + (y - h.y) ^ 2 > k * k
	if h.moved and not h.own then
		local v = h.view
		local top = math.max(0, v.contentElement.height + 4 - v.height)
		v.viewPosition = magic.IntVector2(0, math.max(0, math.min(top,
				math.floor(h.vy - (y - h.y) + 0.5))))
	end
end)
magic.SubscribeToEvent("TouchEnd", function(_, d)
	local s = swipe
	if s and d:GetInt("TouchID") == s.id then
		swipe = nil
		local x, y = touch_xy(d)
		local rec = pane_view()
		if y - s.y > SH.TOUCH and y - s.y > 2 * math.abs(x - s.x) and
				not (s.body and rec and rec.view.viewPosition.y > 0) then
			release()
			SH.close("a swipe down")
			return
		end
	end
	local h = holding(d)
	if not h then
		return
	end
	release()
	-- (viewing's read-only fields are not focused: a phone's keyboard
	-- would come up for nothing)
	-- (nor one a tap stopped the glide of)
	if h.moved and h.own then
		SH.glide = {f = h.f}
	elseif not h.moved and not h.stop and h.f.editable then
		-- (the field tapped before not focusable again first: a second
		-- field's tap in the same frame left it focusable)
		local o = SH.tapped
		if o and o ~= h.f then
			pcall(function() o:SetFocusMode(magic.FM_NOTFOCUSABLE) end)
		end
		h.f:SetFocusMode(magic.FM_FOCUSABLE_DEFOCUSABLE)
		h.f:SetFocus(true)
		SH.tapped = h.f
	end
end)
local function field_tick()
	local f = SH.tapped
	-- (a field gone with its pane reads as an error)
	local ok, has = pcall(function() return f and f:HasFocus() end)
	if f and not (ok and has) then
		SH.tapped = nil
		pcall(function() f:SetFocusMode(magic.FM_NOTFOCUSABLE) end)
	end
	-- The multi-line field dragged last, whether its text glides on
	local g = SH.glide
	if g then
		local there, y = pcall(function() return g.f.childOffset.y end)
		g.moving, g.y = there and g.y and y ~= g.y, y
	end
end

-- The guide line, the time-lapse's clock and the chat's
-- lines (init.lua's) in the world's rect (after editor.lua's own placing,
-- M.update)
function SH.place_overlays(hud, clock)
	local r = SH.world
	local msg = E.doc and E.doc.msg_text
	if not r then
		if SH.overlaid then
			SH.overlaid = nil
			hud:SetPosition(0, -12)
			if clock then
				clock:SetPosition(0, 40)
			end
			if msg then
				msg:SetPosition(10, -44)
			end
		end
		return
	end
	SH.overlaid = true
	local root = magic.ui.root
	if msg then
		msg:SetPosition(r[1] + 10, r[2] + r[4] - root.height - 44)
	end
	local dx = math.floor(r[1] + r[3] / 2 - root.width / 2)
	if S.touch then
		hud:SetFixedWidth(math.max(SH.TOUCH, r[3] - 24))
	end
	hud:SetPosition(dx, r[2] + r[4] - root.height - 12)
	if clock then
		clock:SetPosition(dx, r[2] + 40)
	end
end

-- The shell's own windows among A.wins()'s (not a pane's)
local OWN = {shell = true, head = true, chip = true}

-- [FP_TOUCH_VIEWING] The chip's line: the Properties' heading (its first
-- text) and its first two values, a field's label and text or a "Label:
-- value" text (a read-only dropdown's)
local function chip_line(w)
	local head, vals = nil, {}
	local function walk(el, depth)
		for i = 0, el:GetNumChildren() - 1 do
			if #vals >= 2 then
				return
			end
			local c = el:GetChild(i)
			local t = c:GetTypeName()
			if t == "Text" then
				if not head then
					head = c.text
				elseif c.text:find(": ") then
					vals[#vals + 1] = c.text
				end
			elseif t == "UIElement" and c:GetVar("FpRow") == "1" and
					c:GetNumChildren() == 2 and
					c:GetChild(1):GetTypeName() == "LineEdit" then
				local v = c:GetChild(1).text
				-- (a name alone)
				local l = tostring(c:GetChild(0).text)
				if v ~= "" then
					vals[#vals + 1] = (l == "Name" and "" or l .. " ") .. v
				end
			elseif t ~= "Button" and depth < 8 then
				walk(c, depth + 1)
			end
		end
	end
	walk(w, 0)
	table.insert(vals, 1, head)
	return head and table.concat(vals, " · ") or ""
end

-- [FP_TOUCH_VIEWING] The view as it is now, to know a tap's pixel still
-- shows what it did
local function cam_key()
	if S.view == "2d" then
		return table.concat({S.view, S.cx, S.cz, S.span}, " ")
	end
	local p = S.pos or {}
	return table.concat({S.view, p.x or 0, p.y or 0, p.z or 0, S.yaw, S.pitch}, " ")
end

-- [FP_TOUCH_VIEWING] A sheet come up over the selection: the view moved
-- so the tap that selected it is in the world left over (free, UI units), a
-- touch size in from its edges; nothing when it is there already
-- simplified: by the selecting tap's pixel, not the thing's own place: a
-- selection made otherwise, or the view moved since, is not followed
-- simplified: not while walking (S.pos is made again from the walker's
-- feet each frame); a turn (E.view_move's 3D one) would do there if wanted
local function pan_to_free(free)
	local a, T, sc = SH.sel_at, SH.TOUCH, magic.ui.scale
	if S.view == "walk" or not (a and a[4] == S.primary and a[3] == cam_key()) then
		return
	end
	local function into(v, lo, n)
		if n <= 2 * T then
			return lo + n / 2
		end
		return math.max(lo + T, math.min(lo + n - T, v))
	end
	local x, y = a[1] / sc, a[2] / sc
	local tx, ty = into(x, free[1], free[3]), into(y, free[2], free[4])
	if math.abs(tx - x) < 1 and math.abs(ty - y) < 1 then
		return
	end
	tx, ty = math.floor(tx * sc + 0.5), math.floor(ty * sc + 0.5)
	E.view_move(a[1], a[2], tx, ty)
	SH.sel_at = {tx, ty, cam_key(), S.primary}
	log:info(string.format("fp shell: the view moved for the sheet: %d %d to %d %d",
			a[1], a[2], tx, ty))
end

-- [FP_TOUCH_VIEWING] Viewing's each frame: the sheet's pane at the foot of
-- its rect, as tall as it is, its head over it (once it is up); the chip
-- at the world's foot, left of the touch bar (Use, Sit, Cancel), which a
-- sheet hides; SH.world what of the world is left (the notices', the
-- guide's, the chat's)
local function view_tick(world, tops, pw, title)
	local T, root, h, c, tb = SH.TOUCH, magic.ui.root, SH.head, SH.chip,
			S.touch_bar
	if h:GetVar("FpTouch") ~= "1" or c:GetVar("FpTouch") ~= "1" then
		return
	end
	local free = {world[1], world[2], world[3], world[4]}
	local up = SH.sheet ~= nil
	if tb and tb.visible == up then
		tb.visible = not up
	end
	-- (its buttons at the touch size, as the chip's)
	if tb and tb.height < T then
		for i = 0, tb:GetNumChildren() - 1 do
			tb:GetChild(i).minHeight = T
		end
	end
	-- (its pane's window not yet at the touch size: none yet)
	local head = up and not (tops[cur()] and not pw)
	if head then
		local pr = SH.pane_rect
		local bottom = pr[2] + pr[4]
		local y = pw and bottom - pw.height or bottom
		if pw and pw.position.y ~= y then
			pw:SetPosition(pr[1], y)
		end
		local hh = T + 2 * PAD
		local hy = y - hh
		local k = title .. " " .. pr[1] .. " " .. hy .. " " .. pr[3] .. " " .. bottom
		if SH.head_at ~= k then
			SH.head_at = k
			h:SetPosition(pr[1], hy)
			h:SetFixedSize(pr[3], hh)
			SH.head_x:SetFixedSize(T, T)
			SH.head_x:SetPosition(pr[3] - PAD - T, PAD)
			SH.head_t.text = title
			SH.head_t:SetPosition(PAD + 8, PAD + math.floor((T - SH.head_t.height) / 2))
			log:info(string.format("fp shell: the sheet \"%s\" at %s", title,
					px_rect({pr[1], hy, pr[3], bottom - hy})))
		end
		if root.height >= root.width then
			free[4] = hy - free[2]
		elseif pr[1] > root.width / 4 then
			free[3] = pr[1] - PAD - free[1]
		else
			free[1] = pr[1] + pr[3] + PAD
			free[3] = root.width - free[1]
		end
		if SH.pan_due and pw then
			SH.pan_due = nil
			pan_to_free(free)
		end
	end
	if h.visible ~= head then
		h.visible = head
	end
	if not head then
		SH.head_at = nil
	end
	local sel = not up and S.primary ~= nil
	if sel and tops.props ~= SH.chip_of then
		SH.chip_of = tops.props
		SH.chip_line = tops.props and chip_line(tops.props) or ""
	end
	sel = sel and SH.chip_line ~= ""
	local ch = T + 8
	local cy = world[2] + world[4] - PAD - ch
	-- (the touch bar over the chip)
	-- (and both over the bar, [FP_VIEW_BAR])
	local ty = (sel and -(PAD + ch + 4) or 0) - 8 - (root.height - world[4])
	if tb and tb.position.y ~= ty then
		tb:SetPosition(-8, ty)
	end
	if sel then
		local cw = free[3] - 2 * PAD
		local k = SH.chip_line .. " " .. cw .. " " .. cy .. " " .. free[1]
		if SH.chip_at ~= k then
			SH.chip_at = k
			c:SetPosition(free[1] + PAD, cy)
			c:SetFixedSize(cw, ch)
			local b = SH.chip_b
			local bw = math.max(T, b:GetChild(0).width + 16)
			b:SetFixedSize(bw, T)
			b:SetPosition(cw - 4 - bw, 4)
			-- (cut to what is left, at a character's start)
			local tx, s, most = SH.chip_t, SH.chip_line, cw - bw - 24
			tx.text = s
			local n = #s
			while tx.width > most and n > 0 do
				n = n - 1
				while n > 0 and s:byte(n + 1) >= 128 and s:byte(n + 1) < 192 do
					n = n - 1
				end
				tx.text = s:sub(1, n) .. ".."
			end
			tx:SetPosition(8, 4 + math.floor((T - tx.height) / 2))
			log:info(string.format("fp shell: the chip \"%s\" at %s", tx.text,
					px_rect({free[1] + PAD, cy, cw, ch})))
		end
		free[4] = cy - 4 - free[2]
	end
	if tb and tb.visible then
		free[4] = math.min(free[4], root.height + ty - tb.height - 4 - free[2])
	end
	if c.visible ~= sel then
		c.visible = sel
		log:info("fp shell: the chip " .. (sel and "shown" or "hidden"))
	end
	SH.world = free
end

-- Each frame, after the text size's scaling (editor.lua's M.update)
function SH.tick()
	field_tick()
	local on, vw = SH.on(), SH.viewing()
	local shell = on or vw
	-- Editing begun by the corner button: on what was being looked at
	if on and SH.want then
		if SH.want == "bar" then
			SH.bar = true
		elseif SH.want ~= "split" then
			SH.bar = false
			SH.show(SH.want)
		end
		SH.want = nil
	elseif SH.want and (E.doc and E.doc.can("edit") or
			buildat.get_time_us() > SH.want_until) then
		-- (not taken: editing on the desktop's layout, or refused)
		SH.want = nil
	end
	local world, ui, tall, kb = SH.layout()
	SH.tall = tall
	local state = on and "true" or vw and "view" or "false"
	local key = state .. " " .. SH.mode() .. " " .. tostring(tall)
	if key ~= SH.key then
		local was = SH.key and SH.key:match("^%S+")
		SH.key = key
		SH.ui, SH.laid = ui, nil
		-- The panels unfolded meanwhile ([FP_TOUCH] 2's), each its pane
		panel.no_folds = shell
		-- (viewing starts with no sheet, a rotation keeps it; editing on
		-- its pane's window)
		if not (vw and was == "view") then
			SH.sheet = nil
			if shell then
				S.layouts_open = on and SH.pane == "layouts"
			end
		end
		SH.build()
		E.world_rect = shell and world_px(world) or nil
		if on then
			log:info("fp shell on, " .. SH.mode() .. (tall and ", tall" or ", wide"))
		elseif was == "true" or was == "view" and state ~= "view" then
			log:info("fp shell off")
		end
		if vw then
			log:info("fp shell viewing, " .. SH.mode() .. (tall and ", tall" or
					", wide"))
		end
		if shell or was == "true" or was == "view" then
			A.refresh()
		end
	end
	-- [FP_TOUCH_EDIT] The world resized by the divider or the bar: the plan
	-- keeps its scale and stays where it was on the screen (its drawings
	-- are made for a scale, and a drag's step made them again)
	local wr, o = shell and world_px(world) or nil, E.world_rect
	local root = magic.ui.root.width .. " " .. magic.ui.root.height
	if wr and o and S.view == "2d" and kb == 0 and SH.kb_was == 0 and
			SH.root_was == root and table.concat(wr, " ") ~= table.concat(o, " ") then
		local k = S.span / o[4]
		S.span = k * wr[4]
		S.cx = S.cx + (wr[1] + wr[3] / 2 - o[1] - o[3] / 2) * k
		S.cz = S.cz - (wr[2] + wr[4] / 2 - o[2] - o[4] / 2) * k
	end
	SH.kb_was, SH.root_was = kb, root
	-- (the tap that left a selection: where it is on the screen, the view it
	-- was made in; a selection made otherwise has none)
	local tap = E.tap_px
	E.tap_px = nil
	if tap and S.primary then
		SH.sel_at = {tap[1], tap[2], cam_key(), S.primary}
	elseif S.primary ~= SH.was_primary then
		SH.sel_at = nil
	end
	SH.world = shell and world or nil
	E.world_rect = wr
	A.apply_viewport()
	corner_tick()
	if not shell or not SH.win then
		SH.pane_rect = nil
		return
	end
	if SH.drag then
		drag_divider()
	end
	local moving = SH.drag and SH.divider_moved
	-- The rows are laid out for the pane's width (UI units): built again
	-- when it changes, by the scale or the divider (once let go)
	local pw = math.floor(SH.pane_w())
	if pw ~= SH.built_w and not SH.drag then
		if SH.built_w then
			A.refresh()
		end
		SH.built_w = pw
	end
	SH.ui = ui
	-- The pane follows the activity: a dialog up (gone, the pane before
	-- it), a selection made, a tool taken
	-- (viewing's: a selection made from a sheet shows its Details, none
	-- closes them; the chip is a selection's otherwise)
	local dlg = available("dialog")
	if dlg and not SH.was_dlg then
		SH.bar = false
		SH.show("dialog")
	elseif not dlg and cur() == "dialog" then
		SH.back()
	end
	SH.was_dlg = dlg
	if cur() == "layouts" and not S.layouts_open then
		SH.back()
	end
	if S.primary ~= SH.was_primary and S.primary ~= nil then
		local e = E.doc.ents[S.primary]
		log:info("fp shell: selected " .. S.primary .. " (" ..
				tostring(e and e.type) .. ")")
		if on or SH.sheet then
			SH.show("props")
		end
	elseif S.primary == nil and SH.sheet == "props" then
		SH.close("nothing selected")
	elseif SH.sheet and not available(SH.sheet) then
		-- (View, Electrical's, gone with it)
		SH.close("no longer offered")
	end
	SH.was_primary = S.primary
	local tool = S.tool or false
	if on and SH.was_tool ~= nil and tool ~= SH.was_tool then
		-- ([FP_OUTLINE_SNAP] Trim's is its palette, Measure has neither)
		if tool == "paint" or tool == "facade" or tool == "trim" then
			SH.show("palette")
		elseif tool and tool ~= "select" and tool ~= "measure" then
			SH.show("props")
		end
	end
	SH.was_tool = tool
	-- The windows out of the fit, and a frame after they are first seen (the
	-- text size's scaling then done) at the touch size: what is set before
	-- the scaling is scaled too. Whether one was meant to be shown is kept
	-- (props with no tool is not)
	local wins = A.wins()
	wins.shell, wins.head, wins.chip = SH.win, SH.head, SH.chip
	local tops = {}
	for p, b in pairs(wins) do
		local w = panel.top(b)
		tops[p] = w
		local v = w:GetVar("FpTouch")
		if v == "" then
			w:SetVar("FpTouch", "0")
			w:SetVar("FollowsRoot", "1")
			w:SetVar("FpShown", b.visible and "1" or "0")
			w.visible = false
		elseif v == "0" then
			w:SetVar("FpTouch", "1")
			if not OWN[p] then
				touch_size(w, 0)
			end
		end
	end
	for w in pairs(SH.views) do
		local live = false
		for _, t in pairs(tops) do
			live = live or t == w
		end
		if not live then
			SH.views[w] = nil
		end
	end
	if SH.win:GetVar("FpTouch") ~= "1" then
		return
	end
	if SH.more_w and SH.more_w:GetVar("FpTouch") == "" then
		SH.more_w:SetVar("FpTouch", "0")
	elseif SH.more_w and SH.more_w:GetVar("FpTouch") == "0" then
		SH.more_w:SetVar("FpTouch", "1")
		touch_size(SH.more_w, 0)
	end
	-- (the bar's: none; viewing's the sheet's)
	local shown = not (on and SH.bar) and cur()
	for p, w in pairs(tops) do
		if p ~= shown and not OWN[p] and w.visible then
			w.visible = false
		end
	end
	-- Undo's count of the user's edits since editing began
	local n = on and E.doc.edit_count() or 0
	local undo = on and "Undo" .. (n > 0 and " (" .. n .. ")" or "") or ""
	if on and SH.acts[1].t.text ~= undo then
		SH.acts[1].t.text = undo
		SH.bar_undo:GetChild(0).text = undo
		SH.laid = nil
		log:info("fp shell: edits since editing began: " .. n)
	end
	-- [FP_TOUCH_MENU_LABEL] Cancel: Menu where a press opens the menu (laid
	-- out as wide as Cancel: nothing to lay out again)
	local esc = M.escape_pauses() and "Menu" or "Cancel"
	if on and SH.acts[#SH.acts].t.text ~= esc then
		SH.acts[#SH.acts].t.text = esc
	end
	-- (viewing's bar is as wide as the screen, whatever its height: a
	-- phone's address bar shown or hidden)
	-- ([FP_VIEW_BAR] Picks' label following the filter, shown with Select;
	-- the foot's Angle with another tool)
	local pk = SH.picks_label()
	-- (the bar's set by place_header, shorter where short of room)
	if SH.picks_said ~= pk then
		SH.picks_said = pk
		log:info("fp shell: " .. pk)
	end
	local fk = S.tool == "select" and pk or angle_label()
	if SH.acts[4].t.text ~= fk then
		SH.acts[4].t.text = fk
	end
	-- (the foot laid out for either: a tool taken lays nothing out again)
	local lk = table.concat(ui, " ") .. " " .. SH.win.width .. " " ..
			tostring(S.view == "walk") .. " " .. pk .. " " .. angle_label() ..
			(vw and " " .. magic.ui.root.height or "")
	if lk ~= SH.laid then
		SH.laid = lk
		place_shell()
		if moving and SH.placed.w then
			-- (a drag's step: the pane moved, made for its width once let go;
			-- on a wide screen its window at the new width meanwhile, its rows
			-- laid out again or clipped, not made again)
			local r = SH.pane_rect
			SH.placed.w:SetPosition(r[1], r[2])
			SH.placed.w.maxHeight = r[4]
			if not tall and SH.placed.width ~= r[3] then
				SH.placed.w:SetFixedWidth(r[3])
				SH.placed.width = r[3]
			end
		else
			SH.placed = {}
		end
		if not moving then
			log:info("fp shell: pixels: the world " .. px_rect(world) ..
					", the UI " .. px_rect(ui) .. ", the pane " ..
					px_rect(SH.pane_rect) .. ", the keyboard " ..
					math.floor(kb * magic.ui.scale) .. ", the touch size " ..
					math.floor(SH.TOUCH * magic.ui.scale) ..
					(on and SH.bar and ", the bar" or ""))
		end
	end
	if not SH.win.visible then
		SH.win.visible = true
	end
	local pr = SH.pane_rect
	local pw = shown and tops[shown]
	if pw and (pw:GetVar("FpTouch") ~= "1" or pw:GetVar("FpShown") ~= "1") then
		pw = nil
	elseif pw and SH.placed.w ~= pw then
		SH.placed.w, SH.placed.width = pw, pr[3]
		pw:SetAlignment(magic.HA_LEFT, magic.VA_TOP)
		pw:SetPosition(pr[1], pr[2])
		pw:SetFixedWidth(pr[3])
		pw.maxHeight = pr[4]
		pw.clipChildren = true
		-- Under the "..." menu, over the shell
		pw.priority = -1
	end
	if pw and not pw.visible then
		pw.visible = true
	end
	local view = pw and SH.views[pw]
	if view then
		fit_view(view, {pr[1], pr[2], SH.placed.width or pr[3], pr[4]}, tall, moving)
	end
	-- The header: its title and the view on lit (a drive's line as either
	-- changes)
	local t = SH.title_of(on and SH.pane or SH.sheet) or ""
	local hk = t .. "\0" .. tostring(S.view) .. "\0" .. ui[3] .. "\0" ..
			tostring(SH.back_to()) .. "\0" .. tostring(SH.bar) .. "\0" ..
			tostring(SH.corner_in_header()) .. "\0" .. undo .. "\0" ..
			S.mode .. "\0" .. pk .. "\0" .. tostring(S.tool == "select") .. "\0" ..
			(moving and "" or table.concat(ui, " "))
	if SH.title_set ~= hk then
		SH.title_set = hk
		place_header(t)
		-- (the view's and the mode's: the one shown, set here when not picked
		-- in it; "lit" the view, and the mode past Floor)
		local UU = require("buildat/extension/ui_utils")
		UU.dropdown_set(SH.bar_view, S.view)
		local lit_n = "none"
		for _, v in ipairs(VIEWS) do
			lit_n = v[2] == S.view and v[1] or lit_n
		end
		local names, mi = {lit_n}, 1
		for i, m in ipairs(E.MODES) do
			mi = m[2] == S.mode and i or mi
		end
		UU.dropdown_set(SH.bar_mode, S.mode)
		panel.dropdown_lit(SH.bar_mode, mi > 1 and mi or nil, "bar")
		if SH.bar and on or vw then
			if not vw then
				table.insert(names, 1, SH.bar_undo:GetChild(0).text)
			end
			names[#names + 1] = E.MODES[mi][1]
			lit_n = lit_n .. (mi > 1 and " " .. E.MODES[mi][1] or "")
			if SH.picks_b.visible then
				names[#names + 1] = SH.picks_b:GetChild(0).text
			end
		end
		local sc = magic.ui.scale
		local hl = string.format("fp shell: the header: \"%s\", %s, the empty " ..
				"part %d to %d at %d, lit %s", SH.shown_title,
				table.concat(names, " | "), (ui[1] + SH.gap[1]) * sc,
				(ui[1] + SH.gap[2]) * sc, (ui[2] + PAD + SH.TOUCH / 2) * sc, lit_n)
		if hl ~= SH.header_said and not moving then
			SH.header_said = hl
			log:info(hl)
		end
	end
	local e = ""
	if on and not pw then
		e = SH.pane == "props" and (S.tool and "Nothing to show" or
				"No tool: pick one in Tools") or ""
	end
	if SH.empty.text ~= e then
		SH.empty.text = e
	end
	-- "..." in the UI half at its right, under the header, on the screen
	local c = SH.more_w
	if c and c:GetVar("FpTouch") == "1" then
		local r = magic.ui.root
		local x = math.max(0, math.min(ui[1] + ui[3] - c.width - PAD,
				r.width - c.width))
		-- ([FP_VIEW_BAR] above viewing's bar at the foot)
		local y = ui[2] + PAD + SH.TOUCH
		y = math.max(0, y + c.height > r.height and ui[2] - c.height or y)
		if c.position.x ~= x or c.position.y ~= y then
			c:SetPosition(x, y)
		end
		if not c.visible then
			c.visible = true
			local sc = magic.ui.scale
			log:info(string.format("fp shell: the ... menu shown at %d %d %d %d " ..
					"(pixels)", x * sc, y * sc, c.width * sc, c.height * sc))
		end
	end
	if vw then
		view_tick(world, tops, pw, t)
		return
	end
	local s = status_text()
	if s ~= SH.status_said then
		SH.status_said = s
		SH.status.text = s
		log:info("fp shell: status: " .. s)
	end
end

-- [FP_TOUCH_MENU_THROUGH] A press with the "..." menu up (editor.lua's,
-- before the world's): the menu's, through its release; one off it closes
-- it. Whether the menu was up.
function SH.more_press()
	local c = SH.more_w
	if not c then
		return false
	end
	local p, sc = magic.input:GetMousePosition(), magic.ui.scale
	if not panel.over({c, SH.more_at}, p.x / sc, p.y / sc) then
		drop_more()
	end
	return true
end

-- A press on the header's empty part (UI units; the shell window's own, no
-- target there): the divider may be dragged
magic.SubscribeToEvent("UIMouseClick", function(_, data)
	local w, g = SH.win, SH.gap
	if not (SH.on() and w and w.visible and g) or SH.more_w then
		return
	end
	local p = w.screenPosition
	local x, y = data:GetInt("X") - p.x, data:GetInt("Y") - p.y
	if x > g[1] and x < g[2] and y >= 0 and y < 2 * PAD + SH.TOUCH then
		SH.drag, SH.divider_moved = true, nil
	end
end)

-- For a check ("event fp_touch_targets <what>"): each target shown, a
-- button, a field, a dropdown or a check box, its rect in pixels; and the
-- editor's windows up
magic.SubscribeToEvent("command_seq:fp_touch_targets", function(_, data)
	local sc, out = magic.ui.scale, {}
	local KINDS = {Button = true, LineEdit = true, DropDownList = true,
		CheckBox = true}
	local function walk(el, depth)
		for i = 0, el:GetNumChildren() - 1 do
			local c = el:GetChild(i)
			local t = c and c.visible and c:GetTypeName()
			if t and KINDS[t] then
				local p, label = c.screenPosition, ""
				local l = t == "LineEdit" and c or c:GetNumChildren() > 0 and
						c:GetChild(0)
				if l and (l:GetTypeName() == "Text" or t == "LineEdit") then
					label = tostring(l.text):gsub("[\n\"]", " "):sub(1, 24)
				elseif t == "Button" or t == "DropDownList" then
					-- (a button not led by its text by its name: a palette
					-- row, "palette <n>"; a dropdown's, "fp_mode")
					label = c:GetName()
				end
				out[#out + 1] = string.format("%s \"%s\" %d %d %d %d", t, label,
						p.x * sc, p.y * sc, c.width * sc, c.height * sc)
			elseif t == "ScrollBar" then
				-- (by its view's name: the palette's, "palette view")
				local p = c.screenPosition
				out[#out + 1] = string.format("ScrollBar \"%s\" %d %d %d %d",
						el:GetName(), p.x * sc, p.y * sc, c.width * sc, c.height * sc)
			elseif t and depth < 40 then
				walk(c, depth + 1)
			end
		end
	end
	walk(magic.ui.root, 0)
	local what = data:GetString("Param")
	log:info("fp shell: touch targets (" .. what .. "): " ..
			table.concat(out, "; "))
	local ws = A.wins()
	ws.more = SH.more_w
	local up, views = {}, {}
	local function count(el)
		local n = el:GetTypeName() == "ScrollView" and 1 or 0
		for i = 0, el:GetNumChildren() - 1 do
			n = n + count(el:GetChild(i))
		end
		return n
	end
	for _, p in ipairs({"tools", "palette", "props", "layouts", "dialog", "more"}) do
		local w = ws[p] and panel.top(ws[p])
		if w and w.visible then
			local q = w.screenPosition
			up[#up + 1] = string.format("%s %d %d %d %d", p, q.x * sc, q.y * sc,
					w.width * sc, w.height * sc)
			views[#views + 1] = p .. " " .. count(w)
		end
	end
	log:info("fp shell: the windows at " .. table.concat(up, ", ") .. " (" ..
			what .. ")")
	-- (the ScrollViews in each: [FP_PALETTE_TOUCH]'s one scroll)
	log:info("fp shell: the scroll views (" .. what .. "): " ..
			table.concat(views, ", "))
	local f = magic.ui.focusElement
	log:info("fp shell: the focus (" .. what .. "): " .. (f and f:GetTypeName() ..
			(f:GetTypeName() == "LineEdit" and " \"" .. f.text .. "\"" or "") or "none"))
end)
end
-- vim: set noet ts=4 sw=4:
