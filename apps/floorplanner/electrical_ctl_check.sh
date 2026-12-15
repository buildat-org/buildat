#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-29)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_ELECTRICAL] (14) The controls generalised, on a tester's building: two
# wall heaters (device boxes) on two circuits, two thermostats, an
# automation cabinet of two contactors on both circuits (fp_elec
# ctlcase). Stages: (a) T1 over both heaters with contactor 1 in parallel:
# T1 warned as one pole over two circuits, the contactor not; (b) a
# heater a thermostat, a contactor in parallel with each; (c) T1 and
# contactor 1 in series; (d) the contactor first, by the Up in the
# cabinet's panel while its contactor 1 is linked (Controls); (e)
# [FP_CABINET_MAINS] the cabinet's "Mains powered" checked in its panel:
# PE and N to it on circuit 1 alone (the lowest), its listing line; (s)
# circuit 2 picked as its Supply, PE and N moved there; undone twice;
# mains refused on a device box; a power circuit 3 to K picked, made a
# sensor circuit: K still editable, warned, fed by 1; its role changed in
# its panel (mains and supply cleared) and undone; Mains unchecked (its
# supply cleared).
# Asserted: every run's conductors, label, cable and length against a
# hand count, the inserts, the groups and their modes, the warnings, no
# conductor of a group on another circuit's run, the listing's lines.
# Shots of the plan with the new symbols and of the cabinet's panel
# (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_ctl_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_ctl; t=$CHECK_TMP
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
event fp_elec ctlcase
wait_log 10000 fp elec: ctlcase
sync 5000
event fp_elec ctl a
wait_log 5000 fp elec: ctl a
sync 5000
event fp_elec ctldump a
event fp_elec ctl b
wait_log 5000 fp elec: ctl b
sync 5000
event fp_elec ctldump b
event fp_elec viewset el_labels 255
wait_log 5000 fp elec: viewset el_labels 255
sync 5000
event fp_elec view 3000 2000 5000 select
frames 10
screenshot $t/plan.png
event fp_elec list
wait_log_any 5000 fp elec: listing
event fp_elec ctl c
wait_log 5000 fp elec: ctl c
sync 5000
event fp_elec ctldump c
event fp_elec pick K
frames 5
click Button "Link contactor 1: click its loads"
frames 5
screenshot $t/panel.png
mouse_pos Text "Contactor 1:*"
frames 2
$(for i in $(seq 20); do printf 'mouse_wheel -1\nframes 2\n'; done)
frames 3
click Button "Up"
wait_log 5000 fp elec: combine series
sync 5000
event fp_elec ctldump d
event fp_elec pick T1
frames 3
event fp_elec pick K
frames 5
click Button "Mains powered"
sync 5000
frames 3
event fp_elec ctldump e
event fp_elec crawl e
screenshot $t/mains.png
click DropDownList "fp_cab_supply"
wait_log 3000 fp_cab_supply open
frames 5
click Text "2: Heaters B*"
sync 5000
frames 3
event fp_elec ctldump s
event fp_elec runmove J2|K J1|K
wait_log 5000 fp elec: runmove J2|K J1|K
sync 5000
event fp_elec ctldump lost
event fp_elec undo
sync 5000
frames 3
event fp_elec view 3000 2000 5000 select
frames 10
screenshot $t/mains_plan.png
event fp_elec undo
sync 5000
frames 3
event fp_elec ctldump e2
event fp_elec undo
sync 5000
frames 3
event fp_elec ctldump u
event fp_elec boxset H1 mains 1
wait_log 5000 fp elec: boxset H1 mains 1
event fp_elec boxset K mains 1
wait_log 5000 fp elec: boxset K mains 1
sync 5000
event fp_elec cabsensor
wait_log 5000 fp elec: cabsensor
sync 5000
event fp_elec ctldump c3
event fp_elec cabsensor kind
wait_log 5000 fp elec: cabsensor kind
sync 5000
event fp_elec ctldump kind
event fp_elec boxset K height 1400
wait_log 5000 fp elec: boxset K height 1400
sync 5000
event fp_elec runmove X|Y J1|K
event fp_elec boxints K mains supply
event fp_elec pick T1
frames 3
event fp_elec pick K
frames 5
click DropDownList "*" 1320 187
wait_log 3000 dropdown_
frames 5
click Text "Junction box"
sync 5000
frames 3
event fp_elec boxints K role mains supply
event fp_elec undo
sync 5000
frames 3
event fp_elec boxints K gangs mains supply
event fp_elec pick T1
frames 3
event fp_elec pick K
frames 5
click Button "Mains powered"
sync 5000
frames 3
event fp_elec boxints K mains supply
quit
C
} > "$t/cmds"
# (a window as a person's: the cabinet's panel is taller than 900 px since
# its Unchecked row, "Up" below the window until the panel is scrolled by
# the wheel over its labels, [FP_PROPS_SCROLL])
BUILDAT_TEST_REAL_WINDOW=1 BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=ctl timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t/u/exports/ctl-electrical.csv" <<'PY' || fail "the derivation ($t/f.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
csv = open(sys.argv[2]).read().splitlines()
def dump(tag):
	return sorted(re.findall(r"fp elec ctl " + tag + r": ([^\n]*)", log))
# **By hand.** The board on the south wall at x 1000 (its face z 50, h
# 1500), K at x 3000 (h 1500), H1 and H2 on the west and east walls at z
# 2000 (faces x 50 and 5950, h 300), T1 and T2 on the north wall at x 1000
# and 5000 (face z 3950, h 1050), J1 and J2 on the ceiling at (1000, 2000)
# and (5000, 2000); every run in the ceiling's cavity at 2600: a run's
# length its plan length and each wall box's drop to 2600.
#   Main board-J1 1950 + 1100 = 3050; J1-H1 950 + 2300 = 3250; J1-T1 1950
#   + 1550 = 3500; J1-K sqrt(2000^2 + 1950^2) = 2793.30 + 1100 = 3893;
#   Main board-J2 sqrt(4000^2 + 1950^2) = 4449.99 + 1100 = 5550; J2-H2
#   3250; J2-T2 3500; J2-K 3893.
# A cable MMJ, its cores the live ones and PE (3 at least).
L = {"B1": "Main board-J1", "H1": "J1-H1", "T1": "J1-T1", "K1": "J1-K",
	"B2": "Main board-J2", "H2": "J2-H2", "T2": "J2-T2", "K2": "J2-K"}
LEN = {"B1": 3050, "H1": 3250, "T1": 3500, "K1": 3893, "B2": 5550, "H2": 3250,
	"T2": 3500, "K2": 3893}
def runs(want):
	out = []
	for k, (text, short, cable) in want.items():
		out.append("run %s %s: %s | %s | %s | %d mm" % (k[-1], L[k], text, short, cable, LEN[k]))
	return out
feed = ("PE, N, L1", "PE N L1", "MMJ 3x1.5S")
boxes = ["box K: 2 contactors | 2×kontaktori", "box T1: thermostat | termostaatti",
	"box T2: thermostat | termostaatti"]
# (a) Group A, H1 + H2: T1 (output 1, the lower id) and contactor 1
# (output 2), parallel (the default with a non-switch). Circuit 1 has H1,
# T1 and K on its tree: each output fed (L1 to T1 and K), T1 its PE and N
# as a thermostat; one switched live over the tree joining T1, K and H1,
# joined at J1: J1-T1 T1's own S(A1), J1-K K's S(A2), J1-H1 the joined
# S(A). Circuit 2 has H2 and K, not T1 (a warning): K alone, its switched
# live S(A) to H2 on circuit 2's runs, its own L1; T2 controls nothing, so
# nothing on J2-T2. One letter for the group on both circuits; no
# conductor shared: each circuit's PE, N and L1 from its own board run.
g = "(group 'H1 + H2')"
want = {
	"B1": feed,
	"H1": ("PE, N, L1 switched " + g, "PE N S(A)", "MMJ 3x1.5S"),
	"T1": ("PE, N, L1, L1 switched 1 " + g, "PE N L1 S(A1)", "MMJ 4x1.5S"),
	"K1": ("L1, L1 switched 2 " + g, "L1 S(A2)", "MMJ 3x1.5S"),
	"B2": feed,
	"H2": ("PE, N, L1 switched " + g, "PE N S(A)", "MMJ 3x1.5S"),
	"T2": ("nothing (no load past it)", "-", "none"),
	"K2": ("L1, L1 switched " + g, "L1 S(A)", "MMJ 3x1.5S"),
}
# A single pole over two circuits warns for T1, not for the contactor
warnings = ["warning gang_nothing: T2: controls nothing",
	"warning pole: T1: one pole switches circuits 1 and 2",
	"warning switch_other: T1: on circuit 1, its loads (H2) on circuit 2"]
expect = {"a": sorted(runs(want) + boxes + warnings +
		["group A 1: H1 + H2, parallel", "group A 2: H1 + H2, parallel"])}
# (b) A: H1 by T1 and contactor 1, B: H2 by T2 and contactor 2, both
# parallel; each as circuit 1 above on its own circuit's runs
want = dict(want, **{
	"H1": ("PE, N, L1 switched (group 'H1')", "PE N S(A)", "MMJ 3x1.5S"),
	"T1": ("PE, N, L1, L1 switched 1 (group 'H1')", "PE N L1 S(A1)", "MMJ 4x1.5S"),
	"K1": ("L1, L1 switched 2 (group 'H1')", "L1 S(A2)", "MMJ 3x1.5S"),
	"H2": ("PE, N, L1 switched (group 'H2')", "PE N S(B)", "MMJ 3x1.5S"),
	"T2": ("PE, N, L1, L1 switched 1 (group 'H2')", "PE N L1 S(B1)", "MMJ 4x1.5S"),
	"K2": ("L1, L1 switched 2 (group 'H2')", "L1 S(B2)", "MMJ 3x1.5S"),
})
expect["b"] = sorted(runs(want) + boxes + ["group A 1: H1, parallel",
		"group B 2: H2, parallel"])
# (c) A in series, T1 then K (the box order): L1 to T1 only, the link
# X(A1) from T1's output back through J1 to K's input, K's switched live
# through J1 to H1; T1 its PE and N
want = dict(want, **{
	"T1": ("PE, N, L1, L1 link 1 (group 'H1')", "PE N L1 X(A1)", "MMJ 4x1.5S"),
	"K1": ("L1 link 1 (group 'H1'), L1 switched (group 'H1')", "X(A1) S(A)", "MMJ 3x1.5S"),
})
expect["c"] = sorted(runs(want) + boxes + ["group A 1: H1, series",
		"group B 2: H2, parallel"])
# (d) The panel's Up: K first: L1 and the link out on J1-K, the link in
# and T1's switched live on J1-T1
want = dict(want, **{
	"T1": ("PE, N, L1 link 1 (group 'H1'), L1 switched (group 'H1')", "PE N X(A1) S(A)", "MMJ 4x1.5S"),
	"K1": ("L1, L1 link 1 (group 'H1')", "L1 X(A1)", "MMJ 3x1.5S"),
})
expect["d"] = expect["c"][:]
expect["d"] = sorted([l for l in expect["c"] if not l.startswith("run")] + runs(want))
# [FP_CABINET_MAINS] (e) Mains powered, its panel's check: K a 1-phase
# load as an outlet on one circuit, the lowest-numbered by default: PE
# and N added to J1-K (its L1 there already), J2-K as (d); (s) circuit 2
# picked in its Supply: PE and N on J2-K instead; undone (e2) as (e), and
# again (u) as (d)
d = dict(want)
want = dict(d, K1=("PE, N, L1, L1 link 1 (group 'H1')", "PE N L1 X(A1)", "MMJ 4x1.5S"))
box_k = "box K: 2 contactors, mains powered | 2×kontaktori"
rest = [l for l in expect["d"] if not l.startswith("run") and not l.startswith("box K:")]
expect["e"] = expect["e2"] = sorted(rest + runs(want) + [box_k])
want = dict(d, K2=("PE, N, L1, L1 switched 2 (group 'H2')", "PE N L1 S(B2)", "MMJ 4x1.5S"))
expect["s"] = sorted(rest + runs(want) + [box_k])
expect["u"] = expect["d"]
# (lost) J2-K moved to circuit 1: circuit 2, picked, has no run to K
lost = [l for l in dump("lost") if l.startswith("warning box_circuit")]
assert lost == ["warning box_circuit: K: its supply circuit 2 does not reach it, fed by 1"], \
	dump("lost")
assert "fp elec crawl e: buy Control Automation cabinet, 2 contactors, mains powered: 1 pcs" \
	in log, re.findall(r"fp elec crawl e: buy Control[^\n]*", log)
assert "fp elec: boxset H1 mains 1: Only an automation cabinet is mains powered" in log, \
	re.findall(r"fp elec: boxset H1[^\n]*", log)
# (c3) power circuit 3 from the board to K, picked: its run PE N L1, J1-K
# as (d); (kind) circuit 3 made a sensor circuit: the cabinet still
# editable (its height), fed by 1 again and said so
c3 = [l for l in dump("c3") if "-K:" in l]
assert [l for l in c3 if l.startswith("run 3 Main board-K: PE, N, L1 |")] and \
	[l for l in c3 if l.startswith("run 1 J1-K: L1, L1 link 1 (group 'H1') |")], c3
w = [l for l in dump("kind") if l.startswith("warning box_circuit")]
assert w == ["warning box_circuit: K: its supply circuit 3 is not a power circuit, fed by 1"], \
	dump("kind")
assert "fp elec: boxset K height 1400 done" in log, re.findall(r"fp elec: boxset K h[^\n]*", log)
assert "fp elec: runmove X|Y J1|K: no such runs" in log
# Its role changed in its panel (to a junction box: mains 0 and its supply
# cleared, its contactors gone), undone back; Mains powered unchecked:
# its supply cleared with it
bi = re.findall(r"fp elec boxints K [^:]*: ([^\n]*)", log)
assert len(bi) == 4 and re.match(r"mains 1, supply \d+$", bi[0]) and \
	bi[1] == "role 0, mains 0, supply " and bi[2] == "gangs 2, " + bi[0] and \
	bi[3] == "mains 0, supply ", bi
for tag in ("a", "b", "c", "d", "e", "s", "e2", "u"):
	got = dump(tag)
	for a, b in zip(got + [""] * len(expect[tag]), expect[tag] + [""] * len(got)):
		if a != b:
			print(tag + " got:  " + a + "\n" + tag + " want: " + b)
	assert got == expect[tag], tag
	# No group's conductor on another circuit's run
	on = {}
	for l in got:
		m = re.match(r"group (\w+) (\d+):", l)
		if m:
			on.setdefault(m.group(1), set()).add(m.group(2))
	for l in got:
		m = re.match(r"run (\d+) [^:]*: [^|]*\| ([^|]*)\|", l)
		for letter in re.findall(r"\(([A-Z])\d*\)", m.group(2) if m else ""):
			assert m.group(1) in on[letter], (tag, l)
# The listing (stage b): the thermostats and the cabinet, their boxes
for line in ['Box,"Thermostat box, flush",2,pcs,"circuits 1, 2"',
		'Control,"Automation cabinet, 2 contactors",1,pcs,"circuits 1, 2"',
		'Control,Thermostat,2,pcs,"circuits 1, 2"']:
	assert line in csv, (line, csv)
assert not [l for l in csv if l.startswith("Box,") and "cabinet" in l], csv
print("4 stages' 8 runs as counted by hand; inserts, groups, warnings; no conductor across circuits; the listing")
PY
echo "PASS: thermostats and contactors in parallel and in series, over two circuits, as counted by hand"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/plan.png $t/panel.png $t/mains.png $t/mains_plan.png"; fi
