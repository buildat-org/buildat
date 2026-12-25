#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~3 min, more with a cold module cache (2026-12-25)
# covers: builtin/accounts/invite_link.h builtin/accounts/client_lua/accounts.lua apps/workbench/main/** src/client/web/index.html
# [KIT_INVITE_LINK] "Invite friends..." in Workbench:
#   1. The launcher's own user (a launcher=1 server on 127.0.0.1): the
#      pause menu's Invite friends..., this computer only, Open to LAN,
#      Make an invite link; then an account made a Steward (mod).
#   2. A phone (Chrome, 390x844, touch) opens the link: a name page, "Ann",
#      in the game; its edit refused; reloaded, back as Ann, nothing asked.
#   3. A native client given the link: "ann" is taken, "Cat" is in.
#   4. The server again, a dedicated one of the same data and port: Ann is
#      back at once with the same entity, and Cat, who stays. mod on a phone
#      (asked about ntfy first, as a guest has come) sees the guests and ends
#      the link: Cat stays until they leave; Ann is refused, and so are wrong
#      secrets, which then have to wait.
#   5. The secrets are in no log.
# KEEP_TMP=1 keeps $t: o_window.png, ann/name.png, ann/in.png,
# mod/window.png.
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
command -v "${CHROME:-google-chrome}" > /dev/null && [ -f "$here/web/buildat.wasm" ] ||
	skip "no Chrome or web/"
ip route get 192.0.2.1 > /dev/null 2>&1 || skip "this machine is on no network"
check_tmp invite_link; t=$CHECK_TMP
export BUILDAT_WORKBENCH_PROJECT=world
cd "$here/Build"
client(){ timeout 400 bin/buildat -w 1100x700 -l 3 -o sound_mute=1 "$@"; }
server(){ # <log> <port> [args]
	local log=$1 port=$2; shift 2
	start_server "$log" "STATUS Listening" 300 "$port" bin/buildat_server \
		-m ../apps/workbench -D "$t/srv" -C "$t/srv.cache" -l 3 "$@" ||
		fail "the server ($log)"
	CHECK_PIDS+=($SERVER_PID)
}
stored(){ # the invite link's secret as the server keeps it, "" for none
	python3 -I - "$t/srv" <<'P'
import glob, re, sqlite3, sys
for f in glob.glob(sys.argv[1] + "/**/*.sqlite", recursive=True):
    db = sqlite3.connect(f"file:{f}?mode=ro", uri=True)
    for (n,) in db.execute("select name from sqlite_master where type='table'").fetchall():
        for r in db.execute(f'select * from "{n}"'):
            c = [x.decode("latin1") if isinstance(x, bytes) else str(x) for x in r]
            if any(x.endswith("invite_link") for x in c) and re.fullmatch("[A-Z0-9]{26}", c[-1]):
                print(c[-1]); sys.exit()
P
}
phone(){ # <out> <steps>
	TOUCH=1 WEB_DRIVE_VIEWPORT=390x844@1 WEB_DRIVE_URL=${3:-$link} \
		"$here/util/web_drive.sh" chrome workbench "$2" "$t/$1" > "$t/$1.drive" 2>&1 ||
		fail "the phone $1 ($(grep -a "^step\|fail" "$t/$1.drive" | tail -2); $t/$1)"
}

# 1
server "$t/s1.log" auto -u launcher=1 -A 127.0.0.1
port=$SERVER_PORT
cat > "$t/o.cmds" <<C
wait_log_any 120000 player physics enabled
wait_log_any 20000 admin script: done
delay 500
keypress Escape
wait_log 5000 pause: the menu shown
click Button "Invite friends..."
wait_log 5000 accounts: the invite page: this computer only
frames 3
screenshot $t/o_here.png
click Button "Open to LAN"
wait_log 10000 accounts: the invite page: no link
frames 3
click Button "Make an invite link"
wait_log 5000 accounts: the invite page: a link at http://
frames 3
screenshot $t/o_window.png
click Button "Copy"
wait_log 5000 accounts: the invite link copied
keypress Escape
wait_log 5000 pause: the menu shown
quit
C
BUILDAT_JOIN_ADMIN=$'add mod checkpass12\nlevel mod 30' client -C "$t/co" -D "$t/uo" \
	-s 127.0.0.1:$port -c @"$t/o.cmds" > "$t/o.log" 2>&1 ||
	fail "the owner ($(grep -a "Command sequence failed" "$t/o.log" | tail -1); $t/o.log)"
at=$(grep -ao "a link at http://[0-9.]*:$port" "$t/o.log" | head -1 | cut -d' ' -f4)
[ -n "$at" ] || fail "the link is not the LAN's ($(grep -a "the invite page" "$t/o.log" | tail -1))"
secret=$(stored)
[ -n "$secret" ] || fail "no secret in the server's store"
link="$at/#invite=$secret"
echo "ok: opened to the LAN and a link made, at $at"

# 2
cat > "$t/ann.json" <<'J'
[["nav", "${URL}"], ["waitlog", "accounts: the invited guest's name asked", 120],
 ["wait", 800], ["shot", "${OUT}/name.png"],
 ["tap", "LineEdit", "guest name"], ["frames", 3], ["type", "Ann"], ["frames", 3],
 ["tap", "Button", "Join"], ["waitlog", "Joined as Ann", 20],
 ["waitlog_any", "player physics enabled", 120], ["wait", 1000], ["shot", "${OUT}/in.png"],
 ["event", "kit_edit {\"op\": \"mode\", \"on\": true}"], ["sync", 3000],
 ["event", "kit_edit {\"op\": \"place\", \"type\": \"kit/sign\", \"pos\": [0, 1, 0]}"], ["sync", 3000],
 ["eval", "location.reload(), 'reload'"],
 ["waitlog", "accounts: joining as the guest Ann", 120], ["waitlog", "Joined as Ann", 20],
 ["waitlog", "player physics enabled", 120]]
J
phone ann "$t/ann.json"
grep -aq "An edit (mode) by peer [0-9]* refused: no edit rights" "$t/s1.log" &&
	grep -aq "An edit (place) by peer [0-9]* refused: no edit rights" "$t/s1.log" ||
	fail "the guest's edits not refused ($t/s1.log)"
grep -aq "Ann joined from .* as a guest by the invite link, back" "$t/s1.log" ||
	fail "Ann not back after the reload ($t/s1.log)"
echo "ok: a phone in by the link with a name alone; edits refused; back after a reload"

# 3
cat > "$t/cat.cmds" <<C
wait_log 60000 accounts: the invited guest's name asked
frames 3
text ann
frames 2
keypress Return
wait_log 5000 Login refused: The name ann is taken
frames 3
keydown ctrl
keypress A
keyup ctrl
frames 2
text Cat
frames 2
click Button "Join"
wait_log 10000 Joined as Cat
wait_log_any 60000 player physics enabled
keypress Escape
wait_log 5000 pause: the menu shown
frames 3
click Button "Invite friends..."
quit
C
client -C "$t/cc" -D "$t/uc" -s "$link" -c @"$t/cat.cmds" > "$t/cat.log" 2>&1
grep -aq "Joined as Cat" "$t/cat.log" ||
	fail "Cat ($(grep -a "Command seq" "$t/cat.log" | tail -1); $t/cat.log)"
grep -aq 'click: no visible, uncovered Button "Invite friends..."' "$t/cat.log" ||
	fail "a guest has Invite friends... ($(grep -a "Command seq" "$t/cat.log" | tail -1); $t/cat.log)"
echo "ok: a native client in by the same link; a name taken is refused in any case"

# 4
kill $SERVER_PID; wait $SERVER_PID 2>/dev/null
server "$t/s2.log" "$port"
[ "$(stored)" = "$secret" ] || fail "the link did not outlive the restart"
cat > "$t/back.json" <<'J'
[["nav", "${URL}"], ["waitlog", "accounts: joining as the guest Ann", 120],
 ["waitlog", "Joined as Ann", 20], ["waitlog_any", "player physics enabled", 120], ["wait", 500]]
J
phone ann "$t/back.json"
n=$(cat "$t/s1.log" "$t/s2.log" | grep -ac "Ann is entity")
[ "$n" = 1 ] || fail "Ann had $n entities, not the one ($t/s1.log, $t/s2.log)"
# Cat back by the token their client kept, and in while the link ends
echo "wait_log 300000 never" > "$t/stay.cmds"
timeout 400 bin/buildat -w 640x400 -l 3 -o sound_mute=1 -C "$t/cc" -D "$t/uc" \
	-s "$link" -c @"$t/stay.cmds" > "$t/stay.log" 2>&1 &
cat=$!; CHECK_PIDS+=($cat)
wait_for_log "$t/s2.log" "Cat joined from .* as a guest by the invite link, back" 60 ||
	fail "Cat not back ($t/stay.log)"
cat > "$t/mod.json" <<'J'
[["nav", "${URL}"], ["waitlog", "accounts: the login page shown", 120], ["wait", 1000],
 ["selall"], ["frames", 2], ["type", "mod"], ["frames", 2], ["key", "Tab"], ["frames", 2],
 ["type", "checkpass12"], ["frames", 2], ["key", "Enter"], ["waitlog", "Joined as mod", 20],
 ["waitlog_any", "player physics enabled", 120], ["wait", 500],
 ["tap", "Button", "Later"], ["frames", 3], ["key", "Escape"], ["waitlog", "pause: the menu shown", 10], ["frames", 3],
 ["tap", "Button", "Invite friends..."],
 ["waitlog", "the invite page: a link at http://.*, 2 guests", 10], ["frames", 5],
 ["shot", "${OUT}/window.png"],
 ["tap", "Button", "End the link"], ["waitlog", "the invite page: no link, 1 guests", 10],
 ["frames", 3], ["shot", "${OUT}/ended.png"]]
J
phone mod "$t/mod.json" "$at/"
[ -z "$(stored)" ] || fail "the link not ended"
grep -aq "Guest Ann's entity .* dropped" "$t/s2.log" || fail "Ann's entity not dropped ($t/s2.log)"
kill -0 $cat && ! grep -aq "Cat's place is given up" "$t/s2.log" ||
	fail "Cat did not stay as the link ended ($t/stay.log)"
kill $cat
wait_for_log "$t/s2.log" "The guest Cat's place is given up" 30 ||
	fail "Cat's name not free once they left ($t/s2.log)"
cat > "$t/ended.json" <<'J'
[["nav", "${URL}"], ["waitlog", "Login refused: This invite link is not valid any more", 120],
 ["waitlog", "accounts: the login page shown", 10], ["frames", 3], ["shot", "${OUT}/ended.png"]]
J
phone ann "$t/ended.json"
cat > "$t/eve.cmds" <<C
wait_log 60000 accounts: the invited guest's name asked
frames 3
text Eve
frames 2
keypress Return
wait_log 10000 Login refused:
quit
C
wrong=WRNGWRNGWRNGWRNGWRNGWRNGWR
for i in 1 2 3 4 5 6; do
	client -C "$t/cc" -D "$t/ue" -s "$at/#invite=$wrong" -c @"$t/eve.cmds" > "$t/eve$i.log" 2>&1 ||
		fail "Eve's try $i ($(grep -a "Command seq" "$t/eve$i.log" | tail -1); $t/eve$i.log)"
	grep -aq "Joined as" "$t/eve$i.log" && fail "a wrong secret let in ($t/eve$i.log)"
	grep -aq "Login refused: Too many failed attempts; try again in" "$t/eve$i.log" && break
done
[ $i -lt 6 ] || fail "wrong secrets not made to wait ($t/s2.log)"
echo "ok: Ann back after a restart with the same entity; the link ended: Ann and wrong secrets refused, the wait at try $i"

# 5
[ -z "$(grep -raFl --include='*.log' -e "$secret" -e "$wrong" "$t")" ] ||
	fail "a secret in a log: $(grep -raFl --include='*.log' -e "$secret" -e "$wrong" "$t" | tr '\n' ' ')"
echo "PASS: an invite link from the pause menu: a phone and a native client in with a name alone, no edit rights, back as the same player over a reload and a restart, the link ended, wrong secrets made to wait, no secret in a log"
# vim: set noet ts=4 sw=4:
