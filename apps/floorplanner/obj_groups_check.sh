#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-01)
# covers: apps/floorplanner/main/client_lua/objgroup.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/pick.lua apps/floorplanner/main/main.cpp
# [FP_OBJ_GROUPS]: a local plan og, editing: two boxes and a voxel volume
# (a drive event, all three selected), Ctrl+G groups them. In the plan
# view, 10 mm a pixel round (0, 0): a click off them selects nothing, one
# on the first box all three; Alt+click the second box alone (its panel's
# Ungroup ungroups, Ctrl+Z groups them again); a click and
# a double click on the first box it alone; a box selection over part of
# the group all of it. Then a drag of the first box 1000 mm, the Right key
# a grid step, Z a 15 degree turn and a drag in 3D move or turn all three
# alike (as the server has them, after a sync); the turn about their
# middle. Ctrl+D copies them as a second group, Delete takes the copies
# and their group, Ctrl+Z gives them back, and twice more (the copy's
# voxels a step of their own) takes them away again. Ctrl+Shift+G
# ungroups, Ctrl+Z groups again. [FP_GROUP_MOVE]: the volume hung from
# the ceiling, the group's panel's X mm (its footprints' middle), Up twice
# in it (two steps), Z mm and Y mm typed (a Y that would take
# the hung one below 0 moves none), four walls round it, then its Gap +X
# (Tab on to -X, which acts on the gap +X left), +Z and -Z mm: each moves
# every member alike (the hung one's offset the other way), and Ctrl+Z
# twice takes back the last two, one each. [FP_GROUP_OFFSET] The Y
# typed (the standing members and the hung one up alike) is one undo
# step. Ctrl+C, Ctrl+V pastes them as a group. A
# second run on the same files finds the groups as they were.
# [FP_ROUND_SHAPES] Then a cylinder and a sphere (box definitions' round 1
# and 2): their footprints ellipses of 32 points and their heights, their
# meshes' vertices and drawn boxes in 3D, a ray down through each one's
# box's corner missing it and one through its middle picking it;
# screenshots round2d.png and round3d.png. A
# screenshot of the group selected as group.png, in 3D group3d.png
# (KEEP_TMP=1 keeps them).
# [FP_GROUP_OFFSET] A third run, plan og2: Select's filter Objects only, a
# group of a box and a lamp box; a click on the box and a box selection
# over it take both ("Group of 2 objects", its X, Z and Y fields, lamp.png);
# the filter turned to Lamps only keeps the group whole, Walls only drops it.
#   apps/floorplanner/obj_groups_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_objgroups; t=$CHECK_TMP
ctrl() { printf 'keydown ctrl\nframes 2\nkeypress %s\nframes 2\nkeyup ctrl\n' "$1"; }
click_at() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"
	echo "frames 2"; echo "mouse_up left"; echo "frames 2"
}
# A drag from (x0, y0) to (x1, y1), in steps
drag() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"; echo "frames 2"
	for i in 1 2 3 4; do
		echo "mouse_pos $(($1 + ($3 - $1) * i / 4)) $(($2 + ($4 - $2) * i / 4))"
		echo "frames 2"
	done
	echo "mouse_up left"
}
# The focused field typed $1, then the key $2 (Return)
typed() {
	printf 'frames 2\nkeypress End\nkeydown shift\nkeypress Home\nkeyup shift\n'
	printf 'text %s\nkeypress %s\n' "$1" "${2:-Return}"
}
# The group panel's field labelled $1 typed $2, then the key $3 (Return)
field() { printf 'event fp_objgroup field %s\n' "$1"; typed "$2" "${3:-}"; }
dump() { printf 'sync 5000\nframes 3\nevent fp_objgroup dump %s\n' "$1"; }
start() {
	cat <<C
wait_log 60000 Entered the plan og
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
C
}
{
	start
	cat <<C
event fp_objgroup fixture
wait_log 5000 fp_objgroup: fixture done
sync 5000
frames 3
C
	ctrl G
	echo "wait_log_any 5000 fp objgroup: grouped 3"
	dump grouped
	# The boxes at (550, 400) and (700, 400), the volume over the first
	click_at 550 700; dump none
	echo "delay 500"; click_at 550 400; dump click
	echo "screenshot $t/group.png"
	echo "delay 500"; echo "keydown alt"; click_at 700 400; echo "keyup alt"; dump alt
	# The member alone's panel ungroups too; undone
	echo 'click Button "Ungroup (Ctrl+Shift+G)"'; dump memberungrouped
	ctrl Z; dump memberregrouped
	echo "delay 500"; click_at 550 400; click_at 550 400; dump double
	echo "delay 500"; click_at 550 700; drag 680 330 760 470; dump box
	echo "delay 500"; drag 550 400 650 400; dump drag
	echo "keypress Right"; dump key
	echo "keypress Z"; dump turn
	echo "event fp_objgroup view3d"; echo "frames 10"
	drag 550 400 650 400; dump drag3d; echo "screenshot $t/group3d.png"
	echo "keypress F1"; echo "frames 3"
	ctrl D; dump copy
	echo "keypress Delete"; dump deleted
	# (the copy's voxels are an undo step of their own)
	ctrl Z; dump undo1
	ctrl Z; ctrl Z; dump undo3
	echo "event fp_objgroup select"; echo "frames 3"
	printf 'keydown shift\nframes 2\n'; ctrl G; printf 'keyup shift\n'
	echo "wait_log_any 5000 fp objgroup: ungrouped 1"
	dump ungrouped
	ctrl Z; dump regrouped
	echo "event fp_objgroup ceiling"; echo "wait_log_any 5000 fp_objgroup hung"
	echo "event fp_objgroup select"; dump fbase
	field "X mm" 3000; dump fx
	# Up twice in the field: two steps, each from where the last left it
	printf 'event fp_objgroup field X mm\nframes 2\nkeypress Up\nframes 3\n'
	printf 'keypress Up\nframes 3\nkeypress Return\n'; dump fnudge
	field "Z mm" 2000; dump fz
	field "Y mm" 200; dump foff
	# [FP_GROUP_OFFSET] one undo step, then again
	ctrl Z; dump foffundo
	field "Y mm" 200; dump foff2
	# The hung one's offset below 0: refused whole
	field "Y mm" 5000; dump frefused
	echo "event fp_objgroup walls"; echo "wait_log_any 5000 fp_objgroup walls:"
	echo "event fp_objgroup select"; dump fwalls
	echo "screenshot $t/fields.png"
	# -X read, then +X typed and Tab on to -X, which the panel shows as it
	# was: its value acts on the gap the +X move left
	echo "event fp_objgroup field Gap -X mm"
	field "Gap +X mm" 1000 Tab; dump fgxp
	typed 500; dump fgxn
	field "Gap +Z mm" 800; dump fgzp
	field "Gap -Z mm" 300; dump fgzn
	ctrl Z; dump fundo1
	ctrl Z; dump fundo2
	ctrl C; ctrl V; echo "wait_log_any 5000 Pasted:"; dump pasted
	echo "quit"
} > "$t/cmds"
# [FP_ROUND_SHAPES] Run 2 then a cylinder and a sphere: in the plan
# view, then in 3D
{ start; dump reloaded
	echo "event fp_objgroup round"; echo "wait_log_any 5000 fp_objgroup round:"
	printf 'sync 5000\nframes 5\nevent fp_objgroup roundprobe\nscreenshot %s/round2d.png\n' "$t"
	echo "event fp_elec cam3d 3750 1800 2300 180 30"; echo "frames 10"
	printf 'event fp_objgroup roundprobe\nscreenshot %s/round3d.png\nquit\n' "$t"
} > "$t/cmds2"
for run in 1 2; do
	c=cmds; [ $run = 2 ] && c=cmds2
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=og timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/$c" > "$t/f$run.log" 2>&1 ||
		fail "drive $run ($t/f$run.log: $(grep -a "Command sequence failed" "$t/f$run.log" | tail -1))"
	if grep -aq "stack traceback\|Crash: SIG" "$t/f$run.log"; then
		fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f$run.log")"
	fi
done
cat "$t/f1.log" "$t/f2.log" | grep -a "fp_objgroup [a-z0-9]*: sel" | grep -av "cmdseq" |
	sed 's/.*fp_objgroup //' > "$t/dumps"
grep -a "fp_objgroup field .*: " "$t/f1.log" | sed 's/.*fp_objgroup field //' > "$t/fields"
made=$(grep -a "fp_objgroup: fixture done [0-9]" "$t/f1.log" | head -1 | sed 's/.*fixture done //')
hung=$(grep -a "fp_objgroup hung [0-9]*:" "$t/f1.log" | head -1 | sed 's/.*fp_objgroup hung \([0-9]*\):.*/\1/')
cat "$t/dumps" "$t/fields"
echo "made: $made hung: $hung"
# The unmoved Y below is the server's refusal, not a field that sent nothing
grep -aq "instance.offset out of range" "$t/f1.log" || fail "the Y 5000 not refused by the server ($t/f1.log)"
python3 -I - "$t/dumps" "$t/fields" "$made" "$hung" <<'PY' || fail "the groups ($t/f1.log, $t/f2.log)"
import sys, math, re
d = {}
for l in open(sys.argv[1]):
    m = re.match(r"(\w+): sel ?(.*) groups ?(.*) pos (.*) title (.*)$", l.strip())
    label, sel, groups, pos, title = m.groups()
    p = pos.split()
    d[label] = dict(sel=sorted(int(v) for v in sel.split()),
        groups=[sorted(int(v) for v in g.split(",")) for g in groups.split()],
        pos={int(p[i]): tuple(int(v) for v in p[i + 1:i + 5]) for i in range(0, len(p), 5)},
        title=title)
g = d["grouped"]
ids = sorted(g["pos"])
assert len(ids) == 3 and g["groups"] == [ids] and g["sel"] == ids, g
assert g["title"] == "Group of 3 objects", g["title"]
a, b, v = (int(x) for x in sys.argv[3].split())  # the boxes, the volume
assert sorted([a, b, v]) == ids, (sys.argv[3], ids)
assert d["none"]["sel"] == [], d["none"]
assert d["click"]["sel"] == ids, ("a click on a member", d["click"])
assert d["alt"]["sel"] == [b], ("Alt+click", d["alt"])
assert d["memberungrouped"]["groups"] == [] and d["memberregrouped"]["groups"] == [ids], (
    d["memberungrouped"], d["memberregrouped"])
assert d["double"]["sel"] == [a], ("a double click", d["double"])
assert d["box"]["sel"] == ids, ("a box over the second box", d["box"])
print("ok: a click selects the group, Alt+click and a double click one member, a box all;")
print("ok: a member's own panel ungroups")
def moved(f, t):
    return {i: (d[t]["pos"][i][0] - d[f]["pos"][i][0], d[t]["pos"][i][1] - d[f]["pos"][i][1]) for i in ids}
for f, t, want in (("box", "drag", (1000, 0)), ("drag", "key", (100, 0))):
    m = moved(f, t)
    assert all(m[i] == want for i in ids), (t, m)
m = moved("turn", "drag3d")
assert len(set(m.values())) == 1 and m[a] != (0, 0), ("a 3D drag", m)
print("ok: a drag, a key and a 3D drag move all three by", (1000, 0), (100, 0), m[a])
# The centre each one turned about (t = c + R(k - c)): one for all, and
# among them (the members' middles; a volume's is off its x, z)
k, t = d["key"]["pos"], d["turn"]["pos"]
c, s = math.cos(math.radians(15)), math.sin(math.radians(15))
a11, a12, a21, a22 = 1 - c, s, -s, 1 - c
det = a11 * a22 - a12 * a21
cs = []
for i in ids:
    rx, rz = t[i][0] - (k[i][0] * c - k[i][1] * s), t[i][1] - (k[i][0] * s + k[i][1] * c)
    cs.append(((a22 * rx - a12 * rz) / det, (a11 * rz - a21 * rx) / det))
    assert (k[i][2] - t[i][2]) % 360000 == 15000, ("yaw", i, k[i], t[i])
assert max(abs(p[j] - cs[0][j]) for p in cs for j in (0, 1)) < 4, ("one centre", cs)
assert all(min(k[i][j] for i in ids) < cs[0][j] < max(k[i][j] for i in ids) for j in (0, 1)), ("the middle", cs, k)
print("ok: Z turns all three 15 degrees about their middle")
cp = d["copy"]
new = sorted(set(cp["pos"]) - set(ids))
assert len(new) == 3 and cp["sel"] == new and sorted(cp["groups"]) == sorted([ids, new]), cp
assert cp["title"] == "Group of 3 objects", cp["title"]
assert sorted(d["deleted"]["pos"]) == ids and d["deleted"]["groups"] == [ids], d["deleted"]
assert sorted(d["undo1"]["pos"]) == sorted(ids + new) and sorted(d["undo1"]["groups"]) == sorted([ids, new]), d["undo1"]
assert sorted(d["undo3"]["pos"]) == ids and d["undo3"]["groups"] == [ids], d["undo3"]
print("ok: Ctrl+D a second group; Delete takes it whole; undone, and the copy undone")
assert d["ungrouped"]["groups"] == [] and d["regrouped"]["groups"] == [ids], (d["ungrouped"], d["regrouped"])
pa = d["pasted"]
new = sorted(set(pa["pos"]) - set(ids))
assert len(new) == 3 and pa["sel"] == new and sorted(pa["groups"]) == sorted([ids, new]), pa
assert sorted(pa["pos"][i][:2] for i in new) == sorted((x + 500, z - 500) for x, z, *_ in (pa["pos"][i] for i in ids)), pa
print("ok: ungrouped, grouped again by undo; Ctrl+C, Ctrl+V pastes a group")
# [FP_GROUP_MOVE] What each field read before it was typed
# (a label's values in the order read)
fv = {}
for l in open(sys.argv[2]):
    k, val = l.strip().rsplit(": ", 1)
    fv.setdefault(k, []).append(val)
assert all("none" not in fv.get(k, ["none"]) for k in ("X mm", "Z mm", "Y mm", "Gap +X mm", "Gap -X mm", "Gap +Z mm", "Gap -Z mm")), fv
h = int(sys.argv[4])  # the member hung from the ceiling
assert h in ids, (h, ids)
def step(f, t):
    return {i: tuple(d[t]["pos"][i][j] - d[f]["pos"][i][j] for j in (0, 1, 3)) for i in ids}
def alike(f, t, want, off=0):
    m = step(f, t)
    assert all(m[i][:2] == m[a][:2] for i in ids), ("not alike", t, m)
    assert abs(m[a][0] - want[0]) <= 1 and abs(m[a][1] - want[1]) <= 1 and (m[a][0], m[a][1]) != (0, 0), (t, want, m)
    for i in ids:
        assert m[i][2] == (-off if i == h else off), ("offset", t, m)
    return m[a][:2]
# The middle of the members' footprints: the boxes 600 mm square about
# their x, z, the volume 300 x 150 from its x, z (its two voxels along x)
def middle(t):
    xs, zs = [], []
    for i in ids:
        x, z, yaw = d[t]["pos"][i][:3]
        c, s = math.cos(math.radians(yaw / 1000)), math.sin(math.radians(yaw / 1000))
        rot = lambda lx, lz: (x + lx * c + lz * s, z - lx * s + lz * c)
        for lx, lz in ([(0, 0), (300, 0), (300, 150), (0, 150)] if i == v else
                [(-300, -300), (300, -300), (300, 300), (-300, 300)]):
            px, pz = rot(lx, lz)
            xs.append(px); zs.append(pz)
    return (min(xs) + max(xs)) / 2, (min(zs) + max(zs)) / 2
assert abs(middle("fbase")[0] - int(fv["X mm"][0])) <= 0.5 and abs(middle("fnudge")[1] - int(fv["Z mm"][0])) <= 0.5, (
    "the fields' X, Z", middle("fbase"), middle("fnudge"), fv)
r = [alike("fbase", "fx", (3000 - int(fv["X mm"][0]), 0))]
assert abs(middle("fx")[0] - 3000) <= 0.5, ("X typed", middle("fx"))
m = step("fx", "fnudge")
assert all(m[i] == (20, 0, 0) for i in ids) and abs(middle("fnudge")[0] - 3020) <= 0.5, ("Up twice", m, middle("fnudge"))
print("ok: Up twice in the X field moves the group two steps,", m[a])
r += [alike("fnudge", "fz", (0, 2000 - int(fv["Z mm"][0])))]
assert abs(middle("fz")[1] - 2000) <= 0.5, ("Z typed", middle("fz"))
m = step("fz", "foff")
want = 200 - int(fv["Y mm"][0])
assert want != 0 and all(m[i] == (0, 0, -want if i == h else want) for i in ids), ("offset", want, m)
assert d["foffundo"]["pos"] == d["fz"]["pos"] and d["foff2"]["pos"] == d["foff"]["pos"], (
    "the Y undone", d["fz"], d["foffundo"], d["foff2"])
print("ok: a Y typed moves the standing and the hung member up alike, one undo step")
assert d["foff"]["pos"][h][3] - (5000 - 200) < 0 and d["frefused"]["pos"] == d["foff"]["pos"], (
    "refused whole", d["foff"], d["frefused"])
print("ok: a Y below 0 for the hung member moves none")
assert d["fwalls"]["pos"] == d["foff"]["pos"], ("the walls moved something", d["fwalls"], d["foff"])
r += [alike("fwalls", "fgxp", (int(fv["Gap +X mm"][0]) - 1000, 0))]
# -X typed after the Tab: from the gap the +X move left, not the one shown
r += [alike("fgxp", "fgxn", (500 - int(fv["Gap -X mm"][0]) - r[-1][0], 0)),
      alike("fgxn", "fgzp", (0, int(fv["Gap +Z mm"][0]) - 800)),
      alike("fgzp", "fgzn", (0, 300 - int(fv["Gap -Z mm"][0])))]
assert d["fundo1"]["pos"] == d["fgzp"]["pos"] and d["fundo2"]["pos"] == d["fgxn"]["pos"], (
    "one undo a field", d["fundo1"], d["fundo2"])
print("ok: the group's X, Z (its footprints' middle), Y (the hung member's the other way) and gaps typed move all alike:", r, want)
print("ok: Tab on from +X to -X: -X acts on the gap +X left")
print("ok: Ctrl+Z takes back one field's move at a time")
r = d["reloaded"]
assert r["groups"] == pa["groups"] and r["pos"] == pa["pos"], (r, pa)
print("ok: the groups as they were after a restart")
PY
# [FP_ROUND_SHAPES] The cylinder's and the sphere's footprints (ellipses),
# heights, vertices and drawn boxes; picked through their middles, not
# through their boxes' corners
grep -a "fp_objgroup round: " "$t/f2.log" | grep -aq "round:  [0-9]" ||
	fail "the round objects not made ($(grep -a "fp_objgroup round: " "$t/f2.log"))"
python3 -I - "$t/f2.log" <<'PY' || fail "the round objects ($t/f2.log)"
import sys, re
rows = [l.split("fp_objgroup roundprobe ", 1)[1].split() for l in open(sys.argv[1], errors="replace")
        if "fp_objgroup roundprobe " in l and "command" not in l]
print("round:", rows)
want = {"1": ("32", (2600, 3400, -200, 200, 0, 900), 384, (800, 900, 400)),
        "2": ("32", (4200, 4800, -500, 500, 100, 700), 2880, (600, 600, 1000))}
got = {}
for r in rows:
    got.setdefault(r[1], []).append(r)
assert sorted(got) == ["1", "2"] and all(len(v) == 2 for v in got.values()), got
for k, (pts, ext, verts, size) in want.items():
    for r in got[k]:
        assert r[2] == pts and tuple(int(v) for v in r[3:9]) == ext, ("footprint", k, r)
        assert int(r[9]) == verts and r[16:] == ["miss", "hit"], ("mesh or pick", k, r)
    b = [int(v) for v in got[k][1][10:16]]
    assert all(abs(b[j + 3] - b[j] - size[j]) <= 2 for j in range(3)), ("3D box", k, b)
print("ok: a cylinder and a sphere: elliptic footprints, their meshes, picked by their shapes")
PY
# [FP_GROUP_OFFSET] A third run, plan og2: a group of a box and a lamp
# box, Select's filter Objects only
{
	start | sed 's/plan og$/plan og2/'
	printf 'event fp_objgroup filter objects\nwait_log_any 5000 fp select filter: objects on\n'
	printf 'event fp_objgroup lampgroup\nwait_log 5000 fp_objgroup lampgroup:\nsync 5000\nframes 3\n'
	click_at 550 400; dump lclick
	echo "screenshot $t/lamp.png"
	for f in "X mm" "Z mm" "Y mm"; do echo "event fp_objgroup field $f"; done
	echo "delay 500"; click_at 550 700; dump lnone
	drag 505 355 595 445; echo "frames 3"; dump lbox
	printf 'event fp_objgroup filter lamps\nwait_log_any 5000 fp select filter: lamps on\n'; dump llamps
	printf 'event fp_objgroup filter walls\nwait_log_any 5000 fp select filter: walls on\n'; dump lwalls
	echo "quit"
} > "$t/cmds3"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=og2 timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds3" > "$t/f3.log" 2>&1 ||
	fail "drive 3 ($t/f3.log: $(grep -a "Command sequence failed" "$t/f3.log" | tail -1))"
grep -aq "stack traceback\|Crash: SIG" "$t/f3.log" &&
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f3.log")"
grep -a "fp_objgroup [a-z0-9]*: sel\|fp_objgroup field .*: \|fp_objgroup lampgroup: " "$t/f3.log" |
	grep -av "cmdseq" | sed 's/.*fp_objgroup //' > "$t/dumps3"
cat "$t/dumps3"
python3 -I - "$t/dumps3" <<'PY' || fail "a group of a box and a lamp, Objects only ($t/f3.log)"
import sys, re
d, fv, ids = {}, {}, None
for l in open(sys.argv[1]):
    l = l.strip()
    m = re.match(r"(\w+): sel ?(.*) groups .* title (.*)$", l)
    if m:
        d[m.group(1)] = (sorted(int(v) for v in m.group(2).split()), m.group(3))
    elif l.startswith("lampgroup: "):
        ids = sorted(int(v) for v in l.split()[1:])
    elif l.startswith("field "):
        k, v = l[6:].rsplit(": ", 1)
        fv[k] = v
assert ids and len(ids) == 2, ids
assert d["lclick"] == (ids, "Group of 2 objects"), ("a click on the box", d["lclick"], ids)
assert all(fv.get(k, "none") not in ("none", "") for k in ("X mm", "Z mm", "Y mm")), fv
assert d["lnone"][0] == [] and d["lbox"][0] == ids, ("a box over the box alone", d["lbox"])
assert d["llamps"][0] == ids, ("Lamps only: kept whole", d["llamps"])
assert d["lwalls"][0] == [], ("Walls only: dropped whole", d["lwalls"])
print("ok: Objects only: a click on the box and a box over it take the lamp too, the group's X, Z, Y fields;")
print("ok: the filter turned to Lamps keeps the group whole, to Walls drops it whole")
PY
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/group.png $t/group3d.png $t/fields.png $t/round2d.png $t/round3d.png $t/lamp.png"
echo "PASS: objects grouped move, turn, copy, delete and undo as one"
