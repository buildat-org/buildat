#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/editor.lua
# [FP_ELEC_TWIN] Runs of several circuits between the same two boxes: three
# from the board to J1, two between J1 and J2 (one drawn from J2). Each
# drawn in its lane beside the shared curve in its own circuit's colour
# (lanes a line width and a pixel apart, seen on a shot), one set of ticks counting
# all their conductors ([FP_TICK_N_PE] N's with a dot, PE's with a bar,
# at the label's end; a run of nine its plain ones capped at eight;
# [FP_TICK_READ_ORDER] in that order as the label reads, a run drawn
# right to left too),
# one label each joining their values by " + " in circuit order, a
# shared conduit's size once ([FP_RUN_LABEL_CONDUIT]). With
# the filter at one circuit a run is alone again, as before. Clicks at
# a bundle go round its runs.
# [FP_VIEW_REMEMBER] Electrical and the plan's look (L) as left: a second
# client run with the same storage comes back with both.
# [FP_RUN_END_AT_SYMBOL] Two straight runs between the wall switches TS1
# and TS2, drawn either way: still one curve, twins.
#   apps/floorplanner/electrical_twin_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_twin; t=$CHECK_TMP
trap check_cleanup EXIT
# The view 4500 mm tall in 900 px about (3000, 2000): x z at 800 + (x -
# 3000) * 0.2, 450 - (z - 2000) * 0.2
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
event fp_elec twincase
wait_log 10000 fp elec: twincase
# ([FP_BOARD_RUN_CUT] the board runs whole: the lanes measured along them)
event fp_elec viewset el_cut 0
sync 5000
# ([FP_CIRCUIT_LABELS] every run's size labelled)
event fp_elec viewset el_one_size 0
sync 5000
event fp_elec viewset el_labels 15
sync 5000
event fp_elec view 3000 2000 4500 select
frames 10
event fp_elec notation
event fp_elec twins all
screenshot $t/all.png
event fp_elec twinpick J1 - J2
event fp_elec twinpick J1 - J2
event fp_elec twinpick J1 - J2
event fp_elec viewset el_circuit 2
sync 5000
frames 5
event fp_elec twins c2
event fp_elec viewset el_circuit 0
sync 5000
event fp_elec pickrun J1|J2
event fp_elec runset conduit 1
wait_log 5000 fp elec: runset conduit 1
event fp_elec runset conduit_d 25
wait_log 5000 fp elec: runset conduit_d 25
event fp_elec pickrun J2|J1
event fp_elec runset conduit 1
sync 5000
event fp_elec runset conduit_d 25
sync 5000
frames 5
event fp_elec twins tube
event fp_elec runset exist_conduit 1
wait_log 5000 fp elec: runset exist_conduit 1
sync 5000
frames 5
event fp_elec twins tubes
event fp_elec tickcase
wait_log 10000 fp elec: tickcase
sync 5000
frames 5
event fp_elec twins ticks
event fp_elec addrun 1 TS1|TS2
wait_log 5000 fp elec: addrun 1 TS1|TS2 done
event fp_elec addrun 2 TS2|TS1
wait_log 5000 fp elec: addrun 2 TS2|TS1 done
sync 5000
frames 5
event fp_elec twins rev
keypress l
wait_log 5000 The plan's look: 2
frames 3
quit
C
} > "$t/cmds"
run() {
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=twin timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$1" > "$2" 2>&1 ||
		fail "the drive ($2: $(grep -a "Command sequence failed" "$2" | tail -1))"
}
run "$t/cmds" "$t/f.log"
cat > "$t/cmds2" <<C
wait_log 60000 The view's modes put back
frames 3
event fp_elec twins again
quit
C
run "$t/cmds2" "$t/f2.log"
grep -aq "The view's modes put back: look 2, electrical true" "$t/f2.log" ||
	fail "L and Electrical not put back ($t/f2.log: $(grep -a "modes put back" "$t/f2.log"))"
grep -aq "fp elec twins again: J1-J2 c1" "$t/f2.log" ||
	fail "no runs drawn after the rejoin ($t/f2.log)"
python3 -I - "$t/f.log" "$t/all.png" <<'PY' || fail "the twins ($t/f.log)"
import sys, re, math
from PIL import Image
log = open(sys.argv[1], errors="replace").read()
img = Image.open(sys.argv[2]).convert("RGB")
def runs(tag):
	out = {}
	for m in re.finditer(r"fp elec twins %s: (.+?) \| twins ([^|]*)\| "
			r"ticks (\S+) \| over '([^']*)' \| cond '([^']*)' \| own (\d+) '([^']*)' '([^']*)' \| "
			r"at (\S+) (\S+) \| rgb (\d+) (\d+) (\d+) \| marks (\S*) \| side (\d+)/(\d+)" % tag,
			log):
		g = m.groups()
		out[g[0]] = {"twins": [x for x in g[1].strip().split(", ") if x],
			"ticks": g[2], "over": g[3], "cond": g[4], "own": int(g[5]), "self": g[6],
			"cable": g[7], "at": (float(g[8]), float(g[9])),
			"rgb": tuple(int(x) for x in g[10:13]), "marks": g[13],
			"side": (int(g[14]), int(g[15]))}
	return out
a = runs("all")
assert len(a) == 8, sorted(a)
bad = []
def own_label(m):
	return "%s: %s" % (m.rsplit(" c", 1)[1], a[m]["cable"])
# [FP_TICK_N_PE] Each tick by its segs: "/" a plain one (a phase's or
# another's), "o" with a dot (N), "T" with a bar (PE); each run's plain
# ones first, then N, then PE; every mark's end on the label's side
def marks(members, a):
	out = ""
	for m in members:
		t = [x.lstrip("+") for x in a[m]["self"].split()]
		nn, npe = t.count("N"), t.count("PE")
		out += "/" * (a[m]["own"] - nn - npe) + "o" * nn + "T" * npe
	return out
def sided(m, l):
	k, n = l["side"]
	if k != n or n != len(l["marks"].replace("/", "")):
		bad.append("%s: %d of %d marks on the label's side, %s" % (m, k, n, l["marks"]))
def bundle(lead, members):
	l = a[lead]
	if l["marks"] != marks(members, a):
		bad.append("%s: marks %s, not %s" % (lead, l["marks"], marks(members, a)))
	sided(lead, l)
	if l["twins"] != members:
		bad.append("%s: twins %s" % (lead, l["twins"]))
	want = sum(a[m]["own"] for m in members)
	if l["ticks"] != str(want) or want == 0:
		bad.append("%s: %s ticks, not %d" % (lead, l["ticks"], want))
	# ([FP_RUN_LABEL_ONE_LINE] each circuit's number before its own cable,
	# "1: MMJ 4x1.5S + 2: MMJ 3x1.5S", the length on the next line)
	want = " + ".join(own_label(m) for m in members) + " / "
	if not l["over"].startswith(want):
		bad.append("%s: over '%s', not '%s...'" % (lead, l["over"], want))
	wc = " + ".join(a[m]["self"] for m in members)
	if l["cond"] != wc:
		bad.append("%s: cond '%s', not '%s'" % (lead, l["cond"], wc))
	for m in members[1:]:
		if a[m]["ticks"] != "nil":
			bad.append("%s: labels of its own" % m)
	# Each lane in its colour, 3 px apart from the next (1 px lines)
	for i, m in enumerate(members):
		x, z = a[m]["at"]
		px, py = 800 + (x - 3000) * 0.2, 450 - (z - 2000) * 0.2
		near = [img.getpixel((int(px) + dx, int(py) + dy)) for dx in (-1, 0, 1)
				for dy in (-1, 0, 1)]
		if not any(sum(abs(p[k] - a[m]["rgb"][k]) for k in range(3)) < 60 for p in near):
			bad.append("%s: not its colour %s at %d %d: %s" % (m, a[m]["rgb"], px, py, near))
		if i > 0:
			x0, z0 = a[members[i - 1]]["at"]
			g = math.hypot(x - x0, z - z0) * 0.2
			if abs(g - 3) > 0.3:
				bad.append("%s: %.2f px from the lane before" % (m, g))
bundle("Main board-J1 c1", ["Main board-J1 c1", "Main board-J1 c2", "Main board-J1 c3"])
bundle("J1-J2 c1", ["J1-J2 c1", "J2-J1 c2"])
# ([FP_RUN_END_AT_SYMBOL] between two wall boxes, their ends at their
# symbols, either way the same)
rv = runs("rev")
if rv.get("TS1-TS2 c1", {}).get("twins") != ["TS1-TS2 c1", "TS2-TS1 c2"]:
	bad.append("TS1-TS2 drawn either way: %s" % {k: v["twins"] for k, v in rv.items() if k.startswith("TS")})
for m in ("J1-Lamp C c3", "J2-Lamp A c1", "J2-Lamp B c2"):
	if a[m]["twins"] or a[m]["ticks"] != str(a[m]["own"]) or \
			not a[m]["over"].startswith(own_label(m) + " / ") or \
			a[m]["marks"] != marks([m], a):
		bad.append("%s alone: %s" % (m, a[m]))
	sided(m, a[m])
if a["J2-Lamp A c1"]["self"] != "PE N L1" or a["J2-Lamp A c1"]["marks"] != "/oT":
	bad.append("J2-Lamp A: %s" % a["J2-Lamp A c1"])
# [FP_TICK_READ_ORDER] marks as they lie along the text: J2-Lamp B drawn
# right to left (Lamp A's left to right) reads the same
if a["J2-Lamp B c2"]["self"] != "PE N L1" or a["J2-Lamp B c2"]["marks"] != "/oT":
	bad.append("J2-Lamp B (drawn right to left): %s" % a["J2-Lamp B c2"])
# The tick case: TJ1-TJ2's nine conductors capped at eight, N and PE kept;
# a lamp's switched live, N and PE; a switch drop's (no N, PE) plain
tk = runs("ticks")
want = {"TJ1-TJ2 c7": "//////oT", "TJ2-TL1 c7": "/oT", "TJ1-TS1 c7": "/////",
	"Main board-TJ1 c7": "///oT"}
for m, w in want.items():
	if m not in tk or tk[m]["marks"] != w:
		bad.append("%s: marks %s, not %s" % (m, tk.get(m), w))
if "TJ1-TJ2 c7" in tk and (len(tk["TJ1-TJ2 c7"]["self"].split()) != 9 or
		tk["TJ1-TJ2 c7"]["ticks"] != "8"):
	bad.append("TJ1-TJ2: %s" % tk["TJ1-TJ2 c7"])
if tk.get("TJ2-TL1 c7", {}).get("self") != "PE N S(A)":
	bad.append("TJ2-TL1: %s" % tk.get("TJ2-TL1 c7"))
for m, l in tk.items():
	if m.endswith(" c7") and l["ticks"] != "nil":
		if l["marks"] != marks([m], tk):
			bad.append("%s: marks %s, not %s" % (m, l["marks"], marks([m], tk)))
		sided(m, l)
# [FP_RUN_LABEL_CONDUIT] J1-J2's two runs in one 25 mm conduit: the size
# once at the end; one of them in an existing one: each its own
for tag, want in (("tube", "1: %s + 2: %s in 25 mm / "),
		("tubes", "1: %s in 25 mm + 2: %s in 25 mm / ")):
	tb = runs(tag)
	l, c1, c2 = tb.get("J1-J2 c1", {}), tb.get("J1-J2 c1", {}).get("cable", ""), \
			tb.get("J2-J1 c2", {}).get("cable", "")
	if l.get("twins") != ["J1-J2 c1", "J2-J1 c2"] or not c1.startswith("ML ") or \
			not l.get("over", "").startswith(want % (c1, c2)):
		bad.append("%s: %s, not '%s...'" % (tag, l, want % (c1, c2)))
# Clicks at J1-J2 go round its two runs
picks = re.findall(r"fp elec twinpick J1 - J2: (.*)", log)
if len(picks) != 3 or picks[0] == picks[1] or picks[0] != picks[2]:
	bad.append("picks %s" % picks)
# One circuit shown: its run alone, labelled as before
c = runs("c2")
if sorted(c) != ["J2-J1 c2", "J2-Lamp B c2", "Main board-J1 c2"]:
	bad.append("filtered: %s" % sorted(c))
else:
	j = c["J2-J1 c2"]
	if j["twins"] or j["ticks"] != str(j["own"]) or \
			not j["over"].startswith("2: %s / " % j["cable"]) or \
			j["cond"] != j["self"]:
		bad.append("filtered J2-J1: %s" % j)
if bad:
	print("\n".join(bad))
	sys.exit(1)
print("ok: %s" % {k: (a[k]["ticks"], a[k]["over"], a[k]["cond"]) for k in
		("Main board-J1 c1", "J1-J2 c1")})
PY
echo "PASS: twins in lanes, ticks summed and marked N and PE, labels joined, picked in turn; L and Electrical kept"
