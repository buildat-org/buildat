#!/bin/bash
# tier: full
# cost: ~2.5 min (2026-12-15)
# covers: apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/panel.lua apps/floorplanner/main/client_lua/editor.lua
# [FP_TOUCH_PANE_TAPS] Fields and taps in a touch pane, on a phone in
# portrait (BUILDAT_TOUCH=1, fingers, 412x900), on
# electrical_exist_check.sh's case in 2D:
#   - O1 selected, its Properties dragged down by a finger from the left
#     edge, then a tap on J1 in the world (a finger and the mouse SDL makes
#     of it): J1 selected -- the pane's content scrolled out of sight above
#     it took the tap before;
#   - [FP_TOUCH_MENU_THROUGH] the "..." menu's Properties, over one of
#     J1's editable fields, tapped: no field focused;
#   - J1's Properties: a tap on its Name field focuses it; let go, a drag
#     begun on it scrolls the pane and focuses nothing (no keyboard);
#   - [FP_TOUCH_NO_HOVER_GUIDE] a pan drag ending on a run, then a tap
#     selecting it: no guide line of it ("Tap: ..."), no highlight; viewing
#     with J1's Details sheet up: "Tap: close the sheet"; the Run tool
#     tapped in Tools: its note "Tap a box or the board to start a run"
#     (the finger on the UI); no electrical tooltip; the desktop's
#     guide (run d below): its Left and Right lines.
# Shots (KEEP_TMP=1 keeps them): scrolled.png, tapped.png, swiped.png,
# panned.png, sheet.png.
# And [FP_PALETTE_TOUCH]'s palette, below.
#   apps/floorplanner/touch_pane_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_touch_pane; t=$CHECK_TMP
# A finger from x y0 to y1 in steps, held still before it is lifted (no fling)
swipe() {
	echo "frames 10"; echo "finger_down 1 $1 $2"; echo "frames 2"
	local y
	for y in $(seq "$2" $([ "$2" -gt "$3" ] && echo -75 || echo 75) "$3") "$3" "$3"; do
		echo "finger_move 1 $1 $y"; echo "frames 2"
	done
	echo "finger_up 1"; echo "frames 10"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
tap Button "Start editing"
wait_log 20000 fp shell on
sync 5000
C
	for w in "0 0 6000 0" "0 0 0 4000" "6000 0 6000 4000" "0 4000 6000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	# J1 (1000 2000) in the world's middle
	cat <<C
event fp_elec existcase
wait_log 10000 fp elec: existcase
# ([FP_BOARD_RUN_CUT] the board runs whole: the pan and tap on J1's middle)
event fp_elec viewset el_cut 0
sync 5000
event fp_elec view 1000 2000 4000 select
frames 5
event fp_elec pick O1
frames 10
C
	swipe 20 740 290
	cat <<C
event fp_touch_targets scrolled
screenshot $t/scrolled.png
mouse_pos 206 202
finger_down 1 206 202
mouse_down left
frames 2
mouse_up left
finger_up 1
frames 10
event fp_elec sel world tap
event fp_elec pick J1
frames 10
tap Button "shell more"
wait_log 5000 fp shell: the ... menu shown at
frames 5
event fp_touch_targets menu
tap Button "menu Properties"
frames 10
event fp_touch_targets menutap
event fp_touch_targets top
tap LineEdit "J1"
frames 5
event fp_touch_targets tapped
screenshot $t/tapped.png
tap 60 565
frames 5
event fp_touch_targets left
C
	# (from where J1's Name is, at its middle: the Select picks header
	# above it moves it; 120 px up, as before the header)
	echo "frames 10"; echo 'finger_down 1 LineEdit "J1"'; echo "frames 2"
	for y in 590 550 497 497 497; do echo "finger_move 1 290 $y"; echo "frames 2"; done
	echo "finger_up 1"; echo "frames 10"
	cat <<C
event fp_touch_targets swiped
screenshot $t/swiped.png
event fp_elec view 1000 2000 4000 select
frames 5
mouse_pos 206 303
finger_down 1 206 303
mouse_down left
frames 2
C
	# [FP_TOUCH_NO_HOVER_GUIDE] A pan along the run Main board-J1 (x 1000,
	# from its middle) ends on it; then a tap on it; then viewing, J1's
	# Details sheet up
	for y in $(seq 297 -6 243); do
		echo "finger_move 1 206 $y"; echo "mouse_pos 206 $y"; echo "frames 1"
	done
	cat <<C
frames 3
mouse_up left
finger_up 1
frames 10
event fp_elec hover pan
screenshot $t/panned.png
mouse_pos 206 243
finger_down 1 206 243
mouse_down left
frames 2
mouse_up left
finger_up 1
frames 10
event fp_elec sel runtap
event fp_elec hover tapped
tap Button "shell more"
wait_log 10000 fp shell: the ... menu
frames 5
tap Button "menu Tools"
wait_log 10000 fp shell: the tools pane
frames 10
mouse_pos Button "Run"
frames 2
tap Button "Run"
frames 10
event fp_elec hover runtool
event fp_elec view 1000 2000 4000 select
frames 5
event fp_elec pick J1
frames 5
tap Button "shell corner"
wait_log 10000 fp shell: the corner: to viewing
frames 10
tap Button "shell details"
wait_log 10000 fp shell: the props sheet
mouse_pos 206 100
frames 10
event fp_elec hover sheet
screenshot $t/sheet.png
quit
C
} > "$t/cmds"
BUILDAT_TOUCH=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=touch timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 412x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the pane's taps ($t/f.log)"
import re, sys
log = open(sys.argv[1], errors="replace").read()
def targets(tag):
	return re.search(r"fp shell: touch targets \(" + tag + r"\): ([^\n]*)", log)[1]
def focus(tag):
	return re.search(r"fp shell: the focus \(" + tag + r"\): ([^\n]*)", log)[1]
def field(tag, text):
	m = re.search(r'LineEdit "' + text + r'" (-?\d+) (-?\d+) (\d+) (\d+)', targets(tag))
	return [int(v) for v in m.groups()]
bad = []
def check(ok, what):
	if not ok:
		bad.append(what)
		print("FAILED:", what)
# Scrolled: O1's Name field above the world's foot (405), out of sight
o1 = field("scrolled", "O1")
print("O1's Name after the drag:", o1)
check(o1[1] + o1[3] < 405, "Properties scrolled: O1's Name at %s" % o1)
# The tap in the world over it selected J1
sel = re.search(r"fp elec sel world tap: ([^\n]*)", log)[1]
print("after the world tap:", sel)
check(sel.startswith("J1 "), "the world tap under the scrolled pane: selected " + sel)
# [FP_TOUCH_MENU_THROUGH] (J1 picked:) the "..." menu's Properties tapped over
# one of its editable fields: the menu's, no field focused
mx, my, mw, mh = [int(v) for v in re.findall(r"fp shell: the \.\.\. menu shown at (\d+) (\d+) (\d+) (\d+)", log)[-1]]
item = [(x + w // 2, y + h // 2) for x, y, w, h in ([int(v) for v in g] for g in
	re.findall(r'Button "Properties" (-?\d+) (-?\d+) (\d+) (\d+)', targets("menu")))
	if mx <= x and x + w <= mx + mw + 1 and my <= y and y + h <= my + mh + 1]
under = [l for l, x, y, w, h in re.findall(r'LineEdit "([^"]*)" (-?\d+) (-?\d+) (\d+) (\d+)', targets("menu"))
	if item and int(x) <= item[0][0] < int(x) + int(w) and int(y) <= item[0][1] < int(y) + int(h)]
print("the menu's Properties at", item, "over the fields", under, "; the focus after its tap:", focus("menutap"))
assert len(item) == 1 and under, "no field under the menu's Properties"
check(not focus("menutap").startswith("LineEdit"), "the menu's tap focused " + focus("menutap"))
# (J1 picked:) a tap on its Name field focuses it
print("after the tap:", focus("tapped"))
check(focus("tapped") == 'LineEdit "J1"', "the tap on a field: the focus " + focus("tapped"))
# Let go (a tap beside it), the drag begun on its Name field: the pane scrolled, nothing
# focused
top, swiped = field("top", "J1"), field("swiped", "J1")
print("J1's Name at", top, "then", swiped, "; the focus", focus("swiped"))
assert not focus("left").startswith("LineEdit"), focus("left")
check(swiped[1] <= top[1] - 100, "the drag from a field scrolled: %s to %s" % (top, swiped))
check(not focus("swiped").startswith("LineEdit"), "the drag from a field focused " +
		focus("swiped"))
# [FP_TOUCH_NO_HOVER_GUIDE] On the run after the pan and after its tap: no
# line of it, no highlight (Select's pick there, logged as the "left"); a
# sheet up: its tap's line
def hover(tag):
	h = re.search(r"fp elec hover " + tag + r": hl \[([^\]]*)\][^\n]*; left ([^\n]*)", log)
	return h[1], h[2], re.search(r"fp elec hover " + tag + r" text: ([^\n]*)", log)[1], \
		re.search(r"fp elec hover " + tag + r" tip: ([^\n]*)", log)[1]
for tag in ("pan", "tapped"):
	h = hover(tag)
	print(tag + ": hl [%s], left %r, shown %r, tooltip %r" % h)
	check(h[0] == "" and "Tap:" not in h[2] and "Hold:" not in h[2] and h[3] == "nil",
		tag + ": a target's guide or tooltip: %r" % (h,))
# (the finger at the run: after the pan the run picked, after the tap the
# selected run's new point there)
check(hover("pan")[1].startswith("pick erun Main board-J1 "), "the pan not ended on the run: %r" % (hover("pan"),))
check(hover("tapped")[1] == "pick erun Main board-J1 ins hover", "the tap not on the run: %r" % (hover("tapped"),))
sel = re.search(r"fp elec sel runtap: ([^\n]*)", log)[1]
check(sel == "run Main board-J1", "the tap selected " + sel)
check(hover("sheet")[2] == "Tap: close the sheet", "the sheet's line: %r" % (hover("sheet"),))
# (a tool's standing instruction, a note, by a finger's word: the finger
# still on the tool's button)
# (the mouse SDL makes of a finger there, as a phone's)
check(hover("runtool")[2] == "Tap a box or the board to start a run", "the Run tool's note: %r" % (hover("runtool"),))
check(re.search(r"fp elec hover runtool over ui: true", log), "the Run tool's tap not on the UI")
sys.exit(1 if bad else 0)
PY
echo "ok: a tap in the world under a scrolled Properties pane selects; the ... menu's tap over a field focuses nothing; a drag from a pane's field scrolls and focuses nothing; a tap focuses it; no guide line, highlight or tooltip of a run after a pan or a tap on it, the sheet's tap line, the Run tool's note by touch"

# [FP_PALETTE_TOUCH] The palette of ten entries (nine New entry), in the
# touch shell (p, 412x900, fingers) and on the desktop (d, 1280x720, the
# mouse): the picked entry's fields right under its row, folded away by its
# arrow; in the shell no ScrollView in the pane but its own, the last entry
# reached by dragging the pane; on the desktop the rows in a ScrollView,
# its window's foot at the room's (8 px over the window's) at the default
# text size, a deep row clicked staying under the pointer, the wheel on a
# number field nudging it and not scrolling, a field the wheel's scroll
# slides under the pointer not edited by it, and at a text
# size of 125 % (d125) no UI fit made by the palette.
# [FP_PALETTE_NAMES] d: the last but one entry renamed to 40 characters:
# its name wrapped onto two lines, the window no wider, the rows left of
# the scrollbar, the entry under it picked by a click (d_long.png).
# Shots: p_*.png, d_*.png, d125_*.png.
for run in p d d125; do
	# n entries (n - 1 New entry): on the desktop past the room
	font=80 n=20
	case $run in
	p) size=412x900 touch=1 tap=tap n=10;;
	d) size=1280x720 touch=0 tap=click;;
	d125) size=1280x720 touch=0 tap=click font=125;;
	esac
	# Editing: the shell's corner on a phone, the toolbar's Mode dropdown
	# on a desktop
	if [ $touch = 1 ]; then edit='tap Button "Start editing"'; else edit=$(fp_mode); fi
	{
		cat <<C
wait_log 60000 Entered the plan
frames 3
$edit
sync 5000
frames 10
C
		if [ $run = p ]; then
			echo "$tap Button \"shell more\""; echo "frames 10"
			echo "$tap Button \"menu Palette\""; echo "wait_log 5000 fp shell: the palette pane"
		fi
		for i in $(seq 2 $n); do
			# (New entry under the fields: the pane dragged to its end)
			if [ $run = p ]; then swipe 300 740 470; swipe 300 740 470; swipe 300 740 470; fi
			echo "$tap Button \"New entry\""; echo "sync 5000"; echo "frames 10"
		done
		# (still for a UI fit to come: it waits for half a second of no input)
		echo "frames 60"; echo "frames 60"
		echo "event fp_touch_targets made"; echo "screenshot $t/${run}_made.png"
		if [ $run = d ]; then
			# ([FP_TOUCH_NO_HOVER_GUIDE] the desktop's guide in the world)
			echo "mouse_pos 800 400"; echo "frames 5"; echo "event fp_elec hover desk"
			echo "$tap Button \"palette $((n - 1))\""; echo "frames 10"
			echo "event fp_touch_targets deep"; echo "screenshot $t/${run}_deep.png"
			# The wheel over its Reflective % (0): nudged, the list not scrolled
			echo "mouse_pos LineEdit \"0\""; echo "frames 5"
			echo "mouse_wheel 1"; echo "frames 5"; echo "mouse_wheel 1"; echo "sync 5000"; echo "frames 10"
			echo "event fp_touch_targets wheel"
			# (the list wheeled to its top for the first entry)
			echo "mouse_pos Button \"palette $((n - 1))\""
			for i in $(seq 40); do echo "mouse_wheel 1"; echo "frames 1"; done
			echo "frames 10"; echo "event fp_touch_targets top"
			# Wheeled down over a row low in it (at 250 632, where the field
			# comes to rest: asserted below), past its end: the open
			# entry's Reflective % (2) comes to rest under the pointer and
			# the notches after it still scroll (edit nothing)
			echo "mouse_pos 250 632"; echo "frames 2"
			for i in $(seq 40); do echo "mouse_wheel -1"; echo "frames 1"; done
			echo "sync 5000"; echo "frames 10"; echo "event fp_touch_targets down"
			for i in $(seq 40); do echo "mouse_wheel 1"; echo "frames 1"; done
			echo "frames 10"
		fi
		if [ $run = p ]; then for i in 1 2 3 4 5 6 7 8; do swipe 300 470 740; done; fi
		if [ $run != d125 ]; then
			echo "$tap Button \"palette 1\""; echo "frames 10"
			echo "event fp_touch_targets first"; echo "screenshot $t/${run}_first.png"
		fi
		if [ $run = p ]; then
			for i in 1 2 3 4 5 6 7 8; do swipe 300 740 470; done
			echo "event fp_touch_targets end"
			echo "$tap Button \"palette 10\""; echo "frames 10"
			echo "event fp_touch_targets last"; echo "screenshot $t/${run}_last.png"
		fi
		if [ $run != d125 ]; then
			echo "$tap Button \"palette fold\""; echo "frames 10"
			echo "event fp_touch_targets folded"; echo "screenshot $t/${run}_folded.png"
		fi
		if [ $run = d ]; then
			# [FP_PALETTE_NAMES] The last but one entry named 40
			# characters, folded, then the last one (under it) clicked
			echo "mouse_pos Button \"palette 1\""
			for i in $(seq 40); do echo "mouse_wheel -1"; echo "frames 1"; done
			echo "frames 10"; echo "click Button \"palette $((n - 1))\""; echo "frames 10"
			echo "click LineEdit \"material $((n - 1))\""; echo "frames 3"; echo "keypress End"
			echo "keydown shift"; echo "keypress Home"; echo "keyup shift"
			echo "text Kitchen wall tiles, glossy white 30x60 A"; echo "keypress Return"
			echo "sync 5000"; echo "frames 10"; echo "screenshot $t/${run}_renamed.png"
			# (its fields folded away, for the row under it)
			echo "click Button \"palette fold\""; echo "frames 10"
			for i in $(seq 10); do echo "mouse_wheel -1"; echo "frames 1"; done
			echo "frames 10"; echo "click Button \"palette $n\""; echo "frames 10"
			echo "event fp_touch_targets long"; echo "screenshot $t/${run}_long.png"
		fi
		echo "quit"
	} > "$t/$run.cmds"
	BUILDAT_TOUCH=$touch BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=palette timeout 240 \
		"$here/Build/bin/buildat" -o launch_ui=launch_menu -w $size -u 1 -l 3 -o sound_mute=1 \
		-o floorplanner_font=$font \
		-C "$t/c" -D "$t/u_$run" -a app/floorplanner/play -c @"$t/$run.cmds" > "$t/$run.log" 2>&1 ||
		fail "the palette drive $run ($t/$run.log: $(grep -a "Command sequence failed" "$t/$run.log" | tail -1))"
	python3 -I - "$t/$run.log" $run $n <<'PY' || fail "the palette $run ($t/$run.log)"
import re, sys
log, run, n = open(sys.argv[1], errors="replace").read(), sys.argv[2], int(sys.argv[3])
def targets(tag):
	return re.search(r"fp shell: touch targets \(" + tag + r"\): ([^\n]*)", log)[1]
def rect(tag, kind, label):
	m = re.search(kind + r' "' + label + r'" (-?\d+) (-?\d+) (\d+) (\d+)', targets(tag))
	return m and [int(v) for v in m.groups()]
bad = []
def check(ok, what):
	if not ok:
		bad.append(what)
		print("FAILED:", what)
def under(tag, n, name):
	# the entry's Name field the next thing under its row (the row's
	# spacing, 4 px, apart)
	row, f = rect(tag, "Button", "palette %d" % n), rect(tag, "LineEdit", name)
	print(tag + ": the row", row, "its Name", f)
	check(row and f and 0 <= f[1] - (row[1] + row[3]) <= 8,
		"%s: entry %d's fields not under its row: %s %s" % (tag, n, row, f))
	return row
views = dict(re.findall(r"(\w+) (\d+)", re.search(r"fp shell: the scroll views \(made\): ([^\n]*)", log)[1]))
print("scroll views:", views)
# The shell: the pane's own view only; the desktop: the rows' view
check(views.get("palette") == "1", "ScrollViews in the palette: %s" % views)
under("made", n, "material %d" % n)
if run != "p":
	# The list as tall as the room: the window's foot 8 px over the screen's
	# (720 px, the UI unscaled), never past it
	win = [int(v) for v in re.search(r"fp shell: the windows at [^\n]*palette (\d+) (\d+) (\d+) (\d+)[^\n]*\(made\)", log).groups()]
	print("the palette's window", win, "its foot", win[1] + win[3])
	check(abs(720 - 8 - (win[1] + win[3])) <= 3, "the palette's foot not at the room's: %s" % win)
	# No UI fit by it (a window at x 8 under the toolbar)
	fits = re.findall(r"UI scale fitted[^\n]*", log)
	print("UI fits:", fits)
	check(not [f for f in fits if re.search(r' at 8,(\d+) ', f) and
		int(re.search(r' at 8,(\d+) ', f)[1]) > 30], "a UI fit by the palette: %s" % fits)
if run == "d125":
	sys.exit(1 if bad else 0)
if run == "d":
	desk = re.search(r"fp elec hover desk text: ([^\n]*)", log)[1]
	print("the desktop's guide:", desk)
	check(desk.startswith("Left: ") and "| Right: " in desk, "the desktop's guide: " + desk)
	# A deep row clicked (the list scrolled to its end): where it was
	was, now = rect("made", "Button", "palette %d" % (n - 1)), rect("deep", "Button", "palette %d" % (n - 1))
	print("the row clicked at", was, "then", now)
	check(was and now and abs(now[1] - was[1]) <= 3, "the row clicked moved: %s to %s" % (was, now))
	under("deep", n - 1, "material %d" % (n - 1))
	# The wheel over a number field: the field nudged, the list where it was
	wheel = rect("wheel", "Button", "palette %d" % (n - 1))
	print("after the wheel over Reflective %:", wheel, rect("wheel", "LineEdit", "0"))
	check(wheel and abs(wheel[1] - now[1]) <= 1, "the wheel on a field scrolled the list: %s to %s" % (now, wheel))
	check(not rect("wheel", "LineEdit", "0"), "the wheel on a field: not nudged")
	# Wheeled down at 250 632, over a row then: the field slid under the
	# pointer unchanged
	x, y = 250, 632
	def at(tag):
		return [r[0] for r in re.findall(r'(\w+ "[^"]*") (\d+) (\d+) (\d+) (\d+)', targets(tag))
			if int(r[1]) <= x < int(r[1]) + int(r[3]) and int(r[2]) <= y < int(r[2]) + int(r[4])]
	print("under the pointer: at the start", at("top"), "after the wheel down", at("down"))
	# (a row of the last few: which one moved with the panels' top,
	# [FP_FONT_ROWS_STRETCH])
	check(len(at("top")) == 1 and re.match(r'Button "palette (1[5-9]|20)"$', at("top")[0]),
		"the wheel down began over %s" % at("top"))
	check(at("down") == ['LineEdit "2"'], "the wheel down: Reflective %% (2) not under the pointer: %s" % at("down"))
under("first", 1, "white drywall")
if run == "d":
	# [FP_PALETTE_NAMES] A 40-character name: the window as wide as with
	# short ones, each row (its colour rectangle) left of the scrollbar
	def win(tag):
		return [int(v) for v in re.search(r"fp shell: the windows at [^\n]*palette (\d+) (\d+) (\d+) (\d+)[^\n]*\(" + tag + r"\)", log).groups()]
	made, long = win("made"), win("long")
	print("the palette's window, short names", made, "a long one", long)
	check(abs(long[2] - made[2]) <= 4, "a long name widened the palette: %s to %s" % (made, long))
	sb = rect("long", "ScrollBar", "palette view")
	rows = [[int(v) for v in r] for r in re.findall(r'Button "palette \d+" (-?\d+) (-?\d+) (\d+) (\d+)', targets("long"))]
	print("the scrollbar", sb, "the rows' right edges", sorted({r[0] + r[2] for r in rows}))
	check(sb and rows and all(r[0] + r[2] <= sb[0] for r in rows),
		"a row under the scrollbar %s: %s" % (sb, rows))
	# The long name wrapped, its row two lines tall or more (three: its
	# kind on a line of its own); the row under it
	# clicked picks its own entry
	tall, short = rect("long", "Button", "palette %d" % (n - 1)), rect("long", "Button", "palette %d" % n)
	print("the long name's row", tall, "the next", short)
	check(tall and short and 1.4 * short[3] < tall[3] < 3.4 * short[3],
		"the long name's row not wrapped: %s, %s" % (tall, short))
	under("long", n, "material %d" % n)
if run == "p":
	pane = [int(v) for v in re.findall(r"fp shell: pixels: .*, the pane (\d+) (\d+) (\d+) (\d+)", log)[-1]]
	end = rect("end", "Button", "palette 10")
	print("the pane", pane, "; the last entry dragged to", end)
	check(end and pane[1] <= end[1] and end[1] + end[3] <= pane[1] + pane[3],
		"the last entry not reached in the pane %s: %s" % (pane, end))
	under("last", 10, "material 10")
	folded = "material 10"
else:
	folded = "white drywall"
print("folded:", rect("folded", "Button", "▼"), rect("folded", "LineEdit", folded))
check(rect("folded", "Button", "▼") and not rect("folded", "LineEdit", folded),
	"folded: its fields still shown")
sys.exit(1 if bad else 0)
PY
done

# [FP_TOUCH_PROPS_WIDE] The Properties pane no wider than its body on a
# phone (p, 412x900) for a window (its U and g rows: a label, a field and
# presets, laid out down), a box (Yaw/Pitch/Roll +90), a wall and a room
# (paste_check's fixture, picked by a tap in the world's middle): every
# target in the pane's view left of its scroll bar. (Curtains' long
# Material line: curtain_check.) The window's pane dragged to its foot,
# back a row, and its Part picked: the scroll kept over the rebuild, its rows laid down
# counted (it was cut short to them side by side). Shots: w_*.png.
tapw() {
	echo "event fp_elec view $1 $2 3000 select"; echo "event fp_elec electrical 0"
	echo "frames 10"; echo "mouse_pos 206 202"; echo "finger_down 1 206 202"
	echo "mouse_down left"; echo "frames 2"; echo "mouse_up left"; echo "finger_up 1"
	echo "frames 10"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
tap Button "Start editing"
wait_log 20000 fp shell on
sync 5000
event fp_paste_fixture
wait_log 5000 fp_paste_fixture: done
sync 5000
event fp_elec object 2000 6000 1000 600 750
wait_log 5000 fp elec: object
sync 5000
event fp_elec electrical 0
frames 5
event fp_select furniture 2d
frames 10
event fp_touch_targets box
screenshot $t/w_box.png
C
	tapw 2000 0
	echo "event fp_touch_targets window"
	for i in 1 2 3 4 5 6; do swipe 20 740 470; done
	# (at the foot the rows under Part fill the view: back down to it)
	swipe 20 480 560
	cat <<C
tap DropDownList "fp_part"
wait_log 3000 fp_part open
frames 3
tap Text "fp_part: Trim"
wait_log 5000 fp shell: the props pane kept scrolled
frames 10
screenshot $t/w_window.png
C
	tapw 0 1500
	echo "event fp_touch_targets wall"
	swipe 20 740 470; swipe 20 740 470
	echo "screenshot $t/w_wall.png"
	tapw 1000 2500
	echo "event fp_touch_targets room"
	echo "quit"
} > "$t/w.cmds"
BUILDAT_TOUCH=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=wide timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 412x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u_w" -a app/floorplanner/play -c @"$t/w.cmds" > "$t/w.log" 2>&1 ||
	fail "the wide drive ($t/w.log: $(grep -a "Command sequence failed" "$t/w.log" | tail -1))"
python3 -I - "$t/w.log" <<'PY' || fail "the Properties pane's width ($t/w.log)"
import re, sys
log = open(sys.argv[1], errors="replace").read()
bad = []
# (each's own: a row of it in the pane)
for tag, own in (("box", "Yaw +90"), ("window", "fp_en_u"), ("wall", "3000"),
		("room", "Pasted room")):
	line = re.search(r"fp shell: touch targets \(" + tag + r"\): ([^\n]*)", log)[1]
	if '"%s"' % own not in line:
		bad.append(tag + " not selected")
	sb = re.search(r'ScrollBar "[^"]*" (-?\d+) (-?\d+) \d+ (\d+)', line)
	if not sb:
		bad.append(tag + ": no scroll bar (the pane's view) in its targets")
		continue
	sx, top, foot = int(sb[1]), int(sb[2]), int(sb[2]) + int(sb[3])
	# (those in the pane's view, its scroll bar's top to its foot: not the
	# header's or the bar's)
	ts = [(l, int(x), int(x) + int(w)) for k, l, x, y, w, h in
		re.findall(r'(\w+) "([^"]*)" (-?\d+) (-?\d+) (\d+) (\d+)', line)
		if k != "ScrollBar" and int(y) < foot and int(y) + int(h) > top]
	off = [e for e in ts if e[1] < 0 or e[2] > sx]
	print(tag + ": %d in the view, its scroll bar at %d, past it: %s" % (len(ts), sx, off))
	if not ts or off:
		bad.append(tag)
# The window's pane by its foot, its Part picked: its scroll kept
kept = re.findall(r"fp shell: the props pane kept scrolled at (\d+) \(was (\d+)\)", log)
print("the window's Part picked at its pane's foot: kept", kept)
if not kept or kept[-1][0] != kept[-1][1] or int(kept[-1][0]) == 0:
	bad.append("the scroll not kept: %s" % kept)
if bad:
	print("FAILED:", bad)
	sys.exit(1)
PY
echo "PASS: a tap in the world under a scrolled Properties pane selects; the ... menu's tap over a field focuses nothing; a drag from a pane's field scrolls and focuses nothing; a tap focuses it; the palette's picked entry's fields under its row, folded by its arrow, one scroll in the touch shell; on the desktop its list to the room's foot at 80 % and 125 % with no UI fit, a deep row clicked staying put, the wheel on a number field not scrolling it, a field the wheel slid under the pointer not edited; on a phone a window's, a box's, a wall's and a room's Properties inside the pane"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/*.png"; fi
