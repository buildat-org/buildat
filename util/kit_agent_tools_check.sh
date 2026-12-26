#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~2.5 min (2026-11-18)
# covers: builtin/kit/kit.cpp builtin/kit/kit_symmetry_copies.h builtin/kit/kit_entity_json.h builtin/kit/kit_packages.h builtin/kit/kit_origins.h builtin/kit/kit_agents.cpp builtin/kit/kit_agents_rec.h builtin/kit/kit_agents_view.h builtin/kit/kit_agents_checkpoints.h builtin/kit/box/box.c builtin/kit/types/ui_button.lua builtin/kit/types/ui_scene_list.lua
# [KIT_AGENT_FEEDBACK_1117] An agent's tools as a claude.ai agent asked for
# them on testbench, through MCP on Workbench. kitboss (the admin) makes three
# builder tokens and an admin token on a headless weston's Xwayland of the
# check's own and stays, in edit mode; the server's camera on SDL's
# offscreen driver. The phases split over the three builder tokens so that
# none meets a token's 120 calls a minute (met: a loud fail, no wait):
#   0. [SERVER_VERSION_SHOWN] the pause menu's "Server <VERSION>" label;
#   1. tools/list: the builder token's without the admin's tools (14), the
#      admin token's with them; both instructions under 4096 characters,
#      beginning "Buildat <VERSION> server."; get_state's buildat_version;
#   2. types: put_type with client left out keeps the client part, "" takes
#      it away (2); edit_type's find-and-replace in the source and the
#      client part, refused (nothing changed) for a find not there, there
#      twice, a type not there and a result that does not load (1);
#      [KIT_API_1] put_type refuses a field Kit does not know, and a
#      helper function in the table with a kit_ param; a param
#      added to a type while play had removed its entity shows on it at its
#      default once Stop puts it back (3);
#   3. links by name (7): a root entity (local/hub) linked by to_name
#      "target" into a counter so named in two scenes; try_input as nobody
#      (the default: by "app", nothing reached), as kitboss (the world's
#      target), as "me" (the body's scene's, moon) and refusals (5);
#   4. [KIT_SIDE_SCENERY] (5) play_join's body in the first scene, then
#      moved to moon by play_join while editing moon; [KIT_AGENT_PLAY_TEXTS]
#      each play_join held while the camera starts or moves (in, or "Still
#      starting" after 7 s; the move in one call), the moon's kit/ui_text
#      in play_join's and play_input's texts as shown ({value:int},
#      {value:time}, | a new line; a hidden one not);
#      play_input's press (8): a kit/ui_button by its label, a
#      kit/ui_scene_list's row by its title (its "picked"), an unknown one
#      refused naming the screen's buttons; an output emitted every tick
#      (local/ticker) one entry with its count, first and last value and
#      time; muted by its name and by "<id>:<name>" (the answer's muted);
#   5. get_state's filters: scene, ids, type, state false (10); (4z37f)
#      its generators: a kit/lights_out's, its run_generator with a size,
#      the last run's counts, a run of no generator refused; (4z37p) a
#      put generator's place and run_generator built across ticks, each
#      answered as it ends, as one call's;
#   6. get_goal_warnings' level lines: default names, a scene with no way
#      in, the timer with no link of four (12); [KIT_SIDE_SCENERY] (3) parts
#      wholly in front of a side view's clip, placed and moved there: in the
#      answers and a line; [KIT_LINK_DROPPED] a counter linked into a
#      kit/ui_text's value, its text with no {value}: in the link's answer,
#      get_goal_warnings and a text edit's, none with {value:int};
#   7. get_history: the edits by who, limit, since (11);
#   8. restore_checkpoint puts a heightmap's samples back (4z26): kitboss
#      raises a sample after a checkpoint, the restore lowers it, the
#      restore of "before restore ..." raises it again (column reads);
#   9. [KIT_ZONE_SHAPES] (the admin token's, before 8) put_type's text; a
#      body put by its movement's params (local/zprobe): c:params_of reads
#      the polygon it is on, a reshape's points at once, a copy; zone =
#      "look" on a U polygon: met in its outline, not in its notch, moved
#      with it, never under a kit/parallax; a gem's cells met by a wheel
#      (s.spheres) with the point outside, by the point, by a walker's body
#      box (movement.zone "box"); get_state's zone kind, shape, bounds and
#      who is in it; play_input's body shape. [KIT_CLIENT_REACT] (5) a
#      polygon's surface and friction (get_state's params) in what the
#      server's step meets (the probe's output); (6) a polygon gem's `when`
#      (scaled about its point, moved): its zone shrunk with it.
#  9b. [KIT_TOP_DOWN] put_type's text and place's pitch; kit/controls'
#      plane horizontal, kit/polygons placed lying flat (pitch 90 in
#      get_state, a floor's params): the agent's body held at its height
#      with Space held, stopped by the flat wall.
#  10. [KIT_CLIENT_REACT] client parts on the agent's own client (the
#      server's camera's log): its body's by "player:<id>" (met by a zone,
#      try_input as me) and its per_player state (shared = true too) on
#      its client (7), [KIT_BODY_VARS] named in play_join's answer;
#      c:body_var: 16 keys (the 17th refused) in get_state's round.bodies,
#      play_input's body and the client's predicted state, bad keys and values
#      erring, a player not here refused, cleared;
#      the movement's draw given the predicted state (8); two
#      parts passing a value through kit.shared (2), [KIT_API_1] kit.editor nil
#      to a part and kit.internal.editor a function; a part's on_add failing:
#      in get_log and in kitboss's editor Log, its entity selected (4);
#      [KIT_API_1] export_template's warning naming the part's .internal
#      and the zones' kit/parallax (experimental).
#  11. [KIT_REPORT_1123] (4z37zzd) the server stopped while the agent plays
#      (its body's entry in pp's got): the body not in the save's players,
#      after the restart its entry dropped at the load and play_join a new
#      body.
#   util/kit_agent_tools_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xclip; do
	command -v $c > /dev/null || skip "no $c"
done
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_agent_tools; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_JOIN_PASSWORD=checkpass12
check_build
sock=buildat-tools-$$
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
mark() { wc -c < "$1"; }
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		tail -c +$(($2 + 1)) "$1" 2>/dev/null | grep -qaE "$4" && return 0
		kill -0 $CLIENT 2>/dev/null || fail "gone while waiting for \"$4\" ($1)"
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($SL)"
}
cmd() { printf '%s\n' "$@" >&3; }
step() # <seconds> <regex in the client's log> <command>...
{
	local s=$1 re=$2 m
	shift 2
	m=$(mark "$CL")
	cmd "$@"
	await "$CL" "$m" "$s" "$re"
}
clip() # <last>: the clipboard once it holds something else
{
	local i got
	for i in $(seq 50); do
		got=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
		[ -n "$got" ] && [ "$got" != "$1" ] && break
		sleep 0.2
	done
	printf '%s' "$got"
}
# A heightmap sample's height as kitboss's column read logs it, into $H
column() # <x> <z>
{
	step 10 "kit editor: terrain: column at \\($1,$2\\)" "frames 2" \
		'event kit_edit {"op": "terrain", "tool": "column", "x": '$1', "y": 0, "z": '$2'}'
	H=$(grep -aoP "column at \\($1,$2\\) .*\\($1,$2\\) at \\K[-0-9.]+" "$CL" | tail -1)
	[ -n "$H" ] || fail "no column read at ($1,$2) in $CL"
}

start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
	--sim-rate "$CHECK_RATE" || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
url=http://localhost:$SERVER_PORT/api/v1/mcp
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
mkfifo "$t/boss.cmd"
sleep 900 > "$t/boss.cmd" &
CHECK_PIDS+=($!)
DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_JOIN_NAME=kitboss \
	BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 \
	timeout 600 bin/buildat -C "$t/client_cache" -D "$t/cu" \
	-s localhost:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c - \
	< "$t/boss.cmd" > "$CL" 2>&1 &
CLIENT=$!
CHECK_PIDS+=($CLIENT)
exec 3> "$t/boss.cmd"
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 120 "player physics enabled"
# 0. The tokens: a builder's, then an admin's; [SERVER_VERSION_SHOWN] the
# pause menu's label, a Text on screen (the click finds it or fails)
V=$(cat "$here/VERSION")
step 10 "pause: the menu shown" "frames 3" "keypress Escape"
cmd "frames 3" "click Text \"Server $V\""
step 10 "accounts: agents: 0 tokens, on" "frames 3" 'click Button "My account*"' \
	"frames 5" 'click Button "Connect an agent..."'
step 10 "accounts: agents: a token made, builder" "frames 3" \
	'click Button "Make a token..."' "frames 3" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
tok=$(clip "")
[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] || fail "kitboss's builder token: $tok"
# (a second and a third builder's: the phases split over the three, each
# token under its 120 calls a minute)
cmd "frames 3" 'click Button "Done"'
step 10 "accounts: agents: a token made, builder" "frames 3" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
tok2=$(clip "$tok")
[[ $tok2 =~ ^bat_[0-9a-f]{64}$ ]] && [ "$tok2" != "$tok" ] || fail "kitboss's second builder token: $tok2"
cmd "frames 3" 'click Button "Done"'
step 10 "accounts: agents: a token made, builder" "frames 3" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
tok3=$(clip "$tok2")
[[ $tok3 =~ ^bat_[0-9a-f]{64}$ ]] && [ "$tok3" != "$tok" ] && [ "$tok3" != "$tok2" ] ||
	fail "kitboss's third builder token: $tok3"
cmd "frames 3" 'click Button "Done"' "frames 3" 'click Button "Scope: Builder*"' \
	"frames 3" 'click LineEdit "My agent"' "delay 300" "keydown ctrl" \
	"keypress a" "keyup ctrl" "text admin agent" "frames 2"
step 10 "accounts: agents: a token made, admin" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
adm=$(clip "$tok3")
[[ $adm =~ ^bat_[0-9a-f]{64}$ ]] && [ "$adm" != "$tok" ] && [ "$adm" != "$tok2" ] && [ "$adm" != "$tok3" ] ||
	fail "kitboss's admin token: $adm"
cmd "frames 3" 'click Button "Done"'
step 10 "pause: the menu shown" "keypress Escape"
step 10 "pause: the menu closed" "frames 3" "keypress Escape"
step 10 "kit editor: edit mode on" "frames 3" 'event kit_edit {"op": "mode", "on": true}'
echo "ok: kitboss's three builder tokens and an admin token; kitboss in edit mode"

cat > "$t/mcp.py" <<'PY'
import json, re, sys, time, urllib.error, urllib.request
phase, url, tok, adm, out, version = sys.argv[1:7]
def post(msg, tk):
    h = {"Content-Type": "application/json",
         "Accept": "application/json, text/event-stream",
         "Authorization": "Bearer " + tk}
    req = urllib.request.Request(url, data=json.dumps(msg).encode(), headers=h,
        method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
n = 0
def rpc(method, params=None, tk=tok):
    global n
    n += 1
    m = {"jsonrpc": "2.0", "id": n, "method": method}
    if params is not None:
        m["params"] = params
    # (a token's 120 calls a minute: never met, the phases over three builder
    # tokens; a tools/call over it answers "Over 120 calls" as an error)
    s, b = post(m, tk)
    assert s != 429, ("over the token's 120 calls a minute: split the phases "
        "over the tokens again", method, n)
    assert s == 200, (method, s, b)
    return json.loads(b)
def call(name, args={}, error=False):
    r = rpc("tools/call", {"name": name, "arguments": args})["result"]
    text = r["content"][0]["text"]
    # A type load over 50 ms (a busy box: the full tier beside it) makes
    # the builder's next puts wait 5x as long (kit.cpp put_local): waited
    # out once, as the server says, 3 s at most
    w = re.search(r"your last type took a long time to load: wait (\d+) s", text)
    if w:
        assert int(w.group(1)) <= 3, ("a type load's wait over 3 s", name, text)
        time.sleep(int(w.group(1)))
        r = rpc("tools/call", {"name": name, "arguments": args})["result"]
        text = r["content"][0]["text"]
    assert not text.startswith("Over 120 calls"), ("over the token's 120 calls "
        "a minute: split the phases over the tokens again", name, n)
    assert r["isError"] == error, (name, args, text[:800])
    print(" ", name, json.dumps(args)[:200], "->", text[:300])
    return text
def refused(name, args={}):
    return call(name, args, True)
def until(f, what, secs=10):
    for i in range(secs * 5):
        v = f()
        if v:
            return v
        time.sleep(0.2)
    raise AssertionError("not in %d s: %s" % (secs, what))
def placed(text):
    return int(re.search(r"placed \S+ (\d+)", text).group(1))
def state(**kw):
    return json.loads(call("get_state", kw))
def entity(i):
    return state(ids=[i])["entities"][0]
def count(i):
    return entity(i)["components"][0].get("state", {}).get("count", 0)
def get_type(name):
    return json.loads(call("get_type", {"type": name}))
def saved():
    try:
        return json.load(open(out + "/ids.json"))
    except FileNotFoundError:
        return {}
def save(**kw):
    s = saved()
    s.update(kw)
    json.dump(s, open(out + "/ids.json", "w"))
def tried(entity_id):
    """The next try's emits ([[output, value]...])"""
    def got():
        for ev in json.loads(call("get_events")):
            if ev["event"] == "tried" and ev["data"]["id"] == entity_id:
                return ev["data"]["emitted"] or [["(none)", None]]
    return until(got, "the try's answer")
def to_start():
    if state(ids=[])["running"]:
        call("stop")
def join():
    """play_join until in: its answers, its body. [KIT_AGENT_PLAY_TEXTS]
    each held while the camera starts or moves: in, or "Still starting"
    after 7 s"""
    t0, said = time.time(), []
    while True:
        t1 = time.time()
        r = rpc("tools/call", {"name": "play_join", "arguments": {}})["result"]
        text = r["content"][0]["text"]
        said.append(text)
        print("  play_join ->", text[:400], "(%.1f s)" % (time.time() - t1))
        if not r["isError"]:
            break
        assert re.match(r"(Your body left the scene \S+\. )?Still starting after 7 s: "
            "the server's camera is (starting|on its way)", text), text
        assert time.time() - t1 > 7, ("answered before its hold", text)
        assert time.time() - t0 < 150, "the camera not in in 150 s"
    return said, json.loads(re.search(r"\): (\{.*\})\. play_input", text).group(1))
def played(args):
    return json.loads(re.search(r"Played [^:]*: (\{.*\})", call("play_input",
        args)).group(1))
init = {"protocolVersion": "2025-11-25", "capabilities": {},
        "clientInfo": {"name": "kit_agent_tools_check", "version": "1"}}
s = saved()
HUB = '''return {
	version = 1,
	root = true,
	about = {what = "The check's hub."},
	params = {a = {type = "number", default = 1}},
	inputs = {ping = "none", gone = "none"},
	outputs = {pong = "number", who = "string"},
	on_input = function(c, input, value, by)
		if input == "gone" then c:remove() return end
		c:emit("who", tostring(by))
		c:emit("pong", c.params.b or -1)
	end,
}
'''
CL1 = 'return {on_add = function(e) e:log("hub client v1") end}\n'
# [KIT_BUILD_SLICED] a generator whose build runs across ticks
SLOWGEN = '''return {
	version = 1,
	params = {n = {type = "number", default = 3, min = 0, max = 10}},
	on_build = function(c)
		local x = 0
		for i = 1, 2000000 do x = (x + i) % 7 end
		for i = 1, c.params.n do c:child{type = "kit/sign", pos = {i, 0, x}} end
	end,
}
'''
# (play_input's repeats: an output every tick once it has "go")
TICKER = '''return {
	version = 1,
	no_position = true,
	inputs = {go = "none", stop = "none"},
	outputs = {n = "number"},
	state = {n = {default = 0}},
	on_input = function(c, input)
		if input == "go" then c:after(0) else c:after() end
	end,
	on_timer = function(c)
		c.state.n = c.state.n + 1
		c:emit("n", c.state.n)
		c:after(0)
	end,
}
'''
# [KIT_ZONE_SHAPES] a body put where its params say, wheels or not (zwalk:
# movement.zone "box", its body box); a hazard on a polygon's look reading
# its points; a gem's box of cells
ZPROBE = '''return {
	version = 1,
	root = true,
	about = {what = "The check's body, put where its params say."},
	params = {x = {type = "number", default = 0, min = -500, max = 500},
		y = {type = "number", default = 2, min = -500, max = 500},
		wheels = {type = "bool", default = false}},
	movement = {body = {r = 0.3, h = 1, eye = 0.8}%s},
	outputs = {surface = "string"},
	step = function(s, i, dt, w, p)
		-- ([KIT_CLIENT_REACT] (10) out of play 10 up)
		s.pos, s.vel = {p.x, p.y + (i.out_of_play and 10 or 0), 0}, {0, 0, 0}
		s.spheres = p.wheels and {{-0.6, 0.36, 0, 0.36}, {0.6, 0.36, 0, 0.36}} or nil
		-- [KIT_CLIENT_REACT] (5) what it touches, its surface and friction (not
		-- the cells of sections not loaded: "unknown")
		for _, h in ipairs(w:circle(p.x, p.y, 0.3)) do
			if h.info.surface ~= "unknown" then
				s.events = {{"surface", tostring(h.info.surface) .. " " ..
					tostring(h.info.friction)}}
				break
			end
		end
	end,
}
'''
# [KIT_CLIENT_REACT] (6) a polygon gem: its look (and so its zone) shrunk and
# moved up while taken
PGEM = '''return {
	version = 1,
	zone = "look",
	about = {what = "The check's polygon gem."},
	inputs = {take = "none", back = "none"},
	state = {taken = {default = false, shared = true}, n = {default = 0},
		out = {default = 0}},
	look = {shape = "polygon", points = {{-1, 0}, {1, 0}, {1, 2}, {-1, 2}}, depth = 1,
		state = "taken", when = {scale = {0.25, 0.25, 1}, offset = {0, 1, 0}}},
	on_input = function(c, input) c.state.taken = input == "take" end,
	on_enter = function(c, by) c.state.n = c.state.n + 1 end,
	on_leave = function(c, by) c.state.out = c.state.out + 1 end,
}
'''
HAZ = '''return {
	version = 1,
	component = true,
	zone = "look",
	about = {what = "The check's hazard: who meets its entity's look."},
	inputs = {read = "none"},
	state = {n = {default = 0}, out = {default = 0}, pts = {default = {}},
		door = {default = true}},
	on_enter = function(c, by) c.state.n = c.state.n + 1 end,
	on_leave = function(c, by) c.state.out = c.state.out + 1 end,
	on_input = function(c, input)
		c:params_of("kit/polygon").points[1] = {99, 99}
		c.state.pts = c:params_of("kit/polygon").points
		c.state.door = c:params_of("kit/door") ~= nil
	end,
}
'''
GEM = '''return {
	version = 1,
	zone = "size",
	about = {what = "The check's gem: who meets its cells."},
	params = {size = {type = "position", default = {1, 1, 1}}},
	state = {n = {default = 0}, out = {default = 0}},
	on_enter = function(c, by) c.state.n = c.state.n + 1 end,
	on_leave = function(c, by) c.state.out = c.state.out + 1 end,
}
'''
# [KIT_CLIENT_REACT] a zone with a per_player state (met, set: by whom); a
# reader of kit.shared; a client part that fails; a movement counting its
# steps (s.n: the predicted state's), its draw saying which it got
PP = '''return {
	version = 1,
	zone = "size",
	about = {what = "The check's per_player state."},
	params = {size = {type = "position", default = {1, 1, 1}}},
	inputs = {set = "none"},
	outputs = {who = "string"},
	state = {got = {default = {}, shared = true, per_player = true}},
	on_enter = function(c, by) c.state.got[by] = "met " .. by end,
	on_input = function(c, input, value, by)
		c.state.got[by] = "set " .. by
		c:emit("who", by)
	end,
}
'''
PP_CL = '''local kit = require("buildat/module/kit")
local network = require("buildat/extension/network")
return {
	on_add = function(e) kit.shared.pp = "pp " .. e.id end,
	on_update = function(e)
		local v = e:shown("got")
		v = type(v) == "table" and network.write_json(v) or tostring(v)
		if v ~= e.said then
			e.said = v
			e:log("got " .. v)
		end
	end,
	on_remove = function(e) kit.shared.pp = nil end,
}
'''
PQ = '''return {version = 1, about = {what = "The check's reader of kit.shared."}}
'''
PQ_CL = '''local kit = require("buildat/module/kit")
return {
	on_update = function(e)
		if kit.shared.pp and not e.said then
			e.said = true
			e:log("shared " .. kit.shared.pp)
			-- [KIT_API_1] a name outside Kit API 1's table is nil, .internal's not
			e:log("outside " .. tostring(kit.editor) .. ", internal " ..
					type(kit.internal.editor))
		end
	end,
}
'''
PF = '''return {version = 1, about = {what = "The check's failing client part."}}
'''
PF_CL = 'return {on_add = function(e) error("pf fails on purpose") end}\n'
PMOVE = '''return {
	version = 1,
	root = true,
	about = {what = "The check's movement: its steps counted."},
	movement = {body = {r = 0.3, h = 1, eye = 0.8}},
	step = function(s, i, dt, w, p)
		s.pos, s.vel = {0, 0.6, 0}, {0, 0, 0}
		s.n = (s.n or 0) + 1
	end,
}
'''
PMOVE_CL = '''local log = buildat.Logger("pmove")
local said = {}
return {draw = function(s, node)
	local k = s.n and "predicted" or "posed"
	-- (its own body's first frames, before its physics is on, are posed;
	-- another body's would be every frame)
	if k == "posed" and said.predicted then
		k = "posed after a predicted"
	end
	if not said[k] then
		said[k] = true
		log:info("kit check: pmove draws a " .. k .. " body")
	end
	if s.vars and s.vars.k1 and not said.vars then
		said.vars = true
		log:info("kit check: pmove's predicted state has vars k1 " .. tostring(s.vars.k1))
	end
end}
'''
# [KIT_BODY_VARS] c:body_var on the body that set it off: 17 keys (one past
# the bound), each cleared, a bad key or value (by its number), a player not
# there
PV = '''local BAD = {{"9x", 1}, {"a-b", 1}, {"kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk", 1},
	{"k", {}}, {"k", "vvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvv"},
	{"k", 0 / 0}, {"k", 1 / 0}}
return {
	version = 1,
	about = {what = "The check's body vars."},
	inputs = {fill = "none", clear = "none", bad = "number", nobody = "none"},
	on_input = function(c, input, value, by)
		if input == "fill" or input == "clear" then
			for k = 1, 17 do
				c:body_var(by, "k" .. k, input == "fill" and k or nil)
			end
		elseif input == "nobody" then
			c:body_var("player:999999", "k1", 1)
		else
			c:body_var(by, BAD[value][1], BAD[value][2])
		end
	end,
}
'''
if phase == "tools":
    hidden = {"set_builder", "list_games", "copy_game", "rename_game",
        "open_game", "new_game", "publish_log"}
    for tk, admin in ((tok, False), (adm, True)):
        r = rpc("initialize", init, tk)["result"]
        assert len(r["instructions"]) < 4096, len(r["instructions"])
        assert r["instructions"].startswith("Buildat %s server. " % version), r["instructions"][:80]
        # the source at this version's tag, for what the guide leaves out
        assert "https://github.com/buildat-org/buildat/tree/v%s (" % version in r["instructions"], r["instructions"]
        names =[t["name"] for t in rpc("tools/list", None, tk)["result"]["tools"]]
        assert {"edit_type", "get_history"} <= set(names), names
        if admin:
            assert hidden <= set(names), names
        else:
            assert not hidden & set(names), names
        # kitboss, the server's admin, publishes as the server by either
        assert "publish_game" in names, names
        print("  %s token: %d tools, instructions %d characters" % (
            "the admin" if admin else "a builder", len(names), len(r["instructions"])))
    rpc("initialize", init)
    assert "only the server's admin" in refused("set_builder", {"name": "kitboss", "on": True})
    st = state()
    assert st["buildat_version"] == version, st["buildat_version"]
    save(main=st["scene"])
elif phase == "types":
    rpc("initialize", init)
    to_start()
    call("put_type", {"name": "hub", "source": HUB, "client": CL1})
    assert get_type("local/hub")["client"] == CL1
    # (2) left out: kept
    call("put_type", {"name": "hub", "source": HUB.replace("check's hub", "check's hub again")})
    g = get_type("local/hub")
    assert g["client"] == CL1 and "hub again" in g["source"], g
    call("put_type", {"name": "hub", "source": HUB, "client": ""})
    assert get_type("local/hub")["client"] == ""
    call("put_type", {"name": "hub", "source": HUB, "client": CL1})
    # (1) edit_type
    r = call("edit_type", {"name": "hub", "edits": [
        {"find": "default = 1", "replace": "default = 2"},
        {"find": "hub client v1", "replace": "hub client v2", "client": True}]})
    assert r.startswith("the type local/hub changed"), r
    g = get_type("local/hub")
    assert "default = 2" in g["source"] and "hub client v2" in g["client"], g
    for edits, why in (
            ([{"find": "default = 2", "replace": "default = 3"},
              {"find": "nothing like this", "replace": "x"}],
             "edits[1]'s find \"nothing like this\" is not in the source (after the edits before it); nothing changed"),
            ([{"find": "c:emit", "replace": "c:emit"}],
             "edits[0]'s find \"c:emit\" is more than once in the source"),
            ([{"find": "v2", "replace": "v3"}], "is not in the source"),
            ([{"find": "", "replace": "x"}], "edits[0]: {find (not \"\"), replace, client}"),
            ([{"find": "return {", "replace": "return {{"}], "local/hub")):
        r = refused("edit_type", {"name": "hub", "edits": edits})
        assert r.startswith("Refused: ") and why in r, (why, r)
    assert "no custom type local/nohub (put_type makes one)" in refused("edit_type",
        {"name": "nohub", "edits": [{"find": "a", "replace": "b"}]})
    g = get_type("local/hub")
    assert "default = 2" in g["source"] and "hub client v2" in g["client"], g
    # [KIT_API_1] (decision 4) a type table of Kit's names alone (two
    # calls: the token's 120 a minute; the first fault named, the rest
    # counted)
    for src, why in (
            ("return {version = 1, plyers = true}", "local/odd: plyers: not a type field Kit knows"),
            ("return {version = 1, helper = function() end, "
             "params = {kit_x = {type = \"number\", default = 0}}}",
             "local/odd: helper: a function, and no handler Kit knows (a helper goes in a local) (and 1 more)")):
        r = refused("put_type", {"name": "odd", "source": src})
        assert r.startswith("Refused: ") and why in r, (why, r)
    # (3) a param added: on the placed entity at its default, one play
    # removed included (back at Stop)
    H = placed(call("place", {"type": "local/hub", "pos": [0, 0, 0]}))
    e = entity(H)
    assert e["parent"] == 1 and e["components"][0]["params"] == {"a": 2}, e
    assert call("start") == "Running"
    call("try_input", {"id": H, "input": "gone"})
    until(lambda: "Entity %d removed %d " % (H, H) in open(out + "/srv.log",
        errors="replace").read(), "the hub removed by play")
    call("edit_type", {"name": "hub", "edits": [{"find": "params = {a = {type = \"number\", default = 2}}",
        "replace": "params = {a = {type = \"number\", default = 2}, b = {type = \"number\", default = 7}}"}]})
    # (get_state's authored entities: the removed one among them)
    e = entity(H)
    assert e["components"][0]["params"] == {"a": 2, "b": 7}, e
    call("stop")
    e = entity(H)
    assert e["components"][0]["params"] == {"a": 2, "b": 7}, e
    save(H=H)
elif phase == "links":
    rpc("initialize", init)
    H, main = s["H"], s["main"]
    call("new_scene", {"name": "moon"})
    MT = placed(call("place", {"type": "kit/counter", "pos": [0, 1, 0]}))
    call("rename", {"id": MT, "name": "target"})
    call("place", {"type": "kit/scene_info", "pos": [0, 0, 0], "params": {"title": "Moon run"}})
    B = placed(call("place", {"type": "kit/ui_button", "pos": [0, 0, 0], "params": {"label": "Go"}}))
    L = placed(call("place", {"type": "kit/ui_scene_list", "pos": [0, 0, 0]}))
    # [KIT_AGENT_PLAY_TEXTS] the screen's texts: one shown, one hidden
    TX = placed(call("place", {"type": "kit/ui_text", "pos": [0, 0, 0],
        "params": {"text": "Moon|{value:int} rocks, {value:time}"}}))
    TH = placed(call("place", {"type": "kit/ui_text", "pos": [0, 0, 0],
        "params": {"text": "Hidden", "shown": False}}))
    call("new_scene", {"name": "attic"})
    call("switch_scene", {"name": main})
    WT = placed(call("place", {"type": "kit/counter", "pos": [2, 1, 0]}))
    call("rename", {"id": WT, "name": "target"})
    # (7) by name: each signal to the "target" of its setter's scene
    r = call("link", {"id": H, "output": "pong", "to_name": "target", "input": "add"})
    assert "\"target\" in the player's scene" in r, r
    T = [placed(call("place", {"type": "kit/timer", "pos": [4 + k, 1, 0]})) for k in range(4)]
    for k in range(3):
        call("rename", {"id": T[k], "name": "timer %d" % k})
        call("link", {"id": T[k], "output": "tick", "to": WT, "input": "count"})
    assert call("start") == "Running"
    # (5) as: nobody unless given
    assert "as: \"me\" is your body: play_join first" in refused("try_input",
        {"id": H, "input": "ping", "as": "me"})
    assert "no player named \"nobody_here\" in this round" in refused("try_input",
        {"id": H, "input": "ping", "as": "nobody_here"})
    call("get_events")
    call("try_input", {"id": H, "input": "ping"})
    em = tried(H)
    assert ["who", "app"] in em and ["pong", 7] in em, em
    time.sleep(0.4)
    assert count(WT) == 0 and count(MT) == 0, (count(WT), count(MT))
    call("try_input", {"id": H, "input": "ping", "as": "kitboss"})
    em = tried(H)
    assert any(o == "who" and re.match(r"^player:\d+$", v) for o, v in em), em
    until(lambda: count(WT) == 7, "the world's target reached")
    assert count(MT) == 0
    save(MT=MT, WT=WT, B=B, L=L, T=T, TX=TX, TH=TH)
elif phase == "play":
    rpc("initialize", init)
    H, MT, WT, B, L = s["H"], s["MT"], s["WT"], s["B"], s["L"]
    # [KIT_SIDE_SCENERY] (5) the body in the scene edited: in the first,
    # then moved to moon by play_join there (again there: as it is); the
    # phase starts in the first
    said, body = join()
    assert body["scene"] == s["main"], body
    call("switch_scene", {"name": "moon"})
    said, body = join()
    assert body["scene"] == "moon", body
    assert any(x.startswith("Your body left the scene %s. " % s["main"]) for x in said), said
    # [KIT_AGENT_PLAY_TEXTS] the move held, not answered "on its way"; the
    # moon's texts as the client shows them, the hidden one not
    assert len(said) == 1, said
    tx = {x["id"]: x for x in body.get("texts", [])}
    assert tx.get(s["TX"], {}).get("text") == "Moon\n0 rocks, ", body
    assert s["TH"] not in tx, body
    call("try_input", {"id": s["TX"], "input": "value", "value": 75})
    until(lambda: any(x["id"] == s["TX"] and x["text"] == "Moon\n75 rocks, 1:15"
        for x in played({"seconds": 0.1}).get("texts", [])), "the text's value", 3)
    assert refused("play_join").startswith("You play a body already: "), "play_join in its scene"
    # The screen's buttons (the list's rows filled within a second)
    def buttons():
        b = json.loads(re.search(r"Played [^:]*: (\{.*\})", call("play_input",
            {"seconds": 0.2})).group(1)).get("buttons", [])
        return b if any(x["id"] == L and x.get("rows") for x in b) else None
    bs = until(buttons, "the scene list's rows")
    assert {"id": B, "label": "Go"}.items() <= next(x for x in bs if x["id"] == B).items(), bs
    assert next(x for x in bs if x["id"] == L)["rows"] == ["Moon run"], bs
    # (5) as me: the body's scene's target
    call("try_input", {"id": H, "input": "ping", "as": "me"})
    tried(H)
    until(lambda: count(MT) == 7, "the moon's target reached")
    assert count(WT) == 7
    # (8) press
    ev = played({"press": "Go", "seconds": 0.3})["events"]
    assert any(e["id"] == B and e["output"] == "pressed" for e in ev), ev
    ev = played({"press": "moon run", "seconds": 0.3})["events"]
    assert any(e["id"] == L and e["output"] == "picked" and e.get("value") == "moon"
        for e in ev), ev
    ev = played({"press": L, "row": 1, "seconds": 0.3})["events"]
    assert any(e["id"] == L and e["output"] == "picked" for e in ev), ev
    r = refused("play_input", {"press": "Nope"})
    assert "press: no button \"Nope\" on your body's screen (its buttons: " in r and "Go" in r, r
    assert "row: 1 to 1" in refused("play_input", {"press": L})
    # An output every tick: one entry with its count, first and last; muted
    # by its name or "<id>:<name>"
    call("put_type", {"name": "ticker", "source": TICKER})
    TK = placed(call("place", {"type": "local/ticker", "pos": [0, 1, 0]}))
    call("try_input", {"id": TK, "input": "go"})
    ev = [e for e in played({"seconds": 0.5})["events"] if e["id"] == TK]
    assert len(ev) == 1 and ev[0]["count"] >= 5 and ev[0]["output"] == "n", ev
    e = ev[0]
    assert float(e["last_value"]) - float(e["value"]) == e["count"] - 1 and e["last_t"] > e["t"], e
    print("   ticker: %d emits in one entry, %s at %s s to %s at %s s" % (e["count"],
        e["value"], e["t"], e["last_value"], e["last_t"]))
    for m in ("n", "%d:n" % TK):
        p = played({"seconds": 0.3, "mute": [m]})
        assert not any(e["id"] == TK for e in p["events"]) and p.get("muted", 0) >= 3, (m, p)
    assert "mute: up to 16 outputs" in refused("play_input", {"mute": [""]})
    call("try_input", {"id": TK, "input": "stop"})
    assert "Your body is gone" in call("play_leave")
elif phase == "state":
    rpc("initialize", init)
    MT, WT, T = s["MT"], s["WT"], s["T"]
    all_ = state()
    moon = state(scene="moon")
    ids = {e["id"] for e in moon["entities"]}
    assert MT in ids and WT not in ids and s["H"] not in ids, ids
    assert any(e.get("kind") == "scene" and e["name"] == "moon" for e in moon["entities"])
    assert len(all_["entities"]) > len(moon["entities"])
    one = state(ids=[WT])["entities"]
    assert [e["id"] for e in one] == [WT] and "state" in one[0]["components"][0], one
    one = state(ids=[WT], state=False)["entities"]
    assert "state" not in one[0]["components"][0], one
    tm = state(type="kit/timer")["entities"]
    assert sorted(e["id"] for e in tm) == sorted(T), tm
    assert "no scene named" in refused("get_state", {"scene": "nope"})
    assert "ids: a list" in refused("get_state", {"ids": 5})
    # [KIT_GENERATORS] (4z37f) get_state's generators, run_generator with a
    # param (its last run then), one that is none refused; both undone
    L = placed(call("place", {"type": "kit/lights_out", "pos": [40, 1, 40]}))
    gen = lambda: [g for g in state().get("generators", []) if g["id"] == L][0]
    g = gen()
    assert g["type"] == "kit/lights_out" and g["children"] == 25 and g["last"]["ok"], g
    t = call("run_generator", {"id": L, "params": {"size": 6}})
    assert "built %d again: 36 children (25 kept, 11 new, 0 gone)" % L in t, t
    g = gen()
    assert g["children"] == 36 and g["last"]["children"] == 36 and g["last"]["kept"] == 25, g
    assert "not a generator" in refused("run_generator", {"id": MT})
    call("undo")
    call("undo")
    # [KIT_BUILD_SLICED] (4z37p) a build across ticks: the answer as it
    # ends, as one call's
    call("put_type", {"name": "slowgen", "source": SLOWGEN})
    t = call("place", {"type": "local/slowgen", "pos": [44, 1, 40]})
    G = placed(t)
    assert "built %d again: 3 children (0 kept, 3 new, 0 gone)" % G in t, t
    t = call("run_generator", {"id": G, "params": {"n": 2}})
    assert "ran %d's local/slowgen, n 2, built %d again: 2 children (2 kept, 0 new, 1 gone)" % (G, G) in t, t
    g = [g for g in state().get("generators", []) if g["id"] == G][0]
    assert g["children"] == 2 and "building" not in g, g
    ended = re.findall(r"Entity %d's build ended: (\d+) slices" % G, open(out + "/srv.log", errors="replace").read())
    assert len(ended) == 2 and min(map(int, ended)) >= 2, ended
    print("  a build across ticks (%s slices): its agent answered as it ended" % ", ".join(ended))
    call("undo")
    call("undo")
    call("undo")
elif phase == "goals":
    rpc("initialize", init)
    T = s["T"]
    w = json.loads(call("get_goal_warnings"))
    for l in w:
        print("   |", l)
    names = [l for l in w if "still on a default name" in l]
    assert len(names) == 1 and str(T[3]) in names[0] and str(T[0]) not in names[0], names
    assert any(l.startswith("scene attic: no way in") for l in w), w
    assert not any(l.startswith("scene moon") for l in w), w
    assert "kit/timer: 1 of 4 have no link out (the others do): %d" % T[3] in w, w
    # [KIT_SIDE_SCENERY] (3) a side view's clipped scenery: the place's and
    # the move's answers, then a level line
    call("switch_scene", {"name": "attic"})
    call("place", {"type": "kit/controls", "pos": [0, 0, 0], "on": "scene",
        "params": {"camera": "side"}})
    CLIP = "wholly in front of the side view's clip (z "
    r = call("place", {"type": "kit/part", "pos": [0, 1, -5]})
    P1 = placed(r)
    assert ("Entity %d is " % P1) + CLIP in r and "; it reaches -4.5), never drawn" in r, r
    r = call("place", {"type": "kit/part", "pos": [2, 1, 0]})
    P2 = placed(r)
    assert CLIP not in r, r
    r = call("move", {"id": P2, "pos": [2, 1, -5]})
    assert ("Entity %d is " % P2) + CLIP in r, r
    w = json.loads(call("get_goal_warnings"))
    for l in w:
        print("   |", l)
    assert any(l.startswith("scene attic: 2 entities " + CLIP) and
        l.endswith(": %d, %d" % (P1, P2)) for l in w), w
    call("move", {"id": P2, "pos": [2, 1, 0]})
    w = json.loads(call("get_goal_warnings"))
    assert any(l.startswith("scene attic: 1 entities " + CLIP) and
        l.endswith(": %d" % P1) for l in w), w
    # [KIT_LINK_DROPPED] a value linked into a text with no {value}: the
    # link's answer, the text edit's, get_goal_warnings; none with {value:int}
    UT = placed(call("place", {"type": "kit/ui_text", "pos": [0, 0, 0],
        "params": {"text": "Lives"}}))
    C = placed(call("place", {"type": "kit/counter", "pos": [4, 1, 0]}))
    DROP = "entity %d takes value, but its text has no {value} (kit/ui_text, linked from %d)" % (UT, C)
    r = call("link", {"id": C, "output": "changed", "to": UT, "input": "value"})
    assert DROP in r, r
    assert any(l.startswith(DROP) for l in json.loads(call("get_goal_warnings"))), DROP
    r = call("set_param", {"id": UT, "param": "text", "value": "Lives {value:int}"})
    assert "takes value" not in r, r
    assert not any("takes value" in l for l in json.loads(call("get_goal_warnings")))
    r = call("set_param", {"id": UT, "param": "text", "value": "Lives"})
    assert DROP in r, r
    call("undo")
elif phase == "history":
    rpc("initialize", init)
    h = json.loads(call("get_history"))
    for x in h[-6:]:
        print("   |", x)
    mine = [x["what"] for x in h if x["by"] == "kitboss's agent"]
    for w in ("the type local/hub changed", "placed kit/timer", "linked %d.pong -> \"target\"" % s["H"],
            "renamed %d to target" % s["WT"]):
        assert any(w in x for x in mine), (w, mine)
    assert all(re.match(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$", x["time"]) and
        x["where"] == "in the main round" for x in h), h[:3]
    assert json.loads(call("get_history", {"limit": 2})) == h[-2:]
    assert json.loads(call("get_history", {"since": "2999-01-01T00"})) == []
    assert json.loads(call("get_history", {"since": 0, "limit": 200}))[-len(h):] == h
    assert "since: a time" in refused("get_history", {"since": "yesterday"})
elif phase == "zones":
    # [KIT_ZONE_SHAPES] a body put where local/zprobe's params say
    rpc("initialize", init)
    to_start()
    call("new_scene", {"name": "zones"})
    for name, src in (("zprobe", ZPROBE % ""), ("zwalk", ZPROBE % ', zone = "box"'),
            ("zhaz", HAZ), ("zgem", GEM), ("zpgem", PGEM)):
        call("put_type", {"name": name, "source": src})
    d = {t["name"]: t for t in rpc("tools/list")["result"]["tools"]}["put_type"]["description"]
    for w in ('c:params_of(type)', 'or "look" (the entity\'s own look', 's.spheres = {{x, y, z, r}...}',
            'movement.zone = "box"',
            # [KIT_REPORT_1122] on_timer's player
            'on_timer(c, name, player) (player: "player:<id>" when c:after(s, name, {player = by}) set it'):
        assert w in d, (w, d)
    call("place", {"type": "kit/spawner", "pos": [0, 2, 0], "params": {"players": True}})
    CT = placed(call("place", {"type": "kit/controls", "pos": [0, 0, 0], "on": "scene",
        "params": {"movement": "local/zprobe"}}))
    PR = placed(call("place", {"type": "local/zprobe", "pos": [0, 0, 0], "on": "scene"}))
    PW = placed(call("place", {"type": "local/zwalk", "pos": [0, 0, 0], "on": "scene"}))
    # A U: its notch (x 1 to 2, y 1 to 3) inside its box, outside its outline
    U = [[0, 0], [3, 0], [3, 3], [2, 3], [2, 1], [1, 1], [1, 3], [0, 3]]
    P = placed(call("place", {"type": "kit/polygon", "pos": [20, 1, 0], "params": {"points": U}}))
    call("add_component", {"id": P, "type": "local/zhaz"})
    G = placed(call("place", {"type": "local/zgem", "pos": [60, 1, 0]}))
    def comp(i, c):
        return entity(i)["components"][c]
    def wait(f, what, secs=10):
        for k in range(secs * 2):
            v = f()
            if v:
                return v
            time.sleep(0.5)
        raise AssertionError("not in %d s: %s" % (secs, what))
    # get_state: each zone's kind and shape
    z = comp(P, 1)["zone"]
    assert z["kind"] == "look" and z["shape"] == "polygon" and z["points"] == 8 and \
        z["depth"] == 1 and z["lo"] == [20, 1, -0.5] and z["hi"] == [23, 4, 0.5], z
    z = comp(G, 0)["zone"]
    assert z["kind"] == "box" and z["shape"] == "cells" and z["cells"] == [1, 1, 1] and \
        z["lo"] == [59.5, 0.5, -0.5] and z["hi"] == [60.5, 1.5, 0.5], z
    assert call("start") == "Running"
    # (1) c:params_of: the polygon's points (its copy written: nothing
    # changed), a reshape's at once; none of a type not there
    def read(pts):
        call("try_input", {"id": P, "input": "read"})
        st = wait(lambda: (lambda x: x if x.get("pts") == pts else None)(
            comp(P, 1).get("state", {})), "the hazard reading %s" % pts)
        assert st["door"] is False, st
    read(U)
    U2 = U[:5] + [[1.5, 0.5]] + U[5:]
    call("set_param", {"id": P, "param": "points", "value": U2})
    read(U2)
    call("set_param", {"id": P, "param": "points", "value": U})
    print("   params_of: the polygon's points, again after a reshape")
    # The body, by its movement's params; its place (the feet a cell's
    # middle up) and its shape as play_input answers them
    said, body = join()
    assert body["scene"] == "zones", body
    def at(x, y):
        def there():
            b = played({"seconds": 0.1})
            return b if max(abs(u - v) for u, v in zip(b["pos"], (x, y + 0.5, 0))) < 0.011 else None
        return wait(there, "the body at %s, %s" % (x, y))
    def put(mv, x, y, **kw):
        call("set_param", {"id": mv, "params": dict(x=x, y=y, **kw)})
        return at(x, y)
    def still(i, c, n, out):
        played({"seconds": 0.3})
        st = comp(i, c)["state"]
        assert (st["n"], st["out"]) == (n, out), (i, st, n, out)
    def comes(i, c, n, out):
        wait(lambda: (lambda st: (st["n"], st["out"]) == (n, out))(comp(i, c)["state"]),
            "entity %d's zone: %d in, %d out" % (i, n, out))
    # (2) zone = "look" on the U: its notch is not in it, its outline is
    b = put(PR, 21.5, 2.5)
    assert b["shape"] == {"kind": "point"}, b
    still(P, 1, 0, 0)
    put(PR, 20.5, 2)
    comes(P, 1, 1, 0)
    z = comp(P, 1)["zone"]
    assert len(z["inside"]) == 1 and z["inside"][0].startswith("player:"), z
    # moved: the zone with it at once (out), then in where it is now
    call("move", {"id": P, "pos": [40, 1, 0]})
    comes(P, 1, 1, 1)
    assert comp(P, 1)["zone"]["lo"] == [40, 1, -0.5]
    put(PR, 40.5, 2)
    comes(P, 1, 2, 1)
    put(PR, 0, 2)
    comes(P, 1, 2, 2)
    # under a kit/parallax layer: never met
    PX = placed(call("place", {"type": "kit/parallax", "pos": [40, 1, 0]}))
    call("set_parent", {"id": P, "parent": PX})
    z = comp(P, 1)["zone"]
    assert z.get("note") == "under a kit/parallax layer: never met", z
    put(PR, 40.5, 2)
    still(P, 1, 2, 2)
    put(PR, 0, 2)
    print("   zone = \"look\": the U's outline met, its notch not; moved with it; not under a layer")
    # (3) a box zone (the gem's cells, x 59.5 to 60.5) by a wheel, the point
    # outside; the point as before; a walker by its body box
    put(PR, 59.2, 0.6)
    still(G, 0, 0, 0)
    b = put(PR, 59.2, 0.6, wheels=True)
    comes(G, 0, 1, 0)
    sh = played({"seconds": 0.1})["shape"]
    assert sh == {"kind": "spheres", "spheres": [[58.6, 0.96, 0, 0.36], [59.8, 0.96, 0, 0.36]]}, sh
    put(PR, 0, 2, wheels=False)
    comes(G, 0, 1, 1)
    put(PR, 59.8, 0.6)
    comes(G, 0, 2, 1)
    put(PR, 0, 2)
    comes(G, 0, 2, 2)
    call("set_param", {"id": PW, "params": {"x": 59.25, "y": 0.6}})
    call("set_param", {"id": CT, "param": "movement", "value": "local/zwalk"})
    at(59.25, 0.6)
    comes(G, 0, 3, 2)
    sh = played({"seconds": 0.1})["shape"]
    assert sh == {"kind": "box", "lo": [58.951, 0.601, -0.299], "hi": [59.549, 1.599, 0.299]}, sh
    print("   a gem met by a wheel (its point outside), by the point, by a walker's box")
    call("set_param", {"id": CT, "param": "movement", "value": "local/zprobe"})
    put(PR, 0, 2)
    # [KIT_CLIENT_REACT] (5) a polygon's surface and friction (its params, in
    # get_state) in what the server's step meets: the probe's surface output
    SP = placed(call("place", {"type": "kit/polygon", "pos": [-20, 0, 0], "params": {
        "points": [[0, 0], [2, 0], [2, 1], [0, 1]], "surface": "spikes", "friction": 0.5}}))
    pp = comp(SP, 0)["params"]
    assert pp["surface"] == "spikes" and pp["friction"] == 0.5, pp
    # (its circle round the feet at 1.1, r 0.3: in the top at 1 by 0.2, the
    # body itself over it)
    call("set_param", {"id": PR, "params": {"x": -19, "y": 1.1}})
    def touched(want):
        ev = [e for e in played({"seconds": 0.3})["events"] if e["output"] == "surface"]
        return ev if ev and ev[-1].get("last_value", ev[-1].get("value")) == want else None
    wait(lambda: touched("spikes 0.5"), "the step meeting the spikes")
    call("set_param", {"id": SP, "params": {"surface": "", "friction": 1}})
    wait(lambda: touched("polygon 1"), "the step meeting a plain polygon")
    put(PR, 0, 2)
    print("   a polygon's surface and friction in the server's step: spikes 0.5, none: polygon 1")
    # (6) a polygon gem's `when` (scaled about its point, moved up) its zone's
    # too: the body met by the whole one, not by the taken one
    PG = placed(call("place", {"type": "local/zpgem", "pos": [-40, 1, 0]}))
    z = comp(PG, 0)["zone"]
    assert z["shape"] == "polygon" and z["lo"] == [-41, 1, -0.5] and z["hi"] == [-39, 3, 0.5], z
    put(PR, -39.2, 1)
    comes(PG, 0, 1, 0)
    call("try_input", {"id": PG, "input": "take"})
    comes(PG, 0, 1, 1)
    z = comp(PG, 0)["zone"]
    assert z["lo"] == [-40.25, 2, -0.5] and z["hi"] == [-39.75, 2.5, 0.5], z
    call("try_input", {"id": PG, "input": "back"})
    comes(PG, 0, 2, 1)
    put(PR, 0, 2)
    print("   a polygon gem's when: its zone shrunk and moved with its look, whole again")
    # (10) out of play (a kit/lobby's lobby): the server's step's i.out_of_play
    # (the probe 10 up), back in play down again; (9) keep_own_body: the
    # server's line (the clients': util/kit_bike_check.sh)
    LB = placed(call("place", {"type": "kit/lobby", "pos": [0, 1, 0],
        "params": {"keep_own_body": True}}))
    call("try_input", {"id": LB, "input": "lobby", "as": "me"})
    at(0, 12)
    call("try_input", {"id": LB, "input": "play", "as": "me"})
    at(0, 2)
    srv = open(out + "/srv.log", errors="replace").read()
    assert "kitboss's agent is out of play (a lobby), their own body kept" in srv, \
        [l for l in srv.splitlines() if "out of play" in l][-3:]
    print("   out of play: i.out_of_play in the server's step; keep_own_body's line")
    assert "Your body is gone" in call("play_leave")
    call("stop")
elif phase == "top_down":
    # [KIT_TOP_DOWN] kit/controls' plane horizontal; kit/polygons placed lying
    # flat (place's pitch): a wall across z 3.5...4.5, a floor patch
    rpc("initialize", init)
    to_start()
    call("new_scene", {"name": "top"})
    d = {t["name"]: t for t in rpc("tools/list")["result"]["tools"]}
    assert "w.horizontal" in d["put_type"]["description"], d["put_type"]["description"]
    assert "pitch" in d["place"]["inputSchema"]["properties"], d["place"]
    call("place", {"type": "kit/spawner", "pos": [0, 2, 0], "params": {"players": True}})
    call("place", {"type": "kit/controls", "pos": [0, 0, 0], "on": "scene",
        "params": {"plane": "horizontal", "camera": "top_down"}})
    WL = placed(call("place", {"type": "kit/polygon", "pos": [0, 2, 4], "pitch": 90,
        "params": {"points": [[-4, -0.5], [4, -0.5], [4, 0.5], [-4, 0.5]], "depth": 4}}))
    FL = placed(call("place", {"type": "kit/polygon", "pos": [0, 1, 0], "pitch": 90,
        "params": {"points": [[-2, -2], [2, -2], [2, 2], [-2, 2]], "depth": 0.1,
            "collision": False, "floor": True, "surface": "mud"}}))
    e = entity(WL)
    assert e.get("pitch") == 90, e
    p = entity(FL)["components"][0]["params"]
    assert p["floor"] is True and p["surface"] == "mud", p
    assert call("start") == "Running"
    said, body = join()
    # W (+z, the top_down camera's yaw 0) with Space: held at its height, stopped
    # by the flat wall's edge (z 3.5, the walker's r 0.45)
    b = played({"keys": ["W", "Space"], "seconds": 2})
    assert b["pos"][1] == b["from"][1] and abs(b["pos"][2] - 3.05) < 0.01, b
    print("   the body held at y %s, stopped by a flat wall at z %s" % (b["pos"][1],
        b["pos"][2]))
    assert "Your body is gone" in call("play_leave")
    call("stop")
elif phase == "client":
    # [KIT_CLIENT_REACT] client parts on the agent's own client (the
    # server's camera playing its body)
    rpc("initialize", init)
    to_start()
    cam = out + "/user/camera/workbench/client.log"
    def camlog():
        try:
            return open(cam, errors="replace").read()
        except FileNotFoundError:
            return ""
    call("new_scene", {"name": "cparts"})
    for name, src, cl in (("pp", PP, PP_CL), ("pq", PQ, PQ_CL), ("pf", PF, PF_CL),
            ("pmove", PMOVE, PMOVE_CL), ("pv", PV, "")):
        call("put_type", {"name": name, "source": src, "client": cl})
    d = {t["name"]: t for t in rpc("tools/list")["result"]["tools"]}
    assert "client part's first failure" in d["get_log"]["description"], d["get_log"]
    call("place", {"type": "kit/spawner", "pos": [0, 2, 0], "params": {"players": True}})
    call("place", {"type": "kit/controls", "pos": [0, 0, 0], "on": "scene",
        "params": {"movement": "local/pmove", "camera": "chase"}})
    call("place", {"type": "local/pmove", "pos": [0, 0, 0], "on": "scene"})
    EP = placed(call("place", {"type": "local/pp", "pos": [0, 1, 0]}))
    save(EP=EP)
    EQ = placed(call("place", {"type": "local/pq", "pos": [3, 1, 0]}))
    EF = placed(call("place", {"type": "local/pf", "pos": [4, 1, 0]}))
    EV = placed(call("place", {"type": "local/pv", "pos": [6, 1, 0]}))
    assert call("start") == "Running"
    # [KIT_BODY_VARS] (2) play_join names the body's by
    said, body = join()
    me = re.search(r"\. Your body is (player:\d+) \(its by: per_player state is "
        r"keyed by it", said[-1]).group(1)
    assert body["by"] == me, (body, me)
    # (7) the body's `by` is a player's: met by its zone, then tried as me;
    # its per_player state reaches its client
    def camsays(what, secs=20):
        until(lambda: what in camlog(), "the camera's log: " + what, secs)
    played({"seconds": 0.3})
    call("try_input", {"id": EP, "input": "set", "as": "me"})
    who = [v for o, v in tried(EP) if o == "who"]
    assert who == [me], (who, me)
    camsays("kit: entity %d's client part: got met %s" % (EP, who[0]))
    camsays("kit: entity %d's client part: got set %s" % (EP, who[0]))
    print("   the body is %s: met, tried as me, its own state on its client" % who[0])
    # (8) its client predicts its own body: the movement's draw gets the
    # predicted state (s.n, its steps' own), no other body there
    camsays("kit check: pmove draws a predicted body")
    assert "kit check: pmove draws a posed after a predicted body" not in camlog()
    # [KIT_BODY_VARS] (1) c:body_var: 16 keys on the body, the 17th refused;
    # in get_state's round.bodies, play_input's body and the state its client
    # predicts from; bad keys and values err, a player not here refused;
    # cleared
    call("try_input", {"id": EV, "input": "fill", "as": "me"})
    def bodies():
        return state(ids=[])["round"].get("bodies", {})
    b = until(lambda: len(bodies().get(me, {}).get("vars", {})) == 16 and bodies()[me],
        "16 body vars in get_state")
    assert b == {"name": body["name"], "vars": {"k%d" % k: k for k in range(1, 17)}}, b
    assert played({"seconds": 0.2})["vars"]["k16"] == 16
    camsays("kit check: pmove's predicted state has vars k1 1")
    for v in range(1, 8):
        call("try_input", {"id": EV, "input": "bad", "value": v, "as": "me"})
    call("try_input", {"id": EV, "input": "nobody", "as": "me"})
    def vlog():
        l = json.loads(call("get_log", {"id": EV}))
        ok = (sum("body_var: a key of 1 to 32 letters" in x for x in l) == 3 and
            sum("body_var: a value is a number, a boolean" in x for x in l) == 4 and
            any("body_var player:999999 k1 refused: no player" in x for x in l))
        return l if ok else (time.sleep(0.3) and None)
    l = until(vlog, "body_var's refusals in its log")
    assert any(("body_var %s k17 refused: 16 keys per body at most" % me) in x for x in l), l
    assert len(bodies()[me]["vars"]) == 16, bodies()
    call("try_input", {"id": EV, "input": "clear", "as": "me"})
    until(lambda: me not in bodies(), "the body vars cleared")
    assert "vars" not in played({"seconds": 0.2})
    print("   body vars on %s: 16 set (the 17th refused), in get_state, play_input "
        "and its predicted state; 3 bad keys, 4 bad values, a player not here refused; "
        "cleared" % me)
    # (2) kit.shared: pp's part wrote it, pq's read it
    camsays("kit: entity %d's client part: shared pp %d" % (EQ, EP))
    # [KIT_API_1] (item 3) kit.editor is no part's: nil, but kit.internal's
    camsays("kit: entity %d's client part: outside nil, internal function" % EQ)
    # (4) pf's on_add failed on this client: in its log, which client said
    # (the camera's, as it came into the scene still, before it played)
    camsays("kit: entity %d's client part on_add: local/pf.client:1: pf fails on purpose" % EF)
    def failed():
        l = [x for x in json.loads(call("get_log", {"id": EF})) if "failed on" in x]
        return l or (time.sleep(0.3) and None)
    l = until(failed, "pf's failure in its log")
    assert len(l) == 1 and re.search(r"the client part of local/pf: on_add failed on "
        r"(the server's camera|kitboss's agent's client): local/pf\.client:1: pf fails on purpose$",
        l[0]), l
    print("   pf entity %d: %s" % (EF, l[0]))
    # [KIT_API_1] (item 10) pq's part uses kit.internal, and the zones
    # phase's kit/parallax is an experimental type: export_template's
    # warning, as publishing's, names both (one call: this token's minute
    # is near its 120 with restore's and back's polls)
    w = json.loads(call("export_template")).get("warning", "")
    assert w.startswith("Uses experimental parts of Kit") and \
        ".internal (types/pq.client.lua)" in w and "kit/parallax" in w, w
    print("   export_template: " + w)
elif phase == "client_end":
    # (after kitboss's editor Log showed pf's failure)
    rpc("initialize", init)
    assert "Your body is gone" in call("play_leave")
    call("stop")
    call("switch_scene", {"name": s["main"]})
elif phase == "stop_play":
    # [KIT_REPORT_1123] (4z37zzd) playing as the server stops: its body's
    # by and its per_player entry (pp's got) before
    rpc("initialize", init)
    call("switch_scene", {"name": "cparts"})
    if not state(ids=[])["running"]:
        assert call("start") == "Running"
    said, body = join()
    me = body["by"]
    # (an empty Lua table comes as [] until the entry is set; the body in
    # pp's zone first: its on_enter's "met" would overwrite an early "set")
    until(lambda: (entity(s["EP"])["components"][0].get("state", {}).get(
        "got") or {}).get(me) == "met " + me, "the body's entry in pp's got met")
    call("try_input", {"id": s["EP"], "input": "set", "as": "me"})
    until(lambda: (entity(s["EP"])["components"][0].get("state", {}).get(
        "got") or {}).get(me) == "set " + me, "the body's entry in pp's got")
    save(AB=me)
    print("   playing as %s, pp's got %s, at the stop" % (me, entity(s["EP"])))
elif phase == "rejoin":
    # (after the restart) a new body; the old one's entry gone at the load
    rpc("initialize", init)
    call("switch_scene", {"name": "cparts"})
    said, body = join()
    assert body["by"] != s["AB"], ("the body of before the stop again", body)
    got = entity(s["EP"])["components"][0].get("state", {}).get("got", {})
    assert s["AB"] not in got, ("its entry kept over the stop", got)
    assert "Your body is gone" in call("play_leave")
    print("   after the restart %s, not %s; pp's got %s" % (body["by"], s["AB"], got))
elif phase == "heightmap":
    rpc("initialize", init)
    to_start()
    call("switch_scene", {"name": s["main"]})
    call("place", {"type": "kit/terrain", "pos": [0, 1, 0], "params": {"biome": "grassland",
        "generator": "noise", "height": 3, "level": 3, "surface": "heightmap"}})
elif phase == "checkpoint":
    rpc("initialize", init)
    call("checkpoint", {"name": "flat"})
elif phase in ("restore", "back"):
    rpc("initialize", init)
    name = "flat" if phase == "restore" else "before restore flat"
    def restored():
        r = rpc("tools/call", {"name": "restore_checkpoint", "arguments": {"name": name}})["result"]
        text = r["content"][0]["text"]
        if r["isError"]:
            assert "wait for their load" in text, text
            return None
        return text
    text = until(restored, "the restore")
    print("  restore_checkpoint ->", text[:400])
    m = re.search(r", 1 heightmaps generated again under its (\d+) edited samples", text)
    assert m and (int(m.group(1)) == 0) == (phase == "restore"), text
    if phase == "back":
        h = json.loads(call("get_history", {"limit": 200}))
        assert any(x["by"] == "kitboss" and x["what"] == "terrain: raise" for x in h), h[-8:]
        assert any(x["what"] == "restored checkpoint \"flat\"" for x in h), h[-8:]
print("ok: %s (%d calls)" % (phase, n))
PY
mcp() # <phase>: the MCP client's phase; its output in $t/mcp_<phase>.log
{
	# (the builder's calls over three tokens, each under its 120 a minute; an
	# agent's scene is its token's: heightmap's switch_scene after goals')
	local k=$tok
	case $1 in play|state|goals|history|top_down|heightmap|checkpoint) k=$tok2 ;;
		types|links|stop_play|rejoin) k=$tok3 ;;
		zones) k=$adm ;; esac
	python3 -I "$t/mcp.py" "$1" "$url" "$k" "$adm" "$t" "$V" > "$t/mcp_$1.log" 2>&1 ||
		fail "the MCP phase $1: $(tail -5 "$t/mcp_$1.log") ($t/mcp_$1.log, $SL)"
	cat "$t/mcp_$1.log"
}
for p in tools types links play state goals history zones top_down client; do
	mcp $p
done
# 10. [KIT_CLIENT_REACT] (4) pf's failure on the agent's client in kitboss's
# editor Log, the entity selected
EF=$(grep -aoP '^   pf entity \K[0-9]+' "$t/mcp_client.log")
[ -n "$EF" ] || fail "no pf entity in $t/mcp_client.log"
step 10 "kit editor: log of $EF: .*the client part of local/pf: on_add failed on (the server's camera|kitboss's agent's client): .*pf fails on purpose" \
	"frames 2" 'event kit_edit {"op": "focus", "sel": '$EF'}'
cmd "frames 2" 'event kit_edit {"op": "focus", "sel": 0}'
mcp client_end
echo "ok: client parts on the agent's client: its by, its per_player state, its predicted body, kit.shared, a failure in get_log and the editor's Log"
grep -aqE "kitboss's agent tries entity [0-9]+'s ping null as kitboss \(player:[0-9]+\)" "$SL" ||
	fail "no try as kitboss in $SL"
echo "ok: tools listed by the token; edit_type, a client part kept, a param's default; links by name; try_input as; press; filters; level warnings; history; zones by shape"

# 8. A heightmap's samples restored
# (each map generated in the server's call: its line before the answer)
m=$(mark "$SL")
mcp heightmap
await "$SL" "$m" 10 "heightmap: generated 64x64"
mcp checkpoint
column 10 10; h0=$H
step 10 "kit editor: terrain: raise" "frames 2" \
	'event kit_edit {"op": "terrain", "tool": "raise", "x": 10, "y": 0, "z": 10, "size": 2, "strength": 5, "stroke": 1}'
column 10 10; h1=$H
awk -v a="$h0" -v b="$h1" 'BEGIN { exit !(b > a + 0.5) }' ||
	fail "the raise: $h0 -> $h1 ($CL)"
m=$(mark "$SL")
mcp restore
await "$SL" "$m" 10 "heightmap: generated 64x64"
column 10 10; h2=$H
[ "$h2" = "$h0" ] || fail "restored: the sample at $h2, the checkpoint's $h0 (raised $h1) ($CL)"
m=$(mark "$SL")
mcp back
await "$SL" "$m" 10 "heightmap: generated 64x64"
column 10 10; h3=$H
[ "$h3" = "$h1" ] || fail "restored back: the sample at $h3, not $h1 ($CL)"
echo "ok: the heightmap's sample $h0, raised $h1, restored $h2, back $h3"

cmd "sync 2000" quit
exec 3>&-
wait $CLIENT 2>/dev/null
CLIENT=$SERVER_PID

# [KIT_REPORT_1123] (4z37zzd) The server stopped while the agent plays: its
# body (a guest's) is not in the save, its per_player entry dropped at the
# load, and the next play_join plays a new one
mcp stop_play
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
python3 -I - "$t/user/apps/workbench/saves/world/save.sqlite" <<'PY' || fail "the save at the stop ($t)"
import json, sqlite3, sys
db = sqlite3.connect(sys.argv[1], timeout=10)
v = db.execute("select value from store where store = 'kit' and key = 'runtime'").fetchone()[0]
rt = json.loads(v if isinstance(v, str) else v.decode())
assert "kitboss's agent" not in rt["players"], rt["players"]
print("ok: the save's players at the stop: %s, next_player %s" % (sorted(rt["players"]), rt.get("next_player")))
PY
SL=$t/srv2.log
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
	--sim-rate "$CHECK_RATE" || fail "the server did not come up again ($SL)"
CHECK_PIDS+=($SERVER_PID)
CLIENT=$SERVER_PID
url=http://localhost:$SERVER_PORT/api/v1/mcp
await "$SL" 0 30 "per_player state: [0-9]+ entries of bodies not here dropped"
mcp rejoin
echo "ok: the agent's body at a stop not saved, its entry dropped at the load, the next play_join a new body"
for k in "${tok#bat_}" "${tok2#bat_}" "${tok3#bat_}" "${adm#bat_}"; do
	grep -rqaF "$k" "$t"/*.log && fail "a token in a log"
done
echo "PASS: an agent's tools: hidden by the token, edit_type, put_type keeping the client part, a new param's default, links by name, try_input as nobody/a player/its body, play_join held while the camera starts or moves, the screen's texts, play_input's press and its repeats in one entry and muted, get_state's filters, the level warnings, get_history, a checkpoint's heightmap restored, a body played at a stop not saved and a new one after it"
