// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's building: entities made and removed in play; prefabs (checks,
// voxels, placing, groups, saving, renames); generators, builds and
// rebuilds.
// Included by kit_build.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// ---- Entities made and removed in play ([KIT] stage 4d)

	// The entities an instance reaches: its own, its links' ends, those its
	// entity parameters name, the copies it made, the player who set the
	// run off, every player for a type that reads them (`reads_players`), and
	// [KIT_PANEL_PARENT] the panel it is in
	std::set<uint64_t> Module::reach(const Entity &e, size_t comp, const ss_ &by)
	{
		std::set<uint64_t> r;
		r.insert(e.id);
		if(comp >= e.comps.size())
			return r;
		if(const uint64_t pn = panel_of(e))
			r.insert(pn);
		const Instance &in = e.comps[comp];
		for(const Link &l : in.links)
			r.insert(l.to);
		const json::Value &decl = m_types[in.type].decl.get("params");
		if(decl.is_object())
			for(json::Iterator it(decl); it; ++it){
				const json::Value &v = in.params.get(it.key());
				if(jstr(*it, "type") == "entity" && v.is_number() &&
						v.as_number() >= 2)
					r.insert((uint64_t)v.as_number());
			}
		for(auto &p : m_entities)
			if(p.second.made && p.second.maker == e.id &&
					p.second.maker_comp == comp)
				r.insert(p.first);
		const uint64_t pid = actor_id(by);
		if(pid)
			r.insert(pid);
		if(m_types[in.type].players){
			for(auto &p : m_players)
				r.insert(p.second);
			// [KIT_GUIDE_BOTS_2]
			for(auto &p : m_entities)
				if(p.second.has_pos && is_bot(p.second))
					r.insert(p.first);
		}
		if(m_types[in.type].teams)
			for(uint64_t tid : teams_of(e))
				r.insert(tid);
		// [CRAG_BEST_RESET]
		if(m_types[in.type].linked_in)
			for(auto &p : linked_in(e.id))
				r.insert(p.second.begin(), p.second.end());
		// [KIT_TABLE]
		if(m_types[in.type].reads_children)
			for(auto &p : m_entities)
				if(p.second.parent == e.id && p.first != e.id)
					r.insert(p.first);
		return r;
	}

	// [CRAG_BEST_RESET] The entities with a link to an entity, by the input
	// it goes to
	// ([KIT_SCENE_PACKAGES] and one by its name, which may reach it: a
	// hub's lobby linked to each track's run)
	sm_<ss_, std::set<uint64_t>> Module::linked_in(uint64_t id)
	{
		sm_<ss_, std::set<uint64_t>> r;
		auto self = m_entities.find(id);
		ss_ name;
		if(self != m_entities.end() && self->second.kind.empty() &&
				scene_of(self->second))
			name = self->second.name;
		for(auto &p : m_entities)
			for(const Instance &li : p.second.comps)
				for(const Link &l : li.links)
					if(l.to == id || (!name.empty() && l.name == name))
						r[l.input].insert(p.first);
		return r;
	}

	// [KIT_MINIGAMES_FIX] The teams a `reads_teams = true` type reads: those in
	// its scene, and of those the ones under its own parent when there are
	// any (a placed prefab's own)
	// [KIT_CTF] A `next_map` scene in its state (kit/arena's next round's,
	// of its `maps`): that scene's teams
	sv_<uint64_t> Module::teams_of(const Entity &e)
	{
		ss_ scene;
		scene_of(e, &scene);
		for(const Instance &in : e.comps)
			if(m_types[in.type].teams && m_host.scenes.count(
					jstr(in.state, "next_map")))
				scene = jstr(in.state, "next_map");
		// [KIT_MAP_ROTATION] Its round's: the map picked for it
		const GameSession *gs = active_session();
		if(gs && gs->maker == e.id && !gs->map.empty())
			scene = gs->map;
		sv_<uint64_t> all, sib;
		for(auto &p : m_entities){
			bool team = false;
			for(const Instance &ti : p.second.comps)
				team = team || m_types[ti.type].team;
			ss_ ts;
			if(!team || !scene_of(p.second, &ts) || ts != scene)
				continue;
			all.push_back(p.first);
			if(p.second.parent == e.parent)
				sib.push_back(p.first);
		}
		return sib.empty() ? all : sib;
	}

	// An entity and every entity under it, parents first; empty past
	// MAX_PREFAB of them
	// A copy an instance made, by its first entity: not under another of
	// its copies' entities, nor a prefab copy's later member
	bool Module::made_head(const Entity &x, uint64_t maker, size_t comp)
	{
		if(!x.made || x.maker != maker || x.maker_comp != comp)
			return false;
		auto par = m_entities.find(x.parent);
		if(par != m_entities.end() && par->second.made &&
				par->second.maker == maker && par->second.maker_comp == comp)
			return false;
		const int64_t copy = json::jint(x.prefab, "copy", 0);
		return !copy || copy == (int64_t)x.id;
	}

	sv_<uint64_t> Module::group_of(uint64_t id, size_t max)
	{
		sv_<uint64_t> g;
		if(!m_entities.count(id))
			return g;
		g.push_back(id);
		for(size_t i = 0; i < g.size(); i++){
			for(auto &p : m_entities)
				if(p.second.parent == g[i] && p.first != g[i])
					g.push_back(p.first);
			if(g.size() > max)
				return sv_<uint64_t>();
		}
		return g;
	}

	// What an instance may copy (c:spawn): a prefab its parameters name
	// ("prefab:<name>"), and an entity it reaches that is no scene, app or
	// player ("entity:<id>"), each with how many entities a copy makes
	std::map<ss_, size_t> Module::copy_sizes(const Entity &e, size_t comp)
	{
		std::map<ss_, size_t> out;
		if(comp >= e.comps.size())
			return out;
		const Instance &in = e.comps[comp];
		const json::Value &decl = m_types[in.type].decl.get("params");
		if(decl.is_object())
			for(json::Iterator it(decl); it; ++it){
				if(jstr(*it, "type") != "prefab")
					continue;
				const ss_ n = jstr(in.params, it.key().c_str());
				const json::Value *pf = n.empty() ? nullptr : prefab(n);
				// [KIT_AIRSHIPS] one with voxels: a free copy, its root first
				if(pf)
					out["prefab:"+n] = pf->get("entities").size() +
							(pf->get("voxels").is_object() ? 1 : 0);
			}
		for(uint64_t id : reach(e, comp, "")){
			auto it = m_entities.find(id);
			// [KIT_TABLE] nor a child reads_children reaches (counted each
			// run, a table's seats and pieces)
			if(it == m_entities.end() || !it->second.kind.empty() ||
					(m_types[in.type].reads_children &&
					it->second.parent == e.id))
				continue;
			const size_t n = group_of(id).size();
			if(n)
				out["entity:"+itos(id)] = n;
		}
		return out;
	}

	size_t Module::made_count()
	{
		size_t n = 0;
		for(auto &p : m_entities)
			n += p.second.made ? 1 : 0;
		return n;
	}

	// [KIT_AIRSHIPS] A free copy's root row, as place_prefab's "free": kit/prefab_copy
	// and the prefab's "root" components ({"root": {"components": [{"type",
	// "params"}...]}}: what a copy's root carries, a movement, a hull), at base
	json::Value Module::free_root_row(const json::Value &pf, const ss_ &name, uint64_t id,
			uint64_t parent, const double base[3])
	{
		json::Value row = json::object(), comps = json::array(), comp = json::object(),
				ps = json::object(), pi = json::object(), pos = json::array();
		row.set("id", (int64_t)id);
		row.set("parent", (int64_t)parent);
		row.set("name", name.substr(name.find('/') + 1)+" "+itos(id));
		pi.set("of", name);
		pi.set("version", json::jint(pf, "version", 1));
		pi.set("voxels", voxels_version(pf));
		row.set("prefab", pi);
		for(int k = 0; k < 3; k++)
			pos.append(grid(base[k]));
		row.set("pos", pos);
		comp.set("type", PREFAB_ROOT);
		ps.set("mode", "free");
		comp.set("params", ps);
		comps.append(comp);
		root_components(pf, comps);
		row.set("components", comps);
		return row;
	}

	// The prefab's root components appended to a copy root's
	void Module::root_components(const json::Value &pf, json::Value &comps)
	{
		const json::Value &rc = pf.get("root").get("components");
		for(unsigned i = 0; i < rc.size(); i++){
			json::Value c = json::object();
			c.set("type", full_type(jstr(rc.at(i), "type")));
			c.set("params", rc.at(i).get("params").is_object() ?
					rc.at(i).get("params").deepcopy() : json::object());
			c.set("links", json::array());
			comps.append(c);
		}
	}

	// c:spawn {ref, pos, id}: a copy of a prefab or of an entity the
	// instance reaches (it and what is under it), in its scene at pos (its
	// own position if none), ids from id. Play state: a game change, or a
	// build of the player who set the run off for a type with `builds`
	// ("Always keep builds": the start's at once). Each instance's
	// on_start runs
	void Module::spawn(uint64_t maker, size_t comp, const ss_ &by, const json::Value &s)
	{
		Entity &e = m_entities[maker];
		const ss_ ref = jstr_at(s, 0);
		auto refuse = [&](const ss_ &why){
			log_w(MODULE, "Entity %s: a copy of %s refused: %s",
					cs(itos(maker)), cs(ref.substr(0, 140)), cs(why));
			add_log(maker, "a copy of "+ref.substr(0, 140)+" refused: "+why);
		};
		if(comp >= e.comps.size())
			return;
		const auto sizes = copy_sizes(e, comp);
		auto si = sizes.find(ref);
		if(si == sizes.end())
			return refuse("not one it reaches");
		if(made_count() + si->second > MAX_MADE ||
				m_entities.size() + si->second > MAX_ENTITIES)
			return refuse("the round has made "+itos(MAX_MADE)+" entities");
		json::Value pf;
		ss_ name;
		double base[3] = {0, 0, 0};
		if(ref.compare(0, 7, "prefab:") == 0){
			name = ref.substr(7);
			pf = prefab(name)->deepcopy();
		} else {
			const sv_<uint64_t> g = group_of(strtoull(ref.c_str() + 7,
					nullptr, 10));
			first_place(g, base);
			pf = group_prefab(g, base);
		}
		const json::Value &pos = s.at(1u);
		if(pos_ok(pos)){
			for(unsigned k = 0; k < 3; k++)
				base[k] = pos.at(k).as_number();
		} else if(e.has_pos){
			world_of(e, base);
		} else {
			return refuse("no position: its own, or pos");
		}
		ss_ scene;
		scene_of(e, &scene);
		const uint64_t sc = scene_entity(scene);
		if(!sc)
			return refuse("it is in no scene");
		const uint64_t first = s.at(2u).is_number() ?
				(uint64_t)std::max(0.0, s.at(2u).as_number()) : 0;
		if(first < m_next_id)
			return refuse("its ids are taken");
		sv_<json::Value> rows;
		// [KIT_AIRSHIPS] A prefab with voxels: a free copy as the editor's "Place
		// free" makes, its root (kit/prefab_copy free, the prefab's root components)
		// at pos and its members under it, its voxels a free object
		const bool free = !name.empty() && pf.get("voxels").is_object();
		if(free){
			rows.push_back(free_root_row(pf, name, first, sc, base));
			const double zero[3] = {0, 0, 0};
			instantiate(pf, "", first, zero, first + 1, rows);
		} else {
			instantiate(pf, name, sc, base, first, rows);
		}
		m_next_id = first + rows.size();
		const Type &t = m_types[e.comps[comp].type];
		const uint64_t pid = player_id(by);
		const char origin = t.builds && pid ? 'b' : 'g';
		const bool keep = origin == 'b' && always_keep();
		for(const json::Value &row : rows)
			m_pending_ids.insert((uint64_t)json::jint(row, "id", 0));
		sv_<uint64_t> made;
		for(const json::Value &row : rows){
			Entity n;
			ss_ why;
			if(!entity_from_json(row, n, why) || m_entities.count(n.id) ||
					(!m_entities.count(n.parent) &&
					!m_pending_ids.count(n.parent))){
				refuse("a member does not load: "+why);
				continue;
			}
			if(!keep){
				n.made = origin;
				n.made_by = origin == 'b' ? m_entities[pid].name : "";
				n.maker = maker;
				n.maker_comp = comp;
			}
			// [KIT_GUIDE_BOTS_2] a bot made: Kit's player types on it
			bot_player_types(n);
			m_entities[n.id] = n;
			scene_moved();
			made.push_back(n.id);
		}
		m_pending_ids.clear();
		for(uint64_t id : made){
			Entity &n = m_entities[id];
			// Its state its types' defaults, as a new entity's
			for(Instance &in : n.comps){
				in.state = json::object();
				state_defaults(in);
			}
			if(wants_node(n))
				make_node(n);
			for(size_t i = 0; i < n.comps.size(); i++){
				Run r;
				r.entity = id;
				r.comp = i;
				r.handler = "on_start";
				r.by = by;
				queue_run(r);
			}
		}
		if(keep)
			m_store->set("authored", authored_json().stringify());
		m_runtime_dirty = true;
		if(free)
			sync_free_objects();
		ss_ ids;
		for(uint64_t id : made)
			ids += (ids.empty() ? "" : ",")+itos(id);
		log_i(MODULE, "Entity %s made a copy of %s: %s (%s)", cs(itos(maker)),
				cs(ref), cs(ids), keep ? "a build, kept as made" :
				origin == 'b' ? cs("a build of "+m_entities[pid].name) :
				"a game change");
		add_log(maker, "made a copy of "+ref+": "+ids);
		if(!made.empty())
			for(auto &p : m_peers)
				if(p.second.editing)
					send_state(p.first);
	}

	// [KIT_GENERATORS] (4z37f) c:generate(id, params) in play: generator id
	// (one the instance reaches) built again live, params over its own (a
	// seed: a new layout each round): what it built (its authored children,
	// or an earlier live run's, with what is under them) out of the round
	// as c:remove takes them (an authored one back at Stop), the build's new
	// children made in play under it (gone at Stop); nothing saved.
	// simplified: a live build writes no voxels; a persistent world has no
	// rounds to undo it, so it is refused there
	void Module::live_generate(uint64_t maker, size_t comp, const ss_ &by,
			const json::Value &s)
	{
		const uint64_t id = s.at(0u).is_number() ?
				(uint64_t)std::max(0.0, s.at(0u).as_number()) : 0;
		auto refuse = [&](const ss_ &why){
			log_w(MODULE, "Entity %s: generate %s refused: %s", cs(itos(maker)),
					cs(itos(id)), cs(why));
			add_log(maker, "generate "+itos(id)+" refused: "+why);
		};
		auto mi = m_entities.find(maker);
		if(mi == m_entities.end() || comp >= mi->second.comps.size())
			return;
		if(!m_session.running || m_host.persistent)
			return refuse(m_host.persistent ? "a persistent world has no rounds" :
					"the round is not Running");
		auto gi = m_entities.find(id);
		if(gi == m_entities.end() || !reach(mi->second, comp, by).count(id))
			return refuse("not one it reaches");
		Entity g = gi->second;
		size_t ci = g.comps.size();
		for(size_t i = 0; i < g.comps.size() && ci == g.comps.size(); i++)
			if(m_types[g.comps[i].type].handlers.count("on_build"))
				ci = i;
		if(ci == g.comps.size())
			return refuse("it is not a generator");
		g.comps[ci].params = g.comps[ci].params.deepcopy();
		const json::Value ps = s.at(1u).is_object() ? s.at(1u) : json::object();
		for(json::Iterator it(ps); it; ++it){
			const json::Value &decl = m_types[g.comps[ci].type].decl.get("params").
					get(it.key());
			const ss_ bad = !decl.is_object() ? ss_("no parameter of it") :
					check_set_param(decl, *it);
			if(!bad.empty())
				return refuse(it.key().substr(0, 64)+": "+bad);
			g.comps[ci].params.set(it.key(), *it);
		}
		json::Value pf;
		ss_ why;
		const int64_t t0 = interface::os::time_us();
		m_build_log = json::array();
		// [KIT_BUILD_SLICED] across ticks: made as it ends (live_land())
		int64_t spent = 0;
		const int st = build_start(g, ci, pf, why, spent, true, "");
		if(st == 0){
			SlicedBuild &b = m_sliced.back();
			b.maker = maker;
			b.maker_comp = comp;
			b.maker_by = by;
			b.round = m_motion_base;
			log_i(MODULE, "Entity %s generates %s live: its build under way",
					cs(itos(maker)), cs(itos(id)));
			return;
		}
		live_built(maker, comp, by, id, ci, st > 0, pf, why, t0);
	}

	// live_generate()'s build ended (built: pf, else why)
	void Module::live_built(uint64_t maker, size_t comp, const ss_ &by, uint64_t id,
			size_t ci, bool built, json::Value &pf, const ss_ &why, int64_t t0)
	{
		auto refuse = [&](const ss_ &why){
			log_w(MODULE, "Entity %s: generate %s refused: %s", cs(itos(maker)),
					cs(itos(id)), cs(why));
			add_log(maker, "generate "+itos(id)+" refused: "+why);
		};
		auto mi = m_entities.find(maker);
		if(mi == m_entities.end() || comp >= mi->second.comps.size())
			return;
		GenRun &gr = m_gen_runs[id];
		gr = GenRun();
		gr.t = time(nullptr);
		gr.by = mi->second.name+" ("+itos(maker)+")";
		gr.live = true;
		gr.us = interface::os::time_us() - t0;
		gr.log = m_build_log;
		if(!built){
			gr.why = why;
			return refuse(why);
		}
		// The old ones, with what is under them
		sv_<uint64_t> old;
		std::set<uint64_t> seen;
		size_t made_old = 0;
		for(auto &x : m_entities)
			if((uint64_t)json::jint(x.second.built, "by", 0) == id)
				for(uint64_t y : group_of(x.first, MAX_ENTITIES))
					if(seen.insert(y).second){
						old.push_back(y);
						made_old += m_entities[y].made ? 1 : 0;
					}
		const size_t n_new = pf.get("entities").size();
		if(made_count() - made_old + n_new > MAX_MADE)
			return refuse("the round would have made more than "+itos(MAX_MADE)+
					" entities");
		rise_from(&seen); // [KIT_TABLE_IN_WORLD]
		for(uint64_t x : old)
			run_now(x, "on_remove", by);
		for(auto x = old.rbegin(); x != old.rend(); ++x){
			auto it = m_entities.find(*x);
			if(it == m_entities.end())
				continue;
			remove_node(it->second);
			it->second.node = 0;
			it->second.nodes.clear();
			if(!it->second.made){
				Removed rm;
				rm.e = it->second;
				m_removed[*x] = rm;
			}
			m_entities.erase(it);
			scene_moved();
		}
		const uint64_t first = m_next_id;
		sv_<json::Value> rows;
		const double zero[3] = {0, 0, 0};
		instantiate(pf, "", id, zero, first, rows);
		m_next_id = first + rows.size();
		const json::Value &self_links = pf.get("to_self");
		for(unsigned i = 0; i < self_links.size(); i++){
			const json::Value &sl = self_links.at(i);
			const size_t r = (size_t)sl.at(0u).as_number() - 1;
			const unsigned k = (unsigned)sl.at(1u).as_number();
			if(r >= rows.size())
				continue;
			json::Value cs_ = rows[r].get("components");
			json::Value cj = cs_.at(k), ls = cj.get("links"), lj = json::object();
			lj.set("output", sl.at(2u));
			lj.set("to", sl.at(4u));
			lj.set("input", sl.at(3u));
			ls.append(lj);
			cj.set("links", ls);
			cs_.set_at(k, cj);
			rows[r].set("components", cs_);
		}
		const json::Value &es = pf.get("entities");
		for(size_t i = 0; i < rows.size(); i++){
			json::Value bt = json::object();
			bt.set("by", (int64_t)id);
			bt.set("member", json::jint(es.at((unsigned)i), "id", 0));
			rows[i].set("built", bt);
			m_pending_ids.insert(first + i);
		}
		sv_<uint64_t> made;
		for(const json::Value &row : rows){
			Entity n;
			ss_ bad;
			if(!entity_from_json(row, n, bad) || m_entities.count(n.id)){
				refuse("a child does not load: "+bad);
				continue;
			}
			n.made = 'g';
			n.maker = id;
			n.maker_comp = ci;
			m_entities[n.id] = n;
			scene_moved();
			made.push_back(n.id);
		}
		m_pending_ids.clear();
		for(uint64_t x : made){
			Entity &n = m_entities[x];
			for(Instance &in : n.comps){
				in.state = json::object();
				state_defaults(in);
			}
			if(wants_node(n))
				make_node(n);
			for(size_t i = 0; i < n.comps.size(); i++){
				Run r;
				r.entity = x;
				r.comp = i;
				r.handler = "on_start";
				r.by = by;
				queue_run(r);
			}
		}
		gr.ok = true;
		gr.children = made.size();
		gr.gone = old.size();
		m_runtime_dirty = true;
		own_voxels();
		pick_provider();
		log_i(MODULE, "Entity %s generated %s live: %zu children (%zu gone), "
				"%.1f ms", cs(itos(maker)), cs(itos(id)), made.size(), old.size(),
				gr.us / 1000.0);
		add_log(maker, "generated "+itos(id)+": "+itos(made.size())+" children");
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// An entity's handler run at once (on_remove, before it goes), each of
	// its instances that has it
	void Module::run_now(uint64_t id, const char *handler, const ss_ &by)
	{
		for(size_t i = 0; ; i++){
			auto it = m_entities.find(id);
			if(it == m_entities.end() || i >= it->second.comps.size())
				return;
			if(!m_types[it->second.comps[i].type].handlers.count(handler))
				continue;
			Run r;
			r.entity = id;
			r.comp = i;
			r.handler = handler;
			r.by = by;
			run(r);
		}
	}

	// c:remove: an entity the instance reaches, with what is under it, out
	// of the round, each one's on_remove first. One made in play is gone;
	// an authored one comes back at Stop (a game change, or a build of the
	// player who set it off for a type with `builds`, which "Keep them"
	// takes out of the start)
	void Module::remove_entity(uint64_t maker, size_t comp, const ss_ &by, uint64_t id)
	{
		auto mi = m_entities.find(maker);
		const char *why = mi == m_entities.end() ? "its remover is gone" :
				!m_entities.count(id) ? "it is not there" :
				!m_entities[id].kind.empty() ? "a scene, app or player" :
				!reach(mi->second, comp, by).count(id) ? "not one it reaches" :
				nullptr;
		if(why){
			log_w(MODULE, "Entity %s: a removal of %s refused: %s",
					cs(itos(maker)), cs(itos(id)), why);
			if(mi != m_entities.end())
				add_log(maker, "remove "+itos(id)+" refused: "+why);
			return;
		}
		const uint64_t pid = player_id(by);
		const char origin = m_types[mi->second.comps[comp].type].builds &&
				pid ? 'b' : 'g';
		sv_<uint64_t> g = group_of(id, MAX_ENTITIES);
		// A prefab copy made in play goes whole, by its first member
		const Entity &target = m_entities[id];
		if(target.made && json::jint(target.prefab, "copy", 0) == (int64_t)id){
			sv_<uint64_t> others;
			for(auto &p : m_entities)
				if(p.first != id && p.second.made &&
						json::jint(p.second.prefab, "copy", 0) == (int64_t)id)
					others.push_back(p.first);
			for(uint64_t o : others)
				for(uint64_t x : group_of(o, MAX_ENTITIES))
					if(std::find(g.begin(), g.end(), x) == g.end())
						g.push_back(x);
		}
		// [KIT_TABLE_IN_WORLD] (target may be gone from here on)
		const std::set<uint64_t> gone(g.begin(), g.end());
		rise_from(&gone);
		if(m_remove_depth < MAX_REMOVE_DEPTH){
			m_remove_depth++;
			for(uint64_t x : g)
				run_now(x, "on_remove", by);
			m_remove_depth--;
		}
		size_t n = 0;
		bool authored_gone = false;
		sv_<uint64_t> bots;
		for(auto x = g.rbegin(); x != g.rend(); ++x){
			auto it = m_entities.find(*x);
			if(it == m_entities.end())
				continue;
			if(is_bot(it->second))
				bots.push_back(*x);
			remove_node(it->second);
			it->second.node = 0;
			it->second.nodes.clear();
			if(!it->second.made){
				if(m_host.persistent || (origin == 'b' && always_keep())){
					// A build kept as made (in a persistent world any
					// removal): out of the start too
					authored_gone = true;
				} else {
					Removed rm;
					rm.e = it->second;
					rm.origin = origin;
					rm.by = origin == 'b' ? m_entities[pid].name : "";
					m_removed[*x] = rm;
				}
			}
			m_entities.erase(it);
			scene_moved();
			n++;
		}
		for(uint64_t b : bots)
			drop_body_state("bot:"+itos(b));
		if(authored_gone)
			m_store->set("authored", authored_json().stringify());
		m_runtime_dirty = true;
		log_i(MODULE, "Entity %s removed %s (%zu entities, %s)",
				cs(itos(maker)), cs(itos(id)), n, origin == 'b' ?
				cs("a build of "+player_of(by)) : "a game change");
		if(m_entities.count(maker))
			add_log(maker, "removed "+itos(id));
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// ---- Prefabs ([KIT] stage 4d): api.h says what one is

	// A prefab by its name: the save's row (a builder's) over the file;
	// null when there is none or it does not read (logged once)
	const json::Value* Module::prefab(const ss_ &name)
	{
		auto it = m_prefabs.find(name);
		if(it != m_prefabs.end())
			return &it->second;
		const size_t slash = name.find('/');
		if(slash == ss_::npos || !name_ok(name.substr(0, slash)) ||
				!name_ok(name.substr(slash + 1)) || m_bad_prefabs.count(name) ||
				m_prefab_loading.count(name))
			return nullptr;
		ss_ src;
		if(!m_store || !m_store->get("prefab:"+name, src)){
			const ss_ dir = author_path(name.substr(0, slash));
			if(!dir.empty())
				src = read_file(dir+"/"+name.substr(slash + 1)+".prefab.json");
		}
		if(src.empty() || src.size() > MAX_TYPE_SOURCE)
			return nullptr;
		const json::Value j = json::load_string(src.c_str());
		ss_ why;
		m_prefab_loading.insert(name);
		// [KIT_DRAFT_TYPES] (kept for every session, so on the game's types)
		SessionScope sc(*this, m_types_of ? 0 : m_active);
		const bool ok = check_prefab(j, why);
		m_prefab_loading.erase(name);
		if(!ok){
			log_w(MODULE, "Prefab %s does not load: %s", cs(name), cs(why));
			m_bad_prefabs.insert(name);
			return nullptr;
		}
		m_prefabs[name] = j;
		return &m_prefabs[name];
	}

	// A prefab's file as Kit takes it: its members, their parents earlier
	// members, their types, parameters and links as an authored entity's
	// ([KIT_GENERATORS] max: a generator's build's, its children and itself)
	bool Module::check_prefab(const json::Value &j, ss_ &why, size_t max)
	{
		if(!j.is_object() || jstr(j, "format") != "kit_prefab"){
			why = "not a JSON object of \"format\": \"kit_prefab\"";
			return false;
		}
		why = interface::aitta::kit_level_refusal(j);
		if(!why.empty())
			return false;
		const json::Value &v = j.get("version");
		if(!v.is_undefined() && (!v.is_number() || v.as_number() < 1 ||
				v.as_number() > 1e9 || v.as_number() != std::floor(
				v.as_number()))){
			why = "its version is a whole number from 1";
			return false;
		}
		// [KIT_PREFAB_VOXELS] its voxels, if any: then it may have no
		// entities
		const bool vox = !j.get("voxels").is_undefined();
		if(vox && !check_voxels(j.get("voxels"), why)){
			why = "voxels: "+why;
			return false;
		}
		// [KIT_AIRSHIPS] a free copy's root components: types that go on an
		// entity with others, their parameters theirs (no entity parameters)
		const json::Value &rt = j.get("root");
		if(!rt.is_undefined()){
			const json::Value &rc = rt.get("components");
			if(!vox || !rt.is_object() || !rc.is_array() || rc.size() > 8){
				why = "root: {\"components\": [...]} of at most 8, with voxels";
				return false;
			}
			for(unsigned k = 0; k < rc.size(); k++){
				const ss_ type = full_type(jstr(rc.at(k), "type"));
				if(!load_type(type, why) || m_types[type].player){
					why = "root: "+(why.empty() ? type+" is a player's" : why);
					return false;
				}
				const json::Value &ps = rc.at(k).get("params");
				const json::Value &decl = m_types[type].decl.get("params");
				if(ps.is_object())
					for(json::Iterator it(ps); it; ++it){
						const json::Value &d = decl.get(it.key());
						const ss_ bad = !d.is_object() ? "not a parameter of it" :
								jstr(d, "type") == "entity" ? "an entity parameter" :
								check_param(d, *it);
						if(!bad.empty()){
							why = "root: "+type+"'s "+it.key()+" is "+bad;
							return false;
						}
					}
			}
		}
		const json::Value &es = j.get("entities");
		if(!es.is_array() || es.size() < (vox ? 0 : 1) ||
				es.size() > max){
			why = (vox ? "0" : "1")+ss_(" to ")+itos(max)+" entities";
			return false;
		}
		std::set<int64_t> ids, placed;
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &e = es.at(i);
			const int64_t id = json::jint(e, "id", 0);
			const int64_t parent = json::jint(e, "parent", 0);
			// [KIT_NESTING] one with a place under the scene or a member
			// with a place
			if(parent && !e.get("pos").is_undefined() && ids.count(parent) &&
					!placed.count(parent)){
				why = "member "+itos(id)+" has a position, its parent none";
				return false;
			}
			if(!e.get("pos").is_undefined())
				placed.insert(id);
			if(id < 1 || id > (int64_t)max || ids.count(id)){
				why = "a member's id is 1..."+itos(max)+", once";
				return false;
			}
			if(parent && !ids.count(parent)){
				why = "member "+itos(id)+"'s parent is not an earlier member";
				return false;
			}
			// [KIT_GENERATORS] a generator's child: its generator an
			// earlier member
			const json::Value &bt = e.get("built");
			if(!bt.is_undefined() && (!bt.is_object() ||
					!ids.count(json::jint(bt, "by", 0)) ||
					json::jint(bt, "member", 0) < 1)){
				why = "member "+itos(id)+"'s built names no earlier member";
				return false;
			}
			if(!jstr(e, "kind").empty() || (!e.get("pos").is_undefined() &&
					!pos_ok(e.get("pos")))){
				why = "member "+itos(id)+" is not a plain entity with a position";
				return false;
			}
			// [KIT_PREFAB_ROOT] another prefab's copy among them
			const json::Value &ppf = e.get("prefab");
			if(!ppf.is_undefined() && (!ppf.is_object() ||
					jstr(ppf, "of").empty() || jstr(ppf, "of").size() > 200)){
				why = "member "+itos(id)+"'s prefab names none";
				return false;
			}
			ids.insert(id);
		}
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &e = es.at(i);
			const ss_ who = "member "+itos(json::jint(e, "id", 0));
			const json::Value &cs_ = e.get("components");
			if(!cs_.is_array() || cs_.size() > 16){
				why = who+": a list of at most 16 components";
				return false;
			}
			for(unsigned k = 0; k < cs_.size(); k++){
				const json::Value &c = cs_.at(k);
				const ss_ type = full_type(jstr(c, "type"));
				if(!load_type(type, why)){
					why = who+": "+why;
					return false;
				}
				if(m_types[type].player && !m_types[type].placeable){
					why = who+": "+type+" is a player's";
					return false;
				}
				const json::Value &decl = m_types[type].decl.get("params");
				// [KIT] stage 5: a member of an older version of its type
				// is checked as its copies will be made, migrated
				json::Value ps = c.get("params");
				const int64_t cv = file_version(j, c) ? file_version(j, c) :
						m_types[type].version;
				if(ps.is_object() && cv < m_types[type].version){
					ps = ps.deepcopy();
					migrate_params(type, cv, ps, "A prefab's "+who);
				}
				if(ps.is_object())
					for(json::Iterator it(ps); it; ++it){
						const json::Value &d = decl.get(it.key());
						ss_ bad;
						if(!d.is_object())
							bad = "not a parameter of it";
						else if(jstr(d, "type") == "entity")
							bad = (*it).is_number() && ((*it).as_number() == 0 ||
									ids.count((int64_t)(*it).as_number())) ? "" :
									"a member's id or 0";
						else
							bad = check_param(d, *it);
						if(!bad.empty()){
							why = who+": "+type+"'s "+it.key()+" is "+bad;
							return false;
						}
					}
				const json::Value &ls = c.get("links");
				for(unsigned m = 0; m < ls.size(); m++){
					const json::Value &l = ls.at(m);
					if(!m_types[type].outputs.count(jstr(l, "output")) ||
							!ids.count(json::jint(l, "to", 0)) ||
							!name_ok(jstr(l, "input"))){
						why = who+": a link from an output of "+type+" to a "
								"member's input";
						return false;
					}
				}
			}
		}
		return true;
	}

	// [KIT_PREFAB_VOXELS] A prefab's voxels: {"at": [x, y, z] (its box's
	// low corner from the prefab's base, whole numbers), "size": [x, y, z]
	// (1...MAX_PREFAB_BOX each), "air": true (its air cells replace what is
	// there; else they are skipped), "kinds": [[voxel name, param, tint]...]
	// (MAX_PREFAB_KINDS at most), "runs": [count, kind, count, kind...]
	// (the cells x fastest, then z, then y, every one)}
	bool Module::check_voxels(const json::Value &v, ss_ &why)
	{
		if(!v.is_object()){
			why = "an object";
			return false;
		}
		auto whole = [](const json::Value &n, double lo, double hi){
			return n.is_number() && n.as_number() >= lo &&
					n.as_number() <= hi && n.as_number() == std::floor(
					n.as_number());
		};
		const json::Value &at = v.get("at"), &size = v.get("size");
		if(!at.is_array() || at.size() != 3 || !size.is_array() ||
				size.size() != 3){
			why = "at and size: three numbers each";
			return false;
		}
		size_t total = 1;
		for(unsigned k = 0; k < 3; k++){
			if(!whole(at.at(k), -MAX_COORD, MAX_COORD) ||
					!whole(size.at(k), 1, MAX_PREFAB_BOX)){
				why = "at: whole numbers within "+itos((int)MAX_COORD)+
						", size: 1..."+itos(MAX_PREFAB_BOX)+" each";
				return false;
			}
			total *= (size_t)size.at(k).as_number();
		}
		if(!v.get("air").is_undefined() && !v.get("air").is_boolean()){
			why = "air: true or false";
			return false;
		}
		const json::Value &kinds = v.get("kinds"), &runs = v.get("runs");
		if(!kinds.is_array() || kinds.size() < 1 ||
				kinds.size() > MAX_PREFAB_KINDS){
			why = "kinds: 1 to "+itos(MAX_PREFAB_KINDS);
			return false;
		}
		for(unsigned i = 0; i < kinds.size(); i++){
			const json::Value &c = kinds.at(i);
			if(!c.is_array() || c.size() != 3 || !c.at(0u).is_string() ||
					!voxel_name_ok(c.at(0u).as_string()) ||
					!whole(c.at(1u), 0, 255) || !whole(c.at(2u), 0, 15)){
				why = "a kind is [a voxel's name, param 0..255, tint 0..15]";
				return false;
			}
		}
		if(!runs.is_array() || runs.size() % 2 != 0){
			why = "runs: [count, kind...]";
			return false;
		}
		size_t n = 0;
		for(unsigned i = 0; i < runs.size(); i += 2){
			if(!whole(runs.at(i), 1, (double)total) ||
					!whole(runs.at(i + 1), 0, kinds.size() - 1)){
				why = "runs: a count from 1 and a kind's index each";
				return false;
			}
			n += (size_t)runs.at(i).as_number();
			if(n > total)
				break;
		}
		if(n != total){
			why = "runs: "+itos(n)+" cells, the box has "+itos(total);
			return false;
		}
		return true;
	}

	// A cell of a prefab's box turned k quarter turns round y about its
	// base cell (a cell's middle is its whole coordinates; Urho3D's +z
	// towards +x, as move_group()'s): x, z from the base
	void Module::turn_cell(int &x, int &z, int k)
	{
		for(int i = 0; i < (k & 3); i++){
			const int nx = z, nz = -x;
			x = nx;
			z = nz;
		}
	}
	// An offset (a member's position) turned likewise
	void Module::turn_offset(double &x, double &z, int k)
	{
		for(int i = 0; i < (k & 3); i++){
			const double nx = z, nz = -x;
			x = nx;
			z = nz;
		}
	}

	// Whether a voxel's param is a shape's facing (terrain.h's shapes:
	// "<material>:<shape>")
	bool Module::is_shape(const ss_ &name)
	{
		const size_t colon = name.rfind(':');
		if(colon == ss_::npos)
			return false;
		for(const world::ShapeDef &d : world::shapes())
			if(name.compare(colon + 1, ss_::npos, d.name) == 0)
				return true;
		return false;
	}

	// [KIT_PREFAB_VOXELS] A box of a scene's voxels ([o, o + n)) as a
	// prefab's voxels, at from `base`; null with why if a cell of it is
	// not loaded or the scene has no voxels. [KIT_PREFAB_ROOT] k: the box
	// is the prefab's, whose copy stands turned k quarter turns about base:
	// the cells read there, a shape's facing turned back
	json::Value Module::read_voxels(main_context::SceneReference ref,
			const int o[3], const int n[3], const int base[3], bool air,
			ss_ &why, size_t *solid, int k)
	{
		json::Value out = json::null();
		bool any = false;
		// [KIT_NO_WORLD] no ground: no voxels, a cell not loaded is air
		bool none = false;
		for(auto &x : m_worlds)
			none = none || (x.second.world_scene == ref && x.second.wp.none());
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			any = true;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			std::map<std::tuple<ss_, uint32_t, uint32_t>, size_t> index;
			json::Value kinds = json::array(), runs = json::array();
			int64_t last = -1, count = 0;
			size_t not_air = 0;
			for(int y = 0; y < n[1]; y++)
				for(int z = 0; z < n[2]; z++)
					for(int x = 0; x < n[0]; x++){
						int tx = o[0] + x - base[0], tz = o[2] + z - base[2];
						turn_cell(tx, tz, k);
						const pv::Vector3DInt32 q(base[0] + tx, o[1] + y,
								base[2] + tz);
						uint32_t word = 0;
						if(!voxel_id(w, q, word) && !none){
							why = "the cell ("+itos(q.getX())+","+itos(q.getY())+
									","+itos(q.getZ())+")'s section is not loaded";
							return;
						}
						const interface::VoxelDefinition *d =
								reg->get(f.id.get(word));
						// (id 0, a cell no generator wrote, has no name)
						const ss_ name = d && !d->name.block_name.empty() ?
								d->name.block_name : ss_("air");
						uint32_t pm = f.param.bound() ? f.param.get(word) : 0;
						if(k && is_shape(name))
							pm = (pm & 4) | ((pm + 4 - k) & 3);
						const uint32_t tn = f.tint.bound() ? f.tint.get(word) : 0;
						if(name != "air")
							not_air++;
						const auto key = std::make_tuple(name, pm, tn);
						auto it = index.find(key);
						if(it == index.end()){
							if(index.size() >= MAX_PREFAB_KINDS){
								why = "more than "+itos(MAX_PREFAB_KINDS)+
										" kinds of cell";
								return;
							}
							it = index.insert(std::make_pair(key,
									index.size())).first;
							json::Value c = json::array();
							c.append(name);
							c.append((int64_t)pm);
							c.append((int64_t)tn);
							kinds.append(c);
						}
						if((int64_t)it->second == last){
							count++;
							continue;
						}
						if(count){
							runs.append(count);
							runs.append(last);
						}
						last = (int64_t)it->second;
						count = 1;
					}
			if(count){
				runs.append(count);
				runs.append(last);
			}
			out = json::object();
			json::Value at = json::array(), size = json::array();
			for(int k = 0; k < 3; k++){
				at.append((int64_t)(o[k] - base[k]));
				size.append((int64_t)n[k]);
			}
			out.set("at", at);
			out.set("size", size);
			if(air)
				out.set("air", true);
			out.set("kinds", kinds);
			out.set("runs", runs);
			if(solid)
				*solid = not_air;
		});
		if(!any)
			why = "the scene has no voxels";
		if(!why.empty())
			return json::null();
		return out;
	}

	// [KIT_PREFAB_VOXELS] A prefab's voxels written in a scene, its base
	// cell at `base`, turned k quarter turns (a shape's facing too): its
	// air cells skipped unless it has "air"; each cell's old word in nc
	// (an undo's) the first time. Cells not loaded and voxels the scene
	// has not are skipped, counted
	void Module::write_voxels(const json::Value &vox, main_context::SceneReference ref,
			const int base[3], int k, Change &nc, const ss_ &who,
			size_t &written, size_t &missing, size_t &unknown)
	{
		const json::Value &at = vox.get("at"), &size = vox.get("size");
		const json::Value &kinds = vox.get("kinds"), &runs = vox.get("runs");
		const bool air = vox.get("air").is_true();
		int n[3], a[3];
		for(unsigned i = 0; i < 3; i++){
			n[i] = (int)size.at(i).as_number();
			a[i] = (int)at.at(i).as_number();
		}
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			// Each kind's word turned, or -1 (skipped)
			sv_<int64_t> words;
			sv_<bool> is_air;
			for(unsigned i = 0; i < kinds.size(); i++){
				const json::Value &c = kinds.at(i);
				const ss_ name = c.at(0u).as_string();
				interface::VoxelName vn;
				vn.block_name = name;
				const interface::VoxelDefinition *d = reg->get(vn);
				uint32_t pm = (uint32_t)c.at(1u).as_number();
				if(is_shape(name))
					pm = (pm & 4) | ((pm + k) & 3);
				words.push_back(d ? (int64_t)kit::voxel_word(f, d->id, pm,
						(uint32_t)c.at(2u).as_number()) : -1);
				is_air.push_back(name == "air");
			}
			size_t cell = 0;
			for(unsigned r = 0; r < runs.size(); r += 2){
				const size_t count = (size_t)runs.at(r).as_number();
				const size_t kind = (size_t)runs.at(r + 1).as_number();
				for(size_t c = 0; c < count; c++, cell++){
					if(is_air[kind] && !air)
						continue;
					if(words[kind] < 0){
						unknown++;
						continue;
					}
					int x = a[0] + (int)(cell % n[0]);
					int z = a[2] + (int)(cell / n[0] % n[2]);
					const int y = a[1] + (int)(cell / n[0] / n[2]);
					turn_cell(x, z, k);
					const pv::Vector3DInt32 q(base[0] + x, base[1] + y,
							base[2] + z);
					uint32_t old = 0;
					if(!hm_section(w, q) || !voxel_id(w, q, old)){
						missing++;
						continue;
					}
					const uint32_t word = (uint32_t)words[kind] &
							state_mask(f);
					if(old == word)
						continue;
					nc.cells.insert(std::make_pair(std::make_tuple(q.getX(),
							q.getY(), q.getZ()), old));
					set_id(w, q, word);
					mark(w, ref, q, 'k', who);
					written++;
				}
			}
		});
	}

	// [KIT_PREFAB_ROOT] All cells of a box air, terrain too; each cell's old
	// word in nc (an undo's) the first time; cells not loaded skipped, counted
	void Module::clear_voxels(main_context::SceneReference ref, const int o[3],
			const int n[3], Change &nc, const ss_ &who, size_t &cleared,
			size_t &missing)
	{
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			interface::VoxelName vn;
			vn.block_name = "air";
			const interface::VoxelDefinition *d = reg->get(vn);
			if(!d)
				return;
			const uint32_t word = (uint32_t)kit::voxel_word(f, d->id, 0, 0) &
					state_mask(f);
			for(int y = 0; y < n[1]; y++)
				for(int z = 0; z < n[2]; z++)
					for(int x = 0; x < n[0]; x++){
						const pv::Vector3DInt32 q(o[0] + x, o[1] + y, o[2] + z);
						uint32_t old = 0;
						if(!hm_section(w, q) || !voxel_id(w, q, old)){
							missing++;
							continue;
						}
						if(old == word)
							continue;
						nc.cells.insert(std::make_pair(std::make_tuple(q.getX(),
								q.getY(), q.getZ()), old));
						set_id(w, q, word);
						mark(w, ref, q, 'k', who);
						cleared++;
					}
		});
	}

	// [KIT_PREFAB_ROOT] The cells a prefab's voxels fill with its base at
	// base, turned k quarter turns: the low corner and the size
	void Module::placed_box(const json::Value &vx, const int base[3], int k,
			int o[3], int n[3])
	{
		int x0 = (int)vx.get("at").at(0u).as_number();
		int z0 = (int)vx.get("at").at(2u).as_number();
		int x1 = x0 + (int)vx.get("size").at(0u).as_number() - 1;
		int z1 = z0 + (int)vx.get("size").at(2u).as_number() - 1;
		turn_cell(x0, z0, k);
		turn_cell(x1, z1, k);
		o[0] = base[0] + std::min(x0, x1);
		o[1] = base[1] + (int)vx.get("at").at(1u).as_number();
		o[2] = base[2] + std::min(z0, z1);
		n[0] = std::abs(x1 - x0) + 1;
		n[1] = (int)vx.get("size").at(1u).as_number();
		n[2] = std::abs(z1 - z0) + 1;
	}

	// [KIT_PREFAB_ROOT] A root's base cell and quarter turns, the world's:
	// false with why where the turn is no multiple of 90 (voxels only turn
	// so) or it has no place
	bool Module::root_frame(const Entity &e, int base[3], int &k, ss_ &why)
	{
		if(!e.has_pos){
			why = "entity "+itos(e.id)+" has no place, so no voxels' box";
			return false;
		}
		double w[3], wy, wp, wr;
		Turn wq;
		world_of(e, w, &wq);
		wq.angles(wy, wp, wr);
		if(std::fmod(wy, 90.0) != 0 || wp != 0 || wr != 0){
			char deg[96];
			snprintf(deg, sizeof deg, wp != 0 || wr != 0 ?
					"yaw %g pitch %g roll %g" : "%g", wy, wp, wr);
			why = "entity "+itos(e.id)+" is turned "+deg+": voxels go "
					"by multiples of 90";
			return false;
		}
		k = ((int)std::floor(wy / 90 + 0.5) % 4 + 4) % 4;
		for(int i = 0; i < 3; i++)
			base[i] = (int)std::floor(w[i] + 0.5);
		return true;
	}

	// The placeable prefabs: Kit's and the app's files, the builders' rows
	void Module::load_prefab_palette()
	{
		std::set<ss_> names;
		for(const ss_ &author : {ss_("kit"), m_author}){
			const ss_ dir = author_path(author);
			if(dir.empty())
				continue;
			for(const auto &n : interface::fs::list_directory(dir)){
				const size_t dot = n.name.rfind(".prefab.json");
				if(!n.is_directory && dot != ss_::npos && dot + 12 ==
						n.name.size())
					names.insert(author+"/"+n.name.substr(0, dot));
			}
		}
		for(const ss_ &k : m_store->list("prefab:"))
			names.insert(k.substr(7));
		ss_ list;
		for(const ss_ &n : names)
			if(prefab(n)){
				m_prefab_palette.insert(n);
				list += (list.empty() ? "" : " ")+n;
			}
		log_i(MODULE, "Prefabs: %s", list.empty() ? "none" : cs(list));
	}

	// Entities as a prefab: members 1... in the order given (a parent
	// before its children), positions from `base` (the world's; [KIT_NESTING]
	// a member under a positioned member keeps its own, its parent's
	// frame's), links and entity parameters among them made the members',
	// others left out
	// Where a group's first member with a place is (base as it was: none)
	void Module::first_place(const sv_<uint64_t> &ids, double base[3])
	{
		for(uint64_t id : ids)
			if(m_entities[id].has_pos){
				world_of(m_entities[id], base);
				return;
			}
	}

	// [KIT_PREFAB_ROOT] frame: what those directly under it keep their own
	// places in, as a member's frame (a root's save); numbers: their ids in
	// the prefab
	json::Value Module::group_prefab(const sv_<uint64_t> &ids, const double base[3],
			uint64_t frame,
			const std::map<uint64_t, int64_t> *numbers)
	{
		std::map<uint64_t, int64_t> local;
		for(size_t i = 0; i < ids.size(); i++)
			local[ids[i]] = (int64_t)i + 1;
		if(numbers)
			local = *numbers;
		auto member = [&](uint64_t id) -> int64_t {
			auto it = local.find(id);
			return it == local.end() ? 0 : it->second;
		};
		json::Value es = json::array();
		for(uint64_t id : ids){
			const Entity &src = m_entities[id];
			json::Value j = json::object();
			j.set("id", member(id));
			j.set("parent", member(src.parent));
			j.set("name", src.name);
			// [KIT_AGENT_VISUALS]
			if(!src.comments.empty())
				j.set("comments", src.comments);
			// [KIT_PREFAB_ROOT] another prefab's copy among them: still one
			if(is_root(src))
				j.set("prefab", src.prefab);
			// [KIT_GENERATORS] a child of a generator among them: still its
			// (a copy's generator's), its overrides kept
			const bool built = !src.built.is_undefined() &&
					member((uint64_t)json::jint(src.built, "by", 0));
			if(built){
				json::Value bt = src.built.deepcopy();
				bt.set("by", member((uint64_t)json::jint(src.built, "by", 0)));
				j.set("built", bt);
			}
			if(src.has_pos){
				const bool framed = (member(src.parent) &&
						m_entities[src.parent].has_pos) ||
						(frame && src.parent == frame);
				double w[3], wy = src.yaw, wp = src.pitch, wr = src.roll;
				if(!framed){
					Turn wq;
					world_of(src, w, &wq);
					wq.angles(wy, wp, wr);
				}
				json::Value pos = json::array();
				for(int k = 0; k < 3; k++)
					pos.append(framed ? src.pos[k] : w[k] - base[k]);
				j.set("pos", pos);
				if(wy != 0)
					j.set("yaw", wy);
				if(wp != 0)
					j.set("pitch", wp);
				if(wr != 0)
					j.set("roll", wr);
			}
			json::Value comps = json::array();
			for(const Instance &in : src.comps){
				json::Value cj = json::object(), ls = json::array();
				cj.set("type", in.type);
				cj.set("version", in.version);
				json::Value params = in.params.deepcopy();
				const json::Value &decl = m_types[in.type].decl.get("params");
				if(decl.is_object())
					for(json::Iterator it(decl); it; ++it)
						if(jstr(*it, "type") == "entity"){
							const json::Value &v = in.params.get(it.key());
							params.set(it.key(), member(v.is_number() &&
									v.as_number() > 0 ? (uint64_t)v.as_number() :
									0));
						}
				cj.set("params", params);
				if(built && !in.overrides.empty()){
					json::Value ov = json::array();
					for(const ss_ &o : in.overrides)
						ov.append(o);
					cj.set("overrides", ov);
				}
				for(const Link &l : in.links){
					if(l.name.empty() && !member(l.to))
						continue;
					json::Value lj = json::object();
					lj.set("output", l.output);
					// [KIT_SCENE_PACKAGES] one by name stays so
					if(l.name.empty())
						lj.set("to", member(l.to));
					else
						lj.set("to_name", l.name);
					lj.set("input", l.input);
					if(l.visible)
						lj.set("visible", true);
					ls.append(lj);
				}
				cj.set("links", ls);
				comps.append(cj);
			}
			j.set("components", comps);
			es.append(j);
		}
		json::Value pf = json::object();
		pf.set("format", "kit_prefab");
		// [KIT_API_1]
		pf.set("kit", (int64_t)interface::aitta::KIT_FORMAT);
		pf.set("api", m_api);
		pf.set("version", (int64_t)1);
		pf.set("entities", es);
		return pf;
	}

	// A prefab's copy as entities' rows, ids from `first` in its order,
	// under `scene` (or their parent among them), positions from `base`,
	// links and entity parameters to the new ids. name: the prefab's (each
	// member remembers it), "" for an entity's copy. turn: quarter turns
	// round y about the base ([KIT_PREFAB_VOXELS]), each member's position
	// and yaw
	// fixed: each member's id given ([KIT_GENERATORS] a rebuild's)
	void Module::instantiate(const json::Value &pf, const ss_ &name, uint64_t scene,
			const double base[3], uint64_t first, sv_<json::Value> &out,
			int turn, const std::map<int64_t, uint64_t> *fixed)
	{
		const json::Value &es = pf.get("entities");
		std::map<int64_t, uint64_t> ids;
		for(unsigned i = 0; i < es.size(); i++)
			ids[json::jint(es.at(i), "id", 0)] = first + i;
		if(fixed)
			ids = *fixed;
		auto map = [&](const json::Value &v) -> int64_t {
			const int64_t l = v.is_number() ? (int64_t)v.as_number() : 0;
			auto it = ids.find(l);
			return it == ids.end() ? 0 : (int64_t)it->second;
		};
		// The new ids of the members with a place
		std::set<int64_t> positioned;
		for(unsigned i = 0; i < es.size(); i++)
			if(pos_ok(es.at(i).get("pos")))
				positioned.insert((int64_t)ids[json::jint(es.at(i), "id", 0)]);
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &m = es.at(i);
			const int64_t lid = json::jint(m, "id", 0);
			json::Value e = json::object();
			e.set("id", (int64_t)ids[lid]);
			const int64_t parent = map(m.get("parent"));
			e.set("parent", parent ? parent : (int64_t)scene);
			e.set("name", jstr(m, "name"));
			// [KIT_AGENT_VISUALS] (a member's follow the prefab's, as its name)
			if(m.get("comments").is_string())
				e.set("comments", m.get("comments"));
			const json::Value &bt = m.get("built");
			if(bt.is_object() && map(bt.get("by"))){
				json::Value b = bt.deepcopy();
				b.set("by", map(bt.get("by")));
				e.set("built", b);
			}
			if(m.get("prefab").is_object())
				e.set("prefab", m.get("prefab").deepcopy());
			// [KIT_NESTING] under a positioned member: its own place in its
			// parent's frame (a turn turns it with its parent)
			if(parent && pos_ok(m.get("pos")) && positioned.count(parent)){
				json::Value pos = json::array();
				for(unsigned k = 0; k < 3; k++)
					pos.append(grid(m.get("pos").at(k).as_number()));
				e.set("pos", pos);
				if(m.get("yaw").is_number())
					e.set("yaw", norm_yaw(m.get("yaw").as_number()));
				row_tilt(e, m);
			} else if(pos_ok(m.get("pos"))){
				json::Value pos = json::array();
				double off[3];
				for(unsigned k = 0; k < 3; k++)
					off[k] = m.get("pos").at(k).as_number();
				turn_offset(off[0], off[2], turn);
				for(unsigned k = 0; k < 3; k++)
					pos.append(grid(base[k] + off[k]));
				e.set("pos", pos);
				const double yaw = (m.get("yaw").is_number() ?
						m.get("yaw").as_number() : 0) + 90.0 * (turn & 3);
				if(m.get("yaw").is_number() || (turn & 3))
					e.set("yaw", norm_yaw(yaw));
				// (a yaw over the angles: the turn is round the world's y)
				row_tilt(e, m);
			}
			json::Value comps = json::array();
			const json::Value &cs_ = m.get("components");
			for(unsigned k = 0; k < cs_.size(); k++){
				const json::Value &c = cs_.at(k);
				const ss_ type = full_type(jstr(c, "type"));
				json::Value cj = json::object(), ls = json::array();
				cj.set("type", type);
				if(file_version(pf, c)) // [KIT_API_1]
					cj.set("version", file_version(pf, c));
				json::Value params = c.get("params").is_object() ?
						c.get("params").deepcopy() : json::object();
				const json::Value &decl = m_types[type].decl.get("params");
				if(decl.is_object())
					for(json::Iterator it(decl); it; ++it)
						if(jstr(*it, "type") == "entity" &&
								!params.get(it.key()).is_undefined())
							params.set(it.key(), map(params.get(it.key())));
				cj.set("params", params);
				if(bt.is_object() && c.get("overrides").is_array())
					cj.set("overrides", c.get("overrides"));
				const json::Value &links = c.get("links");
				for(unsigned l = 0; l < links.size(); l++){
					const int64_t to = map(links.at(l).get("to"));
					const ss_ to_name = jstr(links.at(l), "to_name");
					if(!to && to_name.empty())
						continue;
					json::Value lj = json::object();
					lj.set("output", jstr(links.at(l), "output"));
					if(to_name.empty())
						lj.set("to", to);
					else
						lj.set("to_name", to_name);
					lj.set("input", jstr(links.at(l), "input"));
					if(links.at(l).get("visible").is_boolean() &&
							links.at(l).get("visible").as_boolean())
						lj.set("visible", true);
					ls.append(lj);
				}
				cj.set("links", ls);
				comps.append(cj);
			}
			e.set("components", comps);
			if(!name.empty()){
				json::Value pi = json::object();
				pi.set("of", name);
				pi.set("version", json::jint(pf, "version", 1));
				pi.set("member", lid);
				pi.set("copy", (int64_t)first);
				e.set("prefab", pi);
			}
			out.push_back(e);
		}
	}

	// {"op": "place", "prefab": name, "pos": [x, y, z], "turn": degrees}:
	// a copy of the prefab in the editor's scene: [KIT_PREFAB_ROOT] its root
	// (kit/prefab_copy, a place only if the prefab has a positioned member or
	// voxels; turned, it is what turns), its members its built children, the
	// next ids. [KIT_PREFAB_VOXELS] "clipboard": true instead of a
	// prefab: the builder's copy (a paste, its members no prefab's);
	// turn: a multiple of 90, the copy turned round y about its base
	// (members, their yaws, its voxels and their shapes' facings); its
	// voxels written in on_edit() once the entities are in (m_paste), its
	// base the cell pos is in (a cell's middle its whole coordinates)
	bool Module::place_prefab(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		const bool paste = j.get("clipboard").is_true();
		const ss_ name = paste ? ss_() : jstr(j, "prefab");
		const json::Value *pf = nullptr;
		if(paste){
			auto ci = m_clipboard.find(p.name);
			if(ci == m_clipboard.end()){
				why = "nothing copied (the copy op)";
				return false;
			}
			pf = &ci->second;
		} else {
			pf = prefab(name);
		}
		if(!pf){
			why = "no prefab \""+name.substr(0, 130)+"\"";
			return false;
		}
		const json::Value &tj = j.get("turn");
		if(!tj.is_undefined() && !(tj.is_number() &&
				std::fabs(tj.as_number()) <= 3600 &&
				std::fmod(tj.as_number(), 90.0) == 0)){
			why = "turn: a multiple of 90 degrees";
			return false;
		}
		const int turn = tj.is_number() ?
				(((int)tj.as_number() / 90) % 4 + 4) % 4 : 0;
		// [KIT_FREE_PREFAB] "free": true: its voxels an object, none stamped
		const bool free = !paste && j.get("free").is_true();
		// [KIT_COMPONENT_ORDER] "detached": true: its entities plain ones, as a
		// paste's (the editor's for a stock prefab with no voxels)
		const bool detached = !paste && !free && j.get("detached").is_true();
		const bool vox = pf->get("voxels").is_object();
		if(!pos_ok(j.get("pos"))){
			why = "pos: three numbers within "+itos((int)MAX_COORD);
			return false;
		}
		const uint64_t scene = scene_entity(p.scene);
		if(!scene){
			why = "the editor is in no scene of the composition's";
			return false;
		}
		const size_t n = pf->get("entities").size() + 1;
		if(m_entities.size() + n > MAX_ENTITIES){
			why = "the composition has "+itos(MAX_ENTITIES)+" entities";
			return false;
		}
		double base[3];
		for(unsigned k = 0; k < 3; k++)
			base[k] = vox && !free ?
					std::floor(j.get("pos").at(k).as_number() + 0.5) :
					grid(j.get("pos").at(k).as_number());
		if(vox && !free){
			if(m_host.scenes.find(p.scene) == m_host.scenes.end()){
				why = "not in a scene of the app's";
				return false;
			}
			m_paste.vox = pf->get("voxels");
			for(int k = 0; k < 3; k++)
				m_paste.base[k] = (int)base[k];
			m_paste.turn = turn;
			m_paste.set = true;
		}
		// [KIT_NESTING] "parent": its members under that entity
		// ([KIT_PANEL_PARENT] a panel: a paste of UI elements only; a
		// prefab's copy has a root, which is none)
		uint64_t under = 0;
		bool all_ui = paste;
		const json::Value &ms = pf->get("entities");
		for(unsigned i = 0; all_ui && i < ms.size(); i++){
			if(json::jint(ms.at(i), "parent", 0))
				continue;
			const json::Value &cs_ = ms.at(i).get("components");
			bool ui = false;
			for(unsigned c = 0; c < cs_.size(); c++){
				const Type &t = m_types[full_type(jstr(cs_.at(c), "type"))];
				ui = ui || (t.no_position && t.decl.get("ui").is_object());
			}
			all_ui = ui;
		}
		if(!parent_arg(j, p, under, why, 1, all_ui))
			return false;
		if(!paste && !detached){
			const uint64_t id = m_next_id++;
			json::Value row = json::object(), comps = json::array(),
					comp = json::object(), pi = json::object();
			row.set("id", (int64_t)id);
			row.set("parent", (int64_t)(under ? under : scene));
			row.set("name", name.substr(name.find('/') + 1)+" "+itos(id));
			pi.set("of", name);
			pi.set("version", json::jint(*pf, "version", 1));
			if(vox)
				pi.set("voxels", voxels_version(*pf));
			row.set("prefab", pi);
			if(needs_place(*pf)){
				json::Value pos = json::array();
				for(int k = 0; k < 3; k++)
					pos.append(base[k]);
				row.set("pos", pos);
				if(turn)
					row.set("yaw", (double)(90 * turn));
				if(under)
					localize(row);
			}
			comp.set("type", PREFAB_ROOT);
			if(free){
				json::Value ps = json::object();
				ps.set("mode", "free");
				comp.set("params", ps);
			}
			comps.append(comp);
			// [KIT_AIRSHIPS] what a free copy's root carries
			if(free)
				root_components(*pf, comps);
			row.set("components", comps);
			Entity e;
			if(!entity_from_json(row, e, why))
				return false;
			change.push_back(std::make_pair(id, row));
			ss_ built;
			rebuild(e, *pf, change, built);
			what = "placed prefab "+name+" as "+itos(id)+"..."+
					itos(m_next_id - 1)+(turn ? ", turned "+itos(turn * 90) :
					ss_());
			return true;
		}
		sv_<json::Value> rows;
		instantiate(*pf, "", scene, base, m_next_id, rows, turn);
		for(json::Value &row : rows){
			const bool top = json::jint(row, "parent", 0) == (int64_t)scene;
			if(under && top){
				row.set("parent", (int64_t)under);
				localize(row);
			}
			// Named as a duplicate's are; a detached prefab's top ones as a
			// copy's root is
			const json::Value &cs_ = row.get("components");
			if(detached && top)
				row.set("name", name.substr(name.find('/') + 1)+" "+
						itos(json::jint(row, "id", 0)));
			else if(cs_.size())
				row.set("name", jstr(cs_.at(0), "type")+" "+
						itos(json::jint(row, "id", 0)));
			change.push_back(std::make_pair((uint64_t)json::jint(row, "id", 0),
					row));
		}
		what = ss_(detached ? "placed prefab "+name+" detached" :
				"pasted the copy")+(rows.empty() ? ss_() : " as "+
				itos(m_next_id)+"..."+itos(m_next_id + rows.size() - 1))+
				(turn ? ", turned "+itos(turn * 90) : ss_());
		m_next_id += rows.size();
		return true;
	}

	// [KIT_PREFAB_ROOT] Whether a copy of it has a place: a positioned member,
	// or voxels
	bool Module::needs_place(const json::Value &pf)
	{
		if(pf.get("voxels").is_object())
			return true;
		const json::Value &es = pf.get("entities");
		for(unsigned i = 0; i < es.size(); i++)
			if(!es.at(i).get("pos").is_undefined())
				return true;
		return false;
	}

	// [KIT_PREFAB_VOXELS] {"box": [x0, y0, z0, x1, y1, z1]} (cells, both
	// corners in it) as its low corner and size, MAX_PREFAB_BOX each way
	bool Module::box_arg(const json::Value &j, int o[3], int n[3], ss_ &why)
	{
		const json::Value &b = j.get("box");
		if(!b.is_array() || b.size() != 6){
			why = "box: [x0, y0, z0, x1, y1, z1]";
			return false;
		}
		int c[6];
		for(unsigned i = 0; i < 6; i++){
			const json::Value &v = b.at(i);
			if(!v.is_number() || std::fabs(v.as_number()) > MAX_COORD ||
					v.as_number() != std::floor(v.as_number())){
				why = "box: whole numbers within "+itos((int)MAX_COORD);
				return false;
			}
			c[i] = (int)v.as_number();
		}
		for(int k = 0; k < 3; k++){
			o[k] = std::min(c[k], c[k + 3]);
			n[k] = std::abs(c[k] - c[k + 3]) + 1;
			if(n[k] > MAX_PREFAB_BOX){
				why = "box: "+itos(MAX_PREFAB_BOX)+" cells each way at most";
				return false;
			}
		}
		return true;
	}

	// [KIT_PREFAB_VOXELS] Entities (ids) and a box of voxels (box, air) as
	// an unnamed prefab: its base the box's low corner (else the first
	// entity's position; a cell's corner with voxels), the entities a
	// parent before its children. false with why
	bool Module::group_with_voxels(const json::Value &j, const Peer &p,
			sv_<uint64_t> &group, json::Value &pf, ss_ &why)
	{
		const json::Value &ids = j.get("ids");
		const bool box = !j.get("box").is_undefined();
		if(!ids.is_undefined() && (!ids.is_array() ||
				ids.size() > MAX_PREFAB)){
			why = "ids: at most "+itos(MAX_PREFAB)+" entities";
			return false;
		}
		if(!box && (!ids.is_array() || ids.size() < 1)){
			why = "ids: 1 to "+itos(MAX_PREFAB)+" entities, or a box";
			return false;
		}
		for(unsigned i = 0; ids.is_array() && i < ids.size(); i++){
			json::Value a = json::object();
			a.set("id", ids.at(i));
			Entity *e = entity_arg(a, "id", why);
			if(!e)
				return false;
			if(!e->kind.empty()){
				why = "entity "+itos(e->id)+" is a "+e->kind;
				return false;
			}
			// [KIT_NESTING] with what is under it
			const sv_<uint64_t> sub = group_of(e->id);
			if(sub.empty()){
				why = "entity "+itos(e->id)+" has more than "+
						itos(MAX_PREFAB)+" entities under it";
				return false;
			}
			for(uint64_t x : sub)
				if(std::find(group.begin(), group.end(), x) == group.end())
					group.push_back(x);
		}
		if(group.size() > MAX_PREFAB){
			why = "more than "+itos(MAX_PREFAB)+" entities with those under "
					"them";
			return false;
		}
		std::sort(group.begin(), group.end(), [&](uint64_t a, uint64_t b){
			const int da = depth(a), db = depth(b);
			return da != db ? da < db : a < b;
		});
		int o[3] = {0, 0, 0}, n[3] = {0, 0, 0};
		if(box && !box_arg(j, o, n, why))
			return false;
		if(!j.get("air").is_undefined() && !j.get("air").is_boolean()){
			why = "air: true or false";
			return false;
		}
		double base[3] = {0, 0, 0};
		if(box){
			for(int k = 0; k < 3; k++)
				base[k] = o[k];
		} else {
			first_place(group, base);
		}
		pf = group_prefab(group, base);
		if(box){
			auto si = m_host.scenes.find(p.scene);
			if(si == m_host.scenes.end()){
				why = "not in a scene of the app's";
				return false;
			}
			const int b[3] = {o[0], o[1], o[2]};
			const json::Value v = read_voxels(si->second, o, n, b,
					j.get("air").is_true(), why);
			if(v.is_null())
				return false;
			pf.set("voxels", v);
		}
		if(pf.stringify().size() > MAX_TYPE_SOURCE){
			why = "it is past "+itos(MAX_TYPE_SOURCE)+" bytes as a prefab";
			return false;
		}
		return true;
	}

	// [KIT_PREFAB_VOXELS] {"op": "copy", "ids": [n...], "box": [x0, y0, z0,
	// x1, y1, z1], "air": bool}: the builder's copy (an unnamed prefab,
	// the server's: a paste is a place of it), entities, a box of voxels or
	// both
	void Module::copy_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		sv_<uint64_t> group;
		json::Value pf;
		ss_ why;
		if(!group_with_voxels(j, p, group, pf, why))
			return refuse(why);
		m_clipboard[p.name] = pf;
		const json::Value &v = pf.get("voxels");
		log_i(MODULE, "%s copied %zu entities and %s", cs(p.name),
				group.size(), v.is_object() ? cs("a box of "+
				v.get("size").stringify()+" voxels ("+
				itos(v.get("kinds").size())+" kinds)") : "no voxels");
		send_state(peer);
	}

	// The positional authored entities of `ids` (1 to MAX_PREFAB, none
	// twice), or false with why
	// ([KIT_PANEL_LEFTOVERS] positionless: one with no position too, a
	// player's or a bot's not)
	bool Module::group_arg(const json::Value &j, sv_<uint64_t> &group, ss_ &why,
			bool positionless)
	{
		const json::Value &ids = j.get("ids");
		if(!ids.is_array() || ids.size() < 1 || ids.size() > MAX_PREFAB){
			why = "ids: 1 to "+itos(MAX_PREFAB)+" entities";
			return false;
		}
		for(unsigned i = 0; i < ids.size(); i++){
			json::Value a = json::object();
			a.set("id", ids.at(i));
			Entity *e = entity_arg(a, "id", why);
			if(!e)
				return false;
			if(!e->kind.empty() || (!e->has_pos && !positionless)){
				why = "entity "+itos(e->id)+" has no position to move";
				return false;
			}
			if(std::find(group.begin(), group.end(), e->id) == group.end())
				group.push_back(e->id);
		}
		// [KIT_NESTING] one under another of them goes with it
		const std::set<uint64_t> all(group.begin(), group.end());
		group.erase(std::remove_if(group.begin(), group.end(),
				[&](uint64_t id){
			return under_one_of(id, all);
		}), group.end());
		return true;
	}

	// [KIT_NESTING] Whether an entity is under one of `ids` (at any depth)
	bool Module::under_one_of(uint64_t id, const std::set<uint64_t> &ids)
	{
		auto it = m_entities.find(id);
		for(int d = 0; it != m_entities.end() && d <= MAX_NEST + 2; d++){
			if(ids.count(it->second.parent))
				return true;
			if(it->second.parent == 1)
				break;
			it = m_entities.find(it->second.parent);
		}
		return false;
	}

	// [KIT] stage 4e2: {"op": "move", "ids": [n...], "by": [dx, dy, dz],
	// "turn": degrees, "axis": [x, y, z]}: entities moved together, one edit
	// (an editor's drag of its selection), turned about their middle (the mean
	// of their positions) round a line of the world (y unless axis says) and
	// each by as much. The turn is by, not to: quick presses all count
	bool Module::move_group(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		sv_<uint64_t> group;
		if(!group_arg(j, group, why))
			return false;
		const json::Value &by = j.get("by");
		if(!by.is_undefined() && !pos_ok(by)){
			why = "by: three numbers within "+itos((int)MAX_COORD);
			return false;
		}
		const json::Value &turn = j.get("turn");
		if(!turn.is_undefined() && (!turn.is_number() ||
				!std::isfinite(turn.as_number()))){
			why = "turn: a number of degrees";
			return false;
		}
		double axis[3] = {0, 1, 0};
		const json::Value &ax = j.get("axis");
		if(!ax.is_undefined()){
			double l = 0;
			if(pos_ok(ax))
				for(unsigned k = 0; k < 3; k++){
					axis[k] = ax.at(k).as_number();
					l += axis[k] * axis[k];
				}
			if(l < 1e-9){
				why = "axis: three numbers, not all 0";
				return false;
			}
			for(int k = 0; k < 3; k++)
				axis[k] /= std::sqrt(l);
		}
		double d[3] = {0, 0, 0}, mid[3] = {0, 0, 0};
		for(unsigned k = 0; by.is_array() && k < 3; k++)
			d[k] = by.at(k).as_number();
		// [KIT_NESTING] in the world (what is under them goes with them)
		struct At { double w[3]; Turn q; };
		sm_<uint64_t, At> at;
		for(uint64_t id : group){
			At &w = at[id];
			world_of(m_entities[id], w.w, &w.q);
			for(int k = 0; k < 3; k++)
				mid[k] += w.w[k] / group.size();
		}
		const double a = turn.is_number() ? turn.as_number() : 0;
		const Turn tq = Turn::around(axis, a);
		const bool only_turn = group.size() == 1 && d[0] == 0 && d[1] == 0 &&
				d[2] == 0;
		for(uint64_t id : group){
			const Entity &e = m_entities[id];
			const At &w = at[id];
			double np[3] = {w.w[0] - mid[0], w.w[1] - mid[1], w.w[2] - mid[2]};
			tq.apply(np);
			for(int k = 0; k < 3; k++)
				np[k] += mid[k] + d[k];
			for(int k = 0; k < 3; k++)
				if(std::fabs(np[k]) > MAX_COORD){
					why = "entity "+itos(id)+" would go past "+
							itos((int)MAX_COORD);
					return false;
				}
			json::Value after = entity_json(e), pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append(grid(np[k]));
			after.set("pos", pos);
			row_turn(after, tq * w.q);
			localize(after);
			if(a == 0)
				row_turn(after, e.yaw, e.pitch, e.roll);
			// One turning where it is stays where it is in its frame (off the
			// world's grid under a turned parent)
			if(only_turn){
				json::Value own = json::array();
				for(int k = 0; k < 3; k++)
					own.append(e.pos[k]);
				after.set("pos", own);
			}
			change.push_back(std::make_pair(id, after));
		}
		ss_ list;
		for(uint64_t id : group)
			list += (list.empty() ? "" : " ")+itos(id);
		json::Value bv = json::array();
		for(int k = 0; k < 3; k++)
			bv.append(d[k]);
		what = "moved "+list+" by "+bv.stringify()+(a != 0 ? ", turned "+
				json::Value(a).stringify() : ss_());
		return true;
	}

	// [KIT] stage 4e2: {"op": "duplicate", "ids": [n...], "by": [dx, dy,
	// dz]}: a copy of the entities that far off, their links and entity
	// parameters among them made the copies' (a prefab copy's copy is a
	// plain one); [KIT_PANEL_LEFTOVERS] one with no position (a panel)
	// too, its copy under the same parent
	bool Module::duplicate(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		sv_<uint64_t> tops;
		if(!group_arg(j, tops, why, true))
			return false;
		// [KIT_NESTING] each with what is under it, the copy beside it
		// (under its parent)
		std::sort(tops.begin(), tops.end());
		sv_<uint64_t> group;
		for(uint64_t id : tops)
			for(uint64_t x : group_of(id, MAX_ENTITIES))
				group.push_back(x);
		if(group.size() > MAX_PREFAB){
			why = "more than "+itos(MAX_PREFAB)+" entities with those under "
					"them";
			return false;
		}
		const json::Value &by = j.get("by");
		if(!pos_ok(by)){
			why = "by: three numbers within "+itos((int)MAX_COORD);
			return false;
		}
		if(m_entities.size() + group.size() > MAX_ENTITIES){
			why = "the composition has "+itos(MAX_ENTITIES)+" entities";
			return false;
		}
		const uint64_t scene = scene_entity(p.scene);
		if(!scene){
			why = "the editor is in no scene of the composition's";
			return false;
		}
		const Entity &first = m_entities[group[0]];
		double base[3];
		world_of(first, base);
		const json::Value pf = group_prefab(group, base);
		for(int k = 0; k < 3; k++)
			base[k] += by.at(k).as_number();
		sv_<json::Value> rows;
		instantiate(pf, "", scene, base, m_next_id, rows);
		for(size_t i = 0; i < rows.size(); i++){
			json::Value &row = rows[i];
			const uint64_t src_parent = m_entities[group[i]].parent;
			if(std::find(tops.begin(), tops.end(), group[i]) != tops.end() &&
					src_parent != scene){
				row.set("parent", (int64_t)src_parent);
				localize(row);
			}
			// Named as a placed one is
			const json::Value &cs_ = row.get("components");
			if(cs_.size())
				row.set("name", jstr(cs_.at(0), "type")+" "+
						itos(json::jint(row, "id", 0)));
			change.push_back(std::make_pair((uint64_t)json::jint(row, "id", 0),
					row));
		}
		what = "duplicated "+itos(group.size())+" as "+itos(m_next_id)+"..."+
				itos(m_next_id + rows.size() - 1);
		m_next_id += rows.size();
		return true;
	}

	// How deep an entity is under the root
	int Module::depth(uint64_t id)
	{
		int d = 0;
		for(auto it = m_entities.find(id); it != m_entities.end() && d < 64 &&
				it->second.parent && it->first != 1; d++)
			it = m_entities.find(it->second.parent);
		return d;
	}

	// [KIT_PREFAB_ROOT] The name a builder's prefabs are under: "" if none may
	// be, "kit" being Kit's
	ss_ Module::prefab_author(const Peer &p)
	{
		ss_ author = author_of(p).substr(0, 64);
		for(char &c : author)
			if(!isalnum((unsigned char)c))
				c = '_';
		return author == "kit" ? ss_() : author;
	}

	// [KIT_PREFAB_ROOT] An edit's root of a placed prefab
	Entity* Module::root_arg(const json::Value &j, const char *key, ss_ &why)
	{
		Entity *e = entity_arg(j, key, why);
		if(e && !is_root(*e)){
			why = "entity "+itos(e->id)+" is not a placed prefab's root";
			return nullptr;
		}
		return e;
	}

	// {"op": "save_prefab", "ids": [n...], "name": n}: those entities a
	// prefab "<the builder's name>/<n>" (a new version of it if it is
	// there), in the save, placeable from then on; those entities stay as
	// they are. [KIT_PREFAB_ROOT] {"op": "save_prefab", "root": id}: the
	// new version of that copy's prefab, of what is under it (by its own
	// member numbers, new ones next, in its frame) and, if the prefab has
	// voxels or "box" names one (the world's), that box as it stands, turned
	// back to the prefab's frame ("air" as given, else as it was); it is then
	// what the prefab says, overrides and moves no more. Whichever: every copy
	// follows (rebuilds()). A prefab that was deleted comes back so.
	bool Module::save_prefab(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		const ss_ author = prefab_author(p);
		if(author.empty()){
			why = "a builder's prefabs are under their name, and it is \""+
					p.name.substr(0, 64)+"\"";
			return false;
		}
		Entity *root = nullptr;
		ss_ short_name = jstr(j, "name");
		if(!j.get("root").is_undefined()){
			root = root_arg(j, "root", why);
			if(!root)
				return false;
			// [KIT_PREFAB_BENCH] not of a box its voxels are not in yet
			if(active_session() && active_session()->stamp.is_object()){
				why = "its voxels are still being laid out here: try again in a moment";
				return false;
			}
			const ss_ of = jstr(root->prefab, "of");
			if(of.compare(0, author.size() + 1, author+"/") != 0){
				why = of+" is "+(of.compare(0, 4, "kit/") == 0 ? ss_("Kit's") :
						"not yours")+": Make prefab makes one of your own of it";
				return false;
			}
			short_name = of.substr(author.size() + 1);
		}
		if(!name_ok(short_name)){
			why = "name: letters, digits and _";
			return false;
		}
		const ss_ name = author+"/"+short_name;
		m_bad_prefabs.erase(name);
		const json::Value *old = prefab(name);
		if(old && !jstr(*old, "package").empty()){
			why = name+" is the package "+jstr(*old, "package")+"'s";
			return false;
		}
		sv_<uint64_t> group;
		json::Value pf;
		if(root){
			group = group_of(root->id);
			if(group.empty()){
				why = "more than "+itos(MAX_PREFAB)+" entities under it";
				return false;
			}
			group.erase(group.begin());
			std::sort(group.begin(), group.end(), [&](uint64_t a, uint64_t b){
				const int da = depth(a), db = depth(b);
				return da != db ? da < db : a < b;
			});
			// Its members' numbers kept (what other copies know them by); a
			// new one's past any there was, or else the lowest free
			std::map<uint64_t, int64_t> numbers;
			std::set<int64_t> used;
			int64_t next = 1;
			for(uint64_t id : group){
				const json::Value &bt = m_entities[id].built;
				if((uint64_t)json::jint(bt, "by", 0) != root->id)
					continue;
				numbers[id] = json::jint(bt, "member", 0);
				used.insert(numbers[id]);
				next = std::max(next, numbers[id] + 1);
			}
			const json::Value empty = json::array();
			const json::Value &was = old ? old->get("entities") : empty;
			for(unsigned i = 0; i < was.size(); i++)
				next = std::max(next, json::jint(was.at(i), "id", 0) + 1);
			for(uint64_t id : group){
				if(numbers.count(id))
					continue;
				if(next > (int64_t)MAX_PREFAB)
					next = 1;
				while(used.count(next))
					next++;
				numbers[id] = next;
				used.insert(next++);
			}
			const double zero[3] = {0, 0, 0};
			pf = group_prefab(group, zero, root->id, &numbers);
			// [KIT_FREE_PREFAB] a free one has no voxels in the world to read:
			// the prefab's stay as they are
			const bool free = is_free(*root);
			const bool box = !free && !j.get("box").is_undefined();
			const json::Value none;
			const json::Value &ov = old ? old->get("voxels") : none;
			if(free && ov.is_object()){
				pf.set("voxels", ov);
			} else if(!free && (box || ov.is_object())){
				int base[3], k = 0, o[3], n[3];
				if(!root_frame(*root, base, k, why))
					return false;
				if(box){
					int wo[3], wn[3];
					if(!box_arg(j, wo, wn, why))
						return false;
					// Its corners in the prefab's frame
					int x0 = wo[0] - base[0], z0 = wo[2] - base[2];
					int x1 = x0 + wn[0] - 1, z1 = z0 + wn[2] - 1;
					turn_cell(x0, z0, 4 - k);
					turn_cell(x1, z1, 4 - k);
					o[0] = base[0] + std::min(x0, x1);
					o[1] = wo[1];
					o[2] = base[2] + std::min(z0, z1);
					n[0] = std::abs(x1 - x0) + 1;
					n[1] = wn[1];
					n[2] = std::abs(z1 - z0) + 1;
				} else {
					placed_box(ov, base, 0, o, n);
				}
				auto si = m_host.scenes.find(p.scene);
				if(si == m_host.scenes.end()){
					why = "not in a scene of the app's";
					return false;
				}
				const bool air = j.get("air").is_undefined() ?
						ov.get("air").is_true() : j.get("air").is_true();
				const json::Value v = read_voxels(si->second, o, n, base, air, why,
						nullptr, k);
				if(v.is_null())
					return false;
				pf.set("voxels", v);
			}
			if(pf.stringify().size() > MAX_TYPE_SOURCE){
				why = "it is past "+itos(MAX_TYPE_SOURCE)+" bytes as a prefab";
				return false;
			}
		// [KIT_PREFAB_VOXELS] "box" (and "air"): a box of voxels in it too;
		// "clipboard": true: the builder's copy named
		} else if(j.get("clipboard").is_true()){
			auto ci = m_clipboard.find(p.name);
			if(ci == m_clipboard.end()){
				why = "nothing copied (the copy op)";
				return false;
			}
			pf = ci->second.deepcopy();
			if(!j.get("air").is_undefined() && pf.get("voxels").is_object()){
				json::Value v = pf.get("voxels").deepcopy();
				v.set("air", j.get("air").is_true());
				pf.set("voxels", v);
			}
		} else if(!group_with_voxels(j, p, group, pf, why)){
			return false;
		}
		const int64_t version = old ? json::jint(*old, "version", 1) + 1 :
				root ? json::jint(root->prefab, "version", 0) + 1 : 1;
		pf.set("author", author);
		pf.set("name", short_name);
		pf.set("version", version);
		if(pf.get("voxels").is_object())
			pf.set("voxels_version", old && old->get("voxels").stringify() ==
					pf.get("voxels").stringify() ? voxels_version(*old) : version);
		if(old && old->get("published").is_true())
			pf.set("published", true);
		// [KIT_API_1] the old row's keys a newer Kit wrote
		if(old)
			put_rest(pf, rest_of(*old, {"format", "kit", "api", "author", "name",
					"group", "version", "entities", "root", "voxels",
					"voxels_version", "published"}));
		if(!check_prefab(pf, why))
			return false;
		// [KIT_DRAFT_TYPES] The prefab is the game's at once, its types not
		// simplified: a type's name as a string anywhere counts (local_used())
		if(m_types_of){
			const ss_ text = pf.stringify();
			for(const ss_ &t : type_changes(*active_session()))
				if(text.find("\""+t+"\"") != ss_::npos){
					why = "it uses "+t+", which is changed in this draft only, "
							"and a prefab is the whole game's at once: publish "
							"the draft first";
					return false;
				}
		}
		// The copies that will follow, at their most
		size_t follow = 0;
		for(auto &x : m_entities)
			if(authored(x.second) && is_root(x.second) &&
					jstr(x.second.prefab, "of") == name)
				follow++;
		if(m_entities.size() + follow * pf.get("entities").size() >
				MAX_ENTITIES){
			why = "its "+itos(follow)+" copies would take the composition past "+
					itos(MAX_ENTITIES)+" entities";
			return false;
		}
		m_store->set("prefab:"+name, pf.stringify());
		m_prefabs[name] = pf;
		m_prefab_palette.insert(name);
		// [KIT_BROADCAST_SESSION] builders in every session see it in their
		// palette
		each_session([&]{
			for(auto &o : m_peers)
				if(o.second.editing)
					send_state(o.first);
		});
		// [KIT_TOOLS_2] an item type's look may be it
		for(auto &it : m_item_types)
			if(jstr(it.second, "look") == name){
				send_item_types(-1);
				break;
			}
		// [KIT_PREFAB_ROOT] The copy saved: what it is is what the prefab says
		if(root){
			std::set<uint64_t> in_group(group.begin(), group.end());
			const json::Value &ms = pf.get("entities");
			for(size_t i = 0; i < group.size(); i++){
				Entity copy = m_entities[group[i]];
				if(in_group.count((uint64_t)json::jint(copy.built, "by", 0)))
					continue;
				json::Value bt = json::object();
				bt.set("by", (int64_t)root->id);
				bt.set("member", json::jint(ms.at((unsigned)i), "id", 0));
				copy.built = bt;
				for(Instance &in : copy.comps)
					in.overrides.clear();
				change.push_back(std::make_pair(copy.id, entity_json(copy)));
			}
			Entity r = *root;
			r.prefab = root->prefab.deepcopy();
			r.prefab.set("of", name);
			r.prefab.set("version", version);
			if(pf.get("voxels").is_object())
				r.prefab.set("voxels", voxels_version(pf));
			change.push_back(std::make_pair(r.id, entity_json(r)));
		}
		m_follow = name;
		m_follow_source = root ? root->id : 0;
		if(active_session() && active_session()->bench)
			m_bench_saved = name;
		const json::Value &vx = pf.get("voxels");
		what = "saved prefab "+name+" version "+itos(version)+" of "+
				itos(pf.get("entities").size())+" entities"+(vx.is_object() ?
				" and a box of "+vx.get("size").stringify()+" voxels"+
				(vx.get("air").is_true() ? " (air replaces)" : "") : ss_());
		return true;
	}

	// [KIT_PREFAB_ROOT] {"op": "stamp", "id": root, "clear": bool, "from":
	// [x, y, z, yaw] (the world's), "merge": bool}: the prefab's voxels written
	// at the root's place and turn. clear: all cells of a box emptied first,
	// terrain too: the box at `from` (a move's, where it was), else the one it
	// is stamped in. merge: one undo with the root's move just before. Its
	// voxels are this version's on the root from then on
	bool Module::stamp(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = root_arg(j, "id", why);
		if(!e)
			return false;
		const ss_ of = jstr(e->prefab, "of");
		const json::Value *pf = prefab(of);
		if(!pf){
			why = "the prefab "+of+" is gone: nothing to stamp";
			return false;
		}
		const json::Value &vx = pf->get("voxels");
		if(!vx.is_object()){
			why = "the prefab "+of+" has no voxels";
			return false;
		}
		// [KIT_FREE_PREFAB] "only_clear": what a switch to free leaves, its
		// box emptied and nothing stamped; else a free one has no stamp
		const bool only_clear = j.get("only_clear").is_true();
		if(is_free(*e) && !only_clear){
			why = "entity "+itos(e->id)+" is a free object: nothing to stamp";
			return false;
		}
		ss_ scene;
		scene_of(*e, &scene);
		if(scene != p.scene || !m_host.scenes.count(p.scene)){
			why = "entity "+itos(e->id)+" is in another scene";
			return false;
		}
		int base[3], k = 0;
		if(!root_frame(*e, base, k, why))
			return false;
		m_paste.vox = vx;
		for(int i = 0; i < 3; i++)
			m_paste.base[i] = base[i];
		m_paste.turn = k;
		m_paste.set = true;
		m_paste.merge = j.get("merge").is_true();
		m_paste.clear = j.get("clear").is_true() || only_clear;
		m_paste.only_clear = only_clear;
		if(m_paste.clear){
			int cb[3] = {base[0], base[1], base[2]}, ck = k;
			const json::Value &from = j.get("from");
			if(!from.is_undefined()){
				if(!from.is_array() || from.size() != 4){
					why = "from: [x, y, z, yaw]";
					return false;
				}
				for(unsigned i = 0; i < 4; i++)
					if(!from.at(i).is_number() ||
							!std::isfinite(from.at(i).as_number()) ||
							std::fabs(from.at(i).as_number()) > MAX_COORD){
						why = "from: [x, y, z, yaw]";
						return false;
					}
				const double fy = from.at(3u).as_number();
				if(std::fmod(fy, 90.0) != 0){
					why = "from: a yaw of a multiple of 90";
					return false;
				}
				for(unsigned i = 0; i < 3; i++)
					cb[i] = (int)std::floor(from.at(i).as_number() + 0.5);
				ck = (((int)fy / 90) % 4 + 4) % 4;
			}
			placed_box(vx, cb, ck, m_paste.clear_at, m_paste.clear_size);
		}
		Entity copy = *e;
		copy.prefab = e->prefab.deepcopy();
		if(!only_clear)
			copy.prefab.set("voxels", voxels_version(*pf));
		change.push_back(std::make_pair(e->id, entity_json(copy)));
		what = (only_clear ? "cleared the stamp of " : "stamped ")+of+" on "+
				itos(e->id);
		return true;
	}

	// [KIT_PREFAB_ROOT] {"op": "prefab_detach", "id": root}: the root gone,
	// what is under it plain entities under its parent, where they are; the
	// voxels stay. (Links to the root: it has no inputs.)
	bool Module::detach_prefab(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = root_arg(j, "id", why);
		if(!e)
			return false;
		const uint64_t id = e->id, up = e->parent;
		const ss_ of = jstr(e->prefab, "of");
		size_t n = 0;
		for(auto &x : m_entities){
			if(!authored(x.second) || x.first == id)
				continue;
			const bool under = x.second.parent == id;
			const bool by = (uint64_t)json::jint(x.second.built, "by", 0) == id;
			if(!under && !by)
				continue;
			Entity copy = x.second;
			if(by){
				copy.built = json::Value();
				for(Instance &in : copy.comps)
					in.overrides.clear();
				n++;
			}
			json::Value row = entity_json(copy);
			if(under){
				row = world_row(copy);
				row.set("parent", (int64_t)up);
				localize(row);
			}
			change.push_back(std::make_pair(x.first, row));
		}
		change.push_back(std::make_pair(id, json::null()));
		what = "detached "+itos(n)+" entities from the copy "+itos(id)+" of "+of;
		return true;
	}

	// [KIT_PREFAB_ROOT] {"op": "prefab_reset", "id", "comp", "param"}: a copy's
	// member's parameter the prefab's again, no longer its own
	bool Module::reset_param(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = nullptr;
		Instance *in = instance_arg(j, e, why);
		if(!in)
			return false;
		const uint64_t by = (uint64_t)json::jint(e->built, "by", 0);
		// [KIT_SYMMETRY] a copy's: commit() gives it its source's again
		if(copy_by(*e)){
			const ss_ param = jstr(j, "param");
			if(!in->overrides.count(param)){
				why = "its "+param.substr(0, 64)+" is not its own";
				return false;
			}
			const json::Value row = entity_json(*e).deepcopy();
			json::Value cs_ = row.get("components");
			json::Value cj = cs_.at((unsigned)(in - &e->comps[0]));
			json::Value ov = json::array();
			for(const ss_ &o : in->overrides)
				if(o != param)
					ov.append(o);
			cj.set("overrides", ov);
			cs_.set_at((unsigned)(in - &e->comps[0]), cj);
			json::Value out = row;
			out.set("components", cs_);
			change.push_back(std::make_pair(e->id, out));
			what = "entity "+itos(e->id)+"'s "+param+" is its source's again";
			return true;
		}
		auto ri = m_entities.find(by);
		if(ri == m_entities.end() || !is_root(ri->second)){
			why = "entity "+itos(e->id)+" is not a prefab's member";
			return false;
		}
		const ss_ param = jstr(j, "param"), of = jstr(ri->second.prefab, "of");
		if(!in->overrides.count(param)){
			why = "its "+param.substr(0, 64)+" is not its own";
			return false;
		}
		const json::Value *pf = prefab(of);
		if(!pf){
			why = "the prefab "+of+" is gone: nothing to reset to";
			return false;
		}
		const size_t ci = in - &e->comps[0];
		const json::Value &ms = pf->get("entities");
		const int64_t lid = json::jint(e->built, "member", 0);
		json::Value decl = m_types[in->type].decl.get("params").get(param);
		json::Value v = decl.get("default");
		bool member = false;
		for(unsigned i = 0; i < ms.size(); i++){
			if(json::jint(ms.at(i), "id", 0) != lid)
				continue;
			const json::Value &cs_ = ms.at(i).get("components");
			if(ci < cs_.size() && full_type(jstr(cs_.at((unsigned)ci), "type")) ==
					in->type){
				member = true;
				const json::Value &pv = cs_.at((unsigned)ci).get("params").
						get(param);
				if(!pv.is_undefined())
					v = pv;
			}
		}
		if(!member){
			why = "the prefab "+of+" has no such member now";
			return false;
		}
		// An entity's: the member's number made this copy's
		if(jstr(decl, "type") == "entity"){
			int64_t to = 0;
			for(auto &x : m_entities)
				if((uint64_t)json::jint(x.second.built, "by", 0) == by &&
						v.is_number() && json::jint(x.second.built, "member", 0) ==
						(int64_t)v.as_number())
					to = (int64_t)x.first;
			v = json::Value(to);
		}
		const ss_ bad = check_param(decl, v);
		if(!bad.empty()){
			why = "the prefab's "+param+" is "+bad;
			return false;
		}
		Entity copy = *e;
		copy.comps[ci].params = in->params.deepcopy();
		copy.comps[ci].params.set(param, v);
		copy.comps[ci].overrides.erase(param);
		change.push_back(std::make_pair(e->id, entity_json(copy)));
		what = "reset "+itos(e->id)+"'s "+in->type+" "+param+" to the prefab's "+
				v.stringify();
		return true;
	}

	// [KIT_PREFAB_ROOT] A row of an entity or a prefab's member: what it names
	// of prefab `from` by `to`. Whether it named it
	bool Module::row_prefab_renamed(json::Value &row, const ss_ &from, const ss_ &to)
	{
		bool any = false;
		if(jstr(row.get("prefab"), "of") == from){
			json::Value pi = row.get("prefab").deepcopy();
			pi.set("of", to);
			row.set("prefab", pi);
			any = true;
		}
		const json::Value &cs0 = row.get("components");
		if(!cs0.is_array())
			return any;
		json::Value cs_ = cs0.deepcopy();
		bool in_params = false;
		for(unsigned c = 0; c < cs_.size(); c++){
			json::Value cj = cs_.at(c), ps = cj.get("params");
			auto t = m_types.find(full_type(jstr(cj, "type")));
			if(!ps.is_object() || t == m_types.end())
				continue;
			const json::Value &decl = t->second.decl.get("params");
			for(json::Iterator it(decl); decl.is_object() && it; ++it)
				if(jstr(*it, "type") == "prefab" && jstr(ps, it.key().c_str()) == from){
					ps.set(it.key(), to);
					in_params = true;
				}
			cj.set("params", ps);
			cs_.set_at(c, cj);
		}
		if(in_params)
			row.set("components", cs_);
		return any || in_params;
	}

	// [KIT_PREFAB_ROOT] What in a prefab or an entity's parameters names a
	// prefab, for a refusal; "" none
	ss_ Module::prefab_named_by(const ss_ &name)
	{
		for(const ss_ &k : m_store->list("prefab:")){
			if(k.substr(7) == name)
				continue;
			const json::Value *pf = prefab(k.substr(7));
			const json::Value empty = json::array();
			const json::Value &es = pf ? pf->get("entities") : empty;
			for(unsigned i = 0; i < es.size(); i++){
				json::Value row = es.at(i).deepcopy();
				row.del_key("prefab");
				if(row_prefab_renamed(row, name, name))
					return "the prefab "+k.substr(7);
			}
		}
		ss_ by;
		each_session([&]{
			for(auto &x : m_entities){
				if(!by.empty() || !authored(x.second))
					continue;
				json::Value row = entity_json(x.second);
				row.del_key("prefab");
				if(row_prefab_renamed(row, name, name))
					by = "entity "+itos(x.first);
			}
		});
		return by;
	}

	// [KIT_PREFAB_ROOT] A prefab that this builder may rename or delete, with
	// why not: their own, of a row, no package's
	const json::Value* Module::own_prefab(const Peer &p, const ss_ &name, ss_ &why)
	{
		const json::Value *pf = prefab(name);
		const ss_ author = prefab_author(p);
		ss_ row;
		if(!pf)
			why = "no prefab \""+name.substr(0, 130)+"\"";
		else if(!jstr(*pf, "package").empty())
			why = name+" is the package "+jstr(*pf, "package")+"'s";
		else if(name.compare(0, 4, "kit/") == 0)
			why = name+" is Kit's";
		else if(author.empty() || name.compare(0, author.size() + 1,
				author+"/") != 0 || !m_store->get("prefab:"+name, row))
			why = name+" is not yours";
		return why.empty() ? pf : nullptr;
	}

	// {"op": "prefab_rename", "name": "<author>/<n>", "to": m}: the prefab
	// under the other name, and what names it: its copies in every session,
	// their undo, other prefabs, parameters and item types' looks. Refused if
	// it went into a package (others' copies know it by its name)
	void Module::rename_prefab(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ name = jstr(j, "name"), to = jstr(j, "to");
		ss_ why;
		const json::Value *pf = own_prefab(p, name, why);
		if(!pf)
			return refuse(why);
		if(pf->get("published").is_true())
			return refuse(name+" is published in a package: its name stays");
		if(!name_ok(to))
			return refuse("to: letters, digits and _");
		const ss_ new_name = prefab_author(p)+"/"+to;
		m_bad_prefabs.erase(new_name);
		if(prefab(new_name))
			return refuse("there is a prefab "+new_name+" already");
		json::Value row = pf->deepcopy();
		row.set("name", to);
		m_store->remove("prefab:"+name);
		m_store->set("prefab:"+new_name, row.stringify());
		m_prefabs.erase(name);
		m_prefabs[new_name] = row;
		m_prefab_palette.erase(name);
		m_prefab_palette.insert(new_name);
		for(const ss_ &k : m_store->list("prefab:")){
			const json::Value *other = prefab(k.substr(7));
			if(!other)
				continue;
			json::Value o = other->deepcopy(), es = o.get("entities");
			bool any = false;
			for(unsigned i = 0; es.is_array() && i < es.size(); i++){
				json::Value m = es.at(i);
				if(row_prefab_renamed(m, name, new_name)){
					es.set_at(i, m);
					any = true;
				}
			}
			if(any){
				o.set("entities", es);
				m_store->set(k, o.stringify());
				m_prefabs[k.substr(7)] = o;
			}
		}
		size_t copies = 0;
		const ss_ short_old = name.substr(name.find('/') + 1);
		each_session([&]{
			sv_<std::pair<uint64_t, json::Value>> change;
			for(auto &x : m_entities){
				if(!authored(x.second))
					continue;
				json::Value r = entity_json(x.second);
				if(!row_prefab_renamed(r, name, new_name))
					continue;
				if(is_root(x.second)){
					copies++;
					// One still named as it was placed
					if(x.second.name == short_old+" "+itos(x.first))
						r.set("name", to+" "+itos(x.first));
				}
				change.push_back(std::make_pair(x.first, r));
			}
			if(!change.empty())
				commit(change, nullptr);
			for(auto &u : m_undo)
				for(Change &c : u.second)
					for(auto &b : c.before)
						if(b.second.is_object())
							row_prefab_renamed(b.second, name, new_name);
		});
		bool looks = false;
		for(auto &it : m_item_types)
			if(jstr(it.second, "look") == name){
				it.second.set("look", new_name);
				m_store->set("item:"+it.first, it.second.stringify());
				looks = true;
			}
		if(looks)
			send_item_types(-1);
		log_i(MODULE, "%s renamed the prefab %s to %s (%zu copies)", cs(p.name),
				cs(name), cs(new_name), copies);
		each_session([&]{
			sync_free_objects();
			for(auto &o : m_peers)
				if(o.second.editing)
					send_state(o.first);
		});
	}

	// {"op": "prefab_delete", "name": "<author>/<n>"}: the prefab gone. Copies
	// placed stay as they are, their "of" naming nothing: they follow nothing,
	// and a Save to prefab on one makes it again. What must find it (an item's
	// look, a parameter, another prefab's parameter) refuses it
	void Module::delete_prefab(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ name = jstr(j, "name");
		ss_ why;
		if(!own_prefab(p, name, why))
			return refuse(why);
		for(auto &it : m_item_types)
			if(jstr(it.second, "look") == name)
				return refuse(name+" is the look of the item "+it.first);
		const ss_ by = prefab_named_by(name);
		if(!by.empty())
			return refuse(by+" names "+name+" in a parameter");
		m_store->remove("prefab:"+name);
		m_prefabs.erase(name);
		m_prefab_palette.erase(name);
		m_bad_prefabs.erase(name);
		log_i(MODULE, "%s deleted the prefab %s", cs(p.name), cs(name));
		each_session([&]{
			sync_free_objects();
			for(auto &o : m_peers)
				if(o.second.editing)
					send_state(o.first);
		});
	}

	bool Module::is_generator(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(m_types[in.type].handlers.count("on_build"))
				return true;
		return false;
	}

	// The composition's generators (an authored entity with an on_build
	// type, not a copy's): {id, name, type, scene, children (built by it
	// now), comp (its index), building (a build under way), last: {time,
	// by, ok, children, kept, gone, ms, why | log, live}}
	json::Value Module::generators_json(const ss_ &only_scene)
	{
		json::Value out = json::array();
		std::map<uint64_t, size_t> kids;
		for(auto &x : m_entities)
			if(const int64_t by = json::jint(x.second.built, "by", 0))
				kids[(uint64_t)by]++;
		for(auto &x : m_entities){
			const Entity &e = x.second;
			ss_ sn;
			scene_of(e, &sn);
			if(!authored(e) || !is_generator(e) || copy_by(e) ||
					(only_scene != "*" && sn != only_scene))
				continue;
			json::Value g = json::object();
			g.set("id", (int64_t)e.id);
			g.set("name", e.name);
			for(size_t i = 0; i < e.comps.size(); i++)
				if(m_types[e.comps[i].type].handlers.count("on_build")){
					g.set("type", e.comps[i].type);
					g.set("comp", (int64_t)i);
					break;
				}
			g.set("scene", sn);
			g.set("children", (int64_t)kids[e.id]);
			// [KIT_BUILD_SLICED] its build under way (its children the last's)
			if(building(e.id))
				g.set("building", true);
			auto ri = m_gen_runs.find(e.id);
			if(ri != m_gen_runs.end()){
				const GenRun &r = ri->second;
				json::Value l = json::object();
				l.set("time", utc_text(r.t));
				l.set("by", r.by);
				l.set("ok", r.ok);
				if(r.ok){
					l.set("children", (int64_t)r.children);
					l.set("kept", (int64_t)r.kept);
					l.set("gone", (int64_t)r.gone);
				} else {
					l.set("why", r.why);
				}
				l.set("ms", (int64_t)(r.us / 1000));
				if(r.log.size())
					l.set("log", r.log);
				if(r.live)
					l.set("live", true);
				g.set("last", l);
			}
			out.append(g);
		}
		return out;
	}

	// A generator's build, run as the entity is after an edit (it may be
	// a new one, not in the tree yet): its children as a prefab's members
	// (their positions its frame's), checked as a prefab's, MAX_BUILT at
	// most, no generators, root, World or environment types among them;
	// metered as a handler's run
	bool Module::build_of(const Entity &e, size_t comp, json::Value &pf, ss_ &why,
			int64_t *spent_out)
	{
		Run r;
		r.entity = e.id;
		r.comp = comp;
		r.handler = "on_build";
		ss_ answer, error;
		bool runaway = false;
		int64_t spent = 0;
		// (4z37i) "kit:generating" {"on"} to those in its scene (every
		// scene's for one on the root) around the run: their client says
		// Generating... while it lasts past 0.3 s (ui.lua)
		ss_ gen_scene;
		scene_of(e, &gen_scene);
		generating(gen_scene, true);
		m_building = true;
		const bool called = box_call(request_of(e, e.comps[comp], r), answer,
				error, &runaway, &spent);
		m_building = false;
		generating(gen_scene, false);
		if(spent_out)
			*spent_out = spent;
		auto it = m_entities.find(e.id);
		if(it != m_entities.end() && comp < it->second.comps.size())
			it->second.comps[comp].spent += spent;
		if(!called){
			why = runaway ? "on_build ran past its budget" : "on_build: "+error;
			add_log(e.id, why);
			return false;
		}
		return build_answer(e, comp, answer, pf, why);
	}

	// (4z37i) "kit:generating" {"on"} to those in a scene ("": every
	// scene's, a generator on the root)
	void Module::generating(const ss_ &gen_scene, bool on)
	{
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &o : m_peers)
				if(gen_scene.empty() || o.second.scene == gen_scene)
					inetwork->send(o.first, "kit:generating",
							on ? "{\"on\": true}" : "{\"on\": false}");
		});
	}

	// on_build's answer as the build's children (build_of())
	bool Module::build_answer(const Entity &e, size_t comp, const ss_ &answer,
			json::Value &pf, ss_ &why)
	{
		const json::Value fx = json::load_string(answer.c_str());
		const json::Value &lines = fx.get("log");
		for(unsigned i = 0; i < lines.size(); i++)
			if(lines.at(i).is_string()){
				add_log(e.id, lines.at(i).as_string());
				m_build_log.append(lines.at(i));
			}
		const json::Value &b = fx.get("build");
		const json::Value &es = b.get("entities");
		pf = json::object();
		pf.set("format", "kit_prefab");
		pf.set("entities", es.is_array() ? es : json::array());
		if(!b.get("voxels").is_undefined())
			pf.set("voxels", b.get("voxels"));
		const size_t most = m_types[e.comps[comp].type].children;
		if(pf.get("entities").size() > most){
			why = "on_build makes "+itos(pf.get("entities").size())+
					" children, past "+itos(most);
			return false;
		}
		if(pf.get("entities").size() == 0 && pf.get("voxels").is_undefined())
			return true;
		// A link to 0 is to the generator itself, (4z37f) one with
		// "to_entity" to an entity of the composition's: aside ("to_self":
		// [[member, component, output, input, its entity]...]), its input
		// that entity's
		json::Value ms0 = pf.get("entities"), self_links = json::array();
		for(unsigned i = 0; i < ms0.size(); i++){
			json::Value m = ms0.at(i), cs_ = m.get("components");
			for(unsigned k = 0; cs_.is_array() && k < cs_.size(); k++){
				json::Value cj = cs_.at(k);
				const json::Value &ls = cj.get("links");
				json::Value keep = json::array();
				for(unsigned l = 0; l < ls.size(); l++){
					const int64_t out_id = json::jint(ls.at(l), "to_entity", 0);
					if(json::jint(ls.at(l), "to", -1) != 0 && !out_id){
						keep.append(ls.at(l));
						continue;
					}
					const ss_ input = jstr(ls.at(l), "input");
					auto oi = m_entities.find((uint64_t)out_id);
					const bool outside = out_id != 0;
					if(outside && (oi == m_entities.end() || out_id == (int64_t)e.id ||
							!authored(oi->second) || !oi->second.kind.empty())){
						why = "on_build: child "+itos(i + 1)+" links to entity "+
								itos(out_id)+", which is not an entity of the composition";
						return false;
					}
					bool ok = false;
					for(const Instance &in : outside ? oi->second.comps : e.comps)
						ok = ok || m_types[in.type].inputs.count(input);
					if(!ok){
						why = "on_build: child "+itos(i + 1)+" links to "+
								(outside ? "entity "+itos(out_id)+"'s " :
								ss_("the generator's "))+input.substr(0, 64)+
								", which it does not have";
						return false;
					}
					json::Value sl = json::array();
					sl.append(json::jint(m, "id", 0));
					sl.append((int64_t)k);
					sl.append(jstr(ls.at(l), "output"));
					sl.append(input);
					sl.append(outside ? out_id : (int64_t)e.id);
					self_links.append(std::move(sl));
				}
				cj.set("links", std::move(keep));
				cs_.set_at(k, std::move(cj));
			}
			m.set("components", std::move(cs_));
			ms0.set_at(i, std::move(m));
		}
		pf.set("entities", ms0);
		if(!check_prefab(pf, why, std::max(MAX_PREFAB, most))){
			why = "on_build: "+why;
			return false;
		}
		for(unsigned i = 0; i < self_links.size(); i++){
			const json::Value &sl = self_links.at(i);
			const json::Value &cs_ = ms0.at((unsigned)sl.at(0u).as_number() -
					1).get("components");
			const ss_ type = full_type(jstr(cs_.at((unsigned)sl.at(1u).
					as_number()), "type"));
			if(!m_types[type].outputs.count(sl.at(2u).as_string())){
				why = "on_build: a link from an output that "+type+" does not have";
				return false;
			}
		}
		pf.set("to_self", self_links);
		const json::Value &ms = pf.get("entities");
		// Its children's levels under it, the generator's own under the
		// root's with them MAX_NEST at most
		std::map<int64_t, int> level;
		const int at = depth(e.parent) + 1;
		for(unsigned i = 0; i < ms.size(); i++){
			const int64_t pm = json::jint(ms.at(i), "parent", 0);
			const int l = (pm ? level[pm] : 0) + 1;
			level[json::jint(ms.at(i), "id", 0)] = l;
			if(at + l > MAX_NEST){
				why = "on_build: its children nest past "+itos(MAX_NEST)+
						" levels";
				return false;
			}
		}
		for(unsigned i = 0; i < ms.size(); i++){
			const json::Value &cs_ = ms.at(i).get("components");
			for(unsigned k = 0; k < cs_.size(); k++){
				const Type &t = m_types[full_type(jstr(cs_.at(k), "type"))];
				if(t.handlers.count("on_build") || t.root || t.world ||
						t.environment){
					why = "on_build: child "+itos(i + 1)+" is a "+
							jstr(cs_.at(k), "type")+(t.handlers.count("on_build") ?
							": a generator builds no generators" :
							", which goes on the root or a scene");
					return false;
				}
			}
		}
		return true;
	}

	void Module::send_due_states()
	{
		const std::set<std::pair<uint64_t, size_t>> due = m_state_due;
		m_state_due.clear();
		for(auto &d : due){
			if(d.first && !m_sessions.count(d.first))
				continue;
			SessionScope sc(*this, d.first);
			auto pi = m_peers.find(d.second);
			if(pi != m_peers.end() && pi->second.editing)
				send_state(d.second);
		}
	}

	bool Module::building(uint64_t id)
	{
		for(const SlicedBuild &b : m_sliced)
			if(b.id == id)
				return true;
		return false;
	}

	// The box's coroutine of b gone
	void Module::build_drop_box(SlicedBuild &b)
	{
		SessionScope sc(*this, b.session); // (its box, [KIT_DRAFT_TYPES])
		if(m_box && b.box == m_box_n){
			ss_ a, e;
			box_call("X"+itos(b.n), a, e);
		}
		b.box = 0;
	}
	// b ended or dropped (not in m_sliced): Generating... off in its scene
	// unless another there goes on
	void Module::build_off(const SlicedBuild &b)
	{
		for(const SlicedBuild &o : m_sliced)
			if(o.session == b.session && o.scene == b.scene)
				return;
		if(b.session && !m_sessions.count(b.session))
			return;
		SessionScope sc(*this, b.session);
		generating(b.scene, false);
	}
	// Those matching f dropped
	void Module::build_cancel(const std::function<bool(const SlicedBuild&)> &f)
	{
		for(auto it = m_sliced.begin(); it != m_sliced.end();){
			if(!f(*it)){
				++it;
				continue;
			}
			SlicedBuild b = *it;
			it = m_sliced.erase(it);
			build_drop_box(b);
			build_off(b);
			log_i(MODULE, "Entity %s's build under way dropped", cs(itos(b.id)));
			if(b.mcp)
				mcp_answer(b.peer, b.what+"; "+itos(b.id)+"'s build under way "
						"dropped: an edit after it built it again or undid it", false);
		}
	}

	// One slice of b, in its session: 1 ended (b.answer), 0 under way, -1
	// failed (why)
	int Module::build_slice(SlicedBuild &b, ss_ &why)
	{
		if(!m_box){
			why = "on_build: no box";
			return -1;
		}
		const int64_t cap = BUILD_CAP * build_unit();
		ss_ req, ms = itos(box_interp() ? BUILD_SLICE_MS_INTERP :
				BUILD_SLICE_MS);
		if(b.box != m_box_n){
			// (again from its start in a new box)
			req = "B"+itos(b.n)+" "+ms;
			req += '\0';
			req += b.request;
			b.box = m_box_n;
		} else {
			req = "Y"+itos(b.n)+" "+ms;
		}
		ss_ answer, error;
		bool runaway = false, pending = false;
		int64_t spent = 0;
		const int64_t t0 = interface::os::time_us();
		m_building = true;
		m_build_left = std::max<int64_t>(1, cap - b.spent);
		const bool called = box_call(req, answer, error, &runaway, &spent,
				nullptr, &pending);
		m_building = false;
		m_build_left = 0;
		b.worst = std::max(b.worst, interface::os::time_us() - t0);
		b.spent += spent;
		b.slices++;
		b.tick = m_tick_n;
		m_meter.spent += spent;
		auto it = m_entities.find(b.id);
		if(it != m_entities.end() && b.comp < it->second.comps.size())
			it->second.comps[b.comp].spent += spent;
		if(called && !pending){
			b.answer = answer;
			return 1;
		}
		if(called && b.spent < cap)
			return 0;
		why = runaway || called ? "on_build ran past its budget" :
				"on_build: "+error;
		build_drop_box(b);
		add_log(b.id, why);
		return -1;
	}

	// e's build started, its first slice run: 1 ended (pf), 0 under way
	// (m_sliced's last), -1 refused (why); spent the slice's. One under way
	// of the same generator dropped (by's own edit's: its step joined)
	int Module::build_start(const Entity &e, size_t comp, json::Value &pf, ss_ &why,
			int64_t &spent, bool live, const ss_ &by)
	{
		uint64_t joins = 0;
		for(const SlicedBuild &o : m_sliced)
			if(o.id == e.id && o.live == live && o.bound && o.by == by)
				joins = o.step;
		build_cancel([&](const SlicedBuild &o){
			return o.id == e.id && o.live == live;
		});
		SlicedBuild b;
		b.n = ++m_sliced_n;
		b.id = e.id;
		b.comp = comp;
		b.session = m_active;
		b.key = build_key(e, comp);
		b.live = live;
		b.joins = joins;
		b.t0 = interface::os::time_us();
		Run r;
		r.entity = e.id;
		r.comp = comp;
		r.handler = "on_build";
		b.request = request_of(e, e.comps[comp], r).substr(1); // (its "R" off)
		scene_of(e, &b.scene);
		generating(b.scene, true);
		const int st = build_slice(b, why);
		spent = b.spent;
		if(st == 0){
			m_sliced.push_back(b);
			return 0;
		}
		build_off(b);
		if(st < 0)
			return -1;
		return build_answer(e, comp, b.answer, pf, why) ? 1 : -1;
	}

	// [KIT_BUILD_SLICED] The builds' slice this tick: one, the next in turn
	// (none that ran since the last tick)
	void Module::builds_tick()
	{
		const int64_t now = interface::os::time_us();
		const int64_t gap = m_tick_at ? now - m_tick_at : 0;
		m_tick_at = now;
		// (the gaps while it runs on, [KIT_EDIT_TICK] the edit's before its
		// first tick too)
		for(SlicedBuild &b : m_sliced)
			b.gap = std::max(b.gap, gap);
		const bool ran = !m_sliced.empty() && m_sliced.front().tick == m_tick_n;
		m_tick_n++;
		if(m_sliced.empty() || ran || !m_box)
			return;
		SlicedBuild b = m_sliced.front();
		m_sliced.pop_front();
		if(b.session && !m_sessions.count(b.session)){
			build_drop_box(b);
			return;
		}
		SessionScope sc(*this, b.session);
		ss_ why;
		const int64_t was = b.spent;
		const int st = build_slice(b, why);
		auto pi = m_peers.find(b.peer);
		if(!b.live && pi != m_peers.end())
			pi->second.build_tokens = std::max(-BUILD_BURST,
					pi->second.build_tokens - (double)(b.spent - was) / build_unit());
		if(st == 0){
			m_sliced.push_back(b);
			return;
		}
		build_off(b);
		build_land(b, st > 0, why);
		// [KIT_EDIT_TICK] (kit_generators_check: what the landing adds to its
		// tick)
		log_i(MODULE, "Entity %s's build landed: its last slice and its rows "
				"%.1f ms", cs(itos(b.id)), (interface::os::time_us() - now) / 1e3);
	}

	// b ended (ok: b.answer), in its session
	void Module::build_land(SlicedBuild &b, bool ok, ss_ why)
	{
		const int64_t us = interface::os::time_us() - b.t0;
		log_i(MODULE, "Entity %s's build %s: %lld slices, %lld ms, spent %lld M "
				"units, slices %.1f ms at most, the ticks' gap %.1f ms at most",
				cs(itos(b.id)), ok ? "ended" : "refused", (long long)b.slices,
				(long long)(us / 1000), (long long)(b.spent / 1000000),
				b.worst / 1e3, b.gap / 1e3);
		if(b.live)
			return live_land(b, ok, why);
		auto ei = m_entities.find(b.id);
		auto pi = m_peers.find(b.peer);
		const ss_ type = ei != m_entities.end() && b.comp <
				ei->second.comps.size() ? ei->second.comps[b.comp].type : "";
		if(!ok){
			why = "entity "+itos(b.id)+"'s "+type+": "+why;
			GenRun &gr = m_gen_runs[b.id];
			gr = GenRun();
			gr.t = time(nullptr);
			gr.by = b.by;
			gr.us = us;
			gr.why = why;
			bool undone = false;
			if(pi != m_peers.end()){
				undone = build_undo(b);
				const ss_ text = (b.op.empty() ? ss_("build") : b.op)+": "+why+
						(undone ? ss_() : ss_(" (the edit stays: more came after it)"));
				if(b.mcp)
					mcp_answer(b.peer, "Refused: "+text, true);
				else
					network::send(m_server, b.peer, "kit:edit_refused", text);
			}
			log_i(MODULE, "Entity %s's build refused: %s%s", cs(itos(b.id)),
					cs(why), undone ? "; its edit undone" : "");
			return;
		}
		ss_ dropped;
		if(ei == m_entities.end() || type.empty() ||
				build_key(ei->second, b.comp) != b.key)
			dropped = "the generator changed";
		else if(pi == m_peers.end() || session_of_peer(b.peer) != b.session)
			dropped = "its builder left";
		if(!dropped.empty()){
			log_i(MODULE, "Entity %s's build dropped: %s", cs(itos(b.id)),
					cs(dropped));
			add_log(b.id, "its build dropped: "+dropped);
			if(b.mcp)
				mcp_answer(b.peer, b.what+"; "+itos(b.id)+"'s build dropped: "+
						dropped, false);
			return;
		}
		// The op "build" again, its answer this one's: one undo with the edit
		json::Value j = json::object();
		j.set("op", "build");
		j.set("id", (int64_t)b.id);
		j.set("comp", (int64_t)b.comp);
		m_landing = &b;
		bool made;
		if(b.mcp){
			// (its agent's answer the edit's as one call's would have been)
			ss_ refused, warnings;
			m_edit_what.clear();
			made = agent_edit(b.peer, j, refused, warnings);
			mcp_answer(b.peer, made ? m_edit_what+warnings : "Refused: "+refused+
					warnings, !made);
		} else {
			on_edit(network::Packet(b.peer, "kit:edit", j.stringify()));
			made = !m_edit_what.empty();
		}
		m_landing = nullptr;
		// Its children refused (their checks): as one call's, the edit undone
		if(!made && build_undo(b))
			log_i(MODULE, "Entity %s's build refused as it ended; its edit undone",
					cs(itos(b.id)));
	}

	// b's edit undone, if it is still its builder's last undo
	bool Module::build_undo(const SlicedBuild &b)
	{
		auto pi = m_peers.find(b.peer);
		if(pi == m_peers.end() || !b.bound)
			return false;
		Peer &p = pi->second;
		std::deque<Change> &u = m_undo[p.name];
		if(u.empty() || u.back().serial != b.step)
			return false;
		const Change c = u.back();
		u.pop_back();
		WorldScope ws(m_w, world_named(p.scene));
		if(c.stroke == -3)
			undo_terrain(c, p);
		commit(c.before, nullptr);
		if(m_next_id == b.next1)
			m_next_id = b.next0;
		world_check(p.name);
		return true;
	}

	// A round's build ended: made, if the round is still the one it began in
	void Module::live_land(SlicedBuild &b, bool ok, const ss_ &why)
	{
		auto gi = m_entities.find(b.id);
		if(!m_session.running || m_motion_base != b.round ||
				gi == m_entities.end() || b.comp >= gi->second.comps.size() ||
				gi->second.comps[b.comp].type != b.key.substr(0, b.key.find('\n'))){
			log_i(MODULE, "Entity %s's live build of %s dropped: its round or "
					"the generator changed", cs(itos(b.maker)), cs(itos(b.id)));
			return;
		}
		json::Value pf;
		ss_ w = why;
		const bool built = ok && build_answer(gi->second, b.comp, b.answer, pf, w);
		live_built(b.maker, b.maker_comp, b.maker_by, b.id, b.comp, built, pf, w,
				b.t0);
	}

	// commit()'s undo step u.back(): a landing's joined with its edit's, a
	// build this edit started bound to it (one it replaced: joined with its)
	void Module::sliced_steps(std::deque<Change> &u)
	{
		if(!m_edit_peer || u.empty())
			return;
		auto join = [&](uint64_t step){
			if(!step || u.size() < 2 || u[u.size() - 2].serial != step)
				return;
			Change nc = std::move(u.back());
			u.pop_back();
			Change &was = u.back();
			// (an entity in both: the older's row, from before both)
			std::set<uint64_t> had;
			for(const auto &r : was.before)
				had.insert(r.first);
			for(auto &r : nc.before)
				if(!had.count(r.first))
					was.before.push_back(std::move(r));
			was.cells.insert(nc.cells.begin(), nc.cells.end());
			was.samples.insert(nc.samples.begin(), nc.samples.end());
			was.decor.insert(was.decor.end(), nc.decor.begin(), nc.decor.end());
			if(nc.stroke == -3){
				was.stroke = -3;
				if(!was.scene)
					was.scene = nc.scene;
			}
		};
		if(m_landing && m_landing->bound)
			join(m_landing->step);
		for(SlicedBuild &b : m_sliced){
			if(b.live || b.bound || b.peer != m_edit_peer)
				continue;
			join(b.joins);
			b.step = u.back().serial;
			b.bound = true;
			b.next0 = m_edit_next0;
			b.next1 = m_next_id;
		}
	}

	// The generator g (its row after the edit, n) built again into the
	// change: its old children replaced by pf's members, one with the
	// member's number, type and parent kept as it was (its id, links from
	// others to it and its own to others, what is under it by hand, its
	// overrides, and its place if a builder moved it), the rest gone (what
	// a builder put under one of those put under g, where it was) or new.
	// [KIT_PREFAB_ROOT] g a copy's root, pf its prefab: a member a generator
	// (or another copy's root) built is its builder's own affair while that
	// builder stays: no row of it here, it goes with that builder, and comes
	// new with a new one
	void Module::rebuild(const Entity &n, const json::Value &pf,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what)
	{
		const uint64_t g = n.id;
		const bool root = is_root(n);
		std::map<int64_t, uint64_t> old;
		for(auto &x : m_entities)
			if(authored(x.second) && (uint64_t)json::jint(x.second.built, "by",
					0) == g)
				old[json::jint(x.second.built, "member", 0)] = x.first;
		const json::Value &es = pf.get("entities");
		std::map<int64_t, uint64_t> ids;
		std::set<uint64_t> kept;
		std::set<unsigned> others;
		std::set<uint64_t> others_ids;
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &m = es.at(i);
			const int64_t lid = json::jint(m, "id", 0);
			const int64_t pm = json::jint(m, "parent", 0);
			const json::Value &mb = m.get("built");
			if(root && mb.is_object()){
				auto by = ids.find(json::jint(mb, "by", 0));
				if(by == ids.end() || !kept.count(by->second)){
					ids[lid] = m_next_id++;
					continue;
				}
				others.insert(i);
				for(auto &x : m_entities)
					if(authored(x.second) && (uint64_t)json::jint(x.second.built,
							"by", 0) == by->second && json::jint(x.second.built,
							"member", 0) == json::jint(mb, "member", 0)){
						ids[lid] = x.first;
						others_ids.insert(x.first);
					}
				continue;
			}
			const uint64_t want_parent = pm ? ids[pm] : g;
			auto o = old.find(lid);
			const Entity *oe = o == old.end() ? nullptr : &m_entities[o->second];
			const json::Value &cs_ = m.get("components");
			if(oe && oe->parent == want_parent && !oe->comps.empty() &&
					cs_.size() && oe->comps[0].type ==
					full_type(jstr(cs_.at(0u), "type"))){
				ids[lid] = oe->id;
				kept.insert(oe->id);
			} else {
				ids[lid] = m_next_id++;
			}
		}
		std::set<uint64_t> gone, was_built;
		for(auto &o : old){
			was_built.insert(o.second);
			if(!kept.count(o.second))
				gone.insert(o.second);
		}
		if(root)
			for(auto &x : m_entities)
				if(authored(x.second) && gone.count((uint64_t)json::jint(
						x.second.built, "by", 0))){
					gone.insert(x.first);
					was_built.insert(x.first);
				}
		// The rows this writes are this build's alone
		std::set<uint64_t> mine(gone.begin(), gone.end());
		for(auto &x : ids)
			if(x.second && !others_ids.count(x.second))
				mine.insert(x.second);
		const double zero[3] = {0, 0, 0};
		size_t overrides = 0;
		sv_<json::Value> rows;
		sv_<unsigned> row_member;
		{
			sv_<json::Value> all;
			instantiate(pf, "", g, zero, 0, all, 0, &ids);
			for(unsigned i = 0; i < all.size(); i++)
				if(!others.count(i)){
					rows.push_back(std::move(all[i]));
					row_member.push_back(i);
				}
		}
		const json::Value &self_links = pf.get("to_self");
		for(unsigned i = 0; i < self_links.size(); i++){
			const json::Value &sl = self_links.at(i);
			const size_t r = (size_t)sl.at(0u).as_number() - 1;
			const unsigned k = (unsigned)sl.at(1u).as_number();
			if(r >= rows.size())
				continue;
			json::Value cs_ = rows[r].get("components");
			json::Value cj = cs_.at(k), ls = cj.get("links"),
					lj = json::object();
			lj.set("output", sl.at(2u));
			lj.set("to", sl.size() > 4 ? sl.at(4u) : json::Value((int64_t)g));
			lj.set("input", sl.at(3u));
			ls.append(lj);
			cj.set("links", ls);
			cs_.set_at(k, cj);
			rows[r].set("components", cs_);
		}
		for(size_t i = 0; i < rows.size(); i++){
			json::Value &row = rows[i];
			const uint64_t id = (uint64_t)json::jint(row, "id", 0);
			json::Value bt = json::object();
			bt.set("by", (int64_t)g);
			bt.set("member", json::jint(es.at(row_member[i]), "id", 0));
			row.set("name", jstr(row, "name").substr(0, MAX_STRING));
			if(jstr(row, "name").empty()){
				const json::Value &cs_ = row.get("components");
				row.set("name", (cs_.size() ? jstr(cs_.at(0u), "type") :
						ss_("child"))+" "+itos(id));
			}
			// [KIT_PREFAB_ROOT] (new) with its builder, as the prefab has it
			if(root && es.at(row_member[i]).get("built").is_object())
				continue;
			if(!kept.count(id)){
				row.set("built", bt);
				continue;
			}
			// An old one: what the builder made of it kept
			const Entity &oe = m_entities[id];
			// ([KIT_PREFAB_ROOT] a member that is another prefab's copy follows
			// that prefab, not this one's idea of it)
			if(is_root(oe))
				row.set("prefab", oe.prefab);
			if(oe.built.get("moved").is_true()){
				bt.set("moved", true);
				json::Value pos = json::array();
				for(int k = 0; k < 3; k++)
					pos.append(oe.pos[k]);
				row.set("pos", pos);
				row.set("yaw", oe.yaw);
				row.set("pitch", oe.pitch);
				row.set("roll", oe.roll);
			}
			row.set("built", bt);
			json::Value cs_ = row.get("components");
			// [KIT_COMPONENTS] by its type: the prefab's may have gained or lost others
			for(unsigned c = 0; c < cs_.size(); c++){
				json::Value cj = cs_.at(c);
				auto oit = std::find_if(oe.comps.begin(), oe.comps.end(),
						[&](const Instance &x){
					return x.type == full_type(jstr(cj, "type"));
				});
				if(oit == oe.comps.end())
					continue;
				const Instance &oi = *oit;
				json::Value params = cj.get("params").is_object() ?
						cj.get("params") : json::object();
				json::Value ov = json::array();
				for(const ss_ &k : oi.overrides){
					params.set(k, oi.params.get(k));
					ov.append(k);
					overrides++;
				}
				cj.set("params", params);
				if(ov.size())
					cj.set("overrides", ov);
				json::Value ls = cj.get("links");
				for(const Link &l : oi.links){
					bool there = was_built.count(l.to) > 0;
					for(unsigned m = 0; !there && m < ls.size(); m++)
						there = jstr(ls.at(m), "output") == l.output &&
								(uint64_t)json::jint(ls.at(m), "to", 0) == l.to &&
								jstr(ls.at(m), "to_name") == l.name &&
								jstr(ls.at(m), "input") == l.input;
					if(there)
						continue;
					json::Value lj = json::object();
					lj.set("output", l.output);
					if(l.name.empty())
						lj.set("to", (int64_t)l.to);
					else
						lj.set("to_name", l.name);
					lj.set("input", l.input);
					if(l.visible)
						lj.set("visible", true);
					ls.append(lj);
				}
				cj.set("links", std::move(ls));
				cs_.set_at(c, std::move(cj));
			}
			row.set("components", std::move(cs_));
		}
		// What a builder put under one that goes: under g, where it was
		sv_<json::Value> moved;
		for(auto &x : m_entities){
			if(!gone.count(x.second.parent) || was_built.count(x.first) ||
					!authored(x.second))
				continue;
			json::Value row = world_row(x.second);
			row.set("parent", (int64_t)g);
			localize(row);
			moved.push_back(row);
			mine.insert(x.first);
		}
		// The edit's own rows of these give way to the build's; the links
		// to those that go, out of every other row
		auto strip = [&](json::Value &row){
			json::Value cs_ = row.get("components");
			bool any = false;
			for(unsigned c = 0; c < cs_.size(); c++){
				const json::Value &ls = cs_.at(c).get("links");
				json::Value keep = json::array();
				for(unsigned l = 0; l < ls.size(); l++)
					if(gone.count((uint64_t)json::jint(ls.at(l), "to", 0)))
						any = true;
					else
						keep.append(ls.at(l));
				json::Value cj = cs_.at(c);
				cj.set("links", keep);
				cs_.set_at(c, cj);
			}
			if(any)
				row.set("components", cs_);
			return any;
		};
		change.erase(std::remove_if(change.begin(), change.end(),
				[&](const std::pair<uint64_t, json::Value> &c){
			return mine.count(c.first) > 0;
		}), change.end());
		std::set<uint64_t> in_change;
		for(auto &c : change){
			in_change.insert(c.first);
			if(!c.second.is_null())
				strip(c.second);
		}
		for(auto &x : m_entities){
			if(mine.count(x.first) || in_change.count(x.first) ||
					!authored(x.second))
				continue;
			json::Value row = entity_json(x.second);
			if(strip(row))
				change.push_back(std::make_pair(x.first, row));
		}
		for(uint64_t id : gone)
			change.push_back(std::make_pair(id, json::null()));
		for(json::Value &row : rows){
			const uint64_t id = (uint64_t)json::jint(row, "id", 0);
			change.push_back(std::make_pair(id, std::move(row)));
		}
		for(json::Value &row : moved){
			const uint64_t id = (uint64_t)json::jint(row, "id", 0);
			change.push_back(std::make_pair(id, std::move(row)));
		}
		m_rb_rows = rows.size();
		m_rb_kept = kept.size();
		m_rb_gone = gone.size();
		what += ", built "+itos(g)+" again: "+itos(rows.size())+" children ("+
				itos(kept.size())+" kept, "+itos(rows.size() - kept.size())+
				" new, "+itos(gone.size())+" gone"+(overrides ? ", "+
				itos(overrides)+" overrides kept" : ss_())+")";
	}

	// The generators an edit's change touches, built again into it: one
	// placed (not a copy with its children) or with its parameters
	// changed. A child of one a builder moved or put elsewhere is marked
	// so first. false and why: a build refused (the edit with it)
	bool Module::rebuilds(sv_<std::pair<uint64_t, json::Value>> &change,
			Peer &p, ss_ &what, ss_ &why)
	{
		// ([KIT_GENERATORS] 4z37f: the op "build"'s, built whatever changed)
		const uint64_t force = m_force_build;
		m_force_build = 0;
		for(auto &c : change){
			if(c.second.is_null() || !c.second.get("built").is_object())
				continue;
			auto it = m_entities.find(c.first);
			// [KIT_SYMMETRY] a copy is its source's, not built
			if(it == m_entities.end() || copy_by(it->second))
				continue;
			const Entity &o = it->second;
			if((uint64_t)json::jint(c.second, "parent", 0) != o.parent){
				// Put under another: the builder's now
				c.second.del_key("built");
				continue;
			}
			const json::Value &pos = c.second.get("pos");
			bool moved = c.second.get("yaw").is_number() &&
					c.second.get("yaw").as_number() != o.yaw;
			moved = moved || row_num(c.second, "pitch") != o.pitch ||
					row_num(c.second, "roll") != o.roll;
			for(unsigned k = 0; pos_ok(pos) && k < 3; k++)
				moved = moved || pos.at(k).as_number() != o.pos[k];
			if(moved){
				json::Value bt = c.second.get("built").deepcopy();
				bt.set("moved", true);
				c.second.set("built", bt);
			}
		}
		// [KIT_PREFAB_ROOT] The prefab just saved: its other copies built
		// again, as a generator's children are (here, so that what the build
		// moves is no builder's moving)
		if(!m_follow.empty()){
			const ss_ name = m_follow;
			m_follow.clear();
			const json::Value *pf = prefab(name);
			sv_<uint64_t> roots;
			for(auto &x : m_entities)
				if(authored(x.second) && is_root(x.second) && x.first !=
						m_follow_source && jstr(x.second.prefab, "of") == name)
					roots.push_back(x.first);
			for(uint64_t id : roots){
				Entity e = m_entities[id];
				e.prefab = e.prefab.deepcopy();
				e.prefab.set("version", json::jint(*pf, "version", 1));
				// simplified: a copy that had no place gets the scene's origin
				// when its prefab comes to need one; moved from there by hand
				if(!e.has_pos && needs_place(*pf))
					e.has_pos = true;
				change.push_back(std::make_pair(id, entity_json(e)));
				rebuild(e, *pf, change, what);
			}
			if(!roots.empty())
				what += " ("+itos(roots.size())+" other copies follow it)";
		}
		sv_<std::pair<Entity, size_t>> gens;
		for(auto &c : change){
			if(c.second.is_null())
				continue;
			Entity n;
			ss_ bad;
			if(!entity_from_json(c.second, n, bad))
				continue;
			auto it = m_entities.find(n.id);
			if(it != m_entities.end() && copy_by(it->second))
				continue;
			for(size_t ci = 0; ci < n.comps.size(); ci++){
				if(!m_types[n.comps[ci].type].handlers.count("on_build"))
					continue;
				bool again;
				if(it == m_entities.end()){
					// A copy (a duplicate, a prefab's, a paste) has its own
					again = true;
					for(auto &x : change)
						if(!x.second.is_null() && (uint64_t)json::jint(
								x.second.get("built"), "by", 0) == n.id)
							again = false;
				} else {
					again = n.id == force || ci >= it->second.comps.size() ||
							it->second.comps[ci].type != n.comps[ci].type ||
							!(it->second.comps[ci].params ==
							n.comps[ci].params);
				}
				if(again){
					gens.push_back(std::make_pair(n, ci));
					break;
				}
			}
		}
		for(auto &gi : gens){
			const Entity &n = gi.first;
			const size_t ci = gi.second;
			json::Value pf;
			// [KIT_BUILD_SLICED] a sliced build's end: its answer (charged as
			// it ran)
			const SlicedBuild *land = m_landing && m_landing->id == n.id &&
					m_landing->comp == ci ? m_landing : nullptr;
			// The builder's allowance, charged what the build spent
			const int64_t t_us = interface::os::time_us();
			p.build_tokens = std::min(BUILD_BURST, p.build_tokens +
					(t_us - p.build_at) * 1e-6 * BUILD_RATE);
			p.build_at = t_us;
			if(!land && p.build_tokens < BUILD_MIN){
				why = "generators built too often: again in "+itos((int64_t)
						std::ceil((BUILD_MIN - p.build_tokens) / BUILD_RATE))+" s";
				log_i(MODULE, "Entity %s's build refused: %s", cs(itos(n.id)),
						cs(why));
				return false;
			}
			int64_t spent = 0;
			m_build_log = json::array();
			int st = 1;
			bool built;
			if(land){
				built = build_answer(n, ci, land->answer, pf, why);
				// (said as the edit's own, as one call's would have been)
				what = land->what;
			} else if(m_edit_peer && !m_build_sync){
				st = build_start(n, ci, pf, why, spent, false, p.name);
				built = st > 0;
			} else {
				built = build_of(n, ci, pf, why, &spent);
			}
			if(!land)
				p.build_tokens = std::max(-BUILD_BURST, p.build_tokens -
						std::max(BUILD_MIN, (double)spent / build_unit()));
			if(st == 0){
				// Under way: the edit made without its children's change
				SlicedBuild &b = m_sliced.back();
				b.peer = m_edit_peer;
				b.by = p.name;
				b.op = m_edit_op;
				b.what = what;
				what += ", "+itos(n.id)+"'s build under way";
				log_i(MODULE, "Entity %s's build under way", cs(itos(n.id)));
				continue;
			}
			// [KIT_GENERATORS] (4z37f) its last run
			GenRun &gr = m_gen_runs[n.id];
			gr = GenRun();
			gr.t = time(nullptr);
			gr.by = p.name;
			gr.us = interface::os::time_us() - (land ? land->t0 : t_us);
			gr.log = m_build_log;
			if(!built){
				why = "entity "+itos(n.id)+"'s "+n.comps[ci].type+": "+why;
				gr.why = why;
				log_i(MODULE, "Entity %s's build refused: %s", cs(itos(n.id)),
						cs(why));
				return false;
			}
			size_t now = 0;
			for(auto &x : m_entities)
				now += (uint64_t)json::jint(x.second.built, "by", 0) == n.id ?
						0 : 1;
			if(now + pf.get("entities").size() > MAX_ENTITIES){
				why = "the composition has "+itos(MAX_ENTITIES)+" entities";
				gr.why = why;
				return false;
			}
			rebuild(n, pf, change, what);
			gr.ok = true;
			gr.children = m_rb_rows;
			gr.kept = m_rb_kept;
			gr.gone = m_rb_gone;
			// Its voxels, with the edit's (one box an edit; simplified: what
			// an earlier build wrote stays where this one writes none)
			if(pf.get("voxels").is_object() && !m_paste.set){
				if(m_host.scenes.find(p.scene) == m_host.scenes.end()){
					what += ", its voxels not written (not in a scene of the "
							"app's)";
					continue;
				}
				double w[3];
				Turn wq;
				world_of(n, w, &wq);
				const double wy = wq.yaw();
				m_paste.vox = pf.get("voxels");
				for(int k = 0; k < 3; k++)
					m_paste.base[k] = (int)std::floor(w[k] + 0.5);
				m_paste.turn = ((int)std::floor(wy / 90 + 0.5) % 4 + 4) % 4;
				m_paste.set = true;
			}
		}
		return true;
	}
// vim: set noet ts=4 sw=4:
