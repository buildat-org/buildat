-- Buildat: apps/floorplanner/main/client_lua/conditions.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_HVAC_ENVELOPE] Operating conditions** ([FP_STRUCTURE_Q] H1-H7):
-- the plan's (settings hv_*) in Structure's Conditions tab
-- (E.cond_palette), a room's own (room hv_*) in its panel in Structure
-- (E.cond_room), and what follows for each room (E.cond_derive): its
-- moisture and air flow, the house's less the rooms set shared by floor
-- area / volume over the rest; its vapour excess; its temperature, raised
-- by its moisture guard. Figures from doc/plan/floorplanner_structure_data.md,
-- the source named per row; the later items (condensation, energy) read
-- E.cond_derive and E.CLIMATES.
return function(E)
local S, magic, panel, log = E.S, E.magic, E.panel, E.log
local send, refresh_panels = E.send, E.refresh_panels
local WARN_COL = magic.Color(1, 0.6, 0.4)

local MONTHS = {"January", "February", "March", "April", "May", "June", "July",
		"August", "September", "October", "November", "December"}

-- **Climates**: {name, design temperature °C, approx (its design
-- temperature from no national source read)}, 12 monthly mean t (°C) and
-- rh (%), the month's irradiation kWh/m2 on horizontal (h) and vertical
-- north, east, south, west (n e s w); one irradiance dataset each
-- (structure data 1a-1d)
-- Finnish zones I and II: decree 1009/2017 annex L1.2-L1.4 (TRY2012,
-- Helsinki-Vantaa, the same for both zones); rh a stand-in, the monthly
-- mean of FMI TRY2020 Vantaa's hourly RH (structure data 1b)
local HELSINKI = {
	t = {-3.97, -4.50, -2.58, 4.50, 10.76, 14.23, 17.30, 16.05, 10.53, 6.20, 0.50, -2.19},
	rh = {87, 83, 86, 73, 63, 72, 69, 76, 78, 89, 93, 87},
	h = {6.2, 22.4, 64.3, 119.9, 165.5, 168.6, 180.9, 126.7, 82.0, 26.2, 8.1, 4.4},
	n = {6.2, 17.3, 40.3, 43.9, 57.8, 70.6, 66.3, 50.0, 32.9, 17.9, 7.2, 4.2},
	e = {3.8, 15.6, 48.5, 79.9, 112.8, 109.6, 118.8, 91.8, 56.5, 17.5, 5.1, 2.6},
	s = {12.9, 41.4, 89.5, 107.3, 116.0, 101.6, 115.5, 100.4, 100.5, 37.0, 16.8, 11.8},
	w = {3.8, 15.6, 43.7, 80.6, 104.5, 111.2, 122.7, 78.8, 59.3, 18.8, 5.1, 2.9}}
local function climate(name, design, approx, data)
	local c = {name, design, approx = approx}
	for k, v in pairs(data) do
		c[k] = v
	end
	return c
end
-- (settings hv_climate is the index here less one)
local CLIMATES = {
	-- design: decree 1010/2017 annex L1.1, each zone
	climate("Finland zone I, south coast", -26, false, HELSINKI),
	climate("Finland zone II, southern inland", -29, false, HELSINKI),
	-- Jyvaskyla: 1009/2017 annex L1.2-L1.4 (TRY2012); rh TRY2020 (1b)
	climate("Finland zone III, central", -32, false, {
		t = {-8.00, -7.10, -3.53, 2.42, 8.84, 13.39, 15.76, 13.76, 9.18, 4.07, -1.76, -5.92},
		rh = {91, 88, 81, 74, 61, 68, 73, 84, 83, 88, 93, 92},
		h = {5.4, 20.1, 51.9, 102.9, 171.4, 159.1, 158.2, 113.9, 71.1, 25.3, 7.3, 3.2},
		n = {6.0, 16.4, 38.7, 46.1, 68.9, 72.7, 65.1, 48.0, 30.6, 15.3, 6.9, 3.3},
		e = {3.1, 15.6, 37.9, 73.5, 122.6, 105.4, 106.2, 74.5, 51.8, 18.5, 4.9, 1.6},
		s = {9.0, 46.3, 69.8, 99.1, 123.4, 103.3, 109.4, 98.3, 91.6, 42.5, 14.6, 4.4},
		w = {3.3, 15.1, 42.1, 70.0, 115.0, 103.6, 104.5, 77.3, 50.1, 17.6, 4.9, 1.6}}),
	-- Sodankyla: 1009/2017 annex L1.2-L1.4 (TRY2012); rh TRY2020 (1b)
	climate("Finland zone IV, Lapland", -38, false, {
		t = {-13.06, -12.62, -6.88, -1.56, 5.40, 13.03, 14.36, 12.06, 6.60, 0.15, -6.78, -10.08},
		rh = {87, 83, 78, 72, 68, 64, 72, 77, 89, 89, 93, 91},
		h = {1.4, 13.6, 48.0, 121.0, 128.1, 154.2, 146.4, 94.5, 63.7, 16.6, 3.0, 0.2},
		n = {1.4, 13.2, 38.0, 59.0, 63.8, 78.7, 69.7, 44.1, 25.5, 12.8, 3.1, 0.2},
		e = {0.7, 9.4, 36.4, 100.8, 97.6, 106.7, 104.0, 62.8, 51.8, 11.8, 1.8, 0.1},
		s = {1.4, 27.6, 74.6, 146.7, 91.4, 101.2, 107.9, 84.9, 92.7, 31.2, 5.5, 0.2},
		w = {0.7, 10.2, 38.6, 93.7, 85.9, 106.0, 94.4, 68.4, 46.1, 11.2, 1.9, 0.1}}),
	-- The rest: t and rh PVGIS 5.3 TMY (2005-2023), irradiation PVGIS
	-- seriescalc monthly means 2005-2023 (1d). Design: LBN 003-19 table 6,
	-- the coldest five days' mean (which column is normative: unconfirmed)
	climate("Riga", -20, true, {
		t = {-3.4, 0.1, 3.7, 6.0, 12.7, 17.5, 18.3, 17.6, 12.9, 8.7, 4.5, -0.5},
		rh = {86, 84, 78, 72, 70, 70, 74, 77, 79, 83, 87, 88},
		h = {12.4, 29.3, 71.6, 119.4, 162.5, 172.5, 166.7, 131.4, 84.6, 42.1, 14.0, 7.5},
		n = {3.9, 8.0, 16.7, 26.3, 40.8, 49.9, 47.5, 33.5, 20.4, 11.2, 4.6, 2.6},
		e = {9.8, 23.0, 50.0, 73.9, 96.3, 100.3, 95.8, 80.8, 56.5, 30.0, 9.7, 5.9},
		s = {29.7, 53.4, 91.1, 106.7, 109.5, 100.9, 104.5, 102.5, 92.9, 64.8, 26.9, 19.0},
		w = {8.7, 20.0, 48.3, 76.7, 99.2, 103.9, 101.0, 82.2, 55.4, 29.2, 9.9, 5.0}}),
	-- Design: PN-EN 12831's national annex, zone III, from search
	-- summaries (the annex not read)
	climate("Warsaw", -20, true, {
		t = {-1.7, -1.3, 4.9, 9.2, 14.1, 19.1, 19.7, 19.1, 14.8, 8.4, 4.9, 2.0},
		rh = {83, 83, 75, 68, 73, 68, 64, 72, 74, 82, 87, 85},
		h = {21.4, 37.1, 80.1, 126.1, 159.2, 175.5, 170.3, 146.7, 101.2, 57.5, 24.0, 16.0},
		n = {6.7, 10.5, 19.3, 28.9, 41.1, 49.4, 46.4, 34.3, 21.5, 14.0, 7.3, 5.1},
		e = {16.0, 25.9, 52.6, 77.1, 94.2, 101.3, 97.3, 87.3, 65.7, 38.2, 16.5, 11.9},
		s = {41.8, 55.4, 88.9, 101.5, 97.4, 94.5, 98.3, 105.7, 103.2, 82.0, 42.0, 33.6},
		w = {14.9, 25.1, 51.8, 76.3, 89.8, 98.8, 96.0, 89.3, 64.5, 39.8, 16.7, 10.9}}),
	-- Design: no national value found; NOAA's 99.6 % dry bulb, Ferihegy
	-- 1973-1995
	climate("Budapest", -12.2, true, {
		t = {2.1, 2.1, 3.7, 12.5, 16.7, 20.9, 22.8, 22.8, 17.9, 12.0, 5.9, 1.7},
		rh = {83, 78, 69, 66, 68, 61, 60, 61, 63, 76, 84, 83},
		h = {34.5, 53.9, 103.4, 143.3, 170.6, 186.2, 192.9, 168.7, 118.9, 78.1, 39.4, 27.5},
		n = {9.1, 12.7, 21.5, 30.1, 40.2, 47.4, 44.2, 33.1, 23.2, 16.1, 10.0, 7.8},
		e = {25.6, 35.6, 64.3, 85.1, 95.1, 103.4, 105.5, 95.9, 73.2, 51.0, 27.3, 21.1},
		s = {61.9, 76.7, 109.3, 106.9, 95.7, 89.7, 98.6, 111.9, 111.2, 103.8, 65.2, 51.2},
		w = {17.1, 29.1, 58.8, 76.3, 89.4, 96.4, 100.4, 92.1, 65.9, 42.6, 20.7, 12.9}}),
	-- Design: TOTEE 20701-3/2010 table 2.1, dry bulb 1 %, Ellinikon
	climate("Athens", 3, false, {
		t = {9.2, 8.8, 12.6, 15.1, 19.9, 24.5, 27.6, 28.0, 23.4, 19.2, 14.8, 10.9},
		rh = {74, 74, 68, 63, 60, 56, 50, 51, 59, 68, 71, 73},
		h = {72.1, 86.7, 138.1, 176.1, 211.0, 228.3, 244.0, 220.1, 162.0, 118.6, 79.0, 64.1},
		n = {14.5, 17.6, 25.1, 31.7, 44.9, 52.8, 50.2, 32.1, 24.7, 20.9, 15.5, 13.5},
		e = {44.0, 53.5, 79.6, 94.4, 112.2, 119.9, 128.0, 116.7, 95.5, 70.3, 49.4, 40.0},
		s = {113.1, 104.8, 120.8, 104.7, 87.8, 76.4, 86.0, 110.0, 123.9, 131.4, 115.9, 107.6},
		w = {44.2, 52.0, 79.6, 96.0, 109.6, 118.5, 130.1, 119.3, 88.5, 70.1, 46.8, 38.8}}),
}
E.CLIMATES = CLIMATES

-- **Moisture**, g/h as a daily average, from BS 5250:2011 table D.6's
-- rates (structure data 4): a person 40 g/h asleep 8 h and 70 seated 8 h
-- at home, 880 g/day, and a daily 15 min shower 600 g: 1480 g/day; the
-- household's electric cooking 2000, dishwashing 400, washing clothes 500
-- and washing floors 200: 3100 g/day. The house: 3100 + 1480 per person, over 24 h (about
-- BS 5250 table D.4's medium column: 6 kg/day for 2, 12 for 6)
local PERSON = 1480 / 24
local function house_moisture(n)
	return math.floor((3100 + 1480 * n) / 24 / 5 + 0.5) * 5
end
local ROOM_MOIST = {
	{"Storage, garage, unused: 0", 0},
	-- 2 x 40 g/h asleep, 8 h a day
	{"Bedroom, 2 sleepers: 27", 27},
	-- 3 x 70 g/h seated, 4 h a day
	{"Living room, 3 for 4 h: 35", 35},
	-- cooking 2000 g/day (electric) and dishwashing 400
	{"Kitchen, daily cooking: 100", 100},
	-- 4 x 600 g a shower
	{"Bathroom, 4 showers: 100", 100},
	-- drying clothes 1500 g/day and washing 500
	{"Laundry drying: 83", 83},
	-- ([FP_STRUCTURE_Q] H3's; no source has a sauna's)
	{"Sauna daily: 80 (approx.)", 80},
	{"Sauna 2 a week: 25 (approx.)", 25},
}
-- **Air flows**, l/s: a room's from FINVAC 2019's guide (table 2; the
-- decree 1009/2017 sets only totals), supply or exhaust
local ROOM_FLOW = {
	{"Kitchen: 8 (boost 25)", 8}, {"Bathroom: 10", 10}, {"Separate WC: 7", 7},
	{"Utility room: 8", 8}, {"Sauna: 6", 6}, {"Closet, storage: 6", 6},
	{"Bedroom, largest: 12", 12}, {"Other bedroom: 8", 8},
	{"Living room: 8", 8},
}
-- The decree 1009/2017 section 9's least: 0.35 l/s per m2, 18 a dwelling,
-- 6 per person
local function decree_flow(area, people)
	return math.max(0.35 * area, 18, 6 * people)
end
-- A room's temperature ([FP_STRUCTURE_Q] H7)
local ROOM_TEMP = {
	{"Living: 21", 21}, {"Bedroom: 18", 18}, {"Bathroom, floor heating: 24", 24},
	{"Storage: 10", 10}, {"Garage, frost guard: 5", 5}, {"Unheated", "unheated"},
}

local function num(v, dec)
	local s = string.format("%." .. (dec or 1) .. "f", v)
	if s:find("%.") then
		s = s:gsub("0+$", ""):gsub("%.$", "")
	end
	return s == "-0" and "0" or s
end

-- ISO 13788's saturation vapour pressure (Pa) at t °C, and its inverse
local function psat(t)
	if t >= 0 then
		return 610.5 * math.exp(17.269 * t / (237.3 + t))
	end
	return 610.5 * math.exp(21.875 * t / (265.5 + t))
end
local function tsat(p)
	local x = math.log(p / 610.5)
	return x >= 0 and 237.3 * x / (17.269 - x) or 265.5 * x / (21.875 - x)
end
-- ([FP_STRUCT_CONDENSE] condense.lua's too)
E.psat, E.tsat = psat, tsat

-- **The subtraction rule** ([FP_STRUCTURE_Q] H3, H4): the rooms with
-- their own keep it, the rest of total (less theirs, not below 0) is
-- shared by weight over the others, evenly where they weigh nothing.
-- items {{own = n or nil, weight = w, out = left out of the sharing}},
-- each given its value; returns the sum of the own, the rest shared, how
-- many share it and how many have their own
local function spread(total, items)
	local own, wsum, n, set_n = 0, 0, 0, 0
	for _, r in ipairs(items) do
		if r.own then
			own, set_n = own + r.own, set_n + 1
		elseif not r.out then
			wsum, n = wsum + r.weight, n + 1
		end
	end
	local rest = math.max(0, total - own)
	for _, r in ipairs(items) do
		r.value = r.own or r.out and 0 or (wsum > 0 and rest * r.weight / wsum or rest / n)
	end
	return own, rest, n, set_n
end

-- What the rule did, said ([FP_STRUCTURE_Q] H3's labels): a text and
-- whether the rooms set use more than all
local function budget(unit, by, total, own, rest, shared, set_n)
	if own > total + 0.05 then
		return "The rooms set use " .. num(own) .. " of " .. num(total) ..
				": the rest get 0", true
	end
	local over = " over " .. shared .. (shared == 1 and " room" or " rooms")
	if set_n > 0 then
		return num(total) .. " " .. unit .. " for the whole plan: " .. set_n ..
				(set_n == 1 and " room sets its" or " rooms set their") .. " own (" ..
				num(own) .. "), " .. num(rest) .. " shared by " .. by .. over, false
	end
	return num(total) .. " " .. unit .. " for the whole plan, shared by " .. by .. over,
			false
end

local function coldest(c)
	local m = 1
	for k = 2, 12 do
		m = c.t[k] < c.t[m] and k or m
	end
	return m
end

-- **What the conditions give**: {house = {...}, rooms = {[id] = {...}}},
-- plain values (get_derived's). A room: its net floor area and volume, its
-- temperature (the plan's, its own, or unheated: the outside's), its
-- moisture and air flow (own or shared), its leakage (l/s, energy.lua's
-- q50 by its envelope), its vapour excess (g/m3) over both, and at
-- the climate's coldest month its effective temperature (the moisture
-- guard's where higher) and RH there.
-- simplified: the vapour excess as a pressure at the room's own
-- temperature (ISO 13788's at the mean of in and out); steady at the
-- month's mean
function E.cond_derive()
	local d, st = E.doc, E.settings()
	local c = CLIMATES[st.hv_climate + 1] or CLIMATES[1]
	local m = coldest(c)
	local tout, pout = c.t[m], c.rh[m] / 100 * psat(c.t[m])
	local list, moist, flow, area, vol = {}, {}, {}, 0, 0
	-- (every layout's rooms, the last rebuild's: E.room_data has the one
	-- shown only, and the house's figures would change with the floor
	-- viewed; that one's before the first rebuild)
	local data = {}
	for _, l in ipairs(E.place.layers or {}) do
		for id, rd in pairs(l.rooms or {}) do
			data[id] = rd
		end
	end
	for _, r in ipairs(d.of_type("room")) do
		local rd = data[r.id] or E.room_data[r.id]
		local a = rd and rd.net / 1e6 or 0
		local v = a * E.room_ceiling(r) / 1000
		-- (an unheated room is outside the house's air: not in its area or
		-- volume, no share of its moisture or flow unless set)
		local heated = r.ints.hv_heat ~= 2
		if heated then
			area, vol = area + a, vol + v
		end
		list[#list + 1] = r
		moist[#list] = {own = r.ints.hv_moist >= 0 and r.ints.hv_moist or nil, weight = a,
				out = not heated}
		flow[#list] = {own = r.ints.hv_flow >= 0 and r.ints.hv_flow or nil, weight = v,
				out = not heated}
	end
	local house_flow = st.hv_air / 100 * vol / 3.6
	local h = {climate = c[1], design_t = st.hv_design_t / 10,
		design_approx = c.approx and st.hv_design_t == math.floor(c[2] * 10 + 0.5),
		coldest_month = m, coldest_t = tout, coldest_rh = c.rh[m],
		t = c.t, rh = c.rh, indoor_t = st.hv_indoor / 10, people = st.hv_people,
		area_m2 = area, volume_m3 = vol, moisture_gh = st.hv_moisture,
		air_1h = st.hv_air / 100, flow_ls = house_flow,
		decree_flow_ls = decree_flow(area, st.hv_people),
		recovery_pct = st.hv_recovery, q50 = st.hv_q50 / 10,
		b_crawl = st.hv_b_crawl / 100, b_attic = st.hv_b_attic / 100}
	h.moisture_own, h.moisture_rest, h.moisture_shared, h.moisture_set =
			spread(st.hv_moisture, moist)
	h.flow_own, h.flow_rest, h.flow_shared, h.flow_set = spread(house_flow, flow)
	h.moisture_label, h.moisture_over = budget("g/h", "area", st.hv_moisture,
			h.moisture_own, h.moisture_rest, h.moisture_shared, h.moisture_set)
	h.flow_label, h.flow_over = budget("l/s", "volume", house_flow, h.flow_own,
			h.flow_rest, h.flow_shared, h.flow_set)
	local rooms = {}
	for k, r in ipairs(list) do
		local i = r.ints
		local unheated = i.hv_heat == 2
		local t = unheated and tout or i.hv_heat == 1 and i.hv_temp / 10 or st.hv_indoor / 10
		local x = {area_m2 = moist[k].weight, volume_m3 = flow[k].weight,
			unheated = unheated, temp_t = t, effective_t = t,
			moisture_gh = moist[k].value, moisture_own = moist[k].own ~= nil,
			flow_ls = flow[k].value, flow_own = flow[k].own ~= nil,
			guard_rh = i.hv_guard,
			-- ([FP_ENERGY] E6: its leakage, q50 by its envelope, energy.lua's,
			-- outdoor air as its flow)
			leak_ls = E.energy_leak_ls and E.energy_leak_ls(r.id, st.hv_q50 / 10) or 0}
		local air = x.flow_ls + x.leak_ls
		if air > 0 then
			-- g/h over m3/h: g/m3; as a pressure (Pa) by R_v = 461.5
			x.excess_gm3 = x.moisture_gh / (air * 3.6)
			local p = pout + x.excess_gm3 / 1000 * 461.5 * (t + 273.15)
			if i.hv_guard > 0 then
				x.guard_t = tsat(p * 100 / i.hv_guard)
				x.effective_t = math.max(t, x.guard_t)
			end
			x.rh = math.min(100, p / psat(x.effective_t) * 100)
		end
		rooms[r.id] = x
	end
	return {house = h, rooms = rooms}
end

-- **A room's temperature against an outside** te °C, pe Pa: its own
-- (unheated: te) raised by its moisture guard, and its vapour pressure;
-- nil with no air flow for its moisture. r: E.cond_derive()'s room.
-- ([FP_STRUCT_CONDENSE] by the month, [FP_ENERGY] by the month and at
-- the design point)
function E.cond_temp(r, te, pe)
	local ex = r.excess_gm3 or r.moisture_gh <= 0 and 0
	if not ex then
		return nil
	end
	local t = r.unheated and te or r.temp_t
	local p = pe + ex / 1000 * 461.5 * (t + 273.15)
	if r.guard_rh > 0 then
		t = math.max(t, tsat(p * 100 / r.guard_rh))
	end
	return t, math.min(p, psat(t))
end

-- A number field, v (nil: empty) shown, on_set(the number, nil for
-- empty); presets {{text, value}, ...} in a dropdown beside it, named for
-- a drive, on_pick(value) (or on_set) on a pick
local function field(w, label, v, on_set, presets, name, on_pick)
	local _, r = panel.field(w, label, v or "", function(t)
		local n = tonumber(t)
		if n or t:match("^%s*$") then
			on_set(n)
		end
	end, 70, true, nil, true)
	r:GetChild(0):SetFixedWidth(165)
	if presets and not panel.view_only then
		local dd = panel.dropdown(r, nil, presets, nil, on_pick or on_set, nil, nil, name)
		dd.placeholder:GetChild(0).text = "Presets"
	end
end
-- A text in lines of about the panel's width, indented (a " %" kept
-- with its number)
local function line(w, text, warn)
	local l = "  "
	for word in text:gsub(" %%", "\1%%"):gmatch("%S+") do
		if #l > 2 and #l + #word > 54 then
			panel.label(w, (l:gsub("\1", " ")), warn and WARN_COL or nil)
			l = "    " .. word
		else
			l = (#l > 2 and l .. " " or l) .. word
		end
	end
	panel.label(w, (l:gsub("\1", " ")), warn and WARN_COL or nil)
end
-- ([FP_ENERGY] energy.lua's too)
E.cond_field, E.cond_line = field, line

-- **The Conditions tab** in Structure's palette (the plan's): the climate
-- and its coldest month, the design temperature, indoors, the people and
-- the moisture, the air exchange, heat recovery, q50 and b factors
function E.cond_palette(w)
	local st, sid = E.settings(), E.doc.settings().id
	local function set(ints)
		local t = {}
		for k, v in pairs(ints) do
			t[#t + 1] = k .. " " .. v
		end
		table.sort(t)
		log:info("fp cond: plan " .. table.concat(t, " "))
		send({{op = "set", ent = {id = sid, ints = ints}}})
	end
	local function setter(key, scale, lo)
		return function(v)
			if v and v >= (lo or 0) then
				set({[key] = math.floor(v * scale + 0.5)})
			end
		end
	end
	local h = E.cond_derive().house
	local choices = {}
	for k, c in ipairs(CLIMATES) do
		choices[k] = {c[1] .. (c.approx and " (design approximate)" or ""), k - 1}
	end
	panel.dropdown(w, "Climate", choices, st.hv_climate, function(v)
		set({hv_climate = v, hv_design_t = math.floor(CLIMATES[v + 1][2] * 10 + 0.5)})
	end, nil, nil, "fp_cond_climate")
	line(w, "Coldest month " .. MONTHS[h.coldest_month] .. ": " .. num(h.coldest_t) ..
			" °C, RH " .. h.coldest_rh .. " %")
	field(w, "Design °C", st.hv_design_t / 10, setter("hv_design_t", 10, -60))
	if h.design_approx then
		line(w, "(approximate: no national figure read)")
	end
	field(w, "Indoors °C", st.hv_indoor / 10, setter("hv_indoor", 10, -30))
	-- Moisture: the house presets set the people too
	local mp = {}
	for k, n in ipairs({1, 2, 4, 6}) do
		local g = house_moisture(n)
		mp[k] = {n .. (n == 1 and " person: " or " people: ") .. g .. " g/h", n}
	end
	field(w, "People", st.hv_people, setter("hv_people", 1))
	field(w, "Moisture g/h", st.hv_moisture, setter("hv_moisture", 1), mp,
			"fp_cond_moisture", function(n)
		set({hv_people = n, hv_moisture = house_moisture(n)})
	end)
	line(w, h.moisture_label, h.moisture_over)
	-- Air
	local ap = {}
	if h.volume_m3 > 0 then
		-- (rounded up: the field's hundredths)
		local r = math.ceil(h.decree_flow_ls * 3.6 / h.volume_m3 * 100) / 100
		ap[1] = {"The decree's least: " .. num(r, 2), r}
	end
	ap[#ap + 1] = {"Natural draft: 0.3 (approx.)", 0.3}
	ap[#ap + 1] = {"Mechanical: 0.7 (approx.)", 0.7}
	field(w, "Air exchange 1/h", st.hv_air / 100, setter("hv_air", 100), ap, "fp_cond_air")
	line(w, num(h.flow_ls) .. " l/s for the house (" .. num(h.volume_m3, 0) .. " m3), " ..
			(h.people > 0 and num(h.flow_ls / h.people) .. " l/s per person" or "nobody"))
	line(w, "The decree's least: " .. num(h.decree_flow_ls) .. " l/s (0.35 per m2, " ..
			"18 a dwelling, 6 a person)", h.flow_ls < h.decree_flow_ls - 0.05)
	line(w, h.flow_label, h.flow_over)
	field(w, "Heat recovery %", st.hv_recovery, setter("hv_recovery", 1),
			{{"None: 0 %", 0}, {"Older unit: 50 %", 50}, {"Modern unit: 75 %", 75}},
			"fp_cond_recovery")
	line(w, "(the annual energy's only)")
	-- q50: decree 1010/2017 sections 17, 25, 33; D5 2018 table 3.5
	field(w, "q50 m3/(h m2)", st.hv_q50 / 10, setter("hv_q50", 10), {
			{"Old, leaky: 8", 8}, {"Unmeasured: 4", 4},
			{"Modern: 2", 2}, {"Passive: 0.6", 0.6}}, "fp_cond_q50")
	-- simplified: fixed temperature factors b ([FP_STRUCTURE_Q] S4, structure
	-- data 6); ISO 13370's suspended floor method the upgrade
	field(w, "b crawl space", st.hv_b_crawl / 100, setter("hv_b_crawl", 100))
	field(w, "b cold attic", st.hv_b_attic / 100, setter("hv_b_attic", 100))
	line(w, "(fixed factors, simplified; crawl space approximate)")
	-- [FP_ENERGY] the thermal bridges ([FP_STRUCTURE_Q] E3; energy.lua)
	line(w, "Thermal bridges, psi W/(m K): D5 2018 tables 3.1-3.2, timber frame " ..
			"(logs: corner 0.05, roof 0.04, ground 0.11, crawl space 0.09; a window " ..
			"not at the insulation 0.07)")
	for _, p in ipairs({{"Outer corner", "corner"}, {"Wall at roof", "roof"},
			{"Wall at mid floor", "mid"}, {"Wall at ground", "ground"},
			{"Wall at crawl sp.", "crawl"}, {"Window, door", "open"}}) do
		field(w, p[1], st["en_psi_" .. p[2]] / 1000, setter("en_psi_" .. p[2], 1000, -1))
	end
end

-- **A room's conditions** in its panel in Structure: its temperature,
-- moisture, air flow and moisture guard, each its own or the house's, and
-- what they give
function E.cond_room(props, room)
	local i = room.ints
	local x = E.cond_derive()
	local h, rx = x.house, x.rooms[room.id]
	if not rx then
		return
	end
	local function set(ints)
		local t = {}
		for k, v in pairs(ints) do
			t[#t + 1] = k .. " " .. v
		end
		table.sort(t)
		log:info("fp cond: room " .. room.id .. " " .. table.concat(t, " "))
		send({{op = "set", ent = {id = room.id, ints = ints}}})
	end
	-- Folded to a line by default: the room panel is near a 720 px
	-- screen's height without them (opened, it scrolls: [FP_PROPS_SCROLL])
	local g, open = rx.moisture_gh, S.cond_open
	panel.keep(function() return panel.button(props, "Conditions: " ..
			(rx.unheated and "unheated" or num(rx.temp_t) .. " °C") .. ", " ..
			num(g, 0) .. " g/h, " .. num(rx.flow_ls) .. " l/s  " ..
			(open and "▲" or "▼"), function()
		S.cond_open = not open
		refresh_panels()
	end, open) end)
	if not open then
		return
	end
	local tp = {{"The plan's: " .. num(h.indoor_t), "plan"}}
	for _, p in ipairs(ROOM_TEMP) do
		tp[#tp + 1] = p
	end
	field(props, "Temperature °C", i.hv_heat == 1 and i.hv_temp / 10 or nil,
			function(v)
		if v == nil or v == "plan" then
			set({hv_heat = 0})
		elseif v == "unheated" then
			set({hv_heat = 2})
		elseif v >= -30 then
			set({hv_heat = 1, hv_temp = math.floor(v * 10 + 0.5)})
		end
	end, tp, "fp_room_temp")
	-- (the moisture guard's outcome with it)
	local month = "; in " .. MONTHS[h.coldest_month] .. " "
	line(props, (rx.unheated and "Unheated: the outside's" or num(rx.temp_t) ..
			(i.hv_heat == 1 and " °C, its own" or " °C, the plan's")) ..
			(not rx.rh and "" or rx.effective_t > rx.temp_t and month .. "kept at " ..
			num(rx.effective_t) .. " °C for RH " .. i.hv_guard .. " %" or
			month .. "RH " .. num(rx.rh, 0) .. " %"), rx.rh and rx.rh >= 80)
	local function own_or_share(key)
		return function(v)
			if v == nil then
				set({[key] = -1})
			elseif v >= 0 then
				set({[key] = math.floor(v + 0.5)})
			end
		end
	end
	field(props, "Moisture g/h", i.hv_moist >= 0 and i.hv_moist or nil,
			own_or_share("hv_moist"), ROOM_MOIST, "fp_room_moist")
	local per_m2 = rx.area_m2 > 0 and g / rx.area_m2 or 0
	line(props, num(g, 0) .. " g/h, " .. (rx.moisture_own and "its own" or
			"its share of the house's") .. (g <= 0 and "" or per_m2 >= 15 and
			": like " .. num(g * 24 / 600) .. " daily showers" or
			": about " .. num(g / PERSON) .. " people's"))
	field(props, "Air flow l/s", i.hv_flow >= 0 and i.hv_flow or nil,
			own_or_share("hv_flow"), ROOM_FLOW, "fp_room_flow")
	line(props, num(rx.flow_ls) .. " l/s, " .. (rx.flow_own and "its own" or
			"its share of the house's") .. ", leakage " .. num(rx.leak_ls, 2) .. " l/s" ..
			(rx.excess_gm3 and ": excess " .. num(rx.excess_gm3, 2) .. " g/m3" or
			": no air flow"), not rx.excess_gm3 and g > 0)
	field(props, "Keep RH below %", i.hv_guard > 0 and i.hv_guard or nil, function(v)
		if v == nil or v >= 0 and v <= 100 then
			set({hv_guard = math.floor((v or 0) + 0.5)})
		end
	end, {{"Off", 0}, {"60 %", 60}, {"70 %", 70}, {"80 %", 80}}, "fp_room_guard")
end

-- For a check: "event fp_cond dump": the plan's "fp_cond: plan <key> <v>
-- ...", "fp_cond: house <key> <v> ..." and each room's (by id) "fp_cond:
-- room <n> <id> <key> <v> ...", then "fp_cond: end"; "selroom <n>", the
-- n:th room by id selected; "set <n> <int> <v>", that room's int
local function sorted_rooms()
	local out = {}
	for _, r in ipairs(E.doc.of_type("room")) do
		out[#out + 1] = r
	end
	table.sort(out, function(a, b) return a.id < b.id end)
	return out
end
local function kv(t)
	local keys, out = {}, {}
	for k, v in pairs(t) do
		if type(v) ~= "table" and not k:find("_label$") then
			keys[#keys + 1] = k
		end
	end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local v = t[k]
		out[#out + 1] = k .. " " .. (type(v) == "number" and num(v, 3) or
				tostring(v):gsub(" ", "_"))
	end
	return table.concat(out, " ")
end
magic.SubscribeToEvent("command_seq:fp_cond", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local rooms = sorted_rooms()
	if a[1] == "dump" then
		local st, p = E.settings(), {}
		for k, v in pairs(st) do
			if type(k) == "string" and k:sub(1, 3) == "hv_" then
				p[k] = v
			end
		end
		log:info("fp_cond: plan " .. kv(p))
		local x = E.cond_derive()
		log:info("fp_cond: house " .. kv(x.house))
		log:info("fp_cond: label moisture " .. x.house.moisture_label)
		log:info("fp_cond: label flow " .. x.house.flow_label)
		for n, r in ipairs(rooms) do
			log:info("fp_cond: room " .. n .. " " .. r.id .. " " .. kv(x.rooms[r.id]))
		end
		log:info("fp_cond: end")
	elseif a[1] == "selroom" then
		local id = rooms[tonumber(a[2])].id
		S.sel, S.sel_face, S.primary = {[id] = "room"}, {}, id
		refresh_panels()
	elseif a[1] == "set" then
		send({{op = "set", ent = {id = rooms[tonumber(a[2])].id,
				ints = {[a[3]] = tonumber(a[4])}}}}, function(err)
			log:info("fp_cond: set " .. (err == "" and "ok" or err))
		end)
	end
end)
end
