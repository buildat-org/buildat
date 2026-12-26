-- [KIT_PIECES] A kind of piece: a child of a kit/board whose own look (and what
-- is under it) is the look of every piece of the kind. In play it is not drawn
-- itself nor met by anything: the board draws copies of it. Its name is what a
-- game's rules read as the piece's (p.name)
return {
	version = 1,
	component = true,
	about = {
		group = "Game",
		keywords = "board game piece token card tile checkers chess dice cards",
		what = "A kind of piece on the kit/board it is under: every piece of the kind looks as this entity does, with what is under it. Not seen itself in play.",
		params = {
			key = "Its letter in the board's setup and in a kit/spot's holds: one of a-z and A-Z, another for each kind.",
			side = "The seat (from 1) whose pieces these are; 0: anyone's.",
			faces = "Words, one of which each piece has (\"A 2 3 4\"; a die's \"1 2 3 4 5 6\"): drawn on it as text (or by the client part of the game's type on the board: draw_face), and told only to who may see it. A spot that holds the kind has one of each. 256 bytes at most.",
			suits = "Each of the faces in each of these (\"♠ ♥ ♦ ♣\": 13 faces, a pack of 52), drawn as playing cards.",
			back = "The colour of its back (\"#2050a0\"), seen while it is face down or its face is not told; empty: as its look is.",
			does = "What a second tap on the picked piece does: flip, rotate or nothing. roll: it is a die, and a tap rolls every die on its spot.",
			upright = "Each player sees it the right way up from their own side of the board (a figure drawn on it); off: it is turned with the board.",
			flips_to = "The letter of the kind it becomes when flipped (a man a king); empty: it is turned face down or up.",
		},
	},
	params = {
		key = {type = "string", default = "a"},
		side = {type = "number", default = 0, min = 0, max = 32},
		faces = {type = "string", default = ""},
		suits = {type = "string", default = ""},
		back = {type = "string", default = ""},
		does = {type = "string", default = "nothing", choices = {"nothing", "flip", "rotate", "roll"}},
		flips_to = {type = "string", default = ""},
		upright = {type = "bool", default = false},
	},
	client_params = {"key", "side", "faces", "suits", "back", "does", "flips_to", "upright"},
}
