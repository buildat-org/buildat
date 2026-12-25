-- A view of the play on the players' screens ([KIT_LOBBY]): a picture of
-- the scene following a player, the one in play longest (the earliest
-- "follow" without an "unfollow" since: kit/lobby's entered and left
-- linked to them), falling back to any player here; with none, its `title`
-- and "Nobody is playing". Its camera is each client's own (its turn and
-- distance from the body: a side camera's, a chase camera's) at the
-- followed player's body. A lobby's corner, a spectators' screen. Where and
-- its looks as kit/ui_text's; "show", "hide" and "toggle" for everyone.
-- [KIT_VIEW_FRAME] With a `target` (an entity; 0: the player as above) it
-- frames that entity as kit/controls' frame would (its look's box, else what
-- it and the entities under it draw, frame_margin round it) at the scene's
-- kit/controls' angle and yaw (side: level), to the picture's own shape, no
-- body followed: a board game's mini-map of the table (the others' boards
-- while the camera frames one's own seat). `projection` controls (the
-- controls' ortho), perspective or ortho. No shadows; drawn again as the fit
-- changes, else at most `fps` times a second (0: every frame), only while
-- shown. Each player's own target by c:set_param{player} or the input
-- target (an entity id or 0; by a player theirs, by nobody everyone's). At
-- a corner or an edge it counts as HUD for kit/controls' frame_hud.
-- simplified: the fallback is the lowest id here; read again each second
-- (a join or a leave up to a second late)
local function here(c)
	local h = {}
	for _, p in ipairs(c.players or {}) do
		if p.here then
			h[p.id] = true
		end
	end
	return h
end

local function update(c)
	local h, target = here(c), 0
	for _, id in ipairs(c.state.queue) do
		if h[id] then
			target = id
			break
		end
	end
	if target == 0 then
		for id in pairs(h) do
			if target == 0 or id < target then
				target = id
			end
		end
	end
	if target ~= c.state.value then
		c.state.value = target
		c:log("follows", target ~= 0 and c:name("player:" .. target) or "nobody")
	end
end

local function tick(c)
	update(c)
	c:after(1)
end

return {
	version = 1,
	no_position = true,
	reads_players = true,
	ui = {kind = "view", text = "param:title", anchor = "param:anchor",
		x = "param:x", y = "param:y", width = "param:width",
		height = "param:height", color = "param:color",
		background = "param:background", border = "param:border",
		style = "param:style", size = "param:size", order = "param:order",
		target = "param:target", projection = "param:projection",
		fps = "param:fps"},
	params = {
		title = {cat = "hud", type = "string", default = ""},
		anchor = {cat = "hud", type = "string", default = "bottom_right",
			choices = {"top_left",
			"top", "top_right", "left", "center", "right", "bottom_left",
			"bottom", "bottom_right"}},
		x = {cat = "hud", type = "number", default = 2, min = -400, max = 400},
		y = {cat = "hud", type = "number", default = 2, min = -400, max = 400},
		width = {cat = "hud", type = "number", default = 48, min = 0, max = 400},
		height = {cat = "hud", type = "number", default = 27, min = 0,
			max = 400},
		size = {cat = "hud", type = "number", default = 1.6, min = 0.5,
			max = 30},
		style = {cat = "hud", type = "string", default = "shapes",
			choices = {"shapes", "plain"}},
		color = {cat = "hud", type = "string", default = "#ffffff"},
		background = {cat = "hud", type = "string", default = "#000000a0"},
		border = {cat = "hud", type = "string", default = "#808080a0"},
		order = {cat = "hud", type = "number", default = 0, min = -40,
			max = 40},
		shown = {cat = "hud", type = "bool", default = true},
		target = {cat = "look", type = "entity", default = 0},
		projection = {cat = "look", type = "string", default = "controls",
			choices = {"controls", "perspective", "ortho"}},
		fps = {cat = "look", type = "number", default = 10, min = 0, max = 60},
	},
	state = {
		shown = {default = true, shared = true, param = "shown"},
		-- The player followed (their entity's id; 0 none)
		value = {default = 0, shared = true},
		queue = {default = {}},
	},
	about = {
		group = "UI",
		what = "A view of the game that follows a player or frames an entity (a mini-map), on the players' screens.",
		keywords = "lobby camera spectate watch viewport minimap mini-map thumbnail board",
		inputs = {
			follow = "Marks the player who set it off as in play, followed after those before.",
			unfollow = "Marks the player who set it off as out of play.",
			target = "Frames this entity id (0: follows a player again): for the player who set it off, by nobody for everyone.",
			show = "Shows it.",
			hide = "Hides it.",
			toggle = "Shows it if hidden, otherwise hides it.",
		},
		params = {
			title = "The text shown with \"Nobody is playing\" while nobody is followed.",
			anchor = "The corner, edge's middle or centre of the screen (or its panel) it is placed from.",
			x = "How far in from its anchor sideways, in percent of the screen's shorter side.",
			y = "How far in from its anchor up or down, in percent of the screen's shorter side.",
			width = "Its width in percent of the screen's shorter side.",
			height = "Its height in percent of the screen's shorter side.",
			size = "The text's size in percent of the screen's shorter side.",
			style = "shapes: a background and a border round it; plain: the picture alone.",
			color = "The text's colour, as #rrggbb.",
			background = "The background's colour, as #rrggbbaa, or none.",
			border = "The border's colour, as #rrggbbaa, or none.",
			order = "Drawn over what it overlaps with a lower order.",
			shown = "Whether it is up at the start.",
			target = "An entity the view frames, as kit/controls' frame does (its look's box, else what it and the entities under it draw), at the controls' angle: a board game's table seen small. 0: it follows a player.",
			projection = "With a target: controls takes kit/controls' ortho; perspective or ortho.",
			fps = "With a target: how many times a second at most it is drawn again while nothing in its fit changes (0: every frame).",
		},
	},
	inputs = {follow = "none", unfollow = "none", show = "none", hide = "none",
		toggle = "none", target = "any"},
	on_start = tick,
	on_timer = tick,
	on_params = function(c, changed)
		if changed.shown ~= nil then
			c.state.shown = c.params.shown
		end
	end,
	on_input = function(c, input, value)
		if input == "follow" or input == "unfollow" then
			local id, q = c.player, c.state.queue
			for i = #q, 1, -1 do
				if q[i] == id then
					table.remove(q, i)
				end
			end
			if input == "follow" and id then
				q[#q + 1] = id
			end
			update(c)
		elseif input == "target" then
			-- ([KIT_VIEW_FRAME] the player's own, or play's for everyone)
			local v = math.max(0, math.floor(tonumber(value) or 0))
			c:set_param(c.id, "kit/ui_view", "target", v,
					c.player and {player = c.player} or nil)
			c:log("target", v, c.player and "for " .. c:name("player:" .. c.player)
					or "for everyone")
		elseif input == "toggle" then
			c.state.shown = not c.state.shown
		else
			c.state.shown = input == "show"
		end
	end,
}
