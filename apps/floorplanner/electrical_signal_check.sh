#!/bin/bash
# tier: full
# cost: ~1.5 min (2026-12-05)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/agent.lua
# [FP_EL_SIGNAL_NAMES] Kept signal names, on electrical_check.sh's case
# (letters A-D: the living room's two 2-way groups, the kitchen's, the
# desks'). The kitchen's automatic C kept by the switch box panel's Keep;
# then a third living room lamp switched alone on circuit 1 (a group
# derived before the kitchen's, which would have taken C) and the
# kitchen's switch down to one lamp: its runs still S(C). The desks' group
# named M1 by typing in its gang's field; the living room's groups M10
# and M2 by SW W's two fields, each written to SW E's gang too (one
# batch); the legend sorted A*, C, M1, M2, M10 (numbers in numeric order),
# "*" on the automatic one and its "*:" line. M1 released by clearing the
# field: the desks automatic again. By an agent's edits the kitchen given
# M2 too and SW E's second gang M3: the warnings (a name kept twice, a
# group's outputs disagreeing) and the legend's "-- name used twice". The
# server refusing a parenthesis, a name past 8 characters and more names
# than gangs. The plan exported and imported by another user: the
# same names, labels, warnings and legend. Shots of the panel before and
# after Keep and of the legend (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_signal_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_signal; t=$CHECK_TMP
trap check_cleanup EXIT
# The properties panel's field showing $1 near y $2, its text replaced by
# $3 (none: cleared)
field() {
	echo "click LineEdit \"$1\" 1490 $2"; echo "frames 3"; echo "keypress End"
	echo "keydown shift"; echo "keypress Home"; echo "keyup shift"
	if [ -n "$3" ]; then echo "text $3"; else echo "keypress BackSpace"; fi
	echo "keypress Return"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
click Button "Start editing"
sync 5000
event fp_elec viewset el_sym 0
wait_log 5000 fp elec: viewset el_sym 0
event fp_elec viewset el_text 100
wait_log 5000 fp elec: viewset el_text 100
event fp_elec viewset el_labels 129
wait_log 5000 fp elec: viewset el_labels 129
C
	for w in "0 0 9000 0" "0 0 0 7000" "6000 0 6000 7000" "9000 0 9000 4000" \
			"0 7000 6000 7000" "0 4000 9000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec case
wait_log 10000 fp elec: case
sync 5000
event fp_elec view 7000 3500 10000 select
frames 5
event fp_elec sigdump first
event fp_elec pick SW K
frames 5
screenshot $t/keep.png
click Button "Keep"
wait_log 5000 fp elec: signal name C kept done
sync 5000
frames 5
screenshot $t/kept.png
event fp_elec sigdump keep
event fp_elec sigadd
wait_log 10000 fp elec: sigadd
sync 5000
event fp_elec sigdump moved
event fp_elec pick SW S
frames 5
C
	field "" 737 M1
	cat <<C
wait_log 5000 fp elec: signal name M1 kept done
sync 5000
event fp_elec pick SW W
frames 5
screenshot $t/two.png
C
	field "" 737 M10
	cat <<C
wait_log 5000 fp elec: signal name M10 kept done
sync 5000
frames 5
C
	field "" 870 M2
	cat <<C
wait_log 5000 fp elec: signal name M2 kept done
sync 5000
event fp_elec view 11300 4600 5000 select
frames 5
screenshot $t/legend.png
event fp_elec sigdump named
event fp_elec pick SW S
frames 5
C
	field "M1" 737 ""
	cat <<C
wait_log 5000 fp elec: signal name released done
sync 5000
event fp_elec sigdump released
event fp_elec sigset SW K=M2
wait_log 5000 fp elec: sigset SW K=M2
event fp_elec sigset SW E=M10,M3
wait_log 5000 fp elec: sigset SW E=M10,M3
sync 5000
event fp_elec view 11300 4600 5000 select
frames 5
screenshot $t/twice.png
event fp_elec sigdump twice
event fp_elec sigset SW K=A(1
wait_log 5000 fp elec: sigset SW K=A(1:
event fp_elec sigset SW K=ABCDEFGHI
wait_log 5000 fp elec: sigset SW K=ABCDEFGHI:
event fp_elec sigset SW K=M2,K3
wait_log 5000 fp elec: sigset SW K=M2,K3:
event fp_elec export
wait_log 10000 Exported to
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=sig timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
# The export, imported by another user directory's plans page
mkdir -p "$t/u2/exports"
cp "$t/u/exports/sig.fpplan" "$t/u2/exports/" || fail "no export ($t/f.log)"
cat > "$t/cmds2" <<C
wait_log 60000 Plans:
frames 10
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "sig.fpplan"
frames 5
click Button "Import"
wait_log 60000 Entered the plan
sync 5000
event fp_elec view 7000 3500 10000 select
event fp_elec viewset el_labels 129
wait_log 5000 fp elec: viewset el_labels 129
event fp_elec sigdump imported
quit
C
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c2" -D "$t/u2" -a app/floorplanner/play -c @"$t/cmds2" > "$t/f2.log" 2>&1 ||
	fail "the import ($t/f2.log: $(grep -a "Command sequence failed" "$t/f2.log" | tail -1))"
python3 -I - "$t/f.log" "$t/f2.log" <<'PY' || fail "the names ($t/f.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read() + open(sys.argv[2], errors="replace").read()
def dump(tag):
	got = re.findall(r"fp elec sig " + tag + r": ([^\n]*)", log)
	assert got and got[-1] == "end", (tag, got)
	return got
def legend(tag):
	# (the group lines, not the circuits' after them)
	return [l[7:] for l in dump(tag) if l.startswith("legend ") and
			not re.match(r"legend \d+: .*\((\d+ A, .*|CAT5E)\)$", l)]
def has(tag, *lines):
	for l in lines:
		assert l in dump(tag), (tag, l, dump(tag))
AUTO = "*: not kept, may change"
# The case's letters, all automatic, in derivation order
assert legend("first") == ["A*: Living A (SW W, SW E)", "B*: Living B (SW W, SW E)",
	"C*: Kitchen 1 + Kitchen 2 (SW K)", "D*: Desk 1 + Desk 2 (SW S)", AUTO], legend("first")
# Keep: the kitchen's C written to SW K, no "*"
has("keep", "signals SW K: 'C'", "group C kept: Kitchen 1 + Kitchen 2",
	"run KJ-SW K: L1 S(C)", "run KJ-Kitchen 1: PE N S(C)")
assert "C: Kitchen 1 + Kitchen 2 (SW K)" in legend("keep"), legend("keep")
# A group derived before it (circuit 1's Living C) and the kitchen's loads
# changed: its signals stay C; Living C skips the kept C
has("moved", "group C kept: Kitchen 1", "run KJ-SW K: L1 S(C)",
	"run KJ-Kitchen 1: PE N S(C)", "run KJ-Kitchen 2: PE N L1",
	"group D auto: Living C", "run Living C-SW N: L1 S(D)", "group E auto: Desk 1 + Desk 2")
assert not [l for l in dump("moved") if re.match(r"run KJ-.*\(D\)", l)], dump("moved")
# Typed names: SW S's M1; SW W's fields M10 and M2, written to SW E's
# gangs too; the legend by name, numbers in numeric order
has("named", "signals SW S: 'M1'", "signals SW W: 'M10,M2'", "signals SW E: 'M10,M2'",
	"run SJ-SW S: L1 S(M1)", "run Living B-SW E: 2T(M10) 2T(M2) S(M10) S(M2)")
assert legend("named") == ["A*: Living C (SW N)", "C: Kitchen 1 (SW K)",
	"M1: Desk 1 + Desk 2 (SW S)", "M2: Living B (SW W, SW E)",
	"M10: Living A (SW W, SW E)", AUTO], legend("named")
assert not [l for l in dump("named") if l.startswith("warning")], dump("named")
# Released: the desks automatic again, B (free since Living B is M2)
has("released", "signals SW S: ''", "group B auto: Desk 1 + Desk 2", "run SJ-SW S: L1 S(B)")
# Twice and disagreeing: warned, marked in the legend
w = sorted(l for l in dump("twice") if l.startswith("warning"))
assert w == ["warning Group 'Living B': its outputs keep different signal names (M2, M3), M2 used",
	"warning Signal name M2 kept by groups 'Living B', 'Kitchen 1'"], w
assert legend("twice") == ["A*: Living C (SW N)", "B*: Desk 1 + Desk 2 (SW S)",
	"M2: Kitchen 1 (SW K) -- name used twice",
	"M2: Living B (SW W, SW E) -- name used twice",
	"M10: Living A (SW W, SW E)", AUTO], legend("twice")
# The server's refusals
for v, why in (("A(1", "A signal name is up to 8 characters, no parentheses"),
		("ABCDEFGHI", "A signal name is up to 8 characters, no parentheses"),
		("M2,K3", "A box has one signal name an output at most")):
	assert re.search(r"fp elec: sigset SW K=" + re.escape(v) + ": " + why, log), v
# The import the same
assert dump("imported") == dump("twice"), (dump("imported"), dump("twice"))
print("kept through a group added before it and its loads changed; typed, written to a group, released; the legend sorted and marked; the warnings; the refusals; the import")
PY
echo "PASS: signal names kept, typed, released and warned of; the legend; the export"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/keep.png $t/kept.png $t/two.png $t/legend.png $t/twice.png"; fi
