// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// SPDX-License-Identifier: Apache-2.0 OR MIT
//
// app_lua.h's Aitta, publish, remix and world-package file work and the
// installs, vouches and playtests, included by it inside struct CApp
// ([FILE_SPLITS_1203]: moved out as they were).

	// **The publish screen's file work** ([AITTA_PUBLISH_UI]), trusted
	// only (client/core/aitta/publish.lua). aitta_dev(op, ...):
	//   "list"                  {{name, kind, path}} of <user>/dev_apps
	//   "new", name, kind       a minimal app or extension there -> its
	//                           path, or nil and why
	//   "check", json[, name]   why the manifest is refused, or ""; with
	//                           the dev package's name, its images too
	//   "engine_api"            the engine API a manifest says
	//   "engine_api_min"        the oldest this engine runs
	//   "keygen", author        <user>/aitta_keys/<author>.key made ->
	//                           the public key, or nil and why
	//   "public", author        that key's public half, or nil
	//   "files", name           what a pack of it takes, and the bytes
	//   "pack", name            packed and signed with its author's key
	//                           into <user>/aitta_releases -> the .zip's
	//                           path, or nil and why
	//   "page_read", name       [AITTA_PACKAGE_PAGE] its aitta_page/: the
	//                           description, {screenshot names} and the
	//                           directory's path
	//   "page_pack", name, text the description written there and the
	//                           page packed and signed -> the .zip's
	//                           path, or nil and why
	//   "open", path            the system's file manager there
	//   "world_new", app, save, {code paths}, {player rows}
	//                           [WORLD_PACKAGES] the save copied into a
	//                           world package in dev_apps, made or
	//                           refreshed, its per player rows
	//                           ("<store>/<key>") left out -> its name, or
	//                           nil and why
	//   "remix_new", app        [APP_REMIX] a remix of the app (a tree
	//                           app or an installed <author>.<name>@<v>)
	//                           in dev_apps -> its name, or nil and why
	//   "remix_read", name      the remix's base, settings, files and what
	//                           an install would refuse as JSON
	//                           (remix_read()), or nil and why
	//   "check", json, name     of a remix: its values and files against
	//                           its base too
	static bool plain_aitta_name(const ss_ &s)
	{
		if(s.empty() || s.size() > 40)
			return false;
		for(char c : s)
			if(!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_'))
				return false;
		return true;
	}
	static void write_text(const ss_ &path, const ss_ &text)
	{
		std::ofstream f(path, std::ios::binary);
		f<<text;
		if(!f.good())
			throw Exception("cannot write "+path);
	}
	static ss_ read_text(const ss_ &path)
	{
		std::ifstream f(path, std::ios::binary);
		std::ostringstream os;
		os<<f.rdbuf();
		return os.str();
	}
	// The author whose key is the only one in <user>/aitta_keys, or ""
	static ss_ only_author()
	{
		sv_<ss_> keys;
		for(const auto &k : interface::fs::list_directory(
				g_client_config.get<ss_>("user_path")+"/aitta_keys"))
			if(k.name.size() > 4 && k.name.compare(k.name.size() - 4, 4,
					".key") == 0)
				keys.push_back(k.name.substr(0, k.name.size() - 4));
		return keys.size() == 1 && plain_aitta_name(keys[0]) ? keys[0] : "";
	}

	// [APP_REMIX] "Make my own version": a remix of the app id names (a
	// tree app, or an installed <author>.<name>@<version>) made in
	// dev_apps with the base's settings at their defaults and none of its
	// files replaced -> its name; throws why not
	static ss_ remix_new(const ss_ &id)
	{
		const ss_ base = app_dir(id);
		json::json_error_t err;
		const json::Value bm = json::load_file((base+"/meta.json").c_str(),
				&err);
		if(base.empty() || id.compare(0, 4, "dev:") == 0 ||
				id.compare(0, 7, "review:") == 0 ||
				!interface::fs::path_exists(base+"/main/meta.json") ||
				!bm.get("base").is_undefined() ||
				interface::aitta::kind_of(bm) != "app" ||
				!interface::aitta::check_settings_schema(
				bm.get("settings")).empty())
			throw Exception(id+" declares no settings to make a version of");
		const size_t at = id.find('@'), dot = id.find('.');
		const bool installed = at != ss_::npos;
		const ss_ stem = (installed ? id.substr(dot + 1, at - dot - 1) :
				id).substr(0, 30)+"_mine";
		ss_ name = stem;
		for(int i = 2; interface::fs::path_exists(dev_apps_path()+"/"+name);
				i++){
			if(i > 99)
				throw Exception("no free name in "+dev_apps_path());
			name = stem+"_"+itos(i);
		}
		json::Value m = json::object();
		m.set("kind", "remix");
		// [AITTA_KEY_IDENTITY] A manifest names an installed app by its
		// author, <author>.<name>: the id's <fp> is this install's
		const ss_ named = installed ? (bm.get("author").is_string() ?
				bm.get("author").as_string() : "")+id.substr(dot, at - dot) : id;
		m.set("base", named);
		if(installed)
			m.set("base_version", id.substr(at + 1));
		if(!only_author().empty())
			m.set("author", only_author());
		m.set("name", name);
		m.set("version", "1.0.0");
		m.set("engine_api", (int64_t)interface::aitta::ENGINE_API);
		m.set("description", "My own version of "+named);
		// simplified: the base's licences as a start; what the author adds
		// may need another
		for(const char *k : {"license_code", "license_media"})
			if(bm.get(k).is_string())
				m.set(k, bm.get(k));
		m.set("setting_values", json::object());
		interface::fs::create_directories(dev_apps_path()+"/"+name);
		write_text(dev_apps_path()+"/"+name+"/meta.json", m.stringify()+"\n");
		log_i(MODULE, "remix: %s made of %s", cs(name), cs(id));
		return name;
	}

	// [APP_REMIX] A remix in dev_apps as its page shows it: {base, base_dir,
	// schema (the base's settings), values (as the server reads them),
	// files: {{name, mine}} the base's files a remix may replace, mine
	// where the remix has its own, why: what an install would refuse, or
	// ""}; throws why not
	static ss_ remix_read(const ss_ &name)
	{
		const ss_ dir = dev_app_dir("dev:"+name);
		json::json_error_t err;
		const json::Value m = json::load_file((dir+"/meta.json").c_str(), &err);
		if(dir.empty() || interface::aitta::kind_of(m) != "remix")
			throw Exception(name+" is not a remix in "+dev_apps_path());
		const ss_ share = g_client_config.get<ss_>("share_path"),
				user = g_client_config.get<ss_>("user_path");
		ss_ why;
		const ss_ base = interface::aitta::find_base(m, dir, share, user, &why);
		if(base.empty())
			throw Exception(why);
		json::Value out = json::object();
		out.set("base", m.get("base"));
		out.set("base_dir", interface::fs::get_absolute_path(base));
		out.set("schema", json::load_file((base+"/meta.json").c_str(),
				&err).get("settings"));
		out.set("values", interface::aitta::app_settings(dir, share, user));
		json::Value files = json::array();
		for(const auto &f : interface::aitta::app_client_files(base)){
			if(!interface::aitta::remix_replaceable(f.first))
				continue;
			const size_t slash = f.first.find('/');
			json::Value x = json::object();
			x.set("name", f.first);
			x.set("mine", interface::fs::path_exists(dir+"/"+
					f.first.substr(0, slash)+"/client_data/"+
					f.first.substr(slash + 1)));
			files.append(x);
		}
		out.set("files", files);
		// What an install would say of it now, "" for nothing
		out.set("why", interface::aitta::remix_refusal(dir, m, base));
		return out.stringify();
	}

	// [WORLD_PACKAGES] A save's files copied into world, the code paths
	// (relative to the save) and links left out, a database by SQLite's
	// own copy (consistent while a server writes it) and its journals
	// left out. The bytes copied; throws why not.
	static int64_t copy_save_files(const ss_ &from, const ss_ &to,
			const ss_ &rel, const sv_<ss_> &code)
	{
		int64_t bytes = 0;
		interface::fs::create_directories(to);
		for(const auto &n : interface::fs::list_directory(from)){
			const ss_ r = rel+n.name, src = from+"/"+n.name, dst = to+"/"+n.name;
			if(std::find(code.begin(), code.end(), r) != code.end()){
				log_i(MODULE, "world package: %s left out: its app runs it "
						"as code", cs(r));
				continue;
			}
#ifndef _WIN32
			struct stat st;
			if(lstat(src.c_str(), &st) != 0 || S_ISLNK(st.st_mode))
				continue;
#endif
			auto ends = [&](const char *e){
				const size_t k = strlen(e);
				return n.name.size() > k &&
						n.name.compare(n.name.size() - k, k, e) == 0;
			};
			if(n.is_directory){
				bytes += copy_save_files(src, dst, r+"/", code);
			} else if(ends("-wal") || ends("-shm") || ends("-journal")){
				continue;
			} else if(ends(".sqlite")){
				sqlite3 *h = nullptr;
				sqlite3_stmt *st = nullptr;
				int rc = sqlite3_open_v2(src.c_str(), &h, SQLITE_OPEN_READONLY,
						nullptr);
				if(rc == SQLITE_OK){
					sqlite3_busy_timeout(h, 5000);
					rc = sqlite3_prepare_v2(h, "VACUUM INTO ?", -1, &st, nullptr);
				}
				if(rc == SQLITE_OK){
					sqlite3_bind_text(st, 1, dst.c_str(), -1, SQLITE_TRANSIENT);
					rc = sqlite3_step(st) == SQLITE_DONE ? SQLITE_OK : SQLITE_ERROR;
				}
				const ss_ err = rc == SQLITE_OK ? "" : sqlite3_errmsg(h);
				sqlite3_finalize(st);
				sqlite3_close(h);
				if(!err.empty())
					throw Exception("cannot copy "+r+": "+err);
				bytes += interface::fs::file_size(dst);
			} else {
				write_text(dst, read_text(src));
				bytes += interface::fs::file_size(dst);
			}
		}
		return bytes;
	}

	// The rows ("<store>/<key>") taken out of the copy of a save.sqlite,
	// and the file rewritten so that nothing of them stays in its free
	// pages; throws why not
	static void drop_save_rows(const ss_ &path, const sv_<ss_> &rows)
	{
		sqlite3 *h = nullptr;
		ss_ err;
		if(sqlite3_open_v2(path.c_str(), &h, SQLITE_OPEN_READWRITE,
				nullptr) != SQLITE_OK)
			err = sqlite3_errmsg(h);
		for(size_t i = 0; err.empty() && i < rows.size(); i++){
			const size_t slash = rows[i].find('/');
			if(slash == ss_::npos)
				continue;
			sqlite3_stmt *st = nullptr;
			if(sqlite3_prepare_v2(h, "DELETE FROM store WHERE store = ? AND "
					"key = ?", -1, &st, nullptr) == SQLITE_OK){
				sqlite3_bind_text(st, 1, rows[i].substr(0, slash).c_str(), -1,
						SQLITE_TRANSIENT);
				sqlite3_bind_text(st, 2, rows[i].substr(slash + 1).c_str(), -1,
						SQLITE_TRANSIENT);
				if(sqlite3_step(st) != SQLITE_DONE)
					err = sqlite3_errmsg(h);
			} else {
				err = sqlite3_errmsg(h);
			}
			sqlite3_finalize(st);
		}
		if(err.empty() && sqlite3_exec(h, "VACUUM", nullptr, nullptr,
				nullptr) != SQLITE_OK)
			err = sqlite3_errmsg(h);
		sqlite3_close(h);
		if(!err.empty())
			throw Exception("cannot leave the players out of "+path+": "+err);
	}

	static ss_ world_package_new(const ss_ &app, const ss_ &save,
			const sv_<ss_> &code, const sv_<ss_> &player_rows)
	{
		const size_t dot = app.find('.');
		if(!(dot == ss_::npos ? valid_app_name(app) :
				plain_aitta_name(app.substr(0, dot)) &&
				plain_aitta_name(app.substr(dot + 1))) ||
				!valid_app_name(save) || save[0] == '_')
			throw Exception("no save "+save+" of "+app);
		const ss_ user = g_client_config.get<ss_>("user_path");
		const ss_ from = user+"/apps/"+app+"/saves/"+save;
		if(!interface::fs::path_exists(from+"/save.sqlite"))
			throw Exception("no save "+save+" of "+app);
		// Its package's name from the save's: a-z, 0-9 and _
		ss_ name;
		for(char c : save)
			if(name.size() < 40)
				name += isalnum((unsigned char)c) ?
						(char)tolower((unsigned char)c) : '_';
		const ss_ dir = dev_apps_path()+"/"+name;
		// [AITTA_KEY_IDENTITY] A manifest names the app "<author>.<name>",
		// resolved on the world's Aitta at its install: an installed app's
		// "<fp>.<name>" is its manifest's author's
		ss_ named = app;
		if(dot != ss_::npos &&
				interface::aitta::fingerprint_ok(app.substr(0, dot))){
			const ss_ versions = user+"/installed/"+app.substr(0, dot)+"/"+
					app.substr(dot + 1);
			ss_ author;
			for(const auto &v : interface::fs::list_directory(versions)){
				json::json_error_t e;
				const json::Value vm = json::load_file((versions+"/"+v.name+
						"/meta.json").c_str(), &e);
				if(v.is_directory && vm.get("author").is_string())
					author = vm.get("author").as_string();
			}
			if(!plain_aitta_name(author))
				throw Exception("no installed app "+app);
			named = author+"."+app.substr(dot + 1);
		}
		json::json_error_t err;
		json::Value m = json::load_file((dir+"/meta.json").c_str(), &err);
		if(interface::fs::path_exists(dir)){
			if(interface::aitta::kind_of(m) != "world")
				throw Exception(dir+" is another package: rename the save "
						"or that folder");
			if(m.get("app").is_string() && m.get("app").as_string() != named)
				throw Exception(dir+" is a world of "+m.get("app").as_string()+
						": rename the save or that folder");
		} else {
			m = json::object();
			m.set("name", name);
			m.set("version", "1.0.0");
			m.set("description", "");
			if(!only_author().empty())
				m.set("author", only_author());
		}
		m.set("kind", "world");
		m.set("app", named);
		m.set("engine_api", (int64_t)interface::aitta::ENGINE_API);
		m.set("buildat_version", BUILDAT_VERSION);
		// The release of the app that made it, as storage pins it: "<version>
		// <sha256>" in the save's _aitta store; none for one that comes
		// with Buildat
		{
			sqlite3 *h = nullptr;
			sqlite3_stmt *st = nullptr;
			ss_ release;
			if(sqlite3_open_v2((from+"/save.sqlite").c_str(), &h,
					SQLITE_OPEN_READONLY, nullptr) == SQLITE_OK &&
					sqlite3_prepare_v2(h, "SELECT value FROM store WHERE "
					"store = '_aitta' AND key = 'release'", -1, &st,
					nullptr) == SQLITE_OK && sqlite3_step(st) == SQLITE_ROW){
				const void *v = sqlite3_column_blob(st, 0);
				release.assign(v ? (const char*)v : "",
						sqlite3_column_bytes(st, 0));
			}
			sqlite3_finalize(st);
			sqlite3_close(h);
			release = release.substr(0, release.find(' '));
			if(interface::aitta::semver_ok(release))
				m.set("app_version", release);
			else
				m.del_key("app_version");
		}
		// The save as it is now, over the copy there was
		interface::fs::remove_all(dir+"/world");
		int64_t bytes = copy_save_files(from, dir+"/world", "", code);
		// What is per player stays with the save ([WORLD_PUBLISH_PLAYERS])
		bytes -= interface::fs::file_size(dir+"/world/save.sqlite");
		drop_save_rows(dir+"/world/save.sqlite", player_rows);
		bytes += interface::fs::file_size(dir+"/world/save.sqlite");
		write_text(dir+"/meta.json", m.stringify()+"\n");
		log_i(MODULE, "world package: %s of %s copied into %s, %lld kB",
				cs(save), cs(app), cs(dir), (long long)(bytes / 1000));
		return name;
	}

	static int l_aitta_dev(lua_State *L)
	{
		const ss_ op = lua_bindings::lua_tocppstring(L, 1);
		const ss_ arg = lua_isstring(L, 2) ? lua_bindings::lua_tocppstring(L, 2) : "";
		const ss_ user = g_client_config.get<ss_>("user_path");
		const ss_ keys = user+"/aitta_keys";
		try {
			if(op == "list"){
				lua_newtable(L);
				int i = 1;
				for(const DevEntry &e : dev_entries()){
					lua_newtable(L);
					lua_pushstring(L, e.name.c_str());
					lua_setfield(L, -2, "name");
					lua_pushstring(L, e.kind.c_str());
					lua_setfield(L, -2, "kind");
					lua_pushstring(L, interface::fs::get_absolute_path(
							e.dir).c_str());
					lua_setfield(L, -2, "path");
					lua_rawseti(L, -2, i++);
				}
				return 1;
			}
			if(op == "new"){
				const ss_ kind = lua_isstring(L, 3) ?
						lua_bindings::lua_tocppstring(L, 3) : "app";
				if(!plain_aitta_name(arg) || (kind == "extension" &&
						(arg.front() == '_' || arg.back() == '_' ||
						arg.find("__") != ss_::npos)))
					throw Exception("A name must be 1 to 40 characters: a-z, 0-9 and _"+
							ss_(kind == "extension" ? ", with no \"__\" and "
							"not starting or ending with _" : ""));
				const ss_ dir = dev_apps_path()+"/"+arg;
				if(interface::fs::path_exists(dir))
					throw Exception(arg+" is there already");
				// Its saves are under its name, as a bundled app's
				if(kind == "app" && interface::fs::path_exists(
						g_client_config.get<ss_>("share_path")+"/apps/"+arg))
					throw Exception(arg+" is the name of an app that comes "
							"with buildat");
				json::Value m = json::object();
				m.set("name", arg);
				m.set("version", "0.1.0");
				m.set("engine_api", (int64_t)interface::aitta::ENGINE_API);
				m.set("kind", kind);
				// simplified: written here and not copied from a template
				// in share/, as it is three small files
				if(kind == "extension"){
					interface::fs::create_directories(dir);
					write_text(dir+"/init.lua",
							"-- "+arg+": a client extension, run in the sandbox.\n"
							"-- An app's client Lua has it by require(), under\n"
							"-- the name \"<author>__"+arg+"\".\n"
							"local M = {safe = {}}\n\n"
							"function M.safe.hello()\n"
							"\treturn \"Hello from "+arg+"\"\n"
							"end\n\n"
							"return M\n");
				} else if(kind == "app"){
					interface::fs::create_directories(dir+"/launcher");
					interface::fs::create_directories(dir+"/main/client_lua");
					write_text(dir+"/launcher/init.lua",
							"-- The tile on the launch grid\n"
							"return function(ctx) return {{id = \"play\", label = \""+
							arg+"\",\n\trun = function() ctx.launch{app = \""+arg+
							"\"} end}} end\n");
					write_text(dir+"/main/meta.json",
							"{\n\t\"engine_api\": "+
							itos(interface::aitta::ENGINE_API)+",\n"
							"\t\"disable_cpp\": true,\n"
							"\t\"client_main\": \"init.lua\",\n"
							"\t\"dependencies\": [\n"
							"\t\t{\"module\": \"network\"},\n"
							"\t\t{\"module\": \"client_lua\"},\n"
							"\t\t{\"module\": \"client_data\"}\n"
							"\t]\n}\n");
					write_text(dir+"/main/client_lua/init.lua",
							"-- "+arg+": what the player sees. doc/client_api.txt\n"
							"local log = buildat.Logger(\""+arg+"\")\n"
							"local magic = require(\"buildat/core/urho3d\")\n"
							"log:info(\""+arg+" started\")\n"
							"local t = magic.ui.root:CreateChild(\"Text\")\n"
							"t:SetStyleAuto()\n"
							"t.text = \"Hello from "+arg+"\"\n"
							"t:SetFont(magic.cache:GetResource(\"Font\", buildat.font_mono), 24)\n"
							"t:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)\n");
				} else {
					throw Exception("kind: \"app\" or \"extension\"");
				}
				write_text(dir+"/meta.json", m.stringify()+"\n");
				lua_pushstring(L, interface::fs::get_absolute_path(dir).c_str());
				return 1;
			}
			if(op == "check"){
				json::json_error_t err;
				const json::Value m = json::load_string(arg.c_str(), &err);
				ss_ why = interface::aitta::check_manifest(m);
				// [PACKAGE_MEDIA] And its images, given the package's name
				const ss_ dir = lua_isstring(L, 3) ? dev_app_dir("dev:"+
						lua_bindings::lua_tocppstring(L, 3)) : "";
				if(why.empty() && !dir.empty())
					why = interface::aitta::check_media(m, dir);
				// [APP_REMIX] A remix's values and files, against its base
				if(why.empty() && !dir.empty() &&
						interface::aitta::kind_of(m) == "remix"){
					ss_ base = interface::aitta::find_base(m, dir,
							g_client_config.get<ss_>("share_path"), user, &why);
					if(!base.empty())
						why = interface::aitta::remix_refusal(dir, m, base);
				}
				lua_pushstring(L, why.c_str());
				return 1;
			}
			if(op == "engine_api"){
				lua_pushinteger(L, interface::aitta::ENGINE_API);
				return 1;
			}
			if(op == "engine_api_min"){
				lua_pushinteger(L, interface::aitta::ENGINE_API_MIN);
				return 1;
			}
			if(op == "keygen" || op == "public"){
				if(!plain_aitta_name(arg))
					throw Exception("An author name must be 1 to 40 characters: a-z, "
							"0-9 and _");
				const ss_ path = keys+"/"+arg+".key";
				if(op == "public"){
					if(!interface::fs::path_exists(path))
						return 0;
					lua_pushstring(L, interface::aitta::public_of(
							read_text(path)).c_str());
					return 1;
				}
				if(interface::fs::path_exists(path))
					throw Exception(path+" is there already; a key is "
							"never overwritten");
				ss_ key, pub;
				interface::aitta::keygen(key, pub);
				interface::fs::create_directories(keys);
				write_text(path, key);
				lua_pushstring(L, pub.c_str());
				return 1;
			}
			if(op == "files" || op == "pack"){
				const ss_ dir = dev_app_dir("dev:"+arg);
				if(dir.empty() || !interface::fs::path_exists(dir))
					throw Exception("no "+arg+" in "+dev_apps_path());
				if(op == "files"){
					const sv_<ss_> names = interface::aitta::package_files(dir);
					lua_newtable(L);
					int i = 1;
					for(const ss_ &n : names){
						lua_pushstring(L, n.c_str());
						lua_rawseti(L, -2, i++);
					}
					lua_pushnumber(L, (lua_Number)
							interface::fs::directory_tree_size(dir));
					return 2;
				}
				json::json_error_t err;
				const json::Value m = json::load_file((dir+"/meta.json").c_str(),
						&err);
				const ss_ author = m.get("author").is_string() ?
						m.get("author").as_string() : "";
				const ss_ key = keys+"/"+author+".key";
				if(!plain_aitta_name(author) || !interface::fs::path_exists(key))
					throw Exception("no key for the author \""+author+"\" in "+
							keys);
				// [APP_REMIX] A remix as the clients that install it check it
				if(interface::aitta::kind_of(m) == "remix"){
					ss_ why;
					const ss_ base = interface::aitta::find_base(m, dir,
							g_client_config.get<ss_>("share_path"), user, &why);
					if(base.empty())
						throw Exception(why);
					why = interface::aitta::remix_refusal(dir, m, base);
					if(!why.empty())
						throw Exception(why);
				}
				lua_pushstring(L, interface::aitta::pack(dir, key,
						user+"/aitta_releases").c_str());
				return 1;
			}
			if(op == "page_read" || op == "page_pack"){
				const ss_ dir = dev_app_dir("dev:"+arg);
				if(dir.empty() || !interface::fs::path_exists(dir))
					throw Exception("no "+arg+" in "+dev_apps_path());
				const ss_ page = dir+"/aitta_page";
				if(op == "page_read"){
					lua_pushstring(L, read_text(page+"/description.txt").c_str());
					sv_<ss_> shots;
					if(interface::fs::path_exists(page))
						for(const auto &n : interface::fs::list_directory(page))
							if(!n.is_directory && n.name != "description.txt" &&
									n.name[0] != '.')
								shots.push_back(n.name);
					std::sort(shots.begin(), shots.end());
					lua_newtable(L);
					for(size_t i = 0; i < shots.size(); i++){
						lua_pushstring(L, shots[i].c_str());
						lua_rawseti(L, -2, i + 1);
					}
					lua_pushstring(L, interface::fs::get_absolute_path(page).c_str());
					return 3;
				}
				json::json_error_t err;
				const json::Value m = json::load_file((dir+"/meta.json").c_str(),
						&err);
				const ss_ author = m.get("author").is_string() ?
						m.get("author").as_string() : "";
				const ss_ name = m.get("name").is_string() ?
						m.get("name").as_string() : "";
				const ss_ key = keys+"/"+author+".key";
				if(!plain_aitta_name(author) || !plain_aitta_name(name) ||
						!interface::fs::path_exists(key))
					throw Exception("no key for the author \""+author+"\" in "+
							keys);
				interface::fs::create_directories(page);
				write_text(page+"/description.txt", lua_isstring(L, 3) ?
						lua_bindings::lua_tocppstring(L, 3) : "");
				lua_pushstring(L, interface::aitta::pack_page(page, author+"/"+
						name, key, user+"/aitta_releases").c_str());
				return 1;
			}
			if(op == "world_new"){
				const ss_ save = lua_isstring(L, 3) ?
						lua_bindings::lua_tocppstring(L, 3) : "";
				sv_<ss_> lists[2];
				for(int a = 0; a < 2; a++){
					for(int i = 1; lua_istable(L, 4 + a); i++){
						lua_rawgeti(L, 4 + a, i);
						if(!lua_isstring(L, -1)){
							lua_pop(L, 1);
							break;
						}
						lists[a].push_back(lua_bindings::lua_tocppstring(L, -1));
						lua_pop(L, 1);
					}
				}
				lua_pushstring(L, world_package_new(arg, save, lists[0],
						lists[1]).c_str());
				return 1;
			}
			if(op == "remix_new" || op == "remix_read"){
				lua_pushstring(L, (op == "remix_new" ? remix_new(arg) :
						remix_read(arg)).c_str());
				return 1;
			}
			// [ALPHA_BUILDS] Why this build does not publish to the address
			// arg, "" when it does; [ALPHA_KIT_PACKAGES_PUBLIC] the third
			// argument the release zip, whose kind decides
			if(op == "publish_refusal"){
				const ss_ zip = lua_isstring(L, 3) ?
						lua_bindings::lua_tocppstring(L, 3) : "";
				lua_pushstring(L, interface::aitta::publish_refusal(
						BUILDAT_VERSION, arg, zip.empty() ? "" :
						interface::aitta::release_kind(zip)).c_str());
				return 1;
			}
			if(op == "open"){
				if(!interface::process::open_with_system(arg))
					throw Exception("cannot open "+arg);
				lua_pushboolean(L, true);
				return 1;
			}
		} catch(std::exception &e){
			lua_pushnil(L);
			lua_pushstring(L, e.what());
			return 2;
		}
		return luaL_error(L, "aitta_dev: no op \"%s\"", op.c_str());
	}

	// aitta_install(zip, sig[, aitta[, review[, world[, info]]]]) -> the
	// directory, or nil. info: the Aitta's info answer for the .sig's
	// key, its vouch (record_vouch()). The rest:
	// and why: a release fetched from an Aitta, checked and installed under
	// <user>/installed ([AITTA_MVP]); with review, a reviewer's playtest
	// under <user>/review ([AITTA_REVIEW]). The Aitta, where given, in its
	// .aitta_from: where its tile's Report... goes ([AITTA_REPORTS]).
	// Trusted only: client/core/starport.
	// [WORLD_PACKAGES] With world = {app =, code = {paths}} (the app's
	// launcher's ctx.world_packages), a world release is put in as a new
	// save of that app (interface::aitta::install_world): the save's name.
	static int l_aitta_install(lua_State *L)
	{
		const ss_ zip = lua_bindings::lua_tocppstring(L, 1);
		const ss_ sig = lua_bindings::lua_tocppstring(L, 2);
		const ss_ from = lua_isstring(L, 3) ?
				lua_bindings::lua_tocppstring(L, 3) : "";
		const bool review = lua_toboolean(L, 4);
		const ss_ tmp = g_client_config.get<ss_>("cache_path")+"/tmp/aitta-"+
				interface::sha256::hex(interface::bignum::random_bytes(8));
		try {
			interface::fs::create_directories(
					g_client_config.get<ss_>("cache_path")+"/tmp");
			for(const auto &f : {std::make_pair(tmp+".zip", zip),
					std::make_pair(tmp+".sig", sig)}){
				std::ofstream o(f.first, std::ios::binary);
				o<<f.second;
				if(!o.good())
					throw Exception("cannot write "+f.first);
			}
			if(lua_istable(L, 5)){
				lua_getfield(L, 5, "app");
				const ss_ app = lua_isstring(L, -1) ?
						lua_bindings::lua_tocppstring(L, -1) : "";
				lua_pop(L, 1);
				const size_t dot = app.find('.');
				if(!(dot == ss_::npos ? valid_app_name(app) : plain_aitta_name(
						app.substr(0, dot)) && plain_aitta_name(app.substr(dot + 1))))
					throw Exception("no such app: "+app);
				sv_<ss_> code;
				lua_getfield(L, 5, "code");
				for(int i = 1; lua_istable(L, -1); i++){
					lua_rawgeti(L, -1, i);
					if(!lua_isstring(L, -1)){
						lua_pop(L, 1);
						break;
					}
					code.push_back(lua_bindings::lua_tocppstring(L, -1));
					lua_pop(L, 1);
				}
				lua_pop(L, 1);
				const ss_ save = interface::aitta::install_world(tmp+".zip",
						tmp+".sig", g_client_config.get<ss_>("user_path"),
						g_client_config.get<ss_>("share_path"), app, code);
				interface::fs::remove_all(tmp+".zip");
				interface::fs::remove_all(tmp+".sig");
				lua_pushstring(L, save.c_str());
				return 1;
			}
			const ss_ dir = interface::aitta::install(tmp+".zip", tmp+".sig",
					g_client_config.get<ss_>("user_path"), review,
					g_client_config.get<ss_>("share_path"), from);
			// [AITTA_KEY_IDENTITY] The Aitta's own info for the key, which
			// this client fetched from the address it installed from
			if(!from.empty() && !review && lua_isstring(L, 6))
				record_vouch(json::load_string(sig.c_str()).get("key"), from,
						lua_bindings::lua_tocppstring(L, 6), dir);
			interface::fs::remove_all(tmp+".zip");
			interface::fs::remove_all(tmp+".sig");
			lua_pushstring(L, dir.c_str());
			return 1;
		} catch(std::exception &e){
			interface::fs::remove_all(tmp+".zip");
			interface::fs::remove_all(tmp+".sig");
			lua_pushnil(L);
			lua_pushstring(L, e.what());
			return 2;
		}
	}

	// [AITTA_KEY_IDENTITY] An Aitta's info answer for a key (its GET
	// /api/v1/aitta/info?key=, this client's own to that address), kept as
	// the installed key's vouch where it binds the key to the author of
	// dir's manifest. Whether it does.
	static bool record_vouch(const json::Value &key, const ss_ &aitta,
			const ss_ &body, const ss_ &dir)
	{
		json::json_error_t err;
		const json::Value m = json::load_file((dir+"/meta.json").c_str(), &err);
		const ss_ fp = key.is_string() ?
				interface::aitta::fingerprint(key.as_string()) : "";
		const ss_ author = m.get("author").is_string() ?
				m.get("author").as_string() : "";
		const ss_ why = interface::aitta::vouch_answer(body, author);
		if(fp.empty() || !why.empty()){
			log_i(MODULE, "aitta: %s unverified by %s: %s", cs(fp), cs(aitta),
					cs(fp.empty() ? ss_("no key") : why));
			return false;
		}
		interface::aitta::record_vouch(g_client_config.get<ss_>("user_path"),
				fp, aitta, author);
		log_i(MODULE, "aitta: %s is %s's on %s", cs(fp), cs(author), cs(aitta));
		return true;
	}

	// aitta_vouch(fp, aitta, body) -> true or false: an installed key
	// unverified checked again ([AITTA_KEY_IDENTITY]), the body the
	// Aitta's info answer for it. Trusted only: client/core/aitta.
	static int l_aitta_vouch(lua_State *L)
	{
		const ss_ fp = lua_bindings::lua_tocppstring(L, 1);
		const ss_ user = g_client_config.get<ss_>("user_path");
		if(!interface::aitta::fingerprint_ok(fp)){
			lua_pushboolean(L, false);
			return 1;
		}
		ss_ key;
		{
			std::ifstream f(user+"/installed/"+fp+"/.key", std::ios::binary);
			std::getline(f, key);
		}
		ss_ dir;
		for(const auto &n : interface::fs::list_directory(user+"/installed/"+fp))
			for(const auto &v : interface::fs::list_directory(
					user+"/installed/"+fp+"/"+n.name))
				if(n.is_directory && v.is_directory && dir.empty())
					dir = user+"/installed/"+fp+"/"+n.name+"/"+v.name;
		// The Aitta it came from only: its vouch is that Aitta's
		ss_ from;
		{
			std::ifstream f(dir+"/.aitta_from", std::ios::binary);
			std::getline(f, from);
		}
		lua_pushboolean(L, !dir.empty() && !from.empty() &&
				from == lua_bindings::lua_tocppstring(L, 2) &&
				record_vouch(json::Value(key),
				lua_bindings::lua_tocppstring(L, 2),
				lua_bindings::lua_tocppstring(L, 3), dir));
		return 1;
	}

	// aitta_fingerprint(key) -> the key's fingerprint, "" for no key
	// ([AITTA_KEY_IDENTITY]: a package is <fp>/<name>)
	static int l_aitta_fingerprint(lua_State *L)
	{
		const ss_ fp = interface::aitta::fingerprint(
				lua_bindings::lua_tocppstring(L, 1));
		lua_pushlstring(L, fp.c_str(), fp.size());
		return 1;
	}

	// remove_review(id) -> true, or nil and why: a playtest's tile gone
	// ([AITTA_REVIEW]), its directory with it. simplified: its saves stay
	// under <user>/apps/review.<author>__<name>, for a playtest again.
	// Trusted only: the grid.
	static int l_remove_review(lua_State *L)
	{
		const ss_ dir = review_app_dir(lua_bindings::lua_tocppstring(L, 1));
		if(dir.empty() || !interface::fs::path_exists(dir)){
			lua_pushnil(L);
			lua_pushstring(L, "no such playtest");
			return 2;
		}
		interface::fs::remove_all(dir);
		lua_pushboolean(L, true);
		return 1;
	}
