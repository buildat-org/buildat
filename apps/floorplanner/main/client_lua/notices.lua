-- Buildat: apps/floorplanner/main/client_lua/notices.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_NOTICES] **Notices**: what the user's own actions came to, as toasts
-- at the world's top, newest first, apart from the chat (init.lua's lines
-- at the lower left). In the touch shell: in the world rect, the first
-- beside the corner button, two at most (the notices among them are in the
-- chat console too). In the desktop layout: between the side windows (or
-- under them when the gap is narrow), under the toolbar and a short window
-- at the top middle, beside a tall one; over them when there is no room.
-- Coloured by kind: a refusal or an error red, a warning orange, an edit
-- light blue with Undo, the rest white. The API:
--   doc.notice(text, kind, with_edit)  (init.lua's) kind "error", "warn",
--       "agent" (the user's agent's, which is no action of the user's) or
--       nil; with_edit: the text is the second line of the next edit's toast
--   N.edit(text, entry, merge, also)  an edit of the user's (the editor's
--       doc.on_edit); entry: what undoes it (nil for an undo), its Undo
--       shown while that is the undo stack's top; merge: its entry's merge
--       tag (the movement keys' nudges: the newest toast's text replaced);
--       also: {text, kind}, a second line (doc.notice's with_edit)
--   N.action(e)  a press on a panel's control e, an action of the user's
--       unless e is a toast's (panel.lua's M.used); a tool or selection
--       change is seen here
--   N.over(x, y)  whether a point (UI units) is on a toast's button or the
--       count (a touchscreen's: on a toast)
--   N.clear()  all gone (the editor suspended)
--   N.hurry(all, since)  the user's touch on the world or a drag anywhere:
--       the toasts up from before since (the touch's begin, default now) go
--       in HURRY_US at most (all: a refusal at full strength too, a tap's)
-- **Freshness** (the user: "During fast editing, 20s is about the same as
-- never disappearing. But also you might need 20s to actually read and
-- understand them"): the user's actions are an edit, a tool change, a
-- selection change and a press on a panel's control (a pan, a zoom or an
-- orbit is none). The newest toast is at full strength with a short
-- flash; the next action dims its text (its background stays opaque, over
-- a window too); it goes N.seconds (20) after it came or ACTIONS actions
-- later. A refusal stays at full strength until the next action, its time
-- counted from then. Others' edits and the agent's notices dim none.
-- **Electrical warnings**: an edit's toast is told the warnings it
-- brought (E.elec_new_warnings) once no edit of the user's is in flight
-- and WARN_US has passed (a held movement key's nudges: one look): it turns
-- orange, names the first, with Not now (E.elec_hide). In Electrical,
-- "n warnings" (those not hidden by Not now) heads the toasts and opens the
-- Warnings list; in words, as Overpass, the UI's font, has no U+26A0.
-- [FP_TOUCH_NOTICE_FIT] **Out of the way** (the user, on a phone: "The edit
-- notifications ... tend to cover too much of the view"), on a
-- touchscreen: a press on a toast (a tap, a swipe; on its Undo too, which
-- still undoes) takes it away as it lets go; a touch on the world (a tap,
-- a drag, a pinch), a drag anywhere (a pane's scroll) or a field's entry
-- leaves the toasts up HURRY_US (N.hurry, editor.lua's fingers); a sheet
-- opened, a field focused (the keyboard), the tool, the view, Electrical
-- or editing changed takes those not refusals away (but one made in the
-- GRACE_US before: its own, "n edits made"); a toast is a line (its last
-- line first, cut with "..."), at SMALL text, with a translucent
-- background. The desktop's toasts are as before.
return function(A)
local S, E, M, magic, log, panel = A.S, A.E, A.M, A.magic, A.log, A.panel
local N = {list = {}, acts = 0, seconds = 20, last = 0}
M.notices = N
local ACTIONS = 3
local FLASH_US = 600000
local WARN_US = 250000
-- (a tool or selection change this soon after an action or a toast of the
-- user's is that one's: a press on Split, its edit, the room selected)
local GRACE_US = 300000
local TOUCH_MOST = 2
local HURRY_US = 1500000
-- (a touchscreen's toast: its text size, its background's alpha)
local SMALL, BG_ALPHA = 12, 0.72
local MIN_GAP = 200
local COLORS = {error = {1, 0.45, 0.45}, warn = {1, 0.6, 0.3},
	edit = {0.6, 0.85, 1}, info = {1, 1, 1}, agent = {1, 1, 1}}
-- (the window's background tinted, back to white over FLASH_US)
local TINTS = {error = {1, 0.3, 0.3}, warn = {1, 0.55, 0.15},
	edit = {0.35, 0.65, 1}, info = {1, 0.9, 0.45}, agent = {1, 0.9, 0.45}}

local function bg(r, g, b)
	return magic.Color(r, g, b, S.touch and BG_ALPHA or 1)
end

local function gone(n, why)
	n.w:Remove()
	n.gone = true
	log:info("fp notice gone (" .. why .. "): " .. n.text)
	N.at = nil
end

-- Its lines in its kind's colour, half as strong when dim
local function paint(n)
	local c, a = COLORS[n.kind], n.act == N.acts and 1 or 0.5
	for _, l in ipairs(n.labels) do
		l:SetColor(magic.Color(c[1], c[2], c[3], a))
	end
end

-- One action more: the newest dims (a refusal's time starts), those
-- ACTIONS actions old go
local function act(now)
	N.acts, N.last = N.acts + 1, now
	local keep = {}
	for _, n in ipairs(N.list) do
		if N.acts - n.act >= ACTIONS then
			gone(n, "actions")
		else
			if n.act == N.acts - 1 then
				if n.kind == "error" then
					n.t = now
				end
				n.w.color = bg(1, 1, 1)
				n.flashed = true
				paint(n)
			end
			keep[#keep + 1] = n
		end
	end
	N.list = keep
end

local MINE = {["edit line undo"] = true, ["notice not now"] = true,
	["notices warnings"] = true}
function N.action(e)
	if #N.list > 0 and not MINE[e:GetName()] then
		act(buildat.get_time_us())
		if e:GetTypeName() == "LineEdit" then
			N.hurry(true)
		end
	end
end

function N.hurry(all, since)
	if not S.touch then
		return
	end
	local now, cut = buildat.get_time_us(), 0
	local t = now + HURRY_US
	-- (not what the touch itself brought: a tap's click is before its
	-- TouchEnd)
	since = since or now
	for _, n in ipairs(N.list) do
		if (all or not (n.kind == "error" and n.act == N.acts)) and
				n.t0 < since and (n.cut or math.huge) > t then
			n.cut, cut = t, cut + 1
		end
	end
	if cut > 0 then
		log:info("fp notices: " .. cut .. " hurried")
	end
end

function N.clear()
	for _, n in ipairs(N.list) do
		gone(n, "suspended")
	end
	N.list, N.due = {}, nil
end

local function button(w, text, name, f)
	local b = panel.button(w, text, f)
	b:SetName(name)
	if S.touch then
		local t = b:GetChild(0)
		t:SetFontSize(SMALL)
		b.minWidth = t.width + 16
	end
	return b
end

-- Its lines and kind: a label a line (a touchscreen's: one, the last
-- line, which the kind is of, first)
local function set_lines(n, lines, kind)
	n.lines, n.kind, n.text = lines, kind, table.concat(lines, " / ")
	n.shown = lines
	if S.touch then
		local r = {}
		for i = #lines, 1, -1 do
			r[#r + 1] = lines[i]
		end
		n.shown = {table.concat(r, " / ")}
	end
	for i = #n.labels, #n.shown + 1, -1 do
		n.labels[i]:Remove()
		n.labels[i] = nil
	end
	for i = #n.labels + 1, #n.shown do
		n.labels[i] = panel.label(n.col, "")
		if S.touch then
			n.labels[i]:SetFontSize(SMALL)
		end
	end
	paint(n)
	N.at = nil
end

-- A toast: lines (one or two) in kind's colour; nil while the editor is
-- not up (init.lua then shows it among the chat's lines). passive: no
-- action of the user's (the agent's)
local function add(lines, kind, merge, passive)
	if S.suspended or not E.doc then
		return nil
	end
	local now = buildat.get_time_us()
	local top = N.list[1]
	local text = table.concat(lines, " / ")
	-- (the same again, or the nudges' merged edit: the newest, flashed again;
	-- the warnings it was told kept, as they are seen now)
	if top and top.act == N.acts and (merge and top.merge == merge or
			not merge and top.kind == kind and top.text == text) then
		if top.warns then
			lines[#lines + 1], kind = top.lines[#top.lines], "warn"
			text = table.concat(lines, " / ")
		end
		set_lines(top, lines, kind)
		top.t, top.t0, top.flashed, top.cut = now, now, nil, nil
		log:info("fp notice: " .. kind .. ": " .. text)
		return top
	end
	-- (an action of its own, unless one came since the newest toast; the
	-- agent's selection, which fp:show may change, none: N.last)
	if not passive and top and top.act == N.acts then
		act(now)
	end
	N.last = now
	local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0, true)
	w:SetName("fp: notice")
	w:SetVar("FollowsRoot", "1")
	w.priority = 40
	w.visible = false
	w.opacity = 1
	w.color = bg(1, 1, 1)
	-- (a click on it is what is under it's, but on its buttons; a
	-- touchscreen's press on it is its own: toast_at)
	w.enabled = false
	local col = panel.column(w)
	col.verticalAlignment = magic.VA_CENTER
	local n = {w = w, col = col, labels = {}, act = N.acts, t = now, t0 = now,
		merge = merge, new = true}
	set_lines(n, lines, kind)
	table.insert(N.list, 1, n)
	log:info("fp notice: " .. kind .. ": " .. n.text)
	return n
end

function N.notice(text, kind)
	return add({text}, kind or "info", nil, kind == "agent") ~= nil
end

function N.edit(text, entry, merge, also)
	local n = add({text, also and also[1]}, also and also[2] or "edit", merge)
	if not n then
		return
	end
	n.entry = entry
	if n.undo == nil then
		n.undo = entry and button(n.w, "Undo", "edit line undo", function()
			E.doc.undo()
		end) or false
	end
	-- simplified: one toast waits to be told its warnings; an edit of the
	-- user's while the one before still waits takes over (its warnings
	-- are told on the newer toast)
	N.due = {n = n, t = buildat.get_time_us()}
end

-- The warnings an edit brought, on its toast (more for a toast told some
-- already: a nudge's merged edit)
local function warned(n, warns)
	local lines = {n.lines[1], n.lines[2]}
	if n.warns then
		lines[#lines] = nil
		for _, wn in ipairs(warns) do
			n.warns[#n.warns + 1] = wn
		end
		warns = n.warns
	end
	n.warns = warns
	lines[#lines + 1] = "Warning: " .. warns[1].text .. (#warns > 1 and
			" (and " .. (#warns - 1) .. " more)" or "")
	set_lines(n, lines, "warn")
	if n.act == N.acts then
		n.t0, n.flashed, n.cut = buildat.get_time_us(), nil, nil
	end
	log:info("fp notice: warn: " .. n.text)
	n.not_now = n.not_now or button(n.w, "Not now", "notice not now", function()
		E.elec_hide(n.warns)
		for i, o in ipairs(N.list) do
			if o == n then
				table.remove(N.list, i)
				gone(n, "not now")
				break
			end
		end
	end)
end

-- "n warnings" in Electrical: made once, shown while there are any
local function count_tick()
	-- ([FP_STRUCT_WALLS] in Floor and Structure the walls')
	local n = E.elec_shown_warnings and (S.electrical and #E.elec_shown_warnings() or
			E.struct_shown()) or 0
	if n == 0 and not N.count then
		return 0
	end
	if not N.count then
		local w = panel.window(magic.HA_LEFT, magic.VA_TOP, 0, 0, true)
		w:SetName("fp: warnings count")
		w:SetVar("FollowsRoot", "1")
		w.priority = 40
		w.opacity = 1
		w.enabled = false
		N.count = w
		N.count_b = button(w, "", "notices warnings", function()
			E.elec_open_warnings()
		end)
		local c = COLORS.warn
		N.count_b:GetChild(0):SetColor(magic.Color(c[1], c[2], c[3]))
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

-- A line as wide as it is, or wrapped at room (UI units); a
-- touchscreen's cut at room, "..." after the most of it that fits (at a
-- UTF-8 character's start)
local function fit(label, text, room)
	label:SetWordwrap(false)
	label.minWidth, label.maxWidth = 0, 100000
	label.text = text
	if label.minWidth > room and S.touch then
		local function cut(k)
			while k > 0 and k < #text and text:byte(k + 1) >= 0x80 and
					text:byte(k + 1) < 0xC0 do
				k = k - 1
			end
			return text:sub(1, k):gsub("%s+$", "") .. "..."
		end
		local lo, hi = 0, #text
		while lo < hi do
			local mid = math.floor((lo + hi + 1) / 2)
			label.text = cut(mid)
			if label.minWidth <= room then
				lo = mid
			else
				hi = mid - 1
			end
		end
		label.text = cut(lo)
	elseif label.minWidth > room then
		-- (the width first: a Text's height follows its rows only when
		-- its text is laid out, not on a resize)
		label:SetFixedWidth(room)
		label:SetWordwrap(true)
	end
end

-- The desktop layout's column (UI units): its left and right ends, its top
-- simplified: by the editor's own windows (A.wins) and the corner button;
-- the pause menu, a dialog or the tutorial's window may still be under one
local function column(root)
	local wins = A.wins()
	local function rect(w)
		w = w and panel.top(w)
		if w and w.visible then
			local p = w.screenPosition
			return p.x, p.y, p.x + w.width, p.y + w.height
		end
	end
	local l, r, y, sides = 8, root.width - 8, 8, 8
	local a, _, b, bottom = rect(wins.palette)
	if a then
		l, sides = b + 8, bottom + 8
	end
	a, _, b, bottom = rect(wins.props)
	if a then
		r, sides = a - 8, math.max(sides, bottom + 8)
	end
	if r - l < MIN_GAP then
		l, r, y = 8, root.width - 8, sides
	end
	-- (under the toolbar and the corner button where they reach it)
	local top = 8
	for _, w in pairs({wins.tools or false, M.sh.corner or false}) do
		a, _, b, bottom = rect(w or nil)
		if a and a < r and b > l then
			top = math.max(top, bottom + 8)
		end
	end
	y = math.max(y, top)
	-- (under a short window at the top middle, beside a tall one)
	do
		a, _, b, bottom = rect(wins.layouts)
		if a and a < r and b > l then
			if bottom <= root.height / 2 then
				y = math.max(y, bottom + 8)
			elseif a - 8 - l >= math.max(r - b - 8, MIN_GAP) then
				r = a - 8
			elseif r - b - 8 >= MIN_GAP then
				l = b + 8
			end
		end
	end
	-- (no room under them: over the windows, under the toolbar)
	if y > root.height - 120 then
		l, r, y = 8, root.width - 8, top
	end
	return l, r, y
end

-- [CLIENT_IDLE_FRAMES] The frames the toasts want: each one's going, a
-- hurried one's, the newest's flash and its place on the frame after it
-- was made, the warnings an edit brought
function N.want()
	local function at(t)
		buildat.redraw(t)
	end
	if N.due then
		at(N.due.t + WARN_US)
	end
	for _, n in ipairs(N.list) do
		if not (n.kind == "error" and n.act == N.acts) then
			at(n.t + N.seconds * 1000000)
		end
		if n.cut then
			at(n.cut)
		end
		if n.new or not n.flashed and n == N.list[1] then
			at(0)
		end
	end
end

-- Each frame: the user's tool and selection, the times, the newest's
-- flash, the warnings an edit brought, the place when what it goes by
-- changed
function N.tick()
	local d = E.doc
	local now = buildat.get_time_us()
	-- (another's delete may take from the selection: no action of the
	-- user's, N.last)
	if d and N.hooked ~= d then
		N.hooked = d
		d.listeners[#d.listeners + 1] = function(_, deleted)
			if not d.own_change and deleted and #deleted > 0 then
				N.last = buildat.get_time_us()
			end
		end
	end
	if S.tool ~= N.tool or M.sel_gen ~= N.sel_gen then
		if N.tool and not S.suspended and #N.list > 0 and now - N.last > GRACE_US then
			act(now)
		end
		N.tool, N.sel_gen = S.tool, M.sel_gen
	end
	local due = N.due
	if due and d and now - due.t > WARN_US and not next(d.pending) then
		N.due = nil
		local warns = E.elec_new_warnings and E.elec_new_warnings()
		if warns and not due.n.gone then
			warned(due.n, warns)
		end
	end
	-- (what a touchscreen's toasts are taken away by a change of)
	local fe = magic.ui.focusElement
	local ctx = table.concat({tostring(S.tool), tostring(S.view),
		tostring(S.electrical), tostring(d and d.can("edit")), tostring(M.sh.sheet),
		tostring(fe ~= nil and fe:GetTypeName() == "LineEdit")}, " ")
	local changed = S.touch and N.ctx ~= nil and ctx ~= N.ctx
	N.ctx = ctx
	local nc = count_tick()
	if #N.list == 0 and nc == 0 then
		if N.count and N.count.visible then
			N.count.visible = false
		end
		return
	end
	for i = #N.list, 1, -1 do
		local n = N.list[i]
		local why = n.tapped and "tapped" or n.cut and now > n.cut and "hurried" or
				changed and n.kind ~= "error" and now - n.t0 > GRACE_US and "context" or
				now - n.t > N.seconds * 1000000 and
				not (n.kind == "error" and n.act == N.acts) and "time"
		if why then
			table.remove(N.list, i)
			gone(n, why)
		end
	end
	local top = N.list[1]
	if top and not top.flashed then
		local k = math.min(1, (now - top.t0) / FLASH_US)
		local c = TINTS[top.kind]
		top.w.color = bg(c[1] + (1 - c[1]) * k, c[2] + (1 - c[2]) * k,
				c[3] + (1 - c[3]) * k)
		top.flashed = k >= 1
	end
	local up = d ~= nil and not S.suspended and not d.ui_hidden and M.fe.s == nil
	local can = up and d.can("edit")
	local undo_top = can and d.undo_stack[#d.undo_stack]
	local sh, root = M.sh, magic.ui.root
	local r = sh.world
	-- What the place goes by: the world's rect and the corner button (touch),
	-- the windows (desktop)
	local l, right, y0, first = nil, nil, nil, 0
	if r then
		first = r[2] == 0 and r[1] + r[3] >= root.width and sh.corner and
				sh.corner.visible and sh.corner_w() + 4 or 0
		l, right, y0 = r[1] + 6, r[1] + r[3] - 6, r[2] + 6
	else
		l, right, y0 = column(root)
	end
	local most = math.min(right - l, math.max(math.min(root.width - 32, 400),
			math.floor(root.width / 2)))
	-- (a new one placed once the text size's scaling is done, on the frame
	-- after it was made: panel.scale before this)
	if top and top.new then
		top.new = nil
		N.at = nil
		return
	end
	local at = tostring(up) .. tostring(undo_top) .. " " .. l .. " " .. right ..
			" " .. y0 .. " " .. first .. " " .. root.width .. " " .. nc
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
	-- (none past the world's bottom: under it is the touch shell's UI half;
	-- none past TOUCH_MOST there)
	local bottom, left = r and r[2] + r[4] or root.height, r and TOUCH_MOST or #N.list
	local function set(w, toast)
		if not up then
			return
		end
		-- (a layout grows and never shrinks by itself)
		w.width, w.height = 1, 1
		if y + w.height > bottom or toast and left == 0 then
			w.visible, bottom = false, -1
			return
		end
		left = left - (toast and 1 or 0)
		w:SetPosition(r and l or math.max(l, math.floor((l + right - w.width) / 2)), y)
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
	for _, n in ipairs(N.list) do
		if n.undo then
			n.undo.visible = n.entry == undo_top
		end
		local room = put(n.w, {n.undo or n.not_now, n.undo and n.not_now or nil})
		if room then
			for j, lb in ipairs(n.labels) do
				fit(lb, n.shown[j], room - 12)
			end
			set(n.w, true)
		end
	end
end

-- A touchscreen's toast at a point (pixels), if it is the topmost there:
-- no window of a higher priority over it
local function toast_at(x, y)
	if not S.touch or S.paused or panel.popup_open() then
		return nil
	end
	local sc, root = magic.ui.scale, magic.ui.root
	x, y = x / sc, y / sc
	for _, n in ipairs(N.list) do
		if panel.over({n.w}, x, y) then
			for i = 0, root:GetNumChildren() - 1 do
				local c = root:GetChild(i)
				-- (one not the app's is nil)
				if c and c.enabled and c.priority > n.w.priority and
						panel.over({c}, x, y) then
					return nil
				end
			end
			return n
		end
	end
	return nil
end

-- Whether a point (UI units) is on a toast's button or the count (a
-- touchscreen's: anywhere on a toast)
function N.over(x, y)
	local l = {N.count and N.count.visible and N.count_b}
	for _, n in ipairs(N.list) do
		l[#l + 1] = n.w.visible and n.undo or nil
		l[#l + 1] = n.w.visible and n.not_now or nil
	end
	local sc = magic.ui.scale
	return panel.over(l, x, y) or toast_at(x * sc, y * sc) ~= nil
end

-- A touchscreen's press on a toast takes it away as it lets go (in
-- N.tick: its button's Released first); pressed: the mouse's (the first
-- finger's) and each finger's toast
local pressed = {}
local function press(k, x, y)
	pressed[k] = toast_at(x, y)
end
local function let_go(k)
	local n = pressed[k]
	pressed[k] = nil
	if n then
		n.tapped = true
	end
end
magic.SubscribeToEvent("MouseButtonDown", function(_, ev)
	if ev:GetInt("Button") == magic.MOUSEB_LEFT then
		local p = magic.input:GetMousePosition()
		press("mouse", p.x, p.y)
	end
end)
magic.SubscribeToEvent("MouseButtonUp", function(_, ev)
	if ev:GetInt("Button") == magic.MOUSEB_LEFT then
		let_go("mouse")
	end
end)
magic.SubscribeToEvent("TouchBegin", function(_, ev)
	press(ev:GetInt("TouchID"), ev:GetInt("X"), ev:GetInt("Y"))
end)
magic.SubscribeToEvent("TouchEnd", function(_, ev)
	let_go(ev:GetInt("TouchID"))
end)

-- For a check: "event fp_notices <tag>" logs the warnings count shown and
-- each toast, newest first: its kind, full or dim, its Undo, its age (ms),
-- its rect (pixels), its text (a touchscreen's: and its line as shown);
-- "event fp_notices seconds <s>" sets the time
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
				p.x * sc, p.y * sc, n.w.width * sc, n.w.height * sc, n.text) ..
				(S.touch and " shown \"" .. n.labels[1].text .. "\"" or "")
	end
	log:info("fp notices (" .. a .. "): count " .. (N.count and N.count.visible and
			N.count_n or 0) .. ", " .. #out .. (#out > 0 and ": " ..
			table.concat(out, "; ") or ""))
end)
end
-- vim: set noet ts=4 sw=4:
