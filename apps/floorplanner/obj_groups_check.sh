#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-01)
# covers: apps/floorplanner/main/client_lua/objgroup.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/main.cpp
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
# ungroups, Ctrl+Z groups again; Ctrl+C, Ctrl+V pastes them as a group. A
# second run on the same files finds the groups as they were. A
# screenshot of the group selected as group.png, in 3D group3d.png
# (KEEP_TMP=1 keeps them).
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
dump() { printf 'sync 5000\nframes 3\nevent fp_objgroup dump %s\n' "$1"; }
start() {
	cat <<C
wait_log 60000 Entered the plan og
frames 3
click Button "Start editing"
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
	ctrl C; ctrl V; echo "wait_log_any 5000 Pasted:"; dump pasted
	echo "quit"
} > "$t/cmds"
{ start; dump reloaded; echo "quit"; } > "$t/cmds2"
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
cat "$t/dumps"
python3 -I - "$t/dumps" <<'PY' || fail "the groups ($t/f1.log, $t/f2.log)"
import sys, math, re
d = {}
for l in open(sys.argv[1]):
    m = re.match(r"(\w+): sel ?(.*) groups ?(.*) pos (.*) title (.*)$", l.strip())
    label, sel, groups, pos, title = m.groups()
    p = pos.split()
    d[label] = dict(sel=sorted(int(v) for v in sel.split()),
        groups=[sorted(int(v) for v in g.split(",")) for g in groups.split()],
        pos={int(p[i]): tuple(int(v) for v in p[i + 1:i + 4]) for i in range(0, len(p), 4)},
        title=title)
g = d["grouped"]
ids = sorted(g["pos"])
assert len(ids) == 3 and g["groups"] == [ids] and g["sel"] == ids, g
assert g["title"] == "Group of 3 objects", g["title"]
a, b, v = ids  # the boxes, then the volume (made in that order)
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
assert sorted(pa["pos"][i][:2] for i in new) == sorted((x + 500, z - 500) for x, z, _ in (pa["pos"][i] for i in ids)), pa
print("ok: ungrouped, grouped again by undo; Ctrl+C, Ctrl+V pastes a group")
r = d["reloaded"]
assert r["groups"] == pa["groups"] and r["pos"] == pa["pos"], (r, pa)
print("ok: the groups as they were after a restart")
PY
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/group.png $t/group3d.png"
echo "PASS: objects grouped move, turn, copy, delete and undo as one"
