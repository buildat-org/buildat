#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~30 s (2026-12-11)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/agents.h apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/geom.lua apps/floorplanner/main/client_lua/pick.lua
# [FP_FURNITURE_PARAM] Parametric furniture. alice (first_admin) on her
# server's p1: the Object tool's Shape "furniture", Piece "bed", a click
# in the plan: a bed (kind 9, piece 3) of the piece's size on the floor;
# by MCP every piece in a row, a piece 10 refused; the client's boxes and
# plan lines of each as geom.furniture makes them; shots in 3D and in the
# plan; exported, imported as p2: the same pieces there.
# The shots: <t>/furniture3d.png, furniture2d.png.
#   apps/floorplanner/furniture_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}" ] || skip "no display"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp fp_furniture; t=$CHECK_TMP
cd "$here/Build"
check_build
SL=$t/srv.log CL=$t/alice.log
mkdir -p "$t/user"
echo "name alice alicepass12" > "$t/user/first_admin"
srv() { start_server "$SL" "Listening at" 300 auto bin/buildat_server \
	-m ../apps/floorplanner -D "$t/user" -l 3 || fail "the server did not come up ($SL)"; }
srv
CHECK_PIDS+=($SERVER_PID)
client() { # <log> <cmd fifo> <window> [env...]
	local log=$1 fifo=$2 win=$3
	shift 3
	mkfifo "$fifo"
	sleep 600 > "$fifo" &
	CHECK_PIDS+=($!)
	env "$@" BUILDAT_FP_NAME=alice BUILDAT_FP_PASSWORD=alicepass12 BUILDAT_FP_PLAN=p1 \
		timeout 600 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" \
		-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w $win -l 3 -o sound_mute=1 -c - \
		< "$fifo" > "$log" 2>&1 &
	CLIENT=$!
	CHECK_PIDS+=($CLIENT)
}
client "$CL" "$t/alice.cmd" 1600x900
exec 3> "$t/alice.cmd"

cat > "$t/p.py" <<'PY'
import base64, hashlib, json, math, os, re, secrets, shutil, sys, time
import urllib.error, urllib.parse, urllib.request
phase, B, t, CL = sys.argv[1:5]
MCP = B + "/api/v1/mcp"
def ok(what):
    print("ok:", what, flush=True)
def until(f, what, secs=10):
    for i in range(secs * 5):
        v = f()
        if v:
            return v
        time.sleep(0.2)
    raise AssertionError("not in %d s: %s" % (secs, what))

# The client, by its command fifo (fd 3) and its log
def log():
    return open(CL, errors="replace").read()
def cmd(*lines):
    os.write(3, ("\n".join(lines) + "\n").encode())
def step(regex, *lines, secs=10):
    m = len(log())
    cmd(*lines)
    return until(lambda: re.search(regex, log()[m:]), regex, secs)
def shot(name):
    p = "%s/%s.png" % (t, name)
    m = len(log())
    cmd("frames 10", "screenshot " + p)
    until(lambda: "Wrote screenshot " + p in log()[m:], "the shot " + name)
    return p
# The client's curtains: id -> (drape, shown, fields, mat kind, lines,
# triangles, gap)
def seen():
    m = len(log())
    cmd("frames 2", "event fp_curtain")
    until(lambda: "fp_curtain: end" in log()[m:], "fp_curtain")
    out = {}
    for r in re.findall(r"fp_curtain: (\d+) drape (\d) shown (\d); w (\d+) h (\d+) "
            r"d (\d+) wave (\d+) stack (\d+) tie (\d+); mat \d+ kind (-?\d+); yaw \d+; "
            r"lines (\d+) (\d+); tris (-?\d+) gap (-?\d+)", log()[m:]):
        v = [int(x) for x in r]
        out[v[0]] = {"drape": v[1], "shown": v[2], "fields": tuple(v[3:9]),
            "kind": v[9], "lines": (v[10], v[11]), "tris": v[12], "gap": v[13]}
    return out

# MCP, signed in as a web agent's tool does
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None
op = urllib.request.build_opener(NoRedirect)
def req(method, url, body=None, headers={}):
    if isinstance(body, dict):
        body = urllib.parse.urlencode(body).encode()
        headers = dict({"Content-Type": "application/x-www-form-urlencoded"},
            **headers)
    r = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with op.open(r, timeout=30) as x:
            return x.status, x.read().decode(), x.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers
def sign_in(name, password):
    REDIR = "http://127.0.0.1:9/cb"
    s, b, h = req("POST", B + "/api/v1/oauth/register", json.dumps({
        "redirect_uris": [REDIR], "client_name": "fp check",
        "grant_types": ["authorization_code"], "response_types": ["code"],
        "token_endpoint_auth_method": "none"}).encode(),
        {"Content-Type": "application/json"})
    assert s == 201, (s, b)
    cid = json.loads(b)["client_id"]
    v = secrets.token_urlsafe(48)
    ch = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).decode().rstrip("=")
    s, b, h = req("GET", B + "/api/v1/oauth/authorize?" + urllib.parse.urlencode({
        "response_type": "code", "client_id": cid, "redirect_uri": REDIR,
        "state": "s", "code_challenge": ch, "code_challenge_method": "S256",
        "scope": "builder", "resource": MCP}))
    assert s == 200, (s, b[:2000])
    rid = re.search(r'name="rid" value="([0-9a-f]{32})"', b).group(1)
    s, b, h = req("POST", B + "/api/v1/oauth/authorize", {"rid": rid,
        "name": name, "password": password, "action": "allow"}, {"Origin": B})
    if s == 200 and 'name="host"' in b:
        # An admin's step after the sign-in
        s, b, h = req("POST", B + "/api/v1/oauth/authorize", {"rid": rid,
            "action": "allow"}, {"Origin": B})
    assert s == 303, (s, b[:2000])
    code = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)["code"][0]
    s, b, h = req("POST", B + "/api/v1/oauth/token", {"grant_type":
        "authorization_code", "code": code, "redirect_uri": REDIR,
        "code_verifier": v, "client_id": cid})
    assert s == 200, (s, b)
    return json.loads(b)["access_token"]
tok = sign_in("alice", "alicepass12")
n = 0
def call(name, args, error=False):
    global n
    n += 1
    s, b, h = req("POST", MCP, json.dumps({"jsonrpc": "2.0", "id": n,
        "method": "tools/call", "params": {"name": name, "arguments": args}}).encode(),
        {"Content-Type": "application/json", "Accept":
        "application/json, text/event-stream", "Authorization": "Bearer " + tok})
    assert s == 200, (name, s, b)
    r = json.loads(b)["result"]
    text = r["content"][0]["text"]
    assert r["isError"] == error, (name, json.dumps(args)[:300], text[:1500])
    return text
def edit(ops, plan="p1", error=False):
    r = call("edit", {"plan": plan, "ops": ops}, error)
    return r if error else json.loads(r)
PIECES = ("sofa", "table", "chair", "bed", "wardrobe", "shelf", "desk",
    "kitchen counter", "WC", "bath")
# Boxes a piece and those in the plan (geom.furniture's)
PARTS = (4, 5, 6, 3, 3, 9, 3, 3, 2, 5)
SHOWN = (4, 1, 2, 3, 3, 2, 1, 1, 2, 4)
SIZE = ((2000, 850, 900), (1600, 740, 900), (450, 900, 500), (1600, 900, 2100),
    (1000, 2100, 600), (800, 1800, 300), (1400, 740, 700), (2400, 900, 600),
    (380, 800, 650), (1700, 600, 750))
# The plan's pieces, by the server: instance id -> (piece, w, h, d, x, z)
def pieces(plan="p1"):
    es = json.loads(call("get_plan", {"plan": plan,
        "types": ["definition", "instance"]}))["entities"]
    ents = {e["id"]: e for e in es}
    out = {}
    for e in es:
        d = e["type"] == "instance" and ents.get(e["ints"]["def"])
        if d and d["ints"]["kind"] == 9:
            out[e["id"]] = tuple(d["ints"][f] for f in ("piece", "w", "h", "d")) + \
                (e["ints"]["x"], e["ints"]["z"])
    return out
def seen():
    m = len(log())
    cmd("frames 2", "event fp_furniture")
    until(lambda: "fp_furniture: end" in log()[m:], "fp_furniture")
    return {int(a): (int(b), int(c), int(d)) for a, b, c, d in re.findall(
        r"fp_furniture: (\d+) piece (\d+) parts (\d+) lines (\d+)", log()[m:])}

until(lambda: "Entered the plan p1" in log(), "the plan", 120)
step("server window: closed", "wait_log_any 30000 server window: the page ntfy",
    "frames 3", "click Button \"Don't add\"", secs=40)
# (the 3D view once before anything is placed, as curtain_check.sh's)
cmd("frames 3", "event fp_elec cam3d 0 1400 -3500 0 5", "frames 10", "keypress F1")
cmd("frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
    'click Text "fp_mode: Editing"', "delay 500", "keypress O", "delay 300")
def props_dropdowns(name):
    m = len(log())
    cmd("frames 5", "event fp_touch_targets " + name)
    r = until(lambda: re.search(r"fp shell: touch targets \(%s\): ([^\n]*)" % name,
        log()[m:]), "the targets")
    return sorted((d for d in (tuple(int(v) for v in e) for e in re.findall(
        r'DropDownList "(?!fp_mode"|fp_design_mode")[^"]*" (-?\d+) (-?\d+) (\d+) (\d+)', r.group(1)))
        if d[0] > 700), key=lambda d: d[1])
def click_dropdown(d):
    step("dropdown_", 'click DropDownList "*" %d %d' % (d[0] + d[2] // 2, d[1] + d[3] // 2),
        "wait_log 3000 dropdown_")
click_dropdown(props_dropdowns("kind")[0])
cmd("frames 3", 'click Text "furniture"')
click_dropdown(props_dropdowns("piece")[1])
cmd("frames 3", 'click Text "bed"', "frames 3", "mouse_pos 800 450", "frames 3",
    "mouse_down left", "frames 2", "mouse_up left")
ps = until(pieces, "a piece placed")
assert len(ps) == 1 and list(ps.values())[0][:4] == (3,) + SIZE[3], ps
ok("the Object tool's furniture, bed, a click: %s" % (list(ps.values())[0],))
es = {e["id"]: e for e in json.loads(call("get_plan", {"plan": "p1",
    "types": ["definition", "instance"]}))["entities"]}
bed = es[list(ps)[0]]["ints"]
lay, mat = bed["layout"], es[bed["def"]]["ints"]["mat"]
ops = []
for k, s in enumerate(SIZE):
    ops += [{"op": "create", "ent": {"id": -1 - 2 * k, "type": "definition", "ints": {
        "kind": 9, "piece": k, "w": s[0], "h": s[1], "d": s[2], "mat": mat}}},
        {"op": "create", "ent": {"id": -2 - 2 * k, "type": "instance", "ints": {
        "def": -1 - 2 * k, "layout": lay, "x": -5600 + k % 5 * 2800, "z": -2300 - k // 5 * 2000}}}]
edit(ops)
edit([{"op": "create", "ent": {"id": -100, "type": "definition", "ints": {
    "kind": 9, "piece": 10, "w": 100, "h": 100, "d": 100}}}], error=True)
ps = pieces()
assert sorted(p[0] for p in ps.values()) == sorted(list(range(10)) + [3]), ps
ok("by MCP every piece; a piece 10 refused")
def drawn():
    q = seen()
    return len(q) == 11 and q
q = until(drawn, "the pieces in the client")
for i, (piece, parts, lines) in q.items():
    assert (parts, lines) == (PARTS[piece], SHOWN[piece]), (PIECES[piece], parts, lines)
ok("in the client each piece's boxes and plan lines")
cmd("event fp_elec cam3d 0 4000 4500 180 30", "frames 10")
shot("furniture3d")
cmd("keypress F1", "frames 5")
shot("furniture2d")
want = sorted(p[:4] for p in ps.values())
m = step(r"fp notice: \w+: Exported to ([^\n]*\.fpplan)", 'click Button "Menu (Esc)"',
    "frames 3", 'click Button "Export this plan"')
shutil.copy(m.group(1), os.path.dirname(m.group(1)) + "/p2.fpplan")
step("Entered the plan p2", 'click Button "Menu (Esc)"', "frames 3",
    'click Button "Other plan..."', "wait_log 10000 Plans:", "frames 3",
    'click Button "Import a plan..."', "frames 3", 'click Button "Choose a file..."',
    "wait_log 5000 The file picker at", "frames 3", 'click Button "p2.fpplan"',
    "frames 3", 'click Button "Import"', secs=30)
got = sorted(p[:4] for p in pieces("p2").values())
assert got == want, (got, want)
ok("exported and imported as p2")
PY
python3 -I "$t/p.py" before "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" 3>&3 ||
	fail "the furniture's steps ($CL, $SL)"
grep -aq "stack traceback" "$CL" && fail "$(grep -a -m1 -A5 "stack traceback" "$CL")"
printf 'quit\n' >&3
echo "shots: $t/furniture3d.png $t/furniture2d.png"
echo "PASS: fp_furniture"
