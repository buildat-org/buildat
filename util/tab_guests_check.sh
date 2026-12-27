#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~6 min (2026-12-26)
# covers: builtin/network/network_web.cpp builtin/accounts/accounts_web.cpp builtin/accounts/invite_link.h builtin/accounts/names.h src/server/web/pre.js src/impl/packet_stream.cpp util/tab_guests.js util/raw_client.py
# [TAB_HOST] Workbench's server built for the web, run by node with guests
# beside the page's own client (util/tab_guests.js gives each a port), by
# bare connections (raw_client.py):
#   1. Nobody gets in before the page hosts, or while the page's client is
#      not in the game; hosting off drops them all.
#   2. The page's client is the admin, whoever came first, and is again when
#      it reconnects with the guests staying; a guest gets neither that name,
#      in any case and at any time, nor its rights.
#   3. The invite link: a name and the secret; back by the token; ten new
#      names an hour from one address; a new link's token and game id are
#      new, the id made of the token; ended, nobody new is in. Over a restart
#      the link and the guests stay, but for one whose name is the player's
#      now.
#   4. Broken, huge, silent, slow, nameless and too many guests: each is
#      dropped alone, with its reason logged, and what a nameless one sends
#      beyond a join is not heard. Four guests of one address, no fifth.
#      Six that send all they can, of packets no module gets among others:
#      dropped, their address not let in for a while, a guest in the game
#      answered and the ticks on time meanwhile.
#      Guests that fill what may wait of them and go, a hundred at once: not
#      kept. A server frozen for longer than a guest's clocks drops none.
#   5. A native client as the page's, and one as a guest by the link: both in
#      the game (needs a display).
#   6. The page itself (index.html), in Chrome: no guest before it hosts;
#      hosting, a link made in the pause menu's window is told to it, and a
#      guest by the interface a data channel gets is in by it and dropped as
#      the hosting ends; the server stopped, the guests' channels closed and
#      no more let in (needs Chrome and web/).
# The last line says which of 5 and 6 were not run.
# simplified: not tried: 16 MiB waiting for one guest, 64 MiB not taken by the
# page's own client, 4 MiB of one guest's at the modules at once, no memory
# left; and that a package's page (index.html) does not host, only that its
# server does not (pre.js)
# Needs web/local/workbench/ from util/build_web_server.sh workbench, and node.
#   util/tab_guests_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
js="$here/web/local/workbench/buildat_server.js"
[ -f "$js" ] || skip "no $js: run util/build_web_server.sh workbench"
command -v node > /dev/null || skip "no node"
check_build web_server workbench
not_run=
check_tmp tab_guests; t=$CHECK_TMP
cat > "$t/run.py" <<'P'
import base64, hashlib, json, os, re, signal, socket, struct, subprocess, sys, threading, time, traceback
here, js, t = sys.argv[1:4]
sys.path.insert(0, here + "/util")
import raw_client
from raw_client import Raw, strs, until

class Tab: # the page: its server, and what it says
	def __init__(self, log, **env):
		self.log = f"{t}/{log}.log"
		self.p = subprocess.Popen(["timeout", "600", "node", here + "/util/tab_guests.js", js,
			"--unconfined", "-l", "3", "-m", "/buildat/apps/workbench", "-S", "/buildat",
			"-U", "/urho", "-D", "/user", "-C", "/cache", "-u", "launcher=1"],
			stdin=subprocess.PIPE, stdout=open(self.log, "w"), stderr=subprocess.STDOUT,
			env=dict(os.environ, BUILDAT_WORKBENCH_PROJECT="world", TAB_USER=t + "/user", **env))
		self.page, self.guest, self.stuck = map(int, self.wait(
			r"tab: ports (\d+) (\d+) (\d+)", 60).groups())
		self.wait("the page's stream its one peer", 60)
	def text(self):
		return open(self.log, errors="replace").read()
	def wait(self, what, secs=20, n=1):
		def f():
			assert self.p.poll() is None, "the server is gone"
			m = list(re.finditer(what, self.text()))
			return len(m) >= n and m[n - 1]
		return until(f, what, secs)
	def count(self, what):
		return len(re.findall(what, self.text()))
	def say(self, line):
		self.p.stdin.write((line + "\n").encode())
		self.p.stdin.flush()
	def link(self): # what the page was told last
		return json.loads(re.findall("tab: link (.*)", self.text())[-1])
	def stop(self):
		self.say("stop")
		assert self.p.wait(30) == 0, "the server's exit"

def fresh(): # an address no other guest has
	fresh.n += 1
	return f"127.0.1.{fresh.n}"
fresh.n = 0
def guest(port, src=None, **kw): # a connection from another address
	real = socket.create_connection
	raw_client.socket.create_connection = lambda a, s: real(a, s, (src or fresh(), 0))
	try:
		return Raw(port, **kw)
	finally:
		raw_client.socket.create_connection = real
def invited(name, secret, token="", src=None):
	g = guest(tab.guest, src)
	g.invited(name, secret, token)
	return [g] + g.result()
def gone(c, what="dropped", secs=20): # why, "" for no word
	end = time.time() + secs
	c.s.settimeout(1)
	while time.time() < end:
		try:
			c.read()
		except socket.timeout:
			pass
		except (AssertionError, OSError):
			return next((d[1:].decode() for n, d in c.got if n == "network:goodbye"), "")
	raise AssertionError("not " + what)
def host_in(name="Host"):
	h = Raw(tab.page)
	h.send("accounts:login", b"\1\2" + strs(name, "", "", "") + b"\0" + strs("", "") + b"\0\0")
	err, _, got = h.result()
	assert not err and got == "Host", (err, got)
	return h
def ask(op, name=""):
	host.send("accounts:invite_link", {"op": op, "name": name})
	return json.loads(host.wait("accounts:invite_link"))
def game_of(token):
	return base64.b32encode(hashlib.sha256(b"buildat-tab-game\0" + token.encode()).digest())[:26].decode()
def edits(c): # whether its edit is taken
	yes, no = " is in edit mode", "An edit \\(mode\\) by peer \\d+ refused: no edit rights"
	was = tab.count(yes), tab.count(no)
	c.send("kit:edit", {"op": "mode", "on": True})
	until(lambda: (tab.count(yes), tab.count(no)) != was, "the edit's answer")
	c.send("kit:edit", {"op": "mode", "on": False})
	return tab.count(yes) > was[0]

failed = []
def late(*a):
	raise AssertionError("not done in 160 s")
signal.signal(signal.SIGALRM, late)
def step(f): # each on its own, so that all that is wrong is said
	signal.alarm(160)
	try:
		f()
		print("ok: " + f.__doc__, flush=True)
	except BaseException as e:
		traceback.print_exc()
		failed.append(f.__name__)
		print(f"FAILED {f.__name__}: {str(e)[:300] or type(e).__name__}", flush=True)

tab = Tab("a")
host = ann = chatty = None
link, token = {}, {}

@step
def closed():
	"nobody in before the page hosts, or before its player is in the game"
	h = Raw(tab.page)
	h.send("accounts:invite_link", {"op": "new"})
	assert "accounts:invite_link" not in h.quiet(), "invite links offered"
	h.s.close()
	tab.wait("Client 1 from the page disconnected")
	gone(guest(tab.guest, join=None))
	assert tab.count("a guest's stream opened") == 0, "a guest before the page hosts"
	tab.say("host on")
	tab.wait("tab: link null")
	for name in "Host", "Eve":
		g = guest(tab.guest, join=None)
		g.send("accounts:login", b"\1\2" + strs(name, "", "", "") + b"\0" + strs("", "") + b"\0\0")
		why = gone(g)
		assert why.startswith("The host is not in the game"), why

@step
def first():
	"the page's client the admin after guests came first; the link's game id made of its token"
	global host, link
	host = host_in()
	host.wait("main:account")
	i = ask("new")
	tab.wait('tab: link {"')
	link = tab.link()
	assert link["secret"] == i["secret"] and len(i["secret"]) == 26, (link, i)
	assert re.fullmatch("[A-Za-z0-9_-]{43}", link["token"]), link
	assert i["tab"] == link["game"] == game_of(link["token"]), (link, i)
	assert edits(host), "the host may not edit"

@step
def joins():
	"a guest in by a name and the link, in the game with no rights"
	global ann, chatty
	chatty = guest(tab.guest) # there, and never joins: see slow()
	def talk():
		try:
			while True:
				chatty.send("network:keepalive")
				time.sleep(1)
		except OSError:
			pass
	threading.Thread(target=talk, daemon=True).start()
	ann, err, token["Ann"], name = invited("Ann", link["secret"])
	assert not err and token["Ann"] and name == "Ann", (err, name)
	assert ann.wait("main:account") == b"guest"
	assert not edits(ann), "a guest edits"
	ann.send("accounts:admin", b"\1" + strs("level", "Ann", "100") + b"\1")
	for op in "get", "new", "end":
		ann.send("accounts:invite_link", {"op": op})
	ann.send("world_menu:create", {"name": "theirs"})
	ann.send("world_menu:delete", {"name": "world"})
	seen = ann.quiet()
	assert not {"accounts:invite_link", "accounts:users", "accounts:admin_result"} & set(seen), seen
	assert ask("get")["secret"] == link["secret"], "a guest changed the link"
	tab.wait("world_menu:create from peer \\d+ ignored")
	tab.wait("world_menu:delete from peer \\d+ ignored")
	_, err, _, _ = invited("Eve", "A" * 26)
	assert err.startswith("This invite link is not valid any more"), err

@step
def names():
	"the player's name no guest's, in any case, nor a guest's another's"
	for name in "Host", "host", "hOST", "ann", "guest7":
		_, err, _, _ = invited(name, link["secret"])
		assert err == f"The name {name} is taken: pick another one", (name, err)
	g = guest(tab.guest)
	g.login("Host", "x")
	assert g.result()[0].startswith("This game is played in a browser"), "a guest's login"
	n = tab.count("A guest by the invite link from \\S+ refused")
	for i in range(20):
		g.invited("Host", link["secret"])
		err = g.result()[0]
		assert err.startswith("The name Host is taken" if i < 5 else "Too many failed attempts"), (i, err)
	assert tab.count("A guest by the invite link from \\S+ refused") == n + 5, "more than 5 lines"

@step
def reconnect():
	"the page's client reconnects as the admin, the guests staying; nobody in or up meanwhile"
	global host
	host.s.close()
	tab.wait("Client \\d+ from the page disconnected", n=2)
	for name in "Host", "host", "Eve":
		why = gone(guest(tab.guest, join=None))
		assert why.startswith("The host is not in the game"), why
	h = Raw(tab.page) # (there, not joined yet)
	for name in "Host", "HOST", "Eve":
		_, err, _, _ = invited(name, link["secret"])
		assert err.startswith("The host is not in the game"), (name, err)
	assert not edits(ann), "a guest edits while the host is away"
	ann.send("accounts:invite_link", {"op": "get"})
	assert "accounts:invite_link" not in ann.quiet()
	h.s.close()
	tab.wait("Client \\d+ from the page disconnected", n=3)
	host = host_in("Other") # (named once)
	host.wait("main:account")
	assert edits(host) and not edits(ann), "the rights after a reconnect"
	assert ask("get")["guests"] == [{"name": "Ann", "here": True}]

@step
def returns():
	"a guest back by the token, twice at once too; removed, the name is a new guest's"
	a, b = guest(tab.guest), guest(tab.guest)
	a.quiet(), b.quiet()
	a.invited("Ann", "", token["Ann"])
	b.invited("Ann", "", token["Ann"])
	errs = sorted([a.result()[0], b.result()[0]])
	assert errs[0] == "" and errs[1] in ("", "Ann has joined from another window"), errs
	gone(ann, "the older Ann gone")
	ask("remove", "Ann")
	until(lambda: ask("get")["guests"] == [], "Ann removed")
	_, err, _, _ = invited("Ann", "", token["Ann"])
	assert err.startswith("This invite link is not valid any more"), err

@step
def many_names():
	"ten new names an hour from an address, another's taken"
	for i in range(11):
		g, err, _, _ = invited(f"n{i}", link["secret"], src="127.0.0.7")
		assert err.startswith("Too many new names") if i == 10 else not err, (i, err)
		g.s.close()
	g, err, _, _ = invited("m0", link["secret"], src="127.0.0.8")
	assert not err, err
	g.s.close()

def hello():
	v = b"0.8.0"
	b = struct.pack("<IIQ", 1, 1, len(v)) + v + struct.pack("<IQ", 2, 0)
	return struct.pack("<HBI", 2, 0, 4 + len(b)) + b"\1\1\0" + bytes([len(b)]) + b
def plain(data=b"", port=None, src=None): # no client at all
	s = socket.create_connection(("127.0.0.1", port or tab.guest), 10, (src or fresh(), 0))
	if data:
		s.sendall(data)
	c = Raw.__new__(Raw)
	c.s, c.ws, c.raw, c.buf, c.ids, c.names, c.got = s, None, b"", b"", {}, {0: ""}, []
	return c
def packet(kind, data, size=None):
	return struct.pack("<HBI", kind, 0, len(data) if size is None else size) + data

@step
def broken():
	"broken and huge input drops the guest that sent it, and no other"
	bob, err, _, _ = invited("Bob", link["secret"], src="127.0.0.9")
	assert not err, err
	deep = b'{"secret":' * 45
	for what, why, sends in (
		("random bytes", "", lambda c: c.s.sendall(bytes(range(255, 0, -1)) * 40)),
		("no hello first", "before a hello", lambda c: c.s.sendall(packet(0, struct.pack("<HI", 100, 1) + b"x") + packet(100, b""))),
		("a packet over 1 MiB", "", lambda c: c.s.sendall(hello() + packet(0, b"", (1 << 20) + 1))),
		("4 GiB said", "", lambda c: c.s.sendall(hello() + packet(0, b"", 0xffffffff))),
		("fragments over 1 MiB", "fragment of", lambda c: c.s.sendall(hello() + packet(1, struct.pack("<IHHHB", 1, 0, 65535, 1, 0)))),
		("unknown type", "", lambda c: c.s.sendall(hello() + packet(999, b""))),
		# (not what a stream that cannot be read throws)
		("a hello of 2^64 bytes", "its input failed: (?!A |Packet )", lambda c: c.s.sendall(packet(2, b"\1\1\0\x10" + struct.pack("<IIQ", 1, 1, (1 << 64) - 16)))),
	):
		n = tab.count("; dropping it")
		c = plain()
		sends(c)
		gone(c, what + " dropped")
		tab.wait("Client \\d+: .*" + why + ".*; dropping it", n=1)
		until(lambda: tab.count("; dropping it") == n + 1, what + " logged")
	# A message of 5 MiB: over what may wait
	c = guest(tab.guest, join=None)
	c.wait(2)
	tab.say("big")
	gone(c, "over 4 MiB dropped")
	tab.wait("over 4194304 bytes from it not read yet; dropping it")
	# Empty messages cost no bytes and count all the same; told why, and its
	# address is not let in for 10 s (see frozen())
	n = tab.count("it sends more than a guest may; dropping it")
	c = guest(tab.guest, "127.0.4.1", join=None)
	c.wait(2) # (one with no hello yet is told nothing)
	tab.say("empty")
	assert gone(c, "empty messages dropped") == "The game dropped this client: it sends more than a guest may"
	until(lambda: tab.count("it sends more than a guest may; dropping it") == n + 1, "logged")
	n = tab.count("a guest's stream opened")
	gone(plain(hello(), src="127.0.4.1"), "refused", 5)
	assert tab.count("a guest's stream opened") == n, "a flooder in again at once"
	# What comes after a guest's close is nobody's
	n = tab.count("a guest's stream opened"), tab.count("Client \\d+ from tab-\\S+ disconnected"), tab.count("dropping it")
	c = guest(tab.guest, join=None)
	c.wait(2)
	tab.say("late")
	tab.wait("tab: late ones sent")
	until(lambda: tab.count("Client \\d+ from tab-\\S+ disconnected") == n[1] + 1, "it left")
	bob.quiet()
	assert (tab.count("a guest's stream opened"), tab.count("dropping it")) == (n[0] + 1, n[2]), "heard after its close"
	# Well-formed packets with nonsense in them are answered or ignored
	c = guest(tab.guest)
	for name in "accounts:login", "accounts:invited", "accounts:invite_link", "accounts:open_lan", \
			"accounts:logout", "network:sync", "network:backlog", "core:request_files":
		for d in b"", b"\xff" * 300, deep, b"[" * 400, b'{"name":{"name":1}}':
			c.send(name, d)
	c.s.sendall(b"".join(packet(c.ids["network:backlog"], b"9" * 10) for i in range(20000)))
	c.quiet()
	bob.quiet()
	bob.s.close()

@step
def nameless():
	"what a nameless guest sends beyond a join is not heard"
	c = guest(tab.guest)
	c.send("kit:edit", {"op": "mode", "on": True})
	c.send("world_menu:create", {"name": "theirs"})
	n = tab.count("from peer \\d+ ignored|refused: no edit rights")
	c.quiet()
	tab.wait("Client \\d+: a packet before it has joined, dropped")
	assert edits(host) # (behind it in Kit's queue)
	assert tab.count("from peer \\d+ ignored|refused: no edit rights") == n, "heard"

@step
def flood():
	"guests that send all they can, whatever it is, are dropped, a guest in the game answered and the ticks on time meanwhile; a hundred that fill their room and go are not kept"
	bob, err, _, _ = invited("Bo", link["secret"])
	assert not err, err
	define = lambda n, name: packet(0, struct.pack("<HI", n, len(name)) + name)
	kinds = {
		"definitions": packet(0, b"") + define(100, b"x"),
		"definitions again": define(101, b"kit:edit"),
		"fragments of nothing": packet(1, struct.pack("<IHHHB", 1, 1, 1, 1, 0)),
		"packets of nobody's": packet(100, b""), "packets before a name": packet(101, b""),
		"backlogs": packet(102, b"1"),
	}
	ends, on = {k: 0 for k in kinds}, True
	def send(kind, src): # (under what may wait of it, else that ends it first)
		data = kinds[kind] * ((3 << 20) // len(kinds[kind])) + packet(103, b"1")
		while on:
			try:
				c = plain(hello() + define(100, b"x") + define(101, b"kit:edit") + define(102, b"network:backlog") + define(103, b"network:sync"), src=src)
				while on:
					c.s.sendall(data)
					c.wait("network:sync")
			except (AssertionError, OSError):
				ends[kind] += 1
				time.sleep(.05) # (its address is refused for a while)
	lines = lambda: re.findall(r"network: (\S+) ticks/s, (\S+) ms the longest;.* memory (\d+) MiB", tab.text())
	was = len(lines())
	until(lambda: len(lines()) > was, "the ticks said", 15)
	base = lines()[-1]
	threads = [threading.Thread(target=send, args=(k, f"127.0.2.{1 + i // 4}"), daemon=True) for i, k in enumerate(kinds)]
	for th in threads:
		th.start()
	worst = 0
	try: # (over one whole count of the ticks)
		while len(lines()) < was + 3:
			t0 = time.time()
			bob.quiet()
			worst = max(worst, time.time() - t0)
	finally:
		on = False
	for th in threads:
		th.join()
	now = lines()[-1]
	print(f"  flooded: {now[0]} ticks/s, {now[1]} ms the longest (before: {base[0]}, {base[1]}); a guest answered in {worst * 1000:.0f} ms at most; dropped: {ends}", flush=True)
	assert all(ends.values()), ends
	assert tab.count("it sends more than a guest may; dropping it") >= len(kinds), "not dropped"
	assert float(now[0]) > 0.8 * float(base[0]) and float(now[1]) < 500 and worst < 1, "the game waited"
	# At once: 100 times 3 MiB, of guests gone before they were heard
	was = len(lines())
	tab.say("churn")
	tab.wait("tab: churned", 30)
	until(lambda: len(lines()) > was, "the memory said", 15)
	grew = int(lines()[-1][2]) - int(now[2])
	assert grew <= 64, f"the memory grew {grew} MiB"
	# Of what each may have at the modules: 3000 syncs, answered a tick later
	c = guest(tab.guest, join=None)
	c.send("network:sync", b"0")
	c.s.sendall(packet(c.ids["network:sync"], b"1") * 3000)
	m = tab.wait(r"network: guest \d+: \d+ bytes in, (?!\d\b|\d\d\b)(\d+) packets at the modules at most", 15)
	assert int(m.group(1)) < 150, m.group(0)
	bob.quiet()

@step
def frozen():
	"a server that did not run for 11 s drops no guest for it"
	sam, err, _, _ = invited("Sy", link["secret"])
	assert not err, err
	n = tab.count("dropping it")
	new = plain()
	until(lambda: tab.count("a guest's stream opened, tab-127-0-1-%d\\b" % fresh.n), "in")
	pid = int(subprocess.check_output(["pgrep", "-P", str(tab.p.pid)]))
	os.kill(pid, signal.SIGSTOP)
	try:
		time.sleep(11) # (over the 10 s a hello may take)
	finally:
		os.kill(pid, signal.SIGCONT)
	sam.quiet() # (an event's round trip: the ticks go on)
	time.sleep(.2)
	new.s.sendall(hello())
	new.send("accounts:get_hello")
	new.wait("accounts:hello")
	assert tab.count("dropping it") == n, "a guest dropped"
	plain(hello(), src="127.0.4.1").wait(2) # broken()'s flooder, over 10 s ago

@step
def slots():
	"four guests of one address, no fifth; another's in"
	four = [plain(hello(), src="127.0.3.1") for i in range(4)]
	for c in four:
		c.wait(2)
	gone(plain(hello(), src="127.0.3.1"), "the fifth dropped", 5)
	n = tab.count("Client \\d+ from tab-\\S+ disconnected")
	four.append(plain(hello()))
	four[-1].wait(2)
	for c in four:
		c.s.close()
	until(lambda: tab.count("Client \\d+ from tab-\\S+ disconnected") >= n + 5, "their places free")

@step
def slow():
	"silent, nameless and stuck guests dropped by their clocks; the ninth at once"
	silent = plain() # sends nothing at all
	quiet = plain(hello()) # a hello, and no more
	# (chatty, there since joins(), never joins)
	stuck = plain(hello(), tab.stuck) # takes nothing
	sam, err, _, _ = invited("Sam", link["secret"], src="127.0.0.10")
	assert not err, err
	more = [plain() for i in range(3)]
	ninth = plain()
	gone(ninth, "the ninth dropped", 5)
	for c in more:
		c.s.close()
	alive = True
	def talk():
		while alive:
			for c in sam, stuck:
				try:
					c.send("network:keepalive")
				except OSError:
					pass
			time.sleep(1)
	threading.Thread(target=talk, daemon=True).start()
	try:
		tab.wait("Client \\d+: no hello; dropping it", 14)
		tab.wait("it has taken nothing in 30 s; dropping it", 36)
		tab.wait("nothing from it in 60 s; dropping it", 40)
		tab.wait("it has not joined in time; dropping it", 90)
	finally:
		alive = False
	for c in silent, quiet:
		gone(c)
	assert gone(chatty) == "The game dropped this client: it has not joined in time"
	sam.quiet()
	sam.s.close()
	assert not tab.count("tab: BAD"), "more in the page than it has room for"

@step
def new_link():
	"a new link: a new token and id, the old secret dead; ended, nobody new in, a guest there stays"
	global link
	old = link
	dan, err, _, _ = invited("Dan", old["secret"], src="127.0.0.11")
	assert not err, err
	i = ask("new")
	until(lambda: tab.link() != old, "the page told")
	link = tab.link()
	assert link["secret"] == i["secret"] and i["tab"] == link["game"] == game_of(link["token"])
	assert link["name"] == old["name"] == "world", link
	assert not any(old[k] == link[k] for k in ("token", "game", "secret")), (old, link)
	assert [g["name"] for g in i["guests"]] == ["Dan"], i
	_, err, _, _ = invited("Eve", old["secret"])
	assert err.startswith("This invite link is not valid any more"), err
	i = ask("end")
	assert i["secret"] == "" and i["tab"] == "", i
	until(lambda: tab.link() is None, "the page told of the end")
	why = gone(guest(tab.guest, join=None))
	assert why.startswith("The host is not in the game, or takes no guests"), why
	dan.quiet()
	ask("new")
	until(lambda: tab.link(), "a link again")
	link = tab.link()

@step
def off():
	"hosting off drops the guests, and not the page's client"
	global link
	for name in "Cat", "Kim":
		g, err, token[name], _ = invited(name, link["secret"], src="127.0.0.12")
		assert not err, err
		g.s.close()
	g, err, _, _ = invited("Lee", link["secret"], src="127.0.0.12")
	assert not err, err
	tab.say("host off")
	assert gone(g) == "The host does not share the game any more"
	opened = tab.count("a guest's stream opened")
	gone(guest(tab.guest, join=None))
	assert tab.count("a guest's stream opened") == opened, "a guest after hosting ended"
	host.quiet()
	assert edits(host)
	# The engine's server for packages takes no guests, whatever its page says
	n = tab.count("tab: link")
	tab.say("package")
	tab.say("host on")
	plain(hello())
	host.quiet()
	assert (tab.count("a guest's stream opened"), tab.count("tab: link")) == (opened, n), "a package's server hosts"
	tab.stop()

# The player is named by the page now, by a guest's name
@step
def restart():
	"after a restart the same link, guests back; not the one whose name the player took, nor one by the name they had"
	global tab
	tab = Tab("b", BUILDAT_LOCAL_NAME="cat")
	tab.wait("The guest Cat's place is given up")
	tab.say("host on")
	tab.wait('tab: link {"')
	until(lambda: tab.link() == link, "the same link, with the name of the game that opened")
	h = Raw(tab.page, join=b"main/init.lua")
	for t_ in token["Cat"], "":
		_, err, _, _ = invited("Cat", link["secret"], t_)
		assert err == "The name Cat is taken: pick another one", err
	for name in "Host", "hOST":
		_, err, _, _ = invited(name, link["secret"])
		assert err == f"The name {name} is taken: pick another one", err
	g, err, _, name = invited("Kim", "", token["Kim"])
	assert not err and name == "Kim", err
	assert edits(h) and not edits(g)
	tab.stop()

def native():
	"native clients as the page's, and as a guest by the link with a name typed: both in the game"
	global tab
	tab = Tab("c", BUILDAT_LOCAL_NAME="Host")
	tab.say("host on")
	tab.wait('tab: link {"')
	def client(name, to, cmds):
		with open(f"{t}/{name}.cmds", "w") as f:
			f.write(cmds)
		return subprocess.Popen(["timeout", "90", "bin/buildat", "-w", "640x400", "-l", "3",
			"-o", "sound_mute=1", "-C", f"{t}/{name}.cache", "-D", f"{t}/{name}.user", "-s", to,
			"-c", f"@{t}/{name}.cmds"], cwd=here + "/Build",
			stdout=open(f"{t}/{name}.log", "w"), stderr=subprocess.STDOUT)
	h = client("host", f"127.0.0.1:{tab.page}",
		"wait_log_any 60000 player physics enabled\nwait_log 80000 never\n")
	try:
		tab.wait("Host joined world as entity", 60)
		c = client("nat", f"http://127.0.0.1:{tab.guest}/#invite={link['secret']}",
			"wait_log 60000 accounts: the invited guest's name asked\nframes 3\ntext Nat\n"
			"frames 2\nclick Button \"Join\"\nwait_log 10000 Joined as Nat\n"
			"wait_log_any 60000 player physics enabled\nsync 5000\nquit\n")
		assert c.wait(90) == 0, f"the guest's client ({t}/nat.log)"
		assert h.poll() is None, f"the host's client ({t}/host.log)"
	finally:
		h.kill()
	tab.wait("Nat joined world as entity")
	assert not tab.count("tab: BAD"), "more in the page than it has room for"
	tab.stop()
if os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"):
	step(native)
if tab.p.poll() is None:
	tab.p.kill()
sys.exit(1 if failed else 0)
P
python3 -I "$t/run.py" "$here" "$js" "$t" 2> "$t/run.err"  ||
	fail "$(grep -v '^ ' "$t/run.err" | tail -1) ($t/run.err, $t/a.log, $t/b.log)"
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || not_run="the native clients (no display)"
verdict="PASS: guests in a page's own server: in by the link alone and with no rights, the page's player the admin through a reconnect and a restart, bad guests dropped alone"

# 6
if ! command -v "${CHROME:-google-chrome}" > /dev/null || [ ! -f "$here/web/buildat.wasm" ]; then
	echo "$verdict. NOT RUN: ${not_run:+$not_run, }the page (no Chrome or web/)"
	exit 0
fi
cd "$here/Build"
BUILDAT_LUANTI_LIST=http://127.0.0.1:9 start_server "$t/play.log" \
		"STATUS Listening" 120 auto bin/buildat_server -m ../apps/play \
		-D "$t/play" -C "$t/play.cache" -W "$here/web" -l 3 ||
	fail "the page's server ($t/play.log)"
CHECK_PIDS+=($SERVER_PID)
python3 -I - > "$t/steps.json" <<'P'
import json
host = """(function(){
	// (the page's own part, util/tab_host_check.sh's, put aside)
	Module.buildatTabHost = () => null;
	const p = Module.buildatPipe;
	p.on_host = null;
	p.host(false);
	const early = p.guest('early', {});
	p.on_host = l => { window.LINK = l; console.log('tab: link ' + (l ? 'made' : l)); };
	p.host(true);
	return 'a guest before hosting: ' + early;
})()"""
# A client's first packets, by hand: core:hello, accounts:invited defined, sent
guest = """(function(){
	const u = new TextEncoder(), all = [];
	const n = (v, bytes) => { for(let i = 0; i < bytes; i++) all.push(Math.floor(v / 2 ** (8 * i)) & 255); };
	const packet = (type, body) => { n(type, 2); n(0, 1); n(body.length, 4); all.push(...body); };
	const name = 'accounts:invited';
	packet(2, [1, 1, 0, 33, 1, 0, 0, 0, 1, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, ...u.encode('0.8.0'),
		2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
	packet(0, [100, 0, name.length, 0, 0, 0, ...u.encode(name)]);
	packet(100, [...u.encode(JSON.stringify({name: 'Ann', secret: LINK.secret, token: ''}))]);
	let got = '', most = 0, said = false;
	const g = Module.buildatPipe.guest('friend', {
		data: d => {
			got += new TextDecoder('latin1').decode(d);
			most = Math.max(most, d.length);
			if(!said && got.includes('accounts:login_result')){
				said = true;
				console.log('tab: the guest is answered, messages of ' + (most <= 16384 ? '16 KiB at most' : most));
			}
		},
		buffered: () => 0,
		close: () => console.log('tab: the guest dropped: ' + got.includes('does not share the game any more')),
	});
	g.data(new Uint8Array(all));
	return 'a guest while hosting: ' + (g !== null);
})()"""
off = "(function(){ const p = Module.buildatPipe; p.host(false); return 'a guest after: ' + p.guest('late', {}); })()"
# Hosting again: one whose channel gives what is no bytes is ended, and the
# server stopped, the other is
again = """(function(){
	const p = Module.buildatPipe;
	p.host(true);
	const one = name => p.guest(name, {data: () => {}, buffered: () => 0,
		close: () => console.log('tab: the ' + name + ' one closed')});
	one('odd').data('text');
	one('last');
	return 'hosting again';
})()"""
stop = """(function(){
	const p = Module.buildatPipe;
	p.restart();
	p.on_exit = () => console.log('tab: the server gone, a guest then: ' + p.guest('late', {}));
	return 'stopping';
})()"""
print(json.dumps([["nav", "${URL}"],
	["waitlog", "local: asking the player's name", 60], ["type", "tester"], ["key", "Enter"],
	["eval", host], ["waitlog", "tab: link null", 60],
	["waitlog", "world_menu: the list shown, 0 worlds", 120], ["frames", 5],
	["click", "Button", "New game..."],
	["waitlog", "world_menu: the name screen shown", 10], ["frames", 3],
	["click", "Button", "Create"], ["waitlog", "workbench: the mode settled: play", 240], ["frames", 5],
	["key", "Escape"], ["waitlog", "pause: the menu shown", 10], ["frames", 3],
	["click", "Button", "Invite friends..."],
	["waitlog", "accounts: the invite page: no link", 10], ["frames", 3],
	["click", "Button", "Make an invite link"], ["waitlog", "tab: link made", 10],
	["eval", guest], ["waitlog", "server: .*Ann joined from tab-friend as a guest by the invite link", 10],
	["waitlog", "tab: the guest is answered, messages of 16 KiB at most", 10],
	["eval", off], ["waitlog", "tab: the guest dropped: true", 10],
	["eval", again], ["waitlog", "tab: the odd one closed", 10], ["waitlog", "Client .* a guest's stream opened, tab-last", 10],
	["eval", stop], ["waitlog", "tab: the last one closed", 14], ["waitlog", "tab: link null", 5],
	["waitlog", "tab: the server gone, a guest then: null", 5]]))
P
WEB_DRIVE_URL="http://127.0.0.1:$SERVER_PORT/?local=workbench" \
	"$here/util/web_drive.sh" chrome workbench "$t/steps.json" "$t/web" > "$t/drive.log" 2>&1 ||
	{ tail -5 "$t/drive.log"; fail "the page's drive ($t/web/page.log)"; }
for what in "a guest before hosting: null" "a guest while hosting: true" "a guest after: null"; do
	grep -aq "eval: .*$what" "$t/drive.log" || fail "not \"$what\" ($t/drive.log)"
done
echo "ok: the page: no guest before it hosts or after; one in by the link while it does; the server gone, the guests' channels closed"
echo "$verdict${not_run:+. NOT RUN: $not_run}"
exit 0
