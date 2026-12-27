#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# cost: ~20s (2026-12-27)
# drives: src/client/pipe_stream.cpp builtin/network/network.cpp src/impl/tcpsocket.cpp
# [MCP_LOCAL_WINDOWS] The Windows client's relay of loopback (and the LAN)
# to a boxed server's pipe, cross-compiled and run under Wine in the
# packaging image: src/client/pipe_stream.cpp's start_lan_relay() against
# network.cpp's own PipeSocket. A port another program listens at is
# refused, at every address too, and so is another program's SO_REUSEADDR
# bind of the relay's; each connection comes with its head line, its answer
# whole (300 kB, closed at once after the last write), 300 in a row and 16
# at once; with one that reads nothing of 20 MB, and one whose requests the
# server does not read, the relay goes in under a second; the port is
# closed then, and another relay gets it at once. The page's address is accounts.lua's own
# asserts. Skipped without docker or the image.
# simplified: Wine's pipes, and its bind, which refuses the second program
# whatever the relay does; the test program runs by hand on Windows too
# (KEEP_TMP=1 keeps its t.exe; it needs no display)
#   util/pipe_relay_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
image=buildat-package-windows
command -v docker > /dev/null || skip "no docker"
docker image inspect "$image" > /dev/null 2>&1 || skip "no $image image (util/package_in_docker.sh windows builds it)"
check_tmp pipe_relay; t=$CHECK_TMP
sed -n '/^struct PipeSocket/,/^};/p' "$here/builtin/network/network.cpp" > "$t/pipe_socket.h"
grep -q "close_fd" "$t/pipe_socket.h" || fail "no PipeSocket in network.cpp"
cat > "$t/t.cpp" <<'EOF'
#include "core/log.h"
#include "client/wss.h"
#include "ports/windows_minimal.h"
#include <winsock2.h>
#undef interface
#include "interface/tcpsocket.h"
#include <atomic>
#include <thread>
#include "pipe_socket.h"
#define CHECK(x) do { if(!(x)){ printf("FAIL: %s\n", #x); fflush(stdout); _exit(1); } } while(0)
static const char *PIPE = "\\\\.\\pipe\\buildat-relay-check";
static std::atomic<int> served(0);
static void serve_one(HANDLE p)
{
	PipeSocket s(p, -1000);
	ss_ in;
	char buf[4096];
	int r;
	while(in.find("\r\n\r\n") == ss_::npos &&
			(r = s.read_some(buf, sizeof buf)) != 0){
		if(r > 0)
			in.append(buf, r);
		else
			Sleep(1);
	}
	const ss_ head = "BUILDAT-RELAY 127.0.0.1\nGET /";
	CHECK(in.compare(0, head.size(), head) == 0);
	if(in[head.size()] == 'd') // deaf: reads no more
		Sleep(INFINITE);
	if(in[head.size()] == 'h'){ // huge
		for(int i = 0; i < 20 && s.send_fd(ss_(1000000, 'x')); i++);
		return;
	}
	const bool big = served++ % 10 == 0;
	CHECK(s.send_fd(ss_(big ? 300000 : 1000, 'x')+"end"));
}
static void serve()
{
	for(;;){
		HANDLE p = CreateNamedPipeA(PIPE, PIPE_ACCESS_DUPLEX, PIPE_TYPE_BYTE |
				PIPE_WAIT, PIPE_UNLIMITED_INSTANCES, 65536, 65536, 0, nullptr);
		if(!ConnectNamedPipe(p, nullptr) &&
				GetLastError() != ERROR_PIPE_CONNECTED)
			continue;
		DWORD mode = PIPE_READMODE_BYTE | PIPE_NOWAIT;
		SetNamedPipeHandleState(p, &mode, nullptr, nullptr);
		std::thread(serve_one, p).detach();
	}
}
static sp_<interface::TCPSocket> ask(const char *what)
{
	sp_<interface::TCPSocket> s(interface::createTCPSocket());
	CHECK(s->connect_fd("127.0.0.1", "29411"));
	CHECK(s->send_fd(ss_()+"GET /"+what+" HTTP/1.1\r\n\r\n"));
	return s;
}
static void whole(int i)
{
	sp_<interface::TCPSocket> s = ask("");
	ss_ got;
	char buf[65536];
	int n;
	while((n = recv(s->fd(), buf, sizeof buf, 0)) > 0)
		got.append(buf, n);
	const bool ok = n == 0 && (got.size() == 1003 || got.size() == 300003) &&
			got.compare(got.size() - 3, 3, "end") == 0;
	if(!ok)
		printf("answer %i: %u bytes\n", i, (unsigned)got.size());
	CHECK(ok);
}
// Another program's bind, which may say SO_REUSEADDR
static bool other_binds(const char *address, int port)
{
	SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
	BOOL yes = TRUE;
	setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char*)&yes, sizeof yes);
	sockaddr_in a = {};
	a.sin_family = AF_INET;
	a.sin_port = htons(port);
	a.sin_addr.s_addr = inet_addr(address);
	const bool ok = bind(s, (sockaddr*)&a, sizeof a) == 0 && listen(s, 5) == 0;
	closesocket(s);
	return ok;
}
int main()
{
	WSADATA wsa;
	WSAStartup(MAKEWORD(2, 2), &wsa);
	std::thread(serve).detach();
	PipeSocket own(INVALID_HANDLE_VALUE, -1), lan(INVALID_HANDLE_VALUE, -2);
	lan.m_remote = "192.168.1.5";
	CHECK(own.get_local_address() == "127.0.0.1");
	CHECK(lan.get_local_address() == "pipe");
	sp_<interface::TCPSocket> other(interface::createTCPSocket());
	CHECK(other->bind_fd("127.0.0.1", "29410") && other->listen_fd());
	ss_ error;
	CHECK(!client::start_lan_relay("127.0.0.1", "29410", PIPE, &error));
	CHECK(error.find("another program") != ss_::npos);
	sp_<interface::TCPSocket> every(interface::createTCPSocket());
	CHECK(every->bind_fd("any4", "29412") && every->listen_fd());
	CHECK(!client::start_lan_relay("127.0.0.1", "29412", PIPE, &error));
	client::LanRelay *r = client::start_lan_relay("127.0.0.1", "29411", PIPE,
			&error);
	CHECK(r);
	for(int i = 0; i < 300; i++){
		whole(i);
	}
	CHECK(!other_binds("127.0.0.1", 29411));
	// (all their connects at once, whatever a thread's start takes)
	for(int round = 0; round < 10; round++){
		sv_<std::thread> at_once;
		std::atomic<bool> go(false);
		for(int i = 0; i < 16; i++)
			at_once.emplace_back([i, &go](){
				while(!go)
					Sleep(0);
				whole(1000 + i);
			});
		go = true;
		for(std::thread &t : at_once)
			t.join();
	}
	sp_<interface::TCPSocket> unread = ask("huge"), deaf = ask("deaf");
	deaf->set_nonblocking(true);
	size_t sent = 0;
	for(int i = 0; i < 200; i++){
		CHECK(deaf->send_some(ss_(100000, 'y'), 0, &sent));
		Sleep(1);
	}
	whole(2000);
	const DWORD since = GetTickCount();
	delete r;
	const DWORD took = GetTickCount() - since;
	printf("the relay gone in %u ms\n", (unsigned)took);
	CHECK(took < 1000);
	CHECK(!interface::probe_connect("127.0.0.1", "29411"));
	r = client::start_lan_relay("127.0.0.1", "29411", PIPE, &error);
	CHECK(r);
	whole(3000);
	delete r;
	printf("%i served whole\n", (int)served);
	fflush(stdout);
	_exit(0);
}
EOF
docker run --rm --network none --security-opt label=disable --user "$(id -u):$(id -g)" \
	-e HOME="$t" -e WINEDEBUG=-all -v "$here:$here:ro" -v "$t:$t" -w "$t" "$image" bash -c "
	set -e
	x86_64-w64-mingw32-g++-posix -O1 -std=c++11 -static -I'$here/src' -I'$here/3rdparty/c55lib' -I'$t' -DNO_PSAPI t.cpp \
		'$here/src/client/pipe_stream.cpp' '$here/src/impl/tcpsocket.cpp' \
		'$here/src/core/log.cpp' '$here/src/impl/fs.cpp' \
		'$here'/3rdparty/c55lib/c55/*.cpp \$(ls '$here'/src/impl/windows/*.cpp) \
		-o t.exe -luserenv -lws2_32 -liphlpapi -ldbghelp -lpsapi -lbcrypt
	timeout 90 \$(command -v wine64 || command -v wine) t.exe" > "$t/out" 2>&1 ||
	fail "$(grep -m5 "FAIL\|error\|answer\|undefined" "$t/out" || tail -5 "$t/out")"
grep -q "462 served whole" "$t/out" || fail "$(tail -5 "$t/out")"
echo "PASS: 300 connections in a row and 16 at once relayed from 127.0.0.1 to the server's pipe, each answer whole; a taken port refused, the relay's own not shared; $(grep -a "gone in" "$t/out" | tr -d "\r") with two that do not read"
# vim: set noet ts=4 sw=4:
