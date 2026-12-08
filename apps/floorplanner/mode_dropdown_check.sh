#!/bin/bash
# tier: full
# cost: ~1 min (2026-12-08)
# covers: apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/shell.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/panel.lua
# [FP_MODE_DROPDOWN] The toolbar's mode dropdown, Floor / Electrical /
# Exterior, on a desktop: each mode's toolbar row (Circuits Electrical's
# alone) and panel (Floor the palette, Electrical its View, Exterior its
# own); J from Exterior to Electrical and back to Floor; Exterior kept
# over a rejoin with the same storage. On a phone (BUILDAT_TOUCH=1,
# 412x900, viewing) the bar's dropdown: its mode named and lit in the
# header's line.
# Shots (KEEP_TMP=1 keeps them): floor.png, electrical.png, exterior.png,
# touch_floor.png, touch_exterior.png, touch_electrical.png.
#   apps/floorplanner/mode_dropdown_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_mode_dropdown; t=$CHECK_TMP
trap check_cleanup EXIT
# pick <dropdown> <item> <mode>: a click (tap) on it and its item
pick(){
	printf '%s DropDownList "%s"\nwait_log 3000 %s open\nframes 3\n%s Text "%s: %s"\nwait_log 5000 fp mode: %s\nframes 5\n' \
		"$4" "$1" "$1" "$4" "$1" "$2" "$3"
}
{
	printf '%s\n' "wait_log 60000 Entered the plan" "frames 3"
	fp_mode
	printf '%s\n' "sync 5000" "frames 5" "event fp_touch_targets floor" "screenshot $t/floor.png"
	pick fp_design_mode "Electrical (J)" electrical click
	printf '%s\n' "event fp_touch_targets electrical" "screenshot $t/electrical.png"
	pick fp_design_mode Exterior exterior click
	printf '%s\n' "event fp_touch_targets exterior" "screenshot $t/exterior.png" \
		"keypress j" "wait_log 5000 fp mode: electrical" "frames 3" \
		"keypress j" "wait_log 5000 fp mode: floor" "frames 3"
	pick fp_design_mode Exterior exterior click
	echo quit
} > "$t/cmds"
run() {
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=modes timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w "$3" -u 1 -l 3 -o sound_mute=1 \
		-C "$t/c" -D "$t/$4" -a app/floorplanner/play -c @"$1" > "$2" 2>&1 ||
		fail "the drive ($2: $(grep -a "Command sequence failed" "$2" | tail -1))"
}
run "$t/cmds" "$t/f.log" 1600x900 u
targets() { grep -a "touch targets ($2)" "$t/$1" | tail -1; }
has() { targets "$1" "$2" | grep -q "$3"; }
for m in floor electrical exterior; do
	has f.log $m 'DropDownList "fp_design_mode"' || fail "$m: no mode dropdown ($t/f.log)"
done
has f.log floor 'Button "Palette' || fail "floor: no palette"
has f.log electrical 'Button "Circuits' || fail "electrical: no Circuits in its row"
has f.log electrical 'Button "View"' || fail "electrical: no View panel"
for m in floor exterior; do
	has f.log $m 'Button "Circuits' && fail "$m: Electrical's Circuits in its row"
	has f.log $m 'Button "View"' && fail "$m: Electrical's View panel"
done
has f.log exterior 'Button "Palette' && fail "exterior: the palette, not its own panel"
grep -a "the windows at .* (exterior)" "$t/f.log" | grep -q "palette" ||
	fail "exterior: no panel in the palette's place"
modes=$(grep -a ": fp mode: " "$t/f.log" | sed 's/.*fp mode: //' | tr '\n' ' ')
[ "$modes" = "electrical exterior electrical floor exterior " ] ||
	fail "the modes picked and J's: $modes"
echo "ok: each mode's row and panel; J Exterior to Electrical to Floor"

printf '%s\n' "wait_log 60000 The view's modes put back" "frames 5" \
	"event fp_touch_targets again" quit > "$t/cmds2"
run "$t/cmds2" "$t/f2.log" 1600x900 u
grep -aq "The view's modes put back: .*, mode exterior" "$t/f2.log" ||
	fail "Exterior not put back ($(grep -a "modes put back" "$t/f2.log"))"
has f2.log again 'Button "Circuits' && fail "Circuits after the rejoin in Exterior"
echo "ok: Exterior kept over a rejoin"

{
	printf '%s\n' "wait_log 60000 Entered the plan" "wait_log_any 20000 fp shell viewing" \
		"frames 5" "screenshot $t/touch_floor.png"
	pick "shell bar mode" Exterior exterior tap
	printf '%s\n' "screenshot $t/touch_exterior.png"
	pick "shell bar mode" Electrical electrical tap
	printf '%s\n' "screenshot $t/touch_electrical.png" quit
} > "$t/cmds3"
BUILDAT_TOUCH=1 run "$t/cmds3" "$t/f3.log" 412x900 u3
header() { grep -a "fp shell: the header:" "$t/f3.log" | grep -a "$1" ; }
header '| Walk | Floor, the empty part .* lit 2D$' > /dev/null ||
	fail "touch: no Floor in the bar ($t/f3.log)"
header '| Walk | Exterior, the empty part .* lit 2D Exterior$' > /dev/null ||
	fail "touch: Exterior not picked in the bar ($t/f3.log)"
header '| Walk | Electrical, the empty part .* lit 2D Electrical$' > /dev/null ||
	fail "touch: Electrical not picked in the bar ($t/f3.log)"
echo "PASS: the mode dropdown: Floor, Electrical and Exterior, their rows and panels, J, kept over a rejoin; the touch bar's"
