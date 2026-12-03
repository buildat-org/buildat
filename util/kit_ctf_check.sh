#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~3 min, more with a cold module cache (2026-11-07)
# covers: builtin/kit/kit.cpp builtin/kit/kit_symmetry_copies.h builtin/kit/kit_entity_json.h builtin/kit/kit_packages.h builtin/kit/kit_origins.h builtin/kit/kit_play.cpp builtin/kit/kit_play_grants.h builtin/kit/kit_play_bots.h builtin/kit/kit_play_acts.h builtin/kit/kit_play_ranged.h builtin/kit/api.h builtin/kit/types/effect.lua builtin/kit/client_lua/effects.lua builtin/kit/types/flag.lua builtin/kit/types/explosive.lua builtin/kit/types/placer.lua builtin/kit/types/part.lua builtin/kit/types/hut.prefab.json builtin/kit/types/bomb_look.prefab.json builtin/kit/sounds.json builtin/kit/types/arena.lua builtin/kit/types/region.lua builtin/kit/client_lua/hands.lua builtin/kit/symmetry.h builtin/kit/types/symmetry.lua apps/workbench/**
# [KIT_CTF] Capture the flag composed on a fresh Workbench save with the
# editor's ops alone (kitboss, the admin, Stopped), then played by three
# clients. The composition (compose() below; the game's numbers in
# game_values, the check's shorter ones over them):
#   the lobby (scene "world"): a flat World, kit/game_rules (inventory
#     building, hand_level 0, on_death keep, respawn on_signal), a
#     spawner of players, a kit/arena off it (maps "map", time_up "most");
#     the items kitboss/knife (kit/sword: damage 1000, reach 3, cooldown
#     5, no knockback) and kitboss/bomb (use "use", the look kit/bomb_look)
#   the map (scene "map"): a flat 96x96 grassland World (grass 1, dirt 1,
#     stone: soil_depth 1), huts (kit/hut), a kit/symmetry (halves
#     mirrored, +x authored) with team Red (+x), its zone (a region under
#     it) and its pickaxe spawner under it: Blue (-x) its copies, the
#     team's name and colour overrides; outside it a map-wide region allowing dig and place, a
#     prep region over the map (enter none) a prep kit/timer disables, the
#     flag (kit/flag, a pole kit/part under it) at the middle in a
#     protected column region to the bottom, its timer, scoring bar,
#     immunity and holder texts, the arena's status in a text, a starting
#     kit of 10 kit/planks, a kit/placer of kitboss/bomb copies (a saved
#     prefab of a kit/explosive), spawners of bomb and knife pickups (saved prefabs of kit/pickup)
# Played (the check's own type workbench/warp: keys teleporting their
# presser to set places, as walking there would): kitboss (Red), kitbob
# (Blue), kitcat (Red) queue in that order;
#   1. prep: kitbob's warp out of his zone put back; the flag disabled
#   2. kitboss takes the flag at home by touch (x1.3 speed), the hint on
#      his screen alone; kitcat, his teammate, beside him past the
#      immunity takes nothing; kitbob does (immune 5 s after), places it
#      in Blue's zone by a right click: a point after the interval; his
#      click takes it back (the count starts over), placed again: the
#      next point a whole interval after (each placing a right click)
#   3. kitcat: stone by hand refused, with a pickaxe from the spawner dug,
#      kit/cobble dropped
#   4. kitboss with the knife kills kitbob carrying it: the flag home, he
#      respawns at once (waiting on the flag's home); killed again with
#      the flag home: back at once
#   5. kitcat takes it, places it by the bomb spawner, puts a bomb ahead:
#      it hisses, explodes, the flag falls into the hole; the return
#      timer sends it home
#   6. time up: Blue wins by the most points; all back in the lobby
#   7. a second round 0:0 at its time up runs on as overtime; kitboss
#      walks with the flag (a screenshot sequence), places it in Red's
#      zone: Red wins; all back in the lobby
#   8. multi-flag ([KIT_SYMMETRY]): the flag moved under the kit/symmetry
#      to Red's side, its copy on Blue's; kitboss alone takes the copy at
#      home and places it in Red's zone: a point, Red wins (score_to_win 1)
# Screenshots (look at them): kitboss's first person and kitcat's third
# person of the carried flag, a walking sequence, the bomb held and lying.
#   util/kit_ctf_check.sh
# **To play it** without building it by hand: KIT_CTF_SAVE=<dir> builds
# the game alone (its own values) into a new Workbench save and copies the
# project there; put it under your user/apps/workbench/saves/<name>
# (or give that directly) and open <name> in Workbench's Manage:
#   KIT_CTF_SAVE=user/apps/workbench/saves/ctf util/kit_ctf_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
export BUILDAT_WORKBENCH_PROJECT=world
here=$(cd "$(dirname "$0")/.." && pwd)
build_only=${KIT_CTF_SAVE:-}
if [ -n "$build_only" ]; then
	case "$build_only" in /*) ;; *) build_only=$PWD/$build_only ;; esac
	[ -e "$build_only" ] && { echo "$build_only exists"; exit 1; }
fi
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_ctf; t=$CHECK_TMP
# The game's own values, then the check's: shorter, three players
PREP=60 IMMUNITY=5 INTERVAL=10 RETURN=120 DURATION=600 EVERY=60 PLAYERS=2
COUNTDOWN=10 RESULTS=8
if [ -z "$build_only" ]; then
	PREP=6 INTERVAL=4 RETURN=30 DURATION=90 EVERY=3 PLAYERS=3 COUNTDOWN=3
	RESULTS=3
	# (in its app directory: the sandboxed server reads nothing else of
	# the run's)
	mkdir -p "$t/user/apps/workbench/check_types"
	# The check's warps (util/kit_ctf_warp.lua)
	cp "$here/util/kit_ctf_warp.lua" "$t/user/apps/workbench/check_types/warp.lua"
	# [KIT_MAP_ROTATION] A reads_teams type with kit/arena's next_map state
	# (the arena's own sets it from its maps: kit_arena_most_check.sh):
	# outside a round Kit gives it the teams of that scene
	cat > "$t/user/apps/workbench/check_types/teams_seen.lua" <<'EOF'
return {version = 1, reads_teams = true, state = {next_map = {default = "map"}},
	on_start = function(c)
		local n = {}
		for _, t in ipairs(c.teams or {}) do
			n[#n + 1] = tostring(t.params.name)
		end
		table.sort(n)
		c:log("teams seen:", table.concat(n, " "))
	end}
EOF
	export BUILDAT_WORKBENCH_TYPES=$t/user/apps/workbench/check_types
fi
cd "$here/Build"

start_server "$t/srv.log" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 4 --sim-rate 1 ||
	fail "the server did not come up ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
client() # <name>: its commands in $t/<name>.cmds; BUILDAT_JOIN_* its login
{
	run_client 120 "$t/$1.log" timeout 900 bin/buildat -C "$t/client_cache" \
		-D "$t/cu_$1" -s localhost:$SERVER_PORT -w 1024x700 -l 3 \
		-c @"$t/$1.cmds" ||
		fail "client $1 failed ($t/$1.log, $t/srv.log)"
}
want() # <log> <text>...
{
	local log=$1 w
	shift
	for w in "$@"; do
		grep -aqF -- "$w" "$log" || fail "no \"$w\" in $log"
	done
}
export BUILDAT_JOIN_PASSWORD=checkpass12
# An edit and the editor's state after it; one with no entity's id
ed() { printf 'event kit_edit %s\nwait_log 10000 kit editor: state:\n' "$1"; }
id=2
place() # <type> <x, y, z> [parent]: the next id
{
	id=$((id + 1))
	ed "{\"op\": \"place\", \"type\": \"$1\", \"pos\": [$2]${3:+, \"parent\": $3}}"
}
name_() # <name>: of the entity just placed, for reading the composition
{
	ed "{\"op\": \"rename\", \"id\": $id, \"name\": \"$1\"}"
}
set_() # <id> <param> <value>
{
	ed "{\"op\": \"set\", \"id\": $1, \"comp\": 0, \"param\": \"$2\", \"value\": $3}"
}
under() # <id> <parent>
{
	ed "{\"op\": \"parent\", \"id\": $1, \"parent\": $2}"
}
link() # <from> <output> <to> <input>
{
	ed "{\"op\": \"link\", \"id\": $1, \"comp\": 0, \"output\": \"$2\", \"to\": $3, \"input\": \"$4\"}"
}
text() # <x, y, z> <text> <anchor> <y, percent>: a kit/ui_text in shapes
{
	place kit/ui_text "$1"
	set_ $id style '"shapes"'
	set_ $id text "\"$2\""
	set_ $id anchor "\"$3\""
	set_ $id y "$4"
}
sidebar() # <x, y, z> <label> <max> <color>: a bar in the right-hand column
{
	place kit/ui_bar "$1"
	set_ $id style '"shapes"'
	set_ $id form '"bar"'
	under $id $SIDE
	set_ $id label "\"$2\""
	set_ $id min 0
	set_ $id max "$3"
	set_ $id start 0
	set_ $id color "\"$4\""
	set_ $id width 24
	set_ $id height 3
	set_ $id size 1.9
	set_ $id shown false
}
effect() # <x, y, z> <name> <parent or ""> <param>=<json>...: a kit/effect
{
	local at=$1 nm=$2 par=$3 a
	shift 3
	place kit/effect "$at" $par
	name_ "$nm"
	for a; do
		set_ $id "${a%%=*}" "${a#*=}"
	done
}
prefab_of() # <id> <name>: the entity saved as the builder's prefab, gone
{
	printf 'event kit_edit {"op": "save_prefab", "ids": [%s], "name": "%s"}\nsync 3000\n' "$1" "$2"
	ed "{\"op\": \"delete\", \"id\": $1}"
}
region() # <x, y, z> <size> <dig> <place> <enter> [parent]
{
	place kit/region "$1" "${6:-}"
	set_ $id size "[$2]"
	set_ $id dig "\"$3\""
	set_ $id place "\"$4\""
	set_ $id enter "\"$5\""
}
world() # <width>: the scene's World, flat grassland
{
	place kit/terrain '0, 1, 0'
	set_ $id surface '"voxels"'
	set_ $id generator '"flat"'
	set_ $id biome '"grassland"'
	set_ $id decorations false
	set_ $id border '"wall"'
	set_ $id width "$1"
	set_ $id depth "$1"
}
# The composition, by the editor's ops. Ids: 2 the lobby's scene, the rest
# as placed (the names below)
compose()
{
	cat <<'EOF'
wait_log_any 60000 Joined as kitboss
wait_log_any 30000 server window: the page ntfy
frames 3
click Button "Don't add"
wait_log_any 60000 player physics enabled
wait_log_any 10000 kit editor: edit rights: yes
keypress F6
wait_log 10000 kit editor: state: 1 entities, 0 to undo
event kit_edit {"op": "stop"}
wait_log 10000 kit editor: the server is Ended (by kitboss)
event kit_edit {"op": "item", "name": "knife", "preset": "kit/sword", "damage": 1000, "reach": 3, "cooldown": 5, "knockback": 0}
wait_log 10000 kit: 9 item types
event kit_edit {"op": "item", "name": "bomb", "preset": "kit/arrow", "use": "use", "stack": 16, "cooldown": 1, "look": "kit/bomb_look", "color": "#101010", "grip": [0.15, -0.15, 0.25]}
wait_log 10000 kit: 10 item types
EOF
	# The lobby
	world 32; LOBBY_WORLD=$id
	name_ 'Lobby world'
	place kit/game_rules '0, 1, 0'; RULES=$id
	name_ 'Game rules'
	set_ $id hand_level 0
	set_ $id on_death '"keep"'
	set_ $id respawn '"on_signal"'
	set_ $id health_style '"shapes"'
	set_ $id health_form '"bar"'
	place kit/spawner '0, 1, 0'
	name_ 'Player spawner'
	set_ $id players true
	# [KIT_FEEDBACK_EFFECTS] For the blast's shake, weaker further away
	place kit/controls '6, 1, 0'; CONTROLS=$id
	name_ 'Controls'
	set_ $id shake_amount 1.5
	set_ $id shake_near 3
	set_ $id shake_far 30
	place kit/arena '8, 1, 0'; ARENA=$id
	name_ 'Arena'
	set_ $id size '[3, 3, 3]'
	set_ $id players $PLAYERS
	set_ $id max_players 16
	set_ $id countdown $COUNTDOWN
	set_ $id duration $DURATION
	set_ $id results $RESULTS
	set_ $id time_up '"most"'
	set_ $id maps '"map"'
	set_ $id hud_style '"shapes"'
	# The map
	id=$((id + 1))
	printf 'event kit_edit {"op": "new_scene", "name": "map"}\nwait_log 30000 kit editor: in the scene map of world, map\n'
	world 96
	name_ 'Map world'
	# [KIT_SOIL_DEPTH] grass 1 over dirt 1 over stone: a tunnel needs a
	# pickaxe
	set_ $id soil_depth 1
	# [KIT_SYMMETRY] Red's side (+x) under it, mirrored to Blue's: turned on
	# at the end of compose()
	place kit/symmetry '0, 1, 0'; SYM=$id
	name_ 'Symmetry'
	place kit/team '30, 1, 0' $SYM; RED=$id
	name_ 'Red team'
	set_ $id name '"Red"'
	set_ $id color '"#d03030"'
	region '24, -2, -6' '13, 12, 13' all all all $RED
	name_ 'Red zone'
	set_ $id owner '"team"'
	region '-50, -128, -50' '100, 384, 100' all all all
	name_ 'Map area'
	region '-48, -128, -48' '96, 384, 96' all all none; PREP_REGION=$id
	name_ 'Prep area'
	region '-1, -128, -1' '3, 384, 3' none none all
	name_ 'Flag column'
	place kit/flag '0, 1, 0'; FLAG=$id
	name_ 'Flag'
	set_ $id enabled false
	set_ $id take_home '"near"'
	set_ $id home_range 1
	set_ $id take_placed '"click"'
	set_ $id steal '"opponents"'
	set_ $id steal_range 2
	set_ $id immunity $IMMUNITY
	set_ $id speed 1.3
	set_ $id score_interval $INTERVAL
	set_ $id score_points 1
	set_ $id score_to '"region"'
	set_ $id return_time $RETURN
	set_ $id lift 1.4
	set_ $id hud_style '"shapes"'
	set_ $id marker_style '"shapes"'
	place kit/part '0, 1.2, 0' $FLAG
	name_ 'Flag pole'
	set_ $id size '[0.06, 1.4, 0.06]'
	set_ $id color '"#c0a070"'
	set_ $id collision false
	place kit/timer '2, 1, 6'; PREP_TIMER=$id
	name_ 'Prep timer'
	set_ $id interval 1
	set_ $id repeats $PREP
	set_ $id autostart true
	# The HUD, in shapes (percents of the window's short side). At the top's
	# middle the round's line and under it who has the flag; above the
	# crosshair the prep's row: a pie running out and its line; at the right
	# under the kill feed a column of what's on about the flag, no gap for
	# what isn't
	place kit/ui_panel '3, 1, 7'; PREP_ROW=$id
	name_ 'Prep row'
	set_ $id layout '"row"'
	set_ $id gap 1
	set_ $id width 0
	set_ $id height 0
	set_ $id anchor '"center"'
	set_ $id y -16
	set_ $id shown true
	place kit/ui_bar '3, 1, 6'; PREP_PIE=$id
	name_ 'Prep pie'
	set_ $id style '"shapes"'
	set_ $id form '"pie"'
	under $id $PREP_ROW
	set_ $id min 1
	set_ $id max 0
	set_ $id start 0
	set_ $id width 4.5
	set_ $id label '""'
	text '3, 2, 6' 'Prep {value:int} s: stay in your zone' top_left 0; PREP_TEXT=$id
	name_ 'Prep text'
	under $id $PREP_ROW
	set_ $id background '"none"'
	set_ $id border '"none"'
	place kit/ui_panel '4, 1, 7'; TOP=$id
	name_ 'Top panel'
	set_ $id layout '"column"'
	set_ $id gap 0.6
	set_ $id width 0
	set_ $id height 0
	set_ $id background '"none"'
	set_ $id border '"none"'
	set_ $id anchor '"top"'
	set_ $id y 0.5
	set_ $id shown true
	text '4, 1, 6' '{value}' top 0; STATUS=$id
	name_ 'Round status'
	under $id $TOP
	text '8, 1, 6' 'Flag carried by {value}' top 0; HOLDER_TEXT=$id
	name_ 'Holder text'
	under $id $TOP
	set_ $id shown false
	place kit/ui_panel '5, 1, 7'; SIDE=$id
	name_ 'Side panel'
	set_ $id layout '"column"'
	set_ $id gap 0.6
	set_ $id width 0
	set_ $id height 0
	set_ $id background '"none"'
	set_ $id border '"none"'
	set_ $id anchor '"top_right"'
	set_ $id x 0.9
	set_ $id y 12
	set_ $id shown true
	sidebar '5, 1, 6' 'Flag home in {value:int} s' $RETURN '#1a9ab0'; LEFT_BAR=$id
	name_ 'Flag home bar'
	sidebar '6, 1, 6' 'Scoring {value:int}%' 100 '#30a030'; BAR=$id
	name_ 'Scoring bar'
	sidebar '7, 1, 6' 'Immune {value:int} s' $IMMUNITY '#5080d0'; IMMUNE_BAR=$id
	name_ 'Immune bar'
	link $PREP_TIMER left $PREP_TEXT value
	link $PREP_TIMER progress $PREP_PIE value
	link $PREP_TIMER done $PREP_ROW hide
	link $PREP_TIMER done $PREP_REGION disable
	link $PREP_TIMER done $FLAG enable
	link $ARENA status $STATUS value
	link $FLAG left $LEFT_BAR value
	link $FLAG taken $LEFT_BAR show
	link $FLAG home $LEFT_BAR hide
	link $FLAG progress $BAR value
	link $FLAG placed $BAR show
	link $FLAG taken $BAR hide
	link $FLAG home $BAR hide
	link $FLAG immune $IMMUNE_BAR value
	link $FLAG taken $IMMUNE_BAR show
	link $FLAG placed $IMMUNE_BAR hide
	link $FLAG home $IMMUNE_BAR hide
	link $FLAG holder_team $HOLDER_TEXT value
	link $FLAG taken $HOLDER_TEXT show
	link $FLAG placed $HOLDER_TEXT hide
	link $FLAG home $HOLDER_TEXT hide
	link $FLAG home $RULES respawn
	place kit/starting_kit '9, 1, 6'
	name_ 'Starting kit'
	set_ $id items '"kit/planks 10"'
	# The bomb: a kit/explosive saved as kitboss/bomb, put down by the
	# placer from the item kitboss/bomb
	place kit/explosive '10, 1, 6'
	set_ $id fuse 7
	set_ $id sound '"kit/hiss"'
	set_ $id sound_every 1
	set_ $id radius 3.5
	set_ $id kill 3.5
	set_ $id hurt 7
	set_ $id share 0.5
	set_ $id friendly_fire true
	# It blinks faster to its end, and sparkles from its top from arming on
	set_ $id blink_color '"#ff3010"'
	set_ $id blink_slow 1
	set_ $id blink_fast 0.1
	BOMB=$id
	effect '10, 1.125, 6' 'Bomb fuse' $BOMB count=6 'color="#ffe8b0"' \
		'color2="#ffe040"' spread=25 speed_min=3.6 speed_max=4.4 gravity=9 \
		ttl_min=0.6 ttl_max=0.8 size_min=0.04 size_max=0.07 every=0.15
	link $BOMB armed $id on
	prefab_of $BOMB bomb
	place kit/placer '11, 1, 6'
	name_ 'Bomb placer'
	set_ $id item '"kitboss/bomb"'
	set_ $id prefab '"kitboss/bomb"'
	set_ $id signal '"arm"'
	set_ $id distance 1.5
	# [KIT_PARTICLES] [KIT_FEEDBACK_EFFECTS] What the game shows of itself
	effect '13, 1, 8' 'Blood' '' 'trigger="hit"' count=30 'color="#e00000"' \
		along_hit=true spread=45 scale_by_damage=true speed_min=0.2 speed_max=3 \
		ttl_min=1 ttl_max=1.2 size_min=0.05 size_max=0.09 land=true fade=0.2 \
		flash_time=0.1 'flash_color="#ff2020"' arc_time=1.2
	effect '14, 1, 8' 'Dig crumbs' '' 'trigger="dig"' 'shape="voxel"' count=14 \
		spread=70 'offset=[0, 0.4, 0]' speed_min=1 speed_max=3 ttl_min=0.5 \
		ttl_max=0.9 size_min=0.08 size_max=0.14 land=true
	effect '15, 1, 8' 'Place dust' '' 'trigger="place"' 'shape="round"' count=8 \
		'color="#b0a590"' gravity=0 'offset=[0, -0.4, 0]' speed_min=0.3 \
		speed_max=0.8 ttl_min=0.4 ttl_max=0.6 size_min=0.2 size_max=0.3 grow=2
	effect '16, 1, 8' 'Blast debris' '' 'trigger="blast"' 'shape="voxel"' count=60 \
		spread=80 speed_min=3 speed_max=8 ttl_min=0.9 ttl_max=1.3 size_min=0.1 \
		size_max=0.2 land=true light_time=0.15 light_range=14 light_brightness=4
	link $id fired $CONTROLS shake
	effect '17, 1, 8' 'Blast smoke' '' 'trigger="blast"' 'shape="round"' count=30 \
		'color="#605850"' 'color2="#303030"' gravity=-1 speed_min=0.5 speed_max=2 \
		ttl_min=1 ttl_max=2 size_min=0.5 size_max=1 grow=1 fade=0.6 box=1.5
	effect '18, 1, 8' 'Blast ring' '' 'trigger="blast"' 'shape="ring"' count=1 \
		'color="#ffe0a0"' gravity=0 speed_min=0 speed_max=0 ttl_min=0.25 \
		ttl_max=0.25 size_min=1 size_max=1 grow=24 fade=0.6
	effect '19, 1, 8' 'Respawn sparkle' '' 'trigger="respawn"' count=20 \
		'color="#80e0ff"' gravity=-1 'offset=[0, 0.5, 0]' size_min=0.05 size_max=0.08
	effect '20, 1, 8' 'Pickup sparkle' '' 'trigger="pickup"' count=14 \
		'color="#ffe060"' gravity=2 size_min=0.05 size_max=0.08
	effect '21, 1, 8' 'Flag taken' '' 'where="value"' team_color=true count=24 \
		'offset=[0, 1, 0]'
	link $FLAG taken $id burst
	effect '0, 1.5, 0' 'Flag home' '' team_color=true count=26
	link $FLAG home_team $id burst
	effect '0, 2, 0' 'Flag scored' '' team_color=true count=28 speed_min=2 \
		speed_max=4
	link $FLAG scored $id burst
	# (over the carrier's head: at the flag's own place it is inside their body)
	effect '22, 1, 8' 'Flag trail' '' at_entity=$FLAG team_color=true count=3 \
		'offset=[0, 1, 0]' every=0.1 spread=180 speed_min=0.2 speed_max=0.5 \
		gravity=0.5 ttl_min=0.6 ttl_max=0.9 size_min=0.05 size_max=0.08 box=0.3
	link $FLAG taken $id on
	link $FLAG holder_team $id color
	link $FLAG placed $id off
	link $FLAG home $id off
	effect '23, 1, 8' 'Confetti' '' 'where="value"' team_color=true count=40 \
		'color2="#ffffff"' 'offset=[0, 1, 0]' speed_min=3 speed_max=7 gravity=5 \
		drag=0.5 ttl_min=1.5 ttl_max=2.5 size_min=0.06 size_max=0.1 spin=360 \
		every=0.4 repeats=4
	link $ARENA won $id on
	local p
	for p in kit/pickaxe:pickaxe kitboss/bomb:bomb kitboss/knife:knife; do
		place kit/pickup '12, 1, 6'
		set_ $id item "\"${p%%:*}\""
		prefab_of $id "${p##*:}_pickup"
	done
	for p in '21, 1, 0:pickaxe:Pickaxes' '0, 1, 20:bomb:Bombs' \
			'0, 1, -20:knife:Knives'; do
		place kit/spawner "${p%%:*}" $([ "${p##*:}" = Pickaxes ] && echo $SYM)
		name_ "${p##*:}"
		p=${p#*:}
		set_ $id prefab "\"kitboss/${p%%:*}_pickup\""
		set_ $id every $EVERY
		set_ $id max 1
	done
	# Blue's side: the copies of its sources (by id: the team, the
	# spawner, then the zone under the team), Blue's name and colour its own
	set_ $SYM enabled true
	BLUE=$((id + 1)); id=$((id + 3))
	set_ $BLUE name '"Blue"'
	set_ $BLUE color '"#3050e0"'
}
SCENE_MAP='event kit_edit {"op": "scene", "name": "map"}
wait_log 30000 kit editor: in the scene map of world, map'
SCENE_LOBBY='event kit_edit {"op": "scene", "name": "world"}
wait_log 30000 kit editor: in the scene world of world, map'
# Last (a prefab of voxels alone may take no id): huts in the map, on Red's
# side ([KIT_SYMMETRY] their voxels mirrored to Blue's)
huts()
{
	[ -n "$build_only" ] || echo "$SCENE_MAP"
	local p
	for p in '12, 1, 12' '12, 1, -14'; do
		printf 'event kit_edit {"op": "place", "prefab": "kit/hut", "pos": [%s]}\nsync 2000\n' "$p"
	done
	echo "$SCENE_LOBBY"
}
warps() # <who> <p1>..<p5>: a map warp of theirs
{
	place workbench/warp '-4, 1, 6'
	set_ $id who "\"$1\""
	shift
	local i=1 p
	for p in "$@"; do
		set_ $id p$i "[$p]"
		i=$((i + 1))
	done
}
# The check's own: the warps (the map's, the lobby's into the queue) and
# a stone to dig; then Play
extras()
{
	# Each one's: Y U I O P to p1..p5
	warps kitboss '0, 1, 0' '0, 1, -20' '4, 1, 0' '30, 1, 4' '-30, 1, 2'
	WARP_BOSS=$id
	warps kitbob '0, 1, 20' '1, 1, 1' '0, 1, 0' '0, 1, 0' '-30, 1, 2'
	warps kitcat '0, 1, 0' '21, 1, 0' '-1, 1, 0' '0, 1, 20' '3, 1, 5'
	ed '{"op": "set_voxel", "pos": [21, 1, 2], "voxel": "kit/stone"}'
	printf 'event kit_edit {"op": "terrain", "tool": "column", "x": 20, "y": 0, "z": 20}\nwait_log 5000 kit editor: terrain: column at (20,\n'
	echo "$SCENE_LOBBY"
	place workbench/warp '-4, 1, 4'
	set_ $id p1 '[9, 1, 1]'
	place workbench/teams_seen '-6, 1, 4'
}
{
	compose
	# [KIT_SIGNALS_UI_GROUP] The map's groups in the Signals list
	cat <<EOF
keypress F5
wait_log 10000 kit editor: the view is Signals
frames 8
screenshot $t/signals_groups.png
keypress Escape
wait_log 10000 kit editor: the view is
frames 3
EOF
	[ -n "$build_only" ] || extras
	huts
	cat <<'EOF'
event kit_edit {"op": "play"}
wait_log 10000 kit editor: the server is Running (by kitboss)
sync 3000
EOF
} > "$t/build.cmds"
echo "FLAG=$FLAG RULES=$RULES ARENA=$ARENA RED=$RED BLUE=$BLUE"
wait_for_log "$t/srv.log" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$t/srv.log" | head -1)
[ -n "$code" ] || fail "no setup code ($t/srv.log)"
export BUILDAT_JOIN_CREATE=1
boss() # kitboss's client, the admin
{
	BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_CODE=$code \
		BUILDAT_JOIN_ADMIN="setting open_registration on" client boss
}
if [ -n "$build_only" ]; then
	{ cat "$t/build.cmds"; echo quit; } > "$t/boss.cmds"
	boss
	kill -INT "$SERVER_PID" 2>/dev/null
	wait "$SERVER_PID" 2>/dev/null
	! grep -a "kit:edit_refused\|edit refused" "$t/boss.log" "$t/srv.log" | head -5 | grep . ||
		fail "an edit was refused ($t/boss.log)"
	mkdir -p "$(dirname "$build_only")"
	cp -r "$t/user/apps/workbench/saves/world" "$build_only" ||
		fail "no save to copy ($t/user/apps/workbench/saves)"
	echo "Built: $build_only (open it in Workbench's Manage as $(basename "$build_only"))"
	exit 0
fi

# ---- The drives. Each waits for the HUD the others' acts change (its own
# client's log of the texts), so they keep in step. The game runs at the
# wall clock's rate around their delays and screenshots; kitcat's drive, the
# last to act, has it at CHECK_RATE while all three only wait: the first
# round's time up and the second's
SHOWN='shown: "'
lobby() # <how many in the queue first> <wait_log_any|wait_log>: into it
{
	[ "$1" = 0 ] || printf '%s 200000 Waiting for players: %s of\n' "$2" "$1"
	printf 'delay 500\nkeypress Y\n'
}
{
	cat "$t/build.cmds"
	cat <<EOF
keypress F6
wait_log 10000 kit editor: edit mode off
EOF
	lobby 0 wait_log_any
	cat <<EOF
wait_log_any 60000 Prep 3 s
frames 5
screenshot $t/hud_prep.png
wait_log 60000 Prep 0 s
delay 500
keypress Y
wait_log_any 10000 ${SHOWN}Flag carried by Red
look_dir 1 1.2 0.3
frames 10
screenshot $t/boss_carry_fp.png
look_dir -1 0 0
wait_log 30000 ${SHOWN}Flag carried by Blue
keypress U
delay 1500
event kit_hold kitboss/knife
wait_log_any 60000 Scoring 25%
frames 5
screenshot $t/hud_scoring.png
wait_log 60000 Red 0 : Blue 2
delay 300
keypress P
delay 800
event kit_hit nearest
delay 6500
event kit_hit nearest
wait_log 200000 Blue wins!
wait_log 60000 kit editor: in session 0
delay 2000
keypress F6
wait_log 10000 kit editor: edit mode on
EOF
	ed "{\"op\": \"set\", \"id\": $ARENA, \"comp\": 0, \"param\": \"duration\", \"value\": 12}"
	cat <<EOF
keypress F6
wait_log 10000 kit editor: edit mode off
EOF
	lobby 0 wait_log
	cat <<EOF
wait_log 60000 Overtime
delay 500
keypress I
delay 500
look_dir -1 -0.3 0
frames 5
event kit_use $FLAG
sync 2000
keydown W
wait_log 5000 kit: points at use $FLAG
keyup W
event kit_use $FLAG
wait_log 10000 ${SHOWN}Flag carried by Red
look_dir 1 0 0
frames 5
keydown W
delay 400
screenshot $t/boss_walk_fp1.png
look_dir 1 0.8 0
delay 300
screenshot $t/boss_walk_fp2.png
delay 600
keyup W
look_dir 1 0 0
frames 10
keypress O
delay 800
event kit_click_at 0 1 0 right
wait_log 60000 Red wins!
wait_log 60000 kit editor: in session 0
sync 2000
keypress F6
wait_log 10000 kit editor: edit mode on
EOF
	# [KIT_SYMMETRY] 8. Multi-flag: the flag (and its pole) under the
	# kit/symmetry at Red's side, its copy at Blue's; kitboss alone, a point
	# wins. He takes Blue's from its home and places it in Red's zone. Edited
	# Stopped (live, the flag's join sends it home), then Play
	cat <<EOF
event kit_edit {"op": "stop"}
wait_log 10000 kit editor: the server is Ended (by kitboss)
EOF
	echo "$SCENE_MAP"
	ed "{\"op\": \"move\", \"id\": $FLAG, \"pos\": [10, 1, 0]}"
	under $FLAG $SYM
	echo "$SCENE_LOBBY"
	for a in "players 1" "score_to_win 1" "duration 90"; do
		set_ $ARENA $a
	done
	set_ $WARP_BOSS p3 '[-10, 1, 0]'
	cat <<EOF
event kit_edit {"op": "play"}
wait_log 10000 kit editor: the server is Running (by kitboss)
keypress F6
wait_log 10000 kit editor: edit mode off
EOF
	lobby 0 wait_log
	# Prep 1 s first: the map's text, logged at its load before the timer's
	# first value, reads "Prep 0 s" ({value:int} is 0 before any value)
	cat <<EOF
wait_log 60000 Prep 1 s
wait_log 10000 Prep 0 s
delay 500
keypress I
wait_log 10000 ${SHOWN}Flag carried by
keypress O
delay 800
event kit_click_at 0 1 0 right
wait_log 60000 Red wins!
wait_log 60000 kit editor: in session 0
sync 2000
quit
EOF
} > "$t/boss.cmds"
{
	cat <<EOF
wait_log_any 60000 Joined as kitbob
wait_log_any 60000 player physics enabled
EOF
	lobby 1 wait_log_any
	cat <<EOF
wait_log 60000 Prep 3 s
keypress Y
delay 500
wait_log 60000 Prep 0 s
wait_log 10000 ${SHOWN}Flag carried by Red
delay 9000
keypress U
wait_log 10000 ${SHOWN}Flag carried by Blue
keypress P
delay 800
event kit_click_at 0 1 0 right
wait_log 30000 Red 0 : Blue 1
delay 2000
event kit_use $FLAG
delay 500
event kit_click_at 0 1 0 right
wait_log 30000 Red 0 : Blue 2
event kit_use $FLAG
wait_log 30000 kill message: kitboss killed kitbob
wait_log 30000 kill message: kitboss killed kitbob
wait_log 200000 Blue wins!
frames 15
screenshot $t/bob_confetti.png
EOF
	lobby 1 wait_log
	cat <<EOF
wait_log 60000 Red wins!
wait_log 60000 Last round: Red won
sync 2000
quit
EOF
} > "$t/bob.cmds"
{
	cat <<EOF
wait_log_any 60000 Joined as kitcat
wait_log_any 60000 player physics enabled
EOF
	lobby 2 wait_log_any
	cat <<EOF
wait_log 60000 Prep 0 s
wait_log 10000 ${SHOWN}Flag carried by Red
delay 300
keypress I
delay 1000
look_dir 1 1 0
frames 10
screenshot $t/cat_carry_3p.png
look_dir 1 0.7 0
frames 10
screenshot $t/cat_trail.png
delay 6500
keypress U
delay 1500
EOF
	printf 'event workbench_build {"p": [21, 1, 2], "voxel": "air"}\nsync 2000\n'
	printf 'event kit_hold kit/pickaxe\nsync 1000\n'
	for _ in 1 2; do
		printf 'event workbench_build {"p": [21, 1, 2], "voxel": "air"}\nsync 2000\ndelay 1000\n'
	done
	cat <<EOF
wait_log 60000 Red 0 : Blue 2
delay 14000
keypress Y
wait_log 10000 ${SHOWN}Flag carried by Red
keypress O
delay 1000
event kit_click_at 0 1 0 right
delay 500
event kit_hold kitboss/bomb
look_dir 0 -0.4 1
frames 10
screenshot $t/cat_bomb_held.png
event kit_click_at 0 1 22
delay 800
frames 5
screenshot $t/cat_bomb_lying.png
keypress U
delay 1000
look_dir -1 -0.2 1
game_clock $t/user
game_rate $CHECK_RATE
wait_log 200000 Blue wins!
game_rate 1
EOF
	lobby 2 wait_log
	cat <<EOF
game_rate $CHECK_RATE
wait_log 60000 Overtime
game_rate 1
keypress P
delay 300
look_dir 0 0.25 -1
wait_log 60000 ${SHOWN}Flag carried by Red
delay 900
screenshot $t/cat_walk_1.png
delay 200
screenshot $t/cat_walk_2.png
delay 200
screenshot $t/cat_walk_3.png
delay 200
screenshot $t/cat_walk_4.png
wait_log 60000 Red wins!
wait_log 60000 Last round: Red won
sync 2000
quit
EOF
} > "$t/cat.cmds"
boss &
boss=$!
until grep -aq "the server is Running (by kitboss)" "$t/boss.log" 2>/dev/null; do
	kill -0 $boss 2>/dev/null ||
		fail "kitboss did not build the game ($t/boss.log, $t/srv.log)"
	sleep 1
done
BUILDAT_JOIN_NAME=kitbob client bob &
bob=$!
sleep 2
BUILDAT_JOIN_NAME=kitcat client cat
wait $bob || fail "kitbob's client ($t/bob.log)"
wait $boss || fail "kitboss's client ($t/boss.log)"
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
s=$t/srv.log
grep -a "kit/flag\|kit/explosive\|kit/placer\|joins team\|died\|respawn\|may not enter\|speed x\|wins\|overtime\|dug kit/stone\|A dig by\|explodes" "$s" |
	grep -v "moves to" | sed 's/^.*\(kit\|wasm\) *: /  /' | cut -c1-170 | head -120
! grep -a "edit refused\|kit:edit_refused\|kit editor: refused" "$s" "$t/boss.log" | head -5 | grep . ||
	fail "an edit was refused ($s)"
python3 - "$s" "$FLAG" <<'PY' || fail "the game ($s)"
import re, sys
log = open(sys.argv[1], errors="replace").read()
F = "kit/flag " + sys.argv[2] + ": "
def after(a, text, what):
	i = log.find(text, a)
	assert i >= 0, what + ": no " + repr(text)
	return i
def part(n):
	return log.split("Session %d (a game)" % n)[1].split("Session %d ended" % n)[0]
s1, s2 = part(1), part(2)
assert re.search(r"teams_seen \d+: teams seen: Blue Red\n",
	log.split("Session 1 (a game)")[0]), "the map's teams in the lobby"
for who, team in [("kitboss", "Red"), ("kitbob", "Blue"), ("kitcat", "Red")]:
	assert "%s joins team %s" % (who, team) in s1, who + " in " + team
# 1. prep
assert re.search(r"kitbob may not enter \(0,1,20\): [^\n]*; put back", s1), "prep"
# 2. takes, steals, places, points
i = s1.index(F + "enabled")
j = s1.index(F + "taken by kitboss from home (Red)")
assert i < j
assert "kitboss's speed x1.3" in s1[j:]
k = s1.index(F + "taken by kitbob from carried (Blue)")
assert "taken by kitcat" not in s1[:k], "a teammate took it"
mid = s1[j:k]
assert "kitcat warp3" in mid, "kitcat not beside kitboss"
assert "kitboss's speed x1" in s1[k:], "kitboss's speed not reset"
p1 = s1.index(F + "placed by kitbob", k)
sc1 = s1.index(F + "scores 1 for Blue", p1)
c1 = s1.index(F + "taken by kitbob from placed", sc1)
p2 = s1.index(F + "placed by kitbob", c1)
sc2 = s1.index(F + "scores 1 for Blue", p2)
assert F + "scores" not in s1[sc1 + 10:p2], "a point while carried"
# 4. the knife: home on the carrier's death, the waiting respawned
d1 = s1.index("kitbob died (normal by kitboss): waiting to respawn", sc2)
h1 = s1.index(F + "home: died", d1)
r1 = s1.index("respawns 1 waiting players", h1)
d2 = s1.index("kitbob died (normal by kitboss): waiting to respawn", r1)
r2 = s1.index("respawns 1 waiting players", d2)
# 5. the bomb
t2 = s1.index(F + "taken by kitcat from home (Red)", r2)
pl = s1.index(F + "placed by kitcat", t2)
pb = s1.index("kitcat places kitboss/bomb", pl)
ex = s1.index("explodes", pb)
fa = s1.index(F + "a blast drops it", ex)
ht = s1.index(F + "home: timer", fa)
m = re.search(r"Entity %s's kit/flag moves to \(([-0-9.]+), ([-0-9.]+), ([-0-9.]+)\)" % sys.argv[2], s1[fa:])
assert m and float(m.group(2)) < 1, "the flag did not fall: " + (m.group(0) if m else "no move")
# 6. the round's end
assert "has the most points" in s1 and "Blue wins!" in s1
# 7. overtime
assert "time up, tied: Red 0 : Blue 0 -- overtime" in s2
# (a use of it from 4 m refused; walked into click_range, the pointer shows
# it, a use takes it; its take_home "near", home_range 1)
assert "refused: Too far away" in s2, "a use from 4 m not refused"
assert re.search(r"Entity %s used by kitboss[^\0]*?" % sys.argv[2] + re.escape(F) + r"taken by kitboss from home \(Red\)", s2), "not taken by a use from afar"
assert "Red wins!" in s2
# 8. multi-flag: the flag's copy taken at Blue's side, a point for Red
s3 = part(3)
m = re.search(r"kit/flag (\d+): taken by kitboss from home", s3)
assert m and m.group(1) != sys.argv[2], "the flag's copy not taken: " + (m.group(0) if m else "none")
c = "kit/flag " + m.group(1) + ": "
assert s3.index(c + "scores 1 for Red") < s3.index("Red wins!"), "no point by the copy"
print("  ok (the flag's copy %s)" % m.group(1))
PY
want "$s" "column (20,20): air 1..2, kit/grass 0, kit/dirt -1, kit/stone -6..-2" \
	"kitcat dug kit/stone (level 1) with kit/pickaxe (level 1): drops kit/cobble" \
	"A dig by kitcat refused: A hand does not dig kit/stone (level 1)"
# [KIT_PARTICLES] [KIT_FEEDBACK_EFFECTS] What this build fires, by its counts
# (dust and the trail's colour: kit_particles_check's or the screenshots)
want "$s" "an effect of 14 voxel" "an effect of 60 voxel" "an effect of 30 round" \
	"an effect of 1 ring" "an effect of 6 square" "an effect of 3 square" \
	"an effect of 24 square" "an effect of 26 square" "an effect of 28 square" \
	"an effect of 40 square" "an effect of 20 square" "an effect of 14 square"
want "$t/boss.log" "kit: camera shake from" "body flashes"
want "$t/bob.log" "kit: a hit's arc from"
# [KIT_FLAG_HOLDER_HINT] The holder's hint on kitboss's screen as he
# carries it, not on kitbob's then
python3 - "$t/boss.log" "$t/bob.log" "$FLAG" <<'PY' || fail "the holder's hint ($t)"
import sys
boss, bob = (open(f, errors="replace").read() for f in sys.argv[1:3])
hint = 'ui %s text at ' % sys.argv[3]
line = 'shown: "You have the flag: right-click in your team\'s zone to place it"'
assert any(hint in l and line in l for l in boss.splitlines()), "not on kitboss's"
a = bob.index('shown: "Flag carried by Red')
b = bob.index('shown: "Flag carried by Blue')
assert not any(hint in l and line in l for l in bob[a:b].splitlines()), \
	"on kitbob's while kitboss held it"
assert any(hint in l and line in l for l in bob[b:].splitlines()), "not on kitbob's as he held it"
PY
python3 -I - "$t/boss.log" <<'PY' || fail "the Signals list's groups ($t/boss.log)"
import re, sys
log = open(sys.argv[1], errors="replace").read()
log = log[log.index("the view is Signals"):]
def names(group):
    m = re.search(r"signals: group %s: (.*)" % group, log)
    return [x.split(" ", 1)[1] for x in m[1].split(", ")] if m[1] else []
print("Signals' groups:", {g: names(g) for g in ("Game-wide", "Scene", "UI", "Positioned")})
assert names("Scene") == ["Map world", "Prep timer", "Starting kit", "Bomb placer"], names("Scene")
ui = names("UI")
for n in ("Prep row", "Prep pie", "Prep text", "Top panel", "Round status", "Holder text", "Side panel",
		"Flag home bar", "Scoring bar", "Immune bar"):
	assert n in ui, n
assert "Flag" in names("Positioned") and "Flag" not in ui
PY
for f in signals_groups boss_carry_fp boss_walk_fp1 boss_walk_fp2 cat_carry_3p cat_bomb_held cat_bomb_lying cat_walk_1 cat_walk_4 bob_confetti cat_trail; do
	[ -s "$t/$f.png" ] || fail "no screenshot $f ($t)"
done
echo "PASS: [KIT_CTF] capture the flag composed by edit ops and played by three clients; screenshots in $t"
# vim: set noet ts=4 sw=4:
