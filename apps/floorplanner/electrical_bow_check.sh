#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-29)
# covers: apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_ELECTRICAL] (12) Runs drawn bowed, on electrical_check.sh's case
# and a kitchen lamp more, its run drawn from it to KJ by the Run tool (so
# that its end b is toward the board): every run with no points an arc
# 10 % of its chord deep (600 mm at most), to the left as seen from its
# end toward the board; KJ's two runs north apart; a run picked by a click
# on its arc's apex, not on its chord's middle; a point added from the
# arc's middle by Select's drag, the curve through it rounded (no corner
# over 20 degrees between its drawn lines); each run's labels half way
# along its drawn line, or a fifth or more off where they would meet
# another label, along it there. [FP_RUN_HANDLE_SHAPES]: that run's one
# point on its chord's bisector, the run one arc through it (one centre),
# flipped with the point dragged across the chord; a second point added
# from the arc's quarter, the run straight through both, the corners
# rounded 50 mm; the Run tool's click 151 mm off a box's reach a point,
# one 81 mm off the run's end at the box, and with no run drawn a click
# on a run's line near a box the run; a sharp turn's rounding within 21
# mm of its point. [FP_HOVER_CONSISTENT] What a click would act on,
# highlighted (the guide's hl, the overlay's lines by colour): cyan where
# it selects (Select's box, run, a selected run's point; the Run tool's
# run), green where it does more (a run's +, the Run tool's start and end
# boxes and its next point, the Box tool's place), no accent end rings on
# a run under the Box tool. [FP_LABEL_CLICK_OWNER] A click on the board's
# label selects the board, on a run's label off its line the run. Shots
# of the living room and the kitchen with labels on, of the run with its
# point, flipped and with two, of the Run tool's point by KJ, Select's
# hover on a box and the selected run (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_bow_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_bow; t=$CHECK_TMP
trap check_cleanup EXIT
click_at() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"
	echo "frames 2"; echo "mouse_up left"
}
hover() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "event fp_elec hover $3"
}
drag() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"; echo "frames 2"
	echo "mouse_pos $((($1 + $3) / 2)) $((($2 + $4) / 2))"; echo "frames 2"
	echo "mouse_pos $3 $4"; echo "frames 3"; echo "mouse_up left"; echo "frames 2"
}
# Views 3000 mm tall in 900 px: x z at 800 + (x - cx) * 0.3, 450 - (z -
# cz) * 0.3. The kitchen's (7500, 3000): KJ (7500, 2000) at 800 750, the
# new lamp (7500, 3600) at 800 270. Living B-SW E's (5000, 2000): the
# chord from (4000, 2000) to SW E's end on its symbol's circle (5881,
# 2000: 2.3 units of 30 mm off its face 5950, [FP_RUN_END_AT_SYMBOL]),
# its middle (4941, 2000) at 782 450, the apex 188 mm north at 782 394.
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
# ([FP_BOARD_RUN_CUT] the board runs whole: their bows and labels)
event fp_elec viewset el_cut 0
sync 5000
sync 5000
event fp_elec view 7500 3000 3000 ebox 4 0
frames 5
C
	click_at 800 270; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec view 7500 3000 3000 erun 2"; echo "frames 5"
	click_at 800 270; echo "frames 3"; click_at 800 750
	echo "wait_log 5000 fp elec: run drawn"; echo "sync 5000"
	echo "event fp_elec view 5000 2000 3000 select"; echo "frames 5"
	# [FP_HOVER_CONSISTENT] Select's hover: Living B (4000, 2000), the run's
	# apex; once it is selected its arc's middle's + handle
	hover 500 450 selbox; echo "screenshot $t/hover_select.png"
	hover 782 394 selrun
	click_at 782 450; echo "frames 3"; echo "event fp_elec sel chord"
	click_at 782 394; echo "frames 3"; echo "event fp_elec sel apex"
	hover 782 394 selins
	# The arc's middle (its + handle) dragged to (5000, 2800)
	drag 782 394 800 210; echo "sync 5000"
	echo "event fp_elec where pt"
	cat <<C
event fp_elec curves bowed
event fp_elec viewset el_labels 15
sync 5000
frames 5
screenshot $t/point.png
event fp_elec view 3000 2000 4500 select
frames 10
screenshot $t/living.png
event fp_elec view 1500 400 1500 select
frames 5
C
	# [FP_LABEL_CLICK_OWNER] A click on the board's label "Main board" (at
	# 1072 59, left aligned) at (1200, 60), 200 mm right of its box; on
	# Living A-Living B's label (its bottom at 2230) over the run's apex
	# (3000, 2200), 70 mm over it, 42 px. The board, selected, dragged 40 px
	# by its label: not moved (it went to the pointer)
	hover 620 654 labelbox; click_at 620 654; echo "frames 3"; echo "event fp_elec sel labelbox"
	echo "event fp_elec where lb0"; drag 620 654 660 654; echo "sync 5000"
	echo "event fp_elec where lb1"
	echo "event fp_elec view 3000 2200 1500 select"; echo "frames 5"
	hover 800 408 labelrun; click_at 800 408; echo "frames 3"; echo "event fp_elec sel labelrun"
	cat <<C
event fp_elec view 7500 2000 4500 select
frames 10
screenshot $t/kitchen.png
event fp_elec curves labelled
event fp_elec view 5000 2000 3000 select
frames 5
C
	# [FP_RUN_HANDLE_SHAPES] The point's handle, on its arc's middle (4935,
	# 2799), dragged south of the chord to (5000, 1400); the flipped arc's
	# first quarter (4383, 1566)'s + dragged to (4000, 1400): two points
	click_at 781 210; echo "frames 3"; hover 781 210 selpt
	echo "screenshot $t/sel_run.png"
	drag 781 210 800 630; echo "sync 5000"
	echo "event fp_elec where flip"; echo "event fp_elec curves flip"
	echo "frames 3"; echo "screenshot $t/flip.png"
	drag 615 580 500 630; echo "sync 5000"
	echo "event fp_elec where two"; echo "event fp_elec curves two"
	echo "frames 3"; echo "screenshot $t/two.png"
	# The first point (4000, 1400) dragged to (6100, 1900): turns of 153
	# and 173 degrees
	drag 500 630 1130 480; echo "sync 5000"
	echo "event fp_elec where sharp"; echo "event fp_elec curves sharp"
	echo "frames 3"; echo "screenshot $t/sharp.png"
	# The Run tool (symbols 30 mm, a ceiling box's reach 1.3 of them, 39 mm):
	# from a new ceiling box at (6600, 3600) a click 151 mm west off KJ's
	# reach, at (7310, 2000), a point (7300 to the grid); one 81 mm off, at
	# (7380, 2000), the run's end at KJ
	cat <<C
event fp_elec viewset el_sym 30
wait_log 5000 fp elec: viewset el_sym 30
event fp_elec view 7500 3000 3000 ebox 4 0
frames 5
C
	# (the Box tool on KJ-Kitchen 2's line: a ceiling box's point, the run's
	# ends not ringed)
	hover 787 714 boxrun
	click_at 530 270; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec view 7500 3000 3000 erun 2"; echo "frames 5"
	# (no run drawn: a click on KJ-Kitchen 2's line 127 mm off KJ, at
	# (7457, 2120), takes the run, not KJ, with Select)
	hover 787 714 runsel
	click_at 787 714; echo "frames 3"; echo "event fp_elec sel runreach"
	echo "event fp_elec view 7500 3000 3000 erun 2"; echo "frames 5"
	hover 530 270 runstart
	click_at 530 270; echo "frames 3"; hover 530 270 runfrom; hover 743 750 runpt
	click_at 743 750; echo "frames 3"; hover 764 750 runend
	echo "screenshot $t/reach.png"; click_at 764 750
	echo "wait_log 5000 fp elec: run drawn"; echo "sync 5000"
	echo "event fp_elec where reach"
	echo "quit"
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=elec timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the bows, the picks or the labels ($t/f.log)"
import sys, re, math
log = open(sys.argv[1], errors="replace").read()
def curves(tag):
	out = {}
	for m in re.finditer(r"fp elec curves " + tag + r": ([^:\n]+): label ([^;]*); pts ([^\n]*)", log):
		name = re.sub(r"(ceiling box) \d+", r"\1 N", m.group(1))
		v = [float(x) for x in m.group(3).split()]
		out[name] = ([float(x) for x in m.group(2).split()], list(zip(v[0::2], v[1::2])))
	return out
cv = curves("bowed")
assert len(cv) == 16 and "ceiling box N-KJ" in cv, sorted(cv)
def sub(p, q): return (p[0] - q[0], p[1] - q[1])
def dist(p, q): return math.hypot(*sub(p, q))
def to_line(p, pts):
	best = 1e18
	for a, b in zip(pts, pts[1:]):
		dx, dz = sub(b, a)
		l2 = dx * dx + dz * dz
		u = 0 if l2 == 0 else max(0, min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dz) / l2))
		best = min(best, dist(p, (a[0] + dx * u, a[1] + dz * u)))
	return best
# Every run with no points: its drawn middle off the chord's middle by
# 10 % of the chord (600 at most), to the left walking from its end toward
# the board, which is a but for the new lamp's run (drawn from the lamp); a
# run between two boxes on one face of a wall bowed into the room
rev = {"ceiling box N-KJ"}
for name, (lab, pts) in sorted(cv.items()):
	if name == "Living B-SW E":
		continue
	assert len(pts) == 17, (name, len(pts))
	a, b, m = pts[0], pts[-1], pts[8]
	c = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
	ch = dist(a, b)
	depth = dist(m, c)
	want = min(0.1 * ch, 600)
	side = (b[0] - a[0]) * (m[1] - c[1]) - (b[1] - a[1]) * (m[0] - c[0])
	assert abs(depth - want) < 1.5, (name, depth, want)
	if name == "Desk 1-Desk 2":
		# Both on the study's south wall's face (z 6950): into the room
		assert m[1] < 6950 - 0.09 * ch, (name, m)
		continue
	assert (side < 0) == (name in rev), (name, side)
print("15 runs each an arc 10 % of its chord deep, on its side as seen from the board")
# KJ's two runs north (to Kitchen 2 and the new lamp) bow the same way,
# apart: the shorter one's apex off the longer, the longer's points
# beyond Kitchen 2 further
k2, k3 = cv["KJ-Kitchen 2"][1], cv["ceiling box N-KJ"][1]
assert k2[8][0] < 7500 and k3[8][0] < 7500, (k2[8], k3[8])
gap, far = to_line(k2[8], k3), max(to_line(p, k2) for p in k3)
print("KJ's two runs north: %.0f mm apart at the shorter's apex, %.0f at most" % (gap, far))
assert gap > 25 and far > 150, (gap, far)
# Picks: the chord's middle took no run, the apex Living B-SW E
assert re.search(r"fp elec sel chord: none\n", log), re.findall(r"fp elec sel chord: [^\n]*", log)
assert re.search(r"fp elec sel apex: run Living B-SW E\n", log), re.findall(r"fp elec sel apex: [^\n]*", log)
# [FP_RUN_HANDLE_SHAPES] The point from the arc's middle dragged to (5000,
# 2800), onto the drawn chord's bisector (SW E's end turned toward it on
# its symbol's circle: [FP_RUN_END_AT_SYMBOL]): (4935, 2799). One
# arc through both ends, its middle on the point: every drawn point as far
# from one centre (the circle through its ends and middle); north of the
# chord, then south of it where the point was dragged to (5000, 1400);
# no turn over 20 degrees between its lines
def circle(a, b, c):
	ax, az, bx, bz, cx, cz = a + b + c
	d = 2 * (ax * (bz - cz) + bx * (cz - az) + cx * (az - bz))
	ux = ((ax * ax + az * az) * (bz - cz) + (bx * bx + bz * bz) * (cz - az) + (cx * cx + cz * cz) * (az - bz)) / d
	uz = ((ax * ax + az * az) * (cx - bx) + (bx * bx + bz * bz) * (ax - cx) + (cx * cx + cz * cz) * (bx - ax)) / d
	return (ux, uz), dist(a, (ux, uz))
def one_arc(where, tag, mid):
	assert re.search(r"fp elec where %s: run Living B-SW E: pts %d %d\n" % ((where,) + mid), log), \
		re.findall(r"fp elec where %s: run Living B-[^\n]*" % where, log)
	pts = curves(tag)["Living B-SW E"][1]
	# (within 1 mm: SW E's end turned toward the pointer in the drag, toward
	# the point after it, elec_drag_update's simplification)
	assert len(pts) == 33 and dist(pts[16], mid) < 1, (tag, len(pts), pts[16])
	o, r = circle(pts[0], pts[16], pts[-1])
	off = max(abs(dist(p, o) - r) for p in pts)
	print("%s: one arc of radius %.0f through the ends and %s, its points within %.2f mm of it" % (tag, r, mid, off))
	assert off < 0.2, (tag, off)
	return pts
one_arc("pt", "bowed", (4935, 2799))
assert one_arc("flip", "flip", (4937, 1401))[8][1] < 2000
# Two points: the flipped arc's first quarter's + dragged to (4000, 1400);
# straight through them, the corners rounded: 50 mm round at the right
# angle, about that at the other (the drawn points to 0.1 mm), each
# turn's ends on the points' lines
assert re.search(r"fp elec where two: run Living B-SW E: pts 4000 1400 4937 1401\n", log), \
	re.findall(r"fp elec where two: run Living B-[^\n]*", log)
two = curves("two")["Living B-SW E"][1]
corner = [(4000, 1400), (4937, 1401)]
line = [(4000, 2000)] + corner + [two[-1]]
assert len(two) == 2 + 2 * 7, len(two)
for k, c in enumerate(corner):
	turn = two[1 + 7 * k:8 + 7 * k]
	_, r = circle(turn[0], turn[3], turn[6])
	ends = max(to_line(turn[0], line), to_line(turn[6], line))
	print("the corner at %s: radius %.1f, its ends %.2f mm off the points' lines" % (c, r, ends))
	assert abs(r - 50) < (1 if k == 0 else 3) and ends < 0.2, (c, r, ends)
# A sharp turn's rounding within 21 mm of its point: the first point
# moved to (6100, 1900), turns of 153 and 173 degrees
assert re.search(r"fp elec where sharp: run Living B-SW E: pts 6100 1900 4937 1401\n", log), \
	re.findall(r"fp elec where sharp: run Living B-[^\n]*", log)
sharp = curves("sharp")["Living B-SW E"][1]
gaps = [to_line(c, sharp) for c in ((6100, 1900), (4937, 1401))]
print("sharp turns: the line %.1f and %.1f mm off their points" % tuple(gaps))
assert all(g < 21.2 for g in gaps), gaps
# The Run tool: no run drawn, a click on a run's line near a box takes the
# run; drawing, a click 151 mm off KJ's reach a point, one 81 mm off KJ
assert "fp elec sel runreach: run KJ-Kitchen 2\n" in log, re.findall(r"fp elec sel runreach: [^\n]*", log)
assert re.search(r"fp elec where reach: run ceiling box \d+-KJ: pts 7300 2000\n", log), \
	re.findall(r"fp elec where reach: run ceiling box [^\n]*", log)
worst = 0
for name, (_, p) in cv.items():
	for a, b, c in zip(p, p[1:], p[2:]):
		u, v = sub(b, a), sub(c, b)
		if math.hypot(*u) > 0 and math.hypot(*v) > 0:
			ang = math.degrees(abs(math.atan2(u[0] * v[1] - u[1] * v[0], u[0] * v[0] + u[1] * v[1])))
			worst = max(worst, ang)
print("the sharpest turn of any run %.1f degrees" % worst)
assert worst < 20, worst
# The labels half way along each drawn line, along its direction there;
# or, where they would meet another label or a symbol, at two fifths,
# three fifths and so on (tool_electrical.lua's placement)
moved = []
for name, (lab, p) in curves("labelled").items():
	seg = [dist(a, b) for a, b in zip(p, p[1:])]
	found = None
	for f in (0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8):
		h = sum(seg) * f
		for (a, b), l in zip(zip(p, p[1:]), seg):
			if l > 0 and h <= l:
				at = (a[0] + (b[0] - a[0]) * h / l, a[1] + (b[1] - a[1]) * h / l)
				d = ((b[0] - a[0]) / l, (b[1] - a[1]) / l)
				break
			h -= l
		# (the direction within a drawn line's turn: the logged points are
		# rounded, and the place may be at a joint)
		if dist(at, lab[:2]) < 1 and abs(d[0] - lab[2]) < 0.1 and abs(d[1] - lab[3]) < 0.1:
			found = f
			break
	assert found is not None, (name, lab)
	if found != 0.5:
		moved.append("%s %.1f" % (name, found))
print("each run's labels along its curve, half way but %s" % (", ".join(sorted(moved)) or "none"))
assert len(moved) <= 4, moved
# [FP_HOVER_CONSISTENT] What a click acts on, highlighted in the guide's
# colour: cyan (hover) where it selects, green (place) where it does more;
# never in the selection's accent. [FP_LABEL_CLICK_OWNER] A label's click
# selects its box or run.
def hover(tag):
	m = re.search(r"fp elec hover %s: hl \[([^\]]*)\] lines accent (\d+) hover (\d+) place (\d+); left ([^\n]*)" % tag, log)
	return m and (m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4)), m.group(5))
want = {
	# Select: a box ringed (16 pieces), a run's line and its end boxes, the
	# selected run's + (a point added) and its point (moved)
	"selbox": lambda h: h[0] == "ebox Living B hover" and h[2] >= 16 and h[1] == 0,
	"selrun": lambda h: h[0] == "erun Living B-SW E hover" and h[2] > 32 and h[1] == 0,
	"selins": lambda h: h[0] == "erun Living B-SW E ins place" and h[3] >= 2 and h[4] == "drag: add a point here",
	"selpt": lambda h: h[0] == "erun Living B-SW E pt hover" and h[2] >= 4 and h[4] == "drag: move this point",
	# The Box tool on a run: where the box goes, no rings round the run's ends
	"boxrun": lambda h: h[0] == "point place" and h[1] == 0,
	# The Run tool: a run selected, a box to start at, the start box (its
	# click does nothing), the point a click adds, the box that ends it
	"runsel": lambda h: h[0] == "erun KJ-Kitchen 2 hover" and h[2] > 32 and h[1] == 0,
	"runstart": lambda h: re.match(r"ebox ceiling box \d+ place$", h[0]) and h[3] >= 16,
	"runfrom": lambda h: h[0] == "" and h[4] == "click another box to end the run",
	"runpt": lambda h: h[0] == "point place" and h[4] == "a point of the run here",
	"runend": lambda h: h[0] == "ebox KJ place" and h[3] >= 16,
	"labelbox": lambda h: h[0] == "ebox Main board hover",
	"labelrun": lambda h: h[0] == "erun Living A-Living B hover",
}
bad = [(k, hover(k)) for k, f in want.items() if not (hover(k) and f(hover(k)))]
for k, w in (("labelbox", "Main board height"), ("labelrun", "run Living A-Living B")):
	if not re.search(r"fp elec sel %s: %s" % (k, w), log):
		bad.append(("sel " + k, re.findall(r"fp elec sel %s: [^\n]*" % k, log)))
board = [re.findall(r"fp elec where %s: (box Main board: [^\n]*)" % k, log) for k in ("lb0", "lb1")]
if not board[0] or board[0] != board[1]:
	bad.append(("label drag", board))
assert not bad, bad
print("hover: %d highlights as their clicks would act, 2 label clicks their owners" % len(want))
PY
echo "PASS: runs bowed by their side from the board, picked on the curve, one point an arc flipping with it, two straight with rounded corners, labelled along it (half way, else off other labels), the Run tool's box reach; hover highlights as their clicks act, a label click its box or run"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/hover_select.png $t/sel_run.png $t/point.png $t/living.png $t/kitchen.png $t/flip.png $t/two.png $t/sharp.png $t/reach.png"; fi
