#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-14)
# covers: apps/floorplanner/main/client_lua/energy.lua apps/floorplanner/main/client_lua/conditions.lua apps/floorplanner/main/client_lua/condense.lua apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/main/main.cpp
# [FP_ENERGY] U-values, heat loss, energy. energy.lua's self-check (ISO
# 6946's combined method on a framed wall, ISO 13370 on a slab on ground,
# a month's balance, all hand-computed) passes as it loads. A local plan
# en: the 4 x 3 m room of event fp_struct fixture (Built, a 900 x 2100
# door south, its U set 2.0), a window south (1000 x 1200, U 1.0, g 0.5)
# and east (1200 x 1400, U 1.4, g 0.7); the walls a 148 mm timber frame
# (PE and plasterboard inside, wind paper and paneling outside) but the
# east one a 248 mm double framing with a wood fibre board, battens and
# paneling outside (cut at the battens); the user's main floor over the
# crawl space and main ceiling to the cold attic ([FP_STRUCTURE_Q] S1),
# Finland zone I. Everything recomputed here independently: each type's
# U (ISO 6946 combined), the inner areas, the thermal bridges, the
# ventilation and leakage, the room's W/K and design power, the house's
# parts, each month's loss, gains, utilisation and need, the annual kWh.
# Screenshots: the Energy tab (energy.png), the wall type's U against the
# reference (type.png), the room's panel (room.png), the plan coloured by
# U (colour.png). The west wall undefined: incomplete, counted at the
# mean U of the other three (the estimate); the colours (grey for it).
# The floor on ground with floor heating (the user's extension floor):
# ISO 13370 by B' of the room, the annual loss from the heating layer.
# Colour by mould risk (mould.png). Heat recovery 50 %: the annual less, the
# design power the same. The floors' design power by D5 10.2.4-10.2.5 (over
# the crawl space its own U against the year's mean less 2 °C, on ground
# the year's mean plus 2). A room Cool at 10 °C north of Built: the wall
# between them one area for both (the mean of the faces), Cool's west
# wall split by a node (no corner there), its floor undefined (estimated
# on ground at Built's U); both rooms' design power, the house's, each
# month's; Site north 90 (the windows' bearings turned: solar less). A
# 0.8.37 plan (test/walltypes_0837.fpplan)
# loads with the defaults (the psi values, every door's and window's U 1.0).
#   apps/floorplanner/energy_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_energy; t=$CHECK_TMP
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/walltypes_0837.fpplan" "$t/u/exports/"
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
dump() { printf 'sync 5000\nframes 3\nevent fp_energy dump\nframes 2\n'; }
ev() { printf 'event %s\nwait_log 5000 %s\nsync 5000\nframes 3\n' "$1" "$2"; }
{
	cat <<C
wait_log 60000 Entered the plan en
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_struct fixture
wait_log 5000 fp_struct: fixture
sync 5000
frames 3
C
	ev "fp_energy window 1 3200 1000 1200 900 100 50" "fp_energy: window"
	ev "fp_energy window 2 1500 1200 1400 800 140 70" "fp_energy: window"
	ev "fp_energy doors 200" "fp_energy: doors"
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	ev "fp_qty walltype Wall 0 148 600 148 48 1 0:2:200:0:0:0 0:3:13000:0:0:0 1:1:500:0:0:0 1:4:14000:0:0:0" "fp_qty: type Wall"
	ev "fp_qty walltype Battened 0 248 600 98 48 1 0:2:200:0:0:0 0:3:13000:0:0:0 1:1:25000:0:0:0 1:0:22000:0:600:48 1:4:14000:0:0:0" "fp_qty: type Battened"
	ev "fp_energy walls Wall 1 3 4" "fp_energy: walls"
	ev "fp_energy walls Battened 2" "fp_energy: walls"
	ev "fp_qty slab Main_floor 1 5:200000:0:800:150 6:25000:0:0:0 7:300:0:0:0 0:150000:7:1200:50 0:100000:1:600:50 8:4000:0:0:0 6:32000:0:0:0" "fp_qty: type Main_floor"
	ev "fp_qty slab Main_ceiling 2 4:14000:0:0:0 5:200000:0:800:150 6:25000:0:0:0 7:300:0:2000:0 9:100000:0:0:0 10:200000:0:0:0" "fp_qty: type Main_ceiling"
	ev "fp_qty slab Extension_floor 0 11:300000:0:0:0 12:100000:0:0:0 13:80000:0:0:0 14:50000:0:0:1 15:10000:0:0:0" "fp_qty: type Extension_floor"
	ev "fp_qty room Built Main_floor Main_ceiling" "fp_qty: room"
	dump
	# The screenshots: the Energy tab, the wall type's editor scrolled to
	# its U, the room's panel, the plan coloured by U
	printf 'event fp_struct view 2d\nframes 3\nevent fp_energy tab\nframes 5\nscreenshot %s\n' "$t/energy.png"
	printf 'event fp_qty pick Wall\nframes 5\nmouse_pos 150 400\nframes 2\n'
	for i in $(seq 30); do printf 'mouse_wheel -1\nframes 1\n'; done
	printf 'frames 3\nscreenshot %s\n' "$t/type.png"
	printf 'event fp_cond selroom 1\nframes 5\nmouse_pos 1100 400\nframes 2\n'
	for i in $(seq 14); do printf 'mouse_wheel -1\nframes 1\n'; done
	printf 'frames 3\nscreenshot %s\n' "$t/room.png"
	printf 'event fp_struct view 2d 100 1500 6000\nevent fp_energy tab\nevent fp_energy colour u floor\nframes 5\nscreenshot %s\n' "$t/colour.png"
	# The west wall undefined: the estimate, its colour grey
	ev "fp_energy walls - 4" "fp_energy: walls"
	dump
	printf 'event fp_energy colours\nframes 2\n'
	printf 'frames 3\nscreenshot %s\n' "$t/colour_undef.png"
	# On ground with floor heating, the west wall back
	ev "fp_energy walls Wall 4" "fp_energy: walls"
	ev "fp_qty room Built Extension_floor Main_ceiling" "fp_qty: room"
	dump
	printf 'event fp_energy colour mould floor\nframes 3\nevent fp_energy colours\nframes 2\n'
	printf 'frames 3\nscreenshot %s\n' "$t/mould.png"
	# Heat recovery 50 %: the annual's ventilation halved, not the design's
	ev "fp_energy set hv_recovery 50" "fp_energy: set"
	dump
	# A room Cool at 10 °C north of it: the north wall between them, its
	# west wall split in two (a node straight through), its floor without a
	# type (the estimate: on ground as Built's); then Site north at 90
	ev "fp_energy room2" "fp_energy: room2"
	ev "fp_energy walls Wall 5 6 7 8" "fp_energy: walls"
	ev "fp_qty room Cool - Main_ceiling" "fp_qty: room"
	dump
	ev "fp_energy set north 90" "fp_energy: set"
	dump
	# The 0.8.37 plan
	cat <<C
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
click Button "Import a plan..."
frames 3
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 3
click Button "walltypes_0837.fpplan"
frames 3
click Button "Import"
wait_log 60000 Entered the plan walltypes_0837
frames 5
sync 5000
event fp_cond dump
frames 2
C
	dump
	echo quit
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=en timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1280x720 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - < "$t/cmds" > "$t/f.log" 2>&1 &
pid=$!
CHECK_PIDS+=($pid)
wait $pid || fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the energy ($t/f.log)"
import math, os, re, sys
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
assert "fp energy: self-check ok" in log, "the self-check"
print("ok: the self-check (ISO 6946 combined, ISO 13370, a month's balance)")
dumps = [d.split("fp_energy: end")[0] for d in log.split("command: event fp_energy dump")[1:]]
assert len(dumps) == 7, len(dumps)
def near(a, b, tol, what):
    assert abs(a - b) <= tol * max(abs(b), 1e-9), (what, a, b)
def parse(d):
    types = {}
    for l in re.findall(r"fp_energy: type (\d+) ([^\n]*)", d):
        v = l[1].split()
        types[int(l[0])] = dict((v[i], None if v[i + 1] == "-" else float(v[i + 1]))
                for i in range(0, len(v), 2))
    rooms = {}
    for l in re.findall(r"fp_energy: room (\d+) ([^\n]*)", d):
        v = l[1].split()
        rooms[int(l[0])] = dict((v[i], v[i + 1]) for i in range(0, len(v), 2))
    house = dict(re.findall(r"fp_energy: house ([^\n]*)", d)[0].split()[i:i + 2]
            for i in range(0, 12, 2))
    parts = dict((k, (float(a), float(b))) for k, a, b in
            re.findall(r"fp_energy: part (\w+) (\S+) (\S+)", d))
    months = [dict(zip(l.split()[0::2], map(float, l.split()[1::2]))) for l in
            re.findall(r"fp_energy: month \d+ ([^\n]*)", d)]
    inc = re.findall(r"fp_energy: incomplete ([^\n]*)", d)[0]
    return types, rooms, house, parts, months, inc
ids = dict((n, int(i)) for n, i in re.findall(r"fp_qty: type (\w+) (\d+)", log))

# **The data** (tool_structure.lua's LAYERS and FILLS, condense.lua's
# resistances), the method recomputed here
LAM = {0: 0.13, 1: 0.05, 2: 0.33, 3: 0.25, 4: 0.13, 5: 0.13, 6: 0.13, 7: 0.23, 8: 0.065,
       9: 0.12, 10: 0.041, 11: 2.0, 12: 0.034, 13: 2.0, 14: 1.4, 15: 1.3}
FRAMED = (0, 5)
FILL = {1: 0.037, 7: 0.12}
RAIR = {"wall": 0.18, "ceiling": 0.16, "floor": 0.18}
RSI = {"wall": 0.13, "ceiling": 0.10, "floor": 0.17}
# A layer (kind, mm, insul, cc, w): its parts [(R, f)]
def parts_of(k, mm, insul=0, cc=0, w=0, use="wall"):
    d = mm / 1000
    if k in FRAMED:
        f = min(1, w / cc)
        return [(d / LAM[k], f), (RAIR[use] if insul == 0 else d / FILL[insul], 1 - f)]
    return [(d / LAM[k], 1)]
# ISO 6946 6.7.2: R' over every path, R'' the layers in series
def combined(sl, rsi, rse):
    import itertools
    G = 0
    for path in itertools.product(*sl):
        f = 1
        for p in path:
            f *= p[1]
        if f > 0:
            G += f / (rsi + rse + sum(p[0] for p in path))
    up = 1 / G
    lo = rsi + rse + sum(1 / sum(p[1] / p[0] for p in s) for s in sl)
    return 2 / (up + lo), up, lo
def framed_core(mm, f, rows):
    d = mm / 1000
    return [[(d / 0.13, f), (d / 0.037, 1 - f)] for d in rows]
f48 = 48 / 600
# Wall: plasterboard, PE, 148 mm core (single), wind paper, paneling
wall = [parts_of(3, 13), parts_of(2, 0.2), [(0.148 / 0.13, f48), (0.148 / 0.037, 1 - f48)],
        parts_of(1, 0.5), parts_of(4, 14)]
U_wall = combined(wall, 0.13, 0.04)
# Battened: plasterboard, PE, 248 mm double framing (98, 52 of fill, 98),
# 25 mm wood fibre board; the battens and paneling beyond cut, Rse = Rsi
bat = [parts_of(3, 13), parts_of(2, 0.2), [(0.098 / 0.13, f48), (0.098 / 0.037, 1 - f48)],
       [(0.052 / 0.037, 1)], [(0.098 / 0.13, f48), (0.098 / 0.037, 1 - f48)], parts_of(1, 25)]
U_bat = combined(bat, 0.13, 0.13)
# The user's main floor from the room down, the empty log beams cut
mfl = [parts_of(6, 32), parts_of(8, 4), parts_of(0, 100, 1, 600, 50, "floor"),
       parts_of(0, 150, 7, 1200, 50, "floor"), parts_of(7, 0.3), parts_of(6, 25)]
U_mfl = combined(mfl, 0.17, 0.17)
# The main ceiling from the room up: the log beams' air between inside
mce = [parts_of(4, 14), parts_of(5, 200, 0, 800, 150, "ceiling"), parts_of(6, 25),
       parts_of(7, 0.3), parts_of(9, 100), parts_of(10, 200)]
U_mce = combined(mce, 0.10, 0.10)
types, rooms, house, parts, months, inc = parse(dumps[0])
for name, (u, up, lo) in (("Wall", U_wall), ("Battened", U_bat), ("Main_floor", U_mfl),
        ("Main_ceiling", U_mce)):
    ty = types[ids[name]]
    near(ty["u"], u, 2e-3, name)
    near(ty["upper"], up, 2e-3, name)
    near(ty["lower"], lo, 2e-3, name)
print("ok: U by ISO 6946 combined: Wall %.3f (R' %.2f, R'' %.2f), Battened (double framing, "
      "cut at the battens) %.3f, the main floor (crawl space) %.3f, the main ceiling %.3f" %
      (U_wall[0], U_wall[1], U_wall[2], U_bat[0], U_mfl[0], U_mce[0]))

# **The room, by hand**: walls centred on the 4 x 3 m lines, the east one
# Battened (322.2 mm), the rest Wall (175.7 mm; 120 undefined)
T = [-3.97, -4.50, -2.58, 4.50, 10.76, 14.23, 17.30, 16.05, 10.53, 6.20, 0.50, -2.19]
S_ = [12.9, 41.4, 89.5, 107.3, 116.0, 101.6, 115.5, 100.4, 100.5, 37.0, 16.8, 11.8]
E_ = [3.8, 15.6, 48.5, 79.9, 112.8, 109.6, 118.8, 91.8, 56.5, 17.5, 5.1, 2.6]
DAYS = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
TY = sum(T) / 12
LAMS = 2.0
def ground_u(b, dt):
    return 2 * LAMS / (math.pi * b + dt) * math.log(math.pi * b / dt + 1) if dt < b else \
        LAMS / (0.457 * b + dt)
def model(west, floor, rec=0):
    t1, t2, tw = 0.1757, 0.3222, (0.1757 if west else 0.12)
    lx, lz = 4 - tw / 2 - t2 / 2, 3 - t1
    A, hh, P = lx * lz, 2.6, 2 * (lx + lz)
    open_s, open_e = 0.9 * 2.1 + 1.0 * 1.2, 1.2 * 1.4
    aw = {"s": lx * hh - open_s, "e": lz * hh - open_e, "n": lx * hh, "w": lz * hh}
    uw = {"s": U_wall[0], "e": U_bat[0], "n": U_wall[0], "w": U_wall[0]}
    if not west:
        # E4: at the area-weighted mean U of the defined exterior walls
        uw["w"] = sum(uw[k] * aw[k] for k in "sen") / sum(aw[k] for k in "sen")
    H = {}
    H["walls"] = sum(uw[k] * aw[k] for k in aw)
    H["windows"] = 1.0 * 1.2 * 1.0 + 1.4 * 1.2 * 1.4
    H["doors"] = 2.0 * 0.9 * 2.1
    H["ceilings"] = 1.0 * U_mce[0] * A
    psi_floor = 0.06
    if floor == "crawl":
        H["floors"] = 0.9 * U_mfl[0] * A
    else:
        # ISO 13370: B' of the room, w its walls' mean thickness; the
        # layers less the gravel; the heating layer's below
        b = A / (0.5 * P)
        w = (lx * t1 + lz * t2 + lx * t1 + lz * tw) / P
        rf = 0.01 / 1.3 + 0.05 / 1.4 + 0.08 / 2.0 + 0.1 / 0.034
        u0 = ground_u(b, w + LAMS * (0.17 + rf + 0.04))
        ub = ground_u(b, w + LAMS * (0.08 / 2.0 + 0.1 / 0.034 + 0.04))
        H["floors"] = u0 * A
        psi_floor = 0.10
    H["bridges"] = 4 * hh * 0.04 + (6.0 + 4.4 + 5.2) * 0.04 + P * psi_floor + P * 0.05
    H["vent"] = 1.2 * 0.5 * A * hh / 3.6
    H["leak"] = 1200 * 4 * (P * hh + 2 * A) / (3600 * 35)
    # (the floor at the design point by D5 10.2.4-10.2.5: over the crawl
    # space its own U, no b, against the year's mean less 2; on ground
    # against the year's mean plus 2)
    design = (sum(H.values()) - H["floors"]) * 47 + (U_mfl[0] * A * (21 - (TY - 2))
            if floor == "crawl" else H["floors"] * (21 - (TY + 2)))
    out = []
    for m in range(12):
        hours = DAYS[m] * 24
        dt = 21 - T[m]
        lo = (sum(v for k, v in H.items() if k != "floors" or floor == "crawl") - rec * H["vent"]) * dt
        if floor == "ground":
            lo += ub * A * (27 - TY)
        lo *= hours / 1000
        gi = (2.4 * A + 51 * 4) * hours / 1000
        # (D5 5.3: F 0.75, g 0.9 x the perpendicular)
        gs = 1.2 * 0.75 * 0.9 * 0.5 * S_[m] + 1.68 * 0.75 * 0.9 * 0.7 * E_[m]
        g, a = (gi + gs) / lo, 1 + 40 * A / (sum(H.values()) - rec * H["vent"]) / 15
        eta = (1 - g ** a) / (1 - g ** (a + 1))
        out.append((lo, gi, gs, eta, max(0, lo - eta * (gi + gs))))
    return H, design, out, A
def compare(d, west, floor, what, rec=0):
    types, rooms, house, parts, months, inc = parse(d)
    H, design, mo, A = model(west, floor, rec)
    (rid, r), = rooms.items()
    for k, v in H.items():
        near(float(r[k]), v, 2e-3, (what, k))
        near(parts[k][0], v, 2e-3, (what, "house", k))
    near(float(r["h"]), sum(H.values()), 2e-3, (what, "h"))
    near(float(house["h"]), sum(H.values()), 2e-3, (what, "house h"))
    near(float(r["design_w"]), design, 2e-3, (what, "design"))
    near(float(house["design_w"]), design, 2e-3, (what, "house design"))
    near(float(house["area"]), A, 1e-3, (what, "area"))
    for m, (got, want) in enumerate(zip(months, mo)):
        for k, v in zip(("loss", "internal", "solar", "eta", "need"), want):
            near(got[k], v, 3e-3, (what, m + 1, k))
    annual = sum(x[4] for x in mo)
    near(float(house["annual"]), annual, 3e-3, (what, "annual"))
    return H, design, annual, house, inc
A_ROOM = model(True, "crawl")[3]
H, design, annual, house, inc = compare(dumps[0], True, "crawl", "typed")
assert house["estimate"] == "0" and inc == "walls  floors  ceilings  missing ", (house, inc)
print("ok: the room: %s W/K (%s), %.0f W at -26 °C, %.0f kWh a year (Finland zone I, "
      "gains and their utilisation month by month): recomputed" % (round(sum(H.values()), 2),
      ", ".join("%s %.2f" % kv for kv in H.items()), design, annual))
print("ok: the floor over the crawl space at the design point by D5 10.2.4: %.0f W (b x U x A "
      "x 47 K would be %.0f W)" % (U_mfl[0] * A_ROOM * (21 - (TY - 2)), H["floors"] * 47))
H, design, annual, house, inc = compare(dumps[1], False, "crawl", "west undefined")
wid = int(re.search(r"walls (\d+) ", inc).group(1))
assert house["estimate"] == "1" and inc.startswith("walls %d floors  ceilings " % wid), inc
print("ok: the west wall undefined: incomplete (wall %d), the estimate at the mean U of the "
      "other three: %.2f W/K, %.0f kWh" % (wid, sum(H.values()), annual))
H, design, annual, house, inc = compare(dumps[2], True, "ground", "ground")
print("ok: the floor on ground with floor heating: ISO 13370 %.3f W/K, %.0f W, %.0f kWh "
      "(the loss below its heating layer from 27 °C)" % (H["floors"], design, annual))
# The colours: green at the reference, red at 3x; the undefined grey
def ramp(v):
    v = max(0, min(1, v))
    a, b, f = (0.25, 0.75, 0.3), (0.95, 0.75, 0.2), v * 2
    if v > 0.5:
        a, b, f = b, (0.9, 0.2, 0.15), v * 2 - 1
    return [a[i] + (b[i] - a[i]) * f for i in range(3)]
cols = log.split("command: event fp_energy colours")[1].split("fp_energy: colours end")[0]
walls = re.findall(r"fp_energy: colour wall (\d+) (\S+) (\S+) (\S+)", cols)
room = re.findall(r"fp_energy: colour room (\d+) (\S+) (\S+) (\S+)", cols)
want = {0: ramp((U_wall[0] / 0.17 - 1) / 2), 1: ramp((U_bat[0] / 0.17 - 1) / 2),
        2: ramp((U_wall[0] / 0.17 - 1) / 2), 3: [0.5, 0.5, 0.5]}
assert len(walls) == 4 and len(room) == 1, (walls, room)
for k, w in enumerate(walls):
    for a, b in zip(map(float, w[1:]), want[k]):
        assert abs(a - b) < 2e-3, (k, w, want[k])
for a, b in zip(map(float, room[0][1:]), ramp((U_mfl[0] / 0.17 - 1) / 2)):
    assert abs(a - b) < 2e-3, room
print("ok: coloured by U: Wall %s, Battened %s, the undefined grey, the room by its floor %s" %
      (walls[0][1:], walls[1][1:], room[0][1:]))
cols = log.split("command: event fp_energy colours")[2].split("fp_energy: colours end")[0]
walls = re.findall(r"fp_energy: colour wall (\d+) (\S+) (\S+) (\S+)", cols)
room = re.findall(r"fp_energy: colour room (\d+) (\S+) (\S+) (\S+)", cols)
assert len(walls) == 4 and room[0][1:] == ("0.500", "0.500", "0.500"), (walls, room)
assert all(w[1:] != ("0.500", "0.500", "0.500") for w in walls), walls
print("ok: coloured by mould risk: the walls by their worst index, the floor on ground "
      "(not checked) grey")
H, design2, annual2, house, inc = compare(dumps[3], True, "ground", "recovery", 0.5)
assert abs(design2 - design) < 1e-6 and annual2 < annual, (design2, annual2, annual)
print("ok: heat recovery 50 %%: %.0f kWh a year (from %.0f), the design power the same %.0f W" %
      (annual2, annual, design2))
# **Two rooms**: Cool (10 °C) north of Built (21 °C, on ground with floor
# heating, 50 % recovery), the wall between them Wall, one area for both
# (the mean of the faces); Cool's walls Wall, the west in two straight
# through (no corner there), its floor undefined: on ground at Built's
# ISO 13370 U; its ceiling the main ceiling
N_ = [6.2, 17.3, 40.3, 43.9, 57.8, 70.6, 66.3, 50.0, 32.9, 17.9, 7.2, 4.2]
U_int = combined(wall, 0.13, 0.13)[0]
def model2(north):
    t1, t2, hh, rec = 0.1757, 0.3222, 2.6, 0.5
    lx, lz = 4 - t1 / 2 - t2 / 2, 3 - t1
    lx2, lz2 = 4 - t1, 2.5 - t1
    AB, AC = lx * lz, lx2 * lz2
    a_n = (lx + lx2) * hh / 2
    P = lx + 2 * lz
    b = AB / (0.5 * P)
    w = (lx * t1 + lz * t2 + lz * t1) / P
    rf = 0.01 / 1.3 + 0.05 / 1.4 + 0.08 / 2.0 + 0.1 / 0.034
    u0 = ground_u(b, w + LAMS * (0.17 + rf + 0.04))
    ub = ground_u(b, w + LAMS * (0.08 / 2.0 + 0.1 / 0.034 + 0.04))
    open_s, open_e = 0.9 * 2.1 + 1.0 * 1.2, 1.2 * 1.4
    HB = {"walls": U_wall[0] * (lx * hh - open_s + lz * hh) + U_bat[0] * (lz * hh - open_e),
          "windows": 1.0 * 1.2 * 1.0 + 1.4 * 1.2 * 1.4, "doors": 2.0 * 0.9 * 2.1,
          "ceilings": U_mce[0] * AB, "floors": u0 * AB,
          "bridges": 2 * hh * 0.04 + (6.0 + 4.4 + 5.2) * 0.04 + P * (0.10 + 0.05),
          "vent": 1.2 * 0.5 * AB * hh / 3.6,
          "leak": 1200 * 4 * (P * hh + 2 * AB) / (3600 * 35)}
    P2 = lx2 + 2 * lz2
    HC = {"walls": U_wall[0] * P2 * hh, "windows": 0, "doors": 0,
          "ceilings": U_mce[0] * AC, "floors": u0 * AC,
          "bridges": 2 * hh * 0.04 + P2 * 0.05, "vent": 1.2 * 0.5 * AC * hh / 3.6,
          "leak": 1200 * 4 * (P2 * hh + 2 * AC) / (3600 * 35)}
    hs = U_int * a_n
    dB = (sum(HB.values()) - HB["floors"]) * 47 + hs * 11 + HB["floors"] * (21 - TY - 2)
    dC = (sum(HC.values()) - HC["floors"]) * 36 - hs * 11 + HC["floors"] * (10 - TY - 2)
    hB = sum(HB.values()) + hs * 11 / 47
    hC = sum(HC.values()) - hs * 11 / 36
    Hh = sum(HB.values()) + sum(HC.values())
    vent = HB["vent"] + HC["vent"]
    # (north 90: the south window faces east, the east one north)
    ws, we = (E_, N_) if north == 90 else (S_, E_)
    out = []
    for m in range(12):
        hours = DAYS[m] * 24
        lo = 0
        for HX, tr in ((HB, 21), (HC, 10)):
            lo += (sum(v for k, v in HX.items() if k != "floors") - rec * HX["vent"]) * (tr - T[m])
        lo += ub * AB * (27 - TY) + u0 * AC * (10 - TY)
        lo *= hours / 1000
        gi = (2.4 * (AB + AC) + 51 * 4) * hours / 1000
        gs = 1.2 * 0.75 * 0.9 * 0.5 * ws[m] + 1.68 * 0.75 * 0.9 * 0.7 * we[m]
        g, a = (gi + gs) / lo, 1 + 40 * (AB + AC) / (Hh - rec * vent) / 15
        eta = (1 - g ** a) / (1 - g ** (a + 1))
        out.append((lo, gi, gs, eta, max(0, lo - eta * (gi + gs))))
    return dict(dB=dB, dC=dC, hB=hB, hC=hC, Hh=Hh, a_n=a_n, u0=u0, months=out)
def two(d, north):
    types, rooms, house, parts, months, inc = parse(d)
    x = model2(north)
    byt = dict((r["design_t"], (i, r)) for i, r in rooms.items())
    (ib, rb), (ic, rc) = byt["21.0000"], byt["10.0000"]
    near(float(rb["design_w"]), x["dB"], 2e-3, ("Built design", north))
    near(float(rc["design_w"]), x["dC"], 2e-3, ("Cool design", north))
    near(float(rb["h"]), x["hB"], 2e-3, ("Built h", north))
    near(float(rc["h"]), x["hC"], 2e-3, ("Cool h", north))
    near(float(house["h"]), x["Hh"], 2e-3, ("house h", north))
    near(float(house["design_w"]), x["dB"] + x["dC"], 2e-3, ("house design", north))
    for m, (got, want) in enumerate(zip(months, x["months"])):
        for k, v in zip(("loss", "internal", "solar", "eta", "need"), want):
            near(got[k], v, 3e-3, (north, m + 1, k))
    annual = sum(v[4] for v in x["months"])
    near(float(house["annual"]), annual, 3e-3, ("annual", north))
    els = re.findall(r"fp_energy: el (\d+) (\w+) (\S+) to (\S+) a (\S+) u (\S+) b \S+ h (\S+) ?(\S*)", d)
    shared = [e for e in els if e[1] == "walls" and e[3] in (str(ib), str(ic))]
    assert len(shared) == 2 and shared[0][2] == shared[1][2], shared
    for e in shared:
        near(float(e[4]), x["a_n"], 2e-3, ("the shared wall's area", e))
    fl = [e for e in els if e[1] == "floors" and e[0] == str(ic)]
    assert len(fl) == 1 and fl[0][3] == "ground" and fl[0][7] == "estimated", fl
    near(float(fl[0][5]), x["u0"], 2e-3, ("the estimate's U", fl))
    corners = [e for e in els if e[0] == str(ic) and e[1] == "bridges" and e[2] == "corner"]
    assert len(corners) == 2 and all(float(e[6]) > 0 for e in corners), corners
    assert inc.startswith("walls  floors %s ceilings " % ic), inc
    return x, annual
x0, an0 = two(dumps[4], 0)
x9, an9 = two(dumps[5], 90)
assert an9 > an0, (an0, an9)
print("ok: two rooms at 21 and 10 °C: the wall between them %.2f m2 for both, Built %.0f W, "
      "Cool %.0f W, the house %.0f W (the wall's cancelling); Cool's split west wall no corner "
      "(two outer ones); its floor estimated on ground at U %.3f; %.0f kWh a year" %
      (x0["a_n"], x0["dB"], x0["dC"], x0["dB"] + x0["dC"], x0["u0"], an0))
print("ok: Site north 90: the south window facing east, the east one north: solar %.0f kWh "
      "(from %.0f), %.0f kWh a year" % (sum(v[2] for v in x9["months"]),
      sum(v[2] for v in x0["months"]), an9))
# The 0.8.37 plan: the defaults
types, rooms, house, parts, months, inc = parse(dumps[6])
psi = re.findall(r"fp_energy: psi ([^\n]*)", dumps[6])[0]
assert psi == "corner 40 roof 50 mid 50 ground 100 crawl 60 open 40", psi
els = re.findall(r"fp_energy: el \d+ (doors|windows) \S+ to \S+ a \S+ u (\S+)", dumps[6])
assert els and all(u == "1.0000" for _, u in els), els
print("ok: a 0.8.37 plan: psi %s, its %d doors and windows U 1.0, %s W/K (%s)" %
      (psi, len(els), house["h"], inc))
for p in ("energy", "type", "room", "colour", "mould"):
    assert os.path.getsize("%s/%s.png" % (t, p)) > 1000, p
PY
echo "PASS: energy (U, heat loss, the monthly method, incomplete, colouring)"
