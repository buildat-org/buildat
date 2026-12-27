#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~8 min (2026-12-27)
# covers: src/impl/packet_stream.cpp src/interface/packet_stream.h src/interface/protocol.h src/client/state.cpp src/client/app.cpp client/core/urho3d/overlay.lua builtin/network/network.cpp builtin/accounts/accounts.cpp builtin/accounts/invite_link.h util/raw_client.py
# [CLIENT_RESUME] A client that lost its connection comes back as the peer
# it was, in Workbench. (The count of packets alone, a stream cut at every
# byte: PacketStream's self_check(), which each server runs.)
#   1. Bare connections (raw.py below): 200 cuts at random places, both
#      ways, over TCP and over a WebSocket, while numbered requests and
#      files go: every answer once and in order, every file whole. Then
#      what is refused, and why the client is told: a proof used twice,
#      changed, or of another's token; a count that cannot be; kicked,
#      banned, the address banned, password reset, account deleted, all
#      while away; over 1 MB waiting; over the time; one not logged in, and
#      one that left, held for nobody; the confirmed password is not
#      confirmed after; a second login while away takes the place unasked;
#      9 of one address; a client with no "resume". A kit/table is told
#      away after BUILDAT_AWAY_S, and back. On a full server the one longest
#      away makes room; one that came back this second is not let back again
#      yet.
#   2. The native client through a proxy that cuts (proxy.py): 200 cuts at
#      random places while 45 edits go and another's 20 chat lines come;
#      then cut off with a key held, and for 10 s with a text half typed;
#      then a connection that says nothing any more; then the refusal of
#      the server started again. One in the launcher, back by itself on a
#      server that said it restarts, comes back after a cut there as well.
#   3. The web client at a phone's size the same way, 60 cuts, the page not
#      loaded again; a cut while it is hidden, and while it is frozen, as
#      Chrome does with one left behind; "Stop waiting".
# Needs web/ from util/build_web.sh for 3, and OLD for 4: without, its last
# line says what was left out, and with ALL=1 (a release's run) it fails.
#   [SEED=<n>] [OLD=<an older Build/, for 4>] [ALL=1] util/client_resume_check.sh
#   4. with OLD: its client with this server and the reverse, as before.
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
if check_pgrep buildat_server >/dev/null || check_pgrep buildat >/dev/null; then
	skip "a buildat server or client is already running"
fi
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
left_out=
if ! command -v "${CHROME:-google-chrome}" > /dev/null || [ ! -f "$here/web/buildat.wasm" ]; then
	left_out="the web client (no Chrome, or no web/ from util/build_web.sh)"
fi
web=${left_out:+no}
[ -n "${OLD:-}" ] || left_out="${left_out:+$left_out, }the older version (no OLD=)"
[ -z "${ALL:-}" ] || [ -z "$left_out" ] || fail "ALL is set, and this leaves out $left_out"
seed=${SEED:-$RANDOM}
echo "seed $seed"
check_tmp client_resume; t=$CHECK_TMP
export BUILDAT_WORKBENCH_PROJECT=world BUILDAT_JOIN_PASSWORD=checkpass12
export BUILDAT_RESUME_GAP_MS=0 # (cuts one after another)
cd "$here/Build"
serve() # <name> [env...] [-- option...]
{
	local n=$1 vars=()
	shift
	while [ $# -gt 0 ] && [ "$1" != -- ]; do
		vars+=("$1")
		shift
	done
	[ $# = 0 ] || shift
	mkdir -p "$t/$n"
	echo "name adm checkpass12" > "$t/$n/first_admin"
	start_server "$t/$n.log" "Listening at" 600 auto env "${vars[@]}" bin/buildat_server \
		-m ../apps/workbench -D "$t/$n" -W ../web -l 3 "$@" ||
		fail "the server did not start ($t/$n.log)"
	CHECK_PIDS+=($SERVER_PID)
}

# 1
cat > "$t/raw.py" <<'P'
import hashlib, hmac, json, random, re, select, socket, struct, sys, time
sys.path.insert(0, sys.argv[1])
from raw_client import Raw, strs, until
port, log, seed, hold = int(sys.argv[2]), sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
rng = random.Random(seed)
def text():
	return open(log, errors="replace").read()
def u64s(*v):
	return struct.pack("<%dQ" % len(v), *v)
def frame(t, d):
	return struct.pack("<HBI", t, 0, len(d)) + d
class Client(Raw): # one that can come back
	def __init__(self, features=("resume",), **kw):
		self.out, self.n, self.stream = [], 0, True # (what of the stream was written)
		super().__init__(port, features=features, **kw)
	def write(self, p):
		if self.stream:
			self.out.append(p)
		super().write(p)
	def join(self, name, answer=""):
		self.login(name, "checkpass12")
		r = self.result()
		assert r[0] == answer, r
		return self
	def held(self): # has the token, and the server knows it
		d = self.wait("network:resume_token")
		self.peer, ms = struct.unpack("<QQ", d[:16])
		self.token = d[16:]
		assert len(self.token) == 32 and ms == hold * 1000, d
		self.send("network:got", u64s(self.packets))
		self.ask(0)
		self.wait("accounts:agent:res")
		return self
	def ask(self, id):
		self.send("accounts:agent:req", {"id": id, "cmd": "list"})
	def cut(self, how="close"):
		s = self.s
		if how == "part": # of the last packet: sent again whole
			self.s = type("", (), {"sendall": staticmethod(
				lambda b: s.sendall(b[:rng.randrange(1, len(b))]))})
			self.ask(-1)
		if how == "reset":
			s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
		s.close()
		return self
	def proof(self, *f, key=None):
		return u64s(*f) + hmac.new(key or self.token, u64s(*f), hashlib.sha256).digest()
	def back(self, data=None): # None, or the server's refusal
		self.n += 1
		self.last = data or self.proof(self.peer, self.n, self.packets, self.bytes)
		old = self.names, self.got, self.packets, self.bytes
		self.names, self.got, self.stream = {0: ""}, [], False
		self.connect(self.ws)
		self.write(frame(2, self.hello("resume", "resuming")) + frame(0,
			struct.pack("<HI", 100, 14) + b"network:resume") + frame(100, self.last))
		try:
			while not self.got or self.got[-1][0] not in ("network:resumed", "network:goodbye"):
				self.read()
			name, d = self.got[-1]
			if name == "network:goodbye":
				return d.decode()
			had, size = struct.unpack("<QQ", d)
			assert had <= len(self.out) and size == sum(map(len, self.out[:had])), (had, size)
			for p in self.out[had:]:
				self.write(p)
		finally:
			self.names, self.got, self.packets, self.bytes = old
			self.stream = True
		self.parse()
	def away(self):
		until(lambda: f"Client {self.peer} from {self.ws or '127.0.0.1'} lost its "
			"connection: its place is held" in text(), f"client {self.peer} away")
		return self
	def gone(self, why):
		r = self.back()
		assert r == "0" + why, (r, why)
def admin(cmd, name, arg="", on=0, ok=""):
	adm.send("accounts:admin", b"\1" + strs(cmd, name, arg) + bytes([on]))
	d = adm.wait("accounts:admin_result")
	assert ok.encode() in d, d
def new(name, **kw):
	admin("add", name, "checkpass12", ok="was added")
	return Client(**kw).join(name).held()
FILES = ["kit/editor.lua", "accounts/accounts.lua", "kit/KitVoxel.glsl"]
def request(c):
	recs = [strs(f) + b"\1" + strs("x" * 20) for f in FILES]
	c.send("core:request_files", b"\1" + u64s(len(FILES)) +
		b"".join(b"\1\0" + bytes([len(b)]) + b for b in recs))
def files(c): # what of them came
	parts, whole = [], []
	for n, d in c.got:
		if n == 1: # a fragment: id, index, count, type, flags
			parts.append(d[11:])
			i, count = struct.unpack("<HH", d[4:8])
			if i == count - 1:
				whole.append(b"".join(parts))
				parts = []
		elif n == "core:file_contents":
			whole.append(d)
	return sorted(whole)

adm = Raw(port)
adm.login("adm", "checkpass12")
assert adm.result()[0] == ""
# The files over a connection with no cut
ref = Raw(port)
ref.got = []
ref.s.settimeout(1)
request(ref)
try:
	while True:
		ref.read()
except TimeoutError:
	pass
want = files(ref)
assert sum(map(len, want)) > 100000, "no files: %s" % [len(w) for w in want]
for name, xff in ("tcp", None), ("ws", "203.0.113.5"):
	c = new(name, xff=xff)
	c.got = []
	request(c)
	asked, peer = 0, c.peer
	for i in range(100):
		for _ in range(rng.randrange(4)):
			asked += 1
			c.ask(asked)
		left = rng.choice((0, rng.randrange(400), rng.randrange(20000)))
		while left > 0 and select.select([c.s], [], [], 0.02)[0]:
			n = min(left, 65536)
			c.read(n)
			left -= n
		c.cut(rng.choice(("part", "reset", "close")))
		r = c.back()
		assert r is None, (i, r)
	c.ask(asked + 1)
	ids = lambda: [json.loads(d)["id"] for n, d in c.got if n == "accounts:agent:res"]
	def whole():
		if asked + 1 not in ids() or len(files(c)) < len(want):
			c.read()
			return False
		return True
	until(whole, f"{name}: the last answer and the files")
	got = [i for i in ids() if i >= 0]
	assert got == list(range(1, asked + 2)), (name, got)
	assert files(c) == want, name + ": the files are not whole"
	assert text().count(f"Client {peer} is back from {xff or '127.0.0.1'}") == 100
	c.s.close()
	print(f"ok: {name}: {asked} answers once and in order and {len(want)} file packets "
		"whole over 100 cuts")

# Refused
late = new("late").cut().away() # (its time is out at the end)
a, b = new("a"), new("b")
def refused(data):
	r = a.back(data)
	assert r == "0", r
a.cut().away()
assert a.back() is None
good = a.last
a.cut().away()
refused(good) # twice
f = (a.peer, a.n + 1, a.packets, a.bytes)
refused(a.proof(*f)[:-1] + bytes([a.proof(*f)[-1] ^ 1]))
refused(u64s(a.peer, a.n + 1, a.packets + 1, a.bytes) + a.proof(*f)[32:])
refused(a.proof(*f, key=b.token))
refused(a.proof(b.peer, *f[1:])) # another's place with one's own token
refused(a.proof(9999, *f[1:]))
for bad in b"", b"x", a.proof(*f) + b"x":
	try:
		assert False, a.back(bad or b"\0" * 63)
	except (AssertionError, OSError) as e:
		assert str(e) == "disconnected" or isinstance(e, OSError), e
a.n += 10
assert a.back() is None, "not back after others' tries"
a.cut().away()
a.packets += 1000 # (what was never sent)
a.gone("")
b.packets -= 1 # (not away: its old connection is let go; a wrong count)
b.gone("")
print("ok: a proof is good once, for its own peer and counts")
names = "kick", "ban", "reset", "gone", "gone2"
c = {n: new(n).cut().away() for n in names}
admin("kick", "kick", ok="was kicked")
admin("ban", "ban", ok="was banned")
admin("password", "reset", "checkpass13", ok="was reset")
admin("delete", "gone", ok="was deleted")
c["kick"].gone("kicked by adm")
c["ban"].gone("banned by adm")
c["reset"].gone("the password was reset by adm")
c["gone"].gone("the account was deleted by adm")
c["kick"].gone("kicked by adm") # (again: told, no more)
# An address banned while another of it is away, one that only comes there
admin("setting", "open_registration", on=1)
x, y, z = [new(n, xff=f"203.0.113.{i}") for n, i in (("x", 8), ("y", 8), ("z", 9))]
y.cut().away()
z.cut().away()
admin("ban", "x", ok="was banned")
y.gone("This address is banned from this server")
z.ws = "203.0.113.8"
z.gone("This address is banned from this server")
admin("setting", "open_registration", on=0)
print("ok: kicked, banned, by the address too, the password reset and the account "
	"deleted while away: refused and told")
# A login takes the place of one away, unasked
c["gone2"].s.close()
d = Client().join("gone2")
c["gone2"].gone("Logged in from another client")
# The password said on the old connection does not count on the new one
d = new("conf")
d.confirm("checkpass12")
d.ask(1)
d.wait("accounts:agent:res")
d.cut().away()
assert d.back() is None
d.send("accounts:agent:req", {"id": 2, "cmd": "make", "scope": "builder", "label": "x"})
r = json.loads(d.wait("accounts:agent:res"))
assert not r["ok"] and "asks for your password again" in r["error"], r
print("ok: a login takes the place of one away; a password said before the cut is not "
	"counted after")
# Away to a kit/table after a while, and back at it
def edit(**k):
	adm.send("kit:edit", k)
def table(line):
	until(lambda: re.search(rf"kit/table \d+: {line}", text()), "the table's " + line)
s = new("s")
for op in {"op": "mode", "on": True}, {"op": "stop"}, {"op": "place", "type": "kit/table",
		"pos": [0, 1, 4], "params": {"max_seats": 8}}, \
		{"op": "play"}:
	edit(**op)
until(lambda: "placed kit/table" in text(), "the table")
edit(op="try", id=int(re.search(r"placed kit/table (\d+)", text())[1]), input="start", **{"as": "adm"})
edit(op="mode", on=False)
table("began")
s.cut().away()
table("away s")
assert s.back() is None
table("back s")
print("ok: away at a kit/table, and back")
# Held for nobody
def drops(c, peer=None):
	n = text().count("lost its connection: its place")
	c.s.close()
	Raw(port) # (that end handled by the time this one is served)
	assert text().count("lost its connection: its place") == n
drops(Raw(port))
drops(Client())
admin("add", "old", "checkpass12")
e = Client(features=()).join("old")
assert "network:resume_token" not in e.quiet()
drops(e)
e = new("left")
e.send("network:leaving")
drops(e)
for i in range(20): # (one with much unread, whose connection ends in a reset)
	e = new(f"unread{i}")
	request(e)
	e.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1) # (as the client does)
	e.send("network:leaving")
	drops(e)
e = new("page", xff="203.0.113.10")
e.s.sendall(b"\x88\x82\0\0\0\0\x03\xe9") # 1001: a page frozen, as one that went
e.cut().away()
assert e.back() is None
e = new("parts")
e.ask(0)
for i in range(20): # (a packet of 100 parts, half come)
	e.packet(1, struct.pack("<IHHHB", 1, i, 100, e.ids["accounts:agent:req"], 0) +
		b"x" * 65536)
e.cut()
until(lambda: f"Client {e.peer} from 127.0.0.1 lost its connection; not kept" in text(),
	"over 1 MB half come")
e = new("much")
for i in range(80):
	e.ask("x" * 60000) # (an answer has its request's id)
e.cut()
until(lambda: f"Client {e.peer} from 127.0.0.1 lost its connection; not kept" in text() or
	f"Client {e.peer} from 127.0.0.1 did not come back before too much" in text(), "over 1 MB")
e.gone("")
many = [new(f"m{i}", xff="203.0.113.11") for i in range(9)]
for m in many[:8]:
	m.cut().away()
many[8].cut()
until(lambda: f"Client {many[8].peer} from 203.0.113.11 lost its connection; not kept" in
	text(), "the ninth of an address")
assert many[0].back() is None
print("ok: nothing held for one not logged in, one with no \"resume\", one that left, "
	"over 1 MB, the ninth of an address")
until(lambda: f"Client {late.peer} from 127.0.0.1 did not come back in time" in text(),
	"late's time out", hold + 20)
late.gone("")
assert not [l for l in text().splitlines() if late.token.hex() in l]
print("ok: not after its time")
P
hold=${HOLD:-40}
serve raw BUILDAT_RESUME_HOLD_S=$hold BUILDAT_AWAY_S=1
python3 -I "$t/raw.py" "$here/util" "$SERVER_PORT" "$t/raw.log" "$seed" "$hold" 2> "$t/raw.err" ||
	fail "bare connections: $(tail -1 "$t/raw.err") ($t/raw.err, $t/raw.log)"
kill -INT $SERVER_PID; wait $SERVER_PID 2>/dev/null

# A full server, of three, and the second between two returns
sed '/^adm = Raw/,$d' "$t/raw.py" > "$t/full.py"
cat >> "$t/full.py" <<'P'
adm = Raw(port)
adm.login("adm", "checkpass12")
assert adm.result()[0] == ""
a, b = new("a"), new("b")
for n in "c", "d":
	admin("add", n, "checkpass12", ok="was added")
full = "The server is full (3 players)"
Client().join("c", full)
b.cut().away()
b2 = Client().join("b").held() # (one's own place)
b.gone("Logged in from another client")
a.cut().away()
Client().join("c", full)
c = Client()
def let():
	c.login("c", "checkpass12")
	r = c.result()[0]
	assert r in ("", full), r
	return not r
until(let, "room for c")
a.gone("The server is full, and another player took your place while you were away")
Client().join("d", full)
b2.cut().away()
assert b2.back() is None
b2.cut().away()
try:
	assert False, b2.back()
except (AssertionError, OSError) as e:
	assert str(e) == "disconnected" or isinstance(e, OSError), e
time.sleep(1)
assert b2.back() is None
print("ok: full: the one longest away makes room, one's own place is one's own; back once a "
	"second")
P
serve full BUILDAT_AWAY_S=3 BUILDAT_RESUME_GAP_MS= -- --max-players 3
python3 -I "$t/full.py" "$here/util" "$SERVER_PORT" "$t/full.log" "$seed" 300 2> "$t/full.err" ||
	fail "a full server: $(tail -1 "$t/full.err") ($t/full.err, $t/full.log)"
kill -INT $SERVER_PID; wait $SERVER_PID 2>/dev/null

# 2, 3
cat > "$t/proxy.py" <<'P'
# On its standard input: "auto <cuts> <most bytes>": so many cuts, each after
# a random number of bytes, both ways counted; "down": cut, and the next
# connections refused, until "up"; "shut": that without the cut; "mute": what is connected says nothing
# more and is not closed; "to <port>"
import asyncio, random, socket, struct, sys
listen, to, seed = map(int, sys.argv[1:4])
rng = random.Random(seed)
auto, most, left, cuts = 0, 1, None, 0
conns, muted = set(), set()
def say(*a):
	print(*a, flush=True)
def arm():
	global left
	left = rng.randrange(1, most) if auto else None
def cut():
	for c in conns - muted:
		for w in c:
			if rng.random() < .5:
				w.get_extra_info("socket").setsockopt(socket.SOL_SOCKET,
					socket.SO_LINGER, struct.pack("ii", 1, 0))
				w.transport.abort()
			else:
				w.close()
	conns.clear()
async def pump(r, w, c):
	global left, auto, cuts
	try:
		while True:
			d = await r.read(rng.choice((1500, 65536)))
			while c in muted:
				await asyncio.sleep(1)
			if not d or c not in conns:
				break
			if left is not None and left <= len(d):
				w.write(d[:left])
				auto -= 1
				cuts += 1
				arm()
				cut()
				if not auto:
					say("done", cuts)
				return
			if left is not None:
				left -= len(d)
			w.write(d)
			await w.drain()
	except OSError:
		pass
	if c in conns:
		conns.discard(c)
		for x in c:
			x.close()
async def client(r, w):
	try:
		r2, w2 = await asyncio.open_connection("127.0.0.1", to)
	except OSError:
		return w.transport.abort()
	c = w, w2
	conns.add(c)
	await asyncio.gather(pump(r, w2, c), pump(r2, w, c))
async def main():
	global auto, most, to
	serve = lambda: asyncio.start_server(client, "127.0.0.1", listen)
	srv = await serve()
	lines = asyncio.StreamReader()
	await asyncio.get_running_loop().connect_read_pipe(
		lambda: asyncio.StreamReaderProtocol(lines), sys.stdin)
	say("ready")
	while l := (await lines.readline()).decode().split():
		if l[0] == "auto":
			auto, most = int(l[1]), int(l[2])
			arm()
		elif l[0] == "to":
			to = int(l[1])
		elif l[0] == "mute":
			muted.update(conns)
		elif l[0] == "up":
			srv = await serve()
		else:
			srv.close()
			if l[0] == "down":
				cut()
		say("did", *l)
asyncio.run(main())
P
proxy() # a new one to $SERVER_PORT: $PROXY_PORT, told by tell()
{
	PROXY_PORT=$((SERVER_PORT + 300 + RANDOM % 200))
	port_taken $PROXY_PORT && fail "port $PROXY_PORT is taken"
	rm -f "$t/proxy.in"
	mkfifo "$t/proxy.in"
	python3 -I "$t/proxy.py" $PROXY_PORT $SERVER_PORT $seed < "$t/proxy.in" \
		> "$t/proxy.log" 2>&1 &
	CHECK_PIDS+=($!)
	exec 8> "$t/proxy.in"
	await "$t/proxy.log" 10 "^ready"
}
tell()
{
	local n
	n=$(grep -c "^did" "$t/proxy.log")
	echo "$*" >&8
	for _ in $(seq 50); do
		[ "$(grep -c "^did" "$t/proxy.log")" = "$n" ] || return 0
		sleep 0.1
	done
	fail "the proxy did not take $*"
}
await() # <log> <seconds> <regex> [times]
{
	for _ in $(seq $(($2 * 5))); do
		[ "$(grep -acE "$3" "$1")" -lt "${4:-1}" ] || return 0
		sleep 0.2
	done
	fail "no \"$3\"${4:+ $4 times} in $1 in $2 s"
}
client() # <log name> <cmds file> [<Build>]: its pid in $cpid
{
	( cd "${3:-.}" && BUILDAT_JOIN_NAME=adm run_client 90 "$t/$1.log" timeout 400 \
		bin/buildat -C "$t/client_cache" -D "$t/cu_$1" \
		-s localhost:$PROXY_PORT -w 800x600 -l 3 -c @"$2" ) &
	cpid=$!
	CHECK_PIDS+=($cpid)
}
left() # <log name>: its client is told that the connection is gone, and ends
{
	await "$t/$1.log" 60 "leave: Left the server"
	wait $cpid
}
mkdir -p "$t/nat/apps/workbench/check_types"
cat > "$t/nat/apps/workbench/check_types/hold.lua" <<'L'
return {
	version = 1,
	no_position = true,
	actions = {{name = "hold", key = "H", label = "Hold"}},
	on_action = function(c, name, phase, value, by)
		if phase ~= "held" then
			c:log("the key is", phase)
		end
	end,
}
L
in_game='wait_log_any 60000 Joined as adm
wait_log_any 30000 server window: the page ntfy
frames 3
click Button "Don'"'"'t add"
wait_log_any 60000 player physics enabled
wait_log_any 10000 kit editor: edit rights: yes
keypress F6
wait_log 10000 kit editor: state: 1 entities, 0 to undo'
{
	echo "$in_game"
	cat <<'C'
event kit_edit {"op": "stop"}
wait_log 10000 kit editor: the server is Ended (by adm)
event resume_edits
C
	echo 'event kit_edit {"op": "place", "type": "workbench/hold", "pos": [0, 1, -4]}'
	echo 'event kit_edit {"op": "place", "type": "kit/ui_chat", "pos": [0, 1, -5], "params": {"anchor": "top", "y": 10}}'
	for i in $(seq 43); do
		echo "event kit_edit {\"op\": \"place\", \"type\": \"kit/spawner\", \"pos\": [$i, 1, -4]}"
		echo "frames 3"
	done
	cat <<'C'
wait_log_any 240000 46 entities, 45 to undo
event resume_edited
wait_log 60000 chat: <pal> end
event kit_edit {"op": "undo"}
wait_log 10000 45 entities, 44 to undo
event kit_edit {"op": "play"}
wait_log 10000 kit editor: the server is Running (by adm)
keypress F6
frames 10
keydown H
wait_log 60000 Back on the server
keyup H
click LineEdit "kit chat 4"
frames 3
text half_a_
event resume_typed
wait_log 60000 Back on the server
text line
keypress Return
wait_log 10000 chat: <adm> half_a_line
event resume_quiet
wait_log 60000 Back on the server
sync 5000
expect_error Disconnected from server
event resume_end
wait_log 60000 leave: Left the server
C
} > "$t/native.cmds"
serve nat BUILDAT_WORKBENCH_TYPES="$t/nat/apps/workbench/check_types"
proxy
# The numbered lines of another who is there, on a connection of its own
cat > "$t/pal.py" <<'P'
import sys, time
sys.path.insert(0, sys.argv[1])
from raw_client import Raw, strs
def join(name):
	c = Raw(int(sys.argv[2]))
	c.login(name, "checkpass12")
	assert c.result()[0] == ""
	return c
a = join("adm") if sys.argv[3] == "add" else None
if a:
	a.send("accounts:admin", b"\1" + strs("add", "pal", "checkpass12") + b"\0")
	a.send("accounts:admin", b"\1" + strs("setting", "open_registration", "") + b"\1")
	a.quiet()
	a.send("network:leaving")
	sys.exit()
c = join("pal")
c.wait("chat:state")
for i in range(1, 21): # (the chat takes one a second)
	c.send("chat:say", f"n {i}")
	time.sleep(1)
for l in sys.stdin:
	c.send("chat:say", l.strip())
	c.quiet()
P
pal(){ python3 -I "$t/pal.py" "$here/util" $SERVER_PORT "$1" 2> "$t/pal.err"; }
pal add || fail "pal: $(tail -1 "$t/pal.err")"
series() # <log>: pal's 20 lines, each once and in order
{
	grep -aoP 'chat: <pal> n \K[0-9]+' "$1" | cmp -s - <(seq 20) ||
		fail "pal's lines are not 1 to 20 in $1"
}
same_peer() # <server log> <times> [from line]: the one peer back so many times at least
{
	local n
	n=$(tail -n +${3:-1} "$1" | grep -aoP 'Client \K[0-9]+(?= is back from)' | sort | uniq -c)
	[ "$(echo "$n" | wc -l)" = 1 ] && [ "$(echo $n | cut -d' ' -f1)" -ge "$2" ] ||
		fail "back: not one client $2 times: $n ($1)"
}
client native "$t/native.cmds"
await "$t/native.log" 120 "command: event resume_edits"
tell auto 200 3000
mkfifo "$t/pal.in"
pal say < "$t/pal.in" &
CHECK_PIDS+=($!)
exec 9> "$t/pal.in"
# (what waits goes on some kB a connection: whole at the last cut at the latest)
await "$t/proxy.log" 180 "^done"
await "$t/native.log" 60 "command: event resume_edited"
echo end >&9
await "$t/nat.log" 60 "the key is pressed"
tell down
await "$t/nat.log" 10 "the key is released"
tell up
await "$t/native.log" 60 "command: event resume_typed"
n=$(grep -ac "offering to stop waiting" "$t/native.log")
tell down
await "$t/native.log" 20 "offering to stop waiting" $((n + 1))
tell up
await "$t/native.log" 60 "command: event resume_quiet"
tell mute
await "$t/native.log" 30 "The connection is lost \((no answer|nothing from the server)"
await "$t/native.log" 60 "command: event resume_end"
series "$t/native.log"
# (some of the 200 cut a new connection before its answer)
same_peer "$t/nat.log" 120
tell down
kill -9 $SERVER_PID
wait $SERVER_PID 2>/dev/null
serve nat BUILDAT_WORKBENCH_TYPES="$t/nat/apps/workbench/check_types"
tell to $SERVER_PORT
tell up
left native
grep -aq "The server does not take this client back" "$t/native.log" ||
	fail "the new server's refusal not told ($t/native.log)"
echo "ok: native: 45 edits and 20 lines whole over 200 cuts, a held key let go and a" \
	"half typed line kept over 10 s, a connection that went quiet left, a restarted" \
	"server's refusal"
# From the launcher, back by itself on a server that restarts, and cut there
{
	cat <<'C'
wait_log_any 30000 Join by address: shown
click LineEdit "localhost:29500"
delay 300
keypress End
keypress Backspace
keypress Backspace
keypress Backspace
keypress Backspace
keypress Backspace
C
	echo "text $PROXY_PORT"
	cat <<'C'
delay 300
click Button "Join"
wait_log_any 60000 player physics enabled
expect_error Disconnected from server: The server is restarting
event resume_joined
wait_log 120000 reconnect: joined
wait_log 60000 player physics enabled
sync 5000
event resume_rejoined
wait_log 30000 Back on the server
quit
C
} > "$t/rejoin.cmds"
( BUILDAT_JOIN_NAME=adm run_client 90 "$t/rejoin.log" timeout 400 bin/buildat \
	-C "$t/client_cache" -D "$t/cu_rejoin" -o launch_ui=launch_menu \
	-a extension/launch_menu/connect -w 800x600 -l 3 -c @"$t/rejoin.cmds" ) &
cpid=$!
CHECK_PIDS+=($cpid)
await "$t/rejoin.log" 120 "command: event resume_joined"
tell shut # (else it finds the proxy, and nothing behind)
touch "$t/nat/apps/workbench/shutdown_reason"
kill -INT $SERVER_PID
wait $SERVER_PID 2>/dev/null
serve nat BUILDAT_WORKBENCH_TYPES="$t/nat/apps/workbench/check_types"
tell to $SERVER_PORT
tell up
await "$t/rejoin.log" 120 "command: event resume_rejoined"
tell down
tell up
wait $cpid || fail "not back after a rejoin ($t/rejoin.log)"
echo "ok: native: back after a cut on a server it rejoined"

# 3
if [ -z "$web" ]; then
cat > "$t/web.json" <<J
[
 ["nav", "\${URL}"],
$(web_login_steps webbo)
 ["waitlog_any", "player physics enabled", 60], ["frames", 10],
 ["eval", "window.same_page = true, 'cut it'"],
 ["waitlog", "chat: <pal> end", 200],
 ["tap", "LineEdit", "kit chat 4"], ["frames", 5], ["type", "half_a_"], ["frames", 2],
 ["eval", "'down'"],
 ["waitlog", "The connection is lost", 20], ["wait", 500],
 ["shot", "\${OUT}/away.png"],
 ["waitlog", "offering to stop waiting", 30], ["wait", 500],
 ["shot", "\${OUT}/away_stop.png"],
 ["eval", "'up'"],
 ["waitlog", "Back on the server", 20], ["frames", 5],
 ["shot", "\${OUT}/back.png"],
 ["type", "line"], ["frames", 2], ["key", "Enter"],
 ["waitlog", "chat: <webbo> half_a_line", 20],
 ["behind"],
 ["eval", "'hidden'"],
 ["wait", 1000],
 ["front"],
 ["waitlog", "Back on the server", 20],
 ["behind"],
 ["lifecycle", "frozen"],
 ["wait", 3000],
 ["lifecycle", "active"],
 ["front"],
 ["waitlog", "Back on the server", 20],
 ["sync", 5000],
 ["eval", "'same page: ' + window.same_page"],
 ["eval", "'down for good'"],
 ["waitlog", "offering to stop waiting", 30], ["wait", 500],
 ["tap", ${STOP_AT:-195, 474}],
 ["until", "document.getElementById('status').innerText.includes('Disconnected')", 10],
 ["shot", "\${OUT}/stopped.png"]
]
J
said() # <eval's text>
{
	await "$t/drive.txt" 200 "^eval: \"$1\""
}
from=$(($(wc -l < "$t/nat.log") + 1))
WEB_DRIVE_URL=http://127.0.0.1:$PROXY_PORT/ WEB_DRIVE_VIEWPORT=390x844@3 TOUCH=1 \
	timeout 500 "$here/util/web_drive.sh" chrome workbench "$t/web.json" \
	"$t/web" > "$t/drive.txt" 2>&1 &
drive=$!
CHECK_PIDS+=($drive)
said "cut it"
n=$(grep -c "^done" "$t/proxy.log")
tell auto 60 3000 # (little is said there: some 2 s each)
exec 9>&-
mkfifo "$t/pal2.in"
pal say < "$t/pal2.in" &
CHECK_PIDS+=($!)
exec 9> "$t/pal2.in"
await "$t/proxy.log" 200 "^done" $((n + 1))
echo end >&9
said down
tell down
said up
tell up
said hidden
tell down
tell up
# (Chrome 145 leaves a frozen page's connection open; a later one closes it)
await "$t/drive.txt" 200 "^lifecycle: frozen"
tell down
tell up
said "down for good"
tell down
wait $drive || fail "the drive: $(tail -3 "$t/drive.txt") ($t/web, $t/nat.log)"
grep -q '^eval: "same page: true"' "$t/drive.txt" || fail "the page was loaded again"
series "$t/web/page.log"
same_peer "$t/nat.log" 30 $from
echo "ok: web: 20 lines whole over 60 cuts on the same page, a half typed line kept, a cut" \
	"while hidden, frozen, Stop waiting"
tell up
fi

# 4
if [ -n "${OLD:-}" ]; then
	old=$(cd "$OLD" && pwd)
	printf '%s\n' "wait_log_any 60000 Joined as adm" "wait_log_any 60000 player physics enabled" \
		"expect_error Disconnected from server" "event resume_old" \
		"wait_log 60000 leave: Left the server" > "$t/old.cmds"
	client old_client "$t/old.cmds" "$old"
	await "$t/old_client.log" 120 "command: event resume_old"
	n=$(grep -ac "its place is held" "$t/nat.log")
	tell down
	left old_client
	[ "$(grep -ac "its place is held" "$t/nat.log")" = "$n" ] || fail "an old client's place held"
	tell up
	cd "$old"
	serve old
	cd "$here/Build"
	proxy
	client old_server "$t/old.cmds"
	await "$t/old_server.log" 120 "command: event resume_old"
	tell down
	left old_server
	grep -aq "trying another" "$t/old_server.log" && fail "it tried to come back to an old server"
	echo "ok: an older client, and an older server: a lost connection is one"
fi
echo "PASS: a client that lost its connection comes back as the peer it was, nothing lost or twice; refused where it should be (seed $seed)${left_out:+. LEFT OUT: $left_out}"
# vim: set noet ts=4 sw=4:
