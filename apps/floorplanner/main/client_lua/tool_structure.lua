-- Buildat: apps/floorplanner/main/client_lua/tool_structure.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_STRUCT_WALLS] The Structure mode**: wall types (main.cpp's
-- definition of kind 10: a core and layers each side of it) in its
-- palette (E.struct_palette), with their editor and the details deduced
-- from them (E.struct_label); a selected wall's structure, a type or
-- undefined, in the properties panel (E.struct_props). A wall with one is
-- the type's thickness (geom.wall_thickness), Floor's own kept for when
-- it is undefined again (E.struct_floor_thickness in Floor's panel). A
-- face whose material (Floor's, or the facade's) does not read as the
-- type's outermost layer on that side is warned of in the warnings list
-- (E.struct_warnings, kind wall_surface), either way.
-- **[FP_STRUCT_SLABS] Slab types** (definition kind 11: layers only, bottom
-- up, and what is beyond them) in the palette's second tab, a room's floor
-- and ceiling type in its panel (E.struct_room).
-- The physics is the later [FP_STRUCTURE] items' (condense.lua, quantities.lua,
-- energy.lua), reading the layers stored here and the material data in
-- LAYERS and FILLS
return function(E)
local S, M, geom, magic, panel, log = E.S, E.M, E.geom, E.magic, E.panel, E.log
local send, refresh_panels = E.send, E.refresh_panels

local WALLTYPE, SLABTYPE = 10, 11
local CORES = {{"Timber framed", 0}, {"Steel framed", 1}, {"Brick", 2}, {"Logs", 3}}
local INSULS = {[0] = "none", "mineral wool", "cellulose", "EPS", "XPS",
	"closed cell spray foam", "open cell spray foam", "sawdust"}
-- **Material data** ([FP_STRUCTURE_Q] C2), a fill's (FILLS, by INSULS'
-- numbers) and a layer kind's (LAYERS): lambda W/(m K); mu the vapour
-- resistance factor (the dry cup's), or a sheet's sd in m (its layer's own
-- overriding it); the mould sensitivity class of Ojanen et al. 2010 (VS
-- very sensitive, S sensitive, MR medium resistant, R resistant: its
-- examples pine sapwood VS; spruce, glued boards, paper surfaces S;
-- concrete, glass wool MR; and the user's mapping in C2); rho kg/m3 for
-- loose fill (Q2). Sources: [10456] EN ISO 10456:2007's tables (EN
-- 12524's); [4108] DIN 4108-4; [mf] manufacturers' typical declared
-- figures; [as] assumed, no table value found; [UARVO] and [LAINE] as
-- doc/plan/floorplanner_structure_data.md section 9 names them.
-- simplified: one mu, the dry cup's (timber's wet cup 20, concrete's 80)
local FILLS = {[0] = {}, -- an air gap: ISO 6946's cavity resistance, no lambda
	{lambda = 0.037, mu = 1, mould = "MR"}, -- glass/rock wool batts 0.033-0.037 [mf], mu [10456]
	{lambda = 0.041, mu = 2, mould = "S", rho = 40}, -- loose cellulose, open attic 0.039-0.041 [mf], 41 kg/m3 an EPD's mean; paper fibre (its borates not counted)
	{lambda = 0.036, mu = 60, mould = "R"}, -- EPS 100 [mf], mu [10456]
	{lambda = 0.034, mu = 150, mould = "R"}, -- XPS 0.033-0.036 [mf], mu [10456]
	{lambda = 0.025, mu = 60, mould = "R"}, -- closed cell PUR foam [mf], mu [10456] PU
	{lambda = 0.038, mu = 3, mould = "MR"}, -- open cell PUR foam [mf], mu [as]
	{lambda = 0.12, mu = 2, mould = "VS", rho = 120}, -- loose sawdust at 120 kg/m3 [UARVO] (packed 0.08 at 200), mu 2.1 [LAINE: Vinha]; class VS unconfirmed
}
-- A layer's kind (main.cpp's LAYER_INTS): its name, a new one's thickness
-- in micrometres (the user's defaults where given), a framed one's members'
-- c/c and width (frame), and its material data as FILLS' (a framed one's
-- its members', its fill's in FILLS); a sheet's (sd) sd is editable per
-- layer (wood fibre board's at 1 mm or under: wind paper)
local LAYERS = {[0] = {"Extra framing", 50000, frame = {600, 48},
		lambda = 0.13, mu = 50, mould = "VS"}, -- sawn softwood 500 kg/m3 [10456]
	{"Wood fibre board", 500, lambda = 0.05, mu = 5, sd = 0.2, mould = "S"}, -- porous board 0.049 [mf], mu [10456] 250 kg/m3; wind paper sd as [10456]'s breather membrane
	{"PE sheet", 200, lambda = 0.33, sd = 75, mould = "R"}, -- LDPE [10456]; sd between [10456]'s 0.15 mm 50 m and 0.25 mm 100 m (products declare 70-150)
	{"Plasterboard", 13000, lambda = 0.25, mu = 10, mould = "S"}, -- gypsum plasterboard 900 kg/m3 [10456]; paper faced
	{"Wood paneling", 14000, lambda = 0.13, mu = 50, mould = "S"}, -- softwood [10456]; planed
	-- ([FP_STRUCT_SLABS])
	{"Log beams", 200000, frame = {800, 150}, lambda = 0.13, mu = 50, mould = "VS"}, -- softwood [10456]; hewn
	{"Boards", 25000, lambda = 0.13, mu = 50, mould = "VS"}, -- sawn softwood [10456]
	{"Building paper", 300, lambda = 0.23, sd = 0.2, mould = "S"}, -- bitumen felt [UARVO]; sd in a bitumen paper's 0.09-0.47 m [LAINE: Vinha] (plain kraft's and the class unconfirmed: [as])
	{"Corrugated cardboard", 4000, lambda = 0.065, mu = 5, mould = "S"}, -- [as]: measured 0.05-0.07 in the literature (structure data 9: unconfirmed)
	{"Sawdust", 100000, lambda = 0.12, mu = 2, mould = "VS", rho = 120}, -- as FILLS' sawdust
	{"Cellulose", 200000, lambda = 0.041, mu = 2, mould = "S", rho = 40}, -- as FILLS' cellulose
	{"Gravel", 300000, lambda = 2.0, mu = 50, mould = "MR"}, -- sand and gravel [10456]
	{"XPS", 100000, lambda = 0.034, mu = 150, mould = "R"}, -- as FILLS' XPS
	{"Concrete", 80000, lambda = 2.0, mu = 130, mould = "MR"}, -- 2400 kg/m3 [10456]
	{"Screed", 50000, lambda = 1.4, mu = 15, mould = "MR"}, -- cement screed [4108]
	{"Tiles", 10000, lambda = 1.3, mu = 200, mould = "R"}, -- ceramic 2300 kg/m3 [10456]; mu [as], grouted (glaze alone near tight)
	{"Waterproofing sheet", 600, lambda = 0.2, sd = 37, mould = "R"}, -- a 0.6 mm wet room sheet's sd [mf: Kiilto KeraSafe]; lambda [as]
	-- ([FP_STRUCT_EXTRAS]) structure data 9: lambda at 650 kg/m3 [UARVO],
	-- mu Vinha's OSB/3 (12 mm sd 1.94 m, via Laine 2010), Ojanen 2010's S
	{"OSB", 11000, lambda = 0.13, mu = 162, mould = "S"},
}
local L_FRAMING, L_FIBRE, L_PE, L_BOARD, L_PANEL, L_BOARDS = 0, 1, 2, 3, 4, 6
-- [FP_STRUCT_SLABS] What is beyond a slab type (its `beyond`); a heating
-- layer's (its 6th int)
local BEYOND = {[0] = "ground", "crawl space", "cold attic", "roof directly",
	"heated room", "unheated room"}
local HEATING = {[0] = "none", "electric cable", "water pipe"}
local BRICKS = {[0] = "clay brick", "lightweight AAC block", "sand-lime brick",
	"concrete block"}
local SIDES = {[0] = "Inner (A)", "Outer (B)"}
-- The palette's material kinds (main.cpp's MaterialKind) a wall's face is
-- read as, and those each surface takes; other kinds (glass, metal, an
-- image...) are not warned of
local MAT_NAMES = {[0] = "drywall", "wood", "stone", "wallpaper", [7] = "tile",
	[9] = "plaster", [10] = "paneling"}
local SURFACES = {
	board = {"plasterboard", {[0] = true, [3] = true, [7] = true, [9] = true}},
	panel = {"wood paneling", {[1] = true, [10] = true}},
	brick = {"brick", {[0] = true, [2] = true, [7] = true, [9] = true}},
	logs = {"logs", {[1] = true, [10] = true}},
}
local WARN_COL = magic.Color(1, 0.6, 0.4)

S.stype = nil  -- the wall type picked in the palette
S.slayer = nil -- its layer being edited: its first int's index in lists.layers
-- [FP_STRUCT_SLABS] The palette's tab ("walls", "slabs", "conditions",
-- "quantities", [FP_ENERGY] "energy") and
-- the slab type picked in it
S.stab = "walls"
S.sslab = nil

local function doc()
	return E.doc
end
local function mm(um)
	return string.format("%g", math.floor(um + 0.5) / 1000)
end
local function pct(f)
	return string.format("%.1f %%", f * 100):gsub("%.0 ", " ")
end
-- The plan's wall types (or of kind), by name
local function types(kind)
	local out = {}
	for _, e in ipairs(doc().of_type("definition")) do
		if e.ints.kind == (kind or WALLTYPE) then
			out[#out + 1] = e
		end
	end
	table.sort(out, function(a, b)
		return a.strs.name ~= b.strs.name and a.strs.name < b.strs.name or
				a.strs.name == b.strs.name and a.id < b.id
	end)
	return out
end
local function type_name(t)
	return t.strs.name ~= "" and t.strs.name or (t.ints.kind == SLABTYPE and
			"Slab type " or "Wall type ") .. t.id
end
-- A wall's type, nil undefined
function E.struct_of(e)
	local t = doc().ents[e.ints.structure or 0]
	return t and t.type == "definition" and t.ints.kind == WALLTYPE and t or nil
end
-- A type's layers as {side, kind, um, insul, cc, h, at (its first int's
-- index)}; a framed one's fill insul, its members' c/c cc and width h; an
-- unframed one's sd (in mm, 0 the kind's) its cc, its heating its h
local function layers(t)
	local l, out = t.lists.layers or {}, {}
	for i = 1, #l - 5, 6 do
		out[#out + 1] = {side = l[i], kind = l[i + 1], um = l[i + 2],
				insul = l[i + 3], cc = l[i + 4], h = l[i + 5], at = i}
	end
	return out
end
-- A new layer's ints: its kind's thickness, a framed one's members
local function new_layer(side, kind)
	local f = LAYERS[kind].frame or {0, 0}
	return {side, kind, LAYERS[kind][2], 0, f[1], f[2]}
end
-- [FP_STRUCT_SLABS] A sheet's sd in m (its own or its kind's), nil not a
-- sheet
local function sheet_sd(l)
	local k = LAYERS[l.kind]
	if k.sd and (l.kind ~= L_FIBRE or l.um <= 1000) then
		return l.cc ~= 0 and l.cc / 1000 or k.sd
	end
end
-- A layer's name in a type: framing in a slab not "extra"
local function layer_name(t, kind)
	return t.ints.kind == SLABTYPE and kind == L_FRAMING and "Framing" or
			LAYERS[kind][1]
end
-- A room's floor or ceiling type (which "floor" or "ceiling"), nil undefined
local function slab_of(room, which)
	local t = doc().ents[room.ints[which .. "_type"] or 0]
	return t and t.type == "definition" and t.ints.kind == SLABTYPE and t or nil
end
-- ([FP_STRUCT_EXTRAS] quantities.lua and [FP_STRUCT_CONDENSE] condense.lua
-- read these)
E.struct_x = {LAYERS = LAYERS, FILLS = FILLS, INSULS = INSULS, BRICKS = BRICKS,
	layers = layers, types = types, type_name = type_name, slab_of = slab_of,
	layer_name = layer_name, BEYOND = BEYOND, sheet_sd = sheet_sd}

-- [FP_STRUCT_SLABS] A slab type's: what is beyond it, its framed layers'
-- members and fill, loose fill, sheets' sd, the heating layer
local function slab_label(t)
	local out = {"Beyond it: " .. BEYOND[t.ints.beyond]}
	for _, l in ipairs(layers(t)) do
		local name, sd = layer_name(t, l.kind), sheet_sd(l)
		if LAYERS[l.kind].frame then
			out[#out + 1] = name .. " " .. mm(l.um) .. " x " .. l.h .. " at c/c " .. l.cc ..
					" (timber " .. pct(math.min(1, l.h / l.cc)) .. "), " ..
					(l.insul == 0 and "empty" or INSULS[l.insul]) .. " between"
		elseif LAYERS[l.kind].rho then
			out[#out + 1] = name .. " " .. mm(l.um) .. " mm, loose fill without framing"
		elseif sd then
			out[#out + 1] = name .. " " .. mm(l.um) .. " mm: sd " .. sd .. " m" ..
					(sd >= 10 and ", a vapour barrier" or "")
		end
		if l.h ~= 0 and not LAYERS[l.kind].frame then
			out[#out + 1] = "Heating: " .. (l.h == 1 and "an " or "a ") .. HEATING[l.h] ..
					" in the " .. name:lower() .. ", " .. t.ints.heat_t .. " °C"
		end
	end
	return out
end

-- **What the type's values make it** (user: "a label tells what special
-- details like such were deduced from the input values"): lines
function E.struct_label(t)
	if t.ints.kind == SLABTYPE then
		return slab_label(t)
	end
	local d, out = t.ints, {}
	local function add(s)
		out[#out + 1] = s
	end
	if d.core <= 1 then
		local what = d.core == 0 and "timber" or "steel"
		local f = math.min(1, d.stud_h / d.cc)
		if d.stud_w < d.core_w then
			local gap = d.core_w - 2 * d.stud_w
			add("Double framing: two staggered rows of " .. d.stud_w .. " x " ..
					d.stud_h .. " " .. what .. " studs at c/c " .. d.cc .. ", " ..
					(gap >= 0 and "a " .. gap .. " mm gap between them" or
					"overlapping " .. -gap .. " mm") .. ": no stud through the core " ..
					"(fewer thermal bridges, better sound insulation)")
		else
			add("Single framing: " .. d.stud_w .. " x " .. d.stud_h .. " " .. what ..
					" studs at c/c " .. d.cc)
		end
		if d.core == 0 then
			add("Timber fraction " .. pct(f) .. (d.stud_w < d.core_w and " a row" or
					"") .. ", " .. INSULS[d.insul] .. " " .. pct(1 - f))
		else
			-- (a C stud's web is its sheet: its area is no measure of the
			-- heat it leads)
			add(mm(d.steel_t) .. " mm steel sheet studs, " .. INSULS[d.insul] ..
					" between them: steel leads heat some 1000 times as well as " ..
					"the insulation, a thermal bridge for all its small area " ..
					"(the U-value item weighs it)")
		end
	elseif d.core == 2 then
		local b = BRICKS[d.brick]
		if d.core_cavity > 0 then
			add("Cavity wall: two " .. mm((d.core_w - d.core_cavity) * 500) ..
					" mm leaves of " .. b .. ", a " .. d.core_cavity .. " mm cavity of " ..
					(d.insul == 0 and "air" or INSULS[d.insul]))
		else
			add("Solid " .. b .. ", " .. d.core_w .. " mm")
		end
	else
		add("Solid log wall, " .. d.core_w .. " mm")
	end
	for side = 0, 1 do
		local pe = false
		for _, l in ipairs(layers(t)) do
			if l.side == side then
				if l.kind == L_PE then
					add(side == 0 and "PE sheet inside: a vapour barrier" or
							"PE sheet outside: a vapour barrier on the cold side " ..
							"traps moisture (A/B: an interior wall's, no matter)")
					pe = true
				elseif l.kind == L_FRAMING then
					local studs = " (" .. mm(l.um) .. " x " .. l.h .. " studs at c/c " ..
							l.cc .. ", timber " .. pct(math.min(1, l.h / l.cc)) .. ")"
					add((side == 0 and pe and "Extra framing inside the vapour " ..
							"barrier: an installation cavity (wiring without holes in it)" or
							side == 1 and l.insul == 0 and "Extra framing outside with " ..
							"no insulation: a ventilation gap (battens)" or l.insul ~= 0 and
							"Extra framing of " .. INSULS[l.insul] .. ": " .. mm(l.um) ..
							" mm more insulation" or "Extra framing, empty") .. studs)
				elseif l.kind == L_FIBRE then
					add("Wood fibre board " .. mm(l.um) .. " mm: " .. (l.um <= 1000 and
							"cardboard (wind paper)" or side == 1 and (l.um < 25000 and
							"a wind barrier" or "a wind barrier and insulation board") or
							"an insulation board"))
				end
			end
		end
	end
	return out
end

-- The surface a type shows on a side (SURFACES' key), or nil: its
-- outermost layer there, or with none its core (a solid one's)
local function surface(t, side)
	local last
	for _, l in ipairs(layers(t)) do
		if l.side == side then
			last = l
		end
	end
	if last then
		return last.kind == L_BOARD and "board" or last.kind == L_PANEL and "panel" or nil
	end
	return t.ints.core == 2 and "brick" or t.ints.core == 3 and "logs" or nil
end
-- A face's material as drawn: its own, or (0) its building's facade
local function face_mat(e, side)
	local m = e.ints["mat_" .. side]
	if m == 0 then
		local d = doc()
		local n = d.ents[e.ints.a]
		local l = n and d.ents[n.ints.layout]
		local f = l and M.facade_of(l.strs.group)
		m = f and f.ints.mat_facade or 0
	end
	return doc().ents[m]
end
-- A wall's warnings: {kind, id, text} a face whose material does not read
-- as its type's surface there
local function wall_warnings(e)
	local t, out = E.struct_of(e), {}
	if not t then
		return out
	end
	for _, f in ipairs({{"left", 0}, {"right", 1}}) do
		local side = (f[2] + e.ints.structure_flip) % 2
		local s = SURFACES[surface(t, side) or ""]
		local p = face_mat(e, f[1])
		local k = p and p.type == "palette" and p.ints.kind
		if s and k and MAT_NAMES[k] and not s[2][k] then
			out[#out + 1] = {kind = "wall_surface", id = e.id, face = f[1],
					text = "Wall " .. e.id ..
					", " .. f[1] .. " face: " .. p.strs.name .. " (" .. MAT_NAMES[k] ..
					") on " .. type_name(t) .. "'s " .. s[1]}
		end
	end
	return out
end
-- Into the warnings list (tool_electrical.lua's E.elec_derived): every
-- wall's, by text
function E.struct_warnings(list)
	local add = {}
	for _, e in ipairs(doc().of_type("wall")) do
		for _, wn in ipairs(wall_warnings(e)) do
			add[#add + 1] = wn
		end
	end
	table.sort(add, function(a, b) return a.text < b.text end)
	for _, wn in ipairs(add) do
		list[#list + 1] = wn
	end
end
-- Whether any wall has a structure (over the last rebuild's document)
local any_gen, any = -1, false
function E.struct_any()
	if any_gen ~= M.build_gen then
		any_gen, any = M.build_gen, false
		for _, e in ipairs(doc().of_type("wall")) do
			any = any or e.ints.structure ~= 0
		end
	end
	return any
end
-- The warnings count's in Floor and Structure (notices.lua): theirs not
-- hidden (Not now)
function E.struct_shown()
	if S.mode ~= "floor" and S.mode ~= "structure" then
		return 0
	end
	-- ([FP_STRUCT_CONDENSE] the condensation warnings, Structure's palette's
	-- only)
	local n = E.condense_count()
	if not E.struct_any() then
		return n
	end
	for _, wn in ipairs(E.elec_shown_warnings()) do
		n = n + (wn.kind == "wall_surface" and 1 or 0)
	end
	return n
end
-- A warning's wall shown: selected, its floor's plan; [FP_STRUCT_CONDENSE]
-- a room's (its floor's or ceiling's) the same
function E.struct_show(id)
	local e = doc().ents[id]
	local room = e and e.type == "room"
	local n = e and doc().ents[room and e.lists.nodes[1] or e.ints.a]
	if not n then
		return
	end
	if S.view == "2d" and n.ints.layout ~= S.layout then
		E.place.switch(n.ints.layout)
	end
	S.sel, S.sel_face, S.primary = {[id] = room and "room" or "wall"}, {}, id
	refresh_panels()
end

-- Lines of a long text to about the panel's width
local function wrapped(parent, text, color)
	local line = ""
	for word in text:gmatch("%S+") do
		if line ~= "" and #line + #word > 46 then
			panel.label(parent, line, color)
			line = "  " .. word
		else
			line = line == "" and word or line .. " " .. word
		end
	end
	panel.label(parent, line, color)
end

-- Which face of a wall is which side of its type, and what the wall is
-- (M.wall_faces' outside faces): a line
local function sides_text(e)
	local f = M.wall_faces[e.id] or {}
	local inner = e.ints.structure_flip == 1 and "right" or "left"
	local outer = inner == "left" and "right" or "left"
	if f.out_left and f.out_right then
		return "Outside on both faces: inner (A) on the " .. inner
	elseif f.out_left or f.out_right then
		local bad = f["out_" .. inner]
		return "Exterior wall: inner side on the " .. inner .. " face" ..
				(bad and " (outdoors: flip it)" or ", outer on the " .. outer)
	end
	return "Interior wall: side A on the " .. inner .. " face, B on the " .. outer
end

-- A wall given a type: its inner side toward the inside (its face that
-- is not outside, M.wall_faces), as it was when it had one
local function assign(ids, v)
	local ops = {}
	for _, id in ipairs(ids) do
		local e = doc().ents[id]
		local ints = {structure = v}
		if v ~= 0 and e.ints.structure == 0 then
			local f = M.wall_faces[id] or {}
			ints.structure_flip = f.out_left and not f.out_right and 1 or 0
		end
		ops[#ops + 1] = {op = "set", ent = {id = id, ints = ints}}
	end
	log:info("fp structure: " .. #ids .. " walls to " .. v)
	send(ops)
end
local function selected_walls()
	local ids = {}
	for id, k in pairs(S.sel) do
		if k == "wall" and doc().ents[id] then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	return ids
end

-- **Floor's wall panel**: its thickness field, or its structure's
-- thickness when it has one; the wall's warnings
function E.struct_floor_thickness(props, e, int_field)
	local t = E.struct_of(e)
	if t then
		panel.label(props, "Thickness " .. mm(geom.type_thickness(t) * 1000) ..
				" mm: " .. type_name(t))
		panel.label(props, "(Structure mode's; undefined: " .. e.ints.thickness ..
				" mm)")
	else
		int_field(e.id, "Thickness mm", "thickness", e.ints.thickness)
	end
	for _, wn in ipairs(wall_warnings(e)) do
		wrapped(props, "Warning: " .. wn.text, WARN_COL)
	end
end

-- **Structure's properties panel**: the selected walls' structure; false
-- with no wall selected (Select's own panel then)
function E.struct_props(props, sel)
	local ids = selected_walls()
	if #ids == 0 then
		return false
	end
	local d = doc()
	local first = d.ents[ids[1]]
	panel.label(props, (#ids == 1 and "Wall " .. ids[1] or #ids .. " walls") ..
			": structure", magic.Color(1.0, 0.75, 0.3))
	local cur = first.ints.structure
	for _, id in ipairs(ids) do
		cur = d.ents[id].ints.structure == cur and cur or -1
	end
	local choices = {{"Undefined", 0}}
	for _, t in ipairs(types()) do
		choices[#choices + 1] = {type_name(t), t.id}
	end
	if cur == -1 then
		choices[#choices + 1] = {"(several)", -1}
	end
	panel.dropdown(props, "Structure", choices, cur, function(v)
		if v ~= -1 then
			assign(ids, v)
		end
	end, nil, nil, "fp_structure")
	if #ids > 1 then
		return true
	end
	local t = E.struct_of(first)
	if not t then
		panel.label(props, "Undefined: Floor's thickness, " .. first.ints.thickness ..
				" mm")
		return true
	end
	wrapped(props, sides_text(first))
	panel.button(props, "Flip sides", function()
		send({{op = "set", ent = {id = first.id, ints = {
				structure_flip = 1 - first.ints.structure_flip}}}})
	end)
	panel.label(props, "Thickness " .. mm(geom.type_thickness(t) * 1000) ..
			" mm (Floor's, undefined: " .. first.ints.thickness .. " mm)")
	for _, s in ipairs(E.struct_label(t)) do
		wrapped(props, s)
	end
	for _, s in ipairs(E.struct_sound(t, "panel")) do
		wrapped(props, s)
	end
	for _, wn in ipairs(wall_warnings(first)) do
		wrapped(props, "Warning: " .. wn.text, WARN_COL)
	end
	E.energy_type(props, t)
	E.condense_wall(props, first)
	E.qty_wall(props, first)
	-- [FP_FRAMING_VIEW] its studs' end and offsets (framing.lua)
	E.framing_props(props, first, t)
	return true
end

-- A new type: a timber framed core, plasterboard on a vapour barrier
-- inside, paneling on a wind paper outside (the user's defaults); with
-- src, a copy of that type named "<its name> copy". A slab type (kind):
-- no layers, what is beyond it `beyond`.
local function new_type(src, kind, beyond)
	local ph = doc().placeholder()
	kind = src and src.ints.kind or kind or WALLTYPE
	local ent = {id = ph, type = "definition", ints = {kind = kind, beyond = beyond},
			strs = {name = (kind == SLABTYPE and "Slab type " or "Wall type ") ..
			(#types(kind) + 1)}, lists = {layers = {}}}
	if src then
		for _, f in ipairs({"ints", "strs", "lists"}) do
			ent[f] = {}
			for k, v in pairs(src[f] or {}) do
				ent[f][k] = type(v) == "table" and {unpack(v)} or v
			end
		end
		ent.strs.name = type_name(src) .. " copy"
	elseif kind == WALLTYPE then
		for _, k in ipairs({{0, L_PE}, {0, L_BOARD}, {1, L_FIBRE}, {1, L_PANEL}}) do
			for _, v in ipairs(new_layer(k[1], k[2])) do
				ent.lists.layers[#ent.lists.layers + 1] = v
			end
		end
	end
	send({{op = "create", ent = ent}}, function(err)
		if err == "" then
			local id = S.real[ph]
			S[kind == SLABTYPE and "sslab" or "stype"], S.slayer = id, nil
			local c = doc().ents[id]
			log:info("fp structure: " .. (src and "duplicated " .. src.id ..
					" as " .. id .. " (" .. type_name(c) .. ", " ..
					mm(geom.type_thickness(c) * 1000) .. " mm, " ..
					#c.lists.layers .. " of " .. #src.lists.layers .. " layer ints)"
					or "new type " .. id .. " (" .. type_name(c) .. ")"))
			refresh_panels()
		end
	end)
end

-- The picked type's editor: its name, core and layers, its thickness and
-- what was deduced; a slab type's what is beyond it and its layers bottom
-- up, no core
local function editor(w, t)
	local i, slab = t.ints, t.ints.kind == SLABTYPE
	local function set(ints, strs, lists)
		send({{op = "set", ent = {id = t.id, ints = ints, strs = strs, lists = lists}}})
	end
	local function int(label, name)
		panel.field(w, label, i[name], function(s)
			local v = tonumber(s)
			if v and v == v and math.abs(v) < 1e6 then
				set({[name] = math.floor(v + 0.5)})
			end
		end)
	end
	panel.field(w, "Name", t.strs.name, function(s)
		set(nil, {name = s})
	end, 120, true)
	local insul = {}
	for k = 0, #INSULS do
		insul[#insul + 1] = {INSULS[k], k}
	end
	if slab then
		local beyond = {}
		for k = 0, #BEYOND do
			beyond[#beyond + 1] = {BEYOND[k], k}
		end
		panel.dropdown(w, "Beyond it", beyond, i.beyond, function(v)
			set({beyond = v})
		end, nil, nil, "fp_struct_beyond")
	else
		panel.dropdown(w, "Core", CORES, i.core, function(v)
			-- (studs no deeper than the core, as the server has them: a core
			-- whose stud W was hidden, logs', would be refused for it)
			set({core = v, stud_w = math.min(i.stud_w, i.core_w)})
		end, nil, nil, "fp_struct_core")
		panel.field(w, "Core width mm", i.core_w, function(s)
			local v = tonumber(s)
			if v and v == v and math.abs(v) < 1e6 then
				v = math.floor(v + 0.5)
				set({core_w = v, stud_w = math.min(i.stud_w, v)})
			end
		end)
		if i.core <= 1 then
			int("Studs c/c mm", "cc")
			int("Stud W mm (across)", "stud_w")
			int("Stud H mm", "stud_h")
			if i.core == 1 then
				panel.field(w, "Steel sheet mm", mm(i.steel_t), function(s)
					local v = tonumber(s)
					if v and v > 0 and v < 100 then
						set({steel_t = math.floor(v * 1000 + 0.5)})
					end
				end, nil, true)
			end
			panel.dropdown(w, "Insulation", insul, i.insul, function(v)
				set({insul = v})
			end)
		elseif i.core == 2 then
			local bricks = {}
			for k = 0, #BRICKS do
				bricks[#bricks + 1] = {BRICKS[k], k}
			end
			panel.dropdown(w, "Material", bricks, i.brick, function(v)
				set({brick = v})
			end)
			int("Cavity mm", "core_cavity")
			if i.core_cavity > 0 then
				panel.dropdown(w, "Cavity fill", insul, i.insul, function(v)
					set({insul = v})
				end)
			end
		end
	end
	local flat = t.lists.layers or {}
	local function set_layers(l)
		S.slayer = nil
		set(nil, nil, {layers = l})
	end
	-- The list with the layer at `at` moved by dir (-1 toward the core)
	-- among its side's, or removed (dir nil)
	local function moved(at, dir)
		local ls, out = layers(t), {}
		local k
		for n, l in ipairs(ls) do
			k = l.at == at and n or k
		end
		if dir then
			local j = k + dir
			while ls[j] and ls[j].side ~= ls[k].side do
				j = j + dir
			end
			if ls[j] then
				ls[k], ls[j] = ls[j], ls[k]
			end
		else
			table.remove(ls, k)
		end
		for _, l in ipairs(ls) do
			for _, v in ipairs({l.side, l.kind, l.um, l.insul, l.cc, l.h}) do
				out[#out + 1] = v
			end
		end
		return out
	end
	local kinds = {}
	for k = 0, #LAYERS do
		kinds[#kinds + 1] = {layer_name(t, k), k}
	end
	local heated = false
	for _, l in ipairs(layers(t)) do
		heated = heated or not LAYERS[l.kind].frame and l.h ~= 0
	end
	if heated then
		int("Heating layer's °C", "heat_t")
	end
	for side = 0, slab and 0 or 1 do
		panel.label(w, slab and "Layers, bottom up:" or SIDES[side] .. " side, from the core out:")
		local n = 0
		for _, l in ipairs(layers(t)) do
			if l.side == side then
				n = n + 1
				local frame = LAYERS[l.kind].frame
				local text = n .. ". " .. layer_name(t, l.kind) .. " " .. mm(l.um) .. " mm" ..
						(frame and ", c/c " .. l.cc .. (l.insul ~= 0 and ", " ..
						INSULS[l.insul] or "") or l.h ~= 0 and ", " .. HEATING[l.h] or "")
				local open = S.slayer == l.at
				panel.keep(function() return panel.mark(panel.button(w, text, function()
					S.slayer = not open and l.at or nil
					refresh_panels()
				end, open), open and "▲" or "▼") end)
				if open then
					-- (its fields indented on a lighter ground under it, so
					-- what opened is plain)
					local box = w:CreateChild("BorderImage")
					box.color = magic.Color(1, 1, 1, 0.1)
					box.blendMode = magic.BLEND_ALPHA
					box:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(14, 6, 6, 8))
					local w = box
					panel.dropdown(w, "Layer", kinds, l.kind, function(v)
						local c, nl = {unpack(flat)}, new_layer(l.side, v)
						for k = 2, 6 do
							c[l.at + k - 1] = nl[k]
						end
						set_layers(c)
					end, nil, nil, "fp_struct_layer")
					panel.field(w, "Thickness mm", mm(l.um), function(s)
						local v = tonumber(s)
						if v and v > 0 and v <= 1000 then
							local c = {unpack(flat)}
							c[l.at + 2] = math.floor(v * 1000 + 0.5)
							set_layers(c)
						end
					end, nil, true)
					local studs = l.kind == L_FRAMING and not slab
					if frame then
						panel.dropdown(w, studs and "Insulation" or "Between", insul, l.insul,
								function(v)
							local c = {unpack(flat)}
							c[l.at + 3] = v
							set_layers(c)
						end)
						-- (their depth the layer's thickness)
						for _, f in ipairs({{studs and "Studs c/c mm" or "c/c mm", 4, l.cc},
								{studs and "Stud H mm" or "Width mm", 5, l.h}}) do
							panel.field(w, f[1], f[3], function(s)
								local v = tonumber(s)
								if v and v == v and math.abs(v) < 1e6 then
									local c = {unpack(flat)}
									c[l.at + f[2]] = math.floor(v + 0.5)
									set_layers(c)
								end
							end)
						end
					end
					-- [FP_STRUCT_SLABS] a sheet's sd; a slab layer's heating, one
					-- layer's at most
					local sd = sheet_sd(l)
					if sd then
						panel.field(w, "sd m (typical " .. LAYERS[l.kind].sd .. ")", sd, function(s)
							local v = tonumber(s)
							if v and v > 0 and v <= 10000 then
								local c = {unpack(flat)}
								c[l.at + 4] = math.max(1, math.floor(v * 1000 + 0.5))
								set_layers(c)
							end
						end, nil, true)
					end
					if slab and not frame then
						local heat = {}
						for k = 0, #HEATING do
							heat[#heat + 1] = {HEATING[k], k}
						end
						panel.dropdown(w, "Heating", heat, l.h, function(v)
							local c = {unpack(flat)}
							for _, o in ipairs(layers(t)) do
								c[o.at + 5] = LAYERS[o.kind].frame and o.h or 0
							end
							c[l.at + 5] = v
							set_layers(c)
						end, nil, nil, "fp_struct_heating")
					end
					local r = panel.row(w)
					panel.button(r, slab and "Down" or "Toward the core", function()
						set_layers(moved(l.at, -1))
					end)
					panel.button(r, slab and "Up" or "Outward", function()
						set_layers(moved(l.at, 1))
					end)
					panel.button(r, "Remove", function()
						set_layers(moved(l.at))
					end)
				end
			end
		end
		panel.button(w, slab and "Add a layer on top" or "Add a layer " ..
				(side == 0 and "inside" or "outside"), function()
			local c = {unpack(flat)}
			for _, v in ipairs(new_layer(side, slab and L_BOARDS or L_BOARD)) do
				c[#c + 1] = v
			end
			set_layers(c)
		end)
	end
	panel.label(w, "Thickness " .. mm(geom.type_thickness(t) * 1000) .. " mm",
			magic.Color(1.0, 0.75, 0.3))
	for _, s in ipairs(E.struct_label(t)) do
		wrapped(w, s)
	end
	-- [FP_STRUCT_EXTRAS] its sound insulation (quantities.lua)
	for _, s in ipairs(slab and {} or E.struct_sound(t, "editor")) do
		wrapped(w, s)
	end
	-- [FP_ENERGY] its U (energy.lua); [FP_STRUCT_CONDENSE] its condensation
	-- (condense.lua)
	E.energy_type(w, t)
	E.condense_editor(w, t)
	local ids = slab and {} or selected_walls()
	if #ids > 0 then
		panel.button(w, "Set on the selected walls (" .. #ids .. ")", function()
			assign(ids, t.id)
		end)
	end
	panel.button(w, "Delete this " .. (slab and "slab" or "wall") .. " type", function()
		send({{op = "delete", ent = {id = t.id}}})
	end)
end

-- [FP_STRUCT_SLABS] **A room's floor and ceiling type** in its panel in
-- Structure: a slab type or undefined, each with its thickness and what is
-- beyond it
function E.struct_room(props, room)
	local choices = {{"Undefined", 0}}
	for _, t in ipairs(types(SLABTYPE)) do
		choices[#choices + 1] = {type_name(t), t.id}
	end
	for _, f in ipairs({{"Floor type", "floor"}, {"Ceiling type", "ceiling"}}) do
		panel.dropdown(props, f[1], choices, room.ints[f[2] .. "_type"], function(v)
			log:info("fp structure: room " .. room.id .. " " .. f[2] .. " to " .. v)
			send({{op = "set", ent = {id = room.id, ints = {[f[2] .. "_type"] = v}}}})
		end, nil, nil, "fp_" .. f[2] .. "_type")
		local t = slab_of(room, f[2])
		panel.label(props, t and "  " .. mm(geom.type_thickness(t) * 1000) ..
				" mm, beyond it " .. BEYOND[t.ints.beyond] or "  Undefined")
	end
	-- [FP_STRUCT_CONDENSE] its floor's and ceiling's condensation;
	-- [FP_HVAC_ENVELOPE] its conditions; [FP_ENERGY] its heat loss
	E.condense_room(props, room)
	E.cond_room(props, room)
	E.energy_room(props, room)
	-- [FP_FRAMING_VIEW] its ceiling's joists (framing.lua)
	E.framing_room(props, room)
end

-- **Structure's palette**: its tabs ([FP_STRUCT_SLABS]): Wall types, the
-- walls' surface warnings, a click selecting the wall (its panel says it
-- whole), the wall types, one picked and edited; Slab types, the same of
-- slab types; [FP_HVAC_ENVELOPE] Conditions, the plan's (conditions.lua);
-- [FP_STRUCT_EXTRAS] Quantities (quantities.lua).
-- On the desktop in a ScrollView as tall as the screen has room
-- for, as the materials' (editor.lua's build_palette; its scroll kept in
-- M.palette_scroll over the rebuilds, the wheel's by M.palette_view); in
-- the touch shell's pane straight, the pane scrolling
function E.struct_palette(win)
	local w, view = win, nil
	if not panel.outer[win] then
		view = win:CreateChild("ScrollView")
		view:SetName("structure view")
		view:SetStyleAuto()
		w = view:CreateChild("UIElement")
		w:SetLayout(magic.LM_VERTICAL, 4, magic.IntRect(0, 0, 0, 0))
	end
	-- [FP_STRUCT_SLABS] its tabs
	-- ([FP_ENERGY] in two rows: five in one widened the palette over the
	-- plan; the view's Colour by after the second's, energy.lua; in the
	-- touch shell's pane a row of its own, [FP_VIEW_PALETTE]: beside them
	-- a phone's pane laid them down, the tabs a screen tall)
	local function pick(k)
		S.stab, S.slayer = k, nil
		log:info("fp structure: tab " .. k)
		refresh_panels()
	end
	panel.tabs(w, {{"Wall types", "walls"}, {"Slab types", "slabs"},
			{"Conditions", "conditions"}}, S.stab, pick)
	local tabs = panel.tabs(w, {{"Quantities", "quantities"}, {"Energy", "energy"}},
			S.stab, pick)
	E.energy_view(view and tabs or panel.row(w))
	-- [FP_FRAMING_VIEW] the framing in 3D (framing.lua)
	E.framing_toggle(w)
	-- [FP_HVAC_ENVELOPE] the plan's conditions (conditions.lua)
	if S.stab == "conditions" then
		E.cond_palette(w)
	elseif S.stab == "quantities" then
		-- [FP_STRUCT_EXTRAS] (quantities.lua)
		E.qty_palette(w)
	elseif S.stab == "energy" then
		-- [FP_ENERGY] (energy.lua)
		E.energy_palette(w)
	else
		local slab = S.stab == "slabs"
		local kind, key = slab and SLABTYPE or WALLTYPE, slab and "sslab" or "stype"
		local warns = {}
		if not slab then
			E.struct_warnings(warns)
		end
		E.condense_warnings(warns)
		for _, wn in ipairs(warns) do
			panel.keep(function()
				local b = panel.clip(panel.button(w, wn.text, function()
					E.struct_show(wn.id)
				end), 380)
				b:GetChild(0):SetColor(WARN_COL)
				return b
			end)
		end
		local list = types(kind)
		local t = doc().ents[S[key] or 0]
		if not (t and t.type == "definition" and t.ints.kind == kind) then
			t, S.slayer = list[1], nil
			S[key] = t and t.id
		end
		for _, e in ipairs(list) do
			panel.keep(function() return panel.button(w, type_name(e) .. "  " ..
					mm(geom.type_thickness(e) * 1000) .. " mm" .. (slab and ", " ..
					BEYOND[e.ints.beyond] or ""), function()
				S[key], S.slayer = e.id, nil
				refresh_panels()
			end, e == t) end)
		end
		if #list == 0 then
			panel.label(w, "None yet")
		end
		local r = panel.row(w)
		if slab then
			-- (what is beyond it by its use, [FP_STRUCTURE_Q] S2)
			panel.button(r, "New floor type", function() new_type(nil, SLABTYPE, 1) end)
			panel.button(r, "New ceiling type", function() new_type(nil, SLABTYPE, 2) end)
		else
			panel.button(r, "New wall type", function() new_type() end)
		end
		if t then
			panel.button(r, "Duplicate", function() new_type(t) end)
		end
		if t then
			editor(w, t)
		end
	end
	if not view then
		return
	end
	if magic.ui_text_scale then
		magic.ui_text_scale(win, panel.share())
	end
	-- (the room under it less the window's border and a margin, as the
	-- materials'; simplified: as when made, a resized window's at the next)
	local cw, ch = w.width, w.height + 4
	local room = magic.ui.root.height - 8 - view.screenPosition.y - 6
	local h = math.min(ch, math.max(100, room))
	win:SetVar("FollowsRoot", "1")
	view:SetScrollBarsVisible(false, h < ch)
	view:SetFixedSize(cw + 4 + (h < ch and view.verticalScrollBar.width or 0), h)
	view.contentElement = w
	w:SetPosition(0, 0)
	view.viewPosition = magic.IntVector2(0, math.max(0, math.min(M.palette_scroll or 0,
			ch - h)))
	M.palette_view = view
	log:info("fp structure: palette " .. ch .. " tall, shown " .. h)
end

-- For a check: "event fp_struct fixture", a 4 x 3 m room of 120 mm walls
-- (white drywall), a door in the first, and the entries "Oak paneling" (paneling) and "Plain"
-- (drywall), logged "fp_struct: fixture <err> walls <ids>"; "select
-- <ids>" (w1 to w4: the fixture's); "paint <wall> <left|right> <entry, _ for spaces>"; "set
-- <field> <value>", the picked type's int; "place", an instance of it
-- (refused, logged); "view 2d|3d [cx cz span]", nothing selected; "dump": each wall "fp_struct: wall <id>
-- structure <type> flip <0|1> thickness <drawn> floor <own>", the picked
-- type's "fp_struct: label <line>", the warnings "fp_struct: warn <text>"
-- and the count shown "fp_struct: count <n>", then "fp_struct: end".
-- [FP_STRUCT_SLABS] "rooms", three rooms of no walls north of it, logged
-- "fp_struct: rooms <err> <ids>"; "selroom <id>"; "layers <kind:um:a:b:c>
-- ...", the picked slab type's layers (bottom up); "name <text, _ for
-- spaces>"; "set" the current tab's picked type's; "refuse_slab <room>
-- <wall type>"; the dump's "fp_struct: tab <tab> slab <picked>", each slab
-- type's "fp_struct: slab <id> beyond <n> thickness <mm> name <name>", its
-- "fp_struct: slab <id> label <line>" and "fp_struct: phys <id> <n>
-- <name> <data>", each room's "fp_struct: room <id> floor <type> ceiling
-- <type>", each wall type's "fp_struct: walltype <id> thickness <mm> name
-- <name> label <lines between |>"; "sdump" as "dump"
magic.SubscribeToEvent("command_seq:fp_struct", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local d = doc()
	local function entry(name)
		for _, p in ipairs(d.of_type("palette")) do
			if p.strs.name == name then
				return p.id
			end
		end
	end
	if a[1] == "refuse" then
		-- The server's refusals, each logged "fp_struct: refused <what>:
		-- <err>" (none: "accepted"); WALL its first wall, TYPE the picked
		-- type, DOOR the fixture's door's definition
		local t = d.ents[S.stype]
		local fl = {unpack(t.lists.layers)}
		local many, bad = {}, {unpack(fl)}
		for k = 1, 33 do
			for _, v in ipairs(new_layer(0, L_PE)) do
				many[#many + 1] = v
			end
		end
		bad[2] = 99
		local wall = tonumber(a[2])
		local door
		for _, e in ipairs(d.of_type("definition")) do
			door = e.ints.kind == 3 and e.id or door
		end
		local cases = {
			{"layer", {id = t.id, lists = {layers = bad}}},
			{"framing", {id = t.id, lists = {layers = {0, L_FRAMING, 50000, 0, 0, 48}}}},
			{"many", {id = t.id, lists = {layers = many}}},
			{"thick", {id = t.id, ints = {core_w = 1980}}},
			{"stud", {id = t.id, ints = {stud_w = t.ints.core_w + 1}}},
			{"cavity", {id = t.id, ints = {core = 2, core_cavity = t.ints.core_w}}},
			{"nontype", {id = wall, ints = {structure = door}}},
			{"kind", {id = t.id, ints = {kind = 0}, lists = {layers = {}}}},
		}
		for _, c in ipairs(cases) do
			send({{op = "set", ent = c[2]}}, function(err)
				log:info("fp_struct: refused " .. c[1] .. ": " .. (err == "" and
						"accepted" or err))
			end)
		end
	elseif a[1] == "copy" then
		-- The selection copied and pasted (Ctrl+C, Ctrl+V)
		M.clip_copy()
		M.clip_paste()
	elseif a[1] == "split" then
		-- A node put into wall a[2]'s middle (the Nodes tool's double click)
		local id = tonumber(a[2])
		local wd, w = E.wall_data[id], d.ents[id].ints
		log:info("fp_struct: split " .. tostring(M.insert_node((wd.ax + wd.bx) / 2,
				(wd.az + wd.bz) / 2, {edge = {wall = id, u = w.a, v = w.b},
				t = geom.len(wd.bx - wd.ax, wd.bz - wd.az) / 2})))
	elseif a[1] == "fixture" then
		local white, n, walls, ops = d.of_type("palette")[1].id, {}, {}, {}
		for _, c in ipairs({{"Oak paneling", 10, 0xb08050}, {"Plain", 0, 0xe0e0e0}}) do
			ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "palette",
					ints = {kind = c[2], base = c[3]}, strs = {name = c[1]}}}
		end
		for k, p in ipairs({{0, 0}, {4000, 0}, {4000, 3000}, {0, 3000}}) do
			n[k] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
					ints = {x = p[1], z = p[2]}}}
		end
		for k = 1, 4 do
			walls[k] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = walls[k], type = "wall",
					ints = {a = n[k], b = n[k % 4 + 1], thickness = 120,
					mat_left = white, mat_right = white}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "room",
				ints = {mat_floor = white, mat_ceiling = white}, strs = {name = "Built"},
				lists = {nodes = n}}}
		local door = d.placeholder()
		ops[#ops + 1] = {op = "create", ent = {id = door, type = "definition",
				ints = {kind = 3, w = 900, h = 2100, mat = white}}}
		ops[#ops + 1] = {op = "create", ent = {id = d.placeholder(), type = "instance",
				ints = {def = door, host = walls[1], along = 2000}}}
		send(ops, function(err)
			for k = 1, 4 do
				walls[k] = S.real[walls[k]]
			end
			S.fixture_walls = walls
			S.cx, S.cz, S.span, S.dirty = 2000, 1500, 6000, true
			log:info("fp_struct: fixture " .. err .. " walls " .. table.concat(walls, " "))
		end)
	elseif a[1] == "select" then
		S.sel, S.sel_face, S.primary = {}, {}, nil
		for k = 2, #a do
			local id = tonumber(a[k]) or S.fixture_walls[tonumber(a[k]:sub(2))]
			S.sel[id], S.primary = "wall", id
		end
		refresh_panels()
	elseif a[1] == "paint" then
		send({{op = "set", ent = {id = tonumber(a[2]), ints = {
				["mat_" .. a[3]] = entry(a[4]:gsub("_", " "))}}}})
	elseif a[1] == "set" then
		send({{op = "set", ent = {id = S.stab == "slabs" and S.sslab or S.stype,
				ints = {[a[2]] = tonumber(a[3])}}}})
	elseif a[1] == "name" then
		send({{op = "set", ent = {id = S.sslab, strs = {name = a[2]:gsub("_", " ")}}}})
	elseif a[1] == "layers" then
		local l = {}
		for k = 2, #a do
			l[#l + 1] = 0
			for v in a[k]:gmatch("%d+") do
				l[#l + 1] = tonumber(v)
			end
		end
		send({{op = "set", ent = {id = S.sslab, lists = {layers = l}}}}, function(err)
			log:info("fp_struct: layers " .. (err == "" and "set" or err))
		end)
	elseif a[1] == "selroom" then
		S.sel, S.sel_face, S.primary = {[tonumber(a[2])] = "room"}, {}, tonumber(a[2])
		refresh_panels()
	elseif a[1] == "rooms" then
		local ops, rooms = {}, {}
		for k, x in ipairs({{0, 4000}, {5000, 8000}, {9000, 11000}}) do
			local n = {}
			for j, p in ipairs({{x[1], 4000}, {x[2], 4000}, {x[2], 7000}, {x[1], 7000}}) do
				n[j] = d.placeholder()
				ops[#ops + 1] = {op = "create", ent = {id = n[j], type = "node",
						ints = {x = p[1], z = p[2]}}}
			end
			rooms[k] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = rooms[k], type = "room",
					strs = {name = ({"Main", "Extension", "Bathroom"})[k]}, lists = {nodes = n}}}
		end
		send(ops, function(err)
			for k = 1, 3 do
				rooms[k] = S.real[rooms[k]]
			end
			log:info("fp_struct: rooms " .. err .. " " .. table.concat(rooms, " "))
		end)
	elseif a[1] == "refuse_slab" then
		-- The server's refusals of slab types, each "fp_struct: refused
		-- <what>: <err>"; the picked slab type's, room a[2], wall type a[3]
		local t, room, wt = d.ents[S.sslab], tonumber(a[2]), tonumber(a[3])
		local cases = {
			{"slab_side", {id = t.id, lists = {layers = {1, 6, 25000, 0, 0, 0}}}},
			{"two_heated", {id = t.id, lists = {layers = {0, 14, 50000, 0, 0, 1,
					0, 13, 50000, 0, 0, 2}}}},
			{"sd_concrete", {id = t.id, lists = {layers = {0, 13, 50000, 0, 1000, 0}}}},
			{"wall_heated", {id = wt, lists = {layers = {0, 14, 50000, 0, 0, 1}}}},
			{"slab_thick", {id = t.id, lists = {layers = {0, 11, 1000000, 0, 0, 0,
					0, 11, 1000000, 0, 0, 0, 0, 6, 1000, 0, 0, 0}}}},
			{"room_walltype", {id = room, ints = {floor_type = wt}}},
			{"slab_kind", {id = d.ents[room].ints.floor_type, ints = {kind = 0},
					lists = {layers = {}}}},
		}
		for _, c in ipairs(cases) do
			send({{op = "set", ent = c[2]}}, function(err)
				log:info("fp_struct: refused " .. c[1] .. ": " .. (err == "" and
						"accepted" or err))
			end)
		end
		send({{op = "create", ent = {id = d.placeholder(), type = "instance",
				ints = {def = t.id}}}}, function(err)
			log:info("fp_struct: refused slab_placed: " .. (err == "" and "accepted" or err))
		end)
	elseif a[1] == "place" then
		send({{op = "create", ent = {id = d.placeholder(), type = "instance",
				ints = {def = S.stype}}}}, function(err)
			log:info("fp_struct: place: " .. err)
		end)
	elseif a[1] == "view" then
		S.sel, S.sel_face, S.primary = {}, {}, nil
		M.pick_view(a[2])
		if a[5] then
			S.cx, S.cz, S.span, S.dirty = tonumber(a[3]), tonumber(a[4]), tonumber(a[5]), true
		end
		refresh_panels()
	elseif a[1] == "dump" or a[1] == "sdump" then
		local walls, typed, differ = 0, 0, 0
		for _, e in ipairs(d.of_type("wall")) do
			local wd = E.wall_data[e.id]
			walls = walls + 1
			typed = typed + (e.ints.structure ~= 0 and 1 or 0)
			differ = differ + (wd and wd.thickness ~= e.ints.thickness and 1 or 0)
			if #a < 2 then
				log:info(string.format("fp_struct: wall %d structure %d flip %d thickness %s "
						.. "floor %d", e.id, e.ints.structure, e.ints.structure_flip,
						wd and mm(wd.thickness * 1000) or "-", e.ints.thickness))
			end
		end
		log:info(string.format("fp_struct: walls %d typed %d differ %d", walls, typed,
				differ))
		local sel = {}
		for id in pairs(S.sel) do
			sel[#sel + 1] = id
		end
		table.sort(sel)
		log:info("fp_struct: selected " .. table.concat(sel, " "))
		local t = d.ents[S.stype or 0]
		for _, s in ipairs(t and E.struct_label(t) or {}) do
			log:info("fp_struct: label " .. s)
		end
		for _, wn in ipairs(E.elec_derived().warnings) do
			if wn.kind == "wall_surface" then
				log:info("fp_struct: warn " .. wn.text)
			end
		end
		log:info("fp_struct: count " .. E.struct_shown())
		log:info("fp_struct: tab " .. S.stab .. " slab " .. tostring(S.sslab))
		for _, t in ipairs(types()) do
			log:info(string.format("fp_struct: walltype %d thickness %s name %s label %s",
					t.id, mm(geom.type_thickness(t) * 1000), type_name(t),
					table.concat(E.struct_label(t), " | ")))
		end
		for _, t in ipairs(types(SLABTYPE)) do
			log:info(string.format("fp_struct: slab %d beyond %d thickness %s name %s", t.id,
					t.ints.beyond, mm(geom.type_thickness(t) * 1000), type_name(t)))
			for _, s in ipairs(E.struct_label(t)) do
				log:info("fp_struct: slab " .. t.id .. " label " .. s)
			end
			for n, l in ipairs(layers(t)) do
				local k, f = LAYERS[l.kind], FILLS[l.insul]
				local sd = sheet_sd(l)
				log:info(string.format("fp_struct: phys %d %d %s lambda %g %s %s%s%s", t.id, n,
						layer_name(t, l.kind), k.lambda, sd and "sd " .. sd or "mu " .. k.mu,
						k.mould, k.rho and " rho " .. k.rho or "", k.frame and l.insul ~= 0 and
						string.format(" fill %s lambda %g mu %g %s", INSULS[l.insul], f.lambda,
						f.mu, f.mould) or ""))
			end
		end
		for _, r in ipairs(d.of_type("room")) do
			log:info(string.format("fp_struct: room %d floor %d ceiling %d", r.id,
					r.ints.floor_type, r.ints.ceiling_type))
		end
		log:info("fp_struct: end")
	end
end)
end
