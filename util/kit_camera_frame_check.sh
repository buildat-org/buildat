#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1.5 min, more with a cold module cache (2026-12-25)
# covers: builtin/kit/** apps/workbench/**
# [KIT_CAMERA_FRAME] [KIT_NO_BODY] A board game's camera on Workbench, the
# admin (kitboss, by the setup code) playing; the scene built by edits:
# kit/controls camera top_down (angle 60, perspective), frame the board (a
# kit/part 12 x 0.3 x 4), frame_turn on; a cell (a kit/part with a local
# type usable = true, its on_use logging and emitting the point [24, 2.5, 8]
# by the user, linked to the controls' frame) 24 m off the spawn.
#   1. Landscape (1024x600), a walker (body true): the board fills the
#      screen (every corner of its box and margin on it, one side edge to
#      edge), yaw 0; the own body shown.
#   2. The input frame (the cell, everyone's) eases there over frame_time,
#      pulled back at the middle (frame_arc), fitted at its end; a click at
#      it (the screen's middle) is the walker's out of range: no use.
#   3. The input frame a box (6 numbers): fitted; an entity with no look
#      (local/fdrawn: its client part draws a box): its drawing fitted; 0:
#      back to the board.
#   4. The board filling the screen with top_down ortho, side ortho and side
#      perspective.
#   5. body false: the own body not shown, the board framed; the cell
#      framed (everyone's) and clicked: used from 24 m (the server's
#      on_use), its point the user's own frame over everyone's: fitted; the
#      board by nobody: everyone's again.
#   6. Another player (kitguest) on a portrait window (450x800): the board
#      fitted at the join at once, turned a
#      quarter (yaw 90), no own body; a touchscreen's (BUILDAT_TOUCH): no
#      Jump button, no walking hint.
#   7. With weston: a real window (BUILDAT_TEST_REAL_WINDOW: the drive's
#      window command resizes the view; without it the world stays the -w
#      size letterboxed) turned from 1024x600 to 450x800: the board fitted
#      to the new shape two frames after, yaw 90.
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
	outputs = {used = "any"},
	on_use = function(c, by)
		c:log("cell used by", c:name(by))
		c:emit("used", {24, 2.5, 8}, by)
	end,
}'''
print("event kit_type " + json.dumps({"op": "put", "name": "fcell", "source": src}))
# A board with no look, drawn by its client part: a box 6 x 0.2 x 3 m
src = '''return {
	version = 1,
	about = {group = "Game", what = "kit_camera_frame_check's drawn board"},
}'''
client = '''local magic = require("buildat/extension/urho3d")
return {
	on_add = function(e)
		local n = e.node:CreateChild("drawn")
		n.position = magic.Vector3(1, 0.1, 0)
		n.scale = magic.Vector3(6, 0.2, 3)
		local m = n:CreateComponent("StaticModel")
		m.model = magic.cache:GetResource("Model", "Models/Box.mdl")
	end,
}'''
print("event kit_type " + json.dumps({"op": "put", "name": "fdrawn", "source": src,
	"client": client}))
PY
BOARD=4 CELL=5 DRAWN=6 POINT="box 24,2.5,8,24,2.5,8" HALF="box 0,2,6,6,2.3,10"
play() # out of the editor
{
	printf 'keypress F6\nwait_log 10000 kit editor: edit mode off\n'
}
back() # into the editor
{
	printf 'keypress F6\nwait_log 10000 kit editor: state:\n'
}
shot() # <screenshot>: the body and the frame logged, a picture
{
	printf 'frames 10\nevent kit_body\nscreenshot %s\n' "$t/$1.png"
}
try_frame() # <value json>: everyone's frame (the editor's Try: by nobody)
{
	printf 'event kit_edit {"op": "try", "id": 3, "input": "frame", "value": %s}\n' "$1"
	printf "wait_log 5000 kit editor: tried 3's frame\n"
}
look() # <framed line's end> <screenshot>: the board looked at
{
	play
	echo "wait_log_any 10000 kit: framed entity $BOARD on 1024x600: $1"
	shot "$2"
	back
}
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
	printf 'wait_log 10000 fcell: Saved\nwait_log 10000 fdrawn: Saved\n'
	n=$((n + 2))
	edit "{\"op\": \"add_component\", \"id\": $CELL, \"type\": \"local/fcell\"}"
	edit '{"op": "place", "type": "local/fdrawn", "pos": [-20, 2, 8]}'
	edit "{\"op\": \"link\", \"id\": $CELL, \"comp\": 1, \"output\": \"used\", \"to\": 3, \"input\": \"frame\"}"
	set_p 3 camera '"top_down"'
	set_p 3 frame $BOARD
	set_p 3 frame_turn true
	set_p 3 frame_time 0.6
	set_p 3 frame_arc 0.5
	# 1. a walker, the board framed (eased from none as frame was set)
	play
	echo "wait_log_any 10000 kit: frame blend to entity $BOARD from none"
	echo "wait_log_any 10000 kit: frame blend done"
	shot landscape
	# 2. the cell (everyone's), eased; the walker's click out of range
	back
	try_frame $CELL
	play
	cat <<EOF
wait_log_any 5000 kit: frame blend to entity $CELL from entity $BOARD over 0.60 s
wait_log 5000 kit: frame blend halfway
screenshot $t/blend.png
wait_log 5000 kit: frame blend done
EOF
	shot cell
	printf 'mouse_pos 512 300\nframes 3\nmouse_click left\nframes 30\n'
	# 3. a box, then 0: the board
	back
	try_frame '[0, 2, 6, 6, 2.3, 10]'
	play
	printf 'wait_log_any 5000 kit: frame blend to %s from entity %s\n' "$HALF" $CELL
	echo "wait_log 5000 kit: frame blend done"
	shot box
	back
	try_frame $DRAWN
	play
	printf 'wait_log_any 5000 kit: frame blend to entity %s from %s\n' $DRAWN "$HALF"
	echo "wait_log 5000 kit: frame blend done"
	shot drawn
	back
	try_frame 0
	play
	printf 'wait_log_any 5000 kit: frame blend to entity %s from entity %s\n' $BOARD $DRAWN
	echo "wait_log 5000 kit: frame blend done"
	back
	# 4. ortho top_down, side ortho and perspective; top_down again
	set_p 3 ortho true
	look 'top_down yaw 0, ortho size' ortho
	set_p 3 camera '"side"'
	look 'side yaw 0, ortho size' side_ortho
	set_p 3 ortho false
	look 'side yaw 0, distance' side
	set_p 3 camera '"top_down"'
	# 5. no body: the board; the cell clicked from afar, its point the
	# user's own over everyone's (a point and 2 m round it: nearer it the
	# camera would be within 0.5 m of it); one by nobody everyone's again
	set_p 3 body false
	set_p 3 frame_margin 2
	play
	echo "wait_log_any 10000 kit: framed entity $BOARD on 1024x600: top_down yaw 0, distance"
	shot nobody
	back
	try_frame $CELL
	play
	cat <<EOF
wait_log 5000 kit: frame blend done
frames 10
mouse_pos 512 300
frames 3
mouse_click left
wait_log 5000 kit: use $CELL
wait_log_any 5000 kit: frame blend to $POINT from entity $CELL
wait_log 5000 kit: frame blend done
EOF
	shot point
	back
	try_frame $BOARD
	play
	printf 'wait_log_any 5000 kit: frame blend to entity %s from %s\n' $BOARD "$POINT"
	echo "wait_log 5000 kit: frame blend done"
	shot reset
	echo "quit"
} > "$t/boss.cmds"
# 6. Another player on a portrait window: the board, fitted at the join at
# once
cat > "$t/port.cmds" <<EOF
wait_log_any 60000 Joined as kitguest
wait_log_any 30000 kit: framed entity $BOARD on 450x800
frames 30
event kit_body
screenshot $t/portrait.png
quit
EOF
# 7. A real window turned from landscape to portrait
cat > "$t/turn.cmds" <<EOF
wait_log_any 60000 Joined as kitguest
wait_log_any 30000 kit: framed entity $BOARD on 1024x600
frames 10
window 450 800
wait_log_any 20000 kit: framed entity $BOARD on 450x800
frames 2
event kit_body
screenshot $t/turned.png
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
	run_client 60 "$t/boss.log" timeout 240 bin/buildat -C "$t/client_cache" \
	-D "$t/cu" -s localhost:$SERVER_PORT -w 1024x600 -l 3 \
	-c @"$t/boss.cmds" || fail "the client failed ($t/boss.log, $t/srv.log)"
BUILDAT_JOIN_NAME=kitguest BUILDAT_JOIN_CREATE=1 BUILDAT_TOUCH=1 \
	run_client 60 "$t/port.log" timeout 120 bin/buildat -C "$t/client_cache" \
	-D "$t/cu_g" -s localhost:$SERVER_PORT -w 450x800 -l 3 \
	-c @"$t/port.cmds" || fail "the portrait client failed ($t/port.log, $t/srv.log)"
turned=
if command -v weston > /dev/null; then
	# (pixman: the compositor on no GPU; kit_resize_check's)
	weston --backend=headless --renderer=pixman --xwayland \
		--socket=buildat-frame-$$ --width=1600 --height=1200 > "$t/weston.log" 2>&1 &
	CHECK_PIDS+=($!)
	d=
	for i in $(seq 50); do
		d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
		[ -n "$d" ] && break
		sleep 0.2
	done
	[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
	DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_TEST_REAL_WINDOW=1 \
		BUILDAT_JOIN_NAME=kitguest \
		run_client 60 "$t/turn.log" timeout 120 bin/buildat -C "$t/client_cache" \
		-D "$t/cu_g" -s localhost:$SERVER_PORT -w 1024x600 -l 3 \
		-c @"$t/turn.cmds" || fail "the turned client failed ($t/turn.log, $t/srv.log)"
	turned=1
fi
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
c=$t/boss.log p=$t/port.log s=$t/srv.log
grep -a "kit: framed\|kit: frame\|kit: use\|own body\|refused" "$c" "$p" |
	sed 's/^.*kit *: //' | cut -c1-150
grep -a "cell used by\|used by kitboss" "$s" | cut -c1-150
# The kth "frame ... on the screen" line of a log: x0 x1 y0 y1 yaw key
fr() # <log> <k>
{
	grep -aoP 'kit: frame .* on the screen .*' "$1" | sed -n "$2p" |
		sed -E 's/^kit: frame (.*) on the screen x ([-0-9.]+)\.\.\.([-0-9.]+), y ([-0-9.]+)\.\.\.([-0-9.]+), yaw ([-0-9.]+).*/\2 \3 \4 \5 \6 \1/'
}
fills() # <log> <k> <key> <what>: the kth framing is key's, every corner on
# the screen, one side edge to edge
{
	read -r x0 x1 y0 y1 yaw key <<< "$(fr "$1" "$2")"
	[ -n "${yaw:-}" ] || fail "$4: no frame line $2 ($1)"
	[ "$key" = "$3" ] || fail "$4: frame line $2 is $key's, not $3's ($1)"
	awk -v a="$x0" -v b="$x1" -v c="$y0" -v d="$y1" 'BEGIN { e = 0.01
		exit !(a >= -e && b <= 1 + e && c >= -e && d <= 1 + e &&
			(b - a >= 0.98 || d - c >= 0.98)) }' ||
		fail "$4: the framed box not filling the screen: $(fr "$1" "$2")"
	echo "ok: $4: $key on the screen x $x0...$x1, y $y0...$y1, yaw $yaw"
}
own() # <log> <k>: the kth "own body" line's end
{
	grep -aoP 'kit: own body \K.*' "$1" | sed -n "$2p"
}
# 1
fills "$c" 1 "entity $BOARD" "landscape 1024x600"
[ "$yaw" = 0 ] || fail "landscape: yaw $yaw"
[ "$(own "$c" 1)" = shown ] || fail "a walker's own body not shown ($c)"
# 2
lift=$(sed -n "/kit: frame blend to entity $CELL/,\$p" "$c" |
	grep -aoP 'kit: frame blend halfway at [-0-9.,]+, lifted \K[0-9.]+' | head -1)
awk -v l="${lift:-0}" 'BEGIN { exit !(l > 1) }' || fail "the blend not pulled back at its middle: '$lift' ($c)"
fills "$c" 2 "entity $CELL" "the cell at the blend's end"
echo "ok: the input frame eased to the cell over 0.6 s, pulled back $lift m halfway"
# 3, 4
fills "$c" 3 "$HALF" "a box"
fills "$c" 4 "entity $DRAWN" "a board its client part draws"
awk -v c="$y0" -v d="$y1" 'BEGIN { exit !(d - c < 0.7) }' ||
	fail "the drawn board's frame not its drawing's shape (6 x 3 m): y $y0...$y1"
fills "$c" 5 "entity $BOARD" "top_down ortho"
fills "$c" 6 "entity $BOARD" "side ortho"
fills "$c" 7 "entity $BOARD" "side perspective"
# 5
fills "$c" 8 "entity $BOARD" "body false"
[ "$(own "$c" 8)" = "not shown" ] || fail "the own body shown with body false: $(own "$c" 8) ($c)"
[ "$(grep -ac "kit     : kit: use $CELL" "$c")" = 1 ] ||
	fail "the cell used other than once, by the body false click alone ($c)"
[ "$(grep -ac "cell used by kitboss" "$s")" = 1 ] ||
	fail "the server's on_use other than once: the walker's far click used it, or the body false one did not ($s)"
echo "ok: a walker's click at the cell 24 m off refused; body false: no own body, the click used it"
fills "$c" 9 "$POINT" "the user's own point over everyone's cell"
fills "$c" 10 "entity $BOARD" "the board, everyone's again by nobody"
# 6
grep -aq "kit: frame blend" "$p" && fail "the portrait join's framing eased, not at once ($p)"
fills "$p" 1 "entity $BOARD" "portrait 450x800"
[ "$yaw" = 90 ] || fail "portrait: yaw $yaw, not turned a quarter"
[ "$(own "$p" 1)" = "not shown" ] || fail "the own body shown at a join with body false ($p)"
bar=$(grep -aoP 'kit: the touch bar: \K.*' "$p" | tail -1)
[ -n "$bar" ] || fail "no touch bar line ($p)"
case "$bar" in *Jump*) fail "a Jump button with body false: $bar ($p)";; esac
hint=$(grep -aoP 'workbench: the hint \K.*' "$p" | tail -1)
# (none said: the line's empty from the start)
[ -z "$hint" ] || [ "$hint" = '""' ] || fail "a walking hint with body false: $hint ($p)"
echo "ok: body false on a touchscreen: no Jump, no hint (touch bar: $bar)"
# 7
if [ -n "$turned" ]; then
	fills "$t/turn.log" 1 "entity $BOARD" "a window turned to 450x800"
	[ "$yaw" = 90 ] || fail "the turned window: yaw $yaw, not turned a quarter"
else
	echo "skipped: a window turned (no weston)"
fi
echo "PASS: kit/controls' frame fits a board, an entity, one its client part draws, a box and a point to a landscape and a portrait screen (turned a quarter, a resize's too), top_down and side, ortho or not, eased; a walker's far click refused, body false has no body and uses from afar; screenshots $t/{landscape,blend,cell,box,drawn,ortho,side_ortho,side,nobody,point,reset,portrait,turned}.png"
# vim: set noet ts=4 sw=4:
