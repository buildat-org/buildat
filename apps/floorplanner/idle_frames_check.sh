#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-18)
# covers: src/client/app.cpp apps/floorplanner/main/client_lua/init.lua apps/floorplanner/main/client_lua/editor.lua
# [CLIENT_IDLE_FRAMES]: with a plan open and nothing happening the client
# draws no frames (the floor's one in 5 s at most), and wakes at once:
#   1. Still for 3 s: the frame after it is the first in ~3 s, and a
#      screenshot before and after the stretch is the same.
#   2. The window resized while still (xdotool on it alone; a key sent
#      to an unfocused window never reached it): a frame for it within a
#      frame's time of its event.
#   3. Another client's edit (an agent's, by MCP) while still: a frame for
#      its packet, and the wall it made drawn.
# Read from the client's "idle frames:" lines (-l 4).
#   apps/floorplanner/idle_frames_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}" ] || skip "no display"
command -v xdotool > /dev/null || skip "no xdotool"
check_tmp fp_idle; t=$CHECK_TMP
trap check_cleanup EXIT
cd "$here/Build"
check_build
SL=$t/srv.log
mkdir -p "$t/user"
echo "name alice alicepass12" > "$t/user/first_admin"
start_server "$SL" "Listening at" 300 auto bin/buildat_server \
	-m ../apps/floorplanner -D "$t/user" -l 3 || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)

cat > "$t/p.py" <<'PY'
import base64, hashlib, json, os, re, secrets, subprocess, sys, time
import urllib.error, urllib.parse, urllib.request
from PIL import Image, ImageChops
B, t, CL, pid = sys.argv[1:5]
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
def log():
    return open(CL, errors="replace").read()
def cmd(*lines):
    os.write(3, ("\n".join(lines) + "\n").encode())
def step(regex, *lines, secs=10):
    m = len(log())
    cmd(*lines)
    return until(lambda: re.search(regex, log()[m:]), regex, secs)
def shot(name):
    cmd("screenshot %s/%s" % (t, name))
    until(lambda: os.path.exists("%s/%s" % (t, name)), name)
    time.sleep(0.2)
    return Image.open("%s/%s" % (t, name)).convert("RGB")
IDLE = r"idle frames: frame (\d+) after (\d+) ms still: ([^,\n]*)(?:, its event \(SDL (\d+)\) (\d+) ms before)?"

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
        s, b, h = req("POST", B + "/api/v1/oauth/authorize", {"rid": rid,
            "action": "allow"}, {"Origin": B})
    assert s == 303, (s, b[:2000])
    code = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)["code"][0]
    s, b, h = req("POST", B + "/api/v1/oauth/token", {"grant_type":
        "authorization_code", "code": code, "redirect_uri": REDIR,
        "code_verifier": v, "client_id": cid})
    assert s == 200, (s, b)
    return json.loads(b)["access_token"]
n = 0
def call(name, args):
    global n
    n += 1
    s, b, h = req("POST", MCP, json.dumps({"jsonrpc": "2.0", "id": n,
        "method": "tools/call", "params": {"name": name, "arguments": args}}).encode(),
        {"Content-Type": "application/json", "Accept":
        "application/json, text/event-stream", "Authorization": "Bearer " + tok})
    assert s == 200, (name, s, b)
    r = json.loads(b)["result"]
    assert not r["isError"], (name, r["content"][0]["text"][:1500])
    return r["content"][0]["text"]

until(lambda: "Entered the plan p1" in log(), "the plan", 120)
tok = sign_in("alice", "alicepass12")
step("server window: closed", "wait_log_any 30000 server window: the page ntfy",
    "frames 3", "click Button \"Don't add\"", secs=40)
# 1. Still: no frame for 3 s, the picture the same
cmd("frames 3", "delay 1500")
a = shot("a.png")
m = len(log())
cmd("wait_log_absent 3000 nothing at all")
b = shot("b.png")
ls = re.findall(IDLE, log()[m:])
# (the wait's own line from standard input is a frame: the one after it)
still = [l for l in ls if int(l[1]) >= 2900]
assert still, ls
assert ImageChops.difference(a, b).getbbox() is None, "the picture changed while still"
ok("still: frame %s after %s ms (%s), the picture the same" % still[0][:3])
# 2. A resize while still: its frame at once
kid = subprocess.run(["pgrep", "-P", pid], capture_output=True, text=True).stdout.split()
win = kid and subprocess.run(["xdotool", "search", "--pid", kid[0]], capture_output=True,
    text=True).stdout.split()
assert win, "no window for the client"
m = len(log())
cmd("wait_log_absent 3000 nothing at all")
time.sleep(1)
# (each of its windows: SDL has one unmapped beside the one shown)
for w in win:
    subprocess.run(["xdotool", "windowsize", w, "1000", "720"], check=True)
r = until(lambda: [x for x in re.finditer(IDLE, log()[m:]) if x.group(3) == "input"],
    "a frame for the resize", 5)[0]
assert r.group(3) == "input" and int(r.group(2)) >= 500 and r.group(5) is not None and \
    int(r.group(5)) <= 20, r.group(0)
ok("a resize while still: \"%s\"" % r.group(0))
until(lambda: "wait_log_absent" in log()[m:] and "not seen in 3000 ms" in log()[m:], "the wait", 5)
# 3. Another client's edit while still: a frame for its packet, drawn
lay = [e["id"] for e in json.loads(call("get_plan", {"plan": "p1"}))["entities"]
    if e["type"] == "layout"][0]
cmd("wait_log_absent 3000 nothing at all")
time.sleep(1)
m = len(log())
N = lambda i, x, z: {"op": "create", "ent": {"id": i, "type": "node",
    "ints": {"layout": lay, "x": x, "z": z}}}
call("edit", {"plan": "p1", "ops": [N(-1, -2000, 0), N(-2, 2000, 0),
    {"op": "create", "ent": {"id": -3, "type": "wall", "ints": {"a": -1, "b": -2}}}]})
r = until(lambda: [x for x in re.finditer(IDLE, log()[m:]) if x.group(3) != "a drive's step"],
    "a frame for the edit", 5)[0]
assert r.group(3) == "redraw()", r.group(0)
ok("another's edit while still: \"%s\"" % r.group(0))
until(lambda: "not seen in 3000 ms" in log()[m:], "the wait", 5)
c = shot("c.png")
assert ImageChops.difference(b, c).getbbox() is not None, "the wall not drawn"
ok("its wall drawn")
assert "Failed to run function" not in log(), "a Lua error in the client"
cmd("quit")
PY

mkfifo "$t/c.cmd"
BUILDAT_FP_NAME=alice BUILDAT_FP_PASSWORD=alicepass12 BUILDAT_FP_PLAN=p1 \
	timeout 200 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" \
	-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w 1000x700 -l 4 -o sound_mute=1 -c - \
	< "$t/c.cmd" > "$t/c.log" 2>&1 &
CLIENT=$!
CHECK_PIDS+=($CLIENT)
exec 3> "$t/c.cmd"
python3 -I "$t/p.py" "http://127.0.0.1:$SERVER_PORT" "$t" "$t/c.log" $CLIENT 3>&3 ||
	fail "the steps ($t/c.log, $SL)"
exec 3>&-
echo "PASS: idle frames: none while still, the picture kept; a resize and another's edit wake it at once"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/a.png $t/b.png $t/c.png"; fi
