#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~45 s (2026-11-29)
# covers: builtin/voice/voice.cpp builtin/voice/client_lua/module.lua src/lua_bindings/voice.cpp builtin/kit/types/game_rules.lua src/client/web/index.html client/core/urho3d/overlay.lua
# [VOICE_CHAT] Voice chat on a fresh Workbench project, four clients, no
# microphone and no speakers: a talker's microphone is a test tone
# (BUILDAT_VOICE_TEST_SOURCE), each client logs what it decodes
# (BUILDAT_VOICE_TEST_SINK: frames, frequency, level, gain, pan) and
# SDL's audio is the dummy driver.
# kitboss (the admin, open mic, 440 Hz) places 3 kit/game_rules (voice on,
# range 12), 4 a players' spawner, 5 kit/team Red, 6 a "Join red" button,
# 7 kit/controls with a free pointer, 8 a kit/ui_chat. kitbob (the
# defaults: listen, his microphone never opened) joins on the spawner; it
# moves 60 m away and kitcat (open mic, 660 Hz) and kitdan (push to talk,
# 880 Hz) join there.
#  1. proximity: kitbob, 6 m from kitboss, hears 440 Hz at less than full;
#     kitcat hears nothing, and nobody hears kitcat
#  2. team: kitboss and kitcat join Red: kitcat hears him across 60 m,
#     kitbob nothing
#  3. global: kitbob hears both; kitbob's moderator mute is refused
#  4. kitboss mutes kitcat for everyone: kitbob stops hearing her
#  5. kitbob mutes kitboss for himself: the server stops sending him
#  6. push to talk: nobody has heard kitdan; Ctrl+V (Ctrl let go first)
#     and a V into the chat line leave his microphone closed
#  7. V held: his microphone opens, kitbob hears 880 Hz; released, then
#     Ctrl+V and a V into the field with it open: no frame more sent;
#     the client's own microphone marker shown only while V was held
#  8. the web client in Chrome (skipped without Chrome or web/), a fake
#     microphone playing 1320 Hz: the address's open mic refused, open mic
#     set in the game's settings, the marker shown, kitbob hears it
#  9. kitboss, rejoined, makes kitcat a moderator: her mute for everyone
#     works at once
# Then the server's counts line: the bandwidth a talker, and the latency
# from capture to decode (the test source's capture times).
#   util/voice_chat_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp voice_chat; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_WORKBENCH_STONE=1
export BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_CREATE=1
export SDL_AUDIODRIVER=dummy BUILDAT_VOICE_TEST_SINK=1
start_server "$t/srv.log" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -W "$here/web" -l 3 ||
	fail "the server did not come up ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$t/srv.log" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$t/srv.log" | head -1)
[ -n "$code" ] || fail "no setup code ($t/srv.log)"

# client <name> [-o ...]: a client driven through the fifo $t/<name>.cmd
client()
{
	local n=$1
	shift
	mkfifo "$t/$n.cmd"
	sleep 900 > "$t/$n.cmd" &
	CHECK_PIDS+=($!)
	env BUILDAT_JOIN_NAME=kit$n bin/buildat -C "$t/cc_$n" -D "$t/cu_$n" \
		-s localhost:$SERVER_PORT -w 640x400 -l 3 -o sound_mute=1 "$@" -c - \
		< "$t/$n.cmd" > "$t/$n.log" 2>&1 &
	CHECK_PIDS+=($!)
	wait_for_log "$t/$n.log" "Joined as kit$n" 120 ||
		fail "$n did not join ($t/$n.log, $t/srv.log)"
}
say() { echo "$2" > "$t/$1.cmd"; }
need() # <log> <regex> <seconds> <what>
{
	wait_for_log "$1" "$2" "$3" || fail "$4: no \"$2\" in $1"
}
lines() { grep -acE "$2" "$1" 2>/dev/null; }
# Until <log> has <n> lines matching <regex>
await_n() # <log> <regex> <n> <seconds> <what>
{
	local i
	for i in $(seq $(($4 * 5))); do
		[ "$(lines "$1" "$2")" -ge "$3" ] && return 0
		sleep 0.2
	done
	fail "$5: no $3 lines \"$2\" in $1"
}
n=0
edit()
{
	n=$((n + 1))
	say boss "event kit_edit $1"
	await_n "$t/boss.log" "entities, $n to undo" 1 10 "edit $n ($1)"
}
set_p() { edit "{\"op\": \"set\", \"id\": $1, \"comp\": 0, \"param\": \"$2\", \"value\": $3}"; }
# The sink's 1 s lines of <speaker> in <name>'s log
heard() { grep -a "voice sink: kit$2 (" "$t/$1.log"; }
hz_ok() # <line> <hz>: within 5 %
{
	local f
	f=$(echo "$1" | grep -oP '[0-9]+(?= Hz)')
	[ -n "$f" ] && [ "$f" -ge $(($2 * 95 / 100)) ] && [ "$f" -le $(($2 * 105 / 100)) ]
}

BUILDAT_VOICE_TEST_SOURCE=tone:440 BUILDAT_JOIN_CODE=$code \
	BUILDAT_JOIN_ADMIN="setting open_registration on" \
	client boss -o voice_chat=open_mic
say boss 'wait_log_any 30000 server window: the page ntfy'
say boss 'frames 3'
say boss 'click Button "Don*"'
need "$t/boss.log" "kit editor: edit rights: yes" 60 "kitboss"
say boss 'event kit_edit {"op": "mode", "on": true}'
need "$t/boss.log" "kit editor: edit mode on" 10 "kitboss"
# Before anyone has voice, nothing is placed in it
edit '{"op": "place", "type": "kit/game_rules", "pos": [0, 1, 0]}'
edit '{"op": "place", "type": "kit/spawner", "pos": [0, 1, 0]}'
set_p 4 players true
edit '{"op": "place", "type": "kit/team", "pos": [3, 1, 3]}'
edit '{"op": "place", "type": "kit/ui_button", "pos": [4, 1, 3]}'
set_p 6 label '"Join red"'
edit '{"op": "link", "id": 6, "comp": 0, "output": "pressed", "to": 5, "input": "join"}'
edit '{"op": "place", "type": "kit/controls", "pos": [5, 1, 3]}'
set_p 7 pointer '"cursor"'
edit '{"op": "place", "type": "kit/ui_chat", "pos": [6, 1, 3]}'
grep -aq "voice: on" "$t/boss.log" && fail "voice on before kit/game_rules' voice ($t/boss.log)"
set_p 3 voice true
set_p 3 voice_range 12
need "$t/boss.log" "voice: on, proximity, range 12" 10 "game_rules' voice reaching the client"

client bob
need "$t/bob.log" "player physics enabled" 60 "kitbob"
need "$t/bob.log" "voice: on, proximity, range 12" 20 "kitbob in voice"
edit '{"op": "move", "id": 4, "pos": [60, 1, 0]}'
BUILDAT_VOICE_TEST_SOURCE=tone:660 client cat -o voice_chat=open_mic
need "$t/cat.log" "player physics enabled" 60 "kitcat"
need "$t/cat.log" "voice: on, proximity, range 12" 20 "kitcat in voice"
BUILDAT_VOICE_TEST_SOURCE=tone:880 client dan -o voice_chat=push_to_talk
need "$t/dan.log" "voice: on, proximity, range 12" 60 "kitdan in voice"
need "$t/dan.log" "push to talk: the microphone opens at the first press" 10 \
	"kitdan's push to talk"
say boss 'event kit_edit {"op": "walk_here", "pos": [6, 1, 0]}'
need "$t/srv.log" "kitboss walks here" 10 "kitboss's walk"

# 1. Proximity
mark=$(heard bob boss | wc -l)
await_n "$t/bob.log" "voice sink: kitboss \(" $((mark + 3)) 20 "1: kitbob hearing kitboss"
l=$(heard bob boss | tail -1)
echo "1: kitbob: $l"
hz_ok "$l" 440 || fail "1: kitbob does not hear 440 Hz: $l"
g=$(echo "$l" | grep -oP 'gain \K[0-9.]+')
awk -v g="$g" 'BEGIN { exit !(g > 0.3 && g < 0.95) }' ||
	fail "1: kitboss 6 m away at gain $g, not between full and none"
[ -z "$(heard cat boss)" ] || fail "1: kitcat, 60 m away, hears kitboss ($t/cat.log)"
[ -z "$(heard bob cat)$(heard boss cat)" ] || fail "1: kitcat heard 60 m away"

# 2. Team: Red's two hear each other across the 60 m, kitbob nothing
say boss 'event kit_edit {"op": "try", "id": 5, "input": "join", "value": null}'
need "$t/srv.log" "kitboss joins team Red" 10 "2: kitboss's join"
say cat 'click Button "Join red"'
need "$t/srv.log" "kitcat joins team Red" 20 "2: kitcat's join"
set_p 3 voice_channel '"team"'
need "$t/bob.log" "voice: on, team, range 12" 10 "2: the team channel"
bob0=$(heard bob boss | wc -l)
await_n "$t/cat.log" "voice sink: kitboss \(" 3 20 "2: kitcat hearing kitboss"
await_n "$t/boss.log" "voice sink: kitcat \(" 3 20 "2: kitboss hearing kitcat"
l=$(heard cat boss | tail -1)
echo "2: kitcat: $l"
hz_ok "$l" 440 || fail "2: kitcat does not hear 440 Hz: $l"
echo "$l" | grep -q "gain 1.00" || fail "2: a team's voice not at full: $l"
[ "$(heard bob boss | wc -l)" -le $((bob0 + 1)) ] ||
	fail "2: kitbob, in no team, hears Red's kitboss"
[ -z "$(heard bob cat)" ] || fail "2: kitbob hears Red's kitcat"

# 3. Global; a player's moderator mute refused
set_p 3 voice_channel '"global"'
need "$t/bob.log" "voice: on, global, range 12" 10 "3: the global channel"
say bob 'event voice admin_mute kitboss'
await_n "$t/bob.log" "voice sink: kitcat \(" 3 20 "3: kitbob hearing kitcat"
l=$(heard bob cat | tail -1)
echo "3: kitbob: $l"
hz_ok "$l" 660 || fail "3: kitbob does not hear 660 Hz: $l"
mark=$(heard bob boss | wc -l)
await_n "$t/bob.log" "voice sink: kitboss \(" $((mark + 2)) 20 "3: kitbob hearing kitboss"
grep -aq "kitbob mutes" "$t/srv.log" && fail "3: kitbob, no moderator, muted someone"
heard bob boss | tail -1 | grep -q "gain 1.00" || fail "3: global not at full"

# 4. A moderator's mute
say boss 'event voice admin_mute kitcat'
need "$t/srv.log" "voice: kitboss mutes kitcat" 10 "4: the admin's mute"
need "$t/cat.log" "muted by a moderator" 10 "4: kitcat told"
cat0=$(heard bob cat | wc -l)
mark=$(heard bob boss | wc -l)
await_n "$t/bob.log" "voice sink: kitboss \(" $((mark + 3)) 20 "4: kitbob hearing kitboss on"
[ "$(heard bob cat | wc -l)" -le $((cat0 + 1)) ] ||
	fail "4: kitbob hears kitcat after her mute ($t/bob.log)"

# 5. kitbob's own mute of kitboss: no more sent to him
say bob 'event voice mute kitboss'
need "$t/bob.log" "voice: kitboss muted here" 10 "5: kitbob's mute"
bob0=$(heard bob boss | wc -l)
mark=$(heard cat boss | wc -l)
await_n "$t/cat.log" "voice sink: kitboss \(" $((mark + 3)) 20 "5: kitcat hearing kitboss on"
[ "$(heard bob boss | wc -l)" -le $((bob0 + 1)) ] ||
	fail "5: kitbob hears kitboss after muting him"

# 6. Push to talk: nothing from kitdan yet; Ctrl+V and V into a field are
# no press (each said, so the drive knows the key was read down)
[ -z "$(heard bob dan)$(heard boss dan)$(heard cat dan)" ] ||
	fail "6: kitdan heard before he pressed V"
# <why> <case> [drive line]: V held 1 s, read as down and not as talk;
# the drive line once it was read
ptt_ignored()
{
	local k
	k=$(lines "$t/dan.log" "voice key ignored: $1")
	say dan 'keydown V'
	await_n "$t/dan.log" "voice key ignored: $1" $((k + 1)) 10 "$2"
	[ -z "${3:-}" ] || say dan "$3"
	say dan 'delay 1000'
	k=$(lines "$t/dan.log" "voice key up, ")
	say dan 'keyup V'
	await_n "$t/dan.log" "voice key up, " $((k + 1)) 10 "$2: V up"
}
# Ctrl let go first, as a paste's often is: still no talk
ptt_ctrl()
{
	say dan 'keydown Ctrl'
	ptt_ignored "Ctrl held" "$1" 'keyup Ctrl'
}
ptt_field()
{
	say dan 'click LineEdit "kit chat 8"'
	say dan 'delay 300'
	ptt_ignored "a text field has the keys" "$1"
	# Enter on the empty line gives the keys back
	say dan 'keypress Return'
	say dan 'delay 300'
}
ptt_ctrl "6: Ctrl+V"
ptt_field "6: V into the chat line"
grep -aq "microphone opened" "$t/dan.log" &&
	fail "6: kitdan's microphone opened before a plain V ($t/dan.log)"
grep -a "voice key up, " "$t/dan.log" | grep -vq "up, 0 frames" &&
	fail "6: kitdan sent frames on Ctrl+V or in a field ($t/dan.log)"

# 7. V held: the microphone opens, kitbob hears him; let go, nothing more
say dan 'keydown V'
need "$t/dan.log" "microphone opened \(the test source tone:880\)" 10 "7: V"
await_n "$t/bob.log" "voice sink: kitdan \(" 1 10 "7: kitbob hearing kitdan"
l=$(heard bob dan | tail -1)
echo "7: kitbob: $l"
hz_ok "$l" 880 || fail "7: kitbob does not hear 880 Hz: $l"
say dan "screenshot $t/dan_sending.png"
k=$(lines "$t/dan.log" "voice key up, ")
say dan 'keyup V'
await_n "$t/dan.log" "voice key up, " $((k + 1)) 10 "7: V up"
bob0=$(heard bob dan | wc -l)
ptt_ctrl "7: Ctrl+V, the microphone open"
ptt_field "7: V into the chat line, the microphone open"
[ "$(heard bob dan | wc -l)" -le $((bob0 + 1)) ] ||
	fail "7: kitbob hears kitdan after V's release ($t/bob.log)"
# The frames sent at each V up since the microphone opened: at the
# release's (a held key Urho dropped and the drive pressed again is an up
# of its own, so the last before the first ignored press), the same at
# each up after. The client's own microphone marker (client/core/urho3d/
# overlay.lua): never before V, "sending" while it was held, hidden at its
# release and from then on.
python3 -I - "$t/dan.log" <<'EOF' || fail "7: kitdan sent frames or showed the marker after V's release ($t/dan.log)"
import re, sys
log = open(sys.argv[1], errors="replace").read()
at = log.index("microphone opened")
if "microphone marker" in log[:at]:
	print("7: kitdan's microphone marker before V"); sys.exit(1)
ev = re.findall(r"voice key (ignored): |voice key up, (\d+) frames sent|microphone marker: (\w+)", log[at:])
first = [i for i, e in enumerate(ev) if e[0]][0]
ups = [e for e in ev[:first] if e[1]]
release = int(ups[-1][1]) if ups else 0
after = [int(e[1]) for e in ev[first:] if e[1]]
marks = [e[2] for e in ev if e[2]]
print("7: kitdan: %d frames sent while V was held; at each up after: %s; the marker: %s" % (release, after, " ".join(marks)))
ok = release > 0 and len(after) >= 2 and set(after) == {release}
# Its last before the first ignored press hidden, none after it
ok = ok and "sending" in marks and [e[2] for e in ev[:first] if e[2]][-1] == "hidden" and \
	not [e for e in ev[first:] if e[2]]
sys.exit(0 if ok else 1)
EOF
grep -aq "microphone marker: sending to " "$t/boss.log" ||
	fail "kitboss (open mic) was not shown the microphone marker ($t/boss.log)"

# 8. The web client in Chrome, its microphone Chrome's fake one playing a
# WAV of 1320 Hz: kitweb's address asks for open mic and is refused; the
# game's settings set it, kitbob hears him, kitboss's mute ends the drive
web=
if command -v "${CHROME:-google-chrome}" > /dev/null && [ -f "$here/web/buildat.wasm" ]; then
python3 -I - "$t/tone.wav" <<'EOF'
import math, struct, sys, wave
w = wave.open(sys.argv[1], "wb")
w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(b"".join(struct.pack("<h", int(10000 * math.sin(2 * math.pi * 1320 * i / 48000)))
	for i in range(48000)))
EOF
cat > "$t/web.json" <<'J'
[
 ["nav", "${URL}?pref=voice_chat=open_mic"],
 ["waitlog_any", "Not taken from the address: pref=voice_chat=open_mic", 60],
 ["waitlog", "accounts: the login page shown", 120], ["frames", 3],
 ["click", "Button", "Create a new account"], ["frames", 3],
 ["type", "kitweb"], ["key", "Tab"], ["type", "checkpass12"], ["key", "Tab"],
 ["type", "checkpass12"], ["frames", 2], ["click", "Button", "Create account"],
 ["waitlog", "Joined as kitweb", 30],
 ["waitlog", "microphone stays closed: voice_chat is listen", 120],
 ["key", "Escape"], ["waitlog", "pause: the menu shown", 10], ["frames", 3],
 ["click", "Button", "Settings..."], ["waitlog", "Game settings shown", 10], ["frames", 3],
 ["click", "DropDownList", "dropdown_voice_chat"],
 ["waitlog", "dropdown_voice_chat open", 10], ["frames", 3],
 ["click", "Text", "open microphone"],
 ["waitlog", "microphone opened \\(the default capture device", 10],
 ["waitlog", "microphone marker: sending to ", 10], ["frames", 3],
 ["shot", "${OUT}/sending.png"],
 ["waitlog", "muted by a moderator", 60]
]
J
WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" WEB_DRIVE_CHROME_ARGS="--use-fake-device-for-media-stream --use-fake-ui-for-media-stream --use-file-for-fake-audio-capture=$t/tone.wav" \
	"$here/util/web_drive.sh" chrome workbench "$t/web.json" "$t/web" > "$t/web.txt" 2>&1 &
web=$!
CHECK_PIDS+=($web)
# Until kitbob has heard 2 s of him, or the drive ended
for i in $(seq 900); do
	[ "$(lines "$t/bob.log" "voice sink: kitweb \(")" -ge 2 ] && break
	kill -0 $web 2>/dev/null || break
	sleep 0.2
done
l=$(heard bob web | tail -1)
[ -n "$l" ] || fail "8: kitbob does not hear kitweb ($t/web.txt, $t/web/page.log)"
echo "8: kitbob: $l"
hz_ok "$l" 1320 || fail "8: kitbob does not hear 1320 Hz: $l"
say boss 'event voice admin_mute kitweb'
wait $web || fail "8: the web drive ($t/web.txt)"
else
	echo "8: skipped: no Chrome or web/"
fi

# The counts: a line each 10 s
need "$t/srv.log" "voice: [0-9]+ s: .*kbit/s a talker" 20 "the server's counts"
grep -a "voice: [0-9]* s: " "$t/srv.log" | sed 's/^.*voice *: /  server: /'

# 9. [SEC_REVIEW_082] A level changed while connected counts at once:
# kitboss, back with "level kitcat 30", makes kitcat a moderator, and her
# mute for everyone works without her reconnecting (voice kept its first
# answer: a moderator made a Resident went on muting)
say boss quit
for i in $(seq 50); do
	pgrep -f "[b]in/buildat -C $t/cc_boss " >/dev/null || break
	sleep 0.2
done
mkfifo "$t/boss2.cmd"
sleep 900 > "$t/boss2.cmd" &
CHECK_PIDS+=($!)
env BUILDAT_JOIN_NAME=kitboss "BUILDAT_JOIN_ADMIN=level kitcat 30" bin/buildat \
	-C "$t/cc_boss" -D "$t/cu_boss" -s localhost:$SERVER_PORT -w 640x400 -l 3 \
	-o sound_mute=1 -c - < "$t/boss2.cmd" > "$t/boss2.log" 2>&1 &
CHECK_PIDS+=($!)
need "$t/boss2.log" "admin result: kitcat is a" 120 "9: kitcat made a moderator"
say cat 'event voice admin_mute kitbob'
need "$t/srv.log" "voice: kitcat mutes kitbob" 10 "9: kitcat's mute as a moderator"
for p in boss2 bob cat dan; do say $p quit; done
for i in $(seq 50); do
	pgrep -f "[b]in/buildat -C $t/cc_" >/dev/null || break
	sleep 0.2
done
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null

# kitbob's microphone: never opened, said so
grep -aq "voice: the microphone stays closed: voice_chat is listen" "$t/bob.log" ||
	fail "kitbob (the defaults) did not say his microphone stays closed"
grep -aq "microphone opened" "$t/bob.log" && fail "kitbob's microphone opened"
grep -aq "microphone marker" "$t/bob.log" && fail "kitbob shown the microphone marker"
grep -aq "microphone opened (the test source tone:440)" "$t/boss.log" ||
	fail "kitboss's test source did not open"
grep -a "voice test: the codec" "$t/boss.log" | sed 's/^.*voice *: /  client: /'
# Latency: a frame's capture (its last sample) to its decode, same clock
python3 -I - "$t/boss.log" "$t/bob.log" "$t/cat.log" <<'EOF' || fail "latency"
import re, sys
cap = {}
for m in re.finditer(r"voice test: frame (\d+) captured at (\d+) us", open(sys.argv[1], errors="replace").read()):
	cap[int(m.group(1))] = int(m.group(2))
d = []
for f in sys.argv[2:]:
	for m in re.finditer(r"voice sink: frame (\d+) from kitboss arrived at (\d+) us", open(f, errors="replace").read()):
		s = int(m.group(1))
		if s in cap:
			d.append((int(m.group(2)) - cap[s]) / 1000.0)
if not d:
	print("no frame matched"); sys.exit(1)
d.sort()
print("latency, capture to decode: %d frames, median %.1f ms, max %.1f ms (playback adds the 80 ms buffer)" % (len(d), d[len(d) // 2], d[-1]))
sys.exit(0 if d[len(d) // 2] < 200 else 1)
EOF
echo "PASS: voice chat: proximity, team and global channels, a moderator's and a player's mutes, a moderator made mid-connection, the defaults' microphone closed; push to talk: closed until V, Ctrl+V and V in a field ignored, V heard, nothing after its release, the microphone marker while sending; the web client's open mic heard"
# vim: set noet ts=4 sw=4:
