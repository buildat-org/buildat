#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~4 min (2026-11-18)
# covers: apps/workbench/templates/brimstone_speedway/** builtin/kit/types/controls.lua util/kit_racer_drive.py builtin/kit/client_lua/music.lua builtin/kit/types/mute_button.prefab.json builtin/kit/client_lua/move.lua builtin/kit/client_lua/players.lua builtin/kit/client_lua/controls.lua builtin/kit/kit.cpp builtin/kit/kit_symmetry_copies.h builtin/kit/kit_entity_json.h builtin/kit/kit_packages.h builtin/kit/kit_origins.h builtin/kit/kit_play.cpp builtin/kit/kit_play_grants.h builtin/kit/kit_play_bots.h builtin/kit/kit_play_acts.h builtin/kit/kit_play_ranged.h builtin/kit/types/checkpoint.lua
# [KIT_TOP_DOWN] (7), (8) The Brimstone Speedway template (a top-down racer:
# local/brim_car in kit/controls' plane horizontal, its race, checkpoints,
# crates and mines) on Workbench; one server, kitboss (the admin) and kitbob
# on a headless weston's Xwayland of the check's own; the cars driven round
# the Bone Yard's centre line by a closed loop over the fifo (each body
# line's place, speed and yaw: A/D toward a point ahead, W/S to a speed for
# the bends):
#   0. New from it (the edits: one lap a race and a trial, a mine 30 damage,
#      crate 2 mines; the editor's idle frames read no still look,
#      [KIT_STILL_LOOKS]): the lobby's full screen and its two tracks
#      (lobby.png), Race: kitboss on the grid, the Start button; kitbob
#      joins and picks Race: the second slot (grid.png);
#   1. Start: the countdown, then both go at once (GO on both screens);
#   2. (8) bodies colliding: kitbob drives from his slot through the middle
#      of kitboss's standing car: kitboss pushed a metre or more
#      (the server's steps; his own client corrected) (push.png);
#   2b. [KIT_RACE_PIECES] each wreck its own wait: kitbob wrecked on the
#      grid (the builder's Try), kitboss a second later: kitbob back alone
#      after his 2 s, kitboss after his own (c:respawn_waiting(by));
#   3. the race: kitboss round first, a handbrake drift into the bend
#      after checkpoint 1 (turned through it, never spun, then straight
#      again: drift.png; the slide itself util/kit_racer_sim_check.lua's), the crate's mines
#      taken and one dropped behind him on the north straight (at x -20,
#      some 25 m past the bend before it: kitbob's line straight at it as
#      he aims; dropped at the crates he came on it 6 m out of that bend
#      and missed, 0a7l), kitbob after him onto it: the
#      mine's blast, his wreck (kit/health's death: the effects, a scorch
#      mark, wreck.png), back on the road at checkpoint 2 two seconds later
#      (kit/checkpoint's respawn), kitboss driving on meanwhile;
#      kitboss 1st, kitbob 2nd, the race over; the result card (result.png);
#   4. the time trial (its own scene): kitboss over the line at the start
#      with no checkpoint passed: no lap (the car's step meets the line with
#      lap_open off), then round: checkpoints 1, 2, 3, the lap, the result
#      card with the time; no prediction correction on that lap; the top
#      speed approached slowly (on full throttle from the line: faster at 6 s
#      than at 2 s, both under the top) (track.png on the way, trial.png);
#   5. the car's effects drawn on kitboss's client (kit.effect, kit.mark):
#      exhaust smoke, road dust, tyre marks; Kit's counts of them.
#   (4z37h) The pause menu (Escape) in a run: Retry and To lobby to kitboss
#   alone on the grid, To lobby alone with kitbob there too, neither in the
#   lobby; in the trial Retry starts it again, To lobby takes him to the
#   lobby. [KIT_RACE_PIECES] Before that To lobby, kitboss put into the
#   checkpoints 2, 1, 3, 2 in turn (walk_here): 1 and 2 counted, the others
#   out of order not. The joins and the runs' starts not running the Bone Yard's
#   generator (its output kept in the composition); in that output, the
#   east straight's two bends' run-off joined, no wall stub between.
#   [MUSIC_SYNTH] The music (kit/music, played by jam): the lobby's song
#   (Yard Vamp) in play; (4z37i) none on the grid and in the countdown, the
#   race's (Scrap Heat) from GO on both (the same place on the song's
#   timeline, by the logs' clocks); none on the result card, the lobby's
#   once its Lobby is pressed; the trial's Retry: none in its countdown,
#   the race's from its GO; none on the trial's result; none once the round
#   is stopped. [KIT_MUSIC_LOAD_HOLD] no song
#   played while a scene loads (kitbob's join, kitboss's trial scene):
#   none before "the scene loaded" but a held one.
#   [KIT_MUTE_BUTTON] The lobby's mute button (top right): "Sound off" in
#   the scripted run (muted), clicked: "kit: sound on" and it reads "Sound
#   on" (lobby_sound.png), clicked again muted (SDL's dummy driver: nothing
#   heard either way).
#   6. [KIT_CHASE_HEADING] Switched to a chase camera behind the car by
#      kit/controls' camera chase and chase_follow 0.3 alone: a trial through
#      a U bend, the camera's yaw following the car's (chase_east.png,
#      chase_west.png), a right drag not turning it.
# Screenshots, kept with KEEP_TMP=1: $t/lobby.png, $t/lobby_sound.png, $t/grid.png, $t/push.png,
# $t/drift.png, $t/wreck.png, $t/result.png, $t/track.png, $t/trial.png,
# $t/chase_east.png, $t/chase_west.png, $t/checkpoint.png
#   util/kit_racer_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v weston > /dev/null || skip "no weston"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_racer; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_JOIN_PASSWORD=checkpass12
check_build

# The entities by name (the template's ids), the race's scene's and the trial's
python3 -I - "$here/apps/workbench/templates/brimstone_speedway/composition.json" \
		> "$t/ids" <<'PY' || fail "the template's composition"
import json, sys
d = json.load(open(sys.argv[1]))
scene = {e["name"]: e["id"] for e in d["entities"] if e.get("kind") == "scene"}
def find(name, s):
    return [e["id"] for e in d["entities"] if e.get("name") == name and
            e.get("parent") == scene[s]]
print("RACE=%d WEAPONS=%d TRIAL=%d CRATE=%d CONTROLS=%d" % (find("the race", "world")[0],
      find("the weapons", "world")[0],
      find("the race", "trial")[0], find("crate", "world")[1],
      [e["id"] for e in d["entities"] if any(c["type"] == "kit/controls"
       for c in e.get("components", []))][0]))
# [KIT_RACE_PIECES] the trial's checkpoint 1 (linked to its race)
print("CP1=%d" % [e["id"] for e in d["entities"] if e.get("name") == "checkpoint 1" and
      e["components"][0]["links"][0]["to"] == find("the race", "trial")[0]][0])
# (4z37h) Two bends' run-off on one side close together joined: on the
# east straight between corners 7 and 8 (x 95, both 5 m) the outside wall
# out at 6 + 5 m all along, none at the road's edge (6 m)
gen = [e["id"] for e in d["entities"] if any(c["type"] == "local/brim_yard"
       for c in e.get("components", []))][0]
for e in d["entities"]:
    if e.get("parent") == gen and e["name"] in ("a concrete wall", "a tyre wall"):
        for q in e["components"][0]["params"]["points"]:
            x, z = e["pos"][0] + q[0], e["pos"][2] + q[1]
            assert not (100.5 < x < 105.5 and 5 < z < 50), ("a wall stub", e["id"], x, z)
PY
. "$t/ids"
# The Bone Yard's line: its corners, each bend's radius (local/brim_yard's
# corners, the road laid along them); the finish line's x on the first straight
export PATH_PTS="-100,-58,12 60,-58,10 60,-34,10 10,-34,9 0,-14,9 30,0,10 95,0,12 95,55,12 50,55,9 40,30,8 25,30,8 15,58,10 -40,58,12 -55,20,10 -30,5,9 -60,-10,10 -100,-20,12"
LINE_X=-64

# The driver (util/kit_racer_drive.py): round the track's line (PATH_PTS:
# its corners "x,z,r ...", the straights between them and an arc of radius r round each: the line the
# template's road was laid along), or at TARGET x,z: A/D toward a point
# ahead by the heading, W/S to a speed for the bends ahead (planned at A_LAT
# across, A_BRAKE braking), backing off when stuck; DRIFT x,z: the handbrake
# (Space) DRIFT_S seconds (timed by the client) and the bend's steering there,
# once, a screenshot DRIFT_SHOT as it ends; SHOTS "x,z,path ...": a screenshot near
# each place, once; FIRE_ON: the fire key (Left Ctrl) once as that shows in
# the log (FIRE_AT x,z: then once within 4 m of there); AIM_FILE: once that
# file holds "x,z", through there when it is ahead. A line a sample:
# the time, the place, the speed, the heading and the velocity's (degrees)

sock=buildat-racer-$$
weston --backend=headless --xwayland --socket=$sock --width=1100 \
	--height=800 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
SL=$t/srv.log CL=$t/boss.log FD=3
mark() { wc -c < "$1"; }
as() # <boss|bob>: the client the next commands drive
{
	if [ "$1" = bob ]; then
		CL=$t/bob.log CLIENT=$BOB FD=4
	else
		CL=$t/boss.log CLIENT=$BOSS FD=3
	fi
}
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		tail -c +$(($2 + 1)) "$1" | grep -qaE "$4" && return 0
		kill -0 $CLIENT 2>/dev/null || fail "the client is gone ($CL)"
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($SL, $CL)"
}
seen() { tail -c +$(($2 + 1)) "$1" | grep -qaE "$3"; } # <log> <offset> <regex>
# (4z37i) From <offset> to the first line matching <regex> no song started
# and, at that line, none on: one stopped since (or, with a fourth 1, none
# on at the offset)
quiet() # <log> <offset> <regex> [1]
{
	tail -c +$(($2 + 1)) "$1" | awk -v re="$3" -v off="${4:-0}" '
		$0 ~ re { found = 1; exit }
		/kit: music [0-9]+ stopped/ { off = 1; next }
		/kit: music [0-9]+ (".*" from |on at )/ { print "a song: " $0; bad = 1; exit }
		END { if (bad) exit 1; if (!found) print "no \"" re "\""; else if (!off) print "a song still on"
			exit !(found && off) }'
}
# (4z37i) The race's song from its start, at the countdown's end: the first
# "Scrap Heat" after the first line matching <regex> after <offset> (the
# countdown's start) comes <seconds> or more after it
song_at_go() # <log> <offset> <regex> <seconds>
{
	python3 -I - "$@" <<'PY'
import re, sys
log, at, start, least = sys.argv[1], int(sys.argv[2]), sys.argv[3], float(sys.argv[4])
L = open(log, "rb").read()[at:].decode(errors="replace").splitlines()
def t(l):
    h, m, s = re.search(r"(\d+):(\d+):([\d.]+) ", l).groups()
    return int(h) * 3600 + int(m) * 60 + float(s)
i = next(i for i, l in enumerate(L) if re.search(start, l))
song = next(l for l in L[i:] if '"Scrap Heat" from' in l)
at = float(re.search(r"from ([\d.]+) s", song)[1])
assert t(song) - t(L[i]) >= least and at < 1.5, (L[i], song)
print("%.1f s after the countdown's start, from %.2f s" % (t(song) - t(L[i]), at))
PY
}
# [KIT_MUSIC_LOAD_HOLD] from a scene entered (kit:you) on, no song played
# (a "from" line not held, an "on at") before the load's end
held_first() # <log> <offset>
{
	tail -c +$(($2 + 1)) "$1" | sed -n '/kit: this player is entity/,$p' |
		sed '/kit: music: the scene loaded/q' |
		grep -aE 'kit: music [0-9]+ (".*" from .*|on at .*)' | grep -avq "held: the scene loading"
	[ $? -ne 0 ]
}
cmd() { printf '%s\n' "$@" >&$FD; }
step() # <seconds> <regex in the client's log> <command>...
{
	local s=$1 re=$2 m
	shift 2
	m=$(mark "$CL")
	cmd "$@"
	await "$CL" "$m" "$s" "$re"
}
body() # the body's x, z and corrections now, into bx, bz, bc
{
	local m
	m=$(mark "$CL")
	step 5 "kit: body at" "event kit_body"
	read bx bz bc <<< "$(tail -c +$((m + 1)) "$CL" | grep -aoP 'kit: body at \K-?[0-9.]+,-?[0-9.]+,-?[0-9.]+, [0-9]+ acks, [0-9]+' |
		tail -1 | sed -E 's/^(-?[0-9.]+),-?[0-9.]+,(-?[0-9.]+), [0-9]+ acks, ([0-9]+)$/\1 \2 \3/')"
}
drive() # <who> <seconds> <stop regex>: the driver on that client (env TARGET, FIRE_ON, DRIFT, SHOTS)
{
	python3 -I "$here/util/kit_racer_drive.py" "$t/$1.log" "$t/$1.cmd" "$2" "$3" > "$t/drive_$1.log" 2>&1
}
# (4z37h) Escape's pause menu: its items line matching <regex> and not
# <regex 2> (if given), then Continue
pause_open() # <regex>: Escape's menu open, its items line matching
{
	# (an item reaches the client with its scene's entities, which may
	# still be drawn as a run starts: closed and opened again until then)
	local i m items=
	for i in $(seq 10); do
		m=$(mark "$CL")
		step 10 "pause: the items" "keypress Escape"
		items=$(tail -c +$((m + 1)) "$CL" | grep -a "pause: the items" | tail -1)
		echo "$items" | grep -qE "$1" && return 0
		step 10 "pause: the menu closed" "frames 3" 'click Button "Continue"'
		sleep 1
	done
	fail "the pause menu not \"$1\": $items ($CL)"
}
pause_items() # <regex> [regex 2]
{
	local m items
	m=$(mark "$CL")
	pause_open "$1"
	items=$(tail -c +$((m + 1)) "$CL" | grep -a "pause: the items" | tail -1)
	[ -z "${2:-}" ] || ! echo "$items" | grep -qE "$2" ||
		fail "the pause menu with \"$2\": $items ($CL)"
	step 10 "pause: the menu closed" "frames 3" 'click Button "Continue"'
}
near() { awk -v a="$1" -v b="$2" -v e="$3" 'BEGIN { exit !((a - b) ^ 2 <= e * e) }'; }
# (the game's clock as the wall's: the race's countdown, its clock and its
# timers are the game's seconds, the cars' steps the wall's)
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
	--sim-rate 1 || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
grep -aq "workbench: the template in .*brimstone_speedway" "$SL" && fail "the template refused ($SL)"
client() # <name>: its commands from the fifo $t/<name>.cmd, its log $t/<name>.log
{
	mkfifo "$t/$1.cmd"
	sleep 900 > "$t/$1.cmd" &
	CHECK_PIDS+=($!)
	DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 SDL_AUDIODRIVER=dummy BUILDAT_JOIN_NAME=kit$1 \
		timeout 600 bin/buildat -C "$t/client_cache_$1" -D "$t/cu_$1" \
		-s localhost:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c - \
		< "$t/$1.cmd" > "$t/$1.log" 2>&1 &
	CHECK_PIDS+=($!)
}
BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 \
	BUILDAT_JOIN_ADMIN="setting open_registration on" client boss
BOSS=$!
exec 3> "$t/boss.cmd"
as boss
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don*"'
# 0. New from the template, the edits, played: the lobby
await "$CL" 0 30 "world_menu: the list shown"
step 10 "world_menu: the name screen shown" "frames 3" 'click Button "New game..."'
cmd "frames 3" 'click DropDownList "▼"' "delay 300" "frames 3"
step 10 "world_menu: template picked" 'click Text "Brimstone Speedway"'
step 120 "kit editor: edit mode on" "frames 3" 'click Button "Create"'
for re in "The template's type local/brim_car \([0-9]+ bytes\)" "The template's type local/brim_race " \
		"The template's type local/brim_mine " "The template's type local/brim_weapons "; do
	grep -aqE "$re" "$SL" || fail "no \"$re\" in $SL"
done
n=0
# (time_out 90: kitbob, wrecked and slow, finishes some 43 s after kitboss,
# and a loaded box once made it 46, over the default 45's "out of time")
for e in "$RACE laps 1" "$WEAPONS mine_damage 30" "$RACE time_out 90" "$CRATE value \"mines\"" "$TRIAL trial_laps 1"; do
	set -- $e
	n=$((n + 1))
	step 10 "entities, $n to undo" "event kit_edit {\"op\": \"set\", \"id\": $1, \"comp\": 0, \"param\": \"$2\", \"value\": $3}"
done
# [KIT_STILL_LOOKS] Idle frames in the editor read no still look (every
# look each frame there once: 25 ms of the editor's 150 natively, more on
# a phone); counts, as the machines' ms differ. (The first ask resets them)
cmd "frames 30"
step 10 "kit: looks:" "event kit_looks"
step 30 "kit: looks:" "frames 30" "event kit_looks"
python3 -I - "$(grep -aoP 'kit: looks: .*' "$CL" | tail -1)" <<'PY' || fail "the editor's idle frames' looks ($CL)"
import re, sys
f, read, looks = re.search(r"(\d+) frames, ([0-9.]+) read a frame of ([0-9.]+)", sys.argv[1]).groups()
assert int(f) >= 20 and float(looks) >= 100 and float(read) <= 0.05 * float(looks), sys.argv[1]
print("ok: the editor's idle frames read %s of %s looks a frame" % (read, looks))
PY
step 10 "kit editor: edit mode off" "frames 3" "keypress F6"
await "$CL" 0 10 "kit: controls: camera top_down, pointer [a-z]+, movement local/brim_car, plane y 1"
await "$CL" 0 10 "brim_car: the draw hook draws a car"
await "$CL" 0 10 "kit: ui full screen [0-9]+ up"
await "$CL" 0 10 'kit: ui [0-9]+ list .* shown, layer [0-9]+: "Pick your poison \| Race: The Bone Yard, by buildat \| Time trial: The Bone Yard, by buildat"'
cmd "frames 10" "screenshot $t/lobby.png"
await "$CL" 0 5 'kit: music [0-9]+ "Yard Vamp" from '
step 10 "kit: sound on" "frames 3" 'click Button "Sound off"'
cmd "frames 5" "screenshot $t/lobby_sound.png"
step 10 "kit: sound muted" "frames 3" 'click Button "Sound on"'
echo "ok: the lobby's mute button: unmuted, its text Sound on, muted again"
pause_items "Continue" "Retry|To lobby"
m=$(mark "$SL")
mc=$(mark "$CL")
step 10 "kit: ui full screen none" "frames 3" 'click Button "Race: The*"'
await "$SL" "$m" 5 "local/brim_race $RACE: kitboss is on the grid, slot 1"
await "$CL" 0 10 '"On the grid: 1 car. Start when ready."'
# (4z37i) the lobby's song stopped as the run started, no race song yet
await "$CL" "$mc" 5 'kit: music [0-9]+ stopped'
pause_items "Retry, To lobby"
echo "ok: a project from it: the top-down camera, the car's movement and hook; the lobby's tracks; Race: kitboss on the grid"
BUILDAT_JOIN_CREATE=1 client bob
BOB=$!
exec 4> "$t/bob.cmd"
as bob
await "$CL" 0 120 "Joined as kitbob"
await "$CL" 0 60 "kit: ui full screen [0-9]+ up"
# [KIT_MUSIC_LOAD_HOLD] no music while his scene loaded (the generator's
# track): none played before the load's end (a song come then held)
await "$CL" 0 30 'kit: music: the scene loaded'
held_first "$CL" 0 || fail "kitbob's music played while his scene loaded ($CL)"
echo "ok: kitbob's music held while his scene loaded: $(grep -aoE 'kit: music: the scene loaded.*' "$CL" | head -1)"
m=$(mark "$SL")
mbr=$(mark "$CL")
step 10 "kit: ui full screen none" "frames 3" 'click Button "Race: The*"'
await "$SL" "$m" 5 "local/brim_race $RACE: kitbob is on the grid, slot 2"
cmd "frames 20" "screenshot $t/grid.png"
echo "ok: kitbob joined the grid, slot 2"
pause_items "To lobby" "Retry"
as boss
pause_items "To lobby" "Retry"
as bob
echo "ok: the pause menu: Retry and To lobby alone on the grid, To lobby alone with two, neither in the lobby"

# 1. The start: the countdown, both go at once
as boss
m=$(mark "$SL")
mb=$(mark "$t/bob.log")
mo=$(mark "$CL")
cmd "frames 3" 'click Button "Start the race"'
await "$SL" "$m" 5 "local/brim_race $RACE: kitboss starts the race: 2 cars"
await "$CL" "$mo" 10 '"GO! Eat dirt, scrap heaps!"'
await "$t/bob.log" "$mb" 2 '"GO! Eat dirt, scrap heaps!"'
echo "ok: the countdown, GO on both screens"
# [MUSIC_SYNTH] (4z37i) no song on the grid or in the countdown; the race's
# from GO, on both at the same place on its timeline
await "$t/boss.log" "$mo" 5 'kit: music [0-9]+ "Scrap Heat" from '
await "$t/bob.log" "$mb" 5 'kit: music [0-9]+ "Scrap Heat" from '
why=$(quiet "$t/boss.log" "$mc" '"Scrap Heat" from') || fail "kitboss's music before GO: $why ($t/boss.log)"
why=$(quiet "$t/bob.log" "$mbr" '"Scrap Heat" from') || fail "kitbob's music before GO: $why ($t/bob.log)"
# (the countdown 3: GO some 4 s after "Engines hot!")
for lo in "boss $mo" "bob $mb"; do
	set -- $lo
	r=$(song_at_go "$t/$1.log" "$2" "Engines hot" 3) || fail "the race's song not from GO: $r ($t/$1.log)"
	echo "ok: kit$1's race song $r"
done
python3 -I - "$t/boss.log" "$t/bob.log" <<'PY' || fail "kitbob's race song not where kitboss's is ($t/boss.log, $t/bob.log)"
import re, sys
def start(path):
    l = [x for x in open(path, errors="replace") if '"Scrap Heat" from' in x][0]
    h, m, s = re.search(r"(\d+):(\d+):([\d.]+) ", l).groups()
    return int(h) * 3600 + int(m) * 60 + float(s), float(re.search(r"from ([\d.]+) s", l).group(1))
(ta, a), (tb, b) = start(sys.argv[1]), start(sys.argv[2])
assert a < 1.5 and abs((b - a) - (tb - ta)) < 0.3, (ta, a, tb, b)
print("ok: the music: none before GO; the race's song from GO at %.2f s on kitboss's, %.2f s on kitbob's %.2f s later" % (a, b, tb - ta))
PY
mgo=$(mark "$CL")
# The fire key's mouse button (the action's mouse = "left", [KIT_SMALL_PIECES]:
# Kit's input.lua, no client part of the race's): a press of the action
m=$(mark "$SL")
step 5 "kit: action fire pressed" "mouse_down left" "frames 3" "mouse_up left"
await "$SL" "$m" 5 "local/brim_weapons $WEAPONS: kitboss presses fire"
echo "ok: the left mouse button presses the weapons' fire"

# 2. (8) kitbob at kitboss's car standing on the grid: pushed by the server
body
x0=$bx z0=$bz c0=$bc
as bob
body
# (from his slot through the middle of kitboss's car, on: head-on into its
# back: 7-11 m. Under 0.5 m was kitbob's car stopping dead on it, the
# knock traded again each step of his batch before kitboss's step took it)
TARGET=$(awk -v x="$bx" -v z="$bz" -v X="$x0" -v Z="$z0" 'BEGIN { d = sqrt((X - x) ^ 2 + (Z - z) ^ 2)
	printf "%.2f,%.2f", X + (X - x) / d * 60, Z + (Z - z) / d * 60 }') drive bob 2 "NEVER"
step 10 "Wrote screenshot $t/push.png" "frames 10" "screenshot $t/push.png"
as boss
body
python3 -I - "$x0" "$z0" "$bx" "$bz" "$c0" "$bc" <<'PY' || fail "kitboss's car not pushed: $x0,$z0 to $bx,$bz ($CL, $t/drive_bob.log)"
import sys
x0, z0, x1, z1, c0, c1 = map(float, sys.argv[1:])
d = ((x1 - x0) ** 2 + (z1 - z0) ** 2) ** 0.5
assert d > 1, d
print("ok: kitbob drove into kitboss's standing car: pushed %.1f m (the server's steps, his client corrected %d times)" % (d, c1 - c0))
PY

# 2b. [KIT_RACE_PIECES] Each wreck its own wait (c:respawn_waiting(by)): on
# the grid, kitbob wrecked (rams: the weapons' input, the builder's Try as
# him on himself, 6 of his 20 hit points each, one in 0.5 s at most),
# kitboss a second later (his first three rams beside kitbob's); kitbob
# back alone 2 s after his wreck (no checkpoint passed yet: at his grid
# slot), kitboss still waiting then, back 2 s after his own
BOSS_ID=$(grep -aoP 'kit: this player is entity \K[0-9]+' "$t/boss.log" | tail -1)
BOB_ID=$(grep -aoP 'kit: this player is entity \K[0-9]+' "$t/bob.log" | tail -1)
ram() # <name> <entity id>
{
	cmd "event kit_edit {\"op\": \"try\", \"id\": $WEAPONS, \"input\": \"ram\", \"value\": \"player:$2\", \"as\": \"$1\"}"
}
as boss
# (a Try is the tools': on for it, nothing of the play reset)
step 10 "kit editor: edit mode on" "frames 3" "keypress F6"
m=$(mark "$SL")
for i in 1 2 3; do
	ram kitbob "$BOB_ID"
	ram kitboss "$BOSS_ID"
	cmd "delay 700"
done
ram kitbob "$BOB_ID"
await "$SL" "$m" 5 "local/brim_race $RACE: kitbob wrecked by ram"
cmd "delay 1000"
ram kitboss "$BOSS_ID"
await "$SL" "$m" 5 "local/brim_race $RACE: kitboss wrecked by ram"
await "$SL" "$m" 5 "local/brim_race $RACE: kitboss back on the road at checkpoint 0"
step 10 "kit editor: edit mode off" "frames 3" "keypress F6"
python3 -I - "$SL" "$m" "$RACE" "$BOB_ID" "$BOSS_ID" <<'PY' || fail "the wrecks' waits ($SL)"
import re, sys
L = open(sys.argv[1], "rb").read()[int(sys.argv[2]):].decode(errors="replace").splitlines()
race, bob, boss = sys.argv[3:6]
def at(text):
    l = next(l for l in L if text in l)
    h, m, s = re.search(r"(\d+):(\d+):([\d.]+) ", l).groups()
    return int(h) * 3600 + int(m) * 60 + float(s)
w = {n: at("local/brim_race %s: %s wrecked by ram" % (race, n)) for n in ("kitbob", "kitboss")}
b = {n: at("local/brim_race %s: %s back on the road at checkpoint 0" % (race, n)) for n in ("kitbob", "kitboss")}
k = {i: at("respawns waiting player %s: back" % i) for i in (bob, boss)}
assert w["kitbob"] + 0.5 < w["kitboss"] < b["kitbob"] < b["kitboss"], (w, b)
for n in w:
    assert 1.8 < b[n] - w[n] < 3.5, (n, w, b)
assert k[bob] <= b["kitbob"] + 0.2 and k[boss] > b["kitbob"], (k, b)
print("ok: each wreck its own wait: kitbob back %.1f s after his, kitboss (wrecked %.1f s after him) %.1f s after his own" %
      (b["kitbob"] - w["kitbob"], w["kitboss"] - w["kitbob"], b["kitboss"] - w["kitboss"]))
PY

# 3. The race: kitboss round, the mines dropped; kitbob after him onto one
as boss
m=$(mark "$SL")
# (the drift: the handbrake held into the bend after checkpoint 1)
FIRE_ON="Mines x" FIRE_AT=-20,58 DRIFT=88,0 DRIFT_S=0.4 DRIFT_SHOT=$t/drift.png \
	drive boss 120 'panel .* shown, layer [0-9]+: "The flag is down' &
DB=$!
await "$SL" "$m" 40 "local/brim_race $RACE: kitboss passed checkpoint 1 of 3"
as bob
AIM_FILE=$t/mine_at drive bob 130 'panel .* shown, layer [0-9]+: "The flag is down' &
DO=$!
as boss
await "$SL" "$m" 60 "local/brim_weapons $WEAPONS: kitboss drops a mine"
# (kitbob's driver aims at its zone's middle: a lap's line is a metre or two
# off another's. The zone is 2x2 cells from the place's, cells round whole
# numbers (as kit/checkpoint's middle() has an unturned one): the middle is
# the place floored plus a half)
tail -c +$((m + 1)) "$SL" | grep -aoP 'kitboss drops a mine [0-9]+ at \K-?[0-9.]+ -?[0-9.]+' | head -1 |
	awk '{ printf "%.2f,%.2f", int($1 + 1000) - 999.5, int($2 + 1000) - 999.5 }' > "$t/mine_at.tmp" &&
	mv "$t/mine_at.tmp" "$t/mine_at"
await "$SL" "$m" 40 "local/brim_weapons $WEAPONS: kitbob hits a mine"
await "$SL" "$m" 2 "local/brim_race $RACE: kitbob wrecked by mine"
printf "%s\n" "frames 5" "screenshot $t/wreck.png" >&4 # (kitbob's view)
await "$SL" "$m" 2 "Entity $RACE made a copy of entity:[0-9]+"
await "$SL" "$m" 5 "local/brim_race $RACE: kitbob back on the road at checkpoint 2"
# [KIT_RACE_PIECES] put there by checkpoint 2 (his last: kit/checkpoint's
# respawn), kitboss driving on meanwhile (not put anywhere)
await "$SL" "$m" 2 "kit/checkpoint [0-9]+: kitbob back at 2"
! tail -c +$((m + 1)) "$SL" | grep -aqE "local/brim_race $RACE: kitboss (wrecked|back on the road)" ||
	fail "kitboss wrecked or put back in kitbob's wreck ($SL)"
wait $DB || fail "kitboss's driver: $(tail -2 "$t/drive_boss.log")"
cp "$t/drive_boss.log" "$t/drive_boss_race.log" # (the trial's drive writes over it)
# The drift: within 3 s of the handbrake, turned over 60 degrees (a 90 degree
# bend at 14 m/s; by 1.7 s some 59 to 137, 2026-11-19); then, before 4 s,
# straight again (under 8 degrees off) and going, out of the bend (yaw 0,
# north to 95,55); never spun
# (the velocity under 80 degrees off the heading while moving). How far it
# slides is util/kit_racer_sim_check.lua's: here the driver's pull and the
# server's batching put it either side of any bar (8 to 65 degrees, 2026-11-19)
python3 -I - "$t/drive_boss.log" <<'PY' || fail "no handbrake turn ($t/drive_boss.log)"
import re, sys
s = open(sys.argv[1]).read()
t0 = float(re.search(r"drift from ([0-9.]+)", s)[1])
S = [tuple(map(float, m)) for m in re.findall(
    r"t ([0-9.]+) at \S+ v ([0-9.]+) yaw (-?[0-9.]+) vel (-?[0-9.]+)", s)]
def off(a, b):
    return abs((a - b + 540) % 360 - 180)
W = [x for x in S if t0 <= x[0] < t0 + 3]
best = (max(off(x[2], W[0][2]) for x in W), max(off(x[3], x[2]) for x in W))
assert best[0] > 60, "no fast turn: %r" % W
most = max(off(x[3], x[2]) for x in S if t0 <= x[0] < t0 + 4 and x[1] > 1)
assert most < 80, "spun: the velocity %.0f deg off the heading: %r" % (most, [x for x in S if t0 <= x[0] < t0 + 4])
back = [x for x in S if t0 + 0.7 < x[0] < t0 + 4 and off(x[3], x[2]) < 8 and x[1] > 3
        and off(x[2], 0) < 60]
assert back, "never straight again out of the bend: %r" % [x for x in S if t0 <= x[0] < t0 + 4]
print("ok: a handbrake drift: turned %.0f deg with the velocity up to %.0f deg off the heading; straight again at %.1f s" %
      (best[0], best[1], back[0][0] - t0))
PY
await "$SL" "$m" 5 "local/brim_race $RACE: kitboss finished 1st"
as bob
wait $DO || fail "kitbob's driver: $(tail -2 "$t/drive_bob.log")"
await "$SL" "$m" 5 "local/brim_race $RACE: kitbob finished 2nd"
await "$SL" "$m" 2 "local/brim_race $RACE: the race is over: everyone finished"
await "$t/bob.log" 0 5 'shown, layer [0-9]+: "You: 2nd \| 1st  kitboss  [0-9.:]+ \| 2nd  kitbob '
as boss
await "$CL" 0 5 'shown, layer [0-9]+: "You: 1st \| 1st  kitboss  [0-9.:]+ \| 2nd  kitbob '
step 10 "Wrote screenshot $t/result.png" "frames 10" "screenshot $t/result.png"
# [MUSIC_SYNTH] (4z37i) none on the result card; the lobby's song once its
# Lobby is pressed
why=$(quiet "$CL" "$mgo" "Wrote screenshot $t/result.png") || fail "music on kitboss's result card: $why ($CL)"
echo "ok: the race: kitboss's mine, kitbob's wreck and his respawn at checkpoint 2; kitboss 1st, kitbob 2nd; no music on the result card"

# 4. The time trial: no lap over the line with no checkpoint, then one
m=$(mark "$SL")
mh=$(mark "$CL")
step 10 "kit: ui full screen [0-9]+ up" "frames 3" 'click Button "Lobby"'
await "$CL" "$mh" 5 'kit: music [0-9]+ "Yard Vamp" from '
echo "ok: the music: the lobby's song after the result card's Lobby"
mh=$(mark "$CL")
step 10 "kit: ui full screen none" "frames 3" 'click Button "Time trial: The*"'
await "$SL" "$m" 10 "local/brim_race $TRIAL: kitboss starts a time trial"
# [KIT_MUSIC_LOAD_HOLD] the trial's scene entered: its music held, then on
await "$CL" "$mh" 30 'kit: music: the scene loaded'
held_first "$CL" "$mh" || fail "the trial's music played while its scene loaded ($CL)"
echo "ok: the trial's music held while its scene loaded: $(tail -c +$((mh + 1)) "$CL" | grep -aoE 'kit: music: the scene loaded.*' | head -1)"
# (4z37h) Retry: the trial from its start again
m=$(mark "$SL")
pause_open "Retry, To lobby"
# (the first start's GO may come by now, and be drawn again: the second's
# after its countdown's 3)
mc=$(mark "$CL")
mr=$mc
cmd "frames 3" 'click Button "Retry"'
await "$SL" "$m" 10 "local/brim_race $TRIAL: kitboss starts a time trial"
await "$CL" "$mc" 10 'text .*: "3"'
mc=$(mark "$CL")
echo "ok: the pause menu's Retry in the trial: started again"
await "$CL" "$mc" 10 'text .*: "GO!"'
# [MUSIC_SYNTH] (4z37i) none in the Retry's countdown, the race's song from
# its GO (its countdown 3 s)
await "$CL" "$mc" 5 'kit: music [0-9]+ "Scrap Heat" from '
why=$(quiet "$CL" "$mc" '"Scrap Heat" from' 1) || fail "music in the trial's countdown: $why ($CL)"
r=$(song_at_go "$CL" "$mr" 'text .*: "3"' 2) || fail "the trial's song not from its GO: $r ($CL)"
echo "ok: the music: none in the trial's countdown, the race's song from its GO: $r"
mc=$(mark "$CL")
step 5 "kit: body replayed" "event kit_looks" "event kit_body"
r0=$(grep -aoP 'kit: body replayed \K[0-9]+ of [0-9]+' "$CL" | tail -1)
SHOTS="40,0,$t/track.png" drive boss 120 'panel .* shown, layer [0-9]+: "The flag is down'
# The lap's frames' cost, in counts (the check machines' ms differ): the
# track's still looks not read each frame ([KIT_STILL_LOOKS], some 250
# read each frame were 18 ms of a frame) and the body packets' steps not
# taken again where the server's state is the one predicted
# ([KIT_SAME_STATE])
step 5 "kit: body replayed" "event kit_looks" "event kit_body"
python3 -I - "$r0" "$(grep -aoP 'kit: body replayed \K[0-9]+ of [0-9]+' "$CL" | tail -1)" \
		"$(grep -aoP 'kit: looks: .*' "$CL" | tail -1)" <<'PY' || fail "the lap's frames' cost ($CL)"
import re, sys
(r0, a0), (r1, a1) = [map(int, s.split(" of ")) for s in sys.argv[1:3]]
f, read, looks, ms = re.search(r"(\d+) frames, ([0-9.]+) read a frame of ([0-9.]+), ([0-9.]+) ms", sys.argv[3]).groups()
assert float(read) < 0.3 * float(looks), sys.argv[3]
assert r1 - r0 <= (a1 - a0) / 10 + 3, (r1 - r0, a1 - a0)
print("ok: the lap's frames read %s of %s looks (Kit's pass %s ms a frame); %d of %d body packets replayed" %
      (read, looks, ms, r1 - r0, a1 - a0))
PY
python3 -I - "$SL" "$m" "$TRIAL" <<'PY' || fail "the trial's lap ($SL)"
import re, sys
s = open(sys.argv[1], "rb").read()[int(sys.argv[2]):].decode(errors="replace")
race = "local/brim_race %s: kitboss " % sys.argv[3]
order = [l.split(race, 1)[1] for l in s.splitlines() if race in l]
lap = [i for i, l in enumerate(order) if l.startswith("lap 1 in")]
cp = [i for i, l in enumerate(order) if l.startswith("passed checkpoint")]
assert len(lap) == 1 and len(cp) == 3 and max(cp) < lap[0], order
assert any(l.startswith("finished the trial in") for l in order), order
print("ok: the trial: %s" % "; ".join(order[1:]))
PY
# (in its first 5 s: the samples' count in that time is the client's frame
# rate's)
awk -v x=$LINE_X '$1 == "t" && $2 < 5 && $3 == "at" { split($4, p, ","); if (p[1] > x + 2) f = 1 }
	END { exit !f }' "$t/drive_boss.log" ||
	fail "the car never crossed the line at the start ($t/drive_boss.log)"
# The top speed approached slowly: off the line on full throttle (the
# template's top 28 m/s on dirt), at 2 s well on, at 6 s faster, both under
python3 -I - "$t/drive_boss.log" <<'PY' || fail "the top speed's approach ($t/drive_boss.log)"
import re, sys
S = [tuple(map(float, m)) for m in re.findall(r"t ([0-9.]+) at \S+ v ([0-9.]+)", open(sys.argv[1]).read())]
v2 = [v for t, v in S if t >= 2][0]
v6 = [v for t, v in S if t >= 6][0]
assert 5 < v2 < v6 < 27, (v2, v6)
print("ok: off the line %.1f m/s at 2 s, %.1f at 6 s (the top 28)" % (v2, v6))
PY
# (up to the lap: the finish takes the car out of play, a step its client
# had already taken in play: a correction there is the run's end)
python3 -I - "$SL" "$m" "$CL" "$mc" "$TRIAL" <<'PY' || fail "corrections on the trial's lap ($CL)"
import sys
def lines(path, at):
    return open(path, "rb").read()[int(at):].decode(errors="replace").splitlines()
lap = [l.split()[2] for l in lines(sys.argv[1], sys.argv[2])
       if "local/brim_race %s: kitboss lap 1 in" % sys.argv[5] in l][0]
n = [l for l in lines(sys.argv[3], sys.argv[4]) if "kit: the body corrected by" in l and l.split()[2] < lap]
assert not n, n
PY
step 10 "Wrote screenshot $t/trial.png" "frames 10" "screenshot $t/trial.png"
why=$(quiet "$CL" "$mc" "Wrote screenshot $t/trial.png") || fail "music on the trial's result card: $why ($CL)"
echo "ok: the trial: over the line at the start no lap, then checkpoints, the lap, the result; no correction"

# 5. The effects (brim_car.client.lua's through kit.effect and kit.mark,
# each kind's first made logged; Kit's counts by event kit_effects)
for k in smoke dust mark; do
	grep -aq "brim_car: effect $k" "$CL" || fail "no $k drawn ($CL)"
done
step 5 "kit: effects: " "event kit_effects"
fx=$(grep -aoP 'kit: effects: .*' "$CL" | tail -1)
python3 -I - "$fx" <<'PY' || fail "the effects' counts: $fx ($CL)"
import re, sys
m = re.search(r"client parts made (\d+) particles, (\d+) bursts dropped; (\d+) marks kept of (\d+) made", sys.argv[1])
made, dropped, kept, marks = map(int, m.groups())
assert made > 100 and marks > 20 and kept > 0, (made, marks, kept)
print("ok: the effects: %d particles, %d bursts dropped, %d marks (%d kept)" % (made, dropped, marks, kept))
PY
echo "ok: the effects' kinds: $(grep -aoP 'brim_car: effect \K[a-z]+' "$CL" | sort -u | tr '\n' ' ')"
# (4z37h) To lobby in a trial: the lobby, the items gone
step 10 "kit: ui full screen [0-9]+ up" "frames 3" 'click Button "Lobby"'
m=$(mark "$SL")
step 10 "kit: ui full screen none" "frames 3" 'click Button "Time trial: The*"'
await "$SL" "$m" 10 "local/brim_race $TRIAL: kitboss starts a time trial"
# [KIT_RACE_PIECES] A checkpoint out of order does not count: kitboss put
# (walk_here) into checkpoint 2 first (his last none: the run's start reset
# it, his earlier trial's 3 gone): not passed; then 1: passed; 3: not; 2:
# passed. The trial's run told 1 and 2 alone
step 10 "kit editor: edit mode on" "frames 3" "keypress F6"
for e in "71.5 54.5 kitboss passed 2 out of order: the last 0" "61.5 -0.5 kitboss passed 1$" \
		"-100.5 -39.5 kitboss passed 3 out of order: the last 1" "71.5 54.5 kitboss passed 2$"; do
	set -- $e
	x=$1 z=$2
	shift 2
	m=$(mark "$SL")
	cmd "event kit_edit {\"op\": \"walk_here\", \"pos\": [$x, 0.6, $z]}"
	await "$SL" "$m" 5 "kit/checkpoint [0-9]+: $*"
done
step 10 "kit editor: edit mode off" "frames 3" "keypress F6"
python3 -I - "$SL" "$m" "$TRIAL" <<'PY' || fail "the trial's checkpoints out of order ($SL)"
import sys
s = open(sys.argv[1], "rb").read().decode(errors="replace")
s = s[s.rindex("local/brim_race %s: kitboss starts a time trial" % sys.argv[3]):]
got = [l.split("kitboss ", 1)[1] for l in s.splitlines()
       if "local/brim_race %s: kitboss passed checkpoint" % sys.argv[3] in l]
assert got == ["passed checkpoint 1 of 3", "passed checkpoint 2 of 3"], got
print("ok: checkpoints out of order not counted: 2, then 1, 3, 2 passed: the run told %s" % ", ".join(got))
PY
pause_open "Retry, To lobby"
step 10 "kit: ui full screen [0-9]+ up" "frames 3" 'click Button "To lobby"'
pause_items "Continue" "Retry|To lobby"
echo "ok: the pause menu's To lobby in the trial: the lobby, Retry and To lobby gone"
# [MUSIC_SYNTH] the round stopped: no music
mc=$(mark "$CL")
step 10 "kit: music [0-9]+ stopped" 'event kit_edit {"op": "stop"}'
echo "ok: the music: the lobby's, none in a countdown, the race's from GO, none on a result, the lobby's after it, none once stopped"
# (4z37h) The Bone Yard's generator never run: its output is the
# composition's (a join, a race's start, a trial's take it as it is)
! grep -aE "the loop [0-9]+ m, [0-9]+ corners" "$SL" ||
	fail "the Bone Yard's generator ran in play ($SL)"
echo "ok: the joins and the runs' starts did not run the Bone Yard's generator"

# 6. [KIT_CHASE_HEADING] The chase camera by kit/controls' params alone (camera
# chase, chase_follow 0.3): a trial's start through the U of corners 2 and 3
# (east, then west at z -34), a screenshot on each straight; the camera's yaw
# following the car's drawn one (turned with it, never far behind, on it
# once straight), a right drag not turning it
mc=$(mark "$CL")
step 10 "kit editor: edit mode on" "frames 3" "keypress F6"
# [KIT_RACE_PIECES] (for a look: the checkpoints in the editor, checkpoint 1
# selected, its zone across the road; checkpoint.png)
cmd "event kit_plan 61.5 -0.5 40 5" "event kit_select $CP1"
step 10 "Wrote screenshot $t/checkpoint.png" "frames 20" "screenshot $t/checkpoint.png"
for e in 'camera "chase"' 'chase_follow 0.3'; do
	set -- $e
	step 10 "entities, [0-9]+ to undo" "event kit_edit {\"op\": \"set\", \"id\": $CONTROLS, \"comp\": 0, \"param\": \"$1\", \"value\": $2}"
done
step 10 "the server is Running" 'event kit_edit {"op": "play"}'
step 10 "kit editor: edit mode off" "frames 3" "keypress F6"
await "$CL" "$mc" 10 "kit: controls: camera chase, pointer cursor, movement local/brim_car"
m=$(mark "$SL")
step 10 "kit: ui full screen none" "frames 3" 'click Button "Time trial: The*"'
await "$SL" "$m" 10 "local/brim_race $TRIAL: kitboss starts a time trial"
mc=$(mark "$CL")
SHOTS="30,-58,$t/chase_east.png 35,-34,$t/chase_west.png" \
	drive boss 30 'kit: body at (1[5-9]|2[0-9])\.[0-9]+,-?[0-9.]+,-3[0-9]\.'
mm=$(mark "$CL")
step 5 "kit: chase yaw" "frames 3" "event kit_body"
cmd "mouse_pos 500 350" "mouse_down right"
for i in 1 2 3 4 5; do
	cmd "mouse_move 80 0" "frames 2"
done
cmd "mouse_up right"
step 5 "kit: chase yaw" "frames 3" "event kit_body"
python3 -I - "$CL" "$mc" "$mm" <<'PY' || fail "the chase camera's yaw ($CL)"
import re, sys
s = open(sys.argv[1], "rb").read().decode(errors="replace")
def yaws(a, b=None):
    return [(float(m[1]), float(m[2])) for m in re.finditer(
        r"kit: chase yaw (-?[0-9.]+), the body's (-?[0-9.]+)", s[int(a):int(b) if b else None])]
def off(a, b):
    return abs((a - b + 540) % 360 - 180)
D, M = yaws(sys.argv[2], sys.argv[3]), yaws(sys.argv[3])
assert len(D) > 20 and len(M) == 2, (len(D), M)
# (east first, west last: turned half a turn with the car; behind it at most
# its turn rate times the lag and a sample's worth, 45 degrees)
assert off(D[0][1], 90) < 20 and off(D[-1][1], 270) < 20, (D[0], D[-1])
assert off(D[-1][0], 270) < 20, D[-1]
most = max(off(c, b) for c, b in D)
assert most < 45, "the camera %.0f degrees off the car: %r" % (most, D)
assert off(D[-1][0], D[-1][1]) < 4, D[-1]
# (the right drag, 40 degrees' worth in mouse look: the camera turned only
# as it follows the car -- from where it was towards the car's yaw after,
# never past it; the car may still be turning as it coasts, and the camera
# still closing on it, so neither is the drag's)
def signed(a, b):
    return (a - b + 540) % 360 - 180
to_car, turned = signed(M[1][1], M[0][0]), signed(M[1][0], M[0][0])
lo, hi = min(0, to_car) - 3, max(0, to_car) + 3
assert off(M[0][0], M[0][1]) < 10 and lo <= turned <= hi, M
drag = max(lo - turned, turned - hi, 0) + 0.0
print("ok: the chase camera followed the car from %.0f to %.0f degrees, at most %.0f off, %.1f once straight; a right drag turned it %.1f past its following" %
      (D[0][0], D[-1][0], most, off(D[-1][0], D[-1][1]), drag))
PY
echo "ok: Brimstone with camera chase and chase_follow 0.3: $t/chase_east.png, $t/chase_west.png"
cmd "quit"
as bob
cmd "quit"
echo "PASS: Brimstone Speedway from its template: the lobby, the grid's Start, both cars off at once, a standing car pushed by another (the server's steps), each wreck its own wait, kitboss's mine and kitbob's wreck and respawn at the checkpoint, checkpoints out of order not counted, the places by who finished first, a handbrake drift, a trial's lap only over every checkpoint with no correction, the top speed approached slowly, the car's smoke, dust and marks, a chase camera behind the car by two params; screenshots $t/lobby.png $t/grid.png $t/push.png $t/drift.png $t/wreck.png $t/result.png $t/track.png $t/trial.png $t/chase_east.png $t/chase_west.png $t/checkpoint.png"
# vim: set noet ts=4 sw=4:
