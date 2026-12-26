#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1.5 min (2026-12-26)
# covers: extensions/launch_menu/** extensions/ui_utils/init.lua extensions/serverlist/init.lua client/core/uistack/init.lua client/core/network/init.lua client/core/urho3d/overlay.lua apps/starport/main/client_lua/** apps/aitta/main/client_lua/** apps/hearth/main/client_lua/** builtin/accounts/client_lua/**
# [CLIENT_IDLE_FRAMES] The launcher and the service apps' pages draw only
# when something changes. One client on a headless weston's Xwayland:
#   1. Home at rest: 5 s with a few frames, the picture the same;
#   2. Servers at rest: a frame a second (the LAN list read), the same; a
#      LAN game announcing itself then (a datagram that stays on this
#      machine) is drawn;
#   3. an app of no idle frames of its own, launched from Home: each turn
#      drawn; left, Home still again;
#   4. Starport, Aitta and Hearth joined from Home: each page as 1; an
#      answer that comes a while after its click (the server stopped by a
#      signal meanwhile) drawn;
#   5. each left to Home: still again.
# Read from the client's "idle frames" lines (-l 4) and wait_log_absent's
# count of the frames drawn. KEEP_TMP=1 keeps the screenshots; MEASURE=1
# prints the counts at rest and asserts nothing of them.
#   util/page_still_frames_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v weston > /dev/null || skip "no weston"
check_tmp page_still_frames; t=$CHECK_TMP
trap check_cleanup EXIT
cd "$here/Build"
check_build
# (a pointer over a window on the user's screen is input; pixman: the
# compositor on no GPU)
weston --backend=headless --renderer=pixman --xwayland \
	--socket=buildat-pages-$$ --width=1100 --height=800 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
d=
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
export DISPLAY=$d
egl=$(ls /usr/share/glvnd/egl_vendor.d/*_mesa.json 2>/dev/null | head -1)
[ -n "$egl" ] && export __EGL_VENDOR_LIBRARY_FILENAMES=$egl
servers=()
for a in starport:SP aitta:AITTA hearth:HEARTH; do
	n=${a%:*} v=BUILDAT_${a#*:}
	start_server "$t/$n.log" "setup code" 300 auto \
		bin/buildat_server -m ../apps/$n -D "$t/$n" -l 3 ||
		fail "$n did not start ($t/$n.log)"
	CHECK_PIDS+=($SERVER_PID)
	servers+=("$n:$SERVER_PORT:$SERVER_PID")
	export "${v}_NAME=admin" "${v}_PASSWORD=checkpass12" "${v}_CREATE=1" \
		"${v}_CODE=$(grep -ao "setup code [A-Z0-9]*" "$t/$n.log" | cut -d' ' -f3)"
done

cat > "$t/p.py" <<'PY'
import json, os, re, signal, socket, subprocess, sys, time
from PIL import Image, ImageChops
t, CL = sys.argv[1:3]
S = {n: (int(p), int(pid)) for n, p, pid in (x.split(":") for x in sys.argv[3:])}
MEASURE = bool(os.environ.get("MEASURE"))
def ok(what):
    print("ok:", what, flush=True)
def until(f, what, secs=10):
    for i in range(secs * 10):
        v = f()
        if v:
            return v
        time.sleep(0.1)
    raise AssertionError("not in %d s: %s" % (secs, what))
def log():
    # (without the drive's own words)
    return "\n".join(l for l in open(CL, errors="replace").read().split("\n")
        if "command: " not in l and "wait_log" not in l)
def raw():
    return open(CL, errors="replace").read()
def cmd(*lines):
    os.write(3, ("\n".join(lines) + "\n").encode())
def step(regex, *lines, secs=20):
    m = len(log())
    cmd(*lines)
    return until(lambda: re.search(regex, log()[m:]), regex, secs)
def shot(name):
    f = "%s/%s.png" % (t, name)
    m = len(raw())
    cmd("screenshot " + f)
    until(lambda: "Wrote screenshot" in raw()[m:], name)
    return Image.open(f).convert("RGB")
def passed(ms):
    """The frames drawn in the time"""
    m = len(raw())
    cmd("wait_log_absent %d nothing at all" % ms)
    return int(until(lambda: re.search(r"not seen in %d ms, (\d+) frames" % ms,
        raw()[m:]), "the wait", ms // 1000 + 10).group(1))
def rest(what, limit=6):
    if not MEASURE:
        # From when it went still with nothing due soon
        time.sleep(1)
        until(lambda: re.findall(r"idle frames: still after frame", log()[-3000:]),
            what + ": still")
    else:
        time.sleep(3)
    a = shot("%s_a" % what)
    n = passed(5000)
    b = shot("%s_b" % what)
    print("%s: %d frames in 5 s at rest" % (what, n), flush=True)
    if not MEASURE:
        assert n <= limit, (what, "frames in 5 s at rest", n)
        assert ImageChops.difference(a, b).getbbox() is None, what + ": the picture changed"
    return b
def differs(a, b, what):
    assert ImageChops.difference(a, b).getbbox() is not None, what + ": not drawn"

# 1. and 2.
until(lambda: re.search(r"launch_menu: \d+ rows in", log()), "Home", 60)
cmd("mouse_pos 2 2")
rest("home")
step(r"LAN: 0 heard", "click Button \"Servers\"", "frames 3", "mouse_pos 2 2")
a = rest("servers", 12)
if MEASURE:
    cmd("keypress Escape")
else:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 0)
    s.sendto(json.dumps({"buildat_lan": 1, "name": "A LAN game", "app": "x",
        "version": "1", "port": 20000, "players": 1}).encode(),
        ("239.255.29.50", 29599))
    until(lambda: "LAN: 1 heard" in log(), "the LAN game", 5)
    # (the frame drawn, not one the screenshot's own step brings)
    differs(a, shot("servers_lan"), "the LAN game")
    ok("a LAN game announced at rest is drawn")
    cmd("keypress Escape", "frames 3")
    # 3.
    step(r'rows for "contentdb"', "text contentdb")
    step(r"idle frames off", "frames 3", "keypress Return")
    until(lambda: "menu: ContentDB " in log(), "the app", 60)
    n = passed(2000)
    assert n >= 20, ("an app launched from Home: frames in 2 s", n)
    ok("an app with no idle frames of its own: %d frames in 2 s" % n)
    step(r"back to Home", "keypress Escape")
    cmd("mouse_pos 2 2")
    rest("home_again")

# 4. and 5.
CLICK = {"starport": "Listings", "aitta": "Review releases", "hearth": "Notifications"}
for n in S:
    m = len(log())
    step(r"Joined as admin", "event join 127.0.0.1:%d" % S[n][0], secs=60)
    until(lambda: "accounts: ntfy asked" in log()[m:], n + ": the ntfy question", 30)
    cmd("frames 5", "screenshot %s/%s_ntfy.png" % (t, n))
    step(r"server window: (closed|the header)", "click Button \"Later\"")
    cmd("mouse_pos 2 2", "frames 5")
    a = rest(n)
    if not MEASURE:
        # The server held still while its page is asked for: the client goes
        # still, and the answer is drawn when it comes
        os.kill(S[n][1], signal.SIGSTOP)
        m = len(log())
        cmd("click Button \"%s\"" % CLICK[n], "frames 3", "mouse_pos 2 2",
            "wait_log_absent 3000 nothing at all")
        time.sleep(1.8)
        still = [x for x in re.findall(r"idle frames: still after frame (\d+)", log()[m:])]
        assert still, n + ": not still while its server says nothing"
        m = len(log())
        os.kill(S[n][1], signal.SIGCONT)
        r = until(lambda: re.search(r"idle frames: frame \d+ after (\d+) ms still: redraw\(\)",
            log()[m:]), n + ": a frame for the answer", 3)
        until(lambda: re.search(r"idle frames: still after frame", log()[m + r.end():]),
            n + ": still again", 5)
        until(lambda: "not seen in 3000 ms" in raw()[m:], "the wait", 5)
        differs(a, shot(n + "_answer"), n + "'s late answer")
        ok("%s: an answer that came at rest: \"%s\", drawn" % (n, r.group(0)))
    step(r"(accounts|hearth): exit dialog", "click Button \"×\"")
    step(r"launch_menu: back to Home", "frames 5", "keypress Q")
    if not MEASURE:
        rest("home_after_" + n)
cmd("quit")
PY
mkfifo "$t/c.cmd"
timeout 280 bin/buildat -o launch_ui=launch_menu -C "$t/client_cache" -D "$t/cu" \
	-w 1000x700 -l 4 -o sound_mute=1 -c - < "$t/c.cmd" > "$t/c.log" 2>&1 &
CHECK_PIDS+=($!)
exec 3> "$t/c.cmd"
python3 -I "$t/p.py" "$t" "$t/c.log" "${servers[@]}" 3>&3 ||
	fail "the steps ($t/c.log)"
exec 3>&-
echo "PASS: the launcher's Home and Servers, Starport's, Aitta's and Hearth's pages still at rest, what arrives then drawn; an app with no idle frames of its own drawn each turn"
