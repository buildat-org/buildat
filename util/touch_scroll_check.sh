#!/bin/bash
# tier: quick
# ci
# cost: ~30 s (2026-12-02)
# covers: 3rdparty/Urho3D/Source/Urho3D/UI/ScrollView.cpp extensions/launch_menu/preferences.lua
# drives: extensions/launch_menu/preferences.lua
# [TOUCH_SCROLL_ON_BUTTONS]: a finger's drag in a ScrollView scrolls it
# from wherever it began. A client-only dev app made here opens the
# settings window a game opens (buildat.show_game_settings) with a section
# of a slider and twenty buttons, at UI scale 2 (the web's device pixels),
# and by finger: a drag begun on a button scrolls the view and presses
# nothing, a tap on a button presses it, a drag on the slider moves the
# slider and not the view, and a drag begun between two buttons scrolls.
# A tap on the view while it still glides after a flick stops it and
# presses nothing, a drag during the glide scrolls ([TOUCH_STOP_FLICK]).
# P logs where the fifth button is and the slider's value.
#   util/touch_scroll_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp touch_scroll; t=$CHECK_TMP
trap check_cleanup EXIT
a=$t/u/dev_apps/tsdrag
mkdir -p "$a/launcher" "$a/main/client_lua"
echo '{"kind": "app", "name": "tsdrag", "version": "0.1.0", "engine_api": 2}' > "$a/meta.json"
echo '{"engine_api": 2, "disable_cpp": true, "client_main": "init.lua", "dependencies": [{"module": "network"}, {"module": "client_lua"}, {"module": "client_data"}]}' > "$a/main/meta.json"
echo 'return function(ctx) return {{id = "play", label = "tsdrag", run = function() ctx.launch{app = "tsdrag"} end}} end' > "$a/launcher/init.lua"
cat > "$a/main/client_lua/init.lua" <<'L'
local log = buildat.Logger("tsdrag")
local magic = require("buildat/core/urho3d")
local rows = {}
log:info("tsdrag: ready")
magic.SubscribeToEvent("KeyDown", function(_, d)
	local k = d:GetInt("Key")
	if k == magic.KEY_O then
		buildat.show_game_settings{sections = {{title = "Rows", draw = function(w, ui)
			local sl = w:CreateChild("Slider")
			sl:SetStyleAuto()
			sl:SetFixedHeight(24)
			sl.range = 100
			rows.slider = sl
			for i = 1, 20 do
				rows[i] = ui.button("Row " .. i, function() log:info("tsdrag: pressed " .. i) end)
			end
		end}}}
	elseif k == magic.KEY_P then
		log:info("tsdrag: at " .. rows[5].screenPosition.y .. " slider " ..
				math.floor(rows.slider.value))
	end
end)
L
# Window pixels at 800x600 and scale 2: the slider's knob at (60, 233),
# the gap between Row 1 and Row 2 at y 338, Row 3 at y 450
# The delays in a drag are the finger's own timing; the second after it
# is the view coming to rest, which logs nothing. Each P waits for its line.
drag(){ # x0 y0 x1 y1: down, five moves, up
	echo "finger_down 1 $1 $2"
	echo "delay 100"
	for i in 1 2 3 4 5; do
		echo "finger_move 1 $(($1 + ($3 - $1) * i / 5)) $(($2 + ($4 - $2) * i / 5))"
		echo "delay 50"
	done
	echo "finger_up 1"
	echo "delay 1000"
	echo "keypress P"
	echo "wait_log 5000 tsdrag: at "
}
# The half seconds: the launch's screen settling before the key, and the
# window laid out in the frames after its line
open="wait_log_any 30000 tsdrag: ready
delay 500
keypress O
wait_log 5000 Game settings shown
delay 500
keypress P
wait_log 5000 tsdrag: at "
run(){ # name, the sequence after the window is open
	printf '%s\n%s\nquit\n' "$open" "$2" > "$t/$1.cmds"
	(cd "$here/Build" && timeout 60 bin/buildat -o launch_ui=launch_menu \
		-w 800x600 -u 2 -l 3 -o sound_mute=1 -C "$t/c" -D "$t/u" \
		-a dev/tsdrag/play -c @"$t/$1.cmds") > "$t/$1.log" 2>&1 ||
		fail "$1: the drive ($t/$1.log): $(grep -ao 'Command sequence failed.*' "$t/$1.log" | head -1)"
	grep -a "tsdrag: \(at\|pressed\)" "$t/$1.log" | grep -v wait_log | sed 's/.*tsdrag: //' > "$t/$1.out"
}
# A drag begun on Row 3, 200 px up
run button "$(drag 375 450 375 250)"
start=$(sed -n 1p "$t/button.out" | awk '{print $2}')
end=$(sed -n 2p "$t/button.out" | awk '{print $2}')
[ -n "$start" ] && [ -n "$end" ] || fail "button: no positions ($t/button.log)"
[ "$end" -lt $((start - 50)) ] || fail "button: the view did not scroll ($start, then $end)"
grep -q pressed "$t/button.out" && fail "button: a drag pressed it: $(grep pressed "$t/button.out")"
echo "ok: a drag begun on a button scrolls ($start to $end) and presses nothing"
# A tap on Row 3, then the slider's knob dragged right and up, then a drag
# begun between Row 1 and Row 2
run rest "tap 375 450
wait_log 5000 tsdrag: pressed
keypress P
wait_log 5000 tsdrag: at 
$(drag 60 233 400 133)
$(drag 375 338 375 138)"
sed -n 2p "$t/rest.out" | grep -q "^pressed 3$" || fail "the tap: $(cat "$t/rest.out")"
read -r _ y0 _ s0 < <(sed -n 1p "$t/rest.out")
read -r _ y1 _ s1 < <(sed -n 3p "$t/rest.out")
read -r _ y2 _ s2 < <(sed -n 4p "$t/rest.out")
read -r _ y3 _ _ < <(sed -n 5p "$t/rest.out")
[ "$y1" = "$y0" ] || fail "the tap moved the view ($y0, then $y1)"
[ "$s2" -gt 30 ] && [ "$y2" = "$y0" ] ||
	fail "the slider: value $s0 to $s2, the view at $y0 to $y2"
[ "$y3" -lt $((y2 - 50)) ] || fail "a drag between buttons did not scroll ($y2, then $y3)"
echo "ok: a tap presses, a slider's drag is the slider's ($s0 to $s2), a drag between buttons scrolls"
# [TOUCH_STOP_FLICK] The drag on Row 3 again, let go moving, and at once a
# tap where Row 3 was: the view is still gliding, so the tap stops it and
# presses nothing (it pressed the row the glide brought there); the next
# tap presses
run flick "$(drag 375 450 375 250 | sed -n '/finger_up/q;p')
finger_up 1
tap 375 450
delay 1000
keypress P
wait_log 5000 tsdrag: at 
tap 375 450
wait_log 5000 tsdrag: pressed"
sed -n 2p "$t/flick.out" | grep -q "^at " && sed -n 3p "$t/flick.out" | grep -q "^pressed " ||
	fail "a tap on a gliding view: $(tr '\n' ';' < "$t/flick.out")"
read -r _ f0 _ < <(sed -n 1p "$t/flick.out")
read -r _ f1 _ < <(sed -n 2p "$t/flick.out")
[ "$f1" -lt $((f0 - 50)) ] || fail "the flick did not scroll ($f0, then $f1)"
echo "ok: a tap on a view gliding from a flick presses nothing ($f0 to $f1), the next presses"
# A flick, and at once a drag up from where it began: the view follows the
# second finger and glides after it (a drag during a glide froze 5 px in,
# the view its own drag element)
run reflick "$(drag 375 450 375 250 | sed -n '/finger_up/q;p')
finger_up 1
$(drag 375 450 375 250)"
read -r _ r0 _ < <(sed -n 1p "$t/reflick.out")
read -r _ r1 _ < <(sed -n 2p "$t/reflick.out")
[ -n "$r1" ] && [ "$r1" -lt $((r0 - 300)) ] || fail "a drag during a glide: the view at $r0, then $r1"
grep -q pressed "$t/reflick.out" && fail "a drag during a glide pressed: $(grep pressed "$t/reflick.out")"
echo "ok: a drag during a glide scrolls and glides on ($r0 to $r1)"
echo "PASS: a drag in a ScrollView scrolls it from wherever it began, a tap still presses, one stopping a flick does not, one during a glide scrolls"
