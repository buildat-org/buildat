-- Buildat: apps/workbench/main/client_lua/join.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [WORKBENCH_PROJECTS] Every join logs in first, through
-- builtin/accounts (skeldat's join.lua): an admin then gets Manage (no
-- project running), the rest the wait for the project. [WB_LAN] The
-- launcher's own user without the dialog; the account is the pause menu's
-- My account..., not a corner button
local ui_utils = require("buildat/extension/ui_utils")
local _, err, accounts = buildat.run_script_file("accounts/accounts.lua")
if type(accounts) ~= "table" then
	error("workbench: could not load accounts.lua: " .. tostring(err))
end
-- On the web, back in by itself when a phone's browser dropped the
-- connection in the background (user, 2026-12-26)
buildat.set_reload_on_return(true)
-- [WEB_LOAD_TIDY] The join's loading screen on until the game is whole
-- (init.lua's), or accounts asks something
if ui_utils.load_cover then -- (an older client's none)
	ui_utils.load_cover()
end
accounts.no_account_button()
accounts.start({title = "Workbench", local_login = true})
-- vim: set noet ts=4 sw=4:
