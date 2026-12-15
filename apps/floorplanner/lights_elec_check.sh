#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-05)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/objgroup.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/tool_electrical_check.lua apps/floorplanner/main/plan.h
# [FP_LIGHTS_ELEC] The old Switch objects into the electrical model. A
# plan of a 6 x 4 m room is made, quit, and old-style lamps and switches
# written into its save as an older build left them (and into an export
# of it, as an old .fpplan): three lamps (one off), S1 switching L1 and
# L2, S2 and S3 both L3, S4 L2. Loaded, and the file imported into
# another user directory, both give: a surface switch box at each
# switch's wall spot (its middle's height, its face), one ceiling box at
# each lamp linked to it, each switch's gang controlling its lamps' boxes
# (S2 and S3 so one 2-way group), no Switch definition left, the lamps'
# states kept. Walking, E pointed at each switch box toggles its lamps
# (off if any is on), with no circuit in the plan; S1 made two-gang, each
# half its own lamp. The Electrical view warns of the boxes on no circuit
# and logs no Lua error. Shots, at night: walking at S3 with every lamp
# off and with L3 on; the Electrical view with a ceiling box selected.
# [FP_LAMP_BOXES] Then lamps linked by clicks to a device box, an outlet
# and (a group's, by its frame) a ceiling box, switched; one lamp of the
# group alone by Alt+click; lamps dropped by a role change and by the
# Outlets dropdown (undone), refused by the server at a data outlet
# (step 5); device_panel.png the device box's panel, outlet_panel.png
# the outlet's.
# [FP_PROFILE_LAMP] Step 6: profiles of the lamp material, an L alone and
# a U in a group with a box of no material, each linked to a ceiling box
# by Link lamps (the group by its box), walked to and E pressed: on, a
# light at the L's centroid (the U's within its outline, its centroid
# being outside) and its mesh not tinted unlit; off, neither. The group
# has a second lamp profile, of a lamp entry twice as bright: both on,
# one light at their points' middle, of its brightness, none at each;
# it follows a drag of the group and of the U alone; the second one off,
# one light at the U's point. Furniture of the lamp material the same as
# a profile, its light at its middle. The plan's other lamps off first;
# shots prof_off.png and prof_on.png (P1), at night.
#   apps/floorplanner/lights_elec_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_lights_elec; t=$CHECK_TMP
trap check_cleanup EXIT
run() { # <user dir> <cmds> <log> [plan]
	env BUILDAT_FP_NAME=owner ${4:+BUILDAT_FP_PLAN=$4} timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$1" -a app/floorplanner/play -c @"$2" > "$3" 2>&1 ||
		fail "the drive ($3: $(grep -a "Command sequence failed" "$3" | tail -1))"
}
# 1. The room, exported
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
C
	for w in "0 0 6000 0" "6000 0 6000 4000" "6000 4000 0 4000" "0 4000 0 0"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	# Its floor and ceiling, and its plafond lamp (3000, 2000), which
	# becomes L2
	cat <<C
event fp_room 0 0 6000 4000
sync 5000
event fp_elec export
wait_log 10000 Exported to
quit
C
} > "$t/1.cmds"
run "$t/u" "$t/1.cmds" "$t/1.log" lights
# 2. The old switches and lamps, into the save and into an old file
mkdir -p "$t/u2/exports"
python3 -I - "$t/u/exports/lights.fpplan" "$t/u2/exports/old.fpplan" "$t/u" <<'PY' ||
import sys, struct, sqlite3, glob, os
class R:
	def __init__(s, b): s.b, s.p = b, 0
	def take(s, n):
		v = s.b[s.p:s.p + n]; s.p += n; return v
	def i32(s): return struct.unpack("<i", s.take(4))[0]
	def u64(s): return struct.unpack("<Q", s.take(8))[0]
	def str(s): return s.take(s.u64()).decode()
def ent(r):
	e = {"id": r.i32(), "type": r.str()}
	e["ints"] = {}
	for _ in range(r.u64()):
		k = r.str(); e["ints"][k] = r.i32()
	e["strs"] = {}
	for _ in range(r.u64()):
		k = r.str(); e["strs"][k] = r.str()
	e["lists"] = {}
	for _ in range(r.u64()):
		k = r.str(); n = r.u64()
		e["lists"][k] = list(struct.unpack("<%di" % n, r.take(4 * n)))
	return e
def u64(v): return struct.pack("<Q", v)
def s(v): v = v.encode(); return u64(len(v)) + v
def went(e):
	b = struct.pack("<i", e["id"]) + s(e["type"]) + u64(len(e["ints"]))
	for k in sorted(e["ints"]): b += s(k) + struct.pack("<i", e["ints"][k])
	b += u64(len(e["strs"]))
	for k in sorted(e["strs"]): b += s(k) + s(e["strs"][k])
	b += u64(len(e["lists"]))
	for k in sorted(e["lists"]):
		l = e["lists"][k]; b += s(k) + u64(len(l)) + struct.pack("<%di" % len(l), *l)
	return b
r = R(open(sys.argv[1], "rb").read())
assert r.take(1) == b"\x01"
magic, fmt, schema = r.str(), r.i32(), r.i32()
ents = [ent(r) for _ in range(r.u64())]
rest = r.b[r.p:]
assert magic == "buildat-floorplan" and schema == 3, (magic, schema)
assert not any("lamps" in e["lists"] for e in ents), "a lamps list on an instance"
layout = [e for e in ents if e["type"] == "layout"][0]["id"]
nodes = {e["id"]: e["ints"] for e in ents if e["type"] == "node"}
walls = {}
for e in ents:
	if e["type"] == "wall":
		a, b = nodes[e["ints"]["a"]], nodes[e["ints"]["b"]]
		walls[(a["x"], a["z"], b["x"], b["z"])] = e["id"]
nid = max(e["id"] for e in ents) + 1
new = []
def make(type, ints, lists={}):
	global nid
	e = {"id": nid, "type": type, "ints": ints, "strs": {}, "lists": lists}
	nid += 1; new.append(e); return e["id"]
lampmat = make("palette", {"kind": 4, "base": 0xffffff, "color": 0xffffff})
new[-1]["strs"]["name"] = "Old lamp"
lampdef = make("definition", {"kind": 0, "w": 300, "h": 60, "d": 300, "mat": lampmat})
inst = lambda x, z, on: make("instance", {"def": lampdef, "layout": layout, "x": x,
	"z": z, "align": 1, "offset": 0, "on": on}, {"lamps": []})
L1, L3 = inst(1500, 2000, 1), inst(4500, 2000, 1)
# The room's lamp, switched off as an old build saved it
pal = {e["id"] for e in ents if e["type"] == "palette" and e["ints"].get("kind") == 4}
defs = {e["id"] for e in ents if e["type"] == "definition" and e["ints"].get("mat") in pal}
old = [e for e in ents if e["type"] == "instance" and e["ints"]["def"] in defs]
assert len(old) == 1 and (old[0]["ints"]["x"], old[0]["ints"]["z"]) == (3000, 2000), old
old[0]["ints"]["on"] = 0
old[0]["lists"]["lamps"] = []
L2 = old[0]["id"]
swdef = make("definition", {"kind": 5, "w": 80, "h": 80, "d": 10})
def switch(wall, along, flip, lamps):
	return make("instance", {"def": swdef, "layout": layout, "host": walls[wall],
		"along": along, "sill": 1010, "flip": flip}, {"lamps": lamps})
# The walls run counter-clockwise (south, east, north, west): their left
# faces (flip 0) are inside
S1 = switch((0, 0, 6000, 0), 1000, 0, [L1, L2])
S2 = switch((6000, 0, 6000, 4000), 2000, 0, [L3])
S3 = switch((6000, 4000, 0, 4000), 1000, 0, [L3])
S4 = switch((0, 4000, 0, 0), 2000, 0, [L2])
# The save, as an older build wrote it (this schema, lamps lists)
for path in glob.glob(sys.argv[3] + "/**/*", recursive=True):
	if not os.path.isfile(path):
		continue
	with open(path, "rb") as f:
		if f.read(16) != b"SQLite format 3\x00":
			continue
	db = sqlite3.connect(path)
	keys = [k for (k,) in db.execute("SELECT key FROM store WHERE store = 'main' AND key LIKE 'e/%'")]
	if len(keys) < 5:
		db.close(); continue
	for e in new + old:
		db.execute("INSERT OR REPLACE INTO store VALUES ('main', ?, ?)",
				("e/%d" % e["id"], b"\x01" + went(e)))
	db.commit(); db.close()
	print("save:", path)
	break
else:
	sys.exit("no save of the plan")
out = b"\x01" + s(magic) + struct.pack("<ii", fmt, schema) + u64(len(ents) + len(new))
for e in ents + new: out += went(e)
open(sys.argv[2], "wb").write(out + rest)
print("lamps", L1, L2, L3, "switches", S1, S2, S3, S4)
PY
	fail "the old switches not written"
# 3. Loaded: migrated; walking E on each switch; S1 two-gang; Electrical
look() { # <box> <gang>
	echo "event fp_elec lightface $1 $2"; echo "frames 5"; echo "mouse_pos 800 450"
	echo "frames 3"
}
press() { echo "keypress e"; echo "sync 5000"; echo "frames 5"; }
face() { look "$1" "$2"; press; }
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_elec lights loaded
event fp_elec viewset minute 1380
sync 5000
C
	face sw1 1; face sw2 1; look sw3 1
	echo "screenshot $t/walk_off.png"
	press
	echo "screenshot $t/walk_on.png"
	face sw4 1
	cat <<C
event fp_elec lights after1
event fp_elec lightset sw1 2 c1 c2
wait_log 5000 fp elec: lightset
sync 5000
C
	face sw1 2; face sw1 1
	cat <<C
event fp_elec lights after2
event fp_elec electrical 1
event fp_elec view 3000 2000 5000 select
event fp_elec lightpick c2
frames 10
screenshot $t/electrical.png
event fp_elec warnings elec
event fp_elec lights elec
quit
C
} > "$t/2.cmds"
run "$t/u" "$t/2.cmds" "$t/2.log" lights
# 4. The old file imported
cat > "$t/3.cmds" <<C
wait_log 60000 Plans:
frames 10
click Button "Import a plan..."
frames 5
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 5
click Button "old.fpplan"
frames 5
click Button "Import"
wait_log 60000 Entered the plan
sync 5000
event fp_elec lights imported
quit
C
run "$t/u2" "$t/3.cmds" "$t/3.log"
# 5. [FP_LAMP_BOXES] Lamps at a device box and an outlet, and a group as
# one lamp: each linked by a click in the plan's middle on it (the view
# centred there), with the box's panel's Link lamps; the group's frame
# clicked links its two lamps, again unlinks them, a third time links;
# the two-gang switch walked to, E on each half; a right click on the
# frame turns both of its lamps on (the hint naming the frame and its
# group's 2 lamps before). Then an Alt+click links G1 alone to the device
# box, whose role made a switch box's drops its lamps and ends the
# linking; the server refuses an outlet with lamps turned data, which
# the Outlets dropdown does with its lamps cleared, and Ctrl+Z undoes
link() { # <x> <z> <box>
	echo "event fp_elec view $1 $2 3000 select"; echo "event fp_elec lightpick $3"
	echo "frames 5"; echo 'click Button "Link lamps: click them"'; echo "frames 3"
}
at_mid() { # <button>
	echo "mouse_pos 800 450"; echo "frames 3"; echo "mouse_down $1"; echo "frames 2"
	echo "mouse_up $1"; echo "sync 5000"; echo "frames 3"
}
pick() { # <x> <y> <item>: the panel's dropdown nearest x y, its item
	echo "click DropDownList \"*\" $1 $2"; echo "wait_log 3000 dropdown_"
	echo "frames 5"; echo "click Text \"$3\""; echo "sync 5000"; echo "frames 5"
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_elec lampobjs
wait_log 5000 fp elec: lampobjs
event fp_elec lampcase
wait_log 5000 fp elec: lampcase
sync 5000
C
	link 400 1000 LBdev; at_mid left; echo "screenshot $t/device_panel.png"
	link 5400 3000 LBout; at_mid left
	link 1500 3000 LBceil; echo "mouse_pos 800 450"; echo "frames 3"
	echo "event fp_elec lampstate frame"; echo "event fp_elec hover linkframe"
	at_mid left; echo "event fp_elec lampstate linked"
	# (apart, not a double click on the frame)
	echo "delay 500"; at_mid left; echo "event fp_elec lampstate unlinked"
	echo "delay 500"; at_mid left; echo 'click Button "Done linking"'; echo "frames 3"
	face LBsw 1; face LBsw 2
	echo "event fp_elec lampstate switched"
	echo "event fp_elec view 1500 3000 3000 select"
	echo "event fp_elec electrical 0"; echo "frames 3"
	at_mid right; echo "event fp_elec lampstate used"
	# Alt+click: G1 alone to the device box; then its role to a switch
	# box, linking still on: its lamps dropped, the linking ended
	echo "event fp_elec electrical 1"; link 900 3000 LBdev
	echo "keydown alt"; echo "mouse_pos 800 450"; echo "frames 3"
	echo "event fp_elec lampstate althover"; at_mid left; echo "keyup alt"
	echo "event fp_elec lampstate alt"
	pick 1400 204 "Switch box"; echo "event fp_elec lampstate role"
	# The server refuses a data outlet with lamps; the Outlets dropdown
	# to RJ45 clears them, Ctrl+Z brings them back
	echo "event fp_elec lampraw LBout"; echo "wait_log 5000 fp elec: lampraw LBout:"
	echo "event fp_elec lightpick LBout"; echo "frames 5"
	echo "screenshot $t/outlet_panel.png"
	pick 1400 630 RJ45; echo "event fp_elec lampstate data"
	printf 'keydown ctrl\nframes 2\nkeypress Z\nframes 2\nkeyup ctrl\nsync 5000\nframes 3\n'
	echo "event fp_elec lampstate undone"
	echo "quit"
} > "$t/5.cmds"
run "$t/u" "$t/5.cmds" "$t/5.log" lights
python3 -I - "$t/5.log" <<'PY' || fail "lamps at device boxes, outlets and groups ($t/5.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
bad = [m.group(0)[:200] for m in re.finditer(r".*(stack traceback|attempt to |Lua error|\.lua:\d+:).*", log)]
got = dict(re.findall(r"fp lights lampstate (\w+): (.*)", log))
want = {"linked": "LBdev=WL LBout=FL LBsw= LBceil=G1,G2 on=",
	"unlinked": "LBdev=WL LBout=FL LBsw= LBceil= on=",
	"switched": "LBdev=WL LBout=FL LBsw= LBceil=G1,G2 on=FL,WL",
	"used": "LBdev=WL LBout=FL LBsw= LBceil=G1,G2 on=FL,G1,G2,WL",
	"alt": "LBdev=G1,WL LBout=FL LBsw= LBceil=G1,G2 on=FL,G1,G2,WL",
	"role": "LBdev= LBout=FL LBsw= LBceil=G1,G2 on=FL,G1,G2,WL",
	"data": "LBdev= LBout= LBsw= LBceil=G1,G2 on=FL,G1,G2,WL",
	"undone": "LBdev= LBout=FL LBsw= LBceil=G1,G2 on=FL,G1,G2,WL"}
for k, v in want.items():
	if got.get(k) != v:
		bad.append("%s: %s, not %s" % (k, got.get(k), v))
# The hints: the frame pointed at, its group's two lamps; with Alt, G1
# alone; linking ended by the role change
hint = dict(re.findall(r"fp lights lamphint (\w+): (.*)", log))
for k, v in (("frame", "linking=LBceil left=link the 2 lamps of box F's group to "),
		("althover", "linking=LBdev left=link box G1 to "), ("role", "linking= left=")):
	if not hint.get(k, "").startswith(v):
		bad.append("hint %s: %s, not %s..." % (k, hint.get(k), v))
# [FP_HOVER_CONSISTENT] the lamp a click links, green
if not re.search(r"fp elec hover linkframe: hl \[[^\]]*instance place", log):
	bad.append("linking hover: %s" % re.findall(r"fp elec hover linkframe: [^\n]*", log))
if not re.search(r"fp elec: lampraw LBout: .*lamps", log):
	bad.append("the data outlet with lamps not refused")
presses = re.findall(r"fp switch \d+ gang (\d): lamps (\d*)", log)
if len(presses) != 2 or [p[0] for p in presses] != ["1", "2"] or not all(p[1] for p in presses):
	bad.append("presses %s" % presses)
if bad:
	print("\n".join(bad))
	sys.exit(1)
print("ok: lamps at a device box, an outlet and a group")
PY
python3 -I - "$t/2.log" "$t/3.log" <<'PY' || fail "the migration or the switching ($t/2.log, $t/3.log)"
import sys, re
logs = [open(p, errors="replace").read() for p in sys.argv[1:]]
bad = []
for i, log in enumerate(logs):
	for m in re.finditer(r".*(stack traceback|attempt to |Lua error|\.lua:\d+:).*", log):
		bad.append("log %d: %s" % (i + 2, m.group(0)[:200]))
def dump(log, tag):
	boxes, lamps, other = {}, {}, []
	for line in re.findall(r"fp lights %s: (.*)" % tag, log):
		m = re.match(r"box (\d+) role (\d+) wall (\d+) along (-?\d+) side (\d) height (\d+) "
				r"x (-?\d+) z (-?\d+) surface (\d) gangs (\d+) c1 (\S*) c2 (\S*) lamps (\S*)", line)
		if m:
			g = m.groups()
			ids = lambda s: [int(v) for v in s.split(",") if v]
			boxes[int(g[0])] = {"role": int(g[1]), "wall": int(g[2]), "along": int(g[3]),
				"side": int(g[4]), "height": int(g[5]), "x": int(g[6]), "z": int(g[7]),
				"surface": int(g[8]), "gangs": int(g[9]), "c1": ids(g[10]), "c2": ids(g[11]),
				"lamps": ids(g[12])}
			continue
		m = re.match(r"lamp (\d+) on (\d) lit (\S+) at (-?\d+) (-?\d+)", line)
		if m:
			lamps[int(m.group(1))] = {"on": int(m.group(2)), "x": int(m.group(4)),
				"z": int(m.group(5))}
			continue
		other.append(line)
	return boxes, lamps, other
def structure(log, tag):
	"""The migrated boxes by what they mean: each switch by its wall spot,
	its lamps by their positions; each ceiling box's lamp"""
	boxes, lamps, other = dump(log, tag)
	if len(lamps) != 3:
		bad.append("%s: lamps %s" % (tag, lamps))
		return None
	pos = {i: (l["x"], l["z"]) for i, l in lamps.items()}
	ceil = {i: b for i, b in boxes.items() if b["role"] == 4}
	sw = {i: b for i, b in boxes.items() if b["role"] == 1}
	for i, b in ceil.items():
		if len(b["lamps"]) != 1 or (b["x"], b["z"]) != pos[b["lamps"][0]] or b["surface"] != 1:
			bad.append("%s: ceiling box %d %s" % (tag, i, b))
	if sorted(pos[b["lamps"][0]] for b in ceil.values()) != sorted(pos.values()):
		bad.append("%s: not a ceiling box at each lamp: %s" % (tag, ceil))
	out = []
	for i in sorted(sw):
		b = sw[i]
		out.append((b["along"], b["side"], b["height"], b["surface"], b["gangs"],
			sorted(pos[ceil[c]["lamps"][0]] for c in b["c1"]), b["c2"]))
	return out, {pos[i]: l["on"] for i, l in lamps.items()}, sorted(other)
L1, L2, L3 = (1500, 2000), (3000, 2000), (4500, 2000)
want = [(1000, 0, 1050, 1, 1, [L1, L2], []), (2000, 0, 1050, 1, 1, [L3], []),
	(1000, 0, 1050, 1, 1, [L3], []), (2000, 0, 1050, 1, 1, [L2], [])]
for log, tag in ((logs[0], "loaded"), (logs[1], "imported")):
	st = structure(log, tag)
	if not st:
		continue
	sws, on, other = st
	if sws != want:
		bad.append("%s: switch boxes %s" % (tag, sws))
	if on != {L1: 1, L2: 0, L3: 1}:
		bad.append("%s: lamp states %s" % (tag, on))
	if "switch definitions 0" not in other:
		bad.append("%s: %s" % (tag, [o for o in other if o.startswith("switch")]))
	groups = [o for o in other if o.startswith("group ")]
	if len(groups) != 3 or not any(": 2 2-way" in g for g in groups):
		bad.append("%s: groups %s" % (tag, groups))
# Walking E: each press's lamps, by position, and the states after
boxes, lamps, _ = dump(logs[0], "loaded")
pos = {i: (l["x"], l["z"]) for i, l in lamps.items()}
presses = [sorted(pos[int(v)] for v in m.split()) for m in
	re.findall(r"fp switch \d+ gang \d+: lamps (.*)", logs[0])]
if presses != [[L1, L2], [L3], [L3], [L2], [L2], [L1]]:
	bad.append("presses %s" % presses)
for tag, want_on in (("after1", {L1: 0, L2: 1, L3: 1}), ("after2", {L1: 1, L2: 0, L3: 1})):
	b, l, _ = dump(logs[0], tag)
	got = {pos[i]: v["on"] for i, v in l.items()}
	if got != want_on:
		bad.append("%s: lamps %s, not %s" % (tag, got, want_on))
# Electrical: each box warned of as on no circuit, nothing else wrong
b, l, other = dump(logs[0], "elec")
warn = sorted(o for o in other if o.startswith("warning "))
if sorted(int(w.split()[2]) for w in warn if w.split()[1] == "box_circuit") != sorted(b):
	bad.append("elec warnings %s for boxes %s" % (warn, sorted(b)))
if "fp elec warnings elec" not in logs[0]:
	bad.append("no warnings logged")
if bad:
	print("\n".join(bad))
	sys.exit(1)
print("ok: %d presses, %d warnings" % (len(presses), len(warn)))
PY
# 6. [FP_PROFILE_LAMP] Profiles (and furniture) of the lamp material
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
event fp_elec proflamps
wait_log 5000 fp elec: proflamps
sync 5000
C
	link 2000 1000 LBp1; at_mid left
	link 4500 3300 LBp2; at_mid left; echo 'click Button "Done linking"'; echo "frames 3"
	echo "event fp_elec profstate linked"
	cat <<C
event fp_elec electrical 0
event fp_elec proflook P1 1500
frames 5
mouse_pos 800 450
frames 3
event fp_elec profstate off
screenshot $t/prof_off.png
C
	press; echo "event fp_elec profstate p1on"; echo "screenshot $t/prof_on.png"
	printf 'event fp_elec proflook PB -700\nframes 5\nmouse_pos 800 450\nframes 3\n'
	press; echo "event fp_elec profstate p2on"
	printf 'event fp_elec profdrag P2,P3,PB 500\nframes 3\nevent fp_elec profdrag P2 500\nframes 3\n'
	printf 'event fp_elec profset P3 0\nwait_log 5000 fp elec: profset\nsync 5000\nframes 3\n'
	echo "event fp_elec profstate p3off"
	press; echo "event fp_elec profstate p2off"
	printf 'event fp_elec proflook PF 1000\nframes 5\nmouse_pos 800 450\nframes 3\n'
	press; echo "event fp_elec profstate pfon"
	echo "quit"
} > "$t/6.cmds"
run "$t/u" "$t/6.cmds" "$t/6.log" lights
python3 -I - "$t/6.log" <<'PY' || fail "profile lamps ($t/6.log)"
import sys, re
log = open(sys.argv[1], errors="replace").read()
bad = [m.group(0)[:200] for m in re.finditer(r".*(stack traceback|attempt to |Lua error|\.lua:\d+:).*", log)]
got = dict(re.findall(r"fp lights profstate (\w+): (.*)", log))
# P1, P2, P3, PB, PF (each: lamp, on, lights at its point, tint, in its
# outline), G (the lights at P2's and P3's middle, the brightness)
OFF, ON, GRP = "true,false,0,0,in", "true,true,1,1,in", "true,true,0,1,in"
def st(p1, p2, p3, pf, g):
	return ("LBp1=P1 LBp2=P2,P3 P1=%s P2=%s P3=%s PB=false,false,0,nil PF=%s G=%s"
		% (p1, p2, p3, pf, g))
F0, F1 = "true,false,0,0", "true,true,1,1"
want = {"linked": st(OFF, OFF, OFF, F0, "0,0"), "off": st(OFF, OFF, OFF, F0, "0,0"),
	"p1on": st(ON, OFF, OFF, F0, "0,0"), "p2on": st(ON, GRP, GRP, F0, "1,2000"),
	"p3off": st(ON, ON, OFF, F0, "0,0"), "p2off": st(ON, OFF, OFF, F0, "0,0"),
	"pfon": st(ON, OFF, OFF, F1, "0,0")}
drags = dict(re.findall(r"fp lights profdrag (\S+) -?\d+: (\d+)", log))
if drags != {"P2,P3,PB": "1", "P2": "1"}:
	bad.append("the group's light not where a drag put it: %s" % drags)
for k, v in want.items():
	if got.get(k) != v:
		bad.append("%s: %s, not %s" % (k, got.get(k), v))
if bad:
	print("\n".join(bad))
	sys.exit(1)
print("ok: profile lamps linked, switched and lit")
PY
echo "PASS: old switches migrated at load and import; walking E switches the boxes' lamps; lamps at device boxes, outlets and groups; profile lamps"
