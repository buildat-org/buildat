#!/bin/bash
# tier: full
# cost: ~1.5 min (2026-12-08)
# covers: apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/panel.lua
# [FP_MODE_DROPDOWN] The toolbar's mode dropdown, Floor / Electrical /
# Exterior, on a desktop: each mode's toolbar row (no Lists button in
# any, Electrical's [FP_ELEC_NO_LISTS]) and panel (Electrical its View, Floor and Exterior the palette);
# lit in Exterior, still lit after its popup is closed by Esc; J from
# Exterior to Electrical and back to Floor; Exterior kept over a rejoin
# with the same storage; a storage from before it (electrical = 1, no
# mode) opens in Electrical. On a phone (BUILDAT_TOUCH=1, 412x900):
# viewing, the bar's dropdown names its mode in the header's line and
# Exterior's "..." menu is Floor's (no View); the Tools pane's dropdown a
# touch size tall; editing, the bar's dropdown in the bar, still lit
# after its popup is closed by a tap on the current mode.
# Shots (KEEP_TMP=1 keeps them): floor.png, electrical.png, exterior.png,
# exterior_closed.png, touch_*.png.
# [FP_TOOLBAR_BY_MODE] Each mode's toolbar in order (desktop), and the
# Tools pane's in Electrical (phone, editing): touch_tools_electrical.png.
#   apps/floorplanner/mode_dropdown_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_mode_dropdown; t=$CHECK_TMP
trap check_cleanup EXIT
# pick <dropdown> <item> <mode>: a click on it and its item
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\nwait_log 5000 fp design mode: %s\nframes 5\n' \
		"$1" "$1" "$1" "$2" "$3"
}
{
	printf '%s\n' "wait_log 60000 Entered the plan" "frames 3"
	fp_mode
	printf '%s\n' "sync 5000" "frames 5" "event fp_touch_targets floor" "screenshot $t/floor.png"
	pick fp_design_mode "Electrical (J)" electrical
	printf '%s\n' "event fp_touch_targets electrical" "screenshot $t/electrical.png"
	pick fp_design_mode Exterior exterior
	printf '%s\n' "event fp_touch_targets exterior" "screenshot $t/exterior.png" \
		'click DropDownList "fp_design_mode"' "wait_log 3000 fp_design_mode open" \
		"frames 3" "keypress Escape" "wait_log 3000 fp_design_mode closed" "frames 5" \
		"screenshot $t/exterior_closed.png" \
		"keypress j" "wait_log 5000 fp design mode: electrical" "frames 3" \
		"keypress j" "wait_log 5000 fp design mode: floor" "frames 3"
	pick fp_design_mode Exterior exterior
	echo quit
} > "$t/cmds"
run() {
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=modes timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w "$3" -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/$4" -a app/floorplanner/play -c "$1" > "$2" 2>&1 ||
		fail "the drive ($2: $(grep -a "Command sequence failed" "$2" | tail -1))"
}
run @"$t/cmds" "$t/f.log" 1600x900 u
targets() { grep -a "touch targets ($2)" "$t/$1" | tail -1; }
has() { targets "$1" "$2" | grep -q "$3"; }
for m in floor electrical exterior; do
	has f.log $m 'DropDownList "fp_design_mode"' || fail "$m: no mode dropdown ($t/f.log)"
done
has f.log electrical 'Button "View"' || fail "electrical: no View panel"
for m in floor electrical exterior; do
	has f.log $m 'Button "Lists' && fail "$m: a Lists button"
done
for m in floor exterior; do
	has f.log $m 'Button "Palette' || fail "$m: no palette"
	has f.log $m 'Button "View"' && fail "$m: Electrical's View panel"
done
# [FP_TOOLBAR_BY_MODE] Each mode's toolbar in order (its rows above y 60 as listed,
# the panels under): the common ones, the mode dropdown, the mode's row
row() {
	targets f.log "$1" | grep -o '\(Button\|DropDownList\) "[^"]*" [0-9]* [0-9]* ' |
		awk '$(NF) < 60' | sed 's/" .*/"/; s/dropdown_[0-9]*/views/' | tr '\n' ' '
}
common='Button "Menu (Esc)" Button "..." DropDownList "views" DropDownList "fp_mode" Button "Select (V)" Button "Measure (Q)" DropDownList "fp_design_mode" '
for e in 'floor:Button "Ground floor" Button "Nodes (N)" Button "Wall (B)" Button "Room (R)" Button "Object (O)" Button "Voxels (K)" Button "Material (M)" Button "Trim" Button "Wall items (I)" ' \
	'electrical:Button "Ground floor" Button "Wall (B)" Button "Room (R)" Button "Board" Button "Box" Button "Run" Button "Controls" ' \
	'exterior:Button "Object (O)" Button "Voxels (K)" Button "Material (M)" Button "Facade" Button "Roof" Button "Ground" '; do
	got=$(row "${e%%:*}")
	[ "$got" = "$common${e#*:}" ] || fail "${e%%:*}'s toolbar: $got"
done
echo "ok: each mode's toolbar in order"
modes=$(grep -a ": fp design mode: " "$t/f.log" | sed 's/.*fp design mode: //' | tr '\n' ' ')
[ "$modes" = "electrical exterior electrical floor exterior " ] ||
	fail "the modes picked and J's: $modes"
# The dropdown's inside the same after Esc closed its popup (lit, not the
# unlit look Urho3D's Menu leaves)
r=$(targets f.log exterior | grep -o 'DropDownList "fp_design_mode" [0-9 ]*')
python3 -I - "$t/exterior.png" "$t/exterior_closed.png" ${r#*\" } <<'PY' ||
import sys
from PIL import Image, ImageStat
x, y, w, h = map(int, sys.argv[3:7])
m = [ImageStat.Stat(Image.open(f).convert("RGB").crop((x + 4, y + 4, x + w - 24,
	y + h - 4))).mean for f in sys.argv[1:3]]
print("the mode dropdown's inside, picked and after Esc:", m)
sys.exit(0 if max(abs(a - b) for a, b in zip(*m)) < 6 else 1)
PY
	fail "the dropdown not lit after Esc ($t/exterior.png, $t/exterior_closed.png)"
echo "ok: each mode's row and panel, lit after Esc; J Exterior to Electrical to Floor"

printf '%s\n' "wait_log 60000 The view's modes put back" "frames 5" \
	"event fp_touch_targets again" quit > "$t/cmds2"
run @"$t/cmds2" "$t/f2.log" 1600x900 u
grep -aq "The view's modes put back: .*, mode exterior" "$t/f2.log" ||
	fail "Exterior not put back ($(grep -a "modes put back" "$t/f2.log"))"
has f2.log again 'Button "View"' && fail "Electrical's View panel after the rejoin in Exterior"
# A storage from before the dropdown: Electrical's own key, no mode
cp -a "$t/u" "$t/u4"
f=$(find "$t/u4" -type f -name mode | head -1)
[ -n "$f" ] || fail "no stored mode in $t/u4"
rm "$f"
printf 1 > "${f%/mode}/electrical"
run @"$t/cmds2" "$t/f4.log" 1600x900 u4
grep -aq "The view's modes put back: .*, mode electrical" "$t/f4.log" ||
	fail "the old electrical = 1 not put back ($(grep -a "modes put back" "$t/f4.log"))"
echo "ok: Exterior kept over a rejoin; an old electrical = 1 opens in Electrical"

mkfifo "$t/fifo"
BUILDAT_TOUCH=1 run - "$t/f3.log" 412x900 u3 < "$t/fifo" &
client=$!
CHECK_PIDS+=($client)
python3 -I - "$t/f3.log" "$t/fifo" "$t" <<'PY' || fail "touch ($t/f3.log)"
import re, sys, time
from PIL import Image, ImageStat
log, fifo, out = sys.argv[1:4]
w = open(fifo, "w")
def send(*c):
    w.write("\n".join(c) + "\n")
    w.flush()
def text():
    try:
        return open(log, errors="replace").read()
    except FileNotFoundError:
        return ""
def fail(why):
    print("FAIL: " + why, flush=True)
    send("quit")
    sys.exit(1)
def wait_log(pat, secs=20, after=0):
    t0 = time.time()
    while time.time() - t0 < secs:
        t = text()
        e = re.search(r"\d\d:\d\d:\d\d\.\d+ E [^\n]*", t)
        if e:
            fail("an error: " + e[0])
        m = list(re.finditer(pat, t[after:]))
        if m:
            return m[-1]
        time.sleep(0.1)
    fail("no /%s/ in %d s" % (pat, secs))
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
def targets(tag):
    send("frames 3", "event fp_touch_targets " + tag)
    m = wait_log(r"fp shell: touch targets \(" + tag + r"\): ([^\n]*)", 10)
    return {l: (int(x), int(y), int(a), int(b)) for k, l, x, y, a, b in
            re.findall(r'(\w+) "([^"]*)" (-?\d+) (-?\d+) (\d+) (\d+)', m[1])}
def pick(drop, item, mode, shot=None):
    p = mark()
    send('tap DropDownList "%s"' % drop, "wait_log 3000 %s open" % drop, "frames 3")
    if shot:
        send("screenshot %s/%s" % (out, shot))
    send('tap Text "%s: %s"' % (drop, item))
    if mode:
        wait_log("fp design mode: " + mode, 10, p)
    send("frames 10")
    return p
def header(pat, after):
    return wait_log(r"fp shell: the header: [^\n]*" + pat, 10, after)
def menu(after):
    p = mark()
    send('tap Button "shell more"', "frames 5")
    names = wait_log(r"fp shell: the \.\.\. menu: ([^\n]*)", 10, p)[1]
    return p, names
def inside(shot, r):
    x, y, a, b = r
    return ImageStat.Stat(Image.open("%s/%s" % (out, shot)).convert("RGB").crop(
        (x + 6, y + 6, x + a - 30, y + b - 6))).mean

wait_log("fp shell viewing", 60)
p = mark()
send("screenshot %s/touch_floor.png" % out)
header(r"2D \| Floor \| Picks[^,]*, the empty part [^\n]* lit 2D\n", 0)
p, floor_menu = menu(p)
send('tap Button "menu Tools"')
wait_log("fp shell: the tools sheet", 10, p)
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed", 10, p)
p = pick("shell bar mode", "Exterior", "exterior")
header(r"2D \| Exterior \| Picks[^,]*, the empty part [^\n]* lit 2D Exterior\n", p)
send("screenshot %s/touch_exterior.png" % out)
p, ext_menu = menu(p)
print("the ... menu: Floor's", floor_menu, "; Exterior's", ext_menu)
check(ext_menu == floor_menu and "Electrical" not in ext_menu, "Exterior's panes Floor's")
# The Tools pane's dropdown: a touch size tall, and its rows
send('tap Button "menu Tools"')
wait_log("fp shell: the tools sheet", 10, p)
d = targets("tools").get("fp_design_mode")
TS = int(wait_log(r"the touch size (\d+)", 10)[1])
print("the Tools pane's mode dropdown", d, "; the touch size", TS)
check(d and d[3] >= TS - 2, "the Tools pane's mode dropdown a touch size tall")
p = pick("fp_design_mode", "Floor", "floor", "touch_tools_popup.png")
send('tap Button "sheet close"')
wait_log(r"fp shell: the sheet closed", 10, p)
# Editing: the split, the grip's tap the bar; its dropdown in it, lit
# after its popup is closed by a tap on the current mode
p = mark()
send('tap Button "shell corner"')
wait_log("fp shell on", 20, p)
m = wait_log(r"fp shell: the header: [^\n]*the empty part (-?\d+) to (-?\d+) at (\d+)", 10, p)
x, y = (int(m[1]) + int(m[2])) // 2, int(m[3])
p = mark()
send("mouse_pos %d %d" % (x, y), "finger_down 1 %d %d" % (x, y), "mouse_down left",
     "frames 2", "mouse_up left", "finger_up 1", "frames 5")
check(wait_log(r"fp shell: the grip tapped: (the bar|the split)", 10, p)[1] == "the bar",
      "the grip's tap: the bar")
p = pick("shell bar mode", "Electrical", "electrical")
header(r"Undo[^\n]*\| 2D \| Electrical[^\n]*, the empty part [^\n]* lit 2D Electrical\n", p)
r = targets("bar").get("shell bar mode")
send("screenshot %s/touch_editing_bar.png" % out)
p = pick("shell bar mode", "Electrical", None, "touch_bar_popup.png")
wait_log("shell bar mode closed", 10, p)
send("frames 5", "screenshot %s/touch_bar_closed.png" % out)
mark()
a, b = inside("touch_editing_bar.png", r), inside("touch_bar_closed.png", r)
print("the bar's dropdown's inside, picked and after the popup closed:", a, b)
check(max(abs(u - v) for u, v in zip(a, b)) < 6, "the bar's dropdown lit after its popup closed")
# [FP_TOOLBAR_BY_MODE] The Tools pane in the toolbar's order (Electrical;
# the grip's tap again the split, with its "..."; the grip at the foot)
p = mark()
m = list(re.finditer(r"fp shell: the header: [^\n]*the empty part (-?\d+) to (-?\d+) at (\d+)", text()))[-1]
x, y = (int(m[1]) + int(m[2])) // 2, int(m[3])
send("mouse_pos %d %d" % (x, y), "finger_down 1 %d %d" % (x, y), "mouse_down left",
     "frames 2", "mouse_up left", "finger_up 1", "frames 5")
wait_log(r"fp shell: the grip tapped: the split", 10, p)
p, _ = menu(p)
send('tap Button "menu Tools"')
mark()  # (the pane logs nothing when it was the one up)
send("frames 5", "screenshot %s/touch_tools_electrical.png" % out)
want = ["Select", "Measure", "fp_design_mode", "Ground floor", "Wall", "Room",
        "Board", "Box", "Run", "Controls"]
t2 = targets("tools2")
got = [k for k in t2 if k in want]
check(got == want, "the Tools pane in order: %s" % got)
check(not [k for k in t2 if k.startswith("Lists")], "no Lists in the Tools pane: %s" % list(t2))
p = pick("fp_design_mode", "Exterior", "exterior")
p, _ = menu(p)
# [FP_SETTINGS_TO_MODES] Exterior's Site in the Palette pane: its rows
# one under another, inside the 412 px pane
send('tap Button "menu Palette"', "frames 10")
# (the pane opens scrolled to the current entry: a drag down to its top)
send("mouse_pos 200 560", "finger_down 1 200 560", "mouse_down left", "frames 2",
     *[c for i in range(1, 11) for c in ("finger_move 1 200 %d" % (560 + 25 * i),
                                       "mouse_pos 200 %d" % (560 + 25 * i), "frames 1")],
     "mouse_up left", "finger_up 1", "frames 10")
send('tap Button "Site"', "frames 10")
send("screenshot %s/touch_site.png" % out)
tg = targets("site")
wide = {l: r for l, r in tg.items() if r[0] < 0 or r[0] + r[2] > 412}
check("Site" in tg and not wide, "Site's rows inside the 412 px pane (off it: %s)" % wide)
send("quit")
PY
wait "$client" || fail "the touch drive's client ($t/f3.log)"
echo "PASS: the mode dropdown: Floor, Electrical and Exterior, their rows and panels, lit after a popup closed, J, kept over a rejoin, the old key; the touch bar's, the Tools pane's, the editing bar's"
