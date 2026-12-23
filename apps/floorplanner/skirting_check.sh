#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-06)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/tool_trim.lua
# [FP_SKIRTING] Skirting boards and ceiling mouldings. A local plan,
# editing: the large plan (apps/floorplanner/test/large_plan.fpplan, saved
# before them) imported has none drawn. A plan sk: a 4 x 3 m room with
# 100 mm walls, the north one split in two at a node in line, and a 900
# wide door in the south one (event fp_skirt fixture) has none; its
# panel's buttons put "Skirt red" on its skirting and moulding, skirting
# 100 x 20 and moulding 80 x 40 set: each wall's room face has both, the
# skirting in two pieces round the door (its trim's outer edges, 1040 mm
# out), the moulding whole, the north halves' pieces mitred at the east
# corner and square where they meet (their areas). Shot from the room's
# north-west corner in 3D unlit (room.png): red at the south and east
# walls' floor line and at their ceiling line, white wall between, no red
# in the door. The south face's skirting then its own "Skirt blue", the
# east face's none by the wall panel's Skirting dropdown, clicked, and
# the north-west half's none: blue at the south floor line, white at the
# east one, the mouldings as they were (faces.png); the north-east half's
# skirting a square-ended 1950 x 20 (no wedge at the split). The skirting
# 150 high, then undone (Ctrl+Z): 100 again. The south wall's panel
# (wall.png), 3D from above (above.png) and walking at the door
# (walk.png, walk_up.png) are for looking at; the plan view (plan.png)
# has no skirting colour where the south and north ones are.
# [FP_TRIMS] Then an L-shaped room east of it (event fp_trim lroom, its
# outer corner at 6500, 1500, a 1200 x 1200 window in its east wall),
# every room's skirting the preset "Skirting 12 x 58, rounded", its
# moulding "Stepped moulding 45" and the door's and the window's casings
# (both faces) "Casing 12 x 42": each face's piece swept (the L's two
# faces at its outer corner 1512 long, 1500 + the 12 deep mitre; the
# south wall's 3900 less the door and its 42 casings), the door's casings
# 5268 mm a face (2 x (2100 + 42) + 900 + 2 x 42), the window's 4 x 1284
# inside and 2 x 1242 + 1284 outside (no bottom one over the flashing),
# the Quantities listing's metres for each trim. Shot unlit for looking
# at: the rounded skirting at the L's outer corner (outer.png) and an
# inner one (inner.png), the stepped moulding at an inner corner
# (mould.png), the door casing's mitred head (casing.png), the window's
# casings in and out (window.png, window_out.png), the Trim tool's
# palette (palette.png), the moulding's outline in the outline editor
# (edit.png). The Trim tool with "Quarter
# round 21": a click low on an L face sets the L room's skirting, an
# Alt+click another face's own, a click on the door's casing its trim.
# Then: a 1001 mm outline refused; the quarter round's material "Skirt
# red", the casings' own 0: the door's head seen from under it red on its
# underside (head.png: the strip from the wall to the casing's depth,
# drawn, in the trim's entry); the north-west half's skirting back (as its
# room's), the split node 1 mm off line
# and its east half's skirting a copy of the stepped moulding (45 deep
# beside the other half's 12): both halves end square there, none past
# its edge + depth (a mitre of the two meets metres away), and the
# Quantities listing has the two same-named trims on two lines by id.
# [FP_TRIMS_ROOM_WALLS] Then a room east of the L (event fp_trim inner)
# with its ceiling at 2400 under the plan's 2600, the rounded skirting
# and "Cove moulding 40": its west edge two walls, a wall standing into it
# from its north edge's node (a T), one standing free in it, one hung 600
# from the plan's ceiling: each face's pieces and length (the edges' faces
# mitred with the T's and with the two west walls; a free end's face
# round its end, 100 + 2 depths more; the hung wall's moulding only), the
# Quantities' metres of every trim its faces' and casings', and the Trim
# tool's click low on the free wall sets the room's skirting. Shot for
# looking at: the free wall's wrapped end (free_end.png), the hung wall's
# moulding under the room's ceiling (hung.png). Then a hall east of it
# (event fp_trim nest) with an entry in it along its south wall with the
# moulding only: the hall's skirting stays on that wall (1450 long), the
# entry takes its moulding; a 100 and a 150 wall joined a mm off
# straight: no piece past its wall + 2 depths (their faces cross metres
# away); a full-height wall into a 1000 high one at 45 degrees: its
# moulding's ends at its outline's mitre points, wrapped along them
# (mitre_end.png for looking at); a wall ending on the north wall's face
# with no node: square there; the Trim tool's click high on the short
# wall sets the hall's moulding and says that wall has none.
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
# (the event logs at once: no wait after it)
dump() { printf 'sync 5000\nframes 3\nevent fp_skirt dump\n'; }
# The plan view's points: the south skirting's middle line either side of
# where it is blue, the north-east half's red one
px2d="event fp_image px 1000 100 60 1200 100 60 2200 100 2940 2400 100 2940"
# (the pixel shots with no toast left over a sample point: a 0.2 s toast
# outlived "frames 10" at a high frame rate)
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
$(fp_mode)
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
	printf 'event fp_image unlit\n%s\nframes 10\nevent fp_notices seconds 0\nframes 3\nevent fp_notices seconds 0.2\n%s\nscreenshot %s\n' "$cam" "$px" "$t/room.png"
	echo "event fp_skirt face WALL1 left skirt 2 Skirt_blue"
	# (the east face's by its panel: the props' Skirting dropdown, the
	# fourth last right of 700 px: Skirting, its trim, Moulding, its trim)
	printf 'event fp_skirt select WALL2 left\nframes 5\nevent fp_touch_targets sk\n'
	printf 'click DropDownList "*" DDSKIRT\nframes 5\nclick Text "none"\n'
	echo "event fp_skirt face WALL5 left skirt 1"
	echo "event fp_skirt select"
	dump
	# (the palette folded again: the wall panel unfolded it)
	printf 'event fp_image unlit\n%s\nframes 10\nevent fp_notices seconds 0\nframes 3\nevent fp_notices seconds 0.2\n%s\nscreenshot %s\n' "$cam" "$px" "$t/faces.png"
	echo "event fp_skirt size 150 20 80 40"
	dump
	printf 'keydown ctrl\nframes 2\nkeypress Z\nframes 2\nkeyup ctrl\n'
	echo "wait_log_any 5000 fp edit line: Undone"
	dump
	# (the south wall clicked on its room face: its panel)
	printf 'mouse_pos 450 400\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\nscreenshot %s\n' "$t/wall.png"
	printf 'event fp_elec cam3d -2000 5000 -2000 49 43\nframes 10\nscreenshot %s\n' "$t/above.png"
	printf 'event fp_skirt walk 1200 1400 140 25\nframes 10\nscreenshot %s\n' "$t/walk.png"
	printf 'event fp_skirt walk 1200 1400 120 -30\nframes 10\nscreenshot %s\n' "$t/walk_up.png"
	printf 'event fp_skirt plan\nframes 10\nevent fp_notices seconds 0\nframes 3\nevent fp_notices seconds 0.2\n%s\nscreenshot %s\n' "$px2d" "$t/plan.png"
	# [FP_TRIMS]
	printf 'event fp_trim lroom\nwait_log 5000 fp_trim: lroom\n'
	printf 'event fp_trim room skirt Skirting_12_x_58,_rounded\nsync 5000\n'
	printf 'event fp_trim room mould Stepped_moulding_45\nsync 5000\n'
	printf 'event fp_trim def door in Casing_12_x_42\nsync 5000\n'
	printf 'event fp_trim def window in Casing_12_x_42\nsync 5000\n'
	printf 'event fp_trim def window out Casing_12_x_42\nsync 5000\nframes 3\n'
	printf 'event fp_trim dump\nevent fp_qty dump\n'
	# (the palette folded, the pointer on the picks panel, no notices)
	shot() { printf 'event fp_image unlit\nmouse_pos 1020 300\nevent fp_notices seconds 0\nevent fp_elec cam3d %s\nframes 10\nscreenshot %s\nevent fp_notices seconds 0.2\n' "$1" "$t/$2"; }
	shot "6850 300 1150 315 32" outer.png
	shot "5350 300 1150 315 32" inner.png
	shot "7650 2250 2650 45 -38" mould.png
	shot "2100 1950 500 228 -11" casing.png
	shot "6650 1500 1500 90 0" window.png
	shot "9500 1600 1500 270 -6" window_out.png
	echo "event fp_trim pick Quarter_round_21"
	printf 'frames 5\nscreenshot %s\n' "$t/palette.png"
	# (each click at its point's pixel, the camera aimed at it)
	click() { printf 'event fp_elec cam3d %s\nframes 10\nevent fp_image px %s\nmouse_pos PXCLICK\nframes 3\n%bmouse_down left\nframes 2\nmouse_up left\nframes 3\n%bsync 5000\n' "$1" "$2" "${3:-}" "${4:-}"; }
	click "5800 900 600 0 35.2" "5800 300 1450"
	click "7400 900 2200 270 35.2" "6550 300 2200" 'keydown alt\nframes 2\n' 'keyup alt\n'
	click "1525 1000 900 180 0" "1525 1000 60"
	echo "event fp_trim dump"
	# (a 1001 mm outline; the door's quarter round red by its trim, looked
	# up at under its head; the split north wall a mm off straight, its
	# east half's skirting a copy of the stepped one)
	printf 'event fp_trim pts Quarter_round_21 0 0 1001 0 1001 20 0 20\nwait_log 5000 fp_trim: pts\n'
	printf 'event fp_trim tmat Quarter_round_21 Skirt_red\nwait_log 5000 fp_trim: tmat\nsync 5000\n'
	shot "2000 1800 300 180 -55" head.png
	echo "event fp_image px 2000 2100 60 1800 2100 60"
	echo "event fp_skirt face WALL5 left skirt 0"
	printf 'event fp_trim split WALL3 Stepped_moulding_45\nwait_log 5000 fp_trim: split\nsync 5000\nframes 3\n'
	printf 'event fp_trim dump\nevent fp_qty dump\n'
	printf 'event fp_trim edit Stepped_moulding_45\nframes 10\nscreenshot %s\nkeypress escape\nframes 3\n' "$t/edit.png"
	# [FP_TRIMS_ROOM_WALLS] the room with walls inside it
	printf 'event fp_trim inner\nwait_log 5000 fp_trim: inner\nsync 5000\nframes 3\n'
	printf 'event fp_trim dump\nevent fp_qty dump\n'
	shot "10600 450 200 315 26" free_end.png
	shot "12950 1800 1150 308 -35" hung.png
	echo "event fp_trim pick Quarter_round_21"
	click "9100 900 1500 90 35.2" "9950 300 1500"
	echo "event fp_trim dump"
	# (a hall east of it with an entry in it and walls standing in it; the
	# click high on the short wall)
	printf 'event fp_trim nest\nwait_log 5000 fp_trim: nest\nsync 5000\nframes 3\n'
	echo "event fp_trim dump"
	shot "17500 2000 2500 315 -28" mitre_end.png
	click "17035 800 3672 135 0" "17318 800 3389"
	echo "wait_log 5000 no moulding on it"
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
px_n = 0
def until(regex):
    for i in range(600):
        m = re.search(regex, open(t + "/f.log", errors="replace").read())
        if m:
            return m
        time.sleep(0.1)
    sys.exit("no " + regex)
for line in open(t + "/cmds.in"):
    if "WALL" in line:
        m = until(r"fp_skirt: fixture  walls (\d+) (\d+) (\d+) (\d+) (\d+)")
        line = re.sub(r"WALL(\d)", lambda w: m.group(int(w.group(1))), line)
    if "PXCLICK" in line:
        # (the last "fp_image px" line, once the one asked for is there)
        px_n += 1
        for i in range(100):
            found = re.findall(r"fp_image px: (\d+) (\d+)\n", open(t + "/f.log", errors="replace").read())
            if len(found) >= px_n:
                break
            time.sleep(0.1)
        else:
            sys.exit("no px line " + str(px_n))
        line = line.replace("PXCLICK", "%s %s" % found[-1])
    if "DDSKIRT" in line:
        m = until(r"fp shell: touch targets \(sk\): ([^\n]*)")
        dd = [d for d in (tuple(int(v) for v in e) for e in re.findall(
            r'DropDownList "(?!fp_mode"|fp_design_mode")[^"]*" (-?\d+) (-?\d+) (\d+) (\d+)', m.group(1)))
            if d[0] > 700]
        x, y, w, h = dd[-4]
        line = line.replace("DDSKIRT", "%d %d" % (x + w // 2, y + h // 2))
    sys.stdout.write(line)
    sys.stdout.flush()
PY
wait $pid || fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the skirting ($t/f.log)"
import re, sys
from PIL import Image
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
walls = re.search(r"fp_skirt: fixture  walls (\d+) (\d+) (\d+) (\d+) (\d+)", log).groups()
dumps = log.split("command: event fp_skirt dump")[1:]
assert len(dumps) == 6, len(dumps)
def faces(d, with_h=False):
    d = d.split("fp_skirt: end")[0]
    out, area = {}, {}
    for r in re.findall(r"fp_skirt: \d+ (\w+) wall (\d+) (\w+) pieces (\d+) len (\d+) "
            r"area (\d+) h (\d+) mat ([^\n]*)", d):
        k = (r[0], walls.index(r[1]) + 1, r[2])
        out[k] = (int(r[3]), int(r[4]), r[7].strip()) + ((int(r[6]),) if with_h else ())
        area[k] = int(r[5])
    return out, area
(old, _), (plain, _), (on, on_a), (over, over_a) = [faces(d) for d in dumps[:4]]
assert old == {}, ("the old plan has some", old)
assert plain == {}, ("a room at the defaults has some", plain)
print("ok: none in an old plan or a room at the defaults")
red = "Skirt red"
want = {("skirt", 1, "left"): (2, 3900 - 1040, red), ("skirt", 2, "left"): (1, 2900, red),
        ("skirt", 3, "left"): (1, 1950, red), ("skirt", 4, "left"): (1, 2900, red),
        ("skirt", 5, "left"): (1, 1950, red)}
for k in range(1, 6):
    want[("mould", k, "left")] = (1, (3900, 2900, 1950, 2900, 1950)[k - 1], red)
assert on == want, ("set", on, want)
# The north halves: mitred at their corner, square where they meet
for k, d in (("skirt", 20), ("mould", 40)):
    for w in (3, 5):
        a = (1950 + 1950 - d) / 2 * d
        assert abs(on_a[(k, w, "left")] - a) <= 1, ("north half", k, w, on_a, a)
print("ok: skirting on each face, in two round the door; moulding whole; the "
      "split north wall's halves mitred at the corners, square where they meet")
want[("skirt", 1, "left")] = (2, 3900 - 1040, "Skirt blue")
del want[("skirt", 2, "left")]
del want[("skirt", 5, "left")]
assert over == want, ("overridden", over, want)
print("ok: a face's own entry, and a face with none by its dropdown")
# The north-east half beside none on both ends: square, 1950 x 20 (a
# mitre with the none half in line was a wedge of half that)
assert abs(over_a[("skirt", 3, "left")] - 1950 * 20) <= 1, ("collinear", over_a)
print("ok: a half beside a split's half with none ends square, 1950 x 20")
higher, undone = [faces(d, True)[0] for d in dumps[4:]]
assert {k: v[3] for k, v in higher.items() if k[0] == "skirt"} == \
        {k: 150 for k in want if k[0] == "skirt"}, ("150 high", higher)
assert {k: v[:3] for k, v in undone.items()} == want and \
        {k: v[3] for k, v in undone.items() if k[0] == "skirt"} == \
        {k: 100 for k in want if k[0] == "skirt"}, ("undone", undone)
print("ok: the skirting's height set and undone")
# (the first three; the Trim tool's clicks' after them)
px = re.findall(r"fp_image px: ([^\n]*)", log)[:3]
assert len(px) == 3, px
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
im = Image.open(t + "/plan.png").convert("RGB")
for p in px[2].split("; "):
    x, y = (int(v) for v in p.split())
    for c in (im.getpixel((x + dx, y + dy)) for dx in (-1, 0, 1) for dy in (-1, 0, 1)):
        assert not isred(c) and not isblue(c), ("skirting in plan.png", p, c)
print("ok: plan.png no skirting colour where the skirting is")
# [FP_TRIMS]
trims = dict((n, int(i)) for i, n in re.findall(r"fp_trim: trim (\d+) ([^\n]*)",
        log.split("command: event fp_trim dump")[1]))
rounded, stepped = trims["Skirting 12 x 58, rounded"], trims["Stepped moulding 45"]
casing, qr = trims["Casing 12 x 42"], trims["Quarter round 21"]
assert len(trims) == 5, trims
tdumps = log.split("command: event fp_trim dump")[1:]
assert len(tdumps) == 6, len(tdumps)
def tfaces(d):
    d = d.split("fp_trim: end")[0]
    faces = {(r[1], int(r[2]), r[3]): (int(r[0]), int(r[4]), int(r[5]), int(r[6]))
            for r in re.findall(r"fp_trim: face (\d+) (\w+) (\d+) (\w+) trim (\d+) "
            r"pieces (\d+) len (\d+)", d)}
    cas = re.findall(r"fp_trim: casing (\d+) (\d+) len (\d+)", d)
    return faces, cas
faces, cas = tfaces(tdumps[0])
lroom = [k for k, v in faces.items() if v[0] != faces[("skirt", int(walls[0]), "left")][0]]
lwalls = sorted(set(k[1] for k in lroom))
assert len(lwalls) == 6, ("the L's faces", lroom)
for k, v in faces.items():
    assert v[1] == (rounded if k[0] == "skirt" else stepped), ("trim", k, v, trims)
assert sorted(v[3] for k, v in faces.items() if k[0] == "skirt" and k[1] in lwalls) == \
        [1400, 1400, 1512, 1512, 2900, 2900], ("the L's skirting", faces)
assert faces[("skirt", int(walls[0]), "left")][2:] == (2, 3900 - 900 - 84), faces
print("ok: the rounded skirting and the stepped moulding swept on every face; the "
      "L's outer corner's faces 12 past it; the south one round the door's 42 casing")
assert sorted(int(c[2]) for c in cas) == [3768, 5136, 5268, 5268] and \
        all(int(c[1]) == casing for c in cas), cas
door = set(c[0] for c in cas if c[2] == "5268")
print("ok: the casings mitred: the door's on both faces 5268 mm a face; the "
      "window's on four sides inside, three outside")
qdumps = log.split("command: event fp_qty dump")[1:]
assert len(qdumps) == 3, len(qdumps)
qline = r"fp_qty: line (Trim: [^|]*?) \| plates \| ([\d.]+) m \|"
q = dict(re.findall(qline, qdumps[0]))
want_r = sum(v[3] for k, v in faces.items() if k[0] == "skirt") / 1000
want_s = sum(v[3] for k, v in faces.items() if k[0] == "mould") / 1000
assert abs(float(q["Trim: Skirting 12 x 58, rounded"]) - want_r) <= 0.051, (q, want_r)
assert abs(float(q["Trim: Stepped moulding 45"]) - want_s) <= 0.051, (q, want_s)
assert abs(float(q["Trim: Casing 12 x 42"]) - (2 * 5.268 + 5.136 + 3.768)) <= 0.051, q
print("ok: Quantities: each trim's metres")
faces2, cas2 = tfaces(tdumps[1])
for k, v in faces2.items():
    want = (qr if k[1] in lwalls else rounded) if k[0] == "skirt" else stepped
    assert v[1] == want, ("after the clicks", k, v, trims)
assert all(int(c[1]) == (qr if c[0] in door else casing) for c in cas2), cas2
fl = re.findall(r"fp trim: (room \d+ skirt_trim \d+|wall \d+ skirt_trim_left \d+|"
        r"definition \d+ trim_prof \d+)", log)
assert [f.split()[0] for f in fl] == ["room", "wall", "definition", "room"] and \
        all(f.endswith(" %d" % qr) for f in fl), fl
assert int(fl[1].split()[1]) in lwalls, (fl, lwalls)
print("ok: the Trim tool: a click the L's skirting, an Alt+click a face's own, a "
      "click on the casing the door's")
assert re.search(r"fp_trim: pts A trim's outline is at most 1000 mm", log), "1001 mm"
print("ok: a 1001 mm outline refused")
h = rgb("head.png", re.findall(r"fp_image px: ([^\n]*)", log)[6])
# (facing down, shaded darker: red by its hue)
assert all(c[0] > 60 and c[0] > 2 * max(c[1], c[2]) for c in h), \
        ("the door head's underside in its trim's red", h)
print("ok: head.png the casing's underside drawn, in its trim's entry (mat_trim 0)")
dup = int(re.search(r"fp_trim: split (\d+)", log).group(1))
faces3, _ = tfaces(tdumps[2])
for w, d, t in ((walls[2], 45, dup), (walls[4], 12, rounded)):
    v = faces3[("skirt", int(w), "left")]
    assert v[1] == t and v[3] <= 1950 + d + 1, ("a mm off straight", w, v, dup)
print("ok: a split wall a mm off straight, one half's trim deeper: square ends, "
      "no piece past its edge + depth")
q2 = re.findall(qline, qdumps[1])
sm = sorted(n for n, _ in q2 if n.startswith("Trim: Stepped moulding 45"))
assert sm == sorted("Trim: Stepped moulding 45 (#%d)" % i for i in (stepped, dup)), q2
print("ok: two trims of one name, two lines by id")
# [FP_TRIMS_ROOM_WALLS]
m = re.search(r"fp_trim: inner  room (\d+) walls ([\d ]+)\n", log)
assert m, "the inner room"
room, iw = m.group(1), m.group(2).split()
cove = trims["Cove moulding 40"]
faces4, cas4 = tfaces(tdumps[3])
mine = {(k[0], iw.index(str(k[1])), k[2]): v[1:] for k, v in faces4.items() if v[0] == int(room)}
S, E, NE, NW, W1, W2, A, B, C = range(9)
want = {}
for kind, t, d in (("skirt", rounded, 12), ("mould", cove, 40)):
    for w, l in ((S, 3900), (E, 3900), (NE, 1400), (NW, 2400), (W1, 1950), (W2, 1950)):
        want[(kind, w, "left")] = (t, 1, l)
    # (a free end round its end face, the face ending there's: 100 wide
    # and a depth out each side; the T's other face from its free end)
    for w, s in ((A, "left"), (A, "right"), (B, "left"), (B, "right"), (C, "left")):
        want[(kind, w, s)] = (t, 2, {A: 1400 + 2 * d, B: 1500 + 2 * d, C: 950 + d}[w] +
                100 + 2 * d)
    want[(kind, C, "right")] = (t, 1, 950 + d)
for s in ("left", "right"):
    del want[("skirt", B, s)]
assert mine == want, ("the inner room's faces", sorted(mine.items()), sorted(want.items()))
print("ok: the inner room: skirting and moulding on the walls inside it, the hung wall's "
      "moulding only, free ends wrapped round, the T's and the two-wall edge's faces "
      "mitred at their nodes")
# Quantities: every trim's metres the faces' and casings' with it
q = dict(re.findall(qline, qdumps[2]))
for name, mt in q.items():
    tid = int(re.search(r"\(#(\d+)\)$", name).group(1)) if "(#" in name else trims[name[6:]]
    mm = sum(v[3] for v in faces4.values() if v[1] == tid) + \
            sum(int(c[2]) for c in cas4 if int(c[1]) == tid)
    assert abs(float(mt) - mm / 1000) <= 0.051, ("quantities", name, mt, mm)
assert abs(float(q["Trim: Cove moulding 40"]) - sum(v[2] for k, v in want.items()
        if k[0] == "mould") / 1000) <= 0.051, q
print("ok: Quantities with the inner room's metres")
assert fl[3].split()[1] == room, (fl, room)
assert "No room on that face" not in log, "No room on that face"
faces5, _ = tfaces(tdumps[4])
assert faces5[("skirt", int(iw[A]), "left")][1] == qr, faces5
print("ok: the Trim tool's click on a wall standing in the room sets the room's skirting")
# The hall: (kind, wall, side) -> (room, pieces, len, [from x z, to x z])
m = re.search(r"fp_trim: nest  rooms (\d+) (\d+) walls ([\d ]+)\n", log)
assert m, "the hall"
hall, entry = int(m.group(1)), int(m.group(2))
s1, s2, ew, nw, ww, p1, p2, q1, q2, t1 = (int(v) for v in m.group(3).split())
nf = {(r[1], int(r[2]), r[3]): (int(r[0]), int(r[4]), int(r[5]), [int(v) for v in r[6:]])
        for r in re.findall(r"fp_trim: face (\d+) (\w+) (\d+) (\w+) trim \d+ pieces (\d+) "
        r"len (\d+) from (-?\d+) (-?\d+) to (-?\d+) (-?\d+)", tdumps[5].split("fp_trim: end")[0])}
v = nf[("skirt", s1, "left")]
assert v[0] == hall and abs(v[2] - 1450) <= 1, ("the hall's skirting by the entry", v)
assert nf[("mould", s1, "left")][0] == entry, nf[("mould", s1, "left")]
assert not [k for k, v in nf.items() if v[0] == entry and k[0] == "skirt"], nf
print("ok: an entry with no skirting in a hall leaves the hall's on its wall, takes "
      "that wall's moulding")
for w, th in ((p1, 100), (p2, 150)):
    for kind, d in (("skirt", 12), ("mould", 40)):
        for side in ("left", "right"):
            v = nf[(kind, w, side)]
            # (a wrapped end's piece the wall's thickness and two depths)
            assert v[0] == hall and v[2] <= 1000 + 2 * d + (v[1] - 1) * (th + 2 * d) + 2, \
                    ("a near-collinear join", kind, w, side, v)
print("ok: a 100 and a 150 wall joined a mm off straight: no piece past its wall + 2 depths")
lt, rf = nf[("mould", q1, "left")][3][2:], nf[("mould", q1, "right")][3][:2]
assert abs(lt[0] - 16979.3) <= 1.5 and abs(lt[1] - 3050) <= 1.5, ("the inner mitre", lt)
assert abs(rf[0] - 17020.7) <= 1.5 and abs(rf[1] - 2950) <= 1.5, ("the outer mitre", rf)
assert not [k for k in nf if k[1] == q2 and k[0] == "mould"] and \
        ("skirt", q2, "left") in nf and ("skirt", q2, "right") in nf, nf
print("ok: a full-height wall into a short one at 45 degrees: its moulding ends at its "
      "outline's mitre, wrapped along it")
for kind in ("skirt", "mould"):
    assert nf[(kind, t1, "left")][1] == 1 and nf[(kind, t1, "right")][1] == 2, \
            ("an end on a wall's face", kind, nf[(kind, t1, "left")], nf[(kind, t1, "right")])
print("ok: a wall ending on another's face with no node: square there, not wrapped")
assert "This wall does not reach the room's ceiling: no moulding on it" in log
assert re.search(r"fp trim: room %d mould_trim %d" % (hall, qr), log), "the short wall's click"
print("ok: the Trim tool's click high on a short wall sets the room's moulding and says it "
      "has none")
PY
echo "PASS: skirting and mouldings by room, per face overrides, none in old plans or the plan view; trims swept and mitred, casings, the Trim tool"
