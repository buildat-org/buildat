-- Buildat: apps/floorplanner/main/client_lua/quantities.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_STRUCT_EXTRAS] Material quantities and sound** ([FP_STRUCTURE_Q]
-- Q1-Q4): Structure's Quantities tab (E.qty_palette), the plan's typed
-- walls' and rooms' floor and ceiling layers summed by material
-- (E.qty_derive), a line clicked selecting what it comes from, exported as
-- CSV; a wall type's rough airborne Rw (E.struct_sound) in its editor and
-- a wall's panel in Structure. The layers and their data are
-- tool_structure.lua's (E.struct_x). [FP_STRUCT_MCP] A wall's own materials
-- at the end of its panel (E.qty_wall), the MCP's quantities (E.qty_json).
return function(E)
local S, magic, panel, log, geom = E.S, E.magic, E.panel, E.log, E.geom
local send, refresh_panels = E.send, E.refresh_panels
local X = E.struct_x
local WARN_COL = magic.Color(1, 0.6, 0.4)

-- **Densities** kg/m3 by layer kind, for the loose fills' kg (LAYERS'
-- own rho first) and the leaves' mass in the sound estimate; structure
-- data 9 (doc/plan/floorplanner_structure_data.md: [UARVO], [LAINE]) unless
-- [as] assumed. Framed kinds: their members not counted as a leaf's mass.
local DENS = {[0] = 0, 250, 920, 720, 450, 0, 450, 900, 100, 150, 40, 1800, 35,
	2300, 1900, 2300, 1100, 646}
-- (1 wood fibre board 234-280, 2 PE, 3 plasterboard 574-780, 4 paneling and
-- 6 boards softwood 450-500, 7 building paper 840-940, 8 cardboard [as], 9
-- sawdust 120-200, 10 cellulose 37-60, 11 gravel 1700-2200, 12 XPS 25-55,
-- 13 concrete 2000-2400, 14 screed 1800-2000, 15 tiles 2300, 16
-- waterproofing sheet [as], 17 OSB 646)
-- A core's: brick by its material (clay brick, AAC [as], sand-lime [as],
-- concrete block [as]), logs as softwood
local BRICK_DENS = {[0] = 1500, 500, 1800, 1400}
local LOG_DENS = 450
-- A plate's critical frequency times its thickness, Hz m (fc = K / h):
-- c^2 / (1.8 cL h) with cL its longitudinal wave speed; [as] typical
-- figures (plasterboard's fc 2500 Hz at 12.5 mm as gypsum board makers
-- give it; wood-based boards 20, dense concrete 18, brick 26, AAC 40).
-- Kinds without one (membranes, loose fill, XPS, gravel) add mass only.
local STIFF = {[1] = 20, [3] = 32, [4] = 20, [6] = 20, [13] = 18, [14] = 18,
	[15] = 18, [17] = 20}
local BRICK_STIFF = {[0] = 26, 40, 22, 22}
local LOG_STIFF = 20
-- Fills that absorb in a cavity (mineral wool, cellulose, open cell foam,
-- sawdust); EPS, XPS and closed cell foam as an empty cavity
local ABSORBS = {[1] = true, [2] = true, [6] = true, [7] = true}

-- **Sheets** sold in Finland (structure data 10): {w, h} mm by layer kind;
-- wood fibre board 25 mm or more 1200 x 3000
local SHEETS = {[1] = {1200, 2700}, [3] = {1200, 2600}, [12] = {600, 2500},
	[17] = {1200, 2600}}
-- **Membranes**: {roll width, overlap} mm. simplified: [as] typical laying,
-- not from the data file (PE vapour barrier 150 mm overlaps on a 2.6 m
-- sheet, building and wind paper 100 mm on a 1 m roll, a wet room sheet
-- 50 mm on 1 m): the m2 times width / (width - overlap)
local MEMBRANES = {[1] = {1000, 100}, [2] = {2600, 150}, [7] = {1000, 100},
	[16] = {1000, 50}}
-- The other kinds: m3 (gravel, concrete, screed), else m2
local VOLUME = {[11] = true, [13] = true, [14] = true}

-- v with n decimals (1), trailing zeros off
local function num(v, n)
	local s = string.format("%." .. (n or 1) .. "f", v)
	return s:find("%.") and (s:gsub("0+$", ""):gsub("%.$", "")) or s
end

-- **Airborne sound, Sharp's method** (B. H. Sharp, Prediction methods for
-- the sound transmission of building elements, Noise Control Eng. 11,
-- 1978; as summarised in C. Hopkins, Sound Insulation, 2007, ch. 4): R by
-- third octave, rated as Rw by EN ISO 717-1's reference curve
local BANDS = {100, 125, 160, 200, 250, 315, 400, 500, 630, 800, 1000, 1250,
	1600, 2000, 2500, 3150}
local REF = {33, 36, 39, 42, 45, 48, 51, 52, 53, 54, 55, 56, 56, 56, 56, 56}
local log10 = math.log10
-- A single leaf of m kg/m2 and critical frequency fc: the field incidence
-- mass law under fc / 2, over fc the coincidence region with EN 12354-1
-- Annex C's laboratory total loss factor (0.01 + m / (485 sqrt f)),
-- straight (in log f) between
local function single(m, fc, f)
	local function above(f)
		return 20 * log10(m * f) + 10 * log10(2 * (0.01 + m / (485 * math.sqrt(f))) *
				f / (math.pi * fc)) - 47
	end
	if f < fc / 2 then
		return 20 * log10(m * f) - 47
	elseif f >= fc then
		return above(f)
	end
	local a = 20 * log10(m * fc / 2) - 47
	return a + (above(fc) - a) * log10(f / (fc / 2)) / log10(2)
end
-- EN ISO 717-1: the reference curve moved in 1 dB steps as high as the
-- unfavourable deviations' sum stays at 32 dB or under; its 500 Hz value
local function rating(R)
	local best = -60
	for s = -60, 60 do
		local sum = 0
		for i = 1, #BANDS do
			sum = sum + math.max(0, REF[i] + s - R[i])
		end
		best = sum <= 32 and s or best
	end
	return 52 + best
end
local function rw_single(m, fc)
	local R = {}
	for i, f in ipairs(BANDS) do
		R[i] = single(m, fc, f)
	end
	return rating(R)
end
-- Two leaves {m, fc} d m apart (Sharp): the mass law of both under the
-- mass-air-mass resonance f0 (60 sqrt((m1 + m2) / (m1 m2 d)), 51 with a
-- porous absorber: isothermal), R1 + R2 + 20 log(f d) - 29 up to the
-- cavity's limit c / (2 pi d), R1 + R2 + 6 over it; an empty cavity 5 dB
-- under that (simplified: Sharp's assumes an absorber; [as]). Studs shared
-- by both leaves (bridge, their c/c in m): no more than the mass law of
-- both plus Sharp's line bridge 10 log(b fc) + 20 log(m1 / (m1 + m2)) - 18,
-- floored at 0 (a bridge makes it no worse than one leaf of both: heavy
-- leaves of a low fc took it under). Which leaf is which: not checked
-- against Sharp's text (not reachable here); a rigid line making the
-- driven leaf's velocity the radiating leaf's gives m1 the driven leaf's
-- mass and fc the radiating leaf's (its line radiation goes as 1 / fc), so
-- both ways are taken and the lower kept (transmission is reciprocal; the
-- lower the cautious one).
local function rw_double(a, b, d, absorber, bridge)
	local m, fc = a[1] + b[1], math.max(a[2], b[2])
	local f0 = (absorber and 50.7 or 59.3) * math.sqrt(m / (a[1] * b[1] * d))
	local R = {}
	for i, f in ipairs(BANDS) do
		local rm = single(m, fc, f)
		local r = rm
		if f >= f0 then
			local r12 = single(a[1], a[2], f) + single(b[1], b[2], f)
			r = math.max(rm, (f < 55 / d and r12 + 20 * log10(f * d) - 29 or r12 + 6) -
					(absorber and 0 or 5))
		end
		if bridge then
			r = math.min(r, rm + math.max(0, math.min(
					10 * log10(bridge * b[2]) + 20 * log10(a[1] / m),
					10 * log10(bridge * a[2]) + 20 * log10(b[1] / m)) - 18))
		end
		R[i] = r
	end
	return rating(R)
end
-- A side's layers as a leaf {m, fc}: their masses summed, fc its heaviest
-- stiff one's. simplified: an extra framing's cavity is not one of its
-- own (a triple leaf as a double, its members' mass left out)
local function leaf(t, side)
	local m, fc, top = 0, 1e9, 0
	for _, l in ipairs(X.layers(t)) do
		if l.side == side and not X.LAYERS[l.kind].frame then
			local lm = (X.LAYERS[l.kind].rho or DENS[l.kind]) * l.um / 1e6
			m = m + lm
			if STIFF[l.kind] and lm > top then
				top, fc = lm, STIFF[l.kind] / (l.um / 1e6)
			end
		end
	end
	return {m, fc}
end
-- **A wall type's Rw**: dB and how it was taken. Framed cores two leaves
-- (a side's layers each) over the core's cavity, single timber framing
-- bridging them, double framing decoupled; simplified: steel studs as
-- decoupled (their flexible webs), a brick cavity wall's ties as a line
-- bridge at 600 mm [as], rated no lower than the solid wall of its
-- bricks and layers; a solid brick or log core one leaf with all the
-- layers
local function wall_rw(t)
	local i = t.ints
	local a, b = leaf(t, 0), leaf(t, 1)
	local cw = i.core_w / 1000
	if i.core >= 2 and not (i.core == 2 and i.core_cavity > 0) then
		local rho = i.core == 2 and BRICK_DENS[i.brick] or LOG_DENS
		local k = i.core == 2 and BRICK_STIFF[i.brick] or LOG_STIFF
		local m = a[1] + b[1] + rho * cw
		return rw_single(m, k / cw), "one leaf, " .. num(m, 0) .. " kg/m2"
	end
	local d, absorber, bridge, how
	if i.core == 2 then
		local h = (i.core_w - i.core_cavity) / 2000
		local mb, fb = BRICK_DENS[i.brick] * h, BRICK_STIFF[i.brick] / h
		a = {a[1] + mb, fb}
		b = {b[1] + mb, fb}
		d, absorber, bridge, how = i.core_cavity / 1000, ABSORBS[i.insul], 0.6, "tied"
	else
		d, absorber = cw, ABSORBS[i.insul]
		bridge = i.core == 0 and i.stud_w >= i.core_w and i.cc / 1000 or nil
		how = bridge and "on shared studs" or i.core == 1 and "on steel studs" or
				"decoupled (double framing)"
	end
	if a[1] <= 0 or b[1] <= 0 then
		local l = a[1] > 0 and a or b
		return rw_single(math.max(l[1], 0.1), l[2]), "one leaf, " .. num(l[1], 0) ..
				" kg/m2 (nothing on the other side)"
	end
	local rw = rw_double(a, b, d, absorber, bridge)
	if i.core == 2 then
		local bw = (i.core_w - i.core_cavity) / 1000
		rw = math.max(rw, rw_single(a[1] + b[1], BRICK_STIFF[i.brick] / bw))
	end
	return rw, "two leaves " .. num(a[1], 0) ..
			" and " .. num(b[1], 0) .. " kg/m2, a " .. num(d * 1000, 0) .. " mm cavity " ..
			(absorber and "with an absorber" or "without an absorber") .. ", " .. how
end
-- Its lines for the type's editor and the wall's panel (where: "editor",
-- "panel"; logged "fp_qty: shown <where> <first line>" after "event fp_qty
-- logsound")
local log_sound = false
function E.struct_sound(t, where)
	local rw, how = wall_rw(t)
	if log_sound then
		log:info("fp_qty: shown " .. where .. " Airborne sound: Rw about " .. rw .. " dB")
	end
	return {"Airborne sound: Rw about " .. rw .. " dB (rough, about ±5 dB, " ..
			"no flanking): " .. how,
		"(a reference only: R'w 55 dB between dwellings, decree 796/2017; " ..
			"no impact sound)"}
end

-- **The quantities**: {lines, walls_untyped, rooms_untyped}, a line
-- {key, name, class, area, vol, kg, n, metres, sheet, membrane, walls,
-- rooms} before waste. Walls: every layer over the wall's length times its
-- height less its openings (simplified: the centre line's length for every
-- layer: an outer layer runs longer at an outer corner, an inner one
-- shorter, by about their distance from the centre each; the waste
-- covers it). Rooms: a floor's and a ceiling's layers over the room's
-- net floor area; a slab type with a room beyond it (heated or unheated:
-- between floors) as a floor only, the room under it having the same
-- slab as its ceiling (simplified: one set only as a ceiling is not
-- counted). Studs (rough, Q3): a wall's length / c/c + 1 and 2 an
-- opening, a row each (double framing two), top and bottom plates the
-- length twice a row; no headers, blocking or corner studs. Joists and
-- log beams: across the room's shorter side at c/c along the longer
-- (simplified: its bounding box's sides, as drawn). by_wall: each typed
-- wall's own {lines} by its id ([FP_STRUCT_MCP]: its panel's and the
-- MCP's per-wall listing)
function E.qty_derive()
	local d = E.doc
	local lines, out = {}, {lines = {}, walls_untyped = {}, rooms_untyped = {},
		by_wall = {}}
	local per = {}
	local function put(idx, o, key, name, class, src, f)
		local l = idx[key]
		if not l then
			l = {key = key, name = name, class = class, area = 0, vol = 0, kg = 0, n = 0,
				metres = 0, walls = {}, rooms = {}}
			idx[key] = l
			o.lines[#o.lines + 1] = l
		end
		for k, v in pairs(f) do
			l[k] = type(v) == "number" and l[k] + v or v
		end
		l[src.wall and "walls" or "rooms"][src.wall or src.room] = true
	end
	local function add(key, name, class, src, f)
		put(lines, out, key, name, class, src, f)
		if src.wall then
			out.by_wall[src.wall] = out.by_wall[src.wall] or {lines = {}}
			per[src.wall] = per[src.wall] or {}
			put(per[src.wall], out.by_wall[src.wall], key, name, class, src, f)
		end
	end
	-- A fill between members: area at depth mm
	local function fill(insul, area, depth, src)
		local name = X.INSULS[insul]
		name = name:sub(1, 1):upper() .. name:sub(2)
		if insul == 2 or insul == 7 then
			local rho = X.FILLS[insul].rho or DENS[insul == 2 and 10 or 9]
			add("5" .. name, name, "loose", src, {vol = area * depth / 1000,
					kg = area * depth / 1000 * rho})
		elseif insul == 5 or insul == 6 then
			add("6" .. name, name, "volume", src, {vol = area * depth / 1000})
		else
			add("4" .. name .. num(depth), name .. " " .. num(depth) .. " mm", "batt", src,
					{area = area, vol = area * depth / 1000})
		end
	end
	-- A framed layer's or core's members: n of len m each
	local function members(name, n, len, src)
		add("7" .. name, name, "members", src, {n = n, metres = n * len})
	end
	-- One layer over area; src {wall, len, h, openings} or {room, short, long}
	local function layer(t, l, area, src)
		local k, th = X.LAYERS[l.kind], l.um / 1000
		local name = X.layer_name(t, l.kind)
		if k.frame then
			local f = math.min(1, l.h / l.cc)
			local size = name .. " " .. l.h .. " x " .. num(th) .. ", c/c " .. l.cc
			if src.wall then
				members(size, math.ceil(src.len * 1000 / l.cc - 1e-6) + 1 + 2 * src.openings,
						src.h, src)
			else
				members(size, math.ceil(src.long * 1000 / l.cc - 1e-6) + 1, src.short, src)
			end
			if l.insul ~= 0 then
				fill(l.insul, area * (1 - f), th, src)
			end
		elseif k.rho then
			add("5" .. name, name, "loose", src, {vol = area * th / 1000,
					kg = area * th / 1000 * k.rho})
		elseif MEMBRANES[l.kind] and (l.kind ~= 1 or l.um <= 1000) then
			add("3" .. name, name, "membrane", src, {area = area,
					membrane = MEMBRANES[l.kind]})
		elseif VOLUME[l.kind] then
			add("6" .. name, name, "volume", src, {vol = area * th / 1000})
		else
			local sheet = SHEETS[l.kind]
			if l.kind == 1 and l.um >= 25000 then
				sheet = {1200, 3000}
			end
			add((sheet and "1" or "2") .. name .. num(th), name .. " " .. num(th) .. " mm",
					sheet and "sheet" or "area", src, {area = area, sheet = sheet})
		end
	end
	-- Openings by their wall: count and m2
	local holes = {}
	for _, e in ipairs(d.of_type("instance")) do
		local def = d.ents[e.ints.def]
		if e.ints.host ~= 0 and def then
			local h = holes[e.ints.host] or {n = 0, area = 0}
			h.n, h.area = h.n + 1, h.area + def.ints.w * def.ints.h / 1e6
			holes[e.ints.host] = h
		end
	end
	for _, e in ipairs(d.of_type("wall")) do
		local t = E.struct_of(e)
		local na, nb = d.ents[e.ints.a], d.ents[e.ints.b]
		if not t then
			out.walls_untyped[#out.walls_untyped + 1] = e.id
		elseif na and nb then
			local y0, y1 = E.wall_span(e.ints)
			local h = holes[e.id] or {n = 0, area = 0}
			local src = {wall = e.id, len = geom.len(nb.ints.x - na.ints.x,
					nb.ints.z - na.ints.z) / 1000, h = (y1 - y0) / 1000, openings = h.n}
			local area = math.max(0, src.len * src.h - h.area)
			for _, l in ipairs(X.layers(t)) do
				layer(t, l, area, src)
			end
			local i = t.ints
			if i.core <= 1 then
				local rows = i.stud_w < i.core_w and 2 or 1
				local f = math.min(1, i.stud_h / i.cc)
				local what = (i.core == 0 and "Studs " or "Steel studs ") .. i.stud_h ..
						" x " .. i.stud_w .. ", c/c " .. i.cc
				members(what, rows * (math.ceil(src.len * 1000 / i.cc - 1e-6) + 1 +
						2 * h.n), src.h, src)
				local plates = (i.core == 0 and "Plates " or "Steel tracks ") .. i.stud_h ..
						" x " .. i.stud_w
				add("7" .. plates, plates, "plates", src, {metres = 2 * rows * src.len})
				if i.insul ~= 0 then
					-- (the members' share of each row's depth out)
					local depth = i.core_w - rows * i.stud_w * f
					fill(i.insul, area * depth / i.core_w, i.core_w, src)
				end
			elseif i.core == 2 then
				local name = X.BRICKS[i.brick]
				name = name:sub(1, 1):upper() .. name:sub(2) .. " masonry"
				add("6" .. name, name, "volume", src, {vol = area * (i.core_w - i.core_cavity) / 1000})
				if i.core_cavity > 0 and i.insul ~= 0 then
					fill(i.insul, area, i.core_cavity, src)
				end
			else
				add("6Logs" .. i.core_w, "Logs " .. i.core_w .. " mm", "volume", src,
						{vol = area * i.core_w / 1000})
			end
		end
	end
	-- Rooms: every floor's (E.place.layers', the current one's last)
	local rd = {}
	for _, l in ipairs(E.place.layers or {}) do
		for id, r in pairs(l.rooms) do
			rd[id] = r
		end
	end
	for id, r in pairs(E.room_data) do
		rd[id] = r
	end
	for _, r in ipairs(d.of_type("room")) do
		local data = rd[r.id]
		local untyped = false
		for _, which in ipairs({"floor", "ceiling"}) do
			local t = X.slab_of(r, which)
			untyped = untyped or not t
			-- (BEYOND's 4 heated room, 5 unheated room)
			if t and data and not (which == "ceiling" and t.ints.beyond >= 4) then
				local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
				for _, p in ipairs(data.pts) do
					x0, z0 = math.min(x0, p[1]), math.min(z0, p[2])
					x1, z1 = math.max(x1, p[1]), math.max(z1, p[2])
				end
				local a, b = (x1 - x0) / 1000, (z1 - z0) / 1000
				local src = {room = r.id, short = math.min(a, b), long = math.max(a, b)}
				for _, l in ipairs(X.layers(t)) do
					layer(t, l, data.net / 1e6, src)
				end
			end
		end
		if untyped then
			out.rooms_untyped[#out.rooms_untyped + 1] = r.id
		end
	end
	-- [FP_TRIMS] Each trim's metres: the skirting's and mouldings' pieces
	-- as drawn (rebuild.lua's E.skirting, every floor's) and the casings'
	-- outer edges (E.casings); not the boxes (no trim). A line a trim, its
	-- id on its name when another trim has that name (a paste makes one)
	local names = {}
	for _, t in ipairs(d.of_type("definition")) do
		if t.ints.kind == E.KIND.trim then
			names[t.strs.name] = (names[t.strs.name] or 0) + 1
		end
	end
	local function trim(id, src, mm)
		local t = d.ents[id]
		if t and mm > 0 then
			local name = "Trim: " .. (t.strs.name ~= "" and t.strs.name or "trim " .. id) ..
					((names[t.strs.name] or 0) > 1 and " (#" .. id .. ")" or "")
			put(lines, out, "8" .. name .. "#" .. id, name, "plates", src, {metres = mm / 1000})
		end
	end
	for rid, faces in pairs(E.skirting or {}) do
		for _, f in ipairs(faces) do
			trim(f.trim, {room = rid}, f.len)
		end
	end
	for _, c in ipairs(E.casings or {}) do
		trim(c.trim, {wall = c.host}, c.len)
	end
	local function by_key(a, b) return a.key < b.key end
	table.sort(out.lines, by_key)
	for _, w in pairs(out.by_wall) do
		table.sort(w.lines, by_key)
	end
	return out
end

-- A line's quantities with waste w (a fraction): {{qty, unit}, ...}; the
-- framing's not (counted from the plan)
local function amounts(l, w)
	local f = 1 + w
	if l.class == "sheet" then
		local s = l.sheet
		return {{num(l.area * f), "m2"}, {tostring(math.ceil(l.area * f / (s[1] * s[2] / 1e6) -
				1e-9)), "sheets " .. s[1] .. " x " .. s[2]}}
	elseif l.class == "membrane" then
		local m = l.membrane
		return {{num(l.area * m[1] / (m[1] - m[2]) * f), "m2 (" .. m[2] .. " mm overlaps)"}}
	elseif l.class == "area" then
		return {{num(l.area * f), "m2"}}
	elseif l.class == "batt" then
		return {{num(l.area * f), "m2"}, {num(l.vol * f, 2), "m3"}}
	elseif l.class == "loose" then
		return {{num(l.vol * f, 2), "m3"}, {num(l.kg * f, 0), "kg"}}
	elseif l.class == "volume" then
		return {{num(l.vol * f, 2), "m3"}}
	elseif l.class == "plates" then
		return {{num(l.metres), "m"}}
	end
	return {{tostring(l.n), "pcs"}, {num(l.metres), "m"}}
end
-- Its name and its amounts as text
local function line_text(l, w)
	local q = {}
	for _, a in ipairs(amounts(l, w)) do
		q[#q + 1] = a[1] .. " " .. a[2]
	end
	return l.name, table.concat(q, ", ")
end
-- What a line comes from selected: the current floor's walls and rooms
-- (simplified: another floor's are not shown; the log counts them)
local function show(walls, rooms)
	S.sel, S.sel_face, S.primary = {}, {}, nil
	local other = 0
	for kind, ids in pairs({wall = walls, room = rooms}) do
		for id in pairs(ids) do
			if (kind == "wall" and E.wall_data or E.room_data)[id] then
				S.sel[id], S.primary = kind, S.primary or id
			else
				other = other + 1
			end
		end
	end
	log:info("fp qty: selected " .. (next(S.sel) and "" or "nothing") ..
			(other > 0 and ", " .. other .. " on other floors" or ""))
	refresh_panels()
end
local function set_of(ids)
	local s = {}
	for _, id in ipairs(ids) do
		s[id] = true
	end
	return s
end

-- The listing's rows, as Electrical's (tool_electrical.lua's
-- E.elec_export): a row a quantity
local function rows_of(q, w)
	local rows = {}
	for _, l in ipairs(q.lines) do
		for _, a in ipairs(amounts(l, w)) do
			rows[#rows + 1] = {kind = "Structure", item = l.name, qty = a[1], unit = a[2],
				notes = (l.class == "members" or l.class == "plates") and "rough, no waste" or
					"waste " .. num(w * 100) .. " %"}
		end
	end
	return rows
end
-- The listing saved as CSV
local function export(q, w)
	local d, rows = E.doc, rows_of(q, w)
	local name = (d.plan_name ~= "" and d.plan_name or "plan") .. "-quantities.csv"
	local path, why = buildat.save_file(name, E.electrical.listing_csv(rows))
	log:info("fp qty: listing " .. (path and "exported to " .. path or
			"not exported: " .. why))
	d.notice(not path and "Not exported: " .. why or path == "" and
			"Exported " .. name .. ": see your downloads" or "Exported to " .. path,
			not path and "error" or nil)
end

-- **The Quantities tab**: the waste, what is untyped, a line a material
-- (clicked: what it comes from selected), Export CSV
function E.qty_palette(w)
	local st = E.settings()
	local q, waste = E.qty_derive(), st.qt_waste / 100
	local _, r = panel.field(w, "Waste %", st.qt_waste, function(s)
		local v = tonumber(s)
		if v and v >= 0 and v <= 100 then
			log:info("fp qty: waste " .. math.floor(v + 0.5))
			send({{op = "set", ent = {id = E.doc.settings().id,
					ints = {qt_waste = math.floor(v + 0.5)}}}})
		end
	end, 70, true)
	panel.keep(function() return panel.button(r, "Export CSV", function()
		export(q, waste)
	end) end)
	local nw, nr = #q.walls_untyped, #q.rooms_untyped
	if nw + nr > 0 then
		panel.keep(function()
			local b = panel.button(w, "Incomplete: " .. nw .. (nw == 1 and " wall, " or
					" walls, ") .. nr .. (nr == 1 and " room" or " rooms") .. " without a type",
					function()
				show(set_of(q.walls_untyped), set_of(q.rooms_untyped))
			end)
			b:GetChild(0):SetColor(WARN_COL)
			return b
		end)
	end
	-- (one wider than about the tab row in two lines, its amounts under its
	-- name: past it the palette would widen over the plan)
	for _, l in ipairs(q.lines) do
		local name, am = line_text(l, waste)
		panel.keep(function()
			local b = panel.button(w, name .. ": " .. am, function() show(l.walls, l.rooms) end)
			local t = b:GetChild(0)
			if t.width > 490 then
				t:SetText(name .. ":\n" .. am)
				b.minWidth, b.minHeight = t.width + 16, t.height + 6
			end
			return b
		end)
	end
	if #q.lines == 0 then
		panel.label(w, "Nothing yet: give walls and rooms types")
	end
	for _, s in ipairs({"Rough: every layer over a wall's centre line less",
			"its openings, a slab's over the room's floor (one between",
			"floors as the upper room's floor only); waste on all but",
			"the framing. Studs: length / c/c + 1, 2 an opening, no",
			"headers, blocking or corners."}) do
		panel.label(w, s)
	end
end

-- [FP_STRUCT_MCP] **A wall's materials** at the end of Structure's wall
-- panel: a line a material, counted for that wall alone, with the waste;
-- nothing for a wall without a structure (logged "fp_qty: panel <wall>
-- <name>: <amounts>" after "event fp_qty logsound")
function E.qty_wall(w, e)
	if not E.struct_of(e) then
		return
	end
	local waste = E.settings().qt_waste / 100
	panel.label(w, "Materials (waste " .. num(waste * 100) .. " %)", magic.Color(1, 0.75, 0.3))
	for _, l in ipairs((E.qty_derive().by_wall[e.id] or {lines = {}}).lines) do
		local name, am = line_text(l, waste)
		panel.label(w, "  " .. name .. ": " .. am)
		if log_sound then
			log:info("fp_qty: panel " .. e.id .. " " .. name .. ": " .. am)
		end
	end
end

-- [FP_STRUCT_MCP] The MCP's get_derived quantities: the Quantities tab's
-- rows and CSV, each wall type's Rw; with walls (true: all, or a list of
-- ids) those typed walls' own rows
function E.qty_json(walls)
	local st = E.settings()
	local q, waste = E.qty_derive(), st.qt_waste / 100
	local rows = rows_of(q, waste)
	local out = {waste_pct = st.qt_waste, listing = rows,
		listing_csv = E.electrical.listing_csv(rows), walls_untyped = q.walls_untyped,
		rooms_untyped = q.rooms_untyped, wall_types = {}}
	for _, t in ipairs(X.types(10)) do
		local rw, how = wall_rw(t)
		out.wall_types[#out.wall_types + 1] = {id = t.id, name = X.type_name(t),
			rw_db = rw, rw_how = how}
	end
	if walls then
		local want = {}
		for _, id in ipairs(type(walls) == "table" and walls or {}) do
			want[id] = true
		end
		out.walls = {}
		for _, e in ipairs(E.doc.of_type("wall")) do
			local w = q.by_wall[e.id]
			if w and (walls == true or want[e.id]) then
				out.walls[#out.walls + 1] = {id = e.id, type = E.struct_of(e).id,
					listing = rows_of(w, waste)}
			end
		end
	end
	return out
end

-- For a check: "event fp_qty walltype <name> <core> <core_w> <cc>
-- <stud_w> <stud_h> <insul> [<side:kind:um:insul:cc:h> ...]" and "slab
-- <name> <beyond> [<kind:um:insul:cc:h> ...]" make a type (names _ for
-- spaces), logged "fp_qty: type <name> <id or error>"; "walls <name>
-- <ids...>" gives walls that wall type; "room <id or name> <floor> <ceiling>" a
-- room its slab types by name ("-" none); "pick <name>" the wall type in
-- the palette; "logsound": E.struct_sound's shown and E.qty_wall's lines
-- from then on logged;
-- "dump": the waste "fp_qty: waste <pct>", each line "fp_qty: line <name> | <class> | <amounts> | walls <ids> | rooms <ids>",
-- "fp_qty: untyped walls <n> rooms <n>", each wall type's "fp_qty: rw
-- <name> <dB> | <how>", two plain leaves' "fp_qty: leaf <what> <dB>", the
-- selection "fp_qty: selected <ids>", then "fp_qty: end"
magic.SubscribeToEvent("command_seq:fp_qty", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local d = E.doc
	local function by_name(name, kind)
		for _, t in ipairs(X.types(kind)) do
			if X.type_name(t) == name:gsub("_", " ") then
				return t.id
			end
		end
		return 0
	end
	if a[1] == "walltype" or a[1] == "slab" then
		local wall = a[1] == "walltype"
		local ints, l = {kind = wall and 10 or 11}, {}
		for k, f in ipairs(wall and {"core", "core_w", "cc", "stud_w", "stud_h", "insul"} or
				{"beyond"}) do
			ints[f] = tonumber(a[k + 2])
		end
		for k = wall and 9 or 4, #a do
			if not wall then
				l[#l + 1] = 0
			end
			for v in a[k]:gmatch("%d+") do
				l[#l + 1] = tonumber(v)
			end
		end
		local ph = d.placeholder()
		send({{op = "create", ent = {id = ph, type = "definition", ints = ints,
				strs = {name = a[2]:gsub("_", " ")}, lists = {layers = l}}}}, function(err)
			log:info("fp_qty: type " .. a[2] .. " " .. (err == "" and S.real[ph] or err))
		end)
	elseif a[1] == "walls" then
		local ops, t = {}, by_name(a[2], 10)
		for k = 3, #a do
			ops[#ops + 1] = {op = "set", ent = {id = tonumber(a[k]), ints = {structure = t,
					structure_flip = 0}}}
		end
		send(ops, function(err) log:info("fp_qty: walls " .. (err == "" and "set" or err)) end)
	elseif a[1] == "room" then
		local id = tonumber(a[2])
		for _, r in ipairs(d.of_type("room")) do
			id = id or r.strs.name == a[2] and r.id or nil
		end
		send({{op = "set", ent = {id = id, ints = {
				floor_type = by_name(a[3], 11), ceiling_type = by_name(a[4], 11)}}}},
				function(err) log:info("fp_qty: room " .. (err == "" and "set" or err)) end)
	elseif a[1] == "logsound" then
		log_sound = true
	elseif a[1] == "pick" then
		S.stab, S.stype, S.slayer = "walls", by_name(a[2], 10), nil
		refresh_panels()
	elseif a[1] == "dump" then
		local q, waste = E.qty_derive(), E.settings().qt_waste / 100
		local function ids(s)
			local o = {}
			for id in pairs(s) do
				o[#o + 1] = id
			end
			table.sort(o)
			return table.concat(o, " ")
		end
		log:info("fp_qty: waste " .. E.settings().qt_waste)
		for _, l in ipairs(q.lines) do
			local am = {}
			for _, x in ipairs(amounts(l, waste)) do
				am[#am + 1] = x[1] .. " " .. x[2]
			end
			log:info("fp_qty: line " .. l.name .. " | " .. l.class .. " | " ..
					table.concat(am, ", ") .. " | walls " .. ids(l.walls) .. " | rooms " ..
					ids(l.rooms))
		end
		log:info("fp_qty: untyped walls " .. #q.walls_untyped .. " rooms " ..
				#q.rooms_untyped)
		for _, t in ipairs(X.types(10)) do
			local rw, how = wall_rw(t)
			log:info("fp_qty: rw " .. X.type_name(t) .. " " .. rw .. " | " .. how)
		end
		-- (13 mm plasterboard; 150 mm concrete)
		log:info("fp_qty: leaf plasterboard13 " .. rw_single(720 * 0.013, 32 / 0.013))
		log:info("fp_qty: leaf concrete150 " .. rw_single(2300 * 0.15, 18 / 0.15))
		local sel = {}
		for id in pairs(S.sel) do
			sel[id] = true
		end
		log:info("fp_qty: selected " .. ids(sel))
		log:info("fp_qty: end")
	end
end)
end
