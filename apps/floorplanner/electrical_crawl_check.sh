#!/bin/bash
# tier: full
# cost: ~30 s (2026-11-30)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_ELEC_CRAWL] Boxes off the walls in the attic and in the crawl space
# (fp_elec crawlcase: a lamp fed through the ceiling box Attic, an outlet
# fed through the ceiling junction Crawl by the floor's cavity, one
# circuit in conduit; the plan's 2600 mm ceiling). Attic made a junction
# box in the attic by its panel's Role and Place, its runs kept; Crawl put
# in the crawl space (ebox place 2). Each run's length, the To buy lines
# of the wires and the conduit, and the boxes' cuboids in 3D against a
# hand count: an attic box 300 mm over the ceiling, a crawl space box 300
# mm under the floor. A junction box put in the crawl space by the Box
# tool's Off a wall. The server refuses the attic for a wall box. Shots of
# Attic's panel and of the Box tool's (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_crawl_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_crawl; t=$CHECK_TMP
trap check_cleanup EXIT
# A dropdown of the panel at x y, and its item
pick() {
	echo "click DropDownList \"*\" $1 $2"; echo "wait_log 3000 dropdown_"
	echo "frames 5"; echo "click Text \"$3\""; echo "sync 5000"; echo "frames 5"
}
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
	# Attic at the view's middle, selected; its panel's Role at 1400 203,
	# Place at 1400 386
	cat <<C
event fp_elec crawlcase
wait_log 10000 fp elec: crawlcase
sync 5000
event fp_elec crawl before
event fp_elec view 2000 2000 3000 select
frames 5
mouse_pos 800 450
frames 3
mouse_down left
frames 2
mouse_up left
frames 5
event fp_elec sel attic
C
	pick 1400 203 "Junction box"
	pick 1400 386 "In the attic"
	cat <<C
screenshot $t/panel.png
event fp_elec boxset Crawl place 2
wait_log 5000 fp elec: boxset Crawl
sync 5000
event fp_elec boxset O1 place 1
wait_log 5000 fp elec: boxset O1
sync 5000
event fp_elec crawl after
event fp_elec view 3000 5500 3000 ebox 0 0
frames 5
C
	# The Box tool's Off a wall at 1468 207; a junction box put at the
	# view's middle, (3000, 5500), off the walls
	pick 1468 207 "In the crawl space"
	cat <<C
screenshot $t/tool.png
mouse_pos 800 450
frames 3
mouse_down left
frames 2
mouse_up left
wait_log 5000 fp elec: box placed
sync 5000
event fp_elec crawl placed
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=crawl timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the lengths ($t/f.log)"
import sys, re, math
log = open(sys.argv[1], errors="replace").read()
def crawl(tag):
	return re.findall(r"fp elec crawl " + tag + r": ([^\n]*)", log)
def runs(tag):
	return dict((k, int(v)) for k, v in (re.match(r"run (\S+ ?\S*): (\d+) mm", l).groups()
			for l in crawl(tag) if l.startswith("run ")))
def buy(tag):
	return dict(re.match(r"buy (.*): (\d+ \w+)$", l).groups() for l in crawl(tag)
			if l.startswith("buy "))
def boxes(tag):
	return [l for l in crawl(tag) if l.startswith("box ")]
# By hand: a run's length its path in the plan (box faces: the board at
# (1000, 50) 1500 up, O1 (5950, 2000) and O2 (50, 5000) 300 up) and up and
# down to its route's height (2 the ceiling's cavity at 2600, 1 the
# floor's at 0). Before: every box off the walls on the ceiling (2600)
h = lambda *p: sum(math.hypot(p[i] - p[i + 2], p[i + 1] - p[i + 3]) for i in range(0, len(p) - 2, 2))
def want(attic, crawl):
	return {"Main board-Attic": round(h(1000, 50, 2000, 2000) + 1100 + abs(attic - 2600)),
		"Attic-Lamp": round(2000 + abs(attic - 2600)),
		"Main board-O1": round(h(1000, 50, 5950, 2000) + 1100 + 2300),
		"O1-Crawl": round(h(5950, 2000, 4000, 5000) + 300 + abs(crawl)),
		"Crawl-O2": round(3950 + abs(crawl) + 300)}
for tag, w in (("before", want(2600, 2600)), ("after", want(2900, -300))):
	got = runs(tag)
	print(tag, got)
	assert got == w, (tag, got, w)
# To buy: each wire (PE, N, L1 the same runs) (length + 2 x 300 slack) x
# 1.1, the conduit length x 1.1, summed, rounded up to metres; the conduit
# 16 mm, three 1.5 mm2 wires fitting the plan's smallest
for tag in ("before", "after"):
	r = runs(tag).values()
	wire = math.ceil(sum((l + 600) * 1.1 for l in r) / 1000 - 1e-6)
	conduit = math.ceil(sum(l * 1.1 for l in r) / 1000 - 1e-6)
	b = buy(tag)
	print(tag, "wires %d m each, conduit %d m" % (wire, conduit), b)
	for k in ("ML wire ML 1.5 mm2 yellow-green", "ML wire ML 1.5 mm2 blue", "ML wire ML 1.5 mm2 brown"):
		assert b[k] == "%d m" % wire, (tag, k, b[k], wire)
	assert b["Conduit 16 mm"] == "%d m" % conduit, (tag, b)
# The totals moved: 300 mm more on each of Attic's two runs, 2600 + 300
# less on each of Crawl's
assert buy("before")["Conduit 16 mm"] != buy("after")["Conduit 16 mm"]
# Attic a junction box in the attic, its runs kept; Crawl in the crawl
# space; the cuboids: the attic's on the ceiling's top, facing up, the
# crawl space's under the floor's
assert boxes("after") == ["box Attic: role 0 place 1, height 2900, cuboid 2900 2910",
	"box Crawl: role 0 place 2, height -300, cuboid -310 -300",
	"box Lamp: role 4 place 0, height 2600, cuboid 2590 2600"], boxes("after")
assert buy("after")["Box Junction box, flush"] == "2 pcs" and buy("after")["Box Ceiling box, flush"] == "1 pcs", buy("after")
# The Box tool's: a junction box in the crawl space
new = [l for l in boxes("placed") if l.startswith("box junction box ")]
assert len(new) == 1 and new[0].endswith(": role 0 place 2, height -300, cuboid -310 -300"), boxes("placed")
# A wall box refused the attic
m = re.search(r"fp elec: boxset O1 place 1([^\n]*)", log)
assert m and "off the walls" in m.group(1), m and m.group(1)
print("runs to the attic and the crawl space measured to them; To buy follows; a wall box refused")
PY
echo "PASS: boxes in the attic and the crawl space: run lengths, To buy, 3D heights, Attic's role and place by its panel, the server's refusal on a wall"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/panel.png $t/tool.png"; fi
