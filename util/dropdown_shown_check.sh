#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# cost: ~10 s (2026-12-26)
# covers: extensions/ui_utils/init.lua 3rdparty/Urho3D/Source/Urho3D/UI/Text.cpp 3rdparty/Urho3D/Source/Urho3D/UI/Text.h 3rdparty/Urho3D/Source/Urho3D/UI/DropDownList.cpp
# A closed dropdown shows its choice, whichever in the list it is: the
# engine draws the closed list's item at the dropdown's place, and Text drew
# only the rows it thought within the scissor there (Text::SetCullRows). A
# client-only dev app made here, three dropdowns never opened (the first, the
# seventh and the last of 14 choices), the bright pixels in each on a
# screenshot.
#   util/dropdown_shown_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}" ] || skip "no display"
check_tmp dropdown_shown; t=$CHECK_TMP
trap check_cleanup EXIT
a=$t/app/dshown
mkdir -p "$a/main/client_lua"
echo '{"kind": "app", "name": "dshown", "version": "0.1.0", "engine_api": 2}' > "$a/meta.json"
echo '{"engine_api": 2, "disable_cpp": true, "client_main": "init.lua", "dependencies": [{"module": "network"}, {"module": "client_lua"}, {"module": "client_data"}]}' > "$a/main/meta.json"
cat > "$a/main/client_lua/init.lua" <<'L'
local log = buildat.Logger("dshown")
local magic = require("buildat/core/urho3d")
local all = {}
log:info("dshown: ready")
magic.SubscribeToEvent("KeyDown", function(_, d)
	local k = d:GetInt("Key")
	if k == magic.KEY_O then
		buildat.show_game_settings{sections = {{title = "Pick", draw = function(w, ui)
			local c = {}
			for i = 1, 14 do
				c[i] = {"choice " .. i, i}
			end
			for i, v in ipairs({1, 7, 14}) do
				all[i] = ui.dropdown("Pick " .. v, c, v, function() end)
			end
		end}}}
	elseif k == magic.KEY_P then
		local s = magic.ui.scale
		for _, e in ipairs(all) do
			local p = e.screenPosition
			log:info(string.format("dshown: at %d %d %d %d", p.x * s, p.y * s,
					e.width * s, e.height * s))
		end
		log:info("dshown: told")
	end
end)
L
cd "$here/Build"
start_server "$t/srv.log" "STATUS Listening" 90 auto bin/buildat_server \
	-m "$a" -D "$t/sd" -C "$t/sd.cache" -l 3 || fail "the server ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
cat > "$t/cmds" <<J
wait_log_any 30000 dshown: ready
keypress O
wait_log_any 10000 Game settings shown
frames 5
keypress P
wait_log_any 10000 dshown: told
screenshot $t/shown.png
quit
J
run_client 60 "$t/cl.log" timeout 90 bin/buildat -C "$t/cc" -D "$t/cu" \
	-s "localhost:$SERVER_PORT" -w 800x600 -l 3 -o sound_mute=1 -c @"$t/cmds" ||
	fail "the client ($t/cl.log)"
python3 -I - "$t/cl.log" "$t/shown.png" <<'P' || fail "a closed dropdown is blank ($t/shown.png)"
import re, sys
from PIL import Image
im = Image.open(sys.argv[2]).convert("L")
at = [tuple(map(int, m)) for m in re.findall(r"dshown: at (-?\d+) (-?\d+) (\d+) (\d+)",
    open(sys.argv[1], errors="replace").read())]
assert len(at) == 3, at
# (the arrow, at the right end, left out)
lit = [sum(im.crop((x + 2, y + 2, x + w * 3 // 4, y + h - 2)).histogram()[150:]) for x, y, w, h in at]
print("bright pixels in the first, the seventh and the last choice's:", lit)
sys.exit(0 if min(lit) >= 20 else 1)
P
echo "PASS: closed dropdowns show the first, the seventh and the last choice"
