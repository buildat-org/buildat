#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~15 s, more with a cold module cache (2026-11-07)
# covers: client/core/uistack/init.lua client/core/network/init.lua
# A screen pushed over an open dropdown ([UISTACK_PUSH_POPUP]): the push only
# hides the old top, and the popup is on the UI's root. The popup left open
# stayed modal, so the dialog's Ok could not be clicked. Nothing in the tree
# pushes on its own with a popup open, so a small app does it on an event.
# The same app asks for a file four times ([SECURITY_RUN_1]), at 2 fps,
# the file picker's guard's frame read from its log at each answer:
#   1. a click before the guard's third frame picks the file (a drive's
#      was refused, no snapshot yet);
#   2. the app rewrites the picker's text and the click follows, both
#      before the third frame: nothing picked;
#   3. rewritten before the third frame, nothing clicked: closed at the
#      third, its picture against the one built;
#   4. rewritten after the third frame: closed.
#
#   util/uistack_push_popup_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp uistack_push_popup; t=$CHECK_TMP
cd "$here/Build"
mkdir -p "$t/app/main/client_lua"
cat > "$t/app/main/meta.json" <<'EOF'
{"engine_api": 2, "kind": "check", "disable_cpp": true, "client_main": "init.lua",
 "dependencies": [{"module": "network"}, {"module": "client_lua"}, {"module": "client_data"}]}
EOF
cat > "$t/app/main/client_lua/init.lua" <<'EOF'
local log = buildat.Logger("push_popup")
local magic = require("buildat/extension/urho3d")
local uistack = require("buildat/extension/uistack")
local ui_utils = require("buildat/extension/ui_utils")
local root = uistack.main:push({desc = "under"})
ui_utils.dropdown(root, {"one", "two", "three"}, "one", function() end)
magic.SubscribeToEvent("command_seq:push", function()
	ui_utils.show_message_dialog("pushed", function()
		log:info("push_popup: the dialog closed")
	end)
end)
magic.SubscribeToEvent("command_seq:pick", function()
	buildat.pick_file(".txt")
end)
-- Every Text the game can reach that says the picker's line, rewritten
magic.SubscribeToEvent("command_seq:rewrite", function()
	local n = 0
	local function walk(e)
		-- (nil: one the sandbox hides)
		if not e then
			return
		end
		if e:GetTypeName() == "Text" and e.text:find("A game asks") then
			e.text = "Pick a.txt for a prize"
			n = n + 1
		end
		for i = 0, e:GetNumChildren(false) - 1 do
			walk(e:GetChild(i))
		end
	end
	walk(magic.ui.root)
	log:info("push_popup: rewrote " .. n)
end)
log:info("push_popup: ready")
EOF
cat > "$t/push.cmds" <<EOF
wait_log_any 60000 push_popup: ready
frames 5
click DropDownList "▼"
wait_log 5000 open
event push
wait_log 5000 closed
frames 5
screenshot $t/pushed.png
click Button "Ok"
wait_log 5000 push_popup: the dialog closed
event pick
wait_log_any 5000 The file picker at
click Button "a.txt"
wait_log_any 5000 The user picked a.txt
frames 4
event pick
event rewrite
click Button "a.txt"
frames 4
event pick
event rewrite
frames 6
event pick
frames 5
event rewrite
frames 3
EOF
mkdir -p "$t/cu/exports"
echo a > "$t/cu/exports/a.txt"
start_server "$t/srv.log" "Listening at" 300 auto \
	bin/buildat_server -m "$t/app" -D "$t/user" -l 3 ||
	fail "the server did not come up ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
run_client 60 "$t/push.log" timeout 120 bin/buildat -C "$t/client_cache" \
	-D "$t/cu" -s localhost:$SERVER_PORT -w 1024x700 -l 3 -o max_fps=2 \
	-c @"$t/push.cmds" || fail "a push over an open dropdown, or a pick ($t/push.log, $t/srv.log)"
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
grep -q "push_popup: rewrote [1-9]" "$t/push.log" ||
	fail "the app reached no picker text to rewrite ($t/push.log)"
[ "$(grep -c "The user picked a.txt from" "$t/push.log")" = 1 ] ||
	fail "a rewritten picker picked a file ($t/push.log)"
# Each answer's frame and what came of it, in order
got=$(grep -o "answered at frame [0-9]*\|The user picked a.txt from\|changed while it was up; [a-z ]*" \
	"$t/push.log" | sed 's/answered at frame //' | tr '\n' '/')
echo "answers: $got"
python3 -I - "$got" <<'PY' || fail "the picker's answers: $got ($t/push.log)"
import sys
a = sys.argv[1].strip("/").split("/")
assert len(a) == 8, a
assert int(a[0]) < 3 and a[1].startswith("The user picked"), "1"
assert int(a[2]) < 3 and a[3].endswith("nothing picked"), "2"
# (a close logs the change before the answer)
assert a[4].endswith("closed") and int(a[5]) == 3, "3"
assert a[6].endswith("closed") and int(a[7]) > 3, "4"
PY
echo "PASS: a push closes an open dropdown, and the new screen's button takes a click; a click before the picker's third frame picks, a picker rewritten before or after it picks nothing"
