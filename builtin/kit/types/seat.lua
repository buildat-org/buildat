-- A seat ([KIT_COMPONENTS]): a use of the entity it is on takes the player's controls
-- for that entity's movement (kit/car), F or the touch bar's Exit leaves it. One holder.
-- [KIT_VEHICLE_MOVEMENTS] On the moved entity or on a child of it (a deck's seat, a
-- turret's): the nearest movement on it or above it is what it drives.
-- [KIT_TABLE_IN_WORLD] With no movement there it is a chair: its user sits at it
-- (walking stops, the others see them sit) till F or Exit puts them back where they
-- stood. Under a table (a type hearing on_sit: kit/table) or with a frame its view is
-- the table from the chair's side, a cursor for a pointer, whatever the game's camera
-- is; clicks then reach what is at that table alone, from any distance. Neither: a
-- bench, the camera and the reach as before.
return {
	version = 1,
	about = {
		what = "A seat: a player who uses this entity drives its movement, or that of what it is under. With no movement there: a chair, to sit at a table (kit/table's who \"chairs\") or just to sit. Its place is the floor cell's, it faces what its player looks at.",
		params = {
			frame = "A chair's view: the entity it frames, as kit/controls' frame (0: the kit/table it is under; none: the game's camera). kit/controls' input frame for the player goes over it.",
			pitch = "A chair's view: how far down it looks (degrees; 90: straight down, less shows the room behind). The view is from about 2.5 cells over a table 2.5 wide at 45: under a ceiling 3 cells up, 30.",
		},
	},
	component = true,
	usable = true,
	seat = true,
	params = {
		frame = {type = "entity", default = 0},
		pitch = {type = "number", default = 45, min = 10, max = 90},
	},
}
