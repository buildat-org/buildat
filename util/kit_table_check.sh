#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1 min (2026-12-25)
# covers: builtin/kit/types/table.lua builtin/kit/kit_packages.h builtin/kit/kit_build_prefabs.h builtin/kit/box/box.c
# [KIT_TABLE] kit/table on Workbench, three players on a headless weston's
# Xwayland of the check's own: kitboss (the admin, editing) and kitbob, then
# kitcat. kitboss places a kit/table with two kit/part seats under it
# (c.children) and a game probe (tgame) on the table's entity: it logs the
# table's outputs reaching it as its inputs (no links but frame's, linked
# back into it), its input move sends done by c:send as the mover, and its
# client part logs the roster (e.state.seats) on each client.
#   1. Order mode, follow turn: start seats kitbob and kitboss (name
#      order), round 1 kitbob's turn, everyone's camera on seat 1 (frame by
#      app); kitbob's move: kitboss's turn, seat 2; his: all_done 1, round
#      2, kitbob's turn.
#   2. kitcat joins: watching (her client's roster), start refused.
#   3. kitbob quits on his turn: left, timed out at once (away), kitboss's
#      turn; back on a new client: back, seat 1 his, round 3 his turn.
#   4. stop (ended stopped); all mode, follow own, time_limit 1: start
#      seats kitbob and kitboss (two seats, kitcat watches), each one's
#      camera on their own seat; kitboss moves, kitbob not: timeout for him
#      (by him) 1 s after, all_done 1, round 2; both move: all_done 2.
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
		left = "string", back = "string", frame = "any", move = "none"},
	on_input = function(c, input, value, by)
		if input == "move" then
			return c:send(c.id, "done", nil, by)
		end
		if input == "began" then
			local l = {}
			for _, s in ipairs(value) do
				l[#l + 1] = s.seat .. ":" .. s.name .. "@" .. s.entity
			end
			value = table.concat(l, ",")
		elseif input == "turn" or input == "timeout" or input == "left" or
				input == "back" then
			value = c:name(value)
		end
		c:log("tgame " .. input .. " " .. tostring(value) .. " by " .. c:name(by))
	end,
}
LUA
cat > "$BUILDAT_WORKBENCH_TYPES/tgame.client.lua" <<'LUA'
local said = {}
return {
	on_update = function(e)
		local l = {}
		for _, s in ipairs(type(e.state.seats) == "table" and e.state.seats or {}) do
			l[#l + 1] = tostring(s.name) .. ":" .. tostring(s.seat) .. ":" .. tostring(s.state)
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
cmd() { printf '%s\n' "$@" >&3; }
edit() # <op json>: an edit by kitboss, its server log line
{
	local m
	m=$(mark "$SL")
	cmd "event kit_edit $1"
	await "$SL" "$m" 10 "An edit by kitboss: "
	EDIT=$(tail -c +$((m + 1)) "$SL" | grep -aoE "An edit by kitboss: .*" | head -1)
}
try() # <input> <as>: to the table's entity
{
	cmd "event kit_edit {\"op\": \"try\", \"id\": $T, \"input\": \"$1\", \"as\": \"$2\"}"
}
set_p() { edit "{\"op\": \"set\", \"id\": $T, \"comp\": 0, \"param\": \"$1\", \"value\": $2}"; }
start_server "$SL" "Listening at" 300 auto \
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
	( export "$@"; DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 timeout 300 \
		bin/buildat -C "$t/client_cache" -D "$t/cu_$n" -s localhost:$SERVER_PORT \
		-w 640x480 -l 3 -o sound_mute=1 -c - < "$t/$n.cmd" > "$l" 2>&1 ) &
	CHECK_PIDS+=($!)
}
join boss "$CL" BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_CODE=$code \
	BUILDAT_JOIN_ADMIN="setting open_registration on"
exec 3> "$t/boss.cmd"
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 30 "kit editor: edit rights: yes"
m=$(mark "$CL")
cmd 'event kit_edit {"op": "mode", "on": true}'
await "$CL" "$m" 20 "kit editor: edit mode on"
m=$(mark "$CL")
cmd 'event kit_edit {"op": "stop"}'
await "$CL" "$m" 10 "kit editor: the server is Ended"
edit '{"op": "place", "type": "kit/table", "pos": [0, 1, 6]}'
T=$(grep -oP 'placed kit/table \K[0-9]+' <<< "$EDIT")
[ -n "$T" ] || fail "no table id in \"$EDIT\""
S=()
for x in -3 3; do
	edit "{\"op\": \"place\", \"type\": \"kit/part\", \"pos\": [$x, 1, 6], \"parent\": $T}"
	S+=($(grep -oP 'placed kit/part \K[0-9]+' <<< "$EDIT"))
done
[ ${#S[@]} = 2 ] || fail "no two seats under the table ($SL)"
edit "{\"op\": \"add_component\", \"id\": $T, \"type\": \"workbench/tgame\"}"
edit "{\"op\": \"link\", \"id\": $T, \"comp\": 0, \"output\": \"frame\", \"to\": $T, \"input\": \"frame\"}"
set_p mode '"order"'
set_p follow '"turn"'
set_p settle 0.2
m=$(mark "$CL")
cmd 'event kit_edit {"op": "play"}'
await "$CL" "$m" 10 "kit editor: the server is Running"
m=$(mark "$SL")
join bob "$t/bob.log" BUILDAT_JOIN_NAME=kitbob
await "$t/bob.log" 0 120 "tgame seats idle .*kitbob:0:watching"
echo "ok: the table (entity $T, seats ${S[*]}); kitbob here, watching"
# 1. Order mode
L="kit/table $T: "
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 10 "${L}began kitbob, kitboss"
await "$SL" "$m" 5 "tgame began 1:kitbob@${S[0]},2:kitboss@${S[1]} by app"
await "$SL" "$m" 5 "tgame round 1 by app"
await "$SL" "$m" 5 "tgame turn kitbob by kitbob"
await "$SL" "$m" 5 "tgame frame ${S[0]} by app"
await "$t/bob.log" 0 10 "tgame seats play kitbob:1:acting kitboss:2:waiting"
echo "ok: began with kitbob and kitboss, round 1, kitbob's turn, everyone framing seat ${S[0]}"
m=$(mark "$SL")
try move kitbob
await "$SL" "$m" 5 "${L}done kitbob"
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
await "$SL" "$m" 5 "tgame frame ${S[1]} by app"
tail -c +$((m + 1)) "$SL" | grep -aq "tgame all_done" && fail "all_done after one turn ($SL)"
try move kitboss
await "$SL" "$m" 5 "tgame all_done 1 by app"
await "$SL" "$m" 5 "tgame round 2 by app"
await "$SL" "$m" 5 "tgame turn kitbob by kitbob"
echo "ok: kitbob's move: kitboss's turn; his: all_done 1, round 2, kitbob's turn"
# 2. A latecomer watches
join cat "$t/cat.log" BUILDAT_JOIN_NAME=kitcat
await "$t/cat.log" 0 120 "tgame seats play kitbob:1:acting kitboss:2:waiting kitcat:0:watching"
m=$(mark "$SL")
try start kitcat
await "$SL" "$m" 5 "${L}start: a game is on"
echo "ok: kitcat joined mid-game: watching, start refused"
# 3. kitbob away on his turn and back
m=$(mark "$SL")
echo quit > "$t/bob.cmd"
await "$SL" "$m" 20 "${L}away kitbob seat 1"
await "$SL" "$m" 5 "tgame left kitbob by kitbob"
await "$SL" "$m" 5 "${L}timeout kitbob"
await "$SL" "$m" 5 "tgame turn kitboss by kitboss"
await "$t/cat.log" 0 10 "tgame seats play kitbob:1:away kitboss:2:acting kitcat:0:watching"
echo "ok: kitbob away on his turn: timed out at once, kitboss's turn"
m=$(mark "$SL")
join bob "$t/bob2.log" BUILDAT_JOIN_NAME=kitbob BUILDAT_JOIN_CREATE=
await "$SL" "$m" 120 "${L}back kitbob seat 1"
await "$SL" "$m" 5 "tgame back kitbob by kitbob"
m=$(mark "$SL")
try move kitboss
await "$SL" "$m" 5 "tgame round 3 by app"
await "$SL" "$m" 5 "tgame turn kitbob by kitbob"
await "$t/bob2.log" 0 10 "tgame seats play kitbob:1:acting kitboss:2:waiting kitcat:0:watching"
echo "ok: kitbob back in seat 1: round 3 his turn"
# 4. All mode, follow own
m=$(mark "$SL")
try stop kitboss
await "$SL" "$m" 5 "tgame ended stopped by app"
await "$SL" "$m" 5 "tgame frame 0 by app"
set_p mode '"all"'
set_p follow '"own"'
set_p time_limit 1
m=$(mark "$SL")
try start kitboss
await "$SL" "$m" 10 "${L}began kitbob, kitboss$"
await "$SL" "$m" 5 "tgame frame ${S[0]} by kitbob"
await "$SL" "$m" 5 "tgame frame ${S[1]} by kitboss"
await "$SL" "$m" 5 "tgame round 1 by app"
await "$t/cat.log" 0 10 "tgame seats play kitbob:1:acting kitboss:2:acting kitcat:0:watching"
try move kitboss
await "$SL" "$m" 5 "${L}done kitboss"
tail -c +$((m + 1)) "$SL" | grep -aq "tgame all_done" && fail "all_done with kitbob not done ($SL)"
await "$SL" "$m" 5 "tgame timeout kitbob by kitbob"
await "$SL" "$m" 5 "tgame all_done 1 by app"
await "$SL" "$m" 5 "tgame round 2 by app"
echo "ok: all mode: two seats (kitcat watching), each camera on its own seat; kitboss moved, kitbob timed out, all_done 1, round 2"
m=$(mark "$SL")
try move kitbob
await "$SL" "$m" 5 "${L}done kitbob"
tail -c +$((m + 1)) "$SL" | grep -aq "tgame all_done" && fail "all_done 2 with kitboss not done ($SL)"
try move kitboss
await "$SL" "$m" 5 "tgame all_done 2 by app"
tail -c +$((m + 1)) "$SL" | grep -aq "tgame timeout" && fail "a timeout with both done ($SL)"
echo "ok: round 2: all_done 2 after both moved"
for n in boss bob cat; do echo quit > "$t/$n.cmd"; done
echo "PASS: kit/table: seats from the players here by its children, turns in order, a timeout, a latecomer watching, away and back in the same seat, all mode's all_done, the frames ($t)"
