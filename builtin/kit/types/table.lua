-- [KIT_TABLE] Seats and turns for a board or card game, its rules left to
-- the game's own type. start seats the players here (bots with `bots`), up
-- to max_seats and one a child entity where it has children (its seats in
-- id order, placed round it); the rest and latecomers watch until the next
-- start. Rounds: in mode all everyone acts in each, in order one seat after
-- another (turn). The game's type sends done with the player's by (c:send
-- to the table's entity, or a link); time_limit s after the round's or
-- turn's start (all mode with time_from first: after the first done)
-- timeout comes for each seat not done, and counts as done: the game makes
-- their move. A seat whose player is away (on_away; back by by on_join, an
-- account keeps theirs) is timed out once nobody here is left to act, so a
-- round never waits for it; with every seat away the game waits. settle s
-- after the last done the next turn or round begins, and after `rounds`
-- rounds (0: until stop) it ends. Each output also goes to the other
-- components of its own entity as the input of that name: a game's type
-- beside it needs no links, and its client part reads the roster (seats,
-- phase, round, turn) in e.state. follow: frame outputs for kit/controls'
-- frame input, each seated player's camera on their seat (own) or
-- everyone's on the acting seat at each turn (turn; all mode as own);
-- watchers keep the controls' own frame, everyone back to it at the end
local function seat_of(c, by)
	for _, s in ipairs(c.state.seats) do
		if s.seat > 0 and s.by == by then
			return s
		end
	end
end

local function playing(c)
	return c.state.phase == "play"
end

-- Who acts now: every seat (all), the turn's (order)
local function acting(c, s)
	local st = c.state
	return playing(c) and s.seat > 0 and (c.params.mode == "all" or
			s.seat == st.at)
end

local function eligible(c, p, except)
	return p.here and not p.away and p.by ~= except and
			(not p.bot or c.params.bots)
end

-- The shared roster: the seats in order, each state acting, waiting (order
-- mode, not their turn), done, away; then the players watching
local function roster(c, except)
	local l, seated = {}, {}
	for _, s in ipairs(c.state.seats) do
		if s.seat > 0 then
			s.state = s.away and "away" or (s.done or not playing(c)) and
					"done" or acting(c, s) and "acting" or "waiting"
			l[#l + 1] = s
			seated[s.by] = true
		end
	end
	for _, p in ipairs(c.players or {}) do
		if eligible(c, p, except) and not seated[p.by] then
			l[#l + 1] = {by = p.by, name = p.name, seat = 0, entity = 0,
				state = "watching"}
		end
	end
	c.state.seats = l
end

-- An output, also to its own entity's other components
local function out(c, name, value, by)
	c:emit(name, value, by or "app")
	c:send(c.id, name, value, by or "app")
end

-- A camera on a seat (0: the controls' own frame); by nil: everyone's
local function frame(c, id, by)
	if c.params.follow ~= "none" and #(c.children or {}) > 0 and
			(not by or by:match("^player:")) then
		c:emit("frame", id, by or "app")
	end
end

local function timeout(c, s)
	s.done = true
	c:log("timeout", s.name)
	out(c, "timeout", s.by, s.by)
end

local function limit(c)
	if c.params.time_limit > 0 then
		c:after(c.params.time_limit, "limit")
	end
end

local function anyone(c)
	for _, s in ipairs(c.state.seats) do
		if s.seat > 0 and not s.away then
			return true
		end
	end
	return false
end

-- After each change: the away ones timed out once nobody here is left to
-- act (with every seat away it waits); all done, the next turn or round
-- after settle
local function check(c)
	local st = c.state
	if not playing(c) or st.settling or not anyone(c) then
		return roster(c)
	end
	local open, here = {}, false
	for _, s in ipairs(st.seats) do
		if acting(c, s) and not s.done then
			open[#open + 1] = s
			here = here or not s.away
		end
	end
	if not here then
		for _, s in ipairs(open) do
			timeout(c, s)
		end
		st.settling = true
		c:after(nil, "limit")
		local last = c.params.mode == "all" or st.at >= st.count
		if last then
			out(c, "all_done", st.round)
		end
		c:after(c.params.settle, last and "round" or "turn")
	end
	roster(c)
end

local function finish(c, why)
	local st = c.state
	c:after(nil, "limit")
	c:after(nil, "round")
	c:after(nil, "turn")
	st.phase, st.turn, st.settling = why == "over" and "over" or "idle", "",
			false
	roster(c)
	c:log("ended", why)
	out(c, "ended", why)
	frame(c, 0)
end

local function turn(c)
	local st = c.state
	st.settling, st.at = false, st.at + 1
	local s = st.seats[st.at]
	st.turn = s.by
	c:log("turn", st.round, s.name)
	out(c, "turn", s.by, s.by)
	if c.params.follow == "turn" then
		frame(c, s.entity)
	end
	limit(c)
	check(c)
end

local function round(c)
	local st = c.state
	if c.params.rounds > 0 and st.round >= c.params.rounds then
		return finish(c, "over")
	end
	st.round, st.first, st.settling, st.at = st.round + 1, false, false, 0
	for _, s in ipairs(st.seats) do
		s.done = false
	end
	c:log("round", st.round)
	out(c, "round", st.round)
	if c.params.mode == "order" then
		return turn(c)
	end
	if c.params.time_from == "start" then
		limit(c)
	end
	check(c)
end

local function start(c)
	local st = c.state
	if playing(c) and anyone(c) then
		return c:log("start: a game is on")
	end
	local kids = c.children or {}
	local max = #kids > 0 and math.min(#kids, c.params.max_seats) or
			c.params.max_seats
	local l, began = {}, {}
	for _, p in ipairs(c.players or {}) do
		if #l < max and eligible(c, p) then
			l[#l + 1] = {by = p.by, name = p.name, seat = #l + 1,
				entity = kids[#l + 1] or 0, done = false, away = false}
			began[#l] = {by = p.by, name = p.name, seat = #l,
				entity = l[#l].entity}
		end
	end
	if #l < c.params.min_seats then
		return c:log("start: " .. #l .. " here, " .. c.params.min_seats ..
				" needed")
	end
	st.seats, st.phase, st.round, st.turn, st.count = l, "play", 0, "", #l
	roster(c)
	local names = {}
	for _, s in ipairs(l) do
		names[#names + 1] = s.name
	end
	c:log("began", table.concat(names, ", "))
	out(c, "began", began)
	frame(c, 0)
	if c.params.follow == "own" or c.params.mode == "all" then
		for _, s in ipairs(l) do
			frame(c, s.entity, s.by)
		end
	end
	round(c)
end

return {
	version = 1,
	reads_players = true,
	reads_children = true,
	about = {
		group = "Game",
		keywords = "board card turns seats players rounds",
		what = "Seats and turns for a board or card game: who plays, whose turn, time limits, away and back. The game's own type beside it keeps the rules.",
		inputs = {
			start = "Seats the players here and begins round 1, unless a game is on (one whose seats are all away is replaced).",
			stop = "Ends the game: ended \"stopped\".",
			done = "The sender finished their move this round or turn (sent by the game's type with the player's by).",
		},
		outputs = {
			began = "A game began. Value: its seats in order, {{by, name, seat, entity}...}.",
			round = "A round began. Value: its number, from 1.",
			turn = "Order mode: a seat's turn began, by its player. Value: their by.",
			all_done = "Every seat is done this round. Value: the round.",
			timeout = "A seat was not done in time or is away: make their move. By them. Value: their by.",
			ended = "The game ended. Value: \"over\" (its rounds ran out) or \"stopped\".",
			left = "A seated player went away. Value: their by.",
			back = "A seated player came back to their seat. Value: their by.",
			frame = "For kit/controls' frame: a seat's entity id for a player's camera (by them) or everyone's; 0 the controls' own frame.",
		},
		params = {
			mode = "all: everyone acts in each round; order: one seat after another, a turn each.",
			min_seats = "Players a game needs to start.",
			max_seats = "Seats at most (and one a child entity where it has any); the rest watch.",
			bots = "Bots take seats too.",
			rounds = "Rounds in a game (0: until stop).",
			settle = "Seconds after the last done before the next turn or round.",
			time_limit = "Seconds a seat has to be done, then timeout (0: no limit).",
			time_from = "All mode: the limit counts from the round's start or from the first done.",
			follow = "own: each seated player's camera frames their seat; turn: everyone's the acting seat (order mode); none.",
		},
	},
	params = {
		mode = {type = "string", default = "all", choices = {"all", "order"}},
		min_seats = {type = "number", default = 1, min = 1, max = 64},
		max_seats = {type = "number", default = 8, min = 1, max = 64},
		bots = {type = "bool", default = false},
		rounds = {type = "number", default = 0, min = 0, max = 10000},
		settle = {type = "number", default = 1, min = 0, max = 60},
		time_limit = {type = "number", default = 0, min = 0, max = 86400},
		time_from = {type = "string", default = "first",
			choices = {"first", "start"}},
		follow = {type = "string", default = "own",
			choices = {"own", "turn", "none"}},
	},
	state = {
		phase = {default = "idle", shared = true},
		round = {default = 0, shared = true},
		turn = {default = "", shared = true},
		seats = {default = {}, shared = true},
		at = {default = 0},
		count = {default = 0},
		first = {default = false},
		settling = {default = false},
	},
	inputs = {start = "none", stop = "none", done = "none"},
	outputs = {began = "any", round = "number", turn = "string",
		all_done = "number", timeout = "string", ended = "string",
		left = "string", back = "string", frame = "entity"},
	on_start = function(c)
		roster(c)
	end,
	on_join = function(c, by)
		local s = seat_of(c, by)
		if s and s.away then
			s.away = false
			c:log("back", s.name, "seat", s.seat)
			if playing(c) then
				out(c, "back", by, by)
				if c.params.follow ~= "turn" or c.params.mode == "all" then
					frame(c, s.entity, by)
				end
			end
		end
		roster(c)
		check(c)
	end,
	on_away = function(c, by)
		local s = seat_of(c, by)
		if s and not s.away then
			s.away = true
			c:log("away", s.name, "seat", s.seat)
			if playing(c) then
				out(c, "left", by, by)
			end
		end
		roster(c, by)
		check(c)
	end,
	on_input = function(c, input, value, by)
		local st = c.state
		if input == "start" then
			start(c)
		elseif input == "stop" and playing(c) then
			finish(c, "stopped")
		elseif input == "done" then
			local s = seat_of(c, by)
			if not s or not acting(c, s) or s.done or st.settling then
				return c:log("done by", c:name(by), "out of turn")
			end
			if c.params.mode == "all" and c.params.time_from == "first" and
					not st.first then
				limit(c)
			end
			s.done, st.first = true, true
			c:log("done", s.name)
			check(c)
		end
	end,
	on_timer = function(c, name)
		local st = c.state
		if not playing(c) then
			return
		end
		if name == "limit" and not st.settling and anyone(c) then
			for _, s in ipairs(st.seats) do
				if acting(c, s) and not s.done then
					timeout(c, s)
				end
			end
			check(c)
		elseif name == "round" then
			round(c)
		elseif name == "turn" then
			turn(c)
		end
	end,
}
