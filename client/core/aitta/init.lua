-- Buildat: client/core/aitta/init.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **The client's side of Aitta** ([AITTA_MVP], doc/plan/aitta_plan.md):
-- the Apps from Aitta page and its installs, reports on a release, a
-- reviewer's playtest, serverless runs and publishing (publish.lua).
-- Which Aittas, and the filters that say whether unreviewed releases are
-- shown, are the Starport settings' (client/core/starport), as are
-- the dialogs this draws with.
local log = buildat.Logger("extension/aitta")
local network = require("buildat/core/network")
local uistack = require("buildat/core/uistack")
local magic = require("buildat/core/urho3d").safe
local starport = require("buildat/core/starport")
local effective = starport.effective
local d = starport.dialog
local open_window, is_open, reseal = d.open_window, d.is_open, d.reseal
local add_text, add_label, add_row, add_button, add_edit, add_dropdown =
		d.add_text, d.add_label, d.add_row, d.add_button, d.add_edit,
		d.add_dropdown
local WARN, DIM = d.WARN, d.DIM
local M = {safe = {}}

-- **Aitta's apps** ([AITTA_MVP]): the list from the Aitta in the
-- settings, each release with Install, or Update where an older version
-- of it is installed. Installing fetches the release and its signature
-- and checks both on this side (__buildat_aitta_install); a version is
-- installed beside the others, never over one. Where the filters hide
-- unreviewed content, reviewed releases only. `query`: only the releases whose
-- author/name or description has it, case aside.
-- [AITTA_KEY_IDENTITY] By "<fp>/<name>", a package's key and name: two
-- Aittas' "alice" are two. Each: {version = true}; and the second table
-- the same keys' {author, from (the Aitta it came from), aitta (the one
-- vouching, "" for unverified)} as the install says them.
local function aitta_installed()
	local have, meta = {}, {}
	for _, g in ipairs(buildat.list_apps() or {}) do
		local fp, name, version = tostring(g.name):match("^([%w_]+)%.([%w_]+)@(.+)$")
		if fp and g.fp == fp then
			local k = fp .. "/" .. name
			have[k] = have[k] or {}
			have[k][version] = true
			meta[k] = {author = g.author, from = g.from, aitta = g.aitta}
		end
	end
	for _, x in ipairs(buildat.list_launchers() or {}) do
		local fp, name = tostring(x.name):match("^([%w_]-)__([%w_]+)$")
		if x.kind == "extension" and fp and x.fp == fp and x.version then
			have[fp .. "/" .. name] = {[x.version] = true}
			meta[fp .. "/" .. name] = {author = x.author, from = x.from,
					aitta = x.aitta}
		end
	end
	return have, meta
end
-- An Aitta's host, as a package's name says it beside an author another
-- Aitta has too
local function aitta_host(aitta)
	return tostring(aitta):match("^%a+://([^/]+)") or tostring(aitta)
end
-- A release's package here: "<fp>/<name>" by the key its Aitta lists
-- The installed packages asked again whose key they are, once a run
local revouched = {}
local function package_id(rel)
	local fp = __buildat_aitta_fingerprint(tostring(rel.key or ""))
	return fp ~= "" and fp .. "/" .. tostring(rel.name) or nil
end

-- [AITTA_NATIVE_WASM] An installed release's .wasm its Aitta built, for a
-- local server with no toolchain to build wasm/ with and for serverless play
-- (on the web only that: an in-page release has its own, go_in_page): each name off the list checked, each file its sha256 and
-- 8 MiB at most, kept in the version's .aitta_wasm/. What is not had is a
-- warning, and that server then refuses the module saying why; a later list
-- fetches it. done() after them all. As interface::aitta::fetch_built_wasm.
-- simplified: network.http_get's own 64 MiB bounds a fetch; the cap on
-- what is kept is checked after it
local WASM_MAX = 8 * 1024 * 1024

