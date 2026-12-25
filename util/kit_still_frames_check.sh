#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~70 s, ~2.5 min with a cold module cache (2026-12-25)
# covers: builtin/kit/client_lua/module.lua builtin/kit/client_lua/controls.lua builtin/kit/client_lua/ui.lua builtin/kit/client_lua/players.lua builtin/kit/client_lua/environment.lua src/client/app.cpp client/packet.lua
# [KIT_STILL_FRAMES] Kit draws only when something changes, by itself. A
# fresh Workbench project, kitboss (the admin) on a headless weston's
# Xwayland; kit/controls 3 (top_down, body false), local/tiles 4 (a client
# part's board: a square that slides over half a second to where the shared
# state says; its on_update answers false at rest), local/clock 5 (a `ui`
# text counting by {since}):
#   1. in play at rest: 5 s with a few frames at most, the picture the same;
#   2. a click on the board: the part's tween drawn (its frames), then still;
#      the square where it went (a screenshot's pixels);
#   3. kitpal, a second player, clicks: drawn on kitboss's screen by the
#      state's change alone, then still;
#   4. the clock counting: ten frames a second, its text's tenths; stopped:
#      still;
#   5. input while still (the window resized by xdotool; Xwayland's pointer
#      warp reaches no window here): a frame within 20 ms of its event;
#   6. a door (kit/door, its part's swing) opened by an input: drawn, then
#      still;
#   7. the part put again answering nothing (Kit API 1's first way): every
#      frame; put back: still;
#   8. edit mode at rest: as 1; the pause menu open: as 1;
#   9. body true: every frame, and with [WEB_FRAME_CAP] kit/controls' max_fps
#      15, fifteen a second; in the editor and Ended a standing one still;
#      body false: still again.
# Read from the client's "idle frames" lines (-l 4) and wait_log_absent's
# count of the frames drawn. KEEP_TMP=1 keeps the screenshots.
#   util/kit_still_frames_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xdotool; do
	command -v $c > /dev/null || skip "no $c"
done
check_tmp kit_still_frames; t=$CHECK_TMP
trap check_cleanup EXIT
cd "$here/Build"
check_build
# (a pointer over a window on the user's screen is input; pixman: the
# compositor on no GPU)
weston --backend=headless --renderer=pixman --xwayland \
	--socket=buildat-still-$$ --width=1100 --height=800 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
d=
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
export DISPLAY=$d
egl=$(ls /usr/share/glvnd/egl_vendor.d/*_mesa.json 2>/dev/null | head -1)
[ -n "$egl" ] && export __EGL_VENDOR_LIBRARY_FILENAMES=$egl
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_WORKBENCH_STONE=1
export BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_CREATE=1
SL=$t/srv.log CL=$t/boss.log
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 ||
	fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"

cat > "$t/tiles.lua" <<'LUA'
return {
	version = 1,
	state = {x = {default = -1, shared = true}},
	outputs = {go = "none", stop = "none", door = "none"},
	on_report = function(c, by, v)
		if type(v) == "string" then
			c:emit(v)
		else
			c.state.x = v
		end
	end,
}
LUA
cat > "$t/tiles_client.lua" <<'LUA'
local kit = require("buildat/module/kit")
local magic = require("buildat/extension/urho3d")
return {
	on_add = function(e)
		kit.shapes(e.node:CreateChild("ground"), {{pts = {{-3, -2}, {3, -2}, {3, 2}, {-3, 2}},
			y = 0.01, color = "#202838"}})
		local n = e.node:CreateChild("piece")
		kit.shapes(n, {{pts = {{-0.5, -0.5}, {0.5, -0.5}, {0.5, 0.5}, {-0.5, 0.5}},
			y = 0.05, color = "#ffcc00"}})
		e.piece, e.x = n, e.state.x or -1
		n.position = magic.Vector3(e.x, 0, 0)
	end,
	on_click = function(e, hit)
		-- The far row: the outputs
		local far = hit.at[3] > 1 or hit.at[3] < -1
		kit.report(not far and -(e.state.x or -1) or
				hit.at[1] < -1 and "go" or hit.at[1] < 1 and "stop" or "door")
		return true
	end,
	on_update = function(e, dt)
		local want = e.state.x or -1
		if e.x == want then
			return REST
		end
		local step = 4 * dt
		if math.abs(want - e.x) <= step then
			e.x = want
			e:log("at " .. want)
		else
			e.x = e.x + (want > e.x and step or -step)
		end
		e.piece.position = magic.Vector3(e.x, 0, 0)
	end,
}
LUA
cat > "$t/clock.lua" <<'LUA'
return {
	version = 1,
	no_position = true,
	ui = {kind = "text", text = "Time {value:time1}", anchor = "top", x = 0, y = 5, size = 5},
	state = {value = {default = 0, shared = true}, shown = {default = true, shared = true}},
	inputs = {go = "none", stop = "none"},
	outputs = {},
	on_input = function(c, input)
		c.state.value = input == "go" and {since = c.now} or 0
	end,
}
LUA

cat > "$t/p.py" <<'PY'
import json, os, re, subprocess, sys, time
from PIL import Image, ImageChops
t, CL, SL, GL, pid = sys.argv[1:6]
def ok(what):
    print("ok:", what, flush=True)
def log(f=CL):
    try:
        return open(f, errors="replace").read()
    except FileNotFoundError:
        return ""
def until(f, what, secs=10):
    for i in range(secs * 10):
        v = f()
        if v:
            return v
        time.sleep(0.1)
    raise AssertionError("not in %d s: %s" % (secs, what))
def cmd(*lines):
    os.write(3, ("\n".join(lines) + "\n").encode())
def step(regex, *lines, secs=10, f=CL):
    m = len(log(f))
    cmd(*lines)
    return until(lambda: re.search(regex, log(f)[m:]), regex, secs)
def ed(want, **op):
    step(want, "event kit_edit " + json.dumps(op), "sync 5000", f=SL)
def param(id, name, value):
    cmd("event kit_edit " + json.dumps({"op": "set", "id": id, "comp": 0,
        "param": name, "value": value}), "sync 5000")
def put(name, client=None):
    op = {"op": "put", "name": name, "source": open("%s/%s.lua" % (t, name)).read()}
    if client is not None:
        op["client"] = client
    step(name + ": Saved", "event kit_type " + json.dumps(op), secs=20)
def shot(name):
    cmd("screenshot %s/%s" % (t, name))
    until(lambda: os.path.exists("%s/%s" % (t, name)), name)
    time.sleep(0.2)
    return Image.open("%s/%s" % (t, name)).convert("RGB")
def frames(ms):
    """The frames drawn in ms with nothing to do for the drive"""
    m = len(log())
    cmd("wait_log_absent %d nothing at all" % ms)
    return int(until(lambda: re.search(r"not seen in %d ms, (\d+) frames drawn" % ms, log()[m:]),
        "the wait", ms // 1000 + 8).group(1))
STILL = r"idle frames: still after frame \d+, the next due in (\d+) ms"
def rest(what, secs=20, most=4):
    """Waited till still with nothing due soon; then 5 s, a few frames"""
    until(lambda: int((re.findall(STILL + "|idle frames: frame", log()) or [""])[-1] or 0)
        >= 3000, what + ": still with nothing due", secs)
    n = frames(5000)
    assert n <= most, "%s: %d frames in 5 s while still" % (what, n)
    return n
def piece(im):
    """The yellow piece's middle, as a part of the picture's width"""
    xs = [x for x in range(0, im.width, 2) for y in range(0, im.height, 4)
        if im.getpixel((x, y))[0] > 180 and im.getpixel((x, y))[1] > 130 and
        im.getpixel((x, y))[2] < 90]
    assert len(xs) > 50, "no piece in the picture"
    return sum(xs) / len(xs) / im.width

until(lambda: "Joined as kitboss" in log(), "the join", 120)
step("server window: closed", "wait_log_any 30000 server window: the page ntfy",
    "frames 3", "click Button \"Don't add\"", secs=40)
until(lambda: "kit editor: edit rights: yes" in log(), "the edit rights", 60)
tiles = open(t + "/tiles_client.lua").read()
cmd('event kit_edit {"op": "mode", "on": true}', "sync 5000")
put("tiles", tiles.replace("REST", "false"))
put("clock")
P = lambda n, id, x, y, z, **k: ed(r"placed %s %d\b" % (n, id), op="place", type=n, pos=[x, y, z], **k)
P("kit/controls", 3, 0, 1, 0)
param(3, "camera", "top_down")
param(3, "body", False)
P("local/tiles", 4, 0, 1, 0)
P("local/clock", 5, 0, 1, 0)
P("kit/door", 6, 4, 1, 0)
for out, to, i in (("go", 5, "go"), ("stop", 5, "stop"), ("door", 6, "open")):
    cmd("event kit_edit " + json.dumps({"op": "link", "id": 4, "comp": 0,
        "output": out, "to": to, "input": i}), "sync 5000")
step("kit: a frame only when something changes", 'event kit_edit {"op": "mode", "on": false}') \
    if "kit: a frame only when something changes" not in log() else \
    cmd('event kit_edit {"op": "mode", "on": false}', "sync 5000")
# 1. At rest
rest("in play")
a = shot("a.png")
n = rest("in play")
b = shot("b.png")
assert ImageChops.difference(a, b).getbbox() is None, "the picture changed at rest"
x0 = piece(b)
ok("in play at rest: %d frames in 5 s, the picture the same" % n)
# 2. A click: the part's tween
def moved(what, start, away):
    m = len(log())
    start()
    until(lambda: re.search(r"entity 4's client part: at %d\b" % away, log()[m:]), what + ": the piece there")
    f = [int(x) for x in re.findall(r"idle frames: (?:frame |still after frame )(\d+)", log()[m:])]
    n = rest(what)
    x = piece(shot(what.replace(" ", "_") + ".png"))
    return n, x
n, x1 = moved("a click", lambda: cmd("event kit_click_at 1 1 0"), 1)
assert abs(x1 - x0) > 0.05, ("the piece not moved on the screen", x0, x1)
ok("a click: the piece from %.3f to %.3f of the width, then %d frames in 5 s" % (x0, x1, n))
# 3. Another player's
g = open(t + "/pal.cmd", "w", buffering=1)
until(lambda: "Joined as kitpal" in log(GL) and "kit: controls: camera top_down" in log(GL),
    "the second player in", 90)
rest("a second player in")
n, x2 = moved("another's click", lambda: g.write("event kit_click_at 1 1 0\n"), -1)
assert abs(x2 - x0) < 0.01, ("the piece not back on the screen", x0, x2)
ok("another player's: drawn, the piece back at %.3f, then %d frames in 5 s" % (x2, n))
g.write("quit\n")
until(lambda: "kitpal" in log(SL)[-3000:], "the second player out")
# 4. The clock by tenths
def inp(name):
    cmd("event kit_click_at %d 1 1.5" % {"go": -2, "stop": 0, "door": 2}[name])
inp("go")
time.sleep(1)
n = frames(3000)
assert 25 <= n <= 45, "%d frames in 3 s of a clock's tenths" % n
inp("stop")
ok("a clock's tenths: %d frames in 3 s; stopped: %d in 5 s" % (n, rest("the clock stopped")))
# 5. Input at once
kid = subprocess.run(["pgrep", "-P", pid], capture_output=True, text=True).stdout.split()
win = kid and subprocess.run(["xdotool", "search", "--pid", kid[0]],
    capture_output=True, text=True).stdout.split()
assert win, "no window for the client"
IDLE = r"idle frames: frame (\d+) after (\d+) ms still: input, its event \(SDL (\d+)\) (\d+) ms before"
for k in range(2):
    m = len(log())
    cmd("wait_log_absent 3000 nothing at all")
    time.sleep(1)
    for w in win:
        subprocess.run(["xdotool", "windowsize", w, "1000", "720" if k == 0 else "700"], check=True)
    r = until(lambda: re.search(IDLE, log()[m:]), "a frame for the window's event", 5)
    assert int(r.group(4)) <= 20, r.group(0)
    until(lambda: "not seen in 3000 ms" in log()[m:], "the wait", 5)
ok("input while still: \"%s\"" % r.group(0))
# 6. A door's swing
rest("before the door")
m = len(log())
inp("door")
until(lambda: "entity 6's client part: swung to -90" in log()[m:], "the door open")
ok("a door opened: swung, then %d frames in 5 s" % rest("the door open"))
# 7. A part that answers nothing: as Kit API 1's first
def param_again(*a):
    step("kit editor: edit mode on", 'event kit_edit {"op": "mode", "on": true}')
    param(*a)
    step("kit editor: edit mode off", 'event kit_edit {"op": "mode", "on": false}')
def put_again(client):
    step("kit editor: edit mode on", 'event kit_edit {"op": "mode", "on": true}')
    put("tiles", client)
    step("kit editor: edit mode off", 'event kit_edit {"op": "mode", "on": false}')
put_again(tiles.replace("return REST", "return"))
time.sleep(1)
n = frames(3000)
assert n >= 45, "%d frames in 3 s with a part answering nothing" % n
put_again(tiles.replace("REST", "false"))
ok("a part answering nothing: %d frames in 3 s; false again: %d in 5 s" % (n, rest("false again")))
# 8. The editor; the pause menu
step("kit editor: edit mode on", 'event kit_edit {"op": "mode", "on": true}')
# (the types' costs come to a builder every few seconds of a running round:
# a frame and its 0.3 s of settling)
n = rest("the editor", 30, 40)
shot("editor.png")
ok("the editor at rest: %d frames in 5 s" % n)
step("kit editor: edit mode off", 'event kit_edit {"op": "mode", "on": false}')
cmd("frames 5", "keypress Escape")
time.sleep(1)
ok("the pause menu: %d frames in 5 s" % rest("the pause menu"))
shot("menu.png")
cmd("frames 5", "keypress Escape")
# 9. A body
m = len(log())
param_again(3, "body", True)
until(lambda: "kit: a frame each turn" in log()[m:], "each frame with a body")
time.sleep(1)
n = frames(3000)
assert n >= 45, "%d frames in 3 s with a body" % n
param_again(3, "max_fps", 15)
time.sleep(1)
k = frames(3000)
assert 30 <= k <= 55, "%d frames in 3 s at max_fps 15" % k
param_again(3, "max_fps", 0)
# (its steps' answers bring no frames where it stands: the editor, Ended)
step("kit editor: edit mode on", 'event kit_edit {"op": "mode", "on": true}')
e = rest("the editor with a body", 30, 40)
cmd('event kit_edit {"op": "stop"}', "sync 5000")
step("kit editor: edit mode off", 'event kit_edit {"op": "mode", "on": false}')
s = rest("Ended with a body")
ok("a body standing in the editor: %d frames in 5 s; while Ended: %d" % (e, s))
cmd('event kit_edit {"op": "play"}', "sync 5000")
m = len(log())
param_again(3, "body", False)
until(lambda: "kit: a frame only when something changes" in log()[m:], "still without a body")
ok("a body: %d frames in 3 s, at kit/controls' max_fps 15 %d; without: %d in 5 s" %
    (n, k, rest("no body")))
for f in (CL, GL):
    bad = re.findall(r".*(?:Runtime error|client part on_|Failed to run function).*", log(f))
    assert not bad, bad[:3]
cmd("quit")
PY
mkfifo "$t/boss.cmd" "$t/pal.cmd"
BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_ADMIN="setting open_registration on" \
	BUILDAT_JOIN_NAME=kitboss timeout 400 bin/buildat -C "$t/client_cache" \
	-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w 1000x700 -l 4 -o sound_mute=1 -c - \
	< "$t/boss.cmd" > "$CL" 2>&1 &
BOSS=$!
CHECK_PIDS+=($BOSS)
exec 3> "$t/boss.cmd"
# (it starts as the steps open its fifo)
BUILDAT_JOIN_NAME=kitpal timeout 300 bin/buildat -C "$t/client_cache2" \
	-D "$t/cu2" -s 127.0.0.1:$SERVER_PORT -w 1000x700 -l 3 -o sound_mute=1 -c - \
	< "$t/pal.cmd" > "$t/pal.log" 2>&1 &
CHECK_PIDS+=($!)
python3 -I "$t/p.py" "$t" "$CL" "$SL" "$t/pal.log" $BOSS 3>&3 ||
	fail "the steps ($CL, $SL)"
exec 3>&-
wait $BOSS 2>/dev/null
echo "PASS: Kit's frames: a few in 5 s at rest (in play without a body, the editor, the pause menu), each change drawn (a part's tween, another player's, a clock's tenths, a door), input at once, every frame for an old part and a body"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/*.png"; fi
# vim: set noet ts=4 sw=4:
