#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-08)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/ground.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pick.lua
# [FP_GROUND_LEVELS] Ground levels round a building. A local plan gl
# (event fp_ground make): a 10 x 6 m house on a hillside (its ground -600
# at -X, 1400 at +X), a 4 x 4 m cellar 20 m east (its floor at -2700,
# its ground 0), slopes beyond +X 10, -X -5, +Z 2, -Z -3 %:
#   1. M.ground_y inside the house, past a side, past a corner, between
#      the buildings and in the cellar as the formula (bilinear in a box,
#      the slopes past it, 1/d^2 between); the walker's ground in the
#      cellar its floor;
#   2. the foundation's depth per wall (the low side ~600, the high side
#      none, the cellar none), the 3D ground's triangles none in a
#      footprint;
#   3. the Ground panel's labels from north rounded to an axis (0 and
#      100 deg);
#   4. Exterior's Object in 3D put on the slope: its offset the ground's;
#   5. a corner's edit undone (Ctrl+Z); exported, imported as gl2: the
#      same ground.
# Shots (KEEP_TMP=1 keeps them): hill.png (the house and the slope beyond,
# lit), cellar.png (the cellar from above: no lawn in it).
#   apps/floorplanner/ground_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_ground; t=$CHECK_TMP
mkfifo "$t/f"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=gl timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - > "$t/f.log" 2>&1 < "$t/f" &
cli=$!; CHECK_PIDS+=($cli)
python3 -I - "$t/f.log" "$t/f" "$t" <<'PY' || fail "the drive ($t/f.log)"
import math, os, re, shutil, sys, time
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

# The surface as the design says it
SITES = [((0, 0, 10000, 6000), (-600, 1400, 1400, -600)),
         ((20000, 0, 24000, 4000), (0, 0, 0, 0))]
SL = (0.10, -0.05, 0.02, -0.03)
def site_y(s, x, z):
    (x0, z0, x1, z1), c = s
    cx, cz = max(x0, min(x1, x)), max(z0, min(z1, z))
    u, v = (cx - x0) / (x1 - x0), (cz - z0) / (z1 - z0)
    y = (c[0] * (1 - u) + c[1] * u) * (1 - v) + (c[3] * (1 - u) + c[2] * u) * v
    y += (x - x1) * SL[0] if x > x1 else (x0 - x) * SL[1] if x < x0 else 0
    y += (z - z1) * SL[2] if z > z1 else (z0 - z) * SL[3] if z < z0 else 0
    return y, math.hypot(x - cx, z - cz)
def gy(x, z):
    ins, ws, wy = None, 0, 0
    for s in SITES:
        y, d = site_y(s, x, z)
        if d <= 0:
            ins = y if ins is None else min(ins, y)
        else:
            ws, wy = ws + 1 / d ** 2, wy + y / d ** 2
    return ins if ins is not None else wy / ws
POINTS = [(5000, 3000), (-3000, 3000), (12000, 8000), (16000, 2000), (22000, 2000),
          (5000, 20000)]
def ys():
    r = step(r"fp_ground: y ([^\n]*)", "event fp_ground y " +
             " ".join("%d %d" % p for p in POINTS))
    return [int(v) for v in r.group(1).split()]
def dump():
    r = step(r"fp_ground: found ([^\n]*?) tris (\d+) in (\d+) objects ?([^\n]*)",
             "sync 5000", "frames 5", "event fp_ground")
    found = dict((k, int(v)) for k, v in (s.split("=") for s in r.group(1).split("; ") if s))
    objs = [tuple(int(v) for v in o.split(",")) for o in r.group(4).split()]
    return found, int(r.group(2)), int(r.group(3)), objs

step("Entered the plan gl", "wait_log 60000 Entered the plan gl", secs=120)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
if step(r"fp_ground: made (\S*)", "event fp_ground make").group(1):
    fail("the fixture: " + text()[-300:])
cam(-15000, 6000, -12000, 45, 15)
dump()

# 1. the surface
got = ys()
want = [round(gy(*p)) for p in POINTS]
if any(abs(a - b) > 1 for a, b in zip(got, want)):
    fail("M.ground_y at %s: %s, not %s" % (POINTS, got, want))
r = step(r"fp_ground: walk (-?\d+) (-?\d+)", "event fp_ground walk 22000 2000 30000 2000")
if (int(r.group(1)), int(r.group(2))) != (-2700, round(gy(30000, 2000))):
    fail("the walker's ground: %s" % (r.groups(),))
print("ok: M.ground_y %s as the formula; the walker in the cellar on its floor" % got,
      flush=True)

# 2. the foundation and the hole
found, tris, inside, objs = dump()
lo, hi, south = found.get("0,6000-0,0"), found.get("10000,0-10000,6000"), \
    found.get("0,0-10000,0")
cel = [found.get(k) for k in ("0,0-4000,0", "4000,0-4000,4000", "4000,4000-0,4000",
                              "0,4000-0,0")]
if lo is None or not 600 <= lo <= 620 or hi != 0 or south is None or \
        not 600 <= south <= 620 or cel != [0, 0, 0, 0]:
    fail("the foundation's depth by wall: %s" % (found,))
if tris < 1000 or inside != 0:
    fail("the ground: %d triangles, %d in a footprint" % (tris, inside))
print("ok: the foundation 600 deep on the low side, none on the high side and "
      "the cellar; %d ground triangles, none in a footprint" % tris, flush=True)

# 3. the panel's labels
step("fp design mode: exterior", 'click DropDownList "fp_design_mode"',
     "wait_log 3000 fp_design_mode open", "frames 3", 'click Text "fp_design_mode: Exterior"')
step("fp_ground: panel SW SE NE NW E W N S", 'click Button "Ground"', "frames 5")
step("fp_ground: panel SE NE NW SW N S W E", "event fp_ground set north 100", "frames 10")
step("fp_ground: panel SW SE NE NW E W N S", "event fp_ground set north 0", "frames 10")
print("ok: the Ground panel's corners and sides turn with north", flush=True)

# 4. an object on the slope, north of the house
cam(5000, 4000, -6000, 0, 25)
send('click Button "Object (O)"', "frames 5")
a = px((5000, round(gy(5000, 9000)), 9000))[0]
m = len(text())
send("mouse_pos %d %d" % a, "frames 3", "mouse_down left", "frames 2",
     "mouse_up left", "frames 3")
objs = dump()[3]
if len(objs) != 1:
    fail("placed: %s" % (objs,))
x, z, off = objs[0]
if abs(x - 5000) > 300 or abs(z - 9000) > 300 or abs(off - round(gy(x, z))) > 2:
    fail("the object at %d,%d offset %d, not the ground's %d" % (x, z, off, gy(x, z)))
print("ok: Exterior's Object on the slope at %d,%d, offset %d: the ground's" % (x, z, off),
      flush=True)

# 5. undo, export and import
send("event fp_ground set ground_nn 0", "sync 5000", "frames 5")
if ys()[0] == want[0]:
    fail("a corner's edit: no change")
ctrl("z")
send("sync 5000", "frames 5")
if ys() != got:
    fail("a corner's edit undone: %s" % ys())
d = dump()
before = (ys(), d[0], d[2], d[3])
m = step(r"fp notice: \w+: Exported to ([^\n]*\.fpplan)", 'click Button "Menu (Esc)"',
         "frames 3", 'click Button "Export this plan"')
shutil.copy(m.group(1), os.path.dirname(m.group(1)) + "/gl2.fpplan")
step("Entered the plan gl2", 'click Button "Menu (Esc)"', "frames 3",
     'click Button "Other plan..."', "wait_log 10000 Plans:", "frames 3",
     'click Button "Import a plan..."', "frames 3", 'click Button "Choose a file..."',
     "wait_log 5000 The file picker at", "frames 3", 'click Button "gl2.fpplan"',
     "frames 3", 'click Button "Import"', secs=30)
send("frames 10")
d = dump()
after = (ys(), d[0], d[2], d[3])
if after != before:
    fail("imported: %s, not %s" % (after, before))
print("ok: undone; exported and imported as gl2: the same ground", flush=True)

# shots, lit
cam(-14000, 5000, -10000, 50, 12)
shot("hill")
cam(22000, 9000, -5000, 0, 55)
shot("cellar")
send("quit")
PY
wait "$cli" || fail "the client ($t/f.log)"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{hill,cellar}.png"
echo "PASS: ground levels: the surface, the foundation, the hole, the panel's labels, an object on the slope; undo, export and import"
