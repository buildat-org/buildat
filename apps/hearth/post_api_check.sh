#!/bin/bash
# tier: quick
# cost: ~60 s (2026-11-29)
# covers: apps/hearth/main/main.cpp builtin/accounts/accounts.cpp builtin/accounts/agents.h builtin/accounts/ntfy.h builtin/accounts/client_lua/accounts.lua builtin/accounts/client_lua/admin_pages.lua
# [HEARTH_POST_API]: a topic only a moderator starts threads in. The admin
# (on a headless weston's Xwayland of the check's own, whose clipboard
# xclip reads) adds "Claude", a moderator, and "mem", a member, by the
# admin script, then makes each an agent token on the Server window's
# Accounts page, Tokens..., without logging in as either: shown once,
# copied by its Copy, in no log. curl posts a thread there with Claude's
# token in "token" and a reply with it as Authorization: Bearer; the page
# and the client's thread show both "via API". mem's token is refused the
# thread; a page's request (an Origin), a GET, an old Hearth "hrt_" token
# and a bad one are refused. Claude's token revoked on the page is
# refused with 403; mem banned, mem's token is refused. bob, not the
# admin, is refused Claude's tokens page by the server. Screenshots, kept
# with KEEP_TMP=1: $t/token.png (the token shown once), $t/tokens.png (the
# account's list), $t/accounts.png (the Accounts page).
#
#   apps/hearth/post_api_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
for c in weston xclip; do
	command -v $c > /dev/null || skip "no $c"
done
check_tmp hearth_post_api; t=$CHECK_TMP

cd "$here/Build"
check_build
sock=buildat-hpa-$$
weston --backend=headless --xwayland --socket=$sock --width=1100 \
	--height=900 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
start_server "$t/srv.log" "setup code" 60 auto \
	bin/buildat_server -m ../apps/hearth -D "$t/srv" -l 3 ||
	fail "Hearth did not start"
CHECK_PIDS+=($SERVER_PID)
P=$SERVER_PORT
code=$(grep -ao "setup code [A-Z0-9]*" "$t/srv.log" | cut -d' ' -f3)

client(){ # name password requests waits [env...]: waits, a line each
	local n=$1 pw=$2 reqs=$3 waits=$4 i=0 w
	shift 4
	{ while IFS= read -r w; do
			[ -n "$w" ] && i=$((i + 1)) && echo "wait_log_any 20000 \"id\":$((1000 + i)),"
		done <<< "$reqs"
		while IFS= read -r w; do
			[ -n "$w" ] && echo "wait_log_any 20000 $w"
		done <<< "$waits"
		echo quit
	} > "$t/cmds_$n"
	: > "$t/$n.log"
	env BUILDAT_HEARTH_NAME=$n BUILDAT_HEARTH_PASSWORD=$pw \
		BUILDAT_HEARTH_CREATE=1 BUILDAT_HEARTH_CODE=$code \
		BUILDAT_HEARTH_REQS="$reqs" "$@" \
		timeout 90 bin/buildat -o launch_ui=launch_menu -D "$t/cl_$n" \
		-w 800x600 -l 3 -o sound_mute=1 -s 127.0.0.1:$P \
		-c @"$t/cmds_$n" > "$t/$n.log" 2>&1 ||
		fail "the client $n ($t/$n.log): $(grep -a "Command sequence failed" "$t/$n.log" | tail -1)"
}
answer(){ grep -ao "hr: {.*\"id\":$2,.*" "$t/$1.log" | head -1; }
post(){ # json [curl args...]: the status, the answer in $t/out
	local j=$1
	shift
	curl -s -o "$t/out" -w '%{http_code}' "$@" -H 'Content-Type: application/json' \
		-d "$j" "http://127.0.0.1:$P/api/v1/post"
}

# The admin's own client, driven line by line through a fifo
CL=$t/admin_ui.log
mark() { wc -c < "$1"; }
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		tail -c +$(($2 + 1)) "$1" | grep -qaE "$4" && return 0
		kill -0 $CLIENT 2>/dev/null || fail "the client is gone ($CL)"
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($t/srv.log, $CL)"
}
cmd() { printf '%s\n' "$@" >&3; }
step() # <seconds> <regex in the client's log> <command>...
{
	local s=$1 re=$2 m
	shift 2
	m=$(mark "$CL")
	cmd "$@"
	await "$CL" "$m" "$s" "$re"
}
# The clipboard once it holds something other than <last>
clip() # <last>
{
	local i got
	for i in $(seq 50); do
		got=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
		[ -n "$got" ] && [ "$got" != "$1" ] && break
		sleep 0.2
	done
	printf '%s' "$got"
}
mkfifo "$t/cmd"
sleep 300 > "$t/cmd" &
CHECK_PIDS+=($!)
DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_HEARTH_NAME=admin \
	BUILDAT_HEARTH_PASSWORD=checkpass12 BUILDAT_HEARTH_CREATE=1 \
	BUILDAT_HEARTH_CODE=$code BUILDAT_HEARTH_REQS='{"cmd":"new_topic","name":"Release notes"}
{"cmd":"topic_mod_threads","topic":1,"on":true}' \
	BUILDAT_HEARTH_ADMIN='add Claude claudepass1234
level Claude 30
add mem mempass1234
level mem 10
add bob bobpass1234' \
	timeout 200 bin/buildat -o launch_ui=launch_menu -D "$t/cl_admin" \
	-w 1024x800 -l 3 -o sound_mute=1 -s 127.0.0.1:$P -c - \
	< "$t/cmd" > "$CL" 2>&1 &
CLIENT=$!
CHECK_PIDS+=($CLIENT)
exec 3> "$t/cmd"
await "$CL" 0 60 "Joined as admin"
await "$CL" 0 20 "admin script: done"
await "$CL" 0 20 '"id":1002,'
answer admin_ui 1002 | grep -q '"ok":true' || fail "the topic: $(answer admin_ui 1002)"
grep -aq "admin result: Claude is a Steward" "$CL" || fail "Claude made a Steward ($CL)"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
await "$CL" 0 20 "server window: closed"
step 10 "server window: the page account" "frames 3" 'click Button "accounts: server button"'
step 10 "[0-9]+ accounts listed" "frames 3" 'click Button "Accounts*"'
cmd "frames 5" "screenshot $t/accounts.png"
step 10 "accounts: agents: 0 tokens, on" "frames 3" 'click Button "tokens Claude"'
step 10 "accounts: agents: a token made for Claude" "frames 3" 'click Button "Make a token"'
cmd "frames 5" "screenshot $t/token.png"
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
T1=$(clip "")
[[ $T1 =~ ^bat_[0-9a-f]{64}$ ]] || fail "Claude's token copied is not one: $T1 ($t/token.png)"
cmd "frames 3" 'click Button "Done"' "frames 5" "screenshot $t/tokens.png"
# (back by the header's trail)
cmd "frames 3" 'click Button "< Accounts"' "frames 3"
step 10 "accounts: agents: 0 tokens, on" "frames 3" 'click Button "tokens mem"'
step 10 "accounts: agents: a token made for mem" "frames 3" 'click Button "Make a token"'
step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
TM=$(clip "$T1")
[[ $TM =~ ^bat_[0-9a-f]{64}$ ]] && [ "$TM" != "$T1" ] || fail "mem's token copied is not one: $TM"
cmd "frames 3" 'click Button "Done"'
grep -aq "admin made an agent token [0-9a-f]* (builder, \"script\") for Claude" "$t/srv.log" ||
	fail "no log of the token made ($t/srv.log)"

curl -s "http://127.0.0.1:$P/api/v1/topics" | grep -q '"id":1,"name":"Release notes","parent":0' ||
	fail "/api/v1/topics: $(curl -s "http://127.0.0.1:$P/api/v1/topics")"
s=$(post "{\"token\":\"$T1\",\"topic\":1,\"title\":\"0.7.110\",\"body\":\"The **notes**.\"}")
[ "$s" = 200 ] && grep -q '"ok":true' "$t/out" || fail "the thread: $s $(cat "$t/out")"
TH=$(grep -o '"id":[0-9]*' "$t/out" | cut -d: -f2)
grep -q "\"url\":\"http://127.0.0.1:$P/t/$TH\"" "$t/out" || fail "its url: $(cat "$t/out")"
s=$(post "{\"thread\":$TH,\"body\":\"A fix after.\"}" -H "Authorization: Bearer $T1")
[ "$s" = 200 ] && grep -q "/t/$TH#m" "$t/out" || fail "the reply by Bearer: $s $(cat "$t/out")"
grep -aq "Claude posted the reply [0-9]* by the agent token \"script\"" "$t/srv.log" ||
	fail "no log of the post ($t/srv.log)"
curl -s "http://127.0.0.1:$P/t/$TH" > "$t/page"
n=$(grep -o '>Claude</a></b> <span title="[^"]*">(via API)</span>' "$t/page" | wc -l)
[ "$n" = 2 ] && grep -q "<strong>notes</strong>" "$t/page" && grep -q "A fix after." "$t/page" ||
	fail "the page marks $n of 2: $(grep -o 'class="meta">.\{0,200\}' "$t/page")"
s=$(post "{\"token\":\"$TM\",\"topic\":1,\"title\":\"x\",\"body\":\"y\"}")
[ "$s" = 400 ] && grep -q '"error":"only a [A-Za-z]* \(can \)\?start[s]* a thread in Release notes' "$t/out" ||
	fail "the member's thread: $s $(cat "$t/out")"
s=$(post "{\"token\":\"$T1\",\"thread\":$TH,\"body\":\"z\"}" -H 'Origin: https://evil.example')
[ "$s" = 403 ] || fail "a page's request: $s $(cat "$t/out")"
s=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$P/api/v1/post")
[ "$s" = 405 ] || fail "a GET: $s"
s=$(post "{\"token\":\"hrt_$(printf '%064d' 7)\",\"thread\":$TH,\"body\":\"z\"}")
[ "$s" = 403 ] && grep -q '"error":"a bad or revoked token"' "$t/out" ||
	fail "an old Hearth token: $s $(cat "$t/out")"
s=$(post "{\"token\":\"bat_00\",\"thread\":$TH,\"body\":\"z\"}")
[ "$s" = 403 ] && grep -q '"ok":false' "$t/out" || fail "a bad token: $s $(cat "$t/out")"

# Revoked on Claude's page
cmd "frames 3" 'click Button "< Accounts"' "frames 3"
step 10 "accounts: agents: 1 tokens, on" "frames 3" 'click Button "tokens Claude"'
step 10 "accounts: agents: revoked script of Claude" "frames 3" 'click Button "Revoke script"'
s=$(post "{\"token\":\"$T1\",\"thread\":$TH,\"body\":\"revoked\"}")
[ "$s" = 403 ] && grep -q '"error":"a bad or revoked token"' "$t/out" ||
	fail "the revoked token: $s $(cat "$t/out")"
cmd "sync 2000" quit
exec 3>&-
wait $CLIENT 2>/dev/null

client admin checkpass12 "{\"cmd\":\"thread\",\"thread\":$TH}" "admin script: done" \
	"BUILDAT_HEARTH_ADMIN=ban mem"
n=$(answer admin 1001 | grep -o '"api":true' | wc -l)
[ "$n" = 2 ] || fail "the client's thread marks $n of 2: $(answer admin 1001 | head -c 400)"
grep -aq "admin result: mem was banned" "$t/admin.log" || fail "mem's ban ($t/admin.log)"
s=$(post "{\"token\":\"$TM\",\"thread\":$TH,\"body\":\"banned\"}")
[ "$s" = 403 ] && grep -q '"error":"the token.s account is refused: ' "$t/out" ||
	fail "the banned account's token: $s $(cat "$t/out")"

client bob bobpass1234 "" "accounts: agents: Only the" "BUILDAT_HEARTH_ADMIN=tokens Claude"
grep -aq "accounts: agents: Only the Host makes another account's agent tokens" "$t/bob.log" ||
	fail "bob's look at Claude's tokens: $(grep -a "accounts: agents" "$t/bob.log")"
for f in "$t/srv.log" "$CL" "$t/admin.log" "$t/bob.log"; do
	grep -aqF "${T1#bat_}" "$f" && fail "Claude's token is in $f"
	grep -aqF "${TM#bat_}" "$f" && fail "mem's token is in $f"
done
for p in accounts token tokens; do
	[ -s "$t/$p.png" ] || fail "no screenshot $t/$p.png"
done
echo "PASS: agent tokens made by the admin on the Accounts page for other accounts, shown once and copied; a thread and a reply (Bearer) by token in a moderators' topic, marked via API; a member's, a page's, a GET's, an old hrt_, a bad, a revoked and a banned account's token refused; bob refused another's tokens; screenshots $t/accounts.png $t/token.png $t/tokens.png"
