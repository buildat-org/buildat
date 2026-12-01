#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-01)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/objgroup.lua
# [FP_REVIEW_0814] A plan's rules on what was saved or made before them.
# Plan files written here (main.cpp's PlanFile, cereal's portable binary):
# big.fpplan, 3000 profiles of 200 points, and old.fpplan, its settings
# without el_sym and el_text (from before 0.7.117) and groups of two, two,
# three, four and two boxes on its second layout. A local play run:
#   1. big.fpplan imported: refused by the check budget, at once;
#   2. old.fpplan imported: its settings el_sym 0 and el_text 100 (as it
#      was drawn then, not today's defaults); a group's member set on the
#      first layout alone (fp_objgroup tofloor) refused, the groups kept.
# Then, the save changed with the client gone, settings without el_sym
# and el_text again, the second group's first member on a layout that is
# not there and the third's on the first layout, the fourth's [a, c, d, b]
# a on a layout that is not there and b on the first layout, the fifth
# down to one member; opened again (BUILDAT_FP_PLAN): settings 0 and 100;
# the second's member on the first layout and out of its group, which,
# one left, goes; the third's first member out of it, the two others
# kept; the fourth's a and b out (a tie of two and two, won by c, the
# first not moved), c and d kept; the fifth gone; the first as it was.
#   apps/floorplanner/import_rules_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_import_rules; t=$CHECK_TMP
cd "$here/Build"
check_build
mkdir -p "$t/u/exports"
cat > "$t/p.py" <<'PY'
import math, sqlite3, struct, sys
phase, t = sys.argv[1:3]
SAVE = t + "/u/apps/floorplanner/saves/old/save.sqlite"
def s(b):
    b = b.encode()
    return struct.pack("<Q", len(b)) + b
def i(v):
    return struct.pack("<i", v)
def n(v):
    return struct.pack("<Q", len(v))
def ent(id, type, ints={}, strs={}, lists={}):
    return (i(id) + s(type) + n(ints) + b"".join(s(k) + i(v) for k, v in sorted(ints.items())) +
        n(strs) + b"".join(s(k) + s(v) for k, v in sorted(strs.items())) +
        n(lists) + b"".join(s(k) + n(v) + b"".join(map(i, v)) for k, v in sorted(lists.items())))
def plan_file(path, ents):
    open(path, "wb").write(b"\x01" + s("buildat-floorplan") + i(1) + i(3) + n(ents) +
        b"".join(ents) + n([]) + n([]))
# A stored entity: (1 byte, the archive's endianness) id, type, ints, strs, lists
def unpack(b):
    at = [1]
    def take(k):
        at[0] += k
        return b[at[0] - k:at[0]]
    I = lambda: struct.unpack("<i", take(4))[0]
    N = lambda: struct.unpack("<Q", take(8))[0]
    S = lambda: take(N()).decode()
    e = {"id": I(), "type": S()}
    e["ints"] = {S(): I() for _ in range(N())}
    e["strs"] = {S(): S() for _ in range(N())}
    e["lists"] = {S(): [I() for _ in range(N())] for _ in range(N())}
    return e
def ents():
    db = sqlite3.connect(SAVE)
    r = [unpack(v) for k, v in db.execute("select key, value from store where "
        "store = 'main' and key like 'e/%'")]
    db.close()
    return r
def put(e):
    db = sqlite3.connect(SAVE)
    db.execute("update store set value = ? where store = 'main' and key = ?",
        (b"\x01" + ent(e["id"], e["type"], e["ints"], e["strs"], e["lists"]),
        "e/%d" % e["id"]))
    db.commit()
    db.close()
def of(es, type):
    return sorted((e for e in es if e["type"] == type), key=lambda e: e["id"])

if phase == "files":
    ring = []
    for k in range(200):
        a = 2 * math.pi * k / 200
        ring += [round(1000 * math.cos(a)), round(1000 * math.sin(a))]
    plan_file(t + "/u/exports/big.fpplan", [ent(1, "settings"), ent(2, "layout")] +
        [ent(10 + k, "definition", {"kind": 7, "d": 100}, lists={"pts": ring}) for k in range(3000)])
    plan_file(t + "/u/exports/old.fpplan", [ent(1, "settings"),
        ent(2, "layout", strs={"name": "A"}), ent(3, "layout", strs={"name": "B"}),
        ent(4, "definition", {"kind": 0, "w": 600, "h": 750, "d": 600})] +
        [ent(5 + k, "instance", {"def": 4, "layout": 3, "x": 1000 * k}) for k in range(13)] +
        [ent(18, "objgroup", lists={"members": [5, 6]}),
        ent(19, "objgroup", lists={"members": [7, 8]}),
        ent(20, "objgroup", lists={"members": [9, 10, 11]}),
        ent(21, "objgroup", lists={"members": [12, 13, 14, 15]}),
        ent(22, "objgroup", lists={"members": [16, 17]})])
    sys.exit(0)
es = ents()
st = of(es, "settings")[0]["ints"]
assert (st["el_sym"], st["el_text"]) == (0, 100), st
la, lb = [e["id"] for e in of(es, "layout")]
inst = of(es, "instance")
groups = [e["lists"]["members"] for e in of(es, "objgroup")]
if phase == "imported":
    ids = [e["id"] for e in inst]
    assert [e["ints"]["layout"] for e in inst] == [lb] * 13, inst
    assert groups == [ids[0:2], ids[2:4], ids[4:7], ids[7:11], ids[11:13]], groups
    print("ok: settings el_sym 0 el_text 100 as imported; the groups kept")
    s0 = of(es, "settings")[0]
    del s0["ints"]["el_sym"], s0["ints"]["el_text"]
    put(s0)
    inst[2]["ints"]["layout"] = 999999
    put(inst[2])
    inst[4]["ints"]["layout"] = la
    put(inst[4])
    inst[7]["ints"]["layout"] = 999999
    put(inst[7])
    inst[10]["ints"]["layout"] = la
    put(inst[10])
    g5 = of(es, "objgroup")[4]
    g5["lists"]["members"] = [ids[11]]
    put(g5)
else:
    ids = [e["id"] for e in inst]
    assert [e["ints"]["layout"] for e in inst] == [lb, lb, la, lb, la, lb, lb,
        la, lb, lb, la, lb, lb], inst
    assert groups == [ids[0:2], ids[5:7], ids[8:10]], groups
    print("ok: loaded again: settings el_sym 0 el_text 100; the member put on "
        "the first layout out of its group, which went; a group's first "
        "member alone on another layout out of it, the two others kept; a "
        "tie kept the first not moved; a group of one gone")
PY
python3 -I "$t/p.py" files "$t" || fail "the plan files"
cat > "$t/cmds" <<C
wait_log 60000 Plans:
frames 3
click Button "Import a plan..."
frames 3
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 3
click Button "big.fpplan"
frames 3
click Button "Import"
wait_log 20000 Plan refused:
frames 3
click Button "Back"
frames 3
click Button "Import a plan..."
frames 3
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 3
click Button "old.fpplan"
frames 3
click Button "Import"
wait_log 20000 Entered the plan old
frames 3
click Button "Start editing"
wait_log 5000 Privileges:
frames 3
event fp_objgroup tofloor
wait_log 5000 fp_objgroup tofloor:
quit
C
printf 'wait_log 60000 Entered the plan old\nsync 5000\nquit\n' > "$t/cmds2"
for run in 1 2; do
	c=cmds; [ $run = 2 ] && c=cmds2
	env BUILDAT_FP_NAME=owner $([ $run = 2 ] && echo BUILDAT_FP_PLAN=old) timeout 240 \
		bin/buildat -o launch_ui=launch_menu -w 900x700 -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/$c" > "$t/f$run.log" 2>&1 ||
		fail "drive $run ($t/f$run.log: $(grep -a "Command sequence failed" "$t/f$run.log" | tail -1))"
	if grep -aq "stack traceback\|Crash: SIG" "$t/f$run.log"; then
		fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f$run.log")"
	fi
	if [ $run = 1 ]; then
		r=$(grep -a "Plan refused:" "$t/f1.log" | grep -av "cmdseq\|command:" | head -1)
		[[ $r == *"Too much to check in one edit"* ]] || fail "big.fpplan: $r"
		echo "ok: big.fpplan refused by the check budget: ${r#*Plan refused: }"
		r=$(grep -a "fp_objgroup tofloor:" "$t/f1.log" | grep -av "cmdseq\|command:" | head -1)
		[[ $r == *"A group's objects are on one floor"* ]] || fail "the move: $r"
		echo "ok: a group's member alone on another layout refused: ${r#*tofloor: }"
		python3 -I "$t/p.py" imported "$t" || fail "old.fpplan imported ($t/f1.log)"
	else
		python3 -I "$t/p.py" loaded "$t" || fail "old opened again ($t/f2.log)"
	fi
done
echo "PASS: old settings' look, groups and the check budget kept on import and load"
