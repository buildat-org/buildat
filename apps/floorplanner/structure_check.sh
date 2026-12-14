#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-13)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/plan.h apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/main/client_lua/geom.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/panel.lua apps/floorplanner/test/walltypes_0837.fpplan
# [FP_STRUCT_WALLS] The Structure mode's wall types. The large plan
# (apps/floorplanner/test/large_plan.fpplan, saved before them) imported:
# no wall has a structure, every one drawn its own thickness. A local plan
# st: a 4 x 3 m room of 120 mm walls, a door in the south one (event
# fp_struct fixture; its moisture 0: no condensation warnings in the
# count, condense_check's). In
# Structure (the mode dropdown) its palette's New wall type makes one (a
# 148 mm timber frame, PE sheet and plasterboard inside, wind paper and
# paneling outside), and the south wall's Structure dropdown sets it: the
# wall drawn 175.7 mm, its own 120 kept, the label single framing with an
# 8 % timber fraction, a vapour barrier and wind paper; its inner side on
# the room's face (left). Its outside face, white drywall, on paneling:
# one warning; painted Oak paneling none; its room face painted Oak
# paneling, the warning of that face (shot in Structure, struct.png, and
# in Floor's wall panel, floor.png). Studs 98 deep: double framing; the
# core 248: 275.7 mm, a 52 mm gap (the plan view at the door, plan.png;
# 3D from inside at it, door.png). An
# instance of the type refused, and the server's other refusals (a bad
# layer, 33 layers, over 2000 mm, studs deeper than the core, a brick
# cavity of the whole core, a door as a structure, the type made another
# kind under a wall). The north wall given it, split and copied: the
# halves and the copy keep it; Del in Structure deletes nothing. The
# dropdown's Undefined: 120 again. [FP_STRUCT_DUP] Duplicate: "Wall type 1
# copy", the same thickness and layers; a room clicked: its panel without
# skirting, moulding or palette entries, in Electrical too. Viewing: no editing controls
# (viewing.png). The wall picked for the first by a click in Structure.
# [FP_STRUCT_SLABS] A plan saved by 0.8.37 (test/walltypes_0837.fpplan: a
# wall type with an extra framing inside, a brick cavity one) imported:
# its walls, thicknesses and labels as then. In st, three rooms of their own
# (event fp_struct rooms); the palette's Slab types tab: New floor type,
# New ceiling type and Duplicate make the user's four build-ups
# ([FP_STRUCTURE_Q] S1) and a bathroom floor, the layers set by event,
# the extension floor's beyond by its dropdown: their thicknesses, what is
# beyond them, labels and material data (slabs.png); each room's floor and
# ceiling picked in its panel (room.png); the server's refusals of slab
# types; a room pasted keeps them; Wall types again.
#   apps/floorplanner/structure_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
plan=large_plan.fpplan
check_tmp fp_struct; t=$CHECK_TMP
trap check_cleanup EXIT
mkdir -p "$t/u/exports"
cp "$here/apps/floorplanner/test/$plan" "$here/apps/floorplanner/test/walltypes_0837.fpplan" \
	"$t/u/exports/"
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
dump() { printf 'sync 5000\nframes 3\nevent fp_struct dump %s\n' "${1:-}"; }
{
	cat <<C
wait_log 60000 Plans:
delay 1000
click Button "Import a plan..."
delay 500
click Button "Choose a file..."
wait_log 5000 The file picker at
delay 500
click Button "$plan"
delay 1000
click Button "Import"
wait_log 60000 Entered the plan
frames 10
C
	dump short
	# [FP_STRUCT_SLABS] the 0.8.37 plan
	cat <<C
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
click Button "Import a plan..."
frames 3
click Button "Choose a file..."
wait_log 5000 The file picker at
frames 3
click Button "walltypes_0837.fpplan"
frames 3
click Button "Import"
wait_log 60000 Entered the plan walltypes_0837
frames 5
sync 5000
event fp_struct sdump
wait_log 5000 fp_struct: end
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
text st
keypress return
wait_log 20000 Entered the plan st
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_struct fixture
wait_log 5000 fp_struct: fixture
sync 5000
event fp_cond set 1 hv_moist 0
wait_log 5000 fp_cond: set
sync 5000
frames 5
C
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	printf 'click Button "New wall type"\nwait_log 5000 fp structure: new type\nsync 5000\nframes 3\n'
	# (the south wall clicked, 3000 mm along: Select picks it in Structure)
	printf 'mouse_pos 850 675\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\n'
	dump short
	pick fp_structure "Wall type 1"
	printf 'wait_log 5000 fp structure: 1 walls to\n'
	dump
	echo "event fp_struct paint WALL1 right Oak_paneling"
	dump
	echo "event fp_struct paint WALL1 left Oak_paneling"
	dump
	printf 'event fp_struct select WALL1\nframes 5\nscreenshot %s\n' "$t/struct.png"
	pick fp_design_mode "Floor (J)"
	printf 'wait_log 5000 fp design mode: floor\nframes 3\nevent fp_struct select WALL1\nframes 5\nscreenshot %s\n' "$t/floor.png"
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	echo "event fp_struct set stud_w 98"
	dump
	echo "event fp_struct set core_w 248"
	dump
	printf 'event fp_struct view 2d 1800 0 2500\nframes 10\nscreenshot %s\n' "$t/plan.png"
	printf 'event fp_image unlit\nevent fp_elec cam3d 1500 1500 1800 160 -10\nframes 10\nscreenshot %s\n' "$t/door.png"
	echo "event fp_struct place"
	echo "wait_log 5000 fp_struct: place:"
	printf 'event fp_struct view 2d\nframes 3\n'
	echo "event fp_struct refuse WALL1"
	echo "wait_log 5000 fp_struct: refused kind"
	# The north wall given it, split, copied; Del in Structure deletes nothing
	printf 'event fp_struct select WALL3\nframes 5\n'
	pick fp_structure "Wall type 1"
	printf 'wait_log 5000 fp structure: 1 walls to\nsync 5000\nframes 3\n'
	echo "event fp_struct split WALL3"
	dump
	printf 'event fp_struct select WALL3\nframes 3\nevent fp_struct copy\n'
	dump
	printf 'event fp_struct select WALL3\nframes 3\nkeypress delete\nwait_log 3000 Structure mode deletes nothing\n'
	printf 'event fp_struct select WALL1\nframes 5\n'
	pick fp_structure Undefined
	printf 'wait_log 5000 fp structure: 1 walls to 0\n'
	dump
	# The type duplicated: a copy named so, the same thickness and layers
	printf 'click Button "Duplicate"\nwait_log 5000 fp structure: duplicated\nsync 5000\nframes 3\n'
	# The room selected by a click inside: none of the palette's entries
	printf 'mouse_pos 850 400\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\nevent fp_touch_targets room\n'
	# (and in Electrical, then back)
	pick fp_design_mode "Electrical (J)"
	printf 'wait_log 5000 fp design mode: electrical\nframes 3\n'
	printf 'mouse_pos 850 400\nframes 3\nmouse_down left\nframes 2\nmouse_up left\nframes 5\nevent fp_touch_targets elroom\n'
	pick fp_design_mode Structure
	printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
	# [FP_STRUCT_SLABS] Slab types: the tab, the four build-ups and the
	# bathroom's, each room's floor and ceiling, the refusals, a paste
	sdump(){ printf 'sync 5000\nframes 3\nevent fp_struct sdump\nwait_log 5000 fp_struct: end\n'; }
	new(){ printf 'click Button "%s"\nwait_log 5000 fp structure: %s\nsync 5000\nframes 3\n' "$1" "$2"; }
	lay(){ printf 'event fp_struct name %s\nevent fp_struct layers %s\nwait_log 5000 fp_struct: layers\nsync 5000\nframes 3\n' "$1" "$2"; }
	printf 'event fp_struct rooms\nwait_log 5000 fp_struct: rooms\nsync 5000\n'
	printf 'click Button "Slab types"\nwait_log 5000 fp structure: tab slabs\nframes 3\n'
	sdump
	new "New floor type" "new type"
	lay Main_floor "5:200000:0:800:150 6:25000:0:0:0 7:300:0:0:0 0:150000:7:1200:50 0:100000:1:600:50 8:4000:0:0:0 6:32000:0:0:0"
	new "New ceiling type" "new type"
	lay Main_ceiling "4:14000:0:0:0 5:200000:0:800:150 6:25000:0:0:0 7:300:0:2000:0 9:100000:0:0:0 10:200000:0:0:0"
	new "New floor type" "new type"
	lay Extension_floor "11:300000:0:0:0 12:100000:0:0:0 13:80000:0:0:0 14:50000:0:0:1 15:10000:0:0:0"
	pick fp_struct_beyond ground
	printf 'sync 5000\nframes 3\n'
	new Duplicate duplicated
	lay Bathroom_floor "11:300000:0:0:0 12:100000:0:0:0 13:80000:0:0:0 14:50000:0:0:1 16:600:0:0:0 15:10000:0:0:0"
	new "New ceiling type" "new type"
	lay Extension_ceiling "4:14000:0:0:0 2:200:0:0:0 0:200000:2:900:48"
	printf 'click Button "3. Framing 200 mm, c/c 900, cellulose"\nframes 5\nscreenshot %s\n' "$t/slabs.png"
	sdump
	for r in "ROOM1 Main_floor Main_ceiling" "ROOM2 Extension_floor Extension_ceiling" \
			"ROOM3 Bathroom_floor Extension_ceiling"; do
		set -- $r
		printf 'event fp_struct selroom %s\nframes 5\n' "$1"
		pick fp_floor_type "${2//_/ }"
		printf 'wait_log 5000 fp structure: room\nsync 5000\nframes 3\n'
		pick fp_ceiling_type "${3//_/ }"
		printf 'wait_log 5000 fp structure: room\nsync 5000\nframes 3\n'
	done
	printf 'screenshot %s\n' "$t/room.png"
	sdump
	printf 'event fp_struct refuse_slab ROOM1 WTYPE\nwait_log 5000 fp_struct: refused slab_placed\n'
	printf 'event fp_struct selroom ROOM3\nframes 3\nevent fp_struct copy\n'
	printf 'click Button "Wall types"\nwait_log 5000 fp structure: tab walls\nframes 3\n'
	sdump
	# Viewing: the palette and the panel show, change nothing (the props'
	# dropdowns, right of 930 px, there editing and not viewing)
	printf 'event fp_struct select WALL3\nframes 5\nevent fp_touch_targets edit\n'
	printf '%s\nwait_log 5000 Privileges:\nframes 5\nevent fp_struct select WALL3\nframes 5\nevent fp_touch_targets view\nscreenshot %s\n' \
		"$(fp_mode Viewing)" "$t/viewing.png"
	echo quit
} > "$t/cmds.in"
# The walls' ids are the fixture's: the drive is fed as the log names them
mkfifo "$t/cmds"
BUILDAT_FP_NAME=owner timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1400x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c - < "$t/cmds" > "$t/f.log" 2>&1 &
pid=$!
CHECK_PIDS+=($pid)
python3 -I - "$t" <<'PY' > "$t/cmds" || fail "feeding the drive ($t/f.log)"
import re, sys, time
t = sys.argv[1]
def until(regex):
    for i in range(600):
        m = re.search(regex, open(t + "/f.log", errors="replace").read())
        if m:
            return m
        time.sleep(0.1)
    sys.exit("no " + regex)
for line in open(t + "/cmds.in"):
    if "WALL" in line:
        m = until(r"fp_struct: fixture  walls (\d+) (\d+) (\d+) (\d+)")
        line = re.sub(r"WALL(\d)", lambda w: m.group(int(w.group(1))), line)
    if "ROOM" in line:
        m = until(r"fp_struct: rooms  (\d+) (\d+) (\d+)")
        line = re.sub(r"ROOM(\d)", lambda w: m.group(int(w.group(1))), line)
    if "WTYPE" in line:
        line = line.replace("WTYPE", until(r"fp structure: new type (\d+) \(Wall type 1\)").group(1))
    sys.stdout.write(line)
    sys.stdout.flush()
PY
wait $pid || fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t" <<'PY' || fail "the structure ($t/f.log)"
import re, sys
t = sys.argv[1]
log = open(t + "/f.log", errors="replace").read()
walls = re.search(r"fp_struct: fixture  walls (\d+) (\d+) (\d+) (\d+)", log).groups()
dumps = [d.split("fp_struct: end")[0] for d in log.split("command: event fp_struct dump")[1:]]
assert len(dumps) == 10, len(dumps)
def parse(d):
    w = {}
    for r in re.findall(r"fp_struct: wall (\d+) structure (\d+) flip (\d) thickness (\S+) floor (\d+)", d):
        w[r[0]] = (int(r[1]), int(r[2]), r[3], int(r[4]))
    return (w, re.findall(r"fp_struct: label ([^\n]*)", d),
            re.findall(r"fp_struct: warn ([^\n]*)", d),
            int(re.search(r"fp_struct: count (\d+)", d).group(1)))
m = re.search(r"fp_struct: walls (\d+) typed (\d+) differ (\d+)", dumps[0])
assert int(m.group(1)) > 10 and m.group(2) == "0" and m.group(3) == "0", ("old plan", m.groups())
print("ok: the old plan's %s walls undefined, drawn their own thickness" % m.group(1))
w1 = walls[0]
assert re.search(r"fp_struct: selected %s\n" % w1, dumps[1]), "the click selected no wall"
print("ok: a click on the wall in Structure selects it")
dumps = dumps[:1] + dumps[2:]
(w, label, warn, n) = parse(dumps[1])
st, flip, thick, own = w[w1]
assert st > 0 and flip == 0 and thick == "175.7" and own == 120, ("assigned", w[w1])
for k in walls[1:]:
    assert w[k][0] == 0 and w[k][2] == "120", ("others", w[k])
want = ["Single framing: 148 x 48 timber studs at c/c 600",
        "Timber fraction 8 %, mineral wool 92 %", "PE sheet inside: a vapour barrier",
        "Wood fibre board 0.5 mm: cardboard (wind paper)"]
assert label == want, ("label", label)
assert len(warn) == 1 and "right face: white drywall (drywall)" in warn[0] and \
        warn[0].endswith("wood paneling") and n == 1, ("drywall outside", warn, n)
print("ok: the type set: 175.7 mm drawn, 120 kept, inner side on the room's face; "
      "the label; drywall on its paneling side warned")
(w, label, warn, n) = parse(dumps[2])
assert warn == [] and n == 0, ("paneling outside", warn, n)
(w, label, warn, n) = parse(dumps[3])
assert len(warn) == 1 and "left face: Oak paneling (paneling)" in warn[0] and \
        warn[0].endswith("plasterboard") and n == 1, ("paneling inside", warn, n)
print("ok: paneling outside no warning; paneling on its plasterboard side warned")
(w, label, warn, n) = parse(dumps[4])
assert label[0].startswith("Double framing: two staggered rows of 98 x 48 timber studs"
        " at c/c 600, overlapping 48 mm"), label
(w, label, warn, n) = parse(dumps[5])
assert w[w1][2] == "275.7" and "a 52 mm gap between them" in label[0], (w[w1], label)
print("ok: studs under the core double framing; the core 248: 275.7 mm, a 52 mm gap")
assert re.search(r"fp_struct: place: A wall type is not placed", log), "placed"
print("ok: an instance of a wall type refused")
ref = dict(re.findall(r"fp_struct: refused (\w+): ([^\n]*)", log))
for k in ("layer", "framing", "many", "thick", "stud", "cavity", "nontype", "kind"):
    assert k in ref and ref[k] != "accepted", ("not refused", k, ref.get(k))
assert "32 at most" in ref["many"] and "2000 mm" in ref["thick"] and \
        "wall type" in ref["nontype"] and "stays a wall type" in ref["kind"], ref
print("ok: refused: a bad layer, an unset framing's studs, 33 layers, over 2000 mm, "
      "studs deeper than the core, a cavity of the whole core, a door as a structure, "
      "the type made another kind under a wall")
(w, label, warn, n) = parse(dumps[6])
st = w[w1][0]
typed = sorted(k for k, v in w.items() if v[0] == st)
assert len(w) == 5 and len(typed) == 3 and walls[2] in typed, ("split", w)
(w, label, warn, n) = parse(dumps[7])
assert len(w) == 6 and len([v for v in w.values() if v[0] == st]) == 4, ("paste", w)
print("ok: split and pasted walls keep their structure")
(w, label, warn, n) = parse(dumps[8])
assert w[w1][0] == 0 and w[w1][2] == "120" and len(w) == 6, ("undefined", w[w1])
print("ok: Del in Structure deleted nothing; undefined again: 120 mm")
def props_dd(tag):
    tg = re.search(r"fp shell: touch targets \(%s\): ([^\n]*)" % tag, log).group(1)
    return tg, [d for d in re.findall(r'DropDownList "([^"]*)" (-?\d+)', tg) if int(d[1]) > 930]
tg, dd = props_dd("edit")
assert dd, ("no Structure dropdown when editing", tg)
tg, dd = props_dd("view")
assert "New wall type" not in tg and "Duplicate" not in tg and not dd and \
        "Flip sides" not in tg, (dd, tg)
print("ok: viewing: no New wall type or Duplicate, no Structure dropdown, no Flip sides")
m = re.search(r"fp structure: duplicated (\d+) as (\d+) \(([^,]*), (\S+) mm, (\d+) of (\d+) layer ints\)", log)
assert m and m.group(1) != m.group(2) and m.group(3) == "Wall type 1 copy" and \
        m.group(4) == "275.7" and m.group(5) == m.group(6) != "0", m and m.groups()
print("ok: Duplicate: Wall type 1 copy, 275.7 mm, its layers")
for tag in ("room", "elroom"):
    tg = re.search(r"fp shell: touch targets \(%s\): ([^\n]*)" % tag, log).group(1)
    assert 'LineEdit "Built"' in tg, ("no room selected", tag, tg)
    # (skirting's D 15, moulding's 30)
    assert "palette entry" not in tg and 'LineEdit "15"' not in tg and \
            'LineEdit "30"' not in tg, ("materials or skirting", tag, tg)
print("ok: a room in Structure and Electrical: no skirting, moulding or palette entries")
# [FP_STRUCT_SLABS]
sd = [d.split("fp_struct: end")[0] for d in log.split("command: event fp_struct sdump")[1:]]
assert len(sd) == 5, len(sd)
def slabs(d):
    out = {}
    for i, b, th, name in re.findall(r"fp_struct: slab (\d+) beyond (\d) thickness (\S+) name ([^\n]*)", d):
        out[name] = (i, int(b), th, re.findall(r"fp_struct: slab %s label ([^\n]*)" % i, d),
                re.findall(r"fp_struct: phys %s \d+ ([^\n]*)" % i, d))
    return out
wt = dict((n, (th, l)) for th, n, l in re.findall(r"fp_struct: walltype \d+ thickness (\S+) name (.*?) label ([^\n]*)", sd[0]))
m = re.search(r"fp_struct: walls (\d+) typed (\d+)", sd[0])
assert m.groups() == ("4", "1") and re.search(r"structure \d+ flip 0 thickness 225.7 floor 120", sd[0]), \
        ("0.8.37 walls", m.groups())
assert wt["Wall type 1"] == ("225.7", "Single framing: 148 x 48 timber studs at c/c 600 | "
        "Timber fraction 8 %, mineral wool 92 % | PE sheet inside: a vapour barrier | "
        "Extra framing inside the vapour barrier: an installation cavity (wiring without holes "
        "in it) (50 x 48 studs at c/c 600, timber 8 %) | Wood fibre board 0.5 mm: cardboard "
        "(wind paper)"), wt["Wall type 1"]
assert wt["Wall type 2"][0] == "327.7" and wt["Wall type 2"][1].startswith(
        "Cavity wall: two 125 mm leaves of clay brick, a 50 mm cavity of XPS"), wt["Wall type 2"]
print("ok: the 0.8.37 plan: its typed wall 225.7 mm, its two wall types' layers read as then")
assert "fp_struct: tab slabs" in sd[1] and slabs(sd[1]) == {}, "the Slab types tab"
s = slabs(sd[2])
want = {"Main floor": (1, "511.3"), "Main ceiling": (2, "539.3"), "Extension floor": (0, "540"),
        "Bathroom floor": (0, "540.6"), "Extension ceiling": (2, "214.2")}
assert dict((k, v[1:3]) for k, v in s.items()) == want, s
lab = dict((k, v[3]) for k, v in s.items())
for k, l in (("Main floor", "Beyond it: crawl space"),
        ("Main floor", "Log beams 200 x 150 at c/c 800 (timber 18.8 %), empty between"),
        ("Main floor", "Building paper 0.3 mm: sd 0.2 m"),
        ("Main floor", "Framing 150 x 50 at c/c 1200 (timber 4.2 %), sawdust between"),
        ("Main floor", "Framing 100 x 50 at c/c 600 (timber 8.3 %), mineral wool between"),
        ("Main ceiling", "Beyond it: cold attic"), ("Main ceiling", "Building paper 0.3 mm: sd 2 m"),
        ("Main ceiling", "Sawdust 100 mm, loose fill without framing"),
        ("Main ceiling", "Cellulose 200 mm, loose fill without framing"),
        ("Extension floor", "Beyond it: ground"),
        ("Extension floor", "Heating: an electric cable in the screed, 27 \u00b0C"),
        ("Bathroom floor", "Waterproofing sheet 0.6 mm: sd 37 m, a vapour barrier"),
        ("Extension ceiling", "PE sheet 0.2 mm: sd 75 m, a vapour barrier"),
        ("Extension ceiling", "Framing 200 x 48 at c/c 900 (timber 5.3 %), cellulose between")):
    assert l in lab[k], (k, l, lab[k])
phys = [p for v in s.values() for p in v[4]]
assert len(phys) == 27, len(phys)
for p in ("Concrete lambda 2 mu 130 MR", "Sawdust lambda 0.12 mu 2 VS rho 120",
        "Cellulose lambda 0.041 mu 2 S rho 40", "Tiles lambda 1.3 mu 200 R",
        "Gravel lambda 2 mu 50 MR", "XPS lambda 0.034 mu 150 R", "Screed lambda 1.4 mu 15 MR",
        "Waterproofing sheet lambda 0.2 sd 37 R", "PE sheet lambda 0.33 sd 75 R",
        "Corrugated cardboard lambda 0.065 mu 5 S", "Building paper lambda 0.23 sd 2 S",
        "Boards lambda 0.13 mu 50 VS", "Wood paneling lambda 0.13 mu 50 S",
        "Framing lambda 0.13 mu 50 VS fill sawdust lambda 0.12 mu 2 VS",
        "Framing lambda 0.13 mu 50 VS fill cellulose lambda 0.041 mu 2 S",
        "Log beams lambda 0.13 mu 50 VS"):
    assert p in phys, (p, phys)
print("ok: New floor/ceiling type and Duplicate: the user's four build-ups and a bathroom "
      "floor, their thicknesses, what is beyond them, labels and material data")
rooms = re.search(r"fp_struct: rooms  (\d+) (\d+) (\d+)", log).groups()
rf = dict((r, (f, c)) for r, f, c in re.findall(r"fp_struct: room (\d+) floor (\d+) ceiling (\d+)", sd[3]))
ids = dict((k, v[0]) for k, v in s.items())
assert rf[rooms[0]] == (ids["Main floor"], ids["Main ceiling"]) and \
        rf[rooms[1]] == (ids["Extension floor"], ids["Extension ceiling"]) and \
        rf[rooms[2]] == (ids["Bathroom floor"], ids["Extension ceiling"]), rf
print("ok: each room's floor and ceiling type picked in its panel")
for k, want in (("slab_side", "side 0 or 1"), ("two_heated", "one heating layer"),
        ("sd_concrete", "sd"), ("wall_heated", "heating"), ("slab_thick", "2000 mm"),
        ("room_walltype", "slab types"), ("slab_kind", "stays a slab type"),
        ("slab_placed", "not placed")):
    assert k in ref and ref[k] != "accepted" and want in ref[k], ("not refused", k, ref.get(k))
print("ok: refused: a slab layer on side 1, two heating layers, sd on concrete, heating in a "
      "wall type, over 2000 mm, a wall type as a floor, a slab type made another kind under "
      "a room, a slab type placed")
rf = re.findall(r"fp_struct: room (\d+) floor (\d+) ceiling (\d+)", sd[4])
assert len(rf) == 5 and len([r for r in rf if r[1:] == (ids["Bathroom floor"],
        ids["Extension ceiling"])]) == 2 and "fp_struct: tab walls" in sd[4], rf
print("ok: a pasted room keeps its floor and ceiling; Wall types again")
PY
echo "PASS: wall types, derived thickness and label, surface warnings, old plans unchanged; slab types, rooms' floors and ceilings"
