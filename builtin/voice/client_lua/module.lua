-- Buildat: builtin/voice/client_lua/module.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [VOICE_CHAT] builtin/voice's client half (api.h says what voice chat is).
-- The server starts it on a peer it placed with voice on. Each frame it
-- hands the server what the microphone took (buildat.voice.poll(): frames
-- only while the user talks, src/lua_bindings/voice.cpp), and each
-- voice:down to the speaker's stream at the listener's own volume for them.
-- Shown: who is talking (top left, the speakers this player hears, and
-- this player while they talk), and a Voice section in the game's settings
-- window: the preference, each person heard muted or at a volume of this
-- player's own, and a moderator's mute for everyone.
--   local voice = require("buildat/module/voice")
--   voice.talking -> {name = true}: who talks now, as this player hears
-- The checks' drive: event voice mute|unmute|admin_mute|admin_unmute <name>,
-- event voice volume <name> <dB>.
-- simplified: a person's mute and volume last the connection, by peer
local magic = require("buildat/extension/urho3d")
local network = require("buildat/extension/network")
local log = buildat.Logger("voice")

local M = {state = {}, names = {}, talking = {}}
local voice = buildat.voice
if not voice then
	-- A client from before voice chat
	return M
end
local muted, volume_db = {}, {}
local pref = nil
local me_talking = false
local label = nil
local VOLUMES = {{"-12 dB", -12}, {"-6 dB", -6}, {"Normal", 0}, {"+6 dB", 6}}

local function hello()
	pref = buildat.get_preference("voice_chat") or "listen"
	buildat.send_packet("voice:hello",
			network.write_json({listen = pref ~= "off"}))
end
hello()

local function draw()
	if not label then
		label = magic.ui.root:CreateChild("Text")
		label:SetFont(magic.cache:GetResource("Font", buildat.font_sans), 15)
		label:SetAlignment(magic.HA_LEFT, magic.VA_TOP)
		label:SetPosition(12, 48)
		label:SetTextEffect(magic.TE_SHADOW)
		label.priority = 80
	end
	local lines = {}
	if M.state.on and M.state.muted then
		lines[#lines + 1] = "Voice: a moderator has muted you"
	elseif M.state.on and me_talking then
		lines[#lines + 1] = "You are talking"
	end
	local names = {}
	for peer in pairs(M.talking) do
		if not muted[peer] then
			names[#names + 1] = M.names[peer] or "?"
		end
	end
	table.sort(names)
	for _, n in ipairs(names) do
		lines[#lines + 1] = "Talking: " .. n
	end
	label:SetText(table.concat(lines, "\n"))
end

local function peer_named(name)
	for peer, n in pairs(M.names) do
		if n == name then
			return peer
		end
	end
end

-- The listener's own mute: the server stops sending that speaker
function M.mute(peer, on)
	muted[peer] = on or nil
	buildat.send_packet("voice:mute", network.write_json(
			{peer = peer, mute = on == true}))
	log:info("voice: " .. (M.names[peer] or "?") ..
			(on and " muted here" or " unmuted here"))
	draw()
end

function M.admin_mute(name, on)
	buildat.send_packet("voice:admin_mute", network.write_json(
			{name = name, mute = on == true}))
end

buildat.sub_packet("voice:state", function(data)
	local s = buildat.parse_json(data)
	if type(s) ~= "table" then
		return
	end
	local was = M.state.on
	M.state = s
	log:info("voice: " .. (s.on and "on, " .. tostring(s.channel) ..
			", range " .. tostring(s.range) or "off") ..
			(s.muted and ", muted by a moderator" or ""))
	if was and not s.on then
		-- The game's voice off here: the microphone closed
		voice.close()
	end
	draw()
end)

buildat.sub_packet("voice:who", function(data)
	local w = buildat.parse_json(data)
	if type(w) ~= "table" or type(w.peer) ~= "number" then
		return
	end
	M.names[w.peer] = tostring(w.name or "?"):sub(1, 64)
	M.talking[w.peer] = w.talking == true or nil
	log:verbose("voice: " .. M.names[w.peer] ..
			(w.talking and " talking" or " stopped"))
	draw()
end)

buildat.sub_packet("voice:down", function(data)
	if #data < 6 then
		return
	end
	local a, b, c, d = data:byte(1, 4)
	local peer = a + b * 256 + c * 65536 + d * 16777216
	if muted[peer] then
		return
	end
	voice.play(peer, M.names[peer] or "?", data,
			10 ^ ((volume_db[peer] or 0) / 20))
end)

local checked_us = 0
magic.SubscribeToEvent("Update", function()
	local now = buildat.get_time_us()
	if now - checked_us > 1000000 then
		checked_us = now
		if (buildat.get_preference("voice_chat") or "listen") ~= pref then
			hello()
		end
	end
	if not M.state.on or M.state.muted then
		return
	end
	-- (the microphone's 20 ms frames go on where the game idles)
	if buildat.redraw then
		buildat.redraw(now + 20000)
	end
	local frames, talking = voice.poll()
	for _, f in ipairs(frames or {}) do
		buildat.send_packet("voice:up", f)
	end
	if talking ~= me_talking then
		me_talking = talking
		draw()
	end
end)

local PREF_SHOWN = {off = "Off", listen = "Listen only",
	push_to_talk = "Push to talk", open_mic = "Open microphone"}
buildat.add_game_settings_section("voice", {title = "Voice", draw =
		function(w, ui)
	ui.text("Voice chat: " .. (PREF_SHOWN[pref] or tostring(pref)) ..
			" (Sound, above). Push to talk is the client's voice key " ..
			"(Keys).", "dim")
	if not M.state.on then
		ui.text("This game has voice off here.", "dim")
	end
	local peers = {}
	for peer in pairs(M.names) do
		peers[#peers + 1] = peer
	end
	table.sort(peers, function(x, y) return M.names[x] < M.names[y] end)
	if #peers == 0 then
		ui.text("Nobody has talked to you yet.", "dim")
	end
	for _, peer in ipairs(peers) do
		local name = M.names[peer]
		ui.toggle("Mute " .. name, muted[peer] == true, function(on)
			M.mute(peer, on)
		end)
		ui.dropdown(name .. "'s volume", VOLUMES, volume_db[peer] or 0,
				function(v) volume_db[peer] = v end)
		if M.state.moderator then
			ui.button("Mute " .. name .. " for everyone", function()
				M.admin_mute(name, true)
			end)
		end
	end
end})

magic.SubscribeToEvent("command_seq:voice", function(_, data)
	local verb, name, rest = data:GetString("Param"):match(
			"^(%S+)%s+(%S+)%s*(.*)$")
	local peer = name and peer_named(name)
	if verb == "admin_mute" or verb == "admin_unmute" then
		M.admin_mute(name, verb == "admin_mute")
	elseif not peer then
		log:warning("voice: drive: no speaker " .. tostring(name) .. " heard")
	elseif verb == "mute" or verb == "unmute" then
		M.mute(peer, verb == "mute")
	elseif verb == "volume" and tonumber(rest) then
		volume_db[peer] = tonumber(rest)
		log:info("voice: " .. name .. " at " .. rest .. " dB here")
	end
end)

return M
-- vim: set noet ts=4 sw=4:
