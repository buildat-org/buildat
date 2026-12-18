#!/bin/bash
# tier: full
# cost: ~2 min (2026-12-01)
# covers: apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_TOUCH_VIEWING] Viewing on a touchscreen (BUILDAT_TOUCH=1, fingers and
# the mouse SDL makes of the first), native, on electrical_exist_check's
# case, a phone in portrait (p412x900) and in landscape (l900x412):
#   - the bar at the foot ([FP_VIEW_BAR]): the view's dropdown (3D and 2D
#     picked in it), the mode's, "Picks: 5 kinds", "..."; the corner button
#     "Start editing" at the top right; the world all but the bar's row;
#   - [FP_TOUCH_MENU_LABEL] the touch bar's Cancel reads Menu, its tap the
#     pause menu; Measure on: Cancel, its tap back to Select (Menu again);
#   - a tap on J1: selected, its Details sheet ([FP_TOUCH_SELECT]); closed,
#     the chip at the world's foot naming it;
#   - its Details sheet (tall: the lower part; wide: the right half, the
#     screen's foot either way): a swipe up scrolls it, X closes it; a swipe
#     down on its head closes it; a tap on the world closes it and selects
#     nothing else (J1 still, the chip back);
#   - the Electrical sheet ("..." Electrical, its View tab): its Legend
#     tapped is viewing's own (the
#     plan's el_labels unchanged at the server, this client's flipped);
#   - the Filter sheet by Picks (its label following the filter, its tap
#     again closing it): Walls off, a tap on a wall (Electrical off)
#     selects nothing; on again, the same tap selects the wall;
#   - Layouts and Tools sheets from "..." (shots);
#   - [FP_VIEW_PALETTE] Structure: its Palette sheet from "...", the tabs
#     Wall types, Slab types, Conditions, Quantities, Energy with no edit
#     button (New/Duplicate/Delete) offered, the last three's targets left
#     of the sheet's scroll bar; a Quantities field's tap focuses nothing
#     and sends nothing;
#   - [FP_TOUCH_MENU_THROUGH] a run under "..."'s Electrical item (tapped
#     there with no menu: selected): the item's tap (a finger and its
#     mouse) opens it and selects nothing; its Circuits tab ([FP_ELEC_TABS]);
#   - the corner button: a selection, no sheet: editing on the bar; Details
#     up: editing on Properties; back to viewing: no sheet, the chip;
#     nothing selected: the split;
#   - Details over J1 (tall): the view moved so J1 is above the sheet; not
#     moved where it is beside it (wide); a check box's tap there sends
#     nothing; a Circuits field's tap focuses nothing;
#   - the View tab's options, the plan's unchanged each time: Circuits
#     (a dropdown) power, Use the plan's, Legend three times; the sheet kept
#     over a rotation and a height's change; another plan's and back: the
#     plan's again;
#   - J1 dragged back under where the sheet comes and tapped again (kept):
#     its Details move the view again; Electrical off closes its sheet;
#   - 3D: a wall under the Details sheet: the view moved, the wall where it
#     says; looking along the floor (pitch 5): turned, the camera kept.
# Shots (KEEP_TMP=1 keeps them): <run>/bar.png chip.png details.png
# details_scrolled.png view.png view_legend.png view_turned.png filter.png
# layouts.png circuits.png sizes.png tools.png more.png details_3d.png
# structure_conditions.png structure_quantities.png structure_energy.png.
#   apps/floorplanner/touch_viewing_check.sh [p412x900 l900x412 p360x800]
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_touch_viewing; t=$CHECK_TMP
for r in ${*:-p412x900 l900x412 p360x800}; do
	mkdir -p "$t/$r"
	mkfifo "$t/$r/fifo"
	# (a window as a person's: a "window" command turns the UI with it)
	BUILDAT_TEST_REAL_WINDOW=1 BUILDAT_TOUCH=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=touchview timeout 300 \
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
def bar_mode(m):
    # [FP_MODE_DROPDOWN] the bar's mode dropdown tapped, m tapped in it
    send('tap DropDownList "shell bar mode"', "wait_log 3000 shell bar mode open",
         "frames 3", 'tap Text "shell bar mode: %s"' % m, "frames 10")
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
    # (the whole line: one read while it is written is cut short)
    m = wait_log(r"fp shell: touch targets \(" + tag + r"\): ([^\n]*)\n", 10)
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
def settings(tag):
    # (this viewer's, the plan's)
    send("frames 3", "event fp_elec settings " + tag)
    m = wait_log(r"fp elec settings %s: ([^\n]*) plan: ([^\n]*)" % tag, 10)
    return [dict(re.findall(r"(\w+)=(-?\d+)", g)) for g in m.groups()]
def surface(tag):
    p = mark()
    send("event fp_elec boxint J1 surface")
    return wait_log(r"fp elec boxint J1 surface: (\d+)", 10, p)[1]
def no_edit(p, what):
    q = text()[p:]
    check("Refused" not in q and "fp notice: error" not in q and "An edit by" not in q,
          what)
def wdrag(x0, y0, x1, y1, steps=20):
    # (the world's: a finger and the mouse SDL makes of it)
    send("mouse_pos %d %d" % (x0, y0), "finger_down 1 %d %d" % (x0, y0),
         "mouse_down left", "frames 2")
    for i in range(1, steps + 1):
        x, y = x0 + (x1 - x0) * i // steps, y0 + (y1 - y0) * i // steps
        send("finger_move 1 %d %d" % (x, y), "mouse_pos %d %d" % (x, y), "frames 1")
    send("frames 3", "mouse_up left", "finger_up 1", "frames 5")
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
# (and a run along z 7000, above the room: put under the "..." menu below)
send("event fp_elec addrun 2 O3|O2|9000 7000|-3000 7000")
wait_log("fp elec: addrun [^\n]* done", 10)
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
# ([FP_VIEW_BAR] at the foot: the view's and the mode's dropdowns, Picks)
BH = H - wv[3]
check(wv == [0, 0, W, H - BH] and 50 <= BH <= 70, "the world all but the bar's row at the foot")
check(re.fullmatch(r"2D \| Electrical \| Picks(: 5 kinds)?", hd[2]), "the bar's buttons: %s" % hd[2])
check(c[0] + c[2] >= W - 12 and c[1] < 20, "the corner at the top right")
tb = targets("bar")
more_b = [e for e in tb if e[0] == "Button" and e[1] == "..."]
check(more_b and more_b[0][3] >= H - BH and more_b[0][2] + more_b[0][4] >= W - 20,
      "... in the bar at its right")
pk = sorted((e for e in tb if e[1] in ("shell view", "shell bar mode") or e[1].startswith("Picks")),
            key=lambda e: e[2])
# (each a touch target, none over the next or "...": a 360 px phone's too,
# Picks' label shortened first)
check(len(pk) == 3 and all(e[3] >= H - BH and e[5] >= 40 and e[4] >= 40 for e in pk) and
      all(a[2] + a[4] <= b[2] for a, b in zip(pk, pk[1:] + more_b)),
      "the dropdowns and Picks in the bar, apart: %s" % pk)
send("screenshot %s/bar.png" % out)
# The view's dropdown: 3D picked, 2D again; open, a tap on the world closes
# it with the view kept
for n in ["3D", "2D"]:
    p = mark()
    send('tap DropDownList "shell view"', "wait_log 3000 shell view open", "frames 3",
         'tap Text "shell view: %s"' % n, "frames 10")
    wait_log(r"fp shell: the header: [^\n]*lit %s\b" % n, 10, p)
p = mark()
send('tap DropDownList "shell view"', "wait_log 3000 shell view open", "frames 3")
mouse_tap(W // 2, 120)
wait_log("shell view closed", 10, p)
check("fp shell: the header:" not in text()[p:mark()], "the view's dropdown closed by a tap outside, the view kept")
# [FP_TOUCH_MENU_LABEL] The touch bar's Cancel with nothing to cancel: Menu,
# its tap the pause menu; Measure on: Cancel, its tap back to Select (a sheet
# up hides the bar)
def esc_b(tag):
    return [e for e in targets(tag) if e[0] == "Button" and e[1] in ("Menu", "Cancel") and
            e[3] < H - BH]
def esc_tap(b):
    mouse_tap(b[0][2] + b[0][4] // 2, b[0][3] + b[0][5] // 2)
b = esc_b("esc0")
check(len(b) == 1 and b[0][1] == "Menu" and H - BH - 20 <= b[0][3] + b[0][5] <= H - BH,
      "the touch bar's Menu, over the bar: %s" % b)
p = mark()
esc_tap(b)
wait_log("Pause menu shown", 10, p)
send('tap Button "Continue (Esc)"', "frames 5")
more("Tools", "tools")
send('tap Button "Measure*"', "frames 5")
if "fp shell: the sheet closed" not in text()[p:]:
    send('tap Button "sheet close"', "frames 5")
b = esc_b("esc1")
check(len(b) == 1 and b[0][1] == "Cancel", "Measure on: the touch bar's Cancel: %s" % b)
p = mark()
esc_tap(b)
send("frames 5")
b = esc_b("esc2")
check(len(b) == 1 and b[0][1] == "Menu" and "Pause menu shown" not in text()[p:],
      "Cancel's tap: Select, Menu again, no pause menu")

# A tap on J1: its Details ([FP_TOUCH_SELECT]); closed, the chip
w0 = where("w0")
jx, jy = screen(w0["J1"], "v0")
p = p_tap = mark()
mouse_tap(jx, jy)
sel = wait_log(r"fp shell: selected (\d+) \(ebox\)", 10, p)[1]
wait_log(r"fp shell: a tap selected %s \(ebox\): Properties" % sel, 10, p)
sheet("Details", p)
p = mark()
send('tap Button "sheet close"')
m = wait_log(r'fp shell: the chip "([^"]*)" at (\d+) (\d+) (\d+) (\d+)', 10, p)
chip = [int(v) for v in m.groups()[1:]]
print("J1 (%s) tapped at %d %d: the chip \"%s\" at %s" % (sel, jx, jy, m[1], chip))
check("J1" in m[1] and "Junction box" in m[1], "the chip names J1")
check(H - BH - 20 <= chip[1] + chip[3] <= H - BH, "the chip at the world's foot, over the bar")
send("frames 5", "screenshot %s/chip.png" % out)

# Details: placed, scrolled, closed by X, by a swipe down, by a tap on the world
p = mark()
send('tap Button "shell details"')
wait_log("fp shell: the props sheet", 10, p)
send("frames 10")
d = sheet("Details", p)
print("the Details sheet at", d)
check(H - BH - 12 <= d[1] + d[3] <= H - BH, "the sheet over the bar at the foot")
if tall:
    check(d[0] < 12 and d[2] > W - 24 and d[1] >= H * 0.4 - 2, "tall: the lower part, across")
else:
    check(d[0] >= W // 2 - 12 and d[1] >= BH, "wide: the right half, under the bar")
mark()
# (the tap's sheet moved it)
moved = last(r"fp shell: the view moved for the sheet: ([^\n]*)", p_tap)
jd = screen(w0["J1"], "vd")
print("J1 at", (jx, jy), "-> %s with the sheet up;" % (jd,), "moved:", moved and moved[1])
if tall:
    check(moved and 0 <= jd[1] <= d[1] - 40, "the view moved: J1 above the sheet")
else:
    check(not moved and jd[0] <= d[0] - 40, "J1 beside the sheet: the view not moved")
send("screenshot %s/details.png" % out)
# A Details check box tapped: nothing (a landscape sheet over the bar is
# short: a wheel step over it brings the box in; a drag flings past it)
sx = d[0] + 12
if not tall:
    send("mouse_pos %d %d" % (sx + 100, d[1] + d[3] // 2), "mouse_wheel -1", "frames 10")
s0 = surface("sf0")
p = mark()
send('tap Button "Surface box*"', "sync 5000", "frames 5")
s1 = surface("sf1")
mark()
no_edit(p, "the check box's tap sent nothing")
check(s0 == s1 and "the sheet closed" not in text()[p:], "Surface box unchanged (%s)" % s1)
def fields(tag):
    return sorted(e[3] for e in targets(tag) if e[0] == "LineEdit" and e[2] >= d[0])
f0 = fields("s0")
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
# The view dragged so J1 is where a sheet comes, J1 tapped again (kept):
# Details move the view again
ex, ey = screen((2000, 4700), "vr")
j = screen(w0["J1"], "vr1")
p = mark()
wdrag(ex, ey, ex + (0 if tall else d[0] + 60 - j[0]), ey + (d[1] + 60 - j[1] if tall else 0))
wait_log("fp editor: the view dragged", 10, p)
jr = screen(w0["J1"], "vr2")
check(jr[1] > d[1] if tall else jr[0] > d[0], "J1 dragged to %s, where the sheet comes" % (jr,))
p = mark()
mouse_tap(*jr)
send("frames 5")
q = text()[p:mark()]
check("fp shell: selected" not in q and "the chip hidden" not in q, "J1 tapped again at %s: kept" % (jr,))
d = sheet("Details", p)
mark()
moved = last(r"fp shell: the view moved for the sheet: ([^\n]*)", p)
jd = screen(w0["J1"], "vr3")
print("J1 dragged to", jr, "tapped again, Details: moved", moved and moved[1], "to", jd)
check(moved and (jd[1] <= d[1] - 40 if tall else jd[0] <= d[0] - 40),
      "the view moved for the re-tapped J1")
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)

# View: viewing's own, change after change; the plan's again
own, plan = settings("v0")
v0 = int(own["el_labels"])
check(own == plan, "the plan's to begin with")
d = more("Electrical", "palette")
p0 = mark()
dd = sorted((e for e in targets("dd") if e[0] == "DropDownList" and e[2] >= d[0] and
             e[1] != "shell bar mode"),
            key=lambda e: e[3])
p = mark()
send('tap DropDownList "*" %d %d' % (dd[0][2] + dd[0][4] // 2, dd[0][3] + dd[0][5] // 2),
     "wait_log 3000 dropdown_", "frames 5", 'tap Text "power"')
wait_log(r"fp elec: view el_circuit -1 \(viewing's own\)", 10, p)
send("frames 5")
own, plan = settings("vc")
check(own["el_circuit"] == "-1" and plan["el_circuit"] == "0",
      "the Circuits dropdown: power for this viewer, all in the plan")
send("screenshot %s/view.png" % out)
p = mark()
send('tap Button "Use the plan\'s"')
wait_log(r"fp elec: view the plan's", 10, p)
own, plan = settings("vp")
check(own == plan, "Use the plan's: the plan's again")
for _ in range(3):
    drag(d[0] + 12, d[1] + d[3] - 40, d[0] + 12, d[1] + 70)
# (Legend three times: each the one before flipped; the plan's unchanged)
for i, want in enumerate((v0 ^ 128, v0, v0 ^ 128)):
    # (at the end again: Use the plan's came above it, or went)
    drag(d[0] + 12, d[1] + d[3] - 40, d[0] + 12, d[1] + 70)
    p = mark()
    send('tap Button "Legend"')
    said = int(wait_log(r"fp elec: view el_labels (\d+) \(viewing's own\)", 10, p)[1])
    send("frames 3")
    own, plan = settings("v%d" % (i + 1))
    print("Legend tap %d: said %d, this viewer's %s, the plan's %s" % (
        i + 1, said, own["el_labels"], plan["el_labels"]))
    check(said == want and int(own["el_labels"]) == want and int(plan["el_labels"]) == v0,
          "Legend tap %d: this viewer's flipped, the plan's not" % (i + 1))
    if i == 0:
        send("frames 5", "screenshot %s/view_legend.png" % out)
no_edit(p0, "no edit sent")
# A rotation and a height's change keep the sheet, placed again
p = mark()
send("window %d %d" % (H, W))
wait_log("fp shell viewing, [^\n]*" + (", wide" if tall else ", tall"), 20, p)
r = sheet("Electrical", p)
send("frames 5", "screenshot %s/view_turned.png" % out)
p = mark()
send("window %d %d" % (W, H - 80))
r2 = sheet("Electrical", p)
p = mark()
send("window %d %d" % (W, H))
r3 = sheet("Electrical", p)
print("the Electrical sheet turned %s, 80 px shorter %s, back %s" % (r, r2, r3))
check(r[1] + r[3] <= W and r2[1] + r2[3] <= H - 80 - BH and r2[1] + r2[3] >= H - 92 - BH and
      r3[1] + r3[3] >= H - 12 - BH and "the sheet closed" not in text()[p0:],
      "the sheet kept over a rotation and a height's change, placed again")
# Electrical off: the Electrical sheet closes with it
p = mark()
bar_mode("Floor")
wait_log(r"fp shell: the header: [^\n]*lit 2D\n", 10, p)
wait_log(r"fp shell: the sheet closed \(no longer offered\)", 10, p)

# Filter: Walls off, a wall's tap selects nothing; on, it selects the wall
wx, wy = screen((3000, 4000), "vw")
def filter_walls(state):
    # ([FP_VIEW_BAR] by the bar's Picks, its label following the filter;
    # its tap again closes the sheet; over another sheet, the Filter in its
    # place)
    if state == "off":
        more("Tools", "tools")
    p = mark()
    send('tap Button "shell picks"', "frames 10")
    wait_log("fp shell: the filter sheet", 10, p)
    sheet("Filter", p)
    p = mark()
    send('tap Button "Walls"')
    wait_log("fp select filter: walls " + state, 10, p)
    wait_log("fp shell: Picks: " + ("all but walls, nodes" if state == "off" else "all but nodes"), 10, p)
    send("frames 5")
    if state == "off":
        send("screenshot %s/filter.png" % out)
    p = mark()
    send('tap Button "shell picks"')
    wait_log(r"fp shell: the sheet closed \(Picks\)", 10, p)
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

# Layouts, Tools, Electrical's Circuits tab (Electrical on again), the ... menu
for e, pane in (("Layouts", "layouts"), ("Tools", "tools")):
    more(e, pane)
    send("screenshot %s/%s.png" % (out, pane))
    p = mark()
    send('tap Button "sheet close"')
    wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
# [FP_VIEW_PALETTE] Structure: the palette from "...", its results tabs,
# no edit offered (a type's New/Duplicate/Delete hidden, a field's tap
# focusing nothing)
p = mark()
bar_mode("Structure")
wait_log("fp design mode: structure", 10, p)
d = more("Palette", "palette")
EDITS = ("New wall type", "New floor type", "New ceiling type", "Duplicate",
         "Delete this wall type", "Delete this slab type")
def in_sheet(tag):
    # (the sheet as tall as its tab needs: placed again by a tab's tap)
    global d
    ts = targets(tag)
    d = [int(v) for v in last(r'fp shell: the sheet "Palette" at (\d+) (\d+) (\d+) (\d+)').groups()]
    return [e for e in ts if e[2] >= d[0] and e[3] >= d[1]]
def held(x, y, dy):
    # (a finger's drag by dy, held still before it is lifted: no fling)
    send("finger_down 1 %d %d" % (x, y), "frames 2")
    for k in range(1, 11):
        send("finger_move 1 %d %d" % (x, y + dy * k // 10), "frames 2")
    send("frames 10", "finger_up 1", "frames 10")
TABS = {"slabs": "Slab types", "conditions": "Conditions", "quantities": "Quantities",
        "energy": "Energy"}
for tab in ("walls", "slabs", "conditions", "energy", "quantities"):
    if tab != "walls":
        p = mark()
        send('tap Button "%s"' % TABS[tab])
        wait_log("fp structure: tab " + tab, 10, p)
        send("frames 10")
    ts = in_sheet("st" + tab)
    bs = [e[1] for e in ts if e[0] == "Button"]
    print("Structure's %s tab, a viewer's: %s" % (tab, bs))
    check("Quantities" in bs and "Energy" in bs and not set(bs) & set(EDITS),
          "a viewer's Structure palette, %s: its tabs, no edit buttons" % tab)
    if tab in ("walls", "slabs"):
        continue
    # (the pane's rows fitted to its width: each target in the sheet's view,
    # under its head's X, ends left of the view's scroll bar, or of the
    # sheet's edge with none)
    sb = [e for e in ts if e[0] == "ScrollBar" and e[3] < d[1] + d[3]]
    edge = sb[0][2] if sb else d[0] + d[2]
    off = [e for e in ts if e[0] != "ScrollBar" and e[1] != "X" and
           e[3] < d[1] + d[3] and e[2] + e[4] > edge]
    send("screenshot %s/structure_%s.png" % (out, tab))
    check(not off, "Structure's %s tab within the sheet (right edge %d): past it %s" % (
          tab, edge, off))
    if tab == "quantities":
        fs = [e for e in ts if e[0] == "LineEdit" and e[3] + e[5] <= d[1] + d[3]]
        if not fs:
            # (a landscape sheet's under its tab rows: scrolled 100 px to it)
            held(d[0] + 12, d[1] + d[3] - 40, -100)
            fs = [e for e in in_sheet("qs") if e[0] == "LineEdit" and
                  e[3] + e[5] <= d[1] + d[3]]
        check(fs, "a field (Waste %) in Quantities")
        p = mark()
        mouse_tap(fs[0][2] + fs[0][4] // 2, fs[0][3] + fs[0][5] // 2)
        send("sync 5000", "frames 5", "event fp_touch_targets qf")
        fo = wait_log(r"fp shell: the focus \(qf\): ([^\n]*)", 10, p)[1]
        no_edit(p, "Quantities: a field's tap sent nothing")
        check(fo != "LineEdit", "Quantities read-only: no field focused")
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
bar_mode("Electrical")
# [FP_TOUCH_MENU_THROUGH] A run under the "..." menu's Electrical item: the
# item's tap (a finger and the mouse SDL makes of it) opens it and
# selects nothing; the same tap with no menu selects the run. (Nothing
# selected, the menu as measured: no Details in it)
send("event fp_elec view 3000 2250 %d select" % SPAN, "frames 10")
p = mark()
send('tap Button "shell more"', "frames 5")
wait_log(r"fp shell: the \.\.\. menu shown at", 10, p)
ci = [e for e in targets("mc") if e[0] == "Button" and e[1] == "Electrical"]
send('tap Button "shell more"', "frames 5")
check(len(ci) == 1 and ci[0][3] + ci[0][5] < H - BH,"the ... menu's Electrical over the world: %s" % ci)
cx, cy = ci[0][2] + ci[0][4] // 2, ci[0][3] + ci[0][5] // 2
# (the plan's 3000 7000, on the run, under it)
mw = world()
k = SPAN / mw[3]
mv = "event fp_elec view %d %d %d select" % (round(3000 - (cx - mw[0] - mw[2] / 2) * k),
                                            round(7000 + (cy - mw[1] - mw[3] / 2) * k), SPAN)
send(mv, "frames 10")
p = mark()
mouse_tap(cx, cy)
check(wait_log(r"fp shell: selected \d+ \((\w+)\)", 10, p)[1] == "erun",
      "the run under the menu's Electrical (%d %d) tapped with no menu: selected" % (cx, cy))
send(mv, "frames 10")
p = mark()
send('tap Button "shell more"', "frames 5")
wait_log(r"fp shell: the \.\.\. menu: ", 10, p)
mouse_tap(cx, cy)
wait_log("fp shell: the palette sheet", 10, p)
send("frames 10")
d = sheet("Electrical", p)
send("event fp_elec sel mt")
s = wait_log(r"fp elec sel mt: ([^\n]*)", 10, p)[1]
check(s == "none" and "fp shell: selected" not in text()[p:],
      "the menu's Electrical tapped over the run: shown, nothing selected (%s)" % s)
# ([FP_ELEC_TABS] its Circuits tab; the sheet kept scrolled where the View
# tab's Legend was: dragged back to the tabs 150 px at a time, held still
# before the finger is lifted (no fling): a drag down begun at its top
# would close it)
for i in range(10):
    if any(e[0] == "Button" and e[1] == "Circuits" and e[3] >= d[1]
           for e in targets("ct%d" % i)):
        break
    send("finger_down 1 %d %d" % (d[0] + 12, d[1] + 90), "frames 2")
    for k in range(1, 11):
        send("finger_move 1 %d %d" % (d[0] + 12, d[1] + 90 + 15 * k), "frames 2")
    send("frames 10", "finger_up 1", "frames 10")
p = mark()
send('tap Button "Circuits"')
wait_log("fp elec: tab circuits", 10, p)
send("frames 10", "screenshot %s/circuits.png" % out)
# (read-only: a field's tap focuses nothing and sends nothing)
def circuit_fields(tag):
    return [e for e in targets(tag) if e[0] == "LineEdit" and e[2] >= d[0] and
            d[1] + 70 <= e[3] and e[3] + e[5] <= d[1] + d[3]]
fs = circuit_fields("cr")
scrolled = not fs
if not fs:
    drag(d[0] + 12, d[1] + d[3] - 40, d[0] + 12, d[1] + 90)
    fs = circuit_fields("cr2")
check(fs, "a field in the Circuits sheet")
p = mark()
mouse_tap(fs[0][2] + fs[0][4] // 2, fs[0][3] + fs[0][5] // 2)
send("sync 5000", "frames 5", "event fp_touch_targets cf")
fo = wait_log(r"fp shell: the focus \(cf\): ([^\n]*)", 10, p)[1]
no_edit(p, "Circuits: a field's tap sent nothing")
print("Circuits: a field (%s) tapped, the focus %s" % (fs and fs[0][1], fo))
check(fo != "LineEdit", "Circuits read-only: no field focused")
# [FP_SETTINGS_TO_MODES] The Sizes page read-only as well
# (the tabs scrolled back into the sheet first; a drag down unscrolled
# would close it)
if scrolled:
    for i in range(2):
        if i and any(e[1] == "Sizes" and e[3] >= d[1] + 50 for e in targets("sz%d" % i)):
            break
        drag(d[0] + 12, d[1] + 90, d[0] + 12, d[1] + d[3] - 40)
send('tap Button "Sizes"', "frames 10")
send("screenshot %s/sizes.png" % out)
fs = circuit_fields("sz")
check(fs, "a field in the Sizes page")
p = mark()
mouse_tap(fs[0][2] + fs[0][4] // 2, fs[0][3] + fs[0][5] // 2)
send("sync 5000", "frames 5", "event fp_touch_targets sf")
fo = wait_log(r"fp shell: the focus \(sf\): ([^\n]*)", 10, p)[1]
no_edit(p, "Sizes: a field's tap sent nothing")
check(fo != "LineEdit", "Sizes read-only: no field focused")
send('tap Button "Circuits"', "frames 5")
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
# (a selection for Details in it)
send("event fp_elec pick J1", "frames 5")
p = mark()
send('tap Button "shell more"', "frames 5")
ml = wait_log(r"fp shell: the \.\.\. menu: ([^\n]*)", 10, p)[1]
send("frames 5", "screenshot %s/more.png" % out)
print("the ... menu:", ml)
check(ml == "Details, Filter, Electrical, Layouts, Tools, Menu, Copy, Look: flat, Next user's view (greyed)",
      "the ... menu's sheets and [FP_MORE_MENU] actions, viewing's: no edits")
send('tap Button "shell more"', "frames 5")

# The corner: a selection without a sheet: the bar; Details up: Properties
send("event fp_elec view 3000 2250 %d select" % SPAN, "frames 10")
jx, jy = screen(w0["J1"], "v1")
mouse_tap(jx, jy)
# (its tap's Details closed)
send("frames 5", 'tap Button "sheet close"', "frames 5")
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

# Another plan's and back: this viewer's own View options gone
own, plan = settings("pb")
check(own != plan, "this viewer's own Legend before leaving the plan")
p = mark()
send('tap Button "shell more"', "frames 5", 'tap Button "menu Menu"',
     "wait_log 5000 Pause menu shown", "frames 3", 'mouse_pos Button "Keys..."')
# (the menu taller than a landscape phone: its end)
send(*["mouse_wheel -1\nframes 1"] * 12)
send("frames 3", 'tap Button "Other plan..."',
     "wait_log 10000 Plan picker:", "frames 3", 'tap Button "plan touchview"')
wait_log("Entered the plan touchview", 30, p)
wait_log("fp shell viewing", 20, p)
own, plan = settings("pe")
check(own == plan, "back in the plan: the plan's View options")

# 3D: the wall at the room's foot tapped, its Details sheet over it: the view
# moved so it is above (tall) or beside (wide) the sheet; a tap there keeps it
send("event fp_elec view 3000 2250 %d select" % SPAN, "frames 10")
p = mark()
bar_mode("Floor")
wait_log(r"fp shell: the header: [^\n]*lit 2D\n", 10, p)
wx, wy = screen((3000, 0), "v3")
# (3D here: looking down at the plan view's middle)
more("Tools", "tools")
p = mark()
send('tap Button "3D (here)"', "frames 10")
wait_log(r"fp shell: the header: [^\n]*lit 3D\n", 10, p)
if "fp shell: the sheet closed" not in text()[p:]:
    send('tap Button "sheet close"')
    wait_log(r"fp shell: the sheet closed", 10, p)
send("frames 10", "screenshot %s/3d.png" % out, "event fp_view v3d")
p = mark()
mouse_tap(wx, wy + 3)
wait_log(r"fp shell: selected \d+ \(wall\)", 10, p)
# (its tap's Details)
send("frames 10")
d = sheet("Details", p)
mark()
m = last(r"fp shell: the view moved for the sheet: (\d+) (\d+) to (\d+) (\d+)", p)
print("3D: the wall tapped at", (wx, wy + 3), "; moved:", m and m.groups())
check(m, "3D: the view moved for the sheet")
send("frames 5", "screenshot %s/details_3d.png" % out)
tx, ty = int(m[3]), int(m[4])
check(ty <= d[1] - 40 if tall else tx <= d[0] - 40, "3D: the wall's tap above or beside the sheet")
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
p = mark()
mouse_tap(tx, ty)
send("frames 5")
q = text()[p:mark()]
check("fp shell: selected" not in q and "the chip hidden" not in q,
      "3D: the wall where the view moved it")
# (the re-tap's Details, if it was on the wall, closed)
mark()
if "fp shell: a tap selected" in text()[p:]:
    p = mark()
    send('tap Button "sheet close"')
    wait_log(r"fp shell: the sheet closed \(X\)", 10, p)

# 3D looking along the floor (pitch 5, the eye 1.6 m up): the wall low under
# the sheet; the view turned, the camera where it was (not under the floor)
def cam3(tag):
    send("frames 2", "event fp_view " + tag)
    m = wait_log(r"fp_view \(%s\): 3d: the camera at (-?[\d.]+), (-?[\d.]+), (-?[\d.]+) m, "
                 r"yaw (-?[\d.]+), pitch (-?[\d.]+)" % tag)
    return [float(v) for v in m.groups()]
send("event fp_elec cam3d 3000 1600 -3000 0 5", "frames 10")
c0 = cam3("lo0")
lx, ly = (W // 2, H * 6 // 10) if tall else (W * 62 // 100, H * 55 // 100)
p = mark()
mouse_tap(lx, ly)
send("frames 10", "screenshot %s/3d_low.png" % out)
q = text()[p:mark()]
check("fp shell: the chip hidden" not in q, "3D low: the wall tapped at %d %d" % (lx, ly))
d = sheet("Details", p)
mark()
m = last(r"fp shell: the view moved for the sheet: (\d+) (\d+) to (\d+) (\d+)", p)
c1 = cam3("lo1")
print("3D low: the camera", c0, "->", c1, "; moved:", m and m.groups())
check(m and c1[:3] == c0[:3] and (c1[4] > c0[4] if tall else c1[3] != c0[3]),
      "3D low: the view turned (down, aside), the camera kept above the floor")
send("frames 5", "screenshot %s/details_3d_low.png" % out)
tx, ty = int(m[3]), int(m[4])
p = mark()
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed \(X\)", 10, p)
p = mark()
mouse_tap(tx, ty)
send("frames 5")
q = text()[p:mark()]
check("fp shell: selected" not in q and "the chip hidden" not in q,
      "3D low: the wall where the view turned it")
send("quit")
PY
	wait
done
echo "PASS: viewing on a touchscreen: the bar, a tap's chip, the Details sheet moved off J1, scrolled, read-only and closed by X, a swipe down and a tap on the world, the View sheet's own options and the plan's again, kept over a rotation, the Filter sheet's Walls, Structure's palette read-only, the ... menu's tap not through to a run under it, read-only Circuits, the corner button's context, 3D's move"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/*/*.png"; fi
