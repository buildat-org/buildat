// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// accounts in the server built for the web ([WEB_LOCAL_SERVER]), in place of
// accounts.cpp: a server in a page has one account, the page's own player,
// who is the admin. util/web_server.cmake builds this one; the native server
// never does.
//
// **Who is that player**: the peer of the address "page", which the web
// network module gives the page's own client and no other, whoever connects
// first and while the client reconnects. The name is the one the first
// join gave, kept in the app's save "_server", store "accounts"; each later
// join is that name whatever was typed. [WEB_LOCAL_PLAYER_NAME] A page
// names its player (BUILDAT_LOCAL_NAME, src/server/web/pre.js): that name,
// kept over the one before, and the page's client is in as it at once,
// with no join (an app started by the launcher names a peer with no name
// "client<peer>").
//
// **Guests** ([TAB_HOST]): other browsers' clients, where the page hosts and
// the app allows an invite link: a name and the link's secret, by the code
// the native server's guests join by (invite_link.h). None joins while the
// page's player is not in. The player's name, in any case, is no guest's,
// whether the player is in or not: whoever has it is the admin.
// The link leads to the page by an introduction service, which knows the
// game by an id made of a token the page shows it: the store's
//   tab_link      "<the link's secret> <the token>"
// so a new link has a new token, and the old id is nobody's.
// simplified: no passwords, bans or levels below the admin, and no
// Starport IDs; the requests for them are refused or go unanswered
#include "accounts/api.h"
#include "accounts/wire.h"
#include "accounts/names.h"
#include "network/api.h"
#include "storage/api.h"
#include "core/json.h"
#include "core/log.h"
#include "core/version.h"
#include "interface/module.h"
#include "interface/server.h"
#include "interface/event.h"
#include "interface/os.h"
#include "interface/sha256.h"
#include <cereal/types/utility.hpp>
#include <cstdlib>
#include <random>
#include <set>
#define MODULE "accounts"

using interface::Event;
using storage::pack;
using storage::unpack;
using json::jstr;

namespace accounts {

static const char *REFUSED = "A server running in a browser has no accounts";
static const char *HOST_AWAY =
		"The host is not in the game just now: try again soon";

// Bytes as characters of `bits` bits each, the last filled up with zeros
static ss_ in_base(const ss_ &in, int bits, const char *alphabet)
{
	unsigned acc = 0;
	int n = 0;
	ss_ out;
	for(unsigned char c : in){
		acc = acc << 8 | c;
		for(n += 8; n >= bits; n -= bits)
			out += alphabet[acc >> (n - bits) & ((1u << bits) - 1)];
	}
	if(n > 0)
		out += alphabet[acc << (bits - n) & ((1u << bits) - 1)];
	return out;
}

// What the introduction service makes of a host's token: 130 bits
static ss_ game_of_token(const ss_ &token)
{
	return in_base(interface::sha256::calculate(ss_("buildat-tab-game")+'\0'+
			token), 5, "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567").substr(0, 26);
}

// As accounts.cpp's, of which invite_link.h uses these
struct Peer
{
	ss_ name; // empty until joined
	ss_ address;
	bool guest = false, invited = false;
	int failures = 0;
	ss_ here_invited;
	std::set<PeerId> here_leaving;
	// Always empty here: no logins, agents or camera
	ss_ here_name, agent_id;
	bool camera = false;
	// (and nobody away)
	int64_t away_us = 0;
	bool let_go = false;
};

struct Module: public interface::Module, public Interface
{
	interface::Server *m_server;
	storage::Store *m_store = nullptr;
	// The page's player's name, and their peer
	ss_ m_name;
	PeerId m_local = 0;
	bool m_page_named = false;
	ss_ m_game_name;
	sm_<PeerId, Peer> m_peers;
	int m_last_guest = 0;

	Module(interface::Server *server):
		interface::Module(MODULE),
		m_server(server)
	{}

	void init()
	{
		m_server->sub_event(this, Event::t("core:start"));
		m_server->sub_event(this, Event::t("network:client_connected"));
		m_server->sub_event(this, Event::t("network:client_disconnected"));
		for(const char *name : {"accounts:get_hello", "accounts:login",
				"accounts:logout", "accounts:open_lan", "accounts:invited",
				"accounts:invite_link"})
			m_server->sub_event(this,
					Event::t(ss_("network:packet_received/")+name));
	}

	void event(const Event::Type &type, const Event::Private *p)
	{
		EVENT_VOIDN("core:start", on_start)
		EVENT_TYPEN("network:client_connected", on_client_connected,
				network::NewClient)
		EVENT_TYPEN("network:client_disconnected", on_client_disconnected,
				network::OldClient)
		EVENT_TYPEN("network:packet_received/accounts:get_hello",
				on_get_hello, network::Packet)
		EVENT_TYPEN("network:packet_received/accounts:login", on_login,
				network::Packet)
		EVENT_TYPEN("network:packet_received/accounts:logout", on_logout,
				network::Packet)
		EVENT_TYPEN("network:packet_received/accounts:open_lan", on_open_lan,
				network::Packet)
		EVENT_TYPEN("network:packet_received/accounts:invited",
				on_guest_invited, network::Packet)
		EVENT_TYPEN("network:packet_received/accounts:invite_link",
				on_host_link, network::Packet)
	}

	void on_start()
	{
		storage::Save *save = nullptr;
		storage::access(m_server, [&](storage::Interface *istorage){
			save = istorage->open("_server");
			if(!save)
				save = istorage->create("_server");
		});
		if(!save){
			m_server->shutdown(1, "accounts: no server store");
			return;
		}
		m_store = save->store("accounts");
		m_store->get("local_name", m_name);
		const char *page = getenv("BUILDAT_LOCAL_NAME");
		if(page && valid_name(page)){
			m_page_named = true;
			if(m_name != page){
				// (what they made is by it, and Kit's rights are by name)
				if(!m_name.empty())
					m_store->set("was_local/"+m_name, "1");
				m_name = page;
				m_store->set("local_name", m_name);
			}
		}
		take_name();
		say_link();
		log_i(MODULE, "accounts: the web server's: one player, %s, the admin",
				m_name.empty() ? "named at the first join" : cs(m_name));
	}

	void send(PeerId peer, const ss_ &name, const ss_ &data)
	{
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, name, data);
		});
	}

	// A guest of before whose name is the player's now does not come back
	void take_name()
	{
		for(const ss_ &key : m_store->list("guest/"))
			if(upper(key.substr(6)) == upper(m_name))
				forget_guest(key.substr(6));
	}

	void on_client_connected(const network::NewClient &client)
	{
		Peer &peer = m_peers[client.info.id];
		peer.address = client.info.address;
		if(peer.address != "page")
			return;
		m_local = client.info.id;
		if(m_page_named){
			peer.name = m_name;
			log_i(MODULE, "%s is in, the page's player and the admin",
					cs(m_name));
		}
	}

	void on_client_disconnected(const network::OldClient &client)
	{
		auto it = m_peers.find(client.info.id);
		if(it == m_peers.end())
			return;
		const ss_ invited = it->second.invited ? it->second.name : ss_();
		m_peers.erase(it);
		if(client.info.id == m_local)
			m_local = 0;
		if(!invited.empty())
			invited_left(invited);
		here_left(client.info.id);
	}

	void on_get_hello(const network::Packet &packet)
	{
		Hello h;
		h.local = packet.sender == m_local ? 1 : 0;
		h.version = ss_(BUILDAT_VERSION) + "-" + BUILDAT_GIT_HASH;
		send(packet.sender, "accounts:hello", pack(h));
	}

	void on_login(const network::Packet &packet)
	{
		LoginRequest cred;
		auto reply = [&](const ss_ &error){
			send(packet.sender, "accounts:login_result",
					pack(std::make_pair(std::make_pair(error, ss_()),
					error.empty() ? m_name : ss_())));
		};
		if(packet.sender != m_local || m_local == 0)
			return reply("This game is played in a browser: join it by its "
					"invite link");
		if(joined(m_local))
			return reply("Already joined");
		if(!m_store)
			return reply("No server store");
		if(!unpack(packet.data, cred))
			return reply("Malformed login");
		if(m_name.empty()){
			if(!valid_name(cred.name))
				return reply("A name must be 1 to 20 letters, digits, - and _");
			m_name = cred.name;
			m_store->set("local_name", m_name);
			take_name();
			say_link();
		}
		m_peers[m_local].name = m_name;
		log_i(MODULE, "%s joined, the admin", cs(m_name));
		reply("");
		network::emit_of_peer(m_server, m_local, "accounts:login",
				new Login(m_local, m_name));
	}

	void on_logout(const network::Packet &packet)
	{
		if(packet.sender == m_local)
			send(packet.sender, "accounts:logged_out", "");
	}

	void on_open_lan(const network::Packet &packet)
	{
		send(packet.sender, "accounts:lan",
				"a server in a browser is on no network");
	}

	void* get_interface()
	{
		return dynamic_cast<Interface*>(this);
	}

	// The interface

	bool joined(PeerId peer){ return !name_of(peer).empty(); }
	bool is_player(const ss_ &name){ return !m_name.empty() && name == m_name; }

	ss_ name_of(PeerId peer)
	{
		auto it = m_peers.find(peer);
		return it == m_peers.end() ? ss_() : it->second.name;
	}
	PeerId find_peer(const ss_ &name)
	{
		for(auto &pair : m_peers)
			if(!name.empty() && pair.second.name == name)
				return pair.first;
		return 0;
	}
	sv_<PeerId> find_peers(const ss_ &name)
	{
		sv_<PeerId> out;
		for(auto &pair : m_peers)
			if(!name.empty() && pair.second.name == name)
				out.push_back(pair.first);
		return out;
	}

	void set_invite_links(bool on)
	{
		m_invite_links = on;
		say_link();
	}

	// What invite_link.h asks of the rest
	void let_resume(PeerId id, Peer &peer){} // (a page holds no place)
	#include "invite_link.h"
	ss_ banned(const ss_ &name, const ss_ &address){ return ""; }
	// A name the page's player had before
	bool deleted(const ss_ &name)
	{
		for(const ss_ &key : m_store->list("was_local/"))
			if(upper(key.substr(10)) == upper(name))
				return true;
		return false;
	}
	void stats_joined(Peer &peer){}
	void send_users_to_staff(){}
	void here_kicked(PeerId id)
	{
		auto it = m_peers.find(id);
		if(it == m_peers.end() || it->second.here_invited.empty())
			return;
		if(joined(m_local))
			return invited_kicked(id, it->second);
		it->second.here_invited.clear();
		login_error(id, HOST_AWAY);
	}
	void invited_named(PeerId peer)
	{
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->guest_named(peer);
		});
	}
	// The link is the page's to make, of the game's id and the secret
	void link_leads_to(json::Value &out)
	{
		const ss_ token = tab_token();
		out.set("tab", token.empty() ? ss_() : game_of_token(token));
	}

	// The token of the link there is, made with it; "" for no link
	ss_ tab_token()
	{
		const ss_ secret = invite_secret();
		ss_ kept;
		m_store->get("tab_link", kept);
		if(secret.empty()){
			if(!kept.empty())
				m_store->remove("tab_link");
			return "";
		}
		if(kept.compare(0, secret.size() + 1, secret+" ") == 0)
			return kept.substr(secret.size() + 1);
		std::random_device rd;
		ss_ bytes;
		for(int i = 0; i < 32; i++)
			bytes += (char)(rd() & 0xff);
		const ss_ token = in_base(bytes, 6, "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
				"abcdefghijklmnopqrstuvwxyz0123456789-_");
		m_store->set("tab_link", secret+" "+token);
		return token;
	}

	// To the page, what lets guests in: the link, where the app allows one
	// and the page's player has a name that is no guest's
	void say_link()
	{
		if(!m_store)
			return;
		json::Value v = json::object();
		const ss_ token = m_invite_links && !m_name.empty() ? tab_token() :
				ss_();
		v.set("token", token);
		v.set("game", game_of_token(token));
		v.set("secret", invite_secret());
		v.set("name", m_game_name);
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->let_guests(token.empty() ? ss_() : v.stringify());
		});
	}

	void on_guest_invited(const network::Packet &packet)
	{
		if(packet.sender == m_local || !joined(m_local))
			return login_error(packet.sender, HOST_AWAY);
		on_invited(packet);
	}

	// Not answered where the page does not host: no "Invite friends" there
	void on_host_link(const network::Packet &packet)
	{
		bool hosts = false;
		network::access(m_server, [&](network::Interface *inetwork){
			hosts = inetwork->page_hosts();
		});
		if(!hosts)
			return;
		on_invite_link(packet);
		say_link();
	}

	// No second login of a name to allow, or to ask about
	// ([ACC_ALREADY_HERE]): a guest back takes the place of the one before
	void set_multiple_logins(bool on){}
	void set_guests(bool on){}
	ss_ address_of(PeerId peer)
	{
		auto it = m_peers.find(peer);
		return it == m_peers.end() ? "" : it->second.address;
	}
	bool is_admin(const ss_ &name){ return is_player(name); }
	bool exists(const ss_ &name){ return is_player(name); }
	bool check_kept(const ss_ &name, const ss_ &token){ return false; }
	sv_<ss_> account_names()
	{
		return m_name.empty() ? sv_<ss_>{} : sv_<ss_>{m_name};
	}
	bool is_local(PeerId peer){ return peer != 0 && peer == m_local; }
	bool launched(){ return true; }
	// A page's server is never opened to the LAN
	bool lan_open(){ return false; }
	// (the game's, which the page hosts by: another game is asked about anew)
	void set_lan_name(const ss_ &name, bool account)
	{
		m_game_name = name;
		say_link();
	}
	void kick(PeerId peer, const ss_ &why)
	{
		log_i(MODULE, "%s kicked: %s", cs(name_of(peer)), cs(why));
		send(peer, "accounts:kicked", pack(why));
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->disconnect(peer);
		});
	}
	ss_ ban(const ss_ &name, const ss_ &by, int64_t until, const ss_ &reason)
	{
		return REFUSED;
	}
	ss_ unban(const ss_ &name_or_address, const ss_ &only_by){ return REFUSED; }
	sv_<ss_> ban_list(){ return {}; }
	ss_ create_account(const ss_ &name, const ss_ &password){ return REFUSED; }
	bool check_password(const ss_ &name, const ss_ &password){ return false; }
	ss_ set_password(const ss_ &name, const ss_ &password){ return REFUSED; }
	ss_ delete_account(const ss_ &name){ return REFUSED; }
	bool totp_on(const ss_ &name){ return false; }
	bool check_totp(const ss_ &name, const ss_ &code){ return false; }
	ss_ totp_begin(const ss_ &name){ return ""; }
	ss_ totp_confirm(const ss_ &name, const ss_ &code){ return REFUSED; }
	ss_ totp_off(const ss_ &name, const ss_ &code){ return REFUSED; }
	ss_ totp_uri(const ss_ &name, const ss_ &secret_base32){ return ""; }
	sv_<ss_> reported_bans(){ return {}; }
	bool registration_open(){ return false; }
	size_t linked_count(const ss_ &host){ return 0; }
	bool can_mail(){ return false; }
	void mail(const ss_ &to, const ss_ &subject, const ss_ &text,
			std::function<void(const ss_ &error)> done)
	{
		done("a server in a browser sends no mail");
	}
	int level(const ss_ &name){ return is_player(name) ? LV_ADMIN : LV_NEW; }
	ss_ set_level(const ss_ &name, int lv, const ss_ &by){ return REFUSED; }
	void report_storage(const ss_ &app,
			const std::map<ss_, uint64_t> &bytes){}
	uint64_t storage_budget(){ return 2048ull * 1024 * 1024; }
	void notify(int min_level, const ss_ &text, const ss_ &link){}
	// No Starport ID logins in the page
	sv_<ss_> starport_ids(const ss_ &name){ return {}; }
	// The page's player is the admin, who needs no builder privilege, and
	// a guest gets none
	bool has_priv(const ss_ &name, const ss_ &priv){ return false; }
	ss_ set_priv(const ss_ &name, const ss_ &priv, bool on, const ss_ &by)
	{
		return REFUSED;
	}
	// [KIT_AGENTS] no HTTP in a page, so no agents
	ss_ check_agent(const ss_ &token, AgentToken &out){ return REFUSED; }
	bool agents_on(){ return false; }
	void expect_camera(const ss_ &secret){}
	bool is_camera(PeerId peer){ return false; }
	bool camera_on(){ return false; }
	void set_agents_app(const ss_ &title){}
};

extern "C" {
	BUILDAT_EXPORT void* createModule_accounts(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
