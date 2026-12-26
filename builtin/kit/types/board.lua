-- [KIT_PIECES] A board of spots and the pieces on it: cells (square or hex) and
-- the kit/spots under it. A piece is a row of the state `pieces`, no entity; its
-- kind is a child entity with kit/piece, whose look it has. Rows, spots' names
-- and c.board: client_lua/board.lua. Its client part draws it and takes the taps
-- and drags; what a player wishes comes here (on_report, or the inputs by a
-- player) and is done only if it may be: `who`, the spot, `landing`, then the
-- game's rules.
-- [KIT_PIECE_RULES] The rules are the first of the game's own types on this
-- entity with spots_for(c, piece, by) -> the spots it may go to (nil: no
-- opinion) or may_move(c, move, by) -> false, why; its acts come to it as inputs
-- of its outputs' names. A kit/table on the same entity has the seats and turns
local BOT = 0.7 -- s before a bot's move

local function table_of(b)
	return b.d.phase ~= nil
end

-- A seated player's row of kit/table's; nil: none
local function row_by(b, by)
	for _, s in ipairs(b.d.seats or {}) do
		if s.by == by then
			return s
		end
	end
end

-- Whether a player may move pieces now: true, or false and why (forced: a seat
-- timed out, its turn just over)
local function may_act(c, by, forced)
	local b, who = c.board, c.params.who
	if who == "everyone" or not table_of(b) then
		return true
	elseif b.d.phase ~= "play" then
		return false, b.d.phase == "over" and "The game is over" or "The game has not begun"
	end
	local s = row_by(b, by)
	if not s then
		return false, "You are watching this game"
	elseif who == "turn" and s.state ~= "acting" and not forced then
		for _, o in ipairs(b.d.seats) do
			if o.state == "acting" then
				return false, "It is " .. o.name .. "'s turn"
			end
		end
		return false, "Wait for the others"
	end
	return true
end

-- Whether a piece (b:piece's) is one of theirs to move
local function theirs(c, by, p)
	local b = c.board
	local seat = b:seat(by)
	if p.seat > 0 and #(b.d.seats or {}) > 0 and p.seat ~= seat then
		return false, "That piece is " .. b:name(p.seat) .. "'s"
	elseif c.params.who ~= "everyone" and p.side > 0 and seat > 0 and p.side ~= seat then
		return false, "That piece is " .. b:name(p.side) .. "'s"
	end
	return true
end

local function base_taken(c, o)
	local to = c.params.taken_to
	return to ~= "" and (o.name == to or o.base == to)
end

-- What the rules say of where it may go: a list, or nil (none: no opinion).
-- A taken one goes nowhere and they are not asked
local function spots_for(c, by, p)
	if c.rules.spots_for and base_taken(c, c.board:info(p.spot) or {}) then
		return {}
	end
	local l = c.rules.spots_for and c:ask("spots_for", by, p.id)
	return type(l) == "table" and l or nil
end

-- Whether it may lie there; list: spots_for's
local function may_land(c, by, p, to, list)
	local b = c.board
	local o = b:info(to)
	if not o or to == p.spot then
		return false, "It cannot go there"
	end
	if o.supply and o.supply ~= p.kind then
		return false, "It cannot go there"
	end
	if o.seat > 0 and o.x and #(b.d.seats or {}) > 0 and o.seat ~= b:seat(by) then
		return false, "That board is " .. b:name(o.seat) .. "'s"
	end
	local on = false
	for _, s in ipairs(list or {}) do
		on = on or s == to
	end
	if list and not on then
		return false, "It cannot go there"
	end
	local here = o.lay == "one" and b:at(to)
	if here and here.id ~= p.id and (c.params.landing == "refuse" or
			c.params.landing == "take" and here.side > 0 and here.side == p.side) then
		return false, "There is a piece there already"
	end
	if c.rules.may_move then
		local ok, why = c:ask("may_move", by, p.id, {does = "move", from = p.spot, to = to})
		if ok == false then
			return false, type(why) == "string" and why ~= "" and why or "It cannot go there"
		end
	end
	return true
end

local function done(c, by)
	if c.params.turn_ends == "move" and table_of(c.board) then
		c:send(c.id, "done", nil, by)
	end
end

-- A move that may be: what it lands on, itself, the turn's end
local function move(c, by, p, to, over)
	local b = c.board
	b.d.by = by
	local o = b:info(to)
	if base_taken(c, o) and type(p.id) == "number" then
		return b:take(p.id, by)
	end
	local here = o.lay == "one" and b:at(to)
	if here and here.id ~= p.id then
		if c.params.landing == "take" then
			b:take(here.id, by)
		elseif c.params.landing == "swap" then
			b:move(here.id, p.spot)
		end
	end
	b:move(p.id, to)
	if not over then
		done(c, by)
	end
end

-- The piece this player has laid tentatively (confirm)
local function laid(c, by)
	local b, seat = c.board, nil
	seat = b:seat(by)
	for _, r in ipairs(b:index()) do
		local o = r.was and b:info(r.spot)
		if o and (o.seat == 0 or o.seat == seat or #(b.d.seats or {}) == 0) then
			return r
		end
	end
end

local function answer(c, by, v)
	c.state.n = c.state.n + 1
	if v then
		v.n = c.state.n
	end
	c.state.lit[by] = v
end

local function refuse(c, by, why)
	answer(c, by, {why = why})
	c:emit("refused", why, by)
end

local function confirm(c, by, over)
	local r = laid(c, by)
	if not r then
		return false
	end
	local b, to = c.board, r.spot
	local p = b:unlay(r)
	move(c, by, p, to, over)
	return true
end

-- A player's wish: a piece (an id, or a spot's name: its top one) to a spot
local function wish(c, by, what, to)
	local b = c.board
	local ok, why = may_act(c, by)
	local r = ok and b:row(what)
	local was = r and r.was and r.spot
	local p = ok and b:piece(what)
	if ok and not p then
		ok, why = false, "There is no piece there"
	end
	if ok then
		ok, why = theirs(c, by, p)
	end
	if ok and was then
		-- (asked as if still where it came from)
		p = b:unlay(r)
		if to == p.spot then
			return answer(c, by, nil)
		end
	end
	if ok then
		ok, why = may_land(c, by, p, to, spots_for(c, by, p))
	end
	if not ok then
		if was then
			b:lay(p.id, was)
		end
		return refuse(c, by, why)
	end
	answer(c, by, nil)
	local o = b:info(to)
	if c.params.confirm and not base_taken(c, o) and not o.supply then
		local other = laid(c, by)
		if other and other.id ~= p.id then
			b:unlay(other)
		end
		return b:lay(p.id, to)
	end
	move(c, by, p, to)
end

-- flip or rotate, by a player
local function wish_does(c, by, does, what)
	local b = c.board
	local p = b:piece(what)
	local ok, why = may_act(c, by)
	if ok and not p then
		ok, why = false, "There is no piece there"
	end
	if ok then
		ok, why = theirs(c, by, p)
	end
	if ok and p.supply then
		ok, why = false, "Take it first"
	end
	if ok and c.rules.may_move then
		ok, why = c:ask("may_move", by, p.id, {does = does, from = p.spot, to = p.spot})
		ok, why = ok ~= false, type(why) == "string" and why or "It cannot be done now"
	end
	if not ok then
		return refuse(c, by, why)
	end
	b.d.by = by
	b[does](b, p.id)
end

-- A random move for a seat, of those the rules offer: whether there was one.
-- try: only whether
local function random_move(c, by, over, try)
	local b = c.board
	if not c.rules.spots_for then
		c:log("no spots_for in the game's type here: nobody can move for", b:name(b:seat(by)))
		return false
	end
	local l = {}
	for _, r in ipairs(b:index()) do
		l[#l + 1] = r.id
	end
	for _, o in ipairs(b.order) do
		l[#l + 1] = o.supply and o.name or nil
	end
	for i = #l, 1, -1 do
		local j = math.random(i)
		l[i], l[j] = l[j], l[i]
		local p = b:piece(l[i])
		local to = p and theirs(c, by, p) and spots_for(c, by, p) or {}
		for k = #to, 1, -1 do
			local m = math.random(k)
			to[k], to[m] = to[m], to[k]
			if may_land(c, by, p, to[k], to) then
				if not try then
					move(c, by, p, to[k], over)
				end
				return true
			end
		end
	end
	return false
end

local function is_bot(c, by)
	for _, p in ipairs(c.players or {}) do
		if p.by == by then
			return p.bot == true
		end
	end
	return false
end

local function acting(c)
	local l = {}
	for _, s in ipairs(c.board.d.phase == "play" and c.board.d.seats or {}) do
		l[#l + 1] = s.state == "acting" and s or nil
	end
	return l
end

-- (c.board's d has kit/table's phase: board_lit)
return {
	version = 1,
	placeable = true, -- (added too: a slab the board lies on)
	reads_players = true,
	about = {
		group = "Game",
		keywords = "board game pieces cards tabletop checkers chess hex tiles",
		what = "A board game's board: cells and the pieces on them, moved by a drag or by a tap on the piece and one on where it goes. Kinds of pieces are children with kit/piece, places beside the cells children with kit/spot. Plays with no rules; seats and turns by a kit/table on the same entity, rules by the game's own type there (spots_for, may_move).",
		inputs = {
			move = "Moves a piece: {piece = its id or a spot's name (its top one), to = a spot}. By a player it is done only if they may; by app always.",
			take = "Takes a piece off the board (to taken_to); by a player their own, and where there are no rules. Value: its id or a spot's name.",
			flip = "Flips a piece: to the kind it flips to, or face down or up. Value: its id or a spot's name.",
			rotate = "Rotates a piece a quarter (hex: a sixth). Value: its id or a spot's name.",
			shuffle = "Shuffles a spot's pieces: which has which face, nobody knows. Value: the spot's name.",
			confirm = "Confirms the piece its sender laid (confirm).",
			reset = "Every piece back as at the start.",
			began = "From the kit/table beside it: a game began.",
			round = "From the kit/table beside it.",
			turn = "From the kit/table beside it.",
			timeout = "From the kit/table beside it: a random move for that seat, of those the rules offer.",
		},
		outputs = {
			moved = "A piece was moved. Value: where it is now (a place in the world); a game's type beside it gets {piece, kind, from, to, x, y, from_x, from_y, seat}.",
			taken = "A piece was taken off the board. Value: where it was.",
			flipped = "A piece was flipped. Value: where it is.",
			rotated = "A piece was rotated. Value: where it is.",
			shuffled = "A spot was shuffled. Value: its name.",
			refused = "A player's move was refused, by them. Value: why, as they are told.",
			stuck = "The seat whose turn began has no move (only with a game's type that takes it). Value: their by.",
		},
		params = {
			grid = "Its cells: square, hex or none (kit/spots alone).",
			columns = "Cells across, where setup is empty.",
			rows = "Cells from the near side to the far one, where setup is empty.",
			cell = "A cell's width, in the world's cells.",
			squares = "One or two colours the cells are drawn in (\"#e8d0a8 #7a4a2a\"); empty: not drawn.",
			lines = "A colour for lines through the cells' middles, the pieces standing where they cross; empty: none.",
			setup = "The pieces at the start, as chess's: the far row first, rows split by /, a kind's letter, a number for that many empty cells, _ for no cell there. Rows may be of any length, each in the middle: 3/4/5/4/3 is a hexagon of hexes.",
			who = "Who moves pieces: everyone; owner (each seat its own side's); turn (the same, when it is their turn).",
			landing = "A piece moved onto another's cell: take (not one's own), stack, swap or refuse.",
			taken_to = "The kit/spot where taken pieces go; empty: out of the game.",
			turn_ends = "With a kit/table: move (a move by hand ends the turn) or done (the game's type says so by the table's done).",
			turn_to_me = "Each player sees the board from their own seat's side (each_seat: their own large and near, the others' small). Off: it is where it is for everyone. Players on chairs always see it as it is.",
			each_seat = "Every seat has a board of its own like this one: a cell is \"3,2 1\" (x, y, seat).",
			ring = "each_seat: how far from the middle the seats' boards are; 0: as near as they fit.",
			confirm = "A piece moved by hand lies there until its player taps it to confirm: only then the move is made.",
		},
	},
	params = {
		grid = {type = "string", default = "square", choices = {"square", "hex", "none"}},
		columns = {type = "number", default = 8, min = 1, max = 32},
		rows = {type = "number", default = 8, min = 1, max = 32},
		cell = {type = "number", default = 1, min = 0.05, max = 16},
		setup = {type = "string", default = ""},
		who = {type = "string", default = "everyone", choices = {"everyone", "owner", "turn"}},
		landing = {type = "string", default = "take", choices = {"take", "stack", "swap", "refuse"}},
		taken_to = {type = "string", default = ""},
		turn_ends = {type = "string", default = "move", choices = {"move", "done"}},
		confirm = {type = "bool", default = false},
		each_seat = {type = "bool", default = false},
		ring = {type = "number", default = 0, min = 0, max = 200},
		squares = {cat = "look", type = "string", default = "#e8d0a8 #7a4a2a"},
		lines = {cat = "look", type = "string", default = ""},
		turn_to_me = {cat = "look", type = "bool", default = true},
	},
	client_params = {"grid", "columns", "rows", "cell", "setup", "who", "landing", "taken_to",
		"confirm", "each_seat", "ring", "squares", "lines", "turn_to_me"},
	state = {
		pieces = {default = "", shared = true},
		stock = {default = {}, shared = true},
		-- (the faces not everyone may see: all of them, and each player's)
		faces = {default = {}, secret = true},
		mine = {default = {}, per_player = true, secret = true},
		-- (a player's picked piece: {n, piece, spots (nil: any)} or {n, why})
		lit = {default = {}, per_player = true},
		n = {default = 0},
	},
	inputs = {move = "any", take = "any", flip = "any", rotate = "any", shuffle = "string",
		confirm = "none", reset = "none", began = "any", round = "number", turn = "string",
		timeout = "string"},
	outputs = {moved = "position", taken = "position", flipped = "position",
		rotated = "position", shuffled = "string", refused = "string", stuck = "string"},
	on_start = function(c)
		c.board:start()
	end,
	on_input = function(c, input, v, by)
		local b, hand = c.board, by ~= "app" and by ~= nil
		b.d.by = by
		if input == "reset" or input == "began" then
			b:start()
			c.state.lit = {}
		elseif input == "turn" or input == "round" then
			local bot = nil
			for _, s in ipairs(acting(c)) do
				bot = bot or is_bot(c, s.by) and BOT or nil
			end
			c:after(bot, "bot")
			if c.rules.stuck then
				c:after(0, "stuck")
			end
		elseif input == "timeout" then
			if row_by(b, v) and not confirm(c, v, true) then
				random_move(c, v, true)
			end
		elseif input == "confirm" then
			confirm(c, by)
		elseif input == "shuffle" then
			local ok, why = true, nil
			if hand then
				ok, why = may_act(c, by)
			end
			if not ok then
				return refuse(c, by, why)
			end
			b:shuffle(v)
		elseif input == "move" then
			v = type(v) == "table" and v or {}
			if hand then
				wish(c, by, v.piece, v.to)
			else
				b:move(v.piece, v.to)
			end
		elseif input == "take" then
			local p = b:piece(v)
			local ok, why = true, nil
			if hand then
				ok, why = may_act(c, by)
				if ok and p then
					ok, why = theirs(c, by, p)
				end
				if ok and (c.rules.spots_for or c.rules.may_move) then
					ok, why = false, "It cannot be taken"
				end
			end
			if not ok then
				return refuse(c, by, why)
			end
			b:take(v, by)
		elseif hand then
			wish_does(c, by, input, v)
		else
			b[input](b, v)
		end
	end,
	-- {pick = a piece} its spots lit; {piece, to}; {does, piece}; {confirm = true}
	on_report = function(c, by, v)
		if type(v) ~= "table" then
			return
		end
		local b = c.board
		if v.pick ~= nil then
			local ok, why = may_act(c, by)
			local p = ok and b:piece(v.pick)
			if ok and not p then
				return
			end
			if ok then
				ok, why = theirs(c, by, p)
			end
			if not ok then
				return refuse(c, by, why)
			end
			local r = b:row(v.pick)
			local at = r and r.was and r.spot
			if at then
				p = b:unlay(r)
			end
			local l = spots_for(c, by, p)
			local id = p.id
			if at then
				b:lay(p.id, at)
			end
			answer(c, by, {piece = id, spots = l})
		elseif v.confirm then
			confirm(c, by)
		elseif v.to ~= nil then
			wish(c, by, v.piece, v.to)
		elseif v.does == "flip" or v.does == "rotate" then
			wish_does(c, by, v.does, v.piece)
		end
	end,
	on_timer = function(c, name)
		local any = false
		for _, s in ipairs(acting(c)) do
			if name == "stuck" then
				if not random_move(c, s.by, true, true) then
					c:emit("stuck", s.by, s.by)
					c:send(c.id, "stuck", s.by, s.by, {kit = false})
				end
			elseif name == "bot" and is_bot(c, s.by) then
				any = random_move(c, s.by) or any
			end
		end
		if any then
			c:after(BOT, "bot")
		end
	end,
}
