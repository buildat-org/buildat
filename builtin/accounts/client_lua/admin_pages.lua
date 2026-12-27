-- Buildat: builtin/accounts/client_lua/admin_pages.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- accounts.lua's Server window pages Starport, Health, Statistics and
-- Updates, moved out of it. accounts.lua runs this file last and passes
-- its locals in A; A.page() and A.sw() read its page state and Server
-- window table, which change, when the code runs. Returned: the page
-- functions accounts.lua calls, and sp_panel as a function.
return function(A)
local admin_public_address, back_button, button, DIM =
		A.admin_public_address, A.back_button, A.button, A.DIM
local draw_sidebar, dropdown, field, health =
		A.draw_sidebar, A.dropdown, A.field, A.health
local admin, log, M, magic, open_page, own =
		A.own.admin, A.log, A.M, A.magic, A.open_page, A.own
local page_text, page_window, rgb, row =
		A.page_text, A.page_window, A.rgb, A.row
local ui_utils, WARN =
		A.ui_utils, A.WARN
local health_page, health_capture, updates_page
local starport_page, sp_panel

-- The Starport page's listing as being edited, kept over its redraws (a
-- dropdown's choice redraws it); nil to take the server's config again
local draft = nil
--
-- **The server's Starport page** ([STARPORT] 10g): starport.json, which
-- builtin/starport_announce writes and watches, and what each Starport last
-- answered. The admin's only; the server checks.
--
-- The keys whose values are lists, empty ones too (the sandbox has no
-- metatables to mark them by)
local ARRAY_KEYS = {starports = true, tags = true, languages = true}
local function encode(v, as_array)
	local t = type(v)
	if t == "nil" then
		return "null"
	elseif t == "boolean" or t == "number" then
		return tostring(v)
	elseif t == "string" then
		return '"' .. v:gsub('[%c"\\]', function(c)
			local map = {['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n',
				['\r'] = '\\r', ['\t'] = '\\t'}
			return map[c] or string.format("\\u%04x", c:byte())
		end) .. '"'
	end
	local out = {}
	if as_array or v[1] ~= nil then
		for _, x in ipairs(v) do
			out[#out + 1] = encode(x)
		end
		return "[" .. table.concat(out, ",") .. "]"
	end
	if next(v) == nil then
		return "{}"
	end
	for k, x in pairs(v) do
		out[#out + 1] = encode(tostring(k)) .. ":" .. encode(x, ARRAY_KEYS[k])
	end
	return "{" .. table.concat(out, ",") .. "}"
end
assert(encode({a = {1, "x\n"}}) == '{"a":[1,"x\\n"]}')
assert(encode({starports = {}}) == '{"starports":[]}')

local starport_info = nil
local starport_help
buildat.sub_packet("starport:config", function(data)
	local page_kind, page_back = A.page()
	starport_info = buildat.parse_json(data)
	-- What the server has now is what is edited
	draft = nil
	-- Starport on or off changes whether IDs are taken: My account's link
	buildat.send_packet("accounts:get_hello", "")
	if page_kind == "starport" then
		starport_page(page_back, sp_panel)
	elseif page_kind == "health" then
		health_page(page_back)
	end
end)

-- The listing's text fields, and its choices ([STARPORT] 3): a choice not
-- made is a red "?", sent as it is, which the Starport refuses saying what
-- it wants
local TEXT_FIELDS = {
	{"name", "Name"}, {"description", "Description"},
	{"address", "Public address"},
	{"signup_url", "Sign-up address (access external)"},
	{"region", "Region"}, {"fleet", "Fleet (id:code)"}, {"pool", "Pool"},
	{"tags", "Tags"},
	{"languages", "Languages"},
}
local CHOICES = {
	{"kind", "Kind", {"world", "arena", "app", "other"}},
	{"audience", "Audience", {"everyone", "teen", "adult"}},
	-- Derived from the Accounts page unless one of the two the server
	-- cannot know (10g)
	{"access", "Access", {"auto", "password", "external"}},
}
local DESCRIPTORS = {
	{"violence", "Violence", {"none", "cartoon", "realistic"}},
	{"chat", "Chat", {"none", "moderated", "unmoderated"}},
	{"ugc", "Player content", {"none", "moderated", "unmoderated"}},
	{"language", "Bad language", {"no", "yes"}},
	{"sexual", "Sexual content", {"no", "yes"}},
	{"drugs", "Drugs", {"no", "yes"}},
	{"purchases", "Purchases", {"no", "yes"}},
	{"gambling", "Gambling", {"no", "yes"}},
	{"personal_data", "Personal data", {"no", "yes"}},
}
local ERROR = magic.Color(rgb("error"))

-- **What the Starport page is, and what goes in each field** ([STARPORT]
-- 10g): a window over the page, its text scrolling
local STARPORT_HELP = {
	"# What this page is",
	"Starports are directories of public servers: players find servers in "..
	"their lists, and log in with a Starport ID where a server allows it. "..
	"These panels decide whether this server is listed, on which Starports, "..
	"and what the listing says (Starports, The listing), and who may join by "..
	"a Starport ID: off, anyone, approved only (ID logins).",
	"Everything here is kept in this app's starport.json beside its saves. "..
	"The server reads that file again within seconds of a change, so it can "..
	"also be edited by hand or by a script, and nothing has to restart.",
	"# Starport: on / off",
	"Off: the server is on no list and accepts no Starport IDs. The "..
	"Starports are told at once and keep the listing for when it is turned "..
	"back on.",
	"# Unlisted",
	"Yes: the server stays off the public lists but still accepts Starport "..
	"IDs. This is for a private community that wants Starport logins "..
	"without advertising itself.",
	"# The Starports",
	"Each Starport the server announces to, with what it last answered: "..
	"listed; unlisted; unclaimed (an operator has not claimed it yet); "..
	"filtered out by that Starport's own rules; refused, with the reason "..
	"(a field it does not accept, for one); or unreachable.",
	"Listing id and claim code: to be listed, the listing is claimed by an "..
	"operator account on that Starport. Join the Starport app, set a "..
	"contact e-mail, and claim the listing there with this id and code. "..
	"Anyone with the code can claim it: keep it among this server's admins. "..
	"(A server in a fleet is claimed by the fleet line instead.)",
	"Accounts linked to its IDs: how many of this server's accounts log in "..
	"with an ID from that Starport. Removing the Starport stops their ID "..
	"logins; an admin can give them passwords on the Accounts page.",
	"Follows: the blocklists of that Starport this server subscribes to. "..
	"An ID they ban cannot join, and its account here cannot log in with a "..
	"password either, unless it is an admin or a moderator.",
	"Add a Starport: its address. A host name alone, like "..
	"starport.example.org, means http://starport.example.org:29595, "..
	"Starport's own port. A Starport behind an https proxy is written "..
	"https://starport.example.org. With none added, the field has "..
	"https://starport.buildat.org in it; turning Starport IDs on with none "..
	"added adds that one, unlisted.",
	"# The listing",
	"What the Starport shows about this server. Nothing is sent until you "..
	"press Save the listing. A dropdown with a red ? is a choice not made "..
	"yet, which the Starport refuses (its status then says which). An "..
	"unlisted server may leave them out; its name is then its address.",
	"Name: what the list shows, 1 to 60 characters. Example: Lakeside "..
	"builders' plans.",
	"Description: a sentence or two, up to 500 characters. Example: A shared "..
	"floor plan for the lakeside house; visitors welcome to look.",
	"Public address: where players reach this server. If it is empty, the "..
	"address the announcement comes from and this server's own port are "..
	"used. Behind a proxy with TLS, use its https:// address: clients join "..
	"through a secure WebSocket, and the Starport checks the server "..
	"through it. Examples: https://fp.example.org, fp.example.org:30000. "..
	"If this page was opened by https at an address outside this machine "..
	"and the LAN, an empty field is filled with that address.",
	"Sign-up address: with access \"external\" only, where an account is "..
	"made before joining. Example: https://example.org/join.",
	"Region: where the server is, for players choosing a nearby one and for a "..
	"pool's choice. Example: eu, us-east.",
	"Fleet: puts this server in a fleet of one operator's servers, shown "..
	"together. The line is the fleet's id and code, from the Fleets page "..
	"of the Starport app. Example: 3312a3640de3:b7896830ad5df4c1.",
	"Pool: servers of a fleet with the same pool name are interchangeable "..
	"(they only split the load); players are sent to the least busy one. "..
	"Example: main. Empty: this server is its own entry.",
	"Tags: up to 8, lower case, comma separated, for search. Example: "..
	"creative, building, finnish.",
	"Languages: the languages spoken there, comma separated. Example: en, fi.",
	"# Kind",
	"world: a persistent world to come back to. arena: matches that start "..
	"and end. app: not a game -- a tool, a creative or social space (the "..
	"floor planner is one). other: none of these.",
	"# Audience",
	"The server's own rating, like an app store's. everyone: for all ages. "..
	"teen: 13 and over. adult: 18 and over. Starports may hide some "..
	"audiences (the official one leaves adult out), and a player's filters "..
	"and age decide what they see.",
	"# Access",
	"auto: what the Accounts page says (the page shows it), one of open "..
	"(anyone can make an account here), starport (local accounts are "..
	"invite only, and Starport IDs may join) or invite (invite only, no "..
	"Starport IDs).",
	"password: the players share a password to get in. external: an "..
	"account made somewhere else first, at the sign-up address.",
	"# The descriptors: what the server has",
	"Violence: none; cartoon (unrealistic, no blood); realistic.",
	"Chat between players: none; moderated (someone watches it and acts); "..
	"unmoderated.",
	"Player content (builds, images, text players make that others see): "..
	"none; moderated; unmoderated.",
	"Bad language: yes if swearing and the like is common or allowed.",
	"Sexual content: yes if there is any.",
	"Drugs: yes if drug use is shown or a theme.",
	"Purchases: yes if anything costs real money.",
	"Gambling: yes if there are paid random rewards (loot boxes and the "..
	"like) or betting.",
	"Personal data: yes if the server collects personal data beyond play, "..
	"such as e-mail addresses.",
	"A listing for everyone with unmoderated chat or player content is "..
	"reviewed by the Starport's moderators. Moderators may relabel a "..
	"listing that declares less than the server has; its operator gets a "..
	"statement of reasons and can appeal.",
}
-- A heading is a line beginning with "# "

starport_help = function()
	local sw = A.sw()
	if sw.help then
		sw.help:Remove()
	end
	local w = page_window(720)
	-- Over the Starport page (100) and its dropdowns (200)
	w.priority = 300
	-- A click on it is not one off the Server window
	sw.help = w
	page_text(w, "Starport: help")
	local list = w:CreateChild("ListView")
	list:SetStyleAuto()
	list:SetFixedHeight(math.max(160, math.floor(magic.ui.root.height * 0.7)))
	-- The list's inside, less its scroll bar, and a tenth less again:
	-- Urho3D's wrap measures a line a few percent short of what it draws,
	-- more so at some UI scales, and a fixed margin did not cover all
	local width = math.max(100, math.floor((w.width - 60) * 0.9))
	for i, t in ipairs(STARPORT_HELP) do
		if i > 1 and t:sub(1, 2) == "# " then
			local gap = list:CreateChild("UIElement")
			gap:SetFixedHeight(10)
			list:AddItem(gap)
		end
		local x = list:CreateChild("Text")
		x:SetStyleAuto()
		x:SetWordwrap(true)
		x:SetFixedWidth(width)
		if t:sub(1, 2) == "# " then
			x:SetText(t:sub(3))
			x:SetColor(WARN)
		else
			x:SetText(t)
		end
		list:AddItem(x)
	end
	button(w, "Close", function()
		w:Remove()
		local sw = A.sw()
		sw.help = nil
	end)
end

-- **Split in three** ([SERVER_ADMIN_PAGE]; user: one page was long and
-- confusing): the Starports, the listing, and who logs in by an ID
local PANELS = {starports = "Starports", listing = "The listing",
	ids = "ID logins"}
starport_page = function(back, panel, confirm_remove)
	sp_panel = panel
	local w = open_page("starport", "Starport: " .. PANELS[panel], back, 840,
			starport_help)
	local function back_row()
		back_button(w)
	end
	if panel == "ids" then
		local u = own.users
		page_text(w, "Whether players can log in here with a Starport ID "..
				"from a Starport this server is listed on. The Starports "..
				"are set on the Starports panel.", DIM)
		if not u then
			page_text(w, "Waiting for the server...")
			return back_row()
		end
		-- [STARPORT] 10g: off, anyone, approved only
		local ids = u.starport_ids or "off"
		local next_ids = {off = "anyone", anyone = "approved", approved = "off"}
		button(w, ({off = "Starport IDs: off",
			anyone = "Starport IDs: anyone may join",
			approved = "Starport IDs: approved only"})[ids] or ids, function()
			-- Turned on: where the admin reached the server goes along, the
			-- public address of a starport.json that names no Starport yet
			local mode = next_ids[ids] or "off"
			local addr = ids == "off" and admin_public_address()
			admin("setting", "starport_ids", addr and mode .. " " .. addr or
					mode)
		end)
		page_text(w, "Approved only: an ID's first join waits for an admin "..
				"on the Accounts page.", DIM)
		if own.message and own.message ~= "" then
			page_text(w, own.message, WARN)
		end
		return back_row()
	end
	local info = starport_info
	if not info then
		page_text(w, "Waiting for the server...")
		return back_row()
	end
	local c = info.config or {}
	if type(c.starports) ~= "table" then
		c.starports = {}
	end
	local function save()
		buildat.send_packet("starport:config_set", encode(c))
	end
	if info.message and info.message ~= "" then
		page_text(w, info.message, WARN)
	end
	page_text(w, "Kept in the app's starport.json; edits to that file count "..
			"too", DIM)
	if panel == "starports" then
		local r = row(w)
		button(r, c.enabled == false and "Starport: off" or "Starport: on",
				function()
			c.enabled = c.enabled == false
			save()
		end)
		button(r, c.unlisted and "Unlisted: yes (IDs only, no listing)" or
				"Unlisted: no", function()
			c.unlisted = not c.unlisted
			save()
		end)
		for i, s in ipairs(info.starports or {}) do
			page_text(w, tostring(s.url) .. ": " .. tostring(s.status ~= "" and
					s.status or "not announced yet"))
			-- Read-only fields, not text: the two are copied to the
			-- Starport's claim form
			local cr = row(w)
			for _, f in ipairs({{"Listing id", s.listing}, {"Claim code", s.claim}}) do
				local l = page_text(cr, f[1])
				l:SetWordwrap(false)
				l:SetFixedWidth(100)
				local e = cr:CreateChild("LineEdit")
				e:SetStyleAuto()
				e.minHeight = 26
				e.editable = false
				e.textCopyable = true
				e.textSelectable = true
				e:SetText(tostring(f[2] or "-"))
			end
			page_text(w, tostring(s.linked or 0) .. " accounts linked to its IDs" ..
					((s.subscribed and #s.subscribed > 0) and "; follows " ..
					table.concat(s.subscribed, ", ") or ""), DIM)
			if confirm_remove == s.url then
				page_text(w, "Remove it? Its listing is withdrawn at once, and "..
						tostring(s.linked or 0) .. " accounts cannot log in by "..
						"their IDs while it is gone (an admin can give them "..
						"passwords).", WARN)
				local rr = row(w)
				button(rr, "Remove", function()
					table.remove(c.starports, i)
					save()
				end)
				button(rr, "Keep it", function() starport_page(back, panel) end)
			else
				button(w, "Remove " .. tostring(s.url), function()
					starport_page(back, panel, s.url)
				end)
			end
		end
		local add = field(w, "Add a Starport", false, function() end)
		-- One press of Add while none is named ([STARPORT_DEFAULT_URL])
		add:SetText(#c.starports == 0 and info.default_starport or "https://")
		button(w, "Add", function()
			local url = add:GetText():gsub("/+$", "")
			if url:match("^https?://[%w%.%-]+[:%d]*$") then
				table.insert(c.starports, url)
				save()
			end
		end)
		return back_row()
	end
	-- The listing: what the server says it is ([STARPORT] 3)
	local function valid(v, choices)
		for _, x in ipairs(choices) do
			if x == v then
				return v
			end
		end
		return nil
	end
	if not draft then
		draft = {text = {}, choice = {}, desc = {}}
		for _, f in ipairs(TEXT_FIELDS) do
			local v = c[f[1]]
			draft.text[f[1]] = type(v) == "table" and table.concat(v, ", ") or
					tostring(v or "")
		end
		for _, f in ipairs(CHOICES) do
			draft.choice[f[1]] = valid(c[f[1]], f[3])
		end
		-- Offered, saved with the listing ([STARPORT_DEFAULT_URL])
		if draft.text.address == "" then
			draft.text.address = admin_public_address() or ""
		end
		-- Access is derived unless the file says one of its two
		if draft.choice.access == nil then
			draft.choice.access = "auto"
		end
		-- [APP_CATEGORY] the app's own kind unless the file says one
		if draft.choice.kind == nil then
			draft.choice.kind = valid(info.app_kind, CHOICES[1][3])
		end
		local d = type(c.descriptors) == "table" and c.descriptors or {}
		for _, f in ipairs(DESCRIPTORS) do
			draft.desc[f[1]] = valid(d[f[1]], f[3])
		end
	end
	-- The long ones a row each, the short ones two to a row
	local edits = {}
	local PAIRED = {region = true, pool = true, tags = true, languages = true}
	local pr, in_pr = nil, 0
	for _, f in ipairs(TEXT_FIELDS) do
		local e
		if PAIRED[f[1]] then
			if in_pr % 2 == 0 then
				pr = row(w)
			end
			in_pr = in_pr + 1
			local l = page_text(pr, f[2])
			l:SetWordwrap(false)
			l:SetFixedWidth(130)
			e = pr:CreateChild("LineEdit")
			e:SetStyleAuto()
			e.minHeight = 26
			e:SetFixedWidth(240)
			e.textSelectable = true
			e.textCopyable = true
		else
			e = field(w, f[2], false, function() end)
		end
		e:SetText(draft.text[f[1]])
		edits[f[1]] = e
	end
	-- What was typed, kept before a redraw
	local function take_text()
		for _, f in ipairs(TEXT_FIELDS) do
			draft.text[f[1]] = edits[f[1]]:GetText()
		end
	end
	page_text(w, "Access from the Accounts page is now: " ..
			tostring(info.access_now or "?"), DIM)
	-- Three to a row: the page is long, and wide enough for them
	local dr
	local n = 0
	local function next_row()
		if n % 3 == 0 then
			dr = row(w)
		end
		n = n + 1
	end
	for _, f in ipairs(CHOICES) do
		next_row()
		dropdown(dr, f[2], f[3], draft.choice[f[1]], function(v)
			take_text()
			draft.choice[f[1]] = v
			starport_page(back, panel)
		end)
	end
	for _, f in ipairs(DESCRIPTORS) do
		next_row()
		dropdown(dr, f[2], f[3], draft.desc[f[1]], function(v)
			take_text()
			draft.desc[f[1]] = v
			starport_page(back, panel)
		end)
	end
	local r3 = row(w)
	button(r3, "Save the listing", function()
		take_text()
		for _, f in ipairs(TEXT_FIELDS) do
			local v = draft.text[f[1]]
			if f[1] == "tags" or f[1] == "languages" then
				local list = {}
				for x in v:gmatch("[^,%s]+") do
					list[#list + 1] = x
				end
				c[f[1]] = list
			else
				c[f[1]] = v ~= "" and v or nil
			end
		end
		-- A choice not made goes as "?": the Starport says what it wants
		for _, f in ipairs(CHOICES) do
			c[f[1]] = draft.choice[f[1]] or "?"
		end
		if c.access == "auto" then
			c.access = nil
		end
		c.descriptors = {}
		for _, f in ipairs(DESCRIPTORS) do
			c.descriptors[f[1]] = draft.desc[f[1]] or "?"
		end
		save()
	end)
	back_button(r3)
end
M.starport_page = function(back, panel)
	starport_info = nil
	buildat.send_packet("starport:config_get", "")
	starport_page(back, panel or "starports")
end

--
-- **An admin's Health page** ([SERVER_ADMIN_PAGE]): what keeps a server
-- working, each a reading or a button with its answer. The server sends
-- "accounts:health" JSON for admin("health"), the box checked when `on`;
-- a test mail's answer comes later in one of its own. An app adds rows by
-- M.health_rows(w).
--
-- The fields' text over the page's redraws
local hp = {draft = {}, edits = {}}
health_capture = function()
	for k, e in pairs(hp.edits) do
		hp.draft[k] = e:GetText()
	end
	hp.edits = {}
end
buildat.sub_packet("accounts:health", function(data)
	local page_kind, page_back = A.page()
	local sw = A.sw()
	local v = buildat.parse_json(data)
	if type(v) ~= "table" then
		return
	end
	for k, x in pairs(v) do
		health[k] = x
	end
	if page_kind == "health" then
		health_page(page_back)
	end
	-- [SERVE_UPDATE_ADMIN] The sidebar's Updates and its count
	if v.update then
		log:info("updates: ready " .. tostring(v.update.ready) .. ", policy " ..
				tostring(v.update.policy) .. ", asked " .. tostring(v.update.asked))
		if sw.frame then
			draw_sidebar()
		end
		if page_kind == "updates" then
			updates_page(page_back)
		end
	end
end)

local function bytes(n)
	n = tonumber(n) or -1
	if n < 0 then
		return "?"
	elseif n >= 1e9 then
		return string.format("%.1f GB", n / 1e9)
	end
	return string.format("%.1f MB", n / 1e6)
end
assert(bytes(2.5e9) == "2.5 GB" and bytes(1234567) == "1.2 MB" and
		bytes(-1) == "?")

local function duration(s)
	s = math.floor(tonumber(s) or 0)
	if s >= 86400 then
		return string.format("%d d %d h", math.floor(s / 86400),
				math.floor(s % 86400 / 3600))
	end
	return string.format("%d h %d min", math.floor(s / 3600),
			math.floor(s % 3600 / 60))
end
assert(duration(90061) == "1 d 1 h" and duration(3720) == "1 h 2 min")

--
-- **Statistics** ([SERVER_STATS]): a moderator's and the admin's history of
-- the server, "accounts:stats" JSON for admin("stats"). Its rows are
-- [unit, minutes, min, average, max, joins, made, names, tick gap ms,
-- memory], the unit a unix hour or day (UTC).
--
local stats = nil
local stats_page
buildat.sub_packet("accounts:stats", function(data)
	local page_kind, page_back = A.page()
	local v = buildat.parse_json(data)
	if type(v) ~= "table" then
		return
	end
	stats = v
	local h = v.hours and v.hours[#v.hours]
	local t = v.top and v.top[1]
	log:info(string.format("stats: %d hours, %d days, %d accounts; the "..
			"hour in progress max %s; top %s made %s last %s",
			#(v.hours or {}), #(v.days or {}), tonumber(v.accounts) or 0,
			h and h[1] == v.hour and tostring(h[5]) or "-",
			t and t[1] or "-", t and tostring(t[2]) or "-",
			t and tostring(t[3]) or "-"))
	if page_kind == "stats" then
		stats_page(page_back)
	end
end)

-- A bar graph's pixels, RGB, `bw` a bar wide and `h` high: each bar
-- {min, average, max} -- the max faint, the average solid, the min a
-- line -- or false for a gap. Scaled to the highest max.
local G_BG, G_FAINT, G_SOLID, G_LINE = "\28\28\28", "\55\75\105",
		"\95\145\205", "\230\230\230"
local function bar_pixels(bars, bw, h)
	local top = 0
	for _, b in ipairs(bars) do
		if b and b[3] > top then
			top = b[3]
		end
	end
	top = top > 0 and top or 1
	local function px(v)
		return math.floor(v / top * h + 0.5)
	end
	local rows = {}
	for y = 0, h - 1 do
		local up = h - y
		local row = {}
		for i, b in ipairs(bars) do
			local c = G_BG
			if b then
				if px(b[2]) >= up then
					c = G_SOLID
				elseif px(b[3]) >= up then
					c = G_FAINT
				end
				if b[1] and math.max(px(b[1]), 1) == up then
					c = G_LINE
				end
			end
			row[i] = string.rep(c, bw)
		end
		rows[#rows + 1] = table.concat(row)
	end
	return table.concat(rows), top
end
assert(bar_pixels({{1, 2, 4}, false}, 1, 4) == G_FAINT .. G_BG .. G_FAINT ..
		G_BG .. G_SOLID .. G_BG .. G_LINE .. G_BG)

-- The page's graphs; the bar under the pointer has its line of text
local graphs = {}
magic.SubscribeToEvent("MouseMove", function()
	local page_kind = A.page()
	if page_kind ~= "stats" then
		return
	end
	local sc = magic.ui.scale or 1
	local m = magic.input:GetMousePosition()
	for _, g in ipairs(graphs) do
		local p = g.el.screenPosition
		local i = math.floor((m.x / sc - p.x) / g.bw) + 1
		local y = m.y / sc - p.y
		if i >= 1 and i <= g.n and y >= 0 and y < g.h then
			g.label:SetText(g.describe(i))
		end
	end
end)

-- A graph of `bars` into `parent`, the x axis marked under it: marks[i]
-- a label at bar i. describe(i) is the bar's line under the pointer.
-- The image is whole pixels a bar, stretched to `width`.
local function bar_graph(parent, bars, width, h, marks, describe)
	local bw = math.max(1, math.ceil(width / #bars))
	local w = bw * #bars
	local data = bar_pixels(bars, bw, h)
	local img = magic.Image:new()
	img:SetSize(w, h, 3)
	magic.image_set_data(img, w, h, 3, data)
	local tex = magic.Texture2D:new()
	tex:SetData(img)
	local box = parent:CreateChild("UIElement")
	box:SetFixedSize(width, h + (marks and 16 or 0))
	local b = box:CreateChild("BorderImage")
	b.texture = tex
	b:SetFixedSize(width, h)
	-- A bar's width as shown
	bw = width / #bars
	for i, text in pairs(marks or {}) do
		local tick = box:CreateChild("BorderImage")
		tick.color = magic.Color(0.6, 0.6, 0.6)
		tick:SetFixedSize(1, 4)
		tick.position = magic.IntVector2(math.floor((i - 1) * bw), h)
		local t = box:CreateChild("Text")
		t:SetStyleAuto()
		t:SetText(text)
		t.position = magic.IntVector2(math.floor((i - 1) * bw) + 2, h + 1)
		t:SetColor(DIM)
	end
	-- g.label: the line under the graphs, set by the page
	local g = {el = b, bw = bw, n = #bars, h = h, describe = describe}
	graphs[#graphs + 1] = g
	return g
end

-- The client's offset from UTC in seconds, from its local clock's hour and
-- minute against the wall clock's: the sandbox has no os.date
local function utc_offset()
	local now = math.floor(buildat.get_time_us() / 1e6)
	local _, h, m = buildat.get_local_time()
	local d = (h * 60 + m) - math.floor(now % 86400 / 60)
	d = (d + 720) % 1440 - 720
	return math.floor(d / 15 + 0.5) * 15 * 60
end

-- A unix day's year, month and day (Howard Hinnant's civil_from_days)
local function civil(days)
	local z = days + 719468
	local era = math.floor(z / 146097)
	local doe = z - era * 146097
	local yoe = math.floor((doe - math.floor(doe / 1460) +
			math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
	local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
	local mp = math.floor((5 * doy + 2) / 153)
	local d = doy - math.floor((153 * mp + 2) / 5) + 1
	local m = mp < 10 and mp + 3 or mp - 9
	return yoe + era * 400 + (m <= 2 and 1 or 0), m, d
end
local WEEKDAYS = {"Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"}
local MONTHS = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug",
	"Sep", "Oct", "Nov", "Dec"}
-- A time in seconds, already local: "Sat 10 Oct 14:00", or the day only
local function when(t, day_only)
	local day = math.floor(t / 86400)
	local _, mo, d = civil(day)
	local s = string.format("%s %d %s", WEEKDAYS[day % 7 + 1], d, MONTHS[mo])
	if day_only then
		return s
	end
	return s .. string.format(" %02d:%02d", math.floor(t % 86400 / 3600),
			math.floor(t % 3600 / 60))
end
assert(when(0) == "Thu 1 Jan 00:00" and when(20736 * 86400 + 50400) ==
		"Sat 10 Oct 14:00" and when(11016 * 86400, true) == "Tue 29 Feb")

local function row_text(r, at, span)
	if not r or r[2] == 0 and r[6] == 0 and r[7] == 0 then
		return at .. ": nothing sampled"
	end
	return string.format("%s: players %d to %d, average %.1f; %d joins by "..
			"%d names, %d accounts made; tick gap at most %d ms, memory "..
			"%s; %d of %d minutes sampled", at, r[3], r[5], r[4], r[6], r[8],
			r[7], r[9], bytes(r[10]), r[2], span)
end

stats_page = function(back)
	local w = open_page("stats", "Statistics", back)
	graphs = {}
	local r0 = row(w)
	button(r0, "Refresh", function() admin("stats") end)
	local v = stats
	if not v then
		page_text(w, "Waiting for the server...")
		return
	end
	local width = w.width - 32
	local off = utc_offset()
	local function by_unit(rows)
		local t = {}
		for _, r in ipairs(rows or {}) do
			t[r[1]] = r
		end
		return t
	end

	page_text(w, "The week, by hour (players: the most faint, the "..
			"average solid, the fewest as a line)", WARN)
	local hours, hbars, gbars, hmarks = by_unit(v.hours), {}, {}, {}
	local first = v.hour - 167
	for i = 1, 168 do
		local r = hours[first + i - 1]
		local sampled = r and r[2] > 0
		hbars[i] = sampled and {r[3], r[4], r[5]} or false
		gbars[i] = sampled and {nil, r[9], r[9]} or false
		local t = (first + i - 1) * 3600 + off
		if t % 86400 < 3600 then
			hmarks[i] = when(t, true):sub(1, 3)
		end
	end
	local function hour_line(i)
		local t = (first + i - 1) * 3600 + off
		return row_text(hours[first + i - 1], when(t), 60)
	end
	local g1 = bar_graph(w, hbars, width, 110, hmarks, hour_line)
	page_text(w, "The longest tick gap in each hour", DIM)
	local g2 = bar_graph(w, gbars, width, 40, nil, hour_line)
	g1.label = page_text(w, "Point at a bar to see its hour.", DIM)
	g2.label = g1.label

	page_text(w, "The half year, by day", WARN)
	local days, dbars, nbars, mbars, dmarks = by_unit(v.days), {}, {}, {}, {}
	local dfirst = v.day - 181
	for i = 1, 182 do
		local r = days[dfirst + i - 1]
		local sampled = r and r[2] > 0
		dbars[i] = sampled and {r[3], r[4], r[5]} or false
		nbars[i] = r and {nil, r[8], r[8]} or false
		mbars[i] = r and {nil, r[7], r[7]} or false
		local _, _, d = civil(dfirst + i - 1)
		if d == 1 then
			local _, mo = civil(dfirst + i - 1)
			dmarks[i] = MONTHS[mo]
		end
	end
	local function day_line(i)
		local r = days[dfirst + i - 1]
		return row_text(r, when((dfirst + i - 1) * 86400, true), 1440)
	end
	local d1 = bar_graph(w, dbars, width, 110, dmarks, day_line)
	page_text(w, "Different players each day, and accounts made", DIM)
	local d2 = bar_graph(w, nbars, width, 40, nil, day_line)
	local d3 = bar_graph(w, mbars, width, 30, nil, day_line)
	d1.label = page_text(w, "Point at a bar to see its day (UTC).", DIM)
	d2.label, d3.label = d1.label, d1.label

	page_text(w, "Accounts", WARN)
	local parts = {}
	for name, n in pairs(v.levels or {}) do
		parts[#parts + 1] = n .. " " .. name
	end
	table.sort(parts)
	page_text(w, string.format("%d accounts: %s", tonumber(v.accounts) or 0,
			table.concat(parts, ", ")))
	page_text(w, string.format("Made in the last 30 days: %d. Not joined "..
			"in 90 days: %d.", tonumber(v.made_30) or 0,
			tonumber(v.idle_90) or 0))
	page_text(w, "The most time on the server", WARN)
	for _, t in ipairs(v.top or {}) do
		page_text(w, string.format("%s: %s; last joined %s, made %s", t[1],
				duration(t[4]), t[3] > 0 and when(t[3] + off) or "never",
				t[2] > 0 and when(t[2] + off, true) or "before 0.6.75"))
	end
end
M.stats_page = function(back) stats_page(back) end

health_page = function(back)
	local w = open_page("health", "Health", back)
	local h = health
	local function head(t)
		page_text(w, t, WARN)
	end
	local r0 = row(w)
	button(r0, "Refresh", function() admin("health") end)
	if own.message and own.message ~= "" then
		page_text(r0, own.message, WARN):SetWordwrap(false)
	end
	if not h.running then
		page_text(w, "Waiting for the server...")
	end
	-- An app's own first (user: the app's sections first)
	if M.health_rows then
		M.health_rows(w)
	end

	head("Mail")
	local sm = type(h.smtp) == "table" and h.smtp or {}
	if sm.supported == false then
		page_text(w, "This server's libcurl cannot send mail (a minimal "..
				"build): install a full one.", ERROR)
	end
	page_text(w, "The server's mail server, for everything on it that "..
			"sends mail. smtp://host:587 (STARTTLS) or smtps://host:465.", DIM)
	local function edit(key, label, value, secret)
		local e = field(w, label, secret or "beside", function() end)
		e:SetText(hp.draft[key] or value or "")
		hp.edits[key] = e
		return e
	end
	local url = edit("url", "Server", sm.url)
	local from = edit("from", "From", sm.from)
	local user = edit("user", "User", sm.user)
	local pass = edit("password", "Password", "", true)
	page_text(w, sm.password_set and "A password is set; leave it empty to "..
			"keep it." or "No password set.", DIM)
	button(w, "Save the mail server", function()
		admin("smtp", "", encode({url = url:GetText(), from = from:GetText(),
				user = user:GetText(), password = pass:GetText()}))
		hp.draft.password = ""
	end)
	local to = edit("to", "Send to", "")
	button(w, "Send a test mail", function()
		admin("test_mail", "", to:GetText())
	end)
	if h.mail then
		page_text(w, h.mail, h.mail:sub(1, 5) == "Sent:" and nil or WARN)
	end
	page_text(w, "This checks only the mail server's answer. To see whether "..
			"mail reaches inboxes (SPF, DKIM, DMARC), send a test mail from "..
			"here to an online mail tester and read its report.", DIM)

	head("The server's sandbox")
	page_text(w, "Layers: " .. tostring(h.box ~= nil and h.box ~= "" and
			h.box or "?"))
	button(w, "Check the sandbox", function() admin("health", "", "", true) end)
	local bc = h.box_check
	if type(bc) == "table" then
		page_text(w, (bc.inside_ok and "OK: " or "FAIL: ") ..
				tostring(bc.inside), not bc.inside_ok and ERROR or nil)
		page_text(w, (bc.outside_refused and "OK: " or "FAIL: ") ..
				tostring(bc.outside), not bc.outside_refused and ERROR or nil)
	end

	if M.hello.announce == 1 then
		head("Starport listings")
		local info = starport_info
		for _, x in ipairs(info and info.starports or {}) do
			page_text(w, tostring(x.url) .. ": " .. tostring(x.status ~= "" and
					x.status or "not announced yet"))
		end
		if info and #(info.starports or {}) == 0 then
			page_text(w, "Not on any Starport (see the Starports panel).", DIM)
		end
		button(w, "Announce now", function()
			admin("announce_now")
			-- The answers come in the next seconds
			buildat.send_packet("starport:config_get", "")
		end)
	end

	head("Address")
	local addr = buildat.server_address() or "?"
	local tls = buildat.connection_encrypted()
	page_text(w, "Reached at " .. tostring(addr) .. (tls and ", over TLS" or
			", not encrypted"))
	page_text(w, "Public address: " .. (admin_public_address() or
			"none (only an https address outside this machine and the LAN "..
			"counts)"), DIM)

	head("Disk")
	page_text(w, tostring(h.disk_path or "?") .. ": " .. bytes(h.disk_used) ..
			" used, " .. bytes(h.disk_free) .. " free")
	if h.disk_saves then
		local limit = tonumber(h.disk_limit) or 0
		local used = h.disk_saves + h.disk_shared + h.disk_cache
		page_text(w, bytes(used) .. (limit > 0 and " of " .. bytes(limit) or
				" written, no limit") .. ": saves " .. bytes(h.disk_saves) ..
				", games and shared " .. bytes(h.disk_shared) .. ", cache " ..
				bytes(h.disk_cache), limit > 0 and used >= limit and ERROR or nil)
	end

	head("Running")
	local run = type(h.running) == "table" and h.running or {}
	page_text(w, "Buildat " .. tostring(run.version or "?") .. ", up " ..
			duration(run.uptime_s) .. ", " .. tostring(run.players or "?") ..
			" connected, ticks " .. string.format("%.0f ms (at most %.0f ms)",
			tonumber(run.tick_gap_ms_avg) or 0,
			tonumber(run.tick_gap_ms_max) or 0) .. ", memory " ..
			bytes(run.memory_bytes))

	head("Waiting on you")
	local n = tonumber(h.approvals) or 0
	if n > 0 then
		button(w, n .. " Starport ID(s) waiting to be let in", function()
			M.server_show("accounts")
		end)
	else
		page_text(w, "Nothing.", DIM)
	end

	head("The log: the last warnings and errors")
	local list = w:CreateChild("ListView")
	list:SetStyleAuto()
	list:SetFixedHeight(math.max(120, math.floor(magic.ui.root.height * 0.3)))
	-- A tenth less: the wrap measures short (starport_help's)
	local width = math.max(100, math.floor((w.width - 60) * 0.9))
	local lines = 0
	for line in tostring(h.log or ""):gmatch("[^\n]+") do
		local t = list:CreateChild("Text")
		t:SetStyleAuto()
		t:SetWordwrap(true)
		t:SetFixedWidth(width)
		t:SetText(line)
		if line:match("^%S+ %S+ E ") then
			t:SetColor(ERROR)
		end
		list:AddItem(t)
		lines = lines + 1
	end
	if lines == 0 then
		page_text(w, "None since the server started.", DIM)
	end
	list.viewPosition = magic.IntVector2(0, 1000000)
	back_button(w)
end
M.health_page = function(back)
	admin("health")
	if M.hello.announce == 1 then
		buildat.send_packet("starport:config_get", "")
	end
	health_page(back)
end

--
-- **Updates** ([SERVE_UPDATE_ADMIN]): an admin's page on a server that
-- util/serve_latest_release.sh runs: what waits to be restarted onto, Update
-- now, and when the restart comes by itself. The server sends {"update":
-- {ready, asked, policy, by_itself, default_wait}} in "accounts:health", to
-- admins only and only under the script. by_itself: the end of its notice,
-- ", or by itself when nobody is on...", none with At once.
--
local UPDATE_CHOICES = {
	{"When nobody is on, at most 5 min", "quiet_5"},
	{"When nobody is on, at most 30 min", "quiet_30"},
	{"When nobody is on, at most 120 min", "quiet_120"},
	{"At once", "at_once"},
	{"When nobody is on, or by Update now", "quiet_or_manual"},
}
updates_page = function(back)
	local w = open_page("updates", "Updates", back)
	local u = type(health.update) == "table" and health.update or {}
	local ready = tostring(u.ready or "")
	if ready ~= "" then
		page_text(w, ready .. " is ready" .. (not u.asked and u.by_itself and
				": Update now" .. tostring(u.by_itself) or "") .. ".", WARN)
		if u.asked then
			page_text(w, "Update now was pressed: everyone on is told, and " ..
					"the server restarts a minute later.")
		else
			button(w, "Update now", function() admin("update_now") end, true)
		end
	else
		page_text(w, "No update is waiting. This server runs Buildat " ..
				tostring(M.hello.version or "?") .. ".", DIM)
	end
	-- None chosen: the host's UPDATE_MAX_WAIT, a choice of its own when it
	-- is none of these
	local mins = math.floor((tonumber(u.default_wait) or 1800) / 60)
	local current = (u.policy or "") ~= "" and u.policy or "quiet_" .. mins
	local choices = {}
	for i, c in ipairs(UPDATE_CHOICES) do
		choices[i] = c
	end
	if (u.policy or "") == "" and not ({quiet_5 = 1, quiet_30 = 1,
			quiet_120 = 1})[current] then
		current = ""
		table.insert(choices, 1, {"When nobody is on, at most " .. mins ..
				" min", ""})
	end
	ui_utils.dropdown(w, choices, current, function(v)
		admin("setting", "update_policy", v)
	end, {label = "Updates"})
	page_text(w, "A new release, or a new version of this app, is prepared " ..
			"while the server keeps running. Then the server restarts onto " ..
			"it, at once if nobody is on. Players who are on are told a " ..
			"minute before, also with At once and Update now.", DIM)
	if own.message and own.message ~= "" then
		page_text(w, own.message, WARN)
	end
	back_button(w)
end
return starport_page, function() return sp_panel end, health_page,
		health_capture, updates_page, stats_page
end
-- vim: set noet ts=4 sw=4:
