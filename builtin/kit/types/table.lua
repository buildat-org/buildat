-- [KIT_TABLE] Seats and turns for a board or card game, its rules left to
-- the game's own type. start seats the players here (bots with `bots`) in
-- `order` (join: as they came, random, name), up to max_seats and one a
-- child entity where it has children (with seat_type only those with a
-- component of that type: a deck or the dice under it are no seats; in id
-- order); the rest and latecomers watch until the next start, but by `late`
-- ([KIT_BOARD_START]: a friend invited into a game with a bot takes its seat).
-- [KIT_TABLE_READY] ready: between games the players say who of them plays the
-- next one, by a list and buttons of Kit's (own) or the game's own.
-- [KIT_TABLE_START_WHO] start with a list of bys: those of them alone.
-- says: whose turn it is, in words. new_game: its button. Rounds: in
-- mode all everyone acts in each, in order one seat after another (turn;
-- next: the given seat's turn after this one, a trick's winner leading, a
-- skip, play reversed; a round is a turn a seat). The game's type sends
-- done with the player's by (c:send to the table's entity, or a link).
-- [KIT_TABLE_FREE] Mode free: who may act is each seat's own matter. Own
-- pace (its default): every seat plays its own rounds, turn as each of
-- theirs begins, settle s after their last done, with its own limit; nobody
-- waits for another, all_done as the slowest is done with a round, over once
-- every seat has finished `rounds` (an away seat is let be until then: its
-- limit, or the rest played as below once everyone here is finished). Or the
-- rules pick who acts, by act (an auction, a trade, an answer to a move):
-- the picked seats act once, each till done or timeout, then all_done, and
-- nothing begins until the next act; a game that picks sends its first as it
-- gets began, before any own round begins;
-- time_limit s after the round's or turn's start (all mode with time_from
-- first: after the first done) timeout comes for each seat not done, and
-- counts as done: the game makes their move. A seat whose player is away
-- (on_away; back by by on_join, an account keeps theirs) or gone (a guest
-- who left, a removed bot: no longer in c.players) is timed out once
-- nobody here is left to act, so a round never waits for it; with every
-- seat away the game waits. [KIT_BOARD_START] So it does while every person
-- with a seat is away, bots or not: its clock stands, no turn or round begins,
-- and goes on as one of them is back. timeout and turn are by the seat's player
-- while they are here, else by "app": act on the value. settle s after the
-- last done the next turn or round begins, and after `rounds` rounds (0:
-- until stop; stop "over" ends it as over) it ends. [KIT_TABLE_UNDONE] undone:
-- a done taken back while others are still to be done (mode all, act's picks;
-- the roster's `again` says who may), the limit running on. [KIT_TABLE_AWAY] away:
-- what comes for an away seat instead of that timeout: skip, skipped (done, no
-- move), or wait, nothing: the game stands until they are back (roster awaited,
-- says whom it waits for), their own time to act too, and only one gone is
-- skipped. Each output also goes
-- to the game's own types on its entity (not Kit's) as the input of that
-- name: a game's type beside it needs no links, and its client part reads
-- the roster (seats, phase, round, turn) in e.state. Outputs are by "app"
-- or a player: link them by id (a name link is dropped by "app"). follow:
-- frame outputs for kit/controls' frame input, each seated player's camera
-- on their seat (own) or everyone's on the acting seat at each turn (turn;
-- all mode as own); watchers keep the controls' own frame, everyone back to
-- it at the end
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

-- A game's mode is the one it began in: a new one from the next start
local function mode_of(c)
	return playing(c) and c.state.mode ~= "" and c.state.mode or c.params.mode
end

-- Who acts now: every seat (all), the turn's (order), those whose own round
-- is on or that act picked (free: s.act)
local function acting(c, s)
	local st, mode = c.state, mode_of(c)
	return playing(c) and s.seat > 0 and (mode == "all" or
			mode == "free" and s.act or mode == "order" and s.seat == st.at)
end

