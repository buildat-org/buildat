#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_TOUCH_ELEC] Electrical mode on a phone: the native client as a
# touchscreen (BUILDAT_TOUCH=1, fingers) in portrait, 412x900, on
# electrical_exist_check.sh's case. A pane's scroll is kept over its
# rebuild: the run SW3-Lamp selected, its panel dragged down by a finger and
# its Existing N tapped: the props pane where it was (> 0), N unmarked
# (exist 'PE,S(A)'); the View panel (the palette's pane, "Electrical" in
# Electrical) dragged to its end and its Legend tapped: kept, the legend's
# bit set. Its Circuits tab ([FP_ELEC_TABS]): from Tools by the "..." menu's
# Electrical ([FP_ELEC_NO_LISTS]): the View tab where it was, dragged back
# to its top; in the UI half, dragged to its end, Runs in conduit tapped:
# kept. Back at its top, its Signals tab ([FP_ELEC_SIGNALS_TAB]): the tabs inside the pane. Shots (KEEP_TMP=1 keeps them): run.png, view.png, circuits.png,
# signals.png.
#   apps/floorplanner/electrical_touch_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_touch; t=$CHECK_TMP
trap check_cleanup EXIT
# A finger's drags up the pane, from its left edge (a field there would
# take the drag), held still before it is lifted: no fling, whose length
# goes by the time the frames took; $1 drags of 450 px (2: the pane's end)
drag() {
	for _ in $(seq "$1"); do
		echo "frames 10"; echo "finger_down 1 60 740"; echo "frames 2"
		for y in 665 590 515 440 365 290 290 290; do
			echo "finger_move 1 60 $y"; echo "frames 2"
		done
		echo "finger_up 1"
	done
	echo "frames 10"
}
# and down, inside the pane (480..740), back to its top
drag_down() {
	for _ in 1 2 3 4; do
		echo "frames 10"; echo "finger_down 1 60 480"; echo "frames 2"
		for y in 530 580 630 680 730 730 730; do
			echo "finger_move 1 60 $y"; echo "frames 2"
		done
		echo "finger_up 1"
	done
	echo "frames 10"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
tap Button "Start editing"
wait_log 20000 fp shell on
sync 5000
C
	for w in "0 0 6000 0" "0 0 0 4000" "6000 0 6000 4000" "0 4000 6000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec existcase
wait_log 10000 fp elec: existcase
sync 5000
event fp_elec view 3000 2000 5000 select
frames 5
event fp_elec pickrun SW3 Lamp
frames 10
C
	# (and 150 px more: N under the run's texts, wrapped in the pane since
	# [FP_TOUCH_PROPS_WIDE])
	drag 1
	echo "finger_down 1 60 740"; echo "frames 2"
	for y in 665 590 590 590; do echo "finger_move 1 60 $y"; echo "frames 2"; done
	echo "finger_up 1"; echo "frames 10"
	cat <<C
tap Button "N"
wait_log 5000 fp shell: the props pane kept scrolled
sync 5000
frames 10
screenshot $t/run.png
event fp_touch_targets run
event fp_elec exists run
event fp_elec settings before
tap Button "shell more"
frames 5
tap Button "menu Electrical"
frames 10
C
	drag 2
	cat <<C
tap Button "Legend"
wait_log 5000 fp shell: the palette pane kept scrolled
sync 5000
frames 10
screenshot $t/view.png
event fp_elec settings after
tap Button "shell more"
frames 5
tap Button "menu Tools"
frames 10
tap Button "shell more"
frames 5
tap Button "menu Electrical"
wait_log 5000 fp shell: the palette pane kept scrolled
frames 10
C
	drag_down
	cat <<C
tap Button "Circuits"
wait_log 5000 fp elec: tab circuits
frames 10
event fp_touch_targets circuits
C
	drag 2
	cat <<C
tap Button "Runs in conduit"
wait_log 5000 fp shell: the palette pane kept scrolled
sync 5000
frames 10
screenshot $t/circuits.png
C
	drag_down
	cat <<C
tap Button "Signals"
frames 10
event fp_touch_targets signals
screenshot $t/signals.png
quit
C
} > "$t/cmds"
BUILDAT_TOUCH=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=touch timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 412x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the panes' scroll ($t/f.log)"
import re, sys
log = open(sys.argv[1], errors="replace").read()
kept = re.findall(r"fp shell: the (\w+) pane kept scrolled at (\d+) \(was (\d+)\)", log)
print("kept:", kept)
# (the palette's three times: its View tab, it again back from Tools, its
# Circuits tab)
for p, n in (("props", 1), ("palette", 3)):
	k = [x for x in kept if x[0] == p]
	assert len(k) == n and all(int(x[1]) > 0 and x[1] == x[2] for x in k), (p, k)
# The tap took effect: N no longer marked on the run; the legend on
run = re.findall(r"fp elec exists run: (run SW3-Lamp: [^\n]*)", log)
assert run == ["run SW3-Lamp: exist 'PE,S(A)' conduit 0 | PE S(A) +N"], run
def labels(tag):
	return int(re.search(r"fp elec settings " + tag + r": .*el_labels=(\d+)", log)[1])
assert labels("after") == labels("before") ^ 128, (labels("before"), labels("after"))
# [FP_TOUCH_PROPS_WIDE] The run's Properties inside the pane (its Cable and
# Cross section dropdowns, checks and texts were up to 41 px past it at 100 %)
tg = re.search(r"fp shell: touch targets \(run\): ([^\n]*)", log)[1]
sb = re.search(r'ScrollBar "[^"]*" (-?\d+)', tg)
assert sb, ("no scroll bar (the pane's view) in the run's targets", tg)
sx = int(sb[1])
wide = re.findall(r'(?:DropDownList|LineEdit) "[^"]*" (-?\d+) -?\d+ (\d+)', tg)
assert wide and all(int(x) + int(w) <= sx for x, w in wide), (sx, tg)
# The Circuits tab's pane in the UI half (the pane rect), not over the world
pix = re.findall(r"fp shell: pixels: the world (\d+) (\d+) (\d+) (\d+), the UI (\d+) (\d+) (\d+) (\d+)", log)[-1]
ui_y = int(pix[5])
win = re.search(r"fp shell: the windows at palette (\d+) (\d+) (\d+) (\d+) \(circuits\)", log)
assert win and int(win[2]) >= ui_y, (win and win[0], ui_y)
# The Signals tab ([FP_ELEC_SIGNALS_TAB]): the tabs inside the 412 px pane
tg = re.search(r"fp shell: touch targets \(signals\): ([^\n]*)", log)[1]
tabs = re.findall(r'Button "(View|Circuits|To buy|Signals|Sizes|Warnings[^"]*)" (-?\d+) (-?\d+) (\d+) (\d+)', tg)
print("the Signals page's tabs:", tabs)
assert {"View", "Signals", "Sizes"} <= {b[0] for b in tabs}, tabs
assert all(int(b[1]) >= 0 and int(b[1]) + int(b[3]) <= 412 for b in tabs), tabs
print(f"kept: run {kept[0][1]}, view, circuits; N unmarked, the legend on; the Circuits tab's pane at {win[1]} {win[2]} {win[3]} {win[4]}")
PY
echo "PASS: a pane's scroll kept over its rebuild on a touch layout (a run's Existing N, the View panel's Legend, its Circuits tab's check), the taps taken, the tabs in the pane"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/run.png $t/view.png $t/circuits.png $t/signals.png"; fi
