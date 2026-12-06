-- Buildat: apps/floorplanner/main/client_lua/pdf.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_PDF_EXPORT] **A PDF 1.4 writer, the least of one**: pages of vector
-- content in paper millimetres, the base-14 Helvetica and Helvetica-Bold
-- in WinAnsiEncoding (no font embedded), each page's stream zlib
-- compressed (FlateDecode). export_pdf.lua draws with it.
local P = {}

-- Helvetica's and Helvetica-Bold's widths (AFM, 1/1000 em), ASCII 32..126
-- simplified: anything past ASCII 556, an average letter's
local W_REG = {278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278,
	333, 278, 278, 556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278,
	584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500,
	667, 556, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667,
	611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556, 556, 278, 556, 556,
	222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722,
	500, 500, 500, 334, 260, 334, 584}
local W_BOLD = {278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278,
	333, 278, 278, 556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 333, 333,
	584, 584, 584, 611, 975, 722, 722, 722, 722, 667, 611, 778, 722, 278, 556,
	722, 611, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667,
	611, 333, 278, 333, 584, 556, 333, 556, 611, 556, 611, 556, 333, 611, 611,
	278, 278, 556, 278, 889, 611, 611, 611, 611, 389, 556, 333, 611, 556, 778,
	556, 556, 500, 389, 280, 389, 584}
P.CAP, P.DESC = 0.718, 0.207

-- Unicode past Latin-1 that WinAnsi has, at 0x80..0x9f
local CP1252 = {[0x20AC] = 0x80, [0x201A] = 0x82, [0x0192] = 0x83, [0x201E] = 0x84,
	[0x2026] = 0x85, [0x2020] = 0x86, [0x2021] = 0x87, [0x02C6] = 0x88,
	[0x2030] = 0x89, [0x0160] = 0x8A, [0x2039] = 0x8B, [0x0152] = 0x8C,
	[0x017D] = 0x8E, [0x2018] = 0x91, [0x2019] = 0x92, [0x201C] = 0x93,
	[0x201D] = 0x94, [0x2022] = 0x95, [0x2013] = 0x96, [0x2014] = 0x97,
	[0x02DC] = 0x98, [0x2122] = 0x99, [0x0161] = 0x9A, [0x203A] = 0x9B,
	[0x0153] = 0x9C, [0x017E] = 0x9E, [0x0178] = 0x9F}

-- UTF-8 as WinAnsi bytes; what it has not (and a broken sequence) "?"
function P.winansi(s)
	local out = {}
	for ch in s:gmatch("[%z\1-\127\192-\255][\128-\191]*") do
		local b, c = ch:byte(1), nil
		if b < 128 then
			c = b
		else
			local n = b >= 240 and 3 or b >= 224 and 2 or b >= 192 and 1 or 0
			if #ch == n + 1 then
				c = b % (2 ^ (6 - n))
				for i = 2, #ch do
					c = c * 64 + ch:byte(i) % 64
				end
			end
		end
		out[#out + 1] = string.char(c and (c < 32 and 32 or c < 128 and c or
				c >= 0xA0 and c <= 0xFF and c or CP1252[c]) or 63)
	end
	return table.concat(out)
end

-- A WinAnsi string's width in ems
function P.width(s, bold)
	local w, t = 0, bold and W_BOLD or W_REG
	for i = 1, #s do
		w = w + (t[s:byte(i) - 31] or 556)
	end
	return w / 1000
end

-- A number for the content: two decimals, no trailing zeros
function P.n(v)
	local s = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "")
	return s == "-0" and "0" or s
end

-- A colour {r, g, b} (0..1) as a fill's (rg) or a stroke's (RG)
function P.rgb(c, stroke)
	return P.n(c[1]) .. " " .. P.n(c[2]) .. " " .. P.n(c[3]) ..
			(stroke and " RG" or " rg")
end

-- A text op: s (WinAnsi already) at x, y (its baseline's left end), size
-- the em, turned deg about that point, squeezed to tz percent
function P.text(x, y, size, s, deg, tz, bold)
	local a = math.rad(deg or 0)
	local c, sn = math.cos(a), math.sin(a)
	return "BT /" .. (bold and "F2 " or "F1 ") .. P.n(size) .. " Tf " ..
			P.n(c) .. " " .. P.n(sn) .. " " .. P.n(-sn) .. " " .. P.n(c) .. " " ..
			P.n(x) .. " " .. P.n(y) .. " Tm " .. (tz and tz < 99.5 and P.n(tz) .. " Tz " or "") ..
			"(" .. s:gsub("[\\()]", "\\%0") .. ") Tj ET\n"
end

-- **The file**: pages {w, h (mm), content (in mm: each stream starts
-- scaled to them)}; raw: streams not compressed; created: the Info's
-- CreationDate, "D:YYYYMMDDHHmmSS+HH'mm'", or nil
function P.document(pages, raw, created)
	local parts, offs, len = {}, {}, 0
	local function put(s)
		parts[#parts + 1] = s
		len = len + #s
	end
	local function obj(n, body)
		offs[n] = len
		put(n .. " 0 obj\n" .. body .. "\nendobj\n")
	end
	put("%PDF-1.4\n%\226\227\207\211\n")
	local kids = {}
	for i = 1, #pages do
		kids[i] = (3 + 2 * i) .. " 0 R"
	end
	obj(1, "<< /Type /Catalog /Pages 2 0 R >>")
	obj(2, "<< /Type /Pages /Kids [" .. table.concat(kids, " ") .. "] /Count " ..
			#pages .. " >>")
	obj(3, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica " ..
			"/Encoding /WinAnsiEncoding >>")
	obj(4, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold " ..
			"/Encoding /WinAnsiEncoding >>")
	local k = 72 / 25.4
	for i, pg in ipairs(pages) do
		local s = P.n(k) .. " 0 0 " .. P.n(k) .. " 0 0 cm\n" .. pg.content
		local filter = ""
		if not raw then
			s, filter = buildat.compress(s, "zlib"), " /Filter /FlateDecode"
		end
		obj(3 + 2 * i, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 " ..
				P.n(pg.w * k) .. " " .. P.n(pg.h * k) .. "] /Resources << /Font << " ..
				"/F1 3 0 R /F2 4 0 R >> >> /Contents " .. (4 + 2 * i) .. " 0 R >>")
		obj(4 + 2 * i, "<< /Length " .. #s .. filter .. " >>\nstream\n" .. s ..
				"\nendstream")
	end
	local n = 4 + 2 * #pages
	local info = ""
	if created then
		n = n + 1
		obj(n, "<< /Producer (Buildat floor planner) /CreationDate (" .. created ..
				") >>")
		info = " /Info " .. n .. " 0 R"
	end
	local xref = len
	put("xref\n0 " .. (n + 1) .. "\n0000000000 65535 f \n")
	for i = 1, n do
		put(string.format("%010d 00000 n \n", offs[i]))
	end
	put("trailer\n<< /Size " .. (n + 1) .. " /Root 1 0 R" .. info ..
			" >>\nstartxref\n" .. xref .. "\n%%EOF\n")
	return table.concat(parts)
end

return P
-- vim: set noet ts=4 sw=4:
