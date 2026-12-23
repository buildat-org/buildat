// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// struct Plan, included by main.cpp in namespace floorplanner
// ([FILE_SPLITS_1203]: moved out as it was).

// One open plan ([FP_PLANS] 3): its save, and all of it in memory. The
// server has open as many as are in use, and closes one PLAN_IDLE_S after
// the last user has left it.
struct Plan
{
	interface::Server *m_server;
	ss_ m_name;
	// Owned by builtin/storage, which closes it when it unloads
	storage::Save *m_save = nullptr;
	storage::Store *m_store = nullptr;

	std::map<int32_t, Entity> m_ents;
	// What apply()'s rule checks looked at, an entity, a room's corner, a
	// group's member or a profile's pair of edges a unit: an edit past
	// MAX_CHECK_WORK is refused, and an editor pays for it
	// (CHECK_WORK_AN_OP), as a batch of big rooms and long runs on the
	// floor costs seconds of the module's thread
	static constexpr uint64_t MAX_CHECK_WORK = 50000000;
	uint64_t m_check_work = 0;
	// The rooms' outlines, made once an apply() by cavity_at()
	struct RoomShape
	{
		const Entity *room;
		int32_t layout;
		double area, x0, z0, x1, z1;
		sv_<std::pair<double, double>> pts;
	};
	sv_<RoomShape> m_shapes;
	bool m_shapes_made = false;
	// Each circuit's runs and its check's answer, made once an apply() by
	// check_circuit(): a batch of runs on one circuit checks it once
	std::map<int32_t, sv_<const Entity*>> m_circuit_runs;
	std::map<int32_t, ss_> m_circuits_checked;
	bool m_circuit_runs_made = false;
	// Each grouped instance's objgroup, -1 for one in two, made once an
	// apply() by group_of()
	std::map<int32_t, int32_t> m_groups;
	bool m_groups_made = false;
	// What the above hold, gone: they point into m_ents
	void forget_checks()
	{
		m_shapes.clear();
		m_shapes_made = false;
		m_groups.clear();
		m_groups_made = false;
		m_circuit_runs.clear();
		m_circuits_checked.clear();
		m_circuit_runs_made = false;
	}
	// Each voxel volume's voxels: the cell, packed as voxel_key() does, to
	// the palette entry it is made of. Kept when its definition is deleted,
	// so an undo that restores the definition gets them back.
	// simplified: a volume is one blob in the save and whole in memory; the
	// upgrade for big volumes is chunks, as voxelworld keeps them
	std::map<int32_t, std::map<int32_t, int32_t>> m_voxels;
	set_<int32_t> m_voxels_dirty;
	int32_t m_next_id = 1;
	set_<int32_t> m_dirty;
	// What is being dragged, and by whom: nobody else's batch may touch it
	std::map<int32_t, network::PeerId> m_locks;
	// The save's images/ as files for the clients: the pictures a plan can
	// be traced over. Put there by hand; a name is one file name. And the
	// image materials' pictures ([FP_IMAGE_MATERIAL]), not served as files.
	sv_<ss_> m_images;
	uint64_t m_images_bytes = 0;
	// [FP_FURNITURE_GLB] A model file's triangles, by its name (a file's
	// bytes never change: the name is their hash); 0 for none there
	std::map<ss_, size_t> m_model_tris;
	size_t model_tris(const ss_ &file)
	{
		auto it = m_model_tris.find(file);
		if(it != m_model_tris.end())
			return it->second;
		size_t tris = 0;
		const ss_ d = read_bytes(m_save->path()+"/images/"+file);
		if(d.empty() || !model_refusal(d, tris).empty())
			tris = 0;
		// (a file not there yet is read again next time)
		if(!d.empty())
			m_model_tris[file] = tris;
		return tris;
	}
	// The plan's models' triangles: each definition with a model counts
	uint64_t plan_model_tris()
	{
		uint64_t n = 0;
		for(auto &pair : m_ents)
			if(pair.second.type == "definition" && !pair.second.strs["model"].empty())
				n += model_tris(pair.second.strs["model"]);
		return n;
	}
	// Seconds with nobody in it
	float m_idle = 0;
	// Written to since the last backup, and when that was
	bool m_changed = false;
	int64_t m_last_backup = 0;
	// [FP_PLAN_LIST] What flush() writes is an edit, timed in meta/edited:
	// off for load()'s own fixes (a new plan's singletons, a migration)
	bool m_edits = false;
	// A backup opened to look at ([FP_BACKUPS]): the plan it is of, and
	// when it was made. Everyone in it is a viewer, and it goes when it
	// closes.
	ss_ m_backup_of;
	int64_t m_backup_id = 0;
	// The branch point's entities ([FP_GHOST]), read when first sent, and
	// whether its ghost was last sent on
	sv_<Entity> m_ghost;
	bool m_ghost_read = false;
	bool m_ghost_on = false;

	Plan(interface::Server *server, const ss_ &name):
		m_server(server), m_name(name)
	{}

	// The times of <save>/backups/*, newest first, and after them the
	// numbered ones from before ([FP_BACKUPS]) as -1, -2 and on: their
	// times are not known (each was copied again at every open, so their
	// files' times are all the last open's), and they are never thinned
	static sv_<int64_t> list_backups(const ss_ &path)
	{
		namespace fs = interface::fs;
		sv_<int64_t> ids, old;
		for(const fs::Node &n : fs::list_directory(path+"/backups")){
			if(!n.is_directory || n.name.empty() || n.name.size() > 18 ||
					n.name.find_first_not_of("0123456789") != ss_::npos)
				continue;
			const int64_t id = std::stoll(n.name);
			if(n.name.size() <= 2)
				old.push_back(-id);
			else
				ids.push_back(id);
		}
		std::sort(ids.begin(), ids.end(), std::greater<int64_t>());
		std::sort(old.begin(), old.end(), std::greater<int64_t>());
		ids.insert(ids.end(), old.begin(), old.end());
		return ids;
	}

	static ss_ backup_dir(const ss_ &path, int64_t id)
	{
		return path+"/backups/"+itos(id < 0 ? -id : id);
	}

	// A copy of the save into <save>/backups/<now>, then the old ones
	// thinned. The save is closed, or open and just flushed with nothing
	// written until this returns, so its write-ahead log is copied as it is.
	void backup(const ss_ &path)
	{
		namespace fs = interface::fs;
		const int64_t now = (int64_t)time(nullptr);
		const ss_ dir = path+"/backups";
		sv_<int64_t> ids;
		for(int64_t id : list_backups(path))
			if(id > 0)
				ids.push_back(id);
		if(ids.empty() || ids[0] < now){
			const ss_ to = dir+"/"+itos(now);
			fs::create_directories(to);
			bool ok = fs::copy_file(path+"/save.sqlite", to+"/save.sqlite");
			if(fs::path_exists(path+"/save.sqlite-wal"))
				ok = fs::copy_file(path+"/save.sqlite-wal",
						to+"/save.sqlite-wal") && ok;
			if(!ok){
				log_w(MODULE, "Could not back the plan up into %s", cs(to));
				fs::remove_all(to);
				return;
			}
			ids.push_back(now);
		}
		for(int64_t id : backups_to_drop(ids, now))
			fs::remove_all(dir+"/"+itos(id));
		m_last_backup = now;
		m_changed = false;
	}

	void find_images()
	{
		namespace fs = interface::fs;
		m_images.clear();
		m_images_bytes = 0;
		ss_ dir = m_save->path()+"/images";
		fs::create_directories(dir);
		for(const fs::Node &n : fs::list_directory(dir)){
			if(n.is_directory || !valid_image_name(n.name))
				continue;
			if(fs::file_size(dir+"/"+n.name) > MAX_IMAGE_BYTES){
				log_w(MODULE, "Image %s is too big to send; skipped",
						cs(n.name));
				continue;
			}
			m_images.push_back(n.name);
			m_images_bytes += fs::file_size(dir+"/"+n.name);
			if(material_image_name(n.name) || model_file_name(n.name))
				continue;
			client_file::access(m_server, [&](client_file::Interface *i){
				i->add_file_path("main/images/"+m_name+"/"+n.name, dir+"/"+n.name);
			});
		}
		log_i(MODULE, "%zu images to trace over", m_images.size());
	}

	bool load()
	{
		m_ents.clear();
		ss_ version;
		if(m_store->get("schema_version", version) &&
				std::stoi(version) > SCHEMA_VERSION){
			// A newer build's plan: refused rather than dropping what it has
			log_e(MODULE, "The plan %s is from a newer version (schema %s)",
					cs(m_name), cs(version));
			return false;
		}
		int32_t stored = version.empty() ? SCHEMA_VERSION : std::stoi(version);
		std::map<int32_t, sv_<int32_t>> old_lamps; // migrate_switches()'
		for(const ss_ &key : m_store->list("e/")){
			ss_ data;
			Entity e;
			if(!m_store->get(key, data) || !unpack(data, e) ||
					!find_schema(e.type)){
				log_w(MODULE, "Unreadable entity %s; skipped", cs(key));
				continue;
			}
			// 1 -> 2: a palette entry's colour became its own colour, and
			// `color` the paint over it
			if(stored < 2 && e.type == "palette" && e.ints.count("color") &&
					!e.ints.count("base")){
				e.ints["base"] = e.ints["color"];
				e.ints["color"] = 0xffffff;
			}
			if(old_el_look(e))
				m_dirty.insert(e.id);
			auto lamps = e.lists.find("lamps");
			if(e.type == "instance" && lamps != e.lists.end() &&
					!lamps->second.empty())
				old_lamps[e.id] = lamps->second;
			// A field added since it was saved takes its default, and one
			// that is gone goes
			Entity d = make_default(*find_schema(e.type));
			for(auto &pair : d.ints)
				if(e.ints.count(pair.first))
					pair.second = e.ints[pair.first];
			for(auto &pair : d.strs)
				if(e.strs.count(pair.first))
					pair.second = e.strs[pair.first];
			for(auto &pair : d.lists)
				if(e.lists.count(pair.first))
					pair.second = e.lists[pair.first];
			d.id = e.id;
			e = d;
			m_ents[e.id] = e;
			if(stored < SCHEMA_VERSION)
				m_dirty.insert(e.id);
			if(e.id >= m_next_id)
				m_next_id = e.id + 1;
		}
		// The singletons, and a first palette entry so a first wall has a
		// material
		for(const TypeSchema &s : SCHEMA){
			if(!s.singleton || find_singleton(s.type))
				continue;
			Entity e = make_default(s);
			e.id = m_next_id++;
			m_ents[e.id] = e;
			m_dirty.insert(e.id);
		}
		// 2 -> 3: a plan from before layouts is one, and so is a new one
		int32_t first_layout = 0;
		for(auto &pair : m_ents)
			if(pair.second.type == "layout"){
				first_layout = pair.first;
				break;
			}
		if(first_layout == 0){
			Entity e = make_default(*find_schema("layout"));
			e.id = first_layout = m_next_id++;
			m_ents[e.id] = e;
			m_dirty.insert(e.id);
		}
		set_<int32_t> moved;
		for(auto &pair : m_ents){
			Entity &e = pair.second;
			auto it = e.ints.find("layout");
			if(it == e.ints.end())
				continue;
			auto l = m_ents.find(it->second);
			if(l == m_ents.end() || l->second.type != "layout"){
				it->second = first_layout;
				m_dirty.insert(e.id);
				moved.insert(e.id);
			}
		}
		// A group's objects not in a wall and on one layout, the one most of
		// them are on (a tie: that of the first the above did not move); the
		// rest, moved by the above or before the rules covered an object's
		// moves, leave. A group of under two objects goes.
		for(auto it = m_ents.begin(); it != m_ents.end();){
			Entity &g = it->second;
			if(g.type != "objgroup"){
				++it;
				continue;
			}
			sv_<Entity*> objs;
			for(int32_t id : g.lists["members"]){
				auto i = m_ents.find(id);
				if(i != m_ents.end() && i->second.type == "instance")
					objs.push_back(&i->second);
			}
			// The layout most of those not in a wall share; of a tie, the
			// first one's the above did not move
			std::map<int32_t, size_t> on;
			for(Entity *i : objs)
				if(i->ints["host"] == 0)
					on[i->ints["layout"]]++;
			int32_t layout = 0;
			size_t most = 0;
			bool kept_put = false;
			for(Entity *i : objs){
				const int32_t l = i->ints["layout"];
				const bool put = !moved.count(i->id);
				if(i->ints["host"] == 0 && (on[l] > most ||
						(on[l] == most && put && !kept_put))){
					layout = l;
					most = on[l];
					kept_put = put;
				}
			}
			sv_<int32_t> &mem = g.lists["members"], kept;
			for(Entity *i : objs)
				if(i->ints["host"] == 0 && i->ints["layout"] == layout)
					kept.push_back(i->id);
			if(kept.size() == mem.size() && kept.size() >= 2){
				++it;
				continue;
			}
			log_i(MODULE, "%s: group %i: %zu of its %zu objects kept",
					cs(m_name), g.id, kept.size(), mem.size());
			m_dirty.insert(g.id);
			mem = kept;
			if(kept.size() < 2)
				it = m_ents.erase(it);
			else
				++it;
		}
		set_<int32_t> migrated = migrate_switches(m_ents, old_lamps, m_next_id);
		if(!migrated.empty())
			log_i(MODULE, "%s: the old switches made electrical boxes (%zu "
					"entities)", cs(m_name), migrated.size());
		m_dirty.insert(migrated.begin(), migrated.end());
		if(m_ents.size() == count_type("settings") + count_type("layout")){
			Entity e = make_default(*find_schema("palette"));
			e.id = m_next_id++;
			e.strs["name"] = "white drywall";
			m_ents[e.id] = e;
			m_dirty.insert(e.id);
			// [FP_TRIMS] Trims to start from, Finnish sizes (mm; x out
			// from the face, y away from the floor, ceiling or opening)
			static const std::pair<const char*, sv_<int32_t>> TRIMS[] = {
				{"Skirting 12 x 58, rounded", {0,0, 12,0, 12,48, 11,52, 9,55,
					6,57, 2,58, 0,58}},
				{"Quarter round 21", {0,0, 21,0, 20,5, 18,11, 15,15, 11,18,
					5,20, 0,21}},
				{"Cove moulding 40", {0,0, 40,0, 40,6, 31,7, 23,11, 16,16,
					11,23, 7,31, 6,40, 0,40}},
				{"Stepped moulding 45", {0,0, 45,0, 45,10, 32,10, 32,22, 20,22,
					20,34, 10,34, 10,45, 0,45}},
				{"Casing 12 x 42", {0,0, 10,0, 12,2, 12,34, 10,40, 6,42,
					0,42}},
			};
			for(auto &t : TRIMS){
				Entity d = make_default(*find_schema("definition"));
				d.id = m_next_id++;
				d.ints["kind"] = DK_TRIM;
				d.strs["name"] = t.first;
				d.lists["pts"] = t.second;
				check_profile(d);
				m_ents[d.id] = d;
				m_dirty.insert(d.id);
			}
		}
		m_voxels.clear();
		for(const ss_ &key : m_store->list("v/")){
			ss_ data;
			std::map<int32_t, int32_t> voxels;
			if(m_store->get(key, data) && unpack(data, voxels))
				m_voxels[std::stoi(key.substr(2))] = voxels;
		}
		m_store->set("schema_version", itos(SCHEMA_VERSION));
		log_i(MODULE, "Loaded %s: %zu entities and %zu voxel volumes",
				cs(m_name), m_ents.size(), m_voxels.size());
		return true;
	}

	size_t count_type(const ss_ &type)
	{
		size_t n = 0;
		for(auto &pair : m_ents)
			if(pair.second.type == type)
				n++;
		return n;
	}

	Entity* find_singleton(const ss_ &type)
	{
		for(auto &pair : m_ents)
			if(pair.second.type == type)
				return &pair.second;
		return nullptr;
	}

	// What the plan takes against its owner's USER_BYTES: its entities
	// and voxels as stored, and its pictures
	// simplified: the stored size by its parts, not the database file's,
	// which does not shrink when things are deleted; backups uncounted
	static uint64_t ent_bytes(const Entity &e)
	{
		uint64_t n = 16 + e.type.size();
		for(auto &i : e.ints)
			n += i.first.size() + 4;
		for(auto &t : e.strs)
			n += t.first.size() + t.second.size();
		for(auto &l : e.lists)
			n += l.first.size() + 4 * l.second.size();
		return n;
	}
	uint64_t bytes()
	{
		uint64_t n = m_images_bytes;
		for(auto &pair : m_ents)
			n += ent_bytes(pair.second);
		for(auto &pair : m_voxels)
			n += 8 * pair.second.size();
		return n;
	}

	void flush()
	{
		if(!m_store || (m_dirty.empty() && m_voxels_dirty.empty()))
			return;
		m_changed = true;
		m_store->batch([&](){
			// For the next open: changed since its last backup
			m_store->set("meta/unbacked", "1");
			if(m_edits)
				m_store->set("meta/edited", itos((int64_t)time(nullptr)));
			for(int32_t id : m_dirty){
				ss_ key = "e/"+itos(id);
				auto it = m_ents.find(id);
				if(it == m_ents.end())
					m_store->remove(key);
				else
					m_store->set(key, pack(it->second));
			}
			for(int32_t def : m_voxels_dirty)
				m_store->set("v/"+itos(def), pack(m_voxels[def]));
		});
		m_dirty.clear();
		m_voxels_dirty.clear();
	}


	// Every entity an apply() touched: whether it was there, and as it was
	typedef std::map<int32_t, std::pair<bool, Entity>> Journal;

	// Applies ops to the document, all or nothing. On success returns ""
	// and fills changed and deleted, and journal_out if given; on failure
	// the document is as it was. only (an agent's undo): the entities it
	// may change or delete; one more refuses it.
	ss_ apply(const sv_<Op> &ops, std::map<int32_t, int32_t> &placeholders,
			set_<int32_t> &changed, set_<int32_t> &deleted,
			Journal *journal_out = nullptr, const set_<int32_t> *only = nullptr)
	{
		m_check_work = 0;
		forget_checks();
		// The previous state of every entity touched, for rolling back
		Journal journal;
		int32_t next_id_before = m_next_id;
		auto touch = [&](int32_t id){
			if(journal.count(id))
				return;
			auto it = m_ents.find(id);
			journal[id] = it == m_ents.end() ? std::make_pair(false, Entity())
					: std::make_pair(true, it->second);
		};
		auto rollback = [&](const ss_ &error){
			for(auto &pair : journal){
				if(pair.second.first)
					m_ents[pair.first] = pair.second.second;
				else
					m_ents.erase(pair.first);
			}
			m_next_id = next_id_before;
			forget_checks();
			placeholders.clear();
			changed.clear();
			deleted.clear();
			return error;
		};
		auto resolve = [&](int32_t id) -> int32_t {
			if(id >= 0)
				return id;
			auto it = placeholders.find(id);
			return it == placeholders.end() ? -1 : it->second;
		};

		for(const Op &op : ops){
			const Entity &in = op.ent;
			if(op.op == 0){
				const TypeSchema *s = find_schema(in.type);
				if(!s || s->singleton)
					return rollback("Cannot create a \""+in.type+"\"");
				if(in.id >= 0 || placeholders.count(in.id))
					return rollback("A new entity needs a fresh negative id");
				if(m_ents.size() >= MAX_ENTITIES)
					return rollback("The plan is full");
				Entity e = make_default(*s);
				// [FP_WINDOWS_SASH] A new window's casing is 40 x 15 on
				// four sides (no window board: the schema's default); a
				// door's trim stays 70 x 15
				auto kind = in.ints.find("kind");
				if(in.type == "definition" && kind != in.ints.end() &&
						kind->second == DK_WINDOW){
					e.ints["trim"] = 40;
					e.ints["trim_depth"] = 15;
				}
				e.id = m_next_id++;
				placeholders[in.id] = e.id;
				touch(e.id);
				m_ents[e.id] = e;
				ss_ err = set_fields(e.id, in, resolve);
				if(!err.empty())
					return rollback(err);
				changed.insert(e.id);
			} else if(op.op == 1){
				int32_t id = resolve(in.id);
				if(!m_ents.count(id))
					return rollback("No entity "+itos(in.id));
				touch(id);
				ss_ err = set_fields(id, in, resolve);
				if(!err.empty())
					return rollback(err);
				changed.insert(id);
			} else if(op.op == 3){
				const TypeSchema *s = find_schema(in.type);
				if(!s || s->singleton)
					return rollback("Cannot restore a \""+in.type+"\"");
				if(in.id <= 0 || in.id >= m_next_id || m_ents.count(in.id))
					return rollback("Entity "+itos(in.id)+
							" cannot be restored");
				if(m_ents.size() >= MAX_ENTITIES)
					return rollback("The plan is full");
				Entity e = make_default(*s);
				e.id = in.id;
				touch(e.id);
				m_ents[e.id] = e;
				ss_ err = set_fields(e.id, in, resolve);
				if(!err.empty())
					return rollback(err);
				changed.insert(e.id);
				deleted.erase(e.id);
			} else if(op.op == 2){
				int32_t id = resolve(in.id);
				auto it = m_ents.find(id);
				if(it == m_ents.end())
					return rollback("No entity "+itos(in.id));
				if(find_schema(it->second.type)->singleton)
					return rollback("Cannot delete the "+it->second.type);
				touch(id);
				m_ents.erase(it);
				deleted.insert(id);
			} else {
				return rollback("Unknown operation");
			}
		}

		// What the deletes do to what referred to them, to a fixpoint: a
		// cascade can delete what something else refers to
		set_<int32_t> processed;
		for(;;){
			set_<int32_t> pending;
			for(int32_t id : deleted)
				if(!processed.count(id))
					pending.insert(id);
			if(pending.empty())
				break;
			processed.insert(pending.begin(), pending.end());
			sv_<int32_t> cascade;
			for(auto &pair : m_ents){
				Entity &e = pair.second;
				const TypeSchema *s = find_schema(e.type);
				for(const IntField &f : s->ints){
					if(!f.ref || !pending.count(e.ints[f.name]))
						continue;
					if(f.on_delete == OnDelete::Restrict)
						return rollback("A "+ss_(f.ref)+" still in use by "
								"a "+e.type+" cannot be deleted");
					cascade.push_back(e.id);
				}
				for(const ListField &f : s->lists){
					if(!f.ref)
						continue;
					sv_<int32_t> &list = e.lists[f.name];
					sv_<int32_t> kept;
					for(int32_t v : list)
						if(!pending.count(v))
							kept.push_back(v);
					if(kept.size() == list.size())
						continue;
					if(f.on_delete == OnDelete::Restrict)
						return rollback("A "+ss_(f.ref)+" still in use by "
								"a "+e.type+" cannot be deleted");
					touch(e.id);
					list = kept;
					changed.insert(e.id);
					if(list.size() < f.min_len)
						cascade.push_back(e.id);
				}
			}
			for(int32_t id : cascade){
				touch(id);
				m_ents.erase(id);
				deleted.insert(id);
			}
		}

		// A palette entry voxels are made of is in use, as much as one a
		// wall is made of
		for(int32_t id : deleted){
			auto it = journal.find(id);
			if(it == journal.end() || !it->second.first ||
					it->second.second.type != "palette")
				continue;
			for(auto &vol : m_voxels){
				if(!m_ents.count(vol.first))
					continue;
				for(auto &v : vol.second)
					if(v.second == id)
						return rollback("A palette entry still in use by "
								"voxels cannot be deleted");
			}
		}

		// Every reference of what changed points at what it may, all of them
		// before any rule: a rule looks at other entities (a box at its
		// runs, their other ends), which may be in this batch, unchecked
		for(int32_t id : changed){
			if(deleted.count(id))
				continue;
			ss_ err = check_refs(m_ents[id]);
			if(!err.empty())
				return rollback(err);
		}
		const ss_ too_much = "Too much to check in one edit: fewer runs, "
				"profiles or grouped objects, or fewer rooms or points on their "
				"routes";
		// An instance's group is checked with it: one moved to another
		// layout or into a wall is refused
		set_<int32_t> to_check;
		for(int32_t id : changed){
			if(deleted.count(id))
				continue;
			to_check.insert(id);
			if(m_ents[id].type == "instance" && group_of(id) > 0)
				to_check.insert(group_of(id));
		}
		// [FP_SENSORS] A run's own cable of its circuit's kind, checked only
		// where it changed (a new run, its cable or circuit, its circuit's
		// kind): an older plan's data run in ML still edits
		for(int32_t id : to_check){
			const Entity &e = m_ents[id];
			auto old = journal.find(id);
			const bool was = old != journal.end() && old->second.first;
			if(e.type == "erun" && (!was ||
					old->second.second.ints.at("cable") != e.ints.at("cable") ||
					old->second.second.ints.at("circuit") != e.ints.at("circuit"))){
				ss_ err = run_cable_error(e);
				if(!err.empty())
					return rollback(err);
			}
			if(e.type != "circuit" || !was ||
					old->second.second.ints.at("kind") == e.ints.at("kind"))
				continue;
			m_check_work += m_ents.size();
			if(m_check_work > MAX_CHECK_WORK)
				return rollback(too_much);
			for(auto &pair : m_ents){
				ss_ err = pair.second.type == "erun" &&
						pair.second.ints.at("circuit") == id ? run_cable_error(pair.second) : "";
				if(!err.empty())
					return rollback(err);
			}
		}
		if(m_check_work > MAX_CHECK_WORK)
			return rollback(too_much);
		for(int32_t id : to_check){
			ss_ err = check_rules(m_ents[id]);
			if(m_check_work > MAX_CHECK_WORK)
				return rollback(too_much);
			if(!err.empty())
				return rollback(err);
		}
		// A box's role, outlet kind or unchecked changed: its runs' circuits
		// (a data circuit's junction box made an outlet); other edits leave
		// them be
		for(int32_t id : to_check){
			// (to_check holds objgroups the journal has not: find, not [])
			const Entity &e = m_ents[id];
			auto old = journal.find(id);
			if(e.type != "ebox" || old == journal.end() || !old->second.first ||
					(old->second.second.ints.at("role") == e.ints.at("role") &&
					old->second.second.ints.at("outlet") == e.ints.at("outlet") &&
					old->second.second.ints.at("unchecked") == e.ints.at("unchecked")))
				continue;
			m_check_work += m_ents.size();
			for(auto &pair : m_ents){
				const Entity &r = pair.second;
				ss_ err = r.type == "erun" && (r.ints.at("a") == id ||
						r.ints.at("b") == id) ? check_circuit(r.ints.at("circuit")) : "";
				if(m_check_work > MAX_CHECK_WORK)
					return rollback(too_much);
				if(!err.empty())
					return rollback(err);
			}
		}
		// [FP_STRUCT_WALLS] A wall's structure set (not one it had already)
		// is a wall type, a room's floor and ceiling type a slab type
		// ([FP_STRUCT_SLABS]); a wall or slab type made another kind is not
		// any wall's or room's. [FP_TRIMS] A trim reference is a trim, and a
		// trim made another kind none's
		struct KindRef { const char *type, *field; int32_t kind; };
		static const KindRef KIND_REFS[] = {{"wall", "structure", DK_WALLTYPE},
			{"room", "floor_type", DK_SLABTYPE}, {"room", "ceiling_type", DK_SLABTYPE},
			{"room", "skirt_trim", DK_TRIM}, {"room", "mould_trim", DK_TRIM},
			{"wall", "skirt_trim_left", DK_TRIM}, {"wall", "skirt_trim_right", DK_TRIM},
			{"wall", "mould_trim_left", DK_TRIM}, {"wall", "mould_trim_right", DK_TRIM},
			{"definition", "trim_prof", DK_TRIM},
			{"definition", "trim_out_prof", DK_TRIM}};
		for(int32_t id : to_check){
			const Entity &e = m_ents[id];
			auto old = journal.find(id);
			const bool was = old != journal.end() && old->second.first;
			for(const KindRef &k : KIND_REFS){
				auto it = e.ints.find(k.field);
				if(e.type != k.type || it == e.ints.end() ||
						it->second == 0 || (was &&
						old->second.second.ints.at(k.field) == it->second))
					continue;
				if(m_ents[it->second].ints.at("kind") != k.kind)
					return rollback(k.kind == DK_WALLTYPE ? "A wall's structure is a "
							"wall type (a definition of kind 10)" : k.kind == DK_SLABTYPE ?
							"A room's floor and ceiling types are slab types (a "
							"definition of kind 11)" : ss_(k.type)+"."+k.field+" is a "
							"trim (a definition of kind 12)");
			}
			if(e.type != "definition" || !was)
				continue;
			const int32_t was_kind = old->second.second.ints.at("kind");
			if(e.ints.at("kind") == was_kind || (was_kind != DK_WALLTYPE &&
					was_kind != DK_SLABTYPE && was_kind != DK_TRIM))
				continue;
			m_check_work += m_ents.size();
			if(m_check_work > MAX_CHECK_WORK)
				return rollback(too_much);
			for(auto &pair : m_ents){
				const Entity &r = pair.second;
				for(const KindRef &k : KIND_REFS)
					if(k.kind == DK_TRIM && was_kind == DK_TRIM &&
							r.type == k.type && r.ints.at(k.field) == id)
						return rollback(r.type+" "+itos(pair.first)+" has it as its "+
								k.field+": it stays a trim");
				if(r.type == "wall" && r.ints.at("structure") == id)
					return rollback("Wall "+itos(pair.first)+" has it as its "
							"structure: it stays a wall type");
				if(r.type == "room" && (r.ints.at("floor_type") == id ||
						r.ints.at("ceiling_type") == id))
					return rollback("Room "+itos(pair.first)+" has it as its "
							"floor or ceiling: it stays a slab type");
			}
		}
		forget_checks();
		if(only)
			for(const set_<int32_t> *s : {&changed, &deleted})
				for(int32_t id : *s)
					if(!only->count(id))
						return rollback("it would change entity "+itos(id)+
								", not of that edit's (someone's since, on what it "
								"made)");

		for(auto &pair : journal)
			m_dirty.insert(pair.first);
		if(journal_out)
			journal_out->swap(journal);
		return "";
	}

	// Sets the fields in `in` on entity id, with placeholders resolved and
	// every value checked against the schema. References are checked
	// after the whole batch, since they can point at what comes later.
	ss_ set_fields(int32_t id, const Entity &in,
			const std::function<int32_t(int32_t)> &resolve)
	{
		Entity &e = m_ents[id];
		const TypeSchema *s = find_schema(e.type);
		if(!in.type.empty() && in.type != e.type)
			return "Entity "+itos(id)+" is a "+e.type+", not a "+in.type;
		for(auto &pair : in.ints){
			const IntField *f = nullptr;
			for(const IntField &ff : s->ints)
				if(pair.first == ff.name)
					f = &ff;
			if(!f)
				return "A "+e.type+" has no field "+pair.first;
			int32_t v = pair.second;
			if(f->ref){
				v = resolve(v);
				if(v == 0 && f->optional){
					e.ints[f->name] = 0;
					continue;
				}
			}
			if(v < f->min || v > f->max)
				return e.type+"."+pair.first+" out of range";
			e.ints[f->name] = v;
		}
		for(auto &pair : in.strs){
			const StrField *f = nullptr;
			for(const StrField &ff : s->strs)
				if(pair.first == ff.name)
					f = &ff;
			if(!f)
				return "A "+e.type+" has no field "+pair.first;
			// simplified: the samples are one text, 4000 bytes or a
			// hundred-odd samples; a list of their own is the upgrade
			// ([FP_MULTI_BOARD] a board's notes: lines (\r\n and \r made
			// \n) and tabs, 2000 bytes)
			bool notes = ss_(f->name) == "notes";
			ss_ v = pair.second, t;
			if(notes){
				ss_ n;
				for(size_t i = 0; i < v.size(); i++){
					if(v[i] == '\r' && i + 1 < v.size() && v[i + 1] == '\n')
						continue;
					n += v[i] == '\r' ? '\n' : v[i];
				}
				v = n;
				if(v.size() > 2000)
					return "A board's notes are 2000 bytes at most";
			}
			t = v;
			if(notes)
				for(char &c : t)
					c = c == '\n' || c == '\t' ? ' ' : c;
			if(v.size() > (ss_(f->name) == "samples" ?
					4000 : notes ? 2000 : MAX_STRING) ||
					!valid_text(t))
				return e.type+"."+pair.first+" is not a valid text";
			e.strs[f->name] = v;
		}
		for(auto &pair : in.lists){
			const ListField *f = nullptr;
			for(const ListField &ff : s->lists)
				if(pair.first == ff.name)
					f = &ff;
			if(!f)
				return "A "+e.type+" has no field "+pair.first;
			if(pair.second.size() > MAX_LIST ||
					pair.second.size() < f->min_len)
				return e.type+"."+pair.first+" has a wrong length";
			sv_<int32_t> list;
			for(int32_t v : pair.second)
				list.push_back(f->ref ? resolve(v) : v);
			e.lists[f->name] = list;
		}
		return "";
	}

	// A drag as another user's client will draw it ([SECURITY_RUN_1]):
	// what the client previews is an entity already here and its plain
	// coordinates -- x, z, along -- so that is all a preview may be, in
	// the schema's range. It went to every peer in the plan unchecked, and
	// their editors merge it over the real entity.
	ss_ check_preview(const Entity &in)
	{
		auto it = m_ents.find(in.id);
		if(it == m_ents.end())
			return "No entity "+itos(in.id);
		const Entity &e = it->second;
		if(!in.type.empty() && in.type != e.type)
			return "Entity "+itos(in.id)+" is a "+e.type;
		if(!in.strs.empty() || !in.lists.empty())
			return "A preview moves things and changes nothing else";
		const TypeSchema *s = find_schema(e.type);
		for(auto &pair : in.ints){
			const IntField *f = nullptr;
			for(const IntField &ff : s->ints)
				if(pair.first == ff.name)
					f = &ff;
			if(!f || f->ref)
				return "A "+e.type+" previews no field "+pair.first;
			if(pair.second < f->min || pair.second > f->max)
				return e.type+"."+pair.first+" out of range";
		}
		return "";
	}

	ss_ check_refs(const Entity &e)
	{
		const TypeSchema *s = find_schema(e.type);
		auto is_a = [&](int32_t id, const char *type){
			auto it = m_ents.find(id);
			return it != m_ents.end() && it->second.type == type;
		};
		for(const IntField &f : s->ints){
			if(!f.ref)
				continue;
			int32_t v = e.ints.at(f.name);
			if(v == 0 && f.optional)
				continue;
			if(!is_a(v, f.ref))
				return e.type+"."+f.name+" is not a "+f.ref;
		}
		for(const ListField &f : s->lists){
			if(!f.ref){
				for(int32_t v : e.lists.at(f.name))
					if(v < -MAX_COORD || v > MAX_COORD)
						return e.type+"."+f.name+" out of range";
				continue;
			}
			set_<int32_t> seen;
			for(int32_t v : e.lists.at(f.name)){
				if(!is_a(v, f.ref))
					return e.type+"."+f.name+" holds something that is not a "+
							f.ref;
				if(!seen.insert(v).second)
					return e.type+"."+f.name+" holds an id twice";
			}
		}
		return "";
	}

	// What an entity whose references hold must also be
	ss_ check_rules(const Entity &e)
	{
		if(e.type == "wall" && e.ints.at("a") == e.ints.at("b"))
			return "A wall needs two different nodes";
		if(e.type == "definition"){
			ss_ err = check_walltype(e);
			if(!err.empty())
				return err;
		}
		if(e.type == "instance"){
			const Entity &def = m_ents[e.ints.at("def")];
			int32_t kind = def.ints.at("kind");
			if(kind == DK_WALLTYPE)
				return "A wall type is not placed: set it as a wall's structure";
			if(kind == DK_SLABTYPE)
				return "A slab type is not placed: set it as a room's floor or "
						"ceiling";
			if(kind == DK_TRIM)
				return "A trim is not placed: set it as a room's skirting or "
						"moulding or an opening's trim";
			bool hosted = kind == DK_OPENING || kind == DK_DOOR ||
					kind == DK_WINDOW;
			int32_t host = e.ints.at("host");
			// [FP_GROUND_LEVELS] Below the floor (the ground there) only
			// standing; one hung from the ceiling hangs down from it
			if(e.ints.at("align") == 1 && e.ints.at("offset") < 0)
				return "instance.offset out of range";
			if(hosted != (host != 0))
				return hosted ? "An opening needs a wall" :
						"Only openings, doors and windows go in a wall";
			// It fits the wall it is put in. Checked when the instance
			// changes, not when the wall does: a wall shortened under a
			// door is the user's to sort out, not a refused drag.
			if(host){
				const Entity &w = m_ents[host];
				const Entity &a = m_ents[w.ints.at("a")];
				const Entity &b = m_ents[w.ints.at("b")];
				double dx = b.ints.at("x") - a.ints.at("x");
				double dz = b.ints.at("z") - a.ints.at("z");
				double len = std::sqrt(dx * dx + dz * dz);
				double along = e.ints.at("along");
				double half = def.ints.at("w") / 2.0;
				if(along - half < 0 || along + half > len)
					return "It does not fit its wall";
			}
		}
		if(e.type == "definition" && (e.ints.at("kind") == DK_PROFILE ||
				e.ints.at("kind") == DK_TRIM)){
			ss_ err = check_profile(m_ents[e.id]);
			return err.empty() && e.ints.at("kind") == DK_TRIM ? check_unplaced(e) : err;
		}
		// [FP_LIGHTS_ELEC] Retired: a switch is a switch box now
		if(e.type == "definition" && e.ints.at("kind") == DK_SWITCH)
			return "There are no Switch objects any more: a light switch is "
					"a switch box (Electrical), controlling the boxes that link "
					"lamps (ceiling, wall lamp, device, equipment, power outlet)";
		if(e.type == "ebox")
			return check_ebox(e);
		// [FP_ROOF_PARTS] A roof part 100 mm a side at least
		if(e.type == "roof" && (std::abs(e.ints.at("x1") - e.ints.at("x0")) < 100 ||
				std::abs(e.ints.at("z1") - e.ints.at("z0")) < 100))
			return "A roof part is 100 mm a side at least";
		// [FP_IMAGE_MATERIAL] An entry's picture is none or one "fp:image"
		// names (kept by any type, for a switch back), and a plan has
		// MAX_IMAGE_MATERIALS image entries at most
		// [FP_FURNITURE_GLB] A definition's model is none or one "fp:model"
		// names
		if(e.type == "definition" && !e.strs.at("model").empty() &&
				!model_file_name(e.strs.at("model")))
			return "Not a model a furniture piece can have";
		// [FP_FURNITURE_GLB] one the plan has (an upload stored it, or the
		// import that makes the plan carries it), and the plan's models
		// MAX_PLAN_TRIS triangles together at most
		if(e.type == "definition" && !e.strs.at("model").empty() &&
				!m_model_tris.count(e.strs.at("model")) &&
				std::find(m_images.begin(), m_images.end(), e.strs.at("model")) ==
				m_images.end())
			return "The model "+e.strs.at("model")+" is not in this plan "
					"(upload it first)";
		if(e.type == "definition" && !e.strs.at("model").empty()){
			m_check_work += m_ents.size();
			const uint64_t n = plan_model_tris();
			if(n > MAX_PLAN_TRIS)
				return "The plan's furniture models would have "+itos((int)n)+
						" triangles; "+itos((int)MAX_PLAN_TRIS)+" at most";
		}
		if(e.type == "palette" && !e.strs.at("image").empty() &&
				!material_image_name(e.strs.at("image")))
			return "Not a picture an image material can have";
		if(e.type == "palette" && e.ints.at("kind") == MK_IMAGE){
			m_check_work += m_ents.size();
			size_t n = 0;
			for(auto &pair : m_ents)
				n += pair.second.type == "palette" &&
						pair.second.ints.at("kind") == MK_IMAGE;
			if(n > MAX_IMAGE_MATERIALS)
				return "A plan has at most "+itos((int)MAX_IMAGE_MATERIALS)+
						" image materials";
		}
		// Checked when the group changes and when one of its objects does
		if(e.type == "objgroup"){
			const sv_<int32_t> &mem = e.lists.at("members");
			if(mem.size() < 2)
				return "A group needs two objects or more";
			m_check_work += mem.size();
			for(int32_t id : mem){
				const Entity &i = m_ents[id];
				if(i.ints.at("host") != 0)
					return "A door, window or opening is not grouped";
				if(i.ints.at("layout") != m_ents[mem[0]].ints.at("layout"))
					return "A group's objects are on one floor: move the "
							"whole group, or ungroup it first";
				if(group_of(id) != e.id)
					return "An object is in one group at most";
			}
		}
		if(e.type == "circuit"){
			const Entity &board = m_ents[e.ints.at("board")];
			if(board.ints.at("role") != EB_BOARD)
				return "A circuit's board must be a board";
			// ([FP_SENSORS] a sensor circuit's a signal cable, 4 to 13)
			const int32_t kind = e.ints.at("kind"), sec = e.ints.at("section");
			if(kind == 0 ? sec > 3 : kind == 1 ? sec != 4 : sec < 4)
				return "A power circuit is 1.5 to 6.0 mm2, a data circuit "
						"CAT5E, a sensor circuit a signal cable";
			// ([FP_MULTI_BOARD] moved onto a board it feeds, or one feeding it)
			for(auto &pair : m_ents){
				const Entity &o = pair.second;
				if(o.type == "ebox" && o.ints.at("role") == EB_BOARD &&
						!o.lists.at("supply").empty() &&
						o.lists.at("supply")[0] == e.id && supply_cycle(o.id))
					return "A board's supply would feed itself";
			}
			return check_circuit(e.id);
		}
		if(e.type == "erun"){
			if(e.ints.at("a") == e.ints.at("b"))
				return "A run needs two different boxes";
			if(e.lists.at("pts").size() % 2)
				return "A run's points are x, z pairs";
			ss_ err = check_route(e);
			if(!err.empty())
				return err;
			return check_circuit(e.ints.at("circuit"));
		}
		return "";
	}

	// [FP_STRUCT_WALLS] A wall type's layers each LAYER_INTS in range, its
	// thickness within a wall's, its studs within its core, a brick
	// cavity within it, none of it placed; a slab type's ([FP_STRUCT_SLABS])
	// layers so, all side 0, one heated at most
	ss_ check_walltype(const Entity &e)
	{
		const bool slab = e.ints.at("kind") == DK_SLABTYPE;
		const bool wt = e.ints.at("kind") == DK_WALLTYPE || slab;
		const sv_<int32_t> &l = e.lists.at("layers");
		if(!wt && !l.empty())
			return "Only a wall or slab type has layers";
		if(l.size() % LAYER_INTS || l.size() > LAYER_INTS * MAX_LAYERS)
			return "A wall type's layers are side, kind, thickness (um), "
					"insulation, c/c and stud H each, "+itos((int)MAX_LAYERS)+
					" at most";
		int64_t um = 0;
		int heated = 0;
		for(size_t i = 0; i < l.size(); i += LAYER_INTS){
			const int32_t k = l[i + 1];
			const bool framed = k == 0 || k == 5;
			const bool sheet = k == 1 || k == 2 || k == 7 || k == 16;
			if(l[i] < 0 || l[i] > (slab ? 0 : 1) || k < 0 || k > 17 ||
					l[i + 2] < 1 || l[i + 2] > 1000000 || l[i + 3] < 0 ||
					l[i + 3] > (framed ? 7 : 0) ||
					(framed ? l[i + 4] < 100 || l[i + 4] > 2000 ||
					l[i + 5] < 10 || l[i + 5] > 500 :
					l[i + 4] < 0 || l[i + 4] > (sheet ? 10000000 : 0) ||
					l[i + 5] < 0 || l[i + 5] > (slab ? 2 : 0)))
				return "A layer: side 0 or 1 (a slab type's 0), kind 0-17, "
						"thickness 1-1000000 um; a framed one's (0, 5) fill 0-7, "
						"c/c 100-2000 and width 10-500 mm; the others 0, a "
						"sheet's (1, 2, 7, 16) sd 0-10000000 mm or 0, a slab "
						"type's heating 0-2 or 0";
			heated += !framed && l[i + 5] != 0;
			um += l[i + 2];
		}
		if(!wt)
			return "";
		if(heated > 1)
			return "A slab type has one heating layer at most";
		if((slab ? 0 : (int64_t)e.ints.at("core_w") * 1000) + um > 2000000)
			return "A wall or slab type is 2000 mm thick at most";
		if(slab)
			return check_unplaced(e);
		if(e.ints.at("core") <= 1 && e.ints.at("stud_w") > e.ints.at("core_w"))
			return "A wall type's studs are no deeper than its core";
		if(e.ints.at("core") == 2 && e.ints.at("core_cavity") >= e.ints.at("core_w"))
			return "A brick wall type's cavity is narrower than its core";
		return check_unplaced(e);
	}
	ss_ check_unplaced(const Entity &e)
	{
		m_check_work += m_ents.size();
		for(auto &pair : m_ents)
			if(pair.second.type == "instance" && pair.second.ints.at("def") == e.id)
				return "It is placed: a placed definition is not a wall type, a "
						"slab type or a trim";
		return "";
	}

	// [FP_STRUCT_WALLS] A wall's thickness: its structure's when it has
	// one, else its own (client geom.wall_thickness)
	double wall_thickness(const Entity &w)
	{
		auto it = m_ents.find(w.ints.at("structure"));
		if(it == m_ents.end() || it->second.ints.at("kind") != DK_WALLTYPE)
			return w.ints.at("thickness");
		double t = it->second.ints.at("core_w");
		const sv_<int32_t> &l = it->second.lists.at("layers");
		for(size_t i = 2; i < l.size(); i += LAYER_INTS)
			t += l[i] / 1000.0;
		return t;
	}

	// The instance id's objgroup: 0 none, -1 two or more. Past
	// MAX_CHECK_WORK the map is left part made, for apply() to refuse.
	int32_t group_of(int32_t id)
	{
		if(!m_groups_made){
			m_groups_made = true;
			for(auto &pair : m_ents){
				if(++m_check_work > MAX_CHECK_WORK)
					break;
				if(pair.second.type != "objgroup")
					continue;
				for(int32_t m : pair.second.lists.at("members")){
					auto it = m_groups.find(m);
					if(it == m_groups.end())
						m_groups[m] = pair.first;
					else
						it->second = -1;
					if(++m_check_work > MAX_CHECK_WORK)
						break;
				}
			}
		}
		auto it = m_groups.find(id);
		return it == m_groups.end() ? 0 : it->second;
	}

	// [FP_PROFILE] A profile's outline is a simple polygon of 3 to
	// MAX_PROFILE_POINTS points within the definition's size bounds; its
	// w and h are set to its extent
	ss_ check_profile(Entity &e)
	{
		const sv_<int32_t> &v = e.lists.at("pts");
		size_t n = v.size() / 2;
		if(v.size() % 2 || n < 3 || n > MAX_PROFILE_POINTS)
			return "A profile's outline is 3 to "+itos(MAX_PROFILE_POINTS)+
					" points, x, y pairs";
		auto X = [&](size_t i){ return (int64_t)v[i % n * 2]; };
		auto Y = [&](size_t i){ return (int64_t)v[i % n * 2 + 1]; };
		int64_t x0 = X(0), y0 = Y(0), x1 = x0, y1 = y0, area = 0;
		for(size_t i = 0; i < n; i++){
			area += X(i) * Y(i + 1) - X(i + 1) * Y(i);
			x0 = std::min(x0, X(i));
			x1 = std::max(x1, X(i));
			y0 = std::min(y0, Y(i));
			y1 = std::max(y1, Y(i));
		}
		if(x0 < -100000 || x1 > 100000 || y0 < -20000 || y1 > 20000 ||
				x1 - x0 > 100000 || y1 - y0 > 20000)
			return "A profile is at most 100 m wide and 20 m high";
		// [FP_TRIMS] A trim a few cm (tool_profile.lua keeps the pointer in)
		if(e.ints.at("kind") == DK_TRIM && (x0 < -1000 || x1 > 1000 ||
				y0 < -1000 || y1 > 1000 || x1 - x0 > 1000 || y1 - y0 > 1000))
			return "A trim's outline is at most 1000 mm in x and in y, "
					"within 1000 mm of 0, 0";
		if(area == 0)
			return "A profile's outline has no area";
		// The edges' pairs below
		m_check_work += n * n / 2;
		// Which side of a->b p is: 1 left, -1 right, 0 on its line
		auto side = [&](size_t a, size_t b, size_t p){
			int64_t c = (X(b) - X(a)) * (Y(p) - Y(a)) -
					(Y(b) - Y(a)) * (X(p) - X(a));
			return (c > 0) - (c < 0);
		};
		// p on the segment a-b, given it is on its line
		auto within = [&](size_t a, size_t b, size_t p){
			return std::min(X(a), X(b)) <= X(p) && X(p) <= std::max(X(a), X(b)) &&
					std::min(Y(a), Y(b)) <= Y(p) && Y(p) <= std::max(Y(a), Y(b));
		};
		for(size_t i = 0; i < n; i++){
			// A point given twice, or an edge folding back over the last
			int64_t ux = X(i + 1) - X(i), uy = Y(i + 1) - Y(i);
			int64_t wx = X(i + 2) - X(i + 1), wy = Y(i + 2) - Y(i + 1);
			if((ux == 0 && uy == 0) || (side(i, i + 1, i + 2) == 0 &&
					ux * wx + uy * wy < 0))
				return "A profile's outline may not cross itself";
			// No two edges but neighbours meet
			for(size_t k = i + 2; k < n; k++){
				if((k + 1) % n == i)
					continue;
				int s1 = side(i, i + 1, k), s2 = side(i, i + 1, k + 1);
				int s3 = side(k, k + 1, i), s4 = side(k, k + 1, i + 1);
				if((s1 * s2 < 0 && s3 * s4 < 0) ||
						(s1 == 0 && within(i, i + 1, k)) ||
						(s2 == 0 && within(i, i + 1, k + 1)) ||
						(s3 == 0 && within(k, k + 1, i)) ||
						(s4 == 0 && within(k, k + 1, i + 1)))
					return "A profile's outline may not cross itself";
			}
		}
		e.ints["w"] = (int32_t)(x1 - x0);
		e.ints["h"] = (int32_t)(y1 - y0);
		return "";
	}

	// [FP_ELECTRICAL] A wall's a end, its direction and its length
	bool wall_line(int32_t id, double &ax, double &az, double &ux, double &uz,
			double &len)
	{
		const Entity &w = m_ents[id];
		const Entity &a = m_ents[w.ints.at("a")];
		const Entity &b = m_ents[w.ints.at("b")];
		ax = a.ints.at("x");
		az = a.ints.at("z");
		double dx = b.ints.at("x") - ax, dz = b.ints.at("z") - az;
		len = std::sqrt(dx * dx + dz * dz);
		if(len <= 0)
			return false;
		ux = dx / len;
		uz = dz / len;
		return true;
	}

	// Where a box is in its layout's plan: on its wall's line, or its own
	void box_xz(const Entity &e, double &x, double &z)
	{
		x = e.ints.at("x");
		z = e.ints.at("z");
		double ax, az, ux, uz, len;
		if(e.ints.at("wall") && wall_line(e.ints.at("wall"), ax, az, ux, uz, len)){
			x = ax + ux * e.ints.at("along");
			z = az + uz * e.ints.at("along");
		}
	}

	// Whether the floor's or the ceiling's cavity (field "cavity_floor" or
	// "cavity_ceiling") is installable at x, z in a layout: the smallest
	// room there says, else the layout
	bool cavity_at(int32_t layout, double x, double z, const char *field)
	{
		if(!m_shapes_made){
			m_shapes_made = true;
			for(auto &pair : m_ents){
				const Entity &r = pair.second;
				m_check_work++;
				if(r.type != "room")
					continue;
				const sv_<int32_t> &ns = r.lists.at("nodes");
				RoomShape s{&r, 0, 0, 1e18, 1e18, -1e18, -1e18, {}};
				for(int32_t n : ns){
					auto it = m_ents.find(n);
					if(it == m_ents.end() || (!s.pts.empty() &&
							it->second.ints.at("layout") != s.layout))
						break;
					s.layout = it->second.ints.at("layout");
					s.pts.push_back({(double)it->second.ints.at("x"),
							(double)it->second.ints.at("z")});
				}
				m_check_work += ns.size();
				if(s.pts.size() != ns.size() || s.pts.size() < 3)
					continue;
				for(size_t i = 0, j = s.pts.size() - 1; i < s.pts.size(); j = i++){
					const auto &a = s.pts[i], &b = s.pts[j];
					s.area += a.first * b.second - b.first * a.second;
					s.x0 = std::min(s.x0, a.first);
					s.z0 = std::min(s.z0, a.second);
					s.x1 = std::max(s.x1, a.first);
					s.z1 = std::max(s.z1, a.second);
				}
				s.area = std::fabs(s.area);
				m_shapes.push_back(std::move(s));
			}
		}
		const Entity *best = nullptr;
		double best_area = 0;
		for(const RoomShape &s : m_shapes){
			if(s.layout != layout || x < s.x0 || x > s.x1 || z < s.z0 ||
					z > s.z1 || m_check_work > MAX_CHECK_WORK)
				continue;
			m_check_work += s.pts.size();
			bool inside = false;
			for(size_t i = 0, j = s.pts.size() - 1; i < s.pts.size(); j = i++){
				const auto &a = s.pts[i], &b = s.pts[j];
				if((a.second > z) != (b.second > z) && x < (b.first - a.first) *
						(z - a.second) / (b.second - a.second) + a.first)
					inside = !inside;
			}
			if(inside && (!best || s.area < best_area)){
				best = s.room;
				best_area = s.area;
			}
		}
		int32_t own = best ? best->ints.at(field) : 0;
		if(own)
			return own == 1;
		auto l = m_ents.find(layout);
		return l != m_ents.end() && l->second.ints.at(field) == 1;
	}

	// Checked when the box changes, not when its wall or a cavity flag
	// does, as an opening's fit: a wall's cavity turned off under a flush
	// box is the user's to sort out
	// [FP_MULTI_BOARD] A board's building, its layout's group (the facade's)
	ss_ building_of(const Entity &b)
	{
		auto it = m_ents.find(b.ints.at("layout"));
		return it == m_ents.end() ? "" : it->second.strs.at("group");
	}
	// [FP_SENSORS] A run's own cable as its circuit's kind has them (0 the
	// circuit's): a power run's ML, MMJ, MCMK or CAT5E (1-4), a data run's
	// CAT5E, a sensor run's signal cables (4-13)
	ss_ run_cable_error(const Entity &r)
	{
		const Entity &c = m_ents[r.ints.at("circuit")];
		const int32_t kind = c.ints.at("kind"), cable = r.ints.at("cable");
		if(cable == 0 || (kind == 0 ? cable <= 4 : kind == 1 ? cable == 4 : cable >= 4))
			return "";
		return "Run "+itos(r.id)+" of circuit "+itos(c.ints.at("number"))+
				": a run's own cable is its circuit's kind's: a power run's 1-4, "
				"a data run's CAT5E, a sensor run's a signal cable (4-13)";
	}
	// Whether a board's supply chain (its circuit's board's, ...) comes
	// back to it
	bool supply_cycle(int32_t board)
	{
		set_<int32_t> seen;
		for(int32_t b = board;;){
			auto e = m_ents.find(b);
			if(e == m_ents.end() || e->second.type != "ebox")
				return false;
			const sv_<int32_t> &s = e->second.lists.at("supply");
			auto c = s.empty() ? m_ents.end() : m_ents.find(s[0]);
			if(c == m_ents.end())
				return false;
			b = c->second.ints.at("board");
			if(b == board)
				return true;
			if(!seen.insert(b).second)
				return false;
		}
	}
	ss_ check_ebox(const Entity &e)
	{
		// [FP_MULTI_BOARD]
		const sv_<int32_t> &supply = e.lists.at("supply");
		// ([FP_CABINET_MAINS] a cabinet's, its mains: not a power circuit,
		// or none reaching it, the derivation's warning, as a circuit's kind
		// may change after)
		const bool cab = e.ints.at("role") == EB_CABINET;
		if(supply.size() > (e.ints.at("role") == EB_BOARD || cab ? 1u : 0u))
			return "A board's or a cabinet's supply is one circuit at most, another "
					"box's none";
		if(!supply.empty() && !cab && supply_cycle(e.id))
			return "A board's supply would feed itself";
		if(e.ints.at("role") == EB_BOARD){
			ss_ g = building_of(e);
			for(auto &pair : m_ents){
				const Entity &o = pair.second;
				if(o.type == "ebox" && o.id != e.id && o.ints.at("role") == EB_BOARD &&
						o.ints.at("number") == e.ints.at("number") &&
						building_of(o) == g)
					return "Board "+itos(e.ints.at("number"))+
							" is in this building already";
			}
		}
		int32_t wall = e.ints.at("wall");
		if(wall){
			const Entity &a = m_ents[m_ents[wall].ints.at("a")];
			if(a.ints.at("layout") != e.ints.at("layout"))
				return "A box is on a wall of its own layout";
			double ax, az, ux, uz, len;
			if(!wall_line(wall, ax, az, ux, uz, len) ||
					e.ints.at("along") < 0 || e.ints.at("along") > len)
				return "The box is not on its wall";
		}
		if(wall && e.ints.at("place") != 0)
			return "A box in the attic or the crawl space is off the walls";
		// (an existing one is where it is, cavity or not)
		if(e.ints.at("surface") == 0 && e.ints.at("exist") == 0 &&
				e.ints.at("unchecked") == 0){
			if(wall && m_ents[wall].ints.at("cavity") != 1)
				return "A flush box needs an installable cavity, and wall "+
						itos(wall)+" has none: make it a surface box";
			double x, z;
			box_xz(e, x, z);
			if(!wall && e.ints.at("place") == 0 &&
					!cavity_at(e.ints.at("layout"), x, z, "cavity_ceiling"))
				return "A flush box needs an installable cavity, and the "
						"ceiling here has none: make it a surface box";
		}
		// A controller's outputs, as electrical.lua's CONTROLLERS has them
		const int32_t role = e.ints.at("role");
		// [FP_LAMP_BOXES] A load's box, as electrical.lua's is_load
		if(!e.lists.at("lamps").empty() && role != EB_CEILING &&
				role != EB_WALL_LAMP && role != EB_DEVICE && role != EB_EQUIPMENT &&
				!(role == EB_OUTLET && e.ints.at("outlet") != 1))
			return "Only a ceiling or wall lamp box, a device box, an "
					"equipment connection or a power outlet links lamps";
		// [FP_SYMBOLS_LAMPS_3PH] A 3-phase outlet one socket (a box of one)
		if(role == EB_OUTLET && e.ints.at("outlet") == 2 && e.ints.at("count") != 1)
			return "A 3-phase outlet box has one socket";
		// [FP_CABINET_MAINS]
		if(role != EB_CABINET && e.ints.at("mains") != 0)
			return "Only an automation cabinet is mains powered";
		const int32_t outputs = role == EB_SWITCH || role == EB_CABINET ?
				e.ints.at("gangs") : role == EB_THERMOSTAT ? 1 : 0;
		if(role == EB_SWITCH && outputs > 2)
			return "A switch box has one or two gangs";
		for(const char *f : {"mode", "order"}){
			const sv_<int32_t> &l = e.lists.at(f);
			bool bad = l.size() > (size_t)EB_OUTPUTS;
			for(int32_t v : l)
				bad = bad || v < 0 || v > (ss_(f) == "mode" ? 3 : 999);
			if(bad)
				return "A box's "+ss_(f)+" is a small number an output";
		}
		// [FP_EL_SIGNAL_NAMES] One name an output at most, each of up to 8
		// characters and none of the notation's commas and parentheses, the
		// legend's "*" (automatic) or spaces (a wire marker has none)
		{
			const ss_ &sig = e.strs.at("signals");
			int32_t n = sig.empty() ? 0 : 1, len = 0;
			for(unsigned char c : sig){
				if(c == ','){
					n++, len = 0;
					continue;
				}
				// (a UTF-8 character's continuation bytes not counted)
				len += (c & 0xc0) != 0x80;
				if(c == '(' || c == ')' || c == '*' || c <= ' ' || len > 8)
					return "A signal name is up to 8 characters, no parentheses, "
							"\"*\" or spaces";
			}
			if(n > outputs)
				return "A box has one signal name an output at most";
		}
		// [FP_EQUIP_CODE] Its code up to 2 characters: valid UTF-8 (no
		// overlong form, surrogate or past U+10FFFF), its code points counted
		{
			static const uint32_t MIN_CP[] = {0, 0x80, 0x800, 0x10000};
			const ss_ &c = e.strs.at("code");
			int32_t n = 0;
			bool bad = false;
			for(size_t i = 0; i < c.size() && !bad; n++){
				unsigned char b = c[i];
				int k = b < 0x80 ? 0 : (b & 0xe0) == 0xc0 ? 1 : (b & 0xf0) == 0xe0 ? 2 :
						(b & 0xf8) == 0xf0 ? 3 : -1;
				bad = k < 0 || i + k >= c.size();
				uint32_t cp = bad ? 0 : b & (k ? 0x3f >> k : 0x7f);
				for(int j = 1; !bad && j <= k; j++){
					unsigned char x = c[i + j];
					bad = (x & 0xc0) != 0x80;
					cp = cp << 6 | (x & 0x3f);
				}
				bad = bad || cp < MIN_CP[k] || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff);
				i += k + 1;
			}
			if(bad || n > 2)
				return "A box's code is up to 2 characters of UTF-8 text";
		}
		for(int32_t g = 1; g <= EB_OUTPUTS; g++){
			const sv_<int32_t> &l = e.lists.at(EB_CONTROLS[g - 1]);
			if(l.empty())
				continue;
			if(g > outputs)
				return "Only a switch, a thermostat or a cabinet's contactor "
						"controls loads, one list an output";
			for(int32_t id : l){
				int32_t r = m_ents[id].ints.at("role");
				if(r != EB_OUTLET && r != EB_DEVICE && r != EB_CEILING &&
						r != EB_WALL_LAMP && r != EB_EQUIPMENT)
					return "An output controls loads: outlets, devices, lamp "
							"and equipment boxes";
			}
		}
		// Moved, its runs' routes as a run's own edit checks them
		m_check_work += m_ents.size();
		for(auto &pair : m_ents){
			const Entity &r = pair.second;
			if(r.type == "erun" && (r.ints.at("a") == e.id ||
					r.ints.at("b") == e.id)){
				ss_ err = check_route(r);
				if(!err.empty())
					return err;
			}
		}
		return "";
	}

	// A run's route goes where there is an installable cavity: a wall's
	// at the boxes on walls and along every wall it passes; the floor's or
	// the ceiling's at every point and the middle of each segment. An
	// existing conduit goes where it is.
	ss_ check_route(const Entity &e)
	{
		const int32_t route = e.ints.at("route");
		if(route > 2 || e.ints.at("exist_conduit") == 1 ||
				e.ints.at("unchecked") == 1)
			return "";
		const Entity &a = m_ents[e.ints.at("a")];
		const Entity &b = m_ents[e.ints.at("b")];
		const int32_t layout = a.ints.at("layout");
		// Its path in a's plan: a, its points, and b on the same floor
		sv_<std::pair<double, double>> pts;
		double x, z;
		box_xz(a, x, z);
		pts.push_back({x, z});
		const sv_<int32_t> &p = e.lists.at("pts");
		for(size_t i = 0; i + 1 < p.size(); i += 2)
			pts.push_back({(double)p[i], (double)p[i + 1]});
		box_xz(b, x, z);
		const bool riser = b.ints.at("layout") != layout;
		if(!riser)
			pts.push_back({x, z});
		if(route == 0){
			const ss_ none = " has no installable cavity for the run: route it "
					"on the surface";
			for(const Entity *box : {&a, &b}){
				int32_t w = box->ints.at("wall");
				if(w && m_ents[w].ints.at("cavity") != 1)
					return "Wall "+itos(w)+none;
			}
			// A wall it runs along: 300 mm or more of a segment within the
			// wall's thickness of its line, at under 30 degrees to it
			// simplified: the thickness either side, whatever its justify
			m_check_work += m_ents.size();
			for(auto &pair : m_ents){
				const Entity &w = pair.second;
				double ax, az, ux, uz, len;
				if(m_check_work > MAX_CHECK_WORK)
					return "";
				if(w.type != "wall" || w.ints.at("cavity") == 1 ||
						m_ents[w.ints.at("a")].ints.at("layout") != layout ||
						!wall_line(w.id, ax, az, ux, uz, len))
					continue;
				m_check_work += pts.size();
				const double band = wall_thickness(w);
				for(size_t i = 0; i + 1 < pts.size(); i++){
					// The segment in the wall's frame: t along, s across
					const double px = pts[i].first - ax, pz = pts[i].second - az;
					const double qx = pts[i + 1].first - pts[i].first;
					const double qz = pts[i + 1].second - pts[i].second;
					const double t0 = px * ux + pz * uz, s0 = pz * ux - px * uz;
					const double dt = qx * ux + qz * uz, ds = qz * ux - qx * uz;
					const double l = std::sqrt(dt * dt + ds * ds);
					if(l < 300 || std::fabs(ds) > l * 0.5)
						continue;
					// The part of it inside the wall's band
					double lo = 0, hi = 1;
					auto clip = [&](double p0, double d, double mn, double mx){
						if(d == 0){
							if(p0 < mn || p0 > mx)
								hi = -1;
							return;
						}
						double u0 = (mn - p0) / d, u1 = (mx - p0) / d;
						lo = std::max(lo, std::min(u0, u1));
						hi = std::min(hi, std::max(u0, u1));
					};
					clip(t0, dt, 0, len);
					clip(s0, ds, -band, band);
					if((hi - lo) * l >= 300)
						return "Wall "+itos(w.id)+none;
				}
			}
			return "";
		}
		const char *field = route == 1 ? "cavity_floor" : "cavity_ceiling";
		const char *what = route == 1 ? "floor" : "ceiling";
		if(riser && !cavity_at(b.ints.at("layout"), x, z, field))
			return ss_("The ")+what+" has no installable cavity at the run's "
					"end: route it on the surface";
		for(size_t i = 0; i < pts.size(); i++){
			double mx = pts[i].first, mz = pts[i].second;
			bool ok = cavity_at(layout, mx, mz, field);
			if(ok && i + 1 < pts.size())
				ok = cavity_at(layout, (mx + pts[i + 1].first) / 2,
						(mz + pts[i + 1].second) / 2, field);
			if(!ok)
				return ss_("The ")+what+" has no installable cavity along the "
						"run: route it on the surface";
		}
		return "";
	}

	// A circuit's runs: a power circuit's a tree (no loop) from its own
	// board, which no other board's run reaches. A data circuit's one cable
	// ([FP_DATA_THROUGH]): its runs a chain from an RJ45 outlet to another
	// through junction boxes. Drawn a run at a time, a chain may stand
	// open (an end at a junction box, or in pieces), which the client
	// warns of; refused is what no later run can make right.
	// [FP_SENSORS] A sensor box an RJ45 end of a data circuit too
	// ([FP_DATA_THROUGH_SENSOR] or passed through as a junction box). A
	// sensor circuit's a tree as power's (a bus daisy-chained and branched
	// from an automation cabinet, or its board), through the boxes a
	// sensor line goes in: junction, sensor and data boxes, its board, a
	// cabinet or a thermostat (a floor sensor's).
	ss_ check_circuit(int32_t id)
	{
		auto done = m_circuits_checked.find(id);
		if(done != m_circuits_checked.end())
			return done->second;
		if(!m_circuit_runs_made){
			m_circuit_runs_made = true;
			m_check_work += m_ents.size();
			for(auto &pair : m_ents)
				if(pair.second.type == "erun")
					m_circuit_runs[pair.second.ints.at("circuit")].push_back(
							&pair.second);
		}
		return m_circuits_checked[id] = circuit_error(m_ents[id],
				m_circuit_runs[id]);
	}
	ss_ circuit_error(const Entity &c, const sv_<const Entity*> &runs)
	{
		bool data = c.ints.at("kind") == 1;
		std::map<int32_t, int32_t> up, runs_at;
		std::function<int32_t(int32_t)> root = [&](int32_t v){
			auto it = up.find(v);
			if(it == up.end() || it->second == v)
				return v;
			return it->second = root(it->second);
		};
		// ([FP_EL_UNCHECKED] an unchecked run as if it were not there, an
		// unchecked box out of the rules about the boxes)
		for(const Entity *r : runs){
			if(r->ints.at("unchecked") == 1)
				continue;
			for(const char *end : {"a", "b"}){
				const Entity &x = m_ents[r->ints.at(end)];
				if(x.ints.at("role") == EB_BOARD && x.id != c.ints.at("board") &&
						x.ints.at("unchecked") == 0)
					return "A run of a circuit goes to its own board only";
			}
			runs_at[r->ints.at("a")]++;
			runs_at[r->ints.at("b")]++;
			int32_t a = root(r->ints.at("a")), b = root(r->ints.at("b"));
			if(a == b)
				return data ? "A data circuit is one cable: no loops" :
						"The runs of circuit "+itos(c.ints.at("number"))+
						" would make a loop: a circuit's runs are a tree";
			up[a] = b;
		}
		if(c.ints.at("kind") == 2){
			for(auto &pair : runs_at){
				const Entity &x = m_ents[pair.first];
				const int32_t r = x.ints.at("role");
				if(x.ints.at("unchecked") == 0 && r != EB_JUNCTION && r != EB_SENSOR &&
						r != EB_BOARD && r != EB_CABINET && r != EB_THERMOSTAT &&
						!(r == EB_OUTLET && x.ints.at("outlet") == 1))
					return "A sensor circuit goes through junction, sensor and data "
							"boxes, a board, a cabinet or a thermostat";
			}
			return "";
		}
		if(!data)
			return "";
		int rj45 = 0;
		for(auto &pair : runs_at){
			const Entity &x = m_ents[pair.first];
			if(x.ints.at("unchecked") == 1)
				continue;
			// ([FP_SENSORS] a sensor box's RJ45 an end too;
			// [FP_DATA_THROUGH_SENSOR] passed through, a junction)
			bool sensor = x.ints.at("role") == EB_SENSOR,
					junction = x.ints.at("role") == EB_JUNCTION ||
					(sensor && pair.second == 2),
					rj = (x.ints.at("role") == EB_OUTLET && x.ints.at("outlet") == 1) ||
					(sensor && pair.second == 1);
			if(pair.second > 2)
				return "A data circuit is one cable: no branches";
			if(pair.second == 2 && !junction)
				return "A data circuit passes only through junction and sensor boxes";
			if(!junction && !rj)
				return "A data circuit's ends are RJ45 outlets";
			rj45 += rj;
		}
		return rj45 > 2 ? "A data circuit is one cable: two RJ45 ends at most" : "";
	}
};
// vim: set noet ts=4 sw=4:
