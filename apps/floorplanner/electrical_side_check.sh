#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_ELEC_LABEL_SIDE] Run labels in a crowded plan (50 mm symbol unit
# and text): J1-Lamp 2 pulled north by a point, J3-Lamp 4 the same curve
# 120 mm inside it. Each one's labels all on its open side (J1-Lamp 2's
# on the outside of its curve, J3-Lamp 4's on the inside of its own,
# away from the other), next to the run (not shoved off), meeting no
# other label or symbol. Two stacks 600 mm apart on a wall, a run within
# each: A's labels, crowded by B's boxes' labels, along its run in one
# line; B's, with room, level as before; neither meeting anything. W1
# and W2 400 mm apart on the south wall (100 mm, centred on z 0), a run
# between them: both its labels on the room's side of the wall (the wall
# an obstacle), next to the run. [FP_RUN_LABEL_LISTS] East of the room
# six lamps fanned out from a junction box, the third also a twin of three
# circuits: the runs whose labels meet something with listings off
# exactly the ones listed with them on, every other label where it was;
# fewer run labels meeting something; the entries off the symbols, labels
# and ticks and their own runs' lines, each one's leader and ticks drawn,
# the leaders not crossing, the twin's entry wrapped a
# circuit a line, indented ([FP_TICK_N_PE] each run's N and PE marks at
# the end on its label's side, a listing's leader's). Entries made of
# given values wrapped at two spaces and at spaces, the indent counted.
# [FP_BOX_LABEL_LISTS] Six switches 70 mm
# apart inside the east wall and a junction box in front of each, their
# labels crowding (names, inserts and heights on): box labels meeting a
# symbol or a label with listings off, none with them on, those listed
# each with its leader ending on its own symbol. [FP_LABEL_NEAR_OWN] With
# three parallel runs 150 mm apart too: every box label placed nearer its
# own symbol than another's, every run label nearer its own run's line
# than another's going its way or another's ticks, some not so with
# listings off; a short run crossed at right angles by another: its label
# across that one, on its run, the other's ticks off it. Shots of the
# curves, of the stacks, of the wall's run, of the fan, of the switches
# without and with listings, of the parallel runs and of the crossing
# (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_side_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_side; t=$CHECK_TMP
trap check_cleanup EXIT
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
C
	for w in "0 0 6000 0" "0 0 0 4000" "6000 0 6000 4000" "0 4000 6000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec sidecase
wait_log 10000 fp elec: sidecase
sync 5000
event fp_elec viewset el_sym 50
sync 5000
event fp_elec viewset el_text 50
sync 5000
event fp_elec viewset el_labels 15
sync 5000
# (every run's full label, board runs whole: [FP_BOARD_RUN_CUT],
# [FP_CIRCUIT_LABELS] off)
event fp_elec viewset el_cut 0
wait_log 5000 fp elec: viewset el_cut 0
event fp_elec viewset el_one_size 0
wait_log 5000 fp elec: viewset el_one_size 0
sync 5000
event fp_elec view 3000 2100 2500 select
frames 10
event fp_elec sides crowded
screenshot $t/curves.png
event fp_elec view 4350 3600 1200 select
frames 10
screenshot $t/stacks.png
event fp_elec view 2600 200 1200 select
frames 10
screenshot $t/wall.png
event fp_elec listcase
wait_log 10000 fp elec: listcase
sync 5000
event fp_elec viewset el_labels 127
sync 5000
event fp_elec view 8000 2000 2200 select
event fp_elec listing off
frames 10
event fp_elec lists before
screenshot $t/lists_before.png
event fp_elec view 5400 3000 2000 select
frames 10
screenshot $t/boxes_before.png
event fp_elec listing on
frames 10
event fp_elec lists after
event fp_elec twins lists
event fp_elec sides near
screenshot $t/boxes.png
event fp_elec view 8000 2000 2200 select
frames 10
screenshot $t/lists.png
event fp_elec view 7500 600 1400 select
frames 10
screenshot $t/parallel.png
event fp_elec view 7000 1450 900 select
frames 10
screenshot $t/crossing.png
event fp_elec wraps
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=side timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the labels' sides ($t/f.log)"
import sys, re, math
log = open(sys.argv[1], errors="replace").read()
runs = {}
for m in re.finditer(r"fp elec sides crowded: ([^:\n]+): at ([^;]*); (\w+); ([^\n]*)", log):
	at = [float(v) for v in m.group(2).split()]
	bl = [[float(v) for v in b.split()] for b in m.group(4).split("; ") if b]
	runs[m.group(1)] = (at, m.group(3), bl)
for k, (at, clear, bl) in sorted(runs.items()):
	print("%s: at %.0f %.0f, %s, %d blocks: %s" % (k, at[0], at[1], clear, len(bl),
		", ".join("%.0f %.0f" % (b[0], b[1]) for b in bl)))
assert len(runs) == 9, sorted(runs)
# Every run's labels meet no other label and no symbol
assert all(r[1] == "clear" for r in runs.values()), [k for k, r in runs.items() if r[1] != "clear"]
# Across the curve at the label point: + its left (north for these two,
# drawn west to east)
def across(at, b):
	l = math.hypot(at[2], at[3])
	return (at[2] * (b[1] - at[1]) - at[3] * (b[0] - at[0])) / l
g = 0.8 * 50 + 0.15 * 50
for name, side in (("J1-Lamp 2", 1), ("J3-Lamp 4", -1)):
	at, _, bl = runs[name]
	assert len(bl) == 2, (name, bl)
	sides = [across(at, b) for b in bl]
	assert all(v * side > 0 for v in sides), (name, "both sides wanted on", side, sides)
	# the nearer block's edge g off the curve: not shoved away
	near = min(abs(v) - b[3] for v, b in zip(sides, bl))
	assert abs(near - g) < 2, (name, near, g)
print("J1-Lamp 2's labels on its outer side, J3-Lamp 4's on its inner, %.1f mm off each" % g)
# Stack A (x 4800): its labels along the run (the text up the screen),
# in one line west of the column, short of B's boxes' labels; B's level
at, _, bl = runs["A low-A high"]
assert len(bl) == 1 and abs(bl[0][4]) < 0.01 and abs(abs(bl[0][5]) - 1) < 0.01, bl
assert 4500 < bl[0][0] < 4800 and abs(bl[0][3] - 30) < 0.1, bl
at, _, bl = runs["B low-B high"]
assert len(bl) == 1 and abs(bl[0][4] - 1) < 0.01 and bl[0][0] < 4200, bl
print("stack A's labels along its run, B's level")
# W1-W2: each block's south edge north of the wall's face (z 50), the
# nearer g off the curve
at, _, bl = runs["W1-W2"]
assert len(bl) == 2, bl
assert all(b[1] - (abs(b[5]) * b[2] + abs(b[4]) * b[3]) > 50 - 0.5 for b in bl), ("past the wall", bl)
near = min(abs(across(at, b)) - b[3] for b in bl)
assert abs(near - g) < 2, ("W1-W2", near, g)
print("W1-W2's labels on the room's side of its wall, next to the run")
# [FP_RUN_LABEL_LISTS] With the fan of runs from LJ (box names on): the
# runs whose labels found no free spot with listings off (what each met
# printed) exactly the ones listed with them on (in a listing or, none
# taking it, where it went), every other run's label where it was; the
# run labels meeting a symbol or another label fewer than before (and
# none); no entry meeting a symbol, a label or ticks (those left where
# they went too), each with its leader and ticks in the lines, none of a
# listing crossing, none over its own run's line; the twin's entry each
# circuit a line, the lines after the first indented, none over 30
# characters with the indent
def lists(tag):
	m = re.search(r"fp elec lists %s screen: listings (\d+), entries (\d+), fallback (\d+), "
			r"meets (\d+), no leader (\d+), no ticks (\d+), crossings (\d+), on own line (\d+), "
			r"split (\d+), wrapped (\d+), indented (\d+), longest (\d+), "
			r"overlapping run labels (\d+)" % tag, log)
	r = re.search(r"fp elec lists %s runs: fell (\d+), differ (\d+), moved (\d+)" % tag, log)
	assert m and r, ("no lists", tag)
	return [int(v) for v in m.groups()], [int(v) for v in r.groups()]
(b, bf), (a, af) = lists("before"), lists("after")
print("lists before: %s; after: %s; runs with no free spot before %s, after %s" % (b, a, bf, af))
for f in re.findall(r"fp elec lists before fell ([^\n]*)", log):
	print("  no free spot: " + f)
assert bf[0] >= 3 and af == [bf[0], 0, 0] and a[1] + a[2] == bf[0], (bf, af, a)
assert b[12] > a[12] == 0 and b[1] == 0, (b, a)
assert a[0] >= 1 and a[1] >= 3 and a[3:9] == [0] * 6, a
assert a[9] >= 1 and a[10] == a[9] and a[11] <= 30, a
entries = re.findall(r"fp elec lists after screen entry: ([^\n]*)", log)
assert any(re.fullmatch(r"3: MMJ \S+  [\d.]+ m  \S.*\|  \+ 4: MMJ \S+  \S.*\|  \+ 5: MMJ \S+  \S.*", e)
		for e in entries), entries
print("%d run labels in %d listings, the twin's entry wrapped: %s" % (a[1], a[0],
		[e for e in entries if "|" in e]))
wraps = re.findall(r"fp elec wrap \d+: ([^\n]*)", log)
assert wraps == ["1: MMJ 3x1.5S  0.6 m|  PE N L1 L2 L3 S(A)",
		"PE N L1 L2 L3 2T(A) S(B) S(C)|  S(D) S(E)",
		"1: MMJ 3x1.5S  -|  + 2: MMJ 3x1.5S|  PE N L1 S(AB)",
		"0.6 m", "1: 0.6 m", "1: 0.6 m  unchecked  PE N L1|  + 2: PE N L2", "1 + 2"], wraps
print("entries of given values: %s" % wraps)
# [FP_TICK_N_PE] Every run's marks (a listing's ticks' too) at the end on
# its label's side: a listing's its leader's start
sides = re.findall(r"fp elec twins lists: (.+?) \|.*\| marks (\S*) \| side (\d+)/(\d+)(L?)", log)
odd = [x for x in sides if x[2] != x[3] or int(x[3]) != len(x[1].replace("/", ""))]
listed = [x for x in sides if x[4] and int(x[3]) > 0]
assert sides and not odd and listed, (odd, listed, len(sides))
print("marks on the label's side, %d listings' ticks marked: %s" % (len(listed), listed[0]))
# [FP_BOX_LABEL_LISTS] The switches' and boxes' labels: with listings
# off some meeting a symbol or a label, none listed; on, none, at least
# two listed (none where they went), each leader ending on its own
# symbol's edge (the entries off the rest and uncrossed: above)
def boxes(tag):
	m = re.search(r"fp elec lists %s screen boxes: entries (\d+), fallback (\d+), "
			r"off own symbol (\d+), overlapping box labels (\d+)" % tag, log)
	assert m, ("no boxes", tag)
	return [int(v) for v in m.groups()]
b, a = boxes("before"), boxes("after")
assert b[0] == 0 and b[3] > 0 and a[0] >= 2 and a[1:] == [0, 0, 0], (b, a)
print("box labels overlapping before: %d; after: %d, %d listed: %s" % (b[3], a[3], a[0],
		[e for e in entries if e.startswith("Desk")]))
# [FP_LABEL_NEAR_OWN] Every placed box label nearer its own symbol than
# another's, every placed run label nearer its own run's line than
# another's going its way or ticks drawn before its; with listings off
# (each where it went) some of either nearer another's: the case tries it
for tag in ("before", "after"):
	m = re.search(r"fp elec lists %s screen near: box labels (\d+), nearer another (\d+); "
			r"run labels (\d+), nearer another (\d+)" % tag, log)
	assert m, ("no near", tag)
	n = [int(v) for v in m.groups()]
	print("%s: %d box labels, %d nearer another symbol; %d run labels, %d nearer another run" %
			(tag, *n))
	for f in re.findall(r"fp elec lists %s screen near: (\w[^\n]*nearer [^\n]*)" % tag, log):
		print("  " + f)
	assert n[0] > 0 and n[2] > 0, (tag, n)
	assert n[1] > 0 and n[3] > 0 if tag == "before" else n[1] == n[3] == 0, (tag, n)
# X1a-X1b's label across X2a-X2b (at right angles through its middle,
# x 7000) on its run (z 1250; two blocks, a listing's entry one)
m = re.search(r"fp elec sides near: X1a-X1b: at [^;]*; \w+; ([^\n]*)", log)
assert m, "no X1a-X1b"
bl = [[float(v) for v in b.split()] for b in m.group(1).split("; ") if b]
assert len(bl) == 2 and all(abs(b[1] - 1250) < 300 for b in bl) and \
		any(abs(b[0] - 7000) < b[2] for b in bl), bl
print("X1a-X1b's label across X2a-X2b: %s" % bl)
# and X2a-X2b's ticks (three, marked: 52.5 by 41 mm about its label point)
# off X1a-X1b's label, which lies across it
m = re.search(r"fp elec sides near: X2a-X2b: at ([-\d.]+) ([-\d.]+) ([-\d.]+) ([-\d.]+);", log)
assert m, "no X2a-X2b"
x, z, ux, uz = map(float, m.groups())
tk = [x, z, 52.5, 41, ux, uz]
def meet(p, q):
	for r in (p, q):
		for ax, az in ((r[4], r[5]), (-r[5], r[4])):
			reach = sum(abs(t[4] * ax + t[5] * az) * t[2] + abs(-t[5] * ax + t[4] * az) * t[3]
					for t in (p, q))
			if abs((q[0] - p[0]) * ax + (q[1] - p[1]) * az) >= reach:
				return False
	return True
assert not any(meet(tk, b) for b in bl), (tk, bl)
print("X2a-X2b's ticks at %.0f %.0f off it" % (x, z))
PY
echo "PASS: run labels on their open side next to the run, off the walls; a crowded stack run's labels along it; those with no free spot in listings with leaders, box labels too"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/curves.png $t/stacks.png $t/wall.png $t/lists_before.png $t/lists.png $t/boxes_before.png $t/boxes.png $t/parallel.png $t/crossing.png"; fi
