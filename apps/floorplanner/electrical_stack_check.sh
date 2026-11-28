#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-28)
# covers: apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/main.cpp apps/floorplanner/main/client_data/fp_dim.xml apps/floorplanner/main/client_data/fp_dim_objects.xml
# [FP_ELECTRICAL] (9) stacks and (12) boxes in 3D, on electrical_check.sh's
# case: on the living room's south wall at x 3000, an outlet put in by the
# Box tool's click on the wall (300), a switch by its click on the
# outlet's symbol (1050), a second outlet by a click on the wall's point
# again (its 300 taken: 1350, over the stack's top); the stack drawn
# lowest nearest the wall, each symbol picked by a click, heights
# labelled; the top outlet dragged out along the wall (it leaves alone)
# and back onto the column (it joins). A run from J1 to the low outlet,
# one up the stack to the switch by the Run tool, the outlet linked to
# the switch by the Controls tool; the stack's run picked beside the
# column, its length the height difference whatever its route (MCMK, so
# that its listing line is its own: (750 + 2 x 300 slack) x 1.1). The low
# outlet given 120 x 100 x 30 mm and a Dark material in its panel, the
# top one made a surface box; the wall painted blue. The export imported
# by a second user: the sizes and materials the same, the others 0 (the
# role's: 80x80x10, a surface box's 45 deep, the board 400x500x100). In
# its 3D view: a cuboid per box with Electrical off (none in the plan),
# on the shot facing the wall each stacked box's rows and width where its
# height and size put it; with Electrical on a label per box, white on
# the Dark one and black on the white ones, as wide from in front as from
# 60 degrees aside (facing the camera); the tooltip from the cuboid.
# Shots of the plan at the room (its labels dark over the dims) and of 3D
# (KEEP_TMP=1 keeps them).
#   apps/floorplanner/electrical_stack_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_stack; t=$CHECK_TMP
trap check_cleanup EXIT
click_at() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"
	echo "frames 2"; echo "mouse_up left"
}
# A properties panel field showing $1 near y $2, its text replaced by $3
field() {
	echo "click LineEdit \"$1\" 1490 $2"; echo "frames 3"; echo "keypress End"
	echo "keydown shift"; echo "keypress Home"; echo "keyup shift"; echo "text $3"
	echo "keypress Return"; echo "sync 5000"; echo "frames 5"
}
drag() {
	echo "mouse_pos $1 $2"; echo "frames 3"; echo "mouse_down left"; echo "frames 2"
	echo "mouse_pos $((($1 + $3) / 2)) $((($2 + $4) / 2))"; echo "frames 2"
	echo "mouse_pos $3 $4"; echo "frames 3"; echo "mouse_up left"; echo "frames 2"
}
# The view: (3000, 1000) at the middle, 3000 mm tall in 900 px, so x z is
# at 800 + (x - 3000) * 0.3, 450 - (z - 1000) * 0.3; a symbol unit 16 px.
# The wall's face z 50 at 735; a lone box's symbol's middle a unit in
# (719); a stack's slots' middles 2, 5.5, 9 units in: 703, 647, 591.
V="3000 1000 3000"
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
click Button "Start editing"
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
event fp_elec view $V ebox 2 0
frames 5
C
	click_at 800 742; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec view $V ebox 1 0"; echo "frames 5"
	click_at 800 719; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec view $V ebox 2 0"; echo "frames 5"
	click_at 800 742; echo "wait_log 5000 fp elec: box placed"; echo "sync 5000"
	echo "event fp_elec stack made"
	echo "event fp_elec view $V select"; echo "frames 5"
	echo "event fp_elec probe made"
	click_at 800 703; echo "frames 3"; echo "event fp_elec sel slot1"
	click_at 800 647; echo "frames 3"; echo "event fp_elec sel slot2"
	click_at 800 591; echo "frames 3"; echo "event fp_elec sel slot3"
	# The top outlet (selected) dragged 500 mm east; then from its own
	# symbol onto the switch's
	drag 800 591 950 591; echo "sync 5000"
	echo "event fp_elec stack out"; echo "event fp_elec where out"
	click_at 950 719; echo "frames 3"
	drag 950 719 800 647; echo "sync 5000"
	echo "event fp_elec stack back"; echo "event fp_elec where back"
	# J1 (1000, 2000) to the low outlet, in a view of both off the panels:
	# (2000, 1500), 4000 mm tall, 0.225 px a mm, a unit 71 mm: J1 at 575
	# 337, the outlet's symbol's middle (3000, 192) at 1025 744. Then the
	# outlet up to the switch; the switch's gang linked to the outlet.
	echo "event fp_elec view 2000 1500 4000 erun 1"; echo "frames 5"
	click_at 575 337; echo "frames 3"; click_at 1025 744; echo "wait_log 5000 fp elec: run drawn"
	echo "sync 5000"
	echo "event fp_elec view $V erun 1"; echo "frames 5"
	click_at 800 703; echo "frames 3"; click_at 800 647; echo "wait_log 5000 fp elec: run drawn"
	echo "sync 5000"
	echo "event fp_elec view $V elink"; echo "frames 5"
	click_at 800 647; echo "frames 3"; click_at 800 703; echo "wait_log 5000 fp elec: linked"
	echo "sync 5000"
	# The stack's run beside the column, 2.8 units west of it
	echo "event fp_elec view $V select"; echo "frames 5"
	click_at 755 675; echo "frames 3"; echo "event fp_elec sel run"
	cat <<C
event fp_elec runset cable 3
wait_log 5000 fp elec: runset cable 3
sync 5000
event fp_elec dump wall_route
event fp_elec runset route 2
wait_log 5000 fp elec: runset route 2
sync 5000
event fp_elec dump ceiling_route
event fp_elec list
wait_log_any 5000 fp elec: listing
event fp_elec viewset el_labels 7
sync 5000
event fp_elec view 3000 600 2400 select
mouse_pos 1300 750
frames 10
screenshot $t/plan.png
event fp_elec viewset el_labels 4
sync 5000
event fp_elec palette 202020 Dark
wait_log 5000 fp elec: palette Dark
event fp_elec palette 3050a0 Blue 4500 0
wait_log 5000 fp elec: palette Blue
sync 5000
event fp_elec view $V select
frames 5
C
	# The low outlet's cuboid 120 x 100 x 30 and Dark in its panel; the
	# top one a surface box (its depth the default's, 45)
	click_at 800 703; echo "frames 5"
	field 80 379 120; field 80 414 100; field 10 449 30
	cat <<C
click DropDownList "▼" 1430 516
wait_log 3000 dropdown_
frames 5
click Text "Dark  #*"
sync 5000
frames 5
C
	click_at 800 591; echo "frames 5"
	cat <<C
frames 5
click Button "Surface box*"
sync 5000
frames 5
event fp_elec view $V select
event fp_elec electrical 0
frames 5
event fp_elec probe3d plan
screenshot $t/plan_off.png
event fp_elec boxes made
event fp_elec export
wait_log 10000 Exported to
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=elec timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
grep -a "MCMK" "$t/u/exports/elec-electrical.csv" > "$t/mcmk.csv"
# The export, imported by another user directory's plans page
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
event fp_elec boxes imported
event fp_elec electrical 0
event fp_elec cam3d 3000 1300 3000 180 0
mouse_pos 1000 600
frames 10
event fp_elec probe3d off
screenshot $t/3d_off.png
event fp_elec electrical 1
frames 10
event fp_elec probe3d wall
screenshot $t/3d.png
mouse_pos 800 516
frames 5
event fp_elec boxes hover
screenshot $t/3d_hover.png
mouse_pos 1000 850
event fp_elec cam3d 3000 1050 1260 180 0
frames 10
event fp_elec probe3d near
screenshot $t/near.png
event fp_elec cam3d 4039 1050 660 240 0
frames 10
event fp_elec probe3d side
screenshot $t/side.png
quit
C
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c2" -D "$t/u2" -a app/floorplanner/play -c @"$t/cmds2" > "$t/f2.log" 2>&1 ||
	fail "the import ($t/f2.log: $(grep -a "Command sequence failed" "$t/f2.log" | tail -1))"
python3 -I - "$t/f.log" "$t" <<'PY' || fail "stacks or the 3D symbols ($t/f.log)"
import sys, re
from PIL import Image
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
def one(pat):
	m = re.findall(pat, log)
	assert len(m) == 1, (pat, m)
	return m[0]
def name(s):
	return re.sub(r"(outlet|switch) box \d+", r"\1 box N", s)
# The stack as the Box tool made it: lowest nearest the wall; its symbols'
# origins 1, 4.5 and 8 units (16 px of 3.33 mm) out
made = name(one(r"fp elec stack made: (outlet[^\n]*)"))
assert made == "outlet box N h 300 out 53, switch box N h 1050 out 240, outlet box N h 1350 out 427", made
assert "fp elec stack made: 1 stacks" in log
# Every stacked box's height labelled, though the View panel's heights are off
assert re.search(r"fp elec probe made: labels [^\n]*height 3,", log), one(r"fp elec probe made: (labels[^\n]*)")
for slot, want in (("slot1", "outlet box N height 300"), ("slot2", "switch box N height 1050"),
		("slot3", "outlet box N height 1350")):
	got = name(one(r"fp elec sel " + slot + r": ([^\n]*)"))
	assert got == want, (slot, got, want)
# Dragged out: alone at 3500 along, the stack the two; dragged back: in
# it at its point, at its own height
out = name(one(r"fp elec stack out: (outlet[^\n]*)"))
assert out == "outlet box N h 300 out 53, switch box N h 1050 out 240", out
assert "fp elec stack out: 1 stacks" in log
where_out = sorted(name(w) for w in re.findall(r"fp elec where out: box ((?:outlet|switch)[^\n]*)", log))
assert where_out == ["outlet box N: at 3000 50, wall 0,0+9000 side 0",
		"outlet box N: at 3500 50, wall 0,0+9000 side 0",
		"switch box N: at 3000 50, wall 0,0+9000 side 0"], where_out
assert name(one(r"fp elec stack back: (outlet[^\n]*)")) == made, "back"
# The stack's run picked by its line beside the column; its length 1050 -
# 300 = 750 in the wall's cavity (the Run tool's pick) and on the
# ceiling's route alike (a ceiling's was 2 x 2600 - 300 - 1050 = 3850)
assert name(one(r"fp elec sel run: ([^\n]*)")) == "run outlet box N-switch box N", "run pick"
want = "run outlet box N-switch box N: L1, L1 switched (group 'outlet box N') | MCMK 2x1.5/1.5 | 1.5 mm2 | 750 mm"
for tag in ("wall_route", "ceiling_route"):
	runs = [name(l) for l in re.findall(r"fp elec " + tag + r": (run outlet box \d+-switch[^\n]*)", log)]
	assert runs == [want], (tag, runs)
# Its listing line: (750 + 2 x 300) x 1.1 = 1485 mm -> 2 m (3850's 4895 -> 5)
csv = open(t + "/mcmk.csv").read()
assert csv == "Cable,MCMK 2x1.5/1.5,2,m,circuit 1\n", csv
# The plan's shot, 2400 mm tall: the labels' text dark, over the dims (at
# under 3000 mm they were sorted under them and came out pale)
plan = Image.open(t + "/plan.png").convert("RGB").crop((320, 100, 1450, 800))
dark = sum(1 for p in plan.getdata() if p[0] < 60 and p[1] < 60 and p[2] < 70)
print("%d px of dark text in the plan's shot" % dark)
assert dark > 500, dark
# **The boxes in 3D**: the case's 17 and the stack's 3, as cuboids by
# kind with Electrical off, enabled in 3D and none in the plan; labels
# on them with it on
cub = "Board 1, Ceiling box 4, Junction box 3, Outlet box 7, Switch box 5"
log2 = open(t + "/f2.log", errors="replace").read()
def one2(pat):
	m = re.findall(pat, log2)
	assert len(m) == 1, (pat, m)
	return m[0]
assert one(r"fp elec probe3d plan: cuboids ([^\n]*)") == cub + "; 0 enabled"
assert one2(r"fp elec probe3d off: (\w+),") == "false"
assert one2(r"fp elec probe3d off: cuboids ([^\n]*)") == cub + "; 20 enabled"
assert one2(r"fp elec probe3d wall: (true[^\n]*)") == "true, symbols " + cub
# The panel's size and material, the surface box's default depth, the
# other defaults (0 the role's); the same imported
def boxes(tag, text):
	return sorted(name(b) for b in re.findall(r"fp elec boxes " + tag + r": ((?:outlet|switch) box \d+[^\n]*|Main board[^\n]*|J1[^\n]*)", text))
made = boxes("made", log)
assert made == ["J1 h 0: size 0 0 0 (80x80x10), mat 0",
	"Main board h 1500: size 0 0 0 (400x500x100), mat 0",
	"outlet box N h 1350: size 0 0 0 (80x80x45), mat 0",
	"outlet box N h 300: size 120 100 30 (120x100x30), mat Dark",
	"switch box N h 1050: size 0 0 0 (80x80x10), mat 0"], made
assert boxes("imported", log2) == made, boxes("imported", log2)
# The 3D tooltip from the switch's cuboid
tip = one2(r"fp elec boxes hover: tooltip ([^\n]*)")
assert tip.startswith("switch box") and tip.endswith("at 1050 mm"), tip
# **The shot facing the wall** (blue) from 2950 mm off its face, level at
# 1300, Electrical off: each stacked box's rows where its height and size
# put them between the floor's and the ceiling's rows under it (the
# probe's), the Dark one 120 wide
probe = {}
for tag in ("off", "wall", "near", "side"):
	for m in re.findall(r"fp elec probe3d " + tag + r": (\w+ box \d+) h (\d+) at (-?\d+) (-?\d+), floor -?\d+ (-?\d+), ceiling -?\d+ (-?\d+); size (\d+)x(\d+)x(\d+) mat \d+ (\w+) label ([^\n]*)", log2):
		if m[2] != "800" and tag in ("off", "wall"):
			continue
		probe[(tag, int(m[1]))] = {"x": int(m[2]), "y": int(m[3]), "floor": int(m[4]), "ceil": int(m[5]),
			"w": int(m[6]), "h": int(m[7]), "d": int(m[8]), "col": m[9], "label": m[10]}
def load(f):
	return Image.open(t + "/" + f).convert("RGB")
def pixels(im, x0, x1, y0, y1, f):
	return [(x, y) for y in range(max(0, y0), min(900, y1)) for x in range(max(0, x0), min(1600, x1)) if f(im.getpixel((x, y)))]
# On the blue wall (17, 77, 186 as lit): the Dark box's face, the white
# ones'
def dark(p):
	return p[2] < 60
def light(p):
	return p[0] > 150
im = load("3d_off.png")
for h, test in ((300, dark), (1050, light), (1350, light)):
	pr = probe[("off", h)]
	k = (pr["floor"] - pr["ceil"]) / 2600.0
	px = pixels(im, 700, 900, pr["ceil"], pr["floor"], test)
	# the rows near the box only
	near = [p for p in px if abs(p[1] - pr["y"]) < 60]
	ys, xs = [p[1] for p in near], [p[0] for p in near]
	got = ((pr["floor"] - max(ys)) / k, (pr["floor"] - min(ys)) / k, (max(xs) - min(xs) + 1) / k)
	# and its top seen past the face, the camera 1300 high 2940 off it
	top = pr["d"] * max(0, 1300 - h - pr["h"] / 2) / 2940
	want = (h - pr["h"] / 2, h + pr["h"] / 2 + top, pr["w"])
	print("box at %d: rows %d to %d mm, %d mm wide (by hand %d to %d, %d)" % ((h,) + got + want))
	assert all(abs(a - b) <= 8 for a, b in zip(got, want)), (h, got, want)
# **Electrical on**: each box's symbol over its face, white on the Dark
# one, black on the white ones, where the probe says this frame drew it
def bbox(px):
	xs, ys = [p[0] for p in px], [p[1] for p in px]
	return (min(xs), min(ys), max(xs), max(ys))
im = load("3d.png")
for h, want in ((300, "white"), (1050, "black"), (1350, "black")):
	pr = probe[("wall", h)]
	assert pr["col"] == want, (h, pr["col"])
	x0, y0, x1, y1 = (int(v) for v in pr["label"].split())
	px = pixels(im, x0 - 3, x1 + 4, y0 - 3, y1 + 4,
			(lambda p: min(p) > 200) if want == "white" else (lambda p: max(p) < 60))
	print("box at %d: %d %s px of its label at %s (the probe's %s)" % (h, len(px), want,
			bbox(px) if px else None, pr["label"]))
	assert len(px) >= 10 and all(abs(a - b) <= 2 for a, b in zip(bbox(px), (x0, y0, x1, y1))), (h, px)
# **Facing the camera**: the switch's and the top outlet's labels from
# 1200 mm in front of the switch and as far 60 degrees to the side, as
# wide and as tall (on the face's plane the side's would be half as wide)
for h in (1050, 1350):
	got = []
	for tag in ("near", "side"):
		pr = probe[(tag, h)]
		b = bbox(pixels(load(tag + ".png"), pr["x"] - 80, pr["x"] + 80, pr["y"] - 60,
				pr["y"] + 60, lambda p: max(p) < 60))
		got.append((b[2] - b[0] + 1, b[3] - b[1] + 1))
	print("box at %d: its label %dx%d px in front, %dx%d px 60 degrees aside" % ((h,) + got[0] + got[1]))
	assert got[0][0] >= 25 and abs(got[1][0] - got[0][0]) <= 4 and abs(got[1][1] - got[0][1]) <= 4, got
PY
echo "PASS: a stack made, drawn, picked, left and joined; its run's length the height difference; the boxes in 3D, their sizes, materials and labels"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/plan.png $t/3d_off.png $t/3d.png $t/3d_hover.png $t/near.png $t/side.png"; fi
