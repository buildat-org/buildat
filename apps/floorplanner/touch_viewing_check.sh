#!/bin/bash
# tier: full
# cost: ~2 min (2026-12-01)
# covers: apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_TOUCH_VIEWING] Viewing on a touchscreen (BUILDAT_TOUCH=1, fingers and
# the mouse SDL makes of the first), native, on electrical_exist_check's
# case, a phone in portrait (p412x900) and in landscape (l900x412):
#   - the bar: 2D | 3D | Walk | Electrical, "..." and the corner button
#     "Start editing" at the top right, the world all but its row;
#   - a tap on J1: selected, the chip at the world's foot naming it;
#   - its Details sheet (tall: the lower part; wide: the right half, the
#     screen's foot either way): a swipe up scrolls it, X closes it; a swipe
#     down on its head closes it; a tap on the world closes it and selects
#     nothing else (J1 still, the chip back);
#   - the View sheet ("..." View): its Legend tapped is viewing's own (the
#     plan's el_labels unchanged at the server, this client's flipped);
#   - the Filter sheet: Walls off, a tap on a wall (Electrical off)
#     selects nothing; on again, the same tap selects the wall;
#   - Layouts, Circuits and Tools sheets from "..." (shots);
#   - the corner button: a selection, no sheet: editing on the bar; Details
#     up: editing on Properties; back to viewing: no sheet, the chip;
#     nothing selected: the split.
# Shots (KEEP_TMP=1 keeps them): <run>/bar.png chip.png details.png
# details_scrolled.png view.png filter.png layouts.png circuits.png
# tools.png more.png.
#   apps/floorplanner/touch_viewing_check.sh [p412x900 l900x412]
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_touch_viewing; t=$CHECK_TMP
for r in ${*:-p412x900 l900x412}; do
	mkdir -p "$t/$r"
	mkfifo "$t/$r/fifo"
	BUILDAT_TOUCH=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=touchview timeout 300 \
		"$here/Build/bin/buildat" -o launch_ui=launch_menu -w "${r#?}" -u 1 -l 3 \
		-o sound_mute=1 -C "$t/$r/c" -D "$t/$r/u" -a app/floorplanner/play -c - \
		> "$t/$r/f.log" 2>&1 < "$t/$r/fifo" &
	CHECK_PIDS+=($!)
	python3 -I - "$t/$r/f.log" "$t/$r/fifo" "$t/$r" "$r" <<'PY' || fail "$r ($t/$r/f.log)"
import re, sys, time
log, fifo, out, run = sys.argv[1:5]
tall = run.startswith("p")
W, H = [int(v) for v in run[1:].split("x")]
# (the plan view's span: the case's 6 m by 4 m room across a phone's width)
SPAN = 13000 if tall else 6000
w = open(fifo, "w")
def send(*c):
    w.write("\n".join(c) + "\n")
    w.flush()
def text():
    return open(log, errors="replace").read()
def fail(why):
    print("FAIL: " + why, flush=True)
    send("quit")
    sys.exit(1)
def wait_log(pat, secs=20, after=0):
    t0 = time.time()
    while time.time() - t0 < secs:
        t = text()
        e = re.search(r"\d\d:\d\d:\d\d\.\d+ E [^\n]*(\n\t[^\n]*)*", t)
        if e:
            fail("an error: " + e[0])
        m = list(re.finditer(pat, t[after:]))
        if m:
            return m[-1]
        time.sleep(0.1)
    fail("no /%s/ in %d s" % (pat, secs))
def last(pat, after=0):
    m = list(re.finditer(pat, text()[after:]))
    return m[-1] if m else None
n_ev = 0
def mark():
    global n_ev
    n_ev += 1
    send("frames 3", "event fp_view m%d" % n_ev)
    return wait_log(r"fp_view \(m%d\): ([^\n]*)" % n_ev).end()
def check(ok, what):
    print(("ok: " if ok else "FAILED: ") + what, flush=True)
    if not ok:
        fail(what)
def world():
    mark()
    m = last(r"fp shell: pixels: the world (\d+) (\d+) (\d+) (\d+)")
    return [int(v) for v in m.groups()]
def mouse_tap(x, y):
    send("mouse_pos %d %d" % (x, y), "finger_down 1 %d %d" % (x, y), "mouse_down left",
         "frames 2", "mouse_up left", "finger_up 1", "frames 5")
def drag(x0, y0, x1, y1, steps=10):
    # (a finger alone: no mouse button, as a pane's scroll takes it)
    send("finger_down 1 %d %d" % (x0, y0), "frames 2")
    for i in range(1, steps + 1):
        send("finger_move 1 %d %d" % (x0 + (x1 - x0) * i // steps,
                                       y0 + (y1 - y0) * i // steps), "frames 2")
    send("frames 3", "finger_up 1", "frames 10")
def targets(tag):
    send("frames 3", "event fp_touch_targets " + tag)
    m = wait_log(r"fp shell: touch targets \(" + tag + r"\): ([^\n]*)", 10)
    return [(k, l, int(x), int(y), int(a), int(b)) for k, l, x, y, a, b in
            re.findall(r'(\w+) "([^"]*)" (-?\d+) (-?\d+) (\d+) (\d+)', m[1])]
def where(tag):
    send("event fp_elec where " + tag)
    wait_log(r"fp elec where %s: box SW3" % tag, 10)
    return {n: (int(x), int(z)) for n, x, z in re.findall(
        r"fp elec where %s: box ([^:\n]+): at (-?\d+) (-?\d+)" % tag, text())}
def view(tag):
    send("frames 2", "event fp_view " + tag)
    m = wait_log(r"fp_view \(%s\): 2d: the plan at (-?[\d.]+), (-?[\d.]+), ([\d.]+) mm" % tag)
    return [float(v) for v in m.groups()]
def screen(p, tag):
    cx, cz, span = view(tag)
    wx, wy, ww, wh = world()
    k = span / wh
    return round(wx + ww / 2 + (p[0] - cx) / k), round(wy + wh / 2 - (p[1] - cz) / k)
def sheet(what, after):
    m = wait_log(r'fp shell: the sheet "%s" at (\d+) (\d+) (\d+) (\d+)' % what, 10, after)
    return [int(v) for v in m.groups()]
def more(entry, pane):
    p = mark()
    send('tap Button "shell more"', "frames 5")
    wait_log(r"fp shell: the \.\.\. menu: ", 10, p)
    send('tap Button "menu %s"' % entry)
    wait_log("fp shell: the %s sheet" % pane, 10, p)
    send("frames 10")
    return sheet(entry, p)
def corner(to, after):
    send('tap Button "shell corner"')
    return wait_log("fp shell: the corner: to " + to, 10, after)

send("wait_log 60000 Entered the plan", "frames 5")
wait_log(": Entered the plan", 120)
wait_log("fp shell viewing", 20)
# The case, made editing
p = mark()
corner("editing, split", p)
wait_log("fp shell on", 20, p)
for wl in ("0 0 6000 0", "0 0 0 4000", "6000 0 6000 4000", "0 4000 6000 4000"):
    send("event fp_wall " + wl, "sync 5000")
send("event fp_elec existcase")
wait_log("fp elec: existcase", 20)
send("sync 5000")
p = mark()
corner("viewing", p)
wait_log("fp shell viewing", 20, p)
send("event fp_notices seconds 0", "frames 3", "event fp_notices seconds 20")
send("event fp_elec view 3000 2250 %d select" % SPAN, "frames 10")

# The bar
wv = world()
hd = last(r'fp shell: the header: "([^"]*)", ([^\n]*), the empty part')
c = [int(v) for v in last(r'fp shell: the corner "Start editing" at (\d+) (\d+) (\d+) (\d+)').groups()]
print("the world", wv, "; the header:", hd[2], "; the corner", c)
check(wv == [0, 60, W, H - 60], "the world all but the bar's row")
check(hd[2] == "2D | 3D | Walk | Electrical", "the bar's buttons: %s" % hd[2])
check(c[0] + c[2] >= W - 12 and c[1] < 60, "the corner at the top right")
more_b = [e for e in targets("bar") if e[0] == "Button" and e[1] == "..."]
check(more_b and more_b[0][2] + more_b[0][4] <= c[0] and more_b[0][3] < 60, "... in the bar, left of the corner")
send("screenshot %s/bar.png" % out)

# A tap on J1: the chip
w0 = where("w0")
jx, jy = screen(w0["J1"], "v0")
p = mark()
mouse_tap(jx, jy)
sel = wait_log(r"fp shell: selected (\d+) \(ebox\)", 10, p)[1]
m = wait_log(r'fp shell: the chip "([^"]*)" at (\d+) (\d+) (\d+) (\d+)', 10, p)
chip = [int(v) for v in m.groups()[1:]]
print("J1 (%s) tapped at %d %d: the chip \"%s\" at %s" % (sel, jx, jy, m[1], chip))
check("J1" in m[1] and "Junction box" in m[1], "the chip names J1")
check(chip[1] + chip[3] <= H and chip[1] + chip[3] >= H - 20, "the chip at the world's foot")
check("fp shell: the sheet" not in text()[p:], "no sheet for a tap")
send("frames 5", "screenshot %s/chip.png" % out)

# Details: placed, scrolled, closed by X, by a swipe down, by a tap on the world
p = mark()
send('tap Button "shell details"')
wait_log("fp shell: the props sheet", 10, p)
send("frames 10")
d = sheet("Details", p)
print("the Details sheet at", d)
check(d[1] + d[3] <= H and d[1] + d[3] >= H - 12, "the sheet at the screen's foot")
if tall:
    check(d[0] < 12 and d[2] > W - 24 and d[1] >= H * 0.4 - 2, "tall: the lower part, across")
else:
    check(d[0] >= W // 2 - 12 and d[1] >= 60, "wide: the right half, under the bar")
send("screenshot %s/details.png" % out)
def fields(tag):
    return sorted(e[3] for e in targets(tag) if e[0] == "LineEdit" and e[2] >= d[0])
f0 = fields("s0")
sx = d[0] + 12
drag(sx, d[1] + d[3] - 40, sx, d[1] + 70)
f1 = fields("s1")
print("Details' fields' tops before", f0[:3], "after a swipe up", f1[:3])
check(f0 and f1 and f1[0] < f0[0], "a swipe up scrolled the Details")
send("screenshot %s/details_scrolled.png" % out)
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
wait_log("fp shell: the chip shown", 10, p)
p = mark()
send('tap Button "shell details"', "frames 10")
d = sheet("Details", p)
p = mark()
drag(d[0] + d[2] // 3, d[1] + 20, d[0] + d[2] // 3, d[1] + 220)
wait_log(r"fp shell: the sheet closed \(a swipe down\)", 10, p)
p = mark()
send('tap Button "shell details"', "frames 10")
sheet("Details", p)
p = mark()
mouse_tap(*screen((2000, 4700), "vt"))
wait_log(r"fp shell: the sheet closed \(a tap on the world\)", 10, p)
wait_log("fp shell: the chip shown", 10, p)
send("frames 5")
q = text()[p:mark()]
check("fp shell: selected" not in q and "fp shell: the chip hidden" not in q,
      "a tap on the world closed the sheet and changed no selection")

# View: Legend tapped, viewing's own
send("event fp_elec settings v0")
v0 = int(wait_log(r"fp elec settings v0: [^\n]*el_labels=(\d+)", 10)[1])
d = more("View", "palette")
send("screenshot %s/view.png" % out)
for _ in range(3):
    drag(d[0] + 12, d[1] + d[3] - 40, d[0] + 12, d[1] + 70)
p = mark()
send('tap Button "Legend"')
wait_log(r"fp elec: view el_labels \d+ \(viewing's own\)", 10, p)
send("sync 5000", "frames 5", "event fp_elec settings v1")
v1 = int(wait_log(r"fp elec settings v1: [^\n]*el_labels=(\d+)", 10)[1])
print("el_labels", v0, "->", v1)
check(v1 == v0 ^ 128, "Legend flipped for this viewer")
check("refused" not in text()[p:] and "An edit by" not in text()[p:], "no edit sent")
send("frames 5", "screenshot %s/view_legend.png" % out)
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)

# Filter: Walls off, a wall's tap selects nothing; on, it selects the wall
p = mark()
send('tap Button "shell bar electrical"', "frames 10")
wait_log(r"fp shell: the header: [^\n]*lit 2D\n", 10, p)
wx, wy = screen((3000, 4000), "vw")
def filter_walls(state):
    more("Filter", "filter")
    p = mark()
    send('tap Button "Walls"')
    wait_log("fp select filter: walls " + state, 10, p)
    send("frames 5")
    if state == "off":
        send("screenshot %s/filter.png" % out)
    p = mark()
    send('tap Button "sheet close"')
    wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
filter_walls("off")
p = mark()
mouse_tap(wx, wy)
send("frames 5")
q = text()[p:mark()]
check("fp shell: selected" not in q, "Walls filtered out: the wall's tap selected nothing")
filter_walls("on")
p = mark()
mouse_tap(wx, wy)
wait_log(r"fp shell: selected \d+ \(wall\)", 10, p)
print("Walls on again: the wall selected")

# Layouts, Circuits, Tools (Electrical on again for Circuits), the ... menu
for e, pane in (("Layouts", "layouts"), ("Tools", "tools")):
    more(e, pane)
    send("screenshot %s/%s.png" % (out, pane))
    p = mark()
    send('tap Button "sheet close"')
    wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
send('tap Button "shell bar electrical"', "frames 10")
more("Circuits", "circuits")
send("screenshot %s/circuits.png" % out)
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
p = mark()
send('tap Button "shell more"', "frames 5")
ml = wait_log(r"fp shell: the \.\.\. menu: ([^\n]*)", 10, p)[1]
send("frames 5", "screenshot %s/more.png" % out)
print("the ... menu:", ml)
check(ml == "Details, Filter, View, Layouts, Circuits, Tools, Menu", "the ... menu's sheets")
send('tap Button "shell more"', "frames 5")

# The corner: a selection without a sheet: the bar; Details up: Properties
send("event fp_elec view 3000 2250 %d select" % SPAN, "frames 10")
jx, jy = screen(w0["J1"], "v1")
mouse_tap(jx, jy)
send("frames 5")
p = mark()
corner("editing, bar", p)
wait_log(r"fp shell: pixels: [^\n]*, the bar", 20, p)
p = mark()
corner("viewing", p)
wait_log("fp shell viewing", 20, p)
wait_log("fp shell: the chip shown", 10, p)
p = mark()
send('tap Button "shell details"', "frames 10")
sheet("Details", p)
p = mark()
corner("editing, props", p)
m = wait_log(r"fp shell: pixels: [^\n]*", 20, p)
send("frames 10", "event fp_touch_targets ed")
wins = wait_log(r"fp shell: the windows at ([^\n]*) \(ed\)", 10, p)[1]
check(", the bar" not in m[0] and wins.startswith("props "), "Details: editing on Properties (%s)" % wins)
p = mark()
corner("viewing", p)
wait_log("fp shell viewing", 20, p)
wait_log("fp shell: the chip shown", 10, p)
send("frames 5")
check("fp shell: the sheet \"" not in text()[p:mark()], "back to viewing: no sheet, the chip")
# Nothing selected: the split
mouse_tap(*screen((2000, 4700), "vn"))
wait_log("fp shell: the chip hidden", 10, p)
send("frames 5")
p = mark()
corner("editing, split", p)
wait_log("fp shell on", 20, p)
p = mark()
corner("viewing", p)
wait_log("fp shell viewing", 20, p)
send("quit")
PY
	wait
done
echo "PASS: viewing on a touchscreen: the bar, a tap's chip, the Details sheet scrolled and closed by X, a swipe down and a tap on the world, the View sheet's own Legend, the Filter sheet's Walls, the corner button's context"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/*/*.png"; fi
