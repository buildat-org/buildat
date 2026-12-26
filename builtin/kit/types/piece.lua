-- [KIT_PIECES] A kind of piece: a child of a kit/board whose own look (and what
-- is under it) is the look of every piece of the kind. In play it is not drawn
-- itself nor met by anything: the board draws copies of it. Its name is what a
-- game's rules read as the piece's (p.name)
return {
	version = 1,
	component = true,
	about = {
		group = "Game",
		keywords = "board game piece token card tile checkers chess",
		what = "A kind of piece on the kit/board it is under: every piece of the kind looks as this entity does, with what is under it. Not seen itself in play.",
		params = {
			key = "Its letter in the board's setup and in a kit/spot's holds: one of a-z and A-Z, another for each kind.",
			side = "The seat (from 1) whose pieces these are; 0: anyone's.",
			faces = "Words, one of which each piece has (\"A 2 3 4\"): drawn on it as text, and told only to who may see it. A spot that holds the kind has one of each. Empty: none.",
			does = "What a second tap on the picked piece does: flip, rotate or nothing.",
			flips_to = "The letter of the kind it becomes when flipped (a man a king); empty: it is turned face down or up.",
		},
	},
	params = {
		key = {type = "string", default = "a"},
		side = {type = "number", default = 0, min = 0, max = 32},
		faces = {type = "string", default = ""},
		does = {type = "string", default = "nothing", choices = {"nothing", "flip", "rotate"}},
		flips_to = {type = "string", default = ""},
	},
	client_params = {"key", "side", "faces", "does", "flips_to"},
}
