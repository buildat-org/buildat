-- Buildat: extension/launch_menu/init.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- The launch menu organized by what a player does ([LAUNCH_MENU_V2]):
-- Home is a Continue list of what was last used, the ways in, and one
-- search over every source, results grouped by kind; Browse is one list
-- per kind with a detail panel beside it holding the thing's actions.
-- It took the place of the old grid of tiles ([RETIRE_DEAD], 2026-10-09).
-- Runs in the sandbox; the screens it does not draw itself (the
-- connecting screen, the Engine settings) are screens.lua's here,
-- reached by verb.
--
-- Settings is one tree (Display and sound, Controls, Luanti, Developer),
-- and Controls edits the client's key store (client/api.lua's
-- declare_keys).
-- simplified: no pins and none of the actions that do not exist anywhere
-- yet (the plan's step 4, when someone asks for them).
local api = buildat.safe or buildat
local log = buildat.Logger("extension/launch_menu")
local urho3d = require("buildat/core/urho3d")
local magic = urho3d.Vector3 and urho3d or urho3d.safe
local uistack = require("buildat/core/uistack")
uistack = uistack.main and uistack or uistack.safe
local ui_utils = require("buildat/extension/ui_utils")
ui_utils = ui_utils.bind_button_menu and ui_utils or ui_utils.safe
local HA_LEFT, VA_CENTER, VA_TOP, LM_VERTICAL, LM_HORIZONTAL =
		magic.HA_LEFT, magic.VA_CENTER, magic.VA_TOP, magic.LM_VERTICAL,
		magic.LM_HORIZONTAL
local KEY_ESCAPE, KEY_BACKSPACE = magic.KEY_ESCAPE, magic.KEY_BACKSPACE
local KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_TAB =
		magic.KEY_LEFT, magic.KEY_RIGHT, magic.KEY_UP, magic.KEY_DOWN,
		magic.KEY_TAB

local M = {safe = nil}

-- In a browser there are no local apps, saves, LAN or Quit: what cannot
-- work there is left out by this one check. "1" is an https page, which
-- reaches a server only through TLS.
local page = api.get_env("BUILDAT_PAGE_HTTPS")
local web = page ~= nil

local CONTINUE_MAX = 10
local SEARCH_MIN = 1
local SEARCH_CAP = 20
local SHORT_CAP = 5
local ROW_HEIGHT = 28
local PANEL_WIDTH = 300
local GAME_RUNNING = "empty (game is running)"

-- The kinds, in the order the results show them
local KINDS = {"app", "save", "server", "catalog", "action"}
local KIND_TITLE = {app = "Apps", save = "Saves", server = "Servers",
		catalog = "Get more", action = "Other"}
local PRIMARY = {app = "Play", save = "Continue", server = "Join",
		catalog = "Open", action = "Open"}
-- A tile's category -> where it is listed ([TILE_CATEGORIES]); a
-- category not here is "Other". A "settings" tile is in the Settings tree
-- under its section.
local KIND_OF = {app = "app", game = "app", server = "server",
		connect = "server", catalog = "catalog", tool = "catalog",
		settings = "action"}

-- How well an entry matches what is typed: 2 its label starts with it, 1
-- it is in the label, the badge or the description (a server's address
-- is there), nil not at all
local function match(e, q)
	local at = e.label:lower():find(q, 1, true)
	if at == 1 then return 2 end
	if at or (e.badge or ""):lower():find(q, 1, true) or
			(e.description or ""):lower():find(q, 1, true) then
		return 1
	end
	return nil
end

-- The order of a list: "recent" is the player's own history first (most
-- recent), then the better match, then the label; "name" the label alone
local function sorted(list, by)
	table.sort(list, function(a, b)
		if by ~= "name" then
			local la, lb = a.e.last or 0, b.e.last or 0
			if la ~= lb then return la > lb end
			if a.m ~= b.m then return a.m > b.m end
		end
		return a.e.label:lower() < b.e.label:lower()
	end)
	local out = {}
	for _, x in ipairs(list) do out[#out + 1] = x.e end
	return out
end

-- The search: every entry that matches, grouped by kind in KINDS' order,
-- each group in `by`'s order. Pure, so the check below runs it.
local function search(entries, query, by)
	local q = query:lower()
	local by_kind = {}
	for _, e in ipairs(entries) do
		local m = match(e, q)
		if m then
			local list = by_kind[e.kind] or {}
			by_kind[e.kind] = list
			list[#list + 1] = {e = e, m = m}
		end
	end
	local out = {}
	for _, kind in ipairs(KINDS) do
		if by_kind[kind] then
			local group = sorted(by_kind[kind], by)
			group.kind = kind
			out[#out + 1] = group
		end
	end
	return out
end

-- Continue: what was used, the most recent first, at most n.
-- simplified: recency alone. The launch history keeps one line per key
-- (its last time), so frequency would need a count it does not have.
-- What has something new waiting (a Hearth's notifications) comes first
local function recent(entries, n)
	local used = {}
	for _, e in ipairs(entries) do
		if e.last or e.unseen then used[#used + 1] = e end
	end
	table.sort(used, function(a, b)
		if (a.unseen ~= nil) ~= (b.unseen ~= nil) then
			return a.unseen ~= nil
		end
		return (a.last or 0) > (b.last or 0)
	end)
	local out = {}
	for i = 1, math.min(n, #used) do out[i] = used[i] end
	return out
end

-- "3 h ago": when a thing was last used, for the panel
local function ago(t, now)
	local d = math.max(0, now - t)
	if d < 60 then return "just now" end
	if d < 3600 then return math.floor(d / 60) .. " min ago" end
	if d < 86400 then return math.floor(d / 3600) .. " h ago" end
	return math.floor(d / 86400) .. " days ago"
end

do
	local es = {
		{label = "Floor planner", kind = "app", last = 5},
		{label = "Fleet", kind = "server", badge = "Luanti"},
		{label = "flat", kind = "save", badge = "Floor planner", last = 9},
		{label = "A floor mat", kind = "app"},
		{label = "Engine settings", kind = "action"},
		{label = "Hearth of Oak", kind = "server", badge = "Buildat",
			description = "hearth.example:20000   3 playing"},
	}
	local r = search(es, "FL")
	assert(#r == 3 and r[1].kind == "app" and r[2].kind == "save" and
			r[3].kind == "server", "search: grouped by kind, in order")
	assert(r[1][1].label == "Floor planner" and r[1][2].label ==
			"A floor mat", "search: used first, then the match")
	r = search(es, "fl", "name")
	assert(r[1][1].label == "A floor mat", "search: by name")
	r = search(es, "planner")
	assert(#r == 2 and r[2][1].label == "flat", "search: badges match")
	r = search(es, "oak")
	assert(#r == 1 and r[1][1].label == "Hearth of Oak",
			"search: a server by a word of its name")
	r = search(es, "hearth.example")
	assert(#r == 1 and r[1][1].label == "Hearth of Oak",
			"search: a server by its address, in the description")
	assert(#search(es, "zz") == 0, "search: nothing")
	r = recent(es, 1)
	assert(#r == 1 and r[1].label == "flat", "recent: newest first")
	assert(ago(100, 100) == "just now" and ago(0, 7200) == "2 h ago" and
			ago(0, 3 * 86400) == "3 days ago", "ago")
end

-- **Notifications waiting** ([FORUM] 4): address -> count, from each
-- Buildat server this client keeps a login for (a Hearth answers),
-- asked at most once a minute
local unseen = {}
local unseen_asked = nil
local starport_fetched = false
-- [LIVELY_MENU] The "now" strip's sources, fetched once a run: news.feed
-- Hearth's (client/core/starport hearth_feed), news.releases Aitta's
-- newest packages (client/core/aitta recent_releases)
local news = {fetched = false}
-- Set when an app, save or server is run from here: a game's own way
-- out (luanti_client's leave) pops its screens without leave_app, so
-- Home comes back on top as drawn before it, and is drawn again then
local stale = false

-- Every source, as entries of one shape: {label, kind, badge,
-- description, last (unix s or nil), size, actions = {{label, run}}};
-- run is the first action's
local function gather()
	local entries = {}
	local function add(e)
		e.actions = e.actions or {}
		local run = e.run
		if e.kind ~= "action" then
			e.run = function() stale = true run() end
		end
		table.insert(e.actions, 1, {label = PRIMARY[e.kind], run = e.run})
		-- A server with no icon of its own ([GLYPH_ICONS])
		if e.kind == "server" and not e.icon then
			e.glyph = "🌐"
		end
		entries[#entries + 1] = e
		return e
	end
	local function warn_if(ok, why)
		if not ok then log:warning(tostring(why)) end
	end
	add({label = "Display and sound", kind = "action", badge = "Settings",
		icon = "own:launch_menu/res/icon_preferences.png",
		section = "Display and sound",
		description = "Settings for every app: the window, the sound, " ..
				"the mouse and the launch UI.",
		run = function() api.show_engine_settings() end})
	local console = require("buildat/extension/launch_console")
	console = console and (console.show and console or console.safe)
	if console and console.show then
		add({label = "Developer console", kind = "action",
			icon = "own:launch_menu/res/icon_console.png",
			badge = "Developer", section = "Developer",
			description = "A Lua console in the sandbox, with the API " ..
					"document beside it.",
			run = function() console.show(function() end) end})
	end
	-- [AITTA_PUBLISH_UI]: the trusted side's screen, which a page has not
	local aitta = require("buildat/core/aitta")
	aitta = aitta and (aitta.open_publish and aitta or aitta.safe)
	if not web and aitta and aitta.open_publish then
		add({label = "Publish an app or extension", kind = "action",
			icon = "own:launch_menu/res/icon_local.png",
			badge = "Developer", section = "Developer",
			description = "Make one in your user folder, try it, then " ..
					"pack, sign and publish it on an Aitta.",
			run = function() aitta.open_publish() end})
	end
	-- The launch actions: apps, Luanti games, the server list, catalogs,
	-- tools. An app's other actions (vanilla's settings, an installed
	-- release's feedback) are its panel's as well as their own entries.
	local app_label = {vanilla = "Luanti"}
	local by_from = {}
	local actions = api.launch_actions()
	-- And an app's icon, for its saves: the first of its actions', or
	-- the one of the tile a save names ([SAVE_ICON]: its variant)
	local icon_of, tile_icon = {}, {}
	for _, a in ipairs(actions) do
		local app = a.from:match("^app/(.+)$")
		if app and not app_label[app] then app_label[app] = a.label end
		icon_of[a.from] = icon_of[a.from] or a.icon
		if a.id ~= nil then
			tile_icon[a.from .. "/" .. tostring(a.id)] = a.icon
		end
	end
	for _, a in ipairs(actions) do
		-- Locally started things need a local server, which a page has not.
		-- Apps from Aitta stays: it lists the serverless ones there
		-- ([AITTA_ON_WEB]); and the apps with a server in the page
		-- ([WEB_LOCAL_SERVER])
		if not (web and (a.kind ~= "extension" and a.kind ~= "web_local" or
				a.key == "extension/launch_menu/local")) and
				-- Its lists are this menu's Apps and Servers, and the
				-- Servers screen holds the ways to a server
				-- ([SERVERS_SCREEN])
				a.key ~= "extension/launch_menu/local" and
				a.category ~= "connect" then
			local cat = a.category or "action"
			local kind = KIND_OF[cat] or "action"
			local settings = cat == "settings"
			-- A server's network and list are its own to say
			-- ([SERVER_FILTER]); one that says none is Buildat's
			local network = kind == "server" and (a.network or "Buildat") or
					nil
			local badge = kind == "server" and network ..
					(a.listed_by and ", " .. a.listed_by or "") or
					cat == "game" and "Luanti" or
					a.kind == "installed" and "Aitta" or
					a.kind == "review" and "Playtest" or
					a.kind == "dev" and "Dev" or
					a.kind == "web_local" and "In the browser" or nil
			local e = add({label = a.label, kind = kind,
				network = network, listed_by = a.listed_by,
				badge = settings and "Settings" or badge,
				section = settings and a.section or nil, key = a.key,
				from = a.from, icon = a.icon,
				id = a.from .. "/" .. tostring(a.id),
				size = kind == "app" and cat ~= "game" and
						a.significance or nil,
				description = a.description, last = a.last_launched,
				run = function() warn_if(api.launch(a.key)) end})
			-- A Luanti game's tile is vanilla's ([LUANTI_APP_GLUE]) and
			-- not where vanilla's other tiles go as actions
			if kind == "app" then
				if cat ~= "game" then
					by_from[a.from] = by_from[a.from] or e
				end
			else
				e.sibling_of = a.from
			end
		end
	end
	for _, e in ipairs(entries) do
		local app = e.sibling_of and by_from[e.sibling_of]
		if app then
			app.actions[#app.actions + 1] = {label = e.label, run = e.run}
		end
	end
	if not web then
		-- The saves straight into their world; when one was last played
		-- is when it was launched or its file written, the later
		for _, sv in ipairs(api.list_saves()) do
			local parent = app_label[sv.app] or sv.app
			-- (or when its app says it was opened, [FP_RECENT_FOV])
			local last = math.max(sv.last_launched or 0, sv.opened or
					sv.modified and math.floor(sv.modified / 1000000) or 0)
			-- And the app's own actions on it ([SAVE_CONTEXT_MENU]): in its
			-- panel and on a right click on its row
			local actions = {}
			for _, a in ipairs(api.save_actions(sv.app)) do
				actions[#actions + 1] = {label = a.label, run = function()
					stale = true
					warn_if(api.launch(a.key, sv.name))
				end}
			end
			add({label = sv.name, kind = "save", badge = parent,
				icon = sv.variant and
						tile_icon["app/" .. sv.app .. "/" .. sv.variant] or
						sv.icon or icon_of["app/" .. sv.app],
				description = "Continue this save of " .. parent .. ".",
				last = last > 0 and last or nil, actions = actions,
				run = function()
					warn_if(api.launch_save(sv.app, sv.name))
				end})
		end
		-- simplified: the LAN as heard at boot; the list is not polled
		for _, s in ipairs(api.lan_servers()) do
			local address = s.host .. ":" .. s.port
			add({label = s.name ~= "" and s.name or address,
				kind = "server", badge = "Buildat, LAN",
				network = "Buildat", listed_by = "LAN",
				description = address .. "   " .. tostring(s.app) .. ", " ..
						tostring(s.players) .. " playing",
				run = function() api.join_server(address) end})
		end
	end
	-- The Buildat servers this client has joined, last joined first; a
	-- Luanti one (udp) is luanti_client's tile, which is used when this
	-- was, though its dialog rather than the tile was the way in
	local by_key = {}
	for _, e in ipairs(entries) do
		if e.key then by_key[e.key] = e end
	end
	local known = {}
	-- Starport's public list as last fetched (the connect screen fetches
	-- it again): a joined server whose kept name is empty takes its name
	-- from there ([SEARCH_SERVER_NAMES]), and the rest are added below
	-- simplified: the kept list, not a fetch of this menu's own
	local starport = require("buildat/core/starport")
	starport = starport and (starport.kept_rows and starport or
			starport.safe)
	local rows = starport and starport.kept_rows() or {}
	local listed_name, players = {}, {}
	for _, row in ipairs(rows) do
		listed_name[tostring(row.address)] = tostring(row.name)
		players[tostring(row.address)] = tonumber(row.players)
	end
	local net = require("buildat/core/network")
	net = net.known_addresses and net or net.safe
	for _, a in ipairs(net.known_addresses()) do
		local host, port = a.uri:match("^%a+://(.-):(%d+)$")
		local tile = a.uri:sub(1, 6) == "udp://" and
				by_key["extension/luanti_client/s_" ..
					(host .. ":" .. tostring(port)):gsub("[^%w%.%-]", "_")]
		if tile and a.last_attempt > (tile.last or 0) then
			tile.last = a.last_attempt
		end
		-- One behind TLS is joined by its https address, which is also
		-- what Starport's row for it is ([JOINED_TLS_SERVERS])
		local tls = a.uri:sub(1, 8) == "https://"
		if host and a.accepted and (tls or a.uri:sub(1, 6) == "tcp://") then
			local address = (tls and "https://" or "") .. host .. ":" .. port
			known[address] = true
			add({label = a.name ~= "" and a.name or
					listed_name[address] or address,
				kind = "server", unseen = unseen[address],
				network = "Buildat", players = players[address],
				badge = unseen[address] and "Buildat, " .. unseen[address] ..
						" new" or "Buildat",
				description = address .. (players[address] and "   " ..
						players[address] .. " playing" or "") ..
						(a.description ~= "" and "   " .. a.description or ""),
				last = a.last_attempt > 0 and a.last_attempt or nil,
				run = function() api.join_server(address) end})
		end
	end
	-- And the Starport's servers not joined; on an https page only those
	-- behind TLS
	for _, row in ipairs(rows) do
		local address = tostring(row.address)
		if not known[address] and not (page == "1" and not row.tls) then
			add({label = tostring(row.name), kind = "server",
				badge = "Buildat, Starport",
				network = "Buildat", listed_by = "Starport",
				players = players[address],
				description = address .. "   " ..
						tostring(row.players or 0) .. " playing",
				run = function() api.join_server(address) end})
		end
	end
	return entries
end

-- The character a key types into the search, or nil: key codes are SDL's,
-- which are the lower case ASCII of what the key says
local entries = nil
-- What runs on the next frame rather than inside the event that asked
-- for it: a screen popped inside its own dropdown's ItemSelected stayed
-- drawn under the next one
local deferred = nil

-- c: a colour's name, ui_utils.rgb's
local function text(parent, s, size, c)
	local t = parent:CreateChild("Text")
	t:SetStyleAuto()
	t.text = s
	if size then t:SetFontSize(size) end
	if c then t.color = magic.Color(ui_utils.rgb(c)) end
	return t
end

-- A screen: a window on a stack root, a version line, and the line that
-- says what is typed. The caller adds the rest, then hold(root, window).
-- **The window grows downward** (2026-12-05): the stack root is centred and
-- grows with the window, so a selection's longer description (Apps' panel,
-- Home's line) moved the rows up under a still mouse; the row slid off the
-- pointer, its HoverEnd took the focus, and Return pressed nothing.
-- hold() fixes the root's height (Apps' with the panel's minimum height,
-- Home's and Settings' at the first selection, its description filled),
-- and the window, at the root's top, overruns it downward instead. Only
-- past the screen's bottom is the root lifted, by the overrun and no
-- higher than the screen's top; the lift is kept for the screen's life,
-- so a hover cannot bounce the rows under a still pointer between a long
-- and a short panel.
local function hold(root, window)
	root:SetFixedHeight(root.height)
	window:SetAlignment(HA_LEFT, VA_TOP)
	local up = 0
	root:SubscribeToStackEvent("Update", function()
		local top = root.screenPosition.y - root.position.y
		up = math.max(up, math.min(top,
				top + window.height - magic.ui.root.height))
		root:SetPosition(0, -up)
	end)
end
local function screen(desc, width, heading, query)
	local root = uistack.main:push({desc = desc})
	root.defaultStyle = magic.cache:GetResource("XMLFile",
			"own:ui_utils/res/style.xml")
	local window = root:CreateChild("Window")
	window:SetStyleAuto()
	window:SetLayout(LM_VERTICAL, 8, magic.IntRect(16, 12, 16, 12))
	window:SetAlignment(HA_LEFT, VA_CENTER)
	window:SetFixedWidth(width)
	local version, hash = api.version()
	text(window, "Buildat " .. version .. " " .. hash, 11, "dim")
	text(window, query == "" and heading or "Search: " .. query .. "_", 20,
			query == "" and "dim" or "text")
	-- The ×, but on the first screen, which has nothing under it
	-- ([2], not #: a sandbox's read-only view has no # on Lua 5.1)
	if uistack.main.stack[2] ~= nil then
		ui_utils.close_glyph(root, window)
	end
	return root, window
end

-- The keys a typed search takes besides its characters: Backspace, and
-- Escape to clear. Answers the new query, or nil for a key that is not
-- the search's.
local function search_key(key, query)
	-- simplified: on the web SDL's text input is off unless a text field
	-- has the focus (app.cpp, [WEB_KEYS]), so no TextInput comes and the
	-- character is the key code's, as it was: a-z, 0-9, space, "-" and
	-- "."; no shift, no layout. A hidden field taking the text would lift
	-- it.
	if web and magic.input:GetKeyPress(key) and ((key >= 97 and key <= 122) or
			(key >= 48 and key <= 57) or key == 45 or key == 46 or
			(key == 32 and query ~= "")) then
		return query .. string.char(key)
	end
	if key == KEY_BACKSPACE and query ~= "" then
		return query:sub(1, -2)
	elseif key == KEY_ESCAPE and query ~= "" then
		return ""
	end
	return nil
end

-- **The characters come from TextInput** ([V2_TYPING]): the layout and
-- shift make them, so "_" is Shift+"-" on a Finnish keyboard; KeyDown's
-- key code knew neither. A space only once something is typed: before
-- that Space is the selected row's, after it only Enter runs one
-- (spaced()). go(query) draws the screen again.
local function on_typed(root, query, go)
	root:SubscribeToStackEvent("TextInput", function(_, data)
		local focus = magic.ui.focusElement
		if focus and focus:GetTypeName() == "LineEdit" then return end
		if magic.input:GetQualifierDown(magic.QUAL_CTRL) then return end
		local t = data:GetString("Text")
		if t == "" or (t == " " and query == "") then return end
		uistack.main:pop(root)
		go(query .. t)
	end)
end

-- Whether a row's press is Space typed into a search, which is not a
-- press: a focused Button presses itself on Space (Urho3D's OnKey)
local function spaced(query)
	return query ~= "" and magic.input:GetKeyDown(magic.KEY_SPACE)
end

local browse, settings

-- [SAVE_CONTEXT_MENU] An entry's actions at x, y: Continue and the app's
-- own, and Cancel, which Escape and a press beside it are
local function context_menu(e, x, y)
	log:info("launch_menu: the actions of " .. e.label)
	local root = uistack.main:push({desc = "the actions of " .. e.label})
	local menu = ui_utils.vertical_menu(root)
	ui_utils.dim_behind(menu.window, "the actions of " .. e.label)
	for _, a in ipairs(e.actions) do
		menu:add(a.label, function()
			uistack.main:pop(root)
			log:info("launch_menu: " .. a.label .. " on " .. e.label)
			a.run()
		end)
	end
	menu:add("Cancel", function() uistack.main:pop(root) end)
	local w = menu.window
	w:SetAlignment(HA_LEFT, magic.VA_TOP)
	w:SetPosition(math.max(0, math.min(x, root.width - w.width)),
			math.max(0, math.min(y, root.height - w.height)))
end
-- How long a finger is held on a save's row for its actions
local LONG_PRESS_US = 600000

-- [SAVE_CONTEXT_MENU] A save's actions by a right click on its row, or
-- a finger held on it, in a list of `items` ({button, entry}) on root:
-- Saves, and Home's Continue and search ([CONTINUE_CONTEXT_MENU]), where
-- a row that is not a save gets nothing. The click carries the UI's
-- coordinates; a touch's own are the screen's, so it only says that a
-- finger is down.
local function save_menus(root, items)
	local function row_at(x, y)
		for _, item in ipairs(items) do
			local p, sz = item.button.screenPosition, item.button.size
			if x >= p.x and y >= p.y and x < p.x + sz.x and y < p.y + sz.y then
				return item
			end
		end
		return nil
	end
	local touching, held, moved = false, nil, 0
	root:SubscribeToStackEvent("TouchBegin", function()
		touching, moved = true, 0
	end)
	root:SubscribeToStackEvent("TouchMove", function(_, d)
		moved = moved + math.abs(d:GetInt("DX")) + math.abs(d:GetInt("DY"))
		if moved > 20 then held = nil end
	end)
	root:SubscribeToStackEvent("TouchEnd", function()
		touching, held = false, nil
	end)
	root:SubscribeToStackEvent("MouseButtonUp", function() held = nil end)
	root:SubscribeToStackEvent("UIMouseClick", function(_, d)
		local x, y = d:GetInt("X"), d:GetInt("Y")
		local item = row_at(x, y)
		if not (item and item.entry.kind == "save") then return end
		if d:GetInt("Button") == magic.MOUSEB_RIGHT then
			context_menu(item.entry, x, y)
		else
			held = {item = item, x = x, y = y, us = api.get_time_us()}
		end
	end)
	root:SubscribeToStackEvent("Update", function()
		if held and touching and
				api.get_time_us() - held.us >= LONG_PRESS_US then
			local h = held
			held = nil
			context_menu(h.item.entry, h.x, h.y)
		end
	end)
end

-- [LIVELY_MENU] **The "now" strip** on Home: what is going on, from what
-- is already fetched -- the servers with players (Starport's), the
-- packages an Aitta listed in the last 14 days, the Hearth's
-- announcements and most active threads, at most 3 of each but the
-- announcements. Empty when none is: an empty strip reads deader than
-- none. A title is the feed's plain text, cut to fit the row.
local NOW_DAYS = 14
local function now_rows()
	local out, t = {}, os.time()
	local function cut(s, n)
		return #s <= n and s or s:sub(1, n - 3):gsub(
				"[\192-\255][\128-\191]*$", "") .. "..."
	end
	local servers, aitta_run = {}, nil
	for _, e in ipairs(entries) do
		if e.kind == "server" and (e.players or 0) > 0 then
			servers[#servers + 1] = e
		end
		if e.id == "extension/launch_menu/aitta" then aitta_run = e.run end
	end
	table.sort(servers, function(a, b) return a.players > b.players end)
	for i = 1, math.min(3, #servers) do
		local e = servers[i]
		out[#out + 1] = {label = e.label, kind = "now", glyph = "🌐",
			badge = e.players .. " playing", description = e.badge,
			run = e.run}
	end
	local n = 0
	for _, r in ipairs(news.releases or {}) do
		if n < 3 and aitta_run and t - r.time < NOW_DAYS * 86400 then
			n = n + 1
			out[#out + 1] = {label = cut(r.key .. " " .. r.version, 50),
				kind = "now", glyph = "■", badge = "updated " .. ago(r.time, t),
				description = "New on Aitta: " .. r.key .. " " .. r.version,
				run = aitta_run}
		end
	end
	local feed = news.feed
	local host = feed and feed.url:gsub("^https?://", "")
	local function thread(th, badge)
		out[#out + 1] = {label = cut(th.title, 50), kind = "now", glyph = "●",
			badge = badge, description = th.title .. "   on " .. host ..
					", written " .. ago(th.last, t),
			run = function()
				stale = true
				local ok, why = api.open_hearth_thread(th.id)
				if not ok then log:warning(tostring(why)) end
			end}
	end
	for _, th in ipairs(feed and feed.announcements or {}) do
		thread(th, "News")
	end
	for i, th in ipairs(feed and feed.active or {}) do
		if i <= 3 then thread(th, th.posts .. " posts") end
	end
	return out
end

-- **Home's selection is an item, not a place** ([LAUNCHER_SELECTION_JUMP],
-- user): Home drawn again (the Hearth's rows arriving above the last
-- used one) puts it back on the item it was on, by what the item is, and
-- scrolls to it. A new search starts from its first row.
local home_sel = nil -- {query, id}
local function ident(e)
	return tostring(e.key or e.id or (tostring(e.kind) .. ":" ..
			tostring(e.label)))
end

local function home(query)
	local t0 = api.get_time_us()
	local width = math.min(magic.ui.root.width - 40, 760)
	-- Short on a narrow screen, where the long one stretched the window
	-- ([BROWSE_TWEAKS]; simplified: by the screen's width, not the text's)
	local root, window = screen("launch_menu", width,
			magic.ui.root.width < 760 and "Type to search" or
			"Type to search apps, saves and servers", query)
	local view = ui_utils.list_view(window, width - 32,
			magic.ui.root.height - 24 - 160)
	local items = {}
	local function row(e, badge, run)
		items[#items + 1] = {button = view:row(e, badge), entry = e,
			action = function()
				if spaced(query) then return end
				log:info("launch_menu: " .. e.kind .. " " .. e.label)
				run()
			end}
	end
	news.query = query
	if #query < SEARCH_MIN then
		local strip = now_rows()
		if #strip > 0 then
			view:header("Now")
			local said = {}
			for _, e in ipairs(strip) do
				row(e, nil, e.run)
				said[#said + 1] = e.label .. " (" .. e.badge .. ")"
			end
			-- What a check waits for
			log:info("launch_menu: now: " .. table.concat(said, "; "))
		end
		local cont = recent(entries, CONTINUE_MAX)
		if #cont > 0 then
			view:header("Continue")
			for _, e in ipairs(cont) do row(e, nil, e.run) end
		else
			-- [KIT_BOARD_START] Nothing used yet: one thing to start with,
			-- in plain words, which else is behind Apps
			for _, e in ipairs(entries) do
				if (e.id or ""):find("/workbench/board$") then
					view:header("Start here")
					row(e, "", e.run)
				end
			end
		end
		-- The ways in: one list per kind
		view:header("Browse")
		for _, kind in ipairs({"app", "save", "server", "catalog"}) do
			local n = 0
			for _, e in ipairs(entries) do
				if e.kind == kind then n = n + 1 end
			end
			-- Servers always: its screen has the LAN, the public lists
			-- and Join by address
			if n > 0 or kind == "server" then
				row({label = KIND_TITLE[kind], kind = "browse",
					glyph = kind == "server" and "🌐" or nil,
					description = n > 0 and n .. " to choose from" or
						"On the LAN, joined before, or public"},
					n > 0 and tostring(n) or "",
					function() browse(kind, "", "recent") end)
			end
		end
		view:header("Menu")
		row({label = "Settings", kind = "settings", description =
				"Display and sound, keys, Luanti and developer settings."},
				nil, function() settings() end)
	else
		-- At most SEARCH_CAP a kind, the best first; Browse has the rest.
		-- One character matches nearly everything, and a row is ~0.6 ms
		-- to make: a screenful then, SHORT_CAP a kind ([FRAME_WORK]: 68
		-- rows were 41 ms a keypress)
		local cap = #query < 2 and SHORT_CAP or SEARCH_CAP
		for _, group in ipairs(search(entries, query)) do
			view:header(KIND_TITLE[group.kind] .. (#group > cap and
					", " .. cap .. " of " .. #group or ""))
			for i = 1, math.min(#group, cap) do
				local e = group[i]
				row(e, nil, e.run)
			end
		end
		if #items == 0 then
			text(view.list, "Nothing matches \"" .. query ..
					"\" (Backspace, Escape)", nil, "dim")
		end
	end
	view:fit()

	-- The selection's description, under the list
	local desc = text(window, "", 13, "dim")
	desc:SetWordwrap(true)
	desc:SetFixedWidth(width - 32)
	desc:SetFixedHeight(40)

	local nav = ui_utils.bind_button_menu(root, items, function(key)
		local q = search_key(key, query)
		if q then
			uistack.main:pop(root)
			home(q)
			return true
		end
		if key == KEY_ESCAPE then
			-- On the web Escape on Home does nothing: the page is the
			-- launcher, and a browser tab has its own close
			if not web then
				ui_utils.show_confirm_dialog("Quit Buildat?",
						function() api.quit() end, nil, "Quit", nil,
						{yes_focused = true, yes_key = magic.KEY_Q})
			end
			return true
		end
	end)
	on_typed(root, query, home)
	save_menus(root, items)
	local held = false
	nav:on_change(function(button, selected, index, by_mouse)
		local item = index and items[index]
		if not (selected and item) then return end
		local e = item.entry
		home_sel = {query = query, id = ident(e)}
		desc.text = (e.badge and e.badge .. ": " or "") ..
				(e.description or "")
		if not held then
			held = true
			hold(root, window)
		end
		if not by_mouse then view:show(button) end
	end)
	local kept = home_sel and home_sel.query == query and home_sel.id
	for i, item in ipairs(kept and items or {}) do
		if ident(item.entry) == kept then
			item.button:SetFocus(true)
			-- What a check waits for
			log:info("launch_menu: the selection kept on " ..
					tostring(item.entry.label) .. ", row " .. i)
			break
		end
	end
	log:info("launch_menu: " .. #items .. " rows" ..
			(query ~= "" and " for \"" .. query .. "\"" or "") .. " in " ..
			math.floor((api.get_time_us() - t0) / 1000) .. " ms" ..
			(items[1] and items[1].entry and
				", first " .. tostring(items[1].entry.label) ..
				" (" .. tostring(items[1].entry.icon) .. ")" or ""))
end

-- One kind's list, searchable and sorted, with the selection's detail
-- panel beside it: Enter or a double-click runs the primary action, Right
-- or Tab moves into the panel's actions, Left or Escape back. On a narrow
-- screen the panel is under the list.
-- simplified: one scrolled list rather than pages; hundreds of rows are
-- hundreds of buttons, which is fine at this size.
-- Servers is a screen of its own, every launch UI's ([SERVERS_SCREEN];
-- extensions/launch_menu/screens.lua)
browse = function(kind, query, by)
	if kind == "server" then
		local ok, why = api.launch("extension/launch_menu/servers")
		if not ok then log:warning(tostring(why)) end
		return
	end
	local narrow = magic.ui.root.width < 760
	local width = math.min(magic.ui.root.width - 40, 1000)
	local list_w = narrow and width - 32 or width - 32 - PANEL_WIDTH - 12
	local root, window = screen("launch_menu " .. kind, width,
			narrow and KIND_TITLE[kind] .. " (type to search)" or
			KIND_TITLE[kind] .. "   (type to search; Ctrl+S sorts by " ..
			(by == "name" and "recent use" or "name") .. ")", query)
	local of_kind = {}
	for _, e in ipairs(entries) do
		if e.kind == kind then of_kind[#of_kind + 1] = e end
	end
	local body = window:CreateChild("UIElement")
	body:SetLayout(narrow and LM_VERTICAL or LM_HORIZONTAL, 12,
			magic.IntRect(0, 0, 0, 0))
	local room = magic.ui.root.height - 24 - 120 - (narrow and 200 or 0)
	local view = ui_utils.list_view(body, list_w, room)
	local panel = body:CreateChild("UIElement")
	panel:SetLayout(LM_VERTICAL, 6, magic.IntRect(0, 0, 0, 0))
	panel:SetFixedWidth(narrow and width - 32 or PANEL_WIDTH)
	-- A height that holds most entries' panels, so that hold() keeps the
	-- window about centred; a longer one runs on below it.
	-- simplified: one taller than the room under the window lifts the
	-- window, rows and all, by the overrun (hold(), mostly a narrow
	-- screen's, the panel under the list), and one taller than the screen
	-- still runs off it; a panel of a fixed height that scrolls would lift
	-- both
	panel.minHeight = math.min(room, 220)

	local shown = search(of_kind, #query < SEARCH_MIN and "" or query,
			by)[1] or {}
	local items = {}
	local action_buttons = {}
	local current = nil
	-- **A clicked row is locked** (user, 2026-10-06): amber, and the
	-- panel is its while the mouse crosses other rows on the way to the
	-- panel's buttons. Another click locks another; an arrow key lets go,
	-- and the panel follows the selection again.
	local locked = nil
	local lock
	local last_click = {}
	for _, e in ipairs(shown) do
		local item = {entry = e}
		item.button = view:row(e)
		-- Enter runs it; a click locks it and a second one runs it
		item.action = function()
			if spaced(query) then return end
			local t = api.get_time_us()
			local enter = magic.input:GetKeyDown(magic.KEY_RETURN) or
					magic.input:GetKeyDown(magic.KEY_KP_ENTER)
			if enter or (last_click[e] and t - last_click[e] < 500000) then
				log:info("launch_menu: " .. e.kind .. " " .. e.label)
				e.run()
			elseif not enter then
				lock(item)
			end
			last_click[e] = t
		end
		items[#items + 1] = item
	end
	if #items == 0 then
		text(view.list, query == "" and "Nothing here yet" or
				"Nothing matches \"" .. query .. "\" (Backspace, Escape)",
				nil, "dim")
	end
	view:fit()

	local now = os.time()
	local function fill(e)
		panel:RemoveAllChildren()
		action_buttons = {}
		text(panel, e.label, 18)
		text(panel, KIND_TITLE[kind] .. (e.badge and ", " .. e.badge or ""),
				12, "dim")
		if e.description and e.description ~= "" then
			local d = text(panel, e.description, 13, "dim")
			d:SetWordwrap(true)
			d:SetFixedWidth(narrow and width - 32 or PANEL_WIDTH)
		end
		if e.size then
			text(panel, string.format("Size: %.1f MB", e.size / 1048576),
					12, "dim")
		end
		text(panel, e.last and "Last used " .. ago(e.last, now) or
				"Not used yet", 12, "dim")
		for i, a in ipairs(e.actions) do
			local b = panel:CreateChild("Button")
			-- The first is the thing's own: Play, Continue, Join
			if i == 1 then b:SetStyle("PrimaryButton") else b:SetStyleAuto() end
			b:SetLayout(LM_VERTICAL, 0, magic.IntRect(10, 3, 10, 3))
			b:SetFixedHeight(ROW_HEIGHT)
			b:SetFocusMode(magic.FM_FOCUSABLE)
			local t = text(b, a.label)
			t:SetName("ButtonText")
			magic.SubscribeToEvent(b, "Released", function()
				log:info("launch_menu: " .. a.label .. " on " .. e.label)
				a.run()
			end)
			action_buttons[#action_buttons + 1] = b
		end
	end
	-- The locked row's label in the main button's amber. Not the
	-- PrimaryButton style: a style brings a size of its own, and the rows
	-- then overlapped
	local function amber(item, on)
		local label = item.button:GetChild("ButtonText")
		if label then
			label.color = magic.Color(ui_utils.rgb(on and "main" or "text"))
		end
	end
	lock = function(item)
		if item == locked then return end
		if locked then amber(locked, false) end
		locked = item
		if item then amber(item, true) end
		log:info("launch_menu: " .. (item and "locked " .. item.entry.label
				or "unlocked"))
		local subject = item or current
		if subject then fill(subject.entry) end
	end
	local function in_actions()
		for i, b in ipairs(action_buttons) do
			if b:HasFocus() then return i end
		end
		return nil
	end

	local nav = ui_utils.bind_button_menu(root, items, function(key)
		local i = in_actions()
		-- Shift+Tab is Left, and Tab in the panel Down, as in a form
		-- ([BROWSE_TWEAKS])
		if key == KEY_TAB then
			if magic.input:GetQualifierDown(magic.QUAL_SHIFT) then
				key = KEY_LEFT
			elseif i then
				key = KEY_DOWN
			end
		end
		if i then
			-- In the panel: up and down between its actions, Left or
			-- Escape back to the row it is the panel of
			if key == KEY_UP or key == KEY_DOWN then
				local n = #action_buttons
				local j = (i - 1 + (key == KEY_DOWN and 1 or -1)) % n + 1
				action_buttons[j]:SetFocus(true)
				return true
			elseif key == KEY_LEFT or key == KEY_ESCAPE then
				local back = locked or current
				if back then back.button:SetFocus(true) end
				log:info("launch_menu: back to the row")
				return true
			end
			return key == KEY_RIGHT or key == KEY_TAB
		end
		if (key == KEY_RIGHT or key == KEY_TAB) and action_buttons[1] then
			action_buttons[1]:SetFocus(true)
			log:info("launch_menu: into the panel")
			return true
		end
		if key == KEY_LEFT then return true end
		if key == KEY_UP or key == KEY_DOWN or key == magic.KEY_PAGEUP or
				key == magic.KEY_PAGEDOWN then
			lock(nil)
		end
		if key == magic.KEY_S and
				magic.input:GetQualifierDown(magic.QUAL_CTRL) then
			uistack.main:pop(root)
			browse(kind, query, by == "name" and "recent" or "name")
			return true
		end
		local q = search_key(key, query)
		if q then
			uistack.main:pop(root)
			browse(kind, q, by)
			return true
		end
		if key == KEY_ESCAPE then
			uistack.main:pop(root)
			log:info("launch_menu: " .. kind .. " closed")
			return true
		end
	end)
	on_typed(root, query, function(q) browse(kind, q, by) end)
	save_menus(root, items)
	hold(root, window)
	nav:on_change(function(button, selected, index, by_mouse)
		local item = index and items[index]
		if not (selected and item) or item == current then return end
		current = item
		if not locked then fill(item.entry) end
		if not by_mouse then view:show(button) end
	end)
	log:info("launch_menu: " .. kind .. ", " .. #items .. " rows" ..
			(query ~= "" and " for \"" .. query .. "\"" or "") ..
			", by " .. by)
end

-- **Logs and errors** ([LOG_REACH]): where the log is, and the caught
-- errors in full for a report -- a tester's Lua error could not be copied
-- off the red line, and the log is in a hidden folder
local function logs()
	local width = math.min(magic.ui.root.width - 40, 760)
	local root, window = screen("launch_menu logs", width,
			"Logs and errors", "")
	local path = api.log_path() or ""
	local where = text(window, path ~= "" and "The log: " .. path or
			"No log file here: see the browser's console (F12).", 14)
	where:SetWordwrap(true)
	where:SetFixedWidth(width - 32)
	local view = ui_utils.list_view(window, width - 32, 200)
	local status = text(window, "", 13, "dim")
	local items = {}
	local function row(e, run)
		items[#items + 1] = {button = view:row(e), action = function()
			local ok, why = run()
			status.text = ok and ok ~= true and ok or (ok and "Done" or
					tostring(why))
			log:info("launch_menu: logs: " .. status.text)
		end}
	end
	if path ~= "" then
		row({label = "Copy the path", glyph = "□"}, function()
			ui_utils.copy(path)
			return "The path is on the clipboard"
		end)
		if not web then
			row({label = "Open the log folder", glyph = "▶"}, function()
				local ok, why = api.open_log_folder()
				return ok and "Opened" or nil, why
			end)
		end
	end
	row({label = "Copy the last errors", glyph = "□"}, function()
		ui_utils.copy(api.recent_errors() or "")
		return "The last errors, with the version, are on the clipboard"
	end)
	view:fit()
	ui_utils.bind_button_menu(root, items, function(key)
		if key == KEY_ESCAPE then
			uistack.main:pop(root)
			return true
		end
	end)
	log:info("launch_menu: logs shown")
end

-- **Settings**, one tree: each part once. The Keys screen is
-- preferences.lua's (api.show_key_settings), the game settings window's
-- keys page being the same.
settings = function()
	local width = math.min(magic.ui.root.width - 40, 760)
	local root, window = screen("launch_menu settings", width,
			"Settings", "")
	local view = ui_utils.list_view(window, width - 32,
			magic.ui.root.height - 200)
	local items = {}
	local function row(e, run)
		items[#items + 1] = {button = view:row(e), entry = e, action = run}
	end
	local by_section = {}
	for _, e in ipairs(entries) do
		if e.section then
			by_section[e.section] = by_section[e.section] or {}
			table.insert(by_section[e.section], e)
		end
	end
	-- The tree's own sections, then any other a tile names, by name
	local sections = {"Display and sound", "Controls", "Luanti",
			"Logs and errors", "Developer"}
	local known = {}
	for _, section in ipairs(sections) do known[section] = true end
	local others = {}
	for section in pairs(by_section) do
		if not known[section] then others[#others + 1] = section end
	end
	table.sort(others)
	for _, section in ipairs(others) do sections[#sections + 1] = section end
	for _, section in ipairs(sections) do
		if section == "Logs and errors" then
			view:header(section)
			row({label = "Logs and errors", glyph = "⌗", description =
					"Where the log is, and the errors caught since the " ..
					"client started, to copy into a report."}, logs)
		elseif section == "Controls" then
			view:header(section)
			row({label = "Keys", glyph = "⌨", description = "Every app's keys, the " ..
					"shared ones that bind them all at once, and the " ..
					"client's own."}, function() api.show_key_settings() end)
		elseif by_section[section] then
			view:header(section)
			for _, e in ipairs(by_section[section]) do row(e, e.run) end
		end
	end
	view:fit()
	local desc = text(window, "", 13, "dim")
	desc:SetWordwrap(true)
	desc:SetFixedWidth(width - 32)
	desc:SetFixedHeight(40)
	local nav = ui_utils.bind_button_menu(root, items, function(key)
		if key == KEY_ESCAPE then
			uistack.main:pop(root)
			return true
		end
	end)
	local held = false
	nav:on_change(function(button, selected, index)
		local item = index and items[index]
		if selected and item then
			desc.text = item.entry.description or ""
			if not held then
				held = true
				hold(root, window)
			end
		end
	end)
	-- What a check waits for
	log:info("launch_menu: settings, " .. #items .. " rows")
end

-- launch_action is -a's kind/name/id, run over Home as picking it would
function M.boot(launch_action)
	stale = false
	entries = gather()
	home("")
	local net = require("buildat/core/network")
	net = net.unseen_counts and net or net.safe
	local t = os.time()
	if not web and net.unseen_counts and
			(unseen_asked == nil or t - unseen_asked >= 60) then
		unseen_asked = t
		net.unseen_counts(function(address, n)
			local was = unseen[address]
			unseen[address] = n > 0 and n or nil
			log:info("launch_menu: " .. address .. " has " .. n .. " new")
			-- Home drawn again with the mark, if it is what is shown
			local top = uistack.main:top()
			if was ~= unseen[address] and top and
					top:GetName():find(": launch_menu$") then
				M.refresh()
			end
		end)
	end
	-- Starport's list fetched once a run, as the Servers screen does: a
	-- server listed since the last fetch is in no other source
	-- ([JOINED_TLS_SERVERS]). Only the Starports already accepted are
	-- asked; Home is drawn again if the list changed and Home is shown.
	if not starport_fetched then
		starport_fetched = true
		local sp = require("buildat/core/starport")
		sp = sp and (sp.fetch and sp or sp.safe)
		if sp and sp.fetch and sp.kept_rows then
			local function said(rows)
				local t = {}
				for _, r in ipairs(rows) do
					t[#t + 1] = tostring(r.address) .. " " .. tostring(r.name)
				end
				return table.concat(t, "\n")
			end
			local before = said(sp.kept_rows())
			sp.fetch(function()
				local top = uistack.main:top()
				if said(sp.kept_rows()) ~= before and top and
						top:GetName():find(": launch_menu$") then
					M.refresh()
				end
			end)
		end
	end
	-- [LIVELY_MENU] The strip's Hearth feed and Aitta's newest, once a
	-- run, from hosts already accepted; Home drawn again when either
	-- brought something and Home is shown with nothing typed (a search
	-- under way keeps its rows)
	if not news.fetched then
		news.fetched = true
		local function again()
			local top = uistack.main:top()
			if top and top:GetName():find(": launch_menu$") and
					news.query == "" and #now_rows() > 0 then
				M.refresh()
			end
		end
		local sp = require("buildat/core/starport")
		sp = sp and (sp.hearth_feed and sp or sp.safe)
		if sp and sp.hearth_feed then
			sp.hearth_feed(function(f)
				news.feed = f
				if f then again() end
			end)
		end
		local aitta = require("buildat/core/aitta")
		aitta = aitta and (aitta.recent_releases and aitta or aitta.safe)
		if aitta and aitta.recent_releases then
			aitta.recent_releases(function(list)
				news.releases = list
				if #list > 0 then again() end
			end)
		end
	end
	local fell_back = api.launch_ui_fell_back and api.launch_ui_fell_back()
	if fell_back then
		ui_utils.show_message_dialog("The launch UI \"" .. fell_back ..
				"\" did not load, so this menu is shown instead.\n\n" ..
				"The log has the error.")
	end
	-- [WIN_MINIDUMP]: the last crash's dump, once
	local dump = api.crash_dump_untold and api.crash_dump_untold()
	if dump then
		ui_utils.show_message_dialog("Buildat crashed last time and left " ..
				"a crash dump:\n\n" .. dump .. "\n\nTo report it, attach " ..
				"that file and the log beside it.")
	end
	if launch_action then
		launch_action = launch_action:gsub("^game/", "app/")
		for _, e in ipairs(entries) do
			if e.key == launch_action or e.id == launch_action then
				log:info("Launch action: " .. launch_action)
				e.run()
				return
			end
		end
		-- One not listed here: the ways to a server ([SERVERS_SCREEN])
		if api.launch(launch_action) then
			log:info("Launch action: " .. launch_action)
			return
		end
		log:warning("Launch action " .. launch_action .. " is not here")
	end
end

-- What the client asks a launch UI for: see launch_menu/init.lua's own,
-- which these are
function M.app_loading(what)
	log:info("launch_menu: the app is loading a " .. tostring(what))
end

function M.in_app()
	for _, e in ipairs(uistack.main.stack) do
		local ok, name = pcall(function() return e:GetName() end)
		if ok and name and name:find(GAME_RUNNING, 1, true) then
			return true
		end
	end
	return false
end

M.show_dead_server = ui_utils.show_dead_server

local function to_home()
	if uistack.main.stack[1] then
		pcall(function()
			uistack.main:pop_to(uistack.main.stack[1], true)
		end)
	end
	M.boot()
end

-- Drawn again, as at boot: what it lists has changed under it
M.refresh = to_home

-- [CMD_EVENT] `event join <address>`: a scripted run joins as the Join
-- screen would, with the launcher under the game (apps/aitta/review_check.sh)
magic.SubscribeToEvent("command_seq:join", function(event_type, event_data)
	api.join_server(event_data:GetString("Param"))
end)

-- **Frames only when something changes** ([CLIENT_IDLE_FRAMES]) while one
-- of the launcher's own screens is on top: input, a fetch's answer and a
-- screen that comes or goes bring theirs, and SETTLE_US after each for what
-- settles over a few (a layout, a page's keys). Anything else on top (a
-- connect's or a start's wait, an extension's screen, a game) draws each
-- turn, unless a game asks itself; so does the menu over the room
-- (launch_menu_attract).
local SETTLE_US = 300000
local STILL = {launch_menu = true, ["launch_menu app"] = true,
		["launch_menu save"] = true, ["launch_menu catalog"] = true,
		["launch_menu settings"] = true, ["launch_menu logs"] = true,
		["launch_menu keys"] = true, ["launch UIs"] = true,
		preferences = true, servers = true, join_by_address = true,
		show_message_dialog = true, show_confirm_dialog = true,
		["network permission dialog"] = true}
local idling = false
local function idle_frames()
	local top = uistack.main:top()
	local desc = top and top:GetName():match(": (.*)$")
	local on = desc ~= nil and (STILL[desc] or
			desc:find("^the actions of ") ~= nil) and not M.in_app() and
			not ui_utils.in_app and api.launch_ui_name() == "launch_menu"
	-- (a game's own from game_running() on, screens.lua)
	if on or (idling and not M.in_app()) then
		api.idle(on)
	end
	idling = on
	if on and api.get_time_us() - api.woken() < SETTLE_US then
		api.redraw()
	end
end

magic.SubscribeToEvent("Update", function()
	idle_frames()
	if deferred then
		local f = deferred
		deferred = nil
		f()
	end
	if not stale then return end
	local top = uistack.main:top()
	if top and top:GetName():find(": launch_menu$") then
		log:info("launch_menu: back on Home, drawn again")
		M.refresh()
	end
end)

function M.leave_app()
	if not M.in_app() and not api.local_server_running() then
		return false
	end
	-- The stack comes down before the sweep: the screens over Home are
	-- the app's own, and leave_to_menu takes their elements with it
	if uistack.main.stack[1] then
		pcall(function()
			uistack.main:pop_to(uistack.main.stack[1], true)
		end)
	end
	api.leave_to_menu()
	magic.input:SetMouseVisible(true, "back to the launcher")
	M.boot()
	log:info("launch_menu: back to Home")
	return true
end

return M
-- vim: set noet ts=4 sw=4:
