// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// builtin/accounts: **the invite link** ([KIT_INVITE_LINK]): whoever opens
// it joins with a name alone, as a guest of that name: no account, LV_NEW,
// refused what a guest is, whatever the registration setting is. Members of
// the Module, included in it by accounts.cpp.
//
// The link is <the server's address>/#invite=<SECRET>. A URL's fragment is
// in no request, so neither the server's log nor a proxy's has it: the
// client sends it in a packet once connected. The store:
//   invite_link   the secret, as an invite's code is kept: the window shows
//                 the link again after a restart. None: no link is open
//   guest/<name>  the sha256 of the token that client keeps, which brings
//                 its guest back as the same name, and so to the same seat:
//                 an app keeps a player by the name
// A guest's name is free again once its record goes: its place given up,
// or the link ended and the guest gone ("accounts:guest_gone" then).
// simplified: the address bans of an account hold as at a login, only
// while registration is open; whom a link should no longer let in is kept
// out by a new link

static const int MAX_INVITED_IN = 32;      // guests by the link in at once
static const size_t MAX_INVITED = 100;     // names kept
bool m_invite_links = false;

void set_invite_links(bool on)
{
	m_invite_links = on;
}

bool is_guest(PeerId peer)
{
	auto it = m_peers.find(peer);
	return it != m_peers.end() && it->second.guest;
}

ss_ invite_secret()
{
	ss_ s;
	return m_store && m_store->get("invite_link", s) ? s : ss_();
}

static bool same_secret(const ss_ &want, const ss_ &got)
{
	unsigned diff = want.size() ^ got.size();
	for(size_t i = 0; i < want.size(); i++)
		diff |= (unsigned char)want[i] ^
				(unsigned char)(i < got.size() ? got[i] : 0);
	return !want.empty() && diff == 0;
}

// A name no new account takes: reserved_name()'s, or a guest's by a link,
// in any case ("bob" and "Bob" are one to who reads them)
bool kept_name(const ss_ &name)
{
	if(reserved_name(name))
		return true;
	for(const ss_ &key : m_store->list("guest/"))
		if(upper(key.substr(6)) == upper(name))
			return true;
	for(auto &pair : m_peers) // (one removed, still leaving)
		if(pair.second.invited && upper(pair.second.name) == upper(name))
			return true;
	return false;
}

// Whether a new guest may not be `name`
bool guest_name_taken(const ss_ &name)
{
	if(kept_name(name) || deleted(name))
		return true;
	for(const ss_ &key : m_store->list("auth/"))
		if(upper(key.substr(5)) == upper(name))
			return true;
	for(auto &pair : m_peers)
		if(upper(pair.second.name) == upper(name))
			return true;
	return false;
}

bool server_full()
{
	const int max_players = atoi(m_server->get_config().get<ss_>(
			"max_players").c_str());
	int joined = 0;
	for(auto &it : m_peers)
		joined += !it.second.name.empty() && !it.second.camera;
	return max_players > 0 && joined >= max_players;
}

// The name free for anybody again; the apps drop what they kept by it
void forget_guest(const ss_ &name)
{
	m_store->remove("guest/"+name);
	log_i(MODULE, "The guest %s's place is given up", cs(name));
	m_server->emit_event("accounts:guest_gone", new Login(0, name));
}

void login_error(PeerId peer, const ss_ &why)
{
	send(peer, "accounts:login_result", pack(std::make_pair(
			std::make_pair(why, ss_()), ss_())));
}

// accounts:invited {"secret", "name", "token"}: a join by the link, or by
// the token of one before
void on_invited(const network::Packet &packet)
{
	auto pit = m_peers.find(packet.sender);
	if(pit == m_peers.end() || !m_store || packet.data.size() > 500)
		return;
	Peer &peer = pit->second;
	const json::Value v = json::load_string(packet.data.c_str());
	const ss_ name = jstr(v, "name"), token = jstr(v, "token");
	auto refuse = [&](const ss_ &why){
		log_i(MODULE, "A guest by the invite link from %s refused: %s",
				cs(peer.address), cs(why));
		login_error(packet.sender, why);
	};
	if(!peer.name.empty())
		return refuse("Already joined");
	if(!peer.here_invited.empty())
		return; // the older connection is leaving
	if(peer.failures >= MAX_LOGIN_FAILURES)
		return refuse("Too many failed attempts; reconnect");
	const int64_t now = interface::os::wall_us();
	const ss_ bin = network::address_bin(peer.address);
	const int64_t wait = failure_wait(m_address_failures, bin, now);
	if(wait > 0)
		return refuse("Too many failed attempts; try again in "+
				itos((int)((wait + 999999) / 1000000))+" s");
	const ss_ link = m_invite_links ? invite_secret() : ss_();
	ss_ hash;
	const bool back = !link.empty() && valid_name(name) &&
			m_store->get("guest/"+name, hash) && !token.empty() &&
			same_secret(hash, interface::sha256::hex(
			interface::sha256::calculate(token)));
	if(!back && !same_secret(link, jstr(v, "secret"))){
		peer.failures++;
		note_failure(m_address_failures, bin, now);
		return refuse("This invite link is not valid any more: ask for a "
				"new one");
	}
	if(!valid_name(name))
		return refuse("A name must be 1 to 20 letters a-z, digits, _ or -");
	const ss_ why = banned(name, peer.address);
	if(!why.empty())
		return refuse(why);
	if(!back && guest_name_taken(name))
		return refuse("The name "+name+" is taken: pick another one");
	if(!back && m_store->list("guest/").size() >= MAX_INVITED)
		return refuse("This game has its "+itos((int)MAX_INVITED)+" guests "
				"already");
	// Back while the connection of before is still open (a phone that lost
	// its network): that one goes first, as in on_here()
	const sv_<PeerId> others = find_peers(name);
	if(!others.empty()){
		peer.here_invited = name;
		peer.here_leaving.insert(others.begin(), others.end());
		for(PeerId p : others)
			kick(p, "Joined from another window");
		return;
	}
	join_invited(packet.sender, peer, name, back);
}

void join_invited(PeerId id, Peer &peer, const ss_ &name, bool back)
{
	int in = 0;
	for(auto &p : m_peers)
		in += p.second.invited;
	if(in >= MAX_INVITED_IN || server_full()){
		log_i(MODULE, "The guest %s refused: the game is full", cs(name));
		return login_error(id, "The game is full");
	}
	ss_ token;
	if(!back){
		token = random_code(32);
		m_store->set("guest/"+name, interface::sha256::hex(
				interface::sha256::calculate(token)));
		m_store->set("last_guest", itos(m_last_guest)); // (ntfy_ask()'s)
	}
	log_i(MODULE, "%s joined from %s as a guest by the invite link%s",
			cs(name), cs(peer.address), back ? ", back" : "");
	peer.name = name;
	peer.guest = true;
	peer.invited = true;
	stats_joined(peer);
	send(id, "accounts:login_result", pack(std::make_pair(
			std::make_pair(ss_(), token), name)));
	m_server->emit_event("accounts:login", new Login(id, name));
	send_users_to_staff();
}

// The older connection of a guest who came back is gone (here_kicked())
void invited_kicked(PeerId id, Peer &peer)
{
	const ss_ name = peer.here_invited;
	ss_ v;
	peer.here_invited.clear();
	if(!peer.name.empty())
		return;
	if(invite_secret().empty() || !m_store->get("guest/"+name, v) ||
			find_peer(name))
		return login_error(id, "The invite link was ended");
	join_invited(id, peer, name, true);
}

// A guest by the link left (their peer is out of m_peers): with the link
// ended, or their place given up, the name is nobody's now
void invited_left(const ss_ &name)
{
	ss_ v;
	if(find_peer(name) == 0 && (invite_secret().empty() ||
			!m_store->get("guest/"+name, v)))
		forget_guest(name);
}

// accounts:invite_link {"op", "name"}: the window's: "get", "new" (a link
// made, the one before dead), "end", "remove" (a guest's place, and them).
// The launcher's own user's and a Steward's or the Host's; anybody else
// gets no answer, and no "Invite friends" then
void on_invite_link(const network::Packet &packet)
{
	auto pit = m_peers.find(packet.sender);
	if(!m_store || !m_invite_links || pit == m_peers.end() ||
			packet.data.size() > 200)
		return;
	const Peer &peer = pit->second;
	if(peer.name.empty() || peer.guest || !peer.agent_id.empty() ||
			!(is_local(packet.sender) || level(peer.name) >= LV_MODERATOR))
		return;
	const json::Value v = json::load_string(packet.data.c_str());
	const ss_ op = jstr(v, "op"), name = jstr(v, "name");
	ss_ had;
	auto in = [&](const ss_ &n){
		for(auto &p : m_peers)
			if(p.second.invited && p.second.name == n)
				return true;
		return false;
	};
	// The names of those not here, whom the link ended for
	auto forget_gone = [&]{
		for(const ss_ &key : m_store->list("guest/"))
			if(!in(key.substr(6)))
				forget_guest(key.substr(6));
	};
	if(op == "new"){
		// (left of an ended link by a server stopped with them in)
		if(invite_secret().empty())
			forget_gone();
		m_store->set("invite_link", random_code(26));
		log_i(MODULE, "%s made an invite link", cs(peer.name));
	} else if(op == "end"){
		m_store->remove("invite_link");
		log_i(MODULE, "%s ended the invite link", cs(peer.name));
		forget_gone();
	} else if(op == "remove" && m_store->get("guest/"+name, had)){
		log_i(MODULE, "%s removed the guest %s", cs(peer.name), cs(name));
		if(!in(name))
			forget_guest(name);
		else
			m_store->remove("guest/"+name); // the rest as they leave
		for(PeerId p : find_peers(name))
			kick(p, "Removed by "+peer.name);
	}
	json::Value out = json::object(), guests = json::array();
	for(const ss_ &key : m_store->list("guest/")){
		json::Value g = json::object();
		g.set("name", key.substr(6));
		g.set("here", json::Value(in(key.substr(6))));
		guests.append(g);
	}
	out.set("secret", invite_secret());
	// Reached from this computer only, until Open to LAN
	out.set("here_only", json::Value(m_launched && !m_lan_open));
	out.set("owner", json::Value(is_local(packet.sender)));
	const ss_ lan = interface::local_lan_address();
	out.set("lan", lan.empty() ? ss_() : interface::join_host_port(lan,
			m_server->get_config().get<ss_>("network_port")));
	out.set("guests", guests);
	send(packet.sender, "accounts:invite_link", out.stringify());
}
