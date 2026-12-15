#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~30 s (2026-12-05)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/agents.h apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/main/client_lua/geom.lua apps/floorplanner/main/client_lua/pick.lua
# [FP_CURTAIN] Curtains. alice (first_admin) on her server's p1:
#   1. the Object tool's Shape "curtain", a line dragged in the plan a
#      little off square, in a fresh plan (white drywall its only entry):
#      a curtain along the drag (yaw 0) from where it was pressed (each
#      drag's start is checked), 150 deep (the panel's, not the
#      drag's other side), of a new "Fabric" entry, closed; a sheer
#      (glass) and a lamp entry by MCP;
#   2. its states: slid open by its panel's State dropdown, tied back as
#      the panel does (event fp_curtain), each seen by get_plan (through
#      the server), in the client its cloth's triangles and its gap (its
#      inner edge at its top from its middle line, by geom: 0 closed, 35 %
#      of the width slid open), shot in 3D and in the plan; Ctrl+Z back to
#      slid;
#      in 3D through its gap a right click (the use key's) turns off a
#      lamp behind it, one on its cloth ties it back; walking: closed it
#      stops the walker, slid open the walker goes through its middle;
#      tied back, a right click through its opening under the tie turns
#      the lamp on; in the plan a click on its middle selects a box under
#      it slid open, the curtain closed; a rail drawn to a wall ends at
#      its face (the snap's on its centreline), one to an L's corner node
#      where it meets the walls;
#   3. by MCP a sheer one tied back (stack 300, tie 900) made, its shot;
#      a wave of 5 and a drape of 3 refused; Ctrl+C, Ctrl+V: the copy's
#      fields and state the curtain's, undone; a linked clone by MCP slid
#      open beside it tied back, its wave changed: both take it, each
#      keeps its state;
#   4. exported (Menu, Export this plan), imported as p2: get_plan of p2
#      has both curtains, their fields and states;
#   5. the server restarted: p1's and p2's curtains as they were;
#   6. a phone (BUILDAT_TOUCH=1): the curtain selected, its panel's State
#      dropdown (the pane swiped up to it, past the view's foot) tapped
#      to closed (touch.png).
# The shots: <t>/closed.png, slid.png, tied.png (3D), plan_*.png (the
# plan's lines), under_tie.png (the lamp under the tie), rail_wall.png
# (the plan, a rail drawn to a wall), rail_corner.png (to an L's corner),
# sheer.png.
#   apps/floorplanner/curtain_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}" ] || skip "no display"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp fp_curtain; t=$CHECK_TMP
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
client "$CL" "$t/alice.cmd" 1100x800
exec 3> "$t/alice.cmd"

cat > "$t/p.py" <<'PY'
import base64, hashlib, json, math, os, re, secrets, shutil, sys, time
import urllib.error, urllib.parse, urllib.request
phase, B, t, CL = sys.argv[1:5]
MCP = B + "/api/v1/mcp"
FIELDS = ("w", "h", "d", "wave", "stack", "tie")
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
# The plan's curtains, by the server: instance id -> (drape, fields, mat
# name and kind, x, z, yaw, def)
def curtains(plan="p1"):
    es = json.loads(call("get_plan", {"plan": plan,
        "types": ["definition", "instance", "palette"]}))["entities"]
    ents = {e["id"]: e for e in es}
    out = {}
    for e in es:
        d = e["type"] == "instance" and ents.get(e["ints"]["def"])
        if d and d["ints"]["kind"] == 8:
            out[e["id"]] = {"drape": e["ints"]["drape"], "fields": tuple(
                d["ints"][f] for f in FIELDS), "mat": ents[d["ints"]["mat"]]["strs"]["name"],
                "kind": ents[d["ints"]["mat"]]["ints"]["kind"], "x": e["ints"]["x"],
                "z": e["ints"]["z"], "yaw": e["ints"]["yaw"], "def": d["id"]}
    return out
def drape_is(cid, v, plan="p1"):
    until(lambda: curtains(plan)[cid]["drape"] == v, "curtain %d drape %d on the "
        "server" % (cid, v))
    until(lambda: (lambda c: c.get(cid, {}).get("shown") == v)(seen()),
        "curtain %d drape %d in the client" % (cid, v))
def state_file():
    return t + "/state.json"

if phase == "after":
    want = json.load(open(state_file()))
    for plan in ("p1", "p2"):
        got = sorted((c["drape"], c["fields"], c["mat"]) for c in curtains(plan).values())
        assert got == [tuple([a, tuple(b), c]) for a, b, c in want], (plan, got, want)
    ok("after the restart: p1's and p2's curtains as they were: %s" % want)
    sys.exit(0)

if phase == "touch":
    # 6. the panel's State dropdown (its only one) on a phone
    want = json.load(open(state_file()))
    until(lambda: "Entered the plan p1" in log(), "the plan", 120)
    step("fp shell on", "frames 3", 'tap Button "Start editing"', secs=20)
    cid = min(c for c in curtains() if curtains()[c]["mat"] == "Fabric")
    step("fp_select: ", "event fp_select %d" % cid)
    # The State dropdown (not the touch bar's "shell view", [FP_VIEW_BAR]),
    # the pane's view (its scroll bar's top and foot) and its fields
    def targets(what):
        m = len(log())
        cmd("frames 5", "event fp_touch_targets " + what)
        r = until(lambda: re.search(r"fp shell: touch targets \(%s\): ([^\n]*)" % what,
            log()[m:]), "the touch targets")
        dd = [tuple(int(v) for v in e) for e in re.findall(
            r'DropDownList "(?!shell view")[^"]*" (-?\d+) (-?\d+) (\d+) (\d+)', r.group(1))]
        assert len(dd) == 1, r.group(1)
        sb = re.search(r'ScrollBar "[^"]*" -?\d+ (-?\d+) \d+ (\d+)', r.group(1))
        assert sb, ("no scroll bar (the pane's view) in the targets", r.group(1))
        fs = [tuple(int(v) for v in e) for e in re.findall(
            r'LineEdit "[^"]*" (-?\d+) (-?\d+) (\d+) (\d+)', r.group(1))]
        return dd[0], (int(sb.group(1)), int(sb.group(1)) + int(sb.group(2))), fs, r.group(1)
    (x, y, w, h), (top, foot), fs, line = targets("cur")
    # [FP_TOUCH_PROPS_WIDE] Left of the pane's scroll bar (its Material line
    # made the rows 464 px wide, past the 412 px screen)
    sx = int(re.search(r'ScrollBar "[^"]*" (-?\d+)', line).group(1))
    assert x + w <= sx, ("the State dropdown past the pane's scroll bar", sx, line)
    # Past the view's foot (under the bar since [FP_VIEW_BAR]): the pane
    # swiped up as a finger does, begun on a field in view (the shell's
    # own scroll, 1:1, no glide), held before it is let go
    if y + h > foot:
        fx, fy = next((a + c // 2, b + d // 2) for a, b, c, d in fs if b >= top and
            b + d <= foot)
        dy = y + h - foot + 20
        cmd("finger_down 1 %d %d" % (fx, fy), "frames 2",
            *[c for i in range(1, 11) for c in ("finger_move 1 %d %d" % (fx, fy - dy * i // 10),
                                               "frames 2")],
            "frames 3", "finger_up 1")
        (x, y, w, h), (top, foot), fs, line = targets("scrolled")
    assert y >= top and y + h <= foot, ("the dropdown not in the pane's view", top, foot, line)
    step(r"dropdown_\d+ open", 'tap DropDownList "*" %d %d' % (x + w // 2, y + h // 2))
    cmd("frames 5", 'tap Text "closed"')
    drape_is(cid, 0)
    shot("touch")
    ok("touch: the State dropdown tapped to closed")
    sys.exit(0)

# 1. the curtain by the UI in a fresh plan, the entries by MCP
until(lambda: "Entered the plan p1" in log(), "the plan", 120)
step("server window: closed", "wait_log_any 30000 server window: the page ntfy",
    "frames 3", "click Button \"Don't add\"", secs=40)
# The 3D view once before anything is placed: an object placed in 2D
# through the UI before the client's first 3D view leaves that view white
# for good (dev at ad34f139b too, a box as well)
cmd("frames 3", "event fp_elec cam3d 0 1400 -3500 0 5", "frames 10", "keypress F1")
cmd("frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
    'click Text "fp_mode: Editing"', "delay 500", "keypress O",
    "delay 300")
# The properties' dropdowns, top first, and the targets line: those right
# of 700 px (the toolbar's views and the palette's are left), the
# toolbar's Mode, "fp_mode", and design mode, "fp_design_mode", not ones
# wherever the toolbar's rows put them
def props_dropdowns(name):
    m = len(log())
    cmd("frames 5", "event fp_touch_targets " + name)
    r = until(lambda: re.search(r"fp shell: touch targets \(%s\): ([^\n]*)" % name,
        log()[m:]), "the targets")
    return sorted((d for d in (tuple(int(v) for v in e) for e in re.findall(
        r'DropDownList "(?!fp_mode"|fp_design_mode")[^"]*" (-?\d+) (-?\d+) (\d+) (\d+)', r.group(1)))
        if d[0] > 700), key=lambda d: d[1]), r.group(1)
def click_dropdown(d):
    step("dropdown_", 'click DropDownList "*" %d %d' % (d[0] + d[2] // 2, d[1] + d[3] // 2),
        "wait_log 3000 dropdown_")
# The Object tool's kind, its panel's first
click_dropdown(props_dropdowns("kind")[0][0])
cmd("frames 3", 'click Text "curtain"')
def view(label):
    m = step(r"fp_view \(%s\): 2d: the plan at (-?\d+), (-?\d+), (\d+) mm across" %
        label, "frames 3", "event fp_view " + label)
    return [int(v) for v in m.groups()]
def px(wx, wz):  # (a 1100 x 800 window)
    return round(550 + (wx - cx) * 800 / span), round(400 - (wz - cz) * 800 / span)
# A curtain's rail's start: local x is (cos yaw, -sin yaw) in the plan
def start_of(c):
    a, w = math.radians(c["yaw"] / 1000), c["fields"][0]
    return c["x"] - math.cos(a) * w / 2, c["z"] + math.sin(a) * w / 2
# Its start where the drag was pressed (snapped to the grid), not where the
# cursor first moved past the drag's few px (it was)
def starts_at(c, wx, wz, tol=55):
    sx, sz = start_of(c)
    assert abs(sx - wx) <= tol and abs(sz - wz) <= tol, ("the drag's start", sx, sz,
        wx, wz, c)
cx, cz, span = view("first")
# (40 px off square: a box's footprint would be ~250 x 40; 50 px right
# before the drag starts)
cmd("frames 3", "mouse_pos 400 450",
    "delay 200", "mouse_down left", "delay 100", "mouse_pos 450 455", "delay 100",
    "mouse_pos 650 490", "delay 200", "mouse_up left", "delay 800")
cs = until(curtains, "a curtain made")
assert len(cs) == 1, cs
cid, c = list(cs.items())[0]
assert c["drape"] == 0 and c["mat"] == "Fabric" and c["kind"] == 8 and \
    c["fields"][2] == 150 and c["fields"][1] == 2400 and c["fields"][0] > 1000 and \
    c["yaw"] == 0, c
starts_at(c, cx + (400 - 550) * span / 800, cz - (450 - 400) * span / 800)
s = until(lambda: seen().get(cid), "the curtain in the client")
assert s["kind"] == 8 and s["lines"][0] > 2, s
ok("the Object tool's curtain in a fresh plan: %s along the drag (yaw 0), closed, "
    "of a new Fabric entry; its plan lines %s points" % (c["fields"], s["lines"]))
x, z, w = c["x"], c["z"], c["fields"][0]
cam = "event fp_elec cam3d %d 1400 %d 0 5" % (x, z - 3500)
lay = json.loads(call("get_plan", {"plan": "p1", "types": ["layout"]}))["entities"][0]["id"]
# A sheer entry, and a lamp 2.5 m behind the curtain at the walker's eye
# (1.1 to 1.5 m up)
r = edit([{"op": "create", "ent": {"id": -2, "type": "palette", "strs": {"name": "Sheer"},
    "ints": {"kind": 5, "base": 0xf4f2ea, "opacity": 350}}},
    {"op": "create", "ent": {"id": -3, "type": "palette", "strs": {"name": "Lamp"},
    "ints": {"kind": 4, "base": 0xffffff}}},
    {"op": "create", "ent": {"id": -4, "type": "definition", "ints": {"kind": 0,
    "w": 400, "h": 400, "d": 400, "mat": -3}}},
    {"op": "create", "ent": {"id": -5, "type": "instance", "ints": {"def": -4,
    "layout": lay, "x": x, "z": z + 2500, "offset": 1100}}}])
lamp = r["ids"]["-5"]
def lamp_on():
    return [e for e in json.loads(call("get_plan", {"plan": "p1", "types": ["instance"]}))[
        "entities"] if e["id"] == lamp][0]["ints"]["on"]
assert lamp_on() == 1

# 2. its states, the shots
def shots(name):
    cmd(cam)
    shot(name)
    cmd("keypress F1", "frames 3")
    shot("plan_" + name)
shots("closed")
mesh = {0: until(lambda: seen().get(cid), "closed")}
# Slid open by its panel's State dropdown
step("fp_select: ", "event fp_select %d" % cid)
# (the properties' only one)
dd, line = props_dropdowns("cur")
assert len(dd) == 1, line
click_dropdown(dd[0])
cmd("frames 5", 'click Text "slid open"')
drape_is(cid, 1)
mesh[1] = seen()[cid]
shots("slid")
cmd("event fp_curtain %d 2" % cid)
drape_is(cid, 2)
mesh[2] = seen()[cid]
shots("tied")
# (the sides' rows: closed and slid alike; tied back more above its tie)
t0, t1, t2 = (mesh[v]["tris"] for v in (0, 1, 2))
g0, g1, g2 = (mesh[v]["gap"] for v in (0, 1, 2))
assert t0 > 0 and t1 > 0 and t2 > t0, mesh
assert g0 <= 1 and abs(g1 - 0.35 * w) <= 2 and g2 <= 1, (w, mesh)
ok("slid open by its State dropdown, tied back: through the server, shot; its "
    "cloth %d, %d, %d triangles, its gap %d, %d, %d mm" % (t0, t1, t2, g0, g1, g2))
cmd("keydown ctrl", "frames 2", "keypress Z", "frames 2", "keyup ctrl")
drape_is(cid, 1)
ok("Ctrl+Z: slid open again")
# In 3D 3 m before it at 1.3 m up, level (60 degrees high, 800 px: 692.8 px
# a radian): its middle is its gap, the lamp behind it; its left stack
# 0.4 w left of its middle (its stack 0.35 to 0.5 w), 40 px under the
# middle (the palette's foot at 400 px with its fields open)
cmd("event fp_elec cam3d %d 1300 %d 0 0" % (x, z - 3000), "frames 5",
    "mouse_pos 550 400", "frames 3")
m = step(r"fp_view \(use\): [^\n]*right click: ([^\n]*)\n", "event fp_view use")
assert m.group(1).startswith("turn ") and m.group(1).endswith(" off"), m.group(0)
cmd("mouse_down right", "delay 100", "mouse_up right")
until(lambda: lamp_on() == 0, "the lamp behind turned off")
ok("through its gap a right click: " + m.group(1))
cmd("mouse_pos %d 440" % round(550 - 0.4 * w * 692.8 / 3000), "frames 3")
m = step(r"fp_view \(use\): [^\n]*right click: ([^\n]*)\n", "event fp_view use")
assert m.group(1) == "tie back curtain %d" % cid, m.group(0)
cmd("mouse_down right", "delay 100", "mouse_up right")
drape_is(cid, 2)
ok("a right click on its cloth: " + m.group(1))
# Walking at it, 3 m from 1.5 m before it (100 mm a 10 px step of a middle drag)
def walk(label):
    cmd("event fp_elec cam3d %d 1600 %d 0 0" % (x, z - 1500), "frames 3",
        "keypress F3", "frames 3", "mouse_pos 550 400", "mouse_down middle", "frames 2",
        *["mouse_pos 550 %d\nframes 1" % (400 - i) for i in range(10, 310, 10)],
        "mouse_up middle", "frames 3")
    m = step(r"fp_view \(%s\): walk: the camera at [-\d.]+, [-\d.]+, ([-\d.]+) m" %
        label, "event fp_view " + label)
    cmd("keypress F1", "frames 3")
    return float(m.group(1)) * 1000 - z
for v, label in ((0, "closed"), (1, "slid")):
    cmd("event fp_curtain %d %d" % (cid, v))
    drape_is(cid, v)
    got = walk("walk_" + label)
    assert (got < -75) if v == 0 else (got > 1000), (label, got)
    ok("walked at it %s: stopped at %d mm from its middle line" % (label, got)
        if v == 0 else "walked through its middle slid open: %d mm past" % got)
cmd("event fp_curtain %d 2" % cid)
drape_is(cid, 2)
# Tied back, from 0.5 m before it 0.3 m up looking up at the lamp (3 m off,
# 1 m up): the ray crosses it 0.47 m up, under its tie (1 m: 0.2 + 0.8)
cmd("event fp_elec cam3d %d 300 %d 0 -18.43" % (x, z - 500), "frames 5",
    "mouse_pos 550 400", "frames 3")
shot("under_tie")
m = step(r"fp_view \(use_tie\): [^\n]*right click: ([^\n]*)\n", "event fp_view use_tie")
assert m.group(1).startswith("turn ") and m.group(1).endswith(" on"), m.group(0)
cmd("mouse_down right", "delay 100", "mouse_up right")
until(lambda: lamp_on() == 1, "the lamp behind turned on")
ok("tied back, under its tie a right click: " + m.group(1))
# In the plan, a box under its middle: slid open a click there selects the
# box through its gap, closed the curtain
pal = {e["strs"]["name"]: e["id"] for e in json.loads(call("get_plan", {"plan": "p1",
    "types": ["palette"]}))["entities"]}
r = edit([{"op": "create", "ent": {"id": -1, "type": "definition", "ints": {"kind": 0,
    "w": 400, "h": 400, "d": 400, "mat": pal["Fabric"]}}},
    {"op": "create", "ent": {"id": -2, "type": "instance", "ints": {"def": -1,
    "layout": lay, "x": x, "z": z}}}])
box = r["ids"]["-2"]
for v, want in ((1, box), (0, cid)):
    cmd("event fp_curtain %d %d" % (cid, v))
    drape_is(cid, v)
    step("fp_select: ", "event fp_select %d 2d" % cid)
    m = step(r"fp_where: (\d+) ", "frames 3", "mouse_pos 550 400", "frames 2",
        "mouse_down left", "frames 2", "mouse_up left", "frames 3", "event fp_where")
    assert int(m.group(1)) == want, (v, m.group(0), box, cid)
ok("in the plan a click on its middle: slid open the box under it, closed the curtain")
# A rail drawn to a wall (200 thick, 1.5 m before it along x) ends at its
# face, 100 from its centreline where the snap puts the cursor; undone. The
# wall's right end an L's corner, its other wall on to -z. All on the grid
# (100) about gx, as the drags' starts snap to it
gx = round(x / 100) * 100
r = edit([{"op": "create", "ent": {"id": -1, "type": "node", "ints": {"layout": lay,
    "x": gx - 1000, "z": z - 1500}}}, {"op": "create", "ent": {"id": -2, "type": "node",
    "ints": {"layout": lay, "x": gx + 1000, "z": z - 1500}}}, {"op": "create", "ent": {
    "id": -3, "type": "wall", "ints": {"a": -1, "b": -2, "thickness": 200}}},
    {"op": "create", "ent": {"id": -4, "type": "node", "ints": {"layout": lay,
    "x": gx + 1000, "z": z - 3500}}}, {"op": "create", "ent": {"id": -5, "type": "wall",
    "ints": {"a": -2, "b": -4, "thickness": 200}}}])
step("fp_select: ", "event fp_select %d 2d" % cid)
cx, cz, span = view("rail")
sx, sy = px(gx - 500, z - 500)
ex, ey = px(gx - 500, z - 1500)
# (the Object tool lets go of the selection)
cmd("keypress O", "frames 3", "mouse_pos %d %d" % (sx, sy), "delay 200", "mouse_down left", "delay 100",
    "mouse_pos %d %d" % (sx, sy + 5), "delay 100", "mouse_pos %d %d" % (ex, ey),
    "delay 200", "mouse_up left", "delay 300")
cs = until(lambda: (lambda q: len(q) == 2 and q)(curtains()), "a curtain to the wall")
nc = cs[[k for k in cs if k != cid][0]]
end = nc["z"] - nc["fields"][0] / 2
assert nc["yaw"] == 90000 and abs(end - (z - 1400)) <= 3, (nc, z)
starts_at(nc, gx - 500, z - 500, 3)
shot("rail_wall")
cmd("keydown ctrl", "frames 2", "keypress Z", "frames 2", "keyup ctrl")
until(lambda: len(curtains()) == 1, "the curtain to the wall undone")
ok("a rail drawn to a wall: its end %.0f mm from the wall's face" % (end - (z - 1400)))
# One from inside the L to its corner node (the snap's) ends where it meets
# the first wall's face, 800, 400 along (it went to infinity: a node on an
# outline's edge read as in it)
cx, cz, span = view("rail2")
sx, sy = px(gx, z - 2000)
ex, ey = px(gx + 1000, z - 1500)
cmd("frames 3", "mouse_pos %d %d" % (sx, sy), "delay 200", "mouse_down left",
    "delay 100", "mouse_pos %d %d" % (sx + 5, sy - 5), "delay 100",
    "mouse_pos %d %d" % (ex, ey), "delay 200", "mouse_up left", "delay 300")
cs = until(lambda: (lambda q: len(q) == 2 and q)(curtains()), "a curtain to the corner")
nc = cs[[k for k in cs if k != cid][0]]
starts_at(nc, gx, z - 2000, 3)
assert abs(nc["x"] - (gx + 400)) <= 3 and abs(nc["z"] - (z - 1800)) <= 3 and \
    abs(nc["fields"][0] - 894) <= 3, (nc, gx, z, cx, cz, span)
shot("rail_corner")
cmd("keydown ctrl", "frames 2", "keypress Z", "frames 2", "keyup ctrl")
until(lambda: len(curtains()) == 1, "the curtain to the corner undone")
edit([{"op": "delete", "ent": {"id": r["ids"][k]}} for k in ("-3", "-5", "-1", "-2", "-4")])
ok("a rail drawn to an L's corner node: %d wide about %d, %d" % (nc["fields"][0],
    nc["x"] - gx, nc["z"] - z))
cmd("event fp_curtain %d 2" % cid)
drape_is(cid, 2)

# 3. by MCP: a sheer one, refusals; a copy pasted
r = edit([{"op": "create", "ent": {"id": -1, "type": "definition", "ints": {"kind": 8,
    "w": 2400, "h": 2500, "d": 120, "wave": 200, "stack": 300, "tie": 900,
    "mat": pal["Sheer"]}}}, {"op": "create", "ent": {"id": -2, "type": "instance",
    "ints": {"def": -1, "layout": json.loads(call("get_plan", {"plan": "p1",
    "types": ["layout"]}))["entities"][0]["id"], "x": x + 3500, "z": z, "drape": 2,
    "align": 1}}}])
sheer = r["ids"]["-2"]
until(lambda: seen().get(sheer, {}).get("kind") == 5, "the sheer one in the client")
cmd("event fp_elec cam3d %d 1400 %d 0 5" % (x + 3500, z - 3500))
shot("sheer")
t1 = edit([{"op": "set", "ent": {"id": r["ids"]["-1"], "ints": {"wave": 5}}}], error=True)
t2 = edit([{"op": "set", "ent": {"id": sheer, "ints": {"drape": 3}}}], error=True)
assert "out of range" in t1 and "out of range" in t2, (t1, t2)
ok("by MCP: a sheer one tied back; refused: %s; %s" % (t1, t2))
cmd("keypress F1", "frames 3")
step("fp_select: ", "event fp_select %d" % cid)
cmd("keydown ctrl", "frames 2", "keypress C", "frames 2", "keypress V", "frames 2",
    "keyup ctrl", "wait_log_any 5000 Pasted:", "frames 3")
cs = until(lambda: (lambda q: len(q) == 3 and q)(curtains()), "the pasted copy")
new = [k for k in cs if k not in (cid, sheer)][0]
assert (cs[new]["drape"], cs[new]["fields"], cs[new]["mat"]) == \
    (cs[cid]["drape"], cs[cid]["fields"], cs[cid]["mat"]), cs
cmd("keydown ctrl", "frames 2", "keypress Z", "frames 2", "keyup ctrl")
until(lambda: len(curtains()) == 2, "the paste undone")
ok("Ctrl+C, Ctrl+V: the copy's fields and state the curtain's; undone")

# A linked clone (its definition shared) slid open beside it tied back; the
# shared wave changed: both take it, each keeps its state
r = edit([{"op": "create", "ent": {"id": -1, "type": "instance", "ints": {"def":
    c["def"], "layout": lay, "x": x - 3500, "z": z, "drape": 1, "align": 1}}}])
clone = r["ids"]["-1"]
edit([{"op": "set", "ent": {"id": c["def"], "ints": {"wave": 400}}}])
def linked():
    q = seen()
    return clone in q and q[cid]["fields"][3] == q[clone]["fields"][3] == 400 and q
q = until(linked, "the clone and the wave in the client")
assert (q[cid]["shown"], q[clone]["shown"]) == (2, 1) and q[clone]["gap"] > 100 and \
    q[cid]["gap"] <= 1 and q[cid]["fields"] == q[clone]["fields"], q
cs = curtains()
assert (cs[cid]["drape"], cs[clone]["drape"]) == (2, 1), cs
ok("a linked clone: the wave shared (%s), the states each's (tied back, slid open)" %
    (q[cid]["fields"],))

# 4. exported, imported as p2
want = sorted((c["drape"], c["fields"], c["mat"]) for c in curtains().values())
json.dump(want, open(state_file(), "w"))
m = step(r"fp notice: \w+: Exported to ([^\n]*\.fpplan)", 'click Button "Menu (Esc)"',
    "frames 3", 'click Button "Export this plan"')
shutil.copy(m.group(1), os.path.dirname(m.group(1)) + "/p2.fpplan")
step("Entered the plan p2", 'click Button "Menu (Esc)"', "frames 3",
    'click Button "Other plan..."', "wait_log 10000 Plans:", "frames 3",
    'click Button "Import a plan..."', "frames 3", 'click Button "Choose a file..."',
    "wait_log 5000 The file picker at", "frames 3", 'click Button "p2.fpplan"',
    "frames 3", 'click Button "Import"', secs=30)
got = sorted((c["drape"], c["fields"], c["mat"]) for c in curtains("p2").values())
assert got == want, (got, want)
ok("exported and imported as p2: %s" % got)
PY
python3 -I "$t/p.py" before "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" 3>&3 ||
	fail "the curtain's steps ($CL, $SL)"
grep -aq "stack traceback" "$CL" && fail "$(grep -a -m1 -A5 "stack traceback" "$CL")"
# 5. the server restarted
printf 'quit\n' >&3
for i in $(seq 50); do kill -0 $CLIENT 2>/dev/null || break; sleep 0.2; done
kill $SERVER_PID
for i in $(seq 50); do kill -0 $SERVER_PID 2>/dev/null || break; sleep 0.2; done
kill -0 $SERVER_PID 2>/dev/null && fail "the server did not stop ($SL)"
SL=$t/srv2.log
srv
CHECK_PIDS+=($SERVER_PID)
python3 -I "$t/p.py" after "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" ||
	fail "after the restart ($SL)"
# 6. a phone
CL=$t/touch.log
client "$CL" "$t/touch.cmd" 412x900 BUILDAT_TOUCH=1
exec 3> "$t/touch.cmd"
python3 -I "$t/p.py" touch "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" 3>&3 ||
	fail "the touch steps ($CL)"
grep -aq "stack traceback" "$CL" && fail "$(grep -a -m1 -A5 "stack traceback" "$CL")"
printf 'quit\n' >&3
echo "shots: $t/closed.png $t/slid.png $t/tied.png $t/plan_closed.png $t/plan_slid.png $t/plan_tied.png $t/under_tie.png $t/rail_wall.png $t/rail_corner.png $t/sheer.png $t/touch.png"
echo "PASS: fp_curtain"
