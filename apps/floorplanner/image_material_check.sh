#!/bin/bash
# tier: full
# cost: ~3 min (2026-12-05)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/init.lua apps/floorplanner/main/client_data/Palette.glsl 3rdparty/Urho3D/Source/ThirdParty/STB/stb_image.h
# [FP_IMAGE_MATERIAL] Image palette entries. Made here: a.png (64 x 64, a
# dark frame, a blue corner at its top left, a text chunk), b.jpg (80 x
# 40, a checker in a frame, a red block at its top left, EXIF), big.png
# (noise, over 4 MiB), wide.png (3000 x 8), fake.png (text), deep.png
# (2048 x 2048 whose data inflates past its header's size), scans.jpg (a
# progressive 2048 x 2048 of 1000 scans), cut.jpg (b.jpg cut short just
# after the last FF of its scan), cut2.jpg (cut.jpg with an end marker) and
# q1.png, q2.png (3 MiB of noise each). deep.png decodes at its size in
# bounded memory and time (the inflate stops at the header's size). A
# local plan pa: "Choose an image..." while viewing refused; editing
# (event fp_image make): "Img png" and "Img jpg", 500 mm tiles, on a
# room's three walls (faces 2500 x 5000 inside, open to the south), its
# floor and a 2 x 2 x 2 volume; a.png put on the one, and deep.png,
# cut.jpg, cut2.jpg (stripped the same: the plan's already) and b.jpg on
# the other; big, wide, fake and scans refused by the server, each with
# its reason (scans by the decoder's bound, 64 scans at most); a.png
# again is the plan's already; 15 image entries in one edit refused (16 a
# plan), 14 taken. Each entry's file is "m_", the stored bytes' sha256's
# first 16 hex digits and its type, the text and EXIF left out. Drawn: on the
# north wall the blue corner at each tile's top left (not mirrored), on
# the floor the red block at its north-west (top north, not mirrored),
# read off the shots at points the client projects; no shader errors.
# Then the same entries (file, size, colour) and their pictures drawn
# ("ready"):
#   - pa opened again (the save);
#   - pb, the walls and room copied from pa and pasted there;
#   - pa's export imported in another user dir, after two copies of it
#     refused: one with its png picture named ../x, one with another
#     m_ name than its bytes';
#   - and in touch mode (412 x 900), the Material tool's palette with
#     "Choose an image..." working.
# Storage: qa (not the admin) in its plan pq: a.png and then q1.png on
# one entry, q2.png on another refused (5 MiB a user) with a.png's file
# kept (unused, but its room not enough), a.png on the first again (the
# plan's already), and q2.png taken: q1's file, no longer used, gone to
# make room.
# Shots: wall.png (the north wall from inside: 5 tiles across),
# floor.png, pbr.png (the default lighting, the east wall outside),
# reload.png, paste.png, import.png, touch.png (KEEP_TMP=1 keeps them).
#   apps/floorplanner/image_material_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_image_mat; t=$CHECK_TMP
mkdir -p "$t/u/exports" "$t/u2/exports"
python3 -I - "$t/u/exports" <<'PY' || fail "the pictures"
import os, random, struct, sys, zlib
from PIL import Image, ImageDraw, PngImagePlugin
d = sys.argv[1]
a = Image.new("RGB", (64, 64), (235, 235, 225))
g = ImageDraw.Draw(a)
g.rectangle([0, 0, 63, 63], outline=(120, 20, 20), width=4)
g.polygon([(4, 4), (28, 4), (4, 28)], fill=(30, 60, 200))
info = PngImagePlugin.PngInfo()
info.add_text("Comment", "private-a")
a.save(d + "/a.png", pnginfo=info)
b = Image.new("RGB", (80, 40), (40, 150, 60))
g = ImageDraw.Draw(b)
for y in range(0, 40, 10):
    for x in range(0, 80, 10):
        if (x + y) // 10 % 2:
            g.rectangle([x, y, x + 9, y + 9], fill=(230, 220, 90))
g.rectangle([0, 0, 79, 39], outline=(10, 10, 10), width=3)
g.rectangle([0, 0, 23, 11], fill=(220, 30, 30))
exif = Image.Exif()
exif[0x010e] = "private-b"
b.save(d + "/b.jpg", quality=92, exif=exif)
random.seed(1)
Image.frombytes("RGB", (1300, 1300), random.randbytes(1300 * 1300 * 3)).save(d + "/big.png")
assert os.path.getsize(d + "/big.png") > 4 * 1024 * 1024
Image.new("RGB", (3000, 8), (9, 9, 9)).save(d + "/wide.png")
open(d + "/fake.png", "w").write("not a picture\n")
for n in (1, 2):
    Image.frombytes("RGB", (1024, 1024), random.randbytes(1024 * 1024 * 3)).save(d + "/q%d.png" % n)
def chunk(k, v):
    return struct.pack(">I", len(v)) + k + v + struct.pack(">I", zlib.crc32(k + v))
z = zlib.compressobj(9)
data = b"".join(z.compress(bytes(1 << 20)) for _ in range(64)) + z.flush()
open(d + "/deep.png", "wb").write(b"\x89PNG\r\n\x1a\n" +
    chunk(b"IHDR", struct.pack(">IIBBBBB", 2048, 2048, 8, 6, 0, 0, 0)) +
    chunk(b"IDAT", data) + chunk(b"IEND", b""))
def seg(m, v):
    return b"\xff" + bytes([m]) + struct.pack(">H", len(v) + 2) + v
one = bytes([1] + [0] * 15) + b"\x00"
j = b"\xff\xd8" + seg(0xdb, b"\x00" + bytes([1] * 64)) + \
    seg(0xc2, struct.pack(">BHHB", 8, 2048, 2048, 1) + b"\x01\x11\x00") + \
    seg(0xc4, b"\x00" + one) + seg(0xc4, b"\x10" + one)
for sc in [(0, 0, 0)] + [(1, 63, 0x10)] * 1000:
    j += seg(0xda, b"\x01\x01\x00" + bytes(sc)) + b"\x00"
open(d + "/scans.jpg", "wb").write(j + b"\xff\xd9")
j = open(d + "/b.jpg", "rb").read()
k = j.rindex(b"\xff\x00")
assert k > j.index(b"\xff\xda")
open(d + "/cut.jpg", "wb").write(j[:k + 1])
open(d + "/cut2.jpg", "wb").write(j[:k + 1] + b"\xff\xd9")
PY
# deep.png by the engine's stb_image in 60 MB of address space and 5 s
cc -w -O1 -I"$here/3rdparty/Urho3D/Source/ThirdParty/STB" -x c - -o "$t/deep" -lm <<'C' ||
#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_PNG
#include "stb_image.h"
#include <stdio.h>
int main(int argc, char **argv)
{
	int x, y, n;
	if(!stbi_load(argv[1], &x, &y, &n, 0))
		return printf("%s\n", stbi_failure_reason());
	printf("%d x %d\n", x, y);
}
C
	fail "the stb_image probe"
deep=$(ulimit -v 61440; timeout 5 "$t/deep" "$t/u/exports/deep.png" 2>&1)
[ "$deep" = "2048 x 2048" ] || fail "deep.png: $deep"
echo "ok: deep.png decodes at 2048 x 2048 in 60 MB of address space and 5 s"
pick() {
	printf 'click Button "Choose an image..."\nwait_log 5000 The file picker at\nframes 3\nclick Button "%s"\n' "$1"
}
ctrl() { printf 'keydown ctrl\nframes 2\nkeypress %s\nframes 2\nkeyup ctrl\n' "$1"; }
# The north wall from inside, and the floor from above its south end
# (unlit: the pictures' own colours), and under the default PBR the east
# wall's outer face in the sun (inside, PBR is dark with any material).
# With $PX, the probe points: on the wall a.png's (tiles of 500 x 500,
# u = -x, v = -y) top left, top right and bottom left of a tile (blue,
# light, light); on the floor b.jpg's (500 x 250, top north: u = -x, v =
# z) top left, top right and bottom left (red, not, not)
shots() {
	echo "event fp_image unlit"
	printf 'event fp_elec cam3d 1250 1300 4900 180 0\nframes 10\n'
	[ -n "${PX:-}" ] && echo "event fp_image px 925 925 0 575 925 0 925 575 0"
	printf 'screenshot %s\n' "$t/$1.png"
	if [ -n "${2:-}" ]; then
		printf 'event fp_elec cam3d 1250 2200 4900 180 50\nframes 10\n'
		[ -n "${PX:-}" ] && echo "event fp_image px 1425 0 3538 1075 0 3538 1425 0 3712"
		printf 'screenshot %s\n' "$t/$2.png"
	fi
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
import() { # file, then what to wait for
	cat <<C
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "$1"
frames 5
click Button "Import"
wait_log 60000 $2
C
}
{
	cat <<C
wait_log 60000 Entered the plan pa
frames 3
event fp_image pick
wait_log_any 5000 The file picker at
frames 3
click Button "a.png"
wait_log 10000 Image refused:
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
	pick deep.png; echo "wait_log 10000 , 2048 x 2048"; echo "sync 5000"
	for f in cut.jpg cut2.jpg b.jpg; do
		pick $f; echo "wait_log 10000 , 80 x 40"; echo "sync 5000"
	done
	for f in big.png wide.png fake.png scans.jpg; do
		pick $f; echo "wait_log 10000 Image refused:"; echo "frames 3"
	done
	echo "event fp_image png"; echo "frames 3"
	pick a.png; echo "wait_log 10000 , 64 x 64"; echo "sync 5000"
	cat <<C
event fp_image cap
wait_log 10000 fp_image: cap 15
sync 5000
frames 5
event fp_image dump
C
	PX=1 shots wall floor pbr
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
	echo "wait_log 60000 Plans:"; echo "frames 10"
	for f in bad1 bad2; do
		import $f.fpplan "Plan refused:"
		printf 'frames 3\nclick Button "Back"\nframes 10\n'
	done
	import pa.fpplan "Entered the plan pa"
	echo "sync 5000"; echo "frames 10"; echo "event fp_image dump"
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
{
	cat <<C
wait_log 60000 Entered the plan pq
frames 3
click Button "Start editing"
wait_log 5000 Privileges:
frames 3
event fp_image two
wait_log 5000 fp_image: two
sync 5000
event fp_image png
frames 3
C
	pick a.png; echo "wait_log 10000 , 64 x 64"; echo "sync 5000"
	pick q1.png; echo "wait_log 10000 , 1024 x 1024"; echo "sync 5000"
	echo "event fp_image jpg"; echo "frames 3"
	pick q2.png; echo "wait_log 10000 Image refused:"; echo "frames 3"
	echo "event fp_image png"; echo "frames 3"
	pick a.png; echo "wait_log 10000 , 64 x 64"; echo "sync 5000"
	echo "event fp_image jpg"; echo "frames 3"
	pick q2.png; echo "wait_log 10000 , 1024 x 1024"; echo "sync 5000"
	echo "quit"
} > "$t/cmds5"
drive() { # n, then env assignments
	local n=$1 size=1100x800 dir=$t/u
	shift
	[ "$n" = 3 ] && dir=$t/u2
	[ "$n" = 4 ] && size=412x900
	env BUILDAT_FP_NAME=owner "$@" timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w $size -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$dir" -a app/floorplanner/play -c @"$t/cmds$n" > "$t/f$n.log" 2>&1 ||
		fail "drive $n ($t/f$n.log: $(grep -a "Command sequence failed" "$t/f$n.log" | tail -1))"
	cp "$t/c/buildat_server.log" "$t/s$n.log"
	if grep -aq "stack traceback\|Crash: SIG" "$t/f$n.log"; then
		fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f$n.log")"
	fi
	if grep -aq "Failed to compile\|Failed to link" "$t/f$n.log"; then
		fail "a shader: $(grep -a -m1 "Failed to compile\|Failed to link" "$t/f$n.log")"
	fi
}
drive 1 BUILDAT_FP_PLAN=pa
# pa's export, and two copies of it whose png picture is named otherwise
python3 -I - "$t/u/exports/pa.fpplan" "$t/u2/exports" <<'PY' || fail "no export ($t/f1.log)"
import re, shutil, struct, sys
f, out = sys.argv[1], sys.argv[2]
d = open(f, "rb").read()
shutil.copy(f, out)
n = re.search(rb"m_[0-9a-f]{16}\.png", d).group(0)
open(out + "/bad1.fpplan", "wb").write(d.replace(struct.pack("<Q", len(n)) + n,
    struct.pack("<Q", 4) + b"../x"))
open(out + "/bad2.fpplan", "wb").write(d.replace(n, b"m_0123456789abcdef.png"))
PY
drive 2 BUILDAT_FP_PLAN=pa
drive 3
drive 4 BUILDAT_FP_PLAN=pa BUILDAT_TOUCH=1
drive 5 BUILDAT_FP_PLAN=pq BUILDAT_FP_NAME=qa
python3 -I - "$t" <<'PY' || fail "the image entries ($t/f1.log ... f5.log)"
import hashlib, os, re, sys
from PIL import Image
t = sys.argv[1]
log = [open("%s/f%d.log" % (t, n), errors="replace").read() for n in (1, 2, 3, 4, 5)]
def lines(i, pat):
    return [m for m in re.findall(pat, log[i]) if "cmdseq" not in m]
refused = lines(0, r"fp notice: error: Image refused: ([^\n]*)")
want = ["You are viewing: switch to Editing in the menu",
    "The picture is over 4 MiB", "The picture is 3000 x 8 pixels; 2048 a side at most",
    "Not a PNG or a JPEG picture", "The picture does not decode"]
assert refused == want, refused
print("ok: refused: " + "; ".join(refused))
server1 = open(t + "/s1.log", errors="replace").read()
assert re.search(r"owner chose the picture m_\w+\.png, which pa has", server1), "a.png again"
print("ok: a.png again: the plan's already, answered alone")
cuts = lines(0, r"fp image: (\S+) on \d+, 80 x 40")
assert len(cuts) == 3 and cuts[0] == cuts[1] != cuts[2], cuts
assert lines(0, r"fp image: \S+ on \d+, 2048 x 2048"), "deep.png not taken"
print("ok: deep.png taken; cut.jpg and cut2.jpg stored as one (stripping it again keeps it)")
cap = lines(0, r"fp_image: cap 15: ([^\n]*)")
assert cap == ["A plan has at most 16 image materials; 14: ok"], cap
print("ok: 15 image entries in one edit refused, 14 taken (16 a plan)")
dumps = [lines(i, r"fp_image dump: ([^\n]*)") for i in range(3)]
d = dumps[0][0]
m = re.fullmatch(r"Img jpg (\S+) 80x40 ([0-9a-f]{6}) ready; "
    r"Img png (\S+) 64x64 ([0-9a-f]{6}) ready; 16 image entries", d)
assert m, d
assert m.group(2) != "9aa4b0" and m.group(4) != "9aa4b0", d
images = t + "/u/apps/floorplanner/saves/pa/images/"
for f in (m.group(1), m.group(3)):
    b = open(images + f, "rb").read()
    assert f == "m_" + hashlib.sha256(b).hexdigest()[:16] + f[-4:], f
    assert b"private" not in b, f + " kept its metadata"
assert m.group(1).endswith(".jpg") and m.group(3).endswith(".png"), d
print("ok: " + d + " (named by the stored bytes, the text and EXIF left out)")
# The probes: each point's pixel in its shot
px = lines(0, r"fp_image px: ([^\n]*)")
assert len(px) == 2, px
def rgb(shot, pts):
    im = Image.open(t + "/" + shot).convert("RGB")
    return [im.getpixel(tuple(int(v) for v in p.split())) for p in pts.split("; ")]
blue = lambda c: c[2] > c[0] + 60 and c[2] > c[1] + 40
light = lambda c: min(c) > 120 and not blue(c)
red = lambda c: c[0] > c[1] + 80 and c[0] > c[2] + 80
w, f = rgb("wall.png", px[0]), rgb("floor.png", px[1])
assert blue(w[0]) and light(w[1]) and light(w[2]), "wall: %s" % w
print("ok: the north wall: a.png's blue corner at a tile's top left, the top right and bottom left light %s" % w)
assert red(f[0]) and not red(f[1]) and not red(f[2]), "floor: %s" % f
print("ok: the floor: b.jpg's red block at a tile's north-west, not at its north-east or south-west %s" % f)
assert dumps[1] == [d, d.replace("16 image entries", "2 image entries")], dumps[1]
print("ok: the same after pa's reload, and pasted in pb (pictures sent along)")
bad = lines(2, r"Plan refused: ([^\n]*)")
assert bad == ["The file has a picture that a plan cannot use",
    "The file has an image material's picture that a plan cannot use"], bad
assert dumps[2] == [d], dumps[2]
print("ok: pa's export imported the same, its copies with ../x and a mismatched name refused")
assert lines(3, r'fp shell: touch targets \(palette\): [^\n]*Button "Choose an image\.\.\."'), \
    "no Choose an image... in the touch palette"
assert lines(3, r"fp image: \S+ on \d+, 64 x 64"), "no pick in touch mode"
print("ok: touch: Choose an image... in the Material tool's palette, a pick stored")
q = lines(4, r"fp notice: error: Image refused: ([^\n]*)")
assert len(q) == 1 and "Your plans use" in q[0], q
stored = [f for f in os.listdir(t + "/u/apps/floorplanner/saves/pq/images") if f.startswith("m_")]
got = lines(4, r"fp image: (\S+) on \d+, 1024 x 1024")
a = lines(4, r"fp image: (\S+) on \d+, 64 x 64")
again = re.findall(r"qa chose the picture (\S+), which pq has", open(t + "/s5.log", errors="replace").read())
assert len(a) == 2 and again == [a[0]], (a, again)
assert len(got) == 2 and sorted(stored) == sorted([a[0], got[1]]), (got, stored)
print("ok: storage: q2.png refused (%s) with the unused a.png kept, taken once q1 went unused, q1's file gone" % q[0])
PY
[ -n "${KEEP_TMP:-}" ] && echo "screenshots: $t/{wall,floor,pbr,reload,paste,import,touch}.png"
echo "PASS: image materials: picks, refusals, the cap, drawn tiles, reload, paste, export/import, touch, storage"
