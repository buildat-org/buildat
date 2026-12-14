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
# the crawl space (Built) and main ceiling (Bathroom) checked, mould at
# their outer faces too; a floor on ground not checked (Bathroom). The
# diagram's room air and outside under the pointer: their figures. A floor
# above (Up): the same checks and house figures whichever floor is shown.
# Built unheated with nothing of its own: checked against the outside. Main's warning clicked selects the room, its panel says it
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
	# (the palette scrolled until the diagram is on the screen, the pointer
	# on its room air and its outside: their values in the lines under it;
	# the feeder below)
	echo DIAG_SCROLL
	echo "HOVER out"
	echo "HOVER air"
	printf 'frames 3\nscreenshot %s\n' "$t/diagram.png"
	printf 'click Button "Month ▶"\nwait_log 5000 fp condense: month\nframes 5\nscreenshot %s\n' "$t/month.png"
	printf 'mouse_pos 150 300\nframes 2\n'
	for i in $(seq 80); do printf 'mouse_wheel 1\nframes 1\n'; done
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
	# (the user's main ceiling, [FP_STRUCTURE_Q] S1, on Bathroom)
	new "New ceiling type" "new type"
	ev "layers 0:4:14000:0:0:0 0:5:200000:0:800:150 0:6:25000:0:0:0 0:7:300:0:2000:0 0:9:100000:0:0:0 0:10:200000:0:0:0"
	ev "room 4 ceiling"
	dump
	# Main's warning clicked in the palette's list
	printf 'mouse_pos 150 300\nframes 2\n'
	for i in $(seq 80); do printf 'mouse_wheel 1\nframes 1\n'; done
	printf 'frames 3\nclick Button "Main'"'"'s ceiling*"\nframes 5\nevent fp_struct dump short\nframes 2\n'
	printf 'frames 5\nscreenshot %s\n' "$t/room.png"
	# A floor above Built with a room of its own (Up): the same checks and
	# conditions whichever floor is shown
	printf 'event fp_condense upper\nwait_log 5000 fp_condense: upper\nsync 5000\nframes 5\n'
	dump
	printf 'event fp_condense switch up\nframes 5\nsync 5000\nframes 5\n'
	dump
	printf 'event fp_condense switch down\nframes 5\nsync 5000\nframes 5\n'
	# Built unheated, no moisture or air of its own: its walls and floor
	# against the outside as usual, its excess 0 (its leakage's air only)
	for f in "hv_heat 2" "hv_moist -1" "hv_flow -1"; do
		printf 'event fp_cond set 1 %s\nwait_log 5000 fp_cond: set\nsync 5000\n' "$f"
	done
	dump
	echo quit
} > "$t/cmds.in"
# (fed as the log says where the diagram is)
mkfifo "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=cn timeout 180 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1280x720 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - < "$t/cmds" > "$t/f.log" 2>&1 &
pid=$!
CHECK_PIDS+=($pid)
python3 -I - "$t" <<'PY' > "$t/cmds" || fail "feeding the drive ($t/f.log)"
import re, sys, time
t = sys.argv[1]
def send(s):
    sys.stdout.write(s + "\n")
    sys.stdout.flush()
def log():
    return open(t + "/f.log", errors="replace").read()
# The diagram's place and pointer lines, asked afresh
def diag():
    n = log().count("fp_condense: diag ")
    send("frames 3")
    send("event fp_condense diag")
    for i in range(600):
        found = re.findall(r"fp_condense: diag ([^\n]*)", log())
        if len(found) > n:
            return found[-1]
        time.sleep(0.1)
    sys.exit("no diag line")
at = None
for line in open(t + "/cmds.in"):
    line = line.rstrip("\n")
    if line == "DIAG_SCROLL":
        send("mouse_pos 150 400")
        for i in range(80):
            d = diag()
            assert d != "none", "no diagram"
            x, y, w, h = map(int, d.split()[:4])
            # (room under it for its pointer lines)
            if y >= 70 and y + h <= 540:
                at = (x, y, w, h)
                break
            send("mouse_wheel -1")
        else:
            sys.exit("the diagram never on the screen")
    elif line.startswith("HOVER "):
        x, y, w, h = at
        send("mouse_pos %d %d" % (x + w * 0.02 if line.endswith("air") else x + w * 0.98,
                y + h / 2))
        diag()
    else:
        send(line)
PY
wait $pid || fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the condensation ($t/f.log)"
import math, os, re, sys
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
assert "fp condense: self-check ok" in log, "the self-check"
print("ok: the self-check (Glaser, a year's accumulation and drying, the mould model)")
dumps = [d.split("fp_condense: end")[0] for d in log.split("command: event fp_condense dump")[1:]]
assert len(dumps) == 6, len(dumps)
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
mc = ceil[rooms[2]]
print("ok: the user's main floor over the crawl space: %s, mould %s %s; main ceiling to the "
      "cold attic: %s, %s g/m2, mould %s %s; a floor on ground not checked" % (floors[0]["verdict"],
      floors[0]["mould"], floors[0]["mould_at"], mc["verdict"], mc["max"], mc["mould"], mc["mould_at"]))
m = re.findall(r"fp condense: diagram (\S+) month (\d+) (\d+)x(\d+)", log)
assert m and re.search(r"fp condense: month \d+", log), "the diagram"
months = [int(x[1]) for x in m]
assert len(set(months)) >= 2, months
print("ok: the diagram drawn (%s), the month stepped: %s" % (m[0][0], months))
sel = re.findall(r"fp_struct: selected ([^\n]*)", log)
assert sel and sel[-1].strip() == rooms[0], ("the warning's room", sel)
print("ok: Main's warning clicked: the room selected")
# The pointer's lines: the room air's and the outside's at the diagram's
# month (the worst wall's), Finland zone I (Helsinki's TRY2012, TRY2020 RH)
T = [-3.97, -4.50, -2.58, 4.50, 10.76, 14.23, 17.30, 16.05, 10.53, 6.20, 0.50, -2.19]
RH = [87, 83, 86, 73, 63, 72, 69, 76, 78, 89, 93, 87]
def psat(x):
    return 610.5 * math.exp(17.269 * x / (237.3 + x) if x >= 0 else 21.875 * x / (265.5 + x))
mo = int(copy[0]["month"]) - 1
pe = RH[mo] / 100 * psat(T[mo])
# (Built's air: its 8 l/s and its leakage, [FP_ENERGY] E6: q50 4 / (3600 x
# 35) per m2 of its envelope, the four walls' room-side faces 2.6 high and
# its floor and ceiling; its net area from the house's, the other three's
# 27 m2 out, the walls' thickness from it)
area = float(re.search(r"fp_condense: house area (\S+)", dumps[1]).group(1)) - 27
tw = (7 - math.sqrt(49 - 4 * (12 - area))) / 2
lx, lz = 4 - tw, 3 - tw
leak = 4 * (2 * (lx + lz) * 2.6 + 2 * lx * lz) / (3.6 * 35)
pi = pe + 100 / ((8 + leak) * 3.6) / 1000 * 461.5 * (21 + 273.15)
hv = re.findall(r"fp_condense: diag \d+ \d+ \d+ \d+ ([^|\n]*) \| ([^\n]*)", log)
assert len(hv) >= 3, hv
for (name, vals), (want, tt, pp) in zip(hv[-2:], (("Outside", T[mo], pe), ("Room air", 21, pi))):
    m = re.match(r"\s*(-?[\d.]+) °C, p (\d+) Pa, psat (\d+) Pa, RH (\d+) %", vals)
    assert name == want and m, (name, vals)
    assert abs(float(m.group(1)) - tt) <= 0.06 and abs(int(m.group(2)) - pp) <= 1 and \
            abs(int(m.group(3)) - psat(tt)) <= 1, (name, vals, tt, pp, psat(tt))
print("ok: the pointer on the diagram's outside and room air: %s; %s" % (hv[-2][1], hv[-1][1]))
# Two floors: the same whichever is shown
def facts(d):
    return (sorted(re.findall(r"fp_condense: ((?:wall|floor|ceiling) \d+ [^\n]*)", d)),
            sorted(re.findall(r"fp_condense: (warn [^\n]*|skip [^\n]*|house [^\n]*|cond [^\n]*)", d)))
down, up = facts(dumps[3]), facts(dumps[4])
assert down == up, ("the floor shown changed them", set(down[0]) ^ set(up[0]),
        set(down[1]) ^ set(up[1]))
upw = [w for w in re.findall(r"fp_condense: warn ([^\n]*)", dumps[4]) if ", Up:" in w]
assert len(upw) == 4, ("the upper floor's walls", upw)
h0 = re.search(r"fp_condense: house ([^\n]*)", dumps[2]).group(1)
h1 = re.search(r"fp_condense: house ([^\n]*)", dumps[4]).group(1)
assert h0 != h1, ("Up not in the house", h0, h1)
print("ok: a floor above: its four walls warned, the house (%s) and every check the same "
      "whichever floor is shown" % h1)
# Built unheated with nothing of its own
rows, warn, skip, n = parse(dumps[5])
built = [r for r in rows if r["room"] == copy[0]["room"]]
assert len([r for r in built if r["kind"] == "wall"]) == 4 and \
        [r for r in built if r["kind"] == "floor"], ("unheated Built", built, skip)
assert not [s for s in skip if "No air flow" in s], skip
c = re.search(r"fp_condense: cond %s ([^\n]*)" % copy[0]["room"], dumps[5]).group(1)
m = re.match(r"moisture 0\.000 flow 0\.000 leak (\S+) excess 0\.0000$", c)
assert m and float(m.group(1)) > 0, c
print("ok: Built unheated, no moisture or air of its own: its walls and floor checked "
      "against the outside (%s), its excess 0" % ", ".join(sorted(set(r["verdict"] for r in built))))
for p in ("type", "diagram", "month", "room"):
    assert os.path.getsize("%s/%s.png" % (t, p)) > 1000, p
PY
echo "PASS: condensation (ISO 13788 monthly), mould, warnings, the diagram"