-- The .wasm of list ({name, sha, max}: checked by the caller) in dir from
-- its Aitta: one there with its sha256 is kept, a fetched one checked by it
-- and by max (WASM_MAX if nil) and written atomically. fail("<name>: why")
-- for one not had, which stops them if it returns true; done() after them
local function fetch_wasm(aitta, dir, list, what, fail, done)
	local todo = {}
	for _, w in ipairs(list) do
		local f = io.open(dir .. "/" .. w.name, "rb")
		local have = f and f:read("*a")
		if f then
			f:close()
		end
		if not have or __buildat_hex(__buildat_sha256(have)) ~= w.sha then
			todo[#todo + 1] = w
		end
	end
	local function next_one()
		local w = table.remove(todo)
		if not w then
			return done()
		end
		network.http_get(aitta .. "/api/v1/aitta/wasm/" .. w.sha .. ".wasm",
				function(body, err)
			local why
			if not body or #body > (w.max or WASM_MAX) or
					__buildat_hex(__buildat_sha256(body)) ~= w.sha then
				why = body and "not the one its Aitta listed" or tostring(err)
			else
				__buildat_create_directories(dir)
				if not buildat.write_file_atomic(dir .. "/" .. w.name, body) then
					why = "could not be written"
				end
			end
			if why then
				if fail(w.name .. ": " .. why) then
					return
				end
			else
				log:info("aitta: " .. what .. ": " .. w.name .. " fetched")
			end
			next_one()
		end, {description = "Aitta (install)"})
	end
	next_one()
end

local function fetch_built_wasm(aitta, dir, rel, done)
	local wasm_dir = tostring(dir) .. "/.aitta_wasm"
	local todo = {}
	for name, sha in pairs(type(rel.web_wasm) == "table" and
			(GetPlatform() ~= "Web" or rel.serverless == true) and
			rel.web_wasm or {}) do
		local module = type(name) == "string" and
				(name:match("^([%w_]+)%.server%.wasm$") or
				name:match("^([%w_]+)%.wasm$"))
		if not module or #module > 64 or type(sha) ~= "string" or
				#sha ~= 64 or not sha:match("^[0-9a-f]+$") then
			log:warning("aitta: " .. tostring(rel.name) ..
					": its Aitta's list names a .wasm wrongly")
		else
			todo[#todo + 1] = {name = name, sha = sha}
		end
	end
	fetch_wasm(aitta, wasm_dir, todo, tostring(rel.name), function(why)
		log:warning("aitta: " .. tostring(rel.name) .. ": " .. why)
	end, function()
		return done and done()
	end)
end

-- **A release fetched and installed** ([REWORK_1019_FIXES] client 10):
-- its signature and archive from its Aitta, both checked by their look
-- before the install -- the signature JSON, the archive a zip ("PK"); a
-- refusal (a playtest's ticket gone, an error page) is said as `refused`.
-- done(dir) or done(nil, why, "fetch"|"install"). o: description (the
-- network's leave), query ("?ticket=..."), review (installed apart),
-- refused, world ({app, code}: a world as a new save of app, done(save)),
-- rel (the list's release: its built .wasm fetched too, before done).
local function fetch_install(aitta, sha256, o, done)
	local base = aitta .. "/api/v1/aitta/archive/" .. tostring(sha256)
	local options = {description = o.description}
	local refused = o.refused or "the Aitta refused it"
	network.http_get(base .. ".sig" .. (o.query or ""), function(sig, e1)
		if not sig or not sig:match("^%s*{") then
			return done(nil, sig and refused or tostring(e1), "fetch")
		end
		network.http_get(base .. ".zip" .. (o.query or ""), function(zip, e2)
			if not zip or zip:sub(1, 2) ~= "PK" then
				return done(nil, zip and refused or tostring(e2), "fetch")
			end
			-- [AITTA_KEY_IDENTITY] Who this Aitta says the key is, asked of
			-- it by this client: the install keeps it as the key's vouch
			-- where it is the manifest's author; unverified where not
			local s = network.parse_json(sig)
			local key = type(s) == "table" and tostring(s.key or "") or ""
			network.http_get(aitta .. "/api/v1/aitta/info?key=" ..
					(key:match("^%x+$") or ""), function(info)
				local dir, why = __buildat_aitta_install(zip, sig, aitta,
						o.review, o.world, info)
				if dir and o.rel then
					return fetch_built_wasm(aitta, dir, o.rel, function()
						done(dir, why, "install")
					end)
				end
				done(dir, why, "install")
			end, options)
		end, options)
	end, options)
end

-- **A report on a release** ([AITTA_REPORTS]), to its Aitta: a reason
-- and what is wrong, with this client's report key for that Aitta where
-- the settings send keys (the Starport settings' report key, by the Aitta's address)
local AITTA_REASONS = {
	{"malware", "Malware or harmful code"},
	{"licence", "Licence or copyright violation"},
	{"broken", "Broken"},
	{"category", "Wrong audience"},
	{"illegal", "Illegal content"},
	{"csam", "Child sexual abuse material"},
	{"harassment", "Harassment or abuse"},
	{"scam", "Scam or phishing"},
	{"impersonation", "Impersonation"},
	{"spam", "Spam"},
	{"other", "Other"},
}
local function aitta_report(aitta, id)
	local root, w = open_window("aitta report", 620, nil, {close_glyph = false})
	add_text(w, "Report " .. id .. " to " .. aitta)
	add_text(w, "A moderator of that Aitta decides. The author is told " ..
			"what was done and why, but not who reported it.", DIM)
	local reason
	local buttons = {}
	for _, r in ipairs(AITTA_REASONS) do
		buttons[#buttons + 1] = add_button(w, r[2], function()
			reason = r[1]
			for i, b in ipairs(buttons) do
				b:GetChild(0).text = (AITTA_REASONS[i][1] == reason and
						"> " or "") .. AITTA_REASONS[i][2]
			end
		end)
	end
	add_text(w, "What is wrong (optional):")
	local text = add_edit(w, "")
	local status = add_text(w, "")
	local r = add_row(w)
	add_button(r, "Send", function()
		if not reason then
			status.text = "Choose a reason"
			return
		end
		local body = {release = id, reason = reason, text = text:GetText()}
		body.key = starport.report_key(aitta)
		status.text = "Sending..."
		network.http_post(aitta .. "/api/v1/aitta/report", network.write_json(body),
				function(answer, err)
			local v = answer and network.parse_json(answer)
			if type(v) == "table" and v.ok then
				status.text = "Sent, receipt " .. tostring(v.receipt)
				log:info("aitta report: sent " .. id .. " " .. reason .. ": " ..
						tostring(v.receipt))
			else
				status.text = "Not sent: " .. tostring(type(v) == "table" and
						v.error or err)
			end
		end, {description = "Aitta"})
	end)
	add_button(r, "Close", function() uistack.main:pop(root) end)
	log:info("aitta report: " .. id)
end
-- For a tile's "Report..." (client/launch_grid.lua)
M.report_release = aitta_report

-- [AITTA_REPORTS] A release its Aitta delisted, installed here: a note in
-- its directory for its tile, from each fetch of the list; gone when it is
-- listed again. simplified: noted when the Aitta page fetches the list,
-- not on its own -- a check at the grid's start when a user asks
local function aitta_note(rel, why)
	local a, n, v = __buildat_aitta_fingerprint(tostring(rel.key or "")),
			tostring(rel.name), tostring(rel.version)
	if not (a:match("^[%w_]+$") and n:match("^[%w_]+$") and
			v:match("^[%w%.%-%+_]+$") and v ~= "." and v ~= "..") then
		return
	end
	local dir = __buildat_get_path("user") .. "/installed/" .. a .. "/" ..
			n .. "/" .. v
	local probe = io.open(dir .. "/meta.json", "rb")
	if not probe then
		return
	end
	probe:close()
	if not why then
		os.remove(dir .. "/.aitta_delisted")
		return
	end
	local f = io.open(dir .. "/.aitta_delisted", "wb")
	if f then
		f:write(tostring(why):sub(1, 500))
		f:close()
		log:info("aitta page: delisted " .. a .. "." .. n .. "@" .. v .. ": " ..
				tostring(why))
		-- No grid refresh here: it pops every window down to Home, this
		-- page with them ([AITTA_PAGE_DELISTED_BACK]). launch_menu draws
		-- Home again when it is back on top after the page closes.
	end
end

-- on_discuss(release): "Discuss" on a release that names its home
-- Hearth ([PACKAGE_SUBJECT]); the grid connects there
-- **Aitta's page** ([AITTA_PAGE_LAYOUT]), laid out as launch_menu's
-- Browse: a package a row in a scrolling list, the selected one's
-- details and actions in the panel beside it (under it on a narrow
-- screen). A click or the keys select; Enter or a click on the selected
-- row runs its main action; Right into the panel, Left back
-- (keyboard_columns). The search filters as it is typed, the dropdown by
-- the package's state; Ctrl+S sorts by name or newest. Escape or a click
-- off the window closes it. A status line at the foot.
-- simplified: copied from browse() rather than shared: launch_menu's
-- layout is tied to its entries, and this page fetches and installs in
-- the trusted extension
-- simplified: no Play: an installed app is a tile on the grid behind
local AITTA_FILTERS = {"All", "Installed", "Updates", "Not installed"}
-- [SERVERLESS_PLAY] On the web there is no server to install an app onto:
-- Apps from Aitta lists the serverless ones, with Play only
local ON_WEB = GetPlatform() == "Web"

-- [ALPHA_KIT_PACKAGES_PUBLIC] A Buildat alpha's package (its manifest's
-- buildat_version an alpha's, or of a Kit kind), to a client that is no
-- alpha: not run and not listed, so none is taken for a stable one.
-- simplified: every Kit kind is an alpha's until 0.8.0 is out; then the
-- kinds go from here, the Aitta's and the Hearth's alpha_package()
local function alpha_package(rel)
	local m = type(rel.manifest) == "table" and rel.manifest or {}
	return not buildat.version():find("-alpha.", 1, true) and
			(tostring(m.buildat_version):find("-alpha.", 1, true) ~= nil or
			m.kind == "template" or m.kind == "scene" or m.kind == "kit")
end

-- **A release this client runs** ([COMPAT_BREAK_07] 8c): nil, or why not
-- for a player. A package's newest is the newest it runs; one it runs none
-- of is shown with this and nothing to install or play.
-- [KIT_TEMPLATES] Aitta lists it as "other": Workbench's New lists it, installed
local function is_template(rel)
	return type(rel.manifest) == "table" and rel.manifest.kind == "template"
end

local function cannot_run(rel)
	local api = tonumber(rel.engine_api) or 0
	if alpha_package(rel) then
		return "a Buildat alpha's package"
	elseif api < __buildat_aitta_dev("engine_api_min") then
		return "made for an older Buildat"
	elseif api > __buildat_aitta_dev("engine_api") then
		return "needs a newer Buildat"
	elseif type(rel.manifest) == "table" and rel.manifest.kind == "kit" then
		-- [KIT] stage 5: Aitta lists it as "other"; Kit's palette has it
		return "a Kit package, installed from Kit's palette in an app's " ..
				"edit mode"
	elseif type(rel.manifest) == "table" and rel.manifest.kind == "scene" then
		-- [KIT_SCENE_PACKAGES] the same, added to a Workbench game
		return "a scene, added from Kit's palette in a Workbench game's " ..
				"edit mode"
	elseif rel.kind and rel.kind ~= "app" and rel.kind ~= "extension" and
			rel.kind ~= "world" and rel.kind ~= "remix" and
			not is_template(rel) then
		return "a kind of package this Buildat does not know"
	end
end

-- [WORLD_PACKAGES] The app a world is a save of, as its manifest names it
-- (the install checks it again), and whether that app here takes worlds:
-- its launcher's {code}, or nil and why not
local function world_app(rel)
	local app = type(rel.app) == "string" and rel.app or ""
	-- [AITTA_KEY_IDENTITY] "<author>.<name>", the installed one of that
	-- author from the world's Aitta: "<fp>.<name>" here
	local author, name = app:match("^([%w_]+)%.([%w_]+)$")
	if author and not (#author == 20 and author:match("^[0-9a-f]+$")) then
		local have, meta = aitta_installed()
		for k, _ in pairs(have) do
			local fp, n = k:match("^(.-)/(.*)$")
			if n == name and meta[k].author == author and
					meta[k].from == rel.aitta then
				app = fp .. "." .. name
			end
		end
	end
	local wp = (buildat.world_packages() or {})[app]
	if not wp then
		return app, nil, app == "" and "it names no app" or app ..
				" is not here, or does not take worlds"
	end
	return app, wp
end

-- By SemVer; by the time an Aitta listed it for a version that is not one
local function newer_release(rel, old)
	local c = starport.semver_cmp(rel.version, old.version)
	if c then
		return c > 0
	end
	return (tonumber(rel.time) or 0) > (tonumber(old.time) or 0)
end

-- [WEB_LOCAL_AITTA] A release whose server runs in the page: its modules
-- are .wasm, which its Aitta built at publish ("web_wasm", the names the
-- page's server looks for and their sha256); or it has C++, linked into a
-- server of its own ("web_cpp", "web_server", [WEB_LOCAL_AITTA_CPP])
local function in_page(rel)
	return ON_WEB and rel.serverless ~= true and type(rel.web_wasm) == "table" and
			(rel.web == true or (rel.web_cpp == true and
			type(rel.web_server) == "table"))
end

-- [WEB_LOCAL_AITTA] An installed release run in the page: its .wasm
-- fetched from its Aitta, each checked against its sha256, kept under .web/
-- in its directory, and the page goes to ?local=<fp>.<name>@<version>,
-- which runs the engine's server for packages on it (web/index.html)
local function go_in_page(key, rel)
	local ui = require("buildat/extension/ui_utils").safe
	local a, n, v = key:match("^([%w_]+)/([%w_]+)$")
	v = tostring(rel.version)
	if not a or not v:match("^[%w][%w%.%+%-]*$") then
		return
	end
	local id = a .. "." .. n .. "@" .. v
	local dir = __buildat_get_path("user") .. "/installed/" .. a .. "/" ..
			n .. "/" .. v .. "/.web"
	__buildat_create_directories(dir)
	local todo = {}
	for name, sha in pairs(rel.web_wasm) do
		if type(name) ~= "string" or type(sha) ~= "string" or
				not (name:match("^[%w_]+%.wasm$") or
				name:match("^[%w_]+%.server%.wasm$")) or
				not sha:match("^%x+$") or #sha ~= 64 then
			return ui.show_message_dialog("Could not start " .. key ..
					": its Aitta's list names a .wasm wrongly")
		end
		todo[#todo + 1] = {name = name, sha = sha:lower()}
	end
	-- [WEB_LOCAL_AITTA_CPP] Its own server .wasm, with its C++ modules,
	-- which its Aitta linked for the page's engine: server.engine.wasm, a
	-- name no module's .wasm has, and server.json, for the page (empty
	-- without one)
	local own = rel.web_server
	local server_json = ""
	if own ~= nil then
		local sha, js, shift = type(own) == "table" and own.wasm,
				type(own) == "table" and own.js,
				type(own) == "table" and tonumber(own.shift)
		if type(sha) ~= "string" or not sha:match("^%x+$") or #sha ~= 64 or
				type(js) ~= "string" or not js:match("^%x+$") or #js ~= 64 or
				not shift or shift ~= math.floor(shift) or
				math.abs(shift) >= 1e9 then
			return ui.show_message_dialog("Could not start " .. key ..
					": its Aitta's list names its server wrongly")
		end
		-- No module, so not under the engine's cap
		todo[#todo + 1] = {name = "server.engine.wasm", sha = sha:lower(),
				max = math.huge}
		server_json = network.write_json({js = js:lower(),
				shift = string.format("%d", shift)})
	end
	-- Kept from the last Play: what is there with its sha256 is not fetched
	-- again (Workbench's server.engine.wasm, over 15 MB)
	fetch_wasm(rel.aitta, dir, todo, id, function(why)
		log:warning("aitta: could not start " .. id .. ": " .. why)
		ui.show_message_dialog("Could not start " .. key .. ": " .. why)
		return true
	end, function()
		if not buildat.write_file_atomic(dir .. "/server.json", server_json) then
			return ui.show_message_dialog("Could not start " .. key ..
					": server.json could not be written")
		end
		log:info("aitta: play " .. id .. " in the page")
		return __buildat_web_go_local(id)
	end)
end

-- An installed release's client half started with no server, the pages
-- over the launcher taken down first; one whose server runs in the page
-- (rel given), run there
-- key: "<fp>/<name>" ([AITTA_KEY_IDENTITY])
local function play_installed(key, version, rel, fetched)
	if rel and in_page(rel) then
		return go_in_page(key, rel)
	end
	-- A .wasm its Aitta built after this was installed
	local fp, name = key:match("^([%w_]+)/([%w_]+)$")
	if rel and rel.aitta and rel.serverless == true and fp and not fetched then
		return fetch_built_wasm(rel.aitta, __buildat_get_path("user") ..
				"/installed/" .. fp .. "/" .. name .. "/" .. tostring(version),
				rel, function()
			play_installed(key, version, rel, true)
		end)
	end
	local id = key:gsub("/", ".", 1) .. "@" .. tostring(version)
	log:info("aitta: play " .. id .. " serverless")
	if uistack.main.stack[1] then
		pcall(function()
			uistack.main:pop_to(uistack.main.stack[1])
		end)
	end
	local ok, why = buildat.serverless_play(id)
	if not ok then
		log:warning("aitta: play " .. id .. ": " .. tostring(why))
		require("buildat/extension/ui_utils").safe.show_message_dialog(
				"Could not start " .. key .. ": " .. tostring(why))
	end
end

-- [PACKAGE_MEDIA] A release's "icon" or "screenshot" by its hash, from its
-- Aitta, checked and kept under the cache's package_media/: the resource
-- name, or nil where it has none or it is still on its way (got(name)
-- then, once)
local MEDIA_DIR = __buildat_get_path("cache") .. "/package_media/"
local media_asked = {}
local function aitta_media(rel, which, got)
	local h = type(rel[which]) == "string" and rel[which]:lower()
	if not h or not h:match("^%x+$") or #h ~= 64 then
		return nil
	end
	for _, ext in ipairs({".png", ".jpg"}) do
		local f = io.open(MEDIA_DIR .. h .. ext, "rb")
		if f then
			f:close()
			return h .. ext
		end
	end
	if not media_asked[h] then
		media_asked[h] = true
		network.http_get(tostring(rel.aitta) .. "/api/v1/aitta/media/" .. h,
				function(body, err)
			local name, why = nil, err
			if body then
				name, why = __buildat_keep_package_media(body, which)
			end
			if not name or name:sub(1, 64) ~= h then
				log:warning("aitta: " .. which .. " " .. h .. " not kept (" ..
						tostring(why or name) .. ")")
				return
			end
			log:info("aitta: " .. which .. " " .. name .. " kept")
			if got then
				got(name)
			end
		end, {description = "Aitta (images)"})
	end
	return nil
end

-- [LIVELY_MENU] "today", "3 days ago": a release's age on its row
local function days_ago(t)
	local d = math.floor((os.time() - (tonumber(t) or 0)) / 86400)
	return d < 1 and "today" or d == 1 and "1 day ago" or d .. " days ago"
end
-- A text cut to n bytes on a character's edge
local function cut(s, n)
	return #s <= n and s or s:sub(1, n - 3):gsub("[\192-\255][\128-\191]*$",
			"") .. "..."
end

local function aitta_page(message, query, on_discuss, filter, by, chosen)
	filter = filter or "All"
	by = by or "name"
	local e = effective()
	local ui_utils = require("buildat/extension/ui_utils").safe
	local narrow = magic.ui.root.width < 760
	local width = math.min(magic.ui.root.width - 16, 1000)
	local panel_w = narrow and width - 24 or 360
	local list_w = narrow and width - 24 or width - 24 - panel_w - 12
	local room = math.max(120, magic.ui.root.height - 180 -
			(narrow and 250 or 0))
	local root, w = open_window("aitta", width)
	local function reopen(m, q, f, b, c)
		-- A call left over from a page already replaced does nothing
		-- ([AITTA_FILTER_POP])
		if uistack.main.stack[#uistack.main.stack] ~= root then
			return
		end
		uistack.main:pop(root)
		aitta_page(m, q, on_discuss, f, b, c)
	end
	add_text(w, "Apps from Aitta (" .. (#e.aittas > 0 and
			table.concat(e.aittas, ", ") or "none in the Starport settings") ..
			")")
	-- [AITTA_REVIEW]: under the lock, a package's newest reviewed release
	-- only, and none of a package with none
	local only_reviewed = not e.filters.unreviewed
	if only_reviewed then
		add_text(w, "This client's filters hide unreviewed releases.", DIM)
	end
	local top = add_row(w)
	local search = add_edit(top, query or "")
	search.minWidth = narrow and 140 or 300
	add_dropdown(top, AITTA_FILTERS, filter, function(f)
		reopen(nil, search:GetText(), f, by, chosen)
	end, {width = 160, height = 24})
	local body = w:CreateChild("UIElement")
	body:SetLayout(narrow and magic.LM_VERTICAL or magic.LM_HORIZONTAL, 12,
			magic.IntRect(0, 0, 0, 0))
	local view = ui_utils.list_view(body, list_w, room, {wheel = 28,
			label_share = 0.55})
	-- The panel scrolls too: a description and a changelog are the
	-- author's length
	local pview = ui_utils.list_view(body, panel_w, narrow and 240 or room,
			{wheel = 28, fill = true, spacing = 6})
	local panel = pview.list
	ui_utils.keyboard_columns(w, view.viewport, pview.viewport)
	local status = add_text(w, message or "Fetching the list...",
			message and WARN or DIM)
	if message then
		log:info("aitta status: " .. message)
	end
	local function say(s, color)
		log:info("aitta status: " .. s)
		status:SetText(s)
		status.color = color or DIM
		reseal(status)
	end
	root:SubscribeToStackEvent("KeyDown", function(_, data)
		if data:GetInt("Key") == magic.KEY_S and
				magic.input:GetQualifierDown(magic.QUAL_CTRL) then
			reopen(nil, search:GetText(), filter,
					by == "name" and "newest" or "name", chosen)
		end
	end)

	local packages = {}
	local have = {}
	local lists = {} -- each Aitta's releases, as its list said them
	-- [LIVELY_MENU] Hearth's feed: each package's posts and newest threads
	local feed = nil
	local function state(p)
		local mine = have[p.id]
		return not mine and "Not installed" or
				mine[tostring(p.rel.version)] and "Installed" or "Updates"
	end
	local function ptext(s, color, size)
		local t = add_text(panel, s, color)
		t:SetFixedWidth(panel_w)
		if size then
			t:SetFontSize(size)
		end
		return t
	end
	-- [APP_REMIX] A remix's base where it is a package that is not here:
	-- the release to install first from the remix's Aitta (the newest of
	-- base_version's major at or above it, as the loader takes one), nil
	-- for none needed, or false and why not
	local function base_release(rel)
		local a, n = tostring(rel.base or ""):match("^([%w_]+)%.([%w_]+)$")
		if rel.kind ~= "remix" or not a then
			return nil
		end
		local least = tostring(rel.base_version or "")
		local function fits(v)
			v = tostring(v)
			return least == "" or (v:match("^(%d+)%.") ==
					least:match("^(%d+)%.") and
					(starport.semver_cmp(v, least) or -1) >= 0)
		end
		-- [AITTA_KEY_IDENTITY] By that author from the remix's Aitta, as
		-- the install resolves it
		local have, meta = aitta_installed()
		for k, h in pairs(have) do
			if meta[k].author == a and k:match("/(.*)$") == n and
					meta[k].from == rel.aitta then
				for v, _ in pairs(h) do
					if fits(v) then
						return nil
					end
				end
			end
		end
		local best = nil
		for _, r in ipairs(lists[rel.aitta] or {}) do
			if type(r) == "table" and r.author == a and r.name == n and
					(r.kind == nil or r.kind == "app") and fits(r.version) and
					not cannot_run(r) and (not only_reviewed or
					r.review == "reviewed") and
					(not best or newer_release(r, best)) then
				best = r
			end
		end
		if not best then
			return false, "its base " .. a .. "/" .. n .. (least ~= "" and
					" " .. least or "") .. " is not on " .. tostring(rel.aitta)
		end
		return best
	end
	-- [AITTA_WEB_BUILD_LEFTOVERS] One install at a time from a page: a
	-- double-click's second is dropped
	local installing = false
	local function install(p, play)
		if installing then
			return log:info("aitta: " .. p.key .. ": an install runs already")
		end
		local rel, k = p.rel, p.key
		local base, why_not = base_release(rel)
		if base == false then
			return say("Not installed: " .. why_not, WARN)
		elseif base then
			local bk = base.author .. "/" .. base.name .. " " ..
					tostring(base.version)
			say("Fetching its base " .. bk .. "...")
			installing = true
			return fetch_install(rel.aitta, base.sha256,
					{description = "Aitta (install)", rel = base}, function(dir, why)
				installing = false
				if not is_open(root) then
					return log:info("aitta: the base " .. bk .. " done, its page gone")
				end
				if not dir then
					return say("Not installed: its base " .. bk .. ": " ..
							tostring(why), WARN)
				end
				log:info("aitta: the base " .. bk .. " installed")
				install(p, play)
			end)
		end
		-- [WORLD_PACKAGES] A world: a new save of its app each time, played
		local world = nil
		if rel.kind == "world" then
			local app, wp, why = world_app(rel)
			if not wp then
				return say("Not installed: " .. why, WARN)
			end
			world = {app = app, code = wp.code}
		end
		say("Fetching " .. p.label .. "...")
		installing = true
		fetch_install(rel.aitta, rel.sha256, {description = "Aitta (install)",
				world = world, rel = rel}, function(dir, why, stage)
			installing = false
			-- [AITTA_WEB_BUILD_LEFTOVERS] Done after its page went (Escape
			-- while it fetched)
			if not is_open(root) then
				return log:info("aitta: " .. k .. " done, its page gone: " ..
						tostring(dir or why))
			end
			if stage == "fetch" then
				return say("Could not fetch: " .. why, WARN)
			end
			if world then
				if not dir then
					return say("Not installed: " .. tostring(why), WARN)
				end
				log:info("aitta: " .. k .. " " .. tostring(rel.version) ..
						" installed as the save " .. dir .. " of " .. world.app)
				pcall(function() uistack.main:pop_to(uistack.main.stack[1]) end)
				local menu = buildat.menu_extension()
				if menu and type(menu.refresh) == "function" then
					menu.refresh()
				end
				local ok, err = buildat.safe.launch_save(world.app, dir)
				if not ok then
					log:warning("aitta: play " .. dir .. ": " .. tostring(err))
				end
				return
			end
			if dir and play then
				return play_installed(p.id, rel.version, rel)
			end
			-- Read before the grid's refresh, which takes the page down
			local q = search:GetText()
			uistack.main:pop(root)
			-- The grid behind, with the new tile on it
			local menu = dir and buildat.menu_extension()
			if menu and type(menu.refresh) == "function" then
				menu.refresh()
			end
			aitta_page(dir and ("Installed " .. p.label .. " " ..
					tostring(rel.version) .. (rel.kind == "extension" and
					(": the extension " .. tostring(rel.author) .. "__" ..
					tostring(rel.name) .. ", in the sandbox") or
					": it is on the grid")) or
					("Not installed: " .. tostring(why)),
					q, on_discuss, filter, by, k)
		end)
	end
	local selected = nil
	local last_click = {}
	local function fill(p)
		selected = p
		panel:RemoveAllChildren()
		local rel = p.rel
		log:info("aitta panel: " .. p.key .. " " .. tostring(rel.version))
		ptext(p.label, nil, 18)
		ptext(tostring(rel.version) .. ", " .. (rel.kind == "extension" and
				"an extension" or rel.kind == "world" and "a world for " ..
				tostring(rel.app) .. (rel.app_version and " " ..
				tostring(rel.app_version) or "") or rel.kind == "remix" and
				"a version of " .. tostring(rel.base) or is_template(rel) and
				"a template for Workbench" or "an app") ..
				((rel.serverless == true or
				rel.web == true or rel.web_cpp == true) and
				", runs in the browser" or "") .. ", by " ..
				tostring(rel.author) .. "; " .. (rel.review == "reviewed" and
				"reviewed" or "unreviewed"), DIM)
		ptext(tostring(rel.license_code) .. " / " ..
				tostring(rel.license_media) .. ", " ..
				math.floor((tonumber(rel.size) or 0) / 1000) .. " kB", DIM)
		if rel.description and rel.description ~= "" then
			ptext(tostring(rel.description))
		end
		local why_not = cannot_run(rel)
		if why_not then
			ptext("Not for this Buildat: it is " .. why_not .. ".", WARN)
		end
		-- Its screenshot, the panel's width at most and 200 high
		local shot = aitta_media(rel, "screenshot", function()
			if selected == p and is_open(root) then
				fill(p)
			end
		end)
		local tex = shot and magic.cache:GetResource("Texture2D", shot)
		if tex and tex.width > 0 and tex.height > 0 then
			local img = panel:CreateChild("BorderImage")
			img.texture = tex
			local sw = math.min(panel_w, math.floor(200 * tex.width / tex.height))
			img:SetFixedSize(sw, math.floor(sw * tex.height / tex.width))
			reseal(img)
			log:info("aitta panel: screenshot " .. shot)
		end
		if rel.kind == "world" then
			local app, wp, why = world_app(rel)
			ptext(wp and "Installs as a new save of " .. app .. " and plays " ..
					"it. It is save data, with no code." or "Cannot be installed: " ..
					why .. ".", wp and DIM or WARN)
		elseif rel.kind == "remix" then
			local base, why = base_release(rel)
			ptext("Its own settings and files over " .. tostring(rel.base) ..
					"'s, with no code: it runs " .. tostring(rel.base) ..
					"'s code in the server's sandbox." .. (base and " Installs " ..
					base.author .. "/" .. base.name .. " " ..
					tostring(base.version) .. " from this Aitta too." or ""),
					DIM)
			if base == false then
				ptext("Cannot be installed: " .. why .. ".", WARN)
			end
		elseif is_template(rel) then
			ptext("Once installed, Workbench's New lists it: a starting " ..
					"point with no code.", DIM)
		elseif rel.kind ~= "extension" then
			ptext("It runs in the server's sandbox: it cannot reach your " ..
					"files, only its own saves.", DIM)
		end
		local changelog = ptext("", DIM)
		local st = state(p)
		local actions = add_row(panel)
		-- [SERVERLESS_PLAY] Play: installed first where it is not; on the
		-- web, with no server to install onto, only Play
		if (rel.serverless == true or in_page(rel)) and not why_not then
			add_button(actions, "Play", function()
				if st == "Installed" then
					play_installed(p.id, rel.version, rel)
				else
					install(p, true)
				end
			end, true, true)
		end
		if not ON_WEB and not why_not and rel.kind == "world" then
			add_button(actions, "Install and play", function() install(p) end,
					select(2, world_app(rel)) ~= nil, true)
		elseif not ON_WEB and not why_not then
			add_button(actions, st == "Installed" and "Installed" or
					st == "Updates" and "Update" or "Install",
					function() install(p) end, st ~= "Installed",
					rel.serverless ~= true)
		end
		-- Without its own, the Hearth its Aitta's Starport recommends, or
		-- the one in the settings ([LIVELY_MENU])
		if not (type(rel.home_hearth) == "string" and
				rel.home_hearth:match("^https?://")) then
			rel.home_hearth = starport.safe.fallback_hearth(rel.aitta) or
					starport.hearth_url()
		end
		if on_discuss and rel.home_hearth then
			add_button(actions, "Discuss", function()
				uistack.main:pop(root)
				on_discuss(rel)
			end)
		end
		add_button(actions, "Report...", function()
			aitta_report(rel.aitta, p.key .. "/" .. tostring(rel.version))
		end)
		-- [LIVELY_MENU] Its newest threads on the feed's Hearth, each
		-- opened there.
		-- simplified: the Hearth in the settings, not the package's home
		-- Hearth when that is another; Discuss goes to the home
		local talk = feed and feed.packages[p.key]
		if talk then
			ptext("On " .. feed.url:gsub("^https?://", "") .. ": " ..
					talk.posts .. " posts", DIM)
			for _, t in ipairs(talk.threads) do
				log:info("aitta panel: thread " .. t.id .. " " .. t.title)
				add_button(panel, cut(t.title, math.floor(panel_w / 9)),
						function()
					uistack.main:pop(root)
					buildat.safe.open_hearth_thread(t.id)
				end)
			end
		end
		pview:fit()
		reseal(panel)
		local id = p.key .. "/" .. tostring(rel.version)
		network.http_get(rel.aitta .. "/api/v1/aitta/release?id=" .. id,
				function(body)
			local v = body and network.parse_json(body)
			if selected == p and is_open(root) and type(v) == "table" and
					type(v.changelog) == "string" and v.changelog ~= "" then
				changelog:SetText("Changes:\n" .. v.changelog)
				pview:fit()
				reseal(changelog)
			end
		end, {description = "Aitta (app list)"})
	end
	local function show_rows()
		view.list:RemoveAllChildren()
		local q = search:GetText():lower()
		local shown = {}
		for _, p in ipairs(packages) do
			if (filter == "All" or state(p) == filter) and (q == "" or
					p.key:lower():find(q, 1, true) or tostring(
					p.rel.description or ""):lower():find(q, 1, true)) then
				shown[#shown + 1] = p
			end
		end
		-- [WORLD_PACKAGES] By name, a world under its app: after the app's
		-- row where the app is listed, else where its name sorts
		local function by_name(p)
			if p.rel.kind == "world" then
				return tostring(p.rel.app):gsub("%.", "/", 1):lower() ..
						"\1" .. p.key:lower()
			end
			return p.key:lower()
		end
		table.sort(shown, function(a, b)
			if by == "newest" then
				return (tonumber(a.rel.time) or 0) > (tonumber(b.rel.time) or 0)
			end
			return by_name(a) < by_name(b)
		end)
		local first
		for _, p in ipairs(shown) do
			local st = state(p)
			-- simplified: a long name cut by its length, about 10 units a
			-- character at the rows' size
			local most = math.floor(list_w * 0.55 / 10)
			local b = view:row({label = #p.label > most and
					p.label:sub(1, most - 3) .. "..." or p.label,
					icon = aitta_media(p.rel, "icon", function()
						if is_open(root) then
							show_rows()
						end
					end)},
					tostring(p.rel.version) ..
					(p.rel.kind == "world" and ", world for " ..
					tostring(p.rel.app) or "") ..
					-- [LIVELY_MENU] Its activity: the release's age, and
					-- its posts on the feed's Hearth
					((narrow or not tonumber(p.rel.time)) and "" or
					", " .. days_ago(p.rel.time)) ..
					(feed and feed.packages[p.key] and ", " ..
					feed.packages[p.key].posts .. " posts" or "") ..
					(cannot_run(p.rel) and ", not for this Buildat" or
					st == "Installed" and ", installed" or
					st == "Updates" and ", update" or "") ..
					-- The panel says it where a row has no room
					((p.rel.review == "reviewed" or narrow) and "" or
					", unreviewed"))
			magic.SubscribeToEvent(b, "Focused", function()
				if selected ~= p then
					fill(p)
				end
			end)
			-- As Browse's: Enter or a second click within half a second
			-- runs it, a click selects it
			magic.SubscribeToEvent(b, "Released", function()
				local t = buildat.get_time_us()
				local enter = magic.input:GetKeyDown(magic.KEY_RETURN) or
						magic.input:GetKeyDown(magic.KEY_KP_ENTER)
				if (enter or t - (last_click[p] or 0) < 500000) and
						state(p) ~= "Installed" and not cannot_run(p.rel) then
					install(p)
				elseif selected ~= p then
					fill(p)
				end
				last_click[p] = t
			end)
			if p.key == chosen or p.id == chosen or not first then
				first = {p = p, b = b}
			end
		end
		if #shown == 0 then
			add_text(view.list, #packages == 0 and "No packages" or
					"Nothing matches", DIM)
		end
		view:fit()
		if first and (not selected or chosen == first.p.key) then
			fill(first.p)
			view:show(first.b)
		end
		reseal(w)
		return #shown
	end
	magic.SubscribeToEvent(search, "TextChanged", function()
		if #packages > 0 then
			local n = show_rows()
			say(n .. " of " .. #packages .. " packages")
		end
	end)
	-- Every Aitta's list, merged as Starports' are: a release shown once
	-- by its key's fingerprint, name and version, from the first Aitta
	-- listing it; a package is its newest
	local errors, waiting = {}, #e.aittas
	local function show_all()
		local newest, order = {}, {}
		for _, a in ipairs(e.aittas) do
			for _, rel in ipairs(lists[a] or {}) do
				if type(rel) == "table" and (not only_reviewed or
						rel.review == "reviewed") and
						(rel.serverless == true or not ON_WEB or
						in_page(rel)) and not alpha_package(rel) then
					-- The Aitta it came from, never the list's own word: a list
					-- naming another address sent this client's fetches there
					rel.aitta = a
					local k = package_id(rel)
					log:info("aitta page: " .. tostring(rel.author) .. "/" ..
							tostring(rel.name) .. " " ..
							tostring(rel.version) .. " " ..
							(rel.review == "reviewed" and "reviewed" or
							"unreviewed"))
					if not k then
						-- no key, no package ([AITTA_KEY_IDENTITY])
					elseif not newest[k] then
						order[#order + 1] = k
					end
					local old = k and newest[k]
					local runs = not cannot_run(rel)
					local old_runs = old and not cannot_run(old)
					if k and (not old or (runs and not old_runs) or
							(runs == old_runs and newer_release(rel, old))) then
						newest[k] = rel
					end
				end
			end
		end
		local meta
		have, meta = aitta_installed()
		-- [AITTA_NATIVE_WASM] One installed before its Aitta had built its
		-- .wasm: what is missing, fetched now
		for _, id in ipairs(order) do
			local rel = newest[id]
			local fp, name = id:match("^([%w_]+)/([%w_]+)$")
			local v = tostring(rel.version)
			if fp and have[id] and have[id][v] and v:match("^[%w][%w%.%+%-]*$") then
				fetch_built_wasm(rel.aitta, __buildat_get_path("user") ..
						"/installed/" .. fp .. "/" .. name .. "/" .. v, rel)
			end
		end
		-- [AITTA_KEY_IDENTITY] A package is its key's: two of one
		-- author/name (two Aittas' "alice") are two rows, each named with
		-- its Aitta's host; an installed one no Aitta vouched for says so
		local named = {}
		for _, id in ipairs(order) do
			local rel = newest[id]
			local k = tostring(rel.author) .. "/" .. tostring(rel.name)
			named[k] = (named[k] or 0) + 1
		end
		for id, m in pairs(meta) do
			local k = tostring(m.author) .. "/" .. id:match("/(.*)$")
			if not newest[id] then
				named[k] = (named[k] or 0) + 1
			end
		end
		for _, id in ipairs(order) do
			local rel = newest[id]
			local k = tostring(rel.author) .. "/" .. tostring(rel.name)
			local label = k
			if named[k] > 1 then
				label = label .. " @" .. aitta_host(rel.aitta)
			end
			if meta[id] and meta[id].aitta == "" then
				label = label .. " (unverified)"
			end
			packages[#packages + 1] = {key = k, id = id, rel = rel,
					label = label}
			-- One installed that its Aitta did not vouch for (unreached
			-- then): asked again, its key as this list has it
			if meta[id] and meta[id].aitta == "" and meta[id].from == rel.aitta and
					not revouched[id] then
				revouched[id] = true
				network.http_get(rel.aitta .. "/api/v1/aitta/info?key=" ..
						(tostring(rel.key):match("^%x+$") or ""), function(info)
					if info and __buildat_aitta_vouch(id:match("^(.-)/"),
							rel.aitta, info) then
						log:info("aitta: " .. k .. " vouched for by " .. rel.aitta)
					end
				end, {description = "Aitta (vouch)"})
			end
		end
		local n = show_rows()
		if not message then
			say(#packages .. " packages" .. (n < #packages and ", " .. n ..
					" shown" or "") .. (#errors > 0 and "; " ..
					table.concat(errors, "; ") or ""),
					#errors > 0 and WARN or DIM)
		end
	end
	for _, a in ipairs(e.aittas) do
		network.http_get(a .. "/api/v1/aitta/list", function(body, err)
			local v = body and network.parse_json(body)
			if type(v) == "table" and v.ok and type(v.releases) == "table" then
				lists[a] = v.releases
				for _, rel in ipairs(v.releases) do
					if type(rel) == "table" then
						aitta_note(rel, nil)
					end
				end
				for _, d in ipairs(type(v.delisted) == "table" and
						v.delisted or {}) do
					if type(d) == "table" then
						aitta_note(d, d.why ~= "" and d.why or "delisted")
					end
				end
			else
				errors[#errors + 1] = a .. ": " .. tostring(body and
						"the answer was not a list" or err)
			end
			waiting = waiting - 1
			-- The page closed or replaced while it fetched: its list is
			-- gone
			if waiting == 0 and is_open(root) then
				show_all()
			end
		end, {description = "Aitta (app list)"})
	end
	if waiting == 0 then
		say("No Aittas in the Starport settings")
	end
	starport.safe.hearth_feed(function(f)
		feed = f
		if f and is_open(root) and #packages > 0 then
			show_rows()
			if selected then
				fill(selected)
			end
		end
	end)
end

-- **A reviewer's playtest** ([AITTA_REVIEW]), offered by an Aitta's review
-- page (buildat.offer_playtest, client/api.lua) after leaving to the
-- launcher: asked here, in the launcher's own dialog; on yes the release
-- and its signature fetched by the ticket, checked as an install is, put
-- under <user>/review apart from the installed ones, and started with
-- start(app). A client whose filters hide unreviewed content says so.
function M.playtest(offer, start)
	local ui = require("buildat/extension/ui_utils").safe
	local id = offer.release
	if not effective().filters.unreviewed then
		log:info("playtest: refused by the filters")
		ui.show_message_dialog("This client's filters hide unreviewed " ..
				"content, so it cannot playtest " .. id .. ". To allow it, " ..
				"show unreviewed apps in the Starport settings.")
		return
	end
	ui.show_confirm_dialog("Playtest " .. id .. " from " .. offer.aitta ..
			"? It is not reviewed. It is installed separately, under " ..
			"review/ in your user folder, and runs in the server's sandbox.", function()
		log:info("playtest: yes, " .. id)
		-- The network's own leave for the Aitta's address is asked as for
		-- any fetch, once
		fetch_install(offer.aitta, offer.sha256, {description = "Aitta (playtest)",
				query = "?ticket=" .. offer.ticket, review = true,
				refused = "the ticket was refused"}, function(dir, why)
			if not dir then
				log:warning("playtest: " .. id .. ": " .. tostring(why))
				return ui.show_message_dialog("Not installed: " .. tostring(why))
			end
			-- [AITTA_KEY_IDENTITY] review/<fp>__<name>/<version>
			local fp, name, version = tostring(dir):match(
					"review/([%w_]-)__([%w_]+)/([^/]+)/?$")
			if not fp then
				return ui.show_message_dialog("Not installed: " .. tostring(dir))
			end
			local app = "review:" .. fp .. "." .. name .. "@" .. version
			log:info("playtest: installed " .. app .. " in " .. dir)
			local menu = buildat.menu_extension()
			if menu and type(menu.refresh) == "function" then
				menu.refresh()
			end
			start(app)
		end)
	end, function()
		log:info("playtest: no, " .. id)
	end, "Playtest", "Cancel")
end

-- [SERVERLESS_PLAY] BUILDAT_RUN=<author>/<name>, a play page's #run=: the
-- newest serverless release of it on the Aittas in the settings (or one
-- whose server runs in the page, [WEB_LOCAL_AITTA]), installed if it is
-- not (the signature checked) and played. With no answer from them, an
-- installed version of it is played with no server.
function M.run_serverless(key)
	local ui = require("buildat/extension/ui_utils").safe
	local e = effective()
	local function failed(why)
		log:warning("run " .. key .. ": " .. why)
		ui.show_message_dialog("Could not start " .. key .. ": " .. why)
	end
	local best, waiting, errors = nil, #e.aittas, {}
	local function decide()
		-- [AITTA_KEY_IDENTITY] The best release's key's package; with no
		-- answer, an installed one whose author and name are these
		local installed, meta = aitta_installed()
		local id = best and package_id(best)
		local have = id and installed[id]
		if best and have and have[tostring(best.version)] then
			return play_installed(id, best.version, best)
		end
		if best and id then
			fetch_install(best.aitta, best.sha256, {description = "Aitta (install)",
					rel = best}, function(dir, why)
				if not dir then
					return failed(tostring(why))
				end
				play_installed(id, best.version, best)
			end)
			return
		end
		local a, n = key:match("^([^/]+)/(.+)$")
		for k, h in pairs(installed) do
			if meta[k].author == a and k:match("/(.*)$") == n then
				for version, _ in pairs(h) do
					return play_installed(k, version)
				end
			end
		end
		failed(#errors > 0 and table.concat(errors, "; ") or
				"no Aitta in the settings lists it as playable in the browser")
	end
	for _, a in ipairs(e.aittas) do
		network.http_get(a .. "/api/v1/aitta/list", function(body, err)
			local v = body and network.parse_json(body)
			if type(v) == "table" and type(v.releases) == "table" then
				for _, rel in ipairs(v.releases) do
					if type(rel) == "table" and (rel.serverless == true or
							in_page(rel)) and not cannot_run(rel) and
							tostring(rel.author) .. "/" ..
							tostring(rel.name) == key and
							(e.filters.unreviewed or rel.review == "reviewed")
							and (not best or newer_release(rel, best)) then
						rel.aitta = a
						best = rel
					end
				end
			else
				errors[#errors + 1] = a .. ": " .. tostring(err or
						"the answer was not a list")
			end
			waiting = waiting - 1
			if waiting == 0 then
				decide()
			end
		end, {description = "Aitta (app list)"})
	end
	if waiting == 0 then
		decide()
	end
end

-- [LIVELY_MENU] **The newest packages**, for the launcher's "now" strip:
-- each Aitta in the settings whose host the user has accepted (Home
-- opens no permission dialog), its list fetched once a run; a package's
-- newest release this client runs and the filters let through.
-- recent_releases(cb): cb({{key = "author/name", version, time}, ...}),
-- the newest first, once every Aitta answered or failed.
local recent, recent_waiting = nil, nil
function M.safe.recent_releases(cb)
	if type(cb) ~= "function" then
		error("recent_releases(cb: function)")
	end
	local function give(list)
		local out = {}
		for i, r in ipairs(list) do
			out[i] = {key = r.key, version = r.version, time = r.time}
		end
		cb(out)
	end
	if recent then
		return give(recent)
	end
	if recent_waiting then
		recent_waiting[#recent_waiting + 1] = give
		return
	end
	recent_waiting = {give}
	local e = effective()
	local newest, waiting = {}, 1
	local function done()
		waiting = waiting - 1
		if waiting > 0 then
			return
		end
		recent = {}
		for k, rel in pairs(newest) do
			recent[#recent + 1] = {key = k, version = tostring(rel.version):sub(1, 40),
				time = tonumber(rel.time) or 0}
		end
		table.sort(recent, function(a, b) return a.time > b.time end)
		log:info("aitta: " .. #recent .. " packages for the launcher")
		local w = recent_waiting
		recent_waiting = nil
		for _, f in ipairs(w) do
			f(recent)
		end
	end
	for _, a in ipairs(e.aittas) do
		if starport.accepted(a, true) then
			waiting = waiting + 1
			network.http_get(a .. "/api/v1/aitta/list", function(body)
				local v = body and network.parse_json(body)
				for _, rel in ipairs(type(v) == "table" and
						type(v.releases) == "table" and v.releases or {}) do
					local k = type(rel) == "table" and tostring(rel.author) ..
							"/" .. tostring(rel.name)
					if k and k:match("^[%w_]+/[%w_]+$") and #k <= 81 and
							(e.filters.unreviewed or rel.review == "reviewed") and
							(rel.serverless == true or not ON_WEB or
							in_page(rel)) and not cannot_run(rel) and
							(not newest[k] or newer_release(rel, newest[k])) then
						newest[k] = rel
					end
				end
				done()
			end, {description = "Aitta (app list)"})
		end
	end
	done()
end

function M.safe.open_aitta(on_discuss)
	aitta_page(nil, nil, type(on_discuss) == "function" and on_discuss or nil)
end

-- Whether Aitta's unreviewed releases are shown: the filters'
-- "unreviewed"; under the lock, only reviewed ones ([AITTA_REVIEW])
function M.safe.aitta_shown()
	return effective().filters.unreviewed == true
end

-- [KIT] stage 5 **Kit's packages** (builtin/kit/api.h), for its palette's
-- New tab: kit_packages(cb) gives cb({{key = "<fp>/<name>", author,
-- name, label, aitta, version, description, license_code, license_media,
-- dependencies, time, title, game}, ...}), each package's newest release
-- the filters let through, the newest first, once every Aitta in the
-- settings answered or failed. [AITTA_KEY_IDENTITY] A package is its key's
-- fingerprint and name; label is "author/name", with " @<host>" where two
-- listed share it. A dependency's {kit = "author/name"} is the one on the
-- depending package's Aitta. [KIT_SCENE_PACKAGES] kit_packages(cb,
-- "scene"): the scene packages instead, title and game ("<author>/<name>",
-- the template it is made for) theirs
-- simplified: a fetch each call, the last list of each kind kept for
-- kit_fetch
local kit_lists, kit_by_aittas = {kit = {}, scene = {}}, {kit = {}, scene = {}}
function M.safe.kit_packages(cb, kind)
	kind = kind or "kit"
	if type(cb) ~= "function" or not kit_lists[kind] then
		error("kit_packages(cb: function, kind: nil, \"kit\" or \"scene\")")
	end
	local e = effective()
	local newest, waiting = {}, 1
	local function done()
		waiting = waiting - 1
		if waiting > 0 then
			return
		end
		kit_lists[kind] = newest
		local kit_by_aitta = {}
		kit_by_aittas[kind] = kit_by_aitta
		local named = {}
		for k, r in pairs(newest) do
			local an = tostring(r.rel.author) .. "/" .. tostring(r.rel.name)
			kit_by_aitta[r.aitta] = kit_by_aitta[r.aitta] or {}
			kit_by_aitta[r.aitta][an] = k
			named[an] = (named[an] or 0) + 1
		end
		local out = {}
		for k, r in pairs(newest) do
			local an = tostring(r.rel.author) .. "/" .. tostring(r.rel.name)
			local deps = {}
			for _, d in ipairs(type(r.rel.manifest.dependencies) == "table" and
					r.rel.manifest.dependencies or {}) do
				if type(d) == "table" then
					deps[#deps + 1] = {kit = tostring(d.kit), version =
							tostring(d.version)}
				end
			end
			out[#out + 1] = {key = k, author = tostring(r.rel.author),
				name = tostring(r.rel.name), aitta = r.aitta,
				label = an .. (named[an] > 1 and " @" .. aitta_host(r.aitta) or ""),
				version = tostring(r.rel.version),
				description = tostring(r.rel.description or ""):sub(1, 300),
				license_code = tostring(r.rel.license_code or ""),
				license_media = tostring(r.rel.license_media or ""),
				dependencies = deps, time = tonumber(r.rel.time) or 0,
				title = tostring(r.rel.manifest.title or ""):sub(1, 40),
				game = tostring(r.rel.manifest.game or ""):sub(1, 81)}
		end
		table.sort(out, function(a, b) return a.time > b.time end)
		log:info("aitta: " .. #out .. (kind == "kit" and " Kit packages" or
				" scene packages"))
		cb(out)
	end
	for _, a in ipairs(e.aittas) do
		waiting = waiting + 1
		network.http_get(a .. "/api/v1/aitta/list", function(body)
			local v = body and network.parse_json(body)
			for _, rel in ipairs(type(v) == "table" and
					type(v.releases) == "table" and v.releases or {}) do
				local an = type(rel) == "table" and tostring(rel.author) ..
						"/" .. tostring(rel.name)
				local k = an and an:match("^[%w_]+/[%w_]+$") and #an <= 81 and
						package_id(rel)
				local api = k and tonumber(rel.engine_api) or 0
				if k and
						type(rel.manifest) == "table" and
						rel.manifest.kind == kind and rel.delisted ~= true and
						type(rel.sha256) == "string" and
						rel.sha256:match("^%x+$") and
						(e.filters.unreviewed or rel.review == "reviewed") and
						api >= __buildat_aitta_dev("engine_api_min") and
						api <= __buildat_aitta_dev("engine_api") and
						(not newest[k] or newer_release(rel, newest[k].rel)) then
					newest[k] = {rel = rel, aitta = a}
				end
			end
			done()
		end, {description = "Aitta (Kit packages)"})
	end
	done()
end

-- kit_fetch(key, cb): the package of the last kit_packages() list and the
-- newest listed release of each dependency it needs (at its version or
-- newer; on the depending package's Aitta), each's signature and archive:
-- cb({{key, aitta, version, data =
-- <.sig> .. "\0" .. <.zip>}, ...}), the dependencies first, which is what
-- Kit's "kit:package" takes; or cb(nil, why). The server checks each
-- signature and archive again. [KIT_SCENE_PACKAGES] kit_fetch(key, cb,
-- "scene"): a scene package of the last kit_packages(cb, "scene") list
-- (none has dependencies), for Kit's "kit:scene"
function M.safe.kit_fetch(key, cb, kind)
	kind = kind or "kit"
	if type(key) ~= "string" or type(cb) ~= "function" or not kit_lists[kind] then
		error("kit_fetch(key: string, cb: function, kind: nil, \"kit\" or \"scene\")")
	end
	local kit_list, kit_by_aitta = kit_lists[kind], kit_by_aittas[kind]
	local order, seen = {}, {}
	local function want(k, min, on)
		if on then
			local named = k
			k = (kit_by_aitta[on] or {})[named]
			if not k then
				return named .. " is not on " .. on
			end
		end
		local r = kit_list[k]
		if not r then
			return k .. " is on no Aitta in the settings"
		end
		local c = min and starport.semver_cmp(r.rel.version, min)
		if c and c < 0 then
			return k .. " " .. tostring(min) .. " or newer is on no Aitta"
		end
		if seen[k] then
			return
		end
		seen[k] = true
		if #order >= 16 then
			return "more than 16 packages to fetch"
		end
		for _, d in ipairs(type(r.rel.manifest.dependencies) == "table" and
				r.rel.manifest.dependencies or {}) do
			local why = type(d) == "table" and want(tostring(d.kit),
					tostring(d.version), r.aitta)
			if why then
				return why
			end
		end
		order[#order + 1] = k
	end
	local why = want(key)
	if why then
		return cb(nil, why)
	end
	local out, i = {}, 0
	local function next_one()
		i = i + 1
		local k = order[i]
		if not k then
			return cb(out)
		end
		local r = kit_list[k]
		local base = r.aitta .. "/api/v1/aitta/archive/" .. r.rel.sha256
		local o = {description = "Aitta (a Kit package)"}
		network.http_get(base .. ".sig", function(sig, e1)
			if not sig or not sig:match("^%s*{") then
				return cb(nil, k .. ": " .. tostring(sig and "the Aitta refused it" or e1))
			end
			network.http_get(base .. ".zip", function(zip, e2)
				if not zip or zip:sub(1, 2) ~= "PK" then
					return cb(nil, k .. ": " .. tostring(zip and "the Aitta refused it" or e2))
				end
				out[#out + 1] = {key = k, aitta = r.aitta,
					version = tostring(r.rel.version), data = sig .. "\0" .. zip}
				next_one()
			end, o)
		end, o)
	end
	next_one()
end

-- kit_favourites(): the names a user starred in Kit's palette, sorted;
-- kit_favourite(name, on) stars one or takes the star off. In
-- <user>/kit_favourites.json
-- simplified: this client's; not carried between devices
local FAVOURITES = __buildat_get_path("user") .. "/kit_favourites.json"
local function read_favourites()
	local f = io.open(FAVOURITES, "rb")
	local v = f and network.parse_json(f:read("*a"))
	if f then
		f:close()
	end
	return type(v) == "table" and v or {}
end
function M.safe.kit_favourites()
	local out = {}
	for _, n in ipairs(read_favourites()) do
		if type(n) == "string" then
			out[#out + 1] = n
		end
	end
	table.sort(out)
	return out
end
function M.safe.kit_favourite(name, on)
	if type(name) ~= "string" or not name:match("^%[?[%w_]+/[%w_]+%]?$") then
		error("kit_favourite(name: \"<author>/<name>\", on: boolean)")
	end
	local list, have = {}, false
	for _, n in ipairs(M.safe.kit_favourites()) do
		if n == name then
			have = true
		end
		if n ~= name or on then
			list[#list + 1] = n
		end
	end
	if on and not have then
		list[#list + 1] = name
	end
	if #list > 200 then
		error("kit_favourite: 200 at most")
	end
	buildat.write_file_atomic(FAVOURITES, assert(network.write_json(list)))
end

-- [AITTA_PUBLISH_UI]: the publish screen
dofile(__buildat_extension_path("aitta") .. "/publish.lua")({M = M,
	starport = starport, network = network, magic = magic, uistack = uistack,
	open_window = open_window, add_text = add_text, add_label = add_label,
	add_row = add_row, add_button = add_button, add_edit = add_edit,
	add_dropdown = add_dropdown, effective = effective, WARN = WARN,
	DIM = DIM})
-- The verb itself in this file, the extension's surface, which is what
-- the sandbox scan holds an extension's verbs to; publish.lua's is what
-- it calls
local open_publish = M.safe.open_publish
function M.safe.open_publish() open_publish() end
-- [KIT] stage 5 kit_publish{name, author, files = {path = text}, hex =
-- {path = hex}, dependencies = {{kit, version}}}: Kit's export of a
-- builder's prefabs and voxel types as a Kit package in
-- <user>/dev_apps/<name>, once the user says yes, and the publish screen
-- opened on it (publish.lua's publish_kit checks the paths). Native only.
-- [KIT_SCENE_PACKAGES] kind = "scene", title, game: a scene package
local publish_kit = M.publish_kit
function M.safe.kit_publish(t)
	if type(t) ~= "table" then
		error("kit_publish({name, author, files, hex, dependencies})")
	end
	publish_kit(t)
end
M.open_publish = M.safe.open_publish
M.open_aitta = M.safe.open_aitta
M.aitta_shown = M.safe.aitta_shown
M.recent_releases = M.safe.recent_releases
return M
-- vim: set noet ts=4 sw=4:
