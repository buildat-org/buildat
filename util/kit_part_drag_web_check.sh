#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~70 s (2026-12-25)
# covers: builtin/kit/client_lua/module.lua builtin/kit/client_lua/controls.lua
# [KIT_PART_DRAG] A client part's press, drag and release in a browser
# (util/kit_part_board_check.sh has the rest, natively): Workbench's web
# client in headless Chrome, webboss (the admin) puts kit/controls (the
# top_down camera) and local/slide, a 6 x 6 square, and plays:
#   - mouse: 1024x700, the left button dragged 120 pixels right, a click;
#   - touch: 412x915 by finger (TOUCH=1), the same dragged and tapped, and a
#     swipe of four events up: moved, under half a second, the page itself
#     not scrolled by it.
# Each is one press and one release, not cancelled, on_drag in between only
# for the drags, no on_click.
#   util/kit_part_drag_web_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
command -v "${CHROME:-google-chrome}" > /dev/null && [ -f "$here/web/buildat.wasm" ] ||
	skip "no Chrome or web/"
check_tmp kit_part_drag_web; t=$CHECK_TMP
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_WORKBENCH_STONE=1
python3 -I - "$t" <<'PY'
import json, sys
client = '''local kit = require("buildat/module/kit")
local drags = 0
return {
	on_add = function(e)
		kit.shapes(e.node:CreateChild("board"), {{pts = {{-3, -3}, {3, -3}, {3, 3}, {-3, 3}},
			y = 0.02, color = "#804020"}})
	end,
	on_press = function(e, hit)
		if math.abs(hit.at[1]) > 3 or math.abs(hit.at[3]) > 3 then
			return false
		end
		drags = 0
		e:log("press")
		return true
	end,
	on_drag = function(e, hit) drags = drags + 1 end,
	on_release = function(e, hit)
		e:log(string.format("release by %.2f %.2f, moved %s, cancelled %s, %d drags, %.2f s",
				hit.at[1] - hit.from[1], hit.at[3] - hit.from[3], tostring(hit.moved),
				tostring(hit.cancelled), drags, hit.secs))
	end,
	on_click = function(e, hit) e:log("click") return true end,
}
'''
ed = lambda **k: ["event", "kit_edit " + json.dumps(k)]
AT = "kit: a click at ([0-9]+),([0-9]+)"
REL = ["waitlog", "client part: release by .*", 10]
def steps(touch):
    s = [["nav", "${URL}"], ["waitlog", "accounts: the login page shown", 120], ["wait", 1000]]
    s += [["key", "Tab"], ["frames", 2]] * 3 + [["key", "Enter"], ["wait", 1000], ["selall"], ["frames", 2]]
    for w in ("webboss", "checkpass12", "checkpass12", "${SETUP_CODE}"):
        s += [["type", w], ["frames", 2], ["key", "Tab"], ["frames", 2]]
    s += [["key", "Enter"], ["waitlog", "Joined as webboss", 30],
          ["waitlog_any", "server window: the page ntfy", 30], ["frames", 3],
          ["tap" if touch else "click", "Button", "Don't add"],
          ["waitlog_any", "kit editor: edit rights: yes", 60], ed(op="mode", on=True),
          ["waitlog_any", "kit editor: edit mode on", 20],
          ["event", "kit_type " + json.dumps({"op": "put", "name": "slide",
              "source": "return {version = 1}\n", "client": client})],
          ["waitlog_any", "slide: Saved", 20],
          ed(op="place", type="kit/controls", pos=[0, 1, 0]), ["sync", 5000],
          ed(op="set", id=3, comp=0, param="camera", value="top_down"),
          ed(op="place", type="local/slide", pos=[0, 1, 0]), ["sync", 5000],
          ed(op="mode", on=False), ["waitlog_any", "kit: controls: camera top_down", 20],
          ["frames", 20], ["event", "kit_click_at 0 1 0"], REL, ["shot", "${OUT}/board.png"]]
    mark = lambda n: [["eval", f"console.log('CHECK: {n}'), 'mark'"]]
    s += mark("drag") + [["at_log", AT, "drag" if touch else "box", 120, 0], REL, ["frames", 5]]
    s += mark("tap") + [["at_log", AT, "tap" if touch else "click"], REL, ["frames", 5]]
    if touch:
        # A phone's middle, over the board as the camera is over it
        s += mark("swipe") + [["touch", "touchStart", [[206, 457, 1]]]]
        s += [["touch", "touchMove", [[206, y, 1]]] for y in (427, 397, 367, 337)]
        s += [["touch", "touchEnd", [[206, 337, 1]]], REL, ["frames", 5],
              ["eval", "console.log('CHECK: scrolled ' + window.scrollY), 'mark'"]]
    return s + mark("done")
for n in ("mouse", "touch"):
    json.dump(steps(n == "touch"), open(f"{sys.argv[1]}/{n}.json", "w"))
PY
WEB_DRIVE_VIEWPORT=1024x700@1 "$here/util/web_drive.sh" chrome workbench "$t/mouse.json" "$t/mouse" ||
	fail "the web drive with a mouse ($t/mouse)"
TOUCH=1 WEB_DRIVE_VIEWPORT=412x915@1 "$here/util/web_drive.sh" chrome workbench "$t/touch.json" "$t/touch" ||
	fail "the web drive as a phone ($t/touch)"
python3 -I - "$t" <<'PY' || fail "see above ($t/*/page.log)"
import re, sys
for n in ("mouse", "touch"):
    part, got = None, {}
    for l in open(f"{sys.argv[1]}/{n}/page.log", errors="replace"):
        if m := re.search(r"CHECK: (\w+)", l):
            part = m[1]
            if part == "scrolled":
                assert "scrolled 0" in l, f"the page scrolled: {l}"
        elif m := re.search(r"client part: (press|click|release.*)", l):
            got.setdefault(part, []).append(m[1])
    for p in ("drag", "tap") + (("swipe",) if n == "touch" else ()):
        g = got.get(p, [])
        assert len(g) == 2 and g[0] == "press", f"{n} {p}: not one press and one release: {g}"
        m = re.match(r"release by (\S+) (\S+), moved (\w+), cancelled (\w+), (\d+) drags, (\S+) s", g[1])
        x, z, drags, secs = float(m[1]), float(m[2]), int(m[5]), float(m[6])
        assert m[4] == "false", f"{n} {p}: cancelled: {g[1]}"
        if p == "tap":
            assert m[3] == "false" and drags == 0, f"{n} {p}: {g[1]}"
        else:
            assert m[3] == "true" and drags >= 1, f"{n} {p}: {g[1]}"
            assert (abs(x) if p == "drag" else abs(z)) > 0.5, f"{n} {p}: hardly moved: {g[1]}"
        if p == "swipe":
            assert secs < 0.5 and abs(z) > 3 * abs(x), f"{n} {p}: no swipe up: {g[1]}"
        print(f"ok: {n}: {p}: {g[1]}")
PY
echo "PASS: a client part's press, drag and release in a browser: the mouse's drag and click, a finger's drag, tap and swipe"
