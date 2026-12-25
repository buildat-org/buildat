-- Buildat: client/core/aitta/publish.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **Publishing without a terminal** ([AITTA_PUBLISH_UI],
-- doc/plan/aitta_plan.md): an author's app or extension in
-- <user>/dev_apps/<name>, its meta.json as a form, the publishing key in
-- <user>/aitta_keys/<author>.key, the key bound on an Aitta by a handover
-- to its page, and one button that packs, signs and uploads. Two pages,
-- so that each fits 800x600: the package and its manifest, then the key,
-- the Aitta and the publish. The file work is __buildat_aitta_dev's
-- (src/client/app_lua_aitta.h); this side is the dialogs and the upload.
--
-- Picks named in the plan: a dev app's tile has the badge "Dev" and its
-- saves under its name, as a bundled app's; "New..." writes the few files
-- itself rather than copying a template; whether a key is bound is asked
-- of the Aitta (GET /api/v1/aitta/info?key=).
return function(h)
local M, network, magic, uistack = h.M, h.network, h.magic, h.uistack
local open_window, add_text, add_label, add_row, add_button, add_edit,
		add_dropdown = h.open_window, h.add_text, h.add_label, h.add_row,
		h.add_button, h.add_edit, h.add_dropdown
local WARN, DIM = h.WARN, h.DIM
local OK = magic.Color(0.5, 0.9, 0.5)
local BUSY = magic.Color(0.3, 0.9, 1.0) -- cyan, so the upload is noticed
local log = buildat.Logger("extension/aitta")
local USER = __buildat_get_path("user")
local KEYS = USER .. "/aitta_keys"
local AUDIENCES = {"everyone", "teen", "adult"}
-- Before an Aitta has answered: the official instance's
local LICENCES = {"MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause",
	"ISC", "Zlib", "MPL-2.0", "GPL-2.0", "GPL-3.0", "LGPL-2.1", "LGPL-3.0",
	"AGPL-3.0", "Unlicense", "CC0-1.0", "CC-BY-3.0", "CC-BY-4.0",
	"CC-BY-SA-3.0", "CC-BY-SA-4.0"}
-- The manifest's fields on the form, in order: key, label, kind
local FIELDS = {
	{"author", "Author", "edit"},
	{"name", "Name", "edit"},
	{"version", "Version", "edit"},
	{"description", "Description", "edit"},
	{"license_code", "Code licence", "licence"},
	{"license_media", "Media licence", "licence"},
	{"audience", "Audience", "choice"},
	{"home_hearth", "Home Hearth", "edit"},
	{"changelog", "Changelog file", "edit"},
	-- [PACKAGE_MEDIA] Files in the package, checked as Aitta does
	{"icon", "Icon (PNG)", "edit"},
	{"screenshot", "Screenshot", "edit"},
}
local PIECE = 60000 -- an Aitta that does not say its piece

-- What the screen remembers between its pages and visits
local st = {selected = nil, aitta = nil, info = {}, result = nil}

local function read_meta(name)
	local f = io.open(USER .. "/dev_apps/" .. name .. "/meta.json", "rb")
	if not f then
		return {}
	end
	local m = network.parse_json(f:read("*a"))
	f:close()
	return type(m) == "table" and m or {}
end

-- The package's own engine_api, which its author bumps when it is ported;
-- this client's only where it says none
local function write_meta(name, m)
	m.engine_api = m.engine_api or __buildat_aitta_dev("engine_api")
	-- [APP_REMIX] An empty table is written as [], and setting_values is
	-- an object: none is left out
	local values = m.setting_values
	if type(values) == "table" and next(values) == nil then
		m.setting_values = nil
	end
	local text = assert(network.write_json(m, true))
	m.setting_values = values
	local ok, err = buildat.write_file_atomic(USER .. "/dev_apps/" .. name ..
			"/meta.json", text .. "\n")
	if not ok then
		return false, err
	end
	return true
end

local function find(list, v)
	for i, x in ipairs(list) do
		if x == v then
			return i
		end
	end
	return nil
end

-- A licence the Aitta takes: its list, "-only", "-or-later" and "+" aside
local function licence_ok(l, list)
	l = tostring(l):gsub("%-only$", ""):gsub("%-or%-later$", ""):gsub("%+$", "")
	return find(list, l) ~= nil
end

-- 1.0.0 -> 1.0.1, 1.2 -> 1.3, 2.0.0-beta -> 2.0.1-beta
local function raise(v)
	local out, n = tostring(v):gsub("(%d+)(%D*)$", function(d, rest)
		return tostring(tonumber(d) + 1) .. rest
	end, 1)
	return n == 1 and out or tostring(v) .. ".1"
end
assert(raise("1.0.0") == "1.0.1" and raise("1.9") == "1.10" and
		raise("2.0.0-beta") == "2.0.1-beta" and raise("x") == "x.1")

-- The address a client joins for an Aitta's URL (launch_grid's
-- hearth_address)
local function join_address(url)
	local scheme, host = tostring(url):match("^(https?)://([^/?#]+)")
	if not scheme then
		return nil
	end
	return scheme == "https" and "https://" .. host or
			(host:find(":%d+$") and host or host .. ":80")
end

local function aittas()
	return h.effective().aittas
end

local function refresh_menu()
	local menu = buildat.menu_extension()
	if menu and type(menu.refresh) == "function" then
		menu.refresh()
	end
end

local page_package, page_publish, page_page, page_remix

-- "New app..." and "New extension...": the name, then the folder
local function ask_new(kind, back)
	local root, w = open_window("aitta new", 560, back,
			{close_glyph = false})
	add_text(w, "A new " .. kind .. " in " .. USER .. "/dev_apps/. Its name: " ..
			"a-z, 0-9 and _, at most 40 characters.")
	local e = add_edit(w, "")
	local why = add_text(w, "", WARN)
	local r = add_row(w)
	local function go()
		local name = e:GetText()
		local path, err = __buildat_aitta_dev("new", name, kind)
		if not path then
			why.text = tostring(err)
			log:info("aitta publish: not made: " .. why.text)
			return
		end
		uistack.main:pop(root)
		st.selected = name
		st.result = nil
		refresh_menu()
		page_package("Made " .. path .. (kind == "app" and
				". It is on the grid as a Dev tile, ready to play." or ""))
	end
	magic.SubscribeToEvent(e, "TextFinished", go)
	add_button(r, "Make it", go, nil, true)
	add_button(r, "Cancel", function()
		uistack.main:pop(root)
		back()
	end)
	e:SetFocus(true)
	log:info("aitta publish: a new " .. kind .. "'s name asked")
end

-- **Page 1: the package and its manifest.** Each field is checked as it
-- is typed, by the rules `aitta pack` applies (check_manifest(), through
-- __buildat_aitta_dev("check")) and the Aitta's licence list; the reason
-- shows under the field it is about.
page_package = function(message)
	local root, w = open_window("aitta publish", 780)
	local back = function() page_package() end
	add_text(w, "Publish an app or extension: 1. the package")
	if message then
		add_text(w, message, OK)
	end
	local entries = __buildat_aitta_dev("list") or {}
	-- The one worked on last, or the first there is
	local known = false
	for _, e in ipairs(entries) do
		known = known or e.name == st.selected
	end
	if not known then
		st.selected = entries[1] and entries[1].name
	end
	local pr = add_row(w)
	add_label(pr, #entries == 0 and "None yet in dev_apps:" or "Package:", 110)
	local names = {}
	for _, e in ipairs(entries) do
		names[#names + 1] = {e.name .. (e.kind == "extension" and
				" (ext.)" or e.kind == "world" and " (world)" or
				e.kind == "remix" and " (my version)" or
				e.kind == "kit" and " (Kit)" or
				e.kind == "scene" and " (scene)" or ""), e.name}
	end
	if #names > 0 then
		add_dropdown(pr, names, st.selected, function(name)
			uistack.main:pop(root)
			st.selected = name
			st.result = nil
			page_package()
		end)
	end
	local nr = add_row(w)
	add_button(nr, "New app...", function()
		uistack.main:pop(root)
		ask_new("app", back)
	end)
	add_button(nr, "New extension...", function()
		uistack.main:pop(root)
		ask_new("extension", back)
	end)
	add_button(nr, "Open folder", function()
		__buildat_create_directories(USER .. "/dev_apps")
		__buildat_aitta_dev("open", USER .. "/dev_apps" ..
				(st.selected and "/" .. st.selected or ""))
	end)
	local entry = nil
	for _, e in ipairs(entries) do
		if e.name == st.selected then
			entry = e
		end
	end
	log:info("aitta publish: the package page, " .. tostring(st.selected))
	if not entry then
		add_text(w, "Choose a package or make a new one. A new app is on " ..
				"the grid at once, so you can play it before publishing.", DIM)
		return
	end
	local m = read_meta(entry.name)
	-- [APP_REMIX] A remix says what it is made on, its settings a page back
	if entry.kind == "remix" then
		add_text(w, "My own version of " .. tostring(m.base) .. ": its own " ..
				"settings and files over " .. tostring(m.base) .. "'s, run by " ..
				"its code.", DIM)
		add_button(add_row(w), "Settings and files...", function()
			uistack.main:pop(root)
			page_remix()
		end)
	end
	-- [WORLD_PACKAGES] A world says what it is a save of
	if entry.kind == "world" then
		add_text(w, "A world for " .. tostring(m.app) .. (m.app_version and
				" " .. tostring(m.app_version) or "") .. ", made with Buildat " ..
				tostring(m.buildat_version) .. ". Everything in the save " ..
				"goes in except its players: the map and its settings, but not " ..
				"who played it, their privileges or what they carry. " ..
				"Publishing this world again copies the save again.", DIM)
	end
	m.name = m.name or entry.name
	m.version = m.version or "0.1.0"
	m.audience = m.audience or "everyone"
	m.kind = entry.kind
	m.engine_api = m.engine_api or __buildat_aitta_dev("engine_api")
	local licences = st.info[st.aitta or aittas()[1] or ""] and
			st.info[st.aitta or aittas()[1]].licences or LICENCES
	local why_of = {}
	local general = nil
	local function recheck()
		local why = __buildat_aitta_dev("check", network.write_json(m),
				entry.name) or ""
		-- " ", so that each keeps its line and the form does not move
		-- under the pointer as reasons come and go
		for k, t in pairs(why_of) do
			t.text = " "
		end
		general.text = ""
		local field = why:match('^"([%w_]+)"')
		-- An image's reason starts with its file's name
		for _, k in ipairs({"icon", "screenshot"}) do
			if m[k] and m[k] ~= "" and why:sub(1, #m[k] + 2) == m[k] .. ": " then
				field = k
			end
		end
		if why ~= "" and why_of[field] then
			why_of[field].text = why
		elseif why ~= "" then
			general.text = why
		end
		for _, k in ipairs({"license_code", "license_media"}) do
			if field ~= k and m[k] and m[k] ~= "" and
					not licence_ok(m[k], licences) then
				why_of[k].text = "This Aitta does not take " .. m[k]
				why = why ~= "" and why or why_of[k].text
			end
		end
		return why
	end
	for _, f in ipairs(FIELDS) do
		local k, label, kind = f[1], f[2], f[3]
		local r = add_row(w)
		add_label(r, label, 140)
		if kind == "edit" then
			local e = add_edit(r, tostring(m[k] or ""))
			magic.SubscribeToEvent(e, "TextChanged", function()
				m[k] = e:GetText()
				if m[k] == "" and (k == "home_hearth" or k == "changelog" or
						k == "icon" or k == "screenshot") then
					m[k] = nil
				end
				recheck()
			end)
		else
			add_dropdown(r, kind == "licence" and licences or AUDIENCES,
					m[k], function(v)
				m[k] = v
				recheck()
			end, {min_width = 160, none = "(choose)"})
		end
		why_of[k] = add_text(w, " ", WARN)
	end
	general = add_text(w, "", WARN)
	recheck()
	local saved = add_text(w, "", OK)
	local r = add_row(w)
	local function save()
		local ok, err = write_meta(entry.name, m)
		saved.text = ok and "Saved " .. entry.path .. "/meta.json" or
				"Not saved: " .. tostring(err)
		return ok
	end
	add_button(r, "Save", save)
	add_button(r, "Next: key and publish", function()
		if not save() then
			return
		end
		local why = recheck()
		if why ~= "" then
			saved.text = ""
			general.text = "Not yet: " .. why
			return
		end
		uistack.main:pop(root)
		page_publish()
	end, nil, true)
end

-- What the chosen Aitta says of the key: its licences and whom the key is
-- bound to; nil while asking, {error =} for an Aitta without the call
local function ask_info(url, pub, done)
	network.http_get(url .. "/api/v1/aitta/info?key=" .. pub, function(body, err)
		local v = body and network.parse_json(body)
		if type(v) == "table" and v.ok then
			st.info[url] = {licences = type(v.licences) == "table" and
					v.licences or LICENCES, author = tostring(v.author or "")}
		else
			st.info[url] = {error = type(v) == "table" and tostring(v.error) or
					tostring(err or "no answer")}
		end
		done()
	end, {description = "Aitta (publishing)"})
end

-- After s seconds, f, on a frame
local function after(s, f)
	local t, sub = buildat.get_time_us() + s * 1000000
	sub = magic.SubscribeToEvent("Update", function()
		if buildat.get_time_us() >= t then
			require("buildat/core/urho3d").unsafe.UnsubscribeFromEvent("Update", sub)
			f()
		end
	end)
end

-- The release up: its .sig, which says who signed what, then the archive
-- in the pieces upload_begin names (`aitta publish`'s). A refusal for the
-- Aitta's uploads a minute waits 5 s and sends the same again: a big
-- release takes the time the Aitta wants. progress(fraction, waiting) as
-- it goes, when given.
local function upload(url, zip_path, done, progress)
	local refusal = __buildat_aitta_dev("publish_refusal", url, zip_path)
	if refusal ~= "" then
		return done(nil, refusal)
	end
	local function read(path)
		local f = io.open(path, "rb")
		if not f then
			return nil
		end
		local d = f:read("*a")
		f:close()
		return d
	end
	local zip, sig = read(zip_path), read(zip_path:gsub("%.zip$", ".sig"))
	local sv = sig and network.parse_json(sig)
	if not zip or type(sv) ~= "table" then
		return done(nil, "cannot read " .. zip_path)
	end
	local base = url .. "/api/v1/aitta/"
	local sent, piece = 0, PIECE
	local function call(what, body, next_step)
		network.http_post(base .. what, body, function(got, err)
			local v = got and network.parse_json(got)
			if type(v) ~= "table" then
				return done(nil, tostring(err or "the Aitta's answer was not JSON"))
			end
			if not v.ok and tostring(v.error):find("too many requests", 1, true) then
				log:info("aitta publish: waiting for the Aitta's rate at " ..
						sent .. " of " .. #zip .. " bytes")
				if progress then
					progress(sent / #zip, true)
				end
				return after(5, function() call(what, body, next_step) end)
			end
			if not v.ok then
				return done(nil, tostring(v.error))
			end
			next_step(v)
		end, {description = "Aitta (publishing)"})
	end
	local sha = tostring(sv.sha256)
	local function part(at)
		sent = at
		if progress then
			progress(at / #zip, false)
		end
		if at >= #zip then
			return call("upload_end?sha256=" .. sha, "", function(v)
				done(tostring(v.result), nil, v.warning and tostring(v.warning))
			end)
		end
		call("upload_part?sha256=" .. sha .. "&offset=" .. at,
				zip:sub(at + 1, at + piece), function() part(at + piece) end)
	end
	call("upload_begin?size=" .. #zip, sig, function(v)
		piece = tonumber(v.piece) or PIECE
		part(0)
	end)
end

-- **Page 2: the key, the Aitta, the publish**
page_publish = function(message)
	local name = st.selected
	local m = read_meta(name)
	local author = tostring(m.author or "")
	local root, w = open_window("aitta publish", 780)
	add_text(w, "Publish " .. author .. "/" .. tostring(m.name) .. " " ..
			tostring(m.version) .. ": 2. the key and the Aitta")
	if message then
		add_text(w, message, WARN)
	end
	-- The key
	local pub = __buildat_aitta_dev("public", author)
	add_text(w, "Your publishing key is your identity as a publisher: " ..
			"whoever has the file can publish as " .. author .. ". It is not " ..
			"encrypted. Copy " .. KEYS .. "/" .. author .. ".key somewhere " ..
			"safe (a USB stick, a password manager): without it, you cannot " ..
			"publish new versions of your packages.", DIM)
	local kr = add_row(w)
	if pub then
		add_label(kr, "Key: " .. author .. ".key  " .. pub:sub(1, 18) .. "...", 0)
	else
		add_button(kr, "Create my publishing key", function()
			local p, err = __buildat_aitta_dev("keygen", author)
			uistack.main:pop(root)
			page_publish(not p and tostring(err) or nil)
		end, nil, true)
	end
	add_button(kr, "Show the file", function()
		__buildat_create_directories(KEYS)
		__buildat_aitta_dev("open", KEYS)
	end)
	-- The Aitta: the client's list, picked when there are several
	local list = aittas()
	if #list == 0 then
		add_text(w, "No Aittas in the Starport settings: add one there.", WARN)
	end
	if not find(list, st.aitta) then
		st.aitta = list[1]
	end
	if #list > 1 then
		local ar = add_row(w)
		add_label(ar, "Publish on:", 110)
		add_dropdown(ar, list, st.aitta, function(a)
			st.aitta = a
			uistack.main:pop(root)
			page_publish()
		end)
	end
	local url = st.aitta
	local info = url and st.info[url]
	local status = add_text(w, "", DIM)
	local br = add_row(w)
	if url and pub then
		if not info or info.pub ~= pub then
			status.text = "Asking " .. url .. " about the key..."
			ask_info(url, pub, function()
				st.info[url].pub = pub
				uistack.main:pop(root)
				page_publish(message)
			end)
		elseif info.error then
			status.text = url .. " did not say whether the key is bound (" ..
					info.error .. "). Publishing will show it."
		elseif info.author == author then
			status.text = "The key is bound to " .. author .. " on " .. url
			status.color = OK
		elseif info.author ~= "" then
			status.text = "The key is bound to " .. info.author .. " on " ..
					url .. ", and the manifest says " .. author
			status.color = WARN
		else
			status.text = "The key is not bound on " .. url .. " yet. Log in " ..
					"there, bind it, then come back here."
		end
		if not (info and info.author == author) then
			add_button(br, "Bind on " .. url .. "...", function()
				local address = join_address(url)
				if not address then
					return
				end
				uistack.main:pop(root)
				buildat.set_feedback({address = address,
					bind = {author = author, key = pub}})
				st.info[url] = nil
				local sub
				sub = magic.SubscribeToEvent("Update", function()
					require("buildat/core/urho3d").unsafe.UnsubscribeFromEvent("Update", sub)
					if #h.starport.logged_in_ids() > 0 then
						h.starport.join_with_id(address)
					else
						buildat.safe.join_server(address)
					end
				end)
			end)
			add_button(br, "Check again", function()
				st.info[url] = nil
				uistack.main:pop(root)
				page_publish()
			end)
		end
	end
	-- Pack and publish
	local files, size = __buildat_aitta_dev("files", name)
	files = files or {}
	table.sort(files)
	add_text(w, "Goes in: " .. #files .. " files, " ..
			math.ceil((size or 0) / 1000) .. " kB (names starting with . " ..
			"are left out):", DIM)
	-- Every one, a line each, in about eight rows that the wheel scrolls,
	-- so that the buttons below stay on the page ([PUBLISH_FILES])
	local ui_utils = require("buildat/extension/ui_utils").safe
	local view = ui_utils.list_view(w, w.width - 24, 8 * 22,
			{row_height = 22, spacing = 0, wheel = 44})
	for _, f in ipairs(files) do
		view:header(f, 13, "text")
	end
	view:fit()
	local result = add_text(w, st.result or "", st.result_ok and OK or WARN)
	local pr = add_row(w)
	add_button(pr, "Back", function()
		uistack.main:pop(root)
		page_package()
	end)
	add_button(pr, "Pack and publish", function()
		local zip, err = __buildat_aitta_dev("pack", name)
		if not zip then
			result.text = "Not packed: " .. tostring(err)
			return
		end
		if not url then
			result.text = "Packed " .. zip .. "; no Aitta to publish on"
			return
		end
		result.text = "Packed " .. zip .. "; uploading to " .. url .. "..."
		result.color = BUSY
		upload(url, zip, function(id, why, warning)
			log:info("aitta publish: " .. (id and "published " .. id or
					"not published: " .. tostring(why)))
			st.result_ok, st.raise = id ~= nil, false
			if id then
				st.result = "Published " .. id .. " on " .. url .. ". It is " ..
						"listed as unreviewed under Apps from Aitta" ..
						" (an update shows after the Aitta's update delay)." ..
						(warning and "\n" .. warning or "")
			elseif tostring(why):find("here already", 1, true) then
				st.result = tostring(m.version) .. " is already published: " ..
						"raise the version"
				st.raise = true
			else
				st.result = "Not published: " .. tostring(why)
			end
			uistack.main:pop(root)
			page_publish()
		end, function(f, waiting)
			result.text = "Packed " .. zip .. "; uploading to " .. url .. ": " ..
					math.floor(f * 100) .. " %" .. (waiting and
					", waiting for the Aitta's upload limit" or "")
		end)
	end, pub ~= nil, true)
	if st.raise and not st.result_ok then
		add_button(pr, "Raise the version", function()
			m.version = raise(m.version)
			write_meta(name, m)
			log:info("aitta publish: raised to " .. m.version)
			st.raise, st.result = nil, "The version is " .. m.version .. " now"
			st.result_ok = true
			uistack.main:pop(root)
			page_publish()
		end)
	end
	-- [AITTA_PACKAGE_PAGE] Its page on that Aitta, last in
	-- the row
	if url and pub then
		add_button(pr, "The page on " .. url .. "...", function()
			uistack.main:pop(root)
			page_page()
		end)
	end
	log:info("aitta publish: the key page, " .. (pub and status.text or "no key"))
end

-- **Page 3: the package's page on the Aitta** ([AITTA_PACKAGE_PAGE]): not
-- in any release, the same whichever is shown; its files in the package's
-- aitta_page/, which pack leaves out
page_page = function(message)
	local name, url = st.selected, st.aitta
	local m = read_meta(name)
	local pkg = tostring(m.author) .. "/" .. tostring(m.name)
	local root, w = open_window("aitta page", 780)
	add_text(w, "The page of " .. pkg .. " on " .. tostring(url))
	local desc, shots, dir = __buildat_aitta_dev("page_read", name)
	add_text(w, "Shown on the package's page on the Aitta, not in any " ..
			"release. The description: at most 20000 characters, a blank " ..
			"line between paragraphs; an http(s):// address becomes a link.",
			DIM)
	local er = add_row(w)
	local e = add_edit(er, desc or "")
	e.multiLine = true
	e:SetFixedHeight(220)
	require("buildat/extension/ui_utils").safe.text_bar(er, e, "aitta page")
	shots = shots or {}
	add_text(w, #shots .. " screenshots (PNG or JPEG, at most 8, each at most " ..
			"1920 px and 2 MB, in name order) in " ..
			tostring(dir) .. (#shots > 0 and ": " ..
			table.concat(shots, ", ") or ""), DIM)
	local result = add_text(w, message or "", st.page_ok and OK or WARN)
	local r = add_row(w)
	add_button(r, "Back", function()
		uistack.main:pop(root)
		page_publish()
	end)
	add_button(r, "Show the folder", function()
		__buildat_create_directories(dir)
		__buildat_aitta_dev("open", dir)
	end)
	add_button(r, "Send", function()
		local zip, err = __buildat_aitta_dev("page_pack", name, e:GetText())
		if not zip then
			result.text = "Not sent: " .. tostring(err)
			result.color = WARN
			return
		end
		result.text = "Sending to " .. url .. "..."
		result.color = DIM
		upload(url, zip, function(id, why)
			st.page_ok = id ~= nil
			uistack.main:pop(root)
			page_page(id and "Sent: " .. id or "Not sent: " .. tostring(why))
		end)
	end, nil, true)
	log:info("aitta publish: the page of " .. pkg ..
			(message and ", " .. message or ""))
end

-- **A remix's page** ([APP_REMIX]): its base's settings as a form over its
-- values (ui_utils' settings_form), and its base's files it may replace,
-- those it has marked. Save writes setting_values and says what an
-- install would refuse; the Dev tile plays it as saved.
page_remix = function(message)
	local name = st.selected
	local text, err = __buildat_aitta_dev("remix_read", name)
	local r = text and network.parse_json(text)
	local root, w = open_window("aitta remix", 780)
	add_text(w, "My own version: " .. tostring(name))
	if message then
		add_text(w, message, OK)
	end
	if type(r) ~= "table" then
		add_text(w, "It cannot be read: " .. tostring(err), WARN)
		log:info("aitta remix: " .. tostring(name) .. ": " .. tostring(err))
		return
	end
	local base = tostring(r.base)
	add_text(w, "Its own settings and files over " .. base .. "'s, run " ..
			"by " .. base .. "'s code. It is on the grid as a Dev tile, to " ..
			"play as saved.", DIM)
	local m = read_meta(name)
	if type(m.setting_values) ~= "table" then
		m.setting_values = {}
	end
	local files = {texture = {}, model = {}, world = {}}
	local type_of = {png = "texture", jpg = "texture", jpeg = "texture",
		mdl = "model", json = "world"}
	local mine = {}
	for _, f in ipairs(type(r.files) == "table" and r.files or {}) do
		local t = type_of[(tostring(f.name):match("%.(%w+)$") or ""):lower()]
		if t then
			table.insert(files[t], f.name)
		end
		if f.mine then
			mine[#mine + 1] = f.name
		end
	end
	local widgets = {row = add_row, label = add_label, text = add_text,
		warn = WARN, dropdown = add_dropdown,
		edit = function(parent, value, on_text)
			local e = add_edit(parent, value)
			magic.SubscribeToEvent(e, "TextChanged", function()
				on_text(e:GetText())
			end)
			return e
		end}
	require("buildat/extension/ui_utils").safe.settings_form(w, r.schema,
			r.values or {}, function(k, v)
		m.setting_values[k] = v
		log:info("aitta remix: " .. k .. " = " .. tostring(v))
	end, widgets, files)
	add_text(w, "Files of your own: a file in " .. USER .. "/dev_apps/" ..
			name .. "/<module>/client_data/ replaces " .. base ..
			"'s file of the same name (it has " .. #(r.files or {}) .. ": " ..
			"textures, models, sounds and worlds). " .. (#mine > 0 and
			"Yours: " .. table.concat(mine, ", ") or "None of yours yet."),
			DIM)
	local result = add_text(w, r.why ~= "" and "Not yet: " ..
			tostring(r.why) or "", WARN)
	local br = add_row(w)
	local function save()
		local ok, werr = write_meta(name, m)
		local again = ok and network.parse_json(__buildat_aitta_dev(
				"remix_read", name) or "")
		local why = not ok and tostring(werr) or type(again) ~= "table" and
				"it cannot be read" or tostring(again.why)
		result.text = why == "" and "Saved" or "Not yet: " .. why
		result.color = why == "" and OK or WARN
		log:info("aitta remix: saved " .. name .. ": " .. (why == "" and
				"ok" or why))
		return why == ""
	end
	add_button(br, "Save", save)
	add_button(br, "Open folder", function()
		__buildat_aitta_dev("open", USER .. "/dev_apps/" .. name)
	end)
	add_button(br, "Next: the package", function()
		if save() then
			uistack.main:pop(root)
			page_package()
		end
	end, nil, true)
	log:info("aitta remix: the page of " .. name .. " (" .. base .. "), " ..
			#mine .. " files of its own")
end

-- [APP_REMIX] "Make my own version" of an app that declares settings
-- (client/launch_grid.lua), id its tree name or installed
-- <author>.<name>@<version>: a remix made in dev_apps and its page
-- opened. Trusted only.
function M.make_remix(id)
	local name, err = __buildat_aitta_dev("remix_new", id)
	log:info("aitta remix: of " .. tostring(id) .. ": " ..
			tostring(name or err))
	if not name then
		return require("buildat/extension/ui_utils").safe.show_message_dialog(
				"Could not make a version of " .. tostring(id) .. ": " ..
				tostring(err))
	end
	st.selected, st.result = name, nil
	refresh_menu()
	page_remix("Made " .. USER .. "/dev_apps/" .. name)
end

function M.safe.open_publish()
	page_package()
end

-- [WORLD_PACKAGES] "Publish this world" on a save of an app that takes
-- worlds (client/launch_grid.lua), code the paths it runs as code and rows
-- its per player rows: the save copied into a world package in dev_apps,
-- made or refreshed, those left out, and the screen opened on it. Trusted
-- only.
function M.publish_world(app, save, code, rows)
	local name, err = __buildat_aitta_dev("world_new", app, save, code or {},
			rows or {})
	log:info("aitta publish: world " .. tostring(save) .. " of " ..
			tostring(app) .. ": " .. tostring(name or err))
	if not name then
		return require("buildat/extension/ui_utils").safe.show_message_dialog(
				"Could not publish " .. tostring(save) .. ": " .. tostring(err))
	end
	st.selected, st.result = name, nil
	page_package("The save " .. save .. " was copied into " .. USER ..
			"/dev_apps/" .. name .. "/world")
end

-- [KIT] stage 5: Kit's export (init.lua's kit_publish, which a server's
-- script calls) written into the Kit package dev_apps/<name>, once the
-- user says yes in a window of this client's: the files of types/ and
-- textures/ only, and the manifest's kind, name and dependencies (the
-- other fields kept, or the author's and a version to start from); then
-- the screen opened on it. [KIT_SCENE_PACKAGES] t.kind "scene": a scene
-- package, its composition, custom types, rows, textures and edits.bin,
-- the manifest's title and game too; its LICENSE (all rights reserved)
-- and licences only where the folder has none
-- simplified: a file the export no longer has stays in the folder
function M.publish_kit(t)
	local ui = require("buildat/extension/ui_utils").safe
	local scene = t.kind == "scene"
	local what = scene and "the scene" or "Kit's export"
	local function refuse(why)
		log:info("aitta publish: " .. what .. " refused: " .. why)
		ui.show_message_dialog("Not published: " .. why)
	end
	if GetPlatform() == "Web" then
		return refuse("publishing needs the native client")
	end
	local name, author = tostring(t.name), tostring(t.author)
	for _, n in ipairs({name, author}) do
		if not n:match("^[a-z0-9_]+$") or #n > 40 then
			return refuse("a name is 1 to 40 of a-z, 0-9 and _: " .. n:sub(1, 40))
		end
	end
	local game = tostring(t.game or "")
	if scene and (not game:match("^[a-z0-9_]+/[a-z0-9_]+$") or #game > 81) then
		return refuse("a scene's game is <author>/<name>: " .. game:sub(1, 81))
	end
	local paths = scene and {files = {"^composition%.json$",
			"^types/[%w_]+%.lua$", "^types/[%w_]+%.client%.lua$",
			"^items%.json$", "^sounds%.json$", "^voxels%.json$",
			"^prefabs%.json$", "^LICENSE$"},
			hex = {"^textures/%x+%.png$", "^edits%.bin$"}} or
			{files = {"^types/[%w_]+%.[a-z]+%.json$"},
			hex = {"^textures/[%w_]+%.png$"}}
	local writes, total = {}, 0
	for which, patterns in pairs(paths) do
		for path, v in pairs(type(t[which]) == "table" and t[which] or {}) do
			local ok = false
			for _, pattern in ipairs(patterns) do
				ok = ok or (type(path) == "string" and path:match(pattern) ~= nil)
			end
			if not ok or type(v) ~= "string" or (which == "hex" and
					(#v % 2 ~= 0 or v:find("[^%x]"))) then
				return refuse("not a file of a " .. (scene and "scene" or "Kit") ..
						" package: " .. tostring(path):sub(1, 60))
			end
			writes[path] = which == "hex" and v:gsub("%x%x", function(h)
				return string.char(tonumber(h, 16))
			end) or v
			total = total + #writes[path]
		end
	end
	local max = (scene and 40 or 4) * 1024 * 1024
	if next(writes) == nil or total > max then
		return refuse("no files, or more than " .. max / 1024 / 1024 .. " MiB")
	end
	local deps = {}
	for _, d in ipairs(type(t.dependencies) == "table" and t.dependencies or {}) do
		deps[#deps + 1] = {kit = tostring(d.kit), version = tostring(d.version)}
	end
	local dir = USER .. "/dev_apps/" .. name
	local m = read_meta(name)
	local kind = scene and "scene" or "kit"
	if next(m) ~= nil and m.kind ~= kind then
		return refuse(dir .. " is a package of another kind")
	end
	-- The author's own licence stays
	local lf = scene and io.open(dir .. "/LICENSE", "rb")
	if lf then
		lf:close()
		writes.LICENSE = nil
	end
	local n = 0
	for _ in pairs(writes) do
		n = n + 1
	end
	local root, w = open_window("aitta kit", 560, nil, {close_glyph = false})
	add_text(w, "Write " .. n .. " files of " .. author .. "'s " ..
			(scene and "scene " .. tostring(t.title or name):sub(1, 40) or
			"prefabs and voxel types") .. " into " .. dir ..
			", and open the publish screen on it?")
	local r = add_row(w)
	add_button(r, "Yes", function()
		uistack.main:pop(root)
		for _, sub in ipairs({"", "/types", "/textures"}) do
			__buildat_create_directories(dir .. sub)
		end
		for path, data in pairs(writes) do
			local ok, err = buildat.write_file_atomic(dir .. "/" .. path, data)
			if not ok then
				return refuse(tostring(err))
			end
		end
		m.kind, m.name = kind, name
		m.author = m.author or author
		m.version = m.version or "0.1.0"
		if scene then
			m.title = tostring(t.title or name):sub(1, 40)
			m.game = game
			m.description = m.description or "A scene made in Kit"
		else
			m.dependencies = deps
			m.description = m.description or "Prefabs and voxel types made in Kit"
		end
		local ok, err = write_meta(name, m)
		if not ok then
			return refuse(tostring(err))
		end
		log:info("aitta publish: " .. what .. ", " .. n .. " files in " .. dir)
		st.selected, st.result = name, nil
		refresh_menu()
		page_package((scene and "The scene" or "Kit's export") ..
				" written into " .. dir)
	end, nil, true)
	add_button(r, "Cancel", function()
		uistack.main:pop(root)
	end)
	log:info("aitta publish: " .. what .. " asked, " .. n .. " files")
end
end
-- vim: set noet ts=4 sw=4:
