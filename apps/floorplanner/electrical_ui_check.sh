#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-28)
# covers: apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/editor.lua
# [FP_ELECTRICAL] (12) a tester's feedback, on electrical_check.sh's case.
# The wall side: the south wall justified left (all of it north of its
# line, as a wall drawn along a room's edge is), 60 px wide; a Box tool
# click on each half puts the box on that half's face (both went on one),
# each drawn on its side in the shot; in 3D a click on each face the
# same. The movement keys: the selected wall box a grid step along its
# wall (D twice; W, across it, nothing), the ceiling box J1 in x and z,
# each undone in one step. The tools: one picked with a box selected
# shows its own panel, nothing selected; a placed box is selected with
# Select, its panel's "Add another like this" up; that button on a run
# (its route set to 4) gives the Run tool with its circuit and route, and
# the run then drawn has them; on SW W the Box tool with a two-gang
# switch's settings, and the box then placed is one; Run, Controls and
# Board picked with something selected show their panels; the Board
# tool's click places a new board and selects it ([FP_MULTI_BOARD]).
# Never without a tool in Electrical ([FP_ELEC_SELECT_DEFAULT]): Select
# on after a tool's own
# button again (Run, Wall, Select), Esc, a Run chain ended and Esc, and on
# turning the view on with no tool; off the view, no tool as before. The
# labels: none enabled
# in 3D or with the view off. A shot of the wall sides (KEEP_TMP=1 keeps
# it).
#   apps/floorplanner/electrical_ui_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_ui; t=$CHECK_TMP
trap check_cleanup EXIT
click_at() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"
	echo "frames 2"; echo "mouse_up left"
}
placed() { echo "wait_log 5000 fp elec: $1 done"; echo "sync 5000"; echo "frames 3"; }
probe() { echo "frames 3"; echo "event fp_elec tool $1"; }
keyed() { echo "keypress $1"; echo "wait_log 5000 fp elec: box keyed done"; }
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
C
	for w in "0 0 9000 0" "0 0 0 7000" "6000 0 6000 7000" "9000 0 9000 4000" \
			"0 7000 6000 7000" "0 4000 9000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec case
wait_log 10000 fp elec: case
sync 5000
event fp_elec wallset 3000 0 justify 1
wait_log 5000 fp elec: wallset
sync 5000
C
	# **The wall side**: (3000, 0) at the middle, 1500 mm tall, 0.6 px a
	# mm: the wall's body z 0 to 100 at y 450 to 390. Its north half's
	# click (z 75) at x 2800, its south half's (z 25) at 3200.
	V="3000 0 1500"
	echo "event fp_elec view $V ebox 2 0"; echo "frames 5"
	click_at 680 405; placed "box placed"
	echo "event fp_elec view $V ebox 2 0"; echo "frames 5"
	click_at 920 435; placed "box placed"
	echo "event fp_elec where side2d"
	echo "mouse_pos 1300 800"; echo "frames 5"; echo "screenshot $t/side.png"
	# **The keys** on the south box, selected as placed; then J1 picked
	# with Select at the middle of a view of it
	keyed D; keyed D
	echo "keypress W"; echo "sync 5000"
	echo "event fp_elec where keyed_wall"
	echo "event fp_elec undo"; echo "sync 5000"
	echo "event fp_elec where undone_wall"
	echo "event fp_elec view 1000 2000 3000 select"; echo "frames 5"
	click_at 800 450; probe j1
	keyed Right; keyed Up
	echo "event fp_elec where keyed_ceiling"
	echo "event fp_elec undo"; echo "sync 5000"
	echo "event fp_elec where undone_ceiling"
	# The wall side in 3D: level at 1300, facing the wall from the north
	# at x 2000, from the south at x 4000
	echo "event fp_elec view $V ebox 2 0"; echo "event fp_elec cam3d 2000 1300 3000 180 0"
	echo "frames 5"; click_at 800 450; placed "box placed"
	echo "event fp_elec view $V ebox 2 0"; echo "event fp_elec cam3d 4000 1300 -3000 0 0"
	echo "frames 5"; click_at 800 450; placed "box placed"
	echo "event fp_elec where side3d"
	# **The tools**: (6000, 5000) at the middle, 6000 mm tall, 0.15 px a
	# mm: Outlet S's face (5950, 5500) at 792 375, its symbol's middle a
	# unit west at 776; the wall x 6000 at 792 to 808. Outlet S selected,
	# then the Box tool picked; a click on the wall at z 6000 (y 300)
	echo "event fp_elec view 6000 5000 6000 select"; echo "frames 5"
	click_at 776 375; probe outlet_sel
	echo 'click Button "Box"'; probe box_picked
	click_at 797 300; placed "box placed"; probe box_placed
	# SJ-Outlet S picked on its bow at x 3700 (y 343), its route set to the ceiling's
	# surface; another like it from Outlet S to the new box
	click_at 455 343; probe run_sel
	echo "event fp_elec runset route 4"; echo "wait_log 5000 fp elec: runset route 4 done"
	echo "sync 5000"
	probe run_set
	echo 'click Button "Add another like this"'; probe run_another
	click_at 776 375; echo "frames 3"; click_at 776 300; placed "run drawn"; probe run_drawn
	# (500, 2000) at the middle, 3000 mm tall, 0.3 px a mm: SW W's face
	# (50, 2000) at 665 450, its symbol's middle a unit east at 681; the
	# west wall at 635 to 665, z 3000 at y 150. SW W's panel is taller than
	# the window (its signal name rows): it scrolls ([FP_PROPS_SCROLL]), the
	# wheel over its labels bringing its foot onto the screen; the client's
	# fit no longer scales the UI down for it (asserted below)
	echo "event fp_elec view 500 2000 3000 select"; echo "frames 5"
	click_at 681 450; echo "frames 3"; probe sw_sel
	echo 'mouse_pos Text "Gang 1*"'; echo "frames 2"
	for i in $(seq 20); do echo "mouse_wheel -1"; echo "frames 2"; done
	echo "frames 3"
	echo 'click Button "Add another like this"'; probe sw_another
	click_at 655 150; placed "box placed"; probe sw_placed
	echo "event fp_elec where sw"
	echo 'click Button "Run"'; probe run_picked
	click_at 681 450; probe run_tool_sel
	echo 'click Button "Controls"'; probe link_picked
	click_at 681 450; probe link_sw
	echo 'click Button "Board"'; probe board_picked
	click_at 655 600; placed "board placed"; probe board_placed
	# **Never without a tool** ([FP_ELEC_SELECT_DEFAULT]): Run's own
	# button again, Esc in Box, Wall's button again, Select's again: Select
	# on after each; a chain of the Run tool's (SW W to the new switch box
	# at z 3000, y 150) ended by Esc, the tool kept, Esc again: Select; with
	# the view off, Wall's button again: no tool, as before
	echo "event fp_elec view 500 2000 3000 select"; echo "frames 5"
	echo 'click Button "Run"'; echo "frames 3"; echo 'click Button "Run"'; probe off_button
	echo 'click Button "Box"'; echo "frames 3"; echo "keypress Escape"; probe off_esc
	echo 'click Button "Wall (B)"'; echo "frames 3"; echo 'click Button "Wall (B)"'; probe off_wall
	echo 'click Button "Select (V)"'; probe off_select
	echo 'click Button "Run"'; echo "frames 3"
	echo 'click Button "Keep adding, chained"'; echo "frames 3"
	click_at 681 450; echo "frames 3"; click_at 681 150; placed "run drawn"; probe chained
	echo "keypress Escape"; probe chain_esc
	echo "keypress Escape"; probe chain_off
	echo "event fp_elec electrical 0"; echo "frames 3"
	echo 'click Button "Wall (B)"'; echo "frames 3"; echo 'click Button "Wall (B)"'; probe outside
	echo "event fp_elec electrical 1"; probe outside_on
	cat <<C
event fp_elec where board
event fp_elec view 3000 3500 9000 select
frames 5
event fp_elec labels on
event fp_elec cam3d 3000 1300 3000 180 0
frames 5
event fp_elec labels 3d
event fp_elec view 3000 3500 9000 select
frames 3
keypress J
frames 5
event fp_elec labels off
quit
C
} > "$t/cmds"
# (a window as a person's, the UI fit on, which a drive's logical mode
# leaves off)
BUILDAT_TEST_REAL_WINDOW=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=elec SDL_VIDEO_X11_XRANDR=0 timeout 240 \
	"$here/Build/bin/buildat" -o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 \
	-o sound_mute=1 -C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t" <<'PY' || fail "the tester's points ($t/f.log)"
import sys, re
from PIL import Image
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
def one(pat):
	m = re.findall(pat, log)
	assert len(m) == 1, (pat, m)
	return m[0]
def name(s):
	return re.sub(r"(outlet|switch) box \d+", r"\1 box N", s)
def where(tag):
	return sorted(name(m) for m in re.findall(r"fp elec where " + tag + r": box ((?:outlet|switch) box \d+[^\n]*|J1[^\n]*|\d+: (?:Main board|Board \d+)[^\n]*)", log))
def tool(tag):
	return name(one(r"fp elec tool " + tag + r": ([^\n]*)"))
# The wall side: the north half's click on the north face (z 100), the
# south half's on the south (z 0, the line)
two = ["outlet box N: at 2800 100, wall 0,0+9000 side 0", "outlet box N: at 3200 0, wall 0,0+9000 side 1"]
side2d = [w for w in where("side2d") if w.startswith("outlet")]
assert side2d == two, side2d
# Each symbol on its side in the shot: the flush boxes' black (on no
# circuit, filled: [FP_EL_FILL_MOUNTING]) over the wall (y < 390) at x
# 680, under it (y > 450) at x 920, none across
im = Image.open(t + "/side.png").convert("RGB")
def blue(x0, x1, y0, y1):
	return sum(1 for x in range(x0, x1) for y in range(y0, y1)
			if (lambda p: max(p) < 60)(im.getpixel((x, y))))
n = [blue(660, 700, 330, 388), blue(660, 700, 452, 510), blue(900, 940, 330, 388), blue(900, 940, 452, 510)]
print("black px: north box over the wall %d, under %d; south box over %d, under %d" % tuple(n))
assert n[0] > 20 and n[1] == 0 and n[2] == 0 and n[3] > 20, n
# The keys: the south box 200 mm east (W across the wall nothing), one
# undo back; J1 100 mm east and north, one undo back
keyed = [w for w in where("keyed_wall") if w.startswith("outlet")]
assert keyed == [two[0], "outlet box N: at 3400 0, wall 0,0+9000 side 1"], keyed
assert [w for w in where("undone_wall") if w.startswith("outlet")] == two, where("undone_wall")
assert tool("j1").startswith("select, sel J1 ["), tool("j1")
assert "J1: at 1100 2100, wall none side 0" in where("keyed_ceiling"), where("keyed_ceiling")
assert "J1: at 1000 2000, wall none side 0" in where("undone_ceiling"), where("undone_ceiling")
keys = re.findall(r"floorpla: fp elec: box keyed[^\n]*", log)
assert keys == ["floorpla: fp elec: box keyed done"] * 4, keys
# 3D: from the north on the north face, from the south on the south
side3d = [w for w in where("side3d") if w.startswith("outlet") and w not in two]
assert side3d == ["outlet box N: at 2000 100, wall 0,0+9000 side 0", "outlet box N: at 4000 0, wall 0,0+9000 side 1"], side3d
# SW W's panel taller than the window scrolled, not the UI fitted to it
# ([FP_PROPS_SCROLL])
assert "UI scale fitted" not in log, re.findall(r"UI scale fitted[^\n]*", log)
# The tools
NEW = "new box [2 0 0 1 1]"
want = {
	"outlet_sel": "select, sel Outlet S [2 0 0 1 1]; panel add another",
	"box_picked": "ebox, sel none; panel box tool",
	"box_placed": "select, sel outlet box N [2 0 0 1 1]; panel add another",
	"run_sel": "select, sel run SJ-Outlet S [3 2]; panel add another",
	"run_set": "select, sel run SJ-Outlet S [3 4]; panel add another",
	"run_another": "erun, sel none; panel run tool",
	"run_drawn": "select, sel run Outlet S-outlet box N [3 4]; panel add another",
	"sw_sel": "select, sel SW W [1 0 0 1 2]; panel add another",
	"sw_another": "ebox, sel none; panel box tool",
	"sw_placed": "select, sel switch box N [1 0 0 1 2]; panel add another",
	"run_picked": "erun, sel none; panel run tool",
	# A box clicked with Run starts a run from it, nothing selected
	"run_tool_sel": "erun, sel none; panel run tool",
	"link_picked": "elink, sel none; panel link tool",
	# Controls' first click: the switch, selected, its panel the box's
	"link_sw": "elink, sel SW W [1 0 0 1 2]; panel add another",
	"board_picked": "eboard, sel none; panel board tool",
	"board_placed": "select, sel 2: Board 2 [",
	"off_button": "select, sel none",
	"off_esc": "select, sel none",
	"off_wall": "select, sel none",
	"off_select": "select, sel none",
	"chained": "erun, sel none",
	"chain_esc": "erun, sel none",
	"chain_off": "select, sel none",
	"outside": "nil, sel none",
	"outside_on": "select, sel none",
}
for tag, w in want.items():
	got = tool(tag)
	assert got.startswith(w), (tag, got, w)
# The chain: on from the new switch box; Esc ended it
assert re.search(r"fp elec draw chained: chain from switch box \d+,", log), tool("chained")
assert one(r"fp elec draw chain_esc: ([^,]*),") == "none"
# The tools' settings: Add another like this copied them
assert "run [3 4]" in tool("run_another"), tool("run_another")
assert "new box [1 0 0 1 2]" in tool("sw_another"), tool("sw_another")
assert NEW in tool("box_picked"), tool("box_picked")
assert "switch box N: at 50 3000, wall 0,0+7000 side 1" in where("sw"), where("sw")
# (the main board where it was)
assert "1: Main board: at 1000 100, wall 0,0+9000 side 0" in where("board"), where("board")
assert "2: Board 2: at 50 1500, wall 0,0+7000 side 1" in where("board"), where("board")
# The labels (f30d4e483): all enabled in the plan, none in 3D or off
on = one(r"fp elec labels on: (\d+) of (\d+) enabled")
print("labels: %s of %s enabled in the plan; %s in 3D; %s with the view off" % (on + (one(r"fp elec labels 3d: (\d+ of \d+)"), one(r"fp elec labels off: (\d+ of \d+)"))))
assert int(on[1]) > 0 and on[0] == on[1], on
assert one(r"fp elec labels 3d: (\d+) of") == "0" and one(r"fp elec labels off: (\d+) of") == "0"
PY
echo "PASS: a box on the clicked half's face (2D, 3D); the keys move boxes; a tool's panel, a placed thing selected, Add another like this; no labels in 3D or off"
if [ -n "${KEEP_TMP:-}" ]; then echo "shot: $t/side.png"; fi
