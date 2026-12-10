#!/bin/bash
# tier: full
# cost: ~2 min (2026-12-05)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/electrical.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/agent.lua
# [FP_EL_SIGNAL_NAMES] Kept signal names, on electrical_check.sh's case
# (letters A-D: the living room's two 2-way groups, the kitchen's, the
# desks'). The kitchen's automatic C kept by the switch box panel's Keep;
# then a third living room lamp switched alone on circuit 1 (a group
# derived before the kitchen's, which would have taken C) and the
# kitchen's switch down to one lamp: its runs still S(C). The desks' group
# named M1 by typing in its gang's field; the living room's groups M10
# and M2 by SW W's two fields, each written to SW E's gang too (one
# batch); the legend sorted A*, C, M1, M2, M10 (numbers in numeric order),
# "*" on the automatic one and its "*:" line; M1 and M10 not warned of
# (no label shared). By an agent's edits Living A named M and made
# parallel: warned of beside M1 and M2 (S(M1) its output 1 or the desks'),
# then put back. Living C kept as A2 by an agent: every group
# kept, no "*:" line. M1 released by clearing the field: the desks
# automatic again, B (A2 keeps A off). By an agent's edits the kitchen
# given M2 too and SW E's second gang's name taken away: the warnings (a
# name kept twice, a group's outputs disagreeing, naming SW E) and the
# legend's "-- name used twice"; SW E's panel shows "M2 (the group's)".
# The server refusing a parenthesis, a name past 8 characters, more names
# than gangs, a "*" and a space; accepting Ä1 and eight Ä (16 bytes),
# then M2 again. Living C renamed "Kitchen 1" as the
# kitchen's lamp is: each group's wires keep its own name. SW W down to one
# gang: its second name dropped; back to two and a name kept on the gang
# that controls nothing: shown "(controls nothing)", cleared by its field.
# The panel refusing a comma, a "*", a space and 9 characters. The plan
# exported and imported on a server by alice: the same names, labels,
# warnings and legend; its get_derived (MCP) group_legend the legend's
# lines. Shots (KEEP_TMP=1 keeps them): the panel before and after Keep,
# SW W's two fields, the legend, SW E's group's name, the gang that
# controls nothing. [FP_MULTI_BOARD] Then an Annex building: automatic
# letters from A in it, M2 kept there too with no warning, the legend by
# building.
#   apps/floorplanner/electrical_signal_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_elec_signal; t=$CHECK_TMP
trap check_cleanup EXIT
cd "$here/Build"
check_build
# The properties panel's field showing $1 near y $2, its text replaced by
# $3 (none: cleared)
field() {
	echo "click LineEdit \"$1\" 1490 $2"; echo "frames 3"; echo "keypress End"
	echo "keydown shift"; echo "keypress Home"; echo "keyup shift"
	if [ -n "$3" ]; then echo "text $3"; else echo "keypress BackSpace"; fi
	echo "keypress Return"
}
# The selected switch box's Gangs dropdown set to $1
gangs() {
	echo "click DropDownList \"*\" 1310 629"; echo "wait_log 3000 dropdown_"
	echo "frames 5"; echo "click Text \"$1\""; echo "sync 5000"; echo "frames 5"
}
# An agent's edit: sigset (a box's signals) or signame (its name),
# "<box>=<v>"; $3 ":" waits for a refusal
agent() {
	echo "event fp_elec $1 $2"; echo "wait_log 5000 fp elec: $1 $2${3:-}"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_elec viewset el_sym 0
wait_log 5000 fp elec: viewset el_sym 0
event fp_elec viewset el_text 100
wait_log 5000 fp elec: viewset el_text 100
event fp_elec viewset el_labels 129
wait_log 5000 fp elec: viewset el_labels 129
C
	for w in "0 0 9000 0" "0 0 0 7000" "6000 0 6000 7000" "9000 0 9000 4000" \
			"0 7000 6000 7000" "0 4000 9000 4000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	cat <<C
event fp_elec case
wait_log 10000 fp elec: case
sync 5000
event fp_elec view 7000 3500 10000 select
frames 5
event fp_elec sigdump first
event fp_elec pick SW K
frames 5
screenshot $t/keep.png
click Button "Keep"
wait_log 5000 fp elec: signal name C kept done
sync 5000
frames 5
screenshot $t/kept.png
event fp_elec sigdump keep
event fp_elec sigadd
wait_log 10000 fp elec: sigadd
sync 5000
event fp_elec sigdump moved
event fp_elec pick SW S
frames 5
C
	field "" 737 M1
	cat <<C
wait_log 5000 fp elec: signal name M1 kept done
sync 5000
event fp_elec pick SW W
frames 5
screenshot $t/two.png
C
	field "" 737 M10
	cat <<C
wait_log 5000 fp elec: signal name M10 kept done
sync 5000
frames 5
C
	field "" 870 M2
	cat <<C
wait_log 5000 fp elec: signal name M2 kept done
sync 5000
event fp_elec view 11300 4600 5000 select
frames 5
screenshot $t/legend.png
event fp_elec sigdump named
C
	agent sigmode "SW W=2"
	agent sigset "SW W=M,M2"
	agent sigset "SW E=M,M2"
	echo "sync 5000"; echo "event fp_elec sigdump collide"
	agent sigset "SW W=M10,M2"
	agent sigset "SW E=M10,M2"
	agent sigmode "SW W=0"
	echo "sync 5000"
	agent sigset "SW N=A2"
	cat <<C
sync 5000
event fp_elec sigdump allkept
event fp_elec pick SW S
frames 5
C
	field "M1" 737 ""
	cat <<C
wait_log 5000 fp elec: signal name released done
sync 5000
event fp_elec sigdump released
C
	agent sigset "SW K=M2"
	agent sigset "SW E=M10"
	cat <<C
sync 5000
event fp_elec view 11300 4600 5000 select
frames 5
screenshot $t/twice.png
event fp_elec sigdump twice
event fp_elec pick SW E
frames 5
screenshot $t/group.png
C
	for v in "A(1" ABCDEFGHI "M2,K3" "A*1" "A 1"; do agent sigset "SW K=$v" :; done
	for v in Ä1 ÄÄÄÄÄÄÄÄ M2; do agent sigset "SW K=$v"; done
	agent signame "Living C=Kitchen 1"
	cat <<C
sync 5000
event fp_elec sigdump same
event fp_elec pick SW W
frames 5
C
	gangs "one switch"
	echo "event fp_elec sigdump trim"
	gangs "two (two-gang)"
	agent sigset "SW W=M10,Q"
	cat <<C
sync 5000
frames 5
screenshot $t/nothing.png
C
	field "Q" 870 ""
	cat <<C
wait_log 5000 fp elec: signal name released done
sync 5000
event fp_elec pick SW S
frames 5
C
	for v in "M,1" "M*1" "M 1" ABCDEFGHI; do field "" 737 "$v"; echo "frames 3"; done
	cat <<C
event fp_elec sigdump final
event fp_elec export
wait_log 10000 Exported to
event fp_elec sigannex make
wait_log 5000 fp elec: sigannex
sync 5000
event fp_elec sigannex log
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=sig timeout 240 bin/buildat \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
# The export imported on a server by alice (first_admin) on its plans
# page; then get_derived by MCP, signed in as a web agent's tool does
mkdir -p "$t/srv" "$t/cu/exports"
echo "name alice alicepass12" > "$t/srv/first_admin"
cp "$t/u/exports/sig.fpplan" "$t/cu/exports/" || fail "no export ($t/f.log)"
SL=$t/srv.log
start_server "$SL" "Listening at" 300 auto bin/buildat_server \
	-m ../apps/floorplanner -D "$t/srv" -l 3 || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
cat > "$t/cmds2" <<C
wait_log 60000 Plans:
wait_log_any 30000 server window: the page ntfy
frames 3
click Button "Don't add"
wait_log 5000 server window: closed
frames 5
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "sig.fpplan"
frames 5
click Button "Import"
wait_log 60000 Entered the plan
sync 5000
event fp_elec view 7000 3500 10000 select
event fp_elec viewset el_labels 129
wait_log 5000 fp elec: viewset el_labels 129
event fp_elec sigdump imported
quit
C
BUILDAT_FP_NAME=alice BUILDAT_FP_PASSWORD=alicepass12 timeout 240 bin/buildat \
	-o launch_ui=launch_menu -w 1600x900 -l 3 -o sound_mute=1 -C "$t/c2" \
	-D "$t/cu" -s 127.0.0.1:$SERVER_PORT -c @"$t/cmds2" > "$t/f2.log" 2>&1 ||
	fail "the import ($t/f2.log: $(grep -a "Command sequence failed" "$t/f2.log" | tail -1))"
python3 -I - "http://127.0.0.1:$SERVER_PORT" > "$t/derived.json" <<'PY' ||
import base64, hashlib, json, re, secrets, sys, time
import urllib.error, urllib.parse, urllib.request
B = sys.argv[1]
MCP, REDIR = B + "/api/v1/mcp", "http://127.0.0.1:9/cb"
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
s, b, h = req("POST", B + "/api/v1/oauth/register", json.dumps({
    "redirect_uris": [REDIR], "client_name": "fp check",
    "grant_types": ["authorization_code"], "response_types": ["code"],
    "token_endpoint_auth_method": "none"}).encode(), {"Content-Type": "application/json"})
assert s == 201, (s, b)
cid = json.loads(b)["client_id"]
v = secrets.token_urlsafe(48)
ch = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).decode().rstrip("=")
s, b, h = req("GET", B + "/api/v1/oauth/authorize?" + urllib.parse.urlencode({
    "response_type": "code", "client_id": cid, "redirect_uri": REDIR, "state": "s",
    "code_challenge": ch, "code_challenge_method": "S256", "scope": "builder",
    "resource": MCP}))
assert s == 200, (s, b[:2000])
rid = re.search(r'name="rid" value="([0-9a-f]{32})"', b).group(1)
s, b, h = req("POST", B + "/api/v1/oauth/authorize", {"rid": rid, "name": "alice",
    "password": "alicepass12", "action": "allow"}, {"Origin": B})
if s == 200 and 'name="host"' in b:
    # An admin's step after the sign-in
    s, b, h = req("POST", B + "/api/v1/oauth/authorize", {"rid": rid,
        "action": "allow"}, {"Origin": B})
assert s == 303, (s, b[:2000])
code = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)["code"][0]
s, b, h = req("POST", B + "/api/v1/oauth/token", {"grant_type": "authorization_code",
    "code": code, "redirect_uri": REDIR, "code_verifier": v, "client_id": cid})
assert s == 200, (s, b)
tok = json.loads(b)["access_token"]
def call(name, args):
    # (the camera's first calls may say to call again while it starts)
    for i in range(120):
        s, b, h = req("POST", MCP, json.dumps({"jsonrpc": "2.0", "id": i + 1,
            "method": "tools/call", "params": {"name": name, "arguments": args}}).encode(),
            {"Content-Type": "application/json", "Accept":
            "application/json, text/event-stream", "Authorization": "Bearer " + tok})
        assert s == 200, (name, s, b)
        r = json.loads(b)["result"]
        text = r["content"][0]["text"]
        if not re.match(r"(Still|The server's camera is starting)", text):
            break
        time.sleep(0.5)
    assert not r["isError"], (name, text[:1500])
    return text
plans = [p["name"] for p in json.loads(call("list_plans", {}))]
assert len(plans) == 1, plans
print(call("get_derived", {"plan": plans[0]}))
PY
	fail "get_derived ($SL)"
python3 -I - "$t/f.log" "$t/f2.log" "$t/derived.json" <<'PY' || fail "the names ($t/f.log)"
import sys, re, json
log = open(sys.argv[1], encoding="utf-8", errors="replace").read() + open(sys.argv[2],
	encoding="utf-8", errors="replace").read()
def dump(tag):
	got = re.findall(r"fp elec sig " + tag + r": ([^\n]*)", log)
	assert got and got[-1] == "end", (tag, got)
	return got
def legend(tag):
	# (the group lines, not the circuits' after them nor the flush sample's)
	return [l[7:] for l in dump(tag) if l.startswith("legend ") and
			not re.match(r"legend \d+: .*\((\d+ A, .*|CAT5E)\)$", l) and
			not l.startswith("legend filled: ")]
def has(tag, *lines):
	for l in lines:
		assert l in dump(tag), (tag, l, dump(tag))
def warnings(tag):
	return sorted(l for l in dump(tag) if l.startswith("warning"))
AUTO = "*: not kept, may change"
# The case's letters, all automatic, in derivation order
assert legend("first") == ["A*: Living A (SW W, SW E)", "B*: Living B (SW W, SW E)",
	"C*: Kitchen 1 + Kitchen 2 (SW K)", "D*: Desk 1 + Desk 2 (SW S)", AUTO], legend("first")
# Keep: the kitchen's C written to SW K, no "*"
has("keep", "signals SW K: 'C'", "group C kept: Kitchen 1 + Kitchen 2",
	"run KJ-SW K: L1 S(C)", "run KJ-Kitchen 1: PE N S(C)")
assert "C: Kitchen 1 + Kitchen 2 (SW K)" in legend("keep"), legend("keep")
# A group derived before it (circuit 1's Living C) and the kitchen's loads
# changed: its signals stay C; Living C skips the kept C
has("moved", "group C kept: Kitchen 1", "run KJ-SW K: L1 S(C)",
	"run KJ-Kitchen 1: PE N S(C)", "run KJ-Kitchen 2: PE N L1",
	"group D auto: Living C", "run Living C-SW N: L1 S(D)", "group E auto: Desk 1 + Desk 2")
assert not [l for l in dump("moved") if re.match(r"run KJ-.*\(D\)", l)], dump("moved")
# Typed names: SW S's M1; SW W's fields M10 and M2, written to SW E's
# gangs too; the legend by name, numbers in numeric order; M1 and M10 not
# warned of (no wire of one has a label of the other)
has("named", "signals SW S: 'M1'", "signals SW W: 'M10,M2'", "signals SW E: 'M10,M2'",
	"run SJ-SW S: L1 S(M1)", "run Living B-SW E: 2T(M10) 2T(M2) S(M10) S(M2)")
assert legend("named") == ["A*: Living C (SW N)", "C: Kitchen 1 (SW K)",
	"M1: Desk 1 + Desk 2 (SW S)", "M2: Living B (SW W, SW E)",
	"M10: Living A (SW W, SW E)", AUTO], legend("named")
assert warnings("named") == [], warnings("named")
# Living A kept as M and parallel (its 2 outputs S(M1), S(M2)): the desks'
# M1 and Living B's M2 share a label with it
assert warnings("collide") == ["warning Names M and M1: S(M1) may mean either",
	"warning Names M and M2: S(M2) may mean either"], warnings("collide")
# Every group kept: no "*" and no "*:" line
assert legend("allkept") == ["A2: Living C (SW N)", "C: Kitchen 1 (SW K)",
	"M1: Desk 1 + Desk 2 (SW S)", "M2: Living B (SW W, SW E)",
	"M10: Living A (SW W, SW E)"], legend("allkept")
# Released: the desks automatic again, B: A is kept off by the kept A2
has("released", "signals SW S: ''", "group A2 kept: Living C",
	"group B auto: Desk 1 + Desk 2", "run SJ-SW S: L1 S(B)")
# Twice and partly named: warned (the box lacking the name named), marked
# in the legend
assert warnings("twice") == ["warning Group 'Living B': its outputs keep different "
	"signal names (M2, none), M2 used, missing on SW E",
	"warning Signal name M2 kept by groups 'Living B', 'Kitchen 1'"], warnings("twice")
has("twice", "signals SW E: 'M10'", "run Living B-SW E: 2T(M10) 2T(M2) S(M10) S(M2)")
assert legend("twice") == ["A2: Living C (SW N)", "B*: Desk 1 + Desk 2 (SW S)",
	"M2: Kitchen 1 (SW K) -- name used twice",
	"M2: Living B (SW W, SW E) -- name used twice",
	"M10: Living A (SW W, SW E)", AUTO], legend("twice")
# The server's refusals
WHY = "A signal name is up to 8 characters, no parentheses, \"*\" or spaces"
for v, why in (("A(1", WHY), ("ABCDEFGHI", WHY), ("A*1", WHY), ("A 1", WHY),
		("M2,K3", "A box has one signal name an output at most")):
	assert re.search(r"fp elec: sigset SW K=" + re.escape(v) + ": " + re.escape(why), log), v
# Multi-byte names counted by characters: 8 of them (16 bytes) accepted
for v in ("Ä1", "ÄÄÄÄÄÄÄÄ"):
	assert "fp elec: sigset SW K=" + v + " done" in log, v
# Two groups' loads of one name: each group's wires its own name
has("same", "group A2 kept: Kitchen 1", "group M2 kept: Kitchen 1",
	"run Kitchen 1-SW N: L1 S(A2)", "run KJ-SW K: L1 S(M2)", "run KJ-Kitchen 1: PE N S(M2)")
# One gang fewer: its name dropped; Living B now SW E's alone, unnamed
has("trim", "signals SW W: 'M10'", "signals SW E: 'M10'")
assert [l for l in dump("trim") if re.match(r"group \S+ auto: Living B$", l)], dump("trim")
# The name on a gang that controls nothing cleared by its field; the
# panel's refusals, nothing written
has("final", "signals SW W: 'M10'", "signals SW S: ''")
for v in ("M,1", "M*1", "M 1", "ABCDEFGHI"):
	assert "fp notice: error: Signal name " + v + " not kept: up to 8 characters" in log, v
# The import the same; get_derived's group_legend the legend drawn
assert dump("imported") == dump("final"), (dump("imported"), dump("final"))
dv = json.load(open(sys.argv[3]))["electrical"]
assert dv["group_legend"] == legend("imported"), (dv["group_legend"], legend("imported"))
assert sorted((g["letter"], g["kept"]) for g in dv["groups"]) == sorted(
	(l.split(" ")[1], l.split(" ")[2] == "kept:") for l in dump("imported")
	if l.startswith("group ")), dv["groups"]
# [FP_MULTI_BOARD] An Annex building: its automatic letters from A again
# (A2 keeps A off only in the first), M2 kept there too with no warning;
# the legend by building
ann = re.findall(r"fp elec sigannex: ([^\n]*)", log)
assert ann and ann[-1] == "end", ann
lg = [l[7:] for l in ann if l.startswith("legend ")]
assert "fp elec: sigannex done" in log, "the annex"
assert lg[:3] == ["Annex:", "A*: AL2 (ASW2)", "M2: AL1 (ASW1)"] and lg[3] == "Building:" and \
	lg[4:] == legend("final"), (lg, legend("final"))
assert sorted("warning " + l[8:] for l in ann if l.startswith("warning ")) == \
	warnings("final"), (ann, warnings("final"))
print("kept through a group added before it and its loads changed; typed, written "
	"to a group, released; every group kept; A2 keeping A off; the legend sorted "
	"and marked; the warnings; the refusals; two loads of one name; the gang trim; "
	"the import; get_derived")
PY
grep -aq "stack traceback" "$t/f.log" "$t/f2.log" && fail "$(grep -a -m1 -A5 "stack traceback" "$t/f.log" "$t/f2.log")"
echo "PASS: signal names kept, typed, released and warned of; the legend; the export; get_derived"
if [ -n "${KEEP_TMP:-}" ]; then echo "shots: $t/keep.png $t/kept.png $t/two.png $t/legend.png $t/twice.png $t/group.png $t/nothing.png"; fi
