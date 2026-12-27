# SPDX-License-Identifier: Apache-2.0 OR MIT
# A bare connection to a server, for the checks that send what no client does
# (invite_link_check.sh, acc_already_here_check.sh, server_caps_check.sh):
#   sys.path.insert(0, "<util>"); from raw_client import Raw, strs, until
import base64, json, os, socket, struct, time
def until(f, what, secs=20):
	end = time.time() + secs
	while True:
		v = f()
		if v:
			return v
		assert time.time() < end, "never: " + what
		time.sleep(0.05)
def strs(*l): # cereal's portable binary
	return b"".join(struct.pack("<Q", len(x)) + x.encode() for x in l)
class Raw: # a client's connection; xff: over a WebSocket, as a proxy's client there
	def __init__(self, port, xff=None, join=b"main/join.lua", features=()):
		self.port, self.ids, self.names, self.got = port, {}, {0: ""}, []
		self.packets = self.bytes = 0 # read, whole ones
		self.connect(xff)
		self.packet(2, self.hello(*features))
		# As a client with every file: the app's join page, then the game
		self.send("core:all_files_transferred")
		while join and join not in self.wait("core:run_script"):
			pass
	@staticmethod
	def hello(*features):
		v = b"0.8.0"
		b = struct.pack("<IIQ", 1, 1, len(v)) + v + struct.pack("<IQ", 2,
			len(features)) + strs(*features)
		return b"\1\1\0" + bytes([len(b)]) + b
	def connect(self, xff):
		self.s = socket.create_connection(("127.0.0.1", self.port), 10)
		self.ws, self.raw, self.buf = xff, b"", b""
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
	def packet(self, t, data):
		p = struct.pack("<HBI", t, 0, len(data)) + data
		self.write(p)
	def write(self, p):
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
	def read(self, most=65536):
		d = self.s.recv(most)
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
		self.parse()
	def parse(self):
		while len(self.buf) >= 7:
			t, _, n = struct.unpack("<HBI", self.buf[:7])
			if len(self.buf) < 7 + n:
				break
			d, self.buf = self.buf[7:7 + n], self.buf[7 + n:]
			self.packets += 1
			self.bytes += 7 + n
			if t == 0:
				self.names[d[0] | d[1] << 8] = d[6:].decode()
			else:
				self.got.append((self.names.get(t, t), d))
				if self.got[-1][0] == "network:resumed":
					break # (what follows is the older connection's)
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
	def confirm(self, secret, how="password"): # for the one request after it
		self.send("accounts:confirm", b"\1" + struct.pack("<Q", 2) + strs(how, secret))
	def login(self, name, password): # of an account there is
		self.send("accounts:login", b"\1\2" + strs(name, password, "", "") + b"\0" +
			strs("", "") + b"\0\0")
