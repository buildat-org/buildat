#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-10)
# covers: apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pause.lua apps/floorplanner/main/client_lua/ground.lua client/core/urho3d/safe_classes.lua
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
#   apps/floorplanner/lamp_rooms_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_lamp_rooms; t=$CHECK_TMP
trap check_cleanup EXIT
run() { # <cmds> <log>
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=rooms timeout 240 "$here/Build/bin/buildat" \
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
	cat <<C
event fp_elec lamps pbr
keypress Escape
wait_log 5000 Pause menu shown
click Button "Client settings..."
wait_log 5000 Game settings shown
frames 5
click DropDownList "fp_lighting"
wait_log 3000 fp_lighting open
frames 3
click Text "fp_lighting: Shadows: lamps cast them"
wait_log 5000 fp lighting: pbr_shadow
frames 3
keypress Escape
frames 3
keypress Escape
frames 5
C
	look shadow 200 90 "1950 1400 1500 1950 1400 2500"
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
px = re.findall(r"fp_image px: ([^\n]*)", log1)
assert len(px) == 3, px
def lum(shot, pts):
    im = Image.open(t + "/" + shot).convert("RGB")
    return [sum(im.getpixel(tuple(int(v) for v in p.split()))) / 3 for p in pts.split("; ")]
a, b = lum("a.png", px[0]), lum("b.png", px[1])
print("A's face of the wall between %s, B's side walls beside it %s" % (a, b))
assert min(a) > 40, ("A's face not lit", a)
assert max(b) < 0.3 * min(a), ("B's face lit by A's lamp", a, b)
print("ok: lamp mask %d, B's face dark; Shadows: cast, stored and restored" % m)
PY
echo "PASS: a lamp lights its own room, not the next one through the wall; Shadows in the dropdown"
