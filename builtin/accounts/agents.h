// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// accounts.cpp's agent tokens and OAuth for agents: Module's members,
// included inside struct Module where they stood.
	// -- [KIT_AGENTS] Agent tokens (api.h)

	bool agents_on()
	{
		ss_ v;
		return !(m_store && m_store->get("access/agents_off", v));
	}

	static ss_ agent_key(const ss_ &token)
	{
		return "agent/"+interface::sha256::hex(
				interface::sha256::calculate(token));
	}

	// What a join refuses an account: its ban (by name, and by the
	// address where there is one), a blocklist's this server follows; ""
	// for none. A sign-in's, a refresh's and each agent token's use.
	ss_ ban_of(const ss_ &name, const ss_ &address)
	{
		ss_ why = banned(name, address);
		if(why.empty() && !is_admin(name) && level(name) < LV_MODERATOR &&
				id_blocked(name))
			why = "Banned by a blocklist this server follows";
		return why;
	}

	ss_ check_agent(const ss_ &token, AgentToken &out)
	{
		if(!m_store)
			return "the server is starting";
		if(!agents_on())
			return "off";
		AgentRecord a;
		ss_ data, key, gid, secret;
		const int64_t now = interface::os::wall_us();
		const char *gone = "not an agent token of this server (revoked, or "
				"its account deleted)";
		// [KIT_AGENTS_OAUTH] A sign-in's access token, its grant's current one
		if(oauth_split(token, "bao_", gid, secret)){
			key = "agent/"+gid;
			if(!m_store->get(key, data) || !unpack(data, a) ||
					a.access.empty() || !exists(a.name) ||
					!oauth_same(oauth_sha(secret), a.access))
				return gone;
		} else {
			key = agent_key(token);
			if(token.size() < 32 || token.size() > 100 ||
					!m_store->get(key, data) || !unpack(data, a) ||
					!a.access.empty() || !exists(a.name))
				return gone;
		}
		// A token of this server's: refused from here with its id said
		out.id = key.substr(6);
		if(!a.access.empty() && now >= a.access_until_us)
			return "expired";
		// The account's ban, not an address's: the address here is the
		// tool's server's, which a builder's ban is not
		const ss_ ban = ban_of(a.name, "");
		if(!ban.empty())
			return ban;
		if(now - a.used_us > 60LL * 1000000){
			a.used_us = now;
			m_store->set(key, pack(a));
		}
		out.name = a.name;
		out.scope = a.scope;
		out.label = a.label;
		return "";
	}

	// A line of text, at most n bytes (not cut inside a UTF-8 sequence)
	static ss_ line_text(const ss_ &s, size_t n)
	{
		ss_ line;
		for(char c : s)
			if((unsigned char)c >= 32 && c != 127)
				line += c;
		size_t end = std::min<size_t>(line.size(), n);
		while(end < line.size() && end > 0 &&
				((unsigned char)line[end] & 0xc0) == 0x80)
			end--;
		return line.substr(0, end);
	}

	// An account's agent tokens by their making, oldest first; a
	// sign-in's whose refresh token has ended is gone
	std::map<std::pair<int64_t, ss_>, AgentRecord> agents_of(const ss_ &name)
	{
		std::map<std::pair<int64_t, ss_>, AgentRecord> mine;
		const int64_t now = interface::os::wall_us();
		for(const ss_ &key : m_store->list("agent/")){
			ss_ data;
			AgentRecord a;
			if(!m_store->get(key, data) || !unpack(data, a) || a.name != name)
				continue;
			if(!a.access.empty() && now >= a.refresh_until_us)
				agent_gone(key.substr(6), a, "ended, unused for 90 days");
			else
				mine[std::make_pair(a.made_us, key.substr(6))] = a;
		}
		return mine;
	}

	void agent_gone(const ss_ &id, const AgentRecord &a, const ss_ &why)
	{
		m_store->remove("agent/"+id);
		log_i(MODULE, "%s's agent token %s (\"%s\") %s", cs(a.name),
				cs(id.substr(0, 8)), cs(a.label), cs(why));
		m_server->emit_event("accounts:agent_revoked", new Login(0, id));
	}

	static ss_ utc_text(int64_t us)
	{
		if(!us)
			return "never";
		char buf[40];
		const struct tm tm_ = interface::os::utc_tm(us / 1000000);
		strftime(buf, sizeof buf, "%Y-%m-%d %H:%M UTC", &tm_);
		return buf;
	}

	// My account's "Connect an agent..." (accounts.lua's agents_page), by
	// network::answer_request: {"cmd": "list"}, {"cmd": "make", "scope",
	// "label"} (the one answer with "token" in it) or {"cmd": "revoke",
	// "token_id"} ("id" is the request's); each answered with {"on",
	// "admin", "tokens": [{"id", "label", "scope", "made", "used"}]}.
	// [HEARTH_POST_API] With "account", another account's, the Host's only
	// (the Accounts page's Tokens..., in any app): made in builder scope
	void on_agent_req(const network::Packet &packet)
	{
		auto it = m_peers.find(packet.sender);
		const ss_ name = it == m_peers.end() || it->second.guest ||
				!it->second.agent_id.empty() ? "" :
				it->second.name;
		// (before the answer: the page shows the address with it)
		if(!name.empty())
			open_loopback(packet.sender);
		network::answer_request(m_server, packet, "accounts:agent:res", name,
				m_store ? "" : "the server is starting",
				[&](const json::Value &req){
			const ss_ account = jstr(req, "account");
			if(jstr(req, "cmd") == "make" && !confirmed(packet.sender))
				throw Exception(confirm_text(name));
			if(account.empty() || account == name)
				return agent_request(name, req);
			if(!is_admin(name))
				throw Exception("Only the "+level_name(LV_ADMIN)+" makes "
						"another account's agent tokens");
			if(!exists(account))
				throw Exception("No such account");
			return agent_request(account, req, name);
		});
	}

	// by: the Host, for another account's (on_agent_req())
	json::Value agent_request(const ss_ &name, const json::Value &req,
			const ss_ &by = "")
	{
		const ss_ cmd = jstr(req, "cmd");
		const ss_ whose = by.empty() ? ss_("You have") : name+" has";
		json::Value out = json::object();
		// By their making, oldest first
		std::map<std::pair<int64_t, ss_>, AgentRecord> mine = agents_of(name);
		if(cmd == "make"){
			const ss_ scope = jstr(req, "scope");
			if(!agents_on())
				throw Exception("Agent access is off on this server");
			if(scope != "builder" && scope != "admin")
				throw Exception("The scope must be builder or admin");
			if(scope == "admin" && (!is_admin(name) || !by.empty()))
				throw Exception("Only the "+level_name(LV_ADMIN)+
						" can make an admin token, for itself");
			// Without an agents app (Hearth: Hello.agents 0) an account's
			// tokens are the Host's to make, on its Tokens... page; one
			// made by the account itself would be listed to no one but the
			// Host, and stand past a reset of its password
			if(by.empty() && !agents_app() && !is_admin(name))
				throw Exception("On this server the "+level_name(LV_ADMIN)+
						" makes agent tokens");
			if(mine.size() >= AGENTS_A_USER)
				throw Exception(whose+" "+itos(AGENTS_A_USER)+" agent "
						"tokens: revoke one first");
			ss_ label = line_text(jstr(req, "label"), 40);
			if(label.empty())
				label = "agent";
			std::random_device rd;
			ss_ bits(32, '\0');
			for(char &c : bits)
				c = (char)(rd() & 0xff);
			const ss_ token = "bat_"+interface::sha256::hex(bits);
			AgentRecord a;
			a.name = name;
			a.scope = scope;
			a.label = label;
			a.made_us = interface::os::wall_us();
			const ss_ key = agent_key(token);
			m_store->set(key, pack(a));
			mine[std::make_pair(a.made_us, key.substr(6))] = a;
			log_i(MODULE, "%s made an agent token %s (%s, \"%s\")%s",
					cs(by.empty() ? name : by), cs(key.substr(6, 8)), cs(scope),
					cs(label), by.empty() ? "" : cs(" for "+name));
			out.set("token", token);
		} else if(cmd == "revoke"){
			const ss_ id = jstr(req, "token_id");
			bool found = false;
			for(auto it = mine.begin(); it != mine.end(); ++it){
				if(it->first.second != id || id.empty())
					continue;
				m_store->remove("agent/"+id);
				log_i(MODULE, "%s revoked the agent token %s (\"%s\")%s",
						cs(by.empty() ? name : by), cs(id.substr(0, 8)),
						cs(it->second.label), by.empty() ? "" :
						cs(" of "+name));
				m_server->emit_event("accounts:agent_revoked", new Login(0, id));
				mine.erase(it);
				found = true;
				break;
			}
			if(!found)
				throw Exception(by.empty() ? "No such agent token of yours" :
						"No such agent token of "+name);
		} else if(cmd != "list"){
			throw Exception("No such request");
		}
		json::Value tokens = json::array();
		for(auto &m : mine){
			json::Value t = json::object();
			t.set("id", m.first.second);
			t.set("label", m.second.label);
			t.set("scope", m.second.scope);
			t.set("made", utc_text(m.second.made_us));
			t.set("used", utc_text(m.second.used_us));
			// [KIT_AGENTS_OAUTH] a sign-in's, labelled by its client's name
			t.set("signed_in", !m.second.access.empty());
			tokens.append(t);
		}
		out.set("on", agents_on());
		out.set("admin", is_admin(name));
		out.set("tokens", tokens);
		return out;
	}

	// -- [KIT_AGENTS_OAUTH] OAuth for agents (oauth.h)
	//
	// MCP's authorization spec (2025-11-25, 2025-06-18's) for Kit's MCP
	// endpoint, so that a tool that signs in by OAuth only (claude.ai's and
	// ChatGPT's connectors; Claude Code's or Cursor's remote server with no
	// header set) connects by the URL alone. This server is the
	// authorization server, and Kit's endpoint its one protected resource:
	// - discovery: RFC 9728's metadata of the resource at
	//   /.well-known/oauth-protected-resource/api/v1/mcp (and without the
	//   path), which Kit's 401 names; RFC 8414's at
	//   /.well-known/oauth-authorization-server. The issuer is the origin
	//   the client reached (network::public_origin()), the endpoints
	//   /api/v1/oauth/register, /authorize and /token;
	// - RFC 7591's open registration, capped by count, size and rate, a
	//   client unused expiring (oauth.h). No Client ID Metadata Documents:
	//   an outgoing fetch of any URL (SSRF to guard against) for what every
	//   such client also does by registration;
	// - the authorization code, PKCE S256 only, RFC 8707's resource being
	//   this endpoint's URL; the code is good once, for OAUTH_CODE_US, for
	//   its client, redirect URI, resource and account, and one taken again
	//   ends what it gave (OAuth 2.1 4.1.3); redirect URIs as registered,
	//   exactly;
	// - /authorize's page (oauth_page()): the account's password and then
	//   its TOTP code, under the address's waits as a join's; or a Starport
	//   ID through the Starport's own window, an ID linked to an account
	//   here (the join with it made that); then Allow or Deny; an admin
	//   then has a step of its own, a box "Also allow the Host's actions",
	//   unticked: the grant's scope admin with it ticked, else builder,
	//   whatever scope the tool asked for;
	// - what it gives is an agent token of the account's (api.h), its
	//   rights and limits, listed on My account by the client's name and
	//   revoked there: an access token for OAUTH_ACCESS_US (MCP: short-
	//   lived) and a refresh token rotated at each use (MCP: so for a
	//   public client), for KEEP_US from its last use; any of its grant's
	//   but the current one used ends the grant (OAuth 2.1 4.3.1: one of
	//   the two who have it stole it; the one before, or older where the
	//   thief rotated twice). A new sign-in of the same client and account
	//   replaces its grant.
	// The forms are taken from this page's own origin only; /token and
	// /register answer the tools' servers, which send no Origin, and send
	// no CORS: a request with an Origin (a page's) is refused there, and
	// /register takes JSON only (a page's no-cors fetch sends none). A
	// refusal before the user acts is shown on the page with a link back,
	// never a redirect (RFC 9700 4.11.2: any registered client's would be
	// anyone's phishing link); Deny and a sign-in go back by themselves.
	// From a trusted proxy the Host is checked (oauth_host_problem()). An
	// account's ban ends what its grant does at the refresh and at each
	// use (check_agent()). No token, code or form value is logged.
	// simplified: no revocation endpoint (RFC 7009): a tool removed at its
	// end leaves its grant on My account until revoked there or ended
	struct OAuthRequest
	{
		ss_ client, redirect, state, challenge, resource;
		bool redirect_given = false;
		ss_ totp_name; // its password was right: the code waits
		// Signed in (how), an admin: the Host's box waits
		ss_ admin_name, admin_how;
		int tries = 0;
		int64_t until_us = 0;
	};
	struct OAuthCode
	{
		ss_ client, redirect, challenge, resource, scope, name;
		bool redirect_given = false;
		ss_ grant; // what it gave, once taken
		int64_t until_us = 0;
	};
	// By the page's id (its forms' rid), by the code's sha256
	std::map<ss_, OAuthRequest> m_oauth_requests;
	std::map<ss_, OAuthCode> m_oauth_codes;
	network::RateTable m_oauth_rates;
	int64_t m_oauth_swept_us = 0;

	void http_answer(const network::HttpRequest &r, int status,
			const ss_ &type, const ss_ &body, const ss_ &extra)
	{
		network::access(m_server, [&](network::Interface *i){
			i->http_respond(r.peer, status, type, body, extra);
		});
	}

	bool get_client(const ss_ &id, OAuthClient &c)
	{
		ss_ data;
		return interface::sha256::is_hex(id, 32) &&
				m_store->get("oauth_client/"+id, data) && unpack(data, c);
	}

	// **A name rebound to this server** (DNS rebinding): a page of
	// evil.example whose name now resolves to 127.0.0.1 is of the same
	// origin as this server to the browser, and posts its forms from
	// loopback -- a trusted proxy by default (web_trusted_proxies), so its
	// own X-Forwarded-For, a new address each time, would be believed and no
	// failure wait would hold. From a trusted proxy's address (whatever it
	// sends: a browser on this machine is one) the Host is a loopback name,
	// an IP address, or the server's own name: starport.json's "address",
	// the Public address of its Starport settings. "" when it is, else why
	// not, for the page. simplified: one name; a server behind a proxy under
	// two names takes OAuth under the one only
	ss_ oauth_host_problem(const network::HttpRequest &r, const ss_ &origin)
	{
		if(!r.proxied)
			return "";
		ss_ name = origin.substr(origin.find("://") + 3);
		if(name[0] != '[')
			name = name.substr(0, name.find(':'));
		if(oauth_not_rebindable(name))
			return "";
		ss_ own;
		starport_announce::access(m_server, [&](starport_announce::Interface *s){
			own = s->public_host();
		});
		if(name == own)
			return "";
		log_i(MODULE, "OAuth: a request from %s for the name %s refused: not "
				"this server's (its Public address is \"%s\")", cs(r.address),
				cs(name), cs(own));
		return "This server is not set up for the name "+name+": its Host "
				"enters https://"+name+" as the Public address in its Starport "
				"settings";
	}

	// What has ended: the pages and the codes at each call; the clients
	// and the grants once an hour (on_tick)
	void oauth_sweep(bool stored)
	{
		const int64_t now = interface::os::wall_us();
		for(auto it = m_oauth_requests.begin(); it != m_oauth_requests.end();)
			it = now >= it->second.until_us ? m_oauth_requests.erase(it) :
					std::next(it);
		for(auto it = m_oauth_codes.begin(); it != m_oauth_codes.end();)
			it = now >= it->second.until_us ? m_oauth_codes.erase(it) :
					std::next(it);
		if(!stored || !m_store)
			return;
		m_oauth_swept_us = now;
		for(const ss_ &key : m_store->list("oauth_client/")){
			ss_ data;
			OAuthClient c;
			if(!m_store->get(key, data) || !unpack(data, c) || (c.used_us ?
					now - c.used_us > KEEP_US : now - c.made_us > OAUTH_UNUSED_US))
				m_store->remove(key);
		}
		for(const ss_ &key : m_store->list("agent/")){
			ss_ data;
			AgentRecord a;
			if(m_store->get(key, data) && unpack(data, a) && !a.access.empty() &&
					now >= a.refresh_until_us)
				agent_gone(key.substr(6), a, "ended, unused for 90 days");
		}
	}

	void on_http(const network::HttpRequest &r)
	{
		const ss_ &p = r.path;
		// The page's logo and fonts, which an app with pages of its own
		// (Starport, Hearth) serves itself
		if(p.compare(0, 7, "/brand/") == 0 && agents_app()){
			if(!network::serve_brand(m_server, r))
				http_answer(r, 404, "text/plain; charset=utf-8", "Not found\n",
						"");
			return;
		}
		const bool known = p.compare(0, 13, "/.well-known/") == 0;
		const bool kit = agents_app();
		// (another app's /.well-known/ paths are its own)
		if(known ? !kit : p.compare(0, 14, "/api/v1/oauth/") != 0)
			return;
		const ss_ origin = network::public_origin(r);
		if(!m_store || !kit || origin.empty())
			return http_answer(r, 404, "text/plain; charset=utf-8",
					"Not found\n", "");
		oauth_sweep(false);
		if(p == "/api/v1/oauth/authorize")
			return oauth_authorize(r, origin);
		if(p == "/api/v1/oauth/token")
			return oauth_token(r, origin);
		if(p == "/api/v1/oauth/register")
			return oauth_register(r, origin);
		json::Value v = json::object();
		auto list = [](std::initializer_list<const char*> l){
			json::Value a = json::array();
			for(const char *s : l)
				a.append(s);
			return a;
		};
		if(r.method == "GET" && p == "/.well-known/oauth-authorization-server"){
			v.set("issuer", origin);
			v.set("authorization_endpoint", origin+"/api/v1/oauth/authorize");
			v.set("token_endpoint", origin+"/api/v1/oauth/token");
			v.set("registration_endpoint", origin+"/api/v1/oauth/register");
			v.set("response_types_supported", list({"code"}));
			v.set("response_modes_supported", list({"query"}));
			v.set("grant_types_supported",
					list({"authorization_code", "refresh_token"}));
			v.set("code_challenge_methods_supported", list({"S256"}));
			v.set("token_endpoint_auth_methods_supported",
					list({"none", "client_secret_post", "client_secret_basic"}));
			v.set("scopes_supported", list({"builder", "admin"}));
			v.set("authorization_response_iss_parameter_supported", true);
		} else if(r.method == "GET" && (p == "/.well-known/oauth-protected-"
				"resource/api/v1/mcp" || p == "/.well-known/oauth-protected-"
				"resource")){
			json::Value as = json::array();
			as.append(origin);
			v.set("resource", origin+OAUTH_RESOURCE_PATH);
			v.set("authorization_servers", as);
			v.set("bearer_methods_supported", list({"header"}));
			// What a tool asks for when it is not told: the least
			v.set("scopes_supported", list({"builder"}));
			v.set("resource_name", m_server->has_module("kit") ?
					ss_("Buildat Kit (MCP)") : "Buildat "+m_agents_app+" (MCP)");
		} else {
			return http_answer(r, 404, "text/plain; charset=utf-8",
					"Not found\n", "");
		}
		http_answer(r, 200, "application/json", v.stringify(), "");
	}

	// POST /api/v1/oauth/register (RFC 7591), JSON: redirect_uris (1 to 5,
	// oauth_redirect_problem()), client_name, grant_types and
	// response_types (what this server does only), and
	// token_endpoint_auth_method ("none" for a public client; a secret is
	// made for client_secret_post or _basic, the RFC's default)
	void oauth_register(const network::HttpRequest &r, const ss_ &origin)
	{
		auto refuse = [&](int status, const char *error, const ss_ &why){
			json::Value v = json::object();
			v.set("error", error);
			v.set("error_description", why);
			log_i(MODULE, "OAuth: a registration from %s refused: %s",
					cs(r.address), cs(why));
			http_answer(r, status, "application/json", v.stringify(), "");
		};
		if(r.method != "POST")
			return refuse(405, "invalid_request", "POST a client's metadata");
		// A page's, before the network's count: a site its visitors open
		// fills nothing
		if(!r.origin.empty())
			return refuse(403, "invalid_request", "not from a page in a "
					"browser: a tool's server registers");
		ss_ type = r.header("content-type");
		std::transform(type.begin(), type.end(), type.begin(), ::tolower);
		if(type.compare(0, 16, "application/json") != 0)
			return refuse(400, "invalid_client_metadata",
					"Content-Type: application/json");
		const ss_ bad_host = oauth_host_problem(r, origin);
		if(!bad_host.empty())
			return refuse(403, "invalid_request", bad_host);
		if(!m_oauth_rates.ok("register", network::address_bin(r.address),
				OAUTH_REGISTERS, 3600))
			return refuse(429, "invalid_client_metadata", "too many "
					"registrations from your network: try in an hour");
		const json::Value j = r.body.size() > 8192 ? json::Value() :
				json::load_string(r.body.c_str());
		if(!j.is_object())
			return refuse(400, "invalid_client_metadata",
					"one JSON object of at most 8 KiB");
		OAuthClient c;
		const json::Value &ru = j.get("redirect_uris");
		if(!ru.is_array() || ru.size() < 1 || ru.size() > 5)
			return refuse(400, "invalid_redirect_uri",
					"redirect_uris: 1 to 5 of them");
		for(unsigned i = 0; i < ru.size(); i++){
			const ss_ u = ru.at(i).is_string() ? ru.at(i).as_string() : "";
			const ss_ why = oauth_redirect_problem(u);
			if(!why.empty())
				return refuse(400, "invalid_redirect_uri", why);
			c.redirects.push_back(u);
		}
		for(const char *k : {"grant_types", "response_types"}){
			const json::Value &g = j.get(k);
			for(unsigned i = 0; g.is_array() && i < g.size(); i++){
				const ss_ t = g.at(i).is_string() ? g.at(i).as_string() : "";
				if(k[0] == 'g' ? t != "authorization_code" &&
						t != "refresh_token" : t != "code")
					return refuse(400, "invalid_client_metadata", ss_(k)+": "
							"this server does authorization_code, "
							"refresh_token and code only");
			}
		}
		c.auth = jstr(j, "token_endpoint_auth_method");
		if(c.auth.empty())
			c.auth = "client_secret_basic";
		if(c.auth != "none" && c.auth != "client_secret_post" &&
				c.auth != "client_secret_basic")
			return refuse(400, "invalid_client_metadata",
					"token_endpoint_auth_method: none, client_secret_post or "
					"client_secret_basic");
		c.name = line_text(jstr(j, "client_name"), 100);
		size_t n = m_store->list("oauth_client/").size();
		if(n >= OAUTH_CLIENTS){
			oauth_sweep(true);
			n = m_store->list("oauth_client/").size();
		}
		if(n >= OAUTH_CLIENTS){
			// Then the oldest never used in a sign-in (a flood's are such),
			// not a refusal of every new tool
			ss_ oldest;
			int64_t made = INT64_MAX;
			for(const ss_ &key : m_store->list("oauth_client/")){
				ss_ data;
				OAuthClient o;
				if(m_store->get(key, data) && unpack(data, o) && !o.used_us &&
						o.made_us < made){
					made = o.made_us;
					oldest = key;
				}
			}
			if(!oldest.empty()){
				m_store->remove(oldest);
				n--;
				log_i(MODULE, "OAuth: the clients' cap: %s, never used, removed",
						cs(oldest.substr(13, 8)));
			}
		}
		if(n >= OAUTH_CLIENTS)
			return refuse(503, "invalid_client_metadata", "this server has "
					"all the clients it keeps, each in use: try later");
		const ss_ id = oauth_random_hex(16);
		const ss_ secret = c.auth == "none" ? ss_() : oauth_random_hex(32);
		c.secret = secret.empty() ? ss_() : oauth_sha(secret);
		c.made_us = interface::os::wall_us();
		m_store->set("oauth_client/"+id, pack(c));
		ss_ rhost;
		oauth_url_origin(c.redirects[0], &rhost);
		log_i(MODULE, "OAuth: a client registered from %s: \"%s\", back to %s",
				cs(r.address), cs(c.name), cs(rhost));
		json::Value v = json::object(), uris = json::array();
		for(const ss_ &u : c.redirects)
			uris.append(u);
		v.set("client_id", id);
		v.set("client_id_issued_at", (int64_t)(c.made_us / 1000000));
		if(!secret.empty()){
			v.set("client_secret", secret);
			v.set("client_secret_expires_at", (int64_t)0);
		}
		v.set("client_name", c.name);
		v.set("redirect_uris", uris);
		json::Value g = json::array(), rt = json::array();
		g.append("authorization_code");
		g.append("refresh_token");
		rt.append("code");
		v.set("grant_types", g);
		v.set("response_types", rt);
		v.set("token_endpoint_auth_method", c.auth);
		http_answer(r, 201, "application/json", v.stringify(),
				"Cache-Control: no-store\r\n");
	}

	// The page's what-asks part, from its sign-in
	OAuthPage oauth_page_of(const OAuthRequest &q, const ss_ &rid,
			const ss_ &origin)
	{
		OAuthPage page;
		page.kit = m_server->has_module("kit");
		OAuthClient c;
		get_client(q.client, c);
		page.client = c.name;
		page.redirect = q.redirect;
		page.rid = rid;
		page.server = origin.substr(origin.find("://") + 3);
		// The Starports this server is listed on, where an ID signs in;
		// an http one not from an https page (the browser would not fetch)
		starport_announce::access(m_server,
				[&](starport_announce::Interface *s){
			for(auto &l : s->id_listings()){
				const ss_ o = oauth_url_origin(l.first);
				if(!o.empty() && (o.compare(0, 8, "https://") == 0 ||
						origin.compare(0, 7, "http://") == 0))
					page.starports.push_back(std::make_pair(l.first,
							std::make_pair(o, l.second)));
			}
		});
		return page;
	}

	// GET /api/v1/oauth/authorize?response_type=code&client_id&redirect_uri
	// &state&code_challenge&code_challenge_method=S256&scope&resource: the
	// page; its forms POST back here (rid, action allow or deny; name and
	// password, totp, or id_token)
	void oauth_authorize(const network::HttpRequest &r, const ss_ &origin)
	{
		const int64_t now = interface::os::wall_us();
		OAuthPage page;
		page.server = origin.substr(origin.find("://") + 3);
		page.kit = m_server->has_module("kit");
		auto show = [&](int status){
			const std::pair<ss_, ss_> ph = oauth_page(page);
			http_answer(r, status, "text/html; charset=utf-8", ph.first,
					ph.second);
		};
		auto ended = [&](const ss_ &why){
			page.ended = true;
			page.error = why;
			show(400);
		};
		// The tool's redirect, with its state and this server as the issuer
		// (RFC 9207)
		auto back_url = [&](const OAuthRequest &q, const ss_ &query){
			ss_ to = q.redirect+(q.redirect.find('?') == ss_::npos ? "?" : "&")+
					query;
			if(!q.state.empty())
				to += "&state="+oauth_url_encode(q.state);
			return to+"&iss="+oauth_url_encode(origin);
		};
		// Back there: only for what the user did (Deny, Allow)
		auto back = [&](const OAuthRequest &q, const ss_ &query){
			http_answer(r, 303, "text/plain; charset=utf-8", "", "Location: "+
					back_url(q, query)+"\r\nCache-Control: no-store\r\n"
					"Referrer-Policy: no-referrer\r\n");
		};
		// A request refused before the user did anything: the page says so,
		// with a link back
		auto refused = [&](const OAuthRequest &q, const ss_ &error,
				const ss_ &why){
			page.redirect = q.redirect;
			page.back = back_url(q, "error="+error+"&error_description="+
					oauth_url_encode(why));
			ended("This server does not accept the tool's request: "+why);
		};
		const ss_ bad_host = oauth_host_problem(r, origin);
		if(!bad_host.empty()){
			page.ended = true;
			page.error = bad_host;
			return show(403);
		}
		if(r.method == "GET"){
			OAuthRequest q;
			OAuthClient c;
			q.client = r.param("client_id");
			if(!get_client(q.client, c))
				return ended("This tool is not registered here, or its "
						"registration has ended: connect it again from the tool");
			q.redirect = r.param("redirect_uri");
			q.redirect_given = !q.redirect.empty();
			if(q.redirect.empty() && c.redirects.size() == 1)
				q.redirect = c.redirects[0];
			if(std::find(c.redirects.begin(), c.redirects.end(), q.redirect) ==
					c.redirects.end())
				return ended("The tool asked to go back to an address it did "
						"not register, so you were not sent there");
			// From here a refusal links back to the tool
			q.state = r.param("state");
			if(q.state.size() > 1000)
				q.state.clear();
			if(r.param("response_type") != "code")
				return refused(q, "unsupported_response_type",
						"the response type is code");
			q.challenge = r.param("code_challenge");
			if(r.param("code_challenge_method") != "S256" ||
					!oauth_pkce_text(q.challenge))
				return refused(q, "invalid_request",
						"PKCE with S256 is required");
			q.resource = origin+OAUTH_RESOURCE_PATH;
			const ss_ resource = r.param("resource");
			if(!resource.empty() && oauth_resource_norm(resource) != q.resource)
				return refused(q, "invalid_target", "the resource here is "+
						q.resource);
			// (the scope asked for is not read: an admin's box on the page
			// chooses, [KIT_AGENTS_OAUTH_ADMIN_BOX])
			if(!m_oauth_rates.ok("page", network::address_bin(r.address),
					OAUTH_PAGES, OAUTH_REQUEST_US / 1000000)){
				page.ended = true;
				page.error = "Too many sign-ins from your network: try again "
						"in a few minutes";
				return show(429);
			}
			oauth_make_room(m_oauth_requests, OAUTH_PENDING);
			q.until_us = now + OAUTH_REQUEST_US;
			const ss_ rid = oauth_random_hex(16);
			m_oauth_requests[rid] = q;
			page = oauth_page_of(q, rid, origin);
			if(!agents_on()){
				page.off = true;
				page.error = "Agent access is off on this server. Its Host "
						"can turn it on in Accounts";
			}
			return show(200);
		}
		if(r.method != "POST")
			return ended("Not a sign-in");
		// The forms are this page's: a page of another origin posts nothing
		if(!r.origin.empty() && r.origin != origin){
			log_i(MODULE, "OAuth: a sign-in form from %s refused: posted by a "
					"page of %s", cs(r.address), cs(r.origin.substr(0, 100)));
			return ended("Not from this server's own page");
		}
		auto form = [&](const char *k){ return network::query_value(r.body, k); };
		const ss_ rid = form("rid");
		auto it = m_oauth_requests.find(rid);
		if(rid.empty() || it == m_oauth_requests.end())
			return ended("This sign-in has ended (each lasts 10 minutes): "
					"start again from your tool");
		const OAuthRequest q = it->second;
		page = oauth_page_of(q, rid, origin);
		page.totp_name = q.totp_name;
		page.admin_name = q.admin_name;
		page.by_password = form("id_token").empty();
		if(form("action") == "deny"){
			m_oauth_requests.erase(it);
			log_i(MODULE, "OAuth: a sign-in of \"%s\" from %s denied",
					cs(page.client), cs(r.address));
			return back(q, "error=access_denied");
		}
		if(!agents_on()){
			page.off = true;
			page.error = "Agent access is off on this server. Its Host can turn "
					"it on in Accounts";
			return show(403);
		}
		ss_ name, how = "a password";
		const ss_ id_token = form("id_token");
		if(!q.admin_name.empty()){
			// Signed in already: the Host's box answered
			name = q.admin_name;
			how = q.admin_how;
		} else if(!id_token.empty()){
			// A Starport ID's token, from the Starport's window: the account
			// linked to the ID, as a join by it logs in
			starport_announce::IdLogin id;
			ss_ why = "This server does not accept Starport IDs";
			starport_announce::access(m_server,
					[&](starport_announce::Interface *s){
				why = s->verify_id_token(id_token, &id);
			});
			ss_ linked, pending;
			if(why.empty() && !m_store->get("starport/"+id.starport+"/"+id.sub,
					linked))
				why = "This Starport ID has no account on this server yet: join "
						"the server with it once, then sign in here";
			else if(why.empty() && m_store->get("approval/"+linked, pending))
				why = "Your Starport ID is waiting for an admin of this server "
						"to let it in";
			else if(why.empty())
				why = not_new_login(id, now);
			if(!why.empty()){
				log_i(MODULE, "OAuth: a Starport ID sign-in from %s refused: %s",
						cs(r.address), cs(why));
				page.error = why;
				return show(403);
			}
			name = linked;
			how = "a Starport ID";
		} else {
			// The account's password, then its code: a wrong one waits as
			// a join's does, by the address's network, and ends the page
			// after OAUTH_PAGE_TRIES
			const ss_ bin = network::address_bin(r.address);
			const int64_t wait = failure_wait(m_address_failures, bin, now);
			if(wait > 0){
				page.error = "Too many failed logins: try again in "+
						itos((int)((wait + 999999) / 1000000))+" s";
				return show(429);
			}
			name = q.totp_name.empty() ? form("name") : q.totp_name;
			Account account;
			ss_ why;
			if(!q.totp_name.empty())
				why = check_totp(name, form("totp")) ? "" : "TOTP: wrong code";
			else if(!valid_name(name) || form("password").size() > 100 ||
					!get_account(name, account) ||
					!account.password_is(form("password")))
				why = "Wrong name or password";
			if(!why.empty()){
				note_failure(m_address_failures, bin, now);
				log_i(MODULE, "OAuth: a sign-in as %s from %s failed: %s",
						valid_name(name) ? cs(name) : "(no name)", cs(r.address),
						cs(why));
				if(++it->second.tries >= OAUTH_PAGE_TRIES){
					m_oauth_requests.erase(it);
					return ended(why+": that was the last try; start again from "
							"your tool");
				}
				page.error = why;
				return show(403);
			}
			if(q.totp_name.empty() && totp_on(name)){
				it->second.totp_name = name;
				page.totp_name = name;
				return show(200);
			}
		}
		// [KIT_AGENTS_OAUTH_ADMIN_BOX] An admin chooses the Host's actions
		// (the projects' tools) on a step after the sign-in, the page not
		// knowing who signs in before it; the grant follows the box, not
		// the scope the tool asked for; anyone else's is builder's
		if(q.admin_name.empty() && is_admin(name)){
			it->second.admin_name = name;
			it->second.admin_how = how;
			page.admin_name = name;
			return show(200);
		}
		ss_ why = ban_of(name, r.address);
		size_t others = 0;
		for(auto &m : agents_of(name))
			others += m.second.client != q.client;
		if(why.empty() && others >= AGENTS_A_USER)
			why = "You have "+itos(AGENTS_A_USER)+" agent tokens: first revoke "
					"one in My account, Connect an agent...";
		if(why.empty() && !m_oauth_rates.ok("code", network::address_bin(
				r.address), OAUTH_CODES, OAUTH_CODE_US / 1000000))
			why = "Too many sign-ins from your network: try again in a few "
					"minutes";
		if(!why.empty()){
			log_i(MODULE, "OAuth: %s's sign-in from %s refused: %s", cs(name),
					cs(r.address), cs(why));
			page.error = why;
			return show(403);
		}
		OAuthCode k;
		k.client = q.client;
		k.redirect = q.redirect;
		k.redirect_given = q.redirect_given;
		k.challenge = q.challenge;
		k.resource = q.resource;
		k.scope = !q.admin_name.empty() && form("host") == "1" &&
				is_admin(name) ? "admin" : "builder";
		k.name = name;
		k.until_us = now + OAUTH_CODE_US;
		oauth_make_room(m_oauth_codes, OAUTH_PENDING);
		const ss_ code = oauth_random_hex(32);
		m_oauth_codes[oauth_sha(code)] = k;
		m_oauth_requests.erase(it);
		log_i(MODULE, "OAuth: %s allowed \"%s\" (%s) by %s from %s", cs(name),
				cs(page.client), cs(k.scope), cs(how), cs(r.address));
		back(q, "code="+code);
	}

	// A grant's tokens, new; the refresh token before kept to know again
	std::pair<ss_, ss_> oauth_rotate(AgentRecord &a, const ss_ &gid,
			int64_t now)
	{
		const ss_ as = oauth_random_hex(32), rs = oauth_random_hex(32);
		a.prev_refresh = a.refresh;
		a.access = oauth_sha(as);
		a.refresh = oauth_sha(rs);
		a.access_until_us = now + OAUTH_ACCESS_US;
		a.refresh_until_us = now + KEEP_US;
		m_store->set("agent/"+gid, pack(a));
		return std::make_pair("bao_"+gid+"_"+as, "bar_"+gid+"_"+rs);
	}

	// POST /api/v1/oauth/token (OAuth 2.1 3.2, a form): grant_type
	// authorization_code (code, redirect_uri, code_verifier, resource) or
	// refresh_token (refresh_token, resource); the client by client_id
	// with its secret in the form or by HTTP Basic where it has one
	void oauth_token(const network::HttpRequest &r, const ss_ &origin)
	{
		const int64_t now = interface::os::wall_us();
		const ss_ bin = network::address_bin(r.address);
		const ss_ no_store = "Cache-Control: no-store\r\nPragma: no-cache\r\n";
		// (a page's, refused by its Origin or Host, is no try of the
		// network's)
		auto refuse = [&](int status, const char *error, const ss_ &why,
				const ss_ &extra){
			if(status != 429 && status != 403)
				m_oauth_rates.ok("token_fail", bin, OAUTH_TOKEN_FAILS, 60);
			json::Value v = json::object();
			v.set("error", error);
			v.set("error_description", why);
			log_i(MODULE, "OAuth: a token request from %s refused: %s",
					cs(r.address), cs(why));
			http_answer(r, status, "application/json", v.stringify(),
					no_store+extra);
		};
		if(r.method != "POST")
			return refuse(405, "invalid_request", "POST a form", "");
		if(!r.origin.empty())
			return refuse(403, "invalid_request", "not from a page in a "
					"browser: a tool's server asks", "");
		const ss_ bad_host = oauth_host_problem(r, origin);
		if(!bad_host.empty())
			return refuse(403, "invalid_request", bad_host, "");
		if(!m_oauth_rates.ok("token_fail", bin, OAUTH_TOKEN_FAILS, 60, false))
			return refuse(429, "invalid_request", "too many refused requests "
					"from your network: wait a minute", "");
		auto form = [&](const char *k){ return network::query_value(r.body, k); };
		ss_ cid = form("client_id"), secret = form("client_secret");
		const ss_ auth = r.header("authorization");
		const bool basic = auth.size() > 6 && (auth.compare(0, 6, "Basic ") == 0
				|| auth.compare(0, 6, "basic ") == 0);
		const ss_ challenge = basic ? "WWW-Authenticate: Basic\r\n" : "";
		if(basic){
			// simplified: taken as it is, not URL-decoded: this server's ids
			// and secrets are hex
			const ss_ d = oauth_unbase64(auth.substr(6));
			const size_t colon = d.find(':');
			if(colon == ss_::npos)
				return refuse(401, "invalid_client", "HTTP Basic: id:secret",
						challenge);
			cid = d.substr(0, colon);
			secret = d.substr(colon + 1);
		}
		OAuthClient c;
		if(!get_client(cid, c))
			return refuse(401, "invalid_client", "no such client: register it "
					"again", challenge);
		if(!c.secret.empty() && !oauth_same(oauth_sha(secret), c.secret))
			return refuse(401, "invalid_client", "not the client's secret",
					challenge);
		const ss_ grant = form("grant_type");
		const ss_ resource = form("resource");
		AgentRecord a;
		ss_ gid;
		if(grant == "authorization_code"){
			auto it = m_oauth_codes.find(oauth_sha(form("code")));
			if(it == m_oauth_codes.end())
				return refuse(400, "invalid_grant", "no such code: one is taken "
						"once, within "+itos((int)(OAUTH_CODE_US / 1000000))+" s",
						"");
			OAuthCode &k = it->second;
			if(!k.grant.empty()){
				ss_ data;
				if(m_store->get("agent/"+k.grant, data) && unpack(data, a))
					agent_gone(k.grant, a, "revoked: its sign-in's code was "
							"taken again");
				m_oauth_codes.erase(it);
				return refuse(400, "invalid_grant", "the code was taken "
						"already: what it gave is revoked", "");
			}
			const ss_ ru = form("redirect_uri");
			if(k.client != cid)
				return refuse(400, "invalid_grant", "the code is another "
						"client's", "");
			if((k.redirect_given || !ru.empty()) && ru != k.redirect)
				return refuse(400, "invalid_grant", "redirect_uri: not the one "
						"the code was asked with", "");
			const ss_ v = form("code_verifier");
			if(!oauth_pkce_text(v) || !oauth_same(oauth_base64(
					interface::sha256::calculate(v), true), k.challenge))
				return refuse(400, "invalid_grant", "code_verifier: not the "
						"code's (PKCE S256)", "");
			if(!resource.empty() && oauth_resource_norm(resource) != k.resource)
				return refuse(400, "invalid_target", "resource: the code is for "+
						k.resource, "");
			if(!agents_on() || !exists(k.name))
				return refuse(400, "invalid_grant", "agent access is off here, "
						"or the account is gone", "");
			size_t mine = 0;
			for(auto &m : agents_of(k.name)){
				if(m.second.client == cid)
					agent_gone(m.first.second, m.second, "replaced by a new "
							"sign-in");
				else
					mine++;
			}
			if(mine >= AGENTS_A_USER)
				return refuse(400, "invalid_grant", "the account has "+
						itos(AGENTS_A_USER)+" agent tokens: revoke one on My "
						"account", "");
			ss_ rhost;
			oauth_url_origin(k.redirect, &rhost);
			a.name = k.name;
			a.scope = k.scope;
			a.label = c.name.empty() ? rhost : line_text(c.name, 40);
			a.made_us = now;
			a.client = cid;
			a.resource = k.resource;
			gid = oauth_random_hex(16);
			k.grant = gid;
			if(now - c.used_us > 3600LL * 1000000){
				c.used_us = now;
				m_store->set("oauth_client/"+cid, pack(c));
			}
			log_i(MODULE, "OAuth: %s's agent token %s (\"%s\", %s) made by a "
					"sign-in", cs(a.name), cs(gid.substr(0, 8)), cs(a.label),
					cs(a.scope));
		} else if(grant == "refresh_token"){
			ss_ data, rs;
			if(!oauth_split(form("refresh_token"), "bar_", gid, rs) ||
					!m_store->get("agent/"+gid, data) || !unpack(data, a) ||
					a.access.empty() || a.client != cid || !exists(a.name))
				return refuse(400, "invalid_grant", "not a refresh token of "
						"this server's (revoked, or the account gone): sign in "
						"again", "");
			// The grant's, not its current one: the one before it or older
			// (a thief's rotations ahead of the tool's), either way had by
			// two (OAuth 2.1 4.3.1): ended
			const ss_ h = oauth_sha(rs);
			if(!oauth_same(h, a.refresh)){
				agent_gone(gid, a, ss_("revoked: a refresh token of ")+
						(oauth_same(h, a.prev_refresh) ? "just before" : "before "
						"that, or not its own,")+" used");
				return refuse(400, "invalid_grant", "not the grant's current "
						"refresh token: revoked; sign in again", "");
			}
			if(now >= a.refresh_until_us)
				return refuse(400, "invalid_grant", "the refresh token has "
						"ended: sign in again", "");
			const ss_ ban = ban_of(a.name, "");
			if(!ban.empty())
				return refuse(400, "invalid_grant", ban, "");
			if(!resource.empty() && oauth_resource_norm(resource) != a.resource)
				return refuse(400, "invalid_target", "resource: the token is "
						"for "+a.resource, "");
			if(!agents_on())
				return refuse(400, "invalid_grant", "agent access is off here",
						"");
			if(now - c.used_us > 3600LL * 1000000){
				c.used_us = now;
				m_store->set("oauth_client/"+cid, pack(c));
			}
		} else {
			return refuse(400, "unsupported_grant_type", "authorization_code "
					"or refresh_token", "");
		}
		const std::pair<ss_, ss_> t = oauth_rotate(a, gid, now);
		json::Value v = json::object();
		v.set("access_token", t.first);
		v.set("token_type", "Bearer");
		v.set("expires_in", (int64_t)(OAUTH_ACCESS_US / 1000000));
		v.set("refresh_token", t.second);
		v.set("scope", a.scope);
		http_answer(r, 200, "application/json", v.stringify(), no_store);
	}
