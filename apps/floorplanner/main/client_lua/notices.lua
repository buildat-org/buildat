-- Buildat: apps/floorplanner/main/client_lua/notices.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_NOTICES] **Notices**: what the user's own actions came to, as toasts
-- at the world's top, newest first, apart from the chat (init.lua's lines
-- at the lower left): in the touch shell's world rect (the first beside
-- the corner button); on the desktop centred under the toolbar, or under
-- the Layouts or Circuits window there. Coloured by kind: a refusal or an
-- error red, a warning orange, an edit light blue with Undo, the rest
-- white. The API:
--   doc.notice(text, kind)  (init.lua's) kind "error", "warn" or nil
--   N.edit(text, can_undo, merge, warns)  an edit of the user's (the
--       editor's doc.on_edit); merge: its undo entry's merge tag (the
--       movement keys' nudges: the newest toast's text replaced); warns:
--       the electrical warnings it brought (E.elec_new_warnings): the toast
--       orange, the first named, with Not now (E.elec_hide)
--   N.over(x, y)  whether a point (UI units) is on a toast's button
-- **Freshness** (the user: "During fast editing, 20s is about the same as
-- never disappearing. But also you might need 20s to actually read and
-- understand them"): each toast is one action of the user's. The newest is
-- at full strength with a short flash; an action more dims it; it goes
-- N.seconds (20) after it came or ACTIONS actions later. A refusal stays at full
-- strength until the next action, its time counted from then. Others'
-- edits make no toast and dim none. Undo on the newest toast only, while
-- editing (it undoes the newest edit). In Electrical, "n warnings" (the
-- ones not hidden by Not now) heads the toasts and opens the Warnings list.
-- A long line wraps; a toast past the world's bottom (touch) is not shown.
return function(A)
local S, E, M, magic, log, panel = A.S, A.E, A.M, A.magic, A.log, A.panel
local N = {list = {}, acts = 0, seconds = 20}
M.notices = N
local ACTIONS = 3
local FLASH_US = 600000
local DIM, FULL = 0.45, 0.92
local COLORS = {error = magic.Color(1, 0.45, 0.45), warn = magic.Color(1, 0.6, 0.3),
	edit = magic.Color(0.6, 0.85, 1), info = magic.Color(1, 1, 1)}
-- (the window's background tinted, back to white over FLASH_US)
local TINTS = {error = {1, 0.3, 0.3}, warn = {1, 0.55, 0.15},
	edit = {0.35, 0.65, 1}, info = {1, 0.9, 0.45}}

local function gone(n, why)
	n.w:Remove()
	log:info("fp notice gone (" .. why .. "): " .. n.text)
	N.at = nil
end

-- One action more: the newest dims (a refusal's time starts), those
-- ACTIONS actions old go
local function act(now)
	N.acts = N.acts + 1
	local keep = {}
	for _, n in ipairs(N.list) do
		if N.acts - n.act >= ACTIONS then
			gone(n, "actions")
		else
			if n.act == N.acts - 1 then
				if n.kind == "error" then
					n.t = now
				end
				n.w.opacity = DIM
				n.w.color = magic.Color(1, 1, 1)
			end
			keep[#keep + 1] = n
		end
	end
	N.list = keep
end

local function button(w, text, name, f)
	local b = panel.button(w, text, f)
	b:SetName(name)
	return b
end

-- A toast: lines (one or two), its kind's colour; nil while the editor is
-- not up (init.lua then shows it among the chat's lines)
local function add(lines, kind, merge)
	if S.suspended or not E.doc then
		return nil
	end
	local now = buildat.get_time_us()
	local top = N.list[1]
	-- (the same again, or the nudges' merged edit: the newest, flashed again)
	if top and top.act == N.acts and top.kind == kind and (merge and top.merge == merge or
			not merge and top.text == table.concat(lines, " / ")) then
		top.lines, top.text, top.t, top.t0, top.flashed, N.at = lines,
				table.concat(lines, " / "), now, now, nil, nil
		log:info("fp notice: " .. kind .. ": " .. top.text)
		return top
	end
	act(now)
	local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0, true)
	w:SetName("fp: notice")
	w:SetVar("FollowsRoot", "1")
	w.priority = 40
	w.visible = false
	w.opacity = FULL
	-- (a click on it is what is under it's, but on its buttons)
	w.enabled = false
	local col = panel.column(w)
	col.verticalAlignment = magic.VA_CENTER
	local n = {w = w, kind = kind, lines = lines, text = table.concat(lines, " / "),
		labels = {}, act = N.acts, t = now, t0 = now, merge = merge, new = true}
	for i in ipairs(lines) do
		n.labels[i] = panel.label(col, "", COLORS[kind])
	end
	table.insert(N.list, 1, n)
	N.at = nil
	log:info("fp notice: " .. kind .. ": " .. n.text)
	return n
end

function N.notice(text, kind)
	return add({text}, kind or "info") ~= nil
end

function N.edit(text, can_undo, merge, warns)
	local lines = {text}
	if warns then
		lines[2] = "Warning: " .. warns[1].text .. (#warns > 1 and " (and " ..
				(#warns - 1) .. " more)" or "")
	end
	local n = add(lines, warns and "warn" or "edit", merge)
	if not n or n.undo ~= nil then
		return
	end
	n.undo = can_undo and button(n.w, "Undo", "edit line undo", function()
		E.doc.undo()
	end) or false
	if warns then
		n.not_now = button(n.w, "Not now", "notice not now", function()
			E.elec_hide(warns)
			for i, o in ipairs(N.list) do
				if o == n then
					table.remove(N.list, i)
					gone(n, "not now")
					break
				end
			end
		end)
	end
end

-- "n warnings" in Electrical: made once, shown while there are any
local function count_tick()
	local n = S.electrical and E.elec_shown_warnings and #E.elec_shown_warnings() or 0
	if n == 0 and not N.count then
		return 0
	end
	if not N.count then
		local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0, true)
		w:SetName("fp: warnings count")
		w:SetVar("FollowsRoot", "1")
		w.priority = 40
		w.enabled = false
		N.count = w
		N.count_b = button(w, "", "notices warnings", function()
			E.elec_open_warnings()
		end)
		N.count_b:GetChild(0):SetColor(COLORS.warn)
		N.count_n = -1
	end
	if n ~= N.count_n then
		N.count_n = n
		local t = N.count_b:GetChild(0)
		t.text = n .. (n == 1 and " warning" or " warnings")
		N.count_b.minWidth = t.width + 16
		N.at = nil
		log:info("fp notices: " .. n .. " warnings shown")
	end
	return n
end

-- A line as wide as it is, or wrapped at room (UI units)
local function fit(label, text, room)
	label:SetWordwrap(false)
	label.minWidth, label.maxWidth = 0, 100000
	label.text = text
	if label.minWidth > room then
		-- (the width first: a Text's height follows its rows only when
		-- its text is laid out, not on a resize)
		label:SetFixedWidth(room)
		label:SetWordwrap(true)
	end
end

-- Each frame: the times, the newest's flash, the place when what it goes
-- by changed
function N.tick()
	local d = E.doc
	local nc = count_tick()
	if #N.list == 0 and nc == 0 then
		if N.count and N.count.visible then
			N.count.visible = false
		end
		return
	end
	local now = buildat.get_time_us()
	for i = #N.list, 1, -1 do
		local n = N.list[i]
		if now - n.t > N.seconds * 1000000 and not (n.kind == "error" and n.act == N.acts) then
			table.remove(N.list, i)
			gone(n, "time")
		end
	end
	local top = N.list[1]
	if top and not top.flashed then
		local k = math.min(1, (now - top.t0) / FLASH_US)
		local c = TINTS[top.kind]
		top.w.color = magic.Color(c[1] + (1 - c[1]) * k, c[2] + (1 - c[2]) * k,
				c[3] + (1 - c[3]) * k)
		top.flashed = k >= 1
	end
	local up = d ~= nil and not S.suspended and not d.ui_hidden and M.fe.s == nil
	local can = up and d.can("edit")
	local sh, root = M.sh, magic.ui.root
	local r = sh.world
	-- What the place goes by: the world's rect and the corner button (touch),
	-- the toolbar's and the top middle windows' bottoms (desktop)
	local y0, x0, most, first = 8, nil, nil, nil
	if r then
		first = r[2] == 0 and r[1] + r[3] >= root.width and sh.corner and
				sh.corner.visible and sh.corner_w() + 4 or 0
		x0, y0, most = r[1] + 6, r[2] + 6, r[3] - 12
	else
		local wins = A.wins()
		for _, k in ipairs({"tools", "layouts", "circuits"}) do
			local w = wins[k] and panel.top(wins[k])
			if w and w.visible then
				y0 = math.max(y0, w.screenPosition.y + w.height + 8)
			end
		end
		most = math.max(math.min(root.width - 32, 400), math.floor(root.width / 2))
		first = 0
	end
	-- (a new one placed once the text size's scaling is done, on the frame
	-- after it was made: panel.scale before this)
	if top and top.new then
		top.new = nil
		N.at = nil
		return
	end
	local at = tostring(up) .. tostring(can) .. " " .. (x0 or "c") .. " " .. y0 ..
			" " .. most .. " " .. first .. " " .. root.width .. " " .. nc
	if N.at == at then
		return
	end
	N.at = at
	local y, i = y0, 0
	local function put(w, buttons)
		w.visible = up
		if not up then
			return
		end
		i = i + 1
		local room = most - (i == 1 and first or 0)
		-- (a touchscreen's buttons at the touch size, the text size's
		-- scaling done)
		for _, b in ipairs(buttons) do
			if S.touch and b.minHeight < sh.TOUCH then
				b.minHeight, b.minWidth = sh.TOUCH, math.max(b.minWidth, sh.TOUCH + 24)
			end
			room = room - (b.visible and b.minWidth + 4 or 0)
		end
		return room
	end
	-- (those past the world's bottom not shown: under them is the touch
	-- shell's UI half)
	local bottom = r and r[2] + r[4] or root.height
	local function set(w)
		if not up then
			return
		end
		-- (a layout grows and never shrinks by itself)
		w.width, w.height = 1, 1
		if y + w.height > bottom then
			w.visible, bottom = false, -1
			return
		end
		w:SetPosition(x0 or math.floor((root.width - w.width) / 2), y)
		y = y + w.height + 4
	end
	if N.count then
		if nc > 0 then
			put(N.count, {N.count_b})
			set(N.count)
		else
			N.count.visible = false
		end
	end
	for k, n in ipairs(N.list) do
		if n.undo then
			n.undo.visible = k == 1 and can
		end
		local room = put(n.w, {n.undo or n.not_now, n.undo and n.not_now or nil})
		if room then
			for j, l in ipairs(n.labels) do
				fit(l, n.lines[j], room - 12)
			end
			set(n.w)
		end
	end
end

-- Whether a point (UI units) is on a toast's button or the count
function N.over(x, y)
	local l = {N.count and N.count.visible and N.count_b}
	for _, n in ipairs(N.list) do
		l[#l + 1] = n.w.visible and n.undo or nil
		l[#l + 1] = n.w.visible and n.not_now or nil
	end
	return panel.over(l, x, y)
end

-- For a check: "event fp_notices <tag>" logs the warnings count shown and
-- each toast, newest first: its kind, full or dim, its Undo, its age (ms),
-- its rect (pixels), its text; "event fp_notices seconds <s>" sets the time
-- a toast stays
magic.SubscribeToEvent("command_seq:fp_notices", function(_, ev)
	local a = ev:GetString("Param")
	local s = tonumber(a:match("^seconds ([%d.]+)"))
	if s then
		N.seconds = s
		log:info("fp notices: seconds " .. s)
		return
	end
	local out, sc, now = {}, magic.ui.scale, buildat.get_time_us()
	for _, n in ipairs(N.list) do
		local p = n.w.screenPosition
		out[#out + 1] = string.format("%s %s%s%s %d ms at %d %d %d %d \"%s\"", n.kind,
				n.act == N.acts and "full" or "dim", n.undo and n.undo.visible and
				" undo" or "", n.w.visible and "" or " hidden", (now - n.t0) / 1000,
				p.x * sc, p.y * sc, n.w.width * sc, n.w.height * sc, n.text)
	end
	log:info("fp notices (" .. a .. "): count " .. (N.count and N.count.visible and
			N.count_n or 0) .. ", " .. #out .. (#out > 0 and ": " ..
			table.concat(out, "; ") or ""))
end)
end
-- vim: set noet ts=4 sw=4:
