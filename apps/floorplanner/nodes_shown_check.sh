#!/bin/bash
# tier: full
# cost: ~1.5 min (2026-12-15)
# covers: apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/main/client_lua/pick.lua apps/floorplanner/main/client_lua/tool_electrical.lua
# [FP_NODES_SHOWN]: the nodes drawn big under Select while its filter
# picks them, as under the Nodes tool, and the node a click acts on drawn
# in the hover colour; Select's filter one a mode, with its own defaults.
# A local plan: two walls from one corner; the corner selected by the
# Nodes tool and the plan view centred on it (drive event). The overlay
# logs "fp nodes: big|small, hover <id>|none" as it changes, a mode switch
# "fp select filter (<mode>): <kinds on>". Asserted: the Nodes tool with
# the pointer on the corner, big and hovered, off it none; Select (a click
# on nothing lets go of the wall drawn last) under Floor's default, small
# and none hovered; its Nodes on, big and the corner hovered. Then the
# modes' defaults (Electrical, Exterior, Structure), Structure's Walls
# off, Floor's Nodes kept over the switch and Structure's Walls off kept
# on its own. A second session on the same storage: Structure put back
# with its Walls off, Floor's Nodes on. Again with a storage from before
# the modes, its old "select_filter" (walls=0) over Floor's default:
# Walls and Nodes off, written to Floor's key.
# Shots: nodes_hover.png, select_no_nodes.png, select_nodes.png,
# structure.png.
#   apps/floorplanner/nodes_shown_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_nodes_shown; t=$CHECK_TMP
trap check_cleanup EXIT
# mode <item> <mode>: the design mode dropdown's item
mode(){
	printf 'click DropDownList "fp_design_mode"\nwait_log 3000 fp_design_mode open\nframes 3\nclick Text "fp_design_mode: %s"\nwait_log 5000 fp select filter (%s)\nframes 3\n' "$1" "$2"
}
cat > "$t/cmds" <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
delay 1000
event fp_wall 0 0 4000 0
delay 300
event fp_wall 0 0 0 3000 snap
delay 500
event fp_select node 2d
delay 500
mouse_pos 550 500
delay 500
screenshot $t/nodes_hover.png
mouse_pos 300 700
delay 500
keypress V
delay 300
mouse_down left
delay 100
mouse_up left
delay 300
mouse_pos 550 500
delay 500
screenshot $t/select_no_nodes.png
click Button "Nodes"
wait_log 3000 fp select filter: nodes on
mouse_pos 550 500
delay 500
screenshot $t/select_nodes.png
$(mode "Electrical (J)" electrical)
$(mode Exterior exterior)
$(mode Structure structure)
click Button "Walls"
wait_log 3000 fp select filter: walls off
screenshot $t/structure.png
$(mode "Floor (J)" floor)
$(mode Structure structure)
quit
C
run() {
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=nodes timeout 180 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w 1100x1000 -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/$1" -a app/floorplanner/play -c @"$t/$2" > "$t/$3" 2>&1 ||
		fail "the drive ($t/$3: $(grep -a "Command sequence failed" "$t/$3" | tail -1))"
}
run u cmds f.log
grep -a "fp nodes: \|fp_select: \|fp select filter" "$t/f.log" | sed 's/.*\(fp nodes\|fp_select\|fp select filter\)/\1/'
{ printf '%s\n' "wait_log 60000 Entered the plan" "frames 3"; mode "Floor (J)" floor; echo quit; } > "$t/cmds2"
# A second session on the same storage
run u cmds2 f1.log
grep -a "fp select filter (" "$t/f1.log" | sed 's/.*fp select/fp select/'
# A storage from before the modes: the old key, what was off
f=$(find "$t/u" -type f -name select_filter_floor | head -1)
[ -n "$f" ] || fail "no select_filter_floor in $t/u"
cp -a "$t/u" "$t/u2"
d=$t/u2/${f#"$t/u/"}
d=${d%/select_filter_floor}
rm "$d"/select_filter_*
printf 'walls=0' > "$d/select_filter"
# (the second session ended in Floor: Exterior and back)
{ printf '%s\n' "wait_log 60000 Entered the plan" "frames 3"; mode Exterior exterior
	mode "Floor (J)" floor; echo quit; } > "$t/cmds3"
run u2 cmds3 f2.log
grep -a "fp select filter (" "$t/f2.log" | sed 's/.*fp select/fp select/'
python3 -I - "$t/f.log" "$t/f2.log" "$d/select_filter_floor" "$t/f1.log" <<'PY' || fail "the nodes shown and the filters ($t/f.log)"
import sys, re
lines = open(sys.argv[1], errors="replace").read().split("\n")
node = re.search(r"fp_select: node (\d+)", "\n".join(lines)).group(1)
def after(mark, end=None):
    i = next(i for i, l in enumerate(lines) if mark in l)
    j = next((j for j, l in enumerate(lines) if j > i and end and end in l), len(lines))
    return [m.groups() for l in lines[i:j] for m in [re.search(r"fp nodes: (\w+), hover (\w+)", l)] if m]
# The Nodes tool: the corner hovered, then the pointer off it
seq = after("fp_select: node")
it = iter(seq)
assert all(w in it for w in [("big", node), ("big", "none")]), ("the Nodes tool", node, seq)
# Select under Floor's default (no nodes): small, none hovered
off = after("command: keypress V", "fp select filter: nodes on")
assert off and all(s == ("small", "none") for s in off), ("Floor's default", off)
# Nodes on: big, the corner hovered
on = after("fp select filter: nodes on", "fp design mode")
assert ("big", node) in on, ("Nodes on", node, on)
def modes(ls):
    return [(m.group(1), m.group(2).strip()) for l in ls
            for m in [re.search(r"fp select filter \((\w+)\): (.*)", l)] if m]
want = [("electrical", "walls rooms objects lamps wall_items"),
        ("exterior", "walls objects wall_items voxels pictures"),
        ("structure", "walls rooms wall_items"),
        ("floor", "walls rooms objects lamps wall_items stairs voxels pictures nodes"),
        ("structure", "rooms wall_items")]
assert modes(lines) == want, modes(lines)
# The second session: Structure put back, its Walls off; Floor's Nodes on
again = modes(open(sys.argv[4], errors="replace"))
assert again == [("structure", "rooms wall_items"), want[3]], again
old = [m for m in modes(open(sys.argv[2], errors="replace")) if m[0] == "floor"]
assert old == [("floor", "rooms objects lamps wall_items stairs voxels pictures")], old
saved = open(sys.argv[3]).read()
assert "walls=0" in saved and "nodes=0" in saved, saved
print("node %s: small under Floor's default, big and hovered with Nodes on; "
      "the modes' filters their own and kept, the old one Floor's" % node)
PY
echo "PASS: nodes big under Select picking them, the hovered one in the hover colour; Select's filter one a mode"
