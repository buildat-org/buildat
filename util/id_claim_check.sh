#!/bin/bash
# tier: full
# cost: ~3 min (2026-10-11)
# covers: builtin/accounts/accounts.cpp builtin/accounts/agents.h builtin/accounts/ntfy.h builtin/accounts/client_lua/accounts.lua builtin/accounts/client_lua/admin_pages.lua
# [ID_CLAIM_ACCOUNT]: "That's my account" links a Starport ID to the account
# that has its name here, by one login with the account's password. Hearth
# listed on two Starports (a Starport is its host and a port other than
# 443: 127.0.0.1:<port> and localhost:<port>), accounts erin and finn (finn with TOTP, the RFC
# 6238 test secret), IDs made by the Starports' API; scripted clients:
#   - erin's ID logs in: refused, the name taken; an ID named client42
#     refused, the name a client's placeholder;
#   - erin with a wrong password and the ID: refused, nothing linked;
#   - erin with the password and the ID: joined, linked; the ID alone then
#     joins as erin; the admin's password with erin's ID: refused, the ID
#     another account's;
#   - finn with the password and its ID, the code asked after and typed
#     on the code page: joined, linked;
#   - erin's ID of the other Starport: linked too, both listed, each joins
#     as erin;
#   - erin banned (to the Starports): each Starport has the report;
#   - finn's link in the single key of before is read as its Starport's.
# simplified: the dialogs' "That's my account" buttons are not pressed
# here; util/web_id_window_check.sh drives the web's window, and the
# native name prompt's is not driven (it needs the client logged in to a
# Starport). My account's link rows and their Unlink are not driven.
#   util/id_claim_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
check_tmp id_claim; t=$CHECK_TMP
trap check_cleanup EXIT
SP1=29681
SP2=29682
AN=29683
export BUILDAT_CONNECT_PORTS="$SP1,$SP2,$AN"
cd "$here"
for n in 1 2; do
	p=$(eval echo \$SP$n)
	start_server "$t/sp$n.log" "setup code" 60 $p \
		Build/bin/buildat_server -m apps/starport -D "$t/sp$n" -l 3 ||
		fail "Starport $n did not start"
	CHECK_PIDS+=($SERVER_PID)
done
mkdir -p "$t/h/apps/hearth"
cat > "$t/h/apps/hearth/starport.json" <<J
{"starports": ["http://127.0.0.1:$SP1", "http://localhost:$SP2"],
 "name": "Claim hearth", "ids": "anyone",
 "kind": "app", "audience": "everyone", "access": "auto",
 "descriptors": {"violence": "none", "chat": "moderated", "ugc": "moderated",
  "language": "no", "sexual": "no", "drugs": "no", "purchases": "no",
  "gambling": "no", "personal_data": "no"}}
J
hearth(){ # log
	start_server "$1" "STATUS Listening" 60 $AN \
		Build/bin/buildat_server -m apps/hearth -D "$t/h" -l 3 ||
		fail "Hearth did not start ($1)"
	CHECK_PIDS+=($SERVER_PID)
}
hearth "$t/h1.log"
for _ in $(seq 450); do
	[ "$(cat "$t/sp1.log" "$t/sp2.log" | grep -c "verified ok")" -ge 2 ] && break
	sleep 0.2
done
[ "$(cat "$t/sp1.log" "$t/sp2.log" | grep -c "verified ok")" -ge 2 ] ||
	fail "not listed on both ($t/h1.log)"
# A client: name, the line its run ends at, then env; the sequence in
# $CMDS instead when one is given. On a login the server sends the
# result ("Joined as" or "Login refused: "), the linked IDs and then a
# link's result.
join(){ # log name, until, env...
	local n=$1 until=$2; shift 2
	printf '%s\n' "${CMDS:-wait_log_any 30000 $until
quit}" > "$t/$n.cmds"
	env "$@" timeout 90 Build/bin/buildat -o launch_ui=launch_menu -D "$t/c_$n" \
		-w 800x600 -l 3 -s 127.0.0.1:$AN -c @"$t/$n.cmds" > "$t/$n.log" 2>&1
	grep -a "Command sequence failed" "$t/$n.log" && fail "$n: the drive ($t/$n.log)"
	true
}
has(){ # log name, text
	grep -aqF "$2" "$t/$1.log" || fail "$1: no \"$2\" ($t/$1.log)"
}
setup=$(grep -ao "setup code [A-Z0-9]*" "$t/h1.log" | tail -1 | cut -d' ' -f3)
join admin "admin script: done" BUILDAT_HEARTH_NAME=admin BUILDAT_HEARTH_PASSWORD=adminpass1 \
	BUILDAT_HEARTH_CREATE=1 BUILDAT_HEARTH_CODE=$setup \
	BUILDAT_HEARTH_ADMIN="add erin erinpass123
add finn finnpass123"
has admin "Joined as admin"
has admin "The account finn was added"
kill $SERVER_PID; wait $SERVER_PID 2>/dev/null
db=$(find "$t/h" -path '*_server*' -name save.sqlite | head -1)
[ -n "$db" ] || fail "no _server save.sqlite under $t/h"
python3 - "$db" <<'PY' || fail "the TOTP secret"
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("INSERT INTO store(store, key, value) VALUES('accounts', 'totp/finn', ?)",
        (b"12345678901234567890",))
c.commit()
PY
hearth "$t/h2.log"
# The IDs' tokens: erin's and finn's on the first Starport, erin's on the
# second
read -r tok_a tok_c tok_b tok_d < <(python3 - "$SP1" "$SP2" "$t/h/apps/hearth/starport_claim.txt" <<'PY'
import json, sys, time, urllib.request
by = {l.split()[0]: l.split()[2] for l in open(sys.argv[3]) if l.strip() and not l.startswith("#")}
ids = [by["http://127.0.0.1:" + sys.argv[1]], by["http://localhost:" + sys.argv[2]]]
def call(sp, w, **k):
    return json.loads(urllib.request.urlopen("http://127.0.0.1:%s/api/v1/id/%s" %
            (sp, w), json.dumps(k).encode()).read())
out = []
for sp, listing, user, name in ((sys.argv[1], ids[0], "ida", "erin"),
        (sys.argv[1], ids[0], "idc", "finn"), (sys.argv[2], ids[1], "idb", "erin"),
        (sys.argv[1], ids[0], "idd", "client42")):
    r = call(sp, "register", name=user, password="secret1",
            birth_year=time.gmtime().tm_year - 40)
    assert r["ok"], r
    r = call(sp, "token", session=r["result"]["session"], listing=listing, name=name)
    assert r["ok"], r
    out.append(r["result"]["token"])
print(" ".join(out))
PY
)
[ -n "${tok_d:-}" ] || fail "the IDs' tokens ($t/h/apps/hearth/starport_claim.txt)"
join id_a "Login refused: " BUILDAT_HEARTH_STARPORT=$tok_a
has id_a "Login refused: The name erin is taken on this server"
# [SECURITY_RUN_5] A client's placeholder name is no ID's account either
join id_d "Login refused: " BUILDAT_HEARTH_STARPORT=$tok_d
has id_d 'Login refused: "client42" is kept for a client'
join wrong "Login refused: " BUILDAT_HEARTH_NAME=erin BUILDAT_HEARTH_PASSWORD=wrongpass1 \
	BUILDAT_HEARTH_STARPORT=$tok_a
has wrong "Login refused: Wrong password"
join claim "link result: " BUILDAT_HEARTH_NAME=erin BUILDAT_HEARTH_PASSWORD=erinpass123 \
	BUILDAT_HEARTH_STARPORT=$tok_a
has claim "Joined as erin"
has claim "link result: The Starport ID is linked"
has claim "linked Starport IDs: 127.0.0.1:$SP1"
join id_a2 "linked Starport IDs: " BUILDAT_HEARTH_STARPORT=$tok_a
has id_a2 "Joined as erin"
join other "Login refused: " BUILDAT_HEARTH_NAME=admin BUILDAT_HEARTH_PASSWORD=adminpass1 \
	BUILDAT_HEARTH_STARPORT=$tok_a
has other "Login refused: That Starport ID belongs to another account here"
echo "ok: refused by name, a wrong password links nothing, the password links, the ID then joins, another account's password refused"
# finn: the code asked after the password, typed on the code page
code=$(python3 - <<'PY'
import hmac, hashlib, struct, time
h = hmac.new(b"12345678901234567890", struct.pack(">Q", int(time.time()) // 30),
        hashlib.sha1).digest()
o = h[19] & 15
print("%06d" % ((struct.unpack(">I", h[o:o + 4])[0] & 0x7fffffff) % 1000000))
PY
)
CMDS="wait_log 30000 Login refused: TOTP: enter
delay 1000
text $code
keypress Return
wait_log 20000 link result: 
quit" join totp - BUILDAT_HEARTH_NAME=finn BUILDAT_HEARTH_PASSWORD=finnpass123 \
	BUILDAT_HEARTH_STARPORT=$tok_c
has totp "Joined as finn"
has totp "link result: The Starport ID is linked"
echo "ok: with TOTP, the code page's code links"
join claim_b "link result: " BUILDAT_HEARTH_NAME=erin BUILDAT_HEARTH_PASSWORD=erinpass123 \
	BUILDAT_HEARTH_STARPORT=$tok_b
has claim_b "linked Starport IDs: 127.0.0.1:$SP1 localhost:$SP2"
join id_b "linked Starport IDs: " BUILDAT_HEARTH_STARPORT=$tok_b
has id_b "Joined as erin"
join id_a3 "linked Starport IDs: " BUILDAT_HEARTH_STARPORT=$tok_a
has id_a3 "Joined as erin"
echo "ok: a second Starport's ID linked beside the first, each joins"
# The Starport's token says when it was made and when the ID logged in
python3 -I - "$tok_a" <<'PY' || fail "a token without iat and auth_time"
import base64, json, sys, time
p = json.loads(base64.urlsafe_b64decode(sys.argv[1].split(".")[0] + "=="))
assert abs(p["iat"] - time.time()) < 900 and p["exp"] == p["iat"] + 30 * 86400, p
assert 0 <= p["iat"] - p["auth_time"] < 60, p
PY
# [ACCOUNTS_STEP_1] An account of an ID alone is asked for a token of that
# ID's after a new login, and one with a password for that; an older
# Starport's token goes by when it was made. And wrong TOTP codes wait, an
# admin's own password is asked again, and a confirm is no other request's
python3 -I - util "$AN" "$t/h/apps/hearth/starport_state.json" 2> "$t/again.err" <<'PY' ||
import base64, hashlib, hmac, json, re, struct, sys, time
sys.path.insert(0, sys.argv[1])
from raw_client import Raw, strs
l = next(iter(json.load(open(sys.argv[3])).values()))
def token(sub, name, age_s=0, **claims): # claims: ages, in seconds
    now = int(time.time())
    p = base64.urlsafe_b64encode(json.dumps({"v": 1, "typ": "server",
            "aud": l["id"], "listing": l["id"], "sub": sub, "name": name,
            "exp": now + 30 * 86400 - age_s,
            **{k: now - v for k, v in claims.items()}}).encode()).rstrip(b"=")
    return (p + b"." + hmac.new(bytes.fromhex(l["secret"]),
            b"buildat-token-1\n" + p, hashlib.sha256).hexdigest().encode()).decode()
def login():
    c = Raw(int(sys.argv[2]), join=None)
    c.send("accounts:login", b"\1\2" + strs("", "", "", "") + b"\0" +
            strs("", token("subonly", "idonly")) + b"\0\0")
    r = c.result()
    assert r[0] == "" and r[2] == "idonly", r
    return c
c = login()
def totp(why): # refused, asking for the Starport ID and saying why; None: done
    c.send("accounts:totp", b"\1" + strs("begin", ""))
    if why is not None:
        while "accounts:totp_result" not in [n for n, _ in c.got]:
            c.read()
        assert "accounts:confirm_ask" in [n for n, _ in c.got], "not asked"
        d = c.wait("accounts:confirm_ask")
        assert b"starport" in d and why.encode() in d, d
    d = c.wait("accounts:totp_result")
    assert (b"otpauth" in d) == (why is None), d
totp("")
c.confirm("somepassword")
totp("not confirmed by a password")
def by_id(why, *a, **k):
    c.confirm(token("subonly", "idonly", *a, **k), "starport")
    totp(why)
by_id("too old", 1000)
by_id("a time to come", -400)
by_id("too old", iat=0, auth_time=1000)
by_id("a time to come", iat=0, auth_time=-400)
by_id("a time to come", iat=-400, auth_time=0)
c.confirm(token("other", "other"), "starport")
totp("not this account's")
by_id(None)
by_id(None, iat=-200, auth_time=-200) # (the clocks apart)
by_id(None, iat=0, auth_time=800)
by_id(None, 800)
ASK = b"This asks for your password again: send accounts:confirm {"
def confirm_asks():
    c.got = [g for g in c.got if g[0] != "accounts:confirm_ask"]
c.send("accounts:totp", b"\1" + strs("begin", ""))
d = c.wait("accounts:totp_result")
assert ASK + b'"starport"' in d, d
c.confirm(token("subonly", "idonly"), "starport")
c.send("accounts:unlink_starport", "elsewhere:1")
assert b"No Starport ID" in c.wait("accounts:link_result")
confirm_asks()
totp("") # (the refused one's confirm is no other request's)
# A wrong code of the key waits, the next one too, as a login's do
def code(k):
    h = hmac.new(k, struct.pack(">Q", int(time.time()) // 30), hashlib.sha1).digest()
    o = h[19] & 15
    return "%06d" % ((struct.unpack(">I", h[o:o + 4])[0] & 0x7fffffff) % 1000000)
def coded(cmd, v):
    c.send("accounts:totp", b"\1" + strs(cmd, v))
    return c.wait("accounts:totp_result")
def begin():
    c.confirm(token("subonly", "idonly"), "starport")
    key = re.search(rb"secret=([A-Z2-7]+)", coded("begin", "")).group(1)
    return base64.b32decode(key + b"=" * (-len(key) % 8))
key = begin()
# The key is not another connection's, which was not asked
c.s.close()
time.sleep(0.5)
c = login()
for v in ("", code(key)):
    d = coded("confirm", v)
    assert b"Nothing to confirm: start again" in d and b"otpauth" not in d and \
            d.endswith(b"\0"), d
key = begin()
for cmd in ("confirm", "off"):
    d = coded(cmd, "000000" if code(key) != "000000" else "000001")
    assert b"Too many" not in d and d.endswith(b"\0" if cmd == "confirm" else b"\1"), d
    d = coded(cmd, code(key))
    assert b"Too many failed attempts: try again in" in d, d
    if cmd == "confirm":
        while b"Too many" in d:
            time.sleep(0.5)
            d = coded(cmd, code(key))
        assert d.endswith(b"\1"), d
# An admin's own password by the admin request
for _ in range(20): # (the address waits for the codes above)
    a = Raw(int(sys.argv[2]), join=None)
    a.login("admin", "adminpass1")
    r = a.result()
    if "Too many" not in r[0]:
        break
    time.sleep(0.5)
assert r[0] == "", r
def password(name, pw):
    a.send("accounts:admin", b"\1" + strs("password", name, pw) + b"\0")
    return a.wait("accounts:admin_result")
d = password("admin", "adminpass2")
assert ASK + b'"password"' in d, d
assert ASK not in password("erin", "erinpass123") # (another's: not asked)
a.confirm("adminpass1")
d = password("admin", "adminpass1")
assert ASK not in d, d
PY
	fail "an ID's account asked again: $(tail -1 "$t/again.err") ($t/again.err, $t/h2.log)"
echo "ok: an ID's own account is asked for a new login of it before TOTP's setup, by the token's auth_time or an older one's age; wrong codes wait; an admin's own password is asked again; a refused request keeps no confirm; a TOTP key's first code is taken on the connection it was given to"
join ban "admin script: done" BUILDAT_HEARTH_NAME=admin BUILDAT_HEARTH_PASSWORD=adminpass1 \
	BUILDAT_HEARTH_ADMIN="ban erin on"
has ban "admin result: erin was banned"
kill $SERVER_PID; wait $SERVER_PID 2>/dev/null
# finn's link as a store from before had it
python3 - "$db" "127.0.0.1:$SP1" <<'PY' || fail "the old key"
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
k = "starport_of/finn/" + sys.argv[2]
n = c.execute("UPDATE store SET key = 'starport_of/finn' WHERE store = 'accounts' AND key = ?",
        (k,)).rowcount
assert n == 1, n
c.commit()
PY
# A start announces at once, with the bans
hearth "$t/h3.log"
join id_c "linked Starport IDs: " BUILDAT_HEARTH_STARPORT=$tok_c
has id_c "Joined as finn"
has id_c "linked Starport IDs: 127.0.0.1:$SP1"
echo "ok: a single link of before read as its Starport's"
for n in 1 2; do
	ok=
	# The ban report in the Starport's store, polled
	for _ in $(seq 300); do
		for f in $(find "$t/sp$n" -name save.sqlite); do
			[ "$(python3 -c "import sqlite3,sys; print(sqlite3.connect(sys.argv[1]).execute(\"SELECT count(*) FROM store WHERE store='ban_reported'\").fetchone()[0])" "$f" 2>/dev/null)" -ge 1 ] && ok=1
		done
		[ -n "$ok" ] && break
		sleep 0.2
	done
	[ -n "$ok" ] || fail "Starport $n has no ban report ($t/h3.log)"
done
echo "PASS: \"That's my account\" links a Starport ID by the account's password (and code), one link per Starport, each joins, a ban reported to both, an old link kept"
