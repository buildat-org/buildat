// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// builtin/accounts: **the invite link** ([KIT_INVITE_LINK]): whoever opens
// it joins with a name alone, as a guest of that name: no account, LV_NEW,
// refused what a guest is, whatever the registration setting is. Members of
// the Module, included in it by accounts.cpp and by accounts_web.cpp
// ([TAB_HOST]), each of which has what these use: m_peers, m_store,
// account_names(), banned(), deleted(), level(), is_local(), here_kicked(),
// kick(), send() and, for what differs, invited_named() and link_leads_to().
//
// The link is <the server's address>/#invite=<SECRET>. A URL's fragment is
// in no request, so neither the server's log nor a proxy's has it: the
// client sends it in a packet once connected. The store:
//   invite_link   the secret, as an invite's code is kept: the window shows
//                 the link again after a restart. None: no link is open
//   guest/<name>  the sha256 of the token that client keeps, which brings
//                 its guest back as the same name, and so to the same seat:
//                 an app keeps a player by the name
// A guest's name is free again once its record goes ("accounts:guest_gone"
// then): Remove, the link ended or replaced while they are not in the game,
// or ended with them in and they leave. Whoever has the link may make a new
// name by it, one removed too.
// simplified: the address bans of an account hold as at a login, only
// while registration is open; whom a link should no longer let in is kept
// out by a new link

static const int MAX_INVITED_IN = 32;      // guests by the link in at once
static const size_t MAX_INVITED = 100;     // names kept
static const int NEW_GUESTS_AN_HOUR = 10;  // new names, from one address
bool m_invite_links = false;
// The last hour's new names: when, and the network::address_key() of whose
sv_<std::pair<int64_t, ss_>> m_new_guests;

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
	for(const ss_ &account : account_names())
		if(upper(account) == upper(name))
			return true;
	for(auto &pair : m_peers)
		if(upper(pair.second.name) == upper(name))
			return true;
	return false;
}

// Why one more, about to join as `name`, does not fit (max_players), or "".
// [CLIENT_RESUME] The one longest away, a minute at least
// (BUILDAT_AWAY_S), makes room for them: asked last, then
ss_ server_full(const ss_ &name = "")
{
	const int max_players = atoi(m_server->get_config().get<ss_>(
			"max_players").c_str());
	int joined = 0;
	const std::pair<const PeerId, Peer> *longest = nullptr;
	for(auto &it : m_peers){
		const Peer &p = it.second;
		// (their own place, held while away, is theirs)
		if(p.name.empty() || p.camera || p.let_go ||
				(p.away_us && p.name == name))
			continue;
		joined++;
		if(p.away_us && (!longest || p.away_us < longest->second.away_us))
			longest = &it;
	}
	if(max_players <= 0 || joined < max_players)
		return "";
	static const char *s = getenv("BUILDAT_AWAY_S");
	if(joined > max_players || !longest || interface::os::time_us() -
			longest->second.away_us < (s && *s ? atoi(s) : 60) * (int64_t)1000000)
		return "The server is full ("+itos(max_players)+" players)";
	const PeerId id = longest->first;
	m_peers[id].let_go = true;
	kick(id, "The server is full, and another player took your place while "
			"you were away");
	return "";
}

// The name free for anybody again; the apps drop what they kept by it
void forget_guest(const ss_ &name)
{
	m_store->remove("guest/"+name);
	m_store->remove("seen/"+name);
	log_i(MODULE, "The guest %s's place is given up", cs(name));
	m_server->emit_event("accounts:guest_gone", new Login(0, name));
}

void login_error(PeerId peer, const ss_ &why)
{
	send(peer, "accounts:login_result", pack(std::make_pair(
			std::make_pair(why, ss_()), ss_())));
}

// accounts:invited {"secret", "name", "token"}: a join by the link, or by
// the token of one before. A dead link or token is no failed login: nothing
// is counted against the address, which many share. Any refusal counts
// against this connection, which can send any number
void on_invited(const network::Packet &packet)
{
	auto pit = m_peers.find(packet.sender);
	if(pit == m_peers.end() || !m_store || packet.data.size() > 500)
		return;
	Peer &peer = pit->second;
	const json::Value v = json::load_string(packet.data.c_str());
	const ss_ name = jstr(v, "name"), token = jstr(v, "token");
	// (these two not logged: a peer can send any number)
	if(!peer.name.empty())
		return login_error(packet.sender, "Already joined");
	if(peer.failures >= MAX_LOGIN_FAILURES)
		return login_error(packet.sender,
				"Too many failed attempts; reconnect");
	// The older connection is leaving, or an account's login waits for its
	// choice (on_here())
	if(!peer.here_invited.empty() || !peer.here_name.empty())
		return;
	auto refuse = [&](const ss_ &why){
		peer.failures++;
		log_i(MODULE, "A guest by the invite link from %s refused: %s",
				cs(peer.address), cs(why));
		login_error(packet.sender, why);
	};
	const ss_ link = m_invite_links ? invite_secret() : ss_();
	ss_ hash;
	const bool back = !link.empty() && valid_name(name) &&
			m_store->get("guest/"+name, hash) && !token.empty() &&
			same_secret(hash, interface::sha256::hex(
			interface::sha256::calculate(token)));
	if(!back && !same_secret(link, jstr(v, "secret")))
		return refuse("This invite link is not valid any more: ask for a "
				"new one");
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
	if(!back && new_guests_of(peer.address) >= NEW_GUESTS_AN_HOUR)
		return refuse("Too many new names from your network in an hour: try "
				"again later");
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

// How many names were made from the address in the last hour
int new_guests_of(const ss_ &address)
{
	const int64_t since = interface::os::time_us() - 3600LL * 1000000;
	const ss_ key = network::address_key(address);
	int n = 0;
	for(size_t i = m_new_guests.size(); i-- > 0;){
		if(m_new_guests[i].first < since)
			m_new_guests.erase(m_new_guests.begin() + i);
		else
			n += m_new_guests[i].second == key;
	}
	return n;
}

void join_invited(PeerId id, Peer &peer, const ss_ &name, bool back)
{
	int in = 0;
	for(auto &p : m_peers)
		in += p.second.invited;
	if(in >= MAX_INVITED_IN || !server_full(name).empty()){
		peer.failures++;
		log_i(MODULE, "The guest %s refused: the game is full", cs(name));
		return login_error(id, "The game is full");
	}
	ss_ token;
	if(!back){
		token = random_code(32);
		m_store->set("guest/"+name, interface::sha256::hex(
				interface::sha256::calculate(token)));
		m_new_guests.emplace_back(interface::os::time_us(),
				network::address_key(peer.address));
		m_store->set("last_guest", itos(m_last_guest)); // (ntfy_ask()'s)
	}
	log_i(MODULE, "%s joined from %s as a guest by the invite link%s",
			cs(name), cs(peer.address), back ? ", back" : "");
	peer.name = name;
	peer.guest = true;
	peer.invited = true;
	stats_joined(peer);
	invited_named(id);
	send(id, "accounts:login_result", pack(std::make_pair(
			std::make_pair(ss_(), token), name)));
	network::emit_of_peer(m_server, id, "accounts:login",
			new Login(id, name));
	let_resume(id, peer);
	send_users_to_staff();
}

// A peer is gone (and out of m_peers): those that waited for it, and for no
// other any more, go on
void here_left(PeerId gone)
{
	sv_<PeerId> done;
	for(auto &pair : m_peers)
		if(pair.second.here_leaving.erase(gone) &&
				pair.second.here_leaving.empty())
			done.push_back(pair.first);
	for(PeerId id : done)
		here_kicked(id);
}

// The older connection of a guest who came back is gone (here_kicked())
void invited_kicked(PeerId id, Peer &peer)
{
	const ss_ name = peer.here_invited;
	ss_ v;
	peer.here_invited.clear();
	if(!peer.name.empty())
		return;
	if(invite_secret().empty() || !m_store->get("guest/"+name, v))
		return login_error(id, "The invite link was ended");
	if(find_peer(name)) // (two came back at once)
		return login_error(id, name+" has joined from another window");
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
// made, the one before dead, and those not in the game forgotten), "end",
// "remove" (a guest's place, and them).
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
	// The names of those not here
	auto forget_gone = [&]{
		for(const ss_ &key : m_store->list("guest/"))
			if(!in(key.substr(6)))
				forget_guest(key.substr(6));
	};
	if(op == "new"){
		m_store->set("invite_link", random_code(26));
		log_i(MODULE, "%s made an invite link", cs(peer.name));
		forget_gone();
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
	out.set("owner", json::Value(is_local(packet.sender)));
	link_leads_to(out);
	out.set("guests", guests);
	send(packet.sender, "accounts:invite_link", out.stringify());
}
