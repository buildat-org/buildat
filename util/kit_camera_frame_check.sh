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
#   [KIT_FRAME_HUD] After 5 (body false):
#   8. A kit/ui_text of three lines at the top left: the board fitted into
#      the room below it (the wide board's larger fit; 6 and 7 too, in
#      portrait), a square box into the room right of it (landscape).
#   9. The drawn board's label (its client part's, on its state wide) grows
#      within the same framing: the camera eased (no step between two
#      frames over a quarter of the way), then fitted to the new size.
#  10. A second player (kitpal, landscape) beside 6's: with body false
#      neither draws the other's body.
#  11. The touch bar's Menu (6's touchscreen) counted as HUD: the board
#      framed in the room it leaves; Kit's hotbar shown to the walker (1),
#      none with body false (6, 10).
#  12. [KIT_BOARD_GAMES] An entity with nothing of its own drawn
#      (local/fgroup) and two local/fdrawn under it, 24 m apart: framing it
#      fits both drawings (the camera over 1.5 times the board's distance).
#  13. [KIT_VIEW_FRAME] After 6, 7 and 10, the admin again (landscape) and
#      the guest (portrait, no touch): frame_turn off, a kit/ui_view
#      bottom_right (40 x 40, fps 4) with target the group: its fit logged
#      on both, no shadows (screenshots view, view_portrait: both drawings
#      in its box);
#      the board framed out of its way, landscape in the room left of it,
#      portrait above it (the larger fit each); idle it is drawn at most 5
#      times a second, fewer than the frames; its input target 4 (by
#      nobody) frames the board, 8 back.
#  14. [KIT_PART_FRAME] An entity whose client part sets its own framed box
#      by the screen's shape (e:frame_box, 8 m high; local/fshape), the
#      camera straight above: the area the camera shows of its plane
#      (e:view_area) is that box, and a 4 x 2 m rectangle there as large in
#      the picture as the area says; a box half the size eased to; cleared:
#      its drawing framed, measured a few times a second once still, and a
#      node the part adds then (plain Urho3D calls in on_update) framed;
#      with frame_hud the area free of the HUD holds the framed box.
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
# (and on its state wide a label under it, 12 m wide)
src = '''return {
	version = 1,
	about = {group = "Game", what = "kit_camera_frame_check's drawn board"},
	state = {wide = {default = 0, shared = true}},
	inputs = {wide = "any"},
	on_input = function(c, input, value)
		c.state.wide = value
	end,
}'''
client = '''local magic = require("buildat/extension/urho3d")
local function box(e, name, x, z, w, d)
	local n = e.node:CreateChild(name)
	n.position = magic.Vector3(x, 0.1, z)
	n.scale = magic.Vector3(w, 0.2, d)
	local m = n:CreateComponent("StaticModel")
	m.model = magic.cache:GetResource("Model", "Models/Box.mdl")
end
return {
	on_add = function(e)
		box(e, "drawn", 1, 0, 6, 3)
	end,
	on_state = function(e, key)
		if key == "wide" and e.state.wide == 1 then
			box(e, "label", 1, -2.5, 12, 0.6)
		end
	end,
}'''
print("event kit_type " + json.dumps({"op": "put", "name": "fdrawn", "source": src,
	"client": client}))
# A group: no look, nothing drawn (a table its seats' boards are under)
src = 'return {version = 1, about = {group = "Game", what = "kit_camera_frame_check\'s group"}}'
print("event kit_type " + json.dumps({"op": "put", "name": "fgroup", "source": src}))
# [KIT_PART_FRAME] (14) A flat 4 x 2 m rectangle; its box by its mode: 0 the
# screen's shape, 8 m high, 1 half that, 2 none, 3 none and 40 frames later a
# node 12 m wide
src = '''return {
	version = 1,
	about = {group = "Game", what = "kit_camera_frame_check's board of the screen's shape"},
	state = {mode = {default = 0, shared = true}},
	inputs = {mode = "any"},
	on_input = function(c, input, value)
		c.state.mode = value
	end,
}'''
client = '''local magic = require("buildat/extension/urho3d")
local kit = require("buildat/module/kit")
local function area(a)
	return a and string.format("%.2f %.2f %.2f %.2f", a.x0, a.z0, a.x1, a.z1) or "none"
end
return {
	on_add = function(e)
		kit.shapes(e.node, {{pts = {{-2, -1}, {2, -1}, {2, 1}, {-2, 1}}, color = "#ff0000"}})
	end,
	on_state = function(e, key)
		e.frames = 0
	end,
	on_update = function(e)
		local r = magic.ui.root
		local ratio, mode = r.width / r.height, e.state.mode
		if ratio ~= e.ratio or mode ~= e.mode then
			e.ratio, e.mode = ratio, mode
			local h = mode == 1 and 2 or 4
			e:frame_box((mode or 0) < 2 and {-h * ratio, 0, -h, h * ratio, 0, h} or nil)
		end
		e.frames = (e.frames or 0) + 1
		if mode == 3 and e.frames == 40 then
			local n = e.node:CreateChild("wide")
			n.scale = magic.Vector3(12, 0.01, 0.5)
			n.position = magic.Vector3(0, 0, 3)
			local m = n:CreateComponent("StaticModel")
			m.model = magic.cache:GetResource("Model", "Models/Box.mdl")
		end
		local s = "area " .. area(e:view_area()) .. " free " .. area(e:view_area(true))
		if s ~= e.said then
			e.said = s
			e:log(s)
		end
	end,
}'''
print("event kit_type " + json.dumps({"op": "put", "name": "fshape", "source": src,
	"client": client}))
PY
BOARD=4 CELL=5 DRAWN=6 GROUP=8 SHAPE=12 POINT="box 24,2.5,8,24,2.5,8" HALF="box 0,2,6,6,2.3,10"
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
	printf 'wait_log 10000 fcell: Saved\nwait_log 10000 fdrawn: Saved\nwait_log 10000 fgroup: Saved\nwait_log 10000 fshape: Saved\n'
	n=$((n + 4))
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
	# 8. a text at the top left: the board right of it
	back
	edit '{"op": "place", "type": "kit/ui_text", "pos": [0, 0, 0], "params": {"text": "Score 12|Turn 3 of 19|Tile 5 9 2", "anchor": "top_left", "x": 1, "y": 1, "size": 2.5}}'
	printf 'keypress F6\nwait_log 10000 kit: frame room x 0.\n'
	shot hud
	back
	try_frame '[-4, 2, 4, 4, 2.3, 12]'
	play
	echo "wait_log 5000 kit: frame blend done"
	shot hud_square
	# 9. the drawn board, its label grown: eased
	back
	set_p 3 frame_time 1.5
	try_frame $DRAWN
	play
	echo "wait_log 5000 kit: frame blend done"
	back
	echo "event kit_edit {\"op\": \"try\", \"id\": $DRAWN, \"input\": \"wide\", \"value\": 1}"
	echo "wait_log 5000 kit editor: tried $DRAWN's wide"
	play
	for i in $(seq 30); do
		printf 'frames 1\nevent kit_body\n'
	done
	echo "wait_log_any 10000 kit: frame box eased to entity $DRAWN's new size"
	shot wide
	back
	try_frame $BOARD
	play
	echo "wait_log 5000 kit: frame blend done"
	# 12. the group: its children's drawings
	back
	edit '{"op": "place", "type": "local/fgroup", "pos": [-48, 2, -20]}'
	edit "{\"op\": \"place\", \"type\": \"local/fdrawn\", \"pos\": [-60, 2, -20], \"parent\": $GROUP}"
	edit "{\"op\": \"place\", \"type\": \"local/fdrawn\", \"pos\": [-36, 2, -20], \"parent\": $GROUP}"
	try_frame $GROUP
	play
	printf 'wait_log_any 5000 kit: frame blend to entity %s from entity %s\n' $GROUP $BOARD
	echo "wait_log 5000 kit: frame blend done"
	shot group
	echo "quit"
} > "$t/boss.cmds"
# 6. Another player on a portrait window: the board, fitted at the join at
# once
# (10: each waits for the other there, its body not drawn)
cat > "$t/port.cmds" <<EOF
wait_log_any 60000 Joined as kitguest
wait_log_any 30000 kit: framed entity $BOARD on 450x800
frames 30
event kit_body
screenshot $t/portrait.png
wait_log_any 60000 's body not drawn (a camera alone)
quit
EOF
cat > "$t/pal.cmds" <<EOF
wait_log_any 60000 Joined as kitpal
wait_log_any 30000 kit: framed entity $BOARD on 1024x600
frames 30
event kit_body
screenshot $t/pal.png
wait_log_any 60000 's body not drawn (a camera alone)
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
	-c @"$t/port.cmds" &
port_pid=$!
BUILDAT_JOIN_NAME=kitpal BUILDAT_JOIN_CREATE=1 \
	run_client 60 "$t/pal.log" timeout 120 bin/buildat -C "$t/client_cache_p" \
	-D "$t/cu_p" -s localhost:$SERVER_PORT -w 1024x600 -l 3 \
	-c @"$t/pal.cmds" || fail "the second player's client failed ($t/pal.log, $t/srv.log)"
wait $port_pid || fail "the portrait client failed ($t/port.log, $t/srv.log)"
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
# 13. The view, the admin back (no question: Don't add was its answer)
VIEW=11
{
	cat <<EOF
wait_log_any 60000 Joined as kitboss
wait_log_any 60000 player physics enabled
wait_log_any 10000 kit editor: edit rights: yes
keypress F6
wait_log 10000 kit editor: state:
EOF
	vedit() { printf 'event kit_edit %s\nwait_log 10000 kit editor: state:\n' "$1"; }
	vedit '{"op": "set", "id": 3, "comp": 0, "param": "frame_turn", "value": false}'
	try_frame $BOARD
	vedit "{\"op\": \"place\", \"type\": \"kit/ui_view\", \"pos\": [0, 0, 0], \"params\": {\"target\": $GROUP, \"width\": 40, \"height\": 40, \"fps\": 4}}"
	play
	echo "wait_log_any 10000 kit: ui view $VIEW framed entity $GROUP on"
	echo "wait_log_any 10000 kit: framed entity $BOARD on 1024x600"
	printf 'frames 150\n'
	# (said as it changes, by a frame: a still view may have said it already)
	echo "wait_log_any 5000 kit: ui view $VIEW drawn"
	shot view
	back
	printf 'event kit_edit {"op": "try", "id": %s, "input": "target", "value": %s}\n' $VIEW $BOARD
	echo "wait_log 5000 kit editor: tried $VIEW's target"
	play
	echo "wait_log_any 10000 kit: ui view $VIEW framed entity $BOARD on"
	back
	printf 'event kit_edit {"op": "try", "id": %s, "input": "target", "value": %s}\n' $VIEW $GROUP
	echo "wait_log 5000 kit editor: tried $VIEW's target"
	play
	# 14
	back
	vedit '{"op": "place", "type": "local/fshape", "pos": [0, 2, 40]}'
	for p in 'angle 90' 'frame_margin 0' 'frame_hud false' 'frame_time 0.3'; do
		vedit "{\"op\": \"set\", \"id\": 3, \"comp\": 0, \"param\": \"${p% *}\", \"value\": ${p#* }}"
	done
	try_frame $SHAPE
	play
	echo "wait_log_any 10000 kit: framed entity $SHAPE on 1024x600"
	echo "wait_log_any 10000 client part: area -6.83 -4.00 6.83 4.00 free -6.83 -4.00 6.83 4.00"
	shot shape
	mode() # <value>
	{
		back
		printf 'event kit_edit {"op": "try", "id": %s, "input": "mode", "value": %s}\n' $SHAPE $1
		echo "wait_log 5000 kit editor: tried $SHAPE's mode"
		play
	}
	mode 1
	echo "wait_log_any 5000 client part: area -3.41 -2.00 3.41 2.00"
	echo "wait_log_any 5000 kit: frame box eased to entity $SHAPE's new size"
	mode 2
	echo "wait_log_any 5000 client part: area -2.00 -1.17 2.00 1.17"
	echo "wait_log_any 5000 kit: framed entity $SHAPE measured"
	mode 3
	echo "wait_log_any 5000 client part: area -6.00"
	back
	vedit '{"op": "set", "id": 3, "comp": 0, "param": "frame_hud", "value": true}'
	play
	echo "wait_log 5000 kit: frame room x"
	shot shape_free
	printf 'frames 10\nquit\n'
} > "$t/vboss.cmds"
cat > "$t/vport.cmds" <<EOF
wait_log_any 60000 Joined as kitguest
wait_log_any 30000 kit: ui view $VIEW framed entity $GROUP on
wait_log_any 30000 kit: framed entity $BOARD on 450x800
frames 30
event kit_body
screenshot $t/view_portrait.png
quit
EOF
run_client 60 "$t/vboss.log" timeout 120 bin/buildat -C "$t/client_cache" \
	-D "$t/cu" -s localhost:$SERVER_PORT -w 1024x600 -l 3 \
	-c @"$t/vboss.cmds" || fail "the admin's view client failed ($t/vboss.log, $t/srv.log)"
BUILDAT_JOIN_NAME=kitguest \
	run_client 60 "$t/vport.log" timeout 120 bin/buildat -C "$t/client_cache" \
	-D "$t/cu_g" -s localhost:$SERVER_PORT -w 450x800 -l 3 \
	-c @"$t/vport.cmds" || fail "the guest's view client failed ($t/vport.log, $t/srv.log)"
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
# [KIT_FRAME_HUD] The text's rect on the screen (0...1): x0 y0 x1 y1, its
# last line in play
text_rect() # <log>
{
	grep -a "kit: ui 7 text at" "$1" | grep -av "edit mode" | tail -1 |
		sed -E 's/.* at ([0-9]+),([0-9]+) ([0-9]+)x([0-9]+) in ([0-9]+)x([0-9]+) .*/\1 \2 \3 \4 \5 \6/' |
		awk '{ printf "%.4f %.4f %.4f %.4f", $1 / $5, $2 / $6, ($1 + $3) / $5, ($2 + $4) / $6 }'
}
in_room() # <log> <k> <key> <what> <left|top>: the kth framing is key's,
# right of (left) or below (top) the text, filling one side of what is left
{
	local tx0 ty0 tx1 ty1 rx0=0 ry0=0
	read -r tx0 ty0 tx1 ty1 <<< "$(text_rect "$1")"
	[ -n "${ty1:-}" ] || fail "$4: no ui 7 text line ($1)"
	if [ "$5" = left ]; then rx0=$tx1; else ry0=$ty1; fi
	read -r x0 x1 y0 y1 yaw key <<< "$(fr "$1" "$2")"
	[ -n "${yaw:-}" ] || fail "$4: no frame line $2 ($1)"
	[ "$key" = "$3" ] || fail "$4: frame line $2 is $key's, not $3's ($1)"
	awk -v a="$x0" -v b="$x1" -v c="$y0" -v d="$y1" -v p="$rx0" -v q="$ry0" \
		'BEGIN { e = 0.01
		exit !(a >= p - e && b <= 1 + e && c >= q - e && d <= 1 + e &&
			(b - a >= 0.98 * (1 - p) || d - c >= 0.98 * (1 - q))) }' ||
		fail "$4: the framed box not filling the room $5 of the text ($tx0 $ty0 $tx1 $ty1): $(fr "$1" "$2")"
	echo "ok: $4: $key on the screen x $x0...$x1, y $y0...$y1, yaw $yaw; the text x $tx0...$tx1, y $ty0...$ty1"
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
# 8
in_room "$c" 11 "entity $BOARD" "landscape, a text at the top left, a wide board" top
in_room "$c" 12 "box -4,2,4,4,2.3,12" "landscape, a text at the top left, a square box" left
# 9: the camera's place, the 30 frames after the label grew (lines 13...42)
grep -aoP 'kit: camera at \K[-0-9.]+,[-0-9.]+,[-0-9.]+' "$c" | sed -n '13,42p' |
	tr ',' ' ' > "$t/eased.txt"
read -r most total <<< "$(awk 'NR > 1 { d = sqrt(($1 - x) ^ 2 + ($2 - y) ^ 2 + ($3 - z) ^ 2)
	if (d > m) m = d }
	NR == 1 { a = $1; b = $2; c = $3 }
	{ x = $1; y = $2; z = $3 }
	END { printf "%.3f %.3f", m, sqrt((x - a) ^ 2 + (y - b) ^ 2 + (z - c) ^ 2) }' "$t/eased.txt")"
awk -v m="$most" -v t="$total" 'BEGIN { exit !(t > 0.5 && m < 0.25 * t) }' ||
	fail "the label's growth not eased: the camera went $total m in 30 frames, $most at most in one ($t/eased.txt)"
echo "ok: the drawn board's label grown: the camera eased $total m over 30 frames, at most $most m a frame"
in_room "$c" 43 "entity $DRAWN" "the drawn board with its label, eased to" top
# 12: both children's drawings (30 x 3 m, 34 x 7 with the margin; the
# board 16 x 8: one child alone nearer than the board)
in_room "$c" 44 "entity $GROUP" "a group, its children's drawings" top
dist() # <entity>: its distance as last on the screen in play (edit mode's
# panels take room of their own)
{
	awk -v e="kit: framed entity $1 on 1024x600: top_down yaw 0, distance " \
		-v o="kit: frame entity $1 on the screen" \
		'(i = index($0, e)) { d = substr($0, i + length(e)) } index($0, o) { p = d }
		END { print p }' "$c"
}
dg=$(dist "$GROUP") db=$(dist "$BOARD")
awk -v g="${dg:-0}" -v b="${db:-0}" 'BEGIN { exit !(b > 0 && g > 1.5 * b) }' ||
	fail "the group not framed round both its children: distance '$dg', the board's '$db' ($c)"
echo "ok: the group framed round both children's drawings: distance $dg, the board's $db"
# 6
grep -aq "kit: frame blend" "$p" && fail "the portrait join's framing eased, not at once ($p)"
in_room "$p" 1 "entity $BOARD" "portrait 450x800, a text at the top left" top
[ "$yaw" = 90 ] || fail "portrait: yaw $yaw, not turned a quarter"
[ "$(own "$p" 1)" = "not shown" ] || fail "the own body shown at a join with body false ($p)"
bar=$(grep -aoP 'kit: the touch bar: \K.*' "$p" | tail -1)
[ -n "$bar" ] || fail "no touch bar line ($p)"
case "$bar" in *Jump*) fail "a Jump button with body false: $bar ($p)";; esac
hint=$(grep -aoP 'workbench: the hint \K.*' "$p" | tail -1)
# (none said: the line's empty from the start)
[ -z "$hint" ] || [ "$hint" = '""' ] || fail "a walking hint with body false: $hint ($p)"
echo "ok: body false on a touchscreen: no Jump, no hint (touch bar: $bar)"
# 11: the Menu's room (6's last room, yaw 90): Kit's own counted, the
# board within it
room=$(grep -aoP "kit: frame room \K.*\([1-9][0-9]* Kit's own\), yaw 90" "$p" | tail -1)
[ -n "$room" ] || fail "the touch bar's Menu not counted in the frame's room ($p)"
case "$bar" in *Menu*) ;; *) fail "no Menu on the touch bar: $bar ($p)";; esac
read -r x0 x1 y0 y1 yaw key <<< "$(fr "$p" 1)"
read -r ra rb rc rd <<< "$(echo "$room" | sed -E 's/^x ([-0-9.]+)\.\.\.([-0-9.]+), y ([-0-9.]+)\.\.\.([-0-9.]+) .*/\1 \2 \3 \4/')"
awk -v a="$ra" -v b="$rb" -v c="$rc" -v d="$rd" -v x0="$x0" -v x1="$x1" -v y0="$y0" -v y1="$y1" \
	'BEGIN { e = 0.01; exit !((b < 0.99 || d < 0.99) && x0 >= a - e && x1 <= b + e &&
		y0 >= c - e && y1 <= d + e) }' ||
	fail "portrait: the board not in the room the Menu leaves: room $room, board x $x0...$x1, y $y0...$y1"
echo "ok: the touch bar's Menu counted: room $room; the board x $x0...$x1, y $y0...$y1"
grep -aq "kit: hud: hotbar [0-9]* slots" "$c" || fail "no hotbar shown to the walker ($c)"
for l in "$p" "$t/pal.log"; do
	! grep -a "kit: hud: hotbar [0-9]* slots" "$l" || fail "a hotbar with body false ($l)"
done
echo "ok: the walker's hotbar shown, none with body false"
# 10
in_room "$t/pal.log" 1 "entity $BOARD" "the second player, landscape" top
for l in "$p" "$t/pal.log"; do
	grep -aq "s body not drawn (a camera alone)" "$l" || fail "no other player seen ($l)"
	! grep -a "'s body drawn" "$l" || fail "another player's body drawn with body false ($l)"
done
echo "ok: body false: two players, neither's body drawn by the other"
# 7
if [ -n "$turned" ]; then
	in_room "$t/turn.log" 1 "entity $BOARD" "a window turned to 450x800" top
	[ "$yaw" = 90 ] || fail "the turned window: yaw $yaw, not turned a quarter"
else
	echo "skipped: a window turned (no weston)"
fi
# 13
beside() # <log> <what> <right|bottom>: the view's fit said, the last room
# the band left of (right) or above (bottom) the view, the board out of it
{
	local l=$1 v r b
	grep -aq "kit: ui view $VIEW framed entity $GROUP on .*, no shadows" "$l" ||
		fail "$2: no view fit of the group, shadows off ($l)"
	grep -aoP "kit: ui view $VIEW framed entity $GROUP on .*" "$l" | tail -1
	v=$(grep -a "kit: ui $VIEW view at" "$l" | grep -av "edit mode" | tail -1 |
		sed -E 's/.* at ([0-9]+),([0-9]+) ([0-9]+)x([0-9]+) in ([0-9]+)x([0-9]+) .*/\1 \2 \5 \6/' |
		awk '{ printf "%.4f %.4f", $1 / $3, $2 / $4 }')
	[ -n "$v" ] || fail "$2: no view rect ($l)"
	r=$(grep -aoP 'kit: frame room x \K[-0-9.]+\.\.\.[-0-9.]+, y [-0-9.]+\.\.\.[-0-9.]+' "$l" | tail -1 |
		sed -E 's/^([-0-9.]+)\.\.\.([-0-9.]+), y ([-0-9.]+)\.\.\.([-0-9.]+)/\1 \2 \3 \4/')
	b=$(grep -aoP "kit: frame entity $BOARD on the screen \K.*" "$l" | tail -1 |
		sed -E 's/^x ([-0-9.]+)\.\.\.([-0-9.]+), y ([-0-9.]+)\.\.\.([-0-9.]+).*/\1 \2 \3 \4/')
	[ -n "$r" ] && [ -n "$b" ] || fail "$2: no room or board line ($l)"
	awk -v v="$v" -v r="$r" -v b="$b" -v side="$3" 'BEGIN { split(v, V, " ")
		split(r, R, " "); split(b, B, " "); e = 0.01
		if (side == "right")
			exit !(R[2] < 0.99 && R[4] > 0.99 && R[2] <= V[1] + e && B[2] <= V[1] + e)
		exit !(R[4] < 0.99 && R[2] > 0.99 && R[4] <= V[2] + e && B[4] <= V[2] + e) }' ||
		fail "$2: the board not framed $3 of the view: view at $v, room $r, board $b ($l)"
	echo "ok: $2: the view at $v (x0 y0), room $r, the board $b"
}
beside "$t/vboss.log" "the view, landscape" right
beside "$t/vport.log" "the view, portrait" bottom
read -r dn df <<< "$(grep -aoP "kit: ui view $VIEW drawn \K[0-9]+ of [0-9]+" "$t/vboss.log" | tail -1 | sed 's/ of / /')"
awk -v n="${dn:-99}" -v f="${df:-0}" 'BEGIN { exit !(n >= 1 && n <= 5 && f > n) }' ||
	fail "the idle view (fps 4) drawn '$dn' times in '$df' frames a second ($t/vboss.log)"
echo "ok: the idle view drawn $dn times in $df frames a second"
grep -aq "kit: ui view $VIEW framed entity $BOARD on" "$t/vboss.log" ||
	fail "the input target did not point the view at the board ($t/vboss.log)"
grep -aoP "kit: ui view $VIEW framed entity \K[0-9]+" "$t/vboss.log" | tail -1 | grep -qx "$GROUP" ||
	fail "the input target did not point the view back at the group ($t/vboss.log)"
echo "ok: the input target framed the board, then the group again"
# 14
b=$t/vboss.log
python3 -I - "$t/shape.png" <<'PY' || fail "the rectangle not as large in the picture as the shown area says ($t/shape.png)"
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
red = [(x, y) for y in range(im.height) for x in range(im.width)
	if (lambda p: p[0] > 150 and p[1] < 90 and p[2] < 90)(im.getpixel((x, y)))]
w = max(p[0] for p in red) - min(p[0] for p in red) + 1
h = max(p[1] for p in red) - min(p[1] for p in red) + 1
# (4 x 2 m of an area of 13.65 x 8 m)
print("ok: the rectangle %d x %d px of %d x %d" % (w, h, im.width, im.height))
sys.exit(not (abs(w - im.width * 4 / 13.653) < 4 and abs(h - im.height * 2 / 8) < 4))
PY
read -r mn mf <<< "$(grep -aoP "kit: framed entity $SHAPE measured \K[0-9]+ times in [0-9]+" "$b" | head -1 | sed 's/ times in / /')"
awk -v n="${mn:-99}" -v f="${mf:-0}" 'BEGIN { exit !(n >= 1 && n <= 25 && n * 2 < f) }' ||
	fail "the still drawing measured '$mn' times in '$mf' frames ($b)"
read -r a0 a1 a2 a3 <<< "$(grep -aoP "client part: area .* free \K.*" "$b" | tail -1)"
read -r x0 x1 y0 y1 yaw key <<< "$(fr "$b" "$(grep -ac 'kit: frame .* on the screen' "$b")")"
[ "$key" = "entity $SHAPE" ] || fail "the last frame line is $key's ($b)"
# (the drawing, 12 m wide with the added node, fills the free area's width or
# height)
awk -v a="$a0" -v b="$a1" -v c="$a2" -v d="$a3" 'BEGIN { exit !(c - a > 11.9 &&
	d - b > 4 && (c - a < 12.2 || d - b < 4.5)) }' ||
	fail "the free area $a0 $a1 $a2 $a3 does not hold the drawing's 12 m ($b)"
echo "ok: a part's own box framed, changed and cleared; its still drawing measured $mn times in $mf frames, the node added later framed; the area free of the HUD $a0 $a1 $a2 $a3"
echo "PASS: kit/controls' frame fits a board, an entity, one its client part draws, a box and a point to a landscape and a portrait screen (turned a quarter, a resize's too), top_down and side, ortho or not, eased; a walker's far click refused, body false has no body and uses from afar; screenshots $t/{landscape,blend,cell,box,drawn,ortho,side_ortho,side,nobody,point,reset,hud,hud_square,wide,group,portrait,pal,turned,view,view_portrait}.png; a kit/ui_view frames a group beside it, idle at its fps; a client part's own box and the area it is shown (shape, shape_free.png)"
# vim: set noet ts=4 sw=4:
