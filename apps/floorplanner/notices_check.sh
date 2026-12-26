#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1.5 min (2026-12-01)
# covers: apps/floorplanner/main/client_lua/notices.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/init.lua
# [FP_NOTICES] The notices as toasts. alice (first_admin) on her server's
# p1, electrical_check's case drawn by the drive ("fp_elec case"); another
# client's edits are her agent's, by MCP (an edit there is not hers here).
# Desktop (1600x900):
#   1. the warnings' case added (an edit bringing 10 warnings): its toast
#      orange, full, with Undo, naming the edit and the first warning
#      ("(and 9 more)"), "10 warnings" over the toasts; the toast before
#      it (the case's edit, light blue) dim;
#   2. another client's edit: no toast, none dimmed;
#   3. Ctrl+G with nothing selected: a refusal, red and full; the warning's
#      toast dim, its Undo kept (its edit the undo stack's top); its Not
#      now: the 10 hidden (no count, no markers), the refusal still full
#      (a toast's button is no action), no Undo on the older edit's toast;
#   4. a toast's time short: the old edit's toast gone by time, the refusal
#      past that time still there and full;
#   5. an edit of SW X (height): a light blue toast, the refusal dim and
#      then gone by time; SW X's two warnings back (its thing changed);
#   6. an edit and three more: its toast gone by actions (not after two);
#   7. the count opens the Warnings list; Not now on "SW X: on no circuit":
#      one left, the newest toast dim (a panel's control pressed: an
#      action); another client's edit of SW X brings it back, no toast;
# Touch (BUILDAT_TOUCH=1, 412x900):
#   8. an edit's toast in the world's rect, off the corner button (the
#      count's row beside it); its Undo tapped: "Undone: ...", the toast
#      gone; [FP_TOUCH_NOTICE_FIT]: three edits, two toasts shown, a line
#      each; a tap on the newest's text: gone, nothing undone; a drag on
#      the world: the other gone in ~1.5 s (hurried); the warnings' case
#      again: its toast one line, the warning first, cut; Stop editing takes an
#      edit's toast away; the count tapped: the Circuits pane on Warnings;
#      back in viewing with the View sheet up ([FP_TOUCH_VIEWING]): Ctrl+G's
#      refusal at the world's top, over the sheet, a line.
# Shots (KEEP_TMP=1 keeps them): flash.png (the warning's toast as it
# came), desktop.png (refusal, dim toasts), list.png, touch.png,
# touch_two.png, touch_warn.png, touch_viewing.png.
#   apps/floorplanner/notices_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}" ] || skip "no display"
check_tmp fp_notices; t=$CHECK_TMP
cd "$here/Build"
check_build
SL=$t/srv.log
mkdir -p "$t/user"
echo "name alice alicepass12" > "$t/user/first_admin"
start_server "$SL" "Listening at" 300 auto bin/buildat_server \
	-m ../apps/floorplanner -D "$t/user" -l 3 || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)

cat > "$t/p.py" <<'PY'
import base64, hashlib, json, os, re, secrets, sys, time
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
def log():
    return open(CL, errors="replace").read()
def cmd(*lines):
    os.write(3, ("\n".join(lines) + "\n").encode())
def step(regex, *lines, secs=10):
    m = len(log())
    cmd(*lines)
    return until(lambda: re.search(regex, log()[m:]), regex, secs)
n_q = 0
def toasts(hidden_too=True):
    # The count and the toasts, newest first: (kind, state, undo, age ms,
    # rect, text); hidden_too=False: those shown
    global n_q
    n_q += 1
    r = step(r"fp notices \(q%d\): count (\d+), (\d+)(: [^\n]*)?\n" % n_q, "frames 2",
        "event fp_notices q%d" % n_q).group(0)
    count = int(re.search(r"count (\d+)", r).group(1))
    out = [(k, s, bool(u), int(a), [int(v) for v in rect.split()], x) for k, s, u, hid, a, rect, x
        in re.findall(r'(\w+) (full|dim)( undo)?( hidden)? (\d+) ms at ([-\d ]+) "([^"]*)"', r)
        if not (hidden_too is False and hid)]
    return count, out
def shot(name):
    cmd("frames 2", "screenshot %s/%s" % (t, name))
    until(lambda: os.path.exists("%s/%s" % (t, name)), name)

# MCP, signed in as a web agent's tool does: alice's agent, another client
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
tok = sign_in("alice", "alicepass12")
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
def agent_sets(box, **ints):
    # Another client's edit: the box's fields, by MCP; seen in alice's client
    es = json.loads(call("get_plan", {"plan": "p1", "types": ["ebox"]}))["entities"]
    bid = [e["id"] for e in es if e["strs"].get("name") == box][0]
    m = len(log())
    call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": bid, "ints": ints}}]})
    return m

if phase == "touch":
    until(lambda: "Entered the plan p1" in log(), "the plan", 120)
    step("fp shell on", "frames 3", 'tap Button "Start editing"', secs=20)
    cmd("event fp_elec view 4500 3500 9000 select", "frames 5")
    step(r"fp edit line: Switch box SW Y: height", "event fp_elec boxset SW Y height 1150")
    c, ts = toasts()
    world = [int(v) for v in re.findall(r"fp shell: pixels: the world (\d+) (\d+) (\d+) (\d+)",
        log())[-1]]
    corner = [int(v) for v in re.findall(r'fp shell: the corner "[^"]+" at (\d+) (\d+) (\d+) (\d+)',
        log())[-1]]
    k, s, u, a, (x, y, w, h), text = ts[0]
    print("touch: world %s, corner %s, the toast %s" % (world, corner, ts[0]))
    assert (k, s, u) == ("edit", "full", True) and "SW Y: height 1050 -> 1150" in text, ts[0]
    assert world[0] <= x and world[1] <= y and x + w <= world[0] + world[2] and \
        y + h <= world[1] + world[3], (world, ts[0])
    assert x + w <= corner[0] or y >= corner[1] + corner[3], (corner, ts[0])
    ok("touch: the edit's toast in the world, off the corner button, with Undo")
    shot("touch.png")
    step(r"fp notice gone \(tapped\): Switch box SW Y: height 1050 -> 1150",
        'tap Button "edit line undo"')
    c, ts = toasts()
    assert ts[0][0] == "edit" and ts[0][1] == "full" and not ts[0][2] and \
        ts[0][5].startswith("Undone: Switch box SW Y") and \
        len(ts) == 1, ts
    ok("touch: its Undo: \"%s\", the toast tapped gone" % ts[0][5])
    # [FP_TOUCH_NOTICE_FIT] Three edits: two shown, one line each; a tap on
    # the newest's text takes it away and undoes nothing
    for hgt in (1160, 1170, 1180):
        step(r"fp edit line: Switch box SW Y: height \d+ -> %d" % hgt,
            "event fp_elec boxset SW Y height %d" % hgt)
    c, ts = toasts(False)
    print("touch: three edits: %s" % ts)
    assert len(ts) == 2 and ts[0][5].endswith("-> 1180"), ts
    for k, st, u, a, (x, y, w, h), text in ts:
        assert h <= 64, ts
    ok("touch: three edits, two shown, one line each (%d and %d px)" % (ts[0][4][3], ts[1][4][3]))
    shot("touch_two.png")
    x, y, w, h = ts[0][4]
    m = len(log())
    step(r"fp notice gone \(tapped\): Switch box SW Y: height 1170 -> 1180",
        "tap %d %d" % (x + 10, y + h // 2), "frames 3")
    c, ts = toasts(False)
    assert "Undone" not in log()[m:] and ts and ts[0][5].endswith("-> 1170"), ts
    ok("touch: a tap on a toast takes it away, nothing undone")
    # A drag on the world: the toasts left go in 1.5 s, not N.seconds (20)
    world = [int(v) for v in re.findall(r"fp shell: pixels: the world (\d+) (\d+) (\d+) (\d+)",
        log())[-1]]
    x0, y0 = world[0] + world[2] // 2, world[1] + world[3] * 3 // 4
    m = len(log())
    cmd("mouse_pos %d %d" % (x0, y0), "finger_down 1 %d %d" % (x0, y0), "mouse_down left",
        "frames 2")
    for i in range(1, 11):
        cmd("finger_move 1 %d %d" % (x0 + 6 * i, y0), "mouse_pos %d %d" % (x0 + 6 * i, y0),
            "frames 1")
    cmd("frames 3", "mouse_up left", "finger_up 1")
    until(lambda: re.search(r"fp notices: \d+ hurried", log()[m:]), "hurried")
    t0 = time.time()
    until(lambda: re.search(r"fp notice gone \(hurried\): Switch box SW Y: height 1160 -> 1170",
        log()[m:]), "the toast gone, hurried", 5)
    ok("touch: a drag on the world: the toast gone %.1f s after it" % (time.time() - t0))
    # An edit with a warning: its line the warning first, cut
    step(r"fp notice: warn: Placed Junction box Lone", "event fp_elec warncase", secs=20)
    shot("touch_warn.png")
    r = step(r"fp notices \(qw\): [^\n]*\n", "frames 2", "event fp_notices qw").group(0)
    m = re.search(r'warn full undo \d+ ms at -?\d+ -?\d+ \d+ (\d+) "[^"]*" shown "([^"]*)"', r)
    assert m and int(m[1]) <= 64 and m[2].startswith("Warning: ") and m[2].endswith("..."), r
    ok("touch: a warning's toast a line, \"%s\"" % m[2])
    # (one more for the end of editing to take away)
    step(r"fp edit line: Switch box SW Y: height \d+ -> 1190",
        "event fp_elec boxset SW Y height 1190")
    assert c > 0, c
    step(r"fp shell: the palette pane", 'tap Button "notices warnings"')
    m = step(r"fp elec warnings w: (\d+), markers \d+, page (\w+)", "event fp_elec warnings w")
    assert m.group(2) == "warnings", m.group(0)
    ok("touch: the count (%d) opens the Electrical pane on Warnings" % c)
    # ([FP_TOUCH_VIEWING]) Viewing with a sheet up: the toasts at the
    # world's top, over the sheet's head; the bar is at the foot
    # ([FP_VIEW_BAR])
    step("fp shell viewing", 'tap Button "shell corner"', secs=20)
    until(lambda: re.search(r"fp notice gone \(context\): Switch box SW Y: height 1180 -> 1190",
        log()), "the edit's toast gone with editing", 5)
    ok("touch: Stop editing takes the edit's toast away")
    step(r"fp shell: the \.\.\. menu: ", 'tap Button "shell more"', "frames 5")
    m = step(r'fp shell: the sheet "Electrical" at (\d+) (\d+) (\d+) (\d+)', 'tap Button "menu Electrical"')
    sheet = [int(v) for v in m.groups()]
    world = [int(v) for v in re.findall(r"fp shell: pixels: the world (\d+) (\d+) (\d+) (\d+)",
        log())[-1]]
    step(r"fp notice: error: ", "keydown ctrl", "keypress G", "keyup ctrl")
    c, ts = toasts()
    print("touch, viewing: world %s, the Electrical sheet %s, toasts %s" % (world, sheet, ts))
    assert ts and world[1] == 0 and sheet[1] + sheet[3] <= world[3] < 900, (world, sheet, ts)
    for k, st, u, a, (x, y, w, h), text in ts:
        assert y >= world[1] and y + h <= sheet[1] - 48 and h <= 40, (world, sheet, ts)
    ok("touch, viewing: the toasts at the top, over the sheet, the refusal a line")
    shot("touch_viewing.png")
    assert "Failed to run function" not in log(), "a Lua error in the client"
    sys.exit(0)

until(lambda: "Entered the plan p1" in log(), "the plan", 120)
step("server window: closed", "wait_log_any 30000 server window: the page ntfy",
    "frames 3", "click Button \"Don't add\"", secs=40)
cmd("frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
    'click Text "fp_mode: Editing"', "sync 5000")
for w in ["0 0 9000 0", "0 0 0 7000", "6000 0 6000 7000", "9000 0 9000 4000",
        "0 7000 6000 7000", "0 4000 9000 4000"]:
    cmd("event fp_wall " + w, "sync 5000")
step("fp elec: case", "event fp_elec case", "sync 5000")
cmd("event fp_elec view 4500 3500 9000 select", "frames 5", "event fp_notices seconds 100")
# 1. an edit bringing warnings
step(r"fp notice: warn: ", "event fp_elec warncase")
shot("flash.png")
c, ts = toasts()
assert c == 10, c
k, s, u, a, rect, text = ts[0]
assert (k, s, u) == ("warn", "full", True), ts[0]
assert text == "Placed Junction box Lone and 10 more / Warning: Circuit 5: no runs (and 9 more)", text
assert ts[1][:3] == ("edit", "dim", False) and ts[1][5].startswith("Placed Board Main board"), ts[1]
ok("the warnings' case: \"%s\", orange, full, Undo; 10 warnings; the case's edit dim" % text)
# 2. another client's edit
agent_sets("SW W", height=1000)
cmd("sync 5000")
c2, ts2 = toasts()
assert [x[:3] + (x[5],) for x in ts2] == [x[:3] + (x[5],) for x in ts], (ts, ts2)
ok("another client's edit: no toast, none dimmed")
# 3. a refusal
step(r"fp notice: error: Select two objects", "keydown ctrl", "keypress G", "keyup ctrl")
c, ts = toasts()
assert ts[0][:3] == ("error", "full", False) and ts[1][:3] == ("warn", "dim", True), ts
step(r"fp notices: 0 warnings shown", 'click Button "notice not now"')
m = step(r"fp elec warnings n: (\d+), markers (\d+)", "event fp_elec warnings n")
assert m.group(1) == "10" and m.group(2) == "0", m.group(0)
c, ts = toasts()
assert c == 0 and [x[:3] for x in ts] == [("error", "full", False), ("edit", "dim", False)], ts
ok("Ctrl+G: \"%s\" red and full; Not now: 10 hidden, no markers, the refusal full" % ts[0][5])
shot("desktop.png")
# 4. time
step(r"fp notice gone \(time\): Placed Board", "event fp_notices seconds 0.3")
c, ts = toasts()
assert len(ts) == 1 and ts[0][:2] == ("error", "full") and ts[0][3] > 300, ts
ok("time: the old edit's toast gone; the refusal, %d ms old, still full" % ts[0][3])
# 5. the next action
cmd("event fp_notices seconds 100")
step(r"fp edit line: Switch box SW X: height 1050 -> 1100", "event fp_elec boxset SW X height 1100")
c, ts = toasts()
assert ts[0][:3] == ("edit", "full", True) and ts[1][:2] == ("error", "dim"), ts
assert c == 2, c
step(r"fp notice gone \(time\): Select two", "event fp_notices seconds 0.3")
cmd("event fp_notices seconds 100")
ok("an edit: light blue, the refusal dim then gone by time; SW X's 2 warnings back")
# 6. actions
for i, hgt in enumerate([1110, 1120, 1130, 1140]):
    step(r"fp edit line: Switch box SW X: height \d+ -> %d" % hgt,
        "event fp_elec boxset SW X height %d" % hgt)
    c, ts = toasts()
    there = any("1100 -> 1110" in x[5] for x in ts)
    assert there == (i < 3), (i, ts)
assert re.search(r"fp notice gone \(actions\): Switch box SW X: height 1100 -> 1110", log())
ok("actions: the edit's toast there after two more, gone after three")
# 7. the count opens the list; Not now there; another client's change
step(r"fp elec: not now: SW X: on no circuit", 'click Button "notices warnings"', "frames 5",
    'click Button "not now SW X: on no circuit"')
c, ts = toasts()
assert c == 1, c
shot("list.png")
m = agent_sets("SW X", height=1200)
until(lambda: re.search(r"fp notices: 2 warnings shown", log()[m:]), "SW X's warning back")
c2, ts2 = toasts()
assert ts[0][1] == "dim", ts
assert [x[5] for x in ts2] == [x[5] for x in ts] and ts2[0][1] == "dim", (ts, ts2)
ok("the list's Not now: 1 left, the newest toast dim; another client's change to SW X: 2, no toast")
assert "Failed to run function" not in log(), "a Lua error in the client"
cmd("quit")
PY

client() { # log fifo size [env...]
	local l=$1 f=$2 size=$3; shift 3
	mkfifo "$f"
	env "$@" BUILDAT_FP_NAME=alice BUILDAT_FP_PASSWORD=alicepass12 BUILDAT_FP_PLAN=p1 \
		timeout 300 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" \
		-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w $size -l 3 -o sound_mute=1 -c - \
		< "$f" > "$l" 2>&1 &
	CLIENT=$!
	CHECK_PIDS+=($CLIENT)
}
client "$t/desk.log" "$t/desk.cmd" 1600x900
exec 3> "$t/desk.cmd"
python3 -I "$t/p.py" desk "http://127.0.0.1:$SERVER_PORT" "$t" "$t/desk.log" 3>&3 ||
	fail "the desktop's steps ($t/desk.log, $SL)"
exec 3>&-
for i in $(seq 50); do kill -0 $CLIENT 2>/dev/null || break; sleep 0.2; done
client "$t/touch.log" "$t/touch.cmd" 412x900 BUILDAT_TOUCH=1
exec 3> "$t/touch.cmd"
python3 -I "$t/p.py" touch "http://127.0.0.1:$SERVER_PORT" "$t" "$t/touch.log" 3>&3 ||
	fail "the touch steps ($t/touch.log)"
printf 'quit\n' >&3
echo "PASS: the notices: kinds, freshness (actions, time, others' edits), the warnings' toast, count and Not now; desktop and touch"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/flash.png $t/desktop.png $t/list.png $t/touch.png $t/touch_two.png $t/touch_warn.png $t/touch_viewing.png"; fi
