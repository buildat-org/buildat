// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's agents: checkpoints, diff, playtests, music, visuals and the
// guide.
// Included by kit_agents.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// ---- Checkpoints: named snapshots of the game's start (the main
	// round's, what Stop shows), the row "checkpoint:<name>" in the game's
	// own store (from a draft too): {"by", "time" (Unix seconds), "authored"
	// (the save's row of that name, load_composition()'s form), "start" (the
	// row "start": each instance's start state), "edits" (an export's
	// edits.bin, kit_world_edits zlib'd, in base64; "": none), "own"
	// ([KIT_CHECKPOINT_WHOLE] own_rows(): the game's types, items, sounds,
	// voxel types, prefabs and recipe textures, {key: the row's text}; none
	// in one made before)}, at most checkpoint_caps() of them. The uploaded
	// textures are not in it: the save has each by its bytes' hash, once,
	// and never deletes one. A restore (checkpoint_restore()) writes the
	// start, in the main round and Stopped only; from a draft it is refused:
	// the draft is a copy and stays as it is (one rule: a checkpoint holds
	// the start, a restore writes it).
	void Module::checkpoint_caps(size_t &count, size_t &bytes)
	{
		count = 16;
		bytes = 32 << 20;
		const char *e = getenv("BUILDAT_CHECKPOINT_CAPS");
		long c = 0, b = 0;
		if(e && sscanf(e, "%ld %ld", &c, &b) == 2 && c > 0 && b > 0){
			count = (size_t)c;
			bytes = (size_t)b;
		}
	}

	// Name -> its row's bytes
	std::map<ss_, size_t> Module::checkpoints()
	{
		std::map<ss_, size_t> r;
		for(const ss_ &k : m_kit_store->list("checkpoint:")){
			ss_ v;
			if(m_kit_store->get(k, v))
				r[k.substr(11)] = v.size();
		}
		return r;
	}

	// The start as a checkpoint's row. At the top
	ss_ Module::checkpoint_row(const ss_ &by, size_t &ents, size_t &cells)
	{
		json::Value r = json::object();
		r.set("by", by);
		r.set("time", (int64_t)time(nullptr));
		const json::Value au = authored_json();
		ents = au.get("entities").size();
		r.set("authored", au);
		r.set("start", m_start);
		json::Value scenes = json::object();
		size_t samples = 0;
		cells = 0;
		for(auto &wp : m_worlds){
			json::Value o;
			if(world_edits(wp.second, o, cells, samples))
				scenes.set(wp.second.name, o);
		}
		sv_<std::pair<ss_, ss_>> files;
		edits_file(files, scenes);
		r.set("edits", files.empty() ? ss_() : base64(files[0].second));
		json::Value own = json::object();
		for(const auto &o : own_rows())
			own.set(o.first, o.second);
		r.set("own", own);
		return r.stringify();
	}

	Module::OwnDiff Module::own_diff(const json::Value &c)
	{
		OwnDiff d;
		const json::Value &was = c.get("own");
		const std::map<ss_, ss_> now = own_rows();
		// (who put a type is no difference)
		auto same = [](const ss_ &key, const ss_ &a, const ss_ &b){
			if(a == b || key.compare(0, 5, "type:") != 0)
				return a == b;
			const json::Value x = json::load_string(a.c_str()),
					y = json::load_string(b.c_str());
			return jstr(x, "source") == jstr(y, "source") &&
					jstr(x, "client") == jstr(y, "client");
		};
		for(auto &n : now)
			if(!was.get(n.first).is_string())
				d.added.push_back(n.first);
		for(const auto &kind : OWN_KINDS){
			const ss_ pre = ss_(kind.first)+":";
			for(json::Iterator it(was); was.is_object() && it; ++it){
				const ss_ k = it.key();
				if(k.compare(0, pre.size(), pre) != 0 || !(*it).is_string())
					continue;
				auto n = now.find(k);
				if(n == now.end())
					d.gone.push_back(k);
				else if(!same(k, (*it).as_string(), n->second))
					d.changed.push_back(k);
			}
		}
		return d;
	}

	// "types local/a, local/b; prefabs x/y", 12 names a kind at most
	ss_ Module::own_text(const sv_<ss_> &keys)
	{
		ss_ s;
		for(const auto &kind : OWN_KINDS){
			const ss_ pre = ss_(kind.first)+":";
			size_t n = 0;
			for(const ss_ &k : keys){
				if(k.compare(0, pre.size(), pre) != 0 || ++n > 12)
					continue;
				s += (n > 1 ? ", " : (s.empty() ? "" : "; ")+ss_(kind.second)+" ")+
						k.substr(pre.size());
			}
			if(n > 12)
				s += " and "+itos(n - 12)+" more";
		}
		return s;
	}

	// The start kept as checkpoint name (one so named replaced), within the
	// caps. At the top
	bool Module::checkpoint_put(const ss_ &name, const ss_ &by, ss_ &why, size_t &bytes,
			size_t &ents, size_t &cells)
	{
		size_t max_n = 0, max_b = 0;
		checkpoint_caps(max_n, max_b);
		const ss_ row = checkpoint_row(by, ents, cells);
		const std::map<ss_, size_t> have = checkpoints();
		size_t total = 0;
		for(auto &c : have)
			if(c.first != name)
				total += c.second;
		if(!have.count(name) && have.size() >= max_n){
			why = itos(max_n)+" checkpoints a game at most: delete one first";
			return false;
		}
		if(total + row.size() > max_b){
			why = "it would be "+itos(row.size())+" bytes, the others "+
					itos(total)+", and a game's checkpoints "+itos(max_b)+
					" bytes at most: delete one first";
			return false;
		}
		m_kit_store->set("checkpoint:"+name, row);
		bytes = row.size();
		log_i(MODULE, "%s keeps checkpoint \"%s\": %zu entities, %zu cells, "
				"%zu bytes", cs(by), cs(name), ents, cells, bytes);
		return true;
	}

	// A checkpoint's edits.bin (undefined: none); false: not readable
	bool Module::checkpoint_edits(const json::Value &c, json::Value &edits,
			ss_ &why)
	{
		const ss_ b64 = jstr(c, "edits");
		if(b64.empty())
			return true;
		ss_ z;
		if(!unbase64(b64, z)){
			why = "its voxels are not base64";
			return false;
		}
		try {
			std::istringstream is(z, std::ios::binary);
			std::ostringstream os(std::ios::binary);
			interface::decompress_zlib(is, os, 64 << 20);
			edits = json::load_string(os.str().c_str());
		} catch(std::exception &e){
			why = "its voxels: "+ss_(e.what());
			return false;
		}
		if(jstr(edits, "format") != "kit_world_edits"){
			why = "its voxels are not kit_world_edits";
			return false;
		}
		why = edits_refusal(edits);
		return why.empty();
	}

	json::Value Module::checkpoint_list()
	{
		size_t max_n = 0, max_b = 0, total = 0;
		checkpoint_caps(max_n, max_b);
		json::Value o = json::object(), l = json::array();
		for(auto &c : checkpoints()){
			ss_ row;
			m_kit_store->get("checkpoint:"+c.first, row);
			const json::Value r = json::load_string(row.c_str());
			json::Value e = json::object();
			e.set("name", c.first);
			e.set("by", jstr(r, "by"));
			char t[32] = "";
			const struct tm tmv = interface::os::utc_tm(json::jint(r, "time", 0));
			strftime(t, sizeof t, "%Y-%m-%dT%H:%M:%SZ", &tmv);
			e.set("time", ss_(t));
			e.set("bytes", (int64_t)c.second);
			e.set("entities", (int64_t)r.get("authored").get("entities").size());
			json::Value edits;
			ss_ why;
			int64_t cells = 0;
			if(checkpoint_edits(r, edits, why))
				for(json::Iterator it(edits.get("scenes"));
						edits.get("scenes").is_object() && it; ++it)
					cells += (*it).get("cells").size() / 5;
			e.set("cells", cells);
			const json::Value &own = r.get("own");
			std::map<ss_, int64_t> counts;
			for(json::Iterator it(own); own.is_object() && it; ++it)
				counts[it.key().substr(0, it.key().find(':'))]++;
			json::Value oj = json::object();
			for(const auto &kind : OWN_KINDS)
				if(counts[kind.first])
					oj.set(kind.second, counts[kind.first]);
			if(own.is_object())
				e.set("own", oj);
			l.append(e);
			total += c.second;
		}
		o.set("checkpoints", l);
		o.set("bytes", (int64_t)total);
		o.set("max_checkpoints", (int64_t)max_n);
		o.set("max_bytes", (int64_t)max_b);
		return o;
	}

	// [KIT_CHECKPOINT_WHOLE] "kit:checkpoints" {"op": "list" | "make" |
	// "restore" | "delete", "name"} from a builder's editor with the tools
	// on, what an agent's tools do; answered with "kit:checkpoints" {"op",
	// "ok", "text", and checkpoint_list()'s after it}
	void Module::on_checkpoints(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		const size_t peer = packet.sender;
		const json::Value j = packet.data.size() <= 4096 ?
				json::load_string(packet.data.c_str()) : json::null();
		const ss_ op = j.is_object() ? jstr(j, "op").substr(0, 16) : "";
		ss_ text = j.is_object() ? tools_rights(peer) : "not a JSON object of at "
				"most 4096 bytes";
		if(text.empty() && !edit_allowed(peer))
			text = "too many at once: wait a moment";
		const bool may = text.empty();
		bool failed = !may;
		if(!may){
			text = "Refused: "+text;
		} else if(op == "make" || op == "restore" || op == "delete"){
			json::Value a = json::object();
			a.set("name", jstr(j, "name"));
			a.set("delete", op == "delete");
			text = agent_checkpoint(op == "restore", m_peers[peer], a, failed);
		} else if(op != "list"){
			failed = true;
			text = "Refused: op: list, make, restore or delete";
		}
		if(failed && peer_logs(peer))
			log_i(MODULE, "Checkpoints (%s) by peer %zu: %s", cs(op), peer,
					cs(text));
		json::Value a = may ? checkpoint_list() : json::object();
		a.set("op", op);
		a.set("ok", !failed);
		a.set("text", text);
		network::send(m_server, peer, "kit:checkpoints", a.stringify());
	}

	// checkpoint (make, delete) and restore_checkpoint, in the agent's
	// session; the start's, so at the top
	ss_ Module::agent_checkpoint(bool restore, Peer &p, const json::Value &a,
			bool &failed)
	{
		failed = true;
		const ss_ name = jstr(a, "name");
		bool ok = !name.empty() && name.size() <= (restore ? 128 : 64);
		for(unsigned char c : name)
			ok = ok && c >= 32 && c != 127;
		if(!ok)
			return "Refused: name: 1 to 64 bytes, no control characters";
		if(restore && m_active)
			return "Refused: in your draft: a restore writes the main round's "
					"start, and the draft is a copy that stays as it is "
					"(leave the draft, or publish it, first)";
		const ss_ who = p.name;
		SessionScope sc(*this, 0);
		if(restore)
			return checkpoint_restore(who, name, failed);
		if(a.get("delete").is_true()){
			ss_ v;
			if(!m_kit_store->get("checkpoint:"+name, v))
				return "Refused: no checkpoint \""+name+"\"";
			m_kit_store->remove("checkpoint:"+name);
			log_i(MODULE, "%s deletes checkpoint \"%s\"", cs(who), cs(name));
			failed = false;
			return "Checkpoint \""+name+"\" deleted";
		}
		ss_ why;
		size_t bytes = 0, ents = 0, cells = 0;
		if(!checkpoint_put(name, who, why, bytes, ents, cells))
			return "Refused: "+why;
		failed = false;
		return "Checkpoint \""+name+"\": the game's start, "+itos(ents)+
				" entities, "+itos(cells)+" edited voxel cells, "+itos(bytes)+
				" bytes";
	}

	// The checkpoint as the game's start, the start before kept as "before
	// restore <name>". At the top, Stopped
	ss_ Module::checkpoint_restore(const ss_ &who, const ss_ &name, bool &failed)
	{
		failed = true;
		ss_ row, why;
		if(!m_kit_store->get("checkpoint:"+name, row))
			return "Refused: no checkpoint \""+name+"\"";
		if(m_host.persistent)
			return "Refused: the world is persistent: it has no start";
		if(m_session.running)
			return "Refused: the main round is Running: a restore writes its "
					"start, which Stop shows (stop first)";
		if(!m_session.restore.empty())
			return "Refused: "+itos(m_session.restore.size())+" sections the "
					"last Stop puts back wait for their load";
		const json::Value c = json::load_string(row.c_str());
		const json::Value &au = c.get("authored");
		json::Value edits;
		if(!au.get("entities").is_array())
			return "Refused: checkpoint \""+name+"\" has no composition";
		if(!checkpoint_edits(c, edits, why))
			return "Refused: checkpoint \""+name+"\": "+why;
		// [KIT_CHECKPOINT_WHOLE] The game's own rows it has that are gone or
		// differ now, to put back (one from before has none: whole false);
		// those added since stay
		const bool whole = c.get("own").is_object();
		const OwnDiff od = whole ? own_diff(c) : OwnDiff();
		sv_<std::pair<ss_, json::Value>> types; // name -> its row
		sv_<ss_> puts = od.gone;
		puts.insert(puts.end(), od.changed.begin(), od.changed.end());
		for(const ss_ &k : puts){
			const json::Value row = json::load_string(jstr(c.get("own"), k.c_str()).c_str());
			if(!row.is_object())
				return "Refused: checkpoint \""+name+"\": its "+k+" does not read";
			if(k.compare(0, 5, "type:") == 0)
				types.push_back({k.substr(5), row});
		}
		for(const auto &cap : {std::make_pair("item:", MAX_ITEM_TYPES),
				std::make_pair("sound:", MAX_SOUNDS),
				std::make_pair("voxel:", MAX_VOXEL_TYPES),
				std::make_pair("weave:", MAX_WEAVES)}){
			size_t n = m_store->list(cap.first).size();
			for(const ss_ &k : od.gone)
				n += k.compare(0, strlen(cap.first), cap.first) == 0;
			if(n > cap.second)
				return "Refused: checkpoint \""+name+"\": with what was added "
						"since it would be "+itos(n)+" "+cap.first+" rows, "+
						itos(cap.second)+" at most";
		}
		// An entity of a draft on a type that changes would lose what the
		// older file does not take, and no checkpoint has the draft (a game
		// session's are its round's only)
		std::set<ss_> named;
		for(auto &t : types)
			named.insert(t.first);
		ss_ open;
		each_session([&]{
			const GameSession *g = active_session();
			if(!g || !(g->draft || g->bench))
				return;
			ss_ on;
			auto look = [&](const Entity &e){
				for(const Instance &in : e.comps)
					if(on.empty() && named.count(in.type))
						on = in.type;
			};
			for(auto &e : m_entities)
				look(e.second);
			for(auto &r : m_removed)
				look(r.second.e);
			if(!on.empty())
				open += (open.empty() ? "" : ", ")+on+" "+session_where(m_active);
		});
		if(!open.empty())
			return "Refused: checkpoint \""+name+"\" changes types in use: "+
					open+": publish or leave it first (nothing changed)";
		// Players' kept state (best times) is in no checkpoint: what these
		// versions of the types do not declare goes
		std::map<ss_, std::set<ss_>> kept_was;
		for(auto &t : types)
			if(m_types.count(t.first))
				kept_was[t.first] = m_types[t.first].kept;
		const ss_ before = cut_utf8("before restore "+name, 128);
		size_t bytes = 0, ents = 0, cells = 0;
		// What a refusal from here on puts back: store rows ("": none) and
		// types as they were
		sv_<std::pair<ss_, ss_>> rows_was;
		sv_<std::pair<ss_, json::Value>> types_was;
		auto set_row = [&](const ss_ &k, const ss_ &v){
			ss_ was;
			m_store->get(k, was);
			rows_was.push_back({k, was});
			if(!v.empty())
				m_store->set(k, v);
		};
		set_row("checkpoint:"+before, "");
		if(!checkpoint_put(before, who, why, bytes, ents, cells))
			return "Refused: the start as it is is kept first as \""+before+
					"\", and "+why;
		auto reload_rows = [&]{
			m_prefabs.clear();
			m_bad_prefabs.clear();
			m_prefab_palette.clear();
			load_builder_voxels();
			load_items();
			load_sounds();
			load_prefab_palette();
		};
		auto back_out = [&](const ss_ &w){
			for(size_t i = types_was.size(); i-- > 0;){
				const ss_ e = swap_local(types_was[i].first, types_was[i].second,
						false);
				if(!e.empty())
					log_w(MODULE, "%s as it was: %s", cs(types_was[i].first),
							cs(e));
			}
			m_store->batch([&]{
				for(auto &r : rows_was)
					if(r.second.empty())
						m_store->remove(r.first);
					else
						m_store->set(r.first, r.second);
			});
			if(!puts.empty())
				reload_rows();
			log_i(MODULE, "%s's restore of checkpoint \"%s\" refused, all as it "
					"was: %s", cs(who), cs(name), cs(w));
			return "Refused: checkpoint \""+name+"\": "+w+" (nothing changed)";
		};
		// The types tried in the present ones' places, no entity told yet
		for(auto &t : types){
			auto lt = m_local_types.find(t.first);
			const json::Value was = lt == m_local_types.end() ? json::Value() :
					lt->second;
			why = local_refusal(t.first, jstr(t.second, "source"),
					jstr(t.second, "client"));
			if(why.empty())
				why = swap_local(t.first, t.second, false);
			if(!why.empty())
				return back_out("its type "+t.first+" does not load: "+why);
			types_was.push_back({t.first, was});
		}
		// One transaction, the composition and its start with them: a server
		// killed from here on opens with all of it, not the old composition
		// on these types. simplified: not the voxels, written as they are put
		m_store->batch([&]{
			for(const ss_ &k : puts)
				set_row(k, jstr(c.get("own"), k.c_str()));
			if(c.get("start").is_object())
				set_row("start", c.get("start").stringify());
			set_row("authored", au.stringify());
		});
		if(!puts.empty())
			reload_rows();
		std::map<uint64_t, json::Value> want;
		const json::Value &es = au.get("entities");
		for(unsigned i = 0; i < es.size(); i++)
			want[(uint64_t)json::jint(es.at(i), "id", 0)] = es.at(i);
		// and its entities on them
		if(whole){
			for(auto &w : want)
				m_pending_ids.insert(w.first);
			why.clear();
			for(auto &w : want){
				Entity n;
				if(w.first >= 2 && !entity_from_json(w.second, n, why))
					break;
				why.clear();
			}
			m_pending_ids.clear();
			if(!why.empty())
				return back_out(why);
		}
		// All of it takes: the types told to the entities and the clients
		for(auto &t : types)
			local_swapped(t.first, t.second);
		sv_<ss_> bad;
		if(!puts.empty()){
			send_item_types(-1);
			send_sounds(-1);
			each_session([&]{
				for(const ss_ &k : puts)
					if(k.compare(0, 7, "prefab:") == 0)
						drop_free_models(k.substr(7));
				sync_free_objects();
			});
			for(const ss_ &k : m_store->list("prefab:"))
				if(!m_prefabs.count(k.substr(7)))
					bad.push_back(k);
		}
		// The composition: one edit, one undo
		std::map<uint64_t, ss_> have;
		const json::Value now = authored_json();
		const json::Value &ns = now.get("entities");
		for(unsigned i = 0; i < ns.size(); i++)
			have[(uint64_t)json::jint(ns.at(i), "id", 0)] = ns.at(i).stringify();
		sv_<std::pair<uint64_t, json::Value>> change;
		for(auto &w : want)
			if(w.first >= 2 && (!have.count(w.first) ||
					have[w.first] != w.second.stringify()))
				change.push_back(std::make_pair(w.first, w.second.deepcopy()));
		for(auto &h : have)
			if(!want.count(h.first))
				change.push_back(std::make_pair(h.first, json::null()));
		m_next_id = std::max(m_next_id, (uint64_t)json::jint(au, "next_id", 0));
		if(!change.empty()){
			commit(change, &m_undo[who]);
			world_check(who);
		}
		// Each instance's start state
		if(c.get("start").is_object()){
			m_start = c.get("start").deepcopy();
			m_store->set("start", m_start.stringify());
			for(auto &pe : m_entities)
				for(size_t i = 0; i < pe.second.comps.size(); i++)
					to_start(pe.second, i);
			m_runtime_dirty = true;
			save_runtime();
		}
		// The voxels: each section edited now or then generated again, the
		// checkpoint's cells over it
		size_t secs = 0, put = 0, left = 0;
		for(auto &wp : m_worlds){
			World &wd = wp.second;
			if(!wd.world_scene || wd.name.find('~') != ss_::npos)
				continue;
			CellsBy by;
			voxelworld::access(m_server, wd.world_scene,
					[&](voxelworld::Instance *w){
				w->save();
				for(const auto &s : w->section_stats())
					if(s.altered)
						by[std::make_tuple((int)s.p.getX(), (int)s.p.getY(),
								(int)s.p.getZ())];
			});
			const json::Value &sj = edits.get("scenes").get(wd.name);
			if(sj.is_object())
				edit_cells(&wd, sj, by, put, left);
			sv_<CellJob> jobs;
			for(auto &s : by)
				jobs.push_back({wd.name, s.first, s.second});
			put_sections(&wd, jobs);
			secs += jobs.size();
		}
		// [KIT_AGENT_FEEDBACK_1117] (4z26) a heightmap World's edited
		// samples and a builder's decorations the checkpoint's too where
		// they differ: their rows as a template's import writes them, the
		// map generated anew under them (regenerate_heightmap()'s way; the
		// checkpoint "before restore ..." has those of now)
		size_t maps = 0, samples = 0, decors = 0;
		ss_ map_why;
		for(auto &wp : m_worlds){
			World &wd = wp.second;
			if(!wd.world_scene || wd.name.find('~') != ss_::npos ||
					!wd.wp.heightmap())
				continue;
			WorldScope ws(m_w, &wd);
			hm_flush();
			json::Value hm = json::array(), decor = json::array(),
					sj = edits.get("scenes").get(wd.name);
			hm_decor_edits(hm, decor);
			auto text = [](const json::Value &v){
				return v.is_array() ? v.stringify() : ss_("[]");
			};
			if(text(hm) == text(sj.get("hm")) && text(decor) == text(sj.get("decor")))
				continue;
			clear_rows(m_store, world_row("hm_edit")+"/");
			m_store->remove(world_row("decor"));
			json::Value one = json::object(), sc = json::object();
			one.set("materials", (int64_t)heightmap::MAX_MATERIALS);
			if(sj.is_object())
				sc.set(wd.name, sj);
			one.set("scenes", sc);
			import_hm(one, samples, decors);
			decor_clear();
			m_w->decor_off.clear();
			m_w->hm_edits_loaded = false;
			m_w->hm_edits.clear();
			m_w->hm_edits_dirty.clear();
			m_w->hm_force = true;
			ss_ w;
			if(!apply_world(world_params(), who, false, w))
				map_why += "; the scene "+wd.name+"'s heightmap: "+w;
			m_w->hm_force = false;
			maps++;
		}
		log_i(MODULE, "%s restores checkpoint \"%s\": %zu entities changed, "
				"%zu cells in %zu sections (%zu left out), %zu heightmaps (%zu "
				"samples, %zu decorations); the start before kept as \"%s\"%s",
				cs(who), cs(name), change.size(), put, secs, left, maps, samples,
				decors, cs(before), cs(map_why));
		save_authored(true);
		history(who, "restored checkpoint \""+name+"\"");
		send_state_all();
		ss_ own;
		if(!whole)
			own = "; it was made by an older Buildat, without the game's types, "
					"prefabs, items, sounds and voxel types: those stay as they "
					"are now";
		if(!puts.empty())
			own += "; put back as they were: "+own_text(puts);
		for(const ss_ &k : od.changed)
			if(k.compare(0, 6, "voxel:") == 0){
				own += " (a voxel type that changed is drawn so at the server's "
						"next start)";
				break;
			}
		if(!od.added.empty())
			own += "; added since, kept: "+own_text(od.added);
		if(!bad.empty())
			own += "; not loading with these types: "+own_text(bad);
		ss_ lost;
		for(auto &t : kept_was)
			for(const ss_ &k : t.second)
				if(!m_types[t.first].kept.count(k))
					lost += (lost.empty() ? "" : ", ")+t.first+"'s "+k;
		if(!lost.empty())
			own += "; kept state (best times and the like) these versions do not "
					"declare is gone for good, \""+before+"\" does not have it: "+
					lost;
		log_i(MODULE, "The checkpoint's own rows: %zu put back, %zu added since "
				"kept, %zu prefabs not loading%s", puts.size(), od.added.size(),
				bad.size(), whole ? "" : " (none in it)");
		failed = false;
		return "Checkpoint \""+name+"\" is the game's start again: "+
				itos(change.size())+" entities changed (one edit: undo takes it "
				"back, not the voxels"+(puts.empty() ? "" : " nor the types and "
				"the rest put back")+"), "+itos(put)+" edited voxel cells in "+
				itos(secs)+" sections generated again"+(left ? " ("+itos(left)+
				" cells of voxels this server lacks left out)" : ss_())+(maps ?
				", "+itos(maps)+" heightmaps generated again under its "+
				itos(samples)+" edited samples and "+itos(decors)+" placed "
				"decorations" : ss_())+map_why+own+"; the start before is the "
				"checkpoint \""+before+"\": restoring that takes all of this back";
	}

	void Module::diff_entities(const json::Value &was, const json::Value &now,
			DiffOut &d)
	{
		auto by_id = [](const json::Value &c){
			std::map<uint64_t, json::Value> m;
			const json::Value &es = c.get("entities");
			for(unsigned i = 0; i < es.size(); i++)
				m[(uint64_t)json::jint(es.at(i), "id", 0)] = es.at(i);
			return m;
		};
		auto types = [](const json::Value &e){
			json::Value t = json::array();
			const json::Value &cs = e.get("components");
			for(unsigned i = 0; i < cs.size(); i++)
				t.append(jstr(cs.at(i), "type"));
			return t;
		};
		auto cut = [](const json::Value &v){
			const ss_ s = jtext(v);
			return v.is_undefined() ? json::null() : s.size() <= 200 ? v :
					json::Value(cut_utf8(s, 200)+"...");
		};
		auto head = [](uint64_t id, const json::Value &e){
			json::Value h = json::object();
			h.set("id", (int64_t)id);
			h.set("name", jstr(e, "name"));
			return h;
		};
		auto links = [](const json::Value &cj){
			std::set<ss_> s;
			const json::Value &ls = cj.get("links");
			for(unsigned i = 0; i < ls.size(); i++){
				const json::Value &l = ls.at(i);
				s.insert(jstr(l, "output")+" -> "+(l.get("to").is_number() ?
						itos(json::jint(l, "to", 0)) : jstr(l, "to_name"))+"."+
						jstr(l, "input"));
			}
			return s;
		};
		const std::map<uint64_t, json::Value> w = by_id(was), n = by_id(now);
		for(auto &x : n)
			if(!w.count(x.first)){
				json::Value h = head(x.first, x.second);
				h.set("types", types(x.second));
				if(x.second.get("pos").is_array())
					h.set("pos", x.second.get("pos"));
				d.add("added", h);
			}
		for(auto &x : w)
			if(!n.count(x.first)){
				json::Value h = head(x.first, x.second);
				h.set("types", types(x.second));
				d.add("removed", h);
			}
		static const char *PLACE[] = {"pos", "yaw", "pitch", "roll", "parent"};
		for(auto &x : n){
			auto wi = w.find(x.first);
			if(wi == w.end())
				continue;
			const json::Value &a = wi->second, &b = x.second;
			if(a.stringify() == b.stringify())
				continue;
			if(jstr(a, "name") != jstr(b, "name")){
				json::Value h = head(x.first, b);
				h.set("was", jstr(a, "name"));
				d.add("renamed", h);
			}
			json::Value pw = json::object(), pn = json::object();
			for(const char *k : PLACE)
				if(jtext(a.get(k)) != jtext(b.get(k))){
					pw.set(k, a.get(k).is_undefined() ? json::Value(k[0] == 'p' &&
							k[1] == 'o' ? json::null() : json::Value(0)) : a.get(k));
					pn.set(k, b.get(k).is_undefined() ? json::Value(k[0] == 'p' &&
							k[1] == 'o' ? json::null() : json::Value(0)) : b.get(k));
				}
			if(pw.size()){
				json::Value h = head(x.first, b);
				h.set("was", pw);
				h.set("now", pn);
				d.add("moved", h);
			}
			// Its components by type (one of a type an entity)
			std::map<ss_, json::Value> ca, cb;
			for(unsigned i = 0; i < a.get("components").size(); i++)
				ca[jstr(a.get("components").at(i), "type")] =
						a.get("components").at(i);
			for(unsigned i = 0; i < b.get("components").size(); i++)
				cb[jstr(b.get("components").at(i), "type")] =
						b.get("components").at(i);
			for(auto &c : cb)
				if(!ca.count(c.first)){
					json::Value h = head(x.first, b);
					h.set("added", c.first);
					d.add("components", h);
				}
			for(auto &c : ca)
				if(!cb.count(c.first)){
					json::Value h = head(x.first, b);
					h.set("removed", c.first);
					d.add("components", h);
				}
			for(auto &c : cb){
				auto ci = ca.find(c.first);
				if(ci == ca.end())
					continue;
				const json::Value &pa = ci->second.get("params"),
						&pb = c.second.get("params");
				std::set<ss_> keys;
				for(json::Iterator it(pa); pa.is_object() && it; ++it)
					keys.insert(it.key());
				for(json::Iterator it(pb); pb.is_object() && it; ++it)
					keys.insert(it.key());
				for(const ss_ &k : keys)
					if(jtext(pa.get(k)) != jtext(pb.get(k))){
						json::Value h = head(x.first, b);
						h.set("type", c.first);
						h.set("param", k);
						h.set("was", cut(pa.get(k)));
						h.set("now", cut(pb.get(k)));
						d.add("params", h);
					}
				const std::set<ss_> la = links(ci->second), lb = links(c.second);
				if(la != lb){
					json::Value h = head(x.first, b), ad = json::array(),
							rm = json::array();
					for(const ss_ &l : lb)
						if(!la.count(l))
							ad.append(l);
					for(const ss_ &l : la)
						if(!lb.count(l))
							rm.append(l);
					h.set("type", c.first);
					h.set("added", ad);
					h.set("removed", rm);
					d.add("links", h);
				}
			}
			if(jstr(a, "comments") != jstr(b, "comments")){
				json::Value h = head(x.first, b);
				h.set("was", cut_utf8(jstr(a, "comments"), 120));
				h.set("now", cut_utf8(jstr(b, "comments"), 120));
				d.add("comments", h);
			}
		}
	}

	// A scene's edits.bin cells, "<voxel> <rest>" by place
	void Module::edit_map(const json::Value &sj,
			std::map<std::array<int, 3>, ss_> &m)
	{
		const json::Value &names = sj.get("names"), &cs = sj.get("cells");
		for(unsigned i = 0; i + 5 <= cs.size(); i += 5){
			bool ok = true;
			for(unsigned k = 0; k < 5; k++)
				ok = ok && cs.at(i + k).is_number();
			if(!ok)
				continue;
			const std::array<int, 3> p = {{(int)cs.at(i).as_number(),
					(int)cs.at(i + 1).as_number(), (int)cs.at(i + 2).as_number()}};
			m[p] = jstr_at(names, (unsigned)cs.at(i + 3).as_number())+" "+
					itos((int64_t)cs.at(i + 4).as_number());
		}
	}

	// The cells changed counted per 16-cell box, the most first
	void Module::diff_cells(const DiffCells &cells, DiffOut &d)
	{
		struct Area
		{
			size_t n = 0;
			std::array<int, 3> lo, hi;
		};
		std::map<std::pair<ss_, std::array<int, 3>>, Area> areas;
		for(auto &c : cells){
			std::array<int, 3> b;
			for(int k = 0; k < 3; k++)
				b[k] = floor_div(c.second[k], 16) * 16;
			Area &a = areas[std::make_pair(c.first, b)];
			for(int k = 0; k < 3; k++){
				a.lo[k] = a.n ? std::min(a.lo[k], c.second[k]) : c.second[k];
				a.hi[k] = a.n ? std::max(a.hi[k], c.second[k]) : c.second[k];
			}
			a.n++;
		}
		sv_<std::pair<size_t, json::Value>> list;
		auto arr = [](const std::array<int, 3> &v){
			json::Value j = json::array();
			for(int x : v)
				j.append((int64_t)x);
			return j;
		};
		for(auto &a : areas){
			json::Value j = json::object();
			j.set("scene", a.first.first);
			j.set("box", arr(a.first.second));
			j.set("cells", (int64_t)a.second.n);
			j.set("min", arr(a.second.lo));
			j.set("max", arr(a.second.hi));
			list.push_back(std::make_pair(a.second.n, j));
		}
		std::stable_sort(list.begin(), list.end(), [](
				const std::pair<size_t, json::Value> &x,
				const std::pair<size_t, json::Value> &y){
			return x.first > y.first;
		});
		json::Value v = json::object(), al = json::array();
		v.set("cells", (int64_t)cells.size());
		for(size_t i = 0; i < list.size() && i < DIFF_LIST; i++)
			al.append(list[i].second);
		v.set("areas", al);
		if(list.size() > DIFF_LIST)
			v.set("areas_more", (int64_t)(list.size() - DIFF_LIST));
		d.o.set("voxels", v);
		d.n["voxel cells"] = cells.size();
		d.n["voxel areas"] = list.size();
	}

	ss_ Module::agent_diff(const json::Value &a, bool &failed)
	{
		failed = true;
		DiffOut d;
		DiffCells cells;
		const ss_ cp = jstr(a, "checkpoint");
		ss_ against;
		if(!cp.empty()){
			ss_ row, why;
			if(!m_kit_store->get("checkpoint:"+cp, row))
				return "Refused: no checkpoint \""+cp+"\" (list_checkpoints)";
			const json::Value c = json::load_string(row.c_str());
			json::Value edits;
			if(!checkpoint_edits(c, edits, why))
				return "Refused: checkpoint \""+cp+"\": "+why;
			SessionScope sc(*this, 0);
			diff_entities(c.get("authored"), authored_json(), d);
			if(c.get("own").is_object()){
				const OwnDiff od = own_diff(c);
				for(const auto &x : {std::make_pair("added", &od.added),
						std::make_pair("removed", &od.gone),
						std::make_pair("changed", &od.changed)})
					for(const ss_ &k : *x.second)
						for(const auto &kind : OWN_KINDS){
							const size_t n = strlen(kind.first);
							if(k.compare(0, n, kind.first) != 0 || k[n] != ':')
								continue;
							json::Value h = json::object();
							h.set("name", k.substr(n + 1));
							h.set("change", x.first);
							d.add(kind.second, h);
						}
			} else {
				d.o.set("note", "made by an older Buildat: the types, prefabs, "
						"items, sounds and voxel types are not in it");
			}
			// Each World's edited cells then and now
			std::set<ss_> scenes;
			for(json::Iterator it(edits.get("scenes"));
					edits.get("scenes").is_object() && it; ++it)
				scenes.insert(it.key());
			std::map<ss_, json::Value> nowe;
			for(auto &wp : m_worlds){
				json::Value o;
				size_t cn = 0, sn = 0;
				if(world_edits(wp.second, o, cn, sn))
					nowe[wp.second.name] = o;
				scenes.insert(wp.second.name);
			}
			for(const ss_ &s : scenes){
				std::map<std::array<int, 3>, ss_> x, y;
				edit_map(edits.get("scenes").get(s), x);
				if(nowe.count(s))
					edit_map(nowe[s], y);
				for(auto &c : x)
					if(!y.count(c.first) || y[c.first] != c.second)
						cells.push_back(std::make_pair(s, c.first));
				for(auto &c : y)
					if(!x.count(c.first))
						cells.push_back(std::make_pair(s, c.first));
			}
			against = "checkpoint \""+cp+"\" (was) against the game's start "
					"now (now)";
		} else {
			GameSession *gs = active_session();
			if(!gs || !gs->draft || gs->bench)
				return "Refused: not in a draft: draft makes one; checkpoint: "
						"a checkpoint against the start";
			json::Value start;
			{
				SessionScope sc(*this, 0);
				start = authored_json();
			}
			diff_entities(start, authored_json(), d);
			// The cells its edits and play wrote that differ from the start's
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				for(auto &sec : m_marks){
					const ss_ scene = sec.first.substr(0, sec.first.find(':'));
					auto si = m_host.scenes.find(scene);
					auto di = m_default_ctx.scenes.find(scene);
					voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
							ivw->get_instance(si->second);
					voxelworld::Instance *dw = di == m_default_ctx.scenes.end() ?
							nullptr : ivw->get_instance(di->second);
					for(auto &c : sec.second){
						const pv::Vector3DInt32 p(std::get<0>(c.first),
								std::get<1>(c.first), std::get<2>(c.first));
						if(w && dw && w->get_voxel(p).data == dw->get_voxel(p).data)
							continue;
						cells.push_back(std::make_pair(scene, std::array<int, 3>{{
								p.getX(), p.getY(), p.getZ()}}));
					}
				}
			});
			against = "the game's start (was) against your draft (now)";
		}
		diff_cells(cells, d);
		ss_ sum;
		for(const char *k : {"added", "removed", "moved", "renamed", "params",
				"components", "links", "comments", "voxel cells", "voxel areas",
				"types", "items", "sounds", "voxel types", "prefabs",
				"recipe textures"})
			if(d.n[k])
				sum += (sum.empty() ? "" : ", ")+itos(d.n[k])+" "+k;
		d.o.set("against", against);
		d.o.set("summary", sum.empty() ? ss_("no changes") : sum);
		failed = false;
		return d.o.stringify();
	}

	json::Value Module::vec1(const double p[3])
	{
		json::Value j = json::array();
		for(int k = 0; k < 3; k++)
			j.append(round1(p[k]));
		return j;
	}

	// In the agent's session
	ss_ Module::playtest_start(Peer &p, const json::Value &a, bool &failed)
	{
		failed = true;
		const int64_t now = interface::os::game_us();
		if(m_test.on)
			return "Refused: a playtest runs ("+itos((m_test.until - now) /
					1000000)+" s left, by "+m_test.by+"): playtest_report";
		GameSession *gs = active_session();
		const bool main = a.get("main").is_true();
		if(gs && (!gs->draft || gs->bench))
			return "Refused: not in a draft of yours";
		if(gs && main)
			return "Refused: main is the main round's, and you are in your "
					"draft (leave_draft first)";
		if(!gs && !main)
			return "Refused: not in a draft: draft first (a playtest runs in a "
					"copy of yours), or main: true for the main round, Stopped";
		if(!gs && m_host.persistent)
			return "Refused: the world is persistent: no rounds";
		if(!gs && m_session.running)
			return "Refused: the main round is Running: a playtest of it starts "
					"it from its start and stops it after, so Stopped only (stop "
					"first, asking the builder; or draft)";
		int n = 2, secs = 30;
		auto num = [&](const char *k, int lo, int hi, int &v){
			const json::Value &x = a.get(k);
			if(x.is_undefined())
				return true;
			if(!x.is_number() || x.as_number() != std::floor(x.as_number()) ||
					x.as_number() < lo || x.as_number() > hi)
				return false;
			v = (int)x.as_number();
			return true;
		};
		if(!num("bots", 1, 8, n))
			return "Refused: bots: 1 to 8";
		if(!num("seconds", 5, 120, secs))
			return "Refused: seconds: 5 to 120";
		if(!prefab("kit/bot"))
			return "Refused: no kit/bot prefab on this server";
		if(!scene_entity(p.scene))
			return "Refused: your scene "+p.scene+" is no scene of the game's";
		m_test = Playtest();
		m_test.on = true;
		m_test.main = main;
		m_test.session = m_active;
		m_test.by = p.name;
		m_test.scene = p.scene;
		m_test.seconds = secs;
		m_test.warnings = agent_goals();
		if(gs)
			draft_again();
		else
			play(p.name);
		m_test.started = m_test.next = interface::os::game_us();
		m_test.until = m_test.started + secs * 1000000LL;
		for(int k = 0; k < n; k++){
			const uint64_t id = test_bot(p.scene);
			if(id)
				m_test.bots[id].name = bot_name(m_entities[id]);
		}
		log_i(MODULE, "%s's playtest: %zu bots %s, scene %s, for %d s",
				cs(p.name), m_test.bots.size(), cs(session_where(m_active)),
				cs(p.scene), secs);
		failed = false;
		return "Playtest: "+itos(m_test.bots.size())+" bots "+(main ? "in the "
				"main round (started for it)" : "in your draft (from its start "
				"again)")+" for "+itos(secs)+" s, real time: playtest_report "
				"then (and meanwhile); get_view shows them";
	}

	// A bot of the kit/bot prefab's, made in play (gone at Stop and as its
	// draft starts again), at the spawn, joining the scene. Entered
	uint64_t Module::test_bot(const ss_ &scene)
	{
		const json::Value *pf = prefab("kit/bot");
		const uint64_t sid = scene_entity(scene);
		if(!pf || !sid)
			return 0;
		const json::Value &cs = pf->get("entities").at(0u).get("components");
		Entity n;
		n.id = m_next_id++;
		n.parent = sid;
		n.name = "bot";
		n.has_pos = true;
		scene_spawn(scene, n.pos[0], n.pos[1], n.pos[2]);
		n.made = 'g';
		for(unsigned i = 0; i < cs.size(); i++){
			Instance in;
			in.type = jstr(cs.at(i), "type");
			if(!m_types.count(in.type))
				continue;
			fresh(in);
			const json::Value &ps = cs.at(i).get("params");
			for(json::Iterator it(ps); ps.is_object() && it; ++it)
				in.params.set(it.key(), *it);
			state_defaults(in);
			n.comps.push_back(in);
		}
		if(!is_bot(n))
			return 0;
		bot_player_types(n);
		m_entities[n.id] = n;
		scene_moved();
		if(GameSession *gs = active_session())
			gs->bots++;
		bot_joins(n.id, scene);
		return n.id;
	}

	// At the top
	void Module::playtest_tick()
	{
		if(!m_test.on)
			return;
		if(m_test.session && !m_sessions.count(m_test.session))
			return playtest_end("its draft ended");
		SessionScope sc(*this, m_test.session);
		if(m_test.main && !m_session.running)
			return playtest_end("the main round was stopped");
		const int64_t now = interface::os::game_us();
		if(now >= m_test.next){
			m_test.next = now + 500000;
			playtest_sample(now);
		}
		if(now >= m_test.until)
			playtest_end("");
	}

	// Entered
	void Module::playtest_sample(int64_t now)
	{
		for(auto &b : m_test.bots){
			auto it = m_entities.find(b.first);
			if(it == m_entities.end() || !it->second.has_pos)
				continue;
			Playtest::Bot &tb = b.second;
			double w[3];
			world_of(it->second, w);
			double d2 = 0;
			for(int k = 0; k < 3; k++){
				tb.at[k] = w[k];
				d2 += (w[k] - tb.from[k]) * (w[k] - tb.from[k]);
			}
			if(!tb.seen || d2 > STUCK_M * STUCK_M){
				for(int k = 0; k < 3; k++)
					tb.from[k] = w[k];
				tb.from_us = now;
				tb.held = false;
				tb.seen = true;
				continue;
			}
			if(!tb.held && tb.finished < 0 && now - tb.from_us >= STUCK_US){
				tb.held = true;
				Playtest::Spot s;
				for(int k = 0; k < 3; k++)
					s.p[k] = tb.from[k];
				s.t = round1((tb.from_us - m_test.started) / 1e6);
				s.bot = b.first;
				m_test.spots.push_back(s);
			}
		}
	}

	// What a bot is doing (kit/bot's state). Entered
	ss_ Module::playtest_outcome(uint64_t id, const Playtest::Bot &tb)
	{
		if(tb.finished >= 0)
			return "finished at "+ftos1(tb.finished)+" s";
		auto it = m_entities.find(id);
		const Instance *in = it == m_entities.end() ? nullptr :
				bot_comp(it->second);
		if(!in)
			return "gone";
		const ss_ why = tb.stuck.size() ? jstr(tb.stuck.at(tb.stuck.size() - 1),
				"why") : ss_();
		if(in->state.get("stuck").is_true())
			return "stuck: "+why;
		// (kit/bot's "<id> <text>", 0: none)
		const json::Value &g = in->state.get("goal");
		return g.is_string() && !g.as_string().empty() ? "not there, on goal "+
				g.as_string() : ss_("no goal");
	}

	// The end: the world back at its start (its draft's again, the main
	// round's Stop), unless why says it went already
	void Module::playtest_end(const ss_ &why)
	{
		const bool gone = m_test.session && !m_sessions.count(m_test.session);
		const int64_t now = interface::os::game_us();
		if(!gone){
			SessionScope sc(*this, m_test.session);
			playtest_sample(now);
			for(auto &b : m_test.bots)
				b.second.outcome = playtest_outcome(b.first, b.second);
			if(why.empty() && m_test.main){
				stop(m_test.by);
			} else if(why.empty()){
				for(auto &b : m_test.bots)
					if(m_entities.count(b.first))
						remove_bot(b.first);
				draft_again();
			}
		}
		for(auto &b : m_test.bots)
			if(b.second.outcome.empty())
				b.second.outcome = b.second.finished >= 0 ? "finished at "+
						ftos1(b.second.finished)+" s" : ss_("gone with the draft");
		m_test.on = false;
		m_test.stopped = now;
		m_test.ended = why.empty() ? "after its "+itos(m_test.seconds)+" s, the "
				"world back at its start" : why;
		log_i(MODULE, "Playtest by %s ended (%s): %s", cs(m_test.by),
				cs(m_test.ended), cs(jstr(playtest_json(), "summary")));
	}

	// A goal done by a bot of the playtest's, and a bot's stuck output
	void Module::playtest_fired(const Entity &e, const Instance &in, const ss_ &output,
			const json::Value &value, const ss_ &by)
	{
		auto bi = m_test.bots.find(e.id);
		if(output == "stuck" && bi != m_test.bots.end()){
			json::Value s = json::object();
			s.set("t", test_t());
			s.set("why", value.is_string() ? value : json::Value(""));
			s.set("at", vec1(bi->second.at));
			test_add(bi->second.stuck, bi->second.n_stuck, s);
			return;
		}
		if(in.type != "kit/goal" || output != "done")
			return;
		const Entity *b = bot_of(by);
		bi = b ? m_test.bots.find(b->id) : m_test.bots.end();
		for(auto it = m_test.bots.begin(); bi == m_test.bots.end() &&
				it != m_test.bots.end(); ++it)
			if(value.is_string() && value.as_string() == it->second.name)
				bi = it;
		if(bi == m_test.bots.end())
			return;
		bool last = true;
		for(const Link &l : in.links){
			auto to = l.output == "done" ? m_entities.find(l.to) :
					m_entities.end();
			for(size_t c = 0; to != m_entities.end() &&
					c < to->second.comps.size(); c++)
				last = last && to->second.comps[c].type != "kit/goal";
		}
		const double t = test_t();
		json::Value g = json::object();
		g.set("t", t);
		g.set("goal", (int64_t)e.id);
		g.set("name", e.name);
		g.set("text", jstr(in.params, "text"));
		test_add(bi->second.goals, bi->second.n_goals, g);
		if(last && bi->second.finished < 0)
			bi->second.finished = t;
	}

	void Module::playtest_death(uint64_t bot, const ss_ &by, const ss_ &type)
	{
		Playtest::Bot &tb = m_test.bots[bot];
		json::Value d = json::object();
		d.set("t", test_t());
		d.set("cause", type);
		if(!by.empty())
			d.set("by", by);
		auto it = m_entities.find(bot);
		if(it != m_entities.end()){
			double w[3];
			world_of(it->second, w);
			d.set("at", vec1(w));
		}
		test_add(tb.deaths, tb.n_deaths, d);
	}

	json::Value Module::playtest_json()
	{
		const int64_t now = interface::os::game_us();
		json::Value r = json::object(), bots = json::array();
		r.set("state", m_test.on ? "running" : "done");
		r.set("where", m_test.main ? ss_("the main round") : "a draft (session "+
				itos(m_test.session)+")");
		r.set("by", m_test.by);
		r.set("scene", m_test.scene);
		r.set("seconds", round1(((m_test.on ? now : m_test.stopped) -
				m_test.started) / 1e6));
		if(m_test.on)
			r.set("left", round1((m_test.until - now) / 1e6));
		else
			r.set("ended", m_test.ended);
		size_t done = 0, deaths = 0;
		double first = -1;
		std::map<ss_, size_t> causes;
		const bool here = m_test.on && (!m_test.session ||
				m_sessions.count(m_test.session));
		SessionScope sc(*this, here ? m_test.session : m_active);
		for(auto &b : m_test.bots){
			const Playtest::Bot &tb = b.second;
			json::Value j = json::object();
			j.set("name", tb.name);
			j.set("finished", tb.finished >= 0 ? json::Value(tb.finished) :
					json::null());
			j.set("outcome", here ? playtest_outcome(b.first, tb) : tb.outcome);
			j.set("goals_done", tb.goals);
			if(tb.n_goals > TEST_LIST)
				j.set("goals_more", (int64_t)(tb.n_goals - TEST_LIST));
			j.set("deaths", tb.deaths);
			if(tb.n_deaths > TEST_LIST)
				j.set("deaths_more", (int64_t)(tb.n_deaths - TEST_LIST));
			j.set("stuck", tb.stuck);
			if(tb.n_stuck > TEST_LIST)
				j.set("stuck_more", (int64_t)(tb.n_stuck - TEST_LIST));
			j.set("at", vec1(tb.at));
			bots.append(j);
			if(tb.finished >= 0){
				done++;
				first = first < 0 ? tb.finished : std::min(first, tb.finished);
			}
			deaths += tb.n_deaths;
			for(unsigned i = 0; i < tb.deaths.size(); i++)
				causes[jstr(tb.deaths.at(i), "cause")]++;
		}
		r.set("bots", bots);
		// The stuck spells clustered within 3 cells, the most first
		struct Cluster
		{
			double p[3];
			size_t n = 0;
			double t = 0;
			std::set<uint64_t> bots;
		};
		sv_<Cluster> cl;
		for(const Playtest::Spot &s : m_test.spots){
			Cluster *c = nullptr;
			for(Cluster &x : cl){
				double d2 = 0;
				for(int k = 0; k < 3; k++)
					d2 += (x.p[k] - s.p[k]) * (x.p[k] - s.p[k]);
				if(d2 <= 9){
					c = &x;
					break;
				}
			}
			if(!c){
				cl.push_back(Cluster());
				c = &cl.back();
				c->t = s.t;
			}
			for(int k = 0; k < 3; k++)
				c->p[k] = (c->p[k] * c->n + s.p[k]) / (c->n + 1);
			c->n++;
			c->bots.insert(s.bot);
		}
		std::stable_sort(cl.begin(), cl.end(), [](const Cluster &x,
				const Cluster &y){ return x.n > y.n; });
		json::Value spots = json::array();
		for(size_t i = 0; i < cl.size() && i < TEST_LIST; i++){
			json::Value j = json::object(), names = json::array();
			j.set("at", vec1(cl[i].p));
			for(uint64_t b : cl[i].bots)
				names.append(m_test.bots[b].name);
			j.set("bots", names);
			j.set("times", (int64_t)cl[i].n);
			j.set("first", cl[i].t);
			spots.append(j);
		}
		r.set("stuck_spots", spots);
		r.set("goal_warnings", m_test.warnings);
		ss_ sum = itos(done)+" of "+itos(m_test.bots.size())+" bots finished"+
				(first >= 0 ? " (first at "+ftos1(first)+" s)" : ss_())+"; "+
				itos(deaths)+" deaths";
		ss_ cs_;
		for(auto &c : causes)
			cs_ += (cs_.empty() ? "" : ", ")+c.first+" "+itos(c.second);
		sum += (cs_.empty() ? "" : " ("+cs_+")")+"; "+itos(cl.size())+
				" stuck spots; "+itos(m_test.warnings.size())+" goal warnings";
		r.set("summary", sum);
		return r;
	}

	ss_ Module::playtest_report(bool &failed)
	{
		if(!m_test.started){
			failed = true;
			return "No playtest yet: playtest runs one";
		}
		return playtest_json().stringify();
	}

	// [KIT_AGENT_VISUALS] Whether this server's tools show an agent the view
	bool Module::has_view()
	{
		for(const AgentTool &t : agent_tools())
			if(ss_(t.name) == "get_view")
				return true;
		return false;
	}

	// [MUSIC_SYNTH] get_guide's topic "music": kit/music and jam1, the song
	// format (its one reference; doc/client_api.txt points here). The
	// parser is src/impl/jam.cpp's; a name or range it does not take is
	// an error with its line
	ss_ Module::agent_music()
	{
		return "Music in Kit: kit/music plays a song written as text (the "
			"jam1 format, below), synthesised on each client as it plays: "
			"no samples, no files. Its params: song (the text), autoplay (on "
			"for everyone from the round's start), mood (a mood's name, \"\" "
			"every track), priority. Placed on a scene (no position) it is "
			"that scene's, on the app's root every scene's; each player "
			"hears the one playing for them with the highest priority (then a "
			"scene's over the root's, then the lowest id). Its inputs: play, "
			"stop (with a player, theirs alone, else everyone's) and mood "
			"(value: a mood name, from the next bar, faded over a beat). It "
			"plays from when it was turned on, on the round's clock, so all hear "
			"the same bar; the round's end stops it; a scene change keeps it "
			"if it is still the one. With a kit/lobby the music follows each "
			"player's runs by links: the lobby's song (autoplay) played by its "
			"in_lobby and stopped by its entered, a run's song (autoplay off, "
			"a higher priority) played by the game's start (as GO) and stopped "
			"by the lobby's left: silence in the countdown and on the result "
			"until they pick Again or the lobby. get_state's round.music says what each "
			"player hears, its mood and bar. You cannot listen: "
			"analyze_music measures a song (loudness, peaks, bands, each "
			"track, the loop's join). Aim at about -17 LUFS with master "
			"gain= and ceiling= (background music, room for the game's "
			"sounds), peaks under the ceiling, no track much louder than the "
			"rest; a loop join step near the median step.\n\n"
			"## The format (jam1)\n"
			"One statement a line; an unknown line or parameter, or a value out "
			"of its range, is an error with its line number. # at a line's start or after a space "
			"starts a comment (C#3 is a note). Order: settings, instruments, "
			"tracks, then patterns, sections, play, loop, moods.\n"
			"  jam 1              # optional, the first line: the format's "
			"version (none: 1; a higher one is refused, a newer Buildat's)\n"
			"  title Scrap Heat\n"
			"  tempo 150          # beats a minute (20..400)\n"
			"  steps 16           # steps a bar\n"
			"  beat 4             # steps a beat (delay times count steps)\n"
			"  swing 0            # 0..0.5: every odd step late by this part of a step\n"
			"  reverb size=0.8 decay=1.3 damp=0.5 predelay=0.015 lowcut=200 gain=0\n"
			"  delay time=3 feedback=0.3 tone=2500 gain=0   # time in steps\n"
			"  master comp=-12 ratio=2 catk=0.01 crel=0.15 ceiling=-1 release=0.08 gain=0\n"
			"  inst NAME SOURCE|INST k=v ...   # a source (below), or an inst to copy\n"
			"  track NAME inst=INST k=v ...\n"
			"  def NAME TOKEN                  # a token alias: def em9 G3+B3+D4+F#4\n"
			"  pattern NAME [bars=N]\n"
			"  TRACK: tokens ...               # lines append; a bar a line is usual\n"
			"  TRACK: = OTHER                  # a copy of OTHER's lane above\n"
			"  TRACK~PARAM: values ...         # per-step instrument params, . keeps\n"
			"  section NAME: ENTRY ...         # ENTRY: pat, pat+pat (layered), pat*N\n"
			"  play SECTION ...\n"
			"  loop SECTION                    # where play goes after its end (first)\n"
			"  mood NAME TRACK=off|dB ...      # a set of track gains\n"
			"A lane shorter than its pattern repeats (its length divides the "
			"pattern's); layered patterns last as long as the longest.\n"
			"Melodic tokens, one a step: . rest, - hold, E2 C#3 Bb1 a note "
			"(C4 = MIDI 60), E2+G2+B2 together (8 at most), then modifiers: ! "
			"accent (velocity 1), ? soft (0.5), @0.6 a velocity, m palm mute "
			"(pluck), ~ slide into the next note, ' staccato, %30 played on "
			"30 % of the passes (picked anew on each pass, the same way on "
			"every playback). Default velocity 0.8; a note lasts its steps "
			"times the instrument's gate.\n"
			"Drum lanes (kick, snare, hat, cymbal), a character a step, "
			"spaces and | ignored: X accent, x hit, g ghost, o/O open hat, f "
			"flam, . nothing. A tom is pitched and takes melodic tokens.\n"
			"## Instrument parameters\n"
			"Times in seconds (d r fd fr decay: to fall 60 dB), gains dB, "
			"levels 0..1.\n"
			"- all: src, gain, vels (velocity to level), a d s r (amp ADSR), "
			"gate, glide, vib (cents) vibrate (Hz) vibdelay, tune (cents), "
			"chord (intervals: 0,7,12), strum (s between), spread (cents "
			"across a chord), drive (dB into a soft clip)\n"
			"- filter: ftype (none lp bp hp), cut (Hz), res (0..0.98), fenv "
			"(octaves), fa fd fs fr, ktrack, velf, poles (2 or 4), flfo "
			"(octaves) and flforate (Hz): a cutoff LFO that runs on the song's "
			"clock, not the note's, for a slow sweep across notes\n"
			"- osc: wave wave2 (saw square pulse tri sine none), mix2, "
			"detune2 (cents), oct2, pw, pwm, pwmrate, sub, noise\n"
			"- pluck (Karplus-Strong): bright, decay, pick (0..0.5), mdecay "
			"mbright (palm mute), rdecay (after the gate)\n"
			"- fm: ratio, index, idecay, ifloor, tine, tratio, tdecay\n"
			"- kick: tone (Hz), pdrop, pdecay, click\n"
			"- snare, tom: tone, pdrop, pdecay, snappy, ndecay, nfreq\n"
			"- hat, cymbal: tone (50: the TR-808's tuning), metal, noise, "
			"nfreq, odecay (open), bell\n"
			"## Track parameters\n"
			"inst, gain, pan, rev dly (sends), mono (a new note stops the "
			"others), choke (the same for drums), transpose, tune (cents), hum "
			"(up to ms late, the same every time), velr (velocity +-), seed, "
			"trem (depth) tremsteps (period), EQ hp lp (Hz) lo hi (shelf dB at "
			"lof 150 / hif 5000), compressor comp (threshold dB) ratio catk "
			"crel makeup, the guitar amp: amp (drive dB; on when set), bias, "
			"tight (Hz), hump mid (pre-drive boost dB, Hz), fizz (Hz), cab "
			"(Hz), thump thumpf mud presence (dB), ampout (dB), blend (0..1, "
			"the rest dry).\n"
			"Limits: 64 KiB of text, 32 tracks, 64 instruments, 60000 notes, "
			"30 minutes of play order, 64 voices at once (a note past them is "
			"not played).\n";
	}

	// [KIT_AGENT_VISUALS] get_guide's topic "visuals": how Workbench draws a
	// game and which types decide it (each type's file, get_type, has the
	// details), what an agent sees of it, and the rules a look's change
	// follows (a playtester's agent, 2026-11-16, claimed looks it could not
	// see)
	ss_ Module::agent_visuals()
	{
		return ss_("How a game looks in Workbench (Kit's types decide it; "
			"get_type kit/<type> reads a type's file, whose comments state the "
			"facts, and list_types with type gives its params' ranges and choices: "
			"read those, never guess a name or a range).\n\n"
			"## What you can see\n"
			"- get_state: the entities, their params and comments, the round, "
			"and scenes_from: where each scene's controls, rules and "
			"environment come from. get_voxels: the cells of a box (its "
			"sections loaded for it). get_ground: the ground's height over an "
			"area, from kit/terrain. list_voxel_types, list_prefabs, get_log, "
			"get_events.\n")+(has_view() ?
			"- get_view: a picture of the scene as a player's camera draws "
			"it: your builder's client's, else the server's camera's (a "
			"client of the server's own; its first call may say it is "
			"starting). views takes several poses at once; the presets are map "
			"(top down), turn (around an entity) and frame (on an entity); compare "
			"puts each pose's last picture before the new one. Look before "
			"and after a change of the look.\n" :
			"- No pixels: no tool here shows you the screen. The sky, the "
			"light, colours as drawn, fog, particles and what a player sees "
			"are not visible to you.\n")+
			"\n## Rules for a look's change\n"
			"- Say what you have not seen: tell the builder what you set "
			"(type, params, values) and ask them to look. Never claim a look "
			"improved or matches a picture unless you saw it.\n"
			"- Before a big change: draft, and make it there (publish takes it "
			"into the game, leave_draft drops it), or checkpoint the start "
			"(restore_checkpoint puts it back; diff says what changed since); "
			"export_scene's files are a copy outside the game. Undo takes back "
			"only your own last 50 edits.\n"
			"- One change at a time, read back with get_state, then the next.\n"
			"- Ask the builder before start or stop in the main round: they "
			"affect every player and stop puts the world back at its start (in "
			"your draft they restart it alone).\n"
			"- A voxel world is stylized: cells of 1 m, textures 8 to 128 "
			"pixels a side, simple lights. Promise a style, never "
			"photorealism.\n"
			"\n## Per scene or game-wide\n"
			"A scene's look comes from three root types, each looked up from "
			"the scene up the scene tree, the nearest copy winning whole (the app "
			"root's last; a copy is on a scene when it is right under its "
			"entity with no position): kit/controls, kit/environment and "
			"kit/game_rules (scenes_from in get_state says whose each scene "
			"has). place puts them on the app root, or with on \"scene\" on your "
			"scene; kit/environment goes on your scene in a game of more than "
			"one scene (on \"root\": the app root's, every scene's sky). Each scene "
			"has its own World (kit/terrain); a new scene has none (no ground) "
			"unless made with new_scene's copy. Game-wide: the voxel types, "
			"textures, prefabs and item "
			"types. Entities (parts, polygons, effects) are their scene's.\n"
			"\n## kit/controls: the camera\n"
			"camera first_person (the eye), chase (behind the player, distance "
			"away; chase_follow above 0: behind the way a car or other body "
			"with a heading points, following it with that many seconds of lag, "
			"chase_pitch degrees down, the mouse not turning it; first_person "
			"follows the heading so too, looking level), top_down (from height at angle and yaw; ortho: flat; dead_zone, "
			"look_ahead and look_velocity as side's, on the ground) or "
			"side (across a plane looking along +z; ortho, side_clip, dead_zone, "
			"look_ahead: lower z, toward the camera, is the foreground, higher "
			"the background; what lies wholly nearer than side_clip in front "
			"of the plane is never drawn, as get_goal_warnings and the editor "
			"say; backdrops: kit/parallax, below); fov (20...150), smoothing, "
			"offsets and roll; pointer "
			"auto, crosshair or cursor; plane vertical holds bodies at one z "
			"(side-scrollers, with kit/polygon), horizontal at one height, the "
			"feet on the bottom of the spawn's cell, moving in x and z "
			"(top-down: kit/walker with no gravity or jump; bodies pass through "
			"each other unless the movement's type says movement.bodies = true, "
			"a car's: then its step meets the others as circles, the server "
			"deciding); the effects tint and "
			"tint_amount, vignette, blur and glitch (0...1) colour the whole "
			"view, and its inputs shake, fov, glitch, tint flash them in play; "
			"its input camera changes the mode, camera_target (an entity id or "
			"[x, y, z]; 0 back) points the camera: side, top_down and chase "
			"follow it, first_person looks at it; for the player who set it "
			"off, else everyone. Out of play (waiting to respawn, a kit/lobby's "
			"lobby or result) side, top_down and chase stay on the body, a click "
			"cycling to the others; first_person is a free camera. "
			"edit_view auto, 2d or 3d is the editor's first view (auto with a "
			"plane: 2d, its right drag panning). "
			"A board or a table: frame (an entity) makes top_down (at its angle "
			"and yaw, ortho or not) or side fit that entity's look and "
			"frame_margin m round it to each player's screen, portrait or "
			"landscape, the body not followed (an entity with no look: what its "
			"client part draws, or any entity's box its client part sets: "
			"e:frame_box); frame_turn turns top_down a quarter where the "
			"area shows larger so. The input frame (an entity id, a box [x0, y0, "
			"z0, x1, y1, z1] or a point [x, y, z]; 0 back to the param's) is the "
			"sender's, else everyone's, as camera_target; c:set_param{player = "
			"by} a player's own. A change eases over frame_time s, the camera "
			"pulled back by frame_arc of its way at the middle (a glimpse of "
			"the room between two seats). body false: no body (as rts's: not "
			"drawn, hit, nor in a zone; no walking controls nor seat), the "
			"camera on the frame, else on camera_target, else at the spawn; "
			"clicks use a usable entity (on_use) wherever it is in the view.\n"
			"\n## Side views: backdrops and parallax\n"
			"A side camera gives far scenery no depth by itself (ortho none at "
			"all). For a skyline, hills or clouds use kit/parallax "
			"(experimental: outside Kit API 1, it may change in any release), never a "
			"movement's or a type's client code: place it, then the scenery "
			"under it (place's parent, or set_parent; polygons, parts, nested "
			"too). What is under it moves with the camera by 1 - follow of "
			"its travel (follow 0: as far as the sky, 1: the world; follow_y up "
			"and down, 1 by default: a skyline's foot stays on the horizon; along z "
			"with kit/controls' plane horizontal), "
			"repeat (m, 0 none) copies it every repeat along x to fill the "
			"view. Place it where it looks right with the camera at the "
			"layer's x, behind the plane (higher z). Visual only: it is never "
			"met. get_view draws it as play does; the editor draws it where "
			"authored. A far skyline 128 wide, repeated: place kit/parallax at "
			"[0, 0, z] (z: the plane's + 20) with params {\"follow\": 0.2, "
			"\"repeat\": 128}, then kit/polygon at [0, 0, z] with parent its id "
			"and params {\"points\": [[-64, 0], [-64, 10], [-44, 10], [-44, 18], "
			"[-24, 18], [-24, 8], [0, 8], [0, 24], [16, 24], [16, 12], [40, 12], "
			"[40, 16], [64, 16], [64, 0]], \"color\": \"#4a5a78\"}.\n"
			"\n## kit/environment: sky, fog, light, weather\n"
			"sky (the sky's and the far fog's colour), fog_start and fog_end "
			"(cells), ambient (the ambient light's colour), time (hours) and "
			"day_minutes (0: the time stands), sun, moon and stars (off for "
			"underground or space), clouds (cover 0...1, height, wind), "
			"weather clear, cloudy, rain, snow or storm at intensity (it dims "
			"the light and thickens the fog; weather_fade seconds), season "
			"(the voxels' season textures), latitude, north, gravity. lighting: "
			"inherit (the default: a scene's the environment's above it, the "
			"root's fast_physical), cartoon (flat, one sun, the fog), "
			"fast_physical (physical's sky, light of the hour and voxel lamps "
			"without the shadow map or bloom) or physical (HDR, bloom, the "
			"sun's shadow map); a scene's other than inherit is that scene's. "
			"A scene's own kit/environment has only the parameters set on it "
			"(at its place or by set_param) its own, each other one the "
			"environment's above it (the root's), so one placed to change the "
			"sky keeps the root's light, fog and time; set_param inherit: true "
			"gives one back. No kit/environment: cartoon and Kit's defaults.\n"
			"\n## kit/terrain: the World (the ground)\n"
			"generator empty, flat (at level), noise (level +- height, a "
			"feature every spread cells) or valleys; seed; materials (a "
			"material set; \"\" Kit's) and its biome (Kit's: grassland, desert, "
			"rock), sea_level (water over lower ground), soil_depth; size "
			"finite (width x depth round the origin, border void, wall or "
			"water) or infinite; surface voxels, heightmap (a smooth "
			"terrain, finite) or none (no ground at all: nothing to stand on); "
			"caves; decorations (the biome's trees, bushes, flowers, grass); "
			"sky_light (caves and rooms dark, not on a heightmap). Changing them "
			"generates the unedited sections again. kit/terrain_region adds "
			"islands in a box or sphere.\n"
			"\n## Voxels, materials, textures\n"
			"Each cell holds a voxel type: its texture (top, side and bottom in a "
			"set's), kind (solid, water, leaves, plant, glass), light 0...15 "
			"(fast_physical and physical draw the nearest as lamps: 8 at "
			"most, within 8 cells of the camera), tint (set_voxels' tint: the type's palette). "
			"list_voxel_types lists them; set_voxels places them (one "
			"undo). put_texture uploads a square PNG (8...128 pixels a side, "
			"64 KiB), and its voxel argument makes a voxel type of yours wearing it.\n"
			"Or a recipe texture, seamless pixel art made of parameters (the "
			"editor's texture designer): put_texture's recipe, \"weave1:...\" "
			"or a table (list_textures: the presets' and the project's); a "
			"voxel type's texture, top and bottom take one too. A grass top on "
			"a dirt side: put_texture {\"name\": \"grass_top\", \"recipe\": "
			"\"weave1:00000g4l2936b99n4kgq97veq0mo1bsdefv00c1399f5aga3bl765\", "
			"\"voxel\": {\"name\": \"grassy\", \"face\": \"top\", \"texture\": "
			"\"weave1:00000g7akpb5if134kgq98qraegb2a9f2fv00dl399f5aga3bl5j5\"}}.\n"
			"\n## Shapes and effects off the grid\n"
			"kit/part: a box, wedge or sphere of any size and rotation, its "
			"color and material plain, metal, glass or glow (glow: unlit, "
			"bright, casting no light), or voxel: a voxel type's texture. "
			"kit/polygon: an extruded outline for side views, its points "
			"within 256 of its place (a skyline or ridge 512 wide in one "
			"piece); turned pitch 90 it lies flat, its points the world's x "
			"and z, its depth up: a top-down view's walls, edited in the plan "
			"view, or with floor on and collision off a floor patch (ice, mud) "
			"whose surface and friction a body meets under its feet; voxel wears a voxel type's textures, world-aligned so "
			"pieces side by side tile, the type's top as a band edge_depth "
			"cells deep along the edges facing up (color then unused, material "
			"kept). A grass-edged cliff: place kit/polygon with params "
			"{\"points\": [[-20, -6], [20, -6], [20, 2], [-20, 2]], \"voxel\": "
			"\"kit/grass\", \"edge_depth\": 0.25}; an uploaded texture through "
			"put_texture's voxel. kit/parallax: a side view's backdrop layer "
			"(follow, follow_y, repeat) for what is put under it, never met "
			"(above). kit/effect: "
			"particle bursts (count, shape, colors, speed, gravity, ttl, size) "
			"and a short light without shadow, on a signal or a world event "
			"(dig, place, hit, blast, respawn, pickup). Prefabs group parts "
			"and voxels as one.\n"
			"\n## Costs\n"
			"Every player's computer draws it, phones too. Light costs the "
			"most: physical's shadow map most, each voxel lamp and effect "
			"light (8 at once at most, never shadowed) more; fast_physical or "
			"cartoon for a big world. Particles: at most 1500 live per client. "
			"A big fog_end, a wide view and many parts cost frame time; fewer "
			"larger parts beat many small ones.\n";
	}

	ss_ Module::agent_guide(const ss_ &who, bool full)
	{
		static const size_t MAX_INSTRUCTIONS = 4000;
		// [SERVER_VERSION_SHOWN] the version first
		ss_ s = ss_("Buildat ")+BUILDAT_VERSION+" server. Kit runs on it: a game "
			"(the composition) its builders build together, live. You edit "
			"it as "+who+", with that "
			"account's rights; your edits are logged by that name, and undo "
			"takes back yours only (the last 50).\n"
			"- An entity has an id, a name, a place (x, y, z in cells, y up) "
			"and components; place makes one of a type, its first component. "
			"add_component adds more of the addable types. set_param sets "
			"their params, checked against the type's declaration "
			"(list_types with type: each param's type, default, min, max, "
			"choices; each input and output and what it does).\n"
			"- Links carry signals: each time a component's output fires, "
			"every input linked to it gets its value. The value types must "
			"be compatible (none, "
			"number, string, ...). get_links lists them, unlink removes one. "
			"to_name links by name, in the scene of whoever set it off (a "
			"root entity's signal reaches each scene's own).\n"
			"- Nothing runs while the round is Ended. start runs it (Play) "
			"with the players in it, edits still live; stop ends it and puts "
			"the world back at its start. Running: try_input sends an input as "
			"a link would; watch an entity to see its outputs fire; get_events "
			"reads both; get_log reads an entity's log; get_state, each "
			"component's state.\n"
			"- Prefabs place groups of entities and voxels as one "
			"(list_prefabs, place_prefab, scatter_prefab; save_prefab makes "
			"yours). Voxels: list_voxel_types, set_voxels, edit_voxels (a "
			"box), get_voxels; a heightmap's ground: edit_terrain, get_ground. "
			"batch: many edits, one undo, all or nothing. Sounds: list_sounds, "
			"put_sound; textures: list_textures, put_texture. show marks where you work for your builder. Scenes: get_state "
			"names them and yours (where you edit); switch_scene, new_scene, "
			"delete_scene. The app root (place's or set_parent's parent "
			"\"root\") holds what every scene shares: a game-wide lobby, its "
			"screens, the root types; they reach the player's scene by "
			"to_name links. "
			"move, rename, set_parent, duplicate, delete edit entities; "
			"get_goal_warnings checks kit/goal chains.\n"
			"- Custom types: put_type writes a type of this game's own, "
			"local/<name> (its description gives the file's format), live at once; "
			"edit_type changes a few lines; "
			"get_type reads a type's file (Kit's are examples), "
			"delete_type removes one. A movement of your own steps the "
			"players (kit/controls' movement): its events are its outputs, "
			"its client part's draw(s, node, yaw, p) draws them (the Crag Trial "
			"template's local/crag_bike). State with kept = true (best "
			"times) outlives Stop and restarts (a game session's its own); "
			"clear_kept clears it (with key one player's entry).\n"
			"- Work in small steps and read back: get_state (or list_types), "
			"then place, set_param, link, start, try_input, get_events, "
			"get_log, stop, fix, again. An edit's arguments are 4 KB at "
			"most. A refusal is a tool error saying why.\n"
			// [KIT_AGENT_NEXT_1] 2, 3b
			"- Make big changes in a draft (your own copy; publish or "
			"leave_draft), after a checkpoint of the start; playtest runs "
			"bots through it. get_session: how the builders played it "
			"(their marks first).\n"
			// [KIT_AGENT_VISUALS]
			"- The look: get_guide topic \"visuals\" first. "+ss_(has_view() ?
			"Look with get_view before and after a change; " :
			"You see no pixels: ")+"say what you set, never that a look "
			"improved unseen. set_comments leaves notes on an entity for the "
			"builders.\n"
			// (user, 2026-11-18: an agent linked the tag decided much better)
			// simplified: VERSION names the last cut, so a server built
			// between cuts is a little newer than its tag
			"- Buildat's source, for what the tools and this guide leave out "
			"(how a type or tool behaves, a limit, a refusal's reason): "
			"https://github.com/buildat-org/buildat/tree/v"+BUILDAT_VERSION+
			" (in builtin/kit: api.h the type API, types Kit's types, kit.cpp "
			"the server, client_lua the client).\n";
		// [KIT_SCENE_TREE] (get_guide's: the instructions are cut at 4000)
		if(full)
			// [KIT_API_1] (items 11 and 12, api.h's)
			s += "- Kit API 1: a game made with it keeps loading and playing "
				"the same way in every later Buildat. Promised: the game file's "
				"structure; each Kit type's params (defaults, meanings), inputs, "
				"outputs and state keys; the type API (c:, the handlers, the "
				"type fields, signal types); movements (s, i, p and w's 10 "
				"methods: cell, walk, move, ray, down, under, contacts, circle, "
				"segment, unbury); client parts' handlers, e and their kit's 19 "
				"names; jam1, blip1 and weave1. Kit only adds within API 1, a "
				"renamed thing keeping its old name. Not promised, changing in "
				"any release: what is marked experimental (generators, driving "
				"bots and kit/path, kit/parallax, touch_axes; publishing warns), "
				"kit.internal and w's other methods, the texts of refusals, "
				"errors, logs, these tools and this guide (never branch on an "
				"error's text), network protocols, per-run caps and rates (c:hurt "
				"16 a run, c:after 64, set_voxels 4096...: never rely on meeting "
				"one), and the editor's UI.\n"
				// [KIT_API_1] (decision 5) api.h's "Names"
				"- Names: a type table holds Kit's fields and handlers alone (a "
				"helper goes in a local); names starting kit_ are Kit's. Kit's "
				"own: a bool on from the start is enabled; inputs show/hide (UI), "
				"on/off (a switch), enable/disable (a behaviour); radius an "
				"area, range noticing, distance kept, reach an attack's; speed "
				"and top_speed m/s, other speeds relative; damage is type; read "
				"access is reads_*.\n"
				"- Scenes in a tree: a scene may sit under another "
				"(new_scene's parent, set_parent with a scene's id; get_state's "
				"scenes_under), a group (a hub or a menu, a real scene with its "
				"own World) and its tracks. Root types (kit/controls, the "
				"movement's, kit/game_rules, kit/environment, your own) are "
				"looked up from a player's scene up, the nearest copy (placed on "
				"a scene) winning, the root's last; the inventory's size, "
				"kit/player_state and the types on every player stay game-wide. "
				"A kit/ui_scene_list or kit/arena (maps \"*\") lists the listed "
				"scenes right under its scene (if none are there: all). A scene "
				"with scenes under it cannot be removed. export_scene takes the scenes "
				"under it, and the rules it has from above. A new scene is empty "
				"(no ground: its players held still until it has ground or a "
				"spawner of players).\n"
				// [KIT_GENERATORS] (4z37f)
				"- Generators (experimental: outside Kit API 1, they may change "
				"in any release; publishing warns): a type with on_build(c) builds its own children "
				"from its params (a track, a maze, scatter): c:child{type, name, "
				"pos (its frame's), yaw, pitch, params, parent} -> a number, "
				"c:link(child, output, to, input) (to: a child's number, 0 the "
				"generator, {id = n} an entity of the scene's), c:voxel_box{...}; "
				"c.entities, the scene's other entities ({id, name, types, pos, "
				"yaw}), to avoid or decorate; c.move_lib, move.lua's library; its "
				"type's children = n caps them (63 by default, 1023 at most); an error() "
				"refuses the run, its text the reason. get_state's generators "
				"lists them and their last run (children, kept, gone, its c:log "
				"lines, or why refused). run_generator (or a param's set_param) "
				"builds it again: what it made last time replaced, hand-placed "
				"entities kept, one undo. A \"points\" param with values = {{name, "
				"min, max, default}...} has more numbers per point ([x, z, r]: a "
				"track's corners, level = true: the frame's x and z, dragged in "
				"the plan view). In play c:generate(id, {seed = n}) (a generator it "
				"reaches) builds it live for the round: a new layout, nothing "
				"saved, the authored one back at stop. Brimstone Speedway's "
				"local/brim_yard is one.\n"
				// [KIT_BOT_DRIVE] (4z37i (4))
				"- Driving bots (experimental, as generators: kit/bot's drive, "
				"skill and ask, kit/path, a type's c:drive, c.body and c.path; a "
				"kit/bot walking the goals is Kit API 1's): a kit/bot with drive = true (the prefab "
				"kit/bot_driver) drives the players' movement (the scene's "
				"kit/controls movement: a race's car) along a kit/path (its "
				"path param, else the scene's first; a loop through its points, "
				"a racing line; local/brim_yard makes one), braking for the "
				"bends ahead and backing off when stuck. It is a player to the "
				"game: \"bot:<id>\" in c.players, zones, c:speed, c:body_var and "
				"the movement's events. Its one knob is skill (0...100 %, "
				"default 60: how near the line, how late it brakes, how fast): "
				"the bot's skill param or input (try_input on the bot, value a "
				"number), or its Add bot dialog. Players add them as in CTF: a "
				"kit/spawner of the prefab and kit/pause_menu_actions linked to "
				"its spawn and clear (try_input on the spawner as an agent). "
				"Brimstone Speedway's race puts them on its grid.\n"
				// [KIT_ROOT_EDIT]
				"- The app root: a game of several tracks (Crag Trial's "
				"template) has its kit/lobby and its screens there (place or "
				"set_parent with parent \"root\"; a kit/ui_panel with "
				"lobby_screen naming it and to \"player\", a kit/ui_scene_list "
				"under it linked picked -> the lobby's play), and the lobby's "
				"entered linked by to_name to each scene's \"the run\": a pick "
				"takes the player to that scene and starts its run. A lobby in "
				"a scene is that scene's alone. Links by id from the root reach "
				"the entity they name whoever set them off. get_state marks the "
				"root's (app_root; scene \"\" lists them); any scene's edits "
				"reach them.\n"
				// [KIT_MUTE_BUTTON]
				"- A mute button: place the prefab kit/mute_button (a "
				"kit/ui_button of action \"mute\", top right; set_parent it "
				"into a lobby screen). It mutes and unmutes the player's own "
				"client, its text Sound on or Sound off.\n"
				// [KIT_PIECES]
				"- Boards and pieces (checkers, a hex board, tiles) need no "
				"code: kit/board on the table's entity (grid, setup \"1b1b1b1b/"
				"b1b1b1b1/...\", who, landing), under it one entity a kind of "
				"piece with kit/piece (key its letter in setup, side its "
				"seat's number, any look, not drawn itself in play) and "
				"kit/spots for places beside the cells; kit/table there for "
				"seats and turns; frame it with kit/controls (body false for "
				"a game of the board alone). Rules: your own type there with "
				"spots_for(c, piece, by) -> {\"x,y\"...} (lit, bots move by "
				"it) or may_move(c, m, by) -> false, why, the board as "
				"c.board (b:at(x, y), b:spot, b:near, b:lines, b:move, b:take, "
				"b:flip...), its moved, taken... as your inputs (api.h's "
				"[KIT_PIECE_RULES]). Play it: play_input's tap or drag, or "
				"try_input move {piece = \"3,2\", to = \"4,3\"}.\n"
				// [KIT_TABLE]
				"- Board and card games: kit/table keeps seats and turns (mode "
				"all: everyone acts each round; order: a turn each; free: "
				"every seat plays its rounds at its own pace, or your rules "
				"pick who acts by c:send(c.id, \"act\", ...): a by, a list, "
				"\"all\", nil for nobody, or {who =, except = a by, limit = "
				"seconds}, for an auction or an answer to a move, all_done as "
				"they are done; to pick from the start, do it on began; param "
				"order: seated by join, random or name), its children the seat entities "
				"(seat_type: only those with a component of that type, so a "
				"deck or dice under it are no seats); your rules type goes on "
				"the table's entity (add_component): it gets the table's "
				"outputs as its own inputs, no links (began {{by, name, seat, "
				"entity}...}, round n, turn by, all_done, timeout by: make "
				"that seat's move, ended \"over\" or \"stopped\"; act on "
				"turn's and timeout's value, as they are by \"app\" for a "
				"seat whose player is not here), sends c:send(c.id, \"done\", "
				"nil, by) when a player's move is made, next (a seated by: "
				"the next turn theirs, a trick's winner leading) and stop "
				"\"over\" when the game is won, and its client part reads "
				"e.state.seats ({by, name, seat, state: acting, waiting, done, "
				"away, gone, watching}), phase, round and turn. Link the "
				"table's outputs by id (a name link is dropped: they are by "
				"\"app\"): its frame to kit/controls' frame for each player's "
				"camera on their seat (follow own) or everyone's on the acting "
				"one (turn); a button's pressed to its start. The others' "
				"boards small: a kit/ui_view (bottom_right) with target the "
				"table's entity frames all its seats in its box as the "
				"camera would (drawn at most fps times a second, no shadows; "
				"its input target, an entity id or 0, the sender's own); the "
				"framed board leaves its corner free. Tables in a world one "
				"walks in (first_person, chase), several at once: the table's "
				"param who \"chairs\", order \"chair\" and a kit/seat on each "
				"child to sit on (at the floor, facing +z of its yaw to the "
				"table; its own frame param for a view of that seat's board; "
				"pitch 30 under a low ceiling, else the view is over it): "
				"using a chair joins that table alone, its view and cursor on "
				"it, F or Exit gets up (left; sitting down again is back). The "
				"same prefab is a whole game with kit/controls' body false "
				"and frame linked. A kit/seat under no table, on nothing "
				"that moves, is a bench.\n"
				// [KIT_AGENT_FEEDBACK_1117]
				"- In a type's Lua: c:params_of(type) reads the params of the "
				"same entity's component of that type (a polygon's points), "
				"current at each run: no copy of them kept, no on_params for "
				"it. A zone = \"look\" type meets bodies by the entity's own look "
				"(a spike hazard: a component with zone = \"look\" on the "
				"spikes' kit/polygon, reacting in on_enter; under a kit/parallax "
				"layer never met), a movement's s.spheres meet zones as its "
				"wheels and head (local/crag_bike's). A kit/polygon's surface "
				"(a tag) and friction reach a movement's step in what it hits "
				"(w:circle's info.surface): a step can crash on \"spikes\" "
				"itself, at once on the client too. Out of play (dead and "
				"waiting, a kit/lobby's lobby or result) a step's i.out_of_play "
				"is true (its keys none): a bike's step can hold it still under its result "
				"card. c:body_var(by, key, value) sets s.vars.<key> on a player's "
				"body (16 keys of 32 characters, a number, boolean or string of "
				"64 bytes; nil clears; until Stop or the body goes, kept over a "
				"teleport): its step reads it on the server and in the client's "
				"prediction alike (the client re-steps with the server's), so "
				"local/crag_bike holds itself on the finish line (a kit/polygon "
				"surface \"finish\") while crag_run's finish_open, set with the "
				"last gem: no freeze from the server, no rewind (simplified: a "
				"value set under a round trip before it is needed still rewinds). "
				"c:body_var(by, key, value, {public = true}): also in every "
				"client's draw (s.vars, the other riders' too; sent as it "
				"changes): a rider's style or paint. "
				"The lobby's keep_own_body keeps the player's own body "
				"drawn for them, the camera on it, hidden from the others. "
				"A client part's on_enter(e) and on_leave(e) run on the "
				"player's own client as their predicted body meets the zone "
				"(the server's shapes), a round trip before the server's "
				"on_enter: animate there (e:predict), decide on the server. "
				"c.players (reads_players = true) lists every "
				"scene's players, each p.scene theirs and p.away true outside the "
				"component's own scene: a scene's run or HUD keeps to those not p.away. "
				"State per_player = true is a table by `by` (\"player:<id>\"): "
				"for by, v in pairs(c.state.<key>) lists it, c.state.<key>[by] = "
				"nil clears one; a body's entry is dropped when the body goes "
				"(play_leave, a guest leaving, a bot removed).\n"
				// [KIT_CLIENT_REACT] (2), (3), (4)
				"- A type's client part (put_type's client) runs on each client, "
				"in its sandbox. Its handlers get e: e.id, e.node (its "
				"replicated node: children and components of your own under "
				"it), e.state (the shared state), e:shown(key) (as drawn: a "
				"per_player state this player's own), e:predict(key, v, secs) "
				"(shown so at once, a per_player state too, till the server's "
				"value changes or secs, 1, pass; no on_state for it nor for its "
				"end: draw again yourself), "
				"e.mine, e.you, e:near(d), e:log(text) (that client's own log, "
				"not get_log), e:frame_box and e:view_area (a board's framing, "
				"below). local kit = require(\"buildat/module/kit\") has "
				"19 names: shared, pointed, use, body_state, body_pos, seated, "
				"shake, effect, mark, clear_marks, ui_keys, press_action, "
				"key_down, key_name, key_text, material, report, shapes and "
				"text (any other is nil; "
				"kit.internal, the whole client module, is outside Kit API 1 "
				"and may change in any release). "
				"kit.shared is one table all client parts on that client share "
				"(by convention keyed by your type's name; a part's reload, a "
				"scene switch, Play and Stop keep it; clear your keys in "
				"on_remove), kit.body_state() is this client's predicted body. "
				// [RACER_FEEL] (2), (3)
				"From a handler or a movement's draw(s, node, yaw, p), on that client "
				"alone, at once: kit.shake(amount) shakes the camera (0 to 5, "
				"decaying at kit/controls' shake_decay; a crash felt the frame "
				"it is predicted); kit.effect{at = {x, y, z}, count, ...} a "
				"burst of c:effect's particles (its particle fields, clamped "
				"the same; keep a description fixed, vary at, dir and count; "
				"64 bursts live and 240 a second from all parts, the rest "
				"dropped: a stream is a small count every 0.1 s, ttl under 1 s); "
				"kit.mark{at = {x, y, z}, yaw, size, color, alpha} a flat quad on the "
				"ground (a tyre's mark: size {across, along} m, yaw as s.yaw, "
				"0.02 m above y; the newest 1024 kept, shown within 0.1 s; ~60 "
				"us each: one a wheel every metre or so, not every frame), "
				"kit.clear_marks() takes them away. "
				// [KIT_REPORT] [KIT_PART_FLAT]
				"A board the part draws: kit.shapes(node, list[, {lit = true}]) "
				"makes a node of yours one flat drawable (each call replaces it), "
				"in its frame: {pts = {{x, z}...}} a convex polygon, {at = {x, z}, "
				"r, sides = 6, angle = 0} a regular one, {tris = {{x, z}...}} "
				"triangles, each with y and color \"#rrggbb\", unlit (as given "
				"under any lighting), two-sided; "
				"kit.text(node, str, {at = {x, y, z}, size (m), color, align, "
				"valign, face = \"up\"|\"camera\"}) a text node under it. "
				"on_click(e, hit): a click or tap in play that no usable entity "
				"or nearer voxel takes, hit.at where it meets the plane through "
				"e.node square to its up, in e.node's frame (a turned board too); "
				"return true to take it. Dragging (a piece, a swipe): "
				"on_press(e, hit), the button or finger going down, asked before "
				"on_click by the same rules; return true and the part has the "
				"pointer till it lifts, the camera still: on_drag(e, hit) as it "
				"moves, once past a tap's 8 pixels, on_release(e, hit) at the "
				"end, with hit.from (where it began, as hit.at), hit.secs (since "
				"then), hit.moved (false: a tap) and hit.cancelled (a second "
				"finger, a menu, the round stopping: put the piece back). A press "
				"it takes is no on_click; one it does not is, as without "
				"on_press. hit.at goes on past the board's edge. A swipe: "
				"hit.moved and hit.secs under 0.3 or so. Report at on_release, "
				"not each on_drag. A type's use_when = \"<state>\": while that "
				"state is false (a per_player one: that player's own) a click "
				"goes through its entity. "
				"kit.report(value) from a handler (a "
				"number, string, bool or table, 1 KB of JSON at most) runs the "
				"server type's on_report(c, by, value): by the sender, a player "
				"of the running round (a lobby's too); within their actions' 20 "
				"a second (a burst of 40, shared with uses), the rest dropped. "
				"The value is a player's: check it as input (a handler past its "
				"budget on it is disabled for everyone). The shapes' material "
				"is shared. A board game needs no cell entities and no raw "
				"packets. "
				// [KIT_STILL_FRAMES]
				"on_update(e, dt) returns when it wants its next frame: false, "
				"nothing it draws moves; a number, in so many seconds (a blink, "
				"a count's tenth); nothing, each frame. Where no body walks "
				"(kit/controls' body = false, a full screen, Ended) a client "
				"draws only when something changes (input, a state, a handler of "
				"the part, anything moving), so a board's part returns false "
				"once its tween is done, or a phone draws the same picture 60 "
				"times a second. After a still stretch dt is a frame's: count "
				"time by buildat.get_time_us(). A movement's draw answers alike. "
				// [KIT_PART_FRAME]
				"A board laid out by the screen's shape sets the box "
				"kit/controls' frame fits for it: e:frame_box({x0, y0, z0, x1, "
				"y1, z1}) in e.node's frame (nil: its look or drawing again; "
				"frame_margin still added), from magic.ui.root's width / height "
				"as that changes: local hx = hz * width / height, box {-hx, 0, "
				"-hz, hx, 0, hz}; on_add forgets the last ratio (e.ratio = nil): "
				"put_type again takes the box away, e's own fields stay. "
				"e:view_area() is what the camera shows now of "
				"e.node's plane y = 0 (x0, z0, x1, z1 and the four corners "
				"[1]...[4] as {x, z}; nil: the plane not across the view), "
				"e:view_area(true) the part the HUD leaves: read it, do not size "
				"the box by it. "
				"Urho3D: require(\"buildat/extension/urho3d\"), the sandbox's "
				"classes; change only what you made under e.node, never Kit's "
				"own nodes. Refused: node:GetScene(), a global set in a handler "
				"(locals of the part's file, fields on e or kit.shared instead). "
				"A handler that errs is switched off "
				"for that part on that entity on that client; its first failure "
				"there is in the entity's get_log and the builders' Log (\"the "
				"client part of <type>: <handler> failed on <player>'s client: "
				"<error>\"; before your body plays, the server's camera's: "
				"\"failed on the server's camera\").\n"
				// [KIT_AGENT_NEXT_1]
				"- Play it yourself: play_join gives you a body in your scene "
				"(the round Running), a guest's, by the server's camera; "
				"play_input runs up to 16 steps in order: keys or the game's "
				"actions held for up to 4 s (looking, jumping, using an entity "
				"first), a button on its screen pressed (Play in a lobby), "
				"a tap or a drag at a pixel of its screen (buttons, client parts, "
				"usable entities), try_input as your body, a wait, a picture of its screen (two "
				"with a wait between catch a fade or a pop); it answers where "
				"the body went, its state (health, score, inventory) and what "
				"entities emitted meanwhile (an output emitted again is one "
				"entry with its count; mute leaves a busy one out), the "
				"pictures in step order; play_leave ends it. "
				"Walk into what you built and read what fired. try_input as "
				"\"me\" sends as your body, as a player's name as theirs. The "
				"body is a player's (its by \"player:<id>\") and its client "
				"predicts it as a player's does: per_player state, client "
				"parts and the movement's draw run there as for a player. "
				"play_join names it (\"Your body is player:<id>\"): per_player "
				"state is keyed by that by, not by the body's name "
				"(\"<account>'s agent\") nor a draft's session.by. "
				// [KIT_AGENT_SECOND_PLAYER]
				"A game for several (a board game's seats, a kit/table) alone: "
				"play_join, then play_join with body: 2 (to 4); "
				"body in play_input and try_input says who moves (1 "
				"unless given); each has its own by, per_player state and "
				"screen. The one that does not move stands still (no keys, no "
				"physics), and all must be in one scene to change between them.\n"
				// [KIT_AGENT_FEEDBACK_1117] 11
				"- get_history: who changed what and when, since a time.\n"
				// [KIT_AGENT_NEXT_2]
				"- Building in bulk: edit_voxels works on a box of up to 64 a "
				"side (fill, hollow, clear, replace, copy into your clipboard, "
				"paste and move, turned in steps of 90 degrees), edit_terrain on a heightmap's "
				"rectangle of up to 256 a side, scatter_prefab places up to 64 "
				"copies of a prefab over an area or along a path, each on the "
				"ground; batch runs up to 64 edits as one (place, set_param, "
				"link, ..., the voxel and terrain tools; {\"id_of\": k} the id op "
				"k made), all refused if one is. Each is one undo. Read the "
				"result back (get_voxels, get_ground, get_state). show draws a "
				"marker (a post, a box, entities outlined, a label) in your "
				"builder's own client, in play too, to point at what you made "
				"or ask about; it goes when you leave. put_sound makes a sound "
				"as the editor's sound designer does (blip1, sfxr's parameters "
				"by name), named by a type's sound parameter; list_sounds lists "
				"them and reads one back as a table.\n"
				// [KIT_AGENT_NEXT_1] 2, 3b
				"- Your sandbox. draft moves you into your own copy of the game's "
				"start (the editor's Draft), running; your edits, start "
				"and stop (there: its round from its start again), get_view and "
				"playtest go there, the main round left as it is, and get_state's "
				"session says where you are. diff lists what you changed against "
				"the start; publish writes it into the start (refused with goal "
				"warnings unless anyway); leave_draft drops it. It ends after 5 "
				"minutes without a call of yours. checkpoint keeps the start "
				"under a name (at most 16 and 32 MiB a game) with the game's own "
				"types, prefabs, items, sounds and voxel types, so rules and "
				"layout go back together; list_checkpoints lists "
				"them, diff with checkpoint compares one with the start now, "
				"restore_checkpoint puts one back (in the main round, Stopped; "
				"the start before kept as \"before restore <name>\"). playtest "
				"runs 1 to 8 bots (kit/bot: they do the kit/goal chain a "
				"player would) through your draft for up to 120 s, then puts it "
				"back at its start; playtest_report says each one's finish time "
				"or where it is, its deaths and their causes, where bots got "
				"stuck, and the goal warnings. A course a bot cannot finish is "
				"often one a player cannot either.\n";
		std::map<ss_, sv_<ss_>> groups;
		for(const ss_ &t : m_palette){
			const ss_ g = jstr(m_types[t].decl.get("about"), "group");
			groups[g.empty() ? "Other" : g].push_back(t);
		}
		s += full ? "\nThe types by group:\n" : "\nThe types by group, "
				"kit/ left out (get_guide: each one's inputs, outputs and "
				"params):\n";
		auto ports = [](const sm_<ss_, ss_> &typed){
			ss_ r;
			for(auto &x : typed)
				r += (r.empty() ? "" : ", ")+x.first+(x.second != "none" ?
						" ("+x.second+")" : ss_());
			return r;
		};
		for(auto &g : groups){
			if(!full){
				ss_ line = g.first+":";
				for(const ss_ &t : g.second)
					line += " "+(t.rfind("kit/", 0) == 0 ? t.substr(4) : t);
				line += "\n";
				if(s.size() + line.size() > MAX_INSTRUCTIONS - 40)
					return s+"... (get_guide lists them all)\n";
				s += line;
				continue;
			}
			s += "## "+g.first+"\n";
			for(const ss_ &t : g.second){
				const Type &ty = m_types[t];
				ss_ params;
				const json::Value &ps = ty.decl.get("params");
				for(json::Iterator it(ps); ps.is_object() && it; ++it)
					params += (params.empty() ? "" : ", ")+it.key();
				s += "- "+t+(addable(t) ? " (addable)" : "")+
						(m_local_types.count(t) ? " (custom)" : "")+
						// [KIT_API_1] (item 10)
						(ty.decl.get("experimental").is_true() ?
						" (experimental)" : "")+": "+
						jstr(ty.decl.get("about"), "what");
				for(auto &k : {std::make_pair(" In: ", ports(ty.in_types)),
						std::make_pair(" Out: ", ports(ty.out_types)),
						std::make_pair(" Params: ", params)})
					if(!k.second.empty())
						s += k.first+k.second+".";
				s += "\n";
			}
		}
		return s;
	}
// vim: set noet ts=4 sw=4:
