#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/pause.lua apps/floorplanner/main/client_lua/electrical.lua
# [FP_ELEC_LOOP_ASK] A run drawn with the Run tool that would make a loop
# asks: the twins' case's circuit 1 (board - J1 - J2 - Lamp A), a second
# J2 - J1 drawn: "Delete the other run" or "Don't add"; Don't add, a press
# off the dialog, Esc and Enter (Don't add the default) each leave the
# runs as they were; Delete the
# other run puts the new one in its place, one undo back. Lamp A - J1 (two
# runs on the loop): a button each. [FP_ELEC_NOFUSE] The listing's CSV has
# no Fuse line. A shot of each dialog (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_loop_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_loop; t=$CHECK_TMP
trap check_cleanup EXIT
# The view 4500 mm tall in 900 px about (3000, 2000): x z at 800 + (x -
# 3000) * 0.2, 450 - (z - 2000) * 0.2: J1 400 450, J2 1000 450, Lamp A
# 1120 250
click_at() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"
	echo "frames 2"; echo "mouse_up left"
}
# A run from (x1 y1) to (x2 y2) with the Run tool, the dialog waited for
ask() {
	echo "event fp_elec view 3000 2000 4500 erun 1"; echo "frames 5"
	click_at "$1" "$2"; echo "frames 3"; click_at "$3" "$4"
	echo "wait_log 5000 Asked: $5"; echo "frames 5"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
click Button "Start editing"
sync 5000
C
	for w in "0 0 6000 0" "0 0 0 4000" "6000 0 6000 4000" "0 4000 6000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec twincase
wait_log 10000 fp elec: twincase
sync 5000
event fp_elec twins before
C
	q="The run J2 - J1 would make a loop in circuit 1"
	ask 1000 450 400 450 "$q"
	echo "screenshot $t/one.png"
	echo "click Button \"Don't add\""; echo "frames 5"; echo "sync 5000"
	echo "event fp_elec twins dont"
	ask 1000 450 400 450 "$q"
	click_at 800 80; echo "wait_log 5000 A press off the pause menu closes it"
	echo "sync 5000"; echo "event fp_elec twins outside"
	ask 1000 450 400 450 "$q"
	echo "keypress Escape"; echo "frames 5"; echo "sync 5000"
	echo "event fp_elec twins esc"
	ask 1000 450 400 450 "$q"
	echo "keypress Return"; echo "frames 5"; echo "sync 5000"
	echo "event fp_elec twins enter"
	ask 1000 450 400 450 "$q"
	echo 'click Button "Delete the other run"'
	echo "wait_log 5000 fp elec: run drawn done"; echo "sync 5000"
	echo "event fp_elec twins deleted"
	echo "event fp_elec undo"; echo "sync 5000"; echo "frames 3"
	echo "event fp_elec twins undone"
	ask 1120 250 400 450 "The run Lamp A - J1 would make a loop in circuit 1"
	echo "screenshot $t/two.png"
	echo "click Button \"Don't add\""; echo "frames 5"; echo "sync 5000"
	cat <<C
event fp_elec twins two
event fp_elec list
frames 5
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=loop timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t/u/exports/loop-electrical.csv" <<'PY' || fail "the loop ($t/f.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
def runs(tag):
	return sorted(re.findall(r"fp elec twins %s: (.+?) \|" % tag, log))
before = runs("before")
assert len(before) == 8 and "J1-J2 c1" in before, before
for tag in ("dont", "outside", "esc", "enter", "two", "undone"):
	assert runs(tag) == before, (tag, runs(tag), before)
deleted = runs("deleted")
assert deleted == sorted([r for r in before if r != "J1-J2 c1"] + ["J2-J1 c1"]), deleted
# The buttons: the user's two with one run on the loop, a run each with two
asks = re.findall(r"Asked: [^|\n]*\| ([^\n]*)", log)
one = "Delete the other run; Don't add"
assert asks == [one] * 5 + ["Delete the run J1 - J2; Delete the run J2 - Lamp A; Don't add"], asks
csv = open(sys.argv[2]).read()
assert csv.startswith("kind,") and "\nFuse," not in csv, csv
print("dialogs %d; runs kept by Don't add, a press off, Esc, Enter; deleted %s; undone" %
		(len(asks), deleted))
PY
echo "PASS: a loop asks; Don't add, off, Esc and Enter keep the runs; Delete the other run in one undo step; no Fuse line"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/one.png $t/two.png"; fi
