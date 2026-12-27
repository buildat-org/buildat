#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~2 min (2026-11-15)
# covers: builtin/kit/kit.cpp builtin/kit/kit_symmetry_copies.h builtin/kit/kit_entity_json.h builtin/kit/kit_packages.h builtin/kit/kit_origins.h builtin/kit/box/box.c builtin/kit/kit_agents_types.h builtin/kit/client_lua/editor.lua builtin/kit/client_lua/module.lua builtin/kit/client_lua/field_entry.lua src/impl/aitta.cpp apps/workbench/main/main.cpp 3rdparty/Urho3D/Source/Urho3D/UI/LineEdit.h
# [KIT_CUSTOM_TYPES] A project's own types, local/<name>, on Workbench; one
# server, kitboss (the admin) and kitbob on a headless weston's Xwayland of the check's
# own (its clipboard carries the agent token):
#   -1. [KIT_AI_COPY_GUIDE] what editor.lua's NT.ai_parts() takes out of a
#      chat's answer: a table of answers, by luajit;
#   0. a template carrying its own types (types/lamp.lua with a client part,
#      types/chair.lua, a seat whose movement says its version in s.jumps)
#      packed and installed (`buildat aitta pack`, `install`); one with a
#      types/ name that is not plain, one using a local/ type it lacks and
#      one with a link in types/, refused at pack;
#   1. New from it: its types imported, the lamp's client part run;
#   2. the editor's "New type...": the name typed, Save, the type in the
#      palette and armed (new_type.png, palette.png); [KIT_TYPE_EDITOR]
#      before it, each starter by Check (nothing saved), a file typed whose
#      error's line gets the caret, Tab's four spaces in it (error.png);
#   2b. [KIT_AI_COPY_GUIDE] the AI chat's page: the guide copied has the
#      format, the game's own types and the wish, no player's name; an answer
#      with prose and fences pasted: a broken one refused by Check, its error
#      copied, a right one with a client part checked and saved (ai.png,
#      ai_error.png); one pasted over the code, and the old code put back
#      (code_error.png); placed at the end and put again (ai_replace.png), its
#      client part reads the state in its on_add;
#   3. an agent's token by My account, then the MCP tools: list_types and the
#      guide say custom; get_type round-trips the template's files and reads
#      Kit's, not the app's own (workbench/secret, BUILDAT_WORKBENCH_TYPES);
#      names, sizes and bytecode refused; a type of 6 KB (past the
#      edit packet's 4096 bytes) put, placed, linked from a timer and Run;
#      put again while Running: its count kept, the new on_input counting;
#      a syntax error, a load error and a broken client part refused with
#      their errors while the version before counts on (said in the
#      entity's Log); [KIT_DRAFT_TYPES] put_type and edit_type with check: true
#      change nothing; the lamp's client part changed, the client's swap
#      seen; undo puts the version before back;
#   4. "Edit type" on that 6 KB one in the inspector: read and saved over
#      kit:type (edit_type.png); [KIT_CRAG_PLAYTEST_1] the dialog the whole
#      window, the wheel over the server part scrolling its text at kitboss's
#      editor text of 80 % (edit_type_wheel.png); [KIT_TYPE_EDITOR] its
#      keywords, strings and comments in colours; "View source" of the
#      kit/timer: its file, no Save (view_source.png), a copy made of it;
#   5. the chair used: the client's body steps with version 1, the agent
#      puts version 2, the body steps with it (the client takes the new
#      movement) and the server says the entity reloaded; the chair in
#      kit/controls' movement list;
#   6. delete_type refused while in use, then done; a define that never
#      ends refused (the box's budget), the agent's next put held back, the
#      server and the other types fine;
#   7. kitbob, no builder (registration open): his kit:type put and get
#      refused, and his agent's token gets no put_type, get_type or
#      delete_type.
# kitboss's editor text at its default 80 %, a fractional font size.
# Screenshots, kept with KEEP_TMP=1: $t/new_type.png, $t/palette.png,
# $t/edit_type.png, $t/edit_type_wheel.png
#   util/kit_custom_types_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xclip luajit; do
	command -v $c > /dev/null || skip "no $c"
done
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_custom_types; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_JOIN_PASSWORD=checkpass12
check_build
b="$here/Build/bin/buildat"

# -1. A chat's answer to its parts: S and C stand for the two files
cat > "$t/parts.lua" <<'EOF'
local src = io.open(arg[1]):read("*a")
NT = {}
for _, name in ipairs({"ai_fenced", "ai_parts"}) do
	local at = assert(src:find("function NT." .. name .. "(", 1, true), name)
	assert(loadstring(src:sub(at, (src:find("\nend\n", at, true)) + 4)))()
end
local S = "-- name: x\nreturn {\n    version = 1,\n}\n"
local C = "local kit = require(\"buildat/module/kit\")\nreturn {\n" ..
		"    on_add = function(e) end,\n}\n"
local D = "return {\n    on_state = function(e, key) end,\n}\n"
local M = "-- CLIENT PART\n"
local F, E = "```lua\n", "```\n"
local LONG = "--[[ As in:\n```\nreturn 1\n```\n]]\n" .. S
local HEAD = "-- CLIENT PART (below): draws it\n" .. S
for i, c in ipairs({
	-- what, the answer, the server part (nil: no code), the client part
	{"fenced, prose round it", "Sure!\n\n" .. F .. S .. E .. "\nIt should return.\n", S},
	{"no fence", "Here it is:\n" .. S .. "Good luck, and return any time.\n", S},
	{"both in one block", F .. S .. M .. C .. E, S, C},
	{"both, no fence", S .. M .. C, S, C},
	{"two blocks", F .. S .. E .. "and\n" .. F .. C .. E, S, C},
	{"two, by the line", F .. S .. E .. F .. M .. D .. E, S, D},
	{"two, by a handler", F .. S .. E .. F .. D .. E, S, D},
	{"a second that is neither", F .. S .. E .. F .. "return 2\n" .. E, S},
	{"only a client part", F .. C .. E, "", C},
	{"only one, by the line", F .. M .. D .. E, "", D},
	{"CRLF", (("Hi\n" .. F .. S .. M .. C .. E):gsub("\n", "\r\n")), S, C},
	{"a snippet first", F .. "    return c.state.n\n" .. E .. "so\n" .. F .. S .. E, S},
	{"a fence in a comment", LONG, LONG},
	{"a ruler before the fence", "---\n" .. F .. S .. E, S},
	{"(each screen)", F .. S .. "-- CLIENT PART (each screen)\n" .. C .. E, S, C},
	{"=== CLIENT PART ===", F .. S .. "-- === Client part ===\n" .. C .. E, S, C},
	{"the line named in the head", F .. HEAD .. M .. C .. E, HEAD, C},
	{"a comment that is not it", F .. "-- client part needs none\n" .. S .. E,
			"-- client part needs none\n" .. S},
	{"no closing fence", F .. S, S .. "\n"},
	{"no code", "I cannot do that.\n"},
	{"blank lines in bulk", F .. S .. ("\n"):rep(200000) .. M .. C .. E,
			S .. ("\n"):rep(200000), C},
	{"dashes and spaces in bulk", F .. S .. ("-"):rep(200000) .. "\n" ..
			(" "):rep(200000) .. "\n" .. M .. C .. E, S .. ("-"):rep(200000) ..
			"\n" .. (" "):rep(200000) .. "\n", C},
}) do
	local t0 = os.clock()
	local s, cl = NT.ai_parts(c[2])
	local took = os.clock() - t0
	assert(s == c[3], c[1] .. ": the server part: " .. tostring(s):sub(1, 300))
	assert(cl == c[4], c[1] .. ": the client part: " .. tostring(cl):sub(1, 300))
	assert(took < 1, c[1] .. ": " .. took .. " s")
end
assert(not NT.ai_fenced(LONG) and NT.ai_fenced("Hi\n" .. F .. S .. E))
print("ok: a chat's answer to its parts, 22 of them")
EOF
luajit "$t/parts.lua" "$here/builtin/kit/client_lua/editor.lua" || fail "NT.ai_parts"
# 0. The template, its types; packed and installed
d0=$t/tmpl/custom_types
mkdir -p "$d0/types"
cat > "$d0/meta.json" <<'EOF'
{
	"kind": "template",
	"author": "checker",
	"name": "custom_types",
	"title": "Custom types check",
	"version": "1.0.0",
	"engine_api": 2,
	"license_code": "CC0-1.0",
	"license_media": "CC0-1.0",
	"description": "A check's: a lamp and a chair of its own."
}
EOF
echo "CC0-1.0" > "$d0/LICENSE"
cat > "$d0/composition.json" <<'EOF'
{
	"entities": [
		{"id": 2, "name": "world", "kind": "scene"},
		{"id": 3, "parent": 2, "name": "the ground", "components": [{"type": "kit/terrain", "params": {"generator": "flat", "surface": "voxels", "biome": "grassland", "decorations": false, "width": 32, "depth": 32}}]},
		{"id": 4, "parent": 2, "name": "start", "pos": [0, 1, -4], "components": [{"type": "kit/spawner", "params": {"players": true}}]},
		{"id": 5, "parent": 2, "name": "lamp", "pos": [3, 1, -4], "components": [{"type": "local/lamp"}]},
		{"id": 6, "parent": 2, "name": "chair", "pos": [0, 1, -2], "components": [{"type": "local/chair"}]},
		{"id": 7, "parent": 2, "name": "to one deleted", "pos": [12, 1, 12], "components": [{"type": "kit/teleporter", "params": {"target": 99}}]}
	]
}
EOF
cat > "$d0/types/lamp.lua" <<'EOF'
-- The template's own: a lamp with a label
return {
	version = 1,
	about = {group = "Building", what = "A lamp of the template's."},
	look = {shape = "box", size = 0.3, color = "#ffe080", text = "label"},
	state = {label = {default = "lamp", shared = true}},
}
EOF
cat > "$d0/types/lamp.client.lua" <<'EOF'
return {
	on_add = function(e)
		e:log("lamp v1 added")
	end,
}
EOF
# (its step's s.jumps: the version stepping it)
cat > "$d0/types/chair.lua" <<'EOF'
-- A seat that holds its player still
return {
	version = 1,
	about = {group = "Vehicles", what = "A chair: sit, and stay."},
	usable = true,
	seat = true,
	look = {shape = "box", size = 0.4, color = "#a06030", solid = true},
	movement = {body = {r = 0.4, h = 1}, camera = "chase"},
	step = function(s, i, dt, w, p)
		s.pos = type(s.pos) == "table" and s.pos or {0, 0, 0}
		s.jumps = 1
	end,
}
EOF
"$b" aitta keygen "$t/key" > "$t/pub" 2>/dev/null || fail "keygen"
zip=$("$b" aitta pack "$d0" "$t/key" "$t/out" 2> "$t/pack.err") || fail "the pack ($t/pack.err)"
"$b" aitta install "$zip" "$t/user" > "$t/install.txt" 2>&1 || fail "the install ($t/install.txt)"
fp=$(aitta_fp "$t/pub")
[ -f "$t/user/installed/$fp/custom_types/1.0.0/types/chair.lua" ] ||
	fail "no types/chair.lua installed ($t/install.txt)"
refused() # <dir> <what>: pack refuses it, saying <what>
{
	if "$b" aitta pack "$1" "$t/key" "$t/out_bad" > /dev/null 2> "$t/bad.err"; then
		fail "packed: $1"
	fi
	grep -qF "$2" "$t/bad.err" || fail "$1 refused, but not for \"$2\": $(cat "$t/bad.err")"
}
cp -r "$d0" "$t/bad1"
cp "$d0/types/lamp.lua" "$t/bad1/types/Lamp-2.lua"
refused "$t/bad1" "types/ holds <name>.lua and <name>.client.lua only"
cp -r "$d0" "$t/bad2"
sed -i 's|"local/chair"|"local/sofa"|' "$t/bad2/composition.json"
refused "$t/bad2" "its own, local/<name> with types/<name>.lua"
cp -r "$d0" "$t/bad3"
ln -sf "$t/key" "$t/bad3/types/lamp.lua"
refused "$t/bad3" "types/lamp.lua: not a regular file of some bytes (a link is refused)"
echo "ok: the template packed and installed with its types; the bad ones (a link too) refused"

sock=buildat-types-$$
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
cmd() { printf '%s\n' "$@" >&$FD; }
step() # <seconds> <regex in the client's log> <command>...
{
	local s=$1 re=$2 m
	shift 2
	m=$(mark "$CL")
	cmd "$@"
	await "$CL" "$m" "$s" "$re"
}
# An app's own type: listed, its file not served (an app's logic may be private)
mkdir -p "$t/user/apps/workbench/check_types"
echo 'return {version = 1, look = {shape = "box", size = 0.2}} -- secret' \
	> "$t/user/apps/workbench/check_types/secret.lua"
export BUILDAT_WORKBENCH_TYPES=$t/user/apps/workbench/check_types
start_server "$SL" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 \
	--sim-rate "$CHECK_RATE" || fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
client() # <name>: its commands from the fifo $t/<name>.cmd, its log $t/<name>.log
{
	mkfifo "$t/$1.cmd"
	sleep 900 > "$t/$1.cmd" &
	CHECK_PIDS+=($!)
	DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 BUILDAT_JOIN_NAME=kit$1 \
		timeout 600 bin/buildat -C "$t/client_cache_$1" -D "$t/cu_$1" \
		-s localhost:$SERVER_PORT -w 1024x700 -l 3 -o sound_mute=1 -c - \
		< "$t/$1.cmd" > "$t/$1.log" 2>&1 &
	CHECK_PIDS+=($!)
}
# (registration open for kitbob, who is no builder)
BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_CREATE=1 BUILDAT_TEST_EDITOR_FONT=80 \
	BUILDAT_JOIN_ADMIN="setting open_registration on" client boss
BOSS=$!
exec 3> "$t/boss.cmd"
as boss
await "$CL" 0 120 "Joined as kitboss"
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'click Button "Don'"'"'t add"'
# 1. New from the template
await "$CL" 0 30 "world_menu: the list shown"
step 10 "world_menu: the name screen shown" "frames 3" 'click Button "New game..."'
cmd "frames 3" 'click DropDownList "▼"' "delay 300" "frames 3"
step 10 "world_menu: template picked" 'click Text "Custom types check (checker, installed, unverified)"'
step 60 "kit editor: edit mode on" "frames 3" 'click Button "Create"'
await "$CL" 0 30 "player physics enabled"
await "$CL" 0 10 "kit: entity 5's client part: lamp v1 added"
for re in "The template's type local/lamp \([0-9]+ bytes\)" "The template's type local/chair " \
		"Custom types: 2" \
		"Entity 7: kit/teleporter's target was entity 99, which is not there: none"; do
	grep -aqE "$re" "$SL" || fail "no \"$re\" in $SL"
done
echo "ok: a project from the template, its types imported and run"
# 2. New type...: a name, Save; in the palette
step 10 "kit editor: the type dialog, new" "frames 3" 'click Button "type new"'
# [KIT_TYPE_EDITOR] The starters, each tried, none saved
for i in 3 2 1; do
	cmd "frames 3" "click Button \"type starter $i\""
	step 10 "kit editor: type: check local/my_type: Checked: no errors in local/my_type, nothing saved" \
		"frames 3" 'click Button "type check"'
done
grep -aq "the type local/my_type" "$SL" && fail "a Check was an edit ($SL)"
# (at a narrower dialog the parts are under tabs: the server part's shown)
type_all() # <line>...: the server part's text typed over
{
	local l first=1
	cmd "frames 3" 'click LineEdit "type source"' "frames 2" "keydown ctrl" \
		"keypress a" "keyup ctrl"
	for l; do
		[ $first = 1 ] || cmd "keypress Return"
		first=0
		cmd "text $l"
	done
}
type_all "return {" "version = = 1" "}"
step 10 "kit editor: type: the error's line 2 of the source" "frames 3" 'click Button "type check"'
grep -aqE "type: check local/my_type: Refused: .*:2:" "$CL" || fail "no error of line 2 ($CL)"
# (the caret is at the line's start: Tab puts 4 spaces before it)
cmd "frames 5" "keypress Tab" "frames 3" "screenshot $t/error.png"
step 10 "kit editor: type: check my_type, 28 bytes" 'click Button "type check"'
cmd "frames 3" 'click Button "type close"'
echo "ok: the starters and an error by Check, its line with the caret, Tab's spaces"
step 10 "kit editor: the type dialog, new" "frames 3" 'click Button "type new"'
cmd "frames 3" 'click LineEdit "type name"' "frames 2" "keydown ctrl" "keypress a" \
	"keyup ctrl" "text ui_counter" "frames 3" "screenshot $t/new_type.png"
step 10 "kit editor: type: put local/ui_counter: Saved: the type local/ui_counter put: [0-9]+ bytes" \
	'click Button "type save"'
grep -aq "An edit by kitboss: the type local/ui_counter put" "$SL" || fail "no edit of ui_counter by kitboss ($SL)"
cmd "frames 3" 'click Button "type close"' "frames 3"
m=$(mark "$CL")
cmd "$(pal_find ui_counter)"
await "$CL" "$m" 10 'kit editor: the palette for "ui_counter": 1: local/ui_counter'
step 10 "kit editor: placing local/ui_counter" 'click Button "local/ui_counter"'
cmd "frames 5" "screenshot $t/palette.png"
step 10 "kit editor: placing nothing" 'click Button "local/ui_counter"'
echo "ok: New type..., saved, in the palette"
# 2b. [KIT_AI_COPY_GUIDE] The guide for an AI chat, its answer and an error
clip_has() # <file> <text>: the clipboard into the file until it has the text
{
	local i
	for i in $(seq 50); do
		DISPLAY=$d timeout 5 xclip -selection clipboard -o > "$1" 2>/dev/null
		grep -qF "$2" "$1" && return 0
		sleep 0.2
	done
	fail "no \"$2\" on the clipboard ($1)"
}
answer() # <file> [button]: pasted as the chat's answer, and checked (or saved)
{
	DISPLAY=$d xclip -selection clipboard -i "$1" > /dev/null 2>&1
	cmd "frames 3" 'click LineEdit "ai answer"' "frames 2" "keydown ctrl" \
		"keypress a" "keypress v" "keyup ctrl" "frames 3" "click Button \"${2:-ai check}\""
}
step 10 "kit editor: state: " 'event kit_edit {"op": "rename", "id": 5, "name": "KitBoss lamp"}'
step 10 "kit editor: the type dialog, new" 'click Button "palette filter clear"' \
	"frames 3" 'click Button "type new"'
step 10 "kit editor: type: the guide read" "frames 3" 'click Button "type ai"'
cmd "frames 3" 'click LineEdit "ai wish"' "frames 2" \
	"text a button that gives a point, first to 10 wins"
step 10 "kit editor: type: the guide copied" "frames 3" 'click Button "ai copy guide"' \
	"frames 5" "screenshot $t/ai.png"
clip_has "$t/guide.txt" "I want: a button that gives a point, first to 10 wins"
for w in "-- CLIENT PART" "Answer with the whole file in one code block" \
		"on_input(c, input, value, by)" "on_click(e, hit)" "- local/lamp" \
		"A lamp of the template's." "- local/ui_counter" "kit/terrain" '"the ground"' \
		'kit.report("click")'; do
	grep -qF -- "$w" "$t/guide.txt" || fail "no \"$w\" in the guide ($t/guide.txt)"
done
grep -qiE "kitboss|bat_|127\.0\.0\.1|localhost|player:[0-9]" "$t/guide.txt" &&
	fail "a player's name, an address or a token in the guide ($t/guide.txt)"
[ "$(wc -c < "$t/guide.txt")" -lt 28000 ] || fail "the guide is $(wc -c < "$t/guide.txt") bytes"
# (no code in it: said, and Save saves nothing)
echo "I cannot do that." > "$t/answer0.txt"
answer "$t/answer0.txt" "type save"
await "$CL" 0 10 "kit editor: type: no answer: No code found"
# An answer with an error (line 4), prose and a fence round it: checked, not
# saved, the error copied; then a right one, with a client part
printf '%s\n' 'Sure! Here is your file:' '' '```lua' '-- name: ten_points' \
	'-- Place it, and use it' 'return {' '	version = = 1,' '}' '```' '' \
	'Let me know if it should return more points.' > "$t/answer1.txt"
answer "$t/answer1.txt"
await "$CL" 0 10 "kit editor: type: an answer taken: ten_points, "
await "$CL" 0 10 "kit editor: type: check local/ten_points: Refused: .*:4:"
cmd "frames 5" "screenshot $t/ai_error.png"
step 10 "kit editor: type: the error copied" "frames 3" 'click Button "type copy error"'
clip_has "$t/error.txt" "Line 4 of the server part is:     version = = 1,"
grep -q "whole file again" "$t/error.txt" || fail "no ask in the error's copy ($t/error.txt)"
printf '%s\n' 'Sorry about that.' '```lua' '-- name: ten_points' 'return {' \
	'	version = 1,' '	usable = true,' '	state = {n = {default = 0, shared = true}},' \
	'	on_use = function(c, by) c.state.n = c.state.n + 1 end,' '}' '-- CLIENT PART' \
	'return {on_add = function(e) e:log("n is " .. e.state.n) end}' '```' > "$t/answer2.txt"
answer "$t/answer2.txt"
await "$CL" 0 10 "an answer taken: ten_points, [0-9]+ bytes, its client part [1-9][0-9]+$"
await "$CL" 0 10 "kit editor: type: check local/ten_points: Checked: no errors"
grep -aq "the type local/ten_points" "$SL" && fail "an answer's Check was an edit ($SL)"
step 10 "kit editor: type: put local/ten_points: Saved: the type local/ten_points put: [0-9]+ bytes, its client part" \
	"frames 3" 'click Button "type save"'
# (a whole answer pasted over the code itself, no fence in the end's prose)
cmd "frames 3" 'click Button "ai back"'
DISPLAY=$d xclip -selection clipboard -i "$t/answer1.txt" > /dev/null 2>&1
m=$(mark "$CL")
cmd "frames 3" 'click LineEdit "type source"' "frames 2" "keydown ctrl" "keypress a" \
	"keypress v" "keyup ctrl" "frames 3" 'click Button "type check"'
await "$CL" "$m" 10 "its client part [1-9][0-9]+, kept"
await "$CL" "$m" 10 "kit editor: type: the error's line 4 of the source"
cmd "frames 5" "screenshot $t/code_error.png"
# (and the code saved before it put back)
step 10 "kit editor: type: check local/ten_points: Checked: no errors" \
	"frames 3" 'click Button "ai undo"' "frames 3" 'click Button "type check"'
cmd "frames 3" 'click Button "type close"' "frames 3"
echo "ok: an AI chat's guide of $(wc -c < "$t/guide.txt") bytes copied, no name in it; its answers taken, checked, one refused and its error copied, one saved"
# 3. The token, then the MCP tools
menu() # Escape until the pause menu is up (the editor's own Escapes first)
{
	local i k m
	for i in 1 2 3; do
		m=$(mark "$CL")
		cmd "frames 3" "keypress Escape"
		for k in $(seq 15); do
			tail -c +$((m + 1)) "$CL" | grep -qa "pause: the menu shown" && return 0
			sleep 0.2
		done
	done
	fail "no pause menu ($CL)"
}
token() # the driven client's agent token, by My account, into $tok
{
	local i old=${tok:-}
	menu
	step 10 "accounts: agents: 0 tokens, on" "frames 3" 'click Button "My account*"' \
		"frames 5" 'click Button "Connect an agent..."'
	step 10 "accounts: agents: a token made, builder" "frames 3" \
		'click Button "Make a token..."' "frames 3" 'click Button "Make a token"'
	step 10 "accounts: agents: the URL copied" "frames 3" 'click Button "copy URL"'
	for i in $(seq 50); do
		url=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
		[[ $url == http*/api/v1/mcp ]] && break
		sleep 0.2
	done
	step 10 "accounts: agents: the token copied" "frames 3" 'click Button "copy token"'
	for i in $(seq 50); do
		tok=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
		[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] && [ "$tok" != "$old" ] && break
		sleep 0.2
	done
	[[ $url == http*/api/v1/mcp ]] && [[ $tok =~ ^bat_[0-9a-f]{64}$ ]] && [ "$tok" != "$old" ] ||
		fail "no address or no new token on the clipboard: $url $tok"
	cmd "frames 3" 'click Button "Done"'
	step 10 "pause: the menu shown" "frames 3" "keypress Escape"
	step 10 "pause: the menu closed" "frames 3" "keypress Escape"
}
token
cat > "$t/mcp.py" <<'PY'
import json, os, re, sys, time, urllib.error, urllib.request
phase, url, tok, tmpl = sys.argv[1:5]
def post(msg):
    h = {"Content-Type": "application/json",
         "Accept": "application/json, text/event-stream",
         "Authorization": "Bearer " + tok}
    req = urllib.request.Request(url, data=json.dumps(msg).encode(), headers=h,
        method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
n = 0
def rpc(method, params=None):
    global n
    n += 1
    m = {"jsonrpc": "2.0", "id": n, "method": method}
    if params is not None:
        m["params"] = params
    s, b = post(m)
    assert s == 200, (method, s, b)
    return json.loads(b)
def call(name, args={}, error=False):
    r = rpc("tools/call", {"name": name, "arguments": args})["result"]
    c = r["content"]
    assert len(c) == 1 and c[0]["type"] == "text", r
    shown = {k: (v if len(str(v)) < 60 else "<%d bytes>" % len(v)) for k, v in args.items()}
    assert r["isError"] == error, (name, shown, r)
    print(" ", name, json.dumps(shown), "->", c[0]["text"][:160])
    return c[0]["text"]
def state():
    return json.loads(call("get_state"))
def entity(i):
    return [e for e in state()["entities"] if e["id"] == i][0]
def placed(text):
    return int(re.search(r"placed \S+ (\d+)", text)[1])
def until(f, what, tries=75):
    for i in range(tries):
        v = f()
        if v:
            return v
        time.sleep(0.2)
    raise AssertionError("never: " + what)
def logs(i):
    return json.loads(call("get_log", {"id": i}))
def ids():
    return json.load(open(tmpl + "/../ids.json"))
# A counter past the edit packet's 4096 bytes: on "count" it adds by
PAD = "".join("-- line %02d of the padding: this file is past the 4096 bytes "
    "of an edit packet\n" % i for i in range(64))
def counter(version, by, body=""):
    return PAD + """return {
	version = %d,
	about = {group = "Logic", what = "Counts by %d."},
	look = {shape = "box", size = 0.25, color = "#40e080", text = "count"},
	state = {count = {default = 0, shared = true}},
	inputs = {count = "none"},
	outputs = {changed = "number"},
	on_input = function(c, input, value, by)
		c.state.count = c.state.count + %d
		c:emit("changed", c.state.count)
	end,%s
}
""" % (version, by, by, body)
rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
    "clientInfo": {"name": "kit_custom_types_check", "version": "1"}})
if phase == "main":
    tools = {t["name"]: t for t in rpc("tools/list")["result"]["tools"]}
    d = tools["put_type"]["description"]
    for w in ("step = function(s, i, dt, w, p)", "on_input(c, input, value, by)",
            "c:emit(output, value)", "look = {shape", "migrate(params, from)"):
        assert w in d, (w, d)
    assert "get_type" in tools and "delete_type" in tools
    st = state()
    if st["running"]:
        call("stop")
    types = {t["type"]: t for t in json.loads(call("list_types"))}
    for t in ("local/lamp", "local/chair", "local/ui_counter"):
        assert types[t].get("custom") is True, types.get(t)
    assert not types["kit/counter"].get("custom"), types["kit/counter"]
    assert json.loads(call("list_types", {"type": "local/chair"}))["custom"] is True
    guide = call("get_guide")
    assert re.search(r"\n- local/lamp[^\n]*\(custom\)", guide) and "put_type" in guide, guide[:2000]
    # get_type: the template's files as they were, Kit's to read
    lamp = json.loads(call("get_type", {"type": "lamp"}))
    assert lamp["type"] == "local/lamp" and lamp["custom"] and lamp["by"] == "the template", lamp
    assert lamp["source"] == open(tmpl + "/types/lamp.lua").read(), lamp
    assert lamp["client"] == open(tmpl + "/types/lamp.client.lua").read(), lamp
    k = json.loads(call("get_type", {"type": "kit/counter"}))
    assert k["custom"] is False and "on_input" in k["source"], k
    call("get_type", {"type": "nope"}, error=True)
    assert "workbench/secret" in [t["type"] for t in json.loads(call("list_types"))]
    assert call("get_type", {"type": "workbench/secret"}, error=True).startswith("no type")
    # Refused, before anything is run
    ok = "return {version = 1}"
    for args, why in (
            ({"name": "../x", "source": ok}, "local/<name>"),
            ({"name": "local/../x", "source": ok}, "local/<name>"),
            ({"name": "kit/counter", "source": ok}, "local/<name>"),
            ({"name": "a.b", "source": ok}, "local/<name>"),
            ({"name": "x" * 65, "source": ok}, "local/<name>"),
            ({"name": "big", "source": ""}, "1 to 65536 bytes"),
            ({"name": "big", "source": "-" * 70000}, "1 to 65536 bytes"),
            ({"name": "big", "source": ok, "client": "-" * 40000}, "32768 bytes at most"),
            ({"name": "big", "source": "\x1bLuaQ"}, "precompiled"),
            ({"name": "big", "source": ok, "client": "\x1bLuaQ"}, "precompiled")):
        assert why in call("put_type", args, error=True), (args["name"], why)
    call("place", {"type": "local/big_counter", "pos": [3, 1, 2]}, error=True)
    # Put, placed, linked from a timer, Run
    v1, v2 = counter(1, 1), counter(2, 1000).replace("c:emit(", "local p = c.players or c.players\n\t\tc:emit(", 1)
    assert len(v1) > 4096, len(v1)
    r = call("put_type", {"name": "big_counter", "source": v1})
    assert r == "the type local/big_counter put: %d bytes" % len(v1), r
    B = placed(call("place", {"type": "local/big_counter", "pos": [3, 1, 2]}))
    T = placed(call("place", {"type": "kit/timer", "pos": [3, 1, 4]}))
    call("set_param", {"id": T, "param": "interval", "value": 0.2})
    call("set_param", {"id": T, "param": "autostart", "value": True})
    call("link", {"id": T, "output": "tick", "to": B, "input": "count"})
    assert call("start") == "Running"
    def count():
        return entity(B)["components"][0]["state"].get("count", 0)
    c0 = until(lambda: (lambda c: c >= 2 and c)(count()), "counting by 1")
    # Again while Running: the count kept, the new handler's step
    r = call("put_type", {"name": "big_counter", "source": v2})
    assert r.startswith("the type local/big_counter changed (version 1 to 2): %d bytes" % len(v2)) and \
        r.endswith(", 1 entities reloaded"), r
    c = until(lambda: (lambda c: c >= 1000 and c)(count()), "counting by 1000")
    kept = c % 1000
    assert c0 <= kept < 1000, (c0, c)
    assert any("local/big_counter reloaded, kitboss's agent's edit" in l for l in logs(B)), logs(B)
    # (it reads c.players, undeclared: told why it is nil, once)
    assert sum("c.players is nil: local/big_counter has no reads_players" in l for l in logs(B)) == 1, logs(B)
    # Broken: refused with the error, the version before counting on
    for args, why in (
            ({"source": counter(3, 5, "\n\ton_use = function(c")},
                "expected"),
            ({"source": counter(3, 5, "\n\tbroken = error(\"no such luck\"),")},
                "no such luck"),
            ({"source": v2, "client": "return {on_add = function(e) end"},
                "local/big_counter.client:1: ")):
        r = call("put_type", dict(args, name="big_counter"), error=True)
        assert r.startswith("Refused: ") and "local/big_counter" in r and why in r, (why, r)
        c = count()
        c = until(lambda: (lambda n: n >= c + 2000 and n)(count()), "counting on")
        assert c % 1000 == kept, (c, kept)
    assert any("local/big_counter not reloaded, the version before runs: " in l and "no such luck" in l
        for l in logs(B)), logs(B)
    got = json.loads(call("get_type", {"type": "local/big_counter"}))
    assert got["source"] == v2 and got["client"] == "" and got["by"] == "kitboss's agent", got["by"]
    # [KIT_DRAFT_TYPES] check: true tries a put or an edit, nothing changed: a
    # good one, a broken one with its reason, a new name still free
    for args in ({"source": v1}, {"name": "never_put", "source": v1}):
        args = dict({"name": "big_counter"}, **args)
        assert call("put_type", dict(args, check=True)) == \
            "no errors in local/%s, nothing saved" % args["name"]
    r = call("put_type", {"name": "big_counter", "check": True, "client": "",
        "source": counter(3, 5, "\n\tbroken = error(\"no such luck\"),")}, error=True)
    assert "no such luck" in r, r
    edit = {"name": "big_counter", "check": True, "edits": [{"find": "version = 2", "replace": "version = 9"}]}
    assert "nothing saved" in call("edit_type", edit)
    edit["edits"][0]["replace"] = "version = = 9"
    assert "'='" in call("edit_type", edit, error=True)
    assert json.loads(call("get_type", {"type": "local/big_counter"})) == got
    assert call("get_type", {"type": "never_put"}, error=True).startswith("no type")
    c = count()
    assert until(lambda: (lambda n: n >= c + 2000 and n)(count()), "counting on") % 1000 == kept
    # A client part changed: the clients run the new one on the lamp
    call("put_type", {"name": "lamp", "source": lamp["source"],
        "client": lamp["client"].replace("lamp v1", "lamp v2")})
    # (undone in the same frame, the client would run neither)
    until(lambda: "client part: lamp v2 added" in open(
        os.path.dirname(os.path.abspath(__file__)) + "/boss.log", errors="replace").read(), "lamp v2 on the client")
    # Undo: the version before
    assert "Undone: the type local/lamp changed" in call("undo")
    assert json.loads(call("get_type", {"type": "lamp"}))["client"] == lamp["client"]
    assert "Undone: the type local/big_counter changed" in call("undo")
    assert json.loads(call("get_type", {"type": "big_counter"}))["source"] == v1
    c1 = count()
    c = until(lambda: (lambda n: n >= c1 + 2 and n)(count()), "counting by 1 again")
    assert c - c1 < 1000, (c1, c)
    json.dump({"B": B, "T": T}, open(tmpl + "/../ids.json", "w"))
elif phase == "seat":
    ch = json.loads(call("get_type", {"type": "chair"}))
    r = call("put_type", {"name": "chair", "source": ch["source"].replace(
        "s.jumps = 1", "s.jumps = 2")})
    assert r.endswith(", 1 entities reloaded"), r
elif phase == "controls":
    # A custom movement is kit/controls' movement too
    C = placed(call("place", {"type": "kit/controls", "pos": [0, 1, 0]}))
    assert "local/chair" in call("set_param", {"id": C, "param": "movement",
        "value": "local/chair"})
    json.dump(dict(ids(), C=C), open(tmpl + "/../ids.json", "w"))
elif phase == "bob":
    # No builder: his agent gets nothing
    for name, args in (("put_type", {"name": "bob_type", "source": "return {version = 1}"}),
            ("get_type", {"type": "lamp"}), ("delete_type", {"name": "lamp"})):
        assert "No edit rights here" in call(name, args, error=True)
elif phase == "end":
    B = ids()["B"]
    T = ids()["T"]
    assert call("stop").startswith("Ended")
    if any(e["id"] == ids()["C"] for e in state()["entities"]):
        call("delete", {"id": ids()["C"]})
    # A param the file no longer has: dropped from the entity, the round's
    # start still loading
    knob = "return {version = 1, look = {shape = \"box\", size = 0.2}, params = {%s}}"
    call("put_type", {"name": "knob", "source": knob % "turns = {type = \"number\", default = 1, min = 0, max = 9}"})
    K = placed(call("place", {"type": "local/knob", "pos": [5, 1, 0], "params": {"turns": 5}}))
    assert entity(K)["components"][0]["params"]["turns"] == 5
    call("put_type", {"name": "knob", "source": knob % ""})
    assert "turns" not in entity(K)["components"][0].get("params", {}), entity(K)
    assert call("start") == "Running" and entity(K)
    assert call("stop").startswith("Ended") and entity(K)
    assert "is in use: entity %d has it" % B in call("delete_type", {"name": "big_counter"}, error=True)
    call("delete", {"id": B})
    assert call("delete_type", {"name": "big_counter"}) == "the type local/big_counter deleted"
    assert "local/big_counter" not in [t["type"] for t in json.loads(call("list_types"))]
    call("get_type", {"type": "big_counter"}, error=True)
    call("delete_type", {"name": "big_counter"}, error=True)
    # One that never ends: past the box's budget, the next put held back
    r = call("put_type", {"name": "spin", "source": "while true do end"}, error=True)
    assert "past its budget" in r, r
    # (5 times as long as that took; then taken)
    r = call("put_type", {"name": "spin2", "source": "return {version = 1}"}, error=True)
    assert "your last type took a long time to load" in r, r
    until(lambda: not rpc("tools/call", {"name": "put_type", "arguments": {"name":
        "spin2", "source": "return {version = 1}"}})["result"]["isError"],
        "the put after the wait", 25)
    call("delete_type", {"name": "spin2"})
    # The rest as it was
    types = [t["type"] for t in json.loads(call("list_types"))]
    assert "local/lamp" in types and "local/chair" in types and "local/spin" not in types, types
    assert call("start") == "Running"
    assert entity(T)["components"][0]["type"] == "kit/timer"
    assert call("stop").startswith("Ended")
print("ok:", phase)
PY
mcp() # <phase>
{
	python3 -I "$t/mcp.py" "$1" "$url" "$tok" "$d0" > "$t/mcp_$1.log" 2>&1 ||
		fail "the MCP $1 run: $(tail -5 "$t/mcp_$1.log") ($t/mcp_$1.log, $SL)"
	cat "$t/mcp_$1.log"
}
m=$(mark "$CL")
mcp main
for re in "An edit by kitboss's agent: the type local/big_counter put: [0-9]+ bytes" \
		"An edit by kitboss's agent: the type local/big_counter changed \(version 1 to 2\)" \
		"An undo by kitboss's agent: the type local/big_counter changed \(version 2 to 1\)"; do
	grep -aqE "$re" "$SL" || fail "no \"$re\" in $SL"
done
# (the lamp's client part, swapped on the client and back)
await "$CL" "$m" 10 "kit: entity 5's client part: lamp v2 added"
await "$CL" "$m" 10 "kit: entity 5's client part: lamp v1 added"
echo "ok: the agent's types: put, run, reloaded while Running, refused, read back, undone"
# 4. Edit type in the inspector: the 6 KB file read and saved over kit:type
B=$(grep -aoP '"B": \K[0-9]+' "$t/tmpl/ids.json")
step 10 "kit editor: the inspector" "event kit_select $B"
cmd "event kit_inspector_show edit type local/big_counter" "frames 3"
step 10 "kit editor: type: get local/big_counter: read" 'click Button "edit type local/big_counter"'
# [KIT_CRAG_PLAYTEST_1] The dialog the whole window (the parts side by side
# where 2 x 80 characters fit, else under tabs), the server part's text
# from its top; the wheel over it scrolls it. A fractional font size (80 %)
# brought the cursor back into view each frame, undoing the wheel
step 10 "Wrote screenshot $t/edit_type_wheel.png" "frames 5" "screenshot $t/edit_type.png" \
	"mouse_pos 700 400" "frames 3" "mouse_wheel -5" "frames 5" "screenshot $t/edit_type_wheel.png"
python3 -I - "$t/edit_type.png" "$t/edit_type_wheel.png" <<'PY2' || fail "the wheel scrolled no text ($t/edit_type.png, $t/edit_type_wheel.png)"
import sys
from PIL import Image, ImageChops
a, b = (Image.open(p).convert("L").crop((520, 150, 1000, 600)) for p in sys.argv[1:3])
n = sum(1 for v in ImageChops.difference(a, b).getdata() if v > 60)
print(f"the wheel: {n} pixels of the server part's text changed")
sys.exit(0 if n > 2000 else 1)
PY2
python3 -I - "$t/new_type.png" <<'PY2' || fail "no colours in the code ($t/new_type.png)"
import sys
from PIL import Image
im = list(Image.open(sys.argv[1]).convert("RGB").getdata())
n = {k: sum(1 for p in im if all(abs(a - b) < 40 for a, b in zip(p, c)))
    for k, c in {"keyword": (115, 199, 255), "string": (242, 194, 122),
        "comment": (133, 173, 133)}.items()}
print("the code's colours:", n)
sys.exit(0 if min(n.values()) > 15 else 1)
PY2
step 10 "kit editor: type: put local/big_counter: Saved: the type local/big_counter changed: [0-9]{4} bytes" \
	'click Button "type save"'
grep -aqE "An edit by kitboss: the type local/big_counter changed: [0-9]{4} bytes, 1 entities reloaded" "$SL" ||
	fail "no edit of big_counter by kitboss ($SL)"
cmd "frames 3" 'click Button "type close"' "frames 3"
echo "ok: Edit type: read and saved; $(grep -aoP 'kit editor: type: \K(side by side|tabs, \w+)' "$CL" | tail -1) in the whole window, the wheel scrolled its text at an 80 % text size"
# [KIT_TYPE_EDITOR] Kit's own to read, and a copy of it
T=$(grep -aoP '"T": \K[0-9]+' "$t/tmpl/ids.json")
step 10 "kit editor: the inspector" "event kit_select $T"
cmd "event kit_inspector_show view source kit/timer" "frames 3"
step 10 "kit editor: type: get kit/timer: read" 'click Button "view source kit/timer"'
step 10 "Wrote screenshot $t/view_source.png" "frames 5" "screenshot $t/view_source.png"
cmd 'click LineEdit "type source"' "text zzz" "frames 3"
step 10 "kit editor: type: check timer, [0-9]{4,} bytes" "frames 3" \
	'click Button "type copy"' "frames 5" 'click Button "type check"'
await "$CL" 0 10 "kit editor: type: check local/timer: Checked: no errors"
cmd "frames 3" 'click Button "type close"' "frames 3"
echo "ok: View source of kit/timer, read only, and a copy of it checked"
# 5. The chair: its step, then the agent's next one
step 10 "kit editor: edit mode off" "frames 3" "keypress F6"
step 10 "kit: controls: camera chase, pointer crosshair, movement local/chair, seat 6" "frames 10" "event kit_use 6"
step 10 "kit: body at [-0-9.,]+, [0-9]+ acks, [0-9]+ corrections, [0-9]+ pending, 1 jumps" "frames 20" "event kit_body"
m=$(mark "$CL")
mcp seat
await "$CL" "$m" 10 "kit: the movement local/chair$"
step 10 "kit: body at [-0-9.,]+, [0-9]+ acks, [0-9]+ corrections, [0-9]+ pending, 2 jumps" "frames 20" "event kit_body"
grep -aq "An edit by kitboss's agent: the type local/chair changed: [0-9]* bytes, 1 entities reloaded" "$SL" ||
	fail "no chair reload ($SL)"
step 10 "kit: controls: camera [a-z_]+, pointer crosshair, movement kit/walker" "frames 3" "keypress F"
step 10 "kit editor: edit mode on" "frames 3" "keypress F6"
echo "ok: the chair's body stepped with its new version"
# (and it is in kit/controls' movement list)
mcp controls
C=$(grep -aoP '"C": \K[0-9]+' "$t/tmpl/ids.json")
step 10 "kit editor: the movements: .*local/chair" "event kit_select $C"
echo "ok: local/chair in kit/controls' movement list"
# 6. Deleted, and one that never ends
mcp end
grep -aq "A new box after: past its budget" "$SL" || fail "no new box after the endless one ($SL)"
# 7. kitbob, no builder: his kit:type refused, and his agent's tools
boss_tok=$tok
BUILDAT_JOIN_CREATE=1 client bob
BOB=$!
exec 4> "$t/bob.cmd"
as bob
await "$CL" 0 120 "Joined as kitbob"
await "$CL" 0 60 "player physics enabled"
m=$(mark "$SL")
cmd 'event kit_type {"op": "put", "name": "bob_type", "source": "return {version = 1}"}' \
	"frames 3" 'event kit_type {"op": "get", "name": "lamp"}'
await "$SL" "$m" 10 "A type get \(local/lamp\) by peer [0-9]+ refused: no edit rights here"
tail -c +$((m + 1)) "$SL" | grep -aqE "A type put \(local/bob_type\) by peer [0-9]+ refused: no edit rights here" ||
	fail "kitbob's put not refused ($SL)"
# (My account once first: its first page is drawn before the hello comes,
# without "Connect an agent...", then again with it, and token() clicks at
# once; accounts.lua)
menu
step 10 "accounts: hello: logged in already" "frames 3" 'click Button "My account*"'
step 10 "pause: the menu shown" "frames 3" "keypress Escape"
step 10 "pause: the menu closed" "frames 3" "keypress Escape"
token
[ "$tok" != "$boss_tok" ] || fail "kitbob's token is kitboss's"
mcp bob
grep -aq "An edit by kitbob" "$SL" && fail "an edit by kitbob ($SL)"
echo "ok: kitbob, no builder, refused by kit:type and as an agent"
# 2b's type placed: its client part has the state in on_add
FD=3 cmd 'event kit_edit {"op": "place", "type": "local/ten_points", "pos": [3, 1, 0]}'
await "$t/boss.log" 0 10 "client part: n is 0"
# and put again while placed, by the AI page's Save of an answer not checked
# yet for a new type of the same name (asked first): the new state is there in
# the new client part's on_add too
as boss
printf '%s\n' '```lua' '-- name: ten_points' 'return {' '	version = 1,' \
	'	state = {n = {default = 0, shared = true}, m = {default = 5, shared = true}},' \
	'}' '```' 'The client part:' '```lua' '-- CLIENT PART (each screen)' \
	'return {on_add = function(e) e:log("m is " .. e.state.m) end}' '```' > "$t/answer3.txt"
FD=3 step 10 "kit editor: the type dialog, new" "frames 3" 'click Button "type new"'
FD=3 step 10 "kit editor: type: the guide read" "frames 3" 'click Button "type ai"'
m=$(mark "$CL")
FD=3 answer "$t/answer3.txt" "type save"
await "$CL" "$m" 10 "kit editor: type: a Save would replace ten_points"
FD=3 cmd "frames 5" "screenshot $t/ai_replace.png"
FD=3 step 10 "kit editor: type: put local/ten_points: Saved: the type local/ten_points changed" \
	"frames 3" 'click Button "type save"'
await "$CL" "$m" 10 "client part: m is 5"
echo "ok: the AI chat's type placed and put again, the state in its client part's on_add"
for f in 3 4; do
	FD=$f cmd "sync 2000" quit
done
exec 3>&- 4>&-
wait $BOSS $BOB 2>/dev/null
for p in new_type palette edit_type error view_source; do
	[ -s "$t/$p.png" ] || fail "no screenshot $t/$p.png"
done
for k in "$tok" "$boss_tok"; do
	grep -aqF "${k#bat_}" "$SL" "$t/boss.log" "$t/bob.log" && fail "a token is in a log"
done
echo "PASS: custom types from a template, the editor and an agent: put, run, reloaded while Running, refused while the old ran, read back, undone, a movement's body switched and in kit/controls' list, deleted; a non-builder refused; screenshots $t/new_type.png $t/palette.png $t/edit_type.png"
# vim: set noet ts=4 sw=4:
