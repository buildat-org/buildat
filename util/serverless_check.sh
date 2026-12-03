#!/bin/bash
# tier: full
# cost: ~1 min (2026-10-10)
# covers: src/server/wasm_build.cpp src/impl/aitta.cpp src/client/app.cpp src/client/preferences.h src/client/app_lua.h src/client/app_lua_aitta.h src/client/state.cpp client/api.lua client/packet.lua client/core/starport/init.lua client/core/aitta/init.lua extensions/launch_menu/screens.lua
# [SERVERLESS_PLAY]: an app's client half with no server, natively, by
# BUILDAT_RUN. A small app (client_main, a texture in client_data):
#   1. As dev:sl: buildat.serverless() true, a packet sent twice said
#      once, the texture loaded, a stored value written; Escape leaves it
#      to the launcher's Home. Again: the value read back. The stored
#      file made a link out: not followed ([SECURITY_RUN_7]).
#   2. Published to a local Aitta as tester/sl with "serverless": true,
#      BUILDAT_RUN=tester/sl with that Aitta in the settings: installed
#      (the signature checked) and run.
#   3. On the web: a play server's page (headless Chrome) with that Aitta
#      in its starport.json, at #run=tester/sl: the same release run in
#      the browser, cube drawn by the browser's instance of its .wasm.
# Its second module, cube, is apps/sample_wasm_only's client: "client_main":
# "wasm" and a wasm/ in C ([WASM_MAIN_WEB_PATHS]). As dev:sl the client
# builds the .wasm; the release carries none, its Aitta builds it, and the
# installed package runs that one, never building its wasm/.
#   util/serverless_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp serverless; t=$CHECK_TMP
b="$here/Build/bin/buildat"

app=$t/u/dev_apps/sl
mkdir -p "$app/main/client_lua" "$app/main/client_data"
cp "$here/3rdparty/Urho3D/bin/Data/Textures/LogoLarge.png" "$app/main/client_data/dot.png"
echo '{"engine_api": 2, "kind": "app", "client_main": "init.lua"}' > "$app/main/meta.json"
mkdir -p "$app/cube"
cp -r "$here/apps/sample_wasm_only/main/wasm" "$app/cube/"
echo '{"engine_api": 2, "client_main": "wasm"}' > "$app/cube/meta.json"
printf '{"author": "tester", "name": "sl", "version": "1.0.0", "engine_api": 2,
	"audience": "everyone", "license_code": "MIT", "license_media": "CC0-1.0",
	"description": "a serverless check", "serverless": true}\n' > "$app/meta.json"
cat > "$app/main/client_lua/init.lua" <<'L'
local log = buildat.Logger("sl")
local magic = require("buildat/core/urho3d")
log:info("sl: serverless " .. tostring(buildat.serverless()))
buildat.send_packet("sl:hello", "a")
buildat.send_packet("sl:hello", "b")
log:info("sl: stored " .. tostring(buildat.storage_read("n")))
log:info("sl: write " .. tostring(buildat.storage_write("n", "1")))
local tex = magic.cache:GetResource("Texture2D", "main/dot.png")
log:info("sl: texture " .. tostring(tex and tex.width))
magic.SubscribeToEvent("KeyDown", function(_, d)
	if d:GetInt("Key") == magic.KEY_ESCAPE then
		buildat.leave()
	end
end)
L
cat > "$t/cmds" <<C
wait_log_any 30000 sl: texture
wait_log 30000 wasm cube: drew a cube
keypress Escape
wait_log 10000 launch_menu: back to Home
quit
C
cd "$here/Build"
run(){ # log what cmds [env...]
	local log=$1 what=$2 cmds=$3
	shift 3
	env BUILDAT_RUN=$what "$@" timeout 90 "$b" -o launch_ui=launch_menu \
		-D "$t/u" -w 800x600 -l 3 -o sound_mute=1 -c @"$cmds" > "$log" 2>&1
	grep -aq "Command sequence complete" "$log" ||
		fail "$what: the drive ($(grep -a "sl: \|serverless\|rror\|wait_log" "$log" | tail -4))"
}
run "$t/a.log" dev:sl "$t/cmds"
for x in "sl: serverless true" "sl: stored nil" "sl: write true" \
		"sl: texture 512" "launch_menu: back to Home" "wasm cube: drew a cube"; do
	grep -aq "$x" "$t/a.log" || fail "first run: no \"$x\""
done
grep -aqE "cube: (built wasm/ in|wasm/ is built \(cache hit\))" "$t/a.log" ||
	fail "the client did not build cube's wasm/"
[ "$(grep -ac "serverless: sl:hello goes nowhere" "$t/a.log")" = 1 ] ||
	fail "the packet not said once"
run "$t/b.log" dev:sl "$t/cmds"
grep -aq "sl: stored 1" "$t/b.log" || fail "the stored value not read back"
echo "ok: run as dev:sl, the packet said once, the texture, stored and read back, left to Home"
# [SECURITY_RUN_7] The stored file swapped for a link out of the app's
# directory, as a local game's box could: not read through, and the
# write replaces the link, the file it pointed to left as it was
f=$(find "$t/u/apps" -path "*/client/n" | head -1)
[ -n "$f" ] || fail "no stored file under $t/u/apps"
echo secret > "$t/secret"
rm "$f" && ln -s "$t/secret" "$f"
run "$t/l.log" dev:sl "$t/cmds"
grep -aq "sl: stored nil" "$t/l.log" && grep -aq "sl: write true" "$t/l.log" &&
	[ "$(cat "$t/secret")" = secret ] && [ ! -L "$f" ] && [ "$(cat "$f")" = 1 ] ||
	fail "a link in the app's storage followed ($t/l.log)"
echo "ok: a link in its storage not followed"

# 2. From an Aitta
start_server "$t/srv.log" "setup code" 60 auto \
	bin/buildat_server -m ../apps/aitta -D "$t/srv" -l 3 ||
	fail "Aitta did not start"
CHECK_PIDS+=($SERVER_PID)
P=$SERVER_PORT
code=$(grep -ao "setup code [A-Z0-9]*" "$t/srv.log" | cut -d' ' -f3)
"$b" aitta keygen "$t/key" > "$t/pub" 2>/dev/null || fail "keygen"
fp=$(aitta_fp "$t/pub")
printf 'wait_log_any 30000 "id":2,\nquit\n' > "$t/reqs.cmds"
BUILDAT_AITTA_CREATE=1 BUILDAT_AITTA_NAME=admin BUILDAT_AITTA_PASSWORD=checkpass \
	BUILDAT_AITTA_CODE=$code \
	BUILDAT_AITTA_REQS="{\"cmd\":\"bind\",\"author\":\"tester\",\"key\":\"$(cat "$t/pub")\"}
{\"cmd\":\"set_settings\",\"settings\":{\"page_delay\":0}}" \
	timeout 90 "$b" -o launch_ui=launch_menu -D "$t/cl" -w 800x600 -l 3 \
	-o sound_mute=1 -s 127.0.0.1:$P -c @"$t/reqs.cmds" > "$t/bind.log" 2>&1
grep -aq 'ai: {"id":1,"ok":true' "$t/bind.log" || fail "the bind"
echo junk > "$app/cube/stray.WASM"
zip=$("$b" aitta pack "$app" "$t/key" "$t/out" 2>/dev/null) || fail "pack"
unzip -l "$zip" | grep -qi "\.wasm$" && fail "the pack carries a .wasm: $(unzip -l "$zip" | grep -i '\.wasm$')"
"$b" aitta publish "$zip" 127.0.0.1:$P 2>&1 | grep -q "listed: tester/sl" ||
	fail "publish"
wait_for_log "$t/srv.log" "web build of tester/sl/1.0.0: " 120 || fail "no build of sl"
grep -aq "web build of tester/sl/1.0.0: built" "$t/srv.log" ||
	fail "sl was not built: $(grep -a -A20 'web build of tester/sl' "$t/srv.log" | tail -20)"
echo "{\"aittas\": [\"http://127.0.0.1:$P\"], \"filters\": {\"unreviewed\": true}}" > "$t/managed.json"
rm -rf "$t/u/dev_apps"
# The network's question about the Aitta's address, said yes to. It is
# asked before the drive starts; the frames, the dialog's guard taking no
# key in its first three (client/core/network guard_dialog)
cat > "$t/aitta.cmds" <<C
wait_log_any 20000 Asking the user about http://127.0.0.1:$P
frames 5
keypress Return
wait_log 20000 sl: texture
wait_log 30000 wasm cube: drew a cube
quit
C
run "$t/c.log" tester/sl "$t/aitta.cmds" BUILDAT_STARPORT_MANAGED="$t/managed.json"
grep -aq "aitta: play $fp.sl@1.0.0 serverless" "$t/c.log" &&
	grep -aq "sl: serverless true" "$t/c.log" || fail "not run from the Aitta"
[ -f "$t/u/installed/$fp/sl/1.0.0/main/client_lua/init.lua" ] || fail "not installed"
grep -aqE "cube: (built wasm/|wasm/ is built)" "$t/c.log" && fail "the installed package's wasm/ was built"
[ -f "$t/u/installed/$fp/sl/1.0.0/.aitta_wasm/cube.wasm" ] || fail "the Aitta's cube.wasm not fetched"
echo "ok: installed from the Aitta and run, the .wasm its Aitta built"

# 3. On the web, from the same Aitta
BUILDAT_LUANTI_LIST=http://127.0.0.1:9 BUILDAT_STARPORT_DEFAULT=https://127.0.0.1:9 \
	start_server "$t/play.log" "Listening at" 120 auto \
	bin/buildat_server -m ../apps/play -D "$t/play" -l 3 ||
	fail "the play server did not start"
CHECK_PIDS+=($SERVER_PID)
PP=$SERVER_PORT
set_js="FS.writeFile('/buildat/user/starport.json', JSON.stringify({aittas: ['http://127.0.0.1:$P'], filters: {unreviewed: true}})); new Promise(r => Module.buildatSave(() => r('set')))"
cat > "$t/steps.json" <<J
[["nav", "http://127.0.0.1:$PP/"],
 ["waitlog", "launch_menu", 90],
 ["eval", "$set_js"],
 ["nav", "http://127.0.0.1:$PP/?again#run=tester/sl"],
 ["waitlog", "Asking the user about", 90],
 ["wait", 1000],
 ["key", "Enter"],
 ["waitlog", "wasm cube: drew a cube", 60]]
J
WEB_DRIVE_URL=http://127.0.0.1:$PP "$here/util/web_drive.sh" chrome play \
	"$t/steps.json" "$t/web" > "$t/web.out" 2>&1 ||
	fail "the web drive ($(tail -3 "$t/web.out"); $t/web)"
grep -aq "wasm cube: ready (the browser's instance)" "$t/web/page.log" ||
	fail "not the browser's instance ($t/web/page.log)"
echo "PASS: run with no server by its id, a packet said once, its texture and storage, its wasm client_main drawn, left to Home; installed from an Aitta by author/name and run, natively and on the web, the .wasm its Aitta built"
