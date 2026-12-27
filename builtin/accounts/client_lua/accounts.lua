-- Buildat: builtin/accounts/client_lua/accounts.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- The join, and the account calls a game's pages make ([VANILLA_PUBLIC] 2;
-- the server's side is builtin/accounts). A game loads this, sets the hooks
-- it wants, and calls start():
--
--   local ok, err, accounts = buildat.run_script_file("accounts/accounts.lua")
--   accounts.on_joined = function(name) ... end
--   accounts.start({title = "Floor planner", env = "BUILDAT_FP"})
--
-- Hooks, each optional:
--   on_joined(name)        in; what the game shows next is its own
--   on_users()             accounts.users.level changed (staff's)
--   on_admin_result(text)  what an admin request did
--   on_passwd(text)        "" when the password was changed, else why not
--   on_kicked(text)        before the server drops the connection
--   notice(text)           a line the game shows; the log's by default
-- A scripted client joins by the environment: <env>_NAME, <env>_PASSWORD,
-- <env>_CODE and <env>_TOTP, or by a Starport ID's token in <env>_STARPORT;
-- <env>_CREATE=1 makes the account (else an unknown name is refused).
-- (env is "BUILDAT_JOIN" by default). start{local_login = true}: the
-- launcher's own user (hello.local) is logged in without the dialog.
local log = buildat.Logger("accounts")
local magic = require("buildat/extension/urho3d")
local cereal = require("buildat/extension/cereal")
local ui_utils = require("buildat/extension/ui_utils")
local rgb = (ui_utils.safe or ui_utils).rgb

local M = {
	hello = {},
	logged_in = false,
	name = nil,
	-- {level = this client's trust level}, once the server has said it is
	-- staff's
	users = nil,
}

local TEXT = {"object", {"text", "string"}}
-- [ACCOUNT_CREATE]: a leading version byte, then "create" at the end; add
-- version-gated fields rather than breaking the format again. Version 2:
-- "carry" ([FLEET_SUB_CARRY])
local LOGIN = {"object", {"version", "byte"}, {"name", "string"},
		{"password", "string"}, {"code", "string"}, {"token", "string"},
		{"keep", "byte"}, {"totp", "string"}, {"starport", "string"},
		{"create", "byte"}, {"carry", "byte"}}
local TOTP_REQ = {"object", {"cmd", "string"}, {"code", "string"}}
local TOTP_RESULT = {"object", {"error", "string"}, {"secret", "string"},
		{"uri", "string"}, {"on", "byte"}}
local LOGIN_RESULT = {"object", {"r", {"object", {"error", "string"},
		{"token", "string"}}}, {"name", "string"}}
local HELLO = {"object", {"local", "byte"}, {"setup", "byte"},
		{"open_registration", "byte"}, {"starport", "byte"},
		{"announce", "byte"}, {"version", "string"},
		-- [HC_GUEST_PLAY] the app lets a guest in
		{"guests", "byte"},
		-- [KIT_AGENTS] the server has Kit's MCP endpoint
		{"agents", "byte"}}
local ADMIN = {"object", {"cmd", "string"}, {"name", "string"},
		{"arg", "string"}, {"on", "byte"}}
local USERS = {"object",
	{"users", {"array", {"object", {"name", "string"},
			{"privs", {"array", "string"}}, {"here", "byte"},
			{"id_only", "byte"}, {"level", "int32_t"},
			-- [FP_ABUSE] 5: what the apps keep for it
			{"storage", "string"}}}},
	-- Invite and AccessSettings are the stored records ([COMPAT_BREAK_07])
	{"invites", {"array", {"object", {"code", "string"},
			{"invite", {"record", 1, 0, {"object",
			{"privs", {"array", "string"}}, {"by", "string"}}}}}}},
	{"access", {"record", 1, 0, {"object", {"open_registration", "byte"}}}},
	{"bans", {"array", {"object", {"name", "string"}, {"address", "string"}}}},
	-- [STARPORT] 10g: Starport IDs off, anyone or approved; those waiting
	{"starport_ids", "string"},
	{"approvals", {"array", "string"}},
	-- [TRUST_LADDER] The viewer's level
	{"level", "int32_t"},
	-- [FP_ABUSE] 3: the storage budget in MB, and what all apps keep
	{"budget_mb", "int32_t"},
	{"storage", "string"},
	-- [KIT_AGENTS] the admin's switch
	{"agents", "byte"},
	-- [KIT_AGENT_NEXT_1] the admin's switch: the server's camera
	{"camera", "byte"},
}

-- [TRUST_LADDER] The trust levels' names, as builtin/accounts/api.h's
-- level_name() says them; changed together. An app's pages say them by
-- M.level_name.
local LEVEL_NAMES = {{40, "Host"}, {30, "Steward"}, {20, "Keeper"},
		{10, "Resident"}, {0, "Guest"}}
function M.level_name(lv)
	for _, x in ipairs(LEVEL_NAMES) do
		if lv >= x[1] then
			return x[2]
		end
	end
	return LEVEL_NAMES[#LEVEL_NAMES][2]
end

-- **What this file calls itself, and M's callers do not get**
-- ([ACCOUNTS_STEP_1]): M is every script's of the server's that runs this
-- file, and what acts with the account's rights asks its user on a page of
-- this file's first. M's own of the same name refuse.
-- own.users: what the server said last of its accounts, invites, bans and
-- registration (an admin's); own.message: of the last admin request;
-- own.links: the Starports this account has IDs linked from
local own = {links = {}}
-- A field of a page that asks for a password: the password's, or with
-- `beside` one next to it, or one that shows a token or a key
-- (client/sandbox.lua's login_field; a client of
-- before it has none)
function own.edit(parent, beside)
	local e = buildat.login_field and buildat.login_field(parent, beside) or
			parent:CreateChild("LineEdit")
	e:SetStyleAuto()
	e.minHeight = 26
	e.textSelectable = true
	if not beside then
		e.echoCharacter = string.byte("*")
	end
	return e
end
local function refused(what)
	return function()
		log:warning("accounts." .. what .. "() is the login page's own")
		return false
	end
end
M.admin, M.passwd = refused("admin"), refused("passwd")

-- An app's JSON requests: "<p>:req" {cmd, id, ...} out, "<p>:res" {id, ok,
-- result or error} back. Returns req(cmd, args, on, on_error): on(result)
-- on success; a failure goes to on_error(why) when given, else fail(why).
-- log: each answer logged as "<p>: ...", for a check to read
function own.requester(p, fail, log_them)
	local write_json = require("buildat/extension/network").write_json
	local next_id, waiting = 1, {}
	buildat.sub_packet(p .. ":res", function(data)
		local res = buildat.parse_json(data)
		if type(res) ~= "table" then
			return
		end
		if log_them then
			log:info(p .. ": " .. data)
		end
		local on = waiting[res.id]
		waiting[res.id] = nil
		if not res.ok then
			return (on and on[2] or fail)(tostring(res.error))
		end
		if on then
			on[1](res.result)
		end
	end)
	return function(cmd, args, on, on_error)
		local q = args or {}
		q.cmd, q.id = cmd, next_id
		waiting[next_id] = {on or function() end, on_error}
		next_id = next_id + 1
		buildat.send_packet(p .. ":req", write_json(q))
	end
end
function M.requester(p, fail, log_them)
	local module = type(p) == "string" and p:match("^[^:]*") or "accounts"
	if module == "accounts" or module == "starport" then
		return refused("requester")
	end
	return own.requester(p, fail, log_them)
end

local opts = {}
local window = nil
-- The account page open, for the packets that redraw it; see M.users_page
local page_kind, page_back, users_page, passwd_page = nil, nil, nil, nil
local account_page
local ban_page
-- The Server window ([SERVER_ADMIN_PAGE]), below; its state and the
-- functions the pages above it call
local sw = {}
local web = buildat.get_env("BUILDAT_PAGE_HTTPS") ~= nil
local draw_sidebar, server_element, server_close, sidebar_need, server_entries
local server_head
local health_page, health_capture, updates_page, stats_page
-- The Starport panel open, sp_panel(): "starports", "listing" or "ids"
local starport_page, sp_panel
-- [ACCOUNT_BUTTON]: the corner button, whether an app turned it off, and the
-- shower (forward-declared: the login handler above its definition calls it)
local account_button, account_button_off = nil, false
local show_account_button

local function notice(text)
	if M.notice then
		M.notice(text)
	else
		log:info(text)
	end
end

-- text on the clipboard, said once it is there (a web page's browser may
-- refuse: the page then has a button of its own for it)
function own.copy(text, said)
	if buildat.page_clipboard then
		(ui_utils.safe or ui_utils).copy(text, function(ok)
			if ok then
				notice(said)
			end
		end)
	else
		magic.ui:SetClipboardText(text)
		notice(said)
	end
end
M.copy = own.copy

-- **Keep me logged in** ([ACC_KEEP]): the token a login asked to be kept
-- got, in the client's storage for this server, which the next hello logs
-- in with and asks nothing
local token_tried = false

-- The last login sent, for the TOTP code it may turn out to need
local last_login = nil
-- [HC_GUEST_PLAY] The join asked was a guest's: nothing of it kept
local guest_join = false
local function join_as_guest()
	guest_join = true
	last_login = nil
	log:info("accounts: joining as a guest")
	buildat.send_packet("accounts:guest", "")
end

-- **The invite link** ([KIT_INVITE_LINK]; invite_link.h): the secret the
-- server's address was given with, or ""; whoever has it is asked for a
-- name and nothing else. The name and the token of a join by one are kept
-- in the client's storage for this server, which brings them back as the
-- same guest. inv.asked: the name of a join by it under way; inv.name:
-- the one typed last
-- [TAB_HOST] inv.tab: by a link to a game in somebody's browser, which has
-- no accounts; the page has asked the name (BUILDAT_TAB_NAME)
local inv = {secret = buildat.server_invite and buildat.server_invite() or "",
		tab = (buildat.server_address() or ""):match("^tab:") ~= nil}
function inv.kept()
	local token = buildat.storage_read("guest_token") or ""
	return token ~= "" and (buildat.storage_read("guest_name") or "") or nil
end
function inv.join(name)
	inv.asked, inv.name = name, name
	last_login = nil
	log:info("accounts: joining as the guest " .. name)
	buildat.send_packet("accounts:invited", require(
			"buildat/extension/network").write_json({secret = inv.secret,
			name = name, token = inv.kept() == name and
			buildat.storage_read("guest_token") or ""}))
end

-- The ID token of a login that links it to the account ([ID_CLAIM_ACCOUNT]:
-- a name and a token both), or nil
local function claim_token()
	local l = last_login
	return l and (l[1] or "") ~= "" and (l[6] or "") ~= "" and l[6] or nil
end

-- What a field is for, for a browser's password manager: the web client
-- gives it to the page's input as its autocomplete ([LOGIN_UNLOADED])
local function purpose(e, what)
	e:SetVar("autocomplete", what)
end

-- **A login waiting on its TOTP code** ([LOGIN_UNLOADED]): the server's
-- token for it is kept in the client's storage at once, so a page the
-- browser unloaded while its user was in the authenticator app comes back
-- to the code page; the password is never kept
local function totp_wait()
	return buildat.storage_read("totp_wait") or ""
end

-- [ID_AUTO_JOIN]: the next join here asks, not the Starport ID
local function forget_id_here()
	local ok, starport = pcall(require, "buildat/extension/starport")
	if ok and starport.forget_id_here then
		starport.forget_id_here()
	end
end

-- `carry`: the answer to the server's move question, 1 yes, 2 no
local function send_login(name, password, code, token, keep, totp, starport,
		create, carry)
	last_login = {name, password, code, token, keep, starport, create}
	buildat.send_packet("accounts:login", cereal.binary_output(
			{version = 2, name = name, password = password, code = code or "",
			token = token or "", keep = keep and 1 or 0, totp = totp or "",
			starport = starport or "", create = create and 1 or 0,
			carry = carry or 0}, LOGIN))
end
-- An app's own login form's
function M.send_login(name, password)
	send_login(name, password)
end

-- simplified: never emptied (the sandbox has no weak tables); a handle
-- or two per page opened
local page_windows = {}

-- A window of the join: `width` wide, or the screen's width less a margin
-- on a narrow one ([FP_TOUCH] 2), and its texts wrap to it. `top`: at the
-- screen's top, its full width less the margin ([CHAT_FIELD_TOUCH])
local function page_window(width, top)
	local w = magic.ui.root:CreateChild("Window")
	-- Its own style, for a game whose root has none (vanilla's world); what
	-- is in it finds the style through it
	w.defaultStyle = magic.cache:GetResource("XMLFile",
			"ui_utils/res/style.xml")
	w:SetStyleAuto()
	-- Over a game's HUD, such as the Luanti hotbar (priority 10)
	w.priority = 100
	w:SetLayout(magic.LM_VERTICAL, 8, magic.IntRect(16, 16, 16, 16))
	w:SetAlignment(magic.HA_CENTER, top and magic.VA_TOP or magic.VA_CENTER)
	if top then
		w:SetPosition(0, 8)
		width = magic.ui.root.width
	end
	w:SetFixedWidth(math.min(width, magic.ui.root.width - 16))
	-- By the keyboard, every page of it ([MENU_KEYS])
	ui_utils.keyboard_page(w)
	page_windows[w] = true
	return w
end
M.page_window = page_window

local function page_text(w, t, color)
	local l = w:CreateChild("Text")
	l:SetStyleAuto()
	l:SetWordwrap(true)
	if page_windows[w] then
		l:SetFixedWidth(w.width - 32)
	end
	l:SetText(t)
	if color then
		l:SetColor(color)
	end
	return l
end
M.page_text = page_text

function M.close()
	if window then
		window:Remove()
		window = nil
	end
end

-- simplified: the join dialog is rebuilt on every error rather than
-- updated
-- **The TOTP code** ([STARPORT] 10a): asked after the password was right,
-- and sent with the same login again
local function show_totp(error_text)
	M.close()
	local w = page_window(380)
	window = w
	page_text(w, "Code from your authenticator app")
	local e = w:CreateChild("LineEdit")
	e:SetStyleAuto()
	e.minHeight = 26
	e.textSelectable = true
	purpose(e, "one-time-code")
	if error_text and error_text ~= "" then
		page_text(w, error_text, magic.Color(rgb("error")))
	end
	local function go()
		if totp_wait() ~= "" then
			return send_login(M.name or "", "", "", totp_wait(),
					buildat.storage_read("keep") == "1", e:GetText(),
					claim_token())
		end
		local l = last_login
		send_login(l[1], l[2], l[3], l[4], l[5], e:GetText(), l[6], l[7])
	end
	magic.SubscribeToEvent(e, "TextFinished", go)
	local b = w:CreateChild("Button")
	b:SetStyle("PrimaryButton")
	b.minHeight = 30
	local bt = b:CreateChild("Text")
	bt:SetStyleAuto()
	bt:SetText("Join")
	bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	magic.SubscribeToEvent(b, "Released", go)
	e:SetFocus(true)
end

local show_create -- [ACCOUNT_CREATE]: defined after show_login
local show_login

-- **The server moved** ([FLEET_SUB_CARRY]): it changed fleets on the
-- Starport, and the ID had an account here by its identity of before;
-- asked once, and the login sent again with the answer
local function show_moved(from, to, name)
	M.close()
	local w = page_window(380)
	window = w
	page_text(w, "This server moved from " .. from .. " to " .. to ..
			". Keep your account " .. name .. " there?")
	local l = last_login
	local r = w:CreateChild("UIElement")
	r:SetLayout(magic.LM_HORIZONTAL, 8, magic.IntRect(0, 0, 0, 0))
	for i, t in ipairs({"Keep it", "New account"}) do
		local b = r:CreateChild("Button")
		if i == 1 then
			b:SetStyle("PrimaryButton")
		else
			b:SetStyleAuto()
		end
		b.minHeight = 30
		b:SetFocusMode(magic.FM_FOCUSABLE)
		local bt = b:CreateChild("Text")
		bt:SetStyleAuto()
		bt:SetText(t)
		bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		magic.SubscribeToEvent(b, "Released", function()
			send_login(l[1], l[2], l[3], l[4], l[5], "", l[6], l[7], i)
		end)
	end
end

-- **The account is here on another client already** ([ACC_ALREADY_HERE]):
-- the login was proved, and the server waits for one of three. Kick: the
-- other clients go and this one is the account's; guest: a guest<n> here
-- (testing multiplayer); Leave: back at the login form, with no automatic
-- sign-in, for another name
local function show_here(name)
	M.close()
	local w = page_window(380)
	window = w
	page_text(w, name .. " is already logged in on another client.")
	local choices = {
		{"Kick out the other clients", function()
			buildat.send_packet("accounts:here", "kick")
			M.close()
			window = page_window(380)
			page_text(window, "Waiting for the other clients to leave...")
		end},
		{"Log in as a guest", function()
			guest_join = true
			last_login = nil
			buildat.send_packet("accounts:here", "guest")
		end},
		{"Leave", function()
			buildat.send_packet("accounts:here", "leave")
			show_login(nil)
		end},
	}
	-- None the default: Return, pressed on into this from the form, is
	-- Leave's, never a kick
	local last
	for _, c in ipairs(choices) do
		local b = w:CreateChild("Button")
		b:SetStyleAuto()
		b.minHeight = 30
		b:SetFocusMode(magic.FM_FOCUSABLE)
		local bt = b:CreateChild("Text")
		bt:SetStyleAuto()
		bt:SetText(c[1])
		bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		magic.SubscribeToEvent(b, "Released", function()
			log:info("accounts: chose " .. c[1])
			c[2]()
		end)
		last = b
	end
	last:SetFocus(true)
	-- What a check waits for before it clicks
	log:info("accounts: " .. name .. " is here already: choose")
end

-- **"That's my account"** ([ID_CLAIM_ACCOUNT]): a Starport ID whose name
-- here is an account of this server's links to it by one login with the
-- account's password; `token` is the refused login's ID token, sent with
-- the password (and the code the server asks after)
-- simplified: the name is a label, not a field, so a password manager on
-- the web gets no name with the password
local function show_claim(name, token, error_text)
	M.close()
	local w = page_window(380)
	window = w
	page_text(w, "Log in to " .. name .. " to link your Starport ID")
	page_text(w, "Password")
	local e = own.edit(w)
	e.textCopyable = false
	purpose(e, "current-password")
	if error_text and error_text ~= "" then
		page_text(w, error_text, magic.Color(rgb("error")))
	end
	local function go()
		M.name = name
		send_login(name, e:GetText(), "", nil,
				buildat.storage_read("keep") == "1", "", token)
	end
	magic.SubscribeToEvent(e, "TextFinished", go)
	local r = w:CreateChild("UIElement")
	r:SetLayout(magic.LM_HORIZONTAL, 8, magic.IntRect(0, 0, 0, 0))
	for _, b in ipairs({{"Join", go}, {"Back", function() show_login(nil) end}}) do
		local bb = r:CreateChild("Button")
		if b[1] == "Join" then
			bb:SetStyle("PrimaryButton")
		else
			bb:SetStyleAuto()
		end
		bb.minHeight = 30
		bb:SetFocusMode(magic.FM_FOCUSABLE)
		local bt = bb:CreateChild("Text")
		bt:SetStyleAuto()
		bt:SetText(b[1])
		bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		magic.SubscribeToEvent(bb, "Released", b[2])
	end
	e:SetFocus(true)
end

-- The page of a client that has the invite link's secret: a name and Join.
-- No word of encryption: it asks for no secret of the player's
function inv.show(error_text)
	M.close()
	local w = page_window(380)
	window = w
	page_text(w, "You are invited to " .. (opts.title or "a game") ..
			". Your name in it:")
	local e = w:CreateChild("LineEdit")
	e:SetStyleAuto()
	e.minHeight = 32
	e.maxLength = 20
	e:SetName("guest name")
	purpose(e, "nickname")
	e:SetText(inv.name or "")
	if error_text and error_text ~= "" then
		page_text(w, error_text, magic.Color(rgb("error")))
	end
	local function go()
		-- (a name has no spaces here; accents are the server's to refuse)
		local name = e:GetText():gsub("^%s+", ""):gsub("%s+$", "")
				:gsub("%s+", "_")
		if name ~= "" then
			inv.join(name)
		end
	end
	magic.SubscribeToEvent(e, "TextFinished", go)
	for _, b in ipairs({{"Join", go}, not inv.tab and
			{"Log in with an account instead", function()
		inv.secret = ""
		show_login(nil)
	end} or nil}) do
		local bb = w:CreateChild("Button")
		bb:SetStyleAuto()
		bb.minHeight = b[1] == "Join" and 40 or 30
		bb:SetFocusMode(magic.FM_FOCUSABLE)
		local t = bb:CreateChild("Text")
		t:SetStyleAuto()
		t:SetText(b[1])
		t:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		magic.SubscribeToEvent(bb, "Released", b[2])
	end
	e:SetFocus(true)
	log:info("accounts: the invited guest's name asked")
end

show_login = function(error_text)
	if inv.secret ~= "" then
		return inv.show(error_text)
	end
	M.close()
	local is_local = M.hello["local"] == 1
	local w = page_window(380)
	window = w
	local function label(text)
		return page_text(w, text)
	end
	local function field(text, secret)
		local e = own.edit(w, not secret)
		e.textCopyable = not secret
		e:SetText(text)
		return e
	end
	-- The game, and what it runs on: "Floor planner | Buildat 0.5.8-bafe9fd8"
	-- (user, 2026-09-30)
	local version, hash = buildat.version()
	label((opts.title or "Join") .. " v." .. tostring(version) ..
			(hash and hash ~= "" and ("-" .. hash) or ""))
	-- Declared here for the Starport ID's button, made before them
	local password, code, keep, sb = nil, nil, nil, nil
	-- [KEEP_ON_TOP] Kept logged in or not, chosen first: it is for
	-- either way in below
	if not is_local then
		keep = {on = buildat.storage_read("keep") == "1"}
		local kb = w:CreateChild("Button")
		kb:SetStyleAuto()
		kb.minHeight = 30
		local kt = kb:CreateChild("Text")
		kt:SetStyleAuto()
		kt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		local function draw_keep()
			kt:SetText((keep.on and "[x] " or "[ ] ") .. "Keep me logged in")
		end
		-- **By the keyboard too** (user, 2026-10-01): Tab reaches it after
		-- the fields, and a focused button is pressed by Space or Enter
		kb:SetFocusMode(magic.FM_FOCUSABLE)
		draw_keep()
		-- Written at once: the Starport ID's way in keeps it too
		magic.SubscribeToEvent(kb, "Released", function()
			keep.on = not keep.on
			buildat.storage_write("keep", keep.on and "1" or "0")
			draw_keep()
		end)
	end
	-- [STARPORT] 10c: a Starport ID in place of an account here; the
	-- token comes from the client's own Starport extension, which asks
	-- the Starport, so the password never comes here
	if M.hello.starport == 1 and not is_local then
		sb = w:CreateChild("Button")
		sb:SetStyleAuto()
		sb.minHeight = 30
		sb:SetFocusMode(magic.FM_FOCUSABLE)
		local st = sb:CreateChild("Text")
		st:SetStyleAuto()
		st:SetText("Sign in with your Starport ID")
		st:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		magic.SubscribeToEvent(sb, "Released", function()
			local ok, starport = pcall(require, "buildat/extension/starport")
			if not ok or not starport.id_token_here then
				-- The require's own error says why ([WEB_ID_NO_EXT]: a
				-- parse error on the web's Lua 5.1 read as "none")
				return show_login("This client's Starport extension did " ..
						"not load" .. (ok and "" or ": " .. tostring(starport)))
			end
			starport.id_token_here(function(token, why)
				if not token then
					return show_login(why ~= "cancelled" and why or nil)
				end
				-- With the setup code, the first admin is an ID (10g); and
				-- kept logged in as a local login is
				send_login("", "", "", nil, keep and keep.on, "", token)
			end)
		end)
		label("or with an account on this server:")
	end
	label("Name")
	-- The name used last on this server, kept on the client; else the one
	-- the user gave the client for every game, unless that is the client's
	-- own default, which is nobody's name (user, the sixth round)
	local default = buildat.get_preference("default_username")
	local name = field(buildat.storage_read("name") or
			(default ~= "User" and default) or "", false)
	purpose(name, "username")
	-- Kept as it is typed: a page unloaded meanwhile comes back with it
	magic.SubscribeToEvent(name, "TextChanged", function()
		buildat.storage_write("name", name:GetText())
	end)
	if is_local then
		-- The saves are on this machine: no password to ask
		label("On this computer: no password needed")
	else
		-- [ACCOUNT_CREATE]: the login window logs in only; making an account
		-- is its own window (show_create), with the setup/invite code and a
		-- password typed twice
		label("Password")
		password = field("", true)
		purpose(password, "current-password")
		if not buildat.connection_encrypted() then
			local warn = label("The password is sent unencrypted: use a " ..
					"trusted network")
			warn:SetColor(magic.Color(rgb("warn")))
		end
	end
	if error_text then
		local e = label(error_text)
		e:SetColor(magic.Color(rgb("error")))
	end
	local button = w:CreateChild("Button")
	button:SetStyle("PrimaryButton")
	button.minHeight = 30
	local bt = button:CreateChild("Text")
	bt:SetStyleAuto()
	bt:SetText("Join")
	bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	local function join()
		local n = name:GetText()
		buildat.storage_write("name", n)
		buildat.storage_write("keep", keep and keep.on and "1" or "0")
		M.name = n
		send_login(n, password and password:GetText() or "",
				code and code:GetText() or "", nil, keep and keep.on)
	end
	-- and Join after it
	button:SetFocusMode(magic.FM_FOCUSABLE)
	magic.SubscribeToEvent(button, "Released", function() join() end)
	magic.SubscribeToEvent(name, "TextFinished", function()
		if password then
			password:SetFocus(true)
		else
			join()
		end
	end)
	if password then
		magic.SubscribeToEvent(password, "TextFinished", function()
			if code then
				code:SetFocus(true)
			else
				join()
			end
		end)
	end
	if code then
		magic.SubscribeToEvent(code, "TextFinished", function() join() end)
	end
	-- [HC_GUEST_PLAY] Where the app lets guests in: one press, nothing
	-- typed, nothing kept
	if not is_local and M.hello and M.hello.guests == 1 then
		local gb = w:CreateChild("Button")
		gb:SetStyleAuto()
		gb.minHeight = 30
		gb:SetFocusMode(magic.FM_FOCUSABLE)
		local gt = gb:CreateChild("Text")
		gt:SetStyleAuto()
		gt:SetText("Play as a guest")
		gt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		magic.SubscribeToEvent(gb, "Released", function() join_as_guest() end)
	end
	-- [ACCOUNT_CREATE]: making an account is its own window
	if not is_local then
		local cb = w:CreateChild("Button")
		cb:SetStyleAuto()
		cb.minHeight = 30
		cb:SetFocusMode(magic.FM_FOCUSABLE)
		local ct = cb:CreateChild("Text")
		ct:SetStyleAuto()
		ct:SetText("Create a new account")
		ct:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		magic.SubscribeToEvent(cb, "Released", function() show_create(nil) end)
	end
	-- Signed in to a Starport already: its button, so Return signs in
	-- ([STARPORT_LOGIN_FOCUS]); else the name, to type into
	local ok, starport = pcall(require, "buildat/extension/starport")
	if sb and ok and type(starport) == "table" and starport.has_id and
			starport.has_id() then
		sb:SetFocus(true)
	else
		name:SetFocus(true)
	end
	-- What a check waits for before it types
	log:info("accounts: the login page shown")
end

-- [ACCOUNT_CREATE]: the account-making window -- name, the password twice,
-- and the setup or invite code; the server makes the account only on create=1
function show_create(error_text)
	M.close()
	local w = page_window(380)
	window = w
	local function label(text)
		return page_text(w, text)
	end
	local function field(text, secret)
		local e = own.edit(w, not secret)
		e.textCopyable = not secret
		e:SetText(text)
		return e
	end
	label("Create a new account")
	label("Name")
	local name = field(buildat.storage_read("name") or "", false)
	label("Password (at least 6 characters)")
	local password = field("", true)
	label("Password again")
	local password2 = field("", true)
	purpose(name, "username")
	purpose(password, "new-password")
	purpose(password2, "new-password")
	-- The server's first admin claims it with the code in the server's log;
	-- while registration is closed a new account needs an invite
	local code = nil
	if M.hello.setup == 1 then
		label("Setup code (see the server's log)")
		code = field("", false)
	elseif M.hello.open_registration ~= 1 then
		label("Invite code (from an admin)")
		code = field("", false)
	end
	if not buildat.connection_encrypted() then
		local warn = label("The password is sent unencrypted: use a trusted "..
				"network")
		warn:SetColor(magic.Color(rgb("warn")))
	end
	if error_text then
		local e = label(error_text)
		e:SetColor(magic.Color(rgb("error")))
	end
	local function create()
		local n = name:GetText()
		local pw = password:GetText()
		if pw ~= password2:GetText() then
			return show_create("The passwords do not match")
		end
		buildat.storage_write("name", n)
		M.name = n
		-- create=1: the server makes the account; a plain login would refuse
		-- an unknown name
		send_login(n, pw, code and code:GetText() or "", nil, nil, "", "", true)
	end
	-- Enter: the next field, and in the last one the account
	local fields = {name, password, password2, code}
	for i, e in ipairs(fields) do
		magic.SubscribeToEvent(e, "TextFinished", function()
			if fields[i + 1] then
				fields[i + 1]:SetFocus(true)
			else
				create()
			end
		end)
	end
	local button = w:CreateChild("Button")
	button:SetStyle("PrimaryButton")
	button.minHeight = 30
	button:SetFocusMode(magic.FM_FOCUSABLE)
	local bt = button:CreateChild("Text")
	bt:SetStyleAuto()
	bt:SetText("Create account")
	bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	magic.SubscribeToEvent(button, "Released", function() create() end)
	local back = w:CreateChild("Button")
	back:SetStyleAuto()
	back.minHeight = 30
	back:SetFocusMode(magic.FM_FOCUSABLE)
	local backt = back:CreateChild("Text")
	backt:SetStyleAuto()
	backt:SetText("Back to login")
	backt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	magic.SubscribeToEvent(back, "Released", function() show_login(nil) end)
	name:SetFocus(true)
end

-- [WEB_ID_TRUST]: the Starports this server is listed on, for a web
-- client's sign-in window (the extension takes them on the web only)
buildat.sub_packet("starport:where", function(data)
	-- The web checks wait for this line
	log:info("starport:where: " .. #data .. " bytes")
	local ok, starport = pcall(require, "buildat/extension/starport")
	if ok and starport.set_web_starports then
		starport.set_web_starports(buildat.parse_json(data))
	end
end)

-- **The join's own** ([WEB_JOIN_054]): the hello and the login's result
-- are subscribed by start(), not here. A game loads a second instance for
-- its menus and marks it logged in; a packet goes to whichever subscribed
-- last, and when the server ran the game's script after the join's, that
-- instance took the hello and drew no login page
local hello_asked, hello_redraw = false, nil
local function on_hello(data)
	M.hello = cereal.binary_input(data, HELLO)
	if draw_sidebar then
		draw_sidebar()
	end
	if hello_redraw then
		local redraw = hello_redraw
		hello_redraw = nil
		pcall(redraw)
	end
	log:info("hello: Starport IDs " ..
			(M.hello.starport == 1 and "taken" or "not taken"))
	if M.hello.starport == 1 then
		buildat.send_packet("starport:where_get", "")
	end
	-- Said again when an admin changes who may register: a user who has
	-- joined already has nothing to do with it
	if M.logged_in then
		log:info("hello: logged in already")
		return
	end
	-- A scripted or second client can skip the dialog
	local env = opts.env or "BUILDAT_JOIN"
	local auto_name = buildat.get_env(env .. "_NAME")
	-- A Starport ID's token, as a check gets one from the Starport's API
	local auto_starport = buildat.get_env(env .. "_STARPORT")
	-- With a name and a password too, "That's my account"'s login
	if auto_starport and auto_starport ~= "" and not M.auto_tried then
		M.auto_tried = true
		-- Every branch says which it took ([WEB_JOIN_054]: a web join
		-- stopped after the hello with no line to tell why)
		log:info("Logging in by " .. env .. "_STARPORT")
		M.name = auto_name
		send_login(auto_name or "", buildat.get_env(env .. "_PASSWORD") or "",
				buildat.get_env(env .. "_CODE") or "", nil,
				buildat.get_env(env .. "_KEEP") == "1",
				buildat.get_env(env .. "_TOTP") or "", auto_starport)
		return
	end
	local token = buildat.storage_read("token") or ""
	-- [HC_GUEST_PLAY] A scripted guest (<env>_GUEST=1)
	if buildat.get_env(env .. "_GUEST") == "1" and M.hello.guests == 1 and
			not M.auto_tried then
		M.auto_tried = true
		join_as_guest()
	elseif auto_name and not M.auto_tried then
		M.auto_tried = true
		M.name = auto_name
		log:info("Logging in as " .. auto_name .. " by " .. env .. "_NAME")
		send_login(auto_name, buildat.get_env(env .. "_PASSWORD") or "",
				buildat.get_env(env .. "_CODE") or "", nil,
				buildat.get_env(env .. "_KEEP") == "1",
				buildat.get_env(env .. "_TOTP") or "", "",
				buildat.get_env(env .. "_CREATE") == "1")
	elseif opts.local_login and M.hello["local"] == 1 and not M.auto_tried then
		-- [WB_LAN] The launcher's own user, as the name kept here or the
		-- launcher's default name: the server takes it without a password
		-- (the first such account is the admin)
		M.auto_tried = true
		local kept = buildat.storage_read("name") or ""
		M.name = kept ~= "" and kept or
				buildat.get_preference("default_username") or "User"
		log:info("Logging in as " .. M.name .. " on this computer")
		send_login(M.name, "", "", nil, false, "", "")
	elseif totp_wait() ~= "" then
		-- Back at the code, if the server still waits for it
		M.name = buildat.storage_read("name") or ""
		log:info("Asking whether the login as " .. M.name .. " waits for its code")
		send_login(M.name, "", "", totp_wait(),
				buildat.storage_read("keep") == "1")
	elseif token ~= "" and not token_tried then
		token_tried = true
		M.name = buildat.storage_read("name") or ""
		log:info("Logging in as " .. M.name .. " with the kept login")
		send_login(M.name, "", "", token)
	elseif not inv.tried and (inv.kept() or inv.tab and
			buildat.get_env("BUILDAT_TAB_NAME")) then
		-- (first even with a link's secret: the same guest, the same seat;
		-- a name just asked by the page before it)
		inv.tried = true
		inv.join(inv.tab and buildat.get_env("BUILDAT_TAB_NAME") or inv.kept())
	elseif M.hello.starport == 1 and M.hello["local"] ~= 1 and
			not M.id_join_tried then
		-- Joined by the client's own "Discuss", or the ID signed in here
		-- last time ([ID_AUTO_JOIN]): the Starport ID first, the dialog
		-- only when that does not give a token
		M.id_join_tried = true
		local ok, starport = pcall(require, "buildat/extension/starport")
		local discuss = ok and starport.take_id_join and starport.take_id_join()
		local used = ok and starport.id_used_here and starport.id_used_here()
		if not (discuss or used) then
			return show_login(nil)
		end
		log:info("Signing in with the Starport ID")
		starport.id_token_here(function(token, why)
			if not token then
				return show_login(why ~= "cancelled" and why or nil)
			end
			send_login("", "", "", nil, false, "", token)
		end)
	else
		show_login(nil)
	end
end

-- **A game's instance asks for its own hello** ([SKELDAT_STARPORT_SETTINGS]):
-- the one a game marked logged in takes the hello when its Server rows
-- are first drawn, the join done by then. It had none: the Server
-- window had no Starport entries, the settings no Open to LAN
local function ask_hello()
	if hello_asked or not M.logged_in then
		return
	end
	hello_asked = true
	buildat.sub_packet("accounts:hello", on_hello)
	buildat.send_packet("accounts:get_hello", "")
end

local function on_login_result(data)
	local outer = cereal.binary_input(data, LOGIN_RESULT)
	local r = outer.r
	if outer.name ~= "" then
		M.name = outer.name
	end
	local err = r.error
	if err ~= "" then
		log:info("Login refused: " .. err)
		-- A guest's by the link: the name again, or with the link (or the
		-- kept token) dead the account's login, which says so
		if inv.asked then
			if err:find("invite link", 1, true) then
				buildat.storage_write("guest_token", "")
				inv.secret = ""
			end
			inv.asked = nil
			-- [TAB_HOST] No login to fall back on: out, and the page says why
			-- with its Reconnect
			if inv.tab and (inv.secret == "" or
					err:find("; reconnect", 1, true)) then
				buildat.set_leave_reason(err .. ".")
				return buildat.leave()
			end
			return show_login(err)
		end
		-- [ACC_ALREADY_HERE] Proved, the account here already: the kept
		-- login stands, and the code's wait is used up
		if err:sub(1, 5) == "HERE:" then
			buildat.storage_write("totp_wait", "")
			return show_here(err:sub(6))
		end
		-- A kept login that did not work is forgotten; not by a login asked
		-- again while in, which says nothing of it
		if token_tried and err ~= "Already joined" then
			buildat.storage_write("token", "")
		end
		-- The wait kept for a code until it is used or ended
		if r.token ~= "" and err:sub(1, 5) == "TOTP:" then
			buildat.storage_write("totp_wait", r.token)
			buildat.storage_write("name", M.name or "")
		elseif err:sub(1, 5) ~= "TOTP:" then
			buildat.storage_write("totp_wait", "")
		end
		if err:sub(1, 6) == "MOVED:" and last_login then
			local from, to, name = err:sub(7):match("^(.*)\t(.*)\t(.*)$")
			-- A scripted join's answer (<env>_CARRY: 1 keep, 2 new)
			local carry = tonumber(buildat.get_env((opts.env or
					"BUILDAT_JOIN") .. "_CARRY") or "")
			if carry then
				local l = last_login
				return send_login(l[1], l[2], l[3], l[4], l[5], "", l[6], l[7],
						carry)
			end
			return show_moved(from or "", to or "", name or "")
		end
		if err:sub(1, 5) == "TOTP:" and (last_login or totp_wait() ~= "") then
			show_totp(err == "TOTP: enter the code from your authenticator "..
					"app" and "" or err:sub(7))
			return
		end
		-- A Starport ID whose name here is a local account's: another
		-- name for this community, asked here, and the login again
		if last_login and (last_login[6] or "") ~= "" and
				err:find("is taken on this server", 1, true) then
			local ok, starport = pcall(require, "buildat/extension/starport")
			if ok and starport.id_token_here then
				local code, keep = last_login[3], last_login[5]
				local refused = last_login[6]
				local name = err:match("^The name (%S+) is taken")
				starport.id_token_here(function(token, why)
					if why == "mine" and name then
						return show_claim(name, refused)
					end
					if not token then
						return show_login(why ~= "cancelled" and why or nil)
					end
					send_login("", "", code, nil, keep, "", token)
				end, "Your name in this community is taken here by an "..
						"account on this server. Pick another one; it is kept "..
						"for this community on the Starport. If that account "..
						"is yours, choose \"That's my account\" and log in "..
						"with its password. Your ID is then linked to it and "..
						"logs in as it from then on.")
				return
			end
		end
		-- A wrong password of "That's my account" asks again there
		if claim_token() then
			return show_claim(last_login[1], claim_token(), err)
		end
		show_login(err)
		return
	end
	buildat.storage_write("totp_wait", "")
	if inv.asked then
		-- As a guest's below: no account; what is kept is the way back in
		guest_join = true
		buildat.storage_write("guest_name", M.name)
		if r.token ~= "" then
			buildat.storage_write("guest_token", r.token)
		end
	elseif r.token ~= "" then
		buildat.storage_write("token", r.token)
		-- A Starport ID's name comes from the server
		buildat.storage_write("name", M.name or "")
	end
	M.logged_in = true
	M.close()
	magic.ui:SetFocusElement(nil)
	log:info("Joined as " .. tostring(M.name))
	if guest_join then
		-- Nothing kept: the next join's window has the user's own name;
		-- no admin script or ntfy, which need an account
		M.login_how = "guest"
		log:info("accounts: logged in as " .. tostring(M.name) .. " by guest")
		-- No account button: a guest has no account to manage
		if M.on_joined then
			M.on_joined(M.name)
		end
		return
	end
	-- [ACCOUNT_WHO] How, as sent. simplified: a TOTP wait's resend
	-- reads as the kept login
	local l = last_login or {}
	-- [KIT_AGENT_VISUALS] 3: none sent, the server joined it by the agent
	-- token the client was started with
	M.login_how = not last_login and "agent token" or
			M.hello["local"] == 1 and "local" or
			(l[6] or "") ~= "" and "Starport ID" or
			(l[4] or "") ~= "" and "kept login" or
			(l[3] or "") ~= "" and "password and setup code" or "password"
	log:info("accounts: logged in as " .. tostring(M.name) .. " by " ..
			M.login_how)
	-- For the game's own instances of this file (who())
	buildat.storage_write("name", M.name or "")
	buildat.storage_write("login_how", M.login_how)
	-- A login that was not an ID's: the next join asks, not the ID
	-- ([ID_AUTO_JOIN])
	if last_login and (last_login[6] or "") == "" then
		forget_id_here()
	end
	-- A scripted admin's requests, a line each, "cmd name [arg]" -- what a
	-- check does as an admin (<env>_ADMIN; the server checks the admin);
	-- "setting open_registration on" turns a setting on; "tokens <name>"
	-- opens the account's agent tokens page (the Host's only)
	local admin = buildat.get_env((opts.env or "BUILDAT_JOIN") .. "_ADMIN")
	if admin and admin ~= "" and not M.admin_sent then
		M.admin_sent = true
		-- Each but "list" has one admin_result, counted for the check's
		-- "admin script: done". Kept in the storage: an app's own copy of
		-- this file, run after the join's (Workbench's main/init.lua), takes
		-- the answers to this copy's requests.
		-- simplified: a run that quit before its answers leaves a count
		-- for the next one's admin results to finish off (a line logged)
		local reqs, left = {}, 0
		for l in admin:gmatch("[^\n]+") do
			local cmd, name, arg = l:match("^(%S+)%s*(%S*)%s*(.*)$")
			if cmd then
				reqs[#reqs + 1] = {cmd, name, arg}
				left = left + ((cmd ~= "list" and cmd ~= "tokens") and 1 or 0)
			end
		end
		buildat.storage_write("admin_left", tostring(left))
		for _, r in ipairs(reqs) do
			if r[1] == "tokens" then
				M.agent_tokens_page(r[2])
			else
				-- One's own password: the old one with it, as the page asks
				local pw = r[1] == "password" and r[2] == M.name and
						buildat.get_env((opts.env or "BUILDAT_JOIN") ..
						"_PASSWORD") or ""
				if pw ~= "" then
					buildat.send_packet("accounts:confirm", cereal.binary_output(
							{"password", pw}, {"array", "string"}))
				end
				own.admin(r[1], r[2], r[3], r[1] == "priv" or r[3] == "on")
			end
		end
	end
	-- A scripted client's ntfy requests, "cmd [url]" a line each
	-- (<env>_NTFY)
	local ntfy = buildat.get_env((opts.env or "BUILDAT_JOIN") .. "_NTFY")
	if ntfy and ntfy ~= "" and not M.ntfy_sent then
		M.ntfy_sent = true
		for l in ntfy:gmatch("[^\n]+") do
			local cmd, url = l:match("^(%S+)%s*(.*)$")
			if cmd then
				buildat.send_packet("accounts:ntfy", cereal.binary_output(
						{cmd, url}, {"array", "string"}))
			end
		end
	end
	if M.on_joined then
		M.on_joined(M.name)
	end
	-- [ACCOUNT_BUTTON]: the corner way in, unless the app placed its own
	-- (it calls M.no_account_button(), by now if so)
	show_account_button()
end

buildat.sub_packet("accounts:users", function(data)
	own.users = cereal.binary_input(data, USERS)
	M.users = {level = own.users.level}
	log:info(#own.users.users .. " accounts listed")
	if page_kind == "users" then
		users_page(page_back)
	end
	-- [ACCOUNT_BUTTON]: the list arriving means this client is an admin, so
	-- account_page can now show its "Accounts..." button
	if page_kind == "account" then
		account_page(page_back)
	end
	-- The list says admin: the Server window's Admin entries, and the
	-- page it was opened at if that was one
	if sw.frame then
		local wanted = sw.wanted
		sw.wanted = nil
		if not (wanted and M.server_show(wanted)) then
			draw_sidebar()
		end
	end
	if page_kind == "starport" and sp_panel() == "ids" then
		starport_page(page_back, "ids")
	end
	if M.on_users then
		M.on_users()
	end
end)

buildat.sub_packet("accounts:admin_result", function(data)
	local text = cereal.binary_input(data, TEXT).text
	log:info("admin result: " .. text)
	local left = tonumber(buildat.storage_read("admin_left") or "") or 0
	if left > 0 then
		buildat.storage_write("admin_left", tostring(left - 1))
		if left == 1 then
			log:info("admin script: done")
		end
	end
	if own.asks_again(text) then
		return
	end
	own.message = text
	if page_kind == "users" then
		users_page(page_back)
	end
	if page_kind == "health" then
		health_page(page_back)
	end
	if page_kind == "updates" then
		updates_page(page_back)
	end
	if M.on_admin_result then
		M.on_admin_result(text)
	end
end)

buildat.sub_packet("accounts:passwd_result", function(data)
	local text = cereal.binary_input(data, TEXT).text
	if page_kind == "passwd" then
		passwd_page(page_back, text == "" and "The password was changed" or
				text)
	end
	if M.on_passwd then
		M.on_passwd(text)
	end
end)

buildat.sub_packet("accounts:link_result", function(data)
	local text = cereal.binary_input(data, TEXT).text
	text = text == "" and "The Starport ID is linked. It now logs in as "..
			"this account." or text
	log:info("link result: " .. text)
	if own.asks_again(text) then
		return
	end
	if page_kind == "account" then
		account_page(page_back, text)
	else
		notice(text)
	end
end)

-- The Starports this account has IDs linked from ([ID_CLAIM_ACCOUNT] 5)
buildat.sub_packet("accounts:links", function(data)
	own.links = {}
	for l in cereal.binary_input(data, TEXT).text:gmatch("[^\n]+") do
		own.links[#own.links + 1] = l
	end
	log:info("linked Starport IDs: " .. table.concat(own.links, " "))
	if page_kind == "account" then
		account_page(page_back)
	end
end)

buildat.sub_packet("accounts:kicked", function(data)
	local text = cereal.binary_input(data, TEXT).text
	notice(text)
	-- [LEAVE_WITH_REASON]: the server drops the connection next, and the
	-- client's leave to the launcher says this
	buildat.set_leave_reason(text)
	-- [ACC_ALREADY_HERE] A kicked web page is not reloaded by itself on
	-- its return, into a login of its own: it waits for a click
	buildat.set_reload_on_return(false)
	if M.on_kicked then
		M.on_kicked(text)
	end
	-- [TAB_HOST] The page joins a lost game again by itself, and all it sees
	-- of this is its channel closed: out at once, with why
	if (buildat.server_address() or ""):find("^tab:") then
		buildat.leave()
	end
end)

-- An admin's request: list, priv, kick, ban, unban, password, delete, add,
-- invite, uninvite, setting
function own.admin(cmd, name, arg, on)
	log:info("admin request: " .. cmd)
	buildat.send_packet("accounts:admin", cereal.binary_output({cmd = cmd,
			name = name or "", arg = arg or "", on = on and 1 or 0}, ADMIN))
end

-- Whether this client has a kept login on this server
function M.kept()
	return (buildat.storage_read("token") or "") ~= ""
end

-- The kept login ended, on the server and here, and the client off the
-- server, back to the launcher if it came from one: the next join asks
-- again
function M.logout()
	forget_id_here()
	local token = buildat.storage_read("token") or ""
	buildat.storage_write("token", "")
	buildat.storage_write("keep", "0")
	-- [WEB_LEFT_DIALOG] What the web page says after it
	buildat.set_leave_reason("You logged out.")
	if token == "" then
		return buildat.leave()
	end
	-- [ACCOUNT_WHO] The leave on the server's answer (the token ended
	-- there), or a second on: a disconnect at once could drop the packet
	-- and leave the token valid for the next join
	buildat.send_packet("accounts:logout",
			cereal.binary_output({text = token}, TEXT))
	local t0 = buildat.get_time_us()
	M.logging_out = magic.SubscribeToEvent("Update", function()
		if buildat.get_time_us() - t0 > 1000000 then
			log:info("accounts: logout not answered in 1 s")
			buildat.leave()
		elseif buildat.redraw then
			buildat.redraw(t0 + 1001000) -- (where the game idles)
		end
	end)
end
buildat.sub_packet("accounts:logged_out", function()
	if M.logging_out then
		magic.UnsubscribeFromEvent("Update", M.logging_out)
		M.logging_out = nil
		log:info("accounts: logged out")
		buildat.leave()
	end
end)

-- [STARPORT_CLOSE] An app's own way out: "Exit to launcher?", Exit
-- logging out. Only where leave() goes to a launcher (can_exit): on the
-- web page or a client started with -s there is nothing to exit to
function M.can_exit()
	return buildat.can_leave_to_launcher() == true
end
function M.ask_exit()
	M.asking_exit = true
	log:info("accounts: exit dialog")
	local confirm = (ui_utils.safe or ui_utils).show_confirm_dialog
	confirm("Exit to launcher?", M.logout,
			function()
				M.asking_exit = false
				-- What a check waits for
				log:info("accounts: the exit cancelled")
			end, "Exit", "Cancel",
			{yes_focused = true, yes_keys = {magic.KEY_E, magic.KEY_Q},
			priority = 200})
end

function own.passwd(old, new)
	buildat.send_packet("accounts:passwd", cereal.binary_output(
			{old = old, new = new}, {"object", {"old", "string"},
			{"new", "string"}}))
end

--
-- The account pages ([VANILLA_PUBLIC] 2): a user's own password, and an
-- admin's users, invites, bans and registration. Each game opens them from
-- its own pause menu, and `back` is what their Back goes to. M.page is the
-- page open, for the game's hit tests; M.close_page() closes it.
--
local function row(parent)
	local r = parent:CreateChild("UIElement")
	r:SetLayout(magic.LM_HORIZONTAL, 4, magic.IntRect(0, 0, 0, 0))
	return r
end

-- main: the screen's one main button, amber ([MENU_BRAND])
local function button(parent, text, on_click, main)
	local b = parent:CreateChild("Button")
	if main then b:SetStyle("PrimaryButton") else b:SetStyleAuto() end
	b.minHeight = 28
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	t:SetText(text)
	t:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	b.minWidth = t.width + 24
	magic.SubscribeToEvent(b, "Released", function() on_click() end)
	return b
end
-- For a game's own pages in the same look: vanilla's pause menu
M.page_button = button

-- secret: a password's, or "beside" for a field on a page with one;
-- on_finish: optional; value: the text it starts with
local function field(parent, label, secret, on_finish, value)
	local r = row(parent)
	local l = page_text(r, label)
	l:SetWordwrap(false)
	l.minWidth = 100
	local e
	if secret then
		e = own.edit(r, secret == "beside")
	else
		e = r:CreateChild("LineEdit")
		e:SetStyleAuto()
		e.minHeight = 26
		e.textSelectable = true
		e.textCopyable = true
	end
	e.minWidth = 160
	if on_finish then
		magic.SubscribeToEvent(e, "TextFinished", function() on_finish() end)
	end
	e:SetText(value or "")
	return e, r
end
-- The same look for a game's pages: Starport's, Aitta's
M.page_row = row
-- (an app's field is not one of this file's protected ones)
M.page_field = function(parent, label, secret, on_finish, value)
	local e, r = field(parent, label, false, on_finish, value)
	if secret then
		e.echoCharacter = string.byte("*")
	end
	return e, r
end

local WARN = magic.Color(rgb("warn"))

--
-- "Open to LAN" ([SECURITY_RUN_1], the user's call; [ACCOUNTS_LAN]): the
-- launcher's server listens on this machine only until its owner opens it
-- here, from the Server window or an app's own page (M.lan_row(w)).
-- M.lan is nil, "opening", or what the server answered: "1", or why not.
--
M.lan = nil
-- The row shown last, filled again when the answer comes
local lan_shown = nil

local function lan_text()
	if M.lan == "opening" then
		return "Opening to the LAN..."
	elseif M.lan ~= "1" then
		return "Not opened to the LAN: " .. tostring(M.lan)
	end
	local port = buildat.local_server_state()
	local ip = buildat.lan_address()
	if ip and port then
		return "Open to the LAN at " .. ip .. ":" .. port
	end
	return "Open to the LAN" .. (port and (", port " .. port) or "")
end

local function lan_fill(r)
	r.el:RemoveAllChildren()
	local failed = M.lan ~= nil and M.lan ~= "1" and M.lan ~= "opening"
	if M.lan == nil or failed then
		button(r.el, "Open to LAN", function()
			M.lan = "opening"
			buildat.send_packet("accounts:open_lan", "")
			lan_fill(r)
		end)
	end
	if M.lan ~= nil then
		local l = page_text(r.el, lan_text(), failed and WARN or nil)
		if page_windows[r.w] then
			l:SetFixedWidth(r.w.width - 32)
		end
	end
end

-- The button, then what it came to, in `w`: a page of the Server window
-- or an app's own (vanilla's pause menu)
function M.lan_row(w)
	local el = w:CreateChild("UIElement")
	el:SetLayout(magic.LM_VERTICAL, 8, magic.IntRect(0, 0, 0, 0))
	lan_shown = {el = el, w = w}
	lan_fill(lan_shown)
end

-- **Server, in the game's settings window** ([GAME_SETTINGS]): Open to
-- LAN for the owner, and the Server window, which comes back to it
buildat.add_game_settings_section("accounts", {title = "Server",
		draw = function(w, ui)
	ask_hello()
	if not M.hello.version then
		hello_redraw = ui.redraw
	end
	if M.hello and M.hello["local"] == 1 then
		M.lan_row(w)
	end
	ui.button("Server...", function()
		ui.away(function(back)
			M.server_window(nil, back)
			-- Its Escape is its own here: the game opened the settings
			local sub
			sub = magic.SubscribeToEvent("KeyDown", function(_, data)
				if not M.frame then
					magic.UnsubscribeFromEvent("KeyDown", sub)
				elseif data:GetInt("Key") == magic.KEY_ESCAPE then
					M.back()
				end
			end)
		end)
	end)
end})

buildat.sub_packet("accounts:lan", function(data)
	M.lan = data
	log:info("Open to LAN: " .. lan_text())
	if page_kind == "invite" then
		inv.ask("get") -- (the link has the LAN's address now)
	end
	if lan_shown then
		-- simplified: a row since removed is filled to no effect
		pcall(lan_fill, lan_shown)
	end
end)

local DIM = magic.Color(rgb("dim"))

-- **A server's settings as rows** ([AITTA_SETTINGS_PAGE]): Starport's and
-- Aitta's Settings page. Each setting of `set` by name with its JSON in a
-- field, `notes[name]` a dim line under it; Enter gives save(name, value),
-- or bad(name, error) for a text that is not JSON.
function M.settings_rows(page, set, notes, save, bad)
	local encode = require("buildat/extension/network").write_json
	page_text(page, "Each value is JSON; press Enter in a field to save it.",
			DIM)
	local keys = {}
	for k in pairs(set) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local r = row(page)
		local name = page_text(r, k)
		name:SetWordwrap(false)
		name.minWidth = 160
		local e = r:CreateChild("LineEdit")
		e:SetStyleAuto()
		e.minHeight = 26
		e.minWidth = 420
		e.textSelectable = true
		e.textCopyable = true
		e:SetText(encode(set[k]))
		magic.SubscribeToEvent(e, "TextFinished", function()
			local v, err = buildat.parse_json(e:GetText())
			if v == nil and e:GetText() ~= "null" then
				return bad(k, err)
			end
			save(k, v)
		end)
		if notes and notes[k] then
			page_text(page, notes[k], DIM)
		end
	end
end

local chat_list = nil
-- The width a line of the chat wraps to: the page's less its margins and
-- the list's scroll bar
local chat_width = 100

local function drop_page()
	-- What was typed on the Health page, kept over its redraws
	if page_kind == "health" then
		health_capture()
	end
	if M.page then
		-- An app may have removed the element already (its own page_element
		-- replaced it); a raw handle does not keep it alive, so Remove on the
		-- freed one must not abort the caller
		pcall(function() M.page:Remove() end)
		M.page = nil
	end
	page_kind = nil
	chat_list = nil
end

-- The page open closed; and the Server window, unless it is the app's own
-- (a game's "My account..." opened it)
function M.close_page()
	drop_page()
	if sw.frame and sw.on_close then
		server_close(true)
	end
end

-- Nothing at the top of a Server window that is the app's own
local function go_back()
	local back = page_back
	if back then
		drop_page()
		own.message = nil
		back()
	end
end

-- `help`, a function, puts a Help button at the title's right; a nil
-- title puts none. `top`: page_window's. In the Server window the title
-- and Help go into its header row (server_head).
local function open_page(kind, title, back, width, help, top)
	drop_page()
	page_kind, page_back = kind, back
	-- In the Server window while it is up
	M.page = sw.frame and server_element() or page_window(width or 560, top)
	if sw.frame then
		server_head(kind, title, back, go_back, help)
	elseif not title then
	elseif help then
		local r = M.page:CreateChild("UIElement")
		r:SetLayout(magic.LM_HORIZONTAL, 4, magic.IntRect(0, 0, 0, 0))
		local t = page_text(r, title)
		t:SetWordwrap(false)
		local b = button(r, "Help", help)
		b:SetFixedWidth(b.minWidth)
		-- The title takes the rest of the row, which puts Help at its end
		t:SetFixedWidth(M.page.width - 32 - b.minWidth - 4)
	else
		page_text(M.page, title)
	end
	return M.page
end

-- **A page's Back** ([UI_SERVER_NARROW]): none in the Server window on a
-- page of the sidebar's, where it would only go to the sidebar or close
-- the window: its header row's "< Server" and × do that
local function back_button(parent)
	if page_back and not (sw.frame and not sw.nested) then
		return button(parent, "Back", go_back)
	end
end
-- [ESC_ACCOUNT]: My account, in the Server window, as the top right
-- Account button opens it; `back` is what its Back draws again (nothing:
-- it closes)
-- [ACCOUNT_WHO] The account in and how, or nil: this instance's login,
-- or (a game's instance that did not log in, logged_in set) the join's
function M.who()
	if M.name and M.name ~= "" then
		return M.name, M.login_how
	end
	if not M.logged_in then
		return nil
	end
	local name = buildat.storage_read("name") or ""
	local how = buildat.storage_read("login_how") or ""
	return name ~= "" and name or nil, how ~= "" and how or nil
end
M.show_account = function(back)
	M.server_window("account", back or function() end)
end

-- A user's own password; `message` is what the last change came to
passwd_page = function(back, message)
	local w = open_page("passwd", "Change password", back)
	if message then
		page_text(w, message, WARN)
	end
	local old, new1, new2
	local function change()
		if new1:GetText() ~= new2:GetText() then
			return passwd_page(back, "The new passwords do not match")
		end
		own.passwd(old:GetText(), new1:GetText())
	end
	old = field(w, "Old", true, function() new1:SetFocus(true) end)
	new1 = field(w, "New", true, function() new2:SetFocus(true) end)
	new2 = field(w, "New again", true, change)
	local r = row(w)
	button(r, "Change", change)
	back_button(r)
	old:SetFocus(true)
end
M.password_page = function(back) passwd_page(back) end

-- **The password asked again** ([ACCOUNTS_STEP_1]): the server refuses some
-- requests until the account's password, or a new login of its Starport ID
-- where it has none, comes with them. guarded(what, back, send): send()
-- makes such a request; what it is, for the page asking, and back() draws
-- the page it was made on. An older server just does it.
function own.guarded(what, back, send)
	own.asked = {what = what, back = back, send = send}
	send()
end
-- The answer to a request the page then asks for: nothing to show. Any
-- other answer: the request is done with
function own.asks_again(text)
	if text:find("This asks for your password again", 1, true) == 1 then
		return true
	end
	own.asked = nil
	return false
end
-- a: the request it is for, own.asked while it is under way only
function own.confirm_page(a, how, err)
	local function go(secret)
		buildat.send_packet("accounts:confirm", cereal.binary_output(
				{how, secret}, {"array", "string"}))
		own.asked = a
		a.send()
	end
	-- A scripted client's own (<env>_PASSWORD)
	local env = (opts.env or "BUILDAT_JOIN") .. "_PASSWORD"
	local scripted = how == "password" and not a.scripted and
			buildat.get_env(env) or ""
	if scripted ~= "" then
		a.scripted = true
		log:info("accounts: the password again, by " .. env)
		return go(scripted)
	end
	local w = open_page("confirm", how == "password" and
			"Your password again" or "Your Starport ID again", a.back)
	page_text(w, a.what .. ", so " .. (how == "password" and
			"your password is asked" or "a login of your Starport ID is asked") ..
			" again: to be sure it is you and not somebody at your screen.")
	if err ~= "" then
		page_text(w, err, WARN)
	end
	if how == "password" then
		local e
		local function done()
			local pw = e:GetText()
			a.back()
			go(pw)
		end
		e = field(w, "Password", true, done)
		purpose(e, "current-password")
		local r = row(w)
		button(r, "Continue", done, true)
		back_button(r)
		e:SetFocus(true)
	else
		-- A client of before login_field shows a kept login's token, not a
		-- new login's
		if not buildat.login_field then
			page_text(w, "Update Buildat, or log out of your Starport ID " ..
					"and in again.", WARN)
		end
		local r = row(w)
		button(r, "Log in to the Starport...", function()
			local ok, starport = pcall(require, "buildat/extension/starport")
			if not ok or not starport.id_token_here then
				return own.confirm_page(a, how, "This client has no " ..
						"Starport extension")
			end
			starport.id_token_here(function(token, why)
				if token then
					a.back()
					go(token)
				elseif why ~= "cancelled" then
					own.confirm_page(a, how, why)
				end
			end, nil, true)
		end, true)
		back_button(r)
	end
	-- What a check waits for
	log:info("accounts: asked again: " .. how .. (err ~= "" and ": " .. err
			or ""))
end
buildat.sub_packet("accounts:confirm_ask", function(data)
	local v = cereal.binary_input(data, {"array", "string"})
	local a = own.asked
	own.asked = nil
	if a then
		own.confirm_page(a, v[1] or "password", v[2] or "")
	end
end)

-- A QR code of `text` for an authenticator app's camera ([STARPORT] 10a),
-- drawn at 6 pixels a module with the quiet zone round it: scaled down by
-- the UI it stays readable
-- `room`: the most units its side may take, in whole ones a module
local function qr_image(parent, text, room)
	local bits, n = buildat.qr_code(text)
	if not bits then
		return nil
	end
	local px, quiet = 6, 4
	if room then
		px = math.max(3, math.min(10, math.floor(room / (n + 2 * quiet))))
	end
	local side = (n + 2 * quiet) * px
	local rows = {}
	for y = 0, side - 1 do
		local row = {}
		local my = math.floor(y / px) - quiet
		for x = 0, side - 1 do
			local mx = math.floor(x / px) - quiet
			local dark = mx >= 0 and my >= 0 and mx < n and my < n and
					bits:byte(my * n + mx + 1) == 49
			row[#row + 1] = dark and "\0\0\0" or "\255\255\255"
		end
		rows[#rows + 1] = table.concat(row)
	end
	local img = magic.Image:new()
	img:SetSize(side, side, 3)
	magic.image_set_data(img, side, side, 3, table.concat(rows))
	local tex = magic.Texture2D:new()
	tex:SetData(img)
	local b = parent:CreateChild("BorderImage")
	b.texture = tex
	b:SetFixedSize(side, side)
	return b
end

-- **Two-step login** ([STARPORT] 10a): TOTP on the user's own account. The
-- server answers every request with whether it is on and, while turning it
-- on, the secret to give an authenticator app
local totp_page
local totp_state = {on = 0, secret = "", uri = "", error = ""}
totp_page = function(back)
	local w = open_page("totp", "Two-step login (TOTP)", back)
	local st = totp_state
	if st.error ~= "" then
		page_text(w, st.error, WARN)
	end
	if st.secret ~= "" then
		page_text(w, "Add this key to an authenticator app, then enter " ..
				"the code it shows:")
		local k = own.edit(w, true)
		k.minHeight = 26
		k:SetText(st.secret)
		k.cursorPosition = 0
		qr_image(w, st.uri)
		local code = field(w, "Code", "beside", function() end)
		local r = row(w)
		button(r, "Turn on", function()
			buildat.send_packet("accounts:totp", cereal.binary_output(
					{cmd = "confirm", code = code:GetText()}, TOTP_REQ))
		end)
		back_button(r)
		return
	end
	page_text(w, st.on == 1 and "On: logging in asks for a code from your " ..
			"authenticator app." or "Off. With it on, logging in also asks " ..
			"for a code from an authenticator app on your phone.")
	if st.on == 1 then
		local code = field(w, "Code", false, function() end)
		local r = row(w)
		button(r, "Turn off", function()
			buildat.send_packet("accounts:totp", cereal.binary_output(
					{cmd = "off", code = code:GetText()}, TOTP_REQ))
		end)
		back_button(r)
	else
		local r = row(w)
		button(r, "Turn on...", function()
			own.guarded("Two-step login changes how you log in",
					function() totp_page(back) end, function()
				buildat.send_packet("accounts:totp", cereal.binary_output(
						{cmd = "begin", code = ""}, TOTP_REQ))
			end)
		end)
		back_button(r)
	end
end
M.totp_page = function(back)
	totp_state = {on = 0, secret = "", uri = "", error = ""}
	buildat.send_packet("accounts:totp", cereal.binary_output(
			{cmd = "status", code = ""}, TOTP_REQ))
	totp_page(back)
end

-- **Pushes to one's phone** ([ADMIN_NOTIFY]): a Steward's or the Host's
-- ntfy topic URL, which reports and the server's trouble are POSTed to.
-- The server suggests a topic of its own making, a new one per server;
-- the ntfy app subscribes to it by the link or its QR code. ask: the
-- question after a login, above the rest until it is answered.
local ntfy_page
local ntfy_state = {url = "", suggest = "", note = "", may = "0"}
local function ntfy_send(cmd, url)
	buildat.send_packet("accounts:ntfy", cereal.binary_output({cmd, url or ""},
			{"array", "string"}))
end
ntfy_page = function(back)
	local w = open_page("ntfy", "Pushes to your phone (ntfy)", back)
	local st = ntfy_state
	if st.ask then
		page_text(w, "Get a push on your phone for reports and server " ..
				"problems? It goes through ntfy, an app for Android and " ..
				"iOS. Nothing is sent until you add it.")
		local r = row(w)
		button(r, "Add now", function()
			st.ask = false
			ntfy_page(back)
			log:info("accounts: ntfy: the address page after Add now")
		end, true)
		-- Answered: the window closed if a game opened it, else (an
		-- app's own) its first entry
		local function done()
			if sw.on_close then
				M.server_close()
			else
				M.server_show(server_entries()[1].items[1].key)
			end
		end
		button(r, "Later", function()
			ntfy_send("later")
			done()
		end)
		button(r, "Don't add", function()
			ntfy_send("never")
			done()
		end)
		page_text(w, "Don't add: you are not asked again. You can still " ..
				"add it in My account.", DIM)
		return
	end
	if st.note ~= "" then
		page_text(w, st.note, WARN)
	end
	if st.may ~= "1" then
		back_button(w)
		return
	end
	page_text(w, st.url ~= "" and "On: reports and server problems are " ..
			"pushed to this ntfy topic, at most once every 5 minutes." or
			"Off. Subscribe to this topic in the ntfy app, then press Save. " ..
			"The topic was made for you on this server; the part of the " ..
			"address before it is the ntfy server, ntfy.sh or your own.")
	page_text(w, "A push says what happened and how many reports are open, " ..
			"never who or what: anyone who knows a topic's name can read it.",
			DIM)
	-- A line of its own each: the whole address shows
	local function line(label, text)
		page_text(w, label)
		local e = w:CreateChild("LineEdit")
		e:SetStyleAuto()
		e.minHeight = 26
		e.textSelectable = true
		e.textCopyable = true
		e:SetText(text)
		e.cursorPosition = 0
		return e
	end
	local addr = st.url ~= "" and st.url or st.suggest
	local e = line("Address", addr)
	local sub = addr:gsub("^https://", "ntfy://")
	line("Subscribe in the ntfy app (or scan the code)", sub)
	qr_image(w, sub)
	local r = row(w)
	button(r, "Save", function()
		ntfy_send("set", e:GetText())
	end, true)
	if st.url ~= "" then
		button(r, "Test", function() ntfy_send("test") end)
		button(r, "Turn off", function() ntfy_send("set", "") end)
	end
	back_button(r)
end
M.ntfy_page = function(back)
	ntfy_state.note = ""
	ntfy_send("status")
	ntfy_page(back)
end
buildat.sub_packet("accounts:ntfy_result", function(data)
	local v = cereal.binary_input(data, {"array", "string"})
	ntfy_state.url, ntfy_state.suggest = v[1] or "", v[2] or ""
	ntfy_state.note, ntfy_state.may = v[3] or "", v[4] or "0"
	log:info("accounts: ntfy: url=" .. ntfy_state.url .. " suggest=" ..
			ntfy_state.suggest .. " note=" .. ntfy_state.note)
	if page_kind == "ntfy" then
		ntfy_page(page_back)
	end
end)
-- After a login, a Steward or the Host without one: the Server window at
-- the question
local function ntfy_ask(suggest)
	ntfy_state = {url = "", suggest = suggest, note = "", may = "1", ask = true}
	log:info("accounts: ntfy asked: " .. suggest)
	-- A window up already (an app's own, or one a game opened) is shown
	-- the question as it is, its on_close kept ([NTFY_ASK_OVER_GAME])
	if sw.frame then
		M.server_show("ntfy")
	else
		M.server_window("ntfy", function() end)
	end
end
buildat.sub_packet("accounts:ntfy_ask", function(data)
	ntfy_ask(cereal.binary_input(data, TEXT).text)
end)
-- A check's `event ntfy_ask`: the question as the server puts it, at any
-- time, over whatever the app has up ([NTFY_ASK_OVER_GAME])
magic.SubscribeToEvent("command_seq:ntfy_ask", function()
	ntfy_ask("https://ntfy.sh/buildat-check")
end)

-- **My account** (user, 2026-10-02): what a user does with their own
-- account, in one page, so that a game's menu has one button for it
-- ("My account...") and guidance that names these buttons is right in
-- every game. A game shows it where the account is the server's (not a
-- local game's).
account_page = function(back, message)
	local w = open_page("account", "My account", back)
	-- [ACCOUNT_WHO] How, and the role
	local name, how = M.who()
	if name then
		page_text(w, "Logged in as " .. name .. (how and " (" .. how .. ")"
				or "") .. (own.users and own.users.level and ", " ..
				M.level_name(own.users.level) or ""), DIM)
	end
	if message then
		page_text(w, message, WARN)
	end
	-- An app's own rows (Starport's contact e-mail)
	if M.account_extra then
		M.account_extra(w)
	end
	local here = function() account_page(back) end
	button(w, "Change password...", function() passwd_page(here) end)
	button(w, "Two-step login...", function() M.totp_page(here) end)
	if own.users and own.users.level >= 30 then
		button(w, "Notify me by ntfy...", function() M.ntfy_page(here) end)
	end
	-- [KIT_AGENTS] A token for one's own agentic tool (a guest has no
	-- account to give it)
	if (M.hello.agents or 0) >= 1 and how ~= "guest" then
		button(w, "Connect an agent...", function() M.agents_page(here) end)
	end
	-- [STARPORT] 10g: this account the one a Starport ID logs in as
	if M.hello.starport == 1 then
		page_text(w, "A linked Starport ID logs in as this account.", DIM)
		-- One per Starport ([ID_CLAIM_ACCOUNT] 5)
		for _, l in ipairs(own.links) do
			local r = row(w)
			local t = page_text(r, "Linked: an ID from " .. l)
			t:SetWordwrap(false)
			local b = button(r, "Unlink", function()
				own.guarded("Unlinking takes a way to log in away", here,
						function()
					buildat.send_packet("accounts:unlink_starport", l)
				end)
			end)
			b:SetFixedWidth(b.minWidth)
		end
		button(w, "Link a Starport ID...", function()
			local ok, starport = pcall(require, "buildat/extension/starport")
			if not ok or not starport.id_token_here then
				return account_page(back, "This client has no Starport "..
						"extension")
			end
			starport.id_token_here(function(token, why)
				if not token then
					return account_page(back, why ~= "cancelled" and why or
							nil)
				end
				own.guarded("A linked Starport ID logs in as you", here,
						function()
					buildat.send_packet("accounts:link_starport", token)
				end)
			end)
		end)
	end
	button(w, "Log out", M.logout)
	back_button(w)
end
-- A game's "My account...": the Server window at it; `back` is what
-- closing the window goes back to
M.account_page = function(back)
	M.server_window("account", back or function() end)
end

buildat.sub_packet("accounts:totp_result", function(data)
	local r = cereal.binary_input(data, TOTP_RESULT)
	totp_state = {on = r.on, secret = r.secret, uri = r.uri,
		error = (r.error == "" and r.secret == "" or
				not own.asks_again(r.error)) and r.error or ""}
	log:info("accounts: two-step login: " .. (r.on == 1 and "on" or
			r.secret ~= "" and "a key to add" or "off") ..
			(r.error ~= "" and ": " .. r.error or ""))
	if page_kind == "totp" then
		totp_page(page_back)
	end
end)

-- **A ban, its reason and whether it goes to the Starports** ([STARPORT]
-- 10d): ticked by itself for a reason others should know of; a house rule
-- stays here. Only a Starport ID's account is reported
local BAN_REASONS = {
	{"harassment", "Harassment or abuse", true},
	{"illegal", "Illegal content", true},
	{"csam", "Child sexual abuse material", true},
	{"scam", "Scam, phishing or malware", true},
	{"other", "Breaking this server's rules", false},
}
ban_page = function(name, back)
	local w = open_page("ask", "Ban " .. name, function() users_page(back) end)
	local reason, report = nil, false
	local rb = nil
	local function draw()
		rb:GetChild(0):SetText((report and "[x]" or "[ ]") ..
				" Report to the Starport (Starport IDs only)")
	end
	local choices = {}
	for i, x in ipairs(BAN_REASONS) do
		choices[i] = {x[2], i}
	end
	ui_utils.dropdown(w, choices, nil, function(i)
		reason = BAN_REASONS[i][1]
		report = BAN_REASONS[i][3]
		draw()
	end, {label = "Reason", none = "(choose)"})
	rb = button(w, "", function()
		report = not report
		draw()
	end)
	draw()
	local r = row(w)
	button(r, "Ban", function()
		own.admin("ban", name, reason or "other", report)
		users_page(back)
	end)
	button(r, "Back", go_back)
end

-- [STARPORT_DEFAULT_URL]: "https://host[:port]", the address the admin
-- reached the server by, when it is under TLS and a public one -- not this
-- machine's or the LAN's, which no player elsewhere reaches. nil if not.
-- simplified: the private ranges by the host's text; a public name that
-- resolves to a LAN address passes
local function public_https(a)
	a = a:gsub("^%a+://", ""):gsub("/.*$", "")
	local host = (a:match("^%[(.-)%]") or a:match("^[^:]*")):lower()
	local port = a:match("^%[.-%]:(%d+)$") or a:match("^[^:]*:(%d+)$")
	local private = host == "" or host == "localhost" or host == "::1" or
			not host:find("[%.:]") or host:match("%.local$") or
			host:match("%.lan$") or host:match("^127%.") or
			host:match("^10%.") or host:match("^192%.168%.") or
			host:match("^169%.254%.") or host:match("^0%.") or
			host:match("^172%.1[6-9]%.") or host:match("^172%.2%d%.") or
			host:match("^172%.3[01]%.") or host:match("^f[cd]%x*:") or
			host:match("^fe80:")
	if private then
		return nil
	end
	if host:find(":") then
		host = "[" .. host .. "]"
	end
	return "https://" .. host .. ((port and port ~= "443") and ":" .. port or "")
end
assert(public_https("https://Forum.Example.org:443") == "https://forum.example.org")
assert(public_https("fp.example.org:8443") == "https://fp.example.org:8443")
assert(public_https("wss://[2001:db8::1]:30000/x") == "https://[2001:db8::1]:30000")
for _, a in ipairs({"127.0.0.1:443", "localhost", "192.168.1.5:80",
		"https://172.20.0.1", "[::1]:443", "[fd00::1]:5", "box.local", "box"}) do
	assert(public_https(a) == nil, a)
end
local function admin_public_address()
	return buildat.connection_encrypted() and
			public_https(buildat.server_address() or "") or nil
end

-- [KIT_AGENTS] **Connect an agent** (user, 2026-11-14: streamlined, "to not
-- make users give up on it"): a token for the user's own agentic tool
-- that does not sign in by OAuth (Cursor, a script), local or in the cloud,
-- which reaches Kit's MCP endpoint on this server's own port with it.
-- Behind "Make a token..." (the URL is all a tool that signs in needs):
-- builder scope, or Admin for an admin who asks; a label; then, shown once, the
-- endpoint's address and the token, each with its Copy (user, 2026-11-15:
-- most only want the address), and behind "Claude Code" and "JSON config"
-- a ready `claude mcp add` line or a generic MCP config with its Copy. The
-- account's tokens under it, with their last use and Revoke. No answer is
-- logged: a make's holds the token.
-- The address is the one this client joined by, whose port serves the web
-- too; joined by TLS (a hosted server's HTTPS proxy, which passes /api/),
-- https, which is what a cloud agent reaches.
local ag = {scope = "builder", label = "My agent"}
function own.mcp_url(address, tls)
	local a = address:gsub("^%a+://", ""):gsub("/.*$", "")
	local host = a:match("^%[.-%]") or a:match("^[^:]*")
	local port = a:sub(#host + 2)
	if port == "" then
		port = tls and "443" or "29500"
	end
	return (tls and "https://" or "http://") .. host ..
			((tls and port == "443") and "" or ":" .. port) .. "/api/v1/mcp"
end
assert(own.mcp_url("https://wb.example.org", true) ==
		"https://wb.example.org/api/v1/mcp")
assert(own.mcp_url("wb.example.org:8443", true) ==
		"https://wb.example.org:8443/api/v1/mcp")
assert(own.mcp_url("localhost:29731", false) ==
		"http://localhost:29731/api/v1/mcp")
assert(own.mcp_url("[::1]", false) == "http://[::1]:29500/api/v1/mcp")
-- [MCP_LOCAL_WINDOWS] The address for it: the one this client joined by, or,
-- for its own server joined by a pipe (Windows, boxed), this client's own on
-- 127.0.0.1, as local_server_state() gives its port; then a warning where
-- that is not the server's kept port. An IP address and not localhost: that
-- is ::1 first there, whose refusal takes some tools 2 s a request
function own.agent_address(address, port, loopback)
	if not address:match("^pipe:") then
		return address
	end
	-- (a busy pipe reads as a server not up: no port)
	port = port or address:match("buildat%-(%d+)$") or "?"
	return "127.0.0.1:" .. (loopback or port), not loopback and
			"This address does not answer now: port " .. port .. " of this " ..
			"computer could not be opened. Start the game again." or
			port ~= "?" and loopback ~= port and "Port " .. port .. ", this game's own, is " ..
			"taken by another program on this computer: an agent set up with " ..
			"it needs the address below until the game is started again." or nil
end
do
	local a, why = own.agent_address("localhost:29731", "29731", nil)
	assert(a == "localhost:29731" and not why)
	a, why = own.agent_address("pipe:x", "29731", "29731")
	assert(a == "127.0.0.1:29731" and not why)
	a, why = own.agent_address("pipe:x", "29731", "29732")
	assert(a == "127.0.0.1:29732" and why:find("29731"))
	a, why = own.agent_address("pipe:x\\buildat-29731", nil, "29732")
	assert(a == "127.0.0.1:29732" and why:find("29731"))
	a, why = own.agent_address("pipe:x", nil, "29732")
	assert(a == "127.0.0.1:29732" and not why)
	a, why = own.agent_address("pipe:x", "29731", nil)
	assert(a == "127.0.0.1:29731" and why:find("does not answer"))
end
-- The endpoint's URL for the page `w`, warned about there
function ag.url(w)
	local port, _, loopback = buildat.local_server_state()
	local a, why = own.agent_address(buildat.server_address() or "", port,
			loopback)
	if why then
		page_text(w, why, WARN)
	end
	return own.mcp_url(a, buildat.connection_encrypted())
end
-- The examples by their buttons' labels
function ag.example(kind, url, token)
	if kind == "Claude Code" then
		return "claude mcp add --transport http buildat " .. url ..
				" --header \"Authorization: Bearer " .. token .. "\""
	end
	return '{"mcpServers": {"buildat": {"type": "http", "url": "' .. url ..
			'", "headers": {"Authorization": "Bearer ' .. token .. '"}}}}'
end
-- A Copy button (named "copy <what>" for a drive) putting text there
function ag.copy(parent, what, text)
	button(parent, "Copy", function()
		own.copy(text, "Copied the " .. what)
		log:info("accounts: agents: the " .. what .. " copied")
	end):SetName("copy " .. what)
end
function ag.redraw()
	if page_kind == "agents" then
		ag.draw()
	end
end
ag.req = own.requester("accounts:agent", function(why)
	ag.error = not own.asks_again(why) and why or nil
	log:info("accounts: agents: " .. why)
	ag.redraw()
end)
function ag.answer(res)
	ag.res = res
	log:info("accounts: agents: " .. #res.tokens .. " tokens, " ..
			(res.on and "on" or "off"))
	ag.redraw()
end
function ag.draw()
	if ag.account then
		return ag.draw_for()
	end
	local w = open_page("agents", "Connect an agent", ag.back)
	local r = ag.res
	if ag.error then
		page_text(w, ag.error, WARN)
	end
	if not r then
		page_text(w, "Waiting for the server...")
		back_button(w)
		return
	end
	if ag.token then
		local tls = buildat.connection_encrypted()
		local url = ag.url(w)
		page_text(w, "For your agent, shown once: copy it now. If it leaks, " ..
				"revoke the token on this page.", WARN)
		for _, v in ipairs({{"MCP URL", "URL", url}, {"Token", "token", ag.token}}) do
			local e, fr = field(w, v[1], "beside", nil, v[3])
			e.cursorPosition = 0 -- (its start shown)
			ag.copy(fr, v[2], v[3])
		end
		-- (that a tool that signs in needs only the URL is said before a
		-- token is made: one more line here pushes Done off a phone)
		page_text(w, "Your tool sends the token as the header " ..
				"Authorization: Bearer <token>. Examples:", DIM)
		local rr = row(w)
		for _, kind in ipairs({"Claude Code", "JSON config"}) do
			button(rr, kind, function()
				ag.shown = kind
				log:info("accounts: agents: the " .. kind .. " example shown")
				ag.draw()
			end)
		end
		if ag.shown then
			-- (the token is in the field above and in what is copied)
			page_text(w, ag.example(ag.shown, url, "<token>"))
			ag.copy(w, ag.shown .. " example",
					ag.example(ag.shown, url, ag.token))
		end
		button(w, "Done", function()
			ag.token, ag.shown = nil, nil
			ag.draw()
		end, true)
		if not tls then
			page_text(w, "Plain HTTP sends the token unencrypted: fine on " ..
					"this machine or a trusted LAN, but a server for others " ..
					"needs HTTPS.", DIM)
		end
		if not public_https(url) then
			page_text(w, "This address is on this machine or its LAN: an " ..
					"agent here can reach it, a cloud agent cannot.", DIM)
		end
		return
	end
	if not r.on then
		page_text(w, "Agent access is off on this server. Its admin can " ..
				"turn it on in Accounts.", WARN)
	else
		page_text(w, "Your own agentic tool works here through MCP as " ..
				tostring(M.who()) .. "'s agent, with your rights. Its edits " ..
				(M.hello.agents == 1 and "go straight into the live round" or
				"are shown to the others at once") .. " and are logged as its own.",
				DIM)
		-- [KIT_AGENTS_OAUTH] A tool that signs in by OAuth makes its own
		local url = ag.url(w)
		local e, fr = field(w, "MCP URL", false, nil, url)
		e.cursorPosition = 0
		ag.copy(fr, "URL", url)
		page_text(w, "A tool that signs in (claude.ai, ChatGPT, Claude Code, " ..
				"Codex, Gemini CLI...) needs only this URL.", DIM)
		-- (a token for a tool that does not sign in: Cursor, a script; behind
		-- a button, user, 2026-11-15: the page read as if a token were needed)
		if not ag.make then
			button(w, "Make a token...", function()
				ag.make = true
				ag.draw()
			end)
		end
	end
	if r.on and ag.make then
		page_text(w, "A token for a tool that does not sign in:", DIM)
		if r.admin then
			button(w, ag.scope == "admin" and "Scope: Admin (all you may do)" or
					"Scope: Builder (edits, no admin rights)", function()
				ag.scope = ag.scope == "admin" and "builder" or "admin"
				ag.draw()
			end)
		else
			ag.scope = "builder"
			page_text(w, "Scope: Builder")
		end
		local label = field(w, "Label", false, function() end, ag.label)
		button(w, "Make a token", function()
			ag.label, ag.error = label:GetText(), nil
			own.guarded("A token lets a tool act as you here", ag.draw,
					function()
				ag.req("make", {scope = ag.scope, label = ag.label},
						function(res)
					ag.token = res.token
					own.asked = nil
					log:info("accounts: agents: a token made, " .. ag.scope)
					ag.answer(res)
				end)
			end)
		end, true)
	end
	if #r.tokens > 0 then
		page_text(w, "Your agent tokens:")
	end
	for _, t in ipairs(r.tokens) do
		page_text(w, t.label .. " (" .. t.scope ..
				(t.signed_in and ", signed in" or "") .. "): made " .. t.made ..
				", last used " .. t.used, DIM)
		button(w, "Revoke " .. t.label, function()
			ag.error = nil
			ag.req("revoke", {token_id = t.id}, function(res)
				log:info("accounts: agents: revoked " .. t.label)
				ag.answer(res)
			end)
		end)
	end
	back_button(w)
end
function M.agents_page(back)
	ag.back, ag.res, ag.token, ag.error, ag.shown = back, nil, nil, nil, nil
	ag.make, ag.account = nil, nil
	ag.req("list", {}, ag.answer)
	ag.draw()
end

-- [HEARTH_POST_API] **An account's agent tokens, by the Host** (user,
-- 2026-11-25: "to make the token for Claude as an admin without logging
-- in as Claude"): the Accounts page's Tokens..., for any account in any
-- app (a script posting to Hearth). A label and Make a token, in Builder
-- scope; the token shown once with its Copy; the account's tokens with
-- Revoke. The server checks that this is the Host.
ag.for_label = "script"
function ag.draw_for()
	local name = ag.account
	local w = open_page("agents", name .. "'s agent tokens", ag.back)
	local r = ag.res
	if ag.error then
		page_text(w, ag.error, WARN)
	end
	if not r then
		page_text(w, "Waiting for the server...")
		back_button(w)
		return
	end
	if ag.token then
		page_text(w, "For " .. name .. "'s tool or script, shown once: copy " ..
				"it now. If it leaks, revoke it on this page.", WARN)
		local e, fr = field(w, "Token", "beside", nil, ag.token)
		e.cursorPosition = 0
		ag.copy(fr, "token", ag.token)
		page_text(w, "It goes as the header Authorization: Bearer <token>.", DIM)
		button(w, "Done", function()
			ag.token = nil
			ag.draw()
		end, true)
		return
	end
	if not r.on then
		page_text(w, "Agent tokens are off on this server: none works until " ..
				"they are turned on in Accounts.", WARN)
	end
	page_text(w, "A token works as " .. name .. ", with " .. name ..
			"'s rights (Builder scope), for a tool or a script.", DIM)
	local label = field(w, "Label", false, function() end, ag.for_label)
	button(w, "Make a token", function()
		ag.for_label, ag.error = label:GetText(), nil
		own.guarded("A token lets a tool act as " .. name .. " here", ag.draw,
				function()
			ag.req("make", {account = name, scope = "builder",
					label = ag.for_label}, function(res)
				own.asked = nil
				ag.token = res.token
				log:info("accounts: agents: a token made for " .. name)
				ag.answer(res)
			end)
		end)
	end, true)
	if #r.tokens > 0 then
		page_text(w, name .. "'s agent tokens:")
	end
	for _, t in ipairs(r.tokens) do
		page_text(w, t.label .. " (" .. t.scope ..
				(t.signed_in and ", signed in" or "") .. "): made " .. t.made ..
				", last used " .. t.used, DIM)
		button(w, "Revoke " .. t.label, function()
			ag.error = nil
			ag.req("revoke", {account = name, token_id = t.id}, function(res)
				log:info("accounts: agents: revoked " .. t.label .. " of " .. name)
				ag.answer(res)
			end)
		end)
	end
	back_button(w)
end
function M.agent_tokens_page(name, back)
	ag.back, ag.res, ag.token, ag.error = back, nil, nil, nil
	ag.account = name
	ag.req("list", {account = name}, ag.answer)
	ag.draw()
end

-- A page of fields under the users page: a password for an account, or a
-- new account's name and password
local function ask_page(title, labels, on_done)
	local back = page_back
	local w = open_page("ask", title, function() users_page(back) end)
	local es = {}
	local secret = labels[#labels] == "Password"
	local function done()
		local v = {}
		for i, e in ipairs(es) do
			v[i] = e:GetText()
		end
		on_done(v[1], v[2])
		users_page(back)
	end
	for i, l in ipairs(labels) do
		es[i] = field(w, l, l == "Password" or secret and "beside", function()
			if es[i + 1] then
				es[i + 1]:SetFocus(true)
			else
				done()
			end
		end)
	end
	local r = row(w)
	button(r, "OK", done)
	button(r, "Back", go_back)
	es[1]:SetFocus(true)
end

-- simplified: every user on one page, with no scrolling; a server with
-- more users than fit the screen needs a list that scrolls
users_page = function(back)
	local w = open_page("users", "Accounts", back)
	-- What the last request came to, on a line that is always there so
	-- that the buttons under it do not move when it appears; an invite's
	-- code in a field, to copy
	local message = own.message or ""
	local code = message:match("^Invite code: (%w+)$")
	if code then
		local r = row(w)
		page_text(r, "Invite code", WARN):SetWordwrap(false)
		local e = r:CreateChild("LineEdit")
		e:SetStyleAuto()
		e.minHeight = 26
		e.minWidth = 120
		e.textCopyable = true
		e.textSelectable = true
		e:SetText(code)
		button(r, "Copy", function()
			own.copy(code, "Copied the invite code")
		end)
	else
		page_text(w, message ~= "" and message or " ", WARN).minHeight = 22
	end
	local u = own.users
	if not u then
		page_text(w, "Waiting for the server...")
		back_button(w)
		return
	end
	-- [STARPORT] 10g: admins that all log in by a Starport ID only are
	-- locked out while the Starport is away
	local admins, id_only_admins = 0, 0
	for _, user in ipairs(u.users) do
		for _, p in ipairs(user.privs) do
			if p == "admin" then
				admins = admins + 1
				if user.id_only == 1 then
					id_only_admins = id_only_admins + 1
				end
			end
		end
	end
	-- [TRUST_LADDER] A moderator's page has what does not change a login
	-- or the server
	local admin = u.level >= 40
	if admin and admins > 0 and id_only_admins == admins then
		page_text(w, "Every admin logs in only with a Starport ID. While the "..
				"Starport cannot be reached, nobody can manage this server. "..
				"Give an admin a local password (Password... on their row).",
				magic.Color(rgb("error")))
	end
	-- **The accounts, invites and bans** (user, 2026-09-30): a server's
	-- users are more than a phone's screen; they go into the page, which
	-- scrolls as one [STARPORT_LIST_FILL]
	local item_width = math.max(100, w.width - 32)
	local function item()
		local it = w:CreateChild("UIElement")
		it:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 2, 0, 2))
		it:SetFixedWidth(item_width)
		return it
	end
	-- [STARPORT] 10g: Starport IDs waiting for an admin
	for _, name in ipairs(u.approvals or {}) do
		local it = item()
		page_text(it, name .. ": a Starport ID waiting to be let in", WARN)
		local r = row(it)
		button(r, "Let in", function() own.admin("approve", name) end)
		button(r, "Turn away", function() own.admin("turn_away", name) end)
	end
	for _, user in ipairs(u.users) do
		local name, has = user.name, {}
		for _, p in ipairs(user.privs) do
			has[p] = true
		end
		-- The name over its buttons: five of them are a narrow window's
		-- width at the web client's scale
		local it = item()
		page_text(it, name .. " - " .. M.level_name(user.level) ..
				(user.here == 1 and " (here)" or "") ..
				(user.id_only == 1 and " (Starport ID only)" or "") ..
				(user.storage ~= "" and ", keeps " .. user.storage or ""))
		local r = row(it)
		local below = user.level < u.level
		if admin then
			button(r, has.admin and "Admin: yes" or "Admin: no", function()
				own.admin("priv", name, "admin", not has.admin)
			end)
			-- [KIT] Kit's edit rights, which an admin has anyway; a row of
			-- its own, the first is full on a narrow window
			if not has.admin then
				button(row(it), has.builder and "Builder: yes" or "Builder: no",
						function()
					own.admin("priv", name, "builder", not has.builder)
				end)
			end
		end
		if user.here == 1 and (admin or below) then
			button(r, "Kick", function() own.admin("kick", name) end)
		end
		if not has.admin and (admin or below) then
			button(r, "Ban...", function() ban_page(name, back) end)
		end
		-- [TRUST_LADDER] Each level below the viewer's, on a row of its own
		if below and user.level < 40 then
			local r2 = row(it)
			for _, lv in ipairs({10, 20, 30}) do
				-- "No longer" for the highest held only: it steps down one
				if lv < u.level and user.level < lv + 10 then
					local on = user.level >= lv
					button(r2, (on and "No longer a " or "Make a ") ..
							M.level_name(lv), function()
						own.admin("level", name,
								tostring(on and lv - 10 or lv))
					end)
				end
			end
		end
		if admin then
			button(r, "Password...", function()
				ask_page("A new password for " .. name, {"Password"},
						function(p)
					-- (asked of one's own account only)
					own.guarded("A new password changes how you log in",
							function() users_page(back) end, function()
						own.admin("password", name, p)
					end)
				end)
			end)
			-- [HEARTH_POST_API] its agent tokens; a row of its own, the
			-- first is full on a narrow window
			button(row(it), "Tokens...", function()
				M.agent_tokens_page(name, function() users_page(back) end)
			end):SetName("tokens " .. name)
			button(r, "Delete...", function()
				local w2 = open_page("ask", "Delete the account " .. name ..
						"? Their session ends.",
						function() users_page(back) end)
				local r2 = row(w2)
				button(r2, "Delete", function()
					own.admin("delete", name)
					users_page(back)
				end)
				button(r2, "Back", go_back)
			end)
		end
	end
	if #u.invites > 0 then
		page_text(item(), "Invites (each makes one account):")
	end
	for _, inv in ipairs(u.invites) do
		local r = row(item())
		page_text(r, inv.code .. "  (" .. inv.invite.by .. ")"):SetWordwrap(false)
		button(r, "Delete", function() own.admin("uninvite", inv.code) end)
	end
	-- [VANILLA_PUBLIC] 4: a ban is of the account, and of where it joined
	-- from while registration is open
	if #(u.bans or {}) > 0 then
		page_text(item(), "Banned:")
		for _, b in ipairs(u.bans) do
			local r = row(item())
			page_text(r, b.name .. (b.address ~= "" and
					"  (" .. b.address .. ")" or "")):SetWordwrap(false)
			button(r, "Unban", function() own.admin("unban", b.name) end)
		end
	end
	local r = row(w)
	if admin then
		button(r, "Add a user...", function()
			ask_page("Add a user", {"Name", "Password"},
					function(n, p) own.admin("add", n, p) end)
		end)
	end
	button(r, "New invite", function() own.admin("invite") end)
	local a = u.access
	if admin then button(w, a.open_registration == 1 and
			"Local accounts: anyone can make one" or
			"Local accounts: invite only", function()
		own.admin("setting", "open_registration", "", a.open_registration ~= 1)
	end) end
	-- [FP_ABUSE] 3: past the budget an app takes no more from an untrusted
	-- account
	if admin then
		page_text(w, "Storage: " .. (u.storage ~= "" and u.storage or
				"nothing kept") .. " of a budget of " .. u.budget_mb ..
				" MB for untrusted accounts")
		button(w, "Storage budget...", function()
			ask_page("The storage budget in MB", {"MB"},
					function(mb) own.admin("setting", "storage_budget", mb) end)
		end)
		-- [KIT_AGENTS] on by default; off, no agent token works. In every
		-- app: the Host makes tokens here ([HEARTH_POST_API])
		local mcp = (M.hello.agents or 0) >= 1
		button(w, (mcp and "Agents (MCP): " or "Agent tokens: ") ..
				(u.agents == 1 and "on, with the tokens made" or "off"),
				function()
			own.admin("setting", "agents", "", u.agents ~= 1)
		end)
		if mcp then
			-- [KIT_AGENT_NEXT_1] the agents' pictures by a client of the
			-- server's own, when theirs is not here
			button(w, u.camera == 1 and "Server camera (agents' pictures): "..
					"on" or "Server camera (agents' pictures): off", function()
				own.admin("setting", "server_camera", "", u.camera ~= 1)
			end)
		end
	end
	back_button(w)
end

-- A dropdown: its label, and the value, a red "?" for none
local function dropdown(parent, label, choices, current, on_choose)
	local l = page_text(parent, label)
	l:SetWordwrap(false)
	l:SetFixedWidth(130)
	return ui_utils.dropdown(parent, choices, current, on_choose,
			{width = 118, none = "?"})
end

-- A game's "Accounts...": the Server window at it
M.users_page = function(back)
	own.admin("list")
	M.server_window("accounts", back or function() end)
end

-- The Health page's readings (admin_pages.lua), the sidebar's too
local health = {}

--
-- **The Server window** ([SERVER_ADMIN_PAGE]; user, 2026-10-07): Starport's
-- window ([STARPORT_UI]) made builtin's. A sidebar of entries under grey
-- headers, each with a count of what waits on it; the page beside it,
-- scrolling inside the window, which keeps its size; under 544 px wide
-- the sidebar is a screen of its own ([STARPORT_UI_KEYS] for the keys).
-- Over them a fixed header row: the page's title and the × (draw_head).
-- builtin's entries are Mine / Account and an admin's Admin / Accounts,
-- the Starport panels (a server with starport_announce: never a Starport)
-- and Health. An app puts its own first:
--   accounts.server_menu = function(add)
--       add(header or nil, label, key, draw, count)
--   end
-- a header of the same name shared. Opened with on_close (a game's "My
-- account...") its header has the ×, Escape at a top page closes it, and
-- M.close_page() closes it too; without, it is the app's own UI.
-- M.server_open(title, back) is an app's page in it, M.server_show(key)
-- an entry, M.server_sidebar() the sidebar drawn again, M.frame the
-- window (for a game's hit tests).
--
M.server_menu = nil

local draw_head
local function show_sidebar()
	drop_page()
	sw.app_back = nil
	sw.sidebar.visible = true
	sw.view.visible = false
	draw_head()
end

local function close_back()
	server_close()
end

-- What Back does at a page's top: the sidebar on a narrow screen; closing
-- a window a game opened. Either is a page of the sidebar's, not nested
-- (server_head)
local function top_back()
	if sw.narrow then
		return show_sidebar
	end
	return sw.on_close and close_back or nil
end

server_entries = function()
	local list, by = {}, {}
	local function add(header, label, key, draw, count)
		local h = header or ""
		if not by[h] then
			by[h] = {header = header, items = {}}
			list[#list + 1] = by[h]
		end
		local items = by[h].items
		items[#items + 1] = {label = label, key = key, draw = draw,
			count = count}
	end
	if M.server_menu then
		M.server_menu(add)
	end
	add("Mine", "Account", "account", function()
		account_page(top_back())
	end)
	-- [ADMIN_NOTIFY] A Steward's or the Host's (the users list says so)
	if own.users and own.users.level >= 30 then
		add("Mine", "Pushes (ntfy)", "ntfy", function()
			if ntfy_state.ask then
				ntfy_page(top_back())
			else
				M.ntfy_page(top_back())
			end
		end)
	end
	if M.hello and M.hello["local"] == 1 then
		add("Mine", "Open to LAN", "lan", function()
			local w = M.server_open("Open to LAN")
			page_text(w, "Once it is open, players on the LAN find the " ..
					"server under LAN in their launcher's Servers. Until " ..
					"then, it listens on this computer only.")
			M.lan_row(w)
		end)
	end
	-- The users list arriving says a moderator or the admin (the server
	-- answers no one else); a moderator's is the Accounts page only
	if own.users then
		local admin = own.users.level >= 40
		add(admin and "Admin" or "Moderation", "Accounts", "accounts",
				function()
			own.admin("list")
			users_page(top_back())
		end, #(own.users.approvals or {}))
		if not admin then
			add("Moderation", "Statistics", "stats", function()
				own.admin("stats")
				stats_page(top_back())
			end)
		end
	end
	if own.users and own.users.level >= 40 then
		if M.hello.announce == 1 then
			for _, x in ipairs({{"Starports", "starports"},
					{"Listing", "listing"}, {"ID logins", "ids"}}) do
				add("Admin", x[1], x[2], function()
					M.starport_page(top_back(), x[2])
				end)
			end
		end
		add("Admin", "Statistics", "stats", function()
			own.admin("stats")
			stats_page(top_back())
		end)
		add("Admin", "Health", "health", function()
			M.health_page(top_back())
		end)
		-- [SERVE_UPDATE_ADMIN] Under util/serve_latest_release.sh only
		local u = health.update
		if type(u) == "table" then
			add("Admin", "Updates", "updates", function()
				updates_page(top_back())
			end, (u.ready or "") ~= "" and 1 or 0)
		end
	end
	return list
end

local function side_button(label, color, on_click)
	local b = sw.sidebar:CreateChild("Button")
	b:SetStyleAuto()
	b:SetFixedHeight(26)
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	t:SetText(label)
	t:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
	t.position = magic.IntVector2(8, 0)
	if color then
		t:SetColor(color)
	end
	magic.SubscribeToEvent(b, "Released", function() on_click() end)
end

-- simplified: a count is "any waiting", in the highlight colour; per-item
-- seen times are the upgrade
-- The header row's height, and the gap under it
local HEAD_H, HEAD_GAP = 36, 4
-- The height the sidebar's entries take, and the window's margins (and the
-- header row over it on a narrow window)
sidebar_need = function()
	local h, n = 16 + (sw.narrow and HEAD_H + HEAD_GAP or 0), 0
	for i = 0, sw.sidebar:GetNumChildren() - 1 do
		local c = sw.sidebar:GetChild(i)
		if c then
			h, n = h + c.height, n + 1
		end
	end
	return h + 2 * math.max(0, n - 1)
end

draw_sidebar = function()
	if not sw.frame then
		return
	end
	sw.sidebar:RemoveAllChildren()
	local labels = {}
	for _, sec in ipairs(server_entries()) do
		if sec.header then
			page_text(sw.sidebar, sec.header, DIM)
		end
		for _, e in ipairs(sec.items) do
			labels[#labels + 1] = e.label
			local count = tonumber(e.count) or 0
			side_button((e.key == sw.current and "> " or "") .. e.label ..
					(count > 0 and " (" .. count .. ")" or ""),
					count > 0 and WARN or nil, function()
				M.server_show(e.key)
			end)
		end
	end
	-- For a check: the scan does not see this window
	labels = table.concat(labels, ", ")
	if labels ~= sw.labels_logged then
		sw.labels_logged = labels
		log:info("server window: the sidebar " .. labels)
	end
	-- [SERVER_VERSION]: the server's Buildat and this client's, read-only
	-- fields to copy into a ticket
	local version, hash = buildat.version()
	for _, v in ipairs({{"Server", M.hello.version or "?"},
			{"This client", tostring(version) ..
				(hash and hash ~= "" and "-" .. hash or "")}}) do
		page_text(sw.sidebar, v[1], DIM)
		local e = sw.sidebar:CreateChild("LineEdit")
		e:SetStyleAuto()
		e:SetFixedHeight(22)
		e.editable = false
		e.textCopyable = true
		e.textSelectable = true
		-- Small enough for "0.6.75-ea7eb9e33-dirty" in the sidebar
		e.textElement:SetFontSize(9)
		e:SetText(v[2])
		e.cursorPosition = 0
		-- Once a window, for a check: the scan does not see this window
		if not sw.versions_logged then
			log:info("server window: " .. v[1] .. " Buildat " .. v[2])
		end
	end
	sw.versions_logged = true
	-- More entries than the window was made for (an admin's, with the
	-- users list): made again, the frame after
	if not sw.building and not sw.refit and sidebar_need() > sw.frame.height then
		sw.refit = true
		local sub
		sub = magic.SubscribeToEvent("Update", function()
			magic.UnsubscribeFromEvent("Update", sub)
			-- Closed meanwhile
			if not sw.refit then
				return
			end
			local key, on_close, on_exit = sw.current, sw.on_close, sw.on_exit
			server_close(true)
			M.server_window(key, on_close, on_exit)
		end)
	end
end
M.server_sidebar = function() draw_sidebar() end

-- `t` (a Text that does not wrap) showing `s`, cut with ".." at its end
-- to at most `w` wide
local function cut_text(t, s, w)
	t:SetText(s)
	while t.minWidth > w and s ~= "" do
		-- (a whole UTF-8 character off the end)
		local shorter = s:gsub("[%z\1-\127\192-\255][\128-\191]*$", "")
		if shorter == s then
			break
		end
		s = shorter
		t:SetText(s .. "..")
	end
end

-- **The header row** ([UI_SERVER_NARROW]; the user's pick, a window
-- manager's title bar): fixed atop the window, the page's title in it
-- rather than in the page that scrolls, and the × at its right with
-- nothing under it (it was over the page's top right). A narrow window's
-- page has "< Server" at its left, which shows the sidebar; a page under
-- another has "< <its parent>" instead, wide or narrow. On a wide window
-- the row is over the page only, beside the sidebar. The sidebar's own
-- (narrow) is "Server".
draw_head = function()
	local hd = sw.head
	if not hd then
		return
	end
	hd:RemoveAllChildren()
	local t = sw.trail or {}
	local cur = sw.view.visible and t[#t] or nil
	local back, label
	if cur and cur.back then
		back, label = cur.back, t[#t - 1] and t[#t - 1].title or "Back"
	elseif cur and sw.narrow then
		back, label = show_sidebar, "Server"
	end
	-- What is left of the row for the title: the rest less a gap each
	local room = sw.frame.width - 16 - (sw.narrow and 0 or 158)
	if back then
		local b = button(hd, "", back)
		cut_text(b:GetChild(0), "< " .. label, math.floor(room * 0.45))
		b:SetFixedWidth(b:GetChild(0).minWidth + 24)
		room = room - b.width - 4
	end
	local tt = hd:CreateChild("Text")
	tt:SetStyleAuto()
	tt:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
	local help = cur and cur.help
	local hb = help and button(hd, "Help", help)
	if hb then
		hb:SetFixedWidth(hb.minWidth)
		room = room - hb.width - 4
	end
	local close = sw.on_close and close_back or sw.on_exit
	if close then
		-- An app's own window: the × is its on_exit ([STARPORT_CLOSE]). An
		-- older client's ui_utils has no close_button: its close_glyph,
		-- kept at the window's corner, the row's end too
		local u = ui_utils.safe or ui_utils
		local x = (u.close_button or u.close_glyph)(hd, sw.frame,
				function() close() end)
		x:SetFixedSize(HEAD_H, HEAD_H)
		room = room - HEAD_H - 4
	end
	local title = cur and cur.title or "Server"
	cut_text(tt, title, room)
	tt:SetFixedWidth(math.max(0, room))
	-- What a check reads: the scan has the rectangles
	local said = (back and "< " .. label or "-") .. " | " .. title ..
			(close and " | ×" or "")
	if said ~= sw.head_said then
		sw.head_said = said
		log:info("server window: the header " .. said)
	end
end

-- The page shown is `key`'s, `title` its title: a page of the sidebar's
-- when `back` is what top_back() gives, else under the one shown before
-- (the trail goes back to `key` when it is on it, as a page drawn again)
-- and `on_back` is what its "< <parent>" does
server_head = function(key, title, back, on_back, help)
	local nested = back ~= nil and back ~= show_sidebar and back ~= close_back
	local t = nested and sw.trail or {}
	for i = #t, 1, -1 do
		if t[i].key == key then
			for j = #t, i, -1 do
				t[j] = nil
			end
			break
		end
	end
	t[#t + 1] = {key = key, title = title or "",
		back = nested and on_back or nil, help = help}
	sw.trail, sw.nested = t, nested
	draw_head()
end

local function build_frame()
	local root = magic.ui.root
	local f = page_window(880)
	sw.frame = f
	M.frame = f
	-- **Its size** ([UI_SERVER_NARROW]; the user: "On small screens, the
	-- server menu should take the entire screen or at least most of it"):
	-- on a phone either way up (the UI's root under 600 wide or 500 high)
	-- the screen less 4 each side; else up to 1000 wide (was 880: the
	-- Starport listing's rows were cut at the page's right; a line of text
	-- is some 115 characters, so no wider) and 90 % of the height (was 80).
	-- simplified: no safe-area insets (nothing in the client reads them);
	-- a notch's phone in landscape may cover a corner
	local small = root.width < 600 or root.height < 500
	local m = small and 4 or 8
	f:SetFixedWidth(small and root.width - 2 * m or
			math.min(1000, root.width - 2 * m))
	-- Narrow: the header row over the sidebar or the page, whichever is
	-- shown; wide: over the page only, the sidebar the window's height
	sw.narrow = f.width < 544
	f:SetLayout(sw.narrow and magic.LM_VERTICAL or magic.LM_HORIZONTAL,
			sw.narrow and HEAD_GAP or 8, magic.IntRect(8, 8, 8, 8))
	local function head(parent)
		sw.head = parent:CreateChild("UIElement")
		sw.head:SetLayout(magic.LM_HORIZONTAL, 4, magic.IntRect(0, 0, 0, 0))
		sw.head:SetFixedHeight(HEAD_H)
	end
	if sw.narrow then
		head(f)
	end
	sw.sidebar = f:CreateChild("UIElement")
	sw.sidebar:SetLayout(magic.LM_VERTICAL, 2, magic.IntRect(0, 0, 0, 0))
	sw.building = true
	draw_sidebar()
	sw.building = nil
	local h = math.max(small and root.height - 2 * m or
			math.floor(root.height * 0.9), sidebar_need())
	f:SetFixedHeight(h)
	-- **As tall as its sidebar** (user, 2026-10-09): on a phone turned or
	-- at a big UI size the entries ran off the screen's bottom. Taller
	-- than the screen, the client's fit (update_ui_fit) brings the UI's
	-- scale down for it, and the window takes the width that frees: the
	-- screen's shape at its height, less the margin. A scale does not
	-- change that shape, so the fit has nothing of its own to follow.
	if h > root.height - 2 * m then
		f:SetFixedWidth(math.max(f.width, math.floor((h + 2 * m) *
				root.width / root.height) - 2 * m))
	end
	local inner = f.width - 16
	sw.sidebar:SetFixedWidth(sw.narrow and inner or 150)
	local col = f
	if not sw.narrow then
		col = f:CreateChild("UIElement")
		col:SetLayout(magic.LM_VERTICAL, HEAD_GAP, magic.IntRect(0, 0, 0, 0))
		col:SetFixedWidth(inner - 150 - 8)
		head(col)
	end
	sw.view = col:CreateChild("ScrollView")
	sw.view:SetStyleAuto()
	sw.view:SetFixedWidth(sw.narrow and inner or inner - 150 - 8)
	sw.view.scrollBarsAutoVisible = true
	-- Less the vertical bar and a margin
	sw.width = sw.view.width - 24
	-- [STARPORT_UI_KEYS]: Up and Down in the sidebar or the page, Right
	-- and Left between them
	local columns = (ui_utils.safe or ui_utils).keyboard_columns
	columns(f, sw.sidebar, sw.view)
	if sw.narrow then
		sw.view.visible = false
	end
	draw_head()
end

-- The page's element in the window's right side, the last one gone
server_element = function()
	if sw.page then
		pcall(function() sw.page:Remove() end)
	end
	local p = sw.view:CreateChild("UIElement")
	p:SetLayout(magic.LM_VERTICAL, 8, magic.IntRect(4, 4, 8, 4))
	p:SetFixedWidth(sw.width)
	sw.view.contentElement = p
	sw.view.viewPosition = magic.IntVector2(0, 0)
	if sw.narrow then
		sw.sidebar.visible = false
		sw.view.visible = true
	end
	sw.page = p
	sw.app_back = nil
	return p
end

-- An app's page in the window, its title in the header row; `back`, a
-- step inside the app's page, is the header's "< <the page before>"
function M.server_open(title, back)
	drop_page()
	local w = server_element()
	sw.app_back = back or top_back()
	server_head(title, title, back, back)
	return w
end

-- The entry `key` shown; false if there is none (yet)
function M.server_show(key)
	for _, sec in ipairs(server_entries()) do
		for _, e in ipairs(sec.items) do
			if e.key == key then
				sw.current = key
				draw_sidebar()
				e.draw()
				-- What a check waits for
				log:info("server window: the page " .. key)
				return true
			end
		end
	end
	return false
end

function M.server_current()
	return sw.current
end

-- The window up at `key`, or the first entry. An admin's entries come
-- with the users list; one asked for before it is shown when it comes
-- on_exit: for an app whose own UI this is, what its × does (it does not
-- close the window), M.ask_exit where there is a launcher
-- [WEB_LOCKED_CLICKS_ACCOUNTS] **A window that wants clicks frees the
-- pointer**, as a game's pause menu does, for as long as it is up: the
-- ntfy question comes after a login, over a game whose mouse look is on
-- or turned on under it, and on the web a click with the pointer lock
-- held hit no button (the window closed as by a click off it). The cursor
-- shown, and on the web the lock let go; the window is one of
-- ui_utils.wants_clicks', so a game's mouse look (ui_utils', skeldat's)
-- neither turns nor pauses meanwhile and takes the pointer back after;
-- natively the cursor is hidden again as the window closes
local free_sub
local function free_pointer()
	local input = magic.input
	if sw.frame and (not input.mouseVisible or web and input:IsMouseLocked()) then
		sw.hid_cursor = sw.hid_cursor or not input.mouseVisible
		input:SetMouseVisible(true, "the Server window")
		if web then
			input:SetMouseMode(magic.MM_ABSOLUTE)
		end
	end
end

function M.server_window(key, on_close, on_exit)
	-- Before the frame: its sidebar has Close
	sw.on_close = on_close
	sw.on_exit = on_exit
	if not sw.frame then
		build_frame()
		local wants = (ui_utils.safe or ui_utils).wants_clicks
		wants(sw.frame)
		free_pointer()
		if not free_sub then
			free_sub = magic.SubscribeToEvent("Update", free_pointer)
		end
	end
	-- **A window a game opened shades the game** ([UI_MODAL_DIM]; a solid
	-- black border round it since 2026-10-07): told apart from the game's UI
	-- under it, which a click off it closes it over
	if on_close then
		-- Over the game's own windows (100)
		sw.frame.priority = 102
		local dim = (ui_utils.safe or ui_utils).dim_behind
		dim(sw.frame, "server window")
	end
	ask_hello()
	-- A game's instance asks for its hello just now: the page is drawn before
	-- it comes, and again then (My account's "Connect an agent..." is the
	-- hello's agents)
	if not M.hello.version then
		hello_redraw = function()
			if sw.frame and sw.current then
				log:info("accounts: the hello came: the page drawn again")
				M.server_show(sw.current)
			end
		end
	end
	if not own.users and not M.list_asked then
		M.list_asked = true
		own.admin("list")
	end
	if not M.server_show(key or sw.current or "") then
		sw.wanted = key
		M.server_show(server_entries()[1].items[1].key)
	end
end

-- A check's `event scan <label>` reads this window too
-- ([UI_SERVER_NARROW]): the stack's scan reads its top screen, which this
-- is not on. The window's own line, then ui_utils.scan_ui's under it.
magic.SubscribeToEvent("command_seq:scan", function(_, data)
	if not sw.frame then
		return
	end
	local u = ui_utils.safe or ui_utils
	local label = (data:GetString("Param") or ""):match("^%d*%s*(%S+)") or
			"scan"
	local at = sw.frame.screenPosition
	local out = {string.format("scan %s: server window at %d,%d size %dx%d",
			label, u.scan_pixels(at.x, at.y, sw.frame.width, sw.frame.height))}
	u.scan_ui(label, sw.frame, 1, out)
	log:info(table.concat(out, "\n"))
end)

-- silent: not going back to what opened it (the game closes it itself)
server_close = function(silent)
	drop_page()
	local on_close = sw.on_close
	if sw.frame then
		sw.frame:Remove()
		log:info("server window: closed")
	end
	if sw.help then
		sw.help:Remove()
	end
	if sw.hid_cursor and not web then
		magic.input:SetMouseVisible(false, "the Server window closed")
	end
	sw = {}
	M.frame = nil
	if on_close and not silent then
		on_close()
	end
end
M.server_close = function(silent) server_close(silent) end

-- **A click off a window a game opened closes it** (user, 2026-10-07),
-- as Close does; not a click on its dropdown or its help. On the
-- release, pressed off as well, so that the click that opened it does not
-- count. The app's own window (Starport's) stays.
local pressed_off = false
local function off_window()
	if not (sw.frame and sw.on_close) then
		return false
	end
	local sc = magic.ui.scale or 1
	local m = magic.input:GetMousePosition()
	local ux, uy = m.x / sc, m.y / sc
	for _, el in ipairs({sw.frame, sw.help or false}) do
		if el then
			local p, sz = el.screenPosition, el.size
			if ux >= p.x and uy >= p.y and ux < p.x + sz.x and
					uy < p.y + sz.y then
				return false
			end
		end
	end
	return true
end
magic.SubscribeToEvent("MouseButtonDown", function()
	-- A press off a dropdown's popup closes only that
	pressed_off = not ui_utils.dropdown_open() and off_window()
end)
magic.SubscribeToEvent("MouseButtonUp", function()
	if pressed_off and off_window() then
		server_close()
	end
	pressed_off = false
end)

-- Back from where the window or a page is, as a Back button: for a game's
-- Esc. False at the top of a window that is the app's own.
M.back = function()
	if ui_utils.dropdown_open() then
		return true
	end
	if M.page and page_back then
		go_back()
		return true
	end
	if sw.frame then
		if sw.app_back then
			sw.app_back()
			return true
		end
		if sw.narrow and sw.view.visible then
			show_sidebar()
			return true
		end
		if sw.on_close then
			server_close()
			return true
		end
	end
	return false
end

--
-- **The chat console** ([CHAT_CONSOLE]): the chat as a page of its own, a
-- log that scrolls and a line to type in, for a touchscreen, where there
-- is no key to open a game's chat line, and for reading back. The game
-- hands it every line with chat_add() and sets chat_send(text).
--
M.chat_lines = {}
M.chat_send = nil
local CHAT_KEEP = 200
-- **Chats by channel** ([FP_GROUP_CHAT]): an app with more than one sets
-- chat_channels() -> {{key =, label =}, ...} (keys are strings), the
-- first the default;
-- chat_add(line, key) files a line under a key, and chat_send(text, key)
-- gets the picked one. A channel not shown counts its new lines. With
-- none set, one chat (vanilla's): the key is nil.
M.chat_channels = nil
local chat_by = {}
local chat_unread = {}
-- The open page's dropdown labels made again, its popup reading them
local chat_relabel = nil
-- The picked channel, kept per server; the first when it is gone
local function chat_channel()
	local list = M.chat_channels and M.chat_channels() or {}
	if #list == 0 then
		return nil, list
	end
	local saved = buildat.storage_read("chat_channel")
	for _, c in ipairs(list) do
		if c.key == saved then
			return c.key, list
		end
	end
	return list[1].key, list
end

local function chat_row(text)
	local t = chat_list:CreateChild("Text")
	t:SetStyleAuto()
	t:SetWordwrap(true)
	t:SetFixedWidth(chat_width)
	t:SetText(text)
	chat_list:AddItem(t)
end

local function chat_to_end()
	chat_list.viewPosition = magic.IntVector2(0, 1000000)
end

-- The channel the chat page shows, nil with none
function M.chat_shown()
	return (chat_channel())
end

-- old: a line from before (a login's backlog), not counted as new
function M.chat_add(line, key, old)
	local lines = M.chat_lines
	if key ~= nil then
		chat_by[key] = chat_by[key] or {}
		lines = chat_by[key]
	end
	lines[#lines + 1] = line
	while #lines > CHAT_KEEP do
		table.remove(lines, 1)
	end
	local shown = chat_channel()
	if key ~= shown then
		if not old then
			chat_unread[key] = (chat_unread[key] or 0) + 1
			if chat_list and page_kind == "chat" and chat_relabel then
				chat_relabel()
			end
		end
	elseif chat_list then
		chat_row(line)
		chat_to_end()
	end
end

-- [CHAT_FIELD_TOUCH]: the screen's top half, as Luanti's chat console. A
-- keyboard over more than the lower half (a phone on its side) has the
-- field row first, with no title; the page is made again as the screen or
-- the keyboard changes, the field's text kept.
-- again: made again in place (the screen's size), the field keeping its
-- focus and taking text at once
function M.chat_page(back, draft, again)
	local key, list = chat_channel()
	chat_relabel = nil
	local root = magic.ui.root
	local rw, rh = root.width, root.height
	local tall = buildat.keyboard_height() > rh / 2
	local w = open_page("chat", not tall and "Chat" or nil, back, nil, nil, true)
	local e
	local function field_row()
		local r = row(w)
		e = r:CreateChild("LineEdit")
		e:SetStyleAuto()
		e.minHeight = 28
		e.textCopyable = true
		e.textSelectable = true
		e:SetText(draft or "")
		local function send()
			local text = e:GetText()
			if text ~= "" and M.chat_send then
				M.chat_send(text, key)
			end
			e:SetText("")
		end
		magic.SubscribeToEvent(e, "TextFinished", send)
		local b = button(r, "Send", send)
		b:SetFixedWidth(b.minWidth)
	end
	if tall then
		field_row()
	end
	chat_width = math.max(100, w.width - 32 - 28)
	if key ~= nil then
		chat_unread[key] = nil
		-- "name" or "name: 3 new"; a name twice gets its key. Made again
		-- in place as lines come, so the popup reads the counts as they are
		local labels, by_label = {}, {}
		chat_relabel = function()
			local seen = {}
			for k in pairs(by_label) do
				by_label[k] = nil
			end
			for i, c in ipairs(list) do
				local l = c.label
				if seen[l] then
					l = l .. " #" .. tostring(c.key)
				end
				seen[c.label] = true
				local n = chat_unread[c.key]
				l = l .. (n and n > 0 and (": " .. n .. " new") or "")
				labels[i] = l
				by_label[l] = c.key
				if c.key == key then
					labels.current = l
				end
			end
		end
		chat_relabel()
		local b = dropdown(row(w), "Chat in", labels, labels.current,
				function(l)
			buildat.storage_write("chat_channel", by_label[l])
			M.chat_page(back, e and e:GetText())
		end)
		b:SetFixedWidth(math.max(118, math.min(300, w.width - 180)))
	end
	chat_list = w:CreateChild("ListView")
	chat_list:SetStyleAuto()
	chat_list:SetFixedHeight(40)
	for _, line in ipairs(key == nil and M.chat_lines or chat_by[key] or {}) do
		chat_row(line)
	end
	if not tall then
		field_row()
	end
	if M.chat_people then
		button(w, "People...", function()
			local text = e:GetText()
			M.chat_people_page(function() M.chat_page(back, text) end)
		end)
	end
	button(w, "Back", go_back)
	-- The log takes what the rest leaves of half the screen (8 above it)
	chat_list:SetFixedHeight(math.max(40, 40 + math.floor(rh / 2) - 8 - w.height))
	chat_to_end()
	-- Focused, but taking no text until the page's first frame: the key
	-- press that opened it (T) brings its letter after it, in the same
	-- frame ([CHAT_OPEN_KEY_TYPED]). Not when made again: a read-only
	-- field for a frame takes a phone's keyboard down, and it does not
	-- come back without a tap ([TOUCH_CHAT_KEYBOARD])
	e.editable = again and true or false
	e:SetFocus(true)
	local sub, told
	sub = magic.SubscribeToEvent("Update", function()
		if M.page ~= w then
			magic.UnsubscribeFromEvent("Update", sub)
			return
		end
		e.editable = true
		-- Where it is, a frame on, for a check
		if not told then
			told = true
			log:info(string.format("chat page: y %d to %d of %d, the field row %s",
					w.screenPosition.y, w.screenPosition.y + w.height, rh,
					tall and "first" or "last"))
		end
		if root.width ~= rw or root.height ~= rh or
				(buildat.keyboard_height() > root.height / 2) ~= tall then
			magic.UnsubscribeFromEvent("Update", sub)
			M.chat_page(back, e:GetText(), true)
		end
	end)
end

-- **The chat's people** ([CHAT_PEOPLE_BUTTON]): the console's People...
-- page, filled by chat_people(w), which builtin/chat's attach() sets (nil
-- in an app without it: no button); its Back is the console again, the
-- line being typed kept
M.chat_people = nil
function M.chat_people_page(back)
	local w = open_page("chat_people", "Chat: people", back)
	M.chat_people(w)
	button(w, "Back", go_back)
	log:info("chat: the people shown")
end
-- Drawn again if it is up, for the chat's news
function M.chat_people_redraw()
	if page_kind == "chat_people" then
		M.chat_people_page(page_back)
	end
end

-- **Invite friends** ([KIT_INVITE_LINK]; the server's side invite_link.h):
-- the link whoever opens is in the game by with a name alone, as text and
-- as a QR code for a phone's camera; the owner's, a Steward's and the
-- Host's. inv.info: the server's last answer, nil for anybody else.

-- The link's start: the address this client joined by, or, by this
-- machine's own, the server's on the LAN; nil without one
function own.invite_base(address, tls, lan)
	local host = address:gsub("^%a+://", "")
	if address:match("^pipe:") or host:match("^localhost%f[:/%z]") or
			host:match("^127%.") or host:match("^%[::1%]") then
		address, tls = lan, false
	end
	return address ~= "" and own.mcp_url(address, tls):gsub(
			"/api/v1/mcp$", "") or nil
end
for _, c in ipairs({{"127.0.0.1:29301", false, "http://192.168.1.5:29301"},
		{"localhost:29301", false, "http://192.168.1.5:29301"},
		{"pipe:x", false, "http://192.168.1.5:29301"},
		{"wb.example.org:443", true, "https://wb.example.org"},
		{"localhost.example.org:80", false, "http://localhost.example.org:80"},
		{"192.168.1.9:29301", false, "http://192.168.1.9:29301"}}) do
	local got = own.invite_base(c[1], c[2], "192.168.1.5:29301")
	assert(got == c[3], got)
end

function inv.ask(op, name)
	buildat.send_packet("accounts:invite_link", require(
			"buildat/extension/network").write_json({op = op, name = name}))
end

function own.invite_page(back)
	local w = open_page("invite", "Invite friends", back, 460)
	local i = inv.info
	-- [TAB_HOST] i.tab: the server is in this page, and the link leads to it
	-- by that id; the page turns the hosting on, asked in its own panel
	local st = i.tab and buildat.tab_host("state")
	local base = i.tab and (st and st.base or "") or own.invite_base(buildat.server_address() or
			"", buildat.connection_encrypted(), i.lan)
	if st then
		local t = page_text(w, st.on and st.text or st.text ~= "" and st.text or
				"Friends can play this game with you, from a phone, a tablet " ..
				"or a computer of theirs, while it is open in this tab.")
		-- How it stands and who is in, as they change
		local sub
		local asked = buildat.get_time_us()
		sub = magic.SubscribeToEvent("Update", function()
			if M.page ~= w then
				magic.UnsubscribeFromEvent("Update", sub)
				return
			end
			local now = buildat.tab_host("state")
			if now and now.on ~= st.on then
				own.invite_page(page_back)
			elseif now and now.on and now.text ~= st.text then
				st = now
				t:SetText(now.text)
			end
			if buildat.get_time_us() - asked > 2000000 then
				asked = buildat.get_time_us()
				inv.ask("get")
			end
		end)
		-- (a link made as it is first on: "End the link" is Stop here)
		if st.on and i.secret == "" and not inv.making then
			inv.making = true
			inv.ask("new")
		end
	end
	local q
	if st and not st.on then
		button(w, "Let friends join...", function()
			buildat.tab_host("ask")
		end, true)
	elseif st and i.secret == "" then
		page_text(w, "Making the link...", DIM)
	elseif i.here_only then
		page_text(w, "Only this computer reaches this game now. Open it to " ..
				"your network (the LAN), and those in it can join:")
		if i.owner then
			M.lan_row(w)
		else
			page_text(w, "\"Open to LAN\" is in the game's own window on " ..
					"this computer.", WARN)
		end
	elseif not base then
		page_text(w, "This computer is on no network: nobody else reaches " ..
				"this game.", WARN)
	elseif i.secret == "" then
		page_text(w, "Whoever opens the link plays along from a phone, a " ..
				"tablet or a computer: they give a name, and need no account " ..
				"or password. They play; they cannot edit.")
		button(w, "Make an invite link", function() inv.ask("new") end, true)
	else
		local link = i.tab and base .. "#tab=" .. i.tab .. "." .. i.secret or
				base .. "/#invite=" .. i.secret
		page_text(w, "Whoever has this link can join and play, with a " ..
				"name alone:")
		-- (its secret lets anybody in: not for the game's scripts to read)
		local e = own.edit(w, true)
		e.minHeight = 28
		e.textCopyable = true
		e:SetText(link)
		e.cursorPosition = 0
		button(w, "Copy", function()
			own.copy(link, "Copied the invite link")
			log:info("accounts: the invite link copied")
		end)
		if st and st.share then
			button(w, "Share...", function() buildat.tab_host("share") end)
		end
		-- (in the place of what is below it: a phone has room for one)
		button(w, inv.qr and "Hide QR code" or "Show QR code", function()
			inv.qr = not inv.qr
			own.invite_page(page_back)
		end)
		q = inv.qr and qr_image(w, link, math.min(w.width - 32,
				magic.ui.root.height - (st and 420 or 360)))
		if q then
			q:SetAlignment(magic.HA_CENTER, magic.VA_TOP)
		else
			local r = row(w)
			button(r, "New link", function() inv.ask("new") end)
			button(r, st and "Stop" or "End the link", function()
				if st then
					buildat.tab_host("stop")
				else
					inv.ask("end")
				end
			end)
			page_text(w, st and "New link ends this one, but those in the " ..
					"game stay; Stop takes everybody out." or
					"Either one ends this link and forgets those who are not " ..
					"in the game now.", DIM)
		end
	end
	-- Those who joined by a link, each with a way out; four at a time
	if #i.guests > 0 and not q then
		if i.secret ~= "" then
			page_text(w, "Somebody removed can come back until the link is " ..
					"a new one.", DIM)
		end
		local list = w:CreateChild("ListView")
		list:SetStyleAuto()
		list:SetFixedHeight(30 * math.min(#i.guests, 4) + 4)
		for _, g in ipairs(i.guests) do
			local r = row(list)
			list:AddItem(r)
			r:SetFixedWidth(w.width - 32 - 28)
			page_text(r, g.name .. (g.here and "" or " (not here)"))
					:SetWordwrap(false)
			local b = button(r, "Remove", function()
				inv.ask("remove", g.name)
			end)
			b:SetFixedWidth(b.minWidth)
			b:SetName("remove " .. g.name)
		end
	end
	back_button(w)
	log:info("accounts: the invite page: " .. (i.here_only and
			"this computer only" or i.secret == "" and "no link" or
			"a link at " .. tostring(base)) .. ", " .. #i.guests .. " guests")
end

-- Whether this player may invite (known once the server has answered)
function M.can_invite()
	return inv.info ~= nil
end

-- The invite page, who is in now asked for it
function M.open_invite(back)
	inv.qr = false
	own.invite_page(back)
	inv.ask("get")
end

-- "Invite friends..." in an app's pause menu, for those the server answers
-- simplified: asked once, as the menu is made; one who becomes a Steward
-- has it from the next join on
function M.add_invite_item(menu)
	buildat.sub_packet("accounts:invite_link", function(data)
		local had, same = inv.info, inv.data == data
		inv.data = data
		inv.info = buildat.parse_json(data)
		inv.making = inv.info.secret == "" and inv.making or nil
		if not had then
			menu.refresh()
		elseif page_kind == "invite" and not (same and inv.info.tab) then
			own.invite_page(page_back)
		end
	end)
	menu.add(function()
		return inv.info and "Invite friends..." or nil
	end, function()
		menu.hold(go_back)
		M.open_invite(function() menu.back() end)
	end, {order = 10, page = true})
	inv.ask("get")
end

-- [ACCOUNT_BUTTON]: a way into the account page the app does not have to
-- place. Drawn in a corner once joined, unless the app has its own entry and
-- turned it off. Aitta and Hearth, which place none, reach their accounts by
-- it. An admin goes on from account_page's "Accounts..." (users_page).
function M.no_account_button()
	account_button_off = true
	if account_button then
		account_button:Remove()
		account_button = nil
	end
end

show_account_button = function()
	if account_button_off or account_button then
		return
	end
	local b = magic.ui.root:CreateChild("Button")
	-- Its own style, like page_window, for a game whose root has none
	b.defaultStyle = magic.cache:GetResource("XMLFile",
			"ui_utils/res/style.xml")
	b:SetStyleAuto()
	b.minHeight = 28
	b.priority = 100
	b:SetFocusMode(magic.FM_FOCUSABLE)
	local t = b:CreateChild("Text")
	t:SetStyleAuto()
	-- "Server": it opens the Server window (user, 2026-10-07)
	t:SetText("Server")
	t:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	b:SetFixedWidth(t.width + 24)
	b:SetAlignment(magic.HA_RIGHT, magic.VA_TOP)
	b:SetPosition(-8, 8)
	-- ui_utils' notices go under it ([KIT_EDIT_NOTICE_SERVER])
	b:SetName("accounts: server button")
	magic.SubscribeToEvent(b, "Released", function()
		-- Closing the window is all; the app's own UI is under it
		M.server_window("account", function() end)
	end)
	account_button = b
end

-- The join: the server's hello brings the dialog, or the scripted login
function M.start(o)
	opts = o or {}
	hello_asked = true
	buildat.sub_packet("accounts:hello", on_hello)
	buildat.sub_packet("accounts:login_result", on_login_result)
	buildat.send_packet("accounts:get_hello", "")
end

-- The Server window's pages Starport, Health, Statistics and Updates
-- (admin_pages.lua), last: a script runs held packets at its end
do
	local ok, err, install = buildat.run_script_file("accounts/admin_pages.lua")
	assert(ok and type(install) == "function", "accounts: admin_pages.lua: " ..
			tostring(err))
	starport_page, sp_panel, health_page, health_capture, updates_page,
			stats_page = install({
		own = own,
		admin_public_address = admin_public_address,
		back_button = back_button, button = button, DIM = DIM,
		draw_sidebar = draw_sidebar, dropdown = dropdown, field = field,
		health = health, log = log, M = M, magic = magic,
		open_page = open_page, page_text = page_text,
		page_window = page_window, rgb = rgb, row = row, ui_utils = ui_utils,
		WARN = WARN,
		page = function() return page_kind, page_back end,
		sw = function() return sw end})
end

return M
-- vim: set noet ts=4 sw=4:
