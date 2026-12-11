#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1.5 min (2026-12-11)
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
# [FP_GLB_COMPAT] Then on p2 GLBs made like the real ones that did not
# load: packed.glb (meshopt-compressed, quantized), huge.glb (scaled by
# 100 and turned: kept at 100 m, "Model's own size" refused), xform.glb
# (KHR_texture_transform required), fabric.glb (roughness 0.95 and sheen,
# a part 50 m off), scan.glb (290 000 triangles over a two-island atlas,
# metallic 1 and a metallicRoughness texture): each read back from the
# server's file.
# The shots: <t>/glb3d.png, glb2d.png, glbcompat3d.png.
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
# [FP_GLB_COMPAT] A v0 EXT_meshopt_compression stream of a vertex view,
# every byte group a literal one: the codec's layout, not its packing
def mo_encode(data, n, size):
    bs = min(256, (8192 // size) & ~15)
    out, last = bytearray([0xa0]), data[:size]
    for b0 in range(0, n, bs):
        cnt = min(bs, n - b0)
        al = (cnt + 15) & ~15
        for k in range(size):
            out += b"\xff" * ((al // 16 + 3) // 4)
            p, buf = last[k], bytearray(al)
            for i in range(cnt):
                v = data[(b0 + i) * size + k]
                d = (v - p + 128) % 256 - 128
                buf[i] = ((d << 1) ^ (d >> 7)) & 0xff
                p = v
            out += buf
        last = data[(b0 + cnt - 1) * size:(b0 + cnt) * size]
    return bytes(out + bytes(max(0, 32 - size)) + data[:size])
def pack_glb(path, g, blobs):
    js = json.dumps(g).encode(); js += b" " * (-len(js) % 4)
    bn = b"".join(blobs)
    body = struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(bn), 0x004E4942) + bn
    open(path, "wb").write(struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body)
    return js
# opt ([FP_GLB_COMPAT]): root, a node over the table's (its scale x100 and
# a turn); mat, the top's material; quant, KHR_mesh_quantization's shorts
# and bytes in EXT_meshopt_compression views; stray, two triangles 50 m
# off (a scene's other object)
def glb(path, heavy=False, bad_index=False, root=None, mat=None, quant=False,
        stray=False, req=()):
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
    if stray:
        b = len(pos)
        for p in ((5000, 0, 0), (5010, 0, 0), (5000, 10, 0)):
            pos.append(p); nrm.append((0, 0, 1)); uv.append((0, 0))
        st = [b, b + 1, b + 2, b, b + 2, b + 1]
    if quant:
        P = b"".join(struct.pack("<3hxx", *p) for p in pos)
        N = b"".join(struct.pack("<3bx", *(round(c * 127) for c in n)) for n in nrm)
        U = b"".join(struct.pack("<2H", *(round(c * 65535) for c in x)) for x in uv)
    else:
        P = b"".join(struct.pack("<3f", *p) for p in pos)
        N = b"".join(struct.pack("<3f", *n) for n in nrm)
        U = b"".join(struct.pack("<2f", *x) for x in uv)
    blobs, views = [], []
    for data, tgt in ((P, 34962), (N, 34962), (U, 34962),
            (b"".join(struct.pack("<I", i) for i in it), 34963),
            (b"".join(struct.pack("<I", i) for i in ip), 34963), (pb.getvalue(), None)):
        v = {"buffer": 0, "byteOffset": sum(len(x) for x in blobs), "byteLength": len(data)}
        if tgt: v["target"] = tgt
        views.append(v)
        blobs.append(data + b"\0" * (-len(data) % 4))
    accs = [{"bufferView": 0, "componentType": 5122 if quant else 5126,
            "count": len(pos), "type": "VEC3",
            "min": [min(p[k] for p in pos) for k in range(3)],
            "max": [max(p[k] for p in pos) for k in range(3)]},
        {"bufferView": 1, "componentType": 5120 if quant else 5126,
            "normalized": quant, "count": len(pos), "type": "VEC3"},
        {"bufferView": 2, "componentType": 5123 if quant else 5126,
            "normalized": quant, "count": len(pos), "type": "VEC2"},
        {"bufferView": 3, "componentType": 5125, "count": len(it), "type": "SCALAR"},
        {"bufferView": 4, "componentType": 5125, "count": len(ip), "type": "SCALAR"}]
    at = {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}
    g = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}],
        "nodes": [{"scale": [0.01, 0.01, 0.01], "children": [1]}, {"mesh": 0}],
        "meshes": [{"primitives": [{"attributes": at, "indices": 3, "material": 0},
            {"attributes": at, "indices": 4, "material": 1}]}],
        "materials": [mat or {"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}},
            {"pbrMetallicRoughness": {"baseColorFactor": [0.1, 0.6, 0.15, 1]}}],
        "textures": [{"source": 0}], "images": [{"bufferView": 5, "mimeType": "image/png"}],
        "accessors": accs, "bufferViews": views,
        "buffers": [{"byteLength": sum(len(x) for x in blobs)}]}
    if stray:
        sb = struct.pack("<6I", *st)
        views.append({"buffer": 0, "byteOffset": sum(len(x) for x in blobs),
            "byteLength": len(sb)})
        blobs.append(sb + b"\0" * (-len(sb) % 4))
        accs.append({"bufferView": len(views) - 1, "componentType": 5125,
            "count": 6, "type": "SCALAR"})
        g["meshes"][0]["primitives"].append({"attributes": at,
            "indices": len(accs) - 1, "material": 1})
        g["buffers"][0]["byteLength"] = sum(len(x) for x in blobs)
    if root:
        g["nodes"].append(dict(root, children=[0]))
        g["scenes"][0]["nodes"] = [2]
    if quant:
        # (the vertex views' bytes in a fallback buffer the file has not
        # got, compressed in the BIN chunk after the rest)
        fb = 0
        for i in range(3):
            v, n = views[i], len(pos)
            raw = (P, N, U)[i]
            c = mo_encode(raw, n, len(raw) // n)
            v["extensions"] = {"EXT_meshopt_compression": {"buffer": 0,
                "byteOffset": sum(len(x) for x in blobs), "byteLength": len(c),
                "byteStride": len(raw) // n, "count": n, "mode": "ATTRIBUTES"}}
            v.update(buffer=1, byteOffset=fb, byteStride=len(raw) // n)
            fb += len(raw)
            blobs.append(c + b"\0" * (-len(c) % 4))
        g["buffers"] = [{"byteLength": sum(len(x) for x in blobs)},
            {"byteLength": fb, "extensions": {"EXT_meshopt_compression": {"fallback": True}}}]
        req = tuple(req) + ("KHR_mesh_quantization", "EXT_meshopt_compression")
    if req:
        g["extensionsUsed"] = g["extensionsRequired"] = list(req)
    return pack_glb(path, g, blobs)
js = glb(out + "/table.glb")
glb(out + "/heavy.glb", heavy=True)
glb(out + "/badidx.glb", bad_index=True)
open(out + "/json.glb", "wb").write(js)
# [FP_GLB_COMPAT] What the real models had: compressed and quantized; a
# node scale of 100 over the 0.01 with a turn (120 m); the base colour's
# texture through KHR_texture_transform, required (its left half: red);
# a fabric of roughness 0.95 with sheen, and another object 50 m off
glb(out + "/packed.glb", quant=True)
glb(out + "/huge.glb", root={"scale": [100, 100, 100],
    "rotation": [0.7071068, 0, 0, 0.7071068]})
glb(out + "/xform.glb", req=("KHR_texture_transform",), mat={"pbrMetallicRoughness":
    {"baseColorTexture": {"index": 0, "extensions": {"KHR_texture_transform":
    {"scale": [0.5, 1]}}}}})
glb(out + "/fabric.glb", stray=True, mat={"pbrMetallicRoughness": {"baseColorFactor":
    [0.36, 0.33, 0.29, 1], "metallicFactor": 0, "roughnessFactor": 0.95},
    "extensions": {"KHR_materials_sheen": {"sheenColorFactor": [1, 1, 1]}}})
# A scan: 290 000 triangles in two islands of a texture atlas (two
# hemispheres, a red and a blue half), metallic 1 and a metallicRoughness
# texture of G 0.5, B 0.25
N = 380
pos, uv, idx = [], [], []
for half in (0, 1):
    b = len(pos)
    for i in range(N // 2 + 1):
        th = math.pi * (i + half * N // 2) / N
        for j in range(N + 1):
            ph = 2 * math.pi * j / N
            pos.append((math.sin(th) * math.cos(ph) * 0.9, math.cos(th) * 0.4 + 0.4,
                math.sin(th) * math.sin(ph) * 0.4))
            uv.append((0.5 * half + 0.5 * j / N, i / (N // 2)))
    for i in range(N // 2):
        for j in range(N):
            a, c = b + i * (N + 1) + j, b + (i + 1) * (N + 1) + j
            idx += [a, a + 1, c + 1, a, c + 1, c]
img = Image.new("RGB", (512, 256), (200, 30, 30))
ImageDraw.Draw(img).rectangle([256, 0, 511, 255], fill=(30, 60, 200))
pb = io.BytesIO(); img.save(pb, "PNG")
mb = io.BytesIO(); Image.new("RGB", (64, 64), (0, 128, 64)).save(mb, "PNG")
blobs = [struct.pack("<%df" % (3 * len(pos)), *[c for p in pos for c in p]),
    struct.pack("<%df" % (2 * len(uv)), *[c for x in uv for c in x]),
    struct.pack("<%dI" % len(idx), *idx), pb.getvalue(), mb.getvalue()]
views = [{"buffer": 0, "byteLength": len(x)} for x in blobs]
blobs = [x + b"\0" * (-len(x) % 4) for x in blobs]
for k, v in enumerate(views):
    v["byteOffset"] = sum(len(y) for y in blobs[:k])
pack_glb(out + "/scan.glb", {"asset": {"version": "2.0"}, "scene": 0,
    "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
    "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "TEXCOORD_0": 1},
        "indices": 2, "material": 0}]}],
    "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0},
        "metallicFactor": 1, "roughnessFactor": 1,
        "metallicRoughnessTexture": {"index": 1}}}],
    "textures": [{"source": 0}, {"source": 1}],
    "images": [{"bufferView": 3, "mimeType": "image/png"},
        {"bufferView": 4, "mimeType": "image/png"}],
    "accessors": [{"bufferView": 0, "componentType": 5126, "count": len(pos),
        "type": "VEC3", "min": [min(p[k] for p in pos) for k in range(3)],
        "max": [max(p[k] for p in pos) for k in range(3)]},
        {"bufferView": 1, "componentType": 5126, "count": len(uv), "type": "VEC2"},
        {"bufferView": 2, "componentType": 5125, "count": len(idx), "type": "SCALAR"}],
    "bufferViews": views, "buffers": [{"byteLength": sum(len(x) for x in blobs)}]}, blobs)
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
# [FP_GLB_COMPAT] The real models' cases, each on a piece of its own in
# p2, and what the server kept of each read from its file
import struct
def fpm(f):
    d = open(t + "/user/apps/floorplanner/saves/p2/images/" + f, "rb").read()
    at = [1]
    def arr(fmt, size):
        n = struct.unpack_from("<Q", d, at[0])[0]
        v = struct.unpack_from("<%d%s" % (n, fmt), d, at[0] + 8)
        at[0] += 8 + n * size
        return v
    magic = bytes(arr("B", 1))
    size = struct.unpack_from("<3i", d, at[0]); at[0] += 12
    pos, nrm, uv, col, idx = arr("h", 2), arr("h", 2), arr("i", 4), arr("B", 1), arr("i", 4)
    assert magic == b"fpmodel2", magic
    return {"size": size, "uv": uv, "col": col, "idx": idx}
lay = json.loads(call("get_plan", {"plan": "p2", "types": ["layout"]}))["entities"][0]["id"]
cases = ["packed.glb", "huge.glb", "xform.glb", "fabric.glb", "scan.glb"]
r = edit([op for k in range(len(cases)) for op in (
    {"op": "create", "ent": {"id": -1 - 2 * k, "type": "definition", "ints": {
    "kind": 9, "piece": 1, "w": 1200, "h": 750, "d": 800}}},
    {"op": "create", "ent": {"id": -2 - 2 * k, "type": "instance", "ints": {
    "def": -1 - 2 * k, "layout": lay, "x": -6000 + 2500 * k, "z": 4000}}})], plan="p2")
ph = {int(k): v for k, v in r["ids"].items()}
# (an imported plan opens for viewing)
cmd("frames 3", 'click DropDownList "fp_mode"', "wait_log 3000 fp_mode open", "frames 3",
    'click Text "fp_mode: Editing"', "delay 300")
got = {}
for k, name in enumerate(cases):
    d = ph[-1 - 2 * k]
    m = import_model(ph[-2 - 2 * k], name, r"fp model: (g_[0-9a-f]{16}\.fpm) on %d, "
        r"(\d+) triangles, (\d+) x (\d+) x (\d+) mm" % d)
    got[name] = (fpm(m.group(1)), int(m.group(2)))
    print("ok: %s imported: %s" % (name, m.group(0)), flush=True)
f, n = got["packed.glb"]
assert n == 60 and f["size"] == (1200, 750, 800), (n, f["size"])
f, n = got["huge.glb"]
assert n == 60 and f["size"] == (100000, 66667, 62500), (n, f["size"])
step(r"fp notice: \w+: The model's own size, 100000 x 66667 x 62500 mm, is not",
    "delay 1000", "event fp_select %d" % ph[-4], "frames 5",
    'click Button "Model\'s own size"')
f, n = got["xform.glb"]
u = [f["uv"][2 * i] / 8192 for i in range(len(f["col"]) // 4) if f["col"][4 * i + 3] & 128]
assert u and 0.45 < max(u) <= 0.5001, (len(u), max(u))
f, n = got["fabric.glb"]
assert n == 60 and f["size"] == (1200, 750, 800), (n, f["size"])
top = {f["col"][i + 3] for i in range(0, len(f["col"]), 4) if 150 < f["col"][i] < 170}
assert top == {14 * 8}, top
f, n = got["scan.glb"]
assert 40000 < n <= 50000 and set(f["col"][3::4]) == {128 + 8 * 8 + 2}, (n, set(f["col"][3::4]))
mixed = 0
for i in range(0, len(f["idx"]), 3):
    us = [f["uv"][2 * f["idx"][i + k]] / 8192 for k in range(3)]
    mixed += min(us) < 0.499 and max(us) > 0.501
assert mixed == 0, mixed
ok("packed (meshopt, quantized) 60 triangles, 1200 x 750 x 800; scaled by 100 "
    "100 m and its own size refused; the transform's u at most %.3f; the fabric "
    "rough 14, not metal, the part 50 m off left out; the scan %d triangles, "
    "rough 8, metal 2, none across its atlas' islands" % (max(u), got["scan.glb"][1]))
cmd("keypress F1", "frames 5", "event fp_elec cam3d -1000 2400 1000 0 40", "frames 10")
shot("glbcompat3d")
PY
python3 -I "$t/p.py" "http://127.0.0.1:$SERVER_PORT" "$t" "$CL" "$SL" 3>&3 ||
	fail "the models' steps ($CL, $SL)"
grep -aq "stack traceback" "$CL" && fail "$(grep -a -m1 -A5 "stack traceback" "$CL")"
grep -aq "ERROR: Failed to compile\|ERROR: Failed to link" "$CL" &&
	fail "$(grep -a -m1 "ERROR: Failed to \(compile\|link\)" "$CL")"
printf 'quit\n' >&3
echo "shots: $t/glb3d.png $t/glb2d.png $t/glbcompat3d.png"
echo "PASS: fp_furniture_glb"
