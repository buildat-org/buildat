#!/bin/bash
# tier: full
# cost: ~50 s (2026-12-16)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/elec_runs3d.lua apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pick.lua apps/floorplanner/main/client_lua/framing.lua apps/floorplanner/main/client_data/Palette.glsl apps/floorplanner/main/client_data/fp_runs_walls_tech.xml apps/floorplanner/main/client_data/fp_runs_walls_image_tech.xml
# [FP_ELEC_RUNS_3D] Electrical's View panel's Show: the runs, on
# electrical_check.sh's case (a run each of the wall's cavity, the floor's
# cavity, the wall's surface and the ceiling's surface, the rest the
# ceiling's cavity), its rooms, a wall with a door and a window, a voxel
# volume, a box object in front of SW W, a lit lamp.
# The setting kept by the plan; set in the plan view, then three 2D edits:
# no tubes made (lazy); in 3D made once, a tube per run, each tube's ends
# at its boxes, its bends radiused, a wall cavity run inside its wall's
# thickness, a wall surface run on the face (both also against the walls'
# outlines); the walls see-through, the objects and the door leaves
# hidden, the lamp's light on. The finished install: all back as in 3D
# before, no tube shown; the runs again: nothing built again (a switch
# rebuilds nothing). SW W picked by a 3D click through the hidden object
# (the object in the way in the finished install). An edit in the view:
# shown as before; Floor's mode: all back. Walking: shown. A riser to a
# floor above: its ends at its boxes. [FP_ELEC_RUNS_3D_ROUTE] A wall
# route round its room's walls: the wall runs nowhere across a room
# (Data 1-Data 2 on opposite walls); tool_electrical_check's routecase,
# in the living room: a run round its corner, one by a handle 500 mm off
# its wall, the three of them in lanes on the walls they share; in the
# study a run past a window in its wall: round it. Circuit colours: each
# tube its circuit's colour, the scene not built again; the Circuits
# filter: that circuit's tubes alone; off: white. The View page: Show,
# Circuits and Circuit colours in 3D, the rest in the plan view. Shots
# runs3d.png, finished.png, walk.png, route.png, window.png, lanes.png,
# colours.png, mounts.png, riser.png, rear.png (KEEP_TMP=1 keeps them).
# Each flush box's mounting box by its install size (SW W's its own), none
# for the surface board, none in the plan view, with the framing alone
# too. [FP_ELEC_RUNS_3D_REAR] SW W from behind its wall: picked, its label
# behind its mounting box and its tooltip with the runs shown; in the
# finished install none of them.
# The review's: an outlet in the living room to one on the kitchen's far
# wall round the walls; an outlet under a window rising beside it; a
# mid-room handle with no spur; no rounded bend out of a room; the
# Circuits filter in 3D not building the scene again.
# [FP_ELEC_RUNS_3D_SPACE] Each tube its conduit's or its cables' size,
# never squeezed, a piece with no room in a warning colour: a room east
# of the case with a bunch under the ceiling, runs over a door (then
# with no room over it), runs past boxes and windows and round corners
# at one height each (below). Shots bunch.png, door.png, snake.png,
# corner.png, overflow.png, striped.png.
# [FP_ELEC_RUNS_3D_VERTICALS] Every two vertical pieces overlapping in
# height their radii and the gap apart, in every probe: the main board's
# six runs up into the ceiling, a switch over an outlet and outlets back
# to back each up to the ceiling (those at their boxes), two runs jogging
# at one corner, two risers to the floor above; legs next to a framed
# wall's end stud in its bays, three in a bay with room for two: one in a
# stud, that stud see-through in the framing, none with no room; opaque
# again with the framing alone and with the box moved away (below). Shots board.png, jog.png, column.png, studs.png,
# studs_forced.png, pair.png.
# [FP_ELEC_RUNS_3D_GAPS] A run between outlets either side of a room's
# corner whose wall hangs from the ceiling its full height: along it, the
# short way; one between outlets either side of a 600 mm gap in a room's
# wall: straight across it.
# [FP_ELEC_RUNS_3D_DEPTH] A wall of a 90 mm type (a 66 mm double framed
# core) and one of a 46 mm type (a 22 mm core) in line: on each a run
# along it crossed by a junction box's runs down into the floor and up
# into the ceiling: in the 66 mm core in another depth slot, with room;
# in the 22 mm one with no room at the crossing alone. Shots thick.png,
# thin.png.
# [FP_ELEC_RUNS_3D_ENDS] Every tube's end at a flush wall box in its
# mounting box, through a side; three outlets in a row, the middle one's
# run up through its top, a run between the outer two past it over or
# under it. Shots ends.png, side.png.
# [FP_ELEC_RUNS_3D_LEGS_CROSS] In a one-slot wall three outlets in a row,
# the middle one's two runs down into the floor, a run between the outer
# two: just over the box and its legs, not across them. Shot legs.png.
# (review) A box at the line's height: the outlet's leg at the outlet,
# round a corner and on one wall; a board by a corner, the run at its
# height round it: no piece off the walls; ten runs into one outlet: the
# entries apart. Shots fixcorner.png, fixmany.png.
# [FP_ELEC_RUNS_3D_STEPS] (E.check_r3case steps) an outlet's run to a box
# stacked over another just past a window: up beside the column (between
# the window's rough opening and the boxes), into the box's side facing
# the run, nothing in the window nor level at the box's height over it; a
# switch's run past a window by a handle in its span: up out of the
# switch's top, nothing in the window; nine runs into a box by a door near
# the room's corner (four over the door: more legs than fit there):
# nothing in the door, those with no room in the overflow colour by the
# corner; a run over a door inside its
# header: the header see-through, opaque once the run goes into the
# ceiling; runs at a box past that door along the wall one way (no out and
# back); boxes back to back: their run through both bottoms. Shots
# column3d.png, handle.png, doorside.png, header.png, headerframing.png,
# backtoback.png.
#   apps/floorplanner/electrical_runs3d_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_runs3d; t=$CHECK_TMP
trap check_cleanup EXIT
show() { # <0|1>
	echo "event fp_elec viewset el_show $1"; echo "wait_log 5000 fp elec: viewset el_show $1"
	echo "sync 5000"; echo "frames 3"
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
	cat <<C
event fp_elec case
wait_log 10000 fp elec: case
sync 5000
event fp_room 0 0 6000 4000
sync 5000
event fp_room 6000 0 9000 4000
sync 5000
event fp_room 0 4000 6000 7000
sync 5000
event fp_door make 0 -2000
wait_log 5000 fp_door: made
sync 5000
event fp_volume 4300 1700 4 6 6 100
wait_log 5000 fp_volume:
sync 5000
event fp_elec object 400 2000 600 1200 1500
sync 5000
event fp_runs3d lamp 2000 3000
wait_log 5000 fp runs3d: lamp
sync 5000
event fp_elec cam3d 10500 7000 -2500 -45 35
frames 3
event fp_runs3d probe base
event fp_elec view 4500 3500 9000 select
frames 3
C
	show 1
	echo "event fp_runs3d probe flat"
	# Three edits in the plan view with the runs on: routes 1 and 4
	for r in "KJ|Kitchen 1|1" "Living A|Living B|4" "Main board|KJ|2"; do
		echo "event fp_runs3d route $r"; echo "wait_log 5000 fp runs3d: route $r"
		echo "sync 5000"; echo "frames 2"
	done
	# [FP_ELEC_RUNS_3D_ROUTE] SW W's mounting box a size of its own
	for k in "install_w 100" "install_h 120" "install_d 60"; do
		echo "event fp_elec boxset SW W $k"; echo "wait_log 5000 fp elec: boxset SW W $k"
		echo "sync 5000"
	done
	cat <<C
event fp_runs3d probe edits2d
event fp_elec cam3d 10500 7000 -2500 -45 35
frames 5
event fp_runs3d probe 3d
screenshot $t/runs3d.png
C
	show 0
	echo "event fp_runs3d probe finished"; echo "screenshot $t/finished.png"
	show 1
	echo "event fp_runs3d probe again"
	# SW W (x 0's east face, z 2000, 1050 up) behind the box object at x
	# 100-700, clicked in 3D from the east: picked with the runs shown;
	# [FP_ELEC_RUNS_3D_REAR] from behind its wall (the west) too, its label
	# behind its mounting box, its tooltip
	pick() { # <tag> [<x y z yaw>]
		echo "event fp_elec view 4500 3500 9000 select"; echo "frames 3"
		echo "event fp_elec cam3d ${2:-2500 1050 2000 -90} 0"; echo "frames 3"
		echo "mouse_pos 800 450"; echo "frames 3"; echo "mouse_click left"
		echo "frames 3"; echo "event fp_elec sel $1"
	}
	pick runs_pick
	# (from 300 mm aside: the tooltip goes by the pointer's distance to
	# a face's middle, and SW E is in line behind it)
	pick runs_rear_pick "-1000 1050 2300 107"
	echo "event fp_elec rear runs SW W"; echo "screenshot $t/rear.png"
	# An edit in the view: shown again as it was; Floor's mode: all back
	cat <<C
event fp_runs3d route J1|Living A|4
wait_log 5000 fp runs3d: route J1|Living A|4
sync 5000
frames 3
event fp_runs3d probe edit3d
event fp_runs3d mode floor
frames 3
event fp_runs3d probe floor
event fp_runs3d mode electrical
frames 3
C
	show 0
	pick finished_pick
	pick finished_rear_pick "-1000 1050 2300 107"
	echo "event fp_elec rear finished SW W"
	show 1
	cat <<C
event fp_elec lightface sw1 1
frames 5
event fp_runs3d probe walk
screenshot $t/walk.png
event fp_elec routecase
wait_log 5000 fp elec: routecase
wait_log 5000 fp elec: routewin
sync 5000
event fp_elec cam3d 7000 1300 -1300 -45 25
frames 5
event fp_runs3d probe route
screenshot $t/route.png
event fp_elec cam3d 2500 1600 6300 -90 10
frames 3
screenshot $t/window.png
event fp_elec cam3d 6900 500 1700 -90 25
frames 3
screenshot $t/lanes.png
event fp_elec cam3d 10500 7000 -2500 -45 35
frames 3
event fp_runs3d probe precol
event fp_elec viewset el_tube_col 1
wait_log 5000 fp elec: viewset el_tube_col 1
sync 5000
frames 3
event fp_runs3d probe colours
screenshot $t/colours.png
event fp_elec viewset el_circuit 2
wait_log 5000 fp elec: viewset el_circuit 2
sync 5000
frames 3
event fp_runs3d probe one
event fp_elec viewset el_circuit 0
wait_log 5000 fp elec: viewset el_circuit 0
sync 5000
event fp_elec viewset el_tube_col 0
wait_log 5000 fp elec: viewset el_tube_col 0
sync 5000
frames 3
event fp_runs3d probe white
event fp_elec viewset el_show 2
wait_log 5000 fp elec: viewset el_show 2
sync 5000
frames 3
event fp_runs3d probe framingonly
screenshot $t/mounts.png
event fp_elec viewset el_show 1
wait_log 5000 fp elec: viewset el_show 1
sync 5000
frames 3
event fp_elec cam3d 10500 7000 -2500 -45 35
frames 3
C
	# [FP_ELEC_RUNS_3D_SPACE] a room east of the case, its runs; then the
	# door's top 40 under the ceiling: no room over it
	for w in "12000 0 18000 0" "12000 0 12000 5000" "18000 0 18000 5000" \
			"12000 5000 18000 5000" "20000 0 24000 0"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_room 12000 0 18000 5000
sync 5000
event fp_room 20000 -2000 24000 0
sync 5000
event fp_room 20000 0 24000 2000
sync 5000
event fp_elec spacecase
wait_log 10000 fp elec: spacecase
wait_log 5000 fp elec: spacewin
sync 5000
frames 5
event fp_runs3d probe space
event fp_elec cam3d 12900 2000 -900 0 -20
frames 3
screenshot $t/bunch.png
event fp_elec cam3d 15000 1700 -1500 0 -20
frames 3
screenshot $t/door.png
event fp_elec cam3d 16800 700 2000 90 5
frames 3
screenshot $t/snake.png
event fp_elec cam3d 15000 1800 1000 0 10
frames 3
screenshot $t/corner.png
event fp_elec spacedoor 40
wait_log 5000 fp elec: spacedoor 40
sync 5000
frames 5
event fp_runs3d probe overflow
event fp_elec cam3d 15000 1700 -1500 0 -20
frames 3
screenshot $t/overflow.png
event fp_elec viewset el_tube_col 1
wait_log 5000 fp elec: viewset el_tube_col 1
sync 5000
frames 3
event fp_runs3d probe striped
screenshot $t/striped.png
event fp_elec viewset el_tube_col 0
wait_log 5000 fp elec: viewset el_tube_col 0
sync 5000
C
	# [FP_ELEC_RUNS_3D_VERTICALS] a 4 x 3 m room east of the framed wall's
	for w in "26000 0 30000 0" "26000 0 26000 3000" "30000 0 30000 3000" "26000 3000 30000 3000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_room 26000 0 30000 3000
sync 5000
event fp_elec vertcase
wait_log 10000 fp elec: vertcase
wait_log 5000 fp elec: vertwin
sync 5000
frames 5
event fp_runs3d probe vert
event fp_elec viewset el_show 3
wait_log 5000 fp elec: viewset el_show 3
sync 5000
frames 3
event fp_elec cam3d 1000 1800 -1200 0 -5
frames 3
screenshot $t/board.png
event fp_elec cam3d 29500 1300 500 135 0
frames 3
screenshot $t/jog.png
event fp_elec cam3d 2500 1500 2800 0 0
frames 3
screenshot $t/column.png
event fp_elec cam3d 20150 1500 1100 180 15
frames 3
screenshot $t/studs.png
event fp_elec cam3d 23900 1500 1100 180 15
frames 3
screenshot $t/studs_forced.png
event fp_framing probe3d sthrough
event fp_elec viewset el_show 2
wait_log 5000 fp elec: viewset el_show 2
sync 5000
frames 3
event fp_framing probe3d sframing
event fp_elec viewset el_show 3
wait_log 5000 fp elec: viewset el_show 3
sync 5000
event fp_elec boxset VF B along 3000
wait_log 5000 fp elec: boxset VF B along 3000
sync 5000
frames 3
event fp_runs3d probe vfmoved
event fp_framing probe3d smoved
event fp_elec viewset el_show 1
wait_log 5000 fp elec: viewset el_show 1
sync 5000
event fp_elec cam3d 10500 7000 -2500 -45 35
frames 3
event fp_elec riser
wait_log 5000 fp elec riser:
sync 5000
frames 5
event fp_runs3d probe riser
screenshot $t/riser.png
event fp_elec riserpair
wait_log 5000 fp elec: riserpair
sync 5000
frames 5
event fp_runs3d probe pair
event fp_elec cam3d 1300 3000 2000 90 0
frames 3
screenshot $t/pair.png
C
	# [FP_ELEC_RUNS_3D_GAPS] a room whose north wall hangs its full height,
	# one with a 600 mm gap in its north wall (E.check_r3case)
	for w in "32000 0 36000 0" "32000 0 32000 3000" "36000 0 36000 3000" "32000 3000 36000 3000" \
			"38000 0 42000 0" "38000 0 38000 3000" "42000 0 42000 3000" "38000 3000 39700 3000" \
			"40300 3000 42000 3000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_room 32000 0 36000 3000
sync 5000
event fp_room 38000 0 42000 0 42000 3000 40300 3000 39700 3000 38000 3000
sync 5000
event fp_runs3d case gaps
wait_log 10000 fp elec: r3gaps done
wait_log 5000 fp elec: r3gapswall
sync 5000
frames 5
event fp_runs3d probe gaps
C
	# [FP_ELEC_RUNS_3D_DEPTH] a room whose south wall is a 90 mm type west
	# of 48000 and a 46 mm one east of it (E.check_r3case)
	for w in "44000 0 48000 0" "48000 0 52000 0" "44000 0 44000 3000" "52000 0 52000 3000" \
			"44000 3000 52000 3000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_room 44000 0 48000 0 52000 0 52000 3000 44000 3000
sync 5000
event fp_runs3d case depth
wait_log 10000 fp elec: r3depthtypes
wait_log 5000 fp elec: r3depth done
sync 5000
frames 5
event fp_runs3d probe depth
event fp_elec cam3d 46000 700 -1800 0 0
frames 3
screenshot $t/thick.png
event fp_elec cam3d 50000 700 -1800 0 0
frames 3
screenshot $t/thin.png
event fp_runs3d case ends
wait_log 10000 fp elec: r3ends done
sync 5000
frames 5
event fp_runs3d probe ends
event fp_elec cam3d 46250 450 3400 -148 15
frames 3
screenshot $t/ends.png
event fp_elec cam3d 44750 400 -400 -32 10
frames 3
screenshot $t/side.png
event fp_runs3d case legs
wait_log 10000 fp elec: r3legstype
wait_log 5000 fp elec: r3legs done
sync 5000
frames 5
event fp_runs3d probe legs
event fp_elec cam3d 52700 450 1500 -90 5
frames 3
screenshot $t/legs.png
C
	# (a room x 54000..60000, z 0..4000 for E.check_r3case fix)
	for w in "54000 0 60000 0" "54000 0 54000 4000" "60000 0 60000 4000" "54000 4000 60000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_room 54000 0 60000 4000
sync 5000
event fp_runs3d case fix
wait_log 10000 fp elec: r3fix done
sync 5000
frames 5
event fp_runs3d probe fix
event fp_elec cam3d 55200 1500 2600 -135 10
frames 3
screenshot $t/fixcorner.png
event fp_elec cam3d 57500 400 2600 0 5
frames 3
screenshot $t/fixmany.png
C
	# [FP_ELEC_RUNS_3D_STEPS] rooms x 62000..66000, 68000..71600 and
	# 74000..76000..78000, z 0..3000 (E.check_r3case steps)
	for w in "62000 0 66000 0" "62000 0 62000 3000" "66000 0 66000 3000" "62000 3000 66000 3000" \
			"68000 0 71600 0" "68000 0 68000 3000" "71600 0 71600 3000" "68000 3000 71600 3000" \
			"74000 0 78000 0" "74000 0 74000 3000" "78000 0 78000 3000" "74000 3000 78000 3000" \
			"76000 0 76000 3000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	for r in "62000 0 66000 3000" "68000 0 71600 3000" "74000 0 76000 3000" "76000 0 78000 3000"; do
		echo "event fp_room $r"; echo "sync 5000"
	done
	cat <<C
event fp_runs3d case steps
wait_log 10000 fp elec: r3steps done
wait_log 5000 fp elec: r3stepswin
sync 5000
frames 5
event fp_runs3d probe steps
event fp_elec cam3d 63700 1200 1700 180 0
frames 3
screenshot $t/column3d.png
event fp_elec cam3d 63700 2100 1000 0 20
frames 3
screenshot $t/handle.png
event fp_elec cam3d 71000 1900 1700 180 15
frames 3
screenshot $t/doorside.png
event fp_elec cam3d 74500 2700 900 90 25
frames 3
screenshot $t/header.png
event fp_elec viewset el_show 3
wait_log 5000 fp elec: viewset el_show 3
sync 5000
frames 3
screenshot $t/headerframing.png
event fp_elec viewset el_show 1
wait_log 5000 fp elec: viewset el_show 1
sync 5000
event fp_elec cam3d 76800 2500 1500 -90 30
frames 3
screenshot $t/backtoback.png
event fp_runs3d route K100|T101|2
wait_log 5000 fp runs3d: route K100|T101|2
sync 5000
frames 5
event fp_runs3d probe stepsmoved
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=runs3d timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the runs in 3D ($t/f.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
bad = [m.group(0)[:200] for m in re.finditer(r".*(stack traceback|attempt to |Lua error|\.lua:\d+:).*", log)]
P = {}
for m in re.finditer(r"fp runs3d probe (\w+): on (\w+) show (\d+) view (\w+), builds (\d+), "
		r"(\d+) tubes of (\d+) runs, see-through (\d+), palette (\d+), objects (\d+)/(\d+) on, "
		r"leaves (\d+)/(\d+) on, tube nodes (\d+) on, lights (\d+)/(\d+) on", log):
	k = m.group(1)
	v = [int(x) for x in m.groups()[4:]]
	P[k] = dict(on=m.group(2) == "true", show=int(m.group(3)), view=m.group(4), builds=v[0],
			tubes=v[1], runs=v[2], see=v[3], lit=v[4], obj_on=v[5], objs=v[6],
			leaves_on=v[7], leaves=v[8], nodes_on=v[9], lights_on=v[10], lights=v[11])
runs = {}
for m in re.finditer(r"fp runs3d run (\w+): (.+?)-(.+?) route (\d) r ([\d.]+): ends (\d+) (\d+), "
		r"(\d+) points, bend (\w+), offs ([^\n]*)", log):
	runs.setdefault(m.group(1), []).append(dict(a=m.group(2), b=m.group(3), route=int(m.group(4)),
			r=float(m.group(5)), ends=(int(m.group(6)), int(m.group(7))), n=int(m.group(8)),
			bend=m.group(9), offs=[tuple(float(x) for x in o.split("/")) for o in m.group(10).split()]))
for k in ("base", "flat", "edits2d", "3d", "finished", "again", "edit3d", "floor", "walk", "route",
		"colours", "one", "white", "framingonly", "space", "overflow", "striped", "riser", "vert",
		"vfmoved", "pair"):
	if k not in P:
		bad.append("no probe " + k)
if bad:
	print("\n".join(bad)); sys.exit(1)
print(P)
def want(k, cond, what):
	if not cond:
		bad.append("%s: %s (%s)" % (k, what, P[k]))
# The setting's round trip; lazy: nothing made in the plan view
want("flat", P["flat"]["show"] == 1 and not P["flat"]["on"] and P["flat"]["builds"] == 0, "set, none built")
want("edits2d", P["edits2d"]["builds"] == 0 and P["edits2d"]["tubes"] == 0, "2D edits built none")
# 3D: built once, a tube per run, the walls see-through, objects and leaves hidden
p = P["3d"]
want("3d", p["on"] and p["builds"] == 1 and p["tubes"] == p["runs"] == 15, "a tube per run, built once")
want("3d", p["see"] > 0 and p["objs"] > 0 and p["obj_on"] == 0, "walls see-through, objects hidden")
want("3d", p["leaves"] >= 1 and p["leaves_on"] == 0 and p["nodes_on"] >= 1, "leaves hidden, tubes on")
want("3d", p["lights"] >= 1 and p["lights_on"] == p["lights"], "the lamp's light on")
# The finished install: all back, nothing built
p = P["finished"]
want("finished", not p["on"] and p["show"] == 0 and p["see"] == 0 and p["obj_on"] == P["base"]["obj_on"] and
		p["leaves_on"] == p["leaves"] and p["nodes_on"] == 0 and p["builds"] == 1, "all back")
# The runs again: shown with no rebuild nor a tube built
p = P["again"]
want("again", p["on"] and p["builds"] == 1 and p["see"] > 0 and p["obj_on"] == 0 and
		p["nodes_on"] >= 1, "shown again, built none")
# An edit in the view: built again, shown as before; Floor's mode: all back
p = P["edit3d"]
want("edit3d", p["on"] and p["builds"] > P["again"]["builds"] and p["see"] > 0 and
		p["obj_on"] == 0 and p["leaves_on"] == 0 and p["nodes_on"] >= 1, "after an edit")
p = P["floor"]
want("floor", not p["on"] and p["see"] == 0 and p["obj_on"] == P["base"]["obj_on"] and
		p["leaves_on"] == p["leaves"] and p["nodes_on"] == 0 and p["lights_on"] == p["lights"],
		"Floor: all back")
# SW W behind the hidden box object: picked by a 3D click; the object in
# the way in the finished install
sel = dict(re.findall(r"fp elec sel (\w+_pick): ([^\n]*)", log))
if sel.get("runs_pick") != "SW W height 1050" or sel.get("finished_pick") == "SW W height 1050":
	bad.append("picks: %s" % sel)
# [FP_ELEC_RUNS_3D_REAR] From behind its wall: with the runs shown picked,
# its label behind its back (the box's 10 and its mounting box's 60 mm),
# its tooltip; in the finished install none of them
if sel.get("runs_rear_pick") != "SW W height 1050" or sel.get("finished_rear_pick") == "SW W height 1050":
	bad.append("picks from behind: %s" % sel)
rear = dict(re.findall(r"fp elec rear (\w+): ([^\n]*)", log))
m = re.match(r"label (-?\d+), back (-?\d+), tooltip .*'SW W'", rear.get("runs", ""))
if not (m and int(m.group(1)) < int(m.group(2)) == -70):
	bad.append("the label from behind: %s" % rear)
if not re.match(r"label none, back -70, tooltip (?!.*'SW W')", rear.get("finished", "")):
	bad.append("the label from behind, finished: %s" % rear)
# A wall route's points against the walls' outlines: a cavity run's all
# inside a wall, off its faces; a surface run's none, r (4) off a face
faces = re.findall(r"fp runs3d faces (3d|route): (.+?) route (\d): (\d+) of (\d+) in a wall, "
		r"([\d.]+) from a face, far ([\d.]+), sfar ([\d.]+), r ([\d.]+)", log)
if sorted(set(int(f[2]) for f in faces)) != [0, 3] or len([f for f in faces if f[0] == "route"]) != 16:
	bad.append("faces: %s" % faces)
for tag, name, route, k, n, dist, far, sfar, fr in faces:
	k, n, dist = int(k), int(n), float(dist)
	# [FP_ELEC_RUNS_3D_ROUTE] none across a room: each point and leg's
	# middle in a wall or by its face
	if float(far) > 10:
		bad.append("faces %s %s: far %s" % (tag, name, far))
	# (the rounded line: no bend out of the room, a U-turn's)
	if float(sfar) > 30:
		bad.append("faces %s %s: sfar %s" % (tag, name, sfar))
	if route == "0" and not (k == n and dist >= 5):
		bad.append("faces %s: %d of %d in, %.1f" % (name, k, n, dist))
	# ([FP_ELEC_RUNS_3D_SPACE] its cable's radius off)
	if route == "3" and not (k == 0 and abs(dist - float(fr)) < 1.5):
		bad.append("faces %s: %d of %d in, %.1f" % (name, k, n, dist))
# [FP_ELEC_RUNS_3D_ROUTE] The living room's runs: RC A-RC B round the
# corner (a point by it), RC C-RC A through its handle's point on the
# wall, not 500 mm off it; the runs on a shared wall in lanes: each
# pair sharing a stretch [FP_ELEC_RUNS_3D_SPACE] their radii and the
# 5 mm gap apart over most of it (tubes of their cables' sizes)
def lines_of(tag):
	out = {}
	for m in re.finditer(r"fp runs3d line %s: (.+?): ([^\n]*)" % tag, log):
		out.setdefault(m.group(1), []).append([tuple(float(c) for c in p.split(","))
				for p in m.group(2).split()])
	return out
def radii_of(tag):
	out = {}
	for r in runs.get(tag, []):
		out.setdefault(r["a"] + "-" + r["b"], []).append(r["r"])
	return out
lines, rad = lines_of("route"), radii_of("route")
def near(L, x, z, d):
	return any(abs(p[0] - x) < d and abs(p[2] - z) < d for p in L)
want("route", P["route"]["tubes"] == P["route"]["runs"] == 29, "every run's tube")
if not all(k in lines for k in ("RC A-RC B", "RC C-RC A", "RC C-RC B", "RW A-RW B", "RH A-RH B",
		"RX A-RX B", "RU A-RU B", "RM A-RM B")) or \
		len(lines.get("RS A-RS B", [])) != 6:
	bad.append("route lines: %s" % list(lines))
else:
	if not near(lines["RC A-RC B"][0], 5975, 25, 40):
		bad.append("RC A-RC B: no corner point: %s" % lines["RC A-RC B"][0])
	# ([FP_ELEC_RUNS_3D_SPACE] a point in a straight line taken out: on it)
	L = lines["RC C-RC A"][0]
	def on_seg(x, z, a, b):
		dx, dz = b[0] - a[0], b[2] - a[2]
		l2 = dx * dx + dz * dz
		t = 0 if l2 == 0 else max(0, min(1, ((x - a[0]) * dx + (z - a[2]) * dz) / l2))
		return ((x - a[0] - dx * t) ** 2 + (z - a[2] - dz * t) ** 2) ** 0.5
	if min(on_seg(3750, 25, a, b) for a, b in zip(L, L[1:])) > 40:
		bad.append("RC C-RC A: no point on the wall at the handle: %s" % lines["RC C-RC A"][0])
	def seg_d(p, a, b):
		ab = [b[i] - a[i] for i in range(3)]
		l2 = sum(c * c for c in ab)
		t = 0 if l2 == 0 else max(0, min(1, sum((p[i] - a[i]) * ab[i] for i in range(3)) / l2))
		return sum((p[i] - a[i] - ab[i] * t) ** 2 for i in range(3)) ** 0.5
	def plan_d(p, a, b):
		return seg_d((p[0], 0, p[2]), (a[0], 0, a[2]), (b[0], 0, b[2]))
	def samples(L):
		out = []
		for a, b in zip(L, L[1:]):
			n = max(1, int(seg_d(b, a, a) / 50))
			out += [tuple(a[i] + (b[i] - a[i]) * k / n for i in range(3)) for k in range(n)]
		return out
	# (RC A-RC B and RC C-RC A share RC A alone)
	for x, y in (("RC A-RC B", "RC C-RC B"), ("RC C-RC A", "RC C-RC B")):
		X, Y = lines[x][0], lines[y][0]
		shared = [p for p in samples(X) if min(plan_d(p, a, b) for a, b in zip(Y, Y[1:])) < 40]
		gap = rad[x][0] + rad[y][0] + 5 - 0.5
		apart = [p for p in shared if min(seg_d(p, a, b) for a, b in zip(Y, Y[1:])) >= gap]
		print("lanes %s / %s: %d of %d shared samples apart" % (x, y, len(apart), len(shared)))
		if len(shared) < 10 or len(apart) < 0.8 * len(shared):
			bad.append("lanes %s / %s: %d of %d apart" % (x, y, len(apart), len(shared)))
	# The window (its trim's width) in RW A-RW B's way: no point of its
	# line within 40 of it (CLEAR 50 off it), the line going round
	# ([FP_ELEC_RUNS_3D_SPACE] under it along its whole wall: from the
	# switches down, along, up, 4 points)
	win = [tuple(float(v) for v in m) for m in re.findall(
			r"fp runs3d item route: wall \d+ along (-?[\d.]+)-(-?[\d.]+) up (-?[\d.]+)-(-?[\d.]+)", log)]
	wins = win
	win = [w for w in win if 5800 < w[0] < 6800]
	L = lines["RW A-RW B"][0]
	inn = [p for p in samples(L) if win and win[0][0] - 40 < p[2] < win[0][1] + 40 and
			win[0][2] - 40 < p[1] < win[0][3] + 40]
	print("window %s: %d points, %d samples in it" % (win, len(L), len(inn)))
	if len(win) != 1 or inn or len(L) < 4:
		bad.append("window %s: %s in it, line %s" % (win, inn[:3], L))
	# The kitchen's window 30 under the ceiling, the run 300 under it
	# past it, not through its glass (its middle 1 in from its edges)
	# ([FP_ELEC_RUNS_3D_SPACE] no room over it: under it, 4 points); six
	# runs 60 up on a 400 mm stretch: each a tube, none under the floor,
	# their radii and the gap apart halfway along
	win = [w for w in wins if 6500 < w[0] < 8500]
	L = lines["RH A-RH B"][0]
	inn = [p for p in samples(L) if win and win[0][0] + 1 < p[0] < win[0][1] - 1 and
			win[0][2] + 1 < p[1] < win[0][3] - 1]
	print("ceiling window %s: %d points, %d samples in it, top %.0f" % (win, len(L), len(inn),
			max(p[1] for p in L)))
	if len(win) != 1 or inn or len(L) < 4:
		bad.append("ceiling window %s: %s in it, line %s" % (win, inn[:3], L))
	# [FP_ELEC_RUNS_3D_ROUTE] review: the outlet under the living room's
	# window rises beside it (no point of its line in it, CLEAR 50 less 10);
	# the mid-room handle gives no spur (RM A-RM B about the boxes' 2 m
	# apart in plan); RX A-RX B round the walls into the kitchen (its far
	# above)
	# (by its sill: the door case's wall has a window at along 3000 too)
	win = [w for w in wins if 2000 < w[0] < 3000 and w[2] == 800]
	L = lines["RU A-RU B"][0]
	inn = [p for p in samples(L) if win and win[0][0] - 40 < p[2] < win[0][1] + 40 and
			win[0][2] - 40 < p[1] < win[0][3] + 40]
	print("window over an outlet %s: %d samples in it, line %s" % (win, len(inn), L))
	if len(win) != 1 or inn:
		bad.append("window over an outlet %s: %s in it, line %s" % (win, inn[:3], L))
	L = lines["RM A-RM B"][0]
	plan_len = sum(((b[0] - a[0]) ** 2 + (b[2] - a[2]) ** 2) ** 0.5 for a, b in zip(L, L[1:]))
	print("mid-room handle: %.0f mm in plan, line %s" % (plan_len, L))
	if plan_len > 2100:
		bad.append("mid-room handle: %.0f mm, line %s" % (plan_len, L))
	ys = []
	for L in lines["RS A-RS B"]:
		mid = [p for p in samples(L) if abs(p[2] - 1700) < 30]
		ys.append(min(p[1] for p in mid) if mid else -1)
		if min(p[1] for p in L) < rad["RS A-RS B"][0] - 0.5:
			bad.append("RS A-RS B under the floor: %s" % L)
	ys.sort()
	print("six runs halfway: %s" % ys)
	if any(b - a < 2 * rad["RS A-RS B"][0] + 5 - 0.5 for a, b in zip(ys, ys[1:])):
		bad.append("six runs: %s" % ys)
# Circuit colours: each tube's first vertex its circuit's colour (none
# white), the scene not built again for it; the filter: circuit 2's four
# runs alone; off: all white. The View page's rows by the view.
PAL = ["0.85 0.20 0.10", "0.10 0.55 0.15", "0.10 0.35 0.85", "0.50 0.30 0.10",
	"0.55 0.10 0.70", "0.85 0.10 0.55"]
cols = {}
for m in re.finditer(r"fp runs3d colour (\w+): (.+?) circuit (\d+): ([\d. ]+)", log):
	cols.setdefault(m.group(1), []).append((m.group(2), int(m.group(3)), m.group(4).strip()))
gen = dict(re.findall(r"fp runs3d gen (\w+): (\d+)", log))
for name, n, rgb in cols.get("colours", []):
	if rgb != (PAL[(n - 1) % 6] if n else "1.00 1.00 1.00"):
		bad.append("colours %s circuit %d: %s" % (name, n, rgb))
if len(cols.get("colours", [])) != 29 or gen.get("colours") != gen.get("precol"):
	bad.append("colours: %d runs, gen %s after %s" % (len(cols.get("colours", [])),
			gen.get("colours"), gen.get("precol")))
one = cols.get("one", [])
# (the filter in 3D: the tubes alone made again, not the scene)
if P["one"]["tubes"] != 4 or set(c[1] for c in one) != {2} or \
		not gen.get("precol") == gen.get("one") == gen.get("white"):
	bad.append("the filter: %s, %s, gen %s" % (P["one"], one, gen))
if len(cols.get("white", [])) != 29 or any(c[2] != "1.00 1.00 1.00" for c in cols["white"]):
	bad.append("white: %s" % cols.get("white"))
# The flush boxes' mounting boxes: one each by its install size (SW W
# its own, the rest 70 x 70 x 47), none for the surface board; none made
# in the plan view; the filter's boxes alone; with the framing alone too
mounts = {}
for m in re.finditer(r"fp runs3d mounts (\w+): (\d+): ([^\n]*)", log):
	mounts[m.group(1)] = (int(m.group(2)), dict(x.rsplit(" ", 1) for x in m.group(3).split("; ") if x))
n, mm = mounts.get("3d", (0, {}))
print("mounting boxes 3d: %d %s" % (n, mm))
if n != 16 or mm.get("SW W") != "100x120x60" or "Main board" in mm or \
		any(v != "70x70x47" for k, v in mm.items() if k != "SW W"):
	bad.append("mounting boxes 3d: %d %s" % (n, mm))
if mounts.get("edits2d", (0,))[0] != 0:
	bad.append("mounting boxes in the plan view: %s" % (mounts.get("edits2d"),))
if sorted(mounts.get("one", (0, {}))[1]) != ["KJ", "Kitchen 1", "Kitchen 2", "SW K"]:
	bad.append("mounting boxes of circuit 2: %s" % (mounts.get("one"),))
p = P["framingonly"]
# (RX B a surface box)
if mounts.get("framingonly", (0,))[0] != 30 or p["tubes"] != 0 or p["nodes_on"] < 1:
	bad.append("the framing's mounting boxes: %s %s" % (mounts.get("framingonly"), p))
pages = dict(re.findall(r"fp elec: view page (\w+): ([^\n]*)", log))
print("view pages: %s" % pages)
p2 = pages.get("2d", "").split(", ")
if pages.get("3d") != "Show, Circuits, Circuit colours" or "Show" in p2 or \
		"Circuit colours" in p2 or "Legend" not in p2 or "Circuits" not in p2:
	bad.append("view pages: %s" % pages)
p = P["walk"]
want("walk", p["on"] and p["view"] == "walk" and p["obj_on"] == 0 and p["see"] > 0 and
		p["nodes_on"] >= 1 and p["tubes"] == p["runs"], "walking")
want("riser", P["riser"]["on"] and P["riser"]["tubes"] == P["riser"]["runs"] == 67, "the riser's tube")
# [FP_ELEC_RUNS_3D_ENDS] Each tube's end at a flush wall box in its
# mounting box (along, in from the face, up from its middle within its
# install size), entering through a side (not the back)
# (measured on the drawn line: its end point in the box, the first of its
# points out of the box out of a side face, the side logged; through the
# back only where the box's four sides are full)
inbox, endat = set(), {}
XYZ = r"(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)"
for m in re.finditer(r"fp runs3d end (\w+): (.+?) (\d): (\w+) \S+ of (\d+)x(\d+)x(\d+) box " + XYZ + " " +
		XYZ + " " + XYZ + ": ([^\n]*)", log):
	tag, name, k, side = m.group(1), m.group(2), int(m.group(3)), m.group(4)
	w, h, dd = (float(v) for v in m.groups()[4:7])
	o, U, N = [[float(v) for v in m.groups()[7 + 3 * i:10 + 3 * i]] for i in range(3)]
	def unit(v):
		n = sum(c * c for c in v) ** 0.5
		return [c / n for c in v]
	U, N = unit(U), unit(N)
	pts = [[float(c) for c in t.split(",")] for t in m.group(17).split()]
	loc = [(sum((P[i] - o[i]) * U[i] for i in range(3)), sum((P[i] - o[i]) * N[i] for i in range(3)),
			P[1] - o[1]) for P in pts]
	def outside(q):
		return abs(q[0]) > w / 2 + 0.01 or abs(q[2]) > h / 2 + 0.01 or not -0.01 < q[1] < dd + 0.01
	first = next((q for q in loc if outside(q)), None)
	got = None
	if first and -0.5 < first[1] < dd + 0.5:
		got = (first[0] > 0 and "right" or "left") if abs(first[0]) - w / 2 > abs(first[2]) - h / 2 else \
				(first[2] > 0 and "top" or "bottom")
	elif first and first[1] >= dd + 0.5:
		got = "back"
	endat[(tag, name, k)] = (side, loc[0], w, h)
	if outside(loc[0]) or got != side or side == "back" and not name.startswith("H0-"):
		bad.append("an end not in its box through a side: %s %s %d: logged %s, drawn %s, end %s, first out %s" %
				(tag, name, k, side, got, loc[0], first))
	else:
		inbox.add((tag, name, k))
sides = {}
for v in endat.values():
	sides[v[0]] = sides.get(v[0], 0) + 1
print("the ends' sides: %s" % sides)
# Each run: its ends at its boxes (a wall box's in its cavity a quarter of
# 100 mm in, or on its face r out), its bends radiused; a wall cavity
# run's points inside the wall, a wall surface run's r out of its face
for tag in ("3d", "riser"):
	rs = runs.get(tag, [])
	if len(rs) != P[tag]["tubes"]:
		bad.append("%s: %d runs logged" % (tag, len(rs)))
	routes = sorted(set(r["route"] for r in rs))
	if routes != [0, 1, 2, 3, 4]:
		bad.append("%s: routes %s" % (tag, routes))
	for r in rs:
		name = "%s %s-%s" % (tag, r["a"], r["b"])
		# ([FP_ELEC_RUNS_3D_ENDS] one in its mounting box below)
		if any(e > 30 and (tag, r["a"] + "-" + r["b"], k + 1) not in inbox
				for k, e in enumerate(r["ends"])):
			bad.append("%s: ends %s" % (name, r["ends"]))
		# (RC C-RC A straight: its handle on its line, its lane the middle)
		if r["n"] >= 3 and (r["bend"] == "none" or int(r["bend"]) <= 0) and \
				name[len(tag) + 1:] != "RC C-RC A":
			bad.append("%s: bend %s" % (name, r["bend"]))
		for off, th in r["offs"]:
			if r["route"] in (0, 1, 2) and not -th < off < 0:
				bad.append("%s: cavity off %s of %s" % (name, off, th))
			if r["route"] in (3, 4) and abs(off - r["r"]) > 1:
				bad.append("%s: surface off %s" % (name, off))
	ups = [r for r in rs if r["b"] == "Up"]
	if tag == "riser" and (len(ups) != 1 or ups[0]["route"] != 2):
		bad.append("riser: %s" % ups)
# [FP_ELEC_RUNS_3D_SPACE] The space room: the runs' tubes their
# conduits' sizes (16, 16, 20, 20, 25, 25 mm: radii 8 .. 12.5); along
# the stretch between their boxes (100 mm in from each) every two of
# them their radii and the 5 mm gap apart (centre lines; 1 mm for the
# log's rounding), none into the ceiling: the bunch 40 under it slid
# down, not squeezed. Over the door 100 under the ceiling the six runs
# (no cables: 4 mm, the size of a run with none) above its clearance,
# apart, in two depth layers (the wall's 50 mm cavity: half its 100 mm),
# none with no room; the legs from their switch side by side along the
# wall, not one on another. With its top 40 under the ceiling (no room
# over it in any layer) each of them with a piece with no room in WARN
# (striped WARN first with Circuit colours), still apart over it. The
# east wall's run past three outlets at 300 and a switch at 1100 at one
# height clear of all four (CLEAR and its radius off), up or down only at
# its ends; the west wall's past two windows side by side the same; the
# run round two corners at one height on all three walls, off the north
# wall's run and boxes. A framed interior wall (95 mm core, 13 mm boards)
# with a 20 mm conduit run along each face at 300: one cavity, the two
# tubes their radii and the gap apart in it, none with no room. On the
# rest (the case's ordinary runs) no piece with no room anywhere.
def apart(Ls, rs, lo, hi, axis, what, horiz=False):
	worst = None
	for i in range(len(Ls)):
		for j in range(i + 1, len(Ls)):
			Y = Ls[j]
			for p in samples(Ls[i]):
				if lo < p[axis] < hi:
					segs = [(a, b) for a, b in zip(Y, Y[1:]) if not horiz or abs(a[1] - b[1]) < 1]
					dd = min(seg_d(p, a, b) for a, b in segs) - rs[i] - rs[j] - 5
					worst = dd if worst is None else min(worst, dd)
	print("%s: least spare %s" % (what, worst))
	if worst is None or worst < -1:
		bad.append("%s: centre lines closer than the radii and the gap (%s)" % (what, worst))
def moves(L):
	# (the vertical direction's changes: each run of rising or falling
	# pieces one)
	n, last = 0, 0
	for a, b in zip(L, L[1:]):
		sg = (b[1] > a[1] + 1) - (b[1] < a[1] - 1)
		if sg and sg != last:
			n += 1
		last = sg or last
	return n
sl, sr = lines_of("space"), radii_of("space")
ol, orad = lines_of("overflow"), radii_of("overflow")
tops = dict((m.group(1), float(m.group(2))) for m in re.finditer(
		r"fp runs3d faces space: (.+?) route \d: .*, top ([\d.]+)", log))
need = ("SP NA-SP NB", "SP DA-SP DB", "SP SA-SP SB", "SP WA-SP WB", "SP CA-SP CB", "SP LA-SP LB")
if not all(k in sl for k in need) or len(sl["SP NA-SP NB"]) != 6 or len(sl["SP DA-SP DB"]) != 6 \
		or not all(k in ol for k in need):
	bad.append("space lines: %s" % sorted(sl))
else:
	top = tops["SP NA-SP NB"]
	print("space: radii %s, top %.0f" % (sr["SP NA-SP NB"], top))
	if sr["SP NA-SP NB"] != [8, 8, 10, 10, 12.5, 12.5]:
		bad.append("conduit radii: %s" % sr["SP NA-SP NB"])
	Ls, rs = sl["SP NA-SP NB"], sr["SP NA-SP NB"]
	apart(Ls, rs, 12600, 13200, 0, "the bunch under the ceiling")
	ys = sorted((min(p[1] for p in samples(L) if abs(p[0] - 12900) < 30), r) for L, r in zip(Ls, rs))
	print("the bunch at its middle: %s" % ys)
	if any(y + r > top + 0.5 for y, r in ys) or ys[0][0] > top - 40 - 20:
		bad.append("the bunch: into the ceiling or not slid down: %s" % ys)
	items = [tuple(float(v) for v in m) for m in re.findall(
			r"fp runs3d item space: wall \d+ along (-?[\d.]+)-(-?[\d.]+) up (-?[\d.]+)-(-?[\d.]+)", log)]
	door = [w for w in items if 2400 < w[0] < 2600 and w[2] < 1]
	Ls, rs = sl["SP DA-SP DB"], sr["SP DA-SP DB"]
	apart(Ls, rs, 14300, 15700, 0, "over the door")
	mids = [[p for p in samples(L) if abs(p[0] - 15000) < 30] for L in Ls]
	zs = sorted(set(round(m[0][2]) for m in mids if m))
	low = min(min(p[1] for p in m) for m in mids if m)
	print("over the door %s: depths %s, lowest %.0f, radii %s" % (door, zs, low, rs))
	if len(door) != 1 or len(zs) < 2 or low - rs[0] < door[0][3] + 50 - 0.5 or \
			any(o.startswith("SP DA-SP DB") for o in re.findall(r"fp runs3d over space: ([^\n]*)", log)):
		bad.append("over the door: %s, depths %s, lowest %.0f" % (door, zs, low))
	# ([FP_ELEC_RUNS_3D_ENDS] the legs as drawn, each line's longest
	# vertical: the lines start in the box)
	VLs = [(m.group(1), [dict(zip(("x", "z", "y0", "y1", "r"), [float(c) for c in v.split(",")] +
			[float(m.group(2))])) for v in m.group(3).split()])
			for m in re.finditer(r"fp runs3d vlines space: (.+?) r ([\d.]+): ([^\n]*)", log)]
	legs = sorted((v["x"], v["r"]) for v in (max(vs, key=lambda v: v["y1"] - v["y0"]) for n, vs in
			VLs if n == "SP DA-SP DB"))
	print("the legs at SP DA: %s" % legs)
	if any(b[0] - a[0] < a[1] + b[1] + 5 - 1 for a, b in zip(legs, legs[1:])):
		bad.append("the legs at SP DA: %s" % legs)
	# (no room: the tubes in the door itself, not those in its clearance
	# under the ceiling alone)
	ov = re.findall(r"fp runs3d over (overflow|striped): SP DA-SP DB: (\d+) pieces, ([\d. ]+)", log)
	lay = re.findall(r"fp runs3d: layout \d+: (\d+) of (\d+) runs with no room, (\d+) pieces", log)
	dtop = [float(m) for m in re.findall(r"fp runs3d item overflow: wall \d+ along 24\d\d-35\d\d up 0-(\d+)",
			log)]
	ys = [min(p[1] for p in samples(L) if abs(p[0] - 15000) < 30) for L in ol["SP DA-SP DB"]]
	inn = [y for y, r in zip(ys, orad["SP DA-SP DB"]) if dtop and y - r < dtop[0] - 0.5]
	print("no room: %s; in the door (its top %s): %s of %s; layouts %s" % (ov, dtop, inn, ys,
			lay[-3:]))
	for tag in ("overflow", "striped"):
		if not inn or len([o for o in ov if o[0] == tag and o[2].strip() == "1.00 0.30 0.05"]) != \
				len(inn) or len([o for o in ov if o[0] == tag]) != len(inn):
			bad.append("no room over the door %s: %s, in it %s" % (tag, ov, inn))
	apart(ol["SP DA-SP DB"], orad["SP DA-SP DB"], 14600, 15400, 0, "no room over the door",
			True)
	for name, lo, hi in (("SP SA-SP SB", 600, 3400), ("SP WA-SP WB", 900, 3100)):
		L = sl[name][0]
		held = set(round(p[1]) for p in samples(L) if lo < p[2] < hi)
		print("%s: %d vertical moves, held at %s, line %s" % (name, moves(L), held, L))
		if moves(L) > 2 or len(held) != 1:
			bad.append("%s snakes: %s" % (name, L))
	y, r = list(held)[0], sr["SP WA-SP WB"][0]
	if not (y + r < 900 - 50 + 0.5 or y - r > 1900 + 50 - 0.5):
		bad.append("SP WA-SP WB at %s: in a window's clearance" % y)
	y, r = list(set(round(p[1]) for p in samples(sl["SP SA-SP SB"][0]) if 600 < p[2] < 3400))[0], \
			sr["SP SA-SP SB"][0]
	if not all(abs(y - c) >= 40 + 50 + r - 0.5 for c in (300, 1100)):
		bad.append("SP SA-SP SB at %s: in a box's clearance" % y)
	if not all(k in sl for k in ("SP FA1-SP FA2", "SP FB1-SP FB2")):
		bad.append("framed wall lines: %s" % sorted(sl))
	else:
		F = [sl["SP FA1-SP FA2"][0], sl["SP FB1-SP FB2"][0]]
		apart(F, [sr["SP FA1-SP FA2"][0], sr["SP FB1-SP FB2"][0]], 20700, 23300, 0,
				"the framed wall's two faces")
		zs = [p[2] for L in F for p in L[1:-1]]
		print("the framed wall: %s" % F)
		if max(abs(z) for z in zs) > 47.5 - 10 + 1:
			bad.append("the framed wall: out of its core: %s" % F)
	others = [m for m in re.findall(r"fp runs3d over \w+: (.+?): ", log) if m not in ("SP DA-SP DB", "E1-E2",
			"GC-GD", "TW3-T1", "TW4-T1")]
	if others:
		bad.append("no room on ordinary runs: %s" % sorted(set(others)))
	L, M = sl["SP LA-SP LB"][0], sl["SP CA-SP CB"][0]
	# (away from the boxes: [FP_ELEC_RUNS_3D_DEPTH] a leg's foot steps to
	# its slot there)
	held = set(round(p[1]) for p in L[1:-1] if min(abs(p[0] - L[0][0]) + abs(p[2] - L[0][2]),
			abs(p[0] - L[-1][0]) + abs(p[2] - L[-1][2])) > 100)
	print("round two corners: %d vertical moves, held at %s; the north wall's at %s" % (
			moves(L), held, set(round(p[1]) for p in M[1:-1])))
	if moves(L) > 2 or len(held) != 1 or abs(list(held)[0] - 1100) < 2 * sr["SP LA-SP LB"][0] + 5 - 0.5:
		bad.append("round two corners: %s" % L)
# [FP_ELEC_RUNS_3D_VERTICALS] Each run's vertical pieces as placed (x,
# z, y0, y1, over, room off a stud) and as drawn (its line's): any two
# of the drawn ones overlapping in height their radii and the 5 mm gap
# apart (1 mm for the log's rounding), in every probe. The
# main board's six runs up into the ceiling: six legs apart; the switch
# over the outlet: their legs apart; outlets back to back: each leg at
# its box; two runs jogging at one corner: their
# jogs apart; the two risers up to Up apart. On the framed wall: the legs
# next to its end stud each clear of the studs (in a bay), none with no
# room; the three in a bay with room for two: a stud see-through
# (framing.lua's build and probe: its count too), none with no room; with
# the framing alone, and with that box moved away, none see-through. No
# piece with no room on the new runs.
V = {}
for m in re.finditer(r"fp runs3d verts (\w+): (.+?)-(.+?) r ([\d.]+): ([^\n]*)", log):
	vs = []
	for v in m.group(5).split():
		x, z, y0, y1, ov, sp = v.split(",")
		vs.append(dict(x=float(x), z=float(z), y0=float(y0), y1=float(y1), over=ov == "1",
				spare=None if sp == "-" else float(sp), r=float(m.group(4))))
	V.setdefault(m.group(1), []).append((m.group(2) + "-" + m.group(3), vs))
VL = {}
for m in re.finditer(r"fp runs3d vlines (\w+): (.+?)-(.+?) r ([\d.]+): ([^\n]*)", log):
	vs = []
	for v in m.group(5).split():
		x, z, y0, y1 = (float(c) for c in v.split(","))
		vs.append(dict(x=x, z=z, y0=y0, y1=y1, r=float(m.group(4))))
	VL.setdefault(m.group(1), []).append((m.group(2) + "-" + m.group(3), vs))
def vapart(tag):
	allv = [(n, k, v) for n, vs in VL.get(tag, []) for k, v in enumerate(vs)]
	worst = None
	for i in range(len(allv)):
		for j in range(i + 1, len(allv)):
			a, b = allv[i][2], allv[j][2]
			if min(a["y1"], b["y1"]) - max(a["y0"], b["y0"]) > 1:
				dd = ((a["x"] - b["x"]) ** 2 + (a["z"] - b["z"]) ** 2) ** 0.5 - a["r"] - b["r"] - 5
				if worst is None or dd < worst[0]:
					worst = (dd, allv[i][0], allv[j][0], a, b)
	print("verticals %s: %d, least spare %s" % (tag, len(allv), worst and worst[:3]))
	if worst and worst[0] < -1:
		bad.append("verticals %s too near: %s" % (tag, worst))
for tag in ("3d", "route", "space", "vert", "vfmoved", "riser", "pair"):
	vapart(tag)
vt = dict()
for n, vs in V.get("vert", []):
	vt.setdefault(n, []).append(vs)
def legs(name, y):
	# (each run's vertical from its box's height)
	return [[v for v in vs if abs(v["y0"] - y) < 2 or abs(v["y1"] - y) < 2][:1] for vs in
			vt.get(name, [])]
bl = [l[0] for k in range(1, 7) for l in legs("Main board-VB%d" % k, 1500) if l]
pos = sorted(set((round(v["x"]), round(v["z"])) for v in bl))
print("the board's six legs: %s" % pos)
if len(bl) != 6 or len(pos) != 6:
	bad.append("the board's legs: %s" % bl)
col = [l[0] for n, y in (("VS lo-VL", 300), ("VS hi-VL", 1100)) for l in legs(n, y) if l]
print("the column: %s" % col)
bb = [l[0] for n in ("VBB a-VL", "VBB b-VBB c") for l in legs(n, 300) if l]
print("back to back: %s" % bb)
if len(bb) != 2 or any(abs(v["x"] - 4500) > 0.5 for v in bb):
	bad.append("back to back: %s" % bb)
if len(col) != 2 or ((col[0]["x"] - col[1]["x"]) ** 2 + (col[0]["z"] - col[1]["z"]) ** 2) ** 0.5 < \
		col[0]["r"] + col[1]["r"] + 5 - 1:
	bad.append("the column: %s" % col)
jogs = [v for vs in vt.get("VK A-VK B", []) for v in vs if abs(v["x"] - 30000) < 200 and
		abs(v["z"]) < 200 and v["y0"] < 400 and v["y1"] > 2000]
print("the corner's jogs: %s" % jogs)
if len(jogs) != 2 or ((jogs[0]["x"] - jogs[1]["x"]) ** 2 + (jogs[0]["z"] - jogs[1]["z"]) ** 2) ** 0.5 < \
		jogs[0]["r"] + jogs[1]["r"] + 5 - 1:
	bad.append("the corner's jogs: %s" % jogs)
ups = [vs for n, vs in V.get("pair", []) if n == "J1-Up"]
tops = [max(vs, key=lambda v: v["y1"]) for vs in ups if vs]
print("the risers: %s" % tops)
if len(tops) != 2 or ((tops[0]["x"] - tops[1]["x"]) ** 2 + (tops[0]["z"] - tops[1]["z"]) ** 2) ** 0.5 < \
		tops[0]["r"] + tops[1]["r"] + 5 - 1:
	bad.append("the risers: %s" % tops)
fa = [l[0] for k in range(1, 5) for l in legs("VF A-VF C%d" % k, 300) if l]
fb = [l[0] for k in range(1, 4) for l in legs("VF B-VF D%d" % k, 300) if l]
print("by the end stud: %s; in a short bay: %s" % (fa, fb))
if len(fa) != 4 or any(v["spare"] is None or v["spare"] < -0.5 for v in fa):
	bad.append("by the end stud: %s" % fa)
studs = dict(re.findall(r"fp runs3d studs (\w+): (\d+): ", log))
sees = [int(m) for m in re.findall(r"fp framing: 3d \d+ cuboids, (\d+) see-through", log)]
print("studs see-through: %s, framing builds' %s" % (studs, sees))
if len(fb) != 3 or any(v["over"] for v in fb) or not any(v["spare"] is not None and v["spare"] < -0.5 for v in fb) or \
		int(studs.get("vert", 0)) < 1 or not sees or max(sees) < 1:
	bad.append("a short bay: %s, studs %s, %s" % (fb, studs, sees))
F3 = dict((m[0], (int(m[1]), int(m[2]))) for m in re.findall(
		r"fp framing probe3d (\w+): .*, see-through (\d+), (\d+) on", log))
print("framing's see-through studs: %s; vfmoved %s" % (F3, studs.get("vfmoved")))
if F3.get("sthrough", (0, 0))[0] < 1 or F3["sthrough"][1] < 1 or F3.get("sframing") != (0, 0) or \
		F3.get("smoved") != (0, 0) or studs.get("vfmoved") != "0":
	bad.append("see-through studs: %s, vfmoved %s" % (F3, studs.get("vfmoved")))
newo = [m for m in re.findall(r"fp runs3d over (?:vert|pair|3d|route|gaps|depth|ends|legs|fix): (.+?): ", log)
		if m not in ("SP DA-SP DB", "E1-E2", "GC-GD")]
if newo:
	bad.append("no room on the new runs: %s" % sorted(set(newo)))
# [FP_ELEC_RUNS_3D_GAPS] Along the room's north wall that hangs its full
# height (the short way, about 4.6 m, not round the room's other three
# walls, 9.4 m); across the 600 mm gap in the other's north wall, straight
# (no point off its line, not round the room)
gl = lines_of("gaps")
def plan_len(L):
	return sum(((b[0] - a[0]) ** 2 + (b[2] - a[2]) ** 2) ** 0.5 for a, b in zip(L, L[1:]))
for name, most in (("GA-GB", 5000), ("GC-GD", 2000)):
	L = gl.get(name, [None])[0]
	print("gaps %s: %s mm, line %s" % (name, L and round(plan_len(L)), L))
	if not L or plan_len(L) > most or name == "GC-GD" and any(abs(p[2] - 3000) > 100 for p in L):
		bad.append("gaps %s: %s" % (name, L))
# (the piece across the gap, 39700..40300 less the walls' half thickness,
# in the overflow colour: no wall to install it in; the rest not)
ga = [[float(v) for v in re.match(r"(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)-(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)$",
		c).groups()] for c in (re.findall(
		r"fp runs3d overat gaps: GC-GD: ([^\n]*)", log) or [""])[0].split()]
print("gaps: no room on GC-GD %s" % ga)
if len(ga) != 1 or not (39650 < min(ga[0][0], ga[0][3]) < 39800 and 40200 < max(ga[0][0], ga[0][3]) < 40350):
	bad.append("gaps: GC-GD's gap not in the overflow colour alone: %s" % ga)
# [FP_ELEC_RUNS_3D_DEPTH] In the 66 mm core the run along it at 300 and the
# junction box's legs down and up (its vertical pieces at x 46000) in depth
# slots their radii apart, none with no room; in the 22 mm core (one slot)
# the run along it with no room where the leg down crosses it alone (at x
# 50000, its radii and the gap either side), the rest of it and the legs
# with room
dl = lines_of("depth")
dv = dict((n, vs) for n, vs in VL.get("depth", []))
D, legs = dl.get("D1-D2", [None])[0], [v for n in ("DM-DF", "DM-DC") for v in dv.get(n, [])
		if abs(v["x"] - 46000) < 300 and v["y0"] < 300 < v["y1"]]
at = [p for p in samples(D or []) if abs(p[0] - 46000) < 30]
print("depth: the 66 mm core's run %s, legs %s" % (D, legs))
if not (D and legs and at and all(abs(p[2] - v["z"]) >= 20 - 0.5 for p in at for v in legs)):
	bad.append("depth: the 66 mm core: run %s, legs %s" % (D, legs))
oat = dict((m.group(1), m.group(2).split()) for m in re.finditer(r"fp runs3d overat depth: (.+?): ([^\n]*)", log))
print("depth: no room %s" % oat)
E = [[float(v) for v in re.match(r"(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)-(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)$",
		c).groups()] for c in oat.get("E1-E2", [])]
if len(E) != 1 or abs((E[0][0] + E[0][3]) / 2 - 50000) > 20 or abs(E[0][0] - E[0][3]) > 2 * (20 + 5) + 2 \
		or set(oat) - {"SP DA-SP DB", "E1-E2", "GC-GD"}:
	bad.append("depth: the 22 mm core's crossing: %s" % oat)
# [FP_ELEC_RUNS_3D_ENDS] The middle box's run up through its top; the run
# between the outer two past it over or under it (its 70 mm and the
# tube's radius clear), its ends through the sides they come from
ends = dict(((m.group(1), int(m.group(2))), m.group(3)) for m in re.finditer(
		r"fp runs3d end ends: (.+?) (\d): (\w+) ", log))
N = lines_of("ends").get("N1-N3", [None])[0]
near = [p for p in samples(N or []) if abs(p[0] - 46000) < 35 + 10]
print("ends: %s; the run past the middle box %s" % (ends, N))
if ends.get(("N2-NC", 1)) != "top" or not near or any(abs(p[1] - 300) < 35 + 10 - 0.5 for p in near) or \
		ends.get(("D1-D2", 1)) != "right" or ends.get(("D1-D2", 2)) != "left":
	bad.append("ends: %s, the run past the middle box %s" % (ends, N))
# [FP_ELEC_RUNS_3D_LEGS_CROSS] In the one-slot wall the run between the
# outer outlets past the middle one, whose two runs go down into the floor:
# just over its box and their legs (CLEAR and its radius over the box's
# 70 mm, not 100 mm more), clear of the legs (their radii apart), no piece
# with no room
Lr = lines_of("legs").get("L1-L2", [None])[0]
lv = [v for n, vs in VL.get("legs", []) if n in ("LM-LF1", "LM-LF2") for v in vs]
near = [p for p in samples(Lr or []) if abs(p[2] - 1500) < 35 + 10]
gap = min([((p[0] - v["x"]) ** 2 + (p[2] - v["z"]) ** 2) ** 0.5 - 20 for p in samples(Lr or []) for v in lv
		if v["y0"] - 10 < p[1] < v["y1"] + 10] or [99])
print("legs: the run past the box %s, its legs %s, least room off them %.1f" % (Lr, lv, gap))
if not near or any(not (250 + 35 + 10 - 0.5 < p[1] < 250 + 35 + 50 + 10 + 100) for p in near) or gap < -0.5 \
		or not lv:
	bad.append("legs: the run past the box %s, its legs %s" % (Lr, lv))
# [FP_ELEC_RUNS_3D_LEGS_CROSS] (review) A box at the line's height has no
# leg: the outlet's leg at the outlet, round a corner (K1-K2) and on one
# wall (K3-K4), not the other box's moved there
fv = dict((n, vs) for n, vs in VL.get("fix", []))
for name, x, z in (("K1-K2", 59600, 0), ("K3-K4", 54000, 1000)):
	vs = fv.get(name, [])
	print("fix %s: legs %s" % (name, vs))
	if not vs or any(abs(v["x"] - x) > 150 or abs(v["z"] - z) > 150 for v in vs):
		bad.append("fix %s: a leg not at the outlet: %s" % (name, vs))
# [FP_ELEC_RUNS_3D_ENDS] (review) A board by a corner, the run at its
# height round it to a lower box: in the walls (no point or leg's middle
# off them), its end at the board through a side
fb = re.findall(r"fp runs3d faces fix: KB-KL route 0: \d+ of \d+ in a wall, [\d.]+ from a face, far ([\d.]+)", log)
print("fix KB-KL: far %s, its end at the board %s" % (fb, endat.get(("fix", "KB-KL", 1))))
if not fb or float(fb[0]) > 1 or ("fix", "KB-KL", 1) not in inbox:
	bad.append("fix KB-KL: far %s, end %s" % (fb, endat.get(("fix", "KB-KL", 1))))
# (ten runs into one outlet: each side's entries their diameters apart,
# the back's only beyond the sides' room (two each), apart too)
H = [(v[0], v[1]) for (t, n, k), v in endat.items() if t == "fix" and n.startswith("H0-") and k == 1]
by = {}
for sd, q in H:
	by.setdefault(sd, []).append(q)
close = [(sd, a, b) for sd, l in by.items() for i, a in enumerate(l) for b in l[i + 1:]
		if ((a[0] - b[0]) ** 2 + (a[2] - b[2]) ** 2) ** 0.5 < 20 - 0.5]
print("fix H0: %d ends, by side %s, too close %s" % (len(H), dict((k, len(v)) for k, v in by.items()), close))
if len(H) != 10 or close or len(by.get("back", [])) > 10 - 8 or \
		any(len(by.get(sd, [])) != 2 for sd in ("top", "bottom", "left", "right")):
	bad.append("fix H0: %s, too close %s" % (by, close))
# [FP_ELEC_RUNS_3D_STEPS] (16 mm conduits) No piece with no room; a line's
# points every 5 mm: (a) the outlet's run to the box over another past
# the window: no point in the window's rough opening (x 62990..64210, 730
# to 2150 up, its radius in), none level at the box's height over the
# window, into the box's side facing the run (left), up beside the column
# (64218..64267); the switch's run past the window by a handle in it: up
# out of its top, no point in the window; (b) the runs into the box by
# the door, more than fit by the corner (some over the door): no point in
# the door (x 70585..71415, up to 2100); (c) the run
# over the door in the header: that header see-through, none after the
# run goes into the ceiling; the runs at the box past the door (K100-T101,
# T101-T100) along the wall one way (no out and back), the boxes back to
# back (M101-T101) each through its bottom
sp = lines_of("steps")
def fine(L, step=5):
	out = []
	for a, b in zip(L, L[1:]):
		n = max(1, int(max(abs(b[i] - a[i]) for i in range(3)) / step))
		out += [tuple(a[i] + (b[i] - a[i]) * k / n for i in range(3)) for k in range(n)]
	return out + L[-1:]
def inside(L, x0, x1, y0, y1, z0, z1, r=8):
	return [p for p in fine(L) if x0 - r + 0.5 < p[0] < x1 + r - 0.5 and y0 - r + 0.5 < p[1] < y1 + r - 0.5
			and z0 < p[2] < z1]
mine = ("SA-S15", "T3-TC", "K100-T101", "T101-T100", "M101-T101")
so = [n for n in re.findall(r"fp runs3d over steps: (.+?): ", log) if n in mine]
se = dict(((n, int(k)), sd) for (t, n, k), (sd, _, _, _) in endat.items() if t == "steps")
A, T = sp.get("SA-S15", [[]])[0], sp.get("T3-TC", [[]])[0]
lv = [(a, b) for a, b in zip(A, A[1:]) if abs(a[1] - 900) < 1 and abs(b[1] - 900) < 1 and
		min(a[0], b[0]) < 64210 + 8]
col = [a for a, b in zip(A, A[1:]) if abs(a[0] - b[0]) < 0.5 and abs(a[2] - b[2]) < 0.5 and a[1] < 700 and b[1] > 800]
print("steps: no room %s; ends %s; SA-S15 %s; T3-TC %s" % (so, se, A, T))
if so or not A or inside(A, 62990, 64210, 730, 2150, -100, 100) or lv or se.get(("SA-S15", 2)) != "left" or \
		len(col) != 1 or not 64218 - 0.5 < col[0][0] < 64267 + 0.5:
	bad.append("steps (a): no room %s, line %s, level over the window %s, end %s, up at %s" % (so, A, lv,
			se.get(("SA-S15", 2)), col))
if not T or inside(T, 62990, 64210, 730, 2150, 2900, 3100) or se.get(("T3-TC", 1)) != "top":
	bad.append("steps (a) by a handle: %s, end %s" % (T, se.get(("T3-TC", 1))))
din = [(n, inside(sp.get(n, [[]])[0], 70585, 71415, 0, 2100, -100, 100)[:1]) for n in
		("TD-T1", "TD2-T1", "TD3-T1", "TO1-T1", "TO2-T1", "TW1-T1", "TW2-T1", "TW3-T1", "TW4-T1")]
print("steps (b): in the door %s" % din)
if any(not sp.get(n) or d for n, d in din):
	bad.append("steps (b): in the door %s" % din)
hs = dict(re.findall(r"fp runs3d studs (steps|stepsmoved): \d+: ([^\n]*)", log))
print("steps (c): see-through %s" % hs)
hd = [h for h in hs.get("steps", "").split() if ":header:" in h and h not in hs.get("stepsmoved", h).split()]
if len(hd) != 1:
	bad.append("steps (c): the header see-through %s" % hs)
for n in ("K100-T101", "T101-T100"):
	L = sp.get(n, [[]])[0]
	back = [(a, b) for a, b in zip(L, L[1:]) if b[2] < a[2] - 1]
	if not L or back:
		bad.append("steps: %s back along the wall: %s in %s" % (n, back, L))
if (se.get(("M101-T101", 1)), se.get(("M101-T101", 2))) != ("bottom", "bottom"):
	bad.append("steps: back to back %s" % se)
if bad:
	print("\n".join(bad)); sys.exit(1)
print("ok: the runs in 3D")
PY
echo "PASS: the runs in 3D: built only when shown, a tube per run at its boxes, by route, the walls see-through, objects and door leaves hidden, all back, a switch rebuilding nothing"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/runs3d.png $t/finished.png $t/walk.png $t/route.png $t/window.png $t/lanes.png $t/colours.png $t/mounts.png $t/riser.png $t/rear.png $t/bunch.png $t/door.png $t/snake.png $t/corner.png $t/overflow.png $t/striped.png $t/board.png $t/jog.png $t/column.png $t/studs.png $t/studs_forced.png $t/pair.png $t/column3d.png $t/handle.png $t/doorside.png $t/header.png $t/headerframing.png $t/backtoback.png"; fi
