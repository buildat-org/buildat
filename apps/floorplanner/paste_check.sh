#!/bin/bash
# tier: full
# cost: ~1 min (2026-11-30)
# covers: apps/floorplanner/main/client_lua/editor.lua
# [FP_PLAN_PASTE]: Ctrl+C in one plan, Ctrl+V in another. A local plan pa,
# editing: a 4 x 3 m room with walls, a window in a wall, a voxel volume
# and a palette entry "Paste red" on them (a drive event), the walls and
# the volume selected, Ctrl+C. Then the plan pb: Ctrl+V while viewing is
# refused; editing, Ctrl+V pastes the selection as pa had it (walls,
# window, room, the volume's voxels, by place and material names: the
# selection is what was pasted) and adds "Paste red" to pb's palette; a
# second Ctrl+V pastes the same again and matches the entry rather than
# adding one; Ctrl+C, Ctrl+V of that in pb itself lands 500 mm over in x
# and -500 in z, as Ctrl+D does. A screenshot of pb as paste.png.
#   apps/floorplanner/paste_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_paste; t=$CHECK_TMP
ctrl() { printf 'keydown ctrl\nframes 2\nkeypress %s\nframes 2\nkeyup ctrl\n' "$1"; }
{
	cat <<C
wait_log 60000 Entered the plan pa
frames 3
click Button "Start editing"
wait_log 5000 Privileges:
frames 3
event fp_paste_fixture
wait_log 5000 fp_paste_fixture: done
sync 5000
frames 3
event fp_sel_dump
C
	ctrl C
	# (the notice is logged in the keypress: a wait from before the run)
	cat <<C
wait_log_any 3000 Copied 4 walls, 2 objects, 1 room:
frames 3
keypress escape
wait_log 5000 Pause menu shown
frames 2
click Button "Other plan..."
wait_log 10000 Plan picker:
frames 2
text pb
keypress return
wait_log 20000 Entered the plan pb
frames 3
event fp_sel_dump
C
	ctrl V
	cat <<C
wait_log_any 3000 Viewing: switch to Editing in the menu to paste
click Button "Start editing"
wait_log 5000 Privileges:
frames 3
C
	ctrl V
	printf 'wait_log 5000 Pasted:\nsync 5000\nframes 5\nevent fp_sel_dump\nscreenshot %s\n' "$t/paste.png"
	ctrl V
	printf 'wait_log 5000 Pasted:\nsync 5000\nframes 5\nevent fp_sel_dump\n'
	ctrl C
	ctrl V
	printf 'wait_log 5000 Pasted:\nsync 5000\nframes 5\nevent fp_sel_dump\nframes 2\nquit\n'
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pa timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1100x800 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
mapfile -t sel < <(grep -a "fp_sel: " "$t/f.log" | grep -av "cmdseq" | sed 's/.*fp_sel: //')
mapfile -t pal < <(grep -a "fp_palette: " "$t/f.log" | grep -av "cmdseq" | sed 's/.*fp_palette: //')
[ ${#sel[@]} = 5 ] && [ ${#pal[@]} = 5 ] || fail "${#sel[@]} selection dumps, ${#pal[@]} palette ones ($t/f.log)"
a=${sel[0]}
want='in wall 0,0 to 4000,0 kind 4 along 2000 Paste red; object 2000,1500 voxels 0,0,0 Paste red 1,0,0 Paste red; room Pasted room 4 from 0,0 Paste red; wall 0,0 to 4000,0 Paste red; wall 0,3000 to 0,0 Paste red; '
case "$a" in "$want"*) ;; *) fail "the fixture in pa: $a";; esac
echo "ok: pa's walls, window, room and volume selected: $a"
[ "${sel[2]}" = "$a" ] || fail "pasted in pb:
  got  ${sel[2]}
  want $a"
[ "${sel[3]}" = "$a" ] || fail "pasted again in pb: ${sel[3]}"
echo "ok: pasted in pb at the same coordinates, the same materials by name, selected"
n0=${pal[1]%% *}
[ "${pal[1]#* }" = "entries, 0 Paste red, 0 walls" ] || fail "pb before: ${pal[1]}"
[ "${pal[2]}" = "$((n0 + 1)) entries, 1 Paste red, 4 walls" ] ||
	fail "pb after a paste: ${pal[2]} (it had $n0 entries)"
[ "${pal[3]}" = "$((n0 + 1)) entries, 1 Paste red, 8 walls" ] ||
	fail "pb after a second paste: ${pal[3]}"
echo "ok: Paste red added to pb's palette once, matched the second time"
# Every x 500 more and z 500 less in the same plan
# (the voxel cells' three numbers kept; sorted again)
items() { echo "$1" | sed 's/; /\n/g' | sort; }
off=$(items "$a" | perl -pe 's/(?<![\d,])(-?\d+),(-?\d+)(?![\d,])/($1+500).",".($2-500)/ge' | sort)
[ "$(items "${sel[4]}")" = "$off" ] || fail "pasted in pb itself:
  got  ${sel[4]}
  want $off"
[ "${pal[4]}" = "$((n0 + 1)) entries, 1 Paste red, 12 walls" ] || fail "pb at the end: ${pal[4]}"
[ "$(grep -a "Copied 4 walls, 2 objects, 1 room:" "$t/f.log" | grep -avc "cmdseq\|__app")" = 2 ] ||
	fail "not two copies ($t/f.log)"
echo "ok: a paste in the plan copied from lands 500 over, -500 down"
if grep -aq "stack traceback\|Crash: SIG" "$t/f.log"; then
	fail "$(grep -a -m1 -A5 "stack traceback\|Crash: SIG" "$t/f.log")"
fi
[ -n "${KEEP_TMP:-}" ] && echo "screenshot: $t/paste.png"
echo "PASS: Ctrl+C in one plan, Ctrl+V in another and in the same"
