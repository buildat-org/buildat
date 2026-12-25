#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1 min, more with a cold module cache (2026-12-25)
# covers: builtin/kit/kit_agents_view.h builtin/kit/kit_agents.cpp builtin/kit/module_agents.h builtin/kit/client_lua/module.lua builtin/kit/client_lua/controls.lua builtin/kit/types/table.lua
# An agent at a board game, alone: one Workbench server, kitboss's builder
# token (made on a headless weston's Xwayland of the check's own; then gone),
# the server's camera playing.
#   1. [KIT_FIRST_PICTURE] A board (local/fitboard) laid out by the
#      screen's shape, looked at 4 times a second, a red square in each
#      corner, framed by a kit/controls straight above it with no margin:
#      play_input's first picture after each change of the screen's size,
#      and get_view's, has the four squares in its corners and the board to
#      its edges, with frame_time 0 and 1, the box measured from the drawing
#      and set by the part (e:frame_box).
#   Pictures: $t/fit_*.png, kept with KEEP_TMP=1
#   util/kit_agent_board_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xclip; do
	command -v $c > /dev/null || skip "no $c"
done
python3 -I -c "import PIL" 2>/dev/null || skip "no python3 PIL"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_agent_board; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_JOIN_PASSWORD=checkpass12
export BUILDAT_STARPORT_DEFAULT=https://127.0.0.1:9 BUILDAT_AITTA_DEFAULT=https://127.0.0.1:9 \
	BUILDAT_HEARTH_DEFAULT=https://127.0.0.1:9 SDL_VIDEO_X11_XRANDR=0
check_build
sock=buildat-board-$$
weston --backend=headless --xwayland --socket=$sock --width=1100 \
	--height=800 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
cam_egl=$(ls /usr/share/glvnd/egl_vendor.d/*_mesa.json 2>/dev/null | head -1)
[ -n "$cam_egl" ] && export __EGL_VENDOR_LIBRARY_FILENAMES=$cam_egl
SL=$t/srv.log CL=$t/boss.log
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
	--sim-rate "$CHECK_RATE" || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
url=http://localhost:$SERVER_PORT/api/v1/mcp
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
# kitboss: a builder token copied, then gone
cat > "$t/boss.cmds" <<'EOF'
wait_log_any 120000 Joined as kitboss
wait_log_any 30000 server window: the page ntfy
frames 3
click Button "Don't add"
wait_log_any 60000 player physics enabled
frames 3
keypress Escape
wait_log 10000 pause: the menu shown
frames 3
click Button "My account*"
frames 5
click Button "Connect an agent..."
wait_log 10000 accounts: agents: 0 tokens, on
frames 3
click Button "Make a token..."
frames 3
click Button "Make a token"
wait_log 10000 accounts: agents: a token made, builder
frames 3
click Button "copy token"
wait_log 10000 accounts: agents: the token copied
EOF
mkfifo "$t/boss.cmd"
sleep 900 > "$t/boss.cmd" &
CHECK_PIDS+=($!)
DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_JOIN_NAME=kitboss \
	BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 \
	timeout 300 bin/buildat -C "$t/client_cache" -D "$t/cu" \
	-s localhost:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c - \
	< "$t/boss.cmd" > "$CL" 2>&1 &
CLIENT=$!
CHECK_PIDS+=($CLIENT)
exec 3> "$t/boss.cmd"
cat "$t/boss.cmds" >&3
wait_for_log "$CL" "accounts: agents: the token copied" 120
tok=
for i in $(seq 25); do
	tok=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
	[ -n "$tok" ] && break
	sleep 0.2
done
[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] || fail "kitboss's builder token: $tok"
printf 'frames 3\nquit\n' >&3
exec 3>&-
wait $CLIENT 2>/dev/null
echo "ok: kitboss's builder token, kitboss gone"

cat > "$t/mcp.py" <<'PY'
import base64, io, json, re, sys, time, urllib.request
from PIL import Image
url, tok, out = sys.argv[1:4]
n = 0
def rpc(method, params=None):
    global n
    n += 1
    m = {"jsonrpc": "2.0", "id": n, "method": method, "params": params or {}}
    req = urllib.request.Request(url, data=json.dumps(m).encode(), headers={
        "Content-Type": "application/json", "Accept":
        "application/json, text/event-stream", "Authorization": "Bearer " + tok},
        method="POST")
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode())["result"]
def call(name, args={}, error=False):
    """A tool's text and its pictures"""
    t0 = time.time()
    r = rpc("tools/call", {"name": name, "arguments": args})
    c = r["content"]
    assert r["isError"] == error, (name, args, c[0]["text"][:800])
    print(" ", name, json.dumps(args)[:200], "->", c[0]["text"][:400],
        "(%.1f s)" % (time.time() - t0))
    return c[0]["text"], [Image.open(io.BytesIO(base64.b64decode(
        x["data"]))).convert("RGB") for x in c[1:]]
def refused(name, args={}):
    return call(name, args, True)[0]
def placed(args):
    return int(re.search(r"placed \S+ (\d+)", call("place", args)[0]).group(1))
def set_p(i, k, v):
    call("set_param", {"id": i, "param": k, "value": v})
def entity(i):
    return json.loads(call("get_state", {"ids": [i]})[0])["entities"][0]
def until(f, what, secs=10):
    for i in range(secs * 5):
        v = f()
        if v:
            return v
        time.sleep(0.2)
    raise AssertionError("not in %d s: %s" % (secs, what))
def join(args={}):
    """play_join until in: its body"""
    t0 = time.time()
    while True:
        r = rpc("tools/call", {"name": "play_join", "arguments": args})
        text = r["content"][0]["text"]
        print("  play_join", json.dumps(args), "->", text[:500])
        if not r["isError"]:
            return json.loads(re.search(r"\): (\{.*\})\. play_input", text).group(1))
        assert "Still starting" in text, text
        assert time.time() - t0 < 150, "the camera not in in 150 s"
rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
    "clientInfo": {"name": "kit_agent_board_check", "version": "1"}})

# 1. The first picture's fit
call("put_type", {"name": "fitboard", "source": '''return {
	version = 1,
	params = {own = {type = "bool", default = false}},
	client_params = {"own"},
}
''', "client": '''local magic = require("buildat/extension/urho3d")
local kit = require("buildat/module/kit")
return {
	on_add = function(e)
		e.t = 1
	end,
	on_update = function(e, dt)
		e.t = e.t + dt
		if e.t < 0.25 then return end
		e.t = 0
		local ratio = magic.ui.root.width / magic.ui.root.height
		if ratio == e.ratio and e.own == e.params.own then return end
		e.ratio, e.own = ratio, e.params.own
		local z = math.max(4, 4 / ratio)
		local x, s = z * ratio, {}
		s[1] = {pts = {{-x, -z}, {x, -z}, {x, z}, {-x, z}}, color = "#0000ff"}
		for _, c in ipairs({{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) do
			local a, b = c[1] * x, c[2] * z
			local d, f = a - c[1], b - c[2]
			s[#s + 1] = {pts = {{a, b}, {d, b}, {d, f}, {a, f}}, y = 0.01, color = "#ff0000"}
		end
		e.n = e.n or e.node:CreateChild("board")
		kit.shapes(e.n, s)
		e:frame_box(e.own and {-x, 0, -z, x, 0, z} or nil)
	end,
}
'''})
call("stop")
ctl = placed({"type": "kit/controls", "pos": [0, 40, 0], "params": {"camera": "top_down",
    "angle": 90, "frame_margin": 0, "frame_hud": False, "body": False}})
board = placed({"type": "local/fitboard", "pos": [0, 40, 0]})
set_p(ctl, "frame", board)
call("start")
join()
def fitted(im, what):
    """The red squares in the corners, the blue board to the edges"""
    im.save("%s/fit_%s.png" % (out, what))
    w, h = im.size
    def is_(c, x, y):
        p = im.getpixel((min(w - 1, max(0, x)), min(h - 1, max(0, y))))
        return p[c] > 150 and p[2 - c] < 90 and p[1] < 90
    m = 4 # px in from the edge
    r = [is_(0, x, y) for x in (m, w - 1 - m) for y in (m, h - 1 - m)]
    b = [is_(2, w // 2, m), is_(2, w // 2, h - 1 - m), is_(2, m, h // 2), is_(2, w - 1 - m, h // 2)]
    ok = all(r) and all(b)
    print("   %s: %dx%d: corners %s, edges %s" % (what, w, h, r, b))
    return ok
bad = []
for own in (False, True):
    set_p(board, "own", own)
    for ft in (0, 1):
        set_p(ctl, "frame_time", ft)
        k = "%s_%d" % ("own" if own else "drawn", ft)
        for j, (w, h) in enumerate([(300, 600), (640, 360)]):
            ims = call("play_input", {"steps": [{"picture": True, "width": w, "height": h}]})[1]
            if not fitted(ims[0], "%s_play_%d" % (k, j)):
                bad.append("%s_play_%d" % (k, j))
        for j, (w, h) in enumerate([(360, 640), (640, 480)]):
            ims = call("get_view", {"width": w, "height": h})[1]
            if not fitted(ims[0], "%s_view_%d" % (k, j)):
                bad.append("%s_view_%d" % (k, j))
assert not bad, "the first picture of a new size not fitted: %s" % bad
print("ok: the first picture after each new screen size fitted to it, frame_time 0 and 1, "
    "the box drawn and the part's own")
print("(%d calls)" % n)
PY
python3 -I "$t/mcp.py" "$url" "$tok" "$t" > "$t/mcp.log" 2>&1 ||
	{ grep -a "^   \|^ok" "$t/mcp.log"; fail "the agent's part: $(tail -5 "$t/mcp.log") ($t/mcp.log, $SL)"; }
grep -a "^   \|^ok" "$t/mcp.log"
echo "PASS: an agent at a board game: the first picture of a new size fitted"
# vim: set noet ts=4 sw=4:
