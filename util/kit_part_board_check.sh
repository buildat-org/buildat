#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~80 s, ~2.5 min with a cold module cache (2026-12-25)
# covers: builtin/kit/client_lua/module.lua builtin/kit/client_lua/controls.lua builtin/kit/client_lua/rts.lua builtin/kit/kit_play_ranged.h
# [KIT_REPORT] [KIT_PART_FLAT] [KIT_PART_DRAG] A board a client part draws, on a fresh
# Workbench project: kitboss (the admin, 1024x700) puts kit/controls 3 (the
# top_down camera), local/board 4 at 4, 1, 0, whose part draws 7 hexagons
# and a square under them with kit.shapes, a flat label and one facing the
# camera with kit.text, kit/button 5 over its cell 5 and local/board 6 at
# -5, 5, 0 stood up (pitch 90). Its part's on_add reports "add". Then:
#   1. the part logs the triangles made (7 hexagons of 4, a square of 2),
#      and with one hexagon's radius NaN the rest still drawn (26);
#   2. a click at board 4's cell 3 (event kit_click_at): on_click's hit.at
#      in cell 3, kit.report{cell = 3, by = "player:999"} taken by the
#      server's on_report with kitboss's by, not the forged one; its
#      per_player state picked set to 3: the part's on_state hears of it;
#   3. the same through the mouse (mouse_pos at the screen point the click
#      logged, mouse_click left): cell 3 again; board 6's cell 3, where its
#      part says it is in the world, by kit_click_at: hit.at in cell 3;
#   4. board 4's middle cell: kit.report of 2000 bytes refused on the
#      client (false, "over 1 KB"), a raw kit:report of 1100 bytes dropped
#      by the server ("over 1 KB"), one not JSON ("not JSON"), 60 at once:
#      ~38 taken (the player's actions' burst), the rest dropped ("too
#      many a second"); board.png: look at it;
#   5. a click on kit/button 5 standing over cell 5: the button used, the
#      part not given it;
#   6. kit/environment 9 (lighting fast_physical), then cartoon: kit.text's
#      texts and kit.shapes' unlit material given the lighting's each time,
#      the middle cell's #3366cc as given under both (physical.png,
#      cartoon.png);
#   7. "add" dropped as placed in the tools ("in the tools"), and as the
#      type is put again with the round stopped ("the round is stopped").
#   8. (between 5 and 6) [KIT_PART_DRAG] local/slide, a 4 x 4 square whose
#      part has on_press (its corner x > 1, z < 0 declined), on_drag,
#      on_release and on_click: a tap (moved false, no on_drag, no
#      on_click), the declined corner's on_click, the mouse's drag past
#      its edge, one cancelled by the round's stop, the same with the rts
#      camera; in first person the crosshair's drag, the view still under
#      it, turned by the same move after it; [KIT_PART_PREDICT] e:predict
#      of a per_player state shown at once, till the server's change, and
#      till its time; [KIT_USE_WHEN_PLAYER] local/tile (use_when its
#      per_player state open) over it used once, then clicked through by
#      kitboss and still used by kitguest; kitguest's touchscreen: a
#      finger's drag, a second finger cancelling one and pinching, a tap.
# KEEP_TMP=1 keeps the screenshots.
#   util/kit_part_board_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_part_board; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_WORKBENCH_STONE=1
export BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_CREATE=1
SL=$t/srv.log CL=$t/boss.log
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		tail -c +$(($2 + 1)) "$1" | grep -qaE "$4" && return 0
		kill -0 $BOSS 2>/dev/null || fail "the client is gone ($CL)"
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($SL, $CL)"
}
since() { tail -c +$(($2 + 1)) "$1"; } # <log> <offset>
cmd() { printf '%s\n' "$@" >&3; }
ed() { local e; for e in "$@"; do cmd "event kit_edit $e" "sync 5000"; done; }
# (-l 4: the server's drops are verbose)
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 4 ||
	fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"

mkfifo "$t/boss.cmd"
sleep 900 > "$t/boss.cmd" &
CHECK_PIDS+=($!)
BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_ADMIN="setting open_registration on" \
	BUILDAT_JOIN_NAME=kitboss timeout 300 bin/buildat -C "$t/client_cache" \
	-D "$t/cu" -s localhost:$SERVER_PORT -w 1024x700 -l 3 -c - \
	< "$t/boss.cmd" > "$CL" 2>&1 &
BOSS=$!
CHECK_PIDS+=($BOSS)
exec 3> "$t/boss.cmd"
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 60 "kit editor: edit rights: yes"
cmd "max_fps 30"
ed '{"op": "mode", "on": true}'
# The type, and the same with a changed source (the part comes again: its
# on_add, its "add")
cat > "$t/server.lua" <<'EOF'
return {
	version = 1,
	state = {picked = {default = {}, per_player = true}},
	on_report = function(c, by, v)
		c:log("report by " .. by .. " " .. c:name(by) .. ": " .. (type(v) == "table" and
				"cell " .. tostring(v.cell) .. " by " .. tostring(v.by) or tostring(v)))
		if type(v) == "table" then
			c.state.picked[by] = v.cell
		end
	end,
}
EOF
cat > "$t/client.lua" <<'EOF'
local kit = require("buildat/module/kit")
local magic = require("buildat/extension/urho3d")
-- The middle and the six round it, r 1
local CELLS = {{0, 0}}
for k = 0, 5 do
	local a = math.rad(30 + k * 60)
	CELLS[#CELLS + 1] = {math.sqrt(3) * math.cos(a), math.sqrt(3) * math.sin(a)}
end
return {
	on_add = function(e)
		kit.report("add")
		local n = e.node:CreateChild("board")
		local l = {{pts = {{-3, -3}, {3, -3}, {3, 3}, {-3, 3}}, y = 0.01, color = "#202838"}}
		for i, c in ipairs(CELLS) do
			l[#l + 1] = {at = c, r = 0.95, y = 0.05, color = i == 3 and "#ffcc00" or "#3366cc"}
		end
		l[3].r = 0 / 0
		e:log("triangles with a NaN " .. kit.shapes(n, l))
		l[3].r = 0.95
		e:log("triangles " .. kit.shapes(n, l))
		kit.text(n, "Board", {at = {0, 0.1, 2.75}, size = 0.4, color = "#ffffff"})
		kit.text(n, "3", {at = {CELLS[3][1], 0.1, CELLS[3][2]}, size = 0.6, color = "#000000"})
		kit.text(n, "up", {at = {-2.5, 1, -2.5}, size = 0.4, face = "camera"})
		local p = e.node.worldTransform * magic.Vector3(CELLS[3][1], 0.05, CELLS[3][2])
		e:log(string.format("cell 3 at %.3f %.3f %.3f", p.x, p.y, p.z))
	end,
	on_state = function(e, key)
		e:log("on_state " .. key .. " " .. tostring(e:shown(key)))
	end,
	on_click = function(e, hit)
		local x, z = hit.at[1], hit.at[3]
		for i, c in ipairs(CELLS) do
			if (x - c[1]) ^ 2 + (z - c[2]) ^ 2 < 0.8 then
				e:log(string.format("click cell %d at %.2f %.2f", i, x, z))
				kit.report({cell = i, by = "player:999"})
				if i == 1 then
					local ok, why = kit.report(string.rep("x", 2000))
					e:log("big " .. tostring(ok) .. " " .. tostring(why))
					buildat.send_packet("kit:report", e.id .. ' "' .. string.rep("y", 1100) .. '"')
					buildat.send_packet("kit:report", e.id .. " {nope")
					for k = 1, 60 do
						kit.report(k)
					end
				end
				return true
			end
		end
	end,
}
EOF
python3 -I - "$t" <<'PY'
import json, sys
t = sys.argv[1]
src, client = open(t + "/server.lua").read(), open(t + "/client.lua").read()
for i in range(2):
	open("%s/type%d.cmd" % (t, i), "w").write("event kit_type " + json.dumps({"op": "put",
		"name": "board", "source": src + "\n" * i, "client": client + "\n" * i}) + "\n")
PY
cat "$t/type0.cmd" >&3
await "$CL" 0 20 "board: Saved"
ed '{"op": "place", "type": "kit/controls", "pos": [0, 1, 0]}'
await "$SL" 0 10 "An edit by kitboss: placed kit/controls 3\b"
ed '{"op": "set", "id": 3, "comp": 0, "param": "camera", "value": "top_down"}'
ed '{"op": "place", "type": "local/board", "pos": [4, 1, 0]}'
await "$SL" 0 10 "An edit by kitboss: placed local/board 4\b"
ed '{"op": "place", "type": "kit/button", "pos": [2, 1, -1]}'
await "$SL" 0 10 "An edit by kitboss: placed kit/button 5\b"
ed '{"op": "place", "type": "local/board", "pos": [-5, 5, 0], "pitch": 90}'
await "$SL" 0 10 "An edit by kitboss: placed local/board 6\b"
echo "ok: placed: kit/controls 3 (top_down), local/board 4, kit/button 5 over its cell 5, local/board 6 stood up"

# 1. Drawn
ed '{"op": "mode", "on": false}'
await "$CL" 0 20 "kit: controls: camera top_down"
await "$CL" 0 20 "kit: entity 4's client part: triangles [0-9]"
tr=$(grep -a "kit: entity 4's client part: triangles " "$CL" | tail -2)
echo "$tr" | grep -q "triangles with a NaN 26$" || fail "not 26 triangles with a NaN radius: $tr"
echo "$tr" | grep -q "triangles 30$" || fail "not 30 triangles drawn: $tr"
echo "ok: kit.shapes: 30 triangles, 26 with one hexagon's radius NaN"

# 2. A click on cell 3 (local 0, 1.73: the world's 4, 1.73), reported; the
# value's by not taken
m=$(wc -c < "$SL"); mc=$(wc -c < "$CL")
cmd "frames 20" "screenshot $t/board.png" "event kit_click_at 4 1.05 1.732" "sync 5000"
await "$CL" "$mc" 10 "kit: entity 4's client part: click cell 3 at "
await "$SL" "$m" 10 "report by player:[0-9]+ kitboss: cell 3 by player:999"
by=$(since "$SL" "$m" | grep -aoP 'report by \Kplayer:[0-9]+(?= kitboss: cell 3)' | head -1)
[ -n "$by" ] && [ "$by" != "player:999" ] || fail "on_report's by is \"$by\", not kitboss's ($SL)"
echo "ok: $(since "$CL" "$mc" | grep -a "click cell 3" | tail -1 | sed 's/.*part: //'); on_report's by $by (kitboss's), the value's player:999 not taken"
# ([KIT_BOARD_GAMES] the per_player state picked set: the part's on_state)
await "$CL" "$mc" 10 "kit: entity 4's client part: on_state picked 3$"
echo "ok: the per_player state picked set by on_report: the part's on_state(e, \"picked\"), shown 3"

# 3. Through the mouse at the same screen point; the stood-up board
xy=$(since "$CL" "$mc" | grep -aoP 'kit: a click at \K[0-9]+,[0-9]+' | tail -1)
[ -n "$xy" ] || fail "no screen point of the click ($CL)"
m=$(wc -c < "$SL"); mc=$(wc -c < "$CL")
cmd "mouse_pos ${xy%,*} ${xy#*,}" "frames 3" "mouse_click left" "frames 3" "sync 5000"
await "$CL" "$mc" 10 "kit: entity 4's client part: click cell 3 at "
await "$SL" "$m" 10 "report by player:[0-9]+ kitboss: cell 3 by player:999"
echo "ok: a mouse click at $xy: cell 3 again"
p6=$(grep -aoP "kit: entity 6's client part: cell 3 at \K.*" "$CL" | tail -1)
[ -n "$p6" ] || fail "board 6 told no cell 3 ($CL)"
mc=$(wc -c < "$CL")
cmd "event kit_click_at $p6" "sync 5000"
await "$CL" "$mc" 10 "kit: entity 6's client part: click cell [0-9]"
since "$CL" "$mc" | grep -aq "kit: entity 6's client part: click cell 3 at " ||
	fail "board 6 stood up: not cell 3: $(since "$CL" "$mc" | grep -a 'click cell' | tail -1)"
echo "ok: board 6 stood up, its cell 3 at $p6: $(since "$CL" "$mc" | grep -a "click cell" | tail -1 | sed 's/.*part: //')"

# 4. Too big, not JSON, too many
m=$(wc -c < "$SL"); mc=$(wc -c < "$CL")
cmd "event kit_click_at 4 1.05 0" "sync 5000"
await "$CL" "$mc" 10 "kit: entity 4's client part: big false over 1 KB"
xym=$(since "$CL" "$mc" | grep -aoP 'kit: a click at \K[0-9]+,[0-9]+' | tail -1)
[ -n "$xym" ] || fail "no screen point of the middle cell's click ($CL)"
await "$SL" "$m" 10 "A report of 4 \"yyy.* from kitboss dropped: over 1 KB"
await "$SL" "$m" 10 "A report of 4 \\{nope from kitboss dropped: not JSON"
await "$SL" "$m" 10 "dropped: too many a second"
for i in $(seq 50); do
	took=$(since "$SL" "$m" | grep -ac "report by player:[0-9]* kitboss: [0-9]")
	dropped=$(since "$SL" "$m" | grep -ac "from kitboss dropped: too many a second")
	[ $((took + dropped)) -ge 60 ] && break
	sleep 0.2
done
[ "$took" -ge 35 ] && [ "$took" -le 42 ] && [ $((took + dropped)) -eq 60 ] ||
	fail "of 60 at once $took taken, $dropped dropped, not ~38 and the rest ($SL)"
for i in $(seq 25); do [ -s "$t/board.png" ] && break; sleep 0.2; done
[ -s "$t/board.png" ] || fail "no screenshot $t/board.png"
grep -a "kit: entity [46]'s client part .*failed\|client part on_" "$CL" && fail "the part failed ($CL)"
echo "ok: 2000 bytes refused on the client, 1100 and not-JSON dropped by the server; of 60 at once $took taken, $dropped dropped"

# 5. A usable entity in front of the board takes the click
mc=$(wc -c < "$CL")
cmd "event kit_click_at 2 1.3 -1" "sync 5000"
await "$CL" "$mc" 10 "kit: use 5$"
since "$CL" "$mc" | grep -a "click cell" && fail "the part had the click on the button ($CL)"
echo "ok: a click on the button over cell 5 used it, not the part's"

# 8. [KIT_PART_DRAG] Pressed, dragged, let go
cat > "$t/slide.lua" <<'EOF'
return {
	version = 1,
	state = {n = {default = {}, per_player = true}},
	on_report = function(c, by, v) c.state.n[by] = v.n end,
}
EOF
cat > "$t/slide_client.lua" <<'EOF'
local kit = require("buildat/module/kit")
local function p2(p) return string.format("%.2f %.2f", p[1], p[3]) end
local drags, was = 0, "?"
return {
	on_add = function(e)
		kit.shapes(e.node:CreateChild("board"), {{pts = {{-2, -2}, {2, -2}, {2, 2}, {-2, 2}},
			y = 0.02, color = "#804020"}})
	end,
	on_press = function(e, hit)
		local x, z = hit.at[1], hit.at[3]
		if math.abs(x) > 2 or math.abs(z) > 2 or (x > 1 and z < 0) then
			return false
		end
		drags = 0
		e:log("press at " .. p2(hit.at))
		return true
	end,
	on_drag = function(e, hit)
		drags = drags + 1
	end,
	on_release = function(e, hit)
		e:log(string.format("release at %s from %s, moved %s, cancelled %s, %d drags, %s",
				p2(hit.at), p2(hit.from), tostring(hit.moved), tostring(hit.cancelled), drags,
				hit.secs < 60 and "timed" or "late"))
		if hit.moved or hit.cancelled or hit.at[3] < 1 then
			return
		end
		if hit.at[1] > 0 then
			e:predict("n", 7, 30)
			kit.report({n = 5})
		else
			e:predict("n", 9, 0.5)
		end
	end,
	on_click = function(e, hit)
		if math.abs(hit.at[1]) < 2 and math.abs(hit.at[3]) < 2 then
			e:log("click at " .. p2(hit.at))
			return true
		end
	end,
	on_state = function(e, key) e:log("on_state " .. key .. " " .. tostring(e:shown(key))) end,
	on_update = function(e)
		local n = e:shown("n")
		if n ~= was then
			was = n
			e:log("n now " .. tostring(n))
		end
	end,
}
EOF
cat > "$t/tile.lua" <<'EOF'
return {
	version = 1,
	usable = true,
	use_when = "open",
	look = {shape = "box", size = {0.8, 0.2, 0.8}, color = "#ffffff"},
	state = {open = {default = {}, per_player = true}},
	on_use = function(c, by)
		c:log("tile used by " .. c:name(by))
		c.state.open[by] = false
	end,
}
EOF
ed '{"op": "mode", "on": true}'
python3 -I - "$t" >&3 <<'PY'
import json, sys
t = sys.argv[1]
rd = lambda n: open("%s/%s.lua" % (t, n)).read()
print("event kit_type " + json.dumps({"op": "put", "name": "slide", "source": rd("slide"),
	"client": rd("slide_client")}))
print("event kit_type " + json.dumps({"op": "put", "name": "tile", "source": rd("tile")}))
PY
await "$CL" 0 20 "slide: Saved"
await "$CL" 0 20 "tile: Saved"
ed '{"op": "place", "type": "local/slide", "pos": [-1, 1, -5]}'
await "$SL" 0 10 "An edit by kitboss: placed local/slide 7\b"
ed '{"op": "place", "type": "local/tile", "pos": [-0.5, 1, -4.2]}'
await "$SL" 0 10 "An edit by kitboss: placed local/tile 8\b"
ed '{"op": "mode", "on": false}'
S7="kit: entity 7's client part:"
# (the screen's point of a point in the world, clicked there: "x y" in XY)
click_at() # <x> <y> <z>
{
	mc=$(wc -c < "$CL")
	cmd "event kit_click_at $1 $2 $3" "sync 5000"
	await "$CL" "$mc" 10 "kit: a click at [0-9]+,[0-9]+"
	XY=$(since "$CL" "$mc" | grep -aoP 'kit: a click at \K[0-9]+,[0-9]+' | tail -1 | tr , ' ')
}
await "$CL" 0 20 "$S7 n now nil"
# A tap: predicted 7 till the server's 5; 9 till its half second is up
click_at 0 1 -3.6
await "$CL" "$mc" 10 "$S7 release at 1.00 1.40 from 1.00 1.40, moved false, cancelled false, 0 drags, timed"
await "$CL" "$mc" 10 "$S7 on_state n 5"
A=$XY
click_at -2 1 -3.6
await "$CL" "$mc" 10 "$S7 n now 9"
await "$CL" "$mc" 10 "$S7 n now 5"
ns=$(grep -aoP "$S7 n now \K.*" "$CL" | tr '\n' ' ')
[ "$ns" = "nil 7 5 9 5 " ] || fail "the per_player state drawn \"$ns\", not nil 7 5 9 5 ($CL)"
grep -aq "$S7 click at" "$CL" && fail "a taken press was an on_click too ($CL)"
echo "ok: two taps taken by on_press, moved false, no on_click; the per_player n drawn $ns"
# Two taps in one frame: both the part's, neither an on_click
mc=$(wc -c < "$CL")
cmd "event kit_click_at -2 1 -5.5" "event kit_click_at -2.5 1 -5.5" "sync 5000"
await "$CL" "$mc" 10 "$S7 release at -1.00 -0.50 from -1.00 -0.50, moved false"
await "$CL" "$mc" 10 "$S7 release at -1.50 -0.50 from -1.50 -0.50, moved false"
grep -aq "$S7 click at" "$CL" && fail "a press right after another's lift was an on_click ($CL)"
click_at 0.5 1 -6
await "$CL" "$mc" 10 "$S7 click at 1.50 -1.00"
since "$CL" "$mc" | grep -aq "$S7 press" && fail "the declined corner's press taken ($CL)"
echo "ok: a press on_press declined: on_click"
# The tile over it: used, then this player's own open false: the board's
click_at -0.5 1.1 -4.2
await "$CL" "$mc" 10 "kit: use 8$"
await "$SL" 0 10 "tile used by kitboss"
cmd "frames 10"
click_at -0.5 1.1 -4.2
await "$CL" "$mc" 10 "$S7 release at 0\.[45].*moved false"
since "$CL" "$mc" | grep -a "kit: use 8$" && fail "the tile used with its use_when false for kitboss ($CL)"
echo "ok: use_when by a per_player state: the tile used once, then clicked through"
# The mouse, from A to past the board's right edge (world 3.5, -5: local 4.5)
drag() # <x y> <x y>
{
	mc=$(wc -c < "$CL")
	cmd "mouse_pos $1" "frames 3" "mouse_down left" "frames 3" \
		"mouse_pos $(((${1% *} + ${2% *}) / 2)) $(((${1#* } + ${2#* }) / 2))" "frames 3" \
		"mouse_pos $2" "frames 3"
}
click_at 3.5 1 -5
B=$XY
drag "$A" "$B"
cmd "mouse_up left" "sync 5000"
await "$CL" "$mc" 10 "$S7 release at 4\.[45][0-9] -?0\.0[0-9] from (0\.9|1\.0)[0-9] 1\.[34][0-9], moved true, cancelled false, [2-9] drags, timed"
echo "ok: the mouse's drag past the edge: $(since "$CL" "$mc" | grep -ao "release at.*")"
drag "$A" "$B"
cmd 'event kit_edit {"op": "stop"}'
await "$CL" "$mc" 10 "$S7 release at 4.*moved true, cancelled true"
await "$CL" "$mc" 1 "let go: cancelled \(the round\)"
cmd "mouse_up left" 'event kit_edit {"op": "play"}' "wait_log 10000 kit editor: the server is Running (by kitboss)"
echo "ok: a drag cancelled by the round's stop"
# The rts camera's
ed '{"op": "mode", "on": true}'
ed '{"op": "set", "id": 3, "comp": 0, "param": "camera", "value": "rts"}'
ed '{"op": "mode", "on": false}'
await "$CL" "$mc" 10 "kit: controls: camera rts"
cmd "frames 10"
click_at 0 1 -3.6; A2=$XY
click_at 2 1 -5; B2=$XY
# (that click's own, off the board: not the drag's, below)
await "$CL" "$mc" 10 "kit: rts: selected 0 \(click on none"
drag "$A2" "$B2"
cmd "mouse_up left" "sync 5000"
await "$CL" "$mc" 10 "$S7 release at (2\.9|3\.0)[0-9] .*moved true, cancelled false"
since "$CL" "$mc" | grep -a "kit: rts: selected" && fail "the drag was a selection box too ($CL)"
echo "ok: the same under the rts camera, no selection box"
# First person: the crosshair's; the view still while it is held
ed '{"op": "mode", "on": true}'
ed '{"op": "set", "id": 3, "comp": 0, "param": "camera", "value": "first_person"}'
ed '{"op": "mode", "on": false}'
await "$CL" "$mc" 10 "kit: controls: camera first_person"
mc=$(wc -c < "$CL")
cmd "frames 10" "look 191 -14" "frames 3" "mouse_down left" "frames 3" "mouse_move 40 0" "frames 3" \
	"mouse_move 40 0" "frames 3" "mouse_up left" "frames 3" "mouse_click left" "frames 3" \
	"mouse_move 40 0" "frames 3" "mouse_click left" "frames 3" "sync 5000"
for i in $(seq 50); do
	[ "$(since "$CL" "$mc" | grep -ac "$S7 release")" -ge 3 ] && break
	sleep 0.2
done
since "$CL" "$mc" | grep -aoP "$S7 release at \K.*" > "$t/fp.txt"
python3 -I - "$t/fp.txt" <<'PY' || fail "the crosshair's drag ($t/fp.txt, $CL)"
import re, sys
r = [re.match(r"(\S+) (\S+) from (\S+) (\S+), moved (\w+), cancelled false", l) for l in open(sys.argv[1])]
v = [(tuple(float(x) for x in m.groups()[:4]), m.group(5)) for m in r]
print("  ", v)
(a, m0), (b, m1), (c, m2) = v
assert m0 == "true" and abs(a[0] - a[2]) > 0.2, "not dragged"
assert m1 == m2 == "false"
assert abs(b[2] - a[2]) < 0.02 and abs(b[3] - a[3]) < 0.02, "the view turned under the drag"
assert abs(c[2] - b[2]) > 0.05, "the view not turned after it"
PY
echo "ok: the crosshair's drag in first person: the view still, turned by the mouse after it"
ed '{"op": "mode", "on": true}'
ed '{"op": "set", "id": 3, "comp": 0, "param": "camera", "value": "top_down"}'
ed '{"op": "mode", "on": false}'
await "$CL" "$mc" 10 "kit: controls: camera top_down"
cmd "frames 10" "screenshot $t/slide.png"
# A touchscreen's, another player
GL=$t/guest.log
mkfifo "$t/guest.cmd"
sleep 900 > "$t/guest.cmd" &
CHECK_PIDS+=($!)
BUILDAT_JOIN_NAME=kitguest BUILDAT_JOIN_CREATE=1 BUILDAT_TOUCH=1 timeout 200 \
	bin/buildat -C "$t/client_cache" -D "$t/cu_g" -s localhost:$SERVER_PORT -w 1024x700 \
	-l 3 -c - < "$t/guest.cmd" > "$GL" 2>&1 &
GUEST=$!
CHECK_PIDS+=($GUEST)
exec 4> "$t/guest.cmd"
gcmd() { printf '%s\n' "$@" >&4; }
await "$GL" 0 60 "Joined as kitguest"
await "$GL" 0 60 "$S7 n now nil"
await "$GL" 0 20 "kit: controls: camera top_down"
gcmd "max_fps 30" "frames 30" "event kit_click_at -0.5 1.1 -4.2" "sync 5000"
await "$GL" 0 20 "kit: use 8$"
echo "ok: the tile still kitguest's to use"
gcmd "event kit_click_at 0 1 -3.6" "event kit_click_at 3.5 1 -5" "sync 5000"
for i in $(seq 50); do
	[ "$(grep -ac "kit: a click at" "$GL")" -ge 3 ] && break
	sleep 0.2
done
GA=$(grep -aoP 'kit: a click at \K[0-9]+,[0-9]+' "$GL" | sed -n 2p | tr , ' ')
GB=$(grep -aoP 'kit: a click at \K[0-9]+,[0-9]+' "$GL" | sed -n 3p | tr , ' ')
mg=$(wc -c < "$GL")
gcmd "finger_down 1 $GA" "frames 3" "finger_move 1 $(((${GA% *} + ${GB% *}) / 2)) ${GA#* }" \
	"frames 3" "finger_move 1 $GB" "frames 3" "finger_up 1" "sync 5000"
await "$GL" "$mg" 10 "$S7 release at 4\.[45][0-9] -?0\.0[0-9] from (0\.9|1\.0)[0-9] 1\.[34][0-9], moved true, cancelled false, [2-9] drags"
echo "ok: a finger's drag: $(since "$GL" "$mg" | grep -ao "release at.*")"
mg=$(wc -c < "$GL")
gcmd "tap $GA" "frames 3" "finger_down 1 $GA" "frames 3" "finger_move 1 $GB" \
	"frames 3" "finger_down 2 700 600" "frames 3" "finger_move 2 750 650" "frames 3" \
	"finger_up 2" "finger_up 1" "frames 3" "sync 5000"
await "$GL" "$mg" 10 "let go: cancelled \(a second finger\)"
await "$GL" "$mg" 10 "$S7 release at 4.*moved true, cancelled true"
await "$GL" "$mg" 10 "kit: pinched the zoom to"
await "$GL" "$mg" 10 "$S7 release at .*moved false, cancelled false"
since "$GL" "$mg" | grep -a "$S7 click" && fail "a finger's taken tap was an on_click too ($GL)"
grep -a "client part on_\|Runtime error" "$CL" "$GL" && fail "a part failed ($CL, $GL)"
echo "ok: a second finger cancelled one and the two pinched the zoom; a finger's tap by on_press"
gcmd quit
exec 4>&-
wait $GUEST 2>/dev/null

# 6. kit/environment 9 (fast_physical, its default), then cartoon:
# kit.text's texts' material follows
cmd 'event kit_edit {"op": "mode", "on": true}' "wait_log 5000 kit editor: edit mode on"
mc=$(wc -c < "$CL")
ed '{"op": "place", "type": "kit/environment", "pos": [0, 1, 6]}'
await "$SL" 0 10 "An edit by kitboss: placed kit/environment 9\b"
await "$CL" "$mc" 20 "kit: kit.text: [0-9]+ texts' material physical"
await "$CL" "$mc" 5 "kit: kit.shapes: technique kit/KitVCol.xml"
# (in play: the camera of the middle cell's click)
mc2=$(wc -c < "$CL")
ed '{"op": "mode", "on": false}'
await "$CL" "$mc2" 20 "kit editor: edit mode off"
cmd "frames 10" "screenshot $t/physical.png"
cmd 'event kit_edit {"op": "mode", "on": true}' "wait_log 5000 kit editor: edit mode on"
ed '{"op": "set", "id": 9, "comp": 0, "param": "lighting", "value": "cartoon"}'
await "$CL" "$mc" 20 "kit: kit.text: [0-9]+ texts' material cartoon"
await "$CL" "$mc" 5 "kit: kit.shapes: technique Techniques/NoTextureUnlitVCol.xml"
mc2=$(wc -c < "$CL")
ed '{"op": "mode", "on": false}'
await "$CL" "$mc2" 20 "kit editor: edit mode off"
cmd "frames 10" "screenshot $t/cartoon.png"
cmd 'event kit_edit {"op": "mode", "on": true}' "wait_log 5000 kit editor: edit mode on"
since "$CL" "$mc" | grep -a "Runtime error" && fail "an error on the lighting's change ($CL)"
for i in $(seq 25); do [ -s "$t/cartoon.png" ] && break; sleep 0.2; done
# The middle cell's #3366cc as given under both (the exposure's metering
# made it near black under physical), and cell 3's black "3" over it
python3 -I - "$t" "$xym" "$xy" <<'PY' || fail "the board's colours ($t/physical.png, $t/cartoon.png)"
import sys
from PIL import Image
t = sys.argv[1]
(x, y), (x3, y3) = [map(int, a.split(",")) for a in sys.argv[2:4]]
for name in ("physical", "cartoon"):
	im = Image.open("%s/%s.png" % (t, name)).convert("RGB")
	ps = [im.getpixel((x + dx, y + dy)) for dx in range(-3, 4) for dy in range(-3, 4)]
	m = [sum(p[k] for p in ps) / len(ps) for k in range(3)]
	dark = sum(1 for dx in range(-6, 7) for dy in range(-6, 7)
		if sum(im.getpixel((x3 + dx, y3 + dy))) < 150)
	print("  under %s the middle cell #%02x%02x%02x, %d dark pixels of the 3" %
		((name,) + tuple(int(c) for c in m) + (dark,)))
	assert all(abs(a - b) <= 24 for a, b in zip(m, (0x33, 0x66, 0xcc))), name
	assert dark >= 8, name + ": no 3"
PY
echo "ok: $(since "$CL" "$mc" | grep -ao "kit.text: [0-9]* texts' material physical"), kit.shapes' KitVCol, then cartoon; the shapes' colours as given under both; physical.png, cartoon.png: look at them"

# 7. Its "add" as it was placed in the tools (the round runs from the
# start): dropped; the type put again with the round stopped: dropped
grep -aq 'A report of 4 "add" from kitboss dropped: in the tools' "$SL" ||
	fail "no \"add\" dropped in the tools ($SL)"
cmd 'event kit_edit {"op": "stop"}' "wait_log 10000 kit editor: the server is Ended (by kitboss)"
m=$(wc -c < "$SL")
cat "$t/type1.cmd" >&3
await "$SL" "$m" 20 "A report of 4 \"add\" from kitboss dropped: the round is stopped"
since "$SL" "$m" | grep -a "report by player:[0-9]* kitboss: add" &&
	fail "an \"add\" taken with the round stopped ($SL)"
echo "ok: \"add\" dropped in the tools and with the round stopped"
cmd quit
exec 3>&-
wait $BOSS 2>/dev/null
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
echo "PASS: a client part's board by kit.shapes and kit.text (a NaN shape left out alone), a click on its cell by on_click (kit_click_at, the mouse, a board stood up), its press, drag and release (a mouse, the rts camera, a crosshair, a finger), a per_player state predicted and use_when's, kit.report to on_report with the sender's by, the oversized, not-JSON, too fast, in the tools and stopped dropped, the texts relit; screenshots $t/board.png, $t/physical.png"
# vim: set noet ts=4 sw=4:
