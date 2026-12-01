#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/agent.lua apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/pause.lua src/lua_bindings/misc_urho3d.cpp
# [FP_EXPORT_PICTURE] The floor's plan exported as a PNG, on
# electrical_view_check's case with a room and an object: from the pause
# menu in the plan view with the object selected, and from the Electrical
# window's To buy page with every label on and a lamp selected. Each PNG
# in <user>/exports named after the plan, the floor and the mode, its size
# the floor's extent at a label's em in 24 px, no selection colour in it
# (there was some on the screen), the room's name drawn; the view (the
# camera, the mode, the selection) as before. KEEP_TMP=1 keeps the
# pictures and the shots.
#   apps/floorplanner/export_picture_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_export_picture; t=$CHECK_TMP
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
	cat <<C
event fp_room 0 0 6000 4000
sync 5000
event fp_elec case
wait_log 10000 fp elec: case
sync 5000
event fp_elec object 3000 3200 2000 900 750
wait_log 5000 fp elec: object
sync 5000
event fp_select furniture 2d
frames 10
screenshot $t/plan_before.png
event fp_view plan_before
keypress Escape
wait_log 5000 Pause menu shown
frames 2
click Button "Export picture (PNG)"
wait_log 10000 fp picture: exported
frames 3
event fp_view plan_after
screenshot $t/plan_after.png
event fp_elec view 4500 3500 9000 select
sync 5000
event fp_elec viewset el_labels 255
sync 5000
frames 5
mouse_pos 550 600
frames 3
mouse_down left
frames 2
mouse_up left
frames 5
event fp_elec sel elec_before
click Button "Circuits*"
frames 5
click Button "To buy"
frames 5
screenshot $t/elec_before.png
event fp_view elec_before
click Button "Export picture (PNG)"
wait_log 10000 fp picture: exported
frames 3
event fp_view elec_after
event fp_elec sel elec_after
screenshot $t/elec_after.png
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pic timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t" <<'PY' || fail "the pictures ($t/f.log)"
import sys, re, os
from PIL import Image
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
views = dict(re.findall(r"fp_view \((\w+)\): ([^\n]*)", log))
pics = re.findall(r"fp picture: (\w+) (\d+)x(\d+), ([\d.]+) px/mm", log)
paths = re.findall(r"fp picture: exported to ([^\n]*)", log)
backs = re.findall(r"fp picture: back ([^\n]*)", log)
assert [p[0] for p in pics] == ["plan", "electrical"] and len(paths) == 2, (pics, paths)
# The view and the mode as they were; the lamp still selected
for m in ("plan", "elec"):
	assert views[m + "_before"] == views[m + "_after"], views
assert backs[0].endswith("plan") and backs[1].endswith("electrical"), backs
sel = re.findall(r"fp elec sel (elec_\w+): ([^\n]*)", log)
assert len(sel) == 2 and sel[0][1] == sel[1][1] and "Living A" in sel[0][1], sel
# The floor's extent (the walls' 0..9000, 0..7000), a margin of 5 % and
# four ems a side, at 24 px to the View panel's em (the default 40 mm);
# the Electrical one wider by its legend, which is not cut off: its last
# columns empty
em = 40
pad = 0.05 * 9000 + 4 * em
want = (round((9000 + 2 * pad) * 24 / em), round((7000 + 2 * pad) * 24 / em))
def accent(im, box=None):
	# The selection's orange (1.0, 0.6, 0.1)
	im = im.crop(box) if box else im
	return sum(n for n, (r, g, b) in im.getcolors(1 << 24)
			if abs(r - 255) < 14 and abs(g - 153) < 14 and abs(b - 25) < 14)
for (mode, w, h, k), path, name in zip(pics, paths, ("pic-Ground_floor-plan.png",
		"pic-Ground_floor-electrical.png")):
	assert os.path.basename(path) == name and path.startswith(t + "/u/exports/"), path
	im = Image.open(path).convert("RGB")
	print("%s: %dx%d, %s px/mm" % (mode, im.size[0], im.size[1], k))
	assert im.size == (int(w), int(h)), (im.size, w, h)
	if mode == "plan":
		assert im.size == want, (im.size, want)
	else:
		assert im.size[0] > want[0] + 200 and im.size[1] >= want[1], (im.size, want)
		edge = im.crop((im.size[0] - 40, 0, im.size[0], im.size[1])).getcolors(1 << 24)
		assert len(edge) == 1, ("the legend cut off", sorted(edge)[:5])
	assert abs(float(k) - 24 / em) < 0.001, k
	n = accent(im)
	assert n == 0, (mode, "selection colour in the picture", n)
# There was a selection on the screen (in the view, off the panels)
for s in ("plan_before", "elec_before"):
	n = accent(Image.open(t + "/" + s + ".png").convert("RGB"), (0, 0, 1100, 900))
	print("%s: %d selection pixels on the screen" % (s, n))
	assert n > 30, (s, n)
# The room's name and area at its middle (3000, 2000): dark text pixels
im = Image.open(paths[0]).convert("RGB")
cx, cy = round((3000 + pad) * 24 / em), round((7000 + pad - 2000) * 24 / em)
dark = sum(n for n, (r, g, b) in im.crop((cx - 100, cy - 40, cx + 100, cy + 40)).getcolors(1 << 24)
		if r + g + b < 200)
print("room label: %d dark pixels" % dark)
assert dark > 200, dark
PY
echo "PASS: plan and Electrical pictures at 24 px an em, without the selection, the view kept"
if [ -n "${KEEP_TMP:-}" ]; then echo "pictures: $t/u/exports; shots: $t/plan_before.png $t/plan_after.png $t/elec_before.png $t/elec_after.png"; fi
