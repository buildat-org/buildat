-- Buildat: apps/floorplanner/main/client_lua/tool_trim.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_TRIMS] Trims**: a definition of kind 12, a cross-section (its
-- lists.pts as a profile's, x out from the face it is on, y along the
-- face away from the edge it starts at: the floor for a skirting, the
-- ceiling for a moulding, the opening for a casing) swept along a room's
-- skirting and moulding (rebuild.lua) and round an opening (its casings,
-- build_hosted), mitred where today's boxes mitre and a casing's corners
-- at 45. Here: the outline and its sweep and the panels' trim choices.
return function(E)
local geom, magic, W = E.geom, E.magic, E.W
local panel, send, log = E.panel, E.send, E.log
local KIND = E.KIND

-- The ints that name a trim, for copying ([FP_TRIMS]): a room's, a wall
-- face's, an opening definition's
E.TRIM_REFS = {skirt_trim = true, mould_trim = true, skirt_trim_left = true,
	skirt_trim_right = true, mould_trim_left = true, mould_trim_right = true,
	trim_prof = true, trim_out_prof = true}

-- A trim's outline and its entity, or nil when id is none
function E.trim_pts(id)
	local e = E.doc.ents[id or 0]
	if not (e and e.type == "definition" and e.ints.kind == KIND.trim) then
		return nil
	end
	local pts = E.profile_points(id)
	return #pts >= 3 and pts or nil, e
end

-- Its depth (x) and width (y) out from 0, at least 1
function E.trim_extent(pts)
	local x, y = 1, 1
	for _, p in ipairs(pts) do
		x, y = math.max(x, p[1]), math.max(y, p[2])
	end
	return x, y
end

-- An opening definition's (ints) casing on its room face, or with out its
-- outer face ([FP_WINDOWS_FI]): its width out from the opening, its depth
-- out from the wall, and its trim's outline (nil: a box)
function E.casing_size(p, out)
	local pts = E.trim_pts(out and p.trim_out_prof or p.trim_prof)
	if pts then
		local x, y = E.trim_extent(pts)
		return y, x, pts
	end
	if out then
		return p.trim_out, p.trim_out_depth
	end
	return p.trim, p.trim_depth
end

-- Outlines' triangles by their points
local tris = {}

-- **The sweep**: pts (mm) at o (mm, in g's frame) along u, its x along n
-- and its y along v (unit vectors, {x, y, z}); a point x, y from st(x, y)
-- to en(x, y) mm along u, so a mitre is a start or end that goes with x
-- or y. Its edges along the face (x 0) and along the edge (y 0) are
-- against them and not drawn; both ends capped.
-- simplified: flat shaded, a rounded outline in facets (the triangles take
-- one normal; the upgrade a vertex normal each)
function E.trim_sweep(g, pts, o, u, n, v, st, en, col)
	local function P(x, y, t)
		return E.V3(W(o.x + n.x * x + v.x * y + u.x * t),
				W(o.y + n.y * x + v.y * y + u.y * t),
				W(o.z + n.z * x + v.z * y + u.z * t))
	end
	local a, b = {}, {}
	for k, p in ipairs(pts) do
		a[k], b[k] = P(p[1], p[2], st(p[1], p[2])), P(p[1], p[2], en(p[1], p[2]))
	end
	local out = geom.is_ccw(pts) and 1 or -1
	for i = 1, #pts do
		local j = i % #pts + 1
		local p, q = pts[i], pts[j]
		local dx, dy = q[1] - p[1], q[2] - p[2]
		local l = geom.len(dx, dy)
		if l > 0.01 and not (p[1] == 0 and q[1] == 0) and not (p[2] == 0 and q[2] == 0) then
			-- (outward of a counter-clockwise outline is to the right)
			local ox, oy = out * dy / l, -out * dx / l
			local nn = E.V3(n.x * ox + v.x * oy, n.y * ox + v.y * oy, n.z * ox + v.z * oy)
			E.tri(g, a[i], a[j], b[j], nn, col)
			E.tri(g, a[i], b[j], b[i], nn, col)
		end
	end
	local key = {}
	for k, p in ipairs(pts) do
		key[k] = p[1] .. "," .. p[2]
	end
	key = table.concat(key, " ")
	tris[key] = tris[key] or geom.triangulate(pts)
	local back, front = E.V3(-u.x, -u.y, -u.z), E.V3(u.x, u.y, u.z)
	for _, t in ipairs(tris[key]) do
		E.tri(g, a[t[1]], a[t[2]], a[t[3]], back, col)
		E.tri(g, b[t[1]], b[t[2]], b[t[3]], front, col)
	end
end

-- **A casing** round an opening w = 2 hw wide from y0 to y1 (its part's
-- frame: x along the wall, y up), on the face at z, out to nz (1 or -1):
-- its sides and head, and with bottom its sill's, mitred at 45; the sides
-- without one stand on y0. Its length the pieces' outer edges', mm.
function E.trim_casing(g, pts, hw, y0, y1, z, nz, bottom, col)
	local X, Y = E.V3(1, 0, 0), E.V3(0, 1, 0)
	local n = E.V3(0, 0, nz)
	local _, wy = E.trim_extent(pts)
	local function mitre(_, y) return -y end
	local function stand() return 0 end
	local function side_end(_, y) return y1 - y0 + y end
	local function across(_, y) return 2 * hw + y end
	local len = 2 * (y1 - y0 + wy + (bottom and wy or 0)) + 2 * (hw + wy) *
			(bottom and 2 or 1)
	for _, s in ipairs({-1, 1}) do
		E.trim_sweep(g, pts, E.V3(s * hw, y0, z), Y, n, E.V3(s, 0, 0),
				bottom and mitre or stand, side_end, col)
	end
	E.trim_sweep(g, pts, E.V3(-hw, y1, z), X, n, Y, mitre, across, col)
	if bottom then
		E.trim_sweep(g, pts, E.V3(-hw, y0, z), X, n, E.V3(0, -1, 0), mitre, across,
				col)
	end
	return len
end

-- **A trim's choice** in a panel: a dropdown of the plan's trims after
-- first ({text, 0}: a box, the room's, ...); on_set(id)
function E.trim_choice(props, label, cur, first, on_set)
	local choices = {first}
	for _, e in ipairs(E.doc.of_type("definition")) do
		if e.ints.kind == KIND.trim then
			choices[#choices + 1] = {e.strs.name ~= "" and e.strs.name or "Trim " .. e.id,
					e.id}
		end
	end
	panel.dropdown(props, label, choices, cur, on_set)
end

-- For a check: "event fp_trim pts <name> x y ...", that trim's outline
-- set; "lroom", an L-shaped room east of the others, x 5000-8000, z 0-3000
-- less its x < 6500, z > 1500 quarter (its outer corner at 6500, 1500),
-- 100 mm walls round it a->b counter-clockwise from 5000, 0, its skirting
-- and moulding in "Skirt red" when there is one, a 1200 x 1200 window at
-- sill 900 in its east wall's middle; "room <kind> <name|0>", every room's
-- skirting or moulding; "def <door|window> <in|out> <name|0>", every
-- door's or window's definition's trim (in its colour "Skirt blue" when
-- there is one); "dump": each face's skirting or moulding "fp_trim: face
-- <room> <kind> <wall> <side> trim <id> pieces <n> len <mm>", each trim
-- "fp_trim: trim <id> <name>", each casing "fp_trim: casing <inst> <trim>
-- len <mm>", then "fp_trim: end"
magic.SubscribeToEvent("command_seq:fp_trim", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local function trims()
		local list = {}
		for _, e in ipairs(E.doc.of_type("definition")) do
			if e.ints.kind == KIND.trim then
				list[#list + 1] = e
			end
		end
		return list
	end
	local function name_of(e)
		return e.strs.name ~= "" and e.strs.name or "Trim " .. e.id
	end
	local function by_name(s)
		for _, e in ipairs(trims()) do
			if name_of(e) == s:gsub("_", " ") then
				return e.id
			end
		end
		return 0
	end
	local function entry(name)
		for _, p in ipairs(E.doc.of_type("palette")) do
			if p.strs.name == name then
				return p.id
			end
		end
		return 0
	end
	if a[1] == "pts" then
		local l = {}
		for k = 3, #a do
			l[#l + 1] = tonumber(a[k])
		end
		send({{op = "set", ent = {id = by_name(a[2]), lists = {pts = l}}}}, function(err)
			log:info("fp_trim: pts " .. (err == "" and "set" or err))
		end)
	elseif a[1] == "lroom" then
		local white, n, ops = E.doc.of_type("palette")[1].id, {}, {}
		for k, p in ipairs({{5000, 0}, {8000, 0}, {8000, 3000}, {6500, 3000},
				{6500, 1500}, {5000, 1500}}) do
			n[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = n[k], type = "node",
					ints = {x = p[1], z = p[2]}}}
		end
		local w, def = {}, E.doc.placeholder()
		for k = 1, 6 do
			w[k] = E.doc.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = w[k], type = "wall",
					ints = {a = n[k], b = n[k % 6 + 1], thickness = 100, mat_left = white,
					mat_right = white}}}
		end
		ops[#ops + 1] = {op = "create", ent = {id = def, type = "definition",
				ints = {kind = KIND.window, w = 1200, h = 1200, mat = white, leaf = 1}}}
		ops[#ops + 1] = {op = "create", ent = {id = E.doc.placeholder(),
				type = "instance", ints = {def = def, host = w[2], along = 1500, sill = 900}}}
		ops[#ops + 1] = {op = "create", ent = {id = E.doc.placeholder(), type = "room",
				ints = {mat_floor = white, mat_ceiling = white, mat_skirt = entry("Skirt red"),
				mat_mould = entry("Skirt red")}, strs = {name = "L"},
				lists = {nodes = n}}}
		send(ops, function(err) log:info("fp_trim: lroom " .. err) end)
	elseif a[1] == "room" then
		local ops = {}
		for _, r in ipairs(E.doc.of_type("room")) do
			ops[#ops + 1] = {op = "set", ent = {id = r.id, ints = {[a[2] .. "_trim"] =
					by_name(a[3])}}}
		end
		send(ops, function(err) log:info("fp_trim: room " .. (err == "" and "set" or err)) end)
	elseif a[1] == "def" then
		local ops = {}
		for _, e in ipairs(E.doc.of_type("definition")) do
			if e.ints.kind == KIND[a[2]] then
				ops[#ops + 1] = {op = "set", ent = {id = e.id, ints = {
						[a[3] == "out" and "trim_out_prof" or "trim_prof"] = by_name(a[4]),
						[a[3] == "out" and "mat_trim_back" or "mat_trim"] = entry("Skirt blue")}}}
			end
		end
		send(ops, function(err) log:info("fp_trim: def " .. (err == "" and "set" or err)) end)
	elseif a[1] == "dump" then
		for rid, faces in pairs(E.skirting or {}) do
			for _, f in ipairs(faces) do
				log:info(string.format("fp_trim: face %d %s %d %s trim %d pieces %d len %d",
						rid, f.kind, f.wall, f.side, f.trim, f.pieces, math.floor(f.len + 0.5)))
			end
		end
		for _, e in ipairs(trims()) do
			log:info("fp_trim: trim " .. e.id .. " " .. name_of(e))
		end
		for _, c in ipairs(E.casings or {}) do
			log:info(string.format("fp_trim: casing %d %d len %d", c.inst, c.trim,
					math.floor(c.len + 0.5)))
		end
		log:info("fp_trim: end")
	end
end)
end
-- vim: set noet ts=4 sw=4:
