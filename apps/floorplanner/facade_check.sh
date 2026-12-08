#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-08)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua
# [FP_FACADE] A building's facade, set once over its floors. A local plan
# fa (event fp_facade make): entries Paint, Brick and Wood; a 4 x 3 m room
# on the ground floor and the same on a floor above it in its group, 100
# mm walls Paint both sides, the ground floor's south wall Wood outside;
# on the ground floor also a partition in the room and a room-less annex
# of four walls; the floor above split in two rooms by a wall.
#   1. as made: a face outside when rays out of it leave the building
#      (the annex's outer faces too, its inner ones not; the partition
#      and the wall between the rooms inside); no facade;
#   2. Exterior, the Facade tool, Brick picked, one click on the ground
#      floor's east wall outside (Paint): the walls as the rebuild drew
#      them (event fp_facade) Brick outside on both floors, the Wood one
#      kept, Paint inside; the facade on the ground floor's layout; in 3D,
#      unlit, the east side Brick on both floors, the south side Wood
#      below and Brick above;
#      a new free-standing wall: its faces 0, undone;
#   3. undone (Ctrl+Z) as made, redone (Ctrl+Y) as in 2;
#   4. exported and imported as fa2: as in 2.
# Shots (KEEP_TMP=1 keeps them): outside.png (lit, from the south-east),
# east.png, south.png.
#   apps/floorplanner/facade_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_facade; t=$CHECK_TMP
mkfifo "$t/f"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=fa timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - > "$t/f.log" 2>&1 < "$t/f" &
cli=$!; CHECK_PIDS+=($cli)
python3 -I - "$t/f.log" "$t/f" "$t" <<'PY' || fail "the drive ($t/f.log)"
import os, re, shutil, sys, time
from PIL import Image
log, fifo, t = sys.argv[1:4]
w = open(fifo, "w")
def send(*c):
    w.write("\n".join(c) + "\n")
    w.flush()
def fail(why):
    print("FAIL: " + why, flush=True)
    send("quit")
    sys.exit(1)
def text():
    return open(log, errors="replace").read()
def wait_new(regex, m, secs=10):
    t0 = time.time()
    while time.time() - t0 < secs:
        r = re.search(regex, "\n".join(l for l in text()[m:].split("\n")
                                       if " command: " not in l))
        if r:
            return r
        time.sleep(0.1)
    fail("no %r in %d s" % (regex, secs))
def step(regex, *c, secs=10):
    m = len(text())
    send(*c)
    return wait_new(regex, m, secs)
def ctrl(k):
    send("keydown ctrl", "frames 2", "keypress " + k, "frames 2", "keyup ctrl")
# The walls as drawn: sorted (floor, inside, outside, out flags), and each
# layout's facade
def dump():
    r = step(r"fp_facade: (layout [^\n]*)", "sync 5000", "frames 5", "event fp_facade").group(1)
    walls, lays = [], []
    for part in r.split("; "):
        k = part.split(" ")
        if k[0] == "wall":
            walls.append((int(k[3]), k[5], k[7], k[9], k[11], k[12]))
        else:
            lays.append((int(k[2]), k[4]))
    return sorted(walls), sorted(lays)
def cam(x, y, z, yaw, pitch):
    step("fp elec cam3d", "event fp_elec cam3d %d %d %d %d %d" % (x, y, z, yaw, pitch),
         "frames 10")
def px(*pts):
    r = step(r"fp_image px: ([^\n]*)", "frames 2", "event fp_image px " +
             " ".join("%d %d %d" % p for p in pts)).group(1)
    return [tuple(int(v) for v in s.split()) for s in r.split("; ")]
def shot(name):
    p = "%s/%s.png" % (t, name)
    step("Wrote screenshot " + re.escape(p), "frames 10", "screenshot " + p)
    return Image.open(p).convert("RGB")
def classify(c):
    r, g, b = c
    if min(c) > 170 and max(c) - min(c) < 30:
        return "Paint"
    # (by ratios: a face turned from the camera is darker, unlit too)
    if r > 40 and r > 1.8 * g and r > 1.8 * b:
        return "Brick"
    if g > 40 and r >= g and g > 1.8 * b:
        return "Wood"
    return "?%02x%02x%02x" % c

step("Entered the plan fa", "wait_log 60000 Entered the plan fa", secs=120)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
if step(r"fp_facade: made (\S*)", "event fp_facade make").group(1):
    fail("the fixture: " + text()[-300:])
F2 = 3000
made = dump()
P, B, W = "Paint", "Brick", "Wood"
def plan(fac):
    out = (P, B, "01", P, "0") if fac else (P, P, "01", P, P)
    inside = (P, P, "00", P, P)
    return (sorted([(0, P, W, "01", P, W)] + [(0,) + out] * 3 + [(0,) + inside] +
                   [(0,) + out] * 4 + [(F2,) + out] * 6 + [(F2,) + inside]),
            [(0, B if fac else "-"), (F2, "-")])
want_made = plan(False)
if made != want_made:
    fail("as made: %s" % (made,))
print("ok: as made: outside the outer walls' right faces (the room-less annex's too); "
      "the partition and the wall between two rooms inside; no facade", flush=True)

# 2. the Facade tool
step("fp design mode: exterior", 'click DropDownList "fp_design_mode"',
     "wait_log 3000 fp_design_mode open", "frames 3", 'click Text "fp_design_mode: Exterior"')
ent = dict((m[1], m[0]) for m in re.findall(r"entry (\d+) (\w+)", step(
    r"fp_door: ([^\n]*)", "event fp_door dump").group(1)))
send('click Button "Facade"', "frames 3", 'click Button "#%s  Brick*"' % ent["Brick"], "frames 3")
cam(9000, 1300, 1500, 270, 0)
p = px((4060, 1300, 1500))[0]
if not 300 < p[0] < 700 or not 150 < p[1] < 650:
    fail("the east wall at %s: off the view's middle" % (p,))
send("mouse_pos %d %d" % p, "frames 3", "mouse_down left", "frames 2", "mouse_up left",
     "frames 5")
want = plan(True)
got = dump()
if got != want:
    fail("the facade set: %s" % (got,))
print("ok: one click: both floors' outside faces 0 and drawn Brick, the Wood one, the "
      "insides and the annex's inside kept", flush=True)
# A new free-standing wall well east (nothing in its faces' way, it in
# none's): both faces outside, 0 (the facade), not the picked Brick
step("A wall made by the drive", "event fp_wall 10000 0 12000 0")
got = dump()
if got != (sorted(want[0] + [(0, B, B, "11", "0", "0")]), want[1]):
    fail("a new wall: %s" % (got,))
ctrl("z")
if dump() != want:
    fail("the new wall undone: %s" % (dump(),))
print("ok: a new wall's outside faces take the facade", flush=True)
# (no tool's highlight in the shots)
send('click Button "Select (V)"', "frames 3")
cam(9000, 4000, -6000, 315, 12)
shot("outside")
step("fp_door: unlit", "event fp_door unlit")
cam(12000, 3000, 1500, 270, 0)
e = [classify(shot("east").getpixel(q)) for q in px((4060, 1300, 1500), (4060, F2 + 1300, 1500))]
cam(2000, 3000, -10000, 0, 0)
s = [classify(shot("south").getpixel(q)) for q in px((2000, 1300, -60), (2000, F2 + 1300, -60))]
if (e, s) != (["Brick", "Brick"], ["Wood", "Brick"]):
    fail("drawn: east %s, south %s" % (e, s))
print("ok: drawn: east %s, south %s" % (e, s), flush=True)

# 3. undo, redo
ctrl("z")
if dump() != want_made:
    fail("undone: %s" % (dump(),))
ctrl("y")
if dump() != want:
    fail("redone: %s" % (dump(),))
print("ok: undone as made, redone", flush=True)

# 4. exported, imported as fa2
m = step(r"fp notice: \w+: Exported to ([^\n]*\.fpplan)", 'click Button "Menu (Esc)"',
         "frames 3", 'click Button "Export this plan"')
shutil.copy(m.group(1), os.path.dirname(m.group(1)) + "/fa2.fpplan")
step("Entered the plan fa2", 'click Button "Menu (Esc)"', "frames 3",
     'click Button "Other plan..."', "wait_log 10000 Plans:", "frames 3",
     'click Button "Import a plan..."', "frames 3", 'click Button "Choose a file..."',
     "wait_log 5000 The file picker at", "frames 3", 'click Button "fa2.fpplan"',
     "frames 3", 'click Button "Import"', secs=30)
got = dump()
if got != want:
    fail("imported: %s" % (got,))
print("ok: exported and imported as fa2", flush=True)
send("quit")
PY
wait "$cli" || fail "the client ($t/f.log)"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{outside,east,south}.png"
echo "PASS: a building's facade set once: both floors' outside faces in it, a wall's own kept; undo, export and import"
