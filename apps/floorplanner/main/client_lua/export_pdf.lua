-- Buildat: apps/floorplanner/main/client_lua/export_pdf.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_PDF_EXPORT] **The current floor as a multi-page vector PDF** (the
-- user: "a multi-page PDF with the legend on one page, and each room on a
-- separate page. in electrical mode with page numbers and row and column
-- numbering per page, and each run leaving the room marked with the
-- destination page, row, col numbers. in non-electrical mode with a scale
-- indicator per page"). A4 ([FP_PDF_PAGE_SETUP] or A3, A2); page 1 the
-- rooms (net area, page), in Electrical also the symbol legend, then the
-- box and run tables; a page a room by name, at 1:25 where its room fits,
-- else 1:30 to 1:50 (by the fit: setup()), portrait or landscape
-- ([FP_PDF_ROOM_SPLIT]: a room too big for that in parts, a page each;
-- [FP_PDF_PAGE_SETUP] neighbours fitting one together a page), the
-- floor's architecture clipped to the page (room floors, cut faces, the
-- plan's lines; the room names, placed off the page's lines and texts). No text under 2 mm (its em, and its width squeezed).
-- Electrical: on a room's page its boxes (by where they are: the wall
-- point 10 mm into the room, a ceiling box's own) and the runs with an
-- end there, as the plan view draws them
-- (E.elec_collect) at paper sizes, with a grid of ~30 mm cells, and where
-- a run's curve leaves the room an arrowhead and "p.5 C3 2-K1": the other
-- box's page, cell and label (else its name). Boxes in no room: an
-- overview page of the floor. [FP_PDF_OVERVIEW] Before the room pages
-- one of the whole floor with the runs leaving their pages and their
-- boxes alone. Made a page a frame, then saved
-- (buildat.save_file) with a notice.
-- simplified: the current floor only (a riser's marker names the floor
-- and the box), no materials legend, no runs only passing
-- through, no reference images or textures, no text halo; the page 1
-- room list in one column (its rows closer to fit)
return function(E)
local S, M, magic, log, geom = E.S, E.M, E.magic, E.log, E.geom
local el = E.electrical
local ok, err, P = buildat.run_script_file("main/pdf.lua")
assert(ok and type(P) == "table", "floorplanner: pdf.lua: " .. tostring(err))

-- (the paper's width and height, portrait: setup())
local PW, PH, MARGIN, STRIP, BAND, CELL = 210, 297, 10, 14, 5, 30
local ROOM_SCALES, STEP_SHARE
local ALL_SCALES = {20, 25, 50, 100, 200, 500, 1000}
-- Plan mm round a room on its page and a split room's parts' overlap;
-- paper mm: text, the least text (its em, and its width squeezed), a
-- symbol's unit, the lines, a pixel for the layer's pixel-sized things (a
-- twin's lanes)
local PAD, OVERLAP, TEXT_MM, MIN_MM, SYM_MM, PX_MM = 300, 200, 2.5, 2, 1.9, 0.25
local ROW = 5
-- The legend's columns' left edge on page 1 and their width, its top;
-- the tables' top (paper mm: setup())
local LEGEND_X, LEGEND_W, LEGEND_TOP, TABLE_TOP
-- [FP_PDF_LIST_COLUMNS] The listing pages (the tables, the legend's
-- continuation) as A4-designed columns 210 mm wide: their paper LW x LH
-- and columns a sheet, LN (A3 landscape two side by side, A2 portrait
-- two of double length; A4 one); the columns' height LH
local LW, LH, LN
-- (A4's legend column width)
local LEGEND_A4 = 210 - MARGIN - 3 - 110
-- [FP_PDF_PAGE_SETUP] **The export's page size and fit** (the user's
-- dialog: pause.lua's E.pdf_dialog): every page on the size (mm,
-- portrait); the fit the room sheets' scales (the first where a room
-- fits, else the last, split) and the text's and symbols' size on paper
-- by a factor (the least text never under 2 mm).
-- [FP_PDF_SCALE_STEPS] Each fit's scales a ladder, the finest that fits;
-- Normal's rooms on different steps may share a page (STEP_SHARE: rooms
-- sharing), not Sparse's (its detail kept).
-- [FP_PDF_FIT_SHIFT] Normal the old Tight (the user's choice on A4),
-- Sparse the old Normal; [FP_PDF_NO_TIGHT] no Tight (it saved no pages),
-- any other fit Normal
local SIZES = {A4 = {210, 297}, A3 = {297, 420}, A2 = {420, 594}}
local FITS = {Normal = {{25, 30, 40, 50}, 0.84, true}, Sparse = {{20, 25}, 1}}
local function setup(size, fit)
	local s, f = SIZES[size] or SIZES.A4, FITS[fit] or FITS.Normal
	PW, PH, ROOM_SCALES, STEP_SHARE = s[1], s[2], f[1], f[3]
	TEXT_MM, SYM_MM, MIN_MM = 2.5 * f[2], 1.9 * f[2], math.max(2, 2 * f[2])
	LEGEND_X = PW / 2 + 5
	LEGEND_W = PW - MARGIN - 3 - LEGEND_X
	LW, LH, LN = size == "A3" and PH or PW, size == "A3" and PW or PH, size == "A3" and 2 or
			size == "A2" and 2 or 1
	LEGEND_TOP, TABLE_TOP = PH - MARGIN - 18, LH - MARGIN - 10
end
setup()
-- [FP_PDF_ROOM_SPLIT] Paper mm: a marker's or a box label's line to its
-- text this long at most; a marker finding no spot so, this long (a
-- crowd's)
local LEAD_NEAR, LEAD_FAR = 25, 60
-- ([FP_PDF_RUN_LABEL_FRAME] a marker's spots along its run past the
-- wall, this far apart: [FP_PDF_EXITS_MARGIN] an arrowhead's length and
-- some)
local OUT_STEP = 3
-- (and the leaders' dark grey)
local BLACK, GREY, LEAD = {0.1, 0.1, 0.12}, {0.45, 0.45, 0.48}, {0.3, 0.3, 0.32}
-- [FP_PDF_OBJECTS_FAINT] The objects' outlines' light grey; their fills
-- this much nearer white (after the Electrical view's dim)
local OBJ_LINE, OBJ_FILL = {0.7, 0.7, 0.72}, 0.6
local HA_L, HA_R, VA_T, VA_B = magic.HA_LEFT, magic.HA_RIGHT, magic.VA_TOP,
		magic.VA_BOTTOM

local job

-- **A text block as Text3D lays one out** (tool_electrical.lua's block()
-- estimates it: half an em a character, so each line is squeezed to that
-- at most, and to MIN_MM wide at most): its lines (WinAnsi), width and
-- height (the first line's cap to the last's baseline)
local function block(text, em, bold)
	local lines, wide = {}, 0
	for l in (text .. "\n"):gmatch("([^\n]*)\n") do
		local s = P.winansi(l)
		local w = P.width(s, bold) * em
		local most = math.max(#s * 0.5 * em, w * MIN_MM / em)
		local tz = w > most and most > 0 and 100 * most / w or nil
		lines[#lines + 1] = {s = s, w = tz and most or w, tz = tz}
		wide = math.max(wide, tz and most or w)
	end
	return lines, wide, (#lines - 1) * 1.25 * em + P.CAP * em
end

-- [FP_PDF_ROOM_SPLIT] A turned text's box: its bounding box {x0, y0, x1,
-- y1} and r, the rectangle itself {middle x, y, its x axis (a unit
-- vector) x, y, half its width, half its height}; a level box none
local function rot_box(cx, cy, ux, uy, hw, hh)
	local ex, ey = math.abs(ux) * hw + math.abs(uy) * hh, math.abs(uy) * hw + math.abs(ux) * hh
	return {cx - ex, cy - ey, cx + ex, cy + ey, r = {cx, cy, ux, uy, hw, hh}}
end

-- A box's rectangle as r has it
local function rect_of(b)
	return b.r or {(b[1] + b[3]) / 2, (b[2] + b[4]) / 2, 1, 0, (b[3] - b[1]) / 2,
		(b[4] - b[2]) / 2}
end

-- A box moved by ox, oy and grown by g each way
local function moved(b, ox, oy, g)
	local r = b.r
	if r then
		return rot_box(r[1] + ox, r[2] + oy, r[3], r[4], r[5] + g, r[6] + g)
	end
	return {b[1] + ox - g, b[2] + oy - g, b[3] + ox + g, b[4] + oy + g}
end

-- A box's point nearest x, y
local function nearest(b, x, y)
	local r = rect_of(b)
	local dx, dy = x - r[1], y - r[2]
	local u = math.max(-r[5], math.min(r[5], dx * r[3] + dy * r[4]))
	local v = math.max(-r[6], math.min(r[6], dy * r[3] - dx * r[4]))
	return r[1] + u * r[3] - v * r[4], r[2] + u * r[4] + v * r[3]
end

-- Whether two boxes overlap (more than touch): their bounding boxes, then
-- where either is turned no axis of either separating them
local function meet(a, b)
	if not (a[1] < b[3] and a[3] > b[1] and a[2] < b[4] and a[4] > b[2]) then
		return false
	end
	if not (a.r or b.r) then
		return true
	end
	local p, q = rect_of(a), rect_of(b)
	local dx, dy = q[1] - p[1], q[2] - p[2]
	for _, ax in ipairs({{p[3], p[4]}, {-p[4], p[3]}, {q[3], q[4]}, {-q[4], q[3]}}) do
		local ex, ey = ax[1], ax[2]
		local rp = math.abs(p[3] * ex + p[4] * ey) * p[5] + math.abs(p[3] * ey - p[4] * ex) * p[6]
		local rq = math.abs(q[3] * ex + q[4] * ey) * q[5] + math.abs(q[3] * ey - q[4] * ex) * q[6]
		if math.abs(dx * ex + dy * ey) >= rp + rq - 1e-9 then
			return false
		end
	end
	return true
end

-- Whether a segment {ax, ay, bx, by} crosses a box {x0, y0, x1, y1} (a
-- turned one's in its rectangle's frame)
-- (Liang-Barsky; a miss: t0 > t1 from then on)
local function clip(p, q, t0, t1)
	if p == 0 then
		if q < 0 then
			return 1, 0
		end
	elseif p < 0 then
		t0 = math.max(t0, q / p)
	else
		t1 = math.min(t1, q / p)
	end
	return t0, t1
end
local function seg_in_box(s, b)
	if math.max(s[1], s[3]) < b[1] or math.min(s[1], s[3]) > b[3] or
			math.max(s[2], s[4]) < b[2] or math.min(s[2], s[4]) > b[4] then
		return false
	end
	local ax, ay, bx, by, x0, y0, x1, y1 = s[1], s[2], s[3], s[4], b[1], b[2], b[3], b[4]
	local r = b.r
	if r then
		local px, py, qx, qy = ax - r[1], ay - r[2], bx - r[1], by - r[2]
		ax, ay = px * r[3] + py * r[4], py * r[3] - px * r[4]
		bx, by = qx * r[3] + qy * r[4], qy * r[3] - qx * r[4]
		x0, y0, x1, y1 = -r[5], -r[6], r[5], r[6]
	end
	local dx, dy = bx - ax, by - ay
	local t0, t1 = clip(-dx, ax - x0, 0, 1)
	t0, t1 = clip(dx, x1 - ax, t0, t1)
	t0, t1 = clip(-dy, ay - y0, t0, t1)
	t0, t1 = clip(dy, y1 - ay, t0, t1)
	return t0 <= t1
end

-- Self-checks: a 20 x 2 box turned 45 degrees at 0, 0 (its bounding box
-- +-7.78) against what is in its bounding box's corners and what is on it
do
	local h = math.sqrt(0.5)
	local r = rot_box(0, 0, h, h, 10, 1)
	assert(math.abs(r[3] - 11 * h) < 1e-9, "rot_box's bounding box")
	assert(not meet(r, {6, -7, 7, -6}) and meet(r, {5, 5, 6, 6}), "turned and level")
	assert(not meet(r, rot_box(-2.2 * h, 2.2 * h, h, h, 10, 1)) and
			meet(r, rot_box(-1.5 * h, 1.5 * h, h, h, 10, 1)), "turned and turned")
	assert(not seg_in_box({6, -7, 7, -6}, r) and seg_in_box({-1, 1, 1, -1}, r), "a segment")
	local nx, ny = nearest(r, 0, 10)
	assert(math.abs(nx - (5 - h)) < 1e-9 and math.abs(ny - (5 + h)) < 1e-9, "nearest")
	nx, ny = nearest(moved(r, 1, 0, 0.5), 1, 10)
	assert(math.abs(nx - (6 - 1.5 * h)) < 1e-9 and math.abs(ny - (5 + 1.5 * h)) < 1e-9, "moved")
end

-- A paper span's 5 mm cells (round the paper: the edge's)
local function cells_of(a, b)
	return math.floor(math.max(-60, math.min(360, a)) / 5),
			math.floor(math.max(-60, math.min(360, b)) / 5)
end

-- A text block (block()) aligned to x, y by ha, va (magic's), turned
-- deg: its box (cap to descender; turned off the axes, rot_box's), its
-- lines, width, left and top, and the turn's cos and sin
local function layout(x, y, text, em, deg, ha, va, bold)
	local lines, wide, h = block(text, em, bold)
	local bx = ha == HA_L and 0 or ha == HA_R and -wide or -wide / 2
	local top = va == VA_T and 0 or va == VA_B and h + P.DESC * em or h / 2
	local a = math.rad(deg or 0)
	local ca, sa = math.cos(a), math.sin(a)
	local th = h + P.DESC * em
	if math.abs(ca * sa) > 1e-9 then
		local mx, my = bx + wide / 2, top - th / 2
		return rot_box(x + mx * ca - my * sa, y + mx * sa + my * ca, ca, sa, wide / 2, th / 2),
				lines, wide, bx, top, ca, sa
	end
	local b = {math.huge, math.huge, -math.huge, -math.huge}
	for _, p in ipairs({{bx, top}, {bx + wide, top}, {bx, top - th}, {bx + wide, top - th}}) do
		local qx, qy = x + p[1] * ca - p[2] * sa, y + p[1] * sa + p[2] * ca
		b = {math.min(b[1], qx), math.min(b[2], qy), math.max(b[3], qx),
			math.max(b[4], qy)}
	end
	return b, lines, wide, bx, top, ca, sa
end

-- A page's content: paper mm, y up; its lines' segments and its texts'
-- boxes kept ({x0, y0, x1, y1}; a turned text's rectangle too, rot_box),
-- in 5 mm cells too (by the bounding box): c.free and c.seg_free (the
-- markers and the labels placed off them; a turned text by its rectangle)
local function canvas()
	local out, cur, fill, stroke, width = {}, nil, nil, nil, nil
	local c = {segs = {}, boxes = {}}
	local cells, stamp = {}, 0
	local function index(o, x0, y0, x1, y1)
		local i0, i1 = cells_of(math.min(x0, x1), math.max(x0, x1))
		local j0, j1 = cells_of(math.min(y0, y1), math.max(y0, y1))
		for i = i0, i1 do
			for j = j0, j1 do
				local t = cells[i * 1000 + j]
				if not t then
					t = {}
					cells[i * 1000 + j] = t
				end
				t[#t + 1] = o
			end
		end
	end
	local function seg(s)
		c.segs[#c.segs + 1] = s
		index(s, s[1], s[2], s[3], s[4])
	end
	function c.add_box(b)
		b.box = true
		c.boxes[#c.boxes + 1] = b
		index(b, b[1], b[2], b[3], b[4])
	end
	-- Whether a box b meets a text's box (lines: or a line; "steep": or a
	-- line but a run's crossing it at 45 degrees or more, b level), or a
	-- segment sg a text's box (not an arrowhead's within 3 mm of its
	-- start): each in the cells of x0..x1, y0..y1 once (count: how many
	-- boxes sg crosses)
	local function hit(x0, y0, x1, y1, b, lines, sg, count)
		stamp = stamp + 1
		local n = 0
		local i0, i1 = cells_of(math.min(x0, x1), math.max(x0, x1))
		local j0, j1 = cells_of(math.min(y0, y1), math.max(y0, y1))
		for i = i0, i1 do
			for j = j0, j1 do
				local t = cells[i * 1000 + j]
				for n = 1, t and #t or 0 do
					local o = t[n]
					if o.k ~= stamp then
						o.k = stamp
						if sg then
							-- (not an arrowhead's by its start: bundled runs' tips side
							-- by side)
							if o.box and seg_in_box(sg, o) and not (o.arrow and
									geom.len(math.max(o[1] - sg[1], 0, sg[1] - o[3]),
									math.max(o[2] - sg[2], 0, sg[2] - o[4])) < 3) then
								if not count then
									return true
								end
								n = n + 1
							end
						elseif o.box then
							if meet(o, b) then
								return true
							end
						elseif lines and not (lines == "steep" and o.run and
								math.abs(o[4] - o[2]) >= math.abs(o[3] - o[1])) and seg_in_box(o, b) then
							return true
						end
					end
				end
			end
		end
		return count and n or false
	end
	function c.free(b, lines)
		return not hit(b[1], b[2], b[3], b[4], b, lines)
	end
	function c.seg_free(sg)
		return not hit(sg[1], sg[2], sg[3], sg[4], nil, false, sg)
	end
	-- ([FP_PDF_RUN_LABEL_FRAME] how many texts' boxes sg crosses)
	function c.seg_count(sg)
		return hit(sg[1], sg[2], sg[3], sg[4], nil, false, sg, true)
	end
	local function flush()
		if cur then
			out[#out + 1] = "S\n"
			cur = nil
		end
	end
	function c.put(s)
		flush()
		out[#out + 1] = s
	end
	function c.fill_rgb(col)
		local s = P.rgb(col)
		if s ~= fill then
			c.put(s .. "\n")
			fill = s
		end
	end
	function c.stroke_rgb(col, w)
		local s = P.rgb(col, true)
		if s ~= stroke or w ~= width then
			c.put(s .. " " .. P.n(w) .. " w\n")
			stroke, width = s, w
		end
	end
	-- A line, joined to the last where it starts at its end
	function c.line(ax, ay, bx, by, col, w)
		seg({ax, ay, bx, by})
		c.stroke_rgb(col, w)
		local a, b = P.n(ax) .. " " .. P.n(ay), P.n(bx) .. " " .. P.n(by)
		if cur ~= a then
			flush()
			out[#out + 1] = a .. " m "
		end
		out[#out + 1] = b .. " l "
		cur = b
	end
	function c.poly(pts, col)
		c.fill_rgb(col)
		local t = {}
		for i, p in ipairs(pts) do
			t[i] = P.n(p[1]) .. " " .. P.n(p[2]) .. (i == 1 and " m" or " l")
		end
		c.put(table.concat(t, " ") .. " h f\n")
	end
	function c.rect(x0, y0, x1, y1, col, w)
		for _, s in ipairs({{x0, y0, x1, y0}, {x1, y0, x1, y1}, {x1, y1, x0, y1},
				{x0, y1, x0, y0}}) do
			seg(s)
		end
		c.stroke_rgb(col, w)
		c.put(P.n(x0) .. " " .. P.n(y0) .. " " .. P.n(x1 - x0) .. " " ..
				P.n(y1 - y0) .. " re S\n")
	end
	-- A text block (block()): its lines left aligned (centred: centre),
	-- the block aligned to x, y by ha, va (magic's), turned deg
	function c.text(x, y, text, em, col, deg, ha, va, centre, bold)
		c.fill_rgb(col)
		local b, lines, wide, bx, top, ca, sa = layout(x, y, text, em, deg, ha, va, bold)
		local pitch = 1.25 * em
		c.add_box(b)
		for i, l in ipairs(lines) do
			local lx = bx + (centre == "right" and wide - l.w or centre and (wide - l.w) / 2 or 0)
			local ly = top - P.CAP * em - (i - 1) * pitch
			c.put(P.text(x + lx * ca - ly * sa, y + lx * sa + ly * ca, em, l.s, deg,
					l.tz, bold))
		end
	end
	-- The graphics state back (the clip's Q): its colours and width too
	function c.restore()
		c.put("Q\n")
		fill, stroke, width = nil, nil, nil
	end
	function c.done()
		flush()
		return table.concat(out)
	end
	return c
end

-- A colour's {r, g, b}: an int 0xrrggbb or a magic.Color (read once:
-- each read is a call into the engine)
local function rgb(v)
	if type(v) == "number" then
		return {math.floor(v / 65536) % 256 / 255, math.floor(v / 256) % 256 / 255,
				v % 256 / 255}
	end
	local cc = job.colors
	if not cc[v] then
		cc[v] = {v.r, v.g, v.b}
	end
	return cc[v]
end

local function whiter(c, a)
	return {c[1] + (1 - c[1]) * a, c[2] + (1 - c[2]) * a, c[3] + (1 - c[3]) * a}
end

-- The plan's settings for the layer at 1:n, and its collection, once a
-- scale
local function elec_at(n, ck)
	local k = ck or n
	if not job.elec[k] then
		local over = {}
		for k, v in pairs(E.settings()) do
			over[k] = v
		end
		-- All circuits, no warnings; on the drawing a box's label and a run's
		-- circuit and cable, "1: ML 1.5 mm2 x3" (E.elec_collect has them as
		-- a PDF's), the legend; [FP_PDF_SIGNALS] a run's control tokens
		-- "S(A) 2T(B)" under them, the legend's notation and group lines
		over.el_circuit, over.el_warn, over.el_labels = 0, 0, 2 + 4 + 128
		over.el_signals = true
		-- ([FP_MULTI_BOARD] the circuits listed by board: the Boards table)
		over.el_no_circuits = true
		-- (its lines wrapped to a column's width at the text's size, A4's
		-- at most: [FP_PDF_LIST_COLUMNS] its columns in a half)
		over.el_legend_w = math.min(LEGEND_W, LEGEND_A4) * n
		over.el_text, over.el_sym, over.el_text_min = TEXT_MM * n, SYM_MM * n, MIN_MM * n
		-- (a line's width as block() squeezes it at most: its labels placed
		-- at the PDF's size)
		over.el_least_w = function(s)
			return P.width(P.winansi(s)) * MIN_MM * n
		end
		-- ([FP_PDF_RUN_LABEL_FRAME] once the pages are known, each run's
		-- labels inside its pages' drawings: plan_pages)
		over.el_frames = job.drawings and job.drawings[k]
		over.el_heads = job.heads and job.heads[k]
		-- ([FP_PDF_OVERVIEW] by key ck, a page's own collect: the overview's,
		-- for its runs and boxes alone)
		over.el_only = job.only and job.only[k]
		local L = E.elec_collect(over, PX_MM * n)
		-- (each owner's first line's colour: a run's marker's)
		L.colors = {}
		for _, l in ipairs(L.lines) do
			L.colors[l[6]] = L.colors[l[6]] or rgb(l[5])
		end
		job.elec[k] = L
	end
	return job.elec[k]
end

-- A box's name in the PDF: its label, else [FP_AUTO_BOX_LABEL] its auto
-- label "4-*257" (long: and its own name where it has one, "4-*257 Hall")
local function box_text(id, long)
	local d = E.doc
	local l = el.box_label(d.ents, id)
	local name = d.ents[id] and d.ents[id].strs.name or ""
	return l ~= "" and l or el.box_label(d.ents, id, true) ..
			(long and name ~= "" and " " .. name or "")
end

-- **A page's frame at 1:n** round plan x0..x1, z0..z1: the paper, its
-- drawing's rectangle, the plan's middle at its middle
local function frame(pg, land, n, cx, cz)
	local w, h = land and PH or PW, land and PW or PH
	local d = {MARGIN, MARGIN + STRIP, w - MARGIN, h - MARGIN}
	if job.elec_mode then
		d = {d[1] + BAND, d[2] + BAND, d[3] - BAND, d[4] - BAND}
	end
	pg.w, pg.h, pg.d, pg.n, pg.land, pg.cx, pg.cz = w, h, d, n, land, cx, cz
	pg.cols = math.max(1, math.floor((d[3] - d[1]) / CELL + 0.5))
	pg.rows = math.max(1, math.floor((d[4] - d[2]) / CELL + 0.5))
end

local function fit(pg, x0, z0, x1, z1, scales)
	local bw, bh = x1 - x0 + 2 * PAD, z1 - z0 + 2 * PAD
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	local order = bw > bh and {true, false} or {false, true}
	for _, n in ipairs(scales) do
		for _, land in ipairs(order) do
			frame(pg, land, n, cx, cz)
			if bw / n <= pg.d[3] - pg.d[1] and bh / n <= pg.d[4] - pg.d[2] then
				return true
			end
		end
	end
	frame(pg, order[1], scales[#scales], cx, cz)
end

-- A polygon clipped to a box {x0, z0, x1, z1} (an edge at +-math.huge
-- none)
local function clip(pts, b)
	for _, e in ipairs({{-1, 0, -b[1]}, {0, -1, -b[2]}, {1, 0, b[3]}, {0, 1, b[4]}}) do
		pts = geom.clip(pts, {}, e[1], e[2], e[3])
	end
	return pts
end

-- [FP_PDF_ROOM_SPLIT] **A room's pages**: one at the finest of the fit's
-- scales where it fits (either way; [FP_PDF_SCALE_STEPS] Sparse 1:20,
-- 1:25; Normal 1:25 to 1:50); too big for the last,
-- the fewest parts of a grid at the last, the room's extent and PAD cut
-- into equal windows overlapping by OVERLAP, top row first, each a page
-- "name (k/n)" round its window. A part's cut (its window less the
-- overlap's half; none at the room's outer edges) holds its boxes, and its
-- poly (the room in its cut) is where its runs' markers go; a part with
-- none of the room (an L's corner) no page, the rest numbered k/n.
-- ([FP_PDF_PAGE_SETUP] a page's rooms' polys by id, polys: on a room
-- page, several on a shared one)
local function room_parts(rm, x0, z0, x1, z1)
	local pts = E.room_data[rm.id].pts
	local pg = {kind = "room", title = rm.name, polys = {[rm.id] = pts}}
	if fit(pg, x0, z0, x1, z1, ROOM_SCALES) then
		return {pg}
	end
	local bw, bh, n = x1 - x0 + 2 * PAD, z1 - z0 + 2 * PAD, ROOM_SCALES[#ROOM_SCALES]
	local best
	for _, land in ipairs({true, false}) do
		frame(pg, land, n, 0, 0)
		local c = math.ceil((bw - OVERLAP) / ((pg.d[3] - pg.d[1]) * n - OVERLAP))
		local r = math.ceil((bh - OVERLAP) / ((pg.d[4] - pg.d[2]) * n - OVERLAP))
		-- (of as many, the room's longer side cut)
		if not best or c * r < best.c * best.r or c * r == best.c * best.r and
				(bw > bh and c > best.c or bw <= bh and r > best.r) then
			best = {land = land, c = c, r = r}
		end
	end
	local c, r, ov = best.c, best.r, OVERLAP
	local pw, ph = (bw + (c - 1) * ov) / c, (bh + (r - 1) * ov) / r
	local parts = {}
	for j = 0, r - 1 do
		for i = 0, c - 1 do
			local wx, wz = x0 - PAD + i * (pw - ov), z1 + PAD - j * (ph - ov)
			local cut = {i == 0 and -math.huge or wx + ov / 2,
				j == r - 1 and -math.huge or wz - ph + ov / 2,
				i == c - 1 and math.huge or wx + pw - ov / 2, j == 0 and math.huge or wz - ov / 2}
			local poly = clip(pts, cut)
			local p = {kind = "room", cut = cut, polys = {[rm.id] = poly}}
			if #poly >= 3 and geom.area(poly) > 1 then
				frame(p, best.land, n, wx + pw / 2, wz - ph / 2)
				parts[#parts + 1] = p
			end
		end
	end
	for k, p in ipairs(parts) do
		p.title = rm.name .. " (" .. k .. "/" .. #parts .. ")"
	end
	return parts
end

-- Plan mm to the page's paper mm
local function px(pg, x, z)
	return (pg.d[1] + pg.d[3]) / 2 + (x - pg.cx) / pg.n,
			(pg.d[2] + pg.d[4]) / 2 + (z - pg.cz) / pg.n
end

-- [FP_PDF_PAGE_SETUP] A page's rooms (parts) on the paper, a list (none
-- on the overview); whether a paper point is in one of them
local function paper_rooms(pg)
	local out = {}
	for _, poly in pairs(pg.polys or {}) do
		local q = {}
		for i, p in ipairs(poly) do
			q[i] = {px(pg, p[1], p[2])}
		end
		out[#out + 1] = q
	end
	return out
end
local function in_rooms(rooms, x, y)
	for _, q in ipairs(rooms) do
		if geom.point_in_polygon(x, y, q) then
			return true
		end
	end
	return false
end

-- The grid cell of a paper point, "C3": letters left to right, numbers
-- top down
local function cell(pg, x, y)
	local d = pg.d
	local c = math.max(1, math.min(pg.cols, math.floor((x - d[1]) /
			((d[3] - d[1]) / pg.cols)) + 1))
	local r = math.max(1, math.min(pg.rows, math.floor((d[4] - y) /
			((d[4] - d[2]) / pg.rows)) + 1))
	return string.char(64 + c) .. r
end

-- Where a polyline first crosses a polygon's edges (after its first mm):
-- the point and the direction there, and the index of the point after it
-- (leaving: a curve that goes out of it from its first point, as a run
-- straight out through its box's wall does, crosses there; not leaving,
-- one that goes in from there)
local function crossing(pts, poly, leaving)
	local l1 = geom.len(pts[2][1] - pts[1][1], pts[2][2] - pts[1][2])
	if l1 > 0 then
		local f = math.min(1, 2 / l1)
		local ux, uz = (pts[2][1] - pts[1][1]) / l1, (pts[2][2] - pts[1][2]) / l1
		local inside = geom.point_in_polygon(pts[1][1] + ux * l1 * f,
				pts[1][2] + uz * l1 * f, poly)
		if inside ~= leaving and geom.point_in_polygon(pts[1][1] - ux,
				pts[1][2] - uz, poly) == leaving then
			return pts[1][1], pts[1][2], ux, uz, 2
		end
	end
	for j = 2, #pts do
		local p, q = pts[j - 1], pts[j]
		local rx, rz = q[1] - p[1], q[2] - p[2]
		local best
		for i = 1, #poly do
			local a, b = poly[i], poly[i % #poly + 1]
			local sx, sz = b[1] - a[1], b[2] - a[2]
			local den = rx * sz - rz * sx
			if den ~= 0 then
				local ax, az = a[1] - p[1], a[2] - p[2]
				local t, u = (ax * sz - az * sx) / den, (ax * rz - az * rx) / den
				if t >= 0 and t <= 1 and u >= 0 and u <= 1 and (j > 2 or
						t * geom.len(rx, rz) > 1) and (not best or t < best) then
					best = t
				end
			end
		end
		local l = geom.len(rx, rz)
		if best and l > 0 then
			return p[1] + rx * best, p[2] + rz * best, rx / l, rz / l, j
		end
	end
end

-- The architecture of the floor on a page: the room floors, the cut faces
-- (lowest first) and the plan's lines (the room labels last:
-- room_labels); dimmed under the layer as the plan view dims it
local function draw_architecture(c, pg)
	local d = E.doc
	local aw, ao = 0, 0
	if job.elec_mode then
		aw, ao = E.elec_dim_alphas()
	end
	-- (none off the page, as the lines)
	local function poly(pts, col)
		local t, x0, y0, x1, y1 = {}, math.huge, math.huge, -math.huge, -math.huge
		for i, p in ipairs(pts) do
			local x, y = px(pg, p[1], p[2])
			t[i] = {x, y}
			x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x),
					math.max(y1, y)
		end
		if #t >= 3 and x1 >= pg.d[1] and x0 <= pg.d[3] and y1 >= pg.d[2] and
				y0 <= pg.d[4] then
			c.poly(t, col)
		end
	end
	for id, r in pairs(E.room_data) do
		local e = d.ents[id]
		-- (the technical look's as its shader has it: 0.92 grey)
		local col = whiter(S.plan_look == 2 and {0.92, 0.92, 0.92} or
				whiter(rgb(M.cap_rgb(e.ints.mat_floor)), 0.45), aw)
		for _, pts in ipairs(r.floor or {r.pts}) do
			poly(pts, col)
		end
	end
	local caps = {}
	for i, cp in ipairs(E.plan_caps or {}) do
		caps[i] = cp
	end
	table.sort(caps, function(a, b) return a.h < b.h end)
	-- (objects hidden in the Electrical view not drawn, as there)
	local hidden = job.elec_mode and E.settings().el_objects == 3
	for _, cp in ipairs(caps) do
		-- (an object's in the technical look as rebuild.lua's cap() has it
		-- there: cap_rgb's grey, darker through the cut)
		local f = cp.cut and 0.7 or 0.9
		local col = whiter(cp.object and job.elec_mode and {0.604 * f, 0.604 * f, 0.604 * f} or
				rgb(cp.col), aw)
		if not (cp.object and hidden) then
			-- ([FP_PDF_OBJECTS_FAINT] an object's much nearer white: a pale
			-- shape, the walls' cut faces as before)
			poly(cp.pts, cp.object and whiter(whiter(col, ao), OBJ_FILL) or col)
		end
	end
	-- [FP_PDF_STUDS] Electrical's with its View panel's Framing on (as the
	-- plan view: framing.lua's E.framing_2d): the studs and battens
	-- Structure lays out outlined thin in white over the walls' cut faces,
	-- under their edges; none off the page; no seg(): the labels may sit
	-- over them. Logged: each wall's count
	if job.elec_mode and E.settings().el_framing == 1 then
		local ws = {}
		c.stroke_rgb({1, 1, 1}, 0.1)
		for id, wl in pairs(E.framing(S.layout).walls) do
			for _, m in ipairs(wl.members) do
				if m.k == "stud" or m.k == "batten" then
					local t, x0, y0, x1, y1 = {}, math.huge, math.huge, -math.huge, -math.huge
					for i, p in ipairs(E.framing_corners(wl.f, m)) do
						local x, y = px(pg, p[1], p[2])
						t[i] = P.n(x) .. " " .. P.n(y) .. (i == 1 and " m" or " l")
						x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x),
								math.max(y1, y)
					end
					if x1 >= pg.d[1] and x0 <= pg.d[3] and y1 >= pg.d[2] and y0 <= pg.d[4] then
						c.put(table.concat(t, " ") .. " h S\n")
						ws[id] = (ws[id] or 0) + 1
					end
				end
			end
		end
		local l = {}
		for id, n in pairs(ws) do
			l[#l + 1] = id .. "=" .. n
		end
		table.sort(l)
		log:info(string.format("fp pdf: studs page %d: %s", pg.no, table.concat(l, " ")))
	end
	-- (the dashes as a picture's, at the paper's pixel: overlay.lua; an
	-- object's outline thin and light grey; in Electrical a door's or
	-- window's symbol the other looks' grey, not the technical look's blue:
	-- blue there is a circuit's)
	if M.plan_lines then
		local x0, y0, x1, y1 = pg.d[1], pg.d[2], pg.d[3], pg.d[4]
		M.plan_lines(function(ax, az, bx, bz, col, object)
			local a1, a2 = px(pg, ax, az)
			local b1, b2 = px(pg, bx, bz)
			if not (a1 < x0 and b1 < x0 or a1 > x1 and b1 > x1 or a2 < y0 and
					b2 < y0 or a2 > y1 and b2 > y1) then
				if object == true then
					c.line(a1, a2, b1, b2, OBJ_LINE, 0.1)
				elseif object == "symbol" and job.elec_mode then
					c.line(a1, a2, b1, b2, {0.2, 0.2, 0.25}, 0.18)
				else
					c.line(a1, a2, b1, b2, rgb(col), 0.18)
				end
			end
		end)
	end
end

-- [FP_PDF_OBJECTS_FAINT] Electrical's in the technical look whatever the
-- view's (S.plan_look 2 while it is drawn: the floors' colours, cap_rgb,
-- and the doors' and windows' lines read it), the plan's in the view's;
-- the look back after it (and after an error: step()'s pcall)
local function architecture(c, pg)
	local look = S.plan_look
	S.plan_look = job.elec_mode and 2 or look
	draw_architecture(c, pg)
	S.plan_look = look
end

-- Paper offsets from a point outward, nearest first, 1.5 mm apart, 45 mm
-- out at most
local OFFSETS = {}
for i = -30, 30 do
	for j = -30, 30 do
		OFFSETS[#OFFSETS + 1] = {i * 1.5, j * 1.5}
	end
end
table.sort(OFFSETS, function(a, b)
	local p, q = a[1] ^ 2 + a[2] ^ 2, b[1] ^ 2 + b[2] ^ 2
	return p ~= q and p < q or p == q and (a[2] ~= b[2] and a[2] > b[2] or
			a[2] == b[2] and a[1] < b[1])
end)

-- [FP_PDF_ROOM_LABELS] **The room labels**, last (against all else on
-- the page; the page's rooms first), the name alone (the area is page
-- 1's): at the first point from its centroid outward where its box is in
-- its room and on the drawing and crosses no line or text drawn nor the
-- room's edge (a dashed line's gaps, under 3 mm, narrower than the box);
-- else at the centroid
-- simplified: the filled faces (a wall's cut, an object's) not tested,
-- their outlines and the room's edge are
local function room_labels(c, pg)
	local d = E.doc
	-- (paler under the layer)
	local lc = job.elec_mode and {0.7, 0.7, 0.72} or GREY
	local ids, on = {}, pg.polys or {}
	for id in pairs(E.room_data) do
		ids[#ids + 1] = id
	end
	table.sort(ids, function(a, b)
		if not on[a] ~= not on[b] then
			return on[a] ~= nil
		end
		return a < b
	end)
	local pip = geom.point_in_polygon
	for _, id in ipairs(ids) do
		local r, name = E.room_data[id], d.ents[id].strs.name
		local poly, edges = {}, {}
		local x0, y0, x1, y1 = pg.d[1], pg.d[2], pg.d[3], pg.d[4]
		local rx0, ry0, rx1, ry1 = math.huge, math.huge, -math.huge, -math.huge
		for i, p in ipairs(r.pts) do
			local x, y = px(pg, p[1], p[2])
			poly[i] = {x, y}
			rx0, ry0, rx1, ry1 = math.min(rx0, x), math.min(ry0, y), math.max(rx1, x),
					math.max(ry1, y)
		end
		for i, p in ipairs(poly) do
			local q = poly[i % #poly + 1]
			edges[i] = {p[1], p[2], q[1], q[2]}
		end
		-- (the box in the drawing and the room's extent)
		x0, y0, x1, y1 = math.max(x0, rx0), math.max(y0, ry0), math.min(x1, rx1),
				math.min(y1, ry1)
		-- (a part's room from the middle of its part)
		local cx, cy = px(pg, geom.centroid(on[id] and #on[id] > 0 and on[id] or r.pts))
		local _, w, h = block(name, 3)
		-- its box round a point: cap to descender, 1 mm round
		local l, dn, up = w / 2 + 1, h / 2 + P.DESC * 3 + 1, h / 2 + 1
		local b = {0, 0, 0, 0}
		local x, y, found = cx, cy, false
		for _, o in ipairs(OFFSETS) do
			local ox, oy = cx + o[1], cy + o[2]
			b[1], b[2], b[3], b[4] = ox - l, oy - dn, ox + l, oy + up
			if b[1] >= x0 and b[2] >= y0 and b[3] <= x1 and b[4] <= y1 and
					pip(b[1], b[2], poly) and pip(b[3], b[2], poly) and
					pip(b[1], b[4], poly) and pip(b[3], b[4], poly) then
				found = true
				for _, e in ipairs(edges) do
					found = found and not seg_in_box(e, b)
				end
				if found and c.free(b, true) then
					x, y = ox, oy
					break
				end
				found = false
			end
		end
		c.text(x, y, name, 3, lc, 0, magic.HA_CENTER, magic.VA_CENTER, true)
		local tb = c.boxes[#c.boxes]
		log:info(string.format("fp pdf: room label page %d: %s %.2f %.2f %.2f %.2f%s",
				pg.no, name, tb[1], tb[2], tb[3], tb[4], found and "" or " centroid"))
	end
end

-- The scale bar: a round number of metres, 60 mm at most, in four
local function scale_bar(c, x, y, n)
	local m = 0.5
	for _, v in ipairs({1, 2, 5, 10, 20, 50}) do
		if v * 1000 / n <= 60 then
			m = v
		end
	end
	local l = m * 1000 / n
	for k = 0, 3 do
		local a, b = x + l * k / 4, x + l * (k + 1) / 4
		if k % 2 == 0 then
			c.poly({{a, y}, {b, y}, {b, y + 1.5}, {a, y + 1.5}}, BLACK)
		end
	end
	c.rect(x, y, x + l, y + 1.5, BLACK, 0.2)
	c.text(x, y - 1, "0", 2.5, BLACK, 0, magic.HA_CENTER, VA_T)
	c.text(x + l, y - 1, (m < 1 and "0.5" or tostring(m)) .. " m", 2.5, BLACK, 0,
			magic.HA_CENTER, VA_T)
end

-- The frame, the title strip (the page's name; the plan and the floor;
-- the scale bar and the scale; "Page N / M") and the grid's letters and
-- numbers round the drawing
local function strip(c, pg, title)
	local w, h = pg.w, pg.h
	c.rect(MARGIN, MARGIN, w - MARGIN, h - MARGIN, BLACK, 0.35)
	c.line(MARGIN, MARGIN + STRIP, w - MARGIN, MARGIN + STRIP, BLACK, 0.35)
	-- ([FP_PDF_PAGE_SETUP] a shared page's names: up to the scale bar as
	-- drawn (block()'s squeeze), at 4 mm down to the subtitle's 2.5 by
	-- 0.1, then cut by a character with "...")
	local room, em = w / 2 - 17 - (MARGIN + 3) - 3, 4
	local function wide(t)
		return select(2, block(t, em, true))
	end
	while em > 2.55 and wide(title) > room do
		em = em - 0.1
	end
	if wide(title) > room then
		repeat
			title = title:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
		until title == "" or wide(title .. "...") <= room
		title = title .. "..."
	end
	c.text(MARGIN + 3, MARGIN + 8, title, em, BLACK, 0, HA_L, magic.VA_BOTTOM, false,
			true)
	c.text(MARGIN + 3, MARGIN + 3, job.subtitle, 2.5, BLACK, 0, HA_L, VA_B)
	local right = (pg.n and "Scale 1:" .. pg.n .. "\n" or "") .. "Page " .. pg.no ..
			" / " .. #job.pages
	c.text(w - MARGIN - 3, MARGIN + 3, right, 3, BLACK, 0, HA_R, VA_B)
	if pg.n then
		scale_bar(c, w / 2 - 15, MARGIN + 7, pg.n)
	end
	if pg.n and job.elec_mode then
		local d = pg.d
		c.rect(d[1] - BAND, d[2] - BAND, d[3] + BAND, d[4] + BAND, BLACK, 0.25)
		c.rect(d[1], d[2], d[3], d[4], BLACK, 0.25)
		local cw, ch = (d[3] - d[1]) / pg.cols, (d[4] - d[2]) / pg.rows
		for k = 0, pg.cols - 1 do
			local x = d[1] + cw * k
			if k > 0 then
				c.line(x, d[2] - BAND, x, d[2], BLACK, 0.25)
				c.line(x, d[4], x, d[4] + BAND, BLACK, 0.25)
			end
			for _, y in ipairs({d[2] - BAND / 2, d[4] + BAND / 2}) do
				c.text(x + cw / 2, y, string.char(65 + k), 3, BLACK, 0, magic.HA_CENTER,
						magic.VA_CENTER)
			end
		end
		for k = 0, pg.rows - 1 do
			local y = d[4] - ch * k
			if k > 0 then
				c.line(d[1] - BAND, y, d[1], y, BLACK, 0.25)
				c.line(d[3], y, d[3] + BAND, y, BLACK, 0.25)
			end
			for _, x in ipairs({d[1] - BAND / 2, d[3] + BAND / 2}) do
				c.text(x, y - ch / 2, tostring(k + 1), 3, BLACK, 0, magic.HA_CENTER,
						magic.VA_CENTER)
			end
		end
	end
end

-- [FP_PDF_ROOM_SPLIT] **A box's label on a page**, after the runs'
-- texts and the labels before it: where the screen put it, unless it
-- meets a text drawn or a box's symbol (syms: paper segments), or ends
-- where its line (below) could not be drawn; then at the nearest spot
-- (OFFSETS) on the drawing off the page's lines and texts whose line is
-- drawable, else where it was ("unplaced"). Ending more than 8 mm from
-- its symbol (at sx, sy), a thin dark grey line to it from the text's
-- nearest edge, to 1.3 symbol units off its middle (symbol_ends' circle),
-- as the markers' lines: LEAD_NEAR at most, crossing no text (none else).
-- [FP_AUTO_BOX_LABEL] A named unlabelled box's ("4-*257 Hall", the
-- collect's) so where it needs no line, else its short text ("4-*257").
-- [FP_PDF_SIGNALS] texts: the ones to try, longest first ("4-*257 Hall
-- h1480", "4-*257 h1480", "4-*257"): each where it needs no line, the last
-- anywhere its line reaches
local function box_label(c, pg, t, syms, sx, sy, texts)
	local d = pg.d
	local em, deg = t[4] / pg.n, -t[6]
	local x, y = px(pg, t[1], t[2])
	-- (the line from a box b: its ends and length; whether it may be drawn)
	local function lead(bb)
		local nx, ny = nearest(bb, sx, sy)
		local l = geom.len(nx - sx, ny - sy)
		local r = 1.3 * SYM_MM / math.max(l, 1e-6)
		return {nx, ny, sx + (nx - sx) * r, sy + (ny - sy) * r}, l
	end
	local function ok(sg, l, most)
		return l <= 8 or l <= most and c.seg_free(sg)
	end
	-- A text's box, its spot's offset, whether it had to move, whether it
	-- found a spot: its line most long at most
	local function place(text, most)
		local b = layout(x, y, text, em, deg, t[7], t[8])
		local sg0, l0 = lead(b)
		-- ([FP_PDF_SIGNALS] off the drawing too: a longer text cut there)
		local hit = not c.free(b, false) or not ok(sg0, l0, most) or b[1] < d[1] or
				b[2] < d[2] or b[3] > d[3] or b[4] > d[4]
		for _, sg in ipairs(syms) do
			hit = hit or seg_in_box(sg, b)
		end
		if not hit then
			return b, 0, 0, false, true
		end
		-- (past a spot this far no line is short enough: the label's
		-- diagonal and its distance out)
		local reach = most + l0 + geom.len(b[3] - b[1], b[4] - b[2])
		for _, o in ipairs(OFFSETS) do
			if geom.len(o[1], o[2]) > reach then
				break
			end
			local q = moved(b, o[1], o[2], 0.3)
			local sg, l = lead(moved(b, o[1], o[2], 0))
			if l <= most and q[1] >= d[1] and q[2] >= d[2] and q[3] <= d[3] and q[4] <= d[4] and
					c.free(q, true) and ok(sg, l, most) then
				return b, o[1], o[2], true, true
			end
		end
		return b, 0, 0, true, false
	end
	local u = {}
	for _, s in ipairs(texts) do
		u[#u + 1] = s ~= u[#u] and s or nil
	end
	local text, b, ox, oy, hit, found
	for i, s in ipairs(u) do
		text = s
		b, ox, oy, hit, found = place(s, i < #u and 8 or LEAD_NEAR)
		if found then
			break
		end
	end
	-- (its line tested before its text is in the way)
	b = moved(b, ox, oy, 0)
	local sg, far = lead(b)
	local line = far > 8 and ok(sg, far, LEAD_NEAR)
	c.text(x + ox, y + oy, text, em, rgb(t[5]), deg, t[7], t[8])
	if line then
		c.line(sg[1], sg[2], sg[3], sg[4], LEAD, 0.15)
	end
	local moved = ox ~= 0 or oy ~= 0
	log:info(string.format("fp pdf: box label page %d: %.2f %.2f %.2f %.2f %.2f %.2f%s%s: %s",
			pg.no, b[1], b[2], b[3], b[4], sx, sy, moved and " moved" or hit and " unplaced" or "",
			line and " leader" or "", text))
end

-- A marker's arrowhead, its tip at tx, ty pointing ux, uy: its triangle
-- and the triangle's box
local function arrowhead(tx, ty, ux, uy)
	local tri = {{tx, ty}, {tx - ux * 2.2 - uy * 0.9, ty - uy * 2.2 + ux * 0.9},
		{tx - ux * 2.2 + uy * 0.9, ty - uy * 2.2 - ux * 0.9}}
	return tri, {math.min(tri[1][1], tri[2][1], tri[3][1]), math.min(tri[1][2], tri[2][2],
		tri[3][2]), math.max(tri[1][1], tri[2][1], tri[3][1]), math.max(tri[1][2],
		tri[2][2], tri[3][2]), arrow = true}
end

-- **The runs leaving a page** (to a box not on it), by id: each one's
-- box it goes to and that box, its curve from the page's box, its other
-- box's room's outline (poly); where it leaves, mx, mz going ux, uz: its
-- crossing out of the page's room (part), j the point after it, else
-- where it leaves the page, else its end; there on the paper, tx, ty, on
-- the drawing: a marker's arrowhead's tip
local function exits(pg, L)
	local d, byid = E.doc, job.boxes
	local x0, y0, x1, y1 = pg.d[1], pg.d[2], pg.d[3], pg.d[4]
	local out, ids, rooms = {}, {}, paper_rooms(pg)
	for id in pairs(pg.runs) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local e, pts = d.ents[id], L.drawn[id]
		local own = pg.boxes[e.ints.a] and e.ints.a or e.ints.b
		local other = own == e.ints.a and e.ints.b or e.ints.a
		local ob = d.ents[other]
		local poly = pg.polys and pg.polys[job.box_room[own]] or job.box_room[other] and
				E.room_data[job.box_room[other]].pts
		-- ([FP_BOARD_RUN_MARK] a cut board run none: its mark instead)
		if pts and #pts >= 2 and ob and not pg.boxes[other] and not L.cuts[id] and
				(poly or ob.ints.layout ~= S.layout) then
			local b = byid[own]
			if geom.len(pts[#pts][1] - b.x, pts[#pts][2] - b.z) <
					geom.len(pts[1][1] - b.x, pts[1][2] - b.z) then
				local r = {}
				for k = #pts, 1, -1 do
					r[#r + 1] = pts[k]
				end
				pts = r
			end
			local mx, mz, ux, uz, j
			if poly then
				mx, mz, ux, uz, j = crossing(pts, poly, pg.polys ~= nil)
			end
			-- ([FP_PDF_PAGE_SETUP] on a shared page on through the page's
			-- other rooms it goes into after leaving one (the first it meets
			-- along it; its other box is in none): its crossing out of the
			-- last; j an index of pts still)
			local left = {[poly or 0] = true}
			while j and pg.polys do
				local sub, at, nxt = {{mx, mz}}, {0}, nil
				for k = j, #pts do
					sub[#sub + 1] = pts[k]
					at[#sub] = at[#sub - 1] + geom.len(pts[k][1] - sub[#sub - 1][1], pts[k][2] -
							sub[#sub - 1][2])
				end
				for _, q in pairs(pg.polys) do
					if not left[q] then
						local ex, ez, _, _, ej = crossing(sub, q, false)
						local d = ex and at[ej - 1] + geom.len(ex - sub[ej - 1][1], ez - sub[ej - 1][2])
						nxt = d and (not nxt or d < nxt[5]) and {q, ex, ez, j + ej - 2, d} or nxt
					end
				end
				if not nxt then
					break
				end
				left[nxt[1]] = true
				sub = {{nxt[2], nxt[3]}}
				for k = nxt[4], #pts do
					sub[#sub + 1] = pts[k]
				end
				local ox, oz, vx, vz, oj = crossing(sub, nxt[1], true)
				if not ox then
					break
				end
				mx, mz, ux, uz, j = ox, oz, vx, vz, nxt[4] + oj - 2
			end
			if not mx then
				-- (where it leaves the page, else its end)
				local p, q = pts[#pts - 1], pts[#pts]
				for k = 2, #pts do
					local a1, a2 = px(pg, pts[k][1], pts[k][2])
					if a1 < x0 or a1 > x1 or a2 < y0 or a2 > y1 then
						p, q = pts[k - 1], pts[k]
						break
					end
				end
				local l = math.max(1e-6, geom.len(q[1] - p[1], q[2] - p[2]))
				mx, mz, ux, uz = q[1], q[2], (q[1] - p[1]) / l, (q[2] - p[2]) / l
			end
			local tx, ty = px(pg, mx, mz)
			-- [FP_PDF_RUN_LABEL_FRAME] (the user's) on a room's page its spots
			-- further out along it past its crossing, every OUT_STEP mm on the
			-- paper, out of its room (part) and on the drawing, {x, y, ux, uy}
			-- ([FP_PDF_EXITS_MARGIN] its arrowhead's base's corners out too)
			local spots = {}
			if j and pg.polys then
				-- ([FP_PDF_PAGE_SETUP] out of every room on the page)
				local function inside(qx, qy)
					return in_rooms(rooms, qx, qy)
				end
				local ax, ay = tx, ty
				local t, done = OUT_STEP, false
				for k = j, #pts do
					local bx, by = px(pg, pts[k][1], pts[k][2])
					local l = geom.len(bx - ax, by - ay)
					while t <= l and not done do
						local qx, qy = ax + (bx - ax) * t / l, ay + (by - ay) * t / l
						local ux, uy = (bx - ax) / l, (by - ay) / l
						done = qx < x0 or qx > x1 or qy < y0 or qy > y1 or inside(qx, qy)
						spots[#spots + 1] = not done and not inside(qx - ux * 2.2 - uy * 0.9,
								qy - uy * 2.2 + ux * 0.9) and not inside(qx - ux * 2.2 + uy * 0.9,
								qy - uy * 2.2 - ux * 0.9) and {qx, qy, ux, uy} or nil
						t = t + OUT_STEP
					end
					if done then
						break
					end
					t, ax, ay = t - l, bx, by
				end
			end
			out[#out + 1] = {id = id, other = other, ob = ob, pts = pts, poly = poly, mx = mx,
				mz = mz, ux = ux, uz = uz, j = j, tx = math.max(x0, math.min(x1, tx)),
				ty = math.max(y0, math.min(y1, ty)), out = spots}
			-- ([FP_PDF_OVERVIEW] the runs leaving a page: the overview's)
			job.leaving[id] = true
		end
	end
	return out
end

-- [FP_PDF_EXITS_MARGIN] The ticks drawn on a page (L's, build_lines'
-- of the scale's every run: those of its runs meeting its drawing), the
-- boxes of their rectangles on the paper
local function page_ticks(pg, L)
	local d, out = pg.d, {}
	for _, t in ipairs(L.ticks or {}) do
		local mine = false
		for _, id in ipairs(t.runs) do
			mine = mine or pg.runs[id]
		end
		local cx, cy = px(pg, t.cx, t.cz)
		local b = rot_box(cx, cy, t.ux, t.uz, t.hw / pg.n, t.hh / pg.n)
		out[#out + 1] = mine and b[1] < d[3] and b[3] > d[1] and b[2] < d[4] and b[4] > d[2] and
				b or nil
	end
	return out
end

-- A marker's text: the other box's page and cell and its name, "p.5 C3
-- 2-K1" (another floor's "Floor 2: 2-K1"; on no page its name alone),
-- and the long one, with the box's own name too ([FP_AUTO_BOX_LABEL])
local function marker_text(x)
	local d, ob, pre = E.doc, x.ob, ""
	local to = job.box_at[x.other]
	if ob.ints.layout ~= S.layout then
		local lay = d.ents[ob.ints.layout]
		pre = (lay and lay.strs.name or "floor") .. ": "
	elseif to then
		pre = "p." .. to.page .. " " .. to.cell .. " "
	end
	return pre .. box_text(x.other), pre .. box_text(x.other, true)
end

-- A paper curve q (s: the length along it to each point): the length
-- along it to its point nearest x, y and how far that is; its point at
-- length v
local function along(q, s, x, y)
	local best, bd = 0, math.huge
	for k = 2, #q do
		local ax, ay = q[k - 1][1], q[k - 1][2]
		local dx, dy = q[k][1] - ax, q[k][2] - ay
		local l2 = dx * dx + dy * dy
		local t = l2 > 0 and math.max(0, math.min(1, ((x - ax) * dx + (y - ay) * dy) / l2)) or 0
		local dd = geom.len(ax + dx * t - x, ay + dy * t - y)
		if dd < bd then
			best, bd = s[k - 1] + t * (s[k] - s[k - 1]), dd
		end
	end
	return best, bd
end
-- Whether two segments {ax, ay, bx, by} cross (more than touch)
local function cross(a, b)
	local function side(p, x, y)
		return (p[3] - p[1]) * (y - p[2]) - (p[4] - p[2]) * (x - p[1])
	end
	return side(a, b[1], b[2]) * side(a, b[3], b[4]) < 0 and
			side(b, a[1], a[2]) * side(b, a[3], a[4]) < 0
end
local function point_at(q, s, v)
	for k = 2, #q do
		if s[k] >= v or k == #q then
			local f = s[k] > s[k - 1] and (v - s[k - 1]) / (s[k] - s[k - 1]) or 0
			return q[k - 1][1] + (q[k][1] - q[k - 1][1]) * f, q[k - 1][2] + (q[k][2] - q[k - 1][2]) * f
		end
	end
end

-- Its points from length a to b
local function stretch(q, s, a, b)
	local ps = {{point_at(q, s, a)}}
	for k, p in ipairs(q) do
		ps[#ps + 1] = s[k] > a and s[k] < b and p or nil
	end
	ps[#ps + 1] = {point_at(q, s, b)}
	return ps
end

-- [FP_PDF_EXIT_LEGS] A run's segment a-b on the paper cut at its cut's
-- s0 along its curve (cut.q, cut.s): its part up to there, past it nil;
-- one off the curve (a tick's) or past where the curve leaves the
-- drawing (s_out: it may come back) as it is
local function cut_seg(cut, a1, a2, b1, b2)
	local sa, da = along(cut.q, cut.s, a1, a2)
	local sz, dz = along(cut.q, cut.s, b1, b2)
	if math.max(da, dz) > 0.05 or math.min(sa, sz) >= cut.s_out or math.max(sa, sz) <= cut.s0 then
		return a1, a2, b1, b2
	elseif math.min(sa, sz) >= cut.s0 then
		return nil
	end
	local f = (cut.s0 - sa) / (sz - sa)
	local cx, cy = a1 + (b1 - a1) * f, a2 + (b2 - a2) * f
	if sa > cut.s0 then
		return cx, cy, b1, b2
	end
	return a1, a2, cx, cy
end

-- [FP_PDF_EXIT_LEGS] Where a run's leg starts (leg: its curve on the
-- paper q, s; s_in, s_out, where it leaves its page's room (part) and
-- the drawing): right past its ticks where they are out there (L's,
-- build_lines'), else where it leaves the room, s_in; its s0 and p0
local function leg_start(pg, L, leg)
	leg.s0 = leg.s_in
	for _, t in ipairs(L.ticks or {}) do
		for _, id in ipairs(t.runs) do
			if id == leg.id then
				local tx, ty = px(pg, t.cx, t.cz)
				local at, dd = along(leg.q, leg.s, tx, ty)
				local hw = t.hw / pg.n
				if dd < 2 and at + hw > leg.s_in and at - hw < leg.s_out then
					leg.s0 = math.max(leg.s0, at + hw + 0.5)
				end
			end
		end
	end
	leg.p0 = {point_at(leg.q, leg.s, leg.s0)}
end

-- [FP_PDF_EXIT_LEGS] **The exits on a side in a column at the frame**
-- (the user's: "for any runs going off sheet, set their end point
-- somewhere at the margin at the list spacing, put the arrowhead there,
-- and add the labels beyond the arrowheads, where there's space then"):
-- on a room's page, a run leaving its room (part) whose curve goes on to
-- the drawing's left or right edge follows it to its leg's start, from
-- there a straight leg to its slot: the start where it leaves the room,
-- its labels and ticks kept before there (plan_pages gives build_lines'
-- second collect its curve past there as arrowheads' boxes for its own
-- labels), then right past its ticks as drawn (leg_start). The slots
-- a column beside that edge, its arrowheads pointing to the edge, the
-- texts beyond them: of the places a listing line apart round the legs'
-- starts' middle (a group's of them, apart from the others'), the nearest
-- free ones (in the drawing, out of the room,
-- off the symbols and the ticks (place_heads' clear), the other runs'
-- lines and the other arrowheads), taken in the order of the legs' starts
-- (E.list_order: no legs crossing). A bundle's other runs (dups) a leg
-- each to its slot. Each leg then through no room, across no other run's
-- line or other entry's leg (twins' too) and off the other arrowheads,
-- else the first failing one's run out and the slots found again. Each
-- run's line ends at its leg's start (pg.cuts, electrical). Not so (the
-- top or the bottom edge, the curve back in the room before the edge, no
-- room between the room and the column, too few places, a leg not
-- clear; electrical: a start of the side's moved): its arrowhead as
-- before, its line ending at its tip (pg.cuts too); the legs and slots
-- tested against the other runs' lines so cut
-- simplified: the room tested at a slot's corners and long edges'
-- middles
local function columns(pg, L, kept, heads, clear)
	pg.cuts = {}
	if not pg.polys then
		return
	end
	local d, em = pg.d, TEXT_MM
	local h, low = P.CAP * em, P.DESC * em
	local pitch = h + low + 0.8
	local rooms = paper_rooms(pg)
	-- (whether a segment goes through a room of the page: across its
	-- outline past 0.05 mm from its start, or its middle in it)
	local function through(ax, ay, bx, by)
		local l = geom.len(bx - ax, by - ay)
		if l < 0.1 then
			return false
		end
		ax, ay = ax + (bx - ax) / l * 0.05, ay + (by - ay) / l * 0.05
		for _, room in ipairs(rooms) do
			for i, p in ipairs(room) do
				local q = room[i % #room + 1]
				if cross({ax, ay, bx, by}, {p[1], p[2], q[1], q[2]}) then
					return true
				end
			end
		end
		return in_rooms(rooms, (ax + bx) / 2, (ay + by) / 2)
	end
	-- A run's curve out of the room (leg_start's leg, side: the drawing's
	-- edge its curve goes on to, -1 left, 1 right, else 0; s_out where it
	-- does, else its end); none (or back in the room before there), nil
	local function curve_of(x)
		local cx, cy = px(pg, x.mx, x.mz)
		if not x.j or cx < d[1] or cx > d[3] or cy < d[2] or cy > d[4] then
			return nil
		end
		local q, s = {}, {0}
		for k, p in ipairs(x.pts) do
			q[k] = {px(pg, p[1], p[2])}
			s[k] = k > 1 and s[k - 1] + geom.len(q[k][1] - q[k - 1][1], q[k][2] - q[k - 1][2]) or 0
		end
		local s_in = s[x.j - 1] + geom.len(cx - q[x.j - 1][1], cy - q[x.j - 1][2])
		local ax, ay, sa, s_out, side = cx, cy, s_in, nil, nil
		for k = x.j, #q do
			local bx, by = q[k][1], q[k][2]
			for _, e in ipairs({{bx < d[1], (d[1] - ax) / (bx - ax), "left"},
					{bx > d[3], (d[3] - ax) / (bx - ax), "right"},
					{by < d[2], (d[2] - ay) / (by - ay), "bottom"},
					{by > d[4], (d[4] - ay) / (by - ay), "top"}}) do
				if e[1] and (not s_out or sa + e[2] * geom.len(bx - ax, by - ay) < s_out) then
					s_out, side = sa + e[2] * geom.len(bx - ax, by - ay), e[3]
				end
			end
			if s_out then
				break
			end
			ax, ay, sa = bx, by, s[k]
		end
		-- (and the edge on the exit, for a check)
		x.side, s_out = side, s_out or s[#s]
		-- (none where it comes back into the room before the edge: its line
		-- there stays)
		for k = x.j, #q do
			local a, b = math.max(s[k - 1], s_in), math.min(s[k], s_out)
			if b > a then
				local ax, ay = point_at(q, s, a)
				local bx, by = point_at(q, s, b)
				if through(ax, ay, bx, by) then
					return nil
				end
			end
		end
		return {q = q, s = s, s_in = s_in, s_out = s_out, s0 = s_in, p0 = {cx, cy},
			side = side == "right" and 1 or side == "left" and -1 or 0, id = x.id}
	end
	-- (stage 1b, the user's "Go ahead with the fallback cut": a run whose
	-- exit keeps its margin arrowhead (x.margin) ends its line at its tip
	-- too, a bundle's other runs level with it: its cut, mcut; one whose
	-- curve is nearest the tip in the room (it leaves by another wall)
	-- uncut, else it would stop at its wall with no arrowhead)
	local function margin_cut(x, r)
		local c = x.margin and curve_of(r)
		local at = c and along(c.q, c.s, x.tip[1], x.tip[2])
		if c and (r == x or at > c.s_in) then
			c.s0 = math.max(c.s_in, at)
			return c
		end
	end
	local sides, mcut = {[-1] = {}, [1] = {}}, {}
	for _, x in ipairs(kept) do
		x.runs = {x}
		for _, y in ipairs(x.dups) do
			x.runs[#x.runs + 1] = y
		end
		local leg = curve_of(x)
		leg = leg and leg.side ~= 0 and leg
		for _, y in ipairs(x.runs) do
			y.mcut, y.leg = margin_cut(x, y), leg and (y == x and leg or curve_of(y))
			mcut[y.id] = y.mcut
			leg = leg and y.leg and y.leg.side == leg.side and leg
		end
		if leg then
			x.tw = select(2, block((marker_text(x)), em))
			table.insert(sides[leg.side], x)
		end
	end
	-- (the runs' lines, each cut at its margin arrowhead as a fallback's is
	-- drawn (a column's ends before there): a fallback blocks no leg or
	-- slot past its tip, whichever side falls back, no second pass)
	-- simplified: a run taken into a column tested to its arrowhead's tip,
	-- not to its leg's start, short of it
	local lines, placed = {}, {}
	for _, l in ipairs(#sides[-1] + #sides[1] > 0 and L.lines or {}) do
		if pg.runs[l[6]] and not l[7] and not l[9] then
			local a1, a2 = px(pg, l[1], l[2])
			local b1, b2 = px(pg, l[3], l[4])
			if mcut[l[6]] then
				a1, a2, b1, b2 = cut_seg(mcut[l[6]], a1, a2, b1, b2)
			end
			lines[#lines + 1] = a1 and {a1, a2, b1, b2, id = l[6]} or nil
		end
	end
	for sgn, g in pairs(sides) do
		local w = 0
		for _, x in ipairs(g) do
			w = math.max(w, x.tw)
		end
		local tip = sgn > 0 and d[3] - 0.5 - w - 1.2 or d[1] + 0.5 + w + 1.2
		local base = tip - sgn * 2.2
		local x0, x1 = math.min(base, tip + sgn * (1.2 + w)), math.max(base, tip + sgn * (1.2 + w))
		-- (its legs going out to it)
		local es = {}
		for _, x in ipairs(g) do
			local out = true
			for _, y in ipairs(x.runs) do
				out = out and sgn * (base - y.leg.p0[1]) > 1
			end
			es[#es + 1] = out and {x = x, along = -x.leg.p0[2]} or nil
		end
		-- (until every leg is clear: one whose leg is not, its arrowhead as
		-- before, the slots found again)
		while #es > 0 do
			local mine, segs, near = {}, {}, {}
			for _, e in ipairs(es) do
				e.x.col_of = g
				for _, y in ipairs(e.x.runs) do
					mine[y.id] = true
				end
			end
			-- (the other runs' lines; near: those by the column, for the slots)
			for _, sg in ipairs(lines) do
				if not mine[sg.id] then
					segs[#segs + 1] = sg
					near[#near + 1] = math.max(sg[1], sg[3]) >= x0 - 0.2 and
							math.min(sg[1], sg[3]) <= x1 + 0.2 and sg or nil
				end
			end
			local function free(y)
				local b = {x0 - 0.2, y - h / 2 - low - 0.2, x1 + 0.2, y + h / 2 + 0.2}
				if b[2] < d[2] + 0.3 or b[4] > d[4] - 0.3 or not clear(b) then
					return false
				end
				for _, hd in ipairs(heads) do
					if hd.x.col_of ~= g and not hd.x.column and meet(hd.g, b) then
						return false
					end
				end
				for _, sg in ipairs(near) do
					if seg_in_box(sg, b) then
						return false
					end
				end
				for _, p in ipairs({{b[1], b[2]}, {b[3], b[2]}, {b[1], b[4]}, {b[3], b[4]},
						{(b[1] + b[3]) / 2, b[2]}, {(b[1] + b[3]) / 2, b[4]}}) do
					if in_rooms(rooms, p[1], p[2]) then
						return false
					end
				end
				return true
			end
			-- [FP_PDF_EXIT_COLUMN_SPLIT] (the user's: "the list should be
			-- split so that the legs draw straighter") The legs in groups by
			-- their starts, top down: a start more than 3 listing pitches
			-- below the group's column's lower end (its starts' middle less
			-- half its height, (n - 1) / 2 pitches) starts a new one. Each
			-- group its slots round its own starts' middle (a group of one
			-- level with its start), a pitch off the groups' above; a group
			-- whose top slot comes above the lowest of those merged into the
			-- one above, the slots found again; one with too few places, its
			-- arrowheads as before, and the side's slots found again without it
			-- (its runs' lines and arrowheads then in the way). The order
			-- (list_order) within a group
			local function slots(gr, taken)
				local my, ys = 0, {}
				for _, e in ipairs(gr) do
					my = my + e.x.leg.p0[2] / #gr
				end
				for k = 0, 2 * math.ceil((d[4] - d[2]) / pitch) do
					local y, ok = my + pitch * (k % 2 == 0 and -k / 2 or (k + 1) / 2), #ys < #gr
					for _, t in ipairs(taken) do
						ok = ok and math.abs(t - y) > pitch - 0.01
					end
					ys[#ys + 1] = ok and free(y) and y or nil
				end
				table.sort(ys, function(a, b)
					return a > b
				end)
				return ys
			end
			table.sort(es, function(p, q)
				return p.along < q.along
			end)
			local grs, my = {}, 0
			for _, e in ipairs(es) do
				local gr, y = grs[#grs], e.x.leg.p0[2]
				if not gr or my - (#gr - 1) / 2 * pitch - y > 3 * pitch then
					gr, my = {}, 0
					grs[#grs + 1] = gr
				end
				my = (my * #gr + y) / (#gr + 1)
				gr[#gr + 1] = e
			end
			local ys, k, drop = {}, 1, nil
			while k <= #grs do
				local gr = grs[k]
				gr.ys = slots(gr, ys)
				if k > 1 and gr.ys[1] and gr.ys[1] > ys[#ys] then
					log:info(string.format("fp pdf: column groups merged page %d: %d and %d", pg.no,
							#grs[k - 1], #gr))
					for _, e in ipairs(table.remove(grs, k)) do
						table.insert(grs[k - 1], e)
					end
					ys, k = {}, 1
				elseif #gr.ys < #gr then
					drop = table.remove(grs, k)
					for _, e in ipairs(drop) do
						e.x.col_of = nil
						log:info(string.format("fp pdf: column group short of places page %d: %s",
								pg.no, (marker_text(e.x))))
					end
					break
				else
					for _, y in ipairs(gr.ys) do
						ys[#ys + 1] = y
					end
					k = k + 1
				end
			end
			es = {}
			for _, gr in ipairs(grs) do
				if not drop then
					E.list_order(gr, {"along"}, function()
						for i, e in ipairs(gr) do
							e.y, e.from = gr.ys[i], e.x.leg.p0
							e.to = {base, e.y}
						end
					end)
				end
				for _, e in ipairs(gr) do
					es[#es + 1] = e
				end
			end
			-- (each leg, a bundle's twins' too: through no room, across no
			-- other run's line or entry's leg (the other side's placed ones
			-- too), off the other arrowheads; the first failing)
			local bad
			for i, e in ipairs(drop and {} or es) do
				for _, r in ipairs(e.x.runs) do
					local p = r.leg.p0
					local lg = {p[1], p[2], base, e.y}
					local ok = not through(p[1], p[2], base, e.y)
					for _, sg in ipairs(segs) do
						ok = ok and not cross(lg, sg)
					end
					for _, hd in ipairs(heads) do
						ok = ok and (hd.x.col_of == g or hd.x.column or not seg_in_box(lg, hd.g))
					end
					for j = 1, i - 1 do
						for _, t in ipairs(es[j].x.runs) do
							ok = ok and not cross(lg, {t.leg.p0[1], t.leg.p0[2], base, es[j].y})
						end
					end
					for _, t in ipairs(placed) do
						ok = ok and not cross(lg, t)
					end
					bad = bad or not ok and i
				end
			end
			for _, e in ipairs(es) do
				e.x.col_of = nil
			end
			if drop then
				-- (es without it: the next pass)
			elseif bad then
				log:info(string.format("fp pdf: column leg not clear: %s", (marker_text(es[bad].x))))
				table.remove(es, bad)
			else
				for _, e in ipairs(es) do
					local x, y = e.x, e.y
					x.was = {x.tip, x.margin, x.ab}
					x.tip, x.margin, x.column = {tip, y, sgn, 0}, true, true
					x.ab = select(2, arrowhead(tip, y, sgn, 0))
					x.tb = {sgn > 0 and tip + 1.2 or tip - 1.2 - x.tw, y - h / 2 - low,
						sgn > 0 and tip + 1.2 + x.tw or tip - 1.2, y + h / 2}
					for _, r in ipairs(x.runs) do
						r.leg.to, r.leg.x = {base, y}, x
						pg.cuts[r.id] = r.leg
						placed[#placed + 1] = {r.leg.p0[1], r.leg.p0[2], base, y}
					end
				end
				break
			end
		end
	end
	for _, x in ipairs(kept) do
		for _, r in ipairs(x.column and {} or x.runs) do
			pg.cuts[r.id] = r.mcut
		end
	end
end

-- [FP_PDF_EXITS_MARGIN] **The arrowheads of the runs leaving a page**,
-- placed before anything else is (the user's: "Move the room exit arrows
-- onto the part of the run going between the room (or the portion of the
-- room being displayed) and the page edge, i.e in the margin"): one a box
-- where its runs leave within 20 mm of each other (twins, runs on other
-- circuits), at the first of its spots out along its run (exits' out)
-- whose arrowhead, 0.3 mm round, meets no symbol on the page, no page's
-- ticks (L's, the first collect's: the second's labels and ticks then
-- keep off the arrowheads, el_heads) and no arrowhead before it, off the
-- walls' cut faces, else in one; none such (a bundle of more runs than
-- its spots), on an arrowhead within 1 mm of one of its spots off the
-- symbols, the one with the fewest on it already (stacked: converging
-- runs'); none, its first spot off the symbols, else its first; no spot,
-- the crossing (no room outside: it reaches the frame at the room's
-- edge). The page's exits so kept, pg.exits, each its tip {x, y, ux, uy}
-- and its arrowhead's box ab; how long it took, pg.heads_us
-- simplified: a wall by its spot's tip and its arrowhead's base's middle
local function place_heads(pg, L)
	local t0 = buildat.get_time_us()
	local x0, y0, x1, y1 = pg.d[1], pg.d[2], pg.d[3], pg.d[4]
	local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
	local syms, ticks = {}, page_ticks(pg, L)
	for _, l in ipairs(L.lines) do
		if pg.boxes[l[6]] then
			local a1, a2 = px(pg, l[1], l[2])
			local b1, b2 = px(pg, l[3], l[4])
			syms[#syms + 1] = {a1, a2, b1, b2, l[8]}
		end
	end
	-- (the walls' cut faces on the drawing, plan mm)
	local walls = {}
	local w0, w1 = pg.cx + (x0 - mx) * pg.n, pg.cx + (x1 - mx) * pg.n
	local v0, v1 = pg.cz + (y0 - my) * pg.n, pg.cz + (y1 - my) * pg.n
	for _, cp in ipairs(not pg.polys and {} or E.plan_caps or {}) do
		local a0, b0, a1, b1 = math.huge, math.huge, -math.huge, -math.huge
		for _, p in ipairs(cp.pts) do
			a0, b0, a1, b1 = math.min(a0, p[1]), math.min(b0, p[2]), math.max(a1, p[1]),
					math.max(b1, p[2])
		end
		walls[#walls + 1] = not cp.object and a1 >= w0 and a0 <= w1 and b1 >= v0 and
				b0 <= v1 and cp.pts or nil
	end
	local function in_wall(x, y)
		local wx, wz = pg.cx + (x - mx) * pg.n, pg.cz + (y - my) * pg.n
		for _, w in ipairs(walls) do
			if geom.point_in_polygon(wx, wz, w) then
				return true
			end
		end
		return false
	end
	local function off_syms(g)
		-- ([FP_SYMBOLS_LAMPS_3PH] a thick stroke, 0.6 mm, by its edge: the
		-- box grown 0.3 mm; simplified: a thin one by its centre line)
		local gw = moved(g, 0, 0, 0.3)
		for _, s in ipairs(syms) do
			if seg_in_box(s, s[5] and gw or g) then
				return false
			end
		end
		for _, t in ipairs(ticks) do
			if meet(g, t) then
				return false
			end
		end
		return true
	end
	-- (the arrowheads so far: each its tip, its rectangle, how many on it)
	local heads, kept = {}, {}
	for _, x in ipairs(exits(pg, L)) do
		local dup = false
		for _, y in ipairs(kept) do
			dup = dup or y.other == x.other and geom.len(y.tx - x.tx, y.ty - x.ty) < 20 and y
		end
		if dup then
			dup.dups[#dup.dups + 1] = x
		else
			x.dups = {}
			-- (the walls tested last: only a spot free otherwise)
			local tip, walled, on, first
			for _, q in ipairs(x.out) do
				local g = rot_box(q[1] - q[3] * 1.1, q[2] - q[4] * 1.1, q[3], q[4], 1.4, 1.2)
				if off_syms(g) then
					first = first or q
					local hit = false
					for _, h in ipairs(heads) do
						if meet(g, h.g) then
							hit = true
							if geom.len(h.tip[1] - q[1], h.tip[2] - q[2]) < 1 and
									(not on or h.n < on.n) then
								on = h
							end
						end
					end
					if not hit and not (in_wall(q[1], q[2]) or
							in_wall(q[1] - q[3] * 2.2, q[2] - q[4] * 2.2)) then
						tip = q
						break
					end
					walled = walled or not hit and q or nil
				end
			end
			tip = tip or walled
			if not tip and on then
				on.n, tip = on.n + 1, on.tip
			else
				tip = tip or first or x.out[1]
				heads[#heads + 1] = tip and {tip = tip, n = 1, g = rot_box(tip[1] - tip[3] * 1.1,
					tip[2] - tip[4] * 1.1, tip[3], tip[4], 1.1, 0.9), x = x} or nil
			end
			x.margin, tip = tip ~= nil, tip or {x.tx, x.ty, x.ux, x.uz}
			local _, ab = arrowhead(tip[1], tip[2], tip[3], tip[4])
			x.tip, x.ab, kept[#kept + 1] = tip, ab, x
		end
	end
	columns(pg, L, kept, heads, off_syms)
	pg.exits, pg.heads_us = kept, buildat.get_time_us() - t0
	-- (by its title: its page's number comes later)
	log:info(string.format("fp pdf: heads %s in %.1f ms", pg.title, pg.heads_us / 1000))
end

-- **The layer on a page**: the lines and texts of the boxes and runs it
-- has (pg.boxes, pg.runs), the markers of the runs leaving it (their
-- arrowheads' boxes), the boxes' labels last (box_label)
local function electrical(c, pg)
	local L = elec_at(pg.n, pg.ck)
	local x0, y0, x1, y1 = pg.d[1], pg.d[2], pg.d[3], pg.d[4]
	-- ([FP_PDF_EXIT_LEGS] the legs' starts past the ticks as drawn: the
	-- labels placed again after the columns may move them)
	-- simplified: a leg's slot as placed for the first ticks' start
	for _, leg in pairs(pg.cuts or {}) do
		if leg.to then
			leg_start(pg, L, leg)
		end
	end
	-- (a leg whose start moved at all (its ticks past where it leaves the
	-- room): its side's column's arrowheads back as before, their runs cut
	-- there; its line or arrowhead would cross the column's)
	-- simplified: the labels were kept off the column, not off those
	-- arrowheads
	local back = {}
	for _, x in ipairs(pg.exits or {}) do
		for _, r in ipairs(x.column and x.runs or {}) do
			back[x.tip[3]] = back[x.tip[3]] or r.leg.s0 > r.leg.s_in
		end
	end
	for _, x in ipairs(pg.exits or {}) do
		if x.column and back[x.tip[3]] then
			x.tip, x.margin, x.ab = x.was[1], x.was[2], x.was[3]
			x.column, x.tb = nil, nil
			for _, r in ipairs(x.runs) do
				pg.cuts[r.id] = r.mcut
			end
			log:info(string.format("fp pdf: marker back page %d: %s", pg.no, (marker_text(x))))
		end
	end
	-- (a run's labels and ticks, placed by scale, past its cut here (within
	-- 4 mm of its curve between s0 and s_out, as cut_seg cuts) where
	-- another page at the scale draws them, in its drawing and short of
	-- its own cut: not drawn here (gone); ticks on several runs, past
	-- every one's, a page drawing them by the run owning their strokes;
	-- the pages not drawn yet cut at their legs' starts as columns placed
	-- them, at s_in: their s0 only goes on out, so what they draw now
	-- they draw then)
	-- simplified: drawn nowhere else, drawn here as before
	local function past(p, ids, x, z)
		for _, id in ipairs(ids) do
			local cr = p.cuts and p.cuts[id]
			if not cr then
				return false
			end
			local at, dd = along(cr.q, cr.s, px(p, x, z))
			if not (dd < 4 and at > cr.s0 and at < cr.s_out) then
				return false
			end
		end
		return true
	end
	local function gone(ids, owner, x, z)
		if past(pg, ids, x, z) then
			for _, p in ipairs(job.pages) do
				if p ~= pg and p.n == pg.n and p.ck == pg.ck and p.runs and p.runs[owner] and not past(p, ids, x, z) then
					local qx, qy = px(p, x, z)
					if qx > p.d[1] and qx < p.d[3] and qy > p.d[2] and qy < p.d[4] then
						return true
					end
				end
			end
		end
	end
	local gt = {}
	for _, t in ipairs(L.ticks or {}) do
		if #t.runs > 0 and gone(t.runs, t.owner, t.cx, t.cz) then
			local runs, rg, cv = {}, {}, {}
			for _, id in ipairs(t.runs) do
				local cr = pg.cuts[id]
				runs[id], rg[#rg + 1] = true, P.rgb(L.colors[id] or BLACK, true)
				for _, p in ipairs(cr.q) do
					cv[#cv + 1] = string.format("%.3f %.3f", p[1], p[2])
				end
				cv[#cv + 1] = ";"
			end
			local cx, cy = px(pg, t.cx, t.cz)
			local b = rot_box(cx, cy, t.ux, t.uz, t.hw / pg.n + 0.1, t.hh / pg.n + 0.1)
			gt[t], gt[#gt + 1] = true, {b = b, runs = runs}
			-- (its box, its runs' colours and curves, for a check)
			log:info(string.format("fp pdf: gone page %d: ticks %.3f %.3f %.3f %.3f [%s]: %s", pg.no,
					b[1], b[2], b[3], b[4], table.concat(rg, "|"), table.concat(cv, " ")))
		end
	end
	-- (a tick's strokes and dots: its runs' lines in its box with both ends
	-- off their curves (a line's piece has both on it), as cut_seg tells)
	local function in_gone(o, a1, a2, b1, b2)
		local cr = pg.cuts and pg.cuts[o]
		if cr and select(2, along(cr.q, cr.s, a1, a2)) > 0.05 and
				select(2, along(cr.q, cr.s, b1, b2)) > 0.05 then
			for _, g in ipairs(gt) do
				local b = g.b
				if g.runs[o] and math.min(a1, b1) > b[1] and math.max(a1, b1) < b[3] and
						math.min(a2, b2) > b[2] and math.max(a2, b2) < b[4] then
					return true
				end
			end
		end
	end
	local function mine(o)
		return pg.boxes[o] or pg.runs[o]
	end
	-- ([FP_BOARD_RUN_MARK] a cut board run's mark on a page with its far
	-- box only)
	local function cut_skip(f, o)
		local e = f and E.doc.ents[o]
		return e and not pg.boxes[E.doc.ents[e.ints.a].ints.role == el.ROLE.board and e.ints.b or e.ints.a]
	end
	local function off(a1, a2, b1, b2)
		return a1 < x0 and b1 < x0 or a1 > x1 and b1 > x1 or a2 < y0 and b2 < y0 or a2 > y1 and b2 > y1
	end
	-- ([FP_PDF_EXITS_MARGIN] and each box's symbol's box, by id)
	local syms, sb = {}, {}
	-- ([FP_BOARD_RUN_CUT] for a check: each run's flagged lines drawn)
	local cut_n = {}
	for _, l in ipairs(L.lines) do
		if mine(l[6]) and not cut_skip(l[10], l[6]) then
			if l[10] then
				local k = l[6] .. " " .. l[10] .. (type(l[9]) == "table" and "fill" or "")
				cut_n[k] = (cut_n[k] or 0) + 1
			end
			local a1, a2 = px(pg, l[1], l[2])
			local b1, b2 = px(pg, l[3], l[4])
			-- ([FP_PDF_EXIT_LEGS] a run's line on its curve up to its leg's
			-- start or its margin arrowhead, columns' (off the drawing, none:
			-- its part neither); its ticks gone, none)
			local cut = not off(a1, a2, b1, b2) and not l[7] and not l[9] and pg.cuts and
					pg.cuts[l[6]]
			if cut then
				a1, a2, b1, b2 = cut_seg(cut, a1, a2, b1, b2)
			end
			if a1 and not off(a1, a2, b1, b2) and not (#gt > 0 and pg.runs[l[6]] and not l[7] and
					in_gone(l[6], a1, a2, l[9] and a1 or b1, l[9] and a2 or b2)) then
				-- ([FP_RUN_LABEL_LISTS] a listing's leaders as thin as the markers';
				-- [FP_TICK_N_PE] a dot, its radius the 9th, filled;
				-- [FP_SYMBOLS_LAMPS_3PH] a symbol's thick strokes, the 8th, 2.4
				-- times as wide)
				if type(l[9]) == "table" then
					-- ([FP_EL_FILL_MOUNTING] a flush box's filled body, its points)
					local pts = {}
					for k, q in ipairs(l[9]) do
						pts[k] = {px(pg, q[1], q[2])}
					end
					c.poly(pts, rgb(l[5]))
				elseif l[9] then
					local e1, e2 = px(pg, l[1] + l[9], l[2])
					local r, pts = math.sqrt((e1 - a1) ^ 2 + (e2 - a2) ^ 2), {}
					for k = 1, 16 do
						pts[k] = {a1 + r * math.cos(k * math.pi / 8), a2 + r * math.sin(k * math.pi / 8)}
					end
					c.poly(pts, rgb(l[5]))
				else
					c.line(a1, a2, b1, b2, rgb(l[5]), l[7] and 0.15 or l[8] and 0.6 or 0.25)
					-- ([FP_PDF_EXIT_LEGS] a run's: a listing may sit over it where it
					-- is steep)
					c.segs[#c.segs].run = pg.runs[l[6]] and not l[7]
				end
				syms[#syms + 1] = pg.boxes[l[6]] and {a1, a2, b1, b2} or nil
				if pg.boxes[l[6]] and not l[7] then
					-- ([FP_SYMBOLS_LAMPS_3PH] a thick stroke's edge, 0.3 mm out)
					local r, m = sb[l[6]] or {math.huge, math.huge, -math.huge, -math.huge},
							l[8] and 0.3 or 0
					sb[l[6]] = r
					r[1], r[2] = math.min(r[1], a1 - m, b1 - m), math.min(r[2], a2 - m, b2 - m)
					r[3], r[4] = math.max(r[3], a1 + m, b1 + m), math.max(r[4], a2 + m, b2 + m)
				end
			end
		end
	end
	-- ([FP_BOX_LABEL_LISTS] and a box's listing entry, t[10], as it is;
	-- the boxes listed and labelled, for a check)
	for k, n in pairs(cut_n) do
		log:info(string.format("fp pdf: board cut page %d: run %s %d", pg.no, k, n))
	end
	-- (and the run labels drawn within 20 mm of a board on it)
	local boards, crowd = {}, 0
	for id in pairs(pg.boxes) do
		local e, b = E.doc.ents[id], job.boxes[id]
		boards[#boards + 1] = e and b and e.ints.role == el.ROLE.board and {px(pg, b.x, b.z)} or nil
	end
	local listed, labelled = {}, {}
	-- [FP_CIRCUIT_LABELS] (the sizes said on this page: of its runs, a cut
	-- board run's while its mark is here; the others' labels and listing
	-- entries without; twins kept while any of them is)
	-- simplified: a label placed for its text with the size (the layout is
	-- one a scale, its pages choose), drawn without: it may sit further out
	local sheet = {}
	for id in pairs(pg.runs) do
		sheet[id] = not (L.cuts[id] and cut_skip(true, id)) or nil
	end
	-- (the overview one sheet: every box on it)
	local keep = E.size_keep(E.doc, E.elec_derived(), sheet, pg.kind ~= "overview" and pg.boxes or nil)
	local function kept(sw)
		for _, m in ipairs(sw.group) do
			if keep[m] then
				return true
			end
		end
	end
	for _, t in ipairs(L.texts) do
		gt[t] = pg.runs[t[9]] and not t[10] and gone({t[9]}, t[9], t[1], t[2]) or nil
		local sw = not t[11] and t[12] and L.size_swaps[t[9]]
		local text = sw and not kept(sw) and t[12] or t[3]
		if cut_skip(t[11], t[9]) or text == "" then
			gt[t] = nil
		elseif gt[t] then
			log:info(string.format("fp pdf: gone page %d: label %s", pg.no, text:gsub("\n", "|")))
		elseif pg.runs[t[9]] or t[10] and pg.boxes[t[9]] then
			local x, y = px(pg, t[1], t[2])
			c.text(x, y, text, t[4] / pg.n, rgb(t[5]), -t[6], t[7], t[8],
					t[10] and t[7] == HA_R and "right" or nil)
			for _, b in ipairs(pg.runs[t[9]] and boards or {}) do
				crowd = crowd + (geom.len(x - b[1], y - b[2]) < 20 and 1 or 0)
			end
			-- (its rectangle: middle, x axis, half width and height)
			local r = rect_of(c.boxes[#c.boxes])
			log:info(string.format("fp pdf: %s page %d: %.2f %.2f %.4f %.4f %.2f %.2f: %s",
					t[10] and (pg.runs[t[9]] and "run entry" or "box entry") or "run label", pg.no, r[1],
					r[2], r[3], r[4], r[5], r[6], text:gsub("\n", "|")))
			listed[#listed + 1] = not pg.runs[t[9]] and t[9] or nil
			-- ([FP_LEADER_LEGS] its listings' kind, build_lines', for the check)
			if t[10] then
				log:info(string.format("fp pdf: drawn entry pdf %s: %s", tostring(TEXT_MM * pg.n),
						(text:gsub("\n", "|"))))
			end
		end
		-- [FP_EQUIP_CODE] A box's code in its symbol where it is (and its
		-- rectangle and the symbol's lines' extent, paper mm)
		local inb = type(t[9]) == "string" and tonumber(t[9]:match("^in (%d+)$"))
		if inb and pg.boxes[inb] then
			local x, y = px(pg, t[1], t[2])
			c.text(x, y, t[3], t[4] / pg.n, rgb(t[5]), -t[6], t[7], t[8])
			local r = rect_of(c.boxes[#c.boxes])
			local e = {math.huge, math.huge, -math.huge, -math.huge}
			for _, l in ipairs(L.lines) do
				if l[6] == inb then
					for _, p in ipairs({{px(pg, l[1], l[2])}, {px(pg, l[3], l[4])}}) do
						e = {math.min(e[1], p[1]), math.min(e[2], p[2]), math.max(e[3], p[1]),
							math.max(e[4], p[2])}
					end
				end
			end
			-- (the rectangle's extent, turned by its x axis r[3], r[4] if a box
			-- keeps one; turned: by the text's yaw)
			local ex = math.abs(r[3]) * r[5] + math.abs(r[4]) * r[6]
			local ey = math.abs(r[4]) * r[5] + math.abs(r[3]) * r[6]
			log:info(string.format("fp pdf: code page %d: %s %.2f mm, turned %s, %.2f %.2f %.2f %.2f in %.2f %.2f %.2f %.2f",
					pg.no, t[3], t[4] / pg.n, tostring(math.abs(math.sin(math.rad(t[6] or 0))) > 0.5), r[1] - ex, r[2] - ey,
					r[1] + ex, r[2] + ey, e[1], e[2], e[3], e[4]))
		end
	end
	if #boards > 0 then
		log:info(string.format("fp pdf: board crowd page %d: %d", pg.no, crowd))
	end
	-- The markers, drawn after the drawing's clip (draw_markers), at the
	-- arrowheads placed first (place_heads)
	local d = E.doc
	-- ([FP_PDF_EXITS_MARGIN] the symbols' boxes and the runs' ticks': the
	-- listings off them; for a check)
	local marks = {syms = {}}
	for _, r in pairs(sb) do
		marks.syms[#marks.syms + 1] = r
	end
	for _, b in ipairs(page_ticks(pg, L)) do
		marks.syms[#marks.syms + 1] = b
	end
	for _, b in ipairs(marks.syms) do
		local r = rect_of(b)
		log:info(string.format("fp pdf: symbol page %d: %.3f %.3f %.4f %.4f %.3f %.3f", pg.no,
				r[1], r[2], r[3], r[4], r[5], r[6]))
	end
	for _, x in ipairs(pg.exits) do
		local text, long = marker_text(x)
		local q = x.tip
		-- ([FP_PDF_EXIT_LEGS] a column's: its text's place, its legs drawn)
		marks[#marks + 1] = {q[1], q[2], q[3], q[4], text, L.colors[x.id] or BLACK,
			long ~= text and long or nil, ab = x.ab, tri = (arrowhead(q[1], q[2], q[3], q[4])),
			tb = x.tb}
		log:info("fp pdf: marker page " .. pg.no .. ": " .. text)
		-- (where it crossed, where its tip is and its way, whether in the
		-- margin or a column, the drawing's edge its run goes on to; for a
		-- check)
		log:info(string.format(
				"fp pdf: marker head page %d: %.2f %.2f %.2f %.2f %.4f %.4f [%s] %s %s: %s",
				pg.no, x.tx, x.ty, q[1], q[2], q[3], q[4], P.rgb(marks[#marks][6], true),
				x.column and "column" or x.margin and "margin" or "crossing", x.side or "none", text))
		-- (and a margin one's: its run cut at its tip too)
		for _, r in ipairs(x.runs or {}) do
			local cr = pg.cuts[r.id]
			if x.column then
				local a, b = r.leg.p0, r.leg.to
				c.line(a[1], a[2], b[1], b[2], L.colors[r.id] or BLACK, 0.25)
				c.segs[#c.segs].run = true
				log:info(string.format("fp pdf: marker leg page %d: %.3f %.3f %.3f %.3f: %s", pg.no,
						a[1], a[2], b[1], b[2], text))
			end
			-- (its curve past the leg's start or the tip to the drawing's edge,
			-- its ticks' and labels' places; for a check)
			if cr then
				local cut, tk, lb = stretch(cr.q, cr.s, cr.s0, cr.s_out), {}, {}
				for _, t in ipairs(L.ticks or {}) do
					for _, id in ipairs(t.runs) do
						tk[#tk + 1] = id == r.id and not gt[t] and {px(pg, t.cx, t.cz)} or nil
					end
				end
				for _, t in ipairs(L.texts) do
					lb[#lb + 1] = t[9] == r.id and not t[10] and not gt[t] and {px(pg, t[1], t[2])} or nil
				end
				for _, ps in ipairs({cut, tk, lb}) do
					for i, p in ipairs(ps) do
						ps[i] = string.format("%.3f %.3f", p[1], p[2])
					end
				end
				log:info(string.format("fp pdf: marker cut page %d %s [%s]: %s; %s; %s: %s", pg.no,
						x.column and "column" or "margin", P.rgb(L.colors[r.id] or BLACK, true),
						table.concat(cut, " "), table.concat(tk, " "), table.concat(lb, " "), text))
			end
		end
	end
	-- [FP_PDF_RUN_LABEL_FRAME] The markers' arrowheads' boxes before the
	-- boxes' labels and the markers' texts: those off them all
	-- ([FP_PDF_EXIT_LEGS] a column's texts too)
	for _, m in ipairs(marks) do
		c.add_box(m.ab)
		if m.tb then
			c.add_box(m.tb)
		end
	end
	local at = {}
	for _, q in ipairs(L.boxes) do
		at[q.id] = q
	end
	for _, t in ipairs(L.texts) do
		if pg.boxes[t[9]] and not t[10] then
			local q = at[t[9]]
			local sx, sy = px(pg, q.x, q.z)
			-- ([FP_PDF_SIGNALS] a wall box's height after its name: "h1480")
			local i, short = E.doc.ents[t[9]].ints, box_text(t[9])
			local h = i.wall ~= 0 and " h" .. i.height or ""
			box_label(c, pg, t, syms, sx, sy, {t[3] .. h, short .. h, short})
			labelled[#labelled + 1] = t[9]
		end
	end
	log:info(string.format("fp pdf: box ids page %d: labelled %s; listed %s", pg.no,
			table.concat(labelled, " "), table.concat(listed, " ")))
	-- ([FP_PDF_OVERVIEW] the page's runs, "id:a:b", and boxes; for a check)
	local rs, bs = {}, {}
	for id in pairs(pg.runs) do
		rs[#rs + 1] = id .. ":" .. d.ents[id].ints.a .. ":" .. d.ents[id].ints.b
	end
	for id in pairs(pg.boxes) do
		bs[#bs + 1] = id
	end
	table.sort(rs)
	table.sort(bs)
	log:info(string.format("fp pdf: items page %d: runs %s; boxes %s", pg.no, table.concat(rs, " "),
			table.concat(bs, " ")))
	-- ([FP_PDF_OVERVIEW] and its own collect's runs and boxes, so many; the
	-- floor's extent with PAD round it, plan mm)
	if pg.ck then
		local nr = 0
		for _ in pairs(L.drawn) do
			nr = nr + 1
		end
		log:info(string.format("fp pdf: overview collect page %d: runs %d, boxes %d; extent %d %d",
				pg.no, nr, #L.boxes, pg.ext[1], pg.ext[2]))
	end
	return marks
end

-- A triangle's point nearest x, y (x, y outside it)
local function near_tri(tri, x, y)
	local bx, by, bd
	for i = 1, 3 do
		local a, b = tri[i], tri[i % 3 + 1]
		local dx, dy = b[1] - a[1], b[2] - a[2]
		local t = math.max(0, math.min(1, ((x - a[1]) * dx + (y - a[2]) * dy) / (dx * dx + dy * dy)))
		local qx, qy = a[1] + dx * t, a[2] + dy * t
		local dd = geom.len(qx - x, qy - y)
		if not bd or dd < bd then
			bx, by, bd = qx, qy, dd
		end
	end
	return bx, by
end

-- [FP_PDF_EXITS_MARGIN] **The markers whose text found no spot beside
-- its arrowhead, in listings** (the user's: "if cramped, collect the
-- labels into lists with leaders"), the method of build_lines' listings
-- ([FP_RUN_LABEL_LISTS]) here on the page's paper (build_lines' are a
-- scale's, all its pages' things in one plan: a page's margin is where
-- the rooms beside its own have theirs, not drawn on it): level blocks
-- of their texts inside the drawing, off every text and arrowhead drawn
-- and the page's symbols and runs' ticks (syms: their boxes), over other
-- lines as may be, no fill; each entry with a thin leader (0.15 mm) in its
-- colour from the block's side to the nearest point of its arrowhead. Spots
-- round each leftover's tip, 8 ways (straight up and down the block
-- either way), SPOTS mm out; a spot's entries the
-- leftovers whose tips are within reach on its leaders' side, the
-- nearest first, each taken while the block with it stays free. The spot
-- taking the most first (then the shortest leaders), then the next,
-- until none takes one: first blocks off the page's room (part) alone
-- (the user's: "preferably in the margin") and off the lines too (but
-- [FP_PDF_EXIT_LEGS] runs crossing them at 45 degrees or more), then
-- over lines, then anywhere, then so to LEAD_FAR. A listing's entries in
-- the order their tips go along its side or by their angle from its far
-- end, whichever crosses less, two whose leaders cross swapped. The rest
-- left for draw_markers' passes. The search build_lines' (E.list_greedy,
-- E.list_order), its spots and blocks here
-- simplified: the room tested at a block's corners and middle
local SPOTS = {3, 7, 12, 20}
local function list_markers(c, pg, left, syms)
	local d, th, gap = pg.d, (P.CAP + P.DESC) * TEXT_MM, 0.8
	local rooms = paper_rooms(pg)
	local function free(b, margin, lines)
		if b[1] < d[1] + 0.5 or b[2] < d[2] + 0.5 or b[3] > d[3] - 0.5 or b[4] > d[4] - 0.5 or
				not c.free(b, lines) then
			return false
		end
		for _, s in ipairs(syms) do
			if meet(s, b) then
				return false
			end
		end
		for _, p in ipairs(margin and {{b[1], b[2]}, {b[3], b[2]}, {b[1], b[4]},
				{b[3], b[4]}, {(b[1] + b[3]) / 2, (b[2] + b[4]) / 2}} or {}) do
			if in_rooms(rooms, p[1], p[2]) then
				return false
			end
		end
		return true
	end
	for _, m in ipairs(left) do
		local _, w = block(m[5], TEXT_MM)
		m.w = w
	end
	-- A listing at ax, ay, its block going sx, sy from there: the
	-- leftovers it takes, their tips' distances' sum, its size
	local function spot(ax, ay, sx, sy, reach, margin, lines)
		local cand = {}
		for _, m in ipairs(left) do
			local dd = geom.len(m[1] - ax, m[2] - ay)
			if not m.done and dd <= reach and (m[1] - ax) * sx <= 0.01 then
				cand[#cand + 1] = {m = m, d = dd}
			end
		end
		table.sort(cand, function(a, b)
			return a.d < b.d
		end)
		local w, h, took, sum = 0, 0, {}, 0
		for i = 1, math.min(#cand, 10) do
			local e = cand[i]
			local nw, nh = math.max(w, e.m.w + gap), h + th + (h > 0 and gap or 0)
			local x0, y0 = sx > 0 and ax or ax - nw, sy > 0 and ay or ay - nh
			if free({x0, y0, x0 + nw, y0 + nh}, margin, lines) then
				w, h, sum, took[#took + 1] = nw, nh, sum + e.d, e.m
			end
		end
		return took, sum, w, h
	end
	local function best_of(m, pass)
		local best
		for a = 0, 7 do
			local dx, dy = math.cos(a * math.pi / 4), math.sin(a * math.pi / 4)
			local sy = dy > 0.1 and 1 or -1
			-- (straight up or down, the block either way)
			for _, sx in ipairs(math.abs(dx) < 0.1 and {1, -1} or {dx < 0 and -1 or 1}) do
				for _, k in ipairs(SPOTS) do
					local ax, ay = m[1] + dx * k, m[2] + dy * k
					local took, sum, w, h = spot(ax, ay, sx, sy, pass[1], pass[2], pass[3])
					local b = #took > 0 and {took = took, sum = sum, w = w, h = h, ax = ax, ay = ay,
						sx = sx, sy = sy}
					best = E.list_better(b, best) and b or best
				end
			end
		end
		return best
	end
	-- The listing drawn: its entries' rows from its corner, each's leader
	-- from the side at its row to its arrowhead's box
	local function put(b)
		local es = {}
		local fx, fy = b.ax, b.ay + b.sy * b.h
		for _, m in ipairs(b.took) do
			m.done = true
			es[#es + 1] = {m = m, along = m[2] * b.sy,
				angle = math.atan2(math.abs(m[1] - fx), (fy - m[2]) * b.sy)}
		end
		local function rows()
			local y = b.ay
			for _, e in ipairs(es) do
				e.y = b.sy > 0 and y or y - th
				y = y + b.sy * (th + gap)
				e.from = {b.ax, e.y + th / 2}
				e.to = {near_tri(e.m.tri, b.ax, e.y + th / 2)}
			end
		end
		local least = E.list_order(es, {"along", "angle"}, rows)
		for _, e in ipairs(es) do
			local m = e.m
			c.text(b.sx > 0 and b.ax + gap or b.ax - gap - m.w, e.y, m[5], TEXT_MM, m[6], 0, HA_L,
					VA_B)
			local tb = c.boxes[#c.boxes]
			c.line(e.from[1], e.from[2], e.to[1], e.to[2], m[6], 0.15)
			log:info(string.format("fp pdf: marker box page %d: %.2f %.2f %.2f %.2f %s",
					pg.no, tb[1], tb[2], tb[3], tb[4], m[5]))
			log:info(string.format("fp pdf: marker entry page %d: %.2f %.2f %.2f %.2f; " ..
					"%.3f %.3f %.3f %.3f; %.2f %.2f %.4f %.4f; %d crossings: %s", pg.no, tb[1], tb[2],
					tb[3], tb[4], e.from[1], e.from[2], e.to[1], e.to[2], m[1], m[2], m[3], m[4],
					least, m[5]))
		end
	end
	-- ([FP_PDF_EXIT_LEGS] the first pass's blocks over runs crossing them at
	-- 45 degrees or more, as run labels may be)
	E.list_greedy(left, {{LEAD_NEAR, true, "steep"}, {LEAD_NEAR, true}, {LEAD_NEAR}, {LEAD_FAR}},
			best_of, put)
end

-- **The markers**: an arrowhead at its tip (place_heads), and the text
-- past it, turned back inward where it would leave the drawing; where
-- that meets a line or a text drawn (a label, a marker's) or an
-- arrowhead, the first free of the spots beside the run (past the tip,
-- either side of it, centred on it; then a text's width further either
-- side) a row at a time up or down, the run's way out first, with no
-- line ([FP_AUTO_BOX_LABEL] a named unlabelled box's text with its name,
-- m[7], first). [FP_PDF_EXITS_MARGIN] The rest in listings
-- (list_markers), the texts of every marker beside its arrowhead placed
-- first. One no listing takes: off its tip with a thin dark grey line
-- from it to the text's nearest edge, LEAD_NEAR at most, one crossing no
-- text; none free, so out to LEAD_FAR (more columns either side too: a
-- crowd's); none free, the first spot off the texts alone within
-- LEAD_FAR (the line as before); ([FP_PDF_RUN_LABEL_FRAME]) none, so
-- with the line across texts, the spot whose line crosses the fewest,
-- then the nearest; else there ([FP_PDF_ROOM_LABELS])
local function draw_markers(c, pg, marks)
	local d = pg.d
	local function clamp(v, a, b)
		return math.max(a, math.min(b, v))
	end
	local h, th = P.CAP * TEXT_MM, (P.CAP + P.DESC) * TEXT_MM
	local step = th + 0.6
	-- A text's width, its left and bottom edges past m's tip, by the way
	-- the run goes, and its spots' left edges
	local function start(m, s)
		local tx, ty, ux, uz = m[1], m[2], m[3], m[4]
		local _, w = block(s, TEXT_MM)
		local x = ux > 0.38 and tx + 1.2 or ux < -0.38 and tx - 1.2 - w or tx - w / 2
		local y = uz > 0.38 and ty + 1.2 or uz < -0.38 and ty - 1.2 - h or ty - h / 2
		if x + w > d[3] and ux > 0.38 then
			x = tx - 3.4 - w
		elseif x < d[1] and ux < -0.38 then
			x = tx + 3.4
		end
		if y + h > d[4] and uz > 0.38 then
			y = ty - 3.4 - h
		elseif y < d[2] and uz < -0.38 then
			y = ty + 3.4
		end
		return w, x, y, {x, tx + 1.2, tx - 1.2 - w, tx - w / 2, tx + 2.2 + w, tx - 2.2 - 2 * w}
	end
	-- m's text's spot by passes {text, reach, off the lines, across
	-- texts}: {left, bottom, text, rows moved, its line, over lines, its
	-- line's length past LEAD_NEAR, across texts}; none, nil
	local function place(m, passes)
		local tx, ty, uz = m[1], m[2], m[4]
		local b = {0, 0, 0, 0}
		for _, pass in ipairs(passes) do
			local s, reach, lines, cross = pass[1], pass[2], pass[3], pass[4]
			local sgn = uz < -0.38 and -1 or 1
			local w, x, y, xs = start(m, s)
			local cols = {}
			for i, xx in ipairs(xs) do
				cols[i] = xx
			end
			for j = 1, reach > LEAD_NEAR and math.ceil(reach / (w + 1)) or 0 do
				cols[#cols + 1] = tx + 1.2 + j * (w + 1)
				cols[#cols + 1] = tx - 1.2 - w - j * (w + 1)
			end
			-- (a spot clamped to the page's edge tried once; across texts the
			-- best kept: its line's texts, its length, its spot)
			local tried, best = {}, nil
			for k = 0, 2 * math.ceil(reach / step) do
				local yy = clamp(y + sgn * step * (k % 2 == 0 and -k / 2 or (k + 1) / 2),
						d[2] + 0.5, d[4] - 0.5 - h)
				local row = tried[yy] or {}
				tried[yy] = row
				for _, xx in ipairs(cols) do
					xx = clamp(xx, d[1] + 0.5, d[3] - 0.5 - w)
					b[1], b[2], b[3], b[4] = xx - 0.3, yy - 0.3, xx + w + 0.3, yy + th + 0.3
					local q = {tx, ty, clamp(tx, xx, xx + w), clamp(ty, yy, yy + th)}
					local ql = geom.len(q[3] - tx, q[4] - ty)
					local far = ql > 3.5
					local again = row[xx]
					row[xx] = true
					if cross and not again and ql <= reach and c.free(b, lines) then
						local n = far and c.seg_count(q) or 0
						if not best or n < best[1] or n == best[1] and ql < best[2] then
							best = {n, ql, xx, yy, k, far and q}
						end
					elseif not again and ql <= reach and c.free(b, lines) and
							(not far or c.seg_free(q)) then
						return {xx, yy, s, math.floor((k + 1) / 2), far and q, not lines,
							reach > LEAD_NEAR and ql}
					end
				end
			end
			if best then
				return {best[3], best[4], s, math.floor((best[5] + 1) / 2), best[6], true, best[2],
					true}
			end
		end
	end
	-- m's text at p (none: where it starts, "unplaced")
	local function draw(m, p)
		local col, unplaced = m[6], not p
		if unplaced then
			local w, x, y = start(m, m[5])
			p = {clamp(x, d[1] + 0.5, d[3] - 0.5 - w), clamp(y, d[2] + 0.5, d[4] - 0.5 - h), m[5]}
		end
		local text, rows, lead, over, farl = p[3], p[4], p[5], p[6], p[7]
		if lead then
			c.line(lead[1], lead[2], lead[3], lead[4], LEAD, 0.15)
			log:info(string.format("fp pdf: marker line page %d: %.3f %.3f %.3f %.3f: %s", pg.no,
					lead[1], lead[2], lead[3], lead[4], text))
		end
		if rows and rows > 0 then
			log:info(string.format("fp pdf: marker moved page %d: %d rows%s: %s", pg.no,
					rows, lead and ", a line" or "", text))
		end
		if farl then
			log:info(string.format("fp pdf: marker far page %d: %.1f mm: %s", pg.no, farl, text))
		end
		if p[8] then
			log:info(string.format("fp pdf: marker line across texts page %d: %s", pg.no, text))
		end
		if over or unplaced then
			log:info(string.format("fp pdf: marker %s page %d: %s", over and "over lines" or
					"unplaced", pg.no, text))
		end
		c.text(p[1], p[2], text, TEXT_MM, col, 0, HA_L, VA_B)
		local tb = c.boxes[#c.boxes]
		log:info(string.format("fp pdf: marker box page %d: %.2f %.2f %.2f %.2f %s",
				pg.no, tb[1], tb[2], tb[3], tb[4], text))
	end
	for _, m in ipairs(marks) do
		c.poly((arrowhead(m[1], m[2], m[3], m[4])), m[6])
		local ab = m.ab
		log:info(string.format("fp pdf: arrowhead page %d: %.2f %.2f %.2f %.2f", pg.no, ab[1],
				ab[2], ab[3], ab[4]))
	end
	-- (its passes: its text's of these, its long one's first, one with no
	-- reach past LEAD_NEAR)
	local function passes(m, ps)
		local out = {}
		for _, p in ipairs(ps) do
			if m[7] and p[2] <= LEAD_NEAR then
				out[#out + 1] = {m[7], p[2], p[3], p[4]}
			end
			out[#out + 1] = {m[5], p[2], p[3], p[4]}
		end
		return out
	end
	local left = {}
	for _, m in ipairs(marks) do
		-- ([FP_PDF_EXIT_LEGS] a column's beyond its arrowhead, its caps level
		-- with it)
		local _, w = block(m[5], TEXT_MM)
		local p = m.tb and {m[3] > 0 and m.tb[1] or m.tb[3] - w, m[2] - h / 2 - P.DESC * TEXT_MM,
			m[5]} or place(m, passes(m, {{nil, 3.5, true}}))
		if p then
			draw(m, p)
		else
			left[#left + 1] = m
		end
	end
	-- (none with listings off: a check's)
	if E.list_on() then
		list_markers(c, pg, left, marks.syms)
	end
	for _, m in ipairs(left) do
		if not m.done then
			draw(m, place(m, passes(m, {{nil, LEAD_NEAR, true}, {nil, LEAD_FAR, true},
				{nil, LEAD_FAR, false}, {nil, LEAD_FAR, false, true}})))
		end
	end
end

-- [FP_PDF_SIGNALS] A list's row's light grey band (every other row's,
-- under its texts; prints in greyscale), h high round a TEXT_MM line at
-- y (centred on its descent to cap height: y - 0.55 to y + 1.8)
local SHADE = {0.92, 0.92, 0.92}
local function band(c, x0, x1, y, h)
	local m = y + 0.6
	c.poly({{x0, m - h / 2}, {x1, m - h / 2}, {x1, m + h / 2}, {x0, m + h / 2}}, SHADE)
end

-- A table's row: texts in columns {x, width}, each squeezed to its width,
-- to MIN_MM wide at most
-- simplified: past that cut short ("..."), not wrapped
local function row_text(c, y, cols, texts, bold, dx)
	local function w(s)
		return P.width(s, bold) * TEXT_MM
	end
	-- ([FP_PDF_PAGE_SETUP] squeezed to the least, 2 mm, whatever the fit:
	-- no fit cuts a cell where another does not)
	local least = 2
	for i, t in ipairs(texts) do
		local s = P.winansi(t)
		local x, wd = cols[i][1] + (dx or 0), cols[i][2] - 1.5
		if w(s) * least / TEXT_MM > wd then
			repeat
				s = s:sub(1, -2)
			until #s <= 1 or w(s .. "...") * least / TEXT_MM <= wd
			s = s .. "..."
		end
		c.put(P.text(x, y, TEXT_MM, s, 0, w(s) > wd and 100 * wd / w(s) or nil, bold))
	end
end

-- **The layer's legend**, as the plan view draws it, scaled (its text at
-- its size where page 1's right column is wide enough, MIN_MM at least)
-- and cut between its rows into columns: page 1's right one, then two a
-- page on pages of their own ([FP_PDF_ROOM_SPLIT]); each column {x, y on
-- its paper, the plan z of its top and bottom, its page (0: page 1)}
-- simplified: a line wrapped to the column at TEXT_MM ([FP_PDF_SIGNALS]:
-- build_lines, el_legend_w) still too long (a word, the symbols left of
-- x0) shrinks the whole legend, to MIN_MM at least; past that it runs over
local function legend_layout()
	local L = elec_at(job.legend_n)
	local lg = {lx0 = math.huge, lz0 = math.huge, lz1 = -math.huge, cols = {}}
	local zs = {}
	for _, t in ipairs(L.texts) do
		if t[9] == "legend" then
			lg.lx0, lg.lz0, lg.lz1 = math.min(lg.lx0, t[1]), math.min(lg.lz0, t[2] - t[4]),
					math.max(lg.lz1, t[2] + t[4])
			zs[#zs + 1] = t[2]
		end
	end
	for _, l in ipairs(L.lines) do
		if l[6] == "legend" then
			lg.lx0 = math.min(lg.lx0, l[1], l[3])
		end
	end
	-- (its width as Helvetica has it)
	local lx1 = lg.lx0
	for _, t in ipairs(L.texts) do
		if t[9] == "legend" then
			lx1 = math.max(lx1, t[1] + P.width(P.winansi(t[3])) * t[4])
		end
	end
	-- ([FP_PDF_LIST_COLUMNS] its scale as A4's at most, for its columns on
	-- the listing pages)
	local gx, wide, n = LEGEND_X, math.min(LEGEND_W, LEGEND_A4), job.legend_n
	lg.f = math.max(MIN_MM / (TEXT_MM * n), math.min(1 / n, lx1 > lg.lx0 and
			wide / (lx1 - lg.lx0) or math.huge))
	-- The columns: rows down to the first that does not fit (room kept
	-- under each for the markers' note, its four lines)
	table.sort(zs, function(a, b) return a > b end)
	-- (past page 1 two an A4 column, at A4's x, LN columns a sheet)
	local cont_top = LH - MARGIN - 8
	local function column(top)
		local k = #lg.cols - 1
		local c = k < 0 and {x = gx, y = LEGEND_TOP + 3, page = 0, h = LEGEND_TOP -
				MARGIN - STRIP - 30} or {x = 210 * (math.floor(k / 2) % LN) +
				(k % 2 == 0 and MARGIN + 5 or 110), y = cont_top,
				page = math.floor(k / (2 * LN)) + 1, h = cont_top - MARGIN - STRIP - 18}
		c.top = top
		lg.cols[#lg.cols + 1] = c
		return c
	end
	local col, last = column(lg.lz1), nil
	for i, z in ipairs(zs) do
		local b = zs[i + 1] and (z + zs[i + 1]) / 2 or lg.lz0
		if last and (col.top - b) * lg.f > col.h then
			col.bottom = last
			col = column(last)
		end
		last = b
	end
	col.bottom = lg.lz0
	lg.pages = col.page
	job.legend = lg
end

-- A legend column's lines (by their middle) and texts
local function draw_legend(c, col)
	local L, lg = elec_at(job.legend_n), job.legend
	local f = lg.f
	local function at(x, z)
		return col.x + (x - lg.lx0) * f, col.y + (z - col.top) * f
	end
	local function mine(z)
		return z <= col.top and (z > col.bottom or col.bottom == lg.lz0)
	end
	-- ([FP_CIRCUIT_LABELS] the feed mark's head, its "stub" fill, for a
	-- check: drawn whatever cut_skip says of a page's)
	local heads = 0
	for _, l in ipairs(L.lines) do
		if l[6] == "legend" and mine((l[2] + l[4]) / 2) then
			local a1, a2 = at(l[1], l[2])
			local b1, b2 = at(l[3], l[4])
			heads = heads + (l[10] == "stub" and type(l[9]) == "table" and 1 or 0)
			if type(l[9]) == "table" then
				-- ([FP_EL_FILL_MOUNTING] the flush sample's fill)
				local pts = {}
				for k, q in ipairs(l[9]) do
					pts[k] = {at(q[1], q[2])}
				end
				c.poly(pts, rgb(l[5]))
			else
				c.line(a1, a2, b1, b2, rgb(l[5]), l[8] and 0.6 or 0.25)
			end
		end
	end
	for _, t in ipairs(L.texts) do
		if t[9] == "legend" and mine(t[2]) then
			local x, y = at(t[1], t[2])
			c.text(x, y, t[3], t[4] * f, rgb(t[5]), -t[6], t[7], t[8])
		end
	end
	log:info("fp pdf: legend mark heads " .. heads)
end

-- The markers' note, under the legend's last column ([FP_AUTO_BOX_LABEL]
-- and with a box unlabelled the auto labels')
local function legend_note(c, col)
	c.text(col.x, col.y - math.max(0, col.top - col.bottom) * job.legend.f - 4,
			"p.5 C3 2-K1: the run goes on to box 2-K1,\n" ..
			"on page 5 in grid cell C3 (arrowhead: its way)" ..
			(job.auto and "\n4-*257: no label set, its circuit and\nthe box's number in the plan" or
			""),
			TEXT_MM, BLACK, 0, HA_L, VA_T)
end

-- A page of the legend's columns past page 1's
local function legend_page(c, pg)
	local cols = job.legend.cols
	for i, col in ipairs(cols) do
		if col.page == pg.k then
			draw_legend(c, col)
			if i == #cols then
				legend_note(c, col)
			end
		end
	end
end

-- **Page 1**: the rooms, in Electrical the symbol legend beside them
local function index_page(c, pg)
	c.fill_rgb(BLACK)
	c.text(MARGIN + 5, pg.h - MARGIN - 5, job.subtitle, 5, BLACK, 0, HA_L, VA_T,
			false, true)
	-- [FP_FURNITURE_GLB] The imported models' licences, under it
	local own, cc0, by = 0, 0, {}
	for _, e in ipairs(E.doc.of_type("definition")) do
		if (e.strs.model or "") ~= "" then
			if e.ints.licence == 2 then
				by[#by + 1] = e.strs.author ~= "" and e.strs.author or "(no author)"
			elseif e.ints.licence == 1 then
				cc0 = cc0 + 1
			else
				own = own + 1
			end
		end
	end
	local lic = {}
	if own > 0 then lic[#lic + 1] = own .. " used by the uploader's right" end
	if cc0 > 0 then lic[#lic + 1] = cc0 .. " CC0" end
	if #by > 0 then lic[#lic + 1] = "CC-BY by " .. table.concat(by, ", ") end
	if #lic > 0 then
		c.text(MARGIN + 5, pg.h - MARGIN - 12, "Furniture models: " ..
				table.concat(lic, "; "), 3, BLACK, 0, HA_L, VA_T)
		log:info("fp pdf: models " .. table.concat(lic, "; "))
	end
	local top = LEGEND_TOP
	-- ([FP_PDF_OVERVIEW] the overview's row first)
	local ov = job.overview and 1 or 0
	local n = #job.rooms + 2 + ov
	local step = math.min(ROW, (top - MARGIN - STRIP - 5) / n)
	local cols = {{MARGIN + 5, 50}, {MARGIN + 55, 25}, {MARGIN + 80, 15}}
	row_text(c, top, cols, {"Room", "Net area", "Page"}, true)
	c.line(MARGIN + 4, top - 1.9, MARGIN + 96, top - 1.9, BLACK, 0.2)
	local total = 0
	if ov == 1 then
		row_text(c, top - step, cols, {"Overview", "", tostring(job.overview.no)})
	end
	for i, rm in ipairs(job.rooms) do
		i = i + ov
		if i % 2 == 0 then
			band(c, MARGIN + 4, MARGIN + 96, top - i * step, step)
			c.fill_rgb(BLACK)
		end
		row_text(c, top - i * step, cols, {rm.name, E.m2(rm.net), not rm.first and "-" or
				rm.first == rm.last and tostring(rm.first) or rm.first .. "-" .. rm.last})
		total = total + rm.net
	end
	row_text(c, top - (#job.rooms + 1 + ov) * step, cols, {"Total", E.m2(total), ""},
			true)
	if not job.elec_mode then
		return
	end
	local col = job.legend.cols[1]
	draw_legend(c, col)
	if #job.legend.cols == 1 then
		legend_note(c, col)
	end
end

-- The box and run tables, over pages: their rows, each {texts, bold}
-- simplified: a fixed row height, a long name squeezed into its column
-- (columns {head, width}, side by side over the page's 180 mm: their
-- {x, width}s and heads)
local function columns(list)
	local cols, heads, x = {}, {}, MARGIN + 5
	for i, c in ipairs(list) do
		cols[i], heads[i], x = {x, c[2]}, c[1], x + c[2]
	end
	return cols, heads
end
local BOX_COLS, BOX_HEADS = columns({{"Label", 30}, {"Name", 45}, {"Height", 17},
	{"Mount", 12}, {"Inserts", 48}, {"Cell", 15}, {"Existing", 13}})
local RUN_COLS, RUN_HEADS = columns({{"From", 26}, {"From cell", 13}, {"To", 26},
	{"To cell", 13}, {"Cable or wires", 32}, {"Conductors", 28}, {"Length", 11},
	{"Conduit", 11}, {"Existing", 20}})
local SUB_COLS = {{MARGIN + 5, 180}}
-- The runs the run table lists: those drawn on this floor with a box on
-- it (a riser's passing a floor between none)
local function floor_runs()
	local d, out = E.doc, {}
	for id in pairs(elec_at(job.legend_n).drawn) do
		local e = d.ents[id]
		local a, b = d.ents[e.ints.a], d.ents[e.ints.b]
		if a and a.ints.layout == S.layout or b and b.ints.layout == S.layout then
			out[#out + 1] = id
		end
	end
	return out
end
-- [FP_PDF_SIGNALS] A box's place in drawing order: its page, its cell's
-- row (top down) and column (left to right); on no page last
local function place_key(id)
	local at = job.box_at[id]
	local col, row = (at and at.cell or ""):match("^(%a+)(%d+)$")
	return at and at.page or math.huge, tonumber(row) or 0, col or ""
end
-- (rows of keys k, then id)
local function by_key(a, b)
	for i = 1, #a.k do
		if a.k[i] ~= b.k[i] then
			return a.k[i] < b.k[i]
		end
	end
	return a.id < b.id
end
-- [FP_PDF_TABLE_GROUPS] A label's natural order key: its numbers by value
-- ("1-O2", "1-O30", "2-O10"; "12,13-O33" by its 12)
local function natural(s)
	return (s:gsub("%d+", function(n) return ("0"):rep(10 - #n) .. n end))
end
local function table_rows()
	local d, rows = E.doc, {}
	-- (each data row its column heads and its group's subheading, repeated
	-- on a page it starts, and its number in its group: the bands every
	-- other one, restarting after each subheading)
	local heads, sub, k
	local function group(text)
		sub = {cols = SUB_COLS, bold = true, sub = true, sec = heads, t = {text},
			cont = {cols = SUB_COLS, bold = true, sub = true, t = {text .. " (continued)"}}}
		rows[#rows + 1], k = sub, 0
	end
	local function row(cols, t)
		k = k + 1
		rows[#rows + 1] = {cols = cols, sec = heads, grp = sub, i = k, t = t}
	end
	-- ([FP_PDF_TABLE_GROUPS] by page in drawing order, a subheading each,
	-- on none last; in a page by label, set ones first, then auto ones,
	-- then by name)
	-- [FP_MULTI_BOARD] **The boards**, by building then number, each its
	-- heading (its building where boards are in several, its number where
	-- its building has more), its supply, its notes wrapped, its circuits
	-- simplified: the circuits black, not in their colours; a note's line
	-- wrapped at 100 characters
	local pre = el.board_prefixes(d.ents)
	local bs = {}
	for _, b in ipairs(d.of_type("ebox")) do
		if b.ints.role == el.ROLE.board then
			bs[#bs + 1] = b
		end
	end
	table.sort(bs, function(a, b)
		local ga, gb = pre.bld[a.id], pre.bld[b.id]
		if ga ~= gb then
			return ga < gb
		end
		return a.ints.number ~= b.ints.number and a.ints.number < b.ints.number or
				a.ints.number == b.ints.number and a.id < b.id
	end)
	rows[#rows + 1] = {cols = SUB_COLS, bold = true, head = "Boards"}
	local cs = E.elec_circuits()
	for _, b in ipairs(bs) do
		group((pre.many and pre.bld[b.id] .. ": " or "") .. "Board " ..
				(pre[b.id] ~= "" and b.ints.number .. " " or "") .. "'" .. b.strs.name ..
				"', main fuse " .. b.ints.fuse .. " A")
		local s = d.ents[b.lists.supply[1] or 0]
		row(SUB_COLS, {"Supply: " .. (s and "circuit " .. el.circuit_ref(d.ents, s) or "Peer")})
		local notes = b.strs.notes or ""
		for l in (notes ~= "" and notes .. "\n" or ""):gmatch("(.-)\n") do
			repeat
				local cut = #l > 100 and (l:sub(1, 100):match("^.*() ") or 101) or #l + 1
				-- (plain text: no band)
				rows[#rows + 1] = {cols = SUB_COLS, sec = heads, grp = sub, t = {l:sub(1, cut - 1)}}
				l = l:sub(cut):gsub("^ ", "")
			until l == ""
		end
		for _, c in ipairs(cs) do
			if c.ints.board == b.id then
				row(SUB_COLS, {E.circuit_text(c, true)})
			end
		end
	end
	rows[#rows + 1] = {gap = true}
	rows[#rows + 1] = {cols = BOX_COLS, bold = true, head = "Boxes, by page and label"}
	rows[#rows + 1] = {cols = BOX_COLS, bold = true, t = BOX_HEADS}
	heads = rows[#rows]
	local list = {}
	for id, b in pairs(job.boxes) do
		local label, name = el.box_label(d.ents, id, true), el.box_name(d.ents, id, true)
		local at = job.box_at[id]
		list[#list + 1] = {id = id, label = label, name = name, b = b, k = {at and at.page or
			math.huge, (d.ents[id].strs.label or "") == "" and 1 or 0, natural(label), name}}
	end
	table.sort(list, by_key)
	local ins = elec_at(job.legend_n).inserts
	local last
	for _, x in ipairs(list) do
		local i, at = x.b.e.ints, job.box_at[x.id]
		if x.k[1] ~= last then
			last = x.k[1]
			group(at and job.pages[at.page].title .. ", p." .. at.page or "Not on a room page")
		end
		-- ([FP_PDF_TABLE_EXISTING] the inserts: a controller's as listed, an
		-- outlet's kind and count as the bill of materials', equipment's
		-- connection)
		row(BOX_COLS, {x.label, x.name, i.wall ~= 0 and tostring(i.height) or
			({[0] = "ceiling", "attic", "crawl space"})[i.place or 0] or "ceiling",
			i.surface == 1 and "surface" or "flush",
			ins[x.id] or i.role == el.ROLE.outlet and el.outlet_text(i) or
			i.role == el.ROLE.equipment and "connection" or
			i.role == el.ROLE.sensor and el.sensor_text(i) or "", at and at.cell or "",
			i.exist == 1 and "existing" or "new"})
	end
	rows[#rows + 1] = {gap = true}
	-- ([FP_PDF_SIGNALS] by circuit, none last, a subheading each (two of
	-- a number apart, by id); then the From box's place, then the To box's)
	-- simplified: a run is on its one circuit (twins are runs of their own,
	-- each its own cable and conductors, "PE N L1 S(A)" as the drawing's
	-- label says them, not joined as there)
	rows[#rows + 1] = {cols = RUN_COLS, bold = true, head = "Runs, by circuit"}
	rows[#rows + 1] = {cols = RUN_COLS, bold = true, t = RUN_HEADS}
	heads = rows[#rows]
	local der, runs = E.elec_derived(), {}
	for _, id in ipairs(floor_runs()) do
		local e = d.ents[id]
		local c = d.ents[e.ints.circuit]
		local p1, r1, c1 = place_key(e.ints.a)
		local p2, r2, c2 = place_key(e.ints.b)
		runs[#runs + 1] = {e = e, c = c, r = der.runs[id], id = id,
			k = {c and E.circuit_key(c) or math.huge, c and c.id or math.huge, p1, r1, c1, p2,
			r2, c2}}
	end
	table.sort(runs, by_key)
	-- (a box's page and cell, "p.7 G4": a run crosses pages)
	local function at_text(id)
		local at = job.box_at[id]
		return at and "p." .. at.page .. " " .. at.cell or "-"
	end
	-- ([FP_CONDUIT_AUTO_SIZE] its conduit: the size, " set" its own; one
	-- there already "ex", its size unknown unless its own; none empty)
	local function conduit_text(o, own)
		return not o.conduit and "" or o.conduit_exist and
				(own > 0 and own .. " ex" or "ex") or o.conduit_d .. (own > 0 and " set" or "")
	end
	-- ([FP_PDF_TABLE_EXISTING] what of a run's conductors is there
	-- already: all of the run (its conduit too) "existing", none "new",
	-- else its label's tokens, "N L1"; a cable's none, as derive buys it
	-- whole)
	local function exist_text(o)
		if o.exist then
			return "existing"
		end
		local t = {}
		for _, it in ipairs(o.kind == 1 and o.items or {}) do
			t[#t + 1] = it.exist and it.key or nil
		end
		return #t > 0 and table.concat(t, " ") or "new"
	end
	last = nil
	for _, r in ipairs(runs) do
		if r.k[2] ~= last then
			last = r.k[2]
			group(r.c and E.circuit_text(r.c) or "No circuit")
		end
		local a, b = r.e.ints.a, r.e.ints.b
		row(RUN_COLS, {box_text(a, true), at_text(a), box_text(b, true), at_text(b),
			-- ([FP_SENSORS] a signal cable beside mains: why it may be, the
			-- standard's reference left to the listing)
			(r.r.cable or "") .. (r.r.mains and ", " .. (r.r.mains:gsub(" %(SFS[^)]*%)", "")) or ""),
			el.items_short(r.r.items, der),
			string.format("%.1f m", r.r.len / 1000), conduit_text(r.r, r.e.ints.conduit_d),
			exist_text(r.r)})
	end
	return rows
end
-- [FP_PDF_TABLE_GROUPS] The tables' rows over pages, per rows a page at
-- most: a page starting inside a table its column heads again, inside a
-- group then its subheading "(continued)"; a title, column heads or a
-- subheading never a page's last row, a gap never its first
local TABLE_BOTTOM = MARGIN + STRIP + 5
local function paginate(rows, per)
	local out, i = {}, 1
	while i <= #rows do
		local list = {}
		if #out > 0 then
			i = rows[i].gap and i + 1 or i
			list[1] = rows[i].sec
			list[#list + 1] = rows[i].grp and rows[i].grp.cont
		end
		local first = i
		while i <= #rows and #list < per do
			list[#list + 1], i = rows[i], i + 1
		end
		while i <= #rows and i > first + 1 and list[#list].bold do
			list[#list], i = nil, i - 1
		end
		out[#out + 1] = list
	end
	return out
end
-- ([FP_PDF_LIST_COLUMNS] a sheet's columns, rows_list each, 210 mm apart)
local function table_page(c, pg)
	for k, list in ipairs(pg.rows_list) do
		local y, dx = TABLE_TOP, 210 * (k - 1)
		-- (A4's width on a larger page too: the columns')
		local x0, x1 = MARGIN + 4 + dx, MARGIN + 186 + dx
		for _, r in ipairs(list) do
			if r.head then
				c.fill_rgb(BLACK)
				c.put(P.text(MARGIN + 5 + dx, y, 4, r.head, 0, nil, true))
			elseif r.t then
				-- (every other row banded, a rule under the column heads: a
				-- row read across; a subheading neither)
				if r.bold and not r.sub then
					c.line(x0, y - 1.9, x1, y - 1.9, BLACK, 0.2)
				elseif r.i and r.i % 2 == 0 then
					band(c, x0, x1, y, ROW)
				end
				c.fill_rgb(BLACK)
				row_text(c, y, r.cols, r.t, r.bold, dx)
			end
			y = y - ROW
		end
	end
end
-- (two columns' sheet split down its middle, its right half used)
local function list_split(c, pg, right)
	if right then
		c.line(pg.w / 2, MARGIN + STRIP, pg.w / 2, pg.h - MARGIN, GREY, 0.25)
	end
end

local function draw_page(pg)
	local c = canvas()
	if pg.kind == "index" then
		index_page(c, pg)
		strip(c, pg, "Rooms" .. (job.elec_mode and " and legend" or ""))
	elseif pg.kind == "legend" then
		legend_page(c, pg)
		local right
		for _, col in ipairs(job.legend.cols) do
			right = right or LN > 1 and col.page == pg.k and col.x > pg.w / 2
		end
		list_split(c, pg, right)
		strip(c, pg, "Legend, continued")
	elseif pg.kind == "table" then
		table_page(c, pg)
		list_split(c, pg, #pg.rows_list > 1)
		strip(c, pg, "Boxes and runs")
	else
		local d = pg.d
		local clip = "q " .. P.n(d[1]) .. " " .. P.n(d[2]) .. " " .. P.n(d[3] - d[1]) ..
				" " .. P.n(d[4] - d[2]) .. " re W n\n"
		c.put(clip)
		architecture(c, pg)
		local t0 = buildat.get_time_us()
		local marks = job.elec_mode and electrical(c, pg)
		c.restore()
		if marks then
			draw_markers(c, pg, marks)
		end
		c.put(clip)
		room_labels(c, pg)
		c.restore()
		-- ([FP_PDF_EXITS_MARGIN] the arrowheads' placing, before, too)
		log:info(string.format("fp pdf: placed page %d in %.1f ms", pg.no,
				(buildat.get_time_us() - t0 + (pg.heads_us or 0)) / 1000))
		strip(c, pg, pg.title)
	end
	return c.done()
end

-- **Which page is which** (before any is drawn: the markers and the box
-- table name pages): the rooms and boxes, the scales, the cells
local function plan_pages()
	local d = E.doc
	local rooms = {}
	for id, r in pairs(E.room_data) do
		rooms[#rooms + 1] = {id = id, name = d.ents[id].strs.name, net = r.net}
	end
	table.sort(rooms, function(a, b)
		local x, y = a.name:lower(), b.name:lower()
		return x ~= y and x < y or x == y and a.id < b.id
	end)
	job.rooms = rooms
	-- The boxes' rooms, as the plan view places them (any scale's)
	job.boxes, job.box_room, job.leaving = {}, {}, {}
	local has, loose = {}, false
	if job.elec_mode then
		for _, b in ipairs(elec_at(50).boxes) do
			local x, z = b.x, b.z
			if b.wall then
				x, z = b.wx + b.vx * 10, b.wz + b.vz * 10
			end
			local r = E.room_at(x, z)
			job.boxes[b.id], job.box_room[b.id] = b, r
			job.auto = job.auto or el.box_label(d.ents, b.id) == ""
			if r then
				has[r] = true
			else
				loose = true
			end
		end
	end
	local pages = {{kind = "index", w = PW, h = PH}}
	local function extent_of(pts, x0, z0, x1, z1)
		for _, p in ipairs(pts) do
			x0, z0 = math.min(x0 or p[1], p[1]), math.min(z0 or p[2], p[2])
			x1, z1 = math.max(x1 or p[1], p[1]), math.max(z1 or p[2], p[2])
		end
		return x0, z0, x1, z1
	end
	for _, rm in ipairs(rooms) do
		if not job.elec_mode or has[rm.id] then
			rm.ext = {extent_of(E.room_data[rm.id].pts)}
			rm.parts = room_parts(rm, unpack(rm.ext))
		end
	end
	-- [FP_PDF_PAGE_SETUP] **Rooms sharing a page** (the user's: "capable
	-- of automatically including more than one room per sheet when they
	-- fit"; "two small neighbouring rooms"): a room on a page of its own,
	-- in turn, takes its neighbours on one too (their outlines 500 mm
	-- apart at most, about a wall, from one of the page's rooms), the
	-- nearest first, each on a page of its own at the page's scale where
	-- all of them fit it together at that scale; a room taken, or whose
	-- turn has come, none's again. The page titled with their names, its
	-- polys theirs, a run between them none's exit. [FP_PDF_SCALE_STEPS]
	-- In Normal (STEP_SHARE) a room on another of its steps too,
	-- the page then at the coarser of the two where they fit (never
	-- coarser than the coarser room's own: rooms not tiny); in Sparse
	-- (its detail kept) each scale's rooms alone
	-- (outlines apart: their corners' least distance to the other's edges,
	-- exact for outlines that do not cross; rooms do not)
	local function apart(a, b)
		local best = math.huge
		for _, ab in ipairs({{a, b}, {b, a}}) do
			local q = ab[2]
			for _, v in ipairs(ab[1]) do
				for i, s in ipairs(q) do
					local t = q[i % #q + 1]
					best = math.min(best, select(4, geom.nearest_on_segment(v[1], v[2], s[1], s[2], t[1],
						t[2])))
				end
			end
		end
		return best
	end
	local room_pages = {}
	for _, rm in ipairs(rooms) do
		local pg = rm.parts and not rm.taken and #rm.parts == 1 and rm.parts[1]
		local on, names, tried, e = {rm}, {rm.name}, {}, rm.ext
		rm.taken = rm.taken or rm.parts and "turn"
		while pg do
			local best, bd
			for _, o in ipairs(rooms) do
				if o.parts and #o.parts == 1 and not o.taken and not tried[o] and
						(o.parts[1].n == pg.n or STEP_SHARE) then
					for _, m in ipairs(on) do
						local g = apart(E.room_data[m.id].pts, E.room_data[o.id].pts)
						if g <= 500 and (not bd or g < bd) then
							best, bd = o, g
						end
					end
				end
			end
			if not best then
				break
			end
			tried[best] = true
			local b = best.ext
			local u = {math.min(e[1], b[1]), math.min(e[2], b[2]), math.max(e[3], b[3]),
				math.max(e[4], b[4])}
			local n = math.max(pg.n, best.parts[1].n)
			if fit({}, u[1], u[2], u[3], u[4], {n}) then
				fit(pg, u[1], u[2], u[3], u[4], {n})
				e, best.taken, pg.polys[best.id] = u, "shared", E.room_data[best.id].pts
				on[#on + 1], names[#names + 1] = best, best.name
			end
		end
		if pg then
			pg.title = table.concat(names, ", ")
		end
		for _, p in ipairs(rm.taken ~= "shared" and rm.parts or {}) do
			room_pages[#room_pages + 1] = p
		end
	end
	local x0, z0, x1, z1
	for _, o in pairs(E.outlines or {}) do
		x0, z0, x1, z1 = extent_of(o.pts, x0, z0, x1, z1)
	end
	for _, r in pairs(E.room_data) do
		x0, z0, x1, z1 = extent_of(r.pts, x0, z0, x1, z1)
	end
	for _, b in pairs(job.boxes) do
		x0, z0, x1, z1 = extent_of({{b.x, b.z}}, x0, z0, x1, z1)
	end
	if x0 and (loose or #room_pages == 0) then
		local pg = {kind = "overview", title = "Floor overview"}
		fit(pg, x0, z0, x1, z1, ALL_SCALES)
		room_pages[#room_pages + 1] = pg
	end
	if #room_pages == 0 then
		return nil
	end
	job.legend_n = room_pages[1].n
	-- Each page's boxes and runs; each box's page (pg: numbered below,
	-- renumber) and cell
	job.box_at = {}
	for _, pg in ipairs(room_pages) do
		pg.boxes, pg.runs = {}, {}
		for id in pairs(job.boxes) do
			local b, k = nil, pg.cut
			local r = job.box_room[id]
			if pg.polys and pg.polys[r] or not (pg.polys or r) then
				for _, q in ipairs(elec_at(pg.n).boxes) do
					b = q.id == id and q or b
				end
			end
			if b and (not k or b.x >= k[1] and b.x < k[3] and b.z >= k[2] and b.z < k[4]) then
				pg.boxes[id] = true
				local x, y = px(pg, b.x, b.z)
				job.box_at[id] = {pg = pg, cell = cell(pg, x, y)}
			end
		end
		-- [FP_PDF_MARGIN_BOXES] (pg.extra) a box of another room on the
		-- drawing (its symbol by its reach) with a run to one of the page's
		-- own boxes on the drawing all the way (not a cut board run: its
		-- mark) on it too: drawn, those runs whole, its others not at all;
		-- job.box_at its own page still. Not a split room's own box past
		-- its seam (its exits as before)
		-- simplified: a symbol's reach 2.7 units round its point
		pg.extra = {}
		local L, inside = job.elec_mode and pg.kind == "room" and elec_at(pg.n), {}
		local function on(x, y, r)
			return x - r >= pg.d[1] and x + r <= pg.d[3] and y - r >= pg.d[2] and y + r <= pg.d[4]
		end
		for _, q in ipairs(L and L.boxes or {}) do
			local x, y = px(pg, q.x, q.z)
			inside[q.id] = job.boxes[q.id] and not pg.boxes[q.id] and on(x, y, 2.7 * SYM_MM) and
					not (pg.cut and pg.polys[job.box_room[q.id]]) or nil
		end
		for id, pts in pairs(next(inside) and L.drawn or {}) do
			local e, all = d.ents[id], not L.cuts[id]
			for _, p in ipairs(all and pts or {}) do
				local x, y = px(pg, p[1], p[2])
				all = all and on(x, y, 0)
			end
			for _, o in ipairs(all and {{e.ints.a, e.ints.b}, {e.ints.b, e.ints.a}} or {}) do
				if inside[o[1]] and pg.boxes[o[2]] and not pg.extra[o[2]] then
					pg.boxes[o[1]], pg.extra[o[1]] = true, true
				end
			end
		end
		if job.elec_mode then
			for id in pairs(elec_at(pg.n).drawn) do
				local e = d.ents[id]
				local a, b = e.ints.a, e.ints.b
				if pg.boxes[a] and not pg.extra[a] or pg.boxes[b] and not pg.extra[b] then
					pg.runs[id] = true
				end
			end
		end
	end
	-- [FP_PDF_OVERVIEW] **The overview** (the user's: "one extra page which
	-- shows the full plan, with the inter-sheet runs"), Electrical's first
	-- drawing page where a run leaves a page: the whole floor filling its
	-- drawing, its runs the ones leaving a page (exits(), known
	-- before the pages' numbers: none in it), its boxes their ends on the
	-- floor, its collect its own (ck: of them alone, el_only); its exits a
	-- riser's alone (its other boxes on it); page 1's list its row
	local ov
	if job.elec_mode then
		for _, pg in ipairs(room_pages) do
			exits(pg, elec_at(pg.n))
		end
		-- ([FP_CIRCUIT_LABELS] and the cut board runs: their marks)
		local ovr = {}
		for id, v in pairs(job.leaving) do
			ovr[id] = v
		end
		for _, pg in ipairs(room_pages) do
			for id in pairs(elec_at(pg.n).cuts) do
				ovr[id] = true
			end
		end
		if next(ovr) then
			ov = {kind = "overview", title = "Overview", ck = "ov", runs = ovr, boxes = {}}
			-- (the user's: "a free-form scale to maximize page use": the
			-- floor and PAD round it filling the drawing, either way, 1:n
			-- rounded up to a whole n)
			local best
			for _, land in ipairs({true, false}) do
				frame(ov, land, 1, (x0 + x1) / 2, (z0 + z1) / 2)
				local n = math.ceil(math.max((x1 - x0 + 2 * PAD) / (ov.d[3] - ov.d[1]),
						(z1 - z0 + 2 * PAD) / (ov.d[4] - ov.d[2])))
				best = (not best or n < best[2]) and {land, n} or best
			end
			frame(ov, best[1], best[2], (x0 + x1) / 2, (z0 + z1) / 2)
			ov.ext = {x1 - x0 + 2 * PAD, z1 - z0 + 2 * PAD}
			local only = {}
			for id in pairs(ov.runs) do
				only[id] = true
				for _, b in ipairs({d.ents[id].ints.a, d.ents[id].ints.b}) do
					ov.boxes[b] = job.boxes[b] and true or nil
					only[b] = ov.boxes[b]
				end
			end
			job.overview, job.only = ov, {ov = only}
		end
		legend_layout()
		for k = 1, job.legend.pages do
			pages[#pages + 1] = {kind = "legend", k = k, w = LW, h = LH}
		end
		pages[#pages + 1] = ov
	end
	for _, pg in ipairs(room_pages) do
		pages[#pages + 1] = pg
	end
	local function renumber()
		for i, pg in ipairs(pages) do
			pg.no = i
		end
		for _, at in pairs(job.box_at) do
			at.page = at.pg.no
		end
	end
	renumber()
	job.pages = pages
	-- [FP_PDF_TABLE_GROUPS] The tables after page 1 (and the legend's), as
	-- many pages as their rows take: paginated as numbered without them
	-- (the groups and their order do not change as the room pages move on),
	-- then again with the boxes' pages moved on past them
	if job.elec_mode then
		local per = math.floor((TABLE_TOP - TABLE_BOTTOM) / ROW) + 1
		-- ([FP_PDF_LIST_COLUMNS] LN columns of rows a page)
		local n = math.ceil(#paginate(table_rows(), per) / LN)
		local at0 = #pages - #room_pages - (ov and 1 or 0)
		for k = 1, n do
			table.insert(pages, at0 + k, {kind = "table", k = k, w = LW, h = LH,
				rows_list = {}})
		end
		renumber()
		for k, list in ipairs(paginate(table_rows(), per)) do
			local l = pages[at0 + math.ceil(k / LN)].rows_list
			l[#l + 1] = list
		end
	end
	-- [FP_PDF_RUN_LABEL_FRAME] Each run's pages' drawings at a scale, plan
	-- mm, and the layer collected again with them (the runs' labels inside;
	-- [FP_BOX_LABEL_LISTS] each box's page's, its listing entry there)
	-- ([FP_BOX_LABEL_LISTS] and its markers' arrowheads' boxes,
	-- [FP_PDF_EXITS_MARGIN] placed first, plan mm: the listings off them,
	-- and the labels of what their pages draw; [FP_PDF_EXIT_LEGS] after
	-- the tables: the markers' page numbers as drawn, a column's widths)
	-- simplified: a page's on every page at its scale; on a page it is not
	-- on, a listing kept off a bit of a run needlessly
	if job.elec_mode then
		job.heads = {}
		room_pages[#room_pages + 1] = ov
		for _, pg in ipairs(room_pages) do
			local hs = job.heads[pg.ck or pg.n] or {}
			job.heads[pg.ck or pg.n] = hs
			local mx, my = (pg.d[1] + pg.d[3]) / 2, (pg.d[2] + pg.d[4]) / 2
			place_heads(pg, elec_at(pg.n, pg.ck))
			-- (with the runs and boxes its page draws: a label keeps off the
			-- arrowheads on its own pages alone)
			local on = {}
			for _, ids in ipairs({pg.runs, pg.boxes}) do
				for id in pairs(ids) do
					on[id] = true
				end
			end
			-- ([FP_PDF_EXIT_LEGS] a column's texts too)
			for _, x in ipairs(pg.exits) do
				for _, ab in ipairs({x.ab, x.tb}) do
					hs[#hs + 1] = {cx = pg.cx + ((ab[1] + ab[3]) / 2 - mx) * pg.n,
						cz = pg.cz + ((ab[2] + ab[4]) / 2 - my) * pg.n, ux = 1, uz = 0,
						hw = (ab[3] - ab[1]) / 2 * pg.n, hh = (ab[4] - ab[2]) / 2 * pg.n, on = on}
				end
			end
			-- ([FP_PDF_EXIT_LEGS] and a run with a leg on the page its curve
			-- past the leg's start (a margin arrowhead's: past its tip) for its
			-- own labels and ticks (those on its line drawn), a box a straight
			-- stretch (within 0.3 mm of the chord), 0.5 mm round; each leg for
			-- every label on the page; a curve's, own, not for the listings:
			-- a margin run's curve goes on over the next room's page)
			-- simplified: by scale, not page: on another page at the scale
			-- over the drawing here, the run's labels off that bit of its
			-- curve too; scoped by page would take el_heads a page each (one
			-- placed past a tip anyway, as a fallback, electrical leaves out on
			-- that page if another draws it)
			local function add(ax, ay, bx, by, on1)
				local l = geom.len(bx - ax, by - ay)
				hs[#hs + 1] = l > 0 and {cx = pg.cx + ((ax + bx) / 2 - mx) * pg.n,
					cz = pg.cz + ((ay + by) / 2 - my) * pg.n, ux = (bx - ax) / l, uz = (by - ay) / l,
					hw = (l / 2 + 0.5) * pg.n, hh = 0.8 * pg.n, on = on1, cut = on1 ~= on} or nil
			end
			for id, leg in pairs(pg.cuts) do
				local ps = stretch(leg.q, leg.s, leg.s0, leg.s_out)
				local a, own = 1, {[id] = true}
				for b = 3, #ps do
					local ax, ay, bx, by = ps[a][1], ps[a][2], ps[b][1], ps[b][2]
					local l, ok = math.max(geom.len(bx - ax, by - ay), 1e-9), true
					for k = a + 1, b - 1 do
						ok = ok and math.abs((bx - ax) * (ps[k][2] - ay) - (by - ay) * (ps[k][1] - ax)) / l <= 0.3
					end
					if not ok then
						add(ax, ay, ps[b - 1][1], ps[b - 1][2], own)
						a = b - 1
					end
				end
				add(ps[a][1], ps[a][2], ps[#ps][1], ps[#ps][2], own)
				if leg.to then
					add(leg.p0[1], leg.p0[2], leg.to[1], leg.to[2], on)
				end
			end
		end
		job.drawings = {}
		for _, pg in ipairs(room_pages) do
			local f = job.drawings[pg.ck or pg.n] or {}
			job.drawings[pg.ck or pg.n], job.elec[pg.ck or pg.n] = f, nil
			local hw, hh = (pg.d[3] - pg.d[1]) / 2 * pg.n, (pg.d[4] - pg.d[2]) / 2 * pg.n
			for _, ids in ipairs({pg.runs, pg.boxes}) do
				for id in pairs(ids) do
					-- ([FP_PDF_MARGIN_BOXES] a box's own page's only)
					if not (ids == pg.boxes and pg.extra and pg.extra[id]) then
						f[id] = f[id] or {}
						table.insert(f[id], {pg.cx - hw, pg.cz - hh, pg.cx + hw, pg.cz + hh})
					end
				end
			end
		end
		for _, pg in ipairs(room_pages) do
			elec_at(pg.n, pg.ck)
		end
	end
	for _, rm in ipairs(rooms) do
		for _, pg in ipairs(room_pages) do
			if pg.polys and pg.polys[rm.id] then
				rm.first, rm.last = rm.first or pg.no, pg.no
			end
		end
	end
	return pages
end

-- Days since 1970-01-01 of a calendar date, and back (H. Hinnant's
-- civil calendar algorithms)
local function days_from_civil(y, m, d)
	y = m <= 2 and y - 1 or y
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local doy = math.floor((153 * (m > 2 and m - 3 or m + 9) + 2) / 5) + d - 1
	return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) +
			doy - 719468
end
local function civil(days)
	local z = days + 719468
	local era = math.floor(z / 146097)
	local doe = z - era * 146097
	local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) -
			math.floor(doe / 146096)) / 365)
	local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
	local mp = math.floor((5 * doy + 2) / 153)
	local d = doy - math.floor((153 * mp + 2) / 5) + 1
	local m = mp < 10 and mp + 3 or mp - 9
	return yoe + era * 400 + (m <= 2 and 1 or 0), m, d
end

-- **The export's date and time** ("2026-12-06 21:14", and the PDF's
-- "D:20261206211400+02'00'"): the server's clock (fp:entered, the sandbox
-- has no year) moved on by ours, in the user's zone: its offset from
-- buildat.get_local_time()'s day of the year and time, to 15 minutes;
-- UTC when the server sent none
local function stamp()
	local st = E.doc.server_time
	local now = st and st[1] and st[1] + (buildat.get_time_us() - st[2]) / 1e6
	if not now then
		return "", nil
	end
	now = math.floor(now)
	local days = math.floor(now / 86400)
	local y = civil(days)
	local utc_doy = days - days_from_civil(y, 1, 1) + 1
	local ld, lh, lm = buildat.get_local_time()
	local off = 0
	if ld then
		local u = now % 86400
		off = (ld - utc_doy) * 1440 + lh * 60 + lm - math.floor(u / 60)
		-- (across the new year)
		if off > 2 * 1440 then
			off = off - (days_from_civil(y, 1, 1) - days_from_civil(y - 1, 1, 1)) * 1440
		elseif off < -2 * 1440 then
			off = off + (days_from_civil(y + 1, 1, 1) - days_from_civil(y, 1, 1)) * 1440
		end
		off = math.floor(off / 15 + 0.5) * 15
	end
	local t = now + off * 60
	local yy, mm, dd = civil(math.floor(t / 86400))
	local s = t % 86400
	local h, mi, se = math.floor(s / 3600), math.floor(s / 60) % 60, s % 60
	local a = math.abs(off)
	return string.format("%04d-%02d-%02d %02d:%02d%s", yy, mm, dd, h, mi,
			ld and "" or " UTC"), string.format("D:%04d%02d%02d%02d%02d%02d%s%02d'%02d'",
			yy, mm, dd, h, mi, se, off < 0 and "-" or "+", math.floor(a / 60), a % 60)
end

-- **The export**: from the plan view (a frame of it first, for its lines:
-- overlay.lua's M.plan_lines), a step a frame: the pages planned, then
-- each drawn, then the file saved; the view back as it was. On a page
-- size, "A4" (nil), "A3", "A2", and a fit, "Normal" (nil) or "Sparse"
-- ([FP_PDF_PAGE_SETUP])
function E.export_pdf(size, fit)
	local d = E.doc
	if job then
		return d.notice("A PDF is being made", "error")
	end
	setup(size, fit)
	local lay = d.ents[S.layout]
	local base = (d.plan_name ~= "" and d.plan_name or "plan") .. "-" ..
			(lay and lay.strs.name ~= "" and lay.strs.name or "floor")
	local when, created = stamp()
	job = {frames = 0, colors = {}, elec = {}, elec_mode = S.electrical and true,
		subtitle = (d.plan_name ~= "" and d.plan_name or "plan") .. ", " ..
				(lay and lay.strs.name ~= "" and lay.strs.name or "floor") ..
				(when ~= "" and ", " .. when or ""),
		name = base .. "-" .. (S.electrical and "electrical" or "plan") .. ".pdf",
		streams = {}, created = created, plan = d.plan_name, layout = S.layout}
	if S.view ~= "2d" then
		job.was = {view = S.view, vp = S.vp, pos = S.pos, yaw = S.yaw,
			pitch = S.pitch, no_plan_return = S.no_plan_return}
		-- (out of a viewport and back without leaving it: agent.lua's)
		S.vp = nil
		E.set_view("2d")
	end
	if not d.pdf_listening then
		d.pdf_listening = true
		d.listeners[#d.listeners + 1] = function()
			if job then
				job.edited = true
			end
		end
	end
	log:info("fp pdf: started, " .. (job.elec_mode and "electrical" or "plan") .. ", " ..
			(SIZES[size] and size or "A4") .. " " .. (FITS[fit] and fit or "Normal"))
end

-- (the view back only in the plan it was in)
local function finish(text, kind, gone)
	local w = job.was
	job = nil
	if w and not gone then
		E.set_view(w.view)
		S.vp, S.no_plan_return = w.vp, w.no_plan_return
		S.pos, S.yaw, S.pitch = w.pos, w.yaw, w.pitch
		S.dirty = true
	end
	log:info("fp pdf: " .. text)
	E.doc.notice(text, kind)
end

-- A step: the pages planned, a page drawn, or the file saved; then the
-- notice's text (and true when it is no error). A page with the plan
-- view's pixel at the paper's 0.25 mm (the dashes' length) and its dash
-- window off (E.picturing)
local function step()
	if not job.pages then
		if not plan_pages() then
			return "Nothing on this floor to export"
		end
		return
	end
	local pg = job.pages[#job.streams + 1]
	if pg then
		local was = {E.picturing, E.capture_size, S.span, S.plan_look}
		E.picturing, E.capture_size = true, {1000, 1000}
		S.span = 1000 * PX_MM * (pg.n or 50)
		local ok2, s = pcall(draw_page, pg)
		E.picturing, E.capture_size, S.span, S.plan_look = was[1], was[2], was[3], was[4]
		if not ok2 then
			error(s, 0)
		end
		job.streams[#job.streams + 1] = {w = pg.w, h = pg.h, content = s}
		log:info(string.format("fp pdf: page %d / %d %s %s%s", pg.no, #job.pages,
				pg.kind, pg.title or "", pg.n and string.format(" 1:%d %s centre %d %d " ..
				"draw %.2f %.2f %.2f %.2f grid %d %d", pg.n, pg.land and "landscape" or
				"portrait", pg.cx, pg.cz, pg.d[1], pg.d[2], pg.d[3], pg.d[4], pg.cols,
				pg.rows) or ""))
		return
	end
	local path, why = buildat.save_file(job.name, P.document(job.streams, false, job.created))
	local n = #job.pages
	if not path then
		return "Not exported: " .. tostring(why)
	end
	return path == "" and "Exported " .. job.name .. " (" .. n ..
			" pages): see your downloads" or "Exported to " .. path .. " (" .. n ..
			" pages)", true
end

magic.SubscribeToEvent("Update", function()
	if not job then
		return
	end
	-- (a step a frame until it is done, [CLIENT_IDLE_FRAMES])
	buildat.redraw()
	job.frames = job.frames + 1
	-- **Cancelled** when the plan is left or another opened, the floor
	-- changes, or the plan's content changes (an edit, this user's or
	-- another's: the doc's listeners; not a preview or a picture)
	local d = E.doc
	local gone = not d.in_plan or d.plan_name ~= job.plan
	if gone or S.layout ~= job.layout or job.edited then
		return finish("Export cancelled", "error", gone)
	end
	-- (the plan view drawn first, for its lines)
	if job.frames < 3 then
		return
	end
	local ok2, text, done = pcall(step)
	if not ok2 then
		log:warning("fp pdf: " .. tostring(text))
		finish("Not exported: " .. tostring(text):gsub("^.-:%d+: ", ""), "error")
	elseif text then
		finish(text, not done and "error" or nil)
	end
end)
end
-- vim: set noet ts=4 sw=4:
