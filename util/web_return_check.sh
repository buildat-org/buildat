#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1 min (2026-12-26)
# covers: src/client/web/index.html apps/workbench/main/client_lua/join.lua
# [WEB_RETURN_RELOAD] Workbench on the web loads again by itself when the
# connection went while the page was away (a phone's browser in the
# background), once its server answers. In headless Chrome as a phone, the
# admin in the world:
#   - away (blur), the server killed, back (focus): "Reconnecting...", then
#     in 10 s the dialog with "The server does not answer." and Reconnect,
#     the page not loaded again;
#   - away, the server started again, back: loaded again, to the login.
# Needs web/ from util/build_web.sh.
#   util/web_return_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v "${CHROME:-google-chrome}" > /dev/null || skip "no Chrome"
[ -f "$here/web/buildat.wasm" ] || skip "no web/ (util/build_web.sh)"
check_tmp web_return; t=$CHECK_TMP
cd "$here/Build"
serve(){ # port|auto
	# (the client itself tries for that long first, [CLIENT_RESUME]; the rest
	# of it is client_resume_check.sh's)
	BUILDAT_RESUME_HOLD_S=2 start_server "$t/srv.log" "Listening at" 60 $1 \
		bin/buildat_server -m ../apps/workbench -D "$t/srv" -W ../web -l 3 ||
		fail "the server did not start ($t/srv.log)"
	CHECK_PIDS+=($SERVER_PID)
}
serve auto
code=$(grep -ao "setup code [A-Z0-9]*" "$t/srv.log" | head -1 | cut -d' ' -f3)
[ -n "$code" ] || fail "no setup code"
# Headless Chrome's page never has the focus: document.hasFocus() said so.
# until: the page's dialog (or the server, /health) as wanted, 60 s at most
back='["eval", "document.hasFocus = () => true, dispatchEvent(new Event('"'focus'"')), 0"]'
away='["eval", "dispatchEvent(new Event('"'blur'"')), 0"]'
until='for (let i = 0; i < 300; i++, await new Promise(r => setTimeout(r, 200)))'
says(){ echo '["eval", "(async () => { '"$until"' { const s = document.getElementById('"'status'"').innerText; if (s.includes('"'$1'"')) return '"'$2: '"' + s.replace(/\\s+/g, '"' '"'); } return '"'$2 never'"'; })()"]'; }
cat > "$t/steps.json" <<J
[
 ["nav", "\${URL}"],
 ["waitlog", "accounts: the login page shown", 120], ["wait", 1000],
 ["key", "Tab"], ["frames", 2], ["key", "Tab"], ["frames", 2],
 ["key", "Tab"], ["frames", 2], ["key", "Enter"], ["wait", 1000],
 ["selall"], ["frames", 2], ["type", "webboss"], ["frames", 2], ["key", "Tab"], ["frames", 2],
 ["type", "checkpass12"], ["frames", 2], ["key", "Tab"], ["frames", 2],
 ["type", "checkpass12"], ["frames", 2], ["key", "Tab"], ["frames", 2],
 ["type", "$code"], ["frames", 2], ["key", "Tab"], ["frames", 2],
 ["key", "Enter"], ["waitlog", "Joined as webboss", 30],
 ["waitlog_any", "server window: the page ntfy", 30], ["frames", 3],
 $away,
 ["eval", "window.same_page = true, 'kill it'"],
 $(says "Disconnected:" "away"),
 $back,
 $(says "Reconnecting..." "waits"),
 $(says "does not answer" "gives up"),
 ["eval", "'same page: ' + window.same_page"],
 ["shot", "\${OUT}/dialog.png"],
 $away,
 ["eval", "'start it'"],
 ["eval", "(async () => { $until { if (await fetch('/health').then(() => true, () => false)) return 'it answers'; } })()"],
 $back,
 ["waitlog", "accounts: the login page shown", 120],
 ["eval", "performance.getEntriesByType('navigation')[0].type + ', same page: ' + window.same_page"]
]
J
WEB_DRIVE_URL=http://127.0.0.1:$SERVER_PORT/ WEB_DRIVE_VIEWPORT=390x844@3 TOUCH=1 \
	timeout 300 "$here/util/web_drive.sh" chrome workbench "$t/steps.json" \
	"$t/web" > "$t/drive.txt" 2>&1 &
drive=$!
reached(){
	for _ in $(seq 900); do
		grep -q "^eval: \"$1\"" "$t/drive.txt" && return
		kill -0 $drive 2>/dev/null || break
		sleep 0.2
	done
	fail "never at \"$1\": $(tail -3 "$t/drive.txt")"
}
reached "kill it"
kill -9 $SERVER_PID
wait $SERVER_PID 2>/dev/null
mv "$t/srv.log" "$t/srv1.log"
reached "start it"
serve $SERVER_PORT
wait $drive || fail "the drive: $(tail -3 "$t/drive.txt")"
for w in 'away: Disconnected: .*Reconnect' 'waits: .*Reconnecting.*Cancel' \
	'gives up: Disconnected: .*The server does not answer. Reconnect' \
	'same page: true' 'reload, same page: undefined'; do
	grep -q "^eval: \"$w\"" "$t/drive.txt" || fail "no \"$w\": $(grep '^eval' "$t/drive.txt")"
done
echo "PASS: Workbench on the web: back with its server down, the dialog after 10 s and no reload; back with it up, loaded again by itself"
