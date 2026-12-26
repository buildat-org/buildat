#!/bin/bash
# tier: full
# cost: ~2 min (2026-10-20)
# covers: src/client/web/index.html src/client/app.cpp src/client/preferences.h 3rdparty/Urho3D/Source/ThirdParty/SDL/src/video/emscripten/SDL_emscriptenevents.c
# [WEB_TAP_KEYBOARD]: a tap on a field focuses its stand-in input inside
# the tap's own touchend, which is when a phone's browser opens its
# on-screen keyboard. On a floorplanner server with an account, in Chrome
# as a phone (TOUCH=1): a listener the drive puts on the canvas reads
# document.activeElement right after each touchend's handlers ("after the
# tap: <id>"); the name field tapped is "text", the password "password";
# each tapped twice in a row, three rounds ([WEB_TAP_KEYBOARD_IOS]): a
# focus() inside every tap, the focused one's too, and each still focused
# and shown 10 frames on, not blurred in between;
# the page logs "a field focused in the tap" for both; then the name
# tapped with its stand-in read-only, as a read-only field (the server
# window's version) leaves it: focused in the tap editable
# ([WEB_TAP_KEYBOARD_SOMETIMES]: read-only, a phone opened no keyboard,
# and the engine's sync a frame later focused nothing anew); the name and the
# password typed into the stand-ins log in. The name as a phone's on-screen
# keyboard types it ([WEB_KEYS]):Backspace and the arrows with no code
# (Android's), the letters as Gboard's text (key code 229): "eix",
# Backspace, Left, "r", Right, "n" is "erin". The password field's tap
# drifts 20 CSS px, the name focused: a focus() in that tap still
# ([FP_TOUCH_EDIT]: a touch gone more than 10 px from where it began is a
# drag to the floor planner's panes; the page focuses a stand-in after one
# only for the field the engine has focused, which the engine does for
# this one at the touch's begin, the name's focus no help).
# [KIT_TYPE_EDITOR] Then an app made here, one multi-line field of a long
# text: a tap that stops its glide focuses no stand-in, the next tap does.
# And with a mouse and a keyboard, Tab and Shift+Tab indent in it (its
# tabSpaces), the browser's focus staying on the stand-in.
# [KIT_AI_COPY_GUIDE] And as a phone, in Chrome and (where Playwright has it)
# WebKit: a copy told as written; one the browser refuses told so, the
# page's box with a Copy button of its own, told as written once that is
# tapped; a Button named "page paste" with the page's Paste over it, the
# clipboard read in the tap and typed into the field; that refused, the box
# to paste into by hand (box_*.png, by_hand_*.png). The browser's refusals
# and its clipboard are the drive's.
#   util/web_tap_keyboard_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v "${CHROME:-google-chrome}" > /dev/null || skip "no Chrome"
[ -f "$here/web/buildat.wasm" ] || skip "no web/ (util/build_web.sh)"
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp web_tap_keyboard; t=$CHECK_TMP
trap check_cleanup EXIT
server(){ # log, extra args...
	local l=$1; shift
	start_server "$l" "STATUS Listening" 90 auto "$here/Build/bin/buildat_server" \
		-m "$here/apps/floorplanner" -D "$t/s" -C "$t/s.cache" -l 3 "$@" ||
		fail "the server ($l)"
	CHECK_PIDS+=($SERVER_PID)
}
# The account, made by a scripted client with the setup code
server "$t/s1.log"
wait_for_log "$t/s1.log" "setup code" 30 # may come after Listening
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$t/s1.log" | head -1)
[ -n "$code" ] || fail "no setup code ($t/s1.log)"
printf 'wait_log_any 20000 Joined as erin\nquit\n' > "$t/seq"
BUILDAT_FP_NAME=erin BUILDAT_FP_PASSWORD=rightpass123 BUILDAT_FP_CREATE=1 \
BUILDAT_FP_CODE=$code run_client 40 "$t/mk.log" timeout 40 \
	"$here/Build/bin/buildat" -o launch_ui=launch_menu -s 127.0.0.1:$SERVER_PORT \
	-D "$t/mk" -C "$t/mk.cache" -w 640x480 -u 1 -l 3 -o sound_mute=1 -c @"$t/seq" ||
	fail "the account's client ($t/mk.log): $(grep -a "Command sequence failed" "$t/mk.log" | tail -1)"
kill $SERVER_PID; wait $SERVER_PID 2>/dev/null
server "$t/s2.log" -W "$here/web"
# The name field and the password, tapped where the client finds them
# ([WEB_TAP_CHECKS_DRIFT]: fixed pixels missed by a few as the page moved):
# the LineEdit nearest each of these CSS pixels in web_drive's 1200x800
read nx ny <<< "${FIELD_NAME:-600 345}"
read px py <<< "${FIELD_PASS:-600 454}"
name="\"LineEdit\", \"*\", $nx, $ny"
pass="\"LineEdit\", \"*\", $px, $py"
# [WEB_TAP_KEYBOARD_IOS] And 10 frames on: what has the focus, whether the
# tapped stand-in is still shown, and its blurs in between (iOS closes the
# keyboard on a blur, and opens none for the engine's later focus)
watch="document.querySelector('canvas').addEventListener('touchend', function(){ var e = document.activeElement, b = 0, n = 0, h = function(){ b++; }; window.inTap = 0; console.log('in the tap: ' + (e.id || e.tagName)); if(!window.tenOn) return; e.addEventListener('blur', h); (function f(){ if(++n < 10) return requestAnimationFrame(f); e.removeEventListener('blur', h); console.log('ten frames on: ' + (document.activeElement.id || document.activeElement.tagName) + ' ' + e.style.display + ', ' + b + ' blurs'); })(); }); 'watching'"
# And a focus() inside each tap, also on a stand-in that has the focus
# already: iOS opens its keyboard only for a focus in the tap, and the
# login window's own focus on the name came from a frame
watch="window.inTap = 0; document.addEventListener('touchend', function(){ window.inTap = 1; }, true); var fo = HTMLElement.prototype.focus; HTMLElement.prototype.focus = function(o){ if(window.inTap && window.tenOn) console.log('focus() in the tap: ' + this.id + (this.readOnly ? ' read-only' : '')); return fo.call(this, o); }; $watch"
# The tester got a keyboard after tapping for a while: each field tapped
# twice in a row, three rounds
taps=""
for i in 1 2 3; do
	for xy in "$name" "$name" "$pass" "$pass"; do
		taps="$taps [\"tap\", $xy], [\"waitlog\", \"ten frames on: \", 5], [\"wait\", 200],"
	done
done
cat > "$t/steps.json" <<J
[
 ["nav", "\${URL}"],
 ["waitlog", "hello: Starport", 60], ["wait", 2000],
 ["eval", "$watch"],
 ["tap", 20, 780], ["wait", 500],
 ["shot", "$t/login.png"],
 ["eval", "window.tenOn = true; 'on'"],
$taps
 ["eval", "document.getElementById('text').readOnly = true; 'as a read-only field left it'"],
 ["tap", $name], ["waitlog", "in the tap: ", 5], ["wait", 500],
 ["vkey", "e"], ["frames", 2], ["vkey", "i"], ["frames", 2], ["vkey", "x"], ["frames", 2],
 ["vkey", "Backspace"], ["frames", 2], ["vkey", "Left"], ["frames", 2],
 ["vkey", "r"], ["frames", 2], ["vkey", "Right"], ["frames", 2], ["vkey", "n"], ["frames", 3],
 ["eval", "'the name: ' + document.getElementById('text').value"],
 ["drag_by", $pass, 20, 0], ["waitlog", "in the tap: ", 5], ["wait", 500],
 ["type", "rightpass123"], ["key", "Enter"],
 ["waitlog", "Joined as erin", 30]
]
J
TOUCH=1 WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" "$here/util/web_drive.sh" chrome \
	floorplanner "$t/steps.json" "$t/drive" > "$t/drive.txt" 2>&1; drove=$?
typed=$(grep -ao 'eval: "the name: [^"]*' "$t/drive.txt" | sed 's/.*name: //')
echo "the name the on-screen keyboard typed: $typed"
[ "$typed" = erin ] || fail "the on-screen keyboard typed '$typed', not 'erin' ($t/drive.txt)"
[ $drove = 0 ] || fail "the drive: $(tail -2 "$t/drive.txt") ($t/drive/page.log)"
after=$(grep -ao "^in the tap: [A-Za-z]*" "$t/drive/page.log" | sed 's/in the tap: //' | tail -2 | tr '\n' ' ')
echo "focused in the taps: $after"
on=$(grep -a "^ten frames on: " "$t/drive/page.log" | sed 's/ten frames on: //' | head -12 | sort | uniq -c | tr -s ' ' | tr '\n' ';')
echo "10 frames on: $on"
[ "$on" = " 6 password block, 0 blurs; 6 text block, 0 blurs;" ] ||
	fail "a tapped stand-in not kept 10 frames: $on ($t/drive/page.log)"
in=$(grep -a "^focus() in the tap: " "$t/drive/page.log" | sed 's/focus() in the tap: //' | head -12 | tr '\n' ' ')
echo "focus() in the taps: $in"
[ "$in" = "$(printf 'text text password password %.0s' 1 2 3)" ] ||
	fail "a tap without a focus() in it: $in ($t/drive/page.log)"
ro=$(grep -a "^focus() in the tap: " "$t/drive/page.log" | sed -n 13p)
[ "$ro" = "focus() in the tap: text" ] ||
	fail "the tap after a read-only field: '$ro', not a focus on an editable stand-in ($t/drive/page.log)"
drift=$(grep -a "^focus() in the tap: " "$t/drive/page.log" | sed -n 14p)
[ "$drift" = "focus() in the tap: password" ] ||
	fail "the password's tap drifted 20 px: '$drift', no focus() in the tap ($t/drive/page.log)"
[ "$after" = "text password " ] || fail "the stand-ins not focused in the taps: $after ($t/drive/page.log)"
[ $(grep -ac "a field focused in the tap: \(text\|password\)" "$t/drive/page.log") -ge 2 ] ||
	fail "no \"a field focused in the tap\" ($t/drive/page.log)"
kill $SERVER_PID; wait $SERVER_PID 2>/dev/null
a=$t/longfield
mkdir -p "$a/main/client_lua"
echo '{"kind": "app", "name": "longfield", "version": "0.1.0", "engine_api": 2}' > "$a/meta.json"
echo '{"engine_api": 2, "disable_cpp": true, "client_main": "init.lua", "dependencies": [{"module": "network"}, {"module": "client_lua"}, {"module": "client_data"}]}' > "$a/main/meta.json"
cat > "$a/main/client_lua/init.lua" <<'L'
local log = buildat.Logger("longfield")
local magic = require("buildat/core/urho3d")
local root = magic.ui.root
root.defaultStyle = magic.cache:GetResource("XMLFile", "ui_utils/res/style.xml")
local win = root:CreateChild("UIElement")
win:SetFixedSize(root.width, root.height)
local f = win:CreateChild("LineEdit")
f:SetStyleAuto()
f.multiLine, f.textSelectable, f.tabSpaces = true, true, 4
f:SetPosition(0, 0)
f:SetFixedSize(math.floor(root.width / 2), root.height - 10)
f:SetText(("line\n"):rep(500))
f.cursorPosition = 0
local y, moved = 0, false
magic.SubscribeToEvent("Update", function()
	moved, y = f.childOffset.y ~= y, f.childOffset.y
end)
magic.SubscribeToEvent("TouchBegin", function()
	log:info("longfield: a touch, gliding " .. tostring(moved))
end)
magic.SubscribeToEvent("KeyDown", function(_, d)
	if d:GetInt("Key") == magic.KEY_F7 then
		log:info(("longfield: %q caret %d focus %s"):format(f.text:sub(1, 8):gsub("\n", "|"),
				f.cursorPosition, tostring(f:HasFocus())))
	end
end)
local ui_utils = require("buildat/extension/ui_utils")
for i, name in ipairs({"copy it", "page paste"}) do
	local b = win:CreateChild("Button")
	b:SetStyleAuto()
	b:SetName(name)
	b:SetPosition(math.floor(root.width / 2) + 10, root.height - 60 * i)
	b:SetFixedSize(100, 44)
	magic.SubscribeToEvent(b, "Released", function()
		if name == "copy it" then
			ui_utils.copy("a text", function(ok)
				log:info("longfield: copied " .. tostring(ok))
			end)
		end
	end)
