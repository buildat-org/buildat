#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-01)
# covers: apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/panel.lua
# [FP_TOUCH_PANE_TAPS] Fields and taps in a touch pane, on a phone in
# portrait (BUILDAT_TOUCH=1, fingers, 412x900), on
# electrical_exist_check.sh's case in 2D:
#   - O1 selected, its Properties dragged down by a finger from the left
#     edge, then a tap on J1 in the world (a finger and the mouse SDL makes
#     of it): J1 selected -- the pane's content scrolled out of sight above
#     it took the tap before;
#   - J1's Properties: a tap on its Name field focuses it; let go, a drag
#     begun on it scrolls the pane and focuses nothing (no keyboard).
# Shots (KEEP_TMP=1 keeps them): scrolled.png, tapped.png, swiped.png.
#   apps/floorplanner/touch_pane_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_touch_pane; t=$CHECK_TMP
# A finger from x y0 to y1 in steps, held still before it is lifted (no fling)
swipe() {
	echo "frames 10"; echo "finger_down 1 $1 $2"; echo "frames 2"
	local y
	for y in $(seq "$2" -75 "$3") "$3" "$3"; do
		echo "finger_move 1 $1 $y"; echo "frames 2"
	done
	echo "finger_up 1"; echo "frames 10"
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
	# J1 (1000 2000) in the world's middle
	cat <<C
event fp_elec existcase
wait_log 10000 fp elec: existcase
sync 5000
event fp_elec view 1000 2000 4000 select
frames 5
event fp_elec pick O1
frames 10
C
	swipe 20 740 290
	cat <<C
event fp_touch_targets scrolled
screenshot $t/scrolled.png
mouse_pos 206 202
finger_down 1 206 202
mouse_down left
frames 2
mouse_up left
finger_up 1
frames 10
event fp_elec sel world tap
event fp_elec pick J1
frames 10
event fp_touch_targets top
tap LineEdit "J1"
frames 5
event fp_touch_targets tapped
screenshot $t/tapped.png
tap 60 565
frames 5
event fp_touch_targets left
C
	swipe 290 560 440
	cat <<C
event fp_touch_targets swiped
screenshot $t/swiped.png
quit
C
} > "$t/cmds"
BUILDAT_TOUCH=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=touch timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 412x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the pane's taps ($t/f.log)"
import re, sys
log = open(sys.argv[1], errors="replace").read()
def targets(tag):
	return re.search(r"fp shell: touch targets \(" + tag + r"\): ([^\n]*)", log)[1]
def focus(tag):
	return re.search(r"fp shell: the focus \(" + tag + r"\): ([^\n]*)", log)[1]
def field(tag, text):
	m = re.search(r'LineEdit "' + text + r'" (-?\d+) (-?\d+) (\d+) (\d+)', targets(tag))
	return [int(v) for v in m.groups()]
bad = []
def check(ok, what):
	if not ok:
		bad.append(what)
		print("FAILED:", what)
# Scrolled: O1's Name field above the world's foot (405), out of sight
o1 = field("scrolled", "O1")
print("O1's Name after the drag:", o1)
check(o1[1] + o1[3] < 405, "Properties scrolled: O1's Name at %s" % o1)
# The tap in the world over it selected J1
sel = re.search(r"fp elec sel world tap: ([^\n]*)", log)[1]
print("after the world tap:", sel)
check(sel.startswith("J1 "), "the world tap under the scrolled pane: selected " + sel)
# (J1 picked:) a tap on its Name field focuses it
print("after the tap:", focus("tapped"))
check(focus("tapped") == 'LineEdit "J1"', "the tap on a field: the focus " + focus("tapped"))
# Let go (a tap beside it), the drag begun on its Name field: the pane scrolled, nothing
# focused
top, swiped = field("top", "J1"), field("swiped", "J1")
print("J1's Name at", top, "then", swiped, "; the focus", focus("swiped"))
assert top[0] <= 290 < top[0] + top[2] and top[1] <= 560 < top[1] + top[3], top
assert not focus("left").startswith("LineEdit"), focus("left")
check(swiped[1] <= top[1] - 100, "the drag from a field scrolled: %s to %s" % (top, swiped))
check(not focus("swiped").startswith("LineEdit"), "the drag from a field focused " +
		focus("swiped"))
sys.exit(1 if bad else 0)
PY
echo "PASS: a tap in the world under a scrolled Properties pane selects; a drag from a pane's field scrolls and focuses nothing; a tap focuses it"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/scrolled.png $t/tapped.png $t/swiped.png"; fi
