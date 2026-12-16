#!/bin/bash
# tier: full
# cost: ~30 s (2026-12-15)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/framing.lua apps/floorplanner/main/client_lua/elec_runs3d.lua apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/test/walltypes_0837.fpplan
# [FP_FRAMING_VIEW] The walls' framing. A plan saved by 0.8.37
# (test/walltypes_0837.fpplan, before the framing's fields) imported: its
# typed walls' fields 0, their studs laid out. Beside it (event fp_framing
# fixture) a 4800 x 3000 room: its south and west walls 148 mm studs at
# 600 with a 50 mm service layer inside, its east wall double framed (98
# mm studs in a 248 mm core), its north wall brick; a window 1200 wide at
# 2400 in the south wall; a ceiling type with 200 mm joists at 600; flush
# boxes on the south wall (one clear, one 70 mm deep), on a stud of the
# east wall and on the ceiling, a surface box on a south stud.
# The south wall's studs: from end A, from end B, moved 100 mm: end studs
# at the core's mitred ends, a stud either side of the window, none in it;
# the east wall's two rows staggered half the c/c, in line with the c/c;
# the brick wall none. [FP_FRAMING_ENDS] The east wall's two end studs the
# core's whole width, neither row with its own there; the south wall's
# end A inset 100 and end B -200 (from its nodes; out past it): the end
# studs and the c/c grid's start there, the battens' ends not; the wall
# panel's field clamped (insa2d.png, ends2d.png); insets leaving no room:
# no studs, said so (noroom.png); 0 again as before; the east wall's
# insets move its full-width end studs; split with both, the outer ends
# keep theirs, the inner ones 0; a T (a wall ending on a 300 mm wall's
# centre line): inset 0 as before (121 in, the T hole's wedge), 150 its end
# stud's face at the other's face exactly; a window by its free end: the end stud its
# jamb's, none in it; the old plan's insets 0. The rough openings: the
# window's and the door's side studs, header and the window's sill 10 mm
# (the definitions' install_gap, the old plan's too) off their frames; the
# window's set to 30, 20 more (win3d.png, door3d.png). Warnings: the deep
# box, the east box on a stud (none moved off it), never the surface box; the ceiling box on a joist moved
# under it, none along z; none of an unchecked box. [FP_EL_UNCHECKED_MECH]
# The deep and the on-stud box unchecked mechanical: neither framing
# warning, their others (box_circuit, gang_nothing) kept; back to 0 both
# again. Structure's plan view
# draws the studs and joists (struct2d.png); Electrical's with its View
# panel's Framing on only, the flush boxes' install outlines too
# (elec2d.png); not the floor above's box. A box moved by the movement key
# and the window moved as a drag does (the replica's at once): the outline
# and the studs follow. Log beams joisted as extra framing; a door cuts
# the bottom plate. In 3D Electrical's Show: the framing (made only when shown,
# a cuboid a member, again after an edit; framing3d.png), the finished
# install (all back), the runs and framing (no rebuild); Structure's
# Framing in 3D toggle (struct3d_off.png, struct3d.png); Floor all back. The panels: the south wall's (wallpanel.png), the room's
# (roompanel.png), a flush box's (boxpanel.png). (KEEP_TMP=1 keeps the
# shots.)
#   apps/floorplanner/framing_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_framing; t=$CHECK_TMP
trap check_cleanup EXIT
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/walltypes_0837.fpplan" "$t/u/exports/"
X=20000
set_() { # <name> <field> <value>
	echo "event fp_framing set $1 $2 $3"; echo "wait_log 5000 fp framing: set $1 $2 $3"
	echo "sync 5000"; echo "frames 3"
}
probe() { echo "event fp_framing probe $1"; }
pick() {
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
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
delay 500
click Button "Import"
wait_log 60000 Entered the plan walltypes_0837
frames 5
$(fp_mode)
wait_log 5000 Privileges:
frames 3
sync 5000
event fp_runs3d mode structure
frames 3
C
	probe old
	cat <<C
event fp_framing fixture $X
wait_log 5000 fp framing: fixture
sync 5000
event fp_struct view 2d $((X + 2400)) 1500 4500
frames 5
C
	probe s2d
	echo "screenshot $t/struct2d.png"
	# [FP_EL_UNCHECKED_MECH] the deep box and the one on a stud unchecked
	# mechanical: no framing warnings, their others kept; back to 0 as before
	set_ deep unchecked_mech 1; set_ stud unchecked_mech 1
	probe mech
	set_ deep unchecked_mech 0; set_ stud unchecked_mech 0
	probe mech0
	printf 'event fp_framing select south wall\nframes 5\nmouse_pos 1330 500\nframes 2\n'
	for i in $(seq 60); do printf 'mouse_wheel -1\nframes 1\n'; done
	# (the wall panel's Studs from: end B)
	printf '%s\nsync 5000\nframes 3\nscreenshot %s\n' "$(pick fp_frame_end "End B (its b)")" \
		"$t/wallpanel.png"
	printf 'event fp_framing select room room\nframes 5\nscreenshot %s\n' "$t/roompanel.png"
	probe endb
	set_ south frame_off 100
	probe off100
	# [FP_FRAMING_ENDS] end A in 100 (from A), end B out 200 (from B); back
	set_ south frame_end 0; set_ south frame_off 0; set_ south frame_inset_a 100
	probe insa
	set_ south frame_end 1; set_ south frame_inset_b -200
	probe insb
	# (the south wall's ends: A in 100 (insa2d.png); B out 200 by the east
	# wall's full-width end stud (ends2d.png))
	for v in "0 insa2d" "4500 ends2d"; do
		set -- $v
		printf 'event fp_struct view 2d %d 300 1200\nframes 5\nscreenshot %s\n' $((X + $1)) "$t/$2.png"
	done
	echo "event fp_struct view 2d $((X + 2400)) 1500 4500"; echo "frames 3"
	# The wall panel's end A field given 99999: clamped to leave two studs
	printf 'event fp_framing select south wall\nframes 5\nmouse_pos 1330 500\nframes 2\n'
	for i in $(seq 80); do printf 'mouse_wheel -1\nframes 1\n'; done
	printf 'click LineEdit "100"\nframes 3\nkeypress End\nkeydown shift\nkeypress Home\nkeyup shift\n'
	printf 'text 99999\nkeypress Return\nsync 5000\nframes 5\n'
	probe clamp
	# (as MCP may: no room left, the panel says so)
	set_ south frame_inset_a 4950
	echo "frames 3"; echo "screenshot $t/noroom.png"
	probe noroom
	set_ south frame_off 100; set_ south frame_inset_a 0; set_ south frame_inset_b 0
	set_ east frame_off2 600
	probe inline
	set_ stud along 1028
	probe moved
	set_ room joist_off 276
	probe joist
	set_ room joist_dir 1
	probe alongz
	set_ deep unchecked 1
	probe unchecked
	# (the ceiling's framing as log beams: its joists the same)
	echo "event fp_framing logbeams"; echo "wait_log 5000 fp framing: logbeams"
	echo "sync 5000"; echo "frames 3"
	probe logs
	cat <<C
event fp_runs3d mode electrical
frames 3
event fp_elec view $((X + 2400)) 1500 4500 select
frames 5
C
	probe e_off
	echo "event fp_elec viewset el_framing 1"; echo "wait_log 5000 fp elec: viewset el_framing 1"
	echo "sync 5000"; echo "frames 5"
	probe e_on
	echo "screenshot $t/elec2d.png"
	printf 'event fp_framing select clear ebox\nframes 5\nscreenshot %s\n' "$t/boxpanel.png"
	# Moves put into the replica at once (no listener told): the clear box
	# by the movement key, the window as a drag moves it
	echo "keypress Right"; echo "wait_log 5000 fp elec: box keyed done"; echo "frames 3"
	probe keyed
	echo "event fp_framing apply window along 2600"
	echo "wait_log 5000 fp framing: apply window along 2600"; echo "frames 3"
	probe applied
	# 3D: Electrical's Show: the framing (set in the plan view: none made)
	p3() { echo "event fp_framing probe3d $1"; echo "event fp_runs3d probe $1"; }
	view() { echo "event fp_elec viewset $1 $2"; echo "wait_log 5000 fp elec: viewset $1 $2"
		echo "sync 5000"; echo "frames 5"; }
	echo "event fp_struct view 2d $((X + 2400)) 1500 4500"; echo "frames 3"
	view el_show 2
	p3 flat
	echo "event fp_elec cam3d $((X + 6300)) 5000 -1500 -45 35"; echo "frames 5"
	p3 f3d
	echo "screenshot $t/framing3d.png"
	# (the window and the door from inside, head on: their rough openings;
	# win3d.png, door3d.png)
	echo "event fp_elec cam3d $((X + 2600)) 1500 2000 180 5"; echo "frames 5"
	echo "screenshot $t/win3d.png"
	echo "event fp_elec cam3d $((X + 1600)) 1100 1500 -90 5"; echo "frames 5"
	echo "screenshot $t/door3d.png"
	set_ south frame_off 0
	p3 edit3d
	view el_show 0
	p3 fin
	view el_show 3
	p3 both
	echo "event fp_runs3d mode structure"; echo "frames 5"
	p3 s_off
	echo "screenshot $t/struct3d_off.png"
	printf 'click Text "Framing in 3D (see-through walls)"\nwait_log 5000 fp framing: st_framing 1\nsync 5000\nframes 5\n'
	p3 s_on
	echo "screenshot $t/struct3d.png"
	echo "event fp_runs3d mode floor"; echo "frames 5"
	p3 floor
	# The east wall with both insets split: the outer ends keep theirs
	set_ east frame_inset_a 100; set_ east frame_inset_b -200
	probe eins
	printf 'event fp_framing split east\nsync 5000\nframes 3\n'
	probe split
	# The T: the stem's end A automatic, then 150 (the bar's face); its end
	# B, by a window, out 100
	printf 'event fp_framing tee\nwait_log 5000 fp framing: tee\nsync 5000\nframes 3\n'
	probe tee0
	set_ stem frame_inset_a 150
	probe tee150
	set_ stem frame_inset_b -100
	probe teeb
	# The window definition's install gap 30: the south window's rough
	# opening 20 wider all round than at 10
	set_ windef install_gap 30
	probe gap30
	echo quit
} > "$t/cmds"
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" <<'PY' || fail "the framing ($t/f.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
bad = [m.group(0)[:200] for m in re.finditer(r".*(stack traceback|attempt to |Lua error|\.lua:\d+:).*", log)]
if "fp framing: fixture  " not in log:
    bad.append("fixture: " + str(re.findall(r"fp framing: fixture[^\n]*", log)))
W, P, J, WARN, OTHER = {}, {}, {}, {}, {}
for m in re.finditer(r"fp framing wall (\w+) (\w+): frame ((?:-?\d+ ){5})depth (\S+) (\S+) "
        r"members ([^\n]*?) rows ?([^\n]*)", log):
    rows = []
    for r in m.group(7).split():
        c, mids = r.split(":")
        rows.append(([float(x) for x in c.split("/")], [int(x) for x in mids.split(",") if x]))
    W.setdefault(m.group(1), {})[m.group(2)] = dict(frame=tuple(int(x) for x in m.group(3).split()),
        depth=(m.group(4), m.group(5)), members=m.group(6), rows=rows)
# ([FP_FRAMING_ENDS] each end's automatic distance in, room left, the
# studs' outer faces along; the full-width end studs: middle along, across)
ENDS, EN = {}, {}
for m in re.finditer(r"fp framing ends (\w+) (\w+): auto (\S+) (\S+) room (\d) studs (\S+) (\S+?):"
        r"([^\n]*)", log):
    ENDS.setdefault(m.group(1), {})[m.group(2)] = [(int(a), float(c0), float(c1))
        for a, c0, c1 in re.findall(r"(-?\d+)@(-?[\d.]+)/(-?[\d.]+)", m.group(8))]
    EN.setdefault(m.group(1), {})[m.group(2)] = dict(auto=(float(m.group(3)), float(m.group(4))),
        room=m.group(5) == "1", studs=(float(m.group(6)), float(m.group(7))))
for m in re.finditer(r"fp framing probe (\w+): mode (\w+) view (\w+) el_framing (\d), 2d (\w+) "
        r"(\d+) studs (\d+) joists (\d+) boxes", log):
    P[m.group(1)] = dict(mode=m.group(2), on=m.group(5) == "true", studs=int(m.group(6)),
        joists=int(m.group(7)), boxes=int(m.group(8)))
for m in re.finditer(r"fp framing joists (\w+): dir (\d) off (-?\d+) at ([^\n]*)", log):
    J[m.group(1)] = [int(x) for x in m.group(4).split(",") if x]
OUT = dict(re.findall(r"fp framing outlines (\w+): ([^\n]*)", log))
IDS = dict((k, int(v)) for k, v in re.findall(r"(\w+)=(\d+)",
    (re.findall(r"fp framing: fixture  ([^\n]*)", log) or [""])[0]))
for tag in ("old", "s2d", "mech", "mech0", "endb", "off100", "inline", "moved", "joist", "alongz", "unchecked",
        "logs", "e_off", "e_on", "keyed", "applied", "insa", "insb", "clamp", "noroom",
        "eins", "split", "tee0", "tee150", "teeb", "gap30"):
    if tag not in P:
        bad.append("no probe " + tag)
    WARN[tag] = [(int(i), w) for i, w in re.findall(r"fp framing warn %s: (\d+) ([^\n]*)" % tag, log)]
    OTHER[tag] = sorted(re.findall(r"fp framing other %s: (\d+ \w+)" % tag, log))
if bad:
    print("\n".join(bad)); sys.exit(1)
def want(cond, what):
    if not cond:
        bad.append(what)
# The 0.8.37 plan: its typed walls' new fields 0, studs laid out
old = W.get("old", {})
want(old and all(w["frame"] == (0, 0, 0, 0, 0) for w in old.values()), "old: %s" % old)
want(any(w["rows"] and w["rows"][0][1] for w in old.values()), "old: no studs %s" % old)
s = W["s2d"]
# South: the core's row (148 mm, its A face 63 mm in from the room's) and
# the service layer's battens; the end studs at the mitred core's ends (53
# and 4741 mm along: the east wall thicker), the window 1800-3000 with a
# stud each side
core = lambda tag: W[tag]["south"]["rows"][0][1]
want(core("s2d") == [77, 677, 1277, 1766, 3034, 3677, 4277, 4717], "end A: %s" % core("s2d"))
want(core("endb") == [77, 517, 1117, 1717, 1766, 3034, 3517, 4117, 4717], "end B: %s" % core("endb"))
want(core("off100") == [77, 417, 1017, 1617, 1766, 3034, 3417, 4017, 4617, 4717],
    "end B, 100: %s" % core("off100"))
for tag in ("s2d", "endb", "off100"):
    want(not [x for x in core(tag) if 1766 < x < 3034], "%s: a stud in the window" % tag)
    want(len(W[tag]["south"]["rows"]) == 2, "%s: south rows %s" % (tag, W[tag]["south"]["rows"]))
    want("header=" in W[tag]["south"]["members"] and "sill=" in W[tag]["south"]["members"],
        "%s: header, sill %s" % (tag, W[tag]["south"]["members"]))
want(s["south"]["depth"][0] == "63", "south depth %s" % (s["south"]["depth"],))
# East: two rows, B's grid half the c/c on from A's; frame_off2 600 in line
def stagger(tag):
    a, b = W[tag]["east"]["rows"][0][1], W[tag]["east"]["rows"][1][1]
    return sorted(set(round(x - a[1]) % 600 for x in b))
want(len(s["east"]["rows"]) == 2 and stagger("s2d") == [300], "east staggered: %s" % s["east"]["rows"])
want(stagger("inline") == [0], "east in line: %s" % W["inline"]["east"]["rows"])
# [FP_FRAMING_ENDS] The double wall's end studs: two, each the core's
# whole width (its rows' outer faces), no row's own stud at either end
for tag in ("s2d", "inline"):
    rows, ends = W[tag]["east"]["rows"], ENDS[tag]["east"]
    cw = (min(r[0][0] for r in rows), max(r[0][1] for r in rows))
    mids = [x for r in rows for x in r[1]]
    want(len(ends) == 2 and all((c0, c1) == cw for a, c0, c1 in ends) and cw[1] - cw[0] == 248 and
        mids and all(ends[0][0] + 48 <= x <= ends[1][0] - 48 for x in mids),
        "%s east ends %s rows %s" % (tag, ends, rows))
want(all(ENDS["s2d"][n] == [] for n in ("south", "west", "north")), "single ends %s" % ENDS["s2d"])
# The south wall's end A 100 in from its node (its automatic end 53 in;
# studs from A, from its end stud), then end B 200 out past its node
# (studs from B); the battens keep their ends
want(EN["s2d"]["south"]["auto"] == (53.0, 59.4) and EN["insa"]["south"]["studs"] == (100.0, 4740.6),
    "south auto, inset A %s %s" % (EN["s2d"]["south"], EN["insa"]["south"]))
want(core("insa") == [124, 724, 1324, 1766, 3034, 3124, 3724, 4324, 4717], "inset A: %s" % core("insa"))
want(core("insb") == [124, 176, 776, 1376, 1766, 3034, 3176, 3776, 4376, 4976], "inset B: %s" % core("insb"))
want(EN["insb"]["south"]["studs"] == (100.0, 5000.0), "inset B studs %s" % EN["insb"]["south"])
# The panel's 99999 clamped (5000 - 96: two studs left); 4950 (as MCP may)
# none, said so
want(W["clamp"]["south"]["frame"][3] == 4904 and EN["clamp"]["south"]["studs"] == (4904.0, 5000.0) and
    EN["clamp"]["south"]["room"], "clamp %s %s" % (W["clamp"]["south"]["frame"], EN["clamp"]["south"]))
want(W["noroom"]["south"]["frame"][3] == 4950 and not EN["noroom"]["south"]["room"] and
    W["noroom"]["south"]["rows"][0][1] == [] and "stud=" not in W["noroom"]["south"]["members"],
    "no room %s %s" % (W["noroom"]["south"], EN["noroom"]["south"]))
# The double wall's insets (100 in, 200 out) move its full-width end studs
e, cw = ENDS["eins"]["east"], ENDS["s2d"]["east"][0][1:]
want([x[0] for x in e] == [124, 3176] and all(x[1:] == cw for x in e), "east insets %s" % e)
# The T: the stem's automatic end A 121 from its node (the core's faces
# where the outline's T hole wedge ends, as before); inset 150 puts its end
# stud's outer face at the 300 mm bar's face exactly; end B automatic at
# its node, the window 1350-1950 by it: its
# jamb stud the end stud; out 100: a jamb and an end stud; none in it
st = lambda tag: W[tag]["stem"]["rows"][0][1]
want(EN["tee0"]["stem"]["auto"] == (121.0, 0.0) and EN["tee0"]["stem"]["studs"] == (121.0, 2000.0) and
    EN["tee150"]["stem"]["studs"] == (150.0, 2000.0) and W["tee150"]["stem"]["frame"][3:] == (150, 0),
    "tee %s %s" % (EN["tee0"]["stem"], EN["tee150"]["stem"]))
want(st("tee0") == [145, 745, 1316, 1976] and st("tee150") == [174, 774, 1316, 1976], "tee studs %s %s" % (st("tee0"), st("tee150")))
want(st("teeb") == [174, 774, 1316, 1984, 2076] and EN["teeb"]["stem"]["studs"] == (150.0, 2100.0),
    "tee end B out %s %s" % (st("teeb"), EN["teeb"]["stem"]))
for tag in ("tee0", "tee150", "teeb"):
    want(not [x for x in st(tag) if 1350 - 24 < x < 1950 + 24], "%s: a stud in the window" % tag)
want(W["insb"]["south"]["frame"] == (1, 0, 0, 100, -200), "insb frame %s" % (W["insb"]["south"]["frame"],))
bt = lambda tag: (lambda m: (m[0], m[-1]))(W[tag]["south"]["rows"][1][1])
want(bt("insb") == bt("s2d"), "battens' ends moved %s" % W["insb"]["south"]["rows"])
want(core("inline") == core("off100"), "insets back: %s" % core("inline"))
# Split: the first half keeps end A's inset, the second end B's, the new
# inner ends 0
sp = W["split"]
want("fp framing: split true" in log and sp["east"]["frame"][3:] == (100, 0) and
    [n for n, w in sp.items() if n.startswith("w") and w["frame"][3:] == (0, -200)],
    "split %s" % dict((n, w["frame"]) for n, w in sp.items()))
want(s["north"]["rows"] == [] and s["north"]["members"] == "", "brick: %s" % s["north"])
# The warnings: the deep box and the east one on a stud; moved off it,
# none; the ceiling one under a joist, none along z; unchecked none
has = lambda tag, sub: [w for i, w in WARN[tag] if sub in w]
want(sorted(i for i, w in WARN["s2d"]) == sorted([IDS["deep"], IDS["stud"]]), "s2d ids %s %s" % (WARN["s2d"], IDS))
want(len(WARN["s2d"]) == 2 and has("s2d", "70 mm deep, the cavity behind its face 63 mm") and
    has("s2d", "hole is on a stud of wall"), "s2d warnings %s" % WARN["s2d"])
# (unchecked mechanical: none of the two, their other warnings the same)
want(WARN["mech"] == [] and sorted(WARN["mech0"]) == sorted(WARN["s2d"]), "mech %s %s" % (WARN["mech"], WARN["mech0"]))
want(OTHER["s2d"] and OTHER["mech"] == OTHER["mech0"] == OTHER["s2d"], "mech others %s %s %s" % (OTHER["s2d"], OTHER["mech"], OTHER["mech0"]))
want(len(WARN["moved"]) == 1 and has("moved", "70 mm deep"), "moved %s" % WARN["moved"])
want(J["moved"] == [24, 624, 1224, 1824, 2424] and J["joist"] == [300, 900, 1500, 2100, 2700],
    "joists %s %s" % (J["moved"], J["joist"]))
want(len(WARN["joist"]) == 2 and has("joist", "hole is on a joist of the ceiling"), "joist %s" % WARN["joist"])
want(J["alongz"][:3] == [300, 900, 1500] and len(J["alongz"]) == 8 and len(WARN["alongz"]) == 1,
    "along z %s %s" % (J["alongz"], WARN["alongz"]))
want(WARN["unchecked"] == [], "unchecked %s" % WARN["unchecked"])
want("surf" in IDS and not [w for t_ in WARN for i, w in WARN[t_] if i == IDS["surf"]],
    "a surface box warned")
want(re.search(r"fp framing: logbeams *\n", log) and J["logs"] == J["unchecked"],
    "log beams' joists %s" % J["logs"])
# A door's opening cuts the bottom plate: the west wall's core three
want("plate=3" in s["west"]["members"], "west plates %s" % s["west"]["members"])
# The key-moved box's outline moved along its wall; the applied window's
# studs either side of it moved (2000-3200)
pt = lambda tag, k: [float(v) for v in dict(x.split("=") for x in OUT[tag].split())[k].split(",")]
a, b = pt("e_on", "clear"), pt("keyed", "clear")
want(b[0] > a[0] + 1 and abs(b[1] - a[1]) < 1, "keyed outline %s -> %s" % (a, b))
want(1966 in core("applied") and 3234 in core("applied") and
    not [x for x in core("applied") if 1966 < x < 3234], "applied window: %s" % core("applied"))
# The rough openings: the frame (its w x h) and the definition's
# install_gap round it, 10 by default (the old plan's too). The south
# window's frame 1800-3000 along, 900-2100 up: side studs' inner faces at
# 1790 and 3010, the header's underside at 2110, the sill's top at 890;
# the west door's frame 1050-1950 from the floor up to 2100: its side
# studs' inner faces 1040 and 1960, the header at 2110, the bottom plate
# cut 1040-1960; the window's gap 30 (moved to 2000-3200 by then): all 20
# further out
OPS = {}
for m in re.finditer(r"fp framing opens (\w+) (\w+): ([^\n]*)", log):
    OPS.setdefault(m.group(1), {})[m.group(2)] = [(k, float(a0), float(a1), float(y0), float(y1))
        for k, a0, a1, y0, y1 in re.findall(r"(\w+)@(\S+?)/(\S+?)/(\S+?)/(\S+)", m.group(3))]
so, wo = OPS["s2d"]["south"], OPS["s2d"]["west"]
GAPS = dict((t, re.findall(r"=(\S+)", g)) for t, g in re.findall(r"fp framing gaps (\w+): ([^\n]*)", log))
want(GAPS["old"] and set(GAPS["old"]) == {"10"} and set(GAPS["s2d"]) == {"10"} and "30" in GAPS["gap30"],
    "gaps %s" % GAPS)
want(core("s2d")[3] + 24 == 1790 and core("s2d")[4] - 24 == 3010, "window side studs %s" % core("s2d"))
want([x for x in so if x[0] == "header"] == [("header", 1790.0, 3010.0, 2110.0, 2260.0)] and
    [x for x in so if x[0] == "sill"] == [("sill", 1790.0, 3010.0, 842.0, 890.0)], "window rough %s" % so)
wc = W["s2d"]["west"]["rows"][0][1]
want(1016 in wc and 1984 in wc and not [x for x in wc if 1016 < x < 1984], "door side studs %s" % wc)
bp = sorted((x[1], x[2]) for x in wo if x[0] == "plate" and x[3] < 100)
want([x for x in wo if x[0] == "header"] == [("header", 1040.0, 1960.0, 2110.0, 2260.0)] and
    len(bp) == 2 and bp[0][1] == 1040.0 and bp[1][0] == 1960.0, "door rough %s" % wo)
g10, g30 = W["split"]["south"]["rows"][0][1], W["gap30"]["south"]["rows"][0][1]
o10, o30 = OPS["split"]["south"], OPS["gap30"]["south"]
hs = lambda o: [x[1:] for x in o if x[0] in ("header", "sill")]
want(1966 in g10 and 3234 in g10 and 1946 in g30 and 3254 in g30 and
    hs(o10) == [(1990.0, 3210.0, 2110.0, 2260.0), (1990.0, 3210.0, 842.0, 890.0)] and
    hs(o30) == [(1970.0, 3230.0, 2130.0, 2280.0), (1970.0, 3230.0, 822.0, 870.0)],
    "gap 30: %s %s %s %s" % (g10, g30, o10, o30))
# The plan views: Structure's always, Electrical's with Framing on, with
# the four flush boxes' outlines (not the floor above's)
p, e0, e1 = P["s2d"], P["e_off"], P["e_on"]
want(p["mode"] == "structure" and p["on"] and p["studs"] > 20 and p["joists"] == 5 and p["boxes"] == 0,
    "structure 2d %s" % p)
want(e0["mode"] == "electrical" and not e0["on"], "electrical off %s" % e0)
want(e1["on"] and e1["studs"] == P["unchecked"]["studs"] and e1["joists"] == 8 and e1["boxes"] == 4,
    "electrical on %s" % e1)
# 3D: made only when shown, a cuboid a member, again after an edit; the
# finished install all back, the runs and framing with no rebuild;
# Structure's toggle; Floor all back
Q, R = {}, {}
for m in re.finditer(r"fp framing probe3d (\w+): mode (\w+) view (\w+) el_show (\d) st_framing (\d), "
        r"builds (\d+), cuboids (\d+) of (\d+) members, nodes (\d+) on", log):
    Q[m.group(1)] = dict(mode=m.group(2), view=m.group(3), builds=int(m.group(6)),
        cuboids=int(m.group(7)), members=int(m.group(8)), on=int(m.group(9)))
for m in re.finditer(r"fp runs3d probe (\w+): on (\w+) show (\d+) view (\w+), builds (\d+), .*?"
        r"see-through (\d+), palette (\d+), objects (\d+)/(\d+) on", log):
    R[m.group(1)] = dict(on=m.group(2) == "true", builds=int(m.group(5)), see=int(m.group(6)))
for k in ("flat", "f3d", "edit3d", "fin", "both", "s_off", "s_on", "floor"):
    if k not in Q or k not in R:
        bad.append("no 3d probe " + k)
if not bad:
    want(Q["flat"]["builds"] == 0 and Q["flat"]["on"] == 0, "3d flat %s" % Q["flat"])
    q = Q["f3d"]
    want(q["view"] == "3d" and q["builds"] == 1 and q["cuboids"] == q["members"] > 60 and q["on"] >= 1,
        "3d framing %s" % q)
    # ([FP_ELEC_RUNS_3D_ROUTE] the flush boxes' mounting boxes made with
    # the framing alone, again after its edit (as many times as it builds
    # the plan); the tubes with both)
    want(R["f3d"]["on"] and R["f3d"]["see"] > 0 and R["f3d"]["builds"] == 1, "3d see-through %s" % R["f3d"])
    want(Q["edit3d"]["builds"] == 2 and Q["edit3d"]["cuboids"] == Q["edit3d"]["members"], "3d edit %s" % Q["edit3d"])
    want(Q["fin"]["on"] == 0 and not R["fin"]["on"] and R["fin"]["see"] == 0, "3d finished %s %s" % (Q["fin"], R["fin"]))
    want(Q["both"]["on"] >= 1 and Q["both"]["builds"] == 2 and R["both"]["see"] > 0 and R["both"]["builds"] > R["fin"]["builds"],
        "3d both %s %s" % (Q["both"], R["both"]))
    want(Q["s_off"]["mode"] == "structure" and Q["s_off"]["on"] == 0 and R["s_off"]["see"] == 0,
        "structure off %s %s" % (Q["s_off"], R["s_off"]))
    want(Q["s_on"]["on"] >= 1 and Q["s_on"]["builds"] == 2 and R["s_on"]["see"] > 0, "structure on %s %s" % (Q["s_on"], R["s_on"]))
    # ([FP_ELEC_RUNS_3D_ROUTE] the flush boxes' mounting boxes in Structure's
    # framing too)
    mn = dict(re.findall(r"fp runs3d mounts (\w+): (\d+):", log))
    want(int(mn.get("s_on", 0)) >= 1 and int(mn.get("both", 0)) >= 1, "mounting boxes %s" % mn)
    want(Q["floor"]["on"] == 0 and R["floor"]["see"] == 0, "floor %s %s" % (Q["floor"], R["floor"]))
if bad:
    print("\n".join(bad)); sys.exit(1)
print("ok: the framing", P["s2d"], P["e_on"])
PY
echo "PASS: the framing: studs from either end and offset, either side of a window and none in it, double framing staggered, none in brick; boxes on a stud, too deep and on a joist warned; drawn in Structure's and Electrical's plan views; in 3D only when shown, a cuboid a member"
if [ -n "${KEEP_TMP:-}" ]; then
	echo "shots: $t/insa2d.png $t/ends2d.png $t/noroom.png $t/struct2d.png $t/elec2d.png $t/wallpanel.png $t/roompanel.png $t/boxpanel.png"
	echo "  $t/win3d.png $t/door3d.png $t/framing3d.png $t/struct3d_off.png $t/struct3d.png"
fi
