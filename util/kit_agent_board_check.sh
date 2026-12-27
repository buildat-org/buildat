#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~2 min, more with a cold module cache (2026-12-27)
# covers: builtin/chat/chat.cpp builtin/kit/kit_agents_view.h builtin/kit/kit_agents.cpp builtin/kit/module_agents.h builtin/kit/client_lua/module.lua builtin/kit/client_lua/controls.lua builtin/kit/types/table.lua builtin/kit/client_lua/music.lua
# An agent at a board game, alone: one Workbench server, kitboss's builder
# token (made on a headless weston's Xwayland of the check's own; then gone),
# the server's camera playing.
#   1. [KIT_FIRST_PICTURE] A board (local/fitboard) laid out by the
#      screen's shape, looked at 4 times a second, a red square in each
#      corner, framed by a kit/controls straight above it with no margin:
#      play_input's first picture after each change of the screen's size,
#      and get_view's, has the four squares in its corners and the board to
#      its edges, with frame_time 0 and 1, the box measured from the drawing
#      and set by the part (e:frame_box; what it draws reaches past it);
#      the part put again in play has its box again, another type's part on
#      the entity put again leaves it.
#   2. [KIT_AGENT_SECOND_PLAYER] A game for two (local/duel on a kit/table,
#      a turn each): with one body start is refused; play_join with body: 2,
#      its own by and name; the two move in turn (a tap on the board, the
#      part's on_click and kit.report; play_input's try_input with body,
#      try_input with body), a move out of turn does not count and what its
#      part predicted for it (e:predict) is not on the other body's screen, a
#      call without body is body 1's; each one's screen: its own per_player
#      count and whether it is its turn (the board's colour), in the first
#      picture after the change; body 2 to another scene while body 1 plays:
#      body 1 leaves, the camera goes to body 2; then both there; play_leave
#      of one, of all; walking, the other body keeps its place.
#   3. [KIT_AGENT_DRAWN] play_input's drawn: a part whose on_update answers
#      nothing draws each frame, by its entity, of eleven such the first 7
#      and the others; the duel's board at rest none; a state changed, some,
#      by change; a picture's by picture; its client not answering, none,
#      the run's own refusal told.
#      [KIT_MUSIC_HOLD] no song: its load holds no frames; one played later
#      in the still game starts.
#   4. [KIT_AGENT_CHAT] play_input's chat: each body's line in the server's
#      chat under its name, one rate for both; too long and empty refused;
#      kitboss, not in, among the chat's people to kitpal, who reports them;
#      kitboss muted, then below who may talk (the server again): refused.
#   Pictures: $t/fit_*.png, $t/duel_*.png, $t/people.png, kept with KEEP_TMP=1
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
	BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 BUILDAT_JOIN_ADMIN="setting open_registration on" \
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
# (a builder by the privilege too: section 4 takes the admin's level away)
printf '%s\n' 'event kit_edit {"op": "builder", "name": "kitboss", "on": true}' \
	'sync 5000' 'frames 3' quit >&3
exec 3>&-
wait $CLIENT 2>/dev/null
echo "ok: kitboss's builder token, kitboss gone"

cat > "$t/mcp.py" <<'PY'
import base64, io, json, os, re, signal, sys, threading, time, urllib.request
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
def cmdline(pid):
    try:
        return open("/proc/%s/cmdline" % pid, "rb").read().split(b"\0")
    except OSError:
        return [b""]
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
def drawn(steps, **a):
    """What a play_input's steps drew: {step: its row}"""
    text = call("play_input", dict(a, steps=steps))[0]
    r = json.loads(text.split(": ", 1)[1].split("\n")[0])
    print("   drawn:", json.dumps(r.get("drawn")))
    return {d["step"]: d for d in r["drawn"]}
rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
    "clientInfo": {"name": "kit_agent_board_check", "version": "1"}})

# 1. The first picture's fit
FIT = {"name": "fitboard", "source": '''return {
	version = 1,
	params = {own = {type = "bool", default = false}},
	client_params = {"own"},
}
''', "client": '''local magic = require("buildat/extension/urho3d")
local kit = require("buildat/module/kit")
return {
	on_add = function(e)
		e.t, e.ratio = 1, nil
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
		local b = e.own and 1.5 or 1 -- (its own box: less than the drawing)
		s[1] = {pts = {{-x * b, -z * b}, {x * b, -z * b}, {x * b, z * b}, {-x * b, z * b}},
			color = "#0000ff"}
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
'''}
call("put_type", FIT)
PLAIN = {"name": "plain", "source": "return {version = 1, component = true}",
    "client": "return {on_add = function(e) e:log('plain') end}"}
call("put_type", PLAIN)
call("stop")
ctl = placed({"type": "kit/controls", "pos": [0, 40, 0], "params": {"camera": "top_down",
    "angle": 90, "frame_margin": 0, "frame_hud": False, "body": False}})
board = placed({"type": "local/fitboard", "pos": [0, 40, 0]})
call("add_component", {"id": board, "type": "local/plain"})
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
for t in (PLAIN, FIT):
    call("put_type", dict(t, client=t["client"] + "-- again\n"))
    im = call("play_input", {"steps": [{"wait": 0.5}, {"picture": True, "width": 640,
        "height": 360}]})[1][0]
    assert fitted(im, "again_" + t["name"]), "%s put again: the box gone" % t["name"]
# [KIT_AGENT_DRAWN] a part whose on_update answers nothing: every frame its
d = drawn([{"wait": 0.5}, {"wait": 1}])[1]
assert d["frames"] >= 10 and d["by"].get("entity %d" % board, 0) >= 10, d
# (ten more: the first 7 and the others)
call("put_type", {"name": "tick", "source": "return {version = 1}",
    "client": "return {on_update = function(e) end}"})
call("batch", {"ops": [{"tool": "place", "args": {"type": "local/tick",
    "pos": [2 * i, 40, 20]}} for i in range(10)]})
d = drawn([{"wait": 0.5}, {"wait": 1}])[1]
assert len(d["by"]) == 8 and d["by"]["others"] >= 10, d
call("undo")
print("ok: the first picture after each new screen size fitted to it, frame_time 0 and 1, "
    "the box drawn and the part's own; its box kept as parts are put again")
# 2. Two bodies at a kit/table
call("play_leave")
call("stop")
call("put_type", {"name": "duel", "source": '''return {
	version = 1,
	component = true,
	inputs = {move = "none", go = "none", turn = "string"},
	state = {
		moves = {default = {}, per_player = true},
		now = {default = ""},
	},
	on_report = function(c, by, v)
		c:send(c.id, "move", nil, by)
	end,
	on_input = function(c, input, value, by)
		if input == "go" then
			return c:teleport({0.5, 1, 0.5}, {scene = "Other"})
		elseif input == "turn" then
			c.state.now = value
		elseif input == "move" then
			if c.state.now ~= by then
				return c:log("out of turn " .. by)
			end
			local m = c.state.moves
			m[by] = (m[by] or 0) + 1
			c.state.moves = m
			c:log("moved " .. by)
			c:send(c.id, "done", nil, by)
		end
	end,
}
''', "client": '''local kit = require("buildat/module/kit")
local function draw(e)
	local mine = e.state.turn == "player:" .. e.you
	local s = {{pts = {{-4, -4}, {4, -4}, {4, 4}, {-4, 4}},
		color = mine and "#00ff00" or "#ff0000"}}
	for i = 1, tonumber(e:shown("moves")) or 0 do
		local x = -5 + 2 * i
		s[#s + 1] = {pts = {{x - 0.6, -1}, {x + 0.6, -1}, {x + 0.6, 1}, {x - 0.6, 1}},
			y = 0.01, color = "#0000ff"}
	end
	e.n = e.n or e.node:CreateChild("board")
	kit.shapes(e.n, s)
end
return {on_add = draw, on_state = draw,
	-- (a move shown at once, taken or not)
	on_click = function(e)
		e:predict("moves", (tonumber(e:shown("moves")) or 0) + 1, 20)
		draw(e)
		kit.report("move")
		return true
	end}
'''})
table = placed({"type": "kit/table", "pos": [0, 40, 0], "params": {"mode": "order",
    "min_seats": 2, "follow": "none", "settle": 0}})
call("add_component", {"id": table, "type": "local/duel"})
call("delete", {"id": board})
set_p(ctl, "frame", table)
set_p(ctl, "frame_time", 1)
call("start")
one = join()
assert "body" not in one, one
def comp(kind):
    return [c for c in entity(table)["components"] if c["type"] == kind][0]["state"]
def move(body, by, tap=False):
    """A move of body's by play_input, a tap on the board or its input:
    counted for its by alone"""
    a = {"steps": [{"tap": [200, 60], "width": 400, "height": 400} if tap else
        {"try_input": {"id": table, "input": "move"}}, {"wait": 0.2}]}
    if body:
        a["body"] = body
    text = call("play_input", a)[0]
    assert not tap or '"on_click"' in text, text
    r = json.loads(text.split(": ", 1)[1].split("\n")[0])
    assert r["by"] == by, r
    return r
def screen(body, what, moves, mine):
    """body's own screen: the board's colour (its turn or not), its moves"""
    a = {"steps": [{"picture": True, "width": 400, "height": 400}]}
    if body:
        a["body"] = body
    im = call("play_input", a)[1][0]
    im.save("%s/duel_%s.png" % (out, what))
    p = im.getpixel((200, 60))
    px = [im.getpixel((int(200 + (-5 + 2 * i) * 50), 200)) for i in (1, 2, 3, 4)]
    n = sum(1 for q in px if q[2] > 120 and q[0] < 100 and q[1] < 100)
    ok = n == moves and (p[1] > 120 > p[0] if mine else p[0] > 120 > p[1])
    print("   duel_%s: board %s, moves %d (%d, %s)" % (what, p, n, moves,
        "its turn" if mine else "not its turn"))
    assert ok, (what, p, px)
call("try_input", {"id": table, "input": "start"})
assert comp("kit/table")["phase"] == "idle"
assert "no body 2" in refused("play_input", {"body": 2, "keys": []})
assert "1 to 4" in refused("play_input", {"body": 5, "keys": []})
two = join({"body": 2})
by1, by2 = one["by"], two["by"]
print("   bodies:", by1, by2, two["name"], two["bodies"])
assert by1 != by2 and two["name"] == one["name"] + " 2"
assert two["body"] == 2 and two["bodies"] == {"1": by1, "2": by2}, two
call("try_input", {"id": table, "input": "start"})
until(lambda: comp("kit/table").get("turn") == by1, "body 1's turn")
assert [s["by"] for s in comp("kit/table")["seats"] if s["seat"] > 0] == [by1, by2]
assert "You play body 1 now" in call("play_join")[0]
assert "already" in refused("play_join")
screen(1, "1_start", 0, True)
screen(2, "2_start", 0, False)
move(2, by2, tap=True) # (out of turn)
assert not comp("local/duel")["moves"], comp("local/duel")
screen(1, "1_predicted", 0, True) # (body 2's prediction not body 1's)
move(None, by1)
until(lambda: comp("kit/table")["turn"] == by2, "body 2's turn")
assert comp("local/duel")["moves"] == {by1: 1}
screen(2, "2_turn", 0, True)
screen(None, "1_after", 1, False)
# (the parked one's move: no body changes place for it)
call("try_input", {"id": table, "input": "move", "body": 2})
until(lambda: comp("kit/table")["turn"] == by1, "round 2")
move(1, by1, tap=True)
until(lambda: comp("local/duel")["moves"] == {by1: 2, by2: 1}, "three moves")
screen(1, "1_round2", 2, False)
screen(2, "2_round2", 1, True)
assert comp("kit/table")["round"] == 2
# [KIT_AGENT_DRAWN] the board at rest; a move, then rest
# (a body's swap: a few frames; without a song none held for the load)
song = placed({"type": "kit/music", "pos": [0, 1, 0], "params": {"autoplay": False,
    "song": "title Probe\ntempo 120\ninst b osc wave=saw\ntrack t inst=b\npattern p\n"
        "t: C3 . E3 . G3 . C4 .\nsection s: p\nplay s\nloop s\n"}})
cam = out + "/user/camera/workbench/client.log"
m = len(open(cam, errors="replace").read())
d = drawn([{"wait": 2.5}, {"wait": 1.5}, {"try_input": {"id": song, "input": "play"}},
    {"wait": 1}, {"try_input": {"id": table, "input": "move"}},
    {"wait": 0.8}, {"picture": True, "width": 400, "height": 400}], body=2)
assert sorted(d) == [0, 1, 3, 5, 6], d
assert "loading" not in d[0]["by"] and d[0]["frames"] <= 20, d[0]
assert d[1]["frames"] <= 2, "a board at rest drew: %s" % d[1]
assert 1 <= d[5]["frames"] <= 12 and "change" in d[5]["by"], d[5]
assert "picture" in d[6]["by"], d[6]
# [KIT_MUSIC_HOLD] the song into the still game: on, its load's hold over
said = re.findall(r"kit: (music.*)", open(cam, errors="replace").read()[m:])
print("   " + "; ".join(said))
# (or a frame just before it let the hold go: then it starts at once)
assert re.match(r"music %d on at" % song if any("held: the scene loading" in l for l in said)
    else r'music %d "Probe" from' % song, said[-1]), said
call("delete", {"id": song})
print("ok: a song into a still game held since its load: starts")
# (its client stopped as the steps end, no answer of what it drew: the run's
# own answer, its later step's reason in it)
cam = [int(p) for p in os.listdir("/proc") if p.isdigit() and
    cmdline(p)[0].endswith(b"/buildat") and
    any((out + "/user/camera/").encode() in a for a in cmdline(p))]
assert cam, "no camera client's process"
stop = threading.Timer(0.3, lambda: [os.kill(p, signal.SIGSTOP) for p in cam])
stop.start()
try:
    r = refused("play_input", {"steps": [{"wait": 0.8}, {"chat": "x" * 401}]})
finally:
    stop.join()
    for p in cam:
        os.kill(p, signal.SIGCONT)
assert "steps[1] did not run: chat: a line of 401 bytes: 400 at most" in r, r
assert '"drawn"' not in r, r
print("ok: play_input's drawn: nothing by a board at rest, a change's frames, a part's own, "
    "8 of many; left out where its client does not answer")
print("ok: two bodies at a kit/table, each its turn, its count and its own screen")
# 4. Lines in the server's chat; one rate for both bodies
assert "400 at most" in refused("play_input", {"steps": [{"chat": "x" * 401}]})
assert "an empty line" in refused("play_input", {"steps": [{"chat": ""}]})
assert "a line of text" in refused("play_input", {"steps": [{"chat": 5}]})
assert "chat a step" in refused("play_input", {"steps": [{"chat": "a", "wait": 1}]})
call("play_input", {"steps": [{"chat": "hello\nfrom %d" % i} for i in range(4)]})
r = refused("play_input", {"body": 2, "steps": [{"chat": "and from %d" % i} for i in range(4)]})
assert re.search(r"steps\[[12]\] did not run: chat: too many lines", r), r
print("ok: lines in the chat, each body's under its name, one rate for both; too long, empty refused")
# Body 2 to another scene as body 1 plays, then body 1 too
call("new_scene", {"name": "Other"})
call("switch_scene", {"name": one["scene"]})
move(1, by1)
call("try_input", {"id": table, "input": "go", "body": 2})
time.sleep(0.5)
assert "another scene" in refused("play_input", {"body": 2, "seconds": 0.1})
def where(body):
    r = rpc("tools/call", {"name": "play_input", "arguments": {"body": body, "seconds": 0.1}})
    text = r["content"][0]["text"]
    print("  play_input", body, "->", text[:300])
    return not r["isError"] and json.loads(text.split(": ", 1)[1].split("\n")[0])["scene"]
assert '"1"' not in call("play_leave", {"body": 1})[0]
until(lambda: where(2) == "Other", "body 2 in Other, body 1 gone")
assert "no body 1" in refused("play_input", {"seconds": 0.1})
print("ok: body 1 leaves, the camera goes to body 2's scene")
join()
join({"body": 2})
for b in (2, 1):
    call("try_input", {"id": table, "input": "go", "body": b})
until(lambda: where(2) == "Other", "body 2 in Other")
until(lambda: where(1) == "Other", "body 1 in Other")
assert '"2"' not in call("play_leave", {"body": 2})[0]
assert "no body 2" in refused("play_leave", {"body": 2})
assert where(1) == "Other"
call("play_leave")
assert "no body" in refused("play_leave")
print("ok: both to another scene; one body gone, then all")
# The players' own walker: body 2 walks, body 1 stands where it was
call("delete", {"id": ctl})
join()
join({"body": 2})
def play(a):
    return json.loads(call("play_input", a)[0].split(": ", 1)[1].split("\n")[0])
def off(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b)) ** 0.5
at1 = play({"seconds": 0.5})["pos"]
play({"body": 2, "seconds": 0.5})
at2 = play({"body": 2, "keys": ["W"], "seconds": 1})
assert at2["moved"] > 1.5, at2["moved"]
r1, r2 = play({"seconds": 0.2}), play({"body": 2, "seconds": 0.2})
print("   body 1 at %s, then %s; body 2 at %s, then %s" % (at1, r1["pos"], at2["pos"], r2["pos"]))
assert off(at1, r1["pos"]) < 0.3 and off(at2["pos"], r2["pos"]) < 0.5
print("ok: a body walks, the other keeps its place")
print("(%d calls)" % n)
PY
# (section 4's, on the servers after: the helpers and its own)
sed '/^# 1. The first picture/,$d' "$t/mcp.py" > "$t/silent.py"
cat >> "$t/silent.py" <<'PY'
join()
r = refused("play_input", {"steps": [{"chat": "silent?"}]})
assert "chat: " + sys.argv[4] in r, r
r = refused("play_input", {"steps": [{"wait": 0.1}, {"chat": "silent?"}]})
assert "steps[1] did not run: chat: " + sys.argv[4] in r, r
PY
python3 -I "$t/mcp.py" "$url" "$tok" "$t" > "$t/mcp.log" 2>&1 ||
	{ grep -a "^   \|^ok" "$t/mcp.log"; fail "the agent's part: $(tail -5 "$t/mcp.log") ($t/mcp.log, $SL)"; }
grep -a "^   \|^ok" "$t/mcp.log"
for l in "<kitboss's agent> hello from 3" "<kitboss's agent 2> and from 0"; do
	grep -aqF "$l" "$SL" || fail "not said: $l ($SL)"
done
grep -aqF "<kitboss's agent 2> and from 3" "$SL" && fail "lines past the rate ($SL)"
grep -aqF "did not say what it drew" "$SL" || fail "no word of the answer not come ($SL)"
# kitboss, not in the chat, is among its people to a player who comes
cat > "$t/pal.cmds" <<C
wait_log_any 120000 Joined as kitpal
wait_log 30000 chat: <kitboss's agent 2> and from 0
wait_log_any 60000 player physics enabled
frames 3
keypress Escape
wait_log 10000 pause: the menu shown
frames 3
click Button "Chat..."
frames 5
click Button "People..."
wait_log 10000 chat: the people shown
frames 5
screenshot $t/people.png
click Button "Report kitboss"
wait_log 10000 kitboss is reported to the moderators
quit
C
DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_JOIN_NAME=kitpal \
	BUILDAT_JOIN_CREATE=1 timeout 200 bin/buildat -C "$t/client_cache" -D "$t/cu2" \
	-s localhost:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c @"$t/pal.cmds" \
	> "$t/pal.log" 2>&1 || fail "kitpal's report of kitboss ($t/pal.log, $SL)"
echo "ok: the agent's owner, not in the chat, among its people and reported"
# The agent's owner muted, then below who may talk (in the saves: the admin is
# above every moderator), the server again for each
silent(){ # <log> <the refusal> <the saves' changes, chat and auth their files>
	kill $SERVER_PID
	wait $SERVER_PID 2>/dev/null
	python3 -I -c '
import sqlite3, sys
chat, auth = (sqlite3.connect("%s/%s/save.sqlite" % (sys.argv[1], s)) for s in ("_chat", "_server"))
exec(sys.argv[2])
chat.commit(), auth.commit()' "$t/user/apps/workbench/saves" "$3" || fail "the saves"
	SL=$t/$1.log
	start_server "$SL" "Listening at" 300 auto \
		bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
		--sim-rate "$CHECK_RATE" || fail "the server did not come up again ($SL)"
	CHECK_PIDS+=($SERVER_PID)
	python3 -I "$t/silent.py" "http://localhost:$SERVER_PORT/api/v1/mcp" "$tok" "$t" \
		"$2" > "$t/silent.log" 2>&1 ||
		fail "an agent not refused: $(tail -5 "$t/silent.log") ($t/silent.log, $SL)"
	grep -aqF "> silent?" "$SL" && fail "the line was said ($SL)"
	echo "ok: refused: $2"
}
silent srv2 "a moderator has muted kitboss" '
chat.execute("insert into store values (?, ?, ?)", ("chat", "mute/kitboss", b"1"))'
silent srv3 "The chat is for Keepers and up now." '
chat.execute("delete from store where key = ?", ("mute/kitboss",))
chat.execute("insert or replace into store values (?, ?, ?)", ("chat", "min", b"helper"))
(v,), = auth.execute("select value from store where key = ?", ("auth/kitboss",))
assert v.count(b"admin") == 1
auth.execute("update store set value = ? where key = ?", (v.replace(b"admin", b"plain"), "auth/kitboss"))'
echo "PASS: an agent at a board game: the first picture of a new size fitted, two bodies of its own at a kit/table, what its screen drew, its lines in the chat"
# vim: set noet ts=4 sw=4:
