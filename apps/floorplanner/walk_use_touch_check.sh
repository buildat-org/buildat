#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-06)
# covers: apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/shell.lua
# [FP_WALK_USE] Using a lamp by touch, walking (BUILDAT_TOUCH=1, the
# touch layout's world the window's left half). A room with its plafond
# lamp (lit), the walker under it, a finger's drag looking up at it in
# the world's middle. A tap elsewhere (on the ceiling), then a finger
# held still on the lamp switches it off: the long press is at the
# finger, not at the last tap. A tap on the lamp selects it (and does
# not switch it); the Use button, the pointer moved off the lamp,
# switches the selected lamp on. Each state read by the right click's
# hint at the lamp.
#   apps/floorplanner/walk_use_touch_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_walk_use; t=$CHECK_TMP
trap check_cleanup EXIT
# Walking starts level: a finger dragged up 850 px, right of the stick's
# corner, turns the view up about 80 degrees; twice, straight up (89)
look_up() {
	echo "finger_down 2 600 880"; echo "frames 2"
	for y in $(seq 870 -10 30); do echo "finger_move 2 600 $y"; echo "frames 1"; done
	echo "finger_up 2"; echo "frames 3"
}
state() { echo "mouse_pos 400 450"; echo "frames 3"; echo "event fp_view $1"; }
cat > "$t/cmds" <<C
wait_log 60000 Entered the plan
frames 3
click Button "Start editing"
sync 5000
event fp_room 0 0 6000 4000
sync 5000
event fp_elec cam3d 3000 1600 2000 0 0
frames 3
keypress F3
frames 3
$(look_up)
$(look_up)
$(state start)
tap 650 100
frames 5
finger_down 1 400 450
wait_log 5000 fp editor: long press
finger_up 1
sync 5000
frames 3
$(state pressed)
tap 400 450
frames 5
$(state selected)
mouse_pos 650 100
frames 3
tap Button "Use"
sync 5000
frames 3
screenshot $t/used.png
$(state used)
quit
C
BUILDAT_TOUCH=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=wu timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
hint() { grep -ao "fp_view ($1): walk: .*" "$t/f.log" | grep -ao "right click: turn .* o[nf]*$"; }
for s in "start off" "pressed on" "selected on" "used off"; do
	set -- $s
	case "$(hint "$1")" in
	*" $2") ;;
	*) fail "the lamp at $1: \"$(hint "$1")\", wanted its hint to say $2 ($t/f.log)";;
	esac
done
echo "PASS: walking by touch, a long press on a lamp after a tap elsewhere switches it, and the Use button switches the selected lamp"
