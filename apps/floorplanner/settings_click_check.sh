#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-14)
# covers: apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/pause.lua apps/floorplanner/main/client_lua/keys.lua extensions/launch_menu/preferences.lua
# [FP_SETTINGS_MOUSE_GRAB]: the planner stays paused under the client's
# settings window (Client settings...), so a click on the window is the
# window's: it went on into the view under it. A local plan walked (F3)
# at 1100x1000: the pause menu, Client settings..., the Angle dropdown's
# "45 deg" picked (the section drawn again) and picked again (only
# closed), Key bindings... and its Escape, Key bindings... again, Escape
# back to the pause menu. [FP_KEYS_STORE]: Keys... there is the client's
# keys page with the planner's actions; Forward bound to Y, Escape back to
# the pause menu, Escape on to the plan, and Y walks.
#   apps/floorplanner/settings_click_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_settings_click; t=$CHECK_TMP
trap check_cleanup EXIT
wheel=$(for _ in $(seq 30); do echo "mouse_wheel -1"; done)
cat > "$t/cmds" <<C
wait_log 60000 Entered the plan
frames 3
keypress F3
frames 3
keypress Escape
wait_log 5000 Pause menu shown
click Button "Client settings..."
wait_log 5000 Game settings shown
delay 500
click DropDownList "▼" 585 160
wait_log 3000 dropdown_
frames 3
click Text "45 deg"
frames 3
click DropDownList "▼" 585 160
wait_log 3000 dropdown_
frames 3
click Text "45 deg"
wait_log 3000 dropdown_
mouse_pos 550 500
$wheel
# the wheel's frames: the scrolls read before the click looks for its button
delay 500
click Button "Key bindings..."
wait_log 3000 Game keys shown
keypress Escape
wait_log 3000 Game keys closed
delay 300
click Button "Key bindings..."
wait_log 3000 Game keys shown
keypress Escape
wait_log 3000 Game keys closed
delay 300
keypress Escape
wait_log 3000 Pause menu shown
delay 300
click Button "Keys..."
wait_log 3000 Game keys shown
delay 300
keypress Return
wait_log 3000 Forward waits for a key
keypress y
wait_log 3000 Forward = Y
keypress Escape
wait_log 3000 Pause menu shown
delay 300
keypress Escape
frames 3
event fp_view before
keydown y
frames 10
keyup y
frames 2
event fp_view after
quit
C
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=sc timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x1000 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
# The app's lines, not the drive's waits that quote them
said(){ grep -a "$1" "$t/f.log" | grep -avc " __app   : "; }
[ "$(said "Pause menu shown")" = 3 ] ||
	fail "the pause menu not shown before the window, after it and after the keys ($t/f.log)"
# [FP_KEYS_STORE] Keys... is the client's keys page, the planner's actions
# first, and Forward bound to Y there walks
grep -aq "Game keys shown: [0-9]* rows under Floor planner *(app/floorplanner)" "$t/f.log" ||
	fail "Keys... did not show the planner's keys ($t/f.log)"
at() { grep -ao "fp_view ($1): walk: the camera at [-0-9.]*, [-0-9.]*, [-0-9.]*" "$t/f.log" | sed 's/.* at //'; }
echo "$(at before), $(at after)" | awk -F', ' '{ exit !(NF == 6 && ($4 - $1) ^ 2 + ($6 - $3) ^ 2 > 0.0025) }' ||
	fail "Forward bound to Y in the store did not walk: $(at before) to $(at after) ($t/f.log)"
# The pick drew the section again, a new dropdown; the same choice picked
# in that one closed it
[ "$(grep -ao "dropdown_[0-9]* open" "$t/f.log" | sort -u | wc -l)" = 2 ] &&
	[ "$(said "dropdown_[0-9]* closed")" = 1 ] ||
	fail "the angle dropdown did not take the pick ($t/f.log)"
# The wheel over the window scrolls the window, not the walk's FOV or the
# plan's zoom behind it
[ "$(said "fp editor: the wheel: ")" = 0 ] ||
	fail "the wheel over the client's settings window reached the plan ($t/f.log)"
echo "PASS: a click or the wheel on the client's settings window is the window's; a key bound on the client's keys page reaches the planner"
