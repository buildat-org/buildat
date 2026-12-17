-- Buildat: apps/floorplanner/main/client_lua/framing.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_FRAMING_VIEW] **The walls' framing** (the user: "I'd like to have
-- the wall framing available to see when adjusting positions of boxes"),
-- laid out from each wall's type (main.cpp's definition kind 10): a
-- framed core's (timber or steel) studs, two rows when they are thinner
-- than the core (double framing, each at a face of the core), and each
-- extra framing layer's (kind 0) studs in their place across the wall;
-- from the wall's chosen end (its frame_end, frame_off; the second row's
-- frame_off2), an end stud at each of the core's ends as the wall's
-- outline has them at its joins, or where its end insets put them
-- (frame_inset_a, frame_inset_b; [FP_FRAMING_ENDS]), a double framing's
-- the core's whole width, a stud either side of each opening, a header
-- over it and a sill under a window, none in it. A room's ceiling
-- type's framing layer's joists (its joist_dir, joist_off). Brick and log
-- cores have none, nor a wall with no type.
-- E.framing(layout) the layout, made again after a change to the plan;
-- the flush boxes on a stud or a joist, or deeper than the cavity behind
-- their face, warned of (E.framing_warnings, into the warnings list);
-- drawn in Structure's plan view and in Electrical's with its View
-- panel's Framing on (E.framing_2d, the flush boxes' install outlines
-- too); the panels' fields (E.framing_props, E.framing_room,
-- E.framing_box); in 3D and walking by Electrical's Show or Structure's
-- toggle (E.framing3d, E.framing_toggle). "event fp_framing ..." for a
-- check.
return function(E)
local S, M, magic, geom, scene, log, W = E.S, E.M, E.magic, E.geom, E.scene, E.log, E.W
local el, panel = E.electrical, E.panel

-- simplified: a header 150 mm high over every opening, a sill one stud
-- thick under a window; no cripple studs over a header nor under a sill
local HEADER = 150
-- A flush box's install size when it says none: w, h, d mm
local INSTALL = {70, 70, 47}
local OPENING = {[2] = true, [3] = true, [4] = true}
-- The framed layer kinds: extra framing, log beams (main.cpp's LAYER_INTS)
local FRAMED = {[0] = true, [5] = true}
local WOOD, WOOD_EDGE = {0.90, 0.81, 0.61}, {0.45, 0.30, 0.15}
local JOIST, OUTLINE = {0.70, 0.55, 0.38}, {0.35, 0.55, 0.85}

-- A flush box's install size, w, h, d mm ([FP_ELEC_RUNS_3D_ROUTE] a board's
-- or a cabinet's its own size, electrical.lua's box_size)
function E.install_size(b)
	local i = b.ints
	if i.role == el.ROLE.board or i.role == el.ROLE.cabinet then
		return el.box_size(b)
	end
	local function f(v, def)
		return (v or 0) > 0 and v or def
	end
	return f(i.install_w, INSTALL[1]), f(i.install_h, INSTALL[2]), f(i.install_d, INSTALL[3])
end

-- The plan's changes counted (a layout made again after one); not the
-- settings' alone but for their ceiling (a View panel's switch); and the
-- sets put into the replica at once (a drag's, the movement keys', which
-- tell no listener: doc.applied). Its listener first, so that the others
-- (the panels, the warnings) read the new layout.
local hooked, gen, ceiling, applied = nil, 0, nil, nil
local function doc()
	local d = E.doc
	if applied ~= d.applied then
		applied, gen = d.applied, gen + 1
	end
	if hooked ~= d then
		hooked = d
		table.insert(d.listeners, 1, function(changed, deleted)
			local st = d.settings()
			local only = #deleted == 0 and st and st.ints.ceiling == ceiling
			for _, id in ipairs(changed) do
				only = only and id == st.id
			end
			ceiling = st and st.ints.ceiling
			gen = gen + (only and 0 or 1)
		end)
		gen = gen + 1
	end
	return d
end

-- Where polygon pts (plan x, z) crosses the line {along, across = c} of
-- frame f: its least and greatest along, nil when it does not
local function span_at(pts, f, c)
	local lo, hi
	for k = 1, #pts do
		local p, q = pts[k], pts[k % #pts + 1]
		local pc = (p[1] - f.ax) * f.nx + (p[2] - f.az) * f.nz
		local qc = (q[1] - f.ax) * f.nx + (q[2] - f.az) * f.nz
		if (pc <= c) ~= (qc <= c) then
			local t = (c - pc) / (qc - pc)
			local x, z = p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t
			local a = (x - f.ax) * f.ux + (z - f.az) * f.uz
			lo, hi = math.min(lo or a, a), math.max(hi or a, a)
		end
	end
	return lo, hi
end

-- Whether [a, b] and [c, d] overlap by more than half a millimetre
local function over(a, b, c, d)
	return a < d - 0.5 and b > c + 0.5
end

-- **A wall's framing**: its rows across it ({c0, c1} across, left of a->b
-- positive; sw a stud's width along, cc), its members {k (stud, batten,
-- plate, header, sill), a0, a1 along, c0, c1 across, y0, y1}, and each
-- face's cavity depth behind it (depth[0] its left face's, [1] its
-- right's; nil none); hosted: the walls' openings {from, to along, sill,
-- top, a window}
local function wall_layout(e, t, f, outline, hosted, y0, y1)
	local i, ls = t.ints, E.struct_x.layers(t)
	local th = {[0] = 0, 0}
	for _, l in ipairs(ls) do
		th[l.side] = th[l.side] + l.um / 1000
	end
	-- Side A's face and the way to side B, across; the core's A and B faces
	local s = e.ints.structure_flip == 1 and 1 or -1
	local k0 = (s < 0 and f.lo or -f.ro) + s * th[0]
	local k1 = k0 + s * i.core_w
	local rows = {}
	local function row(p, q, sw, cc, plates, second)
		rows[#rows + 1] = {c0 = math.min(p, q), c1 = math.max(p, q), sw = sw, cc = cc,
			plates = plates, second = second}
	end
	if i.core <= 1 then
		if i.stud_w < i.core_w then
			row(k0, k0 + s * i.stud_w, i.stud_h, i.cc, true)
			row(k1 - s * i.stud_w, k1, i.stud_h, i.cc, true, true)
		else
			row(k0, k1, i.stud_h, i.cc, true)
		end
	end
	-- Each side's layers from the core out; the cavity behind a face: to
	-- the far side of the first framed layer (or a framed core) in from it
	-- simplified: what is between (boards, sheets) cut through, the fill
	-- counted as cavity, a PE sheet behind the box not warned of
	local acc, cav = {[0] = 0, 0}, {}
	for _, l in ipairs(ls) do
		local dir = l.side == 0 and -s or s
		local p = (l.side == 0 and k0 or k1) + dir * acc[l.side]
		acc[l.side] = acc[l.side] + l.um / 1000
		if FRAMED[l.kind] then
			row(p, p + dir * l.um / 1000, l.h, l.cc)
			-- (the outermost framed layer the first in from the face)
			cav[l.side] = th[l.side] - acc[l.side] + l.um / 1000
		end
	end
	for side = 0, 1 do
		if not cav[side] and i.core <= 1 then
			cav[side] = th[side] + i.core_w
		end
	end
	-- (by face: left is side A unless flipped)
	local flip = e.ints.structure_flip
	local out = {rows = rows, members = {}, lo = f.lo, ro = f.ro,
		depth = {[0] = cav[flip], cav[1 - flip]}}
	if #rows == 0 then
		return out
	end
	local opens = hosted[e.id] or {}
	local ms, grid = out.members, nil
	-- [FP_FRAMING_ENDS] The core's rows from where both its faces are in
	-- the outline (a mitred join's inner end: out.auto, each end's distance
	-- in from its node), or from the wall's end insets, the framing's ends
	-- that far in from the nodes (negative: out past them; 0 automatic);
	-- none when they leave no room for its two end studs (out.no_room).
	-- Double framing's end studs the core's whole width, both rows ending
	-- on them
	local kc0, kc1 = math.min(k0, k1), math.max(k0, k1)
	local double = i.core <= 1 and i.stud_w < i.core_w
	local function span(c0, c1)
		local p0, p1 = span_at(outline, f, c0 + 0.5)
		local q0, q1 = span_at(outline, f, c1 - 0.5)
		if p0 and q0 then
			return math.max(p0, q0), math.min(p1, q1)
		end
	end
	local ce0, ce1 = span(kc0, kc1)
	local ia, ib = e.ints.frame_inset_a, e.ints.frame_inset_b
	if ce0 then
		out.auto = {ce0, f.len - ce1}
		ce0, ce1 = ia ~= 0 and ia or ce0, ib ~= 0 and f.len - ib or ce1
		if ce1 - ce0 < 2 * i.stud_h - 0.5 then
			ce0, out.no_room = nil, true
		end
	end
	for ri, r in ipairs(rows) do
		local a0, a1 = span(r.c0, r.c1)
		if r.plates then
			a0, a1 = ce0, ce1
		end
		if a0 then
			local sw = r.sw
			local pl = r.plates and i.stud_h or 0
			local sy0, sy1 = y0 + pl, y1 - pl
			local kind = r.plates and "stud" or "batten"
			local fixed = {}
			local function add(k, a, b, ya, yb)
				if b - a > 0.5 and a >= a0 - 0.5 and b <= a1 + 0.5 and yb - ya > 0.5 then
					ms[#ms + 1] = {k = k, a0 = a, a1 = b, c0 = r.c0, c1 = r.c1, y0 = ya,
						y1 = yb, row = ri}
					return ms[#ms]
				end
			end
			-- (one on a stud already there not made: an end stud is an
			-- opening's near the end)
			local function fix(a, b)
				for _, x in ipairs(fixed) do
					if over(a, b, x[1], x[2]) then
						return
					end
				end
				if add(kind, a, b, sy0, sy1) then
					fixed[#fixed + 1] = {a, b}
				end
			end
			if pl > 0 then
				-- (the bottom one cut at an opening down to it: a door's)
				local from = a0
				table.sort(opens, function(p, q) return p[1] < q[1] end)
				for _, o in ipairs(opens) do
					if o[3] < sy0 and over(o[1], o[2], from, a1) then
						add("plate", from, math.max(from, o[1]), y0, sy0)
						from = math.max(from, o[2])
					end
				end
				add("plate", from, a1, y0, sy0)
				add("plate", a0, a1, sy1, y1)
			end
			local ends = {{a0, math.min(a0 + sw, a1)}}
			if a1 - a0 > sw + 0.5 then
				ends[2] = {math.max(a1 - sw, a0), a1}
			end
			for _, x in ipairs(ends) do
				if not (double and r.plates) then
					fix(x[1], x[2])
				else
					-- (made with the first row, row 0: neither row's)
					fixed[#fixed + 1] = x
					local m = not r.second and add(kind, x[1], x[2], sy0, sy1)
					if m then
						m.c0, m.c1, m.row = kc0, kc1, 0
					end
				end
			end
			for _, o in ipairs(opens) do
				if over(o[1], o[2], a0, a1) then
					fix(o[1] - sw, o[1])
					fix(o[2], o[2] + sw)
					local ta, tb = math.max(o[1], a0), math.min(o[2], a1)
					add("header", ta, tb, o[4], math.min(o[4] + HEADER, sy1))
					if o[5] then
						add("sill", ta, tb, math.max(o[3] - sw, sy0), o[3])
					end
				end
			end
			-- The c/c grid from the chosen end, the first row's end stud's
			-- middle (every row's: the rows' ends differ at a mitred join):
			-- stud middles there + dir * (off + k * cc); the second row's
			-- moved on (half the c/c)
			-- simplified: an extra framing layer's on the core's first row's
			local off = e.ints.frame_off + (r.second and (e.ints.frame_off2 ~= 0 and
					e.ints.frame_off2 or r.cc / 2) or 0)
			local dir = e.ints.frame_end == 1 and -1 or 1
			grid = grid or (dir > 0 and a0 + sw / 2 or a1 - sw / 2)
			local base = grid + dir * off
			local m = (a0 + sw / 2 - base) / (dir * r.cc)
			local n = (a1 - sw / 2 - base) / (dir * r.cc)
			for k = math.ceil(math.min(m, n) - 1e-9), math.floor(math.max(m, n) + 1e-9) do
				local c = base + dir * k * r.cc
				local free = true
				for _, x in ipairs(fixed) do
					free = free and not over(c - sw / 2, c + sw / 2, x[1], x[2])
				end
				for _, o in ipairs(opens) do
					free = free and not over(c - sw / 2, c + sw / 2, o[1], o[2])
				end
				if free then
					add(kind, c - sw / 2, c + sw / 2, sy0, sy1)
				end
			end
		end
	end
	return out
end

-- **A room's joists**: its ceiling type's first framing layer's, along x
-- or z at its c/c from the room's edge, each cut to the room's outline
-- (its nodes'); {k = "joist", x0, z0, x1, z1, y0, y1}
-- simplified: the outline's the wall lines', the joists into the walls;
-- no rim joists
local function room_joists(d, r, pts, ceiling, out)
	local t = E.struct_x.slab_of(r, "ceiling")
	local below, lay = 0, nil
	for _, l in ipairs(t and E.struct_x.layers(t) or {}) do
		if FRAMED[l.kind] then
			lay = l
			break
		end
		below = below + l.um / 1000
	end
	if not lay then
		return
	end
	local y0 = (r.ints.ceiling > 0 and r.ints.ceiling or ceiling) + below
	local y1 = y0 + lay.um / 1000
	-- u along the joists, v across them
	local ui, vi = 1, 2
	if r.ints.joist_dir == 1 then
		ui, vi = 2, 1
	end
	local v0, v1 = math.huge, -math.huge
	for _, p in ipairs(pts) do
		v0, v1 = math.min(v0, p[vi]), math.max(v1, p[vi])
	end
	local hw = lay.h / 2
	local base = v0 + hw + r.ints.joist_off
	for k = math.ceil((v0 + hw - base) / lay.cc - 1e-9), math.floor((v1 - hw - base) / lay.cc + 1e-9) do
		local v = base + k * lay.cc
		local us = {}
		for j = 1, #pts do
			local p, q = pts[j], pts[j % #pts + 1]
			if (p[vi] <= v) ~= (q[vi] <= v) then
				us[#us + 1] = p[ui] + (v - p[vi]) * (q[ui] - p[ui]) / (q[vi] - p[vi])
			end
		end
		table.sort(us)
		for j = 1, #us - 1, 2 do
			local m = {k = "joist", y0 = y0, y1 = y1, room = r.id}
			local lo, hi = {}, {}
			lo[ui], hi[ui], lo[vi], hi[vi] = us[j], us[j + 1], v - hw, v + hw
			m.x0, m.z0, m.x1, m.z1 = lo[1], lo[2], hi[1], hi[2]
			out[#out + 1] = m
		end
	end
end

-- **A layout's framing**: {walls = {[id] = wall_layout's, with f its
-- frame}, joists = {...}, rooms = {[id] = its outline}}; made again after
-- a change to the plan
local cache = {}
function E.framing(layout)
	local d = doc()
	if cache.gen ~= gen then
		cache = {gen = gen}
	end
	if cache[layout] then
		return cache[layout]
	end
	local walls, ents = {}, d.ents
	for _, e in ipairs(d.of_type("wall")) do
		local a, b = ents[e.ints.a], ents[e.ints.b]
		if a and b and a.ints.layout == layout then
			walls[e.id] = {ax = a.ints.x, az = a.ints.z, bx = b.ints.x, bz = b.ints.z,
				a_node = e.ints.a, b_node = e.ints.b,
				thickness = geom.wall_thickness(ents, e), justify = e.ints.justify,
				shift = e.ints.shift, group = (E.wall_span(e.ints)) > 0 and 1 or 0}
		end
	end
	local outlines = geom.wall_outlines(walls)
	local out, hosted = {walls = {}, joists = {}, rooms = {}}, {}
	for _, it in ipairs(d.of_type("instance")) do
		local def = walls[it.ints.host] and ents[it.ints.def]
		if def and OPENING[def.ints.kind] then
			local l = hosted[it.ints.host] or {}
			hosted[it.ints.host] = l
			-- The rough opening: a door's or a window's frame (its w x h,
			-- rebuild.lua's; the trims are on the faces) and its install gap
			-- round it (main.cpp's install_gap: the side studs, the header and
			-- a window's sill that far off it; a door's bottom is the floor,
			-- its plate cut that much wider); a plain opening, no frame, none
			local g, win = def.ints.kind == 2 and 0 or def.ints.install_gap, def.ints.kind == 4
			l[#l + 1] = {it.ints.along - def.ints.w / 2 - g, it.ints.along + def.ints.w / 2 + g,
				it.ints.sill - (win and g or 0), it.ints.sill + def.ints.h + g, win}
		end
	end
	for id, w in pairs(walls) do
		local e, t = ents[id], E.struct_of(ents[id])
		local l = geom.len(w.bx - w.ax, w.bz - w.az)
		if t and outlines[id] and l > 0 then
			local ux, uz = (w.bx - w.ax) / l, (w.bz - w.az) / l
			local lo, ro = geom.offsets(w.thickness, w.justify, w.shift)
			local f = {ax = w.ax, az = w.az, ux = ux, uz = uz, nx = -uz, nz = ux, lo = lo,
				ro = ro, len = l}
			local wl = wall_layout(e, t, f, outlines[id].pts, hosted, E.wall_span(e.ints))
			wl.f = f
			out.walls[id] = wl
		end
	end
	local ceiling = E.settings().ceiling
	for _, r in ipairs(d.of_type("room")) do
		local pts = {}
		for _, n in ipairs(r.lists.nodes) do
			local ne = ents[n]
			if not ne or ne.ints.layout ~= layout then
				pts = {}
				break
			end
			pts[#pts + 1] = {ne.ints.x, ne.ints.z}
		end
		if #pts >= 3 then
			out.rooms[r.id] = pts
			room_joists(d, r, pts, ceiling, out.joists)
		end
	end
	cache[layout] = out
	return out
end

-- A wall member's plan corners (x, z), counter-clockwise from (a0, c0)
local function corners(f, m)
	local out = {}
	for _, p in ipairs({{m.a0, m.c0}, {m.a1, m.c0}, {m.a1, m.c1}, {m.a0, m.c1}}) do
		out[#out + 1] = {f.ax + f.ux * p[1] + f.nx * p[2], f.az + f.uz * p[1] + f.nz * p[2]}
	end
	return out
end
E.framing_corners = corners

-- **A flush box's install outline**: a wall box's {a0, a1 along, c0, c1
-- across, y0, y1} in its wall's framing (wl), a ceiling box's {x0, z0,
-- x1, z1}
local function install(b, wl)
	local w, h, dd = E.install_size(b)
	local i = b.ints
	if i.wall ~= 0 then
		local face = i.side == 0 and wl.lo or -wl.ro
		local c0, c1 = face - dd, face
		if i.side == 1 then
			c0, c1 = face, face + dd
		end
		return {a0 = i.along - w / 2, a1 = i.along + w / 2, c0 = c0, c1 = c1,
			y0 = i.height - h / 2, y1 = i.height + h / 2}
	end
	return {x0 = i.x - w / 2, x1 = i.x + w / 2, z0 = i.z - h / 2, z1 = i.z + h / 2}
end

-- The flush boxes framing applies to: {box, its layout's framing, its
-- wall's (nil on the ceiling), its install outline}
local function flush_boxes()
	local d, out = doc(), {}
	for _, b in ipairs(d.of_type("ebox")) do
		local i = b.ints
		if i.surface == 0 and (i.wall ~= 0 or i.place == 0) then
			local w = d.ents[i.wall]
			local n = w and d.ents[w.ints.a]
			local fr = E.framing(n and n.ints.layout or i.layout)
			local wl = w and fr.walls[w.id]
			if wl or i.wall == 0 then
				out[#out + 1] = {b, fr, wl, install(b, wl)}
			end
		end
	end
	return out
end

-- Whether the plan has a type with framing in it (a framed wall core, a
-- framed layer), over its last change
local any_gen, any
local function any_framed()
	local d = doc()
	if any_gen ~= gen then
		any_gen, any = gen, false
		for _, t in ipairs(d.of_type("definition")) do
			local k = t.ints.kind
			any = any or k == 10 and t.ints.core <= 1
			for _, l in ipairs((k == 10 or k == 11) and E.struct_x.layers(t) or {}) do
				any = any or FRAMED[l.kind]
			end
		end
	end
	return any
end
-- The framing's changes, for the warnings' list (E.elec_derived)
function E.framing_stamp()
	doc()
	return gen
end

-- **The warnings** (tool_electrical.lua's E.elec_derived, into its list):
-- a flush box whose install outline is on a member of its wall's framing
-- (its studs, plates, header, sill or an extra framing's), or on a
-- joist of its room's ceiling; one deeper than the cavity behind its face.
-- Not an unchecked box's ([FP_EL_UNCHECKED]), an unchecked mechanical
-- one's ([FP_EL_UNCHECKED_MECH]) nor an existing one's (where
-- it is: the server's cavity rule's too). Its own in list put there anew.
function E.framing_warnings(list)
	local d = doc()
	for k = #list, 1, -1 do
		if list[k].kind == "box_framing" then
			table.remove(list, k)
		end
	end
	for _, x in ipairs(any_framed() and flush_boxes() or {}) do
		local b, fr, wl, o = x[1], x[2], x[3], x[4]
		if b.ints.unchecked ~= 1 and b.ints.unchecked_mech ~= 1 and b.ints.exist ~= 1 then
			local name, hit = el.box_name(d.ents, b.id), nil
			for _, m in ipairs(wl and wl.members or fr.joists) do
				if not hit and (wl and over(o.a0, o.a1, m.a0, m.a1) and over(o.c0, o.c1, m.c0, m.c1) and
						over(o.y0, o.y1, m.y0, m.y1) or not wl and over(o.x0, o.x1, m.x0, m.x1) and
						over(o.z0, o.z1, m.z0, m.z1) and geom.point_in_polygon(b.ints.x, b.ints.z,
						fr.rooms[m.room])) then
					hit = m
				end
			end
			local w, h, dd = E.install_size(b)
			if hit then
				list[#list + 1] = {kind = "box_framing", id = b.id, face = "member",
					text = string.format("%s: its %d x %d mm hole is on a %s of %s: move it off",
					name, w, h, hit.k, wl and "wall " .. b.ints.wall or "the ceiling")}
			end
			local cav = wl and wl.depth[b.ints.side]
			if cav and dd > cav + 0.5 then
				list[#list + 1] = {kind = "box_framing", id = b.id, face = "depth",
					text = string.format("%s: %d mm deep, the cavity behind its face %s mm",
					name, dd, string.format("%g", math.floor(cav * 10 + 0.5) / 10))}
			end
		end
	end
end

-- **The plan view's framing**: Structure's always, Electrical's with its
-- View panel's Framing on: each stud's footprint filled (the verticals
-- only), the joists outlined, Electrical's flush boxes' install outlines;
-- made again when the plan, the floor or the cut change. In an exported
-- picture too (E.picturing, agent.lua: the scene drawn). Not in a plan
-- PDF; an Electrical PDF's pages with Framing on outline the studs alone
-- (export_pdf.lua's draw_architecture, [FP_PDF_STUDS])
local fills = scene:CreateChild("Framing2D")
local lines = scene:CreateChild("Framing2DLines")
local key2d
function E.framing_2d()
	local st = E.settings()
	local on = S.view == "2d" and (S.mode == "structure" or
			S.electrical and st.el_framing == 1)
	if not on then
		fills.enabled, lines.enabled = false, false
		return
	end
	local fr = E.framing(S.layout)
	local key = cache.gen .. ":" .. tostring(S.layout) .. ":" .. tostring(S.electrical) ..
			":" .. st.cut
	if key ~= key2d then
		key2d = key
		local y = W(st.cut) - 0.0015
		local tris, out, n = {}, {}, {studs = 0, joists = 0, boxes = 0}
		local function vert(list, x, z, c)
			local k = #list
			list[k + 1], list[k + 2], list[k + 3] = W(x), y, W(z)
			if list == tris then
				list[k + 4], list[k + 5], list[k + 6] = 0, 1, 0
				list[k + 7], list[k + 8], list[k + 9], list[k + 10] = c[1], c[2], c[3], 1
				list[k + 11], list[k + 12] = 0, 0
			else
				list[k + 4], list[k + 5], list[k + 6], list[k + 7] = c[1], c[2], c[3], 1
			end
		end
		local function loop(p, c)
			for k = 1, #p do
				vert(out, p[k][1], p[k][2], c)
				vert(out, p[k % #p + 1][1], p[k % #p + 1][2], c)
			end
		end
		for _, wl in pairs(fr.walls) do
			for _, m in ipairs(wl.members) do
				if m.k == "stud" or m.k == "batten" then
					local p = corners(wl.f, m)
					-- (facing up: clockwise as seen from above, x right, z up)
					for _, tr in ipairs({{1, 3, 2}, {1, 4, 3}}) do
						for _, j in ipairs(tr) do
							vert(tris, p[j][1], p[j][2], WOOD)
						end
					end
					loop(p, WOOD_EDGE)
					n.studs = n.studs + 1
				end
			end
		end
		for _, m in ipairs(fr.joists) do
			loop({{m.x0, m.z0}, {m.x1, m.z0}, {m.x1, m.z1}, {m.x0, m.z1}}, JOIST)
			n.joists = n.joists + 1
		end
		if S.electrical then
			for _, x in ipairs(flush_boxes()) do
				local b, o = x[1], x[4]
				if x[2] == fr then
					local p = x[3] and corners(x[3].f, o) or {{o.x0, o.z0}, {o.x1, o.z0},
							{o.x1, o.z1}, {o.x0, o.z1}}
					loop(p, OUTLINE)
					n.boxes = n.boxes + 1
					-- (each one's middle, for a check)
					n[b.id] = string.format("%.0f,%.0f", (p[1][1] + p[3][1]) / 2,
							(p[1][2] + p[3][2]) / 2)
				end
			end
		end
		local mat = S.electrical and E.top_materials.plan or E.flat_material
		if #tris > 0 then
			buildat.set_triangle_geometry(fills, tris)
			fills:GetComponent("CustomGeometry"):SetMaterial(0, mat)
		end
		if #out > 0 then
			buildat.set_line_geometry(lines, out)
			lines:GetComponent("CustomGeometry"):SetMaterial(0, mat)
		end
		M.framing_2d_n = n
		M.framing_2d_on = {#tris > 0, #out > 0}
		log:info(string.format("fp framing: 2d %s %d studs %d joists %d boxes",
				S.electrical and "electrical" or "structure", n.studs, n.joists, n.boxes))
	end
	fills.enabled, lines.enabled = M.framing_2d_on[1], M.framing_2d_on[2]
end

-- **The panels**: a framed wall's in Structure (its studs' end and
-- offsets; the second row's only for double framing), a room's joists
-- (its ceiling type with a framing layer), a flush box's install size
local function int(props, id, label, name, v)
	panel.field(props, label, v, function(s)
		local x = tonumber(s)
		if x and x == x and math.abs(x) < 1e6 then
			E.send({{op = "set", ent = {id = id, ints = {[name] = math.floor(x + 0.5)}}}})
		end
	end)
end
function E.framing_props(props, e, t)
	local wl = E.framing(doc().ents[e.ints.a].ints.layout).walls[e.id]
	if not (wl and #wl.rows > 0) then
		return
	end
	local n = 0
	for _, m in ipairs(wl.members) do
		n = n + (m.k == "stud" and 1 or 0)
	end
	panel.label(props, wl.no_room and "Framing: none, the insets leave no room" or
			"Framing: " .. n .. " studs", magic.Color(1.0, 0.75, 0.3))
	panel.dropdown(props, "Studs from", {{"End A (its a)", 0}, {"End B (its b)", 1}},
			e.ints.frame_end, function(v)
		E.send({{op = "set", ent = {id = e.id, ints = {frame_end = v}}}})
	end, nil, nil, "fp_frame_end")
	int(props, e.id, "Stud offset mm", "frame_off", e.ints.frame_off)
	if t.ints.core <= 1 and t.ints.stud_w < t.ints.core_w then
		int(props, e.id, "Row B offset mm", "frame_off2", e.ints.frame_off2)
		panel.label(props, "(0: half the c/c, staggered; the c/c: in line)")
	end
	-- [FP_FRAMING_ENDS] Each end's in from its node, clamped to leave the
	-- core two studs long at least (0, automatic, always)
	if t.ints.core <= 1 and wl.auto then
		for k, x in ipairs({{"A", "frame_inset_a", "frame_inset_b"},
				{"B", "frame_inset_b", "frame_inset_a"}}) do
			panel.field(props, "Framing end " .. x[1] .. " inset mm", e.ints[x[2]], function(s)
				local v = tonumber(s)
				if v and v == v then
					local other = e.ints[x[3]] ~= 0 and e.ints[x[3]] or wl.auto[3 - k]
					v = math.min(v, math.max(0, wl.f.len - other - 2 * t.ints.stud_h))
					v = math.floor(math.max(-10000, math.min(10000, v)) + 0.5)
					E.send({{op = "set", ent = {id = e.id, ints = {[x[2]] = v}}}})
				end
			end)
			local au = math.floor(wl.auto[k] + 0.5)
			panel.label(props, string.format("(0: auto, %d mm %s)", math.abs(au),
					au < 0 and "out" or "in"))
		end
		panel.label(props, "(from the drawn end, its node; negative: out past it)")
	end
end
function E.framing_room(props, room)
	local t = E.struct_x.slab_of(room, "ceiling")
	local framed = false
	for _, l in ipairs(t and E.struct_x.layers(t) or {}) do
		framed = framed or FRAMED[l.kind]
	end
	if not framed then
		return
	end
	panel.dropdown(props, "Joists along", {{"x", 0}, {"z", 1}}, room.ints.joist_dir,
			function(v)
		E.send({{op = "set", ent = {id = room.id, ints = {joist_dir = v}}}})
	end, nil, nil, "fp_joist_dir")
	int(props, room.id, "Joist offset mm", "joist_off", room.ints.joist_off)
end
function E.framing_box(props, b)
	if b.ints.surface ~= 0 then
		return
	end
	local w, h, dd = E.install_size(b)
	panel.field(props, "Install mm", w .. " " .. h .. " " .. dd, function(s)
		local v = {}
		for x in s:gmatch("[^%s,x]+") do
			v[#v + 1] = tonumber(x)
		end
		if #v == 3 and v[1] and v[2] and v[3] then
			local t = {}
			for k, f in ipairs({"install_w", "install_h", "install_d"}) do
				t[f] = math.max(0, math.min(1000, math.floor(v[k] + 0.5)))
			end
			E.send({{op = "set", ent = {id = b.id, ints = t}}})
		end
	end)
	panel.label(props, "(its hole: W along, H up, D in from the face;")
	panel.label(props, "0 the default, 70 70 47)")
end

-- **The framing in 3D** (Electrical's View panel's Show: the framing, or
-- the runs and framing, main.cpp's el_show 2 and 3; Structure's View
-- panel's Framing, st_framing): every layout's members (studs, plates,
-- headers, sills, battens, joists) as cuboids in a light pine (editor.lua's
-- palette_texture(): its framing row), lit as the scene, one drawable a
-- layout; with elec_runs3d.lua's see-through walls and hidden objects.
-- Made only in a frame that shows it, again after a change to the plan
-- when shown next (E.framing3d, elec_runs3d.lua's each frame)
local root3d = scene:CreateChild("Framing3D")
local F3 = {nodes = {}, see = {}, builds = 0, cuboids = 0}
local function cuboid(list, pts, y0, y1, r, row)
	local c = {}
	for k, p in ipairs(pts) do
		for j, y in ipairs({y0, y1}) do
			local x, yy, z = E.place.point(r, p[1], y, p[2])
			c[(j - 1) * 4 + k] = {x, yy, z}
		end
	end
	local mid = {0, 0, 0}
	for _, p in ipairs(c) do
		for i = 1, 3 do
			mid[i] = mid[i] + p[i] / 8
		end
	end
	-- (bottom, top, then the four sides)
	for _, f in ipairs({{1, 2, 3, 4}, {5, 6, 7, 8}, {1, 2, 6, 5}, {2, 3, 7, 6},
			{3, 4, 8, 7}, {4, 1, 5, 8}}) do
		local q = {c[f[1]], c[f[2]], c[f[3]], c[f[4]]}
		local n = {0, 0, 0}
		for i = 1, 3 do
			n[i] = (q[1][i] + q[2][i] + q[3][i] + q[4][i]) / 4 - mid[i]
		end
		local l = math.sqrt(n[1] * n[1] + n[2] * n[2] + n[3] * n[3])
		if l > 0 then
			n = {n[1] / l, n[2] / l, n[3] / l}
			-- (front faces clockwise as seen: cross(b - a, c - a) towards
			-- the viewer, editor.lua's tri())
			local function tri(a, b, cc)
				local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
				local vx, vy, vz = cc[1] - a[1], cc[2] - a[2], cc[3] - a[3]
				if (uy * vz - uz * vy) * n[1] + (uz * vx - ux * vz) * n[2] +
						(ux * vy - uy * vx) * n[3] < 0 then
					b, cc = cc, b
				end
				for _, p in ipairs({a, b, cc}) do
					local k = #list
					list[k + 1], list[k + 2], list[k + 3] = W(p[1]), W(p[2]), W(p[3])
					list[k + 4], list[k + 5], list[k + 6] = n[1], n[2], n[3]
					list[k + 7], list[k + 8], list[k + 9], list[k + 10] = 1, 1, 1, 1
					list[k + 11], list[k + 12] = row, 0
				end
			end
			tri(q[1], q[2], q[3])
			tri(q[1], q[3], q[4])
		end
	end
end
local function build3d()
	local t0 = buildat.get_time_us()
	for _, ns in ipairs({F3.nodes, F3.see}) do
		for _, n in pairs(ns) do
			n:Remove()
		end
	end
	F3.nodes, F3.see, F3.cuboids, F3.seen = {}, {}, 0, 0
	local cur = E.place.current()
	-- (the framing's light pine row: editor.lua's palette_texture())
	local row = M.framing_row
	for _, l in ipairs(doc().of_type("layout")) do
		local fr, list, see = E.framing(l.id), {}, {}
		local r = E.place.rel(l.ints, cur)
		-- [FP_ELEC_RUNS_3D_VERTICALS] (a stud a tube runs inside,
		-- elec_runs3d.lua's, in the see-through walls' material: the tube
		-- shows; [FP_ELEC_RUNS_3D_STEPS] any member, a joist too)
		local hits = (E.runs3d_stud_hits or {})[l.id] or {}
		for id, wl in pairs(fr.walls) do
			for j, m in ipairs(wl.members) do
				local h = hits[id] and hits[id][j] and M.runs3d_material
				cuboid(h and see or list, corners(wl.f, m), m.y0, m.y1, r, row)
				F3.cuboids, F3.seen = F3.cuboids + 1, F3.seen + (h and 1 or 0)
			end
		end
		for j, m in ipairs(fr.joists) do
			local h = hits.joists and hits.joists[j] and M.runs3d_material
			cuboid(h and see or list, {{m.x0, m.z0}, {m.x1, m.z0}, {m.x1, m.z1}, {m.x0, m.z1}},
					m.y0, m.y1, r, row)
			F3.cuboids, F3.seen = F3.cuboids + 1, F3.seen + (h and 1 or 0)
		end
		if #list > 0 then
			local node = root3d:CreateChild("layout")
			buildat.set_triangle_geometry(node, list)
			node:GetComponent("CustomGeometry"):SetMaterial(0, E.lit_material)
			F3.nodes[l.id] = node
		end
		if #see > 0 then
			local node = root3d:CreateChild("see")
			buildat.set_triangle_geometry(node, see)
			node:GetComponent("CustomGeometry"):SetMaterial(0, M.runs3d_material)
			F3.see[l.id] = node
		end
	end
	F3.builds = F3.builds + 1
	log:info(string.format("fp framing: 3d %d cuboids, %d see-through, in %.1f ms (build %d)",
			F3.cuboids, F3.seen, (buildat.get_time_us() - t0) / 1000, F3.builds))
end
function E.framing3d(show)
	if show then
		doc()
		-- (and the palette: its framing row moves with the entries; the
		-- tubes' studs, elec_runs3d.lua's, with each build of them)
		local key = gen .. ":" .. tostring(S.layout) .. ":" .. E.palette_gen .. ":" ..
				tostring(E.runs3d_hits_gen)
		if key ~= F3.key then
			F3.key = key
			build3d()
		end
	end
	for _, ns in ipairs({F3.nodes, F3.see}) do
		for id, n in pairs(ns) do
			n.enabled = show and E.place.shown[id] ~= false
		end
	end
end

-- Structure's palette's toggle: the framing in 3D and walking (the
-- plan's, a viewer's own as Electrical's View panel's)
function E.framing_toggle(w)
	local v = 1 - E.settings().st_framing
	-- (a viewer's too: panel.keep)
	panel.keep(function() return panel.check(w, "Framing in 3D (see-through walls)", v == 0, function()
		if doc().can("edit") then
			E.send({{op = "set", ent = {id = doc().settings().id, ints = {st_framing = v}}}})
		else
			local t = {st_framing = v}
			for k, x in pairs(S.view_set) do
				t[k] = k == "st_framing" and v or x
			end
			S.view_set, S.dirty = t, true
			E.refresh_panels()
		end
		log:info("fp framing: st_framing " .. v)
	end) end)
end

-- For a check: "event fp_framing <cmd>": "fixture" (a framed wall
-- type with a 50 mm service layer inside, a double framed one, a brick
-- one, a 4800 x 3000 room of them, a window in its south wall, a ceiling
-- type with joists, flush boxes on the south and east walls and the
-- ceiling, a surface box on a stud; "fixture <x>" moved x mm along x;
-- logged "fp framing: fixture <err>" and their names), "set <name> <field> <value>" (an int of one of them), "probe
-- <tag>" (each named wall's (another typed one's of the floor by its id)
-- rows and studs' middles, the joists' middles from the room's edge, the
-- warnings, the plan view's counts), "probe3d <tag>" (whether shown, the
-- builds, the cuboids made and the layouts' members, the nodes on)
local F = {}
magic.SubscribeToEvent("command_seq:fp_framing", function(_, ev)
	local a = {}
	for s in ev:GetString("Param"):gmatch("%S+") do
		a[#a + 1] = s
	end
	local d = doc()
	if a[1] == "fixture" then
		local ops, ids = {}, {}
		local function mk(name, ty, ints, extra)
			ids[name] = d.placeholder()
			local ent = {id = ids[name], type = ty, ints = ints}
			for k, v in pairs(extra or {}) do
				ent[k] = v
			end
			ops[#ops + 1] = {op = "create", ent = ent}
		end
		-- 148 mm studs at 600 (single); inside: 50 mm service battens 48
		-- wide at 600, plasterboard 13; outside 22 mm boards
		mk("single", "definition", {kind = 10, core = 0, core_w = 148, cc = 600,
			stud_w = 148, stud_h = 48}, {strs = {name = "Single"}, lists = {layers = {
			0, 0, 50000, 0, 600, 48, 0, 3, 13000, 0, 0, 0, 1, 6, 22000, 0, 0, 0}}})
		mk("double", "definition", {kind = 10, core = 0, core_w = 248, cc = 600,
			stud_w = 98, stud_h = 48}, {strs = {name = "Double"}, lists = {layers = {
			0, 3, 13000, 0, 0, 0}}})
		mk("brick", "definition", {kind = 10, core = 2, core_w = 130},
			{strs = {name = "Brick"}, lists = {layers = {}}})
		mk("slab", "definition", {kind = 11, beyond = 2}, {strs = {name = "Joisted"},
			lists = {layers = {0, 3, 13000, 0, 0, 0, 0, 0, 200000, 1, 600, 48}}})
		local ox = tonumber(a[2]) or 0
		for k, p in ipairs({{0, 0}, {4800, 0}, {4800, 3000}, {0, 3000}}) do
			mk("n" .. k, "node", {layout = S.layout, x = ox + p[1], z = p[2]})
		end
		-- (the room's inside on the walls' left: a, b counter-clockwise)
		mk("south", "wall", {a = ids.n1, b = ids.n2, structure = ids.single})
		mk("east", "wall", {a = ids.n2, b = ids.n3, structure = ids.double})
		mk("north", "wall", {a = ids.n3, b = ids.n4, structure = ids.brick})
		mk("west", "wall", {a = ids.n4, b = ids.n1, structure = ids.single})
		mk("room", "room", {ceiling_type = ids.slab}, {strs = {name = "Framed"},
			lists = {nodes = {ids.n1, ids.n2, ids.n3, ids.n4}}})
		mk("windef", "definition", {kind = 4, w = 1200, h = 1200})
		mk("window", "instance", {def = ids.windef, layout = S.layout, host = ids.south,
			along = 2400, sill = 900})
		-- (flush: on the south wall's left, the room's, face; one in a
		-- clear bay, one too deep; a surface one on a stud; the ceiling's)
		mk("clear", "ebox", {layout = S.layout, wall = ids.south, along = 900,
			height = 1050, role = 1})
		mk("deep", "ebox", {layout = S.layout, wall = ids.south, along = 3900,
			height = 300, role = 2, install_d = 70})
		mk("surf", "ebox", {layout = S.layout, wall = ids.south, along = 677,
			height = 300, role = 2, surface = 1})
		-- (on the east wall's side A row's second stud)
		mk("stud", "ebox", {layout = S.layout, wall = ids.east, along = 728,
			height = 1050, role = 1})
		mk("ceil", "ebox", {layout = S.layout, x = ox + 2000, z = 1500, role = 4})
		-- A door in the west wall; a floor above with a framed wall and a
		-- flush box on it
		mk("doordef", "definition", {kind = 3, w = 900, h = 2100})
		mk("door", "instance", {def = ids.doordef, layout = S.layout, host = ids.west,
			along = 1500})
		local cur = d.ents[S.layout]
		mk("upper", "layout", {y = cur.ints.y + 3000}, {strs = {name = "Upper",
			group = cur.strs.group}})
		mk("n5", "node", {layout = ids.upper, x = ox, z = 1500})
		mk("n6", "node", {layout = ids.upper, x = ox + 2000, z = 1500})
		mk("upwall", "wall", {a = ids.n5, b = ids.n6, structure = ids.single})
		mk("upbox", "ebox", {layout = ids.upper, wall = ids.upwall, along = 1000,
			height = 1050, role = 1})
		E.send(ops, function(err)
			local names = {}
			for k, v in pairs(ids) do
				F[k] = S.real[v]
				names[#names + 1] = k .. "=" .. tostring(F[k])
			end
			table.sort(names)
			log:info("fp framing: fixture " .. err .. " " .. table.concat(names, " "))
		end)
	elseif a[1] == "set" then
		E.send({{op = "set", ent = {id = F[a[2]], ints = {[a[3]] = tonumber(a[4])}}}},
				function(err)
			log:info("fp framing: set " .. a[2] .. " " .. a[3] .. " " .. a[4] .. " " .. err)
		end)
	elseif a[1] == "apply" then
		-- "apply <name> <field> <value>": put into the replica at once, as a
		-- drag's move does (M.send_shown)
		E.send({{op = "set", ent = {id = F[a[2]], ints = {[a[3]] = tonumber(a[4])}}}},
				function(err)
			log:info("fp framing: apply " .. a[2] .. " " .. a[3] .. " " .. a[4] .. " " .. err)
		end, true)
		S.dirty = true
	elseif a[1] == "logbeams" then
		-- The fixture's ceiling type's framing made log beams (kind 5)
		local l = {}
		for k, v in ipairs(d.ents[F.slab].lists.layers) do
			l[k] = k == 8 and 5 or v
		end
		E.send({{op = "set", ent = {id = F.slab, lists = {layers = l}}}}, function(err)
			log:info("fp framing: logbeams " .. err)
		end)
	elseif a[1] == "tee" then
		-- [FP_FRAMING_ENDS] East of the fixture a T: a 300 mm untyped wall
		-- along z (bar1, bar2 joined at its middle) and a 2000 mm single
		-- framed one (stem) from that node, a 600 mm window 50 in from its
		-- free end
		local x0, ops, ids = d.ents[F.n1].ints.x + 8000, {}, {}
		local function mk(name, ty, ints)
			ids[name] = d.placeholder()
			ops[#ops + 1] = {op = "create", ent = {id = ids[name], type = ty, ints = ints}}
		end
		for k, p in ipairs({{0, 0}, {0, 1500}, {0, 3000}, {2000, 1500}}) do
			mk("t" .. k, "node", {layout = S.layout, x = x0 + p[1], z = p[2]})
		end
		mk("bar1", "wall", {a = ids.t1, b = ids.t2, thickness = 300})
		mk("bar2", "wall", {a = ids.t2, b = ids.t3, thickness = 300})
		mk("stem", "wall", {a = ids.t2, b = ids.t4, structure = F.single})
		mk("stemwin", "definition", {kind = 4, w = 600, h = 1200})
		mk("stemw", "instance", {def = ids.stemwin, layout = S.layout, host = ids.stem,
			along = 1650, sill = 900})
		E.send(ops, function(err)
			for k, v in pairs(ids) do
				F[k] = S.real[v]
			end
			log:info("fp framing: tee " .. err)
		end)
	elseif a[1] == "split" then
		-- "split <name>": a node put into its wall's middle (tool_structure.lua's)
		local id = F[a[2]]
		local wd, w = E.wall_data[id], d.ents[id].ints
		log:info("fp framing: split " .. tostring(M.insert_node((wd.ax + wd.bx) / 2,
				(wd.az + wd.bz) / 2, {edge = {wall = id, u = w.a, v = w.b},
				t = geom.len(wd.bx - wd.ax, wd.bz - wd.az) / 2})))
	elseif a[1] == "select" then
		-- "select <name> <kind>": one of them selected (its panel)
		S.sel, S.sel_face, S.primary = {[F[a[2]]] = a[3]}, {}, F[a[2]]
		E.refresh_panels()
	elseif a[1] == "probe3d" then
		local members, on = 0, 0
		for _, l in ipairs(d.of_type("layout")) do
			local fr = E.framing(l.id)
			for _, wl in pairs(fr.walls) do
				members = members + #wl.members
			end
			members = members + #fr.joists
		end
		for _, n in pairs(F3.nodes) do
			on = on + (n.enabled and 1 or 0)
		end
		-- ([FP_ELEC_RUNS_3D_VERTICALS] the see-through studs, their nodes on)
		local son = 0
		for _, n in pairs(F3.see) do
			son = son + (n.enabled and 1 or 0)
		end
		log:info(string.format("fp framing probe3d %s: mode %s view %s el_show %d st_framing %d, " ..
				"builds %d, cuboids %d of %d members, nodes %d on, see-through %d, %d on",
				a[2] or "", S.mode, S.view, E.settings().el_show, E.settings().st_framing, F3.builds,
				F3.cuboids, members, on, F3.seen or 0, son))
	elseif a[1] == "probe" then
		local tag = a[2] or ""
		local names, named = {}, {}
		for _, name in ipairs({"south", "east", "north", "west", "stem"}) do
			names[#names + 1], named[F[name] or 0] = name, true
		end
		for _, e in ipairs(E.of_type("wall")) do
			if not named[e.id] and e.ints.structure ~= 0 then
				names[#names + 1], F["w" .. e.id] = "w" .. e.id, e.id
			end
		end
		for _, name in ipairs(names) do
			local e = d.ents[F[name] or 0]
			local wl = e and E.framing(d.ents[e.ints.a].ints.layout).walls[e.id]
			if e then
				local rows, ks = {}, {}
				for ri, r in ipairs(wl and wl.rows or {}) do
					local mids = {}
					for _, m in ipairs(wl.members) do
						if m.row == ri and (m.k == "stud" or m.k == "batten") then
							mids[#mids + 1] = string.format("%.0f", (m.a0 + m.a1) / 2)
						end
						if m.row == ri then
							ks[m.k] = (ks[m.k] or 0) + 1
						end
					end
					table.sort(mids, function(p, q) return tonumber(p) < tonumber(q) end)
					rows[#rows + 1] = string.format("%.0f/%.0f:%s", r.c0, r.c1,
							table.concat(mids, ","))
				end
				local kt = {}
				for k, v in pairs(ks) do
					kt[#kt + 1] = k .. "=" .. v
				end
				table.sort(kt)
				log:info(string.format("fp framing wall %s %s: frame %d %d %d %d %d depth %s %s " ..
						"members %s rows %s", tag, name, e.ints.frame_end, e.ints.frame_off,
						e.ints.frame_off2, e.ints.frame_inset_a, e.ints.frame_inset_b,
						tostring(wl and wl.depth[0]), tostring(wl and wl.depth[1]),
						table.concat(kt, " "), table.concat(rows, " ")))
				-- ([FP_FRAMING_ENDS] each end's automatic distance in, whether
				-- the insets leave no room, the studs' outer faces along, the
				-- full-width end studs: middle along, across)
				local ends, s0, s1 = {}, math.huge, -math.huge
				for _, m in ipairs(wl and wl.members or {}) do
					if m.row == 0 then
						ends[#ends + 1] = string.format("%.0f@%.0f/%.0f", (m.a0 + m.a1) / 2, m.c0, m.c1)
					end
					if m.k == "stud" then
						s0, s1 = math.min(s0, m.a0), math.max(s1, m.a1)
					end
				end
				-- (the core's headers, sills and plates: along, up)
				local ops = {}
				for _, m in ipairs(wl and wl.members or {}) do
					if m.row == 1 and (m.k == "header" or m.k == "sill" or m.k == "plate") then
						ops[#ops + 1] = string.format("%s@%.1f/%.1f/%.1f/%.1f", m.k, m.a0, m.a1, m.y0, m.y1)
					end
				end
				log:info(string.format("fp framing opens %s %s: %s", tag, name, table.concat(ops, " ")))
				local au = wl and wl.auto or {0, 0}
				log:info(string.format("fp framing ends %s %s: auto %.1f %.1f room %d studs %.1f %.1f:%s",
						tag, name, au[1], au[2], wl and wl.no_room and 0 or 1, s0, s1,
						table.concat(ends, " ")))
			end
		end
		local r = d.ents[F.room or 0]
		if r then
			local mids, v0 = {}, math.huge
			local vi = r.ints.joist_dir == 0 and 2 or 1
			for _, p in ipairs(E.framing(S.layout).rooms[r.id] or {}) do
				v0 = math.min(v0, p[vi])
			end
			for _, m in ipairs(E.framing(S.layout).joists) do
				if m.room == r.id then
					mids[#mids + 1] = string.format("%.0f", (vi == 2 and (m.z0 + m.z1) / 2 or
							(m.x0 + m.x1) / 2) - v0)
				end
			end
			log:info(string.format("fp framing joists %s: dir %d off %d at %s", tag,
					r.ints.joist_dir, r.ints.joist_off, table.concat(mids, ",")))
		end
		for _, wn in ipairs(E.elec_derived().warnings) do
			if wn.kind == "box_framing" then
				log:info("fp framing warn " .. tag .. ": " .. wn.id .. " " .. wn.text)
			elseif F.deep and (wn.id == F.deep or wn.id == F.stud) then
				-- ([FP_EL_UNCHECKED_MECH] the two boxes' other warnings)
				log:info("fp framing other " .. tag .. ": " .. wn.id .. " " .. wn.kind)
			end
		end
		-- (each door's and window's definition's install gap)
		local gaps = {}
		for _, t in ipairs(d.of_type("definition")) do
			if t.ints.kind == 3 or t.ints.kind == 4 then
				gaps[#gaps + 1] = t.id .. "=" .. tostring(t.ints.install_gap)
			end
		end
		log:info("fp framing gaps " .. tag .. ": " .. table.concat(gaps, " "))
		local n = M.framing_2d_n or {studs = 0, joists = 0, boxes = 0}
		local mids = {}
		for _, name in ipairs({"clear", "stud", "ceil", "deep"}) do
			mids[#mids + 1] = name .. "=" .. tostring(n[F[name] or 0])
		end
		log:info("fp framing outlines " .. tag .. ": " .. table.concat(mids, " "))
		log:info(string.format("fp framing probe %s: mode %s view %s el_framing %d, 2d %s " ..
				"%d studs %d joists %d boxes", tag, S.mode, S.view, E.settings().el_framing,
				tostring(fills.enabled or lines.enabled), n.studs, n.joists, n.boxes))
	end
end)
end
-- vim: set noet ts=4 sw=4:
