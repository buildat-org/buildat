#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-06)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua
# [FP_SKIRTING] Skirting boards and ceiling mouldings. A local plan,
# editing: the large plan (apps/floorplanner/test/large_plan.fpplan, saved
# before them) imported has none drawn. A plan sk: a 4 x 3 m room with
# 100 mm walls and a 900 wide door in the south one (event fp_skirt
# fixture) has none; its panel's buttons put "Skirt red" on its skirting
# and moulding, skirting 100 x 20 and moulding 80 x 40 set: each wall's
# room face has both, the skirting in two pieces round the door (its
# trim's outer edges, 1040 mm out), the moulding whole. Shot from the
# room's north-west corner in 3D unlit (room.png): red at the south and
# east walls' floor line and at their ceiling line, white wall between,
# no red in the door. The south face's skirting then its own "Skirt blue"
# and the east face's none (as the wall panel's dropdown sets them):
# blue at the south floor line, white at the east one, the mouldings as
# they were (faces.png). The south wall's panel (wall.png), 3D from above
# (above.png), walking at the door (walk.png, walk_up.png) and the plan
# view (plan.png, no skirting drawn) are for looking at.
#   apps/floorplanner/skirting_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
plan=large_plan.fpplan
check_tmp fp_skirt; t=$CHECK_TMP
trap check_cleanup EXIT
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/$plan" "$t/u/exports/"
# The camera at the north-west corner looking at the door, the south-east
# corner to its left (under no notice or panel); the points: the south
# wall's skirting, the wall over it, its moulding, the wall under that,
# the door at the skirting's height; the east wall's skirting and moulding
cam="event fp_elec cam3d 200 1300 2800 146 0"
px="event fp_image px 3000 50 69 3000 600 51 3000 2560 89 3000 2200 51 2000 50 69 3929 50 500 3909 2560 500"
dump() { printf 'sync 5000\nframes 3\nevent fp_skirt dump\nwait_log 3000 fp_skirt: end\n'; }
{
	cat <<C
wait_log 60000 Plans:
delay 1000
click Button "Import a plan..."
delay 500
click Button "Choose a file..."
wait_log 5000 The file picker at
delay 500
click Button "$plan"
delay 1000
click Button "Import"
wait_log 60000 Entered the plan
frames 10
C
	dump
	cat <<C
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
text sk
keypress return
wait_log 20000 Entered the plan sk
frames 3
click Button "Start editing"
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_skirt fixture
wait_log 5000 fp_skirt: fixture
C
	dump
	cat <<C
click Button "Skirting: the palette entry (#0)"
sync 5000
frames 3
click Button "Moulding: the palette entry (#0)"
sync 5000
event fp_skirt size 100 20 80 40
C
	dump
	printf 'event fp_image unlit\n%s\nframes 10\n%s\nscreenshot %s\n' "$cam" "$px" "$t/room.png"
	echo "event fp_skirt face WALL1 left skirt 2 Skirt_blue"
	echo "event fp_skirt face WALL2 left skirt 1"
	dump
	printf '%s\nframes 10\n%s\nscreenshot %s\n' "$cam" "$px" "$t/faces.png"
	# (the south wall clicked on its room face: its panel)
	printf 'mouse_pos 450 400\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\nscreenshot %s\n' "$t/wall.png"
	printf 'event fp_elec cam3d -2000 5000 -2000 49 43\nframes 10\nscreenshot %s\n' "$t/above.png"
	printf 'event fp_skirt walk 1200 1400 140 25\nframes 10\nscreenshot %s\n' "$t/walk.png"
	printf 'event fp_skirt walk 1200 1400 120 -30\nframes 10\nscreenshot %s\n' "$t/walk_up.png"
	printf 'keypress F1\nframes 10\nscreenshot %s\n' "$t/plan.png"
	echo quit
} > "$t/cmds.in"
# The walls' ids are the fixture's: the drive is fed as the log names them
mkfifo "$t/cmds"
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - < "$t/cmds" > "$t/f.log" 2>&1 &
pid=$!
CHECK_PIDS+=($pid)
python3 -I - "$t" <<'PY' > "$t/cmds" || fail "feeding the drive ($t/f.log)"
import re, sys, time
t = sys.argv[1]
for line in open(t + "/cmds.in"):
    if "WALL" in line:
        for i in range(600):
            m = re.search(r"fp_skirt: fixture  walls (\d+) (\d+) (\d+) (\d+)",
                    open(t + "/f.log", errors="replace").read())
            if m:
                break
            time.sleep(0.1)
        line = re.sub(r"WALL(\d)", lambda w: m.group(int(w.group(1))), line)
    sys.stdout.write(line)
    sys.stdout.flush()
PY
wait $pid || fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the skirting ($t/f.log)"
import re, sys
from PIL import Image
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
walls = re.search(r"fp_skirt: fixture  walls (\d+) (\d+) (\d+) (\d+)", log).groups()
dumps = log.split("command: event fp_skirt dump")[1:]
assert len(dumps) == 4, len(dumps)
def faces(d):
    d = d.split("fp_skirt: end")[0]
    out = {}
    for r in re.findall(r"fp_skirt: \d+ (\w+) wall (\d+) (\w+) pieces (\d+) len (\d+) mat ([^\n]*)", d):
        out[(r[0], walls.index(r[1]) + 1, r[2])] = (int(r[3]), int(r[4]), r[5].strip())
    return out
old, plain, on, over = [faces(d) for d in dumps]
assert old == {}, ("the old plan has some", old)
assert plain == {}, ("a room at the defaults has some", plain)
print("ok: none in an old plan or a room at the defaults")
red = "Skirt red"
want = {("skirt", 1, "left"): (2, 3900 - 1040, red), ("skirt", 2, "left"): (1, 2900, red),
        ("skirt", 3, "left"): (1, 3900, red), ("skirt", 4, "left"): (1, 2900, red)}
for k in range(1, 5):
    want[("mould", k, "left")] = (1, 3900 if k % 2 else 2900, red)
assert on == want, ("set", on, want)
print("ok: skirting on each face, in two round the door; moulding whole")
want[("skirt", 1, "left")] = (2, 3900 - 1040, "Skirt blue")
del want[("skirt", 2, "left")]
assert over == want, ("overridden", over, want)
print("ok: a face's own entry, and a face with none")
px = re.findall(r"fp_image px: ([^\n]*)", log)
assert len(px) == 2, px
def rgb(shot, pts):
    im = Image.open(t + "/" + shot).convert("RGB")
    return [im.getpixel(tuple(int(v) for v in p.split())) for p in pts.split("; ")]
isred = lambda c: c[0] > c[1] + 80 and c[0] > c[2] + 80
isblue = lambda c: c[2] > c[0] + 60 and c[2] > c[1] + 40
light = lambda c: min(c) > 120 and not isred(c) and not isblue(c)
a = rgb("room.png", px[0])
assert isred(a[0]) and light(a[1]) and isred(a[2]) and light(a[3]), ("south wall", a)
assert not isred(a[4]), ("red in the door", a)
assert isred(a[5]) and isred(a[6]), ("east wall", a)
print("ok: room.png red at the floor and ceiling lines, white between, none in the door")
b = rgb("faces.png", px[1])
assert isblue(b[0]) and isred(b[2]), ("south wall", b)
assert light(b[5]) and isred(b[6]), ("east wall", b)
print("ok: faces.png the south skirting blue, the east one gone, the mouldings red")
PY
echo "PASS: skirting and mouldings by room, per face overrides, none in old plans"
