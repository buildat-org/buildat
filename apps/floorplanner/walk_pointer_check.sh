#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/pick.lua
# [FP_WALK_NO_GRAB] Walking stays at the pointer: nothing holds the mouse.
# A wall from (0, 4000) to (6000, 4000), the walker at (3000, 2000) facing
# it (the 3D camera there, then F3). A right click on the wall clears the
# selection and a left click selects the wall (Select's pick at the
# pointer); the mouse moved after it does not turn the view (no capture);
# a right drag turns it; the wall items tool puts a door in at the
# pointer; back in Select, a right click on the door opens it.
# [FP_WALK_USE] A right drag of 40 px there turns and does not use the
# door; a quick right click jittering 12 px (5 or more, as the editor's
# "right release" line says) closes it (turning, a click is under 15
# counts if under 0.3 s; skipped when a slow frame rate made it longer).
# [FP_HOVER_CONSISTENT] The wall items tool's guide: the wall green, the
# door put in (its click selects it) cyan.
# [FP_RECENT_FOV] The wheel is the Walk FOV: 2 notches up from 80 is 70,
# 20 down stops at 120.
#   apps/floorplanner/walk_pointer_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_walk_pointer; t=$CHECK_TMP
trap check_cleanup EXIT
drag() { # <dx>: the mouse from the window's middle, then back to it
	for i in 1 2 3 4; do echo "mouse_pos $((800 + i * $1 / 4)) 450"; echo "frames 2"; done
}
cat > "$t/cmds" <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_wall 0 4000 6000 4000
sync 5000
event fp_elec cam3d 3000 1600 2000 0 0
frames 3
keypress F3
frames 3
mouse_pos 800 450
frames 3
event fp_view start
mouse_click right
frames 3
event fp_sel_dump
mouse_click left
frames 3
event fp_sel_dump
$(drag 200)
event fp_view moved
mouse_pos 800 450
frames 3
mouse_down right
frames 2
$(drag 200)
mouse_up right
frames 3
event fp_view turned
mouse_pos 800 450
mouse_down right
frames 2
$(drag -200)
mouse_up right
frames 3
mouse_pos 800 450
keypress i
frames 3
event fp_elec hover wall
mouse_click left
sync 5000
frames 3
event fp_elec hover door
keypress Escape
frames 3
event fp_view door
screenshot $t/walk.png
mouse_click right
sync 5000
frames 3
event fp_view opened
mouse_down right
frames 2
$(drag 40)
mouse_up right
frames 3
mouse_pos 800 450
frames 3
event fp_view nudged
mouse_down right
mouse_pos 804 450
mouse_pos 800 450
mouse_pos 804 450
frames 1
mouse_up right
sync 5000
frames 3
mouse_pos 800 450
frames 3
event fp_view jittered
mouse_wheel 2
frames 3
mouse_wheel -20
frames 3
quit
C
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=wp timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
yaw() { grep -ao "fp_view ($1): walk: .*yaw [-0-9.]*" "$t/f.log" | sed 's/.*yaw //'; }
sel=$(grep -a "fp_sel: " "$t/f.log" | grep -av " __app   : " | sed 's/.*fp_sel: //')
[ "$sel" = "$(printf '\nwall 0,4000 to 6000,4000 white drywall')" ] ||
	fail "a right click did not clear the selection or a left click did not select the wall: $sel ($t/f.log)"
[ -n "$(yaw start)" ] && [ "$(yaw start)" = "$(yaw moved)" ] ||
	fail "the mouse turned the view after a left click: $(yaw start) to $(yaw moved) ($t/f.log)"
awk -v a="$(yaw start)" -v b="$(yaw turned)" 'BEGIN { d = b - a; exit !(d > 10 || d < -10) }' ||
	fail "a right drag did not turn the view: $(yaw start) to $(yaw turned) ($t/f.log)"
grep -aq "fp_view (door): .*right click: open " "$t/f.log" ||
	fail "no door to open at the pointer ($t/f.log)"
grep -aq "fp_view (opened): .*right click: close " "$t/f.log" ||
	fail "a right click did not open the door ($t/f.log)"
grep -aq "fp_view (nudged): .*right click: close " "$t/f.log" ||
	fail "a short right drag (40 px) on the door used it ($t/f.log)"
# (the jittered click's release, the last; a slow frame rate can make the
# press last over 0.3 s, and then it is rightly a drag: skipped)
rel=$(grep -ao "fp editor: right release: moved [0-9]* in [0-9]* ms" "$t/f.log" | tail -1)
echo "the jittered right click: ${rel#fp editor: right release: }"
set -- $rel
if [ "${8:-0}" -ge 300 ]; then
	echo "skipped: the jittered right click lasted ${8} ms, over 0.3 s"
else
	[ "${6:-0}" -ge 5 ] ||
		fail "the jittered right click moved ${6:-?}, under 5: not the 15 limit's case ($t/f.log)"
	grep -aq "fp_view (jittered): .*right click: open " "$t/f.log" ||
		fail "a quick right click jittering 8-12 px did not close the door ($t/f.log)"
fi
# [FP_HOVER_CONSISTENT] The wall items tool: the wall a door goes into in
# green; on the door put in, its click selects it: cyan (after the right
# button's use, its leaves)
grep -aq "fp elec hover wall: hl \[wall place, opening" "$t/f.log" ||
	fail "the wall items tool's wall not green: $(grep -ao "fp elec hover wall: .*" "$t/f.log") ($t/f.log)"
grep -aqE "fp elec hover door: hl \[(leaves other, )?instance hover\] .*; left select door [0-9]+$" "$t/f.log" ||
	fail "the wall items tool on a door: $(grep -ao "fp elec hover door: .*" "$t/f.log") ($t/f.log)"
fov=$(grep -ao "the wheel: walk fov [0-9.]*" "$t/f.log" | sed 's/.* //' | tr '\n' ' ')
[ "$fov" = "70 120 " ] || fail "the wheel's Walk FOV: $fov, not 70 120 ($t/f.log)"
echo "PASS: walking at the pointer: a left click picks and holds nothing, a right drag turns, a right click opens a door, the wheel sets the FOV; the wall items tool's hover green on a wall, cyan on a door"
