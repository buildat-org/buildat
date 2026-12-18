#!/bin/bash
# tier: full
# cost: ~1.5 min (2026-12-18)
# covers: apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/elec_runs3d.lua apps/floorplanner/main/client_data/fp_lines.xml apps/floorplanner/main/client_data/fp_lines_tech.xml apps/floorplanner/main/client_data/fp_lines_rp.xml
# [FP_EL_2D_PERF]: the Electrical view's zoom and drag frame times in a
# plan the size of the user's. The large plan
# (apps/floorplanner/test/large_plan.fpplan) imported, a board and on each
# of its walls a junction box, an outlet and a switch with their runs
# ("event fp_elec bigcase": ~90 boxes, ~100 runs, twins among them), every
# label kind on, the symbols and the text in plan mm, the technical look;
# an outlet picked ("fp_elec perfpick"), twelve wheel steps in (a room a
# screen) and a drag of it there, twelve out. The editor logs the frames that drew a zoom ("fp
# move: zoom frames p50 N p95 N ms") and the drag's ("fp move: ebox 2d
# drag frames ..."). Asserted: each p95 under 80 ms (2026-12-01, this
# desk: zoom 250 ms and the drag 190 before, the layer's labels and the
# plan's dashes made again on each zoom, and those dashes drawn a line at
# a time each drag frame).
# [FP_RUNS3D_PERF] Then the runs and framing in 3D: every wall framed and
# two lit lamps a room ("event fp_runs3d perfcase"), Show the runs and
# framing, the plan in view from above; sixty still frames measured
# ("event fp_runs3d perf": "fp runs3d perf runs3: frames ..., batches N,
# primitives N, lines made N, overlay N ms a frame"). Asserted: the
# tubes' build under 300 ms (this desk 2026-12-18: 640 before, a
# magic.Color's fields read a vertex at a time, 242 after;
# [FP_ROUND_SHAPES] 114 with the tubes made by buildat.set_shapes), their
# vertices under 300000 (259440: a guard against a regression in the
# sweep, not in the routing), the batches and the primitives at most this
# plan's (2026-12-18); the boxes' labels and the nodes' crosses not made again
# while nothing moves, and the overlay's Lua under 3 ms a frame (before:
# ~10, ~1100 debug lines sent a frame, the user's phone at 2-3 FPS).
# [FP_MULTI_BOARD] Then printed: a circuit edit's derive and view lines
# (perftime), with the one building and with a second (a grid of rooms,
# bigcase on it).
#   apps/floorplanner/electrical_perf_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
plan=large_plan.fpplan
check_tmp fp_el_perf; t=$CHECK_TMP
trap check_cleanup EXIT
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/$plan" "$t/u/exports/"
{
	cat <<C
wait_log 60000 Plans:
frames 10
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "$plan"
frames 5
click Button "Import"
wait_log 60000 Entered the plan
frames 10
$(fp_mode)
sync 5000
event fp_elec view 0 0 20000 select
frames 5
event fp_elec bigcase
wait_log 10000 fp elec: bigcase
sync 5000
C
	for s in "el_labels 255" "el_sym 40" "el_text 40"; do
		echo "event fp_elec viewset $s"; echo "sync 5000"
	done
	cat <<C
keypress L
wait_log 5000 The plan's look: 2
event fp_elec perfpick 4
frames 5
mouse_pos 800 450
frames 10
C
	for i in $(seq 12); do echo "mouse_wheel 1"; echo "frames 3"; done
	echo "event fp_elec zoomed"
	echo "frames 5"
	echo "mouse_down left"
	for i in $(seq 20); do echo "mouse_pos $((800 + i * 4)) 450"; echo "frames 2"; done
	echo "mouse_up left"
	echo "wait_log 5000 fp elec: box moved done"
	echo "frames 5"
	for i in $(seq 12); do echo "mouse_wheel -1"; echo "frames 3"; done
	echo "event fp_elec zoomed"
	echo "frames 3"
	cat <<C
event fp_runs3d perfcase
wait_log 10000 fp runs3d: perfcase
sync 5000
event fp_elec cam3d -11800 12000 -7000 0 45
frames 5
event fp_elec viewset el_show 3
sync 5000
frames 30
event fp_runs3d perf runs3 60
wait_log 30000 fp runs3d perf runs3:
screenshot $t/runs3.png
event fp_elec viewset el_show 0
sync 5000
event fp_elec view 0 0 20000 select
frames 5
C
	# [FP_MULTI_BOARD] A circuit edit's derive and lines, with one building
	# and with a second (a 4 x 4 grid of 4 m rooms, bigcase on its walls)
	echo "event fp_elec perf time one"
	echo "event fp_elec perf edit"; echo "sync 5000"; echo "frames 3"
	echo "event fp_elec perf time edit1"
	echo "event fp_elec perf annex"; echo "wait_log 5000 fp elec: perfannex"
	echo "sync 5000"
	for k in 0 1 2 3 4; do
		for j in 0 1 2 3; do
			echo "event fp_wall $((j * 4000)) $((k * 4000)) $((j * 4000 + 4000)) $((k * 4000)) snap"
			echo "event fp_wall $((k * 4000)) $((j * 4000)) $((k * 4000)) $((j * 4000 + 4000)) snap"
			echo "sync 5000"
		done
	done
	echo "event fp_elec bigcase"; echo "sync 5000"; echo "frames 3"
	echo "event fp_elec perf edit"; echo "sync 5000"; echo "frames 3"
	echo "event fp_elec perf time two"
	echo quit
} > "$t/cmds"
BUILDAT_FP_NAME=owner timeout 300 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
grep -a "fp elec: bigcase [0-9]\|fp move: \|fp elec perftime\|fp runs3d: built\|fp runs3d perf " "$t/f.log" | sed 's/.*fp elec: /fp elec: /; s/.*fp move: //'
check_slow # the 80 ms below the machine's (check_lib: a performance)
# (move_check's: under software GL 2.5x more)
draw=$CHECK_SLOW
soft_gl "$t/f.log" && draw=$(awk -v f="$CHECK_SLOW" 'BEGIN { printf "%g", f * 2.5 }')
python3 -I - "$t/f.log" "$draw" "$CHECK_SLOW" <<'PY' || fail "the frame times (CHECK_SLOW $CHECK_SLOW, drawn x$draw; $t/f.log)"
import sys, re
log, draw = open(sys.argv[1], errors="replace").read(), float(sys.argv[2])
m = re.search(r"fp elec: bigcase (\d+) walls done", log)
assert m and int(m.group(1)) >= 25, "the case"
zooms = [(float(a), int(n)) for a, n in re.findall(r"fp move: zoom frames p50 [\d.]+ p95 ([\d.]+) ms \((\d+) frames\)", log)]
drag = re.search(r"fp move: ebox 2d drag frames p50 [\d.]+ p95 ([\d.]+) ms \((\d+) frames\)", log)
assert len(zooms) == 2 and all(n >= 7 for _, n in zooms), zooms
assert drag and int(drag.group(2)) >= 15, "no drag measured"
got = [("zoom in", zooms[0][0]), ("zoom out", zooms[1][0]), ("drag", float(drag.group(1)))]
for what, p95 in got:
	print("%s: p95 %.1f ms (bound %.0f)" % (what, p95, 80 * draw))
assert all(p95 < 80 * draw for _, p95 in got), got
# [FP_RUNS3D_PERF] (the build is Lua: CHECK_SLOW's alone)
b = re.search(r"fp runs3d: built (\d+) tubes, \d+ mounting boxes, (\d+) vertices in ([\d.]+) ms", log)
p = re.search(r"fp runs3d perf runs3: frames p50 ([\d.]+) p95 ([\d.]+) ms, batches (\d+), "
		r"primitives (\d+), lines made (\d+), overlay ([\d.]+) ms a frame", log)
assert b and int(b.group(1)) >= 100 and p, "no runs in 3D measured"
slow = float(sys.argv[3])
print("runs in 3D: build %s ms (bound %.0f), %s vertices; frames p50 %s p95 %s ms, "
		"batches %s, primitives %s, lines made %s, overlay %s ms a frame (bound %.1f)" %
		(b.group(3), 300 * slow, b.group(2), *p.groups(), 3 * slow))
assert float(b.group(3)) < 300 * slow, "the tubes' build"
assert int(b.group(2)) < 300000, "the tubes' vertices"
assert int(p.group(3)) <= 1150 and int(p.group(4)) <= 150000, "the batches or primitives"
assert int(p.group(5)) == 0, "the labels or crosses made again with nothing moving"
assert float(p.group(6)) < 3 * slow, "the overlay's Lua a frame"
PY
echo "PASS: the Electrical view's zoom and drag frames under 80 ms in a plan of the user's size; the runs in 3D built and drawn within bounds"
