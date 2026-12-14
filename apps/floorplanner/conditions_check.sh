#!/bin/bash
# tier: full
# cost: ~30 s (2026-12-14)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/conditions.lua apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/test/walltypes_0837.fpplan
# [FP_HVAC_ENVELOPE] Structure's Conditions. A plan saved by 0.8.37
# (test/walltypes_0837.fpplan) imported: the defaults (Finland zone I,
# 21 °C, 4 people 375 g/h, 0.5 1/h, q50 4, b 0.9 and 1). A local plan cd
# with three rooms of no walls (event fp_struct rooms: 12, 9 and 6 m2,
# the plan's 2.6 m ceiling): the Conditions tab (cond.png), 375 g/h and
# 9.75 l/s shared by area and by volume. Its presets picked: Riga, 2
# people, the decree's least air exchange, 75 % recovery, q50 0.6; the
# design temperature typed. The third room's moisture and air flow by its
# presets, its panel's Conditions unfolded (room.png): the rest of the
# house's shared over the other two, its vapour excess. The first's 300 g/h: over the house's 255, the
# second's 0 and the amber label. The second at 5 °C with RH kept under
# 70 %, that field reached by scrolling the panel (scrolled.png): the
# guard's temperature (guard.png); the third unheated, the
# outside's. Each room's leakage (q50 by its envelope, [FP_ENERGY]) in its
# excess. Every figure recomputed here from the formulas.
#   apps/floorplanner/conditions_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_cond; t=$CHECK_TMP
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/walltypes_0837.fpplan" "$t/u/exports/"
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
dump() { printf 'sync 5000\nframes 3\nevent fp_cond dump\nframes 2\n'; }
{
	cat <<C
wait_log 60000 Plans:
delay 1000
click Button "Import a plan..."
delay 500
click Button "Choose a file..."
wait_log 5000 The file picker at
delay 500
click Button "walltypes_0837.fpplan"
delay 1000
click Button "Import"
wait_log 60000 Entered the plan walltypes_0837
frames 5
C
	dump
	cat <<C
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
text cd
keypress return
wait_log 20000 Entered the plan cd
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_struct rooms
wait_log 5000 fp_struct: rooms
sync 5000
frames 3
C
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	printf 'click Button "Conditions"\nwait_log 5000 fp structure: tab conditions\nframes 5\n'
	printf 'screenshot %s\n' "$t/cond.png"
	dump
	pl(){ pick "$1" "$2"; printf 'wait_log 5000 fp cond: plan %s\nsync 5000\nframes 3\n' "$3"; }
	pl fp_cond_climate "Riga (design approximate)" "hv_climate 4 hv_design_t -200"
	dump
	pl fp_cond_moisture "2 people: 255 g/h" "hv_moisture 255 hv_people 2"
	pl fp_cond_air "The decree's least*" "hv_air"
	# (the palette scrolled a little: [FP_ENERGY]'s second tab row put q50
	# at the screen's foot)
	printf 'mouse_pos 150 400\nframes 2\n'
	for i in 1 2 3; do printf 'mouse_wheel -1\nframes 2\n'; done
	pl fp_cond_recovery "Modern unit: 75 %" "hv_recovery 75"
	pl fp_cond_q50 "Passive: 0.6" "hv_q50 6"
	printf 'click LineEdit "-20"\nframes 3\nkeypress End\nkeydown shift\nkeypress Home\nkeyup shift\ntext -22.5\nkeypress return\nwait_log 5000 fp cond: plan hv_design_t -225\n'
	dump
	rp(){ pick "$1" "$2"; printf 'wait_log 5000 fp cond: room\nsync 5000\nframes 3\n'; }
	printf 'event fp_cond selroom 3\nframes 5\nclick Button "Conditions:*"\nframes 5\n'
	rp fp_room_moist "Bathroom, 4 showers: 100"
	rp fp_room_flow "Bathroom: 10"
	printf 'frames 5\nscreenshot %s\n' "$t/room.png"
	dump
	printf 'event fp_cond set 1 hv_moist 300\nwait_log 5000 fp_cond: set\n'
	dump
	printf 'event fp_cond set 1 hv_moist -1\nwait_log 5000 fp_cond: set\nsync 5000\n'
	printf 'event fp_cond selroom 2\nframes 5\n'
	rp fp_room_temp "Garage, frost guard: 5"
	# (its guard below the screen's foot: the panel scrolled by the wheel
	# over its labels, [FP_PROPS_SCROLL])
	# (a notch a tenth of what it scrolls: ten)
	printf 'mouse_pos 740 560\nframes 2\n'
	for i in 1 2 3 4 5 6 7 8 9 10; do printf 'mouse_wheel -1\nframes 2\n'; done
	printf 'frames 3\nscreenshot %s\n' "$t/scrolled.png"
	rp fp_room_guard "70 %"
	printf 'frames 5\nscreenshot %s\n' "$t/guard.png"
	printf 'event fp_cond selroom 3\nframes 5\n'
	rp fp_room_temp "Unheated"
	dump
	printf 'event fp_cond set 3 hv_flow -1\nwait_log 5000 fp_cond: set\n'
	dump
	echo quit
} > "$t/cmds"
BUILDAT_FP_NAME=owner timeout 180 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1280x720 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the conditions ($t/f.log)"
import math, re, sys
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
dumps = [d.split("fp_cond: end")[0] for d in log.split("command: event fp_cond dump")[1:]]
assert len(dumps) == 8, len(dumps)
def kv(s):
    a = s.split()
    out = {}
    for k, v in zip(a[0::2], a[1::2]):
        try:
            out[k] = float(v)
        except ValueError:
            out[k] = v
    return out
def parse(d):
    rooms = [kv(r) for r in re.findall(r"fp_cond: room \d+ \d+ ([^\n]*)", d)]
    return (kv(re.search(r"fp_cond: plan ([^\n]*)", d).group(1)),
            kv(re.search(r"fp_cond: house ([^\n]*)", d).group(1)), rooms,
            re.search(r"fp_cond: label moisture ([^\n]*)", d).group(1),
            re.search(r"fp_cond: label flow ([^\n]*)", d).group(1))
def near(a, b, what, tol=0.002):
    assert abs(a - b) <= tol * max(1, abs(b)), (what, a, b)
# ISO 13788's saturation pressure and its inverse
def psat(x):
    return 610.5 * math.exp(17.269 * x / (237.3 + x) if x >= 0 else 21.875 * x / (265.5 + x))
def tsat(p):
    x = math.log(p / 610.5)
    return 237.3 * x / (17.269 - x) if x >= 0 else 265.5 * x / (21.875 - x)
AREA, VOL = [12, 9, 6], [31.2, 23.4, 15.6]
# (an unheated room, in: False, gets no share)
def spread(total, own, w, inn=(True,) * 3):
    rest = max(0, total - sum(o for o in own if o is not None))
    ws = sum(x for o, x, i in zip(own, w, inn) if o is None and i)
    return [o if o is not None else rest * x / ws if i else 0 for o, x, i in zip(own, w, inn)]
# heated: the rooms in the house's area and volume (not unheated)
def expect(d, moisture, air, own_m, own_f, temps, tout, rhout, guards, heated=(True,) * 3):
    p, h, rooms, lm, lf = parse(d)
    flow = air * sum(v for v, i in zip(VOL, heated) if i) / 3.6
    near(h["flow_ls"], flow, "house flow")
    near(h["decree_flow_ls"], max(18, 0.35 * sum(a for a, i in zip(AREA, heated) if i),
            6 * p["hv_people"]), "decree's least")
    m = spread(moisture, own_m, AREA)
    f = spread(flow, own_f, VOL, heated)
    pout = rhout / 100 * psat(tout)
    for k, r in enumerate(rooms):
        near(r["area_m2"], AREA[k], "area")
        near(r["moisture_gh"], m[k], ("moisture", k))
        near(r["flow_ls"], f[k], ("flow", k))
        # ([FP_ENERGY] E6: the leakage too, q50 / (3600 x) per m2 of the
        # envelope: no walls, the floor and ceiling (no types), one storey:
        # x 35)
        leak = p["hv_q50"] / 10 * 2 * AREA[k] / (3.6 * 35)
        near(r["leak_ls"], leak, ("leak", k))
        ex = m[k] / ((f[k] + leak) * 3.6)
        near(r["excess_gm3"], ex, ("excess", k))
        near(r["temp_t"], temps[k], ("temp", k))
        pin = pout + ex / 1000 * 461.5 * (temps[k] + 273.15)
        eff = max(temps[k], tsat(pin * 100 / guards[k])) if guards[k] else temps[k]
        near(r["effective_t"], eff, ("effective", k))
        near(r["rh"], min(100, pin / psat(eff) * 100), ("rh", k))
    return p, h, rooms, lm, lf
# The 0.8.37 plan: the defaults
p, h, rooms, lm, lf = parse(dumps[0])
assert p == {"hv_climate": 0, "hv_design_t": -260, "hv_indoor": 210, "hv_people": 4,
        "hv_moisture": 375, "hv_air": 50, "hv_recovery": 0, "hv_q50": 40, "hv_b_crawl": 90,
        "hv_b_attic": 100}, p
assert h["climate"] == "Finland_zone_I,_south_coast" and h["coldest_month"] == 2 and h["coldest_t"] == -4.5 \
        and h["coldest_rh"] == 83, h
print("ok: a 0.8.37 plan: Finland zone I, -26 °C, 21 °C, 4 people 375 g/h, 0.5 1/h, "
      "q50 4, b 0.9 and 1; the coldest month February -4.5 °C RH 83 %")
# cd's defaults
p, h, rooms, lm, lf = expect(dumps[1], 375, 0.5, [None] * 3, [None] * 3, [21] * 3, -4.5,
        83, [0] * 3)
assert lm == "375 g/h for the whole plan, shared by area over 3 rooms", lm
assert re.fullmatch(r"9\.[78] l/s for the whole plan, shared by volume over 3 rooms", lf), lf
print("ok: three rooms: 375 g/h by area, 9.75 l/s by volume, q50 4's leakage; vapour excess "
      "and RH")
# Riga picked: its design temperature, approximate
p, h, rooms, lm, lf = parse(dumps[2])
assert p["hv_climate"] == 4 and p["hv_design_t"] == -200 and h["design_approx"] == "true", \
        (p, h)
print("ok: Riga picked: -20 °C, approximate")
dumps = dumps[:2] + dumps[3:]
# The presets: Riga, 2 people, the decree's least (18 l/s here), 75 %, q50 0.6
p, h, rooms, lm, lf = parse(dumps[2])
air = math.ceil(18 * 3.6 / sum(VOL) * 100) / 100
assert p["hv_climate"] == 4 and p["hv_design_t"] == -225 and p["hv_people"] == 2 and \
        p["hv_moisture"] == 255 and p["hv_air"] == round(air * 100) and \
        p["hv_recovery"] == 75 and p["hv_q50"] == 6, p
assert h["coldest_month"] == 1 and h["coldest_t"] == -3.4 and h["coldest_rh"] == 86 and \
        h["design_approx"] == "false" and h["flow_ls"] >= 18 and h["decree_flow_ls"] == 18, h
expect(dumps[2], 255, air, [None] * 3, [None] * 3, [21] * 3, -3.4, 86, [0] * 3)
print("ok: presets: Riga (January -3.4 °C RH 86 %%), 2 people 255 g/h, the decree's "
      "least %.2f 1/h (18 l/s), 75 %%, q50 0.6; the design temperature typed -22.5" % air)
# The third room's own
p, h, rooms, lm, lf = expect(dumps[3], 255, air, [None, None, 100], [None, None, 10],
        [21] * 3, -3.4, 86, [0] * 3)
assert lm == "255 g/h for the whole plan: 1 room sets its own (100), 155 shared by " \
        "area over 2 rooms", lm
assert re.fullmatch(r"18\.\d+ l/s for the whole plan: 1 room sets its own \(10\), "
        r"8\.\d+ shared by volume over 2 rooms", lf), lf
print("ok: a bathroom's 100 g/h and 10 l/s: the rest shared over the others; %s; %s" % (lm, lf))
# Over the house's
p, h, rooms, lm, lf = expect(dumps[4], 255, air, [300, None, 100], [None, None, 10],
        [21] * 3, -3.4, 86, [0] * 3)
assert rooms[1]["moisture_gh"] == 0 and lm == "The rooms set use 400 of 255: the rest get 0", lm
assert "fp cond: room" in log
print("ok: the rooms set over the house's: the rest 0, %s" % lm)
# The guard, unheated
p, h, rooms, lm, lf = expect(dumps[5], 255, air, [None, None, 100], [None, None, 10],
        [21, 5, -3.4], -3.4, 86, [0, 70, 0], (True, True, False))
assert rooms[1]["effective_t"] > 5 and rooms[1]["guard_rh"] == 70 and \
        rooms[2]["unheated"] == "true", rooms
print("ok: 5 °C with RH under 70 %%: kept at %.1f °C; unheated: the outside's -3.4 °C"
      % rooms[1]["effective_t"])
# Unheated with no flow of its own: outside the house's air
p, h, rooms, lm, lf = expect(dumps[6], 255, air, [None, None, 100], [None, None, None],
        [21, 5, -3.4], -3.4, 86, [0, 70, 0], (True, True, False))
assert rooms[2]["flow_ls"] == 0 and h["volume_m3"] == 54.6, (rooms[2], h)
print("ok: an unheated room: out of the house's volume and the decree's area, no share of "
      "its air")
PY
echo "PASS: the plan's conditions, presets, the rooms' own, the subtraction rule, the moisture guard, old plans' defaults"
