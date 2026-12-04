#!/bin/bash
# tier: full
# cost: ~8 min (2026-10-19)
# covers: apps/floorplanner/main/client_lua/editor.lua apps/floorplanner/main/client_lua/daylight.lua apps/floorplanner/main/client_data/fp_frame.xml
# [FP_WHITE_CONNECT]: the 3D view lit on every connect. A server with the
# large plan (apps/floorplanner/test/large_plan.fpplan) imported by a
# user, then 20 connects of that user in a row through util/netsim.py
# (80 ms, 2000 kbit/s), one client directory for all: the first picks 3D
# (F2), the rest come back to it as the view saved (editor.lua's
# restore_view), under the lighting with the drawn probes ("pbr_cube" in
# the client's storage, as the user's was). That was white on every
# connect: the move timing's M.probe_ready (a function) over the probes'
# table of that name raised in the tick before the frame's white was made,
# and a 3D frame drawn without fp_frame.xml's textures lost them for good.
# A shot 3 and 10 s after each entry. Asserted: no "Could not find
# resource generated/" and no Lua error in a client's log, and each
# settled shot's mean within 12 of the connects' median (a white one
# read 200 and over).
# First, on a local plan: the 3D view lit when a box was placed in 2D
# before the plan was ever seen in 3D. A palette entry 100 % reflective,
# a box of it put with the Object tool in 2D, then 3D looking down at it:
# the sky's reflection cube was never drawn (daylight.lua's flush() did
# not tick it), its texels were the GPU's leftovers, and one such frame
# read 175 against 76 lit. Then a new GL context (Antialiasing 2x in the
# client's settings, as F11 does), whose cube and the lighting's other
# textures written from Lua are new with nothing in them (white, 181,
# with only the cube drawn again). Asserted: "fp sky cube: drawn" once,
# for the first 3D view, and "redrawn" for the new context -- a driver
# that zeroes new
# memory (llvmpipe, WebGL) reflects black and passes the shots -- and
# each 3D shot's mean under 140.
#   apps/floorplanner/white_connect_check.sh [connects]
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
n=${1:-20}
check_tmp fp_white; t=$CHECK_TMP
trap check_cleanup EXIT
cd "$here/Build"
cat > "$t/refl.cmds" <<C
wait_log 60000 Entered the plan
frames 3
click Button "Start editing"
sync 5000
frames 3
click Button "New entry"
sync 5000
frames 5
click LineEdit "0" 200 366
frames 3
keypress End
keydown shift
keypress Home
keyup shift
text 100
keypress Return
sync 5000
frames 5
keypress o
mouse_pos 600 400
frames 3
mouse_click left
sync 5000
frames 10
event fp_elec cam3d 700 2500 -1200 0 55
frames 60
screenshot $t/refl.png
keypress Escape
frames 3
keypress Escape
wait_log 5000 Pause menu shown
click Button "Client settings..."
wait_log 5000 Game settings shown
delay 500
mouse_pos 550 400
$(for _ in $(seq 25); do echo "mouse_wheel -1"; done)
delay 500
click DropDownList "dropdown_multisampling"
wait_log 3000 dropdown_multisampling open
frames 3
click Text "2x"
wait_log 10000 screen mode changed
keypress Escape
wait_log 5000 Pause menu shown
keypress Escape
frames 3
event fp_elec cam3d 700 2500 -1200 0 55
frames 60
screenshot $t/reset.png
quit
C
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=refl timeout 240 bin/buildat -o launch_ui=launch_menu \
	-w 1100x800 -u 1 -l 3 -o sound_mute=1 -C "$t/rc" -D "$t/ru" -a app/floorplanner/play \
	-c @"$t/refl.cmds" > "$t/refl.log" 2>&1 ||
	fail "the reflective box's drive ($t/refl.log: $(grep -a "Command sequence failed" "$t/refl.log" | tail -1))"
grep -aq "Palette [0-9]*: reflect 0 -> 1000" "$t/refl.log" && grep -aq "Placed Box" "$t/refl.log" ||
	fail "no reflective entry or no box placed ($t/refl.log)"
# Redrawn on every ScreenMode, which a window manager's resize sends too:
# at least once after the multisampling change
grep -av "command: \|wait_log" "$t/refl.log" > "$t/refl.out"
drawn=$(grep -ac "fp sky cube: drawn" "$t/refl.out")
redrawn=$(sed -n '/dropdown_multisampling open/,$p' "$t/refl.out" | grep -ac "fp sky cube: redrawn")
[ "$drawn" = 1 ] && [ "$redrawn" -ge 1 ] ||
	fail "the sky's cube drawn $drawn times (want 1), redrawn $redrawn after the new GL context (want 1 or more) ($t/refl.log)"
python3 -I - "$t/refl.png" "$t/reset.png" <<'PY' || fail "the 3D view white after a box placed in 2D or a new GL context ($t)"
import sys
from PIL import Image, ImageStat
for p in sys.argv[1:]:
    m = sum(ImageStat.Stat(Image.open(p).convert("RGB")).mean) / 3
    print("a reflective box placed in 2D, then 3D: %s mean %.0f" % (p.split("/")[-1], m))
    assert m < 140, p
PY
start_server "$t/srv.log" "STATUS Listening" 90 auto bin/buildat_server -m ../apps/floorplanner \
	-D "$t/srv" -l 3 || fail "the server ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$t/srv.log" "setup code" 30 # may come after Listening
code=$(grep -ao "setup code [A-Z0-9]*" "$t/srv.log" | tail -1 | awk '{print $3}')
for i in $(seq 50); do
	np=$((29700 + RANDOM % 300))
	port_taken $np || break
done
python3 "$here/util/netsim.py" --listen $np --to localhost:$SERVER_PORT --delay 80 --rate 2000 \
	> "$t/netsim.log" 2>&1 &
CHECK_PIDS+=($!)
wait_for_log "$t/netsim.log" "netsim: listening" 10 || fail "netsim ($t/netsim.log)"
# client <name> <password> <dir> <cmds> <log> [env...]
client() {
	local name=$1 pw=$2 dir=$3 cmds=$4 log=$5; shift 5
	env BUILDAT_FP_NAME=$name BUILDAT_FP_PASSWORD=$pw "$@" timeout 150 bin/buildat \
		-o launch_ui=launch_menu -s localhost:$np -D "$dir" -w 1100x800 -l 3 \
		-o sound_mute=1 -c @"$cmds" > "$log" 2>&1
}
printf '%s\n' "wait_log_any 20000 admin script: done" quit > "$t/adm.cmds"
client adm adminpass12 "$t/adm" "$t/adm.cmds" "$t/adm.log" BUILDAT_FP_CODE=$code \
	BUILDAT_FP_CREATE=1 "BUILDAT_FP_ADMIN=add pl plpass1234" || fail "the admin ($t/adm.log)"
mkdir -p "$t/pl/exports"
cp "$here/apps/floorplanner/test/large_plan.fpplan" "$t/pl/exports/"
cat > "$t/imp.cmds" <<C
wait_log 60000 Plans:
frames 3
click Button "Import a plan..."
delay 500
click Button "Choose a file..."
wait_log 5000 The file picker at
delay 500
click Button "large_plan.fpplan"
delay 1000
click Button "Import"
wait_log 60000 Entered the plan
delay 1000
mouse_pos 800 600
delay 200
mouse_down left
delay 100
mouse_up left
delay 200
keydown F2
delay 150
keyup F2
delay 3000
quit
C
client pl plpass1234 "$t/pl" "$t/imp.cmds" "$t/imp.log" || fail "the import ($t/imp.log)"
printf pbr_cube > "$t/pl/servers/localhost_$np/lighting"
for i in $(seq $n); do
	cat > "$t/c$i.cmds" <<C
wait_log 90000 Entered the plan
delay 3000
screenshot $t/c${i}_a.png
delay 7000
screenshot $t/c${i}_b.png
quit
C
	client pl plpass1234 "$t/pl" "$t/c$i.cmds" "$t/c$i.log" BUILDAT_FP_PLAN=large_plan ||
		fail "connect $i ($t/c$i.log)"
done
python3 -I - "$t" $n <<'PY' || fail "a connect not lit as the others ($t)"
import sys, statistics
from PIL import Image, ImageStat
t, n = sys.argv[1], int(sys.argv[2])
def mean(p):
    return sum(ImageStat.Stat(Image.open(p).convert("RGB")).mean) / 3
rows = []
for i in range(1, n + 1):
    # Up to the drive's quit: past it the check box's slow client once ran
    # a tick on a lost device ("Texture creation while device is lost",
    # rebuild.lua's room table texture), the shutdown's, not the connect's
    log = open("%s/c%d.log" % (t, i), errors="replace").read().split("command: quit")[0]
    assert "The view of large_plan put back: 3d" in log, ("not back in 3D", i)
    rows.append((mean("%s/c%d_a.png" % (t, i)), mean("%s/c%d_b.png" % (t, i)),
            "Could not find resource generated/" in log or "Runtime error" in log))
for i, (a, b, missing) in enumerate(rows, 1):
    print("connect %d: mean %.0f, settled %.0f%s" % (i, a, b, ", a texture missing or a Lua error" if missing else ""))
med = statistics.median(b for _, b, _ in rows)
bad = [i for i, (_, b, m) in enumerate(rows, 1) if m or abs(b - med) > 12]
assert not bad, ("median %.0f" % med, bad)
PY
echo "PASS: $n connects through netsim, each lit as the others"
