#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# cost: ~6 s (2026-12-02)
# covers: 3rdparty/Urho3D/Source/Urho3D/Input/Input.cpp
# [TOUCH_MOUSE_FINGERS]: under BUILDAT_TOUCH=1 BUILDAT_TOUCH_MOUSE=1 the
# mouse makes fingers. A client-only dev app made here logs Urho3D's touch
# events, and the drive's mouse_* (the virtual mouse, which the emulation
# reads) makes them: a left drag one finger; a right drag two, 80 UI px
# apart about the pointer, moved together and lifted together; the wheel a
# pinch about the pointer, up spreading and down closing, lifted when the
# wheel rests, each notch at least 12 UI px a finger; the middle button
# and a wheel under a held button nothing; four notches in one event (a
# fast spin) closing a fresh pinch: begun again, never crossed, lifted,
# and a left drag after it one finger. A left or right drag's first
# finger is also the left button, as SDL makes of a real touch
# (MouseButtonDown and Up once), and a left drag moves the mouse
# (MouseMove); the wheel's pinch, a gesture, presses no button.
# A screenshot with the right drag's two dots: <tmp>/dots.png.
#   util/touch_mouse_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp touch_mouse; t=$CHECK_TMP
trap check_cleanup EXIT
a=$t/u/dev_apps/tmouse
mkdir -p "$a/launcher" "$a/main/client_lua"
echo '{"kind": "app", "name": "tmouse", "version": "0.1.0", "engine_api": 2}' > "$a/meta.json"
echo '{"engine_api": 2, "disable_cpp": true, "client_main": "init.lua", "dependencies": [{"module": "network"}, {"module": "client_lua"}, {"module": "client_data"}]}' > "$a/main/meta.json"
echo 'return function(ctx) return {{id = "play", label = "tmouse", run = function() ctx.launch{app = "tmouse"} end}} end' > "$a/launcher/init.lua"
cat > "$a/main/client_lua/init.lua" <<'L'
local log = buildat.Logger("tmouse")
local magic = require("buildat/core/urho3d")
log:info("tmouse: ready, scale " .. magic.ui.scale)
for _, e in ipairs({"TouchBegin", "TouchMove", "TouchEnd"}) do
	magic.SubscribeToEvent(e, function(_, d)
		log:info("tmouse: " .. e .. " " .. d:GetInt("TouchID") .. " " ..
				d:GetInt("X") .. " " .. d:GetInt("Y"))
	end)
end
for _, e in ipairs({"MouseButtonDown", "MouseButtonUp", "MouseMove"}) do
	magic.SubscribeToEvent(e, function(_, d)
		log:info("tmouse: " .. e .. " " .. (e == "MouseMove" and 0 or d:GetInt("Button")) .. " " ..
				(magic.input:GetMouseButtonDown(magic.MOUSEB_LEFT) and "1" or "0"))
	end)
end
magic.SubscribeToEvent("command_seq:mark", function(_, d)
	log:info("tmouse: mark " .. d:GetString("Param"))
end)
L
# Each gesture ends on its last finger's TouchEnd; the 50 ms delays are
# the mouse's own steps (the left drag two: Urho3D drops the first motion
# after a change of the mouse, so one step would send no MouseMove)
printf '%s\n' "wait_log_any 30000 tmouse: ready" "delay 500" \
	"mouse_pos 400 300" "mouse_down left" "delay 50" "mouse_pos 430 300" \
	"delay 50" "mouse_pos 450 300" \
	"delay 50" "mouse_wheel 1" "delay 50" "mouse_up left" \
	"wait_log 5000 tmouse: TouchEnd" "event mark left" \
	"mouse_pos 400 300" "mouse_down right" "delay 50" "mouse_pos 400 350" \
	"wait_log 5000 tmouse: TouchMove" "delay 100" "screenshot $t/dots.png" \
	"mouse_up right" "wait_log 5000 tmouse: TouchEnd" "delay 100" "event mark right" \
	"mouse_pos 400 300" "mouse_click middle" "wait_log_absent 300 tmouse: Touch" \
	"event mark middle" \
	"mouse_wheel 1" "delay 50" "mouse_wheel 1" "wait_log 5000 tmouse: TouchEnd" \
	"delay 100" "event mark up" \
	"mouse_wheel -1" "delay 50" "mouse_wheel -1" "wait_log 5000 tmouse: TouchEnd" \
	"delay 100" "event mark down" \
	"mouse_wheel -4" "wait_log 5000 tmouse: TouchEnd" "delay 400" "event mark four" \
	"mouse_down left" "delay 50" "mouse_pos 420 300" "delay 50" "mouse_up left" \
	"wait_log 5000 tmouse: TouchEnd" "event mark after" "quit" > "$t/drive.cmds"
(cd "$here/Build" && BUILDAT_TOUCH=1 BUILDAT_TOUCH_MOUSE=1 timeout 60 bin/buildat \
	-o launch_ui=launch_menu -w 800x600 -u 2 -l 3 -o sound_mute=1 -C "$t/c" \
	-D "$t/u" -a dev/tmouse/play -c @"$t/drive.cmds") > "$t/drive.log" 2>&1 ||
	fail "the drive ($t/drive.log): $(grep -ao 'Command sequence failed.*' "$t/drive.log" | head -1)"
python3 -I - "$t/drive.log" <<'PY' || fail "see above ($t/drive.log)"
import re, sys
lines = open(sys.argv[1], errors="replace").read().splitlines()
scale = float(next(m[1] for m in (re.search(r"tmouse: ready, scale ([\d.]+)", l) for l in lines) if m))
d = int(40 * scale)
parts, cur = {}, []
for l in lines:
    m = re.search(r"tmouse: (Touch\w+) (\d+) (-?\d+) (-?\d+)", l)
    if m and "wait_log" not in l and "absent" not in l:
        cur.append((m[1], int(m[2]), int(m[3]), int(m[4])))
    m = re.search(r"tmouse: (Mouse\w+) (\d+) ([01])", l)
    if m and "wait_log" not in l:
        cur.append((m[1], int(m[2]), int(m[3])))
    m = re.search(r"tmouse: mark (\w+)", l)
    if m:
        parts[m[1]], cur = cur, []
def kind(p, k): return [e for e in p if e[0] == k]
def buttons(p):  # the left button's downs and ups
    return [e[0] for e in p if e[0] in ("MouseButtonDown", "MouseButtonUp") and e[1] == 1]
def last_x(p):  # each finger's last position
    out = {}
    for e in p:
        if e[0] in ("TouchBegin", "TouchMove"): out[e[1]] = (e[2], e[3])
    return sorted(out.values())
ok = []
p = parts["left"]
assert len(kind(p, "TouchBegin")) == 1 and len(kind(p, "TouchEnd")) == 1, f"left: not one finger: {p}"
assert kind(p, "TouchBegin")[0][2:] == (400, 300) and last_x(p) == [(450, 300)], f"left: {p}"
assert buttons(p) == ["MouseButtonDown", "MouseButtonUp"], f"left: the button {p}"
assert kind(p, "MouseMove"), f"left: no MouseMove: {p}"
ok.append("a left drag one finger and the button, the wheel under it nothing")
p = parts["right"]
assert len(kind(p, "TouchBegin")) == 2 and len(kind(p, "TouchEnd")) == 2, f"right: not two fingers: {p}"
assert sorted(e[2:] for e in kind(p, "TouchBegin")) == [(400 - d, 300), (400 + d, 300)], f"right: down {p}"
assert last_x(p) == [(400 - d, 350), (400 + d, 350)], f"right: not moved together: {p}"
assert buttons(p) == ["MouseButtonDown", "MouseButtonUp"], f"right: the button not once: {p}"
ok.append(f"a right drag two fingers {2 * d} px apart, moved together, the button once")
assert parts["middle"] == [], f"middle: {parts['middle']}"
ok.append("the middle nothing")
for name, wider in [("up", True), ("down", False)]:
    p = parts[name]
    assert len(kind(p, "TouchBegin")) == 2 and len(kind(p, "TouchEnd")) == 2, f"wheel {name}: {p}"
    assert sorted(e[2:] for e in kind(p, "TouchBegin")) == [(400 - d, 300), (400 + d, 300)], f"wheel {name}: down {p}"
    (x0, y0), (x1, y1) = last_x(p)
    assert y0 == y1 == 300 and x0 + x1 == 800, f"wheel {name}: not about the pointer: {p}"
    # (two notches, each at least 12 UI px a finger)
    assert ((x1 - x0) - 2 * d if wider else 2 * d - (x1 - x0)) >= 4 * 12 * scale - 4, f"wheel {name}: {x1 - x0} apart from {2 * d}"
    assert buttons(p) == [], f"wheel {name}: a button: {p}"
    ok.append(f"wheel {name}: {2 * d} to {x1 - x0} px apart")
p = parts["four"]
nb = len(kind(p, "TouchBegin"))
assert nb >= 2 and nb == len(kind(p, "TouchEnd")) and buttons(p) == [], f"wheel -4: not lifted, or a button: {p}"
(x0, _), (x1, _) = last_x(p)
assert x0 < 400 < x1 and x0 + x1 == 800, f"wheel -4: crossed: {p}"
p = parts["after"]
assert len(kind(p, "TouchBegin")) == 1 and len(kind(p, "TouchEnd")) == 1, f"after: not one finger: {p}"
assert buttons(p) == ["MouseButtonDown", "MouseButtonUp"], f"after: the button {p}"
ok.append(f"wheel -4 at once: {nb // 2} pinches, ended {x1 - x0} px apart, lifted; a left drag after it")
print("ok: " + "; ".join(ok))
PY
echo "PASS: the mouse makes fingers under BUILDAT_TOUCH_MOUSE=1 ($t/dots.png)"
