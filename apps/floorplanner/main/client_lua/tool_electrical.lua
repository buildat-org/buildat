-- Buildat: apps/floorplanner/main/client_lua/tool_electrical.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_ELECTRICAL] The Electrical view and its tools, over the editor's E
-- ([FP_EDITOR_MODULES]): the view (J) dims the building in the plan view
-- and draws the boxes, the board and the runs in IEC 60617 style
-- symbols, each named when pointed at; the tools place the board, place
-- boxes, draw runs and link what a switch controls; the properties panel
-- edits a box or a run and shows what electrical.lua derives for it; the
-- View panel's Lists tabs list and edit the circuits. In 3D the boxes are
-- cuboids of the building, Electrical on or off; the view puts their
-- symbols on them, and no runs.
return function(E)
local S, M, geom, magic, panel = E.S, E.M, E.geom, E.magic, E.panel
local send, refresh_panels, pick_surface, cursor_floor = E.send, E.refresh_panels,
		E.pick_surface, E.cursor_floor
local snap_radius, grid_step, mm_per_px, world_label = E.snap_radius, E.grid_step,
		E.mm_per_px, E.world_label
local settings, scene, top_materials, log, W = E.settings, E.scene, E.top_materials,
		E.log, E.W
local ok, err, el = buildat.run_script_file("main/electrical.lua")
if not ok or type(el) ~= "table" then
	error("floorplanner: could not load electrical.lua: " .. tostring(err))
end
E.electrical = el
local R = el.ROLE
-- The roles that go on a wall, never the ceiling
local WALL_ONLY = {[R.switch] = true, [R.outlet] = true, [R.board] = true,
	[R.thermostat] = true, [R.cabinet] = true, [R.wall_lamp] = true}
-- The roles whose symbol is a lamp point or a lamp ([FP_LAMP_SYM_CHOICE])
local LAMP_ROLES = {[R.ceiling] = true, [R.wall_lamp] = true}

S.electrical = false
-- What the Box tool puts in, the route the Run tool draws, the circuit it
-- draws for, the run being drawn, the switch and gang being linked
S.elec = {role = R.outlet, surface = 0, outlet = 0, count = 1, gangs = 1, place = 0, code = "",
	lamp_sym = 0, sensor = 0, signal = 0, mains = 0,
	size_w = 0, size_h = 0, size_d = 0, mat = 0, route = 2, circuit = nil, draw = nil, link = nil, gang = 1,
	-- ([FP_FRAMING_VIEW] a flush box's install size, framing.lua)
	install_w = 0, install_h = 0, install_d = 0,
	unchecked = 0,
	-- **Keep adding** (the user): the Run and Box tools' checkboxes, this
	-- client's: a thing placed keeps the tool, runs chained
	keep_run = buildat.storage_read("elec_keep_run") == "1",
	keep_box = buildat.storage_read("elec_keep_box") == "1"}
local ELEC_TOOLS = {"eboard", "ebox", "erun", "elink"}
local IS_ELEC_TOOL = {eboard = true, ebox = true, erun = true, elink = true}

local function doc()
	return E.doc
end

-- What the document says, derived again after each change to it
local gen, hooked, derived, derived_gen = 0, nil, nil, -1
-- (stale: the warnings seen before the user's next edit to be looked at
-- again, as another's change came, [FP_NOTICES])
local stale = true
local function hook()
	local d = doc()
	if hooked ~= d then
		hooked = d
		table.insert(d.listeners, 1, function()
			gen = gen + 1
			stale = stale or not d.own_change
		end)
		gen = gen + 1
	end
	return d
end
function E.elec_derived()
	local d = hook()
	if derived_gen ~= gen then
		derived, derived_gen = el.derive(d.ents, geom), gen
		-- ([FP_STRUCT_WALLS] and the walls' surfaces, tool_structure.lua)
		E.struct_warnings(derived.warnings)
	end
	-- ([FP_FRAMING_VIEW] the flush boxes on the framing, framing.lua; again
	-- after a drag or a key's move, which tell no listener; derived.fr the
	-- framing's change they were made for)
	if derived.fr ~= E.framing_stamp() then
		derived.fr = E.framing_stamp()
		E.framing_warnings(derived.warnings)
	end
	return derived
end

-- [FP_NOTICES] **Not now** (a warning's, in the Warnings list or its
-- toast): hidden, its marker and the warnings count too, until the thing
-- it is about changes (its fields then differ from those kept here); this
-- client's
-- simplified: for the session (not kept over a reload)
local hidden, hidden_n = {}, 0
-- (the circuit too, of a box's warning about one: one box's of two
-- circuits are two)
local function warn_key(wn)
	-- ([FP_STRUCT_WALLS] a wall's two faces' each their own)
	return wn.kind .. ":" .. wn.id .. ":" .. (wn.circuit or wn.face or "")
end
local function fields_of(e)
	local t = {}
	for _, part in ipairs({"ints", "strs", "lists"}) do
		for k, v in pairs(e and e[part] or {}) do
			t[#t + 1] = part .. "." .. k .. "=" .. (type(v) == "table" and
					table.concat(v, ",") or tostring(v))
		end
	end
	table.sort(t)
	return table.concat(t, ";")
end
function E.elec_hide(list, on)
	for _, wn in ipairs(list) do
		hidden[warn_key(wn)] = on ~= false and fields_of(doc().ents[wn.id]) or nil
		log:info("fp elec: " .. (on ~= false and "not now: " or "shown again: ") .. wn.text)
	end
	hidden_n = hidden_n + 1
	S.dirty = true
	refresh_panels()
end
function E.elec_hidden(wn)
	return hidden[warn_key(wn)] ~= nil
end
-- The warnings not hidden
local shown_key, shown_list
function E.elec_shown_warnings()
	local der = E.elec_derived()
	local key = gen .. ":" .. M.build_gen .. ":" .. hidden_n
	if key ~= shown_key then
		shown_key, shown_list = key, {}
		for _, wn in ipairs(der.warnings) do
			local k = warn_key(wn)
			if hidden[k] and hidden[k] ~= fields_of(doc().ents[wn.id]) then
				hidden[k] = nil
			end
			if not hidden[k] then
				shown_list[#shown_list + 1] = wn
			end
		end
	end
	return shown_list
end
-- **The warnings the user's edits brought** (their toast's, notices.lua):
-- those not there before them, nor hidden. seen: the warnings before the
-- user's next edit, looked at as it is sent (doc.before_send) when
-- another's change came since (stale), and after the user's edits are all
-- back (here, from notices.lua's tick); none derived for a plan without
-- boxes
-- simplified: another's change while an edit of the user's is in flight
-- makes that edit tell none (whose the new warnings are is not known)
local seen
local function warn_keys()
	local t = {}
	for _, wn in ipairs(E.elec_derived().warnings) do
		t[warn_key(wn)] = true
	end
	return t
end
local function seen_now()
	local d = hook()
	stale = false
	seen = (#d.of_type("ebox") > 0 or E.struct_any()) and warn_keys() or {}
end
function E.elec_before_send()
	if stale and not next(hook().pending) then
		seen_now()
	end
end
function E.elec_new_warnings()
	local d, before = hook(), not stale and seen
	local out = {}
	if before and (#d.of_type("ebox") > 0 or E.struct_any()) then
		for _, wn in ipairs(E.elec_shown_warnings()) do
			if not before[warn_key(wn)] then
				out[#out + 1] = wn
			end
		end
	end
	seen_now()
	return #out > 0 and out or nil
end

local function boards()
	local out = {}
	for _, b in ipairs(doc().of_type("ebox")) do
		if b.ints.role == R.board then
			out[#out + 1] = b
		end
	end
	return out
end

-- ([FP_MULTI_BOARD] by their boards' buildings by name, then the
-- boards' numbers)
function E.circuit_key(c)
	local d = doc()
	local b, rank = d.ents[c.ints.board], 0
	local g = el.building_of(d.ents, c.ints.board)
	if g then
		local seen = {}
		for _, x in ipairs(boards()) do
			local h = el.building_of(d.ents, x.id)
			if h < g and not seen[h] then
				seen[h], rank = true, rank + 1
			end
		end
	end
	return rank * 1e6 + (b and b.ints.number or 0) * 1000 + c.ints.number
end
local function circuits()
	local out = doc().of_type("circuit")
	table.sort(out, function(a, b)
		local ka, kb = E.circuit_key(a), E.circuit_key(b)
		if ka ~= kb then
			return ka < kb
		end
		return a.id < b.id
	end)
	return out
end

-- [FP_MULTI_BOARD] The circuit filter in effect: one circuit's gone
-- (deleted, or an import's old id) all
function E.el_filter()
	local f = settings().el_circuit
	local c = f > 999 and doc().ents[f - 1000]
	return f > 999 and not (c and c.type == "circuit") and 0 or f
end
-- ([FP_MULTI_BOARD] the PDF's Boards section's)
function E.elec_circuits()
	return circuits()
end
-- [FP_MULTI_BOARD] A circuit's label, "<board>.<circuit>" or its number
-- (in a drawing: its building named when not the drawn floor's own)
function E.clabel(c)
	local d = doc()
	local g = c and el.building_of(d.ents, c.ints.board)
	local l = d.ents[S.layout]
	return (g and l and g ~= l.strs.group and g .. " " or "") ..
			el.circuit_label(d.ents, c)
end

local function current_circuit()
	local c = S.elec.circuit and doc().ents[S.elec.circuit]
	if c and c.type == "circuit" then
		return c
	end
	c = circuits()[1]
	S.elec.circuit = c and c.id
	return c
end

-- **The View panel's circuit filter** (the user: "visibility of power or
-- data separately, or one circuit at a time"): all, power, data, sensor
-- ([FP_SENSORS]: -1 - its kind) or the
-- circuits numbered n (main.cpp's el_circuit; [FP_MULTI_BOARD] over
-- 1000 the one circuit of id n - 1000, by board and number)
local function circuit_shown(c)
	local f = E.el_filter()
	return f == 0 or c ~= nil and (f == -1 - c.ints.kind or c.ints.number == f or
			c.id + 1000 == f)
end
-- ([FP_ELEC_RUNS_3D_ROUTE] the tubes', elec_runs3d.lua)
E.el_circuit_shown = circuit_shown

-- The boxes the filter shows, by id: those on a shown circuit's run; one
-- on none counts as power, an RJ45 outlet as data, a sensor box as sensor
local function boxes_shown()
	local d, f, out, ran = doc(), E.el_filter(), {}, {}
	for id in pairs(E.elec_derived().runs) do
		local e = d.ents[id]
		local on = circuit_shown(d.ents[e.ints.circuit])
		for _, b in ipairs({e.ints.a, e.ints.b}) do
			ran[b], out[b] = true, out[b] or on
		end
	end
	for _, b in ipairs(d.of_type("ebox")) do
		if f == 0 then
			out[b.id] = true
		elseif not ran[b.id] then
			out[b.id] = f == (b.ints.role == R.outlet and b.ints.outlet == 1 and -2 or
					b.ints.role == R.sensor and -3 or -1)
		end
	end
	return out
end
-- ([FP_ELEC_RUNS_3D_ROUTE] the mounting boxes', elec_runs3d.lua)
E.el_boxes_shown = boxes_shown

-- (own: under its board's heading, its building not said)
local function circuit_text(c, own)
	return (own and el.circuit_label or el.circuit_ref)(doc().ents, c) .. ": " .. (c.strs.name ~= "" and c.strs.name or
			el.KINDS[c.ints.kind]) .. " (" .. (c.ints.kind ~= 0 and "" or c.ints.fuse .. " A, ") ..
			el.SECTIONS[c.ints.section] .. ")"
end
-- ([FP_PDF_TABLE_GROUPS] the PDF run table's subheadings)
E.circuit_text = circuit_text

-- What of a run is there already, as its name says it: " (existing)",
-- " (existing, +PE)" its new conductors, " (existing conduit)"
local function exist_text(r)
	if not r then
		return ""
	elseif r.exist then
		return " (existing)"
	end
	local t = {}
	for _, it in ipairs(r.partial and r.items or {}) do
		t[#t + 1] = not it.exist and "+" .. it.key or nil
	end
	return #t > 0 and " (existing, " .. table.concat(t, " ") .. ")" or
			r.conduit_exist and " (existing conduit)" or ""
end

-- A box or run (an entity, maybe one deleted) in a line ([FP_TOUCH_EDIT]'s
-- edit line): "Outlet box O1", "Run 31"
function E.elec_short(e)
	if e.type == "erun" then
		return "Run " .. e.id
	end
	return (el.ROLE_NAMES[e.ints.role] or "Box") .. " " ..
			(e.strs.name ~= "" and e.strs.name or e.id)
end

-- An outlet box's kind as its tooltip and the legend say it
local OUTLET_NAMES = {[0] = "earthed outlet (Schuko)", "data outlet (RJ45)",
	"3-phase outlet (5-pin)"}

-- A box's name as the tooltip and the panel say it: the standard name of
-- its symbol, what it holds, its own name
function E.elec_name(id)
	local d = doc()
	local e = d.ents[id]
	if not e then
		return "?"
	end
	if e.type == "erun" then
		local c = d.ents[e.ints.circuit]
		return "run " .. id .. " of circuit " .. E.clabel(c) ..
				", " .. el.box_name(d.ents, e.ints.a) .. " - " ..
				el.box_name(d.ents, e.ints.b) .. exist_text(E.elec_derived().runs[id])
	elseif e.type ~= "ebox" then
		return e.type .. " " .. id
	end
	local i = e.ints
	local t
	if i.role == R.outlet then
		t = OUTLET_NAMES[i.outlet] .. (i.count > 1 and " x" .. i.count or "")
	elseif i.role == R.switch then
		local b = E.elec_derived().boxes[id]
		t = "switch box, " .. (b and b.inserts or "")
	elseif i.role == R.thermostat then
		t = "thermostat"
	elseif i.role == R.cabinet then
		t = "automation cabinet, " .. i.gangs .. " contactor" .. (i.gangs > 1 and "s" or "") ..
				(i.mains == 1 and ", mains powered" or "")
	elseif i.role == R.ceiling then
		t = "lamp at a ceiling box"
	elseif i.role == R.wall_lamp then
		t = "lamp at a wall box"
	elseif i.role == R.board then
		t = "board, main fuse " .. i.fuse .. " A"
	elseif i.role == R.equipment then
		t = "equipment connection" .. ((e.strs.code or "") ~= "" and " " .. e.strs.code or "")
	elseif i.role == R.device then
		t = "device box"
	elseif i.role == R.sensor then
		t = el.sensor_text(i)
	else
		t = "junction box"
	end
	-- (and its label: [FP_BOX_LABEL])
	local own = (e.strs.label or "") ~= "" and el.box_name(d.ents, id) or e.strs.name
	return t .. (own ~= "" and " '" .. own .. "'" or "") ..
			(i.surface == 1 and ", surface" or ", flush") ..
			(i.wall == 0 and (i.place or 0) ~= 0 and ", " .. el.PLACES[i.place]:lower() or "") ..
			(i.exist == 1 and ", existing" or "")
end

-- A symbol's unit in mm: the View panel's, in plan mm; or the same on
-- every zoom in pixels, 16 (8 px was too small to read: the user)
local function sym_unit()
	local mm = settings().el_sym
	return mm > 0 and mm or 16 * mm_per_px()
end

-- **The layer's lines thicker as its symbols are drawn bigger** (the
-- user: 1 px at any zoom, faint at ~200 px a symbol): in pixels, a
-- symbol's width (2.5 units, an outlet's or a lamp's) over 80, rounded,
-- 1 to 4; so 1 px to 120 px a symbol, as before at the screen's 16 px a
-- unit. The runs, ticks and highlights the same.
-- simplified: whole pixels, so that a line is as thick along its length
local function line_px()
	return math.max(1, math.min(4, math.floor(2.5 * sym_unit() / mm_per_px() / 80 + 0.5)))
end

-- **A stack in the plan**: a column out from the wall into the room, the
-- lowest box nearest the wall as the wall folded down onto the floor
-- would have it, a leader from the wall's point to the column; its
-- symbols' origins this many units out
-- simplified: one pitch for every symbol, the tallest's (a two-way
-- switch's levers)
local STACK_LEAD, STACK_PITCH = 1, 3.5

-- The current layout's boxes, where the plan shows them: their symbol's
-- origin (x, z) and frame, u along the wall and v into the room (a
-- ceiling box: the plan's); (wx, wz) the box's point on the wall's face;
-- a stacked box's stack (lowest first) and its slot in it. An existing
-- box not, while the View panel hides those.
-- **Made once while what it reads is the same** (a frame asked for it 7
-- times, for plan_paths 4): the document (gen; build_gen for a move
-- shown before the server has it), the layout, the View panel's filters,
-- the symbols' and the pixels' size. A caller may add fields to its boxes
-- (build_lines), not change them. ([FP_EL_FILL_MOUNTING] circuit: the
-- circuit of all its runs, nil on several or none)
local here_key, here_cache, paths_cache
local function boxes_here()
	E.elec_derived()
	local st = settings()
	local key = gen .. ":" .. M.build_gen .. ":" .. tostring(S.layout) .. ":" ..
			st.el_exist .. ":" .. st.el_circuit .. ":" .. sym_unit() .. ":" .. mm_per_px() .. ":" ..
			tostring(st.el_cut)
	if key == here_key then
		return here_cache
	end
	here_key, paths_cache = key, nil
	local d, out = doc(), {}
	local walls = {}
	local hide = settings().el_exist == 2
	-- ([FP_EL_FILL_MOUNTING] each box's runs' circuit, false on several)
	local circ = {}
	for id in pairs(E.elec_derived().runs) do
		local i = d.ents[id].ints
		for _, b in ipairs({i.a, i.b}) do
			circ[b] = (circ[b] == nil or circ[b] == i.circuit) and i.circuit
		end
	end
	for _, b in ipairs(d.of_type("ebox")) do
		local i = b.ints
		if i.layout == S.layout and not (hide and i.exist == 1) then
			local x, z = el.box_xz(d.ents, b, geom)
			local ux, uz, vx, vz = 1, 0, 0, 1
			local f = i.wall ~= 0 and el.wall_line(d.ents, i.wall, geom)
			if f then
				ux, uz, vx, vz = f.ux, f.uz, -f.uz, f.ux
				if i.side == 1 then
					vx, vz = -vx, -vz
				end
			end
			local h = {id = b.id, e = b, x = x, z = z, wx = x, wz = z, ux = ux,
					uz = uz, vx = vx, vz = vz, wall = f and true,
					circuit = circ[b.id] and d.ents[circ[b.id]]}
			out[#out + 1] = h
			if f then
				local k = i.wall .. ":" .. i.side
				walls[k] = walls[k] or {}
				table.insert(walls[k], h)
			end
		end
	end
	local s = sym_unit()
	for _, l in pairs(walls) do
		table.sort(l, function(p, q)
			local a, b = p.e.ints.along, q.e.ints.along
			return a < b or a == b and p.id < q.id
		end)
		local i = 1
		while l[i] do
			local j = i
			while l[j + 1] and l[j + 1].e.ints.along - l[i].e.ints.along <= el.STACK_MM do
				j = j + 1
			end
			if j > i then
				local st = {}
				for k = i, j do
					st[#st + 1] = l[k]
				end
				table.sort(st, function(p, q)
					local a, b = p.e.ints.height, q.e.ints.height
					return a < b or a == b and p.id < q.id
				end)
				local f = st[1]
				for k, h in ipairs(st) do
					local o = (STACK_LEAD + (k - 1) * STACK_PITCH) * s
					h.wx, h.wz = f.wx, f.wz
					h.x, h.z = f.wx + f.vx * o, f.wz + f.vz * o
					-- (lead: its leader from the wall point drawn by it)
					h.stack, h.slot, h.lead = st, k, k == 1
				end
			end
			i = j + 1
		end
	end
	-- ([FP_PDF_OVERVIEW] a PDF's collect for ids alone, el_only: the others
	-- neither drawn nor in the way; stacked as with them, the stack's
	-- leader by its lowest box kept)
	local only = st.el_only
	if only then
		local all = out
		out = {}
		for _, h in ipairs(all) do
			out[#out + 1] = only[h.id] and h or nil
		end
		for _, h in ipairs(out) do
			for _, o in ipairs(h.stack or {}) do
				if only[o.id] then
					h.lead = o == h
					break
				end
			end
		end
	end
	here_cache = out
	return out
end

-- The direction along a wall a box's labels go: right, or up, on the
-- screen
local function label_u(ux, uz)
	if ux < -1e-6 or (math.abs(ux) <= 1e-6 and uz < 0) then
		return -ux, -uz
	end
	return ux, uz
end

-- The box whose symbol is at x, z (or reach mm off it), but skip's
local function box_at(x, z, skip, reach)
	if not x then
		return nil
	end
	-- Anywhere on its symbol: a wall box's reaches about 2 units into
	-- the room, a ceiling box's is round its point (a click on a switch's
	-- lever missed it, the room under it taken: the user), a ceiling
	-- lamp's (lamp_sym 1) to its dot's far side ([FP_EL_FILL_MOUNTING])
	local best, bd, s = nil, math.huge, sym_unit()
	local snap = snap_radius() * 1.5
	reach = reach or 0
	for _, b in ipairs(boxes_here()) do
		local o = b.wall and s or 0
		local dd = geom.len(b.x + b.vx * o - x, b.z + b.vz * o - z)
		local i = b.e.ints
		local r = b.wall and 2 or i.role == R.ceiling and i.lamp_sym == 1 and 1.8 or 1.3
		if b.id ~= skip and dd <= math.max(snap, r * s + reach) and
				dd < bd then
			best, bd = b, dd
		end
	end
	return best
end

-- An arc from a to b h deep at its middle (h > 0: to the left of a to b;
-- straight under 1 mm), n lines appended to out (a not, b last)
local function arc(out, a, b, h, n)
	local dx, dz = b[1] - a[1], b[2] - a[2]
	local l, ah = geom.len(dx, dz), math.abs(h)
	if ah < 1 or l == 0 then
		for i = 1, n - 1 do
			out[#out + 1] = {a[1] + dx * i / n, a[2] + dz * i / n}
		end
		out[#out + 1] = b
		return
	end
	-- (from the middle m: r (cos t - 1) toward the centre's other side
	-- and r sin t along the chord, t from -al to al)
	local ux, uz, s = dx / l, dz / l, h > 0 and 1 or -1
	local nx, nz = -uz * s, ux * s
	local r, al = (l * l / 4 + h * h) / (2 * ah), 2 * math.atan(ah / (l / 2))
	local mx, mz = (a[1] + b[1]) / 2 + nx * ah, (a[2] + b[2]) / 2 + nz * ah
	for i = 1, n - 1 do
		local t = (2 * i / n - 1) * al
		local c, sn = r * (math.cos(t) - 1), r * math.sin(t)
		out[#out + 1] = {mx + nx * c + ux * sn, mz + nz * c + uz * sn}
	end
	out[#out + 1] = b
end

-- **A run's shape, as the plan draws it** (the user: "each run has a bend
-- to it automatically when represented, which makes it easy to follow
-- where its ends are going", off another run, a wall line; then
-- [FP_RUN_HANDLE_SHAPES]: "a single handle ... should only alter the
-- run's arc radius and flip the arc on the other side", "two or more
-- handles, don't apply any arc, just run it straight through them, but
-- with some rounding (about 50 radius or so) at the handles"). No points:
-- one arc BOW of its chord deep, to the left as seen from the run's end
-- toward the board (rev: its b). One point: one arc as deep as the point
-- is off the chord, on its side, a half circle at most (a point far off
-- a short chord drew nearly a full circle). More: straight through
-- them, each corner a CORNER mm arc (smaller where a segment is too
-- short for two turns, or where its middle would be over CORNER_GAP off
-- the point). Drawn and picked only: the length is the points' path's
-- (one point dragged onto its arc's middle, elec_drag_update: short of
-- the arc's by 1 % at a 20 % deep arc, 10 % at a half circle; one off the
-- bisector, by the Run tool's click, or deeper than a half circle: its
-- path's, longer). The second table: each segment's piece's middle on
-- the line, where a point is added from; the third: each point's handle
-- (its arc's middle, else the point).
-- simplified: a bow 10 % of the chord, 600 mm at most, a corner 50 mm (its
-- middle 21 mm off the point at most: a right angle's 20.7), the
-- same at any zoom; 16 lines an arc, 32 an arc through a point, 6 a corner
local BOW, BOW_MAX, BOW_N, CORNER, CORNER_N, CORNER_GAP = 0.1, 600, 16, 50, 6, 21
local function bowed(pts, rev)
	local n, a, b = #pts, pts[1], pts[#pts]
	local out, mids, at = {a}, {}, {}
	if n < 2 then
		return out, mids, at
	elseif n == 2 then
		local h = math.min(BOW * geom.len(b[1] - a[1], b[2] - a[2]), BOW_MAX)
		arc(out, a, b, rev and -h or h, BOW_N)
		mids[1] = out[1 + BOW_N / 2]
	elseif n == 3 then
		local dx, dz, p = b[1] - a[1], b[2] - a[2], pts[2]
		local l = geom.len(dx, dz)
		local h = l > 0 and ((p[2] - a[2]) * dx - (p[1] - a[1]) * dz) / l or 0
		arc(out, a, b, math.max(-l / 2, math.min(l / 2, h)), 2 * BOW_N)
		mids[1], at[2], mids[2] = out[1 + BOW_N / 2], out[1 + BOW_N], out[1 + 3 * BOW_N / 2]
	else
		for k = 2, n - 1 do
			local p, c, q = pts[k - 1], pts[k], pts[k + 1]
			local ax, az, bx, bz = c[1] - p[1], c[2] - p[2], q[1] - c[1], q[2] - c[2]
			local la, lb = geom.len(ax, az), geom.len(bx, bz)
			local cr = la > 0 and lb > 0 and ax * bz - az * bx
			local turn = cr and math.atan2(math.abs(cr), ax * bx + az * bz)
			if turn and turn > 1e-3 then
				-- (from where the turn starts, s, round its centre o)
				-- (its middle at most CORNER_GAP off the point, t tan(turn / 4):
				-- a sharp turn's rounding missed the point by 500 mm)
				local tn = math.tan(turn / 2)
				local t = math.min(CORNER * tn, la / 2, lb / 2, CORNER_GAP / math.tan(turn / 4))
				local r, g, ux, uz = t / tn, cr > 0 and 1 or -1, ax / la, az / la
				local sx, sz = c[1] - ux * t, c[2] - uz * t
				local ox, oz = sx - uz * g * r, sz + ux * g * r
				local vx, vz = sx - ox, sz - oz
				for i = 0, CORNER_N do
					local th = g * turn * i / CORNER_N
					local co, si = math.cos(th), math.sin(th)
					out[#out + 1] = {ox + vx * co - vz * si, oz + vx * si + vz * co}
				end
			else
				out[#out + 1] = c
			end
			mids[k - 1], at[k] = {(p[1] + c[1]) / 2, (p[2] + c[2]) / 2}, c
		end
		local p = pts[n - 1]
		mids[n - 1] = {(p[1] + b[1]) / 2, (p[2] + b[2]) / 2}
		out[#out + 1] = b
	end
	return out, mids, at
end

-- Half way along a line (or f of the way): the point, the direction
-- there, the length
local function middle(pts, f)
	local total = 0
	for j = 2, #pts do
		total = total + geom.len(pts[j][1] - pts[j - 1][1], pts[j][2] - pts[j - 1][2])
	end
	local h = total * (f or 0.5)
	for j = 2, #pts do
		local p, q = pts[j - 1], pts[j]
		local l = geom.len(q[1] - p[1], q[2] - p[2])
		if l > 0 and (h <= l or j == #pts) then
			local f = math.min(h, l) / l
			return p[1] + (q[1] - p[1]) * f, p[2] + (q[2] - p[2]) * f,
					(q[1] - p[1]) / l, (q[2] - p[2]) / l, total
		end
		h = h - l
	end
	return pts[1][1], pts[1][2], 1, 0, total
end

-- [FP_RUN_END_AT_SYMBOL] **Where a line from a wall box's symbol toward
-- x, z leaves it**, h boxes_here's: from the symbol's middle to a board's
-- or a cabinet's rectangle (its middle, half width and half depth off the
-- wall in units: symbol's), else to a circle 1.3 units round it but not
-- behind the wall's face; whether x, z is in that shape; the middle
-- simplified: the circle whatever the other symbols (a 2-gang switch's
-- levers and a thermostat's corners reach past it)
local function sym_edge(h, x, z)
	local s, i = sym_unit(), h.e.ints
	local rc = i.role == R.board and {0.8, 2, 0.8} or i.role == R.cabinet and {1.2, 1.8, 1}
	-- ([FP_RUN_TO_JUNCTION] a junction box's disc: 0.6 round 0.8 off)
	local jb = i.role == R.junction
	local m = (rc and rc[1] or jb and 0.8 or 1) * s
	local cx, cz = h.x + h.vx * m, h.z + h.vz * m
	local dx, dz = x - cx, z - cz
	local l, t = geom.len(dx, dz), (jb and 0.6 or 1.3) * s
	local back = -(dx * h.vx + dz * h.vz)
	if rc then
		local du = math.abs(dx * h.ux + dz * h.uz)
		t = l * math.min(rc[2] * s / math.max(du, 1e-9), rc[3] * s / math.max(math.abs(back), 1e-9))
	elseif back > 0 then
		-- (toward the wall: to its face at most, the middle that far off it)
		t = math.min(t, ((cx - h.wx) * h.vx + (cz - h.wz) * h.vz) * l / back)
	end
	local r = l > t and t / l or 0
	return cx + dx * r, cz + dz * r, l <= t, cx, cz
end

-- **A run to a wall box ends at that box's symbol**, not at its wall
-- point (the user: which run goes to which box in a stack did not show;
-- [FP_RUN_END_AT_SYMBOL] a single wall box's too): the path p's end at a
-- (its first point) or b where its line toward the path's next point
-- leaves the symbol (sym_edge; both toward p's own points, so that a
-- run drawn either way ends the same; a straight run's toward a stacked
-- box's symbol's middle, not its stack's point on the wall); a and b
-- boxes_here's or nil. p itself when neither is on a wall (a ceiling or
-- floor box's symbol is at its point); when an end so falls in the other
-- box's symbol (two boxes that close), a single box's end at its wall
-- point, as before, a stacked one's kept. Drawing only: lengths are the
-- wall points'.
local function symbol_ends(p, a, b)
	if not (p and p[2] and (a and a.wall or b and b.wall)) then
		return p
	end
	local q, n = {}, #p
	for k, v in ipairs(p) do
		q[k] = v
	end
	local function toward(h, k)
		return n == 2 and h and h.stack and {select(4, sym_edge(h, 0, 0))} or p[k]
	end
	if a and a.wall then
		local t = toward(b, 2)
		local x, z = sym_edge(a, t[1], t[2])
		q[1] = {x, z}
	end
	if b and b.wall then
		local t = toward(a, n - 1)
		local x, z = sym_edge(b, t[1], t[2])
		q[n] = {x, z}
	end
	if a and a.wall and b and b.wall and (select(3, sym_edge(b, q[1][1], q[1][2])) or
			select(3, sym_edge(a, q[n][1], q[n][2]))) then
		q[1], q[n] = a.stack and q[1] or p[1], b.stack and q[n] or p[n]
	end
	return q
end

-- **Each run's path as this floor's plan draws it**: r.on's, but a run
-- within a stack, which has no length in the plan, beside the column from
-- one symbol to the other, on the side its boxes' labels are not; each
-- such run of a stack a lane further out. The second table: those runs'
-- direction away from the column. The third: the lines drawn, the others
-- bowed, a run to a wall box from its symbol (symbol_ends); the fourth:
-- the others' paths with those ends, unbowed; the fifth: which way each
-- of those is bowed through its own points (bowed's rev). Only the
-- circuits the filter shows (circuit_shown), so that the others are
-- neither drawn nor picked; nor a run all there already while the View
-- panel hides those.
-- **Twins** ([FP_ELEC_TWIN]; the user: two circuits' runs between the
-- same boxes drew as one curve in one colour): runs of the same two boxes
-- (either way round) on the same path share the first's (the lowest id's)
-- curve, each drawn a lane beside it, by circuit number, a line width
-- and a pixel apart, centred on the curve, so that they read as a double
-- (triple...) line. The sixth table: each such run's twins, {ids by
-- circuit number, pts = the shared curve}; their labels and ticks are
-- drawn once, along that curve (build_lines).
-- simplified: the lanes the screen's pixels apart (the lines made again
-- on a zoom while there are twins, emit_lines)
-- simplified: the lanes' labels may meet when a stack has several runs
local function lane(pts, o)
	local out = {}
	for k = 1, #pts do
		local p, q = pts[math.max(1, k - 1)], pts[math.min(#pts, k + 1)]
		local dx, dz = q[1] - p[1], q[2] - p[2]
		local l = geom.len(dx, dz)
		out[k] = l > 0 and {pts[k][1] - dz / l * o, pts[k][2] + dx / l * o} or pts[k]
	end
	return out
end

-- [FP_BOARD_RUN_CUT] **A main board's run drawn cut** (the View panel's
-- "Board runs cut", el_cut; the user: "a common convention for
-- decluttering the typical long initial run of each circuit";
-- [FP_BOARD_RUN_MARK] nothing at the board, the Finnish feed mark at the
-- far box): its curve pts from the board's end (rev: pts runs into the
-- board) as {the part not drawn, the mark's arrowhead (as export_pdf's
-- 1.15 by 0.47 units 3 times long, 1.2 times wide at a 1.2 unit circle,
-- with the circle), its circle (1.2 units across, or 1.5 times the text
-- size tm: a two-digit number in it), the leg to the far box (1.5
-- units past its symbol)}, s a symbol unit; nil under two marks long (drawn whole)
function E.board_cut_pieces(pts, rev, s, tm)
	local p, at = {}, {0}
	for k = 1, #pts do
		p[k] = pts[rev and #pts + 1 - k or k]
		at[k] = k > 1 and at[k - 1] + geom.len(p[k][1] - p[k - 1][1], p[k][2] - p[k - 1][2]) or 0
	end
	local c = math.max(1.2 * s, 1.5 * tm)
	-- simplified: the leg from 1.2 units off the box's point, a symbol's
	-- reach (a ceiling box's round, a wall box's into the room); its
	-- symbol's own outline would fit each kind
	local total, a, g = at[#p], 2.875 * c, 2.7 * s
	if total < 2 * (a + c + g) then
		return nil
	end
	local function point(v)
		for k = 2, #p do
			if at[k] >= v then
				local f = at[k] > at[k - 1] and (v - at[k - 1]) / (at[k] - at[k - 1]) or 0
				return {p[k - 1][1] + (p[k][1] - p[k - 1][1]) * f, p[k - 1][2] + (p[k][2] - p[k - 1][2]) * f}
			end
		end
		return p[#p]
	end
	local function part(a, b)
		local q = {point(a)}
		for k = 1, #p do
			q[#q + 1] = at[k] > a and at[k] < b and p[k] or nil
		end
		q[#q + 1] = point(b)
		return q
	end
	-- (and the circle's diameter and its middle on the curve: a bowed
	-- run's chord shorter)
	local m = total - a - c - g
	return {part(0, m), part(m, m + a), part(m + a, total - g), part(total - g, total), d = c,
		mid = point(m + a + c / 2)}
end

-- (made once as boxes_here is)
local function plan_paths()
	local listed = boxes_here()
	local c = paths_cache
	if c then
		return c[1], c[2], c[3], c[4], c[5], c[6], c[7]
	end
	local d, der, s = doc(), E.elec_derived(), sym_unit()
	local here = {}
	for _, b in ipairs(listed) do
		here[b.id] = b
	end
	local ids = {}
	local hide, only = settings().el_exist == 2, settings().el_only
	for id, r in pairs(der.runs) do
		if circuit_shown(d.ents[d.ents[id].ints.circuit]) and not (hide and r.exist) and
				(not only or only[id]) then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	local out, away, lanes, drawn, ends, revs, twins = {}, {}, {}, {}, {}, {}, {}
	local by_key, groups = {}, {}
	for _, id in ipairs(ids) do
		local r, e = der.runs[id], d.ents[id]
		local a, b = here[e.ints.a], here[e.ints.b]
		if r.stack and a and b and a.stack and a.stack == b.stack then
			local n = (lanes[a.stack] or 0) + 1
			lanes[a.stack] = n
			local ux, uz = label_u(a.ux, a.uz)
			local o = (2.8 + 1.2 * (n - 1)) * s
			local function at(m)
				return {m.x + m.vx * s - ux * o, m.z + m.vz * s - uz * o}
			end
			out[id], away[id] = {at(a), at(b)}, {-ux, -uz}
			drawn[id] = out[id]
		else
			out[id] = r.on[S.layout]
			-- Between two boxes on one face of a wall: into the room, not
			-- across the wall line (Desk 1-Desk 2 bowed into the wall)
			local rev, p = r.rev, out[id]
			if p and a and b and a.wall and b.wall and a.e.ints.wall == b.e.ints.wall and
					a.e.ints.side == b.e.ints.side then
				local dx, dz = p[#p][1] - p[1][1], p[#p][2] - p[1][2]
				rev = -dz * a.vx + dx * a.vz < 0
			end
			ends[id], revs[id] = symbol_ends(p, a, b), rev
			drawn[id] = p and bowed(ends[id], rev)
			if p then
				-- (the key: the boxes and the points, from the lower id's end)
				local q, t, back = ends[id], {}, e.ints.a > e.ints.b
				for k = 1, #q do
					local v = q[back and #q + 1 - k or k]
					t[k] = string.format("%.0f %.0f", v[1], v[2])
				end
				local key = math.min(e.ints.a, e.ints.b) .. ":" ..
						math.max(e.ints.a, e.ints.b) .. ":" .. table.concat(t, " ")
				local g = by_key[key]
				if g then
					-- its curve the first's, through its own points
					local first = g.ids[1]
					revs[id] = (e.ints.a == d.ents[first].ints.a) == (revs[first] == true)
					g.ids[#g.ids + 1] = id
				else
					by_key[key] = {ids = {id}, pts = drawn[id]}
					groups[#groups + 1] = by_key[key]
				end
			end
		end
	end
	-- (a line width and a pixel more between them: 1 px lines on a slant
	-- touched one another a pixel apart)
	local gap = (2 * line_px() + 1) * mm_per_px()
	for _, g in ipairs(groups) do
		local n = #g.ids
		if n > 1 then
			local function no(id)
				local c = d.ents[d.ents[id].ints.circuit]
				return c and c.ints.number or 0
			end
			table.sort(g.ids, function(x, y)
				return no(x) ~= no(y) and no(x) < no(y) or no(x) == no(y) and x < y
			end)
			for i, id in ipairs(g.ids) do
				drawn[id], twins[id] = lane(g.pts, (i - (n + 1) / 2) * gap), g
			end
		end
	end
	-- [FP_BOARD_RUN_CUT] (the seventh: each cut run's pieces, from the
	-- board's end; a stack's column runs, a riser's and the boards' own
	-- whole; twins each in its own lane)
	-- ([FP_BOARD_RUN_MARK] twins' marks lanes 2.4 units apart, or a
	-- circle and a line of text; their legs back to the box's point)
	local cuts, tm = {}, settings().el_text
	local wl = math.max(2.4 * s, math.max(1.2 * s, 1.5 * tm) + 1.2 * tm)
	for id, p in pairs(settings().el_cut ~= 0 and drawn or {}) do
		local e = d.ents[id]
		local a, b = here[e.ints.a], here[e.ints.b]
		local ab = a and a.e.ints.role == R.board
		local bb = b and b.e.ints.role == R.board
		if not away[id] and a and b and ab ~= bb then
			local m, g = ab and a or b, twins[id]
			for i, t in ipairs(g and g.ids or {}) do
				p = t == id and lane(g.pts, (i - (#g.ids + 1) / 2) * wl) or p
			end
			local rev = geom.len(p[#p][1] - m.x, p[#p][2] - m.z) < geom.len(p[1][1] - m.x, p[1][2] - m.z)
			local cp = E.board_cut_pieces(p, rev, s, tm)
			if cp and g then
				local q = g.pts[rev and 1 or #g.pts]
				cp[4] = {cp[4][1], {q[1], q[2]}}
			end
			cuts[id] = cp
		end
	end
	paths_cache = {out, away, drawn, ends, revs, twins, cuts}
	return out, away, drawn, ends, revs, twins, cuts
end

-- The run whose drawn line is at x, z
local function run_at(x, z)
	if not x then
		return nil
	end
	local best, bd = nil, snap_radius()
	local _, _, drawn, _, _, twins, cuts = plan_paths()
	-- ([FP_BOARD_RUN_MARK] a cut run by its mark: the leg, the arrowhead,
	-- the circle and the label's line; whole while selected)
	local function near(id, pts)
		for i = 2, #pts do
			local p, q = pts[i - 1], pts[i]
			local _, _, _, dd = geom.nearest_on_segment(x, z, p[1], p[2], q[1], q[2])
			if dd <= bd then
				best, bd = id, dd
			end
		end
	end
	for id, pts in pairs(drawn) do
		local cp = not S.sel[id] and cuts[id]
		near(id, cp and cp[4] or pts)
		if cp then
			local m = E.board_mark_at(cp, sym_unit(), settings().el_text)
			near(id, {m.base, m.tip})
			near(id, {{m.base[1] + m.nx, m.base[2] + m.nz}, {m.tip[1] + m.nx, m.tip[2] + m.nz}})
			-- (not over a box's symbol: the box's)
			local dd = math.max(0, geom.len(x - m.cx, z - m.cz) - m.r)
			if dd <= bd and not box_at(x, z) then
				best, bd = id, dd
			end
		end
	end
	-- Twins' lanes are pixels apart: the nearest, but with one of them
	-- selected the one after it, so that clicks go round them
	local g = best and twins[best]
	for i, id in ipairs(g and g.ids or {}) do
		if S.primary == id and S.sel[id] == "erun" then
			return g.ids[i % #g.ids + 1]
		end
	end
	return best
end

-- [FP_RUN_HANDLE_SHAPES] **The box a Run tool click takes**: on its
-- symbol, else within 100 mm of it (the user: "too easy to accidentally
-- add a handle very close to the target box"), but not the run's start
-- box that far, nor any box that far from a click on a run's line while
-- no run is drawn (it selects the run)
local function run_box_at(x, z)
	local dr = S.elec.draw
	local b = box_at(x, z)
	if b or not dr and run_at(x, z) then
		return b
	end
	return box_at(x, z, dr and dr.a, 100)
end

-- A run's handles: its points (pt, its index; a lone one on its arc's
-- middle), and the middle of each segment's piece of the curve (ins, the
-- index a point added there takes); pts its path as the plan draws it
-- (plan_paths' fourth), bowed rev's way (the fifth)
-- simplified: on the floor it was drawn on only, not a riser's other
local function handles(r, pts, rev)
	local out = {}
	local _, mids, at = bowed(pts or r.pts, rev)
	for k = 2, #r.pts - 1 do
		out[#out + 1] = {pt = k - 1, x = at[k][1], z = at[k][2]}
	end
	for j = 1, #r.pts - 1 do
		out[#out + 1] = {ins = j, x = mids[j][1], z = mids[j][2]}
	end
	return out
end

-- The selected run's handle at x, z
local function handle_at(x, z)
	local id = S.primary
	local r = S.sel[id] == "erun" and E.elec_derived().runs[id]
	local paths, _, _, ends, revs = plan_paths()
	if not (x and r and paths[id] == r.pts) then
		return nil
	end
	local best, bd = nil, snap_radius()
	for _, h in ipairs(handles(r, ends[id], revs[id])) do
		local dd = geom.len(h.x - x, h.z - z)
		if dd < bd then
			best, bd = h, dd
		end
	end
	return best and {kind = "erun", id = id, pt = best.pt, ins = best.ins}
end

-- A run's path as a point drag has it
local function drag_pts(dg)
	local out = {}
	for k, p in ipairs(E.elec_derived().runs[dg.run].pts) do
		out[k] = p
	end
	if dg.ins then
		table.insert(out, dg.ins + 1, {dg.x, dg.z})
	else
		out[dg.pt + 1] = {dg.x, dg.z}
	end
	return out
end

-- That path as drawn: a wall box's end at its symbol (symbol_ends);
-- its end boxes (boxes_here's)
local function drag_drawn(dg)
	local e, here = doc().ents[dg.run], {}
	for _, h in ipairs(boxes_here()) do
		here[h.id] = h
	end
	local ha, hb = here[e.ints.a], here[e.ints.b]
	return symbol_ends(drag_pts(dg), ha, hb), ha, hb
end

-- How far x, z is from point j of such a path q: from a wall box's end
-- anywhere in its symbol's shape (sym_edge's), 0 (symbol_ends puts the
-- end at the middle from within it: a drop there missed it), else from
-- where a line to it leaves the shape
local function drop_off(q, ha, hb, j, x, z)
	local h = j == 1 and ha or j == #q and hb
	if h and h.wall then
		local ex, ez, inside = sym_edge(h, x, z)
		return inside and 0 or geom.len(x - ex, z - ez)
	end
	return geom.len(x - q[j][1], z - q[j][2])
end

-- What a click of Select takes in the Electrical view: the selected run's
-- handle, a box, else a run
function E.elec_target()
	if not S.electrical then
		return nil
	elseif S.view ~= "2d" then
		-- [FP_ELEC_PICK_3D] In 3D and walking, the box whose cuboid the
		-- pointer's ray meets first, unless anything is nearer (whatever
		-- the filter: stairs or voxels in front hide it; then Select's own
		-- pick); not dragged there (editor.lua's M.fixed)
		-- ([FP_ELEC_RUNS_3D_REAR] the runs shown: its own wall, seen
		-- through, does not hide it from behind)
		local o, d = E.cursor_ray()
		local b, _, t = E.box_at_ray(o, d)
		local wl = b and E.runs3d_on() and doc().ents[b].ints.wall
		local s = b and pick_surface(nil, wl and function(k, id)
			return not (k == "wall" and id == wl)
		end)
		return b and not (s and s.t < t) and {kind = "ebox", id = b} or nil
	end
	local x, z = cursor_floor()
	local h = handle_at(x, z)
	if h then
		return h
	end
	local b = box_at(x, z)
	if b then
		return {kind = "ebox", id = b.id}
	end
	local r = run_at(x, z)
	return r and {kind = "erun", id = r} or x and E.elec_label_at(x, z)
end

-- [FP_LIGHTS_ELEC] [FP_ELEC_PICK_3D] **The boxes in 3D and walking**: the
-- view's layout's cuboids as rebuild.lua draws them, in inst_data's form
-- (mm, degrees) with their faces' normals (ny 0: on a wall), listed and
-- by id; made again when the plan or the build changed (as boxes3d's)
function E.ebox_solids()
	local d = hook()
	local key = gen .. ":" .. M.build_gen .. ":" .. tostring(S.view_layout)
	local c = E.ebox_cache
	if not (c and c.key == key) then
		c = {key = key, list = {}, by_id = {}}
		local ceil
		for _, b in ipairs(d.of_type("ebox")) do
			if b.ints.layout == S.view_layout then
				ceil = ceil or el.ceilings(d.ents)
				local s = el.box_solid(d.ents, b, geom, ceil)
				local it = {id = b.id, role = b.ints.role, gangs = b.ints.gangs or 1,
					x = s.x, y = s.y, z = s.z, hx = s.hx, hy = s.hy, hz = s.hz,
					yaw = s.yaw, pitch = 0, roll = 0, nx = s.nx, ny = s.ny, nz = s.nz}
				c.list[#c.list + 1], c.by_id[b.id] = it, it
			end
		end
		E.ebox_cache = c
	end
	return c
end

-- The box (of role, when given) the ray (o, d in world metres) meets
-- first, nearer than t when given; its gang: of two, the half the ray
-- meets, 1 the left one seen from the front; and how far along d. A wall
-- box only from in front of its wall's face: up against a wall the pick
-- looks through it ([FP_PICK_NEAR]), to the boxes on its far face;
-- [FP_ELEC_RUNS_3D_REAR] from behind too with the runs shown (the user:
-- "selectable from the rear, in the runs view modes")
function E.box_at_ray(o, d, t, role)
	local best, gang
	local rear = E.runs3d_on()
	for _, s in ipairs(E.ebox_solids().list) do
		local front = rear or s.ny ~= 0 or (o.x - W(s.x - s.nx * s.hz)) * s.nx +
				(o.z - W(s.z - s.nz * s.hz)) * s.nz > 0
		local bt = front and (not role or s.role == role) and M.ray_instance_box(s, o, d)
		if bt and (not t or bt < t) then
			-- Its right: the side of (d.z, -d.x)
			local hx, hz = o.x + d.x * bt - W(s.x), o.z + d.z * bt - W(s.z)
			t, best = bt, s.id
			gang = s.gangs > 1 and hx * d.z - hz * d.x > 0 and 2 or 1
		end
	end
	return best, gang, t
end

local function select(kind, id)
	S.sel, S.sel_face, S.primary = {[id] = kind}, {}, id
	refresh_panels()
end

-- **A tool's panel is its new things' settings, never a thing's** (a
-- tester: "when a thing has been placed, its tool deactivates, and the
-- properties panel is not the tool"): a tool picked starts with nothing
-- selected; a thing placed, or one a tool's click or drag takes, is
-- selected with Select's. Not a box or run placed while its tool's "Keep
-- adding" is ticked (keep_check): the tool stays, nothing selected.
local function use_tool(id)
	S.sel, S.sel_face, S.primary = {}, {}, nil
	E.set_tool(id)
end

local function take(kind, id)
	E.set_tool("select")
	select(kind, E.real_id(id))
end

local function height_for(role, layout, x, z)
	local st = settings()
	local h = ({[R.switch] = st.el_h_switch, [R.outlet] = st.el_h_outlet,
		[R.device] = st.el_h_device, [R.equipment] = st.el_h_equipment,
		[R.board] = st.el_h_board, [R.wall_lamp] = st.el_h_wall_lamp,
		-- simplified: a thermostat at a switch's height, a cabinet at the
		-- board's
		[R.thermostat] = st.el_h_switch, [R.cabinet] = st.el_h_board,
		[R.sensor] = st.el_h_sensor})[role]
	return h or el.ceiling_at(doc().ents, layout, x, z, geom) - st.el_h_junction
end

-- The boxes stacked at a wall's point, but skip
local function stack_at(layout, wall, side, along, skip)
	local out = {}
	for _, b in ipairs(doc().of_type("ebox")) do
		if b.id ~= skip and el.stacked(b, {ints = {layout = layout, wall = wall,
				side = side, along = along}}) then
			out[#out + 1] = b
		end
	end
	return out
end

-- A height in a stack: h, but 300 mm over its top if a box is at h
-- simplified: at h is within 100 mm of it, about a box's size
local function free_height(st, h)
	local top, taken = -math.huge, false
	for _, b in ipairs(st) do
		top = math.max(top, b.ints.height)
		taken = taken or math.abs(b.ints.height - h) < 100
	end
	return taken and top + 300 or h
end

-- Where on a wall the pointer is: the wall, along it, and its face
local function wall_point()
	local s = pick_surface(false, function(k) return k == "wall" end)
	local f = s and s.kind == "wall" and E.wall_frame(s.id)
	if not f then
		return nil
	end
	local along = geom.snap((s.x - f.ax) * f.ux + (s.z - f.az) * f.uz, grid_step())
	along = math.max(0, math.min(f.len, along))
	-- The face of the half the point is in: the wall's middle is (lo - ro)
	-- / 2 left of its line (pick.lua's 2D side is by the line, and a wall
	-- justified left or right is all on one side of it: a box went on one
	-- face whichever was clicked, a tester); a 3D hit on a face is on it
	local side = (s.x - f.ax) * f.nx + (s.z - f.az) * f.nz < (f.lo - f.ro) / 2 and
			1 or 0
	return {wall = s.id, along = math.floor(along + 0.5), side = side,
			x = f.ax + f.ux * along, z = f.az + f.uz * along}
end

local function done(what)
	return function(err)
		log:info("fp elec: " .. what .. (err == "" and " done" or ": " .. err))
	end
end

-- done, and the thing made or moved selected, its tool off (take)
local function placed(what, kind, id)
	return function(err)
		done(what)(err)
		if err == "" then
			take(kind, id)
		end
	end
end

-- **Dragged with Select**: a box along its wall, onto another wall as an
-- opening is, or on the ceiling; a run's point, or a new one from the
-- middle of a segment. editor.lua's drag calls these for its kind "elec".
function E.elec_drag(t)
	local e = doc().ents[t.id]
	if t.kind == "ebox" and e then
		local ints = {}
		for k, v in pairs(e.ints) do
			ints[k] = v
		end
		-- Its height off the stacks it may join (h), and how far into the
		-- room a stack draws its symbol (off)
		local off = 0
		for _, b in ipairs(boxes_here()) do
			if b.id == t.id then
				off = geom.len(b.x - b.wx, b.z - b.wz)
			end
		end
		return {kind = "elec", box = t.id, ints = ints, off = off,
				h = e.ints.wall ~= 0 and e.ints.height or nil}
	elseif t.kind == "erun" and e and (t.pt or t.ins) then
		return {kind = "elec", run = t.id, pt = t.pt, ins = t.ins}
	end
end

-- **A drag on a box with the Box or Board tool moves it**, as Select's
-- does (its release was a click that put a new box there: the user)
function E.elec_tool_drag()
	if not (S.electrical and S.view == "2d") then
		return nil
	end
	-- Where it was pressed, which a quick drag is already far from
	local mx, my = S.mx, S.my
	S.mx, S.my = S.press.mx, S.press.my
	local b = box_at(cursor_floor())
	S.mx, S.my = mx, my
	if b then
		take("ebox", b.id)
		return E.elec_drag({kind = "ebox", id = b.id})
	end
end

local function snapped_cursor()
	local x, z = cursor_floor()
	if x and not S.ctrl then
		x, z = geom.snap(x, grid_step()), geom.snap(z, grid_step())
	end
	return x and math.floor(x + 0.5), z and math.floor(z + 0.5)
end

function E.elec_drag_update(dg)
	if dg.run then
		dg.x, dg.z = snapped_cursor()
		-- [FP_RUN_HANDLE_SHAPES] A run's lone point onto its chord's
		-- bisector, its arc's middle: the arc's depth all a drag changes;
		-- not at an end, where a drop takes it away (elec_drag_end). The
		-- chord as drawn: a wall box's end at its symbol (symbol_ends).
		-- simplified: that end turned toward the cursor, not the point
		-- projected (a few mm on a 1.3 unit circle)
		if not (dg.x and #E.elec_derived().runs[dg.run].pts == (dg.ins and 2 or 3)) then
			return
		end
		local q, ha, hb = drag_drawn(dg)
		local a, b = q[1], q[#q]
		local dx, dz = b[1] - a[1], b[2] - a[2]
		if (dx ~= 0 or dz ~= 0) and math.min(drop_off(q, ha, hb, 1, dg.x, dg.z),
				drop_off(q, ha, hb, #q, dg.x, dg.z)) >= snap_radius() then
			local f = ((dg.x - (a[1] + b[1]) / 2) * dx + (dg.z - (a[2] + b[2]) / 2) * dz) /
					(dx * dx + dz * dz)
			dg.x, dg.z = math.floor(dg.x - dx * f + 0.5), math.floor(dg.z - dz * f + 0.5)
		end
		return
	end
	local i = dg.ints
	local x, z = cursor_floor()
	-- Onto another wall box's symbol: into its stack (a lamp's ceiling box
	-- not). A box on the ceiling dragged onto a wall goes on it, at its
	-- role's height (a lamp's ceiling box not); one dragged off its wall,
	-- but a switch's, an outlet's or the board's, goes on the ceiling.
	-- Crossing a wall, a box is on it until the pointer is past it.
	local onto = i.role ~= R.ceiling and box_at(x, z, dg.box)
	local wp0 = i.wall == 0 and i.role ~= R.ceiling and wall_point()
	if onto and onto.wall then
		local o = onto.e.ints
		i.wall, i.along, i.side = o.wall, o.along, o.side
	elseif wp0 then
		i.wall, i.along, i.side = wp0.wall, wp0.along, wp0.side
		dg.h = height_for(i.role, i.layout, wp0.x, wp0.z)
	elseif i.wall == 0 then
		local sx, sz = snapped_cursor()
		if sx then
			i.x, i.z = sx, sz
		end
		return
	else
		local wp = wall_point()
		local f = el.wall_line(doc().ents, i.wall, geom)
		if wp and wp.wall ~= i.wall then
			i.wall, i.along, i.side = wp.wall, wp.along, wp.side
		elseif f and x and not wp and math.abs((x - f.ax) * f.uz - (z - f.az) * f.ux) >
				3 * sym_unit() + dg.off and not WALL_ONLY[i.role] then
			i.wall, i.side, i.x, i.z = 0, 0, snapped_cursor()
			return
		elseif f and x then
			local along = geom.snap((x - f.ax) * f.ux + (z - f.az) * f.uz, grid_step())
			i.along = math.floor(math.max(0, math.min(f.len, along)) + 0.5)
		end
	end
	-- **In a stack where it is**: at the stack's point, at a height none
	-- of it has; out of one, at its own height again. Dragged along the
	-- wall a stacked box leaves its stack, alone.
	local st = stack_at(i.layout, i.wall, i.side, i.along, dg.box)
	dg.h = dg.h or height_for(i.role, i.layout, el.box_xz(doc().ents, {ints = i}, geom))
	i.height = free_height(st, dg.h)
	if st[1] then
		i.along = st[1].ints.along
	end
end

function E.elec_drag_end(dg)
	local d = doc()
	if dg.box then
		local e, i = d.ents[dg.box], dg.ints
		if e and (i.wall ~= e.ints.wall or i.along ~= e.ints.along or
				i.side ~= e.ints.side or i.x ~= e.ints.x or i.z ~= e.ints.z or
				i.wall ~= 0 and i.height ~= e.ints.height) then
			send({{op = "set", ent = {id = dg.box, ints = i.wall ~= 0 and
					{wall = i.wall, along = i.along, side = i.side,
						height = i.height, place = 0} or
					{wall = 0, side = 0, x = i.x, z = i.z}}}}, done("box moved"))
		end
		return
	end
	if not (d.ents[dg.run] and E.elec_derived().runs[dg.run] and dg.x) then
		return
	end
	-- A point dropped on its neighbour goes; one added there is none (an
	-- end at a wall box's symbol, as drawn: elec_drag_update's)
	local pts = drag_pts(dg)
	local q, ha, hb = drag_drawn(dg)
	local k = dg.ins and dg.ins + 1 or dg.pt + 1
	for _, j in ipairs({k - 1, k + 1}) do
		if drop_off(q, ha, hb, j, dg.x, dg.z) < snap_radius() then
			if dg.ins then
				return
			end
			table.remove(pts, k)
			break
		end
	end
	E.elec_send_pts(dg.run, pts)
end

function E.elec_send_pts(id, pts)
	local l = {}
	for j = 2, #pts - 1 do
		l[#l + 1] = math.floor(pts[j][1] + 0.5)
		l[#l + 1] = math.floor(pts[j][2] + 0.5)
	end
	send({{op = "set", ent = {id = id, lists = {pts = l}}}}, done("run points"))
end

-- [FP_BEND_REMOVE] **A run's bend point removed** (user): the one a drag
-- (dg) has, a + handle's none; else the selected run's the pointer is on
-- (a right click). True when there was one.
function E.elec_bend_remove(dg)
	local t = dg or E.elec_target() or {}
	local r = t.pt and E.elec_derived().runs[t.run or t.id]
	if not r then
		return false
	end
	local pts = {unpack(r.pts)}
	table.remove(pts, t.pt + 1)
	E.elec_send_pts(t.run or t.id, pts)
	return true
end

-- **The movement keys move the selected boxes** (a tester), as they move
-- the rest (editor.lua's M.move_selection): a wall box a step along its
-- wall, a key within 60 degrees of it; a ceiling box in x and z. A run
-- not: its points are dragged, never selected.
-- simplified: a stacked box steps out of its stack alone, and one stepped
-- into a stack keeps its height, taken or not (a drag finds a free one)
function E.elec_key_move(dx, dz)
	local d, ops, g = doc(), {}, math.abs(dx) + math.abs(dz)
	for id, kind in pairs(S.sel) do
		local e = kind == "ebox" and d.ents[id]
		local i = e and e.ints
		local f = i and i.wall ~= 0 and el.wall_line(d.ents, i.wall, geom)
		local a = f and dx * f.ux + dz * f.uz
		if f and math.abs(a) >= g / 2 then
			local along = math.max(0, math.min(math.floor(f.len),
					i.along + (a > 0 and g or -g)))
			ops[#ops + 1] = {op = "set", ent = {id = id, ints = {along = along}}}
		elseif e and i.wall == 0 then
			ops[#ops + 1] = {op = "set", ent = {id = id, ints = {x = i.x + dx,
					z = i.z + dz}}}
		end
	end
	if not ops[1] then
		return false
	end
	-- Into the replica at once: the next press starts from it. Nobody is
	-- told (doc.apply_sets), so the layer is told here: it drew the box
	-- where it was until the next change.
	send(ops, done("box keyed"), true)
	gen = gen + 1
	return true
end

-- A new box: on the wall under the pointer, else on the ceiling there;
-- onto, a wall box's place in the plan, into its stack. One at a stack's
-- point joins it, at its role's height or over the stack's top.
local function add_box(fields, at_wall_only, onto)
	local wp = onto and {wall = onto.e.ints.wall, along = onto.e.ints.along,
			side = onto.e.ints.side, x = onto.wx, z = onto.wz} or wall_point()
	local ints = {}
	for k, v in pairs(fields) do
		ints[k] = v
	end
	if wp then
		local st = stack_at(S.layout, wp.wall, wp.side, wp.along)
		ints.wall, ints.along, ints.side = wp.wall, st[1] and st[1].ints.along or
				wp.along, wp.side
		ints.height = free_height(st, height_for(ints.role, S.layout, wp.x, wp.z))
		ints.place = nil
	elseif at_wall_only then
		doc().notice("A board goes on a wall: click one", "error")
		return
	elseif WALL_ONLY[fields.role] then
		-- (a click beside the wall put one on the ceiling: the user)
		doc().notice((fields.role == R.cabinet and "An " or "A ") ..
				el.ROLE_NAMES[fields.role]:lower() .. " goes on a wall: click one", "error")
		return
	else
		local x, z = cursor_floor()
		if not x then
			return
		end
		ints.x = math.floor(geom.snap(x, grid_step()) + 0.5)
		ints.z = math.floor(geom.snap(z, grid_step()) + 0.5)
	end
	ints.layout = S.layout
	return ints
end

E.tools.eboard = {
	label = "Board",
	press = function()
		local b = box_at(cursor_floor())
		if b then
			return take("ebox", b.id)
		end
		local ints = add_box({role = R.board, surface = 1, fuse = 25}, true)
		if not ints then
			return
		end
		-- [FP_MULTI_BOARD] Each click a new board, the next free number
		local n = 0
		for _, b in ipairs(boards()) do
			n = math.max(n, b.ints.number)
		end
		ints.number = n + 1
		local ph = doc().placeholder()
		send({{op = "create", ent = {id = ph, type = "ebox", ints = ints,
				strs = {name = n == 0 and "Main board" or "Board " .. n + 1}}}},
				placed("board placed", "ebox", ph))
	end,
	guide = function(g, hl)
		-- ([FP_TOUCH_NO_HOVER_GUIDE] a touchscreen's standing instruction, its
		-- pointer being where a finger last was)
		g.note = S.touch and "Tap a wall to put a board on" or nil
		local b = box_at(cursor_floor())
		if b then
			hl({kind = "ebox", id = b.id})
			g.left = "select " .. E.elec_name(b.id)
			return
		end
		local wp = wall_point()
		if wp then
			hl({kind = "point", x = wp.x, z = wp.z, col = E.PLACE})
		end
		g.left = wp and ("put a board on wall " .. wp.wall .. ", " .. wp.along ..
				" mm along it") or "click a wall to put a board on"
	end,
}

E.tools.ebox = {
	label = "Box",
	-- A click on a wall box's symbol adds to its stack (a ceiling box's
	-- selects it)
	press = function()
		local b = box_at(cursor_floor())
		if b and not b.wall then
			return take("ebox", b.id)
		end
		local e = S.elec
		local ints = add_box({role = e.role, surface = e.surface,
				outlet = e.outlet, count = e.outlet == 2 and 1 or e.count, gangs = math.min(e.gangs,
				el.CONTROLLERS[e.role] and el.CONTROLLERS[e.role].max or e.gangs), size_w = e.size_w,
				size_h = e.size_h, size_d = e.size_d, mat = e.mat, place = e.place,
				install_w = e.install_w, install_h = e.install_h, install_d = e.install_d,
				lamp_sym = LAMP_ROLES[e.role] and e.lamp_sym or 0, sensor = e.sensor, signal = e.signal,
				mains = e.role == R.cabinet and e.mains or 0}, false, b)
		if ints then
			-- [FP_LIGHTS_ELEC] A ceiling box put under a lamp links it, and
			-- goes to its middle; a group's lamps all ([FP_LAMP_BOXES]); a
			-- wall lamp box put at a lamp's foot links it, staying put
			-- ([FP_SYMBOLS_LAMPS_3PH]): the foot on the box's side of its wall,
			-- 150 mm or nearer to a point 100 mm out from the box's face (a
			-- lamp on a partition's other face 200 mm or more from it)
			local wl = ints.role == R.wall_lamp
			local lamps, seen, cx, cz = {}, {}, cursor_floor()
			local nx, nz, fx, fz = 0, 0, cx, cz
			local f = wl and el.wall_line(doc().ents, ints.wall, geom)
			if f then
				fx, fz = el.box_xz(doc().ents, {ints = ints}, geom)
				nx, nz = ints.side == 0 and -f.uz or f.uz, ints.side == 0 and f.ux or -f.ux
				cx, cz = fx + nx * 100, fz + nz * 100
			end
			local function at(foot, it)
				if wl and (it.x - fx) * nx + (it.z - fz) * nz <= 0 then
					return false
				end
				if geom.point_in_polygon(cx, cz, foot) then
					return true
				end
				for k = 1, wl and #foot or 0 do
					local p, q = foot[k], foot[k % #foot + 1]
					local _, _, _, dist = geom.nearest_on_segment(cx, cz, p[1], p[2], q[1], q[2])
					if dist <= 150 then
						return true
					end
				end
				return false
			end
			for id, it in pairs((ints.role == R.ceiling and not ints.wall or wl) and
					E.inst_data or {}) do
				if E.is_lamp(id) and doc().ents[id].ints.layout == ints.layout and at(it.foot, it) then
					for _, l in ipairs(E.lamps_of(id)) do
						if not seen[l] then
							seen[l] = true
							lamps[#lamps + 1] = l
						end
					end
					if not wl then
						ints.x, ints.z = math.floor(it.x + 0.5), math.floor(it.z + 0.5)
					end
				end
			end
			local ph = doc().placeholder()
			send({{op = "create", ent = {id = ph, type = "ebox", ints = ints,
					strs = {code = e.role == R.equipment and e.code or ""},
					lists = {lamps = lamps}}}},
					e.keep_box and done("box placed") or placed("box placed", "ebox", ph))
		end
	end,
	guide = function(g, hl)
		local x, z = cursor_floor()
		local b = box_at(x, z)
		if b and not b.wall then
			hl({kind = "ebox", id = b.id})
			g.left = "select " .. E.elec_name(b.id)
			return
		end
		local wp = b and {wall = b.e.ints.wall, along = b.e.ints.along,
				side = b.e.ints.side} or wall_point()
		-- (add_box's: into the stack, on the wall, else on the ceiling)
		if b then
			hl({kind = "ebox", id = b.id, col = E.PLACE})
		elseif wp then
			hl({kind = "point", x = wp.x, z = wp.z, col = E.PLACE})
		elseif x and not WALL_ONLY[S.elec.role] then
			hl({kind = "point", x = geom.snap(x, grid_step()), z = geom.snap(z, grid_step()),
					col = E.PLACE})
		end
		local what = el.ROLE_NAMES[S.elec.role]:lower() ..
				(S.elec.surface == 1 and ", surface" or ", flush")
		g.left = wp and "put a " .. what .. (stack_at(S.layout, wp.wall, wp.side,
				wp.along)[1] and " in the stack" or "") .. " on wall " .. wp.wall or
				"put a " .. what .. " " .. el.PLACES[S.elec.place]:lower() .. " here"
	end,
}

E.tools.erun = {
	label = "Run",
	-- (Unchecked too: on only for runs drawn before the tool is left)
	clear = function()
		S.elec.draw, S.elec.unchecked = nil, 0
	end,
	escape = function()
		if S.elec.draw then
			S.elec.draw = nil
			return true
		end
	end,
	press = function()
		local x, z = cursor_floor()
		local b = run_box_at(x, z)
		local dr = S.elec.draw
		if not dr then
			if not b then
				local r = run_at(x, z)
				if r then
					take("erun", r)
				end
				return
			end
			if not current_circuit() then
				doc().notice("No circuit to draw for: add one in the Circuits tab", "error")
				return
			end
			S.elec.draw = {a = b.id, layout = S.layout, pts = {}}
		elseif b and b.id ~= dr.a then
			local pts = {}
			for _, p in ipairs(dr.pts) do
				pts[#pts + 1] = p[1]
				pts[#pts + 1] = p[2]
			end
			-- Within a stack: up the wall, in its cavity if it has one
			local route, a = S.elec.route, doc().ents[dr.a]
			if #pts == 0 and a and el.stacked(a, b.e) then
				local w = doc().ents[b.e.ints.wall]
				route = w and w.ints.cavity == 1 and 0 or 3
			end
			local keep, c = S.elec.keep_run, current_circuit()
			local function add(del)
				local ph = doc().placeholder()
				local ops = del and {{op = "delete", ent = {id = del}}} or {}
				ops[#ops + 1] = {op = "create", ent = {id = ph, type = "erun",
						ints = {circuit = c.id, a = dr.a, b = b.id,
						route = route, unchecked = S.elec.unchecked}, lists = {pts = pts}}}
				send(ops, keep and done("run drawn") or placed("run drawn", "erun", ph))
			end
			-- [FP_ELEC_LOOP_ASK] A loop in a power circuit (main.cpp refuses
			-- it): asked which run on it goes, a button each; none, nothing,
			-- Enter's too
			-- simplified: the first 6 from the new run's end; a longer loop's
			-- others deleted by hand first
			local loop = c.ints.kind ~= 1 and S.elec.unchecked == 0 and
					el.loop_path(doc().ents, c.id, dr.a, b.id)
			if loop then
				local ents, one, buttons = doc().ents, #loop == 1, {}
				local function name(id)
					return el.box_name(ents, id)
				end
				for i = 1, math.min(#loop, 6) do
					local r = ents[loop[i]]
					buttons[i] = {one and "Delete the other run" or "Delete the run " ..
							name(r.ints.a) .. " - " .. name(r.ints.b),
							function() add(loop[i]) end}
				end
				buttons[#buttons + 1] = {"Don't add", function() end}
				M.ask("The run " .. name(dr.a) .. " - " .. name(b.id) ..
						" would make a loop in circuit " .. E.clabel(c),
						{"A circuit's runs are a tree: " .. (one and "there is a run " ..
						"between these boxes already" or #loop .. " runs join these " ..
						"boxes already") .. "."}, buttons, #buttons)
			else
				add()
			end
			-- Kept, chained: the next from the box this one ends at
			S.elec.draw = keep and {a = b.id, layout = S.layout, pts = {}, chain = true} or nil
		elseif b then
			-- (its start box's symbol: said, not silently nothing)
			doc().notice((dr.chain and "The chain is at " or "The run starts at ") ..
					E.elec_name(b.id) .. (dr.chain and ": click another box, or off " ..
					"its symbol to end the chain" or ": click another box, or off its " ..
					"symbol for a point"), "error")
		elseif not b and x and dr.chain then
			-- (the chain's end, the tool kept)
			S.elec.draw = nil
		elseif not b and x then
			if S.layout ~= dr.layout then
				doc().notice("A riser: click a box on this floor to end it", "error")
				return
			end
			local px = S.ctrl and x or geom.snap(x, grid_step())
			local pz = S.ctrl and z or geom.snap(z, grid_step())
			dr.pts[#dr.pts + 1] = {math.floor(px + 0.5), math.floor(pz + 0.5)}
		end
	end,
	guide = function(g, hl)
		local x, z = cursor_floor()
		local b = run_box_at(x, z)
		local dr = S.elec.draw
		local c = current_circuit()
		local r = not dr and not b and run_at(x, z)
		if b and b.id ~= (dr and dr.a) and (dr or c) then
			hl({kind = "ebox", id = b.id, col = E.PLACE})
		elseif r then
			hl({kind = "erun", id = r})
		end
		-- ([FP_TOUCH_NO_HOVER_GUIDE] a touchscreen's standing instruction, its
		-- pointer being where a finger last was)
		g.note = S.touch and not dr and "Tap a box or the board to start a run" or nil
		if r then
			g.left = "select " .. E.elec_name(r)
		elseif not dr then
			g.left = b and "start a run of circuit " .. (c and E.clabel(c) or
					"(none)") .. " at " .. E.elec_name(b.id) or
					"click a box or the board to start a run"
		elseif dr.chain then
			g.left = b and (b.id ~= dr.a and "run on to " .. E.elec_name(b.id) or
					"the chain is at " .. E.elec_name(b.id)) or "click: end the chain"
			g.note = "Esc: end the chain"
		else
			local px, pz = snapped_cursor()
			if not b and px and S.layout == dr.layout then
				hl({kind = "point", x = px, z = pz, col = E.PLACE})
			end
			g.left = b and (b.id ~= dr.a and "end the run at " .. E.elec_name(b.id) or
					"click another box to end the run") or S.layout ~= dr.layout and
					"click a box on this floor to end the riser" or "a point of the run here"
			g.note = (S.touch and S.layout ~= dr.layout and
					"Tap a box on this floor to end the riser; " or "") ..
					"Esc: give the run up; another floor: a riser"
		end
	end,
}

E.tools.elink = {
	label = "Controls",
	clear = function()
		S.elec.link = nil
	end,
	escape = function()
		if S.elec.link then
			S.elec.link = nil
			refresh_panels()
			return true
		end
	end,
	press = function()
		local b = box_at(cursor_floor())
		if not b then
			return
		end
		local sw = S.elec.link and doc().ents[S.elec.link]
		if el.CONTROLLERS[b.e.ints.role] and (not sw or b.id ~= sw.id) then
			S.elec.link = b.id
			S.elec.gang = math.min(S.elec.gang, el.outputs(b.e))
			return select("ebox", b.id)
		end
		if not sw then
			doc().notice("Click a switch box, a thermostat or a cabinet first", "error")
			return
		end
		if not el.is_load(b.e) then
			doc().notice("An output controls loads: outlets, devices, " ..
					"lamp and equipment boxes", "error")
			return
		end
		local field = "controls" .. S.elec.gang
		local l, found = {}, false
		for _, v in ipairs(sw.lists[field]) do
			if v == b.id then
				found = true
			else
				l[#l + 1] = v
			end
		end
		if not found then
			l[#l + 1] = b.id
		end
		send({{op = "set", ent = {id = sw.id, lists = {[field] = l}}}},
				done(found and "unlinked" or "linked"))
	end,
	guide = function(g, hl)
		local b = box_at(cursor_floor())
		local sw = S.elec.link
		local k = sw and doc().ents[sw] and el.CONTROLLERS[doc().ents[sw].ints.role]
		local out = k and k.output .. " " .. S.elec.gang
		-- (press's: a controller selected, a load linked)
		if b and el.CONTROLLERS[b.e.ints.role] and b.id ~= sw then
			hl({kind = "ebox", id = b.id})
		elseif b and k and el.is_load(b.e) then
			hl({kind = "ebox", id = b.id, col = E.PLACE})
		end
		if not k then
			g.left = "click a switch box, a thermostat or a cabinet to link what it controls"
		elseif b and el.is_load(b.e) then
			g.left = "link or unlink " .. E.elec_name(b.id) .. " to " .. out ..
					" of " .. E.elec_name(sw)
		else
			g.left = "click the loads " .. out .. " controls"
		end
		-- ([FP_TOUCH_NO_HOVER_GUIDE] a touchscreen's standing instruction, its
		-- pointer being where a finger last was)
		g.note = (S.touch and (k and "Tap the loads " .. out .. " controls; " or
				"Tap a switch box, a thermostat or a cabinet to link what it controls; ") or
				"") .. "Esc: done linking"
	end,
}

-- The toolbar's part while the view is on: its tools (the mode dropdown
-- before them, editor.lua's; the Lists pages are the View panel's tabs,
-- [FP_ELEC_NO_LISTS])
function E.elec_toolbar(add)
	if not S.electrical then
		return
	end
	if doc().can("edit") then
		for _, id in ipairs(ELEC_TOOLS) do
			-- Picked again with something selected: its panel, not off
			-- (a tester pressed Run several times to get to draw one)
			add(E.tools[id].label, nil, function()
				if S.tool == id and not next(S.sel) then
					E.set_tool(id, true)
				else
					use_tool(id)
				end
			end, S.tool == id)
		end
	end
end

-- Between plans: off, as the panels are
function E.elec_suspend()
	S.ext_back = nil
	S.electrical, S.mode, S.elec.draw, S.elec.link = false, "floor", nil, nil
	E.elec_overlay()
end

-- [FP_MODE_DROPDOWN] The toolbar's mode, S.mode: Floor, Electrical,
-- Exterior or Structure ([FP_STRUCT_WALLS]); S.electrical is Electrical's, set with it. J toggles Floor and
-- Electrical (from Exterior, Electrical).
S.mode = "floor"
E.MODES = {{"Floor", "floor"}, {"Electrical", "electrical"}, {"Exterior", "exterior"},
	{"Structure", "structure"}}
function E.elec_toggle()
	E.set_mode(S.electrical and "floor" or "electrical")
end

function E.set_mode(m)
	local was = S.electrical
	if S.mode == "exterior" and m ~= "exterior" then
		E.exterior_left()
	end
	S.mode, S.electrical = m, m == "electrical"
	log:info("fp design mode: " .. m)
	-- [FP_NODES_SHOWN] Select's filter the mode's: what it does not pick
	-- lets go
	local on = {}
	for _, k in ipairs(M.SEL_KINDS) do
		on[#on + 1] = M.sel_filter()[k[1]] and k[1] or nil
	end
	log:info("fp select filter (" .. m .. "): " .. table.concat(on, " "))
	if S.electrical ~= was then
		log:info("Electrical view " .. (S.electrical and "on" or "off"))
		-- (M.palette_scroll another palette's: E.elec_view_fit)
		E.elec_scroll_for = nil
	end
	-- kept on the client for the next join (editor.restore_view); the
	-- server's camera's toggles are its requests'
	if not E.camera then
		buildat.storage_write("mode", m)
	end
	-- (Exterior's own, [FP_FACADE])
	if (S.tool == "facade" or S.tool == "roof" or S.tool == "ground") and
			m ~= "exterior" then
		E.set_tool("select")
	elseif m == "structure" and S.tool ~= "select" then
		-- ([FP_STRUCT_WALLS] its walls picked with Select)
		E.set_tool("select")
	elseif m == "exterior" then
		-- (no floor menu in it; Object and Voxels to the ground floor)
		S.layouts_open = false
		if S.tool == "box" or S.tool == "voxel" then
			E.set_tool(S.tool)
		end
	end
	if not S.electrical then
		if IS_ELEC_TOOL[S.tool] then
			E.set_tool("select")
		end
	elseif not S.tool then
		-- (never without a tool in it, [FP_ELEC_SELECT_DEFAULT])
		S.tool = "select"
	end
	-- (after the tool's: Select may have come with the mode)
	if S.tool == "select" then
		M.sel_drop_filtered()
	end
	S.dirty = true
	refresh_panels()
end

local function dropdown(parent, label, choices, current, f)
	return panel.dropdown(parent, label, choices, current, f)
end

-- A box's materials: its own white plastic, or one of the palette's
local function materials()
	local out = {{"White plastic", 0}}
	for _, p in ipairs(doc().of_type("palette")) do
		out[#out + 1] = {p.strs.name .. "  #" .. p.id, p.id}
	end
	return out
end

local ROLE_CHOICES = {}
for i = 0, #el.ROLE_NAMES do
	if i ~= R.board then
		ROLE_CHOICES[#ROLE_CHOICES + 1] = {el.ROLE_NAMES[i], i}
	end
end
local OUTLET_CHOICES = {{"Schuko", 0}, {"RJ45", 1}, {"3-phase (5-pin)", 2}}
-- [FP_LAMP_SYM_CHOICE] A ceiling or wall lamp box's symbol
local LAMP_SYM_CHOICES = {{"lamp point", 0}, {"lamp", 1}}
local PLACE_CHOICES = {{el.PLACES[0], 0}, {el.PLACES[1], 1}, {el.PLACES[2], 2}}

-- Lines of a long text, split at its commas to the panel's width
local function wrapped(props, text, width)
	local line = ""
	for part in (text .. ", "):gmatch("(.-), ") do
		if line ~= "" and #line + #part > (width or 44) then
			panel.label(props, line .. ",")
			line = part
		else
			line = line == "" and part or line .. ", " .. part
		end
	end
	if line ~= "" then
		panel.label(props, line)
	end
end

-- **An output's control group** in the panel, while the Controls tool
-- links it: the loads it shares with other outputs, how they combine
-- (each output's mode set to it), a series' order (each output's place,
-- an "Up" a swap); none for an output alone, but in the tool's own
local function group_panel(props, sw, gang, alone)
	local d, gr = doc(), nil
	for _, x in ipairs(sw and E.elec_derived().control or {}) do
		for _, s in ipairs(x.gangs) do
			gr = s.box == sw.id and s.gang == gang and x or gr
		end
	end
	if not gr or #gr.gangs < 2 and not alone then
		return
	end
	local function write(mode, order)
		local by, ops = {}, {}
		for p, s in ipairs(order or gr.gangs) do
			local l = by[s.box]
			if not l then
				local b = d.ents[s.box]
				l = {mode = {}, order = {}}
				for j, v in ipairs(b.lists.mode or {}) do l.mode[j] = v end
				for j, v in ipairs(b.lists.order or {}) do l.order[j] = v end
				by[s.box] = l
				ops[#ops + 1] = {op = "set", ent = {id = s.box, lists = l}}
			end
			for j = 1, s.gang do
				l.mode[j], l.order[j] = l.mode[j] or 0, l.order[j] or 0
			end
			l.mode[s.gang] = mode
			l.order[s.gang] = order and p or l.order[s.gang]
		end
		send(ops, done("combine " .. el.MODES[mode]))
	end
	panel.label(props, "Group '" .. gr.name .. "', " .. #gr.gangs ..
			(#gr.gangs > 1 and " outputs" or " output"))
	local modes, switches = {}, true
	for _, s in ipairs(gr.gangs) do
		switches = switches and d.ents[s.box].ints.role == R.switch
	end
	for m, name in ipairs(el.MODES) do
		if m ~= 1 or switches then
			modes[#modes + 1] = {name, m}
		end
	end
	dropdown(props, "Combine", modes, gr.mode, function(v) write(v) end)
	panel.label(props, ({"travellers between the switches",
		"any output closes the loads", "all must close, in this order"})[gr.mode])
	for p, s in ipairs(gr.mode == 3 and gr.gangs or {}) do
		local row = panel.row(props)
		panel.label(row, p .. ". " .. el.box_name(d.ents, s.box) ..
				(s.kind.outputs and "" or " " .. s.kind.output .. " " .. s.gang))
		if p > 1 then
			panel.button(row, "Up", function()
				local o = {}
				for j, x in ipairs(gr.gangs) do o[j] = x end
				o[p - 1], o[p] = o[p], o[p - 1]
				write(3, o)
			end)
		end
	end
end

-- The notation's lines past nT(A) and S(A), for the conductors the plan
-- has: a parallel group's outputs before they join, a series' links
local function notation_more(der)
	local par, ser = false, false
	for _, g in ipairs(der.groups) do
		par = par or g.mode == 2 and #g.chain > 1
		ser = ser or g.mode == 3 and #g.chain > 1
	end
	local t = {}
	t[#t + 1] = par and "S(A1): group A's output 1's, before the join" or nil
	t[#t + 1] = ser and "X(A1): group A's link, output 1 to 2" or nil
	return t
end

-- [FP_EL_SIGNAL_NAMES] **An output's signal name**, kept for labeling the
-- wires on site: typed, or the automatic one (greyed) kept as it is by
-- Keep; cleared, automatic again. Written to every output of its group.
-- On an output that controls nothing, a name kept still shown, to clear.
local function signal_field(props, sel, g)
	local d, der = doc(), E.elec_derived()
	local gr, letter
	for _, x in ipairs(der.control) do
		for _, s in ipairs(x.gangs) do
			gr = s.box == sel.id and s.gang == g and x or gr
		end
	end
	for _, x in ipairs(gr and der.groups or {}) do
		letter = x.key == gr.key and x or letter
	end
	local function write(name)
		name = name:match("^%s*(.-)%s*$")
		-- (the server's rules, and the comma that would name the next
		-- output's)
		if name:find("[,()*%s]") or #name:gsub("[\128-\191]", "") > 8 then
			doc().notice("Signal name " .. name .. " not kept: up to 8 characters, " ..
					"no commas, parentheses, \"*\" or spaces", "error")
			refresh_panels()
			return
		end
		local by, ops = {}, {}
		for _, s in ipairs(gr and gr.gangs or {{box = sel.id, gang = g}}) do
			if not by[s.box] then
				by[s.box] = el.signals(d.ents[s.box])
				ops[#ops + 1] = {op = "set", ent = {id = s.box, strs = {}}}
			end
			by[s.box][s.gang] = name
		end
		for _, op in ipairs(ops) do
			op.ent.strs.signals = el.signals_text(by[op.ent.id], el.outputs(d.ents[op.ent.id]))
		end
		send(ops, done(name == "" and "signal name released" or
				"signal name " .. name .. " kept"))
	end
	local own = el.signals(sel)[g] or ""
	local _, row = panel.field(props, "Signal name", own, write, 60, true)
	if not gr then
		panel.label(row, "(controls nothing)")
	elseif own == "" and letter then
		-- (an automatic letter, or a name another output of the group keeps)
		panel.label(row, letter.letter .. (letter.auto and " (automatic)" or
				" (the group's)"), magic.Color(0.6, 0.6, 0.6))
		panel.button(row, "Keep", function() write(letter.letter) end)
	end
end

-- The properties panel's part: a box, a run, or a tool's settings; true
-- when it took the panel
-- A tool's "keep adding" checkbox, S.elec[k], remembered by this client;
-- unticked, a chain being drawn ends
local function keep_check(props, k, text)
	panel.check(props, text, S.elec[k], function()
		S.elec[k] = not S.elec[k]
		buildat.storage_write("elec_" .. k, S.elec[k] and "1" or "0")
		if not S.elec[k] and S.elec.draw and S.elec.draw.chain then
			S.elec.draw = nil
		end
		refresh_panels()
	end)
end

function E.elec_props(props, sel, heading, set, int_field, delete_selected)
	local d = doc()
	local function del()
		panel.button(props, "Delete (" .. E.keys.name("delete") .. ")",
				delete_selected)
	end
	if sel and sel.type == "ebox" then
		local i = sel.ints
		heading(el.ROLE_NAMES[i.role] .. " " .. sel.id)
		panel.label(props, E.elec_name(sel.id))
		-- [FP_BOX_LABEL] Its label beside its name, on one line (a tall
		-- switch box panel no taller); under it in the touch shell's pane
		-- (it scrolls, and may be ~250 px wide) and on a narrow screen
		local nl = props
		if not (M.sh.shell() or panel.narrow()) then
			nl = props:CreateChild("UIElement")
			nl:SetLayout(magic.LM_HORIZONTAL, 4, magic.IntRect(0, 0, 0, 0))
		end
		panel.field(nl, "Name", sel.strs.name, function(t)
			set(sel.id, {strs = {name = t}})
		end, 120, true)
		local _, lr = panel.field(nl, "Label", sel.strs.label or "", function(t)
			-- ([FP_LABEL_PLUS] "H30+": the next free number)
			set(sel.id, {strs = {label = el.next_label(doc().ents, sel.id, t)}})
		end, 60, true)
		if nl ~= props then
			lr:GetChild(0).minWidth = 0
		end
		if i.role ~= R.board then
			dropdown(props, "Role", ROLE_CHOICES, i.role, function(v)
				-- Its outputs past the new role's go, with their links
				local k = el.CONTROLLERS[v]
				-- ([FP_LAMP_SYM_CHOICE] its symbol back to 0 off the lamp roles)
				-- ([FP_CABINET_MAINS] mains a cabinet's only, the server's)
				local ints = {role = v, gangs = math.min(i.gangs, k and k.max or 1),
					lamp_sym = LAMP_ROLES[v] and i.lamp_sym or 0,
					mains = v == R.cabinet and i.mains or 0}
				-- (lamps only at a load's box: [FP_LAMP_BOXES])
				local lists = {lamps = el.is_load({ints = {role = v, outlet = i.outlet}})
						and sel.lists.lamps or {}, supply = v == R.cabinet and sel.lists.supply or {}}
				for g = el.outputs({ints = ints}) + 1, el.outputs(sel) do
					lists["controls" .. g] = {}
				end
				-- (and their signal names: [FP_EL_SIGNAL_NAMES])
				send({{op = "set", ent = {id = sel.id, ints = ints, lists = lists,
						strs = {signals = el.signals_text(el.signals(sel), el.outputs({ints = ints}))}}}})
			end)
		else
			int_field(sel.id, "Main fuse A", "fuse", i.fuse)
			-- [FP_MULTI_BOARD] its number, unique in the plan, and its supply
			panel.field(props, "Number", i.number, function(t)
				local v = tonumber(t)
				v = v and math.floor(v + 0.5)
				-- (unique in its building)
				local g = el.building_of(d.ents, sel.id)
				for _, b in ipairs(v and boards() or {}) do
					if b.id ~= sel.id and b.ints.number == v and
							el.building_of(d.ents, b.id) == g then
						doc().notice("Board " .. v .. " is in this building already", "error")
						return
					end
				end
				if v then set(sel.id, {ints = {number = v}}) end
			end)
			local cs = {{"Peer", 0}}
			for _, c in ipairs(circuits()) do
				if c.ints.board ~= sel.id then
					cs[#cs + 1] = {circuit_text(c), c.id}
				end
			end
			-- (lines: its feeder, its circuits, the building; kept on leaving)
			local ne = panel.field(props, "Notes", sel.strs.notes or "", function(t)
				if #t > 2000 then
					return doc().notice("Notes not kept: 2000 bytes at most (" .. #t .. ")",
							"error")
				end
				set(sel.id, {strs = {notes = t}})
			end, 200, true)
			-- (the server's 2000 is bytes: a longer text refused there, said)
			ne.multiLine, ne.maxLength = true, 8000
			ne:SetFixedHeight(80)
			dropdown(props, "Supply", cs, sel.lists.supply[1] or 0, function(v)
				send({{op = "set", ent = {id = sel.id, lists = {supply = v == 0 and {} or {v}}}}})
			end)
		end
		panel.check(props, "Surface box (flush needs a cavity)", i.surface == 1,
				function()
			set(sel.id, {ints = {surface = 1 - i.surface}})
		end)
		-- (a renovation's: drawn grey, not bought)
		panel.check(props, "Exists (not bought)", i.exist == 1, function()
			set(sel.id, {ints = {exist = 1 - i.exist}})
		end)
		panel.check(props, el.UNCHECKED, i.unchecked == 1, function()
			set(sel.id, {ints = {unchecked = 1 - i.unchecked}})
		end)
		-- [FP_EL_UNCHECKED_MECH] an on-stud or joist install: no framing
		-- warnings (framing.lua's)
		if i.surface == 0 then
			panel.check(props, "Unchecked mechanical", i.unchecked_mech == 1, function()
				set(sel.id, {ints = {unchecked_mech = 1 - i.unchecked_mech}})
			end)
		end
		if i.wall ~= 0 then
			int_field(sel.id, "Along mm", "along", i.along)
			int_field(sel.id, "Height mm", "height", i.height)
			panel.button(props, "Other face of the wall", function()
				set(sel.id, {ints = {side = 1 - i.side}})
			end)
		else
			int_field(sel.id, "X mm", "x", i.x)
			int_field(sel.id, "Z mm", "z", i.z)
			-- [FP_ELEC_CRAWL] where it is, for its runs' lengths
			dropdown(props, "Place", PLACE_CHOICES, i.place, function(v)
				set(sel.id, {ints = {place = v}})
			end)
			panel.label(props, "At " .. el.box_height(d.ents, sel, geom) .. " mm")
		end
		-- Its cuboid in 3D: the size it is drawn at; a 0 typed its role's
		local sw, sh, sd = el.box_size(sel)
		int_field(sel.id, "Size W mm", "size_w", sw)
		int_field(sel.id, "Size H mm", "size_h", sh)
		int_field(sel.id, "Size D mm", "size_d", sd)
		panel.label(props, i.wall ~= 0 and "(W along the wall, H up, D out; 0 the role's)"
				or "(W along x, H along z, D down; 0 the role's)")
		dropdown(props, "Material", materials(), i.mat, function(v)
			set(sel.id, {ints = {mat = v}})
		end)
		if i.role == R.equipment then
			-- [FP_EQUIP_CODE] (the server refuses more than 2 characters)
			panel.field(props, "Code (2 letters)", sel.strs.code or "", function(t)
				set(sel.id, {strs = {code = t}})
			end, 40)
		end
		if LAMP_ROLES[i.role] then
			-- (named for a check's click)
			panel.dropdown(props, "Symbol", LAMP_SYM_CHOICES, i.lamp_sym, function(v)
				set(sel.id, {ints = {lamp_sym = v}})
			end, nil, nil, "fp_lamp_sym")
		end
		if i.role == R.outlet then
			dropdown(props, "Outlets", OUTLET_CHOICES, i.outlet, function(v)
				-- (its lamps go unless a power outlet, el.is_load's; a 3-phase
				-- outlet one socket, the server's)
				send({{op = "set", ent = {id = sel.id, ints = {outlet = v,
						count = v == 2 and 1 or nil}, lists = v == 1 and {lamps = {}} or nil}}})
			end)
			if i.outlet ~= 2 then
				int_field(sel.id, "Count", "count", i.count)
			end
		elseif i.role == R.sensor then
			dropdown(props, "Senses", el.SENSOR_CHOICES, i.sensor, function(v)
				set(sel.id, {ints = {sensor = v}})
			end)
			-- (a point-to-point one a sensor circuit of its own)
			dropdown(props, "Signal", el.SIGNAL_CHOICES, i.signal, function(v)
				set(sel.id, {ints = {signal = v}})
			end)
			if i.signal == 3 then
				int_field(sel.id, "Outputs", "count", i.count)
			end
		elseif el.CONTROLLERS[i.role] then
			-- A controller's outputs: a switch's gangs, a cabinet's
			-- contactors, a thermostat's one; fewer, the links of those gone
			-- go with them
			local k, n = el.CONTROLLERS[i.role], el.outputs(sel)
			local function outputs(v)
				local lists = {}
				for g = v + 1, n do
					lists["controls" .. g] = {}
				end
				send({{op = "set", ent = {id = sel.id, ints = {gangs = v}, lists = lists,
						strs = {signals = el.signals_text(el.signals(sel), v)}}}})
			end
			if i.role == R.switch then
				dropdown(props, "Gangs", {{"one switch", 1}, {"two (two-gang)", 2}},
						i.gangs, outputs)
			elseif not k.outputs then
				panel.field(props, "Contactors (1-" .. k.max .. ")", i.gangs, function(t)
					local v = tonumber(t)
					if v and v >= 1 and v <= k.max then outputs(math.floor(v)) end
				end)
			end
			if i.role == R.cabinet then
				-- [FP_CABINET_MAINS] a 1-phase load on its power circuit
				-- (off, its supply too: no reference left unseen)
				panel.check(props, "Mains powered", i.mains == 1, function()
					send({{op = "set", ent = {id = sel.id, ints = {mains = 1 - i.mains},
							lists = i.mains == 1 and {supply = {}} or nil}}})
				end)
				-- (the power circuit it is a load on, of those with a run to it;
				-- none picked the lowest-numbered)
				local sup = i.mains == 1 and E.elec_derived().supply[sel.id]
				if sup then
					local cs = {}
					for j, c in ipairs(sup.choices) do
						cs[j] = {circuit_text(d.ents[c]), c}
					end
					panel.dropdown(props, "Supply", cs, sup.c, function(v)
						send({{op = "set", ent = {id = sel.id, lists = {supply = {v}}}}})
					end, nil, nil, "fp_cab_supply")
				end
			end
			for g = 1, n do
				local l = sel.lists["controls" .. g] or {}
				local names = {}
				for j, id in ipairs(l) do
					names[j] = el.box_name(d.ents, id)
				end
				-- (a switch's kind by its chain; the rest's is their role)
				local kind = i.role == R.switch and E.elec_derived().gangs[sel.id .. ":" .. g]
				local what = k.output:gsub("^%l", string.upper) .. (k.outputs and "" or " " .. g)
				panel.label(props, what .. (kind and ", " .. kind or "") ..
						": " .. (#names > 0 and "" or "controls nothing"))
				if #names > 0 then
					wrapped(props, table.concat(names, ", "))
				end
				if #names > 0 or (el.signals(sel)[g] or "") ~= "" then
					signal_field(props, sel, g)
				end
				panel.button(props, "Link " .. what:lower() .. ": click its loads",
						function()
					E.set_tool("elink")
					S.elec.link, S.elec.gang = sel.id, g
					select("ebox", sel.id)
				end, S.tool == "elink" and S.elec.link == sel.id and
						S.elec.gang == g)
				-- (the one being linked's: a panel of every gang's ran off the
				-- screen)
				if S.tool == "elink" and S.elec.link == sel.id and S.elec.gang == g then
					group_panel(props, sel, g)
				end
			end
		end
		-- What controls it
		if el.is_load(sel) then
			-- [FP_LIGHTS_ELEC] Its lamps, which a switch controlling it turns
			-- on and off when walking (E), circuits or not; any load's box,
			-- a wall lamp's or a plugged-in one's ([FP_LAMP_BOXES])
			panel.label(props, #(sel.lists.lamps or {}) ..
					" lamps (a switch linked to this box turns them)")
			panel.button(props, S.linking == sel.id and "Done linking" or
					"Link lamps: click them", function()
				S.linking = S.linking ~= sel.id and sel.id or nil
				refresh_panels()
			end, S.linking == sel.id)
			for _, gr in ipairs(E.elec_derived().groups) do
				for _, l in ipairs(gr.loads) do
					if l == sel.id then
						panel.label(props, "Switched: group '" .. gr.name .. "', " ..
								el.MODES[gr.mode])
					end
				end
			end
		end
		del()
		-- The Box tool with this one's settings, to tweak and click on
		-- (a tester); one board, so none for it
		if i.role ~= R.board then
			panel.button(props, "Add another like this", function()
				local e = S.elec
				e.role, e.surface, e.outlet, e.count, e.gangs = i.role, i.surface,
						i.outlet, i.count, i.gangs
				e.size_w, e.size_h, e.size_d, e.mat = i.size_w, i.size_h, i.size_d, i.mat
				e.install_w, e.install_h, e.install_d = i.install_w, i.install_h, i.install_d
				e.code, e.lamp_sym = sel.strs.code or "", LAMP_ROLES[i.role] and i.lamp_sym or 0
				e.sensor, e.signal, e.mains = i.sensor, i.signal, i.mains
				e.place = i.wall == 0 and i.place or e.place
				use_tool("ebox")
			end)
		end
		-- [FP_FRAMING_VIEW] a flush box's install size (framing.lua)
		E.framing_box(props, sel)
		return true
	elseif sel and sel.type == "erun" then
		local i = sel.ints
		local r = E.elec_derived().runs[sel.id]
		heading("Run " .. sel.id)
		panel.label(props, el.box_name(d.ents, i.a) .. " - " ..
				el.box_name(d.ents, i.b) .. exist_text(r))
		panel.label(props, "Drag a point, or a + to add one. Remove:")
		panel.label(props, "right click, Delete in drag, drop on next")
		local cs = {}
		for _, c in ipairs(circuits()) do
			cs[#cs + 1] = {circuit_text(c), c.id}
		end
		dropdown(props, "Circuit", cs, i.circuit, function(v)
			-- (its own cable the circuit's when not of the new one's kind, as
			-- the server has them)
			local k, cb = d.ents[v].ints.kind, i.cable
			local fits = cb == 0 or (k == 0 and cb <= 4) or (k == 1 and cb == 4) or
					(k == 2 and cb >= 4)
			set(sel.id, {ints = {circuit = v, cable = not fits and 0 or nil}})
		end)
		local routes = {}
		for k = 0, 4 do
			routes[#routes + 1] = {el.ROUTES[k], k}
		end
		dropdown(props, "Route", routes, i.route, function(v)
			set(sel.id, {ints = {route = v}})
		end)
		if i.route == 0 or i.route == 3 then
			int_field(sel.id, "Runs at mm (0: the higher box)", "elev", i.elev)
		end
		dropdown(props, "Conduit", {{"the circuit's", 0}, {"in conduit", 1},
				{"no conduit", 2}}, i.conduit, function(v)
			set(sel.id, {ints = {conduit = v}})
		end)
		if r and r.conduit then
			int_field(sel.id, "Conduit mm (0: auto)", "conduit_d", i.conduit_d)
		end
		-- (the building's own, in a floor that cannot be opened)
		panel.check(props, "Conduit exists (may cross a closed cavity)",
				i.exist_conduit == 1, function()
			set(sel.id, {ints = {exist_conduit = 1 - i.exist_conduit}})
		end)
		panel.check(props, el.UNCHECKED, i.unchecked == 1, function()
			set(sel.id, {ints = {unchecked = 1 - i.unchecked}})
		end)
		-- ([FP_SENSORS] a data or sensor run's: the signal cables, a 300/500 V
		-- one on the stretch beside mains, a data run's CAT5E; no cross section)
		local rc = d.ents[i.circuit]
		local signal = rc and rc.ints.kind ~= 0
		local cables = {}
		for k = signal and 3 or 0, signal and (rc.ints.kind == 1 and 4 or #el.SECTIONS) or 4 do
			cables[#cables + 1] = {k == 3 and "the circuit's" or signal and el.SECTIONS[k] or
					el.CABLES[k], k == 3 and 0 or k}
		end
		dropdown(props, "Cable", cables, signal and i.cable < 4 and 0 or i.cable, function(v)
			set(sel.id, {ints = {cable = v}})
		end)
		if not signal then
			dropdown(props, "Cross section", {{"the circuit's", 0}, {"1.5 mm2", 1},
					{"2.5 mm2", 2}, {"6.0 mm2", 3}}, i.section, function(v)
				set(sel.id, {ints = {section = v}})
			end)
		end
		if r then
			panel.label(props, string.format("%d mm: %d along, %d up and down",
					math.floor(r.len + 0.5), math.floor(r.horiz + 0.5),
					math.floor(r.vert + 0.5)))
			panel.label(props, r.count .. " conductors:", magic.Color(0.6, 0.9, 1.0))
			wrapped(props, r.text)
			-- **Which of them exist** (a renovation's), by their names, four
			-- a row; a save writes the names the run has, so one it no longer
			-- has goes
			if #r.items > 0 then
				local function save(f)
					local t = {}
					for _, it in ipairs(r.items) do
						t[#t + 1] = f(it) and it.key or nil
					end
					set(sel.id, {strs = {exist = table.concat(t, ",")}})
				end
				panel.label(props, "Existing:")
				local row
				for k, it in ipairs(r.items) do
					row = (k - 1) % 4 == 0 and panel.row(props) or row
					panel.check(row, it.key, it.exist == true, function()
						save(function(x) return (x.exist == true) ~= (x == it) end)
					end)
				end
				row = panel.row(props)
				panel.button(row, "All exist", function() save(function() return true end) end)
				panel.button(row, "None", function() save(function() return false end) end)
			end
			panel.label(props, "Cable: " .. r.cable .. ", " .. r.section)
			-- (an existing conduit's size unknown unless its own)
			panel.label(props, not r.conduit and "No conduit" or r.conduit_exist and
					"In an existing " .. (i.conduit_d > 0 and i.conduit_d .. " mm " or "") ..
					"conduit" or "In a " .. r.conduit_d .. " mm conduit (" ..
					(i.conduit_d > 0 and "set" or "auto") .. ")")
			local t = {}
			for k, it in ipairs(r.kind == 1 and r.buy or {}) do
				t[k] = it.key
			end
			panel.label(props, "To buy: " .. (r.buy_cable == "none" and "no wires" or
					r.buy_cable) .. (#r.buy < #r.items and #t > 0 and " (" ..
					table.concat(t, " ") .. ")" or "") .. (r.conduit and not r.conduit_exist and
					", the conduit" or ""))
			-- ([FP_SENSORS] a signal cable beside mains, and an analog one's EMC)
			for _, t2 in ipairs({r.mains or false, r.emc or false}) do
				if t2 then
					wrapped(props, t2)
				end
			end
			if r.warn then
				panel.label(props, r.warn, magic.Color(1, 0.6, 0.4))
			end
			for _, wn in ipairs(E.elec_derived().warnings) do
				if wn.id == sel.id and wn.kind:find("^exist_") then
					panel.label(props, (wn.text:gsub("^Run [^:]*: ", "")), magic.Color(1, 0.6, 0.4))
				end
			end
		end
		del()
		panel.button(props, "Add another like this", function()
			S.elec.circuit, S.elec.route = i.circuit, i.route
			use_tool("erun")
			S.elec.unchecked = i.unchecked
			refresh_panels()
		end)
		return true
	elseif sel or not IS_ELEC_TOOL[S.tool] then
		return false
	end
	if S.tool == "ebox" then
		local e = S.elec
		panel.label(props, "New boxes: click a wall, or off the walls")
		panel.keep(function()
			dropdown(props, "Role", ROLE_CHOICES, e.role, function(v)
				e.role = v
				e.lamp_sym = LAMP_ROLES[v] and e.lamp_sym or 0
				refresh_panels()
			end)
			panel.check(props, "Surface box", e.surface == 1, function()
				e.surface = 1 - e.surface
				refresh_panels()
			end)
			if not WALL_ONLY[e.role] then
				dropdown(props, "Off a wall", PLACE_CHOICES, e.place, function(v)
					e.place = v
					refresh_panels()
				end)
			end
			if e.role == R.outlet then
				dropdown(props, "Outlets", OUTLET_CHOICES, e.outlet, function(v)
					e.outlet = v
					refresh_panels()
				end)
				if e.outlet ~= 2 then
					panel.field(props, "Count", e.count, function(t)
						local v = tonumber(t)
						if v and v >= 1 and v <= 8 then e.count = math.floor(v) end
					end)
				end
			elseif e.role == R.switch then
				dropdown(props, "Gangs", {{"one switch", 1}, {"two (two-gang)", 2}},
						e.gangs, function(v)
					e.gangs = v
					refresh_panels()
				end)
			elseif e.role == R.equipment then
				-- [FP_EQUIP_CODE] (Add another like this copies a box's)
				panel.field(props, "Code (2 letters)", e.code, function(t)
					e.code = t
				end, 40)
			elseif LAMP_ROLES[e.role] then
				dropdown(props, "Symbol", LAMP_SYM_CHOICES, e.lamp_sym, function(v)
					e.lamp_sym = v
				end)
			elseif e.role == R.sensor then
				dropdown(props, "Senses", el.SENSOR_CHOICES, e.sensor, function(v)
					e.sensor = v
				end)
				dropdown(props, "Signal", el.SIGNAL_CHOICES, e.signal, function(v)
					e.signal = v
					refresh_panels()
				end)
				if e.signal == 3 then
					panel.field(props, "Outputs", e.count, function(t)
						local v = tonumber(t)
						if v and v >= 1 and v <= 8 then e.count = math.floor(v) end
					end)
				end
			elseif e.role == R.cabinet then
				panel.field(props, "Contactors", e.gangs, function(t)
					local v = tonumber(t)
					if v and v >= 1 and v <= el.OUTPUTS then e.gangs = math.floor(v) end
				end)
				-- [FP_CABINET_MAINS]
				panel.check(props, "Mains powered", e.mains == 1, function()
					e.mains = 1 - e.mains
					refresh_panels()
				end)
			end
			keep_check(props, "keep_box", "Keep adding (the tool stays)")
		end)
		if e.size_w + e.size_h + e.size_d + e.mat > 0 then
			local w, h, dd = el.box_size({ints = e})
			panel.label(props, string.format("Size %d x %d x %d mm, %s", w, h, dd,
					d.ents[e.mat] and "#" .. e.mat or "white plastic"))
		end
		panel.label(props, "Heights: the Sizes tab")
	elseif S.tool == "eboard" then
		panel.label(props, "Click a wall to put a board on")
	elseif S.tool == "erun" then
		local c = current_circuit()
		local cs = {}
		for _, x in ipairs(circuits()) do
			cs[#cs + 1] = {circuit_text(x), x.id}
		end
		panel.label(props, "Click a box, the points, a box")
		panel.keep(function()
			if #cs > 0 then
				dropdown(props, "Circuit", cs, c.id, function(v)
					S.elec.circuit = v
					refresh_panels()
				end)
			else
				panel.label(props, "No circuits: add one in the Circuits tab")
			end
			local routes = {}
			for k = 0, 4 do
				routes[#routes + 1] = {el.ROUTES[k], k}
			end
			dropdown(props, "Route", routes, S.elec.route, function(v)
				S.elec.route = v
				refresh_panels()
			end)
			panel.check(props, el.UNCHECKED, S.elec.unchecked == 1, function()
				S.elec.unchecked = 1 - S.elec.unchecked
				refresh_panels()
			end)
			keep_check(props, "keep_run", "Keep adding, chained")
		end)
		if S.elec.keep_run then
			panel.label(props, "Each run on from the last's end;")
			panel.label(props, "Esc or empty space ends the chain")
		end
	elseif S.tool == "elink" then
		local sw = S.elec.link and d.ents[S.elec.link]
		local k = sw and el.CONTROLLERS[sw.ints.role]
		panel.label(props, k and "Linking " .. E.elec_name(sw.id) or
				"Click a switch box, a thermostat or a cabinet")
		if k and el.outputs(sw) > 1 then
			panel.keep(function()
				local ch = {}
				for g = 1, el.outputs(sw) do
					ch[g] = {tostring(g), g}
				end
				dropdown(props, (k.output:gsub("^%l", string.upper)), ch, S.elec.gang,
						function(v)
					S.elec.gang = v
					refresh_panels()
				end)
			end)
		end
		group_panel(props, k and sw, S.elec.gang, true)
	end
	return true
end

-- **The listing** saved as CSV, as the plan's export is: into
-- <user>/exports, or the web's download
function E.elec_export()
	local d = doc()
	local name = (d.plan_name ~= "" and d.plan_name or "plan") .. "-electrical.csv"
	local path, why = buildat.save_file(name, el.listing_csv(el.listing(d.ents,
			geom, E.elec_derived())))
	log:info("fp elec: listing " .. (path and "exported to " .. path or
			"not exported: " .. why))
	d.notice(not path and "Not exported: " .. why or path == "" and
			"Exported " .. name .. ": see your downloads" or "Exported to " .. path,
			not path and "error" or nil)
end

-- A warning's thing shown: a circuit's page opened; a box or a run
-- selected, its floor's plan shown and moved to it when it is off the
-- screen
-- simplified: the plan view only; in 3D it is selected and the camera
-- stays
function E.elec_show(id)
	local d = doc()
	local e = d.ents[id]
	if not e then
		return
	end
	if e.type == "circuit" then
		S.elec.circuit, S.elec.page = id, "circuits"
		return refresh_panels()
	elseif e.type == "wall" then
		return E.struct_show(id)
	end
	local r = e.type == "erun" and E.elec_derived().runs[id]
	local box = r and d.ents[e.ints.a] or e
	local x, z
	if r then
		x, z = middle(r.pts)
	else
		x, z = el.box_xz(d.ents, e, geom)
	end
	if S.view == "2d" then
		if box.ints.layout ~= S.layout then
			E.place.switch(box.ints.layout)
		end
		local hz = S.span / 2
		local hx = hz * magic.graphics.width / magic.graphics.height
		if math.abs(x - S.cx) > hx * 0.9 or math.abs(z - S.cz) > hz * 0.9 then
			S.cx, S.cz = x, z
			S.dirty = true
		end
	end
	select(e.type, id)
end

-- [FP_ELEC_TABS] The View panel opened at a tab (the warnings count's; in
-- the touch mode its pane, the palette's). The Lists tabs and the Layouts
-- window take each other's place, as the Lists window did: the tabs are
-- wider than the View one, over the top middle
function E.elec_open(page)
	S.elec.page, S.elec_view_folded, S.layouts_open = page, false, false
	if M.sh.shell() then
		M.sh.show("palette")
	end
	refresh_panels()
end

-- The Warnings list opened (the warnings count's, [FP_NOTICES])
function E.elec_open_warnings()
	-- ([FP_STRUCT_WALLS] the walls' in Floor and Structure: Structure's
	-- palette lists them)
	if not S.electrical then
		return E.set_mode("structure")
	end
	E.elec_open("warnings")
end

-- A text in lines as wide as a touch mode's pane, else as the screen (the
-- View panel's Lists tabs at its left, [FP_ELEC_TABS])
-- simplified: by an average character's width at the text size; a text of
-- wide letters may still run a little past
-- (less, UI units: what is beside it)
local function pane_lines(text, less)
	local n = math.floor(((M.sh.shell() and M.sh.pane_w() or magic.ui.root.width - 16) -
			48 - (less or 0)) / (9 * panel.share()))
	local lines, line = {}, ""
	for word in text:gmatch("%S+") do
		if line ~= "" and #line + 1 + #word > n then
			lines[#lines + 1], line = line, word
		else
			line = line == "" and word or line .. " " .. word
		end
	end
	lines[#lines + 1] = line
	return table.concat(lines, "\n")
end

-- **The Lists pages** (the Lists window's until [FP_ELEC_TABS]), tabs of
-- the View panel: every circuit, picked to be drawn for and edited, and the
-- picked one's fields; or the other pages, what to buy and the warnings
-- (pane: the touch mode's, [FP_TOUCH_ELEC]: the pieces one under another,
-- side by side they ran off a phone's)
function E.elec_lists(w, pane)
	local d = doc()
	local warnings = E.elec_derived().warnings
	if S.elec.page == "warnings" then
		-- A line a warning, as the derivation sorts them; a click selects
		-- its box or run, the plan moved to it if it is off the screen, or
		-- opens its circuit's page. Beside it Not now ([FP_NOTICES]), or
		-- Show for one hidden (grey)
		if #warnings == 0 then
			panel.label(w, "No warnings")
		end
		E.elec_shown_warnings()
		for _, wn in ipairs(warnings) do
			local row = panel.row(w)
			local hid = E.elec_hidden(wn)
			panel.keep(function()
				local b = panel.button(row, pane_lines(wn.text, 90),
						function() E.elec_show(wn.id) end)
				local t = b:GetChild(0)
				t:SetColor(hid and magic.Color(0.6, 0.6, 0.6) or magic.Color(1, 0.6, 0.4))
				b.minHeight = math.max(b.minHeight, t.height + 8)
				return b
			end)
			panel.keep(function()
				local b = panel.button(row, hid and "Show again" or "Not now", function()
					E.elec_hide({wn}, not hid)
				end)
				b:SetName((hid and "show " or "not now ") .. wn.text)
				b.maxWidth = b.minWidth
				return b
			end)
		end
		return
	end
	if S.elec.page == "sizes" then
		return E.elec_sizes(w)
	end
	if S.elec.page == "signals" then
		-- The conductors' notation and every control group's letter (in
		-- the View panel they stretched it past ~20 groups)
		local der = E.elec_derived()
		local lines = {"nT(A): n travellers of group A", "S(A): group A's switched live",
			der.any_partial and "+PE: new on a run partly there already" or nil}
		for _, t in ipairs(notation_more(der)) do
			lines[#lines + 1] = t
		end
		local said = {}
		for _, g in ipairs(der.groups) do
			if not said[g.letter] then
				said[g.letter] = true
				lines[#lines + 1] = g.letter .. ": " .. g.name
			end
		end
		if #der.groups == 0 then
			lines[#lines + 1] = "No control groups"
		end
		for _, t in ipairs(lines) do
			panel.label(w, pane_lines(t))
		end
		return
	end
	if S.elec.page == "buy" then
		-- The listing's lines, as the CSV has them, in two columns (one in
		-- the pane)
		local st = settings()
		local cables = "Cables: " .. st.el_slack .. " mm slack a box end, " ..
				st.el_waste .. " % waste (Sizes)"
		panel.label(w, pane_lines(cables))
		-- (the buttons a row of their own: beside the text the second
		-- ran past the window's edge)
		local row = pane and w or panel.row(w)
		panel.keep(function() return panel.button(row, "Export CSV",
				E.elec_export) end)
		panel.keep(function() return panel.button(row, "Export picture (PNG)",
				E.export_picture) end)
		panel.keep(function() return panel.button(row, "Export PDF",
				E.pdf_dialog) end)
		-- The pieces' kinds and the rest's, side by side; shorter than the
		-- CSV's: what the item says already, a switch's kinds in English
		local c1, c2 = w, w
		if not pane then
			local cols = panel.row(w)
			c1, c2 = panel.column(cols), panel.column(cols)
		end
		local short = {Board = "", Box = "", Control = "", Cable = "", ["ML wire"] = ""}
		for _, r in ipairs(el.listing(d.ents, geom, E.elec_derived())) do
			local text = (short[r.kind] or r.kind .. " ") ..
					r.item:gsub(" %(%a+%)", "") .. ": " .. r.qty .. " " .. r.unit
			panel.label(r.unit == "pcs" and c1 or c2, text)
		end
		return
	end
	local function set(id, fields)
		send({{op = "set", ent = {id = id, ints = fields.ints, strs = fields.strs}}})
	end
	panel.label(w, "Click a circuit to draw runs for it")
	local bs = boards()
	table.sort(bs, function(a, b) return a.ints.number < b.ints.number end)
	local cur = current_circuit()
	-- [FP_MULTI_BOARD] By board: a new circuit on the selected one, else
	-- the current circuit's, else the first
	-- simplified: not the board nearest the box its first run starts at
	local board = cur and d.ents[cur.ints.board] or bs[1]
	for id in pairs(S.sel) do
		local b = d.ents[id]
		board = b and b.type == "ebox" and b.ints.role == R.board and b or board
	end
	local all = circuits()
	-- (a board by its building where boards are in several, and its
	-- number where its building has more: "Annex 2")
	local pre = el.board_prefixes(d.ents)
	local function bname(b)
		return (pre.many and pre.bld[b.id] .. " " or "") ..
				(pre[b.id] ~= "" and b.ints.number .. " " or "")
	end
	for _, b in ipairs(bs) do
		panel.label(w, "Board " .. bname(b) .. "'" ..
				b.strs.name .. "', main fuse " .. b.ints.fuse .. " A")
		for _, c in ipairs(all) do
			if c.ints.board == b.id then
				panel.keep(function() return panel.button(w, circuit_text(c), function()
					S.elec.circuit = c.id
					refresh_panels()
				end, cur and c.id == cur.id) end)
			end
		end
	end
	if board then
		panel.button(w, "Add a circuit" .. (#bs > 1 and " to board " ..
				bname(board):sub(1, -2) or ""), function()
			local n = 0
			for _, c in ipairs(all) do
				n = c.ints.board == board.id and math.max(n, c.ints.number) or n
			end
			local ph = d.placeholder()
			send({{op = "create", ent = {id = ph, type = "circuit",
					ints = {board = board.id, number = n + 1}}}}, function(err)
				if err == "" then
					S.elec.circuit = E.real_id(ph)
					refresh_panels()
				end
			end)
		end)
	else
		panel.label(w, "Put a board in first (the Board tool)")
	end
	if not cur then
		return
	end
	local i = cur.ints
	panel.label(w, "Circuit " .. E.clabel(cur))
	if #bs > 1 then
		local l = {}
		for _, b in ipairs(bs) do
			l[#l + 1] = {bname(b) .. b.strs.name, b.id}
		end
		dropdown(w, "Board", l, i.board, function(v)
			set(cur.id, {ints = {board = v}})
		end)
	end
	panel.field(w, "Number", i.number, function(t)
		local v = tonumber(t)
		if v then set(cur.id, {ints = {number = math.floor(v + 0.5)}}) end
	end)
	panel.field(w, "Name", cur.strs.name, function(t)
		set(cur.id, {strs = {name = t}})
	end, 160, true)
	dropdown(w, "Kind", {{"power", 0}, {"data", 1}, {"sensor", 2}}, i.kind, function(v)
		set(cur.id, {ints = {kind = v, section = v == 0 and 1 or v == 1 and 4 or 5,
				cond = v == 0 and 7 or 0}})
	end)
	-- [FP_SENSORS] a sensor circuit's cable
	if i.kind == 2 then
		local cs = {}
		for k = 4, #el.SECTIONS do
			cs[#cs + 1] = {el.SECTIONS[k], k}
		end
		dropdown(w, "Cable", cs, i.section, function(v)
			set(cur.id, {ints = {section = v}})
		end)
	end
	if i.kind == 0 then
		local r = panel.row(w)
		for _, p in ipairs(el.CONDUCTORS) do
			panel.check(r, p[2], el.bit(i.cond, p[1]), function()
				set(cur.id, {ints = {cond = el.bit(i.cond, p[1]) and i.cond - p[1] or
						i.cond + p[1]}})
			end)
		end
		panel.field(w, "Fuse A", i.fuse, function(t)
			local v = tonumber(t)
			if v then set(cur.id, {ints = {fuse = math.floor(v + 0.5)}}) end
		end)
		dropdown(w, "Cross section", {{"1.5 mm2", 1}, {"2.5 mm2", 2},
				{"6.0 mm2", 3}}, i.section, function(v)
			set(cur.id, {ints = {section = v}})
		end)
	end
	-- ([FP_SENSORS] a bus's, its default shown where it names none; a
	-- point-to-point sensor's line its sensor's, no field; kept only when
	-- changed, nothing but spaces and commas the default)
	local p2p = (E.elec_derived().circuits[cur.id] or {}).p2p
	if not (i.kind == 2 and p2p) then
		local shown = i.kind == 2 and cur.strs.wires == "" and el.SENSOR_BUS or cur.strs.wires
		panel.field(w, i.kind == 2 and "Bus conductors" or "Other wires (a, b)", shown,
				function(t)
			t = t:find("[^%s,]") and t or ""
			if t ~= shown and t ~= cur.strs.wires then
				set(cur.id, {strs = {wires = t}})
			end
		end, 160, true)
	end
	panel.check(w, "Runs in conduit", i.conduit == 1, function()
		set(cur.id, {ints = {conduit = 1 - i.conduit}})
	end)
	for _, warn in ipairs((E.elec_derived().circuits[cur.id] or {}).warn or {}) do
		panel.label(w, warn, magic.Color(1, 0.6, 0.4))
	end
	panel.button(w, "Delete this circuit and its runs", function()
		send({{op = "delete", ent = {id = cur.id}}})
	end)
end

-- **The View panel**, in the palette's place while the view is on (the
-- user: what is drawn, how large, how dim, "to surface the useful
-- information in a static image" for a printout for the electrician).
-- Plan settings (main.cpp's el_sym on), so a printout's look is the
-- plan's; folded to its title as the palette is, the fold kept. A viewer's
-- are their own ([FP_TOUCH_VIEWING]: S.view_set over the plan's, editor.lua's
-- settings()), until "Use the plan's" or another plan
local LABELS = {{1, "Conductors"}, {2, "Cable or wires"}, {4, "Circuit number"},
	{8, "Run length"}, {16, "Box height"}, {32, "Box name"}, {256, "Box label"},
	{64, "Switch inserts"}, {128, "Legend"}}
E.ELEC_LABELS = LABELS
-- (down to 10 mm: the user's plan wanted under 50)
local SYM_STEPS, TEXT_STEPS = {{"screen (16 px)", 0}}, {}
for _, mm in ipairs({10, 15, 20, 25, 30, 40, 50, 75, 100, 150, 200, 300}) do
	SYM_STEPS[#SYM_STEPS + 1] = {mm .. " mm", mm}
	TEXT_STEPS[#TEXT_STEPS + 1] = {mm .. " mm", mm}
end
S.elec_view_folded = buildat.storage_read("elec_view_folded") == "1"

-- [FP_ELEC_TABS] Its tabs: View, then the Lists pages (elec_lists), in two
-- rows (one: the View tab twice as wide, over the plan; a phone's pane
-- narrower than it); the fold a button at the second's end, folded the
-- tab's name alone (the touch mode's pane: never folded)
function E.elec_view_panel(w)
	local st = settings()
	local pane = panel.outer[w] ~= nil
	local page = S.elec.page or "view"
	-- (counted as the toasts' count, those not hidden by Not now)
	local n = #E.elec_derived().warnings
	local shown = #E.elec_shown_warnings()
	local tabs = {{"View", "view"}, {"Circuits", "circuits"}, {"To buy", "buy"},
		{"Signals", "signals"}, {"Sizes", "sizes"}, {"Warnings" .. (n > 0 and " (" ..
		shown .. (n > shown and ", " .. n - shown .. " hidden" or "") .. ")" or ""), "warnings"}}
	local function fold()
		S.elec_view_folded = not S.elec_view_folded
		buildat.storage_write("elec_view_folded", S.elec_view_folded and "1" or "0")
		refresh_panels()
	end
	local function pick(k)
		S.elec.page = k
		S.layouts_open = S.layouts_open and k == "view"
		log:info("fp elec: tab " .. k)
		refresh_panels()
	end
	if S.elec_view_folded and not pane then
		for _, t in ipairs(tabs) do
			if t[2] == page then
				panel.keep(function() return panel.mark(panel.button(w, t[1], fold), "▼") end)
			end
		end
		return
	end
	panel.tabs(w, {tabs[1], tabs[2], tabs[3]}, page, pick)
	local r = panel.tabs(w, {tabs[4], tabs[5], tabs[6]}, page, pick)
	-- [FP_ELEC_VIEW_SCROLL] On the desktop the tab's page in a ScrollView
	-- under the tab rows, which stay (E.elec_view_fit)
	local win, view = w, nil
	if not pane then
		panel.keep(function() return panel.button(r, "▲", fold) end)
		view = w:CreateChild("ScrollView")
		view:SetName("elec view")
		view:SetStyleAuto()
		w = view:CreateChild("UIElement")
		w:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	end
	if page ~= "view" then
		E.elec_lists(w, pane)
		return E.elec_view_fit(win, view, w, page)
	end
	local sid = doc().settings().id
	-- ([FP_TOUCH_VIEWING] viewing: the viewer's own, settings()'s)
	local own = not doc().can("edit")
	local function set(k, v)
		if own then
			-- (a new table: settings()'s merge is made again)
			local t = {[k] = v}
			for f, x in pairs(S.view_set) do
				t[f] = f == k and v or x
			end
			S.view_set = t
			S.dirty = true
			log:info("fp elec: view " .. k .. " " .. v .. " (viewing's own)")
			refresh_panels()
			return
		end
		send({{op = "set", ent = {id = sid, ints = {[k] = v}}}}, function(err)
			done("view " .. k .. " " .. v)(err)
			refresh_panels()
		end)
	end
	-- (the rows' names, for a check: logged when they change)
	local names = {}
	local function said()
		local t = "fp elec: view page " .. S.view .. ": " .. table.concat(names, ", ")
		if t ~= S.elec.view_names then
			S.elec.view_names = t
			log:info(t)
		end
	end
	local function check(label, ...)
		names[#names + 1] = label
		return panel.check(w, label, ...)
	end
	local function steps(label, list, k, unit)
		names[#names + 1] = label
		-- A value set otherwise (the plan file) shown as one more step
		local found, l = false, {}
		for i, c in ipairs(list) do
			found, l[i] = found or c[2] == st[k], c
		end
		if not found then
			l[#l + 1] = {st[k] .. unit, st[k]}
		end
		list = l
		dropdown(w, label, list, st[k], function(v)
			-- ([FP_MULTI_BOARD] "all" over a gone circuit's filter writes 0)
			local c = k == "el_circuit" and v > 999 and doc().ents[v - 1000]
			set(k, k == "el_circuit" and v > 999 and not (c and c.type == "circuit") and 0 or v)
		end)
	end
	-- (the view_only of what is made after it kept: Circuits read-only)
	local was = panel.view_only
	panel.view_only = false
	if own then
		panel.label(w, "Yours alone, not the plan's")
		if next(S.view_set) then
			panel.keep(function() return panel.button(w, "Use the plan's", function()
				S.view_set = {}
				S.dirty = true
				log:info("fp elec: view the plan's")
				refresh_panels()
			end) end)
		end
	end
	-- (the dropdown is the way to step through them, a printout each)
	-- ([FP_MULTI_BOARD] a gone circuit's filter shown as all; with one
	-- board one kept by its id shown by its number)
	local cs = {{"all", E.el_filter() == 0 and st.el_circuit or 0}, {"power", -1}, {"data", -2},
		{"sensor", -3}}
	-- ([FP_MULTI_BOARD] with more boards each circuit by its id)
	local many = #boards() > 1
	for _, c in ipairs(circuits()) do
		cs[#cs + 1] = {(many and el.circuit_ref(doc().ents, c) or c.ints.number) ..
			(c.strs.name ~= "" and ": " .. c.strs.name or ""),
			(many or st.el_circuit == c.id + 1000) and c.id + 1000 or c.ints.number}
	end
	-- [FP_ELEC_RUNS_3D_ROUTE] (the user: "only the options applicable to the
	-- current 2D/3D/Walk mode") In 3D and walking Show, Circuits and Circuit
	-- colours (their tubes'), in the plan view the rest
	local d3 = S.view ~= "2d"
	if d3 then
		-- [FP_ELEC_RUNS_3D] (3D and walking's, elec_runs3d.lua)
		-- ([FP_FRAMING_VIEW] the framing, framing.lua)
		steps("Show", {{"the finished install", 0}, {"the runs", 1}, {"the framing", 2},
				{"the runs and framing", 3}}, "el_show", "")
	end
	steps("Circuits", cs, "el_circuit", "")
	if d3 then
		check("Circuit colours", st.el_tube_col == 1, function()
			set("el_tube_col", 1 - st.el_tube_col)
		end)
		said()
		panel.view_only = was
		return E.elec_view_fit(win, view, w, page)
	end
	steps("Symbol unit", SYM_STEPS, "el_sym", " mm")
	steps("Text", TEXT_STEPS, "el_text", " mm")
	steps("Objects", {{"normal", 0}, {"dim", 1}, {"faint", 2}, {"hidden", 3}},
			"el_objects", "")
	steps("Walls", {{"normal", 0}, {"dim", 1}, {"faint", 2}}, "el_walls", "")
	-- (a renovation's parts there already: hidden, a printout of the new)
	steps("Existing", {{"show", 0}, {"grey", 1}, {"hide", 2}}, "el_exist", "")
	check("Outlines (grey)", st.el_outline == 1, function()
		set("el_outline", 1 - st.el_outline)
	end)
	-- [FP_BOARD_RUN_CUT]
	check("Board runs cut", st.el_cut ~= 0, function()
		set("el_cut", st.el_cut ~= 0 and 0 or 1)
	end)
	-- [FP_CIRCUIT_LABELS]
	check("One wire size per circuit", st.el_one_size ~= 0, function()
		set("el_one_size", st.el_one_size ~= 0 and 0 or 1)
	end)
	check("Warnings", st.el_warn == 1, function()
		set("el_warn", 1 - st.el_warn)
	end)
	for _, l in ipairs(LABELS) do
		local on = el.bit(st.el_labels, l[1])
		check(l[2], on, function()
			set("el_labels", on and st.el_labels - l[1] or st.el_labels + l[1])
		end)
	end
	-- [FP_FRAMING_VIEW] the studs, joists, install outlines (framing.lua)
	check("Framing", st.el_framing == 1, function()
		set("el_framing", 1 - st.el_framing)
	end)
	said()
	panel.view_only = was
	E.elec_view_fit(win, view, w, page)
end

-- [FP_ELEC_VIEW_SCROLL] The page's view sized as editor.lua's M.props_fit
-- sizes the Properties': as tall as its column, or the room under it to the
-- root's foot, which then scrolls. It is the palette's view (M.palette_view:
-- the wheel's, M.mouse_wheel; its scroll saved in M.palette_scroll by
-- build_palette), the scroll kept over the rebuilds of the same tab, the
-- top for another (E.elec_scroll_for, forgotten on leaving Electrical:
-- E.set_mode). simplified: sized as when made, as the palette's
function E.elec_view_fit(win, view, list, page)
	if not view then
		return
	end
	local k = magic.ui_text_scale and panel.share() or 1
	if magic.ui_text_scale then
		magic.ui_text_scale(win, k)
	end
	local cw, ch = list.width, list.height + 4
	local room = magic.ui.root.height - 8 - view.screenPosition.y -
			math.max(1, math.floor(6 * k + 0.5))
	local h = math.min(ch, math.max(100, room))
	win:SetVar("FollowsRoot", "1")
	view:SetScrollBarsVisible(false, h < ch)
	view:SetFixedSize(cw + 4 + (h < ch and view.verticalScrollBar.width or 0), h)
	view.contentElement = list
	list:SetPosition(0, 0)
	if E.elec_scroll_for ~= page then
		M.palette_scroll = 0
	end
	E.elec_scroll_for = page
	view.viewPosition = magic.IntVector2(0, math.max(0, math.min(M.palette_scroll or 0,
			ch - h)))
	M.palette_view = view
	log:info("fp elec: panel " .. page .. " " .. ch .. " tall, shown " .. h .. " at " ..
			view.viewPosition.y)
end

--
-- The view
--
-- The building dimmed under the layer, over all of the scene, then the
-- plan's lines and the layer over it, by their materials' render order
-- ([FP_EL_LAYERS_ON_TOP], editor.lua top_materials)
local dim_node = scene:CreateChild("ElecDim")
local dim_material = magic.cache:GetResource("Material", "main/fp_dim.xml")
local lines_node = scene:CreateChild("ElecLines")
-- and those thicker than a pixel, as triangles (build_lines)
local thick_node = scene:CreateChild("ElecThick")
local thick_n = 0
-- [FP_EL_FILL_MOUNTING] and the flush boxes' fills and the white strokes
-- over them, over the runs (a material drawn after the lines'; a table,
-- one local: the file's top at Lua's 200)
local fill = {node = scene:CreateChild("ElecFill"), n = 0}
-- The selection's highlights (elec_overlay)
local hl_node, hl_key = scene:CreateChild("ElecHighlight"), nil
-- The objects under the cut dimmed again, over the first (walls a little,
-- objects much)
local dim_objects_node = scene:CreateChild("ElecDimObjects")
local dim_objects_material = magic.cache:GetResource("Material", "main/fp_dim_objects.xml")
local dim_key, lines_key, lines_zoom, lines_n, dim_objects_key, alpha_key, hide_key
-- How much of white each dim is, by the View panel's walls and objects:
-- the walls' over all of the plan, the objects' (what they end at) over
-- them; objects never brighter than the walls
-- simplified: picks; dim as the user's (3) left it
-- (hidden: none of their own, the objects not drawn: elec_overlay)
local WALL_A = {[0] = 0, 0.75, 0.9}
local OBJECT_A = {[0] = 0, 0.9, 0.97, 0}
local function dim_alphas()
	local st = settings()
	local aw = WALL_A[st.el_walls] or 0.75
	local ao = math.max(OBJECT_A[st.el_objects] or 0.9, aw)
	return aw, aw < 1 and 1 - (1 - ao) / (1 - aw) or 0
end
-- The labels, text in the scene at the plan's scale (Text3D), made again
-- with the lines
local labels_node = scene:CreateChild("ElecLabels")
local label_font = magic.cache:GetResource("Font", buildat.font_sans)
-- simplified: the labels' own material (over the scene, [FP_EL_LAYERS_ON_TOP])
-- assumes a TrueType font_sans (ALPHAMAP set by hand in
-- fp_top_text_tech.xml; Text3D sets defines only on its default); an SDF
-- font would need SIGNED_DISTANCE_FIELD and its effect's defines there
local label_material = magic.cache:GetResource("Material", "main/fp_top_text.xml")
-- A Text3D's em at scale 1 in world units: its size in points at 96 DPI,
-- a pixel 1/128 (Urho3D's Text3D)
local FONT_PT = 40
local EM = FONT_PT * 96 / 72 / 128
local TEXT = magic.Color(0.1, 0.1, 0.12)
-- What the last build drew, by kind, and where each run's labels are
-- (x, z, the curve's direction), for a check
-- (and each label's texts and ticks, by the run they were drawn for; and
-- whether any were twins', which a zoom redraws: plan_paths)
local label_counts, label_at, label_text, lines_twins = {}, {}, {}, false
-- A box on no circuit the filter shows
local FAINT = magic.Color(0.75, 0.75, 0.77)
-- A box or a whole run there already (a renovation's), while the View
-- panel greys those
local EXIST = magic.Color(0.45, 0.45, 0.45)
local WARN = magic.Color(1.0, 0.5, 0.0)
-- ([FP_EL_FILL_MOUNTING] a box's too; the 4th and 6th brown and magenta,
-- not the orange and teal that read as the warnings' orange and the
-- hover's cyan)
local CIRCUIT_COLORS = {magic.Color(0.85, 0.2, 0.1), magic.Color(0.1, 0.55, 0.15),
	magic.Color(0.1, 0.35, 0.85), magic.Color(0.5, 0.3, 0.1),
	magic.Color(0.55, 0.1, 0.7), magic.Color(0.85, 0.1, 0.55)}
local function circuit_color(c)
	return CIRCUIT_COLORS[((c and c.ints.number or 1) - 1) % #CIRCUIT_COLORS + 1]
end
E.el_circuit_color = circuit_color

-- A two-gang switch box drawn as one symbol: neither gang intermediate;
-- its gangs' kinds, a 1-way first
local function switch_combined(b, kinds)
	local k1, k2 = kinds[b.id .. ":1"] or "1-way", kinds[b.id .. ":2"] or "1-way"
	if k1 > k2 then
		k1, k2 = k2, k1
	end
	return b.ints.gangs == 2 and not (k1 .. k2):find("intermediate"), k1, k2
end

-- A box's symbol, in its frame: p on the wall's face, u along the wall, v
-- into the room (a ceiling box: the plan's axes); s the symbol's size in
-- mm. seg(ax, az, bx, bz, thick) in that frame's units of s; thick, a
-- stroke drawn 2.5 times as wide ([FP_SYMBOLS_LAMPS_3PH] a lamp point's).
-- A thick stroke's half width at 1 px lines, symbol units (past 1 px,
-- 2.5 line widths' half, less than this)
local THICK_HW = 0.06
-- [FP_EL_FILL_MOUNTING] **Which way a box's run comes in**, in its symbol's
-- frame (u, v), h a boxes_here box: the run feeding it from the board's
-- side (the derived rev), else its lowest drawn one; its drawn curve's
-- first point past a lamp's circle from its middle, else its far end. nil:
-- no run of it drawn
local function run_side(h)
	local d, der = doc(), E.elec_derived()
	local _, _, drawn = plan_paths()
	local best, bk
	for id, pts in pairs(drawn) do
		local i, r = d.ents[id].ints, der.runs[id]
		if i.a == h.id or i.b == h.id then
			local k = ((r.rev and i.a or i.b) == h.id and 0 or 1e9) + id
			if not bk or k < bk then
				best, bk = pts, k
			end
		end
	end
	if not best then
		return nil
	end
	-- (from its symbol's middle, which a wall box's run ends round:
	-- symbol_ends)
	local s, n = sym_unit(), #best
	local o = h.wall and s or 0
	local x, z = h.x + h.vx * o, h.z + h.vz * o
	local back = geom.len(best[1][1] - x, best[1][2] - z) >
			geom.len(best[n][1] - x, best[n][2] - z)
	local dx, dz
	for k = 1, n do
		local p = best[back and n + 1 - k or k]
		dx, dz = p[1] - x, p[2] - z
		if geom.len(dx, dz) > 1.5 * s then
			break
		end
	end
	return dx * h.ux + dz * h.uz, dx * h.vx + dz * h.vz
end
-- [FP_EL_FILL_MOUNTING] With fill (fill(pts), a convex outline in the
-- frame's units, drawn before its strokes) a flush box's body filled as
-- the national sheet has it (an outlet's half circle, a switch's circle,
-- a junction box's; device, thermostat, cabinet and equipment boxes'
-- squares the same) and the strokes inside it white (seg's 6th); a
-- surface box's hollow; a lamp's dot on its circle (a lamp point's at
-- its X's end) between the cross's legs, toward its run (run_side, h
-- boxes_here's box): filled flush, hollow surface.
-- The board keeps its half's hatching (the sheet's "not to scale")
local function symbol(seg, b, kinds, fill, h)
	local i = b.ints
	local flush = fill and i.surface ~= 1
	-- (a stroke over a filled body white: an equipment box's code, a
	-- thermostat's T; made here, the file's top at Lua's 200 locals)
	local on = flush and magic.Color(1, 1, 1) or nil
	local function pts_circle(cx, cz, r, n)
		local p = {}
		for k = 0, n - 1 do
			p[k + 1] = {cx + r * math.cos(k / n * 2 * math.pi), cz + r * math.sin(k / n * 2 * math.pi)}
		end
		return p
	end
	local function circle(cx, cz, r, n, thick)
		n = n or 16
		for k = 0, n - 1 do
			local a0, a1 = k / n * 2 * math.pi, (k + 1) / n * 2 * math.pi
			seg(cx + r * math.cos(a0), cz + r * math.sin(a0),
					cx + r * math.cos(a1), cz + r * math.sin(a1), thick)
		end
	end
	-- (a body: filled flush, then its outline)
	local function disc(cx, cz, r, n)
		if flush then
			fill(pts_circle(cx, cz, r, n))
		end
		circle(cx, cz, r, n)
	end
	local function rect(x0, z0, x1, z1, body)
		if body and flush then
			fill({{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}})
		end
		seg(x0, z0, x1, z0)
		seg(x1, z0, x1, z1)
		seg(x1, z1, x0, z1)
		seg(x0, z1, x0, z0)
	end
	-- A lamp's dot at dist from (0, oz) toward its run, among dirs
	-- ({u, v} each, between the cross's legs), r 0.3; no run drawn, the
	-- last of dirs. (On a circle r: filled over its line, r + 0.15, the
	-- hollow one tangent outside it, r + 0.3, as the sheet's p-04)
	-- simplified: a lamp whose runs the filter hides has its dot there too
	local function dot(oz, dist, dirs)
		if not fill then
			return
		end
		local du, dv
		if h then
			du, dv = run_side(h)
		end
		if not du then
			du, dv = dirs[#dirs][1], dirs[#dirs][2]
		end
		local best, bd = dirs[1], -math.huge
		for _, c in ipairs(dirs) do
			local dd = c[1] * du + c[2] * dv
			if dd > bd + 1e-6 then
				best, bd = c, dd
			end
		end
		local cx, cz = best[1] * dist, oz + best[2] * dist
		if flush then
			fill(pts_circle(cx, cz, 0.3, 12))
		end
		circle(cx, cz, 0.3, 12)
	end
	local SIDES = {{-1, 0}, {1, 0}, {0, 1}, {0, -1}}
	local WALL_SIDES = {{-1, 0}, {1, 0}, {0, 1}}
	local role = i.role
	if role == R.outlet then
		-- A socket outlet, one symbol for all its sockets, as the national
		-- sheets draw them ([FP_MULTI_OUTLET_SYMBOLS]), the body at the wall
		-- and the strokes into the room ([FP_OUTLET_FLIP]). Earthed
		-- (Schuko): a closed half circle, its flat side on the wall, the
		-- earth bar across the round side, a stroke a socket from it into
		-- the room: 1 straight, 2 a V, 3 the V and the straight one, 4
		-- fanned (more: fanned closer). Data: a rectangle along the wall
		-- (telerasia), a stub a socket from it into the room. As wide as a
		-- single whatever the count
		local n = i.count
		if i.outlet == 1 then
			rect(-1, 0, 1, 1, true)
			for k = 1, n do
				local o = (k - (n + 1) / 2) * 2 / n
				seg(o, 1, o, 1.6)
			end
		else
			if flush then
				local p = {}
				for a = 0, 8 do
					p[a + 1] = {math.cos(a / 8 * math.pi), math.sin(a / 8 * math.pi)}
				end
				fill(p)
			end
			for a = 0, 7 do
				local a0, a1 = a / 8 * math.pi, (a + 1) / 8 * math.pi
				seg(math.cos(a0), math.sin(a0), math.cos(a1), math.sin(a1))
			end
			seg(-1, 0, 1, 0)
			seg(-1.3, 1, 1.3, 1)
			if i.outlet == 2 then
				-- ([FP_SYMBOLS_LAMPS_3PH] 3-phase, 5-pin, the sheet's pm-02
				-- "3-vaihepistorasia, viisikoskettiminen": a stem from the bar,
				-- four slashes across it, their far ends leaning away from the
				-- body, the one nearest it (N) past the stem to a filled dot at
				-- its far end; one symbol whatever the count)
				seg(0, 1, 0, 2.6)
				for k = 0, 3 do
					local c = 1.65 + 0.25 * k
					seg(0.35, c - 0.2, k == 0 and -0.7 or -0.35, k == 0 and c + 0.4 or c + 0.2)
				end
				-- (filled: thick rings in one another, at the N slash's far end)
				for _, r in ipairs({0.15, 0.1, 0.05}) do
					circle(-0.7, 2.05, r, 8, true)
				end
				n = 0
			end
			-- Each stroke at t across (-1 to 1): from the half circle at
			-- t × 22.5° off the wall's normal, t × 17° off it into the room to
			-- 1.6 out (a double's V 34°, the user's half of the old 67°)
			for k = 1, n do
				local t = n == 1 and 0 or -1 + 2 * (k - 1) / (n - 1)
				local a, d = t * math.pi / 8, t * math.rad(17)
				seg(math.sin(a), math.cos(a), math.sin(a) + (1.6 - math.cos(a)) * math.tan(d), 1.6)
			end
		end
	elseif role == R.switch then
		-- A switch: a small circle and a lever with a hook; two-way, a
		-- lever each way; intermediate, a bar across too; a gang each.
		-- Two gangs, neither intermediate, one symbol as the national sheet
		-- has it ([FP_MULTI_OUTLET_SYMBOLS]): two 1-way the series switch
		-- (sarjakytkin), \o/, its second lever the first's mirror across
		-- the wall's normal; with a 2-way the two-way's levers, two slashes
		-- across each 2-way's (one 2-way: the room side's)
		local function lever(o, su, sv, slashes)
			local x0, z0 = o + su * 0.18, 1.0 + sv * 0.25
			local ex, ez = o + su * 0.9, 1.0 + sv * 1.5
			seg(x0, z0, ex, ez)
			seg(ex, ez, ex + su * 0.45, ez - sv * 0.27)
			if slashes then
				-- across the shaft at 35° to it (the sheet's), the steeper way
				local du, dv = (ex - x0) / 1.44, (ez - z0) / 1.44
				local cu, cv = (du * 0.819 - dv * 0.574) * 0.3, (du * 0.574 + dv * 0.819) * 0.3
				for _, t in ipairs({0.4, 0.6}) do
					local mu, mv = x0 + (ex - x0) * t, z0 + (ez - z0) * t
					seg(mu - cu, mv - cv, mu + cu, mv + cv)
				end
			end
		end
		local combined, k1, k2 = switch_combined(b, kinds)
		if combined then
			disc(0, 1.0, 0.3, 8)
			-- (k2 a 2-way if either is)
			local w1, w2 = k1:find("2%-way") ~= nil, k2:find("2%-way") ~= nil
			lever(0, 1, 1, w2)
			if w2 then
				lever(0, -1, -1, w1)
			else
				lever(0, -1, 1)
			end
		else
			for g = 1, i.gangs do
				local o = i.gangs == 2 and (g == 1 and -1.4 or 1.4) or 0
				local kind = kinds[b.id .. ":" .. g] or "1-way"
				disc(o, 1.0, 0.3, 8)
				lever(o, 1, 1)
				if kind:find("2%-way") or kind:find("intermediate") then
					lever(o, -1, -1)
				end
				if kind:find("intermediate") then
					seg(o - 0.9, 1.6, o + 0.9, 0.4)
				end
			end
		end
	elseif (role == R.ceiling or role == R.wall_lamp) and i.lamp_sym == 1 then
		-- [FP_LAMP_SYM_CHOICE] A lamp (valaisin): on the ceiling a thin
		-- circle with a thick cross in it [FP_LAMP_X_THICK]
		local r = 1.2
		local c = r * 0.7071
		if role == R.ceiling then
			circle(0, 0, r)
			seg(-c, -c, c, c, true)
			seg(-c, c, c, -c, true)
			dot(0, r + (flush and 0.15 or 0.3), SIDES)
		else
			-- On a wall the sheet's seinävalaisin (pm-04, measured): a bar
			-- along the wall as long as the circle is wide, a chord 0.75 r
			-- from its middle, the arc behind it left out ("|X)"); the X's
			-- legs thick, from the bar to the arc
			local d = 0.75 * r
			local oz = 0.2 + d
			local a0 = -math.asin(d / r)
			local a1 = math.pi - a0
			for k = 0, 13 do
				local p, q = a0 + (a1 - a0) * k / 14, a0 + (a1 - a0) * (k + 1) / 14
				seg(r * math.cos(p), oz + r * math.sin(p), r * math.cos(q), oz + r * math.sin(q))
			end
			seg(-r, 0.2, r, 0.2)
			seg(-d, 0.2, c, oz + c, true)
			seg(d, 0.2, -c, oz + c, true)
			dot(oz, r + (flush and 0.15 or 0.3), WALL_SIDES)
		end
	elseif role == R.ceiling or role == R.wall_lamp then
		-- [FP_SYMBOLS_LAMPS_3PH] A lamp point (valopiste: a socket and a hook
		-- for a lamp), the national sheet's: an X of thick strokes; on the
		-- ceiling a tick across one leg's end (kruunuvalopiste), on a wall
		-- a bar along the wall at its wall side (seinävalopiste)
		local c = 0.85
		local oz = role == R.wall_lamp and 0.2 + c or 0
		seg(-c, oz - c, c, oz + c, true)
		seg(-c, oz + c, c, oz - c, true)
		dot(oz, c, role == R.wall_lamp and WALL_SIDES or SIDES)
		if role == R.wall_lamp then
			seg(-1.1, 0.2, 1.1, 0.2)
		else
			-- (across the leg to (c, -c), near its end)
			local t = 0.8 * c
			seg(t - 0.25, -t - 0.25, t + 0.25, -t + 0.25, true)
			-- [FP_LAMP_POINT_DASHED] in a thin dashed circle, the lamp's: every
			-- other chord of 24, a dash at each leg's end
			for k = 1, 23, 2 do
				local a0, a1 = (k - 0.5) / 24 * 2 * math.pi, (k + 0.5) / 24 * 2 * math.pi
				seg(1.2 * math.cos(a0), 1.2 * math.sin(a0), 1.2 * math.cos(a1), 1.2 * math.sin(a1))
			end
		end
	elseif role == R.board then
		-- A board: a box, its one half filled
		rect(-2, 0, 2, 1.6)
		seg(-2, 0, 2, 1.6)
		for k = 1, 3 do
			local t = k / 4
			seg(-2 + 4 * t, 0, 2, 1.6 * (1 - t))
		end
	elseif role == R.equipment then
		-- A fixed connection: a box with its outlet's stroke; [FP_EQUIP_CODE]
		-- its letter code (the national sheet's "JK", "PK") in the box for
		-- the dash: returned, the caller's to draw, its middle and its em
		-- (two letters fit; a PDF's at least its 2 mm, SYM_MM's 1.1)
		-- (white on a fill: col)
		rect(-1.2, 0.3, 1.2, 2.1, true)
		seg(0, 0, 0, 0.3)
		local code = b.strs and b.strs.code or ""
		if code ~= "" then
			return {text = code, u = 0, v = 1.2, em = 1.1, col = on}
		end
		seg(-0.6, 1.2, 0.6, 1.2, nil, on)
	elseif role == R.device then
		rect(-0.8, 0.2, 0.8, 1.8, true)
	elseif role == R.thermostat then
		-- A thermostat: a square with a T (a tester's)
		rect(-1, 0.2, 1, 2.2, true)
		seg(-0.6, 1.8, 0.6, 1.8, nil, on)
		seg(0, 1.8, 0, 0.6, nil, on)
	elseif role == R.cabinet then
		-- An automation cabinet: a box with a K, a contactor's letter
		rect(-1.8, 0.2, 1.8, 2.2, true)
		seg(-0.4, 0.6, -0.4, 1.8, nil, on)
		seg(-0.4, 1.2, 0.4, 1.8, nil, on)
		seg(-0.4, 1.2, 0.4, 0.6, nil, on)
	elseif role == R.sensor then
		-- [FP_SENSORS] A sensor: an instrument's bubble with its kind's
		-- letters (el.SENSOR_CODES), the caller's to draw as a code's
		local oz = i.wall ~= 0 and 1.2 or 0
		disc(0, oz, 1, 16)
		return {text = el.SENSOR_CODES[i.sensor or 0], u = 0, v = oz, em = 0.9, col = on}
	else
		-- A junction box: a small circle (the user: "instead of a circle
		-- with something inside")
		disc(0, i.wall ~= 0 and 0.8 or 0, 0.6, 12)
	end
end

-- A text in the plan at its scale: mm its em, turned yaw degrees from the
-- plan's x, aligned to its point as ha, va say; under parent, else the
-- labels' node
-- ([FP_PDF_EXPORT] E.elec_collect's: the texts and lines kept, by the box,
-- run, "legend" or "warn" they were drawn for, owner; least_w, a line's
-- width in the PDF at its narrowest, the plan's mm; [FP_BOX_LABEL_LISTS]
-- listed, the texts a listing's entries, drawn as they are)
local text_sink, seg_owners, owner, least_w, listed
-- ([FP_LABEL_CLICK_OWNER] the screen's labels of a box or run, with it,
-- for a click: E.elec_label_at)
local label_hits = {}
local function text3d(x, y, z, text, mm, col, yaw, ha, va, parent)
	if text_sink and not parent then
		return text_sink(x, z, text, mm, col, yaw, ha, va)
	end
	-- (a box's code in its symbol "in <id>"; the legend's and warnings' none)
	local id = not parent and tonumber(tostring(owner):match("^i?n? ?(%d+)$"))
	if id then
		label_hits[#label_hits + 1] = {x, z, text, mm, yaw or 0, ha, va, id}
	end
	local n = (parent or labels_node):CreateChild("label")
	n.position = magic.Vector3(W(x), y, W(z))
	-- As the plan's camera looks, turned about the vertical
	n.rotation = magic.Quaternion(90, yaw or 0, 0)
	local sc = W(mm) / EM
	n.scale = magic.Vector3(sc, sc, sc)
	local t = n:CreateComponent("Text3D")
	t:SetFont(label_font, FONT_PT)
	t.material = label_material
	t.text = text
	t:SetAlignment(ha or magic.HA_CENTER, va or magic.VA_CENTER)
	if listed then
		t:SetTextAlignment(ha)
	end
	t:SetColor(col)
	t.textEffect = magic.TE_STROKE
	t.effectColor = magic.Color(1, 1, 1, 0.9)
end
-- (the exported picture's room names, agent.lua)
E.text3d, E.TEXT3D_COLOR = text3d, TEXT

-- [FP_LEADER_LEGS] **A listing's leader's points**: from its label's
-- side a level leg (the user: "like 20mm" on paper; 8 text heights, 20
-- mm at a page's 2.5 mm text) going dir (1 or -1 in x), a round bend of
-- radius about half the leg (a quadratic curve, 4 segments) and straight
-- on to the target
-- simplified: a target nearer in x than the leg and bend shortens the
-- leg (to its x less the bend, LEG_MIN text heights at least, the bend
-- half the leg, tighter to stay short of the target's x; nearer still,
-- gone past and come back to); the listings' spots take such a land last
E.LEG_TM, E.LEG_MIN = 8, 3
-- (nearer than the floor and its bend: a stub of 0.6 of the way there,
-- a text height if that fits; never past the target's x)
function E.leg_max(from, to, dir, tm)
	local dx = (to[1] - from[1]) * dir
	return dx >= 1.5 * E.LEG_MIN * tm and dx / 1.5 or
			math.max(0.6 * dx, math.min(tm, dx), 0.1 * tm)
end
function E.leg_len(from, to, dir, tm)
	return math.min(E.LEG_TM * tm, E.leg_max(from, to, dir, tm))
end
-- simplified: a target level with the side or behind it (within half a
-- text height in the leg's way) straight, no leg: a stub there only came
-- back over the others' (a box grid's labels listed by it)
function E.leader_pts(from, to, dir, tm, leg)
	if (to[1] - from[1]) * dir <= 0.5 * tm then
		return {from, to}
	end
	leg = math.min(leg or math.huge, E.leg_len(from, to, dir, tm))
	local r = math.max(0, math.min(leg / 2, (to[1] - from[1]) * dir - leg))
	local cx, cz = from[1] + dir * (leg + r), from[2]
	local dx, dz = to[1] - cx, to[2] - cz
	local d = math.sqrt(dx * dx + dz * dz)
	if d <= r then
		return {from, {cx, cz}, to}
	end
	local p0, p2 = {from[1] + dir * leg, cz}, {cx + dx / d * r, cz + dz / d * r}
	local pts = {from, p0}
	for i = 1, 4 do
		local t = i / 4
		local a, b, c = (1 - t) * (1 - t), 2 * t * (1 - t), t * t
		pts[#pts + 1] = {a * p0[1] + b * cx + c * p2[1], a * p0[2] + b * cz + c * p2[2]}
	end
	pts[#pts + 1] = to
	return pts
end
do
	local p = E.leader_pts({0, 0}, {-100, -50}, -1, 2.5)
	assert(#p == 7 and p[2][1] == -20 and p[2][2] == 0 and p[7][1] == -100, "leader_pts")
	assert(p[6][1] < -20 and p[6][2] < 0, "leader_pts bend")
	p = E.leader_pts({0, 0}, {-15, 10}, -1, 2.5)
	assert(p[2][1] == -10 and p[#p - 1][1] >= -15 - 1e-9, "leader_pts short")
	p = E.leader_pts({0, 0}, {-5, -30}, -1, 2.5, 20)
	assert(math.abs(p[2][1] + 3) < 1e-9 and p[#p - 1][1] >= -5 - 1e-9, "leader_pts stub")
end

-- A switch box's inserts, short: "2×vaihto", "1-way + risti"
local INSERT_SHORT = {["2-way (vaihto)"] = "vaihto", ["intermediate (risti)"] = "risti"}
-- a thermostat's "termostaatti", a cabinet's "4×kontaktori"
local function inserts_short(der, b)
	local c = el.CONTROLLERS[b.ints.role]
	if c.short then
		local n = el.outputs(b)
		return (n > 1 and n .. "×" or "") .. c.short
	end
	local k = {}
	for g = 1, b.ints.gangs do
		local kind = der.gangs[b.id .. ":" .. g] or "1-way"
		k[g] = INSERT_SHORT[kind] or kind
	end
	return #k == 2 and k[1] == k[2] and "2×" .. k[1] or table.concat(k, " + ")
end

-- **A label block as a rectangle in the plan**: its middle, its text's
-- direction (u; up is u turned left) and half its width and height, from
-- the point its text is aligned to
-- simplified: the size estimated, not read from the Text3D: half an em a
-- character (the sans font's are about 0.45) and 1.5 em a line, as
-- measured on a shot ([FP_PDF_ROOM_SPLIT] a PDF's line as wide as the
-- PDF squeezes it at most, least_w)
local HX = {[magic.HA_LEFT] = 1, [magic.HA_CENTER] = 0, [magic.HA_RIGHT] = -1}
local VZ = {[magic.VA_BOTTOM] = 1, [magic.VA_CENTER] = 0, [magic.VA_TOP] = -1}
local function block(x, z, ux, uz, text, mm, ha, va)
	local n, l, w = 0, 0, 0
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		n, l = math.max(n, #line:gsub("[\128-\191]", "")), l + 1
		w = least_w and math.max(w, least_w(line)) or 0
	end
	local hw, hh = math.max(n * 0.25 * mm, w / 2), (l * 1.5 - 0.3) * mm / 2
	local a, b = HX[ha] * hw, VZ[va] * hh
	return {cx = x + ux * a - uz * b, cz = z + uz * a + ux * b, ux = ux, uz = uz,
		hw = hw, hh = hh}
end

-- [FP_LABEL_CLICK_OWNER] **The box or run whose label is at x, z** (a
-- listing's entry, a code in a symbol too), as a pick: the last drawn
-- (label: a press on it drags nothing, the box not put at the pointer)
function E.elec_label_at(x, z)
	for i = #label_hits, 1, -1 do
		local t = label_hits[i]
		local ux, uz = math.cos(math.rad(t[5])), -math.sin(math.rad(t[5]))
		-- (its rectangle once a build)
		t.r = t.r or block(t[1], t[2], ux, uz, t[3], t[4], t[6] or magic.HA_CENTER,
				t[7] or magic.VA_CENTER)
		local dx, dz = x - t.r.cx, z - t.r.cz
		local e = doc().ents[t[8]]
		if e and (e.type == "ebox" or e.type == "erun") and
				math.abs(dx * ux + dz * uz) <= t.r.hw and math.abs(dz * ux - dx * uz) <= t.r.hh then
			return {kind = e.type, id = t[8], label = true}
		end
	end
end

-- Whether two such rectangles overlap (more than touch): no axis of
-- either separates them; first their reach in x and z (kept on them)
local function reach_xz(r)
	if not r.ex then
		r.ex = math.abs(r.ux) * r.hw + math.abs(r.uz) * r.hh
		r.ez = math.abs(r.uz) * r.hw + math.abs(r.ux) * r.hh
	end
	return r.ex, r.ez
end
local function overlap(p, q)
	local px, pz = reach_xz(p)
	local qx, qz = reach_xz(q)
	if math.abs(q.cx - p.cx) >= px + qx - 1e-6 or math.abs(q.cz - p.cz) >= pz + qz - 1e-6 then
		return false
	end
	-- (each one's u and up as axes; [FP_LABEL_NEAR_OWN] no table or
	-- closure made: the labels' placement and listings call this for each
	-- candidate against each obstacle near it)
	for k = 1, 4 do
		local r = k <= 2 and p or q
		local ax, az = r.ux, r.uz
		if k % 2 == 0 then
			ax, az = -r.uz, r.ux
		end
		if math.abs((q.cx - p.cx) * ax + (q.cz - p.cz) * az) >=
				math.abs(p.ux * ax + p.uz * az) * p.hw + math.abs(-p.uz * ax + p.ux * az) * p.hh +
				math.abs(q.ux * ax + q.uz * az) * q.hw + math.abs(-q.uz * ax + q.ux * az) * q.hh - 1e-6 then
			return false
		end
	end
	return true
end

-- [FP_LABEL_NEAR_OWN] How far such rectangles are apart (0 where they
-- meet): the least of each one's corners' distances to the other's edges
-- (a line's, hh 0: its two ends, its one edge); lim where their reach in
-- x and z already says lim or more
local function to_seg(x, z, ax, az, bx, bz)
	local dx, dz = bx - ax, bz - az
	local l2 = dx * dx + dz * dz
	local t = l2 > 0 and math.max(0, math.min(1, ((x - ax) * dx + (z - az) * dz) / l2)) or 0
	local ex, ez = ax + dx * t - x, az + dz * t - z
	return math.sqrt(ex * ex + ez * ez)
end
local function corners_to(p, q, d)
	local ax, az, bx, bz = p.ux * p.hw, p.uz * p.hw, -p.uz * p.hh, p.ux * p.hh
	local cx, cz, ex, ez = q.ux * q.hw, q.uz * q.hw, -q.uz * q.hh, q.ux * q.hh
	local x1, z1, x2, z2 = q.cx + cx + ex, q.cz + cz + ez, q.cx - cx + ex, q.cz - cz + ez
	local x3, z3, x4, z4 = q.cx - cx - ex, q.cz - cz - ez, q.cx + cx - ex, q.cz + cz - ez
	for i = 1, p.hh == 0 and 2 or 4 do
		local a, b = (i == 1 or i == 4) and 1 or -1, i <= 2 and 1 or -1
		local x, z = p.cx + a * ax + b * bx, p.cz + a * az + b * bz
		d = math.min(d, to_seg(x, z, x1, z1, x2, z2))
		if q.hh ~= 0 then
			d = math.min(d, to_seg(x, z, x2, z2, x3, z3), to_seg(x, z, x3, z3, x4, z4),
					to_seg(x, z, x4, z4, x1, z1))
		end
	end
	return d
end
local function apart(p, q, lim)
	local px, pz = reach_xz(p)
	local qx, qz = reach_xz(q)
	if math.max(math.abs(q.cx - p.cx) - px - qx, math.abs(q.cz - p.cz) - pz - qz) >= lim then
		return lim
	end
	if overlap(p, q) then
		return 0
	end
	return corners_to(q, p, corners_to(p, q, lim))
end

-- A text's alignment to its point for the block to go dx, dz of it
local function align(dx, dz)
	return dx > 0.38 and magic.HA_LEFT or dx < -0.38 and magic.HA_RIGHT or
			magic.HA_CENTER, dz > 0.38 and magic.VA_BOTTOM or dz < -0.38 and
			magic.VA_TOP or magic.VA_CENTER
end

-- The last build's blocks and symbols' rectangles (a probe counts their
-- overlaps); avoid off: each label where it went before (a check's)
local placed_blocks, placed_syms, avoid = {}, {}, true
-- ([FP_RUN_LABEL_LISTS] and the listings of the last screen's build and
-- the last PDF's at each text size, by "screen", "pdf <text mm>"; listing
-- off: none, as before, a check's)
local placed_lists, listing = {}, true

-- [FP_RUN_LABEL_LISTS] A listing entry's text, a twin's parts joined by
-- " + ", wrapped to LIST_W characters, the indent counted: first between
-- the parts (the next line "+ 2: ..."), then between a part's values (two
-- spaces), then at spaces; the lines after the first indented two
-- simplified: characters counted (as block()), not measured
local LIST_W = 30
local function wrap(parts)
	local function len(v)
		return #v:gsub("[\128-\191]", "")
	end
	local out = {}
	-- (the room on the next line out: the first's all, the rest's less
	-- the indent)
	local function room()
		return #out == 0 and LIST_W or LIST_W - 2
	end
	local function go(t, k)
		local sep = ({" + ", "  ", " "})[k]
		if not sep or len(t) <= room() then
			out[#out + 1] = t
			return
		end
		local segs = parts
		if k > 1 then
			segs = {}
			for v in (t .. sep):gmatch("(.-)" .. sep) do
				segs[#segs + 1] = v
			end
		end
		local line
		for _, v in ipairs(segs) do
			if line and len(line .. sep .. v) <= room() then
				line = line .. sep .. v
			else
				if line then
					go(line, k + 1)
				end
				line = (line and k == 1 and "+ " or "") .. v
			end
		end
		go(line, k + 1)
	end
	go(table.concat(parts, " + "), 1)
	for i = 2, #out do
		out[i] = "  " .. out[i]
	end
	return table.concat(out, "\n")
end

-- Its text from a run's n circuits' values (build_lines'): each's cable
-- ("1: MMJ 3x1.5S"; the cable off, its number, "1: 0.6 m", alone "1"),
-- length (the first's alone if the same), "unchecked" (the first's) and
-- conductors; a part with none left out ("0.6 m", not "0.6 m + ")
local function entry_text(n, cab, cable, lens, same_len, unchk, conds)
	local parts = {}
	for i = 1, n do
		local p = {}
		for _, v in ipairs({lens and (i == 1 or not same_len) and lens[i] or "",
				i == 1 and unchk and "unchecked" or "", conds and conds[i] or ""}) do
			p[#p + 1] = v ~= "" and v or nil
		end
		local rest, c = table.concat(p, "  "), cab[i] or ""
		if c ~= "" and not cable then
			rest, c = c .. (rest ~= "" and ": " .. rest or ""), ""
		end
		local t = c .. (c ~= "" and rest ~= "" and "  " or "") .. rest
		parts[#parts + 1] = t ~= "" and t or nil
	end
	return wrap(parts)
end

-- Whether segments a-b and c-d cross ({x, z} each; touching: no)
local function crosses(a, b, c, d)
	local function side(p, q, r)
		return (q[1] - p[1]) * (r[2] - p[2]) - (q[2] - p[2]) * (r[1] - p[1])
	end
	return side(a, b, c) * side(a, b, d) < 0 and side(c, d, a) * side(c, d, b) < 0
end

-- [FP_PDF_EXITS_MARGIN] **The listings' search**, build_lines' and the
-- PDF markers' (export_pdf.lua's list_markers): of two spots {took, sum}
-- (a spot's leftovers, their distances' sum) the better, the one taking
-- more, then the nearer
local function list_better(a, b)
	return a and (not b or #a.took > #b.took or #a.took == #b.took and a.sum < b.sum)
end
-- [FP_RUN_LABEL_LISTS] For each pass in turn: each leftover's best spot
-- (best_of(lo, pass), nil: none takes one) kept; the best of those made
-- again before it is drawn (put), and drawn if still the best (a spot
-- only loses leftovers and room as listings are drawn), until none is
-- left (lo.done: listed)
-- simplified: a spot may gain some (a leftover taken elsewhere leaves
-- room for two smaller), then not the very best
local function list_greedy(left, passes, best_of, put)
	for _, pass in ipairs(passes) do
		for _, lo in ipairs(left) do
			lo.best = not lo.done and best_of(lo, pass) or nil
		end
		while true do
			local top
			for _, lo in ipairs(left) do
				top = not lo.done and list_better(lo.best, top and top.best) and lo or top
			end
			if not top then
				break
			end
			local was = top.best
			top.best = best_of(top, pass)
			if top.best and #top.best.took == #was.took and top.best.sum <= was.sum + 1e-6 then
				put(top.best)
				top.best = not top.done and best_of(top, pass) or nil
			end
		end
	end
end
-- A listing's entries es in the order whose leaders cross the fewest
-- times (rows(): each one's leader {from, to} by its place in es): by
-- each of keys, from each order a swap of an entry at most (swaps may go
-- round where a leader must cross another); rows() made for the order
-- kept; how many crossings
-- ([FP_LEADER_LEGS] two entries' leaders as drawn, e.leg's, crossing)
-- (their boxes apart first: e.bb, legs()')
function E.legs_cross(p, q)
	local a, b = p.bb, q.bb
	if a[3] < b[1] or b[3] < a[1] or a[4] < b[2] or b[4] < a[2] then
		return false
	end
	for i = 2, #p.leg do
		for j = 2, #q.leg do
			if crosses(p.leg[i - 1], p.leg[i], q.leg[j - 1], q.leg[j]) then
				return true
			end
		end
	end
	return false
end
local function list_order(es, keys, rows, cross, steps)
	local least, order = math.huge, nil
	for _, key in ipairs(keys) do
		table.sort(es, function(p, q)
			return p[key] < q[key]
		end)
		for _ = 0, math.min(#es, steps or #es) do
			rows()
			local n, si, sj = 0, nil, nil
			for i = 1, #es do
				for j = i + 1, #es do
					if cross and cross(es[i], es[j]) or not cross and
							crosses(es[i].from, es[i].to, es[j].from, es[j].to) then
						n, si, sj = n + 1, si or i, sj or j
					end
				end
			end
			if n < least then
				least, order = n, {}
				for i, e in ipairs(es) do
					order[i] = e
				end
			end
			if n == 0 then
				break
			end
			es[si], es[sj] = es[sj], es[si]
		end
		if least == 0 then
			break
		end
	end
	for i, e in ipairs(order) do
		es[i] = e
	end
	rows()
	return least
end
E.list_better, E.list_greedy, E.list_order = list_better, list_greedy, list_order
-- (whether listings are on: a check turns them off, set_listing)
function E.list_on()
	return listing
end

-- A line dashed along its length: every other of its n equal pieces of
-- about s * 5 / 16, by add
local function dashes(pts, col, s, add)
	local _, _, _, _, total = middle(pts)
	local n = math.max(1, math.floor(total / (s * 5 / 16)))
	local dl, d = total / n, 0
	for j = 2, #pts do
		local p, q = pts[j - 1], pts[j]
		local l = geom.len(q[1] - p[1], q[2] - p[2])
		local a = 0
		while a < l do
			local k = math.floor((d + a) / dl + 1e-6)
			local b = math.min(l, (k + 1) * dl - d)
			if k % 2 == 0 then
				add(p[1] + (q[1] - p[1]) * a / l, p[2] + (q[2] - p[2]) * a / l,
						p[1] + (q[1] - p[1]) * b / l, p[2] + (q[2] - p[2]) * b / l, col)
			end
			a = b
		end
		d = d + l
	end
end

-- [FP_BOARD_RUN_MARK] **A cut run's mark's places** from its pieces cp
-- (board_cut_pieces'), s a symbol unit, tm the text's size: the
-- arrowhead's base and tip, its direction ux, uz, its label's side lx, lz
-- (label_u's) and the label's middle off the arrowhead's line nx, nz,
-- the circle's middle cx, cz and radius r
function E.board_mark_at(cp, s, tm)
	local base, o, r = cp[2][1], cp.mid, cp.d / 2
	-- (pointing at the circle's middle, its tip on its edge)
	local l = math.max(1e-9, geom.len(o[1] - base[1], o[2] - base[2]))
	local ux, uz = (o[1] - base[1]) / l, (o[2] - base[2]) / l
	local lx, lz = label_u(ux, uz)
	local g = 0.93 * r + 0.65 * tm
	return {base = base, tip = {o[1] - ux * r, o[2] - uz * r}, ux = ux, uz = uz, lx = lx, lz = lz,
		nx = -lz * g, nz = lx * g, cx = o[1], cz = o[2], r = r}
end

-- [FP_BOARD_RUN_MARK] A mark's rectangles (cx, cz, ux, uz, hw, hh): the
-- circle's, the arrowhead's, the label's (block(), build_lines'), the
-- boxes' labels' obstacles; the runs' labels' the first two
function E.board_mark_rects(cp, s, tm, label, block)
	local m = E.board_mark_at(cp, s, tm)
	local mx, mz = (m.base[1] + m.tip[1]) / 2, (m.base[2] + m.tip[2]) / 2
	local out = {{cx = m.cx, cz = m.cz, ux = 1, uz = 0, hw = m.r, hh = m.r},
		{cx = mx, cz = mz, ux = m.ux, uz = m.uz, hw = geom.len(m.tip[1] - mx, m.tip[2] - mz),
			hh = 0.93 * m.r}}
	out[3] = label ~= "" and block(mx + m.nx, mz + m.nz, m.lx, m.lz, label, tm, magic.HA_CENTER,
			magic.VA_CENTER) or nil
	-- (the label's the boxes' labels' alone: a run's label near it fell
	-- far off)
	if out[3] then
		out[3].mark_label = true
	end
	return out
end

-- [FP_BOARD_RUN_MARK] **A cut run's mark** (build_lines, owner its run;
-- the user: "commonly used in electrical plans in Finland"): the long
-- filled arrowhead pointing at the circle's edge, the circle with the
-- circuit's number no in it, the label (the run's cable) along the
-- arrowhead; the leg is the lane's. Its segments from n and its texts
-- marked "stub" for a PDF (cut_flags, text_flag)
function E.board_mark(cp, s, tm, col, y, add, n, no, label, text)
	local m = E.board_mark_at(cp, s, tm)
	local t, b, w = m.tip, m.base, 0.93 * m.r
	-- ([FP_CIRCUIT_LABELS] the head half as long, the run's stroke behind
	-- it: a whole arrow as long as the head was)
	local h = {(t[1] + b[1]) / 2, (t[2] + b[2]) / 2}
	add("fill", {{t[1], t[2]}, {h[1] - m.uz * w, h[2] + m.ux * w}, {h[1] + m.uz * w, h[2] - m.ux * w}},
		0, 0, col)
	add(b[1], b[2], h[1], h[2], col)
	for k = 1, 16 do
		local a0, a1 = (k - 1) * math.pi / 8, k * math.pi / 8
		add(m.cx + m.r * math.cos(a0), m.cz + m.r * math.sin(a0), m.cx + m.r * math.cos(a1),
			m.cz + m.r * math.sin(a1), col)
	end
	E.text_flag = "stub"
	text(m.cx, y, m.cz, no, tm, col, 0)
	if label ~= "" then
		text((b[1] + t[1]) / 2 + m.nx, y, (b[2] + t[2]) / 2 + m.nz, label, tm, col,
			math.deg(math.atan2(-m.lz, m.lx)))
	end
	E.text_flag = nil
	for k = n / 5 + 1, n / 5 + 18 do
		E.cut_flags[k] = "stub"
	end
end

-- [FP_RUN_LABEL_CONDUIT] A run r's conduit after its wires when over the
-- plan's smallest, least_d: " in 20 mm", else ""
function E.conduit_in(r, least_d)
	return (r.conduit_d or 0) > least_d and " in " .. r.conduit_d .. " mm" or ""
end

-- [FP_CIRCUIT_LABELS] **The runs whose wire size is said on a sheet**
-- (the user: "only one wire size label per circuit per sheet"), of the
-- runs on it (sheet: id -> true): each circuit's own size (its board
-- run's kind and section, else its most common) once per connected piece
-- of its runs there, on its run nearest the board by the feed order (its
-- nearer box's depth in the circuit's runs from the board; the same, the
-- lowest id); a run of another size each.
-- boxes: the sheet's (a PDF page's; nil all): a run leaving it joins its
-- piece by its box there, and says the size only in a piece of nothing
-- else (its label may fall on the other page).
-- simplified: a piece is joined by shared boxes
function E.size_keep(d, der, sheet, boxes)
	local function key(r)
		return tostring(r.kind) .. ":" .. tostring(r.sec)
	end
	local by_c, ids = {}, {}
	for id in pairs(der.runs) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local e = d.ents[id]
		local c = e and d.ents[e.ints.circuit]
		if c then
			local t = by_c[c.id] or {n = {}, board = {}, on = {}, all = {}, root = c.ints.board}
			by_c[c.id] = t
			local k = key(der.runs[id])
			t.n[k] = (t.n[k] or 0) + 1
			local b = e.ints.a == c.ints.board or e.ints.b == c.ints.board
			t.key = t.key or b and k or nil
			t.board[id] = b
			t.on[#t.on + 1] = sheet[id] and id or nil
			t.all[#t.all + 1] = e.ints
		end
	end
	local function here(x)
		return not boxes or boxes[x]
	end
	local keep = {}
	for _, t in pairs(by_c) do
		if not t.key then
			for k, n in pairs(t.n) do
				if not t.key or n > t.n[t.key] or n == t.n[t.key] and k < t.key then
					t.key = k
				end
			end
		end
		-- (the pieces: each box's piece, merged run by run through the
		-- sheet's boxes)
		local piece, root, spare, best = {}, {}, {}, {}
		local function find(x)
			while piece[x] and piece[x] ~= x do
				x = piece[x]
			end
			return x
		end
		for _, id in ipairs(t.on) do
			local i = d.ents[id].ints
			if here(i.a) and here(i.b) then
				local a, b = find(i.a), find(i.b)
				piece[a], piece[b] = a, a
			end
		end
		-- (each box's depth from the board, a run a step)
		local depth, q, qi = {[t.root] = 0}, {t.root}, 1
		while q[qi] do
			local v = q[qi]
			qi = qi + 1
			for _, i in ipairs(t.all) do
				local o = i.a == v and i.b or i.b == v and i.a
				if o and not depth[o] then
					depth[o], q[#q + 1] = depth[v] + 1, o
				end
			end
		end
		for _, id in ipairs(t.on) do
			local r, i = der.runs[id], d.ents[id].ints
			local p = find(here(i.a) and i.a or i.b)
			local dd = math.min(depth[i.a] or math.huge, depth[i.b] or math.huge)
			if key(r) ~= t.key then
				keep[id] = true
			elseif not t.board[id] and not (here(i.a) and here(i.b)) then
				spare[p] = spare[p] or id
			elseif not best[p] or dd < best[p] then
				root[p], best[p] = id, dd
			end
		end
		for p, id in pairs(spare) do
			root[p] = root[p] or id
		end
		for _, id in pairs(root) do
			keep[id] = true
		end
	end
	return keep
end

-- [FP_CIRCUIT_LABELS] A run's conductors but PE, N and the phases (a
-- dropped size's label: the signals alone)
function E.items_signals(items)
	local out = {}
	for _, it in ipairs(items or {}) do
		local plain = not it.group and (it.name == "PE" or it.name == "N" or it.name:match("^L[123]$"))
		out[#out + 1] = not plain and it or nil
	end
	return out
end

-- [FP_CIRCUIT_LABELS] A PDF's run label text with its cable part full
-- swapped for short (sw = {full, short}), blank lines and ends trimmed
function E.size_swap(text, sw)
	local i, j = text:find(sw[1], 1, true)
	if not i then
		return text
	end
	local t = (text:sub(1, i - 1) .. sw[2] .. text:sub(j + 1)):gsub("\n+", "\n"):gsub("^%s+", "")
	return (t:gsub("%s+$", ""))
end

-- [FP_BOARD_RUN_MARK] Whether a group's (twins') label is left out: cut,
-- not all of them selected (its marks' labels instead)
function E.board_cut_all(cuts, group, collect)
	-- (twins: while only some of them are selected, none)
	local cut, unsel = false, false
	for _, id in ipairs(group) do
		cut, unsel = cut or cuts[id] ~= nil, unsel or collect ~= nil or not S.sel[id]
	end
	return cut and unsel
end

-- [FP_BOARD_RUN_CUT] A run's cut pieces as drawn: whole while selected on
-- the screen (collect: a PDF's, any)
function E.board_cut_of(cuts, id, collect)
	return (collect or not S.sel[id]) and cuts[id] or nil
end

-- (the selected cut runs, for the lines' key: drawn whole)
function E.board_cut_sel(cuts)
	local t = {}
	for id in pairs(S.sel) do
		t[#t + 1] = cuts[id] and id or nil
	end
	table.sort(t)
	return table.concat(t, ",")
end

-- **The layer's lines made again on a zoom, not the layer**
-- ([FP_EL_2D_PERF]; the user: a zoom step ~1 FPS on a phone, a drag of a
-- box worse): build_lines keeps its lines as segments in plan mm, and
-- twins' runs as a "lane" entry (their lanes are pixels apart); this
-- makes them into the line list at 1 px, else quads as wide as line_px,
-- in the order they were drawn, from plan_paths' lanes at this zoom.
-- ([FP_RUN_LABEL_LISTS] lines_leads: which of them, by their place, are
-- a listing's leaders: 1 px always, a PDF's thinner; [FP_SYMBOLS_LAMPS_3PH]
-- lines_thick: a symbol's thick strokes, 2.5 times as wide, at 1 px
-- THICK_HW symbol units each side of their line (a PDF 2.4 times))
local lines_segs, lines_leads, lines_thick = {}, {}, {}
local function emit_lines(y)
	local _, _, drawn, _, _, _, cuts = plan_paths()
	local s = sym_unit()
	local out, tris, ftris = {}, {}, {}
	-- A line: of the line list at 1 px; thicker, a quad of two triangles
	-- (WebGL draws no lines wider than 1 px), square ends half its width
	-- past each end so that a symbol's segments meet
	local hw = line_px() / 2 * mm_per_px()
	local thin = hw <= 0.5 * mm_per_px()
	-- (a colour's components read once: each read is a call into the
	-- engine, a third of the time)
	local rgbs = {}
	local r, g, b
	local function rgb(c)
		local v = rgbs[c]
		if not v then
			v = {c.r, c.g, c.b}
			rgbs[c] = v
		end
		r, g, b = v[1], v[2], v[3]
	end
	local n, nf = 0, 0
	-- (the fills' triangles made in ftris: vert's target swapped)
	local function swap()
		tris, ftris, n, nf = ftris, tris, nf, n
	end
	local function vert(x, z)
		tris[n + 1], tris[n + 2], tris[n + 3] = W(x), y, W(z)
		tris[n + 4], tris[n + 5], tris[n + 6] = 0, 1, 0
		tris[n + 7], tris[n + 8], tris[n + 9], tris[n + 10] = r, g, b, 1
		tris[n + 11], tris[n + 12] = 0, 0
		n = n + 12
	end
	local function add(ax, az, bx, bz, c, one, wide)
		rgb(c)
		-- (a thick stroke's too: its quad under a pixel zoomed out;
		-- [FP_EL_FILL_MOUNTING] a stroke over a fill, wide 1, a quad a line
		-- wide always: drawn after the fill)
		if wide == 1 then
			wide = nil
		elseif thin or one then
			local m = #out
			out[m + 1], out[m + 2], out[m + 3] = W(ax), y, W(az)
			out[m + 4], out[m + 5], out[m + 6], out[m + 7] = r, g, b, 1
			out[m + 8], out[m + 9], out[m + 10] = W(bx), y, W(bz)
			out[m + 11], out[m + 12], out[m + 13], out[m + 14] = r, g, b, 1
			if not wide then
				return
			end
		end
		local l = geom.len(bx - ax, bz - az)
		if l == 0 then
			return
		end
		-- (a thick stroke at 1 px lines THICK_HW symbol units wide each
		-- side, plan mm: no zoom step makes it again)
		local h = wide and (thin and THICK_HW * s or 2.5 * hw) or hw
		local ux, uz = (bx - ax) / l * h, (bz - az) / l * h
		-- (wound to face up, as the dim's quad: its corners 1 3 2, 1 4 3)
		local x1, z1, x3, z3 = ax - ux - uz, az - uz + ux, bx + ux + uz, bz + uz - ux
		vert(x1, z1)
		vert(x3, z3)
		vert(ax - ux + uz, az - uz - ux)
		vert(x1, z1)
		vert(bx + ux - uz, bz + uz + ux)
		vert(x3, z3)
	end
	local sg = lines_segs
	for k = 1, #sg, 5 do
		if sg[k] == "lane" then
			-- ([FP_BOARD_RUN_MARK] a cut run's leg)
			local cp, col = E.board_cut_of(cuts, sg[k + 1]), sg[k + 2]
			for _, pts in ipairs(cp and {cp[4]} or {drawn[sg[k + 1]]}) do
				if sg[k + 3] then
					dashes(pts, col, s, add)
				else
					for j = 2, #pts do
						add(pts[j - 1][1], pts[j - 1][2], pts[j][1], pts[j][2], col)
					end
				end
			end
		elseif sg[k] == "dot" then
			-- ([FP_TICK_N_PE] a filled dot: chords a line's width apart; 1 px
			-- lines at least 12, as a zoom with them does not come here
			-- again and their symbols stay under 48 px, a dot 5.8 px across)
			local cx, cz, r = sg[k + 1], sg[k + 2], sg[k + 3]
			local m = math.max(thin and 12 or 1, math.min(64, math.ceil(r / hw)))
			for j = 1, m do
				local q = r * ((2 * j - 1) / m - 1)
				local h = math.sqrt(r * r - q * q)
				add(cx - h, cz + q, cx + h, cz + q, sg[k + 4])
			end
		elseif sg[k] == "fill" then
			-- [FP_EL_FILL_MOUNTING] a convex outline filled: a fan of
			-- triangles, wound as the quads (clockwise in x, z) whichever way
			-- its points go
			local p = sg[k + 1]
			local a = 0
			for j = 1, #p do
				local q = p[j % #p + 1]
				a = a + p[j][1] * q[2] - q[1] * p[j][2]
			end
			local f = a > 0 and 1 or 0
			rgb(sg[k + 4])
			swap()
			for j = 2, #p - 1 do
				vert(p[1][1], p[1][2])
				vert(p[j + f][1], p[j + f][2])
				vert(p[j + 1 - f][1], p[j + 1 - f][2])
			end
			swap()
		else
			local t = lines_thick[(k - 1) / 5 + 1]
			if t == 1 then
				swap()
			end
			add(sg[k], sg[k + 1], sg[k + 2], sg[k + 3], sg[k + 4], lines_leads[(k - 1) / 5 + 1], t)
			if t == 1 then
				swap()
			end
		end
	end
	lines_n, thick_n, fill.n = #out, #tris, #ftris
	if fill.n > 0 then
		buildat.set_triangle_geometry(fill.node, ftris)
		fill.node:GetComponent("CustomGeometry"):SetMaterial(0, top_materials.fill)
	end
	if lines_n > 0 then
		buildat.set_line_geometry(lines_node, out)
		lines_node:GetComponent("CustomGeometry"):SetMaterial(0, top_materials.lines)
	end
	if thick_n > 0 then
		buildat.set_triangle_geometry(thick_node, tris)
		thick_node:GetComponent("CustomGeometry"):SetMaterial(0, top_materials.lines)
	end
end

local function build_lines(y)
	local d = doc()
	local der = E.elec_derived()
	local st = settings()
	local s = sym_unit()
	local tm, lb = st.el_text, st.el_labels
	local grey = st.el_exist == 1
	-- ([FP_RUN_LABEL_CONDUIT] the plan's smallest conduit as auto sizing
	-- takes it: a standard size at or over the setting)
	local least_d = el.conduit_size({}, 0, st.el_conduit_d or 16, st.el_conduit_max or 50)
	local function on(bit)
		return el.bit(lb, bit)
	end
	-- The lines, in plan mm, for emit_lines (wide: a symbol's thick stroke)
	local segs = {}
	local thick = {}
	lines_thick = thick
	local function add(ax, az, bx, bz, c, wide)
		local n = #segs
		segs[n + 1], segs[n + 2], segs[n + 3], segs[n + 4], segs[n + 5] = ax, az, bx, bz, c
		if seg_owners then
			seg_owners[n / 5 + 1] = owner
		end
		thick[n / 5 + 1] = wide
	end
	labels_node:Remove()
	labels_node = scene:CreateChild("ElecLabels")
	local counts = {}
	local function count(kind)
		counts[kind] = (counts[kind] or 0) + 1
	end
	-- **Where the labels go** (the user's plan: a box's name and height over
	-- the next box's, a run's conductors over a box's): the symbols first,
	-- then each box's label block, then each run's, each at the first of a
	-- few candidate places that meets no symbol (but its own box's) and no
	-- block placed before it, else at the first, where it went before
	-- simplified: every block against the blocks and symbols near it (a
	-- grid, below); the candidates a short fixed list; the
	-- leaders and the warnings' markers no obstacles, the runs' lines to
	-- the runs' labels only (wires), and so the walls (the ones near the
	-- run placed)
	local syms, blocks, wires, near = {}, {}, {}, {}
	-- ([FP_RUN_LABEL_LISTS] the ticks drawn)
	local ticked = {}
	-- [FP_LABEL_NEAR_OWN] The symbols, the blocks and the runs' lines (by
	-- run too, mine) in the cells of a grid, G mm: a rectangle in those its
	-- reach covers, a line in those within its clearance of points along
	-- it (a slanted one not in its whole bounding box); around: those in
	-- the cells within pad of a rectangle's reach, each once (free() and
	-- the nearness tests: a few each, not all; the blocks as placed, those
	-- since the last free() added at the next; the listings' taken out
	-- after)
	local G, sym_cells, wire_cells, block_cells, mine = 4 * s + 4 * tm, {}, {}, {}, {}
	local stamp, gridded, tgridded, tick_cells, NONE = 0, 0, 0, {}, {}
	local function cell_put(cells, q, x0, z0, x1, z1)
		for i = math.floor(x0 / G), math.floor(x1 / G) do
			cells[i] = cells[i] or {}
			for j = math.floor(z0 / G), math.floor(z1 / G) do
				local l = cells[i][j] or {}
				if l[#l] ~= q then
					cells[i][j], l[#l + 1] = l, q
				end
			end
		end
	end
	local function cell_add(cells, q)
		local ex, ez = reach_xz(q)
		cell_put(cells, q, q.cx - ex, q.cz - ez, q.cx + ex, q.cz + ez)
	end
	local function cell_line(cells, q, pad)
		-- (points G/2 apart: the line within G/4 of one)
		local n = math.ceil(4 * q.hw / G)
		pad = pad + G / 4
		for k = 0, n do
			local t = q.hw * (2 * k / math.max(n, 1) - 1)
			local x, z = q.cx + q.ux * t, q.cz + q.uz * t
			cell_put(cells, q, x - pad, z - pad, x + pad, z + pad)
		end
	end
	local function around(cells, r, pad)
		stamp = stamp + 1
		local out, ex, ez = {}, reach_xz(r)
		for i = math.floor((r.cx - ex - pad) / G), math.floor((r.cx + ex + pad) / G) do
			local col = cells[i]
			for j = math.floor((r.cz - ez - pad) / G), math.floor((r.cz + ez + pad) / G) do
				for _, q in ipairs(col and col[j] or NONE) do
					if q.stamp ~= stamp then
						q.stamp, out[#out + 1] = stamp, q
					end
				end
			end
		end
		return out
	end
	-- [FP_PDF_RUN_LABEL_FRAME] A PDF's (el_frames: each run's pages'
	-- drawings {x0, z0, x1, z1}, plan mm): a run's label inside one of its
	-- pages' drawings and across the edge of none (wholly off one: there
	-- the run leaves the page; uncut: off them all will do); none given,
	-- anywhere
	-- simplified: by the label's bounding box: a turned label just off a
	-- drawing's corner counts as across it
	local frames = st.el_frames
	local function framed(r, _, run, off)
		local fs = frames and frames[run]
		if not fs then
			return true
		end
		local ex, ez = reach_xz(r)
		local x0, z0, x1, z1 = r.cx - ex, r.cz - ez, r.cx + ex, r.cz + ez
		local inside = false
		for _, f in ipairs(fs) do
			local within = x0 >= f[1] and z0 >= f[2] and x1 <= f[3] and z1 <= f[4]
			if not within and x1 > f[1] and x0 < f[3] and z1 > f[2] and z0 < f[4] then
				return false
			end
			inside = inside or within
		end
		return inside or off
	end
	local function uncut(r, _, run)
		return framed(r, nil, run, true)
	end
	local function off_walls(r, _, run)
		for _, q in ipairs(near) do
			if overlap(r, q) then
				return false
			end
		end
		return framed(r, nil, run)
	end
	-- [FP_LABEL_NEAR_OWN] (the user's: a label nearer another run was
	-- taken for its) whether run's label block r lies no nearer another
	-- run's line going its way (within 30°: one crossing it steeper reads
	-- apart) and no nearer another run's ticks than its own run's line
	-- (that to NEAR at most: a run's labels lie that near it); whether a
	-- box's label block r lies no nearer another box's symbol than its own
	-- symbol, sym
	-- simplified: the ticks of the runs labelled before it only (its own
	-- not yet drawn)
	local NEAR = 6 * s + 4 * tm
	local function near_run(r, run)
		local d = NEAR
		for _, q in ipairs(mine[run] or NONE) do
			d = apart(r, q, d)
		end
		for _, q in ipairs(around(wire_cells, r, d)) do
			if q.run ~= run and math.abs(q.ux * r.ux + q.uz * r.uz) > 0.866 and apart(r, q, d) < d then
				return false
			end
		end
		for _, q in ipairs(around(tick_cells, r, d)) do
			if apart(r, q, d) < d then
				return false
			end
		end
		return true
	end
	-- [FP_PDF_EXITS_MARGIN] Off a PDF's markers' arrowheads on the pages
	-- drawing id (q.on; none given, all) (r a label's rectangle; with a
	-- run's middle mx mz ux uz, its ticks' too)
	-- simplified: the ticks' as eight's, the most
	local function off_heads(r, id, mx, mz, ux, uz)
		for _, q in ipairs(st.el_heads or {}) do
			if (not id or q.on[id]) and (r and overlap(r, q) or mx and overlap({cx = mx, cz = mz,
					ux = ux, uz = uz, hw = 2.3 * s, hh = 0.82 * s}, q)) then
				return false
			end
		end
		return true
	end
	local function near_box(r, sym)
		local d = sym and apart(r, sym, math.huge) or math.huge
		if d == math.huge then
			return true
		end
		for _, q in ipairs(around(sym_cells, r, d)) do
			if q ~= sym and apart(r, q, d) < d then
				return false
			end
		end
		return true
	end
	-- (a run's label: [FP_LABEL_NEAR_OWN] another run's line may cross it
	-- at 45° or more (the user: "Crossing another run with the label at
	-- enough of an angle makes the label discernible from that other run
	-- even as it's directly covering it"), not its ticks)
	local function crossed(r, q, run)
		return overlap(r, q.run == run and q or q.wide) and (q.run == run or not run or
				math.abs(q.ux * r.ux + q.uz * r.uz) > 0.7071)
	end
	-- (the blocks and ticks placed since the last call into the grid)
	local function sync()
		for k = gridded + 1, #blocks do
			cell_add(block_cells, blocks[k])
		end
		for k = tgridded + 1, #ticked do
			cell_add(tick_cells, ticked[k])
		end
		gridded, tgridded = #blocks, #ticked
	end
	-- [FP_LABEL_NEAR_OWN] Whether n ticks at mx mz going ux uz land on no
	-- label placed before (one may lie across this run, crossings allowed)
	-- simplified: as if marked, the most a bar or ball reaches; tested only
	-- for place()'s spots free() takes and level()'s free one: a stack
	-- run's (aw), place()'s fallbacks (off_walls, framed, uncut), level()'s
	-- wall, inside and off spots and a listing's lands may still have their
	-- ticks on a label. To cover them: this test in those candidates'
	-- checks too (a stack run's per candidate, a land's in the listings'
	-- fits()), each falling back as now where none passes
	local function ticks_free(n, mx, mz, ux, uz)
		if n == 0 then
			return true
		end
		sync()
		local r = {cx = mx, cz = mz, ux = ux, uz = uz, hw = (n - 1) * 0.25 * s + 0.55 * s, hh = 0.82 * s}
		for _, q in ipairs(around(block_cells, r, 0)) do
			if overlap(r, q) then
				return false
			end
		end
		return true
	end
	local function free(r, own, run)
		for _, q in ipairs(around(sym_cells, r, 0)) do
			if q.id ~= own and overlap(r, q) then
				return false
			end
		end
		sync()
		for _, q in ipairs(around(block_cells, r, 0)) do
			if overlap(r, q) and not (run and q.mark_label) then
				return false
			end
		end
		if not off_heads(r, run or own) then
			return false
		end
		for _, q in ipairs(around(wire_cells, r, 0)) do
			if crossed(r, q, run) then
				return false
			end
		end
		for _, q in ipairs(run and around(tick_cells, r, 0) or NONE) do
			if overlap(r, q) then
				return false
			end
		end
		return not run or off_walls(r, nil, run) and near_run(r, run)
	end
	-- ([FP_RUN_LABEL_LISTS] what run's rectangles rs meet, as free() sees
	-- it, "label, line": a label with no free spot's, for a check;
	-- [FP_LABEL_NEAR_OWN] "other run" nearer another run than its own)
	local function met(rs, run)
		local t = {}
		for _, r in ipairs(rs) do
			for _, q in ipairs(syms) do
				t.symbol = t.symbol or overlap(r, q)
			end
			for _, q in ipairs(blocks) do
				local mine = false
				for _, o in ipairs(rs) do
					mine = mine or o == q
				end
				t.label = t.label or not mine and not q.mark_label and overlap(r, q)
			end
			for _, q in ipairs(wires) do
				if crossed(r, q, run) then
					t[q.run == run and "own line" or "line"] = true
				end
			end
			for _, q in ipairs(ticked) do
				t.ticks = t.ticks or overlap(r, q)
			end
			for _, q in ipairs(near) do
				t.wall = t.wall or overlap(r, q)
			end
			t.frame = t.frame or not framed(r, nil, run)
			t["other run"] = t["other run"] or not near_run(r, run)
		end
		local out = {}
		for _, k in ipairs({"symbol", "label", "own line", "line", "ticks", "wall", "frame",
				"other run"}) do
			out[#out + 1] = t[k] and k or nil
		end
		return table.concat(out, ", ")
	end
	-- ([FP_RUN_LABEL_LISTS] whether rectangles all lie inside one of run's
	-- pages' drawings, a PDF's: a listing, a leader and its land on the
	-- same page)
	local function together(run, ...)
		local fs = frames and frames[run]
		if not fs then
			return true
		end
		for _, f in ipairs(fs) do
			local all = true
			for _, r in ipairs({...}) do
				local ex, ez = reach_xz(r)
				all = all and r.cx - ex >= f[1] and r.cz - ez >= f[2] and r.cx + ex <= f[3] and
						r.cz + ez <= f[4]
			end
			if all then
				return true
			end
		end
		return false
	end
	-- The first free of the candidates {x, z, ha, va, rects...}, else the
	-- first; its rectangles placed; whether it was free (avoid off: yes)
	local function pick(cands, own, sym)
		local c, found = cands[1], not avoid
		for k = 1, avoid and #cands or 0 do
			local ok = true
			for j = 5, #cands[k] do
				ok = ok and free(cands[k][j], own)
			end
			if ok then
				c, found = cands[k], true
				break
			end
		end
		-- [FP_LABEL_NEAR_OWN] (the user's) that one nearer another box's
		-- symbol than its own: the candidates by how far the other symbols
		-- are (to 2 units and 2 em; the farthest side first), the first free
		-- one nearer its own; none, not free (a listing's entry, else where
		-- it went)
		if found and avoid and not near_box(c[5], sym) then
			local by, lim = {}, 2 * s + 2 * tm
			for k, cd in ipairs(cands) do
				local far = lim
				for _, q in ipairs(around(sym_cells, cd[5], lim)) do
					far = q ~= sym and apart(cd[5], q, far) or far
				end
				by[k] = {cd, far, k}
			end
			table.sort(by, function(a, b) return a[2] > b[2] or a[2] == b[2] and a[3] < b[3] end)
			found = false
			for _, o in ipairs(by) do
				if free(o[1][5], own) and near_box(o[1][5], sym) then
					c, found = o[1], true
					break
				end
			end
		end
		for j = 5, #c do
			c[j].own = own
			blocks[#blocks + 1] = c[j]
		end
		return c, found
	end
	-- ([FP_BOARD_RUN_MARK] the cut runs' marks first: the boxes' labels
	-- off them)
	local _, _, _, _, _, _, mk = plan_paths()
	local marks, later = {}, {}
	for id, cp in pairs(mk) do
		local r = der.runs[id]
		for _, q in ipairs(E.board_cut_of(mk, id, seg_owners) and r and
				E.board_mark_rects(cp, s, tm, on(2) and r.cable .. E.conduit_in(r, least_d) or "", block) or
				NONE) do
			blocks[#blocks + 1], marks[#marks + 1] = q, q
		end
	end
	-- The boxes: a box on no circuit the filter shows faint, unlabelled
	local shown = boxes_shown()
	local here_boxes = boxes_here()
	for _, b in ipairs(here_boxes) do
		local i = b.e.ints
		owner = b.id
		local ux, uz, vx, vz = b.ux, b.uz, b.vx, b.vz
		-- ([FP_EL_FILL_MOUNTING] its circuit's colour; black on several or
		-- none: boxes_here's circuit)
		local col = not shown[b.id] and FAINT or grey and i.exist == 1 and EXIST or
				b.circuit and circuit_color(b.circuit) or TEXT
		local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
		-- ([FP_BOX_LABEL_LISTS] its strokes kept, {ax, az, bx, bz} each: a
		-- listing's leader ends on one)
		local strokes = {}
		-- ([FP_EL_FILL_MOUNTING] a stroke over a fill white, as wide as a
		-- line: wide 1, emit_lines; a fill "fill", its outline's points)
		local tx = symbol(function(ax, az, bx, bz, wide, white)
			-- (a thick stroke's half width past its line, THICK_HW or less)
			local m = wide and THICK_HW or 0
			x0, x1 = math.min(x0, ax - m, bx - m), math.max(x1, ax + m, bx + m)
			z0, z1 = math.min(z0, az - m, bz - m), math.max(z1, az + m, bz + m)
			local k = {b.x + (ux * ax + vx * az) * s, b.z + (uz * ax + vz * az) * s,
				b.x + (ux * bx + vx * bz) * s, b.z + (uz * bx + vz * bz) * s}
			strokes[#strokes + 1] = k
			add(k[1], k[2], k[3], k[4], white or col, wide or white and 1)
		end, b.e, der.gangs, function(pts)
			local q = {}
			for j, p in ipairs(pts) do
				q[j] = {b.x + (ux * p[1] + vx * p[2]) * s, b.z + (uz * p[1] + vz * p[2]) * s}
			end
			add("fill", q, 0, 0, col)
		end, b)
		-- [FP_EQUIP_CODE] Its code in it along the wall, read from below or
		-- the right as a run's label ("in <id>" its owner: a PDF draws it
		-- where it is, not as the box's label)
		if tx then
			owner = "in " .. b.id
			local lx, lz = label_u(ux, uz)
			text3d(b.x + (ux * tx.u + vx * tx.v) * s, y, b.z + (uz * tx.u + vz * tx.v) * s,
					tx.text, tx.em * s, tx.col or col, math.deg(math.atan2(-lz, lx)))
			owner = b.id
			count("code")
		end
		b.x0, b.z0, b.x1, b.z1 = x0, z0, x1, z1
		local cu, cv = (x0 + x1) / 2 * s, (z0 + z1) / 2 * s
		syms[#syms + 1] = {id = b.id, cx = b.x + ux * cu + vx * cv,
			cz = b.z + uz * cu + vz * cv, ux = ux, uz = uz, hw = (x1 - x0) / 2 * s,
			hh = (z1 - z0) / 2 * s, strokes = strokes}
		b.sym = syms[#syms]
		cell_add(sym_cells, b.sym)
		-- A stack's leader, from the wall's point to its column
		if b.lead then
			add(b.wx, b.wz, b.x, b.z, col)
		end
		count("box")
		if col == EXIST then
			count("exist_box")
		end
		if not shown[b.id] then
			count("faint")
		end
	end
	-- ([FP_RUN_LABEL_LISTS] the labels with no free spot, the boxes' first)
	local left = {}
	-- Their labels: the name, the inserts, the height
	for _, b in ipairs(here_boxes) do
		local i = b.e.ints
		owner = b.id
		local lines = {}
		-- (a board's and an equipment box's given name always, as before;
		-- with Box label off an unnamed box's what the panels call it,
		-- "switch box 42", so that it is found from the runs' and controls'
		-- lists: the user) [FP_BOX_LABEL] Its label first on the line, "5-K1
		-- Living room"; after a label no generated name: [FP_AUTO_BOX_LABEL]
		-- an unlabelled box's auto label "4-*257" with its given name, an
		-- unnamed one's "4-*257" alone (the user)
		local named = on(32) or b.e.strs.name ~= "" and (i.role == R.board or
				i.role == R.equipment)
		local lab = shown[b.id] and on(256) and el.box_label(d.ents, b.id, true) or ""
		if lab ~= "" then
			lines[#lines + 1] = named and b.e.strs.name ~= "" and lab .. " " ..
					b.e.strs.name or lab
			count("label")
		elseif shown[b.id] and named then
			lines[#lines + 1] = el.box_name(d.ents, b.id, true)
			count("name")
			if b.e.strs.name == "" then
				count("unnamed")
			end
		end
		if shown[b.id] and on(64) and el.CONTROLLERS[i.role] then
			lines[#lines + 1] = inserts_short(der, b.e)
			count("inserts")
		end
		-- (a stacked box's always: its place in the column says only its
		-- order)
		if shown[b.id] and (on(16) or b.stack) and i.wall ~= 0 then
			lines[#lines + 1] = "h " .. i.height
			count("height")
		end
		if shown[b.id] and i.unchecked == 1 then
			lines[#lines + 1] = "unchecked"
		end
		-- ([FP_PDF_EXPORT] a PDF's page: its label alone, else
		-- [FP_AUTO_BOX_LABEL] its auto label and its own name, "4-*257 Hall",
		-- the PDF shortening it to "4-*257" where that does not fit; the rest
		-- in the PDF's box table)
		if seg_owners then
			local l = el.box_label(d.ents, b.id)
			lines = {l ~= "" and l or el.box_label(d.ents, b.id, true) ..
					(b.e.strs.name ~= "" and " " .. b.e.strs.name or "")}
		end
		-- First beside the symbol along the wall, up or right on the screen,
		-- off the runs that leave the box into the room; then the other
		-- side, into the room past the symbol, and each a step further. A
		-- ceiling box's up and right of it, off the runs that leave it
		-- straight; then its other corners and sides.
		-- ([FP_BOARD_RUN_MARK] one whose first spot is on a mark's after
		-- the runs' labels: else it took a run's label's spot beside its
		-- run, that label falling into a listing)
		local function lab(late)
			local text = table.concat(lines, "\n")
			local cands = {}
			local function cand(x, z, ha, va)
				cands[#cands + 1] = {x, z, ha, va, block(x, z, 1, 0, text, tm, ha, va)}
			end
			if not b.wall then
				local mx, mz = (b.x0 + b.x1) / 2, (b.z0 + b.z1) / 2
				for _, c in ipairs({{0.9, 0.9, 1, 1}, {-0.9, 0.9, -1, 1}, {0.9, -0.9, 1, -1},
						{-0.9, -0.9, -1, -1}, {b.x1 + 0.3, mz, 1, 0}, {b.x0 - 0.3, mz, -1, 0},
						{mx, b.z1 + 0.3, 0, 1}, {mx, b.z0 - 0.3, 0, -1}}) do
					cand(b.x + c[1] * s, b.z + c[2] * s, align(c[3], c[4]))
				end
			else
				local ux, uz = label_u(b.ux, b.uz)
				local vx, vz = b.vx, b.vz
				local ha, va = magic.HA_LEFT, vz > 0 and magic.VA_BOTTOM or magic.VA_TOP
				if math.abs(vx) > math.abs(vz) then
					ha, va = vx > 0 and magic.HA_LEFT or magic.HA_RIGHT, magic.VA_BOTTOM
				end
				cand(b.x + ux * 2.4 * s + vx * 0.3 * s, b.z + uz * 2.4 * s + vz * 0.3 * s,
						ha, va)
				-- The block's reach along the wall and into the room, in units
				local r = block(0, 0, 1, 0, text, tm, magic.HA_CENTER, magic.VA_CENTER)
				local lu = 2 * (r.hw * math.abs(ux) + r.hh * math.abs(uz)) / s
				local lv = 2 * (r.hw * math.abs(vx) + r.hh * math.abs(vz)) / s
				-- {along, into, which way the block goes along, into}
				for _, c in ipairs({{-2.4, 0.3, -1, 1}, {0, b.z1 + 0.3, 0, 1},
						{2.7 + lu, 0.3, 1, 1}, {-2.7 - lu, 0.3, -1, 1},
						{0, b.z1 + 0.6 + lv, 0, 1}}) do
					cand(b.x + (ux * c[1] + vx * c[2]) * s, b.z + (uz * c[1] + vz * c[2]) * s,
							align(ux * c[3] + vx * c[4], uz * c[3] + vz * c[4]))
				end
			end
			for _, q in ipairs(late and NONE or marks) do
				if overlap(cands[1][5], q) then
					later[#later + 1] = lab
					return
				end
			end
			local c, ok = pick(cands, b.id, b.sym)
			local function last()
				owner = b.id
				text3d(c[1], y, c[2], text, tm, TEXT, 0, c[3], c[4])
			end
			-- (a PDF's box on none of its pages at this scale: where it went,
			-- it is not drawn)
			if ok or not listing or frames and not frames[b.id] then
				last()
			else
				-- [FP_BOX_LABEL_LISTS] None free: a listing's entry as a run's
				-- below (its blocks where it went kept till then), its text the
				-- label's lines on one line (a PDF's with the height its page
				-- adds, "4-*257 Hall h1050"), wrapped; its leader to the nearest
				-- of its symbol's strokes' ends and middles; no run, no ticks
				-- simplified: those points, not the nearest point of a stroke
				local q, lands, bl = b.sym, {}, {}
				for _, k in ipairs(q.strokes) do
					for _, f in ipairs({0, 0.5, 1}) do
						local x, z = k[1] + (k[3] - k[1]) * f, k[2] + (k[4] - k[2]) * f
						lands[#lands + 1] = {p = {x, z}, r = {cx = x, cz = z, ux = 1, uz = 0, hw = 0, hh = 0}}
					end
				end
				for j = 5, #c do
					bl[#bl + 1] = c[j]
				end
				local h = seg_owners and i.wall ~= 0 and " h" .. i.height or ""
				left[#left + 1] = {id = b.id, box = true, pts = {}, group = {}, col = TEXT, bl = bl,
					at = {{q.cx, q.cz, 1, 0, 0}}, lands = lands,
					text = wrap({table.concat(lines, "  ") .. h}),
					last = function()
						for _, r in ipairs(bl) do
							blocks[#blocks + 1] = r
						end
						last()
					end}
			end
		end
		if #lines > 0 then
			lab()
		end
	end
	-- The runs, bowed (plan_paths): solid in a cavity, dashed on a
	-- surface; a slanted tick a conductor (to eight) across the curve, and
	-- there the labels: the circuit, the cable and the length over the run,
	-- the conductors under it, along it and read from the left or from
	-- below. **Where they meet nothing** (a symbol, a label placed, another
	-- run's line nearer than their own, their own run's line): half way
	-- along, or the first of two fifths, three fifths and so on to a fifth
	-- from an end; at each over and under the run, else both on one side
	-- of it, else both on the other (the user: off a crowded side, so that
	-- a run pulled away from a tight spot has its labels on the open side
	-- of its curve, next to it); only then all that 2 or 4 symbol units
	-- further off the curve (a short run's past its boxes' blocks).
	-- simplified: a label straight along the curve's direction there
	-- A run within a stack beside its column (plan_paths), its labels on
	-- the side away from it, level at its middle, else (the user: over
	-- the next stack along the wall) along it out from the wall, else so
	-- in one line; a tick to each symbol. Twins
	-- (plan_paths) each in its lane, their labels and ticks once along
	-- the shared curve, at the first's turn: each label's values joined
	-- by " + " in circuit order ("1: MMJ 3x1.5S + 2: MMJ 3x1.5S", "1 + 2"
	-- with the cable off, "N L2 + N L3"; one length if
	-- they are the same), in the text's colour; each one's ticks in its
	-- colour.
	local _, away, drawn, _, _, twins, cuts = plan_paths()
	-- [FP_CIRCUIT_LABELS] (the screen's one sheet: the sizes said; a
	-- PDF's each run's cable label and what is left of it without the
	-- size, size_swaps, for its pages to choose)
	local one_size = st.el_one_size ~= 0
	local sized = one_size and not seg_owners and E.size_keep(d, der, drawn)
	E.size_swaps = {}
	label_at, label_text, lines_twins = {}, {}, next(twins) ~= nil
	-- ([FP_BOARD_RUN_CUT] a PDF's lines and texts drawn on a page cutting
	-- its board runs only, "stub", by their place: elec_collect)
	E.cut_flags = {}
	-- The runs' lines as the labels' obstacles: each curve's fourth points
	-- joined (a run's twins one run); wide, another run's line as far off
	-- as the labels' own (the user: a label nearer another run was taken
	-- for its)
	local clr = 0.8 * s + 0.15 * tm
	-- (twins' along their shared curve, not their lanes: the labels the
	-- same on any zoom)
	for id, p in pairs(drawn) do
		local own = twins[id] and twins[id].ids[1] or id
		p = twins[id] and twins[id].pts or p
		for j = 1, #p - 1, 4 do
			local a, q = p[j], p[math.min(j + 4, #p)]
			local l = geom.len(q[1] - a[1], q[2] - a[2])
			if l > 0 then
				local w = {cx = (a[1] + q[1]) / 2, cz = (a[2] + q[2]) / 2,
					ux = (q[1] - a[1]) / l, uz = (q[2] - a[2]) / l, hw = l / 2, hh = 0, run = own}
				w.wide = {cx = w.cx, cz = w.cz, ux = w.ux, uz = w.uz, hw = w.hw + clr, hh = clr}
				wires[#wires + 1] = w
				cell_line(wire_cells, w, clr)
				mine[own] = mine[own] or {}
				table.insert(mine[own], w)
			end
		end
	end
	-- The walls as the runs' labels' obstacles (the user's: close boxes on
	-- a wall had a label past its line, in the next room): each wall's
	-- rectangle; a run's those within the reach of its labels
	local walls = {}
	for _, w in ipairs(d.of_type("wall")) do
		local f = el.wall_line(d.ents, w.id, geom)
		if f and d.ents[w.ints.a].ints.layout == S.layout then
			local o = (f.lo - f.ro) / 2
			walls[#walls + 1] = {cx = f.ax + f.ux * f.len / 2 - f.uz * o,
				cz = f.az + f.uz * f.len / 2 + f.ux * o, ux = f.ux, uz = f.uz,
				hw = f.len / 2, hh = (f.lo + f.ro) / 2}
		end
	end
	local reach = 6 * s + 4 * tm
	local function near_walls(pts)
		local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
		for _, p in ipairs(pts) do
			x0, z0 = math.min(x0, p[1]), math.min(z0, p[2])
			x1, z1 = math.max(x1, p[1]), math.max(z1, p[2])
		end
		local out = {}
		for _, q in ipairs(walls) do
			local ex, ez = reach_xz(q)
			if q.cx + ex > x0 - reach and q.cx - ex < x1 + reach and
					q.cz + ez > z0 - reach and q.cz - ez < z1 + reach then
				out[#out + 1] = q
			end
		end
		return out
	end
	local byid = {}
	for _, b in ipairs(here_boxes) do
		byid[b.id] = b
	end
	local ids = {}
	for id in pairs(drawn) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local r, e = der.runs[id], d.ents[id]
		owner = id
		local pts = drawn[id]
		local aw = away[id]
		local c = d.ents[e.ints.circuit]
		local col = grey and r.exist and EXIST or circuit_color(c)
		count("run")
		if col == EXIST then
			count("exist_run")
		end
		-- ([FP_BOARD_RUN_CUT] a cut run's as a lane's: its pieces)
		local cp = E.board_cut_of(cuts, id, seg_owners)
		if twins[id] or cp then
			local n = #segs
			segs[n + 1], segs[n + 2], segs[n + 3], segs[n + 4], segs[n + 5] =
					"lane", id, col, e.ints.route >= 3, 0
			if seg_owners then
				seg_owners[n / 5 + 1] = id
			end
		elseif e.ints.route >= 3 then
			dashes(pts, col, s, add)
		else
			for j = 2, #pts do
				add(pts[j - 1][1], pts[j - 1][2], pts[j][1], pts[j][2], col)
			end
		end
		if aw then
			for _, m in ipairs({pts[1], pts[#pts]}) do
				add(m[1], m[2], m[1] - aw[1] * 0.8 * s, m[2] - aw[2] * 0.8 * s, col)
			end
		end
		if cp then
			local c = d.ents[e.ints.circuit]
			E.board_mark(cp, s, tm, col, y, add, #segs, E.clabel(c),
				on(2) and r.cable .. E.conduit_in(r, least_d) or "", text3d)
		end
		local tw = twins[id]
		-- ([FP_BOARD_RUN_MARK] none along cut runs: their marks' instead)
		if (not tw or tw.ids[1] == id) and not E.board_cut_all(cuts, tw and tw.ids or {id}, seg_owners) then
			local group = tw and tw.ids or {id}
			if tw then
				pts, col = tw.pts, TEXT
			end
			near = near_walls(pts)
			local function joined(f)
				local t, same = {}, true
				for i, m in ipairs(group) do
					t[i] = f(der.runs[m], d.ents[d.ents[m].ints.circuit])
					same = same and t[i] == t[1]
				end
				return t, same
			end
			local _, _, _, _, long = middle(pts)
			-- (how many ticks it will have, to eight a run: ticks_free's)
			local tn = 0
			for _, m in ipairs(long > 0 and group or {}) do
				tn = tn + math.min(der.runs[m].count or 0, 8)
			end
			-- A label as wide as the curve between its boxes' symbols at
			-- most (a character half its em), the text smaller to fit (1.5
			-- units off each end's point; a wall box's end that far in
			-- already: symbol_ends)
			-- simplified: shrunk, to half the text at least ([FP_PDF_ROOM_SPLIT]
			-- a PDF's to el_text_min, 2 mm on paper; short: not fitting so,
			-- nor at the width the PDF squeezes it to at most, least_w)
			-- (each end against its own box's point, a stacked one's in its
			-- column; a twin's curve may run from b)
			local ha, hb, p1, pn = byid[e.ints.a], byid[e.ints.b], pts[1], pts[#pts]
			local function off(h, p)
				return h and h.wall and geom.len(p[1] - h.x, p[2] - h.z) or 0
			end
			local room = long - 3 * s + math.min(off(ha, p1) + off(hb, pn), off(ha, pn) + off(hb, p1))
			local least, short = st.el_text_min or 0.5 * tm, false
			local function fit(lines)
				local n, w = 0, 0
				for _, l in ipairs(lines) do
					n = math.max(n, #l)
					w = least_w and math.max(w, least_w(l)) or 0
				end
				if n == 0 then
					return tm
				end
				local f = room / (0.5 * n)
				short = short or f < least or w > room
				return math.max(least, math.min(tm, f))
			end
			local num, over = {}, {}
			-- ([FP_PDF_EXPORT] a PDF's page: no circuit number between two
			-- labelled boxes, whose labels say it)
			local nr = on(4) and not (seg_owners and el.box_label(d.ents, e.ints.a) ~= "" and
					el.box_label(d.ents, e.ints.b) ~= "")
			local function number(mc)
				return E.clabel(mc)
			end
			-- ([FP_RUN_LABEL_ONE_LINE] with the cable, each circuit's number
			-- before its own: "1: ML 1.5 mm2 x3 + 2: ...")
			-- ([FP_RUN_LABEL_LISTS] each circuit's values kept for a listing's
			-- entry: cab, lens, conds)
			local cab, lens, same_len, unchk, conds = {}, nil, true, false, nil
			-- ([FP_CIRCUIT_LABELS] the screen's: a group's size dropped while
			-- none of its runs says it)
			E.size_drop = sized and true
			for _, m in ipairs(sized and group or {}) do
				E.size_drop = E.size_drop and not sized[m]
			end
			if on(2) then
				cab = joined(function(m, mc)
					return (nr and number(mc) .. ": " or "") .. m.cable
				end)
				-- [FP_RUN_LABEL_CONDUIT] a conduit over the plan's smallest
				-- after the wires, " in 20 mm"; once at the end for runs in
				-- one conduit (one tube), a listing's entry each its own
				local tube = joined(function(m)
					return E.conduit_in(m, least_d)
				end)
				local _, one = joined(function(m) return m.tube or "" end)
				local t = {}
				for i, c in ipairs(cab) do
					t[i], cab[i] = c .. (one and "" or tube[i]), c .. tube[i]
				end
				-- ([FP_CIRCUIT_LABELS] without the size: the conduit alone)
				-- simplified: twins' sizes said or dropped together
				local full = table.concat(t, " + ") .. (one and tube[1] or "")
				local short = (one and tube[1] or table.concat(tube)):gsub("^%s+", "")
				-- (a listing's entries the same: each circuit's conduit alone;
				-- a PDF's both, its pages choosing by the group)
				local cs = {}
				for i, c in ipairs(tube) do
					cs[i] = c:gsub("^%s+", "")
				end
				E.size_swaps[id] = one_size and seg_owners and {full, short, group = group, cab = cs} or nil
				local drop = E.size_drop
				cab = drop and cs or cab
				over[#over + 1] = (drop and short or full) ~= "" and (drop and short or full) or nil
				count("cable")
			end
			if nr then
				if not on(2) then
					cab = joined(function(_, mc) return number(mc) end)
					num[#num + 1] = table.concat(cab, " + ")
				end
				count("circuit")
			end
			if on(8) then
				lens, same_len = joined(function(m) return string.format("%.1f m", m.len / 1000) end)
				num[#num + 1] = same_len and lens[1] or table.concat(lens, " + ")
				count("length")
			end
			-- [FP_EL_UNCHECKED] said whatever the labels shown
			for _, m in ipairs(group) do
				if d.ents[m].ints.unchecked == 1 then
					num[#num + 1], unchk = "unchecked", true
					break
				end
			end
			if #num > 0 then
				over[#over + 1] = table.concat(num, "  ")
			end
			if on(1) then
				count("conductors")
			end
			-- ([FP_PDF_SIGNALS] a PDF's, el_signals with Conductors off: the
			-- control tokens alone, on a line under the cable's; none
			-- on a run with none, a twin with none "-" beside one with some)
			local cond, sig_line = false, false
			if on(1) or st.el_signals then
				local t, any = joined(function(m)
					return el.items_short(E.size_drop and E.items_signals(m.items) or m.items, der,
							E.size_drop or not on(1))
				end), false
				for _, c in ipairs(t) do
					any = any or c ~= ""
				end
				for i, c in ipairs(t) do
					t[i] = c ~= "" and c or "-"
				end
				cond, conds = any and table.concat(t, " + "), any and t
				if cond and not on(1) then
					over[#over + 1], cond, sig_line = cond, false, true
				end
			end
			local mx, mz, ux, uz
			local bl = {}
			-- ([FP_RUN_LABEL_LISTS] placed as before, its blocks in blocks; its
			-- texts said once it stays (a label with no free spot: after the
			-- listings, if none takes it); whether it found a free spot)
			local said = {}
			local function say(x, z, text, mm, yaw, ha, va)
				said[#said + 1] = {x, z, text, mm, yaw, ha, va}
			end
			local function label()
				local ok = not avoid
				if aw then
					-- A stack's run: its labels in one block away from the column,
					-- at the text's size: level at the run's middle; along the run
					-- from its end at the wall out; so in one line
					mx, mz, ux, uz = middle(pts)
					local t = cond and {cond} or {}
					for _, l in ipairs(over) do
						t[#t + 1] = l
					end
					local ha, va = magic.HA_CENTER, aw[2] < 0 and magic.VA_TOP or
							magic.VA_BOTTOM
					if math.abs(aw[1]) > math.abs(aw[2]) then
						ha, va = aw[1] < 0 and magic.HA_RIGHT or magic.HA_LEFT, magic.VA_CENTER
					end
					if #t > 0 then
						local x, z, text = mx + aw[1] * 0.8 * s, mz + aw[2] * 0.8 * s,
								table.concat(t, "\n")
						local cands = {{x, z, ha, va, block(x, z, 1, 0, text, tm, ha, va), yaw = 0,
							text = text}}
						local wb, p0, p1 = byid[e.ints.a], pts[1], pts[2]
						if geom.len(p1[1] - wb.wx, p1[2] - wb.wz) < geom.len(p0[1] - wb.wx, p0[2] - wb.wz) then
							p0, p1 = p1, p0
						end
						local l = geom.len(p1[1] - p0[1], p1[2] - p0[2])
						local ox, oz = (p1[1] - p0[1]) / l, (p1[2] - p0[2]) / l
						local lx, lz = label_u(ox, oz)
						local ha2 = lx * ox + lz * oz > 0 and magic.HA_LEFT or magic.HA_RIGHT
						local va2 = -lz * aw[1] + lx * aw[2] > 0 and magic.VA_BOTTOM or magic.VA_TOP
						local bx, bz = p0[1] + aw[1] * 0.8 * s, p0[2] + aw[2] * 0.8 * s
						-- (in one line, but a PDF's control tokens on their own)
						local n1 = #t - (sig_line and #t > 1 and 1 or 0)
						local one = table.concat(t, "  ", 1, n1) .. (n1 < #t and "\n" .. t[#t] or "")
						for _, tt in ipairs({text, one}) do
							cands[#cands + 1] = {bx, bz, ha2, va2, block(bx, bz, lx, lz, tt, tm, ha2, va2),
								yaw = math.deg(math.atan2(-lz, lx)), text = tt}
						end
						-- (the first free, else the smallest; [FP_PDF_RUN_LABEL_FRAME]
						-- a PDF's none free, the smallest inside one of its pages'
						-- drawings, else across no drawing's edge)
						local c = cands[1]
						if avoid then
							c = cands[#cands]
							local found = false
							for _, k in ipairs(cands) do
								if free(k[5], nil, id) then
									c, found = k, true
									break
								end
							end
							ok = found
							for _, fit_ok in ipairs(frames and not found and {framed, uncut} or {}) do
								for i = #cands, 1, -1 do
									if not found and fit_ok(cands[i][5], nil, id) then
										c, found = cands[i], true
									end
								end
							end
						end
						blocks[#blocks + 1], bl[1] = c[5], c[5]
						say(c[1], c[2], c.text, tm, c.yaw, c[3], c[4])
					else
						ok = true
					end
				else
					local over_t, fo = #over > 0 and table.concat(over, "\n"), fit(over)
					local fc = cond and fit({cond})
					short = short and st.el_text_min and (over_t or cond)
					-- A block g off the curve at p (on the text's up side if g > 0)
					local function at(px, pz, lx, lz, text, size, g)
						local va = g > 0 and magic.VA_BOTTOM or magic.VA_TOP
						return {g = g, va = va, r = block(px - lz * g, pz + lx * g, lx, lz, text, size,
								magic.HA_CENTER, va)}
					end
					-- The two blocks f along the curve, g off it: the over on side
					-- so, the conductors on su; on one side the second past the
					-- first, the over the upper still (the lines read in the same
					-- order)
					local mids = {}
					local function arrange(f, g, so, su)
						mids[f] = mids[f] or {middle(pts, f)}
						local m = mids[f]
						local px, pz, dx, dz = m[1], m[2], m[3], m[4]
						local lx, lz = label_u(dx, dz)
						local o = over_t and at(px, pz, lx, lz, over_t, fo, so * g)
						local u = cond and at(px, pz, lx, lz, cond, fc, su * g)
						if o and u and so == su then
							if so > 0 then
								o = at(px, pz, lx, lz, over_t, fo, g + 2 * u.r.hh)
							else
								u = at(px, pz, lx, lz, cond, fc, -g - 2 * o.r.hh)
							end
						end
						return {px, pz, dx, dz, o = o, u = u}
					end
					local function place(ok)
						for _, e in ipairs({0, 2, 4}) do
							for _, f in ipairs({0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8}) do
								for _, k in ipairs({{1, -1}, {1, 1}, {-1, -1}}) do
									local c = arrange(f, (0.8 + e) * s + 0.15 * tm, k[1], k[2])
									if (not c.o or ok(c.o.r, nil, id)) and
											(not c.u or ok(c.u.r, nil, id)) and
											off_heads(nil, id, c[1], c[2], c[3], c[4]) and
										(ok ~= free or ticks_free(tn, c[1], c[2], c[3], c[4])) then
										return c
									end
								end
							end
						end
					end
					-- A PDF's label too long for its run at the least text: level,
					-- in one block at the text's size beside the run, the first
					-- free of its middle's sides and then further along; else the
					-- first off the walls; else ([FP_PDF_RUN_LABEL_FRAME]) the first
					-- inside one of its pages' drawings; else beside the middle. Its
					-- text, that spot (a PDF's none: nil), the first across no
					-- drawing's edge, the first
					local function level()
						local text = over_t and cond and over_t .. "\n" .. cond or over_t or cond
						local c, wall, inside, off, first, any
						for _, f in ipairs(avoid and {0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8} or {0.5}) do
							local px, pz, dx, dz = middle(pts, f)
							for _, k in ipairs({1, -1}) do
								local vx, vz = -dz * k, dx * k
								local g = 0.8 * s + 0.15 * tm
								local ha, va = align(vx, vz)
								local x, z = px + vx * g, pz + vz * g
								local r = block(x, z, 1, 0, text, tm, ha, va)
								local k2 = {x, z, ha, va, r, px, pz, dx, dz}
								-- ([FP_PDF_EXIT_LEGS] the first off the arrowheads: a leg's
								-- curve; none, the very first)
								first = first or off_heads(nil, id, px, pz, dx, dz) and k2
								any = any or k2
								if avoid and free(r, nil, id) and off_heads(r, id, px, pz, dx, dz) and
										ticks_free(tn, px, pz, dx, dz) then
									c = k2
									break
								end
								-- ([FP_PDF_EXIT_LEGS] the fallbacks off the arrowheads too: a
								-- leg's curve)
								local oh = avoid and off_heads(r, id, px, pz, dx, dz)
								wall = wall or oh and off_walls(r, nil, id) and k2
								inside = inside or oh and frames and framed(r, nil, id) and k2
								off = off or oh and frames and uncut(r, nil, id) and k2
							end
							if c then
								break
							end
						end
						first = first or any
						return text, c or wall or inside or (not frames and first or nil), off, first, c
					end
					local function draw_level(text, c)
						mx, mz, ux, uz = c[6], c[7], c[8], c[9]
						blocks[#blocks + 1], bl[1] = c[5], c[5]
						say(c[1], c[2], text, tm, 0, c[3], c[4])
					end
					if short then
						local text, c, off, first, free_c = level()
						ok = ok or free_c and true
						draw_level(text, c or off or first)
					else
						-- (meeting something, then on the run's side of the walls:
						-- in its room; [FP_PDF_RUN_LABEL_FRAME] then a PDF's inside
						-- one of its pages' drawings; none, level if that is; else
						-- across no drawing's edge, along the run, else level; else
						-- as before)
						local cd = avoid and place(free)
						ok = ok or cd and true
						cd = cd or avoid and (place(off_walls) or frames and place(framed))
						local text, lc, off
						if avoid and frames and not cd then
							text, lc, off = level()
							cd = not lc and place(uncut)
							lc = lc or not cd and off
						end
						if lc then
							draw_level(text, lc)
						else
							-- ([FP_PDF_EXIT_LEGS] at the first middle off the arrowheads: a
							-- leg's curve; none, the middle)
							local f0 = 0.5
							for _, f in ipairs(cd and {} or {0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8}) do
								local m1, m2, m3, m4 = middle(pts, f)
								if off_heads(nil, id, m1, m2, m3, m4) then
									f0 = f
									break
								end
							end
							cd = cd or arrange(f0, 0.8 * s + 0.15 * tm, 1, -1)
							mx, mz, ux, uz = cd[1], cd[2], cd[3], cd[4]
							local lx, lz = label_u(ux, uz)
							-- Up on the text: the run's left as it reads
							local vx, vz = -lz, lx
							local yaw = math.deg(math.atan2(-lz, lx))
							for _, k in ipairs({{cd.o, over_t, fo}, {cd.u, cond, fc}}) do
								if k[1] then
									blocks[#blocks + 1], bl[#bl + 1] = k[1].r, k[1].r
									say(mx + vx * k[1].g, mz + vz * k[1].g, k[2], k[3], yaw,
											magic.HA_CENTER, k[1].va)
								end
							end
						end
					end
				end
				return ok
			end
			local function flush()
				for _, t in ipairs(said) do
					text3d(t[1], y, t[2], t[3], t[4], col, t[5], t[6], t[7])
				end
			end
			local function ticks(from)
				-- (the ticks: each run's, to eight, in its colour, "/" as the
				-- text reads; [FP_TICK_N_PE] as the national sheet marks them:
				-- its phases and others plain, then N with a ball, then PE with
				-- a bar across, both at the end on the label's side (its first
				-- block's, a listing's leader's start: from; none, the text's
				-- up); over eight, the others capped; [FP_TICK_READ_ORDER] in
				-- that order as the text reads, whichever way the run was
				-- drawn. marks, ends: each tick's "/", "o" or "T" by its segs, in
				-- the order they lie as the text reads, and its mark's end, for
				-- a check; [FP_LABEL_NEAR_OWN] before: how many runs' ticks
				-- were drawn before its, the ones its label was kept off)
				local tick_cols, tick_kinds = {}, {}
				for _, m in ipairs(group) do
					local mc = grey and der.runs[m].exist and EXIST or
							circuit_color(d.ents[d.ents[m].ints.circuit])
					local nn, npe, no = 0, 0, 0
					for _, it in ipairs(der.runs[m].items or {}) do
						if it.name == "N" then
							nn = nn + it.n
						elseif it.name == "PE" then
							npe = npe + it.n
						else
							no = no + it.n
						end
					end
					no = math.min(no, 8 - nn - npe)
					for t = 1, no + nn + npe do
						tick_cols[#tick_cols + 1] = mc
						tick_kinds[#tick_kinds + 1] = t > no + nn and "T" or t > no and "o" or "/"
					end
				end
				local n = #tick_cols
				for _, m in ipairs(group) do
					label_at[m] = {mx, mz, ux, uz, n}
				end
				local lt = {over = over[1] and table.concat(over, "\n") or "",
					cond = cond or "", ticks = long > 0 and n or 0, blocks = bl, marks = "",
					ends = {}, from = from, before = #ticked}
				label_text[id] = lt
				if long > 0 then
					local nx, nz = -uz, ux
					local ref = from or bl[1] and {bl[1].cx, bl[1].cz}
					local dd = ref and (ref[1] - mx) * nx + (ref[2] - mz) * nz or 0
					local lx, lz = label_u(ux, uz)
					local up = dd > 0 and 1 or dd < 0 and -1 or nx * -lz + nz * lx < 0 and -1 or 1
					local wx, wz = (nx + ux * 0.5) * s * 0.7, (nz + uz * 0.5) * s * 0.7
					local marks = {}
					local rd = lx * ux + lz * uz < 0 and -1 or 1
					for t = 1, n do
						local o = rd * (t - (n + 1) / 2) * 0.5 * s
						local tx, tz = mx + ux * o, mz + uz * o
						local c, n0, k = tick_cols[t], #segs, tick_kinds[t]
						add(tx - wx, tz - wz, tx + wx, tz + wz, c)
						local ex, ez = tx + wx * up, tz + wz * up
						if k == "T" then
							add(ex - ux * 0.2 * s, ez - uz * 0.2 * s, ex + ux * 0.2 * s,
									ez + uz * 0.2 * s, c)
						elseif k == "o" then
							-- (a filled dot: emit_lines', elec_collect's)
							segs[n0 + 6], segs[n0 + 7], segs[n0 + 8], segs[n0 + 9], segs[n0 + 10] =
									"dot", ex, ez, 0.12 * s, c
							if seg_owners then
								seg_owners[n0 / 5 + 2] = owner
							end
						end
						marks[math.floor(((tx - mx) * lx + (tz - mz) * lz) / (0.5 * s) + (n + 1) / 2 + 0.5)] =
								segs[n0 + 6] == "dot" and "o" or #segs - n0 == 10 and "T" or "/"
						lt.ends[t] = k ~= "/" and {ex, ez} or false
					end
					lt.marks = table.concat(marks)
					-- ([FP_RUN_LABEL_LISTS] where they are, a listing's obstacle;
					-- the marks' reach: a bar's 0.55 along, a ball's 0.82 out;
					-- [FP_PDF_EXITS_MARGIN] its runs, a PDF page's by them;
					-- [FP_PDF_EXIT_LEGS] the run owning its strokes, a page drawing
					-- them by it)
					local marked = lt.marks:find("[oT]")
					ticked[#ticked + 1] = n > 0 and {cx = mx, cz = mz, ux = ux, uz = uz,
						hw = (n - 1) * 0.25 * s + (marked and 0.55 or 0.35) * s,
						hh = (marked and 0.82 or 0.7) * s, runs = group, owner = id} or nil
				end
			end
			-- [FP_RUN_LABEL_LISTS] None free: a listing's entry after the runs
			-- (its blocks where it went kept till then, so that every label
			-- after it goes where it went before), its text each circuit's
			-- values on one line ("1: MMJ 3x1.5S  0.6 m  PE N L1 + 2: MMJ
			-- 3x1.5S  PE N L2"), wrapped; its ticks where its leader ends (at,
			-- the run's direction there); else as before. (fell, a check's:
			-- true, or with listing off what its spot meets)
			local ok = label()
			local fell = not ok and (listing or met(bl, id)) or nil
			if ok or not listing then
				flush()
				ticks()
				label_text[id].fell = fell
			else
				left[#left + 1] = {id = id, pts = pts, col = col, group = group, bl = bl,
					fall = long > 0 and {mx, mz, ux, uz} or nil,
					text = entry_text(#group, cab, on(2), lens, same_len, unchk, conds),
					-- ([FP_CIRCUIT_LABELS] a PDF's without the size)
					short = E.size_swaps[id] and entry_text(#group, E.size_swaps[id].cab, on(2), lens,
							same_len, unchk, conds),
					last = function()
						owner = id
						for _, r in ipairs(bl) do
							blocks[#blocks + 1] = r
						end
						flush()
						ticks()
						label_text[id].fell = fell
					end,
					take = function(at, r, from)
						mx, mz, ux, uz, bl = at[1], at[2], at[3], at[4], {r}
						ticks(from)
						label_text[id].fell = fell
					end}
			end
		end
	end
	for _, f in ipairs(later) do
		f(true)
	end
	-- ([FP_RUN_LABEL_LISTS] before the listings: an obstacle to them)
	local legend_r
	-- **The legend**, right of the floor's walls and boxes, so that a
	-- printout explains itself: each symbol drawn, the boxes' colours, the
	-- runs' lines, the conductors' notation and groups, the circuits. Its
	-- right and bottom edges kept for an exported picture (agent.lua),
	-- its text's width estimated as block()'s
	E.elec_legend = nil
	owner = "legend"
	if on(128) then
		local x1, z1 = -math.huge, -math.huge
		for _, n in ipairs(d.of_type("node")) do
			if n.ints.layout == S.layout then
				x1, z1 = math.max(x1, n.ints.x), math.max(z1, n.ints.z)
			end
		end
		for _, b in ipairs(boxes_here()) do
			x1, z1 = math.max(x1, b.x), math.max(z1, b.z)
		end
		if x1 > -math.huge then
			local lu, row = 0.5 * tm, 1.8 * tm
			local x0, z = x1 + 3 * tm, z1
			-- ([FP_PDF_SIGNALS] a PDF's, el_legend_w, wrapped at its words to
			-- that width from x0 at the text's size, least_w's measure; the
			-- lines past the first indented)
			local wl = st.el_legend_w
			local function line(text, col, draw)
				local parts = {text}
				if wl then
					parts = {}
					for w in text:gmatch("%S+") do
						local p = parts[#parts]
						if p and least_w(p .. " " .. w) * tm / st.el_text_min <= wl - 8 * lu then
							parts[#parts] = p .. " " .. w
						else
							parts[#parts + 1] = w
						end
					end
				end
				for i, p in ipairs(parts) do
					z = z - row
					if draw and i == 1 then
						draw(x0 + 2.5 * lu, z)
					end
					local tx = x0 + (i == 1 and 6 or 8) * lu
					text3d(tx, y, z, p, tm, col or TEXT, 0, magic.HA_LEFT, magic.VA_CENTER)
					local lg = E.elec_legend or {x = x0, z = z}
					lg.x = math.max(lg.x, tx + #p:gsub("[\128-\191]", "") * 0.5 * tm)
					lg.z = z - tm
					E.elec_legend = lg
				end
				count("legend")
			end
			line("Legend")
			-- The symbols the floor shows, a role's variants each once
			-- ([FP_EQUIP_CODE] each code drawn with its boxes' names, after them)
			local seen, rows, codes = {}, {}, {}
			for _, b in ipairs(here_boxes) do
				local i = shown[b.id] and b.e.ints or {}
				-- ([FP_SENSORS] a sensor's letters with its kind's name)
				local sensor = i.role == R.sensor
				local code = i.role == R.equipment and b.e.strs.code or
						sensor and el.SENSOR_CODES[i.sensor] or ""
				if code ~= "" then
					codes[code] = codes[code] or {}
					codes[code][sensor and el.SENSORS[i.sensor] .. " sensor" or
							b.e.strs.name ~= "" and b.e.strs.name or "equipment"] = true
				end
				-- ([FP_MULTI_OUTLET_SYMBOLS] an outlet's each count, a two-gang
				-- switch box drawn as one its own; an equipment box with a code
				-- none, its code's line for it; [FP_LAMP_SYM_CHOICE] a lamp
				-- box's each symbol)
				local variants = i.role and code == "" and {{outlet = i.role == R.outlet and i.outlet or 0,
					count = i.role == R.outlet and i.count or 1,
					-- (not LAMP_ROLES: build_lines is at Lua's 60 upvalues)
					sym = (i.role == R.ceiling or i.role == R.wall_lamp) and i.lamp_sym or 0}} or {}
				if i.role == R.switch then
					local combined, k1, k2 = switch_combined(b.e, der.gangs)
					variants = {}
					for g = 1, combined and 1 or i.gangs do
						variants[g] = {outlet = 0, count = 1, sym = 0, kinds = combined and {k1, k2} or
							{der.gangs[b.id .. ":" .. g] or "1-way"}}
					end
				end
				for _, v in ipairs(variants) do
					v.key = i.role .. ":" .. v.outlet .. ":" .. table.concat(v.kinds or {}, "+") ..
							":" .. v.count .. ":" .. v.sym
					if not seen[v.key] then
						seen[v.key] = true
						v.role = i.role
						rows[#rows + 1] = v
					end
				end
			end
			table.sort(rows, function(a, b) return a.key < b.key end)
			local NAMES = {[R.junction] = "junction box", [R.device] = "device box",
				[R.ceiling] = "lamp point (kruunuvalopiste)",
				[R.wall_lamp] = "wall lamp point (seinävalopiste)",
				[R.equipment] = "equipment connection", [R.board] = "board",
				[R.thermostat] = "thermostat", [R.cabinet] = "automation cabinet"}
			local LAMP_NAMES = {[R.ceiling] = "lamp (valaisin)",
				[R.wall_lamp] = "wall lamp (seinävalaisin)"}
			for _, rw in ipairs(rows) do
				local k = rw.kinds or {}
				local name = rw.sym == 1 and LAMP_NAMES[rw.role] or NAMES[rw.role] or
						rw.role == R.outlet and OUTLET_NAMES[rw.outlet] ..
						(rw.count > 1 and " x" .. rw.count or "") or
						"switch, " .. (k[2] == "1-way" and "2 × 1-way (sarja)" or
						k[1] == k[2] and "2 × " .. k[1] or table.concat(k, " + "))
				local ceiling = rw.role == R.ceiling
				line(name, nil, function(x, zz)
					local fake = {id = "legend", ints = {role = rw.role, outlet = rw.outlet,
							count = rw.count, gangs = #k, wall = ceiling and 0 or 1, lamp_sym = rw.sym}}
					-- (a 3-phase outlet's, a unit deeper, centred too; a wall
					-- lamp's circle on its bar, 0.2 to 2.3)
					local oz = ceiling and 0 or rw.role == R.outlet and rw.outlet == 2 and -1.3 or
							rw.sym == 1 and -1.25 or -1.05
					symbol(function(ax, az, bx, bz, wide)
						add(x + ax * lu, zz + (az + oz) * lu, x + bx * lu, zz + (bz + oz) * lu,
								TEXT, wide)
					end, fake, {["legend:1"] = k[1], ["legend:2"] = k[2]})
				end)
			end
			local cl = {}
			for c, names in pairs(codes) do
				local n = {}
				for name in pairs(names) do
					n[#n + 1] = name
				end
				table.sort(n)
				cl[#cl + 1] = c .. ": " .. table.concat(n, ", ")
			end
			table.sort(cl)
			for _, c in ipairs(cl) do
				line(c)
			end
			-- ([FP_EL_FILL_MOUNTING] a junction box each)
			for _, f in ipairs({{0, "filled: a flush box (a lamp's dot: its box)"},
					{1, "hollow: a surface box"}}) do
				line(f[2], nil, function(x, zz)
					symbol(function(ax, az, bx, bz)
						add(x + ax * lu, zz + az * lu, x + bx * lu, zz + bz * lu, TEXT)
					end, {id = "legend", ints = {role = R.junction, wall = 0, surface = f[1]}}, {},
							function(pts)
						local q = {}
						for j, p in ipairs(pts) do
							q[j] = {x + p[1] * lu, zz + p[2] * lu}
						end
						add("fill", q, 0, 0, TEXT)
					end)
				end)
			end
			if der.any_exist and st.el_exist == 1 then
				line("grey: there already (a box, a whole run)", EXIST)
			end
			line("a run in a cavity", nil, function(x, zz)
				add(x - 2 * lu, zz, x + 2 * lu, zz, TEXT)
			end)
			line("a run on a surface", nil, function(x, zz)
				dashes({{x - 2 * lu, zz}, {x + 2 * lu, zz}}, TEXT, s, add)
			end)
			-- ([FP_CIRCUIT_LABELS] a cut board run's mark, circuit 1's)
			if next(cuts) then
				line("fed from the main board (circuit 1)", nil, function(x, zz)
					E.board_mark({[2] = {{x - 3 * lu, zz}}, mid = {x + 1.8 * lu, zz}, d = 2.2 * lu}, s,
						tm, TEXT, y, add, #segs, "1", "", text3d)
				end)
			end
			line("ticks across a run: a conductor each; ball N, bar PE")
			if on(1) or st.el_signals then
				line("nT(A): n travellers of group A")
				line("S(A): group A's switched live")
				if der.any_partial then
					line("+PE: new on a run partly there already")
				end
				for _, t in ipairs(notation_more(der)) do
					line(t)
				end
				for _, t in ipairs(el.group_legend(d.ents, der, function(c)
					return circuit_shown(d.ents[c])
				end)) do
					line(t)
				end
			end
			-- (the shown circuits only)
			for _, c in ipairs(st.el_no_circuits and {} or circuits()) do
				if circuit_shown(c) then
					line(circuit_text(c), circuit_color(c))
				end
			end
			-- ([FP_RUN_LABEL_LISTS] where it is, a listing's obstacle)
			local lg = E.elec_legend
			legend_r = {cx = (x0 + lg.x) / 2, cz = (z1 + lg.z) / 2, ux = 1, uz = 0,
				hw = (lg.x - x0) / 2, hh = (z1 - lg.z) / 2}
		end
	end
	-- [FP_RUN_LABEL_LISTS] **The labels with no free spot along their runs
	-- in listings** (the user's; [FP_BOX_LABEL_LISTS] and round their
	-- boxes: a box's spots round its symbol's middle, its leader to the
	-- symbol, no ticks): level blocks of entries, each with a thin leader
	-- in its text's colour from the listing's side to its run, the run's
	-- ticks there; off the symbols, the labels placed (those with no
	-- free spot where they went, but its own entries'), the ticks, the
	-- legend and its own entries' runs' lines (a PDF's inside its runs'
	-- pages' drawings, the leaders' and their ticks' in the same one), over
	-- other lines and walls as may be, no fill. Spots round each leftover's
	-- points along its run, 8 ways, some units off; a spot's entries the
	-- leftovers within reach, the nearest first, each taken while the
	-- listing's rectangle with it meets nothing and a point of each of its
	-- entries' runs is off it for their ticks. The spot taking the most
	-- first (then the shortest leaders), then the next, until none takes
	-- one; then so with a longer reach and further spots; the rest where
	-- they went. A listing's entries in the order their leaders land along
	-- its side, two whose leaders cross swapped.
	-- simplified: greedy over a fixed few spots a leftover (its middle × 8
	-- ways × 2 distances, then 3 points × 8 × 4), so a listing may miss a
	-- free place between them; a listing's rectangle as wide as its widest
	-- entry. It runs in build_lines, on each change to the plan and, with
	-- the symbols the screen's size (el_sym 0, old plans'), on each zoom
	-- step: on electrical_perf_check's plan so ([FP_LABEL_NEAR_OWN] 50 to
	-- 160 leftovers, the box labels nearer another symbol among them) 60
	-- to 200 ms of a zoom frame's 110 to 300 (2026-12-07); a plan of
	-- hundreds of leftovers would want fewer spots or a time cap
	local lists = {syms = syms, ticks = ticked, segs = segs, frames = frames, s = s,
		wires = wires, labels = label_text, near = NEAR}
	local leads = {}
	if #left > 0 then
		-- (their kept blocks out of the obstacles)
		local kept = {}
		for _, lo in ipairs(left) do
			for _, r in ipairs(lo.bl) do
				kept[r] = true
			end
		end
		local n = 0
		for k = 1, #blocks do
			local r = blocks[k]
			blocks[k] = nil
			if not kept[r] then
				n = n + 1
				blocks[n] = r
			end
		end
		local gap = 0.4 * tm
		for _, lo in ipairs(left) do
			-- (its points for reach, the first three for spots; for its
			-- leader's end, every tenth, its ticks' rectangles there, a PDF's
			-- inside a drawing; [FP_BOX_LABEL_LISTS] a box's given)
			local nt = 0
			for _, m in ipairs(lo.group) do
				nt = nt + math.min(der.runs[m].count or 0, 8)
			end
			local tw = math.max(nt - 1, 0) * 0.25 * s + 0.35 * s
			if not lo.at then
				lo.at, lo.lands = {}, {}
				for k, f in ipairs({0.5, 0.3, 0.7, 0.15, 0.85}) do
					lo.at[k] = {middle(lo.pts, f)}
				end
				for k = 1, 9 do
					local p = {middle(lo.pts, k / 10)}
					local r = {cx = p[1], cz = p[2], ux = p[3], uz = p[4], hw = tw, hh = 0.7 * s}
					-- ([FP_PDF_EXIT_LEGS] and off the arrowheads: a leg's curve)
					lo.lands[#lo.lands + 1] = framed(r, nil, lo.id) and off_heads(r, lo.id) and
							{p = p, r = r} or nil
				end
			end
			local r = block(0, 0, 1, 0, lo.text, tm, magic.HA_LEFT, magic.VA_TOP)
			lo.w, lo.h = 2 * r.hw, 2 * r.hh
			-- (how far its points lie from its first: spot's bound)
			lo.rad = 0
			for _, p in ipairs(lo.at) do
				lo.rad = math.max(lo.rad, geom.len(p[1] - lo.at[1][1], p[2] - lo.at[1][2]))
			end
			-- (where it went, its blocks and ticks, kept from the others'
			-- listings while no listing takes it)
			local f = lo.fall
			lo.kept = {f and nt > 0 and {cx = f[1], cz = f[2], ux = f[3], uz = f[4], hw = tw,
				hh = 0.7 * s} or nil}
			for _, q in ipairs(lo.bl) do
				lo.kept[#lo.kept + 1] = q
			end
		end
		-- {reach, spots' distances} in units, round how many of its points
		local PASSES = {{12, {4, 8}, 1}, {24, {4, 8, 14, 20}, 3}}
		-- (the obstacles in a grid of cells about a label's size, by the
		-- cells their rectangles' reach covers; the runs' lines, as wide
		-- as a gap, in another, each its own listing's)
		local G, grid, runs_grid, kept_grid = 4 * tm + s, {}, {}, {}
		local function span(r)
			local ex, ez = reach_xz(r)
			return math.floor((r.cx - ex) / G), math.floor((r.cx + ex) / G),
					math.floor((r.cz - ez) / G), math.floor((r.cz + ez) / G)
		end
		local function obstacle(q, g)
			g = g or grid
			local i0, i1, j0, j1 = span(q)
			for i = i0, i1 do
				g[i] = g[i] or {}
				for j = j0, j1 do
					g[i][j] = g[i][j] or {}
					table.insert(g[i][j], q)
				end
			end
		end
		-- (of g, only the runs in mine; of the kept, none of a leftover
		-- listed nor in but)
		local function meets(r, g, mine, but)
			g = g or grid
			local i0, i1, j0, j1 = span(r)
			for i = i0, i1 do
				for j = g[i] and j0 or 1, g[i] and j1 or 0 do
					for _, q in ipairs(g[i][j] or {}) do
						if (not mine or mine[q.run]) and not (q.lo and (q.lo.done or but and but[q.lo.id])) and
								overlap(r, q) then
							return true
						end
					end
				end
			end
			return false
		end
		-- ([FP_BOX_LABEL_LISTS] and a PDF's markers' arrowheads, el_heads;
		-- [FP_PDF_EXIT_LEGS] not a run's cut curve, there for its own labels)
		for _, t in ipairs({syms, blocks, ticked, {legend_r}, st.el_heads or {}}) do
			for _, q in ipairs(t) do
				if not q.cut then
					obstacle(q)
				end
			end
		end
		for _, w in ipairs(wires) do
			obstacle({cx = w.cx, cz = w.cz, ux = w.ux, uz = w.uz, hw = w.hw, hh = gap / 2,
				run = w.run}, runs_grid)
		end
		for _, lo in ipairs(left) do
			for _, q in ipairs(lo.kept) do
				obstacle({cx = q.cx, cz = q.cz, ux = q.ux, uz = q.uz, hw = q.hw, hh = q.hh, lo = lo},
					kept_grid)
			end
		end
		-- (each leftover's neighbours: those a spot round its run may reach,
		-- by their middles, each run within half its length of its own)
		local far = (PASSES[2][1] + PASSES[2][2][4]) * s
		for _, lo in ipairs(left) do
			lo.nb = {}
			local p = lo.at[1]
			for _, m in ipairs(left) do
				local q = m.at[1]
				lo.nb[#lo.nb + 1] = geom.len(p[1] - q[1], p[2] - q[2]) <= far + (p[5] + q[5]) / 2 and
						m or nil
			end
		end
		-- The nearest of a leftover's points to x, z, how far
		local function nearest(lo, x, z)
			local best, bd = nil, math.huge
			for _, p in ipairs(lo.at) do
				local dx, dz = p[1] - x, p[2] - z
				local dd = dx * dx + dz * dz
				if dd < bd then
					best, bd = p, dd
				end
			end
			return best, math.sqrt(bd)
		end
		-- (m's lands for a listing r whose leaders start at x: each off r,
		-- a leader to it from anywhere on r's side inside a drawing with
		-- them; spot's test and the leaders', so that an entry taken lands;
		-- any: the first alone)
		local function fits(m, r, x, any)
			local out = {}
			for _, l in ipairs(m.lands) do
				if any and out[1] then
					break
				end
				local p = l.p
				local z0, z1 = math.min(p[2], r.cz - r.hh), math.max(p[2], r.cz + r.hh)
				local lead = {cx = (p[1] + x) / 2, cz = (z0 + z1) / 2, ux = 1, uz = 0,
					hw = math.abs(p[1] - x) / 2, hh = (z1 - z0) / 2}
				out[#out + 1] = not overlap(l.r, r) and framed(lead, nil, m.id) and
						together(m.id, r, l.r, lead) and l or nil
			end
			return out
		end
		-- A listing at ax, az going sx, sz from it: the leftovers it takes,
		-- their distances' sum
		local function spot(lo, ax, az, sx, sz, reach)
			-- (none where its corner at the spot meets something: every
			-- rectangle of it has that corner)
			local cand = {}
			if meets({cx = ax + sx * gap / 2, cz = az + sz * 0.3 * tm, ux = 1, uz = 0,
					hw = gap / 2, hh = 0.3 * tm}) then
				return cand, 0
			end
			-- (the nearest ten at most, by distance then id, kept in order
			-- as they are found: [FP_LABEL_NEAR_OWN] a zoomed out plan's
			-- every leftover is each one's neighbour, all sorted at each spot
			-- half the listings' time; none whose first point lies further
			-- than reach, or than the tenth, by more than its others do)
			for _, m in ipairs(lo.nb) do
				local k, last = #cand, cand[10]
				local lb = geom.len(m.at[1][1] - ax, m.at[1][2] - az) - m.rad
				if not m.done and lb <= reach and (not last or lb <= last.d) then
					local _, dd = nearest(m, ax, az)
					if dd <= reach and (not last or dd < last.d or dd == last.d and m.id < last.m.id) then
						k = math.min(k, 9)
						while k > 0 and (dd < cand[k].d or dd == cand[k].d and m.id < cand[k].m.id) do
							cand[k + 1], k = cand[k], k - 1
						end
						cand[k + 1] = {m = m, d = dd}
					end
				end
			end
			local w, h, took, sum, mine = 0, 0, {}, 0, {}
			for i, c in ipairs(cand) do
				if i > 10 then
					break
				end
				local nw, nh = math.max(w, c.m.w + gap), h + c.m.h + (h > 0 and gap or 0)
				local r = {cx = ax + sx * nw / 2, cz = az + sz * nh / 2, ux = 1, uz = 0,
					hw = nw / 2, hh = nh / 2}
				-- (every entry's lands again: the listing grown may cover one)
				mine[c.m.id], took[#took + 1] = true, c.m
				local ok = not meets(r) and not meets(r, runs_grid, mine) and
						not meets(r, kept_grid, nil, mine)
				for _, m in ipairs(took) do
					ok = ok and framed(r, nil, m.id) and fits(m, r, ax, true)[1] ~= nil
				end
				if ok then
					w, h, sum = nw, nh, sum + c.d
				else
					mine[c.m.id], took[#took] = nil, nil
				end
			end
			return took, sum, w, h
		end
		-- The listing drawn: its entries' rows, leaders, ticks
		local function put(b)
			local es = {}
			for _, m in ipairs(b.took) do
				m.done = true
				es[#es + 1] = {m = m, to = (nearest(m, b.ax, b.az))}
			end
			-- (by where their ends are along the listing's side, the nearest
			-- its corner first; [FP_BOX_LABEL_LISTS] else by the angle they
			-- make at the far end of its side, the least first, so that the
			-- leaders fan out, a box grid's too: below, the one with fewer
			-- crossings)
			local fx, fz = b.ax, b.az + b.sz * b.h
			for _, e in ipairs(es) do
				e.along = e.to[2] * b.sz
				e.angle = math.atan2(math.abs(e.to[1] - fx), (fz - e.to[2]) * b.sz)
			end
			-- (a leader to the nearest of its run's lands that fit, one off
			-- the others' ticks, then one meeting nothing else first)
			local box = {cx = b.ax + b.sx * b.w / 2, cz = b.az + b.sz * b.h / 2, ux = 1,
				uz = 0, hw = b.w / 2, hh = b.h / 2}
			for _, e in ipairs(es) do
				e.fits = fits(e.m, box, b.ax)
				for _, l in ipairs(e.fits) do
					l.meets = meets(l.r) or meets(l.r, kept_grid)
				end
			end
			local function rows()
				local z, taken = b.az, {}
				for _, e in ipairs(es) do
					e.top = b.sz < 0 and z or z + e.m.h
					e.from = {b.ax, e.top - 0.6 * tm}
					z = z + b.sz * (e.m.h + gap)
					local best
					for _, l in ipairs(e.fits) do
						local p, r = l.p, l.r
						local dd = geom.len(p[1] - e.from[1], p[2] - e.from[2])
						-- ([FP_LEADER_LEGS] too near for the shortest leg and its
						-- bend: as one meeting a line)
						-- (one behind the side or level with it straight: not near)
						local dx = (e.from[1] - p[1]) * b.sx
						local near = dx > 0.5 * tm and dx < 1.5 * E.LEG_MIN * tm
						local k = (l.meets or near) and 1 or 0
						for _, q in ipairs(taken) do
							k = overlap(r, q) and 2 or k
						end
						if not best or k < best.k or k == best.k and dd < best.dd then
							best = {k = k, dd = dd, l = l}
						end
					end
					e.to = best.l.p
					taken[#taken + 1] = best.l.r
				end
			end
			-- ([FP_LEADER_LEGS] targets mostly above or below: nested legs, the
			-- row nearest them the shortest, each row further one row's pitch
			-- longer, LEG_TM at most; the order by the leaders as drawn)
			local function legs()
				local vx, vz = 0, 0
				for _, e in ipairs(es) do
					vx, vz = vx + math.abs(e.to[1] - e.from[1]), vz + math.abs(e.to[2] - e.from[2])
				end
				-- (down: most targets on the first row's side)
				local nd = 0
				for _, e in ipairs(es) do
					nd = nd + ((e.to[2] - e.from[2]) * b.sz < 0 and 1 or -1)
				end
				local down = nd > 0
				local near = down and es[1] or es[#es]
				for _, e in ipairs(es) do
					e.nest = #es > 1 and vz > vx and math.min(E.LEG_TM * tm,
							E.LEG_MIN * tm + math.abs(e.from[2] - near.from[2])) or nil
				end
				for _, e in ipairs(es) do
					e.leg = E.leader_pts(e.from, e.to, -b.sx, tm, e.nest)
					local bb = {math.huge, math.huge, -math.huge, -math.huge}
					for _, q in ipairs(e.leg) do
						bb = {math.min(bb[1], q[1]), math.min(bb[2], q[2]), math.max(bb[3], q[1]),
							math.max(bb[4], q[2])}
					end
					e.bb = bb
				end
			end
			-- (more starting orders, the leaders as first drawn: by the
			-- targets' z either way, their distance from the side, the angle
			-- from the leg's end)
			rows()
			legs()
			for _, e in ipairs(es) do
				local p = e.leg[#e.leg - 1]
				e.tz, e.ntz = e.to[2], -e.to[2]
				e.tdx = math.abs(e.to[1] - e.from[1])
				e.lang = math.atan2(e.to[2] - p[2], math.abs(e.to[1] - p[1]) + 1e-9)
			end
			-- simplified: over 12 entries the first two orders and 12 swaps
			-- each (a crossing of the drawn leaders more likely there)
			local big = #es > 12
			list_order(es, big and {"along", "angle"} or {"along", "angle", "tz", "ntz", "tdx",
				"lang"}, function()
				rows()
				legs()
			end, E.legs_cross, big and 12 or nil)
			local n0 = #ticked
			-- (each entry next to the leaders' side, its lines left aligned)
			-- ([FP_LEADER_LEGS] one leaving their right side: right aligned, a
			-- gap from its legs' start)
			for _, e in ipairs(es) do
				local ha = b.sx > 0 and magic.HA_LEFT or magic.HA_RIGHT
				local x = b.ax + b.sx * gap
				owner = e.m.id
				e.r = block(x, e.top, 1, 0, e.m.text, tm, ha, magic.VA_TOP)
				blocks[#blocks + 1] = e.r
				obstacle(e.r)
				listed, E.text_alt = true, e.m.short
				text3d(x, y, e.top, e.m.text, tm, e.m.col, 0, ha, magic.VA_TOP)
				listed, E.text_alt = nil, nil
				local pts = E.leader_pts(e.from, e.to, -b.sx, tm, e.nest)
				e.leg, e.tm = pts, tm
				for i = 2, #pts do
					add(pts[i - 1][1], pts[i - 1][2], pts[i][1], pts[i][2], e.m.col)
					leads[#segs / 5] = true
				end
				if not e.m.box then
					e.m.take(e.to, e.r, e.from)
				end
				e.id, e.pts, e.group = e.m.id, e.m.pts, e.m.group
			end
			for k = n0 + 1, #ticked do
				obstacle(ticked[k])
			end
			es.box = box
			lists[#lists + 1] = es
		end
		-- The best of the spots round a leftover's run (nil: none takes one)
		local function best_of(lo, pass)
			local best
			for i = 1, math.min(pass[3], #lo.at) do
				local p = lo.at[i]
				for a = 0, 7 do
					local dx, dz = math.cos(a * math.pi / 4), math.sin(a * math.pi / 4)
					local sx, sz = dx < -0.1 and -1 or 1, dz > 0.1 and 1 or -1
					for _, k in ipairs(pass[2]) do
						local ax, az = p[1] + dx * k * s, p[2] + dz * k * s
						local took, sum, w, h = spot(lo, ax, az, sx, sz, pass[1] * s)
						local c = #took > 0 and {took = took, sum = sum, w = w, h = h, ax = ax,
							az = az, sx = sx, sz = sz}
						best = list_better(c, best) and c or best
					end
				end
			end
			return best
		end
		list_greedy(left, PASSES, best_of, put)
		-- (the rest where they went)
		for _, lo in ipairs(left) do
			if not lo.done then
				lo.last()
				local k = lo.box and "box_fallback" or "fallback"
				lists[k] = (lists[k] or 0) + 1
			end
		end
	end
	lists.blocks = blocks
	placed_lists[seg_owners and "pdf " .. tm or "screen"] = lists
	placed_blocks, placed_syms = blocks, syms
	-- **The warnings' markers** (the View panel's Warnings): an orange
	-- triangle with a "!" for each box or run a warning is about, a box's
	-- beside its symbol on the side its labels are not, a run's on its
	-- curve past the ticks where its labels are; none for what the filter
	-- hides or makes faint, nor for a warning hidden by Not now
	owner = "warn"
	if st.el_warn == 1 then
		local here, seen = {}, {}
		for _, b in ipairs(here_boxes) do
			here[b.id] = shown[b.id] and b or nil
		end
		local function marker(cx, cz)
			for _, sg in ipairs({{0, 0.7, -0.8, -0.6}, {-0.8, -0.6, 0.8, -0.6},
					{0.8, -0.6, 0, 0.7}, {0, 0.35, 0, -0.15}, {0, -0.3, 0, -0.4}}) do
				add(cx + sg[1] * s, cz + sg[2] * s, cx + sg[3] * s, cz + sg[4] * s, WARN)
			end
			count("warning")
		end
		for _, wn in ipairs(E.elec_shown_warnings()) do
			local b, l = here[wn.id], label_at[wn.id]
			if not seen[wn.id] and (b or l) then
				seen[wn.id] = true
				if l then
					local o = (0.25 * l[5] + 1.6) * s
					marker(l[1] + l[3] * o, l[2] + l[4] * o)
				elseif b.wall then
					local ux, uz = label_u(b.ux, b.uz)
					marker(b.x - ux * 2.2 * s + b.vx * s, b.z - uz * 2.2 * s + b.vz * s)
				else
					marker(b.x - 1.8 * s, b.z + 1.4 * s)
				end
			end
		end
	end
	label_counts, lines_segs, lines_leads = counts, segs, leads
end

-- A tooltip's text: the name, a wall box's height, a run's length up a
-- stack
local function tip(id)
	local e, r = doc().ents[id], E.elec_derived().runs[id]
	return E.elec_name(id) .. (e.type == "ebox" and e.ints.wall ~= 0 and
			", at " .. e.ints.height .. " mm" or r and r.stack and
			string.format(", up the wall %d mm", math.floor(r.len + 0.5)) or "")
end

-- **The boxes in 3D**: cuboids of the building (rebuild.lua), shown with
-- Electrical on or off; with it on, each with its symbol as a label
-- facing the camera at its front face's middle (a tester: "camera-facing
-- labels in white if the material is dark and in black if the material
-- is lightly colored, sized to fit on the box"), LABEL_FIT of the face's
-- smaller side. Lines by the debug renderer, which draws after the 3D
-- view's tone map and eye (FpFrame), so that black is black (line
-- geometry in the scene came out white on a sunlit wall); turned to face
-- the camera each frame rather than drawn into a texture a symbol, of
-- which there are many (counts, gangs, inserts). Depth tested, and put
-- in front of the face each frame by as much as the turned label reaches
-- back, so that its own box never hides it and a wall in front does.
-- Drawn only from in front of the face; [FP_ELEC_RUNS_3D_REAR] with the
-- runs shown (E.runs3d_on) from behind too, behind the box and its
-- mounting box (a flush box's, install_d deep) by as much (in white on
-- a mounting box), and its tooltip there. No runs, no controls; hidden
-- with their layouts as the building's are. Built again on a change.
-- simplified: black on a material whose colour's luminance (Rec. 709 of
-- its sRGB) is over 0.5, else white; the tooltip the box whose face's
-- outline on the screen the pointer is in, a wall in front of it or not
-- (but seen from in front of its face: [FP_ELEC_PICK_3D] up against a
-- wall, not one on the wall's far face)
local boxes3d_key, boxes3d_at, boxes3d_counts, boxes3d_tip = nil, {}, {}, nil
local LABEL_FIT = 0.8
local function build3d()
	boxes3d_at, boxes3d_counts = {}, {}
	local d, der = doc(), E.elec_derived()
	local cur, ceil = E.place.current(), el.ceilings(d.ents)
	for _, l in ipairs(d.of_type("layout")) do
		local rel = E.place.rel(l.ints, cur)
		-- A point in the scene's frame, mm
		local function V(x, y, z)
			local wx, wy, wz = E.place.point(rel, x, y, z)
			return {x = wx, y = wy, z = wz}
		end
		for _, b in ipairs(d.of_type("ebox")) do
			if b.ints.layout == l.id then
				local s = el.box_solid(d.ents, b, geom, ceil)
				-- The symbol's lines in mm about its middle, a right, b up
				-- (simplified: no code, an equipment box's dash for it ([FP_EQUIP_CODE]);
				-- a Text3D on the face when one is asked for)
				local segs, x0, z0, x1, z1 = {}, math.huge, math.huge, -math.huge,
						-math.huge
				symbol(function(ax, az, bx, bz)
					segs[#segs + 1] = {ax, az, bx, bz}
					x0, x1 = math.min(x0, ax, bx), math.max(x1, ax, bx)
					z0, z1 = math.min(z0, az, bz), math.max(z1, az, bz)
				end, {id = b.id, ints = b.ints}, der.gangs)
				local k = LABEL_FIT * math.min(s.fw, s.fh) / math.max(x1 - x0, z1 - z0)
				local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
				for _, sg in ipairs(segs) do
					sg[1], sg[2] = (sg[1] - cx) * k, (sg[2] - cz) * k
					sg[3], sg[4] = (sg[3] - cx) * k, (sg[4] - cz) * k
				end
				-- The face's middle, its normal and its corners (u across it:
				-- along the wall, or the plan's x)
				local f = V(s.fx, s.fy, s.fz)
				local n = V(s.fx + s.nx, s.fy + s.ny, s.fz + s.nz)
				n = {x = n.x - f.x, y = n.y - f.y, z = n.z - f.z}
				-- (the back: of the box, of its mounting box if flush)
				local _, _, bd = el.box_size(b)
				local _, _, md = E.install_size(b)
				bd = bd + (b.ints.surface == 0 and md or 0)
				local ux, uz, vy, vz = s.nz, -s.nx, 1, 0
				if s.ny ~= 0 then
					ux, uz, vy, vz = 1, 0, 0, 1
				end
				local corners = {}
				for _, c in ipairs({{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) do
					local a, v = c[1] * s.fw / 2, c[2] * s.fh / 2
					corners[#corners + 1] = V(s.fx + ux * a, s.fy + vy * v,
							s.fz + uz * a + vz * v)
				end
				local m = b.ints.mat
				local rgb = m ~= 0 and E.palette_rgb(m) or M.PLASTIC_RGB
				local lum = (0.2126 * math.floor(rgb / 65536) +
						0.7152 * (math.floor(rgb / 256) % 256) + 0.0722 * (rgb % 256)) / 255
				local kind = el.ROLE_NAMES[b.ints.role]
				boxes3d_counts[kind] = (boxes3d_counts[kind] or 0) + 1
				local col = lum > 0.5 and magic.Color(0, 0, 0) or magic.Color(1, 1, 1)
				-- (from behind on a flush box's mounting box, whose back is
				-- seen unlit: white)
				boxes3d_at[#boxes3d_at + 1] = {id = b.id, layout = l.id, f = f, n = n,
						bk = {x = f.x - n.x * bd, y = f.y - n.y * bd, z = f.z - n.z * bd},
						corners = corners, segs = segs, hw = (x1 - x0) / 2 * k,
						hh = (z1 - z0) / 2 * k, dark = lum <= 0.5, col = col,
						bcol = b.ints.surface == 0 and magic.Color(1, 1, 1) or col}
			end
		end
	end
end

-- The camera's right, up and forward (its rotation is Quaternion(pitch,
-- yaw, 0)) and where it is, mm
local function camera_frame()
	local yaw, pitch = math.rad(S.yaw), math.rad(S.pitch)
	return {x = math.cos(yaw), y = 0, z = -math.sin(yaw)},
			{x = math.sin(yaw) * math.sin(pitch), y = math.cos(pitch),
			z = math.cos(yaw) * math.sin(pitch)},
			{x = S.pos.x * 1000, y = S.pos.y * 1000, z = S.pos.z * 1000},
			{x = math.sin(yaw) * math.cos(pitch), y = -math.sin(pitch),
			z = math.cos(yaw) * math.cos(pitch)}
end
local function dot(a, b)
	return a.x * b.x + a.y * b.y + a.z * b.z
end

-- A box's label as this frame draws it: its lines' ends in the scene's
-- frame, mm, its middle and colour; nil when the camera is not in front
-- of its face, but with the runs shown: then behind its back
local function label_lines(a, r, u, eye)
	local off, p = math.abs(dot(r, a.n)) * a.hw + math.abs(dot(u, a.n)) * a.hh + 2, a.f
	if dot({x = eye.x - a.f.x, y = eye.y - a.f.y, z = eye.z - a.f.z}, a.n) <= 0 then
		if not E.runs3d_on() then
			return nil
		end
		off, p = -off, a.bk
	end
	local c = {x = p.x + a.n.x * off, y = p.y + a.n.y * off,
		z = p.z + a.n.z * off}
	local out = {}
	for _, sg in ipairs(a.segs) do
		for k = 1, 3, 2 do
			out[#out + 1] = {x = c.x + r.x * sg[k] + u.x * sg[k + 1],
				y = c.y + r.y * sg[k] + u.y * sg[k + 1],
				z = c.z + r.z * sg[k] + u.z * sg[k + 1]}
		end
	end
	return out, c, p == a.f and a.col or a.bcol
end

-- Each frame: the labels built again on a change, drawn with their
-- layouts, and the tooltip. The labels' lines worked out again only when
-- the camera or a layout's shown changed, the box pointed at only when
-- the pointer did too. [FP_RUNS3D_PERF] The lines a line list on a node
-- (E.lines3d_material: the 3D view's last pass, after its tone map, as the
-- debug renderer's lines were), made only then: a debug line a frame each
-- was most of a frame's Lua (the user's phone: 10 FPS in 3D, 2-3 with the
-- runs and their labels from behind, ~1100 lines)
local label_key, hover_key, hover_best
local labels3d_node = scene:CreateChild("ElecLabels3D")
local function boxes3d()
	if not (S.electrical and S.view ~= "2d") then
		labels3d_node.enabled, label_key = false, nil
		return
	end
	local key = gen .. ":" .. M.build_gen .. ":" .. tostring(S.layout)
	if key ~= boxes3d_key then
		boxes3d_key = key
		build3d()
	end
	local shown = E.place.shown
	local r, u, eye, fwd = camera_frame()
	local rear = E.runs3d_on()
	local sh = {}
	for id, on in pairs(shown) do
		sh[#sh + 1] = id .. tostring(on)
	end
	table.sort(sh)
	local lk = table.concat({key, S.pos.x, S.pos.y, S.pos.z, S.yaw, S.pitch,
			table.concat(sh, " "), tostring(rear)}, ":")
	if lk ~= label_key then
		label_key = lk
		local out = {}
		for _, a in ipairs(boxes3d_at) do
			local l, _, col
			if shown[a.layout] ~= false then
				l, _, col = label_lines(a, r, u, eye)
			end
			local cr, cg, cb = col and col.r, col and col.g, col and col.b
			for _, p in ipairs(l or {}) do
				local n = #out
				out[n + 1], out[n + 2], out[n + 3] = W(p.x), W(p.y), W(p.z)
				out[n + 4], out[n + 5], out[n + 6], out[n + 7] = cr, cg, cb, 1
			end
		end
		if #out > 0 then
			buildat.set_line_geometry(labels3d_node, out)
			labels3d_node:GetComponent("CustomGeometry"):SetMaterial(0, E.lines3d_material)
		end
		labels3d_node.enabled = #out > 0
		-- (counted for a check: none while nothing moves, elec_runs3d's perf)
		E.lines3d_made = (E.lines3d_made or 0) + 1
	end
	if E.over_ui() then
		return
	end
	local w, h = magic.graphics.width, magic.graphics.height
	local hk = lk .. ":" .. S.mx .. ":" .. S.my .. ":" .. w .. ":" .. h .. ":" .. E.cam3d.fov
	if hk ~= hover_key then
		hover_key, hover_best = hk, nil
		local bd = math.huge
		for _, a in ipairs(boxes3d_at) do
			if shown[a.layout] ~= false and dot({x = a.f.x - eye.x, y = a.f.y - eye.y,
					z = a.f.z - eye.z}, fwd) > 0 and (rear or dot({x = eye.x - a.f.x,
					y = eye.y - a.f.y, z = eye.z - a.f.z}, a.n) > 0) then
				local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
				for _, c in ipairs(a.corners) do
					local p = E.cam3d:WorldToScreenPoint(magic.Vector3(W(c.x), W(c.y), W(c.z)))
					x0, x1 = math.min(x0, p.x * w), math.max(x1, p.x * w)
					y0, y1 = math.min(y0, p.y * h), math.max(y1, p.y * h)
				end
				local dd = geom.len((x0 + x1) / 2 - S.mx, (y0 + y1) / 2 - S.my)
				if S.mx >= x0 - 4 and S.mx <= x1 + 4 and S.my >= y0 - 4 and
						S.my <= y1 + 4 and dd < bd then
					hover_best, bd = a, dd
				end
			end
		end
	end
	local best = hover_best
	boxes3d_tip = best and tip(best.id)
	if best then
		local p = dot({x = eye.x - best.f.x, y = eye.y - best.f.y, z = eye.z - best.f.z},
				best.n) > 0 and best.f or best.bk
		world_label(p.x, p.y, p.z, boxes3d_tip)
	end
end

-- Each frame in the plan view, from draw_overlay: the dimming, the
-- layer, the labels, what is pointed at, the run being drawn and a
-- switch's links; in 3D, the boxes
function E.elec_overlay(line, dashed)
	boxes3d()
	-- The boxes' cuboids in 3D only, by their own nodes: a parent's flag is
	-- not its children's (Urho3D's Node.enabled)
	for _, c in ipairs(E.ebox_nodes or {}) do
		c.node.enabled = S.view ~= "2d" and E.place.shown[c.layout] ~= false
	end
	-- [FP_ELEC_RUNS_3D] (elec_runs3d.lua)
	E.runs3d_frame()
	local on = S.electrical and S.view == "2d"
	local aw, ao = dim_alphas()
	dim_node.enabled = on and aw > 0
	lines_node.enabled = on
	thick_node.enabled = on
	fill.node.enabled = on
	hl_node.enabled = false
	-- The whole subtree: .enabled is the node's own, and the labels are
	-- its children (they showed in 3D and with Electrical off: a tester)
	labels_node:SetDeepEnabled(on)
	dim_objects_node.enabled = on and ao > 0
	-- [FP_EL_OBJECTS_HIDDEN] Objects hidden: their own nodes (meshes, caps,
	-- a volume's) off, again after a rebuild made them or the layouts' pass
	-- (editor.lua, before this in a frame) enabled them (place.shown_n);
	-- back on by that pass, made to run again
	local hide = on and settings().el_objects == 3
	local hkey = hide and M.build_gen .. ":" .. tostring(E.place.shown_n)
	if hkey ~= hide_key then
		if hide then
			for id, it in pairs(E.inst_data) do
				if not it.hosted then
					-- (deep: a glass or lamp entry's faces can be a child,
					-- [FP_GLASS_NO_SHADOW])
					for _, n in ipairs(E.inst_nodes[id] or {}) do
						n:SetDeepEnabled(false)
					end
					local vm = E.voxel_meshes[id]
					if vm then
						-- (deep: its image cells are its children)
						vm.node:SetDeepEnabled(false)
					end
				end
			end
		elseif hide_key then
			E.place.shown = {}
		end
		hide_key = hkey
	end
	if not on then
		return
	end
	local d = doc()
	local st = settings()
	local cut = st.cut
	if alpha_key ~= aw .. ":" .. ao then
		alpha_key = aw .. ":" .. ao
		dim_material:SetShaderParameter("MatDiffColor", magic.Color(1, 1, 1, aw))
		dim_objects_material:SetShaderParameter("MatDiffColor",
				magic.Color(1, 1, 1, ao))
	end
	local okey = M.build_gen .. ":" .. cut .. ":" .. tostring(S.layout)
	if okey ~= dim_objects_key then
		dim_objects_key = okey
		dim_objects_node.position = magic.Vector3(0, W(cut) - 0.0024, 0)
		local g = dim_objects_node:GetComponent("CustomGeometry") or
				dim_objects_node:CreateComponent("CustomGeometry")
		g:SetNumGeometries(1)
		g:BeginGeometry(0, magic.TRIANGLE_LIST)
		local c = magic.Color(1, 1, 1, 1)
		for _, it in pairs(E.inst_data) do
			if not it.hosted and it.y0 < cut and it.foot and #it.foot >= 3 then
				for _, t in ipairs(geom.triangulate(it.foot)) do
					for k = 1, 3 do
						local p = it.foot[t[k]]
						g:DefineVertex(magic.Vector3(W(p[1]), 0, W(p[2])))
						g:DefineNormal(magic.Vector3(0, 1, 0))
						g:DefineColor(c)
					end
				end
			end
		end
		g:Commit()
		g:SetMaterial(0, dim_objects_material)
	end
	local y = W(cut) - 0.002
	if dim_key ~= cut then
		dim_key = cut
		dim_node.position = magic.Vector3(0, W(cut) - 0.0025, 0)
		local g = dim_node:GetComponent("CustomGeometry") or
				dim_node:CreateComponent("CustomGeometry")
		g:SetNumGeometries(1)
		g:BeginGeometry(0, magic.TRIANGLE_LIST)
		local r = 2000
		local c = magic.Color(1, 1, 1, 1)
		for _, p in ipairs({{-r, -r}, {r, r}, {r, -r}, {-r, -r}, {-r, r}, {r, r}}) do
			g:DefineVertex(magic.Vector3(p[1], 0, p[2]))
			g:DefineNormal(magic.Vector3(0, 1, 0))
			g:DefineColor(c)
		end
		g:Commit()
		g:SetMaterial(0, dim_material)
	end
	local der = E.elec_derived()
	local _, _, _, _, _, _, cuts = plan_paths()
	-- (the zoom only while the symbols are the screen's size; else only
	-- the lines again, emit_lines, while they are thicker than a pixel or
	-- there are twins: their width and lanes are the screen's)
	local key = gen .. ":" .. (st.el_sym > 0 and "" or mm_per_px()) .. ":" ..
			tostring(S.layout) .. ":" .. cut .. ":" .. st.el_sym .. ":" ..
			st.el_text .. ":" .. st.el_labels .. ":" .. st.el_warn .. ":" ..
			st.el_circuit .. ":" .. st.el_exist .. ":" .. tostring(avoid) .. ":" .. hidden_n ..
			":" .. tostring(st.el_cut) .. ":" .. tostring(st.el_one_size) .. ":" .. E.board_cut_sel(cuts)
	if key ~= lines_key then
		lines_key, lines_zoom, label_hits = key, nil, {}
		build_lines(y)
	end
	local zoom = (line_px() == 1 and not lines_twins) and "" or
			mm_per_px()
	if zoom ~= lines_zoom then
		lines_zoom = zoom
		emit_lines(y)
	end
	lines_node.enabled = lines_n > 0
	thick_node.enabled = thick_n > 0
	fill.node.enabled = fill.n > 0
	-- (an exported picture: none of the selection, the pointer or a tool)
	if E.picturing then
		return
	end
	local accent = magic.Color(1.0, 0.6, 0.1)
	-- (into the selection's node while sink is set)
	local sink
	local function seg(ax, az, bx, bz, col)
		if sink then
			return sink(ax, az, bx, bz, col)
		end
		line(ax, az, bx, bz, col)
	end
	-- A line as thick as the layer's (line_px), by lines side by side
	local lw, k = line_px(), mm_per_px()
	local function wide(ax, az, bx, bz, col, w)
		local dx, dz = bx - ax, bz - az
		local l = geom.len(dx, dz)
		w = w or lw
		if w <= 1 or l == 0 then
			return seg(ax, az, bx, bz, col)
		end
		local nx, nz = -dz / l * k, dx / l * k
		for t = 0, w - 1 do
			local o = t - (w - 1) / 2
			seg(ax + nx * o, az + nz * o, bx + nx * o, bz + nz * o, col)
		end
	end
	-- The selection, where a drag has it: a run's points and the middles
	-- of its segments (a point added there) on the floor it was drawn on
	local dg = S.drag and S.drag.kind == "elec" and S.drag
	local paths, _, drawn, ends, revs = plan_paths()
	local here = {}
	for _, b in ipairs(boxes_here()) do
		here[b.id] = b
	end
	-- A box's ring: a stacked box's at its symbol; a dragged one's where it
	-- goes; none for one on another floor (a riser's other end). The
	-- selection's 2 units round (past a lamp's dot, 1.8:
	-- [FP_EL_FILL_MOUNTING]), a hover's (col) 2.35, outside it
	local ringed = {}
	local function ring(id, col)
		local x, z
		if dg and dg.box == id then
			x, z = el.box_xz(d.ents, {ints = dg.ints}, geom)
		elseif here[id] then
			x, z = here[id].x, here[id].z
		end
		if not x or ringed[id .. tostring(col)] then
			return
		end
		ringed[id .. tostring(col)] = true
		local s = (col and 2.35 or 2) * sym_unit()
		for t = 0, 15 do
			local a0, a1 = t / 16 * 2 * math.pi, (t + 1) / 16 * 2 * math.pi
			wide(x + s * math.cos(a0), z + s * math.sin(a0), x + s * math.cos(a1),
					z + s * math.sin(a1), col or accent)
		end
	end
	-- (the selection 2 px wider than the run: a circuit's orange is near the
	-- accent; a hover the run's width, the selection's edges past it)
	local function run_line(pts, col, w)
		for j = 2, #pts do
			wide(pts[j - 1][1], pts[j - 1][2], pts[j][1], pts[j][2], col or accent, w or lw + 2)
		end
	end
	-- A run's handle: a point's square, a segment's middle's +; h its half
	-- size, w its strokes' pixels (1 if nil; the square's sides past its
	-- corners by half that, so that they meet)
	local function handle(hd, col, h, w)
		w = w or 1
		local e = (w - 1) / 2 * k
		if hd.pt then
			for _, s in ipairs({{-h - e, -h, h + e, -h}, {h, -h - e, h, h + e},
					{h + e, h, -h - e, h}, {-h, h + e, -h, -h - e}}) do
				wide(hd.x + s[1], hd.z + s[2], hd.x + s[3], hd.z + s[4], col, w)
			end
		else
			wide(hd.x - h, hd.z, hd.x + h, hd.z, col, w)
			wide(hd.x, hd.z - h, hd.x, hd.z + h, col, w)
		end
	end
	-- **What goes with the selection, highlighted as it is** (the user): a
	-- selected run's two boxes, a selected box's runs. Kept on a node while
	-- nothing is dragged, as overlay.lua keeps its selection's ([FRAME_WORK]):
	-- a selected run at 4 px was some 200 debug lines a frame.
	local ks = {}
	for id, kind in pairs(S.sel) do
		ks[#ks + 1] = id .. kind
	end
	table.sort(ks)
	-- (the display's density: a touch handle's size)
	local hk = not S.drag and here_key .. ":" .. cut .. ":" .. buildat.display_density() ..
			":" .. table.concat(ks, " ")
	local hl_out = hk and hk ~= hl_key and {}
	hl_node.enabled, hl_key = hk and true or false, hk
	if hl_out then
		local hy = W(cut) - 0.001
		sink = function(ax, az, bx, bz, c)
			local n = #hl_out
			hl_out[n + 1], hl_out[n + 2], hl_out[n + 3] = W(ax), hy, W(az)
			hl_out[n + 4], hl_out[n + 5], hl_out[n + 6], hl_out[n + 7] = c.r, c.g, c.b, 1
			hl_out[n + 8], hl_out[n + 9], hl_out[n + 10] = W(bx), hy, W(bz)
			hl_out[n + 11], hl_out[n + 12], hl_out[n + 13], hl_out[n + 14] = c.r, c.g, c.b, 1
		end
	end
	for id, kind in pairs(hk and not hl_out and {} or S.sel) do
		local r = kind == "erun" and der.runs[id]
		local e = d.ents[id]
		local pts = r and (dg and dg.run == id and dg.x and
				bowed(drag_drawn(dg), r.rev) or
				drawn[id])
		if pts then
			-- [FP_TOUCH_RUN_HANDLES] **By touch, in CSS pixels and edged in
			-- white** (the user on a phone: "I can't see any middle dot": 12
			-- device pixels by 1 in the run's colour, on its line): 20
			-- across (some 3.5 mm on a phone, 2.5-3 device pixels to one;
			-- display_density, 1 natively), a CSS pixel's stroke with one
			-- of white either side that sets it off the line; every white
			-- first, so that a near one covers no orange. Picked as before
			-- (handle_at). 6 px and 1 px with a pointer, as before.
			local h, w = 6 * k, 1
			if S.touch then
				local u = buildat.display_density()
				h, w = 10 * u * k, math.max(1, math.floor(u + 0.5))
			end
			run_line(pts)
			ring(e.ints.a)
			ring(e.ints.b)
			local hds = paths[id] == r.pts and not dg and handles(r, ends[id], revs[id]) or {}
			for _, hd in ipairs(S.touch and hds or {}) do
				handle(hd, magic.Color(1, 1, 1), h, 3 * w)
			end
			for _, hd in ipairs(hds) do
				handle(hd, accent, h, w)
			end
		elseif kind == "ebox" and e then
			ring(id)
			if not (dg and dg.box == id) then
				for rid, rp in pairs(drawn) do
					local re = d.ents[rid]
					if re.ints.a == id or re.ints.b == id then
						run_line(rp)
					end
				end
			end
		end
	end
	sink = nil
	if hl_out then
		-- (E.elec_sel_lines for a check: fp_elec selhandles)
		E.elec_sel_lines = hl_out
		buildat.set_line_geometry(hl_node, hl_out)
		hl_node:GetComponent("CustomGeometry"):SetMaterial(0, top_materials.hl)
	end
	-- What a controller controls, dashed to each load, while it is selected or
	-- being linked
	local sw = S.elec.link and d.ents[S.elec.link] or
			S.primary and d.ents[S.primary]
	if sw and sw.type == "ebox" and el.CONTROLLERS[sw.ints.role] then
		local sx, sz = el.box_xz(d.ents, sw, geom)
		for g = 1, el.outputs(sw) do
			for _, l in ipairs(sw.lists["controls" .. g] or {}) do
				local le = d.ents[l]
				if le and le.ints.layout == S.layout then
					local lx, lz = el.box_xz(d.ents, le, geom)
					dashed({{sx, sz}, {lx, lz}}, g == 1 and magic.Color(0.9, 0.6, 0.0) or
							magic.Color(0.0, 0.7, 0.6))
				end
			end
		end
	end
	-- The run being drawn, to the pointer
	local dr = S.elec.draw
	local x, z = cursor_floor()
	-- (a chain's only onto a box: elsewhere a click ends the chain)
	if dr and S.tool == "erun" and not (dr.chain and not run_box_at(x, z)) then
		local a = d.ents[dr.a]
		if a then
			local ax, az = el.box_xz(d.ents, a, geom)
			local pts = {{ax, az}}
			for _, p in ipairs(dr.pts) do
				pts[#pts + 1] = p
			end
			if x then
				-- (where a click puts the point)
				pts[#pts + 1] = {snapped_cursor()}
			end
			if dr.layout == S.layout then
				run_line(symbol_ends(pts, here[dr.a]), nil, lw)
			end
		end
	end
	-- **The tooltip**: what the pointer is on, named (none at where a
	-- finger last was: [FP_TOUCH_NO_HOVER_GUIDE]; E.elec_tip the text, for
	-- a check)
	E.elec_tip = nil
	if x and not E.over_ui() and not S.touch then
		local b = S.tool == "erun" and run_box_at(x, z) or box_at(x, z)
		local r = not b and run_at(x, z)
		if b or r then
			E.elec_tip = tip(b and b.id or r)
			world_label(x, 0, z - 24 * mm_per_px(), E.elec_tip)
		end
	end
	-- [FP_HOVER_CONSISTENT] **What a click acts on, in the guide's colour**
	-- (cyan: it selects; green: it does more): a box ringed, a run's line
	-- and its end boxes, a selected run's handle
	-- (none in a drag, where the press's pick is stale, nor by touch: no
	-- hover, the last tap's stays)
	for _, h in ipairs(not (S.drag or S.touch) and S.guide and S.guide.hl or {}) do
		local col, e = h.col or E.HOVER, d.ents[h.id or 0]
		local r = h.kind == "erun" and e and der.runs[h.id]
		if h.kind == "ebox" then
			ring(h.id, col)
		elseif r and (h.pt or h.ins) then
			for _, hd in ipairs(paths[h.id] == r.pts and handles(r, ends[h.id],
					revs[h.id]) or {}) do
				if hd.pt == h.pt and hd.ins == h.ins then
					handle(hd, col, 9 * k)
				end
			end
		elseif r and drawn[h.id] then
			run_line(drawn[h.id], col, lw)
			ring(e.ints.a, col)
			ring(e.ints.b, col)
		end
	end
end

-- [FP_PDF_EXPORT] **The layer as the plan view would draw it, as data**,
-- for a PDF page (export_pdf.lua): build_lines with the settings over and
-- mm_px millimetres a pixel. Its lines {ax, az, bx, bz, col, owner, a
-- leader, a thick stroke, a dot's radius or a fill's points} (a
-- twin's lane made lines), its texts {x, z, text, mm, col, yaw, ha, va,
-- owner, listed}, boxes_here's boxes, plan_paths' drawn curves and each
-- switch box's inserts ([FP_BOARD_RUN_CUT] a line's 10th, a text's 11th:
-- [FP_BOARD_RUN_MARK] "stub" a cut board run's mark, drawn on a page
-- with its far box; plan_paths' cuts too); the
-- screen's made again on the next frame. (A box's
-- label then its label alone, else its name, and a run's no circuit
-- number between two labelled boxes: build_lines.)
function E.elec_collect(over, mm_px)
	local was = {E.settings_over, E.capture_size, S.span}
	E.settings_over, E.capture_size, S.span = over, {1000, 1000}, 1000 * mm_px
	here_key = nil
	local texts, lines = {}, {}
	text_sink = function(x, z, text, mm, col, yaw, ha, va)
		-- ([FP_CIRCUIT_LABELS] the 12th: its text without the size, a
		-- listing's entry_text's, a label's by its cable line; not found:
		-- said)
		local sw, alt = E.size_swaps and E.size_swaps[owner], E.text_alt
		if sw and not listed and not E.text_flag then
			alt = E.size_swap(text, sw)
			if alt == text and not text:find(sw[1], 1, true) then
				log:info("fp elec: size swap missed: " .. text:gsub("\n", "|"))
			end
		end
		texts[#texts + 1] = {x, z, text, mm, col, yaw or 0, ha, va, owner, listed, E.text_flag, alt}
	end
	seg_owners, least_w = {}, over.el_least_w
	local boxes, drawn, cuts
	-- (the screen's state back whatever happens)
	local ok2, why = pcall(function()
		build_lines(0)
		boxes = boxes_here()
		local s = sym_unit()
		local _, _, d3, _, _, _, c7 = plan_paths()
		drawn, cuts = d3, c7
		local sg = lines_segs
		-- ([FP_EL_FILL_MOUNTING] the fills and the strokes over them listed
		-- last: drawn over the runs, as the view's fill_node)
		local top = {}
		for k = 1, #sg, 5 do
			local o, lead = seg_owners[(k - 1) / 5 + 1], lines_leads[(k - 1) / 5 + 1]
			-- ([FP_EL_FILL_MOUNTING] a stroke over a fill, 1, as thin as any)
			local t = lines_thick[(k - 1) / 5 + 1]
			local wide, into = t == true, t == 1 and top or lines
			local function add(ax, az, bx, bz, c)
				into[#into + 1] = {ax, az, bx, bz, c, o, lead, wide}
			end
			-- ([FP_BOARD_RUN_CUT] its flag, cut_flags', on what it makes)
			local n1, n2, fl = #lines, #top, E.cut_flags[(k - 1) / 5 + 1]
			if sg[k] == "dot" then
				-- ([FP_TICK_N_PE] a filled dot: its radius the 9th, the 8th
				-- being a thick stroke's flag)
				lines[#lines + 1] = {sg[k + 1], sg[k + 2], sg[k + 1], sg[k + 2], sg[k + 4], o,
					lead, false, sg[k + 3]}
			elseif sg[k] == "fill" then
				-- ([FP_EL_FILL_MOUNTING] a filled outline: its points {x, z} the
				-- 9th, its extent the line)
				local p, x0, z0, x1, z1 = sg[k + 1], math.huge, math.huge, -math.huge, -math.huge
				for _, q in ipairs(p) do
					x0, z0 = math.min(x0, q[1]), math.min(z0, q[2])
					x1, z1 = math.max(x1, q[1]), math.max(z1, q[2])
				end
				top[#top + 1] = {x0, z0, x1, z1, sg[k + 4], o, lead, false, p}
			elseif sg[k] == "lane" then
				-- ([FP_BOARD_RUN_MARK] a cut run's leg alone, "stub")
				local cp = cuts[sg[k + 1]]
				for _, pts in ipairs(cp and {cp[4]} or {drawn[sg[k + 1]]}) do
					local n0 = #lines
					if sg[k + 3] then
						dashes(pts, sg[k + 2], s, add)
					else
						for j = 2, #pts do
							add(pts[j - 1][1], pts[j - 1][2], pts[j][1], pts[j][2], sg[k + 2])
						end
					end
					for j = n0 + 1, cp and #lines or 0 do
						lines[j][10] = "stub"
					end
				end
			else
				add(sg[k], sg[k + 1], sg[k + 2], sg[k + 3], sg[k + 4])
			end
			for _, m in ipairs(fl and {{lines, n1}, {top, n2}} or {}) do
				for j = m[2] + 1, #m[1] do
					m[1][j][10] = fl
				end
			end
		end
		for _, l in ipairs(top) do
			lines[#lines + 1] = l
		end
	end)
	text_sink, seg_owners, owner, least_w = nil, nil, nil, nil
	E.settings_over, E.capture_size, S.span = was[1], was[2], was[3]
	here_key, lines_key = nil, nil
	if not ok2 then
		error(why, 0)
	end
	-- ([FP_PDF_SIGNALS] with its gangs' groups' letters, "2×vaihto (A, B)",
	-- a parallel or series group's by output as its runs' tokens say them,
	-- "(A1, A2)"; "-" a gang controlling nothing)
	-- simplified: a big cabinet's cell is cut with "..." in the PDF's 52 mm
	-- column; wrap the table's cells once that matters
	local der, letter, inserts = E.elec_derived(), {}, {}
	for _, g in ipairs(der.groups) do
		for i, ch in ipairs(g.chain) do
			letter[ch] = g.letter .. (g.mode ~= 1 and #g.chain > 1 and i or "")
		end
	end
	for _, b in ipairs(boxes) do
		if el.CONTROLLERS[b.e.ints.role] then
			local l = {}
			for g = 1, el.outputs(b.e) do
				l[g] = letter[b.id .. "/" .. g] or "-"
			end
			inserts[b.id] = inserts_short(der, b.e) .. " (" .. table.concat(l, ", ") .. ")" ..
					(b.e.ints.mains == 1 and ", mains powered" or "")
		end
	end
	-- ([FP_PDF_EXITS_MARGIN] and the runs' ticks' rectangles)
	return {lines = lines, texts = texts, boxes = boxes, drawn = drawn, cuts = cuts,
		inserts = inserts, ticks = placed_lists["pdf " .. over.el_text].ticks, size_swaps = E.size_swaps}
end
-- (and how much the plan under the layer is dimmed, by walls and objects)
E.elec_dim_alphas = dim_alphas

--
-- For a check ([FP_ELECTRICAL]'s): "event fp_elec <command> <args>",
-- tool_electrical_check.lua
--
do
	local ok, err, install = buildat.run_script_file("main/tool_electrical_check.lua")
	assert(ok and type(install) == "function", "floorplanner: " ..
			"tool_electrical_check.lua: " .. tostring(err))
	install(E, {
		M = M, R = R, S = S, W = W, boxes_here = boxes_here, build3d = build3d,
		camera_frame = camera_frame, circuit_color = circuit_color,
		circuits = circuits, dim_alphas = dim_alphas, dim_node = dim_node,
		dim_objects_node = dim_objects_node, doc = doc, done = done, el = el,
		geom = geom, inserts_short = inserts_short, label_lines = label_lines,
		line_px = line_px, log = log, magic = magic, mm_per_px = mm_per_px,
		overlap = overlap, plan_paths = plan_paths, refresh_panels = refresh_panels,
		run_at = run_at, select = select, send = send, settings = settings,
		sym_unit = sym_unit, symbol = symbol,
		boxes3d_at = function() return boxes3d_at end,
		boxes3d_counts = function() return boxes3d_counts end,
		boxes3d_tip = function() return boxes3d_tip end,
		label_at = function() return label_at end,
		label_counts = function() return label_counts end,
		label_text = function() return label_text end,
		labels_node = function() return labels_node end,
		lines_n = function() return lines_n end,
		placed_blocks = function() return placed_blocks end,
		placed_syms = function() return placed_syms end,
		thick_n = function() return thick_n + fill.n end,
		set_avoid = function(v) avoid, lines_key = v, nil end,
		set_listing = function(v) listing, lines_key = v, nil end,
		placed_lists = function() return placed_lists end, crosses = crosses,
		entry_text = entry_text, apart = apart,
		-- ([FP_MULTI_BOARD] timed by electrical_perf_check, drawn again after)
		build_lines = function(y) build_lines(y); lines_key = nil end,
		set_boxes3d_key = function(v) boxes3d_key = v end})
end
end
-- vim: set noet ts=4 sw=4:
