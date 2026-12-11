#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1 min (2026-12-11)
# covers: apps/floorplanner/main/glb.h apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/init.lua apps/floorplanner/main/client_lua/export_pdf.lua apps/floorplanner/main/client_data/Palette.glsl apps/floorplanner/main/client_data/model_tech.xml
# [FP_FURNITURE_GLB] Furniture from GLB uploads. Made here, in the
# client's exports: table.glb (a table 1200 x 750 x 800 mm built in cm
# under a node scaled 0.01: its top's upper face textured, a 512 x 256
# PNG, red left, blue right, a yellow corner; the legs green by the base
# colour), heavy.glb (the table and a sphere of 120 000 triangles over it),
# json.glb (a .gltf's JSON), badidx.glb (table.glb with an index past its
# vertices). alice on p1: a furniture piece (by MCP) selected, "Import
# model..." and table.glb picked: the definition's model g_<hash>.fpm, 60
# triangles, its 512 x 256 texture, 1200 x 750 x 800 mm; heavy.glb on
# another: shrunk to 50 000 triangles at most; json.glb and badidx.glb
# refused with their reasons; a model "../x" refused by MCP; the licence
# CC-BY by an author by MCP. The 3D shot shows the table's red and blue
# top; the PDF's first page lists the licences; exported, imported as p2:
# the same model files there.
# The shots: <t>/glb3d.png, glb2d.png.
#   apps/floorplanner/furniture_glb_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}" ] || skip "no display"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp fp_furniture_glb; t=$CHECK_TMP
cd "$here/Build"
check_build
SL=$t/srv.log CL=$t/alice.log
mkdir -p "$t/user" "$t/cu/exports"
echo "name alice alicepass12" > "$t/user/first_admin"
python3 -I - "$t/cu/exports" <<'PY' || fail "the models"
import io, json, math, struct, sys
from PIL import Image, ImageDraw
out = sys.argv[1]
def glb(path, heavy=False, bad_index=False):
    pos, nrm, uv, it, ip = [], [], [], [], []
    def box(x0, y0, z0, x1, y1, z1, into):
        for n, q in (((0, 1, 0), [(x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0)]),
                ((0, -1, 0), [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)]),
                ((1, 0, 0), [(x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1)]),
                ((-1, 0, 0), [(x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0)]),
                ((0, 0, 1), [(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]),
                ((0, 0, -1), [(x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0)])):
            b = len(pos)
            for p in q:
                pos.append(p); nrm.append(n)
                uv.append(((p[0] - x0) / (x1 - x0), (z1 - p[2]) / (z1 - z0)))
            into += [b, b + 1, b + 2, b, b + 2, b + 3]
    box(-60, 70, -40, 60, 75, 40, it)
    for sx in (-1, 1):
        for sz in (-1, 1):
            box(sx * 55 - 3, 0, sz * 35 - 3, sx * 55 + 3, 70, sz * 35 + 3, ip)
    if heavy:
        R, N = 20, 245
        b = len(pos)
        for i in range(N + 1):
            th = math.pi * i / N
            for j in range(N + 1):
                ph = 2 * math.pi * j / N
                n = (math.sin(th) * math.cos(ph), math.cos(th), math.sin(th) * math.sin(ph))
                pos.append((n[0] * R, 95 + n[1] * R, n[2] * R)); nrm.append(n); uv.append((0, 0))
        for i in range(N):
            for j in range(N):
                a, c = b + i * (N + 1) + j, b + (i + 1) * (N + 1) + j
                ip += [a, a + 1, c + 1, a, c + 1, c]
    if bad_index:
        ip[5] = len(pos)
    img = Image.new("RGB", (512, 256), (200, 30, 30))
    d = ImageDraw.Draw(img)
    d.rectangle([256, 0, 511, 255], fill=(30, 60, 200))
    d.rectangle([448, 192, 511, 255], fill=(240, 220, 40))
    pb = io.BytesIO(); img.save(pb, "PNG")
    blobs, views = [], []
    for data, tgt in ((b"".join(struct.pack("<3f", *p) for p in pos), 34962),
            (b"".join(struct.pack("<3f", *n) for n in nrm), 34962),
            (b"".join(struct.pack("<2f", *x) for x in uv), 34962),
            (b"".join(struct.pack("<I", i) for i in it), 34963),
            (b"".join(struct.pack("<I", i) for i in ip), 34963), (pb.getvalue(), None)):
        v = {"buffer": 0, "byteOffset": sum(len(x) for x in blobs), "byteLength": len(data)}
        if tgt: v["target"] = tgt
        views.append(v)
        blobs.append(data + b"\0" * (-len(data) % 4))
    accs = [{"bufferView": 0, "componentType": 5126, "count": len(pos), "type": "VEC3",
            "min": [min(p[k] for p in pos) for k in range(3)],
            "max": [max(p[k] for p in pos) for k in range(3)]},
        {"bufferView": 1, "componentType": 5126, "count": len(pos), "type": "VEC3"},
        {"bufferView": 2, "componentType": 5126, "count": len(pos), "type": "VEC2"},
        {"bufferView": 3, "componentType": 5125, "count": len(it), "type": "SCALAR"},
        {"bufferView": 4, "componentType": 5125, "count": len(ip), "type": "SCALAR"}]
    at = {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}
    g = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}],
        "nodes": [{"scale": [0.01, 0.01, 0.01], "children": [1]}, {"mesh": 0}],
        "meshes": [{"primitives": [{"attributes": at, "indices": 3, "material": 0},
            {"attributes": at, "indices": 4, "material": 1}]}],
        "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}},
            {"pbrMetallicRoughness": {"baseColorFactor": [0.1, 0.6, 0.15, 1]}}],
        "textures": [{"source": 0}], "images": [{"bufferView": 5, "mimeType": "image/png"}],
        "accessors": accs, "bufferViews": views,
        "buffers": [{"byteLength": sum(len(x) for x in blobs)}]}
    js = json.dumps(g).encode(); js += b" " * (-len(js) % 4)
    bn = b"".join(blobs)
    body = struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(bn), 0x004E4942) + bn
    open(path, "wb").write(struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body)
    return js
js = glb(out + "/table.glb")
glb(out + "/heavy.glb", heavy=True)
glb(out + "/badidx.glb", bad_index=True)
open(out + "/json.glb", "wb").write(js)
PY
srv() { start_server "$SL" "Listening at" 300 auto bin/buildat_server \
	-m ../apps/floorplanner -D "$t/user" -l 3 || fail "the server did not come up ($SL)"; }
srv
CHECK_PIDS+=($SERVER_PID)
mkfifo "$t/alice.cmd"
sleep 600 > "$t/alice.cmd" &
CHECK_PIDS+=($!)
BUILDAT_FP_NAME=alice BUILDAT_FP_PASSWORD=alicepass12 BUILDAT_FP_PLAN=p1 \
	timeout 600 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" \
	-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -w 1600x900 -l 3 -o sound_mute=1 -c - \
	< "$t/alice.cmd" > "$CL" 2>&1 &
CHECK_PIDS+=($!)
exec 3> "$t/alice.cmd"

cat > "$t/p.py" <<'PY'
import base64, hashlib, json, os, re, secrets, shutil, sys, time
import urllib.error, urllib.parse, urllib.request
B, t, CL, SL = sys.argv[1:5]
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
    p = "%s/%s.png" % (t, name)
    m = len(log())
    cmd("frames 10", "screenshot " + p)
    until(lambda: "Wrote screenshot " + p in log()[m:], "the shot " + name)
    return p
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None
op = urllib.request.build_opener(NoRedirect)
def req(method, url, body=None, headers={}):
    if isinstance(body, dict):
        body = urllib.parse.urlencode(body).encode()
        headers = dict({"Content-Type": "application/x-www-form-urlencoded"}, **headers)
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
def defs(plan="p1"):
    es = json.loads(call("get_plan", {"plan": plan, "types": ["definition"]}))["entities"]
    return {e["id"]: e for e in es if e["ints"]["kind"] == 9}

until(lambda: "Entered the plan p1" in log(), "the plan", 120)
step("server window: closed", "wait_log_any 30000 server window: the page ntfy",
    "frames 3", "click Button \"Don't add\"", secs=40)
cmd("frames 3", "event fp_elec cam3d 0 1400 -3500 0 5", "frames 10", "keypress F1")
cmd("frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
    'click Text "fp_mode: Editing"', "delay 300")
lay = json.loads(call("get_plan", {"plan": "p1", "types": ["layout"]}))["entities"][0]["id"]
r = edit([{"op": "create", "ent": {"id": -1, "type": "definition", "ints": {
    "kind": 9, "piece": 1, "w": 1200, "h": 750, "d": 800}}},
    {"op": "create", "ent": {"id": -2, "type": "instance", "ints": {
    "def": -1, "layout": lay, "x": 0, "z": 0}}},
    {"op": "create", "ent": {"id": -3, "type": "definition", "ints": {
    "kind": 9, "piece": 1, "w": 1200, "h": 1150, "d": 800}}},
    {"op": "create", "ent": {"id": -4, "type": "instance", "ints": {
    "def": -3, "layout": lay, "x": 2500, "z": 0}}}] +
    # (a room away from them, for the PDF: one about the camera washes the
    # 3D shot out)
    [{"op": "create", "ent": {"id": -11 - k, "type": "node", "ints": {
    "layout": lay, "x": x, "z": z}}} for k, (x, z) in enumerate(((-8000, -1500),
    (-5000, -1500), (-5000, 1500), (-8000, 1500)))] +
    [{"op": "create", "ent": {"id": -20, "type": "room", "strs": {"name": "Room"},
    "lists": {"nodes": [-11, -12, -13, -14]}}}])
ph = {int(k): v for k, v in r["ids"].items()}
d1, i1, d2, i2 = ph[-1], ph[-2], ph[-3], ph[-4]
def import_model(inst, name, want, button="Import model...", secs=30):
    # (an upload costs a second of the rate limit: spend_msg 100)
    step("fp_select: ", "delay 1000", "event fp_select %d" % inst)
    return step(want, "frames 5", 'click Button "%s"' % button,
        "wait_log 5000 The file picker at", "frames 3", 'click Button "%s"' % name,
        secs=secs)
m = import_model(i1, "table.glb", r"fp model: (g_[0-9a-f]{16}\.fpm) on %d, (\d+) triangles, "
    r"(\d+) x (\d+) x (\d+) mm" % d1)
f1 = m.group(1)
assert m.groups()[1:] == ("60", "1200", "750", "800"), m.groups()
until(lambda: defs()[d1]["strs"]["model"] == f1, "the model on the definition")
assert "Stored the model %s in p1 (60 triangles" % f1 in open(SL, errors="replace").read()
ok("table.glb imported: %s, 60 triangles, 1200 x 750 x 800 mm" % f1)
m = import_model(i2, "heavy.glb", r"fp model: (g_[0-9a-f]{16}\.fpm) on %d, (\d+) triangles" % d2)
f2, tris = m.group(1), int(m.group(2))
assert 1000 < tris <= 50000, tris
until(lambda: defs()[d2]["strs"]["model"] == f2, "the heavy model on its definition")
ok("heavy.glb (120 060 triangles) shrunk to %d" % tris)
import_model(i2, "json.glb", r"Model refused: Not a GLB file", "Replace model...")
import_model(i2, "badidx.glb", r"Model refused: A mesh's indices do not read",
    "Replace model...")
assert defs()[d2]["strs"]["model"] == f2
ok("json.glb and badidx.glb refused, the model kept")
edit([{"op": "set", "ent": {"id": d1, "strs": {"model": "../x"}}}], error=True)
edit([{"op": "set", "ent": {"id": d1, "ints": {"licence": 2}, "strs": {"author": "Check Author"}}}])
ok("a model ../x refused; CC-BY by Check Author set")
# By MCP: the same table (stored already: its file), a .gltf's JSON refused
ex = os.path.join(t, "cu", "exports")
b64 = lambda f: base64.b64encode(open(ex + "/" + f, "rb").read()).decode()
a = json.loads(call("import_model", {"plan": "p1", "glb": b64("table.glb")}))
assert (a["file"], a["tris"], a["w"], a["h"], a["d"]) == (f1, 60, 1200, 750, 800), a
assert "Not a GLB file" in call("import_model", {"plan": "p1", "glb": b64("json.glb")},
    error=True)
edit([{"op": "set", "ent": {"id": d1, "strs": {"model": a["file"]}}}])
ok("by MCP: import_model answers %s; json.glb refused" % a)
# The plan's triangles by its definitions: four more of the heavy one's
# are past 200 000
r = edit([{"op": "create", "ent": {"id": -1 - k, "type": "definition", "ints": {
    "kind": 9, "w": 500, "h": 500, "d": 500}, "strs": {"model": f2}}}
    for k in range(4)], error=True)
assert "triangles; 200000 at most" in r, r
ok("four more definitions of the heavy model refused: %s" % r[:120])
# A model's name the plan has not got (as a hash computed ahead) refused
r = edit([{"op": "set", "ent": {"id": d1, "strs": {"model": "g_0123456789abcdef.fpm"}}}],
    error=True)
assert "is not in this plan" in r, r
ok("a model not in the plan refused: %s" % r[:100])
def seen():
    m = len(log())
    cmd("frames 2", "event fp_furniture")
    until(lambda: "fp_furniture: end" in log()[m:], "fp_furniture")
    return dict(re.findall(r"fp_furniture: (\d+) piece \d+ parts 0 lines 1 (model \d+ tex \d+)",
        log()[m:]))
q = until(lambda: len(seen()) == 2 and seen(), "both models drawn")
assert q[str(i1)] == "model 60 tex 512" and q[str(i2)] == "model %d tex 512" % tris, q
ok("the client draws both: %s" % q)
cmd("keypress F1", "frames 5", "event fp_elec cam3d 600 2200 -1800 0 40", "frames 10")
p3 = shot("glb3d")
from PIL import Image
im = Image.open(p3).convert("RGB")
red = blue = 0
for (r_, g_, b_) in im.getdata():
    red += r_ > g_ + 60 and r_ > b_ + 60
    blue += b_ > r_ + 60 and b_ > g_ + 30
assert red > 2000 and blue > 2000, (red, blue)
ok("the 3D shot has the top's red (%d px) and blue (%d px)" % (red, blue))
cmd("keypress F1", "frames 5")
shot("glb2d")
step("fp pdf: Exported", 'click Button "Menu (Esc)"', "frames 3",
    'click Button "Export PDF"', "wait_log 5000 PDF setup shown", "frames 2",
    'click Button "Export"', secs=30)
assert "fp pdf: models 1 used by the uploader's right; CC-BY by Check Author" in log()
ok("the PDF lists the models' licences")
m = step(r"fp notice: \w+: Exported to ([^\n]*\.fpplan)", 'click Button "Menu (Esc)"',
    "frames 3", 'click Button "Export this plan"')
shutil.copy(m.group(1), os.path.dirname(m.group(1)) + "/p2.fpplan")
step("Entered the plan p2", 'click Button "Menu (Esc)"', "frames 3",
    'click Button "Other plan..."', "wait_log 10000 Plans:", "frames 3",
    'click Button "Import a plan..."', "frames 3", 'click Button "Choose a file..."',
    "wait_log 5000 The file picker at", "frames 3", 'click Button "p2.fpplan"',
    "frames 3", 'click Button "Import"', secs=30)
got = sorted(d["strs"]["model"] for d in defs("p2").values())
assert got == sorted([f1, f2]), got
q = until(lambda: len(seen()) == 2 and seen(), "both models drawn in p2")
ok("exported and imported as p2: %s" % q)
PY
python3 -I "$t/p.py" "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" "$SL" 3>&3 ||
	fail "the models' steps ($CL, $SL)"
grep -aq "stack traceback" "$CL" && fail "$(grep -a -m1 -A5 "stack traceback" "$CL")"
grep -aq "ERROR: Failed to compile\|ERROR: Failed to link" "$CL" &&
	fail "$(grep -a -m1 "ERROR: Failed to \(compile\|link\)" "$CL")"
printf 'quit\n' >&3
echo "shots: $t/glb3d.png $t/glb2d.png"
echo "PASS: fp_furniture_glb"
