#!/bin/bash
# tier: full
# cost: ~2 min (2026-10-10)
# covers: builtin/accounts/accounts.cpp builtin/accounts/agents.h builtin/accounts/ntfy.h builtin/voxelworld/voxelworld.cpp src/server/main.cpp src/impl/packet_stream.cpp src/client/state.cpp util/raw_client.py
# [SERVER_CAPS]:
#   1. vanilla on the minimal game, 4 sections generated out, a client:
#      the save over 1 MB at shutdown, the range asked for over 40.
#   2. Again with --max-view-range 40 --max-world-mb 1: the
#      client is sent 40 voxels; generation stops, said once.
#   3. An Aitta with --max-players 1: a second account is refused, the
#      server is full.
#   4. A bare connection that defines more than 1024 packet types, one
#      with a name over 128 bytes, or a fragment of more than an 80 MiB
#      packet's, is dropped; one at the limits is not.
#   5. A client whose game used up the packet names goes on: its keepalives
#      and a sync still go to the server.
#
#   util/server_caps_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp server_caps; t=$CHECK_TMP
trap check_cleanup EXIT
cd "$here/Build"
# bgclient <name> <commands> [env...]: in the background, CL its PID
# (timeout's, which passes a kill on to the client)
bgclient(){
	local n=$1; printf "$2" > "$t/$n.cmds"; shift 2
	env "$@" timeout 120 bin/buildat -o launch_ui=launch_menu -s 127.0.0.1:$P -D "$t/$n" \
		-w 640x360 -l 3 -o sound_mute=1 -c @"$t/$n.cmds" > "$t/$n.log" 2>&1 &
	CL=$!
	CHECK_PIDS+=($CL)
}
# client <name> <commands> [env...]: to its end, the drive's failure the check's
client(){
	bgclient "$@"
	wait $CL || fail "the $1 drive ($t/$1.log): $(grep -ao 'Command sequence failed.*' "$t/$1.log" | head -1)"
}
stop(){ kill "$SERVER_PID"; wait "$SERVER_PID" 2>/dev/null; }

# 1.
mkdir -p "$t/d/apps/vanilla/saves/w/luanti"
# The minimal game is singlenode (626ad1876): a floor in air, about 2 kB a
# section, so Luanti's default 2 sections generated out (231 sections) is
# half a megabyte. 4 out is about twice the 1 MB step 2 needs
printf 'enable_damage = false\nmax_block_send_distance = 16\nmax_block_generate_distance = 16\n' \
	> "$t/d/apps/vanilla/saves/w/luanti/world.mt"
start_server "$t/d1.log" "Listening at" 120 auto \
	env BUILDAT_LUANTI_GAME=minimal BUILDAT_LUANTI_SAVE=w \
	bin/buildat_server -u launcher=1 -m ../apps/vanilla -D "$t/d" -l 4 || fail "vanilla did not start"
CHECK_PIDS+=($SERVER_PID)
P=$SERVER_PORT
# Held until the save on disk (the WAL not counted) has passed 1 MB;
# checkpoints and unloads write it
bgclient a 'wait_log 60000 the server put the player\ndelay 100000\nquit\n'
for i in $(seq 500); do
	[ "$(du -sb --exclude='*-wal' "$t/d/apps" | cut -f1)" -gt 1000000 ] && break
	sleep 0.2
done
kill $CL 2>/dev/null; wait $CL 2>/dev/null
stop
size=$(du -sb "$t/d/apps" | cut -f1)
[ "$size" -gt 1000000 ] || fail "the save is only $size bytes"
grep -a "wants [0-9]* voxels of world" "$t/d1.log" | grep -vq "wants \(0\|40\) voxels" ||
	fail "the client asked for no more than 40 ($t/d1.log)"

# 2.
start_server "$t/d2.log" "Listening at" 120 auto \
	env BUILDAT_LUANTI_GAME=minimal BUILDAT_LUANTI_SAVE=w \
	bin/buildat_server -u launcher=1 -m ../apps/vanilla -D "$t/d" -l 4 \
	--max-view-range 40 --max-world-mb 1 || fail "vanilla did not start again"
CHECK_PIDS+=($SERVER_PID)
P=$SERVER_PORT
# The client held there until the server has said both; the 2 s after
# are generation asked for again, the cap said only once
bgclient b 'delay 60000\nquit\n'
wait_for_log "$t/d2.log" "wants 40 voxels of world" 60 &&
	wait_for_log "$t/d2.log" "is at max_disk_mb: nothing new is generated" 30 ||
	fail "the range or the world cap not said ($t/d2.log)"
# The window in which the cap must not be said again
sleep 2
kill $CL 2>/dev/null; wait $CL 2>/dev/null
stop
grep -aq "wants 40 voxels of world" "$t/d2.log" &&
	! grep -a "wants [0-9]* voxels of world" "$t/d2.log" | grep -vq "wants \(0\|40\) voxels" ||
	fail "the range ($(grep -a "voxels of world" "$t/d2.log" | head -3))"
echo "ok: the range capped at 40 voxels"
[ "$(grep -ac "is at max_disk_mb: nothing new is generated" "$t/d2.log")" = 1 ] ||
	fail "the world cap ($t/d2.log)"
echo "ok: generation stopped at 1 MB of save"

# 3. An admin, who adds the players
mkdir -p "$t/srv"
echo "name admin checkpass0" > "$t/srv/first_admin"
start_server "$t/a.log" "Listening at" 120 auto \
	bin/buildat_server -m ../apps/aitta -D "$t/srv" -l 3 --max-players 1 ||
	fail "Aitta did not start"
CHECK_PIDS+=($SERVER_PID)
P=$SERVER_PORT
client adm 'wait_log_any 20000 admin script: done\nquit\n' \
	BUILDAT_AITTA_NAME=admin BUILDAT_AITTA_PASSWORD=checkpass0 \
	BUILDAT_AITTA_ADMIN="$(printf 'add player1 checkpass1\nadd player2 checkpass2')"
# The admin's seat free: the server has seen the client go
wait_for_log "$t/a.log" "disconnected" 20 || fail "the admin's client not gone ($t/a.log)"
# The first player held in until the second is turned away
bgclient p1 'delay 60000\nquit\n' BUILDAT_AITTA_NAME=player1 BUILDAT_AITTA_PASSWORD=checkpass1
p1=$CL
wait_for_log "$t/a.log" "player1 joined" 30 || fail "the first player did not join ($t/a.log)"
client p2 'wait_log_any 30000 Login refused\nquit\n' \
	BUILDAT_AITTA_NAME=player2 BUILDAT_AITTA_PASSWORD=checkpass2
kill $p1; wait $p1 2>/dev/null
grep -aq "player1 joined" "$t/a.log" || fail "the first player did not join ($t/a.log)"
grep -aq "Login of player2 refused: the server is full" "$t/a.log" ||
	fail "the second player let in ($t/a.log)"
echo "ok: the second player refused"

# 4. Bare connections to it that define packet types
python3 -I - "$here/util" "$P" 2> "$t/raw.err" <<'P' ||
import struct, sys
sys.path.insert(0, sys.argv[1])
from raw_client import Raw
port = int(sys.argv[2])
def define(c, n, name):
	c.packet(0, struct.pack("<HI", n, len(name)) + name)
def dropped(c):
	try:
		c.quiet()
	except (AssertionError, OSError):
		return True
# (the types a Raw has defined itself, and quiet()'s, are within the 1024)
c = Raw(port, join=None)
c.quiet()
n = 100 + len(c.ids)
for i in range(n, 100 + 1024):
	define(c, i, b"x:%i" % i if i > n else b"x" * 128)
assert not dropped(c), "dropped at the limits"
define(c, 100 + 1024, b"x:over")
assert dropped(c), "kept past 1024 types"
c = Raw(port, join=None)
define(c, 100 + len(c.ids), b"x" * 129)
assert dropped(c), "kept with a name of 129 bytes"
# [u32 id][u16 index][u16 count][u16 type][u8 flags], nothing in it: 80 MiB is
# 1280 of them
c = Raw(port, join=None)
c.packet(1, struct.pack("<IHHHB", 1, 0, 1280, 1, 0))
assert not dropped(c), "dropped with a fragment of 1280"
c.packet(1, struct.pack("<IHHHB", 2, 0, 1281, 1, 0))
assert dropped(c), "kept with a fragment of 1281"
P
	fail "the packet types: $(tail -1 "$t/raw.err") ($t/raw.err, $t/a.log)"
[ "$(grep -ac "dropping it" "$t/a.log")" = 3 ] || fail "the drops not logged ($t/a.log)"
echo "ok: a peer over 1024 packet types, a 128-byte name or 1280 fragments dropped, one at them kept"
stop

# 5. The client says it is there every 5 s it sends nothing (KEEPALIVE_US)
app="$here/local/check/server_caps_names" # (a boxed server reads nothing in /tmp)
mkdir -p "$app/main/client_lua"
cat > "$app/main/meta.json" <<'J'
{"engine_api": 2, "client_main": "init.lua", "disable_cpp": true, "dependencies": [
	{"module": "network"}, {"module": "client_lua"}, {"module": "client_data"}]}
J
cat > "$app/main/client_lua/init.lua" <<'L'
local magic = require("buildat/core/urho3d")
local log = buildat.Logger("names")
for i = 1, 1100 do
	buildat.send_packet("names:" .. i, "")
end
local t0 = buildat.get_time_us()
magic.SubscribeToEvent("Update", function()
	if t0 and buildat.get_time_us() - t0 > 6e6 then
		t0 = nil
		log:info("6 s on")
	end
	buildat.redraw(buildat.get_time_us() + 1e5)
end)
L
start_server "$t/n.log" "Listening at" 120 auto \
	bin/buildat_server -m "$app" -D "$t/names" -l 3 || fail "the names' server did not start"
CHECK_PIDS+=($SERVER_PID)
P=$SERVER_PORT
client names 'wait_log 30000 6 s on\nsync 5000\nquit\n'
grep -aq "Exception in send_packet: Out of packet types" "$t/names.log" ||
	fail "the names were not used up ($t/names.log)"
echo "ok: a client whose game used up the packet names goes on"
echo "PASS: every step above held"
