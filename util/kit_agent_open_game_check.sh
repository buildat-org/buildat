#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~2 min (2026-12-26)
# covers: builtin/kit/kit_agents.cpp builtin/kit/kit.cpp builtin/kit/api.h builtin/network/network.cpp builtin/accounts/mcp.h apps/workbench/main/main.cpp
# [KIT_AGENT_OPEN_GAME] An admin's agent opens and makes Workbench's games
# by MCP (open_game, new_game), on a server no launcher started. kitboss
# (the admin) and kitbob join through the launcher (launch_menu's "Join by
# address") on a headless weston's Xwayland of the check's own and stay up
# to the end: each switch sends them off and they rejoin by themselves.
# kitboss's Admin and Builder tokens by OAuth.
#   1. No game open: the Builder token has neither tool and is refused;
#      get_state says no game is loaded and names the tools; list_games: no
#      game; names not valid, not there, with _ and a template not there
#      refused (naming the templates, no file); new_game alpha, and
#      get_state sent at once answers for alpha; kitboss, who waited, is in
#      it.
#   2. With kitboss's own client in alpha, a lever placed and in a draft of
#      the agent's: new_game beta from Crag Trial needs no anyway. The
#      Builder's deletes of entities by their ids and the draft's place,
#      sent during the switch, are refused, saying from which game to
#      which, and beta is as the template made it. Every read sent then is
#      answered for beta, and says so; a play_join under way by the Builder
#      token gets an answer too; the draft is gone.
#   3. kitbob in beta, a client at its login and kitbob's agent with an
#      unpublished draft: open_game alpha refused, naming each; the
#      running game, a taken name refused; nothing switched. A name taken
#      but for its case, and one whose directory is there though no listing
#      shows it (a symlink; as a file system that ignores case has it),
#      refused for new_game and copy_game, alpha's save still there. A save
#      that is not one and a newer Buildat's refused before the switch, beta
#      as it was, their files closed again. With anyway, two switches at
#      once (alpha; a new gamma): the second is refused, as the game went on
#      while it waited; sent again, its game runs, both clients in it.
#      alpha has its lever.
#   4. A game that does not load (broken, a parameter no Kit has): get_state
#      says why, list_games answers, open_game goes to beta from there.
#   5. A path no module answers: the network's 503 after 10 s, to look
#      before sending again.
#   6. The server started again with --max-disk-mb 1 and a newer Buildat's
#      save the game that ran last: it stays up, get_state says why;
#      new_game refused.
#   7. The 503 of a small app's server: a request its module took says to
#      look first; one it did not take, on a path it takes, to try again
#      (Retry-After); one taken after 7 s has 10 s more.
#   util/kit_agent_open_game_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v weston > /dev/null || skip "no weston"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_agent_open_game; t=$CHECK_TMP
cd "$here/Build"
check_build
sock=buildat-opengame-$$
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
mkdir -p "$t/user"
echo "name kitboss checkpass12" > "$t/user/first_admin"
SL=$t/srv.log
server() # <log> [option...]
{
	local log=$1
	shift
	start_server "$log" "Listening at" 300 auto bin/buildat_server \
		-m ../apps/workbench -D "$t/user" -l 3 --sim-rate "$CHECK_RATE" "$@" ||
		fail "the server did not come up ($log)"
	CHECK_PIDS+=($SERVER_PID)
}
server "$SL"
client() # <name> [env...]: joins from the launcher and stays, rejoining; its log $t/<name>.log
{
	local n=$1
	shift
	cat > "$t/$n.cmds" <<C
expect_error Disconnected from server
wait_log_any 30000 Join by address: shown
click LineEdit "localhost:29500"
# the click's frames: the field takes focus a frame later
delay 300
keypress End
keypress Backspace
keypress Backspace
keypress Backspace
keypress Backspace
keypress Backspace
text $SERVER_PORT
# the typing taken in the frames after it
delay 300
click Button "Join"
wait_log 60000 Joined as $n
wait_log 600000 leave: The server is switching to the game
wait_log 600000 reconnect: joined
wait_log 60000 workbench: the mode settled
frames 30
screenshot $t/$n.back.png
wait_log 600000 the check is over
quit
C
	mkdir -p "$t/cu_$n"
	env "$@" DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 \
		BUILDAT_JOIN_NAME=$n BUILDAT_JOIN_PASSWORD=checkpass12 \
		BUILDAT_JOIN_CREATE=1 timeout 600 bin/buildat \
		-o launch_ui=launch_menu -C "$t/client_cache" -D "$t/cu_$n" \
		-w 800x600 -l 3 -o sound_mute=1 -a extension/launch_menu/connect \
		-c @"$t/$n.cmds" > "$t/$n.log" 2>&1 &
	CHECK_PIDS+=($!)
	wait_for_log "$t/$n.log" "Joined as $n" 90 || fail "$n did not join ($t/$n.log)"
}
client kitboss BUILDAT_JOIN_ADMIN="setting open_registration on"
wait_for_log "$t/kitboss.log" "world_menu: the list shown, 0 worlds" 30 ||
	fail "kitboss has no Manage ($t/kitboss.log)"

cat > "$t/open.py" <<'PY'
import base64, glob, hashlib, json, os, re, secrets, sqlite3, sys, threading, time
import urllib.error, urllib.parse, urllib.request
phase, B, T = sys.argv[1:4]
MCP = B + "/api/v1/mcp"
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None
op = urllib.request.build_opener(NoRedirect)
def req(url, body, headers={}):
    if isinstance(body, dict):
        body = urllib.parse.urlencode(body).encode()
        headers = dict({"Content-Type": "application/x-www-form-urlencoded"}, **headers)
    r = urllib.request.Request(url, data=body, headers=headers,
        method="POST" if body is not None else "GET")
    try:
        with op.open(r, timeout=30) as x:
            return x.status, x.read().decode(), x.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers
def sign_in(host, who="kitboss"):
    """An access token of who's: Admin with the Host's box ticked"""
    redir = "http://127.0.0.1:9/cb"
    s, b, h = req(B + "/api/v1/oauth/register", json.dumps({"redirect_uris": [redir],
        "client_name": "open game check", "token_endpoint_auth_method": "none",
        "grant_types": ["authorization_code"], "response_types": ["code"]}).encode(),
        {"Content-Type": "application/json"})
    assert s == 201, (s, b)
    cid = json.loads(b)["client_id"]
    v = secrets.token_urlsafe(48)
    ch = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).decode().rstrip("=")
    s, b, h = req(B + "/api/v1/oauth/authorize?" + urllib.parse.urlencode({
        "response_type": "code", "client_id": cid, "redirect_uri": redir,
        "state": "s", "code_challenge": ch, "code_challenge_method": "S256",
        "scope": "builder", "resource": MCP}), None)
    assert s == 200, (s, b)
    rid = re.search(r'name="rid" value="([0-9a-f]{32})"', b).group(1)
    form = lambda f: req(B + "/api/v1/oauth/authorize", f, {"Origin": B})
    s, b, h = form({"rid": rid, "name": who, "password": "checkpass12",
        "action": "allow"})
    if who == "kitboss": # an admin's step more, the box
        assert s == 200, (s, b)
        s, b, h = form(dict({"rid": rid, "action": "allow"}, **({"host": "1"} if host else {})))
    assert s == 303, (s, b)
    code = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)["code"][0]
    s, b, h = req(B + "/api/v1/oauth/token", {"grant_type": "authorization_code",
        "code": code, "redirect_uri": redir, "code_verifier": v, "client_id": cid})
    assert s == 200, (s, b)
    return json.loads(b)["access_token"]
if phase == "no_game":
    toks = {"adm": sign_in(True), "bld": sign_in(False)}
    json.dump(toks, open(T + "/toks.json", "w"))
if phase != "slow":
    toks = json.load(open(T + "/toks.json"))
    adm, bld = toks["adm"], toks["bld"]
def rpc(token, method, params):
    s, b, h = req(MCP, json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
        "params": params}).encode(), {"Content-Type": "application/json",
        "Accept": "application/json, text/event-stream",
        "Authorization": "Bearer " + token})
    assert s == 200, (method, params, s, b)
    return json.loads(b)["result"]
notes = []
def ask(name, a={}, token=None):
    t0 = time.time()
    r = rpc(token or adm, "tools/call", {"name": name, "arguments": a})
    notes.extend(c["text"] for c in r["content"][1:] if c["type"] == "text")
    text = r["content"][0]["text"]
    print("  %s %s -> %s%s (%.1f s)" % (name, json.dumps(a)[:80], "ERROR " if
        r["isError"] else "", text[:150].replace("\n", " "), time.time() - t0), flush=True)
    return r["isError"], text
def call(name, a={}, token=None):
    e, text = ask(name, a, token)
    assert not e, (name, a, text[:1000])
    return text
def refused(want, name, a={}, token=None):
    e, text = ask(name, a, token)
    assert e and want in text, (name, a, want, text[:1000])
    return text
def state(token=None):
    return json.loads(call("get_state", {"state": False}, token))
def switches():
    return re.findall(r'workbench: (?:switched to|kitboss\'s agent opens) "(\w+)"',
        open(T + "/srv.log", errors="replace").read())
def thread(f):
    out = {}
    def run():
        try:
            out["r"] = f()
        except BaseException as e:
            out["e"] = e
    t = threading.Thread(target=run)
    t.start()
    def done():
        t.join()
        if "e" in out:
            raise out["e"]
        return out["r"]
    return done
def games():
    return {g["name"]: g for g in json.loads(call("list_games"))}
if phase == "no_game":
    names = lambda tok: {x["name"] for x in rpc(tok, "tools/list", {})["tools"]}
    assert not names(bld) & {"open_game", "new_game", "list_games"}
    assert names(adm) >= {"open_game", "new_game", "list_games"}
    refused("an admin's", "new_game", {"name": "x"}, bld)
    refused("an admin's", "open_game", {"name": "x"}, bld)
    text = refused("No game is loaded on this server", "get_state")
    assert "open_game" in text, text
    assert json.loads(call("list_games")) == []
    for n in ("_x", "a/b", ".x", "..", ""):
        refused("valid directory name", "new_game", {"name": n})
        refused("valid directory name", "open_game", {"name": n})
    refused("there is no game nope", "open_game", {"name": "nope"})
    text = refused("there is no template nope (there are: empty, ", "new_game",
        {"name": "x", "template": "nope"})
    assert "crag_trial" in text and "chess" in text and "file" not in text, text
    refused("there is no template file", "new_game", {"name": "x", "template": "file"})
    refused("no argument", "new_game", {"nam": "x"})
    refused("no game x", "copy_game", {"name": "x", "to": "y"})
    assert "get_state" in call("new_game", {"name": "alpha"})
    # (held over the switch, but no game was before: not refused for that)
    refused("alpha is the running game already", "open_game", {"name": "alpha", "anyway": True})
    s = state()
    assert s["save"] == "alpha", s["save"]
    assert set(games()) == {"alpha"} and games()["alpha"]["running"]
    print("ok: no game open: the Builder token refused, the refusals, alpha made and opened")
elif phase == "own":
    call("place", {"type": "kit/lever", "pos": [2, 6, 2], "name": "marker"})
    call("draft")
    assert state()["session"]["kind"] == "draft"
    held = thread(lambda: ask("play_join", {}, bld))
    call("new_game", {"name": "beta", "template": "crag_trial"})
    # Meant for alpha's: beta has entities of these ids too
    edits = [thread(lambda i=i: ask("delete", {"id": i}, bld)) for i in (3, 4, 5)] + \
        [thread(lambda: ask("place", {"type": "kit/lever", "pos": [2, 6, 2],
        "name": "stray"}))]
    # Each sent while the switch goes on: none about alpha
    asks = []
    for i in range(12):
        asks.append(thread(lambda: state(bld if len(asks) % 2 else adm)["save"]))
        time.sleep(0.2)
    got = [a() for a in asks]
    assert got == ["beta"] * 12, got
    assert "(the server went from the game alpha to the game beta while this waited: " \
        "the answer is of the game beta)" in notes, notes
    for e in edits:
        e = e()
        assert e[0] and "Refused: the server went from the game alpha to the game beta " \
            "while this waited, so nothing was done" in e[1], e
    held()
    s = state()
    assert s["session"]["kind"] == "main" and not any(e["name"] in ("marker", "stray")
        for e in s["entities"]), s["session"]
    assert {3, 4, 5} <= {e["id"] for e in s["entities"]}, [e["id"] for e in s["entities"]]
    assert json.loads(call("list_types", {"type": "local/crag_bike"})).get("custom")
    print("ok: beta made from Crag Trial over alpha with only kitboss's client in it; "
        "12 reads during the switch answered for beta and say so, 4 edits refused; the draft "
        "gone")
elif phase == "others":
    n = switches()
    refused("2 other people are in the running game (kitbob, 1 loading in)", "open_game",
        {"name": "alpha"})
    call("set_builder", {"name": "kitbob", "on": True})
    bob = sign_in(False, "kitbob")
    call("draft", {}, bob)
    assert "draft" not in refused("other people", "open_game", {"name": "alpha"})
    call("place", {"type": "kit/lever", "pos": [2, 6, 2], "name": "bobs"}, bob)
    refused("; what is not published of a draft would be lost (kitbob's agent)", "open_game",
        {"name": "alpha"})
    refused("other people", "new_game", {"name": "gamma"})
    refused("beta is the running game already", "open_game", {"name": "beta", "anyway": True})
    refused("alpha is taken", "new_game", {"name": "alpha", "anyway": True})
    # A name taken but for its case, or there though not listed
    saves = T + "/user/apps/workbench/saves/"
    here = lambda: os.path.isfile(saves + "alpha/save.sqlite")
    os.symlink("alpha", saves + "linked")
    for to in ("Alpha", "linked"):
        refused("the name %s is taken" % to, "new_game", {"name": to, "anyway": True})
        assert here(), to
        refused("the name %s is taken" % to, "copy_game", {"name": "beta", "to": to})
        assert here(), to
    refused("there is no game Alpha, but alpha", "open_game", {"name": "Alpha", "anyway": True})
    os.unlink(saves + "linked")
    # What does not open is refused before anybody goes
    os.mkdir(saves + "garbage")
    open(saves + "garbage/save.sqlite", "wb").write(b"no save at all\n" * 300)
    call("copy_game", {"name": "alpha", "to": "newer"})
    db = sqlite3.connect(saves + "newer/save.sqlite")
    db.execute("PRAGMA user_version=99")
    db.commit()
    db.close()
    refused("garbage does not open: ", "open_game", {"name": "garbage", "anyway": True})
    refused("newer does not open: ", "open_game", {"name": "newer", "anyway": True})
    refused("written by a newer Buildat", "copy_game", {"name": "newer", "to": "newer2"})
    # ... and its file is let go of
    fds = set()
    for f in glob.glob("/proc/[0-9]*/fd/*"):
        try:
            fds.add(os.readlink(f))
        except OSError:
            pass
    fds = {f[len(saves):] for f in fds if f.startswith(saves)}
    has = lambda n: any(f.startswith(n + "/") for f in fds)
    assert has("beta") and not has("garbage") and not has("newer"), fds
    assert not {"gamma", "newer2", "Alpha"} & set(games())
    assert state()["save"] == "beta" and switches() == n
    two = [("alpha", "open_game"), ("gamma", "new_game")]
    asks = [thread(lambda g=g, tool=tool: ask(tool, {"name": g, "anyway": True}))
        for g, tool in two]
    # The one that waited was said of beta's people, not of the other's
    got = [a() for a in asks]
    assert got[0][0] != got[1][0], got
    late = 0 if got[0][0] else 1
    first, last = two[1 - late][0], two[late][0]
    assert "Refused: the server went from the game beta to the game %s while this waited, " \
        "so nothing was done" % first in got[late][1], got
    assert state()["save"] == first and last not in switches()[len(n):], switches()
    assert ("gamma" in games()) == (first == "gamma")
    call(two[late][1], {"name": last, "anyway": True})
    save = state()["save"]
    assert save == last == switches()[-1], (save, switches())
    done = switches()[len(n):]
    open(T + "/last", "w").write(save)
    print("ok: kitbob in beta, another loading in, a draft: refused; Alpha for alpha refused; "
        "what does not open refused, nothing switched")
    print("ok: two switches at once: the second refused, then asked again: %s" % " ".join(done))
elif phase == "broken":
    if state()["save"] != "alpha":
        call("open_game", {"name": "alpha", "anyway": True})
    s = state()
    assert s["save"] == "alpha" and any(e["name"] == "marker" for e in s["entities"]), \
        [e["name"] for e in s["entities"]]
    call("copy_game", {"name": "alpha", "to": "broken"})
    db = sqlite3.connect(T + "/user/apps/workbench/saves/broken/save.sqlite")
    db.execute("INSERT OR REPLACE INTO store VALUES ('kit', 'authored', ?)", (json.dumps(
        {"next_id": 4, "entities": [{"id": 2, "name": "world", "kind": "scene"},
        {"id": 3, "parent": 1, "name": "text", "components": [{"type": "kit/ui_text",
        "params": {"zz_gone": 1}}]}]}),))
    db.commit()
    db.close()
    call("open_game", {"name": "broken", "anyway": True})
    text = refused("the game broken did not load: entity 3: kit/ui_text has no parameter "
        "zz_gone", "get_state")
    assert "open_game" in text, text
    assert not any(g["running"] for g in games().values())
    call("rename_game", {"name": "broken", "to": "kept_broken"})
    # (nobody is in a running game: no anyway)
    call("open_game", {"name": "beta"})
    assert state()["save"] == "beta"
    assert set(games()) == {"alpha", "beta", "gamma", "kept_broken", "garbage", "newer"}
    print("ok: alpha has its lever; broken did not load, get_state says why, beta opened "
        "from there")
elif phase == "stall":
    s, b, h = req(B + "/api/v1/nobody", b"{}", {"Content-Type": "application/json"})
    assert s == 503 and not h["Retry-After"] and "look before" in b and \
        "ry again" not in b, (s, b)
    print("ok: a path no module answers: 503, to look first")
elif phase == "slow":
    def one(path):
        t0 = time.time()
        s, b, h = req(B + "/api/v1/" + path, b"{}", {"Content-Type": "application/json"})
        print("  %s: %s %s Retry-After %s (%.1f s)" % (path, s, b, h["Retry-After"],
            time.time() - t0), flush=True)
        return s, b, h["Retry-After"], time.time() - t0
    got = [thread(lambda p=p: one(p)) for p in ("taken", "held", "held?ignore")]
    taken, held, ignored = [g() for g in got]
    assert taken[0] == 503 and not taken[2] and "look before" in taken[1] and \
        "ry again" not in taken[1] and json.loads(taken[1])["code"] == "busy", taken
    assert held[0] == 200 and held[1] == "told again" and held[3] > 11, held
    assert ignored[0] == 503 and ignored[2] and "nothing was done" in ignored[1] and \
        "Try again" in ignored[1], ignored
    print("ok: a request taken and slow: 503 to look first; one not taken: to try again; one "
        "taken after 7 s answered after %.0f s" % held[3])
elif phase == "full":
    # (the server started into the save that ran last, a newer Buildat's)
    refused("newer did not load: ", "get_state")
    refused("disk limit", "new_game", {"name": "delta"})
    assert "delta" not in games()
    print("ok: with the disk limit full, new_game is refused")
PY
mcp() # <phase>
{
	kill -0 "$SERVER_PID" 2>/dev/null || fail "the server is gone ($SL)"
	python3 -I "$t/open.py" "$1" "http://localhost:$SERVER_PORT" "$t" \
		> "$t/mcp_$1.log" 2>&1 ||
		fail "the MCP $1 run: $(tail -5 "$t/mcp_$1.log") ($t/mcp_$1.log, $SL)"
	grep -v "^  " "$t/mcp_$1.log"
}
in_game() # <client> <game>: in it, since the server went to it last
{
	local i
	for i in $(seq 450); do
		awk -v n="$1 joined " -v g="$2" '/workbench: the project "[^"]*" opens/ {
			on = index($0, "\"" g "\""); seen = 0 }
			index($0, n) && / as entity / { seen = 1 }
			END { exit !(on && seen) }' "$SL" && return 0
		sleep 0.2
	done
	fail "$1 is not in $2 ($SL, $t/$1.log)"
}

mcp no_game
in_game kitboss alpha
# A Kit reloaded while its wasm compiles waits the compile out (a boxed
# server may not signal its child), past the network's 10 s on a cold cache
wait_for_log "$SL" "wasm kit: (moved to the compiled module|compiled module from|ready \(compiled\))" 120 ||
	fail "Kit's wasm is not compiled ($SL)"
mcp own
in_game kitboss beta
grep -aq "Disconnected from server: The server is switching to the game beta" \
	"$t/kitboss.log" || fail "kitboss was not told ($t/kitboss.log)"
client kitbob
in_game kitbob beta
# At its login: in no game yet
mkdir -p "$t/cu_new"
DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 timeout 600 bin/buildat \
	-s "localhost:$SERVER_PORT" -C "$t/client_cache" -D "$t/cu_new" -w 800x600 \
	-l 3 -o sound_mute=1 > "$t/new.log" 2>&1 &
