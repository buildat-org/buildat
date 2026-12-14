#!/bin/bash
# tier: full
# cost: ~30 s (2026-12-02)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_DATA_THROUGH] Data circuits through junction boxes: two, each RJ45 ->
# JA -> JB -> RJ45, sharing JA-JB in conduit, and a power run to JA.
# Asserted: accepted; JA-JB drawn as twins; the listing's conduit counts
# JA-JB once, its CAT5E every run; JA warned of power and data in one
# box, nothing else. Refused: a branch at JB, a run R2-R4 on circuit 1
# (four RJ45 ends), JA made an RJ45 outlet (a middle box not a junction
# box). With circuit 1's JB-R3 and circuit 2's JA-JB taken away, warned:
# the open ends and circuit 2 in two pieces. Last, one edit moving a
# grouped object and making a data circuit's end box a ceiling box is
# refused, and the group is still on the server (an edit of it accepted).
# [FP_EL_UNCHECKED] The Run tool's JA-JC on circuit 1 (a branch at JA)
# refused, then with Unchecked ticked drawn: no warning changes, setting
# it checked by its panel's checkbox refused. An unchecked R2-R4 on
# circuit 1, apart from its chain: no warning (not "in 2 pieces"). An
# unchecked power run R1-R2 through the floor's
# closed cavity: accepted, no warnings; checked refused, rerouted on the
# ceiling it is accepted and warns (off the board, data outlets on
# power), unchecked again it does not. JA unchecked: its warnings gone,
# made an RJ45 outlet accepted, checked again refused.
# Shots of the plan view before and after, the Run tool's options, the
# run's panel, JA's (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_data_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_data; t=$CHECK_TMP
trap check_cleanup EXIT
click_at() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"
	echo "frames 2"; echo "mouse_up left"; echo "frames 3"
}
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
event fp_elec datacase
wait_log 10000 fp elec: datacase
sync 5000
event fp_elec view 3000 2000 4500 select
frames 10
event fp_elec dump case
event fp_elec twins case
event fp_elec warnings case
screenshot $t/plan.png
event fp_elec list
wait_log_any 5000 fp elec: listing
event fp_elec try data_branch
wait_log 5000 fp elec: try data_branch
event fp_elec try data_ends
wait_log 5000 fp elec: try data_ends
event fp_elec try data_role
wait_log 5000 fp elec: try data_role
event fp_elec try data_open
wait_log 5000 fp elec: try data_open
sync 5000
frames 5
event fp_elec warnings open
screenshot $t/open.png
event fp_elec try data_group
wait_log 5000 fp elec: try data_group after
sync 5000
event fp_elec warnings before
event fp_elec view 3000 2000 4500 erun 1
frames 5
C
	# [FP_EL_UNCHECKED] The Run tool, circuit 1: JA (500 450) to JC (800
	# 650), a branch at JA: refused; ticked Unchecked, drawn
	# (any: the answer may come before the wait starts)
	click_at 500 450; click_at 800 650; echo "wait_log_any 5000 fp elec: run drawn"
	echo 'click Button "Unchecked*"'; echo "frames 3"; echo "screenshot $t/tool.png"
	click_at 500 450; click_at 800 650; echo "wait_log_any 5000 fp elec: run drawn done"
	cat <<C
sync 5000
frames 5
screenshot $t/run.png
event fp_elec warnings tooled
click Button "Unchecked*"
frames 2
sync 5000
frames 3
event fp_elec try unchecked_apart
wait_log 5000 fp elec: try unchecked_apart
sync 5000
event fp_elec warnings apart
event fp_elec try unchecked_power
wait_log 5000 fp elec: try unchecked_power
sync 5000
event fp_elec warnings upower
event fp_elec pickrun R1 R2
event fp_elec runset unchecked 0
wait_log 5000 fp elec: runset unchecked 0
event fp_elec runset route 2
wait_log 5000 fp elec: runset route 2
event fp_elec runset unchecked 0
wait_log 5000 fp elec: runset unchecked 0
sync 5000
event fp_elec warnings upower0
event fp_elec runset unchecked 1
wait_log 5000 fp elec: runset unchecked 1
sync 5000
event fp_elec warnings upower1
event fp_elec boxset JA unchecked 1
wait_log 5000 fp elec: boxset JA unchecked 1
sync 5000
event fp_elec warnings ubox
event fp_elec try data_role
wait_log 5000 fp elec: try data_role
event fp_elec boxset JA unchecked 0
wait_log 5000 fp elec: boxset JA unchecked 0
event fp_elec pick JA
frames 5
screenshot $t/box.png
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=data timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t/u/exports/data-electrical.csv" <<'PY' || fail "the data circuits ($t/f.log)"
import sys, re, math, csv
log = open(sys.argv[1], errors="replace").read()
assert "fp elec: datacase done" in log, re.findall(r"fp elec: datacase.*", log)
# JA-JB the two circuits' twins
twins = re.findall(r"fp elec twins case: (\S+ c\d) \| twins ([^|]*)\|", log)
assert ("JA-JB c1", "JA-JB c1, JB-JA c2 ") in twins, twins
# [FP_TICK_N_PE] A data cable's ticks plain ("/" each: no dot, no bar)
marks = dict(re.findall(r"fp elec twins case: (.+?) \|.*\| marks (\S*)", log))
assert marks["JA-JB c1"] == "//" and \
	all(marks[k] == "/" for k in ("R1-JA c1", "JB-R3 c1", "R2-JA c2", "JB-R4 c2")), marks
# The listing: CAT5E every run's length and both slacks; one conduit JA-JB
# ([FP_CONDUIT_AUTO_SIZE]: its two 5.5 mm cables 30 % of a 20 mm one's
# inner area, over 35 % of a 16 mm one's: 20 mm), one cable alone 16 mm
lens = {m[0]: int(m[1]) for m in re.findall(r"fp elec case: run (\S+): data \| CAT5E \| [^|]*\| (\d+) mm", log)}
assert sorted(lens) == ["JA-JB", "JB-JA", "JB-R3", "JB-R4", "R1-JA", "R2-JA"], lens
rows = {(r["kind"], r["item"]): r for r in csv.DictReader(open(sys.argv[2]))}
cable = math.ceil(sum(l + 600 for l in lens.values()) * 1.1 / 1000)
tube = math.ceil((sum(lens.values()) - lens["JB-JA"] - lens["JA-JB"]) * 1.1 / 1000)
assert rows[("Cable", "CAT5E")]["quantity"] == str(cable), (rows[("Cable", "CAT5E")], cable)
assert rows[("Conduit", "16 mm")]["quantity"] == str(tube), (rows[("Conduit", "16 mm")], tube)
assert rows[("Conduit", "16 mm")]["notes"] == "circuits 1, 2", rows[("Conduit", "16 mm")]
tube = math.ceil(lens["JA-JB"] * 1.1 / 1000)
assert rows[("Conduit", "20 mm")]["quantity"] == str(tube), (rows[("Conduit", "20 mm")], tube)
assert rows[("Conduit", "20 mm")]["notes"] == "circuits 1, 2", rows[("Conduit", "20 mm")]
def warnings(tag):
	return re.findall(r"fp elec warnings " + tag + r": (\w+: [^\n]*)", log)
got = warnings("case")
assert got == ["data_mixed: JA: power and data in one box"], got
for what, why in (("data_branch", "A data circuit is one cable: no branches"),
		("data_ends", "A data circuit is one cable: two RJ45 ends at most"),
		("data_role", "A data circuit passes only through junction and sensor boxes")):
	m = re.search(r"fp elec: try %s: ([^\n]*)" % what, log)
	assert m and m.group(1) == why, (what, m and m.group(1))
assert "fp elec: try data_open done" in log
got = warnings("open")
want = ["box_circuit: R3: on no circuit",
	"data_open: Circuit 1: the cable ends at JB, not at an RJ45 outlet",
	"data_open: Circuit 2: the cable ends at JA, not at an RJ45 outlet",
	"data_open: Circuit 2: the cable ends at JB, not at an RJ45 outlet",
	"data_open: Circuit 2: the cable in 2 pieces",
	"data_mixed: JA: power and data in one box"]
assert got == want, got
m = re.search(r"fp elec: try data_group: ([^\n]*)", log)
assert m and m.group(1) == "A data circuit's ends are RJ45 outlets", m and m.group(1)
assert "fp elec: try data_group after done" in log, re.findall(r"fp elec: try data_group after.*", log)
# [FP_EL_UNCHECKED]
# (the app's lines, not the drive's waits for them)
branch = ": A data circuit is one cable: no branches"
drawn = re.findall(r" floorpla: fp elec: run drawn([^\n]*)", log)
assert drawn == [branch, " done"], drawn
before = warnings("before")
for tag in ("tooled", "apart", "upower", "upower1"):
	assert warnings(tag) == before, (tag, warnings(tag), before)
# The branch refused: try data_branch's, the tool's, the run panel's click
got = re.findall(r" floorpla: fp notice: error: Refused" + branch, log)
assert len(got) == 3, got
assert " floorpla: fp elec: try unchecked_apart done" in log
sets = re.findall(r" floorpla: fp elec: runset (\w+ \d)([^\n]*)", log)
assert sets == [("unchecked 0", ": The floor has no "
	"installable cavity along the run: route it on the surface"), ("route 2", " done"),
	("unchecked 0", " done"), ("unchecked 1", " done")], sets
got = sorted(set(warnings("upower0")) - set(before))
assert got == ["data_power: R1: a data outlet on power circuit 3",
	"data_power: R2: a data outlet on power circuit 3",
	"run_board: Run R1 - R2 (circuit 3): not connected to the board"], got
got = sorted(set(before) - set(warnings("ubox")))
assert got == ["data_mixed: JA: power and data in one box",
	"data_open: Circuit 2: the cable ends at JA, not at an RJ45 outlet"], got
role = ": A data circuit passes only through junction and sensor boxes"
got = re.findall(r" floorpla: fp elec: try data_role([^\n]*)", log)
assert got == [role, " done"], got
got = re.findall(r" floorpla: fp elec: boxset JA unchecked (\d[^\n]*)", log)
assert got == ["1 done", "0" + role], got
print("CAT5E %d m, JA-JB conduit 20 mm %d m; refusals and warnings as listed" % (cable, tube))
PY
echo "PASS: data circuits through junction boxes: chained, a shared conduit, refusals, open ends warned; unchecked runs and boxes"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/plan.png $t/open.png $t/tool.png $t/run.png $t/box.png"; fi
