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
-- Circuits window lists and edits the circuits. In 3D the boxes are
-- cuboids of the building, Electrical on or off; the view puts their
-- symbols on them, and no runs.
return function(E)
local S, M, geom, magic, panel = E.S, E.M, E.geom, E.magic, E.panel
local send, refresh_panels, pick_surface, cursor_floor = E.send, E.refresh_panels,
		E.pick_surface, E.cursor_floor
local snap_radius, grid_step, mm_per_px, world_label = E.snap_radius, E.grid_step,
		E.mm_per_px, E.world_label
local settings, scene, flat_material, log, W = E.settings, E.scene, E.flat_material,
		E.log, E.W
local ok, err, el = buildat.run_script_file("main/electrical.lua")
if not ok or type(el) ~= "table" then
	error("floorplanner: could not load electrical.lua: " .. tostring(err))
end
E.electrical = el
local R = el.ROLE
-- The roles that go on a wall, never the ceiling
local WALL_ONLY = {[R.switch] = true, [R.outlet] = true, [R.board] = true,
	[R.thermostat] = true, [R.cabinet] = true}

S.electrical = false
-- What the Box tool puts in, the route the Run tool draws, the circuit it
-- draws for, the run being drawn, the switch and gang being linked
S.elec = {role = R.outlet, surface = 0, outlet = 0, count = 1, gangs = 1, place = 0,
	size_w = 0, size_h = 0, size_d = 0, mat = 0, route = 2, circuit = nil, draw = nil, link = nil, gang = 1,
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
	return wn.kind .. ":" .. wn.id .. ":" .. (wn.circuit or "")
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
	seen = #d.of_type("ebox") > 0 and warn_keys() or {}
end
function E.elec_before_send()
	if stale and not next(hook().pending) then
		seen_now()
	end
end
function E.elec_new_warnings()
	local d, before = hook(), not stale and seen
	local out = {}
	if before and #d.of_type("ebox") > 0 then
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

local function circuits()
	local out = doc().of_type("circuit")
	table.sort(out, function(a, b)
		if a.ints.number ~= b.ints.number then
			return a.ints.number < b.ints.number
		end
		return a.id < b.id
	end)
	return out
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
-- data separately, or one circuit at a time"): all, power, data or the
-- circuits numbered n (main.cpp's el_circuit)
local function circuit_shown(c)
	local f = settings().el_circuit
	return f == 0 or c ~= nil and (f == -1 and c.ints.kind == 0 or
			f == -2 and c.ints.kind == 1 or c.ints.number == f)
end

-- The boxes the filter shows, by id: those on a shown circuit's run; one
-- on none counts as power, an RJ45 outlet as data
local function boxes_shown()
	local d, f, out, ran = doc(), settings().el_circuit, {}, {}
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
			out[b.id] = f == (b.ints.role == R.outlet and b.ints.outlet == 1 and -2 or -1)
		end
	end
	return out
end

local function circuit_text(c)
	return c.ints.number .. ": " .. (c.strs.name ~= "" and c.strs.name or
			(c.ints.kind == 1 and "data" or "power")) .. " (" ..
			(c.ints.kind == 1 and "" or c.ints.fuse .. " A, ") ..
			el.SECTIONS[c.ints.section] .. ")"
end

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
		return "run " .. id .. " of circuit " .. (c and c.ints.number or "?") ..
				", " .. el.box_name(d.ents, e.ints.a) .. " - " ..
				el.box_name(d.ents, e.ints.b) .. exist_text(E.elec_derived().runs[id])
	elseif e.type ~= "ebox" then
		return e.type .. " " .. id
	end
	local i = e.ints
	local t
	if i.role == R.outlet then
		t = (i.outlet == 1 and "data outlet (RJ45)" or "earthed outlet (Schuko)") ..
				(i.count > 1 and " x" .. i.count or "")
	elseif i.role == R.switch then
		local b = E.elec_derived().boxes[id]
		t = "switch box, " .. (b and b.inserts or "")
	elseif i.role == R.thermostat then
		t = "thermostat"
	elseif i.role == R.cabinet then
		t = "automation cabinet, " .. i.gangs .. " contactor" .. (i.gangs > 1 and "s" or "")
	elseif i.role == R.ceiling then
		t = "lamp at a ceiling box"
	elseif i.role == R.board then
		t = "board, main fuse " .. i.fuse .. " A"
	elseif i.role == R.equipment then
		t = "equipment connection"
	elseif i.role == R.device then
		t = "device box"
	else
		t = "junction box"
	end
	return t .. (e.strs.name ~= "" and " '" .. e.strs.name .. "'" or "") ..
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
-- (build_lines), not change them.
local here_key, here_cache, paths_cache
local function boxes_here()
	E.elec_derived()
	local st = settings()
	local key = gen .. ":" .. M.build_gen .. ":" .. tostring(S.layout) .. ":" ..
			st.el_exist .. ":" .. st.el_circuit .. ":" .. sym_unit() .. ":" .. mm_per_px()
	if key == here_key then
		return here_cache
	end
	here_key, paths_cache = key, nil
	local d, out = doc(), {}
	local walls = {}
	local hide = settings().el_exist == 2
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
					uz = uz, vx = vx, vz = vz, wall = f and true}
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
					h.stack, h.slot = st, k
				end
			end
			i = j + 1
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

-- The box whose symbol is at x, z, but skip's
local function box_at(x, z, skip)
	if not x then
		return nil
	end
	-- Anywhere on its symbol: a wall box's reaches about 2 units into
	-- the room, a ceiling box's is round its point (a click on a switch's
	-- lever missed it, the room under it taken: the user)
	local best, bd, s = nil, math.huge, sym_unit()
	local snap = snap_radius() * 1.5
	for _, b in ipairs(boxes_here()) do
		local o = b.wall and s or 0
		local dd = geom.len(b.x + b.vx * o - x, b.z + b.vz * o - z)
		if b.id ~= skip and dd <= math.max(snap, (b.wall and 2 or 1.3) * s) and
				dd < bd then
			best, bd = b, dd
		end
	end
	return best
end

-- **A run bowed, as the plan draws it** (the user: "each run has a bend
-- to it automatically when represented, which makes it easy to follow
-- where its ends are going", off another run, a wall line; "a rounded turn
-- at the bend"): a control point off each segment's middle by twice its
-- bow, to the left as seen from the run's end toward the board (rev: its
-- b), the run's points between; the quadratic B-spline of those, end to
-- end. A run with no points is one arc that deep at its middle; one with
-- points is rounded at each, passing near it. Drawn and picked only: the
-- length is the points' path's. The second table: each segment's piece's
-- middle on the curve, where a point is added from.
-- simplified: a bow 10 % of the segment, 600 mm at most, the same at any
-- zoom; 16 lines a piece
local BOW, BOW_MAX, BOW_N = 0.1, 600, 16
local function bowed(pts, rev)
	local q = {pts[1]}
	for j = 2, #pts do
		local p, n = pts[j - 1], pts[j]
		local dx, dz = n[1] - p[1], n[2] - p[2]
		local l = geom.len(dx, dz)
		local k = l > 0 and 2 * math.min(BOW * l, BOW_MAX) / l * (rev and -1 or 1) or 0
		q[#q + 1] = {(p[1] + n[1]) / 2 - dz * k, (p[2] + n[2]) / 2 + dx * k}
		q[#q + 1] = n
	end
	local out, mids = {pts[1]}, {}
	for i = 2, #q - 1 do
		local c = q[i]
		local a = i == 2 and q[1] or {(q[i - 1][1] + c[1]) / 2, (q[i - 1][2] + c[2]) / 2}
		local b = i == #q - 1 and q[#q] or {(c[1] + q[i + 1][1]) / 2, (c[2] + q[i + 1][2]) / 2}
		for t = 1, BOW_N do
			local u = t / BOW_N
			local w0, w1, w2 = (1 - u) * (1 - u), 2 * u * (1 - u), u * u
			out[#out + 1] = {w0 * a[1] + w1 * c[1] + w2 * b[1], w0 * a[2] + w1 * c[2] + w2 * b[2]}
		end
		if i % 2 == 0 then
			mids[i / 2] = out[#out - BOW_N / 2]
		end
	end
	return out, mids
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

-- **A run to a stacked box ends at that box's symbol in the column**, not
-- at the stack's wall point (the user: which run goes to which box did
-- not show): the path p's end at a (its first point) or b moved to round
-- the symbol's middle, toward the path's next point; a and b boxes_here's
-- or nil. p itself when neither is stacked.
-- simplified: a circle 1.3 units round the middle, whatever the symbol
local function stack_ends(p, a, b)
	if not (p and p[2] and (a and a.stack or b and b.stack)) then
		return p
	end
	local s, q = sym_unit(), {}
	for k, v in ipairs(p) do
		q[k] = v
	end
	for _, e in ipairs({{a, 1, 2}, {b, #q, #q - 1}}) do
		local h, k, n = e[1], e[2], e[3]
		if h and h.stack then
			local cx, cz = h.x + h.vx * s, h.z + h.vz * s
			local dx, dz = q[n][1] - cx, q[n][2] - cz
			local l = geom.len(dx, dz)
			local r = l > 1.3 * s and 1.3 * s / l or 0
			q[k] = {cx + dx * r, cz + dz * r}
		end
	end
	return q
end

-- **Each run's path as this floor's plan draws it**: r.on's, but a run
-- within a stack, which has no length in the plan, beside the column from
-- one symbol to the other, on the side its boxes' labels are not; each
-- such run of a stack a lane further out. The second table: those runs'
-- direction away from the column. The third: the lines drawn, the others
-- bowed, a run to a stacked box from its symbol (stack_ends); the fourth:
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

-- (made once as boxes_here is)
local function plan_paths()
	local listed = boxes_here()
	local c = paths_cache
	if c then
		return c[1], c[2], c[3], c[4], c[5], c[6]
	end
	local d, der, s = doc(), E.elec_derived(), sym_unit()
	local here = {}
	for _, b in ipairs(listed) do
		here[b.id] = b
	end
	local ids = {}
	local hide = settings().el_exist == 2
	for id, r in pairs(der.runs) do
		if circuit_shown(d.ents[d.ents[id].ints.circuit]) and not (hide and r.exist) then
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
			ends[id], revs[id] = stack_ends(p, a, b), rev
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
	paths_cache = {out, away, drawn, ends, revs, twins}
	return out, away, drawn, ends, revs, twins
end

-- The run whose drawn line is at x, z
local function run_at(x, z)
	if not x then
		return nil
	end
	local best, bd = nil, snap_radius()
	local _, _, drawn, _, _, twins = plan_paths()
	for id, pts in pairs(drawn) do
		for i = 2, #pts do
			local p, q = pts[i - 1], pts[i]
			local _, _, _, dd = geom.nearest_on_segment(x, z, p[1], p[2], q[1], q[2])
			if dd <= bd then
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

-- A run's handles: its points (pt, its index), and the middle of each
-- segment's piece of the curve (ins, the index a point added there takes);
-- pts its path as the plan draws it (plan_paths' fourth), bowed rev's way
-- (the fifth)
-- simplified: on the floor it was drawn on only, not a riser's other
local function handles(r, pts, rev)
	local out = {}
	for k = 2, #r.pts - 1 do
		out[#out + 1] = {pt = k - 1, x = r.pts[k][1], z = r.pts[k][2]}
	end
	local _, mids = bowed(pts or r.pts, rev)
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

-- What a click of Select takes in the Electrical view: the selected run's
-- handle, a box, else a run
function E.elec_target()
	if not S.electrical or S.view ~= "2d" then
		return nil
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
	return r and {kind = "erun", id = r} or nil
end

-- [FP_LIGHTS_ELEC] **A light switch in 3D and walking**, as its cuboid is
-- drawn: the switch box the ray (o, d in world metres) meets first,
-- nearer than t when given, and its gang: of two, the half the ray meets,
-- 1 the left one seen from the front
function E.switch_at_ray(o, d, t)
	local best, gang, ceil
	for _, b in ipairs(doc().of_type("ebox")) do
		if b.ints.role == R.switch and b.ints.layout == S.view_layout then
			ceil = ceil or el.ceilings(doc().ents)
			local s = el.box_solid(doc().ents, b, geom, ceil)
			local bt = M.ray_instance_box({x = s.x, y = s.y, z = s.z, hx = s.hx,
					hy = s.hy, hz = s.hz, yaw = s.yaw, pitch = 0, roll = 0}, o, d)
			if bt and (not t or bt < t) then
				-- Its right: the side of (d.z, -d.x)
				local hx, hz = o.x + d.x * bt - W(s.x), o.z + d.z * bt - W(s.z)
				t, best = bt, b.id
				gang = b.ints.gangs > 1 and hx * d.z - hz * d.x > 0 and 2 or 1
			end
		end
	end
	return best, gang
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
		[R.board] = st.el_h_board,
		-- simplified: a thermostat at a switch's height, a cabinet at the
		-- board's
		[R.thermostat] = st.el_h_switch, [R.cabinet] = st.el_h_board})[role]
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
	-- A point dropped on its neighbour goes; one added there is none
	local pts = drag_pts(dg)
	local k = dg.ins and dg.ins + 1 or dg.pt + 1
	for _, n in ipairs({pts[k - 1], pts[k + 1]}) do
		if geom.len(n[1] - dg.x, n[2] - dg.z) < snap_radius() then
			if dg.ins then
				return
			end
			table.remove(pts, k)
			break
		end
	end
	local l = {}
	for j = 2, #pts - 1 do
		l[#l + 1] = math.floor(pts[j][1] + 0.5)
		l[#l + 1] = math.floor(pts[j][2] + 0.5)
	end
	send({{op = "set", ent = {id = dg.run, lists = {pts = l}}}}, done("run points"))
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
		-- One main board in the UI: a second click moves it
		local old = boards()[1]
		if old then
			send({{op = "set", ent = {id = old.id, ints = {layout = ints.layout,
					wall = ints.wall, along = ints.along, side = ints.side}}}},
					placed("board moved", "ebox", old.id))
		else
			local ph = doc().placeholder()
			send({{op = "create", ent = {id = ph, type = "ebox", ints = ints,
					strs = {name = "Main board"}}}}, placed("board placed", "ebox", ph))
		end
	end,
	guide = function(g, hl)
		local wp = wall_point()
		g.left = wp and ((boards()[1] and "move the board to wall " or
				"put the board on wall ") .. wp.wall .. ", " .. wp.along ..
				" mm along it") or "click a wall to put the board on"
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
				outlet = e.outlet, count = e.count, gangs = math.min(e.gangs,
				el.CONTROLLERS[e.role] and el.CONTROLLERS[e.role].max or e.gangs), size_w = e.size_w,
				size_h = e.size_h, size_d = e.size_d, mat = e.mat, place = e.place}, false, b)
		if ints then
			-- [FP_LIGHTS_ELEC] A ceiling box put under a lamp links it, and
			-- goes to its middle
			local lamps, cx, cz = {}, cursor_floor()
			for id, it in pairs(ints.role == R.ceiling and not ints.wall and
					E.inst_data or {}) do
				if E.is_lamp(id) and doc().ents[id].ints.layout == ints.layout and
						geom.point_in_polygon(cx, cz, it.foot) then
					lamps[#lamps + 1] = id
					ints.x, ints.z = math.floor(it.x + 0.5), math.floor(it.z + 0.5)
				end
			end
			local ph = doc().placeholder()
			send({{op = "create", ent = {id = ph, type = "ebox", ints = ints,
					lists = {lamps = lamps}}}},
					e.keep_box and done("box placed") or placed("box placed", "ebox", ph))
		end
	end,
	guide = function(g, hl)
		local b = box_at(cursor_floor())
		if b and not b.wall then
			g.left = "select " .. E.elec_name(b.id)
			return
		end
		local wp = b and {wall = b.e.ints.wall, along = b.e.ints.along,
				side = b.e.ints.side} or wall_point()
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
		local b = box_at(x, z)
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
				doc().notice("No circuit to draw for: add one in Circuits", "error")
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
			local loop = c.ints.kind == 0 and S.elec.unchecked == 0 and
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
						" would make a loop in circuit " .. c.ints.number,
						{"A circuit's runs are a tree: " .. (one and "there is a run " ..
						"between these boxes already" or #loop .. " runs join these " ..
						"boxes already") .. "."}, buttons, #buttons)
			else
				add()
			end
			-- Kept, chained: the next from the box this one ends at
			S.elec.draw = keep and {a = b.id, layout = S.layout, pts = {}, chain = true} or nil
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
		local b = box_at(x, z)
		local dr = S.elec.draw
		local c = current_circuit()
		if not dr then
			g.left = b and "start a run of circuit " .. (c and c.ints.number or
					"(none)") .. " at " .. E.elec_name(b.id) or
					"click a box or the board to start a run"
		elseif dr.chain then
			g.left = b and b.id ~= dr.a and "run on to " .. E.elec_name(b.id) or
					"click: end the chain"
			g.note = "Esc: end the chain"
		else
			g.left = b and b.id ~= dr.a and "end the run at " .. E.elec_name(b.id) or
					"a point of the run here"
			g.note = "Esc: give the run up; another floor: a riser"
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
					"ceiling and equipment boxes", "error")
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
		if not k then
			g.left = "click a switch box, a thermostat or a cabinet to link what it controls"
		elseif b and el.is_load(b.e) then
			g.left = "link or unlink " .. E.elec_name(b.id) .. " to " .. out ..
					" of " .. E.elec_name(sw)
		else
			g.left = "click the loads " .. out .. " controls"
		end
		g.note = "Esc: done linking"
	end,
}

-- The toolbar's part: the view's toggle, and while it is on its tools and
-- the Circuits window's toggle
function E.elec_toolbar(add)
	add("Electrical", E.keys.name("electrical"), function() E.elec_toggle() end,
			S.electrical)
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
	local n = #E.elec_derived().warnings
	add("Circuits" .. (n > 0 and " (" .. n .. ")" or ""), nil, function()
		-- (the touch mode's: a pane, [FP_TOUCH_ELEC])
		if M.sh.shell() then
			return M.sh.show("circuits")
		end
		-- In the Layouts window's place: both are at the top middle
		S.circuits_open = not S.circuits_open
		S.layouts_open = S.layouts_open and not S.circuits_open
		refresh_panels()
	end, S.circuits_open)
end

-- Between plans: off, as the panels are
function E.elec_suspend()
	S.electrical, S.circuits_open, S.elec.draw, S.elec.link = false, false, nil, nil
	E.elec_window()
	E.elec_overlay()
end

function E.elec_toggle()
	S.electrical = not S.electrical
	log:info("Electrical view " .. (S.electrical and "on" or "off"))
	-- kept on the client for the next join (editor.restore_view); the
	-- server's camera's toggles are its requests'
	if not E.camera then
		buildat.storage_write("electrical", S.electrical and "1" or "0")
	end
	if not S.electrical then
		S.circuits_open = false
		if IS_ELEC_TOOL[S.tool] then
			E.set_tool("select")
		end
	elseif not S.tool then
		-- (never without a tool in it, [FP_ELEC_SELECT_DEFAULT])
		S.tool = "select"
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
local OUTLET_CHOICES = {{"Schuko", 0}, {"RJ45", 1}}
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
		panel.field(props, i.role == R.equipment and "Label" or "Name",
				sel.strs.name, function(t)
			set(sel.id, {strs = {name = t}})
		end, 120, true)
		if i.role ~= R.board then
			dropdown(props, "Role", ROLE_CHOICES, i.role, function(v)
				-- Its outputs past the new role's go, with their links
				local k = el.CONTROLLERS[v]
				local ints = {role = v, gangs = math.min(i.gangs, k and k.max or 1)}
				-- (lamps only at a ceiling box)
				local lists = {lamps = v == R.ceiling and sel.lists.lamps or {}}
				for g = el.outputs({ints = ints}) + 1, el.outputs(sel) do
					lists["controls" .. g] = {}
				end
				send({{op = "set", ent = {id = sel.id, ints = ints, lists = lists}}})
			end)
		else
			int_field(sel.id, "Main fuse A", "fuse", i.fuse)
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
		if i.role == R.outlet then
			dropdown(props, "Outlets", OUTLET_CHOICES, i.outlet, function(v)
				set(sel.id, {ints = {outlet = v}})
			end)
			int_field(sel.id, "Count", "count", i.count)
		elseif i.role == R.ceiling then
			-- [FP_LIGHTS_ELEC] Its lamps, which a switch controlling it turns
			-- on and off when walking (E), circuits or not
			panel.label(props, #(sel.lists.lamps or {}) ..
					" lamps (a switch linked to this box turns them)")
			panel.button(props, S.linking == sel.id and "Done linking" or
					"Link lamps: click them", function()
				S.linking = S.linking ~= sel.id and sel.id or nil
				refresh_panels()
			end, S.linking == sel.id)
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
				send({{op = "set", ent = {id = sel.id, ints = {gangs = v}, lists = lists}}})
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
				e.place = i.wall == 0 and i.place or e.place
				use_tool("ebox")
			end)
		end
		return true
	elseif sel and sel.type == "erun" then
		local i = sel.ints
		local r = E.elec_derived().runs[sel.id]
		heading("Run " .. sel.id)
		panel.label(props, el.box_name(d.ents, i.a) .. " - " ..
				el.box_name(d.ents, i.b) .. exist_text(r))
		panel.label(props, "Drag a point, or a + to add one;")
		panel.label(props, "a point dropped on the next goes")
		local cs = {}
		for _, c in ipairs(circuits()) do
			cs[#cs + 1] = {circuit_text(c), c.id}
		end
		dropdown(props, "Circuit", cs, i.circuit, function(v)
			set(sel.id, {ints = {circuit = v}})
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
			int_field(sel.id, "Conduit mm (0: " .. settings().el_conduit_d .. ")",
					"conduit_d", i.conduit_d)
		end
		-- (the building's own, in a floor that cannot be opened)
		panel.check(props, "Conduit exists (may cross a closed cavity)",
				i.exist_conduit == 1, function()
			set(sel.id, {ints = {exist_conduit = 1 - i.exist_conduit}})
		end)
		panel.check(props, el.UNCHECKED, i.unchecked == 1, function()
			set(sel.id, {ints = {unchecked = 1 - i.unchecked}})
		end)
		local cables = {}
		for k = 0, 4 do
			cables[#cables + 1] = {el.CABLES[k], k}
		end
		dropdown(props, "Cable", cables, i.cable, function(v)
			set(sel.id, {ints = {cable = v}})
		end)
		dropdown(props, "Cross section", {{"the circuit's", 0}, {"1.5 mm2", 1},
				{"2.5 mm2", 2}, {"6.0 mm2", 3}}, i.section, function(v)
			set(sel.id, {ints = {section = v}})
		end)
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
			panel.label(props, r.conduit and "In a " .. r.conduit_d ..
					" mm conduit" .. (r.conduit_exist and ", existing" or "") or "No conduit")
			local t = {}
			for k, it in ipairs(r.kind == 1 and r.buy or {}) do
				t[k] = it.key
			end
			panel.label(props, "To buy: " .. (r.buy_cable == "none" and "no wires" or
					r.buy_cable) .. (#r.buy < #r.items and #t > 0 and " (" ..
					table.concat(t, " ") .. ")" or "") .. (r.conduit and not r.conduit_exist and
					", the conduit" or ""))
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
				panel.field(props, "Count", e.count, function(t)
					local v = tonumber(t)
					if v and v >= 1 and v <= 8 then e.count = math.floor(v) end
				end)
			elseif e.role == R.switch then
				dropdown(props, "Gangs", {{"one switch", 1}, {"two (two-gang)", 2}},
						e.gangs, function(v)
					e.gangs = v
					refresh_panels()
				end)
			elseif e.role == R.cabinet then
				panel.field(props, "Contactors", e.gangs, function(t)
					local v = tonumber(t)
					if v and v >= 1 and v <= el.OUTPUTS then e.gangs = math.floor(v) end
				end)
			end
			keep_check(props, "keep_box", "Keep adding (the tool stays)")
		end)
		if e.size_w + e.size_h + e.size_d + e.mat > 0 then
			local w, h, dd = el.box_size({ints = e})
			panel.label(props, string.format("Size %d x %d x %d mm, %s", w, h, dd,
					d.ents[e.mat] and "#" .. e.mat or "white plastic"))
		end
		panel.label(props, "Heights: Plan settings")
	elseif S.tool == "eboard" then
		panel.label(props, "Click a wall to put the board on;")
		panel.label(props, "with one, a click moves it")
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
				panel.label(props, "No circuits: add one in Circuits")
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

-- The Warnings list opened (the warnings count's, [FP_NOTICES])
function E.elec_open_warnings()
	S.elec.page = "warnings"
	if M.sh.shell() then
		M.sh.show("circuits")
	else
		S.circuits_open, S.layouts_open = true, false
	end
	refresh_panels()
end

-- A text in lines as wide as a touch mode's pane
-- simplified: by an average character's width at the text size; a text of
-- wide letters may still run a little past
-- (less, UI units: what is beside it)
local function pane_lines(text, less)
	local n = math.floor((M.sh.pane_w() - 48 - (less or 0)) / (9 * panel.share()))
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

-- **The Circuits window**: every circuit, picked to be drawn for and
-- edited, and the picked one's fields; or its other pages, what to buy and
-- the warnings
function E.elec_window()
	if E.elec_win then
		panel.discard(E.elec_win)
		E.elec_win = nil
	end
	if not (S.electrical and S.circuits_open) then
		return
	end
	local d = doc()
	local w = panel.window(magic.HA_CENTER, magic.VA_TOP, 0, S.panel_y or 50,
			false, "circuits")
	E.elec_win = w
	-- (the touch mode's pane, [FP_TOUCH_ELEC]: Back closes it, and the
	-- pieces one under another, side by side they ran off a phone's)
	local pane = panel.top(w) ~= w
	local top = panel.row(w)
	local warnings = E.elec_derived().warnings
	-- (counted as the toasts' count, those not hidden by Not now)
	local shown = #E.elec_shown_warnings()
	local hid = #warnings - shown
	for _, p in ipairs({{"Circuits", "circuits"}, {"To buy", "buy"}, {"Signals", "signals"},
			{"Warnings" .. (#warnings > 0 and " (" .. shown .. (hid > 0 and ", " ..
			hid .. " hidden" or "") .. ")" or ""), "warnings"}}) do
		panel.keep(function() return panel.button(top, p[1], function()
			S.elec.page = p[2]
			refresh_panels()
		end, (S.elec.page or "circuits") == p[2]) end)
	end
	if not pane then
		panel.keep(function() return panel.button(top, "Close", function()
			S.circuits_open = false
			refresh_panels()
		end) end)
	end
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
				local b = panel.button(row, pane and pane_lines(wn.text, 90) or wn.text,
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
			panel.label(w, pane and pane_lines(t) or t)
		end
		return
	end
	if S.elec.page == "buy" then
		-- The listing's lines, as the CSV has them, in two columns (one in
		-- the pane)
		local st = settings()
		local cables = "Cables: " .. st.el_slack .. " mm slack a box end, " ..
				st.el_waste .. " % waste (Plan settings)"
		panel.label(w, pane and pane_lines(cables) or cables)
		-- (the buttons a row of their own: beside the text the second
		-- ran past the window's edge)
		local row = pane and w or panel.row(w)
		panel.keep(function() return panel.button(row, "Export CSV",
				E.elec_export) end)
		panel.keep(function() return panel.button(row, "Export picture (PNG)",
				E.export_picture) end)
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
	local board = boards()[1]
	if board then
		panel.label(w, "Board '" .. board.strs.name .. "', main fuse " ..
				board.ints.fuse .. " A")
	end
	local cur = current_circuit()
	for _, c in ipairs(circuits()) do
		panel.keep(function() return panel.button(w, circuit_text(c), function()
			S.elec.circuit = c.id
			refresh_panels()
		end, cur and c.id == cur.id) end)
	end
	if board then
		panel.button(w, "Add a circuit", function()
			local n = 0
			for _, c in ipairs(circuits()) do
				n = math.max(n, c.ints.number)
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
	panel.label(w, "Circuit " .. i.number)
	panel.field(w, "Number", i.number, function(t)
		local v = tonumber(t)
		if v then set(cur.id, {ints = {number = math.floor(v + 0.5)}}) end
	end)
	panel.field(w, "Name", cur.strs.name, function(t)
		set(cur.id, {strs = {name = t}})
	end, 160, true)
	dropdown(w, "Kind", {{"power", 0}, {"data", 1}}, i.kind, function(v)
		set(cur.id, {ints = {kind = v, section = v == 1 and 4 or 1,
				cond = v == 1 and 0 or 7}})
	end)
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
	panel.field(w, "Other wires (a, b)", cur.strs.wires, function(t)
		set(cur.id, {strs = {wires = t}})
	end, 160, true)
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
	{8, "Run length"}, {16, "Box height"}, {32, "Box name"},
	{64, "Switch inserts"}, {128, "Legend"}}
E.ELEC_LABELS = LABELS
-- (down to 10 mm: the user's plan wanted under 50)
local SYM_STEPS, TEXT_STEPS = {{"screen (16 px)", 0}}, {}
for _, mm in ipairs({10, 15, 20, 25, 30, 40, 50, 75, 100, 150, 200, 300}) do
	SYM_STEPS[#SYM_STEPS + 1] = {mm .. " mm", mm}
	TEXT_STEPS[#TEXT_STEPS + 1] = {mm .. " mm", mm}
end
S.elec_view_folded = buildat.storage_read("elec_view_folded") == "1"

function E.elec_view_panel(w)
	local st = settings()
	panel.keep(function() return panel.mark(panel.button(w, "View", function()
		S.elec_view_folded = not S.elec_view_folded
		buildat.storage_write("elec_view_folded", S.elec_view_folded and "1" or "0")
		refresh_panels()
	end), S.elec_view_folded and "▼" or "▲") end)
	if S.elec_view_folded then
		return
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
	local function steps(label, list, k, unit)
		-- A value set otherwise (the plan file) shown as one more step
		local found, l = false, {}
		for i, c in ipairs(list) do
			found, l[i] = found or c[2] == st[k], c
		end
		if not found then
			l[#l + 1] = {st[k] .. unit, st[k]}
		end
		list = l
		dropdown(w, label, list, st[k], function(v) set(k, v) end)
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
	local cs = {{"all", 0}, {"power", -1}, {"data", -2}}
	for _, c in ipairs(circuits()) do
		cs[#cs + 1] = {c.ints.number .. (c.strs.name ~= "" and ": " .. c.strs.name or ""),
			c.ints.number}
	end
	steps("Circuits", cs, "el_circuit", "")
	steps("Symbol unit", SYM_STEPS, "el_sym", " mm")
	steps("Text", TEXT_STEPS, "el_text", " mm")
	steps("Objects", {{"normal", 0}, {"dim", 1}, {"faint", 2}, {"hidden", 3}},
			"el_objects", "")
	steps("Walls", {{"normal", 0}, {"dim", 1}, {"faint", 2}}, "el_walls", "")
	-- (a renovation's parts there already: hidden, a printout of the new)
	steps("Existing", {{"show", 0}, {"grey", 1}, {"hide", 2}}, "el_exist", "")
	panel.check(w, "Outlines (grey)", st.el_outline == 1, function()
		set("el_outline", 1 - st.el_outline)
	end)
	panel.check(w, "Warnings", st.el_warn == 1, function()
		set("el_warn", 1 - st.el_warn)
	end)
	for _, l in ipairs(LABELS) do
		local on = el.bit(st.el_labels, l[1])
		panel.check(w, l[2], on, function()
			set("el_labels", on and st.el_labels - l[1] or st.el_labels + l[1])
		end)
	end
	panel.view_only = was
end

--
-- The view
--
-- The building dimmed under the layer, over the plan's cut faces (3 mm
-- under the cut) and under its lines (1 mm)
local dim_node = scene:CreateChild("ElecDim")
local dim_material = magic.cache:GetResource("Material", "main/fp_dim.xml")
local lines_node = scene:CreateChild("ElecLines")
-- and those thicker than a pixel, as triangles (build_lines)
local thick_node = scene:CreateChild("ElecThick")
local thick_n = 0
-- The selection's highlights (elec_overlay)
local hl_node, hl_key = scene:CreateChild("ElecHighlight"), nil
-- The objects under the cut dimmed again, over the first (walls a little,
-- objects much)
local dim_objects_node = scene:CreateChild("ElecDimObjects")
local dim_objects_material = magic.cache:GetResource("Material", "main/fp_dim_objects.xml")
local dim_key, lines_key, lines_zoom, lines_n, dim_objects_key, alpha_key
-- How much of white each dim is, by the View panel's walls and objects:
-- the walls' over all of the plan, the objects' (what they end at) over
-- them; objects never brighter than the walls
-- simplified: picks; dim as the user's (3) left it
local WALL_A = {[0] = 0, 0.75, 0.9}
local OBJECT_A = {[0] = 0, 0.9, 0.97, 1}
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
local DARK = magic.Color(0.1, 0.25, 0.75)
-- A box on no circuit the filter shows
local FAINT = magic.Color(0.75, 0.75, 0.77)
-- A box or a whole run there already (a renovation's), while the View
-- panel greys those
local EXIST = magic.Color(0.45, 0.45, 0.45)
local SURFACE = magic.Color(0.65, 0.15, 0.65)
local WARN = magic.Color(1.0, 0.5, 0.0)
local CIRCUIT_COLORS = {magic.Color(0.85, 0.2, 0.1), magic.Color(0.1, 0.55, 0.15),
	magic.Color(0.1, 0.35, 0.85), magic.Color(0.75, 0.45, 0.0),
	magic.Color(0.55, 0.1, 0.7), magic.Color(0.0, 0.55, 0.55)}
local function circuit_color(c)
	return CIRCUIT_COLORS[((c and c.ints.number or 1) - 1) % #CIRCUIT_COLORS + 1]
end

-- A box's symbol, in its frame: p on the wall's face, u along the wall, v
-- into the room (a ceiling box: the plan's axes); s the symbol's size in
-- mm. seg(ax, az, bx, bz) in that frame's units of s.
local function symbol(seg, b, kinds)
	local i = b.ints
	local function circle(cx, cz, r, n)
		n = n or 16
		for k = 0, n - 1 do
			local a0, a1 = k / n * 2 * math.pi, (k + 1) / n * 2 * math.pi
			seg(cx + r * math.cos(a0), cz + r * math.sin(a0),
					cx + r * math.cos(a1), cz + r * math.sin(a1))
		end
	end
	local function rect(x0, z0, x1, z1)
		seg(x0, z0, x1, z0)
		seg(x1, z0, x1, z1)
		seg(x1, z1, x0, z1)
		seg(x0, z1, x0, z0)
	end
	local role = i.role
	if role == R.outlet then
		-- A socket outlet: a half circle open away from the wall on a stem;
		-- earthed (Schuko): the line across it; data: a triangle, TP
		local n = math.min(i.count, 4)
		for k = 1, n do
			local o = (k - (n + 1) / 2) * 2.4
			if i.outlet == 1 then
				seg(o - 1, 0.3, o + 1, 0.3)
				seg(o + 1, 0.3, o, 2.0)
				seg(o, 2.0, o - 1, 0.3)
			else
				seg(o, 0, o, 0.6)
				for a = 0, 7 do
					local a0, a1 = math.pi + a / 8 * math.pi, math.pi + (a + 1) / 8 * math.pi
					seg(o + math.cos(a0), 1.6 + math.sin(a0), o + math.cos(a1),
							1.6 + math.sin(a1))
				end
				seg(o - 1.3, 1.6, o + 1.3, 1.6)
			end
		end
	elseif role == R.switch then
		-- A switch: a small circle and a lever with a tick; two-way, a
		-- lever each way; intermediate, a bar across too; a gang each
		for g = 1, i.gangs do
			local o = i.gangs == 2 and (g == 1 and -1.4 or 1.4) or 0
			local kind = kinds[b.id .. ":" .. g] or "1-way"
			circle(o, 1.0, 0.3, 8)
			local function lever(sx)
				local ex, ez = o + sx * 0.9, 1.0 + sx * 1.5
				seg(o + sx * 0.18, 1.0 + sx * 0.25, ex, ez)
				seg(ex, ez, ex + sx * 0.45, ez - sx * 0.27)
			end
			lever(1)
			if kind:find("2%-way") or kind:find("intermediate") then
				lever(-1)
			end
			if kind:find("intermediate") then
				seg(o - 0.9, 1.6, o + 0.9, 0.4)
			end
		end
	elseif role == R.ceiling then
		-- A lamp: a circle with a cross in it
		circle(0, 0, 1.2)
		local c = 1.2 * 0.7071
		seg(-c, -c, c, c)
		seg(-c, c, c, -c)
	elseif role == R.board then
		-- A board: a box, its one half filled
		rect(-2, 0, 2, 1.6)
		seg(-2, 0, 2, 1.6)
		for k = 1, 3 do
			local t = k / 4
			seg(-2 + 4 * t, 0, 2, 1.6 * (1 - t))
		end
	elseif role == R.equipment then
		-- A fixed connection: a box with its outlet's stroke
		rect(-1.2, 0.3, 1.2, 2.1)
		seg(0, 0, 0, 0.3)
		seg(-0.6, 1.2, 0.6, 1.2)
	elseif role == R.device then
		rect(-0.8, 0.2, 0.8, 1.8)
	elseif role == R.thermostat then
		-- A thermostat: a square with a T (a tester's)
		rect(-1, 0.2, 1, 2.2)
		seg(-0.6, 1.8, 0.6, 1.8)
		seg(0, 1.8, 0, 0.6)
	elseif role == R.cabinet then
		-- An automation cabinet: a box with a K, a contactor's letter
		rect(-1.8, 0.2, 1.8, 2.2)
		seg(-0.4, 0.6, -0.4, 1.8)
		seg(-0.4, 1.2, 0.4, 1.8)
		seg(-0.4, 1.2, 0.4, 0.6)
	else
		-- A junction box: a small empty circle (the user: "instead of a
		-- circle with something inside")
		circle(0, i.wall ~= 0 and 0.8 or 0, 0.6, 12)
	end
end

-- A text in the plan at its scale: mm its em, turned yaw degrees from the
-- plan's x, aligned to its point as ha, va say; under parent, else the
-- labels' node
local function text3d(x, y, z, text, mm, col, yaw, ha, va, parent)
	local n = (parent or labels_node):CreateChild("label")
	n.position = magic.Vector3(W(x), y, W(z))
	-- As the plan's camera looks, turned about the vertical
	n.rotation = magic.Quaternion(90, yaw or 0, 0)
	local sc = W(mm) / EM
	n.scale = magic.Vector3(sc, sc, sc)
	local t = n:CreateComponent("Text3D")
	t:SetFont(label_font, FONT_PT)
	t.text = text
	t:SetAlignment(ha or magic.HA_CENTER, va or magic.VA_CENTER)
	t:SetColor(col)
	t.textEffect = magic.TE_STROKE
	t.effectColor = magic.Color(1, 1, 1, 0.9)
end
-- (the exported picture's room names, agent.lua)
E.text3d, E.TEXT3D_COLOR = text3d, TEXT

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
-- measured on a shot
local HX = {[magic.HA_LEFT] = 1, [magic.HA_CENTER] = 0, [magic.HA_RIGHT] = -1}
local VZ = {[magic.VA_BOTTOM] = 1, [magic.VA_CENTER] = 0, [magic.VA_TOP] = -1}
local function block(x, z, ux, uz, text, mm, ha, va)
	local n, l = 0, 0
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		n, l = math.max(n, #line:gsub("[\128-\191]", "")), l + 1
	end
	local hw, hh = n * 0.25 * mm, (l * 1.5 - 0.3) * mm / 2
	local a, b = HX[ha] * hw, VZ[va] * hh
	return {cx = x + ux * a - uz * b, cz = z + uz * a + ux * b, ux = ux, uz = uz,
		hw = hw, hh = hh}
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
	for _, r in ipairs({p, q}) do
		for k = 0, 1 do
			local ax, az = k == 0 and r.ux or -r.uz, k == 0 and r.uz or r.ux
			local function reach(t)
				return math.abs(t.ux * ax + t.uz * az) * t.hw +
						math.abs(-t.uz * ax + t.ux * az) * t.hh
			end
			if math.abs((q.cx - p.cx) * ax + (q.cz - p.cz) * az) >= reach(p) + reach(q) - 1e-6 then
				return false
			end
		end
	end
	return true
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

-- **The layer's lines made again on a zoom, not the layer**
-- ([FP_EL_2D_PERF]; the user: a zoom step ~1 FPS on a phone, a drag of a
-- box worse): build_lines keeps its lines as segments in plan mm, and
-- twins' runs as a "lane" entry (their lanes are pixels apart); this
-- makes them into the line list at 1 px, else quads as wide as line_px,
-- in the order they were drawn, from plan_paths' lanes at this zoom.
local lines_segs = {}
local function emit_lines(y)
	local _, _, drawn = plan_paths()
	local s = sym_unit()
	local out, tris = {}, {}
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
	local n = 0
	local function vert(x, z)
		tris[n + 1], tris[n + 2], tris[n + 3] = W(x), y, W(z)
		tris[n + 4], tris[n + 5], tris[n + 6] = 0, 1, 0
		tris[n + 7], tris[n + 8], tris[n + 9], tris[n + 10] = r, g, b, 1
		tris[n + 11], tris[n + 12] = 0, 0
		n = n + 12
	end
	local function add(ax, az, bx, bz, c)
		rgb(c)
		if thin then
			local m = #out
			out[m + 1], out[m + 2], out[m + 3] = W(ax), y, W(az)
			out[m + 4], out[m + 5], out[m + 6], out[m + 7] = r, g, b, 1
			out[m + 8], out[m + 9], out[m + 10] = W(bx), y, W(bz)
			out[m + 11], out[m + 12], out[m + 13], out[m + 14] = r, g, b, 1
			return
		end
		local l = geom.len(bx - ax, bz - az)
		if l == 0 then
			return
		end
		local ux, uz = (bx - ax) / l * hw, (bz - az) / l * hw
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
			local pts, col = drawn[sg[k + 1]], sg[k + 2]
			if sg[k + 3] then
				dashes(pts, col, s, add)
			else
				for j = 2, #pts do
					add(pts[j - 1][1], pts[j - 1][2], pts[j][1], pts[j][2], col)
				end
			end
		else
			add(sg[k], sg[k + 1], sg[k + 2], sg[k + 3], sg[k + 4])
		end
	end
	lines_n, thick_n = #out, #tris
	if lines_n > 0 then
		buildat.set_line_geometry(lines_node, out)
		lines_node:GetComponent("CustomGeometry"):SetMaterial(0, flat_material)
	end
	if thick_n > 0 then
		buildat.set_triangle_geometry(thick_node, tris)
		thick_node:GetComponent("CustomGeometry"):SetMaterial(0, flat_material)
	end
end

local function build_lines(y)
	local d = doc()
	local der = E.elec_derived()
	local st = settings()
	local s = sym_unit()
	local tm, lb = st.el_text, st.el_labels
	local grey = st.el_exist == 1
	local function on(bit)
		return el.bit(lb, bit)
	end
	-- The lines, in plan mm, for emit_lines
	local segs = {}
	local function add(ax, az, bx, bz, c)
		local n = #segs
		segs[n + 1], segs[n + 2], segs[n + 3], segs[n + 4], segs[n + 5] = ax, az, bx, bz, c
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
	-- simplified: every block against every other and every symbol, O(n²)
	-- for the ~100 things of a plan; the candidates a short fixed list; the
	-- leaders and the warnings' markers no obstacles, the runs' lines to
	-- the runs' labels only (wires), and so the walls (the ones near the
	-- run placed)
	local syms, blocks, wires, near = {}, {}, {}, {}
	local function off_walls(r)
		for _, q in ipairs(near) do
			if overlap(r, q) then
				return false
			end
		end
		return true
	end
	local function free(r, own, run)
		for _, q in ipairs(syms) do
			if q.id ~= own and overlap(r, q) then
				return false
			end
		end
		for _, q in ipairs(blocks) do
			if overlap(r, q) then
				return false
			end
		end
		for _, q in ipairs(wires) do
			if overlap(r, q.run == run and q or q.wide) then
				return false
			end
		end
		return not run or off_walls(r)
	end
	-- The first free of the candidates {x, z, ha, va, rects...}, else the
	-- first; its rectangles placed
	local function pick(cands, own)
		local c = cands[1]
		for k = 1, avoid and #cands or 1 do
			local ok = true
			for j = 5, #cands[k] do
				ok = ok and free(cands[k][j], own)
			end
			if ok then
				c = cands[k]
				break
			end
		end
		for j = 5, #c do
			c[j].own = own
			blocks[#blocks + 1] = c[j]
		end
		return c
	end
	-- The boxes: a box on no circuit the filter shows faint, unlabelled
	local shown = boxes_shown()
	local here_boxes = boxes_here()
	for _, b in ipairs(here_boxes) do
		local i = b.e.ints
		local ux, uz, vx, vz = b.ux, b.uz, b.vx, b.vz
		local col = not shown[b.id] and FAINT or grey and i.exist == 1 and EXIST or
				i.surface == 1 and SURFACE or DARK
		local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
		symbol(function(ax, az, bx, bz)
			x0, x1 = math.min(x0, ax, bx), math.max(x1, ax, bx)
			z0, z1 = math.min(z0, az, bz), math.max(z1, az, bz)
			add(b.x + (ux * ax + vx * az) * s, b.z + (uz * ax + vz * az) * s,
					b.x + (ux * bx + vx * bz) * s, b.z + (uz * bx + vz * bz) * s, col)
		end, b.e, der.gangs)
		b.x0, b.z0, b.x1, b.z1 = x0, z0, x1, z1
		local cu, cv = (x0 + x1) / 2 * s, (z0 + z1) / 2 * s
		syms[#syms + 1] = {id = b.id, cx = b.x + ux * cu + vx * cv,
			cz = b.z + uz * cu + vz * cv, ux = ux, uz = uz, hw = (x1 - x0) / 2 * s,
			hh = (z1 - z0) / 2 * s}
		-- A stack's leader, from the wall's point to its column
		if b.slot == 1 then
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
	-- Their labels: the name, the inserts, the height
	for _, b in ipairs(here_boxes) do
		local i = b.e.ints
		local lines = {}
		-- (a board's and an equipment box's given name always, as before;
		-- an unnamed box's what the panels call it, "switch box 42", so
		-- that it is found from the runs' and controls' lists: the user)
		if shown[b.id] and (on(32) or b.e.strs.name ~= "" and (i.role == R.board or
				i.role == R.equipment)) then
			lines[#lines + 1] = el.box_name(d.ents, b.id)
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
		-- First beside the symbol along the wall, up or right on the screen,
		-- off the runs that leave the box into the room; then the other
		-- side, into the room past the symbol, and each a step further. A
		-- ceiling box's up and right of it, off the runs that leave it
		-- straight; then its other corners and sides.
		if #lines > 0 then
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
			local c = pick(cands, b.id)
			text3d(c[1], y, c[2], text, tm, TEXT, 0, c[3], c[4])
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
	-- by " + " in circuit order ("1 + 2", "N L2 + N L3"; one length if
	-- they are the same), in the text's colour; each one's ticks in its
	-- colour.
	local _, away, drawn, _, _, twins = plan_paths()
	label_at, label_text, lines_twins = {}, {}, next(twins) ~= nil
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
		local pts = drawn[id]
		local aw = away[id]
		local c = d.ents[e.ints.circuit]
		local col = grey and r.exist and EXIST or circuit_color(c)
		count("run")
		if col == EXIST then
			count("exist_run")
		end
		if twins[id] then
			local n = #segs
			segs[n + 1], segs[n + 2], segs[n + 3], segs[n + 4], segs[n + 5] =
					"lane", id, col, e.ints.route >= 3, 0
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
		local tw = twins[id]
		if not tw or tw.ids[1] == id then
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
			-- A label as wide as the curve between its boxes' symbols at
			-- most (a character half its em), the text smaller to fit
			-- simplified: shrunk, to half the text at least
			local function fit(lines)
				local n = 0
				for _, l in ipairs(lines) do
					n = math.max(n, #l)
				end
				return math.max(0.5 * tm, math.min(tm, (long - 3 * s) / (0.5 * n)))
			end
			local num, over = {}, {}
			if on(2) then
				over[#over + 1] = table.concat(joined(function(m) return m.cable end), " + ")
				count("cable")
			end
			if on(4) then
				num[#num + 1] = table.concat(joined(function(_, mc)
					return tostring(mc and mc.ints.number or "?")
				end), " + ")
				count("circuit")
			end
			if on(8) then
				local t, same = joined(function(m) return string.format("%.1f m", m.len / 1000) end)
				num[#num + 1] = same and t[1] or table.concat(t, " + ")
				count("length")
			end
			-- [FP_EL_UNCHECKED] said whatever the labels shown
			for _, m in ipairs(group) do
				if d.ents[m].ints.unchecked == 1 then
					num[#num + 1] = "unchecked"
					break
				end
			end
			if #num > 0 then
				over[#over + 1] = table.concat(num, "  ")
			end
			if on(1) then
				count("conductors")
			end
			local cond = on(1) and table.concat(joined(function(m)
				return el.items_short(m.items, der)
			end), " + ")
			cond = cond ~= "" and cond
			local mx, mz, ux, uz
			local bl = {}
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
					for _, tt in ipairs({text, table.concat(t, "  ")}) do
						cands[#cands + 1] = {bx, bz, ha2, va2, block(bx, bz, lx, lz, tt, tm, ha2, va2),
							yaw = math.deg(math.atan2(-lz, lx)), text = tt}
					end
					-- (the first free, else the smallest)
					local c = cands[1]
					if avoid then
						c = cands[#cands]
						for _, k in ipairs(cands) do
							if free(k[5], nil, id) then
								c = k
								break
							end
						end
					end
					blocks[#blocks + 1], bl[1] = c[5], c[5]
					text3d(c[1], y, c[2], c.text, tm, col, c.yaw, c[3], c[4])
				end
			else
				local over_t, fo = #over > 0 and table.concat(over, "\n"), fit(over)
				local fc = cond and fit({cond})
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
										(not c.u or ok(c.u.r, nil, id)) then
									return c
								end
							end
						end
					end
				end
				-- (meeting something, then on the run's side of the walls:
				-- in its room)
				local cd = avoid and (place(free) or place(off_walls)) or
						arrange(0.5, 0.8 * s + 0.15 * tm, 1, -1)
				mx, mz, ux, uz = cd[1], cd[2], cd[3], cd[4]
				local lx, lz = label_u(ux, uz)
				-- Up on the text: the run's left as it reads
				local vx, vz = -lz, lx
				local yaw = math.deg(math.atan2(-lz, lx))
				for _, k in ipairs({{cd.o, over_t, fo}, {cd.u, cond, fc}}) do
					if k[1] then
						blocks[#blocks + 1], bl[#bl + 1] = k[1].r, k[1].r
						text3d(mx + vx * k[1].g, y, mz + vz * k[1].g, k[2], k[3], col, yaw,
								magic.HA_CENTER, k[1].va)
					end
				end
			end
			-- (the ticks: each run's, to eight, in its colour)
			local tick_cols = {}
			for _, m in ipairs(group) do
				local mc = grey and der.runs[m].exist and EXIST or
						circuit_color(d.ents[d.ents[m].ints.circuit])
				for _ = 1, math.min(der.runs[m].count or 0, 8) do
					tick_cols[#tick_cols + 1] = mc
				end
			end
			local n = #tick_cols
			for _, m in ipairs(group) do
				label_at[m] = {mx, mz, ux, uz, n}
			end
			label_text[id] = {over = over[1] and table.concat(over, "\n") or "",
				cond = cond or "", ticks = long > 0 and n or 0, blocks = bl}
			if long > 0 then
				for t = 1, n do
					local o = (t - (n + 1) / 2) * 0.5 * s
					local tx, tz = mx + ux * o, mz + uz * o
					add(tx - (uz + ux * 0.5) * s * 0.7, tz + (ux - uz * 0.5) * s * 0.7,
							tx + (uz + ux * 0.5) * s * 0.7, tz - (ux - uz * 0.5) * s * 0.7,
							tick_cols[t])
				end
			end
		end
	end
	placed_blocks, placed_syms = blocks, syms
	-- **The warnings' markers** (the View panel's Warnings): an orange
	-- triangle with a "!" for each box or run a warning is about, a box's
	-- beside its symbol on the side its labels are not, a run's on its
	-- curve past the ticks where its labels are; none for what the filter
	-- hides or makes faint, nor for a warning hidden by Not now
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
	-- **The legend**, right of the floor's walls and boxes, so that a
	-- printout explains itself: each symbol drawn, the boxes' colours, the
	-- runs' lines, the conductors' notation and groups, the circuits. Its
	-- right and bottom edges kept for an exported picture (agent.lua),
	-- its text's width estimated as block()'s
	E.elec_legend = nil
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
			local function line(text, col, draw)
				z = z - row
				if draw then
					draw(x0 + 2.5 * lu, z)
				end
				text3d(x0 + 6 * lu, y, z, text, tm, col or TEXT, 0, magic.HA_LEFT,
						magic.VA_CENTER)
				count("legend")
				local lg = E.elec_legend or {x = x0, z = z}
				lg.x = math.max(lg.x, x0 + 6 * lu + #text:gsub("[\128-\191]", "") * 0.5 * tm)
				lg.z = z - tm
				E.elec_legend = lg
			end
			line("Legend")
			-- The symbols the floor shows, a role's variants each once
			local seen, rows = {}, {}
			for _, b in ipairs(here_boxes) do
				local i = shown[b.id] and b.e.ints or {}
				local variants = i.role and {{i.role == R.outlet and i.outlet or 0, nil}} or {}
				if i.role == R.switch then
					variants = {}
					for g = 1, i.gangs do
						variants[g] = {0, der.gangs[b.id .. ":" .. g] or "1-way"}
					end
				end
				for _, v in ipairs(variants) do
					local key = i.role .. ":" .. v[1] .. ":" .. tostring(v[2])
					if not seen[key] then
						seen[key] = true
						rows[#rows + 1] = {key = key, role = i.role, outlet = v[1], kind = v[2]}
					end
				end
			end
			table.sort(rows, function(a, b) return a.key < b.key end)
			local NAMES = {[R.junction] = "junction box", [R.device] = "device box",
				[R.ceiling] = "lamp, at a ceiling box",
				[R.equipment] = "equipment connection", [R.board] = "board",
				[R.thermostat] = "thermostat", [R.cabinet] = "automation cabinet"}
			for _, rw in ipairs(rows) do
				local name = NAMES[rw.role] or rw.role == R.outlet and (rw.outlet == 1 and
						"data outlet (RJ45)" or "earthed outlet (Schuko)") or
						"switch, " .. rw.kind
				local ceiling = rw.role == R.ceiling
				line(name, nil, function(x, zz)
					local fake = {id = "legend", ints = {role = rw.role,
							outlet = rw.outlet, count = 1, gangs = 1, wall = ceiling and 0 or 1}}
					local oz = ceiling and 0 or -1.05
					symbol(function(ax, az, bx, bz)
						add(x + ax * lu, zz + (az + oz) * lu, x + bx * lu, zz + (bz + oz) * lu,
								DARK)
					end, fake, {["legend:1"] = rw.kind})
				end)
			end
			line("blue: a flush box", DARK)
			line("purple: a surface box", SURFACE)
			if der.any_exist and st.el_exist == 1 then
				line("grey: there already (a box, a whole run)", EXIST)
			end
			line("a run in a cavity", nil, function(x, zz)
				add(x - 2 * lu, zz, x + 2 * lu, zz, TEXT)
			end)
			line("a run on a surface", nil, function(x, zz)
				dashes({{x - 2 * lu, zz}, {x + 2 * lu, zz}}, TEXT, s, add)
			end)
			line("ticks across a run: its conductors")
			if on(1) then
				line("nT(A): n travellers of group A")
				line("S(A): group A's switched live")
				if der.any_partial then
					line("+PE: new on a run partly there already")
				end
				for _, t in ipairs(notation_more(der)) do
					line(t)
				end
				local said = {}
				for _, g in ipairs(der.groups) do
					local sw = {}
					for j, ch in ipairs(g.chain) do
						sw[j] = el.box_name(d.ents, tonumber(ch:match("^(%d+)")))
					end
					-- (a group over two circuits once)
					if circuit_shown(d.ents[g.circuit]) and not said[g.letter] then
						said[g.letter] = true
						line(g.letter .. ": " .. g.name .. " (" .. table.concat(sw, ", ") ..
								(g.mode == 1 and "" or "; " .. el.MODES[g.mode]) .. ")")
					end
				end
			end
			-- (the shown circuits only)
			for _, c in ipairs(circuits()) do
				if circuit_shown(c) then
					line(circuit_text(c), circuit_color(c))
				end
			end
		end
	end
	label_counts, lines_segs = counts, segs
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
-- Drawn only from in front of the face. No runs, no controls; hidden
-- with their layouts as the building's are. Built again on a change.
-- simplified: black on a material whose colour's luminance (Rec. 709 of
-- its sRGB) is over 0.5, else white; the tooltip the box whose face's
-- outline on the screen the pointer is in, a wall in front of it or not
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
				local segs, x0, z0, x1, z1 = {}, math.huge, math.huge, -math.huge,
						-math.huge
				symbol(function(ax, az, bx, bz)
					segs[#segs + 1] = {ax, az, bx, bz}
					x0, x1 = math.min(x0, ax, bx), math.max(x1, ax, bx)
					z0, z1 = math.min(z0, az, bz), math.max(z1, az, bz)
				end, b, der.gangs)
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
				boxes3d_at[#boxes3d_at + 1] = {id = b.id, layout = l.id, f = f, n = n,
						corners = corners, segs = segs, hw = (x1 - x0) / 2 * k,
						hh = (z1 - z0) / 2 * k, dark = lum <= 0.5,
						col = lum > 0.5 and magic.Color(0, 0, 0) or magic.Color(1, 1, 1)}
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
-- frame, mm; nil when the camera is not in front of its face
local function label_lines(a, r, u, eye)
	if dot({x = eye.x - a.f.x, y = eye.y - a.f.y, z = eye.z - a.f.z}, a.n) <= 0 then
		return nil
	end
	local off = math.abs(dot(r, a.n)) * a.hw + math.abs(dot(u, a.n)) * a.hh + 2
	local c = {x = a.f.x + a.n.x * off, y = a.f.y + a.n.y * off,
		z = a.f.z + a.n.z * off}
	local out = {}
	for _, sg in ipairs(a.segs) do
		for k = 1, 3, 2 do
			out[#out + 1] = {x = c.x + r.x * sg[k] + u.x * sg[k + 1],
				y = c.y + r.y * sg[k] + u.y * sg[k + 1],
				z = c.z + r.z * sg[k] + u.z * sg[k + 1]}
		end
	end
	return out
end

-- Each frame: the labels built again on a change, drawn with their
-- layouts, and the tooltip. The labels' lines (debug lines, drawn again
-- each frame) worked out again only when the camera or a layout's shown
-- changed, the box pointed at only when the pointer did too.
local label_key, label_lines_at, hover_key, hover_best
local function boxes3d()
	if not (S.electrical and S.view ~= "2d") then
		return
	end
	local key = gen .. ":" .. M.build_gen .. ":" .. tostring(S.layout)
	if key ~= boxes3d_key then
		boxes3d_key = key
		build3d()
	end
	local shown = E.place.shown
	local r, u, eye, fwd = camera_frame()
	local sh = {}
	for id, on in pairs(shown) do
		sh[#sh + 1] = id .. tostring(on)
	end
	table.sort(sh)
	local lk = table.concat({key, S.pos.x, S.pos.y, S.pos.z, S.yaw, S.pitch,
			table.concat(sh, " ")}, ":")
	if lk ~= label_key then
		label_key, label_lines_at = lk, {}
		for _, a in ipairs(boxes3d_at) do
			local l = shown[a.layout] ~= false and label_lines(a, r, u, eye)
			for k = 1, #(l or {}), 2 do
				label_lines_at[#label_lines_at + 1] = {magic.Vector3(W(l[k].x), W(l[k].y),
						W(l[k].z)), magic.Vector3(W(l[k + 1].x), W(l[k + 1].y), W(l[k + 1].z)), a.col}
			end
		end
	end
	for _, v in ipairs(label_lines_at) do
		E.debug:AddLine(v[1], v[2], v[3], true)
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
					z = a.f.z - eye.z}, fwd) > 0 then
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
		world_label(best.f.x, best.f.y, best.f.z, boxes3d_tip)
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
	local on = S.electrical and S.view == "2d"
	local aw, ao = dim_alphas()
	dim_node.enabled = on and aw > 0
	lines_node.enabled = on
	thick_node.enabled = on
	hl_node.enabled = false
	-- The whole subtree: .enabled is the node's own, and the labels are
	-- its children (they showed in 3D and with Electrical off: a tester)
	labels_node:SetDeepEnabled(on)
	dim_objects_node.enabled = on and ao > 0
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
	-- (the zoom only while the symbols are the screen's size; else only
	-- the lines again, emit_lines, while they are thicker than a pixel or
	-- there are twins: their width and lanes are the screen's)
	local key = gen .. ":" .. (st.el_sym > 0 and "" or mm_per_px()) .. ":" ..
			tostring(S.layout) .. ":" .. cut .. ":" .. st.el_sym .. ":" ..
			st.el_text .. ":" .. st.el_labels .. ":" .. st.el_warn .. ":" ..
			st.el_circuit .. ":" .. st.el_exist .. ":" .. tostring(avoid) .. ":" .. hidden_n
	if key ~= lines_key then
		lines_key, lines_zoom = key, nil
		build_lines(y)
	end
	local zoom = (line_px() == 1 and not lines_twins) and "" or mm_per_px()
	if zoom ~= lines_zoom then
		lines_zoom = zoom
		emit_lines(y)
	end
	lines_node.enabled = lines_n > 0
	thick_node.enabled = thick_n > 0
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
	local function wide(ax, az, bx, bz, col)
		local dx, dz = bx - ax, bz - az
		local l = geom.len(dx, dz)
		if lw <= 1 or l == 0 then
			return seg(ax, az, bx, bz, col)
		end
		local nx, nz = -dz / l * k, dx / l * k
		for t = 0, lw - 1 do
			local o = t - (lw - 1) / 2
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
	-- goes; none for one on another floor (a riser's other end)
	local ringed = {}
	local function ring(id)
		local x, z
		if dg and dg.box == id then
			x, z = el.box_xz(d.ents, {ints = dg.ints}, geom)
		elseif here[id] then
			x, z = here[id].x, here[id].z
		end
		if not x or ringed[id] then
			return
		end
		ringed[id] = true
		local s = 1.75 * sym_unit()
		for t = 0, 15 do
			local a0, a1 = t / 16 * 2 * math.pi, (t + 1) / 16 * 2 * math.pi
			wide(x + s * math.cos(a0), z + s * math.sin(a0), x + s * math.cos(a1),
					z + s * math.sin(a1), accent)
		end
	end
	local function run_line(pts)
		for j = 2, #pts do
			wide(pts[j - 1][1], pts[j - 1][2], pts[j][1], pts[j][2], accent)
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
	local hk = not S.drag and here_key .. ":" .. cut .. ":" .. table.concat(ks, " ")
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
				bowed(stack_ends(drag_pts(dg), here[e.ints.a], here[e.ints.b]), r.rev) or
				drawn[id])
		if pts then
			local h = 6 * k
			run_line(pts)
			ring(e.ints.a)
			ring(e.ints.b)
			for _, hd in ipairs(paths[id] == r.pts and not dg and
					handles(r, ends[id], revs[id]) or {}) do
				if hd.pt then
					for _, s in ipairs({{-h, -h, h, -h}, {h, -h, h, h}, {h, h, -h, h},
							{-h, h, -h, -h}}) do
						seg(hd.x + s[1], hd.z + s[2], hd.x + s[3], hd.z + s[4], accent)
					end
				else
					seg(hd.x - h, hd.z, hd.x + h, hd.z, accent)
					seg(hd.x, hd.z - h, hd.x, hd.z + h, accent)
				end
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
		buildat.set_line_geometry(hl_node, hl_out)
		hl_node:GetComponent("CustomGeometry"):SetMaterial(0, flat_material)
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
	if dr and S.tool == "erun" then
		local a = d.ents[dr.a]
		if a then
			local ax, az = el.box_xz(d.ents, a, geom)
			local pts = {{ax, az}}
			for _, p in ipairs(dr.pts) do
				pts[#pts + 1] = p
			end
			if x then
				pts[#pts + 1] = {x, z}
			end
			if dr.layout == S.layout then
				run_line(stack_ends(pts, here[dr.a]))
			end
		end
	end
	-- **The tooltip**: what the pointer is on, named
	if x and not E.over_ui() then
		local b = box_at(x, z)
		local r = not b and run_at(x, z)
		if b or r then
			world_label(x, 0, z - 24 * mm_per_px(), tip(b and b.id or r))
		end
		-- (a run pointed at: its boxes)
		if r then
			ring(d.ents[r].ints.a)
			ring(d.ents[r].ints.b)
		end
	end
end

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
-- selected
local function lights_command(cmd, arg)
	local d = doc()
	local function box(ref)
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
	elseif cmd == "twincase" then
		build_case(TWIN_BOXES, {}, TWIN_CIRCUITS, TWIN_RUNS, {}, "twincase")
	elseif cmd == "datacase" then
		build_case(DATA_BOXES, {}, DATA_CIRCUITS, DATA_RUNS, {}, "datacase")
	elseif cmd == "sidecase" then
		build_case(SIDE_BOXES, {}, SIDE_CIRCUITS, SIDE_RUNS, {}, "sidecase")
	elseif cmd == "sides" then
		-- Each run's labels: its label point and the curve's direction
		-- there, its blocks (middle, half sizes, text direction) and whether
		-- they meet another block or a symbol
		E.elec_overlay(function() end, function() end)
		local d, lines = doc(), {}
		for id, lt in pairs(label_text) do
			local e, l, t, clear = d.ents[id], label_at[id], {}, true
			for _, r in ipairs(lt.blocks) do
				t[#t + 1] = string.format("%.1f %.1f %.1f %.1f %.3f %.3f", r.cx, r.cz,
						r.hw, r.hh, r.ux, r.uz)
				for _, q in ipairs(placed_syms) do
					clear = clear and not overlap(r, q)
				end
				for _, q in ipairs(placed_blocks) do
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
				if (n[1] == a and n[2] == b or n[1] == b and n[2] == a) and label_at[id] then
					local r = run_at(label_at[id][1], label_at[id][2])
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
		for id, pts in pairs(drawn) do
			local tw, lt = twins[id], label_text[id] or {}
			local p = pts[math.max(1, math.floor(#pts / 4))]
			local col = circuit_color(d.ents[d.ents[id].ints.circuit])
			local t = {}
			for _, m in ipairs(tw and tw.ids or {}) do
				t[#t + 1] = name(m)
			end
			lines[#lines + 1] = string.format("%s | twins %s | ticks %s | over '%s' | " ..
					"cond '%s' | own %d '%s' '%s' | at %.1f %.1f | rgb %d %d %d", name(id),
					table.concat(t, ", "), tostring(lt.ticks), (lt.over or ""):gsub("\n", " / "),
					lt.cond or "", math.min(der.runs[id].count or 0, 8),
					el.items_short(der.runs[id].items, der), der.runs[id].cable, p[1], p[2],
					math.floor(col.r * 255 + 0.5), math.floor(col.g * 255 + 0.5),
					math.floor(col.b * 255 + 0.5))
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
		-- A run selected by its boxes' names, "pickrun SW3 Lamp"
		local a, b = arg:match("^(%S+) (%S+)$")
		for _, r in ipairs(doc().of_type("erun")) do
			if r.ints.a == by_name(a).id and r.ints.b == by_name(b).id then
				select("erun", r.id)
			end
		end
		log:info("fp elec pickrun " .. arg)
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
		for c = 0, labels_node:GetNumChildren() - 1 do
			plus = plus + (labels_node:GetChild(c):GetComponent("Text3D").text:find(" %+") and 1 or 0)
		end
		local n = label_counts
		lines[#lines + 1] = string.format("drawn %d: boxes %d grey %d, runs %d grey %d, labels with + %d",
				settings().el_exist, n.box or 0, n.exist_box or 0, n.run or 0, n.exist_run or 0, plus)
		for _, l in ipairs(lines) do
			log:info("fp elec exists " .. arg .. ": " .. l)
		end
	else
		return lights_command(cmd, arg)
	end
	return true
end

magic.SubscribeToEvent("command_seq:fp_elec", function(_, ev)
	local cmd, arg = ev:GetString("Param"):match("^(%S+) ?(.*)$")
	if cmd == "case" then
		build_case(CASE_BOXES, CASE_CONTROLS, CASE_CIRCUITS, CASE_RUNS)
	elseif cmd == "warncase" then
		build_case(WARN_BOXES, WARN_CONTROLS, WARN_CIRCUITS, WARN_RUNS, WARN_SETS)
	elseif cmd == "closecase" then
		build_case(CLOSE_BOXES, {}, CLOSE_CIRCUITS, CLOSE_RUNS, {}, "closecase")
	elseif cmd == "bigcase" then
		-- [FP_EL_2D_PERF] A plan's worth on the current floor's walls, for a
		-- frame time check: a board, then on each wall a junction box from
		-- the board, an outlet and a switch from it, every third outlet's
		-- run a twin on the next circuit; six circuits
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
			if k % 3 == 0 then
				run(k + 1, j, o)
			end
		end
		send(ops, done("bigcase " .. #walls .. " walls"))
	elseif ctl_command(cmd, arg) then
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
		avoid, lines_key = arg == "1", nil
		log:info("fp elec avoid " .. arg)
	elseif cmd == "segs" then
		-- A junction box's symbol's lines, on a wall and on the ceiling
		for _, w in ipairs({1, 0}) do
			local n = 0
			symbol(function() n = n + 1 end, {id = "j", ints = {role = R.junction,
					wall = w}}, {})
			log:info("fp elec segs: junction wall " .. w .. ": " .. n)
		end
	elseif cmd == "warnings" then
		-- The warnings, the markers drawn, the window's page and circuit, the
		-- plan's middle
		E.elec_overlay(function() end, function() end)
		for _, wn in ipairs(E.elec_derived().warnings) do
			log:info("fp elec warnings " .. arg .. ": " .. wn.kind .. ": " .. wn.text)
		end
		local c = S.elec.circuit and doc().ents[S.elec.circuit]
		log:info(string.format("fp elec warnings %s: %d, markers %d, page %s, circuit %s, at %d %d",
				arg, #E.elec_derived().warnings, label_counts.warning or 0,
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
	elseif cmd == "undo" then
		doc().undo()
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
	elseif cmd == "sel" then
		-- What is selected: its name and height
		local e = S.primary and doc().ents[S.primary]
		log:info("fp elec sel " .. arg .. ": " .. (e and e.type == "ebox" and
				el.box_name(doc().ents, e.id) .. " height " .. e.ints.height or
				e and e.type == "erun" and "run " .. el.box_name(doc().ents, e.ints.a) ..
				"-" .. el.box_name(doc().ents, e.ints.b) or "none"))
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
		for k, c in pairs(boxes3d_counts) do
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
		boxes3d_key = nil
		build3d()
		for _, a in ipairs(boxes3d_at) do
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
			kinds[#kinds + 1] = l .. " " .. (label_counts[l] or 0)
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
		-- The filter's runs and faint boxes; the label blocks that overlap
		-- one another and that overlap a symbol (not their own box's), in
		-- the plan and those with one in the view
		local hw = S.span / 2 * magic.graphics.width / magic.graphics.height
		local function seen(r)
			return math.abs(r.cx - S.cx) <= hw and math.abs(r.cz - S.cz) <= S.span / 2
		end
		local n = {0, 0, 0, 0}
		for i, a in ipairs(placed_blocks) do
			for j = i + 1, #placed_blocks do
				local q = placed_blocks[j]
				if overlap(a, q) then
					n[1], n[3] = n[1] + 1, n[3] + ((seen(a) or seen(q)) and 1 or 0)
				end
			end
			for _, q in ipairs(placed_syms) do
				if overlap(a, q) and not (a.own == q.id) then
					n[2], n[4] = n[2] + 1, n[4] + (seen(a) and 1 or 0)
				end
			end
		end
		-- and the plan's labels that say a box's role ("outlet box")
		local roles = 0
		for c = 0, labels_node:GetNumChildren() - 1 do
			local t = labels_node:GetChild(c):GetComponent("Text3D").text
			for _, r in pairs(el.ROLE_NAMES) do
				roles = roles + (r:find(" box") and t:find(r:lower(), 1, true) and 1 or 0)
			end
		end
		log:info(string.format("fp elec probe %s: filter %d, runs %d, faint %d, " ..
				"blocks %d, overlaps %d %d, in view %d %d, role texts %d", arg,
				st.el_circuit, label_counts.run or 0, label_counts.faint or 0,
				#placed_blocks, n[1], n[2], n[3], n[4], roles))
	elseif cmd == "curves" then
		-- Each run as this floor's plan draws it, by its boxes' names: its
		-- labels' point and direction, the drawn line's points
		E.elec_overlay(function() end, function() end)
		local d, lines = doc(), {}
		local _, _, drawn = plan_paths()
		for id, pts in pairs(drawn) do
			local e, l, t = d.ents[id], label_at[id] or {0, 0, 0, 0}, {}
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
			{"Click a wall to put the board", "board tool"},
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
		log:info(string.format("fp elec tool %s: %s, sel %s; panel %s; new box [%s] run [%s]",
				arg, tostring(S.tool), sel, table.concat(up, ", "), box(S.elec),
				run(S.elec.circuit, S.elec.route)))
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
				arg, line_px(), lines_n / 7, thick_n / 12))
		local t = {}
		for c = 0, labels_node:GetNumChildren() - 1 do
			t[#t + 1] = labels_node:GetChild(c):GetComponent("Text3D").text:gsub("\n", " / ")
		end
		table.sort(t)
		for _, l in ipairs(t) do
			log:info("fp elec texts " .. arg .. ": " .. l)
		end
	elseif cmd == "labels" then
		-- The plan's label nodes, and how many of them are enabled
		local n, on = labels_node:GetNumChildren(), 0
		for k = 0, n - 1 do
			on = on + (labels_node:GetChild(k).enabled and 1 or 0)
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
		log:info("fp elec boxes " .. arg .. ": tooltip " .. tostring(boxes3d_tip))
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
				", circuits " .. tostring(E.elec_win ~= nil))
	end
end)
end
-- vim: set noet ts=4 sw=4:
