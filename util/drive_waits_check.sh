#!/bin/bash
# tier: quick
# cost: ~1 min (2026-10-29)
# covers: src/client/command_seq.cpp src/client/command_seq_run.h src/client/state.cpp builtin/network/network.cpp builtin/network/network_web.cpp src/server/state.cpp client/api.lua util/web_drive.js apps/drive_waits_check/** src/client/app.cpp src/client/preferences.h
# [DRIVE_WAITS]: a drive's frames, idle and sync against
# apps/drive_waits_check, whose client asks the server to act (answered
# half a second later, in the module's own thread) and drains a queue of
# 300 five a frame, registered as the idle source "dwc queue".
# Natively: the answer is not in at once, and is after a sync; frames 30
# is 30 of the client's Update; idle 100 fails naming the queue, and idle
# passes with the queue empty. Then in headless Chrome (web_drive.js's
# steps; skipped without web/ or Chrome): the answer in after sync, 30
# frames about as many of the page's animation frames, idle failing and
# passing the same; and the UI fit held at its floor by a box (`event
# fit_box`) one pixel taller than the floor's root. [WEB_FRAME_CAP] With
# max_fps 20: 20 frames a second in the page, a pointer's moves too, but
# every turn with a press; frames asked for ahead step the time that went.
#   util/drive_waits_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
export BUILDAT_STARPORT_DEFAULT=https://127.0.0.1:9
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp drive_waits; t=$CHECK_TMP
start_server "$t/srv.log" "STATUS Listening" 300 auto \
	"$here/Build/bin/buildat_server" -A 127.0.0.1 \
	-m "$here/apps/drive_waits_check" -D "$t/s" -C "$t/s.cache" -l 3 \
	-W "$here/web" || fail "the server ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
client(){ # log, commands
	printf "$2" > "$t/cmds"
	run_client 60 "$1" timeout 90 "$here/Build/bin/buildat" -C "$t/c" \
		-D "$t/u" -w 320x240 -l 3 -o sound_mute=1 \
		-s "127.0.0.1:$SERVER_PORT" -c @"$t/cmds"
}
check(){ # log, n: the nth "event check" line
	grep -a "dwc: check:" "$1" | sed -n "$2p"
}

client "$t/a.log" 'wait_log_any 60000 dwc: started\nevent check\nsync 5000
event check\nevent mark\nframes 30\nevent mark\nidle 20000\nevent check\n' ||
	fail "the native drive ($t/a.log)"
check "$t/a.log" 1 | grep -q "acted no" ||
	fail "the answer was in before the sync: no test of it ($t/a.log)"
check "$t/a.log" 2 | grep -q "acted yes" ||
	fail "the answer not in after sync ($t/a.log)"
marks=($(grep -ao "dwc: mark: frame [0-9]*" "$t/a.log" | grep -o "[0-9]*$"))
n=$((${marks[1]:-0} - ${marks[0]:-0}))
[ ${#marks[@]} = 2 ] && [ $n -ge 30 ] && [ $n -le 31 ] ||
	fail "frames 30 was $n Updates ($t/a.log)"
check "$t/a.log" 3 | grep -q "queue 0$" ||
	fail "idle passed with the queue not empty ($t/a.log)"

client "$t/b.log" 'wait_log_any 60000 dwc: started\nidle 100\n' &&
	fail "idle 100 passed with the queue full ($t/b.log)"
grep -aq "Command sequence failed: idle: not in 100 ms: .*dwc queue [0-9]" "$t/b.log" ||
	fail "idle failed without naming the queue ($t/b.log)"
echo "native: sync waited for the answer, frames 30 = $n Updates, idle: $(grep -ao "idle: not in 100 ms: .*" "$t/b.log" | head -1)"

if [ ! -f "$here/web/buildat.wasm" ] ||
		! command -v "${CHROME:-google-chrome}" > /dev/null; then
	echo "PASS: (native; the web SKIPPED: no web/ or Chrome)"; exit 0
fi
cat > "$t/steps.json" <<'J'
[
	["nav", "${URL}"],
	["waitlog", "dwc: started", 120],
	["sync", 5000],
	["waitlog", "dwc: acted", 0.3],
	["eval", "window.dwcRaf = 0, (function f(){ window.dwcRaf++; requestAnimationFrame(f); })(), 1"],
	["frames", 30],
	["eval", "window.dwcRaf"],
	["until", "window.dwcRaf >= 25 && window.dwcRaf <= 40", 0.5],
	["idle", 20000],
	["waitlog", "dwc: drained", 0.3]
]
J
WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" "$here/util/web_drive.sh" chrome \
	drive_waits_check "$t/steps.json" "$t/web" > "$t/web.log" 2>&1 ||
	fail "the web drive ($t/web.log)"
cat > "$t/steps2.json" <<'J'
[
	["nav", "${URL}"],
	["waitlog", "dwc: started", 120],
	["idle", 100]
]
J
WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" "$here/util/web_drive.sh" chrome \
	drive_waits_check "$t/steps2.json" "$t/web2" > "$t/web2.log" 2>&1 &&
	fail "web: idle 100 passed with the queue full ($t/web2.log)"
grep -aq "idle: not in 100 ms: .*dwc queue [0-9]" "$t/web2.log" ||
	fail "web: idle failed without naming the queue ($t/web2.log)"
# The UI fit: a box a pixel taller than the floor's root keeps the fit at
# the floor (kit_touch_panes' world menu, 2026-12-02: read as the root's
# own after the fit, the scale went back up with its foot off the screen)
cat > "$t/steps3.json" <<'J'
[
	["nav", "${URL}"],
	["waitlog", "dwc: started", 120],
	["event", "fit_box"],
	["waitlog", "UI scale fitted to the screen: x0.5, by UIElement \"fit_box\"", 10],
	["frames", 30],
	["event", "mark"],
	["waitlog", "dwc: mark", 10]
]
J
WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" "$here/util/web_drive.sh" chrome \
	drive_waits_check "$t/steps3.json" "$t/web3" > "$t/web3.log" 2>&1 ||
	fail "web: the fit_box drive ($t/web3.log)"
awk '/UI scale fitted.*fit_box/ { s = 1; next } s && /UI scale fitted/ { bad = 1 }
	END { exit !s || bad }' "$t/web3/page.log" ||
	fail "web: the fit left the floor with the box up ($t/web3/page.log)"
# ... and a box that follows the root two frames late (a HUD in its
# Update) makes a fit as the page shrinks, and once it is the root's size
# again the fit goes back to x1
cat > "$t/steps4.json" <<'J'
[
	["nav", "${URL}"],
	["waitlog", "dwc: started", 120],
	["event", "fit_follow"],
	["waitlog", "dwc: fit_follow", 10],
	["frames", 5],
	["viewport", 1000, 700],
	["waitlog", "UI scale fitted to the screen: x0\\.[0-9]*, by UIElement \"fit_follow\"", 10],
	["waitlog", "UI scale fitted to the screen: x1$", 10]
]
J
WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" "$here/util/web_drive.sh" chrome \
	drive_waits_check "$t/steps4.json" "$t/web4" > "$t/web4.log" 2>&1 ||
	fail "web: the fit by a box following the root did not go back to x1 ($t/web4.log)"
# [WEB_FRAME_CAP] The frame limit: the frames and the page's clock at marks
# over 3 s at rest, over 3 s of a mouse move each turn, over 60 turns with a
# button's press or lift each; then frames asked for ahead
cat > "$t/steps5.json" <<'J'
[
	["nav", "${URL}?pref=max_fps=20"],
	["waitlog", "dwc: started", 120],
	["idle", 30000],
	["eval", "window.dwcSend = (kind, ms, n) => { const t0 = performance.now(); let i = 0; window.dwcOn = 1; (function f(){ const k = kind || (i % 2 ? 'mouseup' : 'mousedown'); Module.canvas.dispatchEvent(new MouseEvent(k, {bubbles: true, clientX: 200 + i % 60, clientY: 200})); i++; if(performance.now() - t0 < ms || i < n) requestAnimationFrame(f); else window.dwcOn = 0; })(); }, 1"],
	["event", "mark"], ["waitlog", "dwc: mark", 10], ["eval", "'at ' + performance.now()"],
	["wait", 3000],
	["event", "mark"], ["waitlog", "dwc: mark", 10], ["eval", "'at ' + performance.now()"],
	["eval", "dwcSend('mousemove', 3000, 0), 1"], ["until", "!window.dwcOn", 20],
	["event", "mark"], ["waitlog", "dwc: mark", 10], ["eval", "'at ' + performance.now()"],
	["eval", "dwcSend(null, 0, 60), 1"], ["until", "!window.dwcOn", 20],
	["event", "mark"], ["waitlog", "dwc: mark", 10],
	["event", "timed"], ["waitlog", "dwc: timed", 20]
]
J
WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/" "$here/util/web_drive.sh" chrome \
	drive_waits_check "$t/steps5.json" "$t/web5" > "$t/web5.log" 2>&1 ||
	fail "web: the max_fps drive ($t/web5.log)"
python3 -I - "$t/web5/page.log" "$t/web5.log" <<'PY' || fail "web: max_fps 20 ($t/web5.log, $t/web5/page.log)"
import re, sys
page, log = (open(p, errors="replace").read() for p in sys.argv[1:])
n = [int(x) for x in re.findall(r"dwc: mark: frame (\d+)", page)]
at = [float(x) / 1000 for x in re.findall(r'eval: "at ([\d.]+)"', log)]
assert len(n) == 4 and len(at) == 3, (n, at)
rest, moves = ((n[i + 1] - n[i]) / (at[i + 1] - at[i]) for i in (0, 1))
print("web: max_fps 20: %.1f a second at rest, %.1f with a move each turn, %d over 60 turns with "
      "a press or a lift" % (rest, moves, n[3] - n[2]))
# (each mark's event is a frame of its own)
assert 14 <= rest <= 23 and 14 <= moves <= 23 and n[3] - n[2] >= 55
f, went = re.search(r"dwc: timed: (\d+) frames, ([\d.]+) of the time", page).groups()
print("web: %s frames asked for 30 ms ahead in 3 s: %s of the time stepped" % (f, went))
assert 0.85 <= float(went) <= 1.15
PY
echo "PASS: sync, frames and idle, native and web; the UI fit kept at its floor ($(grep -ao "eval: [0-9]*" "$t/web.log" | tail -1 | sed 's/eval:/page frames for 30:/'))"
