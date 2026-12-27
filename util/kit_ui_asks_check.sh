#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~3 min, ~5 min with a cold module cache (2026-12-27)
# covers: builtin/kit/client_lua/ui.lua builtin/kit/client_lua/controls.lua builtin/kit/client_lua/module.lua builtin/kit/types/ui_panel.lua builtin/kit/types/ui_button.lua builtin/kit/types/ui_text.lua builtin/kit/kit_play_grants.h
# Kit's UI as a game on an upright phone wants it, on a fresh Workbench
# project: kitboss places a board (local/cnt, whose client part takes clicks
# and predicts its count) under a top-down camera with no body, and the UI
# elements; then plays it as a touchscreen of 412x915 through a proxy that
# holds the server's packets back, then with a mouse at 1600x900:
#   1. [KIT_UI_BUTTON_CLEAR] a plain button of background "none" shows its
#      panel's colour, one with the default background does not;
#   2. [KIT_TOUCH_MENU_OWN] the touch bar's Menu gone while the game shows a
#      button of action pause_menu, back as that one is hidden; none over a
#      full screen with one at Kit's corner; at 844x390 with a body and three
#      actions, one down the right side: no two bars by turns, and a held
#      button of the movement's still held as Kit's Menu comes and goes;
#   3. [KIT_UI_COVER] under a cover a tap where a HUD button is, or on the
#      board, is the cover's alone, its own button's its own; Kit's Menu over
#      it; tap_closes; the same by mouse, and Escape; a tap begun before it
#      came up is not the board's; one with nothing to show takes its tap
#      too; the rts camera's own pointer presses a button in a panel in it;
#   4. [KIT_UI_PRESS_LOCAL] the server's packets 300 ms late: a press shows a
#      panel, closes it and counts before the server answers, two quick ones
#      neither flicker nor count double, one the server refuses goes back, a
#      link by name, an element for everyone and a button without at_once
#      wait; the client is told only the links of what it sees; a button
#      hidden as it is pressed can be pressed again;
#   5. [KIT_TEXT_KEEPS_CLEAR] a long line at the top beside a corner button:
#      narrower and clear of it, under it when there is no room, and as placed
#      where it fits (1600x900) or with keep_clear off.
# KEEP_TMP=1 keeps $t/*.png: look at them.
#   util/kit_ui_asks_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
python3 -c "import PIL" 2>/dev/null || skip "no python3 PIL"
check_tmp kit_ui_asks; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_WORKBENCH_STONE=1
export BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_CREATE=1
SL=$t/srv.log CL=$t/touch.log
mark() { wc -c < "$1"; }
since() { tail -c +$(($2 + 1)) "$1"; } # <log> <offset>
await() # <log> <offset> <seconds> <regex>
{
	local i
	for i in $(seq $(($3 * 5))); do
		since "$1" "$2" | grep -qaE "$4" && return 0
		kill -0 $BOSS 2>/dev/null || fail "the client is gone ($CL)"
		sleep 0.2
	done
	fail "no \"$4\" in $1 in $3 s ($SL, $CL)"
}
cmd() { printf '%s\n' "$@" >&3; }
K=0
settle() # [command]...: run, and all sent before
{
	K=$((K + 1))
	cmd "$@" "event settled_$K"
	await "$CL" 0 20 "command: event settled_$K\b"
}
ed() { local e; for e in "$@"; do cmd "event kit_edit $e" "sync 5000"; done; }
start_server "$SL" "Listening at" 400 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 ||
	fail "the server did not come up ($SL)"
CHECK_PIDS+=($SERVER_PID)
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"

# The proxy: what the server sends held for the milliseconds in $t/delay
echo 0 > "$t/delay"
cat > "$t/proxy.py" <<'PY'
import queue, socket, sys, threading, time
s = socket.create_server(("127.0.0.1", 0))
print(s.getsockname()[1], flush=True)
def pipe(a, b, late):
    q = queue.Queue()
    def out():
        try:
            while (d := q.get())[1]:
                time.sleep(max(0, d[0] - time.time()))
                b.sendall(d[1])
            b.shutdown(socket.SHUT_WR)
        except OSError:
            pass
    threading.Thread(target=out, daemon=True).start()
    while True:
        try: d = a.recv(65536)
        except OSError: d = b""
        q.put((time.time() + (int(open(sys.argv[2]).read() or 0) / 1000 if late else 0), d))
        if not d: return
while True:
    c, _ = s.accept()
    b = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
    for x in (c, b): x.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    threading.Thread(target=pipe, args=(c, b, False), daemon=True).start()
    threading.Thread(target=pipe, args=(b, c, True), daemon=True).start()
PY
python3 -I "$t/proxy.py" $SERVER_PORT "$t/delay" > "$t/proxy.port" &
CHECK_PIDS+=($!)
for i in $(seq 50); do [ -s "$t/proxy.port" ] && break; sleep 0.1; done
PROXY=$(cat "$t/proxy.port")

client() # <name> <WxH> <touch: 1 or "">
{
	mkfifo "$t/$1.cmd"
	sleep 900 > "$t/$1.cmd" &
	CHECK_PIDS+=($!)
	CL=$t/$1.log
	env ${3:+BUILDAT_TOUCH=1} BUILDAT_JOIN_CODE=$code \
		BUILDAT_JOIN_ADMIN="setting open_registration on" \
		BUILDAT_JOIN_NAME=kitboss timeout 400 bin/buildat -C "$t/client_cache" \
		-D "$t/cu" -s localhost:$PROXY -w $2 -u 1 -l 4 -c - \
		< "$t/$1.cmd" > "$CL" 2>&1 &
	BOSS=$!
	CHECK_PIDS+=($BOSS)
	exec 3> "$t/$1.cmd"
	await "$CL" 0 120 "Joined as kitboss"
}
client touch 412x915 1
cmd "wait_log_any 30000 server window: the page ntfy" "frames 3" 'tap Button "Don'"'"'t add"'
await "$CL" 0 60 "kit editor: edit rights: yes"
cmd "max_fps 60"
ed '{"op": "mode", "on": true}'
python3 -I - > "$t/type.cmd" <<'PY'
import json
src = '''return {
	version = 1,
	params = {},
	inputs = {bump = "none"},
	state = {n = {default = 0, shared = true}},
	on_input = function(c)
		if c.state.n < 3 then
			c.state.n = c.state.n + 1
		else
			c:log("full")
		end
	end,
}'''
client = '''return {
	on_add = function(e) e.last = 0 end,
	on_input = function(e, input)
		e:log("on_input " .. input)
		e:predict("n", e:shown("n") + 1)
	end,
	on_state = function(e, key) e:log("server says " .. tostring(e.state.n)) end,
	on_click = function(e) e:log("the board clicked"); return true end,
	on_update = function(e)
		if e:shown("n") ~= e.last then
			e.last = e:shown("n")
			e:log("shows " .. tostring(e.last))
		end
	end,
}'''
print("event kit_type " + json.dumps({"op": "put", "name": "cnt", "source": src,
	"client": client}))
PY
cat "$t/type.cmd" >&3
await "$CL" 0 20 "cnt: Saved"
N=2
setp() { ed "{\"op\": \"set\", \"id\": $1, \"comp\": 0, \"param\": \"$2\", \"value\": $3}"; }
place() # <type> <the variable for its id> [param value]...
{
	N=$((N + 1))
	printf -v "$2" %s "$N"
	ed "{\"op\": \"place\", \"type\": \"$1\", \"pos\": [0, 1, 0]}"
	await "$SL" 0 15 "An edit by kitboss: placed $1 $N\b"
	shift 2
	while [ $# -gt 0 ]; do setp $N "$1" "$2"; shift 2; done
}
link() { ed "{\"op\": \"link\", \"id\": $1, \"comp\": 0, \"output\": \"$2\", \"$3\": $4, \"input\": \"$5\"}"; }
into() { ed "{\"op\": \"parent\", \"id\": $1, \"parent\": $2}"; }
button() # <var> <label> <y> [param value]...: at the left
{
	local v=$1 l=$2 y=$3; shift 3
	place kit/ui_button $v label "\"$l\"" anchor '"top_left"' x 3 y "$y" width 34 "$@"
}
place local/cnt CNT
ed "{\"op\": \"rename\", \"id\": $CNT, \"name\": \"the count\"}"
place kit/controls CTL camera '"top_down"' angle 90 body false frame $CNT
button COUNT Count 30; link $COUNT pressed to $CNT bump
button NAMED Named 39; link $NAMED pressed to_name '"the count"' bump
place kit/ui_panel CARD to '"player"' y 20 width 60 height 20 title '"A card"'
place kit/ui_button SHUT label '"Shut"' closes true at_once true y 2; into $SHUT $CARD
button SHOW Card 48 at_once true; link $SHOW pressed to $CARD toggle
place kit/ui_panel COVER to '"player"' screen '"cover"' tap_closes true \
	title '"Tap to begin"' size 5 background '"#00000080"'
place kit/ui_text ALL text '"For everyone"' shown false anchor '"bottom_left"' y 40
place kit/ui_button INSIDE label '"Inside"' anchor '"top"' y 40; into $INSIDE $COVER
link $INSIDE pressed to $ALL toggle
button BEGIN Begin 57 at_once true; link $BEGIN pressed to $COVER show
place kit/ui_button MENU action '"pause_menu"' label '"My menu"' anchor '"top_right"' y 60
button HIDE Hide 66; link $HIDE pressed to $MENU toggle
button TILE 'A tile' 75 to '"player"' at_once true; link $TILE pressed to $TILE hide
button TILES Tiles 84 at_once true; link $TILES pressed to $TILE show
place kit/ui_panel FULL to '"player"' screen '"full"' background '"#203040"'
place kit/ui_button FMENU action '"pause_menu"' label '"Full menu"' anchor '"top_right"' \
	x 2 y 210; into $FMENU $FULL
place kit/ui_button FSHUT label '"Shut it"' closes true; into $FSHUT $FULL
button OPEN Full 75 x 40 width 20; link $OPEN pressed to $FULL show
place kit/ui_panel EMPTY to '"player"' screen '"cover"' tap_closes true layout '"column"' width 0
place kit/ui_text HID text '"Never"' shown false; into $HID $EMPTY
button BARE Empty 84 x 40 width 20; link $BARE pressed to $EMPTY show
place kit/ui_panel NEST y 5 anchor '"bottom"' width 40 height 16 shown true style '"plain"' \
	screen '"over"' background '"#604020ff"'; into $NEST $COVER
place kit/ui_button DEEP label '"Deep"' anchor '"center"'; into $DEEP $NEST
place kit/ui_text TOP text '"The pot is 1250 points and it is Ada throwing now"' y 2 size 4
place kit/ui_button RULES label '"Rules"' anchor '"top_right"' x 2 y 2 width 20
place kit/ui_panel PLATE anchor '"right"' y 30 width 44 height 30 shown true style '"plain"' \
	background '"#204060ff"'
place kit/ui_button CLEAR label '"Clear"' style '"plain"' background '"none"' width 34 \
	anchor '"top"' y 1; into $CLEAR $PLATE
place kit/ui_button BOXED label '"Boxed"' style '"plain"' width 34 anchor '"bottom"' y 1
into $BOXED $PLATE
echo "ok: placed: $N entities"

mc=$(mark "$CL")
ed '{"op": "mode", "on": false}'
await "$CL" "$mc" 15 "kit: ui $RULES button at .* shown:"
await "$CL" "$mc" 15 "kit: ui links told: .*\"$COUNT\""

# Where an element is, as last logged: "x y w h"
at() { grep -aoP "kit: ui $1 \w+ at \K-?[0-9]+,-?[0-9]+ [0-9]+x[0-9]+" "$CL" | tail -1 | tr ',x' '  '; }
mid() { set -- $(at $1); echo $(($1 + $3 / 2)) $(($2 + $4 / 2)); }
shot()
{
	local i
	cmd "frames 5" "screenshot $t/$1.png" "sync 5000"
	for i in $(seq 50); do [ -s "$t/$1.png" ] && return; sleep 0.2; done
	fail "no $t/$1.png"
}

# 1. A clear button's own ground is its panel's
clear() # <shot>
{
	python3 -I - "$t/$1.png" "$(at $CLEAR)" "$(at $BOXED)" <<'PY' || fail "the clear button ($t/$1.png)"
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
def near(at):
    # (inside its left end, at its middle: no letter there)
    x, y, w, h = map(int, at.split())
    c = im.getpixel((x + 5, y + h // 2))
    print(" ", at, "ground", c)
    return max(abs(a - b) for a, b in zip(c, (0x20, 0x40, 0x60))) < 12
a, b = near(sys.argv[2]), near(sys.argv[3])
sys.exit(0 if a and not b else 1)
PY
}
shot upright
clear upright
echo "ok: 1. a plain button of background none is see-through, the default one not"

# 2. Kit's Menu and the game's own
bar() { grep -a "kit: the touch bar: " "$CL" | tail -1; }
has_menu() { bar | grep -qE 'touch bar: ([^;]*, )?Menu[,;]'; }
menu_is() # <yes|no> <when>
{
	local i
	for i in $(seq 50); do
		if has_menu; then [ $1 = yes ] && return; else [ $1 = no ] && return; fi
		sleep 0.2
	done
	fail "Kit's Menu $2: $(bar) ($CL)"
}
menu_is no "beside the game's own"
m=$(mark "$CL"); cmd 'tap Button "Hide"' "sync 5000"
await "$CL" "$m" 10 "kit: ui $MENU button at .* hidden"
menu_is yes "with the game's own hidden"
shot upright_menu
cmd 'tap Button "Hide"' "sync 5000"
menu_is no "with the game's own back"
echo "ok: 2. Kit's Menu gone while the game shows its own, back when it is hidden"

setp_play() # as setp, in the editor for as long
{
	ed '{"op": "mode", "on": true}'; setp "$@"
	m=$(mark "$CL"); ed '{"op": "mode", "on": false}'
	await "$CL" "$m" 10 "kit: ui $RULES button at .* shown:"
	cmd "frames 5" "sync 5000"
}
# (a panel's button: the panel is the UI's top there, not the button)
ed '{"op": "mode", "on": true}'; setp $MENU action '""'
setp_play $CLEAR action '"pause_menu"'
menu_is no "beside the game's own in a panel"
ed '{"op": "mode", "on": true}'; setp $CLEAR action '""'
setp_play $MENU action '"pause_menu"'
echo "ok: 2. the same with the game's own in a panel"
cmd 'tap Button "Hide"' "sync 5000"
menu_is yes "with the game's own hidden"
m=$(mark "$CL"); cmd 'tap Button "Full"' "sync 5000"
await "$CL" "$m" 10 "kit: ui full screen $FULL up"
await "$CL" "$m" 10 "kit: ui $FMENU button at .* shown"
settle "frames 60"
since "$CL" "$m" | grep -a "touch Menu over the full screen" | tail -1 | grep -q shown &&
	fail "Kit's Menu over the full screen's own at its corner ($CL)"
shot upright_full
m=$(mark "$CL"); cmd 'tap Button "Shut it"' "sync 5000"
await "$CL" "$m" 10 "kit: ui $RULES button at .* shown"
cmd 'tap Button "Hide"' "sync 5000"
menu_is no "with the game's own back"
echo "ok: 2. none over a full screen with its own at the corner"

# 3. The cover, by finger
cover_up() # <tap|click>
{
	local m; m=$(mark "$CL")
	cmd "$1 Button \"Begin\"" "sync 5000"
	await "$CL" "$m" 10 "kit: ui cover $COVER up"
	cmd "frames 3" "sync 5000"
}
none() { settle "frames 3"; since "$CL" "$1" | grep -qaE "$2" && fail "$3 ($CL)"; return 0; }
m=$(mark "$CL"); cmd "tap 206 700" "sync 5000"
await "$CL" "$m" 10 "the board clicked"
setp_play $COVER tap_closes false
cover_up tap
shot upright_cover
m=$(mark "$CL"); ms=$(mark "$SL")
cmd "tap $(mid $COUNT)" "frames 3" "tap 206 700" "frames 3" "sync 5000"
await "$SL" "$ms" 10 "kit/ui_panel $COVER: pressed by"
none "$m" "ui button $COUNT pressed|the board clicked" "a tap on the cover reached what is under it"
[ "$(since "$CL" "$m" | grep -ac "kit: ui cover $COVER pressed")" = 2 ] ||
	fail "two taps on the cover, not two presses of it ($CL)"
m=$(mark "$CL"); cmd 'tap Button "Inside"' "sync 5000"
await "$CL" "$m" 10 "kit: ui button $INSIDE pressed"
await "$CL" "$m" 10 "kit: ui $ALL text at .* shown"
none "$m" "ui cover $COVER pressed" "the cover's own button pressed the cover too"
m=$(mark "$CL"); cmd 'tap Button "Menu"' "sync 5000"
await "$CL" "$m" 10 "touch Menu over the full screen pressed"
shot upright_cover_menu
cmd 'keypress Escape' "frames 5" "sync 5000"
setp_play $COVER tap_closes true
await "$CL" "$m" 10 "kit: ui cover $COVER up"
m=$(mark "$CL"); cmd "tap 206 700" "frames 5" "sync 5000"
await "$CL" "$m" 10 "kit: ui cover none"
none "$m" "the board clicked" "the tap that closed the cover went on to the board"
m=$(mark "$CL"); cmd "tap 206 700" "sync 5000"
await "$CL" "$m" 10 "the board clicked"
# (the cover 300 ms after the tap for it, that finger put down in between)
setp_play $BEGIN at_once false
echo 300 > "$t/delay"
m=$(mark "$CL")
cmd 'tap Button "Begin"' "frames 5" "finger_down 2 206 700" "wait_log 5000 kit: ui cover $COVER up" \
	"frames 2" "finger_up 2" "frames 3" "sync 5000"
await "$CL" "$m" 10 "kit: ui cover $COVER up"
none "$m" "the board clicked" "a tap begun before the cover came up reached the board"
echo 0 > "$t/delay"
m=$(mark "$CL"); cmd "tap 206 700" "frames 5" "sync 5000"
await "$CL" "$m" 10 "kit: ui cover none"
m=$(mark "$CL"); cmd 'tap Button "Empty"' "sync 5000"
await "$CL" "$m" 10 "kit: ui cover $EMPTY up"
cmd "frames 3" "tap 206 700" "sync 5000"
await "$CL" "$m" 10 "kit: ui cover $EMPTY pressed"
await "$CL" "$m" 10 "kit: ui cover none"
none "$m" "the board clicked" "the tap on the empty cover reached the board"
setp_play $BEGIN at_once true
echo "ok: 3. the cover takes every tap but its button's; Kit's Menu over it; tap_closes; an empty one"

# 4. The server's packets 300 ms late
await "$CL" "$m" 5 "kit: ui links told: .*\"$COUNT\""
links=$(grep -a "kit: ui links told: " "$CL" | tail -1)
echo "$links" | grep -q "\"$COUNT\":\[\[\"pressed\",$CNT,\"local/cnt\",\"bump\"\]\]" ||
	fail "the count's link not told: $links"
echo "$links" | grep -qE "\"($NAMED|$INSIDE|$HIDE|$SHUT)\"" &&
	fail "told of a link by name, for everyone or of a button not on the screen: $links"
echo 300 > "$t/delay"
part() { since "$CL" "$m" | grep -aoP "kit: entity $CNT's client part: \K(shows|server says|on_input) .*" |
	tr '\n' ';'; }
m=$(mark "$CL")
cmd 'tap Button "Count"' "frames 2" 'tap Button "Count"' "sync 5000"
await "$CL" "$m" 10 "server says 2"; cmd "frames 10" "sync 5000"
[ "$(part)" = "on_input bump;shows 1;on_input bump;shows 2;server says 1;server says 2;" ] ||
	fail "two quick presses: $(part)"
two=$(part)
m=$(mark "$CL"); cmd 'tap Button "Named"' "sync 5000"
await "$CL" "$m" 10 "shows 3"
[ "$(part)" = "server says 3;shows 3;" ] || fail "a press linked by name: $(part)"
m=$(mark "$CL"); cmd 'tap Button "Count"' "sync 5000"
await "$CL" "$m" 10 "shows 3"
[ "$(part)" = "on_input bump;shows 4;shows 3;" ] || fail "a press the server refuses: $(part)"
# (each change of what is drawn, in order)
seen() { since "$CL" "$m" | grep -aoP "kit: ui $1 \w+ at .*? order -?[0-9]+ \K(shown|hidden)" | uniq | tr '\n' ' '; }
m=$(mark "$CL")
cmd 'tap Button "Card"' "frames 2" 'tap Button "Card"' "frames 2" 'tap Button "Card"' "sync 5000"
await "$CL" "$m" 10 "kit: ui links told: .*\"$SHUT\":\[\[\"pressed\",$CARD,\"ui\",\"hide\"\]\]"
cmd "frames 90" "sync 5000"
three=$(seen $CARD)
[ "$three" = "shown hidden shown " ] || fail "three quick toggles drew: $three"
m=$(mark "$CL")
cmd 'tap Button "Shut"' "sync 5000"
await "$CL" "$m" 5 "kit: ui $CARD hidden by the press of $SHUT, before the server's answer"
cmd "frames 90" "sync 5000"
[ "$(seen $CARD)" = "hidden " ] || fail "Shut drew: $(seen $CARD)"
# A button that hides itself as it is pressed, twice
for i in 1 2; do
	m=$(mark "$CL"); ms=$(mark "$SL")
	cmd 'tap Button "A tile"' "sync 5000"
	await "$SL" "$ms" 10 "kit/ui_button $TILE: pressed by"
	cmd "frames 30" 'tap Button "Tiles"' "sync 5000"
	await "$CL" "$m" 10 "kit: ui $TILE shown by the press of $TILES"
	cmd "frames 60" "sync 5000"
done
m=$(mark "$CL"); cmd 'tap Button "Begin"' "sync 5000"
await "$CL" "$m" 5 "kit: ui $COVER shown by the press of $BEGIN"
# (told of its own links once the server has it up)
await "$CL" "$m" 5 "kit: ui links told: .*\"$COVER\":"
cmd "tap 206 700" "sync 5000"
await "$CL" "$m" 5 "kit: ui $COVER hidden by the press of $COVER"
cmd "frames 90" "sync 5000"
[ "$(seen $COVER)" = "shown hidden " ] || fail "the cover drew: $(seen $COVER)"
# Without at_once: told of no link of Kit's elements, the server's answer waited
setp_play $SHOW at_once false
await "$CL" "$m" 5 "kit: ui links told: .*\"$COUNT\""
grep -a "kit: ui links told: " "$CL" | tail -1 | grep -q "\"$SHOW\"" &&
	fail "told where a button without at_once leads"
m=$(mark "$CL"); cmd 'tap Button "Card"' "sync 5000"
await "$CL" "$m" 10 "kit: ui $CARD panel at .* shown"
none "$m" "by the press of $SHOW" "a button without at_once acted at once"
cmd 'tap Button "Card"' "sync 5000"
echo 0 > "$t/delay"
echo "ok: 4. 300 ms late: $two the card: $three; by name and for everyone the server's"

# 5. The line at the top
apart() # <a> <b>: no pixel in both
{
	set -- $(at $1) $(at $2)
	[ $(($1 + $3)) -le $5 ] || [ $(($5 + $7)) -le $1 ] || [ $(($2 + $4)) -le $6 ] || [ $(($6 + $8)) -le $2 ]
}
off=$(at $TOP)
apart $TOP $RULES && fail "the line clear of the button with keep_clear off: $off, $(at $RULES)"
setp_play $TOP keep_clear true
await "$CL" "$mc" 5 "kit: ui $TOP keeps clear: beside the others, in a width of"
beside=$(at $TOP)
apart $TOP $RULES || fail "the line at $beside over the button at $(at $RULES)"
[ "$(echo $beside | cut -d' ' -f3)" -lt "$(echo $off | cut -d' ' -f3)" ] ||
	fail "the line no narrower beside the button: $beside, was $off"
setp_play $TOP text '"The pot is 1250 points and it is Ada throwing now, with two rolls left"'
long=$(at $TOP)
apart $TOP $RULES || fail "the longer line at $long over the button at $(at $RULES)"
[ "$(echo $long | cut -d' ' -f4)" -gt "$(echo $beside | cut -d' ' -f4)" ] ||
	fail "the longer line no taller: $long, the shorter $beside"
shot upright_beside
setp_play $TOP text '"The pot is 1250 points and it is Ada throwing now"'
setp_play $RULES width 70
await "$CL" "$mc" 5 "kit: ui $TOP keeps clear: past the others"
under=$(at $TOP)
apart $TOP $RULES && [ "$(echo $under | cut -d' ' -f3)" = "$(echo $off | cut -d' ' -f3)" ] ||
	fail "the line at $under not under the button at $(at $RULES), as wide as $off"
shot upright_under
setp_play $RULES width 20
echo "ok: 5. the line $off as placed; beside the button $beside, a longer one $long; under a wide one $under"
cmd quit; exec 3>&-; wait $BOSS 2>/dev/null

# A mouse, wide
client mouse 1600x900 ""
await "$CL" 0 60 "kit: ui $RULES button at .* shown:"
cmd "max_fps 60" "frames 10" "sync 5000"
await "$CL" 0 10 "kit: ui $TOP keeps clear: nothing over it"
wide=$(at $TOP)
shot wide; clear wide
m=$(mark "$CL"); cmd "mouse_pos 800 700" "frames 3" "mouse_click left" "sync 5000"
await "$CL" "$m" 10 "the board clicked"
setp_play $COVER tap_closes false
cover_up click
shot wide_cover
m=$(mark "$CL"); cmd "mouse_pos $(mid $COUNT)" "frames 3" "mouse_click left" "frames 3" "mouse_pos 800 700" "frames 3" "mouse_click left" "frames 3" "sync 5000"
await "$CL" "$m" 10 "kit: ui cover $COVER pressed"
none "$m" "ui button $COUNT pressed|the board clicked" "a click on the cover reached what is under it"
m=$(mark "$CL"); cmd "keypress Escape" "frames 5" "sync 5000"
await "$CL" "$m" 10 "[Mm]enu"
shot wide_cover_menu
cmd "keypress Escape" "frames 5" "sync 5000"
setp_play $CTL camera '"rts"'
m=$(mark "$CL")
cmd "mouse_pos 100 100" "frames 3" "event kit_rts_pointer $(mid $DEEP)" "frames 3" \
	"mouse_click left" "frames 3" "event kit_rts_pointer off" "sync 5000"
await "$CL" "$m" 10 "kit: ui button $DEEP pressed"
cmd quit; exec 3>&-; wait $BOSS 2>/dev/null

# A phone on its side, a body, three actions and a movement's held button
client land 844x390 1
await "$CL" 0 60 "kit: ui $RULES button at .* shown:"
cmd "max_fps 60"
ed '{"op": "mode", "on": true}'
place kit/action A1 action '"one"' label '"One"' key '"1"'
place kit/action A2 action '"two"' label '"Two"' key '"2"'
place kit/action A3 action '"three"' label '"Three"' key '"3"'
setp $PLATE anchor '"left"'; setp $PLATE x 40; setp $RULES anchor '"top_left"'; setp $RULES x 40
setp $COVER tap_closes true; setp $CTL camera '"side"'; setp $CTL frame 0; setp $CTL body true
m=$(mark "$CL"); ed '{"op": "mode", "on": false}'
await "$CL" "$m" 15 "kit: ui cover $COVER up"
cmd "frames 5" "tap 420 60" "sync 5000"
await "$CL" "$m" 10 "kit: ui cover none"
await "$CL" "$m" 10 "kit: the touch bar: .*Jump.*One, Two, Three"
bars() { since "$CL" "$m" | grep -ac "kit: the touch bar: "; }
kits=0 games=0
for y in 2 12 22 32 42 52 62 72 82; do
	setp_play $MENU y $y
	settle "frames 40"
	n=$(bars); m=$(mark "$CL")
	settle "frames 40"
	[ $n -le 4 ] && [ "$(bars)" = 0 ] ||
		fail "two bars by turns with the game's Menu at y $y: $n, then $(bars) ($CL)"
	if has_menu; then
		[ $kits = 0 ] && shot land_kits; kits=$((kits + 1))
	else
		[ $games = 0 ] && shot land_games; games=$((games + 1))
	fi
done
[ $kits -gt 0 ] && [ $games -gt 0 ] || fail "Kit's Menu kept at $kits places, gone at $games"
echo "ok: 2. at 844x390 the game's Menu down the right side: Kit's kept at $kits places, gone at $games, no turns"
ed '{"op": "mode", "on": true}'
python3 -I - >&3 <<'PY'
import json
print("event kit_type " + json.dumps({"op": "put", "name": "lean", "source": '''return {
	version = 1,
	single = true,
	movement = {body = {width = 1, height = 1}, touch = "stick",
		touch_buttons = {{"Turn", "jump"}}, touch_axes = {{"Lean", "r", 1}}},
	step = function(s, i, dt, w, p) end,
}'''}))
PY
await "$CL" "$m" 20 "lean: Saved"
place local/lean LEAN
setp $CTL movement '"local/lean"'; setp $MENU y 2
m=$(mark "$CL"); ed '{"op": "mode", "on": false}'
await "$CL" "$m" 15 "the left: Lean"
cmd "frames 10" "sync 5000"
menu_is no "beside the game's own"
echo 300 > "$t/delay"
cmd 'tap Button "Hide"' "frames 5" 'finger_down 2 Button "Lean"' "sync 5000"
menu_is yes "with the game's own hidden"
m=$(mark "$CL"); cmd "frames 3" "event kit_body" "finger_up 2" "frames 3" "event kit_body" "sync 5000"
await "$CL" "$m" 10 "input f 0 r 0"
# (the side camera has right as f)
since "$CL" "$m" | grep -qa "input f 1 r 0" || fail "the held button let go as Kit's Menu came ($CL)"
echo "ok: 2. a held button of the movement's held on as Kit's Menu comes"
e=$(cat "$t"/touch.log "$t"/mouse.log "$t"/land.log | grep -aE " kit: ui: |'s client part on_" | head -1)
[ -z "$e" ] || fail "the UI's update or a client part failed: $e"
echo "ok: by mouse at 1600x900: the line $wide as placed; the cover takes the clicks"
cmd quit; exec 3>&-; wait $BOSS 2>/dev/null
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
echo "PASS: a clear button, the game's own Menu, a cover, a press at once and a text that keeps clear; screenshots $t/*.png"
# vim: set noet ts=4 sw=4:
