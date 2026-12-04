#!/bin/bash
# tier: full
# cost: ~2 min (2026-12-04)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/init.lua apps/floorplanner/main/client_data/Palette.glsl
# [FP_IMAGE_MATERIAL] Image palette entries. Made here: a.png (64 x 64, a
# dark frame, a blue corner at its top left), b.jpg (80 x 40, a checker
# in a frame), big.png (noise, over 4 MiB), wide.png (3000 x 8) and
# fake.png (text). A local plan pa, editing (event fp_image make): "Img
# png" and "Img jpg", 500 mm tiles, on a room's three walls (faces 2500
# x 5000 inside, open to the south), its floor and a 2 x 2 x 2 volume; "Choose an image..." puts
# a.png on the one and b.jpg on the other; big.png, wide.png and fake.png
# refused by the server, each with its reason; 15 image entries in one
# edit refused (16 a plan), 14 taken. Each entry's file is "m_", its
# bytes' sha256's first 16 hex digits and its type. Then, the same
# entries (file, size, colour) and their pictures drawn ("ready"):
#   - pa opened again (the save);
#   - pb, the walls and room copied from pa and pasted there;
#   - pa's export imported in another user dir;
#   - and in touch mode (412 x 900), the Material tool's palette with
#     "Choose an image..." working.
# Shots: wall.png (the north wall from inside: 5 tiles across),
# floor.png, pbr.png (the default lighting, the east wall outside), reload.png, paste.png, import.png, touch.png (KEEP_TMP=1
# keeps them).
#   apps/floorplanner/image_material_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_image_mat; t=$CHECK_TMP
mkdir -p "$t/u/exports" "$t/u2/exports"
python3 -I - "$t/u/exports" <<'PY' || fail "the pictures"
import os, random, sys
from PIL import Image, ImageDraw
d = sys.argv[1]
a = Image.new("RGB", (64, 64), (235, 235, 225))
g = ImageDraw.Draw(a)
g.rectangle([0, 0, 63, 63], outline=(120, 20, 20), width=4)
g.polygon([(4, 4), (28, 4), (4, 28)], fill=(30, 60, 200))
a.save(d + "/a.png")
b = Image.new("RGB", (80, 40), (40, 150, 60))
g = ImageDraw.Draw(b)
for y in range(0, 40, 10):
    for x in range(0, 80, 10):
        if (x + y) // 10 % 2:
            g.rectangle([x, y, x + 9, y + 9], fill=(230, 220, 90))
g.rectangle([0, 0, 79, 39], outline=(10, 10, 10), width=3)
b.save(d + "/b.jpg", quality=92)
random.seed(1)
Image.frombytes("RGB", (1300, 1300), random.randbytes(1300 * 1300 * 3)).save(d + "/big.png")
assert os.path.getsize(d + "/big.png") > 4 * 1024 * 1024
Image.new("RGB", (3000, 8), (9, 9, 9)).save(d + "/wide.png")
open(d + "/fake.png", "w").write("not a picture\n")
PY
pick() {
	printf 'click Button "Choose an image..."\nwait_log 5000 The file picker at\nframes 3\nclick Button "%s"\n' "$1"
}
ctrl() { printf 'keydown ctrl\nframes 2\nkeypress %s\nframes 2\nkeyup ctrl\n' "$1"; }
# The north wall from inside, and the floor from above its south end
# (unlit: the pictures' own colours), and under the default PBR the east
# wall's outer face in the sun (inside, PBR is dark with any material)
shots() {
	echo "event fp_image unlit"
	printf 'event fp_elec cam3d 1250 1300 4900 180 0\nframes 10\nscreenshot %s\n' "$t/$1.png"
	[ -z "${2:-}" ] || printf 'event fp_elec cam3d 1250 2200 4900 180 50\nframes 10\nscreenshot %s\n' "$t/$2.png"
	[ -z "${3:-}" ] || printf 'event fp_image pbr\nevent fp_elec cam3d 7000 1300 2500 270 0\nframes 60\nscreenshot %s\n' "$t/$3.png"
}
# A finger from x y0 to y1 in steps, held still before it is lifted (no fling)
swipe() {
	echo "frames 10"; echo "finger_down 1 $1 $2"; echo "frames 2"
	local y
	for y in $(seq "$2" -75 "$3") "$3" "$3"; do
		echo "finger_move 1 $1 $y"; echo "frames 2"
	done
	echo "finger_up 1"; echo "frames 10"
}
{
	cat <<C
wait_log 60000 Entered the plan pa
frames 3
click Button "Start editing"
wait_log 5000 Privileges:
frames 3
event fp_image make
wait_log 5000 fp_image: made
sync 5000
frames 3
C
	pick a.png; echo "wait_log 10000 , 64 x 64"; echo "sync 5000"
	echo "event fp_image jpg"; echo "frames 3"
	pick b.jpg; echo "wait_log 10000 , 80 x 40"; echo "sync 5000"
	for f in big wide fake; do
		pick $f.png; echo "wait_log 10000 Image refused:"; echo "frames 3"
	done
	cat <<C
event fp_image cap
wait_log 10000 fp_image: cap 15
sync 5000
frames 5
event fp_image dump
C
	shots wall floor pbr
	printf 'event fp_elec export\nwait_log 10000 Exported to\nquit\n'
} > "$t/cmds1"
{
	echo "wait_log 60000 Entered the plan pa"; echo "sync 5000"; echo "frames 10"
	echo "event fp_image dump"
	shots reload
	cat <<C
event fp_image selall
frames 3
C
	ctrl C
	cat <<C
wait_log_any 3000 Copied 3 walls
frames 3
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
text pb
keypress return
wait_log 20000 Entered the plan pb
frames 3
click Button "Start editing"
wait_log 5000 Privileges:
frames 3
C
	ctrl V
	echo "wait_log 5000 Pasted:"; echo "sync 5000"; echo "frames 10"
	echo "event fp_image dump"
	shots paste
	echo "quit"
} > "$t/cmds2"
{
	cat <<C
wait_log 60000 Plans:
frames 10
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "pa.fpplan"
frames 5
click Button "Import"
wait_log 60000 Entered the plan pa
sync 5000
frames 10
event fp_image dump
C
	shots import
	echo "quit"
} > "$t/cmds3"
{
	cat <<C
wait_log 60000 Entered the plan pa
frames 3
tap Button "Start editing"
wait_log 20000 fp shell on
sync 5000
event fp_image paint
frames 10
C
	swipe 206 740 480
	cat <<C
event fp_touch_targets palette
screenshot $t/touch.png
tap Button "Choose an image..."
wait_log 5000 The file picker at
frames 3
click Button "a.png"
wait_log 10000 , 64 x 64
quit
C
} > "$t/cmds4"
drive() { # n, then env assignments
	local n=$1 size=1100x800 dir=$t/u
	shift
	[ "$n" = 3 ] && dir=$t/u2
	[ "$n" = 4 ] && size=412x900
	env BUILDAT_FP_NAME=owner "$@" timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w $size -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$dir" -a app/floorplanner/play -c @"$t/cmds$n" > "$t/f$n.log" 2>&1 ||
		fail "drive $n ($t/f$n.log: $(grep -a "Command sequence failed" "$t/f$n.log" | tail -1))"
	if grep -aq "stack traceback\|Crash: SIG" "$t/f$n.log"; then
		fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f$n.log")"
	fi
}
drive 1 BUILDAT_FP_PLAN=pa
cp "$t/u/exports/pa.fpplan" "$t/u2/exports/" || fail "no export ($t/f1.log)"
drive 2 BUILDAT_FP_PLAN=pa
drive 3
drive 4 BUILDAT_FP_PLAN=pa BUILDAT_TOUCH=1
python3 -I - "$t" <<'PY' || fail "the image entries ($t/f1.log ... f4.log)"
import hashlib, os, re, sys
t = sys.argv[1]
log = [open("%s/f%d.log" % (t, n), errors="replace").read() for n in (1, 2, 3, 4)]
def lines(i, pat):
    return [m for m in re.findall(pat, log[i]) if "cmdseq" not in m]
def name(f):
    h = hashlib.sha256(open(t + "/u/exports/" + f, "rb").read()).hexdigest()[:16]
    return "m_" + h + f[-4:].replace("jpeg", "jpg")
refused = lines(0, r"fp notice: error: Image refused: ([^\n]*)")
want = ["The picture is over 4 MiB", "The picture is 3000 x 8 pixels; 2048 a side at most",
    "Not a PNG or a JPEG picture"]
assert refused == want, refused
print("ok: refused: " + "; ".join(refused))
cap = lines(0, r"fp_image: cap 15: ([^\n]*)")
assert cap == ["A plan has at most 16 image materials; 14: ok"], cap
print("ok: 15 image entries in one edit refused, 14 taken (16 a plan)")
dumps = [lines(i, r"fp_image dump: ([^\n]*)") for i in range(3)]
d = dumps[0][0]
m = re.fullmatch(r"Img jpg (\S+) 80x40 ([0-9a-f]{6}) ready; "
    r"Img png (\S+) 64x64 ([0-9a-f]{6}) ready; 16 image entries", d)
assert m, d
assert m.group(1) == name("b.jpg") and m.group(3) == name("a.png"), d
assert m.group(2) != "9aa4b0" and m.group(4) != "9aa4b0", d
print("ok: " + d)
for f in (m.group(1), m.group(3)):
    assert os.path.exists(t + "/u/apps/floorplanner/saves/pa/images/" + f), f
assert dumps[1] == [d, d.replace("16 image entries", "2 image entries")], dumps[1]
print("ok: the same after pa's reload, and pasted in pb (pictures sent along)")
assert dumps[2] == [d], dumps[2]
print("ok: the same in pa's export imported")
assert lines(3, r'fp shell: touch targets \(palette\): [^\n]*Button "Choose an image\.\.\."'), \
    "no Choose an image... in the touch palette"
assert lines(3, r"fp image: \S+ on \d+, 64 x 64"), "no pick in touch mode"
print("ok: touch: Choose an image... in the Material tool's palette, a pick stored")
PY
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{wall,floor,pbr,reload,paste,import,touch}.png"
echo "PASS: image materials: picks, refusals, the cap, reload, paste, export/import, touch"
