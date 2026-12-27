#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~3 min (2026-12-27)
# covers: builtin/kit/types/table.lua builtin/kit/kit_packages.h builtin/kit/kit_build_prefabs.h builtin/kit/kit_play.cpp builtin/kit/box/box.c builtin/kit/types/controls.lua
# [KIT_TABLE] kit/table on Workbench, players on a headless weston's
# Xwayland of the check's own: kitboss (the admin, editing) and kitbob, then
# kitcat, later a bot. kitboss places a kit/controls (top_down) and a prefab:
# a kit/table with a deck (a kit/part) and two kit/part seats with a tseat
# component under it (seat_type tseat: the deck no seat), a game probe
# (tgame) and a kit/mover (start_out) on the table's entity: tgame logs the
# table's outputs reaching it as its inputs (no links), its input move sends
# done by c:send as the mover, and its client part logs the roster
# (e.state.seats) on each client; the mover gets none (its back would log
# going back). The table's frame is linked to the controls' frame.
#   1. Order mode, order join, follow turn: start seats kitboss and kitbob
#      as they came, round 1 kitboss's turn, everyone's camera on seat 1
#      (kitbob's client fits it); kitboss's move: kitbob's turn, seat 2; his:
#      all_done 1, round 2. next a by not seated refused; next kitboss on his
#      turn: his again, not kitbob's; next kitbob: round 3 led by him.
#   2. kitcat joins: watching (her roster), her camera on seat 2, start
#      refused.
#   3. kitbob quits on his turn: left, timed out at once (away), kitboss's
#      turn; back on a new client: back, seat 2 his, the mover not sent
#      back; kitboss's move: all_done 3, round 4 his turn.
#   4. stop "over": ended over. [KIT_BOARD_GAMES] Stop and Play (the
#      clients come again kitboss, kitcat, kitbob): start seats kitboss and
#      kitbob, the join order kept; stop "over". All mode, follow own, order name,
#      time_limit 3, rounds 2: start seats kitbob and kitboss (kitcat
#      watches), each one's camera on their own seat, kitcat's on none;
#      kitboss moves, kitbob not: timeout for him 3 s after, all_done 1,
#      round 2; both move: all_done 2, ended over (its rounds ran out).
#   5. A bot (a kit/spawner's) and kitbob seated (bots, order name,
#      time_from start): the bot removed (remove_bots): gone; kitbob's move
#      times the bot out at once by app, the value its by; round 2: kitbob
#      quits, every seat away: the limit fires twice with no timeout; start
#      replaces the game: ended stopped, began kitboss and kitcat in random
#      order; both move: all_done 1.
#   6. [KIT_TABLE_FREE] Mode free, rounds 2: kitboss and kitcat, each its own
#      round 1; kitboss plays both his rounds while kitcat is in her first
#      (no all_done); kitcat quits: the rest of hers timed out, all_done 1 and
#      2, over. Rounds 0, limit 3, kitcat away in it: kitboss's next rounds
#      begin after his own moves, she is timed out by her own limit alone.
#   7. tgame's rules param: it answers began with act: kitcat's turn alone (no
#      own round began); her move: anyone but her may answer within 2 s
#      (except), kitboss does not: his timeout, all_done, act none: nobody
#      acts, a move refused; act a list and "all"; stop.
#   8. [KIT_TABLE_AWAY] away wait, mode all: kitcat's second client as a guest:
#      kitboss moves, the guest falls silent: waited for; its connection cut:
#      skipped by app, all_done. time_limit 3:
#      kitcat quits, kitboss timed out, not her (says Waiting for kitcat, her row
#      awaited), his undone too late; she is back: timed out by her own time,
#      all_done. Order: she quits on her turn: a wait; away skip in it: skipped,
#      kitboss's turn. Free, wait: after a start with too few here says is not
#      cleared (the game's own words may be there); her own round waited for as his are played,
#      then a pick of all: his move taken back and made in the wait; New game
#      by him ends it, of him alone.
#   9. [KIT_TABLE_READY] ready: start by one who is not refused, the ready alone
#      seated, asked again after each game; kitcat ready and gone: not ready; who
#      chairs: refused; start by a bot or a spawner's player not ready, or
#      with nobody ready: refused; late: not kitcat, not ready at the start and
#      back, but kitbob, new. (Its buttons: kit_board_check.sh's part f.)
#   util/kit_table_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v weston > /dev/null || skip "no weston"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_table; t=$CHECK_TMP
cd "$here/Build"
check_build
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_CREATE=1
export BUILDAT_WORKBENCH_TYPES="$t/user/apps/workbench/check_types"
mkdir -p "$BUILDAT_WORKBENCH_TYPES"
cat > "$BUILDAT_WORKBENCH_TYPES/tgame.lua" <<'LUA'
return {
	version = 1,
	component = true,
	reads_players = true,
	inputs = {began = "any", round = "number", turn = "string",
		all_done = "number", timeout = "string", ended = "string",
		left = "string", back = "string", acts_again = "string", move = "none",
		skipped = "string", said = "string", ready_list = "any", start_by = "string"},
	params = {rules = {type = "bool", default = false}},
	state = {seats = {default = {}}},
	on_input = function(c, input, value, by)
		if input == "move" then
			return c:send(c.id, "done", nil, by)
		elseif input == "start_by" then -- (as a bot's join sets it off by links)
			return c:send(c.id, "start", nil, value)
		end
		-- (a reaction game: the last seat moves, then the others may answer)
		if c.params.rules and input == "began" then
			c.state.seats = value
			c:send(c.id, "act", value[#value].by)
		elseif c.params.rules and input == "all_done" then
			local l = c.state.seats
			c:send(c.id, "act", value == 1 and {except = l[#l].by, limit = 2} or nil)
		end
		if input == "began" then
			local l = {}
			for _, s in ipairs(value) do
				l[#l + 1] = s.seat .. ":" .. s.name .. "@" .. s.entity
				c:log("tgame by " .. s.name .. " " .. s.by)
			end
			value = table.concat(l, ",")
		elseif input == "turn" or input == "left" or input == "back" or input == "acts_again" then
			value = c:name(value)
		elseif input == "ready_list" then
			value = #value
		end
		c:log("tgame " .. input .. " " .. tostring(value) .. " by " .. c:name(by))
	end,
}
LUA
cat > "$BUILDAT_WORKBENCH_TYPES/tseat.lua" <<'LUA'
return {version = 1, component = true,
	about = {group = "Game", what = "kit_table_check's seat"}}
LUA
# The table, a deck and two seats under it, tgame and a kit/mover beside the
# table (a prefab's: add_component takes neither kit type)
cat > "$BUILDAT_WORKBENCH_TYPES/ttable.prefab.json" <<'JSON'
{"format": "kit_prefab", "author": "workbench", "name": "ttable", "version": 1,
 "entities": [
  {"id": 1, "parent": 0, "name": "table", "pos": [0, 0, 0], "components": [
   {"type": "kit/table", "version": 1, "params": {"mode": "order",
    "follow": "turn", "settle": 0.2, "seat_type": "workbench/tseat"}},
   {"type": "workbench/tgame", "version": 1, "params": {}},
   {"type": "kit/mover", "version": 1, "params": {"start_out": true}}]},
  {"id": 2, "parent": 1, "name": "deck", "pos": [0, 0, 3], "components": [
   {"type": "kit/part", "version": 1, "params": {}}]},
  {"id": 3, "parent": 1, "name": "seat 1", "pos": [-3, 0, 0], "components": [
   {"type": "kit/part", "version": 1, "params": {}},
   {"type": "workbench/tseat", "version": 1, "params": {}}]},
  {"id": 4, "parent": 1, "name": "seat 2", "pos": [3, 0, 0], "components": [
   {"type": "kit/part", "version": 1, "params": {}},
   {"type": "workbench/tseat", "version": 1, "params": {}}]}]}
JSON
cat > "$BUILDAT_WORKBENCH_TYPES/tgame.client.lua" <<'LUA'
local said = {}
return {
	on_update = function(e)
		local l = {}
		for _, s in ipairs(type(e.state.seats) == "table" and e.state.seats or {}) do
			l[#l + 1] = tostring(s.name) .. ":" .. tostring(s.seat) .. ":" .. tostring(s.state) ..
					(s.awaited and "!" or "") ..
					(s.round and s.round > 0 and "/" .. s.round or "")
		end
		l = "tgame seats " .. tostring(e.state.phase) .. " " .. table.concat(l, " ")
		if said[e.id] ~= l then
			said[e.id] = l
			e:log(l)
		end
	end,
}
LUA
sock=buildat-ktab-$$
weston --backend=headless --xwayland --socket=$sock --width=1400 \
	--height=800 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
SL=$t/srv.log CL=$t/boss.log
mark() { wc -c < "$1"; }
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		tail -c +$(($2 + 1)) "$1" | grep -qaE "$4" && return 0
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($SL, $CL)"
}
none() # <log> <offset> <regex> <why>
{
	tail -c +$(($2 + 1)) "$1" | grep -qaE "$3" && fail "$4 ($1)"
	return 0
}
cmd() { printf '%s\n' "$@" >&3; }
edit() # <op json>: an edit by kitboss, its server log line
{
	local m
	m=$(mark "$SL")
	cmd "event kit_edit $1"
	await "$SL" "$m" 10 "An edit by kitboss: "
	EDIT=$(tail -c +$((m + 1)) "$SL" | grep -aoE "An edit by kitboss: .*" | head -1)
}
try() # <input> <as> [value json]: to the table's entity
{
	cmd "event kit_edit {\"op\": \"try\", \"id\": $T, \"input\": \"$1\", \"as\": \"$2\"${3:+, \"value\": $3}}"
}
set_p() { edit "{\"op\": \"set\", \"id\": $T, \"comp\": 0, \"param\": \"$1\", \"value\": $2}"; }
# A client's camera on an entity: its first fit or a blend there
framed() # <log> <offset> <entity>
{
	await "$1" "$2" 10 "kit: frame(d| blend to) entity $3 (on|from)"
}
# (a cut off guest's place is held, [CLIENT_RESUME]: away to the table after 2 s,
# gone for good after 6)
start_server "$SL" "Listening at" 300 auto \
	env BUILDAT_TABLE_AWAY_S=2 BUILDAT_RESUME_HOLD_S=6 \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 ||
	fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
join() # <name> <log> <env>...: a client on weston, commands by "$t/<name>.cmd"
{
	local n=$1 l=$2
	shift 2
	[ -p "$t/$n.cmd" ] || mkfifo "$t/$n.cmd"
	sleep 900 > "$t/$n.cmd" &
	CHECK_PIDS+=($!)
	( export "$@"; DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 timeout 600 \
		bin/buildat -C "$t/client_cache" -D "$t/cu_$n" -s localhost:$SERVER_PORT \
		-w 640x480 -l 3 -o sound_mute=1 -c - < "$t/$n.cmd" > "$l" 2>&1 ) &
	CHECK_PIDS+=($!)
}
join boss "$CL" BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_CODE=$code \
	BUILDAT_JOIN_ADMIN="setting open_registration on"
exec 3> "$t/boss.cmd"
# (read and write: a pipe whose client has ended already is waited for by none)
quit() { echo quit 1<> "$t/$1.cmd"; } # <name>
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 30 "kit editor: edit rights: yes"
m=$(mark "$CL")
cmd 'event kit_edit {"op": "mode", "on": true}'
await "$CL" "$m" 20 "kit editor: edit mode on"
m=$(mark "$CL")
cmd 'event kit_edit {"op": "stop"}'
await "$CL" "$m" 10 "kit editor: the server is Ended"
edit '{"op": "place", "type": "kit/controls", "pos": [0, 1, 0], "params": {"camera": "top_down", "frame_time": 0.1}}'
C=$(grep -oP 'placed kit/controls \K[0-9]+' <<< "$EDIT")
[ -n "$C" ] || fail "no controls id in \"$EDIT\""
edit '{"op": "place", "prefab": "workbench/ttable", "pos": [0, 1, 6], "detached": true}'
T=$(grep -oP 'placed prefab workbench/ttable detached as \K[0-9]+(?=\.\.\.)' <<< "$EDIT")
[ -n "$T" ] || fail "no table id in \"$EDIT\""
DECK=$((T + 1)) S=($((T + 2)) $((T + 3)))
edit "{\"op\": \"link\", \"id\": $T, \"comp\": 0, \"output\": \"frame\", \"to\": $C, \"input\": \"frame\"}"
m=$(mark "$CL")
cmd 'event kit_edit {"op": "play"}'
await "$CL" "$m" 10 "kit editor: the server is Running"
join bob "$t/bob.log" BUILDAT_JOIN_NAME=kitbob
await "$t/bob.log" 0 120 "tgame seats idle .*kitbob:0:watching"
echo "ok: the table (entity $T, deck $DECK, seats ${S[*]}, controls $C); kitbob here, watching"
# 1. Order mode
L="kit/table $T: "
m=$(mark "$SL") mb=$(mark "$t/bob.log")
try start kitboss
await "$SL" "$m" 10 "${L}began kitboss, kitbob$"
await "$SL" "$m" 5 "tgame began 1:kitboss@${S[0]},2:kitbob@${S[1]} by app"
await "$SL" "$m" 5 "tgame round 1 by app"
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
await "$SL" "$m" 5 "kit/controls $C: frame ${S[0]} *$"
framed "$t/bob.log" "$mb" ${S[0]}
await "$t/bob.log" "$mb" 10 "tgame seats play kitboss:1:acting kitbob:2:waiting"
BOSS=$(grep -aoP "tgame by kitboss \K[^ ]+" "$SL" | tail -1)
BOB=$(grep -aoP "tgame by kitbob \K[^ ]+" "$SL" | tail -1)
[ -n "$BOSS" ] && [ -n "$BOB" ] || fail "no bys in began ($SL)"
echo "ok: began with kitboss and kitbob as they came (the deck no seat), kitboss's turn, everyone framing seat ${S[0]}"
m=$(mark "$SL") mb=$(mark "$t/bob.log")
try move kitboss
await "$SL" "$m" 5 "${L}done kitboss"
await "$SL" "$m" 5 "tgame turn kitbob by kitbob"
framed "$t/bob.log" "$mb" ${S[1]}
none "$SL" "$m" "tgame all_done" "all_done after one turn"
try move kitbob
await "$SL" "$m" 5 "tgame all_done 1 by app"
await "$SL" "$m" 5 "tgame round 2 by app"
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
echo "ok: kitboss's move: kitbob's turn, seat ${S[1]} framed; his: all_done 1, round 2"
m=$(mark "$SL")
try next kitboss '"player:1"'
await "$SL" "$m" 5 "${L}next: player:1 is not seated"
try next kitboss "\"$BOSS\""
try move kitboss
await "$SL" "$m" 5 "${L}turn 2 kitboss"
none "$SL" "$m" "tgame (turn kitbob|all_done)" "next kitboss: kitbob's turn or all_done"
m=$(mark "$SL")
try next kitboss "\"$BOB\""
try move kitboss
await "$SL" "$m" 5 "tgame all_done 2 by app"
await "$SL" "$m" 5 "tgame round 3 by app"
await "$SL" "$m" 5 "tgame turn kitbob by kitbob"
echo "ok: next: a by not seated refused; kitboss's turn again; kitbob leads round 3"
# 2. A latecomer watches
join cat "$t/cat.log" BUILDAT_JOIN_NAME=kitcat
await "$t/cat.log" 0 120 "tgame seats play kitboss:1:waiting kitbob:2:acting kitcat:0:watching"
framed "$t/cat.log" 0 ${S[1]}
m=$(mark "$SL")
try start kitcat
await "$SL" "$m" 5 "${L}start: a game is on"
echo "ok: kitcat joined mid-game: watching, framing seat ${S[1]}, start refused"
# 3. kitbob away on his turn and back
m=$(mark "$SL")
quit bob
await "$SL" "$m" 20 "${L}away kitbob seat 2"
await "$SL" "$m" 5 "tgame left kitbob by kitbob"
await "$SL" "$m" 5 "tgame timeout $BOB by kitbob"
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
await "$t/cat.log" 0 10 "tgame seats play kitboss:1:acting kitbob:2:away kitcat:0:watching"
echo "ok: kitbob away on his turn: timed out at once, kitboss's turn"
m=$(mark "$SL")
join bob "$t/bob2.log" BUILDAT_JOIN_NAME=kitbob BUILDAT_JOIN_CREATE=
await "$SL" "$m" 120 "${L}back kitbob seat 2"
await "$SL" "$m" 5 "tgame back kitbob by kitbob"
framed "$t/bob2.log" 0 ${S[0]}
try move kitboss
await "$SL" "$m" 5 "tgame round 4 by app"
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
await "$t/bob2.log" 0 10 "tgame seats play kitboss:1:acting kitbob:2:waiting kitcat:0:watching"
none "$SL" 0 "kit/mover $T: going back" "the table's outputs reached its kit/mover"
echo "ok: kitbob back in seat 2 (the mover not sent back): round 4"
# 4. stop over; all mode, follow own, order name
m=$(mark "$SL")
try stop kitboss '"over"'
await "$SL" "$m" 5 "tgame ended over by app"
await "$SL" "$m" 5 "kit/controls $C: frame 0 *$"
m=$(mark "$CL") mc=$(mark "$t/cat.log")
cmd 'event kit_edit {"op": "stop"}'
await "$CL" "$m" 10 "kit editor: the server is Ended"
cmd 'event kit_edit {"op": "play"}'
await "$CL" "$m" 10 "kit editor: the server is Running"
await "$t/cat.log" "$mc" 20 "tgame seats idle( [a-z]+:0:watching){3}$"
came=$(tail -c +$((mc + 1)) "$t/cat.log" | grep -aoP "tgame seats idle( [a-z]+:0:watching){3}$" | tail -1)
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 10 "${L}began kitboss, kitbob$"
try stop kitboss '"over"'
await "$SL" "$m" 5 "tgame ended over by app"
echo "ok: Stop and Play ($came): start seated kitboss and kitbob, the order they came kept"
set_p mode '"all"'
set_p follow '"own"'
set_p order '"name"'
set_p time_limit 3
set_p rounds 2
m=$(mark "$SL") mb=$(mark "$t/bob2.log") mc=$(mark "$t/cat.log")
try start kitboss
await "$SL" "$m" 10 "${L}began kitbob, kitboss$"
await "$SL" "$m" 5 "kit/controls $C: frame ${S[0]} for kitbob"
await "$SL" "$m" 5 "kit/controls $C: frame ${S[1]} for kitboss"
await "$SL" "$m" 5 "tgame round 1 by app"
framed "$t/bob2.log" "$mb" ${S[0]}
await "$t/cat.log" "$mc" 10 "tgame seats play kitbob:1:acting kitboss:2:acting kitcat:0:watching"
none "$t/cat.log" "$mc" "kit: frame(d| blend to) entity" "kitcat's camera framed a seat"
try move kitboss
await "$SL" "$m" 5 "${L}done kitboss"
none "$SL" "$m" "tgame all_done" "all_done with kitbob not done"
await "$SL" "$m" 6 "tgame timeout $BOB by kitbob"
await "$SL" "$m" 5 "tgame all_done 1 by app"
await "$SL" "$m" 5 "tgame round 2 by app"
echo "ok: stop over; all mode: kitbob and kitboss by name (kitcat watching), each camera on its own seat; kitbob timed out, all_done 1, round 2"
m=$(mark "$SL")
try move kitbob
await "$SL" "$m" 5 "${L}done kitbob"
none "$SL" "$m" "tgame all_done" "all_done 2 with kitboss not done"
try move kitboss
await "$SL" "$m" 5 "tgame all_done 2 by app"
await "$SL" "$m" 5 "tgame ended over by app"
none "$SL" "$m" "tgame (timeout|round 3)" "a timeout or round 3 after rounds 2"
echo "ok: round 2: all_done 2 after both moved, ended over"
# 5. A bot gone, everyone away, a replaced game
set_p bots true
set_p time_limit 0
set_p time_from '"start"'
set_p rounds 0
edit '{"op": "place", "type": "kit/spawner", "pos": [8, 1, 0], "params": {"prefab": "kit/bot"}}'
SP=$(grep -oP 'placed kit/spawner \K[0-9]+' <<< "$EDIT")
[ -n "$SP" ] || fail "no spawner id in \"$EDIT\""
m=$(mark "$SL")
cmd "event kit_edit {\"op\": \"try\", \"id\": $SP, \"input\": \"spawn\", \"as\": \"kitboss\"}"
await "$SL" "$m" 10 "kit/bot [0-9]+: knobs: "
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 10 "${L}began Bot, kitbob$"
try new_game kitboss
await "$SL" "$m" 5 "${L}new game: not by kitboss who is not seated"
BOT=$(tail -c +$((m + 1)) "$SL" | grep -aoP "tgame by Bot \Kbot:[0-9]+" | head -1)
[ -n "$BOT" ] || fail "no bot's by ($SL)"
m=$(mark "$SL") mc=$(mark "$t/cat.log")
cmd 'event kit_edit {"op": "remove_bots"}'
await "$SL" "$m" 10 "kitboss removed all bots \\(1\\)"
set_p time_limit 3
try move kitbob
await "$SL" "$m" 5 "tgame timeout $BOT by app"
await "$SL" "$m" 5 "tgame all_done 1 by app"
await "$t/cat.log" "$mc" 10 "tgame seats play Bot:1:gone "
await "$SL" "$m" 5 "tgame round 2 by app"
echo "ok: the bot ($BOT) removed: gone, timed out at once by app, the value its by"
m=$(mark "$SL")
quit bob
await "$SL" "$m" 20 "${L}away kitbob seat 2"
await "$SL" "$m" 5 "${L}waits: nobody with a seat is here"
m=$(mark "$SL")
join bob "$t/bob5.log" BUILDAT_JOIN_NAME=kitbob BUILDAT_JOIN_CREATE=
await "$SL" "$m" 120 "${L}goes on"
tail -c +$((m + 1)) "$SL" | sed '/goes on/q' | grep -qa "tgame timeout" &&
	fail "a timeout with every seat away ($SL)"
await "$SL" "$m" 6 "tgame timeout .* by kitbob"
m=$(mark "$SL")
quit bob
await "$SL" "$m" 20 "${L}waits: nobody with a seat is here"
m=$(mark "$SL")
set_p order '"random"'
try start kitboss
await "$SL" "$m" 5 "tgame ended stopped by app"
await "$SL" "$m" 10 "${L}began (kitboss, kitcat|kitcat, kitboss)$"
try move kitboss
try move kitcat
await "$SL" "$m" 5 "tgame all_done 1 by app"
none "$SL" "$m" "tgame timeout" "a timeout in the new game"
echo "ok: every seat away: the game waits, no timeout, its limit from kitbob's return on; start replaced the game (ended stopped), kitboss and kitcat at random"
# 6. Mode free: own pace
try stop kitboss
set_p mode '"free"'
set_p order '"name"'
set_p rounds 2
set_p time_limit 0
set_p bots false
m=$(mark "$SL") mc=$(mark "$t/cat.log")
try start kitboss
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
await "$SL" "$m" 5 "tgame turn kitcat by kitcat"
await "$t/cat.log" "$mc" 10 "tgame seats play kitboss:1:acting/1 kitcat:2:acting/1"
try move kitboss
await "$SL" "$m" 5 "${L}turn 2 kitboss"
await "$t/cat.log" "$mc" 10 "tgame seats play kitboss:1:acting/2 kitcat:2:acting/1"
try move kitboss
await "$t/cat.log" "$mc" 10 "tgame seats play kitboss:1:done/2 kitcat:2:acting/1"
none "$SL" "$m" "tgame (all_done|timeout|ended)" "a slow seat ended a round"
m=$(mark "$SL")
CAT=$(grep -aoP "tgame by kitcat \K[^ ]+" "$SL" | tail -1)
quit cat
await "$SL" "$m" 20 "tgame all_done 1 by app"
await "$SL" "$m" 5 "tgame all_done 2 by app"
await "$SL" "$m" 5 "tgame ended over by app"
[ "$(tail -c +$((m + 1)) "$SL" | grep -ac "tgame timeout $CAT by kitcat")" = 2 ] ||
	fail "kitcat's two rounds not timed out ($SL)"
echo "ok: free mode: kitboss played his 2 rounds while kitcat was in her first; her away: hers timed out, all_done 1 and 2, over"
set_p rounds 0
set_p time_limit 3
join cat "$t/cat2.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
await "$t/cat2.log" 0 120 "tgame seats over .*kitcat:"
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 5 "tgame turn kitcat by kitcat"
quit cat
await "$SL" "$m" 20 "${L}away kitcat seat 2"
m=$(mark "$SL")
try move kitboss
await "$SL" "$m" 3 "tgame turn kitboss by kitboss"
none "$SL" "$m" "tgame turn kitcat" "kitcat away: her round went on with kitboss's"
await "$SL" "$m" 6 "tgame timeout $CAT by kitcat"
await "$SL" "$m" 5 "tgame turn kitcat by kitcat"
echo "ok: free mode: kitcat away: kitboss's next round at his own move, hers by her own limit"
# 7. Mode free: the rules pick
try stop kitboss
join cat "$t/cat3.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
await "$t/cat3.log" 0 120 "tgame seats idle .*kitcat:"
set_p time_limit 0
edit "{\"op\": \"set\", \"id\": $T, \"comp\": 1, \"param\": \"rules\", \"value\": true}"
m=$(mark "$SL") mc=$(mark "$t/cat3.log")
try start kitboss
await "$SL" "$m" 5 "${L}act 1 of 2"
await "$t/cat3.log" "$mc" 10 "tgame seats play kitboss:1:waiting kitcat:2:acting/1"
try move kitboss
await "$SL" "$m" 5 "${L}done by kitboss out of turn"
try move kitcat
await "$SL" "$m" 5 "tgame all_done 1 by app"
await "$t/cat3.log" "$mc" 10 "tgame seats play kitboss:1:acting/1 kitcat:2:waiting/1"
await "$SL" "$m" 6 "tgame timeout $BOSS by kitboss"
await "$SL" "$m" 5 "tgame all_done 2 by app"
await "$SL" "$m" 5 "${L}act 0 of 2"
none "$SL" "$m" "tgame turn" "an own round began though the rules pick"
m=$(mark "$SL")
try move kitcat
await "$SL" "$m" 5 "${L}done by kitcat out of turn"
try act kitboss "[\"$BOSS\", \"$CAT\"]"
await "$SL" "$m" 5 "${L}act 2 of 2"
try move kitcat
await "$SL" "$m" 5 "${L}done kitcat"
none "$SL" "$m" "tgame all_done" "all_done with kitboss not done"
# ([KIT_TABLE_UNDONE] hers taken back, once)
await "$t/cat3.log" "$mc" 10 "tgame seats play kitboss:1:acting/2 kitcat:2:done/2"
try undone kitboss
await "$SL" "$m" 5 "${L}undone by kitboss too late"
try undone kitcat
await "$SL" "$m" 5 "tgame acts_again kitcat by kitcat"
await "$t/cat3.log" "$mc" 10 "tgame seats play kitboss:1:acting/2 kitcat:2:acting/2"
try undone kitcat
await "$SL" "$m" 5 "${L}undone by kitcat too late"
m=$(mark "$SL")
try act kitboss '"all"'
await "$SL" "$m" 5 "${L}act 2 of 2"
try move kitcat
try move kitboss
await "$SL" "$m" 5 "${L}done kitcat"
await "$SL" "$m" 5 "${L}done kitboss"
await "$SL" "$m" 5 "tgame all_done 3 by app"
m=$(mark "$SL")
try undone kitcat
await "$SL" "$m" 5 "${L}undone by kitcat too late"
echo "ok: free mode by act: kitcat alone, then anyone but her for 2 s (kitboss timed out), nobody, a list, all; a done taken back"
# 8. What an away seat does
said() { await "$SL" "$m" 5 "tgame said $1 by app"; }
try stop kitboss
edit "{\"op\": \"set\", \"id\": $T, \"comp\": 1, \"param\": \"rules\", \"value\": false}"
edit "{\"op\": \"link\", \"id\": $T, \"comp\": 0, \"output\": \"says\", \"to\": $T, \"input\": \"said\"}"
set_p mode '"all"'
set_p rounds 0
set_p away '"wait"'
mb=$(mark "$CL")
join twin "$t/twin.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
printf '%s\n' "wait_log_any 60000 is here already: choose" "frames 3" \
	'click Button "Log in as a guest"' > "$t/twin.cmd"
await "$CL" "$mb" 120 "tgame seats idle .*guest[0-9]+:0:watching"
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 5 "${L}began guest[0-9]+, kitboss$"
try move kitboss
await "$SL" "$m" 5 "${L}done kitboss"
none "$SL" "$m" "tgame (skipped|all_done)" "the guest here not waited for"
# (silent, its connection there: waited for as anybody; cut off: away,
# and waited for while they may come back, then gone)
twin=$(pgrep -f -- "-D $t/cu_twin ")
kill -STOP $twin
sleep 1
none "$SL" "$m" "tgame (skipped|all_done|left)" "a silent guest not waited for"
kill -KILL $twin
await "$SL" "$m" 10 "tgame said Waiting for guest1"
none "$SL" "$m" "tgame (skipped|all_done)" "a guest who may come back not waited for"
await "$SL" "$m" 20 "tgame skipped player:[0-9]+ by app"
await "$SL" "$m" 5 "tgame all_done 1 by app"
none "$SL" "$m" "tgame timeout" "a timeout with away wait"
echo "ok: away wait: a guest cut off is waited for while they may come back, then skipped, all_done"
try stop kitboss
set_p time_limit 3
m=$(mark "$SL") mb=$(mark "$CL")
try start kitboss
await "$SL" "$m" 5 "${L}began kitboss, kitcat$"
quit cat
await "$SL" "$m" 6 "tgame timeout $BOSS by kitboss"
said "Waiting for kitcat"
await "$CL" "$mb" 10 "tgame seats play kitboss:1:done kitcat:2:away!"
try undone kitboss
await "$SL" "$m" 5 "${L}undone by kitboss too late"
join cat "$t/cat4.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
await "$SL" "$m" 120 "tgame back kitcat by kitcat"
tail -c +$((m + 1)) "$SL" | sed '/tgame back kitcat/q' |
	grep -qaE "tgame (skipped|all_done|timeout $CAT)" && fail "kitcat not waited for ($SL)"
said ""
await "$SL" "$m" 5 "tgame timeout $CAT by kitcat"
await "$SL" "$m" 5 "tgame all_done 1 by app"
echo "ok: away wait: kitboss timed out, kitcat waited for (said so) and timed out by her own time once back"
try stop kitboss
set_p time_limit 0
set_p mode '"order"'
m=$(mark "$SL")
try start kitboss
try move kitboss
await "$SL" "$m" 5 "tgame turn kitcat by kitcat"
quit cat
await "$SL" "$m" 20 "tgame left kitcat"
said "Waiting for kitcat"
none "$SL" "$m" "tgame (skipped|timeout|all_done)" "kitcat not waited for on her turn"
set_p away '"skip"'
await "$SL" "$m" 5 "tgame skipped $CAT by kitcat"
await "$SL" "$m" 5 "tgame all_done 1 by app"
await "$SL" "$m" 5 "tgame round 2 by app"
said "kitboss's turn"
none "$SL" "$m" "tgame timeout" "a timeout with away skip"
echo "ok: order mode: a wait on kitcat's turn; away skip: skipped, kitboss's turn"
try stop kitboss
set_p mode '"free"'
set_p rounds 1
set_p away '"wait"'
join cat "$t/cat5.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
await "$t/cat5.log" 0 120 "tgame seats idle .*kitcat:"
m=$(mark "$SL")
set_p min_seats 3
try start kitboss
said "Waiting for players: 2 of 3"
set_p min_seats 1
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 5 "tgame turn kitcat by kitcat"
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
none "$SL" "$m" "tgame said" "the game's own words cleared as a free game began"
quit cat
await "$SL" "$m" 20 "tgame left kitcat"
try move kitboss
said "Waiting for kitcat"
m=$(mark "$SL") mb=$(mark "$CL")
try act kitboss '"all"'
await "$SL" "$m" 5 "${L}act 2 of 2"
said ""
try move kitboss
said "Waiting for kitcat"
await "$CL" "$mb" 10 "tgame seats play kitboss:1:done/2 kitcat:2:away!/2"
try undone kitboss
await "$SL" "$m" 5 "tgame acts_again kitboss by kitboss"
try move kitboss
none "$SL" "$m" "tgame (skipped|timeout|all_done)" "kitcat not waited for in free mode"
m=$(mark "$SL")
try new_game kitboss
await "$SL" "$m" 5 "tgame ended stopped by app"
await "$SL" "$m" 5 "${L}began kitboss$"
echo "ok: free mode: kitcat waited for in her own round and in a pick, kitboss's move taken back in the wait; New game ended it"
# 9. Who is ready
try stop kitboss
set_p mode '"all"'
set_p rounds 0
m=$(mark "$SL")
try ready kitboss
await "$SL" "$m" 5 "${L}ready: the setting ready is off"
set_p ready true
join cat "$t/cat6.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
await "$t/cat6.log" 0 120 "tgame seats idle .*kitcat:"
m=$(mark "$SL")
try start kitcat
await "$SL" "$m" 5 "${L}start: not by kitcat who is not ready"
try ready kitcat
await "$SL" "$m" 5 "tgame ready_list 1 by app"
try ready kitboss
await "$SL" "$m" 5 "tgame ready_list 2 by app"
try unready kitboss
await "$SL" "$m" 5 "${L}unready kitboss 1"
try start kitcat
await "$SL" "$m" 5 "${L}began kitcat$"
await "$SL" "$m" 5 "tgame ready_list 0 by app"
try ready kitboss
await "$SL" "$m" 5 "${L}ready: a game is on"
m=$(mark "$SL")
try stop kitboss
try start kitcat
await "$SL" "$m" 5 "${L}start: not by kitcat who is not ready"
try ready kitcat
try ready kitboss
await "$SL" "$m" 5 "tgame ready_list 2 by app"
m=$(mark "$SL")
quit cat
await "$SL" "$m" 20 "tgame ready_list 1 by app"
try start kitboss
await "$SL" "$m" 5 "${L}began kitboss$"
m=$(mark "$SL")
try stop kitboss
echo "ok: the ready list: start seats the ready alone, by one of them; asked again after a game; who goes away is not ready"
# (a kit/spawner of players linked to start, as in the templates)
set_p bots true
edit '{"op": "place", "type": "kit/spawner", "pos": [10, 1, 0], "params": {"players": true}}'
SP2=$(grep -oP 'placed kit/spawner \K[0-9]+' <<< "$EDIT")
[ -n "$SP2" ] || fail "no spawner id in \"$EDIT\""
edit "{\"op\": \"link\", \"id\": $SP2, \"comp\": 0, \"output\": \"spawned\", \"to\": $T, \"input\": \"start\"}"
m=$(mark "$SL")
cmd "event kit_edit {\"op\": \"try\", \"id\": $SP, \"input\": \"spawn\", \"as\": \"kitboss\"}"
await "$SL" "$m" 10 "kit/bot [0-9]+: knobs: "
BOT=$(tail -c +$((m + 1)) "$SL" | grep -aoP "kit/bot \K[0-9]+(?=: knobs)" | head -1)
try start_by kitboss "\"bot:$BOT\""
await "$SL" "$m" 5 "${L}start: not by .* a bot: those ready start it"
try start nobody
await "$SL" "$m" 5 "${L}start: nobody is ready"
none "$SL" "$m" "${L}began" "a game with nobody ready"
join cat "$t/cat7.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
await "$SL" "$m" 120 "${L}start: not by kitcat who is not ready"
try ready kitboss
try ready kitcat
await "$SL" "$m" 5 "tgame ready_list 3 by app"
try start nobody
await "$SL" "$m" 5 "${L}began kitboss, kitcat$"
echo "ok: ready: no start by a bot nor by the app with nobody ready; by the app with some, people before bots"
# (left out at the start, away and back: watching still; a newcomer is seated)
try stop kitboss
set_p late '"seat"'
try ready kitboss
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 5 "${L}began Bot, kitboss$"
await "$CL" 0 5 "tgame seats play Bot:1:[^ ]+ kitboss:2:[^ ]+ kitcat:0:watching"
mb=$(mark "$CL")
quit cat
await "$CL" "$mb" 20 "tgame seats play Bot:1:[^ ]+ kitboss:2:[^ ]+$"
join cat "$t/cat8.log" BUILDAT_JOIN_NAME=kitcat BUILDAT_JOIN_CREATE=
await "$t/cat8.log" 0 120 "tgame seats play Bot:1:[^ ]+ kitboss:2:[^ ]+ kitcat:0:watching"
none "$SL" "$m" "${L}late" "kitcat, not ready at the start, seated as she came back"
join bob "$t/bob9.log" BUILDAT_JOIN_NAME=kitbob BUILDAT_JOIN_CREATE=
await "$SL" "$m" 120 "${L}late kitbob seat 1"
quit bob
quit cat
set_p who '"chairs"'
m=$(mark "$SL")
try ready kitboss
await "$SL" "$m" 5 "${L}ready: with who chairs those who sit play"
echo "ok: late: who was not ready at the start watches on once back; a newcomer has the bot's seat"
quit boss
echo "PASS: kit/table: seats by seat_type in join (kept across Stop and Play), name and random order, turns in order with next, a timeout, a latecomer watching, away and back, a bot gone, everyone away, a replaced game, stop over and rounds over, own pace and act (free), the frames on kit/controls, its outputs to the game's types only ($t)"
