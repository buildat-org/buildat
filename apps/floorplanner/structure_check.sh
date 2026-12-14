#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-13)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/main/client_lua/geom.lua apps/floorplanner/main/client_lua/rebuild.lua
# [FP_STRUCT_WALLS] The Structure mode's wall types. The large plan
# (apps/floorplanner/test/large_plan.fpplan, saved before them) imported:
# no wall has a structure, every one drawn its own thickness. A local plan
# st: a 4 x 3 m room of 120 mm walls, a door in the south one (event
# fp_struct fixture). In
# Structure (the mode dropdown) its palette's New wall type makes one (a
# 148 mm timber frame, PE sheet and plasterboard inside, wind paper and
# paneling outside), and the south wall's Structure dropdown sets it: the
# wall drawn 175.7 mm, its own 120 kept, the label single framing with an
# 8 % timber fraction, a vapour barrier and wind paper; its inner side on
# the room's face (left). Its outside face, white drywall, on paneling:
# one warning; painted Oak paneling none; its room face painted Oak
# paneling, the warning of that face (shot in Structure, struct.png, and
# in Floor's wall panel, floor.png). Studs 98 deep: double framing; the
# core 248: 275.7 mm, a 52 mm gap (the plan view at the door, plan.png;
# 3D from inside at it, door.png). An
# instance of the type refused. The dropdown's Undefined: 120 again.
#   apps/floorplanner/structure_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
plan=large_plan.fpplan
check_tmp fp_struct; t=$CHECK_TMP
trap check_cleanup EXIT
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/$plan" "$t/u/exports/"
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
dump() { printf 'sync 5000\nframes 3\nevent fp_struct dump %s\n' "${1:-}"; }
{
	cat <<C
wait_log 60000 Plans:
delay 1000
click Button "Import a plan..."
delay 500
click Button "Choose a file..."
wait_log 5000 The file picker at
delay 500
click Button "$plan"
delay 1000
click Button "Import"
wait_log 60000 Entered the plan
frames 10
C
	dump short
	cat <<C
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
text st
keypress return
wait_log 20000 Entered the plan st
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_struct fixture
wait_log 5000 fp_struct: fixture
sync 5000
frames 5
C
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	printf 'click Button "New wall type"\nwait_log 5000 fp structure: new type\nsync 5000\nframes 3\n'
	printf 'event fp_struct select WALL1\nframes 3\n'
	pick fp_structure "Wall type 1"
	printf 'wait_log 5000 fp structure: 1 walls to\n'
	dump
	echo "event fp_struct paint WALL1 right Oak_paneling"
	dump
	echo "event fp_struct paint WALL1 left Oak_paneling"
	dump
	printf 'event fp_struct select WALL1\nframes 5\nscreenshot %s\n' "$t/struct.png"
	pick fp_design_mode "Floor (J)"
	printf 'wait_log 5000 fp design mode: floor\nframes 3\nevent fp_struct select WALL1\nframes 5\nscreenshot %s\n' "$t/floor.png"
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	echo "event fp_struct set stud_w 98"
	dump
	echo "event fp_struct set core_w 248"
	dump
	printf 'event fp_struct view 2d 1800 0 2500\nframes 10\nscreenshot %s\n' "$t/plan.png"
	printf 'event fp_image unlit\nevent fp_elec cam3d 1500 1500 1800 160 -10\nframes 10\nscreenshot %s\n' "$t/door.png"
	echo "event fp_struct place"
	echo "wait_log 5000 fp_struct: place:"
	printf 'event fp_struct view 2d\nframes 3\nevent fp_struct select WALL1\nframes 5\n'
	pick fp_structure Undefined
	printf 'wait_log 5000 fp structure: 1 walls to 0\n'
	dump
	echo quit
} > "$t/cmds.in"
# The walls' ids are the fixture's: the drive is fed as the log names them
mkfifo "$t/cmds"
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1400x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - < "$t/cmds" > "$t/f.log" 2>&1 &
pid=$!
CHECK_PIDS+=($pid)
python3 -I - "$t" <<'PY' > "$t/cmds" || fail "feeding the drive ($t/f.log)"
import re, sys, time
t = sys.argv[1]
def until(regex):
    for i in range(600):
        m = re.search(regex, open(t + "/f.log", errors="replace").read())
        if m:
            return m
        time.sleep(0.1)
    sys.exit("no " + regex)
for line in open(t + "/cmds.in"):
    if "WALL" in line:
        m = until(r"fp_struct: fixture  walls (\d+) (\d+) (\d+) (\d+)")
        line = re.sub(r"WALL(\d)", lambda w: m.group(int(w.group(1))), line)
    sys.stdout.write(line)
    sys.stdout.flush()
PY
wait $pid || fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the structure ($t/f.log)"
import re, sys
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
walls = re.search(r"fp_struct: fixture  walls (\d+) (\d+) (\d+) (\d+)", log).groups()
dumps = [d.split("fp_struct: end")[0] for d in log.split("command: event fp_struct dump")[1:]]
assert len(dumps) == 7, len(dumps)
def parse(d):
    w = {}
    for r in re.findall(r"fp_struct: wall (\d+) structure (\d+) flip (\d) thickness (\S+) floor (\d+)", d):
        w[r[0]] = (int(r[1]), int(r[2]), r[3], int(r[4]))
    return (w, re.findall(r"fp_struct: label ([^\n]*)", d),
            re.findall(r"fp_struct: warn ([^\n]*)", d),
            int(re.search(r"fp_struct: count (\d+)", d).group(1)))
m = re.search(r"fp_struct: walls (\d+) typed (\d+) differ (\d+)", dumps[0])
assert int(m.group(1)) > 10 and m.group(2) == "0" and m.group(3) == "0", ("old plan", m.groups())
print("ok: the old plan's %s walls undefined, drawn their own thickness" % m.group(1))
w1 = walls[0]
(w, label, warn, n) = parse(dumps[1])
st, flip, thick, own = w[w1]
assert st > 0 and flip == 0 and thick == "175.7" and own == 120, ("assigned", w[w1])
for k in walls[1:]:
    assert w[k][0] == 0 and w[k][2] == "120", ("others", w[k])
want = ["Single framing: 148 x 48 timber studs at c/c 600",
        "Timber fraction 8 %, mineral wool 92 %", "PE sheet inside: a vapour barrier",
        "Wood fibre board 0.5 mm: cardboard (wind paper)"]
assert label == want, ("label", label)
assert len(warn) == 1 and "right face: white drywall (drywall)" in warn[0] and \
        warn[0].endswith("wood paneling") and n == 1, ("drywall outside", warn, n)
print("ok: the type set: 175.7 mm drawn, 120 kept, inner side on the room's face; "
      "the label; drywall on its paneling side warned")
(w, label, warn, n) = parse(dumps[2])
assert warn == [] and n == 0, ("paneling outside", warn, n)
(w, label, warn, n) = parse(dumps[3])
assert len(warn) == 1 and "left face: Oak paneling (paneling)" in warn[0] and \
        warn[0].endswith("plasterboard") and n == 1, ("paneling inside", warn, n)
print("ok: paneling outside no warning; paneling on its plasterboard side warned")
(w, label, warn, n) = parse(dumps[4])
assert label[0].startswith("Double framing: two staggered rows of 98 x 48 timber studs"
        " at c/c 600, overlapping 48 mm"), label
(w, label, warn, n) = parse(dumps[5])
assert w[w1][2] == "275.7" and "a 52 mm gap between them" in label[0], (w[w1], label)
print("ok: studs under the core double framing; the core 248: 275.7 mm, a 52 mm gap")
assert re.search(r"fp_struct: place: A wall type is not placed", log), "placed"
print("ok: an instance of a wall type refused")
(w, label, warn, n) = parse(dumps[6])
assert w[w1][0] == 0 and w[w1][2] == "120" and warn == [] and n == 0, ("undefined", w[w1])
print("ok: undefined again: 120 mm, no warnings")
PY
echo "PASS: wall types, derived thickness and label, surface warnings, old plans unchanged"
