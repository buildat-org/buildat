#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-28)
# covers: apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_data/fp_dim.xml apps/floorplanner/main/client_data/fp_dim_objects.xml
# [FP_ELECTRICAL] (9) stacks and (10) boxes in 3D, on electrical_check.sh's
# case: on the living room's south wall at x 3000, an outlet put in by the
# Box tool's click on the wall (300), a switch by its click on the
# outlet's symbol (1050), a second outlet by a click on the wall's point
# again (its 300 taken: 1350, over the stack's top); the stack drawn
# lowest nearest the wall, each symbol picked by a click, heights
# labelled; the top outlet dragged out along the wall (it leaves alone)
# and back onto the column (it joins). A run from J1 to the low outlet,
# one up the stack to the switch by the Run tool, the outlet linked to
# the switch by the Controls tool; the stack's run picked beside the
# column, its length the height difference whatever its route (MCMK, so
# that its listing line is its own: (750 + 2 x 300 slack) x 1.1). The 3D
# view facing the wall: the symbols counted by kind, and on its shot each
# symbol's rows where its height puts it between the wall's floor and
# ceiling edges. Shots of the plan at the room (its labels dark over the
# dims) and of 3D (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_stack_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_stack; t=$CHECK_TMP
trap check_cleanup EXIT
click_at() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"
	echo "frames 2"; echo "mouse_up left"
}
drag() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"; echo "frames 2"
	echo "mouse_pos $((($1 + $3) / 2)) $((($2 + $4) / 2))"; echo "frames 2"
	echo "mouse_pos $3 $4"; echo "frames 3"; echo "mouse_up left"; echo "frames 2"
}
# The view: (3000, 1000) at the middle, 3000 mm tall in 900 px, so x z is
# at 800 + (x - 3000) * 0.3, 450 - (z - 1000) * 0.3; a symbol unit 16 px.
# The wall's face z 50 at 735; a lone box's symbol's middle a unit in
# (719); a stack's slots' middles 2, 5.5, 9 units in: 703, 647, 591.
V="3000 1000 3000"
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
click Button "Start editing"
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
event fp_elec view $V ebox 2 0
frames 5
C
	click_at 800 742; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec view $V ebox 1 0"; echo "frames 5"
	click_at 800 719; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec view $V ebox 2 0"; echo "frames 5"
	click_at 800 742; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec stack made"
	echo "event fp_elec view $V select"; echo "frames 5"
	echo "event fp_elec probe made"
	click_at 800 703; echo "frames 3"; echo "event fp_elec sel slot1"
	click_at 800 647; echo "frames 3"; echo "event fp_elec sel slot2"
	click_at 800 591; echo "frames 3"; echo "event fp_elec sel slot3"
	# The top outlet (selected) dragged 500 mm east; then from its own
	# symbol onto the switch's
	drag 800 591 950 591; echo "sync 5000"
	echo "event fp_elec stack out"; echo "event fp_elec where out"
	click_at 950 719; echo "frames 3"
	drag 950 719 800 647; echo "sync 5000"
	echo "event fp_elec stack back"; echo "event fp_elec where back"
	# J1 (1000, 2000) to the low outlet, in a view of both off the panels:
	# (2000, 1500), 4000 mm tall, 0.225 px a mm, a unit 71 mm: J1 at 575
	# 337, the outlet's symbol's middle (3000, 192) at 1025 744. Then the
	# outlet up to the switch; the switch's gang linked to the outlet.
	echo "event fp_elec view 2000 1500 4000 erun 1"; echo "frames 5"
	click_at 575 337; echo "frames 3"; click_at 1025 744; echo "wait_log 5000 fp elec: run drawn"
	echo "sync 5000"
	echo "event fp_elec view $V erun 1"; echo "frames 5"
	click_at 800 703; echo "frames 3"; click_at 800 647; echo "wait_log 5000 fp elec: run drawn"
	echo "sync 5000"
	echo "event fp_elec view $V elink"; echo "frames 5"
	click_at 800 647; echo "frames 3"; click_at 800 703; echo "wait_log 5000 fp elec: linked"
	echo "sync 5000"
	# The stack's run beside the column, 2.8 units west of it
	echo "event fp_elec view $V select"; echo "frames 5"
	click_at 755 675; echo "frames 3"; echo "event fp_elec sel run"
	cat <<C
event fp_elec runset cable 3
wait_log 5000 fp elec: runset cable 3
sync 5000
event fp_elec dump wall_route
event fp_elec runset route 2
wait_log 5000 fp elec: runset route 2
sync 5000
event fp_elec dump ceiling_route
event fp_elec list
wait_log_any 5000 fp elec: listing
event fp_elec viewset el_labels 7
sync 5000
event fp_elec view 3000 600 2400 select
mouse_pos 1300 750
frames 10
screenshot $t/plan.png
event fp_elec viewset el_labels 4
sync 5000
event fp_elec cam3d 3000 1300 3000 180 0
mouse_pos 1000 600
frames 10
event fp_elec probe3d wall
screenshot $t/3d.png
mouse_pos 800 516
frames 5
screenshot $t/3d_hover.png
event fp_elec view $V select
frames 5
event fp_elec probe3d plan
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=elec timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
grep -a "MCMK" "$t/u/exports/elec-electrical.csv" > "$t/mcmk.csv"
python3 -I - "$t/f.log" "$t" <<'PY' || fail "stacks or the 3D symbols ($t/f.log)"
import sys, re
from PIL import Image
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
def one(pat):
	m = re.findall(pat, log)
	assert len(m) == 1, (pat, m)
	return m[0]
def name(s):
	return re.sub(r"(outlet|switch) box \d+", r"\1 box N", s)
# The stack as the Box tool made it: lowest nearest the wall; its symbols'
# origins 1, 4.5 and 8 units (16 px of 3.33 mm) out
made = name(one(r"fp elec stack made: (outlet[^\n]*)"))
assert made == "outlet box N h 300 out 53, switch box N h 1050 out 240, outlet box N h 1350 out 427", made
assert "fp elec stack made: 1 stacks" in log
# Every stacked box's height labelled, though the View panel's heights are off
assert re.search(r"fp elec probe made: labels [^\n]*height 3,", log), one(r"fp elec probe made: (labels[^\n]*)")
for slot, want in (("slot1", "outlet box N height 300"), ("slot2", "switch box N height 1050"),
		("slot3", "outlet box N height 1350")):
	got = name(one(r"fp elec sel " + slot + r": ([^\n]*)"))
	assert got == want, (slot, got, want)
# Dragged out: alone at 3500 along, the stack the two; dragged back: in
# it at its point, at its own height
out = name(one(r"fp elec stack out: (outlet[^\n]*)"))
assert out == "outlet box N h 300 out 53, switch box N h 1050 out 240", out
assert "fp elec stack out: 1 stacks" in log
where_out = sorted(name(w) for w in re.findall(r"fp elec where out: box ((?:outlet|switch)[^\n]*)", log))
assert where_out == ["outlet box N: at 3000 50, wall 0,0+9000 side 0",
		"outlet box N: at 3500 50, wall 0,0+9000 side 0",
		"switch box N: at 3000 50, wall 0,0+9000 side 0"], where_out
assert name(one(r"fp elec stack back: (outlet[^\n]*)")) == made, "back"
# The stack's run picked by its line beside the column; its length 1050 -
# 300 = 750 in the wall's cavity (the Run tool's pick) and on the
# ceiling's route alike (a ceiling's was 2 x 2600 - 300 - 1050 = 3850)
assert name(one(r"fp elec sel run: ([^\n]*)")) == "run outlet box N-switch box N", "run pick"
want = "run outlet box N-switch box N: L1, L1 switched (group 'outlet box N') | MCMK 2x1.5/1.5 | 1.5 mm2 | 750 mm"
for tag in ("wall_route", "ceiling_route"):
	runs = [name(l) for l in re.findall(r"fp elec " + tag + r": (run outlet box \d+-switch[^\n]*)", log)]
	assert runs == [want], (tag, runs)
# Its listing line: (750 + 2 x 300) x 1.1 = 1485 mm -> 2 m (3850's 4895 -> 5)
csv = open(t + "/mcmk.csv").read()
assert csv == "Cable,MCMK 2x1.5/1.5,2,m,circuit 1\n", csv
# The plan's shot, 2400 mm tall: the labels' text dark, over the dims (at
# under 3000 mm they were sorted under them and came out pale)
plan = Image.open(t + "/plan.png").convert("RGB").crop((320, 100, 1450, 800))
dark = sum(1 for p in plan.getdata() if p[0] < 60 and p[1] < 60 and p[2] < 70)
print("%d px of dark text in the plan's shot" % dark)
assert dark > 500, dark
# 3D: the case's 17 boxes and the stack's 3, by kind, shown; none in the plan
sym = one(r"fp elec probe3d wall: (true[^\n]*)")
assert sym == "true, symbols Board 1, Ceiling box 4, Junction box 3, Outlet box 7, Switch box 5", sym
assert one(r"fp elec probe3d plan: (\w+),") == "false"
# **The shot facing the wall** from 2950 mm off its face, level at 1300:
# the wall under the pointer outlined in the guide's cyan, its face's top
# (the ceiling, 2600) and bottom (the floor) the outermost rows of it;
# each stacked symbol's rows (the flush boxes' blue) where its height
# puts it between them. A symbol's middle is at its height: an outlet's
# rows 40 mm under it to 24 over (0 to 1.6 units of 40 mm), a one-way
# switch's 12 under to 60 over (0.7 to 2.5).
im = Image.open(t + "/3d.png").convert("RGB")
def rows(x0, x1, y0, y1, f):
	return sorted(set(y for y in range(y0, y1) for x in range(x0, x1) if f(im.getpixel((x, y)))))
cyan = rows(950, 1050, 0, 900, lambda p: p[0] < 120 and p[1] > 180 and p[2] > 200)
assert cyan, "no wall outline"
top, floor = cyan[0], cyan[-1]
probe = re.findall(r"fp elec probe3d wall: (\w+ box \d+) h (\d+) at (\d+) (\d+), floor \d+ (\d+), ceiling \d+ (\d+)", log)
stack = [p for p in probe if p[2] == "800"]
assert len(stack) == 3, probe
print("the wall's face from %d to %d px (the camera's: %s to %s)" % (top, floor, stack[0][5], stack[0][4]))
assert abs(top - int(stack[0][5])) <= 2 and abs(floor - int(stack[0][4])) <= 2, (top, floor)
blue = rows(780, 820, top, floor, lambda p: abs(p[0] - 25) < 12 and abs(p[1] - 63) < 12 and abs(p[2] - 191) < 12)
groups = []
for y in blue:
	if groups and y - groups[-1][-1] <= 3:
		groups[-1].append(y)
	else:
		groups.append([y])
def mm(y):
	return (floor - y) / (floor - top) * 2600
got = sorted(((round(mm(g[-1])), round(mm(g[0]))) for g in groups))
want = [(300 - 40, 300 + 24), (1050 - 12, 1050 + 60), (1350 - 40, 1350 + 24)]
print("the symbols' rows in mm over the floor: %s (by hand %s)" % (got, want))
assert len(got) == 3 and all(abs(a - c) <= 15 and abs(b - d) <= 15 for (a, b), (c, d) in zip(got, want)), (got, want)
PY
echo "PASS: a stack made, drawn, picked, left and joined; its run's length the height difference; the boxes in 3D"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/plan.png $t/3d.png $t/3d_hover.png"; fi
