#!/bin/bash
# tier: full
# cost: ~40 s (2026-12-14)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/quantities.lua apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/test/walltypes_0837.fpplan
# [FP_STRUCT_EXTRAS] Structure's Quantities tab and a wall type's Rw. A
# plan saved by 0.8.37 (test/walltypes_0837.fpplan) imported: its one
# typed wall's layers listed, 3 walls untyped, its two wall types an Rw.
# A local plan qt: a 4 x 3 m room of four walls, a 900 x 2100 door in
# the first (event fp_struct fixture), and three rooms of no walls (12, 9
# and 6 m2: event fp_struct rooms). A wall type of the kinds (PE, OSB,
# plasterboard inside; 25 mm wood fibre board, battens, paneling
# outside; 148 mm timber studs with mineral wool) on the four walls; the
# user's four build-ups and a bathroom floor ([FP_STRUCTURE_Q] S1) on the
# rooms; a slab between floors (beyond it a heated room) as the 4 x 3 m
# room's ceiling: not counted (only an upper room's floor is); a double
# stud wall type, a solid and a cavity brick wall type of the same bricks
# on none; a layer of kind 18 refused. The
# Quantities tab (qty.png): every line recomputed here from the layers
# and the plan's sizes (sheets, membranes with overlaps, batts, loose
# fill kg, m3, studs, plates, joists), the incomplete line (the 4 x 3
# room has no slab types); the waste typed 20 %: the amounts scaled, the
# sheets counted again; a line clicked selects its walls, the incomplete
# line the room; Export CSV (the framing "rough, no waste"). Rw: a 13 mm
# plasterboard leaf 24-31 dB, 150 mm concrete 47-58, the single stud wall
# 33-45, the double stud wall 52-68 and 10 over it, the tied cavity wall
# no lower than the solid one; its text shown in the type's editor
# (rw.png, the palette scrolled down) and the wall's panel (wall.png);
# [FP_STRUCT_MCP] that panel ends with the wall's own materials
# (wallmat.png), as recomputed for it alone at 20 % waste.
#   apps/floorplanner/quantities_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_qty; t=$CHECK_TMP
trap check_cleanup EXIT
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/walltypes_0837.fpplan" "$t/u/exports/"
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
dump() { printf 'sync 5000\nframes 3\nevent fp_qty dump\nframes 2\n'; }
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
text qt
keypress return
wait_log 20000 Entered the plan qt
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_struct fixture
wait_log 5000 fp_struct: fixture
event fp_struct rooms
wait_log 5000 fp_struct: rooms
sync 5000
frames 3
C
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	ty(){ printf 'event fp_qty %s\nwait_log 5000 fp_qty: type %s\n' "$1" "$2"; }
	ty "walltype Single 0 148 600 148 48 1 0:2:200:0:0:0 0:17:11000:0:0:0 0:3:13000:0:0:0 1:1:25000:0:0:0 1:0:22000:0:600:48 1:4:14000:0:0:0" Single
	ty "walltype Double 0 248 600 98 48 1 0:3:13000:0:0:0 0:3:13000:0:0:0 1:3:13000:0:0:0 1:3:13000:0:0:0" Double
	ty "walltype Bad 0 148 600 148 48 1 0:18:11000:0:0:0" Bad
	ty "slab Main_floor 1 5:200000:0:800:150 6:25000:0:0:0 7:300:0:0:0 0:150000:7:1200:50 0:100000:1:600:50 8:4000:0:0:0 6:32000:0:0:0" Main_floor
	ty "slab Main_ceiling 2 4:14000:0:0:0 5:200000:0:800:150 6:25000:0:0:0 7:300:0:2000:0 9:100000:0:0:0 10:200000:0:0:0" Main_ceiling
	ty "slab Extension_floor 0 11:300000:0:0:0 12:100000:0:0:0 13:80000:0:0:0 14:50000:0:0:1 15:10000:0:0:0" Extension_floor
	ty "slab Bathroom_floor 0 11:300000:0:0:0 12:100000:0:0:0 13:80000:0:0:0 14:50000:0:0:1 16:600:0:0:0 15:10000:0:0:0" Bathroom_floor
	ty "slab Extension_ceiling 2 4:14000:0:0:0 2:200:0:0:0 0:200000:2:900:48" Extension_ceiling
	ty "slab Between 4 17:22000:0:0:0 0:200000:1:600:48" Between
	ty "walltype Solid 2 250 600 148 48 4" Solid
	ty "walltype Cavity 2 300 600 148 48 4" Cavity
	printf 'sync 5000\nevent fp_qty pick Cavity\nframes 3\nevent fp_struct set core_cavity 50\nsync 5000\n'
	printf 'event fp_qty room Built - Between\nwait_log 5000 fp_qty: room\n'
	printf 'sync 5000\nevent fp_qty walls Single WALL1 WALL2 WALL3 WALL4\nwait_log 5000 fp_qty: walls\n'
	for r in "ROOM1 Main_floor Main_ceiling" "ROOM2 Extension_floor Extension_ceiling" \
			"ROOM3 Bathroom_floor Extension_ceiling"; do
		printf 'event fp_qty room %s\nwait_log 5000 fp_qty: room\n' "$r"
	done
	printf 'sync 5000\nframes 3\nclick Button "Quantities"\nwait_log 5000 fp structure: tab quantities\nframes 5\n'
	printf 'screenshot %s\n' "$t/qty.png"
	dump
	# The waste typed
	printf 'click LineEdit "10"\nframes 3\nkeypress End\nkeydown shift\nkeypress Home\nkeyup shift\ntext 20\nkeypress return\nwait_log 5000 fp qty: waste 20\n'
	dump
	printf 'click Button "Plasterboard 13 mm*"\nwait_log 5000 fp qty: selected\nframes 3\n'
	dump
	printf 'click Button "Incomplete*"\nwait_log 5000 fp qty: selected\nframes 3\n'
	dump
	printf 'click Button "Export CSV"\nwait_log 5000 fp qty: listing\nframes 3\n'
	# The wall types' Rw: the editor, a wall's panel
	printf 'event fp_qty logsound\nevent fp_qty pick Single\nframes 5\nmouse_pos 300 450\nframes 2\n'
	for i in $(seq 30); do printf 'mouse_wheel -1\nframes 1\n'; done
	printf 'frames 3\nscreenshot %s\n' "$t/rw.png"
	printf 'event fp_struct select WALL1\nframes 5\nmouse_pos 1000 450\nframes 2\n'
	for i in 1 2 3 4 5; do printf 'mouse_wheel -1\nframes 1\n'; done
	printf 'frames 3\nscreenshot %s\n' "$t/wall.png"
	# (its materials at the end)
	for i in $(seq 40); do printf 'mouse_wheel -1\nframes 1\n'; done
	printf 'frames 3\nscreenshot %s\n' "$t/wallmat.png"
	echo quit
} > "$t/cmds.in"
# The walls' and rooms' ids are the fixture's: the drive is fed as the log
# names them
mkfifo "$t/cmds"
BUILDAT_FP_NAME=owner timeout 180 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1280x720 -u 1 -l 3 -o sound_mute=1 \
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
    if "ROOM" in line:
        m = until(r"fp_struct: rooms  (\d+) (\d+) (\d+)")
        line = re.sub(r"ROOM(\d)", lambda w: m.group(int(w.group(1))), line)
    sys.stdout.write(line)
    sys.stdout.flush()
PY
wait $pid || fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the quantities ($t/f.log)"
import math, re, sys
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
dumps = [d.split("fp_qty: end")[0] for d in log.split("command: event fp_qty dump")[1:]]
assert len(dumps) == 5, len(dumps)
def parse(d):
    lines = {}
    for name, cls, am, walls, rooms in re.findall(
            r"fp_qty: line (.*?) \| (\w+) \| (.*?) \| walls ([\d ]*) \| rooms ([\d ]*)\n", d):
        lines[name] = (cls, [(float(q), u) for q, u in re.findall(r"([\d.]+) ([^,]+)", am)],
                set(walls.split()), set(rooms.split()))
    rw = dict((n, (int(v), how)) for n, v, how in re.findall(r"fp_qty: rw (.*?) (\d+) \| ([^\n]*)", d))
    leaf = dict(re.findall(r"fp_qty: leaf (\w+) (\d+)", d))
    u = re.search(r"fp_qty: untyped walls (\d+) rooms (\d+)", d).groups()
    sel = re.search(r"fp_qty: selected ([^\n]*)", d).group(1).split()
    return lines, rw, leaf, (int(u[0]), int(u[1])), sel
# The 0.8.37 plan: one typed wall of its "Wall type 1" (core 148 mineral
# wool; PE, extra framing 50, plasterboard inside; wind paper, paneling)
lines, rw, leaf, u, sel = parse(dumps[0])
assert u[0] == 3, u
for k in ("Plasterboard 13 mm", "Mineral wool 148 mm", "PE sheet", "Wood paneling 14 mm"):
    assert k in lines and len(lines[k][2]) == 1, (k, lines.get(k))
assert set(rw) == {"Wall type 1", "Wall type 2"} and "tied" in rw["Wall type 2"][1], rw
print("ok: the 0.8.37 plan: its typed wall's layers listed, 3 walls untyped, an Rw each type (%s)"
      % ", ".join("%s %d dB" % (k, v[0]) for k, v in sorted(rw.items())))
# qt: recomputed from the layers and the sizes
walls = re.search(r"fp_struct: fixture  walls (\d+) (\d+) (\d+) (\d+)", log).groups()
rooms = re.search(r"fp_struct: rooms  (\d+) (\d+) (\d+)", log).groups()
assert re.search(r"fp_qty: type Bad A layer:[^\n]*kind 0-17", log), "kind 18 not refused"
print("ok: OSB (17) taken, a layer of kind 18 refused")
H = 2.6
WALLS = [(walls[0], 4.0, 1), (walls[1], 3.0, 0), (walls[2], 4.0, 0), (walls[3], 3.0, 0)]
DOOR = 0.9 * 2.1
# names as the planner's; (side, kind, mm, fill, cc, w)
NAMES = {0: "Extra framing", 1: "Wood fibre board", 2: "PE sheet", 3: "Plasterboard",
         4: "Wood paneling", 5: "Log beams", 6: "Boards", 7: "Building paper",
         8: "Corrugated cardboard", 9: "Sawdust", 10: "Cellulose", 11: "Gravel", 12: "XPS",
         13: "Concrete", 14: "Screed", 15: "Tiles", 16: "Waterproofing sheet", 17: "OSB"}
FILL = {1: ("Mineral wool", "batt"), 2: ("Cellulose", 40), 7: ("Sawdust", 120)}
RHO = {9: 120, 10: 40}
SHEET = {1: (1.2, 2.7), 3: (1.2, 2.6), 12: (0.6, 2.5), 17: (1.2, 2.6)}
MEMB = {1: (1000, 100), 2: (2600, 150), 7: (1000, 100), 16: (1000, 50)}
SINGLE = [(0, 2, 0.2, 0, 0, 0), (0, 17, 11, 0, 0, 0), (0, 3, 13, 0, 0, 0),
          (1, 1, 25, 0, 0, 0), (1, 0, 22, 0, 600, 48), (1, 4, 14, 0, 0, 0)]
def slab(s):
    return [(0,) + tuple(int(v) / (1000 if k == 1 else 1) for k, v in enumerate(l.split(":")))
            for l in s.split()]
SLABS = {"mf": slab("5:200000:0:800:150 6:25000:0:0:0 7:300:0:0:0 0:150000:7:1200:50 0:100000:1:600:50 8:4000:0:0:0 6:32000:0:0:0"),
         "mc": slab("4:14000:0:0:0 5:200000:0:800:150 6:25000:0:0:0 7:300:0:2000:0 9:100000:0:0:0 10:200000:0:0:0"),
         "ef": slab("11:300000:0:0:0 12:100000:0:0:0 13:80000:0:0:0 14:50000:0:0:1 15:10000:0:0:0"),
         "bf": slab("11:300000:0:0:0 12:100000:0:0:0 13:80000:0:0:0 14:50000:0:0:1 16:600:0:0:0 15:10000:0:0:0"),
         "ec": slab("4:14000:0:0:0 2:200:0:0:0 0:200000:2:900:48")}
# rooms: id, w, d (m), floor, ceiling
ROOMS = [(rooms[0], 4, 3, "mf", "mc"), (rooms[1], 3, 3, "ef", "ec"), (rooms[2], 2, 3, "bf", "ec")]
def mmtext(v):
    return ("%g" % v)
def expect(waste, only=None):
    e = {}
    def add(name, cls, src, **q):
        x = e.setdefault(name, {"cls": cls, "w": set(), "r": set()})
        for k, v in q.items():
            x[k] = x.get(k, 0) + v if not isinstance(v, tuple) else v
        x["w" if src[0] == "w" else "r"].add(src[1])
    def layer(l, area, src, members_n, members_len, slabname=False):
        side, kind, th, fill, cc, w = l
        name = "Framing" if slabname and kind == 0 else NAMES[kind]
        if kind in (0, 5):
            add("%s %d x %s, c/c %d" % (name, w, mmtext(th), cc), "members", src,
                n=members_n(cc), m=members_n(cc) * members_len)
            if fill:
                a = area * (1 - min(1, w / cc))
                fn = FILL[fill]
                if fn[1] == "batt":
                    add("%s %s mm" % (fn[0], mmtext(th)), "batt", src, a=a, v=a * th / 1000)
                else:
                    add(fn[0], "loose", src, v=a * th / 1000, kg=a * th / 1000 * fn[1])
        elif kind in RHO:
            add(name, "loose", src, v=area * th / 1000, kg=area * th / 1000 * RHO[kind])
        elif kind in MEMB and (kind != 1 or th <= 1):
            add(name, "membrane", src, a=area, memb=MEMB[kind])
        elif kind in (11, 13, 14):
            add(name, "volume", src, v=area * th / 1000)
        else:
            s = SHEET.get(kind)
            if kind == 1 and th >= 25:
                s = (1.2, 3.0)
            add("%s %s mm" % (name, mmtext(th)), "sheet" if s else "area", src, a=area,
                **({"sheet": s} if s else {}))
    for wid, L, doors in WALLS:
        if only and wid != only:
            continue
        area = L * H - doors * DOOR
        n = lambda cc: math.ceil(L * 1000 / cc - 1e-6) + 1 + 2 * doors
        for l in SINGLE:
            layer(l, area, ("w", wid), n, H)
        add("Studs 48 x 148, c/c 600", "members", ("w", wid), n=n(600), m=n(600) * H)
        add("Plates 48 x 148", "plates", ("w", wid), m=2 * L)
        a = area * (148 - 148 * 48 / 600) / 148
        add("Mineral wool 148 mm", "batt", ("w", wid), a=a, v=a * 0.148)
    for rid, a, b, fl, ce in ([] if only else ROOMS):
        short, long_ = min(a, b), max(a, b)
        n = lambda cc: math.ceil(long_ * 1000 / cc - 1e-6) + 1
        for s in (fl, ce):
            for l in SLABS[s]:
                layer(l, a * b, ("r", rid), n, short, True)
    out = {}
    f = 1 + waste
    for name, x in e.items():
        c = x["cls"]
        if c == "sheet":
            s = x["sheet"]
            am = [(x["a"] * f, "m2"), (math.ceil(x["a"] * f / (s[0] * s[1]) - 1e-9),
                    "sheets %d x %d" % (s[0] * 1000, s[1] * 1000))]
        elif c == "membrane":
            m = x["memb"]
            am = [(x["a"] * m[0] / (m[0] - m[1]) * f, "m2 (%d mm overlaps)" % m[1])]
        elif c == "area":
            am = [(x["a"] * f, "m2")]
        elif c == "batt":
            am = [(x["a"] * f, "m2"), (x["v"] * f, "m3")]
        elif c == "loose":
            am = [(x["v"] * f, "m3"), (x["kg"] * f, "kg")]
        elif c == "volume":
            am = [(x["v"] * f, "m3")]
        elif c == "plates":
            am = [(x["m"], "m")]
        else:
            am = [(x["n"], "pcs"), (x["m"], "m")]
        out[name] = (c, am, x["w"], x["r"])
    return out
def compare(got, want, what):
    assert set(got) == set(want), (what, sorted(set(got) ^ set(want)))
    for k, (c, am, w, r) in want.items():
        gc, gam, gw, gr = got[k]
        assert gc == c and gw == w and gr == r, (what, k, got[k], want[k])
        assert len(gam) == len(am), (what, k, gam, am)
        for (gv, gu), (v, u) in zip(gam, am):
            # (as shown: m3 two decimals, kg none, the rest one)
            tol = 0.006 if u == "m3" else 0.51 if u == "kg" else 0.051
            assert gu == u and abs(gv - v) <= tol, (what, k, gam, am)
lines, rw, leaf, u, sel = parse(dumps[1])
want = expect(0.10)
compare(lines, want, "waste 10 %")
assert u == (0, 1), u
print("ok: %d lines as recomputed at 10 %% waste: e.g. %s; incomplete: 0 walls, 1 room" % (
    len(want), "; ".join("%s %s" % (k, ", ".join("%g %s" % (round(v, 2), u) for v, u in want[k][1]))
    for k in ("Plasterboard 13 mm", "PE sheet", "Studs 48 x 148, c/c 600", "Sawdust",
              "Log beams 150 x 200, c/c 800"))))
lines, rw, leaf, u, sel = parse(dumps[2])
compare(lines, expect(0.20), "waste 20 %")
a10, a20 = parse(dumps[1])[0]["Plasterboard 13 mm"][1], lines["Plasterboard 13 mm"][1]
print("ok: waste 20 %%: plasterboard %g m2 %d sheets -> %g m2 %d sheets; studs unchanged"
      % (a10[0][0], a10[1][0], a20[0][0], a20[1][0]))
lines, rw, leaf, u, sel = parse(dumps[3])
assert sorted(sel) == sorted(walls), ("a line's walls", sel)
lines, rw, leaf, u, sel = parse(dumps[4])
assert len(sel) == 1 and sel[0] not in rooms and sel[0] not in walls, ("incomplete", sel)
print("ok: the plasterboard line clicked selects the four walls; the incomplete line the room")
csv = open(t + "/u/exports/qt-quantities.csv").read().splitlines()
assert "Structure,Plates 48 x 148,28,m,\"rough, no waste\"" in csv, [c for c in csv if "Plates" in c]
assert csv[0] == "kind,item,quantity,unit,notes" and \
        "Structure,Plasterboard 13 mm,%g,sheets 1200 x 2600,waste 20 %%" % a20[1][0] in csv, csv[:6]
print("ok: Export CSV: %d rows" % (len(csv) - 1))
pb, conc = int(leaf["plasterboard13"]), int(leaf["concrete150"])
assert 24 <= pb <= 31 and 47 <= conc <= 58, leaf
assert "fp_qty: shown editor Airborne sound: Rw about %d dB" % rw["Single"][0] in log and \
        "fp_qty: shown panel Airborne sound: Rw about %d dB" % rw["Single"][0] in log, "Rw not shown"
print("ok: the Rw text shown in the type's editor and the wall's panel")
# [FP_STRUCT_MCP] the wall's panel ends with its own materials at 20 %
got = {}
for wid, name, am in re.findall(r"fp_qty: panel (\d+) (.*?): ([^\n]*)", log):
    assert wid == walls[0], ("another wall's panel", wid)
    got[name] = [(float(q), u) for q, u in re.findall(r"([\d.]+) ([^,]+)", am)]
want = expect(0.20, walls[0])
compare(dict((k, (want[k][0], v, want[k][2], want[k][3])) for k, v in got.items()), want,
        "the wall's panel")
print("ok: the wall's panel lists its %d materials, counted for it alone: e.g. %s" % (
    len(got), "; ".join("%s %s" % (k, ", ".join("%g %s" % x for x in got[k]))
    for k in ("Plasterboard 13 mm", "Studs 48 x 148, c/c 600"))))
assert rw["Cavity"][0] >= rw["Solid"][0] and "tied" in rw["Cavity"][1], (rw["Cavity"], rw["Solid"])
print("ok: a tied cavity wall %d dB, its solid equivalent %d" % (rw["Cavity"][0], rw["Solid"][0]))
s, dbl = rw["Single"], rw["Double"]
assert 33 <= s[0] <= 45 and "on shared studs" in s[1] and "with an absorber" in s[1], s
assert 52 <= dbl[0] <= 68 and "decoupled" in dbl[1] and dbl[0] >= s[0] + 10, dbl
print("ok: Rw: a 13 mm plasterboard leaf %d dB, 150 mm concrete %d, the single stud wall %d (%s), "
      "the double stud wall %d" % (pb, conc, s[0], s[1], dbl[0]))
PY
echo "PASS: material quantities by layer, waste, studs, the incomplete line, selection, CSV; Rw by Sharp's method; OSB"
