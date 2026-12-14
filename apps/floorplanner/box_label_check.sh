#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-06)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_BOX_LABEL] A box's label, on electrical_check.sh's case. Run 1
# builds the case; its save's boxes lose their label field (a plan from
# before it) and run 2 opens it: every box's name as in run 1. Then J1
# labelled K1 by typing in its panel's Label field, KJ J1, the board B,
# both kitchen lamps K (circuit 2) and Desk 1 K1 (circuit 3); Data 1, its
# run gone, D1 and its own name taken away. The View panel's "Box label"
# alone: "1-K1", "2-J1", "1,2,3-B Main board" (a board's name always),
# "D1", "2-K" twice, "3-K1", [FP_AUTO_BOX_LABEL] the unlabelled boxes'
# auto labels "<circuit>-*<id>" ("1-*<id>", "3-*<id>"); with "Box name"
# too: "1-K1 J1", "2-K Kitchen 1", "D1" (no generated name after a
# label), the unlabelled boxes' "<circuit>-*<id> <name>", SW W's, its
# name taken away, "1-*<id>" alone (not "switch box <id>"). A run's
# panel line and a box's
# panel line (el.box_name, E.elec_name) with the labels; two warnings
# ([FP_BOX_LABEL_UNIQUE] a label anywhere in the plan): the kitchen's K
# (one circuit) and K1 of J1 and Desk 1 (circuits 1 and 3); none of the
# auto labels. Unchecked boxes out of it:
# SW K (circuit 2) unchecked and labelled K, the kitchen's warning as
# before, not naming it; Desk 2 unchecked and labelled K, none of it.
# Both warnings hidden (Not now), then SW K checked again: a warning of
# three boxes, shown (its hide key the boxes' too), K1's still hidden.
# Before those, Data 1 (on no run) labelled K a while: a third box of the
# kitchen's. The labels in the save.
# [FP_LABEL_PLUS] After K1, six unlabelled boxes labelled by typing: "H30+"
# gives H30, "H31" as typed, "H30+" again H32, "H+" H1, "H01+" H01 (the
# labels compared as typed) and again H02; their labels taken away.
# Shots (KEEP_TMP=1 keeps them): both views and the panel.
#   apps/floorplanner/box_label_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_box_label; t=$CHECK_TMP
cd "$here/Build"
check_build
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
event fp_elec where before
quit
C
} > "$t/cmds1"
lab() {
	echo "event fp_elec boxlabel $1"; echo "wait_log 5000 fp elec: boxlabel $1 done"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_elec where old
event fp_elec view 4500 3500 9000 select
frames 5
event fp_elec pick J1
frames 5
click LineEdit "" 1540 172
frames 3
text K1
keypress Return
sync 5000
frames 5
screenshot $t/panel.png
C
	for c in "Living A=H30+" "Living B=H31" "SJ=H30+" "SW E=H+" "SW S=H01+" "Outlet S=H01+"; do
		printf '%s\n' "event fp_elec pick ${c%%=*}" "frames 5" 'click LineEdit "" 1540 172' \
			"frames 3" "text ${c#*=}" "keypress Return" "sync 5000" "event fp_elec sel plus"
	done
	for n in "Living A" "Living B" SJ "SW E" "SW S" "Outlet S"; do lab "$n="; done
	cat <<C
event fp_elec delete Data 2
wait_log 5000 fp elec: delete Data 2 done
C
	lab "KJ=J1"; lab "Main board=B"; lab "Kitchen 1=K"; lab "Kitchen 2=K"
	lab "Desk 1=K1"; lab "Data 1=K"
	echo "event fp_elec labelwarn offrun"
	lab "Data 1=D1"
	cat <<C
event fp_elec signame Data 1=
wait_log 5000 fp elec: signame Data 1= done
event fp_elec ids
event fp_elec signame SW W=
wait_log 5000 fp elec: signame SW W= done
event fp_elec viewset el_labels 256
wait_log 5000 fp elec: viewset el_labels 256
event fp_elec viewset el_text 100
wait_log 5000 fp elec: viewset el_text 100
sync 5000
frames 5
event fp_elec texts label
screenshot $t/label.png
event fp_elec viewset el_labels 288
wait_log 5000 fp elec: viewset el_labels 288
sync 5000
frames 5
event fp_elec texts both
screenshot $t/both.png
event fp_elec warnings lbl
event fp_elec boxset SW K unchecked 1
wait_log 5000 fp elec: boxset SW K unchecked 1 done
event fp_elec boxset Desk 2 unchecked 1
wait_log 5000 fp elec: boxset Desk 2 unchecked 1 done
C
	lab "SW K=K"; lab "Desk 2=K"
	cat <<C
event fp_elec labelwarn unchecked hide
event fp_elec boxset SW K unchecked 0
wait_log 5000 fp elec: boxset SW K unchecked 0 done
event fp_elec labelwarn joined
event fp_elec pickrun KJ|Kitchen 1
frames 5
event fp_elec shown run 2-J1 KJ - 2-K Kitchen 1
event fp_elec pick J1
frames 5
event fp_elec shown box junction box '1-K1 J1'
quit
C
} > "$t/cmds2"
for run in 1 2; do
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=lab timeout 240 bin/buildat \
		-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds$run" > "$t/f$run.log" 2>&1 ||
		fail "drive $run ($t/f$run.log: $(grep -a "Command sequence failed" "$t/f$run.log" | tail -1))"
	if grep -aq "stack traceback\|Crash: SIG" "$t/f$run.log"; then
		fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f$run.log")"
	fi
	[ $run = 2 ] && break
	# The plan from before labels: no ebox has the field
	python3 -I - "$t" strip <<'PY' || fail "the save's labels taken away"
import sqlite3, struct, sys
t, phase = sys.argv[1:3]
db = sqlite3.connect(t + "/u/apps/floorplanner/saves/lab/save.sqlite")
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
def s(b):
	b = b.encode()
	return struct.pack("<Q", len(b)) + b
def pack(e):
	i, n = lambda v: struct.pack("<i", v), lambda v: struct.pack("<Q", len(v))
	return (b"\x01" + i(e["id"]) + s(e["type"]) + n(e["ints"]) +
		b"".join(s(k) + i(v) for k, v in sorted(e["ints"].items())) + n(e["strs"]) +
		b"".join(s(k) + s(v) for k, v in sorted(e["strs"].items())) + n(e["lists"]) +
		b"".join(s(k) + n(v) + b"".join(map(i, v)) for k, v in sorted(e["lists"].items())))
n = 0
for k, v in list(db.execute("select key, value from store where store = 'main' and key like 'e/%'")):
	e = unpack(v)
	if e["type"] == "ebox":
		assert e["strs"].pop("label") == "", e
		assert pack(e) != v and len(pack(e)) == len(v) - 8 - 5 - 8, e
		db.execute("update store set value = ? where store = 'main' and key = ?", (pack(e), k))
		n += 1
db.commit()
assert n == 17, n
print("ok: %d boxes saved without a label field" % n)
PY
done
cat "$t/f1.log" "$t/f2.log" > "$t/all.log"
python3 -I - "$t/all.log" "$t/u/apps/floorplanner/saves/lab/save.sqlite" <<'PY' || fail "the labels ($t/f1.log, $t/f2.log)"
import re, sqlite3, sys
log = open(sys.argv[1], errors="replace").read()
def lines(cmd, tag):
	return re.findall(r"fp elec " + cmd + " " + tag + r": ([^\n]*)", log)
# An old plan's boxes as before
before, old = lines("where", "before"), lines("where", "old")
assert len(before) == 32 and old == before, (before, old)
# Box label alone; with Box name. The texts' "/" a line break. The
# unlabelled boxes' auto labels: their circuits, "*" and their ids
ids = dict(re.findall(r"fp elec ids: ([^\n]*) = (\d+)", log))
# ([FP_PDF_TABLE_EXISTING] after their circuits, "1-*<id>")
names = {"Desk 2": 3, "Living A": 1, "Living B": 1, "Outlet S": 3, "SJ": 3, "SW E": 1,
	"SW K": 2, "SW S": 3, "SW W": 1}
auto = lambda n: "%d-*%s" % (names[n], ids[n])
# ([FP_ELEC_CHECKS_CUT] and the cut board runs' circuit numbers)
cut = ["1", "2", "3"]
want = sorted(cut + ["1,2,3-B Main board", "1-K1", "2-J1", "2-K", "2-K", "3-K1", "D1"] +
	[auto(n) for n in names])
got = sorted(l for l in lines("texts", "label") if not l.startswith("lines "))
assert got == want, got
want = sorted(cut + ["1,2,3-B Main board", "1-K1 J1", "2-J1 KJ", "2-K Kitchen 1",
	"2-K Kitchen 2", "3-K1 Desk 1", "D1", auto("SW W")] +
	["%s %s" % (auto(n), n) for n in names if n != "SW W"])
got = sorted(l for l in lines("texts", "both") if not l.startswith("lines "))
assert got == want, got
# The lists' and the panel's names
shown = dict(re.findall(r"fp elec shown \w+: ([^\n]*) = (\d+)", log))
assert shown == {"2-J1 KJ - 2-K Kitchen 1": "1", "junction box '1-K1 J1'": "1"}, shown
# The label warnings: the kitchen's K on one circuit, K1 over two
k2 = "Label K on 2 boxes: 2-K Kitchen 1, 2-K Kitchen 2"
k1 = "Label K1 on 2 boxes: 1-K1 J1, 3-K1 Desk 1"
w = sorted(l for l in lines("warnings", "lbl") if l.startswith("box_label"))
assert w == sorted(["box_label: " + k2, "box_label: " + k1]), w
# Unchecked boxes neither named in a clash nor making one; hidden, and
# shown again when a third box joins; a box on no run in one
lw = lambda tag: sorted(lines("labelwarn", tag))
assert lw("unchecked") == sorted(["2", "hidden " + k1, "hidden " + k2]), lw("unchecked")
k3 = "Label K on 3 boxes: 2-K Kitchen 1, 2-K Kitchen 2, 2-K SW K"
assert lw("joined") == sorted(["2", "hidden " + k1, "shown " + k3]), lw("joined")
k4 = "Label K on 3 boxes: 2-K Kitchen 1, 2-K Kitchen 2, K Data 1"
assert lw("offrun") == sorted(["2", "shown " + k1, "shown " + k4]), lw("offrun")
# [FP_LABEL_PLUS] Typed "H30+" (H30 free), "H31", "H30+" (H30..H31
# taken), "H+", "H01+" (H1 is not H01), "H01+" again
plus = [l.split(" height ")[0] for l in lines("sel", "plus")]
assert plus == ["1-H30 Living A", "1-H31 Living B", "3-H32 SJ", "1-H1 SW E",
	"3-H01 SW S", "3-H02 Outlet S"], plus
# Saved
db = sqlite3.connect(sys.argv[2])
blob = b"".join(v for _, v in db.execute("select key, value from store where store = 'main' and key like 'e/%'"))
for l in ["K1", "J1", "B", "K", "D1"]:
	assert b"\x05\x00\x00\x00\x00\x00\x00\x00label" + bytes([len(l)]) + b"\x00" * 7 + l.encode() in blob, l
print("ok: an old plan as before; the labels typed and set (a trailing + the next free number), drawn alone and with names (the unlabelled boxes' auto labels), in the lists, warned of twice in the plan (unchecked boxes not), saved")
PY
echo "PASS: a box's label: an old plan unchanged, the view's two formats (auto labels too), the lists, the warning, the save"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/panel.png $t/label.png $t/both.png"; fi
