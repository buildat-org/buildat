-- The players on everyone's screen ([KIT_PLAYER_LIST]): under `title`, a
-- row a player here, the name in their team's colour (`color` in no team)
-- and their score (kit/score, what a kit/scoreboard adds to) at the
-- right, the highest first; a bot's name with " (bot)". Where and its
-- looks as kit/ui_text's; "show", "hide" and "toggle" for everyone.
-- simplified: read again each second, so a join or a score shows up to a
-- second late; a player's join or a score's change as an event is the
-- upgrade
local function rows(c)
	local col = {}
	for _, t in ipairs(c.teams or {}) do
		for _, id in ipairs(t.state.members or {}) do
			col[id] = t.params.color
		end
	end
	local l = {}
	for _, p in ipairs(c.players or {}) do
		if p.here then
			local s = p.state["kit/score"] and p.state["kit/score"].score or 0
			-- ([KIT_AIRSHIPS_BOTS_2] a bot marked: a pick)
			l[#l + 1] = {p.label .. (p.bot and " (bot)" or ""), col[p.id] or "", s}
		end
	end
	table.sort(l, function(a, b)
		if a[3] ~= b[3] then
			return a[3] > b[3]
		end
		return a[1] < b[1]
	end)
	return l
end

local function update(c)
	local l = rows(c)
	local key = {}
	for _, r in ipairs(l) do
		key[#key + 1] = table.concat(r, " ")
	end
	key = table.concat(key, ", ")
	if key ~= c.state.key then
		c.state.key = key
		c.state.value = l
		c:log("players:", key == "" and "-" or key)
	end
	c:after(1)
end

return {
	version = 1,
	no_position = true,
	reads_players = true,
	reads_teams = true,
	ui = {kind = "players", text = "param:title",
		anchor = "param:anchor", x = "param:x", y = "param:y",
		width = "param:width", height = "param:height", color = "param:color",
		background = "param:background", border = "param:border",
		style = "param:style", size = "param:size", order = "param:order"},
	params = {
		title = {cat = "hud", type = "string", default = "Players"},
		anchor = {cat = "hud", type = "string", default = "top_right",
			choices = {"top_left",
			"top", "top_right", "left", "center", "right", "bottom_left",
			"bottom", "bottom_right"}},
		x = {cat = "hud", type = "number", default = 1, min = -400, max = 400},
		y = {cat = "hud", type = "number", default = 12, min = -400,
			max = 400},
		width = {cat = "hud", type = "number", default = 0, min = 0, max = 400},
		height = {cat = "hud", type = "number", default = 0, min = 0,
			max = 400},
		size = {cat = "hud", type = "number", default = 1.8, min = 0.5,
			max = 30},
		style = {cat = "hud", type = "string", default = "shapes",
			choices = {"shapes", "plain"}},
		color = {cat = "hud", type = "string", default = "#ffffff"},
		background = {cat = "hud", type = "string", default = "#000000a0"},
		border = {cat = "hud", type = "string", default = "#808080a0"},
		order = {cat = "hud", type = "number", default = 0, min = -40,
			max = 40},
		shown = {cat = "hud", type = "bool", default = true},
	},
	state = {
		shown = {default = true, shared = true, param = "shown"},
		-- {{name, team colour or "", score}...}
		value = {default = {}, shared = true},
		key = {default = ""},
	},
	about = {
		group = "UI",
		what = "The players with their team colours and scores, on the screen.",
		inputs = {
			show = "Shows it.",
			hide = "Hides it.",
			toggle = "Shows it if hidden, otherwise hides it.",
		},
		params = {
			title = "The text over the rows.",
			anchor = "The corner, edge's middle or centre of the screen (or its panel) it is placed from.",
			x = "How far in from its anchor sideways, in percent of the screen's shorter side.",
			y = "How far in from its anchor up or down, in percent of the screen's shorter side.",
			width = "Its width in percent of the screen's shorter side (0: the rows').",
			height = "Its height in percent of the screen's shorter side (0: the rows').",
			size = "The text's size in percent of the screen's shorter side.",
			style = "shapes: a background and a border round it; plain: the text alone.",
			color = "The title's colour, and a name's for a player in no team, as #rrggbb.",
			background = "The background's colour, as #rrggbbaa, or none.",
			border = "The border's colour, as #rrggbbaa, or none.",
			order = "Drawn over what it overlaps with a lower order.",
			shown = "Whether it is up at the start.",
		},
	},
	inputs = {show = "none", hide = "none", toggle = "none"},
	on_start = update,
	on_timer = update,
	on_params = function(c, changed)
		if changed.shown ~= nil then
			c.state.shown = c.params.shown
		end
	end,
	on_input = function(c, input)
		if input == "toggle" then
			c.state.shown = not c.state.shown
		else
			c.state.shown = input == "show"
		end
	end,
}