new=$!
CHECK_PIDS=($new "${CHECK_PIDS[@]}")
wait_for_log "$t/new.log" "accounts: the login page shown" 60 || fail "no login ($t/new.log)"
mcp others
kill $new
last=$(cat "$t/last")
in_game kitboss "$last"
in_game kitbob "$last"
grep -aq "Disconnected from server: The server is switching to the game" \
	"$t/kitbob.log" || fail "kitbob was not told ($t/kitbob.log)"
echo "ok: kitboss and kitbob back by themselves, in $last"
mcp broken
grep -aq "kitboss's agent switches the project to alpha" "$SL" &&
	grep -aq "kitboss's agent: open .*refused, 2 other people" "$SL" ||
	fail "the log does not name kitboss's agent ($SL)"
in_game kitboss beta
in_game kitbob beta
mcp stall
for p in ${CHECK_PIDS[@]: -2}; do
	kill -0 $p 2>/dev/null || fail "a client went ($t/kitboss.log, $t/kitbob.log)"
done
kill "$SERVER_PID"
wait "$SERVER_PID" 2>/dev/null
python3 -I - "$t/user/apps/workbench/saves/_workbench/save.sqlite" <<'PY' || fail "running"
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
assert db.execute("UPDATE store SET value='newer' WHERE store='server' AND "
    "key='running'").rowcount == 1
db.commit()
PY
server "$t/srv2.log" --max-disk-mb 1
mcp full
kill "$SERVER_PID"
wait "$SERVER_PID" 2>/dev/null
mkdir -p "$t/app/main"
echo '{"engine_api": 2, "dependencies": [{"module": "network"}]}' > "$t/app/main/meta.json"
cat > "$t/app/main/main.cpp" <<'EOF'
#include "interface/module.h"
#include "interface/server.h"
#include "interface/event.h"
#include "interface/os.h"
#include "network/api.h"
#define MODULE "main"
using interface::Event;
// taken: taken, never answered. held: left, told again after 7 s, answered
// 6 s later; held?ignore: left
struct Module: public interface::Module {
	interface::Server *m_server;
	int64_t m_told_us = 0, m_answer_us = 0;
	size_t m_peer = 0;
	Module(interface::Server *server): interface::Module(MODULE), m_server(server){}
	void init(){
		m_server->sub_event(this, Event::t("network:http_request"));
		m_server->sub_event(this, Event::t("core:tick"));
	}
	void event(const Event::Type &type, const Event::Private *p){
		EVENT_TYPEN("network:http_request", on_http, network::HttpRequest)
		EVENT_TYPEN("core:tick", on_tick, interface::TickEvent)
	}
	void on_http(const network::HttpRequest &r){
		if(r.query.find("ignore") != ss_::npos)
			return;
		if(r.path == "/api/v1/held" && !m_told_us){
			m_told_us = interface::os::time_us() + 7000000;
			return;
		}
		network::access(m_server, [&](network::Interface *i){
			bool again = false;
			if(i->http_take(r.peer, &again) && again){
				m_peer = r.peer;
				m_answer_us = interface::os::time_us() + 6000000;
			}
		});
	}
	void on_tick(const interface::TickEvent &){
		const int64_t now = interface::os::time_us();
		network::access(m_server, [&](network::Interface *i){
			if(m_told_us > 1 && now > m_told_us){
				m_told_us = 1;
				i->http_again("/api/v1/held");
			}
			if(m_answer_us && now > m_answer_us){
				m_answer_us = 0;
				i->http_respond(m_peer, 200, "text/plain", "told again", "");
			}
		});
	}
};
extern "C" {
	BUILDAT_EXPORT void* createModule_main(interface::Server *server){
		return (void*)(new Module(server));
	}
}
EOF
start_server "$t/srv3.log" "Listening at" 300 auto bin/buildat_server \
	-m "$t/app" -D "$t/user3" -l 3 || fail "the slow app's server ($t/srv3.log)"
CHECK_PIDS+=($SERVER_PID)
mcp slow
echo "PASS: kit_agent_open_game: open_game and new_game over HTTP, with no game, the caller's own client, another player, two at once, a game that does not load, edits held over a switch, names but for their case, the 503s"
