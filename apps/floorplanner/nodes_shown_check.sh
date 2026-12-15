#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-15)
# covers: apps/floorplanner/main/client_lua/overlay.lua
# [FP_NODES_SHOWN]: the nodes drawn big under Select while its filter
# picks them, as under the Nodes tool, and the node a click acts on drawn
# in the hover colour. A local plan: two walls from one corner; the
# corner selected by the Nodes tool and the plan view centred on it (drive
# event). The overlay logs "fp nodes: big|small, hover <id>|none" as it
# changes. Asserted: the Nodes tool with the pointer on the corner, big
# and hovered, off it none; Select (filter all; a click on nothing lets go
# of the wall drawn last), big and the corner hovered; the filter's
# Nodes off, small and no node hovered from then on.
# Shots: nodes_hover.png, select_nodes.png, select_no_nodes.png.
#   apps/floorplanner/nodes_shown_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_nodes_shown; t=$CHECK_TMP
trap check_cleanup EXIT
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
screenshot $t/select_nodes.png
click Button "Nodes"
wait_log 3000 fp select filter: nodes off
mouse_pos 550 500
delay 500
screenshot $t/select_no_nodes.png
quit
C
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=nodes timeout 180 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x1000 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
grep -a "fp nodes: \|fp_select: \|fp select filter: " "$t/f.log" | sed 's/.*\(fp nodes\|fp_select\|fp select filter\)/\1/'
python3 -I - "$t/f.log" <<'PY' || fail "the nodes shown ($t/f.log)"
import sys, re
lines = open(sys.argv[1], errors="replace").read().split("\n")
node = re.search(r"fp_select: node (\d+)", "\n".join(lines)).group(1)
def after(mark):
    i = next(i for i, l in enumerate(lines) if mark in l)
    return [m.groups() for l in lines[i:] for m in [re.search(r"fp nodes: (\w+), hover (\w+)", l)] if m]
# The Nodes tool: the corner hovered, then the pointer off it
seq = after("fp_select: node")
want = [("big", node), ("big", "none")]
it = iter(seq)
assert all(w in it for w in want), ("the Nodes tool", node, seq)
# Select with the filter picking nodes: big, the corner hovered
assert ("big", node) in after("command: keypress V"), ("Select", node, after("command: keypress V"))
# Nodes off: small, none hovered
off = after("fp select filter: nodes off")
assert off and all(s == ("small", "none") for s in off), ("Nodes off", off)
print("node %s: hovered under Nodes and Select, small with Nodes off" % node)
PY
echo "PASS: nodes big under Select picking them, the hovered one in the hover colour"
