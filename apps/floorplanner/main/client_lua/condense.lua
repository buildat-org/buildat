-- Buildat: apps/floorplanner/main/client_lua/condense.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_STRUCT_CONDENSE] Condensation** ([FP_STRUCTURE_Q] C1-C5): each
-- wall type by each room it bounds and each slab type by each room it is
-- the floor or ceiling of, ISO 13788's monthly method (a Glaser profile a
-- month over the 12 of the plan's climate, condensate carried from month to
-- month) and the VTT mould model at timber and wood-based interfaces;
-- warnings in Structure's palette, the type editor (its worst room, with
-- the diagram), the wall's and the room's panels. Figures and equations
-- from doc/plan/floorplanner_structure_data.md (sections 6-9) and ISO
-- 13788:2012 clauses 6 (interstitial condensation, the monthly method);
-- the conditions from E.cond_derive (conditions.lua), the layers and their
-- material data from tool_structure.lua (E.struct_x).
-- simplified: steady state at the month's mean (no sorption storage, no
-- liquid transport, no air leakage); the upgrade is EN 15026 transient
-- with material curves and hourly years. Interstitial only: the surfaces'
-- own condensation (ISO 13788 clause 5, fRsi) not checked.
return function(E)
local S, M, magic, panel, log, geom = E.S, E.M, E.magic, E.panel, E.log, E.geom
local refresh_panels = E.refresh_panels
local X = E.struct_x
local psat = E.psat
local WARN_COL = magic.Color(1, 0.6, 0.4)
local HEAD_COL = magic.Color(1.0, 0.75, 0.3)
local MONTHS = {"January", "February", "March", "April", "May", "June", "July",
		"August", "September", "October", "November", "December"}
local DAYS = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
-- ISO 13788's vapour permeability of still air, kg/(m s Pa)
local D0 = 2e-10
-- Surface resistances m2K/W, structure data 9 ([UARVO] table 2): heat
-- flow up (a ceiling), horizontal (a wall), down (a floor); outdoors
local RSI = {ceiling = 0.10, wall = 0.13, floor = 0.17}
local RSE = 0.04
-- A closed air layer's R (structure data 9, [UARVO] table 3: 20-300 mm,
-- horizontal flow 0.18, upward at most 0.16)
local R_AIR = {ceiling = 0.16, wall = 0.18, floor = 0.18}
-- A brick core's (tool_structure's BRICKS): lambda, mu, mould class.
-- Clay brick structure data 9 ([UARVO] 0.60-0.70 solid, mu 5-9 [LAINE]);
-- the rest [as], no table value read
local BRICK = {[0] = {0.6, 7, "MR"}, {0.12, 6, "MR"}, {1.0, 20, "MR"}, {1.0, 20, "MR"}}
-- Softwood: logs ([UARVO] 0.13 at 500 kg/m3, mu 50 [ISO via LAINE])
local WOOD = {0.13, 50, "VS"}

-- **The VTT mould model**, the sensitivity class version (structure data
-- 7, [OJ2010] eqs. 1-10, table 4): k1 below M 1, k1 from M 1, A, B, C, and
-- C_mat the decline's (table 6: 1 for pine, the original model's; the
-- sensitive class's 0.5 [as], the table names no class)
local VTT = {VS = {1, 2, 1, 7, 2, 1}, S = {0.578, 0.386, 0.3, 6, 1, 0.5}}
local RANK = {VS = 4, S = 3, MR = 2, R = 1}
local function worse(a, b)
	return (RANK[a] or 0) >= (RANK[b] or 0) and a or b
end
-- The critical RH (%) at t °C, wood's (eq. 1, RH_min 80)
local function rh_crit(t)
	return t <= 20 and ((-0.00267 * t + 0.160) * t - 3.13) * t + 100 or 80
end
-- The mould index after `hours` at t °C and rh % from m; since: the hours
-- since conditions turned unfavourable (nil: they are not). Returns m and
-- the new since.
local function mould_step(c, m, t, rh, hours, since)
	local rc = rh_crit(t)
	if t > 0 and rh > rc then
		-- eq. 2 per hour (b0 168, [BERGER]), W 0 and SQ 0 (pine, sawn: the
		-- classes' base); k2 by eq. 4 with M_max by eq. 8; in day steps
		local q = (rc - rh) / (rc - 100)
		local mmax = c[3] + c[4] * q - c[5] * q * q
		local rate = 1 / (168 * math.exp(-0.68 * math.log(t) - 13.9 * math.log(rh) + 66.02))
		while hours > 0 do
			local dt = math.min(24, hours)
			m = m + (m < 1 and c[1] or c[2]) * math.max(1 - math.exp(2.3 * (m - mmax)), 0) *
					rate * dt
			hours = hours - dt
		end
		return m, nil
	end
	-- The decline (eq. 9, 10): -0.00133 1/h for 6 h, 0 to 24 h, then
	-- -0.000667 1/h
	local function dec(a)
		return 0.00133 * math.min(a, 6) + 0.000667 * math.max(a - 24, 0)
	end
	since = since or 0
	return math.max(0, m - c[6] * (dec(since + hours) - dec(since))), since + hours
end
-- The worst index over a year of 12 monthly {t, rh}, run year after year
-- from 0 until the year's end changes under 0.005 (10 years at most):
-- the worst and the years run
-- simplified: the model is fitted on hourly series; monthly means
-- understate the peaks (a humid week in a dry month)
local function mould_years(cls, series)
	local c, m, since, worst, last = VTT[cls], 0, nil, 0, -1
	for y = 1, 10 do
		for k = 1, 12 do
			m, since = mould_step(c, m, series[k][1], series[k][2], DAYS[k] * 24, since)
			worst = math.max(worst, m)
		end
		if math.abs(m - last) < 0.005 then
			return worst, y
		end
		last = m
	end
	return worst, 10
end

-- **A month's Glaser profile** (ISO 13788 6.2-6.4) through el (inside
-- first, each {R m2K/W, sd m}) between the room's ti, pi and the outside's
-- te, pe (°C, Pa), surface resistances rsi, rse; wet[j]: interface j
-- (between el[j] and el[j + 1]) holds condensate, its pressure the
-- saturation's. Returns {t, ps, p, x (the sd from inside)} at the
-- interfaces 0 (the inner surface) to #el (the outer), g[j] kg/(m2 s) at
-- each interface that condenses (+) or dries (-)
local function profile(el, rsi, rse, b, wet)
	local ti, pi, te, pe = b[1], b[2], b[3], b[4]
	local n, rt = #el, rsi + rse
	for k = 1, n do
		rt = rt + el[k].R
	end
	local t, x, ps, v = {[0] = ti - (ti - te) * rsi / rt}, {[0] = 0}, {}, {}
	local r = rsi
	for k = 1, n do
		r = r + el[k].R
		t[k], x[k] = ti - (ti - te) * r / rt, x[k - 1] + math.max(el[k].sd, 1e-6)
	end
	for j = 0, n do
		ps[j], v[j] = psat(t[j]), psat(t[j])
	end
	v[0], v[n] = pi, pe
	-- The pressure: the taut line from pi to pe under the saturation at the
	-- interfaces (their lower convex hull), held at the wet ones
	local hull = {0}
	for j = 1, n do
		while #hull >= 2 and not wet[hull[#hull]] do
			local a, c = hull[#hull - 1], hull[#hull]
			if (v[c] - v[a]) * (x[j] - x[a]) >= (v[j] - v[a]) * (x[c] - x[a]) then
				hull[#hull] = nil
			else
				break
			end
		end
		hull[#hull + 1] = j
	end
	local p, g = {}, {}
	for k = 1, #hull - 1 do
		local a, c = hull[k], hull[k + 1]
		for j = a, c do
			p[j] = v[a] + (v[c] - v[a]) * (x[j] - x[a]) / (x[c] - x[a])
		end
	end
	for k = 2, #hull - 1 do
		local a, j, c = hull[k - 1], hull[k], hull[k + 1]
		g[j] = D0 * ((v[a] - v[j]) / (x[j] - x[a]) - (v[j] - v[c]) / (x[c] - x[j]))
	end
	return {t = t, ps = ps, p = p, x = x, g = g}
end

-- **ISO 13788's year** (6.5): months[m] = {ti, pi, te, pe}. Started in the
-- first month that condenses after one that does not, with nothing held
-- before it; condensate carried month to month, dried at the interfaces
-- holding it. (Not a literal run from "the month before": that month
-- condenses nothing with nothing held, so both give the repeating year's
-- answer; they can differ only in threshold cases, a month that condenses
-- only with condensate already held.)
-- Returns {verdict "none" | "dries" (dries out within the year) |
-- "accumulates" (some left after the 12), max_g (g/m2, the most held at
-- once), at (its interface), month (when), prof[m] (each month's profile,
-- held[j] g/m2 after it)}
-- simplified: an interface drying out within a month is held at
-- saturation for the whole month (ISO 13788 splits the month)
local function year(el, rsi, rse, months)
	local cond = {}
	for m = 1, 12 do
		cond[m] = next(profile(el, rsi, rse, months[m], {}).g) ~= nil
	end
	local start
	for m = 1, 12 do
		start = start or cond[m] and not cond[(m + 10) % 12 + 1] and m
	end
	local held, prof, out = {}, {}, {verdict = "none", max_g = 0}
	for k = 0, 11 do
		local m = ((start or 1) + k - 1) % 12 + 1
		local wet = {}
		for j, v in pairs(held) do
			wet[j] = v > 0 or nil
		end
		local pr = profile(el, rsi, rse, months[m], wet)
		for j, g in pairs(pr.g) do
			held[j] = math.max(0, (held[j] or 0) + g * DAYS[m] * 86400 * 1000)
		end
		local sum, at = 0, nil
		pr.held = {}
		for j, v in pairs(held) do
			sum, pr.held[j] = sum + v, v
			at = (not at or v > held[at]) and v > 0 and j or at
		end
		if sum > out.max_g then
			out.max_g, out.at, out.month = sum, at, m
		end
		prof[m] = pr
	end
	local left = 0
	for _, v in pairs(held) do
		left = left + v
	end
	out.verdict = left > 0 and "accumulates" or out.max_g > 0 and "dries" or "none"
	out.prof = prof
	return out
end

-- **A check** of the path el between month boundaries: year()'s, plus the
-- worst month (the most held, or the highest RH at an interface), the
-- worst mould index at the interfaces by a VS or S material (mould,
-- mould_at, mould_years) and the inner:outer sd ratio about the layer of
-- the most thermal resistance (ratio). outer: the class at the outer face
-- (#el) when it is to a ventilated space (a crawl space, a cold attic, a
-- wall's ventilated gap), its own and what was cut beyond it; that face
-- at its surface temperature and the outside's vapour
-- simplified: a cut framing's members (log beams) taken at that face's
-- temperature, a little warmer than the space's air
local function check(el, rsi, rse, months, outer)
	local res = year(el, rsi, rse, months)
	local n = #el
	if not res.month then
		local top = -1
		for m = 1, 12 do
			local pr = res.prof[m]
			for j = 1, n - 1 do
				if pr.p[j] / pr.ps[j] > top then
					top, res.month = pr.p[j] / pr.ps[j], m
				end
			end
		end
		res.month = res.month or 1
	end
	res.mould = 0
	for j = 1, outer and n or n - 1 do
		local cls = j < n and worse(el[j].mould, el[j + 1].mould) or outer
		if VTT[cls] then
			local series = {}
			for m = 1, 12 do
				local pr = res.prof[m]
				series[m] = {pr.t[j], math.min(100, pr.p[j] / pr.ps[j] * 100)}
			end
			local v, y = mould_years(cls, series)
			if not res.mould_at or v > res.mould then
				res.mould, res.mould_at, res.mould_years = v, j, y
			end
		end
	end
	local main = 1
	for k = 2, n do
		main = el[k].R > el[main].R and k or main
	end
	local inner, outer = 0, 0
	for k = 1, n do
		inner = inner + (k < main and el[k].sd or 0)
		outer = outer + (k > main and el[k].sd or 0)
	end
	res.ratio = outer > 0 and inner / outer or math.huge
	res.main = main
	return res
end

-- **Self-check** against hand-computed cases (the figures worked out by
-- hand from the equations above, ISO 13788's psat): three layers, R 0.1,
-- 4, 0.1 and sd 0.1, 0.1, 1 between 20 °C 1200 Pa and 0 °C 500 Pa
-- condense at the second interface (1.2 m sd from inside: 0.2): T there
-- 0.6407 °C, psat 639.6 Pa, g 2e-10 (560.4/0.2 - 139.6/1) = 5.325e-7
-- kg/(m2 s), 1426 g/m2 in 31 days; at 20 / 15 °C, 1000 Pa both sides it
-- dries 2e-10 ((1000 - 1721.9)/0.2 - (1721.9 - 1000)/1) = -8.664e-7.
do
	local el = {{R = 0.1, sd = 0.1}, {R = 4, sd = 0.1}, {R = 0.1, sd = 1}}
	local pr = profile(el, 0.13, 0.04, {20, 1200, 0, 500}, {})
	local function near(a, b, tol)
		return math.abs(a - b) <= tol * math.abs(b)
	end
	assert(near(pr.t[2], 0.6407, 1e-3) and near(pr.ps[2], 639.6, 1e-3) and
			near(pr.g[2], 5.325e-7, 2e-3) and pr.g[1] == nil and
			near(pr.g[2] * 31 * 86400 * 1000, 1426.3, 2e-3), "condensation self-check")
	pr = profile(el, 0.13, 0.04, {20, 1000, 15, 1000}, {[2] = true})
	assert(near(pr.g[2], -8.664e-7, 2e-3), "drying self-check")
	-- A year: January and February as the first, the rest as the second
	-- (1426.3 + 1288.3 g/m2 held, 2320.8 dried in March): dries,
	-- 2714.6 g/m2 at its most after February; every month a January's:
	-- accumulates
	local months = {}
	for m = 1, 12 do
		months[m] = m <= 2 and {20, 1200, 0, 500} or {20, 1000, 15, 1000}
	end
	local y = year(el, 0.13, 0.04, months)
	assert(y.verdict == "dries" and y.at == 2 and y.month == 2 and
			near(y.max_g, 2714.6, 2e-3), "year self-check")
	for m = 3, 12 do
		months[m] = months[1]
	end
	assert(year(el, 0.13, 0.04, months).verdict == "accumulates", "accumulation self-check")
	-- Mould: a week at 20 °C, RH 95 % on pine (VS) from 0: 168 h at
	-- 1 / (168 exp(-0.68 ln 20 - 13.9 ln 95 + 66.02)) = 1 / 332.9 an hour,
	-- k2 1 - exp(2.3 (M - 5.123)): 0.5046; a month (720 h) of decline from
	-- 1: 1 - (6 x 0.00133 + 696 x 0.000667) = 0.5278
	local m = mould_step(VTT.VS, 0, 20, 95, 168)
	assert(near(m, 0.5046, 2e-3), "mould growth self-check " .. m)
	m = mould_step(VTT.VS, 1, 20, 50, 720)
	assert(near(m, 0.5278, 1e-3), "mould decline self-check " .. m)
	log:info("fp condense: self-check ok")
end

-- **The paths**: a layer as an element {name, um, R, sd, mould (its most
-- sensitive class), look (a framed one's fill's, the diagram's colour),
-- empty (a framing with nothing between)}
-- simplified: a framed layer through its insulation, between the members
-- ([FP_STRUCTURE_Q] C3: 2D would see the members warm the sheathing); its
-- members' class with the fill's at its faces
local function element(t, l, use)
	local k = X.LAYERS[l.kind]
	local d = l.um / 1e6
	local name = X.layer_name(t, l.kind)
	if k.frame then
		if l.insul == 0 then
			return {name = name .. " (air)", um = l.um, R = R_AIR[use], sd = d,
					mould = k.mould, empty = true}
		end
		local f = X.FILLS[l.insul]
		return {name = name .. " (" .. X.INSULS[l.insul] .. ")", um = l.um,
				R = d / f.lambda, sd = f.mu * d, mould = worse(f.mould, k.mould), look = f.mould}
	end
	return {name = name, um = l.um, R = d / k.lambda, sd = X.sheet_sd(l) or k.mu * d,
			mould = k.mould}
end
-- A wall type's core: its elements
local function core(t)
	local i = t.ints
	local d = i.core_w / 1000
	if i.core <= 1 then
		-- (a timber frame's studs at the fill's faces; steel's none)
		local stud = i.core == 0 and "VS" or nil
		if i.insul == 0 then
			return {{name = "Core (air)", um = i.core_w * 1000, R = R_AIR.wall, sd = d,
					mould = stud}}
		end
		local f = X.FILLS[i.insul]
		return {{name = "Core (" .. X.INSULS[i.insul] .. ")", um = i.core_w * 1000,
				R = d / f.lambda, sd = f.mu * d, mould = worse(f.mould, stud), look = f.mould}}
	elseif i.core == 2 then
		local b = BRICK[i.brick] or BRICK[0]
		local function leaf(mm)
			return {name = "Brick", um = mm * 1000, R = mm / 1000 / b[1],
					sd = b[2] * mm / 1000, mould = b[3]}
		end
		if i.core_cavity <= 0 then
			return {leaf(i.core_w)}
		end
		local f, c = X.FILLS[i.insul], i.core_cavity / 1000
		local lw = (i.core_w - i.core_cavity) / 2
		return {leaf(lw), i.insul == 0 and {name = "Cavity (air)", um = i.core_cavity * 1000,
				R = R_AIR.wall, sd = c} or {name = "Cavity (" .. X.INSULS[i.insul] .. ")",
				um = i.core_cavity * 1000, R = c / f.lambda, sd = f.mu * c, mould = f.mould},
				leaf(lw)}
	end
	return {{name = "Logs", um = i.core_w * 1000, R = d / WOOD[1], sd = WOOD[2] * d,
			mould = WOOD[3]}}
end
-- A wall type's elements from its side A to B, the core's index
local function wall_path(t)
	local ls, out = X.layers(t), {}
	for k = #ls, 1, -1 do
		if ls[k].side == 0 then
			out[#out + 1] = element(t, ls[k], "wall")
		end
	end
	local at = #out + 1
	for _, e in ipairs(core(t)) do
		out[#out + 1] = e
	end
	for _, l in ipairs(ls) do
		if l.side == 1 then
			out[#out + 1] = element(t, l, "wall")
		end
	end
	return out, at
end
-- An exterior path's ventilated part left out: a framing with nothing
-- between outside the core (a wall's battens) or at the outer end (a
-- slab's beams open to the crawl space or attic) and what is outside it;
-- the framing when it cut (the outer surface resistance then the inner's)
-- simplified: ISO 6946's well ventilated layer (structure data 9), any
-- such framing taken as one
local function cut(el, from)
	for k = from, #el do
		if el[k].empty then
			local e = el[k]
			for j = #el, k, -1 do
				el[j] = nil
			end
			return e
		end
	end
	return nil
end
local function reversed(l)
	local out = {}
	for k = #l, 1, -1 do
		out[#out + 1] = l[k]
	end
	return out
end

local function num(v, dec)
	return (string.format("%." .. (dec or 0) .. "f", v):gsub("^%-0$", "0"))
end
-- The smallest room of `rooms` (a layout's room_data) the point is in
local function room_in(rooms, x, z)
	local best, ba = nil, math.huge
	for id, r in pairs(rooms or {}) do
		if r.gross < ba and geom.point_in_polygon(x, z, r.pts) then
			best, ba = id, r.gross
		end
	end
	return best
end
local function room_name(id)
	local r = E.doc.ents[id]
	return r and r.strs.name ~= "" and r.strs.name or "Room " .. tostring(id)
end

-- **What is checked** (C4), over every layout's walls and rooms, cached
-- by the rebuild ({walls[id], rooms[id] = {floor, ceiling}, types[id] (its
-- checks, worst first), warnings}); a check's res as check()'s plus kind
-- (wall, floor, ceiling), id (the wall's or room's), t (its type), room
-- (the room inside), other (a colder room outside), outside (what), el,
-- key; a skip {skip = why}
-- (a drag rebuilds each frame and the warnings count reads this each
-- frame: the last one's kept until it ends)
local cache_gen, cache = -1, nil
local function derive()
	if cache and (cache_gen == M.build_gen or S.drag) then
		return cache
	end
	local d = E.doc
	local cd = E.cond_derive()
	local h, rx = cd.house, cd.rooms
	local out = {walls = {}, rooms = {}, types = {}, skips = {}, warnings = {}}
	cache_gen, cache = M.build_gen, out
	-- The outdoors' month: te, pe
	local function outdoors(m)
		return h.t[m], h.rh[m] / 100 * psat(h.t[m])
	end
	-- A room's month: ti, pi (the month's outdoor vapour and its excess,
	-- at its temperature as conditions.lua's; the moisture guard's
	-- warmth by the month), nil with no air flow and moisture
	-- simplified: the excess (g/m3, its moisture over its air flow) the
	-- same each month, recomputed against the month's outdoors (not ISO
	-- 13788's humidity classes)
	-- (conditions.lua's E.cond_temp)
	local function room_month(id, m)
		if not rx[id] then
			return nil
		end
		return E.cond_temp(rx[id], outdoors(m))
	end
	local memo = {}
	-- A check of el inside `room` against outside(m) -> te, pe
	local function run(key, el, rsi, rse, room, outside, outer)
		if memo[key] ~= nil then
			return memo[key]
		end
		local months = {}
		for m = 1, 12 do
			local ti, pi = room_month(room, m)
			if not ti then
				memo[key] = false
				return false
			end
			local te, pe = outside(m)
			months[m] = {ti, pi, te, pe}
		end
		local res = check(el, rsi, rse, months, outer)
		res.el, res.months, res.key = el, months, key
		memo[key] = res
		return res
	end
	local function add(res, kind, id, t, room, other, outside)
		local r = {}
		for k, v in pairs(res) do
			r[k] = v
		end
		r.kind, r.id, r.t, r.room, r.other, r.outside = kind, id, t, room, other, outside
		local list = out.types[t.id] or {}
		out.types[t.id] = list
		list[#list + 1] = r
		return r
	end
	-- Walls
	local layers_rooms = {}
	for _, l in ipairs(E.place.layers or {}) do
		layers_rooms[l.id] = l.rooms
	end
	for _, e in ipairs(d.of_type("wall")) do
		local t = E.struct_of(e)
		local a, b = d.ents[e.ints.a], d.ents[e.ints.b]
		local f = M.wall_faces[e.id]
		if t and a and b and f then
			local rooms = layers_rooms[a.ints.layout]
			local ax, az, bx, bz = a.ints.x, a.ints.z, b.ints.x, b.ints.z
			local l = math.max(geom.len(bx - ax, bz - az), 1)
			local function side(sgn)
				local dd = (geom.type_thickness(t) + 20) * sgn / l
				return room_in(rooms, (ax + bx) / 2 - (bz - az) * dd, (az + bz) / 2 + (bx - ax) * dd)
			end
			-- (side A on the left face unless flipped)
			local left, right = side(1), side(-1)
			local ra, rb = left, right
			local oa, ob = f.out_left, f.out_right
			if e.ints.structure_flip == 1 then
				ra, rb, oa, ob = right, left, ob, oa
			end
			local res, why
			if ra and rb then
				local ta, tb = rx[ra] and rx[ra].effective_t, rx[rb] and rx[rb].effective_t
				if ta and tb and math.abs(ta - tb) >= 5 then
					local room, other, el = ra, rb, wall_path(t)
					if tb > ta then
						room, other, el = rb, ra, reversed(el)
					end
					res = run(t.id .. ":i" .. (room == ra and "a" or "b") .. room .. ":" .. other,
							el, RSI.wall, RSI.wall, room,
							function(m)
						local ot, op = room_month(other, m)
						if not ot then
							return outdoors(m)
						end
						return ot, op
					end)
					res = res and add(res, "wall", e.id, t, room, other, room_name(other))
				else
					why = "Interior wall: its rooms under 5 K apart, not checked"
				end
			elseif (ra or rb) and (oa or ob) then
				local room = ra or rb
				local el, at = wall_path(t)
				if not ra then
					el, at = reversed(el), #el - at + 1
				end
				local vent = cut(el, at + 1)
				res = run(t.id .. ":e" .. (ra and "a" or "b") .. room, el, RSI.wall,
						vent and RSI.wall or RSE, room, outdoors,
						vent and worse(el[#el].mould, vent.mould))
				res = res and add(res, "wall", e.id, t, room, nil, "outdoors")
			else
				why = "No room on either face or outside: not checked"
			end
			out.walls[e.id] = res or {skip = why or "No air flow in its room: not checked"}
			out.skips[t.id] = out.walls[e.id].skip or out.skips[t.id]
		end
	end
	-- Floors and ceilings
	for _, r in ipairs(d.of_type("room")) do
		local x = {}
		out.rooms[r.id] = x
		for _, use in ipairs({"floor", "ceiling"}) do
			local t = X.slab_of(r, use)
			local by = t and t.ints.beyond
			if by == 0 then
				x[use] = {skip = "On ground: not checked (moisture from the soil, outside " ..
						"the vapour method)"}
			elseif by == 4 then
				x[use] = {skip = "A heated room beyond: no check"}
			elseif by == 5 then
				x[use] = {skip = "An unheated room beyond: not checked (its conditions " ..
						"unknown)"}
			elseif t then
				local el = {}
				for _, l in ipairs(X.layers(t)) do
					el[#el + 1] = element(t, l, use)
				end
				-- (bottom up: a floor's room is on top)
				if use == "floor" then
					el = reversed(el)
				end
				local vent = by ~= 3 and #el > 0 and cut(el, #el)
				-- (the outer face to the crawl space or attic, and the cut beams)
				local outer = by ~= 3 and #el > 0 and worse(el[#el].mould, vent and vent.mould)
				-- simplified: crawl space and cold attic as fixed temperature
				-- factors b (structure data 6), the outdoors' vapour
				local b = by == 1 and h.b_crawl or by == 2 and h.b_attic or 1
				local res = #el > 0 and run(t.id .. ":" .. use .. r.id, el, RSI[use],
						by == 3 and RSE or RSI[use], r.id, function(m)
					local te, pe = outdoors(m)
					local ti = room_month(r.id, m)
					return ti - b * (ti - te), pe
				end, outer)
				x[use] = #el == 0 and {skip = "No layers: not checked"} or
						res and add(res, use, r.id, t, r.id, nil, X.BEYOND[by]) or
						{skip = "No air flow in the room: not checked"}
			end
			if t and x[use].skip then
				out.skips[t.id] = x[use].skip
			end
		end
	end
	-- Worst first, and the warnings
	local VERDICT = {accumulates = 3, dries = 2, none = 0}
	local function score(r)
		return VERDICT[r.verdict] * 1e6 + (r.mould >= 1 and 1e5 or 0) + r.max_g + r.mould
	end
	for _, list in pairs(out.types) do
		table.sort(list, function(a, b)
			local sa, sb = score(a), score(b)
			return sa ~= sb and sa > sb or sa == sb and a.id < b.id
		end)
		-- (short: the palette's vertical layout keeps the width of the
		-- longest text it was given, clipped or not; the panels say it whole)
		for _, r in ipairs(list) do
			if r.verdict ~= "none" or r.mould >= 1 then
				out.warnings[#out.warnings + 1] = {kind = "condense", id = r.id,
						text = (r.kind == "wall" and "Wall " .. r.id .. ", " ..
						room_name(r.room) or room_name(r.room) .. "'s " .. r.kind) .. ": " ..
						(r.verdict == "accumulates" and "accumulates" or r.verdict == "dries" and
						"may condense" or "") .. (r.verdict ~= "none" and r.mould_at and ", " or "") ..
						(r.mould_at and "mould index " .. num(r.mould, 1) or "")}
			end
		end
	end
	table.sort(out.warnings, function(a, b) return a.text < b.text end)
	return out
end

local function between(r, j)
	return j < #r.el and "between " .. r.el[j].name .. " and " .. r.el[j + 1].name or
			"on the outer face of " .. r.el[j].name
end
-- **What a check found**, a line: the verdict and the mould index
local function found(r)
	local s = r.verdict == "accumulates" and "condensate accumulates year over year, up to " ..
			num(r.max_g) .. " g/m2 " .. between(r, r.at) or r.verdict == "dries" and
			"may condense " .. between(r, r.at) .. ", up to " .. num(r.max_g) ..
			" g/m2, dries out within the year" or "no condensation in any month"
	if r.mould_at then
		s = s .. "; mould index " .. num(r.mould, 1) .. " " .. between(r, r.mould_at)
	end
	return s
end

-- Lines of a text about the panel's width, indented after the first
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
local function ratio_text(r)
	return "Inner:outer sd " .. (r.ratio == math.huge and "all inside" or
			num(r.ratio, r.ratio < 10 and 1 or 0) .. ":1") .. " about " ..
			r.el[r.main].name .. " (the old 5:1 rule; Vinha 2007: often not enough " ..
			"with open sheathing)"
end
-- A check's lines into w: what it is against, the verdict, the mould and
-- the ratio
local function lines(w, r)
	if r.skip then
		wrapped(w, r.skip)
		return
	end
	local bad = r.verdict ~= "none" or r.mould >= 1
	wrapped(w, (r.kind == "wall" and "Wall " .. r.id .. ", " or "") .. room_name(r.room) ..
			" against " .. (r.other and "the colder " .. r.outside or r.outside) .. ": " ..
			found(r), bad and WARN_COL or nil)
	wrapped(w, ratio_text(r))
end

-- **The diagram** ([FP_STRUCTURE_Q] C5, drawn as admin_pages.lua's
-- Statistics graphs): the check's layers to scale, room air left and the
-- outside right, its temperature (orange), vapour pressure (white) and
-- saturation (cyan) lines at a month (the worst first, the arrows through
-- the 12), interfaces holding condensate red, timber and wood-based layers
-- brown; the values under the pointer in its line
local DW, DH, AIR = 360, 140, 16
local C_BG, C_AIR, C_EDGE, C_WET = "\28\28\28", "\38\42\52", "\110\110\110", "\230\60\60"
local C_LAYER = {"\58\58\58", "\72\72\72"}
local C_WOOD = {"\84\66\44", "\100\80\54"}
local C_T, C_P, C_PS = "\240\150\60", "\235\235\235", "\90\200\230"
local diag = nil -- {el, label, r, m} of the diagram up now
-- The column's place: the element k (0 the room's air, #el + 1 the
-- outside's) and the fraction across it
local function column(r, c)
	local total = 0
	for _, e in ipairs(r.el) do
		total = total + e.um
	end
	local um = (c - AIR) / (DW - 2 * AIR) * total
	if um < 0 then
		return 0, 0, um
	elseif um >= total then
		return #r.el + 1, 0, um
	end
	local at = 0
	for k, e in ipairs(r.el) do
		if um < at + e.um then
			return k, (um - at) / e.um, um
		end
		at = at + e.um
	end
	return #r.el, 1, um
end
-- T, p and psat at a column at month m
local function values(r, m, c)
	local k, f = column(r, c)
	local pr, b = r.prof[m], r.months[m]
	if k == 0 then
		return b[1], b[2], psat(b[1])
	elseif k > #r.el then
		return b[3], b[4], psat(b[3])
	end
	local t = pr.t[k - 1] + (pr.t[k] - pr.t[k - 1]) * f
	return t, pr.p[k - 1] + (pr.p[k] - pr.p[k - 1]) * f, psat(t)
end
-- The image's RGB and its scales' ends
local function diagram_pixels(r, m)
	local b = r.months[m]
	local tlo, thi = math.min(b[1], b[3]) - 1, math.max(b[1], b[3]) + 1
	local phi = math.max(psat(b[1]), b[2], psat(b[3])) * 1.05
	local px = {}
	local edges, wet = {}, {}
	local at, total = 0, 0
	for _, e in ipairs(r.el) do
		total = total + e.um
	end
	for k, e in ipairs(r.el) do
		at = at + e.um
		if k < #r.el then
			local c = AIR + math.floor(at / total * (DW - 2 * AIR) + 0.5)
			edges[c] = true
			-- (3 px: one is lost beside the layers' colours)
			if (r.prof[m].held[k] or 0) > 0 or (r.prof[m].g[k] or 0) > 0 then
				wet[c - 1], wet[c], wet[c + 1] = true, true, true
			end
		end
	end
	for c = 0, DW - 1 do
		local k, f = column(r, c)
		local e = r.el[k]
		local look = e and (e.look or e.mould)
		local col = (k == 0 or k > #r.el) and C_AIR or
				((look == "VS" or look == "S") and C_WOOD or C_LAYER)[k % 2 + 1]
		col = wet[c] and C_WET or edges[c] and C_EDGE or col
		for y = 0, DH - 1 do
			px[y * DW + c + 1] = col
		end
	end
	local function y_of(v, lo, hi)
		return math.max(0, math.min(DH - 1, math.floor((1 - (v - lo) / (hi - lo)) * (DH - 1) + 0.5)))
	end
	local prev
	for c = 0, DW - 1 do
		local t, p, ps = values(r, m, c)
		local cur = {y_of(t, tlo, thi), y_of(p, 0, phi), y_of(ps, 0, phi)}
		for i, colr in ipairs({C_T, C_P, C_PS}) do
			local y0 = prev and prev[i] or cur[i]
			for y = math.min(y0, cur[i]), math.max(y0, cur[i]) do
				px[y * DW + c + 1] = colr
			end
		end
		prev = cur
	end
	return table.concat(px), tlo, thi, phi
end
local function diagram(w, r)
	local m = S.cd_key == r.key and S.cd_month or r.month
	S.cd_key, S.cd_month = r.key, m
	panel.label(w, "Diagram: " .. room_name(r.room) .. (r.kind == "wall" and ", wall " ..
			r.id or "'s " .. r.kind) .. ", " .. MONTHS[m] .. (m == r.month and " (the worst)" or ""),
			HEAD_COL)
	local row = panel.row(w)
	for _, a in ipairs({{"◀ Month", -1}, {"Month ▶", 1}}) do
		panel.keep(function() return panel.button(row, a[1], function()
			S.cd_month = (m + a[2] - 1) % 12 + 1
			log:info("fp condense: month " .. S.cd_month)
			refresh_panels()
		end) end)
	end
	local data, tlo, thi, phi = diagram_pixels(r, m)
	local img = magic.Image:new()
	img:SetSize(DW, DH, 3)
	magic.image_set_data(img, DW, DH, 3, data)
	local tex = magic.Texture2D:new()
	tex:SetData(img)
	local b = w:CreateChild("BorderImage")
	b.texture = tex
	b:SetFixedSize(DW, DH)
	wrapped(w, "Orange T " .. num(tlo) .. "..." .. num(thi) .. " °C; white p, cyan psat 0..." ..
			num(phi) .. " Pa; red: condensate; brown: timber, wood-based")
	-- (two short lines: a longer text would widen the palette for good)
	diag = {el = b, label = panel.label(w, "Point at the diagram"),
			label2 = panel.label(w, "  for its values there"), r = r, m = m}
	local b0 = r.months[m]
	wrapped(w, "Room " .. num(b0[1], 1) .. " °C RH " .. num(b0[2] / psat(b0[1]) * 100) ..
			" %, outside " .. num(b0[3], 1) .. " °C RH " .. num(b0[4] / psat(b0[3]) * 100) .. " %")
	wrapped(w, r.mould_at and "Mould index at timber surfaces: " .. num(r.mould, 1) .. " " ..
			between(r, r.mould_at) .. " (worst over " .. r.mould_years .. " years; " ..
			"monthly means understate it)" or "No timber or wood-based interface")
	wrapped(w, ratio_text(r))
	log:info(string.format("fp condense: diagram %s month %d %dx%d", r.key, m, DW, DH))
end
magic.SubscribeToEvent("MouseMove", function()
	if not diag then
		return
	end
	-- (gone with the panel's last rebuild: reads as an error)
	local ok, p, s = pcall(function() return diag.el.screenPosition, diag.el.size end)
	if not ok then
		diag = nil
		return
	end
	local mp = magic.input:GetMousePosition()
	local sc = magic.ui.scale
	local ux, uy = mp.x / sc, mp.y / sc
	if s.x <= 0 or ux < p.x or uy < p.y or ux >= p.x + s.x or uy >= p.y + s.y then
		return
	end
	local c = math.floor((ux - p.x) / s.x * DW)
	local r, m = diag.r, diag.m
	local k, _, um = column(r, c)
	local t, pv, ps = values(r, m, c)
	diag.label:SetText(k == 0 and "Room air" or k > #r.el and "Outside" or
			r.el[k].name .. ", " .. num(um / 1000) .. " mm")
	diag.label2:SetText("  " .. num(t, 1) .. " °C, p " .. num(pv) .. " Pa, psat " .. num(ps) ..
			" Pa, RH " .. num(math.min(100, pv / ps * 100)) .. " %")
end)

-- **In the type editor**: the type's worst check, how many more, the
-- diagram
function E.condense_editor(w, t)
	diag = nil
	panel.label(w, "Condensation (ISO 13788, monthly)", HEAD_COL)
	local x = derive()
	local list = x.types[t.id]
	if not list then
		wrapped(w, x.skips[t.id] or "Not checked: no room uses it")
		return
	end
	local worst = list[1]
	local bad = 0
	for _, r in ipairs(list) do
		bad = bad + ((r.verdict ~= "none" or r.mould >= 1) and 1 or 0)
	end
	wrapped(w, #list .. (#list == 1 and " check" or " checks") .. " (each room it bounds), " ..
			bad .. " with a warning; the worst:")
	lines(w, worst)
	diagram(w, worst)
end
-- **In a wall's panel** in Structure
function E.condense_wall(w, e)
	local r = derive().walls[e.id]
	if r then
		panel.label(w, "Condensation", HEAD_COL)
		lines(w, r)
	end
end
-- **In a room's panel** in Structure: its floor's and ceiling's
function E.condense_room(w, room)
	local x = derive().rooms[room.id] or {}
	if x.floor or x.ceiling then
		panel.label(w, "Condensation", HEAD_COL)
	end
	for _, use in ipairs({"floor", "ceiling"}) do
		if x[use] then
			wrapped(w, (use == "floor" and "Floor: " or "Ceiling: ") ..
					(x[use].skip or found(x[use])),
					x[use].verdict and (x[use].verdict ~= "none" or x[use].mould >= 1) and
					WARN_COL or nil)
		end
	end
end
-- **Into Structure's warnings list**, and their count
function E.condense_warnings(list)
	for _, wn in ipairs(derive().warnings) do
		list[#list + 1] = wn
	end
end
function E.condense_count()
	return #derive().warnings
end
-- ([FP_ENERGY] energy.lua's: the checks for the mould colouring and
-- get_derived, the surface and air layer resistances and the cores' data
-- for the U-values)
E.condense_derive = derive
E.condense_x = {RSI = RSI, RSE = RSE, R_AIR = R_AIR, BRICK = BRICK, WOOD = WOOD}

-- For a check: "event fp_condense layers <side:kind:um:insul:cc:h> ...",
-- the current tab's picked type's layers; "walls", the picked wall type on
-- every wall; "room <n> floor|ceiling", the picked slab type as the n:th
-- room's (by id); "dump": each check "fp_condense: <kind> <id> type <id>
-- room <id> verdict <v> max <g> at <interface> mould <m> mould_at
-- <interface> ratio <r> month <m>", each skip "fp_condense: skip <kind>
-- <id> <why>", each warning "fp_condense: warn <text>", "fp_condense:
-- count <n>", the conditions' "fp_condense: house area <m2> volume <m3>
-- flow <l/s>" and each room's "fp_condense: cond <id> moisture <g/h> flow
-- <l/s> excess <g/m3>", then "fp_condense: end" (worked out afresh);
-- "upper", a floor above the first room's with a 4 x 3 m room (Up, 100
-- g/h and 8 l/s of its own) of four walls of the picked wall type;
-- "switch up|down", that floor shown, or the first; "diag", the diagram's
-- place on the screen and its pointer lines "fp_condense: diag <x> <y>
-- <w> <h> <line> | <line>" (pixels; "none" with none)
magic.SubscribeToEvent("command_seq:fp_condense", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local d = E.doc
	local function done(what)
		return function(err)
			log:info("fp_condense: " .. what .. " " .. (err == "" and "ok" or err))
		end
	end
	if a[1] == "layers" then
		local l = {}
		for k = 2, #a do
			for v in a[k]:gmatch("%d+") do
				l[#l + 1] = tonumber(v)
			end
		end
		E.send({{op = "set", ent = {id = S.stab == "slabs" and S.sslab or S.stype,
				lists = {layers = l}}}}, done("layers"))
	elseif a[1] == "walls" then
		local ops = {}
		for _, e in ipairs(d.of_type("wall")) do
			ops[#ops + 1] = {op = "set", ent = {id = e.id, ints = {structure = S.stype}}}
		end
		E.send(ops, done("walls"))
	elseif a[1] == "room" then
		local rooms = d.of_type("room")
		table.sort(rooms, function(x, y) return x.id < y.id end)
		E.send({{op = "set", ent = {id = rooms[tonumber(a[2])].id,
				ints = {[a[3] .. "_type"] = S.sslab}}}}, done("room"))
	elseif a[1] == "upper" then
		local cur = d.ents[d.of_type("room")[1].lists.nodes[1]].ints.layout
		cur = d.ents[cur]
		local up, n, ops = d.placeholder(), {}, {}
		ops[1] = {op = "create", ent = {id = up, type = "layout", ints = {x = cur.ints.x,
				y = cur.ints.y + E.settings().floor_step, z = cur.ints.z},
				strs = {name = "Upper", group = cur.strs.group}}}
		for k, q in ipairs({{0, 0}, {4000, 0}, {4000, 3000}, {0, 3000}}) do
			n[k] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
					ints = {layout = up, x = q[1], z = q[2]}}}
		end
		for k = 1, 4 do
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "wall",
					ints = {a = n[k], b = n[k % 4 + 1], thickness = 120, structure = S.stype}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "room",
				ints = {hv_moist = 100, hv_flow = 8}, strs = {name = "Up"}, lists = {nodes = n}}}
		E.send(ops, done("upper"))
	elseif a[1] == "switch" then
		for _, l in ipairs(d.of_type("layout")) do
			if (l.strs.name == "Upper") == (a[2] == "up") then
				E.place.switch(l.id)
				break
			end
		end
		S.dirty = true
		refresh_panels()
	elseif a[1] == "diag" then
		local ok, p, sz = pcall(function() return diag.el.screenPosition, diag.el.size end)
		local sc = magic.ui.scale
		log:info(ok and string.format("fp_condense: diag %d %d %d %d %s | %s", p.x * sc,
				p.y * sc, sz.x * sc, sz.y * sc, diag.label.text, diag.label2.text) or
				"fp_condense: diag none")
	elseif a[1] == "dump" then
		cache = nil
		local x = derive()
		local function iface(r, j)
			return j and between(r, j):gsub(" ", "_") or "-"
		end
		local ids = {}
		for id in pairs(x.types) do
			ids[#ids + 1] = id
		end
		table.sort(ids)
		for _, id in ipairs(ids) do
			for _, r in ipairs(x.types[id]) do
				log:info(string.format("fp_condense: %s %d type %d room %d verdict %s max %s " ..
						"at %s mould %s mould_at %s ratio %s month %d", r.kind, r.id, id, r.room,
						r.verdict, num(r.max_g), iface(r, r.at), num(r.mould, 2),
						iface(r, r.mould_at), num(math.min(r.ratio, 9999), 2), r.month))
			end
		end
		for id, r in pairs(x.walls) do
			if r.skip then
				log:info("fp_condense: skip wall " .. id .. " " .. r.skip)
			end
		end
		for id, rr in pairs(x.rooms) do
			for use, r in pairs(rr) do
				if r.skip then
					log:info("fp_condense: skip " .. use .. " " .. id .. " " .. r.skip)
				end
			end
		end
		for _, wn in ipairs(x.warnings) do
			log:info("fp_condense: warn " .. wn.text)
		end
		log:info("fp_condense: count " .. E.condense_count())
		local cd = E.cond_derive()
		log:info(string.format("fp_condense: house area %.3f volume %.3f flow %.3f",
				cd.house.area_m2, cd.house.volume_m3, cd.house.flow_ls))
		local rids = {}
		for id in pairs(cd.rooms) do
			rids[#rids + 1] = id
		end
		table.sort(rids)
		for _, id in ipairs(rids) do
			local r = cd.rooms[id]
			log:info(string.format("fp_condense: cond %d moisture %.3f flow %.3f leak %.3f " ..
					"excess %s", id, r.moisture_gh, r.flow_ls, r.leak_ls, r.excess_gm3 and
					string.format("%.4f", r.excess_gm3) or "-"))
		end
		log:info("fp_condense: end")
	end
end)
end
