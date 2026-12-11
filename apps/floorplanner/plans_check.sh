#!/bin/bash
# tier: full
# cost: 2 min (2026-11-29)
# covers: apps/floorplanner/main/main.cpp apps/floorplanner/main/client_lua/init.lua apps/floorplanner/main/client_lua/pause.lua
# [FP_PLAN_LIST]: the plan list. The account a makes 30 plans by the
# picker's field and Enter; with the server stopped, their save files are
# given times hours and days apart (a plan from before meta/edited goes by
# its file's time), the three Haus ones one time (the number-aware tie).
# Then a, one client run after another (the client's own storage kept):
#   1. opens p20 and edits it (meta/edited now), opens p10 by its row
#      found through the filter (the last opened), and stars Haus_v10
#      (filtered: "Haus" shows the three, v2 before v10) and p05;
#   2. again, a new connection: the order is p10, the favourites p05 then
#      Haus_v10, p20, the rest by their times, newest first; the wheel over
#      the list scrolls it to its last row; a star there (the list drawn
#      again) keeps the scroll, and the last row's click opens that plan;
#   3. and 4. Copy this plan... offers the next version's name, the first
#      not taken (any case): _1e -> _1g past _1f, Haus_v2 -> Haus_v4 past
#      haus_v3.
#   5. a 40-character name's row takes two lines, the others one.
# Screenshots of the list in local/plans_check.
#   apps/floorplanner/plans_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
out="$here/local/plans_check"
rm -rf "$out"; mkdir -p "$out"
port=29877
export BUILDAT_CONNECT_PORTS=$port
pids=()
cleanup() {
	for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done
}
trap cleanup EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$here"

server() {
	local from=$(($(cat "$out/fp.log" 2>/dev/null | wc -l) + 1))
	Build/bin/buildat_server -m apps/floorplanner -D "$out/fp" -P $port -l 3 \
		>> "$out/fp.log" 2>&1 &
	spid=$!
	pids+=($spid)
	for _ in $(seq 300); do
		tail -n +$from "$out/fp.log" | grep -q "groups$" && return
		kill -0 $spid 2>/dev/null || break
		sleep 0.2
	done
	fail "the server did not start ($out/fp.log)"
}
# name log cmds [env...]: a client of `name` running the command file
client() {
	local n=$1 log=$2 cmds=$3; shift 3
	env BUILDAT_FP_NAME=$n BUILDAT_FP_PASSWORD=${n}pass1234 "$@" \
		timeout 240 Build/bin/buildat -o launch_ui=launch_menu -s 127.0.0.1:$port \
		-D "$out/cl_$n" -w 900x640 -l 3 -o sound_mute=1 -o floorplanner_font=100 -c @"$cmds" \
		> "$out/$log" 2>&1 ||
		fail "the client $n's drive ($out/$log): $(grep -ao 'Command sequence failed.*' "$out/$log" | head -1)"
}
# The client's own lines, not the drive's that quote them
lines() { grep -a "$2" "$out/$1" | grep -av " __app   : \|cmdseq"; }
# Back to the plans from a plan. Esc is the pause menu only once the
# snapshot has been taken (it follows "Entered the plan" a few ms later,
# and before it the editor is not up), so callers wait for "Snapshot:"
leave() {
	printf 'frames 3\nkeypress escape\nwait_log 5000 Pause menu shown\nframes 2\nclick Button "Other plan..."\nwait_log 10000 Plan picker:\nframes 2\n'
}

server
# The code is logged some ms after the "groups" line
wait_for_log "$out/fp.log" "setup code [A-Z0-9]+" 30 || fail "no setup code ($out/fp.log)"
code=$(grep -ao "setup code [A-Z0-9]*" "$out/fp.log" | tail -1 | awk '{print $3}')
printf 'wait_log_any 30000 admin script: done\nquit\n' > "$out/adm.cmds"
client adm adm.log "$out/adm.cmds" BUILDAT_FP_CODE=$code BUILDAT_FP_CREATE=1 \
	BUILDAT_FP_PASSWORD=adminpass12 "BUILDAT_FP_ADMIN=add a apass1234"

T=sample_plan_
names="${T}1a ${T}1b ${T}1c ${T}1d ${T}1e ${T}1f Haus_v2 haus_v3 Haus_v10"
for i in $(seq -w 1 21); do names="$names p$i"; done
{
	echo "wait_log_any 30000 Plan picker:"
	echo "frames 2"
	for n in $names; do
		echo "text $n"
		echo "keypress return"
		echo "wait_log 20000 Snapshot:"
		leave
	done
	echo quit
} > "$out/make.cmds"
client a make.log "$out/make.cmds"
# (the waits above are on the snapshot, which carries no name)
for n in $names; do
	[ -n "$(lines make.log "Entered the plan $n\$")" ] || fail "$n not entered (make.log)"
done
echo "ok: 30 plans made"

kill -INT $spid; wait $spid 2>/dev/null
now=$(date +%s)
stamp() { # name seconds-ago
	local f
	f=$(find "$out/fp" -path "*/$1/save.sqlite" | head -1)
	[ -n "$f" ] || fail "no save of $1"
	[ ! -s "$f-wal" ] || fail "$1 has a WAL left after the server stopped"
	touch -d @$((now - $2)) "$f"
}
for i in $(seq -w 1 21); do stamp p$i $((10#$i * 3600)); done
for v in Haus_v2 haus_v3 Haus_v10; do stamp $v $((2 * 86400)); done
k=0
for l in a b c d e f; do stamp "${T}1$l" $(((40 - k) * 86400)); k=$((k + 1)); done
server

# 1. p20 edited, p10 opened by its row, two stars
{
	echo "wait_log_any 60000 Scripted edit: done"
	leave
	echo "text p10"
	echo 'wait_log 5000 Plan list ("p10"): 1 of 30: p10'
	echo "frames 2"
	echo 'click Button "plan p10"'
	echo "wait_log 10000 Snapshot:"
	leave
	echo "text Haus"
	echo 'wait_log 5000 Plan list ("Haus"): 3 of 30: Haus_v2, haus_v3, Haus_v10'
	echo "frames 2"
	echo "screenshot $out/filtered.png"
	echo 'click Button "star Haus_v10"'
	echo "wait_log 10000 *Haus_v10"
	echo "frames 2"
	for _ in 1 2 3 4; do echo "keypress backspace"; done
	echo 'wait_log 5000 Plan list (""): 30 of 30'
	echo "frames 2"
	echo 'click Button "star p05"'
	echo "wait_log 10000 *p05"
	echo "frames 3"
	echo "screenshot $out/starred.png"
	echo quit
} > "$out/one.cmds"
client a one.log "$out/one.cmds" BUILDAT_FP_PLAN=p20 BUILDAT_FP_EDIT=1
grep -q "a: Haus_v10 made a favourite" "$out/fp.log" || fail "no star on Haus_v10 ($out/fp.log)"
echo "ok: the filter narrowed to the three Haus plans, v2 before v10; two stars"

# 2. A new connection: the order, the stars kept; the wheel to the end
last=${T}1a
{
	echo 'wait_log_any 60000 Plan list (""): 30 of 30'
	echo "frames 3"
	echo "screenshot $out/list.png"
	echo "mouse_pos Button \"plan p10\""
	for _ in $(seq 40); do echo "mouse_wheel -1"; echo "frames 1"; done
	echo "frames 2"
	echo "screenshot $out/scrolled.png"
	# A star down there: the list comes again, scrolled as it was
	echo "click Button \"star ${T}1c\""
	echo "wait_log 10000 *${T}1c"
	echo "frames 2"
	echo "click Button \"plan $last\""
	echo "wait_log 10000 Entered the plan $last"
	echo quit
} > "$out/two.cmds"
client a two.log "$out/two.cmds"
want="p10, *p05, *Haus_v10, p20"
for i in 01 02 03 04 06 07 08 09 11 12 13 14 15 16 17 18 19 21; do want="$want, p$i"; done
want="$want, Haus_v2, haus_v3"
for l in f e d c b a; do want="$want, ${T}1$l"; done
got=$(lines two.log 'Plan list ("")' | head -1 | sed 's/.*: 30 of 30: //')
[ "$got" = "$want" ] || fail "the order:
  got  $got
  want $want"
echo "ok: last opened, favourites, then by edit time; kept over a reconnect"
# [FP_RECENT_FOV] The launcher's recent order is meta/opened: the plan
# opened last has the newest (a tie in its second allowed); a read error
# fails, not reads as none
opened() { # save.sqlite
	sqlite3 "file:$1?mode=ro" "SELECT value FROM store WHERE store = 'main' AND key = 'meta/opened'"
}
f=$(find "$out/fp" -path "*/$last/save.sqlite" | head -1)
mine=$(opened "$f") || fail "sqlite3 could not read $f"
[ -n "$mine" ] || fail "no meta/opened on $last"
for g in $(find "$out/fp" -name save.sqlite); do
	v=$(opened "$g") || fail "sqlite3 could not read $g"
	[ "${v:-0}" -le "$mine" ] || fail "meta/opened $v on $g, newer than $last's $mine"
done
echo "ok: meta/opened newest on $last"
echo "ok: the wheel scrolled to the last row; a star there kept the scroll, and the row's click opened $last"

# 3., 4. Copy's offered name
for p in "${T}1e ${T}1g" "Haus_v2 Haus_v4"; do
	set -- $p
	printf 'wait_log_any 60000 Entered the plan %s\nwait_log_any 5000 Snapshot:\nframes 3\nkeypress escape\nwait_log 5000 Pause menu shown\nframes 2\nclick Button "Copy this plan..."\nwait_log 5000 Copy offered as\nframes 2\nquit\n' "$1" > "$out/copy.cmds"
	client a "copy_$1.log" "$out/copy.cmds" BUILDAT_FP_PLAN=$1
	lines "copy_$1.log" "Copy offered as $2$" > /dev/null ||
		fail "Copy of $1 offered $(lines "copy_$1.log" "Copy offered as" | sed 's/.*as //'), not $2"
	echo "ok: Copy of $1 offers $2"
done

# 5. [FP_PLAN_LIST_LONG_NAME]: a 40-character name's row two lines, its name
# within its cell; a short name's row one
long=Abcdefghij_abcdefghij_2026-12-07_1704_xy
{
	echo "wait_log_any 60000 Snapshot:"
	leave
	echo "text $long"
	echo "keypress return"
	echo "wait_log 20000 Snapshot:"
	leave
	echo 'wait_log_any 5000 Plan list (""): 31 of 31'
	echo "frames 3"
	echo "screenshot $out/long.png"
	echo quit
} > "$out/long.cmds"
client a long.log "$out/long.cmds" BUILDAT_FP_PLAN=Haus_v2
# The rows built: a two-line row 56 high, a one-line 30; each name within
# its cell
row() {
	lines long.log "Plan row $1: " | tail -1 |
		sed 's/.*: h \([0-9]*\), its name \([0-9]*\) px in \([0-9]*\)$/\1 \2 \3/'
}
for r in "$long 56" "p05 30"; do
	set -- $r $(row "${r% *}")
	[ $# = 5 ] && [ "$3" = "$2" ] && [ "$4" -le "$5" ] ||
		fail "the row of $1: h ${3:-?}, its name ${4:-?} px in ${5:-?}; want h $2, the name within its cell"
	echo "ok: $1's row h $3, its name $4 px in its cell's $5"
done
if grep -aq "Crash: SIG\|stack traceback" "$out"/*.log; then
	fail "$(grep -al "Crash: SIG\|stack traceback" "$out"/*.log | head -1)"
fi
echo "PASS: the plan list's order, stars, filter, scroll, a long name and Copy's name (screenshots in $out)"
