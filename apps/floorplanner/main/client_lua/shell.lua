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
--     alone where Back goes nowhere, 2D | 3D | Walk with the one on lit,
--     "..."), the pane, the touch bar's buttons (Undo, Redo, Delete, Angle,
--     Use and Sit in Walk, Cancel) and a status line. The panes are the editor's
--     windows: Tools (the toolbar less its views and Menu), Palette,
--     Properties, Layouts, Circuits (Electrical's, [FP_TOUCH_ELEC]) and a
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
--     alone (Undo, 2D | 3D | Walk, Electrical), the world the rest, and
--     back to the last dragged split. Undo carries the count of the
--     user's edits since editing began (init.lua's doc.edit_count).
--   - The edit line ([FP_TOUCH_EDIT], desktop too): each edit, undo and
--     redo of the user's named for EDIT_SECONDS with an Undo, at the
--     world's top left (the desktop's top middle, under the toolbar).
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
	layouts = "Layouts", circuits = "Circuits"}
local PANES = {"tools", "palette", "props", "layouts", "circuits", "dialog"}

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
	end
	return p ~= "circuits" or S.electrical
end

-- The world's and the UI half's rects ({x, y, w, h}, UI units), whether the
-- screen is tall, the keyboard's height taken. The bar: the header's row at
-- the foot of a tall screen, at the top of a wide one
function SH.layout()
	local r = magic.ui.root
	local rw, rh = r.width, r.height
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

-- Pane p shown: Layouts' and Circuits' windows are up only as their panes
local function set_pane(p)
	SH.pane, SH.placed = p, {}
	drop_more()
	S.layouts_open = p == "layouts"
	S.circuits_open = p == "circuits"
	A.refresh()
end

function SH.show(p)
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
-- Properties and Back) the Electrical view on or off
local function scroll_key(p)
	return p .. " " .. tostring(p == "props" and (S.primary or S.tool) or
			p == "dialog" and (S.picker or S.replace) or S.electrical)
end
-- (the pane -> {key, y} its view was last scrolled to, fit_view's)
SH.scrolled = {}

-- panel.window's for a pane's window ({pane = ...}): a view that scrolls
-- in it, whose body the window's builder fills; nil off the touch mode
-- (the shell sizes the view each frame, fit_view). Rebuilt showing the
-- same, it is scrolled to where the one before it was (a tap on a check
-- far down a run's panel left it at the top)
function SH.wrap(w, p)
	if not SH.on() then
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
	SH.views[w] = {view = view, pane = p, key = key,
		keep = was and was.key == key and was.y > 0 and was.y or nil}
	return body
end
panel.pane_wrap = SH.wrap

-- "...": the panes and the pause menu, under the header at the UI half's
-- right (tick)
function SH.more()
	if SH.more_w then
		drop_more()
		return
	end
	local e = {}
	for _, p in ipairs(PANES) do
		if available(p) then
			e[#e + 1] = {SH.title_of(p),
				function() SH.show(p) end}
		end
	end
	e[#e + 1] = {"Menu", function() A.open_pause() end}
	local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0)
	w.priority = 10
	w.opacity = 1
	require("buildat/extension/ui_utils").dim_behind(w, "... menu")
	-- Hidden until sized and placed (tick): it showed at the top left at the
	-- text size for a frame (the sweep of 2026-11-12)
	w.visible = false
	local names = {}
	for i, en in ipairs(e) do
		-- (named "menu <label>" as Kit's, for a drive)
		panel.button(w, en[1], function()
			drop_more()
			en[2]()
		end):SetName("menu " .. en[1])
		names[i] = en[1]
	end
	SH.more_w = w
	log:info("fp shell: the ... menu: " .. table.concat(names, ", "))
end

local function angle_label()
	return "Angle " .. (S.touch_angle and M.angle_text(S.angle) or "90 deg")
end

-- The shell's window: the UI half's background, header, foot and status
function SH.build()
	if SH.win then
		SH.win:Remove()
		SH.win = nil
	end
	drop_more()
	SH.placed = {}
	if not SH.on() then
		return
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
	SH.views_b = {}
	for _, v in ipairs({{"2d", "2D"}, {"3d", "3D"}, {"walk", "Walk"}}) do
		local b = panel.button(w, v[2], function() M.pick_view(v[1]) end)
		b:SetName("shell view " .. v[1])
		SH.views_b[#SH.views_b + 1] = {v = v[1], b = b, t = b:GetChild(0)}
	end
	SH.header_said, SH.title_set = nil, nil
	SH.more_b = panel.button(w, "...", SH.more)
	SH.more_b:SetName("shell more")
	-- The bar's own: Undo first, Electrical after the views
	SH.bar_undo = panel.button(w, "Undo", function() E.doc.undo() end)
	SH.bar_undo:SetName("shell bar undo")
	SH.bar_elec = panel.button(w, "Electrical", function() E.elec_toggle() end)
	SH.bar_elec:SetName("shell bar electrical")
	SH.empty = panel.label(w, "")
	-- The foot: the touch bar's (editor.lua's build_toolbar off the shell)
	SH.acts = {}
	for _, a in ipairs({
			{"undo", "Undo", function() E.doc.undo() end},
			{"redo", "Redo", function() E.doc.redo() end},
			{"delete", "Delete", function() A.delete_selected() end},
			{"angle", angle_label(), function()
				S.touch_angle = not S.touch_angle
			end},
			{"use", "Use", function() M.use() end},
			{"sit", "Sit", function() M.sit() end},
			{"cancel", "Cancel", function() M.escape() end}}) do
		local b = panel.button(w, a[2], a[3])
		b:SetName("shell " .. a[1])
		SH.acts[#SH.acts + 1] = {b = b, t = b:GetChild(0),
			use = a[1] == "use" or a[1] == "sit"}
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
	-- (the bar: the header alone)
	SH.status.visible, SH.empty.visible = not SH.bar, not SH.bar
	-- The buttons in rows as they fit (each its label's width, at least the
	-- touch size), each row stretched across; Use and Sit in Walk only
	local room, rows = u[3] - 2 * PAD, {{used = -4}}
	for _, a in ipairs(SH.acts) do
		local b = a.b
		local bw, r = math.max(T, a.t.width + 16), rows[#rows]
		b.visible = not SH.bar and (not a.use or S.view == "walk")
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
-- 2D | 3D | Walk and "..." at the right
-- simplified: a header under about 340 UI px across (the corner button
-- not counted; the back button and the grip keep a touch size) has the view buttons
-- narrower than the touch size, not in a second row (Kit's)
-- [FP_TOUCH_EDIT] The corner button's room at its right end, where the
-- header reaches the screen's top right. The bar: Undo, the views and
-- Electrical from the left, the rest of the row its empty part
local function place_header(t)
	local u, T = SH.ui, SH.TOUCH
	local right = u[3] - PAD - (SH.corner_in_header() and SH.corner_w() + 4 or 0)
	local x = right - T
	SH.more_b:SetFixedSize(T, T)
	SH.more_b:SetPosition(x, PAD)
	local bar = SH.bar
	SH.more_b.visible, SH.bar_undo.visible, SH.bar_elec.visible = not bar, bar,
			bar
	if bar then
		SH.back_b.visible, SH.label.visible = false, false
		SH.shown_title = ""
		-- (narrowed as the views are, to leave the grip a touch target)
		local bs, ws, need = {SH.bar_undo, SH.views_b[1].b, SH.views_b[2].b,
			SH.views_b[3].b, SH.bar_elec}, {}, 0
		for i, b in ipairs(bs) do
			ws[i] = math.max(T, b:GetChild(0).width + 16)
			need = need + ws[i] + 4
		end
		local k = math.min(1, (right - 2 * PAD - T) / need)
		x = PAD
		for i, b in ipairs(bs) do
			local bw = math.floor(ws[i] * k)
			b:SetFixedSize(bw, T)
			b:SetPosition(x, PAD)
			x = x + bw + 4
		end
		SH.gap = {x - 4, right}
		return
	end
	local vw, need = {}, 0
	for i, e in ipairs(SH.views_b) do
		vw[i] = math.max(T, e.t.width + 16)
		need = need + vw[i] + 4
	end
	-- (the back button's room and the grip's, [FP_TOUCH_EDIT])
	local room = x - 2 * PAD - 2 * T - 8
	local k = need > room and room / need or 1
	for i = #SH.views_b, 1, -1 do
		local bw = math.floor(vw[i] * k)
		x = x - 4 - bw
		SH.views_b[i].b:SetFixedSize(bw, T)
		SH.views_b[i].b:SetPosition(x, PAD)
	end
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
	-- (Electrical's View panel is in the palette's place, so its name)
	return p == "palette" and S.electrical and "View" or TITLES[p]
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
	return SH.on() and u ~= nil and u[2] == 0 and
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
	-- What the view shows is what editing opens on
	local p = A.wins().props
	local shown = p and panel.top(p).visible and not panel.folded("props")
	SH.want = S.primary and (shown and "props" or "bar") or "split"
	SH.want_until = buildat.get_time_us() + 5000000
	log:info("fp shell: the corner: to editing, " .. SH.want)
	d.set_editing(true)
end
-- Each frame: shown on a touchscreen whenever the plan's mode can change,
-- at the top right
local function corner_tick()
	local d = E.doc
	local up = S.touch and d ~= nil and not S.suspended and not S.paused and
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

-- [FP_TOUCH_EDIT] **The edit line**: the last edit's text and Undo, for
-- EDIT_SECONDS (stage 2's notices to take it over)
local EDIT_SECONDS = 6
function SH.edit_line(text, can_undo)
	if SH.line_w then
		SH.line_w:Remove()
	end
	local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0, true)
	w:SetName("fp: edit line")
	w:SetVar("FollowsRoot", "1")
	w.priority = 40
	w.visible = false
	-- (a click on it is what is under it's, but on its Undo)
	w.enabled = false
	SH.line_t = panel.label(w, text)
	SH.line_t.verticalAlignment = magic.VA_CENTER
	SH.line_b = can_undo and panel.button(w, "Undo", function()
		E.doc.undo()
	end) or nil
	if SH.line_b then
		SH.line_b:SetName("edit line undo")
	end
	SH.line_w, SH.line_text = w, text
	SH.line_until = buildat.get_time_us() + EDIT_SECONDS * 1000000
	SH.line_at = nil
	log:info("fp edit line: " .. text)
end
local function line_tick()
	local w = SH.line_w
	if not w then
		return
	end
	if buildat.get_time_us() > SH.line_until or not E.doc or S.suspended or
			not E.doc.can("edit") then
		w:Remove()
		SH.line_w = nil
		return
	end
	-- The world's top left, the corner's room kept; the desktop's bottom
	-- middle, over the hint lines (four at most, editor.lua's hud) as the
	-- tutorial's window is, under no panel, left of that window when it is
	-- shown (tutorial.lua: at the lower right, 4 px in)
	local r, x, y, most = SH.world, nil, nil, nil
	if r then
		local cw = r[2] == 0 and r[1] + r[3] >= magic.ui.root.width and
				SH.corner and SH.corner.visible and SH.corner_w() + 4 or 0
		x, y, most = r[1] + PAD, r[2] + PAD, r[3] - 2 * PAD - cw
	else
		local tw = E.doc.tutorial and E.doc.tutorial.window()
		local right = magic.ui.root.width - (tw and tw.visible and
				tw.width + 12 or 0)
		most = right - 16 - (SH.corner and SH.corner.visible and
				SH.corner_w() + 8 or 0)
		x, y = math.floor((right - math.min(most, w.width)) / 2),
				magic.ui.root.height - 12 - 4 * 20 - 8 - w.height
	end
	local at = x .. " " .. y .. " " .. most
	if SH.line_at == at and w.visible then
		return
	end
	-- (a touchscreen's Undo at the touch size, once the text size's scaling
	-- is done: tick)
	if S.touch and SH.line_b and not SH.line_at then
		SH.line_b.minHeight, SH.line_b.minWidth = SH.TOUCH, SH.TOUCH + 24
	end
	SH.line_at = at
	-- (cut to fit: the room the borders and Undo leave; the window then
	-- shrunk to its layout's least, which a layout never does itself)
	local t, n = SH.line_text, #SH.line_text
	local room = most - 12 - (SH.line_b and SH.line_b.minWidth + 4 or 0)
	SH.line_t.text = t
	while SH.line_t.minWidth > room and n > 8 do
		n = n - 4
		SH.line_t.text = t:sub(1, n) .. ".."
	end
	w.width = 1
	w:SetPosition(x, y)
	w.visible = true
end

-- Whether a point (UI units) is on the corner button or the edit line's
-- Undo, which are over the world
function SH.over(x, y)
	return panel.over({SH.corner, SH.line_w and SH.line_b}, x, y)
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

local function px_rect(r)
	local sc = magic.ui.scale
	return string.format("%d %d %d %d", r[1] * sc, r[2] * sc, r[3] * sc, r[4] * sc)
end

-- A pane's view in the pane: as tall as its body, at most to the pane's
-- foot and, with a wide screen's keyboard up, to above it; its body the
-- view's width. The field typed in scrolled into it once (Kit's fit_view);
-- a rebuilt one's scroll put back, and where it is kept (SH.wrap)
local function fit_view(rec, pr, tall)
	local view = rec.view
	local body = view.contentElement
	local f = magic.ui.focusElement
	local typing = f ~= nil and f:GetTypeName() == "LineEdit"
	local kb = typing and buildat.keyboard_height() or 0
	local vy = view.screenPosition.y
	local room = pr[2] + pr[4] - vy - 8
	if kb > 0 and not tall then
		room = math.min(room, magic.ui.root.height - kb - vy - 4)
	end
	local bh = body.height + 4
	local h = math.max(SH.TOUCH, math.min(bh, room))
	local more = h < bh
	local vw = pr[3] - 12
	local bw = vw - 4 - (more and view.verticalScrollBar.width + 4 or 0)
	local key = h .. " " .. vw .. " " .. bw .. " " .. tostring(more)
	if rec.fitted ~= key then
		rec.fitted = key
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
	return SH.on() and SH.placed.w and SH.views[SH.placed.w]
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
magic.SubscribeToEvent("TouchBegin", function(_, d)
	local rec = S.touch and pane_view()
	local x, y = touch_xy(d)
	release()
	if not rec or not panel.over({rec.view}, x, y) then
		return
	end
	local f = field_at(rec.view.contentElement, x, y, 0)
	if f and not f:HasFocus() then
		held = {id = d:GetInt("TouchID"), f = f, view = rec.view, x = x, y = y,
			vy = rec.view.viewPosition.y, sel = f.textSelectable}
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
	if h.moved then
		local v = h.view
		local top = math.max(0, v.contentElement.height + 4 - v.height)
		v.viewPosition = magic.IntVector2(0, math.max(0, math.min(top,
				math.floor(h.vy - (y - h.y) + 0.5))))
	end
end)
magic.SubscribeToEvent("TouchEnd", function(_, d)
	local h = holding(d)
	if not h then
		return
	end
	release()
	if not h.moved then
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

-- Each frame, after the text size's scaling (editor.lua's M.update)
function SH.tick()
	field_tick()
	local on = SH.on()
	-- Editing begun by the corner button: on what was being looked at
	if on and SH.want then
		if SH.want == "bar" then
			SH.bar = true
		elseif SH.want == "props" then
			SH.bar = false
			SH.show("props")
		end
		SH.want = nil
	elseif SH.want and (E.doc and E.doc.can("edit") or
			buildat.get_time_us() > SH.want_until) then
		-- (not taken: editing on the desktop's layout, or refused)
		SH.want = nil
	end
	local world, ui, tall, kb = SH.layout()
	SH.tall = tall
	local key = tostring(on) .. " " .. SH.mode() .. " " .. tostring(tall)
	if key ~= SH.key then
		local was = SH.key
		SH.key = key
		SH.ui, SH.laid = ui, nil
		-- The panels unfolded meanwhile ([FP_TOUCH] 2's), each its pane
		panel.no_folds = on
		SH.build()
		E.world_rect = on and world_px(world) or nil
		if on or (was and was:sub(1, 4) == "true") then
			log:info("fp shell " .. (on and "on, " .. SH.mode() ..
					(tall and ", tall" or ", wide") or "off"))
			A.refresh()
		end
	end
	-- [FP_TOUCH_EDIT] The world resized by the divider or the bar: the plan
	-- keeps its scale and stays where it was on the screen (its drawings
	-- are made for a scale, and a drag's step made them again)
	local wr, o = on and world_px(world) or nil, E.world_rect
	local root = magic.ui.root.width .. " " .. magic.ui.root.height
	if wr and o and S.view == "2d" and kb == 0 and SH.kb_was == 0 and
			SH.root_was == root and table.concat(wr, " ") ~= table.concat(o, " ") then
		local k = S.span / o[4]
		S.span = k * wr[4]
		S.cx = S.cx + (wr[1] + wr[3] / 2 - o[1] - o[3] / 2) * k
		S.cz = S.cz - (wr[2] + wr[4] / 2 - o[2] - o[4] / 2) * k
	end
	SH.kb_was, SH.root_was = kb, root
	SH.world = on and world or nil
	E.world_rect = wr
	A.apply_viewport()
	corner_tick()
	line_tick()
	if not on or not SH.win then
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
	local dlg = available("dialog")
	if dlg and not SH.was_dlg then
		SH.bar = false
		SH.show("dialog")
	elseif not dlg and SH.pane == "dialog" then
		SH.back()
	end
	SH.was_dlg = dlg
	if SH.pane == "layouts" and not S.layouts_open or
			SH.pane == "circuits" and not S.circuits_open then
		SH.back()
	end
	if S.primary ~= SH.was_primary and S.primary ~= nil then
		local e = E.doc.ents[S.primary]
		log:info("fp shell: selected " .. S.primary .. " (" ..
				tostring(e and e.type) .. ")")
		SH.show("props")
	end
	SH.was_primary = S.primary
	local tool = S.tool or false
	if SH.was_tool ~= nil and tool ~= SH.was_tool then
		if tool == "paint" then
			SH.show("palette")
		elseif tool and tool ~= "select" then
			SH.show("props")
		end
	end
	SH.was_tool = tool
	-- The windows out of the fit, and a frame after they are first seen (the
	-- text size's scaling then done) at the touch size: what is set before
	-- the scaling is scaled too. Whether one was meant to be shown is kept
	-- (props with no tool is not)
	local wins = A.wins()
	wins.shell = SH.win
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
			if p ~= "shell" then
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
	-- (the bar's: none)
	for p, w in pairs(tops) do
		if (p ~= SH.pane or SH.bar) and p ~= "shell" and w.visible then
			w.visible = false
		end
	end
	-- Undo's count of the user's edits since editing began
	local n = E.doc.edit_count()
	local undo = "Undo" .. (n > 0 and " (" .. n .. ")" or "")
	if SH.acts[1].t.text ~= undo then
		SH.acts[1].t.text = undo
		SH.bar_undo:GetChild(0).text = undo
		SH.laid = nil
		log:info("fp shell: edits since editing began: " .. n)
	end
	local lk = table.concat(ui, " ") .. " " .. SH.win.width .. " " ..
			tostring(S.view == "walk") .. " " .. angle_label()
	if lk ~= SH.laid then
		SH.laid = lk
		SH.acts[4].t.text = angle_label()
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
					(SH.bar and ", the bar" or ""))
		end
	end
	if not SH.win.visible then
		SH.win.visible = true
	end
	local pr = SH.pane_rect
	local pw = not SH.bar and tops[SH.pane]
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
		fit_view(view, {pr[1], pr[2], SH.placed.width or pr[3], pr[4]}, tall)
	end
	-- The header: its title and the view on lit (a drive's line as either
	-- changes)
	local t = SH.title_of(SH.pane) or ""
	local hk = t .. "\0" .. tostring(S.view) .. "\0" .. ui[3] .. "\0" ..
			tostring(SH.back_to()) .. "\0" .. tostring(SH.bar) .. "\0" ..
			tostring(SH.corner_in_header()) .. "\0" .. undo .. "\0" ..
			tostring(S.electrical) .. "\0" .. (moving and "" or table.concat(ui, " "))
	if SH.title_set ~= hk then
		SH.title_set = hk
		place_header(t)
		local names, lit_n = {}, "none"
		local LIT, WHITE = magic.Color(1.0, 0.85, 0.3), magic.Color(1, 1, 1)
		for _, e in ipairs(SH.views_b) do
			local lit = S.view == e.v
			e.t:SetColor(lit and LIT or WHITE)
			names[#names + 1] = e.t.text
			lit_n = lit and e.t.text or lit_n
		end
		SH.bar_elec:GetChild(0):SetColor(S.electrical and LIT or WHITE)
		if SH.bar then
			table.insert(names, 1, SH.bar_undo:GetChild(0).text)
			names[#names + 1] = "Electrical"
			lit_n = lit_n .. (S.electrical and " Electrical" or "")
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
	if not pw then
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
		local y = math.max(0, math.min(ui[2] + PAD + SH.TOUCH, r.height - c.height))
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
	local s = status_text()
	if s ~= SH.status_said then
		SH.status_said = s
		SH.status.text = s
		log:info("fp shell: status: " .. s)
	end
end

-- A press on the header's empty part (UI units; the shell window's own, no
-- target there): the divider may be dragged. One off the "..." menu closes
-- it
magic.SubscribeToEvent("MouseButtonDown", function()
	local c = SH.more_w
	if not c then
		return
	end
	local p, sc = magic.input:GetMousePosition(), magic.ui.scale
	if not panel.over({c, SH.more_b}, p.x / sc, p.y / sc) then
		drop_more()
	end
end)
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
				end
				out[#out + 1] = string.format("%s \"%s\" %d %d %d %d", t, label,
						p.x * sc, p.y * sc, c.width * sc, c.height * sc)
			elseif t and t ~= "ScrollBar" and depth < 40 then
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
	local up = {}
	for _, p in ipairs({"tools", "palette", "props", "layouts", "circuits", "dialog",
			"more"}) do
		local w = ws[p] and panel.top(ws[p])
		if w and w.visible then
			local q = w.screenPosition
			up[#up + 1] = string.format("%s %d %d %d %d", p, q.x * sc, q.y * sc,
					w.width * sc, w.height * sc)
		end
	end
	log:info("fp shell: the windows at " .. table.concat(up, ", ") .. " (" ..
			what .. ")")
	local f = magic.ui.focusElement
	log:info("fp shell: the focus (" .. what .. "): " .. (f and f:GetTypeName() ..
			(f:GetTypeName() == "LineEdit" and " \"" .. f.text .. "\"" or "") or "none"))
end)
end
-- vim: set noet ts=4 sw=4:
