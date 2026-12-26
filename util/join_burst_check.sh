#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: full
# cost: ~1 min, more with a cold module cache (2026-12-26)
# covers: builtin/network/network.cpp builtin/network/api.h builtin/accounts/accounts.cpp builtin/accounts/invite_link.h builtin/client_file/client_file.cpp builtin/chat/chat.cpp builtin/kit/kit_play_ranged.h builtin/replicate/replicate.cpp util/raw_client.py
# [TAB_HOST] Workbench on this machine, joined by bare connections
# (raw_client.py):
#   1. A guest whose join and close come in one go or within 20 ms, 60
#      times: none stays, in the chat or as a player of Kit's.
#   2. A connection refused by the invite link twenty times, and one that
#      asks for files there are not two hundred times: a few lines in the log.
#   util/join_burst_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
check_tmp join_burst; t=$CHECK_TMP
export BUILDAT_WORKBENCH_PROJECT=world
cd "$here/Build"
start_server "$t/s.log" "STATUS Listening" 300 auto bin/buildat_server \
	-m ../apps/workbench -D "$t/srv" -C "$t/srv.cache" -l 3 -u launcher=1 -A 127.0.0.1 ||
	fail "the server ($t/s.log)"
CHECK_PIDS+=($SERVER_PID)
python3 -I - "$here/util" "$SERVER_PORT" "$t/s.log" 2> "$t/err" <<'P' ||
import json, re, socket, struct, sys, time
sys.path.insert(0, sys.argv[1])
from raw_client import Raw, strs, until
port, log = int(sys.argv[2]), sys.argv[3]
def count(what):
	return len(re.findall(what, open(log, errors="replace").read()))
host = Raw(port)
host.send("accounts:login", b"\1\2" + strs("Host", "", "", "") + b"\0" + strs("", "") + b"\0\0")
assert not host.result()[0]
host.wait("main:account")
host.send("accounts:invite_link", {"op": "new"})
link = json.loads(host.wait("accounts:invite_link"))["secret"]
def join(name, token=""):
	c = Raw(port)
	c.invited(name, link, token)
	return [c] + c.result()
# 1. Ann has a name; then she joins by its token, all in one write
c, err, token, _ = join("Ann")
assert not err, err
c.wait("main:account")
c.s.close()
JOINED, LEFT = "Ann joined \\S+ as entity", "Ann left the game"
until(lambda: count(JOINED) == count(LEFT) == 1, "Ann in and out")
class Burst(Raw):
	def packet(self, t, data):
		self.all = getattr(self, "all", b"") + struct.pack("<HBI", t, 0, len(data)) + data
for i in range(60):
	b = Burst(port, join=None)
	b.invited("Ann", link, token)
	b.s.sendall(b.all)
	time.sleep(i % 20 / 1000) # (at each point of the join)
	b.s.shutdown(socket.SHUT_WR) # (a close would reset, what was sent lost)
	while b.s.recv(65536):
		pass
	until(lambda: count(" disconnected\n") >= 2 + i, "the burst's end")
# Behind them in every queue: one who stays
bob, err, _, _ = join("Bob")
assert not err, err
bob.wait("main:account")
until(lambda: count("Bob joined \\S+ as entity"), "Bob in")
seen = json.loads(bob.wait("chat:state"))["people"]
assert [p["name"] for p in seen] == ["Host"], f"in the chat: {seen}"
assert count(JOINED) == count(LEFT), f"Ann joined {count(JOINED)} times and left {count(LEFT)}"
print(f"ok: a guest gone as they joined does not stay (60 times, {count(JOINED) - 1} got in and left)")

# 2
c = Raw(port, join=None)
for i in range(20):
	c.invited("Bob", link)
	err = c.result()[0]
	assert err.startswith("The name Bob is taken" if i < 5 else "Too many failed attempts"), (i, err)
n = count("A guest by the invite link from \\S+ refused")
assert n == 5, f"{n} lines of refusals"
name = b"no/such/file"
one = struct.pack("<Q", len(name)) + name + b"\1" + struct.pack("<Q", 20) + b"x" * 20
for i in range(200):
	c.send("core:request_files", b"\1" + struct.pack("<Q", 1) + b"\1\0" + bytes([len(one)]) + one)
c.send("network:sync", b"1")
c.wait("network:sync")
n = count("no/such/file")
assert n == 5, f"{n} lines of files there are not"
print("ok: twenty refusals and two hundred requests for no file logged five times each")
P
	fail "$(tail -1 "$t/err") ($t/err, $t/s.log)"
echo "PASS: a guest gone while joining does not stay, and a refused one does not fill the log"
