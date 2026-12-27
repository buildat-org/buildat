#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0 OR MIT
"""The helper beside the relay ([TAB_HOST], doc/tab_service.txt)

coturn has no cap in bytes. This reads from coturn's log what each
allocation has relayed, reports it to apps/tab_service every 10 s, and ends
by coturn's command line the sessions of the games the service answers with.

    relay_helper.py <settings.json>

    {"service": "https://tabs.example.org", "relay_key": "...",
     "cli_password": "...", "log": "/var/log/turnserver/turn.log",
     "state": "/var/lib/tab-relay/state.json"}

    also "cli_port" (5766), "every" (10, seconds, at most 60), "log_mb" (16)

The log and not the command line: that shows a session's bytes up to its last
request only, and nothing of one that has ended. The log has them all, each
once ("peer usage"), and is there after a restart of this. The log is this
program's to remove: renamed when it is log_mb long or the UTC day is over,
read to its end and deleted. coturn opens a new one by itself.
"""
import http.client
import ipaddress
import json
import os
import re
import secrets
import socket
import sys
import time
import urllib.parse

GAME = rb"([0-9]{1,12}):([A-Z2-7]{26})\.[hg]\.[A-Z2-7]{16}"
HEAD = rb"[0-9T:.+-]+ INFO "
WHO = rb"realm=<[^<>]*>, username=<(.*)>" # up to the last >: a name may have others
SESSION = rb" \(session ([0-9]{1,20})\)\n"
# What anybody writes into a request may be within a line of the log, and
# never begins one
USAGE = re.compile(HEAD + rb"peer usage: " + WHO +
	rb", rp=[0-9]+, rb=[0-9]+, sp=([0-9]{1,10}), sb=([0-9]{1,10})" + SESSION)
ALLOCATION = re.compile(HEAD + rb"allocation (new|refreshed|delete)[,:] " + WHO +
	rb"(?:, [ -~]*)?" + SESSION)
STARTED = re.compile(HEAD + rb"Coturn Version ")
MAX_GAMES = 5000 # in a report: the service takes 320 KB
MB = 1 << 20
PACKET = 64 # bytes counted for a packet besides its data, for the headers


class Failed(Exception):
	pass


def say(text):
	print(text, file=sys.stderr, flush=True)


def settings(path):
	with open(path, "rb") as f:
		s = json.load(f)
	if not isinstance(s, dict):
		raise Failed("not a JSON object")
	s = {"cli_port": 5766, "every": 10, "log_mb": 16, **s}
	for k in "service", "relay_key", "cli_password", "log", "state":
		if not isinstance(s.get(k), str) or not re.fullmatch("[!-~](?:[ -~]*[!-~])?", s[k]):
			raise Failed(f"{k} is missing, or not a text of printable characters")
	for k in "cli_port", "every", "log_mb":
		if type(s[k]) is not int or not 1 <= s[k] <= 65535:
			raise Failed(f"{k} is not a number from 1 to 65535")
	if s["every"] > 60:
		raise Failed("every is over 60: the service stops the relay when it hears nothing for 3 minutes")
	u = urllib.parse.urlsplit(s["service"])
	try:
		local = u.hostname == "localhost" or ipaddress.ip_address(u.hostname or "").is_loopback
	except ValueError:
		local = False
	if not u.hostname or u.username or u.query or not (u.scheme == "https" or u.scheme == "http" and local):
		raise Failed("service is not https://<name>, nor http:// on this machine")
	s["url"] = u
	return s


class Cli:
	"""coturn's command line. A command is what arrives at once, so each
	waits for the prompt after the one before"""
	def __init__(self, port, password):
		self.port, self.password, self.s = port, password, None

	def until(self, *ends):
		b, by = b"", time.monotonic() + 10
		while not b.endswith(ends):
			d = self.s.recv(65536)
			if not d or len(b) > MB or time.monotonic() > by:
				raise Failed("no answer")
			b += d
		return b

	def ask(self, line):
		self.s.sendall(line.encode() + b"\r\n")
		return self.until(b"> ")

	def open(self):
		"""Connected and answering, or an error"""
		if self.s:
			try:
				self.ask("")
				return
			except (OSError, Failed):
				self.close() # coturn was restarted
		self.s = socket.create_connection(("127.0.0.1", self.port), 5)
		if self.until(b"password: \r\n", b"> ").endswith(b"\n"):
			self.s.sendall(self.password.encode() + b"\r\n")
			if not self.until(b"password: \r\n", b"> ").endswith(b"> "):
				self.close()
				raise Failed("cli_password is not coturn's")
		if not re.search(rb"^ *verbose: ON", self.ask("pc"), re.M):
			raise Failed("\"verbose\" is not set, and without it nothing is counted")

	def close(self):
		if self.s:
			self.s.close()
		self.s = None


class Helper:
	def __init__(self, s):
		self.s = s
		self.cli = Cli(s["cli_port"], s["cli_password"])
		self.f = None # the log being read
		self.pos = 0
		self.ino = 0
		self.day = self.today()
		self.live = {} # by session, its game and its credential's expiry
		self.bytes = {} # by game, not in a report yet
		self.odd = None # when a line was last not as it should be
		self.report = None # sent until it is answered, as it was: {report, use}
		self.caps = {"relay_game_mb_day": 2048, "relay_mb_day": 40960}
		# By what it is about: since when, and when it was last said. What
		# is wrong from the start is said at once
		self.wrong = {"service": [float("-inf")] * 2, "coturn": [float("-inf")] * 2}
		self.load()

	@staticmethod
	def today():
		return int(time.time() // 86400)

	def trouble(self, what, text, after=300):
		now = time.monotonic()
		w = self.wrong.setdefault(what, [now, float("-inf")])
		if now - w[0] >= after and now - w[1] >= 3600:
			w[1] = now
			say(f"{what}: {text}")

	def fine(self, what):
		if self.wrong.pop(what, [0, float("-inf")])[1] > float("-inf"):
			say(f"{what}: all right again")

	# ------------------------------------------------------------------
	# What a restart of this goes on from

	def load(self):
		try:
			with open(self.s["state"], "rb") as f:
				v = json.load(f)
			self.ino, self.pos, self.day = int(v["ino"]), int(v["pos"]), int(v["day"])
			self.live, self.bytes = dict(v["live"]), dict(v["bytes"])
			self.report, self.caps = v["report"], dict(v["caps"])
			return
		except FileNotFoundError:
			why = "is not there"
		except (OSError, ValueError, KeyError, TypeError):
			why = "cannot be read"
		# The sessions that run are learned from the log. Its bytes may have
		# been counted already
		say(f"{self.s['state']} {why}: what the log has now is not counted")
		self.read()
		self.bytes = {}

	def save(self):
		v = {k: getattr(self, k) for k in ("ino", "pos", "day", "live", "bytes", "report", "caps")}
		new = self.s["state"] + ".new"
		try:
			with open(new, "w") as f:
				json.dump(v, f)
			os.replace(new, self.s["state"])
			self.fine("state")
			return True
		except OSError as e:
			self.trouble("state", f"not saved, and a restart would count again: {e}", 0)
			return False

	# ------------------------------------------------------------------
	# coturn's log

	def line(self, line):
		m = USAGE.fullmatch(line)
		if m:
			self.odd = None
			# What the session sent to its peers. Not what it received: that
			# has what anybody sent to its address, let through or not. And
			# a name with nothing sent may be one shown without its password
			n = int(m[3]) + PACKET * int(m[2])
			g = re.fullmatch(GAME, m[1])
			if g and n:
				g = g[2].decode()
				self.bytes[g] = self.bytes.get(g, 0) + n
			elif n:
				self.trouble("names", "bytes relayed for a user name that the service did not "
					"give: not counted", 0)
			return
		m = ALLOCATION.fullmatch(line)
		if m:
			g, sid = re.fullmatch(GAME, m[2]), m[3].decode()
			if m[1] == b"delete":
				self.live.pop(sid, None)
			elif g:
				self.live[sid] = [g[2].decode(), int(g[1])]
		elif STARTED.match(line):
			self.live = {} # the numbers begin again
		elif re.match(HEAD + rb"(peer usage|allocation (new|refreshed|delete))", line):
			if len(re.findall(HEAD, line)) > 1:
				return # one cut short by a full disk, and the next after it
			self.odd = time.monotonic()
			self.trouble("lines", "some are not as they should be: another version of coturn, "
				"which this does not count right?", 0)

	def lines(self):
		if os.fstat(self.f.fileno()).st_size < self.pos:
			self.pos = 0 # it was emptied
		self.f.seek(self.pos)
		for line in self.f:
			if not line.endswith(b"\n"):
				break
			self.pos += len(line)
			self.line(line)

	def read(self):
		"""Whether what is relayed is being counted"""
		path, old = self.s["log"], self.s["log"] + ".1"
		try:
			for p in (old, path) if not self.f and self.ino else ():
				if os.path.exists(p) and os.stat(p).st_ino == self.ino:
					self.f = open(p, "rb")
			if self.f:
				self.lines()
			if not os.path.exists(path):
				# When it was renamed, coturn makes a new one in a second
				raise Failed("coturn's log is not there: nothing is counted")
			if os.stat(path).st_ino != self.ino:
				if self.f:
					# coturn closes the old one before it makes the new
					self.lines()
					self.f.close()
				elif self.ino:
					say("The log read last is gone: what it had after that is not counted")
				self.f = open(path, "rb")
				self.ino, self.pos = os.fstat(self.f.fileno()).st_ino, 0
				self.lines()
			if os.path.exists(old):
				if self.save(): # that it has been read
					os.unlink(old)
			elif self.pos >= self.s["log_mb"] * MB or self.day != self.today():
				os.rename(path, old)
				self.day = self.today()
			v = os.statvfs(os.path.dirname(path) or ".") # just renamed, it is not there
			if v.f_bavail * v.f_frsize < MB:
				raise Failed("its disk is full: what coturn cannot write is not counted")
			self.fine("log")
			# For an hour, as with no relay nothing may come that puts it right
			return self.odd is None or time.monotonic() - self.odd > 3600
		except (OSError, Failed) as e:
			self.trouble("log", str(e), 60)
			return False

	# ------------------------------------------------------------------
	# The service

	def post(self, ok):
		u = self.s["url"]
		c = (http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection)(
			u.hostname, u.port, timeout=10)
		try:
			# Not urllib: no redirect takes the key elsewhere, and no proxy
			c.request("POST", u.path.rstrip("/") + "/v1/relay/usage", json.dumps({**self.report, "ok": ok}),
				{"Authorization": "Bearer " + self.s["relay_key"], "Content-Type": "application/json"})
			r = c.getresponse()
			b = r.read(4 * MB)
		finally:
			c.close()
		if r.status != 200:
			raise Failed(f"it answers {r.status}" + (", relay_key is not its" if r.status == 403 else ""))
		v = json.loads(b)
		cut, caps = (v.get("cut"), v.get("caps")) if isinstance(v, dict) else (0, 0)
		if cut != "all" and not isinstance(cut, list) or not isinstance(caps, dict):
			raise Failed("its answer is not one")
		for k in self.caps:
			if type(caps.get(k)) is int:
				self.caps[k] = caps[k]
		return cut

	def over(self):
		"""Whom to cut when the service does not answer: by its last caps,
		what has gathered since. New relaying is not stopped otherwise: with
		the service down nobody gets a new credential, and a game that runs
		has done nothing wrong"""
		n = dict(self.bytes)
		for u in self.report["use"]:
			n[u["game"]] = n.get(u["game"], 0) + u["bytes"]
		if sum(n.values()) >= self.caps["relay_mb_day"] * MB:
			return "all"
		return [g for g in n if n[g] >= self.caps["relay_game_mb_day"] * MB]

	def end(self, ends):
		"""Whether these sessions, or with none any, can be ended"""
		try:
			self.cli.open()
			for s in ends:
				self.cli.ask("cs " + s)
			if ends:
				say(f"Ended {len(ends)} sessions of " + ", ".join(sorted({self.live.pop(s)[0][:6]
					for s in ends})[:20]))
			self.fine("coturn")
			return True
		except (OSError, Failed) as e:
			self.cli.close()
			self.trouble("coturn", f"its command line: {e}. No session can be ended", 60)
			return False

	def turn(self):
		# In every report, those with no bytes too: when it is false for 3
		# minutes, or none comes, the service gives no new credentials
		ok = self.read()
		ok = self.end([]) and ok
		if not self.report:
			# With no bytes too, so that the service cuts those that came
			# back after a cut, or are over by another game of their host's
			now = list(dict.fromkeys([*self.bytes, *(g for g, _ in self.live.values())]))[:MAX_GAMES]
			self.report = {"report": secrets.token_hex(16),
				"use": [{"game": g, "bytes": self.bytes.pop(g, 0)} for g in now]}
		ok = self.save() and ok
		try:
			cut = self.post(ok)
			self.report = None
			self.save()
			self.fine("service")
		except (OSError, http.client.HTTPException, ValueError, Failed) as e:
			self.trouble("service", f"{e or type(e).__name__}. What is relayed is counted and "
				"reported later, and the last caps hold")
			cut = self.over()
		# coturn itself lets a session go on after its credential's expiry
		ends = [s for s, (g, until) in self.live.items() if cut == "all" or g in cut or until < time.time()]
		if ends:
			self.end(ends)

	def run(self):
		while True:
			began = time.monotonic()
			self.turn()
			time.sleep(max(0, began + self.s["every"] - time.monotonic()))


if __name__ == "__main__":
	os.umask(0o077) # the state has the games' ids
	if len(sys.argv) != 2:
		sys.exit("Usage: relay_helper.py <settings.json>")
	try:
		s = settings(sys.argv[1])
	except (OSError, ValueError, Failed) as e:
		sys.exit(f"{sys.argv[1]}: {e}")
	try:
		Helper(s).run()
	except KeyboardInterrupt:
		pass
