// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's runtime: origins (marks, discards, what is kept), session
// saves, play and stop, the builders' state, commit and apply,
// sessions, drafts and the prefab bench.
// Included by kit.cpp inside namespace kit ([FILE_SPLITS_1203]: moved
// out as it was).

	// ---- Origins ([KIT] stage 4c): a round's builds, game changes and live
	// edits. A cell's mark is beside its section's copy; Stop reads them

	ss_ Module::scene_name(main_context::SceneReference ref)
	{
		for(auto &s : m_host.scenes)
			if(s.second == ref)
				return s.first;
		return "";
	}

	// [KIT_VOXEL_FORMAT] A voxel's state where its section is loaded: its
	// word less its light (id, param, tint), what undo, the round's copies
	// and the marks keep, so a shape's facing and a tint survive them
	uint32_t Module::state_mask(const interface::VoxelFormat &f)
	{
		uint32_t m = 0;
		f.id.set(m, 0xffffffff);
		if(f.param.bound() && f.param.plane == f.id.plane)
			f.param.set(m, 0xffffffff);
		if(f.tint.bound() && f.tint.plane == f.id.plane)
			f.tint.set(m, 0xffffffff);
		return m;
	}

	// (A heightmap's cell not loaded: 0, never written, air)
	bool Module::voxel_id(voxelworld::Instance *w, const pv::Vector3DInt32 &p,
			uint32_t &id)
	{
		if(!loaded(w, p)){
			if(!w || !hm_world_of(w))
				return false;
			id = 0;
			return true;
		}
		const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
		id = w->get_voxel(p, true).data & state_mask(f);
		return true;
	}

	// "<scene>:x,y,z", the section of a cell
	ss_ Module::section_key(const ss_ &scene, voxelworld::Instance *w,
			const pv::Vector3DInt32 &p)
	{
		const pv::Vector3DInt16 ss = w->get_section_size_voxels();
		return scene+":"+itos(div_floor(p.getX(), ss.getX()))+","+
				itos(div_floor(p.getY(), ss.getY()))+","+
				itos(div_floor(p.getZ(), ss.getZ()));
	}

	// "<scene>:x,y,z", the section of a cell of a Kit scene's World
	ss_ Module::cell_key(const ss_ &scene, int x, int y, int z)
	{
		const World *wd = world_named(scene);
		const int S = wd ? wd->section_size : 64;
		return scene+":"+itos(div_floor(x, S))+","+itos(div_floor(y, S))+
				","+itos(div_floor(z, S));
	}

	// A game session's room for a write to a section (its key): one it
	// wrote, or SESSION_MAX_WRITTEN not reached; `take` counts it in. The
	// default round and a draft have no bound
	bool Module::session_room(const ss_ &key, bool take)
	{
		GameSession *gs = active_session();
		if(!gs || gs->draft || gs->written.count(key))
			return true;
		if(gs->written.size() >= SESSION_MAX_WRITTEN)
			return false;
		if(take)
			gs->written.insert(key);
		return true;
	}

	// "Always keep builds": keep_builds of the first between_plays instance
	// (kit/player_state)
	bool Module::always_keep()
	{
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].between_plays)
					return in.params.get("keep_builds").is_true();
		return false;
	}

	// A cell the round wrote to, as written: origin 'g' a game change (a
	// build's mark there goes: the game wrote last; an edit's stays, and
	// one under the build is the mark again), 'b' a build by `who` (kept as
	// made with "Always keep builds"; over an edit, the edit kept under
	// it), 'k' kept as made. Running only: Stopped, every write is the
	// start's
	void Module::mark(voxelworld::Instance *w, main_context::SceneReference ref,
			const pv::Vector3DInt32 &p, char origin, const ss_ &who)
	{
		if(!m_session.running || m_host.persistent)
			return;
		const ss_ scene = scene_name(ref);
		if(scene.empty())
			return;
		const ss_ key = section_key(scene, w, p);
		const auto c = std::make_tuple(p.getX(), p.getY(), p.getZ());
		auto si = m_marks.find(key);
		Mark *old = nullptr;
		if(si != m_marks.end()){
			auto ci = si->second.find(c);
			if(ci != si->second.end())
				old = &ci->second;
		}
		if(origin == 'g' || who.empty()){
			if(!old || old->kind == 'k')
				return;
			if(old->under_by.empty()){
				si->second.erase(c);
			} else {
				old->kind = 'k';
				old->by = old->under_by;
				old->id = old->under_id;
				old->under_by.clear();
				old->under_id = 0;
			}
			m_marks_dirty.insert(key);
			return;
		}
		Mark m;
		if(!voxel_id(w, p, m.id))
			return;
		m.kind = origin == 'k' || always_keep() ? 'k' : 'b';
		m.by = who;
		if(m.kind == 'b' && old){
			m.under_by = old->kind == 'k' ? old->by : old->under_by;
			m.under_id = old->kind == 'k' ? old->id : old->under_id;
		}
		m_marks[key][c] = m;
		m_marks_dirty.insert(key);
	}

	void Module::player_wrote_u(size_t peer, int x, int y, int z, bool build)
	{
		auto pi = m_peers.find(peer);
		if(!m_hosted || !m_session.running || pi == m_peers.end())
			return;
		auto si = m_host.scenes.find(pi->second.scene);
		if(si == m_host.scenes.end())
			return;
		const char origin = pi->second.editing ? 'k' : build ? 'b' : 'g';
		session_room(cell_key(pi->second.scene, x, y, z), true);
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(si->second);
			if(w)
				mark(w, si->second, pv::Vector3DInt32(x, y, z), origin,
						pi->second.name);
		});
		log_v(MODULE, "(%i,%i,%i) by %s: %s", x, y, z, cs(pi->second.name),
				origin == 'k' ? "an edit" : origin == 'b' ? "a build" :
				"a game change");
	}

	void Module::save_marks()
	{
		if(m_marks_dirty.empty() || !m_store)
			return;
		m_store->batch([&](){
			for(const ss_ &key : m_marks_dirty){
				kept_to_copies(key);
				auto it = m_marks.find(key);
				if(it == m_marks.end() || it->second.empty()){
					m_store->remove("marks:"+key);
					if(it != m_marks.end())
						m_marks.erase(it);
					continue;
				}
				json::Value j = json::object();
				for(auto &c : it->second){
					json::Value a = json::array();
					a.append(ss_(1, c.second.kind));
					a.append(c.second.by);
					a.append((int64_t)c.second.id);
					if(!c.second.under_by.empty()){
						a.append(c.second.under_by);
						a.append((int64_t)c.second.under_id);
					}
					j.set(itos(std::get<0>(c.first))+","+
							itos(std::get<1>(c.first))+","+
							itos(std::get<2>(c.first)), a);
				}
				m_store->set("marks:"+key, j.stringify());
			}
		});
		m_marks_dirty.clear();
	}

	void Module::load_marks()
	{
		for(const ss_ &k : m_store->list("marks:")){
			ss_ v;
			if(!m_store->get(k, v))
				continue;
			const json::Value j = json::load_string(v.c_str());
			if(!j.is_object())
				continue;
			auto &cells = m_marks[k.substr(6)];
			for(json::Iterator it(j); it; ++it){
				int x = 0, y = 0, z = 0;
				if(sscanf(it.key().c_str(), "%d,%d,%d", &x, &y, &z) != 3 ||
						!(*it).at(1u).is_string() || !(*it).at(2u).is_number())
					continue;
				Mark m;
				m.kind = jstr_at((*it), 0) == "k" ? 'k' : 'b';
				m.by = (*it).at(1u).as_string();
				m.id = (uint32_t)(*it).at(2u).as_number();
				if(m.kind == 'b' && (*it).at(3u).is_string() &&
						(*it).at(4u).is_number()){
					m.under_by = (*it).at(3u).as_string();
					m.under_id = (uint32_t)(*it).at(4u).as_number();
				}
				cells[std::make_tuple(x, y, z)] = m;
			}
		}
	}

	json::Value Module::discarded_counts(const sv_<Discarded> &l)
	{
		json::Value n = json::object();
		for(const Discarded &d : l)
			n.set(d.by, n.get(d.by).is_number() ?
					(int64_t)n.get(d.by).as_number() + 1 : (int64_t)1);
		return n;
	}

	ss_ Module::counts_text(const json::Value &n)
	{
		ss_ s;
		for(json::Iterator it(n); it; ++it)
			s += (s.empty() ? "" : ", ")+it.key()+" "+(*it).stringify();
		return s;
	}

	void Module::save_discarded()
	{
		if(m_discarded.empty()){
			m_store->remove("discarded");
			return;
		}
		json::Value a = json::array();
		for(const Discarded &d : m_discarded){
			json::Value j = json::object(), p = json::array();
			j.set("by", d.by);
			if(!d.entity.is_undefined()){
				j.set("entity", d.entity);
				j.set("removed", d.removed);
				a.append(j);
				continue;
			}
			for(int k = 0; k < 3; k++)
				p.append((int64_t)d.p[k]);
			j.set("scene", d.scene);
			j.set("p", p);
			j.set("id", (int64_t)d.id);
			a.append(j);
		}
		m_store->set("discarded", a.stringify());
	}

	void Module::discarded_from(const json::Value &a)
	{
		for(unsigned i = 0; i < a.size(); i++){
			const json::Value &j = a.at(i);
			Discarded d;
			d.scene = jstr(j, "scene");
			d.by = jstr(j, "by");
			d.id = (uint32_t)json::jint(j, "id", 0);
			if(j.get("entity").is_object() && !d.by.empty()){
				d.entity = j.get("entity").deepcopy();
				d.removed = j.get("removed").is_true();
				m_discarded.push_back(d);
				continue;
			}
			if(!pos_ok(j.get("p")) || d.by.empty())
				continue;
			for(unsigned k = 0; k < 3; k++)
				d.p[k] = (int)j.get("p").at(k).as_number();
			m_discarded.push_back(d);
		}
	}

	// Cells put into the world as they were at Stop: how many could be
	// (a section not loaded is loaded for them, as a copy is)
	size_t Module::put_cells(const sv_<Discarded> &cells)
	{
		size_t n = 0;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(const Discarded &d : cells){
				if(!d.entity.is_undefined())
					continue;
				auto si = m_host.scenes.find(d.scene);
				voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
						ivw->get_instance(si->second);
				const pv::Vector3DInt32 p(d.p[0], d.p[1], d.p[2]);
				if(!w)
					continue;
				if(!hm_section(w, p)){
					const pv::Vector3DInt16 ss = w->get_section_size_voxels();
					w->load_section_no_generate(pv::Vector3DInt16(
							div_floor(p.getX(), ss.getX()),
							div_floor(p.getY(), ss.getY()),
							div_floor(p.getZ(), ss.getZ())));
				}
				if(!loaded(w, p))
					continue;
				set_id(w, p, d.id);
				n++;
			}
		});
		return n;
	}

	// At Stop, before the copies are put back: each edit ('k') as it was
	// made, into `kept`, and each build whose voxel is still what its mark
	// gave (else the game wrote it last) into m_discarded, the edit under
	// it into `kept`. The marks go
	// simplified: a marked cell in a section unloaded by now is dropped
	void Module::sort_marks(sv_<Discarded> &kept)
	{
		m_discarded.clear();
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(auto &sec : m_marks){
				const ss_ scene = sec.first.substr(0, sec.first.rfind(':'));
				auto si = m_host.scenes.find(scene);
				voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
						ivw->get_instance(si->second);
				for(auto &c : sec.second){
					Discarded d;
					d.scene = scene;
					d.p[0] = std::get<0>(c.first);
					d.p[1] = std::get<1>(c.first);
					d.p[2] = std::get<2>(c.first);
					d.by = c.second.by;
					if(!w)
						continue;
					if(c.second.kind == 'k'){
						d.id = c.second.id;
						kept.push_back(d);
						continue;
					}
					if(voxel_id(w, pv::Vector3DInt32(d.p[0], d.p[1],
							d.p[2]), d.id) && d.id == c.second.id)
						m_discarded.push_back(d);
					if(!c.second.under_by.empty()){
						d.by = c.second.under_by;
						d.id = c.second.under_id;
						kept.push_back(d);
					}
				}
			}
		});
		drop_marks();
	}

	void Module::drop_marks()
	{
		for(auto &sec : m_marks)
			m_marks_dirty.insert(sec.first);
		m_marks.clear();
		save_marks();
	}

	// The Stop notice: to each builder, and each player whose builds were
	// discarded, who built how many cells ("you" the one it is sent to)
	void Module::send_discarded()
	{
		const json::Value counts = discarded_counts();
		// The rights first: accounts is not reached from inside network
		sv_<std::pair<size_t, ss_>> out;
		for(auto &p : m_peers){
			const bool can = can_edit(p.first);
			if(!can && !counts.get(p.second.name).is_number())
				continue;
			json::Value j = json::object();
			j.set("counts", counts);
			j.set("you", p.second.name);
			j.set("can_keep", can);
			out.push_back(std::make_pair(p.first, j.stringify()));
		}
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &o : out)
				inetwork->send(o.first, "kit:discarded", o.second);
		});
	}

	// {"op": "keep", "names": [name...]}: Stopped, the builds the last Stop
	// discarded put into the start (all, or those players'), each cell its
	// voxel at Stop. Until the next Play
	void Module::keep(const Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		if(m_session.running)
			return refuse("the server is Running: End it first");
		if(m_discarded.empty())
			return refuse("no builds discarded since the last Run");
		const json::Value &names = j.get("names");
		std::set<ss_> chosen;
		for(unsigned i = 0; i < names.size(); i++)
			if(names.at(i).is_string())
				chosen.insert(names.at(i).as_string());
		sv_<Discarded> put, rest;
		for(const Discarded &d : m_discarded)
			(!names.is_array() || chosen.count(d.by) ? put : rest).push_back(d);
		if(put.empty())
			return refuse("no builds of those players discarded");
		const size_t n = put_cells(put);
		// [KIT] stage 4d: entities made put into the start, those removed
		// taken out of it
		sv_<std::pair<uint64_t, json::Value>> change;
		size_t made = 0, removed = 0;
		for(const Discarded &d : put){
			if(d.entity.is_undefined())
				continue;
			const uint64_t id = (uint64_t)json::jint(d.entity, "id", 0);
			auto it = m_entities.find(id);
			if(d.removed && it != m_entities.end() && authored(it->second)){
				delete_change(id, change);
				removed++;
			} else if(!d.removed && it == m_entities.end()){
				change.push_back(std::make_pair(id, d.entity));
				made++;
			}
		}
		if(!change.empty())
			commit(change, nullptr);
		m_discarded.swap(rest);
		save_discarded();
		log_i(MODULE, "%s keeps the builds of %s: %zu cells put into the start, "
				"%zu entities made, %zu removed (%zu discarded left)", cs(p.name),
				cs(counts_text(discarded_counts(put))), n, made, removed,
				m_discarded.size());
		history(p.name, "kept the builds of "+counts_text(discarded_counts(put)));
		for(auto &o : m_peers)
			send_state(o.first);
	}

	// {"op": "always_keep", "on": bool}: "Always keep builds", the
	// parameter keep_builds of the game-wide kit/player_state (the first
	// between_plays instance; one placed on the app root for it). An edit
	void Module::set_always_keep(Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		const bool on = j.get("on").is_true();
		sv_<std::pair<uint64_t, json::Value>> change;
		for(auto &e : m_entities){
			for(size_t i = 0; i < e.second.comps.size() && change.empty(); i++){
				const Instance &in = e.second.comps[i];
				if(!m_types[in.type].between_plays)
					continue;
				if(!m_types[in.type].decl.get("params").get("keep_builds").
						is_object())
					return refuse(in.type+" has no keep_builds");
				Entity copy = e.second;
				copy.comps[i].params.set("keep_builds", on);
				change.push_back(std::make_pair(e.first, entity_json(copy)));
			}
			if(!change.empty())
				break;
		}
		if(change.empty()){
			if(!on)
				return refuse("builds are not always kept");
			const ss_ type = "kit/player_state";
			if(!m_palette.count(type))
				return refuse("no "+type+" in the palette");
			if(m_entities.size() >= MAX_ENTITIES)
				return refuse("the composition has "+itos(MAX_ENTITIES)+
						" entities");
			const uint64_t id = m_next_id++;
			json::Value e = json::object(), comp = json::object(),
					comps = json::array(), params = json::object();
			e.set("id", (int64_t)id);
			e.set("parent", (int64_t)1);
			e.set("name", type+" "+itos(id));
			params.set("keep_builds", true);
			comp.set("type", type);
			comp.set("params", params);
			comps.append(comp);
			e.set("components", comps);
			change.push_back(std::make_pair(id, e));
		}
		commit(change, &m_undo[p.name]);
		log_i(MODULE, "An edit by %s: builds %s", cs(p.name), on ?
				"always kept" : "kept only by a builder's choice");
	}

	void Module::save_session()
	{
		json::Value j = json::object();
		j.set("running", m_session.running);
		j.set("by", m_session.by);
		json::Value round = json::array(), restore = json::array();
		for(const ss_ &n : m_session.round)
			round.append(n);
		for(const ss_ &k : m_session.restore)
			restore.append(k);
		j.set("round", round);
		j.set("restore", restore);
		m_store->set("session", j.stringify());
	}

	// One scene's watch; [KIT_SCENE_RUNNING_UNWATCHED] a scene made while
	// Running gets its own at once
	void Module::watch_scene(const ss_ &name, main_context::SceneReference ref,
			bool on)
	{
		on = on && !m_host.persistent;
		if(m_active)
			return;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(ref);
			if(!w)
				return;
			sp_<Watch> wt;
			if(on){
				wt = std::make_shared<Watch>();
				wt->scene = name;
				wt->mutex = &m_copies_mutex;
				wt->queue = &m_copies;
				wt->start = start_copies(name);
				wt->copied = m_session.copied;
				wt->copied.insert(m_session.restore.begin(),
						m_session.restore.end());
			}
			w->set_section_watch(wt);
		});
	}

	// The copies voxelworld made, kept in the store: a section's first
	// this round (one copied before a restart is not copied again)
	// simplified: a copy waits for Kit's next tick to reach the store, and
	// voxelworld's checkpoint could write the changed section first; a
	// crash between them loses that section's start
	// [KIT_ROUND_START] A generator's merge into a copied section is made
	// into the copy too, in the queue's order (after the copy)
	void Module::flush_copies()
	{
		std::deque<Copy> copies;
		{
			std::lock_guard<std::mutex> lock(m_copies_mutex);
			copies.swap(m_copies);
		}
		if(copies.empty() || !m_session.running)
			return;
		size_t n = 0, merges = 0;
		// The copies this flush stores, as data or, merged into, read
		sm_<ss_, ss_> out;
		sm_<ss_, up_<interface::VoxelVolume>> read;
		for(Copy &c : copies){
			if(!c.merge){
				if(m_session.copied.insert(c.key).second){
					out[c.key] = std::move(c.data);
					n++;
				}
				continue;
			}
			if(!m_session.copied.count(c.key) &&
					!m_session.restore.count(c.key))
				continue;
			up_<interface::VoxelVolume> &v = read[c.key];
			if(!v){
				ss_ data;
				auto it = out.find(c.key);
				if(it != out.end())
					data = it->second;
				else if(!m_store->get(c.key, data))
					continue;
				v = interface::deserialize_volume(data);
				if(!v)
					continue;
			}
			main_context::SceneReference scene = nullptr;
			pv::Vector3DInt16 sp;
			if(!parse_copy(c.key, scene, sp))
				continue;
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				voxelworld::Instance *w = ivw->get_instance(scene);
				if(w)
					w->merge_into_volume(*v, *c.merge,
							c.has_owned ? &c.owned : nullptr, c.keep_standing);
			});
			merges++;
		}
		for(auto &r : read)
			if(r.second)
				out[r.first] = interface::serialize_volume_compressed(
						*r.second);
		m_store->batch([&](){
			for(auto &o : out)
				m_store->set(o.first, o.second);
		});
		if(n)
			log_i(MODULE, "%zu sections copied out (%zu this round)", n,
					m_session.copied.size());
		if(merges)
			log_i(MODULE, "%zu generator merges made into the copies", merges);
	}

	// A copy's key, "start:<scene>:x,y,z", as its scene and section
	bool Module::parse_copy(const ss_ &key, main_context::SceneReference &scene,
			pv::Vector3DInt16 &sp)
	{
		const size_t c = key.rfind(':');
		if(key.compare(0, 6, "start:") != 0 || c == ss_::npos || c < 6)
			return false;
		auto it = m_host.scenes.find(key.substr(6, c - 6));
		int x = 0, y = 0, z = 0;
		if(it == m_host.scenes.end() ||
				sscanf(key.c_str() + c + 1, "%d,%d,%d", &x, &y, &z) != 3)
			return false;
		scene = it->second;
		sp = pv::Vector3DInt16(x, y, z);
		return true;
	}

	// A copy put back into its section, loaded for it if it is not: false
	// when it cannot be (outside a streaming world's range; it waits for
	// its load). One that does not read is dropped
	// simplified: the copy holds this run's voxel ids; an app that
	// registers its voxels in another order after a restart mid-round
	// gets other voxels back. The names' table with the copy is the upgrade
	bool Module::put_back(const ss_ &key)
	{
		main_context::SceneReference scene = nullptr;
		pv::Vector3DInt16 sp;
		ss_ data;
		if(!parse_copy(key, scene, sp) || !m_store->get(key, data)){
			log_w(MODULE, "The voxel copy %s is none of this app's: dropped",
					cs(key));
			return true;
		}
		up_<interface::VoxelVolume> v = interface::deserialize_volume(data);
		if(!v){
			log_w(MODULE, "The voxel copy %s does not read: dropped", cs(key));
			return true;
		}
		bool done = false;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(scene);
			if(!w){
				done = true;
				return;
			}
			if(!w->is_section_loaded(sp))
				w->load_section_no_generate(sp);
			done = w->put_section(sp, *v);
		});
		return done;
	}

	// A section that a Stop's copy waits for has loaded
	void Module::on_section_loaded(const voxelworld::SectionLoaded &ev)
	{
		if(!m_hosted || m_session.restore.empty())
			return;
		for(auto &s : m_host.scenes){
			if(s.second != ev.scene)
				continue;
			const ss_ key = "start:"+s.first+":"+itos(ev.section_p.getX())+
					","+itos(ev.section_p.getY())+","+
					itos(ev.section_p.getZ());
			if(!m_session.restore.count(key) || !put_back(key))
				return;
			m_session.restore.erase(key);
			// Running, it is this round's copy of the start
			if(m_session.running)
				m_session.copied.insert(key);
			else
				m_store->remove(key);
			save_session();
			log_i(MODULE, "The voxel copy %s put back as its section loaded",
					cs(key));
		}
	}

	// An instance's state at the start: the row "start"'s, over its
	// type's defaults (a key's `param`'s value if it has one); nothing
	// disabled. [CRAG_BEST_RESET] Its kept state stays as it is
	void Module::to_start(Entity &e, size_t i)
	{
		Instance &in = e.comps[i];
		json::Value kept = json::object();
		for(const ss_ &k : m_types[in.type].kept)
			if(!in.state.get(k).is_undefined())
				kept.set(k, in.state.get(k));
		in.state = json::object();
		state_defaults(in);
		in.timers.clear();
		in.inside.clear();
		const json::Value &s = m_start.get(itos(e.id)).at((unsigned)i);
		if(full_type(jstr(s, "type")) == in.type)
			runtime_from(in, s);
		for(json::Iterator it(kept); it; ++it)
			in.state.set(it.key(), *it);
		in.disabled.clear();
		for(const ss_ &k : m_types[in.type].shared)
			replicate_state(e, i, k);
	}

	// [CRAG_BEST_RESET] An instance's kept state set from values (a
	// clear_kept's defaults, its undo's state before), saved and logged
	void Module::set_kept(Entity &e, size_t i, const json::Value &values,
			const ss_ &how)
	{
		Instance &in = e.comps[i];
		for(const ss_ &k : m_types[in.type].kept){
			if(values.get(k).is_undefined())
				continue;
			in.state.set(k, values.get(k));
			if(m_types[in.type].shared.count(k))
				replicate_state(e, i, k);
		}
		m_runtime_dirty = true;
		log_i(MODULE, "Entity %s's %s: its kept state %s", cs(itos(e.id)),
				cs(in.type), cs(how));
		add_log(e.id, "kept state "+how);
	}

	// What players keep between plays: the first instance (by entity id)
	// of a between_plays type, its keep_inventory and keep_position
	void Module::between_plays(bool &keep_inventory, bool &keep_position)
	{
		keep_inventory = keep_position = false;
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].between_plays){
					keep_inventory = in.params.get("keep_inventory").is_true();
					keep_position = in.params.get("keep_position").is_true();
					return;
				}
	}

	// [KIT_PLAYER_PERSIST] kit/player_state's remember (the first one's)
	// simplified: [KIT_SCENE_TREE] kit/player_state is game-wide, the first
	// copy's wherever it is (not the nearest to a scene); per group the
	// chunk after its to weigh
	bool Module::remembers()
	{
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].between_plays)
					return in.params.get("remember").is_true();
		return false;
	}

	// Where a player is kept for their return (leaving, the server's stop):
	// Running, the default session, a named player out of edit mode.
	// Their items and carried numbers need nothing: their entity keeps them
	// through the round (and through Stop with keep_inventory)
	void Module::keep_spot(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end() || m_active || !m_hosted || !m_session.running)
			return;
		const Peer &p = pi->second;
		if(!p.player || p.guest || p.editing || p.name.empty() || !remembers())
			return;
		json::Value s = json::object(), pos = json::array();
		auto bi = m_bodies.find(peer);
		// ([KIT_TABLE_IN_WORLD] in a chair: where they stood)
		const json::Value &sp = bi != m_bodies.end() && bi->second.chair ?
				bi->second.stood.get("pos") : json::Value();
		for(int k = 0; k < 3; k++)
			pos.append(pos_ok(sp) ? sp.at(k).as_number() + (k == 1 ? 0.5 : 0) :
					p.pos[k]);
		s.set("scene", p.scene);
		s.set("pos", pos);
		s.set("yaw", bi != m_bodies.end() ? bi->second.look_yaw : 0.0);
		m_spots.set(p.name, s);
		m_runtime_dirty = true;
		log_i(MODULE, "%s kept at (%g, %g, %g) in %s for their return",
				cs(p.name), p.pos[0], p.pos[1], p.pos[2], cs(p.scene));
	}

	// Whether a body fits at a place: its feet's cell and the one over it
	// not solid (a section not loaded is loaded for it)
	bool Module::standable(const ss_ &scene, double x, double y, double z)
	{
		auto si = m_host.scenes.find(scene);
		if(si == m_host.scenes.end())
			return false;
		const int cx = (int)std::floor(x + 0.5), cy = (int)std::floor(y + 0.5),
				cz = (int)std::floor(z + 0.5);
		bool clear = true;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			for(int j = cy; j <= cy + 1; j++){
				const pv::Vector3DInt16 sp(floor_div(cx, ss.getX()),
						floor_div(j, ss.getY()), floor_div(cz, ss.getZ()));
				if(!w->is_section_loaded(sp))
					w->load_or_generate_section(sp);
				const interface::VoxelDefinition *d = reg->get((uint32_t)reg->
						get_format().id.get(w->get_voxel(pv::Vector3DInt32(cx, j,
						cz), true).data));
				if(d && d->physically_solid)
					clear = false;
			}
		});
		return clear;
	}

	// A returning player put where they were kept (true), the spot used up;
	// one built over goes to the spawn as before
	bool Module::put_back(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end() || m_active || !remembers())
			return false;
		const ss_ name = pi->second.name;
		const json::Value s = m_spots.get(name).deepcopy();
		if(!s.is_object())
			return false;
		m_spots.del_key(name);
		m_runtime_dirty = true;
		const ss_ scene = jstr(s, "scene");
		const json::Value &pos = s.get("pos");
		if(!pos_ok(pos) || !m_host.scenes.count(scene))
			return false;
		const double x = pos.at(0u).as_number(), y = pos.at(1u).as_number(),
				z = pos.at(2u).as_number();
		if(!standable(scene, x, y, z)){
			log_i(MODULE, "%s's kept place (%g, %g, %g) is built over: the "
					"spawn", cs(name), x, y, z);
			return false;
		}
		const double look = s.get("yaw").is_number() ?
				norm_yaw(s.get("yaw").as_number()) : NAN;
		log_i(MODULE, "%s back where they were at (%g, %g, %g) in %s facing %g",
				cs(name), x, y, z, cs(scene), look);
		to_scene(peer, scene == pi->second.scene ? "" : scene, x, y, z, look);
		return true;
	}

	// A player through the round's start, once a round: their entity at its
	// start (each player type's defaults: no items, no score), the items
	// they had at the last Stop with "keep inventory"; then, as each time
	// the app places them, on_join in their scene, a spawn type's placing
	// them. At Play, keep_position leaves them where they are, and no spawn
	// type in their scene is the app's default spawn
	void Module::round_join(size_t peer, bool at_play)
	{
		auto pi = m_peers.find(peer);
		// [KIT_AGENTS] an agent has no player
		if(pi == m_peers.end() || pi->second.name.empty() ||
				m_agent_peers.count(peer))
			return;
		const ss_ name = pi->second.name, scene = pi->second.scene;
		const uint64_t pid = ensure_player(name);
		pi->second.joining = true; // [KIT_RTS]
		pi->second.away_told = false; // (on_join tells of them anew)
		bool keep_inventory = false, keep_position = false;
		between_plays(keep_inventory, keep_position);
		if(m_session.round.insert(name).second){
			Entity &pe = m_entities[pid];
			for(size_t i = 0; i < pe.comps.size(); i++)
				to_start(pe, i);
			Instance *own = own_inventory(pid);
			json::Value kept = m_aside.get(name).deepcopy();
			// [KIT_INVENTORY_PLAY] carried numbers; the slots with the items
			set_numbers(pid, kept.get("#numbers"));
			kept.del_key("#numbers");
			if(own && keep_inventory && kept.get("#slots").is_array()){
				json::Value items;
				own->state.set("slots", clean_slots(kept.get("#slots"), 0,
						&items));
				own->state.set("items", items);
			} else if(own && keep_inventory && kept.is_object() &&
					kept.size()){
				own->state.set("items", kept);
			}
			m_aside.del_key(name);
			// A game session's start: kit/arena's at_start, the numbers
			// carried in, the starting kits (after the round's joins:
			// a team's own)
			auto ci = m_carry_in.find(name);
			ss_ at_start = "kit";
			if(ci != m_carry_in.end()){
				at_start = ci->second.at_start;
				set_numbers(pid, ci->second.numbers);
				if(own && at_start == "keep"){
					json::Value items;
					own->state.set("slots", clean_slots(ci->second.slots, 0,
							&items));
					own->state.set("items", items);
				}
				m_carry_in.erase(ci);
			}
			if(at_start == "kit")
				m_kits_due.insert(std::make_pair(m_active, pid));
			m_runtime_dirty = true;
			save_session();
			log_i(MODULE, "%s goes through the round's start: inventory %s",
					cs(name), keep_inventory ? "kept" : "reset");
			// The app's inventory reset at Play only: one who joins a
			// round has the app's own, as the app keeps it
			if(app_items() && !keep_inventory && at_play)
				m_server->emit_event("kit:items", new ItemsChanged(name,
						json::object(), json::object(), true));
		}
		bool placed = false;
		// [KIT_PLAYER_PERSIST] one returning where they were: no spawn
		const bool back = !at_play && put_back(peer);
		for(auto &p : m_entities){
			ss_ es;
			// ([KIT_SCENE_PACKAGES] and the root's: a kit/lobby there)
			const bool root = p.second.parent == 1 && !p.second.has_pos &&
					p.second.kind.empty();
			if(!root && (!scene_of(p.second, &es) || es != scene))
				continue;
			for(size_t i = 0; i < p.second.comps.size(); i++){
				const Type &t = m_types[p.second.comps[i].type];
				const bool places = t.spawn && (t.spawn_param.empty() ||
						p.second.comps[i].params.get(t.spawn_param).is_true());
				if(!t.handlers.count("on_join") ||
						(places && ((at_play && keep_position) || back)))
					continue;
				placed = placed || places;
				Run r;
				r.entity = p.first;
				r.comp = i;
				r.handler = "on_join";
				r.by = "player:"+itos(pid);
				r.args.append(r.by);
				queue_run(r);
			}
		}
		// [KIT_CTF] The arena that made the game, in another scene, when
		// this is its `map`: its join (the teams)
		if(GameSession *gs = active_session()){
			auto me = m_entities.find(gs->maker);
			ss_ ms;
			if(me != m_entities.end() && scene_of(me->second, &ms) &&
					ms != scene && gs->maker_comp < me->second.comps.size() &&
					gs->map == scene){
				Run r;
				r.entity = gs->maker;
				r.comp = gs->maker_comp;
				r.handler = "on_join";
				r.by = "player:"+itos(pid);
				r.args.append(r.by);
				queue_run(r);
			}
		}
		// [KIT_TEMPLATE_ROUGH_EDGES] At Play, one a spawn type puts is in no
		// zone until its run did (an arena's pad they stood on at Play
		// counted them in, then out at once)
		if(at_play && placed){
			auto pp = m_peers.find(peer);
			if(pp != m_peers.end())
				pp->second.spawning = true;
		}
		if(at_play && !keep_position && !placed){
			log_i(MODULE, "%s to the app's default spawn", cs(name));
			m_server->emit_event("kit:spawn_player", new SpawnPlayer(peer));
		}
		send_items(name);
	}

	// Each player is told the server's state, and the app
	void Module::session_changed(bool saved, const ss_ &by)
	{
		if(!m_session.running)
			seats_home();
		for(auto &p : m_peers)
			send_state(p.first);
		m_server->emit_event("kit:session", new SessionChanged(
				m_session.running, saved, by));
	}

	// Play: a round from the start. Each instance's state from the start
	// and its on_start, voxels copied out as play writes to them, every
	// player there through the round's start
	void Module::play(const ss_ &by)
	{
		if(m_session.running)
			return;
		m_session.running = true;
		m_motion_base = now_us();
		m_pauses.clear(); // [KIT_PAUSE_ALONE]
		music_restart();
		// [KIT_VEHICLE_MOVEMENTS] steered from their rows again, play's parameters gone
		m_drives.clear();
		m_play_params.clear();
		m_player_params.clear(); // [KIT_PLAYER_PARAMS]
		m_bot_seats.clear(); // [KIT_GUIDE_STATIONS]
		m_bot_foes.clear(); // [KIT_AIRSHIPS_BOTS_LEFTOVERS]
		m_session.by = by;
		m_session.round.clear();
		// The last Stop's discarded builds are no longer to keep
		if(!m_discarded.empty())
			log_i(MODULE, "The builds of %s discarded for good",
					cs(counts_text(discarded_counts())));
		m_discarded.clear();
		save_discarded();
		drop_marks();
		{
			std::lock_guard<std::mutex> lock(m_copies_mutex);
			m_copies.clear();
		}
		clear_start_copies();
		watch(true);
		m_queue.clear();
		for(auto &pe : m_entities)
			for(size_t i = 0; i < pe.second.comps.size(); i++){
				to_start(pe.second, i);
				Run r;
				r.entity = pe.first;
				r.comp = i;
				r.handler = "on_start";
				queue_run(r);
			}
		m_runtime_dirty = true;
		settle_bodies();
		log_i(MODULE, "Play by %s: a round from the start (authored %s, "
				"start %s)", cs(by), cs(digest(authored_json())),
				cs(digest(m_start)));
		// [KIT_SYMMETRY] parity verified: each slice its source's image
		for(auto &pe : m_entities){
			symmetry::Config cf;
			ss_ why;
			if(!symmetry_in(pe.second) || !symmetry_in(pe.second)->params.get(
					"enabled").is_true() || !sym_config(pe.second, cf, why))
				continue;
			const SymCounts n = sym_copy(scene_of(pe.second), cf, false, nullptr, by);
			const ss_ ents = sym_parity_entities(pe.second, cf);
			log_i(MODULE, "kit/symmetry %s at Play: %s differ from their "
					"source's image%s%s", cs(itos(pe.first)), cs(n.text()),
					ents.empty() ? "" : "; ", cs(ents));
			if(n.cells || n.samples || n.decor || !ents.empty())
				warn("kit/symmetry "+itos(pe.first)+" at Play: "+n.text()+
						" differ from their source's image"+(ents.empty() ? "" :
						"; "+ents));
		}
		// [KIT_TEMPLATE_ROUGH_EDGES] A voxel parameter naming a voxel no
		// scene has (it draws grey, writes nothing): said, once a name
		// simplified: checked at Play only, not as it is set or loaded
		std::set<ss_> names;
		for(auto &pe : m_entities)
			for(const Instance &in : pe.second.comps){
				auto t = m_types.find(in.type);
				const json::Value &decl = t == m_types.end() ? json::Value() :
						t->second.decl.get("params");
				if(!decl.is_object())
					continue;
				for(json::Iterator it(decl); it; ++it){
					const ss_ v = in.params.get(it.key()).is_string() ?
							in.params.get(it.key()).as_string() : "";
					if(jstr(*it, "type") != "voxel" || v.empty() || v == "air" ||
							!names.insert(v).second)
						continue;
					bool known = false;
					each_registry([&](interface::VoxelRegistry *reg){
						interface::VoxelName n;
						n.block_name = v;
						known = known || reg->has(n);
					});
					if(!known)
						warn("entity "+itos(pe.first)+"'s "+in.type+" "+it.key()+
								": no voxel "+v+" (drawn grey)");
				}
			}
		// [KIT_TEXT_PLACEHOLDER] a text's {<word>:...} Kit does not know
		for(const ss_ &w : placeholder_warnings())
			warn(w);
		// Each player told first, then through the round's start
		session_changed(false, by);
		sv_<size_t> peers;
		for(auto &p : m_peers)
			peers.push_back(p.first);
		for(size_t peer : peers)
			round_join(peer, true);
		save_session();
		save_runtime();
	}

	// [KIT] stage 4d, the round's entities at Stop: those play made go,
	// the authored ones it removed come back. A player's builds among them
	// (a type with `builds`) are discarded, to keep until the next Play
	// (after sort_marks(), which starts the list)
	void Module::end_round_entities()
	{
		// [KIT_AIRSHIPS] the free copies' own voxels gone: their prefabs' again
		// (sync_free_objects() below)
		for(auto &o : m_own)
			m_free_boxes.erase(o.second.boxes);
		m_own.clear();
		sv_<uint64_t> made;
		for(auto &p : m_entities)
			if(p.second.made)
				made.push_back(p.first);
		for(uint64_t id : made){
			Entity &e = m_entities[id];
			if(e.made == 'b' && !e.made_by.empty()){
				Discarded d;
				d.by = e.made_by;
				d.entity = entity_json(e);
				m_discarded.push_back(d);
			}
			remove_node(e);
		}
		// ([KIT_AIRSHIPS] after every node: a made free copy's members are under
		// its root, their scene found through it)
		scene_moved();
		for(uint64_t id : made)
			m_entities.erase(id);
		for(auto &r : m_removed){
			if(r.second.origin == 'b' && !r.second.by.empty()){
				Discarded d;
				d.by = r.second.by;
				d.entity = entity_json(r.second.e);
				d.removed = true;
				m_discarded.push_back(d);
			}
			Entity &e = m_entities[r.first];
			e = r.second.e;
			e.node = 0;
			e.nodes.clear();
		}
		// [KIT_NESTING] once all are back: one under another is placed in
		// its frame
		for(auto &r : m_removed){
			Entity &e = m_entities[r.first];
			if(wants_node(e))
				make_node(e);
		}
		if(!made.empty() || !m_removed.empty())
			log_i(MODULE, "The round's entities: %zu made gone, %zu removed "
					"back", made.size(), m_removed.size());
		m_removed.clear();
		m_raw_made = json::array();
		sync_free_objects();
	}

	// Stop: play state thrown away. The sections play wrote to put back as
	// they were at Play, the entities it made gone and those it removed
	// back, each instance's state its start; the players' inventories
	// dropped, or put aside to give back at Play
	void Module::stop(const ss_ &by)
	{
		if(!m_session.running)
			return;
		rise_from(nullptr); // [KIT_TABLE_IN_WORLD]
		watch(false);
		flush_copies();
		// The round's marked cells as they are now: the kept ones go back
		// in over the copies, the builds are discarded with them
		sv_<Discarded> kept;
		sort_marks(kept);
		end_round_entities();
		m_session.running = false;
		m_session.by = by;
		sv_<ss_> done;
		for(const ss_ &k : m_session.copied){
			if(put_back(k))
				done.push_back(k);
			else
				m_session.restore.insert(k);
		}
		const size_t kept_n = put_cells(kept);
		save_discarded();
		m_store->batch([&](){
			for(const ss_ &k : done)
				m_store->remove(k);
		});
		m_session.copied.clear();
		clear_start_copies();
		m_queue.clear();
		m_pending_voxels.clear();
		{
			std::lock_guard<std::mutex> lock(m_writes_mutex);
			m_writes.clear();
		}
		// What the players had, put aside with "keep inventory"
		bool keep_inventory = false, keep_position = false;
		between_plays(keep_inventory, keep_position);
		// [KIT_PLAYER_PERSIST] the places of those who left, as the others'
		if(!keep_position)
			m_spots = json::object();
		m_aside = json::object();
		// [KIT_INVENTORY_PLAY] the slots with them ("#slots"), and
		// kit/player_state's carried numbers ("#numbers")
		const std::set<ss_> carry = carried_keys();
		for(auto &p : m_players){
			const Instance *own = keep_inventory ? own_inventory(p.second) :
					nullptr;
			json::Value a = json::object();
			if(own && own->state.get("items").is_object() &&
					own->state.get("items").size()){
				a = own->state.get("items").deepcopy();
				if(own->state.get("slots").is_array())
					a.set("#slots", own->state.get("slots"));
			}
			const json::Value nums = numbers_of(p.second, carry);
			if(nums.size())
				a.set("#numbers", nums);
			if(a.size())
				m_aside.set(p.first, a);
		}
		for(auto &pe : m_entities)
			for(size_t i = 0; i < pe.second.comps.size(); i++)
				to_start(pe.second, i);
		for(auto &p : m_peers)
			send_items(p.second.name);
		m_session.round.clear();
		m_runtime_dirty = true;
		save_runtime();
		save_session();
		m_store->set("authored", authored_json().stringify());
		settle_bodies();
		log_i(MODULE, "Stop by %s: %zu sections put back (%zu wait for their "
				"load), each instance at its start, inventories %s (authored "
				"%s, start %s, runtime %s)", cs(by), done.size(),
				m_session.restore.size(), keep_inventory ? "put aside" :
				"dropped", cs(digest(authored_json())), cs(digest(m_start)),
				cs(digest(runtime_json(true))));
		log_i(MODULE, "Stop by %s: %zu kept cells (edits, builds always "
				"kept) put back in, %zu builds discarded%s%s", cs(by), kept_n,
				m_discarded.size(), m_discarded.empty() ? "" : ": ",
				cs(counts_text(discarded_counts())));
		own_voxels();
		pick_provider();
		session_changed(false, by);
		if(!m_discarded.empty())
			send_discarded();
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// Save as start: the play state is the start from now on. The copies
	// go (the sections as they stand are the start), the entities play
	// made are authored and those it removed gone ([KIT] stage 4d), each
	// instance's state now its start; the round goes on
	void Module::save_as_start(const ss_ &by)
	{
		if(!m_session.running)
			return;
		flush_copies();
		const size_t n = m_session.copied.size();
		m_store->batch([&](){
			for(const ss_ &k : m_session.copied)
				m_store->remove(k);
		});
		m_session.copied.clear();
		clear_start_copies();
		// The marks with them: the round's cells are the start's now
		drop_marks();
		watch(true);
		size_t made = 0;
		for(auto &p : m_entities)
			if(p.second.made){
				p.second.made = 0;
				p.second.made_by.clear();
				p.second.maker = 0;
				p.second.maker_comp = 0;
				made++;
			}
		const size_t removed = m_removed.size();
		m_removed.clear();
		// What play moved stays where it is: its start's place now
		m_seat_home.clear();
		m_store->set("authored", authored_json().stringify());
		m_start = runtime_json(true);
		m_store->set("start", m_start.stringify());
		m_runtime_dirty = true;
		save_session();
		log_i(MODULE, "Saved as the start by %s: %zu sections' copies dropped, "
				"%zu entities made authored, %zu removed gone, the start's "
				"state %s", cs(by), n, made, removed, cs(digest(m_start)));
		history(by, "saved the round as the start");
		pick_provider();
		session_changed(true, by);
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	void Module::set_running(bool running, const ss_ &by)
	{
		if(!m_hosted || m_host.persistent)
			return;
		if(running)
			play(by.empty() ? "app" : by);
		else
			stop(by.empty() ? "app" : by);
	}

	// The builders with the tools on: their colours, selections and
	// cursors, to each of them ("you" the one it is sent to)
	void Module::send_builders()
	{
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &to : m_peers){
				if(!to.second.editing)
					continue;
				json::Value a = json::array();
				for(auto &p : m_peers){
					if(!p.second.editing)
						continue;
					json::Value b = json::object();
					b.set("name", p.second.name);
					b.set("color", COLORS[std::max(0, p.second.color) %
							NUM_COLORS]);
					b.set("sel", (int64_t)p.second.sel);
					b.set("cursor", p.second.cursor);
					b.set("you", p.first == to.first);
					a.append(b);
				}
				inetwork->send(to.first, "kit:builders", a.stringify());
			}
		});
	}

	// A colour no other builder with the tools on has
	int Module::free_color(size_t peer)
	{
		for(int c = 0; c < NUM_COLORS; c++){
			bool used = false;
			for(auto &p : m_peers)
				used = used || (p.first != peer && p.second.editing &&
						p.second.color == c);
			if(!used)
				return c;
		}
		return (int)(peer % NUM_COLORS);
	}

	// A builder's tools on or off: nothing of their play resets
	void Module::tools(Peer &p, size_t peer, bool on)
	{
		p.editing = on;
		p.color = on ? (p.color >= 0 ? p.color : free_color(peer)) : -1;
		if(!on){
			p.sel = 0;
			p.cursor = json::null();
		}
	}

	// {"op": "focus", "sel": n, "cursor": [x, y, z]}: what the builder
	// has selected and their cursor
	void Module::focus(size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		Peer &p = m_peers[peer];
		const json::Value &sel = j.get("sel"), &c = j.get("cursor");
		uint64_t id = 0;
		if(sel.is_number() && sel.as_number() == std::floor(sel.as_number()) &&
				sel.as_number() >= 0 && sel.as_number() <= 9e15)
			id = (uint64_t)sel.as_number();
		else if(!sel.is_undefined() && !sel.is_null())
			return refuse("sel: an entity's id, or 0");
		if(id && !m_entities.count(id))
			return refuse("sel: no entity "+itos(id));
		json::Value cursor = json::null();
		if(!c.is_undefined() && !c.is_null()){
			if(!pos_ok(c))
				return refuse("cursor: three numbers within "+
						itos((int)MAX_COORD));
			cursor = json::array();
			for(unsigned k = 0; k < 3; k++)
				cursor.append(std::floor(c.at(k).as_number()));
		}
		const bool other = id != p.sel;
		if(other)
			log_i(MODULE, "%s selects %s", cs(p.name),
					id ? cs("entity "+itos(id)) : "nothing");
		p.sel = id;
		p.cursor = cursor;
		send_builders();
		// Its log, in the inspector ([KIT] stage 4d)
		if(other)
			send_log(peer);
	}

	// {"op": "builder", "name": n, "on": bool}: the admin grants or takes
	// an account's edit rights, kept in builtin/accounts
	void Module::grant(size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		bool admin = false;
		const ss_ by = account_of(peer, &admin);
		if(!admin)
			return refuse("only the server's admin makes builders");
		const ss_ name = jstr(j, "name").substr(0, 64);
		const bool on = j.get("on").is_true();
		// The launcher's own user may have no account: Kit checked it
		ss_ why;
		accounts::access(m_server, [&](accounts::Interface *i){
			why = i->set_priv(name, "builder", on, by);
		});
		if(!why.empty())
			return refuse(why);
		log_i(MODULE, "%s %s builder %s", agent_of(peer) ?
				cs(m_peers[peer].name) : by.empty() ? "The local user" : cs(by),
				on ? "made" : "took", cs(name));
		m_edit_what = name+(on ? " is a builder" : " is no longer a builder");
	}

	const Module::TypesSent &Module::types_strings()
	{
		TypesSent &c = m_types_sent;
		if(c.gen == m_types_gen && c.types_n == m_types.size() &&
				c.palette_n == m_palette.size())
			return c;
		// The decl keys an editor is sent, of every type
		static const char *const KEYS[] = {"params", "inputs", "outputs",
				"gizmo", "usable", "zone", "volume", "grants", "region",
				"voxel_box", "world_region", "version", "inventory", "root",
				"no_position", "inputs_types", "outputs_types", "inputs_labels",
				"outputs_labels", "player", "ui", "about", "seat", "movement",
				"world", "environment", "parallax", "single"};
		json::Value pal = json::object();
		for(const ss_ &t : m_palette){
			const json::Value &d = m_types[t].decl;
			json::Value o = json::object();
			for(const char *k : KEYS)
				if(!d.get(k).is_undefined())
					o.set(k, d.get(k));
			if(addable(t))
				o.set("addable", true);
			// [CRAG_BEST_RESET] the inspector's Clear kept state
			if(!m_types[t].kept.empty())
				o.set("kept", true);
			// [KIT_TYPE_EDITOR] the inspector's View source (get_local())
			if(m_package_types.count(t))
				o.set("packaged", true);
			pal.set(t, o);
		}
		// The composition's types that are not in the palette, too:
		// the inspector needs every instance's parameters and signals
		json::Value types = std::move(pal);
		for(auto &t : m_types)
			if(!m_palette.count(t.first)){
				json::Value o = json::object();
				for(const char *k : KEYS)
					if(!t.second.decl.get(k).is_undefined())
						o.set(k, t.second.decl.get(k));
				if(addable(t.first))
					o.set("addable", true);
				if(!t.second.kept.empty())
					o.set("kept", true);
				if(m_package_types.count(t.first))
					o.set("packaged", true);
				types.set(t.first, o);
			}
		// [KIT] stage 4h: the controls, the movements and the seats
		// after the objects
		json::Value names = json::array();
		for(int last = 0; last < 2; last++)
			for(const ss_ &t : m_palette){
				const json::Value &d = m_types[t].decl;
				// [KIT_COMPONENTS] (one that only goes on an entity: its inspector's)
				if(!d.get("component").is_true() && (d.get("controls").is_true() ||
						d.get("movement").is_object()) == (last == 1))
					names.append(t);
			}
		c.palette = names.stringify();
		c.types = types.stringify();
		c.gen = m_types_gen;
		c.types_n = m_types.size();
		c.palette_n = m_palette.size();
		return c;
	}

	// [KIT_COMPONENTS] {"op": "add_component", "id", "type"} and {"op":
	// "remove_component", "id", "comp"}: a component without a place on an entity, or
	// off it. A type once an entity, so (entity, type) names a component whatever is
	// added or removed beside it; a comp index is as the state last said.
	bool Module::component_change(const ss_ &op, const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = entity_arg(j, "id", why);
		if(!e)
			return false;
		if(!e->kind.empty()){
			why = "entity "+itos(e->id)+" is a "+e->kind;
			return false;
		}
		if(!e->built.is_undefined()){
			why = "entity "+itos(e->id)+" is built by "+itos((uint64_t)json::jint(
					e->built, "by", 0))+": its components are its prefab's or generator's";
			return false;
		}
		Entity copy = *e;
		// [KIT_COMPONENT_ORDER] {"op": "move_component", "id", "comp", "by": -1
		// or 1}: swapped with that neighbour, both without a place
		if(op == "move_component"){
			Entity *e2 = nullptr;
			Instance *in = instance_arg(j, e2, why);
			if(!in)
				return false;
			const json::Value &bj = j.get("by");
			const int by = bj.is_number() ? (int)bj.as_number() : 0;
			const size_t i = in - &e->comps[0];
			if((by != 1 && by != -1) || (by < 0 && i == 0) ||
					(by > 0 && i + 1 >= e->comps.size())){
				why = "by: -1 or 1, to a component beside it";
				return false;
			}
			const ss_ &nb = e->comps[i + by].type;
			if(!addable(in->type) || !addable(nb)){
				why = (addable(in->type) ? nb : in->type)+
						" has a place: it stays where it is";
				return false;
			}
			std::swap(copy.comps[i], copy.comps[i + by]);
			what = "moved "+in->type+(by < 0 ? " up" : " down")+" on "+
					itos(e->id);
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			return true;
		}
		if(op == "remove_component"){
			Entity *e2 = nullptr;
			Instance *in = instance_arg(j, e2, why);
			if(!in)
				return false;
			if(!addable(in->type)){
				why = in->type+" has a place: it is what the entity is";
				return false;
			}
			if(e->comps.size() < 2){
				why = "it is the entity's last component: delete the entity";
				return false;
			}
			what = "removed "+in->type+" from "+itos(e->id);
			copy.comps.erase(copy.comps.begin() + (in - &e->comps[0]));
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			return true;
		}
		const ss_ type = jstr(j, "type");
		if(!m_palette.count(type) || !addable(type)){
			why = "no component \""+type.substr(0, 64)+"\" to add";
			return false;
		}
		if(e->comps.size() >= MAX_COMPONENTS){
			why = "an entity has "+itos(MAX_COMPONENTS)+" components at most";
			return false;
		}
		for(const Instance &in : e->comps)
			if(in.type == type){
				why = "entity "+itos(e->id)+" has a "+type;
				return false;
			}
		if(m_types[type].decl.get("component").is_true() && !e->has_pos){
			why = type+" needs a place: entity "+itos(e->id)+" has none";
			return false;
		}
		if(is_movement(type)){
			if(const Instance *mv = movement_on(*e)){
				why = "entity "+itos(e->id)+" has a movement: "+mv->type;
				return false;
			}
		}
		if((type == WAVE_TYPE || type == COURSE_TYPE) && !is_root(*e)){
			why = type+" goes on a placed prefab's root";
			return false;
		}
		Instance in;
		in.type = type;
		const json::Value &decl = m_types[type].decl.get("params");
		what = "added "+type+" to "+itos(e->id);
		if(decl.is_object())
			for(json::Iterator it(decl); it; ++it){
				// [KIT_WAVE_PIVOT_CENTER] a centre button's parameter starts there
				const bool c = jstr((*it), "button") == "center";
				in.params.set(it.key(), c ? centre_of(*e) : (*it).get("default"));
				if(c)
					what += ", its "+it.key()+" "+in.params.get(it.key()).stringify();
			}
		copy.comps.push_back(in);
		change.push_back(std::make_pair(e->id, entity_json(copy)));
		return true;
	}

	// The entities as the change has them, live: their nodes, runtime state
	// and owned voxels follow, the authored row is saved, and each editor
	// is sent the tree. undo: the editor's, which gets what puts it back.
	// Running, a deleted entity's on_remove runs first ([KIT] stage 4d)
	void Module::commit(const sv_<std::pair<uint64_t, json::Value>> &change_in,
			std::deque<Change> *undo)
	{
		// (change_in's rows in order, not copied)
		struct Row {
			uint64_t first;
			const json::Value &second;
		};
		sv_<Row> change;
		for(size_t i : order_of(change_in))
			change.push_back(Row{change_in[i].first, change_in[i].second});
		m_ui_presses[m_active].scanned = 0;
		// [KIT_SESSIONS_1] a draft's, for its Publish
		if(in_draft())
			for(const auto &c : change)
				active_session()->touched.insert(c.first);
		Change back;
		for(const auto &c : change)
			if(!c.second.is_null())
				m_pending_ids.insert(c.first);
		// [KIT_TABLE_IN_WORLD] a chair deleted or taken from its table
		std::set<uint64_t> gone;
		for(const auto &c : change){
			auto ei = m_entities.find(c.first);
			if(ei != m_entities.end() && (c.second.is_null() ||
					(uint64_t)json::jint(c.second, "parent", 1) != ei->second.parent))
				gone.insert(c.first);
		}
		if(m_session.running && !gone.empty())
			rise_from(&gone);
		for(const auto &c : change)
			if(c.second.is_null() && m_session.running &&
					m_entities.count(c.first))
				run_now(c.first, "on_remove", "app");
		// [KIT_COMPONENTS] and a removed component's
		for(const auto &c : change){
			auto ei = m_entities.find(c.first);
			if(c.second.is_null() || !m_session.running || ei == m_entities.end())
				continue;
			const json::Value &cs_ = c.second.get("components");
			for(size_t i = ei->second.comps.size(); i-- > 0;){
				const ss_ type = ei->second.comps[i].type;
				bool kept = false;
				for(unsigned k = 0; k < cs_.size() && !kept; k++)
					kept = full_type(jstr(cs_.at(k), "type")) == type;
				if(kept || !m_types[type].handlers.count("on_remove"))
					continue;
				Run r;
				r.entity = c.first;
				r.comp = i;
				r.handler = "on_remove";
				r.by = "app";
				run(r);
				ei = m_entities.find(c.first);
				if(ei == m_entities.end() || i > ei->second.comps.size())
					break;
			}
		}
		std::set<uint64_t> placed;
		m_place_batch = &placed;
		for(const auto &c : change){
			if(undo){
				auto it = m_entities.find(c.first);
				back.before.push_back(std::make_pair(c.first,
						it == m_entities.end() ? json::null() :
						entity_json(it->second)));
			}
			apply(c.first, c.second);
		}
		// What the game removed (back at Stop) under what goes now goes with it, in
		// the same undo, and the links between: a save with a parent or a link's
		// end missing does not load
		// simplified: the undo brings it back into the round, without those links
		auto there = [&](uint64_t id){
			return m_entities.count(id) || m_removed.count(id);
		};
		auto unlink = [&](Entity &e){
			for(Instance &in : e.comps)
				in.links.erase(std::remove_if(in.links.begin(), in.links.end(),
						[&](const Link &l){
					return l.name.empty() && !there(l.to);
				}), in.links.end());
		};
		if(!m_removed.empty()){
			for(auto it = m_removed.begin(); it != m_removed.end();){
				if(there(it->second.e.parent)){
					++it;
					continue;
				}
				if(undo)
					back.before.push_back(std::make_pair(it->first,
							entity_json(it->second.e)));
				m_removed.erase(it);
				it = m_removed.begin();
			}
			for(auto &r : m_removed)
				unlink(r.second.e);
			for(auto &e : m_entities)
				if(authored(e.second))
					unlink(e.second);
		}
		m_place_batch = nullptr;
		show_nodes(m_show_batch);
		m_show_batch.clear();
		place_nodes(placed);
		// [KIT_SYMMETRY] the copies as their sources are now, one undo (an
		// undo's rows have them already)
		if(undo)
			symmetries(&back.before);
		m_pending_ids.clear();
		// [KIT_AIRSHIPS_2] the regions' voxels, in the same undo
		regions_sync(undo ? &back : nullptr, "");
		if(undo){
			back.serial = ++m_change_serial;
			undo->push_back(std::move(back));
			sliced_steps(*undo); // [KIT_BUILD_SLICED]
			while(undo->size() > UNDO_MAX)
				undo->pop_front();
		}
		m_runtime_dirty = true;
		own_voxels();
		pick_provider();
		sync_free_objects();
		m_authored_dirty = true; // (save_authored())
		// [KIT_EDIT_TICK] a sliced build's landing: the editors' state the
		// next tick (send_due_states()), not in the landing's tick too
		ss_ authored;
		m_authored_share = &authored;
		for(auto &p : m_peers)
			if(p.second.editing && m_landing)
				m_state_due.insert(std::make_pair(m_active, p.first));
			else if(p.second.editing)
				send_state(p.first);
		m_authored_share = nullptr;
	}

	// [KIT_NESTING] A change in the order it applies in: the entities that
	// go first, those under others before them; then the rows, a parent's
	// before those under it (an undo's rows are its change's, in its order)
	sv_<std::pair<uint64_t, json::Value>> Module::ordered(
			const sv_<std::pair<uint64_t, json::Value>> &change)
	{
		sv_<std::pair<uint64_t, json::Value>> out;
		for(size_t i : order_of(change))
			out.push_back(change[i]);
		return out;
	}
	// (its order as indices into change: no copy of the rows)
	sv_<size_t> Module::order_of(const sv_<std::pair<uint64_t, json::Value>> &change)
	{
		sv_<size_t> out;
		sv_<size_t> gone;
		std::map<uint64_t, size_t> row;
		for(size_t i = 0; i < change.size(); i++)
			if(change[i].second.is_null())
				gone.push_back(i);
			else
				row[change[i].first] = i;
		std::stable_sort(gone.begin(), gone.end(), [&](size_t a, size_t b){
			return depth(change[a].first) > depth(change[b].first);
		});
		sv_<bool> done(change.size(), false);
		// [KIT_PREFAB_ROOT] a row coming out from under what goes (a Detach):
		// before it goes, its way up is how its node's scene is found
		std::set<uint64_t> going;
		for(size_t i : gone)
			going.insert(change[i].first);
		for(size_t i = 0; i < change.size(); i++){
			if(change[i].second.is_null())
				continue;
			auto ei = m_entities.find(change[i].first);
			if(ei != m_entities.end() && going.count(ei->second.parent)){
				done[i] = true;
				out.push_back(i);
			}
		}
		for(size_t i : gone)
			out.push_back(i);
		std::function<void(size_t, int)> put = [&](size_t i, int d){
			if(done[i])
				return;
			done[i] = true;
			auto pi = row.find((uint64_t)json::jint(change[i].second,
					"parent", 0));
			if(pi != row.end() && d < MAX_NEST + 2)
				put(pi->second, d + 1);
			out.push_back(i);
		};
		for(size_t i = 0; i < change.size(); i++)
			if(!change[i].second.is_null())
				put(i, 0);
		return out;
	}

	// (the caller sets node 0 and clears nodes for an entity it keeps)
	void Module::remove_node(const Entity &e)
	{
		if(!has_node(e))
			return;
		each_node(e, [&](magic::Node *n){
			n->Remove();
		});
	}

	// [KIT_COMPONENTS] What names an instance of `id` by its number, as an edit
	// moves them (same: each new number's old): the queued runs (one of an instance
	// gone, dropped), what it made and its sessions
	void Module::renumber(uint64_t id, const std::map<size_t, size_t> &same, size_t was)
	{
		std::map<size_t, size_t> to;
		bool moved = same.size() != was;
		for(auto &s : same){
			to[s.second] = s.first;
			moved = moved || s.first != s.second;
		}
		if(!moved)
			return;
		for(auto r = m_queue.begin(); r != m_queue.end();){
			if(r->entity == id && !to.count(r->comp)){
				r = m_queue.erase(r);
				continue;
			}
			if(r->entity == id)
				r->comp = to[r->comp];
			++r;
		}
		for(auto &p : m_entities)
			if(p.second.made && p.second.maker == id && to.count(p.second.maker_comp))
				p.second.maker_comp = to[p.second.maker_comp];
		for(auto &gs : m_sessions)
			if(gs.second->maker == id && to.count(gs.second->maker_comp))
				gs.second->maker_comp = to[gs.second->maker_comp];
	}

	void Module::apply(uint64_t id, const json::Value &after)
	{
		auto it = m_entities.find(id);
		if(after.is_null()){
			if(it != m_entities.end()){
				const bool bot = is_bot(it->second);
				remove_node(it->second);
				m_entities.erase(it);
				scene_moved();
				if(bot)
					drop_body_state("bot:"+itos(id));
			}
			return;
		}
		Entity n;
		ss_ why;
		if(!entity_from_json(after, n, why) || n.id != id ||
				!nest_ok(n, why) || (n.has_pos && !scene_of(n))){
			log_w(MODULE, "An edit of entity %s not made: %s", cs(itos(id)),
					why.empty() ? "no parent or scene" : cs(why));
			return;
		}
		// Links to what is no longer there (an undo past a delete of
		// someone else's) are left out
		for(Instance &in : n.comps)
			in.links.erase(std::remove_if(in.links.begin(), in.links.end(),
					[&](const Link &l){
				return l.name.empty() && !m_entities.count(l.to) &&
						!m_pending_ids.count(l.to);
			}), in.links.end());
		const bool had = it != m_entities.end();
		// An edit that puts one play moved elsewhere: that place is its
		// composition's, not the one before play moved it
		if(had)
			for(int k = 0; k < 3; k++)
				if(std::fabs(n.pos[k] - it->second.pos[k]) > 1e-6 ||
						std::fabs(n.yaw - it->second.yaw) > 1e-6 ||
						std::fabs(n.pitch - it->second.pitch) > 1e-6 ||
						std::fabs(n.roll - it->second.roll) > 1e-6)
					m_seat_home.erase(id);
		sv_<size_t> fresh;
		// Running, an instance whose parameters changed is told which, and
		// what each was ([KIT] stage 4d)
		sv_<std::pair<size_t, json::Value>> changed;
		// [KIT_COMPONENTS] The same instance is the same type's, wherever Remove or an
		// undo put it. What named it by its number goes with it
		std::map<size_t, size_t> same;
		std::set<size_t> taken;
		for(size_t i = 0; had && i < n.comps.size(); i++)
			for(size_t k = 0; k < it->second.comps.size(); k++)
				if(!taken.count(k) && it->second.comps[k].type == n.comps[i].type){
					taken.insert(k);
					same[i] = k;
					break;
				}
		renumber(id, same, had ? it->second.comps.size() : 0);
		for(size_t i = 0; i < n.comps.size(); i++){
			Instance &in = n.comps[i];
			if(same.count(i)){
				// The same instance: its runtime state goes on
				const Instance &was = it->second.comps[same[i]];
				in.state = was.state;
				in.disabled = was.disabled;
				in.timers = was.timers;
				in.inside = was.inside;
				json::Value old = json::object();
				for(json::Iterator pi(in.params); pi; ++pi)
					if(!(*pi == was.params.get(pi.key())))
						old.set(pi.key(), was.params.get(pi.key()));
				if(old.size())
					changed.push_back(std::make_pair(i, old));
				continue;
			}
			// simplified: a new instance (an undone delete's too) starts
			// with its type's defaults; the runtime state of a deleted one
			// is not kept for an undo
			state_defaults(in);
			fresh.push_back(i);
		}
		if(had){
			n.node = it->second.node;
			n.nodes = it->second.nodes;
			// ([KIT_SCENE_PACKAGES] a root UI element's in each scene)
			const bool ru = root_ui(n);
			if((n.node && (!wants_node(n) || ru ||
					scene_of(n) != scene_of(it->second))) ||
					(!n.nodes.empty() && !ru)){
				remove_node(it->second);
				n.node = 0;
				n.nodes.clear();
			}
		}
		// [KIT_ROOT_EDIT] Onto the app root or off it: what is under it has
		// its nodes where it is now (a panel's UI elements: in each scene)
		sv_<uint64_t> under;
		if(had && n.parent != it->second.parent){
			ss_ was, now;
			scene_of(it->second, &was);
			scene_of(n, &now);
			if(was != now)
				for(uint64_t c : group_of(id, m_entities.size()))
					if(c != id){
						Entity &ce = m_entities[c];
						remove_node(ce);
						ce.node = 0;
						ce.nodes.clear();
						under.push_back(c);
					}
		}
		const bool was_piece = had && under_piece(it->second);
		m_entities[id] = std::move(n);
		scene_moved();
		Entity &e = m_entities[id];
		// Running, live: a new instance starts at once, and joins those in
		// its scene. Stopped, it is at its start
		ss_ scene;
		scene_of(e, &scene);
		// [KIT_COMPONENTS] on a node there already, shared state to tell
		for(size_t i : fresh)
			if(had)
				for(const ss_ &k : m_types[e.comps[i].type].shared)
					replicate_state(e, i, k);
		for(size_t i : m_session.running ? fresh : sv_<size_t>()){
			Run r;
			r.entity = id;
			r.comp = i;
			r.handler = "on_start";
			queue_run(r);
			// ([KIT_SCENE_PACKAGES] one on the root: every scene's players)
			const bool root = e.parent == 1 && !e.has_pos && e.kind.empty();
			if(!m_types[e.comps[i].type].handlers.count("on_join") ||
					(scene.empty() && !root))
				continue;
			for(auto &p : m_peers){
				if((!root && p.second.scene != scene) || !p.second.player)
					continue;
				r.handler = "on_join";
				r.by = "player:"+itos(p.second.player);
				r.args = json::array();
				r.args.append(r.by);
				queue_run(r);
			}
		}
		for(auto &c : changed){
			if(!m_session.running)
				break;
			Run r;
			r.entity = id;
			r.comp = c.first;
			r.handler = "on_params";
			r.args.append(c.second);
			queue_run(r);
		}
		if(wants_node(e) && !has_node(e)){
			make_node(e);
		} else if(has_node(e)){
			// A parameter its look is drawn from may have changed
			const ss_ show = show_of(e).stringify();
			const int pn = (int)parent_node_id(e);
			if(m_place_batch)
				m_show_batch.push_back(Show{id, show, pn});
			else
				show_nodes({Show{id, show, pn}});
		}
		// [KIT_PIECES] a kind of piece now, or no more: what is under it too
		if(had && under_piece(e) != was_piece){
			sv_<Show> shows;
			for(uint64_t c : group_of(id, m_entities.size()))
				if(c != id && has_node(m_entities[c]))
					shows.push_back(Show{c, show_of(m_entities[c]).stringify(),
							(int)parent_node_id(m_entities[c])});
			if(m_place_batch)
				m_show_batch.insert(m_show_batch.end(), shows.begin(), shows.end());
			else
				show_nodes(shows);
		}
		for(uint64_t c : under)
			if(wants_node(m_entities[c]))
				make_node(m_entities[c]);
		// [KIT_NESTING] it and what is under it where it is now (commit()'s
		// all at once after)
		if(m_place_batch)
			m_place_batch->insert(id);
		else
			place_nodes(id);
	}

	void Module::show_nodes(const sv_<Show> &shows)
	{
		std::map<main_context::SceneReference, sv_<std::pair<uint32_t,
				const Show*>>> by;
		for(const Show &sh : shows){
			auto it = m_entities.find(sh.id);
			if(it == m_entities.end())
				continue;
			const Entity &e = it->second;
			if(e.node)
				by[scene_of(e)].push_back(std::make_pair(e.node, &sh));
			for(auto &sn : e.nodes){
				auto s = m_host.scenes.find(sn.first);
				if(s != m_host.scenes.end())
					by[s->second].push_back(std::make_pair(sn.second, &sh));
			}
		}
		for(auto &b : by)
			main_context::access(m_server, b.first, [&](magic::Scene *sc){
				for(auto &ns : b.second)
					if(magic::Node *n = sc->GetNode(ns.first)){
						n->SetVar(magic::StringHash("kit_show"),
								magic::Variant(ns.second->show.c_str()));
						n->SetVar(magic::StringHash("kit_parent"),
								magic::Variant(ns.second->parent));
					}
			});
	}

	void Module::swap_ctx(Ctx &c)
	{
		using std::swap;
		m_scan_gen++; // [KIT_ENT_PERF] another session's entities
		swap(m_entities, c.entities);
		swap(m_queue, c.queue);
		swap(m_peers, c.peers);
		swap(m_runtime_dirty, c.runtime_dirty);
		swap(m_authored_dirty, c.authored_dirty);
		swap(m_authored_at, c.authored_at);
		swap(m_pending_voxels, c.pending_voxels);
		swap(m_provider, c.provider);
		swap(m_provider_comp, c.provider_comp);
		swap(m_inv_refused, c.inv_refused);
		swap(m_undo, c.undo);
		swap(m_owned_sections, c.owned_sections);
		swap(m_session, c.session);
		swap(m_start, c.start);
		swap(m_marks, c.marks);
		swap(m_marks_dirty, c.marks_dirty);
		swap(m_discarded, c.discarded);
		swap(m_removed, c.removed);
		swap(m_raw_made, c.raw_made);
		swap(m_players, c.players);
		swap(m_aside, c.aside);
		swap(m_flows, c.flows);
		swap(m_play_flows, c.play_flows);
		swap(m_logs, c.logs);
		swap(m_log_dirty, c.log_dirty);
		swap(m_worlds, c.worlds);
		swap(m_w, c.w);
		swap(m_host.scenes, c.scenes);
		swap(m_store, c.store);
		swap(m_arrive, c.arrive);
		swap(m_env_clock, c.env_clock);
		swap(m_env_sent, c.env_sent);
		swap(m_season_sent, c.season_sent);
		swap(m_cost_since, c.cost_since);
		swap(m_cost_budget, c.cost_budget);
		swap(m_costs, c.costs);
		swap(m_bodies, c.bodies);
		swap(m_controls_sent, c.controls_sent);
		swap(m_free_objects, c.free_objects);
		swap(m_own, c.own);
		swap(m_radar_at, c.radar_at);
		swap(m_free_models, c.free_models);
		swap(m_boxes_sent, c.boxes_sent);
		swap(m_seat_home, c.seat_home);
		swap(m_drives, c.drives);
		swap(m_minds, c.minds);
		swap(m_bot_seats, c.bot_seats);
		swap(m_motions, c.motions);
		swap(m_track_sent, c.track_sent);
		swap(m_play_params, c.play_params);
		swap(m_player_params, c.player_params);
		swap(m_attached, c.attached);
		swap(m_action_names, c.action_names);
		swap(m_actions_sent, c.actions_sent);
		swap(m_actions_at, c.actions_at);
		swap(m_scene_pos, c.scene_pos);
		swap(m_clock_base, c.clock_base);
		swap(m_motion_base, c.motion_base);
		swap(m_pauses, c.pauses);
		swap(m_projectiles, c.projectiles);
	}

	void Module::swap_types(TypeTable &t)
	{
		using std::swap;
		swap(m_sources, t.sources);
		swap(m_types, t.types);
		swap(m_local_types, t.local_types);
		swap(m_palette, t.palette);
		swap(m_player_types, t.player_types);
		swap(m_types_sent, t.types_sent);
		swap(m_types_gen, t.types_gen);
		swap(m_box, t.box);
		swap(m_box_n, t.box_n);
	}

	// The members the session's (0: the default round's) from here on
	void Module::enter_session(uint64_t id)
	{
		if(id && !m_sessions.count(id))
			id = 0;
		if(id == m_active)
			return;
		swap_ctx(stash_of(m_active));
		swap_ctx(stash_of(id));
		m_active = id;
		// [KIT_DRAFT_TYPES]
		const uint64_t types_of = id && m_sessions[id]->own_types ? id : 0;
		if(types_of == m_types_of)
			return;
		for(uint64_t t : {m_types_of, types_of})
			swap_types(t ? *m_sessions[t]->own_types : m_game_types);
		m_types_of = types_of;
	}

	// [KIT_BROADCAST_SESSION] f in the default session's scope and then in
	// each other's: m_peers is a session's, so what is the whole server's
	// (item types, voxel types, textures, packages, prefabs) is sent so
	void Module::each_session(const std::function<void()> &f)
	{
		sv_<uint64_t> ids = {0};
		for(auto &s : m_sessions)
			ids.push_back(s.first);
		for(uint64_t id : ids){
			SessionScope sc(*this, id);
			f();
		}
	}

	// [KIT_DRAFT_TYPES] f in each session whose types are those at hand
	void Module::each_type_session(const std::function<void()> &f)
	{
		const uint64_t of = m_types_of;
		each_session([&]{
			if(m_types_of == of)
				f();
		});
	}

	// f with each type table there is but the one at hand
	void Module::each_other_types(const std::function<void()> &f)
	{
		const uint64_t of = m_types_of;
		each_session([&]{
			if(m_types_of != of && m_types_of == m_active)
				f();
		});
	}

	// The draft at hand its own types from here on: the game's as they are
	// and a box of their own. False with why when it gets none
	bool Module::own_types_make(ss_ &why)
	{
		if(m_types_of)
			return true;
		const int64_t t0 = interface::os::time_us();
		up_<TypeTable> t(new TypeTable());
		t->sources = m_sources;
		t->types = m_types;
		t->local_types = m_local_types;
		t->palette = m_palette;
		t->player_types = m_player_types;
		TypeTable &own = *t;
		for(SlicedBuild &b : m_sliced) // (again from their start in the new box)
			if(b.session == m_active)
				build_drop_box(b);
		m_sessions[m_active]->own_types = std::move(t);
		swap_types(m_game_types);
		swap_types(own);
		m_types_of = m_active;
		if(start_box(why)){
			log_i(MODULE, "Draft %s has types of its own: %zu, their box in "
					"%.1f ms (%s)", cs(itos(m_active)), m_sources.size(),
					(interface::os::time_us() - t0) / 1e3,
					cs(m_box->engine_name()));
			return true;
		}
		why = "no box for the draft's own types: "+why;
		swap_types(own);
		swap_types(m_game_types);
		m_types_of = 0;
		m_sessions[m_active]->own_types.reset();
		return false;
	}

	// The draft at hand on the game's types again, as its entities and clients
	// are told
	void Module::own_types_drop()
	{
		GameSession *gs = active_session();
		if(!gs || !gs->own_types)
			return;
		for(auto &b : gs->own_types->base){
			auto gi = m_game_types.local_types.find(b.first);
			auto lt = m_local_types.find(b.first);
			const json::Value row = gi == m_game_types.local_types.end() ?
					json::Value() : gi->second;
			if(!same_type(row, lt == m_local_types.end() ? json::Value() :
					lt->second) && swap_local(b.first, row, false).empty())
				local_swapped(b.first, row);
		}
		SessionScope sc(*this, 0);
		gs->own_types.reset();
	}

	// The custom types whose files a draft has other than the game had as it
	// first changed them (who put one is no difference)
	sv_<ss_> Module::type_changes(const GameSession &gs)
	{
		sv_<ss_> out;
		if(!gs.own_types)
			return out;
		SessionScope sc(*this, gs.id);
		for(auto &b : gs.own_types->base){
			auto lt = m_local_types.find(b.first);
			if(!same_type(b.second, lt == m_local_types.end() ? json::Value() :
					lt->second))
				out.push_back(b.first);
		}
		std::sort(out.begin(), out.end());
		return out;
	}

	// Those of them the game has changed since too, and by whom
	json::Value Module::type_clashes(const GameSession &gs)
	{
		json::Value out = json::array();
		for(const ss_ &t : type_changes(gs)){
			SessionScope sc(*this, gs.id);
			auto lt = m_local_types.find(t);
			auto gi = m_game_types.local_types.find(t);
			const json::Value now = gi == m_game_types.local_types.end() ?
					json::Value() : gi->second;
			if(!same_type(now, gs.own_types->base[t]) && !same_type(now,
					lt == m_local_types.end() ? json::Value() : lt->second))
				out.append(t+(now.is_object() ? " (changed by "+
						jstr(now, "by")+")" : ss_(" (deleted)")));
		}
		return out;
	}

	// The editor state to every session's peers: the server's palette,
	// voxel types, textures or packages changed
	void Module::send_state_all()
	{
		each_session([&]{
			for(auto &o : m_peers)
				send_state(o.first);
		});
	}

	// The app's scene name as a session's (0 for none) and Kit's name
	uint64_t Module::split_scene(const ss_ &app, ss_ &scene)
	{
		const size_t t = app.rfind('~');
		scene = app;
		if(t == ss_::npos)
			return 0;
		const ss_ n = app.substr(t + 1);
		if(n.empty() || n.size() > 15 ||
				n.find_first_not_of("0123456789") != ss_::npos)
			return 0;
		scene = app.substr(0, t);
		return std::stoull(n);
	}

	sp_<StartCopies> Module::start_copies(const ss_ &scene)
	{
		sp_<StartCopies> &c = m_start_copies[scene];
		if(!c){
			c = std::make_shared<StartCopies>();
			c->store = m_kit_store;
		}
		return c;
	}

	// A section's live edits kept (marks 'k'), which the start's copy has
	// not before a Stop: the sessions' source reads them from the default's
	// voxels
	void Module::kept_to_copies(const ss_ &key)
	{
		if(m_active)
			return;
		sv_<pv::Vector3DInt32> cells;
		auto it = m_marks.find(key);
		if(it != m_marks.end())
			for(auto &c : it->second)
				if(c.second.kind == 'k')
					cells.push_back(pv::Vector3DInt32(std::get<0>(c.first),
							std::get<1>(c.first), std::get<2>(c.first)));
		start_copies(key.substr(0, key.find(':')))->set_kept("start:"+key,
				cells);
	}

	// The row "sessions": the next id and the app's scenes the live ones
	// have (and ended ones' not dropped yet), which a restart drops
	// (sessions are not saved), and the live ones' makers [id, entity,
	// comp], told on_session_end at the restart
	void Module::save_sessions()
	{
		json::Value live = json::array(), makers = json::array();
		for(auto &s : m_sessions){
			for(const ss_ &n : s.second->app_scenes)
				live.append(n);
			if(s.second->maker){
				json::Value m = json::array();
				m.append((int64_t)s.first);
				m.append((int64_t)s.second->maker);
				m.append((int64_t)s.second->maker_comp);
				makers.append(m);
			}
		}
		// and those of ended ones not dropped yet
		for(auto &d : m_drop_scenes)
			live.append(d.second);
		json::Value j = json::object();
		j.set("next", (int64_t)m_next_session);
		j.set("live", live);
		j.set("makers", makers);
		m_kit_store->set("sessions", j.stringify());
	}

	void Module::sessions_from_save()
	{
		ss_ row;
		if(!m_kit_store->get("sessions", row))
			return;
		const json::Value j = json::load_string(row.c_str());
		const int64_t next = json::jint(j, "next", 1);
		if(next > 0 && next < (int64_t)1e15)
			m_next_session = (uint64_t)next;
		const json::Value &live = j.get("live");
		size_t n = 0;
		for(unsigned i = 0; i < live.size(); i++)
			if(live.at(i).is_string() && m_host.drop_scene){
				m_host.drop_scene(live.at(i).as_string());
				n++;
			}
		if(n)
			log_i(MODULE, "Sessions: %zu scenes of sessions before the "
					"restart dropped", n);
		// Their makers told they ended (an arena back to its lobby)
		const json::Value &makers = j.get("makers");
		for(unsigned i = 0; i < makers.size(); i++){
			const json::Value &m = makers.at(i);
			const json::Value &e = m.at(1u), &c = m.at(2u), &id = m.at(0u);
			if(!id.is_number() || !e.is_number() || !c.is_number() ||
					!m_entities.count((uint64_t)e.as_number()))
				continue;
			Run r;
			r.entity = (uint64_t)e.as_number();
			r.comp = (size_t)std::max(0.0, c.as_number());
			r.handler = "on_session_end";
			r.args.append((int64_t)id.as_number());
			json::Value o = json::object();
			o.set("stopped", true);
			o.set("ended", "the server restarted");
			r.args.append(o);
			queue_run(r);
			log_i(MODULE, "Session %s ended by the restart",
					cs(itos((int64_t)id.as_number())));
		}
		save_sessions();
	}

	// [KIT_SESSIONS_1] One of the session's scenes as the app made it: its
	// voxels the start's, copy-on-write (SessionSource), its registry the
	// default scene's order (the copies' ids are the default's), its save
	// only what the session changed
	void Module::session_scene(const ss_ &name, main_context::SceneReference ref)
	{
		GameSession *s = active_session();
		s->app_scenes.insert(app_scene(name, m_active));
		m_ref_session[ref] = m_active;
		save_sessions();
		// [KIT_PREFAB_BENCH] a bench's: no source, the voxels' ids its builder's
		// scene's
		auto bi = m_default_ctx.scenes.find(s->bench ? s->back_scene : name);
		const main_context::SceneReference base =
				bi == m_default_ctx.scenes.end() ? nullptr : bi->second;
		sp_<SessionSource> src = std::make_shared<SessionSource>();
		src->scene = name;
		src->copies = start_copies(name);
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(ref);
			voxelworld::Instance *b = base ? ivw->get_instance(base) : nullptr;
			if(!w)
				return;
			if(b){
				interface::VoxelRegistry *reg = w->get_voxel_reg();
				size_t off = 0;
				for(const interface::VoxelDefinition &d :
						b->get_voxel_reg()->get_all()){
					if(d.id == interface::VOXELTYPEID_UNDEFINED)
						continue;
					// By id: a name looked up that is not there is a warning
					const interface::VoxelDefinition *have = reg->get(d.id);
					if(have)
						off += !(have->name == d.name);
					else
						off += reg->add_voxel(d) != d.id;
				}
				if(off)
					log_w(MODULE, "Session %s: %zu voxel ids of scene %s "
							"not the default's: its voxels read wrong",
							cs(itos(m_active)), off, cs(name));
			}
			src->base = b;
			// [KIT_SESSION_UNDRAWN_HOLD] A sourced section is about 8 ms
			// with its commit (the copy by rows): 6 a pass costs what the
			// default's 2 did at 30 ms, and the far side of a 320-wide map
			// was in 3-4 s after the start at 2
			if(!s->bench){
				w->set_section_source(src);
				w->set_stream_budget(6);
			}
			w->set_writes_alter(true);
			w->set_save_unaltered(false);
		});
	}

	// A session from the start ([KIT_SESSIONS_1]): the composition's
	// entities at their start (the row "start" over the types' defaults),
	// each scene's World as the default's, its on_start runs. 0 with why
	// when refused. Made at the top (the default round entered)
	uint64_t Module::make_session(bool draft, const ss_ &by, uint64_t maker,
			size_t comp, ss_ &why, const json::Value *bench,
			const ss_ &back_scene)
	{
		if(!m_host.make_scene || !m_host.drop_scene){
			why = "the app makes no scenes for sessions";
			return 0;
		}
		if(m_host.persistent){
			why = "the world is persistent: no sessions";
			return 0;
		}
		if(m_sessions.size() >= MAX_SESSIONS){
			why = itos(MAX_SESSIONS)+" sessions at most";
			return 0;
		}
		// A copy: the session's entities are its own
		const json::Value c = bench ? *bench : json::load_string(
				authored_json().stringify().c_str());
		const uint64_t id = m_next_session++;
		up_<GameSession> s(new GameSession());
		s->id = id;
		s->draft = draft;
		s->by = by;
		s->maker = maker;
		s->maker_comp = comp;
		s->store.reset(new OverlayStore());
		s->store->base = m_kit_store;
		s->ctx.store = s->store.get();
		s->ctx.w = &m_none;
		s->ctx.clock_base = interface::os::game_us();
		// [KIT_PREFAB_BENCH] a bench's components do not run
		s->bench = bench != nullptr;
		s->back_scene = back_scene;
		s->ctx.session.running = !bench;
		s->ctx.session.by = by;
		s->ctx.start = m_start.deepcopy();
		m_sessions[id] = std::move(s);
		save_sessions();
		bool ok = false;
		{
			SessionScope sc(*this, id);
			ok = session_load(c, why);
		}
		if(!ok){
			end_session(id, "", false);
			return 0;
		}
		log_i(MODULE, "Session %s (%s) by %s: %zu entities from the start",
				cs(itos(id)), bench ? "a bench" : draft ? "a draft" : "a game",
				cs(by),
				stash_of(id).entities.size());
		return id;
	}

	bool Module::session_load(const json::Value &c, ss_ &why)
	{
		const uint64_t next = m_next_id;
		const bool bench = active_session()->bench;
		for(auto &sc : m_default_ctx.scenes)
			if((!bench || sc.first == m_host.world_scene) &&
					!m_host.scenes.count(sc.first) && !make_scene(sc.first, why))
				return false;
		// [KIT_PREFAB_BENCH] its World its own, not the save's row
		if(bench)
			m_store->remove("world");
		if(!load_composition(c, why))
			return false;
		m_next_id = std::max(m_next_id, next);
		if(!host_world(why))
			return false;
		for(auto &pe : m_entities)
			for(size_t i = 0; !bench && i < pe.second.comps.size(); i++){
				to_start(pe.second, i);
				Run r;
				r.entity = pe.first;
				r.comp = i;
				r.handler = "on_start";
				queue_run(r);
			}
		for(auto &p : m_entities)
			if(wants_node(p.second))
				make_node(p.second);
		own_voxels();
		pick_provider();
		sync_free_objects();
		m_runtime_dirty = true;
		return true;
	}

	// A peer out of its round (as a leave, their entity there kept) and the
	// app told to take them to the scene of that name in session `to` (0:
	// the default; there at the scene's spawn), where set_peer() joins them
	// to its round. At the top
	void Module::move_peer(size_t peer, uint64_t to)
	{
		// [KIT_AGENT_NEXT_1] 2: an agent's at once (no client places it)
		if(m_agent_peers.count(peer))
			return agent_move(peer, to);
		const uint64_t from = session_of_peer(peer);
		if(from == to || (to && !m_sessions.count(to)))
			return;
		ss_ scene;
		double pos[3] = {0.5, 1, 0.5};
		round_ends(peer, from, to);
		{
			SessionScope sc(*this, from);
			auto pi = m_peers.find(peer);
			if(pi == m_peers.end())
				return;
			scene = pi->second.scene;
			for(int k = 0; k < 3; k++)
				pos[k] = pi->second.pos[k];
			if(!to && pi->second.editing)
				m_tools_back.insert(peer);
			if(m_types_of)
				for(auto &b : m_sessions[from]->own_types->base)
					m_draft_parts[peer].insert(b.first);
			// [KIT_CTF] Waiting to respawn (on_signal) there, they wait no
			// more: back in that round later, they are alive at their max
			const uint64_t pid = pi->second.player;
			if(pid && player_waiting(pid)){
				set_health(pid, "waiting", false);
				const double max = health_max(pid);
				if(max > 0)
					set_health(pid, "hp", max);
				log_i(MODULE, "%s waits to respawn no more: moved out of "
						"session %s", cs(pi->second.name), cs(itos(from)));
			}
			leave_round(peer, false);
		}
		if(to)
			m_peer_session[peer] = to;
		else
			m_peer_session.erase(peer);
		// [KIT_CTF] a session's map (kit/arena's): into the game in that scene, and
		// back out in the arena's own
		auto msi = m_sessions.find(to ? to : from);
		const ss_ map = msi == m_sessions.end() ? "" : msi->second->map;
		if(!map.empty()){
			if(to)
				scene = map;
			else if(m_sessions.count(from)){
				SessionScope sc(*this, 0);
				auto me = m_entities.find(m_sessions[from]->maker);
				if(me != m_entities.end())
					scene_of(me->second, &scene);
			}
		}
		{
			SessionScope sc(*this, to);
			if(!m_host.scenes.count(scene))
				scene = m_host.world_scene.empty() ?
						m_host.scenes.begin()->first : m_host.world_scene;
			if(!to || !map.empty())
				scene_spawn(scene, pos[0], pos[1], pos[2]);
			// [KIT_PREFAB_BENCH] Into one: where its copy is seen from; out:
			// where they came from
			auto bi = m_sessions.find(to ? to : from);
			if(bi != m_sessions.end() && bi->second->bench){
				const GameSession &b = *bi->second;
				if(to || m_host.scenes.count(b.back_scene)){
					scene = to ? scene : b.back_scene;
					for(int k = 0; k < 3; k++)
						pos[k] = to ? b.at[k] : b.back_pos[k];
				}
			}
		}
		log_i(MODULE, "Peer %zu from session %s to session %s (scene %s)",
				peer, cs(itos(from)), cs(itos(to)), cs(app_scene(scene, to)));
		change_scene(new ChangeScene(peer, app_scene(scene, to), pos[0], pos[1],
				pos[2]));
	}

	// [KIT_INVENTORY_PLAY] A player into a game session from the default
	// round: their slots and carried numbers for its start (round_join
	// takes them by kit/arena's at_start: keep, clear or the kit); back
	// out: the round's inventory by its at_end -- "before" (the default:
	// what they had before it), keep, clear, or "living" (the round's if
	// they did not die in it) -- through the hook ("round_end": kept, gone),
	// and the numbers back. Drafts carry nothing
	void Module::round_ends(size_t peer, uint64_t from, uint64_t to)
	{
		ss_ name;
		{
			// m_peers is a session's: the peer is in `from`'s
			SessionScope sc(*this, from);
			auto pi = m_peers.find(peer);
			if(pi != m_peers.end())
				name = pi->second.name;
		}
		if(name.empty())
			return;
		const std::set<ss_> carry = carried_keys();
		if(!from && to){
			const ss_ at_start = maker_param(to, "at_start", "kit");
			if(at_start.empty())
				return;
			auto pl = m_players.find(name);
			Carry c;
			c.at_start = at_start;
			if(pl != m_players.end()){
				c.slots = slots_of(pl->second);
				c.numbers = numbers_of(pl->second, carry);
			}
			m_carry_in[name] = c;
			return;
		}
		if(!from || to)
			return;
		const ss_ at_end = maker_param(from, "at_end", "before");
		if(at_end.empty())
			return;
		json::Value before = json::array();
		{
			auto pl = m_players.find(name);
			if(pl != m_players.end())
				before = slots_of(pl->second);
		}
		json::Value kept, gone, nums = json::object();
		{
			SessionScope sc(*this, from);
			const uint64_t pid = m_peers[peer].player;
			const Instance *own = pid ? own_inventory(pid) : nullptr;
			if(!own || !own_slots())
				return;
			const json::Value round = slots_of(pid);
			const bool died = own->state.get("died").is_true();
			const bool keep = at_end == "keep" || (at_end == "living" &&
					!died);
			kept = at_end == "before" ? before : keep ? round : json::array();
			gone = keep ? json::array() : round;
			inventory_hooks(pid, "round_end", kept, gone);
			nums = numbers_of(pid, carry);
			log_i(MODULE, "%s's round ends (at_end %s%s): %s stacks kept, %s "
					"gone", cs(name), cs(at_end), died ? ", died in it" : "",
					cs(itos(kept.size())), cs(itos(gone.size())));
		}
		auto pl = m_players.find(name);
		if(pl == m_players.end() || !own_inventory(pl->second))
			return;
		set_numbers(pl->second, nums);
		set_slots(pl->second, kept);
	}

	// A session ended: its players back in the default round, its scenes
	// dropped once they are out, its maker told (on_session_end). At the top
	void Module::end_session(uint64_t id, const ss_ &by, bool tell,
			const json::Value &result)
	{
		auto it = m_sessions.find(id);
		if(it == m_sessions.end())
			return;
		sv_<size_t> peers;
		for(auto &ps : m_peer_session)
			if(ps.second == id)
				peers.push_back(ps.first);
		for(size_t peer : peers)
			move_peer(peer, 0);
		bots_back(id);
		{
			SessionScope sc(*this, id);
			m_queue.clear();
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				for(auto &s : m_host.scenes){
					voxelworld::Instance *w = ivw->get_instance(s.second);
					if(w){
						w->set_owner_handler("kit", nullptr);
						w->set_section_source(nullptr);
						w->set_load_points({});
					}
				}
			});
			for(auto &s : m_host.scenes){
				worldgen::access(m_server, [&](worldgen::Interface *i){
					if(i->get_instance(s.second))
						i->delete_instance(s.second);
				});
				heightmap::access(m_server, [&](heightmap::Interface *ih){
					if(ih->get_instance(s.second))
						ih->delete_instance(s.second);
				});
				if(m_server->has_module("voxel_objects"))
					voxel_objects::access(m_server, [&](
							voxel_objects::Interface *io){
						if(io->get_instance(s.second))
							io->delete_instance(s.second);
					});
				m_ref_session.erase(s.second);
			}
		}
		GameSession &s = *it->second;
		for(const ss_ &n : s.app_scenes)
			m_drop_scenes.push_back(std::make_pair(
					interface::os::time_us() + 2000000, n));
		const uint64_t maker = s.maker;
		const size_t comp = s.maker_comp;
		log_i(MODULE, "Session %s ended%s", cs(itos(id)),
				by.empty() ? "" : cs(" by "+by));
		m_ui_presses.erase(id);
		m_sessions.erase(it);
		save_sessions();
		if(tell && maker && m_entities.count(maker)){
			Run r;
			r.entity = maker;
			r.comp = comp;
			r.handler = "on_session_end";
			r.args.append((int64_t)id);
			r.args.append(result);
			queue_run(r);
		}
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// The app's scenes of ended sessions, once their players are out
	void Module::drop_scenes()
	{
		const int64_t now = interface::os::time_us();
		for(size_t i = 0; i < m_drop_scenes.size();){
			if(m_drop_scenes[i].first > now){
				i++;
				continue;
			}
			const ss_ n = m_drop_scenes[i].second;
			m_drop_scenes.erase(m_drop_scenes.begin() + i);
			m_host.drop_scene(n);
			log_i(MODULE, "Session scene %s dropped", cs(n));
		}
		save_sessions();
	}

	// [KIT_MAP_ROTATION] Whether an entity is in a map its session was not
	// picked for: the map's whole content is the copy's, as the start is, and
	// none of it runs (its timers would reach the arena's "win").
	// simplified: the map's scene is still made per session, its entities
	// still loaded; loading only the picked map would make many maps cheaper
	bool Module::left_out(uint64_t entity, const std::set<ss_> &maps)
	{
		if(maps.empty())
			return false;
		auto it = m_entities.find(entity);
		ss_ scene;
		return it != m_entities.end() && scene_of(it->second, &scene) &&
				maps.count(scene);
	}

	// [KIT_MAP_ROTATION_LEFTOVERS] (3) What runs nothing in this round: a
	// session's left-out maps; in the default round every kit/arena's maps
	// (arena.lua's maps_of(): scene names, "*" its listed scenes) less its own
	// scene, so a map runs only in a round on it.
	// simplified: made each tick with runs queued (a scan of the entities);
	// kept until an edit or Play is the upgrade if a big world makes it a cost
	std::set<ss_> Module::left_out_maps()
	{
		if(const GameSession *gs = active_session())
			return gs->left_out;
		std::set<ss_> out;
		if(m_active)
			return out;
		for(auto &p : m_entities){
			for(const Instance &in : p.second.comps){
				if(in.type != "kit/arena")
					continue;
				std::set<ss_> maps;
				const ss_ v = jstr(in.params, "maps") + " ";
				ss_ w;
				for(char ch : v){
					if(isalnum((unsigned char)ch) || ch == '_' || ch == '*'){
						w += ch;
						continue;
					}
					if(w == "*"){
						const json::Value l = listed_scenes(&p.second);
						for(unsigned i = 0; i < l.size(); i++)
							maps.insert(jstr(l.at(i), "scene"));
					} else if(m_host.scenes.count(w)){
						maps.insert(w);
					}
					w.clear();
				}
				ss_ own;
				scene_of(p.second, &own);
				maps.erase(own);
				out.insert(maps.begin(), maps.end());
			}
		}
		return out;
	}

	// What the tick's runs asked of sessions, at the top
	void Module::session_ops()
	{
		while(!m_session_ops.empty()){
			const SessionOp o = m_session_ops.front();
			m_session_ops.pop_front();
			if(o.op == "start"){
				ss_ why;
				const uint64_t id = make_session(false, o.by, o.maker, o.comp,
						why);
				if(!id){
					log_i(MODULE, "Entity %s's session refused: %s",
							cs(itos(o.maker)), cs(why));
					add_log(o.maker, "session refused: "+why);
					continue;
				}
				add_log(o.maker, "session "+itos(id)+" started");
				// (counted first: a move runs its join); the bots it takes
				// too, or each one's join is late (a tie at random)
				size_t taken = 0;
				for(size_t peer : o.peers)
					taken += !session_of_peer(peer);
				for(uint64_t b : o.bots)
					taken += bot_free(b);
				m_sessions[id]->start_players = taken;
				// [KIT_MAP_ROTATION] the map asked for; of the others never
				// the arena's own scene
				GameSession &gs = *m_sessions[id];
				gs.map = o.map;
				if(!m_host.scenes.count(gs.map))
					gs.map.clear();
				gs.left_out = o.left_out;
				gs.left_out.erase(gs.map);
				auto me = m_entities.find(o.maker);
				ss_ own;
				if(me != m_entities.end() && scene_of(me->second, &own))
					gs.left_out.erase(own);
				if(!gs.map.empty())
					log_i(MODULE, "Session %s on the map %s", cs(itos(id)),
							cs(gs.map));
				for(size_t peer : o.peers)
					if(!session_of_peer(peer))
						move_peer(peer, id);
				bots_into(o.bots, id);
				Run r;
				r.entity = o.maker;
				r.comp = o.comp;
				r.handler = "on_session_start";
				r.args.append((int64_t)id);
				queue_run(r);
			} else if(o.op == "move"){
				for(size_t peer : o.peers)
					if(session_of_peer(peer) == o.from)
						move_peer(peer, o.target);
				if(!o.from)
					bots_into(o.bots, o.target);
			} else if(o.op == "end"){
				end_session(o.target, o.by, true, o.result);
			}
		}
	}

	// A run's c:session_start(players), c:session_move(player, id),
	// c:session_end(id): the players it reaches (in its zone, the run's,
	// any for a type with `reads_players`), the sessions it made; none from a
	// session but its own end and moves back
	void Module::session_fx(const Entity &e, size_t comp, const Run &r,
			const json::Value &ops)
	{
		const Instance &in = e.comps[comp];
		const bool any = m_types[in.type].players;
		const uint64_t run_player = actor_id(r.by);
		auto may = [&](uint64_t pid){
			return pid && (any || pid == run_player ||
					in.inside.count(itos(pid)) || in.inside.count("bot:"+itos(pid)));
		};
		auto peer_of_player = [&](uint64_t pid, size_t &peer){
			for(auto &p : m_peers)
				if(p.second.player == pid){
					peer = p.first;
					return true;
				}
			return false;
		};
		auto made_by = [&](uint64_t id){
			auto it = m_sessions.find(id);
			return it != m_sessions.end() && it->second->maker == e.id &&
					it->second->maker_comp == comp;
		};
		for(unsigned i = 0; i < ops.size() && i < 8; i++){
			const json::Value &o = ops.at(i);
			const ss_ op = jstr_at(o, 0);
			SessionOp so;
			so.op = op;
			so.from = m_active;
			so.maker = e.id;
			so.comp = comp;
			so.by = r.by;
			ss_ why;
			if(op == "start"){
				if(m_active)
					why = "no session from inside one";
				const json::Value &l = o.at(1u);
				std::set<uint64_t> want;
				if(l.is_array()){
					for(unsigned k = 0; k < l.size() && k < 64; k++)
						if(l.at(k).is_number())
							want.insert((uint64_t)std::max(0.0,
									l.at(k).as_number()));
				} else {
					for(const ss_ &x : in.inside)
						want.insert(std::stoull(x));
					if(run_player)
						want.insert(run_player);
				}
				for(uint64_t pid : want){
					size_t peer = 0;
					if(!may(pid))
						why = "player "+itos(pid)+" is not one it reaches";
					else if(peer_of_player(pid, peer))
						so.peers.push_back(peer);
					else if(is_bot_id(pid))
						so.bots.push_back(pid);
				}
				// [KIT_MAP_ROTATION]
				so.map = jstr_at(o, 2);
				if(!so.map.empty() && !m_host.scenes.count(so.map))
					why = "no scene "+so.map.substr(0, 32);
				const json::Value &others = o.at(3u);
				for(unsigned k = 0; others.is_array() && k < others.size() &&
						k < 64; k++)
					so.left_out.insert(jstr_at(others, k));
			} else if(op == "move"){
				const uint64_t pid = o.at(1u).is_number() ?
						(uint64_t)std::max(0.0, o.at(1u).as_number()) : 0;
				so.target = o.at(2u).is_number() ?
						(uint64_t)std::max(0.0, o.at(2u).as_number()) : 0;
				size_t peer = 0;
				// [KIT_GUIDE_BOTS_2] a bot from the default
				if(may(pid) && !m_active && is_bot_id(pid))
					so.bots.push_back(pid);
				else if(!may(pid) || !peer_of_player(pid, peer))
					why = "player "+itos(pid)+" is not one it reaches here";
				else if(m_active ? so.target != 0 : !made_by(so.target))
					why = "session "+itos(so.target)+" is not one it made";
				if(peer)
					so.peers.push_back(peer);
			} else if(op == "end"){
				so.target = o.at(1u).is_number() ?
						(uint64_t)std::max(0.0, o.at(1u).as_number()) : 0;
				if(m_active ? so.target != m_active : !made_by(so.target))
					why = "session "+itos(so.target)+" is none it made";
				// [KIT_MINIGAMES_1] its result for the maker, 4 KiB at most
				const json::Value &res = o.at(2u);
				if(!res.is_undefined() && !res.is_null() &&
						res.stringify().size() > 4096)
					why = "a result past 4096 bytes";
				else if(!res.is_undefined())
					so.result = res.deepcopy();
			} else {
				why = "no session op "+op.substr(0, 16);
			}
			if(!why.empty()){
				add_log(e.id, "session_"+op.substr(0, 16)+" refused: "+why);
				continue;
			}
			m_session_ops.push_back(so);
		}
	}

	// The rounds' sessions' stats ({"op": "sessions"}): each one's kind,
	// players, clock, entities, runtime and voxel sections
	json::Value Module::session_stats()
	{
		json::Value a = json::array();
		sv_<uint64_t> ids = {0};
		for(auto &s : m_sessions)
			ids.push_back(s.first);
		size_t default_loaded = 0;
		for(uint64_t id : ids){
			SessionScope sc(*this, id);
			json::Value j = json::object();
			GameSession *gs = active_session();
			j.set("id", (int64_t)id);
			j.set("kind", ss_(!gs ? "default" : gs->bench ? "bench" :
					gs->draft ? "draft" : "game"));
			j.set("by", gs ? gs->by : m_session.by);
			json::Value pl = json::array();
			for(auto &p : m_peers)
				pl.append(p.second.name);
			j.set("players", pl);
			j.set("clock", (int64_t)(now_us() / 1000000));
			j.set("entities", (int64_t)m_entities.size());
			j.set("runtime", digest(runtime_json()));
			size_t loaded = 0, sourced = 0, saved = 0, altered = 0, all = 0;
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				for(auto &s : m_host.scenes){
					voxelworld::Instance *w = ivw->get_instance(s.second);
					if(!w)
						continue;
					// A session's: what it changed written (its own)
					if(id)
						w->save();
					size_t l = 0, a = 0;
					sourced += w->sourced_sections(&l, &a);
					loaded += l;
					all += a;
					for(const auto &st : w->section_stats()){
						saved++;
						altered += st.altered;
					}
				}
			});
			j.set("sourced", (int64_t)sourced);
			j.set("sourced_loaded", (int64_t)loaded);
			j.set("sections", (int64_t)saved);
			j.set("altered", (int64_t)altered);
			// Its sections in memory; a session's: those it wrote, and
			// those of the default's it holds no copy of
			j.set("loaded", (int64_t)all);
			if(!id)
				default_loaded = all;
			if(gs){
				j.set("written", (int64_t)gs->written.size());
				j.set("shared", (int64_t)(default_loaded > all ?
						default_loaded - all : 0));
			}
			a.append(j);
		}
		return a;
	}

	// A builder's private draft ([KIT_SESSIONS_1]): a session of the start
	// for them alone, their tools on in it
	void Module::make_draft(Peer &p, size_t peer,
			const std::function<void(const ss_&)> &refuse)
	{
		if(m_active)
			return refuse("in a session already");
		// [KIT_AGENT_NEXT_1] 2: a builder whose agent has a draft goes into
		// it, to see it (Leave draft takes them back alone)
		for(auto &s : m_sessions)
			if(s.second->draft && !s.second->bench && !m_agent_peers.count(peer)
					&& s.second->by == p.name+"'s agent"){
				log_i(MODULE, "%s goes into their agent's draft %s", cs(p.name),
						cs(itos(s.first)));
				return move_peer(peer, s.first);
			}
		ss_ why;
		const uint64_t id = make_session(true, p.name, 0, 0, why);
		if(!id)
			return refuse(why);
		move_peer(peer, id);
	}

	// [KIT_PREFAB_BENCH] {"op": "prefab_bench", "prefab": name}: a clean place
	// to edit a prefab of the builder's own. A session of its own (so its own
	// entities, undo, peers and voxels, and nothing saved; a restart drops it):
	// an empty infinite World of their scene's look, the components not running,
	// one copy at the origin, its voxels laid out as their sections load. Its
	// Save is the root's save_prefab; the project's copies follow it
	// (bench_follow()). {"op": "leave_draft"} ends it, as does leaving.
	// One a builder, for them alone; MAX_SESSIONS with the others
	void Module::prefab_bench(Peer &p, size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		if(m_active)
			return refuse("in a session already");
		const ss_ name = jstr(j, "prefab");
		const json::Value *pf = prefab(name);
		if(!pf)
			return refuse("no prefab \""+name.substr(0, 130)+"\"");
		const ss_ author = prefab_author(p);
		if(author.empty() || name.compare(0, author.size() + 1, author+"/") != 0
				|| !jstr(*pf, "package").empty())
			return refuse(name+" is not yours: Make prefab makes one of your "
					"own of it");
		const uint64_t from = scene_id(p.scene);
		if(!from || m_host.world_scene.empty() || !world_named(p.scene))
			return refuse("not in a scene with a World");
		json::Value looks;
		{
			WorldScope ws(m_w, world_named(p.scene));
			looks = world_params();
		}
		const uint64_t sid = m_next_id;
		m_next_id += 2;
		json::Value es = json::array(), sc = json::object(), wo = json::object(),
				comps = json::array(), comp = json::object(),
				params = json::object();
		sc.set("id", (int64_t)sid);
		sc.set("parent", (int64_t)1);
		sc.set("name", m_host.world_scene);
		sc.set("kind", "scene");
		es.append(sc);
		for(const char *k : {"biome", "materials", "sky_light"})
			if(!looks.get(k).is_undefined())
				params.set(k, looks.get(k));
		params.set("generator", "empty");
		params.set("size", "infinite");
		params.set("surface", "voxels");
		params.set("decorations", false);
		params.set("caves", false);
		comp.set("type", "kit/terrain");
		comp.set("params", params);
		comps.append(comp);
		wo.set("id", (int64_t)(sid + 1));
		wo.set("parent", (int64_t)sid);
		wo.set("name", "World");
		wo.set("components", comps);
		es.append(wo);
		// Its environment too: the same light
		for(auto &pe : m_entities){
			if(pe.second.parent != from || pe.second.has_pos)
				continue;
			bool env = false;
			for(const Instance &i : pe.second.comps)
				env = env || i.type == "kit/environment";
			if(!env)
				continue;
			Entity c = pe.second;
			c.id = m_next_id++;
			c.parent = sid;
			for(Instance &i : c.comps)
				i.links.clear();
			es.append(entity_json(c));
		}
		json::Value all = json::object();
		all.set("entities", es);
		all.set("next_id", (int64_t)m_next_id);
		ss_ why;
		const uint64_t id = make_session(true, p.name, 0, 0, why, &all, p.scene);
		if(!id)
			return refuse(why);
		GameSession &gs = *m_sessions[id];
		gs.prefab = name;
		for(int k = 0; k < 3; k++)
			gs.back_pos[k] = p.pos[k];
		const json::Value &vx = pf->get("voxels");
		gs.at[0] = 0.5;
		gs.at[1] = 2;
		gs.at[2] = -7.5;
		if(vx.is_object()){
			const json::Value &a = vx.get("at"), &n = vx.get("size");
			json::Value box = json::array();
			for(unsigned k = 0; k < 3; k++)
				box.append(a.at(k));
			for(unsigned k = 0; k < 3; k++)
				box.append(a.at(k).as_number() + n.at(k).as_number() - 1);
			gs.box = box;
			gs.stamp = vx.deepcopy();
			gs.at[0] = a.at(0u).as_number() + n.at(0u).as_number() / 2;
			gs.at[1] = a.at(1u).as_number() + n.at(1u).as_number() + 2;
			gs.at[2] = a.at(2u).as_number() - 8;
		}
		bool ok = false;
		{
			SessionScope scope(*this, id);
			Peer t;
			t.name = p.name;
			t.scene = m_host.world_scene;
			json::Value a = json::object(), pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append((int64_t)0);
			a.set("prefab", name);
			a.set("pos", pos);
			sv_<std::pair<uint64_t, json::Value>> change;
			ss_ what;
			m_paste = VoxelPaste();
			ok = place_prefab(a, t, change, what, why);
			m_paste.set = false;
			if(ok){
				gs.root = change[0].first;
				// A prefab with no place too: the box's frame is the root's
				if(change[0].second.get("pos").is_undefined())
					change[0].second.set("pos", pos);
				// ([KIT_BUILD_SLICED] its builds one call each: no undo)
				m_build_sync++;
				ok = rebuilds(change, t, what, why);
				m_build_sync--;
			}
			if(ok)
				commit(change, nullptr);
		}
		if(!ok){
			end_session(id, "", false);
			return refuse(why);
		}
		log_i(MODULE, "%s edits the prefab %s in session %s", cs(p.name), cs(name),
				cs(itos(id)));
		move_peer(peer, id);
	}

	// The bench's copy's voxels, as their sections are there; a Save waits for
	// them, or it would lose those not laid out. Entered
	void Module::bench_stamp()
	{
		GameSession *gs = active_session();
		const int64_t now = interface::os::time_us();
		if(!gs || !gs->stamp.is_object() || now < gs->stamp_next)
			return;
		gs->stamp_next = now + 500000;
		auto si = m_host.scenes.find(m_host.world_scene);
		if(si == m_host.scenes.end())
			return;
		Change nc;
		const int base[3] = {0, 0, 0};
		size_t written = 0, missing = 0, unknown = 0;
		write_voxels(gs->stamp, si->second, base, 0, nc, gs->by, written, missing,
				unknown);
		gs->stamped += written;
		if(missing)
			return;
		gs->stamp = json::null();
		log_i(MODULE, "The prefab %s's voxels laid out in session %s: %zu",
				cs(gs->prefab), cs(itos(m_active)), gs->stamped);
		for(auto &o : m_peers)
			send_state(o.first);
		// A Save drops what the scene has no voxel for: said now
		if(unknown)
			warn("the prefab "+gs->prefab+" has "+itos(unknown)+" voxels of types "
					"this scene does not have: not shown, and a Save drops them");
	}

	// A save in a bench: its own round's copies followed in rebuilds(); the
	// project's follow here. No undo: the temporary scene's history stays its
	// own, and the project's has nothing of it.
	// simplified: others' drafts' copies do not follow (as a save from a draft)
	void Module::bench_follow(Peer &p)
	{
		const ss_ name = m_bench_saved;
		m_bench_saved.clear();
		SessionScope sc(*this, 0);
		sv_<std::pair<uint64_t, json::Value>> change;
		ss_ what, why;
		m_follow = name;
		m_follow_source = 0;
		// ([KIT_BUILD_SLICED] its builds one call each: no undo)
		m_build_sync++;
		const bool ok = rebuilds(change, p, what, why) &&
				single_check(change, why);
		m_build_sync--;
		if(!ok){
			m_follow.clear();
			log_w(MODULE, "The copies of %s do not follow: %s", cs(name), cs(why));
			return;
		}
		if(change.empty())
			return;
		commit(change, nullptr);
		world_check(p.name);
		log_i(MODULE, "The project's copies of %s follow:%s", cs(name), cs(what));
	}

	// [KIT_BUILDER_ROUND_CONTROLS] A builder's "End all rounds": every game
	// session (no draft, no bench) ended as an "end" of its own, its
	// players and bots back in the default round
	void Module::end_rounds(const Peer &p, const std::function<void(const ss_&)> &refuse)
	{
		size_t n = 0;
		for(auto &s : m_sessions){
			if(s.second->draft || s.second->bench)
				continue;
			SessionOp so;
			so.op = "end";
			so.target = s.first;
			so.by = p.name;
			m_session_ops.push_back(so);
			n++;
		}
		if(!n)
			return refuse("no round is running");
		log_i(MODULE, "%s ends all rounds (%zu)", cs(p.name), n);
	}

	// [KIT_BUILDER_ROUND_CONTROLS] A builder's "Remove all bots": every bot
	// made in play (a spawner's copy, a round's copy of one), in the default
	// and in each game session, gone with what is under it. An authored bot
	// stays. simplified: no on_remove runs (a bot's types have none)
	void Module::remove_bots(const Peer &p, const std::function<void(const ss_&)> &refuse)
	{
		sv_<uint64_t> sids = {0};
		for(auto &s : m_sessions)
			if(!s.second->draft && !s.second->bench)
				sids.push_back(s.first);
		size_t n = 0;
		for(uint64_t sid : sids){
			SessionScope sc(*this, sid);
			sv_<uint64_t> bots;
			for(auto &e : m_entities)
				if(e.second.made && is_bot(e.second))
					bots.push_back(e.first);
			for(uint64_t bid : bots){
				remove_bot(bid);
				if(!sid)
					m_bots_away.erase(bid);
			}
			if(GameSession *gs = active_session())
				gs->bots -= std::min(gs->bots, bots.size());
			if(!bots.empty())
				m_runtime_dirty = true;
			n += bots.size();
		}
		if(!n)
			return refuse("no bots made in play");
		log_i(MODULE, "%s removed all bots (%zu)", cs(p.name), n);
	}

	void Module::round_controls_tick()
	{
		const int64_t now = interface::os::time_us();
		if(now - m_rc_at < 500000)
			return;
		m_rc_at = now;
		bool rounds = false, bots = false;
		sv_<uint64_t> sids = {0};
		for(auto &s : m_sessions)
			if(!s.second->draft && !s.second->bench){
				rounds = true;
				sids.push_back(s.first);
			}
		for(uint64_t sid : sids){
			SessionScope sc(*this, sid);
			for(auto &e : m_entities)
				if(e.second.made && is_bot(e.second)){
					bots = true;
					break;
				}
			if(bots)
				break;
		}
		if(rounds == m_rc_rounds && bots == m_rc_bots)
			return;
		m_rc_rounds = rounds;
		m_rc_bots = bots;
		each_session([&]{
			for(auto &o : m_peers)
				if(can_edit(o.first))
					send_state(o.first);
		});
	}

	// A bot gone with what is under it, what it carried and drove let go
	void Module::remove_bot(uint64_t bid)
	{
		const std::set<uint64_t> gone = {bid};
		rise_from(&gone); // [KIT_TABLE_IN_WORLD]
		for(uint64_t x : group_of(bid, MAX_ENTITIES)){
			auto it = m_entities.find(x);
			if(it == m_entities.end())
				continue;
			remove_node(it->second);
			m_entities.erase(it);
			scene_moved();
		}
		for(auto it = m_attached.begin(); it != m_attached.end();)
			it = it->second.player == bid ? m_attached.erase(it) : ++it;
		m_drives.erase(bid);
		drop_body_state("bot:"+itos(bid));
	}

	// Publish: the entities the draft's edits changed, as the draft has
	// them, into the default's composition (one edit, one undo), and the
	// cells its builds and edits wrote into the start, as live edits;
	// [KIT_DRAFT_TYPES] with the entities the custom types it changed, all or
	// nothing: one changed in the game meanwhile too refuses it (anyway: the
	// draft's put over that), one it deleted stays while the game uses it. The
	// draft goes on, its edits published, on the game's types
	void Module::publish(Peer &p, bool anyway,
			const std::function<void(const ss_&)> &refuse)
	{
		GameSession *s = active_session();
		if(!s || !s->draft)
			return refuse("not in a draft");
		const ss_ name = p.name;
		const size_t peer = m_edit_peer;
		TypeRows types, types_was;
		std::set<ss_> named;
		ss_ why;
		for(const ss_ &t : type_changes(*s)){
			auto lt = m_local_types.find(t);
			types.push_back({t, lt == m_local_types.end() ? json::Value() :
					lt->second});
			named.insert(t);
		}
		// (the editor asks; agent_publish() has)
		const json::Value clashes = type_clashes(*s);
		if(clashes.size() && !anyway){
			log_i(MODULE, "%s's publish of draft %s waits: %s", cs(name),
					cs(itos(m_active)), cs(clashes.stringify()));
			network::send(m_server, peer, "kit:publish_clash",
					clashes.stringify());
			return;
		}
		EntityRows change;
		for(uint64_t id : s->touched){
			auto it = m_entities.find(id);
			change.push_back(std::make_pair(id, it == m_entities.end() ||
					!authored(it->second) ? json::null() :
					entity_json(it->second)));
		}
		sv_<Write> cells;
		size_t unknown = 0;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(auto &sec : m_marks){
				const ss_ scene = sec.first.substr(0, sec.first.find(':'));
				auto si = m_host.scenes.find(scene);
				auto di = m_default_ctx.scenes.find(scene);
				voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
						ivw->get_instance(si->second);
				if(!w || di == m_default_ctx.scenes.end()){
					unknown += sec.second.size();
					continue;
				}
				for(auto &c : sec.second){
					Write wr;
					wr.scene = di->second;
					wr.p = pv::Vector3DInt32(std::get<0>(c.first),
							std::get<1>(c.first), std::get<2>(c.first));
					const interface::VoxelDefinition *d = w->get_voxel_reg()->
							get(w->get_voxel_reg()->get_format().id.get(
							w->get_voxel(wr.p).data));
					if(!d){
						unknown++;
						continue;
					}
					wr.voxel = d->name.block_name;
					wr.by = name;
					wr.origin = 'k';
					cells.push_back(wr);
				}
			}
		});
		// (before anything else, as they may not load; the entities on them
		// as they were, for the undo)
		std::map<uint64_t, json::Value> rows;
		if(!types.empty()){
			SessionScope sc(*this, 0);
			rows = rows_on(named);
			if(!types_in(types, change, types_was, why))
				return refuse(why);
		}
		for(auto &sec : m_marks)
			m_marks_dirty.insert(sec.first);
		m_marks.clear();
		s->touched.clear();
		const uint64_t id = m_active;
		SessionScope sc(*this, 0);
		// simplified: the draft's entity as it has it, over what the default
		// made of it meanwhile (no merge)
		if(!change.empty()){
			commit(change, &m_undo[name]);
			world_check(name);
		}
		if(!types.empty()){
			const ss_ kept = types_out(types, types_was);
			if(!kept.empty())
				tell(peer, kept);
			std::deque<Change> &u = m_undo[name];
			if(change.empty())
				u.push_back(Change());
			u.back().types = types_was;
			undo_rows(rows, named, u.back().before);
			while(u.size() > UNDO_MAX)
				u.pop_front();
		}
		{
			SessionScope in(*this, id);
			own_types_drop();
		}
		if(!types.empty())
			send_state_all();
		for(const Write &w : cells)
			m_start_writes.push_back(w);
		log_i(MODULE, "%s publishes draft %s: %zu entities, %zu cells, %zu "
				"types%s", cs(name), cs(itos(id)), change.size(), cells.size(),
				types_was.size(),
				unknown ? cs(", "+itos(unknown)+" not read") : "");
		history(name, "published draft "+itos(id)+": "+itos(change.size())+
				" entities, "+itos(cells.size())+" cells"+(types.empty() ? "" :
				", "+itos(types_was.size())+" custom types"));
	}
// vim: set noet ts=4 sw=4:
