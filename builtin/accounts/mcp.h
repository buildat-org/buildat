// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "accounts/api.h"
#include "network/api.h"
#include "core/log.h"
#include "core/json.h"
#include "core/version.h"
#include "interface/address.h"
#include "interface/os.h"
#include <cstdio>
#include <cstdlib>
#include <random>
#ifndef _WIN32
	#include <unistd.h>
#else
	// [WIN_KIT_BUILD] Camera::say()'s write and read()'s read (mingw's;
	// there no camera_launcher is given, so they are never called)
	#include <io.h>
#endif

// [FP_MCP] **An app's MCP endpoint** (Kit's, [KIT_AGENTS], and the
// floorplanner's): what the two share of POST /api/v1/mcp -- MCP's
// Streamable HTTP without its stream, JSON-RPC 2.0 one message a request,
// the bearer an agent token of builtin/accounts (or a sign-in's,
// oauth.h) -- the answers that come later than their request (Waits), and
// the server's camera, a headless client of the server's own started by
// src/server/confine.h's launcher (Camera). The app names its tools and
// answers them; everything here says the same to every app's agent.
namespace accounts { namespace mcp
{
	inline ss_ base64(const ss_ &d)
	{
		static const char *B = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
				"0123456789+/";
		ss_ o;
		for(size_t i = 0; i < d.size(); i += 3){
			const uint32_t n = (uint32_t)(uint8_t)d[i] << 16 |
					(i + 1 < d.size() ? (uint32_t)(uint8_t)d[i + 1] << 8 : 0) |
					(i + 2 < d.size() ? (uint32_t)(uint8_t)d[i + 2] : 0);
			o += B[n >> 18 & 63];
			o += B[n >> 12 & 63];
			o += i + 1 < d.size() ? B[n >> 6 & 63] : '=';
			o += i + 2 < d.size() ? B[n & 63] : '=';
		}
		return o;
	}

	inline bool version_ok(const ss_ &v)
	{
		return v == "2025-11-25" || v == "2025-06-18" || v == "2025-03-26";
	}

	// A tools/call's result: the text, then the pictures; note: a second
	// text (the first may be JSON), "" for none
	inline json::Value result(const ss_ &text, bool failed,
			const sv_<ss_> &pngs, const ss_ &note = "")
	{
		json::Value res = json::object(), content = json::array(),
				c = json::object();
		c.set("type", "text");
		c.set("text", text);
		content.append(c);
		if(!note.empty()){
			json::Value n = json::object();
			n.set("type", "text");
			n.set("text", note);
			content.append(n);
		}
		for(const ss_ &png : pngs){
			json::Value i = json::object();
			i.set("type", "image");
			i.set("data", base64(png));
			i.set("mimeType", "image/png");
			content.append(i);
		}
		res.set("content", content);
		res.set("isError", failed);
		return res;
	}

	// **A tool whose answer comes later** (a thread's, a client's): the
	// HTTP request it came in, by the app's key, answered by answer().
	// late: what is said past 8 s, the network's ten seconds near ("": the
	// app's default, tick()'s)
	struct Wait {
		size_t http = 0;
		json::Value id;
		int64_t since = 0;
		ss_ late;
		ss_ note; // result()'s
	};
	struct Waits: std::map<size_t, Wait>
	{
		void keep(size_t key, size_t http, const json::Value &id,
				const ss_ &late, const ss_ &note = "")
		{
			Wait &w = (*this)[key];
			w.http = http;
			w.id = id;
			w.since = interface::os::time_us();
			w.late = late;
			w.note = note;
		}

		// false: no request waits by that key
		bool answer(interface::Server *server, size_t key, const ss_ &text,
				bool failed, const sv_<ss_> &pngs = sv_<ss_>())
		{
			auto w = find(key);
			if(w == end())
				return false;
			json::Value o = json::object();
			o.set("jsonrpc", "2.0");
			o.set("id", w->second.id);
			o.set("result", result(text, failed, pngs, w->second.note));
			const size_t http = w->second.http;
			erase(w);
			network::access(server, [&](network::Interface *i){
				i->http_respond(http, 200, "application/json", o.stringify(), "");
			});
			return true;
		}

		// Those waiting past 8 s answered: said to be on their way
		void tick(interface::Server *server, const ss_ &late)
		{
			const int64_t now = interface::os::time_us();
			sv_<std::pair<size_t, ss_>> due;
			for(auto &w : *this)
				if(now - w.second.since > 8000000)
					due.push_back(std::make_pair(w.first, w.second.late));
			for(auto &l : due)
				answer(server, l.first, !l.second.empty() ? l.second : late, false);
		}
	};

	// A tools/call's answer, the app's: its text, whether it failed, its
	// pictures; defer: the key its answer comes by later (Waits), with late;
	// note: result()'s
	struct Call {
		ss_ text;
		bool failed = false;
		sv_<ss_> pngs;
		size_t defer = 0;
		ss_ late;
		ss_ note;
	};

	// **The endpoint**: the app's name and hooks. The rest is the same for
	// every app: the token (a refusal's 401 names the sign-in's metadata),
	// the rates (calls_per_min a token, fails_per_min refusals a network),
	// the protocol's versions, initialize, ping, tools/list, tools/call
	struct Endpoint
	{
		const char *module = "";
		const char *server_name = ""; // serverInfo's
		int calls_per_min = 120;
		int fails_per_min = 30;
		network::RateTable rates;
		// Agent access turned off: every agent of the app's ended
		std::function<void()> on_off;
		// A known token refused (its account banned): that agent ended
		std::function<void(const ss_ &id)> on_banned;
		std::function<ss_(const accounts::Interface::AgentToken&)> instructions;
		// The tools this token's agent may call, appended
		std::function<void(const accounts::Interface::AgentToken&,
				json::Value &tools)> list;
		std::function<bool(const ss_ &name)> has_tool;
		std::function<void(const accounts::Interface::AgentToken&,
				const ss_ &name, const json::Value &args, Call &c)> call;

		void serve(interface::Server *server, const network::HttpRequest &r,
				Waits &waits)
		{
			using json::jstr;
			auto respond = [&](int status, const ss_ &body, const ss_ &extra){
				network::access(server, [&](network::Interface *i){
					i->http_respond(r.peer, status, "application/json", body, extra);
				});
			};
			auto reply = [&](const json::Value &id, const char *key,
					const json::Value &v, int status, const ss_ &extra){
				json::Value o = json::object();
				o.set("jsonrpc", "2.0");
				o.set("id", id);
				o.set(key, v);
				respond(status, o.stringify(), extra);
			};
			auto error = [&](int status, const json::Value &id, int code,
					const ss_ &message, const ss_ &extra = ""){
				json::Value e = json::object();
				e.set("code", (int64_t)code);
				e.set("message", message);
				reply(id, "error", e, status, extra);
			};
			if(r.method != "POST")
				return error(405, json::null(), -32600, "POST only: this server "
						"opens no stream", "Allow: POST\r\n");
			if(!r.origin.empty())
				return error(403, json::null(), -32600, "Not from a page in a "
						"browser: an agent token is for an agent's tool");
			ss_ host = r.address, port;
			interface::split_host_port(r.address, &host, &port, "0");
			const ss_ bin = network::address_bin(host);
			if(!rates.ok("mcp_fail", bin, fails_per_min, 60, false))
				return error(429, json::null(), -32000, "Too many refused requests "
						"from your network: wait a minute");
			const ss_ auth = r.header("authorization");
			ss_ token;
			if(auth.size() > 7 && (auth.compare(0, 7, "Bearer ") == 0 ||
					auth.compare(0, 7, "bearer ") == 0))
				token = auth.substr(7);
			while(!token.empty() && token.back() == ' ')
				token.pop_back();
			accounts::Interface::AgentToken at;
			ss_ why = "no accounts on this server";
			accounts::access(server, [&](accounts::Interface *i){
				why = i->check_agent(token, at);
			});
			if(why == "off"){
				on_off();
				return error(403, json::null(), -32001, "Agent access is off on "
						"this server: its Host turned it off on the Accounts page");
			}
			if(!why.empty()){
				// [KIT_AGENTS_OAUTH] A try is a token that matches nothing: none
				// (a tool's first probe, before it signs in) and a known one
				// refused (its hour's access token expired, its account banned)
				// are routine, and a hosted tool's users share its network
				if(!token.empty() && at.id.empty())
					rates.ok("mcp_fail", bin, fails_per_min, 60);
				log_i(module, "MCP: a request from %s refused: %s", cs(r.address),
						token.empty() ? "no bearer token" : cs(why));
				// The agent of a banned account leaves, told why; an expired
				// token's stays, its refresh coming
				if(!at.id.empty() && why != "expired"){
					on_banned(at.id);
					return error(403, json::null(), -32001, why);
				}
				// [KIT_AGENTS_OAUTH] Where a tool that signs in finds how
				// (builtin/accounts/oauth.h): RFC 9728's metadata of this
				// endpoint, by the URL the tool used
				const ss_ origin = network::public_origin(r);
				return error(401, json::null(), -32001, token.empty() ?
						"No agent token: sign in, or make one on My account, "
						"Connect an agent..." : "Not an agent token of this "
						"server's (revoked, expired, its account gone, or "
						"mistyped): sign in again, or make one on My account, "
						"Connect an agent...", "WWW-Authenticate: Bearer"+
						(origin.empty() ? ss_() : " resource_metadata=\""+origin+
						"/.well-known/oauth-protected-resource/api/v1/mcp\", "
						"scope=\"builder\"")+(token.empty() ? ss_() :
						ss_(origin.empty() ? " " : ", ")+"error=\"invalid_token\"")+
						"\r\n");
			}
			const ss_ pv = r.header("mcp-protocol-version");
			if(!pv.empty() && !version_ok(pv))
				return error(400, json::null(), -32600, "MCP-Protocol-Version "+
						pv.substr(0, 32)+": this server speaks 2025-11-25, "
						"2025-06-18 and 2025-03-26");
			const json::Value j = json::load_string(r.body.c_str());
			if(j.is_undefined())
				return error(400, json::null(), -32700, "Not JSON");
			if(!j.is_object() || jstr(j, "jsonrpc") != "2.0")
				return error(400, json::null(), -32600, "Expected one JSON-RPC 2.0 "
						"message, an object (no batches)");
			const json::Value &id = j.get("id");
			// A notification (notifications/initialized) or a response: taken
			if(id.is_undefined() || !j.get("method").is_string())
				return respond(202, "", "");
			if(!id.is_string() && !id.is_number())
				return error(400, json::null(), -32600, "id: a string or a number");
			const ss_ method = jstr(j, "method");
			const json::Value &params = j.get("params");
			const bool calls_ok = rates.ok("mcp", at.id, calls_per_min, 60);
			if(!calls_ok && method != "tools/call")
				return error(429, id, -32000, "Over "+itos(calls_per_min)+
						" requests a minute: wait");
			if(method == "initialize"){
				const ss_ want = params.is_object() ?
						jstr(params, "protocolVersion") : "";
				json::Value res = json::object(), caps = json::object(),
						tl = json::object(), info = json::object();
				res.set("protocolVersion", version_ok(want) ? want :
						ss_("2025-11-25"));
				tl.set("listChanged", false);
				caps.set("tools", tl);
				res.set("capabilities", caps);
				info.set("name", server_name);
				info.set("version", ss_(BUILDAT_VERSION));
				res.set("serverInfo", info);
				// The guide, as Claude Code puts it into the model's context
				res.set("instructions", instructions(at));
				log_i(module, "MCP: %s's agent (\"%s\", %s token) from %s, "
						"protocol %s", cs(at.name), cs(at.label), cs(at.scope),
						cs(r.address), cs(res.get("protocolVersion").as_string()));
				return reply(id, "result", res, 200, "");
			}
			if(method == "ping")
				return reply(id, "result", json::object(), 200, "");
			if(method == "tools/list"){
				json::Value tools = json::array(), res = json::object();
				list(at, tools);
				res.set("tools", tools);
				return reply(id, "result", res, 200, "");
			}
			if(method == "tools/call"){
				const ss_ name = params.is_object() ? jstr(params, "name") : "";
				const json::Value &args = params.is_object() ?
						params.get("arguments") : json::Value();
				if(!has_tool(name))
					return error(200, id, -32602, "No tool \""+name.substr(0, 64)+
							"\"");
				if(!args.is_undefined() && !args.is_object())
					return error(200, id, -32602, "arguments: an object");
				Call c;
				c.failed = !calls_ok;
				if(c.failed)
					c.text = "Over "+itos(calls_per_min)+" calls a minute: wait";
				else
					call(at, name, args, c);
				// Its answer later (Waits::answer())
				if(c.defer && !c.failed)
					return waits.keep(c.defer, r.peer, id, c.late, c.note);
				return reply(id, "result", result(c.text, c.failed, c.pngs,
						c.note), 200, "");
			}
			// A client of MCP's stateless versions after 2025-11-25 asks this
			// first; refused, it falls back to initialize
			return error(method == "server/discover" ? 400 : 200, id, -32601,
					"No method \""+method.substr(0, 64)+"\" (this server speaks "
					"MCP 2025-11-25 and before)");
		}
	};

	// [KIT_AGENT_NEXT_1] **The server's camera**: a client of the server's
	// own, which draws an agent's pictures. src/server/confine.h's launcher,
	// forked before the server's box, starts it in a box of its own: on
	// SDL's offscreen driver (tried first; EGL and a GL, Mesa's llvmpipe
	// with no GPU), else on the X display the host gave (--camera-display),
	// else refused saying what the host needs. One a server, started at the
	// app's first need, stopped by the app when unused for idle_us()
	// (BUILDAT_CAMERA_IDLE_S, 180) and when the Host turns it off
	// (accounts' camera_on(), the Accounts page). It logs in by a secret
	// made here for that start (accounts' expect_camera(): once, from
	// loopback): no account, no rights, not in the counts.
	struct Camera
	{
		const char *module;
		// The launcher's pipes (-1: none; parsed: looked for)
		int req = -1, ans = -1;
		bool parsed = false;
		ss_ got;
		// Started (the launcher asked) and its process; its mode (offscreen,
		// x11) and whether offscreen failed (x11 from then on)
		bool running = false;
		int pid = 0;
		ss_ mode;
		bool no_offscreen = false;
		// Its peer once joined, and in (the app says)
		size_t peer = 0;
		bool ready = false;
		int64_t started = 0, used = 0, checked = 0;
		// Told to draw IDLE_FPS (pace())
		bool slow = false;
		// Why the last start ended
		ss_ failed;

		Camera(const char *module): module(module){}

		// A call's answer within the network's 10 s (Waits::tick()'s 8)
		static const int64_t CALL_US = 7500000;
		static const int64_t JOIN_US = 40000000;

		static int64_t idle_us()
		{
			const char *e = getenv("BUILDAT_CAMERA_IDLE_S");
			const int s = e ? atoi(e) : 0;
			return (s > 0 ? s : 180) * 1000000LL;
		}

		void say(const ss_ &line)
		{
			if(req < 0)
				return;
			const ss_ l = line+"\n";
			if(write(req, l.data(), l.size()) != (ssize_t)l.size())
				log_w(module, "The camera's launcher took no \"%s\"",
						cs(line.substr(0, line.find(' '))));
		}

		// [KIT_AGENT_FEEDBACK_1117] Idle 2 s, it draws IDLE_FPS frames a
		// second, else 20 (confine.cpp's max_fps): its frames were most of
		// its CPU (llvmpipe, 24 % of a core at 20). Back at 20 before a
		// call's work is sent, the first frame 1 / IDLE_FPS s away at most
		static const int IDLE_FPS = 4;
		void pace(bool to_slow)
		{
			if(to_slow == slow || !running)
				return;
			slow = to_slow;
			say("cmd max_fps "+itos(slow ? IDLE_FPS : 20));
			log_i(module, "The server's camera at %i frames a second%s",
					slow ? IDLE_FPS : 20, slow ? " (idle)" : "");
		}

		// "" when it may run, else why not; app_has: the app uses one
		ss_ allowed(interface::Server *server, bool app_has)
		{
			if(!parsed){
				parsed = true;
				int r = -1, a = -1;
				if(sscanf(server->get_config().get<ss_>("camera_launcher").c_str(),
						"%d %d", &r, &a) == 2 && r >= 0 && a >= 0){
					req = r;
					ans = a;
				}
			}
			if(!app_has)
				return "this app has no server camera";
			if(req < 0)
				return "this server cannot start one (it needs Linux and its "
						"client, bin/buildat, beside the server; a server in a "
						"browser has none)";
			bool on = false;
			if(server->has_module("accounts"))
				accounts::access(server, [&](accounts::Interface *i){
					on = i->camera_on();
				});
			if(!on)
				return "the server's camera is off (its Host's setting on the "
						"Accounts page)";
			return "";
		}

		// Started unless it runs: "" or why not
		ss_ start(interface::Server *server, bool app_has)
		{
			const ss_ why = allowed(server, app_has);
			if(!why.empty())
				return why;
			used = interface::os::time_us();
			if(running){
				pace(false);
				return "";
			}
			slow = false;
			mode = no_offscreen ? "x11" : "offscreen";
			std::random_device rd;
			char secret[48];
			snprintf(secret, sizeof secret, "cam_%08x%08x%08x%08x", rd(), rd(),
					rd(), rd());
			accounts::access(server, [&](accounts::Interface *i){
				i->expect_camera(secret);
			});
			running = true;
			pid = 0;
			peer = 0;
			ready = false;
			failed.clear();
			started = used;
			say("start "+mode+" 320 240 "+secret);
			log_i(module, "The server's camera starts (%s)", mode == "x11" ?
					"on the host's X display" : "SDL's offscreen driver");
			return "";
		}

		// before: the app's own end of it, after the line logged
		void stop(interface::Server *server, const ss_ &why,
				const std::function<void()> &before = nullptr)
		{
			if(!running)
				return;
			log_i(module, "The server's camera stops: %s", cs(why));
			if(before)
				before();
			say("stop");
			accounts::access(server, [&](accounts::Interface *i){
				i->expect_camera("");
			});
			running = false;
			pid = 0;
			ready = false;
		}

		// The launcher's answers
		void read_answers(interface::Server *server)
		{
			if(ans < 0)
				return;
			char buf[512];
			ssize_t n;
			while((n = ::read(ans, buf, sizeof buf)) > 0){
				got.append(buf, n);
				if(got.size() > 8192)
					got.erase(0, got.size() - 8192);
			}
			size_t nl;
			while((nl = got.find('\n')) != ss_::npos){
				const ss_ line = got.substr(0, nl);
				got.erase(0, nl + 1);
				if(line.compare(0, 8, "started ") == 0){
					if(running && !pid){
						pid = atoi(line.c_str() + 8);
						log_i(module, "The server's camera is process %i", pid);
					}
				} else if(line.compare(0, 8, "refused ") == 0){
					if(!running)
						continue;
					running = false;
					const ss_ why = line.substr(8);
					failed = why != "no display" ? "its launcher refused it: "+
							why : no_offscreen ? "it could not draw off-screen "
							"(SDL's offscreen driver needs EGL and a GL; Debian: "
							"apt-get install libgl1 libegl1 libegl-mesa0 "
							"libgl1-mesa-dri libcurl4), and the server was given no X "
							"display. "
							"Its host installs those, or starts it with "
							"--camera-display :N (or BUILDAT_CAMERA_DISPLAY=:N), an X "
							"server of its own such as `Xvfb :N -screen 0 1280x800x24` "
							"with Mesa's software GL" :
							"no X display";
					log_w(module, "The server's camera did not start: %s", cs(why));
				} else if(line.compare(0, 7, "exited ") == 0){
					if(!running || !pid)
						continue;
					const ss_ how = line.substr(7);
					running = false;
					pid = 0;
					// Any end before it was in: SDL 2.32 has the driver, so EGL
					// or a GL is what is missing (no word of that in "how")
					if(!ready && mode == "offscreen"){
						no_offscreen = true;
						log_i(module, "The server's camera could not draw "
								"off-screen (%s): the host's X display next",
								cs(how));
						start(server, true);
						continue;
					}
					failed = ss_(ready ? "it stopped, " : "it did not start, ")+how;
					log_w(module, "The server's camera: %s", cs(failed));
				}
			}
		}

		// Whether a joined client named `name` is the camera (accounts says),
		// its peer noted at its first
		bool joined(interface::Server *server, size_t p, const ss_ &name)
		{
			if(name != accounts::CAMERA_NAME)
				return false;
			if(p == peer)
				return true;
			bool is = false;
			if(running && server->has_module("accounts"))
				accounts::access(server, [&](accounts::Interface *i){
					is = i->is_camera(p);
				});
			if(!is)
				return false;
			peer = p;
			log_i(module, "The server's camera joined, peer %zu", p);
			return true;
		}
	};
}}
// vim: set noet ts=4 sw=4:
