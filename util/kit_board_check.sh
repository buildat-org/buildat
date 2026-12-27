#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~4 min (2026-12-27)
# covers: builtin/kit/types/board.lua builtin/kit/types/board.client.lua builtin/kit/types/piece.lua builtin/kit/types/spot.lua builtin/kit/types/table.lua builtin/kit/client_lua/board.lua builtin/kit/client_lua/module.lua builtin/kit/client_lua/effects.lua builtin/kit/box/box.c builtin/kit/kit_play.cpp builtin/kit/kit_packages.h builtin/kit/kit_agents.cpp
# [KIT_PIECES] [KIT_PIECE_RULES] kit/board, kit/piece, kit/spot. A fresh
# Workbench project built by kitboss's agent over MCP, clients on a headless
# weston's Xwayland; checkers on an 8 x 8 board, a tray for the taken ones:
#   1. no Lua: a drag, two taps, a piece on another refused, one taken, one
#      flipped; no frames after;
#   2. rules (local/checkers: spots_for and what a jump takes): the spots lit,
#      moves against them and out of turn refused and the piece back, jumps;
#      kitboss with a mouse at 1280x800, kitbob by touch at 412x915; one
#      refused is not dragged on, a refusal in a drag leaves no ghost;
#   3. an agent watching: its move refused;
#   4. the server started again in mid-game: the pieces, the turn as they were;
#      a piece laid under 0.8.48 (its state `laid` alone) confirmed;
#   5. a bot against the random moves of kitboss's timeouts, to the end;
#   6. a pile of faces nobody sees: in no client's bytes and no agent's answer
#      until one is drawn face up;
#   7. a board for each of three seats, each client's own layout, supplies;
#      the third an agent playing by its picture: a drag, two taps;
#   7b. all at once by one tap each, with a bot of no look: hidden from the
#      others till all are done, then marks, labels and names by the boards;
#   7c. [KIT_TABLE_UNDONE] a move taken back by a tap while another is not done,
#      with confirm too; refused once all are, or for a face drawn;
#   8. in a room: two play from their chairs; each_seat's boards at their
#      chairs, by clicks where in the world their cells are to be (on a phone
#      their own alone);
#   9. a hostile client's part, what it reports two at a time: nothing done
#      that the board's own part could not have asked for; a player's own clock
#      (confirm_after) and the turn's limit up in one tick: one move;
#  10. rules that fail, are off or have may_move alone; a setup's faults said.
#  11. cards: dealt, a hand told to its player alone, by a tap each on a phone,
#      13 of them, played by two quick ones; the rules of eights to the end
#      with a bot; dice rolled;
#  12. a game whose turns begin with a roll, two bots to its end; b:near,
#      b:lines and b:world on squares and hexes.
#  13. chess and a hex board: [KIT_TABLE_READY] who is ready, by a button each,
#      Start by the ready alone, the others watch; [KIT_TABLE_START_WHO] start with
#      a list; no dots; a tap beside the board confirms, by mouse and finger, not
#      a drag, one where cells meet or one that lets another go; confirm_after's clock at the tick, still after; the take-back's
#      arrow over a tall piece.
# The server is started again between parts a (1-3), b (4-5), d (9-10), e (11),
# f (13) and c (6-8);
# PARTS=c runs c alone. KEEP_TMP=1 keeps the pictures.
#   util/kit_board_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xclip luajit; do
	command -v $c > /dev/null || skip "no $c"
done
python3 -I -c "import PIL" 2>/dev/null || skip "no python3 PIL"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_board; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_JOIN_PASSWORD=checkpass12
export BUILDAT_JOIN_CREATE=1
check_build
sock=buildat-kboard-$$
weston --backend=headless --xwayland --socket=$sock --width=1400 \
	--height=1000 > "$t/weston.log" 2>&1 &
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
serve() # <port|auto>
{
	start_server "$SL" "Listening at" 300 $1 \
		bin/buildat_server -m ../apps/workbench -D "$t/user" -l 4 ||
		fail "the server did not come up ($SL)"
	CHECK_PIDS+=($SERVER_PID)
}
# What the board's Lua tells of a piece laid (no server): `from` as another player lays
# it, taken while it lies there
luajit - "$here/builtin/kit/client_lua/board.lua" <<'LUA' || fail "client_lua/board.lua's laid and unlaid"
local L, told = dofile(arg[1]), {}
local b = L.open({params = {setup = "3/3/a2", landing = "take"}, seats = {}, state = {},
	kids = {{id = 2, name = "man", pos = {0, 0, 0}, piece = {key = "a"}}}, at = {0, 0, 0}, yaw = 0,
	on_act = function(name, _, v, by) told[#told + 1] = name .. " " .. v.from .. " " .. v.to .. " " .. tostring(by) end})
b:start()
b:lay(1, "2,2", "p")
b:before(b:row(1)) -- (as board.lua's wish asks, then lays)
b:lay(1, "3,3", "q")
b:take(1, "q")
local l = table.concat(told, "; ")
assert(l == "laid 1,1 2,2 p; unlaid 2,2 1,1 p; laid 1,1 3,3 q; unlaid 3,3 1,1 q; taken 3,3 3,3 nil", l)
LUA
echo "ok: a piece laid by another, or taken: unlaid says from where"
serve auto
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
join() # <name> <log> <size> <env>...: a client on weston, its commands by $t/<name>.cmd
{
	local n=$1 l=$2 w=$3
	shift 3
	mkfifo "$t/$n.cmd"
	sleep 900 > "$t/$n.cmd" &
	CHECK_PIDS+=($!)
	( export "$@"; DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 timeout 600 \
		bin/buildat -C "$t/client_cache" -D "$t/cu_$n" -s localhost:$SERVER_PORT \
		-w $w -l 3 -o sound_mute=1 -c - < "$t/$n.cmd" > "$l" 2>&1 ) &
	CHECK_PIDS+=($!)
}
join boss "$CL" 1280x800 BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_CODE=$code \
	BUILDAT_JOIN_ADMIN="setting open_registration on"
exec 3> "$t/boss.cmd"
cat >&3 <<'CMD'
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
CMD
wait_for_log "$CL" "accounts: agents: the token copied" 120
tok=
for i in $(seq 25); do
	tok=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
	[ -n "$tok" ] && break
	sleep 0.2
done
[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] || fail "kitboss's builder token: $tok"
printf 'frames 3\nkeypress Escape\nframes 3\nkeypress Escape\nframes 3\nmax_fps 30\n' >&3
echo "ok: kitboss here, with a builder's token"
cat > "$t/drive.py" <<'PY'
import base64, io, json, math, os, re, subprocess, sys, time, urllib.request
from PIL import Image
url, tok, out = sys.argv[1:4]
TOP = 40.15
n = 0
def rpc(method, params=None):
    global n
    n += 1
    m = {"jsonrpc": "2.0", "id": n, "method": method, "params": params or {}}
    req = urllib.request.Request(url, data=json.dumps(m).encode(), headers={
        "Content-Type": "application/json", "Accept":
        "application/json, text/event-stream", "Authorization": "Bearer " + tok},
        method="POST")
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read().decode())["result"]
def call(name, args={}, error=False):
    r = rpc("tools/call", {"name": name, "arguments": args})
    c = r["content"]
    if "calls a minute: wait" in c[0]["text"]:
        time.sleep(1)
        return call(name, args, error)
    assert r["isError"] == error, (name, args, c[0]["text"][:800])
    print("   ", name, json.dumps(args)[:100], "->", c[0]["text"][:200].replace("\n", " "))
    return c[0]["text"], [Image.open(io.BytesIO(base64.b64decode(
        x["data"]))).convert("RGB") for x in c[1:]]
def batch(ops): # (a token's 120 calls a minute: never met)
    return call("batch", {"ops": [{"tool": t, "args": a} for t, a in ops]})[0]
def placed(type_, params={}, name=None, **a):
    yaw = a.pop("yaw", None)
    a.update(type=type_, params=params)
    ops = [("place", a)]
    if name:
        ops.append(("rename", {"id": {"id_of": 0}, "name": name}))
    if yaw:
        ops.append(("move", {"id": {"id_of": 0}, "pos": a["pos"], "yaw": yaw}))
    return int(re.search(r"placed \S+ (\d+)", batch(ops)).group(1))
ncomp = {}
def add(i, type_, params={}):
    ncomp[i] = ncomp.get(i, 0) + 1
    batch([("add_component", {"id": i, "type": type_})] + ([("set_param",
        {"id": i, "comp": ncomp[i], "params": params})] if params else []))
    return ncomp[i]
def set_p(i, params, comp=0):
    call("set_param", {"id": i, "comp": comp, "params": params})
def state(i, kind):
    e = json.loads(call("get_state", {"ids": [i]})[0])["entities"][0]
    return [c for c in e["components"] if c["type"] == kind][0]["state"]
def until(f, what, secs=10):
    end = time.time() + secs
    while time.time() < end:
        v = f()
        if v:
            return v
        time.sleep(0.1)
    raise AssertionError("not in %d s: %s" % (secs, what))
def ok(text):
    print("ok: " + text)

class Log:
    """A log from its mark on; a client's, with its commands' fd"""
    def __init__(self, path, fd=None):
        self.path, self.fd, self.m, self.h = path, fd, 0, {}
        self.touch = False
    def text(self):
        with open(self.path, errors="replace") as f:
            f.seek(self.m)
            return f.read()
    def mark(self):
        self.m = os.path.getsize(self.path)
    def wait(self, rx, secs=10):
        return until(lambda: re.search(rx, self.text(), re.M), "%s in %s" % (rx, self.path), secs)
    def none(self, rx):
        m = re.search(rx, self.text())
        assert not m, m[0]
    def cmd(self, *l):
        os.write(self.fd, ("\n".join(l) + "\n").encode())
    def shot(self, name):
        p = "%s/%s.png" % (out, name)
        if os.path.exists(p): # (not the one before it)
            os.remove(p)
        self.cmd("frames 4", "screenshot " + p, "sync 10000")
        until(lambda: os.path.exists(p) and os.path.getsize(p) > 0, p)
        return p
    def fit(self, y=TOP):
        """Where the board's cells are on this client's screen, once the view is
        there: by clicks at its corners (none a cell)"""
        c = [(-4.9, -4.9), (4.9, -4.9), (4.9, 4.9), (-4.9, 4.9)]
        def corners():
            for x, z in c:
                self.mark()
                self.cmd("event kit_click_at %g %g %g" % (x, y, z))
                m = self.wait(r"kit: a click at (-?\d+),(-?\d+)")
                yield int(m[1]), int(m[2])
        self.m = 0
        self.wait("kit: framed entity")
        until(lambda: re.findall("frame blend (to|done)", self.text())[-1:] != ["to"], "the view there", 20)
        was, px = None, list(corners())
        for i in range(40):
            if px == was:
                break
            was, px = px, list(corners())
        assert px == was, "the view does not come to rest: " + self.path
        a = []
        for (x, z), (u, v) in zip(c, px):
            a.append([x, z, 1, 0, 0, 0, -u * x, -u * z, u])
            a.append([0, 0, 0, x, z, 1, -v * x, -v * z, v])
        for i in range(8):
            k = max(range(i, 8), key=lambda r: abs(a[r][i]))
            a[i], a[k] = a[k], a[i]
            a[i] = [v / a[i][i] for v in a[i]]
            for r in range(8):
                if r != i:
                    a[r] = [v - a[r][i] * w for v, w in zip(a[r], a[i])]
        self.h = [r[8] for r in a] + [1]
    def px(self, spot, flip=False):
        """A cell's pixel ("x,y"; or a place (x, z)); flip: drawn from the far side"""
        x, z = [int(v) - 4.5 for v in spot.split(",")] if isinstance(spot, str) else spot
        if flip:
            x, z = -x, -z
        h = self.h
        w = h[6] * x + h[7] * z + h[8]
        return round((h[0] * x + h[1] * z + h[2]) / w), round((h[3] * x + h[4] * z + h[5]) / w)
    def tap(self, *spots, flip=False):
        for s in spots:
            if self.touch:
                self.cmd("tap %d %d" % self.px(s, flip), "frames 4")
                continue
            self.cmd("mouse_pos %d %d" % self.px(s, flip), "frames 2", "mouse_down left", "frames 2",
                "mouse_up left", "frames 3")
        self.cmd("sync 10000")
    def drag(self, a, b, flip=False, hold=None):
        (x0, y0), (x1, y1) = [q if type(q) == list else self.px(q, flip) for q in (a, b)]
        down, move, up = ("finger_down 1 %d %d", "finger_move 1 %d %d", "finger_up 1") if self.touch else \
            ("mouse_pos %d %d", "mouse_pos %d %d", "mouse_up left")
        self.cmd(down % (x0, y0), "frames 2", *([] if self.touch else ["mouse_down left", "frames 2"]))
        for i in (1, 2, 3, 4):
            self.cmd(move % (x0 + (x1 - x0) * i / 4, y0 + (y1 - y0) * i / 4), "frames 2")
        if hold:
            self.shot(hold)
        self.cmd(up, "frames 3", "sync 10000")
    def still(self, what):
        """No frames once all is at rest"""
        def n():
            self.mark()
            self.cmd("wait_log_absent 1000 never said")
            return int(self.wait(r"not seen in 1000 ms, (\d+) frames drawn")[1])
        until(lambda: n() <= 2, "at rest: " + what, 20)

def excepthook(*a):
    sys.__excepthook__(*a)
    if "table" in globals():
        for name, a in ("get_log", {"id": table}), ("get_events", {}):
            print(name, call(name, a)[0][-1500:])
sys.excepthook = excepthook
part = sys.argv[4]
srv = Log(out + "/srv.log")
who = {}
def join(name, size, **env):
    """A client on weston, its commands by a pipe"""
    log = "%s/%s_%s.log" % (out, name, part)
    e = dict(os.environ, DISPLAY=os.environ["WESTON_X"], WAYLAND_DISPLAY="", SDL_VIDEODRIVER="x11",
        BUILDAT_JOIN_NAME=name, **env)
    p = subprocess.Popen(["timeout", "500", "bin/buildat", "-C", out + "/client_cache", "-D",
        "%s/cu_%s" % (out, name), "-s", "localhost:" + url.split(":")[2].split("/")[0], "-w", size,
        "-l", "3", "-o", "sound_mute=1", "-c", "-"], env=e, stdin=subprocess.PIPE,
        stdout=open(log, "w"), stderr=subprocess.STDOUT)
    who[name] = Log(log, p.stdin.fileno())
    who[name].proc = p
    who[name].touch = "BUILDAT_TOUCH" in env
    who[name].wait("Joined as " + name, 120)
    who[name].cmd("max_fps 30")
    return who[name]
def entity_pieces(l):
    """The pieces as this client was last told them (local/spy; of the board that
    has some, where there are two)"""
    with open(l.path, errors="replace") as f:
        m = re.findall(r"spy pieces (.+)", f.read())
    return {q[2]: q[1] for q in re.finditer(r"\d+(\w)([^;|]*)(\|[^;]*)?", m[-1])} if m else {}
def has(what, *want, l=None):
    """want: "w4,4" there, "-3,3" nothing there"""
    def f():
        p = entity_pieces(l or who["kitboss"])
        return all(w[1:] not in p if w[0] == "-" else p.get(w[1:]) == w[0] for w in want)
    try:
        until(f, "")
    except AssertionError:
        raise AssertionError("%s: %s of %s" % (what, want, entity_pieces(l or who["kitboss"]))) from None
def put(name, source, client=None):
    call("put_type", dict({"name": name, "source": source}, **({"client": client} if client else {})))
def play(steps):
    return call("play_input", {"steps": steps})[0]
def turn(name):
    srv.wait(r"kit/table \d+: turn \d+ %s" % name)
    srv.mark()
def agent_join():
    end = time.time() + 150
    while True:
        r = rpc("tools/call", {"name": "play_join", "arguments": {}})
        text = r["content"][0]["text"]
        if not r["isError"]:
            print("    play_join ->", text[:300])
            return
        assert "Still starting" in text and time.time() < end, text
        time.sleep(0.5)

rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
    "clientInfo": {"name": "kit_board_check", "version": "1"}})
AT = [0, 40, 0]
CTL = {"camera": "top_down", "angle": 72, "body": False, "frame_margin": 0.3}
def circle(r):
    return [[round(r * math.cos(i * math.pi / 14), 3), round(r * math.sin(i * math.pi / 14), 3)]
        for i in range(28)]
def disc(color, r, h, y, parent):
    return placed("kit/polygon", {"points": circle(r), "depth": max(0.05, h), "color": color}, pos=[0, y, 0],
        pitch=90, parent=parent)
def kind(board, name, key, side, c, edge, s=1, **p):
    """A checkers man: a disc with an inlay; a king: two, a crown on it"""
    i = disc(c, 0.4 * s, 0.2 * s, 45, board)
    call("rename", {"id": i, "name": name})
    if name == "king":
        disc(c, 0.4 * s, 0.18 * s, 45 + 0.2 * s, i)
    top = (0.29 if name == "king" else 0.1) * s
    disc(edge, 0.3 * s, 0.05 * s, 45 + top, i)
    disc(c if name == "man" else "#d8b040", 0.23 * s, 0.07 * s, 45 + top, i)
    add(i, "kit/piece", dict(p, key=key, side=side))
    return i
def checkers(at, s, params):
    b = placed("kit/part", {"size": [8.9 * s, 0.3 * s, 8.9 * s], "color": "#4a2c18"}, pos=at)
    add(b, "kit/board", dict({"cell": s, "taken_to": "tray",
        "setup": "1b1b1b1b/b1b1b1b1/1b1b1b1b/8/8/w1w1w1w1/1w1w1w1w/w1w1w1w1"}, **params))
    for side, c, edge, k in ((1, "#f0e2c4", "#c8b088", "w"), (2, "#8a2c22", "#5c1812", "b")):
        kind(b, "man", k, side, c, edge, s, does="flip", flips_to=k.upper())
        kind(b, "king", k.upper(), side, c, edge, s)
    return b
RULES = """-- Checkers' rules, beside kit/board and kit/table
local function goes(b, p, far) -- far 1: steps, 2: jumps
	local l = {}
	for _, dy in ipairs(p.name == "king" and {1, -1} or {p.side == 1 and 1 or -1}) do
		for _, dx in ipairs({1, -1}) do
			local to = b:spot(p.x + dx * far, p.y + dy * far)
			local over = far == 2 and b:at(p.x + dx, p.y + dy)
			if to and not b:at(to) and (far == 1 or over and over.side ~= p.side) then
				l[#l + 1] = to
			end
		end
	end
	return l
end
local function any(b, side, far)
	for _, p in ipairs(b.pieces) do
		if p.side == side and #goes(b, p, far) > 0 then return true end
	end
end
return {
	version = 1, component = true,
	state = {on = {default = 0}}, -- the piece in the middle of its jumps
	inputs = {moved = "any", turn = "string", stuck = "string"},
	outputs = {won = "string"},
	spots_for = function(c, p)
		if c.state.on ~= 0 and c.state.on ~= p.id then return {} end
		return goes(c.board, p, any(c.board, p.side, 2) and 2 or 1)
	end,
	on_input = function(c, input, v, by)
		local b = c.board
		if input == "turn" then -- (one timed out in mid-jump: over)
			c.state.on = 0
			return
		elseif input == "stuck" then -- the turn's seat has no move: lost
			c:emit("won", b:name(3 - b:seat(v)))
			return c:send(c.id, "stop", "over")
		end
		local p, jumped = b:piece(v.piece), math.abs(v.y - v.from_y) == 2
		c.state.on = 0
		b:mark(p, "moved") -- (a word: for a draw_face alone)
		if jumped then b:take(b:at((v.x + v.from_x) / 2, (v.y + v.from_y) / 2)) end
		if p.name == "man" and p.y == (p.side == 1 and 8 or 1) then
			b:flip(p)
		elseif jumped and #goes(b, p, 2) > 0 then
			c.state.on = p.id
			return
		end
		c:send(c.id, "done", nil, by)
	end,
}"""
EIGHTS = """-- Match the pile's rank or suit, an eight on anything; one who has none
-- of these draws one, which ends the turn
local function fits(b, p)
	local top = b:at("pile")
	return p.rank == "8" or p.rank == top.rank or p.suit == top.suit
end
return {
	version = 1, component = true,
	inputs = {moved = "any", stuck = "string"},
	outputs = {won = "string"},
	spots_for = function(c, p, by)
		local b = c.board
		if p.spot ~= "deck" then return fits(b, p) and {"pile"} or {} end
		for _, q in ipairs(b:all(b:hand(by))) do
			if fits(b, q) then return {} end
		end
		return {b:hand(by)}
	end,
	on_input = function(c, input, v, by)
		local b = c.board
		if input == "stuck" then -- every card in the hands: a pass
			return c:send(c.id, "done", nil, by)
		end
		if #b:all(b:hand(by)) == 0 then
			c:emit("won", c:name(by))
			return c:send(c.id, "stop", "over")
		end
		if #b:all("deck") == 0 then -- the pile but its top turned over
			for _, p in ipairs(b:all("pile")) do
				if p.id ~= b:at("pile").id then b:move(p, "deck") end
			end
			b:shuffle("deck")
		end
		c:send(c.id, "done", nil, by)
	end,
}"""
WORDS = """-- All at once: each one's piece to the middle of their own board; then marked
return {
	version = 1, component = true,
	inputs = {began = "any", round = "number", moved = "any", moved_back = "any", bag = "none", all_done = "any"},
	outputs = {first = "string"},
	state = {gaps = {default = {}}},
	spots_for = function(c, p, by)
		if p.kind == "f" then return p.spot == "bag" and {"1,1 " .. c.board:seat(by)} or {} end
		return p.seat == c.board:seat(by) and not p.x and {"2,2 " .. p.seat} or {}
	end,
	on_input = function(c, input, v, by)
		local b = c.board
		if input == "began" then
			c.state.gaps = {[2] = 1, [5] = 1}
			c:emit("first", v[1].by)
		elseif input == "round" then
			for i = 1, v == 1 and b.seats or 0 do b:add("m", "next " .. i) end
		elseif input == "moved" then
			c:log("moved " .. v.seat)
			c:send(c.id, "done", nil, by)
		elseif input == "moved_back" then
			c:log("back " .. v.from .. " to " .. v.to)
		elseif input == "bag" then
			b:add("f", "bag", "A")
		else
			for i = 1, b.seats do
				b:mark(b:piece("2,2 " .. i), "#e040e0")
				b:label(i, "7 points")
			end
			b:mark("1,1 1", "#40e0e0")
		end
	end,
}"""
LINES = """-- All at once: a tile laid shows its player alone what the move would do
return {
	version = 1, component = true, client_params = {},
	inputs = {round = "number", laid = "any", unlaid = "any", moved = "any", moved_back = "any"},
	spots_for = function(c, p, by)
		local b, l = c.board, {}
		for _, name in ipairs(p.seat == b:seat(by) and p.kind == "t" and (p.x and {} or b:spots()) or {}) do
			local o = b:info(name)
			l[#l + 1] = o.x and o.seat == p.seat and not b:at(name) and name or nil
		end
		return l
	end,
	on_input = function(c, input, v, by)
		local b = c.board
		if input == "round" then
			for i = 1, b.seats do
				if v == 1 then b:add("p", "1,2 " .. i) end
				if not b:at("next " .. i) then b:add("t", "next " .. i) end
			end
			return
		end
		local p, n = b:laid(by), 0
		if input == "laid" then
			assert(p.id == b:laid(b:seat(by)).id and p.tentative and p.from == v.from and b:at(v.to).id == p.id)
			c:sound("kit/pickup", {to = ""})
			c:sound("kit/click", {to = by})
			for _, line in ipairs(b:lines(1, v.seat)) do
				local on = false
				for _, name in ipairs(line) do on = on or name == v.to end
				for _, name in ipairs(on and line or {}) do
					b:mark(name, "#e040e0", by)
					n = n + 1
				end
			end
			b:mark(b:at("1,2 " .. v.seat), "#40e0e0", by)
			b:label(v.seat, n .. " cells", by)
		elseif input == "moved" then
			c:send(c.id, "done", nil, by)
		end
		c:log(input .. " " .. v.from .. " to " .. v.to .. ", laid " .. tostring(p and p.spot) .. " cells " .. n)
	end,
}"""
LINES_CLIENT = """return {on_state = function(e, key)
	local l = key == "own_laid" and (e:shown(key) or {})
	local n = 0
	for _ in pairs(l and l.marks or {}) do n = n + 1 end
	if l then e:log("mine " .. tostring(l.kind) .. " " .. tostring(l.from) .. " to " .. tostring(l.to) .. ", " .. n) end
end}"""
SPY = """return {
	on_state = function(e, key)
		local v = e:shown(key)
		if type(v) == "table" then
			local l = {}
			for k, x in pairs(v) do l[#l + 1] = tostring(k) .. "=" .. tostring(x) end
			v = table.concat(l, ",")
		end
		if key == "pieces" or key == "faces" or key == "mine" or key == "lit" or key == "view" then e:log("spy " .. key .. " " .. tostring(v)) end
	end}"""

def save_ids():
    json.dump({k: v for k, v in globals().items() if isinstance(v, int) and k != "part"}, open(out + "/ids.json", "w"))

def begin():
    global ctl, desk
    # (the part before it: its things gone)
    if os.path.exists(out + "/ids.json"):
        for k, v in json.load(open(out + "/ids.json")).items():
            if k in ("ctl", "table", "desk"):
                call("delete", {"id": v})
    put("spy", "return {version = 1, component = true, client_params = {}}", SPY)
    ctl = placed("kit/controls", CTL, pos=AT)
    # (a tabletop round it all, not framed; it takes no part)
    desk = placed("kit/part", {"size": [60, 0.4, 60], "color": "#8a6444"}, pos=[0, 39.3, 8])

if part == "a":
    who["kitboss"] = boss = Log(out + "/boss.log", 3)
    # ---- 1. No Lua (local/spy only tells what the client was told)
    call("stop")
    begin()
    table = checkers(AT, 1, {"landing": "refuse"})
    add(table, "local/spy")
    tray = placed("kit/part", {"size": [2.6, 0.16, 2.2], "color": "#6a4428"}, pos=[0, TOP - 0.08, 5.9],
        parent=table, name="tray")
    add(tray, "kit/spot", {"lay": "heap"})
    set_p(ctl, {"frame": table})
    call("start")
    has("the setup", "w1,1", "b8,8")
    boss.fit()
    boss.shot("one")
    boss.drag("3,3", "4,4", hold="drag")
    has("a drag", "w4,4", "-3,3")
    boss.tap("5,3", "6,4")
    has("two taps", "w6,4", "-5,3")
    boss.tap("7,3")
    boss.shot("picked")
    boss.mark()
    boss.drag("7,3", "6,4")
    boss.wait("kit: refused: There is a piece there already")
    has("onto another refused", "w6,4", "w7,3")
    boss.drag("2,6", (0, 5.9))
    has("taken to the tray", "-2,6", "btray")
    boss.tap("1,1", "1,1")
    has("a second tap flips", "W1,1")
    boss.shot("taken")
    boss.still("no Lua")
    ok("no Lua: a drag, two taps, a piece on another refused, one taken, one flipped; no frames after")
    # ---- 2. The rules, a kit/table's seats and turns, a second player with a phone
    call("stop")
    put("checkers", RULES)
    set_p(table, {"who": "turn", "turn_ends": "done", "landing": "take"}, 1)
    add(table, "kit/table", {"mode": "order", "order": "join", "settle": 0.1, "max_seats": 2,
        "follow": "none"})
    add(table, "local/checkers")
    call("start")
    has("the setup again", "w1,1", "w5,3")
    bob = join("kitbob", "412x915", BUILDAT_TOUCH="1")
    has("kitbob told the pieces", "w1,1", l=bob)
    call("try_input", {"id": table, "input": "start"})
    srv.wait(r"kit/table \d+: turn 1 kitboss", 10)
    boss.fit()
    bob.fit()
    for l in boss, bob:
        l.cmd("frames 40") # (the hints of a new round gone)
    boss.tap("3,3")
    boss.shot("lit")
    bob.shot("phone_start")
    boss.mark()
    boss.drag("3,3", "3,4")
    boss.wait("kit: refused: It cannot go there")
    has("a move against the rules back", "w3,3", "-3,4")
    bob.mark()
    bob.tap("6,6", flip=True)
    bob.wait("kit: refused: It is kitboss's turn")
    srv.mark()
    boss.drag("3,3", "4,4")
    has("kitboss's move", "w4,4", "-3,3", l=bob)
    turn("kitbob")
    boss.mark()
    boss.tap("5,3")
    boss.wait("kit: refused: It is kitbob's turn")
    # (one refused and dragged on: it stays down till the next press)
    boss.mark()
    x, y = boss.px("6,6")
    boss.cmd("mouse_pos %d %d" % (x, y), "frames 2", "mouse_down left", "frames 2")
    boss.wait("spy lit .*why=It is kitbob's turn")
    boss.cmd(*[q for i in (20, 40, 60, 80) for q in ("mouse_pos %d %d" % (x - i, y), "frames 2")])
    held = Image.open(boss.shot("refused_drag")).convert("RGB").getpixel((x, y))
    boss.cmd("mouse_up left", "frames 3", "sync 10000")
    print("    a refused piece's place:", held)
    assert held[0] > 90 and held[1] < 70, "a refused piece in the hand"
    bob.drag("6,6", "5,5", flip=True, hold="phone_drag")
    has("kitbob's by touch", "b5,5", "-6,6")
    turn("kitboss")
    # (the jump is a must: no other piece's spots are lit)
    boss.mark()
    boss.drag("5,3", "6,4")
    boss.wait("kit: refused: It cannot go there")
    # (a refusal while one is in the hand: no ghost of it left)
    (x, y), (u, v) = boss.px("4,4"), boss.px("6,6")
    boss.cmd("mouse_pos %d %d" % (x, y), "frames 2", "mouse_down left", "frames 2", "mouse_pos %d %d" %
        ((x + u) // 2, (y + v) // 2), "frames 4")
    boss.shot("in_drag")
    boss.mark()
    call("try_input", {"id": table, "input": "move", "value": {"piece": "5,3", "to": "6,4"}, "as": "kitboss"})
    boss.wait("spy lit .*why=It cannot go there")
    boss.cmd("mouse_pos %d %d" % (u, v), "frames 2")
    boss.shot("refused_in_drag")
    boss.cmd("mouse_up left", "frames 3", "sync 10000")
    has("a jump takes", "w6,6", "-5,5", "-4,4")
    turn("kitbob")
    bob.tap("7,7", "5,5", flip=True)
    has("jumped back", "b5,5", "-6,6", "-7,7")
    turn("kitboss")
    im = Image.open(boss.shot("game")).convert("RGB")
    def cell(spot):
        x, y = boss.px(spot)
        q = [im.getpixel((x + i, y + j)) for i in range(-8, 9, 4) for j in range(-8, 9, 4)]
        return [sum(p[i] for p in q) / len(q) for i in range(3)]
    print("    empty cells:", cell("4,4"), cell("3,3"))
    assert max(abs(a - b) for a, b in zip(cell("4,4"), cell("3,3"))) < 14, "a ghost left at 4,4"
    bob.shot("phone")
    boss.still("the game")
    bob.still("the game, a phone")
    ok("rules: spots lit, moves against them and out of turn refused and back, jumps, two players, one with touch")
    # ---- 3. A third player: an agent, watching
    agent_join()
    a = play([{"wait": 0.5}, {"try_input": {"id": table, "input": "move",
        "value": {"piece": "7,3", "to": "8,4"}}}, {"wait": 0.5}])
    assert "You are watching this game" in a, a
    has("the watcher's move not done", "w7,3")
    im = call("play_input", {"steps": [{"picture": True, "width": 640, "height": 480}]})[1][0]
    im.save(out + "/agent.png")
    ok("an agent watching: its move refused")
    # (for part b: a piece laid, not confirmed)
    set_p(table, {"confirm": True}, 1)
    boss.drag("2,2", "3,3")
    until(lambda: "w3,3|?2,2" in state(table, "kit/board")["pieces"], "a piece laid")
    save_ids()
elif part == "b":
    # ---- 4. The server again in mid-game
    globals().update(json.load(open(out + "/ids.json")))
    boss = join("kitboss", "1280x800")
    bob = join("kitbob", "412x915", BUILDAT_TOUCH="1")
    has("as before the restart", "b5,5", "-6,6", "-7,7", "w3,3")
    has("kitbob's too", "b5,5", l=bob)
    assert "b5,5|mmoved" in state(table, "kit/board")["pieces"], "a piece's mark kept"
    boss.fit()
    boss.tap("3,3")
    has("the game goes on, with what was laid under 0.8.48", "w3,3", "-2,2")
    turn("kitbob")
    set_p(table, {"confirm": False}, 1)
    bob.fit()
    bob.tap("8,6", "7,5", flip=True)
    has("and kitbob's turn", "b7,5", "-8,6")
    ok("the server started again in mid-game: the pieces and the turn as they were")
    # ---- 5. A bot against timeouts (kitboss does nothing), to the end
    srv.mark()
    bob.cmd("quit")
    srv.wait("kitbob left", 20)
    call("stop")
    set_p(table, {"bots": True, "time_limit": 3, "time_from": "start"}, 3)
    nest = placed("kit/spawner", {"prefab": "kit/bot"}, pos=[0, 1, 4])
    call("start")
    has("the setup for the bot", "w1,1", "w5,3")
    srv.mark()
    call("try_input", {"id": nest, "input": "spawn"})
    srv.wait("kit/bot [0-9]+: knobs: ")
    call("try_input", {"id": table, "input": "start"})
    bot = srv.wait(r"kit/table \d+: began .*(Bot)$")[1]
    srv.wait(r"kit/table \d+: turn 9 ", 60)
    boss.shot("bot")
    srv.wait(r"kit/table \d+: ended over", 200)
    log = srv.text()
    n = len(re.findall(r"kit/table \d+: done " + bot, log))
    p = entity_pieces(boss)
    boss.shot("won")
    left = "".join(sorted(k for s, k in p.items() if "," in s))
    print("    %s's moves: %d; left: %s" % (bot, n, left))
    assert n > 8 and len(left) < 20, left
    srv.none(r"timeout %s|local/checkers:\d+: |disabled" % bot)
    ok("a bot against random moves at timeouts, to the end")
elif part == "d":
    # ---- 9. A hostile client: its part sends what it likes to kit/board's
    # on_report (local/hostile, on the board's entity), all in one go
    boss = join("kitboss", "1280x800")
    bob = join("kitdog", "412x915", BUILDAT_TOUCH="1")
    rpc("tools/call", {"name": "stop", "arguments": {}})
    begin()
    put("hostile", """return {version = 1, component = true, client_params = {},
        state = {say = {default = {}, shared = true}}, inputs = {say = "any"},
        on_input = function(c, i, v) c.state.say = v end}""", """
        local kit = require("buildat/module/kit")
        return {on_state = function(e, key)
            local v = e.state.say
            if key == "say" and v.to == "player:" .. tostring(e.you) then
                for _, r in ipairs(v.l) do kit.report(r) end
                e:log("hostile said " .. #v.l)
            end
            if key == "say" then e.flood = v.to == "player:" .. tostring(e.you) and v.flood end
            local a = key == "lit" and e:shown("lit")
            if a and a.why then e:log("hostile told " .. a.why) end
        end,
        on_update = function(e, dt) -- (within what a client may send a second)
            e.wait = (e.wait or 0) - dt
            if e.flood and e.wait <= 0 then
                e.wait = 0.23
                for _, r in ipairs(e.flood) do kit.report(r) end
            end
            return e.flood and true or false
        end}""")
    MAY = """return {version = 1, component = true, inputs = {stuck = "string", moved = "any"},
        may_move = function(c, m, by) return true end,
        on_input = function(c, i, v) c:log("rules heard " .. i) end}"""
    def small(**p):
        """4 x 4, two men a side, a pile of three faces nobody sees"""
        b = placed("kit/part", {"size": [6, 0.3, 4.4], "color": "#4a2c18"}, pos=AT)
        add(b, "kit/board", dict({"setup": "bb2/4/4/aa2", "who": "turn", "landing": "refuse"}, **p))
        for key, side, c in ("a", 1, "#f0e2c4"), ("b", 2, "#8a2c22"), ("A", 1, "#ffd040"):
            add(disc(c, 0.4, 0.2, 45, b), "kit/piece", {"key": key, "side": side, "flips_to": "A"})
        add(placed("kit/part", {"size": [0.7, 0.05, 0.9]}, pos=[0, 45, 0], parent=b), "kit/piece",
            {"key": "c", "faces": "one two three"})
        placed("kit/spot", {"seen": "nobody", "holds": "c"}, pos=[2.6, TOP, 0], parent=b, name="pile")
        add(b, "local/spy")
        add(b, "local/hostile")
        add(b, "kit/table", {"mode": "order", "max_seats": 1, "settle": 0.1, "follow": "none"})
        return b
    table = small()
    set_p(ctl, {"frame": table})
    def begin_small():
        srv.mark()
        call("start")
        has("the small setup", "a1,1", "a2,1", "b1,4")
        call("try_input", {"id": table, "input": "start"})
        srv.wait(r"kit/table %d: turn 1 " % table)
    begin_small()
    ids = {s["name"]: s["by"] for s in state(table, "kit/table")["seats"]}
    assert sorted(ids) == ["kitboss", "kitdog"], ids
    seat = [s["name"] for s in state(table, "kit/table")["seats"] if s["seat"] == 1][0]
    other = [x for x in ids if x != seat][0]
    bad = []
    def says(name, *reports, fresh=True):
        """name's client sends these; the board once they have run (fresh: from
        the setup, in their turn)"""
        if fresh:
            until(lambda: any(q["state"] == "acting" for q in state(table, "kit/table")["seats"]), "a turn")
            call("try_input", {"id": table, "input": "reset"})
        who[name].mark()
        call("try_input", {"id": table, "input": "say", "value": {"to": ids[name], "l": list(reports),
            "at": round(time.time() % 1000, 1)}}) # (never the same twice: else no change to send)
        who[name].wait("hostile said")
        time.sleep(0.4) # (nothing more is to come: no line to wait for)
        call("try_input", {"id": table, "input": "say", "value": {"to": "", "l": []}})
        return state(table, "kit/board")["pieces"]
    def expect(what, good, p):
        print("    hostile: %s: %s: %s" % (what, "held" if good else "CHEATED", p))
        if not good:
            bad.append(what)
    p = says(seat, {"piece": "1,1", "to": "1,2"}, {"piece": "2,1", "to": "2,2"})
    expect("two moves in one tick", "a1,2" in p and "a2,1" in p, p)
    p = says(seat, {"does": "flip", "piece": "2,1"})
    expect("a flip the kind has not", "A" not in p, p)
    p = says(seat, {"piece": "2,1", "to": "02,4"}, {"piece": "2,1", "to": "3,1 "})
    expect("a spot by another name", "a2,1" in p, p)
    low = re.search(r"(\d+)cpile", p)[1]
    p = says(seat, {"piece": int(low), "to": "4,3"})
    expect("a piece from under others", "c4,3" not in p, p)
    set_p(table, {"confirm": True}, 1)
    p = says(seat, {"piece": "2,1", "to": "2,2"})
    assert "a2,2|?2,1" in p, p
    p = says(other, {"confirm": True}, {"piece": "2,2", "to": "3,3"}, fresh=False)
    expect("another's piece confirmed", "a2,2|?2,1" in p, p)
    # (what is only laid can be taken back: its face is no more seen than before)
    hand = placed("kit/spot", {"seat": "each", "seen": "owner"}, pos=[-2.6, TOP, 0], parent=table, name="hand")
    p = says(seat, {"piece": "pile", "to": "4,3"})
    expect("a hidden card laid in the open, not confirmed", re.search(r"c4,3\|\?pile", p) and "|f" not in p, p)
    p = says(seat, {"piece": "4,3", "to": "pile"}, {"piece": "pile", "to": "hand 1"}, fresh=False)
    assert re.search(r"chand 1\|\?pile", p), p
    for l in boss, bob:
        assert not re.search(r"spy (mine|faces) .*=", l.text()), "a card only laid in a hand was told"
    says(seat, {"confirm": True}, fresh=False)
    who[seat].wait("spy mine .*=")
    p = says(seat, {"piece": "hand 1", "to": "4,3"}, fresh=False)
    expect("one's own laid in the open, not confirmed", re.search(r"c4,3\|\?hand 1", p) and "|f" not in p, p)
    p = says(seat, {"confirm": True}, fresh=False)
    assert re.search(r"c4,3\|f\d", p), p
    call("delete", {"id": hand})
    assert not bad, bad
    ok("a hostile client: two moves in a tick, a flip, a spot's false name, a buried piece, another's confirm: "
        "all refused; what is only laid shows no face")
    # A move in the very tick where the turn's limit runs out is one move, not the
    # limit's random one too: turns of a few ticks, moves sent all the time
    call("stop")
    set_p(table, {"confirm": False}, 1)
    seating = [c["type"] for c in json.loads(call("get_state", {"ids": [table]})[0])["entities"][0]["components"]]
    set_p(table, {"time_limit": 0.1}, seating.index("kit/table"))
    CLOCKS = """return {version = 1, component = true, inputs = {turn = "string", timeout = "string", moved = "any"},
        state = {out = {default = false}, n = {default = 0}, turns = {default = 0}, most = {default = 0}, theirs = {default = 0}},
        spots_for = function(c, p, by) return p.kind == "a" and p.x == 1 and {"1,2", "1,3"} or {} end,
        on_input = function(c, i, v)
            c.state.out = i == "timeout" or i == "moved" and c.state.out
            if i == "turn" then c.state.n, c.state.turns = 0, c.state.turns + 1 end
            if i ~= "moved" then return end
            c.state.theirs = c.state.theirs + (c.state.out and 0 or 1)
            c.state.n = c.state.n + 1
            c.state.most = math.max(c.state.most, c.state.n)
        end}"""
    put("onlymay", CLOCKS)
    add(table, "local/onlymay")
    begin_small()
    moves = [{"piece": "1,2", "to": "1,3"}, {"piece": "1,3", "to": "1,2"}] # (one of them is a move)
    call("try_input", {"id": table, "input": "say", "value": {"to": ids[seat], "l": [], "flood": moves}})
    def turns():
        time.sleep(0.5)
        s = state(table, "local/onlymay")
        return (s["most"] > 1 or s["theirs"] > 30) and s
    st = until(turns, "30 moves by the player", 40)
    print("    turns of a few ticks:", st)
    assert st["most"] == 1, "two moves in a turn, at its limit"
    call("try_input", {"id": table, "input": "say", "value": {"to": "", "l": []}})
    call("stop")
    # (the player's own clock up in that tick too: set by the rules' move for them as
    # their turn begins, so long as the limit)
    set_p(table, {"confirm": True, "confirm_after": 0.1}, 1)
    put("onlymay", CLOCKS.replace("function(c, i, v)", "function(c, i, v)\n" + """            if i == "turn" then
                for _, p in ipairs(c.board.pieces) do
                    if p.kind == "a" and p.x == 1 then
                        c:send(c.id, "move", {piece = p.id, to = p.y == 2 and "1,3" or "1,2"}, v)
                    end
                end
            end"""))
    begin_small()
    st = until(lambda: (lambda s: (s["most"] > 1 or s["turns"] > 20) and s)(state(table, "local/onlymay")),
        "20 turns by the own clock", 40)
    print("    both clocks up at once:", st)
    assert st["most"] == 1 and st["theirs"] >= 19, "two moves in a turn, both clocks up in one tick"
    call("stop")
    set_p(table, {"confirm": False, "confirm_after": 0}, 1)
    set_p(table, {"time_limit": 0}, seating.index("kit/table"))
    ok("a move at the turn's limit, by hand or by the player's own clock: one move")
    # ---- 10. Rules with may_move alone: never stuck; an input's wrong type
    # named; what a board is set up wrong in, said in its log
    put("onlymay", MAY)
    begin_small()
    assert "a1,2" in says(seat, {"piece": "1,1", "to": "1,2"})
    srv.wait("rules heard moved")
    srv.none("rules heard stuck")
    call("stop")
    put("onlymay", """return {version = 1, component = true, inputs = {moved = "position"},
        may_move = function(c, m, by) return true end, on_input = function(c, i, v) end}""")
    begin_small()
    says(seat, {"piece": "1,1", "to": "1,2"})
    log = call("get_log", {"id": table})[0]
    assert re.search(r'moved takes a position, not .*declare it \\?"any', log), log[-600:]
    call("stop")
    # (rules that err, or never end: no move, the player told; then they are off)
    for body, told in ("error('oh')", "The game's rules failed"), ("while true do end", "The game's rules are off"):
        put("onlymay", """return {version = 1, component = true,
            spots_for = function(c, p, by) %s end}""" % body)
        begin_small()
        p = says(seat, {"piece": "1,1", "to": "1,2"})
        assert "a1,1" in p, p
        who[seat].wait("hostile told " + told)
        p = says(seat, {"piece": "1,1", "to": "1,2"}, fresh=False)
        assert "a1,1" in p, p
        call("stop")
    assert "disabled: local/onlymay: ran past" in call("get_log", {"id": table})[0]
    ok("rules that fail or are off allow nothing, and it is said")
    set_p(table, {"setup": "65a/x1?a/4/aa2", "taken_to": "nowhere"}, 1)
    add(placed("kit/part", {}, pos=[0, 45, 0], parent=table), "kit/piece", {"key": "zz"})
    add(placed("kit/part", {}, pos=[0, 45, 0], parent=table), "kit/piece", {"key": "a"})
    placed("kit/spot", {"holds": "q"}, pos=[3, TOP, 2], parent=table, name="bad;name")
    srv.mark()
    call("start")
    srv.wait("wrong: taken_to: ")
    has("the good part of a wrong setup", "a1,1", "a2,1")
    log = call("get_log", {"id": table})[0]
    for w in "over 64 cells", "the key x", '"?" is no kind', "nowhere", "zz", "two kinds", "bad;name":
        assert w in log.replace("\\", ""), (w, log[-1500:])
    ok("may_move alone is never stuck; an input of the wrong type and each fault of a setup is said")
    call("stop")
    save_ids()
elif part == "e":
    # ---- 11. Cards: dealt, each hand its player's alone, a phone's tapped;
    # an agent, a bot, the rules of eights to the game's end
    boss = join("kitboss", "1280x800")
    bob = join("kitcat", "412x915", BUILDAT_TOUCH="1")
    rpc("tools/call", {"name": "stop", "arguments": {}})
    begin()
    table = placed("kit/part", {"size": [4, 0.3, 2.6], "color": "#2f5a44"}, pos=AT)
    add(table, "kit/board", {"grid": "none", "who": "turn", "turn_ends": "done"})
    card = placed("kit/part", {"size": [0.7, 0.02, 1], "color": "#f8f4e8"}, pos=[0, 45, 0], parent=table)
    add(card, "kit/piece", {"key": "c", "faces": "A 2 3 4 5 6 7 8 9 10 J Q K", "suits": "♠ ♥ ♦ ♣",
        "back": "#2050a0"})
    placed("kit/spot", {"holds": "c", "seen": "nobody"}, pos=[-0.7, TOP, 0], parent=table, name="deck")
    placed("kit/spot", {"deal": 1, "deal_from": "deck"}, pos=[0.7, TOP, 0], parent=table, name="pile")
    hand = placed("kit/spot", {"seat": "each", "lay": "fan", "seen": "owner", "deal": 7,
        "deal_from": "deck"}, pos=[0, TOP, -2], parent=table, name="hand")
    put("eights", EIGHTS)
    put("ears", """return {version = 1, component = true, inputs = {rolled = "any", dealt = "any", shuffled = "string"},
        on_input = function(c, i, v)
            c:log("heard " .. i .. " " .. (v.spot or v.from or v) .. " " .. table.concat(v.faces or {v.to, v.n}, " "))
        end}""")
    add(table, "local/ears")
    add(table, "local/eights")
    add(table, "local/spy")
    seating = add(table, "kit/table", {"mode": "order", "order": "join", "min_seats": 2, "bots": True, "settle": 0.1,
        "follow": "none"})
    nest = placed("kit/spawner", {"prefab": "kit/bot"}, pos=[0, 1, 4])
    set_p(ctl, {"frame": table, "frame_margin": 0})
    boss.mark()
    bob.mark()
    srv.mark()
    call("start")
    call("try_input", {"id": table, "input": "start"})
    seats = [x.strip() for x in srv.wait(r"kit/table %d: began (.*)" % table)[1].split(",")]
    print("    seats:", seats)
    PACK = [r + s for s in "♠♥♦♣" for r in "A 2 3 4 5 6 7 8 9 10 J Q K".split()]
    def mine(l):
        until(lambda: "spy mine" in open(l.path, errors="replace").read(), "a hand told")
        m = re.findall(r"spy mine (.*)", open(l.path, errors="replace").read())[-1]
        return {int(a): int(b) for a, b in re.findall(r"(\d+)=(\d+)", m)}
    def rows(l):
        """[(id, spot, face)] as this client was told them"""
        m = re.findall(r"spy pieces (.*)", open(l.path, errors="replace").read())[-1]
        return [(int(q[1]), q[2], q[3] and int(q[3])) for q in
            re.finditer(r"(\d+)c([^;|]*)(?:\|f(\d+))?[^;]*", m)]
    def held(l, name):
        return [i for i, s, f in rows(l) if s == "hand %d" % (seats.index(name) + 1)]
    hands = {}
    for l, name in (boss, "kitboss"), (bob, "kitcat"):
        hands[name] = mine(l)
        assert len(hands[name]) == 7 and sorted(hands[name]) == sorted(held(l, name)), (hands, rows(l))
        assert all(f is None or s == "pile" for i, s, f in rows(l)), rows(l)
    srv.wait("heard dealt deck hand 7")
    assert not set(hands["kitboss"].values()) & set(hands["kitcat"].values()), hands
    # (faces only for one's own: no other's id was ever told)
    for l, name in (boss, "kitboss"), (bob, "kitcat"):
        assert set(mine(l)) == set(held(l, name))
    for l in boss, bob:
        l.cmd("frames 40")
        l.fit()
    boss.shot("hand")
    bob.shot("hand_phone")
    ok("seven cards each: every hand told to its player alone")
    # A turn of each by hand, where the rules and their hands allow it
    def place_of(l, name, i):
        """Where one's own card i is drawn (board.client.lua's hands())"""
        h = sorted(held(l, name), key=lambda j: (mine(l)[j], j))
        n, at, tall = len(h), h.index(i), l is bob
        r = min(3, -(-n // (5 if tall else 14)))
        per = -(-n // r)
        w = 4.6 if tall else 1.6 * (1.2 * 2.6 + 1.8)
        d = 1.5 * (1 + 0.55 * (r - 1))
        m = min(per, n - at // per * per)
        x = (at % per - (m - 1) / 2) * min(1.05, (w - 1) / max(1, m - 1))
        # (the corner of it that the next ones leave)
        return x - 0.3, -1.3 - 0.25 - d / 2 + ((r - 1) / 2 - at // per) * 0.55 / 0.7 + 0.45
    def turn_by_hand(l, name):
        top = [(s, f) for i, s, f in rows(l) if s == "pile"][-1][1]
        t = PACK[top - 1]
        good = [i for i, f in sorted(mine(l).items()) if PACK[f - 1][:-1] == "8" or
            PACK[f - 1][:-1] == t[:-1] or PACK[f - 1][-1] == t[-1]]
        l.mark()
        if good and l is boss: # (two quick taps on it: the pile is its one place)
            l.tap(place_of(l, name, good[0]), place_of(l, name, good[0]))
            l.wait(r"spy pieces .*\b%dcpile\|f\d+" % good[0])
        elif good:
            l.tap(place_of(l, name, good[0]))
            l.cmd("sync 10000")
            l.shot("lit_" + name)
            l.tap((0.7, 0))
            l.wait(r"spy pieces .*\b%dcpile\|f\d+" % good[0])
        else:
            l.tap((-0.7, 0), (-0.7, 0)) # (the deck's top has one place to go)
            l.wait("spy mine .*=")
        print("    %s: %s on %s" % (name, good and PACK[hands[name][good[0]] - 1] or "drew", t))
        srv.wait(r"kit/table \d+: done %s" % name)
    for name in seats:
        srv.wait(r"kit/table \d+: turn \d+ %s" % re.escape(name), 20)
        if name in who:
            turn_by_hand(who[name], name)
    srv.wait(r"kit/table \d+: turn 2 ", 20)
    boss.shot("played")
    boss.still("the cards")
    bob.still("the cards, a phone")
    ok("a card by a tap on it and one on the pile, or drawn by two on the deck, with touch too")
    # A phone's hand of 11, then 13 in as many rows: each card picked by a tap on
    # what is seen of it
    call("stop")
    set_p(hand, {"deal": 11})
    boss.cmd("frames 30")
    boss.shot("cards_stopped")
    srv.mark()
    call("start")
    call("try_input", {"id": table, "input": "start"})
    seats = [x.strip() for x in srv.wait(r"kit/table %d: began (.*)" % table)[1].split(",")]
    until(lambda: len(mine(bob)) == 11, "11 cards")
    call("try_input", {"id": table, "input": "deal", "value": {"from": "deck", "to": "hand", "n": 2}})
    until(lambda: len(mine(bob)) == 13, "13 cards")
    bob.cmd("frames 40")
    bob.fit()
    bob.shot("hand13_phone")
    for i in sorted(mine(bob)):
        bob.mark()
        bob.tap(place_of(bob, "kitcat", i))
        bob.wait("spy lit .*piece=%d\\b" % i)
    ok("each of 13 cards picked by touch on a phone")
    # The rules' game, a bot and two who do nothing, to its end
    call("stop")
    set_p(hand, {"deal": 3})
    set_p(table, {"time_limit": 2, "time_from": "start"}, seating)
    srv.mark()
    call("start")
    call("try_input", {"id": nest, "input": "spawn"})
    srv.wait("kit/bot [0-9]+: knobs: ")
    call("try_input", {"id": table, "input": "start"})
    srv.wait(r"kit/table \d+: ended over", 120)
    boss.cmd("frames 30")
    boss.shot("eights_over")
    srv.none(r"local/eights:\d+: |disabled")
    ok("eights to its end")
    # Three dice, rolled by a tap on one: the same faces told as drawn. The
    # table the camera frames deleted: it frames none, and an undo has it again
    call("stop")
    def framed():
        e = json.loads(call("get_state", {"ids": [ctl]})[0])["entities"][0]
        return e["components"][0]["params"].get("frame", 0)
    assert framed() == table
    call("delete", {"id": table})
    assert framed() == 0
    call("undo")
    assert framed() == table
    call("delete", {"id": table})
    table = placed("kit/part", {"size": [3, 0.3, 3], "color": "#2f5a44"}, pos=AT)
    add(table, "kit/board", {"grid": "none"})
    add(placed("kit/part", {"size": [0.8, 0.8, 0.8], "color": "#f8f4e8"}, pos=[0, 45, 0], parent=table), "kit/piece",
        {"key": "d", "faces": "1 2 3 4 5 6", "does": "roll"})
    placed("kit/spot", {"lay": "heap", "holds": "ddd"}, pos=[0, TOP, 0], parent=table, name="dice")
    add(table, "local/spy")
    add(table, "local/ears")
    set_p(ctl, {"frame": table})
    srv.mark()
    call("start")
    has("the dice", "ddice")
    boss.cmd("frames 40")
    boss.fit()
    boss.shot("dice")
    boss.mark()
    boss.tap((0, 0))
    p = boss.wait(r"spy pieces (.*\|r1.*)")[1]
    boss.shot("dice_roll")
    faces = re.findall(r"\|f(\d)", p)
    assert len(faces) == 3 and p.count("|r1") == 3, p
    srv.wait("heard rolled dice " + " ".join(faces))
    boss.still("the dice")
    boss.shot("dice_after")
    ok("three dice rolled by a tap on one")
    call("stop")
    set_p(ctl, {"frame": 0})
    call("delete", {"id": table})
    # ---- 12. Turns that begin with a roll: two bots to the end (their first
    # turns have no move after it). A deal from each one's own, more than there is
    table = placed("kit/part", {"size": [9, 0.3, 4], "color": "#2f5a44"}, pos=AT)
    add(table, "kit/board", {"columns": 6, "rows": 2, "setup": "b5/a5", "turn_ends": "done"})
    for key, side in ("a", 1), ("b", 2), ("x", 0):
        add(disc("#f0e2c4", 0.4, 0.2, 45, table), "kit/piece", {"key": key, "side": side})
    add(placed("kit/part", {"size": [0.6, 0.6, 0.6]}, pos=[0, 45, 0], parent=table), "kit/piece",
        {"key": "d", "faces": "1 2 3 4 5 6", "does": "roll"})
    placed("kit/spot", {"holds": "d"}, pos=[4, TOP, 0], parent=table, name="dice")
    placed("kit/spot", {"seat": "each", "holds": "xx"}, pos=[-4, TOP, 0], parent=table, name="bag")
    placed("kit/spot", {"seat": "each"}, pos=[-4, TOP, 1], parent=table, name="tray")
    put("race", """return {version = 1, component = true, state = {n = {default = 0}, t = {default = 0}},
        inputs = {turn = "string", rolled = "any", moved = "any", stuck = "string", dealt = "any"},
        spots_for = function(c, p)
            return {p.x and c.state.n > 0 and c.state.t > 2 and c.board:spot(p.x + c.state.n, p.y) or nil}
        end,
        may_move = function(c, m) return m.does ~= "roll" or c.state.n == 0, "Once a turn" end,
        on_input = function(c, i, v, by)
            if i == "turn" then
                c.state.n, c.state.t = 0, c.state.t + 1
            elseif i == "rolled" then
                c.state.n = tonumber(v.faces[1])
            elseif i == "dealt" then
                c:log(("dealt %d: %d %d"):format(v.n, #c.board:all("tray 1"), #c.board:all("tray 2")))
            elseif i == "moved" and v.x == 6 then
                c:send(c.id, "stop", "over")
            else
                if i == "stuck" then c:log("stuck: " .. c.state.n) end
                c:send(c.id, "done", nil, by)
            end
        end}""")
    add(table, "local/race")
    add(table, "kit/table", {"mode": "order", "order": "name", "min_seats": 2, "max_seats": 2, "bots": True,
        "settle": 0.1, "follow": "none"})
    srv.mark()
    call("start")
    for i in 1, 2:
        call("try_input", {"id": nest, "input": "spawn"})
    srv.wait("(?s)kit/bot [0-9]+: knobs: .*kit/bot [0-9]+: knobs: ")
    call("try_input", {"id": table, "input": "start"})
    print("    seats:", srv.wait(r"kit/table %d: began (Bot 1, Bot 2)$" % table)[1])
    call("try_input", {"id": table, "input": "deal", "value": {"from": "bag", "to": "tray", "n": 3}})
    srv.wait("dealt 2: 2 2")
    log = call("get_log", {"id": table})[0] # (now: a long game's lines push it out)
    assert "bag ran out: 2 fewer to tray" in log, log
    srv.wait(r"kit/table \d+: ended over", 120)
    log = call("get_log", {"id": table})[0]
    assert "stuck: " in log and "stuck: 0" not in log, log
    ok("turns that begin with a roll: two bots to the end, stuck only after it")
    call("stop")
    GEO = """return {version = 1, component = true, on_start = function(c)
        local b, l = c.board, {}
        for dir = 1, DIRS do
            local t = {}
            for _, line in ipairs(b:lines(dir)) do t[#t + 1] = table.concat(line, " ") end
            l[dir] = table.concat(t, "/")
        end
        local w = b:world("3,1")
        c:log(("near %s; lines %s; world %.2f %.2f %.2f"):format(table.concat(b:near("2,2"), " "),
            table.concat(l, "; "), w[1], w[2], w[3]))
    end}"""
    for grid, want in ("square", "near 3,2 1,2 2,3 2,1; lines 1,1 2,1 3,1/1,2 2,2 3,2/1,3 2,3 3,3; "
            "1,1 2,2 3,3/2,1 3,2/3,1/1,2 2,3/1,3; 1,1 1,2 1,3/2,1 2,2 2,3/3,1 3,2 3,3; "
            "1,1/2,1 1,2/3,1 2,2 1,3/3,2 2,3/3,3; world 19.00 40.00 19.00"), \
            ("hex", "near 3,2 1,2 3,3 2,1 2,3 3,1; lines 1,1 2,1 3,1/1,2 2,2 3,2/1,3 2,3 3,3; "
            "1,1 1,2 2,3/2,1 2,2 3,3/3,1 3,2/1,3; 1,1/2,1 1,2 1,3/3,1 2,2 2,3/3,2 3,3; world 19.13 40.00 19.00"), \
            ("hex_flat", "near 2,3 2,1 3,3 1,2 3,2 1,3; lines 1,1 1,2 1,3/2,1 2,2 2,3/3,1 3,2 3,3; "
            "1,1 2,1 3,2/1,2 2,2 3,3/1,3 2,3/3,1; 1,1/1,2 2,1 3,1/1,3 2,2 3,2/2,3 3,3; world 19.00 40.00 19.13"):
        put("geo", GEO.replace("DIRS", grid == "square" and "4" or "3"))
        b = placed("kit/part", {"size": [4, 0.3, 4]}, pos=[20, 40, 20], yaw=90)
        add(b, "kit/board", {"grid": grid, "columns": 3, "rows": 3})
        add(b, "local/geo")
        placed("kit/spot", {"seat": "each", "seen": "owner"}, pos=[22, TOP, 20], parent=b, name="hand")
        call("start")
        log = until(lambda: (lambda s: "near" in s and s)(call("get_log", {"id": b})[0]), "the cells")
        print("   ", grid, log)
        assert want in log and "hand: only its owner sees it, and nobody has a seat" in log, log
        call("stop")
        call("delete", {"id": b})
    ok("b:near, b:lines and b:world on squares and hexes, a board turned")
    save_ids()
elif part == "f":
    # ---- 13. Chess's look and a hex board: who is ready, the tick's clock, a tap
    # beside the board, no dots, the arrow over a tall piece
    boss = join("kitboss", "1280x800")
    rpc("tools/call", {"name": "stop", "arguments": {}})
    begin()
    put("steps", """return {version = 1, component = true, inputs = {moved = "any", ready_list = "any", began = "any"},
        spots_for = function(c, p)
            local l = {}
            for _, s in ipairs(c.board:near(p.spot)) do
                local o = c.board:at(s)
                l[#l + 1] = not (o and o.side == p.side) and s or nil
            end
            return l
        end,
        on_input = function(c, i, v, by)
            if i == "moved" then
                c:log("moved to " .. v.x .. "," .. v.y)
                c:send(c.id, "done", nil, by)
            else
                c:log(i .. " " .. #v)
            end
        end}""")
    def army(b, s=1):
        """Turned pieces: a foot, a body, a head, each kind its own height"""
        for side, c, edge in (1, "#f0e2c4", "#b89868"), (2, "#3a3230", "#807068"):
            for key, name, h in ("P", "pawn", 0.4), ("R", "rook", 0.55), ("N", "knight", 0.65), ("B", "bishop", 0.75), \
                    ("Q", "queen", 0.95), ("K", "king", 1.05):
                i = disc(edge, 0.34 * s, 0.1 * s, 45, b)
                call("rename", {"id": i, "name": name})
                disc(c, 0.2 * s, h * s, 45 + h * s / 2, i)
                disc(c, 0.26 * s, 0.14 * s, 45 + h * s, i)
                disc(edge, 0.12 * s, 0.1 * s, 45 + (h + 0.1) * s, i)
                add(i, "kit/piece", {"key": key if side == 1 else key.lower(), "side": side})
    table = placed("kit/part", {"size": [8.9, 0.3, 8.9], "color": "#4a2c18"}, pos=AT)
    add(table, "kit/board", {"setup": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", "who": "owner",
        "turn_ends": "done", "confirm": True})
    army(table)
    add(table, "local/spy")
    add(table, "kit/table", {"mode": "all", "max_seats": 2, "min_seats": 2, "settle": 0.1, "follow": "none",
        "ready": True, "new_game": True})
    add(table, "local/steps")
    placed("kit/ui_text", {"text": "White begins", "anchor": "top"}, pos=AT)
    set_p(ctl, {"frame": table})
    call("start")
    has("the chess set", "P1,2", "k5,8")
    bob = join("kitbob", "412x915", BUILDAT_TOUCH="1") # (after Play: the second to come, seat 2)
    has("the chess set by touch", "P1,2", l=bob)
    # (who is ready: each one's own button by touch and by mouse, the names, Start)
    def ready(l, label, *people):
        l.cmd("frames 5", 'click Button "%s"' % label)
        until(lambda: sorted(s["name"] for s in state(table, "kit/table")["seats"] if s.get("ready")) ==
            sorted(people), "%s: ready are %s" % (label, people))
    boss.cmd("frames 20")
    bob.cmd("frames 20")
    boss.shot("ready_none")
    bob.shot("ready_none_phone")
    srv.mark()
    ready(bob, "Ready", "kitbob")
    srv.wait("local/steps %d: ready_list 1" % table)
    bob.cmd("frames 20")
    bob.shot("ready_one_phone")
    log = "kit/table %d: " % table
    call("try_input", {"id": table, "input": "start", "as": "kitboss"})
    srv.wait(log + "start: not by kitboss who is not ready")
    call("try_input", {"id": table, "input": "start"})
    srv.wait(log + "start: 1 ready here, 2 needed")
    ready(boss, "Ready", "kitbob", "kitboss")
    boss.cmd("frames 20")
    bob.cmd("frames 20")
    boss.shot("ready_two")
    bob.shot("ready_two_phone")
    ready(bob, "Not ready", "kitboss")
    boss.still("the ready list")
    set_p(table, {"min_seats": 1}, 3)
    boss.cmd("frames 5", 'click Button "Start"')
    srv.wait(log + "began kitboss$")
    assert state(table, "kit/table")["ready"] == [], "ready cleared by a start"
    boss.cmd("frames 20")
    bob.cmd("frames 20")
    boss.shot("ready_play")
    bob.shot("ready_watch_phone")
    srv.mark()
    boss.cmd('click Button "New game"')
    srv.wait(log + "ended stopped")
    srv.none("began ")
    # (an agent sees the buttons and presses them, and is told that it watches)
    agent_join()
    a = play([{"press": table, "row": 1}, {"wait": 0.5}])
    assert '"Not ready"' in a and '"Start"' in a and "Ready (1 of 3): " in a, a
    boss.cmd("frames 5", 'click Button "Ready"', "frames 10", 'click Button "Start"')
    srv.wait(log + r"began .*, .*")
    call("try_input", {"id": table, "input": "stop"})
    boss.cmd("frames 5", 'click Button "Ready"', "frames 10", 'click Button "Start"')
    srv.mark()
    srv.wait(log + "began kitboss$")
    a = play([{"wait": 0.5}])
    assert "You are watching this game" in a, a
    call("play_leave")
    # (the game's own ready buttons: Kit's New game stays)
    set_p(table, {"ready_buttons": False}, 3)
    srv.mark()
    boss.cmd("frames 20", 'click Button "New game"')
    srv.wait(log + "ended stopped")
    ok("who is ready: a button each, the names, Start by the ready alone; the others watch; asked again after")
    # (start's own list of who is to play)
    call("try_input", {"id": table, "input": "stop"})
    set_p(table, {"ready": False, "min_seats": 2, "new_game": False}, 3)
    by = {s["name"]: s["by"] for s in until(lambda: [s for s in [state(table, "kit/table")["seats"]] if len(s) == 2],
        "two watching")[0]}
    srv.mark()
    call("try_input", {"id": table, "input": "start", "value": [by["kitbob"], "player:99999"]})
    srv.wait(log + "start: player:99999 +is no player's by")
    srv.wait(log + "start: 1 of those listed here, 2 needed")
    set_p(table, {"min_seats": 1}, 3)
    call("try_input", {"id": table, "input": "start", "value": [by["kitbob"]]})
    srv.wait(log + "began kitbob$")
    call("try_input", {"id": table, "input": "stop"})
    srv.mark()
    call("try_input", {"id": table, "input": "start", "value": 7})
    srv.wait(log + "began kitboss, kitbob$")
    for v in {}, [], [3, "red"]: # (no by in it)
        call("try_input", {"id": table, "input": "stop"})
        srv.mark()
        call("try_input", {"id": table, "input": "start", "value": v})
        if v: # (an empty one is what a start without a value carries)
            srv.wait(log + "start: its value is no list of bys")
        srv.wait(log + "began kitboss, kitbob$")
    ok("start with a list seats those alone, else everybody; a wrong by and too few said")
    # (the dots; none by the setting, what is under a drag marked all the same)
    boss.fit()
    bob.fit()
    def near(l, spot, color, r=26, flip=False, tol=24):
        """How many pixels of a colour round a cell's middle"""
        im = Image.open(l.shot("near")).convert("RGB")
        x, y = l.px(spot, flip)
        return sum(1 for u in range(max(0, x - r), min(im.width, x + r)) for v in range(max(0, y - r), min(im.height, y + r))
            if max(abs(a - b) for a, b in zip(im.getpixel((u, v)), color)) < tol)
    GOOD, PICK = (0x48, 0xb0, 0x70), (0xf4, 0xd0, 0x60)
    boss.tap("2,2")
    until(lambda: near(boss, "2,3", GOOD) > 20, "a dot")
    boss.shot("dots")
    set_p(table, {"dots": False}, 1)
    until(lambda: near(boss, "2,3", GOOD) == 0, "no dot with dots off")
    assert near(boss, "2,2", PICK, r=40, tol=30) > 20, "the piece no more picked"
    boss.shot("dots_off")
    boss.mark()
    boss.drag("2,2", "2,3", hold="dots_off_drag")
    im = Image.open(out + "/dots_off_drag.png").convert("RGB")
    x, y = boss.px("2,3")
    n_ = sum(1 for u in range(x - 40, x + 40) for v in range(y - 40, y + 40) if im.getpixel((u, v))[2] < 140 and
        max(abs(a - b) for a, b in zip(im.getpixel((u, v)), PICK)) < 30)
    assert n_ > 20, "the cell under a drag not marked"
    boss.wait(r"spy pieces .*P2,3\|\?2,2")
    ok("dots off: none, the cell under a drag marked")
    # (a tap beside: nothing, by the setting off; on: that and the tint, no drag)
    srv.mark()
    beside = (-6.2, 0.5) # (a wide screen has its room at the sides)
    def tint(l, name):
        im = Image.open(l.shot(name)).convert("RGB")
        return im.getpixel(l.px(beside))
    plain = tint(boss, "beside_off")
    boss.tap(beside)
    boss.shot("near") # (its taps done: cmd only queues)
    assert "?2,2" in state(table, "kit/board")["pieces"], "confirmed with confirm_beside off"
    set_p(table, {"confirm_beside": True}, 1)
    boss.cmd("frames 10")
    tinted = until(lambda: (lambda c: max(abs(a - b) for a, b in zip(c, plain)) > 12 and c)(tint(boss, "beside_on")), "the tint")
    print("    beside the board:", plain, tinted)
    boss.drag(list(boss.px(beside)), [boss.px(beside)[0] + 90, boss.px(beside)[1]])
    boss.shot("near") # (its taps done: cmd only queues)
    assert "?2,2" in state(table, "kit/board")["pieces"], "confirmed by a drag"
    boss.tap((0, 0)) # (where four empty cells meet: no tint there)
    boss.shot("near")
    assert "?2,2" in state(table, "kit/board")["pieces"], "confirmed by a tap where cells meet"
    boss.tap("5,2", beside) # (another picked: let go)
    boss.shot("near")
    assert "?2,2" in state(table, "kit/board")["pieces"], "confirmed by the tap that let another go"
    boss.tap(beside)
    srv.wait("local/steps %d: moved to 2,3" % table)
    until(lambda: max(abs(a - b) for a, b in zip(tint(boss, "beside_done"), plain)) < 6, "the tint gone")
    boss.still("confirmed beside")
    # (by a finger; a pan is none, nor the tap on a button)
    bob.tap("7,7", "7,6", flip=True)
    until(lambda: "?7,7" in state(table, "kit/board")["pieces"], "kitbob's laid")
    bob.shot("beside_phone")
    below = (0.5, -5.6)
    p = list(bob.px(below))
    bob.drag(p, [p[0] + 90, p[1] + 40])
    bob.shot("near") # (its taps done: cmd only queues)
    assert "?7,7" in state(table, "kit/board")["pieces"], "confirmed by a pan"
    bob.tap((0, 0))
    bob.shot("near")
    assert "?7,7" in state(table, "kit/board")["pieces"], "confirmed by a finger where cells meet"
    bob.tap("5,7", flip=True)
    bob.tap(below)
    bob.shot("near")
    assert "?7,7" in state(table, "kit/board")["pieces"], "confirmed by the finger that let another go"
    bob.tap(below)
    srv.wait("local/steps %d: moved to 7,6" % table)
    ok("a tap beside the board confirms, by mouse and finger; not off, not by a drag")
    # (the own clock: its ring at the tick empties, to its player alone)
    set_p(table, {"confirm_after": 48, "confirm_beside": False}, 1) # (the server's clock runs 8 times as fast)
    srv.wait(log + "round 2")
    srv.mark()
    boss.tap("4,2", "4,3")
    boss.wait(r"spy pieces .*P4,3\|\?4,2")
    def ring(l):
        return near(l, "4,3", (0x30, 0x34, 0x3c), 14 if l.touch else 70, l.touch, 12)
    boss.shot("clock_full")
    a = until(lambda: (lambda n: n > 5 and n)(ring(boss)), "the clock's ring, begun to empty")
    assert ring(bob) == 0, "another's clock shown"
    n_ = [a]
    while not srv.text().count("moved to 4,3"):
        n_.append(ring(boss))
        boss.shot("clock_%d" % min(len(n_), 6))
    print("    the ring's dark part as it empties:", n_)
    n_ = [q for q in n_ if q] # (the last picture may be after its end)
    assert n_ == sorted(n_) and n_[-1] > a + 150, "the ring does not empty"
    boss.still("the clock is up")
    until(lambda: ring(boss) == 0, "the ring gone")
    # (none drawn but at its steps as it runs)
    set_p(table, {"confirm_after": 80}, 1)
    call("try_input", {"id": table, "input": "stop"})
    call("try_input", {"id": table, "input": "start"})
    boss.tap("4,2", "4,3")
    boss.wait(r"spy pieces .*P4,3\|\?4,2")
    boss.cmd("frames 40")
    boss.mark()
    boss.cmd("wait_log_absent 1000 never said")
    n_ = int(boss.wait(r"not seen in 1000 ms, (\d+) frames drawn")[1])
    print("    frames in a second of the clock:", n_)
    assert n_ <= 2, n_ # (a step of its 60 is 1.3 s)
    boss.tap("4,3") # (confirmed)
    boss.still("confirmed before its time")
    ok("confirm_after's clock at the tick: empties, to its player alone, no frames after")
    # (taking back: the arrow over a tall piece)
    call("try_input", {"id": table, "input": "stop"})
    set_p(table, {"confirm": False, "confirm_after": 0, "take_back": True}, 1)
    srv.mark()
    call("try_input", {"id": table, "input": "start"})
    srv.wait("kit/table %d: began" % table) # (its reset before the move)
    call("try_input", {"id": table, "input": "move", "value": {"piece": "5,2", "to": "5,3"}, "as": "kitboss"})
    has("a pawn out of the way", "P5,3")
    boss.cmd("frames 30")
    a = near(boss, "5,3", (0x4a, 0x55, 0x68), 40, tol=12)
    boss.shot("arrow_low")
    call("try_input", {"id": table, "input": "stop"})
    set_p(table, {"setup": "rnbqkbnr/pppppppp/8/8/8/8/PPPP1PPP/RNBQKBNR"}, 1)
    srv.mark()
    call("try_input", {"id": table, "input": "start"})
    srv.wait("kit/table %d: began" % table) # (its reset before the move)
    call("try_input", {"id": table, "input": "move", "value": {"piece": "5,1", "to": "5,2"}, "as": "kitboss"})
    has("the king moved", "K5,2")
    boss.cmd("frames 30")
    b = near(boss, "5,2", (0x4a, 0x55, 0x68), 60, tol=12)
    boss.shot("arrow_tall")
    print("    the arrow's pixels on a pawn, on the king:", a, b)
    assert b > 0.8 * a > 20, "the arrow in the piece"
    ok("a take back's arrow lies over the piece it is for")
    # (a hex board of light cells, a tap beside it)
    call("stop")
    call("delete", {"id": table})
    table = placed("kit/part", {"size": [9.8, 0.3, 9], "color": "#d8c8a0"}, pos=AT)
    add(table, "kit/board", {"grid": "hex", "setup": "1p1p1/p4p/7/8/9/8/7/P4P/1P1P1", "squares": "#f4ead0", "who": "owner",
        "turn_ends": "done", "confirm": True, "confirm_beside": True, "confirm_after": 80})
    army(table)
    add(table, "local/spy")
    add(table, "kit/table", {"mode": "all", "max_seats": 2, "settle": 0.1, "follow": "none"})
    add(table, "local/steps")
    set_p(ctl, {"frame": table})
    srv.mark()
    call("start")
    call("try_input", {"id": table, "input": "start"})
    srv.wait("kit/table %d: began" % table)
    boss.cmd("frames 40")
    bob.cmd("frames 40")
    # (their seats as Play told them come, either way)
    seats = {q["name"]: q["seat"] for q in state(table, "kit/table")["seats"]}
    for n_, (l, name) in enumerate(((boss, "kitboss"), (bob, "kitbob")), 1):
        side = seats[name]
        to = side == 1 and "2,3" or "2,7"
        p = [q for q in entity_pieces(boss) if q.startswith("1,2" if side == 1 else "1,8")][0]
        call("try_input", {"id": table, "input": "move", "value": {"piece": p, "to": to},
            "as": name})
        until(lambda: re.search(re.escape(to) + r"[^;]*\|\?", state(table, "kit/board")["pieces"]), "laid")
        l.cmd("frames 30")
        l.shot("hex" + "_phone" * l.touch)
        l.cmd(*(["tap 206 60", "frames 5"] if l.touch else
            ["mouse_pos 60 300", "frames 2", "mouse_down left", "frames 2", "mouse_up left", "frames 5"]))
        srv.wait("local/steps %d: moved to %s" % (table, to))
    ok("a hex board: a tap beside it, by mouse and finger")
    save_ids()
else:
    # ---- 6. Hidden faces: never told
    boss = join("kitboss", "1280x800")
    rpc("tools/call", {"name": "stop", "arguments": {}}) # (ended already, with PARTS=c)
    begin()
    table = placed("kit/part", {"size": [9.4, 0.3, 4.4], "color": "#2f5a44"}, pos=AT)
    add(table, "kit/board", {"columns": 7, "rows": 3, "squares": "#3a6e54", "who": "everyone"})
    add(table, "local/spy")
    card = placed("kit/part", {"size": [0.7, 0.06, 0.9], "color": "#f4f0e4"}, pos=[0, 45, 0], parent=table)
    add(card, "kit/piece", {"key": "c", "faces": "ace two three four five six"})
    pile = placed("kit/spot", {"lay": "pile", "seen": "nobody", "holds": "c"}, pos=[4.1, TOP, 0],
        parent=table, name="pile")
    add(table, "kit/table", {"max_seats": 2, "follow": "none"})
    set_p(ctl, {"frame": table})
    boss.mark()
    srv.mark()
    call("start")
    boss.wait("spy pieces 1cpile;2cpile;3cpile;4cpile;5cpile;6cpile$")
    st = state(table, "kit/board")
    assert st["faces"] == "(secret)" and st["mine"] == "(secret)" and "|f" not in st["pieces"], st
    call("try_input", {"id": table, "input": "move", "value": {"piece": "pile", "to": "4,2"}})
    boss.wait(r"spy pieces .*6c4,2\|f[1-6]$")
    assert not re.search(r"spy (faces|mine) .*=", boss.text()), "a hidden face told"
    f = {re.search(r"6c4,2\|f(\d)", boss.text())[1]}
    boss.still("the cards")
    boss.shot("cards")
    call("try_input", {"id": table, "input": "flip", "value": "4,2"})
    boss.wait(r"spy pieces .*6c4,2\|d$")
    ok("a pile's faces told to no client nor agent; the one drawn onto the board (%s) told, face down not" % f.pop())
    # ---- 7. A board for each seat, as the whole game: one's own large
    def boards(at, s, size, color, **p):
        """Three seats' boards of 4 x 4, a supply of tiles in the middle"""
        b = placed("kit/part", {"size": size, "color": color}, pos=[at[0], at[1] - size[1] / 2, at[2]])
        add(b, "kit/board", dict({"columns": 4, "rows": 4, "cell": s, "each_seat": True,
            "squares": "#efe6cc #cdb98a", "landing": "refuse"}, **p))
        ops = []
        def part(parent, pos, **p):
            ops.append(("place", {"type": "kit/part", "params": p, "pos": pos, "parent": parent}))
            return {"id_of": len(ops) - 1}
        for key, c in ("r", "#b8402c"), ("g", "#3c8c50"), ("y", "#e0b030"):
            i = part(b, [0, 45, 0], size=[0.86 * s, 0.16 * s, 0.86 * s], color=c)
            part(i, [0, 45 + 0.08 * s, 0], shape="sphere", size=[0.4 * s, 0.16 * s, 0.4 * s], color="#f4f0e4")
            ops += [("add_component", {"id": i, "type": "kit/piece"}),
                ("set_param", {"id": i, "comp": 1, "params": {"key": key, "does": "rotate"}}),
                ("place", {"type": "kit/spot", "params": {"lay": "pile", "holds": key + "*9"}, "parent": b,
                    "pos": [at[0] + "rgy".index(key) * 1.3 * s - 1.3 * s, at[1], at[2]]})]
            ops.append(("rename", {"id": {"id_of": len(ops) - 1}, "name": "pool " + key}))
        batch(ops)
        add(b, "local/spy")
        return b
    call("stop")
    set_p(ctl, {"frame": 0})
    call("delete", {"id": table})
    table = boards([0, TOP, 0], 1, [16, 0.3, 16], "#3a5a4a", who="everyone")
    add(table, "kit/table", {"max_seats": 3, "follow": "none"})
    set_p(ctl, {"frame": table})
    bob = join("kitcat", "412x915", BUILDAT_TOUCH="1")
    call("start")
    agent_join()
    call("try_input", {"id": table, "input": "start"})
    names = [x.strip() for x in srv.wait(r"kit/table %d: began (.*)" % table)[1].split(",")]
    assert len(names) == 3, names
    mine = [i + 1 for i, x in enumerate(names) if x not in ("kitboss", "kitcat")][0]
    boss.mark()
    # The agent's own moves by its picture: a yellow tile (only the pool has any
    # yet) dragged to the middle of the board drawn largest, its own; a red one
    # tapped, then a place there
    def look(name, w=640, h=480):
        im = call("play_input", {"steps": [{"picture": True, "width": w, "height": h}]})[1][0]
        im.save("%s/%s.png" % (out, name))
        return im
    def middle(im, f):
        l = [(x, y) for y in range(im.height) for x in range(im.width) if f(*im.getpixel((x, y)))]
        assert len(l) > 20, len(l)
        return [sorted(q[i] for q in l)[len(l) // 2] for i in (0, 1)]
    im = look("agent_each")
    board = middle(im, lambda r, g, b: r > 180 and g > 160 and b > 120 and r - b < 90)
    yellow = middle(im, lambda r, g, b: r > 180 and g > 130 and b < 90)
    red = middle(im, lambda r, g, b: r > 140 and g < 90 and b < 80)
    call("play_input", {"steps": [{"drag": yellow + [board[0] - 20, board[1] - 20], "seconds": 0.5}, {"wait": 0.5}]})
    def on_own(key):
        return [k for k, v in entity_pieces(boss).items() if v == key and re.match(r"\d,\d %d$" % mine, k)]
    y = until(lambda: on_own("y"), "the agent's drag onto its board")
    call("play_input", {"steps": [{"tap": red}, {"wait": 0.3}, {"tap": [board[0] + 30, board[1] + 30]},
        {"wait": 0.5}]})
    r = until(lambda: on_own("r"), "the agent's taps onto its board")
    look("agent_each")
    call("try_input", {"id": table, "input": "move", "value": {"piece": "pool g", "to": "4,4 1"}})
    has("a tile on the first board", "g4,4 1")
    a = play([{"try_input": {"id": table, "input": "take", "value": "4,4 1"}}, {"wait": 0.5}])
    assert "'s" in a and "That piece is" in a, a
    has("still there", "g4,4 1")
    call("try_input", {"id": table, "input": "take", "value": "4,4 1"})
    has("taken by the app", "-4,4 1")
    ok("an agent playing, seat %d: a drag to %s, two taps to %s" % (mine, y[0], r[0]))
    call("play_leave")
    for piece, to in (("pool r", "2,2 1"), ("pool g", "3,2 1"), ("pool y", "2,3 2"), ("pool r", "4,4 2"),
            ("pool g", "1,1 2")):
        call("try_input", {"id": table, "input": "move", "value": {"piece": piece, "to": to}})
    has("tiles from the supplies", "r2,2 1", "g3,2 1", "y2,3 2", "g1,1 2")
    boss.cmd("frames 40")
    bob.cmd("frames 40")
    boss.shot("each")
    bob.shot("each_phone")
    boss.still("each seat's board")
    ok("a board for each seat, laid out by the screen's shape")
    # ([KIT_BOARD_HEX_FLAT] the same with flat tops; then one hexagon for all, set up
    # by columns, moved on by mouse and touch)
    set_p(table, {"grid": "hex_flat"}, 1)
    boss.cmd("frames 40")
    bob.cmd("frames 40")
    boss.shot("flat_each")
    bob.shot("flat_each_phone")
    call("stop")
    call("delete", {"id": table})
    table = placed("kit/part", {"size": [7, 0.3, 7], "color": "#3a5a4a"}, pos=AT)
    add(table, "kit/board", {"grid": "hex_flat", "setup": "rr./..../.r.../..../..r", "squares": "#efe6cc #cdb98a"})
    man = placed("kit/part", {"size": [0.3, 0.16, 0.6], "color": "#b8402c"}, pos=[0, 45, 0], parent=table)
    add(man, "kit/piece", {"key": "r", "does": "rotate"})
    add(table, "local/spy")
    set_p(ctl, {"frame": table})
    for l in boss, bob:
        l.mark()
    call("start")
    has("set up by columns, each from its far end", "r1,3", "r1,2", "r3,4", "r5,1")
    def hexes(*names):
        for x, y in names:
            yield (x - 3) * 0.8660254, y - (3 - abs(x - 3) / 2)
    for l, a, b in (boss, (1, 3), (2, 1)), (bob, (5, 1), (4, 4)):
        l.wait("kit: framed entity %d" % table)
        l.fit()
        a, b = hexes(a, b)
        l.tap(a)
        l.shot("flat_lit" + "_phone" * l.touch)
        l.tap(b)
    has("moved by taps", "r2,1", "r4,4", "-1,3", "-5,1")
    boss.drag(*hexes((2, 1), (3, 1)))
    boss.tap(*hexes((3, 1), (3, 1)))
    boss.wait(r"spy pieces .*3,1\|t60")
    boss.shot("flat")
    bob.shot("flat_phone")
    boss.still("flat hexes")
    ok("hexes with a flat top: set up by columns, taps, a drag, a turn of a sixth")
    # ---- 7b. Everyone at once, hidden: one tap a move, marks, labels, names
    call("stop")
    call("put_type", {"name": "bad", "source": "return {version = 1, component = true, params = {n = {default = 1}}}"},
        error=True)
    call("delete", {"id": table})
    put("words", WORDS)
    table = placed("kit/part", {"size": [9, 0.3, 5], "color": "#3a5a4a"}, pos=AT)
    add(table, "kit/board", {"columns": 3, "rows": 3, "each_seat": True, "hide_moves": True, "turn_ends": "done",
        "squares": "#506878"})
    man = placed("kit/part", {"size": [0.6, 0.2, 0.6], "color": "#e8e4d8"}, pos=[0, 45, 0], parent=table)
    add(man, "kit/piece", {"key": "m", "does": "rotate"})
    placed("kit/spot", {"lay": "one", "seat": "each"}, pos=[-2.2, TOP, 0], parent=table, name="next")
    add(table, "local/spy")
    add(table, "local/words")
    add(table, "kit/table", {"max_seats": 3, "bots": True, "settle": 0.1})
    text = placed("kit/ui_text", {"text": "First: {value:name}"}, pos=AT)
    call("link", {"id": table, "comp": 3, "output": "first", "to": text, "input": "value"})
    set_p(ctl, {"frame": 0}) # (framed by the link alone)
    call("link", {"id": table, "comp": 4, "output": "frame", "to": ctl, "input": "frame"})
    bot = int(re.search(r"kit/bot as (\d+)", call("place_prefab", {"prefab": "kit/bot", "pos": [0, 36, 0]})[0])[1])
    set_p(bot + 1, {"name": "Robo", "own_look": False}, 1)
    boss.mark()
    srv.mark()
    call("start")
    boss.wait("kit: framed entity %d" % table)
    call("try_input", {"id": table, "input": "start"})
    names = [x.strip() for x in srv.wait(r"kit/table %d: began (.*)" % table)[1].split(",")]
    B, C = names.index("kitboss") + 1, names.index("kitcat") + 1
    srv.wait("local/words %d: state gaps: its number keys have gaps" % table)
    boss.wait('shown: "First: %s"' % re.sub(r" \d+$", "", names[0]))
    call("try_input", {"id": text, "input": "value", "value": "player:99999"})
    boss.wait('shown: "First: somebody"')
    has("a piece for each", "mnext %d" % B, "mnext %d" % C)
    def one_tap(l, tap=True):
        """Where the spot lit for the piece picked by itself is, tapped"""
        def lit():
            im = Image.open(l.shot("words_lit" + "_phone" * l.touch)).convert("RGB")
            return [(x, y) for y in range(0, im.height, 2) for x in range(0, im.width, 2)
                if max(abs(a - b) for a, b in zip(im.getpixel((x, y)), (0x48, 0xb0, 0x70))) < 16]
        # (the view at rest: twice at one place)
        p, was = until(lit, "a lit spot"), None
        while p != was:
            p, was = until(lit, "a lit spot"), p
        p = p[len(p) // 2]
        return at(l, p) if tap else p
    def at(l, p):
        l.cmd(("tap %d %d" if l.touch else "mouse_pos %d %d") % p, "frames 4",
            *([] if l.touch else ["mouse_down left", "frames 2", "mouse_up left"]), "sync 10000")
        return p
    boss.wait("spy lit .*")
    call("try_input", {"id": table, "input": "rotate", "value": "next %d" % B, "as": "kitboss"})
    boss.wait(r"spy view .*mnext %d\|t90" % B)
    bob.none(r"spy .*\|t90")
    boss.still("a bot with no look of its own")
    one_tap(boss)
    boss.wait(r"spy view .*m2,2 %d" % B)
    srv.wait("local/words %d: moved %d" % (table, B))
    has("not shown to all", "mnext %d" % B, "-2,2 %d" % B)
    bob.none(r"spy .*m2,2 %d" % B)
    boss.shot("words_hidden")
    bob.shot("words_hidden_phone")
    one_tap(bob)
    has("shown as all are done", "m2,2 %d" % B, "m2,2 %d" % C, l=bob)
    st = state(table, "kit/board")
    assert "2,2 %d|t90|m#e040e0" % B in st["pieces"] and st["marks"] == {"1,1 1": "#40e0e0"} and \
        st["labels"] == {str(i + 1): "7 points" for i in range(len(names))}, st
    for l in boss, bob:
        im = Image.open(until(lambda: l.shot("words_%s" % ("phone" if l.touch else "end")), "")).convert("RGB")
        lit = [sum(1 for q in im.getdata() if max(abs(a - b) for a, b in zip(q, c)) < 40)
            for c in ((0xe0, 0x40, 0xe0), (0x40, 0xe0, 0xe0))]
        assert min(lit) > 30, ("the marks' pixels", lit)
    call("try_input", {"id": table, "input": "stop"})
    call("try_input", {"id": table, "input": "start"})
    until(lambda: not any(state(table, "kit/board")[k] for k in ("marks", "labels")), "no marks in a new game")
    ok("all at once, each move by one tap and hidden till all are done; marks, labels, a name, the frame")
    # ---- 7c. One who is done changes their mind while others are not
    call("stop")
    face = placed("kit/part", {"size": [0.5, 0.1, 0.7], "color": "#f4f0e8"}, pos=[0, 45, 0], parent=table)
    add(face, "kit/piece", {"key": "f", "faces": "A K"})
    placed("kit/spot", {"seen": "nobody"}, pos=[0, TOP, 2.2], parent=table, name="bag")
    def anew(**p):
        global B, C
        set_p(table, p, 1)
        for l in srv, boss, bob:
            l.mark()
        call("start")
        boss.wait("kit: framed entity %d" % table)
        call("try_input", {"id": table, "input": "start"})
        names = [x.strip() for x in srv.wait(r"kit/table %d: began (.*)" % table)[1].split(",")]
        B, C = names.index("kitboss") + 1, names.index("kitcat") + 1
        has("a piece for each", "mnext %d" % B, "mnext %d" % C)
        for l in srv, boss, bob:
            l.mark()
    def says(l, rx):
        l.wait(rx)
        l.mark()
    def refused(why):
        until(lambda: why in call("get_events")[0], "refused: " + why)
    said, back = "local/words %d: moved " % table, "local/words %d: back 2,2 %%d to next %%d" % table
    anew(take_back=True)
    for l, i in (boss, B), (bob, C):
        p = one_tap(l)
        says(srv, said + str(i))
        l.wait(r"spy view .*m2,2 %d" % i)
        l.shot("undo" + "_phone" * l.touch)
        l.mark()
        at(l, p)
        says(srv, back % (i, i))
        l.wait(r"spy view .*mnext %d" % i)
        (bob if l is boss else boss).none(r"spy .*m2,2 %d" % i)
    one_tap(boss)
    says(srv, said + str(B))
    one_tap(bob)
    srv.wait("began|round 2")
    has("all are done", "m2,2 %d" % B, "m2,2 %d" % C)
    call("try_input", {"id": table, "input": "take_back", "as": "kitboss"})
    refused("It is too late to take it back")
    call("try_input", {"id": table, "input": "bag"})
    srv.mark()
    call("try_input", {"id": table, "input": "move", "value": {"piece": "bag", "to": "1,1 %d" % B}, "as": "kitboss"})
    says(srv, said + str(B))
    call("try_input", {"id": table, "input": "take_back", "as": "kitboss"})
    refused("What has been seen cannot be taken back")
    # (with confirm: it lies where it was put, to be confirmed anew)
    call("stop")
    anew(confirm=True)
    p = one_tap(boss)
    boss.wait(r"spy view .*m2,2 %d\|\?" % B)
    boss.shot("undo_laid")
    srv.none(said + str(B))
    at(boss, p)
    says(srv, said + str(B))
    boss.shot("undo_confirmed")
    at(boss, p)
    says(srv, back % (B, B))
    boss.shot("undo_back")
    boss.still("one taken back")
    srv.none(said + str(B))
    at(boss, p)
    says(srv, said + str(B))
    p = one_tap(bob)
    at(bob, p)
    has("all are done", "m2,2 %d" % B, "m2,2 %d" % C)
    ok("a tap on it takes a move back while others are not done, with confirm too; not later, nor a face seen")
    # (confirm_after: by itself, so long after one's own last change; on_timeout)
    call("stop")
    anew(confirm=True, confirm_after=8) # (the server's clock runs 8 times as fast)
    for i in range(8):
        call("try_input", {"id": table, "input": "move", "value": {"piece": "next %d" % B, "to": "2,2 %d" % B},
            "as": "kitboss"})
        time.sleep(0.2)
    srv.none(said + str(B))
    says(srv, said + str(B))
    call("stop")
    set_p(table, {"time_limit": 8}, 4)
    anew(confirm=True, confirm_after=0, on_timeout="laid")
    call("try_input", {"id": table, "input": "move", "value": {"piece": "next %d" % B, "to": "2,2 %d" % B},
        "as": "kitboss"})
    boss.wait(r"spy view .*m2,2 %d\|\?" % B)
    srv.wait(said + str(B))
    srv.wait(r"kit/table %d: round 2" % table)
    has("none made for one with nothing laid", "m2,2 %d" % B, "-2,2 %d" % C, "mnext %d" % C)
    # ([KIT_TABLE_AWAY] a seat skipped: what it laid goes back)
    call("stop")
    set_p(table, {"time_limit": 0}, 4)
    anew(confirm=True)
    call("try_input", {"id": table, "input": "move", "value": {"piece": "next %d" % B, "to": "2,2 %d" % B},
        "as": "kitboss"})
    boss.wait(r"spy view .*m2,2 %d\|\?" % B)
    boss.mark()
    for by in set(re.findall(r"player:\d+", call("get_state", {"ids": [table]})[0])):
        call("try_input", {"id": table, "input": "skipped", "value": by})
    boss.wait(r"spy view .*mnext %d" % B)
    ok("what a skipped seat laid goes back")
    call("stop")
    # ([KIT_BOARD_DRAG_ONLY] a drag from an empty cell moves the one piece; its ghost)
    set_p(table, {"time_limit": 0}, 4)
    anew(confirm=False, on_timeout="random")
    for l, i in (boss, B), (bob, C):
        x, y = one_tap(l, False)
        w = 60 if l.touch else 110
        l.drag([x - w, y], [x, y], hold="ghost" + "_phone" * l.touch)
        says(srv, said + str(i))
    boss.still("a drag's ghost gone")
    ok("a drag that begins on an empty cell moves the only piece")
    ok("confirmed by itself after one's own last change; at the limit what is laid, no random move")
    # ---- 7d. The rules hear of a piece laid and not confirmed; what they show of it
    # its player alone sees, till it is back or confirmed
    call("stop")
    call("delete", {"id": table})
    put("lines", LINES, LINES_CLIENT)
    table = placed("kit/part", {"size": [9, 0.3, 5], "color": "#3a5a4a"}, pos=AT)
    add(table, "kit/board", {"grid": "hex_flat", "setup": "3/4/5/4/3", "each_seat": True, "hide_moves": True,
        "cell": 0.8, "turn_ends": "done", "confirm": True, "take_back": True, "squares": "#506878"})
    for key, col in ("t", "#e8d060"), ("p", "#c0c4c8"):
        man = placed("kit/part", {"size": [0.5, 0.2, 0.5], "color": col}, pos=[0, 45, 0], parent=table)
        add(man, "kit/piece", {"key": key})
    placed("kit/spot", {"lay": "one", "seat": "each"}, pos=[-2.6, TOP, 0], parent=table, name="next")
    add(table, "local/spy")
    add(table, "local/lines")
    add(table, "kit/table", {"max_seats": 2, "settle": 0.1})
    set_p(ctl, {"frame": table})
    for l in srv, boss, bob:
        l.mark()
    call("start")
    boss.wait("kit: framed entity %d" % table)
    call("try_input", {"id": table, "input": "start"})
    names = [x.strip() for x in srv.wait(r"kit/table %d: began (.*)" % table)[1].split(",")]
    B, C = names.index("kitboss") + 1, names.index("kitcat") + 1
    has("a tile for each", "tnext %d" % B, "tnext %d" % C)
    said = "local/lines %d: " % table
    def near(q, c, d):
        return max(abs(a - b) for a, b in zip(q, c)) < d
    PREVIEW = (0xe0, 0x40, 0xe0), (0x40, 0xe0, 0xe0)
    def seen(l, name):
        """How much of the preview's two colours this client draws"""
        im = Image.open(l.shot(name + "_phone" * l.touch)).convert("RGB")
        n = [sum(1 for q in im.getdata() if near(q, c, 40)) for c in PREVIEW]
        return n
    def lay(as_, piece, to):
        call("try_input", {"id": table, "input": "move", "value": {"piece": piece, "to": to}, "as": as_})
    lay("kitboss", "next %d" % B, "3,3 %d" % B)
    says(srv, said + r"laid next %d to 3,3 %d, laid 3,3 %d cells 5" % (B, B, B))
    boss.wait("mine t next %d to 3,3 %d, 5" % (B, B))
    boss.wait("kit: sound kit/click")
    boss.none("kit: sound kit/pickup") # (to "": nobody's)
    until(lambda: min(seen(boss, "laid")) > 30, "the preview drawn")
    srv.none("moved|unlaid")
    boss.mark()
    lay("kitboss", "3,3 %d" % B, "2,1 %d" % B)
    says(srv, said + r"laid next %d to 2,1 %d, laid 2,1 %d cells 4" % (B, B, B))
    boss.wait("mine t next %d to 2,1 %d, 4" % (B, B))
    lay("kitboss", "2,1 %d" % B, "next %d" % B)
    says(srv, said + r"unlaid 2,1 %d to next %d, laid nil cells 0" % (B, B))
    boss.wait("mine nil nil to nil")
    until(lambda: max(seen(boss, "laid_back")) == 0, "the preview gone")
    boss.still("a preview gone")
    lay("kitboss", "next %d" % B, "3,3 %d" % B)
    srv.wait(said + "laid")
    call("try_input", {"id": table, "input": "confirm", "as": "kitboss"})
    says(srv, said + r"moved next %d to 3,3 %d, laid nil cells 0" % (B, B))
    until(lambda: max(seen(boss, "laid_confirmed")) == 0, "the preview gone with the confirm")
    call("try_input", {"id": table, "input": "take_back", "as": "kitboss"})
    says(srv, r"(?s)%smoved_back 3,3 %d to next %d.*%slaid next %d to 3,3 %d" % (said, B, B, said, B, B))
    until(lambda: min(seen(boss, "laid")) > 30, "the preview once more")
    # (nothing of it all reached the other)
    assert max(seen(bob, "laid_other")) == 0, "the other sees a preview"
    bob.none(r"kit: sound kit/|mine t|spy \w+ .*t(3,3|2,1) %d" % B)
    # (by hand, seen flat from above: from the spot of one's own, then on from where it lies)
    set_p(ctl, {"ortho": True, "angle": 90})
    lay("kitboss", "3,3 %d" % B, "next %d" % B)
    srv.wait(said + "unlaid")
    def blob(l, c, d):
        """The middle of the largest patch of a colour"""
        im = Image.open(l.shot("blob")).convert("RGB")
        px = [(x, y) for y in range(0, im.height, 2) for x in range(0, im.width, 2) if near(im.getpixel((x, y)), c, d)]
        n = {}
        for x, y in px:
            n[x // 24, y // 24] = n.get((x // 24, y // 24), 0) + 1
        k = max(n, key=n.get)
        q = [(x, y) for x, y in px if abs(x - 24 * k[0] - 12) < 36 and abs(y - 24 * k[1] - 12) < 36]
        return [sum(p[i] for p in q) // len(q) for i in (0, 1)]
    for l, i in (boss, B), (bob, C):
        l.cmd("frames 20")
        srv.mark()
        l.drag(blob(l, (0xe8, 0xd0, 0x60), 40), blob(l, (0x48, 0xb0, 0x70), 16), hold="lay_ghost" + "_phone" * l.touch)
        a = srv.wait(said + r"laid next %d to (\S+) %d," % (i, i))[1]
        l.cmd("frames 20")
        at_ = blob(l, (0xe8, 0xd0, 0x60), 40)
        srv.mark()
        l.drag(at_, [at_[0], at_[1] + (90 if l.touch else 110)], hold="laid_ghost" + "_phone" * l.touch)
        srv.wait(said + r"laid next %d to (?!%s )\S+ %d," % (i, a, i))
        l.still("a piece laid")
    ok("a piece laid, laid elsewhere, back, confirmed: the rules hear, its player alone sees and hears it")
    # (the seat of one gone for good taken: what they laid is back)
    call("stop")
    set_p(table, {"max_seats": 3, "late": "bot"}, 4)
    call("start")
    agent_join()
    srv.mark()
    call("try_input", {"id": table, "input": "start"})
    names = [x.strip() for x in srv.wait(r"kit/table %d: began (.*)" % table)[1].split(",")]
    A = [i + 1 for i, x in enumerate(names) if x not in ("kitboss", "kitcat")][0]
    def agent(input, v=None):
        return play([{"try_input": {"id": table, "input": input, **({"value": v} if v else {})}}, {"wait": 0.3}])
    agent("move", {"piece": "next %d" % A, "to": "3,3 %d" % A})
    srv.wait(said + r"laid next %d to 3,3 %d," % (A, A))
    call("play_leave")
    agent_join()
    srv.wait(r"kit/table %d: late .* seat %d" % (table, A))
    srv.wait(said + r"unlaid 3,3 %d to next %d," % (A, A))
    srv.mark()
    agent("move", {"piece": "next %d" % A, "to": "2,1 %d" % A})
    agent("confirm")
    srv.wait(said + r"moved next %d to 2,1 %d," % (A, A))
    call("play_leave")
    ok("a newcomer in the seat of one gone: the piece laid there is back, the next one theirs")
    # ---- 8. In a room: two at the checkers from their chairs, a third walks by
    call("stop")
    set_p(ctl, {"frame": 0, "camera": "first_person", "body": True})
    call("delete", {"id": table})
    call("delete", {"id": desk})
    placed("kit/spawner", pos=[2.5, 1, -2]) # (in reach of every chair)
    placed("kit/part", {"size": [14, 3, 0.3], "color": "#c8b890"}, pos=[2, 2, 7])
    placed("kit/part", {"size": [14, 0.1, 12], "color": "#8d8578"}, pos=[2, 0.5, 1])
    def furniture(b, at, chairs):
        placed("kit/part", {"size": [0.5, at[1] - 0.6, 0.5], "color": "#5a3820"},
            pos=[at[0], (at[1] + 0.4) / 2, at[2]], parent=b)
        for x, z, yaw in chairs:
            pos = [at[0] + x, 0.75, at[2] + z]
            yield int(re.search(r"placed \S+ (\d+)", batch([("place", {"type": "kit/part", "pos": pos,
                "params": {"size": [0.5, 0.45, 0.5], "color": "#8a5a34"}, "parent": b}),
                ("move", {"id": {"id_of": 0}, "pos": pos, "yaw": yaw}),
                ("add_component", {"id": {"id_of": 0}, "type": "kit/seat"})])).group(1))
    TAB = [0, 1.3, 3]
    put("checkers", RULES)
    table = checkers(TAB, 0.3, {"who": "turn", "turn_ends": "done"})
    add(table, "local/spy")
    add(table, "local/checkers")
    add(table, "kit/table", {"mode": "order", "who": "chairs", "order": "chair", "settle": 0.1,
        "follow": "none"})
    A1, A2 = furniture(table, TAB, ((0, -2, 0), (0, 2, 180)))
    RING = [6, 1.3, 2]
    ring = boards(RING, 0.3, [4.4, 0.1, 4.4], "#4a2c18", who="owner")
    C = list(furniture(ring, RING, ((0, -2.6, 0), (-2.6, 0, 90), (0, 2.6, 180), (2.6, 0, 270))))
    add(ring, "kit/table", {"mode": "all", "who": "chairs", "order": "chair", "follow": "none"})
    boss.mark()
    srv.mark()
    call("start")
    has("the setup in the room", "w1,1")
    boss.cmd("event kit_use %d" % A1)
    srv.wait("kitboss sits down on entity %d" % A1)
    bob.cmd("event kit_use %d" % A2)
    srv.wait("kitcat sits down on entity %d" % A2)
    call("try_input", {"id": table, "input": "start"})
    srv.wait(r"kit/table %d: turn 1 kitboss" % table)
    def cell(l, *spots):
        for s in spots:
            x, y = [int(v) for v in s.split(",")]
            l.cmd("event kit_click_at %g %g %g" % (TAB[0] + (x - 4.5) * 0.3, TAB[1] + 0.05,
                TAB[2] + (y - 4.5) * 0.3), "frames 4")
    for l in boss, bob: # (not the end of one before it)
        l.wait(r"kit: frame blend to entity %d [\s\S]*kit: frame blend done" % table, 20)
    cell(boss, "3,3", "4,4")
    has("a move from the chair", "w4,4", "-3,3")
    cell(bob, "6,6", "5,5")
    has("and across the table", "b5,5", "-6,6")
    boss.shot("chair")
    bob.shot("chair_phone")
    # The ring: each clicks where in the world their own board's cell is to be
    # (at their chair, turned to it), the server names the spot
    srv.mark()
    boss.mark()
    bob.mark()
    for l, who_, i in (boss, "kitboss", 0), (bob, "kitcat", 1):
        l.cmd(*(['tap Button "Exit"'] if l.touch else ["keypress f"]))
        srv.wait("%s rises from entity" % who_)
        l.wait("kit: frame blend done", 20)
        l.mark()
        l.cmd("event kit_use %d" % C[i])
        srv.wait("%s sits down on entity %d" % (who_, C[i]))
        l.wait("kit: frame blend done", 20)
    call("try_input", {"id": ring, "input": "start"})
    srv.wait(r"kit/table %d: began kitboss, kitcat" % ring)
    boss.mark()
    def own(l, yaw, pool, x, y, ring=1.275, size=1):
        right, near = (x - 2.5) * 0.3 * size, (y - 2.5) * 0.3 * size - ring
        a = math.radians(yaw)
        for dx, dz in ((("rgy".index(pool) - 1) * 0.39, 0),
                (right * math.cos(a) + near * math.sin(a), near * math.cos(a) - right * math.sin(a))):
            l.cmd("event kit_click_at %g %g %g" % (RING[0] + dx, RING[1] + 0.05, RING[2] + dz), "frames 4")
    for x, y, pool in (1, 1, "r"), (3, 2, "g"):
        own(boss, 0, pool, x, y)
        own(bob, 90, pool, x, y)
        has("a tile where each one's board is", *("%s%d,%d %d" % (pool, x, y, q) for q in (1, 2)))
    boss.shot("ring_chair")
    # (on the tall phone their own board alone framed)
    bob.wait("kit: frame box eased to entity %d" % ring)
    bob.shot("ring_chair_phone")
    at = []
    for x in (1, 4):
        bob.mark()
        own(bob, 90, "g", x, 2)
        at.append([int(m) for m in re.findall(r"kit: a click at (-?\d+),", until(lambda: len(re.findall(
            r"kit: a click at", bob.text())) == 2 and bob.text(), "two clicks"))][1])
    assert at[1] - at[0] > 412 * 0.35, ("their own board on the phone", at)
    # (on a smaller table: smaller, whole on it, for the server too)
    set_p(ring, {"size": [3, 0.1, 3]})
    for l in boss, bob:
        l.cmd("frames 10", "sync 10000")
    own(boss, 0, "y", 4, 1, 1.0575, 0.7)
    own(bob, 90, "y", 4, 1, 1.0575, 0.7)
    has("a tile on each one's smaller board", "y4,1 1", "y4,1 2")
    call("try_input", {"id": ring, "input": "move", "value": {"piece": "4,1 1", "to": "1,4 1"}})
    x, y, z = [float(v) for v in srv.wait(r"""entity %d's "move" emitted \[\["moved",\[([^\]]+)""" % ring)[1].split(",")]
    assert abs(x - RING[0] + 0.315) < 0.01 and abs(z - RING[2] + 0.7425) < 0.01, ("moved to", x, z)
    for name, pos, at in (("room", [-2.5, 3.2, -2], [2, 1, 2.5]), ("ring", [5, 4.2, -1.5], [5.6, 1.2, 1.8])):
        call("get_view", {"pos": pos, "look_at": at, "width": 960, "height": 600})[1][0].save(
            "%s/%s.png" % (out, name))
    ok("in a room: two play from their chairs; each seat's board at its own chair, turned to it")
PY
# The board's state as 0.8.48 kept it: who laid what in `laid` alone
cat > "$t/old.py" <<'PY'
import glob, json, sqlite3, sys
n = 0
def old(v):
    global n
    if isinstance(v, dict) and "own_laid" in v and v.get("laid"):
        assert "|?" in v["pieces"], v
        del v["own_laid"]
        n += 1
    for x in v.values() if isinstance(v, dict) else v if isinstance(v, list) else ():
        old(x)
for f in glob.glob(sys.argv[1] + "/apps/workbench/saves/world/save.sqlite"):
    db = sqlite3.connect(f)
    keys = [q[1] for q in db.execute("pragma table_info(store)")]
    for r in db.execute("select rowid, * from store").fetchall():
        if isinstance(r[-1], bytes) and b'"own_laid"' in r[-1] and r[-1][:1] == b"{":
            v, was = json.loads(r[-1]), n
            old(v)
            if n > was:
                db.execute("update store set %s = ? where rowid = ?" % keys[-1], (json.dumps(v,
                    separators=(",", ":")).encode(), r[0]))
    db.commit()
print("    boards as 0.8.48 kept them: %d" % n)
sys.exit(n != 1)
PY
export WESTON_X=$d
FIRST=1
for part in ${PARTS:-a b d e f c}; do
	if [ -z "$FIRST" ] || [ "$part" != a ]; then
		# (part a's client is the one that asked for the token)
		[ -n "$FIRST" ] && printf 'quit\n' >&3
		kill -INT "$SERVER_PID"
		wait "$SERVER_PID" 2> /dev/null
		[ "$part" = b ] && { python3 -I "$t/old.py" "$t/user" || fail "no 0.8.48 state made"; }
		cp "$SL" "$t/srv_before_$part.log"
		start_server "$SL" "Listening at" 300 auto bin/buildat_server -m ../apps/workbench \
			-D "$t/user" -l 4 --sim-rate 8 || fail "the server did not come up again ($SL)"
		CHECK_PIDS+=($SERVER_PID)
	fi
	FIRST=
	timeout 450 python3 -I "$t/drive.py" "http://localhost:$SERVER_PORT/api/v1/mcp" "$tok" "$t" "$part" ||
		fail "see above ($SL, the clients' logs in $t)"
	[ "$part" = a ] && printf 'quit\n' >&3
done
echo "PASS: kit/board: moves by drag, tap and agent, rules, a restart, a bot's game, a hostile client, a wrong setup, hidden faces, hands of cards, dice, who is ready, a tap beside, a board a seat, in a room ($t)"
