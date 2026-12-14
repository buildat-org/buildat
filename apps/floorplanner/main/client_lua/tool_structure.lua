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
-- simplified: no physics yet (U-values, condensation, sound: the later
-- [FP_STRUCTURE] items read the layers stored here)
return function(E)
local S, M, geom, magic, panel, log = E.S, E.M, E.geom, E.magic, E.panel, E.log
local send, refresh_panels = E.send, E.refresh_panels

local WALLTYPE = 10
local CORES = {{"Timber framed", 0}, {"Steel framed", 1}, {"Brick", 2}, {"Logs", 3}}
local INSULS = {[0] = "none", "mineral wool", "cellulose", "EPS", "XPS",
	"closed cell spray foam", "open cell spray foam"}
-- A layer's kind (main.cpp's LAYER_INTS): its name and a new one's
-- thickness in micrometres (the user's defaults)
local LAYERS = {[0] = {"Extra framing", 50000}, {"Wood fibre board", 500},
	{"PE sheet", 200}, {"Plasterboard", 13000}, {"Wood paneling", 14000}}
local L_FRAMING, L_FIBRE, L_PE, L_BOARD, L_PANEL = 0, 1, 2, 3, 4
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

local function doc()
	return E.doc
end
local function mm(um)
	return string.format("%g", math.floor(um + 0.5) / 1000)
end
local function pct(f)
	return string.format("%.1f %%", f * 100):gsub("%.0 ", " ")
end
-- The plan's wall types, by name
local function types()
	local out = {}
	for _, e in ipairs(doc().of_type("definition")) do
		if e.ints.kind == WALLTYPE then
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
	return t.strs.name ~= "" and t.strs.name or "Wall type " .. t.id
end
-- A wall's type, nil undefined
function E.struct_of(e)
	local t = doc().ents[e.ints.structure or 0]
	return t and t.type == "definition" and t.ints.kind == WALLTYPE and t or nil
end
-- A type's layers as {side, kind, um, insul, cc, h, at (its first int's
-- index)}
local function layers(t)
	local l, out = t.lists.layers or {}, {}
	for i = 1, #l - 5, 6 do
		out[#out + 1] = {side = l[i], kind = l[i + 1], um = l[i + 2],
				insul = l[i + 3], cc = l[i + 4], h = l[i + 5], at = i}
	end
	return out
end
-- A new layer's ints: its kind's thickness, a framing's studs 48 at c/c 600
local function new_layer(side, kind)
	local f = kind == L_FRAMING
	return {side, kind, LAYERS[kind][2], 0, f and 600 or 0, f and 48 or 0}
end

-- **What the type's values make it** (user: "a label tells what special
-- details like such were deduced from the input values"): lines
function E.struct_label(t)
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
	if S.mode ~= "floor" and S.mode ~= "structure" or not E.struct_any() then
		return 0
	end
	local n = 0
	for _, wn in ipairs(E.elec_shown_warnings()) do
		n = n + (wn.kind == "wall_surface" and 1 or 0)
	end
	return n
end
-- A warning's wall shown: selected, its floor's plan
function E.struct_show(id)
	local e = doc().ents[id]
	local n = e and doc().ents[e.ints.a]
	if not n then
		return
	end
	if S.view == "2d" and n.ints.layout ~= S.layout then
		E.place.switch(n.ints.layout)
	end
	S.sel, S.sel_face, S.primary = {[id] = "wall"}, {}, id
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
	for _, wn in ipairs(wall_warnings(first)) do
		wrapped(props, "Warning: " .. wn.text, WARN_COL)
	end
	return true
end

-- A new type: a timber framed core, plasterboard on a vapour barrier
-- inside, paneling on a wind paper outside (the user's defaults); with
-- src, a copy of that type named "<its name> copy"
local function new_type(src)
	local ph = doc().placeholder()
	local ent = {id = ph, type = "definition", ints = {kind = WALLTYPE},
			strs = {name = "Wall type " .. (#types() + 1)}, lists = {layers = {}}}
	if src then
		for _, f in ipairs({"ints", "strs", "lists"}) do
			ent[f] = {}
			for k, v in pairs(src[f] or {}) do
				ent[f][k] = type(v) == "table" and {unpack(v)} or v
			end
		end
		ent.strs.name = type_name(src) .. " copy"
	else
		for _, k in ipairs({{0, L_PE}, {0, L_BOARD}, {1, L_FIBRE}, {1, L_PANEL}}) do
			for _, v in ipairs(new_layer(k[1], k[2])) do
				ent.lists.layers[#ent.lists.layers + 1] = v
			end
		end
	end
	send({{op = "create", ent = ent}}, function(err)
		if err == "" then
			S.stype, S.slayer = S.real[ph], nil
			local c = doc().ents[S.stype]
			log:info("fp structure: " .. (src and "duplicated " .. src.id ..
					" as " .. S.stype .. " (" .. type_name(c) .. ", " ..
					mm(geom.type_thickness(c) * 1000) .. " mm, " ..
					#c.lists.layers .. " of " .. #src.lists.layers .. " layer ints)"
					or "new type " .. S.stype))
			refresh_panels()
		end
	end)
end

-- The picked type's editor: its name, core and layers, its thickness and
-- what was deduced
local function editor(w, t)
	local i = t.ints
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
	local insul = {}
	for k = 0, #INSULS do
		insul[#insul + 1] = {INSULS[k], k}
	end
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
		kinds[#kinds + 1] = {LAYERS[k][1], k}
	end
	for side = 0, 1 do
		panel.label(w, SIDES[side] .. " side, from the core out:")
		local n = 0
		for _, l in ipairs(layers(t)) do
			if l.side == side then
				n = n + 1
				local text = n .. ". " .. LAYERS[l.kind][1] .. " " .. mm(l.um) .. " mm" ..
						(l.kind == L_FRAMING and ", c/c " .. l.cc .. (l.insul ~= 0 and ", " ..
						INSULS[l.insul] or "") or "")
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
					if l.kind == L_FRAMING then
						panel.dropdown(w, "Insulation", insul, l.insul, function(v)
							local c = {unpack(flat)}
							c[l.at + 3] = v
							set_layers(c)
						end)
						-- (their depth the layer's thickness)
						for _, f in ipairs({{"Studs c/c mm", 4, l.cc}, {"Stud H mm", 5, l.h}}) do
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
					local r = panel.row(w)
					panel.button(r, "Toward the core", function()
						set_layers(moved(l.at, -1))
					end)
					panel.button(r, "Outward", function()
						set_layers(moved(l.at, 1))
					end)
					panel.button(r, "Remove", function()
						set_layers(moved(l.at))
					end)
				end
			end
		end
		panel.button(w, "Add a layer " .. (side == 0 and "inside" or "outside"), function()
			local c = {unpack(flat)}
			for _, v in ipairs(new_layer(side, L_BOARD)) do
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
	local ids = selected_walls()
	if #ids > 0 then
		panel.button(w, "Set on the selected walls (" .. #ids .. ")", function()
			assign(ids, t.id)
		end)
	end
	panel.button(w, "Delete this wall type", function()
		send({{op = "delete", ent = {id = t.id}}})
	end)
end

-- **Structure's palette**: the walls' surface warnings, a click selecting
-- the wall (its panel says it whole); the wall types, one picked and
-- edited. On the desktop in a ScrollView as tall as the screen has room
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
	local warns = {}
	E.struct_warnings(warns)
	for _, wn in ipairs(warns) do
		panel.keep(function()
			local b = panel.clip(panel.button(w, wn.text, function()
				E.struct_show(wn.id)
			end), 380)
			b:GetChild(0):SetColor(WARN_COL)
			return b
		end)
	end
	local list = types()
	panel.label(w, "Wall types", magic.Color(1.0, 0.75, 0.3))
	local t = doc().ents[S.stype or 0]
	if not (t and t.type == "definition" and t.ints.kind == WALLTYPE) then
		t, S.slayer = list[1], nil
		S.stype = t and t.id
	end
	for _, e in ipairs(list) do
		panel.keep(function() return panel.button(w, type_name(e) .. "  " ..
				mm(geom.type_thickness(e) * 1000) .. " mm", function()
			S.stype, S.slayer = e.id, nil
			refresh_panels()
		end, e == t) end)
	end
	if #list == 0 then
		panel.label(w, "None yet")
	end
	local r = panel.row(w)
	panel.button(r, "New wall type", function() new_type() end)
	if t then
		panel.button(r, "Duplicate", function() new_type(t) end)
	end
	if t then
		editor(w, t)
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
-- <ids>"; "paint <wall> <left|right> <entry, _ for spaces>"; "set
-- <field> <value>", the picked type's int; "place", an instance of it
-- (refused, logged); "view 2d|3d [cx cz span]", nothing selected; "dump": each wall "fp_struct: wall <id>
-- structure <type> flip <0|1> thickness <drawn> floor <own>", the picked
-- type's "fp_struct: label <line>", the warnings "fp_struct: warn <text>"
-- and the count shown "fp_struct: count <n>", then "fp_struct: end"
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
		bad[2] = 9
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
			S.cx, S.cz, S.span, S.dirty = 2000, 1500, 6000, true
			log:info("fp_struct: fixture " .. err .. " walls " .. table.concat(walls, " "))
		end)
	elseif a[1] == "select" then
		S.sel, S.sel_face, S.primary = {}, {}, nil
		for k = 2, #a do
			S.sel[tonumber(a[k])], S.primary = "wall", tonumber(a[k])
		end
		refresh_panels()
	elseif a[1] == "paint" then
		send({{op = "set", ent = {id = tonumber(a[2]), ints = {
				["mat_" .. a[3]] = entry(a[4]:gsub("_", " "))}}}})
	elseif a[1] == "set" then
		send({{op = "set", ent = {id = S.stype, ints = {[a[2]] = tonumber(a[3])}}}})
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
	elseif a[1] == "dump" then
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
		log:info("fp_struct: end")
	end
end)
end
