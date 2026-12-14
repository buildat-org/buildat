#!/bin/bash
# tier: full
# cost: ~30 s (2026-12-11)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/rebuild.lua
# [FP_WINDOWS_FI] Finnish windows: a local plan pw (event fp_door
# windows): a 300 mm wall, no rooms (so the room side is the side the
# sashes swing to, +Z), a casement (trims Blue to +Z and Green to -Z,
# flashing Yellow, inset 40) open 45
# degrees and a fixed window (Red, the defaults). In 3D, unlit, from each
# face: the casings on four sides in the room side's trim colour,
# the outer boards and the flashing outside, at points the client
# projects.
# Then the same with a room on -Z: the sashes swing into it.
# Then more casements at z 20000, shut: no slit beside a sash.
# Shots (KEEP_TMP=1 keeps them): {case,fixed}_{in,out}{,_angle}.png, room_angle.png, slit_*.png
#   apps/floorplanner/window_fi_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_window_fi; t=$CHECK_TMP
mkfifo "$t/f"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pw timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - > "$t/f.log" 2>&1 < "$t/f" &
cli=$!; CHECK_PIDS+=($cli)
python3 -I - "$t/f.log" "$t/f" "$t" <<'PY' || fail "the drive ($t/f.log)"
import math, re, sys, time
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
    if max(c) - min(c) < 25:
        return "Grey"
    if r > g + 60 and r > b + 60:
        return "Red"
    if b > r + 60 and b > g + 40:
        return "Blue"
    if g > r + 50 and g > b + 50:
        return "Green"
    if r > b + 80 and g > b + 80:
        return "Yellow"
    return "?%02x%02x%02x" % c

step("Entered the plan pw", "wait_log 60000 Entered the plan pw", secs=120)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
if step(r"fp_door: made (\S*)", "event fp_door windows").group(1):
    fail("the fixture: " + text()[-300:])
step("fp_door: unlit", "sync 5000", "event fp_door unlit")
# Each window (x) from each face (z sign), head on and from the side;
# the points: a side and the bottom casing (inside), an outer board and
# the flashing's drip, 30 past the wall (outside)
got = {}
for name, x in (("case", 1500), ("fixed", 4500)):
    for side, zs in (("in", 1), ("out", -1)):
        cam(x, 1400, zs * 4000, 0 if zs < 0 else 180, 0)
        if side == "in":
            pts = [(x - 529, 1400, zs * (150 + 6)), (x - 480, 880, zs * (150 + 6))]
        else:
            pts = [(x - 547, 1400, zs * (150 + 11)), (x, 888, zs * (150 + 32))]
        p = px(*pts)
        im = shot("%s_%s" % (name, side))
        got[name + " " + side] = [classify(im.getpixel(q)) for q in p]
        cam(x + zs * 1500, 1700, zs * 2500, (0 if zs < 0 else 180) + 30, 15)
        shot("%s_%s_angle" % (name, side))
want = {"case in": ["Blue", "Blue"], "case out": ["Green", "Yellow"],
        "fixed in": ["Red", "Red"], "fixed out": ["Red", "Red"]}
if got != want:
    fail("drawn: %s" % got)
print("ok: casings inside, boards and flashings outside: %s" % got, flush=True)
# [FP_WINDOWS_SASH] The same windows at z 10000 with a room on -Z: the
# sashes swing into the room (-Z), the room-less ones to +Z as before
if step(r"fp_door: made (\S*)", "event fp_door windows room").group(1):
    fail("the room fixture: " + text()[-300:])
d = step(r"fp_door: (window [^\n]*)", "sync 5000", "event fp_door dump").group(1)
sw = sorted(re.findall(r"z (-?\d+) room (-?\d+) swing (-?\d+)", d))
if sw != [("0", "1", "1")] * 2 + [("10000", "-1", "-1")] * 3 + [("10000", "-1", "1")]:
    fail("swing by room: %s" % d)
cam(1500 - 1000, 1500, 10000 - 1600, 30, 5)
shot("room_angle")
print("ok: casements open into the room: %s" % sw, flush=True)
d = step(r"fp_door: (window [^\n]*)", "event fp_door dump").group(1)
# [FP_WINDOWS_FRAME] Each sash part's plan (the inner sash's flange,
# body and glass; the outer sash, its glass and the blind) as the window
# opens 0 to 90 (the outer sash lagging): corners and edge midpoints in
# no frame box (aperture, lip), lining or casing, an inward sash's none
# out past the frame's outer face. Each leaf's drawn turn the window's
# open angle (the outer sash's lagging, at most 90)
def turn(a, lag):
    return a if not lag else max(0, min(a - lag, 90))
def rot(x, z, deg):
    c, s_ = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    return x * c + z * s_, -x * s_ + z * c
def poly(pt, a):
    name, x, zl, dr, sg, u0, u1, d0, d1, lag = pt
    a = turn(a, lag)
    out = []
    for u, dd in ((u0, d0), (u1, d0), (u1, d1), (u0, d1)):
        rx, rz = rot(dr * u, -sg * dd, -dr * sg * a)
        out.append((x + rx, zl + rz))
    return out
def outer_clear(d, n):
    ws = re.findall(r"plan \d+ (-?\d+) (-?\d+) (\d) (\d+) turns (\S*) jambs ((?:-?\d+,-?\d+,-?\d+,-?\d+ ?)+) parts ((?:[a-z]+,[-\d.,]+ ?)+)", d)
    if len(ws) != n:
        fail("not %d windows' sash plans: %s" % (n, d))
    for zi, zo, inward, op, turns, jambs, parts in ws:
        zi, zo, inward, op = int(zi), int(zo), inward == "1", int(op)
        zs = 1 if zi > zo else -1
        js = [[int(v) for v in j.split(",")] for j in jambs.split()]
        ps = [[v[0]] + [float(x) for x in v[1:]] for v in (p.split(",") for p in parts.split())]
        tu = [int(v) for v in turns.split(",")]
        lag = max(p[9] for p in ps)
        if tu[0] != op or any(v not in (op, turn(op, lag)) for v in tu):
            fail("turns %s for open %d" % (tu, op))
        for a in range(0, 91, 5):
            for p in ps:
                q = poly(p, a)
                for i in range(4):
                    for t_ in (0, 0.5):
                        x = q[i][0] + (q[(i + 1) % 4][0] - q[i][0]) * t_
                        z = q[i][1] + (q[(i + 1) % 4][1] - q[i][1]) * t_
                        if inward and (z - zo) * zs < -1 or any(
                                a_ + 1 < x < c - 1 and b + 1 < z < e - 1 for a_, b, c, e in js):
                            fail("%s at %d deg: %.0f,%.0f in the frame (jambs %s)" % (p[0], a, x, z, jambs))
    print("ok: %d windows' sashes clear of the frame 0-90 deg" % n, flush=True)
outer_clear(d, 6)
# [FP_WINDOWS_OUTER2] More at z 20000, shut: a casement inset 0 (its
# sash partly in the frame), a double casement, a narrow casement and
# one inset 40 (its sash wholly in front of the frame). Their outer
# sashes swept 0-90 clear of the jambs; and, apart from the exported
# jambs, no slit past a shut sash: seen head on from outside along the
# opening's side and head edges, in from the edge to the sash's lap,
# the frame (Red) and not the sky or the ground beyond
if step(r"fp_door: made (\S*)", "event fp_door windows extra").group(1):
    fail("the extra fixture: " + text()[-300:])
d = step(r"fp_door: (window [^\n]*)", "sync 5000", "event fp_door dump").group(1)
outer_clear(d, 10)
seen = []
for c, ww, inset in ((800, 1000, 0), (2300, 1200, 0), (3600, 600, 0), (5000, 1000, 40)):
    hw, lap = ww // 2, 10 + (12 if inset else 0)
    probes = [(c + s * x, 1400) for s in (-1, 1) for x in (hw - lap + 1, hw - lap // 2, hw - 1)]
    probes += [(c, 1900 - y) for y in (1, lap // 2, lap - 1)]
    for x, y in probes:
        cam(x, y, 20000 - 700, 0, 0)
        q = px((x, y, 20000))[0]
        k = classify(shot("slit_%d_%d" % (x, y)).getpixel(q))
        seen.append(k)
        if k != "Red":
            fail("seen through beside a shut sash at x %d y %d: %s" % (x, y, k))
print("ok: no slit beside the shut sashes: %d probes" % len(seen), flush=True)
# The fixed window picked by its casing, its frame and outer trim fields
# unfolded (panel.png); the panel taller than the window scrolled to its
# foot each time by the wheel over a label ([FP_PROPS_SCROLL])
cam(4500, 1400, 4000, 180, 0)
q = px((4500 - 529, 1400, 156))[0]
def foot(label):
    send('mouse_pos Text "%s"' % label, "frames 2", *["mouse_wheel -1\nframes 2"] * 20)
send("mouse_pos %d %d" % q, "frames 3", "mouse_down left", "frames 2", "mouse_up left",
     "frames 5")
foot("Gap 1 mm")
send('click Text "Frame and outer trim"', "frames 5")
shot("panel")
m = len(text())
foot("Part to paint*")
send('click Text "Outer trim mm"', "frames 3")
step("Wrote screenshot", "screenshot %s/panel2.png" % t)
if "Command sequence failed" in text()[m:]:
    fail("the window's frame and outer trim fields not shown")
print("ok: the frame and outer trim fields unfolded", flush=True)
send("quit")
PY
wait "$cli" || fail "the client ($t/f.log)"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{case,fixed}_{in,out}{,_angle}.png"
echo "PASS: Finnish windows: casings on four sides inside, boards and a flashing outside"
