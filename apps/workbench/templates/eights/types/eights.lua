-- Crazy eights' rules, beside kit/board and kit/table: match the pile's rank or
-- suit, an eight on anything; who has none of these draws one, which ends the
-- turn; first out of cards wins
local function fits(b, p)
	local top = b:at("pile")
	return p.rank == "8" or p.rank == top.rank or p.suit == top.suit
end

return {
	version = 1,
	component = true,
	about = {
		group = "Game",
		what = "The rules of crazy eights.",
		outputs = {won = "The game was won, by its winner. Value: words that say so."},
	},
	inputs = {moved = "any", stuck = "string"},
	outputs = {won = "string"},
	spots_for = function(c, p, by)
		local b = c.board
		if p.spot ~= "deck" then
			return fits(b, p) and {"pile"} or {}
		end
		for _, q in ipairs(b:all(b:hand(by))) do
			if fits(b, q) then
				return {}
			end
		end
		return {b:hand(by)}
	end,
	on_input = function(c, input, v, by)
		local b = c.board
		if input ~= "stuck" then -- (stuck, with every card in the hands: a pass)
			if #b:all(b:hand(by)) == 0 then
				c:emit("won", b:name(b:seat(by)) .. " won")
				return c:send(c.id, "stop", "over")
			end
			if #b:all("deck") == 0 then -- the pile but its top turned over
				for _, p in ipairs(b:all("pile")) do
					if p.id ~= b:at("pile").id then
						b:move(p, "deck")
					end
				end
				b:shuffle("deck")
			end
		end
		c:send(c.id, "done", nil, by)
	end,
}
