#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-06)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pick.lua
# [FP_DOOR_SIDES] A door's leaf and a door's and a window's trims painted
# per side, a wall's top and ends by its Part dropdown. A local plan pd
# (event fp_door make): a wall with a door, a window and a linked clone of
# the door swinging the other way (door2), Grey, made as an old plan's (no
# leaf, sides or trims of their own). In 3D, unlit, from the wall's left
# (+z, "front") and its right ("back"):
#   1. as made: the leaves and the trims Grey on both sides, the new
#      fields none (old plans unchanged);
#   2. painted by clicks in 3D and a palette double click: the door's leaf
#      from the left (picks the leaf) Blue and from the right (its other
#      side) Red, its trim Green; its trim's other side by the Material
#      tool, Yellow; door2's leaf picked as the leaf from the right and as
#      its other side from the left; the window's trim from the left Red,
#      its other side picked in the Part dropdown (found by its name)
#      Blue; the wall clicked on its left face, "Top and ends" picked in
#      its Part dropdown, Yellow (its faces kept Grey);
#   3. the shots: each part its side's colour at points the client
#      projects, door2's the other way round; the wall's top from above
#      and its end Yellow.
# Shots (KEEP_TMP=1 keeps them): {door,door2,window}_{front,back}.png
# (old_*.png as made), top.png, end.png,
# door_panel.png (the door picked by its leaf's other side),
# wall_part.png (the wall's Part dropdown open), filter_folded.png and
# filter_open.png (Select's filter over the wall's properties; Walls off
# from it keeps the wall selected, [FP_SELECT_FILTER_HEADER]).
#   apps/floorplanner/door_sides_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_door_sides; t=$CHECK_TMP
mkfifo "$t/f"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pd timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - > "$t/f.log" 2>&1 < "$t/f" &
cli=$!; CHECK_PIDS+=($cli)
python3 -I - "$t/f.log" "$t/f" "$t" <<'PY' || fail "the drive ($t/f.log)"
import re, sys, time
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
        # (not the commands' echoes)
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
def click(x, y):
    send("mouse_pos %d %d" % (x, y), "frames 3", "mouse_down left", "frames 2",
         "mouse_up left", "frames 5")
# The plan's doors, windows, wall, entries and the selection's part
def dump():
    r = step(r"fp_door: ([^\n]*)", "sync 5000", "frames 3", "event fp_door dump").group(1)
    d = {"entry": {}}
    for part in r.split("; "):
        k = part.split(" ")
        if k[0] in ("door", "window"):
            d[k[0]] = dict(zip(k[2::2], k[3::2]))
        elif k[0] == "wall":
            d["wall"] = dict(zip(k[2::2], k[3::2]), id=k[1])
        elif k[0] == "entry":
            d["entry"][k[2]] = k[1]
        elif k[0] == "sel":
            d["part"] = k[3]
        elif k[0] == "ceiling":
            d["ceiling"] = int(k[1])
    return d
# A camera, points (mm) in its pixels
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
# The palette entry double clicked (as Apply does: on the part picked)
def paint(name):
    b = 'click Button "#%s  %s*"' % (d["entry"][name], name)
    send(b, "frames 2", b, "frames 3")
# The props panel's Part dropdown (by its name), an item picked in it
def part_dropdown(item, shot_name=None):
    step("fp_part open", "frames 3", 'click DropDownList "fp_part"',
         "wait_log 3000 fp_part open")
    send("frames 5")
    if shot_name:
        shot(shot_name)
    send('click Text "%s"' % item, "frames 5")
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

step("Entered the plan pd", "wait_log 60000 Entered the plan pd", secs=120)
step("Privileges:", "frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
    'click Text "fp_mode: Editing"', "wait_log 5000 Privileges:")
if step(r"fp_door: made (\S*)", "event fp_door make").group(1):
    fail("the fixture: " + text()[-300:])
step("fp_door: unlit", "sync 5000", "event fp_door unlit")
d = dump()
DX, WX, D2X = 1000, 3000, 5000
# Each side of the doors and of the window, the camera 4 m off in front of
# it (the panels at the view's sides left clear), and its points: a
# door's leaf and trims either side, the window's trims
VIEWS = {"door": ([(DX, 1000, 0), (DX - 485, 1000, 0), (DX + 485, 1000, 0)], DX),
         "window": ([(WX - 535, 1400, 0), (WX + 535, 1400, 0)], WX),
         "door2": ([(D2X, 1000, 0), (D2X - 485, 1000, 0), (D2X + 485, 1000, 0)], D2X)}
def camera(what, side):
    x = VIEWS[what][1]
    cam(*((x, 1300, 4000, 180, 0) if side == "front" else (x, 1300, -4000, 0, 0)))
def at(*pts):
    p = px(*pts)
    for q in p:
        if not 340 < q[0] < 650 or not 150 < q[1] < 650:
            fail("%s at %s: under a panel" % (pts, q))
    return p
def look(what, side, name):
    camera(what, side)
    p = at(*VIEWS[what][0])
    im = shot(name)
    return [classify(im.getpixel(q)) for q in p]

# 1. as made
for k in ("door", "window"):
    if d[k] != {"mat": "Grey", "leaf": "-", "leaf_back": "-", "trim": "-", "trim_back": "-"}:
        fail("as made, the %s: %s" % (k, d[k]))
for what in VIEWS:
    for side in ("front", "back"):
        got = look(what, side, "old_%s_%s" % (what, side))
        if got != ["Grey"] * len(got):
            fail("as made, the %s from the %s: %s" % (what, side, got))
print("ok: an old plan's door and window: no sides or trims of their own, Grey on both sides",
      flush=True)

# 2. painted by clicks
def pick(what, side, i, want):
    camera(what, side)
    click(*at(VIEWS[what][0][i])[0])
    got = dump()["part"]
    if got != want:
        fail("a click on the %s's point %d from the %s picked %s, not %s" % (what, i, side,
             got, want))
for what, side, i, part, colour in (("door", "front", 0, "mat_leaf", "Blue"),
                                    ("door", "back", 0, "mat_leaf_back", "Red"),
                                    ("door", "front", 1, "mat_trim", "Green"),
                                    ("window", "front", 0, "mat_trim", "Red")):
    pick(what, side, i, part)
    if part == "mat_leaf_back":
        shot("door_panel")
    paint(colour)
# The Material tool: a click on the door's trim from its back paints that
send('click Button "Material (M)"', "frames 3",
     'click Button "#%s  Yellow*"' % d["entry"]["Yellow"], "frames 3")
camera("door", "back")
click(*at(VIEWS["door"][0][2])[0])
got = dump()["door"]
if (got["mat"], got["trim"], got["trim_back"]) != ("Grey", "Green", "Yellow"):
    fail("the Material tool on the door's trim's back: %s" % got)
send('click Button "Select (V)"', "frames 3")
# The clone swinging the other way: its leaf's front (Blue) is to -Z
pick("door2", "back", 0, "mat_leaf")
pick("door2", "front", 0, "mat_leaf_back")
pick("window", "front", 1, "mat_trim")
part_dropdown("Trim, other side")
if dump()["part"] != "mat_trim_back":
    fail("the window's Part dropdown: " + dump()["part"])
paint("Blue")
camera("door", "front")
click(*at((DX + 700, 1300, 0))[0])
if dump()["part"] != "left":
    fail("the wall clicked: " + dump()["part"])
part_dropdown("Top and ends", "wall_part")
if dump()["part"] != "core":
    fail("the wall's Part dropdown: " + dump()["part"])
paint("Yellow")
# [FP_SELECT_FILTER_HEADER] Select's filter folded over the wall's
# properties: unfolded, Walls off keeps the wall selected; folded again
shot("filter_folded")
send('click Button "Select picks: all*"', "frames 5")
shot("filter_open")
step("fp select filter: walls off", 'click Button "Walls"')
sel = re.search(r"sel (\S+)", step(r"fp_door: ([^\n]*)", "sync 5000", "frames 3",
                                   "event fp_door dump").group(1)).group(1)
if sel != dump()["wall"]["id"]:
    fail("Walls off from the folded filter let the wall go: sel " + sel)
step("fp select filter: walls on", 'click Button "Walls"')
send('click Button "Select picks: all*"', "frames 5")
# Unfolded, another selection (the door) folds it
step("fp select filter header: open", 'click Button "Select picks: all*"')
m = len(text())
pick("door", "front", 0, "mat_leaf")
r = re.findall(r"fp select filter header: (\w+)", text()[m:])
if not r or r[-1] != "folded":
    fail("another selection left the filter unfolded: %s" % r)
# (the wall selected again, as the shots below had it)
camera("door", "front")
click(*at((DX + 700, 1300, 0))[0])
print("ok: Select's filter folded over the wall's properties, Walls off kept it, another selection folds it", flush=True)
d = dump()
want = {"door": {"mat": "Grey", "leaf": "Blue", "leaf_back": "Red", "trim": "Green",
                 "trim_back": "Yellow"},
        "window": {"mat": "Grey", "leaf": "-", "leaf_back": "-", "trim": "Red",
                   "trim_back": "Blue"}}
for k in want:
    if d[k] != want[k]:
        fail("painted, the %s: %s" % (k, d[k]))
if (d["wall"]["left"], d["wall"]["right"], d["wall"]["core"]) != ("Grey", "Grey", "Yellow"):
    fail("painted, the wall: %s" % d["wall"])
print("ok: picked by clicks and the Part dropdowns, painted by double clicks: %s; wall %s"
      % (want, d["wall"]), flush=True)

# 3. the shots
got = {w + " " + s: look(w, s, w + "_" + s) for w in VIEWS for s in ("front", "back")}
if got != {"door front": ["Blue", "Green", "Green"], "door back": ["Red", "Yellow", "Yellow"],
           "window front": ["Red", "Red"], "window back": ["Blue", "Blue"],
           "door2 front": ["Red", "Yellow", "Yellow"], "door2 back": ["Blue", "Green", "Green"]}:
    fail("drawn: %s" % got)
print("ok: drawn per side (the leaf, the trims): %s" % got, flush=True)
top = d["ceiling"]
cam(2000, top + 1200, 0, 0, 89)
p = at((2000, top, 0))[0]
tc = classify(shot("top").getpixel(p))
cam(7500, 1300, 0, 270, 0)
p = at((6000, 1300, 0))[0]
ec = classify(shot("end").getpixel(p))
if (tc, ec) != ("Yellow", "Yellow"):
    fail("the wall's top %s and end %s" % (tc, ec))
print("ok: the wall's top and its end Yellow", flush=True)
send("quit")
PY
wait "$cli" || fail "the client ($t/f.log)"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{old_,}{door,door2,window}_{front,back}.png $t/{top,end,door_panel,wall_part,filter_folded,filter_open}.png"
echo "PASS: a door's leaf and trims and a window's trims per side, a wall's top and ends by its Part dropdown, old plans unchanged"
