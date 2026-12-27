#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~3 min (2026-12-27)
# covers: builtin/kit/kit.cpp builtin/kit/kit_origins.h builtin/kit/kit_packages.h builtin/kit/kit_build_edit.h builtin/kit/kit_agents.cpp builtin/kit/kit_agents_checkpoints.h builtin/kit/module.h builtin/kit/client_lua/editor.lua
# [KIT_DRAFT_TYPES] A draft's own custom types. One Workbench server;
# kitboss (the admin, in edit mode) and kitbob (a player) in it on a headless
# weston's Xwayland of the check's own, and kitboss's agent through MCP. The
# game, Running: a local/tick a timer counts by 1, a local/aside nothing uses
# and a local/doomed placed once.
#   1. apart: the agent's draft puts a local/tick counting by 1000 and a new
#      local/fresh: each round counts by its own, get_type and list_types by
#      where they are asked, the diff names both, the save's rows as before;
#   2. client: kitboss goes into the draft: their client has its client
#      parts, kitbob's the game's; back out, the game's again, local/fresh's
#      gone; into it again;
#   3. undo and delete in the draft: the game's untouched; a check: true in it
#      starts none of the game's types anew; a prefab package is not
#      published from it, and an export of it says so;
#   4. follow: a put in the game reaches the draft for local/aside, not for
#      local/tick, which it changed; a change undone in the draft after the
#      game changed (or deleted) the type: the game's present one there;
#   5. runaway: an endless handler in the draft: a new box there, the game's
#      not restarted and counting on;
#   6. prefab: one with a changed type is not saved in the draft; without, it is;
#   7. publish: local/tick, changed in the game since, refuses it, named with
#      who beside a goal warning; anyway: the draft's types and entities in the
#      game, in the save and on kitbob's client, what it went over named;
#      local/doomed, deleted in the draft and placed in the
#      game since, stays and is named; one undo takes all back, a parameter the
#      draft's file did not take too (as of a plain put); two
#      types, one over the game's 64: neither is in it; one for one at 64 is;
#   8. leave: a draft's change goes with it, and the next draft's own types
#      wait a moment; a server killed right after a publish that deletes a type
#      with its entity, and after a delete_type in the game, loads the game;
#   9. the editor: New type says it is saved in the draft only (type.png);
#      Publish over a type changed in the game asks, naming it (clash.png),
#      Cancel leaves both as they are, Publish anyway puts it.
# simplified: which frame a client swaps a part in is not looked at
#   util/kit_draft_types_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xclip; do
	command -v $c > /dev/null || skip "no $c"
done
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_draft_types; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_JOIN_PASSWORD=checkpass12
check_build
sock=buildat-dtypes-$$
weston --backend=headless --xwayland --socket=$sock --width=1100 \
	--height=800 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
SL=$t/srv.log CL=$t/boss.log BL=$t/bob.log FD=3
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
cmd() { printf '%s\n' "$@" >&$FD; }
step() # <seconds> <regex in kitboss's log> <command>...
{
	local s=$1 re=$2 m
	shift 2
	m=$(mark "$CL")
	cmd "$@"
	await "$CL" "$m" "$s" "$re"
}
server()
{
	start_server "$SL" "Listening at" 300 auto \
		bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
		--sim-rate "$CHECK_RATE" || fail "the server did not come up ($SL)"
	CHECK_PIDS+=($SERVER_PID)
	url=http://localhost:$SERVER_PORT/api/v1/mcp
}
server
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
client() # <name>: its commands from the fifo $t/<name>.cmd, its log $t/<name>.log
{
	mkfifo "$t/$1.cmd"
	sleep 900 > "$t/$1.cmd" &
	CHECK_PIDS+=($!)
	DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_JOIN_NAME=kit$1 \
		timeout 600 bin/buildat -C "$t/client_cache_$1" -D "$t/cu_$1" \
		-s localhost:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c - \
		< "$t/$1.cmd" > "$t/$1.log" 2>&1 &
	CHECK_PIDS+=($!)
}
BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 \
	BUILDAT_JOIN_ADMIN="setting open_registration on" client boss
BOSS=$! CLIENT=$!
exec 3> "$t/boss.cmd"
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 120 "player physics enabled"
step 10 "pause: the menu shown" "frames 3" "keypress Escape"
step 10 "accounts: agents: 0 tokens, on" "frames 3" 'click Button "My account*"' \
	"frames 5" 'click Button "Connect an agent..."'
step 10 "accounts: agents: a token made, builder" "frames 3" \
	'click Button "Make a token..."' "frames 3" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
for i in $(seq 50); do
	tok=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
	[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] && break
	sleep 0.2
done
[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] || fail "kitboss's builder token: $tok"
cmd "frames 3" 'click Button "Done"'
step 10 "pause: the menu shown" "keypress Escape"
step 10 "pause: the menu closed" "frames 3" "keypress Escape"
step 10 "kit editor: edit mode on" "frames 3" 'event kit_edit {"op": "mode", "on": true}'
BUILDAT_JOIN_CREATE=1 client bob
BOB=$!
exec 4> "$t/bob.cmd"
await "$BL" 0 120 "Joined as kitbob"
await "$BL" 0 60 "player physics enabled"
echo "ok: kitboss in edit mode, their builder token, kitbob"

cat > "$t/mcp.py" <<'PY'
import glob, json, os, re, signal, sqlite3, sys, time, urllib.error, urllib.request
phase, url, tok, out = sys.argv[1:5] # (and the server's pid)
def post(msg):
    h = {"Content-Type": "application/json",
         "Accept": "application/json, text/event-stream",
         "Authorization": "Bearer " + tok}
    req = urllib.request.Request(url, data=json.dumps(msg).encode(), headers=h,
        method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
n = 0
def rpc(method, params=None):
    global n
    n += 1
    m = {"jsonrpc": "2.0", "id": n, "method": method}
    if params is not None:
        m["params"] = params
    # (a token's 120 calls a minute: waited out)
    for i in range(70):
        s, b = post(m)
        if s != 429 and not (s == 200 and "calls a minute: wait" in b):
            break
        time.sleep(1)
    assert s == 200, (method, s, b)
    return json.loads(b)
def call(name, args={}, error=False):
    for i in range(30):
        r = rpc("tools/call", {"name": name, "arguments": args})["result"]
        text = r["content"][0]["text"]
        # (a draft's own types soon after another's: waited out)
        if error or "got types of its own a moment ago" not in text:
            break
        time.sleep(1)
    assert r["isError"] == error, (name, args, text[:800])
    print(" ", name, json.dumps(args)[:200], "->", text[:300])
    return text
def refused(name, args={}):
    return call(name, args, True)
def tried(name, args={}):
    r = rpc("tools/call", {"name": name, "arguments": args})["result"]
    print(" ", name, json.dumps(args)[:200], "->", r["content"][0]["text"][:600])
    return r["content"][0]["text"]
def want(ok, what):
    assert ok, what
def until(f, what, secs=10):
    for i in range(secs * 5):
        v = f()
        if v:
            return v
        time.sleep(0.2)
    raise AssertionError("not in %d s: %s" % (secs, what))
def placed(text):
    return int(re.search(r"placed \S+ (\d+)", text).group(1))
def state(main=False):
    return json.loads(call("get_state", {"main": True} if main else {}))
def ids(main=False):
    return {e["id"] for e in state(main)["entities"]}
def count(i, main=False):
    e = [e for e in state(main)["entities"] if e["id"] == i][0]
    return e["components"][0].get("state", {}).get("n", 0)
def size(i, main=False):
    e = [e for e in state(main)["entities"] if e["id"] == i][0]
    return e["components"][0].get("params", {}).get("size")
def goes_by(i, by, main=False):
    """It counts on by that much a tick"""
    c = count(i, main)
    m = until(lambda: (lambda v: v != c and v)(count(i, main)), "%d counting" % i)
    assert m > c and (m - c) % by == 0 and (by > 1 or m - c < 100), (i, main, by, c, m)
def source(name):
    return json.loads(call("get_type", {"type": name}))["source"]
def listed():
    return {t["type"] for t in json.loads(call("list_types"))}
def rows():
    """The save's custom types"""
    got = {}
    for f in glob.glob(out + "/user/**/save.sqlite", recursive=True):
        db = sqlite3.connect("file:%s?mode=ro" % f, uri=True, timeout=10)
        for (tb,) in db.execute("select name from sqlite_master where type='table'").fetchall():
            if {"key", "value"} <= {c[1] for c in db.execute("pragma table_info(%s)" % tb)}:
                for k, v in db.execute("select key, value from %s where key like "
                        "'type:local/%%'" % tb).fetchall():
                    k, v = (x.decode() if isinstance(x, bytes) else x for x in (k, v))
                    got[k[len("type:local/"):]] = json.loads(v)["source"]
        db.close()
    return got
def saved():
    try:
        return json.load(open(out + "/ids.json"))
    except FileNotFoundError:
        return {}
def save(**kw):
    s = saved()
    s.update(kw)
    json.dump(s, open(out + "/ids.json", "w"))
def tick(by, body=""):
    return """return {
	version = 1,
	look = {shape = "box", size = 0.25, color = "#40e080", text = "n"},
	state = {n = {default = 0, shared = true}},
	inputs = {count = "none"},
	on_input = function(c)
		c.state.n = c.state.n + %d%s
	end,
}
""" % (by, body)
def part(what):
    return 'return {on_add = function(e) e:log("%s") end}\n' % what
# (n: how many times its file's own locals were made anew)
HELD = """local first = true
return {
	version = 1,
	state = {n = {default = 0}},
	inputs = {count = "none"},
	on_input = function(c)
		if first then
			c.state.n = c.state.n + 1
		end
		first = false
	end,
} -- %s
"""
DIAL = "return {version = 1, params = {%s}}\n"
SIZE = 'size = {type = "number", default = 1, min = 0, max = 9}'
PLAIN = 'return {version = 1, look = {shape = "box", size = 0.2}} -- %s\n'
rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
    "clientInfo": {"name": "kit_draft_types_check", "version": "1"}})
s = saved()
if phase == "setup":
    if state()["running"]:
        call("stop")
    call("put_type", {"name": "tick", "source": tick(1), "client": part("tick part A")})
    call("put_type", {"name": "aside", "source": PLAIN % "aside 1"})
    call("put_type", {"name": "doomed", "source": PLAIN % "doomed 1"})
    K = placed(call("place", {"type": "local/tick", "pos": [3, 1, 2]}))
    T = placed(call("place", {"type": "kit/timer", "pos": [3, 1, 4]}))
    call("set_param", {"id": T, "param": "interval", "value": 0.2})
    call("set_param", {"id": T, "param": "autostart", "value": True})
    call("link", {"id": T, "output": "tick", "to": K, "input": "count"})
    O = placed(call("place", {"type": "local/doomed", "pos": [6, 1, 2]}))
    call("put_type", {"name": "gone", "source": PLAIN % "gone 1"})
    call("put_type", {"name": "held", "source": HELD % 1})
    H = placed(call("place", {"type": "local/held", "pos": [3, 1, 8]}))
    call("link", {"id": T, "output": "tick", "to": H, "input": "count"})
    call("put_type", {"name": "dial", "source": DIAL % SIZE})
    L = placed(call("place", {"type": "local/dial", "pos": [3, 1, 10]}))
    call("set_param", {"id": L, "param": "size", "value": 5})
    for i in "xy":
        call("put_type", {"name": "kill_" + i, "source": PLAIN % "kill"})
    X = placed(call("place", {"type": "local/kill_x", "pos": [9, 1, 9]}))
    Y = placed(call("place", {"type": "local/kill_y", "pos": [9, 1, 10]}))
    assert call("start") == "Running"
    goes_by(K, 1)
    until(lambda: rows().get("tick") == tick(1), "the save's row")
    save(K=K, T=T, O=O, H=H, L=L, X=X, Y=Y)
elif phase == "apart":
    K = s["K"]
    was = rows()
    until(lambda: count(s["H"]) == 1, "local/held's first")
    call("draft")
    call("put_type", {"name": "held", "source": HELD % 2, "check": True})
    goes_by(K, 1, True)
    want(count(s["H"], True) == 1, "a check in the draft starts the game's type anew")
    assert "in this draft only" not in call("put_type", {"name": "tick", "source": tick(1000),
        "check": True})
    goes_by(K, 1)
    r = call("put_type", {"name": "tick", "source": tick(1000), "client": part("tick part B")})
    assert r.endswith(", 1 entities reloaded, in this draft only"), r
    r = call("put_type", {"name": "fresh", "source": PLAIN % "fresh 1", "client": part("fresh part")})
    assert r.endswith("in this draft only"), r
    F = placed(call("place", {"type": "local/fresh", "pos": [3, 1, 6]}))
    goes_by(K, 1000)
    goes_by(K, 1, True)
    assert source("tick") == tick(1000) and "local/fresh" in listed()
    d = json.loads(call("diff"))
    assert d["types"] == [{"name": "local/fresh", "change": "added"},
        {"name": "local/tick", "change": "changed"}], d
    assert rows() == was, rows()
    save(F=F)
    want("in a draft" in tried("publish_kit_package", {"name": "parts",
        "license": "MIT", "aitta": "https://127.0.0.1:9"}), "a package published from a draft")
    want("your draft" in json.loads(call("export_template")).get("of", ""), "a draft's export")
elif phase == "undo":
    K = s["K"]
    call("put_type", {"name": "tick", "source": tick(7000)})
    assert "Undone: the type local/tick changed" in call("undo")
    assert source("tick") == tick(1000)
    goes_by(K, 1000)
    # Deleted there: one nothing uses, and one once its entity there is gone
    assert "deleted, in this draft only" in call("delete_type", {"name": "aside"})
    assert "local/aside" not in listed()
    assert "Undone: the type local/aside" in call("undo")
    assert "local/aside" in listed()
    assert "is in use: entity %d has it" % s["O"] in refused("delete_type", {"name": "doomed"})
    call("delete", {"id": s["O"]})
    assert "in this draft only" in call("delete_type", {"name": "doomed"})
    assert "local/doomed" not in listed()
    assert rows()["doomed"] == PLAIN % "doomed 1"
    # (undone once the game has changed the one and deleted the other)
    call("put_type", {"name": "aside", "source": PLAIN % "aside mine"})
    call("put_type", {"name": "gone", "source": PLAIN % "gone mine"})
elif phase == "follow":
    # (kitboss put both in the game)
    assert "aside mine" in source("aside") and "gone mine" in source("gone")
    r = call("undo")
    want("as the game has it now" in r and "local/gone" not in listed(),
        "undone over a deleted one: " + r)
    r = call("undo")
    want("as the game has it now" in r and "aside 2" in source("aside"),
        "undone over a changed one: " + r)
elif phase == "followed":
    until(lambda: "aside 3" in source("aside"), "the game's aside in the draft")
    assert source("tick") == tick(1000)
    goes_by(s["K"], 1000)
    assert [t["name"] for t in json.loads(call("diff"))["types"]] == \
        ["local/doomed", "local/fresh", "local/tick"]
    assert "aside 3" in rows()["aside"] and "+ 10" in rows()["tick"], rows()
    goes_by(s["K"], 10, True)
elif phase == "runaway":
    call("put_type", {"name": "runs", "source": tick(1, "\n\t\twhile true do end")})
    R = placed(call("place", {"type": "local/runs", "pos": [6, 1, 6]}))
    call("try_input", {"id": R, "input": "count"})
    until(lambda: "A new box after: " in open(out + "/srv.log", errors="replace").read(),
        "the draft's new box", 30)
    goes_by(s["K"], 1000)
    goes_by(s["K"], 10, True)
    call("delete", {"id": R})
    call("delete_type", {"name": "runs"})
elif phase == "prefab":
    r = refused("save_prefab", {"ids": [s["K"]], "name": "ticks"})
    assert "it uses local/tick, which is changed in this draft only" in r and \
        "publish the draft first" in r, r
    call("save_prefab", {"ids": [s["T"]], "name": "timers"})
    names = [p["prefab"] for p in json.loads(call("list_prefabs"))]
    assert any("timers" in x for x in names) and not any("ticks" in x for x in names), names
elif phase == "publish":
    K, F, G = s["K"], s["F"], s["G"]
    game = rows()
    goal = placed(call("place", {"type": "kit/goal", "pos": [9, 1, 4]}))
    r = refused("publish")
    want("local/tick (changed by kitboss)" in r and "goal warnings" in r,
        "one refusal for both: " + r)
    call("delete", {"id": goal})
    r = refused("publish")
    assert "changed in the game too since your draft changed it: local/tick " \
        "(changed by kitboss); anyway: true" in r and "fresh" not in r, r
    call("put_type", {"name": "dial", "source": DIAL % ""})
    assert size(s["L"], True) == 5
    assert rows() == game and F not in ids(True)
    r = call("publish", {"anyway": True})
    assert "custom types" in r and "local/doomed is not deleted: " in r, r
    want("over the game's own since: local/tick (changed by kitboss)" in r,
        "what it went over: " + r)
    until(lambda: rows() == dict(game, tick=tick(1000), fresh=PLAIN % "fresh 1",
        dial=DIAL % ""), "the save's rows")
    assert size(s["L"], True) is None
    main = ids(True)
    assert F in main and G in main and s["O"] not in main, main
    goes_by(K, 1000, True)
    # The draft goes on, on the game's
    assert "types" not in json.loads(call("diff")) and "local/doomed" in listed()
    goes_by(K, 1000)
    call("leave_draft")
    goes_by(K, 1000)
    save(game=game)
elif phase == "unpublish":
    K, F, G = s["K"], s["F"], s["G"]
    r = call("undo")
    assert "Undone: " in r and "3 custom types put back" in r, r
    want(size(s["L"]) == 5, "a publish's undo: the parameter it dropped")
    assert rows() == s["game"], rows()
    assert not {"local/fresh"} & listed() and F not in ids() and s["O"] in ids()
    goes_by(K, 10)
    call("set_param", {"id": s["L"], "param": "size", "value": 6})
    call("put_type", {"name": "dial", "source": DIAL % ""})
    assert size(s["L"]) is None
    call("undo")
    want(size(s["L"]) == 6, "a put's undo: the parameter it dropped")
elif phase == "fill":
    # Two short of the 64 there may be, the draft's two taking those
    for i in range(62 - len(rows())):
        call("put_type", {"name": "fill_%d" % i, "source": PLAIN % "fill"})
    call("draft")
    call("put_type", {"name": "last_a", "source": PLAIN % "a"})
    call("put_type", {"name": "last_b", "source": PLAIN % "b"})
    call("place", {"type": "local/last_a", "pos": [9, 1, 6]})
elif phase == "full":
    was = rows()
    main = ids(True)
    assert len(was) == 63, len(was)
    r = refused("publish")
    want("it would make 65 custom types, 64 at most (nothing changed)" in r, r)
    call("leave_draft")
    assert rows() == was and not {"local/last_a", "local/last_b"} & listed() and ids() == main
    # One for one with all 64
    call("put_type", {"name": "fill_64", "source": PLAIN % "fill"})
    was = rows()
    call("draft")
    call("delete_type", {"name": "fill_0"})
    call("put_type", {"name": "swapped", "source": PLAIN % "swapped"})
    want("2 custom types" in tried("publish"), "one for one at 64")
    call("leave_draft")
    now = rows()
    want(len(was) == len(now) == 64 and "swapped" in now and "fill_0" not in now, sorted(now))
    if "swapped" in now:
        call("undo")
        assert rows() == was, sorted(rows())
elif phase == "leave":
    K = s["K"]
    if state()["session"]["kind"] == "main":
        call("draft")
    was = rows()
    call("put_type", {"name": "tick", "source": tick(5000), "client": part("tick part L")})
    goes_by(K, 5000)
    call("leave_draft")
    assert rows() == was and "5000" not in source("tick")
    goes_by(K, 10)
    call("draft")
    put = {"name": "tick", "source": tick(5000)}
    call("put_type", put)
    call("leave_draft")
    call("draft")
    r = tried("put_type", put)
    want(re.search(r"moment ago, .*: wait \d+ s", r), "two drafts' own types at once: " + r)
    call("put_type", put)
    call("leave_draft")
elif phase == "kill_ready":
    call("draft")
    call("delete", {"id": s["X"]})
    call("delete_type", {"name": "kill_x"})
elif phase == "kill_publish":
    # (within a second of the composition's last save: kitboss's edit)
    call("publish")
    os.kill(int(sys.argv[5]), signal.SIGKILL)
elif phase == "kill_delete":
    call("move", {"id": s["K"], "pos": [4, 1, 2]})
    until(lambda: s["Y"] in ids(), "the entity")
    call("delete", {"id": s["Y"]})
    call("delete_type", {"name": "kill_y"})
    os.kill(int(sys.argv[5]), signal.SIGKILL)
elif phase == "killed":
    assert state()["session"]["kind"] == "main"
    assert s["Y"] not in ids() and "local/kill_y" not in listed()
    assert s["K"] in ids()
elif phase == "restarted":
    assert state()["session"]["kind"] == "main"
    assert "+ 10" in source("tick") and "local/fresh" not in listed()
    assert s["X"] not in ids() and "local/kill_x" not in listed()
elif phase == "clash":
    # (kitboss changed it in their draft: 200)
    assert "+ 10" in source("tick")
    call("put_type", {"name": "tick", "source": tick(300)})
elif phase == "clash_not":
    assert source("tick") == tick(300)
elif phase == "clash_over":
    until(lambda: "+ 200" in source("tick"), "the draft's put over it")
    goes_by(s["K"], 200)
print("ok:", phase)
PY
mcp() # <phase>
{
	python3 -I "$t/mcp.py" "$1" "$url" "$tok" "$t" "$SERVER_PID" > "$t/mcp_$1.log" 2>&1 ||
		fail "the MCP phase $1: $(tail -5 "$t/mcp_$1.log") ($t/mcp_$1.log, $SL)"
	cat "$t/mcp_$1.log"
}
# kitboss's own put, through the client's packet: a local/tick of <by>
ticks()
{
	printf 'event kit_type {"op": "put", "name": "tick", "source": "return {version = 1, state = {n = {default = 0, shared = true}}, inputs = {count = \\"none\\"}, on_input = function(c) c.state.n = c.state.n + %d end}", "client": "return {on_add = function(e) e:log(\\"tick part %s\\") end}"}' "$1" "$2"
}

m=$(mark "$BL")
mcp setup
await "$BL" "$m" 10 "client part: tick part A"
# 1. Apart
rss() { echo $(($(awk '/VmRSS/ {print $2}' "/proc/$SERVER_PID/status") / 1024)); }
r=$(rss)
mcp apart
grep -a "has types of its own" "$SL"
echo "the server's memory: $r to $(rss) MiB"
echo "ok: a type changed and one added in a draft: each round by its own, the save's as before"
# 2. A client in each
step 20 "client part: tick part B" 'event kit_edit {"op": "draft"}'
await "$CL" 0 10 "client part: fresh part"
m=$(mark "$CL")
step 20 "client part: tick part A" 'event kit_edit {"op": "leave_draft"}'
await "$CL" "$m" 10 "kit: the client part of local/fresh gone"
grep -aqE "tick part B|fresh part" "$BL" && fail "kitbob, in the game, has the draft's client parts ($BL)"
echo "ok: kitboss's client has the draft's client parts in it and the game's again out of it; kitbob's the game's"
# 3. Undo and delete there
mcp undo
echo "ok: undo and delete in the draft, the game's as they were"
# 4. The game's changes
step 10 "kit editor: type: put local/aside: Saved: the type local/aside changed" \
	'event kit_type {"op": "put", "name": "aside", "source": "return {version = 1} -- aside 2"}'
step 10 "kit editor: type: delete local/gone: " 'event kit_type {"op": "delete", "name": "gone"}'
m=$(mark "$BL")
step 10 "kit editor: type: put local/tick: Saved: the type local/tick changed: .* 1 entities reloaded$" \
	"$(ticks 10 G)"
await "$BL" "$m" 10 "client part: tick part G"
mcp follow
step 10 "kit editor: type: put local/aside: Saved: the type local/aside changed" \
	'event kit_type {"op": "put", "name": "aside", "source": "return {version = 1} -- aside 3"}'
mcp followed
echo "ok: a type changed in the game follows into the draft, one the draft changed does not"
# 5. An endless handler there
mcp runaway
[ "$(grep -ac "A new box after: " "$SL")" = 1 ] || fail "not one new box ($SL)"
echo "ok: an endless handler in the draft: a new box there, the game's counting on"
# 6. A prefab
mcp prefab
echo "ok: a prefab on a type changed in the draft not saved, another is"
# 7. Publish
m=$(mark "$SL")
step 10 "kit editor: state: " 'event kit_edit {"op": "place", "type": "local/doomed", "pos": [9, 1, 2]}'
await "$SL" "$m" 10 "An edit by kitboss: placed local/doomed [0-9]+"
G=$(tail -c +$((m + 1)) "$SL" | grep -aoP "An edit by kitboss: placed local/doomed \K[0-9]+" | tail -1)
python3 -I - "$t/ids.json" "$G" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["G"] = int(sys.argv[2])
json.dump(s, open(sys.argv[1], "w"))
PY
m=$(mark "$BL")
mcp publish
await "$BL" "$m" 10 "client part: tick part B"
await "$BL" "$m" 10 "client part: fresh part"
m=$(mark "$BL")
mcp unpublish
await "$BL" "$m" 10 "client part: tick part G"
await "$BL" "$m" 10 "kit: the client part of local/fresh gone"
mcp fill
# (kitboss's client reads the editor state after each of those first)
step 40 "kit editor: type: put local/fill_last: Saved" \
	'event kit_type {"op": "put", "name": "fill_last", "source": "return {version = 1}"}'
mcp full
echo "ok: publish refused for a type changed in the game too, done anyway, a type still used kept and named; one undo; one over 64: neither in, one for one: in"
# 8. Left
mcp leave
grep -aq "tick part L" "$BL" && fail "kitbob has the left draft's client part ($BL)"
# 9. The editor
step 20 "kit editor: in session [0-9]+ draft" 'event kit_edit {"op": "draft"}'
await "$CL" 0 10 "kit editor: edit mode on"
step 10 "kit editor: the type dialog, new" "frames 10" 'click Button "type new"'
step 10 "Wrote screenshot $t/type.png" "frames 5" "screenshot $t/type.png"
cmd "frames 3" 'click Button "type close"' "frames 3"
for i in $(seq 9); do # (soon after the agent's draft: refused with how long to wait)
	step 10 "kit editor: type: put local/tick: (Saved: .*, in this draft only|Refused: .*: wait [0-9]+ s)" \
		"$(ticks 200 U)"
	grep -a "kit editor: type: put local/tick: " "$CL" | tail -1 | grep -q "Saved: " && break
	sleep 1
done
mcp clash
step 10 "kit editor: at publish: local/tick .changed by kitboss's agent." "frames 5" 'click Button "Publish"'
step 10 "Wrote screenshot $t/clash.png" "frames 5" "screenshot $t/clash.png"
step 10 "kit editor: publish cancelled" 'click Button "Cancel"'
mcp clash_not
step 10 "kit editor: at publish: local/tick" "frames 5" 'click Button "Publish"'
m=$(mark "$BL")
step 10 "kit editor: published over the game's types" "frames 5" 'click Button "Publish anyway"'
await "$BL" "$m" 10 "client part: tick part U"
mcp clash_over
step 20 "kit editor: in session 0" 'event kit_edit {"op": "leave_draft"}'
step 10 "kit editor: type: put local/tick: Saved" "$(ticks 10 G)"
echo "ok: the editor's New type in a draft, and its Publish over a type changed in the game"
mcp leave
# A server killed right after a publish, then after a delete_type
again()
{
	wait $SERVER_PID 2>/dev/null
	SL=$t/$1.log
	server
	CLIENT=$SERVER_PID
	mcp "$2"
}
mcp kill_ready
step 10 "kit editor: state: " 'event kit_edit {"op": "place", "type": "kit/timer", "pos": [9, 1, 12]}'
mcp kill_publish
exec 3>&- 4>&-
kill $BOSS $BOB
again srv2 restarted
echo "ok: a draft left: the game's types as they were; the server killed after a publish that deletes a type: the game as published"
mcp kill_delete
again srv3 killed
echo "ok: and killed after a type deleted in the game"
grep -rqaF "${tok#bat_}" "$t"/*.log && fail "the token in a log"
echo "PASS: a draft's own custom types: rules, client parts, undo, delete and an endless handler there only; the game's changes followed; publish; left"
# vim: set noet ts=4 sw=4:
