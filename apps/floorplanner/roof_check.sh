#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-08)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/tool_roof.lua apps/floorplanner/main/client_lua/rebuild.lua
# [FP_ROOF_PARTS] Roof parts. A local plan ro (event fp_roof make): a
# T-shaped house under two 30 deg gable parts (A along X, B along Z into
# it), its building's facade Brick, roofs Tile; a box under a 15 deg shed
# high to +z; a flat (0 deg) gable. As the rebuild built them (event
# fp_roof):
#   1. each part's faces (a slope's top, underside and 4 edges; a gable's
#      4 end triangles in the facade, none when flat; a shed's 2 end
#      triangles and its high side's strip, both ways, in the facade; no
#      edge strip above its top surface by over 1 mm); the top's highest
#      point on the ridge (A's at z 3000, B's at x 5000) at the eaves plus
#      the rise plus the thickness, the shed's on its high side's overhang
#      (z 4500), the flat one's at the eaves plus the thickness;
#   2. in 3D, unlit: A's gable end Brick, its slope Tile;
#   3. Exterior's Roof tool in 2D: a drag draws a part (on the grid; its
#      gables in the facade), a drag moves it, Del deletes it, a click
#      off it lets go and on it selects it; undone (Ctrl+Z) and redone
#      (Ctrl+Y);
#   3b. [FP_ROOF_HANDLES] the selected part's handles: a corner drag
#      resizes both ways snapped to the grid, an edge one way, a drag
#      inside near a corner resizes from it, under
#      100 mm refused, one undo each; the guide line over the selected
#      part, a handle, an unselected one and none; a drag from an
#      unselected part's corner draws a new part; a drag from the middle
#      moves it (a 1 m part's too, zoomed out); a side typed off the grid
#      lands on it after a drag; over another part's corner, a drag in
#      the zone resizes, a click selects the other (the guide says both);
#   1a. [FP_WALK_ROOF] in Floor mode the parts built with their walker's
#      box and the shadow slabs under them; in Floor, Electrical and
#      Structure the roof's nodes drawn walking only (not in 3D nor 2D),
#      the slabs under it the other way round; in Exterior the roof in
#      every view; a walk/3D switch rebuilds nothing; none built in 2D
#      outside Exterior;
#   1b. [FP_ROOF_EAVE_CUT] in Exterior each eave cut square (its vertical as long as its
#      soffit, no slab vertex under the soffit; none when flat), the
#      slab's faces by normal in mat / mat_side / mat_bottom (the shed's
#      Brick sides, Paint bottom);
#   1c. [FP_ROOF_WALL_FACE] a gable over walls justified out (south,
#      west), in (east) and centred (north): the end infill on the outer
#      faces, the slab the overhang past them; with no walls from the lines;
#      walls drawn clockwise, a side half out half centred: the centred
#      half's band up to the underside at its face;
#   4. exported and imported as ro2: the parts' fields and materials as before;
#   5. [FP_WALK_ROOF] A's eaves at 1200 (an attic's knee wall): the walker's
#      box from the room's ceiling, and walking in Floor from inside A the
#      walker stays in.
# Shots (KEEP_TMP=1 keeps them): floor_eaves.png and floor_gable.png
# (Floor, walking: A's south side, B's west one), floor_3d.png (Floor, the
# T from the south-west, no roof), plan.png (2D, Exterior), t.png (the T
# from the south-west, lit), shed.png (the shed from the east, lit),
# handles.png (2D, the selected part's handles), face.png (the offset
# walls' south-west corner, lit).
#   apps/floorplanner/roof_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_roof; t=$CHECK_TMP
mkfifo "$t/f"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=ro timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - > "$t/f.log" 2>&1 < "$t/f" &
cli=$!; CHECK_PIDS+=($cli)
python3 -I - "$t/f.log" "$t/f" "$t" <<'PY' || fail "the drive ($t/f.log)"
import math, os, re, shutil, sys, time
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

def tile(c):
    return max(c) < 110 and c[2] > c[0]
# Each part as built: {x0: (fields, mat, faces, gable_mat, top)}, and the
# plan's ceiling
# (and in drawn: the roof's nodes enabled and all, the slabs' under it
# the same, the rebuilds)
drawn = None
def dump():
    global drawn
    r = step(r"fp_roof: (roof[^\n]*?|) ?slabs (\d+) ceiling (\d+) roof (\d+)/(\d+) "
             r"roofless (\d+)/(\d+) gen (\d+)", "sync 5000", "frames 5", "event fp_roof")
    drawn = tuple(int(r.group(i)) for i in range(4, 9))
    out = {}
    for m in re.finditer(r"roof (x0=[^;]*?) mat=(\S+) faces top (\d+) under (\d+) "
                         r"edge (\d+) gable (\d+) gable_mat (\S+) top (-?\d+) (-?\d+) (-?\d+) "
                         r"rise (-?[\d.]+) eave_built (\d+) solid_y0 (-?\d+) "
                         r"infill_y0 (-?\d+) cut (-?[\d.]+) (-?[\d.]+) (-?[\d.]+) "
                         r"cover (-?[\d.]+) (-?[\d.]+) y0 (-?[\d.]+) "
                         r"mats ([^;\s]+) ([^;\s]+) ([^;\s]+) "
                         r"ext (-?[\d.]+) (-?[\d.]+) (-?[\d.]+) (-?[\d.]+) "
                         r"gx (-?[\d.]+) (-?[\d.]+) zb ([^;\s]+)",
                         r.group(1)):
        f = dict((k, int(v)) for k, v in (s.split("=") for s in m.group(1).split()))
        out[f["x0"]] = (f, m.group(2), tuple(int(m.group(i)) for i in range(3, 7)),
                        m.group(7), tuple(int(m.group(i)) for i in range(8, 11)),
                        float(m.group(11)), int(m.group(12)), int(m.group(13)),
                        int(m.group(14)), tuple(float(m.group(i)) for i in range(15, 21)),
                        (m.group(21), m.group(22), m.group(23)),
                        tuple(float(m.group(i)) for i in range(24, 30)),
                        dict((int(a), float(b)) for a, b in (q.split(":") for q in
                             m.group(30).split(",") if q != "-")))
    return out, int(r.group(3)), int(r.group(2))
def mm(v):
    return int(math.floor(v + 0.5))
def drag(a, b):
    (ax, ay), (bx, by) = a, b
    send("mouse_pos %d %d" % a, "frames 3", "mouse_down left", "frames 2",
         "mouse_pos %d %d" % ((ax + bx) // 2, (ay + by) // 2), "frames 3",
         "mouse_pos %d %d" % b, "frames 5", "mouse_up left", "frames 3")
def click(a):
    send("mouse_pos %d %d" % a, "frames 3", "mouse_down left", "frames 2",
         "mouse_up left", "frames 3")

step("Entered the plan ro", "wait_log 60000 Entered the plan ro", secs=120)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
if step(r"fp_roof: made (\S*)", "event fp_roof make").group(1):
    fail("the fixture: " + text()[-300:])
# [FP_WALK_ROOF] Floor mode builds the parts and their walker's boxes; the
# shadow slabs under them are built too (roofless), 2 elsewhere
made, ceil, slabs = dump()
if any(p[2] == (0, 0, 0, 0) or p[7] == -1 for p in made.values()) or len(made) != 9 \
        or slabs != 2 or drawn[3] == 0:
    fail("Floor mode: %s, slabs %d, drawn %s" % (made, slabs, drawn))
def mode(m):
    step("fp design mode: " + m.lower(), 'click DropDownList "fp_design_mode"',
         "wait_log 3000 fp_design_mode open", "frames 3",
         'click Text "fp_design_mode: %s*"' % m)
# Each view's roof and slabs drawn: roof all and slabs none, or the other
# way round; a walk/3D switch with no rebuild
def views(m, walk_only):
    got = {}
    for v, k in (("2d", "F1"), ("3d", "F2"), ("walk", "F3"), ("3d", "F2")):
        send("keypress " + k, "frames 3")
        dump()
        on = not walk_only or v == "walk"
        # (none built in 2D outside Exterior)
        none = walk_only and v == "2d"
        if (drawn[1] != 0) == none or drawn[0] != (drawn[1] if on else 0) or \
                drawn[2] != (0 if on else drawn[3]):
            fail("%s, %s: roof and the slabs under it drawn %s" % (m, v, drawn))
        got.setdefault(v, []).append(drawn[4])
    if got["walk"][0] != got["3d"][0] or got["3d"][1] != got["3d"][0]:
        fail("%s: a walk/3D switch rebuilt: %s" % (m, got))
for m in ("Floor", "Electrical", "Structure"):
    if m != "Floor":
        mode(m)
    views(m, True)
print("ok: Floor, Electrical, Structure: the roof drawn walking only (none built in 2D), "
      "the slabs under it in 3D and 2D; a walk/3D switch no rebuild", flush=True)
# Floor's look: walking, A's south side and B's west one; the T from the
# south-west in 3D, no roof
mode("Floor")
step("fp_image: pbr", "event fp_image pbr")
send("event fp_skirt walk 2000 -6000 0 -5", "frames 10")
shot("floor_eaves")
send("event fp_skirt walk -4000 3000 90 10", "frames 10")
shot("floor_gable")
cam(-9000, 9000, -9000, 45, 25)
shot("floor_3d")
mode("Exterior")
views("Exterior", False)
made, ceil, slabs = dump()
print("ok: Exterior: the roof drawn in every view", flush=True)

# 1. the meshes (the top's highest point: None where the ends tie)
t30, t15 = math.tan(math.radians(30)), math.tan(math.radians(15))
d30, d15 = 250 / math.cos(math.radians(30)), 250 / math.cos(math.radians(15))
want = {
    # (the 200 mm centred walls' outer faces 100 out: the eaves there,
    # the overhang from them, [FP_ROOF_WALL_FACE])
    0: ((2, 2, 12, 4), (None, mm(ceil + 3100 * t30 + d30), 3000), "Brick", ceil, ceil),
    3500: ((2, 2, 12, 4), (5000, mm(ceil + 1600 * t30 + d30), None), "Brick", ceil, ceil),
    20000: ((1, 1, 6, 6), (None, mm(ceil + 4700 * t15 + d15), 4600), "Brick", ceil, ceil),
    # (its room's own ceiling, over the walls' tops: the band between
    # filled all round)
    30000: ((2, 2, 8, 8), (None, 2800 + 250, None), "Brick", 2800, ceil),
    # (the Garage: no facade, its walls' outside; its own eaves over the
    # walls' tops, the band between filled all round; high to -x)
    40000: ((1, 1, 6, 14), (39400, mm(3000 + 4700 * t15 + d15), None), "Wood", 3000, ceil),
    # (the lean-to: its high side against a banded wall, no strip there;
    # its ends' triangles)
    50000: ((1, 1, 6, 4), (None, mm(ceil + 2700 * t15 + d15), 1400), "Brick", ceil, ceil),
    # (no overhang, over no walls: no cut, its infill in the facade)
    70000: ((2, 2, 8, 4), (None, mm(ceil + 2000 * t30 + d30), 2000), "Brick", ceil, ceil),
    # (walls off their lines: faces at z -200 and 4100, the ridge between)
    80000: ((2, 2, 12, 4), (None, mm(ceil + 2150 * t30 + d30), 1950), "Brick", ceil, ceil),
    # (drawn clockwise; the south side mixed: out and centred, the
    # centred half's band up to the underside at its face)
    90000: ((2, 2, 12, 6), (None, mm(ceil + 2150 * t30 + d30), 1950), "Brick", ceil, ceil),
}
if sorted(made) != sorted(want):
    fail("the parts: %s" % (made,))
for x0, (faces, top, infill, eave, base) in want.items():
    p = made[x0]
    if p[1] != "Tile" or p[2] != faces or p[3] != infill or \
            any(b is not None and abs(a - b) > 1 for a, b in zip(p[4], top)) or \
            p[5] > 1 or p[6] != eave or p[7] != eave or p[8] != base:
        fail("part at x0 %d: %s, not faces %s top %s infill %s eaves %s (the "
             "walker's box from them) infill from %s" % (x0, p, faces, top, infill,
             eave, base))
# the shadow slab: only the room under no part's
if slabs != 2:
    fail("the rooms' shadow slabs: %d, not 2 (the uncovered room's, Upper's)" % slabs)
# [FP_ROOF_EAVE_CUT] the eave cut square: vertical = soffit depth =
# dy / (1 + tan), no slab vertex under the soffit (90 deg by the faces'
# normals: up/level/down classes); flat: no soffit; the shed's sides
# Brick, its bottom Paint, the others all Tile
for x0, p in made.items():
    pitch = p[0]["pitch"]
    k = math.tan(math.radians(pitch))
    c = min(250 / math.cos(math.radians(pitch)) / (1 + k), p[0]["overhang"]) \
        if pitch > 0 else 0
    v, d, below, cover, tops, y0 = p[9]
    if c == 0 and (v, d, below) != (-1, -1, 0) or c > 0 and \
            (abs(v - c) > 1 or abs(d - c) > 1 or abs(v - d) > 1 or below > 0.5):
        fail("the eave cut at x0 %d: %s, not %.1f" % (x0, p[9], c))
    # the underside and soffits reach across as far as the tops (no hole);
    # without an overhang the slab's bottom at the wall line is the eaves
    if abs(cover - tops) > 1 or tops <= 0:
        fail("the underside at x0 %d: %s across, the tops %s" % (x0, cover, tops))
    if p[0]["overhang"] == 0 and y0 > p[6] + 0.5:
        fail("no overhang at x0 %d: the slab's bottom %s over the eaves %d" % (x0, y0, p[6]))
    if p[10] != (("Tile", "Brick", "Paint") if x0 == 20000 else ("Tile",) * 3):
        fail("the slab's materials at x0 %d: %s" % (x0, p[10]))
# [FP_ROOF_WALL_FACE] the outer faces: x 79800 (out), 84000 (in), z -200
# (out), 4100 (centred); the end infill on them, the slab the overhang
# (500) past them; a part over no walls from its lines
for x0, want_ext, want_gx in ((80000, (79300, 84500, -700, 4600), (79800, 84000)),
                              (90000, (89400, 94700, -700, 4600), (89900, 94200)),
                              (70000, (70000, 74000, 0, 4000), (70000, 74000))):
    e = made[x0][11]
    if any(abs(a - b) > 1 for a, b in zip(e, want_ext + want_gx)):
        fail("the faces at x0 %d: ext/gx %s, not %s %s" % (x0, e, want_ext, want_gx))
# the mixed side: the centred half's band on its face (z -100) up to the
# underside there, 100 mm inside the outer face (no slit)
zb = made[90000][12]
if abs(zb.get(-100, -1) - (ceil + 100 * t30)) > 1:
    fail("the mixed side's band: %s, not z -100 up to %.1f" % (zb, ceil + 100 * t30))
print("ok: the infill on the walls' outer faces (out, in, centred, walls drawn either way), "
      "the overhang from them; a mixed side's nearer wall banded up to the underside",
      flush=True)
print("ok: the eaves cut square, vertical and soffit equal; flat and no overhang none; "
      "the underside without holes; "
      "the shed's sides and bottom in their own materials", flush=True)
if not step(r"fp_roof: thin: ([^\n]*)", "event fp_roof thin").group(1):
    fail("a part 50 mm wide taken")
print("ok: built: the T's two gables (ridges at z 3000 and x 5000, 4 gable "
      "triangles each in the facade), the shed high on +z with its infill, the flat one level on its room's ceiling, the Garage's shed in its walls' Wood at its own eaves; no edge above a top; the shadow slab only for the uncovered room; a 50 mm part refused", flush=True)

# 2. in 3D, unlit: A's west gable end (above the wall, under the ridge)
# and its south slope
step("fp_door: unlit", "event fp_door unlit")
cam(-12000, ceil + 700, 3000, 90, 0)
g = shot("gable").getpixel(px((0, ceil + 700, 3000))[0])
cam(2000, ceil + 400, -12000, 0, 0)
s = shot("slope").getpixel(px((2000, mm(ceil + 1000 * t30 + d30), 1000))[0])
if classify(g) != "Brick" or not tile(s):
    fail("drawn: the gable %s, the slope %s" % (g, s))
print("ok: drawn: the gable end in the facade, the slope in the roof's", flush=True)
step("fp_image: pbr", "event fp_image pbr")
cam(-9000, 9000, -9000, 45, 25)
shot("t")
cam(30000, 6000, 2000, 270, 25)
shot("shed")
cam(-2500, ceil + 300, -2000, 45, 10)
shot("seam")
cam(38000, 2800, 9000, 135, 5)
shot("garage")
cam(51000, 3500, 9000, 180, 10)
shot("leanto")
cam(77000, ceil + 500, -3000, 45, 10)
shot("face")

# 3. the Roof tool, in 2D
step("fp_roof: view", "event fp_roof view 12000 3000 30000")
send('click Button "Roof"', "frames 5")
a, b, c, e = px((12000, 0, 0), (16000, 0, 3000), (14000, 0, 1500), (15000, 0, 1500))
m = len(text())
drag(a, b)
wait_new(r"fp roof: made \d+", m)
got = dump()[0]
new = got.get(12000)
if len(got) != len(want) + 1 or not new or (new[0]["z0"], new[0]["x1"], new[0]["z1"]) != \
        (0, 16000, 3000) or new[2] != (2, 2, 12, 4) or new[3] != "Brick":
    fail("drawn by a drag: %s" % (got,))
shot("plan")
drag(c, e)
moved = dump()[0]
if sorted(moved) != sorted(list(want) + [13000]) or moved[13000][0]["x1"] != 17000:
    fail("moved: %s" % (moved,))
send("keypress Delete")
if sorted(dump()[0]) != sorted(want):
    fail("deleted: %s" % (dump()[0],))
ctrl("z")
if sorted(dump()[0]) != sorted(moved):
    fail("delete undone: %s" % (dump()[0],))
ctrl("z")
if sorted(dump()[0]) != sorted(got):
    fail("move undone: %s" % (dump()[0],))
ctrl("y")
if dump()[0] != moved:
    fail("move redone: %s" % (dump()[0],))
m = len(text())
click(a)
wait_new("fp roof: none selected", m)
m = len(text())
click(px((14500, 0, 1500))[0])
wait_new(r"fp roof: selected \d+", m)
# a drag on a part not selected draws a new one there
m = len(text())
drag(*px((8000, 0, 1000), (9500, 0, 2500)))
wait_new(r"fp roof: made \d+", m)
if 8000 not in dump()[0]:
    fail("drawn on a part: %s" % (dump()[0],))
ctrl("z")
if sorted(dump()[0]) != sorted(moved):
    fail("drawn on a part, undone: %s" % (dump()[0],))
print("ok: the Roof tool: a part drawn by a drag on the grid, moved, deleted, "
      "selected by a click; undo, redo", flush=True)

# [FP_ROOF_HANDLES] the moved part (x 13000..17000, z 0..3000) by its
# handles; the guide line over a part and off them
# (the view moved off the panels: the Properties pane is on the right)
step("fp_roof: view", "event fp_roof view 18000 3000 30000")
def guide(p):
    send("mouse_pos %d %d" % px(p)[0], "frames 3")
    return step(r"fp_roof: guide: (\d+) ([^\n]*)", "event fp_roof guide").groups()
m = len(text())
click(a)
wait_new("fp roof: none selected", m)
# a drag from the unselected part's corner still draws a new part
m = len(text())
drag(*px((13000, 0, 3000), (11000, 0, 5000)))
wait_new(r"fp roof: made \d+", m)
if 11000 not in dump()[0]:
    fail("drawn from a corner: %s" % (dump()[0],))
ctrl("z")
if dump()[0] != moved:
    fail("drawn from a corner, undone: %s" % (dump()[0],))
g = [guide(p)[1] for p in ((14500, 0, 1500), (11000, 0, 6000))]
if g != ["click: select it; drag: draw a new part", "drag: draw a part"]:
    fail("the guide unselected: %s" % (g,))
m = len(text())
click(px((14500, 0, 1500))[0])
wait_new(r"fp roof: selected \d+", m)
grid, g0 = guide((14500, 0, 1500))
g1 = [guide(p)[1] for p in ((17000, 0, 3000), (16600, 0, 2600), (13300, 0, 1500),
                             (14500, 0, 200))]
if (g0, g1) != ("drag: move it", ["drag: move the corner"] * 2 + ["drag: move the edge"] * 2):
    fail("the guide selected: %r, %r" % (g0, g1))
shot("handles")
grid = int(grid)
# a corner handle: both axes, to the grid (37 mm off it)
drag(*px((17000, 0, 3000), (18000 + 37, 0, 4000 - 37)))
f = dump()[0][13000][0]
if (f["x0"], f["z0"], f["x1"], f["z1"]) != (13000, 0, 18000, 4000) or grid > 1000:
    fail("the corner handle (grid %d): %s" % (grid, f))
# an edge handle: one axis
drag(*px((13000, 0, 2000), (14000, 0, 2500)))
f = dump()[0][14000][0]
if (f["x0"], f["z0"], f["x1"], f["z1"]) != (14000, 0, 18000, 4000):
    fail("the edge handle: %s" % (f,))
# near a corner, inside the part: the corner by the pointer's move
drag(*px((17600, 0, 3600), (18600, 0, 3600)))
f = dump()[0][14000][0]
if (f["x0"], f["z0"], f["x1"], f["z1"]) != (14000, 0, 19000, 4000):
    fail("the corner zone: %s" % (f,))
# under 100 mm refused, unchanged
m = len(text())
drag(*px((14000, 0, 2000), (19000, 0, 2000)))
wait_new("A roof part is 100 mm a side at least", m)
if dump()[0][14000][0] != f:
    fail("a 0 mm resize: %s" % (dump()[0][14000][0],))
ctrl("z")
f = dump()[0][14000][0]
if f["x1"] != 18000:
    fail("the corner zone undone: %s" % (f,))
ctrl("z")
f = dump()[0].get(13000)
if not f or (f[0]["x1"], f[0]["z1"]) != (18000, 4000):
    fail("the edge resize undone: %s" % (dump()[0],))
ctrl("z")
if dump()[0] != moved:
    fail("the corner resize undone: %s" % (dump()[0],))
# the inner area moves it
drag(*px((15000, 0, 1500), (16000, 0, 1500)))
f = dump()[0].get(14000)
if not f or (f[0]["x1"], f[0]["z1"]) != (18000, 3000):
    fail("moved from the middle: %s" % (dump()[0],))
ctrl("z")
# a side typed off the grid lands on it after an edge drag
send('click LineEdit "17000"', "frames 3", "keypress End", "keydown shift",
     "keypress Home", "keyup shift", "text 17037", "keypress Return")
if dump()[0][13000][0]["x1"] != 17037:
    fail("typed off the grid: %s" % (dump()[0][13000][0],))
drag(*px((17037, 0, 1500), (17537, 0, 1500)))
if dump()[0][13000][0]["x1"] != 17500:
    fail("an off-grid side dragged: %s" % (dump()[0][13000][0],))
ctrl("z")
ctrl("z")
if dump()[0] != moved:
    fail("the off-grid drag undone: %s" % (dump()[0],))
# a 1 m part zoomed out still moves from its middle
m = len(text())
drag(*px((20000, 0, 6000), (21000, 0, 7000)))
wait_new(r"fp roof: made \d+", m)
step("fp_roof: view", "event fp_roof view 18000 3000 90000")
drag(*px((20500, 0, 6500), (22500, 0, 6500)))
f = dump()[0].get(22000)
if not f or (f[0]["x1"], f[0]["z0"]) != (23000, 6000):
    fail("a small part zoomed out, moved: %s" % (dump()[0],))
ctrl("z")
ctrl("z")
if dump()[0] != moved:
    fail("the small part undone: %s" % (dump()[0],))
# a T: a part across the selected one's east corner zone, outside it; the
# drag resizes the selected one, a click selects the other
step("fp_roof: view", "event fp_roof view 18000 3000 30000")
m = len(text())
drag(*px((20000, 0, 6000), (16500, 0, 2900)))
wait_new(r"fp roof: made \d+", m)
m = len(text())
click(px((14500, 0, 1500))[0])
wait_new(r"fp roof: selected \d+", m)
k = 6 * 30000 // 1100 // 2
g = guide((17000 + k, 0, 2950))[1]
if g != "drag: move the corner; click: select that part":
    fail("the guide in a zone over another part: %r" % (g,))
m = len(text())
click(px((17000 + k, 0, 2950))[0])
r = wait_new(r"fp roof: selected (\d+)", m)
m = len(text())
click(px((14500, 0, 1500))[0])
r2 = wait_new(r"fp roof: selected (\d+)", m)
if r.group(1) == r2.group(1):
    fail("a click in a zone over another part kept the selection")
drag(*px((17000 + k, 0, 2950), (18000 + k, 0, 2950)))
f = dump()[0]
if f[13000][0]["x1"] != 18000:
    fail("a drag in a zone over another part: %s" % (f,))
ctrl("z")
ctrl("z")
if dump()[0] != moved:
    fail("the T undone: %s" % (dump()[0],))
step("fp_roof: view", "event fp_roof view 18000 3000 30000")
print("ok: the handles: a corner both ways on the grid, an edge one way, a corner from inside its zone, under "
      "100 mm refused, one undo each; the guide over a handle, the selected "
      "part, another and none; a corner of an unselected part draws; the middle "
      "moves it, a 1 m part's too zoomed out; an off-grid side lands on the grid; "
      "in a zone over another part a drag resizes, a click selects it", flush=True)

# 4. exported, imported as ro2
before = dump()[0]
if before[0][2][0] == 0:
    fail("exported in Exterior: no faces: %s" % (before,))
m = step(r"fp notice: \w+: Exported to ([^\n]*\.fpplan)", 'click Button "Menu (Esc)"',
         "frames 3", 'click Button "Export this plan"')
shutil.copy(m.group(1), os.path.dirname(m.group(1)) + "/ro2.fpplan")
step("Entered the plan ro2", 'click Button "Menu (Esc)"', "frames 3",
     'click Button "Other plan..."', "wait_log 10000 Plans:", "frames 3",
     'click Button "Import a plan..."', "frames 3", 'click Button "Choose a file..."',
     "wait_log 5000 The file picker at", "frames 3", 'click Button "ro2.fpplan"',
     "frames 3", 'click Button "Import"', secs=30)
got = dump()[0]
if got[0][2][0] == 0:
    fail("imported: not in Exterior (no faces): %s" % (got,))
if got != before:
    fail("imported: %s, not %s" % (got, before))
print("ok: exported and imported as ro2: the parts' fields as before", flush=True)

# [FP_WALK_ROOF] an attic's knee wall: A's eaves at 1200, under its room's
# ceiling; the walker's box from the ceiling, and walking 2 m on in Floor
# from inside it the walker stays in
mode("Floor")
# (ro2 entered viewing)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open",
     "frames 3", 'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
step("fp_roof: eave", "event fp_roof eave 0 1200")
a = dump()[0][0]
if a[6] != 1200 or a[7] != ceil:
    fail("low eaves: built at %d, the walker's box from %d, not %d" % (a[6], a[7], ceil))
send("event fp_skirt walk 2000 1000 0 0", "frames 10", "mouse_pos 550 400",
     "mouse_down middle", "frames 2")
for i in range(10, 210, 10):
    send("mouse_pos 550 %d" % (400 - i), "frames 1")
send("mouse_up middle", "frames 3")
r = step(r"fp_view \(attic\): walk: the camera at (-?[\d.]+), (-?[\d.]+), (-?[\d.]+) m",
         "event fp_view attic")
x, y, z = (float(r.group(i)) for i in (1, 2, 3))
if not (0 < x < 10 and 2.5 < z < 6 and abs(y - 1.6) < 0.01):
    fail("walking under low eaves: the camera at %.2f %.2f %.2f, not in A past z 2.5" %
         (x, y, z))
print("ok: low eaves: the walker's box from the ceiling under them, walked in", flush=True)
send("quit")
PY
wait "$cli" || fail "the client ($t/f.log)"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{floor_eaves,floor_gable,floor_3d,plan,handles,t,shed,gable,slope}.png"
echo "PASS: roof parts: a T of two gables, a shed, a flat one, their meshes; the Roof tool; undo, export and import"
