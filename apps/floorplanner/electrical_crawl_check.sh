#!/bin/bash
# tier: full
# cost: ~30 s (2026-11-30)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/overlay.lua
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
# [FP_ELEC_PICK_3D] Then Select's clicks in 3D and walking take a wall
# box and a ceiling box by their cuboids (O1 the guide's first); one
# beside them the wall or the room's ceiling, as before; O1 from behind
# its wall, or behind a voxel volume, the wall; a drag on it in 3D moves
# nothing; walking 350 mm off its wall's far face neither picks nor uses
# it (made a switch). Shots pick3d.png and pickwalk.png with O1
# selected, near.png the walk off the far face.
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
$(fp_mode)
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
event fp_room 0 0 6000 4000
sync 5000
event fp_elec view 3000 2000 3000 select
frames 3
C
	# [FP_ELEC_PICK_3D] Select's clicks in 3D (a room 0 0 6000 4000 added
	# for its ceiling): O1 (on the wall x = 6000's west face, 300 up)
	# straight ahead, its guide first, then a drag from it that moves
	# nothing; the wall 500 mm beside it; Lamp (the ceiling box at 4000,
	# 2000) 45 degrees up; the room's ceiling 600 mm beside it; O1 from
	# behind its wall. Walking: facing O1, the pointer on it and 300 px
	# right of it; under Lamp. Then O1 behind a voxel volume (a kind
	# Electrical's filter leaves out): the wall. Then O1 made a switch at
	# the eye's height and walked to from the wall's other side, 350 mm
	# off it (the pick looks through the wall there): no box hovered or
	# picked, nothing for E; in front of it, E would use it
	at() { # <tag> [x]: a click at the window's middle (or x), what it took
		echo "mouse_pos ${2:-800} 450"; echo "frames 3"
		[ "$1" = 3d_o1 ] || [ "$1" = walk_near ] && printf "event fp_elec hover %s\nevent fp_elec boxes %s\n" "$1" "$1"
		[ "$1" = walk_near ] && echo "event fp_view near"
		echo "mouse_click left"; echo "frames 3"
		echo "event fp_elec sel $1"; echo "event fp_sel_dump"
	}
	echo "event fp_elec cam3d 4000 300 2000 90 0"; at 3d_o1
	echo "frames 5"; echo "screenshot $t/pick3d.png"
	echo "event fp_elec where pre"; echo "mouse_down left"; echo "frames 2"
	for x in 850 900 950 1000; do echo "mouse_pos $x 450"; echo "frames 2"; done
	echo "mouse_up left"; echo "sync 5000"; echo "frames 3"; echo "event fp_elec where drag3d"
	echo "event fp_elec cam3d 4000 300 2500 90 0"; at 3d_beside
	echo "event fp_elec cam3d 4000 1600 1000 0 -45"; at 3d_lamp
	echo "event fp_elec cam3d 4600 1600 1000 0 -45"; at 3d_ceil
	echo "event fp_elec cam3d 8000 300 2000 -90 0"; at 3d_behind
	echo "event fp_elec lightface O1 1"; at walk_o1
	echo "frames 5"; echo "screenshot $t/pickwalk.png"
	at walk_beside 1100
	echo "event fp_elec lightface Lamp 1"; at walk_lamp
	cat <<C
event fp_volume 4300 1700 4 6 6 100
wait_log 5000 fp_volume:
sync 5000
event fp_elec view 3000 2000 3000 select
event fp_elec cam3d 3500 300 2000 90 0
C
	at 3d_voxel
	cat <<C
event fp_elec boxset O1 role 1
wait_log 5000 fp elec: boxset O1 role
sync 5000
event fp_elec boxset O1 height 1600
wait_log 5000 fp elec: boxset O1 height
sync 5000
event fp_elec lightface O1 1
frames 5
mouse_pos 800 450
frames 3
event fp_view front
event fp_elec cam3d 6400 1600 2000 -90 0
frames 3
C
	pick 215 28 "Walk (here)"
	at walk_near
	echo "frames 3"; echo "screenshot $t/near.png"
	echo "quit"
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
python3 -I - "$t/f.log" <<'PY' || fail "the 3D and walking picks ($t/f.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
bad = [m.group(0)[:200] for m in re.finditer(r".*(stack traceback|attempt to |Lua error|\.lua:\d+:).*", log)]
sel = re.findall(r"fp elec sel ((?:3d|walk)_\w+):([^\n]*)\n(?:.*\n)*?.*fp_sel: ([^\n]*)", log)
got = {k: (box.strip(), dump) for k, box, dump in sel}
# (each: the box Electrical's sel names, what fp_sel_dump has: the wall
# x = 6000, the room by its ceiling, the far wall x = 0, or nothing)
wall, room, far, none = r"wall 6000,0 to 6000,\d+ ", r"room .+ 4 from ", r"wall 0,0 to 0,\d+ ", r"$"
for k, box, dump in (("3d_o1", "O1 height 300", none), ("3d_beside", "none", wall),
		("3d_lamp", "Lamp height 0", none), ("3d_ceil", "none", room),
		("3d_behind", "none", wall), ("walk_o1", "O1 height 300", none),
		("walk_beside", "none", wall), ("walk_lamp", "Lamp height 0", none),
		("3d_voxel", "none", wall), ("walk_near", "none", far)):
	g = got.get(k)
	if not g or g[0] != box or not re.match(dump, g[1]):
		bad.append("%s: %s, not %s and %s" % (k, g, box, dump))
for k, want in (("3d_o1", r"hl \[ebox O1 hover\]"), ("walk_near", r"hl \[(?![^\]]*ebox)")):
	m = re.search(r"fp elec hover %s: ([^\n]*)" % k, log)
	if not (m and re.match(want, m.group(1))):
		bad.append("hover %s: %s, not %s" % (k, m and m.group(1), want))
# The 3D tooltip: O1's in front of it, none off the wall's far face
for k, want in (("3d_o1", r"earthed outlet .*'O1'"), ("walk_near", r"nil$")):
	m = re.search(r"fp elec boxes %s: tooltip ([^\n]*)" % k, log)
	if not (m and re.match(want, m.group(1))):
		bad.append("tooltip %s: %s, not %s" % (k, m and m.group(1), want))
# The drag on the selected O1 in 3D moved no box
where = lambda tag: sorted(re.findall(r"fp elec where %s: (box [^\n]*)" % tag, log))
if not where("pre") or where("pre") != where("drag3d"):
	bad.append("the drag in 3D: %s, then %s" % (where("pre"), where("drag3d")))
# O1 a switch: E uses it from in front; from behind its wall, 350 mm off
# it, nothing, walking there
views = dict(re.findall(r"fp_view \((\w+)\): ([^\n]*)", log))
if "right click:" not in views.get("front", ""):
	bad.append("front: %s" % views.get("front"))
if not re.match(r"walk: the camera at 6\.40, 1\.60, 2\.00 m, yaw -90\.0, pitch 0\.0$",
		views.get("near", "")):
	bad.append("near: %s" % views.get("near"))
if bad:
	print("\n".join(bad))
	sys.exit(1)
print("ok: boxes picked in 3D and walking")
PY
echo "PASS: boxes in the attic and the crawl space: run lengths, To buy, 3D heights, Attic's role and place by its panel, the server's refusal on a wall; boxes picked in 3D and walking"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/panel.png $t/tool.png $t/pick3d.png $t/pickwalk.png $t/near.png"; fi
