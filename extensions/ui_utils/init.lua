-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2014 Perttu Ahola <celeron55@gmail.com>
local log = buildat.Logger("ui_utils")
local magic = require("buildat/core/urho3d")
-- The engine's constants come from magic in the sandbox
local FM_NOTFOCUSABLE, HA_CENTER, HA_LEFT, HA_RIGHT, KEY_DOWN,
		KEY_ESCAPE, KEY_KP_ENTER, KEY_LEFT, KEY_RETURN, KEY_RETURN2,
		KEY_RIGHT, KEY_UP, LM_VERTICAL, VA_CENTER, VA_TOP =
	magic.FM_NOTFOCUSABLE, magic.HA_CENTER, magic.HA_LEFT, magic.HA_RIGHT,
	magic.KEY_DOWN, magic.KEY_ESCAPE, magic.KEY_KP_ENTER, magic.KEY_LEFT,
	magic.KEY_RETURN, magic.KEY_RETURN2, magic.KEY_RIGHT, magic.KEY_UP,
	magic.LM_VERTICAL, magic.VA_CENTER, magic.VA_TOP
local dump = buildat.dump
local uistack = require("buildat/core/uistack")
-- res/style.xml is all of buildat's UI's style, its atlas res/style.png
-- drawn by util/style_atlas.py
local M = {safe = {}}

-- **The menus' colours** ([MENU_BRAND], c_quiet, src/interface/web_brand.h):
-- what a menu colours by hand rather than through res/style.xml. Numbers,
-- not Colors -- a sandbox's property takes only its own -- and through a
-- function, as the sandbox's view of a table unpacks as empty:
-- magic.Color(ui_utils.rgb("error")). text, dim and focus are the style's.
local colors = {
	text = {0.867, 0.867, 0.867},  -- #ddd
	dim = {0.6, 0.6, 0.6},         -- #999
	warn = {1, 0.8, 0.4},
	error = {1, 0.36, 0.36},       -- #ff5c5c
	focus = {0.149, 0.851, 1},     -- #26d9ff
	main = {1, 0.62, 0.122},       -- #ff9e1f, the main button
	background = {0.106, 0.106, 0.133}, -- #1b1b22, the web page's
}
-- db_text(db): a sound volume as it is shown, "-6 dB (66%)" ([VOLUME_PERCENT]);
-- -33 and under is "off". The percent is loudness, 2^(dB/10): -10 dB is
-- half as loud, which is what a reader without audio terms takes 50% for.
function M.safe.db_text(db)
	if db <= -33 then
		return "off"
	end
	return string.format("%d dB (%d%%)", math.floor(db + 0.5),
			math.floor(100 * 2 ^ (db / 10) + 0.5))
end
assert(M.safe.db_text(0) == "0 dB (100%)" and M.safe.db_text(-6) == "-6 dB (66%)"
		and M.safe.db_text(-3) == "-3 dB (81%)" and M.safe.db_text(-33) == "off")
-- format_bytes(n): how big it is, the way the menus say it -- "512 B",
-- "4.2 KB", "35 MB", "1.6 GB", 1024 a step, one decimal under ten. A menu
-- that says nothing about size cannot tell a moment's copy from a minute's.
function M.safe.format_bytes(n)
	n = math.floor(tonumber(n) or 0)
	local units, i = {"B", "KB", "MB", "GB"}, 1
	while n >= 1024 and i < #units do
		n, i = n / 1024, i + 1
	end
	if i == 1 then
		return n .. " B"
	end
	return n < 10 and string.format("%.1f %s", n, units[i]) or
			math.floor(n + 0.5) .. " " .. units[i]
end
assert(M.safe.format_bytes(512) == "512 B" and M.safe.format_bytes(4300) == "4.2 KB"
		and M.safe.format_bytes(36700160) == "35 MB"
		and M.safe.format_bytes(1717986918) == "1.6 GB")

function M.safe.rgb(name)
	return unpack(colors[name])
end

-- API naming:
-- show_*_notification()
-- show_*_dialog()
-- show_*_window() (?)
-- vertical_menu() / bind_button_menu()

-- **Every page by the keyboard** ([MENU_KEYS], user 2026-10-02). The
-- arrows, Tab and Shift+Tab go through a page's buttons and fields, Enter
-- or Space presses the button with the focus (both Tab and the press are
-- Urho3D's own once a button takes the focus). **No letters**
-- ([NO_LETTER_KEYS], user 2026-10-07): "[B]utton" was hard to read and
-- went unused beside the arrows and Tab.

-- Whether an element is still there, and whether it is shown: a removed
-- one raises ([UI_UAF]'s guard), which is the answer to the first
local function gone(e)
	return not pcall(function() return e.visible end)
end

-- **A page's window is known by a name of its own**: a window removed and
-- another made in the same frame can sit at the same address, and the old
-- wrapper then reads the new one (the guard's own simplified: note) -- the
-- plan picker's page went on to walk the editor's toolbar. A window with
-- a name keeps it and is known by that.
local page_serial = 0
local function page_name(win)
	local ok, name = pcall(function() return win:GetName() end)
	if not ok then
		return nil
	end
	if name == "" then
		page_serial = page_serial + 1
		name = "keyboard_page_" .. page_serial
		win:SetName(name)
	end
	return name
end
local function shown(e)
	local ok, v = pcall(function() return e.visible end)
	return ok and v == true
end

-- **A view that scrolls**, read the same way whichever kind it is: a
-- ScrollView (the Server window's page) or a list_view's viewport. y in
-- its content, top the content's y at the view's top edge.
local list_views, list_view_serial = {}, 0
local function scroller(e, t)
	if t == "ScrollView" or t == "ListView" then
		-- None set reads as an error in the sandbox
		local ok, content = pcall(function() return e.contentElement end)
		return ok and content and {content = content,
			top = function() return e.viewPosition.y end,
			height = function() return e.scrollPanel.height end,
			set_top = function(y)
				y = math.max(0, math.min(y,
						content.height - e.scrollPanel.height))
				e.viewPosition = magic.IntVector2(e.viewPosition.x, y)
			end}
	end
	local view = t == "UIElement" and list_views[e:GetName()]
	return view and {content = view.list, view = view,
		top = function() return 0 - view.list.position.y end,
		height = function() return view.viewport.height end,
		set_top = function(y) view:scroll(y + view.list.position.y) end}
end
local function y_in(sc, e)
	return e.screenPosition.y - sc.content.screenPosition.y
end
local function in_view(sc, e)
	local y, top = y_in(sc, e), sc.top()
	return y >= top and y + e.height <= top + sc.height()
end
-- Scrolls just enough that e is in view, its top if it is taller; a
-- multi-line field's caret, not the whole of it ([HEARTH_PAGE_SCROLL]:
-- one grows with its text)
local function show_in(sc, e)
	e = e:GetCaret() or e
	local y, top, h = y_in(sc, e), sc.top(), sc.height()
	if y + e.height > top + h then
		sc.set_top(math.min(y, y + e.height - h))
	elseif y < top then
		sc.set_top(y)
	end
end

-- **Page Up and Page Down in what is read** ([SCROLL_PAGE_KEYS]): -1, 1
-- or nil for the key, and the step for a view `shown` high in lines (or
-- pixels) `line` high: the lines shown less two, one at four or fewer, so
-- that no line is missed on presses one after another. A multi-line
-- LineEdit's own rule ([HEARTH_PAGE_KEYS], LineEdit.cpp).
-- Hearth's thread, the Server window's pages, the chat console's log
-- (keyboard_page), the launch console's API text, luanti_client's chat
-- and its forms' scroll containers.
function M.safe.page_dir(key)
	return key == magic.KEY_PAGEUP and -1 or key == magic.KEY_PAGEDOWN and 1 or nil
end
function M.safe.page_step(shown, line)
	line = math.max(1, line or 1)
	local rows = math.floor(shown / line)
	return math.max(rows - (rows > 4 and 2 or 1), 1) * line
end
assert(M.safe.page_step(8) == 6 and M.safe.page_step(4) == 3 and
		M.safe.page_step(1) == 1 and M.safe.page_step(0) == 1 and
		M.safe.page_step(400, 20) == 360 and M.safe.page_step(410, 20) == 360)
-- A UI text line, for the pixel views
-- simplified: the style's 14-point font's row; a view's own font is the
-- upgrade where one draws larger text
local LINE = 20

-- The page's buttons and fields, in the order they are drawn. scs, when
-- given, gets the view each one scrolls in (scs[i] for out[i]; the same
-- table for one view in one walk), none for those outside any.
local function page_items(e, out, scs, sc)
	if not e.visible then
		return out
	end
	local t = e:GetTypeName()
	-- A scroll bar's arrows are the wheel's and the mouse's
	if t == "ScrollBar" then
		return out
	end
	if scs then
		sc = scroller(e, t) or sc
	end
	if ((t == "Button" or t == "DropDownList") and e.enabled) or
			t == "LineEdit" then
		out[#out + 1] = e
		if scs then
			scs[#out] = sc
		end
		if t ~= "LineEdit" then
			-- A dropdown's or a checkbox's insides are the button's
			return out
		end
	end
	-- A child of the client's own reads nil ([TRUST_CODE]: the code in a
	-- Starport field)
	for i = 0, e:GetNumChildren() - 1 do
		local c = e:GetChild(i)
		if c then
			page_items(c, out, scs, sc)
		end
	end
	return out
end

local function button_text(b)
	for i = 0, b:GetNumChildren() - 1 do
		-- nil for the client's own hidden UI
		local c = b:GetChild(i)
		if c and c:GetTypeName() == "Text" then
			return c
		end
		local d = c and button_text(c)
		if d then
			return d
		end
	end
	return nil
end

-- **The selected item is the one with the focus** ([ONE_FOCUS]): one
-- thing on a screen is selected, a field or a button, and Enter is its --
-- a focused button presses itself on Enter or Space (Urho3D's
-- Button::OnKey), a field finishes its line. A selection of the menu's own
-- beside the focus had Enter in a field press a button: on the web a
-- LineEdit drops its focus on Enter before a script hears the key (the
-- screen keyboard, LineEdit.cpp), and the menu then pressed its own.
-- Button.selected draws the focus, with pressedOffset; native hover would
-- draw a second item, so hoverOffset moves onto pressedOffset, and hover
-- moves the focus instead, unless a field is being typed in.
-- PageUp and PageDown move this many items ([MENU_FAST_SCROLL]) at
-- most: the user's page_size ([LIST_PAGE_SIZE]), 10 by default
local function page_size()
	return buildat.get_preference("page_size") or 10
end

-- **A page is no more than is in sight** ([LIST_PAGE_SIZE], user
-- 2026-10-29): the items (rows of `columns`) a Page key moves in the
-- menu on root, page_size at most, and at most as many as the view the
-- focus scrolls in (else the first item's) shows whole, so that every
-- item passed is seen. Outside a view that scrolls, page_size. Also how
-- many were in sight, for the log. Walked down from root: the sandbox
-- hands out no parents.
local function page_jump(root, columns)
	local n = page_size()
	local out, scs = {}, {}
	page_items(root, out, scs)
	local at = 1
	for i, e in ipairs(out) do
		if e:HasFocus() then
			at = i
		end
	end
	local sc = scs[at]
	if not sc then
		return n, nil
	end
	local seen = 0
	for i, e in ipairs(out) do
		if scs[i] == sc and in_view(sc, e) then
			seen = seen + 1
		end
	end
	return math.min(n, math.max(1, math.floor(seen / columns))), seen
end

-- A dropdown's popup was up at the last Update (M.safe.dropdown)
local drop_open = false
-- One closed its popup on this frame's Escape
local escape_taken = false

-- How many rows one wheel click moves in a menu of n items in rows of
-- columns: a list of any length is crossed in 10 to 20 clicks
local function wheel_step(n, columns)
	return math.max(1, math.ceil(math.ceil(n / columns) / 20))
end
assert(wheel_step(15, 1) == 1 and wheel_step(20, 1) == 1 and
		wheel_step(21, 1) == 2 and wheel_step(60, 1) == 3 and
		wheel_step(300, 1) == 15 and wheel_step(84, 4) == 2,
		"wheel_step")

local function button_menu_nav(root, options)
	local items = {}
	-- The focused item's index, 0 for none: read from the focus
	local selected = 0
	-- **A selection the mouse made goes when the mouse leaves its button**
	-- (user, 2026-10-06): a highlight is what a click would press, and a
	-- click just beside a button presses nothing. One the keys or the
	-- wheel made stays wherever the mouse goes. anchor is the item the
	-- mouse left, which the next arrow brings back rather than the first.
	local by_mouse = false
	local anchor = 0
	local on_other_key = nil
	local on_change = nil

	local function typing()
		local focus = magic.ui.focusElement
		return focus ~= nil and focus:GetTypeName() == "LineEdit"
	end

	local function apply()
		for i, item in ipairs(items) do
			item.button.selected = (i == selected)
			if on_change then
				on_change(item.button, i == selected, i, by_mouse)
			end
		end
	end

	-- The drawing follows the focus, wherever it moved it from: a click,
	-- Tab, a field taking it
	local function sync()
		-- Most frames nothing moved: the selected one still has the focus,
		-- and only one element has it ([FRAME_WORK]: every item's was
		-- asked, ~5-10 us an item a frame)
		local cur = items[selected]
		if cur and not gone(cur.button) and cur.button:HasFocus() then
			return
		end
		if selected == 0 and magic.ui.focusElement == nil then
			return
		end
		local at = 0
		for i, item in ipairs(items) do
			if not gone(item.button) and item.button:HasFocus() then
				at = i
			end
		end
		if at ~= selected then
			selected = at
			apply()
		end
	end

	local function select_i(i)
		local n = #items
		if n == 0 then
			return
		end
		if i < 1 then
			i = n
		elseif i > n then
			i = 1
		end
		items[i].button:SetFocus(true)
		sync()
	end

	-- **After the wheel a hover is the mouse's only once it moves**
	-- ([SETTINGS_KEYS_PAGE]): a list the wheel scrolls passes its rows
	-- under a still mouse, and that walked the selection
	local wheeled_at = nil
	local function mouse_moved()
		if not wheeled_at then
			return true
		end
		local p = magic.input:GetMousePosition()
		if p.x == wheeled_at.x and p.y == wheeled_at.y then
			return false
		end
		wheeled_at = nil
		return true
	end

	local nav = {}

	function nav:add(button, action)
		if button == nil or action == nil then
			error("button_menu: add() needs a button and an action")
		end
		local i = #items + 1
		items[i] = {button = button, action = action}
		-- A slider is an item too, with no press to draw (a Button's
		-- offsets are not its)
		if button:GetTypeName() ~= "Slider" then
			local hover = button.hoverOffset
			button.pressedOffset = magic.IntVector2(hover.x, hover.y)
			button.hoverOffset = magic.IntVector2(0, 0)
		end
		button:SetFocusMode(magic.FM_FOCUSABLE)
		magic.SubscribeToEvent(button, "Released",
		function(self, event_type, event_data)
			action()
		end)
		magic.SubscribeToEvent(button, "HoverBegin",
		function(self, event_type, event_data)
			if not typing() and mouse_moved() then
				-- Before the selection: on_change is told it is a hover's
				by_mouse = true
				select_i(i)
			end
		end)
		magic.SubscribeToEvent(button, "HoverEnd",
		function(self, event_type, event_data)
			-- Not under a screen pushed over this one: the focus is that
			-- screen's (a click that opened it ends the hover too)
			if not by_mouse or gone(root) or not root.visible or
					not mouse_moved() then
				return
			end
			sync()
			if selected == i then
				anchor = i
				root:SetFocus(true)
				sync()
			end
		end)
		apply()
		return button
	end

	function nav:on_key(fn)
		on_other_key = fn
		return self
	end

	-- The item that is the way back, by its label: "< back", "Back",
	-- "Cancel", "< back to the launcher" and the like -- what Escape
	-- presses, and a tap beside the screen ([TAP_BACK]). nil for a screen
	-- with none. ([UI_MODAL_DIM] "Keep": world_menu's delete question's
	-- cancel, a tap beside it eaten before)
	function nav:back_item()
		for _, item in ipairs(items) do
			local text = item.button:GetChild("ButtonText")
			local label = text and text.text or ""
			label = label:lower()
			if label:sub(1, 1) == "<" or label == "back" or label == "cancel" or
					label == "ok" or label == "close" or label == "keep" then
				return item
			end
		end
		return nil
	end

	-- What being the selected item looks like, for a menu whose buttons draw
	-- more than their own style: an icon menu dims what is not selected. The
	-- callback gets (button, selected, index, by_mouse) for every item
	-- whenever the selection moves; by_mouse is a hover's, which scrolls no
	-- view ([HOVER_NO_SCROLL]: a row half in view scrolled, and the next
	-- row came under the mouse).
	function nav:on_change(fn)
		on_change = fn
		apply()
		return self
	end

	-- A grid rather than a row or a column: up and down move by this many
	-- items, left and right by one ([LAUNCH_GRID])
	local columns = 1
	function nav:set_columns(n)
		columns = math.max(1, math.floor(n or 1))
		return self
	end

	root:SubscribeToStackEvent("KeyDown", function(event_type, event_data)
		local key = event_data:GetInt("Key")
		-- A text field on the same screen owns the keys that are text: Enter
		-- finishes the line being typed and left and right move the caret.
		-- Without this a filter box beside a list cannot be used at all --
		-- Enter in it also presses whichever button is selected under it,
		-- which opens something instead of filtering.
		--
		-- **Whether anything has the focus is not the question.** The stack
		-- gives its own root the focus as it pushes it -- see
		-- UIStack:push() -- and a Button takes it when it is clicked, so
		-- something always has it and asking that turned the arrows and
		-- Enter off on every menu in the tree, this client's own first
		-- screen included. What stands the menu down is the focus being in
		-- a field that is being typed into.
		-- Escape is Back on every menu screen, typing or not
		-- ([BOX_PLAYTEST_2] 6, 7; the rule is in doc/conventions.txt):
		-- the item labelled as the way back is pressed, when the screen
		-- has one; a screen's own handler sees the key first and may
		-- take it (a capture's cancel), by returning true
		-- The screen's own handler first, for every key: true means it
		-- took it (a key capture takes the arrows too)
		if on_other_key and on_other_key(key) == true then
			return
		end
		-- A dropdown's popup has the keys
		if drop_open then
			return
		end
		if key == KEY_ESCAPE and magic.input:GetKeyPress(key) then
			local back = nav:back_item()
			if back then
				back.action()
				return
			end
		end
		if typing() then
			return
		end
		sync()
		-- Left and right as well as up and down, because a menu can be a row
		-- as well as a column and a player should not have to know which.
		-- From none, the one the mouse left, else the first. Enter is the
		-- focused button's own.
		-- Whatever is selected from here on, the keys chose it
		by_mouse = false
		if selected == 0 and (key == KEY_LEFT or key == KEY_RIGHT or
				key == KEY_UP or key == KEY_DOWN) then
			select_i(anchor >= 1 and anchor <= #items and anchor or 1)
		elseif key == KEY_LEFT then
			select_i(selected - 1)
		elseif key == KEY_RIGHT then
			select_i(selected + 1)
		elseif key == KEY_UP then
			select_i(selected - columns)
		elseif key == KEY_DOWN then
			select_i(selected + columns)
		elseif #items > 0 and M.safe.page_dir(key) then
			-- [MENU_FAST_SCROLL]: page_jump's rows in a grid, clamped
			local from = math.max(selected, 1)
			local n, seen = page_jump(root, columns)
			local to = math.max(1, math.min(#items, from +
					M.safe.page_dir(key) * n * columns))
			select_i(to)
			log:info("page key: menu " .. from .. " -> " .. to .. " of " ..
					#items .. ", " .. tostring(seen) .. " in sight, at most " ..
					page_size())
		end
	end)

	-- The wheel moves the selection, and the menu's on_change scrolls it
	-- into view; clamped rather than wrapped, so a wheel past the end
	-- stops on the last item, which is how a partial last row is reached
	-- ([LAUNCH_GRID]). **Its step grows with the list**
	-- ([MENU_FAST_SCROLL]): a row a click up to 20 rows, two up to 40,
	-- so any list is crossed in 10 to 20 clicks.
	-- options.wheel = false: the wheel is the screen's, a list_view's
	-- that scrolls the view and leaves the selection
	root:SubscribeToStackEvent("MouseWheel", function(event_type, event_data)
		local p = magic.input:GetMousePosition()
		wheeled_at = {x = p.x, y = p.y}
		if #items == 0 or drop_open or (options and options.wheel == false) then
			return
		end
		by_mouse = false
		sync()
		local i = math.max(selected, 1) - event_data:GetInt("Wheel") *
				wheel_step(#items, columns) * columns
		select_i(math.max(1, math.min(#items, i)))
	end)

	-- **A button the menu does not know of** is one the keyboard cannot
	-- reach: said once, the first frame the menu is up ([MENU_KEYS])
	local checked = false
	root:SubscribeToStackEvent("Update", function()
		if checked then
			sync()
			return
		end
		checked = true
		-- The first item has the focus to start with, unless the screen gave
		-- it to something of its own (a field to type in, a dropdown)
		local focus = magic.ui.focusElement
		local kind = focus and focus:GetTypeName()
		if items[1] and kind ~= "LineEdit" and kind ~= "Button" and
				kind ~= "DropDownList" then
			items[1].button:SetFocus(true)
		end
		sync()
		-- simplified: a wrapper is not the same table twice, so a button
		-- is known by its label and where it is
		local function id(b)
			local t = button_text(b)
			local p = b.screenPosition
			return (t and t.text or "") .. "@" .. p.x .. "," .. p.y
		end
		local known = {}
		for _, item in ipairs(items) do
			known[id(item.button)] = true
		end
		for _, e in ipairs(page_items(root, {})) do
			-- The × is out of the walk on purpose: the keyboard has Escape
			if e:GetTypeName() == "Button" and not known[id(e)] and
					e:GetName() ~= "close_glyph" then
				local t = button_text(e)
				log:warning("menu: a button outside its menu's keys: " ..
						(t and dump(t.text) or "(no label)"))
			end
		end
		log:verbose("menu: " .. #items .. " items")
	end)

	return nav
end

-- The one closed last by a pick or Escape, for its focus back on the next
-- frame: a modal popup takes the dropdown's top-level element along under
-- the modal root and puts it back as it closes, the focus is lost on the
-- way, and a screen under it may take it before this does
local refocus = nil
-- The one whose closing was told on this frame
local closed_now = nil
-- **A pick's on_choose, run on the next frame** ([AITTA_FILTER_POP]): for
-- the same reason. A page the pick drew again, popped inside the pick,
-- was popped from under the modal root and put back by the closing, its
-- dropdown live over the page drawn in its place
local picked = nil

-- The pages that took the keys, newest last: only the one on top answers,
-- so a page over another does not share its keys
local keyboard_pages = {}

-- The page's own window still there: not removed, and not another one at
-- its address
local function page_gone(page)
	if gone(page.win) then
		return true
	end
	local ok, name = pcall(function() return page.win:GetName() end)
	return not ok or name ~= page.name
end

-- **The shown page drawn on top** ([KEYPAGE_NEWEST_WRONG]), not the
-- newest: the Server window the admin's login question opened (102) is
-- over Hearth's frame (100) built after it. Pages in one window (a
-- page in place of the settings) go by the newest.
local function top_page()
	local best = nil
	for i = #keyboard_pages, 1, -1 do
		local p = keyboard_pages[i]
		if not page_gone(p) and shown(p.win) then
			-- An element without IsDrawnOver (an unwrapped one) goes by
			-- the newest
			local ok, over = pcall(function()
				return best and p.win:IsDrawnOver(best.win)
			end)
			if not best or ok and over == true then
				best = p
			end
		end
	end
	return best
end

-- The page's items read again from its window: nothing of it is held
-- from one frame to the next but the window
local function rewalk(page)
	page.scs = {}
	page.items = page_items(page.win, {}, page.scs)
	for _, e in ipairs(page.items) do
		if e:GetTypeName() == "Button" then
			e:SetFocusMode(magic.FM_FOCUSABLE)
		end
	end
end

-- An item of the page removed: the page was redrawn after the frame a
-- click re-read it, as Hearth's is when its server answers, and the new
-- buttons are not focusable yet.
-- simplified: items added with none removed are not noticed until the
-- next key or click; ElementAdded (not in safe_events) would catch them.
local function stale(page)
	for _, e in ipairs(page.items) do
		if gone(e) then
			return true
		end
	end
	return false
end

-- For the log a check reads: a button's label, else what the item is
local function label_of(e)
	local t = e:GetTypeName() == "Button" and button_text(e)
	return t and t.text or e:GetTypeName()
end

-- The first view under e with nothing to focus in it: a log read beside a
-- field (the chat console's)
local function read_view(e)
	if not shown(e) then
		return nil
	end
	local sc = scroller(e, e:GetTypeName())
	if sc and #page_items(e, {}) == 0 then
		return sc
	end
	for i = 0, e:GetNumChildren() - 1 do
		local c = e:GetChild(i)
		local r = c and read_view(c)
		if r then
			return r
		end
	end
	return nil
end

-- **Page Up and Down scroll the view** ([SCROLL_PAGE_KEYS]): the one the
-- focus is in (with nothing focused, the items' one), else the page's
-- view with nothing to focus, by page_step.
-- The focus stays while it is still in sight, a message taller than the
-- view not jumped over (Hearth's thread); else it goes to the item
-- nearest where it went, the first in sight going down, the last going
-- up. At the view's end, to its first item or its last: the keys stay in
-- the view. False with no such view.
local function page_scroll(page, d)
	local at = 0
	for i, e in ipairs(page.items) do
		if shown(e) and e:HasFocus() then
			at = i
		end
	end
	-- Nothing focused: the view the page's items are in
	local sc = page.scs[at]
	for i = 1, at == 0 and #page.items or 0 do
		sc = sc or page.scs[i]
	end
	sc = sc or read_view(page.win)
	if not sc then
		return false
	end
	local top, h = sc.top(), sc.height()
	-- And past no more than page_size of the view's rows of items
	-- ([LIST_PAGE_SIZE]): the view's text between them is read by the step
	local step = M.safe.page_step(h, LINE)
	local ys = {}
	for i, e in ipairs(page.items) do
		if page.scs[i] == sc and shown(e) then
			ys[#ys + 1] = y_in(sc, e)
		end
	end
	table.sort(ys)
	local rows = {}
	for _, y in ipairs(ys) do
		if y ~= rows[#rows] then
			rows[#rows + 1] = y
		end
	end
	local r = 1
	while rows[r] and rows[r] < top do
		r = r + 1
	end
	local to = rows[r + d * page_size()]
	if to and to ~= top then
		step = math.min(step, math.abs(to - top))
	end
	sc.set_top(top + d * step)
	local now = sc.top()
	local moved = now ~= top
	if moved then
		page.follow = false
		if sc.view then
			sc.view.page_scrolled = true
		end
	end
	local function seen(e)
		local y = y_in(sc, e)
		return not moved or y < now + h and y + e.height > now
	end
	local pick = nil
	if not (moved and page.scs[at] and seen(page.items[at])) then
		for i, e in ipairs(page.items) do
			-- Moved, the nearest in sight; at the end, the end's own
			if page.scs[i] == sc and shown(e) and seen(e) and
					((d < 0) == moved or not pick) then
				pick = e
			end
		end
	end
	if pick then
		pick:SetFocus(true)
	end
	-- What a check reads: the focus by its label's name (Hearth's message
	-- heads are m<id>)
	local f = pick or page.items[at]
	local t = f and f:GetTypeName() == "Button" and button_text(f)
	log:info("page key: " .. top .. " -> " .. now .. " of " ..
			sc.content.height .. ", view " .. h .. ", focus " ..
			(t and t:GetName() ~= "" and t:GetName() or
			f and label_of(f) or "none"))
	return true
end

local function arrange(page)
	rewalk(page)
	local first, inside = nil, nil
	for _, e in ipairs(page.items) do
		if e:HasFocus() then
			inside = e
		end
		local t = e:GetTypeName()
		if t == "Button" or t == "DropDownList" then
			first = first or e
		end
	end
	-- A page under another (Hearth's frame under the Server window) takes
	-- it once it is on top with nothing focused: Enter would press a
	-- button not seen
	if top_page() ~= page then
		page.refocus = inside or first
	-- The first button has the focus to start with, unless the page gave
	-- it to one of its own (a password page's first field)
	elseif first and not inside then
		first:SetFocus(true)
	end
end

-- keyboard_page(win): win, a window or a page, by the keyboard. Its
-- buttons and fields are read a frame later, so a page built after the
-- call that made its window gets them all.
function M.safe.keyboard_page(win)
	local page = {win = win, items = {}, name = page_name(win)}
	keyboard_pages[#keyboard_pages + 1] = page
	local update_sub, key_sub, click_sub
	local arranged, dirty = false, false
	-- A key or a click may have changed the page: read again the frame
	-- after, which is when its labels are what the press made them
	click_sub = magic.SubscribeToEvent("MouseButtonUp", function()
		dirty = true
	end)
	update_sub = magic.SubscribeToEvent("Update", function()
		if page_gone(page) then
			magic.UnsubscribeFromEvent("Update", update_sub)
			magic.UnsubscribeFromEvent("MouseButtonUp", click_sub)
			magic.UnsubscribeFromEvent("KeyDown", key_sub)
			for i, p in ipairs(keyboard_pages) do
				if p == page then
					table.remove(keyboard_pages, i)
					break
				end
			end
			return
		end
		if not arranged and shown(win) then
			arranged = true
			arrange(page)
			local labels = {}
			for _, e in ipairs(page.items) do
				-- The focused one marked, for a check
				labels[#labels + 1] = (e:HasFocus() and "*" or "") .. label_of(e)
			end
			log:verbose("keyboard_page: " .. table.concat(labels, "|"))
		elseif shown(win) and (dirty or stale(page)) then
			dirty = false
			rewalk(page)
		end
		-- The page over it gone: its focus put back (a field the Escape
		-- that closed the other one defocused), else its first button
		local r = page.refocus
		if r and shown(win) and top_page() == page then
			page.refocus = nil
			if magic.ui.focusElement == nil and not gone(r) then
				r:SetFocus(true)
			end
		end
		-- **The view follows the focus** a key moved (Tab, PageDown) into
		-- an item not wholly in it; the wheel and the mouse are as they are
		if page.follow and arranged and shown(win) then
			page.follow = false
			for i, e in ipairs(page.items) do
				if page.scs[i] and e:HasFocus() then
					show_in(page.scs[i], e)
				end
			end
		end
		-- A multi-line field's caret before a key moves it: Up on its first
		-- row and Down on its last leave it ([HEARTH_PAGE_SCROLL])
		local f = magic.ui.focusElement
		local caret, first = nil, false
		if f then
			caret, first = f:GetCaret()
		end
		page.rows_at = caret and {f, first, f:IsCaretOnLastRow()} or nil
		local cols = page.columns
		-- Most frames the focus is where it was: that one asked, not both
		-- columns walked ([FRAME_WORK]: ~1 ms a frame on the join screen)
		local held = page.held
		if cols and arranged and shown(win) and not page.keep_left and
				(held and not gone(held) and held:HasFocus() or
				not held and magic.ui.focusElement == nil) then
			page.at_start = held and page.side == 2 and
					held:GetTypeName() == "LineEdit" and
					held.cursorPosition == 0 and held or nil
		elseif cols and arranged and shown(win) then
			-- The left one last focused there, by its place: a sidebar
			-- drawn again has new buttons in the same places
			local left, focused = page_items(cols[1], {}), false
			page.held = nil
			for i, e in ipairs(left) do
				if e:HasFocus() then
					page.left_at, page.side, focused = i, 1, true
					page.held = e
				end
			end
			page.at_start = nil
			for _, e in ipairs(page_items(cols[2], {})) do
				if e:HasFocus() then
					page.side, focused = 2, true
					page.held = e
					-- The field's cursor before a key moves it: Left at its
					-- start is the sidebar's
					if e:GetTypeName() == "LineEdit" and
							e.cursorPosition == 0 then
						page.at_start = e
					end
				end
			end
			-- After Enter on the left: its button again once the sidebar
			-- drawn again has dropped the focus, for 3 s
			local wait = page.keep_left
			if wait and buildat.get_time_us() > wait then
				page.keep_left = nil
			elseif wait and not focused and #left > 0 then
				page.keep_left = nil
				left[math.min(page.left_at or 1, #left)]:SetFocus(true)
			end
		end
	end)
	key_sub = magic.SubscribeToEvent("KeyDown", function(event_type, event_data)
		if page_gone(page) or not shown(win) then
			-- Removed, not hidden for a moment
			if page_gone(page) then
				magic.UnsubscribeFromEvent("KeyDown", key_sub)
				for i, p in ipairs(keyboard_pages) do
					if p == page then
						table.remove(keyboard_pages, i)
						break
					end
				end
			end
			return
		end
		-- A dropdown's popup has the keys
		if top_page() ~= page or not arranged or drop_open then
			return
		end
		-- So has a dialog over the page, an item of its own focused (the
		-- file picker over Hearth, [HEARTH_USABILITY]: Down went to the
		-- sidebar under it, Enter opened a topic). Not a plain element:
		-- uistack focuses the one under a dialog it pops.
		-- **A page under this one** holding the focus is not a dialog: the
		-- keys are this one's, as with nothing focused (Hearth's reply
		-- field under the Server window, [KEYPAGE_NEWEST_WRONG])
		local f = magic.ui.focusElement
		local under = false
		if f and not win:HasRecursiveFocus() then
			for _, p in ipairs(keyboard_pages) do
				if p ~= page and not page_gone(p) and
						p.win:HasRecursiveFocus() then
					under = true
				end
			end
			local t = f:GetTypeName()
			if not under and (t == "Button" or t == "LineEdit" or
					t == "DropDownList") then
				return
			end
		end
		dirty = true
		page.follow = true
		rewalk(page)
		local key = event_data:GetInt("Key")
		local focus = not under and magic.ui.focusElement or nil
		local typing = focus ~= nil and focus:GetTypeName() == "LineEdit"
		-- A multi-line field's rows are its up and down ([HEARTH_MVP]),
		-- and its pages but from its first row up or its last down
		local ra = page.rows_at
		local pd = M.safe.page_dir(key)
		local up = key == KEY_UP or pd == -1
		local down = key == KEY_DOWN or pd == 1
		local rows = typing and focus:IsMultiLine() and not (ra and
				ra[1]:HasFocus() and (up and ra[2] or down and ra[3]))
		if pd and not rows and page_scroll(page, pd) then
			return
		end
		if #page.items == 0 then
			return
		end
		if not typing and pd then
			local at = 0
			for i, e in ipairs(page.items) do
				if shown(e) and e:HasFocus() then
					at = i
				end
			end
			-- Not in a view that scrolls (page_scroll's): page_size
			page.items[math.max(1, math.min(#page.items,
					math.max(at, 1) + pd * page_size()))]:SetFocus(true)
			return
		end
		-- **Two columns** (keyboard_columns): Up and Down stay in the one
		-- with the focus, Right goes to the right one's first item, Left
		-- back to the left one's last; Enter on the left one stays there
		-- (user, 2026-10-07: browsing the pages, Right to act in one)
		local items, scs = page.items, page.scs
		local side = nil
		local cols = page.columns
		if cols then
			local lscs, rscs = {}, {}
			local left, right = page_items(cols[1], {}, lscs),
					page_items(cols[2], {}, rscs)
			for i, e in ipairs(left) do
				if e:HasFocus() then
					side, items, scs, page.left_at = 1, left, lscs, i
				end
			end
			for _, e in ipairs(right) do
				if e:HasFocus() then
					side, items, scs = 2, right, rscs
				end
			end
			-- Nothing focused (a page with nothing to focus came up after
			-- Enter, or one drawn again after a click): Right goes to the
			-- page's first, another arrow key back to the left one's last
			if key ~= KEY_RETURN and key ~= KEY_RETURN2 and
					key ~= KEY_KP_ENTER then
				page.keep_left = nil
			end
			if not side and key == KEY_RIGHT and #right > 0 then
				right[1]:SetFocus(true)
				page.side = 2
				return
			end
			if not side and #left > 0 and (key == KEY_UP or
					key == KEY_DOWN or key == KEY_LEFT or key == KEY_RIGHT) then
				left[math.min(page.left_at or 1, #left)]:SetFocus(true)
				page.side = 1
				return
			end
			if not typing and key == KEY_RIGHT and side == 1 and #right > 0 then
				right[1]:SetFocus(true)
				page.side = 2
				return
			end
			-- simplified: two Lefts in one frame from the field's second
			-- character stay in it; the next Left goes
			if key == KEY_LEFT and side == 2 and #left > 0 and
					(not typing or (page.at_start and
					not gone(page.at_start) and page.at_start:HasFocus())) then
				left[math.min(page.left_at or 1, #left)]:SetFocus(true)
				page.side = 1
				return
			end
			-- The button may have drawn the sidebar again already, its
			-- focus gone with it: the side last seen then
			if (side or page.side) == 1 and (key == KEY_RETURN or
					key == KEY_RETURN2 or key == KEY_KP_ENTER) then
				page.keep_left = buildat.get_time_us() + 3000000
			end
		end
		-- **Rows by Up and Down only** (user, 2026-10-07): Left and Right
		-- are a field's cursor, or the columns'
		if not rows and (key == KEY_UP or key == KEY_DOWN) and #items > 0 then
			local at = 0
			for i, e in ipairs(items) do
				if shown(e) and e:HasFocus() then
					at = i
				end
			end
			local d = key == KEY_DOWN and 1 or -1
			local n = #items
			local i = at == 0 and 1 or at + d
			-- **In a view that scrolls, past it and never round**
			-- ([STARPORT_LIST_FILL]): at its last item Down scrolls half a
			-- view, and at its end goes on to the item under it, or
			-- stops; an item further than the view's edge is scrolled to
			-- half a view at a time, nothing between skipped unread. Up
			-- the same. A page that does not scroll wraps around.
			local cur, nsc = scs[at], scs[i]
			local half = cur and math.floor(cur.height() / 2)
			if cur and nsc ~= cur then
				local top = cur.top()
				cur.set_top(top + d * half)
				if cur.top() ~= top then
					return
				end
			elseif cur and items[i] and not in_view(cur, items[i]) then
				local e, top, h = items[i], cur.top(), cur.height()
				local need = d > 0 and y_in(cur, e) + e.height - top - h or
						top - y_in(cur, e)
				cur.set_top(top + d * math.min(half, need))
				if need > half and cur.top() ~= top then
					return
				end
			end
			if not items[i] then
				if cur or scs[(at - 1 + d) % n + 1] then
					return
				end
				i = (at - 1 + d) % n + 1
			end
			items[i]:SetFocus(true)
			if scs[i] then
				show_in(scs[i], items[i])
			end
			-- Keys come several in a frame: kept now, not at the next Update
			if side == 1 then
				page.left_at = i
			end
			log:verbose("keyboard: to " .. label_of(items[i]))
			return
		end
	end)
	return win
end

-- keyboard_columns(win, left, right): win's keyboard_page in two columns,
-- a sidebar and the page beside it (Starport's window): see the keys in
-- keyboard_page. Tab is Urho3D's UI's own, which moves the focus by itself.
function M.safe.keyboard_columns(win, left, right)
	local name = page_name(win)
	for _, p in ipairs(keyboard_pages) do
		if p.name == name and not page_gone(p) then
			p.columns = {left, right}
		end
	end
end

-- Bind up/down/enter and hover selection to existing buttons on a uistack
-- root. Each item is {button, action} or {button=..., action=...}.
-- Subscribes Released on the buttons; don't also subscribe Released.
-- Returns a handle with :add(button, action) and :on_key(fn). options:
-- wheel = false leaves the wheel alone.
function M.safe.bind_button_menu(root, items, on_other_key, options)
	local nav = button_menu_nav(root, options)
	if items then
		for _, item in ipairs(items) do
			nav:add(item.button or item[1], item.action or item[2])
		end
	end
	if on_other_key then
		nav:on_key(on_other_key)
	end
	return nav
end

local function make_menu_button(parent, label, options, main)
	local button = parent:CreateChild("Button")
	if main then button:SetStyle("PrimaryButton") else button:SetStyleAuto() end
	button:SetName("Button")
	button:SetLayout(LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
	button.minHeight = options.min_height or 24
	if options.min_width then
		button.minWidth = options.min_width
	end
	local text = button:CreateChild("Text")
	text:SetName("ButtonText")
	text:SetStyleAuto()
	text.text = label
	text:SetTextAlignment(HA_CENTER)
	return button
end

-- Vertical Window on a uistack root, with the same keyboard/mouse nav.
-- Extra widgets (logo, titles) go on menu.window before :add().
-- :add("Label", action) creates a button; :add(button, action) registers one.
-- :add("Label", action, true): the screen's main button, amber ([MENU_BRAND]).
function M.safe.vertical_menu(root, options)
	options = options or {}
	-- SetStyleAuto() below needs a style to find, and a root that has none
	-- gives an unstyled window with invisible text -- which reads as a blank
	-- vertical bar. Every caller in this tree sets this first; do it here so
	-- that a caller which forgets gets a menu rather than a bar, the same way
	-- show_message_dialog() and show_notification() already do. A root that
	-- has its own style keeps it.
	if not root.defaultStyle then
		root.defaultStyle = magic.cache:GetResource("XMLFile",
				options.style or "own:ui_utils/res/style.xml")
	end
	local window = root:CreateChild("Window")
	window:SetStyleAuto()
	window:SetLayout(LM_VERTICAL, options.spacing or 10,
			options.padding or magic.IntRect(10, 10, 10, 10))
	window:SetAlignment(HA_LEFT, VA_CENTER)

	local nav = button_menu_nav(root, options)
	if options.on_key then
		nav:on_key(options.on_key)
	end

	local menu = {window = window}

	function menu:add(label_or_button, action, main)
		local button = label_or_button
		if type(label_or_button) == "string" then
			button = make_menu_button(window, label_or_button, options, main)
		end
		nav:add(button, action)
		return button
	end

	function menu:on_key(fn)
		nav:on_key(fn)
		return self
	end

	-- A choice of one: M.safe.dropdown with `label` before it, an item
	-- the arrows reach like the buttons; Enter opens it
	function menu:add_dropdown(label, choices, current, on_choose, opts)
		opts = opts or {}
		opts.label = label
		local d = M.safe.dropdown(window, choices, current, on_choose, opts)
		nav:add(d, function() end)
		return d
	end

	return menu
end

-- view:header() and view:row() of a list_view, adding to `list`
local function list_view_rows(view, list, width, options)
	local row_height = options.row_height or 28
	local icon_size = options.icon_size or 20
	local function text(at, s, size, color)
		local t = at:CreateChild("Text")
		t:SetStyleAuto()
		t.text = s
		if size then t:SetFontSize(size) end
		if color then t.color = magic.Color(M.safe.rgb(color)) end
		return t
	end
	function view:header(s, size, color)
		local t = text(list, s, size or 13, color or "dim")
		t:SetFixedHeight(math.max(t.height, row_height - 4))
		return t
	end
	function view:row(e, badge)
		local b = list:CreateChild("Button")
		b:SetStyleAuto()
		b:SetName("Button")
		b:SetLayout(magic.LM_HORIZONTAL, 8, magic.IntRect(10, 2, 10, 2))
		b:SetFixedHeight(row_height)
		-- The row's own icon, small enough to keep its height; an empty
		-- one where there is none, so that the labels line up
		local tex = e.icon and magic.cache:GetResource("Texture2D", e.icon)
		local icon = b:CreateChild(tex and "BorderImage" or "UIElement")
		icon:SetFixedSize(icon_size, icon_size)
		if tex then
			-- A game's own icon is pixel art
			tex.filterMode = magic.FILTER_NEAREST
			icon.texture = tex
			icon.blendMode = magic.BLEND_ALPHA
		elseif e.glyph then
			-- [GLYPH_ICONS]
			text(icon, e.glyph, icon_size + 2, "dim"):SetAlignment(HA_CENTER,
					VA_CENTER)
		end
		local label = text(b, e.label)
		label:SetName("ButtonText")
		label:SetFixedWidth(math.floor(width * (options.label_share or 0.62)))
		label:SetAlignment(HA_LEFT, VA_CENTER)
		local bt = text(b, badge or e.badge or "", 12, "dim")
		bt:SetAlignment(HA_LEFT, VA_CENTER)
		-- e.mark = {glyph, colour name}: a glyph at the right of the
		-- label's column ([HEARTH_NEW_MARKS]), returned for the caller to
		-- change; and the badge's Text, for one that changes in place
		local m = nil
		if e.mark then
			m = text(label, e.mark[1], nil, e.mark[2])
			m:SetAlignment(HA_RIGHT, VA_CENTER)
			m.position = magic.IntVector2(-4, 0)
		end
		return b, m, bt
	end
end

-- **A list in a viewport that clips it** and scrolls by moving it
-- (launch_menu's, shared since [HEARTH_UI]). Its rows are anything:
-- view:row() makes the menus' one-line button, and a caller with rows of
-- its own (a forum message: a box of wrapped text, its height its own)
-- creates them on view.list and calls fit().
--
--   local view = ui_utils.list_view(parent, width, height, {
--       row_height = 28, icon_size = 20, label_share = 0.62, spacing = 2,
--       wheel = nil, follow_focus = false})
--   view:header(s, size, color)  a heading row; dim, 13 by default
--   view:row(e, badge)           a Button: e.icon (a texture, or none;
--                                else e.glyph, a character of the font,
--                                dim in its place), e.label, and badge
--                                (or e.badge) dim after; returns it, the
--                                e.mark Text and the badge's Text
--   view:fit()                   lays the rows out; again after adding more
--   view:show(e)                 scrolls so that e is in view
--   view:scroll(dy)              by dy pixels, clamped; math.huge: the end
--
-- **The layout is set in fit(), once the rows are in**: a vertical layout
-- is redone for every child added, so 300 rows took 1.8 s where 50 took
-- 30 ms ([SEARCH_CAP]). Rows added after fit() are laid out one by one,
-- which is fine for a few (a chat's new line).
-- **What scrolls it**: the caller's show() and scroll() -- a menu's
-- selection (bind_button_menu's on_change -> show), which owns the wheel
-- there. options.wheel: the wheel over the list scrolls it, this many
-- pixels a click, for a list read rather than walked. options.follow_focus:
-- after a key, the row holding the focus is scrolled into view, for a list
-- walked by keyboard_page.
-- simplified: no scroll bar.
function M.safe.list_view(parent, width, height, options)
	options = options or {}
	local row_height = options.row_height or 28
	-- options.within: another view, whose list this one's rows are a
	-- group in ([HEARTH_PAGE_SCROLL]: a page's rows among its other
	-- things, one scroll for them all); `parent` and `height` are then
	-- unused, and the scrolling, the wheel and the focus are the other's
	local outer = options.within
	if outer then
		local list = outer.list:CreateChild("UIElement")
		list:SetFixedWidth(width)
		list.enabled = true
		local view = {viewport = outer.viewport, list = list}
		list_view_rows(view, list, width, options)
		function view:fit()
			list:SetLayout(LM_VERTICAL, options.spacing or 2,
					magic.IntRect(0, 0, 0, 0))
			outer:fit()
		end
		function view:scroll(dy) outer:scroll(dy) end
		function view:show(e) outer:show(e) end
		return view
	end
	-- The views whose screens are gone let go of their handlers: one that
	-- never fires again (TouchMove with no touchscreen) unsubscribed only
	-- itself, and held its screen ([CLIENT_CALLBACK_LEAK])
	for n, v in pairs(list_views) do
		if v.subs and gone(v.viewport) then
			list_views[n] = nil
			for e, sub in pairs(v.subs) do
				magic.UnsubscribeFromEvent(e, sub)
			end
		end
	end
	local viewport = parent:CreateChild("UIElement")
	viewport.clipChildren = true
	viewport.enabled = true
	local list = viewport:CreateChild("UIElement")
	list:SetFixedWidth(width)
	list.enabled = true
	local subs = {}
	local view = {viewport = viewport, list = list, subs = subs}
	-- keyboard_page knows it by its name as a view that scrolls
	list_view_serial = list_view_serial + 1
	local name = "list_view_" .. list_view_serial
	viewport:SetName(name)
	list_views[name] = view
	local function on(event, fn)
		subs[event] = magic.SubscribeToEvent(event, function(t, d)
			if gone(viewport) then
				list_views[name] = nil
				for e, sub in pairs(subs) do
					magic.UnsubscribeFromEvent(e, sub)
				end
				return
			end
			if shown(viewport) then
				fn(d)
			end
		end)
	end
	-- x, y in window pixels, as the mouse and a touch give them: the UI's
	-- units are those over its scale ([JOIN_LIST_WHEEL]: at a scale not
	-- 1 the wheel missed the list)
	local function over(x, y)
		local sc = magic.ui.scale
		x, y = x / sc, y / sc
		local at = viewport.screenPosition
		return x >= at.x and x < at.x + viewport.width and
				y >= at.y and y < at.y + viewport.height
	end
	-- **A finger drags it** (playtest, 2026-10-07): a touchscreen has no
	-- wheel and no keys to walk it by
	on("TouchMove", function(d)
		if over(d:GetInt("X"), d:GetInt("Y")) then
			view:scroll(-d:GetInt("DY"))
		end
	end)
	if options.wheel or options.follow_focus then
		local pending = false
		if options.wheel then
			on("MouseWheel", function(d)
				local p = magic.input:GetMousePosition()
				local w = d:GetInt("Wheel")
				-- A text area in the list with more to show that way
				-- scrolls itself ([TEXTAREA_WHEEL]); the list at its end
				if over(p.x, p.y) and not list:WheelTakenAt(p.x, p.y, w) then
					view:scroll(-w * options.wheel)
				end
			end)
		end
		if options.follow_focus then
			on("KeyDown", function() pending = true end)
			-- The frame after the key, when the focus has moved
			on("Update", function()
				if not pending then
					return
				end
				pending = false
				-- The focused element itself: a row may be a group of
				-- them taller than the view
				local f = magic.ui.focusElement
				-- A page key's scroll stays where the key put it
				if view.page_scrolled then
					view.page_scrolled = false
				elseif f and list:HasRecursiveFocus() then
					view:show(f)
				end
			end)
		end
	end
	list_view_rows(view, list, width, options)
	function view:fit()
		list:SetLayout(LM_VERTICAL, options.spacing or 2,
				magic.IntRect(0, 0, 0, 0))
		-- options.fill: the height whatever is in it (a page)
		viewport:SetFixedSize(width, options.fill and height or
				math.max(row_height, math.min(height, list.height)))
		view:scroll(0)
	end
	function view:scroll(dy)
		local most = math.max(0, list.height - viewport.height)
		local top = math.min(most, math.max(0, -list.position.y + dy))
		list:SetPosition(0, -top)
	end
	function view:show(e)
		show_in(scroller(viewport, "UIElement"), e)
	end
	return view
end

-- A list too long for the screen, a page at a time.
--
-- The items are the menu's own buttons, so the keyboard walks them like any
-- others, and the page buttons ask the caller to draw the menu again --
-- because what else is on the menu is the caller's business, and rebuilding
-- it is what every menu in this tree already does when its contents change.
--
--   ui_utils.add_paged(menu, items, {
--       page = page, per_page = 12,
--       redraw = function(new_page) ... end,
--   })
--
-- items are {label = , action = } or {label, action}. Returns how many
-- pages there are and which one was drawn.
function M.safe.add_paged(menu, items, options)
	options = options or {}
	local per_page = math.max(1, options.per_page or 12)
	local pages = math.max(1, math.ceil(#items / per_page))
	local page = math.max(1, math.min(options.page or 1, pages))
	local first = (page - 1) * per_page + 1
	local last = math.min(#items, first + per_page - 1)
	for i = first, last do
		local item = items[i]
		menu:add(item.label or item[1], item.action or item[2])
	end
	if pages > 1 and options.redraw then
		-- Which way round: the list is newest first everywhere this is
		-- used, so the next page is older
		if page > 1 then
			menu:add((options.prev_label or "^ newer") ..
					"   (page " .. (page - 1) .. " of " .. pages .. ")",
					function() options.redraw(page - 1) end)
		end
		if page < pages then
			menu:add((options.next_label or "v older") ..
					"   (page " .. (page + 1) .. " of " .. pages .. ")",
					function() options.redraw(page + 1) end)
		end
	end
	return pages, page
end

-- **A list of servers** in a list_view, the rows launch_menu's
-- Servers screen has ([SERVER_LIST]; that look since the playtest of
-- 2026-10-07): one line each, the name and a dim badge, and the row
-- under the mouse or picked last described in options.panel, the column
-- beside the list, at its top.
--
--   local list = ui_utils.server_list(parent, {width = 520, height = 480,
--       panel = column}, function(row, second) ... end)
--   list:set_rows({{name = , badge = , line = , icon = }, {header = }, ...})
--
-- options.hint is what the panel says before a pick.
--
-- on_pick(row, second) is called on a click, second true when the same
-- row was picked again within a second -- a double-click. set_rows()
-- replaces what is shown; the caller filters before it. A {header = s}
-- row is a heading.
function M.safe.server_list(parent, options, on_pick)
	options = options or {}
	local width, height = options.width or 520, options.height or 480
	local view = M.safe.list_view(parent, width, height,
			{wheel = 40, follow_focus = true})
	local detail = nil
	if options.panel then
		detail = options.panel:CreateChild("UIElement")
		-- **One height whatever it says**: the fields and Join under it
		-- stay put as the mouse crosses rows on its way to them.
		-- simplified: a description longer than this is cut off
		detail:SetFixedHeight(options.detail_height or 130)
		detail.clipChildren = true
	end
	local list = {view = view}
	local picked, last_us = nil, 0
	local function describe(row)
		if not detail or gone(detail) then
			return
		end
		detail:RemoveAllChildren()
		-- Placed by hand: a layout would share the spare height out
		-- between the lines
		local y = 0
		local function text(s, size, color)
			local t = detail:CreateChild("Text")
			t:SetStyleAuto()
			t.text = s
			t:SetFontSize(size)
			if color then t.color = magic.Color(M.safe.rgb(color)) end
			t:SetWordwrap(true)
			t:SetFixedWidth(options.panel.width)
			t:SetPosition(0, y)
			y = y + t.height + 4
		end
		if row then
			text(row.name or "", 18)
			if row.badge and row.badge ~= "" then text(row.badge, 12, "dim") end
			if row.line and row.line ~= "" then text(row.line, 13, "dim") end
		else
			text(options.hint or "Pick a server, or type its address", 13,
					"dim")
		end
	end
	describe(nil)
	function list:set_rows(rows)
		view.list:RemoveAllChildren()
		-- Free while the rows go in: a vertical layout is redone for each
		-- one added (list_view's fit())
		view.list:SetLayout(magic.LM_FREE, 0, magic.IntRect(0, 0, 0, 0))
		view.list:SetPosition(0, 0)
		for _, row in ipairs(rows) do
			if row.header then
				view:header(row.header)
			else
				local b = view:row({label = row.name or "", icon = row.icon},
						row.badge)
				b:SetFocusMode(magic.FM_FOCUSABLE)
				magic.SubscribeToEvent(b, "HoverBegin", function()
					describe(row)
				end)
				magic.SubscribeToEvent(b, "HoverEnd", function()
					describe(picked)
				end)
				magic.SubscribeToEvent(b, "Released", function()
					local now = buildat.get_time_us()
					local second = picked == row and now - last_us < 1000000
					picked, last_us = row, now
					describe(row)
					on_pick(row, second)
				end)
			end
		end
		view:fit()
		-- The list's height stays: the window does not move under the
		-- mouse as rows come and go
		view.viewport:SetFixedSize(width, height)
	end
	return list
end

local message_handle = nil

-- **One dropdown for every choice of one** ([UI_DROPDOWN], user
-- 2026-10-09), launch_menu's filter's look: the "▼" at its right end,
-- the row under the pointer highlighted and the chosen one less
-- (style.xml's button and button-line greys). choices are
-- {label, value} (a plain string is both), current a value;
-- on_choose(value, index) on a pick of another. options: width (the
-- longest choice's, at least min_width), height (28), label (a text
-- before it, label_width wide), none (what it says in red while nothing
-- is chosen), on_dismiss (called when it closes with no pick), fill (as
-- wide as its row lets it, at least that), name (its, and its rows' after
-- it, for a drive; else dropdown_<n>).
-- By the keyboard (keyboard_page takes it as a button): Enter or Space
-- opens it, Up and Down move, Enter picks; Escape or a press outside it
-- closes it with the choice as it was, and the page does not see that
-- Escape. The popup is under it, or over it where there is more room,
-- scrolled when neither holds it. Returns the DropDownList, and the row
-- holding it and its label when there is one.
local drops = {} -- live dropdowns
local drops_update, drops_sub -- below
-- Errors for a removed one
local function drop_state(d)
	return d.showPopup, d.visible == true
end
local drop_serial = 0
local drop_labels = {} -- by the dropdown's name: {label, row, fill, width when made,
-- width measured, its height and text then}
local drop_setters = {} -- by the dropdown's name: {dropdown, dropdown_set's}
-- By the dropdown: {up, y, width, root_h, scale}, its popup up last frame
-- and what its layout was last made for
local drop_was = {}
function M.safe.dropdown(parent, choices, current, on_choose, options)
	options = options or {}
	local h = options.height or 28
	local row = nil
	if options.label then
		row = parent:CreateChild("UIElement")
		row:SetLayout(magic.LM_HORIZONTAL, 10, magic.IntRect(0, 0, 0, 0))
		-- Not stretched by a column it is put in
		row:SetFixedHeight(h)
		-- The label's text centred in a box of the row's height: a Text is
		-- as tall as its font's line (31 at 100 % in a row of 24), which as
		-- the row's own child made the row's least height over its most, and
		-- a column made up for it from its flexible rows ([FP_LABEL_ROW_STRETCH])
		local box = row:CreateChild("UIElement")
		local t = box:CreateChild("Text")
		t:SetStyleAuto()
		t.text = options.label
		-- Its text's own width: a layout may have stretched it already
		t:SetFixedWidth(options.label_width or t.minWidth)
		t.verticalAlignment = VA_CENTER
		box:SetFixedWidth(t.width)
		parent = row
	end
	local drop = parent:CreateChild("DropDownList")
	drop_serial = drop_serial + 1
	drop:SetName(options.name or "dropdown_" .. drop_serial)
	if row and not options.label_width then
		local l = row:GetChild(0):GetChild(0)
		drop_labels[drop:GetName()] = {l, row, options.fill, l.width}
	end
	drop:SetStyleAuto()
	drop:SetFocusMode(magic.FM_FOCUSABLE)
	drop.resizePopup = true
	local arrow = drop:CreateChild("Text")
	arrow:SetStyleAuto()
	arrow.text = "▼"
	arrow:SetFontSize(12)
	arrow.color = magic.Color(M.safe.rgb("dim"))
	-- The list lays its children out in a row: the choice's text (the
	-- placeholder) takes all but the arrow's 20 px and the borders. The
	-- arrow's fixed, not the placeholder's: a text size put on it scales
	-- it (ui_text_scale), and a placeholder's fixed width, made again as
	-- the dropdown grew, held it as wide as it was (19 px past its window
	-- at 150 %, [FP_LABEL_ROW_STRETCH]). Its height under the dropdown's
	-- (the glyph is drawn from its top as before): as its font's line, 25
	-- in a dropdown of 24, it was a least height over the most, and a
	-- column made up for it from its flexible rows (4 px to spare for the
	-- rounding of a text size put on it). Capped, not set: a taller
	-- dropdown's keeps its line (the touch shell's bar centres it)
	arrow:SetFixedSize(20, math.min(arrow.height, h - 4))
	-- The placeholder's own text, which Urho3D shows while nothing is
	-- selected, the arrows' highlight included
	local none = nil
	if options.none then
		none = drop.placeholder:GetChild(0)
		none.text = options.none
		none.color = magic.Color(M.safe.rgb("error"))
		none.verticalAlignment = VA_CENTER
	end
	local values, index, widest = {}, nil, none and none.width or 0
	for i, c in ipairs(choices) do
		local label, value = c, c
		if type(c) == "table" then
			label, value = c[1], c[2]
		end
		values[i] = value
		-- A row: an empty text, which draws the colours over all of it,
		-- and the label centred in it, a font's glyphs overhanging their
		-- own text's box
		local t = parent:CreateChild("Text")
		t:SetStyleAuto()
		t:SetFixedHeight(h)
		-- Named for a driven click covered by it ([SEQ_CLICK])
		t:SetName(drop:GetName() .. ": " .. tostring(label))
		local l = t:CreateChild("Text")
		l:SetStyleAuto()
		l.text = label
		l.verticalAlignment = VA_CENTER
		widest = math.max(widest, l.width)
		drop:AddItem(t)
		-- Text draws neither colour without one, and only when enabled
		t.enabled = true
		t:SetSelectionColor(magic.Color(0.2, 0.2, 0.25))
		t:SetHoverColor(magic.Color(0.33, 0.33, 0.4))
		if value == current and current ~= nil then
			index = i
			drop:SetSelection(i - 1)
		end
	end
	-- Urho3D chooses the first one added when none is: none again
	if not index then
		drop.listView:ClearSelection()
	end
	local w = options.width or
			math.max(widest + 48, options.min_width or 0)
	if options.fill then
		drop:SetFixedHeight(h)
		drop.minWidth = w
		drop.maxWidth = 100000
	else
		drop:SetFixedSize(w, h)
		-- Its label's and its own, not spread over a row it is put in
		if row then
			row:SetFixedWidth(row:GetChild(0).width + 10 + w)
		end
	end
	-- The popup closing sends the list's selection whatever closed it. A
	-- pick (a click on a row, Enter) leaves the focus on the dropdown;
	-- Escape and a press elsewhere take it away, and the arrows may have
	-- moved the selection: put back
	magic.SubscribeToEvent(drop, "ItemSelected", function(_, _, data)
		-- A pick closes it twice: the popup's closing loses the focus,
		-- and Menu closes it again on that, inside the first
		if closed_now == drop then
			return
		end
		-- Removed with its window: a window rebuilt by the pick and taken
		-- down a frame later (floorplanner's panel.discard) loses the
		-- focus then, which closes it again; nothing to put back
		local ok, focused = pcall(function() return drop:HasFocus() end)
		if not ok then
			return
		end
		closed_now = drop
		refocus = nil
		if not focused then
			if index then
				drop:SetSelection(index - 1)
			else
				drop.listView:ClearSelection()
			end
			if magic.input:GetKeyPress(KEY_ESCAPE) then
				escape_taken = true
				uistack.take_key(KEY_ESCAPE)
				refocus = drop
			end
			if options.on_dismiss then
				options.on_dismiss()
			end
			return
		end
		refocus = drop
		local i = data:GetInt("Selection") + 1
		if i ~= index and values[i] ~= nil then
			index = i
			picked = function()
				-- (removed since: a screen rebuilt once the popup closed)
				local had = not gone(drop) and drop:HasFocus()
				on_choose(values[i], i)
				-- Moved on purpose (a page drawn again, a field to fill)
				if gone(drop) or drop:HasFocus() ~= had then
					refocus = nil
				end
			end
		end
	end)
	drop_setters[drop:GetName()] = {drop, function(value)
		for i, v in ipairs(values) do
			if v == value then
				index = i
				drop:SetSelection(i - 1)
			end
		end
	end}
	drops[#drops + 1] = drop
	if drops_sub then
		magic.UnsubscribeFromEvent("Update", drops_sub)
	end
	drops_sub = magic.SubscribeToEvent("Update", drops_update)
	return drop, row
end

-- Whether a dropdown has the keys and the mouse: its popup up, or closed
-- by this frame's Escape. A screen's own Escape or click-off stands down.
-- **The choice shown set by the screen**, not by a pick: on_choose is not
-- called. A plain SetSelection is put back by the dropdown, which keeps
-- its own record of the choice, and a later pick of the old one is then
-- no change to it.
function M.safe.dropdown_set(drop, value)
	local set = drop_setters[drop:GetName()]
	if set then
		set[2](value)
	end
end

function M.safe.dropdown_open()
	return drop_open or escape_taken
end

-- Whether a dropdown's popup is up at this moment: dropdown_open() is as
-- of the last Update, and a press since has opened one already (a screen
-- rebuilt from under it closes it)
function M.safe.dropdown_up()
	for _, d in ipairs(drops) do
		local ok, up = pcall(drop_state, d)
		if ok and up then
			return true
		end
	end
	return false
end

-- Every dropdown's popup closed, with no pick
function M.safe.close_dropdowns()
	for _, d in ipairs(drops) do
		if not gone(d) and d.showPopup then
			d:ShowPopup(false)
		end
	end
end

-- Each frame: the popups' room set for their next opening, which is
-- where Urho3D picks under or over, and the dropdowns removed forgotten.
-- Subscribed again by each dropdown made: a handler goes with the sandbox
-- that subscribed it, and this module outlives the screen that first
-- loaded it (the launcher's, left for a server and drawn again)
drops_update = function()
	escape_taken = false
	closed_now = nil
	local pick = picked
	picked = nil
	if pick then
		pick()
	end
	if refocus and not gone(refocus) and refocus.visible then
		refocus:SetFocus(true)
	end
	refocus = nil
	if #drops == 0 then
		drop_open = false
		return
	end
	-- [REWORK_1019_PERF] client 4: one guarded read a frame of each;
	-- the layout below is made again only when what it is made from
	-- changed (300 us a frame with 12 dropdowns when it was every frame)
	local open, kept = false, {}
	local root_h, sc = magic.ui.root.height, magic.ui.scale
	for _, d in ipairs(drops) do
		local ok, up, vis = pcall(drop_state, d)
		if not ok then
			drop_was[d] = nil
		else
			kept[#kept + 1] = d
			local was = drop_was[d]
			if not was then
				was = {false}
				drop_was[d] = was
			end
			-- Said as it changes, for a check that taps them ([TAP_DROPDOWN])
			if was[1] ~= up then
				was[1] = up
				was[2] = nil
				log:info(d:GetName() .. (up and " open" or " closed"))
			end
			local y, w = nil, nil
			if not up and vis then
				y, w = d.screenPosition.y, d.width
			end
			if up then
				open = true
				-- Opened by a click, the press gives the focus back to
				-- the dropdown after the popup took it: the arrows went
				-- nowhere
				if d:HasFocus() then
					d.listView:SetFocus(true)
				end
			elseif vis and (was[2] ~= y or was[3] ~= w or was[4] ~= root_h or
					was[5] ~= sc) then
				was[2], was[3], was[4], was[5] = y, w, root_h, sc
				-- The label as wide as it is drawn. simplified: under a UI
				-- scale below 1 the letters are drawn wider than measured
				-- (each advance rounded at the drawn size), taken as 0.7
				-- px a letter; exact would be measuring at that size.
				-- Its text measured again (unfixed, its text set) when its
				-- text or its height changed (a text size put on it,
				-- ui_text_scale): the width when made overlapped the
				-- dropdown at 130 % ([FP_FONT_ROWS_STRETCH]).
				-- simplified: never under the width when made, which kept
				-- the rows below 100 % as they were (a gap after the label
				-- there)
				local l = drop_labels[d:GetName()]
				if l then
					local t = l[1]
					-- (the row's spacing and the dropdown as laid out,
					-- before the label changes them)
					local sp, dw = d.position.x - t.position.x - t.width, d.width
					local measure = l[6] ~= t.height .. " " .. t.text
					if measure then
						t.minWidth, t.maxWidth = 0, 100000
						t.text = t.text
						l[5], l[6] = t.minWidth, t.height .. " " .. t.text
					end
					local lw = math.max(l[4], l[5]) + (sc < 1 and
							math.ceil(#t.text * 0.7 / sc) or 0)
					if measure or t.width ~= lw then
						t:SetFixedWidth(lw)
						l[2]:GetChild(0):SetFixedWidth(lw)
						if not l[3] then
							l[2]:SetFixedWidth(lw + sp + dw)
						end
					end
				end
				-- simplified: the popup's frame is taken as 8 px
				d.popup.maxHeight = math.max(root_h - y - d.height, y) - 8
			end
		end
	end
	local pruned = #kept < #drops
	drops, drop_open = kept, open
	if not pruned then
		return
	end
	for name, l in pairs(drop_labels) do
		if gone(l[2]) then
			drop_labels[name] = nil
		end
	end
	for name, set in pairs(drop_setters) do
		if gone(set[1]) then
			drop_setters[name] = nil
		end
	end
end

-- on_close is optional and is called when the dialog goes away, however it
-- goes: what wants it is a message that is the last thing before something
-- else has to happen, like a client quitting after it says why.
-- A line at the top of the screen for a few seconds, taking nothing --
-- not the mouse, not the focus: what an error in a game's form callback
-- is shown as ([MENU_ERRORS])
local notices = {}
-- Whether a world is up on the screen ([MENU_ERRORS]): a caught error is a
-- dialog before a join and a notice line in a game, and the launcher's own
-- game is not the only kind -- luanti_client's session runs on the menu's
-- screens and a dialog there takes the mouse from the player. A client says
-- so here; client/sandbox.lua reads it.
M.in_app = false

function M.safe.set_in_game(on)
	M.in_app = on and true or false
end

-- Text on the OS clipboard, on the user's own key or click: Urho3D's
-- SetClipboardText keeps it to itself unless told to use the system's.
-- told(ok), if given: whether it is there. At once natively; on a web page
-- once the browser has answered, false when it refused, and true after that
-- if the user copied it by the page's own button ([KIT_AI_COPY_GUIDE])
function M.safe.copy(text, told)
	magic.ui:SetUseSystemClipboard(true)
	magic.ui:SetClipboardText(tostring(text))
	local state = (buildat.safe or buildat).page_clipboard
	if not told then
		return
	end
	if state() == nil then
		return told(true)
	end
	local sub, was, till = nil, "", buildat.get_time_us() + 60000000
	sub = magic.SubscribeToEvent("Update", function()
		local now = state()
		buildat.redraw(till) -- (where the game idles)
		if now ~= was and now ~= "" then
			was = now
			told(now == "written")
		end
		if now == "written" or buildat.get_time_us() > till then
			magic.UnsubscribeFromEvent("Update", sub)
		end
	end)
end

-- copy, if given ([LOG_REACH]: the error's full text), gets a "Copy"
-- button beside the line, which takes no focus and only a click where the
-- pointer is free; the line then stays 20 s, and while the pointer is on it
-- color: a name for rgb(), "error" when absent
-- **A screen's ×** ([CLOSE_GLYPH]): a dim "×" at the window's top right,
-- for a touchscreen with nothing to tap off a screen that fills it. A
-- Button with no style, so no border or background, 40x40 for a finger;
-- a child of `parent`, the window's (a sandbox has no GetParent), as the
-- window's layout would place it; kept at the window's corner and over it
-- each frame. Not in the keyboard's walk. Does on_close, or what a tap on
-- nothing does: Escape.
-- Under the trusted overlay when a window's corner is in the overlay's
-- place (client/core/urho3d/overlay.lua, priority 2001): the click would
-- be its "Starport settings...". On the web there is none.
-- simplified: the extents of the overlay with no ID logged in, whether
-- shown or not, as a script is not told F9's state ([TRUST_CODE]); each ID
-- logged in adds a row that can cover the × again (Escape still closes).
-- (4z37h) A button b (text t) that is a thing to pick (an entity, a scene),
-- not an action: no bevel, its text at the left, a cyan fill (stronger under
-- the pointer), selected amber with a bar at the left (res/style.xml's
-- Selectable). The user's: "they don't look like a label and they don't
-- need a separate select button". Actions keep Button's look
function M.safe.selectable(b, t, selected)
	b:SetStyle(selected and "SelectableSelected" or "Selectable")
	b.blendMode = magic.BLEND_ALPHA
	t:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
	t:SetPosition(selected and 7 or 4, 0)
end

local OVERLAY_W, OVERLAY_BOTTOM = 384, 49
local has_overlay = buildat.get_env("BUILDAT_PAGE_HTTPS") == nil
-- close_button(parent, window, on_close): the same × where `parent`'s
-- layout puts it, as in a window's own header row ([UI_SERVER_NARROW]):
-- nothing keeps it at a corner
function M.safe.close_button(parent, window, on_close)
	local b = parent:CreateChild("Button")
	b:SetName("close_glyph")
	b.color = magic.Color(0, 0, 0, 0)
	b:SetFixedSize(40, 40)
	b:SetFocusMode(FM_NOTFOCUSABLE)
	-- The window's style (its own, or its parent's), for a parent with
	-- none: the UI's root
	local style = window.defaultStyle
	if style then
		b.defaultStyle = style
	end
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	t.text = "×"
	t:SetFontSize(24)
	t:SetAlignment(HA_CENTER, VA_CENTER)
	-- HoverEnd comes after a close removed it
	local function shade(c)
		if not gone(t) then t.color = magic.Color(M.safe.rgb(c)) end
	end
	shade("dim")
	magic.SubscribeToEvent(b, "HoverBegin", function() shade("text") end)
	magic.SubscribeToEvent(b, "HoverEnd", function() shade("dim") end)
	magic.SubscribeToEvent(b, "Released", function()
		log:info("close_glyph: closing")
		if on_close then on_close() else uistack.press_back() end
	end)
	return b
end

function M.safe.close_glyph(parent, window, on_close)
	local b = M.safe.close_button(parent, window, on_close)
	local sub
	-- [REWORK_1019_PERF] client 5: read each frame in one guarded call,
	-- written only where it differs; the position against the glyph's
	-- own, which a parent's layout moves back
	local function read()
		local w, p, at = window.screenPosition, parent.screenPosition,
				b.position
		local y = w.y
		if has_overlay and y < OVERLAY_BOTTOM and
				w.x + window.width > magic.ui.root.width - OVERLAY_W then
			y = OVERLAY_BOTTOM
		end
		return w.x - p.x + window.width - 40, y - p.y, window.visible,
				window.priority + 1, at.x, at.y
	end
	local lvis, lpri
	local function place()
		local ok, x, y, vis, pri, bx, by = pcall(read)
		if not ok then
			magic.UnsubscribeFromEvent("Update", sub)
			if not gone(b) then b:Remove() end
			return
		end
		if x ~= bx or y ~= by then
			b:SetPosition(x, y)
		end
		if vis ~= lvis then
			lvis = vis
			b.visible = vis
		end
		if pri ~= lpri then
			lpri = pri
			b.priority = pri
		end
	end
	sub = magic.SubscribeToEvent("Update", place)
	place()
	return b
end

function M.safe.show_notice(text, copy, color)
	local t = magic.ui.root:CreateChild("UIElement")
	t.defaultStyle = magic.cache:GetResource("XMLFile", "own:ui_utils/res/style.xml")
	t:SetLayout(magic.LM_HORIZONTAL, 8, magic.IntRect(0, 0, 0, 0))
	t:SetAlignment(HA_CENTER, VA_TOP)
	t:SetPosition(0, 40 + 28 * #notices)
	t.priority = 1000
	local line = t:CreateChild("Text")
	line:SetStyleAuto()
	line.text = tostring(text)
	line.color = magic.Color(M.safe.rgb(color or "error"))
	line:SetTextEffect(magic.TE_SHADOW)
	local b, bt
	if copy then
		b = t:CreateChild("Button")
		b:SetStyleAuto()
		b:SetFocusMode(FM_NOTFOCUSABLE)
		b:SetLayout(LM_VERTICAL, 0, magic.IntRect(6, 2, 6, 2))
		bt = b:CreateChild("Text")
		bt:SetStyleAuto()
		bt.text = "Copy"
	end
	local n = {element = t,
			until_us = buildat.get_time_us() + (copy and 20000000 or 6000000)}
	notices[#notices + 1] = n
	if b then
		magic.SubscribeToEvent(b, "Released", function()
			M.safe.copy(copy, function(ok)
				if not n.gone then
					bt.text = ok and "Copied" or "Copy"
				end
			end)
		end)
		magic.SubscribeToEvent(b, "HoverBegin", function() n.held = true end)
		magic.SubscribeToEvent(b, "HoverEnd", function() n.held = false end)
	end
	buildat.redraw() -- (its Update asks for the frame it goes at)
	if #notices == 1 then
		local sub
		sub = magic.SubscribeToEvent("Update", function()
			local now = buildat.get_time_us()
			local kept = {}
			for _, n in ipairs(notices) do
				if n.held then
					n.until_us = math.max(n.until_us, now + 2000000)
				end
				if now >= n.until_us then
					n.element:Remove()
					n.gone = true
				else
					kept[#kept + 1] = n
					buildat.redraw(n.until_us) -- (where the game idles)
				end
			end
			notices = kept
			if #notices == 0 then
				magic.UnsubscribeFromEvent("Update", sub)
			end
		end)
	end
end

-- **Mouse look** ([WEB_MOUSE_CAPTURE], user, 2026-10-28: demo_aggregate
-- in Firefox could not look): natively a hidden cursor is all it takes;
-- a browser turns a view only while it holds the pointer, which Urho3D
-- asks for with MM_RELATIVE and the browser grants for a click or a key
-- and lets go of on its own (Escape, a window switch). Then a "Click to
-- continue" comes up over the game, as skeldat's and builtin/luanti's
-- pause menus do ([SKELDAT_WEB_LOCK_LOST]): at once for a lock held and
-- lost, in 0.5 s for one asked for and not given. Its click asks again.
-- Per app session: the anchor goes with the app's UI when it is left.
local look = {on = false, paused = false, was = false, t = 0,
		lost_us = nil, anchor = nil, overlay = nil, sub = nil, on_pause = nil}
-- [WEB_LOCKED_CLICKS_ACCOUNTS] **Windows that want clicks**: while one is
-- up the pointer is the screen's (builtin/accounts' Server window frees
-- it); a game's mouse look neither turns nor pauses for the lock let go,
-- and takes the pointer back once the last one is gone.
--   ui_utils.wants_clicks(window)   while the window is there
--   ui_utils.clicks_wanted() -> whether one is up
-- The client's own screens over a game count while they are on the stack
-- ([WB_NET_DIALOG_CLICK]: a Kit editor's click on the network dialog went
-- into its crosshair):
--   ui_utils.client_screen(root)   trusted: a root uistack.main pushed
local click_windows = {}
local client_screens = {}
function M.client_screen(root)
	client_screens[#client_screens + 1] = root
end
function M.safe.wants_clicks(window)
	click_windows[#click_windows + 1] = window
end

-- [UI_MODAL_DIM] **A menu the user is not to click off shades the rest**
-- (the user, 2026-11-21): a dialog, a context menu, a window a game opened,
-- whose click off it closes it or is eaten; not a panel beside the work, nor
-- a tooltip. The Window draws the shade itself (buildat's Urho3D
-- Window.cpp), over the whole root just before the window, so it is under
-- the window and over everything drawn before it, goes with the window
-- (hidden or removed), follows the root's size and the UI fit, and takes
-- no clicks. DIM_ALPHA: plain to see, what is under it still legible.
--   ui_utils.dim_behind(window, name)   window: a Window; name: logged
local DIM_ALPHA = 0.4
function M.safe.dim_behind(window, name)
	window.modalShadeColor = magic.Color(0, 0, 0, DIM_ALPHA)
	log:info("dim behind: " .. tostring(name))
end
local function client_screen_up()
	-- Off the stack, a client screen is gone for good
	local up = {}
	for _, e in ipairs(uistack.main.stack) do
		up[e] = true
	end
	for i = #client_screens, 1, -1 do
		if not up[client_screens[i]] then
			table.remove(client_screens, i)
		end
	end
	return #client_screens > 0
end
function M.safe.clicks_wanted()
	if client_screen_up() then
		return true
	end
	for i = #click_windows, 1, -1 do
		local ok, shown = pcall(function() return click_windows[i].visible end)
		if not ok then
			table.remove(click_windows, i)
		elseif shown then
			return true
		end
	end
	return false
end
local look_web = buildat.get_env("BUILDAT_PAGE_HTTPS") ~= nil and
		buildat.get_env("BUILDAT_TOUCH") ~= "1"
local function drop_overlay()
	if look.overlay and not gone(look.overlay) then
		look.overlay:Remove()
	end
	look.overlay = nil
end
local function look_resume()
	look.paused, look.was, look.t, look.moved = false, true, 0, false
	drop_overlay()
	magic.input:SetMouseVisible(false, "mouse look continued")
	log:info("mouse look: continued")
end
local function look_pause(why)
	look.paused, look.was, look.t, look.moved = true, false, 0, false
	look.lost_us = why == "lost" and buildat.get_time_us() or nil
	log:info("mouse look: paused, the pointer lock " .. why)
	magic.input:SetMouseVisible(true, "the pointer lock " .. why)
	-- Absolute until the click, so a leave from here leaves no lock asked
	magic.input:SetMouseMode(magic.MM_ABSOLUTE)
	if look.on_pause then
		-- The app's own pause, which turns the look back on to continue
		look.on, look.paused = false, false
		local ok, err = pcall(look.on_pause, why)
		if not ok then
			log:error("mouse_look's on_pause: " .. tostring(err))
		end
		return
	end
	local t = magic.ui.root:CreateChild("Text")
	t.defaultStyle = magic.cache:GetResource("XMLFile", "own:ui_utils/res/style.xml")
	t:SetStyleAuto()
	t:SetFontSize(32)
	t:SetTextEffect(magic.TE_SHADOW)
	t:SetAlignment(HA_CENTER, VA_CENTER)
	t.priority = 1000
	t.text = "Click to continue"
	look.overlay = t
end
local function look_update(_, d)
	if look.anchor and gone(look.anchor) then
		-- The app was left, maybe with the lock held (a leave by the server)
		if look.on then
			magic.input:SetMouseMode(magic.MM_ABSOLUTE)
		end
		look.on, look.paused, look.anchor, look.overlay = false, false, nil, nil
		return
	end
	if not look.on then
		return
	end
	-- A window that wants clicks has the pointer: no pause for the lock it
	-- let go; after it, the lock asked for again (the rule below if the
	-- browser does not give it)
	if M.safe.clicks_wanted() then
		look.yielded, look.was, look.t = true, false, 0
		return
	elseif look.yielded then
		look.yielded = false
		if not look.paused then
			magic.input:SetMouseVisible(false, "mouse look after a window")
			magic.input:SetMouseMode(magic.MM_RELATIVE)
		end
	end
	local held = magic.input:IsMouseLocked()
	if look.paused then
		if held then
			look_resume()
		end
	elseif held then
		look.was, look.t = true, 0
	else
		look.t = look.t + d:GetFloat("TimeStep")
		if look.was or look.t > 0.5 then
			look_pause(look.was and "lost" or "not given")
		end
	end
end
-- mouse_look(on[, on_pause]): the mouse turns the view (the cursor hidden;
-- on the web the pointer lock asked for), or not (the cursor shown).
-- on_pause(why), if given, is called instead of the "Click to continue"
-- with the look turned off: the app's pause menu, whose continue is
-- mouse_look(true, on_pause) again from its click
function M.safe.mouse_look(on, on_pause)
	on = on and true or false
	if on_pause ~= nil and type(on_pause) ~= "function" then
		error("mouse_look: on_pause is not a function", 2)
	end
	look.on_pause = on_pause
	magic.input:SetMouseVisible(not on, on and "mouse look" or "mouse look off")
	if not look_web then
		return
	end
	if on and (not look.anchor or gone(look.anchor)) then
		look.anchor = magic.ui.root:CreateChild("UIElement")
		look.anchor:SetName("mouse_look_anchor")
	end
	if not look.sub then
		look.sub = magic.SubscribeToEvent("Update", look_update)
		magic.SubscribeToEvent("MouseButtonDown", function()
			if look.on and look.paused and not M.safe.clicks_wanted() then
				magic.input:SetMouseMode(magic.MM_RELATIVE)
			end
		end)
	end
	drop_overlay()
	look.on, look.paused, look.was, look.t, look.moved = on, false, false, 0, false
	magic.input:SetMouseMode(on and magic.MM_RELATIVE or magic.MM_ABSOLUTE)
end
-- mouse_look_move() -> dx, dy: GetMouseMove()'s, nought while paused
function M.safe.mouse_look_move()
	local m = magic.input:GetMouseMove()
	if look.paused or M.safe.clicks_wanted() then
		return 0, 0
	end
	-- Once a look, for a check to wait for
	if look_web and look.on and not look.moved and (m.x ~= 0 or m.y ~= 0) then
		look.moved = true
		log:info("mouse look: turning")
	end
	return m.x, m.y
end
-- mouse_look_paused() -> whether the "Click to continue" is up: a click
-- then is its own and not the game's
function M.safe.mouse_look_paused()
	return look.paused
end
-- mouse_look_escape() -> whether this Escape was the browser's letting go
-- of the pointer (Urho3D hands the game the Escape the browser kept): the
-- game's Escape then does nothing, as the pause is up
function M.safe.mouse_look_escape()
	if look.on and not look.paused and look.was and
			not magic.input:IsMouseLocked() then
		look_pause("lost")
	end
	-- An app's own pause opened for it: ignored then too
	if look.lost_us and buildat.get_time_us() - look.lost_us < 500000 then
		look.lost_us = nil
		return true
	end
	return false
end

-- **A way back to the menu** (user, 2026-10-06): a "Menu" button in the
-- bottom right corner of parent, for a launch UI with no menu of its own
-- to switch from (the console, the room). It switches to launch_menu;
-- before(), if given, runs first, for one that has to take its own
-- screen down, and opts go to set_launch_ui ({close = true}). Returns
-- the button, whose visible the caller may set.
function M.safe.menu_button(parent, before, opts)
	local box = parent:CreateChild("UIElement")
	box.defaultStyle = magic.cache:GetResource("XMLFile",
			"own:ui_utils/res/style.xml")
	box:SetAlignment(HA_RIGHT, magic.VA_BOTTOM)
	box:SetFixedSize(80, 30)
	box:SetPosition(-10, -10)
	box.priority = 950
	local b = box:CreateChild("Button")
	b:SetStyleAuto()
	b:SetName("Button")
	b:SetFixedSize(80, 30)
	b:SetLayout(LM_VERTICAL, 0, magic.IntRect(0, 0, 0, 0))
	-- A click's, not the keyboard's: Tab in the console cycles its
	-- fields, and Enter on this would leave it
	b:SetFocusMode(FM_NOTFOCUSABLE)
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	t.text = "Menu"
	t:SetTextAlignment(HA_CENTER)
	magic.SubscribeToEvent(b, "Released", function()
		if before then before() end
		local ok, why = (buildat.safe or buildat).set_launch_ui(
				"launch_menu", opts)
		if not ok then
			log:warning("menu_button: " .. tostring(why))
			M.safe.show_message_dialog(tostring(why))
		end
	end)
	return box
end

-- A local server that died ([START_PROGRESS]): the last lines of its log
-- and where the whole of it is, so a crash's backtrace is on the screen
-- and not just gone; on_close runs when the dialog is closed. Logged as
-- "dead server shown", which checks wait for. launch_menu's and
-- launch_world's.
function M.safe.show_dead_server(title, on_close)
	local path, tail = (buildat.safe or buildat).local_server_log_tail(20)
	M.safe.show_message_dialog(title .. "\n\n" .. tail ..
			"\nThe full log is at " .. path, on_close)
	log:info("dead server shown: " .. title)
end

-- copy, if given, is put on the clipboard by a "Copy" button above "Ok"
-- ([LOG_REACH]: a caught error's full text); written only, on the user's
-- own click, as SetClipboardText is
function M.safe.show_message_dialog(message, on_close, copy)
	-- Don't stack multiple dialogs
	if message_handle then
		-- **A dialog can go without being closed** (2026-09-25): a
		-- sandbox reset, or a stack popped from elsewhere, takes its
		-- elements with it and leaves this handle pointing at a removed
		-- Text -- which raises on the next append, in trusted code,
		-- where it ends the client. Then it is not a dialog to add to,
		-- and a new one is drawn instead.
		if pcall(message_handle.append, message) then
			-- The newest caller is the one whose message is at the
			-- bottom of the dialog, so its on_close is the one that runs
			message_handle.on_close = on_close or message_handle.on_close
			if copy and message_handle.copy then
				message_handle.copy = message_handle.copy .. "\n" .. tostring(copy)
			end
			return
		end
		log:warning("show_message_dialog: the last dialog is gone; a new one")
		message_handle = nil
	end

	local root = uistack.main:push({desc="show_message_dialog"})

	local style = magic.cache:GetResource("XMLFile", "own:ui_utils/res/style.xml")
	root.defaultStyle = style

	local window = root:CreateChild("Window")
	window:SetStyleAuto()
	window:SetName("show_message_dialog window")
	window:SetLayout(LM_VERTICAL, 10, magic.IntRect(10, 10, 10, 10))
	window:SetAlignment(HA_LEFT, VA_CENTER)
	M.safe.dim_behind(window, "message dialog")

	local message_text = window:CreateChild("Text")
	message_text:SetName("message_text")
	message_text:SetStyleAuto()
	message_text.text = message
	message_text:SetTextAlignment(HA_LEFT)

	-- The window is as wide as the widest line: the style gives it a width of
	-- its own and a message longer than that is otherwise cut off. A Text
	-- knows how wide it turned out once it has text and a font.
	local function fit_window()
		-- No wider than the screen ([UI_SERVER_NARROW]: a log's line ran
		-- off a phone's): a longer line wraps
		local most = magic.ui.root.width - 60
		if message_text.width > most then
			message_text:SetWordwrap(true)
			message_text:SetFixedWidth(most)
		end
		-- The text's own width plus the window's layout border and the frame
		-- its style draws
		local wanted = message_text.width + 40
		if wanted > window.minWidth then
			window.minWidth = wanted
		end
	end
	fit_window()

	local copy_button, copy_text
	if copy then
		copy_button = window:CreateChild("Button")
		copy_button:SetStyleAuto()
		copy_button:SetName("Button")
		copy_button:SetLayout(LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
		copy_button.minHeight = 20
		copy_text = copy_button:CreateChild("Text")
		copy_text:SetName("ButtonText")
		copy_text:SetStyleAuto()
		copy_text.text = "Copy"
		copy_text:SetTextAlignment(HA_CENTER)
	end

	local ok_button = window:CreateChild("Button")
	ok_button:SetStyle("PrimaryButton")
	ok_button:SetName("Button")
	ok_button:SetLayout(LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
	ok_button.minHeight = 20
	local ok_button_text = ok_button:CreateChild("Text")
	ok_button_text:SetName("ButtonText")
	ok_button_text:SetStyleAuto()
	ok_button_text.text = "Ok"
	ok_button_text:SetTextAlignment(HA_CENTER)

	message_handle = {
		append = function(text)
			if #message_text.text < 1000 then
				message_text.text = message_text.text.."\n"..text
				fit_window()
			end
		end,
		on_close = on_close,
		copy = copy and tostring(copy),
	}

	local function close()
		local closed = message_handle
		uistack.main:pop(root)
		message_handle = nil
		if closed and closed.on_close then
			closed.on_close()
		end
	end

	-- The menu's keys: Enter, and Escape on the "Ok" that is the way back
	local items = {{ok_button, function()
		log:info("show_message_dialog: closed")
		close()
	end}}
	if copy_button then
		table.insert(items, 1, {copy_button, function()
			local mine = message_handle
			M.safe.copy(mine.copy, function(ok)
				if message_handle == mine then
					copy_text.text = ok and "Copied" or "Copy"
				end
			end)
		end})
	end
	M.safe.bind_button_menu(root, items)
	ok_button:SetFocus(true)
end

-- yes_label is the first button's, "Yes" when absent ([DELETE_WORDING]:
-- it was "Force kill", its first user's, and a deletion asked that);
-- no_label the second's, "Cancel" when absent
-- options: yes_focused (yes has the focus, not Cancel), yes_key (a key that
-- answers yes, as the quit dialog's Q), also = {label, fn} (a third button
-- between the two, [WORLD_MENU_TRASH]'s)
function M.safe.show_confirm_dialog(message, on_yes, on_no, yes_label, no_label, options)
	options = options or {}
	local root = uistack.main:push({desc="show_confirm_dialog"})
	-- Over a window outside the stack (a page window's 100)
	if options.priority then
		root.priority = options.priority
	end

	local style = magic.cache:GetResource("XMLFile", "own:ui_utils/res/style.xml")
	root.defaultStyle = style

	local window = root:CreateChild("Window")
	window:SetStyleAuto()
	window:SetLayout(LM_VERTICAL, 10, magic.IntRect(10, 10, 10, 10))
	window:SetAlignment(HA_LEFT, VA_CENTER)
	M.safe.dim_behind(window, "confirm dialog")

	local message_text = window:CreateChild("Text")
	message_text:SetStyleAuto()
	message_text.text = message
	-- No wider than the screen ([UI_SERVER_NARROW]): a longer line wraps
	if message_text.width > magic.ui.root.width - 60 then
		message_text:SetWordwrap(true)
		message_text:SetFixedWidth(magic.ui.root.width - 60)
	end

	local function finish(yes)
		uistack.main:pop(root)
		if yes then
			if on_yes then on_yes() end
		else
			if on_no then on_no() end
		end
	end

	local yes_button = window:CreateChild("Button")
	yes_button:SetName("Button")
	yes_button:SetStyle("PrimaryButton")
	yes_button:SetLayout(LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
	yes_button.minHeight = 20
	local yes_text = yes_button:CreateChild("Text")
	yes_text:SetName("ButtonText")
	yes_text:SetStyleAuto()
	yes_text.text = yes_label or "Yes"
	yes_text:SetTextAlignment(HA_CENTER)

	local also_button
	if options.also then
		also_button = window:CreateChild("Button")
		also_button:SetName("Button")
		also_button:SetStyleAuto()
		also_button:SetLayout(LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
		also_button.minHeight = 20
		local t = also_button:CreateChild("Text")
		t:SetName("ButtonText")
		t:SetStyleAuto()
		t.text = options.also[1]
		t:SetTextAlignment(HA_CENTER)
	end

	local no_button = window:CreateChild("Button")
	no_button:SetName("Button")
	no_button:SetStyleAuto()
	no_button:SetLayout(LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
	no_button.minHeight = 20
	local no_text = no_button:CreateChild("Text")
	no_text:SetName("ButtonText")
	no_text:SetStyleAuto()
	no_text.text = no_label or "Cancel"
	no_text:SetTextAlignment(HA_CENTER)

	-- The menu's keys ([MENU_KEYS]): the arrows, Enter, and
	-- Escape on "Cancel", the way back
	local items = {{yes_button, function() finish(true) end}}
	if also_button then
		items[#items + 1] = {also_button, function()
			uistack.main:pop(root)
			options.also[2]()
		end}
	end
	items[#items + 1] = {no_button, function() finish(false) end}
	M.safe.bind_button_menu(root, items, function(key)
		for _, k in ipairs(options.yes_keys or {options.yes_key}) do
			if key == k then
				finish(true)
				return true
			end
		end
	end)
	if options.yes_focused then
		yes_button:SetFocus(true)
	else
		no_button:SetFocus(true)
	end
	-- What a check waits for
	log:info("confirm dialog: " .. tostring(message))
end

-- A small non-modal notice in the top right corner. It does not take focus and
-- disappears by itself. A second call replaces what is showing.
local notification = nil
local notification_update_subscribed = false

-- Under the Server button at the top right (builtin/accounts'), which it
-- covered ([KIT_EDIT_NOTICE_SERVER]), and Kit's bar, whose end it covered. Each
-- frame: the notice that tells of edit rights comes before the bar it goes under
local load = nil -- the loading screen up, load_open()
local function notification_under_top()
	-- [WEB_LOAD_TIDY] not over a game's cover
	notification.window.visible = not (load and load.cover)
	local root = magic.ui.root
	local foot = 0
	for i = 0, root:GetNumChildren() - 1 do
		-- nil for the client's own hidden UI
		local c = root:GetChild(i)
		if c and c.visible and (c:GetName() == "accounts: server button" or
				c:GetName() == "kit: bar") then
			foot = math.max(foot, c.position.y + c.height)
		end
	end
	local y = foot > 0 and foot + 4 or 0
	if y ~= notification.window.position.y then
		notification.window:SetPosition(0, y)
		log:info(string.format("notification: from y %d, the top's foot at %d",
				y, foot))
	end
end

function M.safe.show_notification(text, duration_s)
	duration_s = duration_s or 2.0

	if notification then
		notification.window:Remove()
		notification = nil
	end

	local window = magic.ui.root:CreateChild("Window")
	window.defaultStyle = magic.cache:GetResource(
			"XMLFile", "own:ui_utils/res/style.xml")
	window:SetStyleAuto()
	window:SetName("show_notification window")
	window:SetLayout(LM_VERTICAL, 0, magic.IntRect(10, 6, 10, 6))
	window:SetFocusMode(FM_NOTFOCUSABLE)
	-- Nor a click: a tap on what is under it (Kit's bar's Palette, put
	-- under it as it went below the Server button) goes there
	window.enabled = false
	-- Over a window clicked to the front (Urho's BringToFront passes over
	-- a disabled one): Workbench's Games list's Export said under it
	window.priority = 1500

	local message_text = window:CreateChild("Text")
	message_text:SetStyleAuto()
	message_text.text = text

	-- Align once the text is in; alignment does not follow a later resize
	window:SetAlignment(HA_RIGHT, VA_TOP)
	notification = {
		window = window,
		end_time_us = buildat.get_time_us() + duration_s * 1000000,
	}
	notification_under_top()
	buildat.redraw() -- (its Update asks for the frame it goes at)

	-- One subscription for the lifetime of the process. Unsubscribing from
	-- inside a handler breaks extension/urho3d's global event multiplexer.
	if not notification_update_subscribed then
		notification_update_subscribed = true
		magic.SubscribeToEvent("Update",
		function(event_type, event_data)
			if notification and buildat.get_time_us() >= notification.end_time_us then
				notification.window:Remove()
				notification = nil
			end
			if notification then
				buildat.redraw(notification.end_time_us)
				notification_under_top()
			end
		end)
	end
end

-- A game left (__buildat_reset_sandbox()): its elements and handlers are gone,
-- this one's window and Update with them. Kept, a rejoin within its seconds
-- raised on the removed window, and no later one went by itself
function M.forget_notification()
	notification = nil
	notification_update_subscribed = false
end

-- What it says no longer holds (a hint to do what was just done)
function M.safe.close_notification()
	if notification then
		notification.window:Remove()
		notification = nil
	end
end

-- The half of `event scan` that reads the UI ([SCAN_EVENT], [FIRST_RUN]):
-- every element under one, with its kind, its rectangle in window pixels
-- and its text or image, one line each under the label. A form in the
-- world and a menu screen give the same lines, so a driver reads both
-- the same way.
--
-- Every rectangle is in window pixels, the coordinates mouse_pos takes:
-- Urho's UI is laid out in its own units, the window's pixels over
-- ui:GetScale(), and one conversion here beats every reader knowing
-- which space a line is in. Clipped to the window, so that the centre of
-- what is left is a valid mouse position.
function M.safe.scan_pixels(x, y, w, h)
	-- The frame's pixels over the root's units: the logical frame in
	-- a scripted client, whatever the window is ([SEQ_FIXED_SIZE])
	local ww, wh = buildat.logical_size()
	local k = ww / math.max(1, magic.ui.root.width)
	local x0 = math.max(0, math.floor(x * k))
	local y0 = math.max(0, math.floor(y * k))
	local x1 = math.min(ww, math.floor((x + w) * k))
	local y1 = math.min(wh, math.floor((y + h) * k))
	return x0, y0, math.max(0, x1 - x0), math.max(0, y1 - y0)
end

function M.safe.scan_ui(label, element, depth, out)
	local ok, n = pcall(function() return element:GetNumChildren() end)
	if not ok then
		return
	end
	for i = 0, n - 1 do
		local child = element:GetChild(i)
		if child then
			local kind = child:GetTypeName()
			local at = child.screenPosition
			local x, y, w, h = M.safe.scan_pixels(at.x, at.y, child.width, child.height)
			local line = string.format("scan %s: ui %s%s at %d,%d size %dx%d",
					label, string.rep("  ", depth), kind, x, y, w, h)
			if kind == "Text" or kind == "LineEdit" then
				local okt, text = pcall(function()
					return child.GetText and child:GetText() or child.text
				end)
				if okt and text then
					line = line .. " text " .. dump(text)
				end
				-- A field's cursor and its selection ([TEXT_KEYS])
				local okc, c = pcall(function()
					return kind == "LineEdit" and child.cursorPosition or nil
				end)
				if okc and c then
					line = line .. " cursor " .. c
				end
				local oks, from, n = pcall(function()
					return child.selectionStart, child.selectionLength
				end)
				if kind == "Text" and oks and n and n > 0 then
					line = line .. " selection " .. from .. "+" .. n
				end
			end
			if kind == "BorderImage" or kind == "Sprite" or
					kind == "Button" then
				local okt, name = pcall(function()
					local tex = child.texture
					return tex and tex.name or nil
				end)
				if okt and name and name ~= "" then
					line = line .. " image " .. dump(name)
				-- No texture reads as a nil the sandbox refuses: no image
				-- (a close_glyph's button)
				elseif not okt and not tostring(name):find(
						'Disallowed type: "nil"', 1, true) then
					line = line .. " image ? (" .. tostring(name) .. ")"
				end
			end
			if child.visible == false then
				line = line .. " hidden"
			end
			-- [UI_MODAL_DIM] dim_behind's shade under it
			if kind == "Window" and select(2, pcall(function()
						return child.modalShadeColor.a > 0 end)) == true then
				line = line .. " dimmed"
			end
			-- What draws over what among siblings
			if child.priority ~= 0 then
				line = line .. " priority " .. child.priority
			end
			out[#out + 1] = line
			M.safe.scan_ui(label, child, depth + 1, out)
		end
	end
end

--
-- The loading screen ([JOIN_STRIPES], user 2026-10-12)
--
-- Buildat's dark colour over the window and two stripes: the line in amber
-- across the width, and under it, a line's height lower and 1.5 times as
-- tall, the last thing that came, its icon and name in cyan (a file
-- browser's entry), the pair centred. The client opens it at a join's
-- first announce of files (__buildat_join_screen) and says what the wait
-- is at; a game's code takes the one that is up with load_screen() and
-- goes on with its own lines and picture, so there is no frame between
-- the two. One nobody took closes when the game's scripts have run, but
-- one kept over the game's own load (load_cover()) when that is over.
-- **The page's stripes** (src/client/web/index.html) are at the same
-- places and sizes: what fit() does here, its stripes() does there.
local BRAND_PAGE = {0x1b / 255, 0x1b / 255, 0x22 / 255}
-- The glyphs, 16x16 pixel art: nothing a game must have, and no font
-- has them. index.html draws the same rows.
local GLYPHS = {
	note = {
		"................", "......#########.", "......#########.",
		"......##.....##.", "......##.....##.", "......##.....##.",
		"......##.....##.", "......##.....##.", "......##.....##.",
		"......##.....##.", "...####...#####.", "..#####..######.",
		"..#####..######.", "...###....####..", "................",
		"................"},
	cube = {
		"................", "......#########.", ".....#.......##.",
		"....#.......#.#.", "...#.......#..#.", "..#########...#.",
		"..#.......#...#.", "..#.......#...#.", "..#.......#...#.",
		"..#.......#...#.", "..#.......#..#..", "..#.......#.#...",
		"..#.......##....", "..#########.....", "................",
		"................"},
	page = {
		"................", "...#######......", "...#.....##.....",
		"...#.....#.#....", "...#.....####...", "...#........#...",
		"...#.####...#...", "...#........#...", "...#.#####..#...",
		"...#........#...", "...#.####...#...", "...#........#...",
		"...#.#####..#...", "...#........#...", "...##########...",
		"................"},
	globe = {
		"................", "......####......", "....##.##.##....",
		"...#..#..#..#...", "..#..#....#..#..", "..#..#....#..#..",
		".##############.", ".#...#....#...#.", ".#...#....#...#.",
		".##############.", "..#..#....#..#..", "..#..#....#..#..",
		"...#..#..#..#...", "....##.##.##....", "......####......",
		"................"},
}
-- **Made in memory, never a file** ([TRUSTED_SCREENS_REST]): a name
-- such as load_glyphs/page.png would be a served file's while connected.
-- The cache holds each under a name the sandbox cannot add (its own are
-- under generated/), which keeps the texture alive.
local glyphs = {}
local function glyph(name)
	if not glyphs[name] then
		local img = magic.Image:new()
		img:SetSize(16, 16, 4)
		for y, row in ipairs(GLYPHS[name]) do
			for x = 1, #row do
				img:SetPixel(x - 1, y - 1, magic.Color(1, 1, 1,
						row:sub(x, x) == "#" and 1 or 0))
			end
		end
		local tex = magic.Texture2D:new()
		tex:SetData(img)
		magic.cache:AddManualResource(tex, "ui_utils/load_glyph/" .. name)
		glyphs[name] = tex
	end
	return glyphs[name]
end

local function load_fit(s)
	local w, h = magic.ui.root.width, magic.ui.root.height
	s.screen:SetFixedSize(w, h)
	-- The F5 info's size (user 2026-10-12), which fits a narrow window
	local size = 13
	if not s.font then
		s.font = magic.cache:GetResource("Font", "own:" .. buildat.font_mono)
		s.text:SetFont(s.font, size)
		s.name:SetFont(s.font, size)
	end
	-- Stripe one right above the gap, which is a line's height centred on
	-- the screen, and stripe two right below it, 1.5 times as tall
	local lh = s.text.height > 0 and s.text.height or size
	local h1 = lh + math.floor(size / 2)
	local h2 = math.floor(h1 * 1.5)
	local top = math.floor(h / 2 - lh / 2) - h1
	s.box.visible = s.text.text ~= ""
	s.box:SetFixedSize(w, h1)
	s.box:SetPosition(0, top)
	-- [WEB_LOAD_TIDY] The join's way so far, filling stripe one: on to the
	-- phase's place, then on slowly, never back
	s.bar.visible = s.at_part ~= nil and not s.taken
	if s.bar.visible then
		local now = buildat.get_time_us() / 1e6
		local goal = s.at_part + 0.08 * (1 - math.exp((s.part_t - now) / 2))
		local k = 1 - math.exp((s.bar_t - now) * 8)
		s.bar_t = now
		s.bar_at = math.max(s.bar_at, s.bar_at + (goal - s.bar_at) * k)
		s.bar:SetFixedSize(math.floor(w * s.bar_at), h1)
	end
	s.last:SetFixedSize(w, h2)
	s.last:SetPosition(0, top + h1 + lh)
	-- [SKELDAT_MAKING_MAP] The backdrop fitted whole and centred, seen in
	-- the gap between the stripes (the user's, 2026-10-18)
	local b = s.back
	if b and b.tex.width > 0 and b.tex.height > 0 then
		local k = math.min(w / b.tex.width, h / b.tex.height)
		b.el:SetFixedSize(math.floor(b.tex.width * k), math.floor(b.tex.height * k))
		b.el.imageRect = magic.IntRect(0, 0, b.tex.width, b.tex.height)
	end
	-- The icon as tall as the stripe allows; a picture kept to its
	-- proportions in that square
	local side = h2 - math.floor(size / 2)
	local iw, ih = side, side
	local tex = s.icon_tex
	if tex and tex.width > 0 and tex.height > 0 then
		local k = side / math.max(tex.width, tex.height)
		iw, ih = math.floor(tex.width * k + 0.5), math.floor(tex.height * k + 0.5)
		s.icon.imageRect = magic.IntRect(0, 0, tex.width, tex.height)
	end
	s.icon:SetFixedSize(iw, ih)
	s.icon:SetPosition(math.floor((side - iw) / 2), 0)
	s.name:SetPosition(side + math.floor(size / 2), 0)
	s.pair:SetFixedSize(side + math.floor(size / 2) + s.name.width, h2)
	-- **Not larger than the window** ([LOADING_PIC_FIT], user 2026-10-11):
	-- the client's fit lowers the UI scale for an element past the root,
	-- so the element is the root's size and its imageRect the centred
	-- part of the picture in the root's proportions
	local p = s.pic
	if p then
		local k = math.max(w / p.w, h / p.h)
		local cw, ch = w / k, h / k
		local x0, y0 = math.floor((p.w - cw) / 2), math.floor((p.h - ch) / 2)
		p.el:SetFixedSize(w, h)
		p.el.imageRect = magic.IntRect(x0, y0, x0 + math.floor(cw + 0.5),
				y0 + math.floor(ch + 0.5))
	end
end

local function load_open()
	local s = {}
	-- Under all else on the UI, so a game's chat and pause menu are over it
	-- simplified: the scene is still rendered under the screen
	-- (named for a scripted click, which waits under load_cover()'s cover)
	s.screen = magic.ui.root:CreateChild("BorderImage", "load_cover")
	s.screen.priority = -100
	s.screen.color = magic.Color(0x15 / 255, 0x15 / 255, 0x1a / 255)
	s.box = s.screen:CreateChild("BorderImage")
	s.box.color = magic.Color(unpack(BRAND_PAGE))
	s.box.priority = 1
	s.bar = s.box:CreateChild("BorderImage")
	s.bar.color = magic.Color(0x40 / 255, 0x2e / 255, 0x18 / 255)
	s.bar.priority = -1
	s.bar.visible = false
	s.text = s.box:CreateChild("Text")
	s.text:SetAlignment(HA_CENTER, VA_CENTER)
	s.text:SetColor(magic.Color(unpack(colors.main)))
	s.last = s.screen:CreateChild("BorderImage")
	s.last.color = magic.Color(unpack(BRAND_PAGE))
	s.last.priority = 1
	s.last.visible = false
	s.pair = s.last:CreateChild("UIElement")
	s.pair:SetAlignment(HA_CENTER, VA_CENTER)
	s.icon = s.pair:CreateChild("BorderImage")
	s.icon.verticalAlignment = VA_CENTER
	s.name = s.pair:CreateChild("Text")
	s.name.verticalAlignment = VA_CENTER
	s.name:SetColor(magic.Color(unpack(colors.focus)))
	s.update = magic.SubscribeToEvent("Update", function()
		load_fit(s)
	end)
	local api = {}
	-- line(text): stripe one
	function api.line(text)
		s.text:SetText(text)
		load_fit(s)
	end
	-- wait_line(what[, phase[, no_mb]]) -> "what -- X MB, Y KB/s... n s":
	-- the bytes read since the connect (unless no_mb), their rate since
	-- the last call, and the seconds since the phase (what, unless given)
	-- began; "Waiting for the server... n s" when nothing came for 10 s
	-- ([JOIN_PROGRESS])
	-- simplified: no total; the server learns a node's size only as it
	-- sends it
	function api.wait_line(what, phase, no_mb)
		phase = phase or what
		local now = buildat.get_time_us() / 1e6
		if s.phase ~= phase then
			s.phase, s.phase_t, s.at = phase, now, nil
		end
		local secs = math.floor(now - s.phase_t)
		local got, quiet = (buildat.received or function() end)()
		if not got then
			return string.format("%s... %d s", what, secs)
		end
		-- The rate from the line before: the first would count what came
		-- before the phase
		local rate = s.at and now > s.at and (got - s.got) / (now - s.at)
		s.got, s.at = got, now
		if quiet and quiet >= 10 then
			return string.format("Waiting for the server... %d s", quiet)
		end
		local mb = not no_mb and string.format("%.1f MB", got / 1e6)
		rate = rate and string.format("%d KB/s", rate / 1000)
		local parts = (mb and rate) and mb .. ", " .. rate or mb or rate
		return string.format("%s%s... %d s", what,
				parts and " -- " .. parts or "", secs)
	end
	-- arrival() -> kind, name: stripe two from what came last
	-- (last_arrival()), or what is coming when nothing whole came for
	-- half a second ([LOAD_IN_FLIGHT]); nil before anything
	function api.arrival()
		local a = (buildat.last_arrival or function() end)()
		if not a then
			return nil
		end
		local f = buildat.get_time_us() - a.t > 500000 and
				buildat.in_flight and buildat.in_flight()
		if f then
			a = {kind = "flight", name = f.name, have = f.have, size = f.size}
		end
		local tex, name = nil, nil
		if a.kind == "file" then
			name = a.name
			local ext = (a.name:match("%.(%w+)$") or ""):lower()
			if ext == "png" then
				tex = magic.cache:GetResource("Texture2D", a.name)
			end
			tex = tex or glyph(ext == "ogg" and "note" or
					(ext == "obj" or ext == "b3d" or ext == "x") and "cube" or
					"page")
		elseif a.kind == "chunk" then
			name = string.format("chunk %d, %d, %d", a.x, a.y, a.z)
			tex = glyph("globe")
		elseif a.kind == "flight" then
			name = string.format("%s  %.1f of %.1f MB",
					a.name ~= "" and a.name or "?", a.have / 1e6, a.size / 1e6)
			tex = glyph("page")
		else
			name = a.what
			tex = glyph("page")
		end
		if tex then
			tex.filterMode = magic.FILTER_NEAREST
			s.icon.texture = tex
		end
		-- Kept beside: the sandbox's texture getter raises on none
		s.icon_tex = tex
		s.name:SetText(name)
		s.last.visible = true
		load_fit(s)
		return a.kind, name
	end
	-- stage(text): stripe two as a line of its own, with the page glyph
	-- ([START_STRIPES_ETA]: the launcher's start, the server's stage)
	function api.stage(text, icon)
		local tex = glyph(icon or "page")
		if tex then
			tex.filterMode = magic.FILTER_NEAREST
			s.icon.texture = tex
		end
		s.icon_tex = tex
		s.name:SetText(text)
		s.last.visible = true
		load_fit(s)
	end
	-- release(): no longer taken, so the next join's lines are its own
	-- ([START_STRIPES_ETA]: the launcher's start hands it to the join)
	function api.release()
		s.taken = false
		log:info("load screen: released")
	end
	-- picture(data) -> w, h, or nil and why: a PNG or JPEG over the dark,
	-- scaled to cover and centred, under the stripes. Decoded once into a
	-- texture, no file ([LOADING_PIC_DECODE]).
	function api.picture(data)
		local img = magic.Image:new()
		if not magic.image_load_data(img, data, 4096) then
			-- An iPhone's own PNG (Apple's CgBI) is not read: said so, not
			-- as any picture that does not decode
			if data:sub(1, 4) == "\137PNG" and data:sub(13, 16) == "CgBI" then
				return nil, "an iPhone PNG (Apple's CgBI), which cannot be " ..
						"read here: save it again as a plain PNG or a JPEG"
			end
			return nil, #data .. " bytes, not a PNG or JPEG of at most 4096 " ..
					"pixels a side"
		end
		local tex = magic.Texture2D:new()
		tex:SetData(img)
		if s.pic then
			s.pic.el:Remove()
		end
		local el = s.screen:CreateChild("BorderImage")
		el.texture = tex
		el:SetAlignment(HA_CENTER, VA_CENTER)
		s.pic = {el = el, w = img.width, h = img.height, tex = tex}
		load_fit(s)
		return img.width, img.height
	end
	-- backdrop(tex) ([SKELDAT_MAKING_MAP]): a texture the game owns and
	-- writes, over the dark and under the stripes, fitted whole (not
	-- covered as picture()'s), centred, its pixels kept square; nil
	-- takes it off
	function api.backdrop(tex)
		-- Nothing on a screen closed meanwhile (world_menu's wait goes
		-- before an app's "off" comes)
		if load ~= s or (s.back and s.back.tex == tex) then
			return
		end
		if s.back then
			s.back.el:Remove()
			s.back = nil
		end
		if tex then
			tex.filterMode = magic.FILTER_NEAREST
			local el = s.screen:CreateChild("BorderImage")
			el.texture = tex
			el:SetAlignment(HA_CENTER, VA_CENTER)
			s.back = {el = el, tex = tex}
		end
		load_fit(s)
	end
	function api.close()
		if load ~= s then
			return
		end
		load = nil
		magic.UnsubscribeFromEvent("Update", s.update)
		s.screen:Remove()
		log:info("load screen: closed")
	end
	s.api = api
	load_fit(s)
	return s
end

-- load_screen() -> the loading screen up, taken over: {line, wait_line,
-- arrival, picture, backdrop, close}; a new one if none is
function M.safe.load_screen()
	if not load then
		load = load_open()
		log:info("load screen: made by the game")
	elseif not load.taken then
		log:info("load screen: taken over by the game")
	end
	load.taken = true
	-- (the game's own picture now: its chat and pause menu are over it)
	load.cover = nil
	load.screen.priority, load.screen.enabled = -100, false
	return load.api
end

-- [WEB_LOAD_TIDY] The join's way: part (0...1) of it is done, of the
-- client's half where the page had the first (its bar stops at a half)
local ON_PAGE = buildat.get_env("BUILDAT_PAGE_HTTPS") ~= nil
local function load_part(part)
	local s, now = load, buildat.get_time_us() / 1e6
	part = ON_PAGE and 0.5 + part / 2 or part
	if not s.at_part then
		s.bar_at, s.bar_t = ON_PAGE and 0.5 or 0, now
	end
	if part ~= s.at_part then
		s.at_part, s.part_t = part, now
	end
end

-- (a view's # is 0, client/sandbox.lua)
local function screens_up()
	local n = 0
	for _ in ipairs(uistack.main.stack) do n = n + 1 end
	return n
end
-- The load_cover() calls of this join that did something; past COVER_CALLS
-- none does, so a script holds no cover up for good. The client's own to
-- set back (client/api.lua's __buildat_join_screen)
M.cover_calls = 0
local COVER_CALLS = 6
local COVER_US = 5000000
-- Why the cover is to go now, nil: not yet. The user is asked something: one
-- of the client's own screens is up (client_screen()), a field has the
-- focus, a page by the keyboard is up (keyboard_page(): the login, the
-- server's window) or a screen came on the UI stack since; or did something,
-- which the game under it has taken
local function cover_over(c)
	local f = magic.ui.focusElement
	if client_screen_up() then
		return "the client asks"
	elseif c.pressed then
		return "the user pressed"
	elseif f and f:GetTypeName() == "LineEdit" or top_page() or
			screens_up() > c.stack then
		return "the user is asked"
	elseif c.whole then
		local ok, is = pcall(c.whole)
		if not ok then
			log:warning("load cover: " .. tostring(is))
		end
		if is or not ok then
			return ok and "whole" or "whole() failed"
		end
	end
	if buildat.get_time_us() > c.till then
		return "not whole in 5 s"
	end
end

for _, event in ipairs({"KeyDown", "TouchBegin", "MouseButtonDown"}) do
	magic.SubscribeToEvent(event, function(_, data)
		if load and load.cover and
				not (event == "KeyDown" and data:GetBool("Repeat")) then
			load.cover.pressed = true
		end
	end)
end

-- The join's own lines, until a game takes the screen
local function join_ticks()
	-- One the launcher's start released ([START_STRIPES_ETA]) is the
	-- join's from here
	if load.join_tick then
		return
	end
	load.join_tick = magic.SubscribeToEvent("Update", function()
		local s = load
		if not s or s.taken then
			return
		end
		local why = s.cover and cover_over(s.cover)
		if why then
			log:info("load cover: gone, " .. why)
			s.api.close()
			return
		end
		local t = buildat.get_time_us()
		if t < (s.join_next or 0) then
			buildat.redraw(s.join_next) -- (over a page that idles already)
			return
		end
		s.join_next = t + 500000
		buildat.redraw(s.join_next)
		-- No MB beside the files: the line fits a phone's 400 pixels
		local line = s.api.wait_line(s.join_what or "Joining",
				s.join_phase, s.join_phase == "files")
		if s.cover then
			line = line:gsub(" %-%- .*%.%.%.", "...")
		end
		-- (calm: the numbers and what came only in a wait that is one)
		local long = t / 1e6 - s.phase_t >= 1
		if not long then
			line = (s.join_what or "Joining") .. "..."
		end
		s.api.line(line)
		local kind, name = nil, nil
		if not s.game and (long or s.last.visible) then
			kind, name = s.api.arrival()
		end
		log:info("join: " .. line .. (kind and " | last " .. kind ..
				" " .. name or ""))
		-- An app with nothing to run on a client: no "done" comes
		local got, quiet = (buildat.received or function() end)()
		if s.join_what == "Joining" and got and (quiet or 0) >= 10 then
			s.api.close()
		end
	end)
	local s = load
	local close = s.api.close
	s.api.close = function()
		magic.UnsubscribeFromEvent("Update", s.join_tick)
		close()
	end
end

-- The client's join ([JOIN_STRIPES]): what = "connect" at the first frame of
-- a client started for a server ([WEB_LOAD_TIDY]), "files" with got of total,
-- "starting" when the scripts are about to run, "done" after they ran
-- (closing a screen the game did not take), "left" on leaving.
-- simplified: said again only every 100 files; the seconds and stripe two
-- by the screen's own half second
function M.safe.join_screen(what, got, total)
	if what == "left" or what == "done" then
		if load and (what == "left" or not load.taken and not load.cover) then
			load.api.close()
		end
		return
	end
	if not load then
		load = load_open()
		log:info("load screen: made for the join")
	end
	join_ticks()
	if what == "connect" then
		load.join_what, load.join_phase = "Joining", nil
		load_part(0)
	elseif what == "files" then
		load.join_what = string.format("Files %d of %d", got, total)
		load.join_phase = "files"
		load_part(0.1 + 0.4 * got / math.max(1, total))
	elseif what == "starting" then
		load.join_what, load.join_phase = "Starting the game", nil
		load_part(0.5)
	end
	load.join_next = 0
end

-- load_cover([whole[, name]]) ([WEB_LOAD_TIDY]): the join's loading screen
-- (a new one if none is up) kept past the game's scripts and over all of the
-- UI, so that a load is one thing and then the whole game: until whole() is
-- true, asked each frame, the user is asked something (a field with the
-- focus, a page of keyboard_page(), a screen on the UI stack) or presses a
-- key or the screen, 5 s after the call at most; the seventh call of a join
-- and later do nothing. name, when known, is the game's on stripe two.
-- Nothing on a screen the game took (load_screen()) nor over a page or one
-- of the client's own screens already up. The world is drawn under it, its
-- shaders ready then.
function M.safe.load_cover(whole, name)
	if whole and type(whole) ~= "function" or name and type(name) ~= "string" then
		error("load_cover: whole is a function and name a string", 2)
	end
	if load and load.taken or client_screen_up() or
			M.cover_calls >= COVER_CALLS then
		return
	end
	if not load then
		if top_page() then -- (the user is asked already)
			return
		end
		load = load_open()
		log:info("load screen: made for the game's cover")
		load.join_what = "Starting the game"
	end
	join_ticks()
	M.cover_calls = M.cover_calls + 1
	local s = load
	s.cover = s.cover or {stack = screens_up()}
	s.cover.whole, s.cover.till = whole, buildat.get_time_us() + COVER_US
	-- (over all of the game's, which safe_classes.lua keeps to 999, and
	-- under the client's own, from 1000; what is under it takes no clicks)
	s.screen.priority, s.screen.enabled = 999, true
	load_part(whole and 0.8 or 0.6)
	if name and name ~= "" then
		s.game = true
		s.api.stage(name, "cube")
	end
	load_fit(s)
end

-- **A form of typed settings** ([APP_REMIX]; Kit's component inspector
-- later): a schema of typed fields -> controls -> values. fields as an
-- app's meta.json "settings" declares them (doc/aitta.txt), values name ->
-- value. A row each: its label and the type's control -- number, text and
-- color an edit checked as it is typed (check_setting), the reason under
-- it; bool a Yes/No choice; choice its choices; texture, model and world a
-- choice of files[type], the names the caller offers. on_change(name,
-- value) on each right value. w: the caller's widgets, so that a trusted
-- page keeps its own fields: {row(parent), label(parent, text, width),
-- text(parent, text, color), warn (a Color), edit(parent, value,
-- on_text(text)), dropdown(parent, choices, current, on_choose)}.
-- simplified: no description shown and no colour swatch; a slider and a
-- picker are the upgrade when the inspector wants them
-- check_setting(field, text) -> the value, or nil and why: what a typed
-- control's text is for its field, as the engine checks a value
-- (check_setting_value in src/impl/aitta.cpp)
function M.safe.check_setting(f, text)
	text = tostring(text)
	if f.type == "number" then
		local x = tonumber(text)
		if not x or x ~= x or x == math.huge or x == -math.huge then
			return nil, "a number"
		elseif f.integer == true and x ~= math.floor(x) then
			return nil, "a whole number"
		elseif tonumber(f.min) and x < tonumber(f.min) then
			return nil, "at least " .. tostring(f.min)
		elseif tonumber(f.max) and x > tonumber(f.max) then
			return nil, "at most " .. tostring(f.max)
		end
		return x
	elseif f.type == "color" then
		if not text:match("^#%x%x%x%x%x%x$") then
			return nil, "a colour as #rrggbb"
		end
		return text
	end
	local most = tonumber(f.max_length) or 100
	if select(2, text:gsub("[^\128-\191]", "")) > most then
		return nil, "at most " .. most .. " characters"
	elseif text:find("[%c\127]") then
		return nil, "a line of text"
	end
	return text
end

function M.safe.settings_form(parent, fields, values, on_change, w, files)
	for _, f in ipairs(fields or {}) do
		local name = tostring(f.name)
		local r = w.row(parent)
		w.label(r, tostring(f.label or name), 160)
		local v = values[name]
		if v == nil then
			v = f.default
		end
		local why
		local function choose(x)
			on_change(name, x)
		end
		if f.type == "bool" then
			w.dropdown(r, {{"Yes", "yes"}, {"No", "no"}}, v and "yes" or "no",
					function(x) choose(x == "yes") end)
		elseif f.type == "choice" then
			w.dropdown(r, f.choices or {}, v, choose)
		elseif f.type == "texture" or f.type == "model" or
				f.type == "world" then
			w.dropdown(r, (files or {})[f.type] or {v}, v, choose)
		else
			w.edit(r, tostring(v == nil and "" or v), function(text)
				local x, bad = M.safe.check_setting(f, text)
				why:SetText(bad and name .. ": " .. bad or " ")
				why.visible = bad ~= nil
				if x ~= nil then
					choose(x)
				end
			end)
		end
		-- Its line only while it has something to say: one under every
		-- field doubled a long form's height (Kit's kit/controls)
		why = w.text(parent, " ", w.warn)
		why.visible = false
	end
end

-- text_bar() and code_field(): long texts in a field
(buildat.safe or buildat).run_extension_file("text_field.lua")(M, magic, log)

return M
-- vim: set noet ts=4 sw=4:
