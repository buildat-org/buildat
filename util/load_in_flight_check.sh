#!/bin/bash
# tier: quick
# cost: ~30 s (2026-12-05)
# covers: src/impl/packet_stream.cpp src/client/state.cpp src/client/app_lua.h src/client/app_lua_aitta.h builtin/luanti/client_lua/client.lua apps/vanilla/main/client_lua/init.lua
# [LOAD_IN_FLIGHT]: the loading screen's second stripe says what is
# arriving when nothing has been whole for half a second.
#   1. Vanilla on a fixture game (the minimal game and a 1.2 MB loading
#      picture of noise, made here) over a 300 KB/s link (util/netsim.py):
#      "load: last flight luanti:loading_picture" lines, its bytes growing over
#      its ~4 s, and after them what is whole again or the world in.
#   2. The minimal game, joined directly: no flight line.
# simplified: native only; the web's socket feeds the same buffer
# (state.cpp's read_socket()).
#   util/load_in_flight_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp load_in_flight; t=$CHECK_TMP
# The fixture: vanilla sends a game's menu/background*.png at each join
# (main.cpp's send_loading_picture), one packet; noise does not compress
G=$t/games/flight
mkdir -p "$G/menu"
cp -r "$here/builtin/luanti/minimal_game/." "$G/"
python3 -I -c "
import os, sys
from PIL import Image
Image.frombytes('RGB', (640, 640), os.urandom(640 * 640 * 3)).save(sys.argv[1])" \
	"$G/menu/background.png" || fail "the loading picture"
serve(){ # game save
	mkdir -p "$t/$2/apps/vanilla/saves/$2/luanti" "$t/$2/shared/vanilla/games"
	[ "$1" = minimal ] || cp -r "$G" "$t/$2/shared/vanilla/games/"
	echo "enable_damage = false" > "$t/$2/apps/vanilla/saves/$2/luanti/world.mt"
	BUILDAT_LUANTI_GAME=$1 BUILDAT_LUANTI_SAVE=$2 start_server "$t/$2.srv.log" \
		"STATUS Listening" 180 auto "$here/Build/bin/buildat_server" -u launcher=1 \
		-A 127.0.0.1 -m "$here/apps/vanilla" -D "$t/$2" -l 3 ||
		fail "the $1 server ($t/$2.srv.log)"
	CHECK_PIDS+=($SERVER_PID)
}
printf "wait_log 60000 load: the world is in\nquit\n" > "$t/cmds"
client(){ run_client 60 "$1" timeout 120 "$here/Build/bin/buildat" -C "$t/$2.c" \
	-D "$t/$2.u" -w 800x450 -l 3 -o sound_mute=1 -s "$3" -c @"$t/cmds" ||
	fail "the $2 drive ($1): $(grep -ao 'Command sequence failed.*\|run_client: .*' "$1" | head -1)"; }

# 1.
serve flight fl
LINK=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 "$here/util/netsim.py" --listen "$LINK" --to "127.0.0.1:$SERVER_PORT" \
	--delay 0 --rate 2400 > "$t/netsim.log" 2>&1 &
ns=$!
CHECK_PIDS+=($ns)
for _ in $(seq 50); do
	grep -q "netsim: listening" "$t/netsim.log" && break
	kill -0 $ns 2>/dev/null || fail "netsim exited ($t/netsim.log)"
	sleep 0.2
done
grep -q "netsim: listening" "$t/netsim.log" || fail "netsim did not listen ($t/netsim.log)"
client "$t/fl.log" fl "127.0.0.1:$LINK"
grep -aq "load: the world is in" "$t/fl.log" || fail "the fixture not loaded ($t/fl.log)"
grep -aq "loading picture: background.png of 1 " "$t/fl.srv.log" ||
	fail "the fixture's picture not sent ($t/fl.srv.log)"
grep -a "vanilla : load: last" "$t/fl.log" | sed 's/.*load: last //' | uniq -c | cut -c1-120 | head -20
python3 - "$t/fl.log" <<'PY' || fail "the packet in flight ($t/fl.log)"
import re, sys
# And the world in, which can come before the next half second's line
lines = [l.split("vanilla : load: ", 1)[1].strip().replace("last ", "", 1)
         for l in open(sys.argv[1], errors="replace")
         if "vanilla : load: last " in l or "vanilla : load: the world is in" in l]
fl = [(i, m.group(1), float(m.group(2))) for i, l in enumerate(lines)
      for m in [re.match(r"flight (\S+)  ([0-9.]+) of", l)] if m]
assert fl, "no flight line"
# The picture's packet (main.cpp's send_loading_picture), not any that grew
name = "luanti:loading_picture"
one = [(i, v) for i, n, v in fl if n == name]
assert len(one) >= 2, "%d lines of %s, of %s" % (len(one), name,
                                                 sorted(set(n for _, n, _ in fl)))
mb = [v for _, v in one]
assert mb == sorted(mb) and mb[-1] > mb[0], "not growing: %s" % mb
assert any(not l.startswith("flight") for l in lines[one[-1][0] + 1:]), "nothing whole after it, nor the world in"
print("ok: %s in flight on %d lines, %.2f to %.2f MB" % (name, len(mb), mb[0], mb[-1]))
PY

# 2.
serve minimal mn
client "$t/mn.log" mn "127.0.0.1:$SERVER_PORT"
grep -aq "load: the world is in" "$t/mn.log" || fail "minimal not loaded ($t/mn.log)"
grep -a "vanilla : load: last flight" "$t/mn.log" && fail "a flight line on a small world ($t/mn.log)"
echo "PASS: a large packet arriving is said with its bytes, a small world's join says none"
