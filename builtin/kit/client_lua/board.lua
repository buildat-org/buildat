-- Buildat: builtin/kit/client_lua/board.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- SPDX-License-Identifier: Apache-2.0 OR MIT
-- [KIT_PIECES] A board's spots and pieces: what kit/board's server part and
-- a game's rules have as c.board (box.c) and its client part draws by
-- (kit.internal.board_lib). Plain Lua 5.1 with no globals but Lua's own.
--
-- L.open(d) -> b, by d:
--   params  kit/board's; kids {{id, name, pos, piece = kit/piece's params} or
--   {..., spot = kit/spot's} or {id, pos} a chair...}, the board's children;
--   seats {{by, name, seat, entity, state}...} (kit/table's seated ones);
--   phase kit/table's (nil: none beside it); state {pieces, faces, stock, marks,
--   labels, hidden, own_laid, laid}
--   tops {{x0, z0, x1, z1, y, own}...} what the board may lie on (under)
--   random(n)  a whole number 1...n; at, yaw  the board's place in the world
--   on_act(name, place, value, by)  an act done (an output, a rules' input), by
--       that player (nil: whoever this run is by)
--   log(s)  a line to the log
-- A piece is a row of the state `pieces`, one string: rows joined by ';', each
--   <id><kind's letter><spot>[|f<n>][|t<degrees>][|r<n>][|d][|m<mark>][|?<spot>]
-- f: its face, the nth of its kind's, only where everyone may see it; t: how
-- it is turned; r: how often it was rolled (a die); d: face down; ?: laid
-- tentatively, from that spot. Within a spot the rows go from the bottom up.
-- The faces not everyone may see are in `faces` ({["<id>"] = n}: secret, sent to
-- nobody) and `mine` ({[by] = the same}: what that player alone may see).
-- What each player has laid (confirm) is in `own_laid`, sent to them alone: {[by] =
-- {piece, kind, from, to, and the rules' marks for them alone meanwhile: pieces =
-- {["<id>"] = mark}, marks = {[spot] = mark}, labels = {["<seat>"] = text}}}.
-- A spot is a cell "x,y" (x from the left, y from the near side, from 1; on
-- hex_flat x is the column, y the cell from its near end), a
-- cell of a seat's own board "x,y seat" (each_seat), a kit/spot's name, or
-- "name seat" of one for each seat.
-- The boards of each_seat stand in a ring round the board's place, each turned
-- to its seat (at its chair where there is one): B:place, one place in the
-- world for everyone.
local L = {}
local MAX = 400 -- pieces a board has at most
local B = {}
-- (the box's math has no rad, deg nor tan)
local RAD = math.pi / 180

local function split(s, sep)
	local l = {}
	for w in (s .. sep):gmatch("(.-)" .. sep) do
		l[#l + 1] = w
	end
	return l
end

-- What is wrong in how it is set up, each said once: b.wrong (its log's)
local function wrong(b, why)
	if not b.wrong[why] then
		b.wrong[why] = true
		b.wrong[#b.wrong + 1] = why
	end
end

-- The board's shape: rows from the near one, each {n = its cells, s = half a
-- cell's shift (hex), holes = {[x] = true}, put = {{x, letter}...}}; w, h
local WIDE = 64
local function shape(b)
	local p = b.p
	local rows, w = {}, 0
	if p.grid == "none" then
		return {rows = rows, w = 0, h = 0}
	end
	local setup = (p.setup or ""):gsub("%s", "")
	if setup == "" then
		for y = 1, math.floor(b.flat and p.columns or p.rows) do
			rows[y] = {n = math.floor(b.flat and p.rows or p.columns), holes = {}, put = {}}
		end
	else
		local l = split(setup, "/")
		for i, s in ipairs(l) do
			local r, x = {holes = {}, put = {}}, 0
			for d, c in s:gmatch("(%d*)(%D?)") do
				x = math.min(x + math.min(tonumber(d) or 0, WIDE) + (c ~= "" and 1 or 0), WIDE + 1)
				if x > WIDE then
					wrong(b, "setup: a row over " .. WIDE .. " cells: " .. s:sub(1, 40))
					break
				elseif c == "_" then
					r.holes[x] = true
				elseif c:match("%a") then
					r.put[#r.put + 1] = {x, c}
				elseif c ~= "" then
					wrong(b, "setup: \"" .. c .. "\" is no kind's letter, number of empty cells nor _")
				end
			end
			r.n = math.min(x, WIDE)
			if b.flat then -- (read from the far end: numbered from the near one)
				local holes = {}
				for k in pairs(r.holes) do
					holes[r.n + 1 - k] = true
				end
				r.holes = holes
				for _, q in ipairs(r.put) do
					q[1] = r.n + 1 - q[1]
				end
			end
			rows[b.flat and i or #l + 1 - i] = r
		end
	end
	-- (hex: each row centred, half a cell from the ones next to it)
	local odd = nil
	for y, r in ipairs(rows) do
		w = math.max(w, r.n)
		odd = odd or (r.n + y) % 2
		r.s = b.hex and (r.n + y) % 2 ~= odd and 1 or 0
	end
	return {rows = rows, w = w, h = #rows}
end

-- b.pieces: every piece still in play (none that lies where the taken ones go),
-- as b:piece has it
-- (b.stock too: read when first asked for)
local META = {__metatable = false, __index = function(b, k)
	if k == "stock" then
		b:index()
		return rawget(b, "stock")
	elseif k == "pieces" then
		local l, out = {}, b.p.taken_to or ""
		for _, r in ipairs(b:index()) do
			local o = b.places[r.spot]
			if out == "" or not o or o.base ~= out and o.name ~= out then
				l[#l + 1] = b:obj(r)
			end
		end
		return l
	end
end}

local function turned(x, z, deg)
	local s, c = math.sin(deg * RAD), math.cos(deg * RAD)
	return x * c + z * s, z * c - x * s
end
L.turned = turned

function L.open(d)
	local b = {d = d, p = d.params, kinds = {}, places = {}, order = {}, chairs = {}, seats = 1,
		wrong = {}}
	for k, f in pairs(B) do
		b[k] = f
	end
	if setmetatable then -- (none in a client: no b.pieces there)
		setmetatable(b, META)
	end
	-- (flat: columns of hexes with a flat top. What a row is elsewhere is then a
	-- column from the left, and x along it is y: shape.rows, row_xy)
	b.flat = b.p.grid == "hex_flat"
	b.hex = b.flat or b.p.grid == "hex"
	b.shape = shape(b)
	b.cell = b.p.cell or 1
	b.dy = b.hex and b.cell * 0.8660254 or b.cell
	local at = {}
	for _, k in ipairs(d.kids or {}) do
		at[k.id] = not k.piece and not k.spot and k.pos or nil
	end
	for _, s in ipairs(d.seats or {}) do
		b.seats = math.max(b.seats, s.seat)
		b.chairs[s.seat] = at[s.entity or 0]
	end
	for _, k in ipairs(d.kids or {}) do
		if k.piece then
			local p, key = k.piece, tostring(k.piece.key)
			if not key:match("^%a$") then
				wrong(b, k.name .. ": its key \"" .. key .. "\" is not one letter (a-z, A-Z)")
			elseif b.kinds[key] then
				wrong(b, "two kinds have the key " .. key .. ": " .. b.kinds[key].name .. ", " .. k.name)
			else
				-- (suits: each face in each of them, one suit after another)
				local faces, rank, suit, suits = {}, {}, {}, {}
				for s in (p.suits or ""):gmatch("%S+") do
					suits[#suits + 1] = s
				end
				for i = 1, math.max(1, #suits) do
					for f in (p.faces or ""):gmatch("%S+") do
						local s, n = suits[i], #faces + 1
						faces[n], rank[n], suit[n] = f .. (s or ""), s and f, s
					end
				end
				b.kinds[key] = {id = k.id, key = key, name = k.name, side = p.side or 0,
					faces = faces, rank = rank, suit = suit, back = p.back, does = p.does,
					to = p.flips_to, upright = p.upright, die = p.does == "roll" and #faces > 0}
			end
		elseif k.spot and (k.name == "" or k.name:find("[;|]") or k.name:find("^%d+,%d+") or
				b.places[k.name] or b.places[k.name .. " 1"]) then
			wrong(b, "a kit/spot cannot be named \"" .. k.name .. "\"" .. (b.places[k.name] and
					" as well" or " (no ; nor |, nor a cell's name)"))
		elseif k.spot then
			local p, s = k.spot, {id = k.id, base = k.name, pos = k.pos, look = k.look}
			s.lay, s.seen, s.deal, s.from = p.lay, p.seen, p.deal or 0, p.deal_from or ""
			s.supply, s.n = (p.holds or ""):match("^%s*(%a)%*(%d*)%s*$")
			s.holds = not s.supply and p.holds or ""
			local each = p.seat == "each"
			for seat = 1, each and b.seats or 1 do
				local o = {}
				for key, v in pairs(s) do
					o[key] = v
				end
				o.name = each and k.name .. " " .. seat or k.name
				o.each, o.seat = each, each and seat or tonumber(p.seat) or 0
				if b.places[o.name] then
					wrong(b, "two kit/spots are \"" .. o.name .. "\"")
				else
					b.places[o.name] = o
					b.order[#b.order + 1] = o
				end
			end
		end
	end
	return b
end

-- ---- Spots

-- A cell's x, y as its place in its row and the row, and back (flat: swapped)
local function row_xy(b, x, y)
	if b.flat then
		return y, x
	end
	return x, y
end

-- A cell's x, y and seat (0: a board of everyone's); nil: no cell
local function cell(b, name)
	local x, y, s = name:match("^(%d+),(%d+) ?(%d*)$")
	x, y, s = tonumber(x), tonumber(y), tonumber(s)
	local i, j = row_xy(b, x, y)
	local r = x and b.shape.rows[j]
	if not r or i < 1 or i > r.n or r.holes[i] or
			(b.p.each_seat and not (s and s >= 1 and s <= b.seats)) or
			(not b.p.each_seat and s) or
			name ~= (s and "%d,%d %d" or "%d,%d"):format(x, y, s) then -- ("01,1")
		return nil
	end
	return x, y, s or 0
end

-- The name of the cell at x, y (of that seat's board); nil: off the board
function B:spot(x, y, seat)
	if type(x) ~= "number" or type(y) ~= "number" or x % 1 ~= 0 or y % 1 ~= 0 or
			x < 1 or y < 1 then
		return nil
	end
	local s = string.format("%d,%d", x, y)
	if self.p.each_seat then
		s = s .. " " .. string.format("%d", tonumber(seat) or 1)
	end
	return cell(self, s) and s or nil
end

-- What a spot is: {name, x, y, seat, lay, seen, supply...}; nil: no spot
function B:info(name)
	if type(name) ~= "string" then
		return nil
	end
	local o = self.places[name]
	if o then
		return o
	end
	local x, y, s = cell(self, name)
	return x and {name = name, x = x, y = y, seat = s, lay = "one", seen = "all"} or nil
end

-- A cell's place on its own board, its middle at 0, 0
function B:cell_at(x, y)
	x, y = row_xy(self, x, y)
	local r = self.shape.rows[y]
	return row_xy(self, (x - (r.n + 1) / 2 + r.s / 2) * self.cell, (y - (self.shape.h + 1) / 2) * self.dy)
end

-- Half of what its cells take, across and deep (flat: with every other column's
-- half cell up; hex, as it always was, without its rows')
function B:half()
	local up = 0
	for _, r in ipairs(self.flat and self.shape.rows or {}) do
		up = math.max(up, r.s)
	end
	return row_xy(self, (math.max(self.shape.w, 1) + up) * self.cell / 2,
			math.max(self.shape.h, 1) * self.dy / 2 + (self.cell - self.dy) / 2)
end

-- How a seat's side is turned from the near one's: to its chair, else round the
-- board (the next seat to the left), whole sides of the grid while there are
-- enough (whole: of a chair's too)
function B:angle(seat, whole)
	local c = self.chairs[seat]
	local a = c and math.atan2(-c[1], -c[3]) / RAD or (seat - 1) * 360 / self.seats
	local step = self.hex and 60 or 90
	if whole or not c and self.p.grid ~= "none" and not self.p.each_seat and
			self.seats <= 360 / step then
		a = math.floor(a / step + 0.5) * step
	end
	return a % 360
end

-- What one seat's own board takes with its spots, {x0, z0, x1, z1}
function B:extent()
	if not self.box then
		local x, z = self:half()
		if self.hex then
			x, z = x + 0.1 * self.cell, z + 0.1 * self.cell
		end
		self.box = {-x, -z, x, z}
		for _, o in ipairs(self.order) do
			if o.each and self.p.each_seat and o.lay ~= "fan" then
				local q = self.box
				q[1], q[2] = math.min(q[1], o.pos[1] - self.cell / 2),
						math.min(q[2], o.pos[3] - self.cell / 2)
				q[3], q[4] = math.max(q[3], o.pos[1] + self.cell / 2),
						math.max(q[4], o.pos[3] + self.cell / 2)
			end
		end
	end
	return self.box
end

-- What a board stands on, {x0, z0, x1, z1} in its frame: its own look's top, else
-- the largest top at its height under its middle (d.tops: {x0, z0, x1, z1, y,
-- own}, its entity's, its parent's and its children's); nil: not known
local function under(b)
	local best, size = nil, 0
	for _, t in ipairs(b.d.tops or {}) do
		local a = (t[3] - t[1]) * (t[4] - t[2])
		if t.own then
			return t
		elseif t[1] < 0 and t[2] < 0 and t[3] > 0 and t[4] > 0 and math.abs(t[5]) < 0.3 and a > size then
			best, size = t, a
		end
	end
	return best
end

-- The rectangles a seat's own board takes: each row's, its spots', the words' under it
local function outline(b)
	local l, q = {}, b:extent()
	local p = (b.hex and 0.6 or 0.5) * b.cell
	for y, r in ipairs(b.shape.rows) do
		local x0, z0 = b:cell_at(row_xy(b, 1, y))
		local x1, z1 = b:cell_at(row_xy(b, r.n, y))
		l[y] = {x0 - p, z0 - p, x1 + p, z1 + p}
	end
	for _, o in ipairs(b.order) do
		if o.each and o.lay ~= "fan" then
			local x, z, h = o.pos[1], o.pos[3], b.cell / 2
			l[#l + 1] = {x - h, z - h, x + h, z + h}
		end
	end
	b:index()
	for _ in pairs(b.labels) do
		local x, w = (q[1] + q[3]) / 2, q[3] - q[1]
		l[#l + 1] = {x - w / 4, q[2] - 0.08 * w, x + w / 4, q[2]}
		break
	end
	return l
end

-- How far a seat's own board is from the middle, clear of the others' and of the
-- spots of nobody's; and its size: 1, or as much smaller, to LEAST, as they need to
-- lie whole on what the board stands on
local LEAST = 0.5
function B:ring()
	if self.seats < 2 then
		return 0, 1
	elseif self.rung then
		return self.rung[1], self.rung[2]
	end
	local q, mid, l, on = self:extent(), 0, outline(self), under(self)
	for _, o in ipairs(self.order) do
		if not o.each then
			mid = math.max(mid, math.sqrt(o.pos[1] * o.pos[1] + o.pos[3] * o.pos[3]) + self.cell * 0.7)
		end
	end
	local function cot(a)
		return a >= 90 and 0 or math.cos(a * RAD) / math.sin(a * RAD)
	end
	-- (as near as each keeps to its side of a line from the middle between it and
	-- the next: chairs may be a corner apart)
	local at, near = {}, 0
	for s = 1, self.seats do
		at[s] = self:angle(s)
	end
	table.sort(at)
	for i, a in ipairs(at) do
		local d = math.max(10, ((at[i + 1] or at[1] + 360) - a) % 360)
		local best = 1e9
		for k = 1, 11 do
			local left = d < 180 and d * k / 12 or 90
			local right, r = math.max(90, d) - 90 <= left and d - left or 0, 0
			for _, o in ipairs(left <= 90 and right > 0 and l or {}) do
				r = math.max(r, o[4] - o[1] * cot(left), o[4] + o[3] * cot(right))
			end
			best = r > 0 and math.min(best, r) or best
		end
		near = math.max(near, best < 1e9 and best or 0)
	end
	-- (as near as that and, where there is room, as wide a ring as evenly round)
	local even = math.max(-q[1], q[3]) * (self.seats > 2 and cot(180 / self.seats) or 0)
	local r, k = 0, 1
	for step = 0, 20 do
		k = 1 - step * (1 - LEAST) / 20
		local gap, room = k * self.cell / 4, 1e9
		r = math.max(k * near, mid + k * q[4]) + gap
		for _, a in ipairs(on and at or {}) do
			local dx, dz = turned(0, -1, a)
			for _, o in ipairs(l) do
				for c = 0, 3 do
					local x, z = turned(k * o[c % 2 * 2 + 1], k * o[c < 2 and 2 or 4], a)
					room = math.min(room, dx > 0.01 and (on[3] - x) / dx or dx < -0.01 and (on[1] - x) / dx or 1e9,
							dz > 0.01 and (on[4] - z) / dz or dz < -0.01 and (on[2] - z) / dz or 1e9)
				end
			end
		end
		if r <= room then
			r = math.max(r, math.min(math.max(mid, k * even) + k * q[4] + gap, room))
			break
		end
	end
	self.rung = {r, k}
	return r, k
end

-- A spot's place in the board's frame, x and z, and how it is turned there
-- (flat: on its seat's own board, or as placed, nothing turned)
function B:place(name, flat)
	local o = self:info(name)
	if not o then
		return nil
	end
	local x, z
	if o.x then
		x, z = self:cell_at(o.x, o.y)
	else
		x, z = o.pos[1], o.pos[3]
	end
	if flat or o.seat < 1 or not (self.p.each_seat and (o.x or o.each) or o.each) then
		return x, z, 0
	end
	local a = self:angle(o.seat)
	if self.p.each_seat then
		local r, k = self:ring()
		x, z = x * k, z * k - r
	end
	x, z = turned(x, z, a)
	return x, z, a
end
function B:world(name)
	local x, z = self:place(name)
	local at = self.d.at or {0, 0, 0}
	x, z = turned(x or 0, z or 0, self.d.yaw or 0)
	return {at[1] + x, at[2], at[3] + z}
end

-- (u: half cells along the row y)
local function by_place(b, name)
	local x, y, s = cell(b, name)
	if not x then
		return nil
	end
	x, y = row_xy(b, x, y)
	local r = b.shape.rows[y]
	return 2 * x - r.n - 1 + r.s, y, s
end
local function at_place(b, u, y, s)
	local r = b.shape.rows[y]
	local i, j = row_xy(b, r and (u + r.n + 1 - r.s) / 2, y)
	return r and b:spot(i, j, s)
end

-- The steps along the lines: square 1 across, 2 up right, 3 up, 4 up left;
-- hex 1 across, 2 up right, 3 up left; hex_flat 1 up, 2 up right, 3 down right
local function steps(b)
	return b.hex and {{2, 0}, {1, 1}, {-1, 1}} or
			{{2, 0}, {2, 1}, {0, 1}, {-2, 1}}
end
function B:near(name)
	local l = {}
	local u, y, s = by_place(self, name)
	for i, d in ipairs(u and steps(self) or {}) do
		if self.hex or i % 2 == 1 then
			l[#l + 1] = at_place(self, u + d[1], y + d[2], s)
			l[#l + 1] = at_place(self, u - d[1], y - d[2], s)
		end
	end
	return l
end

-- Every line of cells in a direction, each a list of spots from its low end
function B:lines(dir, seat)
	local d = steps(self)[dir]
	if not d then
		error("lines: a direction is 1 to " .. #steps(self), 2)
	end
	local out = {}
	for y, r in ipairs(self.shape.rows) do
		for x = 1, r.n do
			local u = 2 * x - r.n - 1 + r.s
			local name = at_place(self, u, y, seat)
			if name and not at_place(self, u - d[1], y - d[2], seat) then
				local line, v, w = {}, u, y
				while name do
					line[#line + 1] = name
					v, w = v + d[1], w + d[2]
					name = at_place(self, v, w, seat)
				end
				out[#out + 1] = line
			end
		end
	end
	return out
end

-- Every spot's name: the cells of each board, then the kit/spots
function B:spots()
	local l = {}
	for s = 1, self.p.each_seat and self.seats or 1 do
		for y, r in ipairs(self.shape.rows) do
			for x = 1, r.n do
				local i, j = row_xy(self, x, y)
				l[#l + 1] = self:spot(i, j, s)
			end
		end
	end
	for _, o in ipairs(self.order) do
		l[#l + 1] = o.name
	end
	return l
end

-- ---- Seats

function B:seat(by)
	for _, s in ipairs(self.d.seats or {}) do
		if s.by == by then
			return s.seat
		end
	end
	return 0
end
function B:name(seat)
	for _, s in ipairs(self.d.seats or {}) do
		if s.seat == seat then
			return s.name
		end
	end
	return "seat " .. tostring(seat)
end
-- A player's (a by, or a seat's number) hand: the first spot of their own that
-- they alone see
function B:hand(who)
	local seat = type(who) == "number" and who or self:seat(who)
	for _, o in ipairs(self.order) do
		if seat > 0 and o.seat == seat and o.seen == "owner" then
			return o.name
		end
	end
end

-- ---- Pieces

function B:index()
	if self.rows then
		return self.rows
	end
	local st = self.d.state or {}
	local rows, on, faces = {}, {}, type(st.faces) == "table" and st.faces or {}
	local h = type(st.hidden) == "table" and st.hidden or {}
	self.hid, self.ids = h.seats, {}
	for id, k, spot, rest in (h.pieces or st.pieces or ""):gmatch("(%d+)(%a)([^;|]*)([^;]*)") do
		local r = {id = tonumber(id), k = k, spot = spot, face = faces[id]}
		if rest ~= "" then
			r.face = tonumber(rest:match("|f(%d+)")) or r.face
			r.rot = tonumber(rest:match("|t(%d+)"))
			r.n = tonumber(rest:match("|r(%d+)"))
			r.down = rest:find("|d", 1, true) ~= nil
			r.was = rest:match("|%?([^|]*)")
			r.mark = rest:match("|m([^|]*)")
		end
		rows[#rows + 1], self.ids[r.id] = r, r
		on[spot] = on[spot] or {}
		on[spot][#on[spot] + 1] = r
	end
	self.rows, self.on = rows, on
	for _, key in ipairs({"stock", "marks", "labels"}) do
		self[key] = {}
		for k, v in pairs(h[key] or type(st[key]) == "table" and st[key] or {}) do
			self[key][k] = v
		end
	end
	self.lays = {}
	for by, l in pairs(type(st.own_laid) == "table" and st.own_laid or {}) do
		self.lays[by] = type(l) == "table" and l.piece and l or nil
	end
	-- (kept by 0.8.48: who laid which piece, no more)
	for by, id in pairs(type(st.laid) == "table" and st.laid or {}) do
		local r = self.ids[id]
		if r and r.was and not self.lays[by] then
			self.lays[by] = {piece = id, kind = r.k, from = r.was, to = r.spot}
		end
	end
	return rows
end

-- Who may see a piece's face: "all", a seat, or 0 (nobody). One only laid
-- (confirm) can be taken back: as where it came from
local function seen_by(b, r)
	local o = b:info(r.was or r.spot)
	if r.down or not o or o.seen == "nobody" then
		return 0
	end
	return o.seen == "owner" and o.seat or "all"
end

-- A piece as the rules see it. In a question (b.view: who asks) a face they
-- may not see is nil
function B:obj(r)
	local o, k = r.o or {}, self.kinds[r.k] or {faces = {}}
	r.o = o
	local s = self:info(r.spot) or {}
	o.id, o.kind, o.name, o.side = r.id, r.k, k.name, k.side or 0
	o.spot, o.x, o.y, o.seat = r.spot, s.x, s.y, s.seat or 0
	o.rot, o.tentative, o.from, o.mark = r.rot or 0, r.was ~= nil, r.was, r.mark
	local seen = seen_by(self, r)
	o.up = seen == "all"
	local f = (not self.view or seen == "all" or seen ~= 0 and
			seen == self:seat(self.view)) and r.face or 0
	o.face, o.rank, o.suit = k.faces[f], k.rank and k.rank[f], k.suit and k.suit[f]
	return o
end

local function row_of(b, p)
	b:index()
	if type(p) == "table" then
		p = p.id
	end
	if type(p) == "number" then
		return b.ids[p]
	end
	local l = type(p) == "string" and b.on[p]
	return l and l[#l] or nil
end
B.row = row_of

function B:full()
	return #self:index() >= MAX
end
-- Whether nothing lies on it: any piece of a fan or a heap, else its spot's top
function B:loose(p)
	local r = row_of(self, p)
	local o, l = self:info(r.spot), self.on[r.spot]
	return o ~= nil and (o.lay == "heap" or o.lay == "fan") or l[#l] == r
end

-- A supply's next piece, before it is one: {id = its spot's name, kind, spot}
local function supply(b, name)
	local o = type(name) == "string" and b.places[name]
	if not o or not o.supply then
		return nil
	end
	b:index()
	return (b.stock[name] or 1) > 0 and o or nil
end
function B:piece(p)
	local r = row_of(self, p)
	if r then
		return self:obj(r)
	end
	local o = supply(self, type(p) == "table" and p.id or p)
	local k = o and self.kinds[o.supply]
	return o and {id = o.name, kind = o.supply, name = k and k.name, side = k and k.side or 0,
		spot = o.name, seat = o.seat, rot = 0, up = true, supply = true} or nil
end
function B:at(x, y, seat)
	if y ~= nil then
		x = self:spot(x, y, seat)
	end
	return type(x) == "string" and self:piece(x) or nil
end
function B:all(spot)
	self:index()
	local l = {}
	for i, r in ipairs(self.on[spot] or {}) do
		l[i] = self:obj(r)
	end
	return l
end
-- [KIT_BOARD_LAID] The piece a player (by, or a seat's number) has laid and not yet
-- confirmed: on the spot it lies on, `from` where it came from; nil: none
function B:laid(who)
	self:index()
	for by, l in pairs(self.lays) do
		local r = (by == who or self:seat(by) == who) and self.ids[l.piece]
		if r and r.was then
			return self:obj(r)
		end
	end
end

-- ---- Acts: seen at once, told by on_act

local function out_of(b, r)
	for _, l in ipairs({b.rows, b.on[r.spot] or {}}) do
		for i = #l, 1, -1 do
			if l[i] == r then
				table.remove(l, i)
				break
			end
		end
	end
	b.ids[r.id], b.dirty = nil, true
end
-- (r on a spot's top, nobody told)
function B:put(r, to)
	if r.spot then
		out_of(self, r)
	end
	r.spot = to
	self.rows[#self.rows + 1], self.ids[r.id] = r, r
	self.on[to] = self.on[to] or {}
	table.insert(self.on[to], r)
	self.dirty = true
	if r.o then
		self:obj(r)
	end
end
local function check(b, what)
	if b.view then
		error(what .. ": not while asked what may be done (act on the board's outputs)", 3)
	end
	b:index()
end
local function piece_arg(b, p, what)
	local r = row_of(b, p)
	if not r then
		error(what .. ": no piece " .. tostring(type(p) == "table" and p.id or p), 3)
	end
	return r
end
local function tell(b, name, r, from, to, by)
	if not b.d.on_act then
		return
	end
	local a, z = b:info(from) or {}, b:info(to) or {}
	b.d.on_act(name, b:world(to), {piece = r.id, kind = r.k, from = from, to = to,
		x = z.x, y = z.y, from_x = a.x, from_y = a.y, seat = z.seat or 0}, by)
end
-- A piece laid no more, the marks for its player gone with it -> their by, its own_laid;
-- nil: it was not
local function drop(b, r)
	for by, l in pairs(b.lays) do
		if l.piece == r.id then
			b.lays[by] = nil
			return by, l
		end
	end
end

local function make(b, k, spot, face)
	if #b:index() >= MAX then
		error("a board has " .. MAX .. " pieces at most", 3)
	end
	local id = 0
	for _, r in ipairs(b.rows) do
		id = math.max(id, r.id)
	end
	local r = {id = id + 1, k = k, face = face or b:die(k)}
	b:put(r, spot)
	return r
end
-- A die's first face; nil: no die
function B:die(k)
	k = self.kinds[k]
	return k and k.die and (self.d.random and self.d.random(#k.faces) or 1) or nil
end
-- A piece or a supply's next onto a spot: its row, where it was; nil: none such
local function bring(b, p, to)
	local r = row_of(b, p)
	local from = r and r.spot
	if r then
		b:put(r, to)
		return r, from
	end
	local s = supply(b, type(p) == "table" and p.id or p)
	if s then
		r = make(b, s.supply, to)
		b.stock[s.name] = b.stock[s.name] and b.stock[s.name] - 1
		return r, s.name
	end
end

-- A new piece of a kind on a spot; face: one of the kind's words
function B:add(kind, spot, face)
	check(self, "add")
	local k = self.kinds[tostring(kind)]
	if not k or not self:info(spot) then
		error("add: no " .. (k and "spot " .. tostring(spot) or "kind " .. tostring(kind)), 2)
	end
	local n = nil
	for i, f in ipairs(k.faces) do
		n = n or f == face and i
	end
	if face ~= nil and not n then
		error("add: " .. tostring(kind) .. " has no face " .. tostring(face), 2)
	end
	local r = make(self, k.key, spot, n or nil)
	tell(self, "moved", r, spot, spot)
	return self:obj(r)
end

-- Onto a spot's top. One from a supply is made; one back on its supply is gone
function B:move(p, to)
	check(self, "move")
	local o = self:info(to)
	if not o then
		error("move: no spot " .. tostring(to), 2)
	end
	local r, from = bring(self, p, to)
	if not r then
		piece_arg(self, p, "move")
	end
	r.was = nil
	drop(self, r)
	tell(self, "moved", r, from, to)
	if o.supply == r.k then
		out_of(self, r)
		if self.stock[to] then
			self.stock[to] = self.stock[to] + 1
		end
		return nil
	end
	return self:obj(r)
end

-- Laid tentatively (confirm) by a player -> its row; unlay: back where it was. Their
-- rules hear of both (nothing new where it lay there already)
function B:lay(p, to, by)
	local r, from = bring(self, p, to)
	r.was = r.was or from
	local l = self.lays[by]
	if not l or l.piece ~= r.id or l.to ~= to then
		local who, was = drop(self, r)
		if who and who ~= by then -- (laid by another till now)
			tell(self, "unlaid", r, was.to, r.was, who)
		end
		self.lays[by] = {piece = r.id, kind = r.k, from = r.was, to = to}
		tell(self, "laid", r, r.was, to, by)
	end
	return r
end
-- One laid, as it was before (for a question, or its move) -> it, and what lays
-- it again
function B:before(r)
	local at, was = r.spot, r.was
	r.was = nil
	self:put(r, was)
	return self:obj(r), function()
		r.was = was
		self:put(r, at)
		self:obj(r)
	end
end
function B:unlay(r)
	local was, at, by = r.was, r.spot, drop(self, r)
	r.was = nil
	if (self:info(was) or {}).supply then
		out_of(self, r)
		if self.stock[was] then
			self.stock[was] = self.stock[was] + 1
		end
	else
		self:put(r, was)
	end
	if by then
		tell(self, "unlaid", r, at, was, by)
	end
end

-- Off the board, to taken_to if there is such a spot (one for each seat: that
-- of who took it)
function B:take(p, by)
	check(self, "take")
	local r = piece_arg(self, p, "take")
	local from, to = r.spot, self.p.taken_to or ""
	if not self:info(to) then
		to = to .. " " .. self:seat(by or self.d.by)
	end
	local o = self:info(to)
	r.was = nil
	local who, was = drop(self, r)
	if who then
		tell(self, "unlaid", r, was.to, was.from, who)
	end
	if o and to ~= from then
		self:put(r, to)
	else
		out_of(self, r)
	end
	tell(self, "taken", r, from, from)
	if o and o.supply == r.k then
		out_of(self, r)
		self.stock[to] = self.stock[to] and self.stock[to] + 1
	end
end

-- Into the kind its kind flips to, or its face up or down
function B:flip(p)
	check(self, "flip")
	local r = piece_arg(self, p, "flip")
	local k = self.kinds[r.k]
	if k and self.kinds[k.to or ""] then
		r.k = k.to
	else
		r.down = not r.down
	end
	self.dirty = true
	self:obj(r)
	tell(self, "flipped", r, r.spot, r.spot)
end

function B:rotate(p, degrees)
	check(self, "rotate")
	local r = piece_arg(self, p, "rotate")
	r.rot = math.floor((r.rot or 0) + (tonumber(degrees) or
			self.hex and 60 or 90) + 0.5) % 360
	self.dirty = true
	self:obj(r)
	tell(self, "rotated", r, r.spot, r.spot)
end

-- A mark all see, on a piece (or its id) or on a spot itself (its name): a colour
-- "#rrggbb" to light it in, or a word for the game's draw_face; nil: none.
-- [KIT_BOARD_LAID] by: only that player sees it, over what all see, and only while the
-- piece they laid lies where it does (none laid: nothing is done)
local function own(b, by, key)
	if type(by) ~= "string" then
		error((key == "labels" and "label" or "mark") .. ": for a player alone: their by", 3)
	end
	local l = b.lays[by] or {}
	l[key] = type(l[key]) == "table" and l[key] or {}
	return l[key]
end
function B:mark(p, mark, by)
	check(self, "mark")
	if mark ~= nil and (type(mark) ~= "string" or #mark > 32 or mark:find("[;|%c]")) then
		error("mark: a colour \"#rrggbb\" or a word of at most 32 letters, no ; nor |", 2)
	elseif type(p) ~= "string" then
		local r = piece_arg(self, p, "mark")
		if by ~= nil then
			own(self, by, "pieces")[tostring(r.id)] = mark
		else
			r.mark = mark
		end
	elseif self:info(p) then
		(by ~= nil and own(self, by, "marks") or self.marks)[p] = mark
	else
		error("mark: no spot " .. p, 2)
	end
	self.dirty = true
end
-- A few words all see (by: that player alone, as a mark) by a seat's own board or
-- hand; nil: none
function B:label(seat, text, by)
	check(self, "label")
	if type(seat) ~= "number" or seat % 1 ~= 0 or seat < 1 or seat > self.seats then
		error("label: a seat's number, 1 to " .. self.seats .. " (b:seat(by)), not " .. tostring(seat), 2)
	end
	local s, n = text ~= nil and tostring(text):gsub("%c", " ") or nil, 60
	while s and (s:byte(n + 1) or 0) >= 128 and s:byte(n + 1) < 192 do -- (no letter cut)
		n = n - 1
	end
	(by ~= nil and own(self, by, "labels") or self.labels)[tostring(seat)] = s and s:sub(1, n)
	self.dirty = true
end

-- hide_moves: from a seat's first move by hand till everyone is done, the others
-- see its own board and spots, and every supply's count, as they were (what lies on
-- a spot of nobody's is seen). b.hid: those seats, " 1 3 "
local function hides(b, seat)
	return b.hid ~= nil and b.hid:find(" " .. seat .. " ", 1, true) ~= nil
end
function B:hide(seat)
	self:index()
	if self.p.hide_moves and self.d.phase == "play" and seat > 0 and not hides(self, seat) then
		self.hid = (self.hid or " ") .. seat .. " "
	end
end
-- The rows (l: as they are) as everyone may see them, and what each hidden seat's
-- player does, {[by] = {pieces = rows, stock = their own supplies' true}}
local function views(b, l)
	local function seen(seat)
		local out, have = {}, {}
		local function add(s, id, spot, was)
			local at = (b:info(spot) or {}).seat or 0
			if (at ~= seat and hides(b, at)) == was and not have[id] then
				out[#out + 1], have[id] = s, true
			end
		end
		for i, r in ipairs(b.rows) do
			add(l[i], r.id, r.spot, false)
		end
		for s, id, spot in (b.d.state.pieces or ""):gmatch("((%d+)%a([^;|]*)[^;]*)") do
			add(s, tonumber(id), spot, true)
		end
		return table.concat(out, ";")
	end
	local view = {}
	for _, q in ipairs(b.d.seats or {}) do
		if hides(b, q.seat) then
			local stock = {}
			for name, n in pairs(b.stock) do
				stock[name] = (b.places[name] or {}).seat == q.seat and n or (b.d.state.stock or {})[name]
			end
			view[q.by] = {pieces = seen(q.seat), stock = stock}
		end
	end
	return seen(0), view
end

-- The faces dealt out anew among a spot's pieces: which of them has which is
-- known to nobody, though its id was seen
local function shuffle(b, spot)
	local l = b.on[spot] or {}
	for i = #l, 2, -1 do
		local j = b.d.random(i)
		local p, q = l[i], l[j]
		p.k, q.k, p.face, q.face = q.k, p.k, q.face, p.face
	end
	for _, r in ipairs(l) do
		if r.o then
			b:obj(r)
		end
	end
	b.dirty = true
end
function B:shuffle(spot)
	check(self, "shuffle")
	if not self:info(spot) then
		error("shuffle: no spot " .. tostring(spot), 2)
	end
	shuffle(self, spot)
	if self.d.on_act then
		self.d.on_act("shuffled", spot, spot)
	end
end

-- Where spot o is dealt from: that spot, or its seat's own of that name
local function source(b, from, o)
	return b:info(from) and from or b:info(from .. " " .. o.seat) and from .. " " .. o.seat
end

-- n from a spot's top to a spot, or to that of every seat ("hand"), one each in
-- turn; as many as there are. With no arguments what the kit/spots' deal says
function B:deal(from, to, n)
	check(self, "deal")
	if from == nil then
		local did = {}
		for _, o in ipairs(self.order) do
			if o.deal > 0 and not did[o.base] then
				did[o.base] = true
				self:deal(o.from, o.base, o.deal)
			end
		end
		return
	end
	from = tostring(from)
	local l = {}
	for _, o in ipairs(self.order) do
		l[#l + 1] = (o.name == to or o.base == to) and o or nil
	end
	l[1] = l[1] or self:info(to)
	for _, o in ipairs(l) do
		if not source(self, from, o) then
			error("deal: no spot " .. from, 2)
		end
	end
	if not l[1] then
		error("deal: no spot " .. tostring(to), 2)
	end
	n = math.min(MAX, tonumber(n) or 1)
	local most, short = 0, 0 -- (what the one who got most got)
	for i = 1, n do
		for _, o in ipairs(l) do
			if bring(self, source(self, from, o), o.name) then
				most = i
			else
				short = short + 1
			end
		end
	end
	if short > 0 and self.d.log then
		self.d.log(("deal: %s ran out: %d fewer to %s than asked for"):format(from, short, to))
	end
	if self.d.on_act then
		self.d.on_act("dealt", self:world(from), {from = from, to = to, n = most})
	end
end

-- Every die on a die's spot, at once: their faces, {"3", "5"} (the output's:
-- of those that all may see)
function B:roll(p)
	check(self, "roll")
	local r, faces, open = piece_arg(self, p, "roll"), {}, {}
	for _, q in ipairs(self.on[r.spot]) do
		if (self.kinds[q.k] or {}).die then
			q.face, q.n = self:die(q.k), (q.n or 0) % 99 + 1
			faces[#faces + 1] = self:obj(q).face
			open[#open + 1] = q.o.up and q.o.face or nil
		end
	end
	self.dirty = true
	if self.d.on_act and faces[1] then
		self.d.on_act("rolled", table.concat(open, " "), {spot = r.spot, faces = faces})
	end
	return faces
end

-- The pieces as setup and the spots' holds have them, and dealt once a game is
-- on. (random: none, as a client shows a stopped game: nothing shuffled)
function B:start()
	self.rows, self.on, self.ids, self.stock, self.dirty = {}, {}, {}, {}, true
	self.marks, self.labels, self.lays, self.hid = {}, {}, {}, nil
	local id = 0
	local function put(k, spot, face)
		if not self.kinds[k] then
			wrong(self, "no kind has the key " .. k .. " (setup, a kit/spot's holds)")
		elseif id >= MAX then
			wrong(self, "over " .. MAX .. " pieces: the rest are left out")
		else
			id = id + 1
			self:put({id = id, k = k, face = face or self:die(k)}, spot)
		end
	end
	for s = 1, self.p.each_seat and self.seats or 1 do
		for y, r in ipairs(self.shape.rows) do
			for _, c in ipairs(r.put) do
				local i, j = row_xy(self, c[1], y)
				put(c[2], self:spot(i, j, s))
			end
		end
	end
	local to = self.p.taken_to or ""
	if to ~= "" and not self.places[to] and not self.places[to .. " 1"] then
		wrong(self, "taken_to: no kit/spot here is named \"" .. to .. "\"")
	end
	for _, o in ipairs(self.order) do
		if o.seen == "owner" and self.d.phase == nil then
			wrong(self, o.base .. ": only its owner sees it, and nobody has a seat: no kit/table " ..
					"on the board's entity")
		end
		if o.deal > 0 and not source(self, o.from, o) then
			wrong(self, o.base .. ": deal_from: no kit/spot here is named \"" .. o.from .. "\"")
			o.deal = 0
		end
		if o.supply then
			self.stock[o.name] = tonumber(o.n)
			if not self.kinds[o.supply] then
				wrong(self, "no kind has the key " .. o.supply .. " (setup, a kit/spot's holds)")
			end
		end
		for k in o.holds:gmatch("%a") do
			local faces = self.kinds[k] and not self.kinds[k].die and self.kinds[k].faces or {}
			for i = 1, math.max(1, #faces) do
				put(k, o.name, faces[i] and i)
			end
		end
		if o.seen ~= "all" and self.d.random then
			shuffle(self, o.name)
		end
	end
	if self.d.random and (self.d.phase == nil or self.d.phase == "play") then
		self:deal()
	end
end

-- What changed, as the states to set (nil: nothing did)
function B:save()
	if not self.dirty then
		return nil
	end
	self.dirty = false
	local l, faces, mine = {}, {}, {}
	for i, r in ipairs(self:index()) do
		local s = r.id .. r.k .. r.spot
		if r.face then
			local seen = seen_by(self, r)
			if seen == "all" then
				s = s .. "|f" .. r.face
			else
				faces[tostring(r.id)] = r.face
				for _, q in ipairs(seen ~= 0 and self.d.seats or {}) do
					if q.seat == seen then
						mine[q.by] = mine[q.by] or {}
						mine[q.by][tostring(r.id)] = r.face
					end
				end
			end
		end
		if r.rot and r.rot ~= 0 then
			s = s .. "|t" .. r.rot
		end
		if r.n then
			s = s .. "|r" .. r.n
		end
		if r.down then
			s = s .. "|d"
		end
		if r.mark then
			s = s .. "|m" .. r.mark
		end
		if r.was then
			s = s .. "|?" .. r.was
		end
		l[i] = s
	end
	local all = table.concat(l, ";")
	local pieces, view, laid = all, {}, {}
	for by, q in pairs(self.lays) do
		laid[by] = q.piece
	end
	if self.hid then
		pieces, view = views(self, l)
	end
	return {pieces = pieces, faces = faces, mine = mine, marks = self.marks, labels = self.labels,
		stock = self.hid and self.d.state.stock or self.stock, view = view, own_laid = self.lays, laid = laid,
		hidden = self.hid and {pieces = all, seats = self.hid, stock = self.stock} or {}}
end

return L
-- vim: set noet ts=4 sw=4:
