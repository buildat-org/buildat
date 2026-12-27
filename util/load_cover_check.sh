#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~60 s (2026-12-27)
# covers: extensions/ui_utils/init.lua src/client/web/index.html builtin/kit/client_lua/module.lua apps/workbench/main/client_lua/init.lua apps/workbench/main/client_lua/join.lua builtin/kit/kit_play_grants.h builtin/replicate/replicate.cpp
# [WEB_LOAD_TIDY] A load is one cover and then the whole game. Workbench's
# web client in headless Chrome at a phone's size, every frame the page
# shows kept (web_drive's "film"):
#   - the first visit: the cover, then the login page;
#   - a chess game loaded again, the CPU slowed 4 times: the cover's
#     frames, its bar never going back, and then the game's, each as the
#     last one: no sky, no half board and no notice between;
#   - an empty game: its cover goes as whole, not by the 5 s limit.
#   util/load_cover_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v "${CHROME:-google-chrome}" > /dev/null && [ -f "$here/web/buildat.wasm" ] ||
	skip "no Chrome or web/"
check_tmp load_cover; t=$CHECK_TMP
trap check_cleanup EXIT
cat > "$t/steps.json" <<'J'
[
	["film", "${OUT}/login"], ["nav", "${URL}"],
	["waitlog", "accounts: the login page shown", 120], ["frames", 30],
	["film", ""],
	["key", "Tab"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["key", "Tab"], ["frames", 2], ["key", "Enter"], ["wait", 500],
	["selall"], ["frames", 2], ["type", "webboss"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["type", "checkpass12"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["type", "checkpass12"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["type", "${SETUP_CODE}"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["key", "Enter"], ["waitlog", "Joined as webboss", 30],
	["waitlog_any", "server window: the page ntfy", 30], ["frames", 3],
	["tap", "Button", "Don't add"], ["frames", 3],
	["waitlog_any", "world_menu: the list shown, 0 worlds", 30], ["frames", 3],
	["tap", "Button", "Make a board game*"],
	["waitlog", "world_menu: the quick page shown", 10], ["frames", 3],
	["tap", "Button", "Chess"],
	["waitlog", "kit: the load is over", 60], ["frames", 5],

	["nav", "${URL}"],
	["waitlog", "accounts: the login page shown", 60], ["frames", 10],
	["key", "Tab"], ["frames", 2], ["type", "checkpass12"], ["frames", 2],
	["tap", "Button", "[ ] Keep me logged in"], ["frames", 5],
	["tap", "Button", "Join"],
	["waitlog", "kit: the load is over", 60], ["frames", 5],

	["cpu", 4], ["film", "${OUT}/chess"], ["nav", "${URL}"],
	["waitlog", "kit: the load is over", 60],
	["waitlog", "load cover: gone, whole", 10], ["frames", 30],
	["film", ""], ["cpu", 1],

	["tap", "Button", "Menu"], ["waitlog", "pause: the menu shown", 10], ["frames", 5],
	["tap", "Button", "Games..."],
	["waitlog", "world_menu: the list shown", 20], ["frames", 5],
	["tap", "Button", "New game..."],
	["waitlog", "world_menu: the name screen shown", 10], ["frames", 5],
	["type", "Bare"], ["frames", 5],
	["eval", "console.log('CHECK: empty'), 'mark'"],
	["tap", "Button", "Create"],
	["waitlog", "load cover: gone", 60], ["frames", 5], ["shot", "${OUT}/empty.png"]
]
J
TOUCH=1 WEB_DRIVE_VIEWPORT=412x915@1 "$here/util/web_drive.sh" chrome workbench "$t/steps.json" "$t/out" ||
	fail "the web drive ($t/out)"
python3 -I - "$t/out" <<'PY' || fail "see above ($t/out)"
import glob, os, re, sys
from PIL import Image, ImageChops
out = sys.argv[1]
def off(im, to, px):
    """the part of im's pixels more than px off `to`, outside the stripes and
    the last row, which a scaled UI's root, rounded down, leaves black"""
    d = ImageChops.difference(im, to).convert("L").point(lambda v: 255 * (v > px))
    w, h = im.size
    d.paste(0, (0, int(h * .42), w, int(h * .6)))
    d.paste(0, (0, h - 1, w, h))
    return sum(1 for v in d.getdata() if v) / (w * h)
def bar(im):
    w, h = im.size
    best = 0
    for y in range(int(h * .42), int(h * .6), 2):
        n = 0
        while n < w and 0x30 < im.getpixel((n, y))[0] < 0x60 and im.getpixel((n, y))[2] < 0x30:
            n += 1
        best = max(best, n)
    return best / w
def film(name):
    fs = sorted(glob.glob("%s/%s/*.jpg" % (out, name)))
    ims = [Image.open(f).convert("RGB") for f in fs]
    last = ims[-1]
    dark = Image.new("RGB", last.size, (0x15, 0x15, 0x1a))
    assert off(last, dark, 40) > .05, name + ": it ends in the cover"
    kinds, at = "", 0
    for f, im in zip(fs, ims):
        if im.size == last.size and off(im, last, 40) < .01:
            kinds += "w"
        elif im.size == last.size and off(im, dark, 12) == 0:
            kinds += "c"
        else:
            kinds += "?"
        # (what the last page showed goes first)
        if kinds[-1] == "?" and "c" in kinds:
            im.save(out + "/bad.png")
            last.save(out + "/last.png")
            raise AssertionError("%s: %s is neither the cover nor the whole: %s" % (name, f, kinds))
        if kinds[-1] == "c":
            b = bar(im)
            assert b > at - .02, "%s: the bar back from %.2f to %.2f at %s" % (name, at, b, f)
            at = max(at, b)
    assert re.fullmatch("[^c]*c{5,}w+", kinds), name + ": " + kinds
    first = int(os.path.basename(fs[kinds.index("c")])[:-4])
    whole = int(os.path.basename(fs[kinds.rindex("c") + 1])[:-4])
    print("ok: %s: %d frames of the cover, the bar to %.2f, then the whole after %.1f s" %
        (name, kinds.count("c"), at, (whole - first) / 1000))
film("login")
film("chess")
log = open(out + "/page.log", errors="replace").read()
end = log[log.index("CHECK: empty"):]
assert re.search("load cover: gone, whole", end), "the empty game's cover: " + \
    str(re.findall("load cover: .*|kit: the load is over.*", end))
print("ok: an empty game's cover gone as whole")
PY
echo "PASS: a load is one cover, then the login or the whole game"
# vim: set noet ts=4 sw=4:
