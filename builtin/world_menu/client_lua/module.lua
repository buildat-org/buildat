-- Buildat: builtin/world_menu/client_lua/module.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- builtin/world_menu's client half (api.h says what the menu is): the
-- world screen drawn out of vanilla's menu -- the worlds on the left as a
-- list with a filter, the selected one on the right, Play, Rename and
-- Delete. A row's click selects it; a second click plays. A rename (and
-- a new world, here) is a screen of its own, a name field and, for a new
-- one, the app's options.
--
-- Two ways in. The server opens it (core:run_script) and fills it
-- (world_menu:list), and an app's client has nothing of it. Or an app
-- with a menu of its own (vanilla) opens the screen itself:
--   local world_menu = require("buildat/module/world_menu")
--   world_menu.open(spec) -> {root, play}  -- the screen, its Play button
-- spec: title; noun (what one is called, "world", "game": the
-- screen's own lines say it, [WORKBENCH_PROJECTS]); worlds = {{name,
-- label}} (label: the row and what the
-- filter reads, the name by default); selected (the menu writes it back,
-- and calls on_select(name)); empty (the text for no worlds); new_label;
-- play(name), new(), rename(name, to) (nil: no Rename), copy(name, to)
-- (nil: no Copy..., [KIT_PROJECT_EXPORT]), delete(name),
-- delete_text(name), delete_yes; trash = {{entry, name, date}} (what
-- delete moved to the trash, listed after the worlds), trash_restore(entry)
-- and trash_delete(entry) ([WORLD_MENU_TRASH]); play_label(name); back() (Escape and the
-- ×); push(kind, keep_taps) -> root, the app's own screen pushed for
-- "worlds" and "rename" (keep_taps: a tap beside it is not Back); and
-- what the app adds: footer(left) under the list, over(add) before New, under(add, left) after
-- New, panel(add, right, name, head) before Play, where add(label, action) is a button in the screen's keyboard walk.
-- The server's way in: M.running_panel(add, close), the app's buttons on
-- the running world's right column; a field's file choice is the list's
-- Import ... from a file... too.
local magic = require("buildat/extension/urho3d")
local ui_utils = require("buildat/extension/ui_utils")
ui_utils = ui_utils.safe or ui_utils
local uistack = require("buildat/extension/uistack")
uistack = uistack.safe or uistack
local write_json = require("buildat/extension/network").write_json
local log = buildat.Logger("world_menu")

local M = {}
-- The module's own screen (the server's way in) and what the filter has
local own_root = nil
local filter = ""

-- The waiting screen's load screen and text, which a progress text
-- replaces in place
local waiting_screen, waiting_message = nil, nil
local function pop()
	if own_root then
		uistack.main:pop(own_root)
		own_root = nil
	end
	if waiting_screen then
		waiting_screen.close()
		waiting_screen = nil
	end
end
-- [SKELDAT_WORLD_ADMIN] M.on_close(): the app's, called when the menu
-- shown in a running world goes away (Back, or Play on that world)
local function close()
	local was = own_root
	pop()
	if was and M.on_close then
		M.on_close()
	end
end

-- keep_taps: a tap beside it is not Back ([UI_MODAL_DIM]: the boot list,
-- whose Back leaves the server; [UI_MODAL_DIM_LEFT] a name screen, whose
-- Back loses what was typed)
local function own_push(kind, keep_taps)
	pop()
	own_root = uistack.main:push({desc = "world menu: " .. kind,
			tap_outside = not keep_taps})
	return own_root
end

-- **A width that fits the screen** (vanilla's, a phone): what the screen
-- asks for, or the screen's width less a margin; a narrow screen stacks
-- the two columns
function M.fit(px)
	return math.min(px, magic.ui.root.width - 40)
end
function M.narrow()
	return magic.ui.root.width < 1000
end
local fit, narrow = M.fit, M.narrow

local function text_on(parent, s, width)
	local t = parent:CreateChild("Text")
	t:SetStyleAuto()
	-- (the width first: a long text set before it widened the window for
	-- good, its unwrapped width)
	if width then
		t:SetWordwrap(true)
		t:SetFixedWidth(width)
	end
	t:SetText(s)
	return t
end

local function edit_on(parent, s)
	local e = parent:CreateChild("LineEdit")
	e:SetStyleAuto()
	-- Ctrl+C and Ctrl+V in the field, which Urho3D does itself
	e.textCopyable = true
	e.textSelectable = true
	e.minHeight = 26
	e:SetText(s)
	return e
end

-- A menu button under any parent, in the menu's keyboard walk; main: the
-- screen's main button
local function button_on(menu, parent, label, action, width, main)
	local b = parent:CreateChild("Button")
	if main then b:SetStyle("PrimaryButton") else b:SetStyleAuto() end
	b:SetName("Button")
	b:SetLayout(magic.LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
	-- Fixed: a vertical layout stretches an unfixed child
	b:SetFixedHeight(28)
	if width then
		b:SetFixedWidth(width)
	end
	local t = b:CreateChild("Text")
	t:SetName("ButtonText")
	t:SetStyleAuto()
	t:SetText(label)
	t:SetTextAlignment(magic.HA_CENTER)
	menu:add(b, action)
	return b
end

local function screen(spec, kind, keep_taps)
	local root = (spec.push or own_push)(kind, keep_taps)
	local menu = ui_utils.vertical_menu(root, {min_width = fit(420)})
	menu.window:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	return menu, root
end

local function on_escape(menu, root, fn)
	menu:on_key(function(key)
		if key == magic.KEY_ESCAPE and magic.input:GetKeyPress(key) then
			fn()
			return true
		end
	end)
	-- In an empty element of its own: root lays its children out side by
	-- side, and the glyph's width beside the window's put the window off
	-- a phone's left edge
	local at = root:CreateChild("UIElement")
	at:SetFixedSize(0, 0)
	ui_utils.close_glyph(at, menu.window, fn)
end

-- Does this line answer what was typed? Case-insensitive, every word in
-- it somewhere, and a plain find: a world named "world (2)" is a name and
-- not a pattern.
function M.matches(label, filter)
	label = label:lower()
	for word in filter:lower():gmatch("%S+") do
		if not label:find(word, 1, true) then
			return false
		end
	end
	return true
end
assert(M.matches("caves (voxelibre)", "VOX cave") and
		M.matches("world (2)", "world (2)") and not M.matches("world", "x"),
		"world_menu: the filter")

-- Whole MB, 1000000 bytes: --max-disk-mb's unit
function M.mb(bytes)
	return string.format("%d MB", math.floor((bytes + 500000) / 1000000))
end

-- A world's new name
local function draw_rename(spec, name)
	local menu, root = screen(spec, "rename", true)
	text_on(menu.window, "Rename " .. name .. " to:", fit(420))
	-- Empty: what is typed is the whole name
	local edit = edit_on(menu.window, "")
	local function ok()
		local to = edit:GetText():match("^%s*(.-)%s*$")
		if to == "" or to == name then
			return
		end
		log:info("world_menu: rename " .. name .. " to " .. to)
		spec.selected = to
		spec.rename(name, to)
	end
	menu:add("Rename", ok, true)
	menu:add("Back", function() M.open(spec) end)
	on_escape(menu, root, function() M.open(spec) end)
	edit:SetFocus(true)
	magic.input:SetMouseVisible(true, "a menu screen")
	log:info("world_menu: the name screen shown")
end

-- [KIT_PROJECT_EXPORT] A copy's name, the world's with the first _<n> no
-- world has (floorplanner's [FP_COPY])
local function draw_copy(spec, name)
	local taken = {}
	for _, w in ipairs(spec.worlds) do
		taken[w.name] = true
	end
	local n = 1
	while taken[name .. "_" .. n] do
		n = n + 1
	end
	local menu, root = screen(spec, "copy", true)
	text_on(menu.window, "Copy " .. name .. " as:", fit(420))
	local edit = edit_on(menu.window, name .. "_" .. n)
	local function ok()
		local to = edit:GetText():match("^%s*(.-)%s*$")
		if to == "" or to == name then
			return
		end
		log:info("world_menu: copy " .. name .. " as " .. to)
		spec.selected = to
		spec.copy(name, to)
	end
	menu:add("Copy", ok, true)
	menu:add("Back", function() M.open(spec) end)
	on_escape(menu, root, function() M.open(spec) end)
	edit:SetFocus(true)
	magic.input:SetMouseVisible(true, "a menu screen")
	log:info("world_menu: the copy screen shown")
end

function M.open(spec)
	local menu, root = screen(spec, "worlds", not spec.back)
	-- Wrapped to the columns' width: a note under it is long
	-- ([KIT_GAME_NOT_HOSTED]: why a game did not load)
	text_on(menu.window, spec.title, narrow() and fit(520) or fit(956))
	local columns = menu.window:CreateChild("UIElement")
	columns:SetLayout(narrow() and magic.LM_VERTICAL or magic.LM_HORIZONTAL,
			16, magic.IntRect(0, 0, 0, 0))
	local left = columns:CreateChild("UIElement")
	left:SetLayout(magic.LM_VERTICAL, 8, magic.IntRect(0, 0, 0, 0))
	left:SetFixedWidth(fit(520))
	local right = columns:CreateChild("UIElement")
	right:SetLayout(magic.LM_VERTICAL, 8, magic.IntRect(0, 0, 0, 0))
	right:SetFixedWidth(fit(420))

	local shown, found = {}, false
	for _, w in ipairs(spec.worlds) do
		if M.matches(w.label or w.name, filter) then
			shown[#shown + 1] = w
			found = found or w.name == spec.selected
		end
	end
	local function select(name)
		spec.selected = name
		if spec.on_select then
			spec.on_select(name)
		end
	end
	if spec.selected and not found then
		select(nil)
	end
	-- simplified: the filter applies on Enter (TextChanged is not in the
	-- sandbox's events) and the screen is drawn again
	text_on(left, filter ~= "" and ("Filter (Enter to apply): " .. #shown ..
			" of " .. #spec.worlds .. " shown") or
			("Filter (Enter to apply), " .. #spec.worlds .. " in the list:"))
	local edit = edit_on(left, filter)
	magic.SubscribeToEvent(edit, "TextFinished", function()
		filter = edit:GetText()
		M.open(spec)
		-- What a check waits for: the list drawn again under it
		log:info("world_menu: filtered by \"" .. filter .. "\"")
	end)
	local list = left:CreateChild("ListView")
	list:SetStyleAuto()
	list:SetFixedSize(fit(520), narrow() and
			math.max(100, math.floor(magic.ui.root.height * 0.18)) or 520)
	local rows = {}
	local function add_row(label)
		local row = list.contentElement:CreateChild("Button")
		row:SetStyleAuto()
		row:SetName("Button")
		row:SetLayout(magic.LM_VERTICAL, 10, magic.IntRect(8, 0, 8, 0))
		row:SetFixedWidth(fit(520) - 24)
		row.minHeight = 28
		local t = row:CreateChild("Text")
		t:SetName("ButtonText")
		t:SetStyleAuto()
		t:SetText(label)
		t:SetTextAlignment(magic.HA_LEFT)
		return row
	end
	for _, w in ipairs(shown) do
		local row = add_row(w.label or w.name)
		rows[w.name] = row
		menu:add(row, function()
			if spec.selected == w.name then
				spec.play(w.name)
			else
				select(w.name)
				M.open(spec)
			end
		end)
		list:AddItem(row)
	end
	-- [WORLD_MENU_TRASH] The trash after the worlds, marked with the day
	-- it went there; a click asks Restore, Delete permanently or Cancel
	local trashed = 0
	for _, e in ipairs(spec.trash or {}) do
		if M.matches(e.name, filter) then
			trashed = trashed + 1
			-- ([KIT_TEMPLATE_RESET] a backup copy's "YYYY-MM-DD_<n>")
			local when = #e.date == 17 and (", " .. e.date:sub(1, 10) .. " " ..
					e.date:sub(12, 13) .. ":" .. e.date:sub(14, 15)) or
					e.date ~= "" and (", " .. e.date:sub(1, 10) .. " backup " ..
					e.date:sub(12)) or ""
			local row = add_row(e.name .. " (in the trash" .. when .. ")")
			menu:add(row, function()
				ui_utils.show_confirm_dialog("The " .. spec.noun .. " " .. e.name ..
						" is in the trash" .. when .. ".", function()
					log:info("world_menu: restore " .. e.entry)
					spec.trash_restore(e.entry)
				end, function() end, "Restore", "Cancel", {also = {
					"Delete permanently", function()
						log:info("world_menu: delete permanently " .. e.entry)
						spec.trash_delete(e.entry)
					end}})
			end)
			list:AddItem(row)
		end
	end
	if #shown == 0 and trashed == 0 then
		text_on(left, #spec.worlds == 0 and (spec.empty or
				("No " .. spec.noun .. "s yet")) or
				"Nothing matches")
	end
	if spec.footer then
		spec.footer(left)
	end
	local function add_left(label, action)
		return button_on(menu, left, label, action, fit(520))
	end
	if spec.over then
		spec.over(add_left)
	end
	add_left(spec.new_label or ("New " .. spec.noun .. "..."), spec.new)
	if spec.under then
		spec.under(add_left, left)
	end
	on_escape(menu, root, spec.back or function() buildat.leave() end)

	-- The right column: the selected world and what it does
	local head = text_on(right, spec.selected or ("Pick a " .. spec.noun ..
			(narrow() and " above" or " on the left")))
	local out = {root = root}
	if spec.selected then
		local name = spec.selected
		local function add_right(label, action, main)
			return button_on(menu, right, label, action, fit(420), main)
		end
		if spec.panel then
			spec.panel(add_right, right, name, head)
		end
		out.play = add_right(spec.play_label and spec.play_label(name) or
				"Play", function() spec.play(name) end, true)
		if spec.rename then
			add_right("Rename...", function() draw_rename(spec, name) end)
		end
		if spec.copy then
			add_right("Copy...", function() draw_copy(spec, name) end)
		end
		add_right("Delete...", function()
			ui_utils.show_confirm_dialog(spec.delete_text and
					spec.delete_text(name) or ("Move the " .. spec.noun .. " " .. name ..
					" to the trash?"), function()
				log:info("world_menu: delete " .. name)
				select(nil)
				spec.delete(name)
			end, function() end, spec.delete_yes or "Move to the trash", "Keep")
		end)
		-- The selected row in view and in focus
		if rows[name] then
			list:SetSelection(list:FindItem(rows[name]))
			rows[name]:SetFocus(true)
		end
	end
	magic.input:SetMouseVisible(true, "a menu screen")
	-- What a check waits for
	log:info("world_menu: the list shown, " .. #spec.worlds .. " worlds, " ..
			#(spec.trash or {}) .. " in the trash")
	return out
end

--
-- The server's way in
--

-- extra: {label, fn} for a button over Leave the game, or nil
-- [SKELDAT_MAKING_MAP] The wait in the stripes: ui_utils' load screen
-- (the join's taken over, so no frame between the two), the message on
-- its line with the seconds after it, and the buttons a row in the
-- bottom right corner, off the stripes and their gap (the user's,
-- 2026-10-18). It closes with the screen (pop()). An app draws over the dark
-- with load_screen().backdrop() (skeldat's map of the making).
local waiting_extra = nil
local function waiting(message, extra)
	waiting_message = message
	if waiting_screen and own_root and (extra and extra[1]) == waiting_extra then
		return
	end
	waiting_extra = extra and extra[1]
	local root = own_push("waiting")
	if not root.defaultStyle then
		root.defaultStyle = magic.cache:GetResource("XMLFile",
				"ui_utils/res/style.xml")
	end
	local screen = ui_utils.load_screen()
	waiting_screen = screen
	-- The seconds, so the screen moves while the user can only wait
	-- ([FIRST_RUN]: a screen still for 4 s fails a driven run)
	local t0, shown = buildat.get_time_us(), nil
	local function line()
		local s = string.format("%s... %d s",
				(waiting_message:gsub("%.+$", "")),
				math.floor((buildat.get_time_us() - t0) / 1000000))
		if s ~= shown then
			shown = s
			screen.line(s)
		end
	end
	line()
	root:SubscribeToStackEvent("Update", line)
	local row = root:CreateChild("UIElement")
	row:SetLayout(magic.LM_HORIZONTAL, 10, magic.IntRect(0, 0, 0, 0))
	row:SetAlignment(magic.HA_RIGHT, magic.VA_BOTTOM)
	row:SetPosition(-16, -16)
	local items = {}
	local function add(label, action)
		local b = row:CreateChild("Button")
		b:SetStyleAuto()
		b:SetName("Button")
		b:SetLayout(magic.LM_VERTICAL, 0, magic.IntRect(12, 0, 12, 0))
		b.minHeight = 28
		local t = b:CreateChild("Text")
		t:SetName("ButtonText")
		t:SetStyleAuto()
		t.text = label
		t:SetTextAlignment(magic.HA_CENTER)
		t:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		items[#items + 1] = {b, action}
	end
	if extra then
		add(extra[1], extra[2])
	end
	add("Leave the game", function() buildat.leave() end)
	ui_utils.bind_button_menu(root, items)
	magic.input:SetMouseVisible(true, "a menu screen")
end

local function send(name, t)
	buildat.send_packet("world_menu:" .. name, write_json(t))
end

-- The server's list as a spec, and the selection kept across lists
local served = {}

-- A new world's name and the app's options; `preset` the index of the
-- app's preset whose options fill the fields ([SKELDAT_HIGH_SCORES]),
-- `typed` the name typed before it was picked; `start` options set where
-- no preset is (the list's Import: the file choice)
local function draw_new(state, preset, typed, start)
	local menu, root = screen(served, "new world", true)
	-- A preset picked (draw_new again), a file being picked
	-- ([KIT_PROJECT_EXPORT]: {name, options})
	local picked, picking = nil, nil
	text_on(menu.window, state.title .. ": a new " .. state.noun .. ", named:",
			fit(420))
	local name = edit_on(menu.window, typed or
			(#state.worlds == 0 and state.noun or ""))
	local presets = state.presets or {}
	local from = preset and presets[preset] and presets[preset].options or
			start or {}
	if #presets > 0 then
		local list = {{"(none)", "0"}}
		for i, p in ipairs(presets) do
			list[#list + 1] = {p.label, tostring(i)}
		end
		-- Drawn again on the next frame, not inside the dropdown's own
		-- event, which the redraw removes
		menu:add_dropdown("From the high scores", list, tostring(preset or 0),
				function(v)
			log:info("world_menu: preset " .. v .. " picked")
			picked = tonumber(v)
		end)
	end
	local fields = {}
	for _, f in ipairs(state.fields) do
		if f.ask ~= false and f.choices and #f.choices > 0 then
			-- One of the app's choices, the first the default, or the
			-- preset's if it is one of them
			local list, value = {}, f.choices[1][1]
			for i, c in ipairs(f.choices) do
				list[i] = {c[2], c[1]}
				if from[f.key] == c[1] then
					value = c[1]
				end
			end
			local note = nil
			local labels = {}
			for i, c in ipairs(f.choices) do
				labels[i] = c[2]
			end
			log:info("world_menu: " .. f.key .. " choices: " ..
					table.concat(labels, ", "))
			menu:add_dropdown(f.label, list, value, function(v)
				value = v
				log:info("world_menu: " .. f.key .. " picked: " .. v)
				if note then
					note:SetText((f.notes or {})[v] or "")
				end
			end)
			if next(f.notes or {}) then
				note = text_on(menu.window, f.notes[value] or "", fit(420))
			end
			fields[f.key] = {GetText = function() return value end}
		elseif f.ask ~= false then
			text_on(menu.window, f.label .. ((f.hint or "") ~= "" and
					" (" .. f.hint .. ")" or "") .. ":", fit(420))
			fields[f.key] = edit_on(menu.window, from[f.key] or f.default or "")
		end
	end
	local function ok()
		local n = name:GetText():match("^%s*(.-)%s*$")
		if n == "" then
			return
		end
		local options = {}
		for key, e in pairs(fields) do
			options[key] = e:GetText():match("^%s*(.-)%s*$")
		end
		-- [KIT_PROJECT_EXPORT] A choice that is a file: picked, and sent
		-- before the create
		for _, f in ipairs(state.fields) do
			local accept = (f.files or {})[options[f.key]]
			if accept then
				log:info("world_menu: pick a file (" .. accept .. ")")
				picking = {name = n, options = options}
				buildat.pick_file(accept)
				return
			end
		end
		log:info("world_menu: create " .. n)
		served.selected = n
		send("create", {name = n, options = options})
		waiting("Creating " .. n .. "...")
	end
	local said = nil
	root:SubscribeToStackEvent("Update", function()
		if picked then
			local p = picked
			picked = nil
			draw_new(state, p ~= 0 and p or nil, name:GetText(), start)
		end
		if not picking then
			return
		end
		local file_name, data = buildat.picked_file()
		if file_name then
			local p = picking
			picking = nil
			log:info("world_menu: create " .. p.name .. " from " .. file_name ..
					" (" .. #data .. " bytes)")
			buildat.send_packet("world_menu:file", data)
			served.selected = p.name
			send("create", {name = p.name, options = p.options})
			waiting("Creating " .. p.name .. " from " .. file_name .. "...")
		elseif data then
			picking = nil
			log:info("world_menu: no file: " .. tostring(data))
			said = said or text_on(menu.window, "", fit(420))
			said:SetText("No file: " .. tostring(data))
		end
	end)
	menu:add("Create", ok, true)
	menu:add("Back", function() M.open(served) end)
	on_escape(menu, root, function() M.open(served) end)
	name:SetFocus(true)
	magic.input:SetMouseVisible(true, "a menu screen")
	log:info("world_menu: the name screen shown")
end

-- [KIT_BOARD_START] Worlds made with one press: a picture, a name and a line
-- each, no name asked
local function draw_quick(state)
	local menu, root = screen(served, "quick")
	local wide = narrow() and fit(520) or 440
	text_on(menu.window, state.quick.label .. ": which one?", fit(420))
	local columns = menu.window:CreateChild("UIElement")
	columns:SetLayout(narrow() and magic.LM_VERTICAL or magic.LM_HORIZONTAL,
			10, magic.IntRect(0, 0, 0, 0))
	local side = {}
	for i = 1, narrow() and 1 or 2 do
		side[i] = columns:CreateChild("UIElement")
		side[i]:SetLayout(magic.LM_VERTICAL, 10, magic.IntRect(0, 0, 0, 0))
	end
	local taken, first = {}, nil
	for _, w in ipairs(state.worlds) do
		taken[w.name] = true
	end
	for i, q in ipairs(state.quick.items) do
		local b = side[(i - 1) % #side + 1]:CreateChild("Button")
		b:SetStyleAuto()
		b:SetName(q.title)
		b:SetLayout(magic.LM_HORIZONTAL, 12, magic.IntRect(8, 8, 8, 8))
		b:SetFixedWidth(wide)
		local at = b:CreateChild("BorderImage")
		at.texture = magic.cache:GetResource("Texture2D", q.picture)
		at:SetFixedSize(96, 96)
		local col = b:CreateChild("UIElement")
		col:SetLayout(magic.LM_VERTICAL, 6, magic.IntRect(0, 0, 0, 0))
		local head = text_on(col, q.title)
		head:SetFontSize(18)
		local line = text_on(col, q.line, wide - 140)
		b:SetFixedHeight(math.max(112, head.height + 6 + line.height + 20))
		menu:add(b, function()
			local name, n = q.title, 1
			while taken[name] do
				n = n + 1
				name = q.title .. " " .. n
			end
			log:info("world_menu: create " .. name)
			served.selected = name
			send("create", {name = name, options = q.options})
			waiting("Setting up " .. name .. "...")
		end)
		first = first or b
	end
	menu:add("Back", function() M.open(served) end)
	on_escape(menu, root, function() M.open(served) end)
	first:SetFocus(true)
	magic.input:SetMouseVisible(true, "a menu screen")
	log:info("world_menu: the quick page shown, " .. #state.quick.items)
end

buildat.sub_packet("world_menu:list", function(data)
	local state = buildat.parse_json(data)
	if not state.may_pick then
		-- [WORLD_MENU_ADMIN] An admin picks; with none yet, the setup
		-- code's account makes one: the join again (a login on the same
		-- peer replaces its name), whose Create has the code's field
		local extra = nil
		local text = (state.wait or "") ~= "" and state.wait or
				"Waiting for an admin to pick a " .. state.noun
		if (state.wait or "") == "" and state.no_admin then
			text = "This server has no admin yet: join with the setup code " ..
					"from the server's log"
			extra = {"Join with the setup code...", function()
				local _, _, accounts = buildat.run_script_file(
						"accounts/accounts.lua")
				if type(accounts) == "table" then
					accounts.start({title = state.title})
				end
			end}
		end
		-- [KIT_GAME_NOT_HOSTED] the app's note over the wait (Workbench's
		-- "No game is loaded")
		if (state.note or "") ~= "" then
			text = state.note .. "\n" .. text
		end
		waiting(text, extra)
		log:info("world_menu: the wait shown: " .. text)
		return
	end
	state.fields = state.fields or {}
	state.worlds = state.worlds or {}
	local by_name = {}
	for _, w in ipairs(state.worlds) do
		by_name[w.name] = w
	end
	served.title = state.title .. ": which " .. state.noun .. "?"
	served.worlds = state.worlds
	-- [SKELDAT_SAVE_WORLD_MENU] The world the launch named, once: the
	-- server sends it in one list only, so a click after stands
	if (state.selected or "") ~= "" then
		served.selected = state.selected
		log:info("world_menu: " .. state.selected .. " selected")
	end
	-- [SKELDAT_WORLD_ADMIN] Shown in a running world: it marked, Back
	-- and Close world; a refusal said over the list
	local running = (state.running or "") ~= "" and state.running or nil
	-- (4z37i) none selected: the running one, its buttons shown
	served.selected = served.selected or running
	for _, w in ipairs(state.worlds) do
		w.label = w.name == running and (w.name .. " (running)") or nil
	end
	if (state.note or "") ~= "" then
		served.title = served.title .. "\n" .. state.note
		log:info("world_menu: said: " .. state.note)
	end
	served.back = running and close or nil
	log:info("world_menu: " .. #(state.presets or {}) .. " presets")
	served.play = function(name)
		log:info("world_menu: play " .. name)
		send("play", {name = name})
		waiting("Loading " .. name .. "...")
	end
	served.new = function() draw_new(state) end
	served.rename = function(name, to)
		send("rename", {name = name, to = to})
		waiting("Renaming " .. name .. "...")
	end
	served.copy = state.copy and function(name, to)
		send("copy", {name = name, to = to})
		waiting("Copying " .. name .. "...")
	end or nil
	served.delete = function(name)
		send("delete", {name = name})
		waiting("Moving " .. name .. " to the trash...")
	end
	served.trash = state.trash or {}
	served.trash_restore = function(entry)
		send("trash_restore", {entry = entry})
		waiting("Restoring...")
	end
	served.trash_delete = function(entry)
		send("trash_delete", {entry = entry})
		waiting("Deleting...")
	end
	served.under = function(add)
		-- (kit_plan 4z37i) Import: New with the first choice that is a file
		-- picked (Workbench's Start from: From a file...)
		for _, f in ipairs(state.fields) do
			local v = next(f.files or {})
			if v then
				add("Import a " .. state.noun .. " from a file...", function()
					log:info("world_menu: import")
					draw_new(state, nil, nil, {[f.key] = v})
				end)
				break
			end
		end
		if running then
			add("Close " .. state.noun, function()
				log:info("world_menu: close " .. running)
				send("close", {})
				waiting("Closing " .. running .. "...")
			end)
			add("Back", close)
		end
		add("Leave the game", function() buildat.leave() end)
	end
	-- Its size and the options it was made with
	served.panel = function(add, right, name)
		local w = by_name[name]
		text_on(right, "On disk: " .. M.mb(w.bytes or 0))
		for _, f in ipairs(state.fields) do
			local v = w.options and w.options[f.key]
			for _, c in ipairs(v and f.choices or {}) do
				v = c[1] == v and c[2] or v
			end
			if v then
				text_on(right, f.label .. ": " .. v, fit(420))
			end
		end
		-- (kit_plan 4z37i) M.running_panel(add, close): the app's buttons for
		-- the running one (Workbench's Export and Publish)
		if name == running and M.running_panel then
			M.running_panel(add, close)
		end
	end
	served.noun = state.noun
	-- [KIT_BOARD_START] over New, and the launch's, once
	served.over = state.quick and function(add)
		add(state.quick.label .. "...", function() draw_quick(state) end)
	end
	if state.quick and state.quick.open then
		draw_quick(state)
		return
	end
	-- [WORKBENCH_PROJECTS] The launch's New: the name screen, once
	if state.new then
		draw_new(state)
		return
	end
	M.open(served)
end)

buildat.sub_packet("world_menu:up", function()
	close()
end)

return M
-- vim: set noet ts=4 sw=4:
