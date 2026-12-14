-- Buildat: apps/floorplanner/main/client_lua/geom.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- The plan's 2D geometry, in millimetres, knowing neither Urho3D nor the
-- network: wall outlines with their joins, triangulation, and the small
-- vector helpers the editor picks with. Plan coordinates are (x, z), which
-- are the world's X and Z; seen from above, +X is right and +Z is up, so
-- "left" of a direction is its counter-clockwise side. The self-checks at
-- the end run every time the file loads.
local M = {}

-- Below this the mitre point runs off; the join is capped flat instead
M.MITRE_LIMIT = 4

local function len(x, z)
	return math.sqrt(x * x + z * z)
end
M.len = len

local function cross(ax, az, bx, bz)
	return ax * bz - az * bx
end

-- How far a wall's two faces are from its a->b line: (left, right)
-- justify 3 is custom (user, 2026-10-02): the wall's middle `shift` mm
-- to the left of the line, or to its right where negative, by any amount:
-- past half the thickness the line is off the wall, a face's distance
-- negative
function M.offsets(thickness, justify, shift)
	if justify == 1 then
		return thickness, 0
	elseif justify == 2 then
		return 0, thickness
	elseif justify == 3 then
		local s = shift or 0
		return thickness / 2 + s, thickness / 2 - s
	end
	return thickness / 2, thickness / 2
end

-- [FP_STRUCT_WALLS] A wall type's thickness, mm: its core and its layers
-- (lists.layers: side, kind, thickness in micrometres, insulation, c/c,
-- stud H each); a slab type's (kind 11) its layers' ([FP_STRUCT_SLABS])
function M.type_thickness(def)
	local t, l = def.ints.kind == 10 and def.ints.core_w or 0, def.lists.layers or {}
	for i = 3, #l, 6 do
		t = t + l[i] / 1000
	end
	return t
end
-- A wall's (its entity): its structure's when it has one (ents: the
-- document's), else its own (main.cpp's Plan::wall_thickness)
function M.wall_thickness(ents, e)
	local d = ents[e.ints.structure or 0]
	return d and d.ints.kind == 10 and M.type_thickness(d) or e.ints.thickness
end

-- Where lines p + s*u and q + t*v meet, or nil when parallel
local function intersect(px, pz, ux, uz, qx, qz, vx, vz)
	local d = cross(ux, uz, vx, vz)
	if math.abs(d) < 1e-9 then
		return nil
	end
	local s = cross(qx - px, qz - pz, vx, vz) / d
	return px + ux * s, pz + uz * s
end

-- walls: {id = {ax, az, bx, bz, thickness, justify, group}}, the ends
-- already looked up. Walls join only within one group (standing and
-- hanging walls never do) and only where they share a node:
-- a_node and b_node are the ids that say so.
-- Returns {id = {pts = {{x, z}, ...}, sides = {"right"|"left"|"core", ...}}}:
-- the outline counter-clockwise, sides[i] naming the face from pts[i] to
-- pts[i + 1].
-- How far, in mm, a wall's end keeps off another's face it would touch
-- (wall_outlines): enough for the depth buffer to tell them apart
M.WALL_KEEP_OFF = 3

function M.wall_outlines(walls)
	-- Every end at every node, per group
	local at = {}
	for id, w in pairs(walls) do
		local l = len(w.bx - w.ax, w.bz - w.az)
		if l > 0 then
			local ux, uz = (w.bx - w.ax) / l, (w.bz - w.az) / l
			local lo, ro = M.offsets(w.thickness, w.justify, w.shift)
			for _, e in ipairs({"a", "b"}) do
				local key = (w.group or 0) .. ":" .. w[e .. "_node"]
				at[key] = at[key] or {}
				local end_ = {id = id, e = e, x = w[e .. "x"], z = w[e .. "z"]}
				if e == "a" then
					end_.ux, end_.uz = ux, uz
					-- Seen leaving the node, left is the ccw side
					end_.ccw_off, end_.cw_off = lo, ro
				else
					end_.ux, end_.uz = -ux, -uz
					end_.ccw_off, end_.cw_off = ro, lo
				end
				table.insert(at[key], end_)
			end
		end
	end

	-- Each end's two corner points: ccw_pt on its ccw face, cw_pt on its
	-- cw face, and the node itself where three or more meet, which fills
	-- the hole a T or an X leaves in the middle
	local corners = {}
	for _, ends in pairs(at) do
		for _, en in ipairs(ends) do
			en.angle = math.atan2(en.uz, en.ux)
			-- A flat cap until a neighbour says otherwise
			en.ccw_pt = {en.x - en.uz * en.ccw_off, en.z + en.ux * en.ccw_off}
			en.cw_pt = {en.x + en.uz * en.cw_off, en.z - en.ux * en.cw_off}
		end
		table.sort(ends, function(p, q) return p.angle < q.angle end)
		local n = #ends
		if n >= 2 then
			for i = 1, n do
				local p = ends[i]
				local q = ends[i % n + 1]
				-- p's ccw face meets q's cw face
				local px, pz = p.x - p.uz * p.ccw_off, p.z + p.ux * p.ccw_off
				local qx, qz = q.x + q.uz * q.cw_off, q.z - q.ux * q.cw_off
				local ix, iz = intersect(px, pz, p.ux, p.uz, qx, qz, q.ux, q.uz)
				local limit = M.MITRE_LIMIT *
						math.max(p.ccw_off, q.cw_off, 1)
				if ix and len(ix - p.x, iz - p.z) <= limit then
					p.ccw_pt = {ix, iz}
					q.cw_pt = {ix, iz}
				end
			end
		end
		-- **A wall's end that would touch another's face at the node keeps
		-- off it** (user): where a wall is justified to one side, its face
		-- on that side runs through the node, and a wall joined there from
		-- its other side filled the T's hole right up to that face -- a
		-- line of its material on it. An end with both faces off the node,
		-- whose corners are further along it than the node, takes its node
		-- point WALL_KEEP_OFF back into itself; what that leaves is inside
		-- the walls.
		local face_through = false
		for _, en in ipairs(ends) do
			if en.ccw_off == 0 or en.cw_off == 0 then
				face_through = true
			end
		end
		for _, en in ipairs(ends) do
			local mid = n >= 3 and {en.x, en.z} or nil
			if mid and face_through and en.ccw_off > 0 and en.cw_off > 0 then
				local function along(p)
					return (p[1] - en.x) * en.ux + (p[2] - en.z) * en.uz
				end
				local k = M.WALL_KEEP_OFF
				if along(en.ccw_pt) > k and along(en.cw_pt) > k then
					mid = {en.x + en.ux * k, en.z + en.uz * k}
				end
			end
			corners[en.id] = corners[en.id] or {}
			corners[en.id][en.e] = {ccw = en.ccw_pt, cw = en.cw_pt, mid = mid}
		end
	end

	local out = {}
	for id, w in pairs(walls) do
		local c = corners[id]
		if c and c.a and c.b then
			-- At a, ccw is left and cw is right; at b the other way round
			local pts, sides = {}, {}
			local function add(p, side)
				pts[#pts + 1] = p
				sides[#sides + 1] = side
			end
			add(c.a.cw, "right")
			add(c.b.ccw, "core")
			if c.b.mid then
				add(c.b.mid, "core")
			end
			add(c.b.cw, "left")
			add(c.a.ccw, "core")
			if c.a.mid then
				add(c.a.mid, "core")
			end
			out[id] = {pts = pts, sides = sides}
		end
	end
	return out
end

-- Twice the signed area; positive when counter-clockwise
local function area2(pts)
	local a = 0
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		a = a + cross(p[1], p[2], q[1], q[2])
	end
	return a
end

function M.area(pts)
	return math.abs(area2(pts)) / 2
end

-- Ear clipping. Returns triangles as index triples into pts, each
-- counter-clockwise; nothing for a degenerate polygon.
-- simplified: O(n^3), which is nothing for a wall and fine for a room;
-- a polygon of thousands of corners would want a better one.
function M.triangulate(pts)
	-- **A corner given twice is one corner** (user, a wall's top half
	-- missing): it has no area and no ear, and the fallback below took a
	-- real corner out with the half of the polygon it made
	local idx = {}
	for i = 1, #pts do
		local q = pts[idx[#idx] or #pts]
		if math.abs(pts[i][1] - q[1]) > 0.01 or math.abs(pts[i][2] - q[2]) > 0.01 then
			idx[#idx + 1] = i
		end
	end
	if area2(pts) < 0 then
		local r = {}
		for i = #idx, 1, -1 do
			r[#r + 1] = idx[i]
		end
		idx = r
	end
	local tris = {}
	local guard = 0
	while #idx > 3 and guard < 10000 do
		guard = guard + 1
		local found = false
		for i = 1, #idx do
			local ia, ib, ic = idx[(i - 2) % #idx + 1], idx[i], idx[i % #idx + 1]
			local a, b, c = pts[ia], pts[ib], pts[ic]
			local convex = cross(b[1] - a[1], b[2] - a[2],
					c[1] - b[1], c[2] - b[2]) > 1e-9
			if convex then
				local inside = false
				for _, j in ipairs(idx) do
					if j ~= ia and j ~= ib and j ~= ic then
						local p = pts[j]
						if cross(b[1] - a[1], b[2] - a[2], p[1] - a[1], p[2] - a[2]) >= 0 and
								cross(c[1] - b[1], c[2] - b[2], p[1] - b[1], p[2] - b[2]) >= 0 and
								cross(a[1] - c[1], a[2] - c[2], p[1] - c[1], p[2] - c[2]) >= 0 then
							inside = true
							break
						end
					end
				end
				if not inside then
					tris[#tris + 1] = {ia, ib, ic}
					table.remove(idx, i)
					found = true
					break
				end
			end
		end
		if not found then
			-- Collinear leftovers: drop the flattest corner and go on
			local flat, best = 1, math.huge
			for i = 1, #idx do
				local a = pts[idx[(i - 2) % #idx + 1]]
				local b, c = pts[idx[i]], pts[idx[i % #idx + 1]]
				local k = math.abs(cross(b[1] - a[1], b[2] - a[2],
						c[1] - b[1], c[2] - b[2]))
				if k < best then
					flat, best = i, k
				end
			end
			table.remove(idx, flat)
		end
	end
	if #idx == 3 and area2({pts[idx[1]], pts[idx[2]], pts[idx[3]]}) > 1e-9 then
		tris[#tris + 1] = {idx[1], idx[2], idx[3]}
	end
	return tris
end

-- The point on segment a-b nearest to p, its parameter t in 0..1 and the
-- distance to it
function M.nearest_on_segment(px, pz, ax, az, bx, bz)
	local dx, dz = bx - ax, bz - az
	local l2 = dx * dx + dz * dz
	local t = 0
	if l2 > 0 then
		t = math.max(0, math.min(1, ((px - ax) * dx + (pz - az) * dz) / l2))
	end
	local x, z = ax + dx * t, az + dz * t
	return x, z, t, len(px - x, pz - z)
end

function M.point_in_polygon(px, pz, pts)
	local inside = false
	local j = #pts
	for i = 1, #pts do
		local a, b = pts[i], pts[j]
		if (a[2] > pz) ~= (b[2] > pz) and
				px < (b[1] - a[1]) * (pz - a[2]) / (b[2] - a[2]) + a[1] then
			inside = not inside
		end
		j = i
	end
	return inside
end

-- The polygon with each edge moved inward: offsets[i] for the edge from
-- pts[i] to pts[i + 1]. pts counter-clockwise; inward is then left.
function M.inset(pts, offsets)
	local n = #pts
	local lines = {}
	for i = 1, n do
		local p, q = pts[i], pts[i % n + 1]
		local l = len(q[1] - p[1], q[2] - p[2])
		local ux, uz = 0, 0
		if l > 0 then
			ux, uz = (q[1] - p[1]) / l, (q[2] - p[2]) / l
		end
		local o = offsets[i] or 0
		lines[i] = {x = p[1] - uz * o, z = p[2] + ux * o, ux = ux, uz = uz}
	end
	local out = {}
	for i = 1, n do
		local a, b = lines[(i - 2) % n + 1], lines[i]
		local x, z = intersect(a.x, a.z, a.ux, a.uz, b.x, b.z, b.ux, b.uz)
		out[i] = x and {x, z} or {b.x, b.z}
	end
	return out
end

function M.is_ccw(pts)
	return area2(pts) > 0
end

function M.centroid(pts)
	local a, cx, cz = 0, 0, 0
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		local c = cross(p[1], p[2], q[1], q[2])
		a = a + c
		cx = cx + (p[1] + q[1]) * c
		cz = cz + (p[2] + q[2]) * c
	end
	if math.abs(a) < 1e-9 then
		return pts[1][1], pts[1][2]
	end
	return cx / (3 * a), cz / (3 * a)
end

-- The polygon clipped to the side of a line where nx * x + nz * z <= d.
-- labels[i] names the edge from pts[i]; an edge the clip makes is named
-- `cut`. Returns the points and their labels.
function M.clip(pts, labels, nx, nz, d, cut)
	local op, ol = {}, {}
	local n = #pts
	for i = 1, n do
		local p, q = pts[i], pts[i % n + 1]
		local dp = nx * p[1] + nz * p[2] - d
		local dq = nx * q[1] + nz * q[2] - d
		local function crossing()
			local t = dp / (dp - dq)
			return {p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t}
		end
		if dp <= 0 then
			op[#op + 1], ol[#ol + 1] = p, labels[i]
			if dq > 0 then
				op[#op + 1], ol[#ol + 1] = crossing(), cut
			end
		elseif dq <= 0 then
			op[#op + 1], ol[#ol + 1] = crossing(), labels[i]
		end
	end
	return op, ol
end

-- Where a ray from (ox, oz) along (ux, uz) crosses segment a-b: the ray's
-- parameter, or nil
function M.ray_segment(ox, oz, ux, uz, ax, az, bx, bz)
	local ex, ez = bx - ax, bz - az
	local d = cross(ux, uz, ex, ez)
	if math.abs(d) < 1e-9 then
		return nil
	end
	local t = cross(ax - ox, az - oz, ex, ez) / d
	local s = cross(ax - ox, az - oz, ux, uz) / d
	if t < 0 or s < 0 or s > 1 then
		return nil
	end
	return t
end

-- Urho3D's Quaternion(pitch, yaw, roll) on a vector, in degrees: roll about
-- Z first, then pitch about X, then yaw about Y
function M.rot(x, y, z, pitch, yaw, roll)
	local c, s = math.cos(math.rad(roll)), math.sin(math.rad(roll))
	x, y = x * c - y * s, x * s + y * c
	c, s = math.cos(math.rad(pitch)), math.sin(math.rad(pitch))
	y, z = y * c - z * s, y * s + z * c
	c, s = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
	x, z = x * c + z * s, -x * s + z * c
	return x, y, z
end

function M.unrot(x, y, z, pitch, yaw, roll)
	local c, s = math.cos(math.rad(-yaw)), math.sin(math.rad(-yaw))
	x, z = x * c + z * s, -x * s + z * c
	c, s = math.cos(math.rad(-pitch)), math.sin(math.rad(-pitch))
	y, z = y * c - z * s, y * s + z * c
	c, s = math.cos(math.rad(-roll)), math.sin(math.rad(-roll))
	x, y = x * c - y * s, x * s + y * c
	return x, y, z
end

function M.snap(v, step)
	return math.floor(v / step + 0.5) * step
end

-- The end point of a segment drawn from (ax, az) towards (px, pz), with its
-- angle snapped to multiples of step_deg (nil: free) and its length -- the
-- cursor's distance along that angle -- to multiples of len_step
function M.snap_direction(ax, az, px, pz, step_deg, len_step)
	local dx, dz = px - ax, pz - az
	if len(dx, dz) == 0 then
		return ax, az
	end
	local ang = math.atan2(dz, dx)
	if step_deg then
		local s = math.rad(step_deg)
		ang = math.floor(ang / s + 0.5) * s
	end
	local c, s = math.cos(ang), math.sin(ang)
	local l = math.max(len_step, M.snap(dx * c + dz * s, len_step))
	return ax + c * l, az + s * l
end

-- The walker, a cylinder of radius r standing at (x, z) with its feet at
-- `feet`, among solids {pts (counter-clockwise), y0, y1, floor}: pushed out
-- of what it would be in, then standing on the highest one under its
-- footprint that it can step onto (at most `step` up). A floor is only
-- stood on, never in the way. ground: the level with nothing on it, the
-- world's ground (0 when omitted). Returns x, z and the new feet.
-- simplified: it steps down at once rather than falling
function M.walk(list, x, z, feet, r, step, head, ground)
	-- The nearest point of a solid's outline, its distance, and whether
	-- (x, z) is inside it
	local function nearest(pts)
		local bd, bx, bz = math.huge, 0, 0
		for i = 1, #pts do
			local p, q = pts[i], pts[i % #pts + 1]
			local nx, nz, _, d = M.nearest_on_segment(x, z, p[1], p[2], q[1], q[2])
			if d < bd then
				bd, bx, bz = d, nx, nz
			end
		end
		return bx, bz, bd, M.point_in_polygon(x, z, pts)
	end
	for _ = 1, 4 do
		for _, sd in ipairs(list) do
			if not sd.floor and sd.y1 > feet + step and sd.y0 < feet + head then
				local bx, bz, bd, inside = nearest(sd.pts)
				if inside or bd < r then
					local dx, dz = x - bx, z - bz
					local l = math.max(len(dx, dz), 1e-6)
					if inside then
						dx, dz = -dx, -dz
					end
					x, z = bx + dx / l * r, bz + dz / l * r
				end
			end
		end
	end
	-- Under the whole footprint, not its middle: a stair's tread is
	-- narrower than the body, whose edge meets the riser after next before
	-- its middle is over the next
	ground = ground or 0
	for _, sd in ipairs(list) do
		if sd.y1 <= feet + step and sd.y1 > ground then
			local _, _, bd, inside = nearest(sd.pts)
			if inside or bd < r then
				ground = sd.y1
			end
		end
	end
	return x, z, ground
end

-- Stairs w wide, rising h over their depth d along +Z in n steps, as one
-- box a step, solid down to the bottom, about the stairs' middle:
-- {{x0, y0, z0, x1, y1, z1}, ...}
function M.stair_steps(w, h, d, n)
	local out = {}
	for k = 0, n - 1 do
		out[#out + 1] = {-w / 2, -h / 2, -d / 2 + k * d / n,
				w / 2, -h / 2 + (k + 1) * h / n, -d / 2 + (k + 1) * d / n}
	end
	return out
end

-- [FP_FURNITURE_PARAM] **A furniture piece** (a definition's piece) as
-- boxes filling w x h x d, its back at -z, about its middle, as
-- stair_steps': {{x0, y0, z0, x1, y1, z1, hidden}, ...}; hidden ones are
-- left out of the plan view's symbol (under a top). Fixed parts (a top's
-- thickness, a leg) in mm, kept within the piece.
-- simplified: boxes only, no cylinders or params past the size; the
-- upgrade is a field a piece where a look needs one
M.FURNITURE = {"sofa", "table", "chair", "bed", "wardrobe", "shelf", "desk",
	"kitchen counter", "WC", "bath"}
-- A new piece's w, h, d, mm
M.FURNITURE_SIZE = {{2000, 850, 900}, {1600, 740, 900}, {450, 900, 500},
	{1600, 900, 2100}, {1000, 2100, 600}, {800, 1800, 300}, {1400, 740, 700},
	{2400, 900, 600}, {380, 800, 650}, {1700, 600, 750}}
function M.furniture(piece, w, h, d)
	local out = {}
	-- from the min corner, mm
	local function b(x0, y0, z0, x1, y1, z1, hidden)
		out[#out + 1] = {x0 - w / 2, y0 - h / 2, z0 - d / 2, x1 - w / 2,
				y1 - h / 2, z1 - d / 2, hidden}
	end
	local function legs(y1, s)
		s = math.min(s, w / 3, d / 3)
		for _, x in ipairs({0, w - s}) do
			for _, z in ipairs({0, d - s}) do
				b(x, 0, z, x + s, y1, z + s, true)
			end
		end
	end
	local t = math.min(40, h / 4) -- a top's or a board's
	if piece == 0 then -- sofa: seat, back, arms
		local a, k = math.min(180, w / 5), math.min(200, d / 3)
		b(a, 0, k, w - a, 0.5 * h, d)
		b(0, 0, 0, w, h, k)
		b(0, 0, k, a, 0.7 * h, d)
		b(w - a, 0, k, w, 0.7 * h, d)
	elseif piece == 1 then -- table
		b(0, h - t, 0, w, h, d)
		legs(h - t, 70)
	elseif piece == 2 then -- chair: seat at half its height, back
		local s, k = 0.5 * h, math.min(50, d / 4)
		b(0, s - t, 0, w, s, d)
		b(0, s, 0, w, h, k)
		legs(s - t, 40)
	elseif piece == 3 then -- bed: headboard, mattress, pillow
		local k, m = math.min(60, d / 10), 0.55 * h
		b(0, 0, 0, w, h, k)
		b(0, 0, k, w, m, d)
		b(0.1 * w, m, k + 0.03 * d, 0.9 * w, m + math.min(120, h - m), k + 0.2 * d)
	elseif piece == 4 then -- wardrobe: body, two doors
		local f = math.min(20, d / 5)
		b(0, 0, 0, w, h, d - f)
		b(0, 0, d - f, w / 2 - 5, h, d)
		b(w / 2 + 5, 0, d - f, w, h, d)
	elseif piece == 5 then -- shelf: sides, back, boards
		local s = math.min(20, w / 5)
		b(0, 0, 0, s, h, d)
		b(w - s, 0, 0, w, h, d)
		b(s, 0, 0, w - s, h, math.min(10, d / 5), true)
		local n = math.max(1, math.floor(h / 350))
		for k = 0, n do
			local y = k * (h - s) / n
			b(s, y, 0, w - s, y + s, d, true)
		end
	elseif piece == 6 then -- desk: top on two sides
		local s = math.min(25, w / 5)
		b(0, h - t, 0, w, h, d)
		b(0, 0, 0, s, h - t, d, true)
		b(w - s, 0, 0, w, h - t, d, true)
	elseif piece == 7 then -- kitchen counter: plinth, cabinets, top
		local p = math.min(100, h / 4)
		b(0, 0, 0, w, p, d - 50, true)
		b(0, p, 0, w, h - t, d - 20, true)
		b(0, h - t, 0, w, h, d)
	elseif piece == 8 then -- WC: tank behind, bowl
		local k = 0.3 * d
		b(0, 0.5 * h, 0, w, h, k)
		b(0.1 * w, 0, k * 0.5, 0.9 * w, 0.5 * h, d)
	else -- bath: bottom and four sides around the tub
		local s = math.min(70, w / 5, d / 5)
		b(0, 0, 0, w, 0.25 * h, d, true)
		b(0, 0, 0, s, h, d)
		b(w - s, 0, 0, w, h, d)
		b(s, 0, 0, w - s, h, s)
		b(s, 0, d - s, w - s, h, d)
	end
	return out
end

-- [FP_CURTAIN] **A curtain's cloth**, from its definition's fields and its
-- drape (0 closed, 1 slid open, 2 tied back), in its own frame: x across
-- -w/2..w/2, y up from its bottom 0..h, z its depth. Each half is a wave
-- along the cloth from its side, d/2 either way, so it stays in its box.
-- simplified: at most CURTAIN_COLS points a half (8 a wave), and 8 rows
-- over a tied-back curtain's drape; the upgrade is more where it is seen
-- from near
M.CURTAIN_COLS = 128
function M.curtain(ints, drape)
	local w, h = ints.w, ints.h
	return {w = w, h = h, d = ints.d, wave = ints.wave, drape = drape,
		-- each side's width open, and the tie's height
		stack = math.min(ints.stack > 0 and ints.stack or 0.15 * w, w / 2),
		tie = math.min(ints.tie > 0 and ints.tie or h / 3, h),
		cols = math.max(2, math.min(M.CURTAIN_COLS,
				math.ceil(w / 2 / ints.wave * 8)))}
end
-- The heights its rows are at: its bottom and top, and a tied-back one's
-- tie and drape
function M.curtain_heights(c)
	local ys = {0}
	local function add(y)
		if y > ys[#ys] then
			ys[#ys + 1] = y
		end
	end
	if c.drape == 2 then
		for r = 0, 7 do
			add(c.tie + (c.h - c.tie) * r / 8)
		end
	end
	add(c.h)
	return ys
end
-- One half's (side -1 left, 1 right) line across at height y, from its
-- side in: {{x, z}, ...}. Open, the half is pressed into its stack; tied
-- back it spreads again above the tie, its inner edge falling from the
-- top's middle and sweeping out to the tie
-- How much of a half's width its cloth spans at height y (1 closed); its
-- widest at its top (y over it its top's: a pick's point a hair above it)
function M.curtain_k(c, y)
	y = math.min(y, c.h)
	local k = 1
	if c.drape ~= 0 then
		k = c.stack / (c.w / 2)
		if c.drape == 2 and y > c.tie then
			local t = (y - c.tie) / (c.h - c.tie)
			k = k + (1 - k) * (1 - (1 - t) ^ 2)
		end
	end
	return k
end
-- Whether the cloth is at x across (about its middle) and y up from its
-- bottom: not in an open one's gap
function M.curtain_cloth_at(c, x, y)
	return math.abs(x) >= c.w / 2 * (1 - M.curtain_k(c, y))
end
function M.curtain_line(c, y, side)
	local k = M.curtain_k(c, y)
	local out = {}
	for j = 0, c.cols do
		local s = j / c.cols * c.w / 2
		out[j + 1] = {side * (c.w / 2 - s * k),
				c.d / 2 * math.sin(2 * math.pi * s / c.wave)}
	end
	return out
end

-- [FP_CURTAIN] **A curtain's rail off the walls** (user, 2026-12-05: to a
-- wall's surface; a wall's snap is its centreline): the rail is cut where
-- it crosses the walls' outlines' (polys, {{x, z}, ...} each) edges, each
-- piece in the walls, on a face or out. An end in the walls moves along
-- the rail to where it leaves them (outlines meeting at a mitre are one);
-- a rail in or on the walls all along moves out of them on side s (1 left
-- of 0 to 1, -1 right) into the first gap the cloth's depth d fits in, d/2
-- past its wall, and then its ends off any wall they are in.
-- simplified: a rail along a face and past the wall's end stays half in
-- it; the way out is looked for from the rail's middle only, so one along
-- a wall with a T's stem at its middle on side s moves past the stem's end
-- (the upgrade: the nearest face along the whole rail)
function M.rail_off_walls(x0, z0, x1, z1, polys, s, d)
	local function in_any(x, z)
		for _, pts in ipairs(polys) do
			if M.point_in_polygon(x, z, pts) then
				return true
			end
		end
	end
	-- 2 in an outline, 1 on an edge (half a mm), 0 out. An edge with wall
	-- a mm to both sides of it (outlines meeting at a mitre, a T or a split)
	-- is in
	local function at(x, z)
		local on, seam = false, false
		for _, pts in ipairs(polys) do
			for i = 1, #pts do
				local a, b = pts[i], pts[i % #pts + 1]
				local _, _, _, dist = M.nearest_on_segment(x, z, a[1], a[2], b[1], b[2])
				if dist < 0.5 then
					local ex, ez = b[1] - a[1], b[2] - a[2]
					local l = len(ex, ez)
					if l > 0 and in_any(x - ez / l, z + ex / l) and
							in_any(x + ez / l, z - ex / l) then
						seam = true
					else
						on = true
					end
				end
			end
		end
		return on and 1 or (seam or in_any(x, z)) and 2 or 0
	end
	-- The ray from p along v cut where it crosses an edge (crossings within
	-- 0.01 mm of its ends or each other one), up to tmax (v's lengths; nil:
	-- 100 mm past the last edge): its pieces' starts ts, ends ts[i + 1], and
	-- what each is in, at(its middle)
	local function pieces(px, pz, vx, vz, tmax)
		local l, cut = len(vx, vz), {}
		for _, pts in ipairs(polys) do
			for i = 1, #pts do
				local a, b = pts[i], pts[i % #pts + 1]
				local ex, ez = b[1] - a[1], b[2] - a[2]
				local den = vx * ez - vz * ex
				if math.abs(den) > 1e-9 * l * len(ex, ez) then
					local t = ((a[1] - px) * ez - (a[2] - pz) * ex) / den
					local u = ((a[1] - px) * vz - (a[2] - pz) * vx) / den
					if u >= 0 and u <= 1 and t * l > 0.01 and
							(not tmax or (tmax - t) * l > 0.01) then
						cut[#cut + 1] = t
					end
				end
			end
		end
		table.sort(cut)
		local ts, k = {0}, {}
		for _, t in ipairs(cut) do
			if (t - ts[#ts]) * l > 0.01 then
				ts[#ts + 1] = t
			end
		end
		ts[#ts + 1] = tmax or ts[#ts] + 100 / l
		for i = 1, #ts - 1 do
			local t = (ts[i] + ts[i + 1]) / 2
			k[i] = at(px + vx * t, pz + vz * t)
		end
		return ts, k
	end
	-- Its ends off the walls they are in; nil if it is in or on them all
	-- along
	local function trim(x0, z0, x1, z1)
		local dx, dz = x1 - x0, z1 - z0
		local ts, k = pieces(x0, z0, dx, dz, 1)
		local i, j = 1, #k
		while k[i] == 2 do
			i = i + 1
		end
		while k[j] == 2 do
			j = j - 1
		end
		for m = i, j do
			if k[m] == 0 then
				local a, b = ts[i], ts[j + 1]
				return {x0 + dx * a, z0 + dz * a, x0 + dx * b, z0 + dz * b}
			end
		end
	end
	local dx, dz = x1 - x0, z1 - z0
	local l = len(dx, dz)
	if not (l >= 1) then
		return x0, z0, x1, z1
	end
	local r = trim(x0, z0, x1, z1)
	if not r then
		local nx, nz = -dz / l * s, dx / l * s
		local ts, k = pieces((x0 + x1) / 2, (z0 + z1) / 2, nx, nz)
		local o = d / 2
		-- the first gap the cloth fits in (the last piece is past them all)
		for i = 1, #k do
			if k[i] < 2 and (i == #k or ts[i + 1] - ts[i] >= d) then
				o = ts[i] + d / 2
				break
			end
		end
		local a, b, c, e = x0 + nx * o, z0 + nz * o, x1 + nx * o, z1 + nz * o
		r = trim(a, b, c, e) or {a, b, c, e}
	end
	-- Never an inf or NaN out: the rail unmoved
	for k = 1, 4 do
		if not (math.abs(r[k]) < 1e9) then
			return x0, z0, x1, z1
		end
	end
	return r[1], r[2], r[3], r[4]
end

-- A polygon less the convex holes over it (all counter-clockwise), as the
-- polygons that are left: for each hole, the part outside each of its edges
-- that is inside the edges before it
-- simplified: clipping a concave polygon can leave pieces joined by a
-- zero-width sliver, which triangulate as nothing
function M.minus(pts, holes)
	local pieces = {pts}
	for _, hole in ipairs(holes) do
		local out = {}
		for _, piece in ipairs(pieces) do
			for i = 1, #hole do
				local a, b = hole[i], hole[i % #hole + 1]
				local l = len(b[1] - a[1], b[2] - a[2])
				if l > 0 then
					-- Outward of a counter-clockwise edge is to its right
					local nx, nz = (b[2] - a[2]) / l, -(b[1] - a[1]) / l
					local p = M.clip(piece, {}, -nx, -nz, -(nx * a[1] + nz * a[2]))
					for j = 1, i - 1 do
						local c, d = hole[j], hole[j % #hole + 1]
						local m = len(d[1] - c[1], d[2] - c[2])
						if m > 0 and #p >= 3 then
							local mx, mz = (d[2] - c[2]) / m, -(d[1] - c[1]) / m
							p = M.clip(p, {}, mx, mz, mx * c[1] + mz * c[2])
						end
					end
					if #p >= 3 and M.area(p) > 1 then
						out[#out + 1] = p
					end
				end
			end
		end
		pieces = out
	end
	return pieces
end

-- The convex hull, counter-clockwise (Andrew's monotone chain)
function M.hull(pts)
	local p = {}
	for i, q in ipairs(pts) do
		p[i] = q
	end
	table.sort(p, function(a, b)
		return a[1] < b[1] or a[1] == b[1] and a[2] < b[2]
	end)
	if #p < 3 then
		return p
	end
	local h = {}
	local function add(q, k0)
		while #h >= k0 + 2 and cross(h[#h][1] - h[#h - 1][1],
				h[#h][2] - h[#h - 1][2], q[1] - h[#h - 1][1],
				q[2] - h[#h - 1][2]) <= 0 do
			h[#h] = nil
		end
		h[#h + 1] = q
	end
	for i = 1, #p do
		add(p[i], 0)
	end
	local lower = #h
	for i = #p - 1, 1, -1 do
		add(p[i], lower - 1)
	end
	h[#h] = nil
	return h
end

-- [FP_NET_WALLS] A room's net floor: its inset polygon (counter-clockwise)
-- less the footprints over it, each by its convex hull. -> mm2
-- simplified: an outline that is not convex (an odd join) is cut by its
-- hull, a little too much; split it into convex parts if that shows
function M.net_area(inner, feet)
	local holes = {}
	for _, f in ipairs(feet) do
		local h = M.hull(f)
		if #h >= 3 then
			holes[#holes + 1] = h
		end
	end
	local a = 0
	for _, piece in ipairs(M.minus(inner, holes)) do
		a = a + M.area(piece)
	end
	return a
end

-- Which floor a walker is on, of floors {{id, y (its level), under (a
-- room of it is under the walker)}, ...} with its feet at `feet`: the id to
-- change to, or nil to stay on cur. Up to a floor over the walker once the
-- feet are within 200 mm below it, down once they are 300 mm below cur's,
-- and across to another building's rooms from outside cur's. The 100 mm
-- between is so a step at the threshold does not flip them.
function M.pick_floor(floors, cur, feet)
	local c, best
	for _, f in ipairs(floors) do
		if f.id == cur then
			c = f
		end
		if f.under and feet >= f.y - 200 and (not best or f.y > best.y) then
			best = f
		end
	end
	if not c or not best or best == c then
		return nil
	end
	if best.y > c.y + 1 or feet < c.y - 300 or not c.under then
		return best.id
	end
	return nil
end

--
-- Self-checks
--
local function near(a, b, what)
	assert(math.abs(a - b) < 1e-6, what .. ": " .. a .. " is not " .. b)
end

do
	-- An L of two 100 mm centred walls: the corner is square outside and in
	local o = M.wall_outlines({
		[1] = {ax = 0, az = 0, bx = 1000, bz = 0, a_node = 1, b_node = 2,
				thickness = 100, justify = 0},
		[2] = {ax = 0, az = 0, bx = 0, bz = 1000, a_node = 1, b_node = 3,
				thickness = 100, justify = 0},
	})
	local p = o[1].pts
	-- right face at a (below the line) reaches the outer corner
	near(p[1][1], -50, "L outer x")
	near(p[1][2], -50, "L outer z")
	-- left face at a meets the other wall's face: the inner corner
	near(p[4][1], 50, "L inner x")
	near(p[4][2], 50, "L inner z")
	near(M.area(p), 1000 * 100 - 50 * 50 + 50 * 50 - 50 * 50 + 50 * 50, "L area")
	do
		local lo, ro = M.offsets(120, 3, 200)
		assert(lo == 260 and ro == -140, "a custom justify off the wall")
		lo, ro = M.offsets(120, 3, -60)
		assert(lo == 0 and ro == 120, "a custom justify is right's at -60")
	end
	assert(#M.triangulate(p) == 2, "a wall's outline is two triangles")

	-- A T: the stem ends at the through walls' face, the node fills the rest
	local t = M.wall_outlines({
		[1] = {ax = 0, az = 0, bx = 1000, bz = 0, a_node = 1, b_node = 2,
				thickness = 100, justify = 0},
		[2] = {ax = 0, az = 0, bx = -1000, bz = 0, a_node = 1, b_node = 3,
				thickness = 100, justify = 0},
		[3] = {ax = 0, az = 0, bx = 0, bz = -1000, a_node = 1, b_node = 4,
				thickness = 100, justify = 0},
	})
	assert(#t[1].pts == 5, "a T's end carries the node")
	-- The through wall's top face runs straight over the node
	near(t[1].pts[4][2], 50, "T top face z")
	near(t[1].pts[4][1], 0, "T top face ends at the node")
	-- The stem's ends are the through walls' bottom corners
	local s = t[3].pts
	near(math.abs(s[4][1]), 50, "T stem corner x")
	near(s[4][2], -50, "T stem corner z")
	local total = M.area(t[1].pts) + M.area(t[2].pts) + M.area(t[3].pts)
	near(total, 2000 * 100 + 950 * 100, "T covers its footprint exactly once")

	-- An outset room wall, its face on the line inside the room (z > 0),
	-- and a centred wall joined to its middle from outside: the joined
	-- wall stops short of the room's face, and the room's wall still runs
	-- straight along it
	local ot = M.wall_outlines({
		[1] = {ax = 0, az = 0, bx = 1000, bz = 0, a_node = 1, b_node = 2,
				thickness = 200, justify = 2},
		[2] = {ax = 0, az = 0, bx = -1000, bz = 0, a_node = 1, b_node = 3,
				thickness = 200, justify = 1},
		[3] = {ax = 0, az = 0, bx = 0, bz = -1000, a_node = 1, b_node = 4,
				thickness = 100, justify = 0},
	})
	for _, q in ipairs(ot[3].pts) do
		assert(q[2] < -1,
				"the joined wall keeps off the room's face: z " .. q[2])
	end
	for _, w in ipairs({ot[1], ot[2]}) do
		local top = -math.huge
		for _, q in ipairs(w.pts) do
			top = math.max(top, q[2])
		end
		near(top, 0, "the room's face stays on the line")
	end
	-- and a plain centred T is as it was
	near(M.area(t[1].pts) + M.area(t[2].pts) + M.area(t[3].pts),
			2000 * 100 + 950 * 100, "T still covers its footprint")

	-- A wall on its own is its rectangle, left-justified above the line
	local r = M.wall_outlines({[1] = {ax = 0, az = 0, bx = 2000, bz = 0,
			a_node = 1, b_node = 2, thickness = 120, justify = 1}})
	near(M.area(r[1].pts), 2000 * 120, "lone wall area")
	near(r[1].pts[1][2], 0, "left-justified: the right face is on the line")
	near(r[1].pts[3][2], 120, "left-justified: the left face is 120 up")

	-- A concave polygon triangulates to its own area
	local u = {{0, 0}, {3, 0}, {3, 3}, {2, 3}, {2, 1}, {1, 1}, {1, 3}, {0, 3}}
	local sum = 0
	for _, tri in ipairs(M.triangulate(u)) do
		sum = sum + M.area({u[tri[1]], u[tri[2]], u[tri[3]]})
	end
	near(sum, M.area(u), "U triangulated")
	near(M.area(u), 7, "U area")

	local sq = {{0, 0}, {4000, 0}, {4000, 4000}, {0, 4000}}
	near(M.area(M.inset(sq, {50, 50, 50, 50})), 3900 * 3900, "inset square")
	near(M.area(M.inset(sq, {100, 0, 0, 0})), 3900 * 4000, "inset one side")
	local cx, cz = M.centroid(sq)
	near(cx, 2000, "centroid x")
	near(cz, 2000, "centroid z")

	-- A 4 by 4 square clipped to x <= 1 keeps a 1 by 4 strip, and the new
	-- edge is the clip's
	local cp, cl = M.clip(sq, {"a", "b", "c", "d"}, 1, 0, 1000, "cut")
	near(M.area(cp), 1000 * 4000, "clip area")
	local cuts = 0
	for _, l in ipairs(cl) do
		cuts = cuts + (l == "cut" and 1 or 0)
	end
	assert(cuts == 1 and #cp == 4, "clip makes one new edge")

	near(M.ray_segment(0, 0, 1, 0, 5, -1, 5, 1), 5, "ray meets segment")
	assert(M.ray_segment(0, 0, -1, 0, 5, -1, 5, 1) == nil, "ray points away")

	-- Yaw 90 turns +Z to +X, pitch 90 turns +Z down, and unrot undoes rot
	local rx, ry, rz = M.rot(0, 0, 1, 0, 90, 0)
	near(rx, 1, "yaw 90 x")
	near(rz, 0, "yaw 90 z")
	rx, ry, rz = M.rot(0, 0, 1, 90, 0, 0)
	near(ry, -1, "pitch 90 looks down")
	rx, ry, rz = M.rot(1, 2, 3, 90, 37, 180)
	rx, ry, rz = M.unrot(rx, ry, rz, 90, 37, 180)
	near(rx, 1, "unrot x")
	near(ry, 2, "unrot y")
	near(rz, 3, "unrot z")

	local x, z = M.snap_direction(0, 0, 1000, 800, 90, 10)
	near(x, 1000, "snap_direction projects onto the axis")
	near(z, 0, "snap_direction z")
end

do
	-- Ten stairs of 200 mm voxels, 200 mm treads, up to a landing: walked
	-- up in 20 mm strides. A 400 mm step alone is a wall.
	local list = {}
	local function cell(x0, z0, x1, z1, y0, y1, floor)
		list[#list + 1] = {pts = {{x0, z0}, {x1, z0}, {x1, z1}, {x0, z1}},
				y0 = y0, y1 = y1, floor = floor}
	end
	for k = 1, 10 do
		for cy = 0, k - 1 do
			cell(-400, k * 200, 400, k * 200 + 200, cy * 200, cy * 200 + 200)
		end
	end
	cell(-400, 2200, 400, 5000, 2000, 2000, true)
	local x, z, feet = 0, 0, 0
	for _ = 1, 200 do
		x, z, feet = M.walk(list, x, z + 20, feet, 250, 250, 1750)
	end
	near(feet, 2000, "walked up the stairs")
	assert(z > 3000, "walked up the stairs: stopped at z " .. z)
	list = {}
	cell(-400, 1000, 400, 1200, 0, 400)
	x, z, feet = 0, 0, 0
	for _ = 1, 100 do
		x, z, feet = M.walk(list, x, z + 20, feet, 250, 250, 1750)
	end
	near(feet, 0, "a 400 mm step")
	near(z, 750, "a 400 mm step stops the body")

	-- Parametric stairs, 3000 mm up in 15 steps over 3750 mm, their middle
	-- 2000 mm ahead: walked up onto the landing past them
	list = {}
	for _, b in ipairs(M.stair_steps(1000, 3000, 3750, 15)) do
		cell(b[1], b[3] + 2000, b[4], b[6] + 2000, b[2] + 1500, b[5] + 1500)
	end
	near(list[15].y1, 3000, "the top step")
	cell(-500, 3875, 500, 6000, 3000, 3000, true)
	x, z, feet = 0, -500, 0
	for _ = 1, 300 do
		x, z, feet = M.walk(list, x, z + 20, feet, 250, 250, 1750)
	end
	near(feet, 3000, "walked up the parametric stairs")

	-- [FP_FURNITURE_PARAM] Each piece's boxes within its size, a small one
	-- too, none inside out
	for k, sz in ipairs(M.FURNITURE_SIZE) do
		for _, f in ipairs({1, 0.1}) do
			local w, h, d = sz[1] * f, sz[2] * f, sz[3] * f
			for _, b in ipairs(M.furniture(k - 1, w, h, d)) do
				assert(b[1] >= -w / 2 - 1e-6 and b[4] <= w / 2 + 1e-6 and
						b[2] >= -h / 2 - 1e-6 and b[5] <= h / 2 + 1e-6 and
						b[3] >= -d / 2 - 1e-6 and b[6] <= d / 2 + 1e-6 and
						b[1] <= b[4] and b[2] <= b[5] and b[3] <= b[6],
						M.FURNITURE[k] .. " out of its box at " .. f)
			end
		end
	end

	-- Down from an upper floor at 0 into a stairwell whose stairs start a
	-- step below it, the world's ground 3000 mm down
	list = {}
	cell(-2000, -3000, 2000, 0, 0, 0, true)
	for k = 0, 13 do
		cell(-500, k * 250, 500, (k + 1) * 250, -3000, -200 - k * 200)
	end
	x, z, feet = 0, -1000, 0
	for _ = 1, 150 do
		x, z, feet = M.walk(list, x, z + 20, feet, 250, 250, 1750, -3000)
	end
	assert(feet < -1000, "walked down into the stairwell: feet at " .. feet)
end

do
	local function total(pieces)
		local a = 0
		for _, p in ipairs(pieces) do
			a = a + M.area(p)
		end
		return a
	end
	local room = {{0, 0}, {4000, 0}, {4000, 4000}, {0, 4000}}
	near(total(M.minus(room, {{{1000, 1000}, {2000, 1000}, {2000, 3000},
			{1000, 3000}}})), 14e6, "a stairwell in a room")
	near(total(M.minus(room, {{{5000, 0}, {6000, 0}, {6000, 1000},
			{5000, 1000}}})), 16e6, "a hole beside the room")
	near(total(M.minus(room, {{{3000, 3000}, {5000, 3000}, {5000, 5000},
			{3000, 5000}}})), 15e6, "a hole over a corner")
	near(total(M.minus(room, {{{1000, 1000}, {2000, 1000}, {2000, 2000},
			{1000, 2000}}, {{2500, 2500}, {3500, 2500}, {3500, 3500},
			{2500, 3500}}})), 14e6, "two holes")
end

do
	-- A floor at 0 and one at 3000 over it, as from the lower one
	local function fl(over)
		return {{id = 1, y = 0, under = true}, {id = 2, y = 3000, under = over}}
	end
	assert(M.pick_floor(fl(true), 1, 2700) == nil, "on the stairs, below")
	assert(M.pick_floor(fl(true), 1, 2800) == 2, "up at 200 mm below")
	assert(M.pick_floor(fl(false), 1, 3000) == nil, "no room over the walker")
	-- The same from the upper one, whose level is then 0
	local up = {{id = 1, y = -3000, under = true}, {id = 2, y = 0, under = true}}
	assert(M.pick_floor(up, 2, -200) == nil, "a step down stays up")
	assert(M.pick_floor(up, 2, -300) == nil, "300 mm down stays up")
	assert(M.pick_floor(up, 2, -301) == 1, "further down is the lower floor")
	-- Out of one building's rooms and into another's at the same level
	local side = {{id = 1, y = 0, under = false}, {id = 3, y = 0, under = true}}
	assert(M.pick_floor(side, 1, 0) == 3, "into the other building")
	assert(M.pick_floor({{id = 1, y = 0, under = false}}, 1, 0) == nil,
			"outside, nowhere to go")
end

-- [FP_NET_WALLS] A 4000 x 3000 room less a 100 x 2000 partition standing
-- in it: 0.2 m2; a wall reaching in from outside: its part inside; one
-- along the edge, outside the inset polygon: nothing
do
	local room = {{0, 0}, {4000, 0}, {4000, 3000}, {0, 3000}}
	near(M.net_area(room, {}), 12e6, "no walls")
	local part = {{1950, 500}, {2050, 500}, {2050, 2500}, {1950, 2500}}
	near(M.net_area(room, {part}), 12e6 - 0.2e6, "a partition")
	local reach = {{3000, 1450}, {5000, 1450}, {5000, 1550}, {3000, 1550}}
	near(M.net_area(room, {reach}), 12e6 - 0.1e6, "a wall reaching in")
	local edge = {{-50, -100}, {4050, -100}, {4050, 0}, {-50, 0}}
	near(M.net_area(room, {edge}), 12e6, "a wall outside the edge")
	near(M.net_area(room, {part, reach}), 12e6 - 0.3e6, "two")
	-- Clockwise or with a point inside, the hull is the same box
	local cw = {{1950, 500}, {1950, 2500}, {2000, 1500}, {2050, 2500},
			{2050, 500}}
	near(M.net_area(room, {cw}), 12e6 - 0.2e6, "a hull")
end

-- [FP_CURTAIN] A curtain stays in its box in every drape; closed its halves
-- meet in the middle; open each is its stack wide; tied back its top is
-- the closed one's and below the tie it is its stack wide; a long one's
-- points capped
do
	local ints = {w = 3000, h = 2400, d = 150, wave = 250, stack = 0, tie = 0}
	for drape = 0, 2 do
		local c = M.curtain(ints, drape)
		for _, y in ipairs(M.curtain_heights(c)) do
			for _, side in ipairs({-1, 1}) do
				for _, p in ipairs(M.curtain_line(c, y, side)) do
					assert(math.abs(p[1]) <= 1500 + 1e-6 and math.abs(p[2]) <= 75 + 1e-6,
							"a curtain out of its box")
				end
			end
		end
	end
	local function inner(drape, y)
		local l = M.curtain_line(M.curtain(ints, drape), y, -1)
		return l[#l]
	end
	near(inner(0, 0)[1], 0, "closed: the halves meet")
	near(M.curtain_line(M.curtain(ints, 0), 0, 1)[1 + M.curtain(ints, 0).cols][2],
			inner(0, 0)[2], "closed: the halves meet in depth")
	near(inner(1, 1000)[1], -1500 + 450, "open: 15 % of the width a side")
	near(inner(2, 2400)[1], 0, "tied back: the top across")
	near(inner(2, 500)[1], -1050, "tied back: its stack under the tie")
	assert(#M.curtain_heights(M.curtain(ints, 2)) == 10, "tied back: 10 rows")
	assert(#M.curtain_heights(M.curtain(ints, 0)) == 2, "closed: 2 rows")
	-- its cloth where it is, its gap open
	local c0, c1, c2 = M.curtain(ints, 0), M.curtain(ints, 1), M.curtain(ints, 2)
	assert(M.curtain_cloth_at(c0, 0, 1000) and M.curtain_cloth_at(c1, 1200, 1000)
			and not M.curtain_cloth_at(c1, 0, 1000) and
			not M.curtain_cloth_at(c1, -1000, 2300), "slid open: its gap")
	assert(not M.curtain_cloth_at(c2, 500, 500) and M.curtain_cloth_at(c2, -1200, 500)
			and M.curtain_cloth_at(c2, 0, 2400), "tied back: its gap under its drape")
	ints.tie = 2400
	assert(#M.curtain_heights(M.curtain(ints, 2)) == 2, "tied at its top: 2 rows")
	-- (a pick's point a hair over its top, tied there: its stack, no 0/0)
	assert(M.curtain_cloth_at(M.curtain(ints, 2), -1200, 2400.001) and
			not M.curtain_cloth_at(M.curtain(ints, 2), 0, 2400.001), "tied at its top")
	ints.w, ints.wave = 100000, 20
	assert(M.curtain(ints, 0).cols == M.CURTAIN_COLS, "a long one's points capped")
	-- Its rail off a wall 100 thick along x at z 0: drawn to it, its end at
	-- the face it came from; along it, out of the face on its side by half
	-- the cloth's 150
	local wall = {{{0, -50}, {4000, -50}, {4000, 50}, {0, 50}}}
	local function rail(want, ...)
		local got = {M.rail_off_walls(...)}
		for k = 1, 4 do
			near(got[k], want[k], "a rail off a wall")
		end
	end
	rail({1000, 1000, 1000, 50}, 1000, 1000, 1000, 0, wall, 1, 150)
	rail({1000, 50, 1000, 1000}, 1000, 0, 1000, 1000, wall, 1, 150)
	rail({1000, -50, 1000, -1000}, 1000, 0, 1000, -1000, wall, 1, 150)
	rail({500, 125, 3500, 125}, 500, 0, 3500, 0, wall, 1, 150)
	rail({500, -125, 3500, -125}, 500, 0, 3500, 0, wall, -1, 150)
	rail({500, 300, 3500, 300}, 500, 300, 3500, 300, wall, 1, 150)
	-- (near fails on an inf or NaN.) Either face alike, along it; an end on
	-- one heading away as it is
	rail({500, -125, 3500, -125}, 500, -50, 3500, -50, wall, -1, 150)
	rail({500, 125, 3500, 125}, 500, 50, 3500, 50, wall, 1, 150)
	rail({1000, -50, 1000, -1000}, 1000, -50, 1000, -1000, wall, 1, 150)
	-- Walls as wall_outlines gives them
	local function outlines(...)
		local walls, polys = {}, {}
		for i, w in ipairs({...}) do
			walls[i] = {ax = w[1], az = w[2], bx = w[3], bz = w[4],
					a_node = w[5], b_node = w[6], justify = w[7], thickness = w[8]}
		end
		for _, o in pairs(M.wall_outlines(walls)) do
			polys[#polys + 1] = o.pts
		end
		return polys
	end
	-- An L of two centred walls: from the room to its corner node, the end
	-- where it meets the walls; along one to it, out of it and off the other
	local L = outlines({0, 0, 4000, 0, 1, 2, 0, 100},
			{4000, 0, 4000, 3000, 2, 3, 0, 100})
	rail({1000, 1500, 3900, 50}, 1000, 1500, 4000, 0, L, 1, 150)
	rail({1000, 125, 3950, 125}, 1000, 0, 4000, 0, L, 1, 150)
	-- Along a justified wall's line (a face), the cursor either side
	local J = outlines({0, 0, 4000, 0, 1, 2, 1, 200})
	rail({500, 275, 3500, 275}, 500, 0, 3500, 0, J, 1, 150)
	rail({500, -75, 3500, -75}, 500, 0, 3500, 0, J, -1, 150)
	rail({1000, -1000, 1000, 0}, 1000, -1000, 1000, 0, J, 1, 150)
	-- A 30° wall's centreline to its end node: out of it, not to a point
	local D = outlines({0, 0, 3464, 2000, 1, 2, 0, 100})
	local x0, z0, x1, z1 = M.rail_off_walls(1732, 1000, 3464, 2000, D, 1, 150)
	near(len(x1 - x0, z1 - z0), len(1732, 1000), "a 30° rail's length")
	local off = cross(1732, 1000, x0 - 1732, z0 - 1000) / len(1732, 1000)
	assert(math.abs(off - 125) < 1, "a 30° rail out of its wall: " .. off)
	-- Where outlines meet (a split, a T, a mitre) is in the wall: to the
	-- split's node, at the face; along across it, out by the whole 125
	local I = outlines({0, 0, 2000, 0, 1, 2, 0, 100}, {2000, 0, 4000, 0, 2, 3, 0, 100})
	rail({2000, 1000, 2000, 50}, 2000, 1000, 2000, 0, I, 1, 150)
	rail({500, 125, 3500, 125}, 500, 0, 3500, 0, I, 1, 150)
	local T = outlines({0, 0, 2000, 0, 1, 2, 0, 100}, {2000, 0, 4000, 0, 2, 3, 0, 100},
			{2000, 0, 2000, 2000, 2, 4, 0, 100})
	rail({2000, -1000, 2000, -50}, 2000, -1000, 2000, 0, T, 1, 150)
	-- at 45° to the L's corner node, along its mitre: at its inner corner
	rail({2000, 2000, 3950, 50}, 2000, 2000, 4000, 0, L, 1, 150)
	-- Parallel walls 40 apart: along one toward the gap, past the other,
	-- as the cloth does not fit in the gap
	local P = outlines({0, 0, 4000, 0, 1, 2, 0, 100}, {0, 140, 4000, 140, 3, 4, 0, 100})
	rail({500, 265, 3500, 265}, 500, 0, 3500, 0, P, 1, 150)
end

-- A corner given twice (two walls' outlines meeting at a room corner) or a
-- point on an edge still covers the whole polygon
do
	local function covered(pts)
		local s = 0
		for _, t in ipairs(M.triangulate(pts)) do
			s = s + M.area({pts[t[1]], pts[t[2]], pts[t[3]]})
		end
		return math.abs(s - M.area(pts)) < 1
	end
	assert(covered({{0, 0}, {4000, 0}, {4000, 0}, {4000, 100}, {0, 100}}),
			"a repeated corner")
	assert(covered({{0, 0}, {4000, 0}, {4000, 100}, {0, 100}, {0, 0}}),
			"a repeated corner at the wrap")
	assert(covered({{0, 0}, {2000, 0}, {4000, 0}, {4000, 100}, {0, 100}}),
			"a point on an edge")
	assert(covered({{0, 0}, {4000, 0}, {4000, 100}, {100, 100}, {100, 100},
			{100, 3000}, {0, 3000}}), "an L with a repeated corner")
end

return M
-- vim: set noet ts=4 sw=4:
