#!/bin/bash
# tier: full
# cost: ~30 s (2026-12-14)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_SENSORS] Sensor boxes and their wiring: data circuit 1 R1 -> JA ->
# JB -> R3 in conduit; sensor bus 2 (J-Y(St)Y 2x2x0.8, in conduit) from
# the automation cabinet through JA, sharing data's JA-JB, branching at
# JB to S1 (temperature, wall) and S2 (presence, ceiling) and to JC;
# power 3 (in conduit) through JC to O1; power 4 feeding S1 and on to
# S2; data 5 from R3 through S1 to RJ45 outlet R4
# ([FP_DATA_THROUGH_SENSOR]: accepted, unwarned, its CAT5E and outlets
# listed); NTC sensor S3's own line 6 (alarm cable, in conduit) from the
# cabinet through JA, beside the bus to JA,
# chained on to S1; voltage sensor S4 (3 outputs) on 7, a 300/500 V 2x2
# cable through JC; bus 8 from R3 to S2, off the cabinet; floor NTC S5's
# line 9 to thermostat TH (its home, unwarned). Asserted:
# accepted; power 4's conductors to the sensor boxes; the bus's runs
# carry GND 24V RS485A RS485B, line 6 R1 R2, line 7 GND 24V OUT1-3;
# JA-JB and Cab-JA 20 mm conduits of two cables; line 7 at JC said 300/500
# V on separate terminals and noted for EMC, the lines at the mains-fed
# sensor boxes said separate terminals; the listing's sensors by kind
# and signal, the cables with those notes, the shared conduits; warned
# only: bus 8 off the cabinet, power 4 through S1, the bus ending at JC
# and beside mains there, line 6 chained on (once), line 7's 5
# conductors in a 4 conductor cable, TH's output (no load); the cabinet
# made mains powered: on no power circuit ([FP_CABINET_MAINS]). Refused: the
# bus on to a Schuko outlet, the bus made 1.5 mm2; last, a bus run in ML
# and line 6 (a 300/500 V run) made data. Power runs JA-JC and JA-JB
# added: CAT5E and J-Y(St)Y beside mains in JA, JB and the conduits
# warned; the bus made KNX cable, its conduit ones no longer (its boxes'
# still), line 6's S3-S1 given a 300/500 V cable of its own. Shots of the
# plan view, circuit 2's panel, run JC-S4's and S4's (KEEP_TMP=1). Then the
# save changed as from before the run cable rule (data run R3-S1 in MMJ)
# and opened again: its circuit and it edit, its cable made MCMK refused.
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
event fp_elec boxset Cab mains 1
wait_log 5000 fp elec: boxset Cab mains 1
sync 5000
event fp_elec warnings cabmains
event fp_elec boxset Cab mains 0
wait_log 5000 fp elec: boxset Cab mains 0
sync 5000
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
event fp_elec try sensor_knx
wait_log 5000 fp elec: try sensor_knx
sync 5000
event fp_elec dump knx
event fp_elec tubes knx
event fp_elec warnings knx
event fp_elec view 3000 2000 4500 erun 2
frames 3
click Button "Circuits"
frames 5
screenshot $t/circuit.png
click Button "View"
frames 3
event fp_elec view 4000 3600 1500 select
event fp_elec pickrun JC|S4
frames 5
screenshot $t/run.png
event fp_elec pick S4
frames 5
screenshot $t/box.png
event fp_elec try cable_run
wait_log 5000 fp elec: try cable_run
event fp_elec try cable_kind
wait_log 5000 fp elec: try cable_kind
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
	{(k, "data | CAT5E | CAT5E") for k in ("R3-S1", "S1-R4")}
assert want <= runs, sorted(want - runs)
lens = {m[0]: int(m[1]) for m in re.findall(r"fp elec case: run (\S+): [^\n]*?\| (\d+) mm", log)}
tubes = dict(re.findall(r"fp elec tubes case: (?!mains )(.+? c\d): ([^\n]*)", log))
for k in ("JA-JB c1", "JA-JB c2", "Cab-JA c2", "Cab-JA c6"):
	assert tubes[k] == "20 mm, 2 cables", (k, tubes)
for k in ("R1-JA c1", "JB-R3 c1", "JB-S1 c2", "JB-S2 c2", "JA-JC c2", "JA-S3 c6", "S3-S1 c6"):
	assert tubes[k] == "16 mm, 1 cables", (k, tubes)
assert len(tubes) == 13, tubes
# A sensor box fed by power 4: a load, its run's conductors
assert ("S1-S2", "PE, N, L1 | MMJ 3x1.5S | 1.5 mm2") in runs, sorted(runs)
law = " (SFS 6000-5-52 528.1)"
apart = "separate terminals / partition from the mains ones"
box = "beside mains in a junction box: 300/500 V insulation, " + apart + law
fed = "at a sensor box fed by mains: " + apart
knx = "beside mains in a conduit: KNX 4 kV sheath (EN 50090)"
emc = "EMC: an analog signal beside mains, unscreened: keep it apart or screen it"
def mains(tag):
	return dict(re.findall(r"fp elec tubes " + tag + r": mains (.+? c\d): ([^\n]*)", log))
# (the bus's J-Y(St)Y at JC beside mains: no note, warned below)
assert mains("case") == {"Cab-JC c7": box + " | " + emc, "JC-S4 c7": box + " | " + emc,
	"JB-S1 c2": fed + " | nil", "JB-S2 c2": fed + " | nil", "R3-S1 c5": fed + " | nil",
	"S1-R4 c5": fed + " | nil",
	"R3-S2 c8": fed + " | nil", "S3-S1 c6": fed + " | " + emc}, mains("case")
rows = {(r["kind"], r["item"]): r for r in csv.DictReader(open(sys.argv[2]))}
for item, n in (("temperature sensor, bus", "1"), ("presence sensor, bus", "1"),
		("temperature sensor, resistive (NTC), 2 wires", "2"),
		("humidity sensor, voltage x3, 5 wires", "1")):
	assert rows[("Sensor", item)]["quantity"] == n, (item, rows)
assert rows[("Box", "Sensor box, flush")]["quantity"] == "4", rows
assert rows[("Box", "Sensor box, flush")]["notes"] == "circuits 2, 4, 5, 6, 7, 8", rows
# (R1, R3 and R4; S1 passed through adds none)
assert rows[("Outlet", "RJ45 x1")]["quantity"] == "3", rows
def metres(ks):
	return str(math.ceil(sum(lens[k] + 600 for k in ks) * 1.1 / 1000))
for item, ks, notes in (("J-Y(St)Y 2x2x0.8",
			("Cab-JA", "JA-JB", "JB-S1", "JB-S2", "JA-JC", "R3-S2"), "circuits 2, 8; " + fed),
		("alarm 4x0.22+2x0.5", ("Cab-JA", "JA-S3", "S3-S1"), "circuit 6; " + fed),
		("300/500 V 2x2x0.75", ("Cab-JC", "JC-S4"), "circuit 7; " + box),
		("CAT5E", ("R1-JA", "JA-JB", "JB-R3", "R3-S1", "S1-R4"), "circuits 1, 5; " + fed)):
	r = rows[("Cable", item)]
	assert r["quantity"] == metres(ks) and r["notes"] == notes, (r, metres(ks))
r = rows[("Conduit", "20 mm")]
assert r["quantity"] == str(math.ceil((lens["JA-JB"] + lens["Cab-JA"]) * 1.1 / 1000)) and \
	r["notes"] == "circuits 1, 2, 6", r
def warnings(tag):
	return re.findall(r"fp elec warnings " + tag + r": (\w+: [^\n]*)", log)
got = warnings("case")
want = ["circuit_board: Circuit 8: no run reaches an automation cabinet or its board",
	"data_power: S1: power circuit 4 passes through a sensor box",
	"data_open: Circuit 2: the cable ends at JC, not at a sensor box",
	"data_mixed: JC: power and sensor lines in one box",
	"sensor_line: Circuit 6: the line goes on from S3, a point-to-point sensor",
	"sensor_line: Circuit 7: 5 conductors, a 300/500 V 2x2x0.75 has 4",
	"gang_nothing: TH: controls nothing"]
# (floor NTC S5's line 9 to thermostat TH: home, nothing warned of it)
assert got == want, got
# [FP_CABINET_MAINS] The cabinet mains powered, on sensor circuits only
assert sorted(warnings("cabmains")) == sorted(want +
	["box_circuit: Cab: mains powered, on no power circuit"]), warnings("cabmains")
for what, why in (("sensor_role", "A sensor circuit goes through junction, sensor and "
		"data boxes, a board, a cabinet or a thermostat"),
		("sensor_section", "A power circuit is 1.5 to 6.0 mm2, a data circuit CAT5E, "
		"a sensor circuit a signal cable")):
	m = re.search(r"fp elec: try %s: ([^\n]*)" % what, log)
	assert m and m.group(1) == why, (what, m and m.group(1))
# Power runs JA-JC and JA-JB: CAT5E and J-Y(St)Y beside mains in their
# conduits and boxes warned
got = sorted(set(warnings("mix")) - set(want))
mixed = ["data_mixed: JA: power and data in one box",
	"data_mixed: JB: power and data in one box",
	"data_mixed: Run JA - JB (circuit 1): power and data in one conduit"]
assert got == mixed + ["data_mixed: Run JA - JC (circuit 2): power and sensor lines in "
	"one conduit"], got
# The bus in KNX cable: its conduits beside mains said, no longer warned
# (its boxes still are); line 6's S3-S1 in a 300/500 V cable of its own
assert sorted(set(warnings("knx")) - set(want)) == mixed, warnings("knx")
m = mains("knx")
assert m["JA-JC c2"] == m["JA-JB c2"] == knx + " | nil", m
assert "fp elec knx: run S3-S1: R1, R2 | 300/500 V 1x2x0.75 | 300/500 V 1x2x0.75 |" in log
# A run's own cable of its circuit's kind: the bus's run in ML, line 6
# (S3-S1's 300/500 V cable) made data refused
for what, c in (("cable_run", 2), ("cable_kind", 6)):
	assert re.search(r"fp elec: try %s: Run \d+ of circuit %d: a run's own cable is its "
		r"circuit's kind's: a power run's 1-4, a data run's CAT5E, a sensor run's a "
		r"signal cable \(4-13\)" % (what, c), log), what
print("bus, NTC and voltage lines, conduits shared, beside mains said and warned as listed")
PY
# A plan from before the run cable rule: data run R3-S1 put in MMJ (cable
# 2) in the save with the client gone, then opened again
python3 -I - "$t/u/apps/floorplanner/saves/sensors/save.sqlite" <<'PY' || fail "the old save"
import sys, sqlite3, struct
db = sqlite3.connect(sys.argv[1])
def unpack(b):
	at = [1]
	def take(k):
		at[0] += k
		return b[at[0] - k:at[0]]
	I = lambda: struct.unpack("<i", take(4))[0]
	N = lambda: struct.unpack("<Q", take(8))[0]
	S = lambda: take(N()).decode()
	e = {"id": I(), "type": S()}
	e["ints"] = {S(): I() for _ in range(N())}
	e["strs"] = {S(): S() for _ in range(N())}
	e["lists"] = {S(): [I() for _ in range(N())] for _ in range(N())}
	return e
def pack(e):
	s = lambda v: struct.pack("<Q", len(v.encode())) + v.encode()
	i = lambda v: struct.pack("<i", v)
	n = lambda v: struct.pack("<Q", len(v))
	return (b"\x01" + i(e["id"]) + s(e["type"]) + n(e["ints"]) +
		b"".join(s(k) + i(v) for k, v in sorted(e["ints"].items())) + n(e["strs"]) +
		b"".join(s(k) + s(v) for k, v in sorted(e["strs"].items())) + n(e["lists"]) +
		b"".join(s(k) + n(v) + b"".join(map(i, v)) for k, v in sorted(e["lists"].items())))
es = [unpack(v) for (v,) in db.execute("select value from store where store = 'main' "
	"and key like 'e/%'")]
c5 = [e["id"] for e in es if e["type"] == "circuit" and e["ints"]["number"] == 5]
# (R3-S1 the first of R3-S1, S1-R4)
runs = sorted((e for e in es if e["type"] == "erun" and e["ints"]["circuit"] in c5),
	key=lambda e: e["id"])
assert len(runs) == 2, runs
runs[0]["ints"]["cable"] = 2
db.execute("update store set value = ? where store = 'main' and key = ?",
	(pack(runs[0]), "e/%d" % runs[0]["id"]))
db.commit()
PY
cat > "$t/cmds2" <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_elec try legacy
wait_log 5000 fp elec: try legacy
event fp_elec try legacy_cable
wait_log 5000 fp elec: try legacy_cable
quit
C
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=sensors timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds2" > "$t/f2.log" 2>&1 ||
	fail "the old save's drive ($t/f2.log: $(grep -a "Command sequence failed" "$t/f2.log" | tail -1))"
grep -aq "fp elec: try legacy (cable 2) done" "$t/f2.log" ||
	fail "the old data run's edits: $(grep -a "fp elec: try legacy" "$t/f2.log" | tail -1)"
r=$(grep -a "fp elec: try legacy_cable" "$t/f2.log" | grep -av "command:\|wait_log" | tail -1)
[[ $r == *"fp elec: try legacy_cable (cable 2): Run "*" of circuit 5: a run's own cable is its circuit's kind's"* ]] ||
	fail "the old data run's cable changed: $r"
echo "ok: an old data run in MMJ: it and its circuit edit, a new cable of the wrong kind refused"
echo "PASS: sensor boxes, their bus and own lines, sharing conduits, beside mains, listed and warned"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/plan.png $t/circuit.png $t/run.png $t/box.png"; fi
