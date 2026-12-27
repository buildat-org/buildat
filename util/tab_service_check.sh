#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# ci
# cost: 45s (2026-12-27)
# covers: apps/tab_service/** builtin/network/network.cpp
# [TAB_HOST] apps/tab_service, the introduction service of games in a tab
# (doc/tab_service.txt), with made-up hosts and guests over WebSockets on
# loopback, each with an address of its own by X-Forwarded-For. The
# service's time is run faster where something is to run out.
#   1. An introduction from the registration to "done"; the game's id, the
#      relay's credentials and the tags of the guests' networks.
#   2. Every error by its code, and whether it closes; broken, huge and
#      endless messages.
#   3. The caps of an address, of a game and in all.
#   4. A host that is away, asleep, replaced or lost is the same game when
#      it is back, and gets the knocks that came meanwhile; a guest is told
#      the same of a game that never was.
#   5. 450 silent connections beside an honest pair; a host that reads
#      nothing.
#   6. The relay's switch, caps and reports (none for a while: no relay), the operator's paths, what is
#      logged and kept.
#   7. The service restarted, once with a broken relay.json; and an
#      X-Forwarded-For nobody trusts.
#   8. apps/play's raw WebSocket, which has no limit of its own: a long
#      message that comes a byte at a time costs no more than a short one.
#   util/tab_service_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
check_build
check_tmp tab_service; t=$CHECK_TMP
_CHECK_SERVER_LOGS+=("$t/1.log" "$t/2.log" "$t/3.log" "$t/play.log")
cat > "$t/run.py" <<'P'
import base64, collections, glob, hashlib, hmac, json, os, queue, re, resource
import socket, struct, subprocess, sys, threading, time, urllib.error, urllib.request
here, t = sys.argv[1:3]
sys.path.insert(0, here + "/util")
from raw_client import until
resource.setrlimit(resource.RLIMIT_NOFILE, (4096, resource.getrlimit(resource.RLIMIT_NOFILE)[1]))
user = t + "/user"
data = user + "/apps/tab_service"
os.makedirs(data)
ORIGIN = "https://play.test"
SECRET, STATS, RELAY = "relay-secret-of-the-check", "stats-key-of-the-check", "relay-key-of-the-check"
base = dict(origins=[ORIGIN], stats_key=STATS, relay_key=RELAY, relay_secret=SECRET,
	relay_urls=["stun:relay.test:443", "turn:relay.test:443?transport=udp"],
	abuse_contact="<abuse@play.test>", relay_offers_per_address_hour=1000)

class Service:
	n, offset, port = 0, 0, 0
	def start(self, *args):
		self.n += 1
		self.log = f"{t}/{self.n}.log"
		with socket.create_server(("127.0.0.1", 0)) as s:
			self.port = s.getsockname()[1]
		self.clock(1)
		self.p = subprocess.Popen([here + "/Build/bin/buildat_server", "-m", here + "/apps/tab_service",
			"-A", "127.0.0.1", "-P", str(self.port), "-D", user, "-l", "3", "--sim-clock",
			"--sim-rate", "1", "-W", t + "/no_page", *args], stdout=open(self.log, "w"), stderr=subprocess.STDOUT, cwd=here)
		until(lambda: self.up(), "the service up", 180)
	def up(self):
		assert self.p.poll() is None, "the server exited: " + self.log
		try:
			return get("/v1/health")[0] == 200
		except OSError:
			pass
	def stop(self):
		self.p.terminate()
		self.p.wait(20)
	def text(self):
		return open(self.log, errors="replace").read()
	def clock(self, rate):
		with open(user + "/sim_clock", "w") as f:
			f.write(f"{self.offset} {rate}\n")
	# The calendar ahead: the rates' windows are over
	def later(self, secs=3700):
		self.offset += secs
		self.clock(1)
		time.sleep(0.15) # it is read each tick
	# f() waits for something that takes long
	def fast(self, f, rate=30):
		self.clock(rate)
		try:
			return f()
		finally:
			self.clock(1)
	def settings(self, **kv):
		n = self.text().count("Settings: ")
		with open(data + "/settings.json.new", "w") as f:
			json.dump({**base, **kv}, f)
		os.replace(data + "/settings.json.new", data + "/settings.json")
		self.fast(lambda: until(lambda: self.text().count("Settings: ") > n, "the settings read"))
sv = Service()

def get(path, key=None, body=None, xff=None):
	r = urllib.request.Request(f"http://127.0.0.1:{sv.port}{path}", body and json.dumps(body).encode())
	if key:
		r.add_header("Authorization", "Bearer " + key)
	try:
		with urllib.request.urlopen(r, timeout=10) as a:
			return a.status, a.read().decode()
	except urllib.error.HTTPError as e:
		return e.code, e.read().decode()
def stats():
	return json.loads(get("/v1/stats", STATS)[1])

def frame(op, d, fin=True):
	n = len(d)
	return bytes([op | (128 if fin else 0)]) + (bytes([128 | n]) if n < 126 else b"\xfe" +
		struct.pack(">H", n) if n < 65536 else b"\xff" + struct.pack(">Q", n)) + b"\0\0\0\0" + d
def bare(ip, path="/v1/tab", origin=ORIGIN, small=False, port=0, page="x"): # the socket and the answer's status
	s = socket.socket()
	if small:
		s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
	s.settimeout(20)
	s.connect(("127.0.0.1", port or sv.port))
	s.sendall((f"GET {path} HTTP/1.1\r\nHost: {page}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
		"Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
		f"X-Forwarded-For: {ip}\r\n" + (f"Origin: {origin}\r\n" if origin else "") + "\r\n").encode())
	b = b""
	while b"\r\n\r\n" not in b:
		b += s.recv(1) or b"\r\n\r\n"
	return s, int(b.split()[1])

class Ws: # a page's connection: a thread reads, and answers pings while awake
	def __init__(self, ip, **kv):
		self.ip, self.awake, self.q = ip, True, queue.Queue()
		self.reads = threading.Event()
		self.reads.set()
		self.s, self.status = bare(ip, **kv)
		if self.status == 101:
			self.s.settimeout(None)
			threading.Thread(target=self.run, daemon=True).start()
	def run(self):
		f = self.s.makefile("rb")
		try:
			while True:
				self.reads.wait()
				h = f.read(2)
				n = h[1]
				if n == 126:
					n = struct.unpack(">H", f.read(2))[0]
				d = f.read(n)
				if h[0] & 15 == 8:
					break
				m = json.loads(d)
				if m["op"] != "ping":
					self.q.put(m)
				elif self.awake:
					self.send({"op": "pong"})
			self.q.put({"op": "closed", "why": d[2:].decode()})
		except (IndexError, OSError):
			self.q.put({"op": "closed", "why": ""})
	def raw(self, b):
		self.s.sendall(b)
	def send(self, m):
		self.raw(frame(1, m if isinstance(m, bytes) else json.dumps(m).encode()))
	def next(self, secs=10):
		return self.q.get(timeout=secs)
	def want(self, op, **kv):
		try:
			m = self.next()
		except queue.Empty:
			m = "nothing"
		assert m != "nothing" and m["op"] == op and all(m.get(k) == v for k, v in kv.items()), \
			f"{self.ip} got {m}, not {op} {kv}"
		return m
	def error(self, code, closes=False, **kv):
		m = self.want("error", code=code, **kv)
		assert m["text"] and m["text"] != code
		if closes:
			self.want("closed", why=code)
		return m
	def none(self): # nothing came before the answer to this
		self.send(b"{}")
		self.error("bad_message", True)
	def close(self):
		try:
			self.s.shutdown(socket.SHUT_RDWR)
		except OSError:
			pass
		self.s.close()

def token():
	return base64.urlsafe_b64encode(os.urandom(32)).decode().rstrip("=")
def game_of(tok):
	return base64.b32encode(hashlib.sha256(b"buildat-tab-game\0" + tok.encode()).digest())[:26].decode()
def host(ip, tok):
	h = Ws(ip)
	h.send({"op": "host", "v": 1, "token": tok, "build": "0.8"})
	return h
def hosting(ip, tok, **kv):
	h = host(ip, tok)
	h.game = h.want("hosting", game=game_of(tok), **kv)["game"]
	return h
box = lambda n=100: base64.urlsafe_b64encode(os.urandom(n)).decode().rstrip("=")
boxes = [] # none of them is ever in a file
def join(ip, game, g=None):
	g = g or Ws(ip)
	g.box = box()
	boxes.append(g.box)
	g.send({"op": "join", "v": 1, "game": game, "box": g.box})
	return g
ips = (f"198.18.{i >> 8}.{i & 255}" for i in range(1, 60000)) # a new one each time
new = lambda: next(ips)

def introduce(h, g, k=None):
	k = k or h.want("knock", box=g.box)
	a = box()
	h.send({"op": "accept", "conn": k["conn"], "box": a})
	ice, acc = h.want("ice", conn=k["conn"]), g.want("accepted", conn=k["conn"], box=a)
	for x, y in (h, g), (g, h):
		b = box(3000)
		boxes.append(b)
		x.send({"op": "signal", "conn": k["conn"], "box": b})
		y.want("signal", conn=k["conn"], box=b)
	return k, ice, acc
def finish(h, g, k):
	n = stats()["today"].get("joined", 0)
	h.send({"op": "done", "conn": k["conn"]})
	until(lambda: stats()["today"].get("joined", 0) == n + 1, "the join counted")
	g.close()
def step(what):
	print(f"{time.time() - began:5.1f} s  {what}", flush=True)
began = time.time()

sv.start()
step("no settings: no page is let in, nor anybody to the counts")
Ws(new()).want("closed", why="origin")
Ws(new(), origin=None).none()
assert get("/v1/stats", "")[0] == get("/v1/stats", STATS)[0] == 403
assert get("/v1/relay/usage", "", {"use": []})[0] == 403
assert json.loads(get("/v1/health")[1]) == {"ok": True, "relay": "none"}
sv.settings()
for o in "https://play.test.evil.test", "http://play.test", "null":
	Ws(new(), origin=o).want("closed", why="origin")
Ws(new(), path="/v1/agent/x").want("closed", why="not here")
Ws(new(), path="/").want("closed", why="not here")

step("1. an introduction")
tok = token()
h = hosting("192.0.2.1", tok, relay=True)
g = join("198.51.100.7", h.game)
k, ice, acc = introduce(h, g)
for v, side in (ice, "h"), (acc, "g"):
	stun, turn = v["servers"]
	assert stun == {"urls": ["stun:relay.test:443"]} and turn["urls"] == base["relay_urls"][1:]
	until_s, who = turn["username"].split(":")
	assert who == f"{h.game}.{side}.{k['conn']}" and int(until_s) == v["until"]
	assert abs(v["until"] - time.time() - 6 * 3600) < 20
	assert turn["credential"] == base64.b64encode(hmac.new(SECRET.encode(),
		turn["username"].encode(), "sha1").digest()).decode()
credential = acc["servers"][1]["credential"]
finish(h, g, k)
def tag(ip, h):
	g = join(ip, h.game)
	f = h.want("knock", box=g.box)["from"]
	assert re.fullmatch("[A-Z2-7]{16}", f) and ip not in f
	g.close()
	return f
other = hosting("192.0.2.1", token())
assert k["from"] == tag("198.51.100.7", h) != tag("198.51.100.8", h)
assert tag("2001:db8:1:2::1", h) == tag("2001:db8:1:2:ffff::9", h) != tag("2001:db8:1:3::1", h)
assert k["from"] != tag("198.51.100.7", other)
# What a client puts into the header itself stands before the proxy's
assert k["from"] == tag("203.0.113.9, 198.51.100.7", h)
other.close()

step("2. errors")
ok = {"op": "join", "v": 1, "game": h.game, "box": "abc"}
for m in (b"", b"{", b"[]", b"3", b'"join"', b"\xff\xfe", b"[" * 15000, b'{"a":' * 3000, b"{}",
		b'{"op":"join"}', json.dumps(ok).encode() + b"\0x", {**ok, "v": "1"}, {**ok, "v": None},
		{**ok, "game": h.game.lower()}, {**ok, "game": h.game + "A"}, {**ok, "game": 5}, {**ok, "box": ""},
		{**ok, "box": "a b"}, {**ok, "box": "a" * 513}, {**ok, "op": "agent"}, {"op": "agent_answer"},
		{"op": "accept", "conn": "A" * 16, "box": "abc"}, {"op": "done", "conn": "A" * 16},
		{"op": "signal", "conn": "A" * 16, "box": "abc"}, {"op": "unhost"}):
	w = Ws(new())
	w.send(m)
	w.error("bad_message", True)
for m in {**ok, "v": 2}, {"op": "host", "v": 0, "token": tok}:
	w = Ws(new())
	w.send(m)
	w.error("old_version", True)
for x in "", tok[1:], tok + "A", tok[1:] + "=", 7:
	host(new(), x).error("bad_token", True)
# Too long, in one, in many, and announced only: closed without a word
part = b"a" * 9000
for b in (frame(1, b" " * 17000), frame(1, part, False) + frame(0, part), b"\x81\xff" + b"\x7f" + b"\xff" * 7,
		frame(1, b" " * 70000)):
	w = Ws(new())
	try:
		w.raw(b)
	except OSError:
		pass
	w.want("closed", why="")
w = Ws(new()) # one just short enough, in three frames, as binary
m = json.dumps({**ok, "pad": "x" * 16000}).encode()
w.raw(frame(2, m[:9], False) + frame(0, m[9:5000], False) + frame(0, m[5000:]))
conn = h.want("knock", box="abc")["conn"]
w.send({"op": "signal", "conn": conn, "box": "abc"}) # before the accept
w.error("bad_message", True)
for why in "full", "closed":
	g = join(new(), h.game)
	h.send({"op": "refuse", "conn": h.want("knock")["conn"], "why": why})
	g.error("refused", True, why=why)
h.send({"op": "accept", "conn": conn, "box": "abc"}) # its guest is gone
h.error("timeout", conn=conn)
# One host's word on another's guest
bad = hosting(new(), token())
g = join(new(), h.game)
k = h.want("knock")
for m in {"op": "accept", "box": "abc"}, {"op": "refuse", "why": "full"}, {"op": "signal", "box": "abc"}, {"op": "done"}:
	bad.send({**m, "conn": k["conn"]})
bad.error("timeout", conn=k["conn"])
finish(h, g, introduce(h, g, k)[0])
bad.send({"op": "refuse", "conn": k["conn"], "why": "rude"})
bad.error("bad_message", True)
# Too many signals, and too much in them
for n, size in (40, 3), (6, 9000):
	g = join(new(), h.game)
	k = introduce(h, g)[0]
	for i in range(n):
		g.send({"op": "signal", "conn": k["conn"], "box": "a" * size})
	g.error("bad_message", True)
	while not h.q.empty():
		h.want("signal", conn=k["conn"])
	h.send({"op": "done", "conn": k["conn"]})
g = join(new(), game_of(token()))
g.error("no_host")
for i in range(60):
	g.send({"op": "pong"})
g.error("bad_message", True)
bad = hosting(new(), token())
for i in range(401):
	bad.send({"op": "pong"})
bad.error("bad_message", True)

# The host is awake and says nothing of the knock; accepts, and nothing
# comes of it. Its connection is good after both
g = join(new(), h.game)
k = h.want("knock")
sv.fast(lambda: g.error("no_answer", True))
g = join(new(), h.game)
k = introduce(h, g)[0]
sv.fast(lambda: g.error("timeout", True))
h.error("timeout", conn=k["conn"])
g = join(new(), h.game)
finish(h, g, introduce(h, g)[0])

step("3. caps")
sv.later()
ip = new()
silent = [bare(ip) for i in range(33)]
assert [s[1] for s in silent] == [101] * 32 + [503], silent[-3:]
assert bare(new())[1] == 101
for s, _ in silent:
	s.close()
until(lambda: stats()["connections"] < 10, "the silent ones gone")
def most(game): # who gets in at once: one network has half of it
	a, one, w = new(), [], []
	for i in range(5):
		one.append(join(a, game))
	for i in range(5):
		w.append(join(new(), game))
	r = [x.next() for x in one + w]
	assert r[4]["code"] == r[9]["code"] == "busy_game" and r[4]["retry"] == 10, r
	assert all(x["op"] != "error" or x["code"] == "no_host" for x in r[:4] + r[5:9]), r
	for x in one + w:
		x.close()
	return r
r = most(game_of(token())) # and the same of a game that never was
assert all(x["code"] == "no_host" for x in r[:4])
def rush(game): # one after another, from everywhere
	n = 0
	while True:
		g = join(new(), game)
		m = g.next()
		g.close()
		if m["code"] == "busy_game":
			return n
		n += 1
		until(lambda: stats()["joining"] == 0, "the join over")
assert rush(game_of(token())) == 30
ip = new()
def tries(ip):
	n, g = 0, Ws(ip)
	while True:
		m = join(ip, game_of(token())).next()
		if m["code"] == "slow_down":
			assert 0 < m["retry"] <= 61, m
			return n
		n += 1
assert tries(ip) == 20
assert tries("2001:db8:5:5::1") == 20
join("2001:db8:5:5::2", h.game).error("slow_down")
sv.later(61)
g = join(ip, game_of(token()))
g.error("no_host")
ip = new()
own = [hosting(ip, token()) for i in range(10)]
host(ip, token()).error("too_many_games", retry=60)
for i in range(60):
	w = host(ip, token())
	m = w.next()
	w.close()
	if m["code"] == "slow_down":
		break
	assert m["code"] == "too_many_games", m
assert i == 49 and 60 < m["retry"] <= 3601, (i, m)
for w in own:
	w.send({"op": "unhost"})
	w.want("closed", why="unhosted")
# The /64s of one /48 are somebody's together, too
own = [hosting(f"2001:db8:6:{i % 8}::1", token()) for i in range(40)]
host("2001:db8:6:99::1", token()).error("too_many_games")
hosting("2001:db8:7:99::1", token()).close()
for w in own:
	w.close()
until(lambda: stats()["games"] == 1, "those games gone")
many = [bare(f"2001:db8:6:{i % 8}::1")[0] for i in range(100)]
Ws("2001:db8:6:99::1").error("busy", True)
w = Ws("2001:db8:7:99::1")
w.none()
for x in many:
	x.close()
until(lambda: stats()["connections"] < 90, "those gone")
sv.later()
sv.settings(games=2)
two = hosting(new(), token())
host(new(), token()).error("busy", retry=60)
h2 = hosting("192.0.2.1", tok) # one it has already comes back even so
h.error("replaced", True)
h = h2
two.close()
sv.settings()

step("4. a host away, asleep, back")
g = join(new(), h.game)
k = h.want("knock")
h.close() # its network changed
g.error("no_host", retry=5)
g2 = join(new(), h.game) # and one that comes while it is away
g2.error("no_host", retry=5)
sv.fast(lambda: until(lambda: g.q.empty() and time.sleep(0.5) is None, ""), 20)
h = hosting("192.0.2.77", tok)
ks = {m["box"]: m for m in (h.want("knock"), h.want("knock"))}
assert ks[g.box]["conn"] == k["conn"] and ks[g.box]["from"] == k["from"]
for x in g, g2:
	finish(h, x, introduce(h, x, ks[x.box])[0])
# Its phone is in the background: the connection is there and nobody at it
h.awake = False
g = join(new(), h.game)
k = h.want("knock", box=g.box)
sv.fast(lambda: g.error("no_host", retry=5))
h.awake = True # it wakes as it was, a word first or not
finish(h, g, introduce(h, g, k)[0])
h.awake = False
g = join(new(), h.game)
k = h.want("knock", box=g.box)
h2 = hosting("192.0.2.1", tok) # or by a new connection
assert h2.want("knock", box=g.box)["conn"] == k["conn"]
h.error("replaced", True)
h = h2
finish(h, g, introduce(h, g, k)[0])
# Lost between its accept and the guest's next signal: that would be lost
g = join(new(), h.game)
k = introduce(h, g)[0]
h.close()
until(lambda: stats()["games"] == 0, "the host gone")
g.send({"op": "signal", "conn": k["conn"], "box": "abc"})
g.error("timeout", True)
h = hosting("192.0.2.1", tok)
g = join(new(), h.game) # and back before the signal
k = introduce(h, g)[0]
h.close()
until(lambda: stats()["games"] == 0, "the host gone")
h = hosting("192.0.2.1", tok)
g.send({"op": "signal", "conn": k["conn"], "box": "abc"})
h.want("signal", conn=k["conn"], box="abc")
finish(h, g, k)
# Silent for good
h.awake = False
sv.fast(lambda: h.want("closed", why="silent"))
# Of a game that has been and one that has not a guest is told the same
def told(game):
	g = join(new(), game)
	r = [g.want("error")]
	r.append(sv.fast(lambda: g.want("closed")))
	return r
a, b = told(game_of(tok)), told(game_of(token()))
assert a == b and a[0]["code"] == "no_host" and a[0]["retry"] == 5 and a[1]["why"] == "no_host", (a, b)

step("5. silent ones, and one that reads nothing")
h = hosting("192.0.2.1", tok)
silent = [bare(new())[0] for i in range(450)]
until(lambda: stats()["connections"] == 451, "the silent connections")
time.sleep(1) # the oldest has had its second
g = join(new(), h.game)
finish(h, g, introduce(h, g)[0])
print("   450 silent:", stats()["memory_bytes"] >> 20, "MiB")
sv.fast(lambda: until(lambda: stats()["connections"] == 1, "the silent ones dropped"))
for s in silent:
	s.close()
# 450 that wait for a host each: there is no room, and hosts are not of them
full = []
for i in range(450):
	full.append(bare(new())[0])
	full[-1].sendall(frame(1, json.dumps({"op": "join", "v": 1, "game": game_of(str(i)), "box": "abc"}).encode()))
until(lambda: stats()["joining"] == 450, "all of them waiting")
time.sleep(1)
Ws(new()).error("busy", True, retry=60)
h.send({"op": "pong"})
for s in full:
	s.close()
until(lambda: stats()["connections"] == 1, "those gone")
sv.settings(joins_per_game=100, joins_per_game_minute=1000)
slow = token()
h2 = Ws(new(), small=True)
h2.send({"op": "host", "v": 1, "token": slow})
h2.want("hosting")
gs = [join(new(), game_of(slow)) for i in range(90)]
ks = [h2.want("knock")["conn"] for g in gs]
for c in ks[:89]:
	h2.send({"op": "accept", "conn": c, "box": "abc"})
	h2.want("ice")
for g in gs[:89]:
	g.conn = g.want("accepted")["conn"]
h2.reads.clear()
for g in gs[:89]:
	for i in range(4):
		g.send({"op": "signal", "conn": g.conn, "box": "a" * 12000})
until(lambda: "too far behind" in "".join(open(f).read() for f in glob.glob(data + "/log/*")),
	"the host that reads nothing dropped")
h.send({"op": "pong"})
g = join(new(), h.game)
finish(h, g, introduce(h, g)[0])
for g in gs:
	g.close()

step("6. the relay and the operator")
sv.settings(relay_game_mb_day=100, relay_address_mb_day=150, relay_mb_day=1000)
MB = 1 << 20
def use(*l, report=""):
	s, b = get("/v1/relay/usage", RELAY, {"report": report, "use": [{"game": g, "bytes": n} for g, n in l]})
	assert s == 200, (s, b)
	b = json.loads(b)
	assert b["caps"]["relay_mb_day"] == 1000
	return b["cut"]
def servers():
	g = join(new(), h.game)
	k, ice, acc = introduce(h, g)
	finish(h, g, k)
	assert len(ice["servers"]) == len(acc["servers"]) == (1 if "relay_why" in acc else 2)
	assert ice.get("relay_why") == acc.get("relay_why") and ("until" in acc) == ("relay_why" not in acc)
	return acc.get("relay_why", "")
def state():
	r = stats()["relay"]["state"]
	assert json.loads(get("/v1/health")[1]) == {"ok": True, "relay": r}
	return r
SILENT, AGAIN = "sends no good report", "Relay credentials are given again"
# None has come yet: nobody would cap the relay
assert state() == "unreported" and servers() == "relay_off" and sv.text().count(SILENT) == 1
hosting(new(), token(), relay=False).close()
# Games that nobody hosts or was offered a relay for, with nothing relayed: not kept, or they are too many
for i in range(11):
	get("/v1/relay/usage", RELAY, {"use": [{"game": base64.b32encode(os.urandom(17))[:26].decode(), "bytes": 0}
		for i in range(5000)], "ok": False})
assert get("/v1/relay/usage", RELAY, {"use": 5})[0] == get("/v1/relay/usage", RELAY, [1])[0] == 400
assert get("/v1/relay/usage", RELAY, {"use": [], "ok": False})[0] == 200 # the helper is there, and blind
assert state() == "unreported" and "report_age" not in stats()["relay"]
assert use() == [] and state() == "on" and servers() == ""
until(lambda: AGAIN in sv.text(), "said")
assert use((h.game, 99 * MB), ("nonsense", 5), (h.game, -50 * MB)) == [] and servers() == ""
for i in range(2): # sent again as its answer was lost: the same answer, counted once
	assert use((h.game, 2 * MB), report="one") == [h.game] and servers() == "relay_game_cap"
h3tok = token()
h3 = hosting("192.0.2.1", h3tok, relay=True) # another game of the same host
assert use((h3.game, 60 * MB)) == [h3.game]
h3.close()
hosting(new(), token(), relay=True).close()
assert use((game_of(token()), 900 * MB)) == "all" and servers() == "relay_off"
assert json.load(open(data + "/relay.json"))["day_bytes"] == 1061 * MB
sv.later(86400) # a new day
until(lambda: stats()["relay"]["day_bytes"] == 0, "the day's bytes over")
assert stats()["relay"]["month_bytes"] in (0, 1061 * MB) and servers() == ""
# A game relayed yesterday, its host gone: still of its host's address
assert use((h3.game, 150 * MB)) == [h3.game] and servers() == "relay_game_cap"
sv.settings(relay_mb_day=1000, relay_offers_per_address_hour=2)
sv.later()
assert [servers() for i in range(3)] == ["", "", "relay_off"]
hosting("192.0.2.1", token(), relay=False).close()
sv.later()
assert servers() == ""
# Refused by the network's limit, it does not count to the address's
sv.settings(relay_mb_day=1000, relay_offers_per_address_hour=2, relay_offers_per_network_hour=1)
sv.later()
assert [servers() for i in range(3)] == ["", "relay_off", "relay_off"]
sv.settings(relay_mb_day=1000, relay_offers_per_address_hour=2)
assert [servers() for i in range(2)] == ["", "relay_off"]
# A game offered a relay just before the day's change, with nothing sent before it
sv.settings(relay_mb_day=1000)
sv.later(86400 - int(time.time() + sv.offset) % 86400 - 5)
x = hosting(new(), token(), relay=True)
g = join(new(), x.game)
finish(x, g, introduce(x, g)[0])
x.close()
until(lambda: stats()["games"] == 1, "that game gone")
sv.later(10)
sv.settings(relay_game_mb_day=900, relay_address_mb_day=100, relay_mb_day=1000)
assert use((x.game, 101 * MB)) == [x.game]
sv.later(86400)
sv.settings(relay_game_mb_day=100, relay_address_mb_day=150, relay_network_mb_day=120, relay_mb_day=1000)
a, b, c = (hosting(f"2001:db8:{i}::1", token(), relay=True) for i in ("8:1", "8:2", "9:1"))
assert use((a.game, 90 * MB)) == [] and use((b.game, 40 * MB), (c.game, 40 * MB)) == [b.game]
hosting("2001:db8:8:3::1", token(), relay=False).close()
for w in a, b, c:
	w.close()
until(lambda: stats()["games"] == 1, "those games gone")
sv.settings(relay="drain", relay_mb_day=1000)
assert use((h.game, 1)) == [] and servers() == "relay_off"
sv.settings(relay="off", relay_mb_day=1000)
assert use() == "all"
sv.settings(relay_secret="short")
assert servers() == "relay_off"
sv.settings(relay_mb_day=1000)
def written(text, told):
	n = sv.text().count(told)
	with open(data + "/settings.json", "w") as f:
		f.write(text)
	sv.fast(lambda: until(lambda: sv.text().count(told) > n, told))
written('{"origins": [', "not a JSON object")
assert servers() == ""
written("", "is empty or gone: the settings before it stay")
assert servers() == ""
written(json.dumps({**base, "relay": False, "games": "0"}), "games is not a number: taken as 400")
assert "not false: taken as off" in sv.text() and stats()["relay"]["state"] == "off"
assert servers() == "relay_off"
sv.settings(relay_mb_day=1000)
s, page = get("/")
assert s == 200 and "&lt;abuse@play.test&gt;" in page and "<abuse" not in page
for p in "/v1/nothing", "/v1/agent/" + h.game, "/v1/tab", "/settings.json":
	assert get(p)[0] == 404, p
assert get("/v1/stats", STATS + "x")[0] == get("/v1/relay/usage", STATS, {"use": []})[0] == 403
s = stats()
assert s["games"] == 1 and s["relay"]["state"] == "on" and h.game not in json.dumps(s), s
days = [json.loads(l) for l in open(data + "/days.txt")]
assert sum(d.get("joined", 0) for d in days) > 5 and days[-1]["day"] < time.strftime("%Y-%m-%d",
	time.gmtime(time.time() + sv.offset)), days
logs = sorted(glob.glob(data + "/log/*.txt"))
text = "".join(open(f).read() for f in logs)
assert re.search(f"join {h.game[:6]} 198.51.100.7 joined", text) and len(logs) >= 2, logs
kept = {p: open(p, errors="replace").read() for p in
	glob.glob(user + "/**/*", recursive=True) + [sv.log] if os.path.isfile(p)}
for p, x in kept.items():
	secrets = [tok, h3tok, slow, credential, k["conn"], h.game, *boxes]
	assert not [v for v in secrets if v in x], p
	assert "198.18." not in x or "/log/" in p, p + " has addresses"
sv.later(8 * 86400)
until(lambda: not [f for f in logs if os.path.exists(f)], "the old logs removed")

step("7. restarted")
# Today again: a server that starts may read the day before it has the clock's offset
sv.later(-sv.offset)
use((h.game, MB), report="two")
n = json.load(open(data + "/relay.json"))
sv.stop()
h.want("closed")
sv.start()
g = join(new(), h.game) # before its host
g.error("no_host")
h = hosting("192.0.2.1", tok)
finish(h, g, introduce(h, g)[0])
r = stats()["relay"]
assert r["month_bytes"] == n["month_bytes"] and r["day_bytes"] == n["day_bytes"], (r, n)
use((h.game, MB), report="two")
assert stats()["relay"]["day_bytes"] == n["day_bytes"]
use((h.game, MB), report="three")
assert stats()["relay"]["day_bytes"] == n["day_bytes"] + MB
sv.stop()
with open(data + "/relay.json", "w") as f:
	f.write('{"day": 1')
sv.start("-T", "127.0.0.2") # not where these come from
assert open(data + "/relay.json.broken").read() == '{"day": 1' and "relay.json cannot be read" in sv.text()
assert state() == "on" # for the first 30 s
sv.fast(lambda: until(lambda: state() == "unreported", "no report since the start"))
assert use() == [] and state() == "on" and stats()["relay"]["report_age"] < 60
sv.fast(lambda: until(lambda: stats()["relay"]["report_age"] > 120, "2 minutes"), 60)
assert state() == "on"
sv.fast(lambda: until(lambda: state() == "unreported", "3 minutes without a report"), 60)
assert 180 <= stats()["relay"]["report_age"] < 240
until(lambda: sv.text().count(SILENT) == 2 and sv.text().count(AGAIN) == 1, "said each time")
written(json.dumps({k: v for k, v in base.items() if k != "relay_key"}), "There is no relay_key")
assert state() == "on"
sv.settings(relay_mb_day=1000)
assert state() == "unreported" and use() == [] and state() == "on"
l = [Ws(new()) for i in range(33)]
assert [w.status for w in l] == [101] * 32 + [503]
for w in l:
	w.close()
until(lambda: stats()["connections"] == 0, "those gone")
h = hosting(new(), tok)
assert tag(new(), h) == tag(new(), h)
sv.stop()

step("8. a long message in small pieces, on a path without a limit")
with socket.create_server(("127.0.0.1", 0)) as s:
	port = s.getsockname()[1]
play = subprocess.Popen([here + "/Build/bin/buildat_server", "-m", here + "/apps/play", "-A", "127.0.0.1",
	"-P", str(port), "-D", t + "/play", "-l", "3"], stdout=open(t + "/play.log", "w"),
	stderr=subprocess.STDOUT, cwd=here, env=dict(os.environ, BUILDAT_LUANTI_LIST="http://127.0.0.1:9"))
until(lambda: all(l in open(t + "/play.log", errors="replace").read() for l in
	("Luanti's list from http://127.0.0.1:9", "STATUS Listening")), "apps/play up", 180)
def cpu():
	f = open(f"/proc/{play.pid}/stat").read().rsplit(")", 1)[1].split()
	return (int(f[11]) + int(f[12])) / os.sysconf("SC_CLK_TCK")
def cost(n): # of the last 2000 bytes but some of a message of n
	s, status = bare("127.0.0.1", "/luanti?to=127.0.0.1:9", "http://127.0.0.1", port=port, page="127.0.0.1")
	assert status == 101
	s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
	s.sendall(b"\x82\xff" + struct.pack(">Q", n) + b"\0" * 4 + b"x" * (n - 3000))
	last = -1
	while last != (last := cpu()): # it has read those
		time.sleep(0.3)
	for i in range(2000):
		s.sendall(b"x")
		time.sleep(0.0005)
	time.sleep(0.2)
	s.setblocking(False)
	try:
		assert False, s.recv(200) # refused, or dropped
	except BlockingIOError:
		pass
	s.close()
	return cpu() - last
short, long = cost(4000), cost(16 << 20)
print(f"   2000 bytes one at a time: {short:.2f} s of CPU, at the end of 16 MiB {long:.2f} s")
assert long < short + 0.5, "a long message is copied at each read"
play.terminate()
play.wait(20)
step("done")
P
timeout 400 python3 "$t/run.py" "$here" "$t" || fail "the steps above"
echo "PASS: tab_service_check"
