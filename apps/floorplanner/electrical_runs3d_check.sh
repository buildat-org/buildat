#!/bin/bash
# tier: full
# cost: ~30 s (2026-12-15)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/elec_runs3d.lua apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pick.lua apps/floorplanner/main/client_data/Palette.glsl apps/floorplanner/main/client_data/fp_runs_walls_tech.xml apps/floorplanner/main/client_data/fp_runs_walls_image_tech.xml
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
# floor above: its ends at its boxes. Shots runs3d.png, finished.png,
# walk.png, riser.png (KEEP_TMP=1 keeps them).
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
	# 100-700, clicked in 3D from the east: picked with the runs shown
	pick() { # <tag>
		echo "event fp_elec view 4500 3500 9000 select"; echo "frames 3"
		echo "event fp_elec cam3d 2500 1050 2000 -90 0"; echo "frames 3"
		echo "mouse_pos 800 450"; echo "frames 3"; echo "mouse_click left"
		echo "frames 3"; echo "event fp_elec sel $1"
	}
	pick runs_pick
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
	show 1
	cat <<C
event fp_elec lightface sw1 1
frames 5
event fp_runs3d probe walk
screenshot $t/walk.png
event fp_elec cam3d 10500 7000 -2500 -45 35
frames 3
event fp_elec riser
wait_log 5000 fp elec riser:
sync 5000
frames 5
event fp_runs3d probe riser
screenshot $t/riser.png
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
for m in re.finditer(r"fp runs3d run (\w+): (.+?)-(.+?) route (\d) r (\d+): ends (\d+) (\d+), "
		r"(\d+) points, bend (\w+), offs ([^\n]*)", log):
	runs.setdefault(m.group(1), []).append(dict(a=m.group(2), b=m.group(3), route=int(m.group(4)),
			r=int(m.group(5)), ends=(int(m.group(6)), int(m.group(7))), n=int(m.group(8)),
			bend=m.group(9), offs=[tuple(float(x) for x in o.split("/")) for o in m.group(10).split()]))
for k in ("base", "flat", "edits2d", "3d", "finished", "again", "edit3d", "floor", "walk", "riser"):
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
# A wall route's points against the walls' outlines: a cavity run's all
# inside a wall, off its faces; a surface run's none, r (4) off a face
faces = re.findall(r"fp runs3d faces 3d: (.+?) route (\d): (\d+) of (\d+) in a wall, ([\d.]+) from a face", log)
if sorted(set(int(f[1]) for f in faces)) != [0, 3]:
	bad.append("faces: %s" % faces)
for name, route, k, n, dist in faces:
	k, n, dist = int(k), int(n), float(dist)
	if route == "0" and not (k == n and dist >= 5):
		bad.append("faces %s: %d of %d in, %.1f" % (name, k, n, dist))
	if route == "3" and not (k == 0 and abs(dist - 4) < 1.5):
		bad.append("faces %s: %d of %d in, %.1f" % (name, k, n, dist))
p = P["walk"]
want("walk", p["on"] and p["view"] == "walk" and p["obj_on"] == 0 and p["see"] > 0 and
		p["nodes_on"] >= 1 and p["tubes"] == p["runs"], "walking")
want("riser", P["riser"]["on"] and P["riser"]["tubes"] == P["riser"]["runs"] == 16, "the riser's tube")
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
		if max(r["ends"]) > 30:
			bad.append("%s: ends %s" % (name, r["ends"]))
		if r["n"] >= 3 and (r["bend"] == "none" or int(r["bend"]) <= 0):
			bad.append("%s: bend %s" % (name, r["bend"]))
		for off, th in r["offs"]:
			if r["route"] in (0, 1, 2) and not -th < off < 0:
				bad.append("%s: cavity off %s of %s" % (name, off, th))
			if r["route"] in (3, 4) and off != r["r"]:
				bad.append("%s: surface off %s" % (name, off))
	ups = [r for r in rs if r["b"] == "Up"]
	if tag == "riser" and (len(ups) != 1 or ups[0]["route"] != 2):
		bad.append("riser: %s" % ups)
if bad:
	print("\n".join(bad)); sys.exit(1)
print("ok: the runs in 3D")
PY
echo "PASS: the runs in 3D: built only when shown, a tube per run at its boxes, by route, the walls see-through, objects and door leaves hidden, all back, a switch rebuilding nothing"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/runs3d.png $t/finished.png $t/walk.png $t/riser.png"; fi
