#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~3 min (2026-12-27)
# covers: src/client/web/tab_host.js src/client/web/index.html apps/tab_service/** builtin/network/network.cpp util/web_drive.js util/build_web_server.sh
# [TAB_HOST] A Workbench game in a tab with friends in it (doc/tab_host.txt),
# in headless browsers over loopback, with apps/tab_service and apps/play's
# server of its own:
#   1. a game made in the page; nothing asked of the service before the button
#   2. two friends in by the link, one on a phone and one in Firefox
#   3. a move of the host's and one of a friend's, seen by all three
#   4. a friend's reload: the same guest, their seat too
#   5. the host's tab hidden: the friends play on
#   6. the service away: the game goes on; a friend's page waits for it
#   7. the host's tab loaded again: the game, the link and the friends come back
#   8. a friend removed is told so, and not back by themselves; the link again lets them in
#   9. another secret: not answered, and the page says so
#   10. stopped, once it is asked: the friends are out and told so; the relay
#       only, where there is none; on again, the link is the same
#   11. a new link: the old one ends, those in the game stay
#   12. the relay only, where there is none
#   13. another tab of the same browser: only one hosts, and a copy not by itself
#   14. what a guest is told of each answer (a made-up service's)
#   15. another game opened in the tab: friends are let into it once the host
#       says so, and wait until then
#   16. a guest's page joins again by itself five times and no more, whatever
#       the host's server says as it goes
#   17. a guest's page that asks for more than the one channel, or sends more
#       than the server takes, is out: by the page too, where the server stands
#   18. the host's server gone: the page says why, and is not loaded again by itself
#
# Screenshots, kept with KEEP_TMP=1: $t/<page>/*.png
#   KEEP_TMP=1 util/tab_host_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
[ -f "$here/web/local/workbench/buildat_server.wasm" ] ||
	skip "no web/local/workbench (util/build_web_server.sh workbench)"
command -v "${CHROME:-google-chrome}" > /dev/null || skip "no Chrome"
command -v "${FIREFOX:-firefox}" > /dev/null || skip "no Firefox"
check_build
check_tmp tab_host; t=$CHECK_TMP
export BUILDAT_STARPORT_DEFAULT=https://127.0.0.1:9 BUILDAT_AITTA_DEFAULT=https://127.0.0.1:9 \
	BUILDAT_HEARTH_DEFAULT=https://127.0.0.1:9 BUILDAT_LUANTI_LIST=http://127.0.0.1:9
# The introduction service's port, which the page's server is told first
sport=$((31500 + RANDOM % 300))
while port_taken $sport; do sport=$((sport + 1)); done
export BUILDAT_CONNECT_DEFAULT=http://127.0.0.1:$sport
cd "$here/Build"
start_server "$t/play.log" "STATUS Listening" 120 auto bin/buildat_server \
		-m ../apps/play -D "$t/play" -C "$t/play.cache" -W "$here/web" -l 3 ||
	fail "the page's server ($t/play.log)"
CHECK_PIDS+=($SERVER_PID)
cp -a "$t/play.cache" "$t/service.cache" # (what it compiled is not compiled twice)
cat > "$t/run.py" <<'P'
import atexit, json, os, re, signal, subprocess, sys, time, urllib.request
here, t, play, sport = sys.argv[1:5]
URL = f"http://127.0.0.1:{play}/"
CHROME_ARGS = "--disable-features=WebRtcHideLocalIpsWithMdns" # (addresses as they are: no name asked of the network)

class Service:
	n = 0
	def start(self):
		self.n += 1
		self.log = f"{t}/service{self.n}.log"
		self.p = subprocess.Popen([here + "/Build/bin/buildat_server", "-m", here + "/apps/tab_service",
			"-A", "127.0.0.1", "-P", sport, "-D", t + "/service", "-C", t + "/service.cache", "-l", "3"],
			stdout=open(self.log, "w"), stderr=subprocess.STDOUT)
		until(self.stats, "the service up", 180)
	def stop(self):
		self.p.terminate()
		self.p.wait(20)
	def stats(self):
		assert self.p.poll() is None, "the service exited: " + self.log
		try:
			r = urllib.request.Request(f"http://127.0.0.1:{sport}/v1/stats", headers={"Authorization": "Bearer " + "s" * 16})
			return json.load(urllib.request.urlopen(r, timeout=5))
		except OSError:
			return None
	def set(self, **kv):
		os.makedirs(t + "/service/apps/tab_service", exist_ok=True)
		p = t + "/service/apps/tab_service/settings.json"
		with open(p + ".new", "w") as f:
			json.dump({"origins": [URL[:-1]], "stats_key": "s" * 16, **kv}, f)
		os.replace(p + ".new", p)

def until(f, what, secs=20):
	end = time.time() + secs
	while not (r := f()):
		assert time.time() < end, "never: " + what
		time.sleep(0.2)
	return r

class Page: # a browser of its own with one page, held through web_drive.js's "--steps -"
	all = []
	def __init__(self, name, browser="chrome", **env):
		self.name, self.out = name, f"{t}/{name}"
		self.p = subprocess.Popen([here + "/util/web_drive.sh", browser, "workbench", "-", self.out],
			stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open(f"{t}/{name}.err", "w"), text=True,
			env={**os.environ, "WEB_DRIVE_URL": URL, "WEB_DRIVE_CHROME_ARGS": CHROME_ARGS, **env})
		self.said = open(f"{t}/{name}.drive.log", "w")
		Page.all.append(self)
	def do(self, *step):
		self.p.stdin.write(json.dumps(step) + "\n")
		self.p.stdin.flush()
		l, threw = "", None
		while not l.startswith("step "):
			l = self.p.stdout.readline()
			self.said.write(l)
			self.said.flush()
			assert l, f"{self.name}: the drive ended ({t}/{self.name}.err)"
			if l.startswith("eval: threw"):
				threw = l[6:]
			elif l.startswith("eval: "):
				self.value = json.loads(l[6:]) if l[6:].strip() != "undefined" else None
		assert l.startswith("step ok") and not threw, f"{self.name}: {step}: {threw or l[13:].strip()} ({self.out}/page.log)"
	def log(self, re, secs=20):
		self.do("waitlog", re, secs)
	def click(self, *what):
		self.do("frames", 3)
		self.do("click", *what)
	def js(self, code):
		self.do("eval", code)
		return self.value
	def until(self, code, secs=20):
		self.do("until", code, secs)
	def shot(self, name):
		self.do("shot", f"{self.out}/{name}.png")
	def text(self): # the panel's
		return self.js("(function(){ var f = document.getElementById('tab'); return f.style.display === 'none' ? '' : "
			"f.innerText.replace(/\\s+/g, ' '); })()")
	def says(self, what, secs=20):
		self.until(f"document.getElementById('tab').innerText.replace(/\\s+/g, ' ').includes({json.dumps(what)})", secs)
	def press(self, what): # a button of the panel, where it is
		# (one that has just come takes no press)
		self.until("[...document.querySelectorAll('#tab button')].some(b => !b.disabled && b.textContent === %s)" % json.dumps(what))
		x, y = json.loads(self.js("(function(){ var b = [...document.querySelectorAll('#tab button')].find(b => b.textContent === %s);"
			" b.scrollIntoView({block: 'nearest'}); var r = b.getBoundingClientRect();"
			" return JSON.stringify([r.left + r.width / 2, r.top + r.height / 2]); })()" % json.dumps(what)))
		self.do("click", x, y)
	def seen(self, text, secs=20): # on the canvas
		self.do("until", "(function(){ if(Module.buildatFind == null){ var f = Module.buildatFound; Module.buildatFound = null;"
			" Module.buildatFind = %s; return !!f && (typeof f !== 'string' || f.includes(%s)); } return false; })()" %
			(json.dumps(f'click Text "{text}"'), json.dumps(f'Text "{text}" at')), secs)
	def join(self, link, name=None): # opens the link; a name: asked for it
		self.do("nav", link)
		if name:
			self.log("tab: guest: asked", 60)
			self.shot("asked")
			self.do("type", name)
			self.press("Join")
	def in_game(self, secs=120):
		self.log("tab: guest: the channel is open", secs)
		self.log("workbench: the mode settled: play", secs)
def step(what):
	print(f"{time.time() - began:5.1f} s  {what}", flush=True)
began = time.time()
sv = Service()
signal.signal(signal.SIGTERM, lambda *a: sys.exit(1))
atexit.register(lambda: sv.p.kill())
def cell(p, x, y): # a press on the board, where the camera has it; bob's is turned round
	s = -1 if p.name == "bob" else 1
	p.do("event", "kit_click_at %g 0.15 %g" % ((x - 4.5) * s, (y - 4.5) * s))
	p.do("frames", 4)
def gone(p, why): # out for good: the page's own dialog says why
	p.until("document.getElementById('status').innerText.includes(%s)" % json.dumps(why))
def again(p): # its button
	p.js("[...document.querySelectorAll('#status button')].find(b => b.textContent === 'Reconnect').click(), 0")
def turn(who, *pages): # all of them see it is
	for p in pages:
		p.seen(who.name + "'s turn", 60)
def move(p, a, b, then, *pages): # its man moved: the others see the turn after it
	turn(p, p, *pages)
	cell(p, *a)
	cell(p, *b)
	turn(then, then, p, *pages)

# The boxes made by Node's own HKDF and AES-GCM: a page seals to the same
# bytes, opens them, and opens none that is not what it should be
G, X = "A234567BCDEFGHIJKLMNOPQRST", "ABCDEFGHJKLMNPQRSTUVWXYZ23"
VECTORS = subprocess.run(["node", "-e", """
const c = require("crypto"), [G, X] = process.argv.slice(1), V = "buildat-tab/1 ";
const key = (salt, info) => Buffer.from(c.hkdfSync("sha256", X, salt, V + info, 32));
const seal = (k, kind, iv, v) => {
	const a = c.createCipheriv("aes-256-gcm", k, iv).setAAD(Buffer.from(V + kind + G));
	return Buffer.concat([a.update(JSON.stringify(v)), a.final(), a.getAuthTag()]);
};
const ng = Buffer.alloc(16, 1), nh = Buffer.alloc(16, 2), iv = Buffer.alloc(12, 3), n = Buffer.alloc(12);
n[11] = 7;
const k0 = key(G, "knock"), both = Buffer.concat([ng, nh]);
console.log(JSON.stringify([
	Buffer.concat([iv, seal(k0, "knock", iv, {n: "x"})]), Buffer.concat([iv, seal(k0, "accept", iv, {n: "y"})]),
	seal(key(both, "guest" + G), "guest", n, {sdp: "\\u00e4"}), seal(key(both, "host" + G), "host", n, {sdp: "b"}),
].map(b => b.toString("base64url"))));""", G, X], capture_output=True, text=True, check=True).stdout.strip()
def boxes(p):
	p.js("""(async function(){
		var B = BuildatTab.box, G = %s, X = %s, want = %s, u = n => new Uint8Array(n[0]).fill(n[1]);
		var k0 = await B.knock_key(G, X), k = await B.signal_keys(G, X, u([16, 1]), u([16, 2]));
		var got = [await B.seal(k0, 'knock', G, {n: 'x'}, undefined, u([12, 3])), await B.seal(k0, 'accept', G, {n: 'y'}, undefined, u([12, 3])),
			await B.seal(k.guest, 'guest', G, {sdp: '\\u00e4'}, 7), await B.seal(k.host, 'host', G, {sdp: 'b'}, 7)];
		var o = async (...a) => { try { return JSON.stringify(await B.open(...a)); } catch(e){ return 'no'; } };
		var opened = [await o(k0, 'knock', G, want[0]), await o(k.guest, 'guest', G, want[2], 7),
			// one of the other kind, side, number or key, and one changed
			await o(k0, 'accept', G, want[0]), await o(k.host, 'host', G, want[2], 7), await o(k.guest, 'guest', G, want[2], 8),
			await o(k.guest, 'knock', G, want[0]), await o(k0, 'knock', G, want[0].slice(0, -2) + 'AA')];
		window.BOXES = JSON.stringify(got) === JSON.stringify(want) && opened.join() === '{"n":"x"},{"sdp":"\\u00e4"},no,no,no,no,no';
		console.log('boxes: ' + BOXES + ' ' + JSON.stringify([got, want, opened]));
	})(), 0""" % (json.dumps(G), json.dumps(X), VECTORS))
	p.log("boxes: true", 10)

sv.set()
sv.start()
SHARE = "navigator.share = function(x){ window.SHARED = x.url; return Promise.resolve(); }, 0"
host = Page("tester")
step("1. a game made in the page; nothing asked of the service before the button")
host.do("nav", URL + "?local=workbench")
host.js(SHARE)
host.log("local: asking the player's name", 60)
boxes(host)
host.do("type", "tester")
host.do("key", "Enter")
host.log("world_menu: the list shown, 0 worlds", 180)
host.click("Button", "New game...")
host.log("world_menu: the name screen shown")
host.click("DropDownList", "▼")
host.log("dropdown_[0-9]+ open")
host.click("Text", "Checkers")
host.log("world_menu: template picked")
host.click("Button", "Create")
host.log("workbench: the mode settled: play", 240)
def invite_page():
	host.do("frames", 5)
	host.do("key", "Escape")
	host.log("pause: the menu shown")
	host.click("Button", "Invite friends...")
	host.log("accounts: the invite page")
	host.do("frames", 5)
def back_to_the_game():
	host.click("Button", "Back")
	host.click("Button", "Continue")
	host.do("frames", 5)
def shared(): # the link, by the browser's share sheet
	host.js("window.SHARED = null, 0")
	host.click("Button", "Share...")
	host.until("!!window.SHARED")
	return host.js("window.SHARED")
TICK = "document.querySelector('#tab input[name=relay]')"
def let_in(relay=False, said="Ready: friends can join by the link."):
	host.click("Button", "Let friends join...")
	host.log("tab: host: asked$")
	host.js(f"{TICK}.checked = {json.dumps(relay)}, 0")
	host.shot("asked")
	host.press("Let friends join")
	host.log("tab: host: " + said)
invite_page()
host.shot("invite_off")
assert sv.stats()["today"] == {} and sv.stats()["connections"] == 0, sv.stats()
# The panel's buttons wait for 0.8 s without a press, and asking for it while
# it is shown leaves it as it is
host.js("""window.GUARD = null, (async function(){
	var wait = ms => new Promise(r => setTimeout(r, ms)), tick = () => %s;
	var off = () => [...document.querySelectorAll('#tab button')].every(b => b.disabled) + '';
	Module.buildatTabHost('ask');
	tick().checked = true;
	var got = [off()];
	await wait(500);
	window.dispatchEvent(new PointerEvent('pointerdown'));
	await wait(500);
	got.push(off());
	Module.buildatTabHost('ask');
	got.push(tick().checked + '');
	await wait(600);
	got.push(off());
	GUARD = got.join();
})(), 0""" % TICK)
host.until("GUARD !== null")
assert host.js("GUARD") == "true,true,true,false", host.value
host.press("Cancel")
host.log("tab: host: asked$")
let_in()
link = shared()
assert re.fullmatch(re.escape(URL) + "#tab=[A-Z2-7]{26}\\.[A-HJ-NP-Z2-9]{26}", link), link
host.shot("invite_on")
back_to_the_game()

step("2. two friends in by the link, one on a phone and one in Firefox")
bob = Page("bob", WEB_DRIVE_VIEWPORT="390x844", TOUCH="1")
bob.join(link, "bob")
bob.in_game()
host.log("server: .* bob joined from .* as a guest by the invite link$")
eve = Page("eve", "firefox")
eve.join(link, "eve")
boxes(eve)
eve.in_game()
# (a guest's name is not the one this browser's own games are played by)
assert bob.js("localStorage.getItem('buildat_guest_name') + ' ' + localStorage.getItem('buildat_local_name')") == "bob null", bob.value
assert sv.stats()["today"]["joined"] == 2, sv.stats()

step("3. a move of the host's and one of a friend's, seen by all three")
move(host, (3, 3), (4, 4), bob, eve)
move(bob, (8, 6), (7, 5), host, eve)
bob.shot("moved")
eve.shot("moved")

step("4. a friend's reload: the same guest, their seat too")
bob.js("setTimeout(() => location.reload(), 0)")
bob.in_game()
host.log("server: .* bob joined from .* as a guest by the invite link, back$")
move(host, (1, 3), (2, 4), bob, eve)

step("5. the host's tab hidden: the friends play on")
host.do("behind")
host.until("document.visibilityState === 'hidden'")
turn(bob, bob, eve)
cell(bob, 2, 6)
cell(bob, 1, 5)
turn(host, bob, eve)
host.do("front")
turn(host, host)

step("6. the service away: the game goes on; a friend's page waits for it")
sv.stop()
host.log("tab: host: Not ready: the introduction service")
eve.js("setTimeout(() => location.reload(), 0)")
eve.says("is not reachable. Trying again in", 60)
eve.shot("no_service")
move(host, (4, 4), (3, 5), bob)
sv.start()
host.log("tab: host: Ready", 40)
eve.in_game()
turn(bob, eve)

step("7. the host's tab loaded again: the game, the link and the friends come back")
host.js("setTimeout(() => location.reload(), 0)")
for p in bob, eve:
	p.log("tab: guest: joining again")
bob.says("The host's game is not open right now.")
bob.shot("host_away")
host.log("tab: host: Ready", 120)
host.js(SHARE)
for p in bob, eve:
	p.in_game()
for p in bob, eve:
	host.log("server: .* (bob|eve) joined from .* as a guest by the invite link, back$")
turn(bob, host, bob, eve)
invite_page()
assert shared() == link

step("8. a friend removed is told so, and not back by themselves; the link again lets them in")
host.shot("invite_two")
host.click("Button", "remove eve")
host.log("server: .* eve kicked: Removed by tester")
gone(eve, "Removed by tester")
eve.shot("removed")
again(eve)
eve.in_game()

step("9. another secret: not answered, and the page says so")
def stranger(p, link, name): # as one who was never in
	p.js("sessionStorage.clear(), 0")
	p.do("nav", "about:blank")
	p.join(link, name)
stranger(eve, link[:-2] + ("AB" if link[-2:] != "AB" else "BA"), "eve")
host.log("tab: host: a knock with another secret", 30)
eve.says("This link does not work any more, or the host's tab is asleep. Ask for a new link.", 30)
eve.shot("wrong")


step("10. stopped: the friends are out and told so; on again, the link is the same")
host.click("Button", "Stop")
host.says("in the game. They are out when you stop.")
host.shot("stop")
assert json.loads(host.js("Module.buildatTabHost('state')"))["on"]
host.press("Stop")
gone(bob, "The host does not share the game any more")
bob.shot("stopped")
host.until("!JSON.parse(Module.buildatTabHost('state')).on")
host.do("frames", 5)
host.shot("stopped")
until(lambda: sv.stats()["games"] == 0, "the game taken from the service")
let_in(True, "Nobody can join now: you chose the relay only, and the relay is not available.")
host.do("frames", 5)
host.shot("relay_only")
host.click("Button", "Stop") # (nobody is in: not asked)
host.log("tab: host: off")
again(bob)
bob.says("The host's game is not open right now.", 60)
let_in()
bob.in_game(60)

step("11. a new link: the old one ends, those in the game stay")
host.click("Button", "New link")
host.log("tab: host: Ready", 20)
old, link = link, shared()
assert link != old and re.fullmatch(re.escape(URL) + "#tab=[A-Z2-7]{26}\\.[A-HJ-NP-Z2-9]{26}", link), link
stranger(eve, old, "eve")
eve.says("The host's game is not open right now.", 30)
eve.says("Then this link is an old one")
assert bob.js("Module.buildatPipe.closed === null"), "bob is out"

step("12. the relay only, where there is none")
eve.js("sessionStorage.clear(), 0")
eve.do("nav", "about:blank")
eve.do("nav", link)
eve.log("tab: guest: asked", 60)
eve.do("type", "eve")
eve.js("document.querySelector('#tab input[name=relay]').click(), 0")
eve.press("Join")
eve.says("You and the host could not be connected. The relay is not available now.", 30)
eve.shot("no_relay")

step("13. another tab of the same browser: only one hosts")
host.js("window.open(location.href), 0")
host.do("window", 1)
host.log("workbench: the mode settled: play", 240)
assert not json.loads(host.js("Module.buildatTabHost('state')"))["on"] and host.text() == "", host.text()
host.js("Module.buildatTabHost('ask'), 0")
host.press("Let friends join")
host.log("tab: host: A game is open to friends in another tab", 30)
host.js("setTimeout(() => window.close(), 100), 0")
host.do("window", 0)
assert json.loads(host.js("Module.buildatTabHost('state')"))["ready"] and sv.stats()["games"] == 1

step("14. what a guest is told of each answer (a made-up service's)")
eve.js("sessionStorage.clear(), 0")
eve.do("nav", "about:blank")
eve.do("nav", link)
eve.log("tab: guest: asked", 60)
eve.js("""window.WebSocket = function(){
	var w = this, say = m => w.onmessage({data: JSON.stringify(m)});
	w.readyState = 1;
	w.close = function(){};
	w.send = function(){ setTimeout(say, 0, Object.assign({op: 'error'}, window.ANSWER)); };
	setTimeout(() => w.onopen(), 0);
}, 0""")
eve.do("type", "eve")
press = "Join"
for answer, text in [
	({"code": "refused", "why": "full"}, "The game is full."),
	({"code": "refused", "why": "closed"}, "The host lets nobody in right now."),
	({"code": "timeout"}, "You and the host could not be connected. Another network, or the same Wi-Fi as the host, may work."),
	({"code": "bad_message"}, "The introduction service refused this page (bad_message)."),
	({"code": "busy_game"}, "Many are joining this game right now. Trying again in"),
	({"code": "slow_down"}, "Many tries came from your network. Trying again in"),
	({"code": "busy"}, "The service that connects friends is full right now. Trying again in"),
	({"code": "old_version"}, "Reload the page to update."),
]:
	eve.js(f"window.ANSWER = {json.dumps(answer)}, 0")
	if press:
		eve.press(press)
	eve.says(text, 40)
	eve.shot("told_" + answer.get("why", answer["code"]))
	press = "Trying" not in text and "Try again"

step("15. another game opened in the tab: friends are let into it once the host says so")
host.js("setTimeout(() => location.reload(), 0)") # (its window is in front again)
host.log("tab: host: Ready", 120)
host.log("workbench: the mode settled: play", 120)
stranger(bob, link, "kim") # (whose link was the one before)
bob.in_game()
host.do("key", "Escape")
host.log("pause: the menu shown")
host.click("Button", "Games...")
host.log("world_menu: the list shown, 1 worlds")
host.click("Button", "New game...")
host.log("world_menu: the name screen shown")
host.do("frames", 5)
host.do("type", "other")
host.click("Button", "Create")
bob.log("Disconnected from server: The host is opening another game", 60) # (not its name)
host.log("tab: host: asked by itself", 120)
host.says('Friends were in "game". Let them into this one too?')
host.shot("another_game")
bob.says("The host's game is not open right now.", 60)
assert not json.loads(host.js("Module.buildatTabHost('state')"))["on"] and sv.stats()["games"] == 0, sv.stats()
host.press("Let friends join")
host.log("tab: host: Ready")
bob.in_game()

step("16. a guest's page joins again by itself five times and no more")
bob.js("(function(){ var k = 'buildat_tab_guest', v = JSON.parse(sessionStorage.getItem(k)); v.n = 4;"
	" sessionStorage.setItem(k, JSON.stringify(v)); setTimeout(() => location.reload(), 0); })()")
bob.in_game()
bob.js("Module.onDisconnected('The server restarts', true), 0")
bob.log("tab: guest: joining again, 5")
bob.in_game()
bob.js("window.STAYS = 1, Module.onDisconnected('The server restarts', true), 0")
gone(bob, "The server restarts")
bob.shot("no_more")
bob.do("wait", 900)
assert bob.js("window.STAYS === 1 && document.querySelector('#status button').textContent === 'Reconnect'"), "bob's page goes on"

step("17. a guest's page that asks for more than its one channel, or sends too much, is out")
OWN = "var P = RTCPeerConnection.prototype, make = P.createDataChannel, offer = P.createOffer;"
KEEP = "P.createDataChannel = function(n, o){ return window.DC = make.call(this, n, o); }"
FLOOD = "(function(){ for(var i = 0; i < 60000; i++) DC.send(new ArrayBuffer(1)); })(), 0"
for js, said in [
	("P.createOffer = function(){ this.addTransceiver('audio'); return offer.apply(this, arguments); }",
		"a guest's connection: .*more than a data channel is offered"),
	("P.createDataChannel = function(n, o){ var c = make.call(this, n, o); make.call(this, n, o); return c; }",
		"a guest's channel is gone: it opened another channel"),
	(KEEP, "a guest's channel is gone: it sent too much"),
	(KEEP, None),
]:
	eve.js("sessionStorage.clear(), 0")
	eve.do("nav", "about:blank")
	eve.do("nav", link)
	eve.log("tab: guest: asked", 60)
	eve.js(f"(function(){{ {OWN} {js}; }})(), 0")
	eve.do("type", "zoe")
	if said and "too much" in said: # the server hears nothing of this one
		host.js("(function(){ var p = Module.buildatPipe, was = p.guest; p.guest = function(){ p.guest = was;"
			" var g = was.apply(p, arguments); g.data = function(){}; return g; }; })(), 0")
	eve.press("Join")
	if said and "too much" in said:
		eve.log("tab: guest: the channel is open", 60)
		eve.js(FLOOD)
	if said:
		host.log("tab: host: " + said, 60)
	if said and "channel is gone" in said:
		eve.log("tab: guest: joining again") # (what the page keeps for that is written)
eve.in_game()
eve.js(FLOOD.replace("60000", "30000").replace("Buffer(1)", "Buffer(0)"))
host.log("it sends more than a guest may; dropping it", 30)
assert json.loads(host.js("Module.buildatTabHost('state')"))["ready"]

step("18. the host's server gone: the page says why, and is not loaded again by itself")
host.until("performance.now() > 60000", 60)
host.js("window.STAYS = 1, Module.buildatPipe.gone = 'the server stopped', Module.onDisconnected('the server stopped', false), 0")
gone(host, "Disconnected: the server stopped.")
host.shot("server_gone")
host.do("wait", 900)
assert host.js("window.STAYS === 1 && document.querySelector('#status button').textContent === 'Reconnect'"), "the host's page goes on"

for p in Page.all:
	p.p.stdin.close()
step("done")
P
timeout 900 python3 "$t/run.py" "$here" "$t" "$SERVER_PORT" "$sport" || fail "the steps above ($t)"
echo "PASS: tab_host_check"
