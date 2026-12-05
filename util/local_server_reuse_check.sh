#!/bin/bash
# tier: full
# cost: ~1 min (2026-10-06)
# covers: src/client/app.cpp src/client/preferences.h extensions/launch_menu/screens.lua extensions/launch_menu/init.lua apps/vanilla/main/main.cpp
# [SERVER_REUSE]: a vanilla server that holds no world stays when its menu is
# left, and the next launch of vanilla connects to it (launch:reusable) with
# that launch's params (launch:untrusted: devtest's world list, as -u would
# have given). A world opened there makes leaving stop the server again.
# Needs the devtest game in the checks' user path (util/check_lib.sh).
# And a still pointer's row is not moved off it by the panel
# (launch_menu's hold()): the Apps window, centred, grew by a few pixels
# for a taller panel and moved its rows up, and the row the pointer rested
# on (by its lowest lines) lost the hover. A user path of its own
# (check_user), with devtest its only game: the Voxel physics sample's tile
# is then on devtest too, so "devt" finds two rows. The sample is in the
# launch history, so Home has a Continue row, and the Apps click leaves the
# pointer over the search's second row, devtest, under the sample (recent
# first). Return runs devtest by the hover alone; without hold() the
# sample's panel moved the rows and Return ran the sample. The second time
# Home has two Continue rows, the pointer is below the list, and Return
# runs the first row, devtest again. Guarded: Home's first row is the
# sample's Continue row, and the first Apps click (its "click: ... at"
# line) is on the second row's lowest pixels in the scan after "devt" --
# a layout change that moves the pointer off them tests nothing.
#   util/local_server_reuse_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
check_user
find "$BUILDAT_USER_PATH/shared/vanilla/games" -mindepth 1 -maxdepth 1 \
	! -name devtest -exec rm -rf {} +
echo "$(($(date +%s) - 60)) app/sample_vanilla_falling_blocks/voxel_physics" \
	> "$BUILDAT_USER_PATH/launch_history.csv"
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
t=$(mktemp -d)
# The world the drive makes (the list holds whatever devtest worlds the
# user path has, none in a fresh one), gone before and after
w=$BUILDAT_USER_PATH/apps/vanilla/saves/world_lsr
rm -rf "$w"
trap 'rm -rf "$t" "$w"' EXIT
fail(){ echo "FAIL: $*"; cp "$t/log" /tmp/local_server_reuse.log; exit 1; }

# Apps, then "devt" typed (by text: a keypress types nothing) searches
# devtest's tile, which launches vanilla with menu=worlds,
# luanti_game=devtest. Home's line is "launch_menu: <n> rows in <t> ms",
# a list's "launch_menu: <kind>, <n> rows, by ...". The delays of 2 s at
# most: the screen a line says is up laid out in the frames after it, a
# selection's panel laid out again once its info fills it (a click at
# once hit its "server performance" for Play)
launch='click Button "Apps"
wait_log 10000 rows, by
delay 300
text devt
wait_log 10000 rows for "devt", by
delay 300
event scan 8 lsr
keypress Return
wait_log 60000 handle_packet(): main:menu
delay 2000'
# A new world, "world" with "_lsr" typed after it in the name field that
# has the focus, no damage (a fall death makes Escape a respawn), created
# and played; in the world, Escape and the pause menu's "Leave the game"
cat > "$t/cmds" <<C
wait_log_any 20000 rows in
delay 800
$launch
keypress Escape
wait_log 20000 rows in
delay 1500
$launch
click Button "New world..."
delay 500
text _lsr
click Button "[x] Enable damage"
delay 300
click Button "Create and play"
wait_log 150000 load: the world is in
keypress Escape
wait_log 5000 pause: the menu shown
delay 500
click Button "Leave the game"
wait_log 20000 Local server stopped
quit
C
timeout 240 Build/bin/buildat -o launch_ui=launch_menu -w 800x600 -l 4 \
	-o sound_mute=1 -c @"$t/cmds" > "$t/log" 2>&1 ||
	fail "the drive: $(grep -a "Command sequence failed\|an error the drive" "$t/log" | tail -1)"
n(){ grep -ac "$1" "$t/log"; }
grep -a "launch_menu: [0-9]* rows in" "$t/log" | head -1 |
	grep -q "first Voxel physics sample (" ||
	fail "Home's first row is not the seeded sample's Continue row (renamed?)"
# The guard below finds devtest's row by its icon: the sample's own tile
grep -a "launch_menu: [0-9]* rows in" "$t/log" | head -1 | grep -q "devtest.png" &&
	fail "the sample's tile shows devtest's icon; the row guard would measure the wrong row"
# The Apps click's y, and the first scan's devtest row (the Button line
# before its icon's), all in window pixels. The band is 2 px: without
# hold() the sample's panel moves the rows up by about 2 px, and a pointer
# higher in the row would stay on it and test nothing
# simplified: a tripwire; a layout change of a pixel or two on Home or in
# Apps fails it, and the fix is re-aiming the drive (the seeded history,
# the window size), not the launcher
y=$(awk '/command: click Button "Apps"/ { f = 1 }
	f && /click: Button at [0-9]*,[0-9]*$/ { sub(/.* at [0-9]*,/, ""); print; exit }' "$t/log")
r=$(awk '/^scan lsr: ui +Button at/ { b = $0 }
	/^scan lsr: .*vanilla\/devtest.png/ { print b; exit }' "$t/log" |
	sed -n 's/.* at [0-9]*,\([0-9]*\) size [0-9]*x\([0-9]*\).*/\1 \2/p')
set -- $r
[ -n "$y" ] && [ -n "${2:-}" ] && [ "$y" -lt $(($1 + $2)) ] &&
	[ "$y" -ge $(($1 + $2 - 2)) ] ||
	fail "the pointer (y ${y:-?}) is not on devtest's row's lowest pixels (${r:-no row})"
[ "$(n 'Starting local server')" = 1 ] || fail "$(n 'Starting local server') starts, not 1"
[ "$(n 'app, 2 rows for "devt"')" = 2 ] || fail "\"devt\" did not find two rows twice"
first=$(grep -ao "launch_menu: app [A-Za-z ]*$" "$t/log" | head -1)
[ "$first" = "launch_menu: app devtest" ] ||
	fail "the first Return ran \"${first#launch_menu: app }\", not the hovered devtest"
[ "$(n 'Reusing the local server')" = 1 ] || fail "the second launch did not reuse it"
[ "$(n 'Local server kept')" = 1 ] || fail "$(n 'Local server kept') keeps, not 1"
# main:menu comes only from the launch param, so the second one is the
# params reaching the reused server
[ "$(grep -ac "V __app   : handle_packet(): main:menu$" "$t/log")" = 2 ] || fail "the reused server did not get the launch"
grep -aq "the server put the player" "$t/log" || fail "no world from the reused server"
grep -aq "Local server stopped" "$t/log" || fail "leaving the world did not stop the server"
echo "PASS: a menu-only vanilla server is reused, and one with a world stops on leave"
