// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's runtime: packages and vouches; publishing and Aitta installs
// ([KIT_SERVER_PUBLISH]); request_of() and run(), a box request and
// a run.
// Included by kit.cpp inside namespace kit ([FILE_SPLITS_1203]: moved
// out as it was).

	// ---- Packages ([KIT] stage 5): api.h says what one is

	void Module::load_packages()
	{
		for(const ss_ &k : m_store->list("package:")){
			ss_ row;
			if(!m_store->get(k, row))
				continue;
			const json::Value r = json::load_string(row.c_str());
			if(r.is_object())
				add_package(k.substr(8), r);
		}
		log_i(MODULE, "Kit packages: %zu", m_packages.size());
		// [AITTA_KEY_IDENTITY] Those no Aitta vouched for yet, asked again
		for(auto &p : m_packages)
			ask_vouch(p.first, p.second.get("local").is_true());
	}

	void Module::add_package(const ss_ &name, const json::Value &r)
	{
		for(auto it = m_package_types.begin(); it != m_package_types.end();)
			if(jstr(it->second, "package") == name)
				it = m_package_types.erase(it);
			else
				++it;
		m_packages[name] = r;
		const ss_ author = name.substr(0, name.find('/'));
		const json::Value &ts = r.get("types");
		if(ts.is_object())
			for(json::Iterator it(ts); it; ++it){
				json::Value t = (*it).deepcopy();
				t.set("package", name);
				m_package_types[author+"/"+it.key()] = t;
			}
	}

	void Module::on_package_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto answer = [&](bool ok, const ss_ &s){
			if(ok || peer_logs(peer))
				log_i(MODULE, "A package by peer %zu %s: %s", peer,
						ok ? "taken" : "refused", cs(s));
			json::Value a = json::object();
			a.set("ok", ok);
			a.set(ok ? "what" : "why", s);
			network::send(m_server, peer, "kit:package", a.stringify());
		};
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !pi->second.editing ||
				!can_edit(peer))
			return answer(false, "the tools on, with edit rights");
		const size_t za = packet.data.find('\0');
		const ss_ aitta = za == ss_::npos ? "" : packet.data.substr(0, za);
		const ss_ d = za == ss_::npos ? "" : packet.data.substr(za + 1);
		const size_t z = d.find('\0');
		bool plain = aitta.size() <= 200;
		for(char c : aitta)
			plain = plain && (unsigned char)c > 32 && c != 127;
		if(d.size() > MAX_PACKAGE_BYTES || z == ss_::npos || aitta.empty() ||
				!plain)
			return answer(false, "the Aitta, a 0 byte, a release's .sig, a 0 "
					"byte and its zip, "+itos(MAX_PACKAGE_BYTES >> 10)+
					" KiB at most");
		const ss_ why = take_package(pi->second.name,
				json::load_string(d.substr(0, z).c_str()), d.substr(z + 1), aitta,
				m_local_peers.count(peer) != 0);
		if(why.compare(0, 3, "ok ") == 0)
			return answer(true, why.substr(3));
		answer(false, why);
	}

	// A release's .sig and zip checked, unpacked and installed
	// (install_package()); [KIT_SERVER_PUBLISH] one the server fetched too
	ss_ Module::take_package(const ss_ &by, const json::Value &sig, const ss_ &zip,
			const ss_ &aitta, bool loopback_ok)
	{
		const ss_ sha = interface::sha256::hex(
				interface::sha256::calculate(zip));
		if(jstr(sig, "format") != interface::aitta::RELEASE_FORMAT ||
				jstr(sig, "sha256") != sha || !interface::aitta::verify(
				jstr(sig, "key"), zip, jstr(sig, "signature")))
			return "the signature does not match the archive";
		// Unpacked under the cache, read and thrown away
		const ss_ tmp = m_server->get_config().get<ss_>("cache_path")+
				"/kit_package_"+sha.substr(0, 16);
		sm_<ss_, ss_> files;
		ss_ why;
		try {
			interface::fs::create_directories(tmp+"/x");
			if(!interface::fs::write_file(tmp+"/p.zip", zip))
				throw Exception("cannot write "+tmp);
			interface::zip_extract(tmp+"/p.zip", tmp+"/x", MAX_PACKAGE_UNPACKED);
			for(const auto &e : interface::zip_list(tmp+"/p.zip"))
				if(!e.name.empty() && e.name.back() != '/')
					files[e.name] = read_file(tmp+"/x/"+e.name);
		} catch(std::exception &e){
			why = e.what();
		}
		interface::fs::remove_all(tmp);
		if(!why.empty())
			return "the archive: "+why;
		why = install_package(by, sig, files, aitta, loopback_ok);
		// [ALPHA_KIT_PACKAGES_PUBLIC] the version that made it, when another
		if(why.compare(0, 3, "ok ") != 0)
			why += interface::aitta::made_with(json::load_string(
					files["meta.json"].c_str()));
		return why;
	}

	// [AITTA_KEY_IDENTITY] What a package is called where people read
	// it: its author's name and its own, with its Aitta's host where
	// another installed package's author has that name under another key,
	// and " (unverified)" (and the host) where its Aitta did not vouch
	ss_ Module::package_label(const ss_ &id, const ss_ &what)
	{
		auto pk = m_packages.find(id);
		if(pk == m_packages.end())
			return what.empty() ? id : what;
		const json::Value &mf = pk->second.get("manifest");
		const ss_ author = jstr(mf, "author");
		bool shared = false;
		for(auto &o : m_packages)
			shared = shared || (o.first.substr(0, o.first.find('/')) !=
					id.substr(0, id.find('/')) &&
					jstr(o.second.get("manifest"), "author") == author);
		const bool vouched = pk->second.get("vouched").is_true();
		const ss_ host = interface::aitta::aitta_host(jstr(pk->second, "aitta"));
		return author+"/"+(what.empty() ? jstr(mf, "name") : what)+
				(shared || !vouched ? " @"+host : "")+
				(vouched ? "" : " (unverified)");
	}

	// A package's thing, "<fp>/<n>", as people read it ("alice/lamp");
	// anything else as it is
	ss_ Module::shown(const ss_ &n)
	{
		const size_t slash = n.find('/');
		if(slash == ss_::npos ||
				!interface::aitta::fingerprint_ok(n.substr(0, slash)))
			return n;
		const ss_ fp = n.substr(0, slash);
		for(auto &o : m_packages)
			if(o.first.compare(0, fp.size() + 1, fp+"/") == 0)
				return package_label(o.first, n.substr(slash + 1));
		return n;
	}

	void Module::ask_vouch(const ss_ &id, bool loopback_ok)
	{
		auto pk = m_packages.find(id);
		if(pk == m_packages.end() || pk->second.get("vouched").is_true())
			return;
		const int64_t now = interface::os::time_us();
		auto asked = m_vouch_asked.find(id);
		if(asked != m_vouch_asked.end() && (asked->second < 0 ||
				now - asked->second < VOUCH_AGAIN_US))
			return;
		const ss_ aitta = jstr(pk->second, "aitta"),
				key = jstr(pk->second, "key"),
				author = jstr(pk->second.get("manifest"), "author");
		if(!vouch_listed(aitta)){
			log_i(MODULE, "Package %s: unverified, kit_vouch does not "
					"ask %s", cs(id), cs(aitta));
			m_vouch_asked[id] = -1;
			return;
		}
		m_vouch_asked[id] = now;
		log_i(MODULE, "Package %s: asking %s whose key it is", cs(id),
				cs(aitta));
		vouch_thread(id, aitta, key, author, loopback_ok);
	}

	bool Module::vouch_listed(const ss_ &aitta)
	{
		// [KIT_SERVER_PUBLISH] one the admin listed, always
		if(!pub_listed(aitta).empty())
			return true;
		const ss_ allowed = m_server->get_config().get<ss_>("kit_vouch");
		bool listed = allowed.empty();
		if(allowed != "none"){
			std::istringstream list(allowed);
			ss_ a;
			while(std::getline(list, a, ','))
				listed = listed || a == aitta;
		}
		return listed;
	}

	// The vouch asked on a thread, its answer for take_vouches() under id
	void Module::vouch_thread(const ss_ &id, const ss_ &aitta, const ss_ &key,
			const ss_ &author, bool loopback_ok)
	{
		std::shared_ptr<VouchResults> results = m_vouches;
		// [KIT_SERVER_PUBLISH] one the admin listed asked as typed (LAN,
		// http)
		const ss_ listed = pub_listed(aitta);
		std::thread([=](){
			const ss_ why = !listed.empty() ? interface::aitta::listed_vouch(
					listed, key, author) : interface::aitta::vouch_guarded(aitta, key,
					author, loopback_ok);
			std::lock_guard<std::mutex> lock(results->m);
			results->r.push_back(std::make_pair(id, why));
		}).detach();
	}

	// The vouches answered: each package's row says it, and everyone's
	// labels follow
	void Module::take_vouches()
	{
		sv_<std::pair<ss_, ss_>> got;
		{
			std::lock_guard<std::mutex> lock(m_vouches->m);
			got.swap(m_vouches->r);
		}
		if(got.empty())
			return;
		for(auto &g : got){
			// [KIT_SCENE_PACKAGES] a scene's: said to whoever added it
			auto sv = m_scene_vouch.find(g.first);
			if(sv != m_scene_vouch.end()){
				const ss_ t = "The scene "+g.first.substr(6)+": "+(g.second.empty() ?
						"by "+sv->second.second+", its Aitta says" :
						"unverified, "+g.second.substr(0, 200));
				log_i(MODULE, "%s", cs(t));
				if(m_peers.count(sv->second.first))
					tell(sv->second.first, t);
				m_scene_vouch.erase(sv);
				continue;
			}
			auto pk = m_packages.find(g.first);
			if(pk == m_packages.end())
				continue;
			const ss_ host = interface::aitta::aitta_host(jstr(pk->second,
					"aitta"));
			if(g.second.empty()){
				pk->second.set("vouched", true);
				m_vouch_asked[g.first] = -1;
				log_i(MODULE, "Package %s: %s's on %s", cs(g.first),
						cs(jstr(pk->second.get("manifest"), "author")), cs(host));
			} else {
				log_i(MODULE, "Package %s: unverified by %s: %s", cs(g.first),
						cs(host), cs(g.second));
				// An answer that is not a vouch stands; an unreached
				// Aitta is asked again
				if(g.second.compare(0, 23, "the Aitta was not reach") != 0)
					m_vouch_asked[g.first] = -1;
			}
			m_store->set("package:"+g.first, pk->second.stringify());
		}
		send_state_all();
	}

	// [AITTA_KEY_IDENTITY] JSON from a package, every "<author>/<n>" of an
	// author in `keys` made "<fp>/<n>" (its own author's and its
	// dependencies')
	void Module::resolve_names(json::Value &v, const sm_<ss_, ss_> &keys)
	{
		if(v.is_string()){
			const ss_ s = v.as_string();
			const size_t slash = s.find('/');
			auto k = slash == ss_::npos ? keys.end() :
					keys.find(s.substr(0, slash));
			if(k != keys.end() && name_ok(s.substr(slash + 1)))
				v = json::Value((k->second+s.substr(slash)).c_str());
		} else if(v.is_array()){
			for(unsigned i = 0; i < v.size(); i++){
				json::Value e = v.at(i);
				resolve_names(e, keys);
				v.set_at(i, e);
			}
		} else if(v.is_object()){
			sv_<ss_> ks;
			for(json::Iterator it(v); it; ++it)
				ks.push_back(it.key());
			for(const ss_ &k : ks){
				json::Value e = v.get(k);
				resolve_names(e, keys);
				v.set(k, e);
			}
		}
	}

	void Module::pub_thread(std::function<std::function<void()>()> work)
	{
		sp_<PubJobs> jobs = m_pub_jobs;
		std::thread([jobs, work](){
			std::function<void()> f;
			try {
				f = work();
			} catch(std::exception &e){
				log_w(MODULE, "Publishing: %s", e.what());
			}
			std::lock_guard<std::mutex> lock(jobs->m);
			jobs->done.push_back(f);
		}).detach();
	}

	void Module::take_pub_jobs()
	{
		sv_<std::function<void()>> got;
		{
			std::lock_guard<std::mutex> lock(m_pub_jobs->m);
			got.swap(m_pub_jobs->done);
		}
		for(auto &f : got)
			if(f)
				f();
		// [KIT_AGENTS] a tool's answer that would come past the network's
		// ten seconds: said to be on its way
		m_mcp_waits.tick(m_server, "Still going after 8 s: list_aitta, "
				"get_state or publish_log says when it is done");
	}

	storage::Store* Module::pub_store()
	{
		if(!m_pub_save && m_server->has_module("storage"))
			storage::access(m_server, [&](storage::Interface *i){
				m_pub_save = i->open("_kit");
				if(!m_pub_save)
					m_pub_save = i->create("_kit");
			});
		return m_pub_save ? m_pub_save->store("publish") : nullptr;
	}

	ss_ Module::pub_get(const ss_ &key)
	{
		ss_ v;
		storage::Store *s = pub_store();
		if(s)
			s->get(key, v);
		return v;
	}

	// The server's key file's text; "" and why: none yet, others may read
	// it (POSIX), not a key
	ss_ Module::pub_key(ss_ &why)
	{
		const ss_ path = pub_key_path();
		why = "";
		if(path.empty()){
			why = "this server keeps no data of Kit's";
			return "";
		}
		if(!interface::fs::path_exists(path)){
			why = "the server has no publishing key: an admin makes it on the "
					"Publishing page (the Server window's Admin)";
			return "";
		}
#ifndef _WIN32
		struct stat st;
		if(lstat(path.c_str(), &st) != 0 || !S_ISREG(st.st_mode) ||
				(st.st_mode & 077)){
			why = "the server's key file is not a plain file only its owner "
					"reads: chmod 600 "+path;
			log_w(MODULE, "Publishing: %s", cs(why));
			return "";
		}
#endif
		const ss_ text = read_file(path);
		try {
			if(!interface::aitta::public_of(text).empty())
				return text;
		} catch(std::exception &){
		}
		why = "the server's key file "+path+" is not a key";
		return "";
	}

	bool Module::pub_name_ok(const ss_ &s)
	{
		if(s.empty() || s.size() > 40)
			return false;
		for(char c : s)
			if(!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_'))
				return false;
		return true;
	}

	// The key made: one per server, its author name with it ("" or why)
	ss_ Module::pub_keygen(const ss_ &author, const ss_ &by)
	{
		if(!pub_name_ok(author))
			return "the author name: 1 to 40 of a-z, 0-9 and _ (what the Aitta "
					"binds the key to)";
		const ss_ path = pub_key_path();
		if(path.empty())
			return "this server keeps no data of Kit's";
		if(interface::fs::path_exists(path))
			return "the server has its key already (one per server; its file "
					"is "+path+")";
		ss_ text, pub;
		interface::aitta::keygen(text, pub);
#ifndef _WIN32
		// Made closed to others (write_file()'s temporary and rename would
		// leave it the umask's), never over a file or a link there
		const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL |
				O_NOFOLLOW | O_CLOEXEC, 0600);
		bool ok = fd >= 0 && write(fd, text.data(), text.size()) ==
				(ssize_t)text.size() && fsync(fd) == 0;
		if(fd >= 0 && close(fd) != 0)
			ok = false;
#else
		// simplified: Windows keeps the user directory's ACL (the
		// user's own); a key there readable by others is the ACL's
		const bool ok = interface::fs::write_file(path, text);
#endif
		if(!ok){
			interface::fs::remove_all(path);
			return "cannot write "+path;
		}
		pub_store()->set("author", author);
		m_pub_bound.clear();
		log_i(MODULE, "Publishing: %s made the server's key, author %s, its "
				"public half %s", cs(by), cs(author), cs(pub));
		return "";
	}

	sv_<ss_> Module::pub_aittas()
	{
		sv_<ss_> out;
		const json::Value l = json::load_string(pub_get("aittas").c_str());
		for(unsigned i = 0; l.is_array() && i < l.size(); i++)
			if(l.at(i).is_string() && interface::aitta::listed_origin(
					l.at(i).as_string()) == l.at(i).as_string())
				out.push_back(l.at(i).as_string());
		return out;
	}

	// The listed Aitta an address names, as listed; "" for one not listed
	ss_ Module::pub_listed(const ss_ &aitta)
	{
		const ss_ o = interface::aitta::listed_origin(aitta);
		for(const ss_ &a : pub_aittas())
			if(!o.empty() && a == o)
				return a;
		return "";
	}

	// Whether peer may publish as the server: an admin's (the server's
	// own machine's too), or an account with "publisher"
	bool Module::may_publish(size_t peer, ss_ *account)
	{
		bool admin = false;
		const ss_ a = account_of(peer, &admin);
		if(account)
			*account = a;
		bool r = admin;
		if(!r && !a.empty() && m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				r = i->is_admin(a) || i->has_priv(a, "publisher");
			});
		return r;
	}

	// Each listed Aitta asked whether it binds the key to the author (again:
	// those asked before too); its answer to whoever has the page open
	void Module::pub_check(bool again)
	{
		const ss_ pub = pub_public(), author = pub_get("author");
		if(pub.empty())
			return;
		for(const ss_ &a : pub_aittas()){
			auto b = m_pub_bound.find(a);
			if(b != m_pub_bound.end() && (!again || b->second == "asking..."))
				continue;
			m_pub_bound[a] = "asking...";
			pub_thread([this, a, pub, author](){
				const ss_ why = interface::aitta::listed_vouch(a, pub, author);
				return std::function<void()>([this, a, pub, why](){
					if(pub != pub_public())
						return;
					m_pub_bound[a] = why;
					log_i(MODULE, "Publishing: %s %s", cs(a), why.empty() ?
							cs("binds the server's key to "+pub_get("author")) :
							cs(why));
					for(size_t p : m_pub_open)
						send_publishing(p);
				});
			});
		}
	}

	ss_ Module::pub_raise(const ss_ &v)
	{
		int n[3] = {0, 0, 0};
		if(sscanf(v.c_str(), "%d.%d.%d", &n[0], &n[1], &n[2]) != 3)
			return "1.0.0";
		return itos(n[0])+"."+itos(n[1])+"."+itos(n[2] + 1);
	}

	// The log's rows, the oldest first
	json::Value Module::pub_log()
	{
		json::Value out = json::array();
		storage::Store *s = pub_store();
		for(const ss_ &k : s ? s->list("log/") : sv_<ss_>()){
			ss_ v;
			s->get(k, v);
			const json::Value r = json::load_string(v.c_str());
			if(r.is_object())
				out.append(r);
		}
		return out;
	}

	// What the publish form and the Publishing page show: {author, key
	// (the public half), aittas: [{url, bound: "" or why}], default_aitta
	// (the official one's origin), bound (one
	// Aitta binds it), may, last: {name: the version last published}};
	// an admin's page also people: [{name, admin, builder, publisher}] and
	// the log
	void Module::send_publishing(size_t peer)
	{
		if(!m_peers.count(peer))
			return;
		bool admin = false;
		const ss_ you = account_of(peer, &admin);
		json::Value j = json::object(), as = json::array(),
				last = json::object();
		j.set("you", you.empty() ? m_peers[peer].name : you);
		j.set("author", pub_get("author"));
		j.set("key", pub_public());
		j.set("may", may_publish(peer));
		bool bound = false;
		for(const ss_ &a : pub_aittas()){
			json::Value o = json::object();
			auto b = m_pub_bound.find(a);
			o.set("url", a);
			o.set("bound", b == m_pub_bound.end() ? ss_("not asked") :
					b->second);
			bound = bound || (b != m_pub_bound.end() && b->second.empty());
			as.append(o);
		}
		j.set("aittas", as);
		// The page's Add offers it while the list lacks it (a check's
		// BUILDAT_AITTA_DEFAULT, as client/core/starport/init.lua's)
		const char *e = getenv("BUILDAT_AITTA_DEFAULT");
		const ss_ d = interface::aitta::listed_origin(e ? e : "");
		j.set("default_aitta", d.empty() ? ss_("https://aitta.buildat.org") : d);
		j.set("bound", bound);
		const json::Value log = pub_log();
		for(unsigned i = 0; i < log.size(); i++)
			last.set(jstr(log.at(i), "package").substr(
					jstr(log.at(i), "package").find('/') + 1),
					jstr(log.at(i), "version"));
		j.set("last", last);
		j.set("admin", admin);
		if(admin){
			json::Value people = json::array(), rows = json::array();
			accounts::access(m_server, [&](accounts::Interface *i){
				for(const ss_ &n : i->account_names()){
					const bool ad = i->is_admin(n), b = i->has_priv(n, "builder"),
							pu = i->has_priv(n, "publisher");
					if(!ad && !b && !pu)
						continue;
					json::Value o = json::object();
					o.set("name", n);
					o.set("admin", ad);
					o.set("builder", b);
					o.set("publisher", pu);
					people.append(o);
				}
			});
			for(unsigned i = log.size() > 50 ? log.size() - 50 : 0;
					i < log.size(); i++)
				rows.append(log.at(i));
			j.set("people", people);
			j.set("log", rows);
		}
		network::send(m_server, peer, "kit:publishing", j.stringify());
	}

	// "kit:publishing" {"op"}: "get" the form's or page's (as
	// send_publishing()); an admin's: "keygen" {author}, "aittas" {list},
	// "publisher" {name, on}, "check" (each Aitta asked again), "close"
	void Module::on_publishing(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const json::Value j = json::load_string(packet.data.c_str());
		const ss_ op = jstr(j, "op");
		bool admin = false;
		const ss_ by = account_of(peer, &admin);
		ss_ why;
		if(!m_peers.count(peer) || !j.is_object())
			return;
		if(op == "close"){
			m_pub_open.erase(peer);
			return;
		}
		auto refuse = [&](const ss_ &s){
			why = s;
		};
		if(NO_PUBLISH)
			why = NO_PUBLISH;
		else if(op == "get" && !admin && !can_edit(peer))
			why = "the publish form is a builder's";
		else if(op != "get" && !admin)
			why = "the Publishing page is an admin's";
		// Install a template from an Aitta...: the list, an install
		else if(op == "templates"){
			json::Value t = json::object();
			t.set("kind", "template");
			aitta_list(peer, t, refuse);
		} else if(op == "install_template"){
			json::Value t = j.deepcopy();
			t.set("kind", "template");
			aitta_install(peer, m_peers[peer], t, refuse);
		} else if(op == "keygen")
			why = pub_keygen(jstr(j, "author"), by.empty() ? "the Host" : by);
		else if(op == "aittas"){
			json::Value l = json::array();
			const json::Value &in = j.get("list");
			std::set<ss_> had;
			for(unsigned i = 0; in.is_array() && i < in.size() && why.empty();
					i++){
				const ss_ a = in.at(i).is_string() ? in.at(i).as_string() : "";
				const ss_ o = interface::aitta::listed_origin(a);
				if(o.empty())
					why = "not an Aitta's address, http(s)://host[:port]: "+
							a.substr(0, 80);
				else if(!had.count(o) && had.size() >= 8)
					why = "8 Aittas at most";
				else if(had.insert(o).second)
					l.append(o);
			}
			if(why.empty()){
				pub_store()->set("aittas", l.stringify());
				log_i(MODULE, "Publishing: %s set the Aittas: %s", cs(by),
						cs(l.stringify()));
				// (the editors' New tabs go through the server from here)
				send_state_all();
			}
		} else if(op == "publisher"){
			accounts::access(m_server, [&](accounts::Interface *i){
				why = i->set_priv(jstr(j, "name"), "publisher",
						j.get("on").is_true(), by);
			});
			if(why.empty())
				log_i(MODULE, "Publishing: %s %s %s the right to publish as the "
						"server", cs(by), j.get("on").is_true() ? "gave" : "took",
						cs(jstr(j, "name").substr(0, 64)));
		} else if(op == "check"){
			pub_check(true);
		} else if(op != "get"){
			why = "no op \""+op.substr(0, 32)+"\"";
		}
		if(!why.empty()){
			if(peer_logs(peer))
				log_i(MODULE, "Publishing: %s by %s refused: %s",
						cs(op.substr(0, 32)), cs(by), cs(why));
			json::Value a = json::object();
			a.set("why", why);
			network::send(m_server, peer, "kit:publishing_refused", a.stringify());
			// (the page again after an admin's or a builder's refusal; a
			// player who is neither gets none)
			if(op == "get" || (!admin && !can_edit(peer)))
				return;
		}
		m_pub_open.insert(peer);
		pub_check(false);
		send_publishing(peer);
	}

	// [KIT_API_1] (kit_api1_review.md items 3, 4 and 10) What a game's own
	// type or client part may use that Kit API 1 does not promise: it may
	// change in any release (api.h's "Kit API 1"). get_guide, put_type's
	// text and api.h say "(experimental)" beside each; a whole type of
	// Kit's is marked by its own `experimental = true` (kit/path,
	// kit/parallax). A name ending in "(" is a call
	const char *const* Module::experimental_names()
	{
		static const char *const N[] = {
			// generators
			"on_build", "c:child", "c:link", "c:voxel_box", "c.entities",
			"c.move_lib", "c:generate",
			// driving bots
			"c:drive", "c.body", "c.path",
			// kit/bot's driving and asking (api.h's "Kit API 1"): matched in
			// the surface listing (util/api_names.py); a Lua file never names
			// them so, so the publish scan finds none (simplified: a
			// published game linking to ask is not warned; a driving bot is,
			// by pub_experimental's own test)
			"kit/bot param drive", "kit/bot param skill", "kit/bot input ask",
			// [VOICE_CHAT] voice chat (the same: pub_experimental's own test)
			"kit/game_rules param voice", "kit/game_rules param voice_channel",
			"kit/game_rules param voice_range",
			// a movement's touch bar
			"touch_axes",
			// outside the promise: the client's whole module, a movement's
			// internal w methods (move.lua's head)
			".internal", "w:pose_at(", "w:deck_velocity(", "w:height(",
			"w:ground_max(", "w:sweep(", "w:sweep_turned(", "w:sweep_polys(",
			"w:shed(", "w:blocked(", "w:pushed(", "w:slide(", "w:ray_objects(",
			"w:floor_at(", "w:hold(", "w:plane_edges(", "w:frame_world(",
			"w:walk_on(", "w:walk_flat(", nullptr};
		return N;
	}

	// The experimental parts of Kit a release's files use, as a warning
	// ("" none): the placed types marked experimental (any {"type": ...} in
	// its JSON files), a kit/bot that drives, and each Lua file naming one
	// of experimental_names() outside a comment. Publishing is not blocked.
	// simplified: a comment is "--" to the line's end (a string holding
	// "--" hides the rest of its line, a --[[ block's later lines are read
	// as code); a kit/bot_driver a spawner names is
	// not seen (Brimstone's generator says it anyway)
	ss_ Module::pub_experimental(const sv_<std::pair<ss_, ss_>> &files)
	{
		auto word = [](char c){
			return isalnum((unsigned char)c) || c == '_';
		};
		std::set<ss_> types;
		sm_<ss_, std::set<ss_>> by;
		std::function<void(const json::Value&)> walk =
				[&](const json::Value &v){
			if(v.is_object()){
				const ss_ t = jstr(v, "type");
				auto it = m_types.find(t);
				if(it != m_types.end() &&
						it->second.decl.get("experimental").is_true())
					types.insert(t);
				if(t == "kit/bot" && v.get("params").get("drive").is_true())
					types.insert("kit/bot's drive");
				if(t == "kit/game_rules" &&
						v.get("params").get("voice").is_true())
					types.insert("kit/game_rules' voice");
			}
			if(v.is_object() || v.is_array())
				for(json::Iterator it(v); it; ++it)
					walk(*it);
		};
		for(auto &f : files){
			const ss_ &n = f.first;
			if(n.size() > 5 && n.compare(n.size() - 5, 5, ".json") == 0){
				walk(json::load_string(f.second.c_str()));
				continue;
			}
			if(n.size() <= 4 || n.compare(n.size() - 4, 4, ".lua") != 0)
				continue;
			ss_ src;
			for(size_t at = 0; at < f.second.size();){
				size_t nl = f.second.find('\n', at);
				nl = nl == ss_::npos ? f.second.size() : nl;
				src += f.second.substr(at, std::min(f.second.find("--", at),
						nl) - at)+"\n";
				at = nl + 1;
			}
			for(const char *const *x = experimental_names(); *x; x++){
				const ss_ name = *x;
				for(size_t at = src.find(name); at != ss_::npos;
						at = src.find(name, at + 1)){
					const size_t end = at + name.size();
					if((at == 0 || !word(name[0]) || !word(src[at - 1])) &&
							(end >= src.size() || !word(name.back()) ||
							!word(src[end]))){
						by[name].insert(n);
						break;
					}
				}
			}
		}
		ss_ s;
		for(auto &b : by){
			ss_ in;
			for(const ss_ &n : b.second)
				in += (in.empty() ? "" : ", ")+n;
			s += (s.empty() ? "" : ", ")+b.first+" ("+in+")";
		}
		for(const ss_ &t : types)
			s += (s.empty() ? "" : ", ")+t;
		if(s.size() > 600)
			s = s.substr(0, 597)+"...";
		return s.empty() ? s : "Uses experimental parts of Kit, which may "
				"change in any release: "+s+".";
	}

	// The warning on a release made by the builder's own key (an export's
	// publish): logged, and to the builder's client as a kit:warning
	void Module::pub_warn_experimental(size_t peer, const Peer &p,
			const sv_<std::pair<ss_, ss_>> &files)
	{
		const ss_ w = pub_experimental(files);
		if(w.empty())
			return;
		log_i(MODULE, "%s publishes with the own key: %s", cs(p.name), cs(w));
		network::send(m_server, peer, "kit:warning", w);
	}

	// {"op": "server_publish", "what": "scene", "project" or "prefabs",
	// "scene" (none: the builder's), "name", "version" (none: the next of
	// the last published, else 1.0.0), "license", "description", "title"
	// (none: the scene's or project's), "aitta" (one listed)}: the release
	// made as `buildat aitta pack` makes one (its checks), signed with the
	// server's key and put on the Aitta on a thread; answered
	// "kit:server_publish" {ok, what or why, name, version, sha256, aitta}
	void Module::server_publish(size_t peer, Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		ss_ account, why;
		if(NO_PUBLISH)
			return refuse(NO_PUBLISH);
		// [KIT_DRAFT_TYPES]
		if(in_draft())
			return refuse(active_session()->bench ? "editing a prefab: Close it first, a "
					"package is of the game" : "in a draft: a package is of the "
					"game as it is, publish the draft into it first (publish) or "
					"leave it");
		if(!may_publish(peer, &account))
			return refuse(p.name+" may not publish as the server (the Host "
					"gives the right on the Publishing page)");
		if(m_mcp_waits.count(peer))
			return refuse("one at a time: the last is still going");
		if(pub_key(why).empty())
			return refuse(why);
		const ss_ author = pub_get("author"),
				aitta = pub_listed(jstr(j, "aitta"));
		if(aitta.empty())
			return refuse("the Aitta \""+jstr(j, "aitta").substr(0, 80)+"\" is "
					"not one the server publishes to (the Publishing page's list)");
		const ss_ what = jstr(j, "what");
		const ss_ kind = what == "scene" ? "scene" : what == "project" ?
				"template" : what == "prefabs" ? "kit" : "";
		if(kind.empty())
			return refuse("what: scene, project or prefabs");
		why = interface::aitta::publish_refusal(BUILDAT_VERSION, aitta, kind);
		if(!why.empty())
			return refuse(why);
		const ss_ name = jstr(j, "name"), licence = jstr(j, "license");
		if(!pub_name_ok(name))
			return refuse("name: 1 to 40 of a-z, 0-9 and _");
		bool lic_ok = false;
		for(const char *const *l = pub_licences(); *l; l++)
			lic_ok = lic_ok || licence == *l;
		if(!lic_ok)
			return refuse("license: CC0-1.0, CC-BY-4.0, CC-BY-SA-4.0, MIT or "
					"LicenseRef-All-rights-reserved");
		ss_ version = jstr(j, "version");
		if(version.empty()){
			const json::Value log = pub_log();
			for(unsigned i = 0; i < log.size(); i++)
				if(jstr(log.at(i), "package") == author+"/"+name)
					version = jstr(log.at(i), "version");
			version = version.empty() ? ss_("1.0.0") : pub_raise(version);
		}
		// Its files, as an export's
		sv_<std::pair<ss_, ss_>> files;
		json::Value deps = json::array();
		const ss_ scene = jstr(j, "scene").empty() ? p.scene :
				jstr(j, "scene").substr(0, 64);
		if(kind == "scene" ? !scene_files(author_of(p), scene, files, why) :
				kind == "template" ? !project_files(p, files, why) : false)
			return refuse(why);
		if(kind == "kit"){
			json::Value x;
			if(!prefab_export(p, author, x, why))
				return refuse(why);
			for(json::Iterator it(x.get("files")); it; ++it)
				files.push_back({it.key(), (*it).as_string()});
			for(json::Iterator it(x.get("hex")); it; ++it){
				const ss_ h = (*it).as_string();
				ss_ b;
				for(size_t i = 0; i + 1 < h.size(); i += 2)
					b += (char)std::stoi(h.substr(i, 2), nullptr, 16);
				files.push_back({it.key(), b});
			}
			deps = x.get("dependencies");
		}
		// [KIT_API_1] (item 10) in the answer, not blocking
		const ss_ exp = pub_experimental(files);
		json::Value m = json::object();
		for(auto it = files.begin(); it != files.end();){
			if(it->first == "meta.json")
				m = json::load_string(it->second.c_str());
			if(it->first == "meta.json" || it->first == "LICENSE")
				it = files.erase(it);
			else
				++it;
		}
		const ss_ title = !jstr(j, "title").empty() ?
				title_cut(jstr(j, "title")) : !jstr(m, "title").empty() ?
				jstr(m, "title") : name;
		json::Value by = json::object();
		by.set("account", account.empty() ? p.name : account);
		if(!account.empty() && m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				const sv_<ss_> ids = i->starport_ids(account);
				if(!ids.empty())
					by.set("starport_id", ids[0]);
			});
		m.set("kind", kind);
		m.set("author", author);
		m.set("name", name);
		m.set("title", title);
		m.set("version", version);
		m.set("engine_api", (int64_t)interface::aitta::ENGINE_API);
		m.set("kit_api", m_api); // [KIT_API_1]
		m.set("license_code", licence);
		m.set("license_media", licence);
		m.set("description", jstr(j, "description"));
		m.set("published_by", by);
		if(kind == "kit" && deps.size())
			m.set("dependencies", deps);
		const ss_ builder = jstr(by, "account");
		files.push_back({"meta.json", m.stringify()+"\n"});
		files.push_back({"LICENSE", title+", by "+builder+", published by "+
				author+" (the server's key) on "+interface::aitta::aitta_host(
				aitta)+".\n\n"+(licence == "LicenseRef-All-rights-reserved" ?
				ss_("All rights reserved.") : "Licensed under "+licence+
				" (https://spdx.org/licenses/"+licence+".html).")+"\n"});
		// Packed and signed as `buildat aitta pack` does (its checks, the
		// buildat_version), the key read from its file there
		const ss_ tmp = m_server->get_config().get<ss_>("cache_path")+
				"/kit_publish_"+itos(interface::os::time_us());
		ss_ zip, sig;
		try {
			for(auto &f : files){
				const ss_ path = tmp+"/pkg/"+f.first;
				interface::fs::create_directories(
						interface::fs::strip_file_name(path));
				if(!interface::fs::write_file(path, f.second))
					throw Exception("cannot write "+path);
			}
			const ss_ zp = interface::aitta::pack(tmp+"/pkg", pub_key_path(),
					tmp+"/out");
			zip = read_file(zp);
			sig = read_file(interface::fs::strip_file_extension(zp)+".sig");
		} catch(std::exception &e){
			why = e.what();
		}
		interface::fs::remove_all(tmp);
		// (the scratch directory's name left out)
		for(size_t at; (at = why.find(tmp+"/pkg/")) != ss_::npos;)
			why.erase(at, tmp.size() + 5);
		if(!why.empty() || zip.empty() || sig.empty())
			return refuse("not packed: "+(why.empty() ? ss_("no release") : why));
		json::Value row = json::object();
		row.set("time", (int64_t)(interface::os::time_us() / 1000000));
		row.set("builder", by);
		row.set("package", author+"/"+name);
		row.set("kind", kind);
		row.set("version", version);
		row.set("sha256", jstr(json::load_string(sig.c_str()), "sha256"));
		row.set("aitta", aitta);
		log_i(MODULE, "%s publishes %s/%s %s (%s, %zu bytes, sha256 %s) as the "
				"server to %s%s", cs(p.name), cs(author), cs(name), cs(version),
				cs(kind), zip.size(), cs(jstr(row, "sha256")), cs(aitta),
				cs(exp.empty() ? exp : ". "+exp));
		m_edit_what = "Publishing "+author+"/"+name+" "+version+" to "+aitta+
				"...";
		pub_wait(peer);
		pub_thread([this, peer, aitta, sig, zip, row, exp](){
			ss_ result, err;
			try {
				result = interface::aitta::upload(aitta, sig, zip);
			} catch(std::exception &e){
				err = e.what();
			}
			return std::function<void()>([this, peer, row, result, err, exp](){
				json::Value a = json::object();
				const ss_ id = jstr(row, "package")+" "+jstr(row, "version");
				a.set("ok", err.empty());
				for(const char *k : {"package", "version", "sha256", "aitta"})
					a.set(k, jstr(row, k));
				if(err.empty()){
					// (17 digits: in order as text)
					pub_store()->set("log/"+itos(interface::os::time_us() +
							(int64_t)10000000000000000LL), row.stringify());
					a.set("what", "Published "+id+" as the server on "+
							jstr(row, "aitta")+": "+result+(exp.empty() ? exp :
							". "+exp));
				} else {
					a.set("why", "Not published: "+err.substr(0, 300));
				}
				log_i(MODULE, "Publishing %s by %s: %s", cs(id),
						cs(jstr(row.get("builder"), "account")),
						cs(err.empty() ? result : err));
				pub_answer(peer, "kit:server_publish", a, err.empty() ?
						jstr(a, "what")+" (sha256 "+jstr(row, "sha256")+")" :
						jstr(a, "why"), !err.empty());
				for(size_t p : m_pub_open)
					send_publishing(p);
			});
		});
	}

	// A thread's end said: to an agent its tool's answer (text), to a
	// client the packet a
	void Module::pub_answer(size_t peer, const ss_ &packet, const json::Value &a,
			const ss_ &text, bool failed)
	{
		if(m_mcp_waits.count(peer))
			return mcp_answer(peer, text, failed);
		if(!m_peers.count(peer) || agent_of(peer))
			return;
		network::send(m_server, peer, packet, a.stringify());
	}

	// A listed Aitta's list, its releases of a kind the newest each
	// (<fp>/<name>), not delisted and of this engine's API: {aitta, key,
	// author, name, version, title, description, game, sha256, review,
	// dependencies}. Blocking (a thread's)
	json::Value Module::pub_list(const ss_ &aitta, const ss_ &kind)
	{
		const json::Value v = json::load_string(interface::aitta::listed_get(
				aitta, "/api/v1/aitta/list", PUB_LIST_MAX, PUB_TIMEOUT_S).c_str());
		const json::Value &rs = v.get("releases");
		sm_<ss_, json::Value> newest;
		for(unsigned i = 0; rs.is_array() && i < rs.size(); i++){
			const json::Value &r = rs.at(i);
			const json::Value &m = r.get("manifest");
			const ss_ fp = interface::aitta::fingerprint(jstr(r, "key")),
					name = jstr(r, "name"), sha = jstr(r, "sha256");
			bool hex = sha.size() == 64;
			for(char c : sha)
				hex = hex && isxdigit((unsigned char)c);
			const int64_t api = json::jint(r, "engine_api", 0);
			if(fp.empty() || !pub_name_ok(name) || !hex || !m.is_object() ||
					jstr(m, "kind") != kind || r.get("delisted").is_true() ||
					api < interface::aitta::ENGINE_API_MIN ||
					api > interface::aitta::ENGINE_API ||
					json::jint(m, "kit_api", 1) > interface::aitta::KIT_API)
				continue;
			const ss_ key = fp+"/"+name;
			auto had = newest.find(key);
			if(had != newest.end() && !interface::aitta::version_less(
					jstr(had->second, "version"), jstr(r, "version")))
				continue;
			json::Value o = json::object();
			o.set("aitta", aitta);
			o.set("key", key);
			for(const char *k : {"author", "name", "version", "sha256",
					"review"})
				o.set(k, jstr(r, k).substr(0, 80));
			o.set("title", jstr(m, "title").substr(0, 40));
			o.set("description", jstr(m, "description").substr(0, 300));
			o.set("game", jstr(m, "game").substr(0, 81));
			o.set("buildat_version", jstr(m, "buildat_version").substr(0, 40));
			o.set("dependencies", m.get("dependencies").is_array() ?
					m.get("dependencies") : json::array());
			newest[key] = o;
		}
		json::Value out = json::array();
		for(auto &n : newest)
			out.append(n.second);
		return out;
	}

	// {"op": "aitta_list", "kind": "kit", "scene" or "template", "game"
	// (none: any)}: each listed Aitta's (pub_list()), on a thread:
	// "kit:aitta_list" {kind, items, failed: [an Aitta's why]}
	void Module::aitta_list(size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ kind = jstr(j, "kind"), game = jstr(j, "game");
		if(kind != "kit" && kind != "scene" && kind != "template")
			return refuse("kind: kit, scene or template");
		if(m_mcp_waits.count(peer))
			return refuse("one at a time: the last is still going");
		const sv_<ss_> aittas = pub_aittas();
		if(aittas.empty())
			return refuse("the server lists no Aittas (the Publishing page)");
		pub_wait(peer);
		pub_thread([this, peer, kind, game, aittas](){
			json::Value items = json::array(), failed = json::array();
			for(const ss_ &a : aittas){
				try {
					const json::Value l = pub_list(a, kind);
					for(unsigned i = 0; i < l.size(); i++)
						if(game.empty() || jstr(l.at(i), "game") == game)
							items.append(l.at(i));
				} catch(std::exception &e){
					failed.append(a+": "+ss_(e.what()).substr(0, 200));
				}
			}
			return std::function<void()>([this, peer, kind, items, failed](){
				json::Value a = json::object();
				a.set("kind", kind);
				a.set("items", items);
				a.set("failed", failed);
				log_i(MODULE, "The Aittas' %s packages for peer %zu: %zu (%zu "
						"Aittas failed)", cs(kind), peer, (size_t)items.size(),
						(size_t)failed.size());
				pub_answer(peer, "kit:aitta_list", a, a.stringify(), false);
			});
		});
	}

	// A release's .sig and zip off a listed Aitta, the zip max_bytes at
	// most. Blocking (a thread's)
	std::pair<ss_, ss_> Module::pub_fetch(const ss_ &aitta, const ss_ &sha,
			size_t max_bytes)
	{
		const ss_ base = "/api/v1/aitta/archive/"+sha;
		return std::make_pair(interface::aitta::listed_get(aitta, base+".sig",
				interface::aitta::VOUCH_MAX_BYTES, PUB_TIMEOUT_S),
				interface::aitta::listed_get(aitta, base+".zip", max_bytes,
				PUB_TIMEOUT_S));
	}

	// {"op": "aitta_install", "aitta" (a listed one), "key" (<fp>/<name>,
	// as aitta_list gives it), "kind"}: its newest release fetched by the
	// server on a thread and taken as the client's fetch of it is: a Kit
	// package (with the packages it depends on, 16 at most, from the same
	// Aitta) installed, a scene added (add_scene_data()); an admin's
	// template installed into <user>/installed (New's Start from), its
	// Aitta's vouch recorded. Answered "kit:aitta_install" {ok, what or
	// why}; a scene's "kit:scene" too, as an add from a file
	void Module::aitta_install(size_t peer, Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ kind = jstr(j, "kind"), key = jstr(j, "key"),
				aitta = pub_listed(jstr(j, "aitta"));
		if(kind != "kit" && kind != "scene" && kind != "template")
			return refuse("kind: kit, scene or template");
		if(aitta.empty())
			return refuse("the Aitta \""+jstr(j, "aitta").substr(0, 80)+"\" is "
					"not one the server fetches from (the Publishing page's list)");
		bool admin = false;
		account_of(peer, &admin);
		if(kind == "template" && !admin)
			return refuse("only an admin installs a template (New's Start "
					"from list is the server's)");
		if(kind == "scene" && !m_host.make_scene)
			return refuse("the app makes no scenes");
		if(m_mcp_waits.count(peer))
			return refuse("one at a time: the last is still going");
		const ss_ user = m_server->get_config().get<ss_>("user_path"),
				cache = m_server->get_config().get<ss_>("cache_path");
		const ss_ by = p.name;
		// [KIT_SCENE_TREE] a scene's: the scene it goes under ("": the root)
		const ss_ parent = jstr(j, "parent").substr(0, 64);
		log_i(MODULE, "%s installs %s %s from %s", cs(by), cs(kind),
				cs(key.substr(0, 80)), cs(aitta));
		m_edit_what = "Fetching "+key.substr(0, 80)+" from "+aitta+"...";
		pub_wait(peer);
		pub_thread([this, peer, kind, key, aitta, user, cache, by, parent](){
			// Each release to take, those it depends on first
			sv_<std::pair<json::Value, std::pair<ss_, ss_>>> got;
			ss_ why, done;
			try {
				const json::Value l = pub_list(aitta, kind);
				std::function<void(const ss_&, const ss_&, int)> want =
						[&](const ss_ &k, const ss_ &min, int depth){
					// (a dependency by "<author>/<name>", on the same Aitta)
					json::Value r;
					for(unsigned i = 0; i < l.size(); i++)
						if(jstr(l.at(i), "key") == k || (depth > 0 &&
								jstr(l.at(i), "author")+"/"+jstr(l.at(i), "name") == k))
							r = l.at(i);
					if(!r.is_object())
						throw Exception(k.substr(0, 81)+" is not on "+aitta);
					if(!min.empty() && interface::aitta::version_less(
							jstr(r, "version"), min))
						throw Exception(k.substr(0, 81)+" "+min.substr(0, 40)+
								" or newer is not on "+aitta);
					for(auto &g : got)
						if(jstr(g.first, "key") == jstr(r, "key"))
							return;
					if(got.size() >= 16 || depth > 16)
						throw Exception("more than 16 packages to fetch");
					const json::Value ds = r.get("dependencies");
					for(unsigned i = 0; ds.is_array() && i < ds.size(); i++)
						want(jstr(ds.at(i), "kit"), jstr(ds.at(i), "version"),
								depth + 1);
					got.push_back({r, pub_fetch(aitta, jstr(r, "sha256"),
							kind == "kit" ? MAX_PACKAGE_BYTES : kind == "scene" ?
							MAX_SCENE_BYTES : PUB_TEMPLATE_MAX)});
				};
				want(key, "", 0);
				// A template into <user>/installed here, on the thread
				if(kind == "template"){
					const ss_ tmp = cache+"/kit_template_"+
							itos(interface::os::time_us());
					const ss_ zp = tmp+"/r.zip", sp = tmp+"/r.sig";
					interface::fs::create_directories(tmp);
					try {
						if(!interface::fs::write_file(zp, got[0].second.second) ||
								!interface::fs::write_file(sp, got[0].second.first))
							throw Exception("cannot write "+tmp);
						if(interface::aitta::release_kind(zp) != "template")
							throw Exception("not a template (its meta.json's kind)");
						const ss_ dir = interface::aitta::install(zp, sp, user,
								false, "", aitta);
						const ss_ pub = jstr(json::load_string(
								got[0].second.first.c_str()), "key");
						const ss_ vwhy = interface::aitta::listed_vouch(aitta, pub,
								jstr(got[0].first, "author"));
						if(vwhy.empty())
							interface::aitta::record_vouch(user,
									interface::aitta::fingerprint(pub), aitta,
									jstr(got[0].first, "author"));
						done = "the template "+jstr(got[0].first, "title")+" ("+
								jstr(got[0].first, "author")+"/"+
								jstr(got[0].first, "name")+" "+
								jstr(got[0].first, "version")+") in "+dir+(vwhy.empty() ?
								ss_(", its Aitta vouches") : ", unverified: "+vwhy);
					} catch(...){
						interface::fs::remove_all(tmp);
						throw;
					}
					interface::fs::remove_all(tmp);
				}
			} catch(std::exception &e){
				why = e.what();
			}
			return std::function<void()>([this, peer, kind, aitta, got, why,
					done, by, parent](){
				json::Value a = json::object();
				ss_ w = why, what = done;
				if(w.empty() && kind == "template"){
					// Workbench's New lists it
					m_server->emit_event(ss_("kit:templates_changed"));
				} else if(w.empty() && kind == "scene"){
					SessionScope sc(*this, session_of_peer(peer));
					json::Value s = json::object();
					const ss_ sig = got[0].second.first;
					w = add_scene_data(peer, aitta+ss_(1, '\0')+sig+ss_(1, '\0')+
							got[0].second.second, s, parent);
					what = jstr(s, "what");
					s.set("ok", w.empty());
					if(!w.empty())
						s.set("why", w);
					if(!agent_of(peer) && m_peers.count(peer))
						network::send(m_server, peer, "kit:scene", s.stringify());
				} else if(w.empty()){
					SessionScope sc(*this, session_of_peer(peer));
					for(auto &g : got){
						const ss_ r = take_package(by, json::load_string(
								g.second.first.c_str()), g.second.second, aitta, true);
						if(r.compare(0, 3, "ok ") != 0){
							w = jstr(g.first, "author")+"/"+jstr(g.first, "name")+": "+
									r;
							break;
						}
						what += (what.empty() ? "" : "; ")+r.substr(3);
					}
					if(!got.empty())
						send_state_all();
				}
				a.set("ok", w.empty());
				a.set(w.empty() ? "what" : "why", w.empty() ? what : w);
				log_i(MODULE, "An install from %s by %s %s: %s", cs(aitta), cs(by),
						w.empty() ? "done" : "refused", cs(w.empty() ? what : w));
				pub_answer(peer, "kit:aitta_install", a, w.empty() ? "Installed: "+
						what : "Refused: "+w, !w.empty());
			});
		});
	}

	// [KIT_AGENTS] publish_log: the log's rows (an admin token's)
	ss_ Module::agent_publish_log(size_t peer, bool &failed)
	{
		bool admin = false;
		account_of(peer, &admin);
		failed = !admin;
		return admin ? pub_log().stringify() : "Refused: the publishing log "
				"is an admin's (an admin token's)";
	}

	// [KIT_PROJECT_EXPORT] A template's first start: the rest of an export
	// from its directory (project_files()), each row checked as a builder's
	// own would be and left out where refused (logged): the textures
	// (stored as uploads, a row's name for one that comes out other renamed),
	// voxel types, item types, sounds and prefabs; each scene's heightmap
	// samples and decorations, rows the World takes as it starts. Its
	// edits.bin's, for import_cells() after
	json::Value Module::import_export(const ss_ &dir)
	{
		size_t textures = 0, took = 0, left = 0, kept = 0, samples = 0,
				decors = 0;
		import_rows(dir, false, textures, took, left, kept);
		const json::Value edits = read_edits(dir);
		import_hm(edits, samples, decors);
		// (a template with none of an export's files says nothing)
		bool any = false;
		for(const char *f : {"textures", "voxels.json", "items.json",
				"sounds.json", "prefabs.json", "weaves.json", "edits.bin"})
			any = any || interface::fs::path_exists(dir+"/"+f);
		if(any)
			log_i(MODULE, "The template's export: %zu textures, %zu rows (%zu "
					"left out), %zu heightmap samples, %zu decorations", textures,
					took, left, samples, decors);
		return edits;
	}

	ss_ Module::request_of(const Entity &e, const Instance &in, const Run &r)
	{
		ss_ o = "Rreturn {type=";
		lua_lit(json::Value(in.type), o);
		o += ",handler=";
		lua_lit(json::Value(r.handler), o);
		o += ",id="+itos(e.id);
		// [KIT_PANEL_PARENT]
		if(const uint64_t pn = panel_of(e))
			o += ",panel="+itos(pn);
		// [KIT_TOOLS_1] a player's entity (kit/health respawns them);
		// [KIT_GUIDE_BOTS_2] a bot's
		if(e.kind == "player" || is_bot(e))
			o += ",is_player=true";
		if(e.has_pos){
			// [KIT_NESTING] the world's
			double w[3];
			Turn wq;
			world_of(e, w, &wq);
			o += ",pos={";
			for(int k = 0; k < 3; k++){
				lua_lit(json::Value(w[k]), o);
				o += ',';
			}
			o += "},yaw=";
			lua_lit(json::Value(wq.yaw()), o);
		}
		o += ",params=";
		// [KIT_INVENTORY_PLAY] Kit's own inventory stores by the rules
		lua_lit(in.type == "kit/inventory" ? inv_params() : in.params, o);
		o += ",state=";
		lua_lit(in.state, o);
		o += ",args=";
		lua_lit(r.args, o);
		o += ",nargs="+itos(r.args.size());
		// [KIT_GENERATORS] (4z37f) a build's: its children's cap, and its
		// scene's entities (not its own children): {id, name, types, pos
		// (the world's), yaw}
		if(r.handler == "on_build"){
			o += ",max_children="+itos(m_types[in.type].children)+",entities={";
			ss_ gs;
			scene_of(e, &gs);
			size_t n = 0;
			for(auto &x : m_entities){
				ss_ xs;
				if(x.first == e.id || !authored(x.second) ||
						!x.second.kind.empty() || (uint64_t)json::jint(
						x.second.built, "by", 0) == e.id ||
						!scene_of(x.second, &xs) || xs != gs || ++n > MAX_BUILT_MOST)
					continue;
				json::Value ej = json::object(), ts = json::array();
				ej.set("id", (int64_t)x.first);
				ej.set("name", x.second.name);
				for(const Instance &xi : x.second.comps)
					ts.append(xi.type);
				ej.set("types", ts);
				if(x.second.has_pos){
					double w[3];
					Turn wq;
					world_of(x.second, w, &wq);
					json::Value pj = json::array();
					for(int k = 0; k < 3; k++)
						pj.append(w[k]);
					ej.set("pos", pj);
					ej.set("yaw", wq.yaw());
				}
				lua_lit(ej, o);
				o += ',';
			}
			o += "}";
		}
		// The player who set it off (their entity, their name), and their
		// inventory's provider: the replacing instance, or their entity's
		// own kit/inventory (itself, or its type, id, params and state)
		const uint64_t pid = player_id(r.by);
		json::Value names = json::object();
		// [KIT_GUIDE_BOTS] a bot's ("bot:<id>"); [KIT_GUIDE_BOTS_2] the
		// player of its runs, its own inventory
		const Entity *run_bot = bot_of(r.by);
		if(run_bot)
			names.set(r.by, bot_name(*run_bot));
		if(pid || run_bot){
			const uint64_t aid = pid ? pid : run_bot->id;
			if(pid)
				names.set(r.by, m_entities[pid].name);
			o += ",player_id="+itos(aid)+",player=";
			lua_lit(json::Value(r.by), o);
			uint64_t inv_id = 0;
			size_t inv_comp = 0;
			const Instance *pv_ = provider_for(aid, inv_id, inv_comp);
			if(app_items() && pid){
				// [KIT] stage 6a: the app's own, as Kit's counts are read
				o += ",items=";
				auto ai = m_app_items.find(m_entities[pid].name);
				lua_lit(ai == m_app_items.end() ? json::object() : ai->second, o);
			} else if(!pv_){
				o += ",items={}";
			} else if(pv_ == &in){
				o += ",inv_self=true";
			} else {
				o += ",inv={type=";
				lua_lit(json::Value(pv_->type), o);
				o += ",id="+itos(inv_id)+",params=";
				lua_lit(pv_->type == "kit/inventory" ? inv_params() :
						pv_->params, o);
				o += ",state=";
				lua_lit(pv_->state, o);
				o += "}";
			}
		} else if((r.handler == "on_leave" || r.handler == "on_away" ||
				r.handler == "on_rise") &&
				r.by.compare(0, 7, "player:") == 0){
			// [KIT_GUEST_NO_LEAVE] A guest's entity dropped: who left it, by
			// the id they had (no inventory: it went with the entity)
			// ([KIT_SMALL_PIECES] on_away's too)
			names.set(r.by, player_of(r.by));
			o += ",player_id="+r.by.substr(7)+",player=";
			lua_lit(json::Value(r.by), o);
		}
		// [KIT] stage 4d: the copies it made, every player for a type that
		// reads them, the next ids and what each copy it may make makes
		const size_t ci = &in - &e.comps[0];
		o += ",made={";
		for(auto &p : m_entities)
			if(made_head(p.second, e.id, ci))
				o += itos(p.first)+",";
		o += "}";
		if(m_types[in.type].players){
			json::Value players = json::array();
			// [KIT_CTF] its scene: a player in another is `away`
			ss_ own_scene;
			scene_of(e, &own_scene);
			for(auto &pl : m_players){
				auto it = m_entities.find(pl.second);
				if(it == m_entities.end())
					continue;
				json::Value j = json::object(), st = json::object();
				j.set("id", (int64_t)pl.second);
				j.set("name", pl.first);
				j.set("label", pl.first);
				j.set("here", it->second.has_pos);
				for(const Instance &pi : it->second.comps)
					st.set(pi.type, pi.state);
				j.set("state", st);
				// [KIT_CTF] where they are (the world's, their feet's cell's
				// middle), which way they look, alive
				if(it->second.has_pos){
					double w[3];
					world_of(it->second, w);
					json::Value pos = json::array();
					for(int k = 0; k < 3; k++)
						pos.append(w[k]);
					j.set("pos", pos);
					auto bi = m_bodies.find(peer_of_player(pl.second));
					j.set("yaw", bi != m_bodies.end() ? bi->second.look_yaw :
							it->second.yaw);
					// [KIT_MOVE_DRAW] the body's own heading: its movement state's
					// yaw (a car's nose, a bike's facing), else the entity's
					const json::Value &hy = bi != m_bodies.end() ?
							bi->second.state.get("yaw") : json::Value();
					j.set("heading", hy.is_number() && std::isfinite(hy.as_number()) ?
							hy.as_number() : it->second.yaw);
					ss_ ps;
					scene_of(it->second, &ps);
					if(!own_scene.empty() && ps != own_scene)
						j.set("away", true);
				}
				j.set("alive", player_alive(it->second));
				j.set("by", "player:"+itos(pl.second));
				// [KIT_TABLE_IN_WORLD] the seat or chair they are in; a camera
				// alone (kit/controls' body false)
				auto si = m_bodies.find(peer_of_player(pl.second));
				if(si != m_bodies.end() && si->second.seat)
					j.set("seat", (int64_t)si->second.seat);
				if(si != m_bodies.end() && si->second.camera)
					j.set("camera", true);
				// [KIT_AGENT_FEEDBACK_1117] the scene they are in (every
				// scene's players are listed: a scene's component filters)
				j.set("scene", actor_scene("player:"+itos(pl.second)));
				players.append(j);
				names.set("player:"+itos(pl.second), pl.first);
			}
			// [KIT_GUIDE_BOTS_2] the bots of the round, placed (one in a
			// round elsewhere is not here): `bot` true, `by` "bot:<id>".
			// [KIT_BOARD_START] label: its name without its id, counted from
			// 1 where its scene has more of that name
			sm_<ss_, int> many, nth;
			auto label_key = [&](const Entity &b){
				ss_ s;
				scene_of(b, &s);
				return s+"/"+bot_own_name(b);
			};
			for(auto &bp : m_entities)
				if(bp.second.has_pos && is_bot(bp.second))
					many[label_key(bp.second)]++;
			for(auto &bp : m_entities){
				const Entity &b = bp.second;
				if(!b.has_pos || !is_bot(b))
					continue;
				json::Value j = json::object(), st = json::object();
				j.set("id", (int64_t)b.id);
				j.set("name", bot_name(b));
				const ss_ lk = label_key(b);
				j.set("label", bot_own_name(b)+(many[lk] > 1 ?
						" "+itos(++nth[lk]) : ss_()));
				j.set("bot", true);
				j.set("by", "bot:"+itos(b.id));
				j.set("here", true);
				for(const Instance &pi : b.comps)
					st.set(pi.type, pi.state);
				j.set("state", st);
				double w[3];
				Turn wq;
				world_of(b, w, &wq);
				j.set("pos", point(w));
				j.set("yaw", wq.yaw());
				// ([KIT_MOVE_DRAW] a driving bot's its drive's state's)
				auto di = m_drives.find(b.id);
				const json::Value &hy = di != m_drives.end() ?
						di->second.state.get("yaw") : json::Value();
				j.set("heading", hy.is_number() && std::isfinite(hy.as_number()) ?
						hy.as_number() : wq.yaw());
				ss_ ps;
				scene_of(b, &ps);
				if(!own_scene.empty() && ps != own_scene)
					j.set("away", true);
				j.set("scene", ps);
				j.set("alive", player_alive(b));
				players.append(j);
				names.set("bot:"+itos(b.id), bot_name(b));
			}
			o += ",players=";
			lua_lit(players, o);
		}
		// [KIT_ZONE_SHAPES] c:params_of: {type = params} of its entity's
		// components, as each one's c.params; read at use, so always current
		if(m_types[in.type].params_of){
			o += ",siblings={";
			for(const Instance &si : e.comps){
				o += "[";
				lua_lit(json::Value(si.type), o);
				o += "]=";
				lua_lit(si.type == "kit/inventory" ? inv_params() : si.params, o);
				o += ",";
			}
			o += "}";
		}
		// [KIT_PIECES] c.board
		if(m_types[in.type].board)
			board_lit(e, in, o);
		// [KIT_TABLE] its entity's children, in id order, each {id, types =
		// {[type] = true}}
		if(m_types[in.type].reads_children){
			o += ",children={";
			for(auto &p : m_entities){
				if(p.second.parent != e.id || p.first == e.id)
					continue;
				o += "{id="+itos(p.first)+",types={";
				for(const Instance &ci : p.second.comps){
					o += '[';
					lua_lit(json::Value(ci.type), o);
					o += "]=true,";
				}
				o += "}},";
			}
			o += "}";
		}
		// [CRAG_BEST_RESET] {input = {id...}}
		if(m_types[in.type].linked_in){
			o += ",linked_in={";
			for(auto &p : linked_in(e.id)){
				o += "[";
				lua_lit(json::Value(p.first), o);
				o += "]={";
				for(uint64_t id : p.second)
					o += itos(id)+",";
				o += "},";
			}
			o += "}";
		}
		// [KIT_CREATURES_8A] what is near (a type's `nearby`: a range or
		// "param:<name>"), and a creature's own
		{
			const Type &ty = m_types[in.type];
			const json::Value &nb = ty.decl.get("nearby");
			const json::Value &rv = nb.is_string() && nb.as_string().compare(0, 6, "param:") == 0 ?
					in.params.get(nb.as_string().substr(6)) : nb;
			if(e.has_pos && rv.is_number() && rv.as_number() > 0){
				o += ",nearby=";
				lua_lit(nearby_of(e, std::min(64.0, rv.as_number()),
						ty.decl.get("sight").is_true()), o);
			}
			if(e.has_pos && ty.decl.get("creature").is_true())
				creature_lit(e, o);
			if(e.has_pos && ty.decl.get("bot").is_true())
				bot_goal_lit(e, o);
			if(ty.decl.get("spawn_spots").is_true() && r.handler == "on_timer")
				spawn_spots_lit(e, in, ci, o);
		}
		// [KIT_CTF] its scene's regions: {id, team, rules, o, n} (the
		// enabled ones; c:region_at picks the smallest holding a cell)
		if(m_types[in.type].regions){
			ss_ scene;
			scene_of(e, &scene);
			json::Value regions = json::array();
			for(auto &p : m_entities){
				const Entity &re = p.second;
				if(!re.has_pos)
					continue;
				for(const Instance &ri : re.comps){
					const Type &rt = m_types[ri.type];
					if(rt.region.empty() || !ri.disabled.empty() ||
							ri.state.get("enabled").is_false())
						continue;
					ss_ rs;
					scene_of(re, &rs);
					if(rs != scene)
						continue;
					int n[3];
					region_extent(ri, rt, n);
					double c[3];
					Turn rq;
					box_frame(re, c, rq);
					json::Value j = json::object(), o = json::array(),
							nn = json::array();
					for(int k = 0; k < 3; k++)
						o.append(c[k]);
					// [KIT_FREE_ROTATION] turned: o its corner cell's middle,
					// q its turn
					if(!rq.none()){
						json::Value q = json::array();
						for(double v : {rq.w, rq.x, rq.y, rq.z})
							q.append(v);
						j.set("q", q);
					}
					for(int k = 0; k < 3; k++)
						nn.append(n[k]);
					j.set("id", (int64_t)re.id);
					j.set("team", (int64_t)team_over(re));
					j.set("rules", ri.state.get("rules").is_object() ?
							ri.state.get("rules") : json::object());
					j.set("o", o);
					j.set("n", nn);
					regions.append(j);
				}
			}
			o += ",regions=";
			lua_lit(regions, o);
		}
		// [KIT_RTS] (4z37zzo) its scene's units
		if(m_types[in.type].units){
			o += ",units=";
			lua_lit(units_lit(e), o);
		}
		// [KIT_MINIGAMES_1] its teams, by id: {id, params, state}
		if(m_types[in.type].teams){
			json::Value teams = json::array();
			for(uint64_t tid : teams_of(e))
				for(const Instance &ti : m_entities[tid].comps)
					if(m_types[ti.type].team){
						json::Value j = json::object();
						j.set("id", (int64_t)tid);
						j.set("params", ti.params);
						j.set("state", ti.state);
						teams.append(j);
						break;
					}
			o += ",teams=";
			lua_lit(teams, o);
			// [KIT_MAP_ROTATION] the composition's scenes
			json::Value scenes = json::array();
			for(auto &sn : m_host.scenes)
				scenes.append(sn.first);
			o += ",scenes=";
			lua_lit(scenes, o);
		}
		// [KIT_VOXEL_STATES] its voxel box's size, and with reads_voxels
		// its voxels: their names and each cell's index in them (from 1; 0:
		// not loaded)
		{
			pv::Vector3DInt32 bo;
			int bn[3];
			if(voxel_box(e, in, bo, bn)){
				o += ",box={"+itos(bn[0])+","+itos(bn[1])+","+itos(bn[2])+"}";
				if(m_types[in.type].reads_voxels){
					const sv_<ss_> cells = read_box(e, bo, bn);
					sm_<ss_, size_t> index;
					ss_ ids;
					o += ",voxels={names={";
					for(const ss_ &c : cells){
						if(c.empty()){
							ids += "0,";
							continue;
						}
						auto it = index.find(c);
						if(it == index.end()){
							it = index.insert(std::make_pair(c,
									index.size() + 1)).first;
							lua_lit(json::Value(c), o);
							o += ",";
						}
						ids += itos(it->second)+",";
					}
					o += "},ids={"+ids+"}}";
				}
			}
		}
		// [KIT_RTS] c:voxel_at, c:voxels_at, c:set_voxels_at
		if(m_types[in.type].world_voxels)
			o += ",world_voxels=true";
		// [KIT_MINIGAMES_FIX] its own name (c:name(c.id)), and whether the
		// player who set it off is elsewhere than its scene
		if(!e.name.empty())
			names.set(itos(e.id), e.name);
		if(pid){
			ss_ scene;
			scene_of(e, &scene);
			if(!peer_of(player_of(r.by), scene))
				o += ",player_away=true";
			// [KIT_SCENE_PACKAGES] the scene they are in
			o += ",player_scene=";
			lua_lit(json::Value(actor_scene(r.by)), o);
		}
		// [KIT_SCENE_PACKAGES] the listed scenes (listed = true), by the
		// scene's id: {{scene, title, author}...}
		if(m_types[in.type].listed){
			o += ",listed=";
			lua_lit(listed_scenes(&e), o);
		}
		o += ",names=";
		lua_lit(names, o);
		// [KIT_SESSIONS_1] the session it runs in (0: the default);
		// [KIT_MINIGAMES_FIX] the entity whose run started it (0: none, a
		// draft's)
		o += ",session="+itos(m_active);
		// [KIT_RECORDS] c.now: the round's clock, the shared time the
		// clients have (kit:clock), in seconds ([KIT_PAUSE_ALONE] its scene's,
		// else that of the player who set it off)
		{
			char now[32];
			ss_ at = m_pauses.empty() ? ss_() : scene_name_of(e);
			if(at.empty() && !m_pauses.empty())
				at = actor_scene(r.by);
			snprintf(now, sizeof now, ",now=%.6f", motion_t(at));
			o += now;
		}
		if(GameSession *gs = active_session())
			o += ",session_maker="+itos(gs->maker)+",session_players="+
					itos(gs->start_players);
		// [KIT_LATE_JOIN] the game sessions it made (from the default
		// round): each one's players now, those its start took and its
		// clock (s)
		if(!m_active){
			o += ",sessions={";
			for(auto &s : m_sessions){
				const GameSession &gs = *s.second;
				if(gs.draft || gs.maker != e.id || gs.maker_comp != ci)
					continue;
				size_t n = 0;
				for(auto &ps : m_peer_session)
					n += ps.second == s.first;
				o += "["+itos(s.first)+"]={players="+itos(n)+",taken="+
						itos(gs.start_players)+",clock="+itos((interface::os::
						game_us() - gs.ctx.clock_base) / 1000000)+"},";
			}
			o += "}";
		}
		o += ",next_id="+itos(m_next_id)+",sizes={";
		for(const auto &s : copy_sizes(e, ci)){
			o += '[';
			lua_lit(json::Value(s.first), o);
			o += "]="+itos(s.second)+",";
		}
		o += "}}";
		return o;
	}

	// One run; what it spent of the meter
	int64_t Module::run(const Run &r)
	{
		m_scan_gen++; // [KIT_ENT_PERF] what it changes: the scans' lists made again
		auto it = m_entities.find(r.entity);
		if(it == m_entities.end() || r.comp >= it->second.comps.size())
			return 0;
		Entity &e = it->second;
		const ss_ type = e.comps[r.comp].type;
		// ([KIT_PLANE] stage 4: "@events", a movement's events, box.c's own)
		if(!e.comps[r.comp].disabled.empty() ||
				(!m_types[type].handlers.count(r.handler) && r.handler != "@events"))
			return 0;
		ss_ answer, error;
		bool runaway = false, in_provider = false;
		int64_t spent = 0;
		m_ret = json::null();
		const ss_ request = request_of(e, e.comps[r.comp], r);
		const uint64_t pid = player_id(r.by);
		// [KIT_GUIDE_BOTS_2] a bot's inventory and team as a player's
		const uint64_t aid = actor_id(r.by);
		uint64_t inv_id = 0;
		size_t inv_comp = 0;
		const bool called = box_call(request, answer, error, &runaway, &spent,
				&in_provider);
		{
			// Its cost ([KIT] stage 4l), to the instance that ran
			auto ci = m_entities.find(r.entity);
			if(ci != m_entities.end() && r.comp < ci->second.comps.size())
				ci->second.comps[r.comp].spent += spent;
		}
		if(!called){
			Instance *pv_ = provider_for(aid, inv_id, inv_comp);
			Instance *rules = type == BOARD_TYPE ? rules_of(e) : nullptr;
			if(runaway && in_provider && rules){
				// [KIT_PIECES] the game's rules ran past it as the board asked
				rules->disabled = "ran past its budget as the board asked it "
						"(spots_for, may_move)";
				m_runtime_dirty = true;
				log_w(MODULE, "Entity %s's %s disabled: %s", cs(itos(r.entity)),
						cs(rules->type), cs(rules->disabled));
				add_log(r.entity, "disabled: "+rules->type+": "+rules->disabled);
			} else if(runaway && in_provider && pv_){
				// The inventory's provider ran past it: it is disabled, not
				// the caller; a replacing one's players have their own
				// inventories from then on
				pv_->disabled = "its inventory ran past its budget in entity "+
						itos(r.entity)+"'s "+r.handler;
				m_runtime_dirty = true;
				log_w(MODULE, "Entity %s's %s disabled: %s; the players' "
						"inventory is %s now", cs(itos(inv_id)), cs(pv_->type),
						cs(pv_->disabled), inv_id == aid ? "none" :
						"their entities' own");
				add_log(inv_id, "disabled: "+pv_->disabled);
			} else if(runaway){
				Instance &in = m_entities[r.entity].comps[r.comp];
				in.disabled = r.handler+" ran past its budget";
				m_runtime_dirty = true;
				log_w(MODULE, "Entity %s's %s disabled: %s", cs(itos(r.entity)),
						cs(type), cs(in.disabled));
				add_log(r.entity, "disabled: "+in.disabled);
			} else {
				log_w(MODULE, "Entity %s's %s, %s: %s", cs(itos(r.entity)),
						cs(type), cs(r.handler), cs(error));
				add_log(r.entity, r.handler+": "+error);
			}
			// [KIT_PIECES] the rules failed as the board asked them: its player
			// told that the move is off
			if(type == BOARD_TYPE && r.handler == "on_report" && !r.of_report){
				Run f;
				f.entity = r.entity;
				f.comp = r.comp;
				f.handler = "on_report";
				f.by = r.by;
				f.args.append(r.by);
				json::Value v = json::object();
				v.set("failed", true);
				f.args.append(v);
				queue_run(f);
			}
			// [KIT_PLAYTEST_REC] to the round's recordings
			if(!m_recs.empty())
				rec_error(0, runaway ? "budget" : "type", r.entity, type,
						r.handler, runaway ? "ran past its budget" : error);
			return spent;
		}
		const json::Value fx = json::load_string(answer.c_str());
		if(fx.get("ret").is_array())
			m_ret = fx.get("ret");
		// [KIT_TOOLS_1] modify_hit's hit as it goes on
		if(fx.get("hit").is_object())
			m_hit_ret = fx.get("hit");
		Instance &in = e.comps[r.comp];
		const Type &t = m_types[type];
		const json::Value &lines = fx.get("log");
		for(unsigned i = 0; i < lines.size(); i++)
			if(lines.at(i).is_string())
				add_log(e.id, lines.at(i).as_string());
		const json::Value &sets = fx.get("set");
		for(unsigned i = 0; i < sets.size(); i++){
			const json::Value &kv = sets.at(i);
			if(!kv.at(0u).is_string())
				continue;
			const ss_ k = kv.at(0u).as_string();
			in.state.set(k, kv.at(1u));
			m_runtime_dirty = true;
			if(t.shared.count(k))
				replicate_state(e, r.comp, k);
			if(type == CHECKPOINT_TYPE && k == "last")
				share_checkpoints(e, in.state.get("last"));
			if(t.team && k == "members")
				m_fog_due.insert(m_active); // [KIT_RTS] after the queue
		}
		// [KIT_PIECES] a game's type's acts on the board: its state, and its
		// outputs to its links (an "@events" run of the board's; the game's
		// types do not hear their own)
		const json::Value &bfx = fx.get("board");
		Instance *board = bfx.is_object() ? board_of(e) : nullptr;
		if(board){
			const size_t bc = board - &e.comps[0];
			const json::Value &bs = bfx.get("set");
			for(const char *k : {"pieces", "faces", "mine", "stock", "marks", "labels",
					"hidden", "view", "own_laid", "laid"}){
				if(bs.get(k).is_undefined())
					continue;
				board->state.set(k, bs.get(k));
				m_runtime_dirty = true;
				if(m_types[BOARD_TYPE].shared.count(k))
					replicate_state(e, bc, k);
			}
			if(bfx.get("acts").size()){
				Run a;
				a.entity = e.id;
				a.comp = bc;
				a.handler = "@events";
				a.args.append(bfx.get("acts"));
				a.by = r.by;
				a.hops = r.hops;
				queue_run(a);
			}
		}
		// [KIT_TEAM_JOIN_LEAVES_OTHERS] A team joined: the player out of the
		// scene's other teams (respawn_at takes the last one they are in)
		if(t.team && aid && r.handler == "on_input" &&
				jstr_at(r.args, 0) == "join" && in_team(aid, e.id))
			leave_teams(aid, e);
		const json::Value &emits = fx.get("emit");
		json::Value tried_out = json::array();
		for(unsigned i = 0; i < emits.size(); i++){
			const ss_ output = emits.at(i).at(0u).is_string() ?
					emits.at(i).at(0u).as_string() : ss_();
			if(!t.outputs.count(output)){
				log_w(MODULE, "Entity %s's %s emits %s, which it does not "
						"declare", cs(itos(e.id)), cs(type), cs(output));
				add_log(e.id, "emits "+output+", which it does not declare");
				continue;
			}
			// [KIT] stage 4d: the value as the output declares it
			const ss_ &ot = t.out_types.at(output);
			json::Value value = emits.at(i).at(1u);
			if(!signal_ok(ot, value)){
				log_w(MODULE, "Entity %s's %s emits %s %s, which is no %s: "
						"not sent", cs(itos(e.id)), cs(type), cs(output),
						cs(value.stringify().substr(0, 64)), cs(ot));
				add_log(e.id, "emits "+output+" "+value.stringify().substr(0,
						64)+", which is no "+ot+": not sent");
				continue;
			}
			if(ot == "none")
				value = json::null();
			// [KIT_GUIDE_BOTS_2] c:emit(output, value, by): as by a player or
			// bot it reaches (a flag's taker)
			ss_ eby = r.by;
			const json::Value &ev3 = emits.at(i).at(2u);
			if(ev3.is_string() && actor_id(ev3.as_string()) &&
					reach(e, r.comp, r.by).count(actor_id(ev3.as_string())))
				eby = ev3.as_string();
			// [KIT_TABLE] "app": by no player (everyone's camera)
			else if(ev3.is_string() && ev3.as_string() == "app")
				eby = "app";
			if(!m_watches.empty())
				watch_fired(e.id, r.comp, output, value);
			if(m_cam.rec && m_active == m_cam.rec_session)
				play_fired(e, output, value, eby);
			if(m_test.on && m_active == m_test.session)
				playtest_fired(e, in, output, value, eby);
			if(!m_recs.empty())
				rec_emit(eby, e, output, value); // [KIT_PLAYTEST_REC]
			if(r.tried){
				json::Value o = json::array();
				o.append(output);
				o.append(value);
				tried_out.append(o);
			}
			for(const Link &l : in.links){
				if(l.output != output)
					continue;
				if(r.hops + 1 > MAX_HOPS){
					log_w(MODULE, "A signal loop cut: entity %s's %s -> entity "
							"%s's %s, past %i links", cs(itos(e.id)), cs(output),
							cs(itos(l.to)), cs(l.input), MAX_HOPS);
					add_log(e.id, "a signal loop cut at "+output+" -> "+
							itos(l.to)+"."+l.input);
					continue;
				}
				// [KIT_SCENE_PACKAGES] one by name: that entity in the scene
				// of the player who set it off, else dropped
				uint64_t to = l.to;
				if(!l.name.empty()){
					ss_ why;
					to = named_in_scene(l.name, eby, why);
					if(!to){
						log_w(MODULE, "Entity %s's %s -> \"%s\".%s dropped: %s",
								cs(itos(e.id)), cs(output), cs(l.name), cs(l.input),
								cs(why));
						add_log(e.id, output+" -> \""+l.name+"\"."+l.input+
								" dropped: "+why);
						continue;
					}
				}
				if(l.visible){
					ss_ scene;
					scene_of(e, &scene);
					auto pf = m_play_flows.find(scene);
					if(pf == m_play_flows.end())
						pf = m_play_flows.emplace(scene, json::array()).first;
					if(pf->second.size() < MAX_FLOWS){
						json::Value f = json::array();
						f.append((int64_t)e.id);
						f.append(output);
						f.append((int64_t)to);
						f.append(l.input);
						pf->second.append(f);
					}
				}
				const uint64_t from = e.id;
				const ss_ input = l.input;
				deliver(to, input, value, eby, r.hops + 1, from, output);
				// [KIT_SYMMETRY] from outside its group, to each copy too
				// (simplified: a scan of the entities each such signal)
				const uint64_t sid = sym_source(to);
				if(sid && sym_source(from) != sid && copy_by(from) != sid){
					sv_<uint64_t> copies;
					for(auto &x : m_entities)
						if(copy_by(x.second) == sid && (uint64_t)json::jint(
								x.second.built, "source", 0) == to)
							copies.push_back(x.first);
					for(uint64_t c : copies)
						deliver(c, input, value, eby, r.hops + 1, from, output);
				}
			}
		}
		// [KIT_TRY_INPUTS] The Try's answer: what it emitted, nothing too
		if(r.tried){
			json::Value a = json::object();
			a.set("id", (int64_t)r.entity);
			a.set("input", r.args.at(0u));
			a.set("emitted", tried_out);
			log_i(MODULE, "A try of entity %s's %s emitted %s", cs(itos(r.entity)),
					cs(r.args.at(0u).stringify()), cs(tried_out.stringify().
					substr(0, 200)));
			network::send(m_server, r.tried - 1, "kit:tried", a.stringify());
		}
		// The provider's state, changed by the inventory calls of this run
		Instance *pv_ = provider_for(aid, inv_id, inv_comp);
		const json::Value &inv_set = fx.get("inv_set");
		if(pv_ && pv_ != &in && inv_set.size()){
			Entity &pe = m_entities[inv_id];
			for(unsigned i = 0; i < inv_set.size(); i++){
				const json::Value &kv = inv_set.at(i);
				if(!kv.at(0u).is_string())
					continue;
				const ss_ k = kv.at(0u).as_string();
				pv_->state.set(k, kv.at(1u));
				m_runtime_dirty = true;
				if(m_types[pv_->type].shared.count(k))
					replicate_state(pe, inv_comp, k);
			}
		}
		const json::Value &voxel = fx.get("voxel");
		if(voxel.is_string() && !voxel.as_string().empty()){
			// The cells it owns, or a grants type's or a region's box
			// ([KIT_TRIGGER_DIG]: kit/region's dig_out), MAX_SET_CELLS at most
			sv_<pv::Vector3DInt32> cells = owned_cells(e);
			if(!t.owns_voxel && (!t.grants.empty() || !t.region.empty()) &&
					e.has_pos){
				int n[3];
				if(!t.region.empty())
					region_extent(in, t, n);
				else
					extent(in.params.get(t.grants), n);
				const pv::Vector3DInt32 o = voxel_p(e);
				double bo[3];
				Turn bq;
				box_frame(e, bo, bq);
				if(n[0] * n[1] * n[2] > MAX_SET_CELLS){
					log_w(MODULE, "Entity %s's %s sets %i cells, past %i",
							cs(itos(e.id)), cs(type), n[0] * n[1] * n[2],
							MAX_SET_CELLS);
				} else if(!t.region.empty() && !bq.none()){
					// [KIT_FREE_ROTATION] the world's cells with their middles in it
					double lo[3], hi[3];
					for(int k = 0; k < 3; k++)
						lo[k] = bo[k], hi[k] = bo[k];
					for(int c = 0; c < 8; c++){
						double v[3];
						for(int k = 0; k < 3; k++)
							v[k] = c >> k & 1 ? n[k] - 0.5 : -0.5;
						bq.apply(v);
						for(int k = 0; k < 3; k++){
							lo[k] = std::min(lo[k], bo[k] + v[k]);
							hi[k] = std::max(hi[k], bo[k] + v[k]);
						}
					}
					for(int x = std::floor(lo[0]); x <= std::ceil(hi[0]); x++)
						for(int y = std::floor(lo[1]); y <= std::ceil(hi[1]); y++)
							for(int z = std::floor(lo[2]); z <= std::ceil(hi[2]); z++){
								const double p[3] = {(double)x, (double)y, (double)z};
								if(box_holds(bo, bq, n, p))
									cells.push_back(pv::Vector3DInt32(x, y, z));
							}
				} else {
					for(int x = 0; x < n[0]; x++)
						for(int y = 0; y < n[1]; y++)
							for(int z = 0; z < n[2]; z++)
								cells.push_back(o + pv::Vector3DInt32(x, y, z));
				}
			}
			if(cells.empty()){
				log_w(MODULE, "Entity %s's %s sets a voxel it does not own",
						cs(itos(e.id)), cs(type));
			} else {
				for(const pv::Vector3DInt32 &p : cells){
					Write w;
					w.scene = scene_of(e);
					w.p = p;
					w.voxel = voxel.as_string();
					w.by = r.by;
					// A game change, or a build of the player who set it
					// off (the type's builds)
					w.origin = t.builds && pid ? 'b' : 'g';
					if(!set_voxel(w))
						m_pending_voxels.push_back(w);
				}
			}
		}
		// [KIT_SOUNDS] c:sound(name, {everywhere, to}): at the entity (none
		// placed, or everywhere: not positional), heard in its scene (one
		// with no scene: in every one)
		const json::Value &sounds = fx.get("sounds");
		for(unsigned i = 0; i < sounds.size(); i++){
			ss_ scene;
			const bool in_scene = scene_of(e, &scene) != nullptr ||
					!scene.empty();
			double w[3];
			const bool at = e.has_pos && !sounds.at(i).at(1u).is_true();
			if(at)
				world_of(e, w);
			// ([KIT_RTS] a positional one not to whom the fog keeps it from)
			// ([KIT_SOUND_TO] to: that player's client alone; a bot, "": none)
			const uint64_t tp = player_id(jstr_at(sounds.at(i), 2));
			const size_t only = tp ? peer_of_player(tp) : 0;
			if(sounds.at(i).at(2u).is_string() && !only)
				continue;
			play_sound(jstr_at(sounds.at(i), 0), in_scene ? &scene : nullptr,
					at ? w : nullptr, "entity "+itos(e.id)+"'s "+type, 0, e.id,
					only);
		}
		const json::Value &vibrate = fx.get("vibrate");
		for(unsigned i = 0; i < vibrate.size(); i++)
			vibrate_player(jstr_at(vibrate.at(i), 0), vibrate.at(i).at(1u),
					"entity "+itos(e.id)+"'s "+type);
		// [KIT_PARTICLES] c:effect, c:event
		const json::Value &effects = fx.get("effects");
		for(unsigned i = 0; i < effects.size(); i++)
			effect_fx(e, type, effects.at(i));
		const json::Value &events = fx.get("events");
		for(unsigned i = 0; i < events.size(); i++)
			event_fx(e, type, events.at(i), r.by);
		const json::Value &vx = fx.get("voxels");
		if(vx.is_array() && vx.size())
			set_voxels(e, in, vx, r.by, t.builds && pid ? 'b' : 'g');
		// [KIT_RTS] c:set_voxels_at
		const json::Value &vw = fx.get("voxels_at");
		if(vw.is_array() && vw.size() && t.world_voxels)
			set_voxels(e, in, vw, r.by, t.builds && pid ? 'b' : 'g', true);
		// c:after(seconds, name, {player = id}): {{name, seconds, player}}
		const json::Value &after = fx.get("after");
		for(unsigned i = 0; i < after.size(); i++){
			const json::Value &a = after.at(i);
			const ss_ name = a.at(0).is_string() ? a.at(0).as_string() : "";
			const double s = a.at(1).is_number() ? a.at(1).as_number() : -1;
			ss_ player;
			const json::Value &pl = a.at(2);
			if(pl.is_number() && pl.as_number() > 0)
				player = "player:" + itos((int64_t)pl.as_number());
			else if(pl.is_string())
				player = pl.as_string();
			if(!player.empty() && !player_id(player)){
				log_w(MODULE, "Entity %s's %s: after: %s is no player",
						cs(itos(e.id)), cs(type), cs(player));
				continue;
			}
			// The running timer set again: from its due time, so a chain
			// keeps its period (a tick late at most, not a tick each)
			const bool own = r.timer_due && r.handler == "on_timer" &&
					jstr_at(r.args, 0) == name && jstr_at(r.args, 1) == player;
			set_timer(e, in, name, player, s, r.by, own ? r.timer_due : 0);
		}
		const ss_ who = player_of(r.by);
		// [KIT_BODY_VARS] c:body_var (before a teleport: its put has them)
		const json::Value &bvars = fx.get("body_var");
		for(unsigned i = 0; i < bvars.size(); i++)
			body_var_fx(e, r.comp, r.by, bvars.at(i));
		const json::Value &tp = fx.get("teleport");
		if(tp.is_array()){
			// [KIT_GUIDE_BOTS_2] a bot's run: the bot
			if(const Entity *tb = bot_of(r.by))
				bot_teleport(e, type, *tb, tp, fx.get("teleport_yaw"),
						fx.get("teleport_entity"));
			else
				teleport(e, type, who, tp, fx.get("teleport_yaw"),
						fx.get("teleport_scene"), fx.get("teleport_entity"));
		}
		// [KIT_CTF] c:move (its own entity), c:speed (players it reaches)
		const json::Value &mv = fx.get("move");
		if(mv.is_array())
			move_fx(e, r.comp, mv, r.by);
		const json::Value &speeds = fx.get("speed");
		for(unsigned i = 0; i < speeds.size(); i++)
			speed_fx(e, r.comp, r.by, speeds.at(i));
		const json::Value &set_params = fx.get("set_param");
		for(unsigned i = 0; i < set_params.size(); i++)
			set_param_fx(e, r.comp, r.by, set_params.at(i));
		// [KIT_CREATURES_8A] c:propose_move
		const json::Value &pm = fx.get("propose");
		if(pm.is_object() || pm.is_false())
			propose_fx(e, type, pm);
		// [KIT_ENT_PERF] c:fire
		const json::Value &fires = fx.get("fire");
		for(unsigned i = 0; i < fires.size(); i++)
			fire_fx(e, type, r.by, fires.at(i));
		// [KIT_RTS] (4z37zzo) c:order (a reads_units type's)
		const json::Value &orders = fx.get("order");
		for(unsigned i = 0; i < orders.size() && m_types[type].units; i++)
			order_fx(e, r.by, orders.at(i));
		// [KIT_GUIDE_BOTS] c:use (a bot's)
		if(fx.get("use").is_number() && m_types[type].decl.get("bot").is_true())
			bot_use(e.id, (uint64_t)std::max(0.0, fx.get("use").as_number()));
		// [KIT_GOAL_PRIORITIES] c:use_item (a bot's)
		if(fx.get("use_item").is_string() && m_types[type].decl.get("bot").is_true())
			bot_use_item(e.id, fx.get("use_item").as_string());
		// [KIT_GUIDE_STATIONS] c:drive, c:leave_seat (a bot's)
		if((fx.get("drive").is_array() || fx.get("drive").is_false()) &&
				m_types[type].decl.get("bot").is_true())
			bot_drive(e.id, fx.get("drive"));
		// [KIT_CARRY_ATTACH] c:attach, c:detach
		const json::Value &att = fx.get("attach");
		if(att.is_array())
			attach_fx(e, r.comp, r.by, att);
		else if(att.is_false() && m_attached.count(e.id))
			detach(e.id, "c:detach");
		const json::Value &apps = fx.get("app");
		for(unsigned i = 0; i < apps.size(); i++)
			app_call(e, type, r.by, who, apps.at(i));
		const json::Value &sessions = fx.get("sessions");
		if(sessions.size())
			session_fx(e, r.comp, r, sessions);
		const json::Value &items = fx.get("items");
		if(!who.empty() && !items.is_undefined())
			got_items(e, type, who, items);
		// [KIT_CTF] a health's c:died(by, type) on a player's entity; a
		// component's c:respawn_waiting(), c:hurt() and c:explode() (each
		// running the targets' hooks now: what the caller's run() reads
		// kept)
		const json::Value &died = fx.get("died");
		const json::Value &hurts = fx.get("hurt");
		const json::Value &blasts = fx.get("explode");
		const bool actor = e.kind == "player" || is_bot(e);
		// ([KIT_RACE_PIECES] c:respawn_waiting(player): a list of ids)
		const json::Value &rw = fx.get("respawn_waiting");
		if((died.is_array() && actor) || rw.is_true() || rw.size() ||
				hurts.size() || blasts.size()){
			const json::Value ret = m_ret, hit_ret = m_hit_ret;
			const uint64_t self = e.id;
			if(died.is_array() && actor)
				player_death(self, r.by, name_ok(jstr_at(died, 1)) ?
						jstr_at(died, 1) : ss_("normal"));
			if(rw.is_true())
				log_i(MODULE, "Entity %s's %s respawns %i waiting players",
						cs(itos(self)), cs(type), respawn_waiting());
			for(unsigned i = 0; !rw.is_true() && i < rw.size(); i++){
				const uint64_t pid = rw.at(i).is_number() ?
						(uint64_t)rw.at(i).as_number() : 0;
				log_i(MODULE, "Entity %s's %s respawns waiting player %s: %s",
						cs(itos(self)), cs(type), cs(itos(pid)),
						pid && respawn_waiting(pid) ? "back" : "not waiting");
			}
			for(unsigned i = 0; i < hurts.size() && m_entities.count(self);
					i++)
				hurt(m_entities[self], type, hurts.at(i), r.by);
			for(unsigned i = 0; i < blasts.size() && m_entities.count(self);
					i++)
				explode(m_entities[self], type, blasts.at(i), r.by);
			m_ret = ret;
			m_hit_ret = hit_ret;
		}
		// [KIT] stage 4d: entities: copies made, signals sent, removals
		// (last: the instance itself may go)
		const uint64_t self = e.id;
		const size_t comp = r.comp;
		const json::Value &spawns = fx.get("spawn");
		for(unsigned i = 0; i < spawns.size(); i++)
			spawn(self, comp, r.by, spawns.at(i));
		// [KIT_GENERATORS] (4z37f)
		const json::Value &gens = fx.get("generate");
		for(unsigned i = 0; i < gens.size() && m_entities.count(self); i++)
			live_generate(self, comp, r.by, gens.at(i));
		const json::Value &sends = fx.get("send");
		if(sends.size()){
			const std::set<uint64_t> rch = reach(m_entities[self], comp, r.by);
			for(unsigned i = 0; i < sends.size(); i++){
				const json::Value &s = sends.at(i);
				const uint64_t to = s.at(0u).is_number() ?
						(uint64_t)std::max(0.0, s.at(0u).as_number()) : 0;
				const ss_ input = jstr_at(s, 1);
				if(!rch.count(to) || r.hops + 1 > MAX_HOPS){
					add_log(self, "send "+input+" to "+itos(to)+" refused: "+
							(rch.count(to) ? "past "+itos(MAX_HOPS)+" links" :
							"not one it reaches"));
					continue;
				}
				// [KIT_LOBBY] c:send(id, input, value, by): as by a player or
				// bot it reaches (kit/lobby's screens to each player's own)
				ss_ sby = r.by;
				const json::Value &sb = s.at(3u);
				if(sb.is_string() && actor_id(sb.as_string()) &&
						rch.count(actor_id(sb.as_string())))
					sby = sb.as_string();
				else if(sb.is_string() && sb.as_string() == "app")
					sby = "app"; // [KIT_TABLE]
				// [KIT_TABLE] {kit = false}: the game's own types, not Kit's
				deliver(to, input, s.at(2u), sby, r.hops + 1, self, "send",
						s.at(4u).is_true());
			}
		}
		const json::Value &removes = fx.get("remove");
		for(unsigned i = 0; i < removes.size(); i++)
			if(removes.at(i).is_number())
				remove_entity(self, comp, r.by,
						(uint64_t)std::max(0.0, removes.at(i).as_number()));
		if(spawns.size() || removes.size()){
			own_voxels();
			pick_provider();
		}
		return spent;
	}
// vim: set noet ts=4 sw=4:
