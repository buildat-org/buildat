#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/panel.lua
# [FP_COLOR_SCALE]: the colour picker picks what is under the pointer at
# the editor's text size (floorplanner_font 80, the default, and 100) and
# a UI scale of 1.25. A material's Paint chip opens the picker; a click at
# the middle of a tile near the sheet's far corner (its rectangle from
# fp_touch_targets over the sheet's texel columns and rows, the rows made
# here from colors*.txt as editor.lua makes them) takes that tile's colour;
# a click on the wheel at 45 degrees, 0.6 out, takes hue 1/8 at
# saturation 0.6. A shot of the picker after the sheet's pick
# (KEEP_TMP=1 keeps it): the white frame on the tile clicked.
#   apps/floorplanner/color_pick_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_color; t=$CHECK_TMP
for font in 80 100; do
	mkfifo "$t/f$font"
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pc timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w 1600x900 -u 1.25 -l 3 -o sound_mute=1 \
		-o floorplanner_font=$font -C "$t/c$font" -D "$t/u$font" \
		-a app/floorplanner/play -c - > "$t/f$font.log" 2>&1 < "$t/f$font" &
	cli=$!; CHECK_PIDS+=($cli)
	python3 -I - "$t/f$font.log" "$t/f$font" "$here/apps/floorplanner/main/client_data" \
		"$t/pick$font.png" <<'PY' || fail "at $font %: the drive ($t/f$font.log)"
import colorsys, math, os, re, sys, time
log, fifo, data, shot = sys.argv[1:5]
w = open(fifo, "w")
def send(*c):
    w.write("\n".join(c) + "\n")
    w.flush()
def fail(why):
    print("FAIL: " + why, flush=True)
    send("quit")
    sys.exit(1)
def wait_log(text, secs):
    t0 = time.time()
    while time.time() - t0 < secs:
        if text in open(log, errors="replace").read():
            return
        time.sleep(0.2)
    fail("no %r in %d s" % (text, secs))
n = 0
# The buttons and fields shown: (kind, label, x, y, w, h) in pixels
def targets():
    global n
    n += 1
    send("frames 3", "event fp_touch_targets t%d" % n)
    wait_log("touch targets (t%d): " % n, 10)
    m = re.search(r"touch targets \(t%d\): (.*)" % n, open(log, errors="replace").read())
    return [(k, l, int(x), int(y), int(a), int(b)) for k, l, x, y, a, b in
            re.findall(r'(\w+) "([^"]*)" (-?\d+) (-?\d+) (\d+) (\d+)', m.group(1))]
def click(x, y):
    send("mouse_pos %d %d" % (x, y), "frames 3", "mouse_down left", "frames 2",
         "mouse_up left", "frames 3")
# Until a field reads a colour pred accepts; that colour
def wait_value(pred, what):
    for _ in range(10):
        for e in targets():
            if e[0] == "LineEdit" and re.fullmatch("[0-9a-f]{6}", e[1]) and pred(int(e[1], 16)):
                return int(e[1], 16)
    fail("no field came to read " + what)

send("wait_log 60000 Entered the plan pc", "frames 3", 'click DropDownList "fp_mode"',
     "wait_log 3000 fp_mode open", "frames 3", 'click Text "fp_mode: Editing"',
     "wait_log 5000 Privileges:", "frames 5")
wait_log("Privileges:", 120)
# The Paint chip: the square button right of the palette's second colour
# field (Own colour, Paint)
els = targets()
hexes = [e for e in els if e[0] == "LineEdit" and re.fullmatch("[0-9a-f]{6}", e[1])]
if len(hexes) < 2:
    fail("no Own colour and Paint fields: %s" % els)
f = hexes[1]
chip = [e for e in els if e[0] == "Button" and e[1] == "" and e[2] > f[2] and
        abs(e[3] + e[5] / 2 - f[3] - f[5] / 2) < f[5] and abs(e[4] - e[5]) <= 1]
if not chip:
    fail("no chip beside the Paint field: %s" % els)
c = chip[0]
click(c[2] + c[4] // 2, c[3] + c[5] // 2)
send("frames 5")
els = targets()
sheet = [e for e in els if e[0] == "Button" and e[1] == "" and e[4] > 300]
disk = [e for e in els if e[0] == "Button" and e[1] == "" and 60 < e[4] < 300 and
        abs(e[4] - e[5]) <= 1]
if not sheet or not disk:
    fail("no sheet or wheel in the picker: %s" % els)
sheet, disk = max(sheet, key=lambda e: e[4]), disk[0]

# The sheet's columns, as editor.lua's load_named and panel.lua's
# color_picker make them: the paints in file order, a column a family
# or twelve, 95 columns to a band of 13 rows
rows = []
for name in ("colors.txt", "colors_tikkurila.txt"):
    for line in open(os.path.join(data, name)):
        m = re.match(r"^([A-Za-z0-9]+)\|([^|]+)\|([0-9a-fA-F]{6})\|?([^|]*)$",
                     line.rstrip("\r\n"))
        if m and m.group(1) == "paint":
            fam = m.group(4) or None
            if not rows or len(rows[-1][1]) == 12 or fam != rows[-1][0]:
                rows.append((fam, []))
            rows[-1][1].append(int(m.group(3), 16))
W, H = min(len(rows), 95), math.ceil(len(rows) / 95) * 13 - 1
tw, th = sheet[4] / W, sheet[5] / H
if abs(tw - th) > 0.3:
    fail("the sheet %dx%d px is not %dx%d square tiles" % (sheet[4], sheet[5], W, H))
def tile(x, y):
    if x < 0 or y < 0 or x >= W or y >= H:
        return None
    i = y // 13 * 95 + x
    return rows[i][1][y % 13] if i < len(rows) and y % 13 < len(rows[i][1]) else None
# Far from the corner (where an unscaled tile drifts most), light (the
# wheel's pick keeps its value), unlike its neighbours
def ok(x, y):
    v = tile(x, y)
    return v is not None and max(v >> 16, v >> 8 & 255, v & 255) >= 150 and all(
        tile(x + i, y + j) != v for i in (-1, 0, 1) for j in (-1, 0, 1) if i or j)
x, y = next((x, y) for y in range(H - 1, H // 2, -1)
            for x in range(W - 2, W // 2, -1) if ok(x, y))
want = tile(x, y)
click(sheet[2] + (x + 0.5) * tw, sheet[3] + (y + 0.5) * th)
got = wait_value(lambda v: v == want, "%06x (tile %d,%d)" % (want, x, y))
print("ok: the sheet's tile %d,%d of %dx%d (%.2f px) picked %06x" % (x, y, W, H, tw, got),
      flush=True)
send("screenshot " + shot)

cx, cy, r = disk[2] + disk[4] / 2, disk[3] + disk[5] / 2, disk[4] / 2 * 0.6
# A value no field read before (the palette's Own colour is a field too)
before = {int(e[1], 16) for e in targets()
          if e[0] == "LineEdit" and re.fullmatch("[0-9a-f]{6}", e[1])}
click(cx + r * math.cos(math.pi / 4), cy - r * math.sin(math.pi / 4))
got = wait_value(lambda v: v not in before, "the wheel's pick")
h, s, v = colorsys.rgb_to_hsv((got >> 16) / 255, (got >> 8 & 255) / 255, (got & 255) / 255)
if abs(h - 0.125) > 0.03 or abs(s - 0.6) > 0.06:
    fail("the wheel at 45 degrees, 0.6 out, picked %06x: hue %.3f, saturation %.2f" % (got, h, s))
print("ok: the wheel picked %06x, hue %.3f, saturation %.2f" % (got, h, s), flush=True)
send("frames 3", "quit")
PY
	wait "$cli" || fail "at $font %: the client ($t/f$font.log)"
	if grep -aq "stack traceback\|Crash: SIG" "$t/f$font.log"; then
		fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f$font.log")"
	fi
	[ -n "${KEEP_TMP:-}" ] && echo "screenshot: $t/pick$font.png"
done
echo "PASS: the colour picker picks the tile and the hue under the pointer at 80 and 100 %"
