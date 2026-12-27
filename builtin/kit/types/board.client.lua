-- [KIT_PIECES] kit/board drawn and played: its cells, its pieces (copies of
-- their kinds' looks), the spots a picked piece may go to. A tap picks a piece
-- and one on a spot moves it there, or it is dragged; the wish goes to the
-- server (types/board.lua), shown done at once and taken back if refused.
-- Frames are asked for only while something moves.
-- **Two layouts**: everything where the server has it (B:place: a board for each
-- seat in a ring, each before its seat), or, for a player with no body
-- (kit/controls' body false) and turn_to_me on, this player's own: the board
-- turned to their seat, or their own board large and near, the others' small
-- beyond it (a tall screen) or beside it (a wide one)
local kit = require("buildat/module/kit")
local magic = require("buildat/extension/urho3d")
local K = kit.internal
local L = K.board_lib
local V3 = magic.Vector3
local MOVE, WAIT, SMALL = 0.35, 1.5, 0.5 -- s a move takes, s a wish is shown, the others' size
local GOOD, PICK, LAST = "#48b070", "#f4d060", "#d8c468"
local TOUCH = buildat.get_env("BUILDAT_TOUCH") == "1"
-- How a die is turned with each of its six faces up
local SIDES = {{0, 0, 0}, {90, 0, 0}, {0, 0, 90}, {0, 0, -90}, {-90, 0, 0}, {180, 0, 0}}

local function live(e)
	return K.board_live() and e.state.pieces ~= nil
end

-- "#rrggbb" mixed with another, k of it
local function mix(a, b, k)
	local r = "#"
	for i = 2, 6, 2 do
		local x, y = tonumber(a:sub(i, i + 1), 16) or 128, tonumber(b:sub(i, i + 1), 16) or 128
		r = r .. string.format("%02x", math.floor(x + (y - x) * k + 0.5))
	end
	return r
end

local function is_color(s)
	return type(s) == "string" and s:match("^#%x%x%x%x%x%x$") ~= nil
end

local function colors(e)
	local l = {}
	for c in tostring(e.params.squares or ""):gmatch("#%x%x%x%x%x%x") do
		l[#l + 1] = c
	end
	return l
end

-- The seat this player has at the board's kit/table; 0: none
local function my_seat(e)
	return e.b:seat("player:" .. tostring(e.you))
end

-- The words by a seat's own board or hand: whose it is (not by one's own, nor
-- where all stand round the table), with each_seat how many they have in hand, and
-- the rules' b:label; how many lines
local function words(e, seat)
	local b, n = e.b, nil
	local name = e.own and seat ~= my_seat(e) and b:name(seat) or nil
	name = name ~= "seat " .. seat and name or nil
	for spot in pairs(name and b.p.each_seat and e.fans or {}) do
		n = b:info(spot).seat == seat and (n or 0) + #(b.on[spot] or {}) or n
	end
	name = n and name .. ": " .. n or name
	local label = e.b.labels[tostring(seat)]
	return name, label, (name and 1 or 0) + (label and 1 or 0)
end

-- ---- Where things are drawn

-- A board area's place: x, z, its turn and its size (seat 0: the only one)
local function area(e, seat)
	local a = e.areas[seat]
	if a then
		return a[1], a[2], a[3], a[4]
	end
	return 0, 0, e.turn, 1
end

-- A spot's: x, z, its turn, its size
local function spot_at(e, name)
	local b, o, f = e.b, e.b:info(name), e.fans[name]
	if f then
		return f.x, f.z, 0, 1
	end
	if not o then
		return nil
	end
	if b.p.each_seat and o.seat > 0 and (o.x or o.each) then
		local x, z = b:place(name, true)
		local ax, az, a, s = area(e, o.seat)
		x, z = L.turned(x * s, z * s, a)
		return ax + x, az + z, a, s
	end
	local x, z, a = b:place(name)
	if o.look and not o.each then
		return x, z, a, 1 -- (a tray's own look stands where it was placed: with it)
	end
	x, z = L.turned(x, z, e.turn)
	return x, z, a + e.turn, 1
end

-- The size of a kit/spot's mat, across and deep
local function mat(e, o)
	local c, f = e.b.cell, e.fans[o.name]
	if f then
		return f.w, f.d
	elseif o.lay == "heap" or o.lay == "fan" then
		return (o.lay == "fan" and 3.2 or 2.2) * c, (o.lay == "fan" and 1.2 or 2.2) * c
	end
	return c * 0.94, c * ((o.supply or o.lay == "pile") and 1.3 or 0.94)
end

local function hand_rows(e, n)
	return math.max(1, math.min(3, math.ceil(n / (e.ratio < 1 and 5 or 14))))
end

-- The hands in a client's own layout: one's own along the bottom of what is
-- framed (q), its cards as large as a finger, in up to three rows; the others'
-- small along the top, whose and how many in words
local function hands(e, q, box)
	local b, g, own, others = e.b, 0.25 * e.b.cell, {}, {}
	local each = b.p.each_seat -- (whose and the label: by their boards)
	for _, o in ipairs(b.order) do
		if o.lay == "fan" and o.seat > 0 then
			local l = o.seat == my_seat(e) and own or others
			l[#l + 1] = o
		end
	end
	local tall, xm, z0, z1 = e.ratio < 1, (q[1] + q[3]) / 2, q[2], q[4]
	local W = math.max(q[3] - q[1], tall and 4.6 * b.cell or
			math.min(e.ratio, 2) * (1.2 * (z1 - z0) + 1.8 * b.cell))
	local cw = tall and W / 4.6 or math.max(b.cell, 0.2 * (z1 - z0))
	for _, o in ipairs(own) do
		local n = #(b.on[o.name] or {})
		local rows = hand_rows(e, n)
		local d = 1.5 * cw * (1 + 0.55 * (rows - 1))
		z0 = z0 - g - d
		e.fans[o.name] = {x = xm, z = z0 + d / 2, w = W, d = d, cw = cw, rows = rows}
		box(xm - W / 2, z0, xm + W / 2, z0 + d)
		if not each and select(3, words(e, o.seat)) > 0 and not e.notes[o.seat] then
			e.notes[o.seat] = {x = xm, z = z0, a = 0, w = W, line = 0.06 * W}
			z0 = z0 - 0.06 * W
			box(xm - W / 2, z0, xm + W / 2, z0)
		end
	end
	local per = tall and 4 or 8
	for i, o in ipairs(others) do
		local row, m = math.floor((i - 1) / per), math.min(per, #others)
		local w = W / math.max(3, m)
		local cs = math.min(0.55 * cw, w / 2.4)
		local d = 1.5 * cs
		local x, z = xm + ((i - 1) % per - (m - 1) / 2) * w, z1 + g + (row + 0.5) * d + row * 0.11 * W
		e.fans[o.name] = {x = x, z = z, w = w * 0.92, d = d, cw = cs, rows = 1,
			name = not each and b:name(o.seat) or nil, size = 0.05 * W}
		box(x - w / 2, z - d / 2, x + w / 2, z + d / 2 + 0.085 * W)
	end
end

local function lay_out(e)
	local b, p = e.b, e.b.p
	local own = p.turn_to_me ~= false and K.no_body()
	local seat = my_seat(e)
	e.own, e.areas, e.turn, e.fans, e.notes = own, {}, 0, {}, {}
	-- (piles and hands alone have no sides)
	local sided = b.shape.w > 0
	for _, o in ipairs(b.order) do
		sided = sided or o.each and o.lay ~= "fan"
	end
	if own and sided and not p.each_seat and seat > 0 then
		e.turn = -b:angle(seat, true)
	end
	local q = nil -- (what the view frames)
	local function box(x0, z0, x1, z1)
		q = q or {x0, z0, x1, z1}
		q[1], q[2] = math.min(q[1], x0), math.min(q[2], z0)
		q[3], q[4] = math.max(q[3], x1), math.max(q[4], z1)
	end
	local function spots()
		for _, o in ipairs(b.order) do
			if not (p.each_seat and o.each) and not (own and o.lay == "fan" and o.seat > 0) then
				local x, z, a = spot_at(e, o.name)
				local w, d = mat(e, o)
				if a % 180 > 45 and a % 180 < 135 then
					w, d = d, w
				end
				box(x - w / 2, z - d / 2, x + w / 2, z + d / 2)
			end
		end
	end
	local g = b.cell * 0.4
	-- (on a tall screen one's own board of the ring alone is framed, with
	-- nobody's spots)
	local alone = p.each_seat and not own and e.ratio < 1 and seat > 0
	if not p.each_seat then
		if b.shape.w > 0 then
			local w, d = b:half()
			if e.turn % 180 ~= 0 then
				w, d = d, w
			end
			box(-w, -d, w, d)
		end
		spots()
	elseif not own then
		for s = 1, b.seats do
			local a, u = b:angle(s), b:extent()
			local far, k = b:ring()
			local x, z = L.turned(0, -far, a)
			e.areas[s] = {x, z, a, k}
			local r = k * math.max(-u[1], -u[2], u[3], u[4])
			if not alone or s == seat then
				box(x - r, z - r, x + r, z + r)
			end
			local nx, nz, w = L.turned(k * (u[1] + u[3]) / 2, k * u[2], a)
			w = k * (u[3] - u[1])
			e.notes[s] = {x = x + nx, z = z + nz, a = a, w = w, line = 0.068 * w}
		end
		spots()
	else
		local mine = seat > 0 and seat or 1
		local u = b:extent()
		local uw, ud = u[3] - u[1], u[4] - u[2]
		local line = 0.068 * uw
		-- (nobody's spots where they are, one's own board there or before them)
		spots()
		local z = 0
		if q and q[1] < u[3] and q[3] > u[1] and q[2] < u[4] and q[4] > u[2] then
			z = q[2] - g - u[4]
		end
		e.areas[mine] = {0, z, 0, 1}
		e.notes[mine] = {x = (u[1] + u[3]) / 2, z = z + u[2], a = 0, w = uw, line = line}
		box(u[1], z + u[2] - select(3, words(e, mine)) * line, u[3], z + u[4])
		-- (the others' in rows as long as what is there beyond it, or beside it in
		-- columns; h: what the words under one take)
		local tall, n, k, h = e.ratio < 1, b.seats - 1, 0, 0
		for s = 1, b.seats do
			h = s ~= mine and math.max(h, select(3, words(e, s)) * line) or h
		end
		local len = tall and q[3] - q[1] or q[4] - q[2]
		-- (two side by side on a tall screen, if there are)
		local small = tall and n > 1 and math.min(SMALL, (len - g) / 2 / uw) or SMALL
		local per = math.max(1, math.floor((len + g) / (uw * small + g) + 1e-6))
		-- (a wide one: as many in a column as leave the whole the largest)
		local best = 1e9
		for m = 1, tall and 0 or n do
			local s = math.max(0.36, math.min(SMALL, ((len + g) / m - g - h) / ud))
			local size = math.max((q[3] - q[1] + math.ceil(n / m) * (uw * s + g)) / e.ratio, len,
					m * (ud * s + h + g) - g)
			if size < best * 0.999 then
				best, per, small = size, m, s
			end
		end
		local w, d = uw * small, ud * small + h
		local mx, mz = (u[1] + u[3]) / 2 * small, (u[2] + u[4]) / 2 * small - h / 2
		local x1, z1, xm = q[3], q[4], (q[1] + q[3]) / 2
		for i = 1, n do
			local s = (mine + i - 1) % b.seats + 1
			local row, at = math.floor(k / per), k % per
			local x, z
			if tall then
				local m = math.min(per, n - row * per)
				x = xm + (at - (m - 1) / 2) * (w + g)
				z = z1 + g + d / 2 + row * (d + g)
			else
				x = x1 + g + w / 2 + row * (w + g)
				z = z1 - d / 2 - at * (d + g)
			end
			k = k + 1
			e.areas[s] = {x - mx, z - mz, 0, small}
			e.notes[s] = {x = x, z = z - d / 2 + h, a = 0, w = w, line = line}
			box(x - w / 2, z - d / 2, x + w / 2, z + d / 2)
		end
	end
	for _, o in ipairs(own and {} or b.order) do -- (the label by each one's hand)
		if o.lay == "fan" and o.seat > 0 and not e.notes[o.seat] then
			local x, z, a = spot_at(e, o.name)
			local w, d = mat(e, o)
			local dx, dz = L.turned(0, d / 2 + 0.3 * b.cell, a)
			e.notes[o.seat] = {x = x + dx, z = z + dz, a = a, w = w, line = 0.068 * w}
		end
	end
	q = q or {-1, -1, 1, 1}
	local look = K.board_look(e.id)
	if look and not (own and p.each_seat) and not alone then
		box(look.off[1] - look.size[1] / 2, look.off[3] - look.size[3] / 2,
				look.off[1] + look.size[1] / 2, look.off[3] + look.size[3] / 2)
	end
	if own then
		hands(e, q, box)
	end
	e.box = q
	e:frame_box({q[1], e.h - 0.05, q[2], q[3], e.h + (b.order[1] and 0.7 or 0.3) * b.cell, q[4]})
	-- (bursts where the server has a spot go to where it is here)
	K.board_warps[e.id] = own and (e.turn ~= 0 or p.each_seat) and function(at)
		local l = e.node.worldTransform:Inverse() * V3(at[1], at[2], at[3])
		for _, name in ipairs(b:spots()) do
			local x, z = b:place(name)
			if math.abs(x - l.x) < 0.05 * b.cell and math.abs(z - l.z) < 0.05 * b.cell and
					math.abs(l.y) < 4 then
				x, z = spot_at(e, name)
				l = e.node.worldTransform * V3(x, l.y, z)
				return {l.x, l.y, l.z}
			end
		end
	end or nil
end

-- ---- The board

local function rect(x, z, w, d, y, c)
	return {pts = {{x - w / 2, z - d / 2}, {x + w / 2, z - d / 2}, {x + w / 2, z + d / 2},
		{x - w / 2, z + d / 2}}, y = y, color = c}
end
local function frame(l, x, z, w, d, t, y, c)
	l[#l + 1] = rect(x, z - d / 2 + t / 2, w, t, y, c)
	l[#l + 1] = rect(x, z + d / 2 - t / 2, w, t, y, c)
	l[#l + 1] = rect(x - w / 2 + t / 2, z, t, d - 2 * t, y, c)
	l[#l + 1] = rect(x + w / 2 - t / 2, z, t, d - 2 * t, y, c)
end
local function cell_shape(b, x, z, size, y, c)
	if b.hex then
		return {at = {x, z}, r = size * b.cell / math.sqrt(3), sides = 6, angle = b.flat and 0 or 30,
			y = y, color = c}
	end
	return rect(x, z, size * b.cell, size * b.cell, y, c)
end

local function draw_board(e)
	local b, p, col = e.b, e.b.p, colors(e)
	local cells = {}
	local dark = col[2] or col[1] and mix(col[1], "#000000", 0.35) or "#604830"
	if col[1] then
		local hex = b.hex
		if not hex and b.shape.w > 0 and b.p.setup:find("_", 1, true) == nil then
			cells[1] = rect(0, 0, (b.shape.w + 0.12) * b.cell, (b.shape.h + 0.12) * b.cell, 0.002,
					mix(dark, "#000000", 0.3))
		end
		for y, r in ipairs(b.shape.rows) do
			for x = 1, r.n do
				if not r.holes[x] then
					local cx, cz = b:cell_at(b.flat and y or x, b.flat and x or y)
					if hex then
						cells[#cells + 1] = cell_shape(b, cx, cz, 1.06, 0.004, dark)
						cells[#cells + 1] = cell_shape(b, cx, cz, 0.94, 0.006, col[1])
					else
						cells[#cells + 1] = cell_shape(b, cx, cz, col[2] and 1 or 0.95, 0.004,
								col[2] and (x + y) % 2 == 0 and col[2] or col[1])
					end
				end
			end
		end
	end
	for _, n in ipairs(e.grounds or {}) do
		n:Remove()
	end
	e.grounds = {}
	local function ground(x, z, a, s, list)
		local n = e.top:CreateChild("cells")
		n.position, n.rotation, n.scale = V3(x, 0, z), magic.Quaternion(0, a, 0), V3(s, 1, s)
		kit.shapes(n, list, {lit = true})
		e.grounds[#e.grounds + 1] = n
	end
	for s = p.each_seat and 1 or 0, p.each_seat and b.seats or 0 do
		local x, z, a, k = area(e, s)
		if #cells > 0 then
			ground(x, z, a, k, cells)
		end
	end
	-- (a kit/spot with no look of its own: a frame where it is)
	local looks = {}
	for _, k in ipairs(e.kids) do
		looks[k.id] = k.look
	end
	for _, o in ipairs(b.order) do
		if not looks[o.id] and not e.fans[o.name] then
			local l, x, z, a, s = {}, spot_at(e, o.name)
			local w, d = mat(e, o)
			frame(l, 0, o.supply and -0.18 * b.cell or 0, w, d, 0.05 * b.cell, 0.004, dark)
			ground(x, z, a, s, l)
		end
	end
end

-- ---- The pieces

-- Where the i-th of n pieces on a spot is, over it: dx, y, dz, its size
local function in_spot(e, q, o, i, n)
	local b, h, r = e.b, q.hi - q.lo, math.max(q.hw, q.hd)
	if o.lay == "fan" then
		local f = e.fans[o.name] or {w = 3.2 * b.cell, rows = 1}
		local s = f.cw and math.min(f.cw / (2 * q.hw), 1.5 * f.cw / (2 * q.hd)) or 1
		local w, d, per = 2 * q.hw * s, 2 * q.hd * s, math.ceil(n / f.rows)
		local row, at = math.floor((i - 1) / per), (i - 1) % per
		local m = math.min(per, n - row * per)
		return (at - (m - 1) / 2) * math.min(1.05 * w, (f.w - w) / math.max(1, m - 1)),
				0.012 * i * s, ((f.rows - 1) / 2 - row) * 0.55 * d, s
	elseif o.lay == "heap" then
		local step = 0.52 * b.cell
		local k = (i - 1) % 16
		-- (dice, always as many: in the middle)
		local w, d = q.die and math.min(n, 4) or 4, q.die and math.min(4, math.ceil(n / 4)) or 4
		return (k % 4 - (w - 1) / 2) * step, math.floor((i - 1) / 16) * h * 0.6,
				((d - 1) / 2 - math.floor(k / 4)) * step, math.min(0.6, 0.24 * b.cell / math.max(r, 0.01))
	end
	return 0, (i - 1) * math.min(h, 0.7 * b.cell / n), 0, 1
end

-- Face i of kind k on the side of piece q that is up when it is turned by rot: a
-- game's own drawing of it, a playing card's, or its word
local function draw_face(e, q, k, i, rot)
	local side, word, c = q.spin:CreateChild("face"), k.faces[i], tostring(q.col or "#808080")
	side.rotation = magic.Quaternion(-rot[1], 0, -rot[3])
	local n, r = side:CreateChild("top"), math.min(q.hw, q.hd)
	n.position = V3(0, (q.hi - q.lo) / 2 + 0.005, 0)
	if K.board_face(e.id, word, n, k.name, q.mark) then
		return side
	end
	local lum = (tonumber(c:sub(2, 3), 16) or 128) * 0.3 + (tonumber(c:sub(4, 5), 16) or 128) * 0.6 +
			(tonumber(c:sub(6, 7), 16) or 128) * 0.1
	local ink, suit = lum > 110 and "#202020" or "#f4f4f4", k.suit[i]
	if suit then
		ink = (suit == "♥" or suit == "♦") and "#c02828" or ink
		for j, w in ipairs({k.rank[i], suit}) do
			kit.text(n, w, {at = {-0.9 * q.hw, 0, q.hd - (0.06 + 0.52 * (j - 1)) * q.hw}, size = 0.64 * q.hw,
				align = "left", valign = "top", color = ink})
		end
		kit.text(n, suit, {at = {0.3 * q.hw, 0, -0.4 * q.hd}, size = 1.4 * q.hw, color = ink})
	else
		kit.text(n, word, {size = math.min(1.1 * r, 2.8 * r / #word), color = ink})
		q.turns = true -- (a word is upright to who looks)
	end
	q.card = suit ~= nil
	return side
end

local function undraw(q)
	for i, n in pairs(q.drawn) do
		n:Remove()
		q.drawn[i] = nil
	end
end

-- What a piece shows: r's face if this client knows it, else its back; a die
-- tumbles to it
local function show(e, q, r, k, slow)
	local i = k.faces[r.face] and r.face or nil
	local over = r.down or k.faces[1] ~= nil and not i
	local six = k.die and #k.faces == 6
	-- (under others on a pile: not drawn)
	local want = not over and not r.under and (six and "die" or i) or nil
	local yaw = (e.view - q.a) % 360
	if r.mark ~= q.mark then -- (a colour: its look again under it, a little wider)
		q.mark, q.want = r.mark, nil
		undraw(q)
		if q.rim then
			q.rim:Remove()
			q.rim = nil
		end
		if is_color(q.mark) then
			q.rim = select(6, K.board_copy(k.id, q.node, kit.material(q.mark)))
			q.rim.position, q.rim.scale = V3(0, 0.8 * q.lo, 0), V3(1.16, 0.2, 1.16)
		end
	end
	if want ~= q.want and (want or not slow) then
		undraw(q)
		for j = 1, not want and 0 or six and 6 or 1 do
			q.drawn[j] = draw_face(e, q, k, six and j or i, six and SIDES[j] or SIDES[1])
		end
	end
	q.want = want
	for _, n in ipairs(not six and (q.turns or q.card) and q.drawn or {}) do
		n.rotation = magic.Quaternion(0, q.turns and yaw or yaw > 90 and yaw < 270 and 180 or 0, 0)
	end
	local key = tostring(over) .. ":" .. (six and i .. ":" .. yaw or "")
	if key == q.key and r.n == q.n then
		return
	end
	local to = over and magic.Quaternion(0, 0, 180) or six and magic.Quaternion(0, yaw, 0) *
			magic.Quaternion(unpack(SIDES[i])) or magic.Quaternion(0, 0, 0)
	q.rolled = slow and q.key and r.n ~= q.n
	if slow and q.key then
		q.t0, q.t1, q.tk = q.turned, to, q.late
		e.moving[q] = true
	else
		q.t0, q.turned, q.spin.rotation = nil, to, to
	end
	q.key, q.n = key, r.n
end

-- A piece to a place; at once, or eased from where it is
local function send(e, q, x, y, z, a, s, slow)
	if q.x == x and q.y == y and q.z == z and q.a == a and q.s == s then
		return
	end
	q.x, q.y, q.z, q.a, q.s = x, y, z, a, s
	if slow and q.at then
		local f = q.at
		q.from, q.k = {f[1], f[2], f[3], f[4], f[5]}, q.late
		local d = math.sqrt((x - f[1]) ^ 2 + (z - f[3]) ^ 2)
		-- (one in the hand comes down with no arc)
		q.arc = q.held and 0 or d > 0.3 * e.b.cell and math.min(1.2 * e.b.cell, 0.35 * e.b.cell + 0.1 * d) or 0
		e.moving[q] = true
	else
		q.from = nil
		q.at = {x, y, z, a, s}
		q.node.position, q.node.rotation, q.node.scale = V3(x, y, z), magic.Quaternion(0, a, 0),
				V3(s, s, s)
		e.moving[q] = nil
	end
end

-- (each eased from 0 to 1, below 0 not begun)
local function ease(k)
	k = math.max(0, k)
	return k * k * (3 - 2 * k)
end
local function step(e, dt)
	dt = math.min(dt, 0.1)
	for q in pairs(e.moving) do
		if q.from then
			q.k = math.min(1, q.k + dt / MOVE)
			local k, f, a = ease(q.k), q.from, q.at
			-- (the short way round)
			local da = (q.a - f[4] + 180) % 360 - 180
			a[1], a[3] = f[1] + (q.x - f[1]) * k, f[3] + (q.z - f[3]) * k
			a[2] = f[2] + (q.y - f[2]) * k + q.arc * 4 * k * (1 - k)
			a[4], a[5] = f[4] + da * k, f[5] + (q.s - f[5]) * k
			q.node.position = V3(a[1], a[2], a[3])
			q.node.rotation = magic.Quaternion(0, a[4], 0)
			q.node.scale = V3(a[5], a[5], a[5])
			if q.k >= 1 then
				q.from, a[4] = nil, q.a
			end
		end
		if q.t0 then -- (turned over in the air, a die tumbling to its face)
			q.tk = math.min(1, q.tk + dt / (q.rolled and 0.9 or MOVE))
			local k = ease(q.tk)
			q.turned = q.t0:Slerp(q.t1, k)
			q.spin.rotation = q.rolled and magic.Quaternion(720 * (1 - k), V3(1, 0.3, 0.6)) * q.turned or
					q.turned
			q.spin.position = V3(0, q.mid + 4 * k * (1 - k) * q.hw * (q.rolled and 3 or 1), 0)
			q.t0 = q.tk < 1 and q.t0 or nil
		end
		if not q.from and not q.t0 then
			e.moving[q] = nil
			if q.gone then
				q.node:Remove()
			elseif not q.want then -- (its face, now under it)
				undraw(q)
			end
		end
	end
	return next(e.moving) ~= nil
end

local function make(e, k)
	local n = e.top:CreateChild("piece")
	local q = {node = n, spin = n:CreateChild("spin"), kind = k.key, die = k.die,
		upright = k.upright, late = 0, mid = 0, drawn = {}}
	local look
	q.lo, q.hi, q.hw, q.hd, q.col, look = K.board_copy(k.id, q.spin)
	q.mid = (q.lo + q.hi) / 2
	q.spin.position, look.position = V3(0, q.mid, 0), V3(0, -q.mid, 0)
	if tostring(k.back):match("^#%x%x%x%x%x%x$") then
		-- (its look again, a little smaller, flat under it)
		local _, _, _, _, _, n = K.board_copy(k.id, q.spin, kit.material(k.back))
		n.position, n.scale = V3(0, (q.lo - q.hi) / 2 - 0.001 - 0.2 * q.lo, 0), V3(0.94, 0.2, 0.96)
	end
	return q
end

-- Where piece q is drawn, the i-th of n on a spot
local function target(e, q, name, i, n, rot)
	local x, z, a, s = spot_at(e, name)
	local o = e.b:info(name)
	local dx, y, dz, k = in_spot(e, q, o, i, n)
	local up = q.id ~= nil and e.pick == q.id and 0.18 * e.b.cell or 0
	if up > 0 and o.lay == "fan" then
		up, dz = 0, dz + 0.3 * q.hd * k
	end
	dx, dz = L.turned(dx * s, dz * s, a)
	s = s * k
	return x + dx, (y - q.lo) * s + 0.01 + up, z + dz, (q.upright and e.view or a) + (rot or 0), s
end

local function drop_supply(h)
	for i = 1, 3 do
		if h[i] then
			h[i].node:Remove()
		end
	end
	if h.text then
		h.text:Remove()
	end
end

-- Words beside a spot (h keeps them), made anew when they or their place change
local function note(e, h, str, x, z, size, color)
	local key = tostring(str) .. ":" .. x .. ":" .. z .. ":" .. size .. tostring(color)
	if key == h.note then
		return
	end
	h.note = key
	if h.text then
		h.text:Remove()
		h.text = nil
	end
	if str then
		h.text = kit.text(e.top, str, {at = {x, 0.02, z}, size = size, color = color or "#f4f4f4"})
		h.text.rotation = magic.Quaternion(90, e.view, 0)
	end
end

-- Every piece to where the state has it (now: at once)
local function place(e, now)
	local b = e.b
	local seen, rows, late = {}, {}, 0
	-- (one's own hand in the order of its faces)
	for name in pairs(e.fans) do
		local l = {}
		for i, r in ipairs(b.on[name] or {}) do
			l[i] = r
		end
		table.sort(l, function(p, q)
			local f, g = e.faces[p.id] or 0, e.faces[q.id] or 0
			return f < g or f == g and p.id < q.id
		end)
		rows[name] = l
	end
	for _, r in ipairs(b:index()) do
		local k = b.kinds[r.k]
		if k and b:info(r.spot) then -- (its kind gone: not drawn)
			local q, new = e.P[r.id], nil
			if q and q.kind ~= r.k then -- (a man now a king)
				new = make(e, k)
				new.at = q.at
				q.node:Remove()
				e.moving[q] = nil
				q = new
			elseif not q then
				q = make(e, k)
				new = q
				for _, o in ipairs(not now and b.order or {}) do
					if o.supply == r.k and not q.at then
						local x, z, a, s = spot_at(e, o.name)
						q.at = {x, 0.3 * b.cell, z, a, s}
					end
				end
			end
			q.id, e.P[r.id], seen[r.id], q.late = r.id, q, true, 0
			if q.spot ~= r.spot then -- (several at once: one after another)
				q.late, late = -0.1 * late, late + 1
			end
			local on = rows[r.spot] or b.on[r.spot]
			local i = 1
			while on[i] ~= r do
				i = i + 1
			end
			-- (one made anew in the hand or on its way, its kind another: to its spot)
			if not q.a or e.held ~= r.id and not (e.wait and e.wait.id == r.id) then
				local x, y, z, a, s = target(e, q, r.spot, i, #on, r.rot)
				send(e, q, x, y, z, a, s, not now)
				q.held = nil
			end
			local o = b:info(r.spot)
			local lay = o.lay
			q.spot, q.was, q.i, q.lay = r.spot, r.was, i, lay
			q.top = i == #on or lay == "heap" or lay == "fan"
			local from = r.was and b:info(r.was) or o -- (one only laid: as there)
			show(e, q, {down = r.down, mark = r.mark, face = e.faces[r.id] or from.seen == "all" and r.face, n = r.n,
				under = lay == "pile" and i < #on - 1}, k, not now)
			if not q.want and not e.moving[q] then
				undraw(q)
			end
		end
	end
	for id, q in pairs(e.P) do
		if not seen[id] then
			e.P[id] = nil
			if now or not q.at then
				q.node:Remove()
				e.moving[q] = nil
			else
				q.gone = true
				send(e, q, q.x, q.y, q.z, q.a, 0.01, true)
			end
		end
	end
	-- The supplies: some of theirs, and how many are left
	for name, h in pairs(e.S) do
		local o = b.places[name]
		if not o or not o.supply or not b.kinds[o.supply] then
			drop_supply(h)
			e.S[name] = nil
		end
	end
	for _, o in ipairs(b.order) do
		if o.supply and b.kinds[o.supply] then
			local h, left = e.S[o.name], b.stock[o.name]
			local n = math.min(3, left or 3)
			if not h then
				h = {}
				e.S[o.name] = h
			end
			for i = n + 1, 3 do
				if h[i] then
					h[i].node:Remove()
					h[i] = nil
				end
			end
			local x, z, a, s = spot_at(e, o.name)
			for i = 1, n do
				local q = h[i] or make(e, b.kinds[o.supply])
				h[i] = q
				local d = ({{-0.16, 0.1}, {0.18, 0.06}, {0.01, 0}})[i]
				local dx, dz = L.turned(d[1] * b.cell * s, d[2] * b.cell * s, a)
				local up = e.pick == o.name and i == n and 0.18 * b.cell or 0
				if not (e.held == o.name and i == n) then
					send(e, q, x + dx, ((i == 3 and q.hi - q.lo or 0) - q.lo) * 0.8 * s + 0.01 + up,
							z + dz, a, 0.8 * s, not now)
				end
			end
			local tx, tz = L.turned(0, -0.68 * b.cell * s, a)
			note(e, h, left and tostring(left), x + tx, z + tz, 0.32 * b.cell * s)
		end
	end
	for name, f in pairs(e.fans) do
		if f.name and f.name ~= "seat " .. b:info(name).seat then -- (somebody's)
			local label = b.labels[tostring(b:info(name).seat)]
			local str = f.name .. ": " .. #(b.on[name] or {}) .. (label and "  " .. label or "")
			note(e, f, str, f.x, f.z + f.d / 2 + f.size, math.min(f.size, 1.8 * f.w / #str))
		end
	end
	local acts = {}
	for _, s in ipairs(b.d.seats) do
		acts[s.seat] = s.state == "acting" and PICK or nil
	end
	for s, h in pairs(e.notes) do
		local name, label = words(e, s)
		for i, str in ipairs({name or label or false, name and label or false}) do
			local dx, dz = L.turned(0, (0.4 - i) * h.line, h.a)
			h[i] = h[i] or {}
			note(e, h[i], str, h.x + dx, h.z + dz, str and math.min(0.8 * h.line, 1.8 * h.w / #str) or 0,
					str == name and acts[s])
		end
	end
end

-- ---- What is lit

local function seats_of(e)
	local l = {}
	for _, s in ipairs(type(e.state.seats) == "table" and e.state.seats or {}) do
		if (tonumber(s.seat) or 0) > 0 then
			l[#l + 1] = s
		end
	end
	return l
end

-- (from, to: degrees from +x towards +z; none: all round)
local function ring(l, x, z, r0, r1, y, c, from, to)
	local n, a0 = 24, math.rad(from or 0)
	local w = math.rad((to or 360) - (from or 0)) / n
	for i = 0, n - 1 do
		local a, d = a0 + i * w, a0 + (i + 1) * w
		l[#l + 1] = {pts = {{x + r0 * math.cos(a), z + r0 * math.sin(a)},
			{x + r1 * math.cos(a), z + r1 * math.sin(a)}, {x + r1 * math.cos(d), z + r1 * math.sin(d)},
			{x + r0 * math.cos(d), z + r0 * math.sin(d)}}, y = y, color = c}
	end
end

-- The spots the server says the picked piece may go to: {[name] = true}; nil: any
local function lit(e)
	local v = e:shown("lit")
	v = type(v) == "table" and v.piece == e.pick and v or e.sure
	if e.pick and type(v) == "table" and v.piece == e.pick and type(v.spots) == "table" then
		local l = {}
		for _, s in ipairs(v.spots) do
			l[s] = true
		end
		return l
	end
end

-- A polygon's points turned, sized and put to x, z
local function turn_pts(m, x, z, a, s)
	for _, p in ipairs(m.pts) do
		local px, pz = L.turned(p[1] * s, p[2] * s, a)
		p[1], p[2] = x + px, z + pz
	end
end

-- The piece this player moved last and may take back, done as they are while
-- others are not (take_back): its id
local function undoable(e)
	local l = e:shown("last")
	for _, s in ipairs(type(l) == "table" and not l.why and live(e) and seats_of(e) or {}) do
		if s.again and s.seat == my_seat(e) then
			return l.id
		end
	end
end

-- The piece this player laid (confirm), waiting: its id; nil: none
local function laid(e)
	local l = e:shown("own_laid")
	l = type(l) == "table" and l.piece or nil
	return l and e.P[l] and e.P[l].was and l or nil
end

-- [KIT_BOARD_CLOCK_SHOWN] What is left of this player's own time to confirm what
-- they laid (confirm_after), 1 to 0; nil: it does not run
-- simplified: after a restart of the server the game's time is another than the
-- one it was told in: not shown then, till their next tap
local function own_left(e)
	local v, now = e:shown("own_due"), K.shared_time()
	local left = now and type(v) == "table" and v.at and laid(e) and live(e) and v.at - now
	return left and left > 0 and left < v.s + 0.5 and math.min(1, left / v.s) or nil, v
end

-- ---- Where the pointer is

-- Where the pointer's ray meets the height y over the board
local function at_height(e, hit, y)
	local inv = e.node.worldTransform:Inverse()
	local o = inv * V3(hit.origin[1], hit.origin[2], hit.origin[3])
	local d = inv * V3(hit.origin[1] + hit.dir[1], hit.origin[2] + hit.dir[2],
			hit.origin[3] + hit.dir[3]) - o
	local t = math.abs(d.y) > 1e-4 and (e.h + y - o.y) / d.y or 0
	return o.x + d.x * t, o.z + d.z * t
end

-- The spot under a place, within reach of it; nil: none
local function spot_under(e, x, z)
	local best, bd = nil, 1e9
	for _, name in ipairs(e.b:spots()) do
		local sx, sz, a, s = spot_at(e, name)
		local o = e.b:info(name)
		local reach = (o.x and 0.62 or o.lay == "heap" and 1.3 or 0.75) * e.b.cell * s
		local d = math.sqrt((x - sx) ^ 2 + (z - sz) ^ 2) / reach
		if o.lay == "fan" then
			local dx, dz = L.turned(x - sx, z - sz, -a)
			local w, h = mat(e, o)
			d = math.max(math.abs(dx) / (w * s), math.abs(dz) / (h * s)) * 2
		end
		if d < 1 and d < bd then
			best, bd = name, d
		end
	end
	return best
end

-- The piece under the pointer: its id, or a supply's spot's name
local function piece_under(e, hit)
	local best, bd = nil, 1
	for id, q in pairs(e.P) do
		if q.lay == "fan" and q.a and not (e.wait and e.wait.id == id) then
			-- (where it lies or is on its way to; the one over the others there; one
			-- picked, moved up, where it was too)
			local x, z = at_height(e, hit, q.y + 0.3 * (q.hi - q.lo) * q.s)
			local dx, dz = L.turned(x - (q.x or q.at[1]), z - q.z, -q.a)
			local up = e.pick == id and 0.3 * q.hd * q.s or 0
			if math.abs(dx) < q.hw * q.s and dz < q.hd * q.s and dz > -q.hd * q.s - up and -q.i < bd then
				best, bd = id, -q.i
			end
		elseif q.at and not e.moving[q] then -- (one on its way: by its spot)
			local x, z = at_height(e, hit, q.at[2] + (q.top and 0.3 or 0) * (q.hi - q.lo) * q.at[5])
			local d = math.sqrt((x - q.at[1]) ^ 2 + (z - q.at[3]) ^ 2) /
					math.max(math.max(q.hw, q.hd) * q.at[5], 0.3 * e.b.cell * (q.s or 1))
			-- (a pile's: its top one)
			if d < bd and q.top then
				best, bd = id, d
			end
		end
	end
	if best then
		return best
	end
	local x, z = at_height(e, hit, 0)
	local name = spot_under(e, x, z)
	return name and e.S[name] and e.b:piece(name) and name or nil
end

-- [KIT_BOARD_CONFIRM_BESIDE] Where a tap beside the board confirms what this
-- player laid: {x0, z0, x1, z1} round e.box, to the screen's edges and past them
-- as the board is the view (a cell's width where players walk or sit round it);
-- nil: none does now
local function beside(e)
	if e.params.confirm_beside and e.params.confirm and laid(e) and live(e) then
		local q = e.box
		local r = e.bodyless and 4 * math.max(q[3] - q[1], q[4] - q[2]) or e.b.cell
		return {q[1] - r, q[2] - r, q[3] + r, q[4] + r}
	end
end

-- Whether a tap is there, on the tinted ground: outside the board's box, on no
-- place or piece
local function is_beside(e, hit)
	local o = beside(e)
	local x, z = at_height(e, hit, 0)
	local q = e.box
	return o ~= nil and x > o[1] and x < o[3] and z > o[2] and z < o[4] and
			(x < q[1] or x > q[3] or z < q[2] or z > q[4]) and
			not piece_under(e, hit) and not spot_under(e, x, z)
end

-- (its ground tinted, between the board's colour and the tick's)
local function draw_beside(e)
	local o, q, l = beside(e), e.box, {}
	if o then
		local w, d = o[3] - o[1], q[4] - q[2]
		local x, z = (o[1] + o[3]) / 2, (q[2] + q[4]) / 2
		l = {rect(x, (o[2] + q[2]) / 2, w, q[2] - o[2], 0.003), rect(x, (q[4] + o[4]) / 2, w, o[4] - q[4], 0.003),
			rect((o[1] + q[1]) / 2, z, q[1] - o[1], d, 0.003), rect((q[3] + o[3]) / 2, z, o[3] - q[3], d, 0.003)}
	end
	if not o and not e.tint then
		return
	end
	e.tint = e.tint or e.top:CreateChild("beside")
	kit.shapes(e.tint, l)
	if o then
		local m, c = e.tint_mat or magic.Material:new(), mix(colors(e)[1] or "#806040", GOOD, 0.6)
		e.tint_mat, m.cullMode = m, magic.CULL_NONE
		m:SetTechnique(0, magic.cache:GetResource("Technique", "Techniques/NoTextureUnlitAlpha.xml"))
		m:SetShaderParameter("MatDiffColor", magic.Color(tonumber(c:sub(2, 3), 16) / 255,
				tonumber(c:sub(4, 5), 16) / 255, tonumber(c:sub(6, 7), 16) / 255, 0.4))
		e.tint:GetComponent("CustomGeometry"):SetMaterial(0, m)
	end
end

local function draw_ticks(e)
	-- (laid tentatively: a tick at it, over all; the player's last move that a tap
	-- takes back: an arrow round to the left)
	local t, tall = {}, 0
	local c, seat, mine, left = e.b.cell, my_seat(e), undoable(e), own_left(e)
	local own = left and laid(e)
	for id, p in pairs(e.P) do
		local o = (p.was or id == mine) and e.b:info(p.spot)
		tall = o and math.max(tall, (p.hi - p.lo) * 1.05) or tall
		if o and (o.seat == 0 or o.seat == seat) then
			local x, z, _, s = spot_at(e, p.spot)
			local k = 0.21 * c * s
			x, z = x + 0.3 * c * s, z + 0.3 * c * s
			t[#t + 1] = {at = {x, z}, r = (id == own and 1.5 or 1.18) * k, sides = 24, y = 0,
				color = id == own and "#30343c" or "#ffffff"}
			if id == own then -- (from the top, as a clock's hand goes: what is left)
				local l = {}
				ring(l, 0, 0, 1.12 * k, 1.42 * k, 0.004, "#ffffff", 90, 90 + 360 * left)
				for _, m in ipairs(l) do
					turn_pts(m, x, z, e.view, 1)
					t[#t + 1] = m
				end
			end
			t[#t + 1] = {at = {x, z}, r = k, sides = 24, y = 0.004, color = p.was and "#2f9e5c" or "#4a5568"}
			if not p.was then
				-- (upright to who looks: e.view)
				local l = {}
				ring(l, 0, 0, 0.42 * k, 0.62 * k, 0.008, "#ffffff", -120, 150)
				l[#l + 1] = {pts = {{-0.86 * k, 0.18 * k}, {-0.02 * k, 0.12 * k}, {-0.58 * k, 0.74 * k}},
					y = 0.008, color = "#ffffff"}
				for _, m in ipairs(l) do
					turn_pts(m, x, z, e.view, 1)
					t[#t + 1] = m
				end
			end
			for _, w in ipairs(p.was and {{-0.55, 0.02, -0.15, -0.42}, {-0.15, -0.42, 0.58, 0.42}} or {}) do
				local dx, dz = w[3] - w[1], w[4] - w[2]
				local n = 0.12 / math.sqrt(dx * dx + dz * dz)
				local nx, nz = -dz * n, dx * n
				t[#t + 1] = {pts = {{x + (w[1] + nx) * k, z + (w[2] + nz) * k},
					{x + (w[3] + nx) * k, z + (w[4] + nz) * k}, {x + (w[3] - nx) * k, z + (w[4] - nz) * k},
					{x + (w[1] - nx) * k, z + (w[2] - nz) * k}}, y = 0.008, color = "#ffffff"}
			end
		end
	end
	e.ticks.position = V3(0, tall + 0.05, 0)
	kit.shapes(e.ticks, t)
end

-- The ring of the tick as it empties: in 60 steps, at most ten a second.
-- Seconds till it is to be drawn next; nil: it stands
local function tick_clock(e)
	local left, v = own_left(e)
	local n = left and math.ceil(left * 60)
	if n ~= e.left then
		e.left = n
		draw_ticks(e)
	end
	-- (paused: looked at now and then; else at the ring's next step: no frame
	-- between)
	local now = K.shared_time()
	local still = now == e.left_at
	e.left_at = now
	return left and (still and 1 or math.max(0.1, (left * 60 - n + 1) * v.s / 60 + 0.01)) or nil
end

local function draw_marks(e)
	local b, l = e.b, {}
	local c = b.cell
	local function cell_mark(name, color, y, size)
		local x, z, a, s = spot_at(e, name)
		if not x or not b:info(name).x then
			return
		end
		local m = cell_shape(b, 0, 0, size, y, color)
		if m.pts then
			turn_pts(m, x, z, a, s)
		else
			m.at, m.r, m.angle = {x, z}, m.r * s, m.angle - a
		end
		l[#l + 1] = m
	end
	-- (round a cell, along the edge of a pile's or a hand's place)
	local function round_mark(name, r0, r1, y, color)
		local x, z, a, s = spot_at(e, name)
		local o = b:info(name)
		if x and (o.lay == "fan" or o.lay == "pile" and not o.x) then
			local m, w, d = {}, mat(e, o)
			frame(m, 0, 0, w + 0.16 * c, d + 0.16 * c, 0.07 * c, y, color)
			for _, p in ipairs(m) do
				turn_pts(p, x, z, a, s)
				l[#l + 1] = p
			end
		elseif x then
			ring(l, x, z, r0 * c * s, r1 * c * s, y, color)
		end
	end
	local col = colors(e)
	local size = b.hex and 0.94 or col[2] and 1 or 0.95
	for name, m in pairs(b.marks) do -- (the rules' b:mark)
		if is_color(m) and b:info(name) then
			cell_mark(name, m, 0.011, size)
			if not b:info(name).x then
				round_mark(name, 0.40, 0.47, 0.012, m)
			end
		end
	end
	for _, name in ipairs(live(e) and e.last or {}) do
		local o = b:info(name)
		if o and o.x and col[1] then
			local own = col[2] and not b.hex and (o.x + o.y) % 2 == 0 and col[2] or col[1]
			cell_mark(name, mix(own, LAST, 0.4), 0.010, size)
		end
	end
	local q = e.pick and (e.P[e.pick] or true)
	if q and (q == true or q.lay ~= "fan") then
		-- (beside the cells: round a tile that covers its place)
		local name = q == true and e.pick or q.spot
		local r = (b:info(name) or {}).x and 0.40 or 0.54
		round_mark(name, r, r + 0.07, 0.014, PICK)
	end
	-- (dots: the one under a drag still marked, by e.hover)
	for name in pairs(e.params.dots ~= false and lit(e) or {}) do
		local x, z, _, s = spot_at(e, name)
		if x then
			if not b:info(name).x or b.on[name] and #b.on[name] > 0 then
				round_mark(name, 0.40, 0.47, 0.014, GOOD)
			else
				l[#l + 1] = {at = {x, z}, r = 0.17 * c * s, sides = 20, y = 0.014, color = GOOD}
			end
		end
	end
	if e.hover then
		round_mark(e.hover, 0.44, 0.5, 0.016, PICK)
	end
	kit.shapes(e.marks, l, {lit = true})
	draw_ticks(e)
	draw_beside(e)
end

-- ---- As the state has it

-- One piece alone that this player can move, by the server (lit.only), while
-- they are to act: picked for them
local function pick_sure(e)
	local v, on = e:shown("lit"), false
	v = type(v) == "table" and v or {}
	-- (kept by an answer to a tap or a refusal, else over)
	e.sure = v.only and v or (v.why or v.piece) and e.sure or nil
	for _, s in ipairs(e.sure and seats_of(e) or {}) do
		on = on or s.seat == my_seat(e) and s.state == "acting" and e.b:piece(e.sure.piece) ~= nil
	end
	e.sure = on and e.sure or nil
	-- (another tapped that can go nowhere: the one again)
	local p = on and not v.only and v.piece == e.pick and not (v.spots or {})[1] and e.b:piece(e.pick)
	if p and (e.b.kinds[p.kind] or {}).does == "nothing" then
		e.pick = nil
	end
	if not on and e.auto and e.pick == e.auto then
		e.pick = nil
	elseif on and not e.pick and not e.wait and not e.held then
		e.pick, e.known = e.sure.piece, nil
	end
	e.auto = on and e.pick == e.sure.piece and e.pick or nil
end

-- The board as it is now from its state, its children and its parameters
-- (all: laid out and drawn anew)
local function refresh(e, all)
	local kids, gen = K.board_kids(e.id)
	gen = kids.gen
	if not kids.ready then
		return
	end
	-- ([KIT_BOARD_LAID] the rules' marks for this player, over everyone's)
	local lay = e:shown("own_laid")
	lay = type(lay) == "table" and lay.piece and lay or {}
	local function over(all, own)
		local l = {}
		for _, t in ipairs({all or {}, own or {}}) do
			for k, v in pairs(t) do
				l[k] = v
			end
		end
		return l
	end
	local d = {params = e.params, kids = {}, seats = seats_of(e),
		tops = e.params.each_seat and K.board_tops(e.id) or nil,
		state = {marks = over(e.state.marks, lay.marks), labels = over(e.state.labels, lay.labels)}}
	-- (hide_moves: as this player sees it)
	local view = e:shown("view")
	view = type(view) == "table" and view.pieces and view or e.gone and e.seen or {}
	d.state.pieces, d.state.stock = view.pieces or e.state.pieces, view.stock or e.state.stock
	for i, k in ipairs(kids) do
		d.kids[i] = {id = k.id, name = k.name, pos = k.pos, look = k.look,
			piece = k.params.key ~= nil and k.params or nil,
			spot = k.params.lay ~= nil and k.params or nil}
	end
	local was = e.b
	local b = L.open(d)
	e.b, e.kids = b, kids
	-- (stopped: as it begins; its first state not here yet: nothing)
	if not K.board_live() then
		b:start()
		e.pick, e.held, e.last = nil, nil, nil
	end
	b:index()
	for id, m in pairs(lay.pieces or {}) do
		if b.ids[tonumber(id)] then
			b.ids[tonumber(id)].mark = m
		end
	end
	e.faces = {}
	local own = e:shown("mine")
	for id, f in pairs(type(own) == "table" and own or {}) do
		e.faces[tonumber(id)] = f
	end
	local key = {tostring(e.ratio), my_seat(e), b.seats, tostring(K.no_body()), tostring(gen)}
	for _, k in ipairs({"grid", "columns", "rows", "cell", "setup", "each_seat", "squares",
			"turn_to_me"}) do
		key[#key + 1] = tostring(e.params[k])
	end
	for s = 1, b.seats do
		key[#key + 1] = tostring(b.chairs[s] ~= nil and b:angle(s)) .. tostring(b:name(s) == "seat " .. s) ..
				tostring(b.labels[tostring(s)] ~= nil)
	end
	key[#key + 1] = e.params.each_seat and table.concat({b:ring()}, " ") or nil
	for _, o in ipairs(b.order) do -- (rows of a hand, whose the others' are)
		key[#key + 1] = o.lay == "fan" and hand_rows(e, #(b.on[o.name] or {})) .. b:name(o.seat)
				or nil
	end
	key = table.concat(key, ";")
	local now = all or e.gen ~= gen
	all = all or key ~= e.key
	if all then
		e.key = key
		local look = K.board_look(e.id)
		e.h = look and look.off[2] + look.size[2] / 2 or 0
		e.top.position = V3(0, e.h, 0)
		if e.gen ~= gen then
			for q in pairs(e.moving) do -- (the taken ones on their way out)
				if q.gone then
					q.node:Remove()
				end
			end
			for _, q in pairs(e.P) do
				q.node:Remove()
			end
			for _, h in pairs(e.S) do
				drop_supply(h)
			end
			e.P, e.S, e.moving, e.gen = {}, {}, {}, gen
		end
		for _, f in pairs(e.fans) do
			drop_supply(f)
		end
		for _, h in pairs(e.notes) do
			drop_supply(h[1])
			drop_supply(h[2])
		end
		lay_out(e)
		draw_board(e)
		-- (which way a text's top points: this player's own side)
		local seat = my_seat(e)
		e.view = not e.own and seat > 0 and b:angle(seat) or 0
	end
	-- What was moved last: a piece now on another cell
	if was and not all and K.board_live() and was.kinds then
		for _, r in ipairs(b.rows) do
			local q = e.P[r.id]
			if q and q.spot ~= r.spot and not r.was and (b:info(r.spot) or {}).x then
				e.last = {q.was or q.spot, r.spot}
			elseif not q and (b:info(r.spot) or {}).x and next(e.P) then
				e.last = {r.spot}
			end
		end
	end
	if e.pick and type(e.pick) == "number" and not b:row(e.pick) then
		e.pick = nil
	end
	-- (a wish is shown until it is so, or answered)
	local w = e.wait and b:row(e.wait.id)
	if e.wait and (all or e.wait.done or not w or w.spot == e.wait.to) then
		e.wait = nil
	end
	pick_sure(e)
	place(e, now)
	draw_marks(e)
end

-- ---- The pointer

local function unghost(e)
	if e.ghost then
		e.ghost:Remove()
		e.ghost = nil
	end
end
local function truth(e)
	e.wait, e.held = nil, nil
	unghost(e)
	pick_sure(e)
	place(e)
	draw_marks(e)
end

-- [KIT_BOARD_DRAG_ONLY] Where one held was, while it is: its look again, dim, on its
-- spot (none left under others there, nor of a supply)
local function ghost(e, q)
	unghost(e)
	local col, n = colors(e), #(e.b.on[q.spot] or {})
	if q.id and q.x and n == 1 and e.b:info(q.spot).lay ~= "fan" then
		local g = e.top:CreateChild("ghost")
		g.position, g.scale = V3(q.x, 0.01 - q.lo * q.s, q.z), V3(q.s, q.s, q.s)
		g.rotation = magic.Quaternion(0, q.a, 0)
		K.board_copy(e.b.kinds[q.kind].id, g, kit.material(mix(is_color(q.col) and q.col or "#808080",
				col[1] or "#604830", 0.65)))
		e.ghost = g
	end
end

-- A wish to the server, shown as done
local function wish(e, id, to)
	local b = e.b
	local may = lit(e)
	e.asked = e.asked + 1
	kit.report({piece = id, to = to, n = e.asked})
	e.pick, e.held, e.hover = nil, nil, nil
	if may and not may[to] then
		return truth(e)
	end
	local q = e.P[id]
	if q then
		local x, y, z, a, s = target(e, q, to, 1 + #(b.on[to] or {}), 1 + #(b.on[to] or {}), b:row(id).rot)
		q.top, q.late = true, 0
		send(e, q, x, y, z, a, s, true)
	end
	e.wait = {id = id, to = to, t = WAIT}
	draw_marks(e)
end

local part = {
	on_add = function(e)
		e.top = e.node:CreateChild("board")
		e.marks, e.ticks = e.top:CreateChild("marks"), e.top:CreateChild("ticks")
		e.P, e.S, e.moving, e.faces, e.fans, e.h = {}, {}, {}, {}, {}, 0
		e.notes = {}
		e.ratio = magic.ui.root.width / math.max(1, magic.ui.root.height)
		e.live = K.board_live()
		e.asked = 0
	end,
	on_remove = function(e)
		K.board_warps[e.id] = nil
		if e.top then
			e.top:Remove()
			e.top = nil
		end
	end,
	on_state = function(e, key)
		if key == "lit" then
			local v = e:shown("lit")
			e.told = v ~= nil and e.told or nil -- (Play again: counted from 1)
			local told = type(v) == "table" and v.n or e.told
			local new = e.b and told ~= e.told -- (not one from before this client was here)
			e.told = told
			if not new then
				return
			elseif v.why then
				K.refused(v.why)
				if e.press and v.id ~= nil and v.id == e.press.id then -- (down till the next press)
					e.press, e.hover = nil, nil
				end
				e.pick = nil
				truth(e)
			elseif v.of == e.asked and e.wait then
				e.wait.done, e.wait.t = true, math.min(e.wait.t, 0.3) -- (its pieces come apart from it)
			end
			local was = e.pick
			pick_sure(e)
			if e.pick ~= was then
				place(e)
			end
			draw_marks(e)
		elseif key == "pieces" or key == "stock" or key == "seats" or key == "mine" or
				key == "marks" or key == "labels" or key == "view" or key == "last" or
				key == "own_laid" or key == "own_due" then
			-- (all done: the pieces come apart from it, the last view till then)
			if key == "view" then
				local v = e:shown("view")
				local on = type(v) == "table" and v.pieces
				e.seen, e.gone = on and v or e.seen, not on and e.seen and 0.3 or nil
			elseif key == "pieces" then -- (told with every change of the state)
				if e.state.pieces ~= e.rows then
					e.rows, e.seen, e.gone = e.state.pieces, nil, nil
				end
			end
			e.stale = true
		end
	end,
	on_update = function(e, dt)
		if e.gone then
			e.gone = e.gone - dt
			if e.gone <= 0 then
				e.seen, e.gone, e.stale = nil, nil, true
			end
		end
		local ratio, on = magic.ui.root.width / math.max(1, magic.ui.root.height), K.board_live()
		if ratio ~= e.ratio or on ~= e.live or not e.b or K.board_kids(e.id) ~= e.kids or
				e.params ~= e.params_was or K.no_body() ~= e.bodyless then
			e.stale = true
		end
		if e.stale then
			local now = on ~= e.live or not e.b
			e.ratio, e.live, e.stale, e.params_was = ratio, on, nil, e.params
			e.bodyless = K.no_body()
			refresh(e, now)
			if not e.b then
				return true -- (its kinds' looks not here yet)
			end
		end
		if e.wait then
			e.wait.t = e.wait.t - dt
			if e.wait.t <= 0 then
				truth(e)
			end
		end
		if step(e, dt) or not e.kids.settled or e.gone then
			return true
		end
		local t = tick_clock(e)
		return e.wait and math.min(e.wait.t, t or 9) or t or false
	end,
	on_press = function(e, hit)
		if not e.b or not live(e) then
			return false
		end
		local x, z = at_height(e, hit, 0)
		local id, spot = piece_under(e, hit), nil
		spot = type(id) == "string" and id or id and e.P[id].spot or spot_under(e, x, z)
		-- (another piece they picked, let go by this tap: it confirms nothing)
		e.let_go = not spot and e.pick and e.pick ~= laid(e) and
				(e.pick ~= e.auto or e.known == e.pick)
		if not spot then
			if e.pick then
				e.pick = nil
				truth(e)
			end
			-- (a finger's at its lift: on_click, so that a pan or a pinch stays one)
			e.press = not TOUCH and not e.let_go and is_beside(e, hit) and {beside = true} or nil
			return e.press ~= nil
		end
		local b = e.b
		if not id and b:info(spot).lay ~= "fan" then -- (its piece still on its way there)
			local l = b.on[spot] or {}
			id = l[#l] and e.P[l[#l].id] and l[#l].id or nil
		end
		-- (the first tap on one picked for them picks it, no more)
		-- (laid: one that this tap confirms, not one it has just taken back)
		local s = {id = id, spot = spot, laid = id and (e.wait and e.wait.id == id or
				e.P[id] and e.P[id].was ~= nil), was = (e.pick ~= e.auto or e.known == e.pick) and e.pick or nil}
		e.known = id
		-- (an empty cell while one they laid waits: there with it)
		e.pick = e.pick or not id and laid(e) or nil
		if e.pick and id ~= e.pick then
			-- A tap where the picked one may go, on another's piece too
			local may, p, o = lit(e), b:piece(e.pick), id and b:piece(id)
			local at = b:info(spot)
			s.to = not id and (not p or p.spot ~= spot) or may and may[spot] or p and o and not may and (at.lay == "one" and
					(e.params.landing == "stack" or e.params.landing == "take" and
					(o.side ~= p.side or o.side == 0)) or at.lay ~= "one" and p.spot ~= spot and
					at.seen ~= "nobody") or false
		end
		s.die = not s.to and id and (b.kinds[(b:piece(id) or {}).kind] or {}).die
		e.press = s
		if id and not s.to and not s.die and id ~= e.pick then
			e.pick = id
			kit.report({pick = id})
			place(e)
			draw_marks(e)
		end
		return true
	end,
	on_drag = function(e, hit)
		local s = e.press
		if s and e.b and not s.id and e.pick and (e.pick == e.auto or e.pick == laid(e)) then
			-- (from an empty cell, one alone to move: that one)
			s.id, s.to = e.pick, nil
			if e.pick ~= e.auto then -- (where it may go, asked)
				kit.report({pick = e.pick})
			end
			s.spot = e.P[s.id] and e.P[s.id].spot or s.id
		end
		if not s or not s.id or not e.b then
			return
		end
		if s.to or s.die then -- (dragged after all: that one)
			s.to, s.die, e.pick = nil, nil, s.id
			kit.report({pick = s.id})
		end
		local q = e.P[s.id]
		if not q then
			local h = e.S[s.id]
			q = h and (h[3] or h[2] or h[1])
		end
		if not q or not q.at then
			return
		end
		if not q.held then
			ghost(e, q)
		end
		e.held, q.held = s.id, true
		local up = 0.35 * e.b.cell
		local x, z = at_height(e, hit, up)
		q.from, e.moving[q] = nil, nil
		q.x = nil
		q.at = {x, up - q.lo, z, q.at[4], q.at[5]}
		q.node.position = V3(x, up - q.lo, z)
		local bx, bz = at_height(e, hit, 0)
		local to = spot_under(e, bx, bz)
		local may = lit(e)
		to = to ~= s.spot and (not may or to and may[to]) and to or nil
		if to ~= e.hover then
			e.hover = to
			draw_marks(e)
		end
	end,
	on_click = function(e, hit)
		if not e.b or not TOUCH or e.let_go or not is_beside(e, hit) then
			return false
		end
		kit.report({confirm = true})
		return true
	end,
	on_release = function(e, hit)
		local s = e.press
		e.press, e.hover = nil, nil
		unghost(e)
		if not s or not e.b then
			return
		elseif hit.cancelled then
			e.pick = nil
			return truth(e)
		elseif s.beside then
			if not hit.moved then
				kit.report({confirm = true})
			end
			return
		end
		if e.held then
			local x, z = at_height(e, hit, 0)
			local to, q = spot_under(e, x, z), e.P[s.id]
			-- (one taken back as it was pressed: from where it is now)
			if to and to ~= (q and q.spot or s.spot) and (q or type(s.id) == "string") then
				return wish(e, s.id, to)
			end
			e.pick = nil
			return truth(e)
		elseif s.to then
			return wish(e, e.pick, s.spot)
		elseif s.die then
			return kit.report({does = "roll", piece = s.id})
		end
		local q = e.P[s.id]
		if q and q.was and s.laid then
			e.pick = nil
			kit.report({confirm = true})
			truth(e)
		elseif s.id and s.was == s.id then
			local k = e.b.kinds[(e.b:piece(s.id) or {}).kind]
			-- (one place alone to go to: there)
			local may = lit(e) or {}
			local only = next(may)
			only = only and next(may, only) == nil and only
			e.pick = nil
			if k and q and (k.does == "flip" or k.does == "rotate") then
				kit.report({does = k.does, piece = s.id})
			elseif only then
				return wish(e, s.id, only)
			end
			truth(e)
		end
	end,
}

-- (Kit's e is one table for all the client parts of an entity, a game's own too:
-- what this one keeps is in a table of its own)
local out = {}
for name, f in pairs(part) do
	out[name] = function(e, ...)
		if name == "on_add" or not e.kit_board then
			e.kit_board = {id = e.id, node = e.node,
				shown = function(_, key) return e:shown(key) end,
				frame_box = function(_, box) return e:frame_box(box) end}
		end
		local o = e.kit_board
		o.state, o.params, o.you = e.state, e.params, e.you
		return f(o, ...)
	end
end
return out
