#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-29)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_ELECTRICAL] (14) Existing parts in a renovation (fp_elec existcase):
# circuit 1 in conduit, its board run's conduit and N, L1 there, PE not;
# O1-O2 in an existing conduit through the floor, which has no cavity
# (allowed; the same run without it refused); circuit 2 a cable with N,
# L1 there and PE not (a new cable, a warning); circuit 3 a lamp and its
# switch, both runs all there, the switch box marked existing by its
# panel's check. Asserted: the listing (CSV, which the To buy page shows)
# against a hand count; the runs' labels ("N L1 +PE"); the View panel's
# Existing show, grey and hide (the boxes and runs drawn, the grey ones);
# then a control change (SW1 linked to O2, which takes letter A, the lamp's
# S(A) now S(B)): the stale mark warned; the run's panel's check saved,
# the stale name dropped; export and import the same marks.
#   apps/floorplanner/electrical_exist_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_exist; t=$CHECK_TMP
trap check_cleanup EXIT
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
C
	for w in "0 0 6000 0" "0 0 0 4000" "6000 0 6000 4000" "0 4000 6000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec existcase
wait_log 10000 fp elec: existcase
sync 5000
event fp_elec try exist_floor
wait_log 5000 fp elec: try exist_floor
event fp_elec view 3000 2000 5000 select
frames 5
event fp_elec pick SW3
frames 5
click Button "Exists (not bought)"
sync 5000
event fp_elec viewset el_labels 255
wait_log 5000 fp elec: viewset el_labels 255
# (every run's full label, board runs whole: [FP_BOARD_RUN_CUT],
# [FP_CIRCUIT_LABELS]; the import keeps the viewer's settings)
event fp_elec viewset el_cut 0
wait_log 5000 fp elec: viewset el_cut 0
event fp_elec viewset el_one_size 0
wait_log 5000 fp elec: viewset el_one_size 0
sync 5000
event fp_elec view 3000 2000 5000 select
frames 5
event fp_elec list
wait_log_any 5000 fp elec: listing
event fp_elec exists a
screenshot $t/grey.png
event fp_elec viewset el_exist 0
wait_log 5000 fp elec: viewset el_exist 0
sync 5000
frames 3
event fp_elec exists show
event fp_elec viewset el_exist 2
wait_log 5000 fp elec: viewset el_exist 2
sync 5000
frames 3
event fp_elec exists hide
screenshot $t/hide.png
event fp_elec viewset el_exist 1
wait_log 5000 fp elec: viewset el_exist 1
sync 5000
event fp_elec existlink
wait_log 5000 fp elec: existlink
sync 5000
event fp_elec exists b
event fp_elec pickrun SW3 Lamp
frames 5
screenshot $t/panel.png
click Button "S(B)"
sync 5000
frames 3
event fp_elec exists c
event fp_elec export
wait_log 10000 Exported to
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=exist timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
mkdir -p "$t/u2/exports"
cp "$t/u/exports/exist.fpplan" "$t/u2/exports/" || fail "no export ($t/f.log)"
cat > "$t/cmds2" <<C
wait_log 60000 Plans:
frames 10
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "exist.fpplan"
frames 5
click Button "Import"
wait_log 60000 Entered the plan
sync 5000
event fp_elec viewset el_labels 255
wait_log 5000 fp elec: viewset el_labels 255
sync 5000
event fp_elec view 3000 2000 5000 select
frames 5
event fp_elec exists imported
quit
C
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c2" -D "$t/u2" -a app/floorplanner/play -c @"$t/cmds2" > "$t/f2.log" 2>&1 ||
	fail "the import ($t/f2.log: $(grep -a "Command sequence failed" "$t/f2.log" | tail -1))"
cat "$t/f.log" "$t/f2.log" > "$t/all.log"
python3 -I - "$t/all.log" "$t/u/exports/exist-electrical.csv" <<'PY' || fail "the existing parts ($t/f.log, $t/f2.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
csv = open(sys.argv[2]).read().splitlines()
assert "fp elec: existcase done" in log, re.findall(r"fp elec: existcase[^\n]*", log)
# Without its existing conduit the floor run is refused (no cavity)
assert re.search(r"fp elec: try exist_floor: The floor has no installable cavity", log), \
	re.findall(r"fp elec: try exist_floor[^\n]*", log)
def got(tag):
	return re.findall(r"fp elec exists " + tag + r": ([^\n]*)", log)
# **By hand.** The board on the south wall at x 1000 (its face z 50, h
# 1500), SW1 and SW3 there at x 2000 and 5000 (h 1050), O1 on the west
# wall at z 2000 (face x 50), O2 on the north at x 1000 (face z 3950), O3
# on the east at z 2000 (face x 5950), outlets at h 300; J1 and the lamp
# on the ceiling at (1000, 2000) and (5000, 2500). In the ceiling's
# cavity at 2600: the plan length and each wall box's drop to 2600; O1-O2
# in the floor, each box's drop to 0.
#   Main board-J1 1950 + 1100 = 3050; J1-O1 950 + 2300 = 3250; O1-O2
#   sqrt(950^2 + 1950^2) = 2169.10 + 600 = 2769.10; J1-SW1 sqrt(1000^2 +
#   1950^2) = 2191.46 + 1550 = 3741.46; Main board-O3 sqrt(4950^2 +
#   1950^2) = 5320.24 + 3400 = 8720.24; Main board-SW3 4000 + 2650 = 6650;
#   SW3-Lamp 2450 + 1550 = 4000.
# Conductors: circuits 1 and 2 PE N L1 to their outlets, SW1 nothing (no
# link yet); circuit 3 PE N L1 to SW3, PE N S(A) on to the lamp.
# **The listing**, (length + 2 x 300 slack) x 1.1 a wire or cable,
# length x 1.1 a conduit, whole metres up:
#   ML (circuit 1, in conduit), only the wires not there: Main board-J1
#   PE alone (3650 x 1.1 = 4015), J1-O1 and O1-O2 all three (4235 and
#   3706.01 each): yellow-green 11956.01 -> 12, blue and brown 7941.01
#   -> 8.
#   Conduit 16 mm (3 x 1.5 mm2 and none fit the plan's smallest): J1-O1
#   3575 and J1-SW1 4115.61 (an empty run's, as before) = 7690.61 -> 8;
#   Main board-J1's and O1-O2's there already.
#   Circuit 2: PE missing from an MMJ: a new one whole, 9320.24 x 1.1 =
#   10252.27 -> 11 m. Circuit 3: all there: nothing.
#   Boxes: J1, O1-O3, SW1 and the lamp's; SW3 there already: no box and
#   no insert for it.
want_csv = """kind,item,quantity,unit,notes
Board,"Main board, main fuse 25 A",1,pcs,"circuits 1, 2, 3"
Box,"Ceiling box, flush",1,pcs,circuit 3
Box,"Junction box, flush",1,pcs,circuit 1
Box,"Outlet box, flush",3,pcs,"circuits 1, 2"
Box,"Switch box, flush",1,pcs,circuit 1
Outlet,Schuko x1,3,pcs,"circuits 1, 2"
Switch,single 1-way,1,pcs,circuit 1
Cable,MMJ 3x1.5S,11,m,circuit 2
ML wire,ML 1.5 mm2 blue,8,m,circuit 1
ML wire,ML 1.5 mm2 brown,8,m,circuit 1
ML wire,ML 1.5 mm2 yellow-green,12,m,circuit 1
Conduit,16 mm,8,m,circuit 1""".splitlines()
for a, b in zip(csv + [""] * len(want_csv), want_csv + [""] * len(csv)):
	if a != b:
		print("csv got:  " + a + "\ncsv want: " + b)
assert csv == want_csv
# The runs: their marks, labels (the ones there first, a new one "+"),
# all there ("existing": grey); the warnings
stale = "warning exist_stale: Run SW3 - Lamp (circuit 3): marked existing S(A) no longer derived"
o3 = "warning exist_cable: Run Main board - O3 (circuit 2): existing cable lacks PE: replaced"
a = ["run J1-O1: exist '' conduit 0 | PE N L1",
	"run J1-SW1: exist '' conduit 0 | -",
	"run Main board-J1: exist 'N,L1' conduit 1 | N L1 +PE",
	"run Main board-O3: exist 'N,L1' conduit 0 | N L1 +PE",
	"run Main board-SW3: exist 'PE,N,L1' conduit 0 | PE N L1 | existing",
	"run O1-O2: exist '' conduit 1 | PE N L1",
	"run SW3-Lamp: exist 'PE,N,S(A)' conduit 0 | PE N S(A) | existing",
	"box SW3: existing", o3, "warning gang_nothing: SW1: controls nothing"]
# Drawn: 8 boxes (SW3 grey), 7 runs (the two of circuit 3 grey), two
# labels with a "+"; shown: none grey; hidden: SW3 and those two runs not
# drawn
def drawn(tag):
	return got(tag)[-1]
want = {"a": (a, "drawn 1: boxes 8 grey 1, runs 7 grey 2, labels with + 2")}
want["show"] = (a, "drawn 0: boxes 8 grey 0, runs 7 grey 0, labels with + 2")
want["hide"] = (a, "drawn 2: boxes 7 grey 0, runs 5 grey 0, labels with + 2")
# (b) SW1 linked to O2: its group A (circuit 1's first), the lamp's B.
# Circuit 1: L1 on to SW1 as its feed, S(A) from SW1 by J1 and O1 to O2.
# The lamp's run marked PE, N, S(A): S(A) stale, S(B) new, the cable
# replaced
b = ["run J1-O1: exist '' conduit 0 | PE N L1 S(A)",
	"run J1-SW1: exist '' conduit 0 | L1 S(A)",
	"run Main board-J1: exist 'N,L1' conduit 1 | N L1 +PE",
	"run Main board-O3: exist 'N,L1' conduit 0 | N L1 +PE",
	"run Main board-SW3: exist 'PE,N,L1' conduit 0 | PE N L1 | existing",
	"run O1-O2: exist '' conduit 1 | PE N S(A)",
	"run SW3-Lamp: exist 'PE,N,S(A)' conduit 0 | PE N +S(B)",
	"box SW3: existing", stale, o3,
	"warning exist_cable: Run SW3 - Lamp (circuit 3): existing cable lacks S(B): replaced"]
want["b"] = (b, "drawn 1: boxes 8 grey 1, runs 7 grey 1, labels with + 3")
# (c) S(B) ticked in the run's panel: PE, N, S(B) saved, S(A) gone
c = [l for l in b if not l.startswith("run SW3-Lamp") and "SW3 - Lamp" not in l] + \
	["run SW3-Lamp: exist 'PE,N,S(B)' conduit 0 | PE N S(B) | existing"]
want["c"] = (c, "drawn 1: boxes 8 grey 1, runs 7 grey 2, labels with + 2")
want["imported"] = want["c"]
for tag, (lines, d) in want.items():
	g = got(tag)
	assert g, ("no dump", tag)
	for x, y in zip(sorted(g[:-1]) + [""] * len(lines), sorted(lines) + [""] * len(g)):
		if x != y:
			print(tag + " got:  " + x + "\n" + tag + " want: " + y)
	assert sorted(g[:-1]) == sorted(lines), tag
	assert drawn(tag) == d, (tag, drawn(tag))
print("the listing by hand; marks, labels, warnings in 3 stages; show, grey, hide; the import the same")
PY
echo "PASS: existing boxes, conduits and conductors left off the listing, grey, +PE, stale marks warned, imported the same"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/grey.png $t/hide.png $t/panel.png"; fi
