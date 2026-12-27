-- Buildat: builtin/kit/client_lua/ui.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [KIT_UI_COMPONENTS] (stage 4m) UI as screen-space components: an
-- entity whose type has a `ui` (builtin/kit/api.h; kit/ui_text, ui_bar,
-- ui_button, ui_panel) is drawn on this player's screen from its node's
-- "kit_show" ui (its parameters) and its state: `shown` and `value`,
-- everyone's, under this player's own ("own", a per_player state the
-- server sends only to them, "kit:mine"). module.lua runs it after the
-- editor and the controls.
--   **Layout**: `anchor` (top_left, top, top_right, left, center, right,
--   bottom_left, bottom, bottom_right), also the element's own reference
--   point, and x, y in from it (from the centre: right and down), in the
--   UI root (the client's UI fit scales it) or in its parent panel's box; kept
--   inside the box it is in, so nothing goes off a narrow screen. On a
--   touchscreen a bottom anchor is above Kit's touch bars
--   (kit.touch_bar_top()).
--   [KIT_HUD_STYLE] **Units**: x, y, width, height, size and gap in percent
--   of the root's shorter side (CSS's vmin), in a panel too (a panel
--   resized does not distort its contents, copy style works across); a
--   text's size rounded to whole pixels as drawn. width or height 0: from
--   its contents, or a bar's or a pie's own default.
--   `order`: over or under overlapping elements (a ui_text over a ui_bar);
--   a panel still over the rest.
--   **Styles** (`style`): "plain", text alone, a flat track and fill or a
--   flat panel (Urho's style on a button), and "shapes" (the default): a
--   background and a border (`background`, `border`, each #rrggbb,
--   #rrggbbaa or "none") and for a bar its fill (`color`), running by
--   `direction`; `form` "pie" a disc, the fill and a ring instead, one
--   BorderImage each with its image rect in kit/hud_atlas.png
--   (util/kit_hud_atlas.py; the cell floor(f * 32)), tinted. A label wider
--   than its shape shrinks down to 8 pixels, then is clipped; no wrapping
--   inside a bar. `blink_below` (a fraction of a bar's range, 0 off) blinks
--   it. In a text: {value}, {value:time} (m:ss), {value:int} (none yet: 0),
--   {value:name} (a player's or bot's, by their id or by; one not here: somebody),
--   [KIT_RECORDS] {value:time1} (12.3, 1:02.3; none yet: 0.0); a
--   kit/stopwatch's running value counts on here (shown_text()), and a
--   text's clear_after clears each value set after that many seconds.
--   [KIT_TEXT_KEEPS_CLEAR] `keep_clear`: M.keep_clear().
--   [KIT_STUNTS] A text showing nothing with no width or height is not
--   drawn (no empty plate), and leaves no gap in a stack.
--   **Stacking**: a panel's `layout` "column" or "row" stacks its shown
--   children by order (then id) with its `gap`, a hidden one leaving no
--   gap, their x and y unused; a width or height of 0 fits it to them and
--   with nothing shown and no title it is not drawn. Across a column they
--   go by the panel's anchor's side. [KIT_LAYOUT_AUTO] "auto": a row on a
--   landscape screen (across it by the anchor's side too; of width 0 the
--   room's whole width, its children spread to its ends), a column on a
--   portrait one, there each child as wide as the panel's room (a view
--   keeping its shape) and, the panel at the bottom, stacked up from it
--   (its first child lowest). A field focused with the keyboard up lifts
--   its group (lift_for_keyboard below).
--   **Play**: shown while the server is Running and this player is out of
--   the tools (Stopped, the components do not run: none shown, Kit's
--   notice of it instead, [KIT_STOPPED_NOTICE] below); a button's press is the action's (kit.press_action) or
--   "kit:ui" "<id> 1|0", the server checking it is on this player's
--   screen; while a panel with a button is up (both drawn:
--   [KIT_PANEL_HIDDEN_INPUT]) the pointer is free (ui_utils.wants_clicks;
--   not with a free pointer's camera, [KIT_RTS])
--   and the walk held for a player in mouse look; a button out of
--   a panel is not drawn in mouse look on a desktop
--   ([KIT_HUD_BUTTONS_MOUSE_LOOK]). [KIT_TEXT_INPUT]
--   An input (kit/ui_input) is a label and a LineEdit named
--   "kit input <id>", its Enter "kit:ui_text" "<id> <text>"; in a panel
--   it frees the pointer as a button does.
--   **Edit mode**: every one drawn where it would be (one hidden dimmed),
--   framed (the selected one in kit.HOVER) with its id; a click selects
--   it, a drag moves it (its x and y set, one edit each) in whole percents
--   or onto another's (or the screen's) edge or centre within 1 percent;
--   the selected one's handles (right edge, bottom edge, corner) set its
--   width and height, its top left staying where it is.
--   **Kit's own HUD** (the rules' "hud" in "kit:slots": kit/game_rules'
--   health_*, hotbar_*, feed_*, hint_*, item_line_*): the health bar drawn
--   here as a ui_bar of `source` "health" (unless a placed one is up), the
--   others placed by kit.own_place() and framed and dragged here in edit
--   mode, written to kit/game_rules (placed on the root if there is none).
-- The text a builder wrote is drawn as plain text (a Text element: no
-- markup), its {value} the signal's value cut at 200 characters.
-- [KIT_UI_CLIENT_PART] **A client part's changes** (e.ui, M.ui_api below):
-- its offset, opacity and fields over each layout, in play.
-- [KIT_UI_EMPHASIS] **Emphasis** (emphasis() below): a text's or a bar's
-- `appear` (fade, slide, pop) as it is shown, `on_change` pop as its text or
-- value changes, a bar's `pulse_below`; a panel's appear fade or slide, its
-- contents with it. Drawn only: a pop's size is not the layout's.
--   A UI component that takes clicks (a button or a panel with a
--     background in play; any in edit mode) is enabled: kit.over_ui
--     (input.lua) has the clicks on it the UI's, which the controls and the
--     editor leave alone ([KIT_UI_INPUT_GATE])
-- [KIT_HUD_STYLE] **The character sheet** (the textures style, a later
-- stage, draws numbers from it): one image of 4 x 5 equal cells, left to
-- right from the top: 0 1 2 3 / 4 5 6 7 / 8 9 : "/" / % - . , / and 4 cells
-- reserved for characters missed. No letters: labels stay in the font.
-- [KIT_LOBBY] **Screens**: a panel whose `screen` is "full" or "over" and
-- what is under it are a layer of their own (r.layer: the screen's id, the
-- rest "hud"). A full one fills the box, over an opaque base: in play, while
-- one is up, the rest of the HUD (Kit's own too, kit.hud_off()) is hidden
-- and the world not drawn (kit.full_screen(), the editor's viewport). Edit
-- mode draws one layer, kit.hud_layer() (the HUD view's screen picker, else
-- the selected element's). [KIT_UI_COVER] A "cover" is a layer that fills the
-- box too, the world and the HUD drawn under it as its background lets
-- through: its element one button, so whatever tap or click its own buttons do
-- not take is the cover's (kit:ui, as a button's press) and nothing's under
-- it; the pointer freed, the touch bars out but Kit's Menu (controls.lua).
-- **kit/ui_chat** (kind "chat"): builtin/chat's
-- last lines (the app hands it over, kit.use_chat) over a field whose Enter
-- says a line; **kit/ui_view** (kind
-- "view"): a View3D of the scene, its camera this client's own (its turn,
-- its offset from this player's body) at the body of the player its value
-- names. **Chat while editing**: each new chat line a notification.
-- [KIT_UI_KEYS] **Screens by the keyboard**: a panel's `keyboard` "auto" (a
-- full screen while shown, an over one while this player is out of play,
-- one on the HUD never), "on" (while shown) or "off". In play the outermost
-- shown such panel is the page: its buttons (a scene list's rows too) and
-- fields in its order (by `order`, then id; a panel in it at its place),
-- Up and Down, Tab and Shift+Tab going through them, round at the ends;
-- Enter or Space pressing the focused button (Urho3D's Button::OnKey:
-- Pressed and Released, as a click's), a field's Enter its own. Its first
-- button focused as it comes up, and the focused one again, by its id and
-- row, once made anew (a root's elements are, at a scene switch). While a
-- page with something to focus is up, play gets none of the keys
-- (input.lua: kit.key and key_down, but F6's); a focused button is drawn
-- as under the pointer. None in edit mode (the editor has the keys) nor
-- on a touchscreen.
-- simplified: one page at a time (the full screen's, else the first by
-- depth and id). ui_utils.keyboard_page did not fit: a page of it cannot
-- be turned off while shown (an over screen in play), goes by the
-- elements' order and focuses its first button only once
return function(K)
local M, E, P = K.M, K.E, K.P
local magic = require("buildat/extension/urho3d")
local ui_utils = require("buildat/extension/ui_utils")
local network = require("buildat/extension/network")
local log = K.log
local TOUCH = buildat.get_env("BUILDAT_TOUCH") == "1"
local WEB = buildat.get_env("BUILDAT_PAGE_HTTPS") ~= nil
local FONT = buildat.font_sans
local PIE_STEPS = 32

-- id -> {kind, raw (its ui's JSON), ui, el, t, parts, edge, parent, log};
-- Kit's own HUD under "own:<name>"
local U = {}
-- [id][key] = this player's own of a per_player state
local mine = {}
-- [KIT_BOARD_GAMES] [id][key] = true: one changed, for its client parts'
-- on_state (module.lua takes them: M.mine_changed; all: every key it has,
-- as after a part's on_add)
local mine_new = {}
function M.mine_changed(id, all)
	local t = mine_new[id]
	mine_new[id] = nil
	return all and mine[id] or t
end
-- Up while a panel with a button is (the pointer freed): an element of
-- its own, so edit mode's overlay never counts
local want = magic.ui.root:CreateChild("UIElement")
want.visible = false
ui_utils.wants_clicks(want)
local drag = nil
local bars_at = nil
-- The selected element of Kit's own HUD (with kit/game_rules selected)
local own_sel = nil

-- [KIT_LOBBY] builtin/chat's client half, the app's to hand over (nil: an
-- app without it; a require of a module not served logs an error), the same
-- chat as the pause menu's; while editing each new line a notification
local chat = nil
function M.use_chat(c)
	if chat or type(c) ~= "table" or type(c.lines) ~= "table" then
		return
	end
	chat = c
	c.listeners[#c.listeners + 1] = function(line)
		if E.editing then
			ui_utils.show_notification(tostring(line), 8)
			log:info("kit: chat while editing: " .. tostring(line))
		end
	end
end
-- The full screen up in play (its id), from the last update
local full_up = nil
-- [KIT_SCENE_PACKAGES] a button of action "pause_menu" shown on it
local full_menu = false

buildat.sub_packet("kit:mine", function(data)
	local m = network.parse_json(data)
	if type(m) ~= "table" then
		return
	end
	-- ([KIT_STILL_LOOKS] each entity whose own changed read again: a still
	-- look drawn as it is now)
	local function stir(id)
		if P.nodes[id] then
			P.nodes[id].calm = 0
		end
	end
	local function changed(id, key)
		stir(id)
		mine_new[id] = mine_new[id] or {}
		mine_new[id][key] = true
	end
	if m.all then
		for id, t in pairs(mine) do
			for key in pairs(t) do
				changed(id, key)
			end
		end
		mine = {}
	end
	for _, o in ipairs(type(m.list) == "table" and m.list or {}) do
		local id = tonumber(o.id)
		if id and type(o.key) == "string" then
			mine[id] = mine[id] or {}
			mine[id][o.key] = o.value
			changed(id, o.key)
		end
	end
end)

-- [KIT_PLAYER_PARAMS] The UI fields play's parameters change for this player
-- (c:set_param's, everyone's and their own: {["<id>"] = {field = value}}),
-- drawn over the show's; an element whose own change is made again, as an
-- edit's change makes it
local own_params = {}
buildat.sub_packet("kit:pparams", function(data)
	local m = network.parse_json(data)
	own_params = type(m) == "table" and type(m.ui) == "table" and m.ui or {}
	log:info("kit: ui own parameters: " .. data)
end)

-- [KIT_LOBBY] This player's own of entity id's per_player state key (nil:
-- none sent)
function M.mine_state(id, key)
	return mine[id] and mine[id][key]
end

-- [KIT_UI_CLIENT_PART] e.ui, a client part's hold on its own entity's
-- element (module.lua's entity_view; api.h's client parts paragraph). Its
-- entity's id is all it has: no element, no other entity's, none of Kit's
-- own. What set() sets stays till set again (false: the element's own
-- again), on the entity (n.ui_set) so an element made anew keeps it; drawn
-- from the next layout (a part's on_update runs before it in the frame),
-- in play and unframed edit mode; framed edit mode draws it as authored.
-- width, height, size, color and text go in as its ui's fields (over a
-- player's own, 4z37zt's), dx, dy (UI units) after its place, kept in its
-- box, opacity times its own. Units: percent of the box's shorter side.
local SETS = {dx = {-400, 400}, dy = {-400, 400}, width = {0, 400},
	height = {0, 400}, size = {0.5, 30}, opacity = {0, 1}, color = "color",
	text = "text"}
-- The last layout's box: x, y, w, h (UI pixels) and V
local BOX = {0, 0, 1, 1, 0.01}

-- [KIT_FRAME_HUD] The HUD's elements shown in play at an edge or a corner of
-- the screen (not in a panel, not a screen's layer): {anchor, x0, y0, x1, y1}
-- each (0...1 of the screen, y down) as last laid out, and a count changing
-- as they do. controls.lua fits a framed area into the room they leave.
-- [KIT_UI_COVER] Third the cover up in play (its id; M.cover)
local HUD = {{}, 0}
function M.hud_rects()
	return HUD[1], HUD[2]
end

function M.ui_api(id, n)
	local ui = {}
	-- x, y (from the box's top left), w, h, shown: as last drawn; nil: none
	function ui.rect()
		local r = U[id]
		if not (r and r.el and r.ax) then
			return nil
		end
		local V = BOX[5]
		return (r.ax - BOX[1]) / V, (r.ay - BOX[2]) / V, r.w / V, r.h / V,
				r.vis
	end
	-- The box's (the screen's) w, h
	function ui.screen()
		return BOX[3] / BOX[5], BOX[4] / BOX[5]
	end
	-- The text as last drawn ({value} filled), a bar's fill 0...1
	function ui.text()
		local r = U[id]
		if r and r.text then
			return r.text, r.frac
		end
		return nil
	end
	function ui.set(t)
		if type(t) ~= "table" then
			error("e.ui.set takes a table", 2)
		end
		local s = n.ui_set or {}
		for k, v in pairs(t) do
			local lim = SETS[k]
			if not lim then
				error("e.ui.set: no field " .. tostring(k), 2)
			end
			if v == false then
				v = nil
			elseif lim == "color" then
				v = tostring(v)
				if not v:match("^#%x%x%x%x%x%x$") and not v:match("^#%x%x%x%x%x%x%x%x$") then
					error("e.ui.set: color " .. v .. " is not #rrggbb or #rrggbbaa", 2)
				end
			elseif lim == "text" then
				v = tostring(v):sub(1, 200)
			else
				v = tonumber(v)
				if not v or v ~= v then
					error("e.ui.set: " .. k .. " is not a number", 2)
				end
				v = math.max(lim[1], math.min(lim[2], v))
			end
			if s[k] ~= v then
				s[k] = v
				-- (the layout's fields: its ui made again, below)
				if k ~= "dx" and k ~= "dy" and k ~= "opacity" then
					n.ui_v = (n.ui_v or 0) + 1
				end
			end
		end
		n.ui_set = next(s) and s or nil
	end
	return ui
end

-- light: added to each channel and the alpha (a pointer over a button)
local function color(hex, fallback, light)
	local r, g, b, a = tostring(hex):match("^#(%x%x)(%x%x)(%x%x)(%x?%x?)$")
	if not r then
		return fallback
	end
	local k = light or 0
	return magic.Color(tonumber(r, 16) / 255 + k, tonumber(g, 16) / 255 + k,
			tonumber(b, 16) / 255 + k,
			math.min(1, (#a == 2 and tonumber(a, 16) / 255 or 1) + k))
end

local function num(v, d, lo, hi)
	v = tonumber(v) or d
	return math.max(lo, math.min(hi, v))
end

-- [KIT_SIGNALS_VIEW] The box the HUD is laid out in (screen UI units): the
-- Signals view's viewport with a HUD element selected, else the root
local function hud_box()
	local a = M.hud_area and M.hud_area()
	if a then
		return a.x, a.y, a.w, a.h
	end
	local r = magic.ui.root
	return 0, 0, r.width, r.height
end

-- One percent of the box's shorter side (the root's, CSS's vmin), in UI units
local function vmin()
	local _, _, w, h = hud_box()
	return math.min(w, h) / 100
end

local function pad_of(V)
	return math.max(3, math.floor(0.55 * V + 0.5))
end

-- The least a text is drawn at, in UI units: 8 pixels on the screen
local function min_text()
	return math.ceil(8 / magic.ui.scale)
end

-- The state as this player sees it: theirs over everyone's
local function server_state(n, id, key)
	local own = mine[id] and mine[id].own
	if type(own) == "table" and own[key] ~= nil then
		return own[key]
	end
	-- ([KIT_STUNTS_PERF] kept till the server changes the node: module.lua's
	-- n.vgen)
	local c = n.vars
	if not (c and c.gen == n.vgen) then
		c = {gen = n.vgen}
		n.vars = c
	end
	local got = c[key]
	if not got then
		local v = n.node:GetVar("kit:" .. key)
		got = v:IsEmpty() and {} or {network.parse_json(v:GetString())}
		c[key] = got
	end
	return got[1]
end

-- [KIT_UI_PRESS_LOCAL] As the server has it, or this player's own press's
-- "shown" till it answers (M.ui_local)
local function state(n, id, key)
	local v = server_state(n, id, key)
	local p = key == "shown" and n.ui_shown
	if p then
		if M.holds(p, v) then
			M.wake((p.till - buildat.get_time_us()) / 1e6)
			return p.value
		end
		n.ui_shown = nil
	end
	return v
end

-- [KIT_UI_PRESS_LOCAL] What this player's press of a kit/ui_button (or a
-- cover, of `at_once`) does at once here, before the server's answer: {["<its id>"] = {
-- {output, to, what, input}...}}, the links of those on their screen as the
-- server tells them (kit_play_grants.h's send_ui_links()). what: "ui", an
-- element shown, hidden or toggled for them alone; else the type whose
-- client part has on_input
local ui_links = {}
buildat.sub_packet("kit:ui_links", function(data)
	local m = network.parse_json(data)
	ui_links = type(m) == "table" and m or {}
	log:verbose("kit: ui links told: " .. data:sub(1, 500))
end)

function M.ui_local(id, output)
	for _, l in ipairs(ui_links[tostring(id)] or {}) do
		local to = tonumber(l[2])
		local n = l[1] == output and P.nodes[to]
		if n and l[3] == "ui" then
			local now, on = state(n, to, "shown") == true, l[4] == "show"
			if l[4] == "toggle" then
				on = not now
			end
			if on ~= now or n.ui_shown then
				n.ui_shown = M.predicted(n.ui_shown, on, server_state(n, to, "shown"))
				log:info("kit: ui " .. to .. " " .. (on and "shown" or "hidden") ..
						" by the press of " .. id .. ", before the server's answer")
			end
		elseif n then
			M.part_input(n, l[3], l[4])
		end
	end
	M.wake()
end

-- [KIT_PIECES] The name of whose "player:<id>" or "bot:<id>" (or id) v is, one who
-- left by what this client saw of them or a kit/table's roster still says; none
-- known: somebody; v as it is if it is no such thing
local known = {}
local function name_of(v)
	local id = v:match("^%a+:(%d+)$") or v:match("^%d+$")
	local n = P.nodes[tonumber(id) or 0]
	local show = n and type(n.show) == "table" and n.show or {}
	if show.player_name then
		known[id] = tostring(show.player_name):gsub(" " .. id .. "$", "")
	elseif not id or n then
		return v
	end
	for nid, t in pairs(known[id] and {} or P.nodes) do
		local seats = t.node and state(t, nid, "seats")
		for _, s in ipairs(type(seats) == "table" and seats or {}) do
			known[id] = type(s) == "table" and tostring(s.by):match(":(%d+)$") == id and s.name or known[id]
		end
	end
	return known[id] or "somebody"
end

local function shown_text(s, value)
	local v = value
	-- [KIT_RECORDS] a kit/stopwatch's running time, {since = the server's
	-- c.now at its 0}: the seconds now by the shared time (controls.lua's),
	-- a tenth down so it never shows ahead; none yet: 0
	local run = type(v) == "table" and tonumber(v.since)
	local n
	if run then
		local now = M.shared_time and M.shared_time()
		n = math.floor(math.max(0, now and now - run or 0) * 10) / 10
		v = string.format("%.1f", n)
	elseif type(v) == "table" then
		v = network.write_json(v)
	end
	n = n or tonumber(v)
	v = tostring(v == nil and "" or v):sub(1, 200)
	s = tostring(s or ""):gsub("{value:time}", function()
		if not n then
			return v
		end
		local t = math.max(0, math.floor(n + 0.5))
		return string.format("%d:%02d", math.floor(t / 60), t % 60)
	end):gsub("{value:time1}", function()
		-- [KIT_RECORDS] to a tenth: 12.3, past a minute 1:02.3
		if not n and v ~= "" then
			return v
		end
		local t = math.max(0, math.floor((n or 0) * 10 + 0.5) / 10)
		local m = math.floor(t / 60)
		return m > 0 and string.format("%d:%04.1f", m, t - m * 60) or
				string.format("%.1f", t)
	end):gsub("{value:int}", function()
		-- ([KIT_SHIP] none yet, a count before its first: 0)
		return n and string.format("%.0f", n) or (v == "" and "0" or v)
	end):gsub("{value:name}", function()
		return name_of(v)
	end):gsub("{value}", function() return v end)
	return M.key_text((s:gsub("|", "\n")))
end

-- [KIT_UI_MARK_REMOVED] Whether an element is shown; a removed one is not
-- there: a rebuilt panel takes its children's elements along, and they are
-- dropped only at the next update(), which the editor's hit test may run
-- before
local function shown(el)
	local ok, v = pcall(function() return el.visible end)
	return ok and v
end

local function drop(r)
	-- (gone while held: let go)
	if r.down then
		r.press(false)
	end
	if r.el then
		pcall(function() r.el:Remove() end)
	end
	r.el, r.t, r.parts, r.edge, r.px, r.wrap = nil, nil, nil, nil, nil, nil
	r.rows = nil
	-- ([KIT_UI_MARK_REMOVED] the mark is under its panel's element: a rebuilt
	-- panel took it along, and a raise here stopped every update after)
	if r.mark then
		pcall(function() r.mark:Remove() end)
	end
	r.mark = nil
	r.geom, r.step, r.over = nil, nil, nil
	if r.cam_node then
		pcall(function() r.cam_node:Remove() end)
	end
	r.cam_node, r.cam, r.v3d, r.lines, r.lines_key = nil, nil, nil, nil, nil
	r.edit = nil
end

-- A layer of a shape: over those of a lower z, under the text (5)
local function part(r, z, col)
	local b = r.el:CreateChild("BorderImage")
	b.priority = z
	b.blendMode = magic.BLEND_ALPHA
	b.color = col
	return b
end

local ATLAS = nil
local function atlas()
	ATLAS = ATLAS or magic.cache:GetResource("Texture2D", "kit/hud_atlas.png")
	return ATLAS
end

-- The atlas's cell: index 0..31 the pie's steps 1..32, 32 the ring
local function cell(i)
	local x, y = (i % 8) * 128, math.floor(i / 8) * 128
	return magic.IntRect(x, y, x + 128, y + 128)
end
local function atlas_part(r, z, col, i)
	local b = part(r, z, col)
	b.texture = atlas()
	b.imageRect = cell(i)
	return b
end

local function fill_color(u)
	return color(u.color, u.source == "health" and
			magic.Color(0.85, 0.15, 0.15) or magic.Color(0.13, 0.78, 0.88))
end

-- [KIT_UI_CLIENT_PART] Its colour as make() gives it, again (a part's
-- color set or gone)
local function recolor(r, u)
	if u.kind == "bar" then
		if r.parts.fill then
			r.parts.fill.color = fill_color(u)
		end
	elseif u.kind ~= "own" then
		r.t:SetColor(color(u.color, magic.Color(1, 1, 1)))
	end
end

local function make(r, id, parent, in_panel)
	local u, el = r.ui, nil
	r.host = parent
	local shapes = u.style ~= "plain"
	-- [KIT_UI_COVER] a cover is one button: a tap on it no button of its own
	-- takes is its own (its elements, but those, take none)
	r.cover = u.kind == "panel" and u.screen == "cover"
	if u.kind == "button" or r.cover then
		el = parent:CreateChild("Button")
		-- ([KIT_UI_BUTTON_CLEAR] a plain one of background "none": see-through)
		if r.cover then
			el.color = magic.Color(0, 0, 0, 0)
			el:SetFocusMode(magic.FM_NOTFOCUSABLE)
		elseif shapes or u.background == "none" then
			el.color = magic.Color(0, 0, 0, 0)
		else
			el.defaultStyle = K.STYLE
			el:SetStyleAuto()
		end
		magic.SubscribeToEvent(el, "Pressed", function()
			r.press(true)
		end)
		magic.SubscribeToEvent(el, "Released", function()
			r.press(false)
		end)
	else
		el = parent:CreateChild("BorderImage")
		el.blendMode = magic.BLEND_ALPHA
		el.color = magic.Color(0, 0, 0, 0)
	end
	-- Under the editor's panels (-1); a panel over the rest, a cover (-55...-5)
	-- over those (-60) and Kit's other HUD (-58 at most: the kill feed, the rts
	-- camera's windows); in a panel, over its background
	local order = num(u.order, 0, -40, 40)
	el.priority = math.floor(in_panel and 60 + order or
			r.cover and -30 + num(order, 0, -25, 25) or
			u.kind == "panel" and -100 + order or -1000 + order)
	r.prio, r.prio_at = el.priority, el.priority
	el.bringToFront = false
	-- [KIT_PHONE_EDITING] Placed from the root's size (the hotbar centred
	-- held to the left): counted by the client's fit, a fit down moved it
	-- out as the root grew and held the UI small
	el:SetVar("FollowsRoot", "1")
	-- ([KIT_UI_INPUT_GATE] a press on it, on top there, is ours: press())
	el:SetVar("kit_ui", tostring(id))
	r.el = el
	r.parts = {}
	local p = r.parts
	local fill_col = fill_color(u)
	r.col_at = u.color
	r.pie = shapes and u.kind == "bar" and u.form == "pie"
	if r.pie then
		local bg, line = color(u.background, nil), color(u.border, nil)
		p.disc = bg and atlas_part(r, 1, bg, PIE_STEPS - 1)
		p.fill = atlas_part(r, 2, fill_col, PIE_STEPS - 1)
		p.ring = line and atlas_part(r, 3, line, PIE_STEPS)
	elseif shapes and u.kind ~= "own" then
		local bg, line = color(u.background, nil), color(u.border, nil)
		p.bg = bg and part(r, 1, bg)
		if u.kind == "bar" then
			p.fill = part(r, 2, fill_col)
		end
		if line then
			p.line = {part(r, 3, line), part(r, 3, line), part(r, 3, line),
				part(r, 3, line)}
		end
	elseif u.kind == "bar" then
		p.bg = part(r, 1, magic.Color(0.1, 0.1, 0.12))
		p.fill = part(r, 2, fill_col)
	elseif u.kind == "panel" then
		local bg = color(u.background, nil)
		p.bg = bg and part(r, 1, bg)
	end
	-- [KIT_LOBBY] A full screen's opaque base: no world under it
	r.full = u.kind == "panel" and u.screen == "full"
	r.whole = r.full or r.cover -- (it fills its box)
	if r.full then
		p.base = part(r, 0, magic.Color(0, 0, 0, 1))
	end
	r.has_bg = (p.bg or p.disc or p.base) and true or false
	-- A fitted label cut at the shape's edge
	el.clipChildren = u.kind == "bar" or u.kind == "button" or u.kind == "input" or
			u.kind == "chat" or u.kind == "view" or r.whole or
			(u.kind == "text" and num(u.width, 0, 0, 400) > 0)
	-- [KIT_LOBBY] The chat's lines (its field below, as an input's)
	if u.kind == "chat" then
		r.lines = el:CreateChild("Text")
		r.lines.priority = 5
		r.lines:SetTextEffect(magic.TE_SHADOW)
		r.lines:SetColor(color(u.color, magic.Color(1, 1, 1)))
	end
	-- [KIT_LOBBY] The view: a View3D of the scene by a camera of its own
	if u.kind == "view" and K.O.scene then
		r.cam_node = K.O.scene:CreateChild("kit_ui_view " .. id)
		r.cam = r.cam_node:CreateComponent("Camera")
		r.v3d = el:CreateChild("View3D")
		r.v3d.priority = 4
		r.v3d:SetName("kit view " .. id)
		r.v3d:SetFixedSize(16, 16)
		r.v3d:SetView(K.O.scene, r.cam, false)
		r.v3d.enabled = false
	end
	-- [KIT_TEXT_INPUT] An input's field (a focused LineEdit gets the IME and,
	-- on the web, the page's text input): Enter sends its line
	-- ("kit:ui_text" "<id> <text>"), empties it and gives the keys back
	-- ([KIT_LOBBY] a chat's: the line said in the chat)
	if u.kind == "input" or u.kind == "chat" then
		local f = el:CreateChild("LineEdit")
		f.defaultStyle = K.STYLE
		f:SetStyleAuto()
		f.priority = 6
		f:SetName("kit " .. u.kind .. " " .. id)
		f.maxLength = math.floor(num(u.max_length, u.kind == "chat" and 200 or 100,
				1, 200))
		r.edit = f
		magic.SubscribeToEvent(f, "TextFinished", function()
			local s = f.text
			f.text = ""
			magic.ui:SetFocusElement(nil)
			if E.editing or s == "" then
				return
			end
			if u.kind == "chat" then
				if chat then
					chat.say(s)
				end
				log:info("kit: ui chat " .. id .. " said (" .. #s .. " bytes)")
				return
			end
			buildat.send_packet("kit:ui_text", id .. " " .. s)
			log:info("kit: ui input " .. id .. " entered (" .. #s .. " bytes)")
		end)
	end
	r.t, r.t_op = el:CreateChild("Text"), nil
	r.t.priority = 5
	r.t:SetTextEffect(magic.TE_SHADOW)
	local a = tostring(u.anchor or "")
	r.t:SetTextAlignment(u.kind == "text" and (a:find("left") and magic.HA_LEFT or
			a:find("right") and magic.HA_RIGHT) or magic.HA_CENTER)
	if u.kind ~= "bar" and u.kind ~= "own" then
		r.t:SetColor(color(u.color, magic.Color(1, 1, 1)))
	end
	-- Edit mode's frame: four bars
	r.edge = {}
	for i = 1, 4 do
		local b = el:CreateChild("BorderImage")
		b.priority = 10
		b.visible = false
		r.edge[i] = b
	end
	el.enabled = true
	r.press = function(down)
		-- A press whose end never came (hidden while held, or slid off: no
		-- Released) ends first: the server takes no second one of it
		if down and r.down then
			r.press(false)
		elseif not down and not r.down then
			return
		end
		r.down = down
		if E.editing then
			return
		end
		local a = tostring(u.action or "")
		-- (said first: what the press does logs after it)
		if down then
			log:info("kit: ui " .. (r.cover and "cover " or "button ") .. id .. " pressed" ..
					(a ~= "" and " (action " .. a .. ")" or ""))
		end
		if a == "pause_menu" then
			-- [KIT_SCENE_PACKAGES] the app's pause menu (Esc's, the touch
			-- bar's Menu)
			if down and E.menu then
				E.menu.open()
			end
		elseif a == "mute" then
			-- [KIT_MUTE_BUTTON] the client's own mute (the preference,
			-- saved as from its settings)
			if down then
				local mute, db = buildat.get_sound()
				local ok, err = buildat.set_sound(not mute, db)
				log:info("kit: sound " .. (not ok and "not set: " .. tostring(err) or
						mute and "on" or "muted"))
			end
		elseif a ~= "" then
			M.press_action(a, down)
		else
			buildat.send_packet("kit:ui", id .. (down and " 1" or " 0"))
			M.ui_local(id, down and "pressed" or "released")
		end
	end
end

-- Where an element of w x h goes in a box of pw x ph by its anchor and
-- x, y: kept in the box. lift: the bottom's room taken (touch bars), a
-- number or ([KIT_TOUCH_THUMBS]) lift(x0, x1) over the element's stretch
local function place(u, w, h, pw, ph, lift, V)
	local a = tostring(u.anchor or "top_left")
	local x, y = num(u.x, 0, -400, 400) * V, num(u.y, 0, -400, 400) * V
	local px, py
	if a:find("left") then
		px = x
	elseif a:find("right") then
		px = pw - w - x
	else
		px = (pw - w) / 2 + x
	end
	px = math.max(0, math.min(pw - w, px))
	if a:find("top") then
		py = y
	elseif a:find("bottom") then
		py = ph - h - y
		local l = type(lift) == "function" and lift(px, px + w) or lift
		if l > 0 then
			py = math.min(py, ph - l - h - 4)
		end
	else
		py = (ph - h) / 2 + y
	end
	py = math.max(0, math.min(ph - h, py))
	return math.floor(px), math.floor(py)
end

-- What x, y (in percents, to 0.01) put it at px, py (a drag's end).
-- simplified: a bottom one as if no touch bars lifted it
local function from_place(u, w, h, pw, ph, px, py, V)
	local a = tostring(u.anchor or "top_left")
	local x, y
	if a:find("left") then
		x = px
	elseif a:find("right") then
		x = pw - w - px
	else
		x = px - (pw - w) / 2
	end
	if a:find("top") then
		y = py
	elseif a:find("bottom") then
		y = ph - h - py
	else
		y = py - (ph - h) / 2
	end
	return math.floor(x / V * 100 + 0.5) / 100,
			math.floor(y / V * 100 + 0.5) / 100
end

-- [KIT_PANEL_PARENT] The panel it is in: its parent, if a panel (the server
-- says, in the ui's look: a player's state has no parents)
local function panel_of(r)
	local p = tonumber(r.ui.panel) or 0
	return p >= 1 and math.floor(p) or nil
end

-- ---- Kit's own HUD: its placement from kit/game_rules ("kit:slots")
local OWN_KEYS = {health = {"style", "form", "direction", "label", "color",
	"background", "border", "size", "blink_below", "pulse_below", "anchor", "x",
	"y", "width",
	"height", "order"}, hotbar = {"anchor", "x", "y"}, feed = {"anchor", "x",
	"y"}, hint = {"anchor", "x", "y"}, item_line = {"anchor", "x", "y"}}
local OWN_LABEL = {hotbar = "Hotbar", feed = "Kill feed", hint =
	"Spectate hint", item_line = "Item line"}
local OWN_ANCHOR = {health = "bottom", hotbar = "bottom", feed = "top_right",
	hint = "bottom", item_line = "bottom"}
-- A frame's size, percent (the hotbar's by its slots)
local OWN_SIZE = {feed = {24, 7}, hint = {44, 3}, item_line = {30, 2.4}}

local function hud_rules()
	local h = M.game_rule and M.game_rule("hud")
	return type(h) == "table" and h or nil
end

local function own_ui(name)
	local h, u = hud_rules() or {}, {}
	for _, k in ipairs(OWN_KEYS[name]) do
		u[k] = h[name .. "_" .. k]
	end
	u.anchor = u.anchor or OWN_ANCHOR[name]
	if name == "health" then
		u.kind, u.source, u.text = "bar", "health", u.label
	else
		u.kind, u.text = "own", OWN_LABEL[name]
		local s = OWN_SIZE[name]
		u.width = s and s[1]
		u.height = s and s[2]
	end
	return u
end

-- A hotbar slot's square with its gap: in percents like the rest, no less
-- than a pointer (a finger) can pick
function M.hud_unit()
	return math.max(TOUCH and 44 or 30, math.floor(4.1 * vmin()))
end

-- Where one of Kit's own of w x h goes on the screen (UI units)
-- The room a finger's bars take at the bottom, and for what stands on the
-- hotbar there the hotbar's too: its unit is a finger's, not its percents.
-- simplified: by the default order, hotbar, item line, health, hint, as far
-- as they were dragged or not
-- ([KIT_TOUCH_THUMBS] x0, x1: the bars over that stretch only, the stacks
-- standing in the corners; what stands on the hotbar at least as high as the
-- hotbar was lifted. simplified: the hotbar's lift as last placed, within
-- half a second)
local hotbar_lift = {0, -1e9, 0}
local function own_lift(name, V, x0, x1)
	local r = magic.ui.root
	local top = TOUCH and M.touch_bar_top and M.touch_bar_top()
	if not top or (M.hud_area and M.hud_area()) then
		return 0
	end
	if x0 then
		top = M.touch_bar_top(x0, x1)
	end
	local lift = top and math.max(0, r.height - top) or 0
	local now = buildat.get_time_us()
	if name == "hotbar" then
		hotbar_lift = {lift, now, magic.time.frameNumber}
	end
	local line = math.max(16, 2.4 * V)
	local over = name == "item_line" and 1 or name == "health" and 2 or
			name == "hint" and 3 or nil
	if over and now - hotbar_lift[2] < 500000 then
		-- (one placed in this frame or the last is still there: asked for then,
		-- each such frame asked for another, two or four a second at rest)
		if hotbar_lift[1] > lift and magic.time.frameNumber - hotbar_lift[3] > 1 then
			M.wake(0.502 - (now - hotbar_lift[2]) / 1e6, "ui")
		end
		lift = math.max(lift, hotbar_lift[1])
	end
	return over and lift + M.hud_unit() + 4 + (over - 1) * (line + 4) or lift
end

-- [KIT_PHONE_EDITING] The top (UI y) of what stands on a finger's bars (the
-- hotbar, its item line, the health), for an app's own lines over them; nil
-- with no bars (the sweep of 2026-11-12: Workbench's hint ran into the
-- hotbar); [KIT_TOUCH_THUMBS] x0, x1 (UI): the line's stretch, bars beside
-- it not counted. simplified: by own_lift's default order, the hotbar's room
-- kept with no hotbar
function M.own_stack_top(x0, x1)
	local lift = own_lift("hint", vmin(), x0, x1)
	if lift == 0 then
		return nil
	end
	local _, by, _, bh = hud_box()
	return by + bh - lift - 4
end

-- [WIN_TEXT_CLIPS] The top (screen UI y) of Kit's own bottom frames shown
-- over x0..x1, if one of them reaches below y0; else nil. The editor's guide
-- goes over them (at 800x600 it ran over the hotbar's frame).
-- [KIT_RTS] game: the game's bottom panels and buttons instead, for an app's
-- hint line over them (Deepcore's build bar was half under Workbench's)
function M.own_frames_top(x0, x1, y0, game)
	local top, hit
	for _, r in pairs(U) do
		if (game and not r.own and (r.kind == "panel" or r.kind == "button") or
				not game and r.own) and r.el and r.w and shown(r.el) and not r.whole and
				tostring(r.ui.anchor):find("bottom") then
			local p = r.el.screenPosition
			if p.x < x1 and p.x + r.w > x0 then
				top = math.min(top or p.y, p.y)
				hit = hit or p.y + r.h > y0
			end
		end
	end
	return hit and top or nil
end

-- [KIT_RTS_PLAYTEST_1] The bottom of the game's frames anchored top_left (not
-- in a panel) over x0...x1, nil: none (rts.lua's Getting started goes under)
function M.game_top_left_bottom(x0, x1)
	local b
	for _, r in pairs(U) do
		if not r.own and not r.pr and not r.whole and r.el and r.w and r.h and shown(r.el) and
				tostring(r.ui.anchor) == "top_left" then
			local p = r.el.screenPosition
			if p.x < x1 and p.x + r.w > x0 then
				b = math.max(b or 0, p.y + r.h)
			end
		end
	end
	return b
end

function M.own_place(name, w, h)
	local bx, by, bw, bh = hud_box()
	local V = vmin()
	local x, y = place(own_ui(name), w, h, bw, bh, function(x0, x1)
		return own_lift(name, V, x0, x1)
	end, V)
	return x + bx, y + by
end

-- A Text of Kit's own placed by its rules, its font `pct` percent
local own_px = {}
function M.own_place_text(t, name, pct)
	local px = math.max(min_text(), math.floor(pct * vmin() + 0.5))
	if own_px[name] ~= px then
		own_px[name] = px
		t:SetFont(magic.cache:GetResource("Font", buildat.font_mono), px)
	end
	local a = tostring(own_ui(name).anchor)
	t:SetAlignment(magic.HA_LEFT, magic.VA_TOP)
	t:SetTextAlignment(a:find("left") and magic.HA_LEFT or a:find("right") and
			magic.HA_RIGHT or magic.HA_CENTER)
	local x, y = M.own_place(name, t.minWidth, t.height)
	t:SetPosition(x, y)
end

-- The parameters of an element written: an entity's own, or kit/game_rules'
-- for Kit's own HUD (the scene's over the root's; a new one on the root the
-- first time, the edits following once the state has it)
local rules_wait = nil
local function set_params(r, list)
	local prefix = r.own and r.own .. "_" or tostring(r.ui.prefix or "")
	if not r.own then
		for _, kv in ipairs(list) do
			K.send({op = "set", id = r.id, comp = r.comp, param = prefix .. kv[1],
				value = kv[2]})
		end
		return
	end
	local id, comp = M.rules_entity()
	if not id then
		if not rules_wait then
			K.send({op = "place", type = "kit/game_rules", pos = {0, 0, 0}})
			log:info("kit: ui: kit/game_rules placed to keep Kit's own HUD")
		end
		rules_wait = rules_wait or {}
		for _, kv in ipairs(list) do
			rules_wait[#rules_wait + 1] = {prefix .. kv[1], kv[2]}
		end
		return
	end
	for _, kv in ipairs(list) do
		K.send({op = "set", id = id, comp = comp, param = prefix .. kv[1],
			value = kv[2]})
	end
end

-- ---- One element's drawing

-- [KIT_STUNTS_PERF] Whether an element's property k is to be written (v
-- not what was written last; each write a call through the sandbox, some
-- 20 elements' each frame ~1.5 ms): what was written, per element
local function differs(r, k, v)
	local c = r.put
	if not c or r.put_el ~= r.el then
		c = {}
		r.put, r.put_el = c, r.el
	end
	if c[k] == v then
		return false
	end
	c[k] = v
	return true
end

local function fit_text(r, text, px, aw, ah, pw, pad)
	local key = text .. "|" .. px .. "|" .. tostring(aw) .. "|" .. tostring(ah) ..
			"|" .. pw
	if r.wrap ~= key then
		r.wrap = key
		local function put(p)
			if r.px ~= p then
				r.px = p
				r.t:SetFont(magic.cache:GetResource("Font", FONT), p)
			end
			r.t.text = ""
			r.t.text = text
			-- (its minWidth: its width read 0 a frame after)
			return r.t.minWidth
		end
		r.t:SetWordwrap(false)
		r.wrapped = false
		local tw, p = put(px), px
		if aw then
			local least = min_text()
			while (tw > aw or (ah and r.t.height > ah)) and p > least do
				p = math.max(least, math.min(p - 1,
						math.floor(p * aw / math.max(tw, 1))))
				tw = put(p)
			end
		elseif r.kind ~= "panel" and tw > pw - 2 * pad then
			r.t:SetWordwrap(true)
			r.wrapped = true
			tw = math.max(8, pw - 2 * pad)
		end
		r.tw = tw
		-- (its text set again: its width Urho3D's again)
		differs(r, "tw", nil)
	end
	if differs(r, "tw", r.tw) then
		r.t.width = r.tw
	end
end

-- [KIT_PLAYER_LIST] A player list's rows ({name, team colour, score}): a
-- name in its colour and a score each; returns the widest name, the
-- widest score and a row's height
local function player_rows(r, rows, px)
	r.rows = r.rows or {}
	local font = magic.cache:GetResource("Font", FONT)
	local white = color(r.ui.color, magic.Color(1, 1, 1))
	local nw, sw, lh = 0, 0, 0
	for i = 1, math.max(#rows, #r.rows) do
		local row, e = rows[i], r.rows[i]
		if row and not e then
			e = {n = r.el:CreateChild("Text"), s = r.el:CreateChild("Text")}
			for _, t in ipairs({e.n, e.s}) do
				t.priority = 5
				t:SetTextEffect(magic.TE_SHADOW)
			end
			r.rows[i] = e
		end
		e.n.visible, e.s.visible = row ~= nil, row ~= nil
		if row then
			local key = px .. "|" .. tostring(row[1]) .. "|" ..
					tostring(row[2]) .. "|" .. tostring(row[3])
			if e.key ~= key then
				e.key = key
				e.n:SetFont(font, px)
				e.s:SetFont(font, px)
				e.n.text = tostring(row[1]):sub(1, 40)
				e.s.text = tostring(row[3])
				e.n:SetColor(color(row[2], white))
				e.s:SetColor(white)
			end
			nw, sw = math.max(nw, e.n.minWidth), math.max(sw, e.s.minWidth)
			lh = math.max(lh, e.n.height)
		end
	end
	return nw, sw, lh
end

local function rect(b, x, y, w, h)
	b:SetPosition(math.floor(x), math.floor(y))
	b:SetFixedSize(math.max(0, math.floor(w)), math.max(0, math.floor(h)))
end

-- [KIT_SCENE_PACKAGES] A scene list's rows ({title, author, scene}): a
-- button each ("<title>, by <author>"), its press "kit:ui" "<id> 1|0
-- <row>"; placed in a column under the title (from y, w wide, rh high each
-- with a gap); returns the widest label and a row's height
local function list_rows(r, id, rows, px, V)
	r.rows = r.rows or {}
	local font = magic.cache:GetResource("Font", FONT)
	local white = color(r.ui.color, magic.Color(1, 1, 1))
	local lw, lh = 0, 0
	for i = 1, math.max(#rows, #r.rows) do
		local row, e = rows[i], r.rows[i]
		if row and not e then
			local b = r.el:CreateChild("Button")
			b.color = magic.Color(0, 0, 0, 0)
			b.priority = 4
			local bg = b:CreateChild("BorderImage")
			bg.blendMode = magic.BLEND_ALPHA
			bg.priority = 1
			local t = b:CreateChild("Text")
			t.priority = 5
			t:SetTextEffect(magic.TE_SHADOW)
			e = {b = b, bg = bg, t = t}
			local function press(down)
				if not E.editing then
					buildat.send_packet("kit:ui", id .. (down and " 1 " or " 0 ") .. i)
					if down then
						log:info("kit: ui list " .. id .. " row " .. i .. " pressed")
					end
				end
			end
			magic.SubscribeToEvent(b, "Pressed", function() press(true) end)
			magic.SubscribeToEvent(b, "Released", function() press(false) end)
			r.rows[i] = e
		end
		if e then
			e.b.visible = row ~= nil
		end
		if row then
			local label = tostring(row[1] or ""):sub(1, 60)
			local by = tostring(row[2] or "")
			if by ~= "" then
				label = label .. ", by " .. by:sub(1, 40)
			end
			-- ([KIT_UI_KEYS] focused: brighter, as a button under the pointer)
			local focus = M.ui_keys() and e.b:HasFocus()
			local key = px .. "|" .. label .. "|" .. tostring(focus)
			if e.key ~= key then
				e.key, e.label = key, label
				e.t:SetFont(font, px)
				e.t.text = label
				e.t:SetColor(white)
				local l = focus and 0.2 or 0
				e.bg.color = color(r.ui.border, nil, l) or
						magic.Color(0.5 + l, 0.5 + l, 0.5 + l, 0.6 + l)
			end
			lw = math.max(lw, e.t.minWidth)
			lh = math.max(lh, e.t.height)
		end
	end
	return lw, math.max(lh + math.floor(0.7 * V) * 2, TOUCH and 36 or
			math.floor(2.4 * V))
end

-- The layers at w x h, a bar's fill at f
local function dress(r, w, h, V, f)
	local p = r.parts
	local geom = w .. "x" .. h .. ":" .. tostring(f)
	if r.geom == geom then
		return
	end
	r.geom = geom
	if r.pie then
		if p.disc then rect(p.disc, 0, 0, w, h) end
		if p.ring then rect(p.ring, 0, 0, w, h) end
		local ins = math.floor(w * 0.1)
		rect(p.fill, ins, ins, w - 2 * ins, h - 2 * ins)
		-- The cell floor(f * 32): step 0 none
		local step = math.floor(f * PIE_STEPS)
		r.step = step
		p.fill.visible = step > 0
		if step > 0 then
			p.fill.imageRect = cell(step - 1)
		end
		return
	end
	local b = p.line and math.max(1, math.floor(0.2 * V + 0.5)) or 0
	if p.fill and r.ui.style == "plain" then
		b = 2
	end
	if p.base then rect(p.base, 0, 0, w, h) end
	if p.bg then rect(p.bg, 0, 0, w, h) end
	if p.line then
		rect(p.line[1], 0, 0, w, b)
		rect(p.line[2], 0, h - b, w, b)
		rect(p.line[3], 0, b, b, h - 2 * b)
		rect(p.line[4], w - b, b, b, h - 2 * b)
	end
	if p.fill then
		local iw, ih = w - 2 * b, h - 2 * b
		local d = tostring(r.ui.direction or "left_to_right")
		local x, y, fw, fh = b, b, iw, ih
		if d == "right_to_left" then
			fw = math.floor(iw * f)
			x = b + iw - fw
		elseif d == "bottom_to_top" then
			fh = math.floor(ih * f)
			y = b + ih - fh
		elseif d == "top_to_bottom" then
			fh = math.floor(ih * f)
		else
			fw = math.floor(iw * f)
		end
		rect(p.fill, x, y, fw, fh)
		p.fill.visible = f > 0
		r.fill_at = string.format("%d,%d %dx%d", x, y, fw, fh)
	end
end

-- [KIT_GOAL_PRIORITIES] Stacked lines: the highest priority (a goal's)
-- first, then by order, then by id
local function before(a, b)
	local pa, pb = num(a.ui.priority, 0, -100, 100), num(b.ui.priority, 0, -100, 100)
	if pa ~= pb then
		return pa > pb
	end
	local oa, ob = num(a.ui.order, 0, -40, 40), num(b.ui.order, 0, -40, 40)
	if oa ~= ob then
		return oa < ob
	end
	return a.id < b.id
end

-- [KIT_GOAL_PRIORITIES] A goal's when_holding for this player: "" always,
-- "none" no item tagged "weapon" in their hands, else one with that tag
local function holding(when)
	when = tostring(when or "")
	if when == "" then
		return true
	end
	local sheet = M.held_item and M.held_item() or nil
	local tag = when == "none" and "weapon" or when
	local has = false
	for _, t in ipairs(sheet and type(sheet.tags) == "table" and sheet.tags or {}) do
		has = has or t == tag
	end
	if when == "none" then
		return not has
	end
	return has
end

-- [KIT_HUD_OUTLINES] The HUD as edit mode draws it: all of it, a hidden
-- one dimmed, framed, Kit's own as boxes; but in the touch mode's Walk as in
-- play (shell.lua's M.hud_plain: its world shows only what is edited, the
-- HUD view the HUD)
local function framed()
	return E.editing and not (M.hud_plain and M.hud_plain())
end

-- Whether a click on it is ours, not the world's: in edit mode each (to
-- select it); in play what takes one; none in the Signals view's viewport
-- (the HUD view's frame and the touch mode's Walk area are the HUD's own)
local function clickable(r)
	local a = M.hud_area and M.hud_area()
	-- ([KIT_UI_COVER] a panel in a cover: the cover's)
	return not (a and a.signals) and (E.editing or r.cover or
			r.kind == "button" or r.kind == "input" or r.kind == "chat" or
			r.kind == "list" or (r.kind == "panel" and r.has_bg and
			not M.cover_of(r)))
end

-- [KIT_LAYOUT_AUTO] A panel's layout ("none", "column", "row"): "auto" a
-- row on a landscape screen (the HUD's box), a column on a portrait one;
-- and whether it was auto
local function layout_of(u)
	local l = tostring(u.layout or "none")
	if l ~= "auto" then
		return l, false
	end
	local _, _, w, h = hud_box()
	return w >= h and "row" or "column", true
end

-- A shown panel's stacked children placed (r.sx, r.sy, in it) and, where
-- its width or height is 0, its size fitted to them
local function stack(r, V)
	local u, kids = r.ui, {}
	for _, k in ipairs(r.kids or {}) do
		if k.on or framed() then
			kids[#kids + 1] = k
		else
			k.sx, k.sy = 0, 0
		end
	end
	table.sort(kids, before)
	local pad = pad_of(V)
	local gap = num(u.gap, 0, 0, 100) * V
	local lay, auto = layout_of(u)
	local row = lay == "row"
	local a = tostring(u.anchor or "")
	-- [KIT_LAYOUT_AUTO] An auto column: each child as wide as the panel's
	-- room (a phone's whole width), a view keeping its shape; at the bottom
	-- it stacks up from there, its first child lowest, as the row's first
	-- is at its left. simplified: a panel among them is widened, not laid
	-- out again
	if auto and not row then
		local inner = r.w - 2 * pad
		for _, k in ipairs(kids) do
			if k.kind == "view" then
				k.h = math.min(math.floor(k.h * inner / math.max(1, k.w)), r.ph)
			end
			k.w = inner
		end
		if a:find("bottom") then
			for i = 1, math.floor(#kids / 2) do
				kids[i], kids[#kids + 1 - i] = kids[#kids + 1 - i], kids[i]
			end
		end
	end
	local along, across = 0, 0
	for i, k in ipairs(kids) do
		along = along + (row and k.w or k.h) + (i > 1 and gap or 0)
		across = math.max(across, row and k.h or k.w)
	end
	-- (an auto row of no width the room's whole width too, the space between
	-- its children: the first at its left end, the last at its right, as a
	-- lobby's chat and view sat in the corners)
	local spread = 0
	if auto and row and #kids > 1 and num(u.width, 0, 0, 400) <= 0 then
		spread = math.max(0, (r.pw - 2 * pad - along) / (#kids - 1))
		along = along + spread * (#kids - 1)
	end
	local cw, ch = row and along or across, row and across or along
	local titled = r.text ~= ""
	-- ([KIT_LOBBY] a full screen's size the box's)
	if num(u.width, 0, 0, 400) <= 0 and not r.whole then
		r.w = math.min(math.max(cw, titled and r.tw or 0) + 2 * pad, r.pw)
	end
	if num(u.height, 0, 0, 400) <= 0 and not r.whole then
		r.h = math.min(ch + 2 * pad + r.title_h, r.ph)
	end
	r.empty = #kids == 0 and not titled and num(u.width, 0, 0, 400) <= 0 and
			not r.cover
	local at = 0
	for _, k in ipairs(kids) do
		if row then
			k.sx = pad + at
			-- ([KIT_LAYOUT_AUTO] an auto row's across by its anchor's side)
			local room = r.h - 2 * pad - r.title_h - k.h
			k.sy = pad + r.title_h + (not auto and room / 2 or
					a:find("bottom") and room or a:find("top") and 0 or room / 2)
			at = at + k.w + gap + spread
		else
			local room = r.w - 2 * pad - k.w
			k.sx = pad + (a:find("left") and 0 or a:find("right") and room or
					room / 2)
			k.sy = pad + r.title_h + at
			at = at + k.h + gap
		end
	end
end

-- The HUD in edit mode is the Walk and HUD views', and in the Signals view's
-- viewport with its Show HUD: 2D and 3D draw the world alone
local function edit_off()
	return E.editing and M.view ~= nil and M.view() ~= "walk" and
			M.view() ~= "hud" and not (M.hud_area and M.hud_area())
end

-- [KIT_LOBBY] In play none of it under a full screen (the screen's own
-- drawn here)
function M.hud_off()
	return edit_off() or (full_up ~= nil and not E.editing)
end

-- [KIT_LOBBY] The full screen up in play (its id; nil none): the world is not
-- drawn under it
function M.full_screen()
	return not E.editing and full_up or nil
end

-- [KIT_UI_COVER] The cover up in play, the topmost's id (nil: none): what is
-- under it takes no taps
function M.cover()
	return HUD[3]
end

-- [KIT_SCENE_PACKAGES] [KIT_TOUCH_MENU_OWN] On a touchscreen in play: whether
-- the game shows a button of action "pause_menu" a finger can press, on the
-- HUD or the screen up (Kit's own Menu not needed then): which and where it is
-- placed, and its middle (UI); nil: none
function M.own_menu_button()
	local r = full_menu
	if not (r and r.el) then
		return nil
	end
	local p, u = r.el.screenPosition, r.ui
	return table.concat({r.id, tostring(u.anchor), tostring(u.x), tostring(u.y)}, " "),
			p.x + r.w / 2, p.y + r.h / 2
end

-- [KIT_UI_COVER] The cover r is or is in (its panel's panel's too), nil: none
function M.cover_of(r)
	while r and not r.cover do
		r = r.pr
	end
	return r
end

-- Where the layout puts element r of its size (r.w, r.h) in its box
function M.place_of(r, V, lift)
	if r.whole then
		return 0, 0
	end
	-- ([KIT_SCENE_PACKAGES] in a full screen above the touch Menu over it)
	return place(r.ui, r.w, r.h, r.pw, r.ph,
			r.pr and (r.pr.whole and not E.editing and lift or 0) or
			r.own and function(x0, x1)
				return own_lift(r.own, V, x0, x1)
			end or lift, V)
end

-- [KIT_TEXT_KEEPS_CLEAR] Whether a `keep_clear` text's own size (r.clear.w, h)
-- is still that of these: not fitted twice a layout then. ("" r.wrap: another
-- size's font put on it, a pop's)
function M.clear_kept(r, text, px, W, H, pw, ph)
	local key = table.concat({text, px, W, H, pw, ph}, "|")
	if r.clear and r.clear.w and r.clear.key == key and r.wrap then
		return true
	end
	r.clear = {key = key}
	return false
end

-- [KIT_TEXT_KEEPS_CLEAR] The kit/ui_texts of `keep_clear` out of a panel, at
-- the top or the bottom, moved clear of the other elements shown at that edge
-- where one is over them as placed: wrapped in the width free beside them, as
-- tall as that takes; with less than a third of the box free (and less than it
-- needs), past them instead, as wide as it is. They move for the rest, which
-- move for none, and among themselves the later (before()) for the earlier: no
-- two for each other. Leaves r.w, r.h and r.kx, r.ky, what it is moved by.
-- Framed edit mode has them as placed.
-- simplified: for where the layout puts the others, not where a client part or
-- an animation moves them to; of Kit's own HUD for its health bar and its
-- hotbar, not the item line, the kill feed and the hint, which come and go
function M.keep_clear(list, V, bw, bh, pad, lift, frame)
	local texts, boxes = {}, {}
	local function box(r, edge, x, y)
		boxes[#boxes + 1] = {edge = edge, x = x, y = y, w = r.w, h = r.h}
	end
	for _, id in ipairs(list) do
		local r = U[id]
		r.kx, r.ky = nil, nil
		local edge = tostring(r.ui.anchor or ""):match("^%a+")
		if r.el and not r.pr and (r.on or r.own == "hotbar") and not r.skip and not r.empty and
				r.layer == "hud" and (edge == "top" or edge == "bottom") then
			if r.ui.keep_clear and r.kind == "text" and not frame then
				texts[#texts + 1] = {r = r, edge = edge}
			else
				local x, y = M.place_of(r, V, lift)
				box(r, edge, x, y + (r.dy or 0))
				r.clear = nil
			end
		else
			r.clear = nil
		end
	end
	table.sort(texts, function(a, b) return before(a.r, b.r) end)
	local gap = math.floor(math.max(4, 0.8 * V))
	for _, t in ipairs(texts) do
		local r, c, top = t.r, t.r.clear, t.edge == "top"
		if not c.w then
			c.w, c.h, c.px = r.w, r.h, r.px
		end
		local x, y = M.place_of(r, V, lift)
		local near, key = {}, {x, y}
		local function over(b, y0, h)
			return b.y < y0 + h and y0 < b.y + b.h
		end
		local function across(b)
			return b.x < x + c.w and x < b.x + b.w
		end
		local hit = false
		for _, b in ipairs(boxes) do
			if b.edge == t.edge then
				near[#near + 1] = b
				key[#key + 1] = table.concat({b.x, b.y, b.w, b.h}, ",")
				hit = hit or (across(b) and over(b, y, c.h))
			end
		end
		key = table.concat(key, " ")
		if c.near ~= key then
			c.near, c.nw, c.nh, c.kx, c.ky = key, c.w, c.h, 0, 0
			local W, H = num(r.ui.width, 0, 0, 400) * V, num(r.ui.height, 0, 0, 400) * V
			local room, lo, hi
			local h = c.h
			-- (a narrower one is taller, and may meet more of them)
			for _ = 1, hit and #near + 1 or 0 do
				lo, hi = 0, bw
				for _, b in ipairs(near) do
					if over(b, top and y or y + c.h - h, h) then
						if b.x + b.w / 2 < x + c.w / 2 then
							lo = math.max(lo, b.x + b.w + gap)
						else
							hi = math.min(hi, b.x - gap)
						end
					end
				end
				if hi - lo < math.min(c.w, bw / 3) then
					room = nil
					break
				elseif room == hi - lo then
					break
				end
				room = hi - lo
				fit_text(r, r.text, c.px, nil, nil, room, pad)
				c.nw = math.floor(math.min(room, W > 0 and W or r.tw + 2 * pad))
				c.nh = math.max(H, r.t.height + math.floor(pad * 0.7) * 2)
				h = math.max(h, c.nh)
			end
			if room then
				r.w, r.h = c.nw, c.nh
				local px = M.place_of(r, V, lift)
				c.kx = math.max(lo, math.min(hi - c.nw, px)) - px
			else
				-- (as it is by itself; under them, or at the bottom over them)
				c.nw, c.nh = c.w, c.h
				fit_text(r, r.text, c.px, W > 0 and W - 2 * pad or nil,
						W > 0 and H > 0 and H - 2 or nil, bw, pad)
				local at = y
				for _ = 1, hit and #near or 0 do
					for _, b in ipairs(near) do
						if across(b) and over(b, at, c.h) then
							at = top and b.y + b.h + gap or b.y - c.h - gap
						end
					end
				end
				c.ky = math.max(0, math.min(bh - c.h, at)) - y
			end
			local said = not hit and "nothing over it" or room and
					"beside the others, in a width of " .. math.floor(room) or
					"past the others, by " .. math.floor(c.ky)
			if r.clear_said ~= said then
				r.clear_said = said
				log:info("kit: ui " .. tostring(r.id) .. " keeps clear: " .. said)
			end
		end
		r.w, r.h, r.kx, r.ky = c.nw, c.nh, c.kx, c.ky
		x, y = M.place_of(r, V, lift)
		box(r, t.edge, x + r.kx, y + r.ky)
	end
end

-- Whether a finger can press button r now: big enough, seen (op: its opacity,
-- its panels' in it) and it, or the panel it is in, the top at its middle (no
-- window, no other element over it; Kit's own touch bars go by this: not
-- counted)
-- simplified: what lies over it within its own panel is not looked at
-- (GetTopElementAt hands out the root's children alone)
function M.ui_in_reach(r, op)
	local sc, p, top = magic.ui.scale, r.el.screenPosition, r
	while top.pr do
		top = top.pr
	end
	if op < 0.2 or r.w < 16 or r.h < 16 then
		return false
	end
	local x, y = (p.x + r.w / 2) * sc, (p.y + r.h / 2) * sc
	local _, t = M.over_ui(x, y)
	if t and t:GetVar("kit_bar") ~= "" then
		t = M.under_bars(x, y)
	end
	return t ~= nil and t:GetVar("kit_ui") == tostring(top.id)
end

-- [KIT_LOBBY] The layer a UI element is on: a screen's id, or "hud" (nil: no
-- such element drawn)
function M.layer_of(id)
	local r = id and U[id]
	return r and r.layer or nil
end

-- [KIT_VIEW_FRAME] kit/ui_view's camera framing entity tg as kit/controls'
-- frame would (M.frame_view) to the picture's shape (last laid out), u's
-- projection; no shadows; drawn again as the fit changes, else at most `fps`
-- times a second (0: every frame), only while shown. Each second's count of
-- drawings said as it changes. False: tg not here
local function frame_view(r, u, id, tg)
	local eye = K.O.camera
	if not eye or not r.cam or not M.frame_view then
		return false
	end
	local cam = eye:GetComponent("Camera")
	local w, h = r.v3d.width, r.v3d.height
	local proj = tostring(u.projection or "controls")
	local pos, rot, size, m = M.frame_view(tg, w / math.max(1, h),
			proj ~= "controls" and proj == "ortho" or nil, cam.fov)
	if not pos then
		return false
	end
	r.cam_node.position, r.cam_node.rotation = pos, rot
	r.cam.fov, r.cam.nearClip, r.cam.farClip = cam.fov, cam.nearClip, cam.farClip
	r.cam.orthographic = size ~= nil
	if size then
		r.cam.orthoSize = size
	end
	if not r.no_shadows then
		r.no_shadows = true
		r.cam.viewOverrideFlags = magic.VO_DISABLE_SHADOWS
	end
	local rp = K.O.viewport and K.O.viewport().renderPath or
			(M.play_path and M.play_path())
	if rp and r.rp ~= rp then
		r.rp = rp
		r.v3d:GetViewport().renderPath = rp
	end
	local key = string.format("%dx%d %.3f,%.3f,%.3f %.4f,%.4f,%.4f,%.4f %s", w, h,
			pos.x, pos.y, pos.z, rot.w, rot.x, rot.y, rot.z, size or "")
	local now = buildat.get_time_us() / 1e6
	local fps = num(u.fps, 10, 0, 60)
	local d = r.vdraw or {at = 0, since = now, n = 0, frames = 0}
	r.vdraw = d
	if r.vis and (key ~= d.key or fps == 0 or now - d.at >= 1 / fps) then
		r.v3d:QueueUpdate()
		d.at, d.n = now, d.n + 1
	elseif r.vis then
		M.wake(d.at + 1 / fps - now, "ui") -- (what this frame changed)
	end
	if key ~= d.key then
		d.key = key
		log:info(string.format("kit: ui view %s framed entity %d on %dx%d: %s %.2f%s",
				tostring(id), tg, w, h, size and "ortho size" or "distance", m,
				r.cam.viewOverrideFlags == magic.VO_DISABLE_SHADOWS and
				", no shadows" or ""))
	end
	d.frames = d.frames + 1
	if now - d.since >= 1 then
		local said = d.n .. " of " .. d.frames
		if said ~= d.said then
			d.said = said
			log:info("kit: ui view " .. tostring(id) .. " drawn " .. said ..
					" frames in a second")
		end
		d.since, d.n, d.frames = now, 0, 0
	end
	return true
end

-- [KIT_LOBBY] kit/ui_view's camera at the body of player `id`, as this
-- client's own is from its body (its turn, its offset; a side camera's
-- lead too). False: nobody to follow. ([KIT_VIEW_FRAME] u's target tg
-- instead: frame_view)
local function follow(r, id, u, eid, tg)
	if tg > 0 then
		return frame_view(r, u, eid, tg)
	end
	local eye = K.O.camera
	local at = id > 0 and M.body_at and M.body_at(id)
	if not at or not eye or not r.cam then
		return false
	end
	local cam = eye:GetComponent("Camera")
	-- ([KIT_SPECTATE_CAMERA] from what the camera follows: a watched player's,
	-- a camera_target's)
	local own = M.camera_follows and M.camera_follows()
	local cp = eye.worldPosition
	local ox, oy, oz = 0, 2, -6
	if own then
		ox, oy, oz = cp.x - own.x, cp.y - own.y, cp.z - own.z
	end
	r.cam_node.position = magic.Vector3(at.x + ox, at.y + oy, at.z + oz)
	-- (its look's direction; no roll)
	r.cam_node.direction = eye.worldDirection
	r.cam.fov, r.cam.nearClip, r.cam.farClip = cam.fov, cam.nearClip, cam.farClip
	r.cam.orthographic, r.cam.orthoSize = cam.orthographic, cam.orthoSize
	-- (the play view's lighting, where Kit's is drawn)
	-- ([KIT_STUNTS_PERF] Kit's play view's where the app has no O.viewport:
	-- the default path under the physical HDR was raw radiance, white)
	local rp = K.O.viewport and K.O.viewport().renderPath or
			(M.play_path and M.play_path())
	if rp and r.rp ~= rp then
		r.rp = rp
		r.v3d:GetViewport().renderPath = rp
	end
	return true
end

-- [KIT_AIRSHIPS_2] kit/pause_menu_action: an item in the app's pause menu
-- (E.menu), its label while its entity is here, shown and in play. A press
-- is a button's (kit:ui), pressed and let go at once.
-- simplified: the menu takes no item away, so one stays (labelled nil,
-- not shown) for each such entity this client has seen
local menu_items = {}
local function menu_item(id, n, u)
	local it = menu_items[id]
	if not it then
		if not E.menu then
			return
		end
		it = {}
		menu_items[id] = it
		E.menu.add(function()
			if not it.n or not E.running or E.editing or
					state(it.n, id, "shown") ~= true then
				return nil
			end
			return tostring(it.text or "")
		end, function()
			log:info("kit: menu item " .. id .. " pressed")
			buildat.send_packet("kit:ui", id .. " 1")
			buildat.send_packet("kit:ui", id .. " 0")
		end, {order = num(u.order, 50, 1, 99)})
	end
	it.n, it.text, it.seen = n, u.text, true
end

-- [KIT_LAYOUT_AUTO] **The keyboard**: while a field (an input's, a chat's)
-- has the focus in play and the on-screen keyboard is up
-- (buildat.keyboard_height()), the field's top-level group -- the element
-- under the HUD or the full screen it sits in -- is lifted for the field
-- to sit above the keyboard, over what is above it (its top off the screen
-- if it must); back down as either goes. An offset of the group's place
-- alone, once the frame's layout is done: the UI root's size and the
-- client's UI fit are left alone (the fit holds while a field is focused
-- on a touchscreen, and Kit's elements follow the root)
local lifted, lifted_log = nil, nil
local function lift_for_keyboard(play)
	local f = magic.ui.focusElement
	local fid = play and f and f:GetTypeName() == "LineEdit" and
			tonumber(f:GetName():match("^kit %a+ (%d+)$"))
	local r = fid and U[fid]
	local kb = r and r.edit and r.el and buildat.keyboard_height() or 0
	local g, dy = r, 0
	-- (from where the layout has it, which writes a place only as it changes)
	local at = lifted and lifted.el and lifted.put_el == lifted.el and lifted.put.pos
	if at then
		local x, y = at:match("(%S+) (%S+)")
		lifted.el:SetPosition(tonumber(x), tonumber(y))
	end
	if kb > 0 then
		while g.pr and not g.pr.whole do
			g = g.pr
		end
		local room = magic.ui.root.height - kb - 4
		dy = math.max(0, math.floor(r.edit.screenPosition.y + r.edit.height - room))
	end
	if dy == 0 then
		g = nil
	end
	if lifted and lifted ~= g then
		if lifted.el then
			lifted.el.priority = lifted.prio0
		end
		lifted.prio0 = nil
	end
	lifted = g
	if g then
		-- (over the rest of its layer)
		g.prio0 = g.prio0 or g.el.priority
		g.el.priority = g.pr and 150 or -2
		local p = g.el.position
		g.el:SetPosition(p.x, p.y - dy)
	end
	local line = g and string.format("%s by %d, the field %d at %d to %d " ..
			"over the keyboard at %d", tostring(g.id), dy, fid,
			r.edit.screenPosition.y, r.edit.screenPosition.y + r.edit.height,
			magic.ui.root.height - kb) or "none"
	if line ~= lifted_log then
		lifted_log = line
		log:info("kit: ui lifted for the keyboard: " .. line)
	end
end

-- [KIT_UI_KEYS] The page: its id, its items ({el, key, button, label}),
-- the focused one's index (at the last update or key) and its key and
-- element, its focus elsewhere (a window over it)
local KP = {id = nil, items = {}, at = nil, key = nil, el = nil}

-- Whether a shown panel takes the keys, and after how long (seconds): an
-- over screen once its player has been out of play a moment (the screen
-- and the player's state come by different ways: a run's over screen is
-- up a few frames before its player is back in play)
local function takes_keys(r)
	local k = tostring(r.ui.keyboard or "auto")
	if k ~= "auto" then
		return k == "on", 0
	end
	local s = tostring(r.ui.screen or "none")
	if s == "over" or s == "cover" then
		return M.out_of_play ~= nil and M.out_of_play(), 0.3
	end
	return s == "full", 0
end

-- A shown panel's items in its order, a panel in it at its place
local function page_items(p, out)
	local kids = {}
	for _, k in ipairs(p.kids or {}) do
		if k.el and k.el.visible then
			kids[#kids + 1] = k
		end
	end
	table.sort(kids, before)
	for _, k in ipairs(kids) do
		if k.kind == "button" then
			out[#out + 1] = {el = k.el, key = tostring(k.id), button = true,
				label = k.text}
		elseif k.edit then
			out[#out + 1] = {el = k.edit, key = tostring(k.id),
				label = "kit " .. k.kind .. " " .. k.id}
		elseif k.kind == "list" then
			for i = 1, k.list_n or 0 do
				local e = k.rows[i]
				out[#out + 1] = {el = e.b, key = k.id .. ":" .. i, button = true,
					label = e.label}
			end
		elseif k.kind == "panel" then
			page_items(k, out)
		end
	end
	return out
end

-- (false for a removed one)
local function has_focus(el)
	local ok, f = pcall(function() return el:HasFocus() end)
	return ok and f
end

local function focus_item(i, why)
	local it = KP.items[i]
	it.el:SetFocus(true)
	KP.at, KP.key, KP.el = i, it.key, it.el
	if why then
		log:info("kit: ui keys: " .. why .. " " .. tostring(it.label))
	end
end

-- Each update: the page (nil: none) and its focus
local function keys_page(id)
	local items = id and page_items(U[id], {}) or {}
	local at = nil
	for i, it in ipairs(items) do
		if it.el:HasFocus() then
			at = i
		end
	end
	local was = KP.items
	KP.items = items
	if id ~= KP.id then
		-- (a button of the one gone pressed by no key: its focus dropped)
		for _, it in ipairs(was) do
			if has_focus(it.el) then
				magic.ui:SetFocusElement(nil)
			end
		end
		KP.id, KP.at, KP.key, KP.el = id, nil, nil, nil
		local labels = {}
		for i, it in ipairs(items) do
			if (i == at or (it.button and not at)) and not KP.key then
				focus_item(i)
			end
			labels[#labels + 1] = it.label
		end
		log:info("kit: ui keys: " .. (id and "page " .. id .. ": " ..
				table.concat(labels, " | ") .. (KP.key and ", " ..
				tostring(items[KP.at].label) .. " focused" or "") or "none"))
		return
	end
	-- (a removed one: a rebuild took the focus with it)
	local gone = KP.el and not pcall(function() return KP.el.visible end)
	if at then
		KP.at, KP.key, KP.el = at, items[at].key, items[at].el
	elseif id and KP.key and (magic.ui.focusElement == nil or gone) then
		-- Nothing focused: the button that was, again (a window over the page
		-- gone, a click beside it), a field made anew too; a field let go of
		-- stays so (its Enter)
		for i, it in ipairs(items) do
			if it.key == KP.key and (it.button or gone) then
				focus_item(i, "back to")
				return
			end
		end
		KP.at = nil
	else
		KP.at = nil
	end
end

-- Whether the page has the keys: play gets none of them then
function M.ui_keys()
	return KP.id ~= nil and #KP.items > 0 and not E.editing
end

magic.SubscribeToEvent("KeyDown", function(_, data)
	local key = data:GetInt("Key")
	local tab = key == magic.KEY_TAB
	if not (tab or key == magic.KEY_UP or key == magic.KEY_DOWN) or
			not M.ui_keys() or (K.O.paused and K.O.paused()) or
			(E.menu and E.menu.held()) then
		return
	end
	-- (Urho3D's UI moved a Tab's focus already, by its children's order and
	-- hidden ones too: the page's goes from where it was)
	local at = tab and KP.at or nil
	if not at then
		for i, it in ipairs(KP.items) do
			if has_focus(it.el) then
				at = i
			end
		end
		-- (the focus another window's: its key)
		if not at and magic.ui.focusElement ~= nil then
			return
		end
	end
	local back = key == magic.KEY_UP or (tab and
			data:GetInt("Qualifiers") == magic.QUAL_SHIFT)
	local n = #KP.items
	local i = at and (at - 1 + (back and -1 or 1)) % n + 1 or (back and n or 1)
	focus_item(i, "to")
end)

-- [KIT_UI_EMPHASIS] A text's or a bar's `appear` (fade, slide, pop) as it
-- comes up, `on_change` pop as its text (a bar's value) changes (pop_words:
-- not as its digits alone do, a clock's tick), a bar's `pulse_below` while
-- under that fraction; a panel's appear fade or slide. In play and
-- unframed edit mode. Returns a scale about its centre (drawn only: the
-- layout and its neighbours keep its size), an opacity and a dy (UI units).
-- The state on its entity (r.n) so an element made anew keeps it; the first
-- draw of one shown at once appears too.
local EM_T = 0.3
local function emphasis(r, u, now, frame)
	local ap, oc = u.appear or "none", u.on_change or "none"
	local pb = r.kind == "bar" and tonumber(u.pulse_below) or 0
	if frame or (ap == "none" and oc == "none" and pb <= 0) or
			(r.kind ~= "text" and r.kind ~= "bar" and r.kind ~= "panel") then
		return 1, 1, 0
	end
	local at = r.n or r
	local m = at.em or {}
	at.em = m
	local key = r.kind == "bar" and tostring(r.value) or
			(r.counting and "" or r.text)
	if oc == "pop_words" then
		key = key:gsub("%d", "")
	end
	-- (one cut short by edit mode over by now)
	if m.what and now - m.t0 >= EM_T then
		m.what = nil
	end
	if r.vis and not m.vis and ap ~= "none" then
		m.what, m.t0 = ap, now
		log:info("kit: ui " .. tostring(r.id) .. " appear " .. ap)
	elseif r.vis and oc ~= "none" and m.key ~= nil and key ~= m.key and
			m.what ~= ap then
		m.what, m.t0 = "change", now
		log:info("kit: ui " .. tostring(r.id) .. " change pop")
	end
	m.vis, m.key = r.vis, key
	local s, op, dy = 1, 1, 0
	local t = m.what and (now - m.t0) / EM_T or 1
	if t >= 1 or not r.vis then
		m.what = nil
	elseif m.what == "fade" then
		op = 1 - (1 - t) ^ 3
	elseif m.what == "slide" then
		op = 1 - (1 - t) ^ 3
		dy = (1 - op) * 3 * (tostring(u.anchor):find("top") and -1 or 1)
	elseif m.what == "pop" then
		-- (an ease out past 1 and back: 0.5 to ~1.05 to 1)
		local q = t - 1
		s, op = 0.5 + 0.5 * (1 + 2.70158 * q ^ 3 + 1.70158 * q ^ 2),
				math.min(1, t * 3)
	elseif m.what == "change" then
		s = 1 + 0.25 * math.sin(math.pi * t)
	end
	local pulse = pb > 0 and r.vis and (r.frac or 1) < pb
	if pulse ~= (m.pulse or false) then
		m.pulse = pulse
		log:info("kit: ui " .. tostring(r.id) .. " pulse " ..
				(pulse and "on" or "off"))
	end
	if pulse then
		local p = 0.5 - 0.5 * math.cos(now * 2 * math.pi * 1.25)
		s, op = s * (1 + 0.06 * p), op * (1 - 0.4 * p)
	end
	if m.what or pulse then
		M.wake(nil, "ui")
	end
	-- (a panel's contents can't grow with it)
	if r.kind == "panel" then
		s = 1
	end
	return s, op, dy
end

local function update()
	local root = magic.ui.root
	for _, it in pairs(menu_items) do
		it.seen = nil
	end
	local play = E.running and not E.editing
	-- (edit mode unframed: what is shown as in play)
	local frame = framed()
	local live = play or (E.editing and not frame)
	local V = vmin()
	local pad = pad_of(V)
	local bx, by, bw, bh = hud_box()
	BOX[1], BOX[2], BOX[3], BOX[4], BOX[5] = bx, by, bw, bh, V
	-- The ones there now; a panel before what is in it
	local list = {}
	for id, n in pairs(P.nodes) do
		local raw = n.show_raw
		local show = type(n.show) == "table" and n.show or nil
		if show and type(show.ui) == "table" and show.ui.kind == "menu" then
			menu_item(id, n, show.ui)
		elseif show and type(show.ui) == "table" then
			local r = U[id]
			-- ([KIT_PLAYER_PARAMS] this player's own fields over the show's)
			local own = own_params[tostring(id)]
			local u = show.ui
			if type(own) == "table" then
				raw = tostring(raw) .. network.write_json(own)
				u = {}
				for k, v in pairs(show.ui) do
					u[k] = v
				end
				for k, v in pairs(own) do
					u[k] = v
				end
			end
			if not r or r.raw ~= raw or r.node ~= n.node then
				if r then
					drop(r)
				end
				r = {id = id, raw = raw, ui = u, base = u, kind = tostring(u.kind),
					node = n.node, comp = tonumber(u.comp) or 0}
				U[id] = r
			end
			r.n, r.seen = n, true
			-- ([KIT_UI_CLIENT_PART] its client part's fields over them, M.ui_api)
			if r.cp_v ~= n.ui_v then
				r.cp_v, r.pui = n.ui_v, nil
				if n.ui_set then
					r.pui = {}
					for k, v in pairs(r.base) do
						r.pui[k] = v
					end
					for k, v in pairs(n.ui_set) do
						if k ~= "dx" and k ~= "dy" and k ~= "opacity" then
							r.pui[k] = v
						end
					end
				end
			end
			r.ui = not frame and r.pui or r.base
			list[#list + 1] = id
		end
	end
	local function depth(id)
		local d, r = 0, U[id]
		while r and panel_of(r) and d < 8 do
			d = d + 1
			r = U[panel_of(r)]
		end
		return d
	end
	table.sort(list, function(a, b)
		local da, db = depth(a), depth(b)
		if da ~= db then
			return da < db
		end
		return a < b
	end)
	-- Kit's own, once the rules are here
	if hud_rules() then
		for name in pairs(OWN_KEYS) do
			local id = "own:" .. name
			local u = own_ui(name)
			local raw = network.write_json(u)
			local r = U[id]
			if not r or r.raw ~= raw then
				if r then
					drop(r)
				end
				r = {id = id, raw = raw, ui = u, kind = u.kind, own = name}
				U[id] = r
			end
			r.seen = true
			list[#list + 1] = id
		end
	end
	for id, r in pairs(U) do
		if not r.seen then
			drop(r)
			U[id] = nil
		end
		r.seen = nil
	end
	for _, it in pairs(menu_items) do
		if not it.seen then
			it.n = nil
		end
	end
	-- ([KIT_TOUCH_THUMBS] over an element's stretch: the stacks stand in
	-- the corners. simplified: the tallest bar's over it, not its rectangle's)
	local lift = 0
	if TOUCH and M.touch_bar_top then
		local top = M.touch_bar_top()
		lift = top and not (M.hud_area and M.hud_area()) and function(x0, x1)
			local t = M.touch_bar_top(x0, x1)
			return t and math.max(0, root.height - t) or 0
		end or 0
		if top ~= bars_at then
			bars_at = top
			log:info("kit: ui touch bars at y " .. tostring(top))
		end
	end
	local sel = M.selected and M.selected() or nil
	if own_sel and own_sel.entity ~= sel then
		own_sel = nil
	end
	local wants = false
	local menu_on = false
	-- A placed health bar up instead of the rules' own
	local placed_health = false
	-- [KIT_LOBBY] the full screen up (the first of the list's); [KIT_UI_COVER]
	-- the topmost cover's record
	local up, cov = nil, nil
	-- First each one's parent, shown state and size
	for _, id in ipairs(list) do
		local r = U[id]
		r.kids = nil
		r.sx, r.sy, r.empty = nil, nil, nil
	end
	local hp, hp_max = nil, nil
	if M.my_health then
		hp, hp_max = M.my_health()
	end
	for _, id in ipairs(list) do
		local r = U[id]
		local u = r.ui
		local pid = panel_of(r)
		local pr = pid and U[pid] or nil
		-- In a panel only while it is drawn
		local parent = root
		if pid then
			parent = pr and pr.kind == "panel" and pr.el or nil
		end
		-- (its panel's element, the same object while it is there; the
		-- root's wrapper is a new one each time it is read)
		local key = pid and parent or false
		if r.el and r.pkey ~= key then
			drop(r)
		end
		if parent and not r.el then
			make(r, id, parent, pid ~= nil)
			r.pkey = key
		end
		if r.el then
			r.pr = pr
			-- [KIT_LOBBY] a screen's own layer, the rest its panel's
			r.layer = (u.kind == "panel" and (u.screen == "full" or
					u.screen == "over" or r.cover)) and id or (pr and pr.layer) or "hud"
			local value
			if r.own then
				local rules_on = M.game_rule("show_health") ~= false
				if r.own == "health" then
					r.on = rules_on and M.slots_own() and hp ~= nil and
							(P.hands and true or false) and not placed_health
					r.skip = not rules_on
				else
					r.on = false
					r.skip = (r.own == "hotbar" and (not M.slots_own() or
							(tonumber(M.game_rule("hotbar")) or 0) <= 0)) or
							(r.own == "item_line" and M.slots_own())
				end
				value = hp
			else
				r.on = state(r.n, id, "shown") == true and (not pr or pr.on)
				-- [KIT_HUD_BUTTONS_MOUSE_LOOK] No button out of a panel in mouse
				-- look (nothing clicks it there): a touchscreen's, a free
				-- pointer's (top-down); a key (its kit/action) or a panel the
				-- way to it otherwise
				if u.kind == "button" and not pid and not TOUCH and
						not (M.pointer_free and M.pointer_free()) then
					r.on = false
				end
				value = state(r.n, id, "value")
				-- [KIT_RECORDS] clear_after: each value set (its count, sets)
				-- shown that long, then none. simplified: from when this client
				-- saw it (an element made anew, a scene come back to, shows
				-- the last one again); a server stamp would cut it to the rest
				local clear = tonumber(u.clear_after) or 0
				if clear > 0 then
					local sets = state(r.n, id, "sets")
					local now = buildat.get_time_us() / 1e6
					if sets ~= r.sets then
						r.sets, r.set_at = sets, now
					end
					if r.set_at and now - r.set_at >= clear then
						value = nil
					elseif r.set_at then
						M.wake(clear - (now - r.set_at), "ui")
					end
				end
				-- [KIT_GOALS] a goal with no line
				if u.stack and tostring(u.text or "") == "" then
					r.on, r.empty = false, true
				end
				-- [KIT_GOAL_PRIORITIES] only while holding what it asks
				if r.on and not holding(u.holding) then
					r.on = false
				end
				if u.source == "health" then
					value = hp
					placed_health = placed_health or (r.on and hp ~= nil)
				end
				if r.full and r.on and not up then
					up = id
				end
				if r.cover and r.on and not (cov and cov.prio > r.prio) then
					cov = r
				end
			end
			r.value = value
			local pw = pr and pr.w or bw
			local ph = pr and pr.h or bh
			local top = 0
			if pr then
				-- Under its panel's title, inside its edge
				top = pr.title_h or 0
				pw, ph = pw - 2 * pad, ph - 2 * pad - top
			end
			r.pw, r.ph, r.top = pw, ph, top
			-- ([KIT_TABLE_READY] a list's of {title, rows}: its title)
			local text = shown_text(u.text, type(value) == "table" and value.title or value)
			r.counting = type(value) == "table" and tonumber(value.since) ~= nil
			-- ([KIT_STILL_FRAMES] its next tenth)
			if r.counting and r.vis then
				M.wake(0.102 - ((M.shared_time and M.shared_time() or 0) -
						tonumber(value.since)) % 0.1, "ui")
			end
			if u.kind == "button" and text == "" and u.action == "pause_menu" then
				text = "Menu"
			elseif u.kind == "button" and u.action == "mute" then
				-- [KIT_MUTE_BUTTON] the state on it: "Sound on" or "Sound
				-- off", a label of its own then " (off)" while muted
				local mute = buildat.get_sound()
				text = text == "" and (mute and "Sound off" or "Sound on") or
						(mute and text .. " (off)" or text)
			elseif u.kind == "button" and text == "" and tostring(u.action or "")
					~= "" then
				for _, a in ipairs(M.world_actions()) do
					if a.name == u.action then
						text = a.label ~= "" and a.label or a.name
					end
				end
			end
			-- [KIT_LOBBY] a view's camera at the one it follows; nobody: said
			-- ([KIT_VIEW_FRAME] or, with a target, at that entity: drawn
			-- when it changes or at its fps, nothing said while it is not here)
			if r.v3d then
				local tg = math.floor(num(u.target, 0, 0, 2 ^ 52))
				r.following = follow(r, tonumber(value) or 0, u, id, tg)
				if r.v3d.autoUpdate ~= (tg == 0) then
					r.v3d.autoUpdate = tg == 0
				end
				r.v3d.visible = r.following
				if not r.following and tg == 0 then
					text = (text ~= "" and text .. "\n" or "") .. "Nobody is playing"
				end
			end
			r.text = text
			local W, H = num(u.width, 0, 0, 400) * V, num(u.height, 0, 0, 400) * V
			if drag and drag.id == id and drag.size then
				W, H = drag.size[1], drag.size[2]
			end
			-- [KIT_STUNTS] (4z37zzd (3)) a text with nothing to say (its value
			-- none yet or cleared after clear_after) and no size of its own: not
			-- drawn in play, no empty plate (a thin dark bar); framed in edit mode
			if u.kind == "text" and text == "" and W <= 0 and H <= 0 then
				r.on, r.empty = false, true
			end
			local px = math.max(min_text(),
					math.floor(num(u.size, 2, 0, 30) * V + 0.5))
			local w, h
			if u.kind == "panel" then
				fit_text(r, text, px, nil, nil, pw, pad)
				w = W > 0 and math.min(W, pw) or pw
				h = H > 0 and math.min(H, ph) or ph
				r.title_h = text ~= "" and r.t.height + pad or 0
				r.t:SetPosition(pad, math.floor(pad * 0.75))
				if tostring(u.layout or "none") == "none" and W <= 0 then
					w = math.min(30 * V, pw)
				end
				if tostring(u.layout or "none") == "none" and H <= 0 then
					h = math.min(15 * V, ph)
				end
				-- [KIT_LOBBY] a full screen (and a cover) the whole box
				if r.whole then
					w, h = pw, ph
				end
				-- (grown below for what it holds; not while its size is dragged)
				r.grow = tostring(u.layout or "none") == "none" and
						not (drag and drag.id == id and drag.size) and ph
			else
				if r.pie then
					local s = (W > 0 and H > 0) and math.min(W, H) or
							(W > 0 and W) or (H > 0 and H) or 5 * V
					w, h = math.min(s, pw, ph), math.min(s, pw, ph)
					fit_text(r, text, px, w * 0.76, h * 0.7, pw, pad)
				elseif u.kind == "bar" then
					w = math.min(W > 0 and W or 16 * V, pw)
					h = math.min(H > 0 and H or 2.6 * V, ph)
					fit_text(r, text, px, w - 2 * pad, h - 2, pw, pad)
				elseif u.kind == "own" then
					w = u.width and W or M.hud_unit() *
							(tonumber(M.game_rule("hotbar")) or 0)
					h = u.height and H or M.hud_unit()
					fit_text(r, text, px, w - 2, h - 2, pw, pad)
				elseif u.kind == "players" then
					-- The title, then the rows; a score at the right
					fit_text(r, text, px, nil, nil, pw, pad)
					local rows = type(value) == "table" and value or {}
					local nw, sw, lh = player_rows(r, rows, px)
					local th = text ~= "" and r.t.height or 0
					w = math.min(W > 0 and W or
							math.max(r.tw, nw + 2 * pad + sw) + 2 * pad, pw)
					h = math.min(H > 0 and H or th + #rows * lh + 2 * pad, ph)
					local y = pad + th
					for i, row in ipairs(rows) do
						local e = r.rows[i]
						e.n:SetPosition(pad, math.floor(y))
						e.s:SetPosition(math.floor(w - pad - e.s.minWidth),
								math.floor(y))
						y = y + lh
						text = text .. " | " .. tostring(row[1]) .. " " ..
								tostring(row[3]) .. " " .. tostring(row[2])
					end
					r.text = text
				elseif u.kind == "list" then
					-- [KIT_SCENE_PACKAGES] the title, then a button a scene
					fit_text(r, text, px, nil, nil, pw, pad)
					local rows = type(value) == "table" and (value.rows or value) or {}
					local lw, rh = list_rows(r, id, rows, px, V)
					local th = text ~= "" and r.t.height + pad or 0
					local gap = math.floor(0.6 * V)
					w = math.min(W > 0 and W or math.max(r.tw, lw + 4 * pad) + 2 * pad,
							pw)
					h = math.min(H > 0 and H or th + #rows * (rh + gap) - gap +
							2 * pad, ph)
					r.list_th, r.list_rh, r.list_n = th, rh, #rows
					for i in ipairs(rows) do
						text = text .. " | " .. r.rows[i].label
					end
					r.text = text
				elseif u.kind == "input" then
					-- The label at the left, the field the rest
					w = math.min(W > 0 and W or 30 * V, pw)
					fit_text(r, text, px, w / 2, nil, pw, pad)
					h = H > 0 and math.min(H, ph) or math.max(r.t.height +
							math.floor(pad * 0.7) * 2, TOUCH and 36 or math.floor(2.8 * V))
				elseif u.kind == "chat" then
					-- [KIT_LOBBY] the last lines over a field as an input's;
					-- blank ones before them so they sit at the bottom
					w = math.min(W > 0 and W or 40 * V, pw)
					fit_text(r, text, px, w / 2, nil, pw, pad)
					local row = math.max(r.t.height, math.ceil(px * 1.2))
					r.field_h = math.max(row + math.floor(pad * 0.7) * 2,
							TOUCH and 36 or math.floor(2.8 * V))
					local n = math.floor(num(u.lines, 8, 1, 30))
					local all = chat and chat.lines or {"No chat here"}
					local s = string.rep("\n", math.max(0, n - #all)) ..
							table.concat(all, "\n", math.max(1, #all - n + 1))
					local key = s .. "|" .. px .. "|" .. w
					if r.lines_key ~= key then
						r.lines_key = key
						r.lines:SetFont(magic.cache:GetResource("Font", FONT), px)
						r.lines:SetWordwrap(true)
						r.lines.width = math.max(8, math.floor(w - 2 * pad))
						r.lines.text = s
					end
					r.last_line = all[#all] or ""
					h = H > 0 and math.min(H, ph) or
							math.min(n * row + r.field_h + 2 * pad, ph)
				elseif u.kind == "view" then
					-- [KIT_LOBBY] the picture under its title
					w = math.min(W > 0 and W or 48 * V, pw)
					h = math.min(H > 0 and H or 27 * V, ph)
					fit_text(r, text, px, w - 2 * pad, nil, pw, pad)
				elseif u.keep_clear and u.kind == "text" and
						M.clear_kept(r, text, px, W, H, pw, ph) then
					w, h = r.clear.w, r.clear.h
				elseif W > 0 then
					fit_text(r, text, px, W - 2 * pad, H > 0 and H - 2 or nil, pw, pad)
					w = math.min(W, pw)
					h = H > 0 and math.min(H, ph) or r.t.height +
							math.floor(pad * 0.7) * 2
				else
					fit_text(r, text, px, nil, nil, pw, pad)
					w = math.min(pw, r.tw + 2 * pad)
					h = H > 0 and math.min(H, ph) or r.t.height +
							math.floor(pad * 0.7) * 2
				end
				if u.kind == "button" and H <= 0 then
					h = math.max(h, TOUCH and 36 or math.floor(2.4 * V))
				end
			end
			r.w, r.h = w, h
			if pr then
				pr.kids = pr.kids or {}
				pr.kids[#pr.kids + 1] = r
			end
		end
	end
	if (play and up or nil) ~= full_up then
		full_up = play and up or nil
		log:info("kit: ui full screen " .. (full_up and tostring(full_up) .. " up"
				or "none"))
	end
	cov = play and cov and cov.id or nil
	if cov ~= HUD[3] then
		HUD[3] = cov
		log:info("kit: ui cover " .. (cov and tostring(cov) .. " up" or "none"))
		if cov then
			M.let_go()
		end
	end
	-- Then the stacking panels, the innermost first
	for i = #list, 1, -1 do
		local r = U[list[i]]
		local lay = r.el and r.kind == "panel" and layout_of(r.ui)
		if lay == "column" or lay == "row" then
			stack(r, V)
		end
		-- ([KIT_PANEL_LEFTOVERS] A panel not stacking taller than its height
		-- for what is at its top and its bottom: on a small touchscreen its
		-- vmin height shrinks, a touch button's not, and a bottom Close
		-- covered the end of the text)
		if r.el and r.kind == "panel" and r.grow and r.kids then
			-- ([KIT_HUD_LEFTOVERS] and one at the middle's height, centred:
			-- clear of both ends' by the larger)
			local tops, bottoms, mids = 0, 0, 0
			for _, k in ipairs(r.kids) do
				local a = tostring(k.ui.anchor or "top_left")
				local e = num(k.ui.y, 0, -400, 400) * V + k.h
				if a:find("bottom") then
					bottoms = math.max(bottoms, e)
				elseif a:find("top") then
					tops = math.max(tops, e)
				else
					mids = math.max(mids, k.h)
				end
			end
			local need = math.min(r.grow, r.title_h + 3 * pad + math.max(tops + bottoms,
					mids > 0 and mids + 2 * math.max(tops, bottoms) or 0))
			if (bottoms > 0 or tops > 0 and mids > 0) and need > r.h then
				for _, k in ipairs(r.kids) do
					k.ph = k.ph + need - r.h
				end
				r.h = need
			end
		end
	end
	-- [KIT_GOALS] The stacked lines of one place under each other
	local stacks = {}
	for _, id in ipairs(list) do
		local r = U[id]
		r.dy = nil
		if r.el and r.ui.stack and not r.empty and (r.on or frame) then
			local u = r.ui
			local k = tostring(u.anchor) .. " " .. tostring(u.x) .. " " ..
					tostring(u.y)
			stacks[k] = stacks[k] or {}
			table.insert(stacks[k], r)
		end
	end
	for _, l in pairs(stacks) do
		table.sort(l, before)
		local at, up = 0, tostring(l[1].ui.anchor):find("bottom") ~= nil
		for _, r in ipairs(l) do
			r.dy = up and -at or at
			at = at + r.h + math.floor(0.4 * V)
		end
	end
	M.keep_clear(list, V, bw, bh, pad, lift, frame)
	-- Then each one's place and looks
	local now = buildat.get_time_us() / 1e6
	local hud_now = {}
	for _, id in ipairs(list) do
		local r = U[id]
		if r.el then
			local u = r.ui
			local pr = r.pr
			local w, h = r.w, r.h
			-- Play: as its state says; edit mode: all, a hidden one dimmed,
			-- framed (framed())
			-- ([KIT_LOBBY] edit mode one layer, the HUD view's pick's or the
			-- selected one's; play under a full screen its layer alone)
			local layer_on
			if E.editing then
				layer_on = r.layer == (M.hud_layer and M.hud_layer() or "hud")
			else
				layer_on = up == nil or r.layer == up or
						M.cover_of(r) ~= nil
			end
			r.vis = not edit_off() and layer_on and not r.skip and
					not (r.empty and not frame) and ((live and r.on) or frame or (r.own ~= nil and r.on))
			-- (hidden while held: Urho3D says no Released of it)
			if r.down and not r.vis then
				r.press(false)
			end
			-- [KIT_UI_EMPHASIS] its appear, on_change and pulse_below
			local es, eop, edy = emphasis(r, u, now, frame)
			r.eop = eop * (pr and pr.eop or 1)
			local x, y
			if r.sx then
				x, y = r.sx, r.sy
			else
				x, y = M.place_of(r, V, lift)
				if pr then
					x, y = x + pad, y + pad + r.top
				else
					x, y = x + bx, y + by
				end
				x, y = x + (r.kx or 0), y + (r.dy or 0) + (r.ky or 0)
			end
			-- [KIT_UI_CLIENT_PART] its client part's offset, kept in its box
			local cp = not frame and r.n and r.n.ui_set
			local x0, y0 = pr and pad or bx, pr and pad + r.top or by
			if (cp and (cp.dx or cp.dy)) or edy ~= 0 then
				x = math.max(x0, math.min(x0 + r.pw - w,
						x + (cp and cp.dx or 0) * V))
				y = math.max(y0, math.min(y0 + r.ph - h,
						y + ((cp and cp.dy or 0) + edy) * V))
			end
			-- [KIT_FRAME_HUD] (in play on the HUD at an edge or a corner: the
			-- room it takes from a framed area, M.hud_rects)
			if play and r.vis and not pr and r.layer == "hud" then
				local a = tostring(u.anchor or "top_left")
				if a ~= "center" then
					hud_now[#hud_now + 1] = {a, (x - bx) / bw, (y - by) / bh,
						(x - bx + w) / bw, (y - by + h) / bh}
				end
			end
			-- ([KIT_UI_EMPHASIS] grown or shrunk about its centre, its text as
			-- big; fitted again at its own size the next frame. On the screen
			-- kept in the box; in a panel it may stand out of it)
			local tw = r.tw
			-- (a grown one over the others of its place while it is)
			local prio = r.prio + (es > 1 and 41 or 0)
			if prio ~= r.prio_at then
				r.prio_at = prio
				r.el.priority = prio
			end
			if es ~= 1 then
				local w2, h2 = math.floor(w * es + 0.5), math.floor(h * es + 0.5)
				x, y = x - (w2 - w) / 2, y - (h2 - h) / 2
				if not pr then
					x = math.max(bx, math.min(bx + bw - w2, x))
					y = math.max(by, math.min(by + bh - h2, y))
				end
				w, h = w2, h2
				local p = math.max(min_text(), math.floor((r.px or 8) * es + 0.5))
				if r.t and p ~= r.px then
					r.px, r.wrap = p, nil
					r.t:SetFont(magic.cache:GetResource("Font", FONT), p)
					local s = r.t.text
					r.t.text = ""
					r.t.text = s
					tw = r.wrapped and math.floor((r.tw or 0) * es) or
							r.t.minWidth
					r.t.width = tw
				end
			end
			-- ([KIT_LOBBY] the HUD view's frame a box too: its bx, by undone)
			r.to_params = function(px, py, nw, nh)
				if pr then
					px, py = px - pad, py - pad - r.top
				else
					px, py = px - bx, py - by
				end
				px, py = px - (r.kx or 0), py - (r.dy or 0) - (r.ky or 0)
				return from_place(u, nw or w, nh or h, r.pw, r.ph, px, py, V)
			end
			if drag and drag.id == id and drag.at then
				x, y = drag.at[1], drag.at[2]
			end
			-- ([KIT_STUNTS_PERF] each written as it changes: differs())
			local fx, fy, fw, fh = math.floor(x), math.floor(y), math.floor(w), math.floor(h)
			r.moved = differs(r, "pos", fx .. " " .. fy) or (pr and pr.moved) or false
			if r.moved then
				r.el:SetPosition(fx, fy)
			end
			if differs(r, "size", fw .. " " .. fh) then
				r.el:SetFixedSize(fw, fh)
			end
			if u.kind == "players" then
				r.t:SetPosition(pad, pad)
			elseif u.kind == "list" then
				-- [KIT_SCENE_PACKAGES] the title centred, the rows as wide as
				-- it under it (its width a layout's too)
				r.t:SetPosition(math.max(1, math.floor((w - r.tw) / 2)), pad)
				local y, rh = pad + (r.list_th or 0), r.list_rh or 0
				for i = 1, r.list_n or 0 do
					local e = r.rows[i]
					rect(e.b, pad, y, w - 2 * pad, rh)
					rect(e.bg, 0, 0, w - 2 * pad, rh)
					e.t:SetPosition(math.max(1, math.floor((w - 2 * pad -
							e.t.minWidth) / 2)), math.floor((rh - e.t.height) / 2))
					y = y + rh + math.floor(0.6 * V)
				end
			elseif u.kind ~= "panel" and differs(r, "t_at", fw .. " " .. fh .. " " .. tw ..
					" " .. tostring(r.wrap) .. " " .. tostring(r.px)) then
				r.t:SetPosition(math.max(1, math.floor((w - tw) / 2)),
						math.floor((h - r.t.height) / 2))
			end
			if r.edit then
				-- (a chat's at the bottom, its band the field's height)
				local band = math.min(h, r.field_h or h)
				local y0 = h - band
				local lx = r.text ~= "" and r.tw + 2 * pad or pad
				r.t:SetPosition(pad, math.floor(y0 + (band - r.t.height) / 2))
				local fh = math.max(8, math.floor(band - pad))
				r.edit:SetPosition(math.floor(lx), math.floor(y0 + (band - fh) / 2))
				r.edit:SetFixedSize(math.max(8, math.floor(w - lx - pad)), fh)
				if r.edit_px ~= r.px then
					r.edit_px = r.px
					r.edit.textElement:SetFont(magic.cache:GetResource("Font", FONT),
							r.px)
				end
				r.edit.enabled = not E.editing
			end
			if r.lines then
				-- ([KIT_LAYOUT_AUTO] as wide as an auto column made it)
				local lw = math.max(8, math.floor(w - 2 * pad))
				if r.lines.width ~= lw then
					r.lines.width = lw
				end
				r.lines:SetPosition(pad, math.floor(h - (r.field_h or 0) -
						r.lines.height))
			end
			if r.v3d and r.following then
				local top = pad
				if r.text ~= "" then
					r.t:SetPosition(math.max(1, math.floor((w - r.tw) / 2)),
							math.floor(pad / 2))
					top = r.t.height + pad
				end
				r.v3d:SetPosition(pad, math.floor(top))
				r.v3d:SetFixedSize(math.max(16, math.floor(w - 2 * pad)),
						math.max(16, math.floor(h - top - pad)))
			end
			r.frac = nil
			if u.kind == "bar" then
				local lo, hi = tonumber(u.min) or 0, tonumber(u.max) or 100
				if u.source == "health" then
					lo, hi = 0, hp_max or 1
				end
				local f = hi ~= lo and ((tonumber(r.value) or lo) - lo) / (hi - lo)
						or 0
				f = math.max(0, math.min(1, f))
				-- (no player's health in edit mode: as if full)
				if E.editing and u.source == "health" and not hp then
					f = 1
				end
				r.frac = f
			end
			dress(r, math.floor(w), math.floor(h), V, r.frac or 0)
			if u.color ~= r.col_at then
				r.col_at = u.color
				recolor(r, u)
			end
			-- (r.vis above)
			if differs(r, "vis", r.vis) then
				r.el.visible = r.vis
			end

			-- ([KIT_UI_INPUT_GATE] enabled: a click on it is the UI's, not the
			-- world's, kit.over_ui)
			if differs(r, "enabled", clickable(r)) then
				r.el.enabled = clickable(r)
			end
			local blink = tonumber(u.blink_below) or 0
			r.blinking = not E.editing and r.frac ~= nil and blink > 0 and
					r.frac < blink
			local op
			if frame then
				op = (r.on or r.own) and 0.95 or 0.45
			elseif r.blinking then
				if r.vis then
					M.wake((1 - now * 4 % 1) / 4 + 0.002, "ui")
				end
				op = ((now * 2) % 1 < 0.5 and 1 or 0.25) *
						(cp and cp.opacity or 1) * eop
			else
				op = (cp and cp.opacity or 1) * eop
			end
			if differs(r, "opacity", op) then
				r.el.opacity = op
			end
			r.seen_op = op * (pr and pr.seen_op or 1)
			if TOUCH and play and r.vis and r.kind == "button" and
					u.action == "pause_menu" then
				menu_on = menu_on or M.ui_in_reach(r, r.seen_op) and r
			end
			-- (a Text's opacity is its own, not its parent's times it; a
			-- panel's emphasis it takes)
			local top = (cp and cp.opacity or 1) * r.eop
			if r.t and top ~= (r.t_op or 1) then
				r.t_op = top
				r.t.opacity = top
			end
			if r.kind == "button" and r.parts.bg and r.vis then
				-- simplified: a pointer over it brightens it, no fade
				local mp = magic.input:GetMousePosition()
				local sc, sp = magic.ui.scale, r.el.screenPosition
				local over = mp.x / sc >= sp.x and mp.y / sc >= sp.y and
						mp.x / sc < sp.x + w and mp.y / sc < sp.y + h
				-- ([KIT_UI_KEYS] focused on a page as under it; a plain one's
				-- style draws its own)
				over = over or (M.ui_keys() and r.el:HasFocus())
				if over ~= r.over then
					r.over = over
					r.parts.bg.color = color(u.background, magic.Color(0, 0, 0, 0.6),
							over and 0.18 or 0)
				end
			end
			local selected = sel == id or (own_sel and own_sel.name == r.own)
			-- [KIT_SIGNALS_VIEW] In the Signals viewport the selected one on an
			-- amber rectangle a little larger: beside it, not in it (a bar and
			-- a button clip their children)
			-- ([KIT_PHONE_EDITING] none unframed: the touch mode's Walk has a
			-- HUD area too, and the HUD view's selection stayed marked over
			-- it, the sweep of 2026-11-12)
			local marked = selected and frame and M.hud_area ~= nil and
					M.hud_area() ~= nil
			if marked and not r.mark then
				r.mark = r.host:CreateChild("BorderImage")
				r.mark.blendMode = magic.BLEND_ALPHA
				r.mark.color = magic.Color(1, 0.65, 0.05, 0.9)
			end
			if r.mark then
				r.mark.visible = marked and true or false
				if marked then
					r.mark.priority = r.el.priority - 1
					local p = r.el.position
					rect(r.mark, p.x - 4, p.y - 4, math.floor(w) + 8,
							math.floor(h) + 8)
				end
			end
			-- [KIT_EDITOR_HOTBAR_CLIP] at least a screen pixel thick: below
			-- UI scale 1 a 1-unit edge covered no pixel's centre and was not
			-- drawn (at 1280x720, scale 2/3, the hotbar's bottom edge: the
			-- frame seemed to run past the screen's bottom)
			local e = math.max(1, math.ceil(1 / magic.ui.scale))
			local bars = {{0, 0, w, e}, {0, h - e, w, e}, {0, 0, e, h},
				{w - e, 0, e, h}}
			local col = frame and (selected and M.HOVER or (r.own and
					magic.Color(0.55, 0.8, 1) or magic.Color(0.8, 0.8, 0.8)))
			local edged = differs(r, "edges", frame)
			for i, b in ipairs((frame or edged) and r.edge or {}) do
				b.visible = frame
				if frame then
					b.color = col
					b:SetPosition(math.floor(bars[i][1]), math.floor(bars[i][2]))
					b:SetFixedSize(math.max(1, math.floor(bars[i][3])),
							math.max(1, math.floor(bars[i][4])))
				end
			end
			-- [KIT_PANEL_HIDDEN_INPUT] only a panel drawn, for a button in it
			-- that is shown: one with its buttons hidden (to be shown later)
			-- held the walk still and the pointer free for nothing to click
			-- ([KIT_UI_COVER] a cover's own tap: with none in it too)
			if play and r.vis and r.kind == "panel" then
				wants = wants or r.cover
				for _, o in pairs(U) do
					if (o.kind == "button" or o.kind == "input" or
							o.kind == "chat" or o.kind == "list") and
							o.on and panel_of(o) == id then
						wants = true
					end
				end
			end
			-- Said as it changes: where it is and what it shows
			local sw, sh = bw, bh
			-- (read again as it or its panel moves)
			if r.moved or not r.ax then
				local p = r.el.screenPosition
				r.ax, r.ay = p.x, p.y
			end
			local sp = {x = r.ax, y = r.ay}
			local em = es ~= 1 or eop ~= 1 or edy ~= 0
			local line = string.format("kit: ui %s %s at %d,%d %dx%d in %dx%d" ..
					" font %d %s order %g %s%s%s%s%s%s%s%s: \"%s\"", tostring(id), r.kind,
					sp.x, sp.y, w, h, sw, sh, r.px or 0, tostring(u.style or "shapes"),
					num(u.order, 0, -40, 40), r.el.visible and "shown" or "hidden",
					E.editing and (r.on and ", edit mode" or
					", edit mode, hidden in play") or "",
					r.frac and string.format(", %.2f full", r.frac) or "",
					r.pie and ", pie step " .. tostring(r.step) .. " of 32" or "",
					(r.fill_at and not r.pie) and ", fill " .. r.fill_at or "",
					(r.blinking and ", blinks" or "") ..
							(r.mark and r.mark.visible and ", marked" or "") ..
							(r.layer ~= "hud" and ", layer " .. tostring(r.layer) or "") ..
							(r.v3d and (num(u.target, 0, 0, 2 ^ 52) >= 1 and
							", frames " .. math.floor(num(u.target, 0, 0, 2 ^ 52)) ..
							(r.following and "" or " (not here)") or r.following and
							", follows " .. tostring(r.value) or ", nobody") or ""),
					cp and string.format(", part %.1f,%.1f opacity %.2f", cp.dx or 0,
							cp.dy or 0, cp.opacity or 1) or "",
					em and string.format(", emphasis scale %.2f opacity %.2f dy %.1f",
							es, eop, edy) or "",
					((r.text .. (r.last_line and " | " .. r.last_line or "")):gsub(
							"\n", " | ")))
			-- ([KIT_RECORDS] a running kit/stopwatch time said once a
			-- whole second, its tenths and its size by them left out of
			-- the comparison)
			local key = r.counting and line:gsub(" at %-?%d+,%-?%d+ %d+x%d+", "")
					:gsub("(%d)%.%d", "%1") or line
			-- ([KIT_UI_CLIENT_PART] one its client part moves: twice a second
			-- at most; [KIT_UI_EMPHASIS] an emphasis ten times, a pulse twice)
			local every = (cp or (em and ((r.n or r).em or {}).pulse)) and 0.5
					or em and 0.1 or 0
			if key ~= r.log and not (now - (r.log_at or 0) < every) then
				r.log, r.log_at = key, now
				M.ui_changes = (M.ui_changes or 0) + 1 -- (M.whole()'s)
				local off = sp.x < bx or sp.y < by or sp.x + w > bx + sw or
						sp.y + h > by + sh
				log:info(line .. ((off and r.el.visible) and " OFF SCREEN" or ""))
			end
		end
	end
	-- ([KIT_FRAME_HUD] a new count as they change)
	local same = #hud_now == #HUD[1]
	for i = 1, same and #hud_now or 0 do
		for k = 1, 5 do
			same = same and hud_now[i][k] == HUD[1][i][k]
		end
	end
	if not same then
		HUD[1], HUD[2] = hud_now, HUD[2] + 1
	end
	-- [KIT_UI_KEYS] The page: the full screen's, else the first (the
	-- outermost) shown panel taking the keys
	-- (none on a touchscreen: no keys there to take)
	local page = nil
	for _, id in ipairs(list) do
		local r = U[id]
		local on, wait = false, 0
		if play and not TOUCH and r.kind == "panel" and r.el and
				r.el.visible and r.on then
			on, wait = takes_keys(r)
		end
		r.keys_at = on and (r.keys_at or now) or nil
		if on and now - r.keys_at < wait then
			M.wake(wait - (now - r.keys_at), "ui")
		elseif on and (not page or id == up) then
			page = id
		end
	end
	keys_page(page)
	lift_for_keyboard(play)
	-- The edits waiting for a kit/game_rules placed
	if rules_wait and E.editing then
		local rid, comp = M.rules_entity()
		if rid then
			for _, kv in ipairs(rules_wait) do
				K.send({op = "set", id = rid, comp = comp, param = kv[1],
					value = kv[2]})
			end
			rules_wait = nil
		end
	end
	-- A panel with a button up: the pointer this player's to click with
	-- (as builtin/accounts' Server window frees it); ui_utils' mouse look
	-- takes it back after. Each frame it is up, not only as it comes: a
	-- panel up before Workbench's mode settled had its pointer taken by the
	-- mouse look turned on then (a fast join, 2026-11-19)
	if wants then
		local input = magic.input
		if not input.mouseVisible or (WEB and input:IsMouseLocked()) then
			input:SetMouseVisible(true, "a Kit panel with a button")
			if WEB then
				input:SetMouseMode(magic.MM_ABSOLUTE)
			end
			log:info("kit: ui: the pointer freed for a panel's button")
		end
	end
	-- ([KIT_RTS] not with the pointer free anyway, the rts camera's or a top
	-- down one's: its clicks are the game's, the panel's own under kit.over_ui, and
	-- Deepcore's build bar up made every click on a unit nothing)
	want.visible = wants and not (M.pointer_free and M.pointer_free())
	-- (as it was while the pause menu is over it)
	if not (E.menu and E.menu.held()) then
		full_menu = menu_on
	end
end

-- ---- The selected one's handles (edit mode)
local HANDLES = nil
local function handle_size()
	return TOUCH and 26 or 14
end

local function selected_rec()
	if own_sel then
		return U["own:" .. own_sel.name]
	end
	return M.selected and U[M.selected()] or nil
end

local function resizable(r)
	return r and r.el and r.kind ~= "own" and shown(r.el) and not r.whole
end

-- [KIT_PARAM_CATEGORIES] Kit's own element selected with entity `id`: its name
function M.own_selected(id)
	return own_sel and own_sel.entity == id and own_sel.name or nil
end

-- The selected element's box (screen UI units) and, of Kit's own, its name;
-- nil with none on the screen
function M.hud_selected_rect()
	local r = selected_rec()
	if not r or not r.el or not shown(r.el) or not r.w then
		return nil
	end
	local p = r.el.screenPosition
	return p.x, p.y, r.w, r.h, r.own
end

-- The handles' {mode, x, y}: on the right edge's and the bottom edge's
-- middle and the corner, in screen UI units
local function handle_list(r)
	local p = r.el.screenPosition
	local s, w, h = handle_size(), r.w, r.h
	return {{mode = "w", x = p.x + w - s / 2, y = p.y + h / 2 - s / 2},
		{mode = "h", x = p.x + w / 2 - s / 2, y = p.y + h - s / 2},
		{mode = "wh", x = p.x + w - s / 2, y = p.y + h - s / 2}}
end

local function draw_handles()
	local r = E.editing and selected_rec() or nil
	local on = resizable(r)
	if not HANDLES then
		if not on then
			return
		end
		HANDLES = {}
		for i = 1, 3 do
			local b = magic.ui.root:CreateChild("BorderImage")
			b.priority = -2
			b.bringToFront = false
			b.color = M.HOVER
			-- ([KIT_UI_INPUT_GATE] the UI's, and ours: press())
			b.enabled = true
			b:SetVar("kit_ui", "handle")
			HANDLES[i] = b
		end
	end
	local list = on and handle_list(r) or nil
	for i, b in ipairs(HANDLES) do
		b.visible = on and true or false
		if on then
			rect(b, list[i].x, list[i].y, handle_size(), handle_size())
		end
	end
end

-- [KIT_CTF] World markers: an entity whose type has a `marker` ({color,
-- label, lift, state, style}, "param:<name>" as a look's) pointed out on
-- this screen while its shared state `state` (none: always) is true: a dot
-- of its colour and its label `lift` metres (1) over it, drawn over the
-- world (through walls), kept at the screen's edge while it is off the
-- screen or behind the view, following the entity as it moves.
-- [KIT_HUD_STYLE] style "shapes" (the default) a disc with a ring and the
-- label on a dark rectangle; "plain" a square and the text alone
local MK = {}
-- [KIT_GOALS] Where a marker points: its `kind` "use", at its `target`; "reach",
-- the middle of its box of cells `box`, turned with its node
function M.marker_at(n, mk)
	-- [KIT_GUIDE_BOTS_2] a target followed: "reach" and "place_item" too
	if mk.kind == "use" or ((mk.kind == "reach" or mk.kind == "place_item") and
			(tonumber(mk.target) or 0) >= 2 and P.nodes[tonumber(mk.target)]) then
		local t = P.nodes[tonumber(mk.target) or 0]
		return (t and t.node or n.node).worldPosition
	end
	local p = n.node.worldPosition
	if mk.kind == "reach" and type(mk.box) == "table" then
		local e = {}
		for i = 1, 3 do
			e[i] = (math.max(1, math.floor(tonumber(mk.box[i]) or 1)) - 1) / 2
		end
		return p + n.node.rotation * magic.Vector3(e[1], e[2], e[3])
	end
	return p
end

local function markers()
	-- [KIT_SIGNALS_VIEW] Through the viewport's camera, in its box
	local area = M.hud_area and M.hud_area()
	local cn = area and area.node or K.O.camera
	local cam = area and area.cam or (cn and cn:GetComponent("Camera"))
	local root = magic.ui.root
	local V = vmin()
	local bx, by, W, H = hud_box()
	for id, n in pairs(P.nodes) do
		local mk = type(n.show) == "table" and type(n.show.marker) == "table"
				and n.show.marker or nil
		local r = MK[id]
		if r and mk and r.style ~= mk.style then
			r.el:Remove()
			MK[id] = nil
			r = nil
		end
		if mk and (not r or r.node ~= n.node) then
			if r then
				r.el:Remove()
			end
			r = {node = n.node, style = mk.style}
			r.el = root:CreateChild("UIElement")
			r.el.priority = -1500
			r.el.bringToFront = false
			if mk.style ~= "plain" then
				r.bg = r.el:CreateChild("BorderImage")
				r.bg.blendMode = magic.BLEND_ALPHA
				r.bg.color = magic.Color(0, 0, 0, 0.63)
				r.ring = r.el:CreateChild("BorderImage")
				r.ring.blendMode = magic.BLEND_ALPHA
				r.ring.texture = atlas()
				r.ring.imageRect = cell(PIE_STEPS)
				r.ring.color = magic.Color(0.5, 0.5, 0.5, 0.8)
				r.ring.priority = 2
			end
			r.dot = r.el:CreateChild("BorderImage")
			r.dot.blendMode = magic.BLEND_ALPHA
			r.dot.priority = 1
			if mk.style ~= "plain" then
				r.dot.texture = atlas()
				r.dot.imageRect = cell(PIE_STEPS - 1)
			end
			r.t = r.el:CreateChild("Text")
			r.t.priority = 3
			r.t:SetTextEffect(magic.TE_SHADOW)
			MK[id] = r
		end
		if r then
			r.seen = true
			r.mk = mk
		end
	end
	for id, r in pairs(MK) do
		if not r.seen then
			pcall(function() r.el:Remove() end)
			MK[id] = nil
		end
		r.seen = nil
	end
	local MARGIN = 2 * V
	local D = math.max(8, math.floor(1.1 * V))
	-- [KIT_TEMPLATE_ROUGH_EDGES_2] The HUD's top boxes (a top anchor's, not in
	-- a panel, in the box's top quarter): {x0, x1, bottom} in the box
	local tops = {}
	for _, u in pairs(U) do
		if u.el and shown(u.el) and not u.pr and not u.whole and u.ui and
				tostring(u.ui.anchor or "top_left"):find("^top") then
			local p = u.el.screenPosition
			if p.y - by < H / 4 then
				tops[#tops + 1] = {p.x - bx, p.x - bx + u.el.width,
					p.y - by + u.el.height}
			end
		end
	end
	for id, r in pairs(MK) do
		local mk, n = r.mk, P.nodes[id]
		local on = cam ~= nil and not M.hud_off() and mk.on ~= false and
				(type(mk.state) ~= "string" or
				state(n, id, mk.state) == true)
		local where = "hidden"
		if on then
			local p = M.marker_at(n, mk)
			p = magic.Vector3(p.x, p.y + num(mk.lift, 1, -100, 100), p.z)
			local o, d = cn.worldPosition, cn.worldDirection
			local behind = not cam.orthographic and (p.x - o.x) * d.x +
					(p.y - o.y) * d.y + (p.z - o.z) * d.z <= 0.01
			local sp = cam:WorldToScreenPoint(p)
			local x, y = sp.x * W, sp.y * H
			local cx, cy = W / 2, H / 2
			local dx, dy = x - cx, y - cy
			if behind then
				-- (its projection is through the eye: the way to it across
				-- the view instead, right = up x dir, up = dir x right, at
				-- least at the edge; straight behind: the bottom)
				local vx, vy, vz = p.x - o.x, p.y - o.y, p.z - o.z
				local rx, rz = d.z, -d.x
				local ux, uy, uz = -d.y * d.x, d.z * d.z + d.x * d.x, -d.y * d.z
				dx = vx * rx + vz * rz
				dy = -(vx * ux + vy * uy + vz * uz)
				if math.abs(dx) + math.abs(dy) < 1e-3 then
					dy = 1
				end
			end
			local hw, hh = cx - MARGIN, cy - MARGIN
			local k = math.min(dx ~= 0 and hw / math.abs(dx) or math.huge,
					dy ~= 0 and hh / math.abs(dy) or math.huge)
			where = "on screen"
			if behind or k < 1 then
				where = "at the edge"
				dx, dy = dx * k, dy * k
			end
			x, y = math.floor(cx + dx), math.floor(cy + dy)
			local label = M.key_text(tostring(mk.label == nil and "" or
					mk.label):sub(1, 64))
			-- [KIT_GOALS] the way to it, at the edge
			if mk.arrow and (behind or k < 1) then
				label = math.abs(dx) * hh >= math.abs(dy) * hw and
						(dx < 0 and "< " .. label or label .. " >") or
						(dy < 0 and "^ " or "v ") .. label
			end
			r.dot.color = color(mk.color, magic.Color(1, 0.85, 0.2))
			r.t:SetColor(r.dot.color)
			local px = math.max(min_text(), math.floor(1.6 * V + 0.5))
			if r.px ~= px then
				r.px = px
				r.t:SetFont(magic.cache:GetResource("Font", FONT), px)
			end
			if r.t.text ~= label then
				r.t.text = label
			end
			-- The dot on the point, the label over it, both on the screen
			local tw, th = r.t.minWidth, r.t.height
			-- [KIT_TEMPLATE_ROUGH_EDGES_2] one at the edge goes below a top box
			-- it would sit under (the arena's status)
			if behind or k < 1 then
				local half = math.max(D, math.floor(tw / 2) + 3)
				for _, b in ipairs(tops) do
					if x + half > b[1] and x - half < b[2] and
							y - math.floor(D / 2) - 2 - th < b[3] then
						y = math.min(H - MARGIN, b[3] + th + math.floor(D / 2) + 2)
					end
				end
			end
			r.el:SetPosition(bx, by)
			r.dot:SetFixedSize(D, D)
			r.dot:SetPosition(x - math.floor(D / 2), y - math.floor(D / 2))
			local tx = math.max(3, math.min(W - tw - 3, x - math.floor(tw / 2)))
			local ty = math.max(1, y - math.floor(D / 2) - 2 - th)
			r.t:SetPosition(tx, ty)
			if r.ring then
				local R = math.floor(D * 1.4)
				r.ring:SetFixedSize(R, R)
				r.ring:SetPosition(x - math.floor(R / 2), y - math.floor(R / 2))
				r.bg.visible = label ~= ""
				r.bg:SetFixedSize(tw + 6, th)
				r.bg:SetPosition(tx - 3, ty)
			end
			where = where .. " at " .. x .. "," .. y
			r.at = {x, y}
		end
		r.el.visible = on
		r.where = where
		local line = "kit: marker " .. id .. " \"" .. tostring(mk.label or "") ..
				"\" " .. where:gsub(" at %-?%d+,%-?%d+$", "")
		if line ~= r.log then
			r.log = line
			log:info(line .. (r.at and on and (" (" .. r.at[1] .. "," ..
					r.at[2] .. " in " .. W .. "x" .. H .. ")") or ""))
		end
	end
end

-- [KIT_STOPPED_NOTICE] Ended (Stopped), nothing runs but the movement: whoever
-- is out of the tools is told why, at the top's middle under the play bar
-- and ui_utils' notice (the bottom is the touch bars' and the hotbar's);
-- a builder also where Run is when the app has Kit's menu items. Not under
-- a full screen; the pause menu over it (hidden there, it came back for the
-- round trip after Run)
local stopped = {said = nil}
-- (4z37i) A generator running for this player's scene (the server's
-- "kit:generating"): since when (get_time_us), nil: none
local generating = nil
buildat.sub_packet("kit:generating", function(data)
	local on = data:find('"on": true', 1, true) ~= nil
	generating = on and (generating or buildat.get_time_us()) or nil
end)

-- The stopped notice, or (4z37i) Generating... over it once a generator
-- has run 0.3 s (a short one says nothing)
local function stopped_notice()
	local s = nil
	local due = generating and 0.301 - (buildat.get_time_us() - generating) / 1e6
	if due and due > 0 then
		M.wake(due)
	end
	if generating and buildat.get_time_us() - generating > 300000 then
		s = "Generating..."
	elseif E.state_seen and not E.running and not E.editing and not M.hud_off() then
		s = "Stopped: the game is being built.\nIt starts when a builder runs it."
		if E.can_edit and E.menu then
			s = s .. "\nYou may run it: " .. (TOUCH and "Menu" or "Esc") ..
					", then Run"
		end
	end
	if s ~= stopped.said then
		stopped.said = s
		log:info("kit: the stopped notice " .. (s and "shown: " ..
				s:gsub("\n", " | ") or "hidden"))
	end
	if s and not stopped.w then
		local w = magic.ui.root:CreateChild("Window")
		w.defaultStyle = K.STYLE
		w:SetStyleAuto()
		w:SetName("kit: stopped notice")
		w:SetLayout(magic.LM_VERTICAL, 0, magic.IntRect(10, 6, 10, 6))
		w:SetAlignment(magic.HA_CENTER, magic.VA_TOP)
		w:SetFocusMode(magic.FM_NOTFOCUSABLE)
		-- (a tap goes through; under the menus, as the play bar)
		w.enabled, w.priority, w.bringToFront = false, -1, false
		w.opacity = 0.92
		stopped.w, stopped.t = w, w:CreateChild("Text")
		stopped.t:SetStyleAuto()
		stopped.t:SetTextAlignment(magic.HA_CENTER)
	end
	if not stopped.w then
		return
	end
	stopped.w.visible = s ~= nil
	if not s then
		return
	end
	if stopped.t.text ~= s then
		stopped.t.text = s
	end
	local root, foot = magic.ui.root, 0
	for i = 0, root:GetNumChildren() - 1 do
		local c = root:GetChild(i)
		local name = c and c.visible and c:GetName() or ""
		if name == "kit: bar" or name == "accounts: server button" or
				name == "show_notification window" then
			foot = math.max(foot, c.position.y + c.height)
		end
	end
	if stopped.w.position.y ~= foot + 4 then
		stopped.w:SetPosition(0, foot + 4)
	end
end

magic.SubscribeToEvent("Update", function()
	local ok, err = pcall(update)
	if not ok then
		log:warning("kit: ui: " .. tostring(err))
	end
	ok, err = pcall(stopped_notice)
	if not ok then
		log:warning("kit: the stopped notice: " .. tostring(err))
	end
	ok, err = pcall(draw_handles)
	if not ok then
		log:warning("kit: ui handles: " .. tostring(err))
	end
	ok, err = pcall(markers)
	if not ok then
		log:warning("kit: markers: " .. tostring(err))
	end
end)

-- For a drive: "event kit_markers" logs where each marker is drawn
magic.SubscribeToEvent("command_seq:kit_markers", function()
	for id, r in pairs(MK) do
		log:info("kit: marker " .. id .. " is " .. tostring(r.where))
	end
end)

-- For a drive: "event kit_ui_flood <id> <n>" sends n presses and releases
-- of a UI button at once, as a misbehaving client would
magic.SubscribeToEvent("command_seq:kit_ui_flood", function(_, data)
	local id, n = data:GetString("Param"):match("^(%d+) (%d+)$")
	log:info("kit: flooding " .. tostring(n) .. " presses of ui " ..
			tostring(id))
	for _ = 1, math.min(tonumber(n) or 0, 100000) do
		buildat.send_packet("kit:ui", id .. " 1")
		buildat.send_packet("kit:ui", id .. " 0")
	end
end)
-- "event kit_ui_text <id> <text>": that line sent as entered in it
magic.SubscribeToEvent("command_seq:kit_ui_text", function(_, data)
	buildat.send_packet("kit:ui_text", data:GetString("Param"))
end)

-- The one at x, y (pixels): the innermost, of those the smallest
local function hit(x, y)
	local sc = magic.ui.scale
	x, y = x / sc, y / sc
	local best, area = nil, nil
	for id, r in pairs(U) do
		if r.el and shown(r.el) and clickable(r) and
				(not HUD[3] or M.cover_of(r) == U[HUD[3]]) then
			local ok, a = pcall(function()
				local p, s = r.el.screenPosition, r.el.size
				return x >= p.x and y >= p.y and x < p.x + s.x and
						y < p.y + s.y and s.x * s.y
			end)
			if ok and a and (not area or a < area) then
				best, area = id, a
			end
		end
	end
	return best
end

-- The selected one's handle at x, y (pixels), which stick out of it
local function handle_at(x, y)
	local sel = selected_rec()
	if not resizable(sel) then
		return nil, sel
	end
	local sc, s = magic.ui.scale, handle_size()
	for _, h in ipairs(handle_list(sel)) do
		if x / sc >= h.x and y / sc >= h.y and x / sc < h.x + s and
				y / sc < h.y + s then
			return h, sel
		end
	end
	return nil, sel
end

-- [KIT_RTS_PLAYTEST_1] A press (down) or release of the button at x, y
-- (pixels) as a click there: the rts camera's held pointer, which the UI does
-- not see. true: a button (or [KIT_UI_COVER] a cover) was there.
-- ([KIT_AGENT_TAP] ui_button_at: its record, {id, ui (its params),
-- press(down)})
function M.ui_button_at(x, y)
	local r = U[hit(x, y) or ""]
	return r and (r.kind == "button" or r.cover) and r.press and r or nil
end
function M.ui_press_at(x, y, down)
	local r = M.ui_button_at(x, y)
	if r then
		r.press(down)
	end
	return r ~= nil
end

-- Edit mode: a press on a handle resizes the selected one, on one selects
-- it, a drag moves it (the mouse's or a finger's), unless the editor's own
-- panels are over it there
local function press(x, y)
	if not E.editing or (M.looking and M.looking()) then
		return
	end
	-- (the top there not ours: the editor's panel, a dialog; or the UI's
	-- whatever the top: a dropdown, a screen, the pause menu)
	local over, t, more = M.over_ui(x, y)
	if over and (more or t:GetVar("kit_ui") == "") then
		return
	end
	local h, sel = handle_at(x, y)
	if h then
		drag = {id = sel.id, x0 = x, y0 = y, mode = h.mode, w = sel.w,
			h = sel.h, px = sel.el.position.x, py = sel.el.position.y}
		-- ([KIT_PARAM_CATEGORIES] a small one's handles cover it: a press on
		-- one opens its panel too)
		if M.hud_picked then
			M.hud_picked()
		end
		return
	end
	local id = hit(x, y)
	local r = id and U[id]
	if not r then
		return
	end
	-- A finger's on one not selected selects it only, as an entity's tap:
	-- the phone test of 2026-11-12 had one selected and moved by one drag
	local was = selected_rec() == r
	if r.own then
		local rid = M.rules_entity()
		if rid and M.select then
			M.select(rid)
		end
		own_sel = {name = r.own, entity = M.selected and M.selected() or nil}
		log:info("kit: ui: selected Kit's own " .. r.own)
	elseif M.select then
		M.select(id)
	end
	if M.hud_picked then
		M.hud_picked()
	end
	-- ([KIT_LOBBY] a full screen selected, not moved: it is the box)
	if (TOUCH and not was) or r.whole then
		return
	end
	drag = {id = id, x0 = x, y0 = y, px = r.el.position.x,
		py = r.el.position.y, stacked = r.sx ~= nil}
end

-- The lines a dragged edge or centre may snap to (screen UI units): the
-- other shown elements' and the screen's
local function snap_lines(self)
	local xs, ys = {}, {}
	local function add(x, y, w, h)
		xs[#xs + 1] = x
		xs[#xs + 1] = x + w / 2
		xs[#xs + 1] = x + w
		ys[#ys + 1] = y
		ys[#ys + 1] = y + h / 2
		ys[#ys + 1] = y + h
	end
	add(hud_box())
	for _, o in pairs(U) do
		if o ~= self and o.el and shown(o.el) and o.w and o.pr ~= self then
			local p = o.el.screenPosition
			add(p.x, p.y, o.w, o.h)
		end
	end
	return xs, ys
end

-- The smallest move putting one of `own` on one of `lines`, within t
local function nearest(own, lines, t)
	local best = nil
	for _, a in ipairs(own) do
		for _, l in ipairs(lines) do
			local d = l - a
			if math.abs(d) <= t and (not best or math.abs(d) < math.abs(best)) then
				best = d
			end
		end
	end
	return best
end

local function round(v)
	return math.floor(v + 0.5)
end

local function move(x, y)
	if not drag or not E.editing then
		return
	end
	local sc = magic.ui.scale
	local dx, dy = (x - drag.x0) / sc, (y - drag.y0) / sc
	local r = U[drag.id]
	if not r or not r.el or not shown(r.el) then
		return
	end
	local V = vmin()
	local sp = r.el.screenPosition
	local ox, oy = sp.x - r.el.position.x, sp.y - r.el.position.y
	local xs, ys = snap_lines(r)
	if drag.mode then
		if not drag.size and math.abs(dx) + math.abs(dy) <= 2 then
			return
		end
		local nw, nh = drag.w, drag.h
		if drag.mode ~= "h" then
			nw = drag.w + dx
			local d = nearest({ox + drag.px + nw}, xs, V)
			nw = d and nw + d or round(nw / V) * V
		end
		if drag.mode ~= "w" then
			nh = drag.h + dy
			local d = nearest({oy + drag.py + nh}, ys, V)
			nh = d and nh + d or round(nh / V) * V
		end
		drag.size = {math.max(2 * V, nw), math.max(2 * V, nh)}
		drag.at = {drag.px, drag.py}
		return
	end
	if drag.stacked or (not drag.at and math.abs(dx) + math.abs(dy) <= 4) then
		return
	end
	local px, py = drag.px + dx, drag.py + dy
	local w, h = r.w, r.h
	local sx = nearest({ox + px, ox + px + w / 2, ox + px + w}, xs, V)
	local sy = nearest({oy + py, oy + py + h / 2, oy + py + h}, ys, V)
	-- An edge or a centre, else a whole percent
	local nx, ny = r.to_params(px + (sx or 0), py + (sy or 0))
	nx = sx and nx or round(nx)
	ny = sy and ny or round(ny)
	drag.params = {nx, ny}
	local gx, gy = place({anchor = r.ui.anchor, x = nx, y = ny}, w, h, r.pw, r.ph,
			0, V)
	if r.pr then
		gx, gy = gx + pad_of(V), gy + pad_of(V) + r.top
	else
		local bx, by = hud_box()
		gx, gy = gx + bx, gy + by
	end
	drag.at = {gx, gy}
	drag.snapped = (sx or sy) and true or false
end

local function release()
	local d = drag
	drag = nil
	local r = d and U[d.id]
	if not r or not d.at or not E.editing or not r.to_params then
		return
	end
	-- Back from the place to x and y from its anchor.
	-- simplified: an edit each, an undo each; an op setting several
	-- parameters at once is the upgrade
	local V = vmin()
	if d.size then
		local nw = math.floor(d.size[1] / V * 100 + 0.5) / 100
		local nh = math.floor(d.size[2] / V * 100 + 0.5) / 100
		local ox, oy = r.to_params(d.px, d.py, d.size[1], d.size[2])
		log:info("kit: ui " .. d.id .. " resized to " .. nw .. " x " .. nh)
		local list = {{"x", ox}, {"y", oy}}
		if d.mode ~= "h" then
			list[#list + 1] = {"width", nw}
		end
		if d.mode ~= "w" then
			list[#list + 1] = {"height", nh}
		end
		set_params(r, list)
		return
	end
	local ox, oy = d.params[1], d.params[2]
	log:info("kit: ui " .. d.id .. " dragged to " .. ox .. ", " .. oy ..
			(d.snapped and " (snapped)" or ""))
	set_params(r, {{"x", ox}, {"y", oy}})
end
magic.SubscribeToEvent("MouseButtonDown", function(_, data)
	if data:GetInt("Button") == magic.MOUSEB_LEFT and not TOUCH then
		local mp = magic.input:GetMousePosition()
		press(mp.x, mp.y)
	end
end)
magic.SubscribeToEvent("MouseMove", function(_, data)
	if not TOUCH then
		move(data:GetInt("X"), data:GetInt("Y"))
	end
end)
magic.SubscribeToEvent("MouseButtonUp", function(_, data)
	if data:GetInt("Button") == magic.MOUSEB_LEFT and not TOUCH then
		local mp = magic.input:GetMousePosition()
		move(mp.x, mp.y)
		release()
	end
end)
if TOUCH then
	local finger = nil
	magic.SubscribeToEvent("TouchBegin", function(_, data)
		if not finger then
			finger = data:GetInt("TouchID")
			press(data:GetInt("X"), data:GetInt("Y"))
		end
	end)
	magic.SubscribeToEvent("TouchMove", function(_, data)
		if data:GetInt("TouchID") == finger then
			move(data:GetInt("X"), data:GetInt("Y"))
		end
	end)
	magic.SubscribeToEvent("TouchEnd", function(_, data)
		if data:GetInt("TouchID") == finger then
			finger = nil
			release()
		end
	end)
end
end
-- vim: set noet ts=4 sw=4:
