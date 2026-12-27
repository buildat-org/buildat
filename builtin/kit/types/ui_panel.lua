-- A panel on the players' screens ([KIT_UI_COMPONENTS], stage 4m): a box
-- `width` x `height` with a `title`, the UI components under it (its
-- children, [KIT_PANEL_PARENT]) laid out in it and shown while it is: a
-- dialog (its text, its buttons, one that `closes` it), a prompt, a teacher's
-- panel; a panel under a panel too.
-- [KIT_HUD_STYLE] Sizes in percent of the screen's shorter side; `layout`
-- "column" or "row" stacks its shown children by `order` with a `gap`, a
-- hidden one leaving no gap, a width or height of 0 fitting it to them;
-- [KIT_LAYOUT_AUTO] "auto" a row on a landscape screen (of width 0 across
-- the whole room, its children spread to its ends) and a column on a
-- portrait one (a phone's), its children there as wide as it, stacked up
-- from the bottom when it is anchored there (a lobby's chat and view);
-- `background` and `border` may be "none" (a layout alone, drawn nowhere).
-- While
-- one with a button is up, a player in mouse look has the pointer to
-- click with. Hidden at the start by default (`shown`); "show", "hide"
-- and "toggle", where and who sees it as kit/ui_text's: with `to`
-- "player", a dialog for the player who used something.
-- [KIT_LOBBY] `screen`: "none" (on the HUD, as above), "full" (the whole
-- screen, the world not drawn under it nor the HUD over it: a lobby, a
-- menu), "over" (placed as above, over the play view: a result card) or
-- [KIT_UI_COVER] "cover" (the whole screen, over the game and the rest of the
-- HUD, both seen through its background and neither getting a tap, a click or
-- a drag: a "tap to begin", a card to read; each tap or click no button of its
-- own takes signals "pressed", and with `tap_closes` hides it; its `at_once`
-- as kit/ui_button's); a
-- screen and its children are a layer of their own in the editor's HUD
-- view, shown by a signal as any panel (kit/lobby's screens), any number of
-- them a game
-- [KIT_UI_KEYS] `keyboard`: "auto" (a full screen while shown, an over one or
-- a cover while its player is out of play: a lobby, a result card; one on the HUD
-- never), "on" (while shown) or "off". Such a panel goes by the keys: its
-- buttons (a scene list's rows too) and fields in order (by `order`, then
-- as placed), Up and Down, Tab and Shift+Tab through them, Enter or Space
-- pressing the focused button as a click does; its first button focused as
-- it comes up. Meanwhile the game gets none of the keys (Escape still opens
-- the pause menu). Of panels in panels the outermost is the one
-- [KIT_UI_EMPHASIS] `appear` "fade" or "slide": it and what it holds come
-- up so as it is shown (a result card)
local function view(c, by)
	if (c.params.to ~= "player" and c.params.to ~= "team") or
			not c.player then
		return c.state
	end
	local v = c.state.own[by] or {}
	c.state.own[by] = v
	-- [KIT_TEAM_LEFTOVERS] to "team": the player's team's members see the
	-- same (a player in no team, their own)
	for _, t in ipairs(c.params.to == "team" and c.teams or {}) do
		local m = t.state.members or {}
		for _, id in ipairs(m) do
			if id == c.player then
				for _, o in ipairs(m) do
					c.state.own["player:" .. o] = v
				end
			end
		end
	end
	return v
end

return {
	version = 2,
	no_position = true,
	-- (to "team" reads them)
	reads_teams = true,
	ui = {kind = "panel", text = "param:title", anchor = "param:anchor",
		x = "param:x", y = "param:y", width = "param:width",
		height = "param:height", color = "param:color",
		background = "param:background", border = "param:border",
		style = "param:style", size = "param:size", order = "param:order",
		layout = "param:layout", gap = "param:gap", screen = "param:screen",
		keyboard = "param:keyboard", appear = "param:appear"},
	params = {
		title = {cat = "hud", type = "string", default = ""},
		anchor = {cat = "hud", type = "string", default = "center",
			choices = {"top_left",
			"top", "top_right", "left", "center", "right", "bottom_left",
			"bottom", "bottom_right"}},
		x = {cat = "hud", type = "number", default = 0, min = -400, max = 400},
		y = {cat = "hud", type = "number", default = 0, min = -400, max = 400},
		width = {cat = "hud", type = "number", default = 30, min = 0,
			max = 400},
		height = {cat = "hud", type = "number", default = 15, min = 0,
			max = 400},
		size = {cat = "hud", type = "number", default = 1.7, min = 0.5,
			max = 30},
		style = {cat = "hud", type = "string", default = "shapes",
			choices = {"shapes", "plain"}},
		layout = {cat = "hud", type = "string", default = "none",
			choices = {"none", "column", "row", "auto"}},
		gap = {cat = "hud", type = "number", default = 0.6, min = 0, max = 100},
		color = {cat = "hud", type = "string", default = "#ffffff"},
		background = {cat = "hud", type = "string", default = "#000000a0"},
		border = {cat = "hud", type = "string", default = "#808080a0"},
		order = {cat = "hud", type = "number", default = 0, min = -40,
			max = 40},
		to = {type = "string", default = "everyone",
			choices = {"everyone", "player", "team"}},
		shown = {cat = "hud", type = "bool", default = false},
		screen = {cat = "hud", type = "string", default = "none",
			choices = {"none", "full", "over", "cover"}},
		tap_closes = {cat = "hud", type = "bool", default = false},
		at_once = {cat = "hud", type = "bool", default = false},
		keyboard = {cat = "hud", type = "string", default = "auto",
			choices = {"auto", "on", "off"}},
		appear = {cat = "hud", type = "string", default = "none",
			choices = {"none", "fade", "slide"}},
	},
	state = {
		shown = {default = false, shared = true, param = "shown"},
		own = {default = {}, per_player = true},
	},
	about = {
		group = "UI",
		what = "A box on the players' screens that holds the UI elements under " ..
				"it. With keyboard \"auto\", a full screen, or an over one while " ..
				"out of play, is driven by the arrow keys and Enter.",
		inputs = {
			show = "Shows it.",
			hide = "Hides it.",
			toggle = "Shows it if hidden, otherwise hides it.",
		},
		outputs = {
			shown = "Sent on show, hide or toggle. Value: true if shown, false if hidden.",
			pressed = "With screen \"cover\": a player tapped or clicked it, not one of its buttons.",
		},
		params = {
			title = "The text at its top.",
			anchor = "The corner, edge's middle or centre of the screen (or its panel) it is placed from.",
			x = "How far in from its anchor sideways, in percent of the screen's shorter side.",
			y = "How far in from its anchor up or down, in percent of the screen's shorter side.",
			width = "Its width in percent of the screen's shorter side (0 with a layout: its children's).",
			height = "Its height in percent of the screen's shorter side (0 with a layout: its children's).",
			size = "The title's text size in percent of the screen's shorter side.",
			style = "shapes: a background and a border; plain: none drawn.",
			layout = "none: children where placed; column, row, or auto (a row, a column on a portrait screen).",
			gap = "Space between laid out children, in percent of the screen's shorter side.",
			color = "The title's colour, as #rrggbb.",
			background = "The background's colour, as #rrggbbaa, or none.",
			border = "The border's colour, as #rrggbbaa, or none.",
			order = "Drawn over what it overlaps with a lower order.",
			to = "Who sees a change: everyone, the player who set it off, or that player's team.",
			shown = "Whether it is up at the start.",
			screen = "none: on the HUD; full: the whole screen, no world under it; over: over the play view; cover: over the whole screen, the game seen under it but getting no taps.",
			tap_closes = "With screen cover: a tap or click on it, not on its buttons, hides it.",
			at_once = "Act at once: with screen cover, UI elements its pressed is linked to (to: player) change on the presser's screen without waiting for the server. A player's device then knows what the tap leads to: not for a secret answer.",
			keyboard = "Whether the keys move through its buttons: auto, on (while shown) or off.",
			appear = "How it comes up as it is shown, what it holds with it: at once (none), fading in or sliding in.",
		},
	},
	inputs = {show = "none", hide = "none", toggle = "none"},
	outputs = {shown = "bool", pressed = "none"},
	-- [KIT_HUD_STYLE] Version 1's pixels as percents of the shorter side,
	-- against a 1080 p screen
	migrate = function(params, from)
		if from < 2 then
			for _, k in ipairs({"x", "y", "width", "height", "size"}) do
				if type(params[k]) == "number" then
					params[k] = math.floor(params[k] * 10000 / 1080 + 0.5) / 100
				end
			end
		end
		return params
	end,
	on_params = function(c, changed)
		if changed.shown ~= nil then
			c.state.shown = c.params.shown
		end
	end,
	on_input = function(c, input, value, by)
		local v = view(c, by)
		if input == "toggle" then
			local now = v.shown
			if now == nil then
				now = c.state.shown
			end
			v.shown = not now
		else
			v.shown = input == "show"
		end
		c:log(v.shown and "shown" or "hidden",
				v == c.state and "for everyone" or "for " .. c:name(by))
		c:emit("shown", v.shown)
	end,
	-- (a cover's alone: the server takes no other panel's)
	on_ui = function(c, phase, by)
		if phase ~= "pressed" then
			return
		end
		c:log("pressed by", c:name(by))
		c:emit("pressed")
		if c.params.tap_closes then
			c:send(c.id, "hide")
		end
	end,
}
