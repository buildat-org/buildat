-- [KIT_PIECES] A place for pieces beside a kit/board's cells, a child of the
-- board where it lies: a tray, a pile, a bowl of stones. Its name is what moves
-- and rules call it by; one for each seat is "name 1", "name 2"...
return {
	version = 1,
	placeable = true, -- (added too: a tray's own look)
	about = {
		group = "Game",
		keywords = "board game pile deck tray hand bowl supply",
		what = "A place for pieces beside the cells of the kit/board it is under: a tray for the taken ones, a pile, a bowl of stones that never runs out, a hand for each seat.",
		params = {
			lay = "How pieces lie on it: one (one alone, as on a cell), pile (on each other), heap (side by side) or fan (a hand of cards: each player's own large along the bottom of their screen, in the order of its faces, the others' small at the top).",
			seen = "Who may see its pieces' faces: all, owner (its seat's player) or nobody. The others are not sent them.",
			seat = "Whose it is: empty for nobody's, a seat's number, or each for one before every seat. Only its own seat takes pieces from it.",
			holds = "The letters of the kinds it has at the start (\"www\": three; a kind with faces: one of each; dice one each letter). w*: a supply that never runs out, w*60 one of 60.",
			deal = "How many it is dealt from deal_from as a game begins (with a kit/table; else as Play begins): each seat's as many.",
			deal_from = "The kit/spot it is dealt from (each seat's own, where each has one of that name).",
		},
	},
	params = {
		lay = {type = "string", default = "pile", choices = {"one", "pile", "heap", "fan"}},
		seen = {type = "string", default = "all", choices = {"all", "owner", "nobody"}},
		seat = {type = "string", default = ""},
		holds = {type = "string", default = ""},
		deal = {type = "number", default = 0, min = 0, max = 60},
		deal_from = {type = "string", default = ""},
	},
	client_params = {"lay", "seen", "seat", "holds"},
}