end
magic.SubscribeToEvent(f, "TextChanged", function()
	log:info(("longfield: now %q"):format(f.text:sub(1, 20):gsub("\n", "|")))
end)
log:info("longfield: ready")
L
start_server "$t/s3.log" "STATUS Listening" 90 auto "$here/Build/bin/buildat_server" \
	-m "$a" -D "$t/s3" -C "$t/s.cache" -l 3 -W "$here/web" || fail "the field's server ($t/s3.log)"
CHECK_PIDS+=($SERVER_PID)
cat > "$t/glide.json" <<J
[
 ["nav", "\${URL}"], ["waitlog", "longfield: ready", 60], ["wait", 1000],
 ["touch", "touchStart", [[200, 780, 1]]], ["frames", 2], ["touch", "touchMove", [[200, 500, 1]]], ["frames", 2],
 ["touch", "touchMove", [[200, 200, 1]]], ["frames", 2], ["touch", "touchMove", [[200, 10, 1]]],
 ["touch", "touchEnd", []], ["frames", 2], ["tap", 200, 400],
 ["waitlog", "longfield: a touch, gliding true", 5], ["frames", 15],
 ["eval", "console.log('the glide stopped, the focus on ' + (document.activeElement.id || 'nothing')); 1"],
 ["tap", 200, 400], ["waitlog", "a field focused in the tap: text", 5], ["frames", 15],
 ["eval", "console.log('tapped, the focus on ' + (document.activeElement.id || 'nothing')); 1"]
]
J
cat > "$t/tab.json" <<J
[
 ["nav", "\${URL}"], ["waitlog", "longfield: ready", 60], ["wait", 1000],
 ["click", 20, 20], ["frames", 5], ["key", "Home"], ["frames", 5],
 ["key", "Tab"], ["frames", 5], ["key", "F7"], ["waitlog", "longfield: .* focus", 5],
 ["eval", "console.log('Tab: the focus on ' + (document.activeElement.id || 'nothing')); 1"],
 ["chord", "Shift+Tab"], ["frames", 5], ["key", "F7"], ["waitlog", "longfield: .* focus", 5],
 ["eval", "console.log('Shift+Tab: the focus on ' + (document.activeElement.id || 'nothing')); 1"],
 ["shot", "$t/tab.png"]
]
J
for k in glide tab; do
	TOUCH=$([ $k = glide ] && echo 1) WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" \
		"$here/util/web_drive.sh" chrome longfield "$t/$k.json" "$t/$k" > "$t/$k.txt" 2>&1 ||
		fail "the $k drive: $(tail -2 "$t/$k.txt") ($t/$k/page.log)"
done
log=$t/glide/page.log
grep -aq "the glide stopped, the focus on text" "$log" || [ "$(grep -ac "focused in the tap" "$log")" != 1 ] &&
	fail "a tap that stops a glide focused the stand-in ($log)"
grep -aq "tapped, the focus on text" "$log" || fail "the tap after the glide: no stand-in focused ($log)"
echo "ok: a tap that stops a field's glide opens no keyboard, the next does"
tabs=$(grep -ao 'longfield: ".*\|[a-zA-Z+]*Tab: the focus on .*' "$t/tab/page.log" | sed 's/longfield: //' | tr '\n' ';')
[ "$tabs" = '"    line" caret 4 focus true;Tab: the focus on text;"line|lin" caret 0 focus true;Shift+Tab: the focus on text;' ] ||
	fail "Tab in a field in a desktop browser: $tabs ($t/tab.png)"
echo "ok: Tab and Shift+Tab indent in it, the browser's focus kept"
# (the page's box is at its top left: its Copy at 60,150)
box="var c = document.getElementById('clip'); console.log('the box: ' + c.style.display + ': ' + c.textContent); 1"
cat > "$t/clip.json" <<J
[
 ["nav", "\${URL}"], ["waitlog", "longfield: ready", 60], ["wait", 1000],
 ["tap", "Button", "copy it"], ["waitlog", "longfield: copied true", 5],
 ["eval", "document.execCommand = function(){ return false; }; navigator.clipboard.writeText = function(){ return Promise.reject(new Error('not in a tap')); }; 1"],
 ["tap", "Button", "copy it"], ["waitlog", "longfield: copied false", 5],
 ["eval", "$box"], ["shot", "\${OUT}/box.png"],
 ["eval", "navigator.clipboard.writeText = function(t){ console.log('written: ' + t); return Promise.resolve(); }; 1"],
 ["tap", 60, 150], ["waitlog", "longfield: copied true", 5], ["eval", "$box"],
 ["eval", "navigator.clipboard.readText = function(){ return Promise.resolve('one\\\\r\\\\ntwo '); }; 1"],
 ["shot", "\${OUT}/paste.png"],
 ["tap", "Button", "page paste"], ["waitlog", "longfield: now \"one.two ", 5],
 ["eval", "navigator.clipboard.readText = function(){ return Promise.reject(new Error('no')); }; 1"],
 ["tap", "Button", "page paste"], ["wait", 300], ["eval", "$box"], ["shot", "\${OUT}/by_hand.png"],
 ["eval", "var x = document.querySelector('#clip textarea'); x.value = 'by hand '; x.dispatchEvent(new Event('input')); 1"],
 ["waitlog", "longfield: now \"one.two by hand ", 5], ["eval", "$box"]
]
J
browsers=chrome
[ -d "${PLAYWRIGHT_NODE:-$HOME/.local/share/playwright-node}/node_modules" ] && browsers="chrome webkit"
for k in $browsers; do
	TOUCH=1 WEB_DRIVE_VIEWPORT=412x700 WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" \
		PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS=1 "$here/util/web_drive.sh" $k longfield \
		"$t/clip.json" "$t/clip_$k" > "$t/clip_$k.txt" 2>&1 ||
		fail "the clipboard's drive in $k: $(tail -2 "$t/clip_$k.txt") ($t/clip_$k/page.log)"
	log=$t/clip_$k/page.log
	boxes=$(grep -ao "the box: .*" "$log" | sed 's/the box: //; s/CopyClose$//' | tr '\n' ';')
	[ "$boxes" = "block: Not copied yet: the browser wants one more tap.;none: Not copied yet: the browser wants one more tap.;block: The browser did not let the page paste. Hold a finger on this box, then choose Paste.;none: The browser did not let the page paste. Hold a finger on this box, then choose Paste.;" ] ||
		fail "the page's box in $k: $boxes ($log)"
	grep -aq "written: a text" "$log" || fail "the box's Copy in $k wrote nothing ($log)"
	mv "$t/clip_$k/box.png" "$t/box_$k.png"; mv "$t/clip_$k/by_hand.png" "$t/by_hand_$k.png"
	echo "ok: a copy and a paste, each refused and then by the page's box, in $k"
done
echo "PASS: a tap on a field focuses its stand-in in the tap's own event and keeps it 10 frames on, unblurred; the login typed through them; a tap that stops a long field's glide focuses none; Tab indents in it"
