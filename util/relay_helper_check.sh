#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# ci
# cost: 70s (2026-12-27)
# covers: util/relay_helper.py apps/tab_service/**
# [TAB_HOST] util/relay_helper.py, which counts what the relay carries and
# ends the games over their cap (doc/tab_service.txt), between a real
# apps/tab_service and a stand-in for coturn that writes the lines and
# answers the command line as coturn 4.19.2 was seen to.
#   1. What both sides send is counted, each byte and packet once; what
#      others write into the log is not, nor a name without its password.
#   2. A game over its cap is cut, and again when it comes back; another is
#      not. Sending to another game's address counts to the sender. A
#      session ends at its credential's expiry.
#   3. The helper killed, the service away, its answer lost, the service
#      restarted, coturn restarted, the log renamed: nothing is counted
#      twice, and nothing lost that the log has.
#   4. Settings that will not do; no secret in what it says or keeps.
#   util/relay_helper_check.sh
#   BUILDAT_TURNSERVER=<path of turnserver> util/relay_helper_check.sh
#      the same with a real coturn on loopback, and 5. its settings of
#      doc/tab_service.txt: addresses denied as peers, an expired
#      credential, the quota, TLS on the one port. To run at a new version
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
check_build
check_tmp relay_helper; t=$CHECK_TMP
_CHECK_SERVER_LOGS+=("$t/service.log")
cat > "$t/turn.py" <<'P'
# A TURN client, as little as there is, and coturn or its stand-in behind it
import base64, hashlib, hmac, ipaddress, os, re, signal, socket, struct, subprocess, threading, time
MAGIC, REALM = 0x2112A442, "relay.test"
SECRET, CLI = "relay-secret-of-the-check", "cli-password-of-the-check"
def credential(game, side, conn, secs=3600): # as the service makes it (tab_service_check)
	who = f"{int(time.time()) + secs}:{game}.{side}.{conn}"
	return who, base64.b64encode(hmac.new(SECRET.encode(), who.encode(), "sha1").digest()).decode()
def attr(t, v):
	return struct.pack(">HH", t, len(v)) + v + b"\0" * (-len(v) % 4)
def address(ip, port, tid):
	a = ipaddress.ip_address(ip).packed
	pad = struct.pack(">I", MAGIC) + tid
	return struct.pack(">BBH", 0, 1 if len(a) == 4 else 2, port ^ MAGIC >> 16) + bytes(x ^ y for x, y in zip(a, pad))
class Turn:
	def __init__(self, port, who, password, tls=None):
		self.who, self.password, self.nonce = who, password, b""
		self.s = socket.create_connection(("127.0.0.1", port), 5) if tls else \
			socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
		if tls:
			self.s = tls.wrap_socket(self.s, server_hostname=REALM)
		else:
			self.s.connect(("127.0.0.1", port))
		self.s.settimeout(2)
	def ask(self, method, *attrs): # -> the error's code or 0, the answer's attributes
		while True:
			tid = os.urandom(12)
			b = b"".join(attr(t, v(tid) if callable(v) else v) for t, v in attrs)
			if self.nonce:
				b += attr(6, self.who.encode()) + attr(0x14, REALM.encode()) + attr(0x15, self.nonce)
				key = hashlib.md5(f"{self.who}:{REALM}:{self.password}".encode()).digest()
				head = struct.pack(">HHI", method, len(b) + 24, MAGIC) + tid
				b += attr(8, hmac.new(key, head + b, "sha1").digest())
			m = struct.pack(">HHI", method, len(b), MAGIC) + tid + b
			self.s.sendall(m)
			d, tries = b"", 3 # unauthorized-ratelimit leaves some unanswered
			while d[8:20] != tid:
				try:
					d = self.s.recv(65536)
				except TimeoutError:
					tries -= 1
					if not tries:
						raise
					self.s.sendall(m)
			got, at = {}, 20
			while at < len(d):
				t, n = struct.unpack(">HH", d[at:at + 4])
				got[t] = d[at + 4:at + 4 + n]
				at += 4 + n + -n % 4
			err = got[9][2] * 100 + got[9][3] if 9 in got else 0
			if err in (401, 438) and not self.nonce:
				self.nonce = got[0x15]
			else:
				return err, got
	def allocate(self, *more):
		err, got = self.ask(3, (0x19, b"\x11\0\0\0"), *more)
		if not err:
			self.port = struct.unpack(">H", got[0x16][2:4])[0] ^ MAGIC >> 16
		return err
	def permit(self, ip):
		return self.ask(8, (0x12, lambda tid: address(ip, 9, tid)))[0]
	def bind(self, ip, port, n=0x4000):
		return self.ask(9, (0xC, struct.pack(">HH", n, 0)), (0x12, lambda tid: address(ip, port, tid)))[0]
	def send(self, data):
		self.s.sendall(struct.pack(">HH", 0x4000, len(data)) + data)
	def recv(self):
		return len(self.s.recv(65536)) - 4
	def close(self):
		self.ask(4, (0xD, b"\0\0\0\0"))

def cost(up, down): # with a channel's header and 64 for the packet's, each way
	return up + down + 2 * (4 + 64)
class Pair: # a connection: the sides h and g, one relaying to the other
	def __init__(self, coturn, game, conn, secs=3600):
		self.h, self.g = (coturn.client(*credential(game, side, conn, secs)) for side in "hg")
		assert self.h.allocate() == self.g.allocate() == 0
		assert self.h.bind("127.0.0.1", self.g.port) == self.g.bind("127.0.0.1", self.h.port) == 0
	def relay(self, n, up, down): # -> what is to be counted; less than n when it is cut
		for i in range(n):
			try:
				self.h.send(b"x" * up)
				assert self.g.recv() == up
				self.g.send(b"y" * down)
				assert self.h.recv() == down
			except OSError:
				return i * cost(up, down)
		return n * cost(up, down)
	def close(self):
		self.h.close()
		self.g.close()

class Coturn: # the real one
	def __init__(self, exe, t, port, cli):
		self.exe, self.t, self.port, self.cli, self.log = exe, t, port, cli, t + "/turn.log"
		subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", t + "/key.pem",
			"-out", t + "/cert.pem", "-subj", "/CN=" + REALM], check=True, capture_output=True)
	def conf(self, relay="127.0.0.1"):
		return f"""listening-ip=127.0.0.1
listening-port={self.port}
tls-listening-port={self.port}
relay-ip={relay}
cert={self.t}/cert.pem
pkey={self.t}/key.pem
realm={REALM}
use-auth-secret
static-auth-secret={SECRET}
denied-peer-ip=0.0.0.0-255.255.255.255
denied-peer-ip=::-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff
allowed-peer-ip=127.0.0.1
allow-loopback-peers
no-multicast-peers
no-tcp-relay
user-quota=6
total-quota=600
unauthorized-ratelimit
verbose
log-min-level=info
log-file={self.log}
simple-log
no-stdout-log
cli
cli-ip=127.0.0.1
cli-port={self.cli}
cli-password={CLI}
userdb={self.t}/turndb
pidfile={self.t}/turn.pid
"""
	def start(self, **kv):
		with open(self.t + "/turn.conf", "w") as f:
			f.write(self.conf(**kv))
		n = self.text().count(" CLI listener opened")
		self.p = subprocess.Popen([self.exe, "-c", self.t + "/turn.conf"], stdout=open(self.t + "/turn.out", "a"),
			stderr=subprocess.STDOUT)
		while self.text().count(" CLI listener opened") == n:
			assert self.p.poll() is None, open(self.t + "/turn.out").read()
			time.sleep(0.05)
	def stop(self):
		self.p.terminate()
		self.p.wait(20)
	def text(self):
		return "".join(open(p, errors="replace").read() for p in (self.log + ".1", self.log) if os.path.exists(p))
	def client(self, who, password, **kv):
		return Turn(self.port, who, password, **kv)

class StandIn(Coturn):
	"""Its lines and their order are coturn 4.19.2's. A session's bytes are
	written at each 4096th packet of the four counts together, and at its end"""
	def __init__(self, t, port, cli):
		self.t, self.cli, self.log, self.f, self.n, self.verbose = t, cli, t + "/turn.log", None, 0, True
	def start(self):
		self.sessions, self.n, self.f, self.up = {}, 0, open(self.log, "a"), True
		self.lock = threading.RLock()
		self.say("INFO Coturn Version Coturn-4.19.2 'Gorst'")
		self.l = socket.create_server(("127.0.0.1", self.cli))
		self.conns = []
		for f in self.serve, self.reopen:
			threading.Thread(target=f, daemon=True).start()
	def stop(self):
		self.say("INFO Terminating on signal 15")
		self.up = False
		self.l.shutdown(socket.SHUT_RDWR)
		self.l.close()
		for c in self.conns:
			try:
				c.shutdown(socket.SHUT_RDWR)
			except OSError:
				pass
		self.f.close()
	def say(self, text, end="\n"):
		self.f.write(time.strftime("%Y-%m-%dT%H:%M:%S.123+0200 ") + text + end)
		self.f.flush()
	def reopen(self): # as it does each second when its log is gone
		while self.up:
			time.sleep(0.3)
			with self.lock:
				if self.up and not os.path.exists(self.log):
					self.f.close()
					self.f = open(self.log, "a")
					self.say("INFO log file opened: " + self.log)
					self.say("INFO log file reopened: " + self.log)
	def serve(self):
		while self.up:
			try:
				c = self.l.accept()[0]
			except OSError:
				return
			self.conns.append(c)
			threading.Thread(target=self.command_line, args=[c], daemon=True).start()
	def command_line(self, c):
		c.sendall(b"TURN Server\r\nCoturn-4.19.2 'Gorst'\r\n\r\nType '?' for help\r\n")
		c.sendall(b"Enter password: \r\n")
		within = False
		while d := c.recv(4096): # what comes at once is a command
			d = d.strip().decode()
			if not within:
				within = d == CLI
				c.sendall(b"> " if within else b"Enter password: \r\n")
				continue
			if d == "pc":
				c.sendall(b"\r\n  verbose: " + (b"ON" if self.verbose else b"OFF") + b"\r\n  daemon process: OFF\r\n\r\n")
			elif d.startswith("cs ") and int(d[3:]) in self.sessions:
				with self.lock:
					self.say(f"INFO Session to be forcefully canceled (session {int(d[3:]):018d})")
					self.sessions[int(d[3:])].end("Forceful shutdown")
			c.sendall(b"> ")
	def client(self, who, password, **kv):
		return StandInSession(self, who)
class StandInSession:
	def __init__(self, c, who):
		self.c, self.who, self.rp, self.rb, self.sp, self.sb, self.peer, self.q = c, who, 0, 0, 0, 0, [0] * 4, []
	def at(self):
		return f"(session {self.id:018d})"
	def whose(self):
		return f"realm=<{REALM}>, username=<{self.who}>"
	def allocate(self):
		with self.c.lock:
			self.c.n += 1
			self.id = 7 * 10 ** 15 + self.c.n
			self.port = 40000 + self.c.n
			self.c.sessions[self.id] = self
			self.c.say(f"INFO IPv4. Local relay addr: 127.0.0.1:{self.port}")
			self.c.say(f"INFO allocation new, {self.whose()}, lifetime=600 {self.at()}")
			self.c.say(f"INFO realm <{REALM}> user <{self.who}>: incoming packet ALLOCATE processed, success {self.at()}")
		return 0
	def bind(self, ip, port):
		self.to = next(s for s in self.c.sessions.values() if s.port == port)
		self.c.say(f"INFO peer 127.0.0.1:{port} lifetime updated: 600 {self.at()}")
		return 0
	def permit(self, ip):
		return 0
	def count(self, i, n):
		self.peer[i] += 1
		self.peer[i + 1] += n
		self.rp += 1
		if (self.peer[0] + self.peer[2]) % 2048 == 0:
			self.usage()
	def usage(self):
		rp, rb, sp, sb = self.peer
		self.c.say(f"INFO usage: {self.whose()}, rp={sp + 3}, rb={sb + 480}, sp={rp + 3}, sb={rb + 1380} {self.at()}")
		self.c.say(f"INFO peer usage: {self.whose()}, rp={rp}, rb={rb}, sp={sp}, sb={sb} {self.at()}")
		self.peer = [0] * 4
	def send(self, data):
		with self.c.lock:
			if self.id not in self.c.sessions or self.to.id not in self.c.sessions:
				raise TimeoutError
			self.count(2, len(data) + 4)
			self.to.count(0, len(data))
			self.to.q.append(len(data))
	def recv(self):
		return self.q.pop()
	def end(self, why):
		self.usage()
		self.c.say(f"INFO closed (2nd stage), user <{self.who}> realm <{REALM}> origin <>, "
			f"local 127.0.0.1:34780, remote 127.0.0.1:44761, reason: {why} {self.at()}")
		self.c.say(f"INFO allocation delete: {self.whose()} {self.at()}")
		del self.c.sessions[self.id]
	def close(self):
		with self.c.lock:
			self.c.say(f"INFO allocation refreshed, {self.whose()}, lifetime=0 {self.at()}")
			self.end("allocation timeout")
P
cat > "$t/run.py" <<'P'
import http.client, http.server, json, os, random, re, socket, ssl, subprocess, sys, threading, time
here, t, real = sys.argv[1:4]
sys.path[:0] = [t, here + "/util"]
from raw_client import until
from turn import *
STATS, KEY, MB = "stats-key-of-the-check", "relay-key-of-the-check", 1 << 20
BASE32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
name = lambda n: "".join(random.choice(BASE32) for i in range(n))
def free():
	with socket.create_server(("127.0.0.1", 0)) as s:
		return s.getsockname()[1]
began = time.time()
def step(what):
	print(f"{time.time() - began:5.1f} s  {what}", flush=True)

data, port = t + "/user/apps/tab_service", free()
os.makedirs(data)
def service_settings(**kv):
	with open(data + "/settings.json.new", "w") as f:
		json.dump(dict(stats_key=STATS, relay_key=KEY, relay_secret=SECRET, relay_urls=["turn:relay.test"],
			relay_game_mb_day=5, **kv), f)
	os.replace(data + "/settings.json.new", data + "/settings.json")
def ask(path, key="", body=None):
	c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
	c.request("POST" if body else "GET", path, body, {"Authorization": "Bearer " + key})
	r = c.getresponse()
	return r.status, r.read()
def service():
	p = subprocess.Popen([here + "/Build/bin/buildat_server", "-m", here + "/apps/tab_service", "-A", "127.0.0.1",
		"-P", str(port), "-D", t + "/user", "-l", "3"], stdout=open(t + "/service.log", "a"),
		stderr=subprocess.STDOUT, cwd=here)
	def up():
		assert p.poll() is None, "the server exited"
		try:
			return ask("/v1/health")[0] == 200
		except OSError:
			pass
	until(up, "the service up", 180)
	return p
counted = lambda: json.loads(ask("/v1/stats", STATS)[1])["relay"]["day_bytes"]

# Between the helper and the service: "on", "away", or "deaf", which passes
# a report with bytes on and not the answer
class Between(http.server.BaseHTTPRequestHandler):
	mode, turns, use, ok = "on", 0, {}, None
	def do_POST(self):
		b = self.rfile.read(int(self.headers["Content-Length"]))
		if Between.mode == "away":
			Between.turns += 1
			self.close_connection = True
			return
		s, a = ask(self.path, self.headers["Authorization"][7:], b)
		m = json.loads(b)
		Between.use[m["report"]] = m["use"]
		Between.ok = m["ok"] # whether the helper can count and cut
		if Between.mode == "on" or not any(u["bytes"] for u in m["use"]):
			self.send_response(s)
			self.end_headers()
			self.wfile.write(a)
		Between.turns += 1
	def log_message(self, *l):
		pass
between = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Between)
threading.Thread(target=between.serve_forever, daemon=True).start()
def turns(n=2): # whole ones
	to = Between.turns + n + 1
	until(lambda: Between.turns >= to, "a report", 40)

cli = free()
conf = dict(service=f"http://127.0.0.1:{between.server_port}", relay_key=KEY, cli_password=CLI, cli_port=cli,
	log=t + "/turn.log", state=t + "/state.json", every=1)
def helper(**kv):
	with open(t + "/helper.json", "w") as f:
		json.dump({**conf, **kv}, f)
	return subprocess.Popen([sys.executable, "-I", here + "/util/relay_helper.py", t + "/helper.json"],
		stderr=open(t + "/helper.log", "a"))
told = lambda text: until(lambda: text in open(t + "/helper.log").read(), "told: " + text)
kept = lambda: json.load(open(t + "/state.json"))
def of(game): # what the reports had of it, one sent again once
	return sum(u["bytes"] for l in Between.use.values() for u in l if u["game"] == game)
def is_counted(n, what):
	until(lambda: counted() >= n, f"{what}: {n} bytes counted", 40)
	turns()
	assert counted() == n, f"{what}: {counted()} counted, not {n}"
	step(f"   {n} bytes, as sent")

coturn = Coturn(real, t, free(), cli) if real else StandIn(t, 0, cli)
service_settings()
p = service()
coturn.start()
assert open(coturn.log).read().count("\n") > 0
h = helper()
turns()
total = 0
one, two, three, four, five, ghost = (name(26) for i in range(6))
pair = lambda game: Pair(coturn, game, name(16))

step("1. both sides' bytes, each once")
a = pair(one)
total += a.relay(1500, 900, 300) + a.relay(1000, 0, 1)
a.close()
is_counted(total, "a connection")
# Names and lines of anybody's
if real:
	for who in credential(ghost, "h", name(16))[0], f"1:x\nINFO peer usage: realm=<>, username=<{two}>", "a b", "x>y", "x" * 400:
		c = coturn.client(who, "wrong")
		assert c.allocate() in (400, 401)
		c.send(b"x" * 1000)
	until(lambda: re.search("INFO peer usage: .*" + ghost, coturn.text()), "its line")
else:
	who = credential(ghost, "h", name(16))[0]
	coturn.say(f"INFO peer usage: realm=<relay.test>, username=<{who}>, rp=0, rb=0, sp=0, sb=0 (session 009000000000000002)")
	who = credential(two, "h", name(16))[0]
	usage = f"peer usage: realm=<relay.test>, username=<{who}>, rp=9, rb=5000, sp=9, sb=5000 (session 009000000000000001)"
	for line in (f"ERROR wrong username: x INFO {usage}", f"INFO realm <relay.test> user <{usage}>: incoming packet",
			f"INFO closed (2nd stage), user <x> realm <relay.test> origin <INFO {usage}>, local", "INFO " + usage[:-1],
			f"INFO {usage} x", "INFO " + usage.replace("sb=5000", "sb=-5000"), "INFO " + usage.replace("sb=", "sb= ")):
		coturn.say(line)
	told("another version of coturn")
	assert "again" not in open(t + "/helper.log").read()
	until(lambda: Between.ok is False, "the service told")
	for bad in who[1:] + "A", who.replace(".h.", ".x."), who.replace(two, two[1:]), who.replace(two, two.lower()), \
			who.split(":")[1], "x:" + who, who + "\0", "../../" + who, "ä" + who:
		coturn.say("INFO " + usage.replace(who, bad))
	told("a user name that the service did not give")
	coturn.f.flush()
	os.write(coturn.f.fileno(), b"\xff\xfe\0\x80 INFO \n\n" + b"y" * 5000 + b"\n")
	coturn.say("INFO " + usage[:60], end="") # a line half written
	turns()
	coturn.f.write(usage[60:] + "\n")
	coturn.f.flush()
	total += 5000 + 9 * 64
is_counted(total, "others' lines")
assert ghost not in json.dumps(list(Between.use.values()))
assert Between.ok is True

step("2. a game over its cap")
a, b = pair(one), pair(two)
at = 0
while n := a.relay(1024, 1000, 1000):
	at += n
	assert at < 60 * MB, "it is not cut"
	time.sleep(0.2)
	total += n
	if n < 1024 * cost(1000, 1000):
		break
b0 = b.relay(10, 100, 100)
assert b0 == 10 * cost(100, 100)
total += b0
turns()
is_counted(counted(), "the cut one") # its last packets may be half counted
assert abs(counted() - total) < 2 * cost(1000, 1000) + b0 + 1, (counted(), total)
a = pair(one) # its credential is good for hours yet
until(lambda: not a.relay(1, 10, 10), "cut again when it is back", 20)
assert b.relay(1, 10, 10)
b.close()
turns()
total = counted()
is_counted(total, "two games")

step("   to another game's address")
a, c = pair(five), coturn.client(*credential(three, "h", name(16)))
n = a.relay(10, 10, 10)
assert c.allocate() == c.bind("127.0.0.1", a.h.port) == 0
for i in range(2000):
	c.send(b"z" * 1000)
	if i % 50 == 49: # not faster than it is read
		assert c.permit("127.0.0.1") == 0
c.close()
a.close()
total += n + 2000 * (1000 + 4 + 64)
is_counted(total, "the sender's")
assert of(five) == n, (of(five), n)

step("   an expired credential")
a, b = Pair(coturn, two, name(16), 4), pair(two)
assert a.relay(1, 10, 10)
until(lambda: not a.relay(1, 10, 10), "ended at its expiry", 20)
assert b.relay(1, 10, 10)
b.close()
turns()
total = counted()
is_counted(total, "until then")

step("3. the helper killed")
a = pair(two)
total += a.relay(3000, 200, 100)
turns()
h.kill()
h.wait()
total += a.relay(3000, 200, 100)
a.close()
until(lambda: coturn.text().count("allocation delete") >= 2, "closed")
h = helper()
is_counted(total, "gone on from where it was")

step("   the service away")
Between.mode = "away"
a, b = pair(two), pair(three)
total += b.relay(600, 1000, 1000)
total += a.relay(1500, 1, 1)
n = 0
while (m := b.relay(1024, 1000, 1000)) == 1024 * cost(1000, 1000): # its cap holds without the service
	n += m
	assert n < 60 * MB, "it is not cut"
	time.sleep(0.2)
total += n + m
assert (n := a.relay(1, 10, 10))
total += n
a.close()
turns()
before = counted()
Between.mode = "on"
until(lambda: counted() > before, "the bytes sent later")
turns(4)
assert abs(counted() - total) < 2 * cost(1000, 1000), (counted(), total)
total = counted()

step("   its answer lost")
Between.mode = "deaf"
a = pair(two)
total += a.relay(100, 700, 100)
a.close()
until(lambda: any(u["bytes"] for l in list(Between.use.values())[-1:] for u in l), "a report", 20)
turns(3)
h.kill()
h.wait()
h = helper()
turns(1)
p.terminate()
p.wait(20)
p = None
step("   the service restarted")
p = service()
turns(1)
Between.mode = "on"
is_counted(total, "each report once")

step("   coturn restarted")
a = pair(two)
a.relay(10, 10, 10)
until(lambda: len(kept()["live"]) == 2, "two sessions known")
coturn.stop()
time.sleep(0.2)
coturn.start()
until(lambda: not kept()["live"], "the old ones forgotten")
total = counted() # what coturn had not written is lost
a = pair(two)
total += a.relay(3000, 100, 100)
step("   the log renamed")
h.kill()
h.wait()
v = kept()
with open(t + "/state.json", "w") as f:
	json.dump({**v, "day": v["day"] - 1}, f) # another day's
first = os.stat(coturn.log).st_ino
h = helper()
until(lambda: os.path.exists(coturn.log) and os.stat(coturn.log).st_ino != first and
	not os.path.exists(coturn.log + ".1"), "a new log, and the old one gone")
total += a.relay(3000, 100, 100)
a.close()
is_counted(total, "both logs")

step("   the relay off")
a, b = pair(two), pair(four)
assert a.relay(1, 9, 9) and b.relay(1, 9, 9)
service_settings(relay="off")
until(lambda: not a.relay(1, 9, 9) and not b.relay(1, 9, 9), "all cut", 30)
service_settings()

step("4. settings, and what is said")
h.kill()
h.wait()
sys.path.insert(0, here + "/util")
import relay_helper
clock, said = 1000, []
relay_helper.say = said.append
relay_helper.time.monotonic, monotonic = lambda: clock, time.monotonic
x = relay_helper.Helper({**conf, "log_mb": 16})
x.trouble("service", "is away") # from the start: at once
x.fine("service")
for clock in 2000, 2299, 2301, 2400, 5800, 5950:
	x.trouble("service", f"is away at {clock}")
relay_helper.time.monotonic = monotonic
assert said == ["service: is away", "service: all right again", "service: is away at 2301",
	"service: is away at 5950"], said
# The disk is full: that log is not to go by, and a line cut short with the next after it is no other version's
log, statvfs = coturn.log, os.statvfs
assert x.read()
os.statvfs = lambda p: os.statvfs_result([4096] * 2 + [0] * 8)
assert not x.read()
os.statvfs = statvfs
x.day -= 1 # a rotation is no trouble, though coturn has not made the new log yet
assert x.read() and not os.path.exists(log)
os.rename(log + ".1", log)
x.line(b"2026-12-27T12:00:00.000+0200 INFO peer usage: realm=<rel2026-12-27T12:00:09.000+0200 INFO allocation new, x\n")
assert x.read()
x.line(b"2026-12-27T12:00:00.000+0200 INFO peer usage: of another kind\n")
assert not x.read()
# The old log goes when the place in the new one is kept
open(log + ".1", "w").close()
x.s = {**x.s, "state": t + "/none/state.json"}
x.day -= 1 # nor is another put over it
x.read()
assert os.path.getsize(log + ".1") == 0
x.day += 1
x.s = {**x.s, "state": t + "/state.json"}
x.read()
assert not os.path.exists(log + ".1")
for bad, why in ((dict(relay_key=""), "relay_key"), (dict(relay_key=KEY + "\r\nX: y"), "relay_key"),
		(dict(cli_password=CLI + "\nhalt"), "cli_password"), (dict(service="http://192.0.2.1"), "service is not"),
		(dict(service="ftp://127.0.0.1"), "service is not"), (dict(every=0), "every"), (dict(every=61), "every is over"), (dict(log=None), "log")):
	h = helper(**bad)
	assert h.wait(10) == 1
	told("helper.json: " + why)
with open(t + "/helper.json", "w") as f:
	f.write(json.dumps(conf)[:-9])
r = subprocess.run([sys.executable, here + "/util/relay_helper.py", t + "/helper.json"], capture_output=True, text=True)
assert r.returncode == 1 and r.stderr.count("\n") == 1, r.stderr
for bad, why in (dict(cli_password="not-it"), "cli_password is not coturn's"), (dict(relay_key="x" * 20), "relay_key is not its"), \
		(dict(cli_port=free()), "coturn: its command line"), (dict(service=f"http://127.0.0.1:{free()}"), "service: "), \
		(dict(state=t + "/none/state.json"), "state: not saved"):
	open(t + "/helper.log", "a").write("--\n")
	n = os.path.getsize(t + "/helper.log")
	Between.ok = None
	h = helper(**bad)
	until(lambda: why in open(t + "/helper.log").read()[n:], "told: " + why)
	if "service" not in bad:
		until(lambda: Between.ok is not None, "a report")
		assert Between.ok == ("relay_key" in bad), (bad, Between.ok)
	h.kill()
	h.wait()
if not real:
	coturn.verbose = False
	Between.ok = None
	h = helper()
	told("\"verbose\" is not set")
	until(lambda: Between.ok is False, "the service told")
	h.kill()
	h.wait()
said = open(t + "/helper.log").read()
assert "Traceback" not in said, said
assert not real or "another version" not in said, said
for f in "/helper.log", "/state.json", "/turn.log", "/service.log":
	x = open(t + f, errors="replace").read()
	assert not [s for s in (KEY, CLI, SECRET, STATS) if s in x], f
assert os.stat(t + "/state.json").st_mode & 0o77 == 0

if real:
	step("5. coturn's settings")
	assert coturn.client(*credential(one, "h", name(16), -5)).allocate() == 401
	assert coturn.client(credential(one, "h", name(16))[0], "wrong").allocate() == 401
	c = coturn.client(*credential(one, "h", name(16), 1))
	assert c.allocate() == 0
	until(lambda: time.sleep(0.3) or coturn.client(c.who, c.password).allocate() == 401, "the credential expired")
	assert c.ask(4, (0xD, struct.pack(">I", 600)))[0] == c.permit("127.0.0.1") == 0 # what runs goes on
	who = credential(one, "h", name(16))
	l = [coturn.client(*who) for i in range(7)]
	assert [c.allocate() for c in l] == [0] * 6 + [486]
	tls = ssl.create_default_context(cafile=t + "/cert.pem")
	tls.check_hostname = False
	c = coturn.client(*credential(one, "h", name(16)), tls=tls)
	assert c.allocate() == 0
	v4 = ("127.0.0.2 10.0.0.1 172.16.0.1 192.168.1.1 100.100.100.200 169.254.169.254 0.0.0.0 198.51.100.1 "
		"224.0.0.1 255.255.255.255").split()
	v6 = ("::1 :: ::ffff:127.0.0.2 ::ffff:10.0.0.1 ::ffff:169.254.169.254 ::10.0.0.1 64:ff9b::a00:1 2002:a00:1:: fe80::1 "
		"fec0::1 fd00:ec2::254 ff02::1 2001:db8::1").split()
	def denied(c, addresses, code):
		for i, a in enumerate(addresses):
			assert (c.permit(a), c.bind(a, 80, 0x4100 + i)) == (code, code), a
	assert c.permit("127.0.0.1") == 0
	denied(c, v4, 403)
	denied(c, v6 + ["::ffff:127.0.0.1"], 443) # an IPv4 relay address has no IPv6 peers
	six = (0x17, b"\2\0\0\0")
	assert coturn.client(*credential(one, "h", name(16))).allocate(six) == 440
	assert coturn.client(*credential(one, "h", name(16))).allocate((0x19, b"\x06\0\0\0")) != 0 # TCP
	coturn.stop()
	coturn.start(relay="::1") # with an IPv6 relay address after all
	c = coturn.client(*credential(one, "h", name(16)))
	assert c.allocate(six) == 0
	denied(c, v6, 403)
coturn.stop()
p.terminate()
p.wait(20)
step("done")
P
timeout 400 python3 "$t/run.py" "$here" "$t" "${BUILDAT_TURNSERVER:-}" || {
	# what run.py had started and check_cleanup does not know by name
	CHECK_PIDS+=($(ps -eo pid=,args= | awk -v a="$t/helper.json" -v b="$t/turn.conf" '$NF == a || $NF == b { print $1 }'))
	tail -20 "$t/helper.log"; fail "the steps above"; }
echo "PASS: relay_helper_check"
