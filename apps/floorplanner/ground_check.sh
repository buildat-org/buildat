#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-08)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/ground.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pick.lua extensions/physical_sky/PhysicalSky.glsl
# [FP_GROUND_LEVELS] Ground levels round a building. A local plan gl
# (event fp_ground make): a 10 x 6 m house on a hillside (its ground -600
# at -X, 1400 at +X), a 4 x 4 m cellar 20 m east (its floor at -2700,
# its ground 0), an L with a shed in its notch, a garage of four walls
# and no room, slopes beyond +X 10, -X -5, +Z 2, -Z -3 %:
#   1. M.ground_y at points as the formula (bilinear in a box, the slopes
#      past it, blended by 1/(d^2 + 300^2)); the house's corners as typed;
#      no step across the shed's box in the L; the walker on the lawn as
#      drawn (M.ground_at) between the buildings, in the cellar and the
#      garage on their floors;
#   2. the foundation's depth per wall (50 mm under the lawn as drawn:
#      none on the high side and the cellar), the 3D ground's triangles
#      none in the footprints, the garage's too;
#   3. the Ground panel's labels from north rounded to an axis (0 and
#      100 deg);
#   4. Exterior's Object in 3D put on the slope, and at a shallow angle:
#      its offset the lawn's as drawn;
#   4b. [FP_FACADE_DROP] the house's -X wall Red with a door, its
#      foundation Blue: the Ground panel's Foundation top 300: the house's
#      outer walls' outside faces and their foundation's top at -300 as
#      built (the depths kept), Red under the door and along the wall, the
#      Blue foundation under it; 0: none, the foundation under the door; a
#      second floor at the house's level holding 500: taken, the panel's
#      300 clearing it in one undo step; undone (Ctrl+Z) to 300;
#   5. a corner's edit undone (Ctrl+Z); exported, imported as gl2: the
#      same ground (the drop 300 too);
#   6. ten more buildings: the mesh made again (under 150 ms; ~45 ms
#      measured, load doubles it) and at a camera step (from its tiles,
#      under 50 ms; ~4-16 ms).
#   7. [FP_TREELINE_SLOPE] the sky's treeline's foot in 8 directions the
#      ground's at the disc's edge; from 1.6 m up, looking up and down the
#      +X slope, no sky-coloured row between the lawn and the trees.
# Shots (KEEP_TMP=1 keeps them): door_flat.png and door_drop.png (the -X
# wall's door with the drop 0 and 300, lit; *_corner.png closer), hill.png (the house and the slope beyond,
# lit), cellar.png (the cellar from above: no lawn in it), ell.png, many.png,
# uphill.png and downhill.png (the treeline from a low camera).
#   apps/floorplanner/ground_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
# the layouts window has no Foundation row (it is in the Ground panel)
! grep -q '"Foundation' "$here/apps/floorplanner/main/client_lua/editor.lua" ||
	fail "a Foundation row in editor.lua's layouts window"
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


# The surface as the design says it (and ground.lua chose: 1/(d^2 + 300^2))
SITES = [((0, 0, 10000, 6000), (-600, 1400, 1400, -600)),
         ((20000, 0, 24000, 4000), (0, 0, 0, 0)),
         ((40000, 20000, 50000, 30000), (0, 1000, 1000, 0)),
         ((46000, 26000, 49000, 29000), (300, 300, 300, 300)),
         ((60000, 0, 64000, 4000), (-400, -400, -400, -400))]
SL = (0.10, -0.05, 0.02, -0.03)
def site_y(s, x, z):
    (x0, z0, x1, z1), c = s
    cx, cz = max(x0, min(x1, x)), max(z0, min(z1, z))
    u, v = (cx - x0) / (x1 - x0), (cz - z0) / (z1 - z0)
    y = (c[0] * (1 - u) + c[1] * u) * (1 - v) + (c[3] * (1 - u) + c[2] * u) * v
    y += (x - x1) * SL[0] if x > x1 else (x0 - x) * SL[1] if x < x0 else 0
    y += (z - z1) * SL[2] if z > z1 else (z0 - z) * SL[3] if z < z0 else 0
    return y, (x - cx) ** 2 + (z - cz) ** 2
def gy(x, z):
    ws, wy = 0, 0
    for s in SITES:
        y, d2 = site_y(s, x, z)
        ws, wy = ws + 1 / (d2 + 9e4), wy + y / (d2 + 9e4)
    return wy / ws
POINTS = [(5000, 3000), (-3000, 3000), (12000, 8000), (16000, 2000), (22000, 2000),
          (5000, 20000), (47500, 27500)]
def mesh(pts):
    r = step(r"fp_ground: mesh y ([^\n]*)", "event fp_ground mesh " +
             " ".join("%d %d" % q for q in pts))
    return [int(v) for v in r.group(1).split()]
def ys(pts=POINTS):
    r = step(r"fp_ground: y ([^\n]*)", "event fp_ground y " +
             " ".join("%d %d" % p for p in pts))
    return [int(v) for v in r.group(1).split()]
def dump():
    r = step(r"fp_ground: found ([^\n]*?) tris (\d+) objects ?([^\n]*?) mats",
             "sync 5000", "frames 5", "event fp_ground")
    found = dict((k, int(v)) for k, v in (s.split("=") for s in r.group(1).split("; ") if s))
    objs = [tuple(int(v) for v in o.split(",")) for o in r.group(3).split()]
    return found, int(r.group(2)), objs
def inside(*rects):
    r = step(r"fp_ground: in ([^\n]*)", "event fp_ground in " +
             " ".join("%d %d %d %d" % q for q in rects))
    return [int(v) for v in r.group(1).split()]
def click(a):
    send("mouse_pos %d %d" % a, "frames 3", "mouse_down left", "frames 2",
         "mouse_up left", "frames 3")

step("Entered the plan gl", "wait_log 60000 Entered the plan gl", secs=120)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
if step(r"fp_ground: made (\S*)", "event fp_ground make").group(1):
    fail("the fixture: " + text()[-300:])
cam(30000, 30000, -40000, 0, 35)
dump()

# 1. the surface
got = ys()
want = [round(gy(*p)) for p in POINTS]
if any(abs(a - b) > 1 for a, b in zip(got, want)):
    fail("M.ground_y at %s: %s, not %s" % (POINTS, got, want))
edge = ys([(45990, 27500), (46010, 27500), (47500, 25990), (47500, 26010)])
if abs(edge[0] - edge[1]) > 3 or abs(edge[2] - edge[3]) > 3:
    fail("a step at the shed's box in the L: %s" % edge)
# the house's own corners and middle as typed (bilinear), the cellar 10 m off
own = ys([(0, 0), (10000, 0), (10000, 6000), (0, 6000), (5000, 3000)])
if any(abs(a - b) > 10 for a, b in zip(own, [-600, 1400, 1400, -600, 400])):
    fail("the house's own corners and middle: %s, not -600 1400 1400 -600 400" % own)
print("ok: the house's own corners and middle as typed: %s" % own, flush=True)
# The walker outside on the lawn as drawn: between the house and the cellar
# (10 m, levels ~1 m apart), the cellar and the L (16 m), the L and the
# garage, past the garage; in the cellar and the garage on their floors
OUT = [(15000, 2000), (32000, 10000), (55000, 2000), (30000, 2000), (66000, 2000)]
r = step(r"fp_ground: walk ([^\n]*)", "event fp_ground walk 22000 2000 62000 2000 " +
         " ".join("%d %d" % q for q in OUT))
wk = [int(v) for v in r.group(1).split()]
lawn = mesh(OUT)
if wk != [-2700, 0] + lawn:
    fail("the walker's ground: %s, not -2700 0 %s" % (wk, lawn))
print("ok: M.ground_y %s as the formula, no step across the shed's box in the L "
      "(%s); the walker on the lawn as drawn %s, in the cellar and the room-less "
      "garage on their floors" % (got, edge, lawn), flush=True)

# 2. the foundation and the hole
found, tris, objs = dump()
lo, hi, south = found.get("0,6000-0,0"), found.get("10000,0-10000,6000"), \
    found.get("0,0-10000,0")
cel = [found.get(k) for k in ("0,0-4000,0", "4000,0-4000,4000", "4000,4000-0,4000",
                              "0,4000-0,0")]
gar = [found.get(k) for k in ("60000,0-64000,0", "64000,0-64000,4000",
                              "64000,4000-60000,4000", "60000,4000-60000,0")]
# (a wall's depth as built: its 200 mm outline's edges every ~1 m, 50 mm
# under the lawn as drawn where that is under its floor at 0)
def depth(ax, az, bx, bz):
    l = math.hypot(bx - ax, bz - az)
    ux, uz = (bx - ax) / l, (bz - az) / l
    c = [(ax - ux * 100 + uz * 100, az - uz * 100 - ux * 100),
         (bx + ux * 100 + uz * 100, bz + uz * 100 - ux * 100),
         (bx + ux * 100 - uz * 100, bz + uz * 100 + ux * 100),
         (ax - ux * 100 - uz * 100, az - uz * 100 + ux * 100)]
    pts = []
    for k in range(4):
        (px, pz), (qx, qz) = c[k], c[(k + 1) % 4]
        n = max(1, math.ceil(math.hypot(qx - px, qz - pz) / 1000))
        for j in range(n + 1):
            pts.append((round(px + (qx - px) * j / n), round(pz + (qz - pz) * j / n)))
    return max(-g + 50 if g < 0 else 0 for g in mesh(pts))
want_d = [depth(0, 6000, 0, 0), depth(0, 0, 10000, 0)] + \
    [depth(*w) for w in ((60000, 0, 64000, 0), (64000, 0, 64000, 4000),
                         (64000, 4000, 60000, 4000), (60000, 4000, 60000, 0))]
if lo is None or hi != 0 or south is None or cel != [0, 0, 0, 0] or None in gar or \
        any(abs(a - b) > 3 for a, b in zip([lo, south] + gar, want_d)):
    fail("the foundation's depth by wall: %s" % (found,))
# (inside the walls: the house, the cellar, the L's two arms, the shed, the
# garage; one outside)
ins = inside((150, 150, 9850, 5850), (20150, 150, 23850, 3850),
             (40150, 20150, 49850, 24850), (40150, 20150, 44850, 29850),
             (46150, 26150, 48850, 28850), (60150, 150, 63850, 3850),
             (11000, 0, 19000, 6000))
if ins[:6] != [0] * 6 or ins[6] == 0:
    fail("the ground's triangles in the footprints and outside: %s" % ins)
print("ok: the foundation 50 mm under the ground: %d deep on the low side, none on "
      "the high side and the cellar, the garage's %s; %d ground triangles, none in a "
      "footprint, the room-less garage's too" % (lo, gar, tris), flush=True)

# 3. the panel's labels
step("fp design mode: exterior", 'click DropDownList "fp_design_mode"',
     "wait_log 3000 fp_design_mode open", "frames 3", 'click Text "fp_design_mode: Exterior"')
step("fp_ground: panel SW SE NE NW E W N S", 'click Button "Ground"', "frames 5")
step("fp_ground: panel SE NE NW SW N S W E", "event fp_ground set north 100", "frames 10")
step("fp_ground: panel SW SE NE NW E W N S", "event fp_ground set north 0", "frames 10")
print("ok: the Ground panel's corners and sides turn with north", flush=True)
def mats():
    return sorted(step(r"fp_ground: found [^\n]* mats ([\d ]*)", "sync 5000", "frames 5",
                       "event fp_ground").group(1).split())
def label(c, want):
    r = step(r"fp_ground: foundation ([^\n]*)", c, "frames 5").group(1)
    if r != want:
        fail("the Foundation label %r, not %r" % (r, want))
PAL = "'white drywall' #3"
m0 = mats()
if set(m0) != {"0"}:
    fail("the foundations' materials before: %s" % m0)
label('click Button "Foundation: the palette entry"', PAL)
shot("panel")
# (the current building's; the others' stay none)
m1 = mats()
if m1 != m0[1:] + ["3"]:
    fail("the foundation set from the Ground panel: %s" % m1)
label('click Button "Foundation: none"', "none")
if mats() != m0:
    fail("the foundation set to none: %s" % mats())
ctrl("z")
if mats() != m1:
    fail("none undone: %s" % mats())
ctrl("z")
if mats() != m0:
    fail("the foundation undone: %s" % mats())
# a second floor at the same lowest Y: both foundations in it, one undo
step("fp_ground: made", "event fp_ground twin")
m2 = mats()
if m2 != m0 + ["0"]:
    fail("the twin floor's foundation: %s" % m2)
label('click Button "Foundation: the palette entry"', PAL)
if mats() != m0[1:] + ["3", "3"]:
    fail("the foundation on both lowest floors: %s" % mats())
ctrl("z")
if mats() != m2:
    fail("both undone in one: %s" % mats())
ctrl("z")
if mats() != m0:
    fail("the twin floor undone: %s" % mats())
print("ok: the foundation from the Ground panel (#3, none, both of two lowest floors "
      "in one undo), its label", flush=True)
# [FP_SETTINGS_TO_MODES] Exterior's Site over the palette: its North deg
# typed 100 sets the plan's north as the event did
send('click Button "Site"', "frames 5")
shot("site")
step("fp_ground: panel SE NE NW SW N S W E", 'click LineEdit "0" 200 150', "frames 3",
     "keypress End", "keydown shift", "keypress Home", "keyup shift", "text 100",
     "keypress Return", "frames 10")
step("fp_ground: panel SW SE NE NW E W N S", "event fp_ground set north 0", "frames 10")
# Viewing (a reader's rights): North deg not a field; Daylight
# Temporary and a time typed: this client's own, the plan's minute kept
send('click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Viewing"', "frames 5")
def site(tag):
    return step(r"fp elec site %s: ([^\n]*)" % tag, "event fp_elec site " + tag).group(1)
before = site("v0")
# (North deg there is text, no field: a click on it would fail the drive)
dl = step(r"(dropdown_\d+) open", 'click DropDownList "*" 230 213').group(1)
send('click Text "%s: Temporary"' % dl, "frames 5")
shot("site_viewing")
send('click LineEdit "12:00"', "frames 3", "keypress End", "keydown shift",
     "keypress Home", "keyup shift", "text 22:00", "keypress Return", "sync 5000", "frames 5")
after = site("v1")
pm = re.search(r"minute (\d+)", before).group(1)
if not before.startswith("north 0 ") or after != "north 0 minute %s temp 1320" % pm:
    fail("viewing's Site: %s, then %s" % (before, after))
dl = step(r"(dropdown_\d+) open", 'click DropDownList "*" 230 213').group(1)
send('click Text "%s: Saved"' % dl, "frames 5")
send('click Button "Site"', "frames 5")
step("Privileges:", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
print("ok: Exterior's Site's North deg sets the plan's north (the Ground panel's "
      "labels follow); viewing it has no field, Daylight Temporary this client's "
      "own: %s" % after, flush=True)

# 4. objects on the slope: north of the house, then at a shallow angle
# south of it (10 m off, the eye 1.6 m up)
cam(5000, 4000, -6000, 0, 25)
send('click Button "Object (O)"', "frames 5")
click(px((5000, round(gy(5000, 9000)), 9000))[0])
objs = dump()[2]
if len(objs) != 1:
    fail("placed: %s" % (objs,))
x, z, off = objs[0]
if abs(x - 5000) > 300 or abs(z - 9000) > 300 or abs(off - mesh([(x, z)])[0]) > 2:
    fail("the object at %d,%d offset %d, not the lawn's %d" % (x, z, off, mesh([(x, z)])[0]))
ey = gy(5000, -2000) + 1600
cam(5000, ey, -2000, 180, math.degrees(math.atan((ey - gy(5000, -12000)) / 10000)))
a = px((5000, round(gy(5000, -12000)), -12000))[0]
click(a)
click(a)
objs = dump()[2]
far = [o for o in objs if o[1] < -5000]
if len(objs) != 2 or len(far) != 1 or abs(far[0][0] - 5000) > 500 or \
        abs(far[0][1] + 12000) > 500 or abs(far[0][2] - mesh([far[0][:2]])[0]) > 2:
    fail("at a shallow angle: %s" % (objs,))
print("ok: Exterior's Object on the slope at %d,%d offset %d, and at a shallow "
      "angle at %d,%d offset %d: the lawn's as drawn" % ((x, z, off) + far[0]), flush=True)
# inside the hillside house (its floor at 0, the hidden ground there ~400):
# on its floor
cam(5000, 12000, -4000, 0, 60)
a = px((5000, 0, 3000))[0]
click(a)
click(a)
objs = dump()[2]
inn = [o for o in objs if 0 < o[0] < 10000 and 0 < o[1] < 6000]
if len(objs) != 3 or len(inn) != 1 or abs(inn[0][0] - 5000) > 500 or \
        abs(inn[0][1] - 3000) > 500 or inn[0][2] != 0:
    fail("in the house: %s" % (objs,))
print("ok: Exterior's Object in the house at %d,%d offset %d: its floor" % inn[0],
      flush=True)

# 4b. [FP_FACADE_DROP] the house's -X wall Red with a door at z 3000, its
# foundation Blue; the Ground panel's Foundation top 300: the outer walls'
# outside faces and their foundation's top at -300 (the build's), drawn
# Red under the door and Blue (the foundation) under that; 0 back to the
# floor's; a second floor at the house's level holding 500 (as an MCP
# edit could): the panel's 300 goes on the house and clears the other's in
# one undo step; undone back to 300
def drops():
    r = step(r"fp_ground: found [^\n]* drops ([^\n]*?) tops ([^\n]*)", "sync 5000",
             "frames 5", "event fp_ground")
    return r.group(1), r.group(2)
def colours_at_door(name):
    cam(-12000, 200, 3000, 90, 0)
    shot(name)
    im = Image.open("%s/%s.png" % (t, name)).convert("RGB")
    out = []
    for q in px((-110, -150, 3000), (-110, -150, 2100), (-110, -450, 3000),
                (-110, 1000, 2100)):
        r, g, b = im.getpixel(q)
        print("  %s at %s: %s" % (name, q, (r, g, b)), flush=True)
        out.append("Red" if r > 40 and r > 1.8 * g and r > 1.8 * b else
                   "Blue" if b > 40 and b > 1.4 * r and b > g else "other")
    # (to look at: the door and the -X-Z corner closer, from higher up)
    cam(-6000, 1600, -1500, 63, 13)
    shot(name + "_corner")
    return out
def field(old, new):
    step("fp_ground: drop %s" % new, 'click LineEdit "%s" 985 580' % old, "frames 3",
         "keypress End", "keydown shift", "keypress Home", "keyup shift",
         "text %s" % new, "keypress Return", "frames 10")
from PIL import Image
step("fp_ground: made", "event fp_ground door")
send('click Button "Ground"', "frames 5")
found0, d0, col = dump()[0], drops(), colours_at_door("door_flat")
if d0 != ("", "") or col != ["Blue", "Blue", "Blue", "Red"]:
    fail("before: drops %s; under the door, along, under the facade, the wall %s"
         % (d0, col))
HOUSE = ("0,0-10000,0", "0,6000-0,0", "10000,0-10000,6000", "10000,6000-0,6000")
TWIN = ("1000,1000-2000,1000", "2000,1000-2000,2000", "2000,2000-1000,2000",
        "1000,2000-1000,1000")
def want_drops(mm, walls=HOUSE):
    w = "; ".join("%s=-%d" % (k, mm) for k in sorted(walls))
    return (w, w)
field(0, 300)
shot("drop_panel")
if drops() != want_drops(300) or dump()[0] != found0:
    fail("Foundation top 300: drops and tops %s, depths %s (before %s)"
         % (drops(), dump()[0], found0))
col = colours_at_door("door_drop")
if col != ["Red", "Red", "Blue", "Red"]:
    fail("under the door, along, under the facade, the wall: %s" % col)
field(300, 0)
if drops() != ("", "") or dump()[0] != found0:
    fail("Foundation top 0: %s, depths %s" % (drops(), dump()[0]))
step("fp_ground: made", "event fp_ground twin 500")
if drops() != want_drops(500, HOUSE + TWIN):
    fail("the twin floor's 500: %s" % (drops(),))
field(500, 300)
if drops() != want_drops(300, HOUSE + TWIN):
    fail("300 over the twin's 500: %s" % (drops(),))
ctrl("z")
if drops() != want_drops(500, HOUSE + TWIN):
    fail("300 over the twin's undone in one: %s" % (drops(),))
ctrl("z")
ctrl("z")
if drops() != want_drops(300):
    fail("the twin and 0 undone: %s" % (drops(),))
print("ok: Foundation top 300 from the Ground panel: the house's outer walls' faces "
      "and foundation top at -300 (the depths kept), Red under the door and along "
      "the wall, the Blue foundation under it; 0 none; a twin floor's 500 taken, the "
      "panel's 300 clearing it in one undo step; undone", flush=True)

# 5. undo, export and import
send("event fp_ground set ground_nn 0", "sync 5000", "frames 5")
if ys()[0] == want[0]:
    fail("a corner's edit: no change")
ctrl("z")
send("sync 5000", "frames 5")
if ys() != got:
    fail("a corner's edit undone: %s" % ys())
d = dump()
before = (ys(), d[0], d[2], drops())
if before[3] != want_drops(300):
    fail("the drop before the export: %s" % (before[3],))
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
after = (ys(), d[0], d[2], drops())
if after != before:
    fail("imported: %s, not %s" % (after, before))
print("ok: undone; exported and imported as gl2: the same ground", flush=True)

# shots, lit
cam(-14000, 5000, -10000, 50, 12)
shot("hill")
cam(22000, 9000, -5000, 0, 55)
shot("cellar")
cam(52000, 12000, 8000, 315, 35)
shot("ell")

# 7. [FP_TREELINE_SLOPE] the treeline's foot by direction, the ground's at
# the disc's edge (200 m round the camera's 10 m cell), and from a low
# camera up and down the 10 % slope (+X) no sky between lawn and trees
CX, CZ = 30000, -100000
cy = round(gy(CX, CZ)) + 1600
cam(CX, cy, CZ, 90, 0)
feet = [int(v) for v in step(r"fp_ground: feet ([^\n]*)", "event fp_ground feet").group(1).split()]
wf = [round(gy(CX + 200000 * math.cos(-math.pi + i * math.pi / 4),
               CZ + 200000 * math.sin(-math.pi + i * math.pi / 4))) for i in range(8)]
if len(feet) != 8 or any(abs(a - b) > 20 for a, b in zip(feet, wf)):
    fail("the treeline's feet: %s, not %s" % (feet, wf))
print("ok: the treeline's feet by direction %s (-X first, toward +Z): the ground's "
      "at the disc's edge" % feet, flush=True)
for name, yaw, i in (("uphill", 90, 4), ("downhill", 270, 0)):
    cam(CX, cy, CZ, yaw, 0)
    shot(name)
    im = Image.open("%s/%s.png" % (t, name)).convert("RGB")
    W_, H_ = im.size
    # The trees' colour: the forest's body 3 m over its foot, 200 m ahead
    fx, fy = px((CX + (200000 if i == 4 else -200000), feet[i] + 3000, CZ))[0]
    tree = im.getpixel((fx, fy))
    def near(c):
        return sum(abs(a - b) for a, b in zip(c, tree)) < 60
    # (columns clear of the panels) up from the bottom over the green lawn
    # to the first row near the trees' colour; the three rows past the
    # lawn must be: a sky or haze row between fails
    for x in (fx - 100, fx, fx + 100):
        col = [im.getpixel((x, y)) for y in range(H_)]
        y = H_ * 3 // 5  # (over the hints at the bottom)
        while y > 0 and not near(col[y]) and col[y][1] > max(col[y][0], col[y][2]) + 15:
            y -= 1
        for y2 in range(y - 2, y + 1):
            if y < 150 or not near(col[y2]):
                fail("%s: row %d over the lawn in column %d %s, not the trees' %s"
                     % (name, y2, x, col[y2], tree))
print("ok: from 1.6 m up the slope and down it, no sky-coloured row between the "
      "lawn and the trees", flush=True)

# 6. ten more buildings: the mesh made again, then a camera step's
cam(120000, 20000, -30000, 0, 30)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
m = len(text())
send("event fp_ground many")
r = wait_new(r"fp_ground: mesh ([\d.]+) ms tris (\d+) tiles made [1-9]", m, secs=20)
full = float(r.group(1))
m = len(text())
cam(135000, 20000, -30000, 0, 30)
r2 = wait_new(r"fp_ground: mesh ([\d.]+) ms tris (\d+) tiles made \d+", m)
print("ok: with 15 buildings the mesh %.1f ms (%s triangles), a camera step's %.1f ms (its new edge tiles)" %
      (full, r.group(2), float(r2.group(1))), flush=True)
if full > 150 or float(r2.group(1)) > 50:
    fail("the mesh's time")
shot("many")
send("quit")
PY
wait "$cli" || fail "the client ($t/f.log)"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{door_flat,door_drop,door_flat_corner,door_drop_corner,drop_panel,hill,cellar,ell,uphill,downhill,many,panel,site,site_viewing}.png"
echo "PASS: ground levels: the surface, the foundation, the hole, the panel's labels, an object on the slope, the facade down to the foundation's top; undo, export and import"
