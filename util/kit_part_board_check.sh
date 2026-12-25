#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~40 s, ~2 min with a cold module cache (2026-12-25)
# covers: builtin/kit/client_lua/module.lua builtin/kit/client_lua/controls.lua builtin/kit/kit_play_ranged.h
# [KIT_REPORT] [KIT_PART_FLAT] A board a client part draws, on a fresh
# Workbench project: kitboss (the admin, 1024x700) puts kit/controls 3 (the
# top_down camera) and local/board 4 at 4, 1, 0, whose part draws 7 hexagons
# and a square under them with kit.shapes, a flat label and one facing the
# camera with kit.text. Then in play:
#   1. the part logs the triangles made (7 hexagons of 4, a square of 2);
#   2. a click at cell 3's middle (event kit_click_at): on_click's hit.at
#      in cell 3, kit.report{cell = 3, by = "player:1"} taken by the server's
#      on_report with kitboss's by (not the value's) and the cell;
#   3. kit.report of 2000 bytes refused on the client (false, "over 1 KB"),
#      a raw kit:report of 1100 bytes dropped by the server ("over 1 KB"),
#      60 reports at once: 40 or so taken (the burst), the rest dropped
#      ("too many a second"); board.png: look at it;
#   4. a click on kit/button 5 standing over cell 5: the button used, the
#      part not given it.
# KEEP_TMP=1 keeps $t/board.png.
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
python3 -I - > "$t/type.cmd" <<'PY'
import json
src = '''return {
	version = 1,
	on_report = function(c, by, v)
		c:log("report by " .. by .. " " .. c:name(by) .. ": " .. (type(v) == "table" and
				"cell " .. tostring(v.cell) .. " by " .. tostring(v.by) or tostring(v)))
	end,
}'''
client = '''local kit = require("buildat/module/kit")
-- The middle and the six round it, r 1
local CELLS = {{0, 0}}
for k = 0, 5 do
	local a = math.rad(30 + k * 60)
	CELLS[#CELLS + 1] = {math.sqrt(3) * math.cos(a), math.sqrt(3) * math.sin(a)}
end
return {
	on_add = function(e)
		local n = e.node:CreateChild("board")
		local l = {{pts = {{-3, -3}, {3, -3}, {3, 3}, {-3, 3}}, y = 0.01, color = "#202838"}}
		for i, c in ipairs(CELLS) do
			l[#l + 1] = {at = c, r = 0.95, y = 0.05, color = i == 3 and "#ffcc00" or "#3366cc"}
		end
		e:log("triangles " .. kit.shapes(n, l))
		kit.text(n, "Board", {at = {0, 0.1, 2.75}, size = 0.4, color = "#ffffff"})
		kit.text(n, "3", {at = {CELLS[3][1], 0.1, CELLS[3][2]}, size = 0.6, color = "#000000"})
		kit.text(n, "up", {at = {-2.5, 1, -2.5}, size = 0.4, face = "camera"})
	end,
	on_click = function(e, hit)
		local x, z = hit.at[1], hit.at[3]
		for i, c in ipairs(CELLS) do
			if (x - c[1]) ^ 2 + (z - c[2]) ^ 2 < 0.8 then
				e:log(string.format("click cell %d at %.2f %.2f", i, x, z))
				kit.report({cell = i, by = "player:1"})
				local ok, why = kit.report(string.rep("x", 2000))
				e:log("big " .. tostring(ok) .. " " .. tostring(why))
				buildat.send_packet("kit:report", e.id .. ' "' .. string.rep("y", 1100) .. '"')
				for k = 1, 60 do
					kit.report(k)
				end
				return true
			end
		end
	end,
}'''
print("event kit_type " + json.dumps({"op": "put", "name": "board", "source": src,
	"client": client}))
PY
cat "$t/type.cmd" >&3
await "$CL" 0 20 "board: Saved"
ed '{"op": "place", "type": "kit/controls", "pos": [0, 1, 0]}'
await "$SL" 0 10 "An edit by kitboss: placed kit/controls 3\b"
ed '{"op": "set", "id": 3, "comp": 0, "param": "camera", "value": "top_down"}'
ed '{"op": "place", "type": "local/board", "pos": [4, 1, 0]}'
await "$SL" 0 10 "An edit by kitboss: placed local/board 4\b"
ed '{"op": "place", "type": "kit/button", "pos": [2, 1, -1]}'
await "$SL" 0 10 "An edit by kitboss: placed kit/button 5\b"
echo "ok: placed: kit/controls 3 (top_down), local/board 4, kit/button 5 over its cell 5"

# 1. Drawn
ed '{"op": "mode", "on": false}'
await "$CL" 0 20 "kit: controls: camera top_down"
await "$CL" 0 20 "kit: entity 4's client part: triangles "
tr=$(grep -a "kit: entity 4's client part: triangles " "$CL" | tail -1)
echo "$tr" | grep -q "triangles 30$" || fail "not 30 triangles drawn: $tr"
echo "ok: kit.shapes: 30 triangles"

# 2. A click on cell 3 (local 0, 1.73: the world's 4, 1.73), reported
m=$(wc -c < "$SL")
cmd "frames 20" "screenshot $t/board.png" "event kit_click_at 4 1.05 1.732" "sync 5000"
await "$CL" 0 10 "kit: entity 4's client part: click cell 3 at "
await "$SL" "$m" 10 "report by player:[0-9]+ kitboss: cell 3 by player:1"
echo "ok: $(grep -a "click cell 3" "$CL" | tail -1 | sed 's/.*part: //'); on_report: $(grep -ao "report by player:[0-9]* kitboss: cell 3" "$SL" | head -1)"

# 3. Too big, too many
await "$CL" 0 10 "kit: entity 4's client part: big false over 1 KB"
await "$SL" "$m" 10 "A report of 4 \"yyy.* from kitboss dropped: over 1 KB"
await "$SL" "$m" 10 "dropped: too many a second"
for i in $(seq 50); do
	took=$(tail -c +$((m + 1)) "$SL" | grep -ac "report by player:[0-9]* kitboss: [0-9]")
	dropped=$(tail -c +$((m + 1)) "$SL" | grep -ac "from kitboss dropped: too many a second")
	[ $((took + dropped)) -ge 60 ] && break
	sleep 0.2
done
[ "$took" -ge 38 ] && [ "$took" -le 42 ] && [ $((took + dropped)) -eq 60 ] ||
	fail "of 60 at once $took taken, $dropped dropped, not ~39 and the rest ($SL)"
for i in $(seq 25); do [ -s "$t/board.png" ] && break; sleep 0.2; done
[ -s "$t/board.png" ] || fail "no screenshot $t/board.png"
grep -a "kit: entity 4's client part .*failed\|client part on_" "$CL" && fail "the part failed ($CL)"
echo "ok: 2000 bytes refused on the client, 1100 dropped by the server; of 60 at once $took taken, $dropped dropped"

# 4. A usable entity in front of the board takes the click
mc=$(wc -c < "$CL")
cmd "event kit_click_at 2 1.3 -1" "sync 5000"
await "$CL" "$mc" 10 "kit: use 5$"
tail -c +$((mc + 1)) "$CL" | grep -a "click cell" && fail "the part had the click on the button ($CL)"
echo "ok: a click on the button over cell 5 used it, not the part's"
cmd quit
exec 3>&-
wait $BOSS 2>/dev/null
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
echo "PASS: a client part's board by kit.shapes and kit.text, a click on its cell by on_click, kit.report to on_report with the sender's by, the oversized and the too fast dropped; screenshot $t/board.png"
# vim: set noet ts=4 sw=4:
