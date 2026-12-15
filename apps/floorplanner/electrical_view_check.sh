#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-29)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/main/client_data/fp_dim.xml apps/floorplanner/main/client_data/fp_dim_objects.xml apps/floorplanner/main/client_data/fp_top.xml apps/floorplanner/main/client_data/fp_top_tech.xml apps/floorplanner/main/client_data/fp_top_text.xml apps/floorplanner/main/client_data/fp_top_text_tech.xml
# [FP_ELECTRICAL] (6) The Electrical view's View panel, on
# electrical_check.sh's case: an object whose top is 2 mm under the cut,
# under a ceiling box and its runs: the layer drawn over it, the object
# dimmed ([FP_EL_LAYERS_ON_TOP]); every label kind turned on and counted (a
# run's conductors, cable, circuit and length, a box's height, name and
# inserts, the legend's rows); each run's conductors in the labels'
# notation against a hand count; a symbol unit in plan mm measured on two
# shots, twice the pixels at twice the zoom, and the screen's 16 px the
# same at both; an object hidden (the floor's colour where it was, its
# edges too: [FP_EL_OBJECTS_HIDDEN]) and back; the panel's own controls
# clicked (a label toggle, the fold: folded to the tab's name, its
# controls gone, and open again, [FP_ELEC_TABS]); the settings
# exported with the plan and imported the same. The circuit filter (all,
# power, data, one circuit): the runs and labels drawn, the faint boxes,
# the legend, a box on no circuit, the setting's round trip. A 20 mm
# symbol unit on a shot. The junction box's empty circle. An outlet's
# symbol by count, one symbol with a stroke a socket, as wide as a single;
# a two-gang switch box's one symbol as wide as a single
# ([FP_MULTI_OUTLET_SYMBOLS]). The lamp points' thick X, the ceiling's
# tick and the wall's bar, the 3-phase outlet's slashes and N dot
# ([FP_SYMBOLS_LAMPS_3PH]), the ceiling's in a dashed circle
# ([FP_LAMP_POINT_DASHED]); a lamp box's lamp_sym 1 the lamp's circle and
# thick cross ([FP_LAMP_X_THICK]; on a wall the seinävalaisin's clipped
# circle and thick X), set
# by the panel's dropdown, refused at 2, copied by Add another, the Box
# tool's ceiling and wall lamp boxes, in the legend, saved and imported
# ([FP_LAMP_SYM_CHOICE]). The outlets' bodies at the wall, their
# strokes into the room ([FP_OUTLET_FLIP]). Boxes 200 mm
# apart on one wall, every label on: the label blocks overlapping one
# another or a symbol, without and with the avoidance; the unnamed box's
# name what the panels call it, one role text ([FP_ELEC_UX]). The
# notation and control groups not in the View panel with Conductors on, on
# the View panel's Signals tab ([FP_ELEC_SIGNALS_TAB], [FP_ELEC_TABS]).
# [FP_EL_FILL_MOUNTING] Each filled kind flush and surface: its body
# filled or not on the shot; a box in its circuit's colour, black on two
# circuits or none; a lamp's and a lamp point's dot on the side its
# feeding run comes in from (not its other run's, made first), filled
# flush, a circle surface, none on the other sides. Shots zoomed
# out, at one room, filtered, of the close boxes, of the Signals page,
# of a ceiling lamp_sym 1 lamp and of the fills (KEEP_TMP=1 keeps them).
# [FP_ELEC_VIEW_SCROLL] At 1280x720 the View tab, taller than the window,
# scrolled by the wheel to its last check, clicked twice.
#   apps/floorplanner/electrical_view_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_view; t=$CHECK_TMP
trap check_cleanup EXIT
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
frames 10
event fp_elec boardcut on
event fp_elec view 2000 1000 3000 select
frames 10
screenshot $t/cut_board.png
event fp_elec boardcut near
event fp_elec pickrun Main board|J1
frames 10
event fp_elec boardcut sel
screenshot $t/cut_sel.png
event fp_elec view 4500 3500 9000 select
frames 5
event fp_elec viewset el_cut 0
sync 5000
frames 5
event fp_elec boardcut off
event fp_elec object 3000 3200 2000 900 750
wait_log 5000 fp elec: object
sync 5000
event fp_elec view 2000 2000 3000 select
frames 10
screenshot $t/top_without.png
event fp_elec object 2000 2000 1000 800 1198
wait_log 5000 fp elec: object
sync 5000
event fp_elec view 2000 2000 3000 select
frames 10
screenshot $t/top.png
event fp_elec undo
sync 5000
event fp_elec view 4500 3500 9000 select
frames 10
event fp_elec probe default
screenshot $t/default.png
event fp_elec viewset el_labels 255
sync 5000
event fp_elec viewset el_sym 100
sync 5000
frames 5
event fp_elec probe all
event fp_elec notation
screenshot $t/all_out.png
event fp_elec view 3000 2000 4500 select
frames 10
screenshot $t/room.png
event fp_elec view 3000 5500 4000 select
frames 10
screenshot $t/study.png
event fp_elec viewset el_labels 0
sync 5000
event fp_elec view 2000 2000 6000 select
frames 10
event fp_elec probe z1
screenshot $t/z1.png
event fp_elec view 2000 2000 3000 select
frames 10
event fp_elec probe z2
screenshot $t/z2.png
event fp_elec viewset el_sym 0
sync 5000
frames 5
event fp_elec probe s2
event fp_elec view 2000 2000 6000 select
frames 10
event fp_elec probe s1
event fp_elec view 3000 3200 3000 select
frames 10
screenshot $t/obj_dim.png
event fp_elec viewset el_objects 3
sync 5000
frames 5
event fp_elec probe hidden
screenshot $t/obj_hidden.png
event fp_elec view 3000 3200 3000 select
frames 10
event fp_elec probe hidden2
screenshot $t/obj_hidden2.png
event fp_elec cam3d 3000 6000 -3000 0 -40
frames 5
event fp_elec probe left3d
event fp_elec view 3000 3200 3000 select
frames 10
event fp_elec viewset el_objects 0
sync 5000
event fp_elec viewset el_walls 0
sync 5000
event fp_elec viewset el_outline 0
sync 5000
frames 5
event fp_elec probe normal
screenshot $t/obj_normal.png
click Button "Conductors"
wait_log 5000 fp elec: view el_labels 1
sync 5000
click Button "▲"
frames 5
event fp_elec shown folded Symbol unit
screenshot $t/folded.png
click Button "View"
frames 5
event fp_elec shown opened Symbol unit
event fp_elec probe clicked
event fp_elec viewset el_labels 255
sync 5000
event fp_elec viewset el_sym 100
sync 5000
event fp_elec view 4500 3500 9000 select
frames 5
event fp_elec probe f_all
event fp_elec shown view S(A): group A
event fp_elec shown view C: Kitchen 1 + Kitchen 2
click Button "Signals"
frames 5
event fp_elec shown tab S(A): group A
event fp_elec shown tab C: Kitchen 1 + Kitchen 2
screenshot $t/signals.png
click Button "View"
frames 3
C
	for f in "-1 power" "-2 data" "1 c1"; do
		set -- $f
		echo "event fp_elec viewset el_circuit $1"; echo "sync 5000"; echo "frames 5"
		echo "event fp_elec probe f_$2"; echo "screenshot $t/filter_$2.png"
	done
	cat <<C
event fp_elec viewset el_circuit 0
sync 5000
event fp_elec viewset el_labels 0
sync 5000
event fp_elec viewset el_sym 20
sync 5000
event fp_elec view 2000 2000 900 select
frames 10
event fp_elec probe u20
screenshot $t/u20.png
event fp_elec segs
event fp_elec viewset el_sym 50
sync 5000
event fp_elec viewset el_text 50
sync 5000
event fp_elec viewset el_labels 127
sync 5000
event fp_elec closecase
wait_log 10000 fp elec: closecase
sync 5000
event fp_elec viewset el_circuit -1
sync 5000
frames 5
event fp_elec probe g_power
event fp_elec viewset el_circuit -2
sync 5000
frames 5
event fp_elec probe g_data
event fp_elec viewset el_circuit 0
sync 5000
event fp_elec view 2300 700 1800 select
event fp_elec avoid 0
frames 5
event fp_elec probe before
screenshot $t/close_before.png
event fp_elec avoid 1
frames 5
event fp_elec probe after
screenshot $t/close_after.png
event fp_elec curves close50
event fp_elec viewset el_sym 100
sync 5000
frames 5
event fp_elec curves close100
screenshot $t/close_100.png
event fp_elec viewset el_sym 50
sync 5000
frames 5
event fp_elec viewset el_circuit 3
sync 5000
frames 5
event fp_elec probe f_c3
event fp_elec boxset Living B lamp_sym 2
wait_log 5000 fp elec: boxset Living B lamp_sym 2
event fp_elec pick Living B
frames 3
click DropDownList "fp_lamp_sym"
wait_log 3000 fp_lamp_sym open
frames 5
click Text "lamp"
sync 5000
frames 3
click Button "Add another like this"
frames 3
event fp_elec lampsym another
event fp_elec view 3000 1000 3000 ebox
frames 5
mouse_pos 796 450
frames 3
mouse_down left
frames 2
mouse_up left
wait_log 5000 fp elec: box placed
sync 5000
event fp_elec view 1500 4000 3000 ebox 9 0
frames 5
mouse_pos 796 450
frames 3
mouse_down left
frames 2
mouse_up left
wait_log 5000 fp elec: box placed
sync 5000
event fp_elec view 3000 1000 600 select
frames 5
screenshot $t/lamp.png
event fp_elec lampsym exported
event fp_elec settings exported
event fp_elec export
wait_log 10000 Exported to
event fp_elec viewset el_circuit 0
sync 5000
event fp_elec viewset el_labels 0
sync 5000
event fp_elec viewset el_sym 80
sync 5000
event fp_elec viewset el_warn 0
sync 5000
event fp_elec fillcase
wait_log 10000 fp elec: fillcase
sync 5000
event fp_elec view 7600 5500 3000 select
frames 10
event fp_elec fills
screenshot $t/fills.png
mouse_pos 558 705
frames 3
mouse_down left
frames 2
mouse_up left
frames 3
event fp_elec tool dotclick
event fp_elec boardcut fan
wait_log 10000 fp elec: boardfan
sync 5000
event fp_elec viewset el_sym 30
sync 5000
event fp_elec viewset el_text 40
sync 5000
event fp_elec viewset el_labels 54
sync 5000
event fp_elec viewset el_cut 1
sync 5000
event fp_elec view 4500 3500 9000 select
frames 10
event fp_elec boardcut fan_on
screenshot $t/fan.png
event fp_elec view 1300 700 1600 select
frames 10
screenshot $t/fan_board.png
event fp_elec view 3000 1000 1600 select
frames 10
screenshot $t/fan_far.png
event fp_elec view 500 300 1200 select
frames 10
screenshot $t/fan_mk.png
event fp_elec view 4500 3500 9000 select
event fp_elec viewset el_cut 0
sync 5000
frames 5
event fp_elec boardcut fan_off
event fp_elec circlab size
wait_log 10000 fp elec: circlab
sync 5000
event fp_elec viewset el_cut 1
sync 5000
event fp_elec viewset el_labels 3
sync 5000
event fp_elec view 3500 5500 4000 select
frames 10
event fp_elec circlab on
screenshot $t/circlab_on.png
event fp_elec viewset el_one_size 0
sync 5000
frames 5
event fp_elec circlab off
screenshot $t/circlab_off.png
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=elec timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
mkdir -p "$t/u2/exports"
cp "$t/u/exports/elec.fpplan" "$t/u2/exports/" || fail "no export ($t/f.log)"
cat > "$t/cmds2" <<C
wait_log 60000 Plans:
frames 10
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "elec.fpplan"
frames 5
click Button "Import"
wait_log 60000 Entered the plan
sync 5000
event fp_elec settings imported
event fp_elec lampsym imported
event fp_elec electrical 1
frames 5
screenshot $t/scroll_top.png
mouse_pos 150 400
frames 2
$(for i in $(seq 20); do printf 'mouse_wheel -1\nframes 2\n'; done)
frames 3
screenshot $t/scroll_end.png
click Button "Legend"
wait_log 5000 fp elec: view el_labels
frames 3
$(for i in $(seq 20); do printf 'mouse_wheel -1\nframes 2\n'; done)
frames 3
click Button "Legend"
wait_log 5000 fp elec: view el_labels
click Button "To buy"
wait_log 5000 fp elec: panel buy
frames 5
screenshot $t/scroll_buy.png
quit
C
# (at 1280x720: the View tab past the window's foot, [FP_ELEC_VIEW_SCROLL])
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1280x720 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c2" -D "$t/u2" -a app/floorplanner/play -c @"$t/cmds2" > "$t/f2.log" 2>&1 ||
	fail "the import ($t/f2.log: $(grep -a "Command sequence failed" "$t/f2.log" | tail -1))"
cat "$t/f.log" "$t/f2.log" > "$t/all.log"
python3 -I - "$t/all.log" "$t" <<'PY' || fail "the view's labels, sizes or dims ($t/f.log, $t/f2.log)"
import sys, re, math
from PIL import Image
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
def probe(tag):
	m = re.findall(r"fp elec probe " + tag + r": ([^\n]*)", log)
	assert m, ("no probe", tag)
	return m
def labels(tag):
	return dict((k, int(v)) for k, v in re.findall(r"(\w+) (\d+)", probe(tag)[0][len("labels "):]))
def sizes(tag):
	m = re.match(r"unit ([\d.]+) px, text ([\d.]+) px, walls dim ([\d.]+) (\w+), objects dim ([\d.]+) (\w+), outline (\d)", probe(tag)[1])
	assert m, probe(tag)
	return m.groups()
# [FP_BOARD_RUN_CUT] On by default; [FP_BOARD_RUN_MARK] a board run
# drawn nothing within 5 units of the board nor past its mark from its
# far box: one long arrowhead, a circle, its number (and with the cable
# on, the label: the fan of 10, at 30 mm units, the boxes named and
# their heights); a click on its leg,
# arrowhead, circle and label taking it; off: whole, no heads
def boardcut(tag):
	return {k: (o, int(n), int(f), int(h), int(g), int(x), p, lb) for k, o, n, f, h, g, x, p, lb in
		re.findall(r"fp elec boardcut " + tag + r": ([^:\n]+): (\w+) near (\d+) far (\d+) heads "
			r"(\d+) segs (\d+) texts (\d+) pick (\d+) label ([^\n]*)", log)}
for tag, n, texts in (("on", 3, 1), ("fan_on", 10, 2)):
	cuts = boardcut(tag)
	for k, v in cuts.items():
		if k.startswith("Main board-"):
			assert v[:4] == ("cut", 0, 0, 1) and v[4] >= 17 and v[5] == texts and v[6] == "1111", (tag, k, v)
			assert (v[7] != "-") == (texts == 2), (tag, k, v)
		else:
			assert v[0] == "whole" and v[3] == 0, (tag, k, v)
	assert sum(k.startswith("Main board-") for k in cuts) >= n, (tag, cuts)
print("board runs cut, the fan: %s" % sorted((k, v[7]) for k, v in boardcut("fan_on").items()
	if k.startswith("Main board-")))
# (the user's 40 mm text on 30 mm units: "25" inside the circle)
cn = re.search(r"fp elec boardcut fan_on circle ([\d.]+) number ([\d.]+)", log)
assert cn and float(cn[2]) < float(cn[1]), cn and cn.groups()
print("the fan's circle %s mm across, \"25\" %s mm wide" % cn.groups())
# (no box's label on a mark's circle)
for tag in ("on", "fan_on"):
	hit = re.search(r"fp elec boardcut " + tag + r" box labels on circles (\d+)", log)
	assert hit and hit[1] == "0", (tag, hit and hit[0])
# (the other runs' labels by their own curves as with the board runs
# whole: a mark's label no obstacle to them, its circle and arrowhead
# may be; Pass A-Pass B across Fan 1's mark)
def label_off(tag):
	return {k: (float(v), f) for k, v, f in
		re.findall(r"fp elec boardcut " + tag + r" label off (.+?) ([\d.]+) fell (\w+)", log)}
lon, loff = label_off("fan_on"), label_off("fan_off")
assert "Pass A-Pass B" in lon and lon["Pass A-Pass B"][0] < 4, lon
# (Side A-Side B's label where it is with the board runs whole: Mk's
# label, its first spot on Mk's mark, not taking its spot)
side = dict(re.findall(r"fp elec boardcut (fan_on|fan_off) side label at ([^\n]+)", log))
assert len(side) == 2 and side["fan_on"] == side["fan_off"] != "", side
# [FP_CIRCUIT_LABELS] Circuit 3 (board-SJ, SJ on to SW S and Desk 1
# with a signal, to Outlet S plain, Desk 1-Desk 2 made a size over): with
# one size a circuit, the size on the mark, Desk 1-Desk 2's its own, the
# signal runs their S(D) without PE, N, L1, Outlet S's nothing; off,
# every run its size
cl = {tag: dict(((a, (o, c, m)) for a, o, c, m in
	re.findall(r"fp elec circlab " + tag + r": (.+?): over '(.*?)' cond '(.*?)' mark '(.*?)'", log)))
	for tag in ("on", "off")}
on, off = cl["on"], cl["off"]
assert len(on) == 5 and len(off) == 5, cl
assert "mm2" in on["Main board-SJ"][2], on
assert "mm2" in on["Desk 1-Desk 2"][0], on
for k in ("SJ-SW S", "SJ-Desk 1"):
	assert on[k][0] == "" and "S(" in on[k][1] and "PE" not in on[k][1] and "L1" not in on[k][1], (k, on)
assert on["SJ-Outlet S"][:2] == ("", ""), on
for k, v in off.items():
	assert "mm2" in (v[2] if k == "Main board-SJ" else v[0]), (k, off)
print("one size a circuit: %s; off: %s" % (sorted(on.items()), sorted(off.items())))
fell_on = {k for k, v in lon.items() if v[1] != "nil"}
assert fell_on <= {k for k, v in loff.items() if v[1] != "nil"}, (lon, loff)
print("the other runs' labels fallen, the board runs cut: %s; whole: %s" % (sorted(fell_on),
	sorted(k for k, v in loff.items() if v[1] != "nil")))
off = boardcut("off")
assert len(off) == len(boardcut("on")) and all(v[0] == "whole" and v[3] == 0 for v in off.values()), off
assert all(v[6] == "1" for k, v in off.items() if k.startswith("Main board-")), off
# (a selected cut run drawn whole: more of the screen's lines)
nl = dict(re.findall(r"fp elec boardcut (\w+) lines (\d+)", log))
assert int(nl["sel"]) > int(nl["near"]), nl
# The defaults: the circuit numbers only, the board's name (as before)
assert labels("default") == dict(conductors=0, cable=0, circuit=15, length=0, height=0, name=1, inserts=0, legend=0), labels("default")
assert sizes("default")[2:] == ("0.75", "true", "0.60", "true", "1"), sizes("default")
# Everything on: 15 runs, 17 boxes (10 on walls, 4 switches), the legend:
# a title, 8 symbols (board, junction, three outlets (Schuko x2 its
# own), 1-way and 2-way switches, lamp), 2 colours, 2 lines, ticks, 2
# notation rows, 4 groups
# and the line saying what an automatic signal name's "*" means
# ([FP_EL_SIGNAL_NAMES]), 4 circuits
assert labels("all") == dict(conductors=15, cable=15, circuit=15, length=15, height=10, name=17, inserts=4, legend=25), labels("all")
# The notation by hand (electrical_check's derivation): A, B the living
# room's lamps, C the desks, D the kitchen's lamps (groups by their loads' ids)
nota = dict(re.findall(r"fp elec notation: ([^:\n]+): ([^\n]*)", log))
want = {"Main board-J1": "PE N L1", "J1-SW W": "L1 2T(A) 2T(B)",
	"J1-Living A": "PE N 2T(A) 2T(B)", "Living A-Living B": "PE N 2T(A) 2T(B) S(A)",
	"Living B-SW E": "2T(A) 2T(B) S(A) S(B)", "Main board-KJ": "PE N L1",
	"KJ-Kitchen 1": "PE N S(C)", "KJ-Kitchen 2": "PE N S(C)", "KJ-SW K": "L1 S(C)",
	"Main board-SJ": "PE N L1", "SJ-SW S": "L1 S(D)", "SJ-Desk 1": "PE N S(D)",
	"Desk 1-Desk 2": "PE N S(D)", "SJ-Outlet S": "PE N L1", "Data 1-Data 2": "data 1",
	"group A": "Living A", "group B": "Living B", "group C": "Kitchen 1 + Kitchen 2",
	"group D": "Desk 1 + Desk 2"}
for k in sorted(set(want) | set(nota)):
	if want.get(k) != nota.get(k):
		print("notation %s: got %r, want %r" % (k, nota.get(k), want.get(k)))
assert nota == want
# 100 mm a unit: 15 px at 6000 mm in 900 px, 30 at 3000; the screen's 16
# at both
u1, u2 = float(sizes("z1")[0]), float(sizes("z2")[0])
assert abs(u1 - 15) < 0.01 and abs(u2 - 30) < 0.01, (u1, u2)
assert float(sizes("s1")[0]) == 16 and float(sizes("s2")[0]) == 16, (sizes("s1"), sizes("s2"))
# On the shots: Living A's lamp at (2000, 2000), the view's middle; its
# symbol's pixels' extent in its circuit's red (217, 51, 26: its runs',
# which leave it east and west at 25° at most, so in the rows 0.65
# units or more off its middle, within 1.25 units of it), 1.9 units
# across (the kruunuvalopiste's X and its tick, [FP_SYMBOLS_LAMPS_3PH],
# in its dashed circle, [FP_LAMP_POINT_DASHED]: there the dashes from
# 37.5° to 52.5°, so 2 x 1.2 x cos 37.5°; past the X alone's 1.78 units)
def lamp(png, u):
	im = Image.open(png).convert("RGB")
	w, h = im.size
	xs = []
	for y in range(h // 2 - int(1.6 * u), h // 2 + int(1.6 * u) + 1):
		for x in range(w // 2 - int(1.25 * u), w // 2 + int(1.25 * u) + 1):
			r, g, b = im.getpixel((x, y))
			if abs(y - h // 2) >= 0.65 * u and abs(r - 217) < 12 and abs(g - 51) < 12 and abs(b - 26) < 12:
				xs.append(x)
	assert xs, png
	return max(xs) - min(xs) + 1
p1, p2 = lamp(t + "/z1.png", 15), lamp(t + "/z2.png", 30)
print("the lamp %d px across at 6000 mm, %d at 3000 (%.2f)" % (p1, p2, p2 / p1))
assert 26 <= p1 <= 32 and 1.85 <= p2 / p1 <= 2.15, (p1, p2)
# Objects: dim (the walls' 0.75, then 0.6), hidden (not drawn: no dim of
# their own), normal (no dims at all, no outlines)
assert sizes("hidden")[2:] == ("0.75", "true", "0.00", "false", "1"), sizes("hidden")
assert sizes("normal")[2:] == ("0.00", "false", "0.00", "false", "0"), sizes("normal")
obj = re.search(r"fp elec probe hidden: object at (-?\d+) (-?\d+)", log)
assert obj and abs(int(obj.group(1)) - 3000) < 1100 and abs(int(obj.group(2)) - 3200) < 1100, obj
# The shot's middle is (3000, 3200), the object's (the instance's x, z
# its corner or its middle: its own middle from the probe), 3000 mm tall
ox, oz = int(obj.group(1)), int(obj.group(2))
px, py = 800 + (ox - 3000) * 0.3, 450 - (oz - 3200) * 0.3
def at(png):
	return Image.open(png).convert("RGB").getpixel((int(px), int(py)))
hid, dim, nor = at(t + "/obj_hidden.png"), at(t + "/obj_dim.png"), at(t + "/obj_normal.png")
print("the object's middle: dim %s, hidden %s, normal %s" % (dim, hid, nor))
assert sum(nor) < sum(dim), (dim, nor)
# [FP_EL_OBJECTS_HIDDEN] Hidden: the floor's colour (the median of 21
# pixels 20..40 px out from its right edge: a 100 mm grid line at most
# among them): its middle's median within 3 (no fill: one shown again
# was 7 lighter), across its right and bottom edges within 10 (no
# outline: the floor's grid lines are 8 darker, its 1 m line on the
# right edge); still after a rebuild (the view again: S.dirty); dim and
# back to normal: not. Its nodes: none on hidden, the mesh not the cap
# in 3D, both back in the plan view.
def off_floor(png):
	im = Image.open(png).convert("RGB")
	x, y = int(px), int(py)
	def median(pts):
		cs = [im.getpixel(p) for p in pts]
		return [sorted(c[i] for c in cs)[len(cs) // 2] for i in range(3)]
	ref = median([(x + 320 + d, y) for d in range(21)])
	mid = median([(x - 10 + d, y) for d in range(21)])
	pts = [(x + 300 + d, y) for d in range(-5, 6)] + \
			[(x, y + 135 + d) for d in range(-5, 6)]
	edges = max(abs(a - b) for p in pts for a, b in zip(im.getpixel(p), ref))
	return max(abs(a - b) for a, b in zip(mid, ref)), edges
oh, oh2, od, on = [off_floor(t + "/obj_%s.png" % s)
		for s in ("hidden", "hidden2", "dim", "normal")]
print("off the floor's colour on the object (middle, edges): hidden %s, after a rebuild %s, dim %s, normal %s" %
		(oh, oh2, od, on))
assert all(m <= 3 and e <= 10 for m, e in (oh, oh2)), (oh, oh2)
assert all(m > 3 and e > 10 for m, e in (od, on)), (od, on)
def nodes(tag):
	m = re.search(r"fp elec probe " + tag + r": object nodes on (\d+) of (\d+)", log)
	return m and (int(m.group(1)), int(m.group(2)))
print("object nodes on: hidden %s, after a rebuild %s, in 3D %s, normal %s" %
		(nodes("hidden"), nodes("hidden2"), nodes("left3d"), nodes("normal")))
assert nodes("hidden") == (0, 2) and nodes("hidden2") == (0, 2), (nodes("hidden"), nodes("hidden2"))
assert nodes("left3d") == (1, 2) and nodes("normal") == (2, 2), (nodes("left3d"), nodes("normal"))
# [FP_EL_LAYERS_ON_TOP] An object at Living A's lamp, 1000 x 800, its top
# 2 mm under the cut (1198: between the dims at 2.5 mm and the camera's
# near plane at 1 mm), under the lamp and its runs (the shot's middle,
# 0.3 px a mm): the lamp symbol's red pixels (its 40 px square, its runs'
# through it too) and the runs' red ones (and their circuit number's) in
# the object's rect, each
# as many as without it; its top the dims' colour, as the 750 mm
# object's (a patch clear of the notices), not its own grey (it drew
# over the layer, undimmed)
def patch(png, x0, x1, y0, y1):
	im = Image.open(png).convert("RGB")
	return [im.getpixel((x, y)) for y in range(y0, y1) for x in range(x0, x1)]
def lamp_px(png):
	return sum(p[0] - p[2] > 80 for p in patch(png, 780, 820, 430, 470))
def run_px(png):
	return sum(p[0] - p[2] > 80 for p in patch(png, 652, 948, 332, 568))
def median(ps):
	return [sorted(p[i] for p in ps)[len(ps) // 2] for i in range(3)]
lw, lt = lamp_px(t + "/top_without.png"), lamp_px(t + "/top.png")
rw, rt = run_px(t + "/top_without.png"), run_px(t + "/top.png")
top = median(patch(t + "/top.png", 670, 760, 490, 560))
low = median(patch(t + "/top.png", 1250, 1390, 100, 200))
print("an object 2 mm under the cut: the lamp's pixels over it %d (%d without it), the runs' %d (%d); its top %s, the low object's %s" %
		(lt, lw, rt, rw, top, low))
assert lw > 30 and lt >= 0.9 * lw, ("the lamp symbol", lw, lt)
assert rw > 100 and rt >= 0.9 * rw, ("the runs", rw, rt)
assert max(abs(a - b) for a, b in zip(top, low)) <= 4, ("the object's dim", top, low)
# The panel's toggle: Conductors on, by the click; folded and opened
assert labels("clicked")["conductors"] == 15 and labels("clicked")["cable"] == 0, labels("clicked")
# The settings, exported and imported
ex = re.search(r"fp elec settings exported: ([^\n]*)", log).group(1)
im = re.search(r"fp elec settings imported: ([^\n]*)", log)
assert ex == "el_sym=50 el_text=50 el_objects=0 el_walls=0 el_outline=0 el_labels=127 el_circuit=3", ex
# (a viewer's line adds " plan: " and the plan's own, the same here)
assert im and im.group(1).split(" plan: ")[0] == ex, (ex, im and im.group(1))
assert all(p == ex for p in im.group(1).split(" plan: ")[1:]), (ex, im.group(1))
# **The circuit filter**: runs drawn, faint boxes (17: 6 on circuit 1, 2
# data), the labels of the shown only, the legend's circuits and groups
# (and the "*" line where a shown group's name is automatic)
def place(tag):
	m = re.search(r"fp elec probe " + tag + r": filter (-?\d+), runs (\d+), faint (\d+), blocks (\d+), overlaps (\d+) (\d+), in view (\d+) (\d+), role texts (\d+)", log)
	assert m, ("no place", tag)
	return [int(v) for v in m.groups()]
for tag, f, runs, faint, lab in [
		("f_all", 0, 15, 0, dict(conductors=15, cable=15, circuit=15, length=15, height=10, name=17, inserts=4, legend=25)),
		("f_power", -1, 14, 2, dict(conductors=14, cable=14, circuit=14, length=14, height=8, name=15, inserts=4, legend=23)),
		("f_data", -2, 1, 15, dict(conductors=1, cable=1, circuit=1, length=1, height=2, name=2, inserts=0, legend=10)),
		("f_c1", 1, 5, 11, dict(conductors=5, cable=5, circuit=5, length=5, height=3, name=6, inserts=2, legend=16))]:
	p = place(tag)
	print("filter %s: %d runs, %d faint, labels %s" % (tag, p[1], p[2], labels(tag)))
	assert p[:3] == [f, runs, faint], (tag, p)
	assert labels(tag) == lab, (tag, labels(tag))
# With the close case's 6 boxes (23), circuit 7's 4 runs: a box on no
# circuit power (Lone P), an RJ45 one data (Lone D); circuit 3's 6 boxes
for tag, want in [("g_power", [-1, 18, 3]), ("g_data", [-2, 1, 20]), ("f_c3", [3, 5, 17])]:
	assert place(tag)[:3] == want, (tag, place(tag))
# A 20 mm unit: the lamp 1.9 units across (as above), 38 px at 1 mm a
# pixel
p20 = lamp(t + "/u20.png", 20)
print("a 20 mm unit: the lamp %d px across (38 wanted), the probe's unit %s px" % (p20, sizes("u20")[0]))
assert abs(float(sizes("u20")[0]) - 20) < 0.01 and 36 <= p20 <= 42, (p20, sizes("u20"))
# **The junction box an empty circle**: its 12 lines, no inner circle (6)
segs = re.findall(r"fp elec segs: junction wall (\d): (\d+)", log)
assert segs == [("1", "12"), ("0", "12")], segs
# **An outlet one symbol whatever its count** ([FP_MULTI_OUTLET_SYMBOLS]):
# a stroke (Schuko) or stub (data) a socket on the one half circle
# (rectangle), each kind's frame the same at every count (from the wall,
# 0). A two-gang switch box one symbol as wide as a single 2-way: the
# series switch a 1-way's lever more, as deep as a 1-way; with a 2-way
# gang the 2-way's frame, two slashes a 2-way gang; with an intermediate
# gang two symbols
fr = dict((m[0], (int(m[1]), m[2], m[3])) for m in
	re.findall(r"fp elec segs: ([^:]+): (\d+), ([\d.]+) ([\d.]+)", log))
print("symbol frames (lines, width, depth):", fr)
for o, base, w, d in (("0", 10, "2.60", "1.60"), ("1", 4, "2.00", "1.60")):
	for c in range(1, 5):
		assert fr["outlet %s x%d" % (o, c)] == (base + c, w, d), (o, c, fr)
one, two = fr["switch 1-way"], fr["switch 2-way (vaihto)"]
assert fr["switch 1-way+1-way"] == (one[0] + 2, two[1], one[2]), fr
assert fr["switch 2-way (vaihto)+1-way"] == (two[0] + 2,) + two[1:], fr
assert fr["switch 2-way (vaihto)+2-way (vaihto)"] == (two[0] + 4,) + two[1:], fr
assert float(fr["switch 1-way+intermediate (risti)"][1]) > float(two[1]) + 1, fr
# Where the parts are (v from the wall's face): a Schuko's flat side on
# the wall, its earth bar, its widest level line, at the half circle's
# room side, farther out than its other level lines; a double's two
# strokes apart at the symbol's room edge, one each side, from the half
# circle ([FP_OUTLET_FLIP]); a data outlet's rectangle on the wall, its
# stubs from it into the room; a 1-way + 2-way box's two slashes (0.6
# long) on the room side's lever (past the circle's middle, v 1)
ln = dict((m[0], [tuple(map(float, l.rstrip("t").split(","))) + (l.endswith("t"),)
	for l in m[1].split()]) for m in re.findall(r"fp elec lines: ([^:]+): ([^\n]*)", log))
s1 = ln["outlet 0 x1"]
level = [l for l in s1 if l[1] == l[3]]
bar = max(level, key=lambda l: abs(l[2] - l[0]))
arc = [l for l in s1 if l[1] != l[3] and max(l[1], l[3]) < 1.59]
assert abs(bar[1] - max(max(l[1], l[3]) for l in arc)) < 0.01, (bar, s1)
assert min(min(l[1], l[3]) for l in arc) == 0 and all(l[1] < bar[1] for l in level if l != bar), (bar, s1)
s2 = ln["outlet 0 x2"]
ends = sorted(x for l in s2 for x, z in ((l[0], l[1]), (l[2], l[3])) if abs(z - 1.6) < 0.01)
assert len(ends) == 2 and ends[0] < -0.5 and ends[1] > 0.5, ends
# (the strokes' angles off the wall's normal: a double's V 34°, half the
# old 67°, the user's; the 3- and 4-gang fans as wide, the middle
# straight)
def stroke_angles(c):
	return sorted(math.degrees(math.atan2(l[2] - l[0], l[3] - l[1]))
		for l in ln["outlet 0 x%d" % c] if max(l[1], l[3]) > 1.59)
fan = {c: stroke_angles(c) for c in range(1, 5)}
v2 = fan[2][1] - fan[2][0]
assert fan[1] == [0] and 32 < v2 < 36 and abs(fan[2][0] + fan[2][1]) < 0.01, fan
assert all(len(fan[c]) == c and abs(fan[c][-1] - fan[c][0] - v2) < 0.01 for c in (3, 4)) and abs(fan[3][1]) < 0.01, fan
assert all(abs(math.hypot(l[0], l[1]) - 1) < 0.01 for l in s2 if max(l[1], l[3]) > 1.59), s2
dt = ln["outlet 1 x2"]
body = [l for l in dt if max(l[1], l[3]) <= 1]
assert len(body) == 4 and min(min(l[1], l[3]) for l in body) == 0, dt
assert all(min(l[1], l[3]) == 1 and max(l[1], l[3]) == 1.6 for l in dt if l not in body), dt
sl = [l for l in ln["switch 2-way (vaihto)+1-way"] if 0.57 < math.hypot(l[2] - l[0], l[3] - l[1]) < 0.63]
assert len(sl) == 2 and all((l[1] + l[3]) / 2 > 1 for l in sl), sl
# **Lamp points, a 3-phase outlet** ([FP_SYMBOLS_LAMPS_3PH]): a ceiling
# box's kruunuvalopiste an X of thick strokes, a thick tick across one
# leg near its end, in a thin dashed circle, the lamp's
# ([FP_LAMP_POINT_DASHED]: 12 dashes on the lamp's radius 1.2, as long as
# the gaps, one at each leg's end); a wall lamp box's seinävalopiste the
# X on a thin bar along the wall, longer than the X is wide, the X's wall
# side ends on it; a 3-phase outlet one symbol at every count, the
# Schuko's a unit deeper, the sheet's pm-02 turned ([FP_OUTLET_FLIP]): its
# stem from the earth bar into the room to the symbol's edge, four
# slashes across the stem, their far (-u) ends leaning away from the
# body, the one nearest the bar past the stem to the N dot (thick rings,
# around that slash's far end, clear of the bar)
th = dict(re.findall(r"fp elec segs: ([^:]+): \d+, [\d.]+ [\d.]+, thick (\d+)", log))
def length(l):
	return math.hypot(l[2] - l[0], l[3] - l[1])
ce = ln["ceiling"]
legs = [l for l in ce if length(l) > 2]
assert len(ce) == 15 and len(legs) == 2 and th["ceiling"] == "3", (ce, th)
t = [l for l in ce if l not in legs and l[4]][0]
mx, mz = (t[0] + t[2]) / 2, (t[1] + t[3]) / 2
leg = [l for l in legs if abs((l[2] - l[0]) * (t[2] - t[0]) + (l[3] - l[1]) * (t[3] - t[1])) < 1e-3]
assert len(leg) == 1 and abs(mx) > 0.5 and abs(abs(mx) - abs(mz)) < 0.01, (t, legs)
l = leg[0]
assert abs((l[2] - l[0]) * (mz - l[1]) - (l[3] - l[1]) * (mx - l[0])) < 1e-3, (t, l)
wl = ln["wall lamp"]
x = [l for l in wl if l[4]]
bar = [l for l in wl if not l[4]]
assert len(wl) == 3 and th["wall lamp"] == "2" and len(bar) == 1, (wl, th)
bar = bar[0]
assert bar[1] == bar[3] and abs(bar[2] - bar[0]) > max(abs(l[2] - l[0]) for l in x), wl
assert abs(min(min(l[1], l[3]) for l in x) - bar[1]) < 0.01 and bar[1] > 0, wl
# **A lamp box's symbol chosen** ([FP_LAMP_SYM_CHOICE]): lamp_sym 1 the
# lamp (valaisin). On the ceiling a thin circle (16 short lines on it)
# with a thick cross in it ([FP_LAMP_X_THICK]), the cross's legs its
# diameters at 45°;
# the lamp point's circle dashed, none on a wall. On a wall the sheet's
# seinävalaisin (pm-04): a bar along the wall as long as the circle is
# wide, a chord 0.75 r from the circle's middle, the arc (14 lines) only
# in front of it, its ends on the bar; the X's legs thick, from the bar
# through the middle to the arc
def ring(lines, cz):
	return [l for l in lines if length(l) < 0.5 and
		all(abs(math.hypot(x, z - cz) - 1.2) < 0.01 for x, z in ((l[0], l[1]), (l[2], l[3])))]
def xlegs(lines, cz):
	return [l for l in lines if abs(length(l) - 2.4) < 0.01 and abs(abs(l[2] - l[0]) - abs(l[3] - l[1])) < 0.01
		and abs((l[1] + l[3]) / 2 - cz) < 0.01 and abs(l[0] + l[2]) < 0.01]
cz = 0.2 + 0.75 * 1.2
dash = ring(ce, 0)
assert len(dash) == 12 and not any(l[4] for l in dash) and ring(wl, cz) == [], (ce, wl)
# (the dashes' middles 30° apart, one at each leg's end, the gaps as long)
mids = sorted(math.degrees(math.atan2(l[1] + l[3], l[0] + l[2])) % 360 for l in dash)
assert all(abs(m - (15 + 30 * k)) < 0.1 for k, m in enumerate(mids)), mids
assert all(abs(math.degrees(2 * math.asin(length(l) / 2.4)) - 15) < 0.1 for l in dash), dash
assert all(min(math.hypot((d[0] + d[2]) / 2 - x, (d[1] + d[3]) / 2 - z) for d in dash) < 0.02
	for l in legs for x, z in ((l[0], l[1]), (l[2], l[3]))), (legs, dash)
c1, w1 = ln["ceiling 1"], ln["wall lamp 1"]
assert len(c1) == 18 and len(ring(c1, 0)) == 16 and len(xlegs(c1, 0)) == 2 and th["ceiling 1"] == "2", c1
assert all(l[4] for l in xlegs(c1, 0)) and not any(l[4] for l in ring(c1, 0)), c1
arc = ring(w1, cz)
bar = [l for l in w1 if l[1] == l[3] and not l[4]]
legs = [l for l in w1 if l[4]]
assert len(w1) == 17 and len(arc) == 14 and len(bar) == 1 and len(legs) == 2 and th["wall lamp 1"] == "2", w1
bar = bar[0]
assert abs(bar[1] - 0.2) < 0.01 and abs(min(bar[0], bar[2]) + 1.2) < 0.01 and abs(max(bar[0], bar[2]) - 1.2) < 0.01, bar
ends = [z for l in arc for z in (l[1], l[3])]
assert min(ends) > 0.19 and sum(abs(z - 0.2) < 0.01 for z in ends) == 2, arc
for l in legs:
	(wx, wz), (rx, rz) = sorted(((l[0], l[1]), (l[2], l[3])), key=lambda p: p[1])
	assert abs(wz - 0.2) < 0.01 and abs(wx) < 1.2 and abs(math.hypot(rx, rz - cz) - 1.2) < 0.01, l
	assert abs((rx - wx) * (cz - wz) - (rz - wz) * (0 - wx)) < 5e-3, l
# (in the plan: Living B set to 1 by its panel's Symbol dropdown, 2
# refused; Add another like this the Box tool's ceiling box with 1, a
# ceiling box put by it and a wall lamp box after it, both 1: drawn as
# 18 lines with 2 thick and as 17 with 2 thick, Living A's lamp point 15 with 3
# thick, each and its flush dot ([FP_EL_FILL_MOUNTING]: a fill and its 12
# lines round it); the legend a row a symbol in use; saved and imported
# the same)
assert re.search(r"fp elec: boxset Living B lamp_sym 2: ebox.lamp_sym out of range", log)
assert "tool ebox, role 4, lamp_sym 1" in re.findall(r"fp elec lampsym another: ([^\n]*)", log), log
ls = {tag: [l for l in re.findall(r"fp elec lampsym %s: ([^\n]*)" % tag, log) if not l.startswith("tool ")]
	for tag in ("exported", "imported")}
print("\n".join(ls["exported"]))
for w in ("ceiling Living A: lamp_sym 0, lines 28, thick 3, fills 1",
		"ceiling Living B: lamp_sym 1, lines 31, thick 2, fills 1",
		"ceiling unnamed: lamp_sym 1, lines 31, thick 2, fills 1",
		"wall lamp unnamed: lamp_sym 1, lines 30, thick 2, fills 1",
		"legend lamp point (kruunuvalopiste)", "legend lamp (valaisin)", "legend wall lamp (seinävalaisin)"):
	assert w in ls["exported"], (w, ls)
assert ls["imported"] == ls["exported"], ls
for c in range(1, 5):
	assert fr["outlet 2 x%d" % c] == fr["outlet 2 x1"], fr
assert fr["outlet 2 x1"][1] == fr["outlet 0 x1"][1], fr
assert abs(float(fr["outlet 2 x1"][2]) - float(fr["outlet 0 x1"][2]) - 1) < 0.01, fr
s3 = ln["outlet 2 x1"]
bar = max((l for l in s3 if l[1] == l[3]), key=lambda l: abs(l[2] - l[0]))
depth = float(fr["outlet 2 x1"][2])
stem = [l for l in s3 if l[0] == l[2] == 0]
assert len(stem) == 1 and min(stem[0][1], stem[0][3]) == bar[1] and max(stem[0][1], stem[0][3]) == depth, (stem, bar)
sl = [l for l in s3 if l[0] * l[2] < 0 and l[1] != l[3] and not l[4]]
cross = sorted((l[1] - l[0] * (l[3] - l[1]) / (l[2] - l[0]), l) for l in sl)
assert len(cross) == 4 and bar[1] < cross[0][0] and cross[3][0] < depth, (cross, s3)
n = cross[0][1]
tip, other = sorted(((n[0], n[1]), (n[2], n[3])))
assert all(length(l) < length(n) - 0.3 for c, l in cross[1:]), cross
assert all(min((l[0], l[1]), (l[2], l[3]))[1] > max((l[0], l[1]), (l[2], l[3]))[1] for c, l in cross), cross
dot = [l for l in s3 if l[4]]
assert th["outlet 2 x1"] == "24" and all(math.hypot(l[0] - tip[0], l[1] - tip[1]) < 0.16 for l in dot), (dot, tip)
assert tip[1] > other[1] and all(min(l[1], l[3]) > bar[1] + 0.3 for l in dot), (tip, other, bar)
# **Close boxes**: the overlapping label blocks (pairs, and blocks over
# another's symbol) as before the avoidance and with it; the unnamed
# box's label its panel name, "outlet box N", the one role text (legend
# off; Box name on: [FP_ELEC_UX], it was none before)
b, a = place("before"), place("after")
print("close boxes, overlaps before: %d blocks, %d symbols (in view %d, %d); after: %d, %d (%d, %d); %d blocks" % (b[4], b[5], b[6], b[7], a[4], a[5], a[6], a[7], a[3]))
# (14 before, 5 pairs and 9 on symbols, on 2026-11-29) ([FP_RUN_END_AT_SYMBOL]
# the runs between boxes 200 mm apart a circle shorter at each end: one
# label falls back to a one-line block, no label lost; one block fewer at
# most; 9 overlaps before, 5 pairs and 4 on symbols, 2026-12-08: the
# runs' labels off the symbols' bases)
assert b[3] - 1 <= a[3] <= b[3] and b[6] + b[7] >= 8 and a[4] + a[5] == 0, (b, a)
# ([FP_RUN_END_AT_SYMBOL] Close 1-Close 2, their points (2000, 50) and
# (2200, 50): at 50 mm a unit, 4 units apart, each end on its circle
# toward the other's point, the same either way; at 100 mm, 2 units apart
# (their circles meet), between the wall points)
def curve(tag, name):
	m = re.findall(r"fp elec curves %s: %s: label [^;]*; pts ([^\n]*)" % (tag, name), log)
	assert len(m) == 1, (tag, name, m)
	v = [float(x) for x in m[0].split()]
	return list(zip(v[0::2], v[1::2]))
c50, c100 = curve("close50", "Close 1-Close 2"), curve("close100", "Close 1-Close 2")
print("Close 1-Close 2 at 50 mm from %s to %s; at 100 mm from %s to %s" % (c50[0], c50[-1], c100[0], c100[-1]))
d = math.hypot(c50[0][0] - 2000, c50[0][1] - 100)
assert abs(d - 65) < 0.2 and abs(c50[0][1] - c50[-1][1]) < 0.15 and \
		abs(c50[0][0] + c50[-1][0] - 4200) < 0.15, (c50[0], c50[-1], d)
assert c100[0] == (2000.0, 50.0) and c100[-1] == (2200.0, 50.0), (c100[0], c100[-1])
assert a[8] == 1 and b[8] == 1, (b, a)
# **The signals** ([FP_ELEC_SIGNALS_TAB]): with Conductors on, not in the
# View panel; on its Signals tab. ([FP_ELEC_TABS] the fold: the View
# tab's controls gone and back)
shown = dict(((m[0], m[1]), int(m[2])) for m in re.findall(r"fp elec shown (\w+): ([^\n]*) = (\d+)", log))
assert shown == {("view", "S(A): group A"): 0, ("view", "C: Kitchen 1 + Kitchen 2"): 0,
	("tab", "S(A): group A"): 1, ("tab", "C: Kitchen 1 + Kitchen 2"): 1,
	("folded", "Symbol unit"): 0, ("opened", "Symbol unit"): 1}, shown
# [FP_EL_FILL_MOUNTING] **Flush filled, surface hollow** (fillcase, 24 px
# a unit, 0.3 px a mm round (7600, 5500), no warnings' markers; ceiling
# boxes): each kind's body at a point in it clear of its strokes its
# colour flush (3 x 3 pixels), far from it surface (the floor's grey);
# collected, a fill flush, none surface. A box's
# colour: on no circuit black (26 26 31), the lamps' circuit 8's green,
# T9's circuit 9's blue, TWO's on both black
fl = {}
for m in re.finditer(r"fp elec fill (\S+): ((?:-?[\d.]+ ){7})rgb (\d+) (\d+) (\d+) fills (\d+)", log):
	v = [float(x) for x in m[2].split()]
	fl[m[1]] = dict(x=v[0], z=v[1], u=v[2:4], v=v[4:6], s=v[6], rgb=tuple(int(m[k]) for k in (3, 4, 5)), fills=int(m[6]))
im = Image.open(sys.argv[2] + "/fills.png").convert("RGB")
def spot(b, u, v):
	q = fl[b]
	x, z = q["x"] + (q["u"][0] * u + q["v"][0] * v) * q["s"], q["z"] + (q["u"][1] * u + q["v"][1] * v) * q["s"]
	return 800 + (x - 7600) * 0.3, 450 - (z - 5500) * 0.3
def near(p, rgb):
	return sum(abs(a - b) for a, b in zip(p, rgb)) < 60
BLACK, GREEN, BLUE = (26, 26, 31), (26, 140, 38), (26, 89, 217)
BODY = {"O": (0, 0.45), "D": (0.5, 0.5), "3": (0.25, 0.45), "S": (-0.1, 0.95), "J": (0.2, 0.1),
	"V": (0.3, 1.0), "T": (0.5, 1.0), "C": (1.1, 1.2), "E": (0.8, 0.8)}
got = {}
for k, (u, v) in BODY.items():
	for b in ("F" + k, "S" + k):
		x, y = spot(b, u, v)
		ps = [im.getpixel((int(x) + dx, int(y) + dy)) for dx in (-1, 0, 1) for dy in (-1, 0, 1)]
		got[b] = (fl[b]["fills"], fl[b]["rgb"], ps[4])
		if b[0] == "F":
			assert fl[b]["fills"] == 1 and fl[b]["rgb"] == BLACK and all(near(p, BLACK) for p in ps), (b, got[b], ps)
		else:
			assert fl[b]["fills"] == 0 and fl[b]["rgb"] == BLACK and all(min(p) > 120 for p in ps), (b, got[b], ps)
print("bodies (fills, colour, pixel): %s" % got)
assert [fl[b]["rgb"] for b in ("LJ", "FL1", "SL1", "FL0", "SL0", "N1", "N2", "T9", "TWO")] == \
	[GREEN] * 7 + [BLUE, BLACK], fl
x, y = spot("TWO", 0.2, 0.1)
assert fl["TWO"]["fills"] == 1 and near(im.getpixel((int(x), int(y))), BLACK), im.getpixel((int(x), int(y)))
# **A lamp's dot on its run's side** (between the cross's legs, on a
# lamp's circle: flush over its line, 1.35 units out, surface tangent
# outside it, 1.5; a lamp point's at its X's end, 0.85; r 0.3): FL1 fed
# from LJ west, its run drawn from FL1 (rev: the board past LJ), its run
# north to N1 made first and drawn to FL1 (N1 past it: rev too); SL1 and
# FL0 from the west, SL0 from N2 north. On that side, flush: the dot's middle
# (within 0.2 units) its colour; surface: not, its circle round it (the
# outer half of 0.2 to 0.4 units round it); on the other sides neither
# (a run's line may cross the spot)
def dot(b, d, side):
	q = fl[b]
	u = q["s"] * 0.3
	cx, cy = spot(b, side[0] * d, side[1] * d)
	ox, oy = spot(b, side[0] * (d + 1), side[1] * (d + 1))
	ux, uy = (ox - cx) / u, (oy - cy) / u
	inner = ring = 0
	for y in range(int(cy - u), int(cy + u) + 2):
		for x in range(int(cx - u), int(cx + u) + 2):
			r = math.hypot(x - cx, y - cy)
			if not near(im.getpixel((x, y)), q["rgb"]):
				continue
			if r <= 0.2 * u:
				inner += 1
			elif r <= 0.4 * u and (x - cx) * ux + (y - cy) * uy >= 0.1 * u:
				ring += 1
	return inner, ring
revs = dict(re.findall(r"fp elec fill run (.+?): rev (\w+)", log))
assert revs["FL1-LJ"] == "true" and revs["N1-FL1"] == "true" and revs["Main board-LJ"] == "false", revs
SIDES = {"west": (-1, 0), "east": (1, 0), "north": (0, 1), "south": (0, -1)}
dots = {}
for b, d, flush, side in (("FL1", 1.35, True, "west"), ("SL1", 1.5, False, "west"),
		("FL0", 0.85, True, "west"), ("SL0", 0.85, False, "north")):
	assert fl[b]["fills"] == (1 if flush else 0), (b, fl[b])
	for k, sd in SIDES.items():
		dots[b, k] = n = dot(b, d, sd)
print("lamp dots (inner, outer ring px): %s" % dots)
for b, d, flush, side in (("FL1", 1.35, True, "west"), ("SL1", 1.5, False, "west"),
		("FL0", 0.85, True, "west"), ("SL0", 0.85, False, "north")):
	for k in SIDES:
		n = dots[b, k]
		ok = (n[0] >= 45 if flush else n[0] <= 15 and n[1] >= 12) if k == side else n[0] <= 15 and n[1] <= 7
		assert ok, (b, k, side, n)
# A click on FL1's dot (558, 705: 1.35 units of 80 mm west of its point)
# selects FL1, not the run under it
x, y = spot("FL1", -1.35, 0)
assert abs(x - 558) < 2 and abs(y - 705) < 2, (x, y)
sel = re.search(r"fp elec tool dotclick: [^\n]*", log)[0]
assert ", sel FL1 [" in sel, sel
print("FL1's dot clicked: %s" % sel)
# [FP_ELEC_VIEW_SCROLL] At 1280x720 the View tab taller than the room
# under it, scrolled by the wheel to its last check (Legend), which a
# click took (the scroll kept over the rebuild, not back at the top: its
# legend row then grew the page, so the wheel to its foot again before
# the second click); the To buy tab at its top
pv = re.findall(r"fp elec: panel (\w+) (\d+) tall, shown (\d+) at (\d+)", open(sys.argv[2] + "/f2.log", errors="replace").read())
assert pv and int(pv[0][1]) > int(pv[0][2]), pv[:1]
# (the first line after Legend's row grew the page: the start may log twice)
grown = [p for p in pv if p[0] == "view" and int(p[1]) > int(pv[0][1])]
assert grown and int(grown[0][3]) > 0, pv[:4]
print("the View tab %s tall at 1280x720, shown %s, scrolled to Legend, kept at %s" % (pv[0][1], pv[0][2], grown[0][3]))
print("labels counted by kind; the notation as by hand; a symbol twice the pixels at twice the zoom; objects hidden; the settings round trip")
PY
echo "PASS: the Electrical view's View panel: labels, notation, sizes, dims, the layer over an object at the cut, the panel's clicks, the circuit filter, label placement, export and import"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/top_without.png $t/top.png $t/default.png $t/all_out.png $t/room.png $t/study.png $t/z1.png $t/z2.png $t/obj_dim.png $t/obj_hidden.png $t/obj_normal.png $t/folded.png $t/filter_power.png $t/filter_data.png $t/filter_c1.png $t/u20.png $t/close_before.png $t/close_after.png $t/close_100.png $t/signals.png $t/lamp.png $t/fills.png $t/cut_board.png $t/cut_sel.png $t/fan.png $t/fan_board.png $t/fan_far.png $t/scroll_top.png $t/scroll_end.png $t/scroll_buy.png"; fi
