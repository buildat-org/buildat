-- The game's rules ([KIT_TOOLS_1], stage 7c) on the app root: peaceful
-- (players take no damage: Kit's hits on them refused). A region's pvp
-- and damage, and a team's friendly_fire, are the others Kit's hits ask.
-- Without one on the root, Kit plays by these defaults.
-- [KIT_INVENTORY_PLAY] **Building**: "inventory" (a dig takes its time by
-- the voxel's material group and the held item, and drops the voxel into
-- the inventory at the item's level or above; a place puts down one of
-- the held slot's voxel, taken from it) or "creative" (the palette, every
-- voxel at once and free, nothing dropped: version 1's dig_by_tools off).
-- dig and place: off, no player digs or places in play (a region's rules
-- confine them further where they are on); placed_only: a player digs
-- only what players placed in this round (the round's marks: in a
-- persistent world, or with "Always keep builds", nothing counts).
-- **The inventory**: `slots` its size (0: unlimited, counts only),
-- `hotbar` its first slots on the screen (0: none), `stack` the stack
-- size of an item whose type names none, `full` what an add past the room
-- does ("drop": the rest a pickup where the player is; "refuse"),
-- `drop_items` (the drop key and a stack let go out of the screen),
-- `screen` (the inventory screen, its key E). `on_death`: "keep", "drop"
-- (each stack a pickup where they died) or "lose".
-- [KIT_HUD] show_health: the health bar on each player's screen.
-- [KIT_HUD_STYLE] Where Kit's own HUD is and how the health bar looks: its
-- health_* a kit/ui_bar's parameters (of source "health"; percent of the
-- screen's shorter side), the anchor, x and y of hotbar_*, feed_* (the kill
-- feed), hint_* (the spectate hint) and item_line_* (the fallback item
-- line). Edit mode's drags write them here, on the scene's own kit/game_rules
-- (placed "on": "scene") when it has one: it overrides these for that scene.
-- [KIT_CTF] hand_level: the highest material level a hand digs (a dig at
-- a hand's speed: nothing held, or an item with no dig speed for the
-- voxel's group); one above it is refused. 15 (the default): any
-- [KIT_CTF] respawn: a dead player back at their spawn "at_once", or
-- "on_signal": waiting (no actions, their body still, "Waiting to
-- respawn" on their screen) until the input respawn, which respawns
-- every player of the round waiting
-- [KIT_PAUSE_ALONE] pause_alone: in play, a scene pauses while the one
-- player in it (placed, not editing) has the pause menu open: its bodies,
-- creatures, vehicles, projectiles, timers and clock (c.now) stop until
-- the menu closes or a second player comes in
-- [VOICE_CHAT] voice (experimental): players talk (builtin/voice/api.h);
-- voice_channel "proximity" (within voice_range cells, fainter farther),
-- "team" (the kit/team's players, anywhere in the scene) or "global" (the
-- scene). Each player's own preference opens their microphone; a scene
-- hears only itself.
-- [KIT_RTS] fog: fog of war in its scenes. A unit (kit/unit) of a team and
-- what is under it reach a player of another team only while one of their
-- team's units sees it (its sight, through rock); the voxels their units do
-- not see are drawn darker on their screen. A player in no team, a builder in
-- the tools and the server's camera see everything.
-- [KIT_SCENE_TREE] One placed on a scene ("on": "scene") is that scene's
-- and the scenes' under it, whole: a player's rules are the nearest copy's
-- from their scene up, the root's last. The HUD's parameters go further:
-- each the nearest copy's that sets it.
-- simplified: the inventory's size and screen (slots, hotbar, stack,
-- full, drop_items, screen) are game-wide, the root's in every scene: a
-- player has one inventory wherever they are
local ANCHORS = {"top_left", "top", "top_right", "left", "center", "right",
	"bottom_left", "bottom", "bottom_right"}
return {
	version = 2,
	root = true,
	-- [KIT_SINGLE] the nearest copy is used: one a holder (the root, a scene)
	single = true,
	params = {
		peaceful = {type = "bool", default = false},
		building = {type = "string", default = "inventory",
			choices = {"inventory", "creative"}},
		dig = {type = "bool", default = true},
		place = {type = "bool", default = true},
		placed_only = {type = "bool", default = false},
		slots = {type = "number", default = 36, min = 0, max = 100},
		hotbar = {cat = "hud", type = "number", default = 9, min = 0, max = 10},
		stack = {type = "number", default = 99, min = 1, max = 1000000},
		full = {type = "string", default = "drop", choices = {"drop", "refuse"}},
		drop_items = {type = "bool", default = true},
		screen = {type = "bool", default = true},
		on_death = {type = "string", default = "keep",
			choices = {"keep", "drop", "lose"}},
		show_health = {cat = "hud", type = "bool", default = true},
		health_style = {cat = "hud", type = "string", default = "shapes",
			choices = {"shapes", "plain"}},
		health_form = {cat = "hud", type = "string", default = "bar",
			choices = {"bar", "pie"}},
		health_direction = {cat = "hud", type = "string",
			default = "left_to_right",
			choices = {"left_to_right", "right_to_left", "bottom_to_top",
			"top_to_bottom"}},
		health_label = {cat = "hud", type = "string", default = "{value:int}"},
		health_color = {cat = "hud", type = "string", default = "#d82828"},
		health_background = {cat = "hud", type = "string",
			default = "#000000a0"},
		health_border = {cat = "hud", type = "string", default = "#808080a0"},
		health_size = {cat = "hud", type = "number", default = 1.8, min = 0.5,
			max = 30},
		health_pulse_below = {cat = "hud", type = "number", default = 0,
			min = 0, max = 1},
		health_blink_below = {cat = "hud", type = "number", default = 0.25,
			min = 0, max = 1},
		health_anchor = {cat = "hud", type = "string", default = "bottom",
			choices = ANCHORS},
		health_x = {cat = "hud", type = "number", default = 0, min = -400,
			max = 400},
		health_y = {cat = "hud", type = "number", default = 10.2, min = -400,
			max = 400},
		health_width = {cat = "hud", type = "number", default = 20, min = 0,
			max = 400},
		health_height = {cat = "hud", type = "number", default = 2.4, min = 0,
			max = 400},
		health_order = {cat = "hud", type = "number", default = 0, min = -40,
			max = 40},
		hotbar_anchor = {cat = "hud", type = "string", default = "bottom",
			choices = ANCHORS},
		hotbar_x = {cat = "hud", type = "number", default = 0, min = -400,
			max = 400},
		hotbar_y = {cat = "hud", type = "number", default = 2.8, min = -400,
			max = 400},
		feed_anchor = {cat = "hud", type = "string", default = "top_right",
			choices = ANCHORS},
		feed_x = {cat = "hud", type = "number", default = 0.9, min = -400,
			max = 400},
		feed_y = {cat = "hud", type = "number", default = 3.7, min = -400,
			max = 400},
		hint_anchor = {cat = "hud", type = "string", default = "bottom",
			choices = ANCHORS},
		hint_x = {cat = "hud", type = "number", default = 0, min = -400,
			max = 400},
		hint_y = {cat = "hud", type = "number", default = 13.4, min = -400,
			max = 400},
		item_line_anchor = {cat = "hud", type = "string", default = "bottom",
			choices = ANCHORS},
		item_line_x = {cat = "hud", type = "number", default = 0, min = -400,
			max = 400},
		item_line_y = {cat = "hud", type = "number", default = 7.4, min = -400,
			max = 400},
		hand_level = {type = "number", default = 15, min = 0, max = 15},
		respawn = {type = "string", default = "at_once",
			choices = {"at_once", "on_signal"}},
		pause_alone = {type = "bool", default = true},
		fog = {type = "bool", default = false},
		voice = {type = "bool", default = false},
		voice_channel = {type = "string", default = "proximity",
			choices = {"proximity", "team", "global"}},
		voice_range = {type = "number", default = 20, min = 1, max = 500},
	},
	about = {
		group = "World",
		keywords = "settings",
		what = "The game's rules: damage, building, the inventory, respawns and Kit's HUD.",
		inputs = {
			respawn = "Respawns every waiting player. Value: not read; `respawn` must be on_signal.",
		},
		params = {
			peaceful = "Players take no damage.",
			building = "Inventory: digs take time and drop the voxel, places use it up; creative: every voxel, free.",
			dig = "Players may dig in play.",
			place = "Players may place in play.",
			placed_only = "Players dig only what players placed in this round.",
			slots = "The inventory's size (0: unlimited, counts only).",
			hotbar = "How many of the first slots show on the screen (0: none).",
			stack = "The stack size of an item whose type names none.",
			full = "What an add past the inventory's room does: drops the rest where the player is, or refuses.",
			drop_items = "Players may drop items: the drop key, or a stack let go off the screen.",
			screen = "Players have the inventory screen (its key E).",
			on_death = "What a player's items do at their death: kept, dropped where they died, or lost.",
			show_health = "The health bar on each player's screen.",
			health_style = "Shapes: a background, a border and a fill; plain: a flat track and fill.",
			health_form = "The health bar as a bar or a pie.",
			health_direction = "The way the health bar's fill runs.",
			health_label = "The health bar's text ({value:int}: the hit points).",
			health_color = "The health bar's fill colour, as #rrggbb.",
			health_background = "The health bar's background colour, as #rrggbbaa or \"none\".",
			health_border = "The health bar's border colour, as #rrggbbaa or \"none\".",
			health_size = "The health bar's text size in percent of the screen's shorter side.",
			health_blink_below = "The health bar blinks below this share of the max (0: never).",
			health_pulse_below = "The health bar pulses, swelling and dimming softly, below this share of the max (0: never).",
			health_anchor = "The screen's corner, edge or centre the health bar is placed from.",
			health_x = "The health bar's place across from its anchor, in percent of the screen's shorter side.",
			health_y = "The health bar's place up or down from its anchor, in percent of the screen's shorter side.",
			health_width = "The health bar's width in percent of the screen's shorter side.",
			health_height = "The health bar's height in percent of the screen's shorter side.",
			health_order = "Over or under the HUD elements the health bar overlaps.",
			hotbar_anchor = "The screen's corner, edge or centre the hotbar is placed from.",
			hotbar_x = "The hotbar's place across from its anchor, in percent of the screen's shorter side.",
			hotbar_y = "The hotbar's place up or down from its anchor, in percent of the screen's shorter side.",
			feed_anchor = "The screen's corner, edge or centre the kill feed is placed from.",
			feed_x = "The kill feed's place across from its anchor, in percent of the screen's shorter side.",
			feed_y = "The kill feed's place up or down from its anchor, in percent of the screen's shorter side.",
			hint_anchor = "The screen's corner, edge or centre the spectating hint is placed from.",
			hint_x = "The spectating hint's place across from its anchor, in percent of the screen's shorter side.",
			hint_y = "The spectating hint's place up or down from its anchor, in percent of the screen's shorter side.",
			item_line_anchor = "The screen's corner, edge or centre the held item's line is placed from.",
			item_line_x = "The held item's line's place across from its anchor, in percent of the screen's shorter side.",
			item_line_y = "The held item's line's place up or down, in percent of the screen's shorter side.",
			hand_level = "The highest material level a bare hand digs (15: any).",
			respawn = "A dead player respawns at once, or waits for the respawn input.",
			pause_alone = "The scene pauses while its only player has the pause menu open.",
			fog = "Fog of war: another team's units are hidden from a player until one of their team's units sees them.",
			voice = "Voice chat: players talk with their microphones (each turns it on in their own preferences). Experimental.",
			voice_channel = "Who hears a player: those near (proximity, louder nearer), their team (anywhere in the scene; one in no team: proximity) or everyone in the scene. Experimental.",
			voice_range = "Proximity's range in cells: heard at full within a quarter of it, then fainter to nothing at it. Experimental.",
		},
	},
	inputs = {respawn = "any"},
	on_input = function(c, input)
		if input == "respawn" then
			c:respawn_waiting()
		end
	end,
	-- Waiting players respawned when they would not wait any more
	on_params = function(c)
		if c.params.respawn == "at_once" then
			c:respawn_waiting()
		end
	end,
	-- Version 1's dig_by_tools gone: building replaces it (nothing is
	-- released: every game plays by the inventory)
	migrate = function(params, from)
		params.dig_by_tools = nil
		return params
	end,
}
