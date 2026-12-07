#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/editor.lua
# [FP_WALK_SIT] Sitting while walking. The walker at (3000, 1000) facing
# +z; the Object tool puts a 600 x 750 x 600 box on the floor ahead at the
# pointer. A middle drag of 3 m forward stops at the box; P sits: the eye
# 1200 mm above the floor, noclip on, and the same drag goes on into the
# box; P stands: the standing eye, noclip off, pushed out of the box; P
# sits again at 1200 mm, and Space raises the eye. [FP_HOVER_CONSISTENT]
# The Object tool's guide: the place green, the placed box (selected) cyan.
#   apps/floorplanner/walk_sit_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_walk_sit; t=$CHECK_TMP
trap check_cleanup EXIT
fwd() { # <px>: a middle drag up, 10 px (100 mm walked) a step
	echo "mouse_pos 800 450"; echo "mouse_down middle"; echo "frames 2"
	for i in $(seq 10 10 "$1"); do echo "mouse_pos 800 $((450 - i))"; echo "frames 1"; done
	echo "mouse_up middle"; echo "frames 3"
}
cat > "$t/cmds" <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_elec cam3d 3000 1600 1000 0 0
frames 3
keypress F3
frames 3
keypress o
mouse_pos 800 750
frames 3
event fp_elec hover objput
mouse_click left
sync 5000
frames 3
event fp_where
event fp_elec hover objsel
$(fwd 300)
event fp_view stopped
keypress p
frames 3
event fp_view sat
screenshot $t/sit.png
$(fwd 80)
event fp_view on_box
keypress p
frames 3
event fp_view stood
keypress p
frames 3
event fp_view sat_again
keydown Space
frames 5
keyup Space
frames 2
event fp_view raised
quit
C
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=ws timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
view() { grep -ao "fp_view ($1): walk: .*" "$t/f.log" | tail -1; }
y() { view "$1" | sed 's/.*camera at [-0-9.]*, \([-0-9.]*\),.*/\1/'; }
z() { view "$1" | sed 's/.*camera at [-0-9.]*, [-0-9.]*, \([-0-9.]*\) m.*/\1/'; }
bz=$(grep -ao "fp_where: [0-9]* [-0-9]* [-0-9]*" "$t/f.log" | tail -1 | awk '{ print $4 / 1000 }')
[ -n "$bz" ] || fail "no box placed ($t/f.log)"
# The box from bz - 0.3 to bz + 0.3 m, the body's radius 0.25 m
awk -v z="$(z stopped)" -v b="$bz" 'BEGIN { exit !(z != "" && z < b - 0.5) }' ||
	fail "walking did not stop at the box at z $bz: $(view stopped) ($t/f.log)"
[ "$(y sat)" = "1.20" ] && view sat | grep -q ", sitting, noclip$" ||
	fail "sitting: not at 1.20 m with noclip: $(view sat) ($t/f.log)"
awk -v z="$(z on_box)" -v b="$bz" 'BEGIN { exit !(z > b - 0.3 && z < b + 0.3) }' ||
	fail "sitting did not walk into the box at z $bz: $(view on_box) ($t/f.log)"
[ "$(y stood)" = "1.60" ] && ! view stood | grep -q "sitting\|noclip" ||
	fail "standing: not at 1.60 m without noclip: $(view stood) ($t/f.log)"
awk -v z="$(z stood)" -v b="$bz" 'BEGIN { d = z - b; exit !(d >= 0.549 || d <= -0.549) }' ||
	fail "standing up left the walker in the box at z $bz: $(view stood) ($t/f.log)"
[ "$(y sat_again)" = "1.20" ] ||
	fail "sitting again: not at 1.20 m: $(view sat_again) ($t/f.log)"
awk -v y="$(y raised)" 'BEGIN { exit !(y > 1.21) }' ||
	fail "Space did not raise the sitting eye: $(view raised) ($t/f.log)"
# [FP_HOVER_CONSISTENT] The Object tool: where the box goes in green; with
# the box placed and selected, a click there keeps it (cyan), no green
grep -aq "fp elec hover objput: hl \[point place\]" "$t/f.log" ||
	fail "the Object tool's place not green: $(grep -ao "fp elec hover objput: .*" "$t/f.log") ($t/f.log)"
grep -aqE "fp elec hover objsel: hl \[instance hover\] .*; left keep box [0-9]+ selected; drag: move it$" "$t/f.log" ||
	fail "the Object tool on its selected box: $(grep -ao "fp elec hover objsel: .*" "$t/f.log") ($t/f.log)"
echo "PASS: sitting at 1.2 m with noclip goes into a box, standing pushes out of it, Space raises the eye; the Object tool's hover green where it puts a box, cyan on the selected one"
