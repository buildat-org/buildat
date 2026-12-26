#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~2 min (2026-12-26)
# covers: apps/workbench/** builtin/world_menu/** builtin/kit/types/board.lua builtin/kit/types/board.client.lua builtin/kit/types/table.lua builtin/kit/types/piece.lua builtin/kit/types/board_table.prefab.json builtin/kit/client_lua/board.lua builtin/kit/client_lua/editor.lua builtin/kit/client_lua/editor_input.lua util/kit_board_check.sh
# [KIT_BOARD_TEMPLATE] [KIT_BOARD_START] Each board game made by "Make a board
# game" and played by real clients on a headless weston's Xwayland: kitboss,
# who made it, with a mouse at 1280x800, kitbob by touch at 412x915. The
# server's -u menu=board is what the launcher's tile starts; chess is picked
# from the list's button instead.
#   1. checkers: running at once, with a bot; the next steps seen by kitboss
#      alone; a move each; to its end with the bot, a new game;
#   2. chess: a move no rule of chess allows done, a queen takes over the board,
#      a pawn turned into a queen; the bar's Invite friends to a link, and
#      its ×;
#   3. crazy eights: kitbob takes a bot's seat; to its end;
#   4. the empty table: pieces dragged from the supplies, stacked, dice rolled;
#      "Change this game": the editor with the board selected; a
#      kit/board_table placed beside it.
# No frames at rest in each. KEEP_TMP=1 keeps the pictures ($t/*.png);
# PARTS="empty" runs some alone (a token needs checkers' server first: always
# started).
#   util/kit_board_start_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
for c in weston xclip; do
	command -v $c > /dev/null || skip "no $c"
done
python3 -I -c "import PIL" 2>/dev/null || skip "no python3 PIL"
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
check_tmp kit_board_start; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_JOIN_PASSWORD=checkpass12 BUILDAT_JOIN_CREATE=1
check_build
sock=buildat-kbstart-$$
weston --backend=headless --xwayland --socket=$sock --width=1400 \
	--height=1000 > "$t/weston.log" 2>&1 &
CHECK_PIDS+=($!)
for i in $(seq 50); do
	d=$(grep -ao "xserver listening on display :[0-9]*" "$t/weston.log" | grep -o ":[0-9]*$")
	[ -n "$d" ] && break
	sleep 0.2
done
[ -n "$d" ] || fail "weston's Xwayland ($t/weston.log)"
cam_egl=$(ls /usr/share/glvnd/egl_vendor.d/*_mesa.json 2>/dev/null | head -1)
[ -n "$cam_egl" ] && export __EGL_VENDOR_LIBRARY_FILENAMES=$cam_egl
SL=$t/srv.log
serve() # <server's arguments>...
{
	start_server "$SL" "Listening at" 300 auto bin/buildat_server \
		-m ../apps/workbench -D "$t/user" -l 4 "$@" ||
		fail "the server did not come up ($SL)"
	CHECK_PIDS+=($SERVER_PID)
}
serve -u menu=board --sim-rate 8
wait_for_log "$SL" "setup code [A-Z0-9]+" 30
code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$SL" | head -1)
[ -n "$code" ] || fail "no setup code ($SL)"
mkfifo "$t/first.fifo"
( export BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_CODE=$code \
	BUILDAT_JOIN_ADMIN="setting open_registration on"
	DISPLAY=$d WAYLAND_DISPLAY= SDL_VIDEODRIVER=x11 timeout 200 bin/buildat \
	-C "$t/client_cache" -D "$t/cu_kitboss" -s localhost:$SERVER_PORT -w 1280x800 \
	-l 3 -o sound_mute=1 -c - < "$t/first.fifo" > "$t/first.log" 2>&1 ) &
first=$!
CHECK_PIDS+=($first)
exec 3> "$t/first.fifo"
# The first pick, and a builder's token (the check's own eye on the game)
cat >&3 <<CMD
wait_log_any 120000 world_menu: the quick page shown, 4
wait_log_any 30000 server window: the page ntfy
frames 3
click Button "Don't add"
frames 5
screenshot $t/pick.png
click Button "Checkers"
wait_log 30000 workbench: next steps shown, invite
frames 3
keypress Escape
wait_log 10000 pause: the menu shown
frames 3
click Button "My account*"
frames 5
click Button "Connect an agent..."
wait_log 10000 accounts: agents: 0 tokens, on
frames 3
click Button "Make a token..."
frames 3
click Button "Make a token"
wait_log 10000 accounts: agents: a token made, builder
frames 3
click Button "copy token"
wait_log 10000 accounts: agents: the token copied
CMD
wait_for_log "$t/first.log" "accounts: agents: the token copied" 150
tok=
for i in $(seq 25); do
	tok=$(DISPLAY=$d xclip -selection clipboard -o 2>/dev/null)
	[ -n "$tok" ] && break
	sleep 0.2
done
[[ $tok =~ ^bat_[0-9a-f]{64}$ ]] || fail "kitboss's builder token: $tok"
echo quit >&3
exec 3>&-
wait $first
grep -aq "A template: to be played at once" "$SL" || fail "not played at once ($SL)"
echo "ok: checkers picked: at its table, running, the next steps shown"

# simplified: the drive's helpers (the agent, the clients, the cells' pixels)
# are kit_board_check.sh's, taken out of it; a file of their own once a third
# check wants them
sed -n "/^cat > .*drive\.py/,/^AT = /p" "$here/util/kit_board_check.sh" |
	sed '1d;$d' > "$t/drive.py"
grep -q "^class Log" "$t/drive.py" || fail "kit_board_check.sh's helpers moved"
cat >> "$t/drive.py" <<'PY'
table = 5 # (each template's board)
def comp(kind):
    return state(table, kind)
def pieces():
    return {m[2]: m[1] for m in re.finditer(r"\d+(\w)([^;|]*)", comp("kit/board")["pieces"])}
def at(what, **want):
    """x5y4="w": that kind there; None: nothing"""
    w = {"%s,%s" % (k[1], k[3]): v for k, v in want.items()}
    until(lambda: all(pieces().get(s) == v for s, v in w.items()), "%s: %s" % (what, w))
def entity(name):
    return [e for e in json.loads(call("get_state", {})[0])["entities"] if e.get("name") == name][0]["id"]
def moves(side):
    """Checkers: [(from, to)] of a side's men, the jumps alone if any"""
    p = {tuple(map(int, s.split(","))): k for s, k in pieces().items() if "," in s}
    l = {1: [], 2: []}
    for (x, y), k in p.items():
        if k.lower() != "wb"[side - 1]:
            continue
        for dy in (1, -1) if k.isupper() else (3 - 2 * side,):
            for dx in (1, -1):
                for far in 1, 2:
                    q = (x + dx * far, y + dy * far)
                    over = p.get((x + dx, y + dy), k).lower() != k.lower()
                    if q not in p and 1 <= min(q) and max(q) <= 8 and (far == 1 or over):
                        l[far].append(("%d,%d" % (x, y), "%d,%d" % q))
    return l[2] or l[1]
def limited(kind):
    """The game played on by the clock: a move at random for who does nothing"""
    call("stop")
    comps = json.loads(call("get_state", {"ids": [table]})[0])["entities"][0]["components"]
    set_p(table, {"time_limit": 2, "time_from": "start"}, [c["type"] for c in comps].index("kit/table"))
    srv.mark()
    call("start")
    return srv.wait(r"kit/table 5: began (.*)")[1]
def to_the_end(name):
    srv.wait(r"kit/table 5: ended over", 240)
    boss.cmd("frames 30")
    boss.shot(name + "_over")
    srv.none(r"local/\w+:\d+: |disabled")
    boss.still(name + " over")
    srv.mark()
    boss.cmd('click Button "New game"')
    srv.wait(r"kit/table 5: began ")

page = part in ("checkers", "eights", "empty")
title = {"checkers": "Checkers", "chess": "Chess", "eights": "Crazy Eights", "empty": "Empty table"}[part]
boss = join("kitboss", "1280x800")
if part != "checkers": # (made before, for the token)
    if not page:
        boss.wait("world_menu: the list shown")
        boss.cmd("frames 5")
        boss.shot("list")
        boss.cmd('click Button "Make a board game*"')
    boss.wait("world_menu: the quick page shown, 4", 20)
    began = time.time()
    boss.cmd("frames 3", 'click Button "%s"' % title)
boss.wait("workbench: next steps shown, invite", 30)
if part != "checkers":
    print("    from the pick to the table: %.1f s" % (time.time() - began))
srv.wait(r"kit/table 5: began kitboss", 20)
boss.fit(0.15)
boss.shot(part)
def guest(seat=2):
    """kitbob comes by touch: a seat of the game under way, no next steps"""
    b = join("kitbob", "412x915", BUILDAT_TOUCH="1")
    srv.wait(r"kit/table 5: late kitbob seat %d" % seat, 20)
    b.fit(0.15)
    b.shot(part + "_phone")
    b.m = 0
    b.none("workbench: next steps")
    return b

if part == "checkers":
    boss.still("the first move awaited")
    a, b = moves(1)[0]
    boss.tap(a, b)
    until(lambda: a not in pieces(), "kitboss's move")
    until(lambda: re.search(r"turn \d+ kitboss", srv.text().split("began")[-1].split("turn 1 ")[-1]), "the bot's move")
    bob = guest()
    a, b = moves(1)[0]
    boss.tap(a, b)
    while a in pieces():
        time.sleep(0.1)
    until(lambda: "acting" in str([s for s in comp("kit/table")["seats"] if s["name"] == "kitbob"]), "kitbob's turn")
    a, b = moves(2)[0]
    bob.tap(a, b, flip=True)
    until(lambda: a not in pieces(), "kitbob's move by touch")
    bob.shot("checkers_phone_moved")
    ok("checkers: a move against the bot, one by a friend who came late, on a phone")
    srv.mark()
    bob.cmd("quit")
    srv.wait("kitbob left", 20)
    assert "Bot" in limited("checkers")
    to_the_end("checkers")
    ok("checkers: to its end with the bot, and a new game")
elif part == "chess":
    bob = guest()
    boss.tap("5,2", "5,5") # (three squares: no rule here to say no)
    at("a pawn where its player wants it", x5y5="P", x5y2=None)
    bob.drag("4,8", "5,5", flip=True)
    at("a queen takes over the pieces between", x5y5="q", x4y8=None)
    boss.drag("1,2", "1,8")
    at("a pawn takes a rook", x1y8="P")
    bob.drag("5,5", "5,4", flip=True)
    at("back", x5y4="q")
    boss.tap("1,8", "1,8")
    at("a pawn made a queen", x1y8="Q")
    boss.shot("chess_played")
    bob.shot("chess_played_phone")
    boss.still("chess")
    bob.still("chess, a phone")
    srv.none("Lua error|disabled")
    ok("chess: moves, a capture and a promotion by hand, no rules")
    boss.cmd('click Button "Invite friends"')
    boss.wait("accounts: the invite page: no link", 20)
    boss.cmd("frames 3", 'click Button "Make an invite link"')
    boss.wait("accounts: the invite page: a link at http", 20)
    boss.cmd("frames 3")
    boss.shot("invite")
    boss.mark()
    boss.cmd("keypress Escape")
    boss.wait("workbench: next steps shown, invite", 20)
    boss.cmd("frames 3", 'click Button "×"', "frames 3")
    boss.shot("next_closed")
    boss.cmd("keypress Escape", "frames 5", 'click Button "Invite friends..."')
    boss.wait("accounts: the invite page: a link", 20)
    ok("Invite friends: a link made; the bar back after it, put away by its ×, the pause menu has it still")
elif part == "eights":
    bob = guest(2)
    boss.still("a hand awaited")
    boss.shot("eights_three")
    print("    seats:", limited("eights"))
    to_the_end("eights")
    ok("crazy eights: a friend in a bot's seat, to its end")
elif part == "empty":
    bob = guest()
    boss.drag((-3.3, -5.5), "4,4")
    at("a counter from its supply", x4y4="w")
    bob.drag((1.1, -5.5), "4,4", flip=True)
    until(lambda: re.search(r"\d+w4,4.*\d+r4,4", comp("kit/board")["pieces"]), "one stacked on it, by touch")
    boss.drag((-3.3, 5.6), "6,5")
    at("a card off the deck", x6y5="c")
    boss.tap((2.4, 5.7))
    until(lambda: "|r" in comp("kit/board")["pieces"], "the dice rolled")
    boss.shot("empty_played")
    bob.shot("empty_played_phone")
    boss.still("the empty table")
    bob.still("the empty table, a phone")
    ok("the empty table: pieces from the supplies, a stack, a card, the dice")
    boss.cmd('click Button "Change this game"')
    boss.wait("kit editor: edit mode on", 20)
    boss.wait(r"kit editor: parameters 5/1 kit/board: chips .*, showing main", 20)
    boss.cmd("frames 40")
    boss.shot("empty_change")
    call("place_prefab", {"prefab": "kit/board_table", "pos": [20, 0.35, 0]}) # (the desk's top at -0.15)
    i = entity("board table")
    until(lambda: "w1,1" in state(i, "kit/board").get("pieces", ""), "its men set up")
    time.sleep(0.9) # (the client's own draw of it: nothing of it is logged)
    call("get_view", {"pos": [17.5, 3, -3], "look_at": [20, 0.6, 0], "width": 960, "height": 600})[1][0].save(
        out + "/board_table.png")
    ok("the editor opened on the board; a kit/board_table placed")
    call("delete", {"id": 5}) # (what kit/controls frames)
    srv.wait("agent: deleted 5")
PY
for part in ${PARTS:-checkers chess eights empty}; do
	if [ "$part" != checkers ]; then
		kill -INT "$SERVER_PID"
		wait "$SERVER_PID" 2> /dev/null
		cp "$SL" "$t/srv_before_$part.log"
		if [ "$part" = chess ]; then
			serve --sim-rate 8 -u menu=projects
		else
			serve --sim-rate 8 -u menu=board
		fi
	fi
	WESTON_X=$d timeout 400 python3 -Iu "$t/drive.py" "http://localhost:$SERVER_PORT/api/v1/mcp" \
		"$tok" "$t" "$part" || fail "see above ($SL, the clients' logs in $t)"
done
# The board deleted, the game opens again
if [ "$part" = empty ]; then
	kill -INT "$SERVER_PID"
	wait "$SERVER_PID" 2> /dev/null
	cp "$SL" "$t/srv_before_again.log"
	serve
	wait_for_log "$SL" "Hosted: [0-9]+ entities" 30 || fail "with its board deleted the game does not open again ($SL)"
	echo "ok: its board deleted, the game opens again"
fi
echo "PASS: the four board games made by the button and played ($t)"
