#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-28)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_ELECTRICAL] (13) The warnings, on electrical_check.sh's case (none)
# with one of each kind added (fp_elec warncase): the exact list, the
# count on the toolbar's Circuits button and the Warnings page's, the
# markers drawn in the plan; a click on a box's line selecting it and
# moving the plan to it, on a run's selecting it, on a circuit's opening
# its page; the run's section and a run to the lone box fixing theirs; the
# View panel's Warnings off drawing no markers. A 3-phase outlet's
# conductors and cable on a 3-phase circuit, its warning on a 1-phase one,
# a switch's on it; a wall lamp box's conductors; a 3-phase box one
# socket (the server's); the listing's rows, the tooltips and the legend
# of them ([FP_SYMBOLS_LAMPS_3PH]). Shots of the markers and
# of the page (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_warn_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_warn; t=$CHECK_TMP
trap check_cleanup EXIT
section="Run SJ - Outlet S (circuit 3): 1.5 mm2 is too small for a 16 A fuse (10 A at most)"
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
C
	for w in "0 0 9000 0" "0 0 0 7000" "6000 0 6000 7000" "9000 0 9000 4000" \
			"0 7000 6000 7000" "0 4000 9000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec case
wait_log 10000 fp elec: case
sync 5000
event fp_elec view 4500 3500 9000 select
frames 5
event fp_elec warnings case
event fp_elec warncase
wait_log 10000 fp elec: warncase
sync 5000
frames 5
event fp_elec warnings made
screenshot $t/markers.png
event fp_elec view 7500 2000 3000 select
frames 5
click Button "Lists (10)"
frames 5
click Button "Warnings (10)"
frames 5
screenshot $t/page.png
click Button "Lone: on no circuit"
frames 5
event fp_elec sel lone
event fp_elec warnings lone
click Button "$section"
frames 5
event fp_elec sel section
event fp_elec runset section 0
wait_log 5000 fp elec: runset section 0
sync 5000
event fp_elec try lone_run
wait_log 5000 fp elec: try lone_run
sync 5000
frames 5
event fp_elec warnings fixed
click Button "Warnings (8)"
frames 3
click Button "Circuit 5: no runs"
frames 3
event fp_elec warnings circuit
click Button "View"
event fp_elec view 4500 3500 9000 select
frames 5
click Button "Warnings"
wait_log 5000 fp elec: view el_warn 0
sync 5000
frames 5
event fp_elec warnings off
screenshot $t/off.png
event fp_elec phase3case
wait_log 10000 fp elec: phase3case
sync 5000
event fp_elec dump phase3
event fp_elec warnings phase3
event fp_elec boxset Power 1 count 3
wait_log 5000 fp elec: boxset Power 1 count 3
event fp_elec boxset Desk 2 outlet 2
wait_log 5000 fp elec: boxset Desk 2 outlet 2
event fp_elec viewset el_labels 255
wait_log 5000 fp elec: viewset el_labels 255
event fp_elec lampinfo phase3
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=elec timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$section" <<'PY' || fail "the warnings ($t/f.log)"
import sys, re
log, section = open(sys.argv[1], errors="replace").read(), sys.argv[2]
# Each tag's warnings, and its summary: (count, markers, page, circuit, at)
def warnings(tag):
	lines = re.findall(r"fp elec warnings " + tag + r": ([^\n]*)", log)
	assert lines, ("no warnings logged", tag)
	m = re.match(r"(\d+), markers (\d+), page (\w+), circuit (\w+), at (-?\d+ -?\d+)$", lines[-1])
	assert m, lines[-1]
	return lines[:-1], m.groups()
def sel(tag):
	m = re.search(r"fp elec sel " + tag + r": ([^\n]*)", log)
	return m and m.group(1)
# The case has none; the warnings' case one of each, in the kinds' order
got, s = warnings("case")
assert got == [] and s[:3] == ("0", "0", "nil"), (got, s)
want = ["circuit_runs: Circuit 5: no runs",
	"circuit_board: Circuit 6: no run reaches the board",
	"box_circuit: Lone: on no circuit",
	"box_circuit: SW X: on no circuit",
	"data_power: Data 3: a data outlet on power circuit 3",
	"gang_nothing: SW K: gang 2 controls nothing",
	"switch_circuit: SW X: not on circuit 3, which its loads (Outlet S) are on",
	"switch_other: SW Y: on circuit 2, its loads (Outlet S) on circuit 3",
	"run_board: Run Iso A - Iso B (circuit 6): not connected to the board",
	"section: " + section]
got, s = warnings("made")
for a, b in zip(got + [""] * len(want), want + [""] * len(got)):
	if a != b:
		print("got:  " + a + "\nwant: " + b)
assert got == want
# A marker a box or run: Lone, SW X, SW K, SW Y, Data 3, the two runs
assert s[:3] == ("10", "7", "nil"), s
# Lone's line: selected, the plan moved there from (7500, 2000)
assert sel("lone") == "Lone height 0", sel("lone")
s = warnings("lone")[1]
assert s[:3] == ("10", "7", "warnings") and s[4] == "1500 4800", s
# The run's line: selected, the plan moved to its middle, (3000, 5500) to
# (5950, 5500), 2975 off Lone's; its section and the lone box's run fixed
# theirs
assert sel("section") == "run SJ-Outlet S", sel("section")
got, s = warnings("fixed")
assert got == [w for w in want if "Lone" not in w and section not in w], got
assert s[:3] == ("8", "5", "warnings") and s[4] == "4475 5500", s
# The circuit's line opens its page
s = warnings("circuit")[1]
assert s[:4] == ("8", "5", "circuits", "5"), s
# The View panel's Warnings off (its View tab, [FP_ELEC_TABS]): no markers
s = warnings("off")[1]
assert s[:3] == ("8", "0", "view"), s
print("%d warnings as listed by hand; the button's count; the lines' clicks; fixed ones gone; no markers with the toggle off" % len(want))
# [FP_SYMBOLS_LAMPS_3PH] A 3-phase outlet on a 3-phase 2.5 mm2 circuit
# from the board: its five conductors, one MMJ 5x2.5; on 1-phase circuit
# 3 (PE N L1) its warning, after the data outlet's, and SW S's, which
# switches it; no other new one
runs = dict(re.findall(r"fp elec phase3: run ([^:]+): ([^\n]*)", log))
r = runs["Main board-Power 1"].split(" | ")
assert r[0] == "PE, N, L1, L2, L3" and r[1] == "MMJ 5x2.5S" and r[2] == "2.5 mm2", r
got = warnings("phase3")[0]
assert got == [w for w in want if "Lone" not in w and section not in w][:4] + [
	"phase3: Power 2: a 3-phase outlet on circuit 3, which has no L2, L3",
	"phase3: SW S: switches 3-phase outlet Power 2, one switched live only"] + [
	w for w in want if "Lone" not in w and section not in w][4:], got
# The wall lamp box: switched by SW S on circuit 3, as a lamp's ceiling
# box; one socket a 3-phase box (a Schuko x2 made one refused)
r = runs["SJ-Wall L"].split(" | ")
assert r[:2] == ["PE, N, L1 switched (group 'Desk 1 + Desk 2 + Power 2 + Wall L')",
	"ML 2.5 mm2 x3"], r
for a in ("Power 1 count 3", "Desk 2 outlet 2"):
	assert re.search(r"fp elec: boxset %s: A 3-phase outlet box has one socket" % a, log), a
lamp = re.findall(r"fp elec lamp phase3: ([^\n]*)", log)
print("\n".join(lamp))
for w in ("buy Box: Wall lamp box, flush: 1 pcs", "buy Outlet: 3-phase x1: 2 pcs",
		"tip Wall L: lamp at a wall box 'Wall L', flush",
		"legend lamp point (kruunuvalopiste)", "legend wall lamp point (seinävalopiste)",
		"legend 3-phase outlet (5-pin)"):
	assert w in lamp, (w, lamp)
assert any(l.startswith("tip Power 1: 3-phase outlet (5-pin)") for l in lamp), lamp
assert lamp[-1] == "end" and not any("3-phase outlet (5-pin) x" in l for l in lamp), lamp
PY
echo "PASS: the electrical warnings: the list, the count, the page's clicks, the markers and their toggle, a 3-phase outlet's, a wall lamp box's"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/markers.png $t/page.png $t/off.png"; fi
