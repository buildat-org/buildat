-- [KIT_PIECES] A board of spots and the pieces on it: cells (squares or hexes) and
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
-- [KIT_TABLE_UNDONE] take_back: a player's last move by hand is kept in `last`;
-- their wish to have it back goes to the table (undone), whose acts_again does it
local BOT = 0.7 -- s before a bot's move
local OFF = "The game's rules are off" -- (disabled: its log says why)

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
	if b.rules.off then
		return false, OFF
	elseif who == "everyone" or not table_of(b) then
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

-- Whether a piece (b:piece's) is one of theirs to move, with none on it
local function theirs(c, by, p)
	local b = c.board
	local seat = b:seat(by)
	if not p.supply and not b:loose(p) then
		return false, "Another piece lies on it"
	elseif p.seat > 0 and #(b.d.seats or {}) > 0 and p.seat ~= seat then
		return false, "That piece is " .. b:name(p.seat) .. "'s"
	elseif c.params.who ~= "everyone" and p.side > 0 and seat > 0 and p.side ~= seat then
		-- ([KIT_BOARD_START] a side whose seat is not there yet, or is gone for
		-- good: whoever is left plays it too. who turn: the table plays that seat on)
		for _, s in ipairs(b.d.seats or {}) do
			if s.seat == p.side and (s.state ~= "gone" or c.params.who == "turn") then
				return false, "That piece is " .. s.name .. "'s"
			end
		end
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
	local b = c.board
	if not b.rules.spots_for then
		return nil
	elseif base_taken(c, b:info(p.spot) or {}) then
		return {}
	end
	local l, out = b:ask("spots_for", by, p.id), {}
	if l ~= nil and type(l) ~= "table" and not b.said then
		b.said = true
		c:log("spots_for returned a " .. type(l) .. ", not a list of spots' names: nothing is allowed")
	end
	for _, s in ipairs(type(l) == "table" and l or {}) do
		out[#out + 1] = type(s) == "string" and s or nil
	end
	return l ~= nil and out or nil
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
	if p.supply and b:full() then
		return false, "The board is full"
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
	if b.rules.may_move then
		local ok, why = b:ask("may_move", by, p.id, {does = "move", from = p.spot, to = to})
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

-- What a player did last by hand (take_back): {id, kind, from, to}, or why it
-- cannot be taken back
local LOST = "That move cannot be taken back"
local function last(c, by, l)
	if c.params.take_back and row_by(c.board, by) then
		c.state.last[by] = l
	end
end

-- Whether a move by hand, r's from one spot to another, showed somebody its face
-- (not: a card of one's own hand onto one's own hidden board)
local function showed(c, by, r, from, to)
	local function seen(o)
		return o.seen == "owner" and o.seat or o.seen == "all" and "all" or 0
	end
	local a, z = seen(from), seen(to)
	return r.face and not r.down and (from.supply ~= nil or a ~= "all" and z ~= 0 and a ~= z and
			not (a ~= 0 and c.params.hide_moves and to.seat == c.board:seat(by)))
end

-- A move that may be: what it lands on, itself, the turn's end
local function move(c, by, p, to, over)
	local b = c.board
	b.d.by = by
	b:hide(b:seat(by))
	local o, from = b:info(to), p.spot
	last(c, by, {id = p.id, why = LOST})
	if base_taken(c, o) and type(p.id) == "number" then
		return b:take(p.id, by)
	end
	local here = o.lay == "one" and b:at(to)
	local r = here and here.id ~= p.id and b:row(here.id)
	if r and r.was then -- (one only laid there: back)
		b:unlay(r)
		here = b:at(to)
	end
	local took = here and here.id ~= p.id and c.params.landing == "take"
	if took then
		b:take(here.id, by)
	end
	local q = b:move(p.id, to)
	if q and not took and not over then
		last(c, by, {id = q.id, kind = q.kind, from = from, to = to, why = showed(c, by, b:row(q.id),
				b:info(from), o) and "What has been seen cannot be taken back" or nil})
	end
	if not over then
		done(c, by)
	end
end

-- The row of the piece this player has laid tentatively (confirm); nil: none
local function laid(c, by)
	local p = c.board:laid(by)
	return p and c.board:row(p.id)
end

local function answer(c, by, v)
	c.state.n = c.state.n + 1
	v.n = c.state.n
	c.state.lit[by] = v
end

-- (of: the client's number of the wish it answers, back to it; id: what it picked)
local function refuse(c, by, why, of, id)
	answer(c, by, {why = why, of = of, id = id})
	c:emit("refused", why, by)
end

-- What a player laid, moved as it lies: whether there was one that may be
-- (over: as their seat timed out)
local function confirm(c, by, over)
	local b, r = c.board, laid(c, by)
	if not r then
		return false
	end
	local ok, why = may_act(c, by, over)
	if not ok then
		return not over and refuse(c, by, why)
	end
	local to, p, again = r.spot, b:before(r)
	ok, why = may_land(c, by, p, to, spots_for(c, by, p))
	if ok then
		move(c, by, p, to, over)
		return true
	end
	again()
	b:unlay(r)
	return not over and refuse(c, by, why)
end

-- Whether a player may do something with a piece (an id, or a spot's name: its
-- top one) -> true, nil, it (b:piece's); or false, why
local function mine(c, by, what)
	local ok, why = may_act(c, by)
	local p = ok and c.board:piece(what)
	if ok and not p then
		return false, "There is no piece there"
	elseif ok then
		ok, why = theirs(c, by, p)
	end
	return ok, why, p
end

-- A piece picked: where it may go
local function pick(c, by, what)
	local b = c.board
	local ok, why, p = mine(c, by, what)
	if not ok then
		return refuse(c, by, why, nil, what)
	end
	local r, again = b:row(what), nil
	if r and r.was then
		p, again = b:before(r)
	end
	answer(c, by, {piece = p.id, spots = spots_for(c, by, p)})
	if again then
		again()
	end
end

-- [KIT_TABLE_UNDONE] Whether a player's last move is as they left it, and may be
-- taken back: true, or false and why (none: they were done with no move)
local function may_undo(c, by)
	local b, l = c.board, c.state.last[by]
	if not l or l.why then
		return not l, l and l.why
	end
	local r, o = b:row(l.id), b:info(l.from)
	if b.rules.off then
		return false, OFF
	elseif not r or r.spot ~= l.to or r.k ~= l.kind or not b:loose(l.id) or not o or
			o.lay == "one" and not o.supply and b:at(l.from) then
		return false, LOST
	elseif b.rules.may_move then
		local ok, why = b:ask("may_move", by, l.id, {does = "undo", from = l.to, to = l.from})
		return ok ~= false, type(why) == "string" and why ~= "" and why or LOST
	end
	return true
end

-- A player's wish to move again though they are done: asked of the kit/table
local function take_back(c, by, id)
	local s, ok, why = row_by(c.board, by), false, "It is too late to take it back"
	if not c.params.take_back then
		why = LOST
	elseif s and s.again then
		ok, why = may_undo(c, by)
	end
	if not ok then
		return refuse(c, by, why, nil, id)
	end
	c:send(c.id, "undone", nil, by)
end

-- The table let them (acts_again): their piece back where it was; with confirm it
-- lies where they put it, to be confirmed anew
local function put_back(c, by)
	local b, l = c.board, c.state.last[by]
	if not l or not may_undo(c, by) then
		return
	end
	local r, o = b:row(l.id), b:info(l.from)
	c.state.last[by] = nil
	b.d.by = by
	b.d.on_act("moved_back", b:world(l.from), {piece = l.id, kind = l.kind, from = l.to,
		to = l.from, x = o.x, y = o.y, seat = o.seat or 0})
	if c.params.confirm then
		b:put(r, l.from)
		b:lay(l.id, l.to, by)
	else
		r.was = l.from
		b:unlay(r)
	end
	if b:row(l.id) then
		pick(c, by, l.id)
	end
	c:after(0, "sole")
end

-- A player's wish: a piece to a spot
local function wish(c, by, what, to, of)
	of = tonumber(of)
	local b = c.board
	local ok, why, p = mine(c, by, what)
	local again
	if ok then
		local r = b:row(what)
		if r and r.was == to then
			b:unlay(r)
			c:after(0, "sole")
			return answer(c, by, {of = of})
		elseif r and r.was then
			-- (asked as if still where it came from)
			p, again = b:before(r)
		end
		ok, why = may_land(c, by, p, to, spots_for(c, by, p))
	end
	if not ok then
		if again then
			again()
		end
		return refuse(c, by, why, of)
	end
	answer(c, by, {of = of})
	local o = b:info(to)
	if c.params.confirm and not base_taken(c, o) and not o.supply then
		local other = laid(c, by)
		if other then
			b:unlay(other)
		end
		b:hide(b:seat(by))
		b:lay(p.id, to, by)
		return
	end
	move(c, by, p, to)
	c:after(0, "sole")
end

-- Whether a piece of theirs may be flipped, rotated or rolled (does)
local function may_do(c, by, p, does)
	local b = c.board
	if p.supply then
		return false, "Take it first"
	elseif (b.kinds[p.kind] or {}).does ~= does then
		return false, "It cannot be done"
	elseif b.rules.may_move then
		local ok, why = b:ask("may_move", by, p.id, {does = does, from = p.spot, to = p.spot})
		return ok ~= false, type(why) == "string" and why or "It cannot be done now"
	end
	return true
end

-- Asked soon, once the rules have heard of it: whether the turn's seat has no
-- move (they are told), and whether a player has one piece alone to move
local function ask_stuck(c)
	if c.board.rules.spots_for then
		c:after(c.board.rules.stuck and 0 or nil, "stuck")
		c:after(0, "sole")
	end
end

-- flip, rotate or roll, by a player: what its kind's `does` says
local function wish_does(c, by, does, what)
	local b = c.board
	local ok, why, p = mine(c, by, what)
	if ok then
		ok, why = may_do(c, by, p, does)
	end
	if not ok then
		return refuse(c, by, why)
	end
	b.d.by = by
	b:hide(b:seat(by))
	if does ~= "rotate" then
		last(c, by, {id = p.id, why = LOST})
	end
	b[does](b, p.id)
	if does == "roll" then
		ask_stuck(c)
	else
		c:after(0, "sole")
	end
end

-- [KIT_BOARD_OWN_CLOCK] A player's own time to confirm, from now: each tap or move
-- of theirs starts it anew
local function own_clock(c, by)
	local s = c.params.confirm and c.params.confirm_after or 0
	if s > 0 and (row_by(c.board, by) or not table_of(c.board)) then
		c:after(s, "own", {player = by})
		c.state.own_due[by] = {at = c.now + s, s = s}
	end
end

-- What may be moved: every piece's id, and the supplies' names
local function movable(b)
	local l = {}
	for _, r in ipairs(b:index()) do
		l[#l + 1] = r.id
	end
	for _, o in ipairs(b.order) do
		l[#l + 1] = o.supply and o.name or nil
	end
	return l
end

-- A random move for a seat, of those the rules offer, or with none a roll of
-- dice they may roll: whether there was one.
-- try: only whether, and else if the rules said so of every piece of theirs
local function random_move(c, by, over, try)
	local b, sure = c.board, true
	if b.rules.off or not b.rules.spots_for then
		if not try then
			c:log(b.rules.off and OFF or "no spots_for in the game's type here: nobody can move for " ..
					b:name(b:seat(by)))
		end
		return false, false
	end
	local l, dice = movable(b), {}
	for _, r in ipairs(b:index()) do
		dice[#dice + 1] = (b.kinds[r.k] or {}).does == "roll" and r.id or nil
	end
	for i = #l, 1, -1 do
		local j = math.random(i)
		l[i], l[j] = l[j], l[i]
		local p = b:piece(l[i])
		local to = {}
		if p and theirs(c, by, p) then
			to = spots_for(c, by, p)
			sure, to = sure and to ~= nil, to or {}
		end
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
	for _, id in ipairs(dice) do
		local p = b:piece(id)
		if theirs(c, by, p) and may_do(c, by, p, "roll") then
			if not try then
				b.d.by = by
				b:hide(b:seat(by))
				b:roll(id)
				ask_stuck(c)
			end
			return true
		end
	end
	return false, sure
end

-- The pieces as at the start, what is wrong in how it is set up said
local function start(c)
	c.board:start()
	c.state.lit, c.state.last = {}, {}
	for _, why in ipairs(c.board.wrong) do
		c:log("wrong: " .. why)
	end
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

-- A player who is to act and has, by the rules, one piece alone to move: it is
-- picked for them (`lit` with only), so that a tap where it goes is enough (none
-- while one they laid waits for their confirm)
local function sole(c)
	local b = c.board
	for _, s in ipairs(b.rules.spots_for and not b.rules.off and acting(c) or {}) do
		local one = nil
		for _, id in ipairs((is_bot(c, s.by) or laid(c, s.by)) and {} or movable(b)) do
			local p = b:piece(id)
			local l = {}
			if p and theirs(c, s.by, p) then
				l = spots_for(c, s.by, p)
			end
			if not l or l[1] and one then
				one = nil
				break
			end
			one = l[1] and {piece = p.id, spots = l, only = true} or one
		end
		if one or (c.state.lit[s.by] or {}).only then
			answer(c, s.by, one or {})
		end
	end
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
			flip = "Flips a piece: to the kind it flips to, or face down or up; by a player only one whose kind's `does` is flip. Value: its id or a spot's name.",
			rotate = "Rotates a piece a quarter (hexes: a sixth); by a player only one whose kind's `does` is rotate. Value: its id or a spot's name.",
			roll = "Rolls every die on a die's spot. Value: its id or the spot's name.",
			shuffle = "Shuffles a spot's pieces: which has which face, nobody knows. Value: the spot's name.",
			deal = "Deals from a spot's top: {from = a spot, to = a spot, or the name of one that each seat has (from too, each their own), n = how many}. No value: as the kit/spots' deal says.",
			confirm = "Confirms the piece its sender laid (confirm).",
			take_back = "Takes its sender's last move back and lets them act again (take_back); by a player who is done only.",
			acts_again = "From the kit/table beside it: a seat took its done back.",
			reset = "Every piece back as at the start.",
			began = "From the kit/table beside it: a game began.",
			round = "From the kit/table beside it.",
			all_done = "From the kit/table beside it.",
			back = "From the kit/table beside it: a seat's player came back, or a new one took it; they are told its hand.",
			turn = "From the kit/table beside it.",
			skipped = "From the kit/table beside it: that seat is done with no move, its player away; what it laid and had not confirmed goes back.",
			ended = "From the kit/table beside it: pieces not confirmed go back.",
			timeout = "From the kit/table beside it: what that seat laid is confirmed; with nothing laid a random move, of those the rules offer (none: a roll, if they may), or nothing (on_timeout).",
		},
		outputs = {
			moved = "A piece was moved. Value: where it is now (a place in the world; a game's type beside it gets more, by each output).",
			laid = "With confirm: a player laid a piece, or laid it again elsewhere, and has not confirmed it (moved comes then). Value: where it lies.",
			unlaid = "With confirm: a piece a player had laid is back, not confirmed: by them, as they laid another, or as their turn or time ran out; or it was taken. (reset and began end all that is laid without it.) Value: where it is back.",
			taken = "A piece was taken off the board. Value: where it was.",
			flipped = "A piece was flipped. Value: where it is.",
			rotated = "A piece was rotated. Value: where it is.",
			rolled = "Dice were rolled. Value: their faces (\"3 5\"; none of those not all may see).",
			shuffled = "A spot was shuffled. Value: its name.",
			dealt = "Pieces were dealt. Value: where from.",
			moved_back = "A player took their last move back (take_back): undo here what the rules did for it. Value: where the piece came from.",
			refused = "A player's move was refused, by them. Value: why, as they are told.",
			stuck = "The seat whose turn began has no move, nor a die it may roll; asked again after a roll by hand (only with a game's type that takes it). Value: their by.",
		},
		params = {
			grid = "Its cells: square, hex (rows across, a corner of each at the top), hex_flat (columns, a flat side of each at the top: a cell is \"x,y\", x its column from the left, y from the column's near end) or none (kit/spots alone).",
			columns = "Cells across, where setup is empty (hex_flat: columns).",
			rows = "Cells from the near side to the far one, where setup is empty (hex_flat: cells in a column).",
			cell = "A cell's width, in the world's cells (hex, hex_flat: between two flat sides, so from one's middle to the next one's).",
			squares = "One or two colours the cells are drawn in (\"#e8d0a8 #7a4a2a\"); empty: not drawn.",
			setup = "The pieces at the start, as chess's: the far row first, rows split by /, a kind's letter, a number for that many empty cells, _ for no cell there. Rows may be of any length, each in the middle: 3/4/5/4/3 is a hexagon of hexes. grid hex_flat: columns split by /, the left one first, each from its far end to its near one; 3/4/5/4/3 is a hexagon with 5 columns.",
			who = "Who moves pieces: everyone; owner (each seat its own side's, and those of a side nobody has a seat for); turn (the same, when it is their turn).",
			landing = "A piece moved onto another's cell: take (not one's own), stack or refuse.",
			taken_to = "The kit/spot where taken pieces go; empty: out of the game.",
			turn_ends = "With a kit/table: move (a move by hand ends the turn) or done (the game's type says so by the table's done).",
			dots = "Dots where a picked piece can go (and rings round what it can take, or a place it can go to). Off: none are drawn; it still goes there, and the cell under a drag is marked.",
			turn_to_me = "Each player sees the board from their own seat's side (each_seat: their own large and near, the others' small). Off: it is where it is for everyone. Players on chairs always see it as it is.",
			each_seat = "Every seat has a board of its own like this one: a cell is \"3,2 1\" (x, y, seat).",
			hide_moves = "With each_seat and everyone acting at once: a seat's moves are hidden from the others till all are done (all_done), and what they took from a supply. What goes onto a spot of nobody's is seen.",
			confirm = "A piece moved by hand lies there until its player taps it to confirm: only then the move is made.",
			confirm_after = "With confirm: seconds from a player's own last tap or move till what they laid is confirmed for them; each one starts it anew. What is left is shown to them alone, by the ring of the tick at the piece as it empties. 0: they confirm it, or the kit/table's time_limit does.",
			confirm_beside = "With confirm: a tap beside the board confirms what its player laid, as one on the piece does. What is round the board is tinted while it would.",
			on_timeout = "What this board does at the kit/table's timeout (its time_limit) for a player with nothing laid: random (a random move) or laid (none is made for them). Whether a player who is away is timed out, skipped or waited for is the kit/table's away.",
			take_back = "With a kit/table where all act at once (mode all, or free by act): a player who is done may change their mind while others are not yet done. A tap on the piece they moved last (it has a small arrow on it) puts it back where it was; with confirm it can then be moved on or confirmed anew. Not a move that took a piece or showed a new face; the rules may refuse it (may_move, does \"undo\").",
		},
	},
	params = {
		grid = {cat = "main", type = "string", default = "square", choices = {"square", "hex", "hex_flat", "none"}},
		columns = {cat = "main", type = "number", default = 8, min = 1, max = 32},
		rows = {cat = "main", type = "number", default = 8, min = 1, max = 32},
		cell = {type = "number", default = 1, min = 0.05, max = 16},
		setup = {cat = "main", type = "string", default = ""},
		who = {type = "string", default = "everyone", choices = {"everyone", "owner", "turn"}},
		landing = {type = "string", default = "take", choices = {"take", "stack", "refuse"}},
		taken_to = {type = "string", default = ""},
		turn_ends = {type = "string", default = "move", choices = {"move", "done"}},
		confirm = {type = "bool", default = false},
		confirm_after = {type = "number", default = 0, min = 0, max = 3600},
		confirm_beside = {type = "bool", default = false},
		on_timeout = {type = "string", default = "random", choices = {"random", "laid"}},
		take_back = {type = "bool", default = false},
		each_seat = {type = "bool", default = false},
		hide_moves = {type = "bool", default = false},
		squares = {cat = "main", type = "string", default = "#e8d0a8 #7a4a2a"},
		dots = {cat = "look", type = "bool", default = true},
		turn_to_me = {cat = "look", type = "bool", default = true},
	},
	client_params = {"grid", "columns", "rows", "cell", "setup", "landing", "each_seat", "squares",
		"turn_to_me", "confirm", "confirm_beside", "dots"},
	state = {
		pieces = {default = "", shared = true},
		stock = {default = {}, shared = true},
		-- (the rules' b:mark on a spot, {[spot] = mark}; b:label, {["<seat>"] = text})
		marks = {default = {}, shared = true},
		labels = {default = {}, shared = true},
		-- (hide_moves: every row as it is, and what those whose moves it hides see
		-- in place of `pieces` and `stock`)
		hidden = {default = {}, secret = true},
		view = {default = {}, per_player = true, secret = true},
		-- (the faces not everyone may see: all of them, and each player's)
		faces = {default = {}, secret = true},
		mine = {default = {}, per_player = true, secret = true},
		-- (a player's picked piece: {n, piece, spots (nil: any), only}; else what
		-- became of a wish of theirs: {n, of = its report's n, why = refused})
		-- (secret: where a card may go tells which it is)
		lit = {default = {}, per_player = true, secret = true},
		-- (confirm: what each player laid, client_lua/board.lua's head)
		laid = {default = {}}, -- {[by] = its id}
		own_laid = {default = {}, per_player = true, secret = true},
		-- (confirm_after: when each player's own time is up, by c.now, and how long it is)
		own_due = {default = {}, per_player = true, secret = true},
		-- (take_back: each player's own last move, last() above)
		last = {default = {}, per_player = true, secret = true},
		n = {default = 0},
	},
	inputs = {move = "any", take = "any", flip = "any", rotate = "any", roll = "any",
		shuffle = "string", deal = "any", confirm = "none", reset = "none", began = "any",
		round = "number", turn = "string", timeout = "string", skipped = "string", ended = "string",
		back = "string", all_done = "number", take_back = "none", acts_again = "string"},
	outputs = {moved = "position", moved_back = "position", laid = "position", unlaid = "position",
		taken = "position", flipped = "position",
		rotated = "position", rolled = "string", dealt = "position", shuffled = "string",
		refused = "string", stuck = "string"},
	on_start = start,
	-- ([KIT_BOARD_START] another board, or other pieces: set up anew)
	on_params = function(c, was)
		local cells = c.params.grid ~= "none"
		if was.setup ~= nil or was.grid ~= nil or
				cells and (was.columns ~= nil or was.rows ~= nil) then
			start(c)
			ask_stuck(c)
		end
	end,
	on_input = function(c, input, v, by)
		local b, hand = c.board, by ~= "app" and by ~= nil
		b.d.by = by
		if hand or input == "back" or input == "acts_again" then
			own_clock(c, hand and by or v)
		end
		if input == "reset" or input == "began" then
			start(c)
		elseif input == "back" then
			b.dirty = true
			-- (a newcomer in the seat of one gone: what that one laid is back)
			b:index()
			for who, l in pairs(b.lays) do
				local r = not row_by(b, who) and b:row(l.piece)
				-- (who everyone: a watcher's too, but on a seat's own spots)
				if r and r.was and (c.params.who ~= "everyone" or (b:info(r.was) or {seat = 0}).seat > 0) then
					b:unlay(r)
				end
			end
			ask_stuck(c)
		elseif input == "all_done" then
			b:index()
			b.hid, b.dirty, c.state.last = nil, true, {}
		elseif input == "take_back" then
			if hand then
				take_back(c, by)
			end
		elseif input == "acts_again" then
			put_back(c, v)
		elseif input == "turn" or input == "round" or input == "ended" then
			b:index()
			if input == "ended" and b.hid then
				b.hid, b.dirty = nil, true
			end
			-- (what one laid whose turn it is no more: back)
			for who in pairs(b.lays) do
				local r = laid(c, who)
				if r and not may_act(c, who) then
					b:unlay(r)
				end
			end
			local bot = nil
			for _, s in ipairs(acting(c)) do
				bot = bot or is_bot(c, s.by) and BOT or nil
			end
			c:after(bot, "bot")
			ask_stuck(c)
		elseif input == "timeout" then
			if row_by(b, v) and not confirm(c, v, true) and c.params.on_timeout == "random" then
				random_move(c, v, true)
			end
		elseif input == "skipped" then
			local r = laid(c, v)
			if r then
				b:unlay(r)
			end
		elseif input == "confirm" then
			confirm(c, by)
		elseif input == "shuffle" or input == "deal" then
			local ok, why = true, nil
			if hand then
				ok, why = may_act(c, by)
				if ok and (b.rules.spots_for or b.rules.may_move) then
					ok, why = false, "The game does that itself"
				end
			end
			if not ok then
				return refuse(c, by, why)
			end
			if hand then
				last(c, by, {why = LOST})
			end
			if input == "shuffle" then
				b:shuffle(v)
			elseif type(v) == "table" then
				b:deal(v.from, v.to, v.n)
			else
				b:deal()
			end
		elseif input == "move" then
			v = type(v) == "table" and v or {}
			if hand then
				wish(c, by, v.piece, v.to)
			else
				b:move(v.piece, v.to)
			end
		elseif input == "take" then
			local ok, why, p = true, nil, nil
			if hand then
				ok, why, p = mine(c, by, v)
				if ok and (p.supply or b.rules.spots_for or b.rules.may_move) then
					ok, why = false, "It cannot be taken"
				end
			end
			if not ok then
				return refuse(c, by, why)
			end
			if hand then
				last(c, by, {why = LOST})
			end
			b:take(v, by)
		elseif hand then
			wish_does(c, by, input, v)
		else
			b[input](b, v)
		end
	end,
	-- {pick = a piece} its spots lit (the one moved last: take_back); {piece, to}; {does, piece}; {confirm = true};
	-- {failed = true}: Kit's, the rules erred in the report before
	on_report = function(c, by, v)
		if type(v) ~= "table" then
			return
		end
		local b = c.board
		own_clock(c, by)
		if v.pick ~= nil then
			-- (the one they moved last, and are done: to have it back)
			local l, s = c.state.last[by], row_by(b, by)
			if l and l.id == v.pick and s and s.again then
				return take_back(c, by, v.pick)
			end
			pick(c, by, v.pick)
		elseif v.failed then
			refuse(c, by, b.rules.off and OFF or "The game's rules failed")
		elseif v.confirm then
			confirm(c, by)
		elseif v.to ~= nil then
			wish(c, by, v.piece, v.to, v.n)
		elseif v.does == "flip" or v.does == "rotate" or v.does == "roll" then
			wish_does(c, by, v.does, v.piece)
		end
	end,
	on_timer = function(c, name, player)
		local any = false
		if name == "sole" then
			return sole(c)
		elseif name == "own" then
			-- (one away: as they are back)
			local s = row_by(c.board, player)
			if laid(c, player) and not (s and s.state == "away") then
				confirm(c, player)
			end
			return
		end
		for _, s in ipairs(acting(c)) do
			if name == "stuck" then
				local any, sure = random_move(c, s.by, true, true)
				if not any and sure then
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
