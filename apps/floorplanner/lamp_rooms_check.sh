#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-10)
# covers: apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pause.lua apps/floorplanner/main/client_lua/ground.lua client/core/urho3d/safe_classes.lua apps/floorplanner/main/client_lua/objgroup.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_data/Palette.glsl
# [FP_LAMP_ROOMS] Lamps light their own room. Two rooms side by side, A
# (west, 2 x 4 m) and B (east, 6 x 4 m), a wall between, each with its
# plafond lamp, B's switched off; at night under the default PBR. Asserted:
# the lamp's light mask read back is one bit of the low 8 (the deferred
# stencil's), not all; B's side walls
# beside the wall between (1 m from A's lamp through it: lit before) dark
# beside A's face of that wall (each face its own drawable, its own
# room's bit). Then "Shadows" picked in the client settings' 3D lighting
# dropdown: the lamp casts shadows, the choice stored, and restored on a
# second run, where a lamp put in the wall between lights both rooms (two
# bits, the outside's not). Shots (KEEP_TMP=1 keeps them): a.png (the wall from A),
# b.png (from B), shadow.png (from A under Shadows).
# [FP_GLASS_NO_SHADOW] Third, a plan of its own under Shadows at night
# (objgroup.lua's lampglass): three lamp boxes, one in a closed glass box
# (the two a group), one in an opaque one, one bare. The floor beside the
# glass-shaded and the bare lamp lit, beside the opaque-shaded one well
# darker; the lamp and glass boxes' drawables cast no shadow, the opaque
# one's do; a volume's glass cell and a wall's glass face are drawables
# of their own that cast none. Shots glass.png, opaque.png, bare.png.
# [FP_GLASS_FROST] Then the glass entry's frost 0, 1, 50 and 100, the lamp
# in it on, and its lamp off: the glass box's built tint (Palette.glsl's
# glow: alpha 1 none, else 1 - sqrt(brightness * frost / 10)) none at 0,
# more with frost, none off, the lone glass box's none throughout; its
# front face in the shots frost0/1/50/100.png and frostoff.png brighter
# with frost and of the lamp's warm colour (less blue to red at 50 than at
# 0), at 1 its blue kept (the glass's own colour not tinted by the lamp's,
# which a faint glow shows), off no brighter than at 0 (the room darker
# then too).
# Hover in a dark room: B (its lamp off, at night) under the room cube maps
# and under Shadows, B's east wall with the pointer off it, on it (its cyan
# outline, debug lines) and off it again, the probes drawing every face
# many times over between: the wall dark, and no lighter hovered than
# both times off. The probe views drew the scene's debug lines into their
# faces, which lit the room (the user: "walls and windows start producing
# light when you hover on them"). Shots {cube,shadows}_{off0,hover,off}.png.
# [CLIENT_IDLE_FRAMES] After the wall lamp is put in, the drive waiting
# (no frames of its own): a whole round of the probes' faces, under 80 ms
# a face (the eye's adapting frames are 100 ms apart).
#   apps/floorplanner/lamp_rooms_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_lamp_rooms; t=$CHECK_TMP
trap check_cleanup EXIT
run() { # <cmds> <log>
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=${PLAN:-rooms} timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$1" > "$2" 2>&1 ||
		fail "the drive ($2: $(grep -a "Command sequence failed" "$2" | tail -1))"
}
# From A, its face of the wall between (x 1950); from B, its side walls'
# faces 300 mm past that wall, at the lamp's height
look() { # <shot> <camera x> <yaw> <probe points>
	printf 'event fp_elec cam3d %s 1500 2000 %s 0\nframes 120\n' "$2" "$3"
	printf 'event fp_image px %s\n' "$4"
	printf 'screenshot %s\n' "$t/$1.png"
}
lighting() { # <dropdown text> <value>
	printf 'keypress Escape\nwait_log 5000 Pause menu shown\nclick Button "Client settings..."\n'
	printf 'wait_log 5000 Game settings shown\nframes 5\nclick DropDownList "fp_lighting"\n'
	printf 'wait_log 3000 fp_lighting open\nframes 3\nclick Text "fp_lighting: %s"\n' "$1"
	printf 'wait_log 5000 fp lighting: %s\nframes 3\nkeypress Escape\nframes 3\n' "$2"
	printf 'keypress Escape\nframes 5\n'
}
# B's east wall from its middle, the pointer on the palette, on the wall
# and on the palette again; 120 frames: each a probe's face, B's few
# probes drawn many times over; first 360, the eye's white moving to B's
# (FpFrame.glsl, in a second or so)
hover() { # <shot prefix>
	printf 'event fp_elec cam3d 4000 1500 2000 90 0\n'
	for m in "off0 10 300 360" "hover 800 450 120" "off 10 300 120"; do
		set -- "$1" $m
		printf 'mouse_pos %s %s\nframes %s\nscreenshot %s\n' "$3" "$4" "$5" "$t/$1_$2.png"
	done
	printf 'event fp_image px 7900 900 1300 7900 900 2700 7900 2000 1300\n'
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
C
	for w in "0 0 2000 0" "2000 0 8000 0 snap" "8000 0 8000 4000 snap" \
			"8000 4000 2000 4000 snap" "2000 4000 0 4000 snap" "0 4000 0 0 snap" \
			"2000 0 2000 4000 snap"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_room 0 0 2000 4000
sync 5000
event fp_room 2000 0 8000 4000
sync 5000
event fp_elec lampoff 5000 2000
wait_log 5000 lampoff
event fp_elec viewset minute 1380
sync 5000
C
	look a 200 90 "1950 1400 1500 1950 1400 2500"
	look b 7800 270 "2300 2000 60 2300 2000 3940"
	echo "event fp_elec lamps pbr"
	lighting "PBR + room cube maps" pbr_cube
	hover cube
	lighting "Shadows: lamps cast them" pbr_shadow
	look shadow 200 90 "1950 1400 1500 1950 1400 2500"
	hover shadows
	echo "event fp_elec lamps shadow"; echo quit
} > "$t/1.cmds"
run "$t/1.cmds" "$t/1.log"
store=$(find "$t/u" -name lighting -type f | head -1)
[ "$(cat "$store" 2>/dev/null)" = pbr_shadow ] || fail "the choice not stored ($store)"
# Then a lamp in the wall between (its middle in neither room): both rooms'
cat > "$t/2.cmds" <<C
wait_log 60000 Entered the plan
frames 3
event fp_elec cam3d 200 1500 2000 90 0
frames 10
event fp_elec lamps again
$(fp_mode)
sync 5000
event fp_elec walllamp 2000 1000
wait_log 5000 walllamp
wait_log 10000 fp probes: a round after a change
sync 5000
frames 5
event fp_elec lamps wall
quit
C
run "$t/2.cmds" "$t/2.log"
python3 -I - "$t" <<'PY' || fail "the lamps ($t/1.log, $t/2.log)"
import re, sys
from PIL import Image
t = sys.argv[1]
log1, log2 = (open(t + "/%d.log" % i, errors="replace").read() for i in (1, 2))
def lamps(log, k):
    return re.findall(r"fp elec lamps %s: mask (\d+) shadows (\w+)" % k, log)
pbr, sh, again = lamps(log1, "pbr"), lamps(log1, "shadow"), lamps(log2, "again")
# A's lamp alone is lit: one light, its room's bit
assert len(pbr) == 1, pbr
m = int(pbr[0][0])
assert 0 < m < 256 and m & (m - 1) == 0, ("not one bit of the low 8 (deferred)", m)
assert pbr[0][1] == "false" and sh == [(pbr[0][0], "true")] and again == sh, (pbr, sh, again)
wall = sorted(int(v[0]) for v in lamps(log2, "wall"))
assert len(wall) == 2 and wall[0] == m and wall[1] & m and \
    bin(wall[1]).count("1") == 2 and wall[1] & 128 == 0, ("the wall lamp", m, wall)
assert "Lua error" not in log1 + log2, "a Lua error"
# [CLIENT_IDLE_FRAMES] The rooms' probes after the edit, the drive waiting:
# every face of a round at the frame rate, not the eye's ten a second
r = re.findall(r"fp probes: a round after a change, (\d+) faces in (\d+) ms", log2)
assert r and int(r[-1][1]) < 80 * int(r[-1][0]), ("the probes' round after the edit", r)
print("ok: the probes' round after the edit: %s faces in %s ms" % r[-1])
px = re.findall(r"fp_image px: ([^\n]*)", log1)
assert len(px) == 5, px
def lum(shot, pts):
    im = Image.open(t + "/" + shot).convert("RGB")
    return [sum(im.getpixel(tuple(int(v) for v in p.split()))) / 3 for p in pts.split("; ")]
a, b = lum("a.png", px[0]), lum("b.png", px[1])
print("A's face of the wall between %s, B's side walls beside it %s" % (a, b))
assert min(a) > 40, ("A's face not lit", a)
assert max(b) < 0.3 * min(a), ("B's face lit by A's lamp", a, b)
print("ok: lamp mask %d, B's face dark; Shadows: cast, stored and restored" % m)
# px: a, b, cube, shadow, shadows
wall = {name: [lum("%s_%s.png" % (name, s), px[k]) for s in ("off0", "hover", "off")]
    for k, name in ((2, "cube"), (4, "shadows"))}
for name, (off0, on, off) in wall.items():
    print("%s: B's east wall not hovered %s, hovered %s, not %s" % (name, off0, on, off))
for name, (off0, on, off) in wall.items():
    assert max(off0 + off) < 8, ("B not dark", name, off0, off)
    assert all(y <= max(x, z) + 2 for x, y, z in zip(off0, on, off)), \
        ("the hover outline lit the room", name, off0, on, off)
print("ok: hovering lights nothing")
PY
# 3. [FP_GLASS_NO_SHADOW] Each lamp from 1.6 m before it, 2.2 m up, looking
# down at the floor 700 mm to either side and 900 mm behind it
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_objgroup lampglass
wait_log 5000 fp_objgroup lampglass:
sync 5000
event fp_elec viewset minute 1380
sync 5000
frames 5
C
	for l in "glass 2000" "opaque 6000" "bare 10000"; do
		set -- $l
		look "$1" "$2" 0 "$(($2 - 700)) 5 2000 $(($2 + 700)) 5 2000 $2 5 2900" |
			sed "s/cam3d $2 1500 2000 0 0/cam3d $2 2200 400 0 40/"
	done
	printf "event fp_elec lamps glass\nevent fp_objgroup shadows glass\n"
	# [FP_GLASS_FROST] The glass box's front face from where glass.png was
	gl="1900 1350 1790 2100 1150 1790 1950 1250 1790"
	for f in 0 1 50 100 off; do
		if [ $f = off ]; then
			printf 'event fp_elec lampoff 2000 2000\nwait_log 5000 lampoff 2000 2000 done\n'
		else
			printf 'event fp_objgroup frost %s\nwait_log 5000 fp_objgroup frost %s:\n' $f $f
		fi
		printf 'frames 10\nevent fp_objgroup glow %s\n' $f
		look "frost$f" 2000 0 "$gl" | sed "s/cam3d 2000 1500 2000 0 0/cam3d 2000 2200 400 0 40/"
	done
	echo quit
} > "$t/3.cmds"
PLAN=lampglass run "$t/3.cmds" "$t/3.log"
python3 -I - "$t" <<'PY' || fail "glass and lamps casting ($t/3.log)"
import re, sys
from PIL import Image
t = sys.argv[1]
log = open(t + "/3.log", errors="replace").read()
assert "Lua error" not in log, "a Lua error"
assert "fp_objgroup lampglass: \n" in log, "the fixture"
lights = re.findall(r"fp elec lamps glass: mask \d+ shadows (\w+)", log)
assert lights == ["true"] * 3, ("three lamps casting shadows", lights)
sh = re.findall(r"fp_objgroup shadows glass: (.*)", log)
assert len(sh) == 1, sh
boxes, walls = sh[0].split("; ")
assert boxes == "Glass false, Glass false, Lamp false, Lamp false, Lamp false, Shade true, " \
    "volume true / false", boxes
assert re.fullmatch(r"(\d+) no_shadow children cast( false)+", walls) and \
    walls.count("false") == int(walls.split()[0]) >= 1, walls
px = re.findall(r"fp_image px: ([^\n]*)", log)
assert len(px) == 8, px
def lum(shot, pts):
    im = Image.open(t + "/" + shot).convert("RGB")
    return [sum(im.getpixel(tuple(int(v) for v in p.split()))) / 3 for p in pts.split("; ")]
g, o, b = (lum(n + ".png", p) for n, p in zip(("glass", "opaque", "bare"), px))
print("the floor by the glass-shaded lamp %s, the opaque-shaded %s, the bare %s" % (g, o, b))
assert min(g) > 2 * max(o) and min(g) > 40, ("the glass shade's floor not lit", g, o)
assert min(b) > 2 * max(o), ("the bare lamp's floor not lit", b, o)
print("ok: %s; %s" % (boxes, walls))
glow = dict(re.findall(r"fp_objgroup glow (\w+): ([^\n]*)", log))
print("glass tints by frost:", glow)
want = {"0": 1, "1": 1 - (0.001 ** 0.5), "50": 1 - (0.05 ** 0.5),
    "100": 1 - (0.1 ** 0.5), "off": 1}
for f, a in want.items():
    got = dict(v.split() for v in glow[f].split(", "))
    assert abs(float(got["2000"]) - a) < 1e-3 and got["8000"] == "1.0000", (f, got, a)
def rgb(shot, pts):
    im = Image.open(t + "/" + shot).convert("RGB")
    c = [im.getpixel(tuple(int(v) for v in p.split())) for p in pts.split("; ")]
    return [sum(x[i] for x in c) / len(c) for i in range(3)]
ch = {f: rgb("frost%s.png" % f, px[k]) for k, f in enumerate(want, 3)}
fr = {f: sum(c) / 3 for f, c in ch.items()}
print("the glass shade's front by frost:", ch)
assert fr["50"] > fr["0"] + 20 and fr["100"] > fr["50"], fr
assert fr["off"] <= fr["0"], fr
assert ch["50"][2] / ch["50"][0] < ch["0"][2] / ch["0"][0] - 0.05, ("not the lamp's colour", ch)
assert ch["1"][0] > ch["0"][0] + 5 and ch["1"][2] > 0.8 * ch["0"][2], \
    ("a faint glow: the glass tinted by the lamp's colour", ch)
print("ok: frosted glass glows with its lamp")
PY
echo "PASS: a lamp lights its own room, not the next one through the wall; Shadows in the dropdown; glass and lamps cast none"
