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
# instance of the type refused, and the server's other refusals (a bad
# layer, 33 layers, over 2000 mm, studs deeper than the core, a brick
# cavity of the whole core, a door as a structure, the type made another
# kind under a wall). The north wall given it, split and copied: the
# halves and the copy keep it; Del in Structure deletes nothing. The
# dropdown's Undefined: 120 again. [FP_STRUCT_DUP] Duplicate: "Wall type 1
# copy", the same thickness and layers; a room clicked: its panel without
# skirting, moulding or palette entries, in Electrical too. Viewing: no editing controls
# (viewing.png). The wall picked for the first by a click in Structure.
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
	# (the south wall clicked, 3000 mm along: Select picks it in Structure)
	printf 'mouse_pos 850 675\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\n'
	dump short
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
	printf 'event fp_struct view 2d\nframes 3\n'
	echo "event fp_struct refuse WALL1"
	echo "wait_log 5000 fp_struct: refused kind"
	# The north wall given it, split, copied; Del in Structure deletes nothing
	printf 'event fp_struct select WALL3\nframes 5\n'
	pick fp_structure "Wall type 1"
	printf 'wait_log 5000 fp structure: 1 walls to\nsync 5000\nframes 3\n'
	echo "event fp_struct split WALL3"
	dump
	printf 'event fp_struct select WALL3\nframes 3\nevent fp_struct copy\n'
	dump
	printf 'event fp_struct select WALL3\nframes 3\nkeypress delete\nwait_log 3000 Structure mode deletes nothing\n'
	printf 'event fp_struct select WALL1\nframes 5\n'
	pick fp_structure Undefined
	printf 'wait_log 5000 fp structure: 1 walls to 0\n'
	dump
	# The type duplicated: a copy named so, the same thickness and layers
	printf 'click Button "Duplicate"\nwait_log 5000 fp structure: duplicated\nsync 5000\nframes 3\n'
	# The room selected by a click inside: none of the palette's entries
	printf 'mouse_pos 850 400\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\nevent fp_touch_targets room\n'
	# (and in Electrical, then back)
	pick fp_design_mode "Electrical (J)"
	printf 'wait_log 5000 fp design mode: electrical\nframes 3\n'
	printf 'mouse_pos 850 400\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\nevent fp_touch_targets elroom\n'
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	# Viewing: the palette and the panel show, change nothing (the props'
	# dropdowns, right of 930 px, there editing and not viewing)
	printf 'event fp_struct select WALL3\nframes 5\nevent fp_touch_targets edit\n'
	printf '%s\nwait_log 5000 Privileges:\nframes 5\nevent fp_struct select WALL3\nframes 5\nevent fp_touch_targets view\nscreenshot %s\n' \
		"$(fp_mode Viewing)" "$t/viewing.png"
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
assert len(dumps) == 10, len(dumps)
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
assert re.search(r"fp_struct: selected %s\n" % w1, dumps[1]), "the click selected no wall"
print("ok: a click on the wall in Structure selects it")
dumps = dumps[:1] + dumps[2:]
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
ref = dict(re.findall(r"fp_struct: refused (\w+): ([^\n]*)", log))
for k in ("layer", "framing", "many", "thick", "stud", "cavity", "nontype", "kind"):
    assert k in ref and ref[k] != "accepted", ("not refused", k, ref.get(k))
assert "32 at most" in ref["many"] and "2000 mm" in ref["thick"] and \
        "wall type" in ref["nontype"] and "stays a wall type" in ref["kind"], ref
print("ok: refused: a bad layer, an unset framing's studs, 33 layers, over 2000 mm, "
      "studs deeper than the core, a cavity of the whole core, a door as a structure, "
      "the type made another kind under a wall")
(w, label, warn, n) = parse(dumps[6])
st = w[w1][0]
typed = sorted(k for k, v in w.items() if v[0] == st)
assert len(w) == 5 and len(typed) == 3 and walls[2] in typed, ("split", w)
(w, label, warn, n) = parse(dumps[7])
assert len(w) == 6 and len([v for v in w.values() if v[0] == st]) == 4, ("paste", w)
print("ok: split and pasted walls keep their structure")
(w, label, warn, n) = parse(dumps[8])
assert w[w1][0] == 0 and w[w1][2] == "120" and len(w) == 6, ("undefined", w[w1])
print("ok: Del in Structure deleted nothing; undefined again: 120 mm")
def props_dd(tag):
    tg = re.search(r"fp shell: touch targets \(%s\): ([^\n]*)" % tag, log).group(1)
    return tg, [d for d in re.findall(r'DropDownList "([^"]*)" (-?\d+)', tg) if int(d[1]) > 930]
tg, dd = props_dd("edit")
assert dd, ("no Structure dropdown when editing", tg)
tg, dd = props_dd("view")
assert "New wall type" not in tg and "Duplicate" not in tg and not dd and \
        "Flip sides" not in tg, (dd, tg)
print("ok: viewing: no New wall type or Duplicate, no Structure dropdown, no Flip sides")
m = re.search(r"fp structure: duplicated (\d+) as (\d+) \(([^,]*), (\S+) mm, (\d+) of (\d+) layer ints\)", log)
assert m and m.group(1) != m.group(2) and m.group(3) == "Wall type 1 copy" and \
        m.group(4) == "275.7" and m.group(5) == m.group(6) != "0", m and m.groups()
print("ok: Duplicate: Wall type 1 copy, 275.7 mm, its layers")
for tag in ("room", "elroom"):
    tg = re.search(r"fp shell: touch targets \(%s\): ([^\n]*)" % tag, log).group(1)
    assert 'LineEdit "Built"' in tg, ("no room selected", tag, tg)
    # (skirting's D 15, moulding's 30)
    assert "palette entry" not in tg and 'LineEdit "15"' not in tg and \
            'LineEdit "30"' not in tg, ("materials or skirting", tag, tg)
print("ok: a room in Structure and Electrical: no skirting, moulding or palette entries")
PY
echo "PASS: wall types, derived thickness and label, surface warnings, old plans unchanged"
