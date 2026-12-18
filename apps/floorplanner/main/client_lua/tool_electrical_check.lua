-- Buildat: apps/floorplanner/main/client_lua/tool_electrical_check.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_ELECTRICAL] The check driver of tool_electrical.lua, which runs this
-- file where this code stood ([FILE_SPLITS_1203]: moved out as it was).
-- Each L.x is that file's local x; the ones its drawing replaces as it is
-- rebuilt come as getters, x(), and the ones written here as setters.
return function(E, L)
local M, R, S, W, boxes_here =
		L.M, L.R, L.S, L.W, L.boxes_here
local build3d, camera_frame, circuit_color, circuits, dim_alphas =
		L.build3d, L.camera_frame, L.circuit_color, L.circuits, L.dim_alphas
local dim_node, dim_objects_node, doc, done, el =
		L.dim_node, L.dim_objects_node, L.doc, L.done, L.el
local geom, inserts_short, label_lines, line_px, log =
		L.geom, L.inserts_short, L.label_lines, L.line_px, L.log
local magic, mm_per_px, overlap, plan_paths, refresh_panels =
		L.magic, L.mm_per_px, L.overlap, L.plan_paths, L.refresh_panels
local run_at, select, send, settings, sym_unit =
		L.run_at, L.select, L.send, L.settings, L.sym_unit
local symbol =
		L.symbol
local boxes3d_at, boxes3d_counts, boxes3d_tip, label_at, label_counts =
		L.boxes3d_at, L.boxes3d_counts, L.boxes3d_tip, L.label_at, L.label_counts
local label_text, labels_node, lines_n, placed_blocks, placed_syms =
		L.label_text, L.labels_node, L.lines_n, L.placed_blocks, L.placed_syms
local thick_n =
		L.thick_n
local set_avoid, set_boxes3d_key = L.set_avoid, L.set_boxes3d_key
local crosses, placed_lists, set_listing = L.crosses, L.placed_lists, L.set_listing
local entry_text, apart = L.entry_text, L.apart
-- ([FP_RUN_LABEL_LISTS] the screen's run labels at the last "lists":
-- which had no free spot, where each other's blocks were)
local last_runs
--
-- For a check ([FP_ELECTRICAL]'s): "event fp_elec <command> <args>"
--
-- The case, by box names; a wall is found by a point on its line
local function wall_near(x, z)
	local d = doc()
	for _, w in ipairs(d.of_type("wall")) do
		local f = el.wall_line(d.ents, w.id, geom)
		local na = d.ents[w.ints.a]
		if f and na.ints.layout == S.layout then
			local t = (x - f.ax) * f.ux + (z - f.az) * f.uz
			local px, pz = f.ax + f.ux * t, f.az + f.uz * t
			if t >= 0 and t <= f.len and geom.len(px - x, pz - z) < 1 then
				return w.id, f, t
			end
		end
	end
end

local function by_name(name)
	for _, b in ipairs(doc().of_type("ebox")) do
		if b.strs.name == name then
			return b
		end
	end
end

local function circuit_no(n)
	for _, c in ipairs(circuits()) do
		if c.ints.number == n then
			return c
		end
	end
end

-- The user's case (the check's): a board, three rooms' boxes, four
-- circuits and their runs. Boxes: {name, role, x, z, into x, into z,
-- height (nil on the ceiling), fields}.
local CASE_BOXES = {
	{"Main board", R.board, 1000, 0, 1000, 1000, 1500, {surface = 1, fuse = 25}},
	{"J1", R.junction, 1000, 2000},
	{"SW W", R.switch, 0, 2000, 1000, 2000, 1050, {gangs = 2}},
	{"SW E", R.switch, 6000, 2000, 5000, 2000, 1050, {gangs = 2}},
	{"Living A", R.ceiling, 2000, 2000},
	{"Living B", R.ceiling, 4000, 2000},
	{"KJ", R.junction, 7500, 2000},
	{"Kitchen 1", R.ceiling, 7500, 1000},
	{"Kitchen 2", R.ceiling, 7500, 3000},
	{"SW K", R.switch, 6000, 3500, 7000, 3500, 1050},
	{"SJ", R.junction, 3000, 5500},
	{"SW S", R.switch, 0, 5500, 1000, 5500, 1050},
	{"Desk 1", R.outlet, 2000, 7000, 2000, 6000, 300, {count = 2}},
	{"Desk 2", R.outlet, 4000, 7000, 4000, 6000, 300, {count = 2}},
	{"Outlet S", R.outlet, 6000, 5500, 5000, 5500, 300},
	{"Data 1", R.outlet, 5000, 7000, 5000, 6000, 300, {outlet = 1}},
	{"Data 2", R.outlet, 5000, 4000, 5000, 5000, 300, {outlet = 1}},
}
local CASE_CONTROLS = {
	{"SW W", 1, {"Living A"}}, {"SW W", 2, {"Living B"}},
	{"SW E", 1, {"Living A"}}, {"SW E", 2, {"Living B"}},
	{"SW K", 1, {"Kitchen 1", "Kitchen 2"}},
	{"SW S", 1, {"Desk 1", "Desk 2"}},
}
local CASE_CIRCUITS = {
	{1, "Living lights", {}},
	{2, "Kitchen lights", {}},
	{3, "Study outlets", {fuse = 16, section = 2, conduit = 1}},
	{4, "Data", {kind = 1, section = 4, cond = 0}, "data 1"},
}
-- {circuit, a, b, route, fields}
local CASE_RUNS = {
	{1, "Main board", "J1", 2, {section = 2}},
	{1, "J1", "SW W", 2}, {1, "J1", "Living A", 2}, {1, "Living A", "Living B", 2},
	{1, "Living B", "SW E", 2},
	{2, "Main board", "KJ", 2}, {2, "KJ", "Kitchen 1", 2}, {2, "KJ", "Kitchen 2", 2},
	{2, "KJ", "SW K", 2},
	{3, "Main board", "SJ", 2}, {3, "SJ", "SW S", 2}, {3, "SJ", "Desk 1", 2},
	{3, "Desk 1", "Desk 2", 0}, {3, "SJ", "Outlet S", 2},
	{4, "Data 1", "Data 2", 3},
}

-- One of each warning on top of the case (electrical_warn_check): a box
-- with no run, a circuit with none, one off the board, a gang controlling
-- nothing, Outlet S linked from a switch with no runs and from one on
-- circuit 2, a 1.5 mm2 run behind 16 A, an RJ45 box on a power circuit
local WARN_BOXES = {
	{"Lone", R.junction, 1500, 4800},
	{"Iso A", R.junction, 6800, 600},
	{"Iso B", R.junction, 8200, 600},
	{"SW X", R.switch, 0, 5000, 1000, 5000, 1050},
	{"SW Y", R.switch, 6000, 1000, 7000, 1000, 1050},
	{"Data 3", R.outlet, 2000, 4000, 2000, 5000, 300, {outlet = 1}},
}
local WARN_CONTROLS = {{"SW X", 1, {"Outlet S"}}, {"SW Y", 1, {"Outlet S"}}}
local WARN_CIRCUITS = {{5, "Spare", {}}, {6, "Island", {}}}
local WARN_RUNS = {{6, "Iso A", "Iso B", 2}, {2, "KJ", "SW Y", 2},
	{3, "SJ", "Data 3", 2}}
-- {box, fields} or {a, b, fields} for the run between them
local WARN_SETS = {{"SW K", {gangs = 2}}, {"SJ", "Outlet S", {section = 1}}}

-- Boxes 200 mm apart on the living room's south wall (the view check's
-- label placement), one unnamed; a Schuko and an RJ45 box on no circuit
-- (the filter's power and data)
local CLOSE_BOXES = {
	{"Close 1", R.outlet, 2000, 0, 2000, 1000, 300, {count = 2}},
	{"Close 2", R.outlet, 2200, 0, 2200, 1000, 300},
	{"Close 3", R.device, 2400, 0, 2400, 1000, 1050},
	{"", R.outlet, 2600, 0, 2600, 1000, 300},
	{"Lone P", R.outlet, 3000, 4000, 3000, 3000, 300},
	{"Lone D", R.outlet, 4000, 4000, 4000, 3000, 300, {outlet = 1}},
}
local CLOSE_CIRCUITS = {{7, "Close", {fuse = 16, section = 2}}}
local CLOSE_RUNS = {{7, "Main board", "Close 1", 2}, {7, "Close 1", "Close 2", 2},
	{7, "Close 2", "Close 3", 2}, {7, "Close 3", "", 2}}

-- The controls' case (electrical_ctl_check, a tester's building): two wall
-- heaters (device boxes) on two circuits, a thermostat by each, a
-- cabinet of two contactors on both circuits; in a room of its own
local CTL_BOXES = {
	{"Main board", R.board, 1000, 0, 1000, 1000, 1500, {surface = 1, fuse = 25}},
	{"J1", R.junction, 1000, 2000},
	{"J2", R.junction, 5000, 2000},
	{"H1", R.device, 0, 2000, 1000, 2000, 300},
	{"H2", R.device, 6000, 2000, 5000, 2000, 300},
	{"T1", R.thermostat, 1000, 4000, 1000, 3000, 1050},
	{"T2", R.thermostat, 5000, 4000, 5000, 3000, 1050},
	{"K", R.cabinet, 3000, 0, 3000, 1000, 1500, {surface = 1, gangs = 2}},
}
local CTL_CIRCUITS = {{1, "Heaters A", {}}, {2, "Heaters B", {}}}
local CTL_RUNS = {{1, "Main board", "J1", 2}, {1, "J1", "H1", 2}, {1, "J1", "T1", 2},
	{1, "J1", "K", 2}, {2, "Main board", "J2", 2}, {2, "J2", "H2", 2},
	{2, "J2", "T2", 2}, {2, "J2", "K", 2}}
-- Each stage's lists, by box (the loads by name): T1 over both heaters,
-- contactor 1 in parallel (a); a heater a thermostat, a contactor in
-- parallel with each (b); T1 and contactor 1 in series (c)
local CTL_STAGES = {
	a = {{"T1", {controls1 = {"H1", "H2"}}}, {"K", {controls1 = {"H1", "H2"}}}},
	b = {{"T1", {controls1 = {"H1"}}}, {"T2", {controls1 = {"H2"}}},
		{"K", {controls1 = {"H1"}, controls2 = {"H2"}}}},
	c = {{"T1", {mode = {3}}}, {"K", {mode = {3, 0}}}},
}

-- The renovation's case (electrical_exist_check): circuit 1 in conduit,
-- its board run's conduit and N, L1 there already, O1-O2 in an existing
-- conduit through the floor (no cavity), SW1 to be linked to O2 later;
-- circuit 2 an MMJ with N and L1 there (a new cable); circuit 3 a lamp
-- and its switch, both runs all there. {.., fields, exist}
local EXIST_BOXES = {
	{"Main board", R.board, 1000, 0, 1000, 1000, 1500, {surface = 1, fuse = 25}},
	{"J1", R.junction, 1000, 2000},
	{"O1", R.outlet, 0, 2000, 1000, 2000, 300},
	{"O2", R.outlet, 1000, 4000, 1000, 3000, 300},
	{"SW1", R.switch, 2000, 0, 2000, 1000, 1050},
	{"O3", R.outlet, 6000, 2000, 5000, 2000, 300},
	{"SW3", R.switch, 5000, 0, 5000, 1000, 1050},
	{"Lamp", R.ceiling, 5000, 2500},
}
local EXIST_CIRCUITS = {{1, "Conduit", {conduit = 1}}, {2, "Cable", {}},
	{3, "Light", {}}}
local EXIST_RUNS = {
	{1, "Main board", "J1", 2, {exist_conduit = 1}, "N,L1"}, {1, "J1", "O1", 2},
	{1, "O1", "O2", 1, {exist_conduit = 1}}, {1, "J1", "SW1", 2},
	{2, "Main board", "O3", 2, {}, "N,L1"},
	{3, "Main board", "SW3", 2, {}, "PE,N,L1"}, {3, "SW3", "Lamp", 2, {}, "PE,N,S(A)"},
}

-- Twins' case (electrical_twin_check): three circuits' runs from the
-- board to J1, two from J1 to J2, one of them drawn from J2, and a lamp
-- for each circuit
local TWIN_BOXES = {
	{"Main board", R.board, 1000, 0, 1000, 1000, 1500, {surface = 1, fuse = 25}},
	{"J1", R.junction, 1000, 2000},
	{"J2", R.junction, 4000, 2000},
	{"Lamp A", R.ceiling, 4600, 3000},
	{"Lamp B", R.ceiling, 3400, 3000},
	{"Lamp C", R.ceiling, 1000, 3400},
}
local TWIN_CIRCUITS = {{1, "A", {}}, {2, "B", {}}, {3, "C", {}}}
local TWIN_RUNS = {{1, "Main board", "J1", 2}, {2, "Main board", "J1", 2},
	{3, "Main board", "J1", 2}, {1, "J1", "J2", 2}, {2, "J2", "J1", 2},
	{1, "J2", "Lamp A", 2}, {2, "J2", "Lamp B", 2}, {3, "J1", "Lamp C", 2}}

-- [FP_TICK_N_PE] (electrical_twin_check, south of the twin case) a
-- three-phase circuit, two 2-gang switch boxes switching four lamps
-- behind TJ2, an outlet there too: TJ1-TJ2 nine conductors (PE N L1 L2
-- L3 and four switched lives), a lamp's run a switched live, N and PE
local TICK_BOXES = {
	{"TJ1", R.junction, 2500, 800}, {"TJ2", R.junction, 4500, 800},
	{"TS1", R.switch, 2200, 0, 2200, 1000, 1050, {gangs = 2}},
	{"TS2", R.switch, 2800, 0, 2800, 1000, 1050, {gangs = 2}},
	{"TO", R.outlet, 6000, 800, 5000, 800, 300},
}
local TICK_CONTROLS = {{"TS1", 1, {"TL1"}}, {"TS1", 2, {"TL2"}}, {"TS2", 1, {"TL3"}},
	{"TS2", 2, {"TL4"}}}
local TICK_RUNS = {{7, "Main board", "TJ1", 2}, {7, "TJ1", "TS1", 2}, {7, "TJ1", "TS2", 2},
	{7, "TJ1", "TJ2", 2}, {7, "TJ2", "TO", 2}}
for k = 1, 4 do
	TICK_BOXES[#TICK_BOXES + 1] = {"TL" .. k, R.ceiling, 3900 + 400 * k, 1500}
	TICK_RUNS[#TICK_RUNS + 1] = {7, "TJ2", "TL" .. k, 2}
end

-- Data through junction boxes (electrical_data_check): two data circuits
-- in conduit from RJ45 outlets on the west wall through JA and JB to the
-- east wall's, sharing JA-JB (circuit 2's drawn from JB); a power run to
-- JA
local DATA_BOXES = {
	{"Main board", R.board, 3000, 0, 3000, 1000, 1500, {surface = 1, fuse = 25}},
	{"R1", R.outlet, 0, 1000, 1000, 1000, 300, {outlet = 1}},
	{"R2", R.outlet, 0, 3000, 1000, 3000, 300, {outlet = 1}},
	{"R3", R.outlet, 6000, 1000, 5000, 1000, 300, {outlet = 1}},
	{"R4", R.outlet, 6000, 3000, 5000, 3000, 300, {outlet = 1}},
	{"JA", R.junction, 1500, 2000},
	{"JB", R.junction, 4500, 2000},
}
local DATA_CIRCUITS = {{1, "Data A", {kind = 1, section = 4, cond = 0, conduit = 1}},
	{2, "Data B", {kind = 1, section = 4, cond = 0, conduit = 1}}, {3, "Light", {}}}
local DATA_RUNS = {{1, "R1", "JA", 2}, {1, "JA", "JB", 2}, {1, "JB", "R3", 2},
	{2, "R2", "JA", 2}, {2, "JB", "JA", 2}, {2, "JB", "R4", 2},
	{3, "Main board", "JA", 2}}

-- [FP_SENSORS] Sensors (sensors_check): data circuit 1 R1 -> JA -> JB ->
-- R3 in conduit; sensor bus 2 (J-Y(St)Y, in conduit) from the cabinet
-- through JA, sharing data's JA-JB, on to S1 and S2, and to JC; power 3
-- (in conduit) through JC to O1; power 4 from the board through S1 on to
-- S2; data 5 R3 through S1 to R4 ([FP_DATA_THROUGH_SENSOR]); NTC S3's
-- alarm cable 6 (in conduit) from
-- the cabinet through JA, chained on to S1; voltage sensor S4's 300/500 V
-- 2x2 cable 7 from the cabinet through JC; bus 8 from R3 to S2, off the
-- cabinet; floor NTC S5 (in the crawl space) to thermostat TH on 9
local SENSOR_CASE = {{
	{"Main board", R.board, 3000, 0, 3000, 1000, 1500, {surface = 1, fuse = 25}},
	{"Cab", R.cabinet, 0, 3000, 1000, 3000, 1500, {surface = 1}},
	{"R1", R.outlet, 0, 1000, 1000, 1000, 300, {outlet = 1}},
	{"R3", R.outlet, 6000, 1000, 5000, 1000, 300, {outlet = 1}},
	{"JA", R.junction, 1500, 2000}, {"JB", R.junction, 4500, 2000},
	{"JC", R.junction, 3000, 3200},
	{"S1", R.sensor, 6000, 3000, 5000, 3000, 1500},
	{"S2", R.sensor, 4500, 3200, nil, nil, nil, {sensor = 2}},
	{"S3", R.sensor, 0, 2000, 1000, 2000, 1500, {signal = 1}},
	{"S4", R.sensor, 4500, 4000, 4500, 3000, 1500, {sensor = 1, signal = 3, count = 3}},
	{"TH", R.thermostat, 6000, 2000, 5000, 2000, 1050, {surface = 1}},
	{"S5", R.sensor, 5200, 2000, nil, nil, nil, {signal = 1, place = 2, surface = 1}},
	{"O1", R.outlet, 3000, 4000, 3000, 3000, 300},
	{"R4", R.outlet, 5400, 4000, 5400, 3000, 300, {outlet = 1}},
}, {{1, "Data A", {kind = 1, section = 4, cond = 0, conduit = 1}},
	{2, "Bus", {kind = 2, section = 5, cond = 0, conduit = 1}}, {3, "Light", {conduit = 1}},
	{4, "Feed", {}}, {5, "Data S", {kind = 1, section = 4, cond = 0}},
	{6, "NTC", {kind = 2, section = 6, cond = 0, conduit = 1}},
	{7, "Volt", {kind = 2, section = 8, cond = 0}}, {8, "Lost", {kind = 2, section = 5, cond = 0}},
	{9, "Floor", {kind = 2, section = 7, cond = 0}}
}, {{1, "R1", "JA", 2}, {1, "JA", "JB", 2}, {1, "JB", "R3", 2},
	{2, "Cab", "JA", 2}, {2, "JA", "JB", 2}, {2, "JB", "S1", 2}, {2, "JB", "S2", 2},
	{2, "JA", "JC", 2}, {3, "Main board", "JC", 2}, {3, "JC", "O1", 2},
	{4, "Main board", "S1", 2}, {4, "S1", "S2", 2}, {5, "R3", "S1", 2}, {5, "S1", "R4", 2},
	{6, "Cab", "JA", 2}, {6, "JA", "S3", 2}, {6, "S3", "S1", 2},
	{7, "Cab", "JC", 2}, {7, "JC", "S4", 2}, {8, "R3", "S2", 2}, {9, "TH", "S5", 2}}}

-- Crowded labels' case (electrical_side_check): J1-Lamp 2 pulled north
-- by a point, J3-Lamp 4 the same curve 120 mm inside it; on the north
-- wall two stacks 600 mm apart, a run within each; W1-W2 close on the
-- south wall (the wall in the way of its labels)
local SIDE_BOXES = {
	{"Main board", R.board, 500, 4000, 500, 3000, 1500, {surface = 1, fuse = 25}},
	{"J1", R.junction, 1000, 1500}, {"Lamp 2", R.ceiling, 5000, 1500},
	{"J3", R.junction, 1000, 1380}, {"Lamp 4", R.ceiling, 5000, 1380},
	{"A low", R.outlet, 4800, 4000, 4800, 3000, 300},
	{"A high", R.outlet, 4800, 4000, 4800, 3000, 1050},
	{"B low", R.outlet, 4200, 4000, 4200, 3000, 300},
	{"B high", R.outlet, 4200, 4000, 4200, 3000, 1050},
	{"W1", R.outlet, 2400, 0, 2400, 1000, 300}, {"W2", R.outlet, 2800, 0, 2800, 1000, 300},
}
local SIDE_CIRCUITS = {{1, "Outer", {}}, {2, "Inner", {}}}
local SIDE_RUNS = {{1, "Main board", "J1", 2}, {1, "J1", "Lamp 2", 2, {}, nil, {3000, 2800}},
	{2, "Main board", "J3", 2}, {2, "J3", "Lamp 4", 2, {}, nil, {3000, 2680}},
	{1, "Lamp 2", "A low", 2}, {1, "A low", "A high", 2},
	{2, "Lamp 4", "B low", 2}, {2, "B low", "B high", 2}, {2, "W1", "W2", 2}}

-- [FP_RUN_LABEL_LISTS] (electrical_side_check, east of the side case's
-- room) six lamps 150 mm apart, each run from one junction box: their
-- labels crowd; to the third also on circuits 4 and 5, a twin of three
-- (a long entry); the board to the junction box on all three
local LIST_BOXES = {{"LJ", R.junction, 7500, 2000}}
local LIST_RUNS = {}
for k = 1, 6 do
	LIST_BOXES[k + 1] = {"L" .. k, R.ceiling, 8300, 1625 + 150 * (k - 1)}
	LIST_RUNS[k] = {3, "LJ", "L" .. k, 2}
end
for c = 3, 5 do
	LIST_RUNS[#LIST_RUNS + 1] = {c, "Main board", "LJ", 2}
end
-- [FP_BOX_LABEL_LISTS] and six switches 70 mm apart inside the room's
-- east wall (two 3-gang frames), a junction box 150 mm in front of each:
-- their labels crowd
for k = 1, 6 do
	local z = 2300 + 70 * (k - 1)
	LIST_BOXES[#LIST_BOXES + 1] = {"Desk switch " .. k, R.switch, 6000, z, 5000, z, 1050}
	LIST_BOXES[#LIST_BOXES + 1] = {"Desk box " .. k, R.junction, 5850, z}
end
LIST_RUNS[#LIST_RUNS + 1] = {4, "LJ", "L3", 2}
LIST_RUNS[#LIST_RUNS + 1] = {5, "LJ", "L3", 2}
-- [FP_LABEL_NEAR_OWN] and three parallel runs 150 mm apart south of the
-- lamps, the middle one labelled first: its labels' spots between them
-- taken by the others' lines, the next ones further off nearer another's
for k, z in ipairs({600, 750, 450}) do
	LIST_BOXES[#LIST_BOXES + 1] = {"P" .. k .. "a", R.junction, 6600, z}
	LIST_BOXES[#LIST_BOXES + 1] = {"P" .. k .. "b", R.junction, 8400, z}
	LIST_RUNS[#LIST_RUNS + 1] = {3, "P" .. k .. "a", "P" .. k .. "b", 2}
end
-- (and a short run crossed in its middle by another at right angles: its
-- label across that one, on its run)
LIST_BOXES[#LIST_BOXES + 1] = {"X1a", R.junction, 6750, 1250}
LIST_BOXES[#LIST_BOXES + 1] = {"X1b", R.junction, 7250, 1250}
LIST_BOXES[#LIST_BOXES + 1] = {"X2a", R.junction, 7000, 1000}
LIST_BOXES[#LIST_BOXES + 1] = {"X2b", R.junction, 7000, 1600}
LIST_RUNS[#LIST_RUNS + 1] = {3, "X1a", "X1b", 2}
LIST_RUNS[#LIST_RUNS + 1] = {3, "X2a", "X2b", 2}
local LIST_CIRCUITS = {{3, "List A", {}}, {4, "List B", {}}, {5, "List C", {}}}

-- The attic's and the crawl space's case (electrical_crawl_check): on to
-- a lamp through a ceiling box (Attic), on to an outlet through a ceiling
-- junction (Crawl) by the floor's cavity, one circuit in conduit
local CRAWL_BOXES = {
	{"Main board", R.board, 1000, 0, 1000, 1000, 1500, {surface = 1, fuse = 25}},
	{"Attic", R.ceiling, 2000, 2000},
	{"Lamp", R.ceiling, 4000, 2000},
	{"O1", R.outlet, 6000, 2000, 5000, 2000, 300},
	{"Crawl", R.junction, 4000, 5000},
	{"O2", R.outlet, 0, 5000, 1000, 5000, 300},
}
local CRAWL_CIRCUITS = {{1, "Mixed", {conduit = 1}}}
local CRAWL_RUNS = {{1, "Main board", "Attic", 2}, {1, "Attic", "Lamp", 2},
	{1, "Main board", "O1", 2}, {1, "O1", "Crawl", 1}, {1, "Crawl", "O2", 1}}

local function build_case(boxes, controls, cs, runs, sets, tag)
	local ops, ph = {}, {}
	local function box(n)
		return ph[n] or by_name(n).id
	end
	for _, b in ipairs(boxes) do
		local id = doc().placeholder()
		ph[b[1]] = id
		local ints = {layout = S.layout, role = b[2]}
		for k, v in pairs(b[8] or {}) do
			ints[k] = v
		end
		if b[7] then
			local wid, f, t = wall_near(b[3], b[4])
			if not wid then
				log:info("fp elec case: no wall at " .. b[3] .. " " .. b[4])
				return
			end
			ints.wall, ints.along, ints.height = wid, math.floor(t + 0.5), b[7]
			ints.side = ((b[5] - f.ax) * -f.uz + (b[6] - f.az) * f.ux) >= 0 and 0 or 1
		else
			ints.x, ints.z = b[3], b[4]
		end
		ops[#ops + 1] = {op = "create", ent = {id = id, type = "ebox", ints = ints,
				strs = {name = b[1]}}}
	end
	for _, c in ipairs(controls) do
		local l = {}
		for k, n in ipairs(c[3]) do
			l[k] = box(n)
		end
		ops[#ops + 1] = {op = "set", ent = {id = box(c[1]),
				lists = {["controls" .. c[2]] = l}}}
	end
	for _, c in ipairs(cs) do
		local id = doc().placeholder()
		ph["c" .. c[1]] = id
		local ints = {board = box("Main board"), number = c[1]}
		for k, v in pairs(c[3]) do
			ints[k] = v
		end
		ops[#ops + 1] = {op = "create", ent = {id = id, type = "circuit",
				ints = ints, strs = {name = c[2], wires = c[4] or ""}}}
	end
	for _, r in ipairs(runs) do
		local ints = {circuit = ph["c" .. r[1]] or circuit_no(r[1]).id, a = box(r[2]),
				b = box(r[3]), route = r[4]}
		for k, v in pairs(r[5] or {}) do
			ints[k] = v
		end
		ops[#ops + 1] = {op = "create", ent = {id = doc().placeholder(),
				type = "erun", ints = ints, strs = {exist = r[6]}, lists = {pts = r[7] or {}}}}
	end
	for _, st in ipairs(sets or {}) do
		local id = not st[3] and box(st[1])
		for _, r in ipairs(st[3] and doc().of_type("erun") or {}) do
			if r.ints.a == box(st[1]) and r.ints.b == box(st[2]) then
				id = r.id
			end
		end
		ops[#ops + 1] = {op = "set", ent = {id = id, ints = st[3] or st[2]}}
	end
	if not sets then
		-- The kitchen's outer wall a framed one with no cavity to cut into
		local w = wall_near(9000, 2000)
		if w then
			ops[#ops + 1] = {op = "set", ent = {id = w, ints = {cavity = 0}}}
		end
	end
	send(ops, done(tag or sets and "warncase" or "case"))
end

-- Every run's derivation, by its boxes' names, and every switch box's
-- inserts, in the log
local function dump(tag)
	local d = doc()
	local der = E.elec_derived()
	local lines = {}
	for id, r in pairs(der.runs) do
		local e = d.ents[id]
		lines[#lines + 1] = string.format("fp elec %s: run %s-%s: %s | %s | %s | %d mm",
				tag, el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b),
				r.text, r.cable, r.section, math.floor(r.len + 0.5))
	end
	for id, b in pairs(der.boxes) do
		lines[#lines + 1] = "fp elec " .. tag .. ": box " ..
				el.box_name(d.ents, id) .. ": " .. b.inserts
	end
	table.sort(lines)
	for _, l in ipairs(lines) do
		log:info(l)
	end
	log:info("fp elec " .. tag .. ": " .. #lines .. " lines")
end

-- Edits the server is to refuse, each logged with the reason
local function try(what)
	local d = doc()
	local function run(c, a, b, route, pts, unchecked)
		local ca, ba, bb = circuit_no(c), by_name(a) or a, by_name(b) or b
		if not (ca and ba and bb) then
			log:info("fp elec try " .. what .. ": missing parts")
			return
		end
		send({{op = "create", ent = {id = d.placeholder(), type = "erun",
				ints = {circuit = ca.id, a = ba.id, b = bb.id, route = route,
				unchecked = unchecked}, lists = {pts = pts or {}}}}}, done("try " .. what))
	end
	if what == "loop" then
		run(1, "SW E", "SW W", 2)
	elseif what == "data_schuko" then
		-- The data run moved to end at a Schuko box
		for _, r in ipairs(d.of_type("erun")) do
			if r.ints.circuit == circuit_no(4).id then
				send({{op = "set", ent = {id = r.id, ints = {b = by_name("Desk 2").id}}}},
						done("try " .. what))
			end
		end
	elseif what == "data_two" then
		run(4, "Data 2", "Data 1", 3)
	elseif what == "data_branch" then
		run(1, "JB", "R4", 2)
	elseif what == "unchecked_power" then
		-- [FP_EL_UNCHECKED] Off the board, through the floor's closed cavity
		run(3, "R1", "R2", 1, nil, 1)
	elseif what == "unchecked_apart" then
		-- On data circuit 1, apart from its chain
		run(1, "R2", "R4", 2, nil, 1)
	elseif what == "data_ends" then
		run(1, "R2", "R4", 2)
	elseif what == "sensor_role" then
		-- [FP_SENSORS] The bus on to a Schuko outlet
		run(2, "JC", "O1", 2)
	elseif what == "sensor_knx" then
		-- The bus in KNX cable, line 6's S3-S1 in a 300/500 V one of its own
		local ops = {{op = "set", ent = {id = circuit_no(2).id, ints = {section = 13}}}}
		for _, r in ipairs(d.of_type("erun")) do
			if r.ints.a == by_name("S3").id and r.ints.b == by_name("S1").id then
				ops[2] = {op = "set", ent = {id = r.id, ints = {cable = 7}}}
			end
		end
		send(ops, done("try " .. what))
	elseif what == "cable_run" or what == "cable_kind" then
		-- A run's cable not its circuit's kind's: the bus's JA-JB in ML; line
		-- 6 (S3-S1 in a 300/500 V cable) made a data circuit
		local ops = {{op = "set", ent = {id = circuit_no(6).id, ints = {kind = 1, section = 4}}}}
		for _, r in ipairs(what == "cable_run" and d.of_type("erun") or {}) do
			if r.ints.circuit == circuit_no(2).id and r.ints.a == by_name("JA").id and
					r.ints.b == by_name("JB").id then
				ops[1] = {op = "set", ent = {id = r.id, ints = {cable = 1}}}
			end
		end
		send(ops, done("try " .. what))
	elseif what == "legacy" or what == "legacy_cable" then
		-- Data run R3-S1 in MMJ from before the rule (the save changed):
		-- its circuit renamed and the run out of conduit edit as before;
		-- its cable changed to MCMK refused (R3-S1 the circuit's first run)
		local run
		for _, r in ipairs(d.of_type("erun")) do
			run = r.ints.circuit == circuit_no(5).id and (not run or r.id < run.id) and r or run
		end
		send(what == "legacy" and {{op = "set", ent = {id = circuit_no(5).id,
				strs = {name = "Data S old"}}}, {op = "set", ent = {id = run.id,
				ints = {conduit = 2}}}} or {{op = "set", ent = {id = run.id,
				ints = {cable = 3}}}}, done("try " .. what .. " (cable " .. run.ints.cable .. ")"))
	elseif what == "sensor_section" then
		send({{op = "set", ent = {id = circuit_no(2).id, ints = {section = 1}}}},
				done("try " .. what))
	elseif what == "data_group" then
		-- Two grouped boxes, then a data circuit 4 R1-JC made after the
		-- group; one edit moving a grouped box and making JC a ceiling box
		-- (refused) leaves the group on the server: setting it is accepted
		local ph = {}
		for _, n in ipairs({"def", "i1", "i2", "g", "jc", "c4"}) do
			ph[n] = d.placeholder()
		end
		send({{op = "create", ent = {id = ph.def, type = "definition",
				ints = {kind = E.KIND.box, w = 300, h = 300, d = 300}}},
			{op = "create", ent = {id = ph.i1, type = "instance",
				ints = {def = ph.def, x = 3000, z = 3200}}},
			{op = "create", ent = {id = ph.i2, type = "instance",
				ints = {def = ph.def, x = 3600, z = 3200}}},
			{op = "create", ent = {id = ph.g, type = "objgroup",
				lists = {members = {ph.i1, ph.i2}}}},
			{op = "create", ent = {id = ph.jc, type = "ebox", strs = {name = "JC"},
				ints = {layout = S.layout, role = R.junction, x = 3000, z = 1000}}},
			{op = "create", ent = {id = ph.c4, type = "circuit", strs = {name = "Data C"},
				ints = {board = by_name("Main board").id, number = 4, kind = 1,
					section = 4, cond = 0}}},
			{op = "create", ent = {id = d.placeholder(), type = "erun",
				ints = {circuit = ph.c4, a = by_name("R1").id, b = ph.jc, route = 2},
				lists = {pts = {}}}}}, function(err)
			if err ~= "" then
				return done("try " .. what)(err)
			end
			local i1, g = E.real_id(ph.i1), E.real_id(ph.g)
			send({{op = "set", ent = {id = i1, ints = {x = 3100}}},
				{op = "set", ent = {id = E.real_id(ph.jc), ints = {role = R.ceiling}}}},
				function(err2)
					done("try " .. what)(err2)
					send({{op = "set", ent = {id = g, lists = {members = {i1,
							E.real_id(ph.i2)}}}}}, done("try " .. what .. " after"))
				end)
		end)
	elseif what == "data_role" then
		-- JA, which both data circuits pass through, made an RJ45 outlet
		send({{op = "set", ent = {id = by_name("JA").id, ints = {role = R.outlet,
				outlet = 1}}}}, done("try " .. what))
	elseif what == "data_open" then
		-- Circuit 1's JB-R3 and circuit 2's JB-JA taken away
		local ops = {}
		for _, r in ipairs(d.of_type("erun")) do
			local n = d.ents[r.ints.circuit].ints.number .. " " ..
					el.box_name(d.ents, r.ints.a) .. "-" .. el.box_name(d.ents, r.ints.b)
			if n == "1 JB-R3" or n == "2 JB-JA" then
				ops[#ops + 1] = {op = "delete", ent = {id = r.id}}
			end
		end
		send(ops, done("try " .. what))
	elseif what == "floor_route" then
		run(3, "Outlet S", "Desk 2", 1)
	elseif what == "wall_route" then
		-- To the box the check put on the kitchen's outer wall
		local w = wall_near(9000, 2000)
		local onto
		for _, b in ipairs(d.of_type("ebox")) do
			if b.ints.wall == w then
				onto = b
			end
		end
		run(2, "KJ", onto, 0)
	elseif what == "wall_along" then
		-- In the walls' cavities from SW K east, then 2500 mm along the
		-- kitchen's outer wall, 50 mm off its line, to a ceiling box
		run(2, "SW K", "Kitchen 1", 0, {8950, 3500, 8950, 1000})
	elseif what == "exist_floor" then
		-- The renovation's O1-O2 through the floor, its conduit not there
		run(1, "O1", "O2", 1)
	elseif what == "lone_run" then
		-- The warnings' lone box put on circuit 1
		run(1, "J1", "Lone", 2)
	elseif what == "ceiling_switch" then
		-- A switch box on the ceiling 300 mm off the living room's west
		-- wall, as a click beside a wall used to put one, run to J1
		send({{op = "create", ent = {id = d.placeholder(), type = "ebox",
				ints = {layout = S.layout, role = R.switch, gangs = 1, x = 300,
					z = 3000}, strs = {name = "SW C"}}}}, function(err)
			if err == "" then
				run(1, "J1", "SW C", 2)
			end
		end)
	end
end

-- [FP_LIGHTS_ELEC] The lights check's commands; a box is "sw<n>" or
-- "c<n>", the nth switch or ceiling box by id. "lights <tag>": every box
-- (place, gangs, controls, lamps), every lamp's state, what is left of the
-- Switch kind, the control groups and the warnings; "lightface <box>
-- <gang>": the walker 700 mm out from the box's face, looking at its
-- middle or, of two gangs, that gang's half; "lightset <switch> <gangs>
-- <boxes>,... <boxes>,...": its gangs' controls; "lightpick <box>":
-- selected. [FP_LAMP_BOXES] A box is also a name (LAMP_BOXES');
-- "lampobjs": the lamps of LAMP_OBJS, off, and a group of the frame and
-- G1, G2; "lampcase": LAMP_BOXES; "lampstate <tag>": the named boxes'
-- lamps and the lamps on, by LAMP_OBJS' names, and the box linking
-- lamps and the hint's left line, ids by those names; "lampraw <box>":
-- set to a data outlet, its lamps kept (the server refuses it)
local LAMP_OBJS = {{"WL", 400, 1000}, {"FL", 5400, 3000}, {"F", 1500, 3000},
	{"G1", 900, 3000}, {"G2", 2100, 3000}}
local lamp_ids = {}
-- [FP_PROFILE_LAMP] "proflamps": profiles of the lamp material, off: an
-- L alone (P1), a U (its centroid outside it) and an L of a lamp entry of
-- twice the brightness in a group with a box of no material (P2, P3,
-- PB); furniture of it (PF); ceiling boxes LBp1 and LBp2; the plan's
-- other lamps turned off. "proflook <name> <dz>": the walker dz mm south
-- of it, looking at its middle (the L's centroid, the U's light's point);
-- "profstate <tag>": LBp1's and LBp2's lamps, and each one's is_lamp,
-- lamp_on, lights at its middle, its mesh's tint alpha and (a profile's)
-- whether that middle is in its outline; G, the lights at P2's and P3's
-- middle and the first one's brightness (its entry's, 0.1 %). "profset
-- <name> <on>"; "profdrag <names> <dx>": those moved dx mm by a drag's
-- light rebuild, the lights at P2's and P3's middle as it then is
local PROF_OBJS = {{"P1", 2000, 1000}, {"P2", 3800, 3300}, {"P3", 2900, 3000},
	{"PB", 4500, 3300}, {"PF", 5000, 1000}}
local prof_ids = {}
-- The lights at (x, y, z) mm, and the first one's brightness as its
-- entry's (a light's node by its component: a Light has no .node here)
local function lights_at(x, y, z)
	local n, b = 0, 0
	for _, nd in ipairs(E.built) do
		local p = nd.position
		local l = math.abs(p.x * 1000 - x) < 1 and math.abs(p.y * 1000 - y) < 1 and
				math.abs(p.z * 1000 - z) < 1 and nd:GetComponent("Light")
		if l then
			n = n + 1
			b = math.floor(l.brightness / (0.65 * E.M.daylight.PHYS.lamp) * 1000 + 0.5)
		end
	end
	return n, b
end
local function prof_mid(n)
	local it = E.inst_data[prof_ids[n]]
	if n == "P1" or n == "P3" then
		return it.ox - 50, it.oy + 250, it.oz
	elseif it.profile then
		return E.M.profile_light(it)
	end
	return it.x, it.y, it.z
end
local function group_mid(dx2, dx3)
	local x2, y2, z2 = prof_mid("P2")
	local x3, y3, z3 = prof_mid("P3")
	return (x2 + dx2 + x3 + dx3) / 2, (y2 + y3) / 2, (z2 + z3) / 2
end
local LAMP_BOXES = {
	{"LBdev", R.device, 0, 1000, 500, 1000, 1800, {surface = 1}},
	{"LBout", R.outlet, 6000, 3000, 5500, 3000, 300, {surface = 1}},
	{"LBsw", R.switch, 4000, 0, 4000, 500, 1050, {surface = 1, gangs = 2}},
	{"LBceil", R.ceiling, 3000, 3500, nil, nil, nil, {surface = 1}},
}
local function lights_command(cmd, arg)
	local d = doc()
	local function box(ref)
		if by_name(ref) then
			return by_name(ref)
		end
		local role, n = ref:match("^(%a+)(%d+)$")
		local ids = {}
		for _, b in ipairs(d.of_type("ebox")) do
			if b.ints.role == (role == "sw" and R.switch or R.ceiling) then
				ids[#ids + 1] = b.id
			end
		end
		table.sort(ids)
		return d.ents[ids[tonumber(n)] or 0]
	end
	if cmd == "lights" then
		local lines = {}
		for _, b in ipairs(d.of_type("ebox")) do
			local i, l = b.ints, b.lists
			lines[#lines + 1] = string.format("box %d role %d wall %d along %d side %d " ..
					"height %d x %d z %d surface %d gangs %d c1 %s c2 %s lamps %s", b.id,
					i.role, i.wall, i.along, i.side, i.height, i.x, i.z, i.surface, i.gangs,
					table.concat(l.controls1, ","), table.concat(l.controls2, ","),
					table.concat(l.lamps, ","))
		end
		local old = 0
		for _, e in ipairs(d.of_type("definition")) do
			old = old + (e.ints.kind == 5 and 1 or 0)
		end
		for _, e in ipairs(d.of_type("instance")) do
			if E.is_lamp(e.id) then
				lines[#lines + 1] = string.format("lamp %d on %d lit %s at %d %d", e.id,
						e.ints.on, tostring(E.lamp_on(e.id)), e.ints.x, e.ints.z)
			end
		end
		lines[#lines + 1] = "switch definitions " .. old
		local der = E.elec_derived()
		for _, g in ipairs(der.control) do
			lines[#lines + 1] = "group " .. g.key .. ": " .. #g.gangs .. " " .. el.MODES[g.mode]
		end
		for _, wn in ipairs(der.warnings) do
			lines[#lines + 1] = "warning " .. wn.kind .. " " .. tostring(wn.id)
		end
		table.sort(lines)
		for _, ln in ipairs(lines) do
			log:info("fp lights " .. arg .. ": " .. ln)
		end
	elseif cmd == "lightface" then
		local ref, gang = arg:match("^(%S+) (%d+)$")
		local b = box(ref)
		local s = el.box_solid(d.ents, b, geom)
		local ex, ez = s.fx + s.nx * 700, s.fz + s.nz * 700
		local tx, tz = s.fx, s.fz
		if b.ints.gangs > 1 then
			-- Right, seen looking at it: (-nz, nx)
			local k = (gang == "2" and 1 or -1) * s.fw / 4
			tx, tz = tx - s.nz * k, tz + s.nx * k
		end
		M.pick_view("walk")
		S.walk.x, S.walk.z, S.walk.feet, S.walk.placed = ex, ez, 0, true
		local dx, dy, dz = tx - ex, s.fy - S.eye, tz - ez
		S.yaw = math.deg(math.atan2(dx, dz))
		S.pitch = math.deg(math.atan2(-dy, math.sqrt(dx * dx + dz * dz)))
		S.walk.yaw, S.walk.pitch = S.yaw, S.pitch
		S.dirty = true
		log:info(string.format("fp lights lightface %s: box %d gang %s", arg, b.id, gang))
	elseif cmd == "lightset" then
		local ref, g, c1, c2 = arg:match("^(%S+) (%d) (%S*) ?(%S*)$")
		local function ids(t)
			local out = {}
			for r in t:gmatch("[^,]+") do
				out[#out + 1] = box(r).id
			end
			return out
		end
		send({{op = "set", ent = {id = box(ref).id, ints = {gangs = tonumber(g)},
				lists = {controls1 = ids(c1), controls2 = ids(c2)}}}}, done("lightset " .. arg))
	elseif cmd == "lightpick" then
		select("ebox", box(arg).id)
		log:info("fp lights lightpick " .. arg)
	elseif cmd == "lampobjs" then
		local lampdef
		for _, e in ipairs(d.of_type("instance")) do
			lampdef = lampdef or E.is_lamp(e.id) and e.ints.def
		end
		local frame, ph, ops = d.placeholder(), {}, {}
		ops[1] = {op = "create", ent = {id = frame, type = "definition",
				ints = {kind = E.KIND.box, w = 600, h = 100, d = 600}}}
		for _, o in ipairs(LAMP_OBJS) do
			ph[o[1]] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = ph[o[1]], type = "instance",
					ints = {def = o[1] == "F" and frame or lampdef, layout = S.layout,
					x = o[2], z = o[3], align = o[1] == "F" and 0 or 1, on = 0}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "objgroup",
				lists = {members = {ph.F, ph.G1, ph.G2}}}}
		send(ops, function(err)
			for n, p in pairs(ph) do
				lamp_ids[n] = S.real[p]
			end
			done("lampobjs")(err)
		end)
	elseif cmd == "lampcase" then
		build_case(LAMP_BOXES, {{"LBsw", 1, {"LBdev"}}, {"LBsw", 2, {"LBout"}}},
				{}, {}, {}, "lampcase")
	elseif cmd == "lampstate" then
		local names, out = {}, {}
		for n, id in pairs(lamp_ids) do
			names[id] = n
		end
		local function list(ids)
			local t = {}
			for _, id in ipairs(ids) do
				t[#t + 1] = names[id] or tostring(id)
			end
			table.sort(t)
			return table.concat(t, ",")
		end
		for _, b in ipairs(LAMP_BOXES) do
			out[#out + 1] = b[1] .. "=" .. list(by_name(b[1]).lists.lamps)
		end
		local on = {}
		for _, o in ipairs(LAMP_OBJS) do
			if E.lamp_on(lamp_ids[o[1]]) then
				on[#on + 1] = lamp_ids[o[1]]
			end
		end
		log:info("fp lights lampstate " .. arg .. ": " .. table.concat(out, " ") ..
				" on=" .. list(on))
		local left = (S.guide and S.guide.left or ""):gsub("%d+", function(n)
			return names[tonumber(n)]
		end)
		local lb = S.linking and d.ents[S.linking]
		log:info("fp lights lamphint " .. arg .. ": linking=" ..
				(lb and lb.strs.name or "") .. " left=" .. left)
	elseif cmd == "proflamps" then
		local mat
		for _, p in ipairs(d.of_type("palette")) do
			mat = mat or p.ints.kind == 4 and p.id
		end
		local K = E.KIND
		local defs = {P1 = d.placeholder(), P2 = d.placeholder(), P3 = d.placeholder(),
			PB = d.placeholder(), PF = d.placeholder()}
		local bright = d.placeholder()
		local ops = {{op = "create", ent = {id = bright, type = "palette",
				ints = {kind = 4, brightness = 2000}, strs = {name = "Bright"}}},
			{op = "create", ent = {id = defs.P3, type = "definition",
				ints = {kind = K.profile, d = 100, mat = bright},
				lists = {pts = {-300, 0, 300, 0, 300, 300, 0, 300, 0, 600, -300, 600}}}},
			{op = "create", ent = {id = defs.P1, type = "definition",
				ints = {kind = K.profile, d = 100, mat = mat},
				lists = {pts = {-300, 0, 300, 0, 300, 300, 0, 300, 0, 600, -300, 600}}}},
			{op = "create", ent = {id = defs.P2, type = "definition",
				ints = {kind = K.profile, d = 100, mat = mat},
				lists = {pts = {-300, 0, 300, 0, 300, 600, 200, 600, 200, 100, -200, 100,
				-200, 600, -300, 600}}}},
			{op = "create", ent = {id = defs.PB, type = "definition",
				ints = {kind = K.box, w = 600, h = 100, d = 600}}},
			{op = "create", ent = {id = defs.PF, type = "definition",
				ints = {kind = K.furniture, piece = 2, w = 450, h = 900, d = 500, mat = mat}}}}
		-- (the plan's other lamps off, for the shots)
		for _, e in ipairs(d.of_type("instance")) do
			if E.is_lamp(e.id) then
				ops[#ops + 1] = {op = "set", ent = {id = e.id, ints = {on = 0}}}
			end
		end
		local ph = {}
		for _, o in ipairs(PROF_OBJS) do
			ph[o[1]] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = ph[o[1]], type = "instance",
					ints = {def = defs[o[1]], layout = S.layout, x = o[2], z = o[3],
					align = o[1] == "PF" and 0 or 1, on = 0}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "objgroup",
				lists = {members = {ph.P2, ph.P3, ph.PB}}}}
		for n, at in pairs({LBp1 = {2500, 1500}, LBp2 = {3300, 2700}}) do
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "ebox",
					ints = {layout = S.layout, role = R.ceiling, x = at[1], z = at[2],
					surface = 1}, strs = {name = n}}}
		end
		send(ops, function(err)
			for n, p in pairs(ph) do
				prof_ids[n] = S.real[p]
			end
			done("proflamps")(err)
		end)
	elseif cmd == "proflook" then
		local n, dz = arg:match("^(%S+) (%-?%d+)$")
		local tx, ty, tz = prof_mid(n)
		local ex, ez = tx, tz + tonumber(dz)
		M.pick_view("walk")
		S.walk.x, S.walk.z, S.walk.feet, S.walk.placed = ex, ez, 0, true
		local dx, dy, dz2 = tx - ex, ty - S.eye, tz - ez
		S.yaw = math.deg(math.atan2(dx, dz2))
		S.pitch = math.deg(math.atan2(-dy, math.sqrt(dx * dx + dz2 * dz2)))
		S.walk.yaw, S.walk.pitch = S.yaw, S.pitch
		S.dirty = true
		log:info("fp lights proflook " .. arg)
	elseif cmd == "profstate" then
		local names, out = {}, {}
		for n, id in pairs(prof_ids) do
			names[id] = n
		end
		for _, b in ipairs({"LBp1", "LBp2"}) do
			local t = {}
			for _, id in ipairs(by_name(b).lists.lamps) do
				t[#t + 1] = names[id] or tostring(id)
			end
			table.sort(t)
			out[#out + 1] = b .. "=" .. table.concat(t, ",")
		end
		for _, o in ipairs(PROF_OBJS) do
			local id = prof_ids[o[1]]
			local x, y, z = prof_mid(o[1])
			local lights = lights_at(x, y, z)
			local it = E.inst_data[id]
			out[#out + 1] = string.format("%s=%s,%s,%d,%s", o[1], tostring(E.is_lamp(id)),
					tostring(E.lamp_on(id)), lights, tostring(it.tint_a)) ..
					(it.profile and (geom.point_in_polygon(x - it.ox, y - it.oy,
					E.profile_points(it.def)) and ",in" or ",out") or "")
		end
		out[#out + 1] = string.format("G=%d,%d", lights_at(group_mid(0, 0)))
		log:info("fp lights profstate " .. arg .. ": " .. table.concat(out, " "))
	elseif cmd == "profset" then
		local n, on = arg:match("^(%S+) (%d)$")
		send({{op = "set", ent = {id = prof_ids[n], ints = {on = tonumber(on)}}}},
				done("profset " .. arg))
	elseif cmd == "profdrag" then
		-- As a drag's frames after its first: the instances placed again,
		-- the nodes moved (M.rebuild_light); then put back
		local names, dx = arg:match("^(%S+) (%-?%d+)$")
		local inst, moved = {}, {}
		for n in names:gmatch("[^,]+") do
			inst[prof_ids[n]], moved[n] = true, tonumber(dx)
		end
		local x, y, z = group_mid(moved.P2 or 0, moved.P3 or 0)
		S.drag = {kind = "move", inst = inst, nodes = {}, dx = tonumber(dx), dz = 0,
				moved = true, light = true}
		E.M.rebuild_light()
		log:info("fp lights profdrag " .. arg .. ": " .. lights_at(x, y, z))
		S.drag, S.dirty = nil, true
	elseif cmd == "lampraw" then
		send({{op = "set", ent = {id = by_name(arg).id, ints = {outlet = 1}}}},
				done("lampraw " .. arg))
	else
		return false
	end
	return true
end

-- [FP_EL_SIGNAL_NAMES] On top of the case (electrical_signal_check): a
-- third living room lamp switched alone, on circuit 1 (a group derived
-- before the kitchen's), and the kitchen's switch down to one lamp
local SIG_BOXES = {
	{"Living C", R.ceiling, 3000, 3000},
	{"SW N", R.switch, 3000, 4000, 3000, 3000, 1050},
}
local SIG_CONTROLS = {{"SW N", 1, {"Living C"}}, {"SW K", 1, {"Kitchen 1"}}}
local SIG_RUNS = {{1, "Living A", "Living C", 2}, {1, "Living C", "SW N", 2}}

-- The signal names' check's commands; false for another
local function sig_command(cmd, arg)
	if cmd == "sigadd" then
		build_case(SIG_BOXES, SIG_CONTROLS, {}, SIG_RUNS, {}, "sigadd")
	elseif cmd == "sigset" or cmd == "signame" or cmd == "sigmode" or cmd == "boxlabel" or
			cmd == "boxcode" then
		-- A box's signals, its name, its outputs' modes, its label
		-- ([FP_BOX_LABEL]) or its code ([FP_EQUIP_CODE]), by its name, as an
		-- agent's edit: "sigset SW K=M2,", "signame Living C=Kitchen 1",
		-- "sigmode SW W=2,0", "boxlabel KJ=J1", "boxcode G54=PK" (a byte
		-- as a backslash, x and two hex digits, for UTF-8 the server is to
		-- refuse)
		local n, v = arg:match("^(.-)=(.*)$")
		v = v:gsub("\\x(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
		local ent, modes = {id = by_name(n).id}, {}
		for m in v:gmatch("%d+") do
			modes[#modes + 1] = tonumber(m)
		end
		if cmd == "sigmode" then
			ent.lists = {mode = modes}
		else
			ent.strs = {[cmd == "sigset" and "signals" or cmd == "boxlabel" and "label" or
					cmd == "boxcode" and "code" or "name"] = v}
		end
		send({{op = "set", ent = ent}}, done(cmd .. " " .. arg))
	elseif cmd == "labelwarn" then
		-- [FP_BOX_LABEL] Each label warning, shown or hidden (Not now);
		-- "labelwarn <tag> hide" hides them first, as Not now does
		local der = E.elec_derived()
		local list = {}
		for _, wn in ipairs(der.warnings) do
			list[#list + 1] = wn.kind == "box_label" and wn or nil
		end
		if arg:find(" hide$") then
			E.elec_hide(list)
		end
		E.elec_shown_warnings()
		for _, wn in ipairs(list) do
			log:info("fp elec labelwarn " .. arg:match("^%S+") .. ": " ..
					(E.elec_hidden(wn) and "hidden " or "shown ") .. wn.text)
		end
		log:info("fp elec labelwarn " .. arg:match("^%S+") .. ": " .. #list)
	elseif cmd == "sigannex" then
		-- [FP_MULTI_BOARD] An Annex building: its board, a circuit, ASW1
		-- keeping M2 (kept in the first building too) for AL1, ASW2
		-- automatic for AL2; then the legend's lines and the signal warnings
		local d = doc()
		if arg == "log" then
			local der = E.elec_derived()
			for _, l in ipairs(el.group_legend(d.ents, der)) do
				log:info("fp elec sigannex: legend " .. l)
			end
			for _, wn in ipairs(der.warnings) do
				if wn.kind == "signal_name" then
					log:info("fp elec sigannex: warning " .. wn.text)
				end
			end
			return log:info("fp elec sigannex: end")
		end
		local p = {}
		for _, n in ipairs({"l", "b", "c", "j", "l1", "l2", "s1", "s2"}) do
			p[n] = d.placeholder()
		end
		local function box(id, name, role, x, z, more)
			local i = {layout = p.l, role = role, x = x, z = z}
			for k, v in pairs(more or {}) do
				i[k] = v
			end
			return {op = "create", ent = {id = id, type = "ebox", ints = i, strs = {name = name}}}
		end
		local ops = {{op = "create", ent = {id = p.l, type = "layout", ints = {x = 30000},
				strs = {name = "Annex floor", group = "Annex"}}},
			box(p.b, "Annex board", R.board, 1000, 1000),
			box(p.j, "AJ", R.junction, 2000, 1000),
			box(p.l1, "AL1", R.ceiling, 3000, 1000), box(p.l2, "AL2", R.ceiling, 3000, 2000),
			{op = "create", ent = {id = p.c, type = "circuit", ints = {board = p.b, number = 1}}}}
		for k, s in ipairs({p.s1, p.s2}) do
			ops[#ops + 1] = box(s, "ASW" .. k, R.switch, 2000, 1000 + 1000 * k)
			ops[#ops].ent.lists = {controls1 = {k == 1 and p.l1 or p.l2}}
			ops[#ops].ent.strs.signals = k == 1 and "M2" or ""
		end
		for _, r in ipairs({{p.b, p.j}, {p.j, p.l1}, {p.j, p.s1}, {p.j, p.l2}, {p.j, p.s2}}) do
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "erun",
					ints = {circuit = p.c, a = r[1], b = r[2], route = 2}, lists = {pts = {}}}}
		end
		send(ops, done("sigannex"))
	elseif cmd == "sigdump" then
		-- Every group's letter, every run's label, every controller's
		-- signals, the signal warnings; the legend's lines as drawn, in order
		E.elec_overlay(function() end, function() end)
		local d, der, lines = doc(), E.elec_derived(), {}
		for _, g in ipairs(der.groups) do
			lines[#lines + 1] = "group " .. g.letter .. (g.auto and " auto" or " kept") ..
					": " .. g.name
		end
		for id, r in pairs(der.runs) do
			local e = d.ents[id]
			lines[#lines + 1] = "run " .. el.box_name(d.ents, e.ints.a) .. "-" ..
					el.box_name(d.ents, e.ints.b) .. ": " .. el.items_short(r.items, der)
		end
		for _, b in ipairs(d.of_type("ebox")) do
			lines[#lines + 1] = el.CONTROLLERS[b.ints.role] and
					"signals " .. b.strs.name .. ": '" .. b.strs.signals .. "'" or nil
		end
		for _, wn in ipairs(der.warnings) do
			lines[#lines + 1] = wn.kind == "signal_name" and "warning " .. wn.text or nil
		end
		table.sort(lines)
		for c = 0, labels_node():GetNumChildren() - 1 do
			local t = labels_node():GetChild(c):GetComponent("Text3D").text
			lines[#lines + 1] = (t:find("^%S+: .* %(.*%)") or t:find("^%*:")) and
					"legend " .. t or nil
		end
		for _, l in ipairs(lines) do
			log:info("fp elec sig " .. arg .. ": " .. l)
		end
		log:info("fp elec sig " .. arg .. ": end")
	else
		return false
	end
	return true
end

-- [FP_EL_FILL_MOUNTING] (electrical_view_check, on the case, north-east
-- of the building, ceiling boxes) Each filled kind flush ("F..") at z
-- 5800 and surface ("S..") at z 5350, 350 mm apart, on no circuit;
-- lamps at z 4650 on circuit 8, from the board to LJ: LJ feeding FL1 (a
-- lamp, flush) from the west, FL1 feeding SL1 (surface), it FL0 (a lamp
-- point), N2 feeding SL0 (a lamp point, surface, apart from the board)
-- from the north; FL1's two runs drawn from their far ends' other way
-- (FL1-LJ, the derived rev; N1-FL1, N1 past it), N1's made first; TWO on
-- circuits 8 and 9
local FILL_KINDS = {{"O", R.outlet}, {"D", R.outlet, {outlet = 1}}, {"3", R.outlet, {outlet = 2}},
	{"S", R.switch}, {"J", R.junction}, {"V", R.device}, {"T", R.thermostat}, {"C", R.cabinet},
	{"E", R.equipment}}
local function fill_command(cmd, arg)
	if cmd == "fillcase" then
		local boxes = {}
		for k, f in ipairs(FILL_KINDS) do
			for _, m in ipairs({{"F", 0, 5800}, {"S", 1, 5350}}) do
				local ints = {surface = m[2]}
				for key, v in pairs(f[3] or {}) do
					ints[key] = v
				end
				boxes[#boxes + 1] = {m[1] .. f[1], f[2], 6300 + 350 * (k - 1), m[3], nil, nil, nil, ints}
			end
		end
		for _, b in ipairs({{"LJ", R.junction, 6300}, {"FL1", R.ceiling, 6900, {lamp_sym = 1}},
				{"SL1", R.ceiling, 7700, {lamp_sym = 1, surface = 1}}, {"FL0", R.ceiling, 8500},
				{"SL0", R.ceiling, 9300, {surface = 1}}}) do
			boxes[#boxes + 1] = {b[1], b[2], b[3], 4650, nil, nil, nil, b[4]}
		end
		for _, b in ipairs({{"N1", 6900}, {"TWO", 7900}, {"T9", 8500}, {"N2", 9300}}) do
			boxes[#boxes + 1] = {b[1], R.junction, b[2], 5000}
		end
		build_case(boxes, {}, {{8, "Fills", {}}, {9, "Fills 2", {}}}, {{8, "N1", "FL1", 2},
			{8, "FL1", "LJ", 2}, {8, "FL1", "SL1", 2}, {8, "SL1", "FL0", 2}, {8, "N2", "SL0", 2},
			{8, "TWO", "N1", 2}, {9, "TWO", "T9", 2}, {8, "Main board", "LJ", 2}}, {}, "fillcase")
	elseif cmd == "fills" then
		-- Each box's symbol frame (origin x z, u, v, unit mm), its colour
		-- (its first line's) and how many fills it has, as collected
		local L = E.elec_collect(settings(), mm_per_px())
		local col, fills = {}, {}
		for _, l in ipairs(L.lines) do
			col[l[6]] = col[l[6]] or l[5]
			fills[l[6]] = (fills[l[6]] or 0) + (type(l[9]) == "table" and 1 or 0)
		end
		for _, b in ipairs(boxes_here()) do
			local c = col[b.id]
			if c then
				log:info(string.format("fp elec fill %s: %.1f %.1f %.4f %.4f %.4f %.4f %.3f rgb %d %d %d fills %d",
						b.e.strs.name, b.x, b.z, b.ux, b.uz, b.vx, b.vz, sym_unit(), c.r * 255 + 0.5,
						c.g * 255 + 0.5, c.b * 255 + 0.5, fills[b.id]))
			end
		end
		-- (and each run's rev, the derived "b toward the board")
		local d = doc()
		for id, r in pairs(E.elec_derived().runs) do
			log:info(string.format("fp elec fill run %s-%s: rev %s", el.box_name(d.ents, d.ents[id].ints.a),
					el.box_name(d.ents, d.ents[id].ints.b), tostring(r.rev and true or false)))
		end
	else
		return false
	end
	return true
end

-- The controls' check's commands, out of the handler (Lua's 60
-- upvalues a function); false for another
local function ctl_command(cmd, arg)
	if cmd == "ctlcase" then
		build_case(CTL_BOXES, {}, CTL_CIRCUITS, CTL_RUNS, {}, "ctlcase")
	elseif cmd == "crawlcase" then
		-- (the floor's cavity open, for the runs through it)
		send({{op = "set", ent = {id = S.layout, ints = {cavity_floor = 1}}}})
		build_case(CRAWL_BOXES, {}, CRAWL_CIRCUITS, CRAWL_RUNS, {}, "crawlcase")
	elseif cmd == "boxset" then
		-- A box's field by its name: "boxset Crawl place 2", "boxset SW X height 1100"
		local n, k, v = arg:match("^(.+) (%S+) (%-?%d+)$")
		send({{op = "set", ent = {id = by_name(n).id, ints = {[k] = tonumber(v)}}}},
				done("boxset " .. arg))
	elseif cmd == "boxints" then
		-- A box's fields by its name, an int or a list: "boxints K role
		-- supply" ([FP_CABINET_MAINS])
		local n, rest = arg:match("^(%S+) (.*)$")
		local e, t = by_name(n), {}
		for k in rest:gmatch("%S+") do
			t[#t + 1] = k .. " " .. tostring(e.ints[k] or table.concat(e.lists[k] or {}, ","))
		end
		log:info("fp elec boxints " .. arg .. ": " .. table.concat(t, ", "))
	elseif cmd == "runmove" then
		-- Run a|b onto run c|d's circuit: "runmove J2|K J1|K"
		local rs = {}
		for a, b in arg:gmatch("(%S+)|(%S+)") do
			local ea, eb = by_name(a), by_name(b)
			for _, r in ipairs(ea and eb and doc().of_type("erun") or {}) do
				if r.ints.a == ea.id and r.ints.b == eb.id then
					rs[#rs + 1] = r
				end
			end
		end
		if #rs ~= 2 then
			return log:info("fp elec: runmove " .. arg .. ": no such runs")
		end
		send({{op = "set", ent = {id = rs[1].id, ints = {circuit = rs[2].ints.circuit}}}},
				done("runmove " .. arg))
	elseif cmd == "cabsensor" then
		-- [FP_CABINET_MAINS] Power circuit 3, a run from the board to K, K's
		-- supply; "cabsensor kind": that circuit made a sensor circuit
		local k = by_name("K")
		if arg == "kind" then
			send({{op = "set", ent = {id = k.lists.supply[1], ints = {kind = 2, section = 5}}}},
					done("cabsensor kind"))
		else
			local c, b = doc().placeholder(), by_name("Main board").id
			send({{op = "create", ent = {id = c, type = "circuit", ints = {board = b, number = 3}}},
				{op = "create", ent = {id = doc().placeholder(), type = "erun",
					ints = {circuit = c, a = b, b = k.id, route = 2}}},
				{op = "set", ent = {id = k.id, lists = {supply = {c}}}}}, done("cabsensor"))
		end
	elseif cmd == "crawl" then
		-- Each run's length, each line to buy, each box off the walls'
		-- place, height and cuboid's bottom and top
		local d, der, lines = doc(), E.elec_derived(), {}
		for id, r in pairs(der.runs) do
			local e = d.ents[id]
			lines[#lines + 1] = string.format("run %s-%s: %d mm", el.box_name(d.ents, e.ints.a),
					el.box_name(d.ents, e.ints.b), math.floor(r.len + 0.5))
		end
		for _, r in ipairs(el.listing(d.ents, geom, der)) do
			lines[#lines + 1] = "buy " .. r.kind .. " " .. r.item .. ": " .. r.qty .. " " .. r.unit
		end
		for _, b in ipairs(d.of_type("ebox")) do
			if b.ints.wall == 0 then
				local s = el.box_solid(d.ents, b, geom)
				lines[#lines + 1] = string.format("box %s: role %d place %d, height %d, cuboid %d %d",
						el.box_name(d.ents, b.id), b.ints.role, b.ints.place,
						el.box_height(d.ents, b, geom), math.floor(s.y - s.hy + 0.5),
						math.floor(s.y + s.hy + 0.5))
			end
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info("fp elec crawl " .. arg .. ": " .. l)
		end
	elseif cmd == "ctl" then
		-- A stage's controls, as the Controls tool and panel set them
		local ops = {}
		for _, st in ipairs(CTL_STAGES[arg]) do
			local lists = {}
			for k, l in pairs(st[2]) do
				lists[k] = {}
				for j, v in ipairs(l) do
					lists[k][j] = type(v) == "string" and by_name(v).id or v
				end
			end
			ops[#ops + 1] = {op = "set", ent = {id = by_name(st[1]).id, lists = lists}}
		end
		send(ops, done("ctl " .. arg))
	elseif cmd == "ctldump" then
		-- Every run's circuit, conductors, label, cable and length; every
		-- controller's inserts; the warnings
		local d, der, lines = doc(), E.elec_derived(), {}
		for id, r in pairs(der.runs) do
			local e = d.ents[id]
			lines[#lines + 1] = string.format("run %d %s-%s: %s | %s | %s | %d mm",
					d.ents[e.ints.circuit].ints.number, el.box_name(d.ents, e.ints.a),
					el.box_name(d.ents, e.ints.b), r.text, el.items_short(r.items, der),
					r.cable, math.floor(r.len + 0.5))
		end
		for id, b in pairs(der.boxes) do
			lines[#lines + 1] = "box " .. el.box_name(d.ents, id) .. ": " .. b.inserts ..
					" | " .. inserts_short(der, d.ents[id])
		end
		for _, g in ipairs(der.groups) do
			lines[#lines + 1] = "group " .. g.letter .. " " .. d.ents[g.circuit].ints.number ..
					": " .. g.name .. ", " .. el.MODES[g.mode]
		end
		for _, wn in ipairs(der.warnings) do
			lines[#lines + 1] = "warning " .. wn.kind .. ": " .. wn.text
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info("fp elec ctl " .. arg .. ": " .. l)
		end
	elseif cmd == "conduits" then
		-- [FP_CONDUIT_AUTO_SIZE] The pick for cables (kind, PE, conductors,
		-- section), a run's own size, the plan's smallest and largest
		-- ([FP_CONDUIT_RANGE]); each run's conduit; the listing's
		local lines = {}
		for _, c in ipairs({{1, 0, 4, 1, 0, 16, 50}, {1, 0, 5, 1, 0, 16, 50},
				{1, 0, 3, 2, 0, 16, 50}, {1, 0, 4, 2, 0, 16, 50}, {2, 1, 3, 1, 0, 16, 50},
				{2, 1, 3, 3, 0, 16, 50}, {1, 0, 1, 1, 0, 20, 50}, {1, 0, 60, 2, 0, 16, 50},
				{1, 0, 7, 2, 0, 16, 20}, {1, 0, 7, 2, 32, 16, 20}, {1, 0, 6, 1, 16, 16, 50},
				{1, 0, 3, 1, 0, 25, 16}}) do
			local name, ods = el.cables(c[1], c[2], c[3], c[4])
			local d, w = el.conduit_size(ods, c[5], c[6], c[7])
			lines[#lines + 1] = "pick " .. name .. " own " .. c[5] .. " min " .. c[6] ..
					" max " .. c[7] .. ": " .. d .. (w and " (" .. w .. ")" or "")
		end
		local d, der = doc(), E.elec_derived()
		-- ([FP_RUN_LABEL_CONDUIT] and its label's first line, as built now)
		E.elec_overlay(function() end, function() end)
		for id, r in pairs(der.runs) do
			local e, lt = d.ents[id], label_text()[id]
			local name = el.box_name(d.ents, e.ints.a) .. "-" .. el.box_name(d.ents, e.ints.b)
			lines[#lines + 1] = r.conduit and "run " .. name .. ": " .. r.conduit_d or nil
			lines[#lines + 1] = r.conduit and lt and "label " .. name .. ": " ..
					lt.over:match("[^\n]*") or nil
		end
		for _, r in ipairs(el.listing(d.ents, geom, der)) do
			lines[#lines + 1] = r.kind == "Conduit" and "buy " .. r.item .. ": " .. r.qty ..
					" " .. r.unit .. ", " .. r.notes or nil
		end
		-- Too full: the data run (circuit 4's) unchecked in a conduit with
		-- n copies of it on circuits of their own; the warning on a copy.
		-- The runs' ints and the plan's settings changed by ints and sets
		-- ([FP_CONDUIT_RANGE]: 3 x 5.5 mm need 25 mm)
		local function full(tag, n, ints, sets)
			local ents, run = {}, nil
			local function copy(e, id, a, b)
				local t = {id = id, type = e.type, strs = e.strs, lists = e.lists, ints = {}}
				for _, s in ipairs({e.ints, a, b or {}}) do
					for k, v in pairs(s) do
						t.ints[k] = v
					end
				end
				ents[id] = t
			end
			for id, e in pairs(d.ents) do
				ents[id] = e
				run = e.type == "erun" and d.ents[e.ints.circuit].ints.kind == 1 and e or run
				if e.type == "settings" then
					copy(e, id, sets)
				end
			end
			copy(run, run.id, {conduit = 1, unchecked = 1}, ints)
			for k = 1, n do
				copy(d.ents[run.ints.circuit], 1000000 + k, {number = 1000 + k})
				copy(run, 2000000 + k, {circuit = 1000000 + k, conduit = 1, unchecked = 0}, ints)
			end
			-- (none warned: "full <tag> <its size>" alone)
			local der, quiet = el.derive(ents, geom), true
			for _, w in ipairs(der.warnings) do
				quiet = quiet and w.kind ~= "conduit_full"
				lines[#lines + 1] = w.kind == "conduit_full" and "full " .. tag .. " " ..
						der.runs[w.id].conduit_d .. " " .. w.text ..
						(w.id > 2000000 and " (on a checked run)" or "") or nil
			end
			lines[#lines + 1] = quiet and "full " .. tag .. " " .. der.runs[2000001].conduit_d or nil
		end
		full("40", 40, {}, {})
		full("max", 2, {}, {el_conduit_max = 20})
		full("own", 2, {conduit_d = 20}, {})
		full("exist", 2, {conduit_d = 20, exist_conduit = 1}, {})
		full("fits", 1, {conduit_d = 20}, {el_conduit_max = 20})
		-- [FP_EXIST_CONDUIT_MIN] An existing one with no size: the plan's
		-- smallest, 16 mm warned (needs 25), 20 mm for 2 fits
		full("exist0", 2, {exist_conduit = 1}, {})
		full("exist0fits", 1, {exist_conduit = 1}, {el_conduit_d = 20})
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info("fp elec conduits " .. arg .. ": " .. l)
		end
		log:info("fp elec conduits " .. arg .. ": end")
	elseif cmd == "twincase" then
		build_case(TWIN_BOXES, {}, TWIN_CIRCUITS, TWIN_RUNS, {}, "twincase")
	elseif cmd == "tickcase" then
		build_case(TICK_BOXES, TICK_CONTROLS, {{7, "Ticks", {cond = 31}}}, TICK_RUNS, {},
				"tickcase")
	elseif cmd == "datacase" then
		build_case(DATA_BOXES, {}, DATA_CIRCUITS, DATA_RUNS, {}, "datacase")
	elseif cmd == "sensorcase" then
		build_case(SENSOR_CASE[1], {}, SENSOR_CASE[2], SENSOR_CASE[3], {}, "sensorcase")
	elseif cmd == "tubes" then
		-- [FP_SENSORS] "tubes <tag>": each run in conduit, by its boxes'
		-- names and circuit: its conduit's size and how many cables in it
		local d, der, lines, n = doc(), E.elec_derived(), {}, {}
		for _, r in pairs(der.runs) do
			if r.conduit then
				n[r.tube] = (n[r.tube] or 0) + #r.ods
			end
		end
		for id, r in pairs(der.runs) do
			local e = d.ents[id]
			if r.conduit then
				lines[#lines + 1] = string.format("%s-%s c%d: %d mm, %d cables",
						el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b),
						d.ents[e.ints.circuit].ints.number, r.conduit_d, n[r.tube])
			end
			-- (and a signal cable's beside mains)
			if r.mains or r.emc then
				lines[#lines + 1] = string.format("mains %s-%s c%d: %s | %s",
						el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b),
						d.ents[e.ints.circuit].ints.number, tostring(r.mains), tostring(r.emc))
			end
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info("fp elec tubes " .. arg .. ": " .. l)
		end
	elseif cmd == "sidecase" then
		build_case(SIDE_BOXES, {}, SIDE_CIRCUITS, SIDE_RUNS, {}, "sidecase")
	elseif cmd == "listcase" then
		build_case(LIST_BOXES, {}, LIST_CIRCUITS, LIST_RUNS, {}, "listcase")
	elseif cmd == "listing" then
		-- [FP_RUN_LABEL_LISTS] "listing on|off": off, the labels with no
		-- free spot where they went before
		set_listing(arg == "on")
		E.elec_overlay(function() end, function() end)
		log:info("fp elec listing " .. arg)
	elseif cmd == "lists" then
		-- [FP_RUN_LABEL_LISTS] "lists <tag>": the last screen's build's
		-- listings and a PDF's at each text size ("pdf 50"): how many and
		-- their entries, the labels left where they went; the entries
		-- meeting a symbol, a label or ticks placed before them; entries
		-- with no leader from the listing to their land in the lines, or
		-- not all their ticks there; two leaders of a listing crossing; a
		-- listing over one of its entries' runs; a PDF's listing and a land
		-- of it on no one drawing of the run's pages; entries wrapped, their
		-- lines after the first indented, the longest line; the screen's
		-- run labels meeting a symbol or another label; each entry's text.
		-- The screen's runs with no free spot (each's label and what it
		-- meets) and, against the last "lists": those that had none then
		-- and are not listed now or the other way round, and the others'
		-- labels not where they were. [FP_BOX_LABEL_LISTS] The boxes' entries
		-- apart, as many and those where they went; their leaders not ending
		-- on one of their symbol's strokes; box labels meeting a symbol (but their
		-- own) or another label.
		E.elec_overlay(function() end, function() end)
		local over = 0
		local runs = {fell = {}, at = {}}
		local ids = {}
		for id, lt in pairs(label_text()) do
			local at = {}
			for _, r in ipairs(lt.blocks) do
				local hit = false
				for _, q in ipairs(placed_syms()) do
					hit = hit or overlap(r, q)
				end
				for _, q in ipairs(placed_blocks()) do
					hit = hit or q ~= r and overlap(r, q)
				end
				over = over + (hit and 1 or 0)
				at[#at + 1] = string.format("%.3f,%.3f", r.cx, r.cz)
			end
			runs.fell[id], runs.at[id] = lt.fell, table.concat(at, ";")
			ids[#ids + 1] = id
		end
		table.sort(ids)
		local nfell, differ, moved = 0, 0, 0
		for _, id in ipairs(ids) do
			if runs.fell[id] then
				nfell = nfell + 1
				log:info(string.format("fp elec lists %s fell %d %s: %s", arg, id,
						label_text()[id].over:gsub("\n", "|"), tostring(runs.fell[id])))
			end
			if last_runs then
				differ = differ + ((runs.fell[id] ~= nil) ~= (last_runs.fell[id] ~= nil) and 1 or 0)
				moved = moved + (not runs.fell[id] and not last_runs.fell[id] and
						runs.at[id] ~= last_runs.at[id] and 1 or 0)
			end
		end
		last_runs = runs
		log:info(string.format("fp elec lists %s runs: fell %d, differ %d, moved %d", arg, nfell,
				differ, moved))
		-- [FP_LABEL_NEAR_OWN] A build's box labels nearer another box's
		-- symbol than their own; its run labels (a PDF's those of boxes and
		-- runs on a page at its scale) nearer another run's line going their way
		-- (within 30°), or ticks drawn before theirs, than their own run's
		-- line (to its "near" at most): as the placement measures them, its
		-- lines (each curve's fourth points joined, a twin's shared curve)
		-- and ticks, each named; a label with no free spot and listings on
		-- not counted (a listing's entry), with them off where it went
		local function near_counts(kind, ls)
			local nb, ab, nr, ar = 0, 0, 0, 0
			for _, r in ipairs(ls.blocks) do
				if r.own and (not ls.frames or ls.frames[r.own]) then
					local own, by = math.huge, nil
					for _, q in ipairs(ls.syms) do
						own = q.id == r.own and apart(r, q, own) or own
					end
					for _, q in ipairs(ls.syms) do
						by = by or q.id ~= r.own and apart(r, q, own) < own - 0.01 and q.id or nil
					end
					nb, ab = nb + 1, ab + (by and 1 or 0)
					if by then
						log:info(string.format("fp elec lists %s %s near: box %d's label nearer %s",
								arg, kind, r.own, tostring(by)))
					end
				end
			end
			for id, lt in pairs(ls.labels) do
				for _, r in ipairs(lt.fell ~= true and (not ls.frames or ls.frames[id]) and lt.blocks or {}) do
					local own, by = ls.near, nil
					for _, q in ipairs(ls.wires) do
						own = q.run == id and apart(r, q, own) or own
					end
					for _, q in ipairs(ls.wires) do
						by = by or q.run ~= id and math.abs(q.ux * r.ux + q.uz * r.uz) > 0.866 and
								apart(r, q, own) < own - 0.01 and "line of " .. q.run or nil
					end
					for k = 1, lt.before or 0 do
						local q = ls.ticks[k]
						by = by or apart(r, q, own) < own - 0.01 and
								string.format("ticks at %.0f %.0f", q.cx, q.cz) or nil
					end
					nr, ar = nr + 1, ar + (by and 1 or 0)
					if by then
						log:info(string.format("fp elec lists %s %s near: run %d's label nearer the %s",
								arg, kind, id, by))
					end
				end
			end
			log:info(string.format("fp elec lists %s %s near: box labels %d, nearer another %d; " ..
					"run labels %d, nearer another %d", arg, kind, nb, ab, nr, ar))
		end
		local der = E.elec_derived()
		local kinds = {}
		for k in pairs(placed_lists()) do
			kinds[#kinds + 1] = k
		end
		table.sort(kinds)
		for _, kind in ipairs(kinds) do
			local ls = placed_lists()[kind]
			near_counts(kind, ls)
			local n, meets, nolead, noticks, cross, own, split, wrapped, ind, longest =
					0, 0, 0, 0, 0, 0, 0, 0, 0, 0
			local nbox, offsym, boxover = 0, 0, 0
			-- (a PDF's boxes on a page at its scale: the rest not drawn)
			for _, r in ipairs(ls.blocks) do
				local hit = false
				local own = r.own and (not ls.frames or ls.frames[r.own]) and r.own
				for _, q in ipairs(own and ls.syms or {}) do
					hit = hit or q.id ~= r.own and overlap(r, q)
				end
				for _, q in ipairs(own and ls.blocks or {}) do
					hit = hit or q ~= r and overlap(r, q)
				end
				boxover = boxover + (hit and 1 or 0)
			end
			-- (a line in ls.segs from a to b; its middle at x, z)
			local sg = ls.segs
			local function seg(a, b)
				for k = 1, #sg, 5 do
					if sg[k] == a[1] and sg[k + 1] == a[2] and sg[k + 2] == b[1] and sg[k + 3] == b[2] then
						return true
					end
				end
				return false
			end
			local function mid(x, z)
				for k = 1, #sg, 5 do
					if type(sg[k]) == "number" and math.abs((sg[k] + sg[k + 2]) / 2 - x) < 1e-3 and
							math.abs((sg[k + 1] + sg[k + 3]) / 2 - z) < 1e-3 then
						return true
					end
				end
				return false
			end
			local function inside(r, f)
				local ex, ez = math.abs(r.ux) * r.hw + math.abs(r.uz) * r.hh,
						math.abs(r.uz) * r.hw + math.abs(r.ux) * r.hh
				return r.cx - ex >= f[1] and r.cz - ez >= f[2] and r.cx + ex <= f[3] and
						r.cz + ez <= f[4]
			end
			for _, es in ipairs(ls) do
				for i, e in ipairs(es) do
					if not e.m.box then
						n = n + 1
					else
						-- (a box's: its leader's end on a stroke of its symbol, its
						-- nearest within 0.01 mm)
						nbox = nbox + 1
						local near = math.huge
						for _, q in ipairs(ls.syms) do
							for _, k in ipairs(q.id == e.id and q.strokes or {}) do
								local dx, dz = k[3] - k[1], k[4] - k[2]
								local t = math.max(0, math.min(1, ((e.to[1] - k[1]) * dx +
										(e.to[2] - k[2]) * dz) / math.max(dx * dx + dz * dz, 1e-12)))
								near = math.min(near, geom.len(k[1] + dx * t - e.to[1], k[2] + dz * t - e.to[2]))
							end
						end
						offsym = offsym + (near < 0.01 and 0 or 1)
					end
					local hit = false
					for _, q in ipairs(ls.syms) do
						hit = hit or overlap(e.r, q)
					end
					for k = 1, #ls.blocks do
						hit = hit or ls.blocks[k] ~= e.r and overlap(e.r, ls.blocks[k])
					end
					for k = 1, #ls.ticks do
						hit = hit or overlap(e.r, ls.ticks[k])
					end
					meets = meets + (hit and 1 or 0)
					-- ([FP_LEADER_LEGS] its segments drawn, the first level from
					-- its listing's side, 8 text heights long at least, away
					-- from the entries; the entries' near edges all one gap off
					-- the side: a right side's right aligned)
					local ok = e.leg[1] == e.from and e.leg[#e.leg] == e.to
					for j = 2, #e.leg do
						ok = ok and seg(e.leg[j - 1], e.leg[j])
					end
					local l1, sx = e.leg[2][1] - e.from[1], es[1].from[1] - es[1].r.cx
					-- (straight to one level with the side or behind it)
					local behind = (e.to[1] - e.from[1]) * (sx > 0 and 1 or -1) <= 0.5 * e.tm
					ok = ok and (behind and #e.leg == 2 or #e.leg >= 3 and e.leg[2][2] == e.from[2] and l1 * sx > 0 and
							(e.nest or math.abs(l1) >= E.leg_len(e.from, e.to, sx > 0 and 1 or -1, e.tm) - 1e-6) and
							math.abs(l1) <= math.max(math.abs(e.to[1] - e.from[1]), 0.1 * e.tm) + 1e-6) and
							e.from[1] == es[1].from[1]
					local edge = e.r.cx + (sx > 0 and e.r.hw or -e.r.hw)
					local edge1 = es[1].r.cx + (sx > 0 and es[1].r.hw or -es[1].r.hw)
					ok = ok and math.abs((e.from[1] - edge) - (es[1].from[1] - edge1)) < 1e-6
					nolead = nolead + (ok and 0 or 1)
					local nt = 0
					for _, m in ipairs(e.group) do
						nt = nt + math.min(der.runs[m].count or 0, 8)
					end
					local all = true
					for t = 1, nt do
						local o = (t - (nt + 1) / 2) * 0.5 * ls.s
						all = all and mid(e.to[1] + e.to[3] * o, e.to[2] + e.to[4] * o)
					end
					noticks = noticks + (all and 0 or 1)
					-- (as drawn: [FP_LEADER_LEGS] legs and bends)
					for j = i + 1, #es do
						local hit, o = false, es[j].leg
						for p = 2, #e.leg do
							for q = 2, #o do
								hit = hit or crosses(e.leg[p - 1], e.leg[p], o[q - 1], o[q])
							end
						end
						cross = cross + (hit and 1 or 0)
						if hit then
							log:info(string.format("fp elec lists %s crossing: %s / %s", kind,
									(e.m.text:gsub("\n", "|")), (es[j].m.text:gsub("\n", "|"))))
						end
					end
					local on = false
					for j = 2, #e.pts do
						local p, q = e.pts[j - 1], e.pts[j]
						local l = geom.len(q[1] - p[1], q[2] - p[2])
						on = on or l > 0 and overlap(es.box, {cx = (p[1] + q[1]) / 2, cz = (p[2] + q[2]) / 2,
							ux = (q[1] - p[1]) / l, uz = (q[2] - p[2]) / l, hw = l / 2, hh = 0})
					end
					own = own + (on and 1 or 0)
					local fs = ls.frames and ls.frames[e.id]
					local same = not fs
					for _, f in ipairs(fs or {}) do
						same = same or inside(es.box, f) and e.to[1] >= f[1] and e.to[1] <= f[3] and
								e.to[2] >= f[2] and e.to[2] <= f[4]
					end
					split = split + (same and 0 or 1)
					local text = e.m.text
					if text:find("\n") then
						wrapped = wrapped + 1
						local ok = true
						for l in text:gmatch("\n([^\n]*)") do
							ok = ok and l:sub(1, 2) == "  "
						end
						ind = ind + (ok and 1 or 0)
					end
					for l in (text .. "\n"):gmatch("([^\n]*)\n") do
						longest = math.max(longest, #l)
					end
					log:info(string.format("fp elec lists %s %s entry: %s", arg, kind,
							text:gsub("\n", "|")))
				end
			end
			log:info(string.format("fp elec lists %s %s: listings %d, entries %d, fallback %d, " ..
					"meets %d, no leader %d, no ticks %d, crossings %d, on own line %d, split %d, " ..
					"wrapped %d, indented %d, longest %d, overlapping run labels %d", arg, kind, #ls, n,
					ls.fallback or 0, meets, nolead, noticks, cross, own, split, wrapped, ind, longest,
					over))
			log:info(string.format("fp elec lists %s %s boxes: entries %d, fallback %d, " ..
					"off own symbol %d, overlapping box labels %d", arg, kind, nbox, ls.box_fallback or 0,
					offsym, boxover))
		end
	elseif cmd == "wraps" then
		-- [FP_RUN_LABEL_LISTS] listing entries' texts made of given values,
		-- "|" a new line: wrapped at two spaces, at spaces, the indent
		-- counted; a twin's empty part left out; a number with the cable off
		for i, c in ipairs({
			{1, {"1: MMJ 3x1.5S"}, true, {"0.6 m"}, true, false, {"PE N L1 L2 L3 S(A)"}},
			{1, {}, true, nil, true, false, {"PE N L1 L2 L3 2T(A) S(B) S(C) S(D) S(E)"}},
			{2, {"1: MMJ 3x1.5S", "2: MMJ 3x1.5S"}, true, nil, true, false, {"-", "PE N L1 S(AB)"}},
			{2, {}, false, {"0.6 m", "0.6 m"}, true, false, nil},
			{1, {"1"}, false, {"0.6 m"}, true, false, nil},
			{2, {"1", "2"}, false, {"0.6 m", "0.6 m"}, true, true, {"PE N L1", "PE N L2"}},
			{2, {"1", "2"}, false, nil, true, false, nil}}) do
			log:info(string.format("fp elec wrap %d: %s", i,
					entry_text(c[1], c[2], c[3], c[4], c[5], c[6], c[7]):gsub("\n", "|")))
		end
	elseif cmd == "sides" then
		-- Each run's labels: its label point and the curve's direction
		-- there, its blocks (middle, half sizes, text direction) and whether
		-- they meet another block or a symbol
		E.elec_overlay(function() end, function() end)
		local d, lines = doc(), {}
		for id, lt in pairs(label_text()) do
			local e, l, t, clear = d.ents[id], label_at()[id], {}, true
			for _, r in ipairs(lt.blocks) do
				t[#t + 1] = string.format("%.1f %.1f %.1f %.1f %.3f %.3f", r.cx, r.cz,
						r.hw, r.hh, r.ux, r.uz)
				for _, q in ipairs(placed_syms()) do
					clear = clear and not overlap(r, q)
				end
				for _, q in ipairs(placed_blocks()) do
					clear = clear and (q == r or not overlap(r, q))
				end
			end
			lines[#lines + 1] = string.format("fp elec sides %s: %s-%s: at %.1f %.1f %.4f %.4f; %s; %s",
					arg, el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b),
					l[1], l[2], l[3], l[4], clear and "clear" or "meets", table.concat(t, "; "))
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info(l)
		end
	elseif cmd == "twins" or cmd == "twinpick" then
		-- twins: each run drawn, by its boxes' names and circuit: its twins,
		-- the labels and ticks drawn for it (a twin's for the first only),
		-- a point of its line a quarter along it and its colour; twinpick
		-- "a b": a click at the labels' point of the runs between boxes a
		-- and b, as Select's (run_at), the run selected named
		E.elec_overlay(function() end, function() end)
		local d, der = doc(), E.elec_derived()
		local _, _, drawn, _, _, twins = plan_paths()
		local function name(id)
			local e = d.ents[id]
			return el.box_name(d.ents, e.ints.a) .. "-" .. el.box_name(d.ents, e.ints.b) ..
					" c" .. d.ents[e.ints.circuit].ints.number
		end
		if cmd == "twinpick" then
			local a, b = arg:match("^(.-) %- (.+)$")
			for id in pairs(drawn) do
				local e = d.ents[id]
				local n = {el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b)}
				if (n[1] == a and n[2] == b or n[1] == b and n[2] == a) and label_at()[id] then
					local r = run_at(label_at()[id][1], label_at()[id][2])
					if r then
						select("erun", r)
					end
					log:info("fp elec twinpick " .. arg .. ": " .. (r and name(r) or "none"))
					return true
				end
			end
			log:info("fp elec twinpick " .. arg .. ": no run")
			return true
		end
		local lines = {}
		-- ([FP_TICK_N_PE] side: of the marked ticks, how many have their
		-- mark's end on the label's side of the run's line (its first
		-- block's, a listing's leader's start), "L" a listing's)
		local function side(id, lt)
			local l = label_at()[id]
			local ref = lt.from or lt.blocks and lt.blocks[1] and {lt.blocks[1].cx, lt.blocks[1].cz}
			local k, m = 0, 0
			for _, e in ipairs(lt.ends or {}) do
				if e and ref and l then
					local function n(x, z)
						return (x - l[1]) * -l[4] + (z - l[2]) * l[3]
					end
					m = m + 1
					k = k + (n(e[1], e[2]) * n(ref[1], ref[2]) > 0 and 1 or 0)
				end
			end
			return k .. "/" .. m .. (lt.from and "L" or "")
		end
		for id, pts in pairs(drawn) do
			local tw, lt = twins[id], label_text()[id] or {}
			local p = pts[math.max(1, math.floor(#pts / 4))]
			local col = circuit_color(d.ents[d.ents[id].ints.circuit])
			local t = {}
			for _, m in ipairs(tw and tw.ids or {}) do
				t[#t + 1] = name(m)
			end
			lines[#lines + 1] = string.format("%s | twins %s | ticks %s | over '%s' | " ..
					"cond '%s' | own %d '%s' '%s' | at %.1f %.1f | rgb %d %d %d | marks %s | side %s", name(id),
					table.concat(t, ", "), tostring(lt.ticks), (lt.over or ""):gsub("\n", " / "),
					lt.cond or "", math.min(der.runs[id].count or 0, 8),
					el.items_short(der.runs[id].items, der), der.runs[id].cable, p[1], p[2],
					math.floor(col.r * 255 + 0.5), math.floor(col.g * 255 + 0.5),
					math.floor(col.b * 255 + 0.5), lt.marks or "", side(id, lt))
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info("fp elec twins " .. arg .. ": " .. l)
		end
	elseif cmd == "pick" then
		-- A box selected by name, as a click with Select does
		select("ebox", by_name(arg).id)
		log:info("fp elec pick " .. arg)
	elseif cmd == "existcase" then
		build_case(EXIST_BOXES, {{"SW3", 1, {"Lamp"}}}, EXIST_CIRCUITS, EXIST_RUNS, {},
				"existcase")
	elseif cmd == "existlink" then
		-- The control change: SW1 linked to O2, which takes letter A
		send({{op = "set", ent = {id = by_name("SW1").id,
				lists = {controls1 = {by_name("O2").id}}}}}, done("existlink"))
	elseif cmd == "pickrun" then
		-- A run selected by its boxes' names, "pickrun SW3 Lamp", "pickrun
		-- KJ|Kitchen 1"
		local a, b = arg:match("^(.-)|(.*)$")
		if not a then
			a, b = arg:match("^(%S+) (%S+)$")
		end
		for _, r in ipairs(doc().of_type("erun")) do
			if r.ints.a == by_name(a).id and r.ints.b == by_name(b).id then
				select("erun", r.id)
			end
		end
		log:info("fp elec pickrun " .. arg)
	elseif cmd == "selhandles" then
		-- [FP_TOUCH_RUN_HANDLES] The selection's white lines as last drawn
		-- (a touch handle's edge): how many, the lines in any other colour
		-- after the last of them (the orange over it), their box's middle
		-- (mm) and size (px); the display's density
		local t, n, after = E.elec_sel_lines or {}, 0, 0
		local b = {math.huge, math.huge, -math.huge, -math.huge}
		for i = 1, #t, 14 do
			if t[i + 3] == 1 and t[i + 4] == 1 and t[i + 5] == 1 then
				n, after = n + 1, 0
				for _, j in ipairs({i, i + 7}) do
					b[1], b[2] = math.min(b[1], t[j]), math.min(b[2], t[j + 2])
					b[3], b[4] = math.max(b[3], t[j]), math.max(b[4], t[j + 2])
				end
			else
				after = after + 1
			end
		end
		local px = W(mm_per_px())
		log:info(n == 0 and "fp elec selhandles " .. arg .. ": white 0" or
				string.format("fp elec selhandles %s: white %d, %d after, at %.0f %.0f mm, " ..
				"%.1f x %.1f px, density %.2f", arg, n, after, (b[1] + b[3]) / 2 / W(1),
				(b[2] + b[4]) / 2 / W(1), (b[3] - b[1]) / px, (b[4] - b[2]) / px,
				buildat.display_density()))
	elseif cmd == "exists" then
		-- What is marked there already, every run's label, the warnings; the
		-- View panel's existing parts drawn: boxes and runs, grey ones, the
		-- labels with a "+"
		E.elec_overlay(function() end, function() end)
		local d, der, lines = doc(), E.elec_derived(), {}
		for _, e in ipairs(d.of_type("erun")) do
			lines[#lines + 1] = string.format("run %s-%s: exist '%s' conduit %d | %s%s",
					el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b), e.strs.exist,
					e.ints.exist_conduit, el.items_short(der.runs[e.id].items, der),
					der.runs[e.id].exist and " | existing" or "")
		end
		for _, b in ipairs(d.of_type("ebox")) do
			lines[#lines + 1] = b.ints.exist == 1 and "box " .. b.strs.name .. ": existing" or nil
		end
		for _, wn in ipairs(der.warnings) do
			lines[#lines + 1] = "warning " .. wn.kind .. ": " .. wn.text
		end
		table.sort(lines)
		local plus = 0
		for c = 0, labels_node():GetNumChildren() - 1 do
			plus = plus + (labels_node():GetChild(c):GetComponent("Text3D").text:find(" %+") and 1 or 0)
		end
		local n = label_counts()
		lines[#lines + 1] = string.format("drawn %d: boxes %d grey %d, runs %d grey %d, labels with + %d",
				settings().el_exist, n.box or 0, n.exist_box or 0, n.run or 0, n.exist_run or 0, plus)
		for _, l in ipairs(lines) do
			log:info("fp elec exists " .. arg .. ": " .. l)
		end
	else
		return lights_command(cmd, arg) or sig_command(cmd, arg)
	end
	return true
end

-- (fp_elec boardcut: a function of its own, the handler at 60 upvalues)
function E.check_boardcut(arg)
	-- [FP_BOARD_RUN_MARK] ("boardcut fan": 7 more circuits' runs from
	-- the case's board, 10 in all, to crowd it)
	if arg == "fan" then
		local boxes, cs, runs = {}, {}, {}
		for i, p in ipairs({{2500, 800}, {4000, 800}, {5500, 800}, {2500, 3300}, {4500, 3300},
				{8500, 2800}, {1500, 6300}}) do
			boxes[i], cs[i] = {"Fan " .. i, R.ceiling, p[1], p[2]}, {4 + i, "Fan " .. i, {}}
			runs[i] = {4 + i, "Main board", "Fan " .. i, 2}
		end
		-- (and a run across Fan 1's mark)
		boxes[8], boxes[9] = {"Pass A", R.ceiling, 2150, 400}, {"Pass B", R.ceiling, 2450, 1000}
		cs[8], runs[8] = {12, "Pass", {}}, {12, "Pass A", "Pass B", 2}
		-- (Mk, an outlet by the board on its wall: its mark going right
		-- over its first label spot; a run beside it, Side A-Side B, its
		-- label's spot the one Mk's would go to next)
		boxes[10], boxes[11], boxes[12] = {"Mk", R.outlet, 150, 0, 150, 1000, 300},
			{"Side A", R.ceiling, 30, 200}, {"Side B", R.ceiling, 300, 200}
		cs[9], cs[10] = {13, "Mk", {}}, {14, "Side", {}}
		runs[9], runs[10] = {13, "Main board", "Mk", 2}, {14, "Side A", "Side B", 2}
		return build_case(boxes, {}, cs, runs, {}, "boardfan")
	end
	-- Each run cut or whole: its lines and texts (a PDF's collect, the
	-- screen's pieces) within 3 units of the board (near) and further
	-- than its mark and a pixel from its far end (far), its "stub" fills
	-- (heads), segments (circle and leg) and texts, the label's text; what
	-- a click at its leg's, arrowhead's, circle's and label's middles
	-- takes (whole: its middle's)
	E.elec_overlay(function() end, function() end)
	local d, out = doc(), {}
	local _, _, drawn, _, _, _, cuts = plan_paths()
	-- (the screen's line vertices as drawn: a selected cut run whole)
	log:info("fp elec boardcut " .. arg .. " lines " .. lines_n())
	local L = E.elec_collect(settings(), mm_per_px())
	local _, _, _, _, _, _, cuts2 = plan_paths()
	local s = sym_unit()
	for id, pts in pairs(drawn) do
		local e = d.ents[id]
		local bd = d.ents[e.ints.a].ints.role == R.board and e.ints.a or e.ints.b
		local bx, bz
		for _, b in ipairs(L.boxes) do
			bx, bz = b.id == bd and b.x or bx, b.id == bd and b.z or bz
		end
		local cp = cuts2[id]
		local fe = cp and cp[4][#cp[4]] or pts[#pts]
		local c = math.max(1.2 * s, 1.5 * settings().el_text)
		local reach = 3.875 * c + 2.7 * s + 2 * mm_per_px()
		local near, far, heads, segs, texts, label = 0, 0, 0, 0, 0, "-"
		local function at(x, z)
			near = near + (geom.len(x - bx, z - bz) < 3 * s and 1 or 0)
			far = far + (cp and geom.len(x - fe[1], z - fe[2]) > reach and 1 or 0)
		end
		for _, l in ipairs(L.lines) do
			-- (a fill's corners its extent's: its points)
			for _, q in ipairs(l[6] == id and (type(l[9]) == "table" and l[9] or
					{{l[1], l[2]}, {l[3], l[4]}}) or {}) do
				at(q[1], q[2])
			end
			if l[6] == id then
				heads = heads + (l[10] == "stub" and type(l[9]) == "table" and 1 or 0)
				segs = segs + (l[10] == "stub" and not l[9] and 1 or 0)
			end
		end
		for _, t in ipairs(L.texts) do
			if t[9] == id then
				at(t[1], t[2])
				texts = texts + (t[11] == "stub" and 1 or 0)
				label = t[11] == "stub" and t[3]:find(" ") and t[3] or label
			end
		end
		local function pick(x, z)
			return run_at(x, z) == id and 1 or 0
		end
		local p
		if cuts[id] then
			local m, g = E.board_mark_at(cuts[id], s, settings().el_text), cuts[id][4]
			local h = g[math.floor(#g / 2) + 1]
			p = pick((g[1][1] + h[1]) / 2, (g[1][2] + h[2]) / 2) ..
					pick((m.base[1] + m.tip[1]) / 2, (m.base[2] + m.tip[2]) / 2) .. pick(m.cx, m.cz) ..
					pick((m.base[1] + m.tip[1]) / 2 + m.nx, (m.base[2] + m.tip[2]) / 2 + m.nz)
		else
			local m, n = pts[math.floor((#pts + 1) / 2)], pts[math.floor(#pts / 2) + 1]
			p = pick((m[1] + n[1]) / 2, (m[2] + n[2]) / 2)
		end
		out[#out + 1] = string.format("fp elec boardcut %s: %s-%s: %s near %d far %d heads %d " ..
				"segs %d texts %d pick %s label %s", arg, el.box_name(d.ents, e.ints.a),
				el.box_name(d.ents, e.ints.b), cuts[id] and "cut" or "whole", near, far, heads, segs,
				texts, p, label)
	end
	table.sort(out)
	-- (the circle across and "25"'s width at the text's size, as a PDF
	-- measures it)
	local id = next(cuts)
	local _, _, P = buildat.run_script_file("main/pdf.lua")
	out[#out + 1] = id and string.format("fp elec boardcut %s circle %.1f number %.1f", arg,
			2 * E.board_mark_at(cuts[id], s, settings().el_text).r, P.width("25") * settings().el_text)
	-- (each non-board run's label texts' farthest from its curve, in
	-- units)
	for id, pts in pairs(drawn) do
		local e, far = d.ents[id], 0
		for _, t in ipairs(cuts2[id] and {} or L.texts) do
			if t[9] == id then
				local best = math.huge
				for k = 2, #pts do
					local _, _, _, dd = geom.nearest_on_segment(t[1], t[2], pts[k - 1][1], pts[k - 1][2],
							pts[k][1], pts[k][2])
					best = math.min(best, dd)
				end
				far = math.max(far, best / s)
			end
		end
		out[#out + 1] = not cuts2[id] and string.format("fp elec boardcut %s label off %s-%s %.1f fell %s",
				arg, el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b), far,
				tostring((label_text()[id] or {}).fell)) or nil
	end
	-- (Side A-Side B's label texts' places)
	for id in pairs(drawn) do
		local e, t = d.ents[id], {}
		if el.box_name(d.ents, e.ints.a) .. el.box_name(d.ents, e.ints.b) == "Side ASide B" then
			for _, q in ipairs(L.texts) do
				t[#t + 1] = q[9] == id and string.format("%.0f %.0f", q[1], q[2]) or nil
			end
			out[#out + 1] = string.format("fp elec boardcut %s side label at %s", arg, table.concat(t, ", "))
		end
	end
	-- (the boxes' labels, a block owned by a box, on a mark's circle)
	local hit = 0
	for _, q in ipairs(placed_blocks()) do
		for cid, cp in pairs(cuts2) do
			local m = E.board_mark_at(cp, s, settings().el_text)
			hit = hit + (type(q.own) == "number" and not drawn[q.own] and overlap(q, {cx = m.cx,
				cz = m.cz, ux = 1, uz = 0, hw = m.r, hh = m.r}) and 1 or 0)
		end
	end
	out[#out + 1] = string.format("fp elec boardcut %s box labels on circles %d", arg, hit)
	for _, l in ipairs(out) do
		log:info(l)
	end
end

-- [FP_CIRCUIT_LABELS] ("circlab size": the case's Desk 1-Desk 2 a size
-- over its circuit's) Circuit 3's runs' labels as drawn: the over and
-- conductor lines, a cut run's its mark's text
function E.check_circlab(arg)
	if arg == "size" then
		for _, r in ipairs(doc().of_type("erun")) do
			if r.ints.a == by_name("Desk 1").id and r.ints.b == by_name("Desk 2").id then
				return send({{op = "set", ent = {id = r.id, ints = {section = 3}}}}, done("circlab"))
			end
		end
	end
	E.elec_overlay(function() end, function() end)
	local d, out, lts = doc(), {}, label_text()
	local L = E.elec_collect(settings(), mm_per_px())
	for _, e in ipairs(d.of_type("erun")) do
		if d.ents[e.ints.circuit].ints.number == 3 then
			local lt, mark = lts[e.id] or {}, "-"
			for _, t in ipairs(L.texts) do
				mark = t[9] == e.id and t[11] == "stub" and t[3]:find(" ") and t[3] or mark
			end
			out[#out + 1] = string.format("fp elec circlab %s: %s-%s: over '%s' cond '%s' mark '%s'", arg,
					el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b),
					(lt.over or "-"):gsub("\n", "|"), lt.cond or "-", mark)
		end
	end
	table.sort(out)
	for _, l in ipairs(out) do
		log:info(l)
	end
end

-- [FP_MULTI_BOARD] (electrical_check) "mboard make": an Annex building
-- (its own layout and group) with peer board 1 (as the main building's)
-- and board 2 fed by the main board's circuit 1, a circuit and a run on
-- each and a spare on 1; "mboard renumber": Annex board 1 made 7; "mboard
-- move": the spare to Annex board 2 and that board's circuit to board 1
-- (refused: its run goes to board 2); "mboard show": the Annex floor in
-- view; "mboard labels <tag>": every circuit's text, each board's name
-- and supply, the warnings and listing notes naming circuits
function E.check_mboard(arg)
	local d = doc()
	if arg == "make" then
		local p = {}
		for _, n in ipairs({"l", "a", "b", "ca", "cb", "cs", "l1", "l2"}) do
			p[n] = d.placeholder()
		end
		local function box(id, name, role, x, more)
			local ints = {layout = p.l, role = role, x = x, z = 1000}
			for k, v in pairs(more or {}) do
				ints[k] = k ~= "supply" and k ~= "notes" and v or nil
			end
			return {op = "create", ent = {id = id, type = "ebox", ints = ints,
					strs = {name = name, notes = more and more.notes}, lists = {supply = role == R.board and
					more.supply or nil}}}
		end
		local function circuit(id, board, number, name)
			return {op = "create", ent = {id = id, type = "circuit", strs = {name = name},
					ints = {board = board, number = number}}}
		end
		local function run(c, a, b)
			return {op = "create", ent = {id = d.placeholder(), type = "erun",
					ints = {circuit = c, a = a, b = b, route = 2}, lists = {pts = {}}}}
		end
		return send({{op = "create", ent = {id = p.l, type = "layout",
				ints = {x = 30000}, strs = {name = "Annex floor", group = "Annex"}}},
			box(p.a, "Annex A", R.board, 1000, {number = 1,
				notes = "Feeder MMJ 5x10S from the meter\nIn the hall closet"}),
			box(p.b, "Annex B", R.board, 3000, {number = 2, supply = {circuit_no(1).id}}),
			box(p.l1, "AL1", R.ceiling, 1500), box(p.l2, "AL2", R.ceiling, 3500),
			circuit(p.ca, p.a, 1, "Annex lights"), circuit(p.cb, p.b, 1, "Annex B lights"),
			circuit(p.cs, p.a, 2, "Spare"),
			run(p.ca, p.a, p.l1), run(p.cb, p.b, p.l2)}, done("mboard made"))
	elseif arg == "refuse" then
		-- The server's refusals: a board fed by its own circuit, a cycle of
		-- two, a circuit moved onto the board it feeds, a number taken in
		-- the building, notes past 2000 bytes
		local a, b, cs = by_name("Annex A").id, by_name("Annex B").id, {}
		for _, c in ipairs(circuits()) do
			cs[c.strs.name] = c.id
		end
		local function try(what, ops)
			send(ops, done("mboard refuse " .. what))
		end
		local function sup(id, c)
			return {op = "set", ent = {id = id, lists = {supply = {c}}}}
		end
		try("self", {sup(b, cs["Annex B lights"])})
		try("cycle", {sup(a, cs["Annex B lights"]), sup(b, cs["Annex lights"])})
		try("move", {sup(b, cs.Spare), {op = "set", ent = {id = cs.Spare, ints = {board = b}}}})
		try("number", {{op = "set", ent = {id = b, ints = {number = 1}}}})
		return try("notes", {{op = "set", ent = {id = a, strs = {notes = ("x"):rep(2001)}}}})
	elseif arg == "filter" then
		-- A circuit made, the filter on it, the circuit deleted
		local ph = d.placeholder()
		return send({{op = "create", ent = {id = ph, type = "circuit", strs = {name = "Temp"},
				ints = {board = by_name("Annex A").id, number = 9}}}}, function()
			local id = E.real_id(ph)
			send({{op = "set", ent = {id = d.settings().id, ints = {el_circuit = id + 1000}}}},
					function()
				send({{op = "delete", ent = {id = id}}}, done("mboard filter"))
			end)
		end)
	elseif arg:match("^filterlog ") then
		return log:info("fp elec mboard " .. arg .. ": stored " ..
				(settings().el_circuit > 999 and "an id" or settings().el_circuit) ..
				", in effect " .. E.el_filter())
	elseif arg == "clash" then
		-- Annex C, board 1 of another building's layout, that layout then
		-- made the Annex's (unchecked: the import's renumbering's case)
		local l, bc = d.placeholder(), d.placeholder()
		return send({{op = "create", ent = {id = l, type = "layout", ints = {x = 60000},
				strs = {name = "West floor", group = "West"}}},
			{op = "create", ent = {id = bc, type = "ebox", ints = {layout = l, role = R.board,
				x = 1000, z = 1000, number = 1}, strs = {name = "Annex C"}}},
			-- (and Annex D, 999: the renumbering not past it)
			{op = "create", ent = {id = d.placeholder(), type = "ebox", ints = {layout = l,
				role = R.board, x = 3000, z = 1000, number = 999}, strs = {name = "Annex D"}}}}, function()
			send({{op = "set", ent = {id = E.real_id(l), strs = {group = "Annex"}}}},
					done("mboard clash"))
		end)
	elseif arg == "show" then
		-- (shots: the Annex floor, its boxes in view)
		E.place.switch(by_name("Annex A").ints.layout)
		S.cx, S.cz, S.span, S.dirty = 2250, 1000, 5000, true
		return refresh_panels()
	elseif arg == "renumber" then
		return send({{op = "set", ent = {id = by_name("Annex A").id, ints = {number = 7}}}},
				done("mboard renumber"))
	elseif arg == "move" then
		local ops = {}
		for _, c in ipairs(circuits()) do
			if c.strs.name == "Spare" then
				ops[#ops + 1] = {op = "set", ent = {id = c.id, ints = {board = by_name("Annex B").id}}}
			end
		end
		send(ops, done("mboard move spare"))
		for _, c in ipairs(circuits()) do
			if c.strs.name == "Annex B lights" then
				send({{op = "set", ent = {id = c.id, ints = {board = by_name("Annex A").id}}}},
						done("mboard move lit"))
			end
		end
		return
	end
	local tag = arg:match("^labels (%S+)$")
	local der, out = E.elec_derived(), {}
	for _, c in ipairs(circuits()) do
		out[#out + 1] = "circuit " .. E.circuit_text(c)
	end
	for _, b in ipairs(d.of_type("ebox")) do
		if b.ints.role == R.board then
			local s = d.ents[b.lists.supply[1] or 0]
			out[#out + 1] = "board " .. el.box_name(d.ents, b.id) .. ": " ..
					(s and "fed by " .. el.circuit_ref(d.ents, s) or "peer") ..
					(b.strs.notes ~= "" and ", notes " .. b.strs.notes:gsub("\n", "|") or "")
		end
	end
	for _, w in ipairs(der.warnings) do
		if w.text:find("ircuit") then
			out[#out + 1] = "warn " .. w.text
		end
	end
	for _, r in ipairs(el.listing(d.ents, geom, der)) do
		if r.kind == "Board" or r.item:find("Ceiling box") then
			out[#out + 1] = "list " .. r.item .. ": " .. r.notes
		end
	end
	for _, l in ipairs(out) do
		log:info("fp elec mboard " .. tag .. ": " .. l)
	end
	log:info("fp elec mboard " .. tag .. ": end")
end

-- [FP_MULTI_BOARD] (electrical_perf_check) "perfannex": a second building,
-- layout Annex of group Two, made the current floor; "perfedit": circuit
-- C1's fuse in the first building stepped; "perftime <tag>": the derive
-- after that edit and the view's lines of the first building's floor,
-- each the best of 3, in ms
function E.check_perf(arg)
	local d = doc()
	if arg == "annex" then
		local p = d.placeholder()
		return send({{op = "create", ent = {id = p, type = "layout", ints = {x = 80000},
				strs = {name = "Annex", group = "Two"}}}}, function(err)
			done("perfannex")(err)
			E.check_first_layout = E.check_first_layout or S.layout
			E.place.switch(E.real_id(p))
		end)
	elseif arg == "edit" then
		for _, c in ipairs(circuits()) do
			local b = d.ents[c.ints.board]
			if c.strs.name == "C1" and d.ents[b.ints.layout].strs.group ~= "Two" then
				return send({{op = "set", ent = {id = c.id, ints = {fuse = c.ints.fuse == 10 and
						16 or 10}}}}, done("perfedit"))
			end
		end
	end
	if E.check_first_layout and S.layout ~= E.check_first_layout then
		E.place.switch(E.check_first_layout)
	end
	local function best(f)
		local t = math.huge
		for _ = 1, 3 do
			local t0 = buildat.get_time_us()
			f()
			t = math.min(t, (buildat.get_time_us() - t0) / 1000)
		end
		return t
	end
	local td = best(function() el.derive(d.ents, geom) end)
	local tl = best(function() L.build_lines(0) end)
	log:info(string.format("fp elec perftime %s: derive %.1f ms, lines %.1f ms, %d runs",
			arg:match("%S+$"), td, tl, #d.of_type("erun")))
end

-- (electrical_runs3d_check, "event fp_runs3d case <name>", on rooms the
-- check's walls make) [FP_ELEC_RUNS_3D_GAPS] "gaps": in a room x
-- 32000..36000, z 0..3000 outlets at 300 on its west and east walls 300
-- from its north wall, which hangs from the ceiling its full height
-- (height 0); in a room x 38000..42000 outlets either side of a 600 mm gap
-- in its north wall (39700..40300); a wall cavity run between each pair
function E.check_r3case(arg)
	if arg == "gaps" then
		build_case({{"GA", R.outlet, 32000, 2700, 33000, 2700, 300},
				{"GB", R.outlet, 36000, 2700, 35000, 2700, 300},
				{"GC", R.outlet, 39400, 3000, 39400, 2000, 300},
				{"GD", R.outlet, 40600, 3000, 40600, 2000, 300}}, {},
				{{101, "Gaps 101", {}}, {102, "Gaps 102", {}}},
				{{101, "GA", "GB", 0}, {102, "GC", "GD", 0}}, {}, "r3gaps")
		send({{op = "set", ent = {id = wall_near(34000, 3000), ints = {hang = 1, height = 0}}}},
				done("r3gapswall"))
	elseif arg == "depth" then
		-- [FP_ELEC_RUNS_3D_DEPTH] in a room x 44000..52000, z 0..3000 its south
		-- wall's west half (to 48000) of a 90 mm type (12 mm boards, a 66 mm
		-- core of 40 x 66 studs: double framing), its east half of a 46 mm one
		-- (a 22 mm core of 22 x 100 studs); on each a run between outlets at
		-- 300 and a junction box at 1100 between them with a run down into the
		-- floor's cavity (to an outlet on the north wall) and one up into the
		-- ceiling's (20 mm conduits)
		local d, cs, bs, rs = doc(), {}, {}, {}
		local function run(n, a, b, route)
			cs[#cs + 1] = {n, "Depth " .. n, {}}
			rs[#rs + 1] = {n, a, b, route, {conduit = 1, conduit_d = 20}}
		end
		for k, p in ipairs({{"D", 44000}, {"E", 48000}}) do
			local x, n = p[2], 100 + 3 * k
			bs[#bs + 1] = {p[1] .. "1", R.outlet, x + 500, 0, x + 500, 1000, 300}
			bs[#bs + 1] = {p[1] .. "2", R.outlet, x + 3500, 0, x + 3500, 1000, 300}
			bs[#bs + 1] = {p[1] .. "M", R.junction, x + 2000, 0, x + 2000, 1000, 1100}
			bs[#bs + 1] = {p[1] .. "F", R.outlet, x + 300, 3000, x + 300, 2000, 300}
			bs[#bs + 1] = {p[1] .. "C", R.ceiling, x + 2000, 1500}
			run(n, p[1] .. "1", p[1] .. "2", 0)
			run(n + 1, p[1] .. "M", p[1] .. "F", 1)
			run(n + 2, p[1] .. "M", p[1] .. "C", 2)
		end
		local ops = {{op = "set", ent = {id = S.layout, ints = {cavity_floor = 1}}}}
		for k, t in ipairs({{66, 40, 66, 46000}, {22, 22, 100, 50000}}) do
			local pt = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = pt, type = "definition", ints = {kind = 10,
					core = 0, core_w = t[1], cc = 600, stud_w = t[2], stud_h = t[3]},
					strs = {name = "Thin " .. k}, lists = {layers = {0, 3, 12000, 0, 0, 0,
					1, 3, 12000, 0, 0, 0}}}}
			ops[#ops + 1] = {op = "set", ent = {id = wall_near(t[4], 0), ints = {structure = pt}}}
		end
		send(ops, done("r3depthtypes"))
		build_case(bs, {}, cs, rs, {}, "r3depth")
	elseif arg == "ends" then
		-- [FP_ELEC_RUNS_3D_ENDS] (after depth) on that room's north wall three
		-- outlets at 300 1 m apart, the middle one's run up into the
		-- ceiling, a run between the outer two (20 mm conduits)
		local bs = {{"N1", R.outlet, 45000, 3000, 45000, 2000, 300},
			{"N2", R.outlet, 46000, 3000, 46000, 2000, 300},
			{"N3", R.outlet, 47000, 3000, 47000, 2000, 300}, {"NC", R.ceiling, 46000, 2200}}
		local f = {conduit = 1, conduit_d = 20}
		build_case(bs, {}, {{109, "Ends 109", {}}, {110, "Ends 110", {}}},
				{{109, "N1", "N3", 0, f}, {110, "N2", "NC", 2, f}}, {}, "r3ends")
	elseif arg == "legs" then
		-- [FP_ELEC_RUNS_3D_LEGS_CROSS] (after depth) that room's east wall of
		-- the 46 mm type (one depth slot), on it three outlets at 250 1 m
		-- apart, the middle one's two runs down into the floor's cavity (to
		-- outlets on the north wall), a run between the outer two
		for _, t in ipairs(doc().of_type("definition")) do
			if t.strs.name == "Thin 2" then
				send({{op = "set", ent = {id = wall_near(52000, 1500), ints = {structure = t.id}}}},
						done("r3legstype"))
			end
		end
		local bs = {{"L1", R.outlet, 52000, 500, 51000, 500, 250},
			{"LM", R.outlet, 52000, 1500, 51000, 1500, 250},
			{"L2", R.outlet, 52000, 2500, 51000, 2500, 250},
			{"LF1", R.outlet, 51000, 3000, 51000, 2000, 300},
			{"LF2", R.outlet, 51400, 3000, 51400, 2000, 300}}
		local f = {conduit = 1, conduit_d = 20}
		build_case(bs, {}, {{111, "Legs 111", {}}, {112, "Legs 112", {}}, {113, "Legs 113", {}}},
				{{111, "L1", "L2", 0, f}, {112, "LM", "LF1", 1, f}, {113, "LM", "LF2", 1, f}}, {},
				"r3legs")
	elseif arg == "fix" then
		-- (the review's, in a room x 54000..60000, z 0..4000) an outlet at
		-- 300 to a switch at 1100 round the south-east corner (K1-K2) and on
		-- the west wall (K3-K4); a flush cabinet (the board's size) at 1500
		-- by the north-west corner to an outlet at 300 on the west wall
		-- (KB-KL); an outlet on the north wall with ten runs down into the
		-- floor's cavity to outlets on the south wall (H0-H1..H10); 20 mm
		-- conduits, KB-KL's 32 mm (its zone round the cabinet past the corner)
		local f = {conduit = 1, conduit_d = 20}
		local bs = {{"K1", R.outlet, 59600, 0, 59600, 1000, 300},
			{"K2", R.switch, 60000, 1000, 59000, 1000, 1100},
			{"K3", R.outlet, 54000, 1000, 55000, 1000, 300},
			{"K4", R.switch, 54000, 2200, 55000, 2200, 1100},
			{"KB", R.cabinet, 54255, 4000, 54255, 3000, 1500, {surface = 0}},
			{"KL", R.outlet, 54000, 3300, 55000, 3300, 300},
			{"H0", R.outlet, 57500, 4000, 57500, 3000, 300}}
		local cs = {{114, "Fix 114", {}}, {115, "Fix 115", {}}, {116, "Fix 116", {}}, {117, "Fix 117", {}}}
		local rs = {{114, "K1", "K2", 0, f}, {115, "K3", "K4", 0, f},
			{116, "KB", "KL", 0, {conduit = 1, conduit_d = 32}}}
		for i = 1, 10 do
			bs[#bs + 1] = {"H" .. i, R.outlet, 55000 + 300 * i, 0, 55000 + 300 * i, 1000, 300}
			rs[#rs + 1] = {117, "H0", "H" .. i, 1, f}
		end
		build_case(bs, {}, cs, rs, {}, "r3fix")
	elseif arg == "steps" then
		-- [FP_ELEC_RUNS_3D_STEPS] (16 mm conduits) in a room x 62000..66000,
		-- z 0..3000 a window in each of its south and north walls (x
		-- 63000..64200, 730 to 2150 up); south: an outlet at 250 at x 62600
		-- to a box at 900 over one at 800, both 110 mm past the window
		-- (SA-S15); north: a switch at 800 110 mm past it over an outlet at
		-- 250, its run to a ceiling box past the window by a handle in the
		-- window's span (T3-TC). In a room x 68000..71600 of framed walls
		-- (95 mm studs), a door in its south wall (x 70595..71405, 2100
		-- high), a box at 1050 85 mm past it by the room's corner, runs to
		-- it from three ceiling boxes, from outlets at 300 on the east wall
		-- and from four switches at 1050 west of the door (over it: more
		-- legs than fit by the corner) (T1). Between rooms x
		-- 74000..76000 and 76000..78000 a framed wall with a door (z
		-- 495..1305); on its west face an outlet at 2150 by the corner, a box
		-- at 2080 past the door and an outlet at 450 farther on, runs
		-- K100-T101 (over the door) and T101-T100; on its east face a box at
		-- 2080 back to back with T101, a run between them (M101-T101)
		local f, cs, rs = {conduit = 1, conduit_d = 16}, {}, {}
		local function run(a, b, pts)
			cs[#cs + 1] = {117 + #cs + 1, "Steps " .. #cs + 1, {}}
			rs[#rs + 1] = {117 + #cs, a, b, 0, f, nil, pts}
		end
		run("SA", "S15")
		run("T3", "TC", {63500, 2800})
		run("TD", "T1")
		run("TD2", "T1")
		run("TD3", "T1")
		run("TO1", "T1")
		run("TO2", "T1")
		for k = 1, 4 do
			run("TW" .. k, "T1")
		end
		run("K100", "T101")
		run("T101", "T100")
		run("M101", "T101")
		build_case({{"SA", R.outlet, 62600, 0, 62600, 1000, 250},
				{"S14", R.outlet, 64310, 0, 64310, 1000, 800},
				{"S15", R.switch, 64310, 0, 64310, 1000, 900},
				{"T3", R.switch, 64310, 3000, 64310, 2000, 800},
				{"T14", R.outlet, 64310, 3000, 64310, 2000, 250},
				{"TC", R.ceiling, 62500, 2500},
				{"T1", R.switch, 71490, 0, 71490, 1000, 1050},
				{"TD", R.ceiling, 71300, 1500},
				{"TD2", R.ceiling, 71000, 1500},
				{"TD3", R.ceiling, 70700, 1500},
				{"TO1", R.outlet, 71600, 800, 70600, 800, 300},
				{"TO2", R.outlet, 71600, 1600, 70600, 1600, 300},
				{"TW1", R.switch, 68800, 0, 68800, 1000, 1050},
				{"TW2", R.switch, 69000, 0, 69000, 1000, 1050},
				{"TW3", R.switch, 69200, 0, 69200, 1000, 1050},
				{"TW4", R.switch, 69400, 0, 69400, 1000, 1050},
				{"K100", R.outlet, 76000, 200, 75000, 200, 2150},
				{"T101", R.switch, 76000, 1500, 75000, 1500, 2080},
				{"T100", R.outlet, 76000, 2500, 75000, 2500, 450},
				{"M101", R.switch, 76000, 1500, 77000, 1500, 2080}}, {}, cs, rs, {}, "r3steps")
		local d = doc()
		local pt = d.placeholder()
		local ops = {{op = "create", ent = {id = pt, type = "definition", ints = {kind = 10,
				core = 0, core_w = 95, cc = 600, stud_w = 95, stud_h = 45}, strs = {name = "Steps"},
				lists = {layers = {0, 3, 13000, 0, 0, 0, 1, 3, 13000, 0, 0, 0}}}}}
		for _, x in ipairs({{70000, 0}, {71600, 1500}, {76000, 1500}}) do
			ops[#ops + 1] = {op = "set", ent = {id = wall_near(x[1], x[2]), ints = {structure = pt}}}
		end
		for _, w in ipairs({{64000, 0, 1600, 1200, 1420, 730, E.KIND.window},
				{64000, 3000, 1600, 1200, 1420, 730, E.KIND.window},
				{70000, 0, 3000, 810, 2100, 0, E.KIND.door},
				{76000, 1500, 900, 810, 2100, 0, E.KIND.door}}) do
			local pd = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = pd, type = "definition", ints = {
					kind = w[7], w = w[4], h = w[5]}}}
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "instance",
					ints = {def = pd, host = wall_near(w[1], w[2]), along = w[3], sill = w[6]}}}
		end
		send(ops, done("r3stepswin"))
	end
end

magic.SubscribeToEvent("command_seq:fp_elec", function(_, ev)
	local cmd, arg = ev:GetString("Param"):match("^(%S+) ?(.*)$")
	if cmd == "case" then
		build_case(CASE_BOXES, CASE_CONTROLS, CASE_CIRCUITS, CASE_RUNS)
	elseif cmd == "stackclose" then
		-- [FP_RUN_END_AT_SYMBOL] (electrical_stack_check, on the case's
		-- south wall, z 0's north face) a stack of two outlets, one 150 mm
		-- from it; [FP_RUN_TO_JUNCTION] a wall junction box's run from a
		-- ceiling box (here: the upvalues at their limit)
		build_case({{"Stk lo", R.outlet, 5000, 0, 5000, 1000, 300},
				{"Stk hi", R.outlet, 5000, 0, 5000, 1000, 1350},
				{"Stk near", R.outlet, 5150, 0, 5150, 1000, 300},
				{"Stk jb", R.junction, 7000, 0, 7000, 1000, 2000}}, {}, {},
				{{1, "Stk lo", "Stk near", 2}, {1, "Stk hi", "Stk near", 2},
				{1, "Living B", "Stk jb", 2}}, {}, "stackclose")
	elseif cmd == "routecase" then
		-- [FP_ELEC_RUNS_3D_ROUTE] (electrical_runs3d_check, on the case)
		-- in the living room outlets on its south wall at x 3000 and 4500
		-- and on its east wall at z 1000, three wall cavity runs between
		-- them: round the corner, one by a handle 500 mm off the south
		-- wall, two and three of them along the same walls; in the study
		-- a window in its west wall at z 6300 (400 wide, 900 to 1900 up)
		-- between two switches at 1100, a run between them; in the
		-- kitchen a window in its north wall at x 7500 (600 wide, its top
		-- 30 under the ceiling) between two junction boxes 300 under the
		-- ceiling, a run between them; six runs between two outlets 400
		-- apart at 60 up on its west wall. An outlet on the living room's
		-- south wall to one on the kitchen's east wall (a surface run, a
		-- surface box: that wall has no cavity); an
		-- outlet under a window in the living room's west wall (z 3000, 800
		-- to 1800 up) to a switch at 1100 there; in the study a run between
		-- two boxes on its north wall by a handle in the middle of the room
		-- (a circuit each: no loops)
		local top, cs = settings().ceiling, {}
		for n = 11, 24 do
			cs[#cs + 1] = {n, "Route " .. n, {}}
		end
		build_case({{"RC A", R.outlet, 4500, 0, 4500, 1000, 300},
				{"RC B", R.outlet, 6000, 1000, 5000, 1000, 300},
				{"RC C", R.outlet, 3000, 0, 3000, 1000, 300},
				{"RW A", R.switch, 0, 5800, 1000, 5800, 1100},
				{"RW B", R.switch, 0, 6800, 1000, 6800, 1100},
				{"RH A", R.junction, 6500, 4000, 6500, 3000, top - 300},
				{"RH B", R.junction, 8500, 4000, 8500, 3000, top - 300},
				{"RS A", R.outlet, 6000, 1500, 7000, 1500, 60},
				{"RS B", R.outlet, 6000, 1900, 7000, 1900, 60},
				{"RX A", R.outlet, 5500, 0, 5500, 1000, 450},
				{"RX B", R.outlet, 9000, 3000, 8000, 3000, 450, {surface = 1}},
				{"RU A", R.outlet, 0, 3000, 1000, 3000, 300},
				{"RU B", R.switch, 0, 1000, 1000, 1000, 1100},
				{"RM A", R.outlet, 1000, 7000, 1000, 6000, 600},
				{"RM B", R.outlet, 3000, 7000, 3000, 6000, 600}}, {}, cs,
				{{11, "RC A", "RC B", 0}, {12, "RC C", "RC A", 0, nil, nil, {3750, 550}},
				{13, "RC C", "RC B", 0}, {14, "RW A", "RW B", 0}, {15, "RH A", "RH B", 0},
				{16, "RS A", "RS B", 0}, {17, "RS A", "RS B", 0}, {18, "RS A", "RS B", 0},
				{19, "RS A", "RS B", 0}, {20, "RS A", "RS B", 0}, {21, "RS A", "RS B", 0},
				{22, "RX A", "RX B", 3}, {23, "RU A", "RU B", 0},
				{24, "RM A", "RM B", 0, nil, nil, {2000, 4600}}},
				{}, "routecase")
		local d = doc()
		local ops = {}
		for _, w in ipairs({{0, 6300, 6300, 400, 1000, 900}, {7500, 4000, 7500, 600, 1000, top - 1030},
				{0, 3000, 3000, 600, 1000, 800}}) do
			local pd = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = pd, type = "definition", ints = {
					kind = E.KIND.window, w = w[4], h = w[5]}}}
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "instance",
					ints = {def = pd, host = wall_near(w[1], w[2]), along = w[3],
					sill = w[6]}}}
		end
		send(ops, done("routewin"))
	elseif cmd == "spacecase" then
		-- [FP_ELEC_RUNS_3D_SPACE] (electrical_runs3d_check, in a 6 x 5 m
		-- room x 12000..18000, z 0..5000 the check's walls make) on its
		-- south wall six runs in conduits of 16, 16, 20, 20, 25 and 25 mm (a
		-- handle each: six conduits) between two junction boxes 40 under
		-- the ceiling, and six cable runs between two switches at 1100 past
		-- a door 100 under the ceiling (910 wide: "spacedoor <mm>" sets its
		-- top that far under the ceiling); on its east wall a run between two outlets at 300 past
		-- three outlets at 300 and a switch at 1100 with none; on its west
		-- wall a run between two switches at 1100 past two windows side by
		-- side; a run on its north wall, and after it one round two corners
		-- (the west, north and east walls; a circuit each); a framed
		-- interior wall's runs on both its faces (spacewin types it)
		local top, cs, bs, rs, c = settings().ceiling, {}, {}, {}, 30
		local function box(n, role, x, z, ix, iz, h)
			bs[#bs + 1] = {n, role, x, z, ix, iz, h}
		end
		local function run(a, b, f, pts)
			c = c + 1
			cs[#cs + 1] = {c, "Space " .. c, {}}
			rs[#rs + 1] = {c, a, b, 0, f, nil, pts}
		end
		box("SP NA", R.junction, 12500, 0, 12500, 1000, top - 40)
		box("SP NB", R.junction, 13300, 0, 13300, 1000, top - 40)
		for k, dd in ipairs({16, 16, 20, 20, 25, 25}) do
			run("SP NA", "SP NB", {conduit = 1, conduit_d = dd}, {12600 + k * 50, 0})
		end
		box("SP DA", R.switch, 14200, 0, 14200, 1000, 1100)
		box("SP DB", R.switch, 15800, 0, 15800, 1000, 1100)
		for _ = 1, 6 do
			run("SP DA", "SP DB")
		end
		box("SP SA", R.outlet, 18000, 500, 17000, 500, 300)
		box("SP SB", R.outlet, 18000, 3500, 17000, 3500, 300)
		for k, z in ipairs({1200, 2000, 2800}) do
			box("SP U" .. k, R.outlet, 18000, z, 17000, z, 300)
		end
		box("SP U4", R.switch, 18000, 2400, 17000, 2400, 1100)
		run("SP SA", "SP SB")
		box("SP WA", R.switch, 12000, 800, 13000, 800, 1100)
		box("SP WB", R.switch, 12000, 3200, 13000, 3200, 1100)
		run("SP WA", "SP WB")
		box("SP CA", R.switch, 14000, 5000, 14000, 4000, 1100)
		box("SP CB", R.switch, 16000, 5000, 16000, 4000, 1100)
		run("SP CA", "SP CB")
		box("SP LA", R.switch, 12000, 4000, 13000, 4000, 1100)
		box("SP LB", R.switch, 18000, 4000, 17000, 4000, 1100)
		run("SP LA", "SP LB")
		-- (the check's framed wall x 20000..24000 at z 0, rooms either side:
		-- outlets at 300 on both faces, a 20 mm conduit run along each)
		for k, x in ipairs({20500, 23500}) do
			box("SP FA" .. k, R.outlet, x, 0, x, 1000, 300)
			box("SP FB" .. k, R.outlet, x + (k == 1 and 100 or -100), 0, x, -1000, 300)
		end
		run("SP FA1", "SP FA2", {conduit = 1, conduit_d = 20})
		run("SP FB1", "SP FB2", {conduit = 1, conduit_d = 20})
		build_case(bs, {}, cs, rs, {}, "spacecase")
		local d = doc()
		-- (a 95 mm stud core, 13 mm boards on both faces: one cavity)
		local pt = d.placeholder()
		local ops = {{op = "create", ent = {id = pt, type = "definition", ints = {kind = 10,
				core = 0, core_w = 95, cc = 600, stud_w = 95, stud_h = 45}, strs = {name = "Inner"},
				lists = {layers = {0, 3, 13000, 0, 0, 0, 1, 3, 13000, 0, 0, 0}}}},
				{op = "set", ent = {id = wall_near(22000, 0), ints = {structure = pt}}}}
		for _, w in ipairs({{12000, 1500, 1500, 600, 1000, 900, E.KIND.window},
				{12000, 2300, 2300, 600, 1000, 900, E.KIND.window},
				{15000, 0, 3000, 910, top - 100, 0, E.KIND.door}}) do
			local pd = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = pd, type = "definition", ints = {
					kind = w[7], w = w[4], h = w[5]}}}
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "instance",
					ints = {def = pd, host = wall_near(w[1], w[2]), along = w[3], sill = w[6]}}}
		end
		send(ops, done("spacewin"))
	elseif cmd == "vertcase" then
		-- [FP_ELEC_RUNS_3D_VERTICALS] (electrical_runs3d_check, after
		-- spacecase) six runs from the case's main board up into the
		-- ceiling's cavity to six ceiling boxes; on the living room's north
		-- wall a switch at 1100 over an outlet at 300, a run from each up
		-- to a ceiling box, two outlets back to back the same; in a 4 x 3 m room (x 26000..30000, z 0..3000:
		-- the check's walls) two runs from an outlet on its south wall to
		-- one on its east wall past a high window and a door: one height
		-- each wall, a jog at their corner; on spacecase's framed wall four
		-- 20 mm conduits up from an outlet next to its end stud (x 20000),
		-- three from one by a window's rough opening near its other end (room for
		-- two off the end stud)
		local top, cs, bs, rs, c = settings().ceiling, {}, {}, {}, 60
		local function run(a, b, route, f)
			c = c + 1
			cs[#cs + 1] = {c, "Vert " .. c, {}}
			rs[#rs + 1] = {c, a, b, route, f}
		end
		for k, p in ipairs({{500, 1500}, {1000, 1500}, {1500, 1500}, {2500, 500}, {3000, 1500},
				{500, 3000}}) do
			bs[#bs + 1] = {"VB" .. k, R.ceiling, p[1], p[2]}
			run("Main board", "VB" .. k, 2)
		end
		bs[#bs + 1] = {"VS lo", R.outlet, 2500, 4000, 2500, 3000, 300}
		bs[#bs + 1] = {"VS hi", R.switch, 2500, 4000, 2500, 3000, 1100}
		bs[#bs + 1] = {"VL", R.ceiling, 2500, 3000}
		run("VS lo", "VL", 2)
		run("VS hi", "VL", 2)
		-- (outlets back to back on the living room's north wall at x 4500,
		-- each up to a ceiling box: neither in the way of the other's leg)
		bs[#bs + 1] = {"VBB a", R.outlet, 4500, 4000, 4500, 3000, 300}
		bs[#bs + 1] = {"VBB b", R.outlet, 4500, 4000, 4500, 5000, 300}
		bs[#bs + 1] = {"VBB c", R.ceiling, 4500, 5000}
		run("VBB a", "VL", 2)
		run("VBB b", "VBB c", 2)
		bs[#bs + 1] = {"VK A", R.outlet, 27000, 0, 27000, 1000, 300}
		bs[#bs + 1] = {"VK B", R.outlet, 30000, 2000, 29000, 2000, 300}
		run("VK A", "VK B", 0)
		run("VK A", "VK B", 0)
		-- (a ceiling box each: runs between the same two boxes in conduit
		-- are one tube)
		bs[#bs + 1] = {"VF A", R.outlet, 20100, 0, 20100, 1000, 300}
		bs[#bs + 1] = {"VF B", R.outlet, 23900, 0, 23900, 1000, 300}
		for k = 1, 4 do
			bs[#bs + 1] = {"VF C" .. k, R.ceiling, 20000 + 200 * k, 1000}
			run("VF A", "VF C" .. k, 2, {conduit = 1, conduit_d = 20})
			if k < 4 then
				bs[#bs + 1] = {"VF D" .. k, R.ceiling, 24000 - 200 * k, 1000}
				run("VF B", "VF D" .. k, 2, {conduit = 1, conduit_d = 20})
			end
		end
		build_case(bs, {}, cs, rs, {}, "vertcase")
		local d = doc()
		local ops = {}
		for _, w in ipairs({{28000, 0, 2000, 1600, top - 1530, 1500, E.KIND.window},
				{30000, 1000, 1000, 800, 2100, 0, E.KIND.door},
				{23700, 0, 3700, 290, 1000, 900, E.KIND.window}}) do
			local pd = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = pd, type = "definition", ints = {
					kind = w[7], w = w[4], h = w[5]}}}
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "instance",
					ints = {def = pd, host = wall_near(w[1], w[2]), along = w[3], sill = w[6]}}}
		end
		send(ops, done("vertwin"))
	elseif cmd == "riserpair" then
		-- [FP_ELEC_RUNS_3D_VERTICALS] (after riser) a second run up to Up
		-- from J1, circuit 2's: two risers to one box
		send({{op = "create", ent = {id = doc().placeholder(), type = "erun", ints = {
				circuit = circuit_no(2).id, a = by_name("J1").id, b = by_name("Up").id,
				route = 2}, lists = {pts = {}}}}}, done("riserpair"))
	elseif cmd == "spacedoor" then
		for _, e in ipairs(doc().of_type("definition")) do
			if e.ints.kind == E.KIND.door and e.ints.w == 910 then
				send({{op = "set", ent = {id = e.id, ints = {h = settings().ceiling -
						tonumber(arg)}}}},
						done("spacedoor " .. arg))
			end
		end
	elseif cmd == "pdfcase" then
		-- [FP_PDF_ROOM_SPLIT] (export_pdf_check, on the case and a 9 x 6 m
		-- hall north of it) the hall's boxes on circuit 1, its lamps'
		-- switch 250 mm from its junction box, outlets crowded on the north
		-- wall; 46 spare circuits (a legend over a page)
		local cs = {}
		for n = 5, 50 do
			cs[#cs + 1] = {n, "Spare " .. n, {}}
		end
		-- ([FP_PDF_SIGNALS] and a 5 x 5 grid of ceiling boxes 100 mm apart
		-- in the hall, G11..G55: labels crowded past 8 mm, some lined)
		local boxes = {
			{"HJ", R.junction, 1000, 7300},
			{"SW H", R.switch, 1000, 7000, 1000, 8000, 1050},
			{"Hall A", R.ceiling, 2000, 11500},
			{"Hall B", R.ceiling, 7000, 11500},
			{"Hall outlet 1", R.outlet, 6000, 13000, 6000, 12000, 300},
			{"Hall outlet 2", R.outlet, 6250, 13000, 6250, 12000, 300},
			{"Hall outlet 3", R.outlet, 6500, 13000, 6500, 12000, 300},
			{"Hall outlet 4", R.outlet, 6750, 13000, 6750, 12000, 300},
			-- ([FP_PDF_MARGIN_BOXES] a run from the study to the hall, its
			-- ends off each other's pages' drawings: exits on both)
			{"Study X", R.ceiling, 5600, 5600},
			{"Hall X", R.junction, 5500, 8000},
			-- (and Hall Y 50 mm past the hall's parts' seam at 4500 from Hall
			-- X: its exit there at the crossing, no spot past it)
			{"Hall Y", R.ceiling, 4450, 8000},
			-- (and Desk 3 on the study's north wall to HJ2 in the hall off
			-- the study page's drawing (its edge at 7575): its label past
			-- the hall part's tip gone there)
			{"Desk 3", R.outlet, 3000, 7000, 3000, 6000, 300},
			{"HJ2", R.junction, 2500, 7700},
		}
		for i = 1, 5 do
			for j = 1, 5 do
				boxes[#boxes + 1] = {"G" .. i .. j, i == 5 and j == 4 and R.equipment or R.ceiling,
					2900 + 100 * i, 8900 + 100 * j, nil, nil, nil, {exist = i * j == 25 and 1 or 0}}
			end
		end
		-- ([FP_BOX_LABEL_LISTS] four switches 70 mm apart on the hall's north
		-- wall, a junction box 150 mm in front of each: wall boxes' labels
		-- crowded, some in listings)
		for k = 1, 4 do
			local x = 4500 + 70 * (k - 1)
			boxes[#boxes + 1] = {"Hall SW " .. k, R.switch, x, 13000, x, 12000, 1050}
			boxes[#boxes + 1] = {"Hall J " .. k, R.junction, x, 12850}
		end
		-- ([FP_PDF_TABLE_EXISTING] G54 equipment, G55 existing; J1-HJ's
		-- conduit, N and L1 there, HJ-Hall A's conduit alone, Hall A-Hall
		-- B's cable's PE (a cable: bought whole), Hall B-Hall outlet 1 all
		-- of it)
		-- ([FP_CONDUIT_AUTO_SIZE] J1-HJ's existing conduit 25 mm, its own)
		build_case(boxes, {{"SW H", 1, {"Hall A", "Hall B"}}}, cs, {{1, "J1", "HJ", 2,
			{conduit = 1, exist_conduit = 1, conduit_d = 25}, "N,L1"}, {1, "HJ", "SW H", 2},
			{1, "HJ", "Hall A", 2, {exist_conduit = 1}}, {1, "Hall A", "Hall B", 2, nil, "PE"},
			{1, "Hall B", "Hall outlet 1", 2, nil, "PE,N,L1"}, {3, "Study X", "Hall X", 2},
			{3, "Hall X", "Hall Y", 2}, {3, "Desk 3", "HJ2", 2}}, {},
			"pdfcase")
	elseif cmd == "sharecase" then
		-- [FP_PDF_PAGE_SETUP] (export_pdf_check, after pdfcase: three small
		-- rooms in a row east of it) a lamp in each, from the west one runs
		-- to the middle one and through it to the east one ([FP_PDF_MARGIN_BOXES]
		-- the east one off the west two's page's drawing: an exit there)
		build_case({{"Small A", R.ceiling, 26750, 1000}, {"Small B", R.ceiling, 28500, 1000},
			{"Small C", R.ceiling, 30700, 1000}}, {}, {}, {{19, "Small A", "Small B", 2},
			{19, "Small A", "Small C", 2}}, {}, "sharecase")
	elseif cmd == "splitcase" then
		-- [FP_PDF_EXIT_COLUMN_SPLIT] (export_pdf_check, room 9 (40..42 m x 0..4
		-- m) and room 10 east of it) Runs on 20.. from lamps in room 9 east out
		-- of it at z (by a point 100 mm in from its wall), level to 46 m, then
		-- each to its lamp in room 10: six starts 243 mm apart (3.9 listing
		-- pitches at 1:20), one at 400; one at 2160 and four 25 mm apart below
		-- it, their middle 3.8 pitches under it: two groups. A run on 33 out
		-- and back in (to 42.6 m, from 1860 down to 1260) under those four:
		-- their column's places below them taken, so it grows past the 2160
		-- one's (the two merged)
		local boxes, runs = {}, {}
		local from = {{41000, 3750}, {41000, 3507}, {41000, 3264}, {41000, 3021}, {41000, 2778},
			{41000, 2535}, {41000, 2160}, {41600, 2000, 1961}, {41200, 2000, 1936},
			{40800, 2000, 1911}, {40400, 2000, 1886}, {41000, 400}}
		for k, f in ipairs(from) do
			local z = f[3] or f[2]
			boxes[#boxes + 1] = {"Split " .. k, R.ceiling, f[1], f[2]}
			boxes[#boxes + 1] = {"Far " .. k, R.ceiling, 51000, 150 * k}
			runs[#runs + 1] = {19 + k, "Split " .. k, "Far " .. k, 2, nil, nil, {41900, z, 46000, z}}
		end
		boxes[#boxes + 1] = {"Loop A", R.ceiling, 41800, 1860}
		boxes[#boxes + 1] = {"Loop B", R.ceiling, 41800, 1260}
		runs[#runs + 1] = {33, "Loop A", "Loop B", 2, nil, nil, {42600, 1860, 42600, 1260}}
		-- (and one out of room 10 west and back, at 49.5 m over its page's
		-- height: its left column's places all taken, its groups short)
		boxes[#boxes + 1] = {"Loop C", R.ceiling, 50300, 1950}
		boxes[#boxes + 1] = {"Loop D", R.ceiling, 50300, 50}
		runs[#runs + 1] = {34, "Loop C", "Loop D", 2, nil, nil, {49500, 3600, 49500, -1600}}
		build_case(boxes, {}, {}, runs, {}, "splitcase")
	elseif cmd == "circsplit" then
		-- [FP_CIRCUIT_LABELS] (export_pdf_check, room 13 at 70 m, before the
		-- el_cut 1 export) circuit 41 from the board to CJ in room 1, on to
		-- two pieces in room 13: X1-Y1-Z1 (Y1-Z1 a size over) and X2-Y2
		build_case({{"CJ", R.junction, 5000, 3500}, {"X1", R.ceiling, 71000, 1000},
			{"Y1", R.ceiling, 71000, 3000}, {"Z1", R.ceiling, 72000, 3000},
			{"X2", R.ceiling, 73000, 3000}, {"Y2", R.ceiling, 73000, 1000}}, {},
			{{41, "Split circuit", {}}}, {{41, "Main board", "CJ", 2}, {41, "CJ", "X1", 2},
			{41, "CJ", "X2", 2}, {41, "X1", "Y1", 2}, {41, "Y1", "Z1", 2, {section = 3}},
			{41, "X2", "Y2", 2}}, {}, "circsplit")
	elseif cmd == "margincase" then
		-- [FP_PDF_MARGIN_BOXES] (export_pdf_check, rooms 14 (60..65 m) and 15
		-- (65.4..68 m), z 6..8 m, the el_cut 1 export) M in in room 14 to M
		-- edge in room 15 on room 14's page's drawing (at 1:25 landscape its
		-- edge at 65837.5, z 4925..9075), on to M far off it; M lone there
		-- too, its run to M far alone; M out there, its run from M in out
		-- past the drawing's top and back. Bn in room 2 on room 1's page's
		-- drawing, fed from the board (a cut board run)
		build_case({{"M in", R.ceiling, 64500, 7000}, {"M edge", R.ceiling, 65600, 7000},
			{"M far", R.ceiling, 67700, 7000}, {"M lone", R.ceiling, 65700, 7600},
			{"M out", R.ceiling, 65500, 6400}, {"Bn", R.ceiling, 6500, 2000}}, {}, {},
			{{19, "M in", "M edge", 2}, {19, "M edge", "M far", 2}, {19, "M lone", "M far", 2},
			{19, "M in", "M out", 2, nil, nil, {64500, 9600, 65500, 9600}},
			{19, "Main board", "Bn", 2}}, {}, "margincase")
	elseif cmd == "stepcase" then
		-- [FP_PDF_SCALE_STEPS] (export_pdf_check, rooms 11 and 12 at 60 m,
		-- after the ninth export) a lamp in each, so each has a page
		build_case({{"Step A", R.ceiling, 61500, 3000}, {"Step B", R.ceiling, 63300, 1000}}, {}, {},
			{}, {}, "stepcase")
	elseif cmd == "warncase" then
		build_case(WARN_BOXES, WARN_CONTROLS, WARN_CIRCUITS, WARN_RUNS, WARN_SETS)
	elseif cmd == "phase3case" then
		-- [FP_SYMBOLS_LAMPS_3PH] (electrical_warn_check, on the warnings'
		-- case) a 3-phase outlet on a 3-phase circuit from the board, and
		-- one on the study's 1-phase circuit 3, switched by SW S, as is a
		-- wall lamp box there
		build_case({{"Power 1", R.outlet, 3000, 7000, 3000, 6000, 300, {outlet = 2}},
			{"Power 2", R.outlet, 1000, 7000, 1000, 6000, 300, {outlet = 2}},
			{"Wall L", R.wall_lamp, 2500, 7000, 2500, 6000, 1800}},
			{{"SW S", 1, {"Desk 1", "Desk 2", "Power 2", "Wall L"}}},
			{{7, "Stove", {cond = 31, section = 2, fuse = 16}}},
			{{7, "Main board", "Power 1", 2}, {3, "SJ", "Power 2", 2}, {3, "SJ", "Wall L", 2}},
			{}, "phase3case")
	elseif cmd == "closecase" then
		build_case(CLOSE_BOXES, {}, CLOSE_CIRCUITS, CLOSE_RUNS, {}, "closecase")
	elseif cmd == "bigcase" then
		-- [FP_EL_2D_PERF] A plan's worth on the current floor's walls, for a
		-- frame time check: a board, then on each wall a junction box from
		-- the board, an outlet and a switch from it, every third outlet's
		-- run a twin on the next circuit; six circuits ([FP_SYMBOLS_LAMPS_3PH]
		-- and a wall lamp box from it: thick strokes on the layer)
		local walls, ops, ph = {}, {}, {}
		for _, w in ipairs(doc().of_type("wall")) do
			if doc().ents[w.ints.a].ints.layout == S.layout and
					el.wall_line(doc().ents, w.id, geom) then
				walls[#walls + 1] = w.id
			end
		end
		local function box(role, wid, f, h, ints)
			local id = doc().placeholder()
			local i = {layout = S.layout, role = role, wall = wid, side = 0, height = h,
				along = math.floor(f * el.wall_line(doc().ents, wid, geom).len)}
			for k, v in pairs(ints or {}) do
				i[k] = v
			end
			ops[#ops + 1] = {op = "create", ent = {id = id, type = "ebox", ints = i}}
			return id
		end
		local board = box(R.board, walls[1], 0.5, 1500, {surface = 1})
		for n = 1, 6 do
			ph[n] = doc().placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = ph[n], type = "circuit",
					ints = {board = board, number = n}, strs = {name = "C" .. n}}}
		end
		local function run(c, a, b)
			ops[#ops + 1] = {op = "create", ent = {id = doc().placeholder(), type = "erun",
					ints = {circuit = ph[(c - 1) % 6 + 1], a = a, b = b, route = 2}}}
		end
		for k = 2, #walls do
			local j = box(R.junction, walls[k], 0.3, 2200)
			local o = box(R.outlet, walls[k], 0.6, 300, {count = 2})
			local s = box(R.switch, walls[k], 0.85, 1050)
			run(k, board, j)
			run(k, j, o)
			run(k, j, s)
			run(k, j, box(R.wall_lamp, walls[k], 0.12, 1800))
			if k % 3 == 0 then
				run(k + 1, j, o)
			end
		end
		send(ops, done("bigcase " .. #walls .. " walls"))
	elseif ctl_command(cmd, arg) then
	elseif fill_command(cmd, arg) then
	elseif cmd == "perfpick" then
		-- "perfpick n": the n-th outlet box on a wall selected, the plan view
		-- centred on its symbol, and its drags' frames measured
		-- (editor.lua's M.probe_frame)
		local k = 0
		for _, b in ipairs(boxes_here()) do
			if b.wall and b.e.ints.role == R.outlet then
				k = k + 1
				if k == tonumber(arg) then
					S.cx, S.cz = b.x, b.z
					select("ebox", b.id)
					M.probe_what = "ebox"
					log:info(string.format("fp elec perfpick: %d at %d %d", b.id, b.x, b.z))
					break
				end
			end
		end
	elseif cmd == "zoomed" then
		-- The frames that drew a wheel's zoom since the last, as the drags'
		local f = M.probe_zooms
		table.sort(f)
		log:info(string.format("fp move: zoom frames p50 %.1f p95 %.1f ms (%d frames)",
				f[math.ceil(#f * 0.5)] or -1, f[math.ceil(#f * 0.95)] or -1, #f))
		M.probe_zooms = {}
	elseif cmd == "avoid" then
		-- The labels' collision avoidance on (1) or off (0, as before it)
		set_avoid(arg == "1")
		log:info("fp elec avoid " .. arg)
	elseif cmd == "segs" then
		-- A junction box's symbol's lines, on a wall and on the ceiling
		for _, w in ipairs({1, 0}) do
			local n = 0
			symbol(function() n = n + 1 end, {id = "j", ints = {role = R.junction,
					wall = w}}, {})
			log:info("fp elec segs: junction wall " .. w .. ": " .. n)
		end
		-- An outlet's by kind and count, a switch box's by its gangs'
		-- kinds: its lines and its frame across the wall and out of it
		-- ([FP_MULTI_OUTLET_SYMBOLS])
		-- (and every line of each, for where its parts are)
		-- ([FP_SYMBOLS_LAMPS_3PH] the thick ones a "t" after theirs, and
		-- their count)
		local function frame(what, ints, kinds)
			local n, x0, x1, z0, z1 = 0, math.huge, -math.huge, math.huge, -math.huge
			local lines, thick = {}, 0
			symbol(function(ax, az, bx, bz, wide)
				n, x0, x1 = n + 1, math.min(x0, ax, bx), math.max(x1, ax, bx)
				z0, z1 = math.min(z0, az, bz), math.max(z1, az, bz)
				lines[n] = string.format("%.3f,%.3f,%.3f,%.3f", ax, az, bx, bz) ..
						(wide and "t" or "")
				thick = thick + (wide and 1 or 0)
			end, {id = "o", ints = ints}, kinds)
			log:info(string.format("fp elec segs: %s: %d, %.2f %.2f, thick %d", what, n,
					x1 - x0, z1 - z0, thick))
			log:info("fp elec lines: " .. what .. ": " .. table.concat(lines, " "))
		end
		for o = 0, 2 do
			for c = 1, 4 do
				frame("outlet " .. o .. " x" .. c, {role = R.outlet, outlet = o, count = c,
						wall = 1}, {})
			end
		end
		frame("ceiling", {role = R.ceiling, wall = 0}, {})
		frame("wall lamp", {role = R.wall_lamp, wall = 1}, {})
		-- ([FP_LAMP_SYM_CHOICE] the lamp symbols)
		frame("ceiling 1", {role = R.ceiling, wall = 0, lamp_sym = 1}, {})
		frame("wall lamp 1", {role = R.wall_lamp, wall = 1, lamp_sym = 1}, {})
		for _, k in ipairs({{"1-way"}, {"2-way (vaihto)"}, {"1-way", "1-way"},
				{"2-way (vaihto)", "1-way"}, {"2-way (vaihto)", "2-way (vaihto)"},
				{"1-way", "intermediate (risti)"}}) do
			frame("switch " .. table.concat(k, "+"), {role = R.switch, gangs = #k, wall = 1},
					{["o:1"] = k[1], ["o:2"] = k[2]})
		end
	elseif cmd == "lampinfo" then
		-- [FP_SYMBOLS_LAMPS_3PH] "lampinfo <tag>": the listing's rows of the
		-- new kinds, the boxes' tooltips and the legend's lines
		local d, der = doc(), E.elec_derived()
		local lines = {}
		for _, r in ipairs(el.listing(d.ents, geom, der)) do
			lines[#lines + 1] = (r.item:find("3%-phase") or r.item:lower():find("wall lamp")) and
					"buy " .. r.kind .. ": " .. r.item .. ": " .. r.qty .. " " .. r.unit or nil
		end
		for _, b in ipairs(d.of_type("ebox")) do
			lines[#lines + 1] = (b.ints.role == R.wall_lamp or b.ints.role == R.outlet and
					b.ints.outlet == 2 or b.ints.role == R.equipment) and
					"tip " .. b.strs.name .. ": " .. E.elec_name(b.id) or nil
		end
		table.sort(lines)
		local L = E.elec_collect(settings(), mm_per_px())
		for _, t in ipairs(L.texts) do
			lines[#lines + 1] = t[9] == "legend" and "legend " .. t[3] or nil
		end
		for _, l in ipairs(lines) do
			log:info("fp elec lamp " .. arg .. ": " .. l)
		end
		log:info("fp elec lamp " .. arg .. ": end")
	elseif cmd == "lampsym" then
		-- [FP_LAMP_SYM_CHOICE] "lampsym <tag>": each lamp box's lamp_sym,
		-- the lines the layer draws for it and the thick ones of them (no
		-- labels but the legend), the legend's lamp lines
		local d = doc()
		local st = {}
		for k, v in pairs(settings()) do
			st[k] = v
		end
		st.el_labels, st.el_circuit = 128, 0
		local L = E.elec_collect(st, mm_per_px())
		local lines = {}
		for _, b in ipairs(d.of_type("ebox")) do
			if b.ints.role == R.ceiling or b.ints.role == R.wall_lamp then
				-- ([FP_EL_FILL_MOUNTING] and its fills: a flush lamp's dot)
				local n, t, f = 0, 0, 0
				for _, l in ipairs(L.lines) do
					n, t = n + (l[6] == b.id and 1 or 0), t + (l[6] == b.id and l[8] and 1 or 0)
					f = f + (l[6] == b.id and type(l[9]) == "table" and 1 or 0)
				end
				lines[#lines + 1] = string.format("%s %s: lamp_sym %d, lines %d, thick %d, fills %d",
						b.ints.role == R.ceiling and "ceiling" or "wall lamp",
						b.strs.name ~= "" and b.strs.name or "unnamed", b.ints.lamp_sym, n, t, f)
			end
		end
		table.sort(lines)
		for _, t in ipairs(L.texts) do
			lines[#lines + 1] = t[9] == "legend" and t[3]:find("lamp") and "legend " .. t[3] or nil
		end
		-- (and the Box tool's: Add another like this's copy)
		lines[#lines + 1] = string.format("tool %s, role %d, lamp_sym %d", tostring(S.tool),
				S.elec.role, S.elec.lamp_sym)
		for _, l in ipairs(lines) do
			log:info("fp elec lampsym " .. arg .. ": " .. l)
		end
	elseif cmd == "codes" then
		-- [FP_EQUIP_CODE] Each box's code as the screen draws it (the layer
		-- collected at the screen's settings and pixel), its em, and whether
		-- it is inside its symbol's frame (the text's width estimated at 0.7
		-- em a letter, its height an em); the screen's count of them
		local d = doc()
		local L = E.elec_collect(settings(), mm_per_px())
		local syms = {}
		for _, q in ipairs(placed_syms()) do
			syms[q.id] = q
		end
		for _, t in ipairs(L.texts) do
			local id = type(t[9]) == "string" and tonumber(t[9]:match("^in (%d+)$"))
			local q = id and syms[id]
			if q then
				local du = (t[1] - q.cx) * q.ux + (t[2] - q.cz) * q.uz
				local dv = (t[1] - q.cx) * -q.uz + (t[2] - q.cz) * q.ux
				-- (its characters: UTF-8's lead bytes)
				-- (the sandbox's gsub hands back no count)
				local nc = 0
				for _ in t[3]:gmatch("[^\128-\191]") do
					nc = nc + 1
				end
				local hw, hh = nc * 0.35 * t[4], 0.5 * t[4]
				-- (the text turned by its yaw: its reach along the box's axes)
				local a = math.rad(t[6] or 0)
				local ax, az = math.cos(a), -math.sin(a)
				local ru = math.abs(ax * q.ux + az * q.uz) * hw + math.abs(-az * q.ux + ax * q.uz) * hh
				local rv = math.abs(-ax * q.uz + az * q.ux) * hw + math.abs(az * q.uz + ax * q.ux) * hh
				log:info(string.format("fp elec code %s: %s '%s' em %.2f units, along the wall %s, inside %s",
						arg, el.box_name(d.ents, id, true), t[3], t[4] / sym_unit(),
						tostring(math.abs(ax * q.ux + az * q.uz) > 0.99),
						tostring(math.abs(du) + ru <= q.hw and math.abs(dv) + rv <= q.hh)))
			end
		end
		E.elec_overlay(function() end, function() end)
		log:info("fp elec code " .. arg .. ": drawn " .. (label_counts().code or 0))
	elseif cmd == "warnings" then
		-- The warnings, the markers drawn, the window's page and circuit, the
		-- plan's middle
		E.elec_overlay(function() end, function() end)
		for _, wn in ipairs(E.elec_derived().warnings) do
			log:info("fp elec warnings " .. arg .. ": " .. wn.kind .. ": " .. wn.text)
		end
		local c = S.elec.circuit and doc().ents[S.elec.circuit]
		log:info(string.format("fp elec warnings %s: %d, markers %d, page %s, circuit %s, at %d %d",
				arg, #E.elec_derived().warnings, label_counts().warning or 0,
				tostring(S.elec.page), c and c.ints.number or "none",
				math.floor(S.cx + 0.5), math.floor(S.cz + 0.5)))
	elseif cmd == "dump" then
		dump(arg)
	elseif cmd == "try" then
		try(arg)
	elseif cmd == "delete" then
		local b = by_name(arg)
		if b then
			send({{op = "delete", ent = {id = b.id}}}, done("delete " .. arg))
		end
	elseif cmd == "addrun" then
		-- A run on circuit n from box a to box b, by points x z if given:
		-- "n a|b" or "n a|b|x z|x z..."
		local n, a, b = arg:match("^(%d+) ([^|]+)|([^|]+)")
		local pts = {}
		for x, z in arg:gmatch("|(%-?%d+) (%-?%d+)") do
			pts[#pts + 1], pts[#pts + 2] = tonumber(x), tonumber(z)
		end
		send({{op = "create", ent = {id = doc().placeholder(), type = "erun",
				ints = {circuit = circuit_no(tonumber(n)).id, a = by_name(a).id,
				b = by_name(b).id, route = 2}, lists = {pts = pts}}}},
				done("addrun " .. arg))
	elseif cmd == "undo" then
		-- "undo [n]": n undos in one frame, the later ones sent while the
		-- first are in flight
		for _ = 1, tonumber(arg) or 1 do
			doc().undo()
		end
	elseif cmd == "view" then
		-- The plan view at x z, span mm tall, the layer on, a tool:
		-- "view x z span tool [role surface | circuit number]"
		local v = {}
		for w in arg:gmatch("%S+") do
			v[#v + 1] = w
		end
		M.pick_view("2d")
		S.cx, S.cz, S.span = tonumber(v[1]), tonumber(v[2]), tonumber(v[3])
		if not S.electrical then
			E.elec_toggle()
		end
		S.sel, S.sel_face, S.primary = {}, {}, nil
		E.set_tool(v[4] or "select")
		if v[4] == "erun" and v[5] then
			S.elec.circuit = circuit_no(tonumber(v[5])).id
		elseif v[5] then
			S.elec.role, S.elec.surface = tonumber(v[5]), tonumber(v[6] or 0)
		end
		S.dirty = true
		refresh_panels()
		log:info("fp elec view: " .. arg)
	elseif cmd == "export" then
		doc().export_plan()
	elseif cmd == "list" then
		E.elec_export()
	elseif cmd == "where" then
		-- Every box's place and every run's points, by name
		local d, lines = doc(), {}
		for _, b in ipairs(d.of_type("ebox")) do
			local i = b.ints
			local f = i.wall ~= 0 and el.wall_line(d.ents, i.wall, geom)
			local x, z = el.box_xz(d.ents, b, geom)
			lines[#lines + 1] = string.format("box %s: at %d %d, wall %s side %d",
					el.box_name(d.ents, b.id), math.floor(x + 0.5), math.floor(z + 0.5),
					f and string.format("%d,%d+%d", f.ax, f.az, f.len) or "none", i.side)
		end
		for _, r in ipairs(d.of_type("erun")) do
			lines[#lines + 1] = "run " .. el.box_name(d.ents, r.ints.a) .. "-" ..
					el.box_name(d.ents, r.ints.b) .. ": pts " ..
					(#r.lists.pts > 0 and table.concat(r.lists.pts, " ") or "none")
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info("fp elec where " .. arg .. ": " .. l)
		end
	elseif cmd == "look" then
		-- [FP_PDF_OBJECTS_FAINT] "look <tag> [n]": the plan's look set to n
		-- as the pause menu sets it (not stored), then logged
		local tag, n = arg:match("^(%S+) ?(%d*)$")
		if n ~= "" then
			S.plan_look = tonumber(n)
			E.set_view(S.view)
		end
		log:info("fp elec look " .. tostring(tag) .. ": " .. S.plan_look)
	elseif cmd == "ids" then
		-- [FP_AUTO_BOX_LABEL] Every box's own name (generated where it has
		-- none) and id
		local d = doc()
		for _, b in ipairs(d.of_type("ebox")) do
			log:info("fp elec ids: " .. el.box_name(d.ents, b.id, true) .. " = " .. b.id)
		end
	elseif cmd == "sel" then
		-- What is selected: its name and height
		local e = S.primary and doc().ents[S.primary]
		log:info("fp elec sel " .. arg .. ": " .. (e and e.type == "ebox" and
				el.box_name(doc().ents, e.id) .. " height " .. e.ints.height or
				e and e.type == "erun" and "run " .. el.box_name(doc().ents, e.ints.a) ..
				"-" .. el.box_name(doc().ents, e.ints.b) or "none"))
	elseif cmd == "hover" then
		-- [FP_HOVER_CONSISTENT] What the pointer's guide highlights (kind,
		-- what, colour) and the overlay's lines a frame by colour, but the
		-- selection's kept ones
		local d = doc()
		local function cname(c)
			for _, k in ipairs({{"hover", magic.Color(0.2, 0.9, 1.0)},
					{"place", magic.Color(0.2, 1, 0.3)}, {"accent", magic.Color(1.0, 0.6, 0.1)}}) do
				if math.abs(c.r - k[2].r) + math.abs(c.g - k[2].g) +
						math.abs(c.b - k[2].b) < 0.01 then
					return k[1]
				end
			end
			return "other"
		end
		local hl, n = {}, {}
		local function item(h)
			local e = d.ents[h.id or 0]
			return h.kind .. (e and e.type == "ebox" and " " ..
					el.box_name(d.ents, e.id) or e and e.type == "erun" and " " ..
					el.box_name(d.ents, e.ints.a) .. "-" .. el.box_name(d.ents, e.ints.b) or
					"") .. (h.pt and " pt" or h.ins and " ins" or "") .. " " ..
					(h.col and cname(h.col) or "hover")
		end
		for _, h in ipairs(S.guide and S.guide.hl or {}) do
			hl[#hl + 1] = item(h)
		end
		E.elec_overlay(function(_, _, _, _, c)
			n[cname(c)] = (n[cname(c)] or 0) + 1
		end, function() end)
		-- ([FP_RUNS3D_PERF] a touchscreen's guide picks nothing: Select's
		-- pick under the finger instead)
		local t = S.touch and M.press_target()
		log:info(string.format("fp elec hover %s: hl [%s] lines accent %d hover %d " ..
				"place %d; left %s", arg, table.concat(hl, ", "), n.accent or 0,
				n.hover or 0, n.place or 0, S.touch and "pick " .. (t and item(t) or "none") or
				S.guide and S.guide.left or ""))
		-- (the guide's lines as shown and the tooltip, the overlay's just
		-- drawn: [FP_TOUCH_NO_HOVER_GUIDE])
		log:info("fp elec hover " .. arg .. " text: " ..
				E.guide_text(S.guide):gsub("\n", " | "))
		log:info("fp elec hover " .. arg .. " tip: " .. tostring(E.elec_tip))
		log:info("fp elec hover " .. arg .. " over ui: " .. tostring(E.over_ui() and true))
	elseif cmd == "runset" then
		-- A field of the selected run, as its properties set it
		local k, v = arg:match("^(%S+) (%-?%d+)$")
		local e = S.primary and doc().ents[S.primary]
		if e and e.type == "erun" then
			send({{op = "set", ent = {id = e.id, ints = {[k] = tonumber(v)}}}},
					done("runset " .. arg))
		end
	elseif cmd == "stack" then
		-- Each stack in the plan, its column from the wall out: the boxes,
		-- their heights and their symbols' distances from the wall's point
		local seen, n = {}, 0
		for _, b in ipairs(boxes_here()) do
			if b.stack and not seen[b.stack] then
				seen[b.stack], n = true, n + 1
				local t = {}
				for k, m in ipairs(b.stack) do
					t[k] = string.format("%s h %d out %d", el.box_name(doc().ents, m.id),
							m.e.ints.height, math.floor(geom.len(m.x - m.wx, m.z - m.wz) + 0.5))
				end
				log:info("fp elec stack " .. arg .. ": " .. table.concat(t, ", "))
			end
		end
		log:info("fp elec stack " .. arg .. ": " .. n .. " stacks")
	elseif cmd == "cam3d" then
		-- The 3D view from x y z mm, turned yaw and pitch degrees
		local v = {}
		for w in arg:gmatch("%S+") do
			v[#v + 1] = tonumber(w)
		end
		M.pick_view("3d")
		S.pos = {x = W(v[1]), y = W(v[2]), z = W(v[3])}
		S.yaw, S.pitch = v[4], v[5]
		S.dirty = true
		refresh_panels()
		log:info("fp elec cam3d: " .. arg)
	elseif cmd == "probe3d" then
		-- The 3D symbols by kind; each wall box's middle, its floor's and
		-- its ceiling's on the screen, in pixels
		local w, h = magic.graphics.width, magic.graphics.height
		local function px(x, y, z)
			local p = E.cam3d:WorldToScreenPoint(magic.Vector3(W(x), W(y), W(z)))
			return string.format("%d %d", math.floor(p.x * w + 0.5), math.floor(p.y * h + 0.5))
		end
		local kinds = {}
		for k, c in pairs(boxes3d_counts()) do
			kinds[#kinds + 1] = k .. " " .. c
		end
		table.sort(kinds)
		log:info("fp elec probe3d " .. arg .. ": " .. tostring(S.electrical and
				S.view ~= "2d") .. ", symbols " .. table.concat(kinds, ", "))
		-- The cuboids by kind, and how many of them are enabled
		local cub, on = {}, 0
		for _, c in ipairs(E.ebox_nodes or {}) do
			local k = el.ROLE_NAMES[c.role]
			cub[k] = (cub[k] or 0) + 1
			on = on + (c.node.enabled and 1 or 0)
		end
		kinds = {}
		for k, c in pairs(cub) do
			kinds[#kinds + 1] = k .. " " .. c
		end
		table.sort(kinds)
		log:info("fp elec probe3d " .. arg .. ": cuboids " .. table.concat(kinds, ", ") ..
				"; " .. on .. " enabled")
		-- Each wall box: its face's middle, its floor's and ceiling's
		-- under it; its size, its label's colour, and the label's extent
		-- as this frame draws it, all in pixels
		local d = doc()
		local r, u, eye = camera_frame()
		set_boxes3d_key(nil)
		build3d()
		for _, a in ipairs(boxes3d_at()) do
			local b = d.ents[a.id]
			if b.ints.wall ~= 0 and b.ints.layout == S.layout then
				local f = a.f
				local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
				for _, p in ipairs(label_lines(a, r, u, eye) or {}) do
					local q = E.cam3d:WorldToScreenPoint(magic.Vector3(W(p.x), W(p.y), W(p.z)))
					x0, x1 = math.min(x0, q.x * w), math.max(x1, q.x * w)
					y0, y1 = math.min(y0, q.y * h), math.max(y1, q.y * h)
				end
				local sw, sh, sd = el.box_size(b)
				log:info(string.format("fp elec probe3d %s: %s h %d at %s, floor %s, ceiling %s; size %dx%dx%d mat %d %s label %s",
						arg, el.box_name(d.ents, a.id), b.ints.height, px(f.x, f.y, f.z),
						px(f.x, 0, f.z), px(f.x, el.ceiling_at(d.ents, S.layout, f.x, f.z,
						geom), f.z), sw, sh, sd, b.ints.mat, a.dark and "white" or "black",
						x0 < math.huge and string.format("%.0f %.0f %.0f %.0f", x0, y0, x1, y1)
						or "none"))
			end
		end
	elseif cmd == "riser" then
		-- A floor above, a ceiling box on it 1 m east of J1 and a run of
		-- circuit 1 up to it; then that floor's plan, logging whether it
		-- draws the run
		local d = doc()
		local pl, pb, pr = d.placeholder(), d.placeholder(), d.placeholder()
		send({{op = "create", ent = {id = pl, type = "layout",
				ints = {y = settings().floor_step}, strs = {name = "Upper"}}},
				{op = "create", ent = {id = pb, type = "ebox", ints = {layout = pl,
				role = R.ceiling, x = 2000, z = 2000}, strs = {name = "Up"}}},
				{op = "create", ent = {id = pr, type = "erun", ints = {
				circuit = circuit_no(1).id, a = by_name("J1").id, b = pb, route = 2},
				lists = {pts = {}}}}}, function(err)
			if err ~= "" then
				return log:info("fp elec riser: " .. err)
			end
			E.place.switch(E.real_id(pl))
			refresh_panels()
			local r = E.elec_derived().runs[E.real_id(pr)]
			log:info("fp elec riser: drawn on the upper floor: " ..
					tostring(r and r.on[S.layout] ~= nil) .. ", " ..
					(r and math.floor(r.len + 0.5) or "no") .. " mm")
		end)
	elseif cmd == "viewset" then
		-- A View panel setting, as its control sends it: "viewset el_sym 100"
		local k, v = arg:match("^(%S+) (%-?%d+)$")
		send({{op = "set", ent = {id = doc().settings().id,
				ints = {[k] = tonumber(v)}}}}, done("viewset " .. arg))
	elseif cmd == "pdffit" then
		-- [FP_PDF_NO_TIGHT] The session's PDF fit as an older one left it:
		-- "pdffit Tight"
		S.pdf_fit = arg
		log:info("fp elec: pdffit " .. arg) -- (at once: no wait_log)
	elseif cmd == "lampoff" then
		-- [FP_LAMP_ROOMS] "lampoff x z": the lamp at (x, z) mm switched off
		local x, z = arg:match("^(%-?%d+) (%-?%d+)$")
		for _, e in ipairs(doc().of_type("instance")) do
			if E.is_lamp(e.id) and e.ints.x == tonumber(x) and e.ints.z == tonumber(z) then
				send({{op = "set", ent = {id = e.id, ints = {on = 0}}}}, done("lampoff " .. arg))
			end
		end
	elseif cmd == "walllamp" then
		-- "walllamp x z": a lamp like the plan's first, on the ceiling at
		-- (x, z) mm (in a wall's thickness, for one)
		local x, z = arg:match("^(%-?%d+) (%-?%d+)$")
		local def
		for _, e in ipairs(doc().of_type("instance")) do
			def = def or E.is_lamp(e.id) and e.ints.def
		end
		send({{op = "create", ent = {id = doc().placeholder(), type = "instance",
				ints = {def = def, layout = S.layout, x = tonumber(x), z = tonumber(z),
				align = 1}}}}, done("walllamp " .. arg))
	elseif cmd == "lamps" then
		-- Each lamp light's mask and shadows, read back
		for _, l in ipairs(E.M.lamps_built or {}) do
			log:info(string.format("fp elec lamps %s: mask %.0f shadows %s", arg,
					l.lightMask, tostring(l.castShadows)))
		end
		log:info("fp elec lamps " .. arg .. ": " .. #(E.M.lamps_built or {}) .. " lights")
	elseif cmd == "object" then
		-- A box object, "object x z w d h", for the dimming
		local v = {}
		for w in arg:gmatch("%S+") do
			v[#v + 1] = tonumber(w)
		end
		local d = doc()
		local def = d.placeholder()
		send({{op = "create", ent = {id = def, type = "definition",
				ints = {w = v[3], d = v[4], h = v[5]}}},
				{op = "create", ent = {id = d.placeholder(), type = "instance",
				ints = {def = def, layout = S.layout, x = v[1], z = v[2]}}}},
				done("object"))
	elseif cmd == "probe" then
		-- What the view draws now: the labels by kind, a symbol unit's and
		-- the text's pixels, the dims, each object's middle; drawn first
		E.elec_overlay(function() end, function() end)
		local st, k = settings(), mm_per_px()
		local kinds = {}
		for _, l in ipairs({"conductors", "cable", "circuit", "length", "height",
				"name", "inserts", "legend"}) do
			kinds[#kinds + 1] = l .. " " .. (label_counts()[l] or 0)
		end
		log:info("fp elec probe " .. arg .. ": labels " .. table.concat(kinds, ", "))
		local aw, ao = dim_alphas()
		log:info(string.format("fp elec probe %s: unit %.2f px, text %.2f px, " ..
				"walls dim %.2f %s, objects dim %.2f %s, outline %d", arg,
				sym_unit() / k, st.el_text / k, aw,
				tostring(dim_node.enabled), ao, tostring(dim_objects_node.enabled),
				st.el_outline))
		for _, it in pairs(E.inst_data) do
			if it.foot and not it.hosted then
				local cx, cz = geom.centroid(it.foot)
				log:info(string.format("fp elec probe %s: object at %d %d", arg,
						math.floor(cx + 0.5), math.floor(cz + 0.5)))
			end
		end
		-- [FP_EL_OBJECTS_HIDDEN] The objects' own nodes enabled, of all
		local nodes_on, nodes = 0, 0
		for id, it in pairs(E.inst_data) do
			if not it.hosted then
				for _, n in ipairs(E.inst_nodes[id] or {}) do
					nodes, nodes_on = nodes + 1, nodes_on + (n.enabled and 1 or 0)
				end
			end
		end
		log:info(string.format("fp elec probe %s: object nodes on %d of %d", arg,
				nodes_on, nodes))
		-- The filter's runs and faint boxes; the label blocks that overlap
		-- one another and that overlap a symbol (not their own box's), in
		-- the plan and those with one in the view
		local hw = S.span / 2 * magic.graphics.width / magic.graphics.height
		local function seen(r)
			return math.abs(r.cx - S.cx) <= hw and math.abs(r.cz - S.cz) <= S.span / 2
		end
		local n = {0, 0, 0, 0}
		for i, a in ipairs(placed_blocks()) do
			for j = i + 1, #placed_blocks() do
				local q = placed_blocks()[j]
				if overlap(a, q) then
					n[1], n[3] = n[1] + 1, n[3] + ((seen(a) or seen(q)) and 1 or 0)
				end
			end
			for _, q in ipairs(placed_syms()) do
				if overlap(a, q) and not (a.own == q.id) then
					n[2], n[4] = n[2] + 1, n[4] + (seen(a) and 1 or 0)
				end
			end
		end
		-- and the plan's labels that say a box's role ("outlet box")
		local roles = 0
		for c = 0, labels_node():GetNumChildren() - 1 do
			local t = labels_node():GetChild(c):GetComponent("Text3D").text
			for _, r in pairs(el.ROLE_NAMES) do
				roles = roles + (r:find(" box") and t:find(r:lower(), 1, true) and 1 or 0)
			end
		end
		log:info(string.format("fp elec probe %s: filter %d, runs %d, faint %d, " ..
				"blocks %d, overlaps %d %d, in view %d %d, role texts %d", arg,
				st.el_circuit, label_counts().run or 0, label_counts().faint or 0,
				#placed_blocks(), n[1], n[2], n[3], n[4], roles))
	elseif cmd == "curves" then
		-- Each run as this floor's plan draws it, by its boxes' names: its
		-- labels' point and direction, the drawn line's points
		E.elec_overlay(function() end, function() end)
		local d, lines = doc(), {}
		local _, _, drawn = plan_paths()
		for id, pts in pairs(drawn) do
			local e, l, t = d.ents[id], label_at()[id] or {0, 0, 0, 0}, {}
			for _, p in ipairs(pts) do
				t[#t + 1] = string.format("%.1f %.1f", p[1], p[2])
			end
			lines[#lines + 1] = string.format("fp elec curves %s: %s-%s: label %.1f %.1f %.4f %.4f; pts %s",
					arg, el.box_name(d.ents, e.ints.a), el.box_name(d.ents, e.ints.b),
					l[1], l[2], l[3], l[4], table.concat(t, " "))
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info(l)
		end
	elseif cmd == "boardcut" then
		E.check_boardcut(arg)
	elseif cmd == "perf" then
		E.check_perf(arg)
	elseif cmd == "mboard" then
		E.check_mboard(arg)
	elseif cmd == "circlab" then
		E.check_circlab(arg)
	elseif cmd == "settings" then
		-- The View panel's settings, for a round trip
		-- (viewing: and the plan's own after "plan:", a viewer's own over them)
		local function line(st)
			local t = {}
			for _, f in ipairs({"el_sym", "el_text", "el_objects", "el_walls",
					"el_outline", "el_labels", "el_circuit"}) do
				t[#t + 1] = f .. "=" .. tostring(st[f])
			end
			return table.concat(t, " ")
		end
		log:info("fp elec settings " .. arg .. ": " .. line(settings()) ..
				(doc().can("edit") and "" or " plan: " .. line(doc().settings().ints)))
	elseif cmd == "site" then
		-- [FP_SETTINGS_TO_MODES] The plan's north and minute, and this
		-- client's Temporary minute (none: Saved)
		local p, t = doc().settings().ints, S.sun_temp
		log:info("fp elec site " .. arg .. ": north " .. tostring(p.north) .. " minute " ..
				tostring(p.minute) .. " temp " .. tostring(t and t.minute or "none"))
	elseif cmd == "notation" then
		-- Every run's label of its conductors, by its boxes' names
		local d, der, lines = doc(), E.elec_derived(), {}
		for id, r in pairs(der.runs) do
			local e = d.ents[id]
			lines[#lines + 1] = "fp elec notation: " .. el.box_name(d.ents, e.ints.a) ..
					"-" .. el.box_name(d.ents, e.ints.b) .. ": " .. el.items_short(r.items, der)
		end
		for _, g in ipairs(der.groups) do
			lines[#lines + 1] = "fp elec notation: group " .. g.letter .. ": " .. g.name
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info(l)
		end
	elseif cmd == "tool" then
		-- The tool, the selection, the tools' settings and which of the
		-- panels' texts are up
		local d, e, up = doc(), S.primary and doc().ents[S.primary], {}
		local marks = {{"New boxes:", "box tool"}, {"Click a box, the points", "run tool"},
			{"Click a wall to put a board", "board tool"},
			{"Click a switch box", "link tool"}, {"Add another like this", "add another"}}
		local function walk(u)
			-- (the sandbox hands back nil for a child of a type it has not)
			if not (u and u.visible) then
				return
			end
			for _, m in ipairs(marks) do
				if u:GetTypeName() == "Text" and u.text:find(m[1], 1, true) then
					up[#up + 1] = m[2]
				end
			end
			for k = 0, u:GetNumChildren() - 1 do
				walk(u:GetChild(k))
			end
		end
		walk(magic.ui.root)
		table.sort(up)
		-- A box or the tool's new ones: role surface outlet count gangs; a
		-- run or the tool's: circuit (its number) and route
		local function box(i)
			return string.format("%d %d %d %d %d", i.role, i.surface, i.outlet,
					i.count, i.gangs)
		end
		local function run(circuit, route)
			local c = d.ents[circuit or 0]
			return (c and c.ints.number or "-") .. " " .. route
		end
		local sel = "none"
		if e and e.type == "erun" then
			sel = "run " .. el.box_name(d.ents, e.ints.a) .. "-" ..
					el.box_name(d.ents, e.ints.b) .. " [" .. run(e.ints.circuit,
					e.ints.route) .. "]"
		elseif e then
			sel = el.box_name(d.ents, e.id) .. " [" .. box(e.ints) .. "]"
		end
		log:info(string.format("fp elec tool %s: %s, sel %s; panel %s; new box [%s] run [%s] code '%s'",
				arg, tostring(S.tool), sel, table.concat(up, ", "), box(S.elec),
				run(S.elec.circuit, S.elec.route), S.elec.code or ""))
		-- The run being drawn, from which box; the keep checkboxes
		local dr = S.elec.draw
		log:info(string.format("fp elec draw %s: %s, keep run %s box %s", arg,
				dr and (dr.chain and "chain from " or "from ") .. el.box_name(d.ents, dr.a) or "none",
				tostring(S.elec.keep_run), tostring(S.elec.keep_box)))
	elseif cmd == "texts" then
		-- The layer's line width and its line and triangle vertices; each
		-- label's text, a line's breaks as " / "
		E.elec_overlay(function() end, function() end)
		log:info(string.format("fp elec texts %s: lines %d px, %d line vertices, %d triangle vertices",
				arg, line_px(), lines_n() / 7, thick_n() / 12))
		-- ([FP_SYMBOLS_LAMPS_3PH] the floor's boxes with thick strokes)
		local n = {0, 0, 0}
		for _, b in ipairs(boxes_here()) do
			local i = b.e.ints
			local k = i.role == R.ceiling and 1 or i.role == R.wall_lamp and 2 or
					i.role == R.outlet and i.outlet == 2 and 3
			n[k or 4] = (n[k or 4] or 0) + 1
		end
		local t = {}
		for c = 0, labels_node():GetNumChildren() - 1 do
			t[#t + 1] = labels_node():GetChild(c):GetComponent("Text3D").text:gsub("\n", " / ")
		end
		table.sort(t)
		for _, l in ipairs(t) do
			log:info("fp elec texts " .. arg .. ": " .. l)
		end
		-- ([FP_EL_FILL_MOUNTING] and the fills' triangle vertices, a fan
		-- each, and the white strokes' over them, a quad each; collected
		-- last: the screen's labels made again on the next frame)
		local f = 0
		for _, l in ipairs(E.elec_collect(settings(), mm_per_px()).lines) do
			f = f + (type(l[9]) == "table" and 3 * (#l[9] - 2) or 0) +
					(l[5].r == 1 and l[5].g == 1 and l[5].b == 1 and 6 or 0)
		end
		log:info(string.format("fp elec thick boxes %s: ceiling %d, wall lamp %d, 3-phase %d, fill vertices %d",
				arg, n[1], n[2], n[3], f))
	elseif cmd == "labels" then
		-- The plan's label nodes, and how many of them are enabled
		local n, on = labels_node():GetNumChildren(), 0
		for k = 0, n - 1 do
			on = on + (labels_node():GetChild(k).enabled and 1 or 0)
		end
		log:info("fp elec labels " .. arg .. ": " .. on .. " of " .. n .. " enabled")
	elseif cmd == "wallset" then
		-- A field of the wall through x z: "wallset x z justify 1"
		local x, z, k, v = arg:match("^(%-?%d+) (%-?%d+) (%S+) (%-?%d+)$")
		local w = wall_near(tonumber(x), tonumber(z))
		if w then
			send({{op = "set", ent = {id = w, ints = {[k] = tonumber(v)}}}},
					done("wallset " .. arg))
		end
	elseif cmd == "palette" then
		-- A palette entry of a colour: "palette 202020 Dark"; with x z, on
		-- both faces of the wall through there too
		local rgb, name, x, z = arg:match("^(%x+) (%S+) ?(%-?%d*) ?(%-?%d*)$")
		local ph = doc().placeholder()
		local ops = {{op = "create", ent = {id = ph, type = "palette",
				ints = {base = tonumber(rgb, 16)}, strs = {name = name}}}}
		local w = x ~= "" and wall_near(tonumber(x), tonumber(z))
		if w then
			ops[2] = {op = "set", ent = {id = w, ints = {mat_left = ph, mat_right = ph}}}
		end
		send(ops, done("palette " .. name))
	elseif cmd == "boxint" then
		-- "boxint <box> <field>": a box's int field, by its name
		local name, f = arg:match("^(%S+) (%S+)$")
		for _, b in ipairs(doc().of_type("ebox")) do
			if b.strs.name == name then
				log:info("fp elec boxint " .. arg .. ": " .. tostring(b.ints[f]))
			end
		end
	elseif cmd == "boxes" then
		-- Every box's size and material fields and its drawn size, by name;
		-- what the 3D tooltip names
		local d, lines = doc(), {}
		for _, b in ipairs(d.of_type("ebox")) do
			local i, m = b.ints, d.ents[b.ints.mat]
			local w, h, dd = el.box_size(b)
			lines[#lines + 1] = string.format("%s h %d: size %d %d %d (%dx%dx%d), mat %s",
					el.box_name(d.ents, b.id), i.height, i.size_w, i.size_h, i.size_d,
					w, h, dd, m and m.strs.name or tostring(i.mat))
		end
		table.sort(lines)
		for _, l in ipairs(lines) do
			log:info("fp elec boxes " .. arg .. ": " .. l)
		end
		log:info("fp elec boxes " .. arg .. ": tooltip " .. tostring(boxes3d_tip()))
	elseif cmd == "rear" then
		-- [FP_ELEC_RUNS_3D_REAR] "rear <tag> <name>": the box's 3D label as
		-- this frame draws it, its middle's distance out of the face (less
		-- than 0: behind it) or none, its back's (its mounting box's) and
		-- the tooltip
		local tag, nm = arg:match("^(%S+) (.*)$")
		local d = doc()
		local r, u, eye = camera_frame()
		for _, a in ipairs(boxes3d_at()) do
			if el.box_name(d.ents, a.id) == nm then
				local function out(p)
					return (p.x - a.f.x) * a.n.x + (p.y - a.f.y) * a.n.y + (p.z - a.f.z) * a.n.z
				end
				local _, c = label_lines(a, r, u, eye)
				log:info(string.format("fp elec rear %s: label %s, back %.0f, tooltip %s", tag,
						c and string.format("%.0f", out(c)) or "none", out(a.bk),
						tostring(boxes3d_tip())))
			end
		end
	elseif cmd == "electrical" then
		-- The view on (1) or off (0), as its toolbar button does
		if S.electrical ~= (arg == "1") then
			E.elec_toggle()
		end
		log:info("fp elec electrical " .. arg)
	elseif cmd == "shown" then
		-- How many shown texts of the UI have this in them: "shown tag text"
		local tag, text = arg:match("^(%S+) (.*)$")
		local n = 0
		local function walk(u)
			if not (u and u.visible) then
				return
			end
			if u:GetTypeName() == "Text" and u.text:find(text, 1, true) then
				n = n + 1
			end
			for k = 0, u:GetNumChildren() - 1 do
				walk(u:GetChild(k))
			end
		end
		walk(magic.ui.root)
		log:info("fp elec shown " .. tag .. ": " .. text .. " = " .. n)
	elseif cmd == "windows" then
		log:info("fp elec windows: layouts " .. tostring(E.place.win ~= nil) ..
				", page " .. tostring(S.elec.page) ..
				", waste " .. settings().el_waste)
	end
end)
end
-- vim: set noet ts=4 sw=4:
