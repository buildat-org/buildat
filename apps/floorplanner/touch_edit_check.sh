#!/bin/bash
# tier: full
# cost: ~2 min (2026-12-01)
# covers: apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/init.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/tool_electrical_check.lua
# [FP_TOUCH_EDIT] Editing on a touchscreen (BUILDAT_TOUCH=1, fingers and
# the mouse SDL makes of the first), native, on electrical_exist_check's
# case in 2D, a phone in portrait (p412x900) and in landscape (l900x412):
#   - the corner button: "Start editing" viewing and "Stop editing"
#     editing at the screen's top right, the same right edge and top; in
#     landscape the header's "..." left of it;
#   - the divider dragged by the header's empty part: its frame times
#     (logged; printed; p95 under 100 ms, loose: a host's load), no layout
#     line logged during it, and the plan's scale (mm a pixel) the same
#     after it;
#   - a tap on the grip: the bar (the world all but the header's row),
#     again: the split as dragged;
#   - [FP_TOUCH_MENU_LABEL] the foot's last button: Menu with Select,
#     Cancel with the Box tool, its rect the same, no layout line;
#   - leaving editing: "N edits made", N the shell's count;
# portrait only:
#   - Start editing opens on what was looked at: J1 selected (its chip),
#     the bar; with the Details sheet open, the Properties pane; Stop
#     editing from it: viewing without a sheet;
#   - a drag begun on the Lamp (not selected) moves the view, not it; one
#     on J1 (selected) moves J1; the edit line "Moved Junction box J1 by
#     N mm", its Undo puts it back; a box placed by a tap with the Box
#     tool: "Placed Junction box N", its Undo takes it away; Undo's count
#     up by one and down again each time;
#   - a swipe begun on a check box in Properties toggles nothing; a tap
#     on it does (an edit line), undone; a swipe on it that a second finger
#     interrupts leaves it working (a tap toggles it); a tap at once after
#     a swipe, the pane still gliding, presses nothing; a dropdown opened
#     by a tap and closed by another (ui_utils' lines), then a swipe begun
#     on it opens nothing;
#   - in the bar, Electrical off: two voxel volumes 100 mm apart, the one
#     selected; a drag begun on the other within the selection's leeway
#     (24 px; 19 here) moves the view, not the selection (on dev it moved
#     the selection);
#   - editing again: an undo of an edit made before is a change (the count
#     1), its redo none (0), "1 edit made" on leaving; twice J1 nudged by
#     the Right key in an editing time of its own, the selection kept: "1
#     edit made" each time (the keys' merge into one undo step keeps off an
#     entry from before editing began): the second nudge's Undo puts J1
#     back by that nudge only;
#   - [FP_TOUCH_RUN_HANDLES] the run Main board-O3 selected: its middle
#     handle drawn edged in white, the orange over it, 18-26 CSS px across
#     (fp_elec selhandles); a finger's drag from it adds a point to the run (undone).
#   - [FP_TOUCH_SELECT] a room added; viewing: a tap on it opens Properties
#     (its name's label amber), a drag on it then moves the view, not it; a
#     tap on a voxel volume (in Floor) opens Properties; editing on the bar: the
#     volume's tap keeps the bar, the room's opens Properties; Electrical:
#     a drag on the selected room moves the view, its Floor cavity changes
#     (J1, a box, still moves in Electrical: above); a mouse (d1200x800):
#     editing, Floor, a drag on the selected room moves it; viewing, a drag
#     on it selects by a box and moves nothing.
# Shots (KEEP_TMP=1 keeps them): <run>/viewing.png, editing.png, bar.png,
# room_selected.png, room_editing.png.
#   apps/floorplanner/touch_edit_check.sh [p412x900 l900x412]
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_touch_edit; t=$CHECK_TMP
for r in ${*:-p412x900 l900x412 d1200x800}; do
	mkdir -p "$t/$r"
	mkfifo "$t/$r/fifo"
	# (d<w>x<h>: a mouse, the desktop's layout: [FP_TOUCH_SELECT]'s drags only)
	touch=1; [ "${r#d}" != "$r" ] && touch=0
	BUILDAT_TOUCH=$touch BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=touchedit timeout 300 \
		"$here/Build/bin/buildat" -o launch_ui=launch_menu -w "${r#?}" -u 1 -l 3 \
		-o sound_mute=1 -C "$t/$r/c" -D "$t/$r/u" -a app/floorplanner/play -c - \
		> "$t/$r/f.log" 2>&1 < "$t/$r/fifo" &
	CHECK_PIDS+=($!)
	python3 -I - "$t/$r/f.log" "$t/$r/fifo" "$t/$r" "$r" <<'PY' || fail "$r ($t/$r/f.log)"
import re, sys, time
log, fifo, out, run = sys.argv[1:5]
tall = run.startswith("p")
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
    # A point in the log: what comes after it is what the next steps did
    global n_ev
    n_ev += 1
    send("frames 3", "event fp_view m%d" % n_ev)
    return wait_log(r"fp_view \(m%d\): ([^\n]*)" % n_ev).end()
def check(ok, what):
    print(("ok: " if ok else "FAILED: ") + what, flush=True)
    if not ok:
        fail(what)
def corner(after):
    m = wait_log(r'fp shell: the corner "([^"]+)" at (\d+) (\d+) (\d+) (\d+)', 10, after)
    return m[1], [int(v) for v in m.groups()[1:]]
def world():
    mark()
    m = last(r"fp shell: pixels: the world (\d+) (\d+) (\d+) (\d+)")
    return [int(v) for v in m.groups()]
def header(after=0):
    m = wait_log(r"fp shell: the header: [^\n]*the empty part (-?\d+) to (-?\d+) at (\d+)",
                 10, after)
    return int(m[1]), int(m[2]), int(m[3])
def count():
    return int(last(r"fp shell: edits since editing began: (\d+)")[1])
def mouse_tap(x, y):
    send("mouse_pos %d %d" % (x, y), "finger_down 1 %d %d" % (x, y), "mouse_down left",
         "frames 2", "mouse_up left", "finger_up 1", "frames 5")
def drag(x0, y0, x1, y1, steps=20):
    send("mouse_pos %d %d" % (x0, y0), "finger_down 1 %d %d" % (x0, y0),
         "mouse_down left", "frames 2")
    for i in range(1, steps + 1):
        x, y = x0 + (x1 - x0) * i // steps, y0 + (y1 - y0) * i // steps
        send("finger_move 1 %d %d" % (x, y), "mouse_pos %d %d" % (x, y), "frames 1")
    send("frames 3", "mouse_up left", "finger_up 1", "frames 5")
def grip_tap():
    a, b, y = header()
    p = mark()
    mouse_tap((a + b) // 2, y)
    return wait_log(r"fp shell: the grip tapped: (the bar|the split)", 10, p)[1]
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
    # A plan point (mm) on the screen (pixels): the world's middle is the
    # view's, its height the span, +z up
    cx, cz, span = view(tag)
    wx, wy, ww, wh = world()
    k = span / wh
    return round(wx + ww / 2 + (p[0] - cx) / k), round(wy + wh / 2 - (p[1] - cz) / k)

send("wait_log 60000 Entered the plan", "frames 5")
wait_log(": Entered the plan", 120)
if run.startswith("d"):
    # [FP_TOUCH_SELECT] A mouse: editing, Electrical off, a drag on the
    # selected room moves it; viewing, a drag on it is a box's selection
    W, H = [int(v) for v in run[1:].split("x")]
    def at(pt, tag):
        cx, cz, span = view(tag)
        k = span / H
        return round(W / 2 + (pt[0] - cx) / k), round(H / 2 - (pt[1] - cz) / k)
    def mdrag(x0, y0, x1, y1):
        send("mouse_pos %d %d" % (x0, y0), "frames 2", "mouse_down left", "frames 2")
        for i in range(1, 11):
            send("mouse_pos %d %d" % (x0 + (x1 - x0) * i // 10, y0 + (y1 - y0) * i // 10),
                 "frames 1")
        send("frames 3", "mouse_up left", "frames 5")
    def mode(m, priv):
        p = mark()
        send('click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
             'click Text "fp_mode: %s"' % m)
        wait_log(r"Privileges: [^\n]*" + priv, 20, p)
        send("frames 5")
    mode("Editing", r"\bedit\b")
    send("event fp_room 0 0 6000 4000", "sync 5000",
         "event fp_elec view 3000 2000 8000 select", "event fp_elec electrical 0", "frames 10")
    RP = (2400, 2600)
    x, y = at(RP, "d0")
    p = mark()
    send("mouse_pos %d %d" % (x, y), "frames 2", "mouse_down left", "frames 2",
         "mouse_up left", "frames 5")
    mdrag(x, y, x + 50, y)
    m = wait_log(r"fp edit line: (Moved [^\n]*)", 10, p)
    print("Floor, editing, a drag on the selected room:", m[1])
    mode("Viewing", "can_edit manage")
    x, y = at(RP, "d1")
    send("mouse_pos %d %d" % (x, y), "frames 2", "mouse_down left", "frames 2",
         "mouse_up left", "frames 5")
    v0 = view("d2")
    p = mark()
    mdrag(x, y, x + 60, y + 40)
    m = wait_log(r"fp editor: a box selected (\d+)", 10, p)
    send("sync 5000", "frames 5")
    q = text()[p:]
    print("viewing, a mouse's drag on the selected room: a box selected", m[1])
    check("fp edit line" not in q and view("d3") == v0,
          "viewing: the mouse's drag on the room a box's selection, nothing moved")
    send("quit")
    sys.exit(0)
# Viewing: the corner button, then editing with nothing selected (the split)
send("frames 5")
c0 = corner(0)
send("screenshot %s/viewing.png" % out)
p = mark()
send('tap Button "shell corner"')
wait_log("fp shell: the corner: to editing, split", 10, p)
wait_log("fp shell on", 20, p)
c1 = corner(p)
print("the corner viewing", c0, "editing", c1)
check(c0[0] == "Start editing" and c1[0] == "Stop editing", "the corner's labels")
check(c0[1][0] + c0[1][2] == c1[1][0] + c1[1][2] and c0[1][1] == c1[1][1] and
      c1[1][0] + c1[1][2] >= int(run[1:].split("x")[0]) - 12, "the corner at the same top right")
for wl in ("0 0 6000 0", "0 0 0 4000", "6000 0 6000 4000", "0 4000 6000 4000"):
    send("event fp_wall " + wl, "sync 5000")
send("event fp_elec existcase")
wait_log("fp elec: existcase", 20)
send("sync 5000", "event fp_elec view 3000 2250 6000 select", "frames 10")
send("screenshot %s/editing.png" % out)
if not tall:
    more = [e for e in targets("land") if e[0] == "Button" and e[1] == "..."]
    print("the header's ...", more)
    check(more and more[0][2] + more[0][4] <= c1[1][0], "... left of the corner")

# The divider dragged: its frame times, nothing laid out meanwhile, the
# plan's scale kept
a, b, y = header()
w0 = world()
s0 = view("d0")[2] / w0[3]
x0 = (a + b) // 2
p = mark()
if tall:
    drag(x0, y, x0, y - 150, 40)
else:
    drag(x0, y, x0 - 150, y, 40)
m = wait_log(r"fp shell: the divider dragged: frames p50 ([\d.]+) p95 ([\d.]+) ms \((\d+)", 10, p)
print("the divider drag's frames: p50 %s p95 %s ms, %s frames" % m.groups())
check(float(m[2]) < 100, "the divider drag's frames p95 under 100 ms")
q = text()[p:p + m.start()]
check("fp shell: pixels" not in q and "fp shell: the header" not in q,
      "nothing laid out and logged during the drag")
send("frames 5")
w1 = world()
s1 = view("d1")[2] / w1[3]
print("the world", w0, "->", w1, "; mm a pixel %.3f -> %.3f" % (s0, s1))
check(w1 != w0 and abs(s1 - s0) < s0 * 0.01, "the drag resized the world and kept the scale")
# The grip: the bar and back
check(grip_tap() == "the bar", "the grip's tap: the bar")
send("frames 5", "screenshot %s/bar.png" % out)
wb = world()
print("the bar's world", wb)
check(wb[2] == int(run[1:].split("x")[0]) and wb[3] == int(run[1:].split("x")[1]) - 60,
      "the bar: the world all but the header's row")
check(grip_tap() == "the split", "the grip's tap again: the split")
send("frames 5")
check(world() == w1, "the split as dragged: %s" % world())
# [FP_TOUCH_MENU_LABEL] The foot's last button: Menu with Select, Cancel with
# a tool; the same rect, nothing laid out again
def foot(tag):
    return [e for e in targets(tag) if e[0] == "Button" and e[1] in ("Menu", "Cancel")]
send("event fp_elec view 3000 2250 6000 select", "frames 5")
f0 = foot("ft0")
p = mark()
send("event fp_elec view 3000 2250 6000 ebox 0 1", "frames 5")
f1 = foot("ft1")
q = text()[p:]
send("event fp_elec view 3000 2250 6000 select", "frames 5")
print("the foot's last button: Select", f0, "; the Box tool", f1)
check(len(f0) == 1 and f0[0][1] == "Menu", "Select: the foot reads Menu")
check(len(f1) == 1 and f1[0][1] == "Cancel" and f1[0][2:] == f0[0][2:],
      "the Box tool: the foot reads Cancel, in Menu's rect")
check("fp shell: pixels" not in q, "the flip laid nothing out again")

if tall:
    # Moves: the Lamp (not selected) dragged moves the view; J1 (selected) moves
    # (the case's toasts gone first: their buttons over the Lamp, [FP_NOTICES])
    send("event fp_notices seconds 0", "frames 3", "event fp_notices seconds 20")
    w0 = where("w0")
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec pick J1", "frames 10")
    lx, ly = screen(w0["Lamp"], "v0")
    p = mark()
    drag(lx, ly, lx + 80, ly + 40)
    wait_log("fp editor: the view dragged", 10, p)
    w1 = where("w1")
    check(w1["Lamp"] == w0["Lamp"] and w1["J1"] == w0["J1"],
          "a drag on the Lamp moved the view, not it: %s" % (w1["Lamp"],))
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec pick J1", "frames 10")
    n0 = count()
    jx, jy = screen(w0["J1"], "v1")
    p = mark()
    drag(jx, jy, jx + 70, jy)
    m = wait_log(r"fp edit line: (Moved Junction box J1 by \d+ mm)", 10, p)
    send("sync 5000", "frames 5")
    w2 = where("w2")
    print("J1", w0["J1"], "->", w2["J1"], ";", m[1], "; edits", n0, "->", count())
    check(w2["J1"][0] > w0["J1"][0] + 500, "the drag on J1 moved it")
    check(count() == n0 + 1, "the move counted")
    p = mark()
    send('tap Button "edit line undo"', "sync 5000")
    wait_log(r"fp edit line: Undone: Moved Junction box J1", 10, p)
    send("frames 5")
    check(where("w3")["J1"] == w0["J1"] and count() == n0, "the edit line's Undo put J1 back")
    # A box placed by a tap with the Box tool, and its Undo
    send("event fp_elec view 3000 2250 6000 ebox 0 1", "frames 10")
    bx, by = screen((3000, 1000), "v2")
    p = mark()
    mouse_tap(bx, by)
    m = wait_log(r"fp edit line: (Placed Junction box \S+)", 10, p)
    send("sync 5000", "frames 5")
    nb = len(where("w4"))
    print(m[1], "; boxes", len(w0), "->", nb, "; edits", count())
    check(nb == len(w0) + 1 and count() == n0 + 1, "the tap placed a box, counted")
    p = mark()
    send('tap Button "edit line undo"', "sync 5000")
    wait_log(r"fp edit line: Undone: Placed Junction box", 10, p)
    send("frames 5")
    check(len(where("w5")) == len(w0) and count() == n0, "its Undo took it away")
    # [FP_TOUCH_RUN_HANDLES] A selected run's middle handle: edged in white
    # off the run's line, the orange over the white, 20 CSS px across; a
    # finger's drag from it adds a point.
    # (By a dump, not a screenshot: a native drive's one viewport fills its
    # frame, apply_preferred_viewports, so its picture of the split is
    # stretched off where the world rect puts the plan)
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec pickrun Main board|O3",
         "frames 10")
    p = mark()
    send("event fp_elec selhandles h0")
    m = wait_log(r"fp elec selhandles h0: white (\d+)", 10, p)
    check(int(m[1]) > 0, "the selected run's handle edged in white (white lines drawn)")
    m = wait_log(r"fp elec selhandles h0: white (\d+), (\d+) after, at (-?\d+) (-?\d+) mm, "
                 r"([\d.]+) x ([\d.]+) px, density ([\d.]+)", 10, p)
    hw, hh, sc = float(m[5]), float(m[6]), float(m[7])
    hx, hy = screen((int(m[3]), int(m[4])), "v3")
    wx, wy, ww, wh = world()
    print("the run's middle handle: %s white lines, %s after, %.1f x %.1f px at %d %d, "
          "density %.2f" % (m[1], m[2], hw, hh, hx, hy, sc))
    check(int(m[2]) > 0, "the orange drawn over the white")
    check(18 * sc <= min(hw, hh) and max(hw, hh) <= 26 * sc,
          "the middle handle some 20 CSS px across")
    check(wx < hx < wx + ww and wy < hy < wy + wh, "the handle in the world")
    p = mark()
    drag(hx, hy, hx + 40, hy - 40)
    send("sync 5000", "frames 5", "event fp_elec where r0")
    pts = wait_log(r"fp elec where r0: run Main board-O3: pts ([^\n]*)", 10, p)[1]
    check(len(pts.split()) == 2, "the drag from it added a point: %s" % pts)
    send("event fp_elec undo", "sync 5000", "frames 5")
    # A swipe begun on a check box in J1's Properties toggles nothing; a tap does
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec pick J1", "frames 10")
    pr = [int(v) for v in last(r"fp shell: pixels: [^\n]*the pane (\d+) (\d+) (\d+) (\d+)").groups()]
    # (panel.check's: a Button with no text of its own, the pane's width)
    boxes = [e for e in targets("checks") if e[0] == "Button" and e[1] == "" and
             e[4] > 200 and pr[1] + 60 < e[3] and e[3] + e[5] < pr[1] + pr[3]]
    check(boxes, "a check box in J1's Properties: %s" % boxes)
    cb = min(boxes, key=lambda e: e[3])
    cx, cy = cb[2] + cb[4] // 2, cb[3] + cb[5] // 2
    # (the tap first: the swipe scrolls the pane)
    p = mark()
    send("tap %d %d" % (cx, cy), "frames 5")
    m = wait_log(r"fp edit line: (Junction box J1: \w+ \d+ -> \d+)", 10, p)
    print("the tap on the check box at", cb[2:], ":", m[1])
    p = mark()
    send('tap Button "edit line undo"', "sync 5000")
    wait_log(r"fp edit line: Undone: Junction box J1", 10, p)
    send("frames 5")
    # A second finger during the swipe: the check box works again after
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec pick J1", "frames 10")
    p = mark()
    send("finger_down 1 %d %d" % (cx, cy), "frames 2")
    for i in range(1, 4):
        send("finger_move 1 %d %d" % (cx + 8 * i, cy), "frames 2")
    # (the second on the name field's label: a tap there does nothing)
    nf = [e for e in targets("f2") if e[0] == "LineEdit" and e[1] == "J1"][0]
    send("finger_down 2 %d %d" % (pr[0] + 12, nf[3] + nf[5] // 2), "frames 2", "finger_up 2",
         "frames 2", "finger_up 1", "frames 10", "sync 5000")
    p2 = mark()
    q = text()[p:p2]
    check("fp edit line" not in q, "a swipe with a second finger toggled nothing")
    p = mark()
    send("tap %d %d" % (cx, cy), "frames 5")
    wait_log(r"fp edit line: Junction box J1: \w+ \d+ -> \d+", 10, p)
    p = mark()
    send('tap Button "edit line undo"', "sync 5000")
    wait_log(r"fp edit line: Undone: Junction box J1", 10, p)
    print("after a second finger: the check box toggled by a tap")
    # A swipe up from the check box (it scrolls the pane), let go moving, and
    # at once a tap on the pane: it still glides, so the tap stops it and
    # presses nothing ([TOUCH_STOP_FLICK]: it pressed what the glide brought
    # there, once Delete)
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec pick J1", "frames 10")
    p = mark()
    send("finger_down 1 %d %d" % (cx, cy), "frames 2")
    for i in range(1, 11):
        send("finger_move 1 %d %d" % (cx, cy - 15 * i), "frames 2")
    # (the tap where the swipe's 150 px and 0-2 frames' glide, 13 px each,
    # bring the check boxes' middle (the 2nd's, 24 px either way): without
    # the stop it toggles one)
    ty = (min(e[3] for e in boxes) + max(e[3] + e[5] for e in boxes)) // 2 - 158
    send("frames 3", "finger_up 1", "tap %d %d" % (cx, ty), "frames 10", "sync 5000")
    p2 = mark()
    q = text()[p:p2]
    check("fp edit line" not in q and "ui_utils: dropdown" not in q,
          "the swipe and a tap stopping its glide pressed nothing")

    # A swipe up begun on a dropdown opens nothing. The targets read with the
    # pane at rest: the same in two reads (a glide moved a dropdown read
    # mid-glide from under the tap)
    pr = [int(v) for v in last(r"fp shell: pixels: [^\n]*the pane (\d+) (\d+) (\d+) (\d+)").groups()]
    t0, t1 = None, targets("dd0")
    for i in range(1, 10):
        if t1 == t0:
            break
        send("frames 5")
        t0, t1 = t1, targets("dd%d" % i)
    check(t1 == t0, "the pane at rest")
    dd = [e for e in t1 if e[0] == "DropDownList" and
          pr[1] + 60 < e[3] and e[3] + e[5] < pr[1] + pr[3]]
    check(dd, "a dropdown in J1's Properties: %s" % dd)
    d0 = dd[0]
    dx, dy = d0[2] + d0[4] // 2, d0[3] + d0[5] // 2
    # (first a finger put on it and let go opens it, and again closes it:
    # ui_utils' lines read)
    for what in ("open", "closed"):
        p = mark()
        send("finger_down 1 %d %d" % (dx, dy), "frames 3", "finger_up 1", "frames 10")
        wait_log(r"ui_utils: dropdown_\d+ " + what, 10, p)
    print("the dropdown: a tap opened it, a second closed it")
    p = mark()
    send("finger_down 1 %d %d" % (dx, dy), "frames 2")
    for i in range(1, 11):
        send("finger_move 1 %d %d" % (dx, dy - 15 * i), "frames 2")
    send("frames 3", "finger_up 1", "frames 10")
    p2 = mark()
    q = text()[p:p2]
    n_open = len(re.findall(r"ui_utils: dropdown_\d+ open", q))
    print("a swipe from the dropdown at", d0[2:], ": opened", n_open)
    check(n_open == 0 and "fp edit line" not in q,
          "the swipe from a dropdown opened nothing")

    # The leeway: in the bar, Electrical off, a drag begun on an unselected
    # volume 100 mm from the selected one
    send("event fp_elec view 8250 8000 6000 select", "frames 5")
    check(grip_tap() == "the bar", "the bar for the leeway")
    p = mark()
    send('tap DropDownList "shell bar mode"', "wait_log 3000 shell bar mode open",
         "frames 3", 'tap Text "shell bar mode: Floor"', "frames 5")
    wait_log(r"fp shell: the header: [^\n]*Floor( \| Picks[^,]*)?, the empty part [^\n]*lit 2D\n", 10, p)
    ids = []
    for x in (8000, 8600):
        p = mark()
        send("event fp_volume %d 8000 1 1 1 500" % x, "sync 5000")
        ids.append(wait_log(r"fp_volume: (\d+)", 10, p)[1])
    p = mark()
    send("event fp_select %s 2d" % ids[0], "frames 3")
    b = [int(v) for v in wait_log(r"fp_select: \S+ %s at (-?\d+) (-?\d+)" % ids[0], 10, p).groups()]
    p = mark()
    send("event fp_select %s 2d" % ids[1], "frames 5", "event fp_where")
    a = [int(v) for v in wait_log(r"fp_select: \S+ %s at (-?\d+) (-?\d+)" % ids[1], 10, p).groups()]
    wa = wait_log(r"fp_where: %s (-?\d+) (-?\d+)" % ids[1], 10, p).groups()
    cx_, cz_, span = view("lw")
    wx, wy, ww, wh = world()
    k = span / wh
    # B's edge facing A, 5 px in
    fx = round(wx + ww / 2 + (b[0] + 250 - cx_) / k) - 5
    fy = round(wy + wh / 2 - (b[1] - cz_) / k)
    print("volumes B", b, "A", a, "; mm a pixel %.2f; the finger at %d %d, %.0f px from A" %
          (k, fx, fy, (a[0] - 250 - b[0] - 250) / k + 5))
    p = mark()
    drag(fx, fy, fx - 60, fy + 30)
    send("sync 5000", "frames 5", "event fp_where")
    wa2 = wait_log(r"fp_where: %s (-?\d+) (-?\d+)" % ids[1], 10, p).groups()
    q = text()[p:]
    print("A at", wa, "->", wa2)
    check(wa2 == wa and "fp edit line" not in q and "fp editor: the view dragged" in q,
          "a drag from the unselected volume beside the selected one moved the view")
    check(grip_tap() == "the split", "the split again")

# Leaving editing: the count said
n = count()
p = mark()
send('tap Button "shell corner"')
m = wait_log(r"(\d+) edits? made", 20, p)
print("left editing:", m[0], "; the count", n)
check(int(m[1]) == n and n > 0, "the edits made, as counted")
wait_log("fp shell off", 20, p)

if tall:
    # Start editing on what is looked at: J1 selected, its properties folded:
    # the bar; with Properties open: the Properties pane, and Stop editing
    # from it leaves them folded
    send("event fp_elec pick J1", "frames 10")
    p = mark()
    send('tap Button "shell corner"')
    wait_log("fp shell: the corner: to editing, bar", 10, p)
    wait_log(r"fp shell: pixels: [^\n]*, the bar", 20, p)
    send("frames 5", "screenshot %s/opened_bar.png" % out)
    # An undo of an edit made before editing began is a change; its redo none
    p = mark()
    send('tap Button "shell bar undo"', "sync 5000")
    wait_log(r"fp edit line: Undone: ", 10, p)
    send("frames 5")
    n1 = count()
    check(grip_tap() == "the split", "the split for Redo")
    p = mark()
    send('tap Button "Redo"', "sync 5000")
    wait_log(r"fp edit line: Redone: ", 10, p)
    send("frames 5")
    n2 = count()
    p = mark()
    send('tap Button "Undo"', "sync 5000")
    wait_log(r"fp edit line: Undone: ", 10, p)
    send("frames 5")
    n3 = count()
    print("an older edit undone, redone, undone: the count", n1, n2, n3)
    check((n1, n2, n3) == (1, 0, 1), "the count of an older edit's undo and redo")
    p = mark()
    send('tap Button "shell corner"')
    wait_log("fp shell off", 20, p)
    check(wait_log(r"(\d+) edits? made", 10, p)[1] == "1", "1 edit made")
    # A nudge by a key, editing again with the same selection and nudged
    # again: the second nudge (one undo step with the first, by the keys'
    # merge) is an edit made too
    for i in (1, 2):
        p = mark()
        send('tap Button "shell corner"')
        wait_log("fp shell on", 20, p)
        j0 = where("n%da" % i)["J1"]
        send("frames 5", "keypress Right", "sync 5000", "frames 5")
        wait_log(r"fp edit line: Moved Junction box J1", 10, p)
        if i == 2:
            # Its Undo takes back this nudge only (not merged into the first),
            # then it is nudged again
            j1 = where("n2b")["J1"]
            p = mark()
            send('tap Button "edit line undo"', "sync 5000")
            wait_log(r"fp edit line: Undone: Moved Junction box J1", 10, p)
            send("frames 5")
            j2 = where("n2c")["J1"]
            print("the second nudge:", j0, "->", j1, ", undone:", j2)
            check(j1[0] > j0[0] and j2 == j0, "one Undo took back the second nudge only")
            send("keypress Right", "sync 5000", "frames 5")
        p = mark()
        send('tap Button "shell corner"')
        wait_log("fp shell off", 20, p)
        said = wait_log(r"(\d+) edits? made", 10, p)[1]
        print("a nudge by a key, editing time %d: %s made" % (i, said))
        check(said == "1", "the nudge counted (editing time %d)" % i)
    # ([FP_TOUCH_VIEWING] the chip's Details: the Details sheet)
    send("frames 10", "event fp_elec pick J1", "frames 10")
    p = mark()
    send('tap Button "shell details"')
    wait_log('fp shell: the sheet "Details" at', 10, p)
    p = mark()
    send('tap Button "shell corner"')
    wait_log("fp shell: the corner: to editing, props", 10, p)
    m = wait_log(r'fp shell: pixels: [^\n]*', 20, p)
    hd = wait_log(r'fp shell: the header: "([^"]*)"', 10, p)
    check(", the bar" not in m[0] and "Properties" in hd[1],
          "opened on Properties: %s" % hd[1])
    p = mark()
    send('tap Button "shell corner"')
    wait_log("fp shell off", 20, p)
    send("frames 10", "event fp_touch_targets folded")
    wins = wait_log(r"fp shell: the windows at ([^\n]*) \(folded\)", 10, p)[1]
    print("viewing after Properties:", wins)
    check("props" not in wins, "Stop editing from Properties: viewing without them")
    # [FP_TOUCH_SELECT] Viewing: a tap on the room opens its Properties, its
    # name amber; a drag on it (selected) moves the view, not it; a tap on
    # furniture (a voxel volume) opens its Properties too. Editing on the
    # bar: the room's tap opens Properties, the volume's (moved by a drag) not
    RP = (2400, 3200)
    for i in range(2):
        p = mark()
        send('tap Button "shell corner"')
        wait_log("fp shell o", 20, p)
        if i == 0:
            send("event fp_room 0 0 6000 4000", "sync 5000",
                 "event fp_volume 3800 3200 1 1 1 500", "sync 5000")
            vol = wait_log(r"fp_volume: (\d+)", 10, p)[1]
    send("event fp_elec view 3000 2250 6000 select", "frames 10")
    rx, ry = screen(RP, "s0")
    p = mark()
    mouse_tap(rx, ry)
    m = wait_log(r"fp shell: a tap selected (\d+) \((\w+)\): Properties", 10, p)
    room = m[1]
    check(m[2] == "room", "viewing: the tap selected the room: %s" % m[0])
    wait_log("fp shell: the props sheet", 10, p)
    wait_log(r"fp editor: a label in 1.00 0.60 0.10: ", 10, p)
    send("frames 10", "screenshot %s/room_selected.png" % out)
    send('tap Button "sheet close"', "frames 5")
    v0 = view("s1")
    rx, ry = screen(RP, "s2")
    p = mark()
    drag(rx, ry, rx + 60, ry + 60)
    wait_log("fp editor: the view dragged", 10, p)
    send("sync 5000", "frames 5")
    v1 = view("s3")
    q = text()[p:]
    print("viewing, a drag on the selected room: the view", v0, "->", v1)
    check(v1[:2] != v0[:2] and "fp edit line" not in q and "fp edit:" not in q,
          "viewing: the drag on the room moved the view, not it")
    VP = (4050, 3450)
    # (in Floor: [FP_NODES_SHOWN] Electrical's filter leaves voxels out)
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec electrical 0", "frames 10")
    p = mark()
    mouse_tap(*screen(VP, "s5"))
    m = wait_log(r"fp shell: a tap selected (\d+) \((\w+)\): Properties", 10, p)
    print("viewing, the volume tapped:", m[0])
    check(m[1] == vol and m[2] == "instance", "viewing: the volume's tap opened its Properties")
    send('tap Button "sheet close"', "frames 5")
    p = mark()
    send('tap Button "shell corner"')
    # (the volume selected, no sheet: the bar)
    wait_log("fp shell: the corner: to editing, bar", 10, p)
    wait_log(r"fp shell: pixels: [^\n]*, the bar", 20, p)
    send("frames 5")
    p = mark()
    send("event fp_elec view 3000 2250 6000 select", "event fp_elec electrical 0", "frames 10")
    mouse_tap(*screen(VP, "s6"))
    wait_log("fp shell: selected %s" % vol, 10, p)
    send("frames 5")
    q = text()[p:]
    check("fp shell: a tap selected" not in q and "fp shell: the props pane" not in q,
          "editing: the volume's tap kept the bar")
    p = mark()
    mouse_tap(*screen(RP, "s7"))
    m = wait_log(r"fp shell: a tap selected (\d+) \((\w+)\): Properties", 10, p)
    check(m[1] == room, "editing: the room's tap opened Properties")
    wait_log(r"fp shell: pixels: [^\n]*", 20, p)
    send("frames 5")
    check(", the bar" not in last(r"fp shell: pixels: [^\n]*")[0], "editing: out of the bar")
    # Electrical (on since fp_elec view), editing: a drag on the selected room
    # moves the view, not it, and its Floor cavity still changes
    send("event fp_elec view 2400 2600 6000 select", "frames 10")
    rx, ry = screen((2400, 2600), "e1")
    p = mark()
    mouse_tap(rx, ry)
    wait_log(r"fp shell: a tap selected %s \(room\)" % room, 10, p)
    send("frames 10", "screenshot %s/room_editing.png" % out)
    v0 = view("e0")
    p = mark()
    drag(rx, ry, rx + 40, ry + 30)
    wait_log("fp editor: the view dragged", 10, p)
    send("sync 5000", "frames 5")
    v1 = view("e2")
    q = text()[p:]
    print("Electrical, a drag on the selected room: the view", v0, "->", v1)
    check(v1[:2] != v0[:2] and "fp edit line" not in q,
          "Electrical: the drag on the room moved the view, not it")
    pr = [int(v) for v in last(r"fp shell: pixels: [^\n]*the pane (\d+) (\d+) (\d+) (\d+)").groups()]
    dd = [e for e in targets("cav") if e[0] == "DropDownList" and
          pr[1] < e[3] and e[3] + e[5] < pr[1] + pr[3]]
    check(dd, "a dropdown in the room's Properties: %s" % dd)
    d0 = min(dd, key=lambda e: e[3])
    p = mark()
    send("tap %d %d" % (d0[2] + d0[4] // 2, d0[3] + d0[5] // 2), "frames 5")
    wait_log(r"ui_utils: dropdown_\d+ open", 10, p)
    send('tap Text "installable"', "frames 5", "sync 5000")
    m = wait_log(r"fp edit line: ([^\n]*)", 10, p)
    print("Electrical, the room's Floor cavity set:", m[1])
    send('tap Button "edit line undo"', "sync 5000", "frames 5")
    p = mark()
    send('tap Button "shell corner"')
    wait_log("fp shell off", 20, p)
send("quit")
PY
	wait
done
echo "PASS: the corner button in place, the divider's drag cheap and the grip's bar, Start editing on what is looked at, drags on the selection only, the edit line and its Undo, the count, a swipe on a check box, a run's middle handle seen and dragged"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/*/viewing.png editing.png bar.png"; fi
