#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~2 min (2026-11-14)
# covers: builtin/kit/kit.cpp builtin/kit/kit_symmetry_copies.h builtin/kit/kit_entity_json.h builtin/kit/kit_packages.h builtin/kit/kit_origins.h builtin/kit/kit_agents.cpp builtin/kit/kit_agents_rec.h builtin/kit/kit_agents_view.h builtin/kit/kit_agents_checkpoints.h builtin/accounts/accounts.cpp builtin/accounts/agents.h builtin/accounts/ntfy.h builtin/accounts/client_lua/accounts.lua builtin/accounts/client_lua/admin_pages.lua builtin/network/network.cpp
# [KIT_AGENTS] A builder's agent on Workbench, through MCP (POST /api/v1/mcp
# on the server's port). kitboss (the admin) on a headless weston's Xwayland
# of the check's own (the user's clipboard is not touched):
#   1. My account, Connect an agent...: a Builder token made (labelled "My
#      agent"), its address alone copied by its Copy, the token by its own
#      and by hand (xclip reads them), the Claude Code example (a ready `claude mcp add`
#      line) and the JSON config one each shown by its button and copied;
#      then an Admin one labelled "admin agent"; neither token in a log;
#   2. an MCP client (Python's stdlib) with the builder token: initialize
#      (the version negotiated), notifications/initialized, tools/list
#      (without an admin token's tools), the
#      state and the types; a kit/timer and a kit/counter placed, the timer
#      set, linked to the counter; Start, the count read going up; undo
#      takes the link back; Stop. Refused as tool errors: an unknown
#      parameter, the admin's set_builder; refused by HTTP: GET, an Origin,
#      no token, a wrong one, bad JSON, a version not spoken, a batch.
#      The edits logged as "kitboss's agent", who is in kitboss's builders
#      list;
#   2b. the rest of the tools: the guide in the instructions (within Claude
#      Code's 4096 characters) and get_guide's per type; two counters placed,
#      renamed, moved, a component added and removed, linked (get_links),
#      one put under the other, duplicated, saved as the prefab
#      kitboss/agentpair (the account's, not its agent's) and placed; a box
#      of voxels by the player set, read back and undone as one; a kit/goal
#      warned of until linked; Running, a try_input through the link and a
#      watch read back by get_events, get_log and the state; a new scene
#      taking the agent's edits there and back; every edit of it undone, the
#      entities as before; get_guide's topic "visuals"; get_state's round;
#      [MCP_NEW_TOOLS] its topic "tools" (this token's tools/list) and a
#      batch of one op: as that tool called alone, refusals too;
#   2c. [KIT_AGENT_VISUALS] by the admin token (a minute's 120 calls are the
#      builder's): get_state's scene entity and where each scene's root
#      types come from; that entity as a parent; set_param's params (all or
#      none, one undo); set_comments (control characters cut, 4096 bytes,
#      undo, a duplicate's, the scene export's); put_texture (as the
#      editor's upload is checked, a voxel type wearing it); get_ground;
#      get_voxels loading a section nobody loaded; every edit undone;
#      [MUSIC_SYNTH] get_guide's topic music; analyze_music on a song's
#      text, its parse error by line, a mood not in it;
#   3. the builder token revoked on the page: its agent gone at once, 401;
#   4. Agents (MCP) off on the Accounts page: the admin token refused with
#      that said; on again: its set_builder done, and past 120 requests a
#      minute, 429.
#   5. On a phone (a touch client, 412x915): a token made, each of the
#      page's buttons tapped (on the screen, uncovered).
# Screenshots, kept with KEEP_TMP=1: $t/token.png (the token's page),
# $t/token_json.png (the JSON config shown), $t/tokens.png (the list),
# $t/switch.png (the Accounts page), $t/phone.png (the page on the phone)
#   util/kit_agents_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xclip; do
	command -v $c > /dev/null || skip "no $c"
done
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_agents; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_JOIN_PASSWORD=checkpass12
check_build
sock=buildat-agents-$$
weston --backend=headless --xwayland --socket=$sock --width=1100 \
	--height=1000 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
SL=$t/srv.log CL=$t/boss.log
mark() { wc -c < "$1"; }
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		tail -c +$(($2 + 1)) "$1" | grep -qaE "$4" && return 0
		kill -0 $CLIENT 2>/dev/null || fail "the client is gone ($CL)"
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($SL, $CL)"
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
# The clipboard once it holds something other than <last>
clip() # <last>
{
	local i got
	for i in $(seq 50); do
		got=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
		[ -n "$got" ] && [ "$got" != "$1" ] && break
		sleep 0.2
	done
	printf '%s' "$got"
}
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
	--sim-rate "$CHECK_RATE" || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
mkfifo "$t/cmd"
sleep 900 > "$t/cmd" &
CHECK_PIDS+=($!)
DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_JOIN_NAME=kitboss \
	BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 BUILDAT_JOIN_KEEP=1 \
	timeout 600 bin/buildat -C "$t/client_cache" -D "$t/cu" \
	-s localhost:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c - \
	< "$t/cmd" > "$CL" 2>&1 &
CLIENT=$!
CHECK_PIDS+=($CLIENT)
exec 3> "$t/cmd"
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 120 "player physics enabled"
# 1. The tokens, by the page
step 10 "pause: the menu shown" "frames 3" "keypress Escape"
step 10 "accounts: agents: 0 tokens, on" "frames 3" 'click Button "My account*"' \
	"frames 5" 'click Button "Connect an agent..."'
step 10 "accounts: agents: a token made, builder" "frames 3" \
	'click Button "Make a token..."' "frames 3" 'click Button "Make a token"'
cmd "frames 5" "screenshot $t/token.png"
# (the address alone: most tools take it and the token apart)
step 10 "accounts: agents: the URL copied" "frames 3" 'click Button "copy URL"'
url=$(clip "")
[ "$url" = "http://localhost:$SERVER_PORT/api/v1/mcp" ] ||
	fail "the URL copied is \"$url\" ($t/token.png)"
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
tok=$(clip "$url")
[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] || fail "the token copied is not one: $tok"
# ... and by hand, out of its field
printf x | DISPLAY=$d timeout 5 xclip -selection clipboard -i
cmd "frames 3" 'click LineEdit "bat_*"' "frames 3" "keydown ctrl" "keypress a" \
	"frames 2" "keypress c" "keyup ctrl" "frames 3"
got=$(clip x)
[ "$got" = "$tok" ] || fail "the token copied by hand is \"$got\""
step 10 "accounts: agents: the Claude Code example shown" "frames 3" 'click Button "Claude Code"'
step 10 "accounts: agents: the Claude Code example copied" "frames 3" \
	'click Button "copy Claude Code example"'
ex=$(clip "$tok")
[ "$ex" = 'claude mcp add --transport http buildat '"$url"' --header "Authorization: Bearer '"$tok"'"' ] ||
	fail "the Claude Code example: $ex"
step 10 "accounts: agents: the JSON config example shown" "frames 3" 'click Button "JSON config"'
step 10 "accounts: agents: the JSON config example copied" "frames 3" \
	'click Button "copy JSON config example"'
ex=$(clip "$ex")
[ "$ex" = '{"mcpServers": {"buildat": {"type": "http", "url": "'"$url"'", "headers": {"Authorization": "Bearer '"$tok"'"}}}}' ] ||
	fail "the JSON config example: $ex"
cmd "frames 5" "screenshot $t/token_json.png"
cmd "frames 3" 'click Button "Done"' "frames 3" 'click Button "Scope: Builder*"' \
	"frames 3" 'click LineEdit "My agent"' "delay 300" "keydown ctrl" \
	"keypress a" "keyup ctrl" "text admin agent" "frames 2"
step 10 "accounts: agents: a token made, admin" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
adm=$(clip "$ex")
[[ $adm =~ ^bat_[0-9a-f]{64}$ ]] && [ "$adm" != "$tok" ] || fail "no second token on the clipboard: $adm"
cmd "frames 3" 'click Button "Done"' "frames 5" "screenshot $t/tokens.png"
# Out of the window and the menu, into edit mode: the builders' list
step 10 "pause: the menu shown" "keypress Escape"
step 10 "pause: the menu closed" "frames 3" "keypress Escape"
step 20 "kit editor: edit mode on" "frames 3" "keypress F6"
# 2. The MCP client
cat > "$t/mcp.py" <<'PY'
import base64, json, re, struct, sys, time, urllib.error, urllib.request, zlib
phase, url = sys.argv[1], sys.argv[2]
def post(token, msg=None, headers={}, method="POST", raw=None):
    h = {"Content-Type": "application/json",
         "Accept": "application/json, text/event-stream"}
    if token:
        h["Authorization"] = "Bearer " + token
    h.update(headers)
    data = raw if raw is not None else (json.dumps(msg).encode() if msg is not None else None)
    req = urllib.request.Request(url, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            res = r.status, r.read().decode(), r.headers
    except urllib.error.HTTPError as e:
        res = e.code, e.read().decode(), e.headers
    # No CORS on this path, ever
    assert "Access-Control-Allow-Origin" not in res[2], res
    return res
n = 0
def rpc(token, method, params=None, status=200):
    global n
    n += 1
    m = {"jsonrpc": "2.0", "id": n, "method": method}
    if params is not None:
        m["params"] = params
    s, b, h = post(token, m)
    assert s == status, (method, s, b)
    j = json.loads(b)
    assert j["jsonrpc"] == "2.0" and j["id"] == n, j
    return j
def call(token, name, args={}, error=False):
    # (a token's 120 calls a minute: waited out)
    for i in range(70):
        r = rpc(token, "tools/call", {"name": name, "arguments": args})["result"]
        c = r["content"]
        if not str(c[0].get("text")).startswith("Over 120 calls a minute"):
            break
        time.sleep(1)
    assert len(c) == 1 and c[0]["type"] == "text", r
    assert r["isError"] == error, (name, args, r)
    print(" ", name, json.dumps(args), "->", c[0]["text"][:120])
    return c[0]["text"]
def refused(status, code, *a, **k):
    s, b, h = post(*a, **k)
    assert s == status, (s, b)
    if code:
        assert json.loads(b)["error"]["code"] == code, b
    return b, h
def state(token):
    return json.loads(call(token, "get_state"))
def entity(st, i):
    return [e for e in st["entities"] if e["id"] == i][0]
if phase == "main":
    tok = sys.argv[3]
    init = {"protocolVersion": "2025-06-18", "capabilities": {},
            "clientInfo": {"name": "kit_agents_check", "version": "1"}}
    r = rpc(tok, "initialize", init)["result"]
    assert r["protocolVersion"] == "2025-06-18" and r["capabilities"]["tools"] == {"listChanged": False}, r
    assert r["serverInfo"]["name"] and r["instructions"], r
    init["protocolVersion"] = "2099-01-01"
    assert rpc(tok, "initialize", init)["result"]["protocolVersion"] == "2025-11-25"
    s, b, h = post(tok, {"jsonrpc": "2.0", "method": "notifications/initialized"})
    assert s == 202 and b == "", (s, b)
    assert rpc(tok, "ping")["result"] == {}
    tools = rpc(tok, "tools/list")["result"]["tools"]
    names = [t["name"] for t in tools]
    assert names == ["get_state", "list_types", "get_type", "get_guide",
        "analyze_music", "get_links", "get_log", "get_view", "show", "play_join", "play_input",
        "play_leave", "get_events", "get_goal_warnings", "get_history",
        "get_session", "list_prefabs", "list_items", "list_voxel_types", "list_sounds",
        "get_voxels", "get_ground", "place", "set_param", "run_generator", "link", "delete",
        "unlink", "move", "rename", "set_comments", "add_component",
        "remove_component", "set_parent", "duplicate", "place_prefab",
        "scatter_prefab", "save_prefab", "set_voxels", "edit_voxels",
        "edit_terrain", "put_texture", "list_textures", "put_sound", "put_type", "edit_type",
        "delete_type", "new_scene", "duplicate_scene", "delete_scene", "switch_scene", "undo",
        "batch", "draft",
        "publish", "leave_draft",
        "checkpoint", "list_checkpoints", "restore_checkpoint", "diff",
        "playtest", "playtest_report", "start", "stop", "try_input",
        "watch", "clear_kept", "clear_old_params", "keep", "export_template",
        "export_scene", "import_scene",
        "publish_game", "publish_scene", "publish_kit_package", "list_aitta",
        "install_from_aitta"], names
    for t in tools:
        assert t["description"] and t["inputSchema"]["type"] == "object", t
    st = state(tok)
    assert st["undo"] == 0 and st["entities"][0]["kind"] == "scene", st
    # (a new project is Running)
    if st["running"]:
        assert call(tok, "stop").startswith("Ended")
        call(tok, "stop", error=True)
    types = {t["type"]: t for t in json.loads(call(tok, "list_types"))}
    assert types["kit/counter"]["group"] == "Logic" and types["kit/counter"]["what"], types.get("kit/counter")
    d = json.loads(call(tok, "list_types", {"type": "kit/timer"}))
    assert d["params"]["interval"]["type"] == "number" and "tick" in d["outputs"], d
    # [KIT_PARAM_ABOUT] a parameter's line, in list_types and get_type's source
    tip = d["about"]["params"]["interval"]
    assert tip.startswith("Seconds") and tip in json.loads(call(tok, "get_type",
        {"type": "kit/timer"}))["source"], d["about"]
    call(tok, "list_types", {"type": "kit/nope"}, error=True)
    T = int(re.search(r"placed kit/timer (\d+)", call(tok, "place",
        {"type": "kit/timer", "pos": [0, 1, 0]}))[1])
    call(tok, "set_param", {"id": T, "param": "interval", "value": 0.2})
    call(tok, "set_param", {"id": T, "param": "autostart", "value": True})
    C = int(re.search(r"placed kit/counter (\d+)", call(tok, "place",
        {"type": "kit/counter", "pos": [2, 1, 6]}))[1])
    assert "linked %d.tick -> %d.count" % (T, C) in call(tok, "link",
        {"id": T, "output": "tick", "to": C, "input": "count"})
    # Kit's refusals, as tool errors
    assert "has no parameter" in call(tok, "set_param", {"id": C, "param": "nope", "value": 1}, error=True)
    assert "only the server's admin" in call(tok, "set_builder", {"name": "kitboss", "on": True}, error=True)
    assert rpc(tok, "tools/call", {"name": "nope"})["error"]["code"] == -32602
    assert rpc(tok, "nope/nope")["error"]["code"] == -32601
    assert call(tok, "start") == "Running"
    for i in range(40):
        st = state(tok)
        count = entity(st, C)["components"][0]["state"].get("count", 0)
        if count >= 2:
            break
        time.sleep(0.5)
    assert st["running"] and count >= 2, entity(st, C)
    assert "Undone" in call(tok, "undo")
    st = state(tok)
    assert entity(st, T)["components"][0]["links"] == [], entity(st, T)
    assert call(tok, "stop").startswith("Ended")
    assert state(tok)["running"] is False
    # Refused by HTTP
    b, h = refused(405, -32600, tok, method="GET")
    assert h["Allow"] == "POST", h
    refused(403, -32600, tok, {"jsonrpc": "2.0", "id": 1, "method": "ping"},
        headers={"Origin": "https://example.org"})
    b, h = refused(401, -32001, None, {"jsonrpc": "2.0", "id": 1, "method": "ping"})
    assert "Bearer" in h["WWW-Authenticate"], h
    refused(401, -32001, "bat_" + "0" * 64, {"jsonrpc": "2.0", "id": 1, "method": "ping"})
    refused(400, -32700, tok, raw=b"{\"jsonrpc\": ")
    refused(400, -32600, tok, [{"jsonrpc": "2.0", "id": 1, "method": "ping"}])
    refused(400, -32600, tok, {"jsonrpc": "2.0", "id": 1, "method": "ping"},
        headers={"MCP-Protocol-Version": "2099-01-01"})
    print("ids", T, C)
elif phase == "build":
    tok = sys.argv[3]
    init = {"protocolVersion": "2025-11-25", "capabilities": {},
            "clientInfo": {"name": "kit_agents_check", "version": "1"}}
    ins = rpc(tok, "initialize", init)["result"]["instructions"]
    # The guide: within the 4096 characters Claude Code keeps, whole by tool
    # (kit/ left out of the type list; the groups past Logic may be cut)
    assert len(ins) <= 4096 and "kitboss's agent" in ins and \
        re.search(r"\nLogic:[^\n]* counter[ \n]", ins), ins
    guide = call(tok, "get_guide")
    assert re.search(r"\n- kit/counter: [^\n]*In: [^\n]*add \(number\)", guide), guide[:3000]
    # [KIT_AGENT_VISUALS] the look's topic, named in both
    assert 'topic "visuals"' in ins and 'topic "visuals"' in guide, ins
    vis = call(tok, "get_guide", {"topic": "visuals"})
    for w in ("kit/controls", "kit/environment", "kit/terrain", "fast_physical",
            "export_scene", "photorealism", "put_texture", "get_ground"):
        assert w in vis, (w, vis)
    call(tok, "get_guide", {"topic": "nope"}, error=True)
    # [MCP_NEW_TOOLS] the tools as they are now, this token's alone; a batch
    # of one op calls any of them, with that tool's rights, caps and refusals
    names = [t["name"] for t in rpc(tok, "tools/list")["result"]["tools"]]
    tt = call(tok, "get_guide", {"topic": "tools"})
    assert re.findall(r"^- (\w+)\(", tt, re.M) == names, tt
    assert re.search(r"\n- link\([^)]*\bid: integer", tt) and len(tt) < 32768, (len(tt), tt)
    whole = call(tok, "get_guide", {"topic": "tools", "tool": "put_type"})
    assert whole.startswith("put_type: Puts a custom type") and '"required"' in whole, whole
    call(tok, "get_guide", {"topic": "tools", "tool": "set_builder"}, error=True)
    assert 'topic "tools"' in ins and "batch with one op" in ins, ins
    def one(tool, args=None, error=False):
        op = {"tool": tool} if args is None else {"tool": tool, "args": args}
        return call(tok, "batch", {"ops": [op]}, error=error)
    assert one("list_types", {"type": "kit/timer"}) == call(tok, "list_types", {"type": "kit/timer"})
    assert isinstance(json.loads(one("get_state")), dict)
    for tool, args in (("set_builder", {"name": "kitboss", "on": True}),
            ("publish_log", {}), ("list_games", {}), ("nope", {}), ("batch", {"ops": []}),
            ("get_voxels", {"at": [0, 0, 0], "size": [17, 16, 16]}),
            ("rename", {"id": 1, "nope": 2}), ("rename", "x")):
        r = one(tool, args, error=True)
        if tool not in ("nope", "batch") and args != "x":
            assert r == call(tok, tool, args, error=True), r
    print("the tools' topic", len(tt), "characters")
    print("instructions", len(ins), "characters, get_guide", len(guide),
        "its visuals", len(vis))
    st = state(tok)
    if st["running"]:
        call(tok, "stop")
    undo0, first = st["undo"], st["scene"]
    before = sorted(e["id"] for e in st["entities"])
    assert first in st["scenes"], st
    def placed(text):
        return int(re.search(r"placed \S+ (\d+)", text)[1])
    def ent(i):
        return entity(state(tok), i)
    A = placed(call(tok, "place", {"type": "kit/counter", "pos": [4, 1, 4],
        "params": {"target": 3}}))
    B = placed(call(tok, "place", {"type": "kit/counter", "pos": [6, 1, 4]}))
    call(tok, "rename", {"id": A, "name": "Score"})
    call(tok, "move", {"id": B, "pos": [6, 1, 8], "yaw": 90})
    e = ent(B)
    assert ent(A)["name"] == "Score" and e["pos"] == [6, 1, 8] and e.get("yaw") == 90, (ent(A), e)
    call(tok, "add_component", {"id": B, "type": "kit/health"})
    assert [c["type"] for c in ent(B)["components"]] == ["kit/counter", "kit/health"]
    call(tok, "remove_component", {"id": B, "comp": 1})
    call(tok, "remove_component", {"id": B, "comp": 0}, error=True)
    call(tok, "link", {"id": A, "output": "reached", "to": B, "input": "count"})
    links = json.loads(call(tok, "get_links", {"id": B}))
    assert links == [{"id": A, "comp": 0, "output": "reached", "to": B,
        "input": "count", "sends": "number", "takes": "none"}], links
    call(tok, "set_parent", {"id": B, "parent": A})
    assert ent(B)["parent"] == A
    assert re.search(r"duplicated 2 as \d+\.\.\.\d+", call(tok, "duplicate",
        {"ids": [A], "by": [0, 0, 3]}))
    # A prefab under the account's name (not its agent's)
    assert "saved prefab kitboss/agentpair version 1 of 2 entities" in call(tok,
        "save_prefab", {"ids": [A], "name": "agentpair"})
    pf = {p["prefab"]: p for p in json.loads(call(tok, "list_prefabs"))}
    assert pf["kitboss/agentpair"].get("own") and pf["kitboss/agentpair"]["entities"] == 2, pf
    assert len(json.loads(call(tok, "list_prefabs", {"prefab": "kitboss/agentpair"}))["entities"]) == 2
    assert "placed prefab kitboss/agentpair" in call(tok, "place_prefab",
        {"prefab": "kitboss/agentpair", "pos": [12, 1, 4]})
    assert isinstance(json.loads(call(tok, "list_items")), dict)
    # Voxels in a box by the player, read back, undone as one
    V = [v["name"] for v in json.loads(call(tok, "list_voxel_types"))
        if v.get("solid") and v.get("kind") == "solid"][0]
    box = {"at": [2, 20, 2], "size": [2, 1, 2]}
    assert json.loads(call(tok, "get_voxels", box))["layers"] == [["..", ".."]]
    assert "in 4 of 4 cells" in call(tok, "set_voxels", dict(box, voxel=V))
    g = json.loads(call(tok, "get_voxels", box))
    k = [c for c, n in g["key"].items() if n == V][0]
    assert g["layers"] == [[k * 2, k * 2]], g
    assert "Undone" in call(tok, "undo")
    assert json.loads(call(tok, "get_voxels", box))["layers"] == [["..", ".."]]
    assert "512 cells" in call(tok, "set_voxels", {"voxel": V, "at": [0, 0, 0],
        "size": [8, 8, 9]}, error=True)
    call(tok, "get_voxels", {"at": [0, 0, 0], "size": [17, 16, 16]}, error=True)
    # A goal nothing activates, warned of until linked
    G = placed(call(tok, "place", {"type": "kit/goal", "pos": [8, 1, 8]}))
    def warned():
        return any(w.startswith("entity %d " % G) and "nothing activates" in w
            for w in json.loads(call(tok, "get_goal_warnings")))
    assert warned()
    call(tok, "link", {"id": A, "output": "reached", "to": G, "input": "activate"})
    assert not warned()
    # Run: a Try through the link, the watched one's emits, the log
    assert "Ended" in call(tok, "try_input", {"id": A, "input": "add", "value": 3}, error=True)
    assert call(tok, "start") == "Running"
    r = state(tok)["round"]
    assert r["state"] == "Running" and r["phase"] == "playing" and r["by"], r
    call(tok, "watch", {"id": B})
    call(tok, "get_events")
    call(tok, "try_input", {"id": A, "input": "add", "value": 3})
    tried = fired = None
    for i in range(50):
        for ev in json.loads(call(tok, "get_events")):
            if ev["event"] == "tried":
                tried = ev["data"]
            elif ev["event"] == "fired":
                fired = ev["data"]
        if tried and fired:
            break
        time.sleep(0.2)
    assert tried and tried["id"] == A and ["reached", 3] in tried["emitted"], tried
    assert fired and fired["id"] == B and any(f[1] == "changed" for f in fired["fired"]), fired
    assert any("tried: add by kitboss's agent" in l for l in
        json.loads(call(tok, "get_log", {"id": A})))
    assert ent(B)["components"][0]["state"]["count"] == 1, ent(B)
    call(tok, "watch", {"id": 0})
    call(tok, "get_log", {"id": 999999}, error=True)
    assert call(tok, "stop").startswith("Ended")
    assert "no builds discarded" in call(tok, "keep", error=True)
    # A new scene takes the agent's edits there; back again
    if st["can_make_scenes"]:
        call(tok, "new_scene", {"name": "agents2"})
        assert state(tok)["scene"] == "agents2"
        placed(call(tok, "place", {"type": "kit/counter", "pos": [0, 1, 0]}))
        assert call(tok, "switch_scene", {"name": first}) == "In the scene " + first
    call(tok, "switch_scene", {"name": first}, error=True)
    call(tok, "unlink", {"id": A, "output": "reached", "to": B, "input": "count"})
    assert json.loads(call(tok, "get_links", {"id": B})) == []
    # Every edit of this phase taken back
    st = state(tok)
    while st["undo"] > undo0:
        assert "Undone" in call(tok, "undo")
        st = state(tok)
    assert sorted(e["id"] for e in st["entities"]) == before, st["entities"]
elif phase == "visuals":
    # [KIT_AGENT_VISUALS] By the admin's token: the builder token's minute
    # of 120 calls is the main and build phases'
    tok = sys.argv[3]
    st = state(tok)
    undo0, first = st["undo"], st["scene"]
    before = sorted(e["id"] for e in st["entities"])
    def placed(text):
        return int(re.search(r"placed \S+ (\d+)", text)[1])
    def ent(i):
        return entity(state(tok), i)
    # [MUSIC_SYNTH] the music's topic; analyze_music on a song's text, a
    # parse error by its line, a mood not in it
    mus = call(tok, "get_guide", {"topic": "music"})
    for w in ("kit/music", "jam1", "analyze_music", "mood NAME", "pluck"):
        assert w in mus, (w, mus[:500])
    song = ("title Probe\ntempo 120\ninst b osc wave=saw\ntrack t inst=b\n"
        "pattern p\nt: C3 . E3 . G3 . C4 . C3 . E3 . G3 . C4 .\n"
        "section s: p\nplay s\nloop s\nmood quiet t=-12\n")
    a = json.loads(call(tok, "analyze_music", {"text": song, "seconds": 4}))
    assert a["title"] == "Probe" and -40 < a["lufs"] < 0 and a["peak_dbfs"] <= 0, a
    assert "line 3: " in call(tok, "analyze_music", {"text": song.replace(
        "wave=saw", "wave=saw foo=1")}, error=True)
    call(tok, "analyze_music", {"text": song, "mood": "loud"}, error=True)
    print("get_guide's music", len(mus), "characters; a song", a["lufs"], "LUFS")
    # [KIT_AGENT_VISUALS] get_state: the round, the scene's own entity, where
    # each scene's root types come from
    st = state(tok)
    assert st["round"]["state"] == "Ended" and st["round"]["phase"] == "ended", st["round"]
    S = st["scene_id"]
    assert S > 1 and entity(st, S)["kind"] == "scene", S
    sf = st["scenes_from"][first]
    assert set(sf) == {"controls", "rules", "environment"} and all(v in
        ("own", "root", "none") or v in st["scenes"] for v in sf.values()), sf
    print("scenes_from", json.dumps(st["scenes_from"]), "save", st.get("save"))
    # The scene's own id as a parent, as 0 is
    P = placed(call(tok, "place", {"type": "kit/timer", "pos": [10, 1, 10],
        "parent": S}))
    assert ent(P)["parent"] == S
    call(tok, "save_prefab", {"ids": [P], "name": "agentone"})
    assert "placed prefab kitboss/agentone" in call(tok, "place_prefab",
        {"prefab": "kitboss/agentone", "pos": [16, 1, 4], "parent": S})
    # set_param's params: each checked first, all or none, one undo
    u = state(tok)["undo"]
    call(tok, "set_param", {"id": P, "params": {"interval": 0.5, "autostart": True}})
    st = state(tok)
    ps = entity(st, P)["components"][0]["params"]
    assert st["undo"] == u + 1 and ps["interval"] == 0.5 and ps["autostart"] is True, ps
    assert "nope" in call(tok, "set_param", {"id": P, "params": {"interval": 0.3,
        "nope": 1}}, error=True)
    call(tok, "set_param", {"id": P, "param": "interval", "value": 1,
        "params": {"interval": 2}}, error=True)
    call(tok, "set_param", {"id": P, "params": {}}, error=True)
    assert ent(P)["components"][0]["params"]["interval"] == 0.5
    # Comments: newlines and tabs kept, control characters not, one undo,
    # 4096 bytes at most (a packet past kit:edit's 4096); a duplicate's and
    # the scene's export's
    note = "Spawn timer.\nTabs\tkept;\x07 bells not; ä"
    call(tok, "set_comments", {"id": P, "text": note})
    note = note.replace("\x07", "")
    assert ent(P)["comments"] == note, ent(P)
    assert "Undone" in call(tok, "undo")
    assert "comments" not in ent(P), ent(P)
    call(tok, "set_comments", {"id": P, "text": "x" * 4097}, error=True)
    call(tok, "set_comments", {"id": P, "text": "ä" * 2049}, error=True)
    call(tok, "set_comments", {"id": P, "text": "ä" * 2048})
    assert ent(P)["comments"] == "ä" * 2048
    D = int(re.search(r"duplicated 1 as (\d+)", call(tok, "duplicate",
        {"ids": [P], "by": [0, 0, 2]}))[1])
    assert ent(D)["comments"] == "ä" * 2048, ent(D)
    call(tok, "set_comments", {"id": P, "text": note})
    def has_note(v):
        if isinstance(v, dict):
            return v.get("comments") == note or any(has_note(x) for x in v.values())
        return isinstance(v, list) and any(has_note(x) for x in v)
    ex = json.loads(call(tok, "export_scene"))
    assert has_note(json.loads(ex["files"]["composition.json"])), ex["files"]["composition.json"][:2000]
    # (4z37i) import_scene: the files back as a new scene;
    # a file no scene package has, a bad base64, none: refused. Removed after
    im = json.loads(call(tok, "import_scene", {"files": ex["files"],
        "base64": ex["base64"]}))
    assert im["scene"] != first and im["what"], im
    assert im["scene"] in state(tok)["scenes"], im
    call(tok, "import_scene", {"files": dict(ex["files"], **{"run.sh": "x"}),
        "base64": ex["base64"]}, error=True)
    call(tok, "import_scene", {"files": ex["files"], "base64": {"edits.bin":
        "not base64!"}}, error=True)
    call(tok, "import_scene", {}, error=True)
    call(tok, "delete_scene", {"name": im["scene"]})
    call(tok, "set_comments", {"id": 999999, "text": "x"}, error=True)
    # put_texture: checked as the editor's upload; a voxel type wearing it
    def png(w, h):
        def chunk(t, d):
            return (struct.pack(">I", len(d)) + t + d +
                struct.pack(">I", zlib.crc32(t + d) & 0xffffffff))
        rows = b"".join(b"\x00" + b"".join(bytes(((x * 37) & 255, (y * 53) & 255,
            90)) for x in range(w)) for y in range(h))
        return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w,
            h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) +
            chunk(b"IEND", b""))
    b64 = lambda b: base64.b64encode(b).decode()
    tx = call(tok, "put_texture", {"png": b64(png(16, 16))})
    assert re.fullmatch(r"kit/up/[0-9a-f]{16}\.png", tx), tx
    assert call(tok, "put_texture", {"png": b64(png(16, 16))}) == tx
    assert "square" in call(tok, "put_texture", {"png": b64(png(12, 12))}, error=True)
    call(tok, "put_texture", {"png": "not base64!"}, error=True)
    call(tok, "put_texture", {"png": b64(b"\x89PNG\r\n\x1a\n" + b"x" * 100)}, error=True)
    call(tok, "put_texture", {"png": "A" * 200000}, error=True)
    r = call(tok, "put_texture", {"png": "data:image/png;base64," +
        b64(png(32, 32)), "voxel": {"name": "agentstone", "light": 3}})
    assert "voxel type kitboss/agentstone wears it" in r, r
    vt = {v["name"]: v for v in json.loads(call(tok, "list_voxel_types"))}
    assert vt["kitboss/agentstone"]["light"] == 3, vt.get("kitboss/agentstone")
    assert "refused" in call(tok, "put_texture", {"png": b64(png(16, 16)),
        "voxel": {"name": "bad name"}}, error=True)
    cell = {"at": [3, 20, 3], "size": [1, 1, 1]}
    assert "in 1 of 1 cells" in call(tok, "set_voxels", dict(cell, voxel="kitboss/agentstone"))
    assert json.loads(call(tok, "get_voxels", cell))["key"]["a"] == "kitboss/agentstone"
    assert "Undone" in call(tok, "undo")
    # get_ground: the World's heights, every step cells, null past the map;
    # step unless given the least that fits 4096
    g = json.loads(call(tok, "get_ground", {"at": [-40, -40], "size": [80, 80],
        "step": 8}))
    print("ground", json.dumps({k: g[k] for k in g if k != "heights"}), g["heights"][5])
    assert g["step"] == 8 and len(g["heights"]) == 10 and all(len(r) == 10
        for r in g["heights"]), g
    if "map" in g:
        x0, z0, mw, md = g["map"]
        for j, r in enumerate(g["heights"]):
            for i, h in enumerate(r):
                x, z = -40 + 8 * i, -40 + 8 * j
                assert (h is None) == (g["surface"] == "voxels" and not (x0 <= x <
                    x0 + mw and z0 <= z < z0 + md)), (x, z, h, g["map"])
    assert json.loads(call(tok, "get_ground", {"at": [0, 0], "size": [1024, 1024]}))["step"] == 16
    call(tok, "get_ground", {"at": [0, 0], "size": [2000, 10]}, error=True)
    call(tok, "get_ground", {"at": [0, 0], "size": [100, 100], "step": 1}, error=True)
    call(tok, "get_ground", {"at": [0, 0, 0], "size": [10, 10]}, error=True)
    # The ground's top cell is no air; a section nobody loaded is loaded for
    # get_voxels (generated as a player near it would)
    h0 = g["heights"][5][5]
    if g["surface"] == "voxels" and h0 is not None:
        top = json.loads(call(tok, "get_voxels", {"at": [0, int(h0), 0],
            "size": [1, 1, 1]}))
        assert top["layers"][0][0] not in ".?", top
    loaded = {tuple(s) for s in g["loaded_sections"]}
    fresh = [(sx, sy, sz) for sy in range(3, -3, -1) for sx in range(-1, 1)
        for sz in range(-1, 1) if (sx, sy, sz) not in loaded]
    print("loaded sections", sorted(loaded), "not:", fresh[:4])
    if fresh:
        sx, sy, sz = fresh[0]
        q = {"at": [sx * 64, sy * 64, sz * 64], "size": [1, 1, 1]}
        v = json.loads(call(tok, "get_voxels", q))
        assert v.get("sections_loaded") == 1, v
        # (generated a moment later: "?", being generated, until then)
        for i in range(40):
            if v["layers"][0][0] != "?":
                break
            assert "being generated" in v["not_loaded"], v
            time.sleep(0.25)
            v = json.loads(call(tok, "get_voxels", q))
        assert v["layers"][0][0] != "?" and v["key"][v["layers"][0][0]] != "undefined", v
        print("section", (sx, sy, sz), "loaded, read after", i, "more asks:", v["key"])
        # Listed by get_ground unless the streamer has unloaded it since
        # (no player near it: its next pass may): then get_voxels has to
        # load it again ([KIT_AGENTS_LOADED_SECTIONS])
        g = json.loads(call(tok, "get_ground", {"at": [sx * 64, sz * 64], "size": [1, 1]}))
        if [sx, sy, sz] not in g["loaded_sections"]:
            v = json.loads(call(tok, "get_voxels", q))
            assert v.get("sections_loaded") == 1, (g, v)
            print("section", (sx, sy, sz), "unloaded before get_ground")
    # Every edit of this phase taken back (no state between: the minute's
    # calls)
    left = state(tok)["undo"]
    while left > undo0:
        left = int(re.search(r"(\d+) more to undo", call(tok, "undo"))[1])
    st = state(tok)
    assert sorted(e["id"] for e in st["entities"]) == before, st["entities"]
elif phase == "gone":
    refused(401, -32001, sys.argv[3], {"jsonrpc": "2.0", "id": 1, "method": "ping"})
elif phase == "off":
    b, h = refused(403, -32001, sys.argv[3], {"jsonrpc": "2.0", "id": 1, "method": "ping"})
    assert "Agent access is off" in b, b
elif phase == "admin":
    adm = sys.argv[3]
    assert call(adm, "set_builder", {"name": "kitboss", "on": True}) == "kitboss is a builder"
    for i in range(130):
        s, b, h = post(adm, {"jsonrpc": "2.0", "id": i, "method": "ping"})
        if s == 429:
            break
        assert s == 200, (s, b)
    assert s == 429 and json.loads(b)["error"]["code"] == -32000, (i, s, b)
    print("429 after", i, "pings")
print("ok:", phase)
PY
python3 -I "$t/mcp.py" main "$url" "$tok" > "$t/main.log" 2>&1 ||
	fail "the MCP run: $(tail -5 "$t/main.log") ($t/main.log, $SL)"
cat "$t/main.log"
for re in "An edit by kitboss's agent: placed kit/timer [0-9]+" \
		"An edit by kitboss's agent: set [0-9]+'s kit/timer interval to 0.2" \
		"An edit by kitboss's agent: linked [0-9]+.tick -> [0-9]+.count" \
		"An undo by kitboss's agent: " "kitboss's agent \(\"My agent\", builder token\) is here"; do
	grep -aqE "$re" "$SL" || fail "no \"$re\" in $SL"
done
python3 -I "$t/mcp.py" build "$url" "$tok" > "$t/build.log" 2>&1 ||
	fail "the MCP build run: $(tail -5 "$t/build.log") ($t/build.log, $SL)"
cat "$t/build.log"
python3 -I "$t/mcp.py" visuals "$url" "$adm" > "$t/visuals.log" 2>&1 ||
	fail "the MCP visuals run: $(tail -5 "$t/visuals.log") ($t/visuals.log, $SL)"
cut -c1-300 "$t/visuals.log"
for re in "An edit by kitboss's agent: saved prefab kitboss/agentpair " \
		"kitboss's agent: placed .* in 4 of 4 cells .*, one undo" \
		"kitboss's agent tries entity [0-9]+'s add 3" \
		"kitboss's agent watches entity [0-9]+" \
		"kitboss's agent goes to the scene "; do
	grep -aqE "$re" "$SL" || fail "no \"$re\" in $SL"
done
await "$CL" 0 5 "kit editor: builder kitboss's agent "
# 3. Revoked on the page
step 10 "pause: the menu shown" "keypress Escape"
step 10 "accounts: agents: 2 tokens, on" "frames 3" 'click Button "My account*"' \
	"frames 5" 'click Button "Connect an agent..."'
m=$(mark "$SL")
step 10 "accounts: agents: revoked My agent" "frames 3" 'click Button "Revoke My agent"'
# (gone at once, not at its next request)
await "$SL" "$m" 5 "kitboss's agent left: its token was revoked"
python3 -I "$t/mcp.py" gone "$url" "$tok" || fail "the revoked token not refused"
# 4. The admin's switch
step 10 "[0-9]+ accounts listed" "frames 3" 'click Button "Accounts*"'
# (the page drawn again by the list after the result)
switch() # <on|off>: from the other
{
	local m=$(mark "$CL") from=on
	[ "$1" = on ] && from=off
	cmd "frames 3" "click Button \"Agents (MCP): $from*\""
	await "$CL" "$m" 10 "admin result: Agent access is $1"
	await "$CL" "$m" 10 "[0-9]+ accounts listed"
}
switch off
cmd "frames 5" "screenshot $t/switch.png"
python3 -I "$t/mcp.py" off "$url" "$adm" || fail "the admin token not refused while off"
switch on
python3 -I "$t/mcp.py" admin "$url" "$adm" || fail "the admin token's run ($SL)"
grep -aq "kitboss's agent made builder kitboss" "$SL" || fail "no admin edit by the agent ($SL)"
cmd "sync 2000" quit
exec 3>&-
wait $CLIENT 2>/dev/null
# 5. On a phone (a touch client, 412x915): a token made, each button of the
# page tapped (a tap fails on one off the screen or covered). By the kept
# login of 1 and with no password in the environment, so the page asks for it
# ([ACCOUNTS_STEP_1]): a wrong one is told so there, then the right one
cp -a "$t/cu" "$t/cu_phone"
cat > "$t/phone.cmds" <<EOF
wait_log_any 120000 Joined as kitboss
wait_log_any 60000 player physics enabled
frames 3
tap Button "Menu"
wait_log 10000 pause: the menu shown
frames 3
tap Button "My account*"
frames 5
tap Button "Connect an agent..."
wait_log 10000 accounts: agents: 1 tokens, on
frames 3
tap Button "Make a token..."
frames 3
tap Button "Make a token"
wait_log 10000 accounts: asked again: password
frames 5
screenshot $t/phone_password.png
text wrongpass99
frames 2
tap Button "Continue"
wait_log 10000 accounts: asked again: password: Wrong password
frames 5
screenshot $t/phone_wrong.png
delay 1000
text checkpass12
keypress Return
wait_log 10000 accounts: agents: a token made, builder
frames 3
tap Button "copy URL"
wait_log 10000 accounts: agents: the URL copied
tap Button "copy token"
wait_log 10000 accounts: agents: the token copied
tap Button "Claude Code"
wait_log 10000 accounts: agents: the Claude Code example shown
tap Button "copy Claude Code example"
wait_log 10000 accounts: agents: the Claude Code example copied
tap Button "JSON config"
wait_log 10000 accounts: agents: the JSON config example shown
frames 5
screenshot $t/phone.png
tap Button "copy JSON config example"
wait_log 10000 accounts: agents: the JSON config example copied
tap Button "Done"
frames 3
quit
EOF
run_client 60 "$t/phone.log" env DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 \
	BUILDAT_JOIN_PASSWORD= BUILDAT_TOUCH=1 timeout 240 bin/buildat \
	-C "$t/client_cache" -D "$t/cu_phone" -s localhost:$SERVER_PORT -w 412x915 \
	-l 3 -o sound_mute=1 -c @"$t/phone.cmds" || fail "the phone's page ($t/phone.log)"
for f in "$SL" "$CL" "$t/main.log"; do
	grep -aqF "${tok#bat_}" "$f" && fail "the builder token is in $f"
	grep -aqF "${adm#bat_}" "$f" && fail "the admin token is in $f"
done
grep -aqE "bat_[0-9a-f]{64}" "$t/phone.log" && fail "a token in $t/phone.log"
for p in token token_json tokens switch phone phone_password phone_wrong; do
	[ -s "$t/$p.png" ] || fail "no screenshot $t/$p.png"
done
echo "PASS: an agent token made, its address, the token and the examples copied apart and revoked on My account, the page's buttons tapped on a phone; Kit's MCP endpoint edits, runs, reads back and undoes as kitboss's agent with all its tools and its guide, refuses what it should; screenshots $t/token.png $t/token_json.png $t/tokens.png $t/switch.png $t/phone.png"
