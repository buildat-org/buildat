#!/bin/bash
# tier: full
# cost: ~40 s (2026-12-14)
# covers: apps/floorplanner/main/client_lua/condense.lua apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/main/client_lua/conditions.lua
# [FP_STRUCT_CONDENSE] Condensation. condense.lua's self-check (the Glaser
# profile, a year's accumulation and drying, the mould model against
# hand-computed cases) passes as it loads. A local plan cn: the 4 x 3 m
# room of event fp_struct fixture (Built, exterior walls) and three rooms
# of no walls (Main, Extension, Bathroom), each with its own 100 g/h and
# 8 l/s (3.5 g/m3). In Structure a new wall type (PE and plasterboard
# inside, 148 mm mineral wool, wind paper and paneling outside) on the
# four walls: no condensation, no mould, inner:outer over 5:1. Its copy
# without the PE and with plasterboard outside: each wall warned, the
# condensate between the mineral wool and the outer plasterboard, the
# palette's list (type.png), the diagram scrolled to (diagram.png) and a
# month on (month.png). Slab types: a ceiling to the cold attic of
# paneling, cellulose between framing and boards on top warns (Main),
# the same with a PE sheet passes (Extension); the user's main floor over
# the crawl space checked (Built); a floor on ground not checked
# (Bathroom). Main's warning clicked selects the room, its panel says it
# (room.png).
#   apps/floorplanner/condense_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_condense; t=$CHECK_TMP
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
dump() { printf 'sync 5000\nframes 3\nevent fp_condense dump\nframes 2\n'; }
ev() { printf 'event fp_condense %s\nwait_log 5000 fp_condense: %s\nsync 5000\nframes 3\n' "$1" "${1%% *}"; }
new() { printf 'click Button "%s"\nwait_log 5000 fp structure: %s\nsync 5000\nframes 3\n' "$1" "$2"; }
{
	cat <<C
wait_log 60000 Entered the plan cn
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_struct fixture
wait_log 5000 fp_struct: fixture
sync 5000
event fp_struct rooms
wait_log 5000 fp_struct: rooms
sync 5000
frames 3
C
	for n in 1 2 3 4; do
		printf 'event fp_cond set %s hv_moist 100\nwait_log 5000 fp_cond: set\n' $n
		printf 'event fp_cond set %s hv_flow 8\nwait_log 5000 fp_cond: set\nsync 5000\n' $n
	done
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	new "New wall type" "new type"
	ev walls
	dump
	new Duplicate duplicated
	ev "layers 0:3:13000:0:0:0 1:3:13000:0:0:0"
	ev walls
	dump
	printf 'event fp_struct view 2d\nframes 5\nscreenshot %s\n' "$t/type.png"
	# (the palette scrolled to the diagram: a notch a tenth of it)
	printf 'mouse_pos 150 400\nframes 2\n'
	for i in $(seq 30); do printf 'mouse_wheel -1\nframes 1\n'; done
	# (the pointer over the diagram: its values in the line under it)
	printf 'frames 3\nmouse_pos 200 470\nframes 3\nscreenshot %s\n' "$t/diagram.png"
	printf 'click Button "Month ▶"\nwait_log 5000 fp condense: month\nframes 5\nscreenshot %s\n' "$t/month.png"
	printf 'mouse_pos 150 300\nframes 2\n'
	for i in $(seq 30); do printf 'mouse_wheel 1\nframes 1\n'; done
	printf 'click Button "Slab types"\nwait_log 5000 fp structure: tab slabs\nframes 3\n'
	new "New ceiling type" "new type"
	ev "layers 0:4:14000:0:0:0 0:0:200000:2:900:48 0:6:25000:0:0:0"
	ev "room 2 ceiling"
	new "New ceiling type" "new type"
	ev "layers 0:4:14000:0:0:0 0:2:200:0:0:0 0:0:200000:2:900:48 0:6:25000:0:0:0"
	ev "room 3 ceiling"
	new "New floor type" "new type"
	ev "layers 0:5:200000:0:800:150 0:6:25000:0:0:0 0:7:300:0:0:0 0:0:150000:7:1200:50 0:0:100000:1:600:50 0:8:4000:0:0:0 0:6:32000:0:0:0"
	ev "room 1 floor"
	new "New floor type" "new type"
	pick fp_struct_beyond ground
	printf 'sync 5000\nframes 3\n'
	ev "layers 0:12:100000:0:0:0 0:13:80000:0:0:0"
	ev "room 4 floor"
	dump
	# Main's warning clicked in the palette's list
	printf 'mouse_pos 150 300\nframes 2\n'
	for i in $(seq 30); do printf 'mouse_wheel 1\nframes 1\n'; done
	printf 'frames 3\nclick Button "Main'"'"'s ceiling*"\nframes 5\nevent fp_struct dump short\nframes 2\n'
	printf 'frames 5\nscreenshot %s\n' "$t/room.png"
	echo quit
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=cn timeout 180 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1280x720 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the condensation ($t/f.log)"
import os, re, sys
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
assert "fp condense: self-check ok" in log, "the self-check"
print("ok: the self-check (Glaser, a year's accumulation and drying, the mould model)")
dumps = [d.split("fp_condense: end")[0] for d in log.split("command: event fp_condense dump")[1:]]
assert len(dumps) == 3, len(dumps)
def parse(d):
    rows = [dict(zip(["kind", "id"] + r[2::2], r[:2] + r[3::2])) for r in
            (l.split() for l in re.findall(r"fp_condense: ((?:wall|floor|ceiling) \d+ type [^\n]*)", d))]
    return (rows, re.findall(r"fp_condense: warn ([^\n]*)", d),
            re.findall(r"fp_condense: skip ([^\n]*)", d),
            int(re.search(r"fp_condense: count (\d+)", d).group(1)))
rooms = re.search(r"fp_struct: rooms  (\d+) (\d+) (\d+)", log).groups()
rows, warn, skip, n = parse(dumps[0])
walls = [r for r in rows if r["kind"] == "wall"]
assert len(walls) == 4 and n == 0 and not warn, ("PE inside", rows, warn)
for r in walls:
    assert r["verdict"] == "none" and float(r["mould"]) < 1 and float(r["ratio"]) > 5, r
print("ok: PE inside: four walls, no condensation, mould under 1, inner:outer %s:1" % walls[0]["ratio"])
rows, warn, skip, n = parse(dumps[1])
copy = [r for r in rows if r["kind"] == "wall"]
assert len(copy) == 4 and n == 4 and len(warn) == 4, ("no PE", rows, warn)
for r in copy:
    assert r["verdict"] in ("dries", "accumulates") and float(r["max"]) > 0 and \
            r["at"] == "between_Core_(mineral_wool)_and_Plasterboard", r
for w in warn:
    assert re.match(r"Wall \d+, Built: (may condense|accumulates), mould index \d", w), w
print("ok: no PE, plasterboard outside: each wall %s, %s g/m2 at most at the mineral wool's outer "
      "face, mould %s; warned: %s" % (copy[0]["verdict"], copy[0]["max"], copy[0]["mould"], warn[0]))
rows, warn, skip, n = parse(dumps[2])
ceil = dict((r["room"], r) for r in rows if r["kind"] == "ceiling")
main, ext = ceil[rooms[0]], ceil[rooms[1]]
assert (main["verdict"] != "none" or float(main["mould"]) >= 1) and \
        "cellulose" in main["at"] + main["mould_at"], ("open ceiling", main)
assert ext["verdict"] == "none" and float(ext["mould"]) < 1, ("PE ceiling", ext)
assert any(w.startswith("Main's ceiling: ") for w in warn) and \
        not any(w.startswith("Extension's") for w in warn), warn
print("ok: a ceiling to the cold attic without PE: %s, %s g/m2, mould %s; with PE none" %
      (main["verdict"], main["max"], main["mould"]))
floors = [r for r in rows if r["kind"] == "floor"]
assert len(floors) == 1 and floors[0]["id"] not in rooms, floors
assert any(re.match(r"floor %s On ground: not checked" % rooms[2], s) for s in skip), skip
print("ok: the main floor over the crawl space checked (%s, mould %s); a floor on ground not "
      "checked" % (floors[0]["verdict"], floors[0]["mould"]))
m = re.findall(r"fp condense: diagram (\S+) month (\d+) (\d+)x(\d+)", log)
assert m and re.search(r"fp condense: month \d+", log), "the diagram"
months = [int(x[1]) for x in m]
assert len(set(months)) >= 2, months
print("ok: the diagram drawn (%s), the month stepped: %s" % (m[0][0], months))
sel = re.findall(r"fp_struct: selected ([^\n]*)", log)
assert sel and sel[-1].strip() == rooms[0], ("the warning's room", sel)
print("ok: Main's warning clicked: the room selected")
for p in ("type", "diagram", "month", "room"):
    assert os.path.getsize("%s/%s.png" % (t, p)) > 1000, p
PY
echo "PASS: condensation (ISO 13788 monthly), mould, warnings, the diagram"
