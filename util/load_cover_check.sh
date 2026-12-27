#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~100 s (2026-12-27)
# covers: extensions/ui_utils/init.lua client/api.lua client/core/network/init.lua src/client/web/index.html builtin/kit/client_lua/module.lua apps/workbench/main/client_lua/init.lua apps/workbench/main/client_lua/join.lua builtin/kit/kit_play_grants.h builtin/replicate/replicate.cpp
# [WEB_LOAD_TIDY] A load is one cover and then the whole game. Workbench's
# web client in headless Chrome at a phone's size, every frame the page
# shows kept (web_drive's "film"):
#   - the first visit: the cover, then the login page;
#   - a chess game loaded again, the CPU slowed 4 times: the cover's
#     frames, its bar never going back, its two stripes where the page
#     has them, and then the game's, each as the
#     last one: no sky, no half board and no notice between;
#   - an empty game: its cover goes as whole, not by the 5 s limit;
#   - a desktop's first-person game loaded again, no click for the pointer
#     lock yet: the pause menu that brings comes after the whole game (and
#     the page without WebAssembly.instantiateStreaming, Safari 14's).
# And an app without Kit, natively, whose script calls load_cover() each
# frame and is never whole: the permission dialog it asks for is on top (its
# Decline is clicked), a key ends the cover, 5 s end the next, and no more
# of them come.
#   util/load_cover_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v "${CHROME:-google-chrome}" > /dev/null && [ -f "$here/web/buildat.wasm" ] ||
	skip "no Chrome or web/"
check_tmp load_cover; t=$CHECK_TMP
trap check_cleanup EXIT

mkdir -p "$t/app/main/client_lua"
cat > "$t/app/main/meta.json" <<'J'
{"engine_api": 2, "kind": "check", "disable_cpp": true, "client_main": "init.lua",
	"dependencies": [{"module": "network"}, {"module": "client_lua"}, {"module": "client_data"}]}
J
cat > "$t/app/main/client_lua/init.lua" <<'L'
local log = buildat.Logger("cover_check")
local magic = require("buildat/extension/urho3d")
local network = require("buildat/extension/network")
local ui_utils = require("buildat/extension/ui_utils")
local function never() return false end
local each = true
ui_utils.load_cover(never)
magic.SubscribeToEvent("Update", function()
	if each then ui_utils.load_cover(never) end
end)
network.http_get("https://127.0.0.1:9/", function(body, why)
	log:info("answered: " .. tostring(why))
	each = false
	ui_utils.load_cover(never)
end)
magic.SubscribeToEvent("KeyDown", function() each = true end)
L
start_server "$t/app.log" "STATUS Listening" 120 auto "$here/Build/bin/buildat_server" \
	-A 127.0.0.1 -m "$t/app" -D "$t/srv" -l 3 || fail "the server ($t/app.log)"
cat > "$t/app.cmds" <<C
wait_log 60000 Asking the user about
frames 10
screenshot $t/dialog.png
click Button "Decline"
wait_log 10000 load screen: made for the game's cover
frames 3
screenshot $t/cover.png
keypress a
wait_log 1000 load cover: gone, the user pressed
wait_log 10000 load cover: gone, not whole in 5 s
frames 30
screenshot $t/end.png
quit
C
run_client 60 "$t/app_client.log" timeout 60 "$here/Build/bin/buildat" -C "$t/c" -D "$t/u" \
	-w 1000x700 -l 3 -o sound_mute=1 -s "127.0.0.1:$SERVER_PORT" -c @"$t/app.cmds"
kill "$SERVER_PID"
grep -aq "Command sequence complete" "$t/app_client.log" ||
	fail "the app's cover: $(grep -a "Command sequence failed" "$t/app_client.log" | tail -1) ($t/app_client.log)"
gone=$(grep -a "I ui_utils: load cover: gone" "$t/app_client.log" | sed 's/.*gone, //' | tr '\n' ';')
[ "$gone" = "the client asks;the user pressed;not whole in 5 s;" ] ||
	fail "the app's covers: $gone ($t/app_client.log)"
echo "ok: an app's cover each frame: under the permission dialog, gone at a key and after 5 s"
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
	["eval", "console.log('CHECK: stripes ' + ['load1', 'load2'].map(function(n){ var s = document.getElementById(n).style; return parseFloat(s.top) + ' ' + (parseFloat(s.top) + parseFloat(s.height)); }).join(' ')), 'mark'"],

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
cat > "$t/desk.json" <<'J'
[
	["init", "delete WebAssembly.instantiateStreaming"],
	["nav", "${URL}"],
	["waitlog", "accounts: the login page shown", 120], ["frames", 30],
	["key", "Tab"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["key", "Tab"], ["frames", 2], ["key", "Enter"], ["wait", 500],
	["selall"], ["frames", 2], ["type", "webboss"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["type", "checkpass12"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["type", "checkpass12"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["type", "${SETUP_CODE}"], ["frames", 2], ["key", "Tab"], ["frames", 2],
	["key", "Enter"], ["waitlog", "Joined as webboss", 30],
	["waitlog_any", "server window: the page ntfy", 30], ["frames", 3],
	["click", "Button", "Don't add"], ["frames", 3],
	["waitlog_any", "world_menu: the list shown, 0 worlds", 30], ["frames", 3],
	["click", "Button", "New game..."],
	["waitlog", "world_menu: the name screen shown", 10], ["frames", 3],
	["click", "DropDownList", "▼"], ["waitlog", "dropdown_[0-9]+ open", 10], ["frames", 3],
	["click", "Text", "Puzzle room"], ["waitlog", "world_menu: template picked", 10],
	["frames", 3], ["click", "Button", "Create"],
	["waitlog", "kit: the load is over", 60], ["frames", 5], ["shot", "${OUT}/made.png"],
	["nav", "${URL}"],
	["waitlog", "accounts: the login page shown", 60], ["frames", 10],
	["key", "Tab"], ["frames", 2], ["type", "checkpass12"], ["frames", 2],
	["click", "Button", "[ ] Keep me logged in"], ["frames", 5],
	["click", "Button", "Join"],
	["waitlog", "kit: the load is over", 60], ["frames", 5], ["shot", "${OUT}/again.png"],
	["click", "Button", "Play mode"], ["waitlog", "kit editor: edit mode off", 10], ["frames", 5],
	["eval", "console.log('CHECK: again'), 'mark'"],
	["cpu", 4], ["nav", "${URL}"],
	["waitlog", "load cover: gone", 60],
	["waitlog", "pause: the menu shown", 10], ["frames", 5], ["shot", "${OUT}/menu.png"]
]
J
TOUCH=0 WEB_DRIVE_VIEWPORT=1000x700@1 "$here/util/web_drive.sh" chrome workbench "$t/desk.json" "$t/desk" ||
	fail "the desktop's drive ($t/desk)"
log=$(sed -n '/CHECK: again/,$p' "$t/desk/page.log" | grep -ao "load cover: gone.*\|pause: the menu shown\|mouse look: .*")
echo "$log"
[ "$(head -1 <<< "$log")" = "load cover: gone, whole" ] ||
	fail "the desktop's cover ($t/desk)"
echo "ok: a desktop's first-person game whole, then the menu for the lock not given"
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
def two(im):
    """the two stripes' rows, or None: by the last columns, past the bar"""
    w, h = im.size
    on = [sum(sum(im.getpixel((x, y))) for x in range(w - 12, w - 4)) / 24 > 0x1a for y in range(h - 1)]
    at = [y for y in range(1, h - 1) if on[y] != on[y - 1]]
    return at if len(at) == 4 else None
both = []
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
            if two(im):
                both.append(two(im))
    assert re.fullmatch("[^c]*c{5,}w+", kinds), name + ": " + kinds
    first = int(os.path.basename(fs[kinds.index("c")])[:-4])
    whole = int(os.path.basename(fs[kinds.rindex("c") + 1])[:-4])
    print("ok: %s: %d frames of the cover, the bar to %.2f, then the whole after %.1f s" %
        (name, kinds.count("c"), at, (whole - first) / 1000))
film("login")
film("chess")

# The client's two (the second the game's name) where the page would put
# its own (its second comes a second into a wait, which no load here has)
log = open(out + "/page.log", errors="replace").read()
page = [float(v) for v in re.search("CHECK: stripes (.*)", log).group(1).split()]
eng = both[-1]
print("the stripes: the page's %s, the client's %s" % (page, eng))
assert all(abs(a - b) <= 1 for a, b in zip(page, eng)), "the stripes moved"
end = log[log.index("CHECK: empty"):]
assert re.search("load cover: gone, whole", end), "the empty game's cover: " + \
    str(re.findall("load cover: .*|kit: the load is over.*", end))
print("ok: an empty game's cover gone as whole")
PY
echo "PASS: a load is one cover, then the login or the whole game; under the client's dialogs, gone at a key and after 5 s"
# vim: set noet ts=4 sw=4:
