#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1.5 min (2026-12-25)
# covers: builtin/kit/types/table.lua builtin/kit/types/seat.lua builtin/kit/kit_play_bots.h builtin/kit/kit_play_grants.h builtin/kit/client_lua/controls.lua builtin/kit/client_lua/players.lua
# [KIT_TABLE_IN_WORLD] Tables in a room one walks into (as kit_table_check's
# setup; the clients at 1024x700, kitbob's a touchscreen). A first-person game:
# kit/spawner, the prefab rtable (kit/table with who chairs, order chair, mode
# order; rgame, whose client part draws a 3 x 3 board, reports a cell clicked and
# keeps the table's rules; a table, three chairs, a button on it and one 7 m off)
# placed twice, A before the spawner and B past a wall, and a button of nobody's.
#   1. kitbob and kitcat use a chair of A each: the view eased to A, the pointer
#      a cursor, no movement; A's roster has them, B's nobody; kitboss walks by:
#      in neither roster, sees them sit.
#   2. start on A: began in the chairs' order; kitbob's click on a cell (from
#      the chair) his move, kitcat's hers; the table's far button by kitcat, on
#      the screen and by kit:use.
#   3. Refused: kitboss's click on A's board from across the room (his part not
#      asked), a raw kit:report of his to it dropped while kitbob's and
#      kitcat's come, his use of A's button (take a chair first), a taken chair,
#      kitcat's use of the button of nobody's (not at this table).
#   4. kitcat's F: up where she stood, the view back, away at A; kitboss sits in
#      her chair meanwhile: watching; she sits in the third: back.
#   5. kitboss gets up, sits at B: a game there, A's roster without him.
#      kitbob's touch bar: Exit and Menu; Exit tapped: up;
#      a kit/seat under no table is a bench, the camera the game's. kitcat quits
#      in her chair: away.
#   6. The same prefab as the whole game: kit/controls' body false: nobody
#      sits, both seated by start at B, kitboss's click his move.
# Screenshots for a look (KEEP_TMP=1): seated.png, ease.png, walker.png,
# touch.png, whole.png.
#   util/kit_table_room_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v weston > /dev/null || skip "no weston"
command -v Xwayland > /dev/null || skip "no Xwayland"
if check_pgrep buildat_server > /dev/null || check_pgrep buildat > /dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_table_room; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_WORKBENCH_STONE=1
export BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_CREATE=1
export BUILDAT_WORKBENCH_TYPES="$t/user/apps/workbench/check_types"
mkdir -p "$BUILDAT_WORKBENCH_TYPES"
cat > "$BUILDAT_WORKBENCH_TYPES/rgame.lua" <<'LUA'
return {
	version = 1,
	component = true,
	reads_players = true,
	inputs = {began = "any", turn = "string", ended = "string", left = "string",
		back = "string", probe = "none"},
	state = {
		cells = {default = {}, shared = true},
		probe = {default = 0, shared = true},
		names = {default = {}},
	},
	on_input = function(c, input, value, by)
		if input == "probe" then
			return c:after(1, "probe") -- (kitboss out of the tools by then)
		elseif input == "began" then
			c.state.cells, c.state.names = {}, {}
			local l = {}
			for _, s in ipairs(value) do
				l[#l + 1] = s.seat .. ":" .. s.name .. "@" .. s.entity
				c.state.names[s.by] = s.seat
			end
			value = table.concat(l, ",")
		elseif input ~= "ended" then
			value = c:name(value)
		end
		c:log("rgame " .. input .. " " .. tostring(value))
	end,
	on_timer = function(c)
		c.state.probe = c.state.probe + 1
	end,
	on_report = function(c, by, v)
		c:log("rgame report " .. tostring(v) .. " by " .. c:name(by))
		local seat = c.state.names[by]
		if type(v) == "number" and v >= 1 and v <= 9 and seat and
				not c.state.cells[tostring(v)] then
			c.state.cells[tostring(v)] = seat
			c:send(c.id, "done", nil, by)
		end
	end,
}
LUA
cat > "$BUILDAT_WORKBENCH_TYPES/rgame.client.lua" <<'LUA'
local kit = require("buildat/module/kit")
local said, probed, boards = {}, {}, {}
local COLORS = {"#e05040", "#4080e0", "#40b060"}
local function draw(e)
	local l = {{pts = {{-1.15, -1.15}, {1.15, -1.15}, {1.15, 1.15}, {-1.15, 1.15}},
		y = 0.01, color = "#f0e8d0"}}
	local cells = type(e.state.cells) == "table" and e.state.cells or {}
	for i = 1, 9 do
		local x, z = ((i - 1) % 3 - 1) * 0.74, (math.floor((i - 1) / 3) - 1) * 0.74
		l[#l + 1] = {pts = {{x - 0.34, z - 0.34}, {x + 0.34, z - 0.34},
			{x + 0.34, z + 0.34}, {x - 0.34, z + 0.34}}, y = 0.02,
			color = COLORS[tonumber(cells[tostring(i)])] or "#8a7a60"}
	end
	kit.shapes(boards[e.id], l)
end
return {
	on_add = function(e)
		boards[e.id] = e.node:CreateChild("board")
		draw(e)
		for i = 1, 9 do
			kit.text(boards[e.id], tostring(i), {at = {((i - 1) % 3 - 1) * 0.74, 0.04,
				(math.floor((i - 1) / 3) - 1) * 0.74}, size = 0.3, color = "#ffffff"})
		end
	end,
	on_state = function(e, key)
		if key == "cells" then draw(e) end
	end,
	on_click = function(e, hit)
		local x, z = math.floor(hit.at[1] / 0.74 + 1.5), math.floor(hit.at[3] / 0.74 + 1.5)
		e:log("asked for a click at " .. x .. "," .. z)
		if x >= 0 and x < 3 and z >= 0 and z < 3 then
			kit.report(z * 3 + x + 1)
			return true
		end
	end,
	on_update = function(e)
		local l = {}
		for _, s in ipairs(type(e.state.seats) == "table" and e.state.seats or {}) do
			l[#l + 1] = tostring(s.name) .. ":" .. tostring(s.seat) .. ":" .. tostring(s.state)
		end
		l = "rgame seats " .. tostring(e.state.phase) .. " " .. table.concat(l, " ")
		if said[e.id] ~= l then
			said[e.id] = l
			e:log(l)
		end
		local p = tonumber(e.state.probe) or 0
		if probed[e.id] and probed[e.id] ~= p then
			buildat.send_packet("kit:report", e.id .. ' "probe"')
		end
		probed[e.id] = p
	end,
}
LUA
# (the table's entity at the table's top: its part's board lies there)
python3 -I - "$BUILDAT_WORKBENCH_TYPES" <<'PY'
import json, sys
def part(id, parent, name, pos, size, color):
	return {"id": id, "parent": parent, "name": name, "pos": pos, "components": [
		{"type": "kit/part", "version": 1, "params": {"size": size, "color": color}}]}
def chair(id, name, pos, yaw):
	return {"id": id, "parent": 1, "name": name, "pos": pos, "yaw": yaw, "components": [
		{"type": "kit/seat", "version": 1, "params": {}}]}
stool, wood = [0.5, 0.45, 0.5], "#7a5030"
json.dump({"format": "kit_prefab", "author": "workbench", "name": "rtable", "version": 1,
	"entities": [
	{"id": 1, "parent": 0, "name": "table", "pos": [0, 0.25, 0], "components": [
		{"type": "kit/table", "version": 1, "params": {"mode": "order", "who": "chairs",
			"order": "chair", "follow": "none", "settle": 0.2}},
		{"type": "workbench/rgame", "version": 1, "params": {}}]},
	chair(2, "chair 1", [0, -0.25, -1.8], 0),
	chair(3, "chair 2", [0, -0.25, 1.8], 180),
	chair(4, "chair 3", [1.8, -0.25, 0], 270),
	part(5, 1, "top", [0, -0.05, 0], [2.5, 0.1, 2.5], wood),
	part(6, 1, "leg", [0, -0.42, 0], [0.4, 0.65, 0.4], wood),
	{"id": 7, "parent": 1, "name": "bell", "pos": [1.0, 0.1, 1.05], "components": [
		{"type": "kit/button", "version": 1, "params": {}}]},
	{"id": 8, "parent": 1, "name": "far bell", "pos": [-5, -0.25, 5], "components": [
		{"type": "kit/button", "version": 1, "params": {}}]},
	part(9, 2, "stool 1", [0, -0.27, 0], stool, wood),
	part(10, 3, "stool 2", [0, -0.27, 0], stool, wood),
	part(11, 4, "stool 3", [0, -0.27, 0], stool, wood)]},
	open(sys.argv[1] + "/rtable.prefab.json", "w"))
json.dump({"format": "kit_prefab", "author": "workbench", "name": "bench", "version": 1,
	"entities": [{"id": 1, "parent": 0, "name": "bench", "pos": [0, 0, 0], "components": [
		{"type": "kit/part", "version": 1, "params": {"size": [1, 0.4, 0.5]}},
		{"type": "kit/seat", "version": 1, "params": {}}]}]},
	open(sys.argv[1] + "/bench.prefab.json", "w"))
json.dump({"format": "kit_prefab", "author": "workbench", "name": "walls", "version": 1,
	"entities": [part(1, 0, "back", [0, 1, 10], [16, 3, 0.3], "#c8b890"),
	part(2, 0, "left", [-8, 1, 3], [0.3, 3, 14], "#b0a080"),
	part(3, 0, "right", [8, 1, 3], [0.3, 3, 14], "#b0a080"),
	part(4, 0, "picture", [-3, 1.4, 9.8], [2, 1.2, 0.1], "#3060a0")]},
	open(sys.argv[1] + "/walls.prefab.json", "w"))
PY
sock=buildat-ktroom-$$
weston --backend=headless --xwayland --socket=$sock --width=1400 \
	--height=800 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
SL=$t/srv.log CL=$t/boss.log BL=$t/bob.log AL=$t/cat.log
mark() { wc -c < "$1"; }
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		tail -c +$(($2 + 1)) "$1" | grep -qaE "$4" && return 0
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($SL)"
}
none() # <log> <offset> <regex> <why>
{
	tail -c +$(($2 + 1)) "$1" | grep -qaE "$3" && fail "$4 ($1)"
	return 0
}
boss() { printf '%s\n' "$@" >&3; }
bob() { printf '%s\n' "$@" >&4; }
cat_() { printf '%s\n' "$@" >&5; }
edit() # <op json>: an edit by kitboss, its server log line
{
	local m
	m=$(mark "$SL")
	boss "event kit_edit $1"
	await "$SL" "$m" 10 "An edit by kitboss: "
	EDIT=$(tail -c +$((m + 1)) "$SL" | grep -aoE "An edit by kitboss: .*" | head -1)
}
prefab() # <name> <pos>: its first entity's id in ID
{
	edit "{\"op\": \"place\", \"prefab\": \"workbench/$1\", \"pos\": [$2], \"detached\": true}"
	ID=$(grep -oP "placed prefab workbench/$1 detached as \\K[0-9]+" <<< "$EDIT")
	[ -n "$ID" ] || fail "no id in \"$EDIT\""
}
op() # <op> <the editor's line>: kitboss's play, stop, mode
{
	local m
	m=$(mark "$CL")
	boss "event kit_edit $1"
	await "$CL" "$m" 20 "$2"
}
walk() # <x,y,z>: kitboss's body put there
{
	op '{"op": "mode", "on": true}' "kit editor: edit mode on"
	boss "event kit_edit {\"op\": \"walk_here\", \"pos\": [$1]}"
	await "$SL" "$m" 10 "kitboss walks here: "
	op '{"op": "mode", "on": false}' "kit editor: edit mode off"
}
try() # <id> <input>: by kitboss, a moment in edit mode
{
	op '{"op": "mode", "on": true}' "kit editor: edit mode on"
	boss "event kit_edit {\"op\": \"try\", \"id\": $1, \"input\": \"$2\", \"as\": \"kitboss\"}"
	await "$SL" "$m" 10 "A try of entity $1's \"$2\""
	op '{"op": "mode", "on": false}' "kit editor: edit mode off"
}
shot() # <who> <png>
{
	local i
	$1 "frames 5" "screenshot $t/$2"
	for i in $(seq 50); do [ -s "$t/$2" ] && return; sleep 0.2; done
	fail "no screenshot $t/$2"
}
# (-l 4: the server's drops are verbose)
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 4 ||
	fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
join() # <name> <log> <env>...: a client on weston, commands by "$t/<name>.cmd"
{
	local n=$1 l=$2
	shift 2
	mkfifo "$t/$n.cmd"
	sleep 900 > "$t/$n.cmd" &
	CHECK_PIDS+=($!)
	( export "$@"; DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 timeout 400 \
		bin/buildat -C "$t/client_cache" -D "$t/cu_$n" -s localhost:$SERVER_PORT \
		-w 1024x700 -l 3 -o sound_mute=1 -c - < "$t/$n.cmd" > "$l" 2>&1 ) &
	CHECK_PIDS+=($!)
}
join boss "$CL" BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_CODE=$code \
	BUILDAT_JOIN_ADMIN="setting open_registration on"
exec 3> "$t/boss.cmd"
await "$CL" 0 120 "Joined as kitboss"
boss "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 30 "kit editor: edit rights: yes"
boss "max_fps 20"
op '{"op": "mode", "on": true}' "kit editor: edit mode on"
op '{"op": "stop"}' "kit editor: the server is Ended"
edit '{"op": "place", "type": "kit/controls", "pos": [0, 1, -3]}'
C=$(grep -oP 'placed kit/controls \K[0-9]+' <<< "$EDIT")
edit '{"op": "place", "type": "kit/spawner", "pos": [0, 1, 0]}'
edit '{"op": "place", "type": "kit/button", "pos": [-2, 1, 1]}'
NB=$(grep -oP 'placed kit/button \K[0-9]+' <<< "$EDIT")
prefab bench -3,1,1; BENCH=$ID
prefab walls 0,1,0
prefab rtable 0,1,4; A=$ID
prefab rtable 14,1,4; B=$ID
[ -n "$C" ] && [ -n "$NB" ] || fail "no ids ($SL)"
op '{"op": "play"}' "kit editor: the server is Running"
op '{"op": "mode", "on": false}' "kit editor: edit mode off"
join bob "$BL" BUILDAT_JOIN_NAME=kitbob BUILDAT_TOUCH=1
exec 4> "$t/bob.cmd"
await "$BL" 0 120 "rgame seats idle"
bob "max_fps 20"
join cat "$AL" BUILDAT_JOIN_NAME=kitcat
exec 5> "$t/cat.cmd"
await "$AL" 0 120 "rgame seats idle"
cat_ "max_fps 20"
for l in "$BL" "$AL"; do await "$l" 0 30 "player physics enabled"; done
echo "ok: the tables A $A and B $B, kitbob and kitcat here"

# 1. Two sit at A, kitboss by the wall
m=0
walk -6,1,-2
boss "event kit_face 45 10"
cat_ "event kit_body"
await "$AL" 0 10 "kit: body at"
stood=$(grep -aoP "kit: body at \K[^ ]*" "$AL" | tail -1)
m=$(mark "$SL") mb=$(mark "$BL") mc=$(mark "$AL") mo=$(mark "$CL")
bob "event kit_use $((A + 2))"
await "$SL" "$m" 10 "kitbob sits down on entity $((A + 2))"
cat_ "event kit_use $((A + 1))" "wait_log 10000 kit: frame blend halfway" \
	"screenshot $t/ease.png"
await "$SL" "$m" 10 "kitcat sits down on entity $((A + 1))"
for l in "$BL $mb $((A + 2))" "$AL $mc $((A + 1))"; do
	set -- $l
	await "$1" "$2" 10 "kit: controls: camera top_down, pointer cursor, movement none, seat $3"
	await "$1" "$2" 10 "kit: frame blend to entity $A from none"
	await "$1" "$2" 10 "kit: frame blend done"
done
await "$CL" "$mo" 10 "entity $A's client part: rgame seats idle .*kitbob:0:watching.* kitcat:0:watching"
[ "$(tail -c +$((mo + 1)) "$CL" | grep -acE "kit: player [0-9]+ sits")" = 2 ] ||
	fail "kitboss does not see two sit ($CL)"
grep -aE "rgame seats .*kitboss|entity $B's client part: rgame seats .*kit[bc]" "$CL" "$BL" "$AL" &&
	fail "seated at a table they are not at"
echo "ok: kitbob and kitcat sit at A, the view eased to it; kitboss sees them sit, in no roster; B's empty"

# 2. A game
m=$(mark "$SL")
try $A start
await "$SL" "$m" 10 "rgame began 1:kitcat@$((A + 1)),2:kitbob@$((A + 2))"
await "$SL" "$m" 10 "rgame turn kitcat"
cat_ "event kit_click_at 0 1.25 4"
await "$SL" "$m" 10 "rgame report 5 by kitcat"
await "$SL" "$m" 10 "rgame turn kitbob"
m=$(mark "$SL")
bob "event kit_click_at -0.74 1.25 3.26"
await "$SL" "$m" 10 "rgame report 1 by kitbob"
await "$SL" "$m" 10 "rgame turn kitcat"
mc=$(mark "$AL")
cat_ "event kit_click_at 1 1.35 5.05"
await "$AL" "$mc" 10 "kit: use $((A + 6))$"
await "$SL" "$m" 10 "Entity $((A + 6)) used by kitcat"
cat_ "event kit_use $((A + 7))"
await "$SL" "$m" 10 "Entity $((A + 7)) used by kitcat"
cat_ "event kit_body"
shot cat_ seated.png
shot bob touch.png
shot boss walker.png
echo "ok: began in the chairs' order; a click from each chair their move; the table's buttons used from the chair, 7 m off too"

# 3. Refused
m=$(mark "$SL") mo=$(mark "$CL")
boss "event kit_click_at 0.74 1.25 4.74" "event kit_use $((A + 6))"
await "$SL" "$m" 10 "A use of entity $((A + 6)) by peer .* refused: Take a chair first"
try $A probe
await "$SL" "$m" 10 "rgame report probe by kitbob"
await "$SL" "$m" 10 "rgame report probe by kitcat"
await "$SL" "$m" 10 "from kitboss dropped: not sitting at its table"
none "$SL" "$m" "rgame report .* by kitboss" "kitboss's report heard at A"
none "$CL" "$mo" "asked for a click" "kitboss's click asked A's part"
walk -2,1,3
boss "event kit_use $((A + 1))"
await "$SL" "$m" 10 "Entity $((A + 1)): kitcat sits there already"
cat_ "event kit_use $NB"
await "$SL" "$m" 10 "A use of entity $NB by peer .* refused: Not at this table"
echo "ok: refused: kitboss's click and report from across the room, A's button standing, a taken chair; kitcat's use of what is not at A"

# 4. Up and back
m=$(mark "$SL") mc=$(mark "$AL") mo=$(mark "$CL")
cat_ "keypress f"
await "$SL" "$m" 10 "kitcat rises from entity $((A + 1))"
await "$AL" "$mc" 10 "kit: controls: camera first_person, pointer crosshair, movement kit/walker"
await "$AL" "$mc" 10 "kit: frame blend to none from entity $A"
await "$AL" "$mc" 10 "kit: frame blend done"
await "$SL" "$m" 10 "rgame left kitcat"
cat_ "event kit_body"
await "$AL" "$mc" 10 "kit: body at"
now=$(tail -c +$((mc + 1)) "$AL" | grep -aoP "kit: body at \K[^ ]*" | tail -1)
[ "$now" = "$stood" ] || fail "kitcat got up at $now, not at $stood where she stood"
await "$CL" "$mo" 10 "kit: player [0-9]+ stands"
boss "event kit_use $((A + 1))"
await "$CL" "$mo" 10 "rgame seats play kitcat:1:away kitbob:2:[a-z]+ kitboss:0:watching"
cat_ "event kit_use $((A + 3))"
await "$SL" "$m" 10 "rgame back kitcat"
await "$CL" "$mo" 10 "rgame seats play kitcat:1:[adw][ceo][tnai][^ w]* kitbob"
echo "ok: kitcat got up where she stood ($now), away; kitboss sat in her chair, watching; she came back in the third"

# 5. B beside it; the touch Exit
m=$(mark "$SL") mb=$(mark "$BL") mo=$(mark "$CL")
boss "keypress f"
await "$SL" "$m" 10 "kitboss rises from entity $((A + 1))"
walk 14,1,0
boss "event kit_use $((B + 1))"
await "$SL" "$m" 10 "kitboss sits down on entity $((B + 1))"
try $B start
await "$SL" "$m" 10 "rgame began 1:kitboss@$((B + 1))$"
await "$CL" "$mo" 10 "entity $A's client part: rgame seats play kitcat:1:[a-z]+ kitbob:2:[a-z]+$"
grep -aoE "kit: the touch bar: .*" "$BL" | tail -1 | grep -q "touch bar: Exit, Menu;" ||
	fail "kitbob's touch bar: $(grep -a 'kit: the touch bar: ' "$BL" | tail -1)"
bob 'tap Button "Exit"'
await "$SL" "$m" 10 "kitbob rises from entity $((A + 2))"
await "$SL" "$m" 10 "rgame left kitbob"
mb=$(mark "$BL")
bob "event kit_use $BENCH"
await "$SL" "$m" 10 "kitbob sits down on entity $BENCH"
await "$BL" "$mb" 10 "kit: controls: camera first_person, pointer crosshair, movement none, seat $BENCH"
bob 'tap Button "Exit"'
await "$SL" "$m" 10 "kitbob rises from entity $BENCH"
cat_ quit
await "$SL" "$m" 10 "rgame left kitcat"
await "$CL" "$mo" 10 "entity $A's client part: rgame seats play kitcat:1:away kitbob:2:away$"
echo "ok: a game of B's own with kitboss, A's as it was; kitbob up by the touch Exit; a bench keeps the game's camera; kitcat left the game from her chair: away"

# 6. The same prefab the whole game
op '{"op": "mode", "on": true}' "kit editor: edit mode on"
op '{"op": "stop"}' "kit editor: the server is Ended"
edit "{\"op\": \"set\", \"id\": $C, \"comp\": 0, \"param\": \"camera\", \"value\": \"top_down\"}"
edit "{\"op\": \"set\", \"id\": $C, \"comp\": 0, \"param\": \"frame\", \"value\": $B}"
edit "{\"op\": \"set\", \"id\": $C, \"comp\": 0, \"param\": \"body\", \"value\": false}"
op '{"op": "play"}' "kit editor: the server is Running"
op '{"op": "mode", "on": false}' "kit editor: edit mode off"
m=$(mark "$SL")
try $B start
await "$SL" "$m" 10 "rgame began 1:kit[a-z]+@$((B + 1)),2:kit[a-z]+@$((B + 2))$"
boss "event kit_use $((B + 1))"
await "$SL" "$m" 10 "A use of entity $((B + 1)) by peer .* refused: "
none "$SL" "$m" "sits down" "someone sat with no body"
boss "event kit_click_at 14 1.25 4"
await "$SL" "$m" 10 "rgame report 5 by kitboss"
shot boss whole.png
echo "ok: body false: both seated with no chair taken, kitboss's click heard"
for n in 3 4; do echo quit >&$n; done
echo "PASS: kit/table by its chairs: two at one table in a room, their clicks from the chair, a walker's refused, up and back, a second table, the touch Exit, the whole game by the same prefab ($t)"
