#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-08)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua
# [FP_FACADE] A building's facade, set once over its floors. A local plan
# fa (event fp_facade make): entries Paint, Brick and Wood; a 4 x 3 m room
# on the ground floor and the same on a floor above it in its group, 100
# mm walls Paint both sides, the ground floor's south wall Wood outside;
# on the ground floor also a partition in the room and a room-less annex
# of four walls, a 1 m fence round all, a detached U-shaped building with
# a room (its courtyard's faces outside); the floor above split in two
# rooms by a wall. Room-less wall groups (annex, fence) keep their own.
#   1. as made: a face outside when rays out of it leave the building
#      (the annex's outer faces too, its inner ones not; the partition
#      and the wall between the rooms inside); no facade;
#   2. Exterior, the Facade tool, Brick picked, one click on the ground
#      floor's east wall outside (Paint): the walls as the rebuild drew
#      them (event fp_facade) Brick outside on both floors, the Wood one
#      kept, Paint inside; the facade on the ground floor's layout; in 3D,
#      unlit, the east side Brick on both floors, the south side Wood
#      below and Brick above;
#      the band between the floors (2600 to 3000) in the face's material,
#      in the log and in 3D (lit: not shaded by the rooms' shadow slab,
#      which stays inside banded walls only); none on the U, with no
#      floor over it;
#      a new wall joined to the house: its faces 0, a lone one not;
#   3. undone (Ctrl+Z) as made, redone (Ctrl+Y) as in 2;
#   4. exported and imported as fa2: as in 2; the Facade panel's None:
#      no facade, the faces with none of their own drawn plain; the floor
#      above to a group of its own: no band;
#   5. [FP_TOOLBAR_BY_MODE] Floor 2 current: Object picked in Exterior, or
#      Voxels picked in Floor and then Exterior: the ground floor current,
#      Floor 2 again on going back to Floor; a second y 0 floor (Ground 2)
#      current: Object in Exterior and back to Floor keep it.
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
bands = []
def dump():
    r = step(r"fp_facade: (layout [^\n]*)", "sync 5000", "frames 5", "event fp_facade").group(1)
    walls, lays = [], []
    bands.clear()
    for part in r.split("; "):
        k = part.split(" ")
        if k[0] == "wall":
            walls.append((int(k[3]), k[5], k[7], k[9], k[11], k[12]))
            if k[14] != "-":
                # (the band's floor, its outside face's material, its span)
                bands.append((int(k[3]), k[5] if k[9] == "10" else k[7], k[14]))
        elif k[0] == "slab":
            bands.append((int(k[3]), "slab", k[5]))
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
    keep = (P, P, "01", P, P)
    inside = (P, P, "00", P, P)
    # the house (3 + Wood), the partition, the annex and the fence (no
    # room: kept), the U (8), the floor above (6 + the wall between)
    return (sorted([(0, P, W, "01", P, W)] + [(0,) + out] * 3 + [(0,) + inside] +
                   [(0,) + keep] * 8 + [(0,) + out] * 8 +
                   [(F2,) + out] * 6 + [(F2,) + inside]),
            [(0, B if fac else "-"), (F2, "-")])
want_made = plan(False)
if made != want_made:
    fail("as made: %s" % (made,))
print("ok: as made: outside the outer walls' right faces (the room-less annex's too); "
      "the partition and the wall between two rooms inside; the U courtyard's faces outside, the fence not blocking; no facade", flush=True)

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
bands.sort()
# (the house's four under the floor above; the U, with nothing over it,
# none; the house room's shadow slab inside its banded walls, the U's and
# the floor above's out past theirs)
want_bands = sorted([(0, B, "2600-%d" % F2)] * 3 + [(0, W, "2600-%d" % F2)] +
                    [(0, "slab", "-20,-20,-20,-20"), (0, "slab", ",".join(["-300"] * 8))] +
                    [(F2, "slab", "-300,-300,-300,-300")] * 2)
if bands != want_bands:
    fail("the bands: %s" % (bands,))
print("ok: the bands between the floors: the house's outside walls under the floor above, "
      "in the facade, the Wood one in Wood; none on the U with nothing over it, the top floor, "
      "the annex, the fence; the shadow slab inside banded walls only", flush=True)
print("ok: one click: both floors' outside faces 0 and drawn Brick, the Wood one, the "
      "insides, the annex and the fence kept, the U in it too", flush=True)
# New walls: a lone one past the fence keeps the picked Brick; one from
# the house's corner (joined to it) takes the facade on both faces
for cmd, new, what in (("11000 0 13000 0 snap", (0, B, B, "11", B, B), "lone"),
                       ("4000 0 6000 0 snap", (0, B, B, "11", "0", "0"), "joined")):
    step("A wall made by the drive", "event fp_wall " + cmd)
    got = dump()
    if got != (sorted(want[0] + [new]), want[1]):
        fail("a new %s wall: %s" % (what, got))
    ctrl("z")
    if dump() != want:
        fail("the new %s wall undone: %s" % (what, dump()))
print("ok: a new wall joined to the house takes the facade, a lone one not", flush=True)
# (no tool's highlight in the shots)
send('click Button "Select (V)"', "frames 3")
cam(9000, 4000, -6000, 315, 12)
# Lit: the south band as bright as the Wood wall under it (the rooms'
# shadow slab not poking out through it)
lo, hi = [shot("outside").getpixel(q) for q in px((2000, 1300, -60), (2000, 2800, -60))]
if sum(hi) < 0.8 * sum(lo):
    fail("lit: the band %s darker than the wall %s" % (hi, lo))
print("ok: lit: the band %s as the wall %s" % (hi, lo), flush=True)
step("fp_door: unlit", "event fp_door unlit")
cam(12000, 2800, 1500, 270, 0)
e = [classify(shot("east").getpixel(q)) for q in px((4060, 1300, 1500), (4060, 2800, 1500),
                                                     (4060, F2 + 1300, 1500))]
cam(2000, 2800, -10000, 0, 0)
s = [classify(shot("south").getpixel(q)) for q in px((2000, 1300, -60), (2000, 2800, -60),
                                                     (2000, F2 + 1300, -60))]
if (e, s) != (["Brick"] * 3, ["Wood", "Wood", "Brick"]):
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
# None: no facade, the bare faces plain
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
send('click DropDownList "fp_design_mode"', "wait_log 3000 fp_design_mode open", "frames 3",
     'click Text "fp_design_mode: Exterior"', "frames 5", 'click Button "Facade"', "frames 5",
     'click Button "None*"', "frames 5")
got = dump()
none = (sorted(w[:2] + (("-",) if w[5] == "0" else (w[2],)) + w[3:] for w in want[0]),
        [(0, "-"), (F2, "-")])
if got != none:
    fail("None: %s" % (got,))
print("ok: None: no facade, the bare faces plain", flush=True)
# [FP_TOOLBAR_BY_MODE] Floor 2 current in Floor, Object in Exterior: the
# ground floor current; Voxels picked in Floor 2, then Exterior: the same
def mode(name, *after):
    send('click DropDownList "fp_design_mode"', "wait_log 3000 fp_design_mode open",
         "frames 3", 'click Text "fp_design_mode: %s*"' % name,
         "wait_log 5000 fp design mode: " + name.lower(), "frames 3", *after)
mode("Floor")
send('click Button "Ground floor"', "frames 3", 'click Button "Building: Floor 2*"',
     "frames 3", 'click Button "Floor 2"', "frames 3")
for pick in ((), ('click Button "Voxels (K)"', "frames 3")):
    send(*pick)
    m = len(text())
    mode("Exterior", *(() if pick else ('click Button "Object (O)"', "frames 3")))
    wait_new("Exterior: to the ground floor Ground floor", m)
    m = len(text())
    mode("Floor")
    wait_new("Exterior left: back to Floor 2", m)
# A second floor at y 0 current: Object keeps it, and Floor keeps it
step("fp_facade: ground2", "event fp_facade ground2")
m = len(text())
mode("Exterior", 'click Button "Object (O)"', "frames 3")
mode("Floor")
step("fp_view", "event fp_view g2")
if re.search("Exterior: to the ground|Exterior left: back", text()[m:]):
    fail("Ground 2 current: switched away")
print("ok: Exterior's Object and Voxels on the ground floor", flush=True)
# A single-floor building: no band
if step(r"fp_facade: solo (\S*)", "event fp_facade solo").group(1):
    fail("solo: " + text()[-300:])
dump()
if [b for b in bands if b[1] != "slab" or "-20" in b[2].split(",")]:
    fail("single-floor bands: %s" % (bands,))
print("ok: the floor above in a group of its own: no band", flush=True)
send("quit")
PY
wait "$cli" || fail "the client ($t/f.log)"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{outside,east,south}.png"
echo "PASS: a building's facade set once: both floors' outside faces in it, a wall's own kept; undo, export and import"
