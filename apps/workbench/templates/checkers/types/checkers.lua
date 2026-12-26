-- Checkers' rules, beside kit/board and kit/table: men step and jump forward,
-- kings both ways; a jump there is must be made, and gone on with; a man at the
-- far side becomes a king and stops there; who has no move left has lost; 40
-- moves each with none taken and no man moved: a draw
local function king(p) -- (a king's letter is its man's, large: w, W)
	return p.kind == p.kind:upper()
end

local function goes(b, p, far) -- the spots p may go to; far 1: steps, 2: jumps
	local l = {}
	for _, dy in ipairs(king(p) and {1, -1} or {p.side == 1 and 1 or -1}) do
		for _, dx in ipairs({1, -1}) do
			local to = b:spot(p.x + dx * far, p.y + dy * far)
			local over = far == 2 and b:at(p.x + dx, p.y + dy)
			if to and not b:at(to) and (far == 1 or over and over.side ~= p.side) then
				l[#l + 1] = to
			end
		end
	end
	return l
end

local function any(b, side, far)
	for _, p in ipairs(b.pieces) do
		if p.side == side and #goes(b, p, far) > 0 then
			return true
		end
	end
end

return {
	version = 1,
	component = true,
	reads_players = true,
	about = {
		group = "Game",
		what = "The rules of checkers.",
		outputs = {won = "The game was won, by its winner (a draw: by nobody). Value: words that say so."},
	},
	state = {on = {default = 0}, -- the piece in the middle of its jumps
		quiet = {default = 0}}, -- moves since one was taken or a man moved
	inputs = {began = "any", moved = "any", turn = "string", stuck = "string"},
	outputs = {won = "string"},
	spots_for = function(c, p)
		-- (none of that piece with the board set up anew in between)
		local on = c.board:piece(c.state.on)
		if on and on.id ~= p.id and on.side == p.side and #goes(c.board, on, 2) > 0 then
			return {}
		end
		return goes(c.board, p, any(c.board, p.side, 2) and 2 or 1)
	end,
	on_input = function(c, input, v, by)
		local b = c.board
		if input == "turn" then
			c.state.on = 0
			return
		elseif input == "began" then
			c.state.quiet = 0
			return
		elseif input == "stuck" then -- the one to move cannot: the other has won
			local seat, winner = 3 - b:seat(v), "app" -- (app: they left)
			for _, p in ipairs(c.players) do
				winner = b:seat(p.by) == seat and p.by or winner
			end
			c:emit("won", b:name(seat) .. " won", winner)
			return c:send(c.id, "stop", "over")
		end
		local p, jumped = b:piece(v.piece), math.abs(v.y - v.from_y) == 2
		c.state.on = 0
		c.state.quiet = (jumped or not king(p)) and 0 or c.state.quiet + 1
		if c.state.quiet >= 80 then
			c:emit("won", "A draw", "app")
			return c:send(c.id, "stop", "over")
		end
		if jumped then
			b:take(b:at((v.x + v.from_x) / 2, (v.y + v.from_y) / 2))
		end
		if not king(p) and p.y == (p.side == 1 and 8 or 1) then
			b:flip(p)
		elseif jumped and #goes(b, p, 2) > 0 then
			c.state.on = p.id -- (it goes on)
			return
		end
		c:send(c.id, "done", nil, by)
	end,
}
