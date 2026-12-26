#!/bin/bash
# tier: quick
# ci
# cost: ~30 s (2026-12-02)
# covers: 3rdparty/Urho3D/Source/Urho3D/UI/ScrollView.cpp 3rdparty/Urho3D/Source/Urho3D/UI/LineEdit.cpp 3rdparty/Urho3D/Source/Urho3D/UI/Slider.cpp extensions/launch_menu/preferences.lua extensions/ui_utils/text_field.lua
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
# [KIT_TYPE_EDITOR] A multi-line field (F opens the page, L logs it): a
# drag scrolls its text, gliding on, and gives it no focus; a tap puts the
# caret and the focus there; a long press selects the word and a drag of it
# selects on; a field whose text fits lets the view around it scroll; its
# scroll bar (ui_utils.text_bar) is taken by a finger off its knob, which
# is no shorter than 32; a glide ends with the text it scrolled. What a
# script sets out of step with the field (F3 to F7: tabSpaces of 2^32 - 1,
# another text and a selection in its Text element, a text shortened as it
# changes) reads and writes nothing out of bounds: Tab, Shift+Tab and
# Ctrl+Left clamp to the field's own text. ui_utils.code_field in luajit
# alone, first: the colours of a line with letters past ASCII, a 32 KB line
# in time at a key, one field's error leaving the others' colours.
#   util/touch_scroll_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
check_tmp touch_scroll; t=$CHECK_TMP
trap check_cleanup EXIT
cat > "$t/code_field.lua" <<'L'
local update
local magic = {
	Color = function(...) return {...} end,
	SubscribeToEvent = function(_, f) update = f return 1 end,
	UnsubscribeFromEvent = function() update = nil end,
}
local said = {}
local log = {info = function() end, warning = function(_, s) said[#said + 1] = s end}
local M = {safe = {}}
dofile(arg[1])(M, magic, log)
local function field(text)
	local f = {text = text, visible = true, height = 100, cursorPosition = 0, r = {}}
	f.textElement = {ClearColorRanges = function() f.r = {} end,
		AddColorRange = function(_, a, n) f.r[#f.r + 1] = a .. "+" .. n end}
	function f:GetText() return self.text end
	function f:GetCharsShown() return {x = 0, y = 10} end
	return f
end
local a = field("x\nlocal ä = 'ö' -- å\nreturn 1")
M.safe.code_field(a)
update()
assert(table.concat(a.r, " ") == "2+5 12+3 16+4 21+6 28+1", table.concat(a.r, " "))
for _, part in ipairs({"x=1 ", "ä=1 "}) do
	local f = field(part:rep(math.floor(32768 / #part)))
	M.safe.code_field(f)
	update()
	assert(#f.r > 1000, #f.r)
	f.text = f.text .. "y"
	local t = os.clock()
	update()
	t = os.clock() - t
	assert(t < 0.5, "a key in a 32 KB line of " .. part .. "took " .. t .. " s")
	print(("ok: a key in a 32 KB line of %s: %.1f ms, %d ranges"):format(part, t * 1000, #f.r))
end
local b = field("local")
b.GetCharsShown = function() error("broken") end
M.safe.code_field(b)
a.text = "nil"
update()
assert(#said == 1 and said[1]:find("broken"), #said)
assert(a.r[1] == "0+3", "one field's error stopped another's colours")
update = nil -- (a left game's end)
M.safe.fields_tick()
a.text = " nil"
update()
assert(#said == 1 and a.r[1] == "1+3")
print("ok: one field's error stops its own colours only, and fields_tick() goes on after a left game")
L
luajit "$t/code_field.lua" "$here/extensions/ui_utils/text_field.lua" ||
	fail "ui_utils.code_field in luajit"
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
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
	elseif k == magic.KEY_F then
		local root = magic.ui.root
		root.defaultStyle = magic.cache:GetResource("XMLFile", "ui_utils/res/style.xml")
		local function field(parent, n)
			local f = parent:CreateChild("LineEdit")
			f:SetStyleAuto()
			f.multiLine, f.textSelectable = true, true
			local t = {}
			for i = 1, n do
				t[i] = string.format("line %03d of the text", i)
			end
			f:SetText(table.concat(t, "\n"))
			f.cursorPosition = 0
			return f
		end
		rows.f = field(root, 100)
		rows.f:SetPosition(10, 10)
		rows.f:SetFixedSize(300, 180)
		rows.b = require("buildat/extension/ui_utils").text_bar(root, rows.f, "text")
		rows.b:SetPosition(312, 10)
		rows.b:SetFixedHeight(180)
		local v = root:CreateChild("ScrollView")
		v:SetStyleAuto()
		v:SetPosition(10, 200)
		v:SetFixedSize(300, 90)
		local body = v:CreateChild("UIElement")
		body:SetFixedSize(270, 400)
		field(body, 2):SetFixedSize(270, 80)
		v.contentElement = body
		rows.v = v
		log:info("tsdrag: page")
		magic.SubscribeToEvent(rows.f, "TextChanged", function()
			if rows.shorten then
				rows.shorten = nil
				rows.f.text = "a"
			end
		end)
	elseif k == magic.KEY_I then
		rows.b:Remove() -- (following the field, it has the frames drawn)
		rows.b = nil
		local y, at, gap = 0, buildat.get_time_us(), 0
		magic.SubscribeToEvent("Update", function()
			buildat.idle(true)
			-- What the frame before this one moved, and how long after its last
			local now, y1 = buildat.get_time_us(), -rows.f.childOffset.y
			if y1 ~= y and gap > 200000 then
				log:info("tsdrag: moved on after a rest, " .. y .. " to " .. y1)
			end
			y, at, gap = y1, now, now - at
		end)
		log:info("tsdrag: idle")
	elseif k == magic.KEY_F2 then
		rows.f.text = "short"
	elseif k == magic.KEY_F3 then
		local f = rows.f
		f.text, f.tabSpaces = "abc", 4294967295
		f:SetFocus(true)
		log:info("tsdrag: tabSpaces " .. f.tabSpaces)
	elseif k == magic.KEY_F4 then
		rows.f.textElement.text = ("x"):rep(100000)
		rows.f.textElement:SetSelection(50000, 10)
	elseif k == magic.KEY_F5 then
		rows.f.textElement.text = ("\n"):rep(100000)
		rows.f.textElement:SetSelection(1, 99999)
	elseif k == magic.KEY_F6 then
		rows.f.text = "abc\ndef"
		rows.f.textElement:SetSelection(0, 7)
		rows.shorten = true
	elseif k == magic.KEY_F7 then
		log:info("tsdrag: text " .. string.format("%q", rows.f.text):gsub("\\?\n", "|") ..
				" " .. rows.f.cursorPosition)
	elseif k == magic.KEY_L then
		local f, t = rows.f, rows.f.textElement
		log:info("tsdrag: field " .. 0 - f.childOffset.y .. " caret " ..
				f.cursorPosition .. " sel " .. t.selectionStart .. " " ..
				t.selectionLength .. " focus " .. tostring(f:HasFocus()) ..
				" view " .. rows.v.viewPosition.y ..
				" knob " .. (rows.b and rows.b.slider.knob.height or 0))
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
# The multi-line field at window pixels (20, 20) to (620, 380), the view
# with the one that fits at (20, 400) to (620, 580)
look="keypress L
wait_log 5000 tsdrag: field "
fdrag(){ drag "$@" | sed '/^delay 1000$/d;/^keypress P$/,$d'; }
open="wait_log_any 30000 tsdrag: ready
delay 500
keypress F
wait_log 5000 tsdrag: page
delay 300
$look"
# [SCROLL_GLIDE_IDLE] In a client that draws only on a change, a hard flick's
# glide in a field with no bar goes on past the 0.5 s drawn after an input: it
# is not left where that ended, to jump on in the next frame some seconds later
run idle "keypress I
wait_log 5000 tsdrag: idle
finger_down 1 300 340
frames 1
$(for y in 272 204 136 68; do echo "finger_move 1 300 $y"; echo "frames 1"; done)
finger_up 1
wait_log_absent 2500 nothing at all
$look
frames 3"
grep -aq "tsdrag: moved on" "$t/idle.log" &&
	fail "a field flicked in an idle client: $(grep -a "tsdrag: moved on" "$t/idle.log" | head -1) ($t/idle.log)"
i0=$(grep -a "tsdrag: field [0-9]" "$t/idle.log" | sed -n '2s/.*tsdrag: field \([0-9]*\).*/\1/p')
[ "${i0:-0}" -gt 300 ] || fail "a field flicked in an idle client: at ${i0:-?} ($t/idle.log)"
echo "ok: the glide of a field with no bar comes to its rest in an idle client ($i0)"
sed_field(){ grep -a "tsdrag: field [0-9]" "$t/field.log" | sed 's/.*tsdrag: field //' | sed -n "$1p"; }
run field "$(fdrag 300 360 300 60)
$look
delay 900
$look
tap 200 200
delay 100
$look
finger_down 1 60 100
delay 700
finger_move 1 60 102
delay 100
$look
finger_move 1 60 300
delay 100
screenshot $t/field.png
finger_up 1
delay 100
$look
$(fdrag 200 460 200 410)
delay 900
$look
$(fdrag 640 250 640 330)
$look
screenshot $t/bar.png"
read -r a0 _ _ _ _ _ _ _ _ v0 _ < <(sed_field 1)
read -r a1 _ _ _ _ _ _ ff1 _ < <(sed_field 2)
read -r a2 _ c2 _ _ n2 _ ff2 _ < <(sed_field 3)
read -r a3 _ c3 _ _ n3 _ ff3 _ < <(sed_field 4)
read -r a4 _ c4 _ _ n4 _ ff4 _ < <(sed_field 5)
read -r a5 _ c5 _ _ n5 _ ff5 _ < <(sed_field 6)
read -r a6 _ c6 _ _ n6 _ ff6 _ v6 _ < <(sed_field 7)
read -r a7 _ _ _ _ _ _ _ _ _ _ knob < <(sed_field 8)
said=$(for i in 1 2 3 4 5 6 7 8; do sed_field $i; done | tr '\n' ';')
[ -n "${knob:-}" ] || fail "field: not all read ($t/field.log): $said"
[ "$a0" = 0 ] && [ "$a1" -ge 40 ] && [ "$a2" -gt "$a1" ] || fail "a drag in a field did not scroll and glide: $said"
[ "$ff2" = false ] && [ "$c2" = 0 ] || fail "a drag in a field took the focus or moved the caret: $said"
[ "$ff3" = true ] && [ "$c3" -gt 20 ] && [ "$n3" = 0 ] && [ "$a3" = "$a2" ] || fail "a tap in a field: $said"
[ "$n4" = 4 ] && [ "$a4" = "$a2" ] || fail "a long press selected no word: $said"
[ "$n5" -gt 40 ] && [ "$a5" = "$a2" ] || fail "its drag did not select on: $said"
[ "$v0" = 0 ] && [ "$v6" -gt 20 ] && [ "$a6" = "$a5" ] || fail "a field that fits held the view around it: $said"
echo "ok: a multi-line field scrolls by a drag ($a1, gliding to $a2) with no focus, a tap puts the caret ($c3), a long press selects a word, its drag $n5 characters ($t/field.png); one that fits lets the view scroll ($v6)"
# (100 lines are some 3000 px: 80 of the bar's 360 are 700 of them, and
# the knob under the finger from the press on is past the middle)
[ "$a7" -gt 1500 ] && [ "$knob" -ge 32 ] || fail "the bar by a finger off its knob: $said"
echo "ok: its bar by a finger off the knob ($a6 to $a7), the knob $knob long"
# Texts and numbers a script sets out of step with the field. (The delay is
# the glide's time to go on after its text went.)
text="keypress F7
wait_log 5000 tsdrag: text "
run odd "$(fdrag 300 360 300 60)
keypress F2
delay 200
$look
keypress F3
wait_log 5000 tsdrag: tabSpaces
keypress Tab
$text
keypress F4
keypress Tab
$text
keypress F5
keydown Shift
keypress Tab
keyup Shift
$text
keypress F5
keypress Tab
$text
keypress F4
keypress Down
keydown Ctrl
keypress Left
keyup Ctrl
$text
keypress F6
keypress Tab
keydown Ctrl
keypress Left
keyup Ctrl
$text"
odd=$(grep -a "tsdrag: \(tabSpaces\|text\|field [0-9]\)" "$t/odd.log" | grep -v wait_log |
	sed 's/.*tsdrag: //; s/ sel .*//' | sed 1d | tr '\n' ';')
sp=$(printf '%16s' "")
# (F4's Tab at the text's end, column 16; F5's Shift+Tab nothing to take;
# F5's Tab in place of all but the first character; F6's of the "a")
want="field 0 caret 5;tabSpaces 16;text \"abc${sp:3}\" 16;text \"abc${sp:3}$sp\" 32;"
want="${want}text \"abc${sp:3}$sp\" 32;text \"a${sp:1}\" 16;text \"a${sp:1}\" 0;text \"a\" 0;"
[ "$odd" = "$want" ] || fail "a field set out of step: $odd, not $want ($t/odd.log)"
echo "ok: a text shorter than its glide, a tabSpaces of 2^32 - 1 and another text in the Text element clamp to the field's own"
echo "PASS: a drag in a ScrollView scrolls it from wherever it began, a tap still presses, one stopping a flick does not, one during a glide scrolls; a multi-line field scrolls, takes the caret and selects by finger"
