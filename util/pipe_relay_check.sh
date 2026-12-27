#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# cost: ~20s (2026-12-27)
# drives: src/client/pipe_stream.cpp builtin/network/network.cpp src/impl/tcpsocket.cpp
# [MCP_LOCAL_WINDOWS] The Windows client's relay of loopback (and the LAN)
# to a boxed server's pipe, cross-compiled and run under Wine in the
# packaging image: src/client/pipe_stream.cpp's start_lan_relay() against
# network.cpp's own PipeSocket. A port another program listens at is
# refused; each connection comes with its head line, its answer whole
# (300 kB, closed at once after the last write), 300 in a row; the port is
# closed when the relay is gone. The page's address is accounts.lua's own
# asserts. Skipped without docker or the image.
# simplified: Wine's pipes; real Windows' are tried by hand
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
		CHECK(in == "BUILDAT-RELAY 127.0.0.1\nGET / HTTP/1.1\r\n\r\n");
		CHECK(s.send_fd(ss_(served % 10 ? 1000 : 300000, 'x')+"end"));
		served++;
	}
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
	client::LanRelay *r = client::start_lan_relay("127.0.0.1", "29411", PIPE,
			&error);
	CHECK(r);
	for(int i = 0; i < 300; i++){
		sp_<interface::TCPSocket> s(interface::createTCPSocket());
		CHECK(s->connect_fd("127.0.0.1", "29411"));
		CHECK(s->send_fd("GET / HTTP/1.1\r\n\r\n"));
		ss_ got;
		char buf[65536];
		int n;
		while((n = recv(s->fd(), buf, sizeof buf, 0)) > 0)
			got.append(buf, n);
		if(got.size() != (size_t)(i % 10 ? 1003 : 300003))
			printf("answer %i: %u bytes\n", i, (unsigned)got.size());
		CHECK(n == 0 && got.size() == (size_t)(i % 10 ? 1003 : 300003));
	}
	delete r;
	CHECK(!interface::probe_connect("127.0.0.1", "29411"));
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
grep -q "300 served whole" "$t/out" || fail "$(tail -5 "$t/out")"
echo "PASS: 300 connections relayed from 127.0.0.1 to the server's pipe, each answer whole; a taken port refused"
# vim: set noet ts=4 sw=4:
