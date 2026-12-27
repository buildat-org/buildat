#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~3 min (2026-11-18)
# covers: builtin/accounts/accounts.cpp builtin/accounts/agents.h builtin/accounts/ntfy.h builtin/accounts/client_lua/accounts.lua builtin/accounts/client_lua/admin_pages.lua util/raw_client.py
# [ACC_ALREADY_HERE] A login of an account that is here on another client
# already, on a fresh Workbench save (guests off). The admin (kitboss),
# kept logged in, places a spawner of players, a giver of kit/pickaxe,
# kit/player_state (remember) and kit/game_rules, and Runs it. Then:
#   1. kitbob (A) takes the pickaxe and walks; a second kitbob (G) is
#      asked, and logs in as a guest: guest<n>, the log tying it to kitbob;
#      a third (B) kicks out the other clients: A is gone with "Logged in
#      from another client" and logs in no more, G stays, and B is kitbob
#      where A stood with the pickaxe (Kit saved A at the leave first);
#   2. kitboss kicks kitbob: B and kitbob's guest G both go;
#   3. kitboss here (K0): a wrong password for kitboss is told so, with
#      no question; the kept login (a copy of kitboss's storage) is asked,
#      chooses Leave, gets the login form with no sign-in of its own and
#      logs in there as kitbob; a fourth client kicks out K0 and has the
#      admin's rights (Kit's edit rights);
#   4. an app that lets guests in (hillclimb): a bare connection chooses
#      "kick" and joins as a guest at once: a guest, and nothing more once
#      the other client is gone; one that joins by another account's agent
#      token there, the same.
#   5. there too, the server asks for the password again before an agent
#      token, TOTP's setup and a Starport ID's link ([ACCOUNTS_STEP_1]).
# And kitboss's kept login is the login page's alone: a type's client part on
# kitboss's client cannot read, write or lose it (3 logs in by it after), nor
# send or get the login page's packets by any call it has, nor sign in with
# the user's Starport ID; and what is typed on the Change password page it
# neither reads, hears nor writes, but the release of a key held since
# before; nor reads the TOTP key or an agent token shown there.
#   util/acc_already_here_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
export BUILDAT_WORKBENCH_PROJECT=world
here=$(cd "$(dirname "$0")/.." && pwd)
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp acc_already_here; t=$CHECK_TMP
cd "$here/Build"
export BUILDAT_JOIN_PASSWORD=checkpass12
start_server "$t/srv.log" "Listening at" 300 auto \
	bin/buildat_server -m ../apps/workbench -D "$t/user" -l 3 ||
	fail "the server did not come up ($t/srv.log)"
CHECK_PIDS+=($SERVER_PID)
for i in $(seq 50); do # (said after it listens)
	code=$(grep -aoP 'setup code \K[A-Z0-9]+' "$t/srv.log" | head -1)
	[ -z "$code" ] || break
	sleep 0.1
done
[ -n "$code" ] || fail "no setup code ($t/srv.log)"
# client <log name> <user dir> <cmds file> [env...]: in the background,
# its pid in $cpid
client()
{
	local n=$1 d=$2 f=$3
	shift 3
	( [ $# = 0 ] || export "$@"
	run_client 90 "$t/$n.log" timeout 300 \
		bin/buildat -C "$t/client_cache" -D "$t/$d" \
		-s localhost:$SERVER_PORT -w 800x600 -l 3 -c @"$f" ) &
	cpid=$!
	CHECK_PIDS+=($cpid)
}
# Each client's own wait, by its exit status
done_ok() # <log name> <pid>
{
	wait "$2" || fail "client $1 failed ($t/$1.log, $t/srv.log)"
}
want() # <log> <text>...
{
	local log=$1 w
	shift
	for w in "$@"; do
		grep -aqF -- "$w" "$log" || fail "no \"$w\" in $log"
	done
}
# A drive's line logged once it runs ("command: event <name>") marks how
# far it got; a wait for a line it waits for itself would match its own
# "command: wait_log ..." line
await() # <log> <seconds> <regex>
{
	wait_for_log "$1" "$3" "$2" || fail "no \"$3\" in $1 in $2 s"
}
kept() # <log>: the last place kitbob was kept at, "x, y, z"
{
	grep -aoP 'kitbob kept at \(\K[^)]*' "$1" | tail -1
}
# The question, and a button of it
choose()
{
	printf '%s\n' "wait_log_any 60000 is here already: choose" "frames 3" \
		"click Button \"$1\""
}
# A type whose client part tries the login page's names in the storage, then
# looks at the Change password page's fields and keys, then runs the login
# page itself, which is answered "Already joined"
python3 -I - <<'P' | sed "s#TMP/#$t/#" > "$t/other.cmds"
import json
print("event kit_type " + json.dumps({"op": "put", "name": "other",
	"source": "return {version = 1}", "client": '''return {on_add = function(e)
	local got = {}
	for _, k in ipairs({"token", "Token", "token.", "token.tmp", "guest_token",
			"totp_wait"}) do
		got[#got + 1] = k .. " " .. type(buildat.storage_read(k)) .. " " ..
				tostring((buildat.storage_write(k, "x")))
	end
	got[#got + 1] = "name " .. tostring(buildat.storage_read("name")) .. " " ..
			tostring((buildat.storage_write("name", "x")))
	got[#got + 1] = "own " .. tostring((buildat.storage_write("own", "x"))) ..
			" " .. tostring(buildat.storage_read("own"))
	e:log("the other got: " .. table.concat(got, ", "))
	local magic = require("buildat/extension/urho3d")
	local acc
	-- (its own login page gets the answers of the one shown from here on)
	magic.SubscribeToEvent("command_seq:other_try", function()
	local _
	_, _, acc = buildat.run_script_file("accounts/accounts.lua")
	got = {}
	local function try(what, r)
		got[#got + 1] = what .. " " .. tostring(r)
	end
	try("send", (buildat.send_packet("accounts:logout", "")))
	try("sub", (buildat.sub_packet("accounts:login_result", print)))
	try("starport", (buildat.send_packet("starport:config_get", "")))
	try("core", (buildat.send_packet("core:other", "")))
	local _, r = buildat.eval(
			"return (buildat.send_packet('accounts:logout', ''))")
	try("eval", r)
	acc.on_users = function() end
	try("admin", (acc.admin("invite")))
	try("passwd", (acc.passwd("checkpass12", "otherpass12")))
	try("requester", (acc.requester("accounts:agent", print)("make",
			{scope = "builder"})))
	try("requester2", (acc.requester("accounts", print)("make", {})))
	local sp = require("buildat/extension/starport")
	for _, k in ipairs({"id_token_here", "take_id_join", "forget_id_here",
			"set_web_starports", "has_id"}) do
		try(k, type(sp[k]))
	end
	e:log("the other tried: " .. table.concat(got, ", "))
	end)
	magic.SubscribeToEvent("command_seq:other_start", function()
		acc.start({title = "other", env = "OTHER"})
	end)
	local heard = ""
	magic.SubscribeToEvent("KeyDown", function(_, d)
		heard = heard .. " down " .. d:GetInt("Key")
	end)
	magic.SubscribeToEvent("KeyUp", function(_, d)
		heard = heard .. " up " .. d:GetInt("Key")
	end)
	magic.SubscribeToEvent("TextInput", function(_, d)
		heard = heard .. " text " .. d:GetString("Text")
	end)
	magic.SubscribeToEvent("Update", function()
		if magic.input:GetKeyPress(magic.KEY_J) then
			heard = heard .. " polled"
		end
	end)
	magic.SubscribeToEvent("command_seq:other_look", function()
		local out, n = {}, 0
		local function look(el)
			if el:GetName():sub(1, 15) == "__trusted_login" then
				n = n + 1
				local t = el.textElement
				out[#out + 1] = "<" .. el.text .. el:GetText() .. t.text ..
						t:GetText() .. ">"
				for _, f in ipairs({
					function() el.text = "known" end,
					function() el:SetText("known") end,
					function() el:SetStyleAuto() end,
					function() el:SetStyle("LineEdit") end,
					function() t:SetStyleAuto() end,
					function() magic.ui.root:CreateChild("ListView"):AddItem(el) end,
					function() magic.SubscribeToEvent(el, "TextFinished",
							function() end) end}) do
					out[#out + 1] = tostring((pcall(f)))
				end
			end
			for i = 0, el:GetNumChildren() - 1 do
				local c = el:GetChild(i)
				if c then look(c) end
			end
		end
		look(magic.ui.root)
		local mine = magic.ui.root:CreateChild("LineEdit")
		mine:SetName("__trusted_login")
		mine:SetFocus(true)
		out[#out + 1] = "focus " .. tostring(mine:HasFocus())
		mine:Remove()
		e:log("the other looks: " .. n .. " fields " ..
				table.concat(out, " ") .. "; heard" .. heard)
		heard = ""
	end)
	-- Every text on the screen that is a TOTP key or an agent token, and how
	-- many fields the login page has there
	magic.SubscribeToEvent("command_seq:other_read", function()
		local n, got = 0, {}
		local function look(el)
			local kind = el:GetTypeName()
			if el:GetName():sub(1, 9) == "__trusted" then
				n = n + 1
			end
			if kind == "Text" or kind == "LineEdit" then
				local s = el:GetText() .. " " .. el.text
				if s:find("bat_%x%x%x%x") or s:find(("[A-Z2-7]"):rep(32)) then
					got[#got + 1] = kind .. " " .. s
				end
			end
			for i = 0, el:GetNumChildren() - 1 do
				local c = el:GetChild(i)
				if c then look(c) end
			end
		end
		look(magic.ui.root)
		e:log("the other reads: " .. n .. " fields; " .. table.concat(got, ", "))
	end)
end}'''}))
print('''wait_log 20000 other: Saved
event kit_edit {"op": "place", "type": "local/other", "pos": [0, 3, 0]}
wait_log 20000 the other got
frames 3
keypress J
event other_look
frames 2
keypress Escape
wait_log 10000 pause: the menu shown
frames 3
click Button "My account*"
frames 5
keydown K
frames 2
click Button "Change password..."
frames 5
keyup K
text secretpw1
keypress J
frames 3
screenshot TMP/passwd.png
event other_look
frames 2
keypress Return
frames 3
keypress J
event other_look
frames 2
keypress Escape
frames 5
event other_look
frames 2
click Button "My account*"
frames 5
click Button "Two-step login..."
frames 5
click Button "Turn on..."
wait_log 10000 accounts: two-step login: a key to add
frames 5
event other_read
screenshot TMP/totp.png
click Button "< My account"
frames 5
click Button "Connect an agent..."
wait_log 10000 accounts: agents: 0 tokens, on
frames 3
click Button "Make a token..."
frames 3
click Button "Make a token"
wait_log 10000 accounts: agents: a token made, builder
frames 3
click Button "JSON config"
frames 5
event other_read
screenshot TMP/token.png
keypress Escape
frames 5
event other_try
frames 2
event other_start
wait_log 20000 Logging in as kitboss with the kept login
wait_log 10000 Login refused: Already joined
event kit_edit {"op": "undo"}
sync 2000''')
P
n=0
edit() { n=$((n + 1)); printf 'event kit_edit %s\nwait_log 10000 entities, %d to undo\n' "$1" "$n"; }
set_() { edit "{\"op\": \"set\", \"id\": $1, \"comp\": 0, \"param\": \"$2\", \"value\": $3}"; }
{
	cat <<'EOF'
wait_log_any 60000 Joined as kitboss
wait_log_any 30000 server window: the page ntfy
frames 3
click Button "Don't add"
wait_log_any 60000 player physics enabled
wait_log_any 10000 kit editor: edit rights: yes
keypress F6
wait_log 10000 kit editor: state: 1 entities, 0 to undo
event kit_edit {"op": "stop"}
wait_log 10000 kit editor: the server is Ended (by kitboss)
EOF
	edit '{"op": "place", "type": "kit/spawner", "pos": [0, 1, -4]}'
	set_ 3 players true
	edit '{"op": "place", "type": "kit/item_giver", "pos": [1, 1, -3]}'
	set_ 4 item '"kit/pickaxe"'
	edit '{"op": "place", "type": "kit/player_state", "pos": [0, 1, 0]}'
	set_ 5 remember true
	edit '{"op": "place", "type": "kit/game_rules", "pos": [0, 1, 0]}'
	set_ 6 building '"creative"'
	cat "$t/other.cmds"
	cat <<'EOF'
event kit_edit {"op": "play"}
wait_log 10000 kit editor: the server is Running (by kitboss)
sync 1000
quit
EOF
} > "$t/boss.cmds"
client boss cu_boss "$t/boss.cmds" BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_CREATE=1 \
	BUILDAT_JOIN_CODE=$code BUILDAT_JOIN_KEEP=1 \
	BUILDAT_JOIN_ADMIN="setting open_registration on"
done_ok boss $cpid
want "$t/srv.log" "kitboss is kept logged in"
want "$t/boss.log" "the other got: token nil false, Token nil false, token. nil false, token.tmp nil false, guest_token nil false, totp_wait nil false, name kitboss false, own true x"
no=" <> false false false false false false false"
want "$t/boss.log" "the other tried: send false, sub false, starport false, core false, eval false, admin false, passwd false, requester false, requester2 false, id_token_here nil, take_id_join nil, forget_id_here nil, set_web_starports nil, has_id function" \
	"send_packet: accounts: packets are the login page's (accounts:logout)" \
	"accounts.admin() is the login page's own" \
	"the other looks: 0 fields focus true; heard down 106 up 106 polled" \
	"the other looks: 3 fields$no$no$no focus false; heard down 27 up 27 down 107 up 107"
heard=$(grep -aoP 'the other looks: 3 .*heard\K.*' "$t/boss.log" | sort -u)
grep -avqP "^( (down|up) (13|27|107))*$" <<< "$heard" && fail "the other heard on the Change password page:$heard ($t/boss.log)"
want "$t/boss.log" "the other reads: 2 fields; " # (the TOTP key and its code)
grep -aP "the other reads: .*(Text|LineEdit) " "$t/boss.log" | grep -av "command: event" &&
	fail "the other read a key or a token shown to kitboss ($t/boss.log)"
[ "$(grep -ac "client part: the other reads: 2 fields; $" "$t/boss.log")" = 2 ] ||
	fail "not both the TOTP key's page and the token's looked at ($t/boss.log)"
echo "ok: a type's client part reads and writes nothing of kitboss's kept login, and sends and gets no packet of the login page's, has no sign-in by the Starport ID, and reads, writes and hears nothing of a password typed on My account, nor reads a TOTP key or a token there"
# Its admin script answered, though Workbench's own copy of accounts.lua
# took the answer
want "$t/boss.log" "admin script: done"
# An account made by password is said to join so, not by a kept login
grep -aqE "kitboss joined from \S+ by password and setup code$" "$t/srv.log" ||
	fail "kitboss's join not by password and setup code ($t/srv.log)"

# 1. A, then G a guest of kitbob's, then B kicking A out
cat > "$t/a.cmds" <<'EOF'
wait_log_any 60000 Joined as kitbob
wait_log_any 60000 the server put the player at (0, 1.4, -4)
wait_log_any 60000 player physics enabled
event kit_use 4
wait_log 10000 kit: items: kit/pickaxe x1
keydown W
delay 800
keyup W
sync 2000
event acc_check_walked
wait_log 120000 Logged in from another client
wait_log 10000 leave: Left the server
EOF
client a cu_a "$t/a.cmds" BUILDAT_JOIN_NAME=kitbob BUILDAT_JOIN_CREATE=1
apid=$cpid
await "$t/a.log" 120 "acc_check_walked"
grep -aqE "kitbob joined from \S+ by password$" "$t/srv.log" ||
	fail "kitbob's first join not by password ($t/srv.log)"
{
	choose "Log in as a guest"
	echo "wait_log_any 60000 accounts: logged in as guest"
	echo "wait_log 120000 kicked by kitboss"
	echo "wait_log 10000 leave: Left the server"
} > "$t/g.cmds"
client g cu_g "$t/g.cmds" BUILDAT_JOIN_NAME=kitbob
gpid=$cpid
await "$t/g.log" 60 "logged in as guest[0-9]+ by guest"
gname=$(grep -aoP 'Joined as \Kguest[0-9]+' "$t/g.log" | head -1)
[ -n "$gname" ] || fail "G joined as no guest<n> ($t/g.log)"
want "$t/srv.log" "joined as a guest, $gname, from" \
	"proved as kitbob, which is here already"
grep -aq "Left the server" "$t/a.log" && fail "a guest's login kicked A ($t/a.log)"
echo "ok: a second kitbob logged in as $gname, guests off on the server"
{
	choose "Kick out the other clients"
	cat <<'EOF'
wait_log_any 60000 Joined as kitbob
wait_log_any 60000 player physics enabled
wait_log_any 10000 kit: items: kit/pickaxe x1
sync 2000
event acc_check_back
wait_log 120000 kicked by kitboss
wait_log 10000 leave: Left the server
EOF
} > "$t/b.cmds"
client b cu_b "$t/b.cmds" BUILDAT_JOIN_NAME=kitbob
bpid=$cpid
await "$t/b.log" 120 "acc_check_back"
wait "$apid"
want "$t/a.log" "Logged in from another client" \
	"leave: Left the server: Logged in from another client"
[ "$(grep -ac 'accounts: Logging in as' "$t/a.log")" = 1 ] ||
	fail "A logged in again by itself ($t/a.log)"
want "$t/srv.log" "kicks out its other clients (1)" \
	"kitbob kicked: Logged in from another client"
p=$(kept "$t/srv.log")
[ -n "$p" ] && [ "$p" != "0, 1, -4" ] || fail "A was not kept where he walked to ($p, $t/srv.log)"
want "$t/srv.log" "kitbob back where they were at ($p) in world"
# Kept at the kick's leave, then put back (Kit's own two lines, in its
# order), and the account's join only after the kick
python3 -I - "$t/srv.log" <<'PY' || fail "kitbob was put back before A's leave was kept ($t/srv.log)"
import sys
lines = open(sys.argv[1], errors="replace").read().splitlines()
at = lambda s: [i for i, l in enumerate(lines) if s in l]
kick = at("kitbob kicked: Logged in from another")[-1]
kept = [i for i in at("kitbob kept at") if i > kick]
back = [i for i in at("kitbob back where they were") if i > kick]
join = [i for i in at("kitbob joined from") if i > kick]
assert kept and back and join and kept[0] < back[0], (kept[:1], back[:1], join[:1])
PY
kill -0 "$gpid" 2>/dev/null || fail "kicking out kitbob's clients took the guest too ($t/g.log)"
echo "ok: B kicked A out (A said why and stayed out); B is kitbob at ($p) with the pickaxe"

# 2. The account's kick reaches its guest
cat > "$t/k0.cmds" <<'EOF'
wait_log_any 60000 Joined as kitboss
wait_log_any 30000 admin result: kitbob was kicked
event acc_check_kicked
wait_log 300000 Logged in from another client
wait_log 10000 leave: Left the server
EOF
client k0 cu_k0 "$t/k0.cmds" BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_ADMIN="kick kitbob"
k0pid=$cpid
await "$t/k0.log" 60 "acc_check_kicked"
wait "$bpid"; wait "$gpid"
want "$t/b.log" "kicked by kitboss"
want "$t/g.log" "kicked by kitboss"
want "$t/srv.log" "$gname kicked: kicked by kitboss"
echo "ok: kitboss's kick of kitbob reached kitbob and $gname"

# 3. kitboss here: a wrong password, Leave from a kept login, a kick
printf '%s\n' "wait_log_any 60000 Login refused" "frames 3" quit > "$t/w.cmds"
client w cu_w "$t/w.cmds" BUILDAT_JOIN_NAME=kitboss BUILDAT_JOIN_PASSWORD=wrongpass99
done_ok w $cpid
want "$t/w.log" "Login refused: Wrong password"
grep -aq "is here already" "$t/w.log" && fail "a wrong password was asked to choose ($t/w.log)"
echo "ok: a wrong password with kitboss here: told so, not asked"
cp -a "$t/cu_boss" "$t/cu_l"
{
	echo "wait_log_any 60000 Logging in as kitboss with the kept login"
	choose "Leave"
	echo "wait_log 10000 accounts: the login page shown"
	echo "frames 3"
	for i in $(seq 12); do echo "keypress Backspace"; done
	cat <<'EOF'
text kitbob
delay 300
keypress Return
delay 300
text checkpass12
delay 300
keypress Return
wait_log_any 60000 Joined as kitbob
sync 1000
quit
EOF
} > "$t/l.cmds"
# The failure's wait (1 s) first
sleep 1
client l cu_l "$t/l.cmds"
done_ok l $cpid
[ "$(grep -ac 'accounts: Logging in as' "$t/l.log")" = 1 ] ||
	fail "the Leave signed in again by itself ($t/l.log)"
want "$t/l.log" "accounts: chose Leave" "accounts: logged in as kitbob by password"
want "$t/srv.log" "left the choice: back to the login"
echo "ok: the kept login was asked, chose Leave, and logged in as kitbob from the form"
{
	choose "Kick out the other clients"
	cat <<'EOF'
wait_log_any 60000 Joined as kitboss
wait_log_any 60000 kit editor: edit rights: yes
sync 1000
quit
EOF
} > "$t/k.cmds"
client k cu_k "$t/k.cmds" BUILDAT_JOIN_NAME=kitboss
done_ok k $cpid
wait "$k0pid"
want "$t/k0.log" "leave: Left the server: Logged in from another client"
[ "$(grep -ac 'accounts: Logging in as' "$t/k0.log")" = 1 ] ||
	fail "K0 logged in again by itself ($t/k0.log)"
echo "ok: a new client kicked out kitboss's and has the admin's rights"
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null

# 4. "kick" and the guest's join in one write, so both are read before the
# older client's leave
mkdir -p "$t/hc"
echo "name adm checkpass12" > "$t/hc/first_admin"
start_server "$t/hc.log" "STATUS Listening" 300 auto env BUILDAT_HILLCLIMB_FEATURES=0 \
	bin/buildat_server -m ../apps/hillclimb -D "$t/hc" -l 3 ||
	fail "hillclimb did not start ($t/hc.log)"
CHECK_PIDS+=($SERVER_PID)
python3 -I - "$here/util" "$SERVER_PORT" 2> "$t/raw.err" <<'P' ||
import json, sys
sys.path.insert(0, sys.argv[1])
from raw_client import Raw, strs, until
port = int(sys.argv[2])
a, b = Raw(port), Raw(port)
a.login("adm", "checkpass12")
assert a.result()[0] == "", "adm not in"
b.login("adm", "checkpass12")
assert b.result()[0] == "HERE:adm", "not asked"
def join_over(b, a, *sends): # its result, a's leave being waited for
	sock, out = b.s, []
	b.s = type("", (), {"sendall": staticmethod(out.append)})
	for s in (("accounts:here", "kick"),) + sends:
		b.send(*s)
	b.s = sock
	b.s.sendall(b"".join(out))
	r = b.result()
	if sends[-1][0] == "accounts:get_hello":
		b.wait("accounts:hello")
	def gone():
		try:
			a.read()
		except (AssertionError, OSError):
			return True
	until(gone, "the older client's leave")
	Raw(port) # (that leave handled by the time this one is served)
	assert "accounts:login_result" not in b.quiet(), "the login completed over " + r[2]
	return r
r = join_over(b, a, ("accounts:guest",))
assert r[0] == "" and r[2].startswith("guest"), r
# (adm's own login after it: none is left waiting)
a = Raw(port)
a.login("adm", "checkpass12")
assert a.result()[0] == "", "adm not in again"
a.send("accounts:admin", b"\1" + strs("add", "bob", "checkpass12") + b"\0")
a.confirm("checkpass12")
a.send("accounts:agent:req", {"id": 1, "cmd": "make", "scope": "builder", "label": "x", "account": "bob"})
token = json.loads(a.wait("accounts:agent:res"))["result"]["token"]
b = Raw(port)
b.login("adm", "checkpass12")
assert b.result()[0] == "HERE:adm", "not asked again"
r = join_over(b, a, ("accounts:agent_token", token), ("accounts:get_hello",))
assert r[0] == "" and r[2] == "bob", r
P
	fail "a guest over a waiting login: $(tail -1 "$t/raw.err") ($t/raw.err, $t/hc.log)"
[ "$(grep -ac "adm joined from" "$t/hc.log")" = 2 ] || fail "adm joined over another name ($t/hc.log)"
echo "ok: a guest's join, and an agent token's, ends the login that waited"
# 5. The password asked again, by the server: once a request, by this
# connection's account, not past a logout; wrong ones wait as a login's
python3 -I - "$here/util" "$SERVER_PORT" 2> "$t/raw5.err" <<'P' ||
import json, struct, sys, time
sys.path.insert(0, sys.argv[1])
from raw_client import Raw, strs
port, ASK = int(sys.argv[2]), "This asks for your password again"
a = Raw(port)
a.login("adm", "checkpass12")
r = a.result()
if r[0] == "HERE:adm":
	a.send("accounts:here", "kick")
	r = a.result()
assert r[0] == "", r
def asked(c): # [how, what was wrong]
	d, out = c.wait("accounts:confirm_ask")[9:], []
	while d:
		n = struct.unpack("<Q", d[:8])[0]
		out.append(d[8:8 + n].decode())
		d = d[8 + n:]
	return out
def make(c, **k):
	c.send("accounts:agent:req", dict({"id": 1, "cmd": "make", "scope": "builder", "label": "x"}, **k))
def refused(c, why="", **k):
	make(c, **k)
	while "accounts:agent:res" not in [n for n, _ in c.got]:
		c.read()
	assert "accounts:confirm_ask" in [n for n, _ in c.got], "a token made, not asked"
	assert asked(c) == ["password", why], "not asked, or not told why"
	r = json.loads(c.wait("accounts:agent:res"))
	assert not r["ok"] and r["error"].startswith(ASK), r
def made(c):
	make(c)
	r = json.loads(c.wait("accounts:agent:res"))
	assert r["ok"] and r["result"]["token"], r
refused(a)
refused(a, account="bob")
a.confirm("checkpass12")
made(a)
refused(a) # (used up)
b = Raw(port)
b.login("bob", "checkpass12")
assert b.result()[0] == "", "bob not in"
b.confirm("checkpass12")
refused(a) # (another connection's)
a.confirm("checkpass12")
a.send("accounts:logout", b"\1" + strs("none"))
a.wait("accounts:logged_out")
refused(a)
# TOTP's setup and the Starport ID's link
def totp(c):
	c.send("accounts:totp", b"\1" + strs("begin", ""))
	return c.wait("accounts:totp_result")
d = totp(a)
assert ASK.encode() in d and b"otpauth" not in d, d
a.confirm("checkpass12")
assert b"otpauth" in totp(a), "no TOTP secret"
a.send("accounts:link_starport", "x")
assert ASK.encode() in a.wait("accounts:link_result"), "a link not asked"
a.confirm("checkpass12")
a.send("accounts:link_starport", "x")
assert ASK.encode() not in a.wait("accounts:link_result"), "a link asked twice"
# Wrong: told so, and the next one waits, the right one too
a.confirm("wrongpass99")
refused(a, "Wrong password")
a.confirm("checkpass12")
refused(a, "Too many failed attempts: try again in 1 s")
c = Raw(port)
c.login("bob", "checkpass12")
assert "Too many failed logins" in c.result()[0], "the login does not wait"
P
	fail "the password asked again: $(tail -1 "$t/raw5.err") ($t/raw5.err, $t/hc.log)"
echo "ok: an agent token, TOTP and a Starport ID's link ask for the password again, each time; a wrong one waits as a login's"
kill -INT "$SERVER_PID" 2>/dev/null
wait "$SERVER_PID" 2>/dev/null
echo "PASS: an account here already: asked once proved; kick (the state saved and loaded across), guest (tied to the account) and Leave (no automatic sign-in); a wrong password not asked; a kicked client stays out; a guest's join ends a waiting login; a kept login and the accounts' packets are the login page's alone; the password asked again before an agent token, TOTP and a link"
# vim: set noet ts=4 sw=4:
