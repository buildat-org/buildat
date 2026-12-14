#!/bin/bash
# tier: full
# cost: ~30 s (2026-12-14)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_SENSORS] Sensor boxes and their wiring: data circuit 1 R1 -> JA ->
# JB -> R3 in conduit; sensor bus 2 (J-Y(St)Y 2x2x0.8, screened, in
# conduit) from the automation cabinet through JA, sharing data's JA-JB,
# branching at JB to S1 (temperature, wall) and S2 (presence, ceiling)
# and to JC; power 3 (in conduit) through JC to O1; power 4 feeding S1
# and on to S2; data 5 from R3 to S1's RJ45; NTC sensor S3's own line 6
# (alarm cable, in conduit) from the cabinet through JA, beside the bus
# to JA, chained on to S1; voltage sensor S4 (3 outputs) on 7, a 300/500
# V 2x2 cable through JC. Asserted: accepted; the bus's runs carry GND
# 24V RS485A RS485B, line 6 R1 R2, line 7 GND 24V OUT1-3; JA-JB and
# Cab-JA 20 mm conduits of two cables; beside mains at JC the bus said
# screened, line 7 insulated and noted for EMC (analog, unscreened); the
# listing's sensors by kind and signal, the cables with those notes, the
# shared conduits; warned only: power 4 through S1, the bus ending at
# JC, line 6 chained and shared with S1, line 7's 5 conductors in a 4
# conductor cable. Refused: the bus on to a Schuko outlet, the bus made
# 1.5 mm2. Power runs JA-JC and JA-JB added: CAT5E beside mains in JA,
# JB and the JA-JB conduit warned, the screened bus not. Shots of the
# plan view, circuit 2's panel, run JC-S4's and S4's (KEEP_TMP=1).
#   apps/floorplanner/sensors_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_sensors; t=$CHECK_TMP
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
event fp_elec sensorcase
wait_log 10000 fp elec: sensorcase
sync 5000
event fp_elec view 3000 2000 4500 select
frames 10
event fp_elec dump case
event fp_elec tubes case
event fp_elec warnings case
screenshot $t/plan.png
event fp_elec list
wait_log_any 5000 fp elec: listing
event fp_elec try sensor_role
wait_log 5000 fp elec: try sensor_role
event fp_elec try sensor_section
wait_log 5000 fp elec: try sensor_section
event fp_elec addrun 3 JA|JC
wait_log 5000 fp elec: addrun 3 JA|JC
event fp_elec addrun 3 JA|JB
wait_log 5000 fp elec: addrun 3 JA|JB
sync 5000
event fp_elec warnings mix
event fp_elec view 3000 2000 4500 erun 2
frames 3
click Button "Lists*"
frames 5
click Button "Circuits"
frames 5
screenshot $t/circuit.png
click Button "Close"
frames 3
event fp_elec view 4000 3600 1500 select
event fp_elec pickrun JC|S4
frames 5
screenshot $t/run.png
event fp_elec pick S4
frames 5
screenshot $t/box.png
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=sensors timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t/u/exports/sensors-electrical.csv" <<'PY' || fail "the sensors ($t/f.log)"
import sys, re, math, csv
log = open(sys.argv[1], errors="replace").read()
assert "fp elec: sensorcase done" in log, re.findall(r"fp elec: sensorcase.*", log)
# (by boxes, not circuit: Cab-JA is the bus's and line 6's)
runs = set(re.findall(r"fp elec case: run (\S+): ([^\n]*?) \| \d+ mm", log))
bus = "GND, 24V, RS485A, RS485B | J-Y(St)Y 2x2x0.8 | J-Y(St)Y 2x2x0.8"
ntc = "R1, R2 | alarm 4x0.22+2x0.5 | alarm 4x0.22+2x0.5"
volt = "GND, 24V, OUT1, OUT2, OUT3 | 300/500 V 2x2x0.75 | 300/500 V 2x2x0.75"
want = {(k, bus) for k in ("Cab-JA", "JA-JB", "JB-S1", "JB-S2", "JA-JC")} | \
	{(k, ntc) for k in ("Cab-JA", "JA-S3", "S3-S1")} | {(k, volt) for k in ("Cab-JC", "JC-S4")} | \
	{("R3-S1", "data | CAT5E | CAT5E")}
assert want <= runs, sorted(want - runs)
lens = {m[0]: int(m[1]) for m in re.findall(r"fp elec case: run (\S+): [^\n]*?\| (\d+) mm", log)}
tubes = dict(re.findall(r"fp elec tubes case: (?!mains )(.+? c\d): ([^\n]*)", log))
for k in ("JA-JB c1", "JA-JB c2", "Cab-JA c2", "Cab-JA c6"):
	assert tubes[k] == "20 mm, 2 cables", (k, tubes)
for k in ("R1-JA c1", "JB-R3 c1", "JB-S1 c2", "JB-S2 c2", "JA-JC c2", "JA-S3 c6", "S3-S1 c6"):
	assert tubes[k] == "16 mm, 1 cables", (k, tubes)
assert len(tubes) == 13, tubes
mains = dict(re.findall(r"fp elec tubes case: mains (.+? c\d): ([^\n]*)", log))
law = " (SFS 6000-5-52 528.1)"
screen = "beside mains: earthed screen, its screen to PE" + law
rated = "beside mains: 300/500 V insulation" + law
emc = "EMC: an analog signal beside mains, unscreened: keep it apart or screen it"
assert mains == {"JA-JC c2": screen + " | nil", "Cab-JC c7": rated + " | " + emc,
	"JC-S4 c7": rated + " | " + emc}, mains
rows = {(r["kind"], r["item"]): r for r in csv.DictReader(open(sys.argv[2]))}
for item in ("temperature sensor, bus", "presence sensor, bus",
		"temperature sensor, resistive (NTC), 2 wires", "humidity sensor, voltage x3, 5 wires"):
	assert rows[("Sensor", item)]["quantity"] == "1", (item, rows)
assert rows[("Box", "Sensor box, flush")]["quantity"] == "4", rows
assert rows[("Box", "Sensor box, flush")]["notes"] == "circuits 2, 4, 5, 6, 7", rows
def metres(ks):
	return str(math.ceil(sum(lens[k] + 600 for k in ks) * 1.1 / 1000))
for item, ks, notes in (("J-Y(St)Y 2x2x0.8", ("Cab-JA", "JA-JB", "JB-S1", "JB-S2", "JA-JC"),
			"circuit 2; " + screen),
		("alarm 4x0.22+2x0.5", ("Cab-JA", "JA-S3", "S3-S1"), "circuit 6"),
		("300/500 V 2x2x0.75", ("Cab-JC", "JC-S4"), "circuit 7; " + rated)):
	r = rows[("Cable", item)]
	assert r["quantity"] == metres(ks) and r["notes"] == notes, (r, metres(ks))
r = rows[("Conduit", "20 mm")]
assert r["quantity"] == str(math.ceil((lens["JA-JB"] + lens["Cab-JA"]) * 1.1 / 1000)) and \
	r["notes"] == "circuits 1, 2, 6", r
def warnings(tag):
	return re.findall(r"fp elec warnings " + tag + r": (\w+: [^\n]*)", log)
got = warnings("case")
want = ["data_power: S1: power circuit 4 passes through a sensor box",
	"data_open: Circuit 2: the cable ends at JC, not at a sensor box",
	"sensor_line: Circuit 6: sensors S1, S3 share the cable of a point-to-point sensor",
	"sensor_line: Circuit 6: the line goes on from S3, a point-to-point sensor",
	"sensor_line: Circuit 7: 5 conductors, a 300/500 V 2x2x0.75 has 4"]
assert got == want, got
for what, why in (("sensor_role", "A sensor circuit goes through junction, sensor and "
		"data boxes, a board, a cabinet or a thermostat"),
		("sensor_section", "A power circuit is 1.5 to 6.0 mm2, a data circuit CAT5E, "
		"a sensor circuit a signal cable")):
	m = re.search(r"fp elec: try %s: ([^\n]*)" % what, log)
	assert m and m.group(1) == why, (what, m and m.group(1))
got = sorted(set(warnings("mix")) - set(want))
assert got == ["data_mixed: JA: power and data in one box",
	"data_mixed: JB: power and data in one box",
	"data_mixed: Run JA - JB (circuit 1): power and data in one conduit"], got
print("bus, NTC and voltage lines, conduits shared, beside mains said and warned as listed")
PY
echo "PASS: sensor boxes, their bus and own lines, sharing conduits, beside mains, listed and warned"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/plan.png $t/circuit.png $t/run.png $t/box.png"; fi
