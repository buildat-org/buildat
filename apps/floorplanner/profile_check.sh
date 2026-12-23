#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1 min (2026-12-01)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/tool_profile.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/tool_trim.lua
# [FP_PROFILE] Extruded profiles. alice (first_admin) on her server's p1:
#   1. by the UI: the Object tool's Shape "profile", a footprint dragged:
#      a profile, a rectangle; its Edit outline (the alone view);
#      [FP_OUTLINE_SNAP] the outline editor's panel its only one (not the
#      instance's), the palette hidden, its snapping: the grid only by
#      default, a triangle's points on the grid's points off the 15 deg
#      steps, closed by a point snapped onto its first (further than
#      10 px), a point dragged onto the grid, one dragged onto its
#      neighbour staying; the grid 50 by its field, a typed length along
#      the nearest axis; the angle only, 15 then 45 by its field: the direction
#      stepped, the length free; both off: free; both on then, a \__/
#      bracket of a 20 mm bar drawn by typed lengths, the middle at 45
#      degrees (300, 283, 300, 20, 292, 266, 292, Enter closes); a point
#      put on an edge, dragged along it, dragged again with 123 typed
#      (Enter: 123 mm from the point before it) and taken off by a right
#      click; Esc back to the plan; a trim's outline edited: the same
#      panel (it had the Wall tool's "New walls"), its own 1 mm grid,
#      5000 typed in it shown as the 1000 used;
#   2. by MCP: get_plan has the bracket's 8 points (relative to its first
#      as drawn) and w, h 500; a second profile lying flat (pitch 1) made
#      by edit; a crossing outline refused with the server's text;
#   3. the alone view's, the trim's and the plan's shots (the flat one's
#      outline drawn in the plan; look at them for the slant);
#   3b. [FP_PROFILE_WALK] an upright L by MCP hung from the ceiling, a 2 m
#      bar 200 high on top and a leg 1.5 m down at its far end: walked as 2
#      strips (fp_profile's solids); its plan cap not drawn in 3D (its box
#      at the cut stood out of it as a flat rectangle), drawn in the plan
#      view; in Walk mode the walker goes along under the bar (its x logged
#      past the bar's start) and the leg stops it;
#   4. the server restarted: get_plan has the outlines as they were;
#   5. a phone (BUILDAT_TOUCH=1): the bracket's outline edited, a finger
#      held on a point takes it away (touch.png); a trim's outline edited
#      and left (Esc): the Trim tool's palette pane (touch_trim.png; it was the
#      props pane, "Nothing to show").
#   apps/floorplanner/profile_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}" ] || skip "no display"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp fp_profile; t=$CHECK_TMP
cd "$here/Build"
check_build
SL=$t/srv.log CL=$t/alice.log
mkdir -p "$t/user"
echo "name alice alicepass12" > "$t/user/first_admin"
srv() { start_server "$SL" "Listening at" 300 auto bin/buildat_server \
	-m ../apps/floorplanner -D "$t/user" -l 3 || fail "the server did not come up ($SL)"; }
srv
CHECK_PIDS+=($SERVER_PID)
mkfifo "$t/alice.cmd"
sleep 600 > "$t/alice.cmd" &
CHECK_PIDS+=($!)
env BUILDAT_FP_NAME=alice BUILDAT_FP_PASSWORD=alicepass12 BUILDAT_FP_PLAN=p1 \
	timeout 600 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" \
	-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w 1100x800 -l 3 -o sound_mute=1 -c - \
	< "$t/alice.cmd" > "$CL" 2>&1 &
CLIENT=$!
CHECK_PIDS+=($CLIENT)
exec 3> "$t/alice.cmd"

cat > "$t/p.py" <<'PY'
import base64, hashlib, json, math, os, re, secrets, sys, time
import urllib.error, urllib.parse, urllib.request
phase, B, t, CL = sys.argv[1:5]
MCP = B + "/api/v1/mcp"
# The bracket as drawn, from its first point: a 20 mm bar, 300 along,
# 45 degrees up 200 x 200, 300 up; back on the inside
BRACKET = [0, 0, 300, 0, 500, 200, 500, 500, 480, 500, 480, 208, 292, 20, 0, 20]
CROSSING = [0, 0, 200, 100, 200, 0, 0, 200]
# The L: a bar 0..2000 x 0..200, a leg 1800..2000 down to -1300
L = [0, 0, 1800, 0, 1800, -1300, 2000, -1300, 2000, 200, 0, 200]
def ok(what):
    print("ok:", what, flush=True)
def until(f, what, secs=10):
    for i in range(secs * 5):
        v = f()
        if v:
            return v
        time.sleep(0.2)
    raise AssertionError("not in %d s: %s" % (secs, what))
def rel(pts):
    return [v - pts[i % 2] for i, v in enumerate(pts)]

# The client, by its command fifo (fd 3) and its log
def log():
    return open(CL, errors="replace").read()
def cmd(*lines):
    os.write(3, ("\n".join(lines) + "\n").encode())
def step(regex, *lines, secs=10):
    m = len(log())
    cmd(*lines)
    return until(lambda: re.search(regex, log()[m:]), regex, secs)
def prof():
    r = step(r"fp_profile: (.*)\n", "event fp_profile").group(1)
    if r == "none":
        return None
    p = {"id": r.split()[0],
        "pts": [int(v) for v in re.search(r"pts ([-\d ]*);", r).group(1).split()],
        "tool": re.search(r"tool (\w+)", r).group(1), "alone": "; alone;" in r,
        "screen": [tuple(int(v) for v in s.split(","))
            for s in re.search(r"screen ([\d, ]*)$", r).group(1).split()]}
    m = re.search(r"last (\d+),(\d+)", r)
    p["last"] = m and (int(m.group(1)), int(m.group(2)))
    p["panel"] = re.search(r"; panel (.*); screen", r).group(1).split("|")
    p["dpts"] = [int(v) for v in re.search(r"dpts ([-\d ]*);", r).group(1).split()]
    p["palette"] = re.search(r"; palette (\w+);", r).group(1)
    return p
# A point of the outline's face on the screen, from the points' own: the
# face faces the camera, so x and y scale alone
def to_screen(p, x, y):
    pts = list(zip(p["pts"][0::2], p["pts"][1::2]))
    def scale(a):
        i, j = max(((i, j) for i in range(len(pts)) for j in range(len(pts))),
            key=lambda q: pts[q[0]][a] - pts[q[1]][a])
        return (p["screen"][i][a] - p["screen"][j][a]) / (pts[i][a] - pts[j][a])
    kx, ky = scale(0), scale(1)
    return (round(p["screen"][0][0] + (x - pts[0][0]) * kx),
        round(p["screen"][0][1] + (y - pts[0][1]) * ky))
def panel_is_outline(p, has):
    for s in ("Snap to grid", "Grid mm", "Snap to angle", "Angle step deg",
            "Done (Esc)") + has:
        assert s in p["panel"], (s, p["panel"])
    for s in ("New walls", "Thickness mm", "Depth mm", "Copy (Ctrl+D)"):
        assert s not in p["panel"], (s, p["panel"])
    assert p["palette"] == "hidden", p["palette"]
def click(x, y, button="left"):
    return ["mouse_pos %d %d" % (x, y), "delay 200", "mouse_down " + button,
        "delay 100", "mouse_up " + button, "delay 300"]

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
def profiles():
    es = json.loads(call("get_plan", {"plan": "p1",
        "types": ["definition", "instance"]}))["entities"]
    defs = {e["id"]: e for e in es if e["type"] == "definition" and
        e["ints"]["kind"] == 7}
    return defs, [e for e in es if e["type"] == "instance" and
        e["ints"]["def"] in defs]

if phase == "touch":
    # 5. a finger held on the bracket's first point (the third's going
    # would make it cross itself)
    until(lambda: "Entered the plan p1" in log(), "the plan", 120)
    step("fp shell on", "frames 3", 'tap Button "Start editing"', secs=20)
    step("fp_profile: ", "frames 3", "event fp_profile edit", "wait_log 5000 voxel alone:")
    cmd("delay 800")
    p = prof()
    assert p["alone"] and len(p["pts"]) == 16, p
    x, y = p["screen"][0]
    step(r"profile: a point taken away, 7 points", "mouse_pos %d %d" % (x, y),
        "finger_down 1 %d %d" % (x, y), "mouse_down left", "delay 800",
        "finger_up 1", "mouse_up left")
    p = until(lambda: (lambda q: len(q["pts"]) == 14 and q)(prof()), "7 points")
    ok("touch: a finger held on a point took it away")
    cmd("screenshot %s/touch.png" % t)
    until(lambda: os.path.exists(t + "/touch.png"), "the touch shot")
    # [FP_OUTLINE_SNAP] A trim's outline edited and left: the Trim tool's
    # palette pane (it was the props pane, empty)
    step(r"voxel alone: \d+, \d+ nodes hidden", "event fp_trim edit Casing_12_x_42",
        secs=20)
    # (Esc: its Done is below the pane's fold at 412 x 900)
    step("fp shell: the palette pane", "frames 3", "keypress Escape")
    cmd("delay 500", "screenshot %s/touch_trim.png" % t)
    until(lambda: os.path.exists(t + "/touch_trim.png"), "the touch trim shot")
    ok("touch: a trim's outline left, the Trim tool's palette pane")
    sys.exit(0)

if phase == "after":
    defs, insts = profiles()
    got = sorted((rel(defs[i["ints"]["def"]]["lists"]["pts"]), i["ints"]["pitch"])
        for i in insts)
    assert got == sorted([(BRACKET, 0), (BRACKET, 1), (L, 0)]), got
    ok("after the restart: the profiles' outlines and pitches as they were")
    sys.exit(0)

# 1. by the UI
until(lambda: "Entered the plan p1" in log(), "the plan", 120)
step("server window: closed", "wait_log_any 30000 server window: the page ntfy",
    "frames 3", "click Button \"Don't add\"", secs=40)
cmd("frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
    'click Text "fp_mode: Editing"', "delay 500", "keypress O",
    "delay 300")
step("dropdown_", 'click DropDownList "▼" 980 99', "wait_log 3000 dropdown_")
cmd("frames 3", 'click Text "profile"', "frames 3", "mouse_pos 500 450",
    "delay 200", "mouse_down left", "delay 100", "mouse_pos 520 452", "delay 100",
    "mouse_pos 540 457", "delay 200", "mouse_up left", "delay 800")
p = until(prof, "a profile made")
assert len(p["pts"]) == 8 and not p["alone"] and p["palette"] == "shown", p
ok("the Object tool's profile: a rectangle, %s" % p["pts"])
step("voxel alone:", 'click Button "Edit outline"', "wait_log 5000 voxel alone:")
cmd("delay 800")
p = prof()
assert p["alone"] and p["tool"] == "profile", p
# [FP_OUTLINE_SNAP] The outline editor's panel only (it had the
# instance's), the palette hidden (alone.png)
panel_is_outline(p, ("Outline of profile %s" % p["id"], "100", "15"))
ok("the outline editor's panel: %s" % "|".join(p["panel"]))
# The grid only by default (the plan's 100 mm): a pointer near a grid
# point at no 15 deg step from the last lands on it (the angle step took
# it to 15 deg, 390 378)
def put(x, y, start=False):
    p = prof()
    sx, sy = to_screen(p, x, y)
    step(r"profile: drawing from" if start else r"fp_profile:", *click(sx, sy),
        *([] if start else ["event fp_profile"]))
    return prof()["dpts"]
put(100 + 13, 300 - 17, True)
put(400 + 14, 400 - 16)
put(100 + 12, 600 + 18)
# Closed by a point snapped onto the first from further than closes'
# 10 px (it went in as a 4th point, the outline then refused and lost)
p = prof()
sx, sy = to_screen(p, 100 + 38, 300 - 36)
fx, fy = to_screen(p, 100, 300)
assert math.hypot(sx - fx, sy - fy) > 14, (sx, sy, fx, fy)
m = step(r"profile: drawn, (\d+) points: ([-\d ]*)\n", *click(sx, sy))
assert m.group(2) == "100 300 400 400 100 600", m.group(0)
p = until(lambda: (lambda q: q["pts"] == [100, 300, 400, 400, 100, 600] and q)(prof()),
    "the drawn triangle")
ok("grid only: the points on the grid's points, closed by one snapped onto "
    "the first %.0f px off: %s" % (math.hypot(sx - fx, sy - fy), m.group(2)))
# A point dragged: onto the grid's point; onto its neighbour: it stays
def drag(k, x, y, want):
    p = prof()
    sx, sy = p["screen"][k]
    tx, ty = to_screen(p, x, y)
    step(r"profile: a point moved, 3 points: %s\n" % want, "mouse_pos %d %d" % (sx, sy),
        "delay 200", "mouse_down left", "delay 100", "mouse_pos %d %d" % (sx + 6, sy),
        "delay 100", "mouse_pos %d %d" % (tx, ty), "delay 200", "mouse_up left")
    until(lambda: prof()["pts"] == [int(v) for v in want.split()], "moved: " + want)
drag(1, 500 + 12, 400 - 14, "100 300 500 400 100 600")
drag(1, 100 + 20, 600 - 25, "100 300 500 400 100 600")
ok("grid only: a point dragged onto the grid's point, onto its neighbour stayed")
def field(old, new, shown=None):
    step(r"; panel [^\n]*\|%s\|" % (shown or new), 'click LineEdit "%s"' % old, "frames 3",
        "keypress End", "keydown shift", "keypress Home", "keyup shift", "text %s" % new,
        "keypress Return", "frames 3", "event fp_profile")
def toggle(name):
    cmd('click Text "%s"' % name, "frames 3")
# The grid's size changed: 50 mm
field("100", "50")
put(250 + 10, 450 - 8, True)
d = put(400 + 9, 550 - 11)
assert d == [250, 450, 400, 550], d
# A typed length: along the nearest axis (it went along the pointer,
# neither straight nor on the grid)
sx, sy = to_screen(prof(), 400 + 150, 550 + 23)
cmd("mouse_pos %d %d" % (sx, sy), "delay 200", "keypress 1", "keypress 3",
    "keypress 7", "keypress Return", "delay 200")
d = until(lambda: (lambda q: len(q) == 6 and q)(prof()["dpts"]), "the typed point")
assert d == [250, 450, 400, 550, 537, 550], d
cmd("keypress Escape")
ok("grid 50 mm: %s, 137 typed along the nearest axis" % d)
def angled():
    x, y = put(250 + 7, 450 + 6, True)
    d = put(x + 230 * math.cos(math.radians(19)), y + 230 * math.sin(math.radians(19)))
    cmd("keypress Escape")
    dx, dy = d[2] - d[0], d[3] - d[1]
    return d, math.degrees(math.atan2(dy, dx)), math.hypot(dx, dy)
# The angle only, 15 then 45: the direction stepped, the length free
toggle("Snap to grid")
toggle("Snap to angle")
d, a, l = angled()
assert abs(a - 15) < 0.5 and 220 < l < 240 and round(l) % 50, (d, a, l)
ok("angle only, 15 deg: %s, %.1f deg, %.0f mm" % (d, a, l))
field("15", "45")
d, a, l = angled()
assert abs(a) < 0.5 and 205 < l < 230 and round(l) % 50, (d, a, l)
ok("angle only, 45 deg: %s, %.1f deg, %.0f mm" % (d, a, l))
# Both off: free
toggle("Snap to angle")
d, a, l = angled()
assert abs(a - 19) < 1.5 and 220 < l < 240, (d, a, l)
ok("no snap: %s, %.1f deg, %.0f mm" % (d, a, l))
# Both on for the bracket (the 45 deg step and the 50 mm grid)
toggle("Snap to grid")
toggle("Snap to angle")
p = prof()
x, y = p["screen"][0]
step(r"profile: drawing from", *click(x + 22, y - 39))
for dx, dy, length in [(150, 0, 300), (100, -100, 283), (0, -100, 300),
        (-100, 0, 20), (0, 100, 292), (-100, 100, 266), (-100, 0, 292)]:
    lx, ly = prof()["last"]
    cmd("mouse_pos %d %d" % (lx + dx, ly + dy), "delay 200",
        *["keypress " + c for c in str(length)], "keypress Return", "delay 200")
m = step(r"profile: drawn, (\d+) points: ([-\d ]*)\n", "mouse_pos 300 650",
    "delay 200", "keypress Return")
drawn = [int(v) for v in m.group(2).split()]
assert rel(drawn) == BRACKET, drawn
p = until(lambda: (lambda q: q["pts"] == drawn and q)(prof()), "the drawn outline")
ok("the bracket drawn by typed lengths: %s" % drawn)
# A point on the bottom edge, dragged along it, taken off again
(ax, ay), (bx, by) = p["screen"][0], p["screen"][1]
step(r"profile: a point added, 9 points", *click((ax + bx) // 2, ay))
p = prof()
(sx, sy), nx = p["screen"][1], (p["screen"][1][0] + p["screen"][2][0]) // 2
step(r"profile: a point moved, 9 points", "mouse_pos %d %d" % (sx, sy),
    "delay 200", "mouse_down left", "delay 100", "mouse_pos %d %d" % (sx + 6, sy),
    "delay 100", "mouse_pos %d %d" % (nx, sy), "delay 200", "mouse_up left")
p = until(lambda: (lambda q: q["pts"][2] != p["pts"][2] and q)(prof()), "the point moved")
assert len(p["pts"]) == 18 and p["pts"][3] == drawn[1], p["pts"]
sx, sy = p["screen"][1]
moved = p["pts"]
step(r"profile: a point moved, 9 points", "mouse_pos %d %d" % (sx, sy),
    "delay 200", "mouse_down left", "delay 100", "mouse_pos %d %d" % (sx + 30, sy),
    "delay 200", "keypress 1", "keypress 2", "keypress 3", "keypress Return",
    "delay 200", "mouse_up left")
p = until(lambda: (lambda q: q["pts"] != moved and q)(prof()), "the point at 123")
assert p["pts"][2:4] == [drawn[0] + 123, drawn[1]], p["pts"]
sx, sy = p["screen"][1]
step(r"profile: a point taken away, 8 points: " + " ".join(map(str, drawn)) + "\n",
    *click(sx, sy, "right"))
ok("a point put on an edge, dragged along it, dragged to 123 typed, taken off by a right click")
cmd("mouse_pos 300 650", "delay 500", "screenshot %s/alone.png" % t, "delay 300")
until(lambda: os.path.exists(t + "/alone.png"), "the alone shot")
cmd("keypress Escape", "delay 800")
p = until(lambda: (lambda q: not q["alone"] and q)(prof()), "back in the plan")
assert p["tool"] == "select" and p["pts"] == drawn, p
ok("Esc: back in the plan, the Select tool")
# A trim's outline: the same panel (it had the Wall tool's "New walls"),
# its grid its own 1 mm
step("voxel alone:", "event fp_trim edit Casing_12_x_42", "wait_log 5000 voxel alone:")
cmd("delay 500")
p = prof()
assert p["alone"] and p["tool"] == "profile", p
panel_is_outline(p, ("Outline of Casing 12 x 42", "1", "45"))
ok("a trim's outline editor's panel: %s" % "|".join(p["panel"]))
cmd("mouse_pos 300 650", "delay 300", "screenshot %s/trim.png" % t, "delay 300")
until(lambda: os.path.exists(t + "/trim.png"), "the trim shot")
# Its grid to 1000 (its points are within 1000 of 0, 0), the field
# showing what is used
field("1", "5000", "1000")
ok("a trim's grid: 5000 typed, 1000 used and shown")
step("voxel alone: left", "keypress Escape")
cmd("keypress V", "delay 300")

# 2. by MCP
defs, insts = profiles()
assert len(defs) == 1 and len(insts) == 1, (defs, insts)
d = list(defs.values())[0]
assert d["lists"]["pts"] == drawn and d["ints"]["w"] == 500 and d["ints"]["h"] == 500, d
ok("get_plan: the stored outline %s, w and h 500" % d["lists"]["pts"])
ints = dict(insts[0]["ints"])
ints.update({"def": -1, "x": ints["x"] + 800, "pitch": 1})
dints = {k: v for k, v in d["ints"].items() if k not in ("w", "h")}
r = json.loads(call("edit", {"plan": "p1", "ops": [
    {"op": "create", "ent": {"id": -1, "type": "definition", "ints": dints,
        "lists": {"pts": BRACKET}}},
    {"op": "create", "ent": {"id": -2, "type": "instance", "ints": ints}}]}))
flat = r["ids"]["-1"]
t1 = call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": flat,
    "lists": {"pts": CROSSING}}}]}, error=True)
assert t1 == "Refused, nothing changed: A profile's outline may not cross itself", t1
defs, insts = profiles()
assert defs[flat]["lists"]["pts"] == BRACKET and defs[flat]["ints"]["w"] == 500, defs[flat]
ok("edit: a flat profile made; a crossing outline refused: " + t1)

# 3. the plan's shot, zoomed in on both
cmd("keypress F1", "delay 500", "mouse_pos 560 450", "mouse_wheel 3", "delay 300",
    "mouse_wheel 3", "delay 800", "screenshot %s/plan.png" % t)
until(lambda: os.path.exists(t + "/plan.png"), "the plan shot")
ok("shots: %s/alone.png %s/trim.png %s/plan.png" % (t, t, t))

# 3b. the L hung from the ceiling, walked under
x0, z0 = ints["x"], ints["z"] + 3000
r = json.loads(call("edit", {"plan": "p1", "ops": [
    {"op": "create", "ent": {"id": -1, "type": "definition",
        "ints": dict(dints, d=600), "lists": {"pts": L}}},
    {"op": "create", "ent": {"id": -2, "type": "instance", "ints": dict(ints,
        x=x0, z=z0, yaw=0, pitch=0, roll=0, align=1, offset=0, **{"def": -1})}}]}))
lid = r["ids"]["-2"]
until(lambda: "fp_select: no" not in step(r"fp_select: [^\n]*\n",
    "event fp_select %d" % lid).group(0), "the L in the client")
m = step(r"fp_profile: [^\n]*solids (\d+)", "frames 3", "event fp_profile")
assert m.group(1) == "2", m.group(0)
# Its plan view cap only in the plan view: in 3D, its box at the cut stood
# out of its outline as a flat rectangle
for view, want in (("3d", lambda n: n == 0), ("2d", lambda n: n == 1)):
    m = step(r"fp_profile: [^\n]*caps drawn (\d+)", "event fp_select %d %s" % (lid, view),
        "frames 3", "event fp_profile")
    assert want(int(m.group(1))), (view, m.group(0))
ok("the L's plan cap not drawn in 3D, drawn in the plan view")
def at(label):
    m = step(r"fp_view \(%s\): walk: the camera at ([-\d.]+), [-\d.]+, ([-\d.]+) m" %
        label, "event fp_view " + label)
    return float(m.group(1)) * 1000, float(m.group(2)) * 1000
cmd("event fp_elec cam3d %d 1600 %d 90 0" % (x0 - 1000, z0), "frames 3",
    "keypress F3", "frames 3")
sx, sz = at("start")
# A middle drag up, 10 px (100 mm walked) a step, along +x under the bar
cmd("mouse_pos 550 400", "mouse_down middle", "frames 2",
    *["mouse_pos 550 %d\nframes 1" % (400 - i) for i in range(10, 290, 10)],
    "mouse_up middle", "frames 3")
wx, wz = at("walked")
assert x0 + 500 < wx < x0 + 1800 - 200 and abs(wz - z0) < 50, (x0, sx, wx, wz)
ok("the L walked as 2 strips: the walker went from x %d under its bar to %d, "
    "the leg at %d stopped it" % (sx - x0, wx - x0, 1800))
PY
python3 -I "$t/p.py" before "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" 3>&3 ||
	fail "the profile's steps ($CL, $SL)"
# 4. the server restarted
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
# 5. a phone
CL=$t/touch.log
mkfifo "$t/touch.cmd"
sleep 600 > "$t/touch.cmd" &
CHECK_PIDS+=($!)
env BUILDAT_TOUCH=1 BUILDAT_FP_NAME=alice BUILDAT_FP_PASSWORD=alicepass12 BUILDAT_FP_PLAN=p1 \
	timeout 600 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" \
	-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w 412x900 -l 3 -o sound_mute=1 -c - \
	< "$t/touch.cmd" > "$CL" 2>&1 &
CHECK_PIDS+=($!)
exec 3> "$t/touch.cmd"
python3 -I "$t/p.py" touch "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" 3>&3 ||
	fail "the touch steps ($CL)"
printf 'quit\n' >&3
echo "PASS: fp_profile"
