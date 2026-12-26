#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~4 min, more with a cold module cache (2026-12-25)
# covers: builtin/accounts/invite_link.h builtin/accounts/client_lua/accounts.lua apps/workbench/main/** src/client/web/index.html builtin/chat/chat.cpp builtin/voice/voice.cpp
# [KIT_INVITE_LINK] "Invite friends..." in Workbench:
#   1. The launcher's own user (a launcher=1 server on 127.0.0.1): the
#      pause menu's Invite friends..., this computer only, Open to LAN,
#      Make an invite link; then an account made a Steward (mod).
#      A part of the game's own logs what buildat.server_invite() gives it.
#   2. A phone (Chrome, 390x844, touch) opens the link: a name page, "Ann",
#      in the game, whose part gets no secret; its edit refused; reloaded,
#      back as Ann, nothing asked.
#   3. A native client given the link: "ann" is taken, "Cat" is in.
#   4. The server again, a dedicated one of the same data and port: Ann is
#      back at once with the same entity, and Cat, who stays.
#   5. By bare connections (raw.py below): 10 new names an hour an address,
#      a proxy's client by the address it forwards; a guest's own
#      accounts:admin, accounts:invite_link and world_menu packets do
#      nothing; New link (mod's) forgets those not in, with their mutes; the
#      old one refused six times and the new one and mod's password taken at
#      once from that address; accounts:invited while an account's login
#      waits for its choice; one guest back twice at once; Remove, and the
#      same name again is a new guest with a new entity.
#   6. Ann's old link refused, the login page saying so; by the new one Ann
#      is a new guest. mod on a phone (asked about ntfy first, as a guest has
#      come) sees the guests, removes Ann, makes a new link and ends it: Cat
#      stays until they leave. A wrong secret is refused.
#   7. The QR codes of the owner's and mod's windows read back, where OpenCV
#      can be compiled against; the secrets are in no log.
# KEEP_TMP=1 keeps $t: o_window.png, ann/name.png, ann/in.png,
# mod/window.png, mod/ended.png, ann/ended.png.
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
command -v "${CHROME:-google-chrome}" > /dev/null && [ -f "$here/web/buildat.wasm" ] ||
	skip "no Chrome or web/"
ip route get 192.0.2.1 > /dev/null 2>&1 || skip "this machine is on no network"
check_tmp invite_link; t=$CHECK_TMP
export BUILDAT_WORKBENCH_PROJECT=world
cd "$here/Build"
client(){ timeout 400 bin/buildat -w 1100x700 -l 3 -o sound_mute=1 "$@"; }
server(){ # <log> <port> [args]
	local log=$1 port=$2; shift 2
	start_server "$log" "STATUS Listening" 300 "$port" bin/buildat_server \
		-m ../apps/workbench -D "$t/srv" -C "$t/srv.cache" -l 3 "$@" ||
		fail "the server ($log)"
	CHECK_PIDS+=($SERVER_PID)
}
stored(){ # the invite link's secret as the server keeps it, "" for none
	python3 -I - "$t/srv" <<'P'
import glob, re, sqlite3, sys
for f in glob.glob(sys.argv[1] + "/**/*.sqlite", recursive=True):
    db = sqlite3.connect(f"file:{f}?mode=ro", uri=True)
    for (n,) in db.execute("select name from sqlite_master where type='table'").fetchall():
        for r in db.execute(f'select * from "{n}"'):
            c = [x.decode("latin1") if isinstance(x, bytes) else str(x) for x in r]
            if any(x.endswith("invite_link") for x in c) and re.fullmatch("[A-Z0-9]{26}", c[-1]):
                print(c[-1]); sys.exit()
P
}
phone(){ # <out> <steps>
	TOUCH=1 WEB_DRIVE_VIEWPORT=390x844@1 WEB_DRIVE_URL=${3:-$link} \
		"$here/util/web_drive.sh" chrome workbench "$2" "$t/$1" > "$t/$1.drive" 2>&1 ||
		fail "the phone $1 ($(grep -a "^step\|fail" "$t/$1.drive" | tail -2); $t/$1)"
}

# 1
python3 -I - > "$t/type.cmd" <<'P'
import json
print("event kit_type " + json.dumps({"op": "put", "name": "nosy",
	"source": "return {version = 1}", "client": '''return {on_add = function(e)
	e:log("the invite is <" .. buildat.server_invite() .. ">")
end}'''}))
P
server "$t/s1.log" auto -u launcher=1 -A 127.0.0.1
port=$SERVER_PORT
cat > "$t/o.cmds" <<C
wait_log_any 120000 player physics enabled
wait_log_any 20000 admin script: done
event kit_edit {"op": "mode", "on": true}
sync 5000
$(cat "$t/type.cmd")
wait_log 20000 nosy: Saved
event kit_edit {"op": "place", "type": "local/nosy", "pos": [0, 3, 0]}
sync 5000
event kit_edit {"op": "mode", "on": false}
sync 5000
keypress Escape
wait_log 5000 pause: the menu shown
click Button "Invite friends..."
wait_log 5000 accounts: the invite page: this computer only
frames 3
screenshot $t/o_here.png
click Button "Open to LAN"
wait_log 10000 accounts: the invite page: no link
frames 3
click Button "Make an invite link"
wait_log 5000 accounts: the invite page: a link at http://
frames 3
screenshot $t/o_window.png
click Button "Copy"
wait_log 5000 accounts: the invite link copied
keypress Escape
wait_log 5000 pause: the menu shown
quit
C
BUILDAT_JOIN_ADMIN=$'add mod checkpass12\nlevel mod 30' client -C "$t/co" -D "$t/uo" \
	-s 127.0.0.1:$port -c @"$t/o.cmds" > "$t/o.log" 2>&1 ||
	fail "the owner ($(grep -a "Command sequence failed" "$t/o.log" | tail -1); $t/o.log)"
at=$(grep -ao "a link at http://[0-9.]*:$port" "$t/o.log" | head -1 | cut -d' ' -f4)
[ -n "$at" ] || fail "the link is not the LAN's ($(grep -a "the invite page" "$t/o.log" | tail -1))"
secret=$(stored)
[ -n "$secret" ] || fail "no secret in the server's store"
link="$at/#invite=$secret"
echo "ok: opened to the LAN and a link made, at $at"

# 2
cat > "$t/ann.json" <<'J'
[["nav", "${URL}"], ["waitlog", "accounts: the invited guest's name asked", 120],
 ["wait", 800], ["shot", "${OUT}/name.png"],
 ["tap", "LineEdit", "guest name"], ["frames", 3], ["type", "Ann"], ["frames", 3],
 ["tap", "Button", "Join"], ["waitlog", "Joined as Ann", 20],
 ["waitlog_any", "player physics enabled", 120], ["waitlog_any", "client part: the invite is <>", 20],
 ["wait", 1000], ["shot", "${OUT}/in.png"],
 ["event", "kit_edit {\"op\": \"mode\", \"on\": true}"], ["sync", 3000],
 ["event", "kit_edit {\"op\": \"place\", \"type\": \"kit/sign\", \"pos\": [0, 1, 0]}"], ["sync", 3000],
 ["eval", "location.reload(), 'reload'"],
 ["waitlog", "accounts: joining as the guest Ann", 120], ["waitlog", "Joined as Ann", 20],
 ["waitlog", "player physics enabled", 120]]
J
phone ann "$t/ann.json"
grep -aq "An edit (mode) by peer [0-9]* refused: no edit rights" "$t/s1.log" &&
	grep -aq "An edit (place) by peer [0-9]* refused: no edit rights" "$t/s1.log" ||
	fail "the guest's edits not refused ($t/s1.log)"
grep -aq "Ann joined from .* as a guest by the invite link, back" "$t/s1.log" ||
	fail "Ann not back after the reload ($t/s1.log)"
echo "ok: a phone in by the link with a name alone, its secret not the game's to read; edits refused; back after a reload"

# 3
cat > "$t/cat.cmds" <<C
wait_log 60000 accounts: the invited guest's name asked
frames 3
text ann
frames 2
keypress Return
wait_log 5000 Login refused: The name ann is taken
frames 3
keydown ctrl
keypress A
keyup ctrl
frames 2
text Cat
frames 2
click Button "Join"
wait_log 10000 Joined as Cat
wait_log_any 60000 player physics enabled
keypress Escape
wait_log 5000 pause: the menu shown
frames 3
click Button "Invite friends..."
quit
C
client -C "$t/cc" -D "$t/uc" -s "$link" -c @"$t/cat.cmds" > "$t/cat.log" 2>&1
grep -aq "Joined as Cat" "$t/cat.log" ||
	fail "Cat ($(grep -a "Command seq" "$t/cat.log" | tail -1); $t/cat.log)"
grep -aq 'click: no visible, uncovered Button "Invite friends..."' "$t/cat.log" ||
	fail "a guest has Invite friends... ($(grep -a "Command seq" "$t/cat.log" | tail -1); $t/cat.log)"
echo "ok: a native client in by the same link; a name taken is refused in any case"

# 4
kill $SERVER_PID; wait $SERVER_PID 2>/dev/null
server "$t/s2.log" "$port"
[ "$(stored)" = "$secret" ] || fail "the link did not outlive the restart"
cat > "$t/back.json" <<'J'
[["nav", "${URL}"], ["waitlog", "accounts: joining as the guest Ann", 120],
 ["waitlog", "Joined as Ann", 20], ["waitlog_any", "player physics enabled", 120], ["wait", 500]]
J
phone ann "$t/back.json"
n=$(cat "$t/s1.log" "$t/s2.log" | grep -ac "Ann is entity")
[ "$n" = 1 ] || fail "Ann had $n entities, not the one ($t/s1.log, $t/s2.log)"
grep -aq "Guest Ann's entity .* dropped" "$t/s1.log" "$t/s2.log" && fail "Ann's entity dropped as they left"
# Cat back by the token their client kept, and in while the link ends
echo "wait_log 300000 never" > "$t/stay.cmds"
timeout 400 bin/buildat -w 640x400 -l 3 -o sound_mute=1 -C "$t/cc" -D "$t/uc" \
	-s "$link" -c @"$t/stay.cmds" > "$t/stay.log" 2>&1 &
cat=$!; CHECK_PIDS+=($cat)
wait_for_log "$t/s2.log" "Cat joined from .* as a guest by the invite link, back" 60 ||
	fail "Cat not back ($t/stay.log)"
echo "ok: Ann back after a restart with the same entity, and Cat"

# 5
cat > "$t/raw.py" <<'P'
import base64, glob, json, os, re, socket, sqlite3, struct, sys, time
port, link, srv, log = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
def until(f, what, secs=20):
	end = time.time() + secs
	while True:
		v = f()
		if v:
			return v
		assert time.time() < end, "never: " + what
		time.sleep(0.05)
def text():
	return open(log, errors="replace").read()
def keys(): # of the server's own stores
	out = set()
	for f in glob.glob(srv + "/**/_*/save.sqlite", recursive=True):
		db = sqlite3.connect(f"file:{f}?mode=ro", uri=True)
		out |= {s + ":" + k for s, k in db.execute("select store, key from store")}
		db.close()
	return out
def strs(*l): # cereal's portable binary
	return b"".join(struct.pack("<Q", len(x)) + x.encode() for x in l)
class Raw: # a client's connection; xff: over a WebSocket, as a proxy's client there
	def __init__(self, xff=None):
		self.s = socket.create_connection(("127.0.0.1", port), 10)
		self.ws, self.raw, self.buf, self.ids, self.names = xff, b"", b"", {}, {0: ""}
		self.got = []
		if xff:
			self.s.sendall(("GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n"
				"Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n"
				"Sec-WebSocket-Protocol: binary\r\nX-Forwarded-For: " + xff + "\r\n"
				"Sec-WebSocket-Key: " + base64.b64encode(os.urandom(16)).decode() +
				"\r\n\r\n").encode())
			while b"\r\n\r\n" not in self.raw:
				self.raw += self.s.recv(65536)
			head, self.raw = self.raw.split(b"\r\n\r\n", 1)
			assert b" 101 " in head, head
		v = b"0.8.0"
		b = struct.pack("<IIQ", 1, 1, len(v)) + v + struct.pack("<IQ", 2, 0)
		self.packet(2, b"\1\1\0" + bytes([len(b)]) + b)
		# As a client with every file: Workbench's join page, then the game
		self.send("core:all_files_transferred")
		while b"main/join.lua" not in self.wait("core:run_script"):
			pass
	def packet(self, t, data):
		p = struct.pack("<HBI", t, 0, len(data)) + data
		if self.ws:
			n = len(p)
			p = b"\x82" + (bytes([128 | n]) if n < 126 else b"\xfe" +
				struct.pack(">H", n)) + b"\0\0\0\0" + p
		self.s.sendall(p)
	def send(self, name, data=b""):
		if name not in self.ids:
			self.ids[name] = 100 + len(self.ids)
			self.packet(0, struct.pack("<HI", self.ids[name], len(name)) + name.encode())
		self.packet(self.ids[name], data if isinstance(data, bytes) else
			(data if isinstance(data, str) else json.dumps(data)).encode())
	def read(self):
		d = self.s.recv(65536)
		assert d, "disconnected"
		if not self.ws:
			self.buf += d
		else:
			self.raw += d
			while len(self.raw) >= 2:
				n, at = self.raw[1], 2
				if n >= 126:
					at = 4 if n == 126 else 10
					if len(self.raw) < at:
						break
					n = int.from_bytes(self.raw[2:at], "big")
				if len(self.raw) < at + n:
					break
				if self.raw[0] & 15 in (0, 2):
					self.buf += self.raw[at:at + n]
				self.raw = self.raw[at + n:]
		while len(self.buf) >= 7:
			t, _, n = struct.unpack("<HBI", self.buf[:7])
			if len(self.buf) < 7 + n:
				break
			d, self.buf = self.buf[7:7 + n], self.buf[7 + n:]
			if t == 0:
				self.names[d[0] | d[1] << 8] = d[6:].decode()
			else:
				self.got.append((self.names.get(t, t), d))
	def wait(self, name):
		while True:
			for i, (n, d) in enumerate(self.got):
				if n == name:
					del self.got[:i + 1]
					return d
			self.read()
	def quiet(self): # what the accounts have answered until now
		self.send("accounts:get_hello")
		seen = []
		while True:
			for n, d in self.got:
				if n == "accounts:hello":
					self.got = []
					return seen
				seen.append(n)
			self.got = []
			self.read()
	def result(self): # (error, token, name)
		d, out = self.wait("accounts:login_result")[1:], []
		for i in range(3):
			n = struct.unpack("<Q", d[:8])[0]
			out.append(d[8:8 + n].decode())
			d = d[8 + n:]
		return out
	def invited(self, name, secret, token=""):
		self.send("accounts:invited", {"secret": secret, "name": name, "token": token})
	def login(self, name, password):
		self.send("accounts:login", b"\1\2" + strs(name, password, "", "") + b"\0" +
			strs("", "") + b"\0\0")
def join(name, secret, token="", xff=None):
	c = Raw(xff)
	c.invited(name, secret, token)
	return [c] + c.result()
def entity(name): # the last one made for it
	return re.findall(name + r" is entity (\d+)", text())[-1]

# The new names an hour from an address; another's, and one already in, not
# counted with them
tok = {}
for i in range(10):
	c, err, tok[i], _ = join(f"n{i}", link, xff="203.0.113.7")
	assert not err and tok[i], (i, err)
	c.s.close()
_, err, _, _ = join("n10", link, xff="203.0.113.7")
assert err.startswith("Too many new names"), err
c, err, _, _ = join("m0", link, xff="203.0.113.8")
assert not err, err
c.s.close()
g, err, t, _ = join("n1", link, tok[1], xff="203.0.113.7")
assert not err and not t, (err, t)
print("ok: the 11th new name in an hour from an address refused, another address's taken")

# mod mutes n0. n1, in the game, sends what only others may
mod = Raw()
mod.login("mod", "checkpass12")
assert mod.result()[0] == ""
mod.wait("chat:state") # (in the chat)
mod.send("chat:mute", "n0")
mod.send("voice:admin_mute", {"name": "n0", "mute": True})
until(lambda: {"chat:mute/n0", "voice:mute/n0"} <= keys(), "n0 muted in both")
assert "accounts:seen/n0" in keys()
g.send("accounts:admin", b"\1" + strs("level", "n1", "100") + b"\1")
for op in "get", "new", "end":
	g.send("accounts:invite_link", {"op": op})
g.send("world_menu:create", {"name": "theirs"})
g.send("world_menu:delete", {"name": "world"})
seen = g.quiet()
assert not {"accounts:invite_link", "accounts:users", "accounts:admin_result"} & set(seen), seen
until(lambda: "An admin request (level) by n1 refused: not staff" in text() and
	all(re.search(f"world_menu:{o} from peer \\d+ ignored", text())
	for o in ("create", "delete")), "n1's packets refused in the log")
def ask(op, name=""):
	mod.send("accounts:invite_link", {"op": op, "name": name})
	return json.loads(mod.wait("accounts:invite_link"))
i = ask("get")
assert i["secret"] == link and len(i["guests"]) == 13, i
print("ok: a guest's admin, invite link and world menu packets do nothing")

# New link
i = ask("new")
new = i["secret"]
assert new != link and sorted((x["name"], x["here"]) for x in i["guests"]) == [
	("Cat", True), ("n1", True)], i
# (stats/n/: the day's names, counted and dropped at its end)
until(lambda: not [k for k in keys() if k.endswith("/n0") and ":stats/n/" not in k],
	"nothing of n0 kept")
for k in range(6):
	_, err, _, _ = join("n0", link, tok[0])
	assert err.startswith("This invite link is not valid any more"), err
c = Raw()
for k in range(20):
	c.invited("n0", link)
	err = c.result()[0]
assert err == "Too many failed attempts; reconnect", err
assert text().count("refused: Too many failed attempts") == 0, "each packet logged"
d, err, tok["Dan"], _ = join("Dan", new)
assert not err, err
# mod's login too, and accounts:invited while it waits for its choice
c = Raw()
c.login("mod", "checkpass12")
assert c.result()[0] == "HERE:mod"
c.invited("Fay", new)
assert "accounts:login_result" not in c.quiet()
c.send("accounts:here", "leave")
c.invited("Fay", new)
assert c.result()[0] == ""
c.s.close()
print("ok: New link: those not in forgotten, a mute with them; the old one refused, "
	"the new one and a password login taken at once from the same address")

# Dan back twice at once: one of them is in, and nobody hears of an ended link
until(lambda: "Dan is entity" in text(), "Dan's entity")
first = entity("Dan")
a, b = Raw(), Raw()
a.quiet(), b.quiet()
a.invited("Dan", new, tok["Dan"])
b.invited("Dan", new, tok["Dan"])
errs = sorted([a.result()[0], b.result()[0]])
assert errs[0] == "" and errs[1] in ("", "Dan has joined from another window"), errs
print("ok: a guest back twice at once: " + (errs[1] or "the later one in"))

# Remove
i = ask("remove", "Dan")
until(lambda: f"Guest Dan's entity {first} dropped" in text(), "Dan's entity dropped")
_, err, _, _ = join("Dan", "", tok["Dan"])
assert err.startswith("This invite link is not valid any more"), err
_, err, t, _ = join("Dan", new, tok["Dan"])
assert not err and t and t != tok["Dan"], (err, t)
until(lambda: entity("Dan") != first, "a new entity for the new Dan")
for n in "Dan", "Fay", "n1":
	i = ask("remove", n)
until(lambda: [x["name"] for x in ask("get")["guests"]] == ["Cat"], "Cat alone left")
print("ok: Remove: the same name by the link again is a new guest")
P
python3 -I "$t/raw.py" "$port" "$secret" "$t/srv" "$t/s2.log" 2> "$t/raw.err" ||
	fail "raw.py: $(tail -1 "$t/raw.err") ($t/raw.err, $t/s2.log)"
new=$(stored)
[ -n "$new" ] && [ "$new" != "$secret" ] || fail "no new secret in the store"

# 6
cat > "$t/old.json" <<'J'
[["nav", "${URL}"], ["waitlog", "Login refused: This invite link is not valid any more", 120],
 ["waitlog", "accounts: the login page shown", 10], ["frames", 3], ["shot", "${OUT}/ended.png"]]
J
phone ann "$t/old.json"
was=$(grep -aoP "Ann is entity \K[0-9]+" "$t/s1.log")
cat > "$t/again.json" <<'J'
[["nav", "${URL}"], ["waitlog", "accounts: the invited guest's name asked", 120], ["wait", 800],
 ["tap", "LineEdit", "guest name"], ["frames", 3], ["type", "Ann"], ["frames", 3],
 ["tap", "Button", "Join"], ["waitlog", "Joined as Ann", 20],
 ["waitlog_any", "player physics enabled", 120]]
J
phone ann "$t/again.json" "$at/#invite=$new"
now=$(grep -aoP "Ann is entity \K[0-9]+" "$t/s2.log")
[ -n "$now" ] && [ "$now" != "$was" ] || fail "the new Ann has entity \"$now\", the old one's $was"
cat > "$t/mod.json" <<'J'
[["nav", "${URL}"], ["waitlog", "accounts: the login page shown", 120], ["wait", 1000],
 ["selall"], ["frames", 2], ["type", "mod"], ["frames", 2], ["key", "Tab"], ["frames", 2],
 ["type", "checkpass12"], ["frames", 2], ["key", "Enter"], ["waitlog", "Joined as mod", 20],
 ["waitlog_any", "player physics enabled", 120], ["wait", 500],
 ["tap", "Button", "Later"], ["frames", 3], ["key", "Escape"], ["waitlog", "pause: the menu shown", 10], ["frames", 3],
 ["tap", "Button", "Invite friends..."],
 ["waitlog", "the invite page: a link at http://.*, 2 guests", 10], ["frames", 5],
 ["shot", "${OUT}/window.png"],
 ["tap", "Button", "remove Ann"], ["waitlog", "the invite page: a link at http://.*, 1 guests", 10],
 ["frames", 3], ["tap", "Button", "New link"],
 ["waitlog", "the invite page: a link at http://.*, 1 guests", 10], ["frames", 3],
 ["tap", "Button", "End the link"], ["waitlog", "the invite page: no link, 1 guests", 10],
 ["frames", 3], ["shot", "${OUT}/ended.png"]]
J
phone mod "$t/mod.json" "$at/"
[ -z "$(stored)" ] || fail "the link not ended"
[ "$(grep -ac "mod made an invite link" "$t/s2.log")" = 2 ] || fail "New link did nothing ($t/s2.log)"
grep -aq "Guest Ann's entity $now .*dropped\|Guest Ann's entity $now dropped" "$t/s2.log" ||
	fail "Ann's entity not dropped ($t/s2.log)"
kill -0 $cat && ! grep -aq "Cat's place is given up" "$t/s2.log" ||
	fail "Cat did not stay as the link ended ($t/stay.log)"
kill $cat
wait_for_log "$t/s2.log" "The guest Cat's place is given up" 30 ||
	fail "Cat's name not free once they left ($t/s2.log)"
cat > "$t/eve.cmds" <<C
wait_log 60000 accounts: the invited guest's name asked
frames 3
text Eve
frames 2
keypress Return
wait_log 10000 Login refused: This invite link is not valid any more
quit
C
wrong=WRNGWRNGWRNGWRNGWRNGWRNGWR
client -C "$t/cc" -D "$t/ue" -s "$at/#invite=$wrong" -c @"$t/eve.cmds" > "$t/eve.log" 2>&1 ||
	fail "Eve ($(grep -a "Command seq" "$t/eve.log" | tail -1); $t/eve.log)"
echo "ok: the old link refused in the browser, Ann a new guest by the new one; removed, a new link and the end from the window; a wrong secret refused"

# 7
qr="not read back (no OpenCV to compile against)"
cat > "$t/qr.cpp" <<'P'
#include <opencv2/imgcodecs.hpp>
#include <opencv2/objdetect.hpp>
#include <iostream>
int main(int, char **a){
	std::cout<<cv::QRCodeDetector().detectAndDecode(cv::imread(a[1]))<<"\n";
}
P
if pkg-config --exists opencv4 2>/dev/null && g++ -std=c++17 $(pkg-config --cflags opencv4) \
		"$t/qr.cpp" -o "$t/qr" -lopencv_objdetect -lopencv_imgcodecs -lopencv_core 2> "$t/qr.err"; then
	[ "$("$t/qr" "$t/o_window.png")" = "$link" ] || fail "the QR code of $t/o_window.png is not the link"
	[ "$("$t/qr" "$t/mod/window.png")" = "$at/#invite=$new" ] ||
		fail "the QR code of $t/mod/window.png is not the link"
	qr="read back from both windows"
fi
echo "ok: the QR codes $qr"
found=$(grep -raFl --include='*.log' -e "$secret" -e "$new" -e "$wrong" "$t" | tr '\n' ' ')
[ -z "$found" ] || fail "a secret in a log: $found"
echo "PASS: an invite link from the pause menu: a phone and a native client in with a name alone, no edit rights, back as the same player over a reload and a restart; the link replaced and ended, a guest removed, the limits; QR codes $qr; no secret in a log"
# vim: set noet ts=4 sw=4:
