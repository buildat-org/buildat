-- Buildat: apps/floorplanner/main/client_lua/tool_profile.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- **[FP_PROFILE] Profiles**: an outline (a definition's lists.pts, x, y
-- pairs in its own frame, y up from its instance's origin) extruded d
-- along its z, placed as a box is. Here: its points, extent, mesh and
-- plan outline for rebuild.lua, its lines in the properties panel, and
-- the outline's tool, used on its own ([FP_VOXEL_ALONE]'s view), unturned
-- and facing the camera: a point dragged moves it (Ctrl free),
-- an edge clicked takes a point there, a point right clicked (a finger
-- held on it) goes; a click off it draws a new outline from there, each
-- point snapped as the outline editor's panel says ([FP_OUTLINE_SNAP]:
-- the grid, the angle step from the last, both or neither), or a typed
-- length and Enter, closed on the first point or by Enter. A dragged point goes
-- as a drawn one from the point before it, a typed length and Enter
-- putting it there. Every change is one set of the definition.
-- simplified: the mesh follows on the server's answer, the drag's outline
-- drawn over it until then
return function(E)
local S, M, geom, magic, W = E.S, E.M, E.geom, E.magic, E.W
local panel, send, refresh_panels, grid_step = E.panel, E.send, E.refresh_panels, E.grid_step
local world_label, mm_text, debug, log = E.world_label, E.mm_text, E.debug, E.log
local KIND = E.KIND

E.profile_nodes = {}

-- A definition's outline: {{x, y}, ...} in mm
function E.profile_points(def)
	local e = E.doc.ents[def]
	local v = e and e.lists.pts or {}
	local pts = {}
	for k = 1, #v - 1, 2 do
		pts[#pts + 1] = {v[k], v[k + 1]}
	end
	return pts
end

-- Its x0, y0, x1, y1
function E.profile_extent(def)
	local pts = E.profile_points(def)
	if #pts == 0 then
		return 0, 0, 1, 1
	end
	local x0, y0, x1, y1 = pts[1][1], pts[1][2], pts[1][1], pts[1][2]
	for _, p in ipairs(pts) do
		x0, y0 = math.min(x0, p[1]), math.min(y0, p[2])
		x1, y1 = math.max(x1, p[1]), math.max(y1, p[2])
	end
	return x0, y0, x1, y1
end

-- A definition's outline's triangles, made once for all its instances:
-- def id -> {key = its points as text, tris}
local tris_of = {}

local function points_key(pts)
	local key = {}
	for k, p in ipairs(pts) do
		key[k] = p[1] .. "," .. p[2]
	end
	return table.concat(key, " ")
end

-- The outline extruded from -d/2 to d/2 along z, about the node's origin;
-- def, the definition's id, keeps its triangles for the next time
function E.profile_mesh(g, pts, d, col, tint, def)
	if #pts < 3 then
		return
	end
	local hz = W(d) / 2
	local function v(p, z)
		return E.V3(W(p[1]), W(p[2]), z)
	end
	local key = points_key(pts)
	local c = tris_of[def]
	if not (c and c.key == key) then
		c = {key = key, tris = geom.triangulate(pts)}
		if def then
			tris_of[def] = c
		end
	end
	for _, t in ipairs(c.tris) do
		for _, s in ipairs({1, -1}) do
			E.tri(g, v(pts[t[1]], s * hz), v(pts[t[2]], s * hz), v(pts[t[3]], s * hz),
					E.V3(0, 0, s), col, tint)
		end
	end
	local out = geom.is_ccw(pts) and 1 or -1
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		local dx, dy = q[1] - p[1], q[2] - p[2]
		local l = geom.len(dx, dy)
		if l > 0.01 then
			-- Outward of a counter-clockwise outline is to the right
			local n = E.V3(out * dy / l, -out * dx / l, 0)
			E.tri(g, v(p, -hz), v(q, -hz), v(q, hz), n, col, tint)
			E.tri(g, v(p, -hz), v(q, hz), v(p, hz), n, col, tint)
		end
	end
end

-- The outline in the plan when it lies flat (a pitch of 90 or 270), else
-- nil
function E.profile_plan(it, pts)
	if it.pitch % 180 ~= 90 or #pts < 3 then
		return nil
	end
	local out = {}
	for k, p in ipairs(pts) do
		local x, _, z = geom.rot(p[1], p[2], 0, it.pitch, it.yaw, it.roll)
		out[k] = {it.ox + x, it.oz + z}
	end
	return out
end

-- [FP_PROFILE_WALK] An upright outline's vertical strips, {xa, xb, ymin,
-- ymax}: cut at each point's x, each the box of the outline's edges over it
-- at both its ends (an edge spans a strip whole, no point being within it),
-- so a slanted edge's strip is its box and a C's gap within one is filled;
-- the neighbours as high merged
local function strips(pts)
	local xs, seen = {}, {}
	for _, p in ipairs(pts) do
		if not seen[p[1]] then
			seen[p[1]], xs[#xs + 1] = true, p[1]
		end
	end
	table.sort(xs)
	local out = {}
	for k = 1, #xs - 1 do
		local xa, xb = xs[k], xs[k + 1]
		local lo, hi = math.huge, -math.huge
		for i = 1, #pts do
			local p, q = pts[i], pts[i % #pts + 1]
			if math.min(p[1], q[1]) <= xa and math.max(p[1], q[1]) >= xb then
				local t = (q[2] - p[2]) / (q[1] - p[1])
				local ya, yb = p[2] + t * (xa - p[1]), p[2] + t * (xb - p[1])
				lo, hi = math.min(lo, ya, yb), math.max(hi, ya, yb)
			end
		end
		local s = out[#out]
		if s and s[2] == xa and s[3] == lo and s[4] == hi then
			s[2] = xb
		elseif lo < hi then
			out[#out + 1] = {xa, xb, lo, hi}
		end
	end
	return out
end

-- Made once for all of a definition's instances, as its triangles:
-- def id -> {key, strips}
local strips_of = {}

-- The solids it is walked as, {pts (counter-clockwise), y0, y1}: lying
-- flat, its plan outline over its depth; upright (its outline's y
-- vertical), its strips over its depth. def keeps the strips.
-- simplified: turned any other way, its box; the upgrade is slicing along
-- whichever local axis is vertical
function E.profile_solids(it, pts, d, def)
	local function ccw(p)
		if geom.is_ccw(p) then
			return p
		end
		local r = {}
		for k = #p, 1, -1 do
			r[#r + 1] = p[k]
		end
		return r
	end
	if it.plan then
		return {{pts = ccw(it.plan), y0 = it.y0, y1 = it.y1}}
	end
	if #pts < 3 or it.pitch % 180 ~= 0 or it.roll % 180 ~= 0 then
		return {{pts = it.foot, y0 = it.y0, y1 = it.y1}}
	end
	local key = points_key(pts)
	local c = strips_of[def]
	if not (c and c.key == key) then
		c = {key = key, strips = strips(pts)}
		if def then
			strips_of[def] = c
		end
	end
	local out = {}
	for _, s in ipairs(c.strips) do
		local foot = {}
		for k, q in ipairs({{s[1], -d / 2}, {s[2], -d / 2}, {s[2], d / 2},
				{s[1], d / 2}}) do
			local x, _, z = geom.rot(q[1], 0, q[2], it.pitch, it.yaw, it.roll)
			foot[k] = {it.ox + x, it.oz + z}
		end
		local _, ya = geom.rot(0, s[3], 0, it.pitch, 0, it.roll)
		local _, yb = geom.rot(0, s[4], 0, it.pitch, 0, it.roll)
		out[#out + 1] = {pts = ccw(foot), y0 = it.oy + math.min(ya, yb),
				y1 = it.oy + math.max(ya, yb)}
	end
	return out
end

--
-- The outline's tool
--
local P = {typed = ""}

-- The profile edited: its instance's id, inst_data and definition
-- ([FP_TRIMS] or a trim's id, its made up place and itself)
local function target()
	local id = S.alone and S.alone.tool == "profile" and S.alone.id
	if id and S.alone.trim then
		local t = E.doc.ents[id]
		return t and id, t and E.trim_it(id), t
	end
	local it = id and E.inst_data[id]
	local e = id and E.doc.ents[id]
	if not (it and it.profile and e and E.doc.ents[e.ints.def]) then
		return nil
	end
	return id, it, E.doc.ents[e.ints.def]
end

-- Its face toward the camera, local z in mm
local function face(it, def)
	return it.trim and 0 or (S.pos.z * 1000 < it.oz and -1 or 1) * def.ints.d / 2
end

-- [FP_OUTLINE_SNAP] What a point snaps to, the client's for the session
-- and shared by every outline (the outline editor's panel): the grid (on
-- by default) and the angle step (off: the user's grid lengths went to a
-- 15 deg direction instead). The grid's mm a trim's and a profile's apart:
-- by default 1 for a trim (its sizes are a few cm), the plan's for a
-- profile
local snap = {grid = true, angle = false, deg = 15, mm = {}}

local function step(it)
	return snap.mm[it.trim and "trim" or "profile"] or (it.trim and 1 or grid_step())
end

-- What is on, for the guide
local function snaps(it)
	local on = {}
	on[#on + 1] = snap.grid and "the grid " .. step(it) .. " mm" or nil
	on[#on + 1] = snap.angle and snap.deg .. " deg" or nil
	return #on > 0 and table.concat(on, ", ") or "no snap"
end

local function world(it, def, x, y)
	return magic.Vector3(W(it.ox + x), W(it.oy + y), W(it.oz + face(it, def)))
end

-- Where the pointer is on that face, in the outline's mm; nil off it
local function cursor_local(it, def)
	local o, r = E.cursor_ray()
	if math.abs(r.z) < 1e-9 then
		return nil
	end
	local t = (W(it.oz + face(it, def)) - o.z) / r.z
	if t <= 0 then
		return nil
	end
	local x, y = (o.x + r.x * t) * 1000 - it.ox, (o.y + r.y * t) * 1000 - it.oy
	-- ([FP_TRIMS] a trim's points within 1000 mm of 0, 0, as plan.h has
	-- them; its refusal says the rest: 1000 across)
	if it.trim then
		return math.max(-1000, math.min(1000, x)), math.max(-1000, math.min(1000, y))
	end
	return x, y
end

local function screen(it, def, x, y)
	local p = E.cam3d:WorldToScreenPoint(world(it, def, x, y))
	local w, h = E.screen_size()
	return p.x * w, p.y * h
end

local function round(v)
	return math.floor(v + 0.5)
end

-- What the pointer is on (or the window's px, py): {point = k}, {edge = k,
-- x, y} (the point on it), or nil
local function hover(it, def, pts, px, py)
	local mx, my = E.world_xy(px or S.mx, py or S.my)
	local scr, best, bd = {}, nil, M.px(10)
	for k, p in ipairs(pts) do
		scr[k] = {screen(it, def, p[1], p[2])}
		local d = geom.len(scr[k][1] - mx, scr[k][2] - my)
		if d <= bd then
			best, bd = {point = k}, d
		end
	end
	if best then
		return best
	end
	bd = M.px(8)
	for k = 1, #pts do
		local a, b = scr[k], scr[k % #pts + 1]
		local _, _, t, d = geom.nearest_on_segment(mx, my, a[1], a[2], b[1], b[2])
		if d <= bd and t > 0.01 and t < 0.99 then
			local p, q = pts[k], pts[k % #pts + 1]
			best, bd = {edge = k, x = round(p[1] + (q[1] - p[1]) * t),
					y = round(p[2] + (q[2] - p[2]) * t)}, d
		end
	end
	return best
end

-- The pointer's point on the grid, Ctrl free
local function on_grid(it, def)
	local x, y = cursor_local(it, def)
	if not x then
		return nil
	end
	if S.ctrl or not snap.grid then
		return round(x), round(y)
	end
	return round(geom.snap(x, step(it))), round(geom.snap(y, step(it)))
end

-- The next point drawn from the last (or from `last`), Ctrl free: with the
-- angle step, its direction stepped and its length on the grid (1 mm with
-- the grid off), as the wall tool's; else the grid's point, or free
local function next_point(it, def, last)
	last = last or P.draw[#P.draw]
	if not snap.angle or S.ctrl then
		return on_grid(it, def)
	end
	local x, y = cursor_local(it, def)
	if not x then
		return nil
	end
	local ex, ey = geom.snap_direction(last[1], last[2], x, y, snap.deg,
			snap.grid and step(it) or 1)
	return round(ex), round(ey)
end

-- The point a typed length goes toward from `from`: the angle step's
-- direction when it is on, else with the grid on the nearest axis, else
-- (or Ctrl) the pointer's own
local function toward(it, def, from)
	local x, y = cursor_local(it, def)
	if not x or S.ctrl or not (snap.angle or snap.grid) then
		return x, y
	end
	return geom.snap_direction(from[1], from[2], x, y, snap.angle and snap.deg or 90, 1)
end

-- Whether the pointer closes the outline being drawn: on its first point,
-- or the point it would draw snapped onto it ([FP_OUTLINE_SNAP]: the grid
-- puts it there from further than 10 px)
local function closes(it, def)
	if #P.draw < 3 then
		return false
	end
	local x, y = next_point(it, def)
	if x == P.draw[1][1] and y == P.draw[1][2] then
		return true
	end
	local sx, sy = screen(it, def, P.draw[1][1], P.draw[1][2])
	local mx, my = E.world_xy(S.mx, S.my)
	return geom.len(sx - mx, sy - my) <= M.px(10)
end

local function send_points(def, pts, what, done)
	local flat = {}
	for _, p in ipairs(pts) do
		flat[#flat + 1] = round(p[1])
		flat[#flat + 1] = round(p[2])
	end
	log:info("profile: " .. what .. ", " .. #pts .. " points: " ..
			table.concat(flat, " "))
	send({{op = "set", ent = {id = def.id, lists = {pts = flat}}}}, done)
end

local function finish_drawing(def)
	local pts, p0 = P.draw, P
	P.draw, P.typed = nil, ""
	-- (refused, the drawing is back to go on with, unless the editor was
	-- left or another begun since)
	send_points(def, pts, "drawn", function(err)
		if err ~= "" and P == p0 and not P.draw then
			P.draw = pts
		end
	end)
end

-- A point drawn: on the last, nothing; on the first (a typed length's;
-- a click's is closes') the outline closed, with 3 points (else nothing)
local function add_drawn(def, x, y)
	local last, first = P.draw[#P.draw], P.draw[1]
	if not x or last and last[1] == x and last[2] == y then
		return
	end
	if first and first[1] == x and first[2] == y then
		if #P.draw >= 3 then
			finish_drawing(def)
		end
		return
	end
	P.draw[#P.draw + 1] = {x, y}
end

E.tools.profile = {
	label = "Outline",
	clear = function()
		P = {typed = ""}
	end,
	press = function()
		local _, it, def = target()
		if not it then
			return
		end
		if P.draw then
			if closes(it, def) then
				finish_drawing(def)
			else
				add_drawn(def, next_point(it, def))
			end
			return
		end
		local pts = E.profile_points(def.id)
		local h = hover(it, def, pts)
		if h and h.edge then
			table.insert(pts, h.edge + 1, {h.x, h.y})
			send_points(def, pts, "a point added")
		elseif not h then
			local x, y = on_grid(it, def)
			if x then
				P.draw, P.typed = {}, ""
				add_drawn(def, x, y)
				log:info("profile: drawing from " .. x .. " " .. y)
			end
		end
	end,
	-- A point pressed on is dragged
	drag = function()
		local _, it, def = target()
		if not it or P.draw then
			return nil
		end
		local pts = E.profile_points(def.id)
		local h = hover(it, def, pts, S.press.mx, S.press.my)
		if not (h and h.point) then
			-- Off the points a drag does nothing
			return {kind = "profile_none", update = function() end,
					finish = function() end}
		end
		P.typed = ""
		return {kind = "profile", k = h.point, x = pts[h.point][1],
				y = pts[h.point][2], prev = pts[(h.point - 2) % #pts + 1],
				next = pts[h.point % #pts + 1], update = function(d)
			local _, it2, def2 = target()
			local x, y
			if it2 then
				x, y = next_point(it2, def2, d.prev)
			end
			-- (snapped onto a neighbour: it stays where it was)
			local function on(p)
				return p[1] == x and p[2] == y
			end
			if x and not on(d.prev) and not on(d.next) then
				d.x, d.y = x, y
			end
		end, finish = function(d)
			local _, _, def2 = target()
			if def2 then
				local p2 = E.profile_points(def2.id)
				if p2[d.k] then
					p2[d.k] = {d.x, d.y}
					send_points(def2, p2, "a point moved")
				end
			end
		end}
	end,
	-- A point taken away; while drawing, the last one drawn
	right_click = function()
		local _, it, def = target()
		if not it then
			return
		end
		if P.draw then
			table.remove(P.draw)
			P.draw = #P.draw > 0 and P.draw or nil
			return
		end
		local pts = E.profile_points(def.id)
		local h = hover(it, def, pts)
		if h and h.point and #pts > 3 then
			table.remove(pts, h.point)
			send_points(def, pts, "a point taken away")
		elseif h and h.point then
			E.doc.notice("An outline has 3 points at least", "error")
		end
	end,
	-- A finger held still on a point takes it away, and while drawing the
	-- last point back, as a right click does (Kit's polygon type); else as
	-- before (the editor's M.long_press: a drawing ended, a door used)
	long_press = function()
		if not target() then
			return false
		end
		E.tools.profile.right_click()
		return true
	end,
	-- While drawing, a length typed: Enter puts the next point that far,
	-- the way the pointer gives; Enter alone closes it. While dragging a
	-- point, Enter puts it that far from the point before it, and the drag
	-- ends there.
	key = function(key)
		local _, it, def = target()
		local d = S.drag and S.drag.kind == "profile" and S.drag
		if not (it and (P.draw or d)) then
			return false
		end
		if key >= magic.KEY_0 and key <= magic.KEY_9 then
			P.typed = P.typed .. tostring(key - magic.KEY_0)
		elseif key == magic.KEY_BACKSPACE then
			P.typed = P.typed:sub(1, -2)
		elseif d and (key == magic.KEY_RETURN or key == magic.KEY_KP_ENTER) then
			local v = tonumber(P.typed)
			P.typed = ""
			local x, y = toward(it, def, d.prev)
			local l = x and geom.len(x - d.prev[1], y - d.prev[2]) or 0
			if v and v > 0 and l > 0 then
				d.x = round(d.prev[1] + (x - d.prev[1]) / l * v)
				d.y = round(d.prev[2] + (y - d.prev[2]) / l * v)
				d.finish(d)
				-- (the button's release then nothing)
				S.drag, S.press, S.swallow_up = nil, nil, true
			end
		elseif key == magic.KEY_RETURN or key == magic.KEY_KP_ENTER then
			local v = tonumber(P.typed)
			P.typed = ""
			if not v and #P.draw >= 3 then
				finish_drawing(def)
			elseif v and v > 0 then
				local last = P.draw[#P.draw]
				local x, y = toward(it, def, last)
				local l = x and geom.len(x - last[1], y - last[2]) or 0
				if l > 0 then
					add_drawn(def, round(last[1] + (x - last[1]) / l * v),
							round(last[2] + (y - last[2]) / l * v))
				end
			end
		else
			return false
		end
		return true
	end,
	escape = function()
		if P.draw then
			P.draw, P.typed = nil, ""
			return true
		end
		return false
	end,
	guide = function(g)
		local _, it, def = target()
		if not it or S.orbit then
			return
		end
		local on = snaps(it)
		-- (where a typed length goes, as toward)
		local typed = P.typed ~= "" and "Length: " .. P.typed .. " mm (Enter)" or
				"Type a length and press Enter"
		typed = typed .. ", along " .. ((S.ctrl or not (snap.grid or snap.angle)) and
				"the pointer" or snap.angle and "the angle step" or "the nearest axis")
		if P.draw then
			local last = P.draw[#P.draw]
			local x, y = next_point(it, def)
			if closes(it, def) then
				g.left = "close the outline"
			elseif x then
				g.left = "a point here, " .. mm_text(geom.len(x - last[1],
						y - last[2])) .. " on"
			end
			g.right = "click: take the last point back"
			g.note = P.typed ~= "" and typed or typed .. "; Enter alone closes it; " ..
					"Ctrl: free, else " .. on .. "; Esc: give it up"
			return
		end
		local d = S.drag and S.drag.kind == "profile" and S.drag
		if d then
			g.left = "let go: the point here, " .. mm_text(geom.len(d.x - d.prev[1],
					d.y - d.prev[2])) .. " from the one before"
			g.note = P.typed ~= "" and typed or typed .. "; Ctrl: free, else " .. on ..
					"; Esc: give it up"
			return
		end
		local h = hover(it, def, E.profile_points(def.id))
		if h and h.point then
			g.left = "drag: move this point (Ctrl: free)"
			g.right = "click: take this point away"
		elseif h and h.edge then
			g.left = "a point here"
		else
			g.left = "draw a new outline from here"
		end
		g.note = "Snapping: " .. on .. " (Ctrl: free); Esc: done"
	end,
	-- The outline on its face, its points, its edges' lengths and the grid
	-- round it; the one being drawn or dragged as it would be
	overlay = function()
		local _, it, def = target()
		if not it then
			return
		end
		local pts = E.profile_points(def.id)
		local d = S.drag and S.drag.kind == "profile" and S.drag
		if d and pts[d.k] then
			pts[d.k] = {d.x, d.y}
		end
		local x0, y0, x1, y1 = E.profile_extent(def.id)
		local g = step(it)
		-- ([FP_TRIMS] a trim's references: the face it is on, x 0, and the
		-- edge it starts at, y 0; its grid every 5 mm or more, on the snap's
		-- points)
		if it.trim then
			local ref = magic.Color(0.75, 0.75, 0.75)
			local m = math.max(x1 - x0, y1 - y0)
			debug:AddLine(world(it, def, 0, -m), world(it, def, 0, 2 * m), ref, false)
			debug:AddLine(world(it, def, -m, 0), world(it, def, 2 * m, 0), ref, false)
			g = g * math.ceil(5 / g)
		end
		local fine = magic.Color(0.55, 0.6, 0.7, 0.5)
		if snap.grid and (x1 - x0) / g + (y1 - y0) / g < 200 then
			local gx0, gx1 = geom.snap(x0, g) - 2 * g, geom.snap(x1, g) + 2 * g
			local gy0, gy1 = geom.snap(y0, g) - 2 * g, geom.snap(y1, g) + 2 * g
			for x = gx0, gx1, g do
				debug:AddLine(world(it, def, x, gy0), world(it, def, x, gy1), fine, false)
			end
			for y = gy0, gy1, g do
				debug:AddLine(world(it, def, gx0, y), world(it, def, gx1, y), fine, false)
			end
		end
		local line = magic.Color(1.0, 0.6, 0.1)
		local function cross(p, col)
			-- Some 5 pixels
			local s = (S.alone.dist or 1) * 6
			debug:AddLine(world(it, def, p[1] - s, p[2] - s),
					world(it, def, p[1] + s, p[2] + s), col, false)
			debug:AddLine(world(it, def, p[1] - s, p[2] + s),
					world(it, def, p[1] + s, p[2] - s), col, false)
		end
		local function edges(list, closed, col)
			for k = 1, closed and #list or #list - 1 do
				local p, q = list[k], list[k % #list + 1]
				debug:AddLine(world(it, def, p[1], p[2]), world(it, def, q[1], q[2]),
						col, false)
				local m = world(it, def, (p[1] + q[1]) / 2, (p[2] + q[2]) / 2)
				world_label(m.x * 1000, m.y * 1000, m.z * 1000,
						mm_text(geom.len(q[1] - p[1], q[2] - p[2])))
			end
			for _, p in ipairs(list) do
				cross(p, col)
			end
		end
		if P.draw then
			local list = {}
			for k, p in ipairs(P.draw) do
				list[k] = p
			end
			local x, y = next_point(it, def)
			if x and not closes(it, def) then
				list[#list + 1] = {x, y}
			end
			edges(pts, true, fine)
			edges(list, closes(it, def), magic.Color(0.2, 1, 0.3))
		else
			edges(pts, true, line)
		end
	end,
}

-- The profile's lines in its properties panel: its size, and the way in
-- to its outline
function M.profile_props(props, id)
	local def = E.doc.ents[E.doc.ents[id].ints.def]
	panel.label(props, string.format("Outline %d x %d mm, %d points",
			def.ints.w, def.ints.h, math.floor(#def.lists.pts / 2)))
	if E.doc.can("edit") then
		panel.button(props, "Edit outline", function() M.edit_profile(id) end)
	end
end

-- [FP_OUTLINE_SNAP] The outline editor's panel, the only one while an
-- outline is edited (editor.lua's build_props; the palette hidden): what
-- it is, how to edit it, what a point snaps to, the way out
function M.outline_props(props)
	local _, it, def = target()
	if not it then
		return
	end
	local kind = it.trim and "trim" or "profile"
	panel.label(props, it.trim and "Outline of " .. (def.strs.name ~= "" and def.strs.name or
			"Trim " .. def.id) or
			"Outline of profile " .. S.alone.id, magic.Color(1.0, 0.75, 0.3))
	-- (a trim's w and h are its depth and width: x out from the face)
	panel.label(props, string.format(it.trim and "%d x %d mm (wide x deep), %d points"
			or "%d x %d mm, %d points", it.trim and def.ints.h or def.ints.w,
			it.trim and def.ints.w or def.ints.h, math.floor(#def.lists.pts / 2)))
	panel.label(props, "Drag a point; click an edge: a point there;")
	panel.label(props, (S.touch and "hold" or "right click") ..
			" a point: take it away; click")
	panel.label(props, "off it: a new outline, lengths typed + Enter")
	if it.trim then
		panel.label(props, "Grey: the face it is on (x 0) and the edge")
		panel.label(props, "it starts at (y 0: the floor, the ceiling")
		panel.label(props, "or the opening)")
	end
	panel.check(props, "Snap to grid", snap.grid, function()
		snap.grid = not snap.grid
		refresh_panels()
	end)
	-- (a trim's to 1000: its points are within 1000 of 0, 0; the field
	-- then shows what is used, rounded or bounded)
	panel.field(props, "Grid mm", step(it), function(t)
		local v = tonumber(t)
		if v then
			snap.mm[kind] = math.max(1, math.min(it.trim and 1000 or 10000,
					math.floor(v + 0.5)))
		end
		refresh_panels()
	end)
	panel.check(props, "Snap to angle", snap.angle, function()
		snap.angle = not snap.angle
		refresh_panels()
	end)
	panel.field(props, "Angle step deg", snap.deg, function(t)
		local v = tonumber(t)
		if v and v >= 0.1 and v <= 180 then
			snap.deg = v
		end
	end)
	panel.button(props, "Done (Esc)", function() M.leave_alone() end)
end

function M.edit_profile(id)
	E.set_tool("profile")
	M.enter_alone(id)
	if S.alone then
		-- Facing its outline
		S.yaw, S.pitch = 0, 0
	end
	refresh_panels()
end

-- For a check: "event fp_profile", the selected profile's outline (or the
-- trim's whose outline is edited), the tool's state, the properties
-- panel's texts ("a|b|...", "-" hidden), whether the palette is shown,
-- the points drawn so far ("x y
-- ..."), and each point's place
-- on the screen (x,y window pixels) and the last drawn one's; "event
-- fp_profile edit", the first profile selected and its outline edited
-- first
magic.SubscribeToEvent("command_seq:fp_profile", function(_, ev)
	if ev:GetString("Param") == "edit" then
		for _, i in ipairs(E.doc.of_type("instance")) do
			local idef = E.doc.ents[i.ints.def]
			if idef and idef.ints.kind == KIND.profile then
				S.sel, S.primary = {[i.id] = "instance"}, i.id
				M.edit_profile(i.id)
				break
			end
		end
	end
	local tid = S.alone and S.alone.trim and S.alone.id
	local e = E.doc.ents[tid or S.primary or 0]
	local def = e and (tid and e or e.type == "instance" and E.doc.ents[e.ints.def])
	if not def or def.ints.kind ~= (tid and KIND.trim or KIND.profile) then
		log:info("fp_profile: none")
		return
	end
	local _, it = target()
	local scr = {}
	local r = E.world_rect or {0, 0}
	if it then
		for _, p in ipairs(E.profile_points(def.id)) do
			local sx, sy = screen(it, def, p[1], p[2])
			scr[#scr + 1] = round(sx + r[1]) .. "," .. round(sy + r[2])
		end
	end
	local last, dpts = "-", {}
	for _, p in ipairs(P.draw or {}) do
		dpts[#dpts + 1] = p[1] .. " " .. p[2]
	end
	if it and P.draw then
		local p = P.draw[#P.draw]
		local sx, sy = screen(it, def, p[1], p[2])
		last = round(sx + r[1]) .. "," .. round(sy + r[2])
	end
	local texts = {}
	local function walk(el)
		if el.visible then
			if el:GetTypeName() == "Text" then
				texts[#texts + 1] = el.text
			end
			for k = 0, el:GetNumChildren() - 1 do
				walk(el:GetChild(k))
			end
		end
	end
	if M.props_win then
		walk(M.props_win)
	end
	local ii = not tid and E.inst_data[e.id]
	-- Its plan view caps drawn now, which in 3D must be none: its box at
	-- the cut stood out of its outline
	local caps = 0
	for _, n in ipairs(E.inst_caps and E.inst_caps[e.id] or {}) do
		caps = caps + (n.enabled and 1 or 0)
	end
	log:info(string.format("fp_profile: %d def %d pts %s; w %d h %d d %d; tool %s; "
			.. "%s; drawn %d; dpts %s; last %s; solids %d; caps drawn %d; palette %s; "
			.. "panel %s; screen %s",
			e.id, def.id, table.concat(def.lists.pts, " "), def.ints.w or 0,
			def.ints.h or 0, def.ints.d or 0,
			tostring(S.tool), S.alone and "alone" or "plan",
			P.draw and #P.draw or 0, table.concat(dpts, " "), last, ii and #E.profile_solids(ii,
			E.profile_points(def.id), def.ints.d, def.id) or 0, caps,
			M.palette_win and M.palette_win.visible and "shown" or "hidden",
			#texts > 0 and table.concat(texts, "|") or "-", table.concat(scr, " ")))
end)
end
-- vim: set noet ts=4 sw=4:
