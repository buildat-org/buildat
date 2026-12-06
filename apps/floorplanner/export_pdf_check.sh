#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-06)
# covers: apps/floorplanner/main/client_lua/export_pdf.lua apps/floorplanner/main/client_lua/pdf.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pause.lua
# [FP_PDF_EXPORT] The floor exported as a multi-page PDF, on
# electrical_check.sh's case with its three rooms (KJ labelled J1, the
# board B): from the pause menu in the plan view, and from the
# Electrical window's To buy page. Each file in <user>/exports named
# after the plan, the floor and the mode; it parses (pdfinfo, no errors)
# and has page 1 and a page a room (Electrical: the box and run tables'
# page between); each room page "Page N / M", its scale and the scale
# bar's metres, its rooms' scales the largest that fit. Electrical: on
# the living room's page the marker of the run to KJ, "p.N C3 2-J1", its
# page the kitchen's and its cell where KJ is on that page's grid (worked
# out here from the page's logged frame); KJ's box table row and the
# board-KJ run's run table row; on every page the export's local date
# and time, the Info's CreationDate; the screen's layer (labels, lines) as
# before the export. From the streams (inflated here): every room page's
# floors and wall faces filled, Electrical's runs stroked, every text its
# own Tz (and the strip's "Scale" Helvetica's width), the living room's
# floor 120 x 80 mm at 1:50 through the page's cm, KJ's label on its own
# page alone. The plan's export started from 3D and 3D after it.
# [FP_PDF_ROOM_LABELS] (the case's board also on circuit 1 to SJ and,
# by one point in the living room's corner, to nine boxes in the kitchen
# and the study: bundled exits) No area on a room page's drawing; each room's
# name in its room, off the page's stroked lines and markers, the
# kitchen's off KJ at its centroid; the two runs from the board to SJ
# one marker; the markers' texts off the lines and each other, one
# stacked with a line to its arrowhead; the placing under 100 ms a page.
# KEEP_TMP=1 keeps the files and the pages as PNGs.
#   apps/floorplanner/export_pdf_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
command -v pdftotext >/dev/null && command -v pdfinfo >/dev/null || skip "no poppler-utils"
check_tmp fp_export_pdf; t=$CHECK_TMP
trap check_cleanup EXIT
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
click Button "Start editing"
sync 5000
C
	for w in "0 0 9000 0" "0 0 0 7000" "6000 0 6000 7000" "9000 0 9000 4000" \
			"0 7000 6000 7000" "0 4000 9000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	for r in "0 0 6000 4000" "6000 0 9000 4000" "0 4000 6000 7000"; do
		echo "event fp_room $r"; echo "sync 5000"
	done
	cat <<C
event fp_elec case
wait_log 10000 fp elec: case
sync 5000
event fp_elec boxlabel KJ=J1
wait_log 5000 fp elec: boxlabel KJ=J1 done
event fp_elec boxlabel Main board=B
wait_log 5000 fp elec: boxlabel Main board=B done
C
	# (all but SJ's by one point in the living room's corner by the kitchen
	# and the study: nine markers there, stacked)
	p="|5850 3850"
	for b in SJ "Kitchen 1$p" "Kitchen 2$p" "SW K$p" "SW S$p" "Desk 1$p" "Desk 2$p" \
			"Outlet S$p" "Data 1$p" "Data 2$p"; do
		echo "event fp_elec addrun 1 Main board|$b"
		echo "wait_log 5000 fp elec: addrun 1 Main board|$b done"
	done
	cat <<C
sync 5000
event fp_elec cam3d 4500 9000 -6000 0 45
frames 5
event fp_view v3d_before
keypress Escape
wait_log 5000 Pause menu shown
frames 2
click Button "Export PDF"
wait_log 20000 fp pdf: Exported
frames 3
event fp_view v3d_after
event fp_elec view 4500 3500 9000 select
sync 5000
frames 5
click Button "Circuits*"
frames 5
click Button "To buy"
frames 5
screenshot $t/elec.png
event fp_elec texts pre
click Button "Export PDF"
wait_log 20000 fp pdf: Exported
frames 3
event fp_elec texts post
screenshot $t/elec_after.png
event fp_elec boxset KJ exist 1
wait_log 5000 fp elec: boxset KJ exist 1 done
event fp_elec viewset el_exist 2
wait_log 5000 fp elec: viewset el_exist 2
sync 5000
frames 3
click Button "Export PDF"
wait_log 20000 fp pdf: Exported
frames 3
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pdf timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t" <<'PY' || fail "the PDFs ($t/f.log)"
import sys, re, os, subprocess, datetime, zlib
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
# The plan's export started from 3D: the plan view for it, then 3D as it was
views = dict(re.findall(r"fp_view \((\w+)\): ([^\n]*)", log))
assert views["v3d_before"].startswith("3d:") and views["v3d_before"] == views["v3d_after"], views
paths = re.findall(r"fp pdf: Exported to (\S+) \((\d+) pages\)", log)
assert len(paths) == 3, (paths, re.findall(r"fp pdf: [^\n]*", log)[-5:])
runs = log.split("fp pdf: started, ")[1:]
assert [r.split("\n")[0] for r in runs] == ["plan", "electrical", "electrical"], runs
# The screen's layer as before the export (its labels, its lines)
texts = {k: re.findall(r"fp elec texts %s: ([^\n]*)" % k, log) for k in ("pre", "post")}
assert len(texts["pre"]) > 10 and texts["pre"] == texts["post"], texts
# Each page's content stream (the only streams), and its filled polygons
# (paper mm, x0 y0 x1 y1 extents and colour) and the cm factor
def streams(path):
	data = open(path, "rb").read()
	return [zlib.decompress(m).decode("latin-1") for m in
			re.findall(rb"stream\n(.*?)\nendstream", data, re.S)]
def polys(st):
	out, col = [], None
	for m in re.finditer(r"([\d. ]+) rg\n|((?:-?[\d.]+ -?[\d.]+ [ml] ?)+)h f", st):
		if m[1]:
			col = m[1]
		else:
			v = [float(x) for x in re.findall(r"-?[\d.]+", m[2])]
			xs, ys = v[0::2], v[1::2]
			out.append((min(xs), min(ys), max(xs), max(ys), col))
	return out
def width_pt(path, n, word):
	html = subprocess.run(["pdftotext", "-bbox", "-f", str(n), "-l", str(n), path, "-"],
			capture_output=True, text=True, check=True).stdout
	m = re.search(r'xMin="([\d.]+)" yMin="[\d.]+" xMax="([\d.]+)" yMax="[\d.]+">' +
			re.escape(word) + "<", html)
	return float(m[2]) - float(m[1])
# A page's stroked segments (paper mm): its paths' m/l and re, not fills
# nor clips (a dash's gap under 3 mm: a name's box, placed with 1 mm
# round, crosses no dashed line between its dashes); and a segment's
# crossing of a box (Liang-Barsky)
def segs(st):
	out, path, cur, nums = [], [], None, []
	for tok in re.sub(r"BT .*? ET", " ", st).split():
		if re.match(r"-?[\d.]+$", tok):
			nums.append(float(tok))
			continue
		if tok == "m":
			cur = nums[-2:]
		elif tok == "l":
			path.append((cur[0], cur[1], nums[-2], nums[-1]))
			cur = nums[-2:]
		elif tok == "re":
			x, y, w, h = nums[-4:]
			path += [(x, y, x + w, y), (x + w, y, x + w, y + h), (x + w, y + h, x, y + h),
					(x, y + h, x, y)]
		elif tok == "S":
			out += path
		if tok in ("S", "f", "n"):
			path = []
		nums = []
	return out
def hits(s, b):
	t0, t1, dx, dy = 0.0, 1.0, s[2] - s[0], s[3] - s[1]
	for p, q in ((-dx, s[0] - b[0]), (dx, b[2] - s[0]), (-dy, s[1] - b[1]), (dy, b[3] - s[1])):
		if p == 0:
			if q < 0:
				return False
		elif p < 0:
			t0 = max(t0, q / p)
		else:
			t1 = min(t1, q / p)
		if t0 > t1:
			return False
	return True
def overlap(a, b):
	return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]
def text(path, n):
	return subprocess.run(["pdftotext", "-layout", "-f", str(n), "-l", str(n), path, "-"],
			capture_output=True, text=True, check=True).stdout
hidden = paths.pop()
for (path, n), run, name, want in zip(paths, runs, ("pdf-Ground_floor-plan.pdf",
		"pdf-Ground_floor-electrical.pdf"), (4, 5)):
	assert os.path.basename(path) == name and path.startswith(t + "/u/exports/"), path
	info = subprocess.run(["pdfinfo", path], capture_output=True, text=True)
	assert info.returncode == 0 and info.stderr == "", info.stderr
	pages = int(re.search(r"Pages:\s+(\d+)", info.stdout).group(1))
	print("%s: %d pages" % (name, pages))
	assert pages == int(n) == want, (pages, n, want)
	# The export's date and time on every page's strip, local, now; the
	# Info's CreationDate the same
	for no in range(1, pages + 1):
		when = re.search(r"pdf, Ground floor, (\d{4}-\d\d-\d\d \d\d:\d\d)\b", text(path, no))
		assert when, (no, text(path, no))
		age = abs((datetime.datetime.now() - datetime.datetime.strptime(when[1],
				"%Y-%m-%d %H:%M")).total_seconds())
		assert age < 300, (when[1], age)
	assert re.search(r"CreationDate:\s+\S", info.stdout), info.stdout
	# Each room's page: its number, its scale, the scale bar's metres
	rooms = {}
	for m in re.finditer(r"fp pdf: page (\d+) / (\d+) room (.+?) 1:(\d+) (\w+) centre "
			r"(-?\d+) (-?\d+) draw ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) grid (\d+) (\d+)", run):
		no, of, room, sc, orient = int(m[1]), int(m[2]), m[3], int(m[4]), m[5]
		rooms[room] = dict(name=room, no=no, sc=sc, cx=int(m[6]), cz=int(m[7]),
				d=[float(m[k]) for k in range(8, 12)], cols=int(m[12]), rows=int(m[13]))
		tx = text(path, no)
		assert ("Page %d / %d" % (no, pages)) in tx, (no, tx)
		assert ("Scale 1:%d" % sc) in tx, (no, sc, tx)
		bar = {20: "1 m", 25: "1 m", 50: "2 m", 100: "5 m"}[sc]
		assert re.search(bar.replace(" ", " ?"), tx), (no, bar, tx)
		print("  page %d: %s 1:%d %s" % (no, room, sc, orient))
	assert len(rooms) == 3, rooms
	# Every text with its own Tz (a squeeze not carried to the next); the
	# strip's "Scale" after the drawing's squeezed labels as wide as
	# Helvetica has it (S c a l e: 2.501 em at 3 mm)
	sts = streams(path)
	assert len(sts) == pages, len(sts)
	for no, st in enumerate(sts, 1):
		for bt in re.findall(r"BT (.*?) ET", st):
			assert " Tz " in bt, (no, bt)
	for r in rooms.values():
		w, want = width_pt(path, r["no"], "Scale"), 2.501 * 3 * 72 / 25.4
		assert abs(w - want) / want < 0.02, (r["no"], w, want)
	# The scale: the living room's floor (6 x 4 m) 120 x 80 mm on the paper
	# at 1:50, in points through the page's cm, within 0.05 %
	living = [r for r in rooms.values() if r["cz"] == 2000 and r["cx"] == 3000][0]
	st = sts[living["no"] - 1]
	k = float(re.match(r"([\d.]+) 0 0 ([\d.]+) 0 0 cm", st)[1])
	floor = [p for p in polys(st) if abs((p[2] - p[0]) - 120) < 1 and abs((p[3] - p[1]) - 80) < 1]
	assert floor, polys(st)[:10]
	for want, got in ((120, floor[0][2] - floor[0][0]), (80, floor[0][3] - floor[0][1])):
		assert abs(got * k - want * 72 / 25.4) / (want * 72 / 25.4) < 0.0005, (got, k, want)
	# Each room's page: the floors and the walls' cut faces filled (the
	# walls' dark grey, under the layer as dimmed); in Electrical its runs
	# stroked in their circuits' colours
	elec = name.endswith("electrical.pdf")
	wall = [c + (1 - c) * (0.75 if elec else 0) for c in (0.16, 0.16, 0.18)]
	def near(col):
		return col and all(abs(float(a) - b) < 0.011 for a, b in zip(col.split(), wall))
	for r in rooms.values():
		ps = polys(sts[r["no"] - 1])
		assert len(ps) >= 6 and any(near(p[4]) for p in ps), (r["no"], wall, set(p[4] for p in ps))
	if elec:
		assert "0.85 0.2 0.1 RG" in sts[living["no"] - 1], "circuit 1's runs"
	# [FP_PDF_ROOM_LABELS] The room pages' drawings with no areas (page 1's
	# list has them); each room's name that found a spot (the page's room's
	# always: it is first) in its room (the case's rooms, by their pages'
	# centres) and off every line stroked on the page and every marker's
	# text; each marker's text off the lines and the other markers' texts
	# (Electrical: some, one of them moved); the placing quick
	labels = [(int(m[1]), m[2], [float(m[k]) for k in range(3, 7)], m[7]) for m in
			re.finditer(r"fp pdf: room label page (\d+): (.+?) (-?[\d.]+) (-?[\d.]+) "
			r"(-?[\d.]+) (-?[\d.]+)( centroid)?\n", run)]
	marks = [(int(m[1]), [float(m[k]) for k in range(2, 6)], m[6]) for m in
			re.finditer(r"fp pdf: marker box page (\d+): (-?[\d.]+) (-?[\d.]+) "
			r"(-?[\d.]+) (-?[\d.]+) ([^\n]*)", run)]
	rects = [(0, 0, 6000, 4000), (6000, 0, 9000, 4000), (0, 4000, 6000, 7000)]
	rect_of = {r["name"]: [q for q in rects if ((q[0] + q[2]) / 2, (q[1] + q[3]) / 2) ==
			(r["cx"], r["cz"])][0] for r in rooms.values()}
	def paper(pg, x, z):
		return ((pg["d"][0] + pg["d"][2]) / 2 + (x - pg["cx"]) / pg["sc"],
				(pg["d"][1] + pg["d"][3]) / 2 + (z - pg["cz"]) / pg["sc"])
	for r in rooms.values():
		st = sts[r["no"] - 1]
		assert "m2) Tj" not in st, r["no"]
		ss = segs(st)
		mine = [l for l in labels if l[0] == r["no"]]
		assert len(mine) == 3 and mine[0][1] == r["name"] and not mine[0][3], mine
		for no, nm, b, cen in mine:
			if not cen:
				q = rect_of[nm]
				(ax, ay), (bx, by) = paper(r, q[0], q[1]), paper(r, q[2], q[3])
				assert ax <= b[0] and ay <= b[1] and b[2] <= bx and b[3] <= by, (no, nm, b, ax, ay, bx, by)
				bad = [s for s in ss if hits(s, b)]
				assert not bad, (no, nm, b, bad[:3])
				bad = [m for m in marks if m[0] == no and overlap(b, m[1])]
				assert not bad, (no, nm, b, bad)
		# (a leader line ends on its text's edge: the box 0.1 mm in; a marker
		# with no spot off the lines off the texts alone)
		over = re.findall(r"fp pdf: marker over lines page (\d+): ([^\n]*)", run)
		for m in marks:
			if m[0] == r["no"] and (str(m[0]), m[2]) not in over:
				b = [m[1][0] + 0.1, m[1][1] + 0.1, m[1][2] - 0.1, m[1][3] - 0.1]
				bad = [s for s in ss if hits(s, b)]
				assert not bad, (m, bad[:3])
	if elec:
		moved = re.findall(r"fp pdf: marker moved page \d+: (\d+) rows(, a line)?: ", run)
		assert marks and any(ln for _, ln in moved), (marks, moved)
		assert "fp pdf: marker unplaced" not in run
		print("  markers moved: %s; over lines: %s" % (moved, over))
	for i, a in enumerate(marks):
		for b in marks[i + 1:]:
			assert a[0] != b[0] or not overlap(a[1], b[1]), (a, b)
	ms = [float(v) for v in re.findall(r"fp pdf: placed page \d+ in ([\d.]+) ms", run)]
	assert len(ms) == len(rooms) and max(ms) < 100, ms
	print("  room labels %d off the lines, %d markers apart, placing %.1f ms at most" % (
			len([l for l in labels if not l[3]]), len(marks), max(ms)))
	idx = text(path, 1)
	for r in rooms:
		assert re.search(re.escape(r) + r"\s+[\d.]+ m2\s+%d" % rooms[r]["no"], idx), (r, idx)
	# The largest scales that fit: the 6 x 4 m rooms at 1:50, the kitchen
	# (3 x 4 m) at 1:25
	by_area = sorted(rooms.values(), key=lambda r: r["sc"])
	assert [r["sc"] for r in by_area] == [25, 50, 50], by_area
	if name.endswith("plan.pdf"):
		continue
	kitchen = by_area[0]
	living = [r for r in by_area[1:] if r["cz"] == 2000][0]
	# KJ's cell on the kitchen's page: its plan point (7500, 2000) on the
	# paper, in the grid's columns (A..) and rows (1.. down)
	k = kitchen
	x = (k["d"][0] + k["d"][2]) / 2 + (7500 - k["cx"]) / k["sc"]
	y = (k["d"][1] + k["d"][3]) / 2 + (2000 - k["cz"]) / k["sc"]
	col = int((x - k["d"][0]) / ((k["d"][2] - k["d"][0]) / k["cols"]))
	row = int((k["d"][3] - y) / ((k["d"][3] - k["d"][1]) / k["rows"]))
	marker = "p.%d %s%d 2-J1" % (k["no"], chr(65 + col), row + 1)
	tx = text(path, living["no"])
	# The kitchen's name off KJ's symbol at its centroid; the two runs from
	# the board to SJ (circuits 1 and 3) one marker on the living room's page
	kl = [l for l in labels if l[0] == k["no"] and l[1] == k["name"]][0]
	b = [kl[2][0] - 1, kl[2][1] - 1, kl[2][2] + 1, kl[2][3] + 1]
	assert not kl[3] and not (b[0] < x < b[2] and b[1] < y < b[3]), (kl, x, y)
	sj = re.findall(r"fp pdf: marker page %d: (p\.\d+ \w+ SJ)\n" % living["no"], run)
	assert len(sj) == 1, sj
	print("  living room page: marker %r %s" % (marker, marker in tx))
	assert marker in tx, (marker, tx)
	assert ("fp pdf: marker page %d: %s" % (living["no"], marker)) in run
	# KJ's label "2-J1" as a box's label on its own page alone: elsewhere
	# only in markers
	for r in rooms.values():
		n = sts[r["no"] - 1].count("(2-J1) Tj")
		assert n == (1 if r is kitchen else 0), (r["no"], n)
	# The tables' page: KJ's row, the board-KJ run's row
	tab = text(path, 2)
	box = re.search(r"\n\s*2-J1\s+KJ\s+ceiling\s+(\d+)\s+(\w+)", tab)
	assert box and int(box[1]) == k["no"] and box[2] == marker.split()[1], tab
	run_row = re.search(r"\n\s*1,2,3-B\s+2-J1\s+(.+?)\s+([\d.]+) m\n", tab)
	assert run_row, tab
	print("  box row %r, run row %r" % (box[0].strip(), run_row[0].strip()))
# KJ existing and the View panel's existing hidden: not drawn, not in the
# box table; the living room's marker naming it with no page
path, n = hidden
tab, tx = text(path, 2), text(path, living["no"])
assert not re.search(r"\n\s*2-J1\s+KJ", tab) and re.search(r"\n\s*1,2,3-B\s+2-J1", tab), tab
assert "p.4 D5 2-J1" not in tx and "fp pdf: marker page %d: 2-J1\n" % living["no"] in runs[2], tx
# (on the kitchen's page its runs' markers alone: no box label)
km = runs[2].count("fp pdf: marker page %d: 2-J1\n" % kitchen["no"])
assert streams(path)[kitchen["no"] - 1].count("(2-J1) Tj") == km, km
print("  KJ hidden: %s pages, no box row, marker '2-J1'" % n)
PY
echo "PASS: plan and Electrical PDFs: page counts, room pages' scales and numbers, fills and strokes, the paper scale, no squeeze carried over, the marker to KJ's page and cell, KJ's label on its page alone, the tables' rows, 3D kept, a hidden existing box, room names off the lines with no areas, one marker for twin exits, markers apart"
if [ -n "${KEEP_TMP:-}" ]; then
	for f in "$t"/u/exports/*.pdf; do pdftoppm -r 60 -png "$f" "${f%.pdf}"; done 2>/dev/null
	echo "PDFs and pages: $t/u/exports; shots: $t/elec.png $t/elec_after.png"
fi
