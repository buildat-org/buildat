-- Buildat: apps/workbench/launcher/init.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
-- The tile on the launch grid ([LAUNCH_GRID]) and its games
-- ([WORKBENCH_PROJECTS]): the tile and Manage open Manage (New in it), New
-- its name screen; a save is a game, its "Manage..." Manage with it
-- selected
return function(ctx)
	local function manage(params)
		return function() ctx.launch{app = "workbench", params = params} end
	end
	return {{id = "play", label = "Workbench",
		icon = "icon.png", order = 150,
		description = "A blank world for Kit: build, place components, link them and play",
		run = manage({menu = "projects"})},
	{id = "new", label = "New Workbench game", icon = "icon.png",
		order = 151, description = "A new Workbench game, empty or from a template",
		run = manage({menu = "new"})},
	-- [KIT_BOARD_START] picked and played, no name asked
	{id = "board", label = "Make a board game", icon = "board.png",
		order = 149, description = "Pick one, play it at once, invite friends, "..
				"change it: checkers, chess, cards or an empty table",
		run = manage({menu = "board"})},
	{id = "manage", label = "Manage Workbench games", icon = "icon.png",
		order = 152, description = "Open, rename or delete Workbench games",
		run = manage({menu = "projects"})},
	{id = "manage_project", label = "Manage...", for_save = true,
		run = function(save)
			ctx.launch{app = "workbench",
					params = {menu = "projects", project = save}}
		end}}
end