-- The children that are seats, in id order, and each by its id. [KIT_TABLE_IN_WORLD]
-- who chairs: its kit/seats, a seat the one its player sat on
local function kids(c)
	local l, at, ty = {}, {}, c.params.seat_type
	-- ([KIT_PIECES] with a kit/board beside it: kinds of pieces and spots are none)
	if ty == "" and (c.params.who == "chairs" or c:params_of("kit/board")) then
		ty = "kit/seat"
	end
	for _, k in ipairs(c.children or {}) do
		if ty == "" or k.types[ty] then
			l[#l + 1], at[k.id] = k.id, true
		end
	end
	return l, at
end

local function eligible(c, p)
	if c.params.who == "chairs" and not p.camera then
		return p.here and not p.away and select(2, kids(c))[p.seat or 0] ~= nil
	end
	return p.here and not p.away and (not p.bot or c.params.bots)
end

-- by while c.players has them (Kit reaches them), else "app"
local function by_of(c, by)
	for _, p in ipairs(c.players or {}) do
		if p.by == by then
			return by
		end
	end
	return "app"
end

-- Whether a seated player sits at the table (who chairs)
local function sits(c, by)
	for _, p in ipairs(c.params.who == "chairs" and c.players or {}) do
		if p.by == by then
			return eligible(c, p)
		end
	end
	return true
end

local LATE = 0.05

-- [KIT_TABLE_AWAY] A seat's time to act stands while the game waits for its player
-- (rest: what was left), and goes on by its own due as they are back. All and order
-- mode have one time for all else: limit_at, false before it began, 0 once it is up
local function stands(c, s, gone)
	local st, on = c.state, acting(c, s) and not s.done
	local now = st.held or c.now
	if on and s.away and not gone and c.params.away == "wait" then
		local due = s.due or st.limit_at
		if not s.awaited then
			s.rest = due and math.max(0, due - now)
		end
		s.awaited, s.due = true, nil
	elseif s.awaited then
		local rest = s.rest or st.limit_at and c.params.time_limit
		s.awaited, s.rest, s.due = nil, nil, on and rest and now + rest or nil
	end
end

-- A seat's turn or round begins
local function fresh(s)
	s.done, s.due, s.had, s.awaited, s.rest = false, nil, nil, nil, nil
end

-- Whether nobody is there to play for: every person with a seat away, or of
-- bots alone every one gone
local function deserted(c)
	local person, bot = false, false
	for _, s in ipairs(c.state.seats) do
		if s.seat > 0 then
			if s.by:match("^player:") then
				if not s.away then
					return false
				end
				person = true
			end
			bot = bot or not s.away
		end
	end
	return person or not bot
end

-- An output, also to the game's own types on its entity
local function out(c, name, value, by)
	c:emit(name, value, by or "app")
	c:send(c.id, name, value, by or "app", {kit = false})
end

-- [KIT_TABLE_READY] Whether the ready list is open: between games (and while
-- one waits with all its people away, which a start replaces)
local function lobby(c)
	return c.params.ready and c.params.who ~= "chairs" and (not playing(c) or deserted(c))
end

-- Who is ready, those not here any more left out ({[by] = true}, the names);
-- told as it changes. Bots with a seat to take always are
local function readies(c)
	local was, l, on, names, n = {}, {}, {}, {}, 0
	for _, by in ipairs(c.state.ready) do
		was[by] = true
	end
	for _, p in ipairs(lobby(c) and c.players or {}) do
		if eligible(c, p) then
			n = n + 1
			if p.bot or was[p.by] then
				l[#l + 1], on[p.by], names[#names + 1] = p.by, true, p.label
			end
		end
	end
	if table.concat(l, " ") ~= table.concat(c.state.ready, " ") then
		c.state.ready = l
		out(c, "ready_list", l)
	end
	return on, names, n
end

-- What a player's own list has (Kit's look of it all): its title and rows,
-- {{label, "", what it does}...}
local function ready_rows(c, s, names, n)
	local min = c.params.min_seats
	if lobby(c) then
		local title = "Ready (" .. #names .. " of " .. n .. ")" .. (names[1] and ": " or "") ..
				table.concat(names, ", ", 1, math.min(#names, 8)) ..
				(#names > 8 and " and " .. #names - 8 .. " more" or "") ..
				(#names < min and min > 1 and ". A game needs " .. min or "")
		return title, {{s.ready and "Not ready" or "Ready", "", s.ready and "unready" or "ready"},
			s.ready and #names >= min and {"Start", "", "start"} or nil}
	elseif s.seat == 0 then
		return playing(c) and "You are watching this game" or "", {}
	end
	return "", {c.params.new_game and {c.state.sure == s.by and "End this game?" or "New game", "",
		"new_game"} or nil}
end

-- The shared roster: the seats in order, each state acting, waiting (order
-- mode, not their turn; free: not picked), done (again: it may be undone), away or
-- gone (away for good); then the players watching
local function roster(c)
	local l, seated = {}, {}
	for _, s in ipairs(c.state.seats) do
		if s.seat > 0 then
			local gone = by_of(c, s.by) == "app"
			s.away = s.away or gone or not sits(c, s.by)
			stands(c, s, gone)
			s.state = gone and "gone" or s.away and "away" or
					(s.done or not playing(c)) and "done" or acting(c, s) and
					"acting" or "waiting"
			-- (done while others are not: it may be taken back)
			local up = s.had or c.state.limit_at
			s.again = s.done and not s.away and acting(c, s) and not c.state.settling and
					(mode_of(c) == "all" or c.state.picked) and not (up and up <= c.now) or nil
			l[#l + 1] = s
			seated[s.by] = true
		end
	end
	for _, p in ipairs(c.players or {}) do
		if eligible(c, p) and not seated[p.by] then
			l[#l + 1] = {by = p.by, name = p.label, seat = 0, entity = 0,
				state = "watching"}
		end
	end
	c.state.seats = l
	local ready, names, n = readies(c)
	-- (the New game button: up for who is seated, and here)
	local own = {}
	for _, s in ipairs(l) do
		s.ready = ready[s.by]
		-- (ready_buttons off: the New game button alone)
		if c.params.ready and (c.params.ready_buttons or s.seat > 0 and not lobby(c)) and
				not s.away and s.by:match("^player:") then
			local title, rows = ready_rows(c, s, names, n)
			own[s.by] = {shown = title ~= "" or #rows > 0, value = {title = title, rows = rows}}
		end
	end
	for _, s in ipairs(c.params.new_game and not c.params.ready and l or {}) do
		if s.seat > 0 and not s.away and s.by:match("^player:") then
			own[s.by] = {shown = true, value = c.state.sure == s.by and
					"End this game?" or "New game"}
		end
	end
	c.state.own = own
end

-- The seats (here: only those not away)
local function seated(c, here)
	local n = 0
	for _, s in ipairs(c.state.seats) do
		if s.seat > 0 and not (here and s.away) then
			n = n + 1
		end
	end
	return n
end

-- A camera on a seat (0: the controls' own frame); by nil: everyone's (who
-- chairs: everyone's at the table)
local function frame(c, id, by)
	local s1 = c.state.seats[1]
	-- ([KIT_PIECES] a kit/board with no entity a seat, or chairs: itself, whole)
	local chairs = c.params.who == "chairs"
	local board = c:params_of("kit/board") and (chairs or not s1 or s1.entity <= 0)
	id = board and not (chairs and id == 0) and c.id or id
	if c.params.follow == "none" or not board and (not s1 or s1.entity <= 0) or
			by and not by:match("^player:") then
		return
	elseif by or c.params.who ~= "chairs" then
		return c:emit("frame", id, by or "app")
	end
	for _, p in ipairs(c.players or {}) do
		if eligible(c, p) then
			c:emit("frame", id, p.by)
		end
	end
end

local function timeout(c, s)
	s.done, s.had = true, 0 -- (not to be taken back)
	local by, how = by_of(c, s.by), "timeout"
	if s.away and (c.params.away == "skip" or c.params.away == "wait" and by == "app") then
		how = "skipped"
	end
	c:log(how, s.name)
	out(c, how, s.by, by)
end

local function limit(c)
	if c.params.time_limit > 0 and not c.state.held then
		c.state.limit_at = c.now + c.params.time_limit
		c:after(c.params.time_limit, "limit")
	end
end

local function says(c, text)
	if text ~= c.state.said then
		c.state.said = text
		c:emit("says", text, "app")
	end
end

-- Whom the game stands for ({}: nobody, whose turn it is again), of the seats that
-- act; the others of them, with nobody here left to act, are done by the game
local function pass(c, open)
	local st, l = c.state, {}
	for _, s in ipairs(open) do
		if s.awaited then
			l[#l + 1] = s.name
		else
			timeout(c, s)
		end
	end
	if #l > 0 then
		st.waits = true
		says(c, "Waiting for " .. table.concat(l, ", ", 1, math.min(#l, 3)) ..
				(#l > 3 and " and " .. #l - 3 .. " more" or ""))
	elseif st.waits then -- (its own words alone: the game's may be there by now)
		st.waits = false
		says(c, mode_of(c) == "order" and st.at > 0 and st.seats[st.at].name .. "'s turn" or "")
	end
	return #l > 0
end

-- ---- Free mode. A seat's own: round (its rounds or picks so far), act (its
-- round or pick is on), over (its rounds all played) and due (c.now at which
-- its limit is up, or done, its next round begins; had: a pick's, before it was
-- done); one timer for them all, the earliest's
local function shift(c, d)
	for _, s in ipairs(c.state.seats) do
		s.due, s.had = s.due and s.due + d, s.had and s.had + d
	end
end

-- A server started again goes on with the round but its c.now is near 0 again:
-- the dues moved with it. fired: by the timer, which kept its time left, so the
-- earliest is due now
local function clock(c, fired)
	local st, d = c.state, c.now - c.state.clock
	st.clock = c.now
	if d >= 0 then
		return
	end
	local t = nil
	for _, s in ipairs(fired and st.seats or {}) do
		t = s.due and math.min(t or s.due, s.due) or t
	end
	shift(c, t and c.now - t or d)
	st.held = st.held and st.held + d
	st.limit_at = st.limit_at and st.limit_at > 0 and st.limit_at + d or st.limit_at
end

local function arm(c)
	if c.state.held then
		return
	end
	local t = nil
	for _, s in ipairs(c.state.seats) do
		-- (all, order: of who is done the time taken up again with undone)
		t = s.due and (mode_of(c) == "free" or not s.done) and math.min(t or s.due, s.due) or t
	end
	c:after(t and math.max(0, t - c.now), "seat")
end

local function seat_acts(c, s, limit)
	fresh(s)
	s.round, s.act = s.round + 1, true
	s.due = limit > 0 and c.now + limit or nil
	c:log("turn", s.round, s.name)
end

-- (own pace: its next round after settle)
local function seat_done(c, s)
	s.done, s.had = true, s.had or s.due
	s.due = not c.state.picked and c.now + c.params.settle or nil
end

-- As check() below: the away ones timed out once nobody here is left to act
-- (own pace: nobody here has a round left); all_done
local function check_free(c)
	local st = c.state
	if not deserted(c) then
		local open, here = {}, false
		for _, s in ipairs(st.seats) do
			local on = s.seat > 0 and s.act and not s.done
			if on then
				open[#open + 1] = s
			end
			here = here or s.seat > 0 and not s.away and
					(on or not st.picked and not s.over)
		end
		pass(c, here and {} or open)
		for _, s in ipairs(here and {} or open) do
			if s.done then
				seat_done(c, s)
			end
		end
	end
	-- (picked: once, the picks over; own pace: a round every seat has done)
	local low, at, on, any = nil, nil, false, false
	for _, s in ipairs(st.seats) do
		if s.seat > 0 then
			local n = s.done and s.round or s.round - 1
			low, at = math.min(low or n, n), math.min(at or s.round, s.round)
			any, on = any or s.act, on or s.act and not s.done
		end
	end
	if st.picked and any and not on then
		for _, s in ipairs(st.seats) do
			s.act = false
		end
		st.round = st.round + 1
		out(c, "all_done", st.round)
	elseif not st.picked then
		st.round = at or 0
		if low and low > st.taken then
			st.taken = low
			out(c, "all_done", low)
		end
	end
	arm(c)
	roster(c)
end

-- act: a seat's by, a list of them, "all" or nothing (nobody), or {who = one
-- of these ("all"), except = a by, limit = seconds (time_limit)}
local function act(c, value)
	local st = c.state
	if not playing(c) or mode_of(c) ~= "free" then
		return c:log("act: no free mode's game is on")
	end
	local who, except, limit = value, nil, c.params.time_limit
	if type(value) == "table" and (value.who ~= nil or value.except ~= nil or
			value.limit ~= nil) then
		who, except = value.who == nil and "all" or value.who, value.except
		limit = math.max(0, math.min(86400, tonumber(value.limit) or limit))
	end
	local pick = {}
	for _, by in ipairs(type(who) == "table" and who or {who}) do
		pick[tostring(by)] = true
	end
	st.picked, st.turn = true, ""
	local on = {}
	for _, s in ipairs(st.seats) do
		if s.seat > 0 then
			s.act, s.done, s.due = false, false, nil
			if (who == "all" or pick[s.by]) and s.by ~= except then
				seat_acts(c, s, limit)
				on[#on + 1] = s
			end
		end
	end
	c:log("act", #on, "of", seated(c))
	if #on == 1 then
		st.turn = on[1].by
		if c.params.follow == "turn" then
			frame(c, on[1].entity)
		end
	end
	roster(c)
	check_free(c)
end

-- The turn or round after the last done, settle later
local function goes_on(c)
	local last = mode_of(c) == "all" or c.state.taken >= seated(c)
	c:after(c.params.settle, last and "round" or "turn")
	return last
end

-- Its timers let go
local function still(c)
	for _, t in ipairs({"limit", "round", "turn", "seat"}) do
		c:after(nil, t)
	end
end

-- After each change: the away ones timed out once nobody here is left to
-- act (deserted: it waits, held since then); all done, the next turn or round
-- after settle
local function check(c)
	local st = c.state
	clock(c)
	roster(c)
	if not playing(c) then
		return
	elseif deserted(c) then
		if not st.held then
			st.held = c.now
			still(c)
			c:log("waits: nobody with a seat is here")
		end
		return
	elseif st.held then
		local d = c.now - st.held
		st.held = false
		c:log("goes on")
		shift(c, d)
		if st.settling then
			goes_on(c)
		elseif mode_of(c) ~= "free" and st.limit_at ~= 0 and (mode_of(c) == "order" or
				c.params.time_from == "start" or st.first) then
			limit(c) -- simplified: the whole limit again
		end
	end
	if mode_of(c) == "free" then
		return check_free(c)
	end
	if st.settling then
		return
	end
	arm(c)
	local open, here = {}, false
	for _, s in ipairs(st.seats) do
		if acting(c, s) and not s.done then
			open[#open + 1] = s
			here = here or not s.away
		end
	end
	if not pass(c, here and {} or open) and not here then
		st.settling = true
		c:after(nil, "limit")
		if goes_on(c) then
			out(c, "all_done", st.round)
		end
	end
	roster(c)
end

local function finish(c, why)
	local st = c.state
	still(c)
	st.phase, st.turn, st.settling = why == "over" and "over" or "idle", "",
			false
	st.held = false
	roster(c)
	c:log("ended", why)
	-- (over: the game's own words, who won)
	st.said, st.waits = "", false
	if why ~= "over" then
		c:emit("says", "", "app")
	end
	out(c, "ended", why)
	frame(c, 0)
end

local function turn(c)
	local st = c.state
	st.settling, st.taken = false, st.taken + 1
	st.at, st.next = st.next > 0 and st.next or st.at % seated(c) + 1, 0
	local s = st.seats[st.at]
	st.turn, st.limit_at = s.by, false
	fresh(s) -- (a second turn this round by next)
	c:log("turn", st.round, s.name)
	says(c, s.name .. "'s turn")
	out(c, "turn", s.by, by_of(c, s.by))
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
	st.round, st.first, st.settling, st.at, st.taken = st.round + 1, false,
			false, 0, 0
	st.limit_at = false
	for _, s in ipairs(st.seats) do
		fresh(s)
	end
	c:log("round", st.round)
	out(c, "round", st.round)
	if mode_of(c) == "order" then
		return turn(c)
	end
	if c.params.time_from == "start" then
		limit(c)
	end
	check(c)
end

-- Free mode's timer: the limits up, the next rounds; over once every seat has
-- played its rounds
local function seat_times(c)
	local st, left = c.state, false
	clock(c, true)
	if mode_of(c) ~= "free" then
		-- (all, order: of who is back, their own time up)
		for _, s in ipairs(st.seats) do
			if s.due and s.due <= c.now + LATE and acting(c, s) and not s.done then
				timeout(c, s)
			end
		end
		return check(c)
	end
	for _, s in ipairs(st.seats) do
		if s.seat > 0 and s.due and s.due <= c.now + LATE then
			if s.act and not s.done then
				timeout(c, s)
				seat_done(c, s)
			elseif c.params.rounds > 0 and s.round >= c.params.rounds then
				s.over, s.due = true, nil
			else
				seat_acts(c, s, c.params.time_limit)
				out(c, "turn", s.by, by_of(c, s.by))
			end
		end
		left = left or s.seat > 0 and not s.over
	end
	if not left then
		return finish(c, "over")
	end
	check(c)
end

-- [KIT_TABLE_START_WHO] start's value as a list of bys (of them, or of seats as
-- began has them), one by in it at least; nil: everybody (what else a link to it
-- carries, {} too)
local function listed(c, v)
	local l, some = {}, false
	for i, x in ipairs(type(v) == "table" and v or {}) do
		l[i] = tostring(type(x) == "table" and x.by or x)
		some = some or l[i]:match("^player:.") or l[i]:match("^bot:.")
	end
	if some then
		return l
	elseif type(v) == "table" and next(v) ~= nil or type(v) == "string" and v:match("^player:") then
		c:log("start: its value is no list of bys, {\"player:1\", ...}: as with none")
	end
end

-- Those of a list who can have a seat, {[by] = true}; the others said
local function picked(c, list)
	local l = {}
	for _, by in ipairs(list) do
		local p, why = nil, nil
		for _, q in ipairs(c.players or {}) do
			p = q.by == by and q or p
		end
		if not p then
			why = "is no player's by"
		elseif not eligible(c, p) then
			why = (p.away or not p.here) and "is away" or p.bot and c.params.who ~= "chairs" and
					"is a bot (bots is off)" or "does not sit at it"
		end
		if why then
			c:log("start:", by, p and "(" .. p.label .. ")" or "", why)
		end
		l[by] = not why or nil
	end
	return l
end

-- (by: who asked; nobody: the game)
local function start(c, value, by)
	local st = c.state
	local list, asked = listed(c, value), true
	if not list and lobby(c) then
		-- (a link from a kit/spawner's spawned, or from ended, starts none: the
		-- people do, once one of them is ready)
		local on = readies(c)
		list, asked = st.ready, false
		if by and by:match("^player:") and not on[by] then
			return c:log("start: not by", c:name(by), "who is not ready")
		elseif by and by:match("^bot:") then
			return c:log("start: not by", c:name(by), "a bot: those ready start it")
		elseif not table.concat(list, " "):match("player:") then
			return c:log("start: nobody is ready")
		end
	end
	if playing(c) then
		if not deserted(c) then
			return c:log("start: a game is on")
		end
		finish(c, "stopped")
	end
	local ids = kids(c)
	local max = #ids > 0 and math.min(#ids, c.params.max_seats) or
			c.params.max_seats
	local pl, key, rank = {}, {}, {}
	local only = list and picked(c, list)
	for i, by in ipairs(st.came) do
		rank[by] = i
	end
	for i, p in ipairs(c.players or {}) do
		if eligible(c, p) and (not only or only[p.by]) then
			pl[#pl + 1] = p
			key[p.by] = c.params.order == "random" and math.random() or
					c.params.order == "name" and p.label or
					(c.params.order == "chair" and p.seat or 1e6 + (rank[p.by] or 1e6 + i))
		end
	end
	table.sort(pl, function(a, b) return key[a.by] < key[b.by] end)
	for i = #pl, 1, -1 do -- (bots only where the people ready leave a seat)
		if not asked and pl[i].bot and #pl > max then
			table.remove(pl, i)
		end
	end
	local l, began, names = {}, {}, {}
	for i = 1, math.min(#pl, max) do
		local p = pl[i]
		l[i] = {by = p.by, name = p.label, seat = i,
			entity = c.params.who == "chairs" and p.seat or ids[i] or 0,
			done = false, away = false}
		began[i] = {by = p.by, name = p.label, seat = i, entity = l[i].entity}
		names[i] = p.label
	end
	if #l < c.params.min_seats then
		says(c, "Waiting for players: " .. #l .. " of " .. c.params.min_seats)
		return c:log("start: " .. #l .. (list and (asked and " of those listed" or " ready") or "") .. " here, " .. c.params.min_seats ..
				" needed")
	end
	for i = max + 1, list and #pl or 0 do
		c:log("start: no seat left for", pl[i].label .. ":", max, "seats")
	end
	st.seats, st.phase, st.round, st.turn, st.next = l, "play", 0, "", 0
	st.mode, st.clock = c.params.mode, c.now
	st.picked, st.taken, st.sure, st.limit_at = false, 0, "", false
	st.passed = {}
	for _, p in ipairs(list and c.players or {}) do
		if eligible(c, p) and not only[p.by] then
			st.passed[#st.passed + 1] = p.by
		end
	end
	roster(c)
	c:log("began", table.concat(names, ", "))
	out(c, "began", began)
	frame(c, 0)
	if c.params.follow == "own" or c.params.mode ~= "order" then
		for _, s in ipairs(l) do
			frame(c, s.entity, s.by)
		end
	end
	if c.params.mode == "free" then
		-- (own rounds from the next tick: act by then, there are none)
		for _, s in ipairs(l) do
			s.round, s.due = 0, c.now
		end
		return arm(c)
	end
	round(c)
end

-- [KIT_BOARD_START] A new game now, by who is seated (or the game itself, "app");
-- asked first, once, while one is on with more people at it
local function new_game(c, by)
	local st, n = c.state, 0
	for _, s in ipairs(st.seats) do
		n = n + (s.seat > 0 and not s.away and s.by:match("^player:") and 1 or 0)
	end
	if by ~= "app" and not seat_of(c, by) then
		return c:log("new game: not by", c:name(by), "who is not seated")
	elseif playing(c) and n > 1 and by ~= "app" and st.sure ~= by then
		st.sure = by
		c:after(5, "sure")
		return roster(c)
	elseif playing(c) then
		finish(c, "stopped")
		if lobby(c) then -- (who plays the next one is asked)
			return
		end
	end
	start(c, nil, by)
end

-- [KIT_TABLE_READY] A player (by the game: the one whose by it gives) is ready
-- for the next game, or is not
local function set_ready(c, on, value, by)
	by = by and by:match("^player:") and by or value
	local st, name = c.state, on and "ready" or "unready"
	local s = nil
	for _, o in ipairs(st.seats) do
		s = o.by == by and not o.away and o or s
	end
	if not c.params.ready then
		return c:log(name .. ": the setting ready is off")
	elseif c.params.who == "chairs" then
		return c:log(name .. ": with who chairs those who sit play")
	elseif not s then
		return c:log(name .. ":", tostring(by), "is nobody here")
	elseif not lobby(c) then
		return c:log(name .. ": a game is on")
	end
	-- (in c.players' order, as readies has it: told once)
	local l, is = {}, {}
	for _, o in ipairs(st.ready) do
		is[o] = true
	end
	is[by] = on or nil
	for _, p in ipairs(c.players or {}) do
		l[#l + 1] = is[p.by] and p.by or nil
	end
	local was = table.concat(st.ready, " ")
	st.ready = l
	roster(c)
	if table.concat(st.ready, " ") ~= was then
		c:log(name, s.name, #st.ready)
		out(c, "ready_list", st.ready)
	end
end

-- [KIT_BOARD_START] A seat of a game under way for one who comes into it, by
-- `late`: a bot's, one whose player is gone for good, or (seat) one more
local function late(c, by)
	local st, me = c.state, nil
	for _, p in ipairs(c.players or {}) do
		me = p.by == by and eligible(c, p) and p or me
	end
	if not me or me.bot or not playing(c) or c.params.late == "watch" then
		return
	end
	for _, b in ipairs(st.passed) do
		if b == by then -- (here as it began and left out: no newcomer)
			return
		end
	end
	local s, n = nil, seated(c)
	for _, o in ipairs(st.seats) do
		local bot, gone = false, o.seat > 0
		for _, p in ipairs(c.players) do
			bot, gone = bot or p.by == o.by and p.bot, gone and p.by ~= o.by
		end
		s = s or o.seat > 0 and (gone or bot) and o or nil
	end
	local ids = kids(c)
	if not s and c.params.late == "seat" and n < c.params.max_seats and
			(#ids == 0 or n < #ids) then
		-- (free: its first round now, unless the rules pick)
		s = {seat = n + 1, entity = ids[n + 1] or 0, done = false, round = 0,
			due = mode_of(c) == "free" and not st.picked and c.now or nil}
		table.insert(st.seats, n + 1, s)
	elseif not s then
		return
	end
	local was = s.by
	s.by, s.name, s.away, s.left = by, me.label, false, nil
	s.entity = c.params.who == "chairs" and me.seat or s.entity
	c:log("late", s.name, "seat", s.seat)
	if was and st.turn == was then
		st.turn = by
		says(c, s.name .. "'s turn")
	end
	roster(c)
	out(c, "back", by, by)
	return true
end

-- A player here (who chairs: sat down, the last to come), back if seated
local function arrive(c, by, last)
	-- the order they came (order join): those still listed, a newcomer
	-- last
	local l, seen = {}, false
	for _, b in ipairs(c.state.came) do
		if by_of(c, b) == b and not (last and b == by) then
			l[#l + 1], seen = b, seen or b == by
		end
	end
	if not seen then
		l[#l + 1] = by
	end
	c.state.came = l
	local new = not seat_of(c, by) and late(c, by)
	local s = seat_of(c, by)
	new = new or s and s.away
	-- (another chair: their seat's entity from now on)
	for _, p in ipairs(s and c.params.who == "chairs" and c.players or {}) do
		if p.by == by and (p.seat or 0) > 0 and p.seat ~= s.entity then
			s.entity, new = p.seat, true
		end
	end
	if s and s.away then
		s.away, s.left = false, nil
		c:log("back", s.name, "seat", s.seat)
		if playing(c) then
			out(c, "back", by, by)
		end
	end
	if new and playing(c) and (c.params.follow ~= "turn" or mode_of(c) ~= "order") then
		frame(c, s.entity, by)
	end
	check(c)
end

local function leave(c, by)
	local s = seat_of(c, by)
	-- (left: told; the roster has them away before that when two go at once)
	if s and not s.left then
		s.away, s.left = true, true
		c:log("away", s.name, "seat", s.seat)
		if playing(c) then
			out(c, "left", by, by)
		end
	end
	check(c)
end

return {
	version = 1,
	placeable = true, -- ([KIT_PIECES] added too: beside a kit/board, on what they lie)
	reads_players = true,
	reads_children = true,
	-- (the New game button, `own`'s: each seated player's)
	ui = {kind = "button", when = "new_game", text = "{value}", anchor = "top",
		x = 0, y = 9.4, width = 0, height = 0, size = 2.2, color = "#ffffff",
		background = "#000000a0", border = "#808080a0", style = "shapes",
		-- ([KIT_TABLE_READY] or with `ready` the list, on the lower edge: no
		-- board framed is under it)
		instead = {kind = "list", when = "ready", text = "{value}", anchor = "bottom",
			x = 0, y = 2, width = 0, height = 0, size = 3, color = "#ffffff",
			background = "#000000a0", border = "#808080a0", style = "shapes"}},
	about = {
		group = "Game",
		keywords = "board card turns seats players rounds",
		what = "Seats and turns for a board or card game: who plays, whose turn, time limits, away and back. The game's own type beside it keeps the rules.",
		inputs = {
			start = "Seats the players here and begins round 1, unless a game is on (one whose people are all away is stopped and replaced). With a list of players' bys as its value (or of seats, as began has them; one by in it at least) only those of them who can have a seat, in the order that order says; the others watch. One of the list who has none is said in the entity's log.",
			stop = "Ends the game: ended \"stopped\"; with the value \"over\" ended \"over\" (the game is won).",
			done = "The sender finished their move this round or turn (sent by the game's type with the player's by).",
			undone = "The sender takes their done back, to move again: only while others are still acting in the same round (mode all, or free and picked by act; the roster has again = true for them); acts_again tells it was done. The time limit runs on. With a kit/board beside it send its take_back instead.",
			act = "Free mode: the rules pick who may act now, each once, until done or timeout; own rounds end. Value: a seated player's by, a list of them, \"all\", nothing (nobody), or {who = one of these (none: \"all\"), except = a by, limit = seconds (none: time_limit)}.",
			new_game = "Ends the game under way and starts another. By a seated player, who is asked for a second one within 5 seconds while others play too, or by the game itself.",
			ready = "The sender is ready for the next game (the setting ready). By the game itself: the player whose by it gives.",
			unready = "The sender is not ready after all; the value as ready's.",
			next = "Order mode: the next turn is this seat's instead of the one after (a trick's winner leads, a skip, play reversed). Value: a seated player's by.",
		},
		outputs = {
			began = "A game began. Value: its seats in order, {{by, name, seat, entity}...}.",
			round = "A round began (modes all and order). Value: its number, from 1.",
			turn = "Order mode: a seat's turn began; free mode: a seat's next own round. By its player while here, else \"app\". Value: their by (act on it).",
			all_done = "Every seat is done this round (free mode: is done with it, or all that act picked are). Value: the round (picked: which act's, from 1).",
			acts_again = "A seat took its done back (undone) and is acting again: undo here what the rules did for its move (with a kit/board do it on its moved_back instead, not on both). Value: their by.",
			timeout = "A seat was not done in time, or is away with away timeout: make their move. By its player while here, else \"app\". Value: their by (act on it).",
			skipped = "An away seat is done with no move (away skip; with wait one gone for good). By its player while Kit knows them, else \"app\". Value: their by.",
			ended = "The game ended. Value: \"over\" (its rounds ran out, or stop \"over\") or \"stopped\".",
			left = "A seated player went away. Value: their by.",
			back = "A seated player came back to their seat, or one who came late took one (late). Value: their by.",
			ready_list = "Who is ready changed (the setting ready). Value: a list of their bys, as start takes it.",
			says = "What to show everyone, for a kit/ui_text: whose turn it is (order mode), or how many a start still waits for, or whom the game waits for (away wait); empty as a game is stopped. Who won is the game's own type's to say.",
			frame = "For kit/controls' frame: a seat's entity id for a player's camera (by them) or everyone's; 0 the controls' own frame. A kit/board beside it with no kit/seats under it, or with who chairs: the board.",
		},
		params = {
			mode = "all: everyone acts in each round; order: one seat after another, a turn each; free: every seat plays its own rounds at its own pace, or the rules pick who acts (act). Changed during a game: from the next start.",
			who = "Who plays: everyone (every player in the scene), or chairs: those sitting on its chairs (kit/seats among its children, no movement over them), any number of such tables in a world; rising is away, sitting down again back, and what is at the table is used by them alone. Players with no body (kit/controls' body false) need no chair: one prefab is the whole game and a room's table. Bots with everyone only.",
			order = "The seats' order: join (as the players came, or sat down), random, name, or chair (who chairs: as the chairs are, by their ids; else join).",
			min_seats = "Players a game needs to start.",
			max_seats = "Seats at most (and one a child entity where it has any); the rest watch.",
			seat_type = "Only the children with a component of this type are seats (a deck or the dice under the table are not); empty: every child (who chairs, or a kit/board on its entity: kit/seat).",
			bots = "Bots take seats too.",
			late = "Who comes during a game: watch (until the next start); bot (takes the seat of a bot, or of one gone for good); seat (the same, else one more seat, up to max_seats).",
			new_game = "A small New game button on each seated player's screen (the new_game input), under where a kit/ui_text at the top has whose turn it is.",
			ready = "Between games each player says whether they are ready: a Ready button of their own at the screen's lower edge, the names of the ready over it, and Start for whoever is ready, once min_seats are. start seats the ready alone, the others watch, and after a game everyone is asked again (New game then ends the one under way). Who leaves or goes away is not ready. Bots always are, but start by one, or by a link with no person ready, begins nothing (a playtest of bots alone: start with a list of their bys). Who was here and not ready watches until the next start, late or not. The roster's rows have ready = true. Not with who chairs: those who sit play.",
			ready_buttons = "With ready: Kit's own list and buttons on the players' screens. Off (new_game's stays): the game draws its own, by the inputs ready, unready and start and the state ready.",
			rounds = "Rounds in a game (0: until stop); free mode: each seat's.",
			settle = "Seconds after the last done before the next turn or round (free mode: after the seat's own).",
			time_limit = "Seconds a seat has to be done, then timeout (0: no limit); free mode: each seat's own clock. It stands while everyone with a seat is away: the game waits for them, its bots too.",
			away = "A seat whose player is away, once nobody here is left to act (or at the time limit): timeout (the game makes their move), skip (they are done with no move: skipped) or wait (the game waits for them, and their time limit stands; says tells for whom, the roster's awaited too; New game or stop ends a wait). One gone for good (a guest who left) is skipped with wait. A piece they laid on a kit/board but had not confirmed: timeout confirms it, skip puts it back, wait leaves it to them.",
			time_from = "All mode: the limit counts from the round's start or from the first done.",
			follow = "own: each seated player's camera frames their seat; turn: everyone's the acting seat (order mode; free: the one act picked alone); none.",
		},
	},
	params = {
		mode = {type = "string", default = "all", choices = {"all", "order", "free"}},
		who = {type = "string", default = "everyone", choices = {"everyone", "chairs"}},
		order = {type = "string", default = "join",
			choices = {"join", "random", "name", "chair"}},
		-- (32: a time limit's run sends a timeout for each and all_done,
		-- 64 sends a run at most)
		min_seats = {type = "number", default = 1, min = 1, max = 32},
		max_seats = {type = "number", default = 8, min = 1, max = 32},
		seat_type = {type = "string", default = ""},
		bots = {type = "bool", default = false},
		late = {type = "string", default = "watch",
			choices = {"watch", "bot", "seat"}},
		new_game = {type = "bool", default = false},
		ready = {type = "bool", default = false},
		ready_buttons = {type = "bool", default = true},
		rounds = {type = "number", default = 0, min = 0, max = 10000},
		settle = {type = "number", default = 1, min = 0, max = 60},
		time_limit = {type = "number", default = 0, min = 0, max = 86400},
		away = {type = "string", default = "timeout", choices = {"timeout", "skip", "wait"}},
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
		ready = {default = {}, shared = true}, -- (their bys)
		passed = {default = {}}, -- (here at the start, not ready or not on its list)
		at = {default = 0},
		taken = {default = 0},
		next = {default = 0},
		-- (kept: a Stop and Play keeps the join order, not the re-arrival's)
		came = {default = {}, kept = true},
		first = {default = false},
		settling = {default = false},
		picked = {default = false},
		mode = {default = ""},
		clock = {default = 0},
		held = {default = false}, -- (c.now as everyone had gone)
		limit_at = {default = false}, -- (all, order: c.now at which the limit is up)
		said = {default = ""},
		waits = {default = false}, -- (said: whom the game waits for)
		-- (never up but by `own`)
		shown = {default = false, shared = true},
		own = {default = {}, per_player = true},
		sure = {default = ""},
	},
	inputs = {start = "any", stop = "any", done = "none", undone = "none", next = "string",
		act = "any", new_game = "none", ready = "any", unready = "any"},
	outputs = {began = "any", round = "number", turn = "string",
		all_done = "number", timeout = "string", skipped = "string", ended = "string",
		left = "string", back = "string", acts_again = "string", says = "string",
		ready_list = "any", frame = "entity"},
	on_start = function(c)
		roster(c)
		frame(c, 0)
	end,
	on_join = function(c, by)
		if sits(c, by) then
			arrive(c, by)
		end
	end,
	on_away = leave,
	on_sit = function(c, by)
		if c.params.who == "chairs" and sits(c, by) then
			arrive(c, by, true)
		end
	end,
	on_rise = function(c, by)
		-- (to another chair of it at once: nothing left, on_sit next; their
		-- frame on the chair Kit has let go)
		if c.params.who == "chairs" and not sits(c, by) then
			leave(c, by)
		end
	end,
	on_input = function(c, input, value, by)
		local st = c.state
		clock(c)
		if input == "start" then
			start(c, value, by)
		elseif input == "ready" or input == "unready" then
			set_ready(c, input == "ready", value, by)
		elseif input == "new_game" then
			new_game(c, by)
		elseif input == "act" then
			act(c, value)
		elseif input == "stop" and playing(c) then
			finish(c, value == "over" and "over" or "stopped")
		elseif input == "next" then
			local s = playing(c) and seat_of(c, value)
			if not s then
				return c:log("next:", tostring(value), "is not seated")
			end
			st.next = s.seat
		elseif input == "done" then
			local s = seat_of(c, by)
			if not s or not acting(c, s) or s.done or st.settling then
				return c:log("done by", c:name(by), "out of turn")
			end
			if mode_of(c) == "all" and c.params.time_from == "first" and
					not st.first then
				limit(c)
			end
			s.done, st.first, s.had = true, true, s.due
			c:log("done", s.name)
			if mode_of(c) == "free" then
				seat_done(c, s)
			end
			check(c)
		elseif input == "undone" then
			local s = seat_of(c, by)
			if not s or not s.again then
				return c:log("undone by", c:name(by), "too late")
			end
			s.done, s.due, s.had = false, s.had, nil
			c:log("undone", s.name)
			check(c)
			out(c, "acts_again", by, by)
		end
	end,
	on_ui = function(c, phase, by, row)
		if phase ~= "pressed" then
			return
		elseif not c.params.ready then
			return new_game(c, by)
		end
		local own = c.state.own[by]
		local what = own and own.value.rows[row] and own.value.rows[row][3]
		if what == "start" then
			start(c, nil, by)
		elseif what == "new_game" then
			new_game(c, by)
		elseif what then
			set_ready(c, what == "ready", nil, by)
		end
	end,
	-- (away: a wait begun or let go)
	on_params = function(c, was)
		if was.away ~= nil then
			return check(c)
		end
		roster(c)
	end,
	on_timer = function(c, name)
		local st = c.state
		if name == "sure" then
			st.sure = ""
			roster(c)
		elseif not playing(c) then
			return
		end
		if name == "limit" and not st.settling then
			st.limit_at = 0
			roster(c)
			for _, s in ipairs(st.seats) do
				if acting(c, s) and not s.done and not s.awaited and not s.due then
					timeout(c, s)
				end
			end
			check(c)
		elseif name == "seat" then
			seat_times(c)
		elseif name == "round" then
			round(c)
		elseif name == "turn" then
			turn(c)
		end
	end,
}
