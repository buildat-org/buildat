-- Buildat: apps/floorplanner/main/client_lua/energy.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_ENERGY] U-values, heat loss, energy** ([FP_STRUCTURE_Q] E1-E10,
-- S3, S4): each wall and slab type's U (EN ISO 6946's combined method,
-- floors on ground by ISO 13370's simplified one, crawl spaces and attics
-- by a fixed b), windows' and doors' own U and g; each room's heat loss by
-- its inner areas, its thermal bridges (psi by length), its ventilation
-- and leakage, W/K and W at the design point; the house's, and its annual
-- heating energy by the monthly method (ISO 13790 / D5) with internal and
-- solar gains and floor heating. Structure's Energy tab (E.energy_palette),
-- a type's U in its editor, a room's loss in its panel, a window's or
-- door's U and g in its panel, the plan coloured by U or mould risk.
-- Figures from doc/plan/floorplanner_structure_data.md (its source keys:
-- [1010] decree 1010/2017, [D5-2018], [UARVO], [ISO13370-98]); the
-- conditions from conditions.lua (E.cond_derive, E.cond_temp), the layers
-- from tool_structure.lua (E.struct_x), the surface and air layer
-- resistances from condense.lua (E.condense_x).
-- simplified: steady state a month at a time; no shading of windows; no
-- E-value (no hot water, systems or energy carriers).
return function(E)
local S, M, magic, panel, log, geom = E.S, E.M, E.magic, E.panel, E.log, E.geom
local refresh_panels, send = E.refresh_panels, E.send
local X, CX = E.struct_x, E.condense_x
local RSI, RSE, R_AIR = CX.RSI, CX.RSE, CX.R_AIR
local WARN_COL = magic.Color(1, 0.6, 0.4)
local OK_COL = magic.Color(0.45, 0.9, 0.45)
local HEAD_COL = magic.Color(1.0, 0.75, 0.3)
local MONTHS = {"January", "February", "March", "April", "May", "June", "July",
		"August", "September", "October", "November", "December"}
local DAYS = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}

-- Structural steel's lambda W/(m K), EN ISO 10456 table 3
local STEEL = 50
-- ISO 13370: unknown soil's lambda, the floor's surface resistances
-- (structure data 5)
local SOIL, RSI_DOWN = 2.0, 0.17
-- Air's rho cp, J/(m3 K): 1.2 kg/m3 x 1000 J/(kg K) ([1010] section 25)
local RHO_CP = 1200
-- Internal gains ([1010] section 11, class 1, a detached house): lighting
-- 6 W/m2 x 0.1 and appliances 3 W/m2 x 0.6 of the time; a person's dry
-- heat 85 W ([D5-2018] 5.1.3) x the same 0.6 (the plan's people in place
-- of the decree's 2 W/m2)
local GAIN_M2, PERSON_W = 6 * 0.1 + 3 * 0.6, 85 * 0.6
-- The building's heat capacity for the gains' utilisation, Wh/(m2 K):
-- [D5-2018] table 5.6, a light detached house
-- simplified: one figure (medium-heavy 70, block or log walls on concrete
-- 110, heavy 200 by the same table)
local C_M2 = 40
-- Solar gains through windows ([D5-2018] 5.3, eq. 5.4): the irradiation
-- on the face times F_transmission x the window's area (frame included) x
-- g, g = 0.9 g_perpendicular (eq. 5.5; the window's g_value the
-- perpendicular one of table 5.1), F_transmission = F_frame F_curtain
-- F_shading 0.75 with no shading or fixed curtains (5.3.2)
local G_FROM_PERP, F_TRANS = 0.9, 0.75
-- **The new-building references** ([FP_STRUCTURE_Q] E7, [1010] section 24,
-- structure data 2e), W/(m2 K): an external wall (a log wall of 180 mm
-- or more), a ceiling to the attic or the outdoors, a floor over a crawl
-- space, against the ground, a window or door
local REF_WALL, REF_LOGS, REF_OPEN = 0.17, 0.40, 1.0
local REF_SLAB = {[0] = 0.16, 0.17, 0.09, 0.09}
-- **Window and door presets** ([FP_STRUCTURE_Q] E1): U W/(m2 K) and a
-- window's perpendicular g by its glazing, [D5-2018] table 5.1: an old
-- coupled window double glazing 0.75, 1+2 or 2+1 an insulating glass and
-- a separate pane 0.65, a modern triple and a low-energy one a low-E
-- insulating glass and a separate pane 0.55 (the table's lowest; it has
-- no row for two low-E coatings)
local WINDOWS = {{"Old 1+1 coupled: U 2.8, g 0.75", 2.8, 0.75},
	{"1+2 or 2+1: U 1.4, g 0.65", 1.4, 0.65}, {"Modern triple: U 1.0, g 0.55", 1.0, 0.55},
	{"Low-energy: U 0.7, g 0.55", 0.7, 0.55}}
local DOORS = {{"Old wooden: U 2.0", 2.0}, {"Insulated: U 1.0", 1.0},
	{"Low-energy: U 0.6", 0.6}}
local GLASS = {{"Single glazing: 0.85", 0.85}, {"Double glazing: 0.75", 0.75},
	{"Single-sash triple: 0.70", 0.7}, {"Insulating + separate pane: 0.65", 0.65},
	{"Low-E insulating + separate: 0.55", 0.55}}
local KIND_DOOR, KIND_WINDOW = 3, 4

local function num(v, dec)
	local s = string.format("%." .. (dec or 1) .. "f", v)
	if s:find("%.") then
		s = s:gsub("0+$", ""):gsub("%.$", "")
	end
	return s == "-0" and "0" or s
end

-- **A path's slices**, from the room out: each a list of parts {R m2K/W,
-- its fraction of the area} side by side (one part: a plain layer); empty
-- a framing with nothing between, heat the heating layer, gravel hardcore
local function layer_slice(l, use)
	local k = X.LAYERS[l.kind]
	local d = l.um / 1e6
	if k.frame then
		local f = math.min(1, l.h / math.max(l.cc, 1))
		return {{d / k.lambda, f}, {l.insul == 0 and R_AIR[use] or
				d / X.FILLS[l.insul].lambda, 1 - f}, empty = l.insul == 0}
	end
	return {{d / k.lambda, 1}, heat = l.h ~= 0, gravel = l.kind == 11}
end
-- A wall type's core: a framed one's studs (timber, or a steel stud's web
-- of steel_t) and fill, a double framing's two rows in three slices (the
-- rows' own, between them only fill, or where they overlap both rows'
-- members, staggered: twice the fraction); a brick one's leaves and cavity;
-- logs
local function core_slices(t)
	local i = t.ints
	local d = i.core_w / 1000
	if i.core <= 1 then
		local f, lm = math.min(1, i.stud_h / i.cc), CX.WOOD[1]
		if i.core == 1 then
			f, lm = math.min(1, i.steel_t / 1000 / i.cc), STEEL
		end
		local fill = X.FILLS[i.insul].lambda
		local function sl(dd, ff)
			return {{dd / lm, ff}, {fill and dd / fill or R_AIR.wall, 1 - ff}}
		end
		if i.stud_w >= i.core_w or not fill then
			return {sl(d, f)}
		end
		local s = i.stud_w / 1000
		local a1, a2 = math.min(s, d - s), math.max(s, d - s)
		local out = {sl(a1, f)}
		if a2 > a1 then
			out[2] = s <= d - s and {{(a2 - a1) / fill, 1}} or sl(a2 - a1, math.min(1, 2 * f))
		end
		out[#out + 1] = sl(d - a2, f)
		return out
	elseif i.core == 2 then
		local b = CX.BRICK[i.brick] or CX.BRICK[0]
		if i.core_cavity <= 0 then
			return {{{d / b[1], 1}}}
		end
		local c = i.core_cavity / 1000
		local lw = (d - c) / 2
		local fill = X.FILLS[i.insul].lambda
		return {{{lw / b[1], 1}}, {{fill and c / fill or R_AIR.wall, 1}}, {{lw / b[1], 1}}}
	end
	return {{{d / CX.WOOD[1], 1}}}
end

-- **EN ISO 6946's combined method** (6.7.2): the upper bound R' over every
-- path through one part of each slice (its fraction the parts' product),
-- the lower R'' the slices in series each its parts in parallel, R_T
-- their mean: U, R', R''.
-- simplified: the members of different framed layers taken as
-- uncorrelated (a double framing's staggered rows meet in f^2 of the
-- area); past 12 framed slices the rest at their parallel R
local function combined(el, rsi, rse)
	local lower, base, split = rsi + rse, rsi + rse, {}
	for _, s in ipairs(el) do
		local g = 0
		for _, p in ipairs(s) do
			g = g + p[2] / p[1]
		end
		lower = lower + 1 / g
		if #s > 1 and #split < 12 then
			split[#split + 1] = s
		else
			base = base + 1 / g
		end
	end
	local G = 0
	local function walk(k, f, r)
		if k > #split then
			G = G + f / r
			return
		end
		for _, p in ipairs(split[k]) do
			if p[2] > 0 then
				walk(k + 1, f * p[2], r + p[1])
			end
		end
	end
	walk(1, 1, base)
	local upper = 1 / G
	return 2 / (upper + lower), upper, lower
end

-- ISO 13370's simplified U0 of a floor on ground, B' m, dt m (structure
-- data 5; B' 0, no exposed perimeter: lambda / dt)
local function ground_u(b, dt)
	if dt < b then
		return 2 * SOIL / (math.pi * b + dt) * math.log(math.pi * b / dt + 1)
	end
	return SOIL / (0.457 * b + dt)
end

-- **The gains' utilisation** ([D5-2018] eqs. 5.11-5.15, structure data 2d)
-- and a month's heating need, kWh: loss and gain kWh, H W/K, C Wh/K
local function month_need(loss, gain, H, C)
	if loss <= 0 then
		return 0, 0
	end
	local g, a = gain / loss, 1 + C / H / 15
	local eta = math.abs(g - 1) < 1e-9 and a / (a + 1) or (1 - g ^ a) / (1 - g ^ (a + 1))
	return math.max(0, loss - eta * gain), eta
end

-- **Self-check** against hand-computed cases: a framed wall (13 mm
-- plasterboard 0.25, 148 mm of mineral wool 0.037 between 48 mm studs at
-- 600 (0.13), 25 mm wood fibre board 0.05; Rsi 0.13, Rse 0.04): stud path
-- 1.86046, fill path 4.72200, R' = 1 / (0.08 / 1.86046 + 0.92 / 4.722) =
-- 4.20463; the core's 1 / (0.08 / 1.13846 + 0.92 / 4) = 3.33033, R'' =
-- 4.05233; U 2 / (R' + R'') = 0.24222. A 10 x 10 m slab on ground, 300 mm
-- walls: B' 100 / 20 = 5 m; with 100 mm XPS (0.034) and 80 mm concrete
-- (2.0) dt = 0.3 + 2 (0.17 + 2.98235 + 0.04) = 6.68235 >= B': U = 2 /
-- (0.457 x 5 + 6.68235) = 0.22303; bare dt 0.72 < B': U = 4 / (5 pi +
-- 0.72) ln(5 pi / 0.72 + 1) = 0.76150. A month: H 100 W/K, 25 K, 744 h:
-- 1860 kWh lost, 500 gained, C 4000 Wh/K: tau 40 h, a 3.6667, gamma
-- 0.26882, eta 0.99407, the need 1362.96 kWh.
do
	local function near(a, b, tol)
		return math.abs(a - b) <= tol * math.abs(b)
	end
	local f = 48 / 600
	local u, up, lo = combined({{{0.013 / 0.25, 1}}, {{0.148 / 0.13, f}, {0.148 / 0.037, 1 - f}},
			{{0.025 / 0.05, 1}}}, 0.13, 0.04)
	assert(near(up, 4.20463, 1e-5) and near(lo, 4.05233, 1e-5) and near(u, 0.24222, 1e-4),
			"ISO 6946 self-check " .. u)
	assert(near(ground_u(5, 0.3 + 2 * (0.17 + 0.1 / 0.034 + 0.08 / 2 + 0.04)), 0.22303, 1e-4) and
			near(ground_u(5, 0.72), 0.76150, 1e-4), "ISO 13370 self-check")
	local need, eta = month_need(1860, 500, 100, 4000)
	assert(near(eta, 0.99407, 1e-4) and near(need, 1362.96, 1e-5), "monthly self-check " .. need)
	log:info("fp energy: self-check ok")
end

-- A wall type's slices from its side A to B, the core's first and last
local function wall_slices(t)
	local ls, out = X.layers(t), {}
	for k = #ls, 1, -1 do
		if ls[k].side == 0 then
			out[#out + 1] = layer_slice(ls[k], "wall")
		end
	end
	local at = #out + 1
	for _, s in ipairs(core_slices(t)) do
		out[#out + 1] = s
	end
	local last = #out
	for _, l in ipairs(ls) do
		if l.side == 1 then
			out[#out + 1] = layer_slice(l, "wall")
		end
	end
	return out, at, last
end
-- **A wall type's U** from its side A (from_b: B) to an outside (exterior)
-- or a room: the outside's ventilated part cut as condense.lua's (a
-- framing with nothing between outside the core, and what is beyond it;
-- then the outer surface resistance the inner's, ISO 6946's well
-- ventilated layer). U, R', R'', whether cut
local function wall_u(t, from_b, exterior)
	local el, at, last = wall_slices(t)
	if from_b then
		local r = {}
		for k = #el, 1, -1 do
			r[#r + 1] = el[k]
		end
		el, last = r, #el - at + 1
	end
	local vent = false
	for k = last + 1, exterior and #el or 0 do
		if el[k].empty then
			for j = #el, k, -1 do
				el[j] = nil
			end
			vent = true
			break
		end
	end
	local u, up, lo = combined(el, RSI.wall, exterior and not vent and RSE or RSI.wall)
	return u, up, lo, vent
end
-- **A slab type's** from the room by use ("floor", "ceiling"): {u, upper,
-- lower, cut, below (the U from its heating layer outward, no inner
-- surface), rf and rf_below (on ground: the layers' R, gravel left out as
-- ISO 13370's hardcore)}. To a crawl space or cold attic a last framing
-- with nothing between cut as condense.lua's, and the far surface
-- resistance the room side's (a ventilated space; ISO 13789's internal
-- one); to a room the same; the roof directly the outdoors' 0.04.
local function slab_u(t, use)
	local el = {}
	for _, l in ipairs(X.layers(t)) do
		el[#el + 1] = layer_slice(l, use)
	end
	if use == "floor" then
		local r = {}
		for k = #el, 1, -1 do
			r[#r + 1] = el[k]
		end
		el = r
	end
	local by = t.ints.beyond
	local out = {}
	if by ~= 0 and by ~= 3 and #el > 0 and el[#el].empty then
		el[#el], out.cut = nil, true
	end
	local rse = by == 3 and RSE or by == 0 and RSE or RSI[use]
	local hk
	for k, s in ipairs(el) do
		hk = s.heat and k or hk
	end
	local function r_of(from)
		local sub = {}
		for k = from, #el do
			if not (by == 0 and el[k].gravel) then
				sub[#sub + 1] = el[k]
			end
		end
		return #sub > 0 and 1 / combined(sub, 0, 0) or 0, sub
	end
	out.u, out.upper, out.lower = combined(el, by == 0 and RSI_DOWN or RSI[use], rse)
	if by == 0 then
		out.rf = r_of(1)
		out.rf_below = hk and r_of(hk + 1)
	elseif hk then
		local _, sub = r_of(hk + 1)
		out.below = combined(sub, 0, rse)
	end
	return out
end
-- A type's reference (E7), nil none (a slab to a room)
local function ref_of(t)
	if t.ints.kind == 10 then
		return t.ints.core == 3 and t.ints.core_w >= 180 and REF_LOGS or REF_WALL
	end
	return REF_SLAB[t.ints.beyond]
end

-- The smallest room of rooms (a layout's room_data) the point is in,
-- skip not
local function room_in(rooms, x, z, skip)
	local best, ba = nil, math.huge
	for id, r in pairs(rooms or {}) do
		if id ~= skip and r.gross < ba and geom.point_in_polygon(x, z, r.pts) then
			best, ba = id, r.gross
		end
	end
	return best
end
-- A month's irradiation (kWh/m2) on a vertical face looking `a` degrees
-- clockwise from north: between the climate's N, E, S, W straight by the
-- angle (simplified: the decree's NE... columns are not in the presets)
local DIRS = {"n", "e", "s", "w", "n"}
local function irradiation(c, m, a)
	a = a % 360
	local k = math.floor(a / 90)
	local f = a / 90 - k
	return c[DIRS[k + 1]][m] * (1 - f) + c[DIRS[k + 2]][m] * f
end

-- The walls by their ends "a:b" (both ways): {wall, whether a is its a}
local function walls_by_ends()
	local w = {}
	for _, e in ipairs(E.doc.of_type("wall")) do
		w[e.ints.a .. ":" .. e.ints.b] = {e, true}
		w[e.ints.b .. ":" .. e.ints.a] = {e, false}
	end
	return w
end
-- **A room's edge** i (room id, rd its room data in layout l): {wa (the
-- wall on it and whether the room is on its left), len mm, flen m (the
-- room-side face's), nx, nz (outward), th (the wall's thickness), other
-- (the room beyond), cold (that one unheated), to ("out", the room beyond,
-- nil: neither)}; nil for an edge of no length
local function edge(l, rd, id, i, walls_at)
	local n = #rd.ids
	local p, q = rd.pts[i], rd.pts[i % n + 1]
	local dx, dz = q[1] - p[1], q[2] - p[2]
	local len = geom.len(dx, dz)
	if len <= 0 then
		return nil
	end
	local wa = walls_at[rd.ids[i] .. ":" .. rd.ids[i % n + 1]]
	local ip, iq = rd.inner[i], rd.inner[i % n + 1]
	-- (outward: the room is left of its counter-clockwise edges)
	local g = {wa = wa, len = len, flen = geom.len(iq[1] - ip[1], iq[2] - ip[2]) / 1000,
		nx = dz / len, nz = -dx / len}
	g.th = wa and geom.wall_thickness(E.doc.ents, wa[1]) or 0
	g.other = room_in(l.rooms, (p[1] + q[1]) / 2 + g.nx * (g.th + 20),
			(p[2] + q[2]) / 2 + g.nz * (g.th + 20), id)
	local o = g.other and E.doc.ents[g.other]
	g.cold = o and o.ints.hv_heat == 2 or false
	if wa then
		local f = M.wall_faces[wa[1].id] or {}
		g.to = (wa[2] and f.out_right or not wa[2] and f.out_left) and "out" or g.other
	end
	return g
end

-- **Each room's leakage envelope** ([FP_STRUCTURE_Q] H5, E6): its walls'
-- room-side faces to the outside or to an unheated room, its floor and
-- ceiling unless a heated room is beyond (one without a type too), m2;
-- and x by the storeys of its building ([1010] section 17, [D5-2018] eq.
-- 3.8: 35 for one, 24 two, 20 three or four, 15 more; storeys the
-- building's layouts with heated rooms). The geometry only (no
-- conditions), so conditions.lua's air takes the leakage as this file's
-- heat loss does (E.energy_leak_ls). {[room id] = {env, grp, storeys, x}}
local env_gen, env_cache = -1, nil
local function envelope()
	if env_cache and (env_gen == M.build_gen or S.drag) then
		return env_cache
	end
	local d, out, storeys, walls_at = E.doc, {}, {}, walls_by_ends()
	for _, l in ipairs(E.place.layers or {}) do
		local lay = d.ents[l.id]
		local grp = lay and lay.strs.group or ""
		for id, rd in pairs(l.rooms or {}) do
			local r = d.ents[id]
			if r and r.type == "room" and #rd.ids >= 3 then
				if r.ints.hv_heat ~= 2 then
					storeys[grp] = storeys[grp] or {}
					storeys[grp][l.id] = true
				end
				local hh, env = E.room_ceiling(r) / 1000, 0
				for i = 1, #rd.ids do
					local g = edge(l, rd, id, i, walls_at)
					if g and g.wa and (g.to == "out" or g.cold) then
						env = env + g.flen * hh
					end
				end
				for _, use in ipairs({"floor", "ceiling"}) do
					local t = X.slab_of(r, use)
					if not t or t.ints.beyond ~= 4 then
						env = env + rd.net / 1e6
					end
				end
				out[id] = {env = env, grp = grp}
			end
		end
	end
	for _, v in pairs(out) do
		local ns = 0
		for _ in pairs(storeys[v.grp] or {}) do
			ns = ns + 1
		end
		v.storeys, v.x = ns, ns <= 1 and 35 or ns == 2 and 24 or ns <= 4 and 20 or 15
	end
	env_gen, env_cache = M.build_gen, out
	return out
end
-- A room's leakage, l/s, at q50 m3/(h m2): q50 / (3600 x) m3/s per m2 of
-- its envelope (0 for a room not drawn)
function E.energy_leak_ls(id, q50)
	local v = envelope()[id]
	return v and q50 * v.env / (3.6 * v.x) or 0
end

-- **What the plan loses** (cached by the rebuild, as condense.lua's):
-- {types[id] = {u, upper, lower, ref, ...}, rooms[id] = {h, design_t,
-- design_w, parts, counted, floor_u, ceiling_u}, house = {h, parts,
-- design_w, annual, months, ...}, incomplete = {walls, floors, ceilings}
-- (ids), missing (categories with nothing defined), els}. An element
-- {cat, room, to ("out", "ground" or a room's id), a m2, u, b, h W/K, id}.
-- Rooms over every layout (E.place.layers, the last rebuild's).
-- simplified: inner areas ([FP_STRUCTURE_Q] E2): a wall's room-side face
-- times its room's height, its windows and doors out; a floor's and a
-- ceiling's the room's net floor; a room edge with no wall loses nothing
local CATS = {"walls", "windows", "doors", "floors", "ceilings", "bridges", "vent", "leak"}
local cache_gen, cache = -1, nil
local function derive()
	if cache and (cache_gen == M.build_gen or S.drag) then
		return cache
	end
	local d, st = E.doc, E.settings()
	local cd = E.cond_derive()
	local h, rx = cd.house, cd.rooms
	local c = E.CLIMATES[st.hv_climate + 1] or E.CLIMATES[1]
	local out = {types = {}, rooms = {}, house = {}, els = {},
		incomplete = {walls = {}, floors = {}, ceilings = {}}, missing = {}}
	cache_gen, cache = M.build_gen, out
	local psi = {}
	for _, k in ipairs({"corner", "roof", "mid", "ground", "crawl", "open"}) do
		psi[k] = st["en_psi_" .. k] / 1000
	end
	local te_d = h.design_t
	local t_year = 0
	for m = 1, 12 do
		t_year = t_year + c.t[m] / 12
	end
	-- **The rooms' temperatures** at the design point and each month (the
	-- moisture guard's, E.cond_temp; at the design point the coldest
	-- month's RH)
	local temps = {}
	local pe_d = c.rh[h.coldest_month] / 100 * E.psat(te_d)
	local function temp(r, te, pe)
		return E.cond_temp(r, te, pe) or r.unheated and te or r.temp_t
	end
	for id, r in pairs(rx) do
		local tt = {design = temp(r, te_d, pe_d)}
		for m = 1, 12 do
			tt[m] = temp(r, c.t[m], c.rh[m] / 100 * E.psat(c.t[m]))
		end
		temps[id] = tt
	end
	local function te_of(s)
		return s == "design" and te_d or c.t[s]
	end
	-- (an unheated room counts while its guard warms it)
	local function counted(id, s)
		return rx[id] and (not rx[id].unheated or temps[id][s] > te_of(s) + 0.01)
	end
	-- The types' U
	for _, t in ipairs(X.types(10)) do
		local u, up, lo, vent = wall_u(t, false, true)
		out.types[t.id] = {u = u, upper = up, lower = lo, cut = vent, ref = ref_of(t)}
	end
	local slabs = {}
	for _, t in ipairs(X.types(11)) do
		local by = t.ints.beyond
		local use = (by == 0 or by == 1) and "floor" or "ceiling"
		slabs[t.id] = {floor = slab_u(t, "floor"), ceiling = slab_u(t, "ceiling")}
		local s = slabs[t.id][use]
		out.types[t.id] = {u = by ~= 0 and s.u or nil, upper = s.upper, lower = s.lower,
			rf = s.rf, cut = s.cut, ref = ref_of(t), use = use}
	end
	-- What the walls and openings are
	local walls_at, holes = walls_by_ends(), {}
	for _, e in ipairs(d.of_type("instance")) do
		local def = d.ents[e.ints.def]
		if e.ints.host ~= 0 and def and (def.ints.kind == KIND_DOOR or
				def.ints.kind == KIND_WINDOW) then
			holes[e.ints.host] = holes[e.ints.host] or {}
			table.insert(holes[e.ints.host], def)
		end
	end
	local data, layer_of = {}, {}
	for _, l in ipairs(E.place.layers or {}) do
		for id, rd in pairs(l.rooms or {}) do
			data[id], layer_of[id] = rd, l
		end
	end
	local env = envelope()
	local els, windows, ground = out.els, {}, {}
	local undef_wall = {}
	local function add(e)
		els[#els + 1] = e
		return e
	end
	-- (a wall between two rooms: each room's side, its openings' elements
	-- then the wall's, by "wall:room")
	local sides = {}
	local rooms = {}
	for _, r in ipairs(d.of_type("room")) do
		local rd, l, x = data[r.id], layer_of[r.id], rx[r.id]
		if rd and l and x and env[r.id] then
			rooms[#rooms + 1] = r
			local lay = d.ents[l.id]
			local hh = E.room_ceiling(r) / 1000
			local R = {id = r.id, area = rd.net / 1e6, ext_len = 0, exposed = 0,
				wall_mm = 0, grp = env[r.id].grp}
			out.rooms[r.id] = R
			local n, ext = #rd.ids, {}
			for i = 1, n do
				local g = edge(l, rd, r.id, i, walls_at)
				if g then
					local wa, to, flen = g.wa, g.to, g.flen
					-- (ISO 13370's exposed perimeter: no heated room beyond)
					if to == "out" or g.cold or not wa and not g.other then
						local el = wa and flen or g.len / 1000
						R.exposed, R.wall_mm = R.exposed + el, R.wall_mm + el * g.th
					end
					if to then
						local e = wa[1]
						local side = {}
						if to ~= "out" then
							sides[e.id .. ":" .. r.id] = side
						end
						local ag, ao = flen * hh, 0
						for _, def in ipairs(holes[e.id] or {}) do
							local p2 = def.ints
							local A = p2.w * p2.h / 1e6
							ao = ao + A
							local win = p2.kind == KIND_WINDOW
							side[#side + 1] = add({cat = win and "windows" or "doors", room = r.id,
								to = to, a = A, u = p2.u_value / 100, id = def.id, wall = e.id})
							if to == "out" then
								add({cat = "bridges", room = r.id, to = to,
									h = psi.open * 2 * (p2.w + p2.h) / 1000, id = def.id, what = "opening"})
								if win then
									-- (its compass bearing, the layout turned by its yaw)
									windows[#windows + 1] = {room = r.id, a = A, g = p2.g_value / 100,
										bearing = math.deg(math.atan2(g.nx, g.nz)) +
										(lay and lay.ints.yaw / 1000 or 0) - st.north}
								end
							end
						end
						local t = E.struct_of(e)
						-- (the room on its type's side A: on the wall's left, A there
						-- unless flipped)
						local from_b = wa[2] == (e.ints.structure_flip == 1)
						local w = add({cat = "walls", room = r.id, to = to,
							a = math.max(0, ag - ao), id = e.id, u = t and
							(wall_u(t, from_b, to == "out"))})
						side[#side + 1] = w
						-- (incomplete: a heated room's to the outside or to an
						-- unheated room, any between rooms at different
						-- temperatures; an unheated room's own outer walls not, as
						-- its floor and ceiling)
						if not t and (not x.unheated and (to == "out" or g.cold) or
								to ~= "out" and math.abs(temps[r.id].design -
								temps[to].design) > 0.01) then
							undef_wall[e.id] = true
							w.undefined = true
						end
						if to == "out" then
							R.ext_len = R.ext_len + flen
						end
					end
					ext[i] = to == "out"
				end
			end
			-- Outer corners (an inner corner's psi the negative), where two
			-- exterior walls of the room meet at a turn (a node in a straight
			-- wall, under 0.05 of the lengths' product across: none)
			for i = 1, n do
				local k = (i - 2) % n + 1
				if ext[k] and ext[i] then
					local a, b, cc = rd.pts[k], rd.pts[i], rd.pts[i % n + 1]
					local ux, uz, vx, vz = b[1] - a[1], b[2] - a[2], cc[1] - b[1], cc[2] - b[2]
					local cross = ux * vz - uz * vx
					if math.abs(cross) >= 0.05 * geom.len(ux, uz) * geom.len(vx, vz) then
						add({cat = "bridges", room = r.id, to = "out",
							h = (cross > 0 and 1 or -1) * psi.corner * hh, what = "corner"})
					end
				end
			end
			-- Its floor and ceiling (a floor between storeys once, at the
			-- lower room's ceiling)
			for _, use in ipairs({"floor", "ceiling"}) do
				local t = X.slab_of(r, use)
				local cat = use .. "s"
				if not t then
					if not x.unheated then
						table.insert(out.incomplete[cat], r.id)
						add({cat = cat, room = r.id, to = "out", a = R.area, undefined = true,
							id = r.id})
					end
				else
					local by = t.ints.beyond
					local su = slabs[t.id][use]
					if by == 0 then
						ground[#ground + 1] = add({cat = cat, room = r.id, to = "ground",
							a = R.area, su = su, heat_t = t.ints.heat_t, id = r.id, tid = t.id, by = 0})
					elseif by ~= 4 then
						local b = by == 1 and h.b_crawl or by == 2 and h.b_attic or 1
						add({cat = cat, room = r.id, to = "out", a = R.area, u = su.u, b = b,
							id = r.id, below = su.below, heat_t = t.ints.heat_t, by = by})
					end
					R[use .. "_u"] = by ~= 0 and by ~= 4 and su.u or nil
					-- (the junction's psi, [D5-2018] table 3.1 for timber: a
					-- floor on ground the wall's to a slab on ground; over a
					-- crawl space, a cold attic or the outdoors the wall's to a
					-- floor over a crawl space (the table's only floor to air);
					-- over an unheated room, and at a ceiling with a room
					-- beyond, the one between storeys; a ceiling to the attic,
					-- the outdoors, a crawl space or the ground the wall's to
					-- the roof)
					local k = use == "floor" and (by == 0 and "ground" or by == 5 and "mid" or
							by ~= 4 and "crawl") or use == "ceiling" and (by >= 4 and "mid" or "roof")
					if k then
						add({cat = "bridges", room = r.id, to = "out", h = psi[k] * R.ext_len,
							what = use})
					end
				end
			end
		end
	end
	-- **A wall between two rooms**: one area for both, the mean of its two
	-- faces', so what one loses the other gains and the house's total
	-- cancels; a side with no edge of the room beyond's own (its outline
	-- elsewhere) mirrored from this one's
	for key, side in pairs(sides) do
		local w = side[#side]
		local back = sides[key:match("^(%d+):") .. ":" .. w.to]
		if back then
			local v = back[#back]
			if not side.done then
				w.a = (w.a + v.a) / 2
				v.a, side.done, back.done = w.a, true, true
			end
		elseif out.rooms[w.to] then
			for _, e in ipairs(side) do
				local c = {}
				for k, v in pairs(e) do
					c[k] = v
				end
				c.room, c.to = e.to, e.room
				add(c)
			end
		end
	end
	-- **Floors on ground** ([FP_STRUCTURE_Q] S3): ISO 13370's simplified
	-- method over each building's (layout group's) rooms on ground: B' of
	-- their floor area and exposed perimeter, w their exposed walls' mean
	-- thickness; dt by each floor's own layers. With no exposed perimeter
	-- (B' 0) ground_u's well insulated form, lambda / dt: the layers' own U
	-- with the soil's surface resistance (no edge loss at all would be 0)
	local grp = {}
	for _, e in ipairs(ground) do
		local R = out.rooms[e.room]
		local g = grp[R.grp] or {a = 0, p = 0, w = 0}
		grp[R.grp] = g
		g.a, g.p, g.w = g.a + R.area, g.p + R.exposed, g.w + R.wall_mm
	end
	for _, e in ipairs(ground) do
		local R = out.rooms[e.room]
		local g = grp[R.grp]
		local b = g.p > 0 and g.a / (0.5 * g.p) or 0
		local w = g.p > 0 and g.w / g.p / 1000 or 0
		e.u = ground_u(b, w + SOIL * (RSI_DOWN + e.su.rf + RSE))
		e.b_dim, e.dt = b, w + SOIL * (RSI_DOWN + e.su.rf + RSE)
		e.below = e.su.rf_below and ground_u(b, w + SOIL * (e.su.rf_below + RSE))
		R.floor_u = e.u
		local tt = out.types[e.tid]
		tt.ground_u, tt.b_dim, tt.group = e.u, b, R.grp
	end
	-- **E4's estimate**: an undefined wall at the area-weighted mean U of
	-- the defined exterior walls; an undefined floor or ceiling at the mean
	-- U of the defined ones of its category's commonest beyond by area (the
	-- ground, a crawl space, ...), with that one's beyond and b (on ground
	-- against the ground's temperature); a category with none named missing
	local sums = {}
	for _, e in ipairs(els) do
		if e.u and e.a and (e.cat == "walls" and e.to == "out" or e.by) then
			local k = e.by or "out"
			sums[e.cat] = sums[e.cat] or {}
			local s = sums[e.cat][k] or {ua = 0, a = 0, b = e.b, to = e.to, by = e.by, k = k}
			sums[e.cat][k] = s
			s.ua, s.a = s.ua + e.u * e.a, s.a + e.a
		end
	end
	local function commonest(cat)
		local best
		for _, s in pairs(sums[cat] or {}) do
			if not best or s.a > best.a or s.a == best.a and tostring(s.k) < tostring(best.k) then
				best = s
			end
		end
		return best
	end
	for wid in pairs(undef_wall) do
		out.incomplete.walls[#out.incomplete.walls + 1] = wid
	end
	table.sort(out.incomplete.walls)
	local estimate = false
	for _, e in ipairs(els) do
		if e.undefined then
			local s = commonest(e.cat)
			e.u = s and s.ua / s.a or 0
			e.estimated = s ~= nil
			estimate = estimate or s ~= nil
			if not s then
				out.missing[e.cat] = true
			elseif e.cat ~= "walls" then
				e.to, e.b, e.by = s.to, s.b, s.by
			end
		end
	end
	-- Each element's H
	for _, e in ipairs(els) do
		e.h = e.h or (e.b or 1) * (e.u or 0) * e.a
	end
	-- Ventilation and leakage ([FP_STRUCTURE_Q] H5, E6): a room's air flow
	-- (conditions.lua's share) and its leakage (envelope(): conditions.lua's
	-- leak_ls)
	local rec = st.hv_recovery / 100
	for _, r in ipairs(rooms) do
		local R, v = out.rooms[r.id], env[r.id]
		R.storeys, R.x, R.env = v.storeys, v.x, v.env
		add({cat = "vent", room = r.id, to = "out", h = RHO_CP * rx[r.id].flow_ls / 1000,
			recovery = true})
		add({cat = "leak", room = r.id, to = "out", h = RHO_CP * rx[r.id].leak_ls / 1000})
	end
	-- **Per room and the house**: a state s ("design" or a month) each
	-- element's loss H (T_room - T_beyond); the house's over the rooms
	-- counted then, the walls between them cancelling. The annual a month's
	-- with the heat recovery on ventilation and floor heating
	-- ([FP_STRUCTURE_Q] E10: the loss beyond its layer from its
	-- temperature, the higher of it and the room's). The ground's against
	-- the year's mean outdoors: ISO 13370's steady state ([D5-2018] 3.2.4
	-- takes ISO 13370 in place of its ground temperature; simplified: the
	-- periodic terms left out); a crawl space by b (D5 3.2.2: its and the
	-- ground's resistance; b that simplified). At the design point
	-- [D5-2018] 10.2.4-10.2.5: a floor over a crawl space by its own
	-- layers' U, no b, against the year's mean outdoors less 2 °C; one on
	-- ground by its ISO 13370 U against the year's mean plus 2 °C
	local function loss(e, s, annual)
		local tr = temps[e.room][s]
		if s == "design" then
			if e.to == "ground" then
				return e.h * (tr - (t_year + 2))
			elseif e.by == 1 and e.cat == "floors" then
				return e.u * e.a * (tr - (t_year - 2))
			end
		end
		local tb = e.to == "out" and te_of(s) or e.to == "ground" and t_year or
				temps[e.to] and temps[e.to][s] or te_of(s)
		if annual and e.below then
			return e.below * (e.b or 1) * e.a * (math.max(e.heat_t, tr) - tb)
		end
		return e.h * (annual and e.recovery and 1 - rec or 1) * (tr - tb)
	end
	local hs = {h = 0, parts = {}, parts_kwh = {}, design_w = 0, area_m2 = h.area_m2,
		estimate = estimate, design_t = te_d, recovery = rec, months = {}}
	out.house = hs
	for _, k in ipairs(CATS) do
		hs.parts[k], hs.parts_kwh[k] = 0, 0
	end
	for _, r in ipairs(rooms) do
		local R = out.rooms[r.id]
		R.h, R.design_w, R.design_t, R.parts = 0, 0, temps[r.id].design, {}
		R.counted, R.unheated = counted(r.id, "design"), rx[r.id].unheated
		for _, k in ipairs(CATS) do
			R.parts[k] = 0
		end
	end
	for _, e in ipairs(els) do
		local R = out.rooms[e.room]
		-- (a room's W/K: to another room by their difference's share of
		-- its own to the outside, so a wall between two rooms as warm
		-- counts nothing)
		local dt = R.design_t - te_d
		local f = rx[e.to] and temps[e.to] and math.abs(dt) > 0.01 and
				(R.design_t - temps[e.to].design) / dt or 1
		R.h, R.parts[e.cat] = R.h + e.h * f, R.parts[e.cat] + e.h * f
		local w = loss(e, "design")
		R.design_w = R.design_w + w
		if R.counted then
			hs.design_w = hs.design_w + w
			-- (the house's W/K: to what is not a counted room)
			if not (rx[e.to] and counted(e.to, "design")) then
				hs.h, hs.parts[e.cat] = hs.h + e.h, hs.parts[e.cat] + e.h
			end
		end
	end
	-- Each month: losses, gains, their utilisation, the need
	local cap = C_M2 * h.area_m2
	local h_eff = hs.h - hs.parts.vent * rec
	local annual = 0
	for m = 1, 12 do
		local hours = DAYS[m] * 24
		local lo = 0
		for _, e in ipairs(els) do
			if counted(e.room, m) then
				local q = loss(e, m, true) * hours / 1000
				lo = lo + q
				hs.parts_kwh[e.cat] = hs.parts_kwh[e.cat] + q
			end
		end
		local gi = (GAIN_M2 * h.area_m2 + PERSON_W * h.people) * hours / 1000
		local gs = 0
		for _, wn in ipairs(windows) do
			if counted(wn.room, m) then
				gs = gs + wn.a * F_TRANS * G_FROM_PERP * wn.g * irradiation(c, m, wn.bearing)
			end
		end
		local need, eta = month_need(lo, gi + gs, math.max(h_eff, 1e-6), cap)
		hs.months[m] = {loss = lo, internal = gi, solar = gs, eta = eta, need = need}
		annual = annual + need
	end
	hs.annual = annual
	hs.h_annual = h_eff
	return out
end
E.energy_derive = derive

-- A U against its reference: the text and its colour (green at or under,
-- amber over; [FP_STRUCTURE_Q] E7)
local function u_text(u, ref)
	return "U " .. num(u, 2) .. " W/(m2 K)" .. (ref and ", new-building reference " ..
			num(ref, 2) or ""), ref and (u <= ref + 0.005 and OK_COL or WARN_COL) or nil
end
local function wrapped(w, text, color)
	local line = ""
	for word in text:gmatch("%S+") do
		if line ~= "" and #line + #word > 46 then
			panel.label(w, line, color)
			line = "  " .. word
		else
			line = line == "" and word or line .. " " .. word
		end
	end
	panel.label(w, line, color)
end

-- **In a type's editor**: its U against the reference, how it was taken
function E.energy_type(w, t)
	local x = derive()
	local ty = x.types[t.id]
	if not ty then
		return
	end
	panel.label(w, "U-value (EN ISO 6946, combined method)", HEAD_COL)
	local by = t.ints.kind == 11 and t.ints.beyond
	if by == 0 then
		if ty.ground_u then
			local text, col = u_text(ty.ground_u, ty.ref)
			wrapped(w, text, col)
			wrapped(w, "On ground by ISO 13370's simplified method: B' " .. num(ty.b_dim, 2) ..
					" m over " .. ty.group .. "'s rooms on ground, soil 2.0 W/(m K), the " ..
					"layers' R " .. num(ty.rf, 2) .. " m2 K/W (gravel as hardcore out)")
		else
			wrapped(w, "The layers' R " .. num(ty.rf, 2) .. " m2 K/W; on ground its U " ..
					"follows from the rooms using it (ISO 13370), none yet")
		end
		return
	end
	local text, col = u_text(ty.u, ty.ref)
	wrapped(w, text, col)
	wrapped(w, "(upper bound R' " .. num(ty.upper, 2) .. ", lower R'' " .. num(ty.lower, 2) ..
			" m2 K/W" .. (ty.upper / ty.lower > 1.5 and "; R'/R'' over 1.5: ISO 6946's " ..
			"method is not valid, a 2D calculation is (steel studs)" or "") .. ")" ..
			(ty.cut and "; the ventilated part left out" or "") ..
			(t.ints.kind == 10 and ", from side A to an outside" or
			by == 1 and ", to the crawl space (b applies)" or by == 2 and
			", to the cold attic (b applies)" or by and by >= 4 and ", to the room beyond" or ""))
	if not ty.ref then
		wrapped(w, "(no reference: a room beyond)")
	end
end

-- **In a room's panel** in Structure: its loss and design power
function E.energy_room(w, room)
	local R = derive().rooms[room.id]
	if not R then
		return
	end
	panel.label(w, "Energy", HEAD_COL)
	wrapped(w, "Heat loss " .. num(R.h, 1) .. " W/K; " .. num(R.design_w, 0) .. " W at " ..
			num(derive().house.design_t) .. " °C outside, the room at " ..
			num(R.design_t) .. " °C" .. (R.counted and "" or " (unheated: out of the totals)"))
	local p, t = R.parts, {}
	for _, k in ipairs(CATS) do
		if p[k] ~= 0 then
			t[#t + 1] = k .. " " .. num(p[k], 1)
		end
	end
	wrapped(w, "W/K: " .. table.concat(t, ", "))
end

-- **A window's or door's U and g** in its panel (the definition's: all
-- its instances')
function E.energy_opening(w, def)
	local p = def.ints
	if p.kind ~= KIND_DOOR and p.kind ~= KIND_WINDOW then
		return
	end
	local win = p.kind == KIND_WINDOW
	local function set(ints)
		log:info("fp energy: opening " .. def.id .. " u " .. tostring(ints.u_value) .. " g " ..
				tostring(ints.g_value))
		send({{op = "set", ent = {id = def.id, ints = ints}}})
	end
	local pre = {}
	for k, v in ipairs(win and WINDOWS or DOORS) do
		pre[k] = {v[1], k}
	end
	E.cond_field(w, "U W/(m2 K)", p.u_value / 100, function(v)
		if v and v > 0 and v <= 10 then
			set({u_value = math.max(1, math.floor(v * 100 + 0.5))})
		end
	end, pre, "fp_en_u", function(k)
		local v = (win and WINDOWS or DOORS)[k]
		set({u_value = math.floor(v[2] * 100 + 0.5), g_value = v[3] and math.floor(v[3] * 100 + 0.5)})
	end)
	if win then
		E.cond_field(w, "g, perpendicular", p.g_value / 100, function(v)
			if v and v >= 0 and v <= 1 then
				set({g_value = math.floor(v * 100 + 0.5)})
			end
		end, GLASS, "fp_en_g")
	end
	local text, col = u_text(p.u_value / 100, REF_OPEN)
	panel.label(w, "  " .. text, col)
end

-- **The monthly bars** (as admin_pages.lua's Statistics graphs: RGB
-- pixels into an image): each month's loss faint, its heating need solid;
-- the month under the pointer in the line under it
local BW, BH = 30, 80
local G_BG, G_FAINT, G_SOLID = "\28\28\28", "\85\60\45", "\230\140\60"
local graph = nil -- {el, label, months}
local function bar_pixels(months)
	local top = 1
	for _, m in ipairs(months) do
		top = math.max(top, m.loss)
	end
	local rows = {}
	for y = 0, BH - 1 do
		local up, row = BH - y, {}
		for k, m in ipairs(months) do
			local c = G_BG
			if math.floor(m.need / top * BH + 0.5) >= up then
				c = G_SOLID
			elseif math.floor(m.loss / top * BH + 0.5) >= up then
				c = G_FAINT
			end
			row[k] = string.rep(c, BW - 2) .. G_BG .. G_BG
		end
		rows[#rows + 1] = table.concat(row)
	end
	return table.concat(rows), top
end
-- (two short lines: one long one widened the palette's content past its
-- scroll area, and everything in it with it)
local function month_line(m, k)
	return MONTHS[k] .. ": need " .. num(m.need, 0) .. " kWh, lost " .. num(m.loss, 0) ..
			"\ngains " .. num(m.internal + m.solar, 0) .. " kWh, " ..
			num((m.eta or 0) * 100, 0) .. " % of them used"
end
magic.SubscribeToEvent("MouseMove", function()
	if not graph then
		return
	end
	local ok, p, s = pcall(function() return graph.el.screenPosition, graph.el.size end)
	if not ok then
		graph = nil
		return
	end
	local mp = magic.input:GetMousePosition()
	local sc = magic.ui.scale
	local ux, uy = mp.x / sc - p.x, mp.y / sc - p.y
	if s.x > 0 and ux >= 0 and uy >= 0 and ux < s.x and uy < s.y then
		local k = math.floor(ux / s.x * 12) + 1
		graph.label:SetText(month_line(graph.months[k], k))
	end
end)

-- What a part is called
local PART = {walls = "Walls", windows = "Windows", doors = "Doors", floors = "Floors",
	ceilings = "Ceilings", bridges = "Thermal bridges", vent = "Ventilation",
	leak = "Leakage"}
-- **The Energy tab**: the house's loss, design power, annual heating with
-- its months, the parts, what is incomplete
function E.energy_palette(w)
	graph = nil
	local x = derive()
	local hs = x.house
	local est = hs.estimate and " (an estimate: see Incomplete)" or ""
	panel.label(w, "The house", HEAD_COL)
	wrapped(w, "Heat loss " .. num(hs.h, 1) .. " W/K" .. est)
	wrapped(w, "Design power " .. num(hs.design_w / 1000, 2) .. " kW at " ..
			num(hs.design_t) .. " °C outside (no heat recovery)")
	wrapped(w, "Annual heating " .. num(hs.annual, 0) .. " kWh, " ..
			(hs.area_m2 > 0 and num(hs.annual / hs.area_m2, 0) .. " kWh/m2 of " ..
			num(hs.area_m2, 1) .. " m2" or "no heated floor") .. " (the space's need after " ..
			"gains" .. (hs.recovery > 0 and ", heat recovery " .. num(hs.recovery * 100, 0) .. " %" or
			"") .. "; no hot water, no E-value)")
	-- (the months)
	local data = bar_pixels(hs.months)
	local img = magic.Image:new()
	img:SetSize(BW * 12, BH, 3)
	magic.image_set_data(img, BW * 12, BH, 3, data)
	local tex = magic.Texture2D:new()
	tex:SetData(img)
	-- (laid out, not positioned: ui_text_scale scales sizes, not positions,
	-- so placed letters bunched left and ran into the line under them)
	local box = w:CreateChild("UIElement")
	box:SetLayout(magic.LM_VERTICAL, 0, magic.IntRect(0, 0, 0, 0))
	local b = box:CreateChild("BorderImage")
	b.texture = tex
	b:SetFixedSize(BW * 12, BH)
	local row = box:CreateChild("UIElement")
	row:SetLayout(magic.LM_HORIZONTAL, 0, magic.IntRect(0, 0, 0, 0))
	for k = 1, 12 do
		local tx = row:CreateChild("Text")
		tx:SetStyleAuto()
		tx:SetText(MONTHS[k]:sub(1, 1))
		tx:SetFixedWidth(BW)
		tx:SetTextAlignment(magic.HA_CENTER)
	end
	graph = {el = b, months = hs.months,
		label = panel.label(w, "Point at a month:\nsolid its need, faint its loss")}
	-- (the parts)
	panel.label(w, "Heat loss by part: W/K, kWh a year (before gains)", HEAD_COL)
	for _, k in ipairs(CATS) do
		panel.label(w, "  " .. PART[k] .. ": " .. num(hs.parts[k], 1) .. " W/K, " ..
				num(hs.parts_kwh[k], 0) .. " kWh")
	end
	local gi, gs, used = 0, 0, 0
	for _, m in ipairs(hs.months) do
		gi, gs, used = gi + m.internal, gs + m.solar, used + m.loss - m.need
	end
	wrapped(w, "Gains " .. num(gi, 0) .. " kWh internal, " .. num(gs, 0) .. " kWh solar; " ..
			num(used, 0) .. " kWh of them used")
	-- (what is incomplete, each clicked: selected)
	local inc = x.incomplete
	local nw, nr = #inc.walls, 0
	local rooms = {}
	for _, use in ipairs({"floors", "ceilings"}) do
		for _, id in ipairs(inc[use]) do
			rooms[#rooms + 1] = {id, use}
		end
	end
	local seen = {}
	for _, r in ipairs(rooms) do
		nr = nr + (seen[r[1]] and 0 or 1)
		seen[r[1]] = true
	end
	if nw + nr > 0 then
		wrapped(w, "Incomplete: " .. nw .. (nw == 1 and " wall, " or " walls, ") .. nr ..
				(nr == 1 and " room's" or " rooms'") .. " floors/ceilings without a type " ..
				"(counted at the mean U of the defined ones of their kind)", WARN_COL)
		local shown = 0
		local function item(text, id)
			shown = shown + 1
			if shown <= 20 then
				panel.keep(function() return panel.button(w, text, function()
					E.struct_show(id)
				end) end)
			end
		end
		for _, id in ipairs(inc.walls) do
			item("Wall " .. id, id)
		end
		for _, r in ipairs(rooms) do
			local e = E.doc.ents[r[1]]
			item((e and e.strs.name ~= "" and e.strs.name or "Room " .. r[1]) .. ": its " ..
					r[2]:sub(1, -2), r[1])
		end
		if shown > 20 then
			panel.label(w, "  ... and " .. (shown - 20) .. " more")
		end
	end
	for _, k in ipairs({"walls", "floors", "ceilings"}) do
		if x.missing[k] then
			wrapped(w, "No " .. k:sub(1, -2) .. " type defined anywhere: " .. k ..
					" missing from the totals", WARN_COL)
		end
	end
	for _, s in ipairs({
			"Inner areas; thermal bridges by length (Conditions' psi); a floor on ground by " ..
			"ISO 13370 against the year's mean outdoors; crawl space and attic by b; " ..
			"leakage q50 / (3600 x) per m2 of envelope (x by storeys); the monthly " ..
			"method with D5's gain utilisation (a light house, 40 Wh/(m2 K)); solar " ..
			"through windows by their bearing, unshaded (D5 5.3: F 0.75, g 0.9 x the " ..
			"perpendicular); floor heating from its layer",
			"Design power by D5 10.2: a floor over a crawl space by its own U against " ..
			"the year's mean outdoors less 2 °C, one on ground by ISO 13370 against the " ..
			"year's mean plus 2 °C; no heat recovery"}) do
		wrapped(w, s)
	end
end

-- **Colour by** (a Structure view option, [FP_STRUCTURE_Q] E9): the
-- walls by their U against the reference (green at it, red at 3x) or by
-- their worst mould index (green under 1, red at 3), undefined grey; the
-- rooms' floors tinted by their floor or ceiling type the same way
-- (in a row: the walls' and the rooms' by their floor or ceiling, in one
-- dropdown)
S.colour_by, S.colour_slab = "none", "floor"
function E.energy_view(row)
	local cur = S.colour_by == "none" and "none" or S.colour_by .. " " .. S.colour_slab
	panel.keep(function() return panel.dropdown(row, "Colour", {{"none", "none"},
			{"U, floors", "u floor"}, {"U, ceilings", "u ceiling"},
			{"mould, floors", "mould floor"}, {"mould, ceilings", "mould ceiling"}},
			cur, function(v)
		S.colour_by = v:match("^%S+")
		S.colour_slab = v:match(" (%S+)$") or S.colour_slab
		log:info("fp energy: colour by " .. v)
		refresh_panels()
	end, nil, nil, "fp_colour_by") end)
end
local GREY = {0.5, 0.5, 0.5}
-- 0 green, 0.5 amber, 1 red
local function ramp(v)
	v = math.max(0, math.min(1, v))
	local a, b, f = {0.25, 0.75, 0.3}, {0.95, 0.75, 0.2}, v * 2
	if v > 0.5 then
		a, b, f = b, {0.9, 0.2, 0.15}, v * 2 - 1
	end
	return {a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f}
end
-- A wall's colour and a room's (nil: none, a room's slab to a room)
local function wall_colour(e, x, cx)
	if cx then
		local r = cx.walls[e.id]
		return r and r.mould and ramp((r.mould - 1) / 2) or GREY
	end
	local t = E.struct_of(e)
	local ty = t and x.types[t.id]
	return ty and ramp((ty.u / ty.ref - 1) / 2) or GREY
end
local function room_colour(r, x, cx)
	local use = S.colour_slab
	if cx then
		local c = (cx.rooms[r.id] or {})[use]
		return c and c.mould and ramp((c.mould - 1) / 2) or GREY
	end
	local t = X.slab_of(r, use)
	if not t then
		return GREY
	end
	local R, ref = x.rooms[r.id], REF_SLAB[t.ints.beyond]
	local u = R and R[use .. "_u"]
	return u and ref and ramp((u / ref - 1) / 2) or nil
end
local colour_node = E.scene:CreateChild("EnergyColour")
local colour_key, colours = nil, {walls = {}, rooms = {}}
function E.energy_colour()
	local on = S.mode == "structure" and S.view == "2d" and S.colour_by ~= "none" and
			not E.picturing
	colour_node.enabled = on and colour_key ~= false
	if not on then
		return
	end
	local cut = E.settings().cut
	local key = M.build_gen .. S.colour_by .. S.colour_slab .. tostring(S.layout) .. cut
	if key == colour_key then
		return
	end
	colour_key = key
	local x = S.colour_by == "u" and derive()
	local cx = S.colour_by == "mould" and E.condense_derive()
	local list, W = {}, E.W
	local function poly(pts, y, col)
		for _, tr in ipairs(geom.triangulate(pts)) do
			local a, b, c = pts[tr[1]], pts[tr[2]], pts[tr[3]]
			-- (facing up: Urho3D's front faces clockwise as seen)
			if (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1]) > 0 then
				b, c = c, b
			end
			for _, p in ipairs({a, b, c}) do
				local n = #list
				list[n + 1], list[n + 2], list[n + 3] = W(p[1]), W(y), W(p[2])
				list[n + 4], list[n + 5], list[n + 6] = 0, 1, 0
				list[n + 7], list[n + 8], list[n + 9], list[n + 10] = col[1], col[2], col[3], 1
				list[n + 11], list[n + 12] = 0, 0
			end
		end
	end
	colours = {walls = {}, rooms = {}}
	-- The openings through the cut by their wall: {from, to} along it
	local holes = {}
	for id, it in pairs(E.inst_data) do
		local e = E.doc.ents[id]
		local def = it.hosted and e and E.doc.ents[it.def]
		if def and e.ints.sill < cut and e.ints.sill + def.ints.h > cut then
			local l = holes[e.ints.host] or {}
			holes[e.ints.host] = l
			l[#l + 1] = {it.along - def.ints.w / 2, it.along + def.ints.w / 2}
		end
	end
	for id, o in pairs(E.outlines) do
		local e = E.doc.ents[id]
		local f = E.wall_frame(id)
		if e and f then
			local col = wall_colour(e, x, cx)
			colours.walls[id] = col
			-- (between its openings, as the rebuild cuts it; under the plan's
			-- lines, over its caps)
			local list = holes[id] or {}
			table.sort(list, function(p, q) return p[1] < q[1] end)
			local d0, prev = f.ax * f.ux + f.az * f.uz, -math.huge
			list[#list + 1] = {math.huge}
			for _, hl in ipairs(list) do
				local pts, labels = o.pts, o.sides
				if prev > -math.huge then
					pts, labels = geom.clip(pts, labels, -f.ux, -f.uz, -(d0 + prev), "core")
				end
				if hl[1] < math.huge then
					pts = geom.clip(pts, labels, f.ux, f.uz, d0 + hl[1], "core")
				end
				if #pts >= 3 then
					poly(pts, cut - 2, col)
				end
				prev = math.max(prev, hl[2] or prev)
			end
		end
	end
	for id, rd in pairs(E.room_data) do
		local r = E.doc.ents[id]
		local col = r and room_colour(r, x, cx)
		colours.rooms[id] = col or false
		if col then
			-- (lighter than the walls': a tint)
			poly(rd.inner, 4, {0.5 * col[1] + 0.46, 0.5 * col[2] + 0.46, 0.5 * col[3] + 0.46})
		end
	end
	if #list == 0 then
		colour_node.enabled, colour_key = false, false
		return
	end
	buildat.set_triangle_geometry(colour_node, list)
	colour_node:GetComponent("CustomGeometry"):SetMaterial(0, E.flat_material)
end

-- **get_derived's** ([FP_ENERGY]; and the condensation checks
-- [FP_STRUCT_CONDENSE] left out): plain lists
function E.energy_json()
	local x = derive()
	local hs = x.house
	local o = {heat_loss_wk = hs.h, design_w = hs.design_w, design_t = hs.design_t,
		annual_kwh = hs.annual, estimate = hs.estimate, heated_m2 = hs.area_m2,
		parts_wk = hs.parts, parts_kwh = hs.parts_kwh, months = hs.months,
		incomplete = x.incomplete, rooms = {}, types = {}}
	o.missing = {}
	for k in pairs(x.missing) do
		o.missing[#o.missing + 1] = k
	end
	table.sort(o.missing)
	for id, R in pairs(x.rooms) do
		o.rooms[#o.rooms + 1] = {id = id, heat_loss_wk = R.h, design_w = R.design_w,
			design_t = R.design_t, parts_wk = R.parts, counted = R.counted}
	end
	table.sort(o.rooms, function(a, b) return a.id < b.id end)
	for id, t in pairs(x.types) do
		o.types[#o.types + 1] = {id = id, u = t.u or t.ground_u, upper_r = t.upper,
			lower_r = t.lower, reference = t.ref}
	end
	table.sort(o.types, function(a, b) return a.id < b.id end)
	local cond = {}
	for _, list in pairs(E.condense_derive().types) do
		for _, r in ipairs(list) do
			cond[#cond + 1] = {kind = r.kind, id = r.id, type = r.t.id, room = r.room,
				verdict = r.verdict, max_g_m2 = r.max_g, mould_index = r.mould}
		end
	end
	-- (by id, kind, room: a consistent order, or sort's "invalid order
	-- function" on a plan where an id's rows run against the kinds')
	table.sort(cond, function(a, b)
		if a.id ~= b.id then
			return a.id < b.id
		elseif a.kind ~= b.kind then
			return a.kind < b.kind
		end
		return tostring(a.room) < tostring(b.room)
	end)
	return o, cond
end

-- For a check: "event fp_energy window <wall> <along> <w> <h> <sill> <u
-- x100> <g x100>", a window in the wall (the n:th by id), its definition
-- of its own, logged "fp_energy: window <err>"; "doors <u x100>", every
-- door's U; "walls <wall type's name, - undefined> <n> ...", the n:th
-- walls by id given it, inner side left; "room2", a room Cool at 10 °C
-- north of event fp_struct fixture's (0 3000 to 4000 5500, its west wall
-- split at z 4250), logged "fp_energy: room2 <err>"; "set <int> <v>", the
-- plan's setting, logged "fp_energy: set <err>"; "tab", Structure's
-- Energy tab;
-- "colour <none|u|mould> [floor|ceiling]"; "colours", the colouring's
-- "fp_energy: colour wall|room <id> <r> <g> <b>" (a room "none"
-- untinted), then "fp_energy: colours end"; "dump": the plan's "fp_energy:
-- psi <name> <thousandths> ...", each type's "fp_energy: type
-- <id> u <u> upper <R'> lower <R''> ref <ref> ground <u>", each room's
-- "fp_energy: room <id> h <W/K> design_t <> design_w <W> <part> <W/K>
-- ...", each element's "fp_energy: el <room> <cat> <id> to <to> a <m2> u
-- <u> b <b> h <W/K>", the house's "fp_energy: house h <> design_w <>
-- annual <> estimate <0|1> area <> h_annual <>", "fp_energy: part <cat>
-- <W/K> <kWh>", "fp_energy: month <m> loss <> internal <> solar <> eta <>
-- need <>", "fp_energy: incomplete walls <ids> floors <ids> ceilings
-- <ids> missing <cats>", then "fp_energy: end"
local function f4(v)
	return v == nil and "-" or type(v) == "number" and string.format("%.4f", v) or tostring(v)
end
magic.SubscribeToEvent("command_seq:fp_energy", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local d = E.doc
	local walls = d.of_type("wall")
	table.sort(walls, function(x, y) return x.id < y.id end)
	if a[1] == "window" then
		local n = {}
		for k = 2, 8 do
			n[k] = tonumber(a[k])
		end
		n[2] = walls[n[2]].id
		local def = d.placeholder()
		send({{op = "create", ent = {id = def, type = "definition", ints = {kind = KIND_WINDOW,
				w = n[4], h = n[5], u_value = n[7], g_value = n[8]}}},
			{op = "create", ent = {id = d.placeholder(), type = "instance", ints = {def = def,
				host = n[2], along = n[3], sill = n[6]}}}}, function(err)
			log:info("fp_energy: window " .. (err == "" and "ok" or err))
		end)
	elseif a[1] == "doors" then
		local ops = {}
		for _, e in ipairs(d.of_type("definition")) do
			if e.ints.kind == KIND_DOOR then
				ops[#ops + 1] = {op = "set", ent = {id = e.id, ints = {u_value = tonumber(a[2])}}}
			end
		end
		send(ops, function(err) log:info("fp_energy: doors " .. (err == "" and "ok" or err)) end)
	elseif a[1] == "walls" then
		local t = 0
		for _, e in ipairs(X.types(10)) do
			t = X.type_name(e) == a[2] and e.id or t
		end
		local ops = {}
		for k = 3, #a do
			ops[#ops + 1] = {op = "set", ent = {id = walls[tonumber(a[k])].id,
					ints = {structure = t, structure_flip = 0}}}
		end
		send(ops, function(err) log:info("fp_energy: walls " .. (err == "" and "ok" or err)) end)
	elseif a[1] == "room2" then
		-- (north of event fp_struct fixture's room: its north wall shared)
		local n, ops, w1 = {}, {}, walls[1].ints
		for _, e in ipairs(d.of_type("node")) do
			n[e.ints.x .. " " .. e.ints.z] = e.id
		end
		local ids = {n["4000 3000"], d.placeholder(), d.placeholder(), d.placeholder(),
			n["0 3000"]}
		for k, p in ipairs({{4000, 5500}, {0, 5500}, {0, 4250}}) do
			ops[#ops + 1] = {op = "create", ent = {id = ids[k + 1], type = "node",
					ints = {x = p[1], z = p[2]}}}
		end
		for k = 1, 4 do
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "wall",
					ints = {a = ids[k], b = ids[k + 1], thickness = 120,
					mat_left = w1.mat_left, mat_right = w1.mat_right}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "room",
				ints = {mat_floor = w1.mat_left, mat_ceiling = w1.mat_left, hv_heat = 1,
				hv_temp = 100}, strs = {name = "Cool"},
				lists = {nodes = {ids[5], ids[1], ids[2], ids[3], ids[4]}}}}
		send(ops, function(err) log:info("fp_energy: room2 " .. (err == "" and "ok" or err)) end)
	elseif a[1] == "set" then
		send({{op = "set", ent = {id = d.settings().id, ints = {[a[2]] = tonumber(a[3])}}}},
				function(err) log:info("fp_energy: set " .. (err == "" and "ok" or err)) end)
	elseif a[1] == "tab" then
		S.stab = "energy"
		refresh_panels()
	elseif a[1] == "colour" then
		S.colour_by, S.colour_slab = a[2], a[3] or S.colour_slab
		refresh_panels()
	elseif a[1] == "colours" then
		colour_key = nil
		E.energy_colour()
		for _, k in ipairs({"walls", "rooms"}) do
			local ids = {}
			for id in pairs(colours[k]) do
				ids[#ids + 1] = id
			end
			table.sort(ids)
			for _, id in ipairs(ids) do
				local c = colours[k][id]
				log:info("fp_energy: colour " .. k:sub(1, -2) .. " " .. id .. " " .. (c and
						string.format("%.3f %.3f %.3f", c[1], c[2], c[3]) or "none"))
			end
		end
		log:info("fp_energy: colours end")
	elseif a[1] == "dump" then
		cache = nil
		local x = derive()
		local st, ps = E.settings(), {}
		for _, k in ipairs({"corner", "roof", "mid", "ground", "crawl", "open"}) do
			ps[#ps + 1] = k .. " " .. st["en_psi_" .. k]
		end
		log:info("fp_energy: psi " .. table.concat(ps, " "))
		local ids = {}
		for id in pairs(x.types) do
			ids[#ids + 1] = id
		end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local t = x.types[id]
			log:info(string.format("fp_energy: type %d u %s upper %s lower %s ref %s ground %s " ..
					"rf %s", id, f4(t.u), f4(t.upper), f4(t.lower), f4(t.ref), f4(t.ground_u), f4(t.rf)))
		end
		ids = {}
		for id in pairs(x.rooms) do
			ids[#ids + 1] = id
		end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local R, p = x.rooms[id], {}
			for _, k in ipairs(CATS) do
				p[#p + 1] = k .. " " .. f4(R.parts[k])
			end
			log:info(string.format("fp_energy: room %d h %s design_t %s design_w %s counted %s %s",
					id, f4(R.h), f4(R.design_t), f4(R.design_w), tostring(R.counted),
					table.concat(p, " ")))
		end
		for _, e in ipairs(x.els) do
			log:info(string.format("fp_energy: el %d %s %s to %s a %s u %s b %s h %s %s", e.room,
					e.cat, tostring(e.id or e.what or "-"), tostring(e.to), f4(e.a), f4(e.u), f4(e.b),
					f4(e.h), e.what or (e.estimated and "estimated" or "")))
		end
		local hs = x.house
		log:info(string.format("fp_energy: house h %s design_w %s annual %s estimate %d area %s " ..
				"h_annual %s", f4(hs.h), f4(hs.design_w), f4(hs.annual), hs.estimate and 1 or 0,
				f4(hs.area_m2), f4(hs.h_annual)))
		for _, k in ipairs(CATS) do
			log:info("fp_energy: part " .. k .. " " .. f4(hs.parts[k]) .. " " .. f4(hs.parts_kwh[k]))
		end
		for m, v in ipairs(hs.months) do
			log:info(string.format("fp_energy: month %d loss %s internal %s solar %s eta %s need %s",
					m, f4(v.loss), f4(v.internal), f4(v.solar), f4(v.eta), f4(v.need)))
		end
		local miss = {}
		for k in pairs(x.missing) do
			miss[#miss + 1] = k
		end
		table.sort(miss)
		log:info("fp_energy: incomplete walls " .. table.concat(x.incomplete.walls, ",") ..
				" floors " .. table.concat(x.incomplete.floors, ",") .. " ceilings " ..
				table.concat(x.incomplete.ceilings, ",") .. " missing " .. table.concat(miss, ","))
		log:info("fp_energy: end")
	end
end)
end
