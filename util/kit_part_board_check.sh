#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~50 s, ~2 min with a cold module cache (2026-12-25)
# covers: builtin/kit/client_lua/module.lua builtin/kit/client_lua/controls.lua builtin/kit/kit_play_ranged.h
# [KIT_REPORT] [KIT_PART_FLAT] A board a client part draws, on a fresh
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
#   6. kit/environment 7 (lighting fast_physical), then cartoon: kit.text's
#      texts and kit.shapes' unlit material given the lighting's each time,
#      the middle cell's #3366cc as given under both (physical.png,
#      cartoon.png);
#   7. "add" dropped as placed in the tools ("in the tools"), and as the
#      type is put again with the round stopped ("the round is stopped").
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

# 6. kit/environment 7 (fast_physical, its default), then cartoon:
# kit.text's texts' material follows
cmd 'event kit_edit {"op": "mode", "on": true}' "wait_log 5000 kit editor: edit mode on"
mc=$(wc -c < "$CL")
ed '{"op": "place", "type": "kit/environment", "pos": [0, 1, 6]}'
await "$SL" 0 10 "An edit by kitboss: placed kit/environment 7\b"
await "$CL" "$mc" 20 "kit: kit.text: [0-9]+ texts' material physical"
await "$CL" "$mc" 5 "kit: kit.shapes: technique kit/KitVCol.xml"
# (in play: the camera of the middle cell's click)
mc2=$(wc -c < "$CL")
ed '{"op": "mode", "on": false}'
await "$CL" "$mc2" 20 "kit editor: edit mode off"
cmd "frames 10" "screenshot $t/physical.png"
cmd 'event kit_edit {"op": "mode", "on": true}' "wait_log 5000 kit editor: edit mode on"
ed '{"op": "set", "id": 7, "comp": 0, "param": "lighting", "value": "cartoon"}'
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
echo "PASS: a client part's board by kit.shapes and kit.text (a NaN shape left out alone), a click on its cell by on_click (kit_click_at, the mouse, a board stood up), kit.report to on_report with the sender's by, the oversized, not-JSON, too fast, in the tools and stopped dropped, the texts relit; screenshots $t/board.png, $t/physical.png"
# vim: set noet ts=4 sw=4:
