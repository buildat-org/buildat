#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1 min, more with a cold module cache (2026-12-25)
# covers: builtin/kit/** apps/workbench/**
# [KIT_CAMERA_FRAME] [KIT_NO_BODY] A board game's camera on Workbench, the
# admin (kitboss, by the setup code) playing; the scene built by edits:
# kit/controls camera top_down (angle 60, perspective), movement none,
# frame the board (a kit/part 12 x 0.3 x 4), frame_turn on; a cell (a
# kit/part with a local type usable = true, its on_use logging) 20 m off.
#   1. Landscape (1024x600): the board fills the screen (every corner of
#      its box and margin on it, one side of it edge to edge), yaw 0.
#   2. Portrait (kitboss back on a 450x800 window): fitted at the join at
#      once, turned a quarter (yaw 90), filling it.
#   (The drive's window command was no use for 2: the camera's aspect stayed
#   the old window's)
#   3. The input frame (the cell, the sender's own camera) eases there over
#      frame_time, pulled back at the middle (frame_arc), fitted at its end.
#   4. No body: none drawn; a click at the screen's middle (the cell) 20 m
#      and more from the spawn uses it (the server's on_use). The input frame
#      0: back to the param's board, eased.
#   5. The board filling the screen with top_down ortho, side ortho and side
#      perspective.
set -u
. "$(dirname "$0")/check_lib.sh"
export BUILDAT_WORKBENCH_PROJECT=world
here=$(cd "$(dirname "$0")/.." && pwd)
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_camera_frame; t=$CHECK_TMP
cd "$here/Build"

export BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_NAME=kitboss
n=0
edit() # <op json>: an edit and its answer
{
	n=$((n + 1))
	printf 'event kit_edit %s\nwait_log 10000 entities, %d to undo\n' "$1" $n
}
set_p() # <id> <param> <json value>
{
	edit "{\"op\": \"set\", \"id\": $1, \"comp\": 0, \"param\": \"$2\", \"value\": $3}"
}
python3 -I - > "$t/type.cmd" <<'PY'
import json
src = '''return {
	version = 1,
	component = true,
	usable = true,
	about = {group = "Game", what = "kit_camera_frame_check's cell"},
	on_use = function(c, by)
		c:log("cell used by", c:name(by))
	end,
}'''
print("event kit_type " + json.dumps({"op": "put", "name": "fcell", "source": src}))
PY
look() # <framed line's end> <screenshot>: out of the editor, the board looked at
{
	cat <<EOF
keypress F6
wait_log_any 10000 kit: framed entity $BOARD on 1024x600: $1
frames 10
event kit_body
screenshot $t/$2.png
keypress F6
wait_log 10000 kit editor: state:
EOF
}
BOARD=4 CELL=5
{
	cat <<'EOF'
wait_log_any 60000 Joined as kitboss
wait_log_any 30000 server window: the page ntfy
frames 3
click Button "Don't add"
wait_log_any 60000 player physics enabled
wait_log_any 10000 kit editor: edit rights: yes
keypress F6
wait_log 10000 kit editor: state: 1 entities, 0 to undo
EOF
	edit '{"op": "place", "type": "kit/controls", "pos": [0, 1, 0]}'
	edit '{"op": "place", "type": "kit/part", "pos": [0, 2, 8], "params": {"size": [12, 0.3, 4], "color": "#40a060"}}'
	edit '{"op": "place", "type": "kit/part", "pos": [24, 2, 8], "params": {"size": [2, 1, 2], "color": "#e0c040"}}'
	cat "$t/type.cmd"
	echo "wait_log 10000 fcell: Saved"
	n=$((n + 1))
	edit "{\"op\": \"add_component\", \"id\": $CELL, \"type\": \"local/fcell\"}"
	set_p 3 camera '"top_down"'
	set_p 3 movement '"none"'
	set_p 3 frame $BOARD
	set_p 3 frame_turn true
	set_p 3 frame_time 0.6
	set_p 3 frame_arc 0.5
	cat <<EOF
keypress F6
wait_log 10000 kit editor: edit mode off
wait_log_any 10000 kit: controls: camera top_down, pointer cursor, movement none
wait_log_any 10000 kit: framed entity $BOARD on 1024x600
wait_log_any 10000 kit: frame blend done
frames 10
event kit_body
screenshot $t/landscape.png
keypress F6
wait_log 10000 kit editor: state:
event kit_edit {"op": "try", "id": 3, "input": "frame", "value": $CELL}
wait_log 5000 kit editor: tried 3's frame
keypress F6
wait_log_any 5000 kit: frame blend to entity $CELL from entity $BOARD over 0.60 s
wait_log 5000 kit: frame blend halfway
screenshot $t/blend.png
wait_log 5000 kit: frame blend done
frames 10
event kit_body
screenshot $t/cell.png
mouse_pos 512 300
frames 3
mouse_click left
wait_log 5000 kit: use $CELL
frames 10
keypress F6
wait_log 10000 kit editor: state:
event kit_edit {"op": "try", "id": 3, "input": "frame", "value": 0}
wait_log 5000 kit editor: tried 3's frame
keypress F6
wait_log_any 5000 kit: frame blend to entity $BOARD from entity $CELL
wait_log 5000 kit: frame blend done
keypress F6
wait_log 10000 kit editor: state:
EOF
	# 5. ortho top_down, side ortho and perspective; top_down again
	set_p 3 ortho true
	look 'top_down yaw 0, ortho size' ortho
	set_p 3 camera '"side"'
	look 'side yaw 0, ortho size' side_ortho
	set_p 3 ortho false
	look 'side yaw 0, distance' side
	set_p 3 camera '"top_down"'
	echo "quit"
} > "$t/boss.cmds"
# 2. Back as kitboss on a portrait window (the Try's frame 0: the param's):
# the board, fitted at the join at once
cat > "$t/port.cmds" <<EOF
wait_log_any 60000 Joined as kitboss
wait_log_any 30000 kit: framed entity $BOARD on 450x800
frames 30
event kit_body
screenshot $t/portrait.png
quit
EOF
start_server "$t/srv.log" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
	--sim-rate "$CHECK_RATE" || fail "the server did not come up ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$t/srv.log" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$t/srv.log" | head -1)
[ -n "$code" ] || fail "no setup code ($t/srv.log)"
BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 \
	BUILDAT_JOIN_ADMIN="setting open_registration on" \
	run_client 60 "$t/boss.log" timeout 180 bin/buildat -C "$t/client_cache" \
	-D "$t/cu" -s localhost:$SERVER_PORT -w 1024x600 -l 3 \
	-c @"$t/boss.cmds" || fail "the client failed ($t/boss.log, $t/srv.log)"
run_client 60 "$t/port.log" timeout 120 bin/buildat -C "$t/client_cache" \
	-D "$t/cu" -s localhost:$SERVER_PORT -w 450x800 -l 3 \
	-c @"$t/port.cmds" || fail "the portrait client failed ($t/port.log, $t/srv.log)"
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
c=$t/boss.log p=$t/port.log s=$t/srv.log
grep -a "kit: framed\|kit: frame\|kit: use\|body drawn\|refused" "$c" "$p" |
	sed 's/^.*kit *: //' | cut -c1-150
grep -a "cell used by\|used by kitboss" "$s" | cut -c1-150
# The kth "frame ... on the screen" line of a log: x0 x1 y0 y1 yaw
fr() # <log> <k>
{
	grep -aoP 'kit: frame \S+ \d+ on the screen \K.*' "$1" | sed -n "$2p" |
		sed -E 's/^x ([-0-9.]+)\.\.\.([-0-9.]+), y ([-0-9.]+)\.\.\.([-0-9.]+), yaw ([-0-9.]+).*/\1 \2 \3 \4 \5/'
}
fills() # <log> <k> <what>: every corner on the screen, one side edge to edge
{
	read -r x0 x1 y0 y1 yaw <<< "$(fr "$1" "$2")"
	[ -n "${yaw:-}" ] || fail "$3: no frame line $2 ($1)"
	awk -v a="$x0" -v b="$x1" -v c="$y0" -v d="$y1" 'BEGIN { e = 0.01
		exit !(a >= -e && b <= 1 + e && c >= -e && d <= 1 + e &&
			(b - a >= 0.98 || d - c >= 0.98)) }' ||
		fail "$3: the framed box not filling the screen: $(fr "$1" "$2")"
	echo "ok: $3: the framed box on the screen x $x0...$x1, y $y0...$y1, yaw $yaw"
}
# 1, 2
fills "$c" 1 "landscape 1024x600"
[ "$yaw" = 0 ] || fail "landscape: yaw $yaw"
grep -aq "kit: frame blend" "$p" && fail "the portrait join's framing eased, not at once ($p)"
fills "$p" 1 "portrait 450x800"
[ "$yaw" = 90 ] || fail "portrait: yaw $yaw, not turned a quarter"
# 3
lift=$(sed -n "/kit: frame blend to entity $CELL/,\$p" "$c" |
	grep -aoP 'kit: frame blend halfway at [-0-9.,]+, lifted \K[0-9.]+' | head -1)
awk -v l="${lift:-0}" 'BEGIN { exit !(l > 1) }' || fail "the blend not pulled back at its middle: '$lift' ($c)"
fills "$c" 2 "the cell at the blend's end"
echo "ok: the input frame eased to the cell over 0.6 s, pulled back $lift m halfway"
# 5
fills "$c" 3 "top_down ortho"
fills "$c" 4 "side ortho"
fills "$c" 5 "side perspective"
# 4
# (kitboss's first join walked: the body drawn then, hidden at movement none)
sed -n '/movement none/,$p' "$c" | grep -aq "body shown again" &&
	fail "the body shown with movement none ($c)"
grep -aq "body drawn" "$p" && fail "a body drawn at a join with movement none ($p)"
grep -aq "cell used by kitboss" "$s" || fail "the click at the cell did not use it ($s)"
echo "ok: no body drawn; a click on the cell 24 m off the spawn used it"
echo "PASS: kit/controls' frame fits a board to a landscape and a portrait screen (turned a quarter), top_down and side, ortho or not, the input frame eases to another, movement none has no body and its clicks use from afar; screenshots $t/{landscape,portrait,blend,cell,ortho,side_ortho,side}.png"
# vim: set noet ts=4 sw=4:
