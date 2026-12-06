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
# before the export. KEEP_TMP=1 keeps the files and the pages
# as PNGs.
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
sync 5000
keypress Escape
wait_log 5000 Pause menu shown
frames 2
click Button "Export PDF"
wait_log 20000 fp pdf: Exported
frames 3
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
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pdf timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t" <<'PY' || fail "the PDFs ($t/f.log)"
import sys, re, os, subprocess, datetime
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
paths = re.findall(r"fp pdf: Exported to (\S+) \((\d+) pages\)", log)
assert len(paths) == 2, (paths, re.findall(r"fp pdf: [^\n]*", log)[-5:])
runs = log.split("fp pdf: started, ")[1:]
assert [r.split("\n")[0] for r in runs] == ["plan", "electrical"], runs
# The screen's layer as before the export (its labels, its lines)
texts = {k: re.findall(r"fp elec texts %s: ([^\n]*)" % k, log) for k in ("pre", "post")}
assert len(texts["pre"]) > 10 and texts["pre"] == texts["post"], texts
def text(path, n):
	return subprocess.run(["pdftotext", "-layout", "-f", str(n), "-l", str(n), path, "-"],
			capture_output=True, text=True, check=True).stdout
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
		rooms[room] = dict(no=no, sc=sc, cx=int(m[6]), cz=int(m[7]),
				d=[float(m[k]) for k in range(8, 12)], cols=int(m[12]), rows=int(m[13]))
		tx = text(path, no)
		assert ("Page %d / %d" % (no, pages)) in tx, (no, tx)
		assert ("Scale 1:%d" % sc) in tx, (no, sc, tx)
		bar = {20: "1 m", 25: "1 m", 50: "2 m", 100: "5 m"}[sc]
		assert re.search(bar.replace(" ", " ?"), tx), (no, bar, tx)
		print("  page %d: %s 1:%d %s" % (no, room, sc, orient))
	assert len(rooms) == 3, rooms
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
	print("  living room page: marker %r %s" % (marker, marker in tx))
	assert marker in tx, (marker, tx)
	assert ("fp pdf: marker page %d: %s" % (living["no"], marker)) in run
	# The tables' page: KJ's row, the board-KJ run's row
	tab = text(path, 2)
	box = re.search(r"\n\s*2-J1\s+KJ\s+ceiling\s+(\d+)\s+(\w+)", tab)
	assert box and int(box[1]) == k["no"] and box[2] == marker.split()[1], tab
	run_row = re.search(r"\n\s*1,2,3-B\s+2-J1\s+(.+?)\s+([\d.]+) m\n", tab)
	assert run_row, tab
	print("  box row %r, run row %r" % (box[0].strip(), run_row[0].strip()))
PY
echo "PASS: plan and Electrical PDFs: page counts, room pages' scales and numbers, the marker to KJ's page and cell, the tables' rows"
if [ -n "${KEEP_TMP:-}" ]; then
	for f in "$t"/u/exports/*.pdf; do pdftoppm -r 60 -png "$f" "${f%.pdf}"; done 2>/dev/null
	echo "PDFs and pages: $t/u/exports; shots: $t/elec.png $t/elec_after.png"
fi
