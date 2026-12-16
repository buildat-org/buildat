#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~2 min (2026-11-29)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/agent.lua apps/floorplanner/main/client_lua/energy.lua apps/floorplanner/main/client_lua/quantities.lua builtin/accounts/mcp.h builtin/accounts/accounts.cpp builtin/accounts/agents.h builtin/accounts/ntfy.h
# [FP_MCP] An agent on the floor planner through MCP (POST /api/v1/mcp on
# the server's port), from Python's stdlib as a web agent's tool would.
# alice (the first admin, by first_admin) on a headless weston's Xwayland
# of the check's own makes the plan p1, the accounts bob and carol, and
# bob p1's viewer; her token made as a user does (My account, Connect an
# agent..., Make a token, its Copy: xclip reads it); bob's and carol's by
# signing in (OAuth: registration, the authorize form's password, the
# code for a token), as claude.ai does.
#   1. alice's: initialize, tools/list (the seven), list_plans, get_plan
#      with the schema; edit: a 4 x 3 m room (four nodes, four walls, the
#      room); a board and an outlet box on two of its walls, a circuit and
#      a run; refused with the server's own text: a three-gang switch box,
#      a mains powered outlet and a cabinet of two supply circuits
#      ([FP_CABINET_MAINS]); a box's unchecked_mech set, read back and
#      undone ([FP_EL_UNCHECKED_MECH]);
#      a batch whose second op names no entity, refused whole (the plan's
#      entities as they were); the edits in alice's client at once (its
#      log's chat line);
#   2. get_derived: the room's 12 m2, the run's conductors, the energy
#      results (every wall, floor and ceiling incomplete), the listing's
#      CSV the same as alice's client's own export of it;
#   3. get_view 2D (the Electrical layer, a View setting overridden) and
#      3D: PNGs decoded, the size asked, not blank, the 2D one's walls dark
#      and its floor light; the outlet at a 300 mm symbol unit, its lines
#      3 px ([FP_ELEC_UX]);
#   4. show: alice's one client in p1 pointed at the outlet box (its
#      notice); undo: the electrical edit gone, then the room;
#   5. bob's (viewer): list_plans, get_plan, edit refused; carol's: p1 not
#      there for her, by list_plans and by get_plan;
#   6. the camera, unused for BUILDAT_CAMERA_IDLE_S (10 here), stopped and
#      its process gone.
# [SEC_REVIEW_082] also: an int past int64's range refused; a 2D view
# centred at 1e300 drawn at once (its grid's loop held the camera 30 s);
# alice's undo refused while erin's (p1's editor) wall stands on the nodes
# it would delete, done once the wall is gone; dave, an admin, by a
# builder's token is p1's viewer as his role says (it had nothing).
# [FP_STRUCT_MCP] also: a 4 x 3 m room again, a wall type on two of its
# walls (one edit): get_derived's quantities (the wall type's Rw, 2 walls
# untyped, the CSV; no per-wall listings unless asked; walls true: each
# wall's studs and plates its own, the two adding up to the totals;
# walls [id]: that one only; walls "x" refused); get_view structure true,
# colour_by "u floor" not as the plain one; refused: colour_by "x", 5,
# without structure or in 3d; structure "yes"; electrical and structure.
# [FP_FRAMING_VIEW] also: a wall's frame_end, frame_off, frame_off2 set
# and read back, frame_end 2 refused. [FP_FRAMING_ENDS] also its
# frame_inset_a, frame_inset_b (one negative) set and read back, -10001
# refused; a window definition's install_gap 10 when not given, 30 set,
# 201 refused.
#   apps/floorplanner/mcp_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
for c in weston xclip; do
	command -v $c > /dev/null || skip "no $c"
done
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp fp_mcp; t=$CHECK_TMP
cd "$here/Build"
check_build
sock=buildat-fpmcp-$$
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
SL=$t/srv.log CL=$t/alice.log
mkdir -p "$t/user"
echo "name alice alicepass12" > "$t/user/first_admin"
start_server "$SL" "Listening at" 300 auto \
	env BUILDAT_CAMERA_IDLE_S=10 bin/buildat_server -m ../apps/floorplanner -D "$t/user" -l 3 ||
	fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
B=http://127.0.0.1:$SERVER_PORT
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
mkfifo "$t/alice.cmd"
sleep 900 > "$t/alice.cmd" &
CHECK_PIDS+=($!)
env DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_FP_NAME=alice \
	BUILDAT_FP_PASSWORD=alicepass12 BUILDAT_FP_PLAN=p1 \
	"BUILDAT_FP_ADMIN=$(printf 'add bob bobpass1234\nadd carol carolpass12\nadd erin erinpass1234\nadd dave davepass1234\npriv dave admin')" \
	"BUILDAT_FP_ROLES=bob viewer erin editor dave viewer" \
	timeout 600 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" \
	-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c - \
	< "$t/alice.cmd" > "$CL" 2>&1 &
CLIENT=$!
CHECK_PIDS+=($CLIENT)
exec 3> "$t/alice.cmd"
await "$CL" 0 120 "Entered the plan p1"
await "$CL" 0 30 "admin script: done"
wait_for_log "$SL" "alice made dave viewer in p1" 30 || fail "the roles in p1 ($SL)"
# alice's token, as she makes it (the admin's first join's ntfy page shut)
step 30 "server window: closed" "wait_log_any 30000 server window: the page ntfy" \
	"frames 3" 'click Button "Don'"'"'t add"'
step 10 "Pause menu shown" "frames 3" "keypress Escape"
step 10 "accounts: agents: 0 tokens, on" "frames 3" 'click Button "My account*"' \
	"frames 5" 'click Button "Connect an agent..."'
step 10 "accounts: agents: a token made, builder" "frames 3" \
	'click Button "Make a token..."' "frames 3" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
for i in $(seq 50); do
	tok=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
	[ -n "$tok" ] && break
	sleep 0.2
done
[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] || fail "alice's token: $tok"
cmd "frames 3" 'click Button "Done"' "frames 3" "keypress Escape" "frames 3" \
	"keypress Escape"
echo "ok: alice's token made on her agents page; bob p1's viewer"

cat > "$t/mcp.py" <<'PY'
import base64, hashlib, json, os, re, secrets, struct
import sys, threading, time, urllib.error, urllib.parse, urllib.request, zlib
B, tok, t, CL, SL = sys.argv[1:6]
MCP = B + "/api/v1/mcp"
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
def ok(what):
    print("ok:", what, flush=True)

# bob's and carol's tokens by signing in, as a web agent's tool does
REDIR = "http://127.0.0.1:9/cb"
s, b, h = req("POST", B + "/api/v1/oauth/register", json.dumps({
    "redirect_uris": [REDIR], "client_name": "fp check",
    "grant_types": ["authorization_code", "refresh_token"],
    "response_types": ["code"], "token_endpoint_auth_method": "none"}).encode(),
    {"Content-Type": "application/json"})
assert s == 201, (s, b)
cid = json.loads(b)["client_id"]
s, b, h = req("GET", B + "/.well-known/oauth-protected-resource/api/v1/mcp")
assert s == 200 and json.loads(b)["resource_name"] == "Buildat Floor planner (MCP)", (s, b)
def sign_in(name, password):
    v = secrets.token_urlsafe(48)
    ch = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).decode().rstrip("=")
    s, b, h = req("GET", B + "/api/v1/oauth/authorize?" + urllib.parse.urlencode({
        "response_type": "code", "client_id": cid, "redirect_uri": REDIR,
        "state": "s", "code_challenge": ch, "code_challenge_method": "S256",
        "scope": "builder", "resource": MCP}))
    assert s == 200 and "shown to the others at once" in b, (s, b[:2000])
    rid = re.search(r'name="rid" value="([0-9a-f]{32})"', b).group(1)
    s, b, h = req("POST", B + "/api/v1/oauth/authorize", {"rid": rid,
        "name": name, "password": password, "action": "allow"}, {"Origin": B})
    if s == 200 and 'name="host"' in b:
        # An admin's step after the sign-in, the Host's box unticked: a
        # builder's token
        s, b, h = req("POST", B + "/api/v1/oauth/authorize", {"rid": rid,
            "action": "allow"}, {"Origin": B})
    assert s == 303, (s, b[:2000])
    code = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)["code"][0]
    s, b, h = req("POST", B + "/api/v1/oauth/token", {"grant_type":
        "authorization_code", "code": code, "redirect_uri": REDIR,
        "code_verifier": v, "client_id": cid})
    assert s == 200, (s, b)
    return json.loads(b)["access_token"]
bob, carol = sign_in("bob", "bobpass1234"), sign_in("carol", "carolpass12")
erin, dave = sign_in("erin", "erinpass1234"), sign_in("dave", "davepass1234")
ok("bob's and carol's tokens by signing in (the page says the floor "
    "planner's edits are shown at once)")

n = 0
def rpc(method, params=None, tk=tok):
    global n
    n += 1
    m = {"jsonrpc": "2.0", "id": n, "method": method}
    if params is not None:
        m["params"] = params
    s, b, h = req("POST", MCP, json.dumps(m).encode(), {"Content-Type":
        "application/json", "Accept": "application/json, text/event-stream",
        "Authorization": "Bearer " + tk})
    assert s == 200, (method, s, b)
    return json.loads(b)
def call(name, args={}, error=False, tk=tok, raw=False):
    # The camera's first call may say "call again" while it starts
    for i in range(10):
        r = rpc("tools/call", {"name": name, "arguments": args}, tk)["result"]
        text = r["content"][0]["text"]
        if not re.match(r"(Still|The server's camera is starting)", text):
            break
        print("  ", name, "->", text)
    assert r["isError"] == error, (name, json.dumps(args)[:300], text[:1500])
    print("  ", name, json.dumps(args)[:150], "->", text[:200].replace("\n", " "))
    return r if raw else text
def plan(**kw):
    return json.loads(call("get_plan", dict(plan="p1", **kw)))
def ents(kind):
    return [e for e in plan(types=[kind])["entities"]]
def grep(path, regex):
    return re.findall(regex, open(path, errors="replace").read())
def until(f, what, secs=10):
    for i in range(secs * 5):
        v = f()
        if v:
            return v
        time.sleep(0.2)
    raise AssertionError("not in %d s: %s" % (secs, what))

# 1. alice's agent
r = rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
    "clientInfo": {"name": "fp check", "version": "1"}})["result"]
assert r["serverInfo"]["name"] == "buildat-floorplanner", r
assert "alice's agent" in r["instructions"], r
tools = [x["name"] for x in rpc("tools/list")["result"]["tools"]]
assert tools == ["list_plans", "get_plan", "edit", "undo", "get_derived",
    "get_view", "import_model", "show"], tools
pl = json.loads(call("list_plans"))
assert [(p["name"], p["role"], p["here"]) for p in pl] == [("p1", "owner", 1)], pl
# [FP_PLAN_LIST] its edit time (the save's, a minute at most ago) and no star
assert abs(pl[0]["edited"] - time.time()) < 120 and pl[0]["favourite"] is False, pl
p = plan(schema=True)
assert p["can_edit"] and p["schema"]["ebox"]["ints"]["role"][:2] == [0, 10], p["schema"]["ebox"]
lay = [e["id"] for e in p["entities"] if e["type"] == "layout"][0]
before = len(p["entities"])
ok("initialize, the eight tools, list_plans, get_plan with the schema")

N = lambda i, x, z: {"op": "create", "ent": {"id": i, "type": "node",
    "ints": {"layout": lay, "x": x, "z": z}}}
W = lambda i, a, b: {"op": "create", "ent": {"id": i, "type": "wall",
    "ints": {"a": a, "b": b}}}
m0 = len(open(CL, errors="replace").read())
d = json.loads(call("edit", {"plan": "p1", "ops": [N(-1, 0, 0), N(-2, 4000, 0),
    N(-3, 4000, 3000), N(-4, 0, 3000), W(-5, -1, -2), W(-6, -2, -3),
    W(-7, -3, -4), W(-8, -4, -1), {"op": "create", "ent": {"id": -9,
    "type": "room", "strs": {"name": "Kitchen"}, "lists": {"nodes": [-1, -2,
    -3, -4]}}}]}))
ids = {int(k): v for k, v in d["ids"].items()}
assert len(ids) == 9 and len(d["changed"]) == 9, d
w1, w2, room = ids[-5], ids[-6], ids[-9]
B_ = lambda i, w, role, h, name="", surface=0: {"op": "create", "ent": {"id": i,
    "type": "ebox", "ints": {"layout": lay, "wall": w, "along": 1000,
    "height": h, "role": role, "surface": surface}, "strs": {"name": name}}}
# (the outlet surface: its symbol hollow, its lines alone to measure)
d = json.loads(call("edit", {"plan": "p1", "ops": [B_(-1, w1, 6, 1500, "Board"),
    B_(-2, w2, 2, 300, surface=1), {"op": "create", "ent": {"id": -3, "type": "circuit",
    "ints": {"board": -1, "number": 1, "fuse": 10, "section": 1}}},
    {"op": "create", "ent": {"id": -4, "type": "erun", "ints": {"circuit": -3,
    "a": -1, "b": -2, "route": 0}}}]}))
board, outlet, circ, run = (d["ids"][k] for k in ("-1", "-2", "-3", "-4"))
until(lambda: re.search(r"\*\*\* alice's agent edited \(4 changes\)",
    open(CL, errors="replace").read()[m0:]), "the edit in alice's client")
t1 = call("edit", {"plan": "p1", "ops": [{"op": "create", "ent": {"id": -1,
    "type": "ebox", "ints": {"layout": lay, "wall": w1, "along": 2000,
    "height": 1050, "role": 1, "gangs": 3}}}]}, error=True)
assert t1 == "Refused, nothing changed: A switch box has one or two gangs", t1
# [FP_CABINET_MAINS] mains a cabinet's only
assert p["schema"]["ebox"]["ints"]["mains"][:2] == [0, 1], p["schema"]["ebox"]
t1 = call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": outlet,
    "ints": {"mains": 1}}}]}, error=True)
assert t1 == "Refused, nothing changed: Only an automation cabinet is mains powered", t1
# [FP_EL_UNCHECKED_MECH] set and read back, undone
assert p["schema"]["ebox"]["ints"]["unchecked_mech"][:2] == [0, 1], p["schema"]["ebox"]
um = lambda: plan(ids=[outlet])["entities"][0]["ints"].get("unchecked_mech", 0)
call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": outlet, "ints": {"unchecked_mech": 1}}}]})
assert um() == 1, um()
call("undo", {"plan": "p1"})
assert um() == 0, um()
c2 = {"op": "create", "ent": {"id": -2, "type": "circuit", "ints": {"board": board,
    "number": 2}}}
t1 = call("edit", {"plan": "p1", "ops": [c2, {"op": "create", "ent": {"id": -1, "type": "ebox",
    "ints": {"layout": lay, "wall": w1, "along": 2000, "height": 1500, "role": 8,
    "mains": 1}, "lists": {"supply": [circ, -2]}}}]}, error=True)
assert t1 == "Refused, nothing changed: A board's or a cabinet's supply is one circuit " \
    "at most, another box's none", t1
n1 = len(plan()["entities"])
t2 = call("edit", {"plan": "p1", "ops": [N(-1, 100, 100), {"op": "set", "ent":
    {"id": 999999, "ints": {"x": 0}}}]}, error=True)
assert t2 == "Refused, nothing changed: No entity 999999", t2
# [SEC_REVIEW_082] past int64's range: refused, not taken as 0
t2 = call("edit", {"plan": "p1", "ops": [N(-1, 1e300, 0)]}, error=True)
assert t2 == "ops[0].ent.ints.x: a whole number", t2
assert len(plan()["entities"]) == n1 == before + 13, (n1, before)
# [FP_FACADE_DROP] the server keeps the facade's drop in its range
assert p["schema"]["layout"]["ints"]["foundation_drop"][:2] == [0, 5000], p["schema"]["layout"]
t2 = call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": lay, "ints":
    {"foundation_drop": 5001}}}]}, error=True)
assert t2 == "Refused, nothing changed: layout.foundation_drop out of range", t2
ok("edit: the room, its boxes, a circuit and a run, in alice's client at "
    "once; the server's refusal; a batch refused whole")

# 2. derived
dv = json.loads(call("get_derived", {"plan": "p1"}))
assert [(r["name"], r["area_m2"]) for r in dv["rooms"]] == [("Kitchen", 12)], dv["rooms"]
el = dv["electrical"]
runs = {r["id"]: r for r in el["runs"]}
assert runs[run]["conductors"] == "PE N L1" and runs[run]["circuit"] == 1, runs
# [FP_ENERGY] no types yet: its four walls, floor and ceiling incomplete,
# every kind missing
en = dv["energy"]
assert len(en["incomplete"]["walls"]) == 4 and en["missing"] == ["ceilings", "floors", "walls"] \
        and en["rooms"][0]["design_w"] > 0 and len(en["months"]) == 12, en
m0 = len(open(CL, errors="replace").read())
os.write(3, b"event fp_elec list\n")
path = until(lambda: re.findall(r"fp elec: listing exported to (\S+)",
    open(CL, errors="replace").read()[m0:]), "alice's own listing")[0]
own = open(path).read()
assert el["listing_csv"] == own and "MMJ" in own, (el["listing_csv"], own)
ok("get_derived: the room's 12 m2, the run's PE N L1, the listing the same "
    "as alice's client's export:\n" + own)

# 3. pictures
def png(b64):
    d = base64.b64decode(b64)
    assert d[:8] == b"\x89PNG\r\n\x1a\n"
    i, idat, w = 8, b"", 0
    while i < len(d):
        ln, kind = struct.unpack(">I4s", d[i:i + 8])
        c = d[i + 8:i + 8 + ln]
        if kind == b"IHDR":
            w, h, depth, ct = struct.unpack(">IIBB", c[:10])
            assert depth == 8 and ct in (2, 6), (depth, ct)
            bpp = 3 if ct == 2 else 4
        elif kind == b"IDAT":
            idat += c
        i += 12 + ln
    raw, rows, prev = zlib.decompress(idat), [], bytearray(w * bpp)
    stride = w * bpp + 1
    for y in range(h):
        f, line = raw[y * stride], bytearray(raw[y * stride + 1:(y + 1) * stride])
        for x in range(len(line)):
            a = line[x - bpp] if x >= bpp else 0
            b, c = prev[x], prev[x - bpp] if x >= bpp else 0
            if f == 1: line[x] = (line[x] + a) & 255
            elif f == 2: line[x] = (line[x] + b) & 255
            elif f == 3: line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                pp = a + b - c
                pa, pb, pc = abs(pp - a), abs(pp - b), abs(pp - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(line)
        prev = line
    lum = lambda x, y: sum(rows[y][x * bpp:x * bpp + 3]) / 3
    png.rgb = lambda x, y: rows[y][x * bpp:x * bpp + 3]
    return w, h, lum
view = {"plan": "p1", "view": "2d", "w": 640, "h": 480, "cx": 2000,
    "cz": 1500, "span": 4000}
r = call("get_view", view, raw=True)
w, h, lum = png(r["content"][1]["data"])
assert (w, h) == (640, 480), (w, h)
open(t + "/view2d.png", "wb").write(base64.b64decode(r["content"][1]["data"]))
# 4000 mm over 480 px, 8.3 mm a pixel: the walls at z 0 and 3000 are 180
# px above and below the middle (x 80 to 560); the floor between
wall = max(lum(360, 60), lum(360, 420))
floor = lum(420, 300)
vals = [lum(x, y) for x in range(0, 640, 16) for y in range(0, 480, 16)]
assert max(vals) - min(vals) > 60, (min(vals), max(vals))
assert wall < floor - 40, ("the walls not darker than the floor", wall, floor)
r = call("get_view", dict(view, electrical=True, settings={"el_labels": 4 + 32}),
    raw=True)
open(t + "/view2d_el.png", "wb").write(base64.b64decode(r["content"][1]["data"]))
w, h, lum2 = png(r["content"][1]["data"])
diff = sum(abs(lum(x, y) - lum2(x, y)) > 30 for x in range(0, 640, 4)
    for y in range(0, 480, 4))
assert diff > 50, ("the Electrical layer drew nothing", diff)
# [FP_ELEC_UX] its lines as thick as a client's at that size: a 300 mm
# symbol unit, 1400 mm over 480 px, a symbol 2.5 units 257 px wide, its
# lines 3 px (the commonest run of circuit 1's red along a row: the
# boxes in their circuit's colour, [FP_EL_FILL_MOUNTING])
r = call("get_view", {"plan": "p1", "view": "2d", "w": 640, "h": 480, "cx": 3700,
    "cz": 1000, "span": 1400, "electrical": True,
    "settings": {"el_sym": 300, "el_labels": 0}}, raw=True)
open(t + "/view2d_thick.png", "wb").write(base64.b64decode(r["content"][1]["data"]))
w, h, _ = png(r["content"][1]["data"])
strokes = {}
for y in range(h):
    n = 0
    for x in range(w + 1):
        p = png.rgb(x, y) if x < w else (255, 255, 255)
        if p[0] > 160 and p[1] < 110 and p[2] < 90:
            n += 1
        elif n:
            strokes[n], n = strokes.get(n, 0) + 1, 0
thick = max(strokes, key=strokes.get) if strokes else 0
assert thick == 3, ("the printout's symbol lines", thick, strokes)
r = call("get_view", {"plan": "p1", "view": "3d", "w": 400, "h": 300,
    "pos": [2000, 6000, 9000], "look_at": [2000, 0, 1500]}, raw=True)
w, h, lum = png(r["content"][1]["data"])
vals = [lum(x, y) for x in range(0, 400, 10) for y in range(0, 300, 10)]
assert (w, h) == (400, 300) and max(vals) - min(vals) > 40, (w, h, min(vals), max(vals))
open(t + "/view3d.png", "wb").write(base64.b64decode(r["content"][1]["data"]))
call("get_view", {"plan": "p1", "w": 20}, error=True)
# [SEC_REVIEW_082] a centre far past the plan's coordinates: the grid's
# loop held the camera 30 s (to the watchdog), every agent's pictures with it
t0 = time.time()
r = call("get_view", {"plan": "p1", "view": "2d", "w": 64, "h": 64,
    "cx": 1e300, "cz": -1e300, "span": 1e-9}, raw=True)
assert len(r["content"]) == 2 and time.time() - t0 < 8, (time.time() - t0, r)
ok("get_view: 2D (wall %d, floor %d of 255) and 3D decoded, not blank; "
    "a 257 px symbol's lines %d px" % (wall, floor, thick))

# 4. show, undo
m0 = len(open(CL, errors="replace").read())
assert call("show", {"plan": "p1", "ids": [outlet], "text": "the outlet"}) == "Shown in 1 client"
until(lambda: "alice's agent: the outlet" in open(CL, errors="replace").read()[m0:],
    "the notice in alice's client")
call("undo", {"plan": "p1"})
left = plan(types=["ebox", "circuit", "erun"])["entities"]
assert left == [], left
call("undo", {"plan": "p1"})
assert len(plan()["entities"]) == before, plan()
call("undo", {"plan": "p1"}, error=True)
ok("show reached alice's client; two undos took the edits back")
# [SEC_REVIEW_082] An undo takes nothing someone made since on its edit:
# erin's wall between alice's agent's nodes stays, and so does the undo
d = json.loads(call("edit", {"plan": "p1", "ops": [N(-1, 0, 0), N(-2, 3000, 0)]}))
n1, n2 = d["ids"]["-1"], d["ids"]["-2"]
d = json.loads(call("edit", {"plan": "p1", "ops": [W(-1, n1, n2)]}, tk=erin))
wall = d["ids"]["-1"]
t6 = call("undo", {"plan": "p1"}, error=True)
assert t6.startswith("Refused, nothing changed: it would change entity %d" % wall), t6
assert len(plan(ids=[n1, n2, wall])["entities"]) == 3
call("edit", {"plan": "p1", "ops": [{"op": "delete", "ent": {"id": wall}}]}, tk=erin)
call("undo", {"plan": "p1"})
assert plan(ids=[n1, n2, wall])["entities"] == []
ok("an undo refused while erin's wall stood on its nodes, done after")

# 5. bob, carol
pl = json.loads(call("list_plans", tk=bob))
assert [(p["name"], p["role"]) for p in pl] == [("p1", "viewer")], pl
assert json.loads(call("get_plan", {"plan": "p1"}, tk=bob))["role"] == "viewer"
t3 = call("edit", {"plan": "p1", "ops": [N(-1, 0, 0)]}, error=True, tk=bob)
assert t3 == "You are a viewer of the plan p1: bob's agent cannot edit it", t3
assert json.loads(call("list_plans", tk=carol)) == []
t4 = call("get_plan", {"plan": "p1"}, error=True, tk=carol)
t5 = call("get_plan", {"plan": "nosuch"}, error=True, tk=carol)
assert t4.replace("p1", "X") == t5.replace("nosuch", "X"), (t4, t5)
call("get_view", {"plan": "p1"}, error=True, tk=carol)
# [SEC_REVIEW_082] an admin's builder token: their own role, not the Host's
pl = json.loads(call("list_plans", tk=dave))
assert [(p["name"], p["role"]) for p in pl] == [("p1", "viewer")], pl
assert json.loads(call("get_plan", {"plan": "p1"}, tk=dave))["role"] == "viewer"
call("edit", {"plan": "p1", "ops": [N(-1, 0, 0)]}, error=True, tk=dave)
ok("bob's agent reads p1 and is refused its edit; carol's finds no p1; "
    "dave's, an admin's by a builder's token, is p1's viewer")

# [FP_STRUCT_MCP] Structure: a wall type on two walls of a 4 x 3 m room
# (PE, plasterboard inside; wind paper, paneling outside; 148 mm studs,
# mineral wool), its quantities and its pictures
d = json.loads(call("edit", {"plan": "p1", "ops": [N(-1, 0, 0), N(-2, 4000, 0),
    N(-3, 4000, 3000), N(-4, 0, 3000), {"op": "create", "ent": {"id": -10,
    "type": "definition", "ints": {"kind": 10, "core": 0, "core_w": 148, "cc": 600,
    "stud_w": 148, "stud_h": 48, "insul": 1}, "strs": {"name": "Outer"},
    "lists": {"layers": [0, 2, 200, 0, 0, 0, 0, 3, 13000, 0, 0, 0,
    1, 7, 300, 0, 0, 0, 1, 4, 14000, 0, 0, 0]}}},
    {"op": "create", "ent": {"id": -5, "type": "wall", "ints": {"a": -1, "b": -2,
    "structure": -10}}}, {"op": "create", "ent": {"id": -6, "type": "wall", "ints":
    {"a": -2, "b": -3, "structure": -10}}}, W(-7, -3, -4), W(-8, -4, -1),
    {"op": "create", "ent": {"id": -9, "type": "room", "strs": {"name": "Hall"},
    "lists": {"nodes": [-1, -2, -3, -4]}}},
    # ([FP_FRAMING_ENDS] a window type, its install_gap not given)
    {"op": "create", "ent": {"id": -11, "type": "definition", "ints": {"kind": 4,
    "w": 1000, "h": 1000}}}]}))
sw, sw2, wt, wd = d["ids"]["-5"], d["ids"]["-6"], d["ids"]["-10"], d["ids"]["-11"]
gap = lambda: [e for e in plan(ids=[wd])["entities"] if e["id"] == wd][0]["ints"]["install_gap"]
assert gap() == 10, gap()
# [FP_FRAMING_VIEW] a wall's studs' end and offsets set, read back; out of
# range refused
call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": sw, "ints": {
    "frame_end": 1, "frame_off": 150, "frame_off2": 600, "frame_inset_a": 120,
    "frame_inset_b": -80}}}, {"op": "set", "ent": {"id": wd, "ints": {"install_gap": 30}}}]})
fi = [e for e in plan(ids=[sw])["entities"] if e["id"] == sw][0]["ints"]
assert (fi["frame_end"], fi["frame_off"], fi["frame_off2"], fi["frame_inset_a"],
    fi["frame_inset_b"]) == (1, 150, 600, 120, -80), fi
call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": sw, "ints": {"frame_end": 2}}}]},
    error=True)
call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": sw, "ints": {"frame_inset_b": -10001}}}]},
    error=True)
ok("a wall's framing fields set and read back, frame_end 2 and inset -10001 refused")
# A window definition's install_gap: 10 when not given, 30 set, 201 refused
assert gap() == 30, gap()
call("edit", {"plan": "p1", "ops": [{"op": "set", "ent": {"id": wd, "ints": {"install_gap": 201}}}]},
    error=True)
ok("a window's install_gap 10 by default, 30 set, 201 refused")
qt = json.loads(call("get_derived", {"plan": "p1"}))["quantities"]
assert "walls" not in qt, qt.keys()
qt = json.loads(call("get_derived", {"plan": "p1", "walls": True}))["quantities"]
assert [(x["id"], x["name"]) for x in qt["wall_types"]] == [(wt, "Outer")] and \
        30 <= qt["wall_types"][0]["rw_db"] <= 50 and \
        "on shared studs" in qt["wall_types"][0]["rw_how"], qt["wall_types"]
assert len(qt["walls_untyped"]) == 2 and sw not in qt["walls_untyped"], qt["walls_untyped"]
assert [(x["id"], x["type"]) for x in qt["walls"]] == [(sw, wt), (sw2, wt)], qt["walls"]
row = lambda r: (r["item"], r["qty"], r["unit"], r["notes"])
total = [row(r) for r in qt["listing"]]
items = lambda rows: dict((r["item"] + " " + r["unit"], float(r["qty"])) for r in rows)
it, i1, i2 = items(qt["listing"]), items(qt["walls"][0]["listing"]), items(qt["walls"][1]["listing"])
# 4 m and 3 m by 2.6 m, at 10 % waste; studs 4000 / 600 + 1 = 8 and
# 3000 / 600 + 1 = 6, plates twice the length; the two adding up
S_, P_ = "Studs 48 x 148, c/c 600 pcs", "Plates 48 x 148 m"
assert (i1[S_], i1[P_], i2[S_], i2[P_], it[S_], it[P_]) == (8, 8, 6, 6, 14, 14), (i1, i2, it)
assert abs(i1["Plasterboard 13 mm m2"] - 4 * 2.6 * 1.1) < 0.06 and \
        abs(i2["Plasterboard 13 mm m2"] - 3 * 2.6 * 1.1) < 0.06 and \
        abs(it["Plasterboard 13 mm m2"] - 7 * 2.6 * 1.1) < 0.06 and set(i1) == set(it), (i1, i2, it)
assert "Structure,Plasterboard 13 mm,%s,m2,waste 10 %%" % \
        [r[1] for r in total if r[0] == "Plasterboard 13 mm" and r[2] == "m2"][0] \
        in qt["listing_csv"].splitlines(), qt["listing_csv"]
q1 = json.loads(call("get_derived", {"plan": "p1", "walls": [sw2]}))["quantities"]
assert [x["id"] for x in q1["walls"]] == [sw2] and \
        q1["walls"][0]["listing"] == qt["walls"][1]["listing"], q1["walls"]
t8 = call("get_derived", {"plan": "p1", "walls": "x"}, error=True)
assert t8.startswith("walls:"), t8
ok("get_derived quantities: wall type Outer Rw %d dB (%s); no per-wall listings "
    "unless asked; the walls' own studs %d and %d, plates %d and %d m, totals %d, %d m; "
    "walls [id] that one; walls x refused" % (qt["wall_types"][0]["rw_db"],
    qt["wall_types"][0]["rw_how"], i1[S_], i2[S_], i1[P_], i2[P_], it[S_], it[P_]))
sv = {"plan": "p1", "view": "2d", "w": 640, "h": 480, "cx": 2000, "cz": 1500,
    "span": 4000, "structure": True}
r = call("get_view", sv, raw=True)
open(t + "/view2d_struct.png", "wb").write(base64.b64decode(r["content"][1]["data"]))
w, h, lum = png(r["content"][1]["data"])
plain = [png.rgb(x, y) for x in range(0, 640, 4) for y in range(0, 480, 4)]
r = call("get_view", dict(sv, colour_by="u floor"), raw=True)
open(t + "/view2d_struct_u.png", "wb").write(base64.b64decode(r["content"][1]["data"]))
png(r["content"][1]["data"])
cu = [png.rgb(x, y) for x in range(0, 640, 4) for y in range(0, 480, 4)]
diff = sum(max(abs(a - b) for a, b in zip(p, q)) > 40 for p, q in zip(plain, cu))
assert diff > 50, ("colour by U drew nothing", diff)
for bad, start in ((dict(sv, colour_by="x"), "colour_by:"),
        (dict(sv, colour_by=5), "colour_by:"),
        (dict(sv, structure=False, colour_by="u floor"), "colour_by:"),
        (dict(sv, view="3d", colour_by="u floor"), "colour_by:"),
        (dict(sv, structure="yes"), "structure:"),
        (dict(sv, electrical=True), "electrical and structure")):
    t7 = call("get_view", bad, error=True)
    assert t7.startswith(start), (bad, t7)
ok("get_view structure: colour by U differs from the plain one at %d points; "
    "refused: colour_by x, 5, without structure, in 3d; structure yes; electrical "
    "and structure" % diff)
assert len(grep(SL, r"An edit by alice.s agent")) == 6 and len(grep(SL, r"An undo by alice.s agent")) == 4, grep(SL, r"An (edit|undo) by .*")
print("ok: the agent's calls")
PY
python3 -I "$t/mcp.py" "$B" "$tok" "$t" "$CL" "$SL" 3>&3 ||
	fail "the agent's calls ($SL)"
# 6. the camera stops when unused (BUILDAT_CAMERA_IDLE_S, 10 here)
cam=$(grep -ao "The server's camera is process [0-9]*" "$SL" | tail -1 | grep -o "[0-9]*$")
wait_for_log "$SL" "The server's camera stops: unused for 10 s" 30 ||
	fail "the camera did not stop when unused ($SL)"
for i in $(seq 25); do
	kill -0 "$cam" 2>/dev/null || break
	sleep 0.2
done
kill -0 "$cam" 2>/dev/null && fail "the camera's process $cam still there"
echo "ok: the camera stopped when unused, its process gone"
echo "PASS: fp_mcp"
