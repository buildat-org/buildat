// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's play: grants, teams and refusals; regions, voxel writes and
// timers; zones; join, on_tick, its meter and rounds; bodies, their
// movements and controls; music and voice; input and poses; solids,
// snapshots and tracks.
// Included by kit_play.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// ---- Grants (api.h's can_dig, can_place)

	// Whether an instance in the peer's scene grants them key ("dig" or
	// "place") at the cell: its type's `grants` box holds the cell and its
	// state's key is true
	bool Module::granted(size_t peer, const char *key, int x, int y, int z)
	{
		auto pi = m_peers.find(peer);
		// Stopped, the world is the start: only a builder changes it
		if(!m_hosted || pi == m_peers.end() || !m_session.running)
			return false;
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos)
				continue;
			for(const Instance &in : e.comps){
				const Type &t = m_types[in.type];
				if(t.grants.empty() || !in.disabled.empty() ||
						!in.state.get(key).is_true())
					continue;
				ss_ scene;
				scene_of(e, &scene);
				if(scene != pi->second.scene)
					continue;
				int n[3];
				extent(in.params.get(t.grants), n);
				const pv::Vector3DInt32 o = voxel_p(e);
				if(x >= o.getX() && x < o.getX() + n[0] && y >= o.getY() &&
						y < o.getY() + n[1] && z >= o.getZ() &&
						z < o.getZ() + n[2])
					return true;
			}
		}
		return false;
	}

	uint64_t Module::region_of_u(size_t peer, int x, int y, int z)
	{
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end())
			return 0;
		const Entity *re = nullptr;
		return region_at(pi->second.scene, x, y, z, &re) ? re->id : 0;
	}

	// The region deciding a cell of a scene: the smallest enabled one
	// holding it (nullptr: none), and the entity it is on
	const Instance *Module::region_at(const ss_ &scene, int x, int y, int z,
			const Entity **on)
	{
		const Instance *best = nullptr;
		int64_t best_v = 0;
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos)
				continue;
			for(const Instance &in : e.comps){
				const Type &t = m_types[in.type];
				if(t.region.empty() || !in.disabled.empty() ||
						in.state.get("enabled").is_false())
					continue;
				int n[3];
				region_extent(in, t, n);
				// simplified: a turned region decides by the cell's middle, so
				// its edge has steps of a cell for a player too (the zones use
				// their place); allows() taking the point is the upgrade
				double o[3];
				Turn q;
				box_frame(e, o, q);
				const double cell[3] = {(double)x, (double)y, (double)z};
				if(!box_holds(o, q, n, cell))
					continue;
				ss_ sc;
				scene_of(e, &sc);
				if(sc != scene)
					continue;
				const int64_t v = (int64_t)n[0] * n[1] * n[2];
				if(!best || v < best_v){
					best = &in;
					best_v = v;
					*on = &e;
				}
			}
		}
		return best;
	}

	// Whether the peer is among a region's owners: "nobody", "builders"
	// (edit rights), "team" (the members of the team the region `re` is
	// under, [KIT_MINIGAMES_1]), or names (a list, or a text of them)
	bool Module::owns(size_t peer, const json::Value &owners,
			const Entity *re)
	{
		const Peer &p = m_peers[peer];
		if(owners.is_string()){
			const ss_ o = owners.as_string();
			if(o == "nobody" || o.empty())
				return false;
			if(o == "builders")
				return can_edit(peer);
			if(o == "team")
				return re && in_team(p.player, team_over(*re));
			// [KIT_TEAM_LEFTOVERS] a team captured it (set_owner by team)
			if(o.compare(0, 5, "team:") == 0)
				return in_team(p.player, strtoull(o.c_str() + 5, nullptr, 10));
			ss_ name;
			for(size_t i = 0; i <= o.size(); i++){
				if(i == o.size() || o[i] == ',' || o[i] == ' '){
					if(!name.empty() && name == p.name)
						return true;
					name.clear();
				} else {
					name += o[i];
				}
			}
			return false;
		}
		for(unsigned i = 0; i < owners.size(); i++)
			if(owners.at(i).is_string() && owners.at(i).as_string() == p.name)
				return true;
		return false;
	}

	// [KIT_MINIGAMES_1] The Team interface: the team an entity is under
	// (itself or the nearest one up its parents with a `team` type's
	// instance), 0 none; whether a player's entity is among a team's
	// members (its state's list of ids)
	uint64_t Module::team_over(const Entity &e)
	{
		const Entity *x = &e;
		for(int i = 0; x && i <= MAX_NEST; i++){
			for(const Instance &in : x->comps)
				if(m_types[in.type].team)
					return x->id;
			auto it = m_entities.find(x->parent);
			x = it == m_entities.end() ? nullptr : &it->second;
		}
		return 0;
	}

	// [KIT_TEAM_JOIN_LEAVES_OTHERS] A player out of every team in the scene
	// of the one they joined but it
	void Module::leave_teams(uint64_t player, const Entity &joined)
	{
		ss_ scene;
		scene_of(joined, &scene);
		for(auto &x : m_entities){
			ss_ xs;
			if(x.first == joined.id || !scene_of(x.second, &xs) || xs != scene)
				continue;
			for(size_t c = 0; c < x.second.comps.size(); c++){
				Instance &o = x.second.comps[c];
				if(!m_types[o.type].team)
					continue;
				const json::Value &m = o.state.get("members");
				json::Value keep = json::array();
				bool had = false;
				for(unsigned i = 0; i < m.size(); i++){
					if(m.at(i).is_number() &&
							(uint64_t)m.at(i).as_number() == player)
						had = true;
					else
						keep.append(m.at(i));
				}
				if(!had)
					continue;
				o.state.set("members", keep);
				m_runtime_dirty = true;
				if(m_types[o.type].shared.count("members"))
					replicate_state(x.second, c, "members");
				log_i(MODULE, "Entity %s's %s: player %s left it for entity %s",
						cs(itos(x.first)), cs(o.type), cs(itos(player)),
						cs(itos(joined.id)));
			}
		}
	}

	bool Module::in_team(uint64_t player, uint64_t team)
	{
		auto it = m_entities.find(team);
		if(!player || it == m_entities.end())
			return false;
		for(const Instance &in : it->second.comps){
			if(!m_types[in.type].team)
				continue;
			const json::Value &m = in.state.get("members");
			for(unsigned i = 0; i < m.size(); i++)
				if(m.at(i).is_number() &&
						(uint64_t)m.at(i).as_number() == player)
					return true;
		}
		return false;
	}

	const char *Module::refusal(const ss_ &action)
	{
		return action == "dig" ? "Protected: no digging here" :
				action == "place" ? "Protected: no placing here" :
				action == "enter" ? "Protected: no entering here" :
				action == "pvp" ? "Protected: no fighting players here" :
				action == "damage" ? "Protected: no damage here" :
				action == "use" ? "Protected: no using things here" :
				"Protected";
	}

	// Whether a placed peer may do action ("dig", "place", "enter", "pvp",
	// "damage" or "use") at a cell of their scene, and why not. The region
	// holding it decides (the smallest): a component on its entity with an
	// allow handler first (true or false decides, nil leaves it), then its
	// rules, the owners' column or everyone else's. Outside every region
	// digging and placing by the World's dig and place (terrain_rule()) or
	// a type's grants, entering, pvp and damage yes. Edit mode is not in it
	bool Module::allows(size_t peer, const ss_ &action, int x, int y, int z, ss_ *why)
	{
		SessionScope sc(*this, session_of_peer(peer));
		if(!allows_u(peer, action, x, y, z, why))
			return false;
		auto pi = m_peers.find(peer);
		// [KIT_INVENTORY_PLAY] kit/game_rules' dig, place and placed_only
		if((action == "dig" || action == "place") && pi != m_peers.end()){
			const json::Value r = game_rules(pi->second.scene);
			ss_ no;
			if(!r.get(action).is_true())
				no = action == "dig" ? "No digging in this game" :
						"No placing in this game";
			else if(action == "dig" && r.get("placed_only").is_true() &&
					!player_placed(pi->second.scene, x, y, z))
				no = "Only what players placed can be dug";
			if(!no.empty()){
				if(why)
					*why = no;
				return false;
			}
		}
		if((action == "dig" || action == "place") && pi != m_peers.end() &&
				!session_room(cell_key(pi->second.scene, x, y, z), false)){
			if(why)
				*why = "This round's world takes no more changes here";
			return false;
		}
		return true;
	}

	bool Module::allows_u(size_t peer, const ss_ &action, int x, int y, int z, ss_ *why)
	{
		auto pi = m_peers.find(peer);
		const bool build = action == "dig" || action == "place";
		// Stopped, the world is the start: only a builder changes it
		if(!m_hosted || pi == m_peers.end() || (build && !m_session.running)){
			if(why)
				*why = build ? "The game is not running" : "Not here";
			return !build && pi != m_peers.end();
		}
		// [KIT_CTF] a dead player waiting to respawn does nothing but stand
		// ([KIT_LOBBY_OUT_OF_PLAY] nor one in a lobby)
		if(action != "enter" && out_of_play(pi->second.player)){
			if(why)
				*why = player_waiting(pi->second.player) ? "Waiting to respawn" :
						"Out of play";
			return false;
		}
		const Entity *re = nullptr;
		const Instance *rg = region_at(pi->second.scene, x, y, z, &re);
		if(!rg){
			if(!build || terrain_allows(peer, action, x, y, z))
				return true;
			if(why)
				*why = refusal(action);
			return false;
		}
		// The hook: the entity's allow handlers, by its player
		const uint64_t rid = re->id;
		const ss_ by = pi->second.player ? "player:"+itos(pi->second.player) :
				"app";
		for(size_t i = 0; m_session.running; i++){
			auto it = m_entities.find(rid);
			if(it == m_entities.end() || i >= it->second.comps.size())
				break;
			if(!m_types[it->second.comps[i].type].handlers.count("allow"))
				continue;
			Run r;
			r.entity = rid;
			r.comp = i;
			r.handler = "allow";
			r.by = by;
			r.args.append(by);
			r.args.append(action);
			json::Value pos = json::array();
			pos.append((int64_t)x);
			pos.append((int64_t)y);
			pos.append((int64_t)z);
			r.args.append(pos);
			run(r);
			if(m_ret.is_array() && m_ret.at(0u).is_boolean()){
				const bool yes = m_ret.at(0u).as_boolean();
				if(!yes && why)
					*why = m_ret.at(1u).is_string() && !m_ret.at(1u).
							as_string().empty() ? m_ret.at(1u).as_string().
							substr(0, 200) : refusal(action);
				return yes;
			}
		}
		// (the hook may have changed the tree: the region again)
		rg = region_at(pi->second.scene, x, y, z, &re);
		if(!rg){
			if(!build || terrain_allows(peer, action, x, y, z))
				return true;
			if(why)
				*why = refusal(action);
			return false;
		}
		const json::Value &rule = rg->state.get("rules").get(action);
		// [KIT_REGION_NEW_RULES_EMPTY] Its rules not published yet (placed
		// and its start not run): its parameters, which the start publishes
		// as they are. Not "none": a player standing where it was placed
		// was put back by its enter rule
		const bool fresh = !rule.is_string();
		const ss_ ow = jstr(rg->params, "owner");
		const bool owner = owns(peer, !fresh ? rg->state.get("owners") :
				rg->params.get(ow == "players" ? "owners" : "owner"), re);
		// Who may: "all", "owners", "others" or "none"
		const ss_ who = !fresh ? rule.as_string() :
				rg->params.get(action).is_string() ?
				rg->params.get(action).as_string() : "none";
		const bool yes = who == "all" || who == (owner ? "owners" : "others");
		if(!yes && why)
			*why = refusal(action);
		return yes;
	}

	// [KIT_TERRAIN_PLAY_RULES] Who may dig or place outside every region:
	// the World's dig or place ("all", "builders" or "none") over the
	// cells it covers (a finite map's area, an infinite one's all), none
	// past a finite map's edge
	ss_ Module::terrain_rule(const ss_ &scene, const ss_ &action, int x, int z)
	{
		const World *w = world_named(scene);
		if(!w || !w->world_applied.is_object() || !w->wp.in_map(x, z))
			return "none";
		const json::Value &v = w->world_applied.get(action);
		return v.is_string() ? v.as_string() : "all";
	}

	// The World's rule, or a type's grants
	bool Module::terrain_allows(size_t peer, const ss_ &action, int x, int y, int z)
	{
		if(granted(peer, action.c_str(), x, y, z))
			return true;
		const ss_ who = terrain_rule(m_peers[peer].scene, action, x, z);
		return who == "all" || (who == "builders" && can_edit(peer));
	}

	// [KIT_INVENTORY_PLAY] Whether a player placed the voxel at a cell in
	// this round: its mark a build ('b') of a voxel, not a dig. Edits
	// ('k': a builder's, or any with "Always keep builds") and a
	// persistent world's (no marks) do not count
	bool Module::player_placed(const ss_ &scene, int x, int y, int z)
	{
		auto si = m_host.scenes.find(scene);
		if(si == m_host.scenes.end())
			return false;
		bool yes = false;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(si->second);
			if(!w)
				return;
			auto mi = m_marks.find(section_key(scene, w,
					pv::Vector3DInt32(x, y, z)));
			if(mi == m_marks.end())
				return;
			auto ci = mi->second.find(std::make_tuple(x, y, z));
			yes = ci != mi->second.end() && ci->second.kind == 'b' &&
					type_of(w, ci->second.id) > 1;
		});
		return yes;
	}

	// Who stands where they may not enter is put back where they last
	// could (while Running, by an app that moves its players), and told
	void Module::check_regions()
	{
		if(!m_hosted || !m_session.running ||
				(!m_host.moves_players && !m_host.controls))
			return;
		const int64_t now = interface::os::time_us();
		for(auto &pp : m_peers){
			Peer &p = pp.second;
			if(!p.player)
				continue;
			int c[3];
			for(int k = 0; k < 3; k++)
				c[k] = (int)std::floor(p.pos[k] + 0.5);
			ss_ why;
			if(allows(pp.first, "enter", c[0], c[1], c[2], &why)){
				for(int k = 0; k < 3; k++)
					p.ok_pos[k] = p.pos[k];
				p.has_ok = true;
				continue;
			}
			if(!p.has_ok)
				continue;
			log_i(MODULE, "%s may not enter (%i,%i,%i): %s; put back",
					cs(p.name), c[0], c[1], c[2], cs(why));
			const size_t peer = pp.first;
			const double x = p.ok_pos[0], y = p.ok_pos[1], z = p.ok_pos[2];
			for(int k = 0; k < 3; k++)
				p.pos[k] = p.ok_pos[k];
			// (put_player()'s y is the body's + 0.45, a peer's pos its + 0.5:
			// the peer's y given as is lifted it 0.05 a put, and one walking
			// into the region rose into the air)
			if(m_host.controls)
				put_player(peer, x, y - 0.05, z);
			else
				m_server->emit_event("kit:move_player",
						new MovePlayer(peer, x, y, z));
			if(now - p.told_us > 1000000){
				p.told_us = now;
				tell(peer, why);
			}
		}
	}

	// [KIT_HM_FREE] How many of a heightmap's sections are loaded, logged
	// as it changes (a few ticks apart): only what was built and edited,
	// none round a player for walking
	void Module::hm_sections_tick()
	{
		if(!m_w->hm_world || ++m_w->hm_ticks < 10)
			return;
		m_w->hm_ticks = 0;
		size_t n = 0;
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			n = w->get_loaded_sections().size();
		});
		if(n == m_w->hm_loaded)
			return;
		m_w->hm_loaded = n;
		log_i(MODULE, "World: %zu of the heightmap's voxel sections loaded",
				n);
	}

	// [KIT_HM_FREE] A heightmap's section an edit goes in: generated
	// (all air) if not loaded; false elsewhere or past the map
	// [KIT_SCENES] The World whose heightmap's voxels w is, null for none
	World *Module::hm_world_of(voxelworld::Instance *w)
	{
		for(auto &x : m_worlds)
			if(w && x.second.hm_world == w)
				return &x.second;
		return nullptr;
	}

	bool Module::hm_section(voxelworld::Instance *w, const pv::Vector3DInt32 &p)
	{
		if(w && !loaded(w, p) && lean_section(w, p))
			return loaded(w, p);
		if(!w || !hm_world_of(w) || loaded(w, p))
			return loaded(w, p);
		WorldScope ws(m_w, hm_world_of(w));
		// (the heightmap's samples: whole chunks from its origin,
		// apply_heightmap()'s, [KIT_HM_ORIGIN])
		const int ox = m_w->hm_corner ? 0 : m_w->wp.x0(),
				oz = m_w->hm_corner ? 0 : m_w->wp.z0();
		const int c = hm_chunk(m_w->wp);
		if(p.getX() < ox || p.getZ() < oz ||
				p.getX() >= ox + (m_w->wp.width + c - 1) / c * c ||
				p.getZ() >= oz + (m_w->wp.depth + c - 1) / c * c)
			return false;
		const pv::Vector3DInt16 ss = w->get_section_size_voxels();
		auto div = [](int32_t a, int b){
			return (int16_t)std::floor((double)a / b);
		};
		const pv::Vector3DInt16 sp(div(p.getX(), ss.getX()),
				div(p.getY(), ss.getY()), div(p.getZ(), ss.getZ()));
		if(sp.getY() < WORLD_SECTION_Y0 || sp.getY() > WORLD_SECTION_Y1)
			return false;
		w->load_or_generate_section(sp);
		log_i(MODULE, "World: a heightmap's section (%i,%i,%i) generated "
				"for an edit", sp.getX(), sp.getY(), sp.getZ());
		return loaded(w, p);
	}

	// A game session's finite map: a section not loaded, in the map,
	// copied from the start for a write (unloaded again once no player is
	// near, its change kept in the session's save). False if the World
	// is none such
	// simplified: a read of a cell far from every player sees it not
	// loaded, as an infinite World's (an entity there reads no voxels);
	// reading the start's through the SessionSource would take that away
	bool Module::lean_section(voxelworld::Instance *w, const pv::Vector3DInt32 &p)
	{
		World *wd = nullptr;
		for(auto &x : m_worlds)
			if(x.second.lean_world == w)
				wd = &x.second;
		if(!wd)
			return false;
		const world::Params &wp = wd->wp;
		const int m = wp.border == "water" ? world::SEA_BORDER :
				wp.border == "wall" ? 1 : 0;
		if(p.getX() < wp.x0() - m || p.getX() >= wp.x0() + wp.width + m ||
				p.getZ() < wp.z0() - m || p.getZ() >= wp.z0() + wp.depth + m)
			return true;
		const pv::Vector3DInt16 sp = section_of(w, p);
		if(sp.getY() < WORLD_SECTION_Y0 || sp.getY() > WORLD_SECTION_Y1)
			return true;
		w->load_or_generate_section(sp);
		return true;
	}

	bool Module::loaded(voxelworld::Instance *world, const pv::Vector3DInt32 &p)
	{
		const pv::Vector3DInt16 ss = world->get_section_size_voxels();
		auto div = [](int32_t a, int b){
			return (int16_t)std::floor((double)a / b);
		};
		return world->is_section_loaded(pv::Vector3DInt16(div(p.getX(),
				ss.getX()), div(p.getY(), ss.getY()), div(p.getZ(), ss.getZ())));
	}

	// [KIT_VOXEL_STATES] c:set_voxels(cells): {{x, y, z, name}...} in the
	// instance's voxel box (x, y, z from its first cell), MAX_SET_CELLS at
	// most, each a registered voxel's name; all written or, one refused,
	// none (logged). [KIT_RTS] world: c:set_voxels_at's, the World's whole
	// cells (of the entity's scene, as ever), no box
	void Module::set_voxels(const Entity &e, const Instance &in, const json::Value &vx,
			const ss_ &by, char origin, bool world)
	{
		pv::Vector3DInt32 o(0, 0, 0);
		int n[3] = {0, 0, 0};
		ss_ why;
		sv_<Write> ws;
		const char *call = world ? "set_voxels_at" : "set_voxels";
		if(!world && !voxel_box(e, in, o, n, &why)){
		} else if(vx.size() > (unsigned)MAX_SET_CELLS){
			why = itos(vx.size())+" cells, past "+itos(MAX_SET_CELLS);
		} else {
			std::set<ss_> names;
			for(unsigned i = 0; i < vx.size() && why.empty(); i++){
				const json::Value &c = vx.at(i);
				int q[3];
				for(unsigned k = 0; k < 3 && why.empty(); k++){
					const json::Value &v = c.at(k);
					const bool whole = v.is_number() &&
							v.as_number() == std::floor(v.as_number());
					if(world ? !whole || std::fabs(v.as_number()) > MAX_WORLD_CELL :
							!whole || v.as_number() < 0 || v.as_number() >= n[k])
						why = "cell "+itos(i + 1)+(world ? " is not a cell" :
								" is not in its box");
					else
						q[k] = (int)v.as_number();
				}
				const ss_ name = jstr_at(c, 3);
				if(why.empty() && !voxel_name_ok(name))
					why = "cell "+itos(i + 1)+": a voxel's name";
				if(!why.empty())
					break;
				names.insert(name);
				Write w;
				w.scene = scene_of(e);
				w.p = o + pv::Vector3DInt32(q[0], q[1], q[2]);
				w.voxel = name;
				w.by = by;
				w.origin = origin;
				ws.push_back(w);
			}
			if(why.empty())
				voxelworld::access(m_server, scene_of(e),
						[&](voxelworld::Instance *w){
					for(const ss_ &nm : names){
						interface::VoxelName vn;
						vn.block_name = nm;
						if(!w->get_voxel_reg()->get(vn)){
							why = "no voxel "+nm;
							return;
						}
					}
				});
		}
		if(!why.empty()){
			log_w(MODULE, "Entity %s's %s: %s refused: %s",
					cs(itos(e.id)), cs(in.type), call, cs(why));
			add_log(e.id, ss_(call)+" refused: "+why);
			return;
		}
		for(const Write &w : ws)
			if(!set_voxel(w))
				m_pending_voxels.push_back(w);
		log_i(MODULE, "Entity %s's %s set %zu cells%s", cs(itos(e.id)),
				cs(in.type), ws.size(), world ? " of the World" : "");
	}

	// A voxel an instance sets: false if its section is not loaded yet
	bool Module::set_voxel(const Write &w)
	{
		bool done = true;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *world = ivw->get_instance(w.scene);
			if(!world)
				return;
			if(!hm_section(world, w.p)){
				done = false;
				return;
			}
			interface::VoxelRegistry *reg = world->get_voxel_reg();
			interface::VoxelName name;
			name.block_name = w.voxel;
			const interface::VoxelDefinition *def = reg->get(name);
			if(!def){
				log_w(MODULE, "No voxel type %s", cs(w.voxel));
				return;
			}
			const ss_ scene = scene_name(w.scene);
			if(!session_room(cell_key(scene, w.p.getX(), w.p.getY(),
					w.p.getZ()), true)){
				log_w(MODULE, "Voxel (%i,%i,%i) not set: session %s has "
						"written %zu sections", w.p.getX(), w.p.getY(),
						w.p.getZ(), cs(itos(m_active)), SESSION_MAX_WRITTEN);
				return;
			}
			uint32_t word = 0;
			reg->get_format().id.set(word, def->id);
			world->set_voxel(w.p, interface::VoxelInstance(word));
			mark(world, w.scene, w.p, w.origin, w.origin == 'b' ?
					player_of(w.by) : w.by);
			log_v(MODULE, "Voxel (%i,%i,%i) set to %s by %s", w.p.getX(),
					w.p.getY(), w.p.getZ(), cs(w.voxel), cs(w.by));
		});
		return done;
	}

	// c:after(seconds, name, player): the instance's timer of that name and
	// player set (again), or taken back (seconds < 0); MAX_TIMERS at most.
	// from: when it counts from (0: now)
	void Module::set_timer(const Entity &e, Instance &in, const ss_ &name,
			const ss_ &player, double s, const ss_ &by, int64_t from)
	{
		auto it = std::find_if(in.timers.begin(), in.timers.end(),
				[&](const Instance::Timer &t){
					return t.name == name && t.player == player; });
		m_runtime_dirty = true;
		if(!(s >= 0 && s < 1e7)){
			if(it != in.timers.end())
				in.timers.erase(it);
			return;
		}
		if(it == in.timers.end()){
			if(in.timers.size() >= MAX_TIMERS){
				log_w(MODULE, "Entity %s's %s: after: %i timers at most; "
						"\"%s\" not set", cs(itos(e.id)), cs(in.type),
						(int)MAX_TIMERS, cs(name));
				return;
			}
			in.timers.push_back(Instance::Timer());
			it = in.timers.end() - 1;
			it->name = name;
			it->player = player;
		}
		it->due_us = (from ? from : now_us()) + (int64_t)(s * 1e6);
		it->by = by;
	}

	// Timers due on the game's clock: on_timer(c, name, player), as by
	// whoever set it off ([KIT_PAUSE_ALONE] none in a paused scene: its
	// wake moves them on)
	void Module::run_timers()
	{
		const int64_t now = now_us();
		for(auto &p : m_entities){
			bool any = false;
			for(const Instance &in : p.second.comps)
				any = any || !in.timers.empty();
			if(!any || in_paused(p.second))
				continue;
			for(size_t i = 0; i < p.second.comps.size() && !asleep(p.first); i++){
				Instance &in = p.second.comps[i];
				// In the order they are due; one set again in its own
				// on_timer waits for its next due
				sv_<Instance::Timer> due;
				for(size_t k = 0; k < in.timers.size();){
					if(now >= in.timers[k].due_us){
						due.push_back(in.timers[k]);
						in.timers.erase(in.timers.begin() + k);
					} else {
						k++;
					}
				}
				if(due.empty())
					continue;
				std::stable_sort(due.begin(), due.end(),
						[](const Instance::Timer &a, const Instance::Timer &b){
							return a.due_us < b.due_us; });
				m_runtime_dirty = true;
				for(const Instance::Timer &t : due){
					Run r;
					r.entity = p.first;
					r.comp = i;
					r.handler = "on_timer";
					r.by = t.by.empty() ? "app" : t.by;
					// on_timer(c, name, player): nil, nil for the unnamed
					// shared one, so a handler of before reads as it did
					r.args.append(t.name.empty() ? json::null() :
							json::Value(t.name));
					r.args.append(t.player.empty() ? json::null() :
							json::Value(t.player));
					r.timer_due = t.due_us;
					// [KIT_BOARD_OWN_CLOCK] a player's own clock confirms as
					// their report would: before the turn's limit in this tick
					m_of_report = in.type == BOARD_TYPE && t.name == "own";
					queue_run(r);
					m_of_report = false;
				}
			}
		}
	}

	// [KIT_ZONE_SHAPES] zone = "look": the entity's own look as the clients
	// draw it (its first), turned as it is: a polygon's outline over its
	// depth (kit/polygon), a box (a part's, by its rotation; a look's state
	// `when` over it as move.lua's M.look_box has it, a polygon's as its
	// M.look_poly), a sphere of equal
	// sides. simplified: a wedge and a sphere of unequal sides are their
	// boxes. False: it has no look
	bool Module::look_zone(const Entity &e, ZoneShape &z)
	{
		for(const Instance &in : e.comps){
			const json::Value &d = m_types[in.type].decl.get("look");
			if(d.is_undefined())
				continue;
			// Read as look_of() has it ("param:<name>": that parameter's),
			// with no copy (a copy per zone per tick: 12 us); an extent's
			// look by look_of()
			json::Value sub;
			if(d.get("extent").is_string())
				sub = look_of(in, d);
			const json::Value &look = sub.is_undefined() ? d : sub;
			auto rd = [&](const json::Value &o, const char *k) -> const json::Value & {
				const json::Value &v = o.get(k);
				if(v.is_string() && v.as_string().compare(0, 6, "param:") == 0)
					return in.params.get(v.as_string().substr(6));
				return v;
			};
			auto str = [](const json::Value &v){
				return v.is_string() ? v.as_string() : ss_();
			};
			double w[3];
			Turn wq;
			world_of(e, w, &wq);
			for(int k = 0; k < 3; k++)
				z.o[k] = w[k];
			auto num = [](const json::Value &v, unsigned i, double def){
				const json::Value &x = v.is_array() && i < v.size() ? v.at(i) :
						json::Value();
				return x.is_number() && std::isfinite(x.as_number()) ?
						x.as_number() : def;
			};
			const ss_ shape = str(rd(look, "shape"));
			const ss_ key = str(rd(look, "state"));
			const bool on = !key.empty() && in.state.get(key).is_true();
			const json::Value &wh = on ? look.get("when") : json::Value();
			if(shape == "polygon"){
				const json::Value &pts = rd(look, "points");
				z.kind = 'p';
				z.q = wq;
				// [KIT_CLIENT_REACT] (6) its `when` as a box's: scaled about its
				// own point, moved by its offset (move.lua's look_poly)
				double sc[3], wo[3];
				for(unsigned k = 0; k < 3; k++){
					sc[k] = num(rd(wh, "scale"), k, 1);
					wo[k] = num(rd(wh, "offset"), k, 0);
				}
				wq.apply(wo);
				for(int k = 0; k < 3; k++)
					z.o[k] += wo[k];
				for(unsigned i = 0; pts.is_array() && i < pts.size(); i++)
					for(unsigned k = 0; k < 2; k++)
						z.pts.push_back(num(pts.at(i), k, 0) * sc[k]);
				if(z.pts.size() < 6)
					return false;
				const json::Value &dv = rd(look, "depth");
				z.r = std::max(0.02, std::min(64.0, dv.is_number() &&
						std::isfinite(dv.as_number()) ? dv.as_number() : 1)) / 2 *
						std::fabs(sc[2]);
				z.a[0] = z.b[0] = z.pts[0];
				z.a[1] = z.b[1] = z.pts[1];
				for(size_t i = 0; i + 1 < z.pts.size(); i += 2)
					for(int k = 0; k < 2; k++)
						z.a[k] = std::min(z.a[k], z.pts[i + k]),
						z.b[k] = std::max(z.b[k], z.pts[i + k]);
				z.a[2] = -z.r;
				z.b[2] = z.r;
				z.bound();
				return true;
			}
			double size[3], off[3];
			const json::Value &sz = rd(look, "size");
			for(unsigned k = 0; k < 3; k++){
				size[k] = sz.is_array() ? std::max(0.02, std::min(64.0,
						num(sz, k, 1))) : std::min(128.0, std::fabs(
						(sz.is_number() && std::isfinite(sz.as_number()) ?
						sz.as_number() : 0.4) * 2));
				off[k] = num(rd(look, "offset"), k, 0) + num(rd(wh, "offset"), k, 0);
			}
			if(rd(wh, "scale").is_array()){
				for(unsigned k = 0; k < 3; k++){
					const double was = size[k];
					size[k] *= num(rd(wh, "scale"), k, 1);
					if(k == 1)
						off[1] -= (was - size[1]) / 2;
				}
			}
			if(rd(wh, "swing").is_true()){
				// (a door's quarter turn round its -x edge, [KIT_DOOR_MIRROR]
				// towards -z mirrored)
				const double hinge = off[0] - size[0] / 2;
				const double front = off[2] - size[2] / 2, back = off[2] + size[2] / 2;
				std::swap(size[0], size[2]);
				off[0] = hinge + size[0] / 2;
				off[2] = rd(wh, "mirror").is_true() ? back - size[2] / 2 :
						front + size[2] / 2;
			}
			const json::Value &rv = rd(look, "rotation");
			const Turn R = wq * Turn::of(num(rv, 1, 0), num(rv, 0, 0), num(rv, 2, 0));
			R.apply(off);
			for(int k = 0; k < 3; k++)
				z.o[k] += off[k];
			if(shape == "sphere" && size[0] == size[1] &&
					size[1] == size[2]){
				z.kind = 's';
				z.r = size[0] / 2;
				for(int k = 0; k < 3; k++)
					z.a[k] = -z.r, z.b[k] = z.r;
			} else {
				z.kind = 'b';
				z.q = R;
				for(int k = 0; k < 3; k++)
					z.a[k] = -size[k] / 2, z.b[k] = size[k] / 2;
			}
			z.bound();
			return true;
		}
		return false;
	}

	void Module::body_spheres(const json::Value &v, sv_<std::array<double, 4>> &out)
	{
		for(unsigned i = 0; v.is_array() && i < v.size() &&
				out.size() < MAX_BODY_SPHERES; i++){
			const json::Value &s = v.at(i);
			std::array<double, 4> c;
			bool ok = s.is_array() && s.size() == 4;
			for(unsigned k = 0; k < 4 && ok; k++){
				ok = s.at(k).is_number() && std::isfinite(s.at(k).as_number());
				c[k] = ok ? s.at(k).as_number() : 0;
				ok = ok && (k < 3 ? std::fabs(c[k]) <= 16 : c[k] >= 0.01 && c[k] <= 8);
			}
			if(ok)
				out.push_back(c);
		}
	}

	// [KIT_ZONE_SHAPES] How the zones meet a player's body: its movement's
	// spheres (s.spheres), else a walker's body box (the movement's zone =
	// "box": {r, h} from the feet, a hair in), else its point as before (a
	// seat's holder, a body not put, an app's own movement)
	Module::BodyShape Module::body_shape(size_t peer, const Peer &p)
	{
		BodyShape s;
		for(int k = 0; k < 3; k++)
			s.p[k] = s.lo[k] = s.hi[k] = p.pos[k];
		auto bi = m_bodies.find(peer);
		if(bi == m_bodies.end() || !bi->second.put || bi->second.seat)
			return s;
		const Body &b = bi->second;
		const double feet[3] = {p.pos[0], p.pos[1] - 0.5, p.pos[2]};
		body_spheres(b.state.get("spheres"), s.spheres);
		if(!s.spheres.empty()){
			for(auto &c : s.spheres)
				for(int k = 0; k < 3; k++){
					c[k] += feet[k];
					s.lo[k] = std::min(s.lo[k], c[k] - c[3]);
					s.hi[k] = std::max(s.hi[k], c[k] + c[3]);
				}
			return s;
		}
		if(jstr(m_types[b.type].decl.get("movement"), "zone") != "box")
			return s;
		const json::Value bd = body_decl(b.type);
		const double r = num(bd, "r", 0.45, 0.05, 8), h = num(bd, "h", 1.7, 0.05, 16);
		const double EPS = 1e-3;
		s.box = true;
		for(int k = 0; k < 3; k++){
			s.lo[k] = feet[k] - (k == 1 ? 0 : r) + EPS;
			s.hi[k] = feet[k] + (k == 1 ? h : r) - EPS;
		}
		return s;
	}

	// A zone's shape now (zone_meets() meets it); false: nobody is in it
	// ([KIT_ZONE_SHAPES] a look zone with no look, or under a kit/parallax
	// layer)
	bool Module::zone_shape(const Entity &e, const Instance &in, ZoneShape &z)
	{
		const Type &t = m_types[in.type];
		if(t.zone == "look")
			return look_zone(e, z) && !under_parallax(e);
		// [KIT_AIRSHIPS] a deadly zone as large as a region (the ground
		// under the islands)
		const bool deadly = in.type == TRIGGER_TYPE &&
				in.params.get("deadly").is_true();
		int *n = z.n;
		double *o = z.o;
		extent(in.params.get(t.zone), n, deadly ? MAX_REGION_EXTENT : MAX_EXTENT);
		box_frame(e, o, z.q);
		// [KIT_GUIDE_BOTS_2] A reach goal with a target: its box round
		// the target's place, level, following it as it moves
		if(in.type == "kit/goal" && jstr(in.params, "kind") == "reach" &&
				jstr(in.params, "pick", "entity") == "entity")
			if(const Entity *te = goal_target(e, in, 0, o)){
				world_of(*te, o);
				z.q = Turn();
				for(int k = 0; k < 3; k++)
					o[k] = std::floor(o[k] + 0.5) - (k == 1 ? 0 : (n[k] - 1) / 2);
			}
		for(int k = 0; k < 3; k++)
			z.a[k] = -0.5, z.b[k] = n[k] - 0.5;
		z.bound();
		return true;
	}

	// [KIT_ZONE_SHAPES] get_state's: a zone's kind (box: a position
	// parameter's cells; look) and its shape now, its bounds in the world
	json::Value Module::zone_json(const Entity &e, const Instance &in)
	{
		json::Value o = json::object();
		ZoneShape z;
		const bool look = m_types[in.type].zone == "look";
		o.set("kind", look ? "look" : "box");
		if(look && !look_zone(e, z)){
			o.set("shape", "none");
			o.set("note", "no look on the entity: nobody is in it");
			return o;
		}
		if(!look)
			zone_shape(e, in, z);
		o.set("shape", z.name());
		if(look && under_parallax(e))
			o.set("note", "under a kit/parallax layer: never met");
		auto vec = [](const double *v){
			json::Value a = json::array();
			for(int k = 0; k < 3; k++)
				a.append(std::round(v[k] * 1000) / 1000);
			return a;
		};
		if(z.kind == 'c'){
			json::Value c = json::array();
			for(int k = 0; k < 3; k++)
				c.append((int64_t)z.n[k]);
			o.set("cells", c);
		} else if(z.kind == 's'){
			o.set("radius", std::round(z.r * 1000) / 1000);
		} else if(z.kind == 'p'){
			o.set("points", (int64_t)(z.pts.size() / 2));
			o.set("depth", std::round(z.r * 2000) / 1000);
		} else {
			double s[3];
			for(int k = 0; k < 3; k++)
				s[k] = z.b[k] - z.a[k];
			o.set("size", vec(s));
		}
		o.set("lo", vec(z.lo));
		o.set("hi", vec(z.hi));
		if(m_session.running){
			json::Value who = json::array();
			for(const ss_ &id : in.inside)
				who.append(id.compare(0, 4, "bot:") == 0 ? id : "player:"+id);
			o.set("inside", who);
		}
		return o;
	}

	// Zones: a type's `zone` (a position parameter, its extent in cells
	// from the entity's own up and on) and who stands in it, the players
	// as the app placed them (the cell their position rounds to):
	// on_enter(c, by) and on_leave(c, by) as that changes. Leaving the
	// server is leaving the zone, and joining inside one enters it (4d's
	// answer, user 2026-10-30: a scoring zone guards re-entry itself); so
	// is a restart: those not back yet leave
	void Module::check_zones()
	{
		// [KIT_AIRSHIPS] stage 5: the ships touching a deadly kit/trigger_zone
		// (lost after the scan)
		sv_<std::pair<uint64_t, uint64_t>> touched;
		// [KIT_ZONE_SHAPES] each player's body as the zones meet it
		std::map<size_t, BodyShape> shapes;
		// (and the scenes anyone is in: a zone elsewhere nobody is in is
		// not looked at)
		std::set<ss_> occupied;
		for(auto &pp : m_peers)
			if(pp.second.player){
				shapes[pp.first] = body_shape(pp.first, pp.second);
				occupied.insert(pp.second.scene);
			}
		// [KIT_GUIDE_BOTS] the bots: their scenes and places
		std::map<uint64_t, std::pair<ss_, std::array<double, 3>>> bots;
		for(auto &p : m_entities)
			if(p.second.has_pos && is_bot(p.second)){
				auto &b = bots[p.first];
				scene_of(p.second, &b.first);
				world_of(p.second, b.second.data());
				occupied.insert(b.first);
			}
		for(auto &p : m_entities){
			Entity &e = p.second;
			if(!e.has_pos)
				continue;
			for(size_t i = 0; i < e.comps.size(); i++){
				Instance &in = e.comps[i];
				const Type &t = m_types[in.type];
				if(t.zone.empty() || !in.disabled.empty())
					continue;
				ss_ scene;
				scene_of(e, &scene);
				const bool deadly = in.type == TRIGGER_TYPE &&
						in.params.get("deadly").is_true();
				if(!occupied.count(scene) && in.inside.empty() && !deadly &&
						in.type != "kit/goal")
					continue;
				ZoneShape z;
				const bool met = zone_shape(e, in, z);
				if(z.kind == 'c' && m_session.running && deadly)
					ships_in_box(e.id, scene, z.o, z.q, z.n, touched);
				// Who is in it, by their entity's id; those arriving on it
				// by a teleport enter it silently
				std::set<ss_> now, silent;
				for(auto &pp : m_peers){
					const Peer &peer = pp.second;
					if(peer.scene != scene || !peer.player)
						continue;
					// [KIT_JOIN_ORIGIN_POSITION] One joining or not put yet is
					// nowhere: the app's place before the spawn's (the origin's
					// ground on a join and at a session's end) is in no zone
					auto bi = m_bodies.find(pp.first);
					// ([KIT_LOBBY_OUT_OF_PLAY] nor one in a lobby)
					// ([KIT_RTS] nor a camera alone)
					const bool inside = met && !peer.spawning && !peer.lobby_out &&
							(!m_host.controls || (bi != m_bodies.end() &&
							bi->second.put && !bi->second.camera)) &&
							zone_meets(z, shapes[pp.first]);
					if(inside != (in.inside.count(itos(peer.player)) > 0))
						log_i(MODULE, "Entity %s: %s %s its zone at %.3f,%.3f,%.3f",
								cs(itos(e.id)), cs(peer.name), inside ? "enters" :
								"leaves", peer.pos[0], peer.pos[1], peer.pos[2]);
					if(inside)
						now.insert(itos(peer.player));
					auto ar = m_arrive.find(peer.name);
					if(inside && ar != m_arrive.end() &&
							ar->second.first == e.id){
						if(ar->second.second > now_us())
							silent.insert(itos(peer.player));
						m_arrive.erase(ar);
					}
				}
				// [KIT_GUIDE_BOTS] a zone holds bots too, "bot:<id>"
				// ([KIT_GUIDE_BOTS_2]: every zone, not only a goal's)
				// (each by its point)
				for(const auto &b : bots){
					if(!met || b.second.first != scene)
						continue;
					BodyShape bs;
					for(int k = 0; k < 3; k++)
						bs.p[k] = bs.lo[k] = bs.hi[k] = b.second.second[k];
					if(zone_meets(z, bs))
						now.insert("bot:"+itos(b.first));
				}
				// [KIT_AIRSHIPS_BOTS_LEFTOVERS] a reach goal through a station:
				// those aboard its ship are in it as the station's holder (the
				// helm took them there, not the gunner)
				if(in.type == "kit/goal" && jstr(in.params, "kind") == "reach")
					via_holder(in, now);
				auto fire = [&](const char *handler, const ss_ &id){
					Run r;
					r.entity = e.id;
					r.comp = i;
					r.handler = handler;
					r.by = id.compare(0, 4, "bot:") == 0 ? id : "player:"+id;
					r.args.append(r.by);
					queue_run(r);
				};
				if(now == in.inside)
					continue;
				for(const ss_ &id : now)
					if(!in.inside.count(id) && !silent.count(id))
						fire("on_enter", id);
				for(const ss_ &id : in.inside)
					if(!now.count(id))
						fire("on_leave", id);
				in.inside.swap(now);
				m_runtime_dirty = true;
			}
		}
		for(auto &tz : touched)
			ship_lost(tz.first, "app", "it touched a deadly zone ("+m_entities[tz.second].name+")");
	}

	// A reach goal's via a seat on a ship, held: who of `now` (a zone's, by
	// entity id or "bot:<id>") is aboard that ship counts as its holder
	void Module::via_holder(const Instance &in, std::set<ss_> &now)
	{
		const json::Value &rv = in.params.get("via");
		auto si = rv.is_number() && rv.as_number() >= 2 ?
				m_entities.find((uint64_t)rv.as_number()) : m_entities.end();
		if(now.empty() || si == m_entities.end() || !has_seat(si->second))
			return;
		const uint64_t ship = free_root_of(si->first);
		const Entity *ve = vehicle_of(si->second);
		if(!ship || !ve)
			return;
		uint64_t hid = 0;
		ss_ holder;
		for(auto &o : m_bodies)
			if(o.second.seat && vehicle_of(o.second.seat) == ve)
				hid = m_peers[o.first].player, holder = itos(hid);
		for(auto &bs : m_bot_seats)
			if(vehicle_of(bs.second.seat) == ve)
				hid = bs.first, holder = "bot:"+itos(hid);
		if(holder.empty())
			return;
		std::set<ss_> out;
		for(const ss_ &id : now){
			const bool bot = id.compare(0, 4, "bot:") == 0;
			const uint64_t n = strtoull(id.c_str() + (bot ? 4 : 0), nullptr, 10);
			out.insert(n != hid && aboard(n, ship) ? holder : id);
		}
		now.swap(out);
	}

	// The ships (free objects with kit/hull) in a scene with a corner of their
	// boxes' bounds, or their middle, in a box (a zone's)
	void Module::ships_in_box(uint64_t zone, const ss_ &scene, const double o[3], const Turn &q,
			const int n[3], sv_<std::pair<uint64_t, uint64_t>> &out)
	{
		for(auto &f : m_free_objects){
			auto ei = m_entities.find(f.first);
			if(ei == m_entities.end() || !hull_of(ei->second))
				continue;
			ss_ s;
			scene_of(ei->second, &s);
			auto bi = m_free_boxes.find(f.second.boxes);
			if(s != scene || bi == m_free_boxes.end() || bi->second.size() < 6)
				continue;
			const sv_<float> &bx = bi->second;
			double lo[3] = {1e9, 1e9, 1e9}, hi[3] = {-1e9, -1e9, -1e9};
			for(size_t b = 0; b + 6 <= bx.size(); b += 6)
				for(int k = 0; k < 3; k++)
					lo[k] = std::min(lo[k], (double)bx[b + k]),
					hi[k] = std::max(hi[k], (double)bx[b + 3 + k]);
			double w[3];
			Turn wq;
			world_of(ei->second, w, &wq);
			bool in = false;
			for(int c = 0; c < 9 && !in; c++){
				double p[3];
				for(int k = 0; k < 3; k++)
					p[k] = c == 8 ? (lo[k] + hi[k]) / 2 : (c >> k & 1) ? hi[k] : lo[k];
				wq.apply(p);
				for(int k = 0; k < 3; k++)
					p[k] += w[k];
				in = box_holds(o, q, n, p);
			}
			if(in)
				out.push_back(std::make_pair(f.first, zone));
		}
	}

	// A player placed for the first time (or as another name): Running,
	// through the round's start (round_join); and their items
	// ([KIT_AGENT_SECOND_PLAYER] again: the server's camera back in a body
	// that has joined: who it is and theirs alone)
	void Module::joined(size_t peer, bool again)
	{
		const Peer &p = m_peers[peer];
		if(!again)
			log_i(MODULE, "%s joined %s as entity %s", cs(p.name), cs(p.scene),
					cs(itos(p.player)));
		// Their entity, and the client parts of the types ([KIT] stage 4d)
		json::Value you = json::object(), parts = json::object();
		you.set("id", (int64_t)p.player);
		you.set("name", p.name);
		// [WB_HOVER_OUT_OF_REACH] how far it may use things (kit:use's)
		you.set("use_range", m_host.use_range);
		// [KIT_TOOLS_1] Kit's hotbar (not where the app has its own items)
		you.set("hands", !m_host.app_items && equipment_of(p.player));
		// [KIT_HOTBAR_FLASH] "kit:controls" is coming (send_controls())
		you.set("controls", m_host.controls);
		// [KIT_AGENT_NEXT_1] the server's camera: it says when it is in
		if(peer == m_cam.peer){
			you.set("camera", true);
			m_cam.you_sent++;
		}
		for(auto &t : m_types)
			if(!t.second.client.empty() && !again)
				parts.set(t.first, t.second.client);
		// [KIT_DRAFT_TYPES] those of other types than these gone
		if(!again){
			std::set<ss_> &had = m_draft_parts[peer];
			if(m_types_of)
				for(auto &b : active_session()->own_types->base)
					had.insert(b.first);
			for(const ss_ &t : had)
				if(parts.get(t).is_undefined())
					parts.set(t, "");
			m_draft_parts.erase(peer);
		}
		network::access(m_server, [&](network::Interface *inetwork){
			if(!again)
				inetwork->send(peer, "kit:client_parts", parts.stringify());
			inetwork->send(peer, "kit:you", you.stringify());
		});
		if(again){
			send_items(p.name);
			return send_state(peer);
		}
		send_sky((int64_t)peer);
		send_env(peer);
		send_actions((int64_t)peer);
		send_item_types((int64_t)peer);
		send_sounds((int64_t)peer);
		if(p.still)
			;
		else if(m_session.running)
			round_join(peer, false);
		else
			send_items(p.name);
		// (a template's first builder: the state in edit mode comes next,
		// from the caller's m_open_tools; one in play before it had a web
		// client ask for the pointer lock, and pause, in the editor)
		if(!(m_open_tools && can_edit_u(peer)))
			send_state(peer);
	}

	// [WEB_LOAD_TIDY] "kit:whole" once: what a client joining is sent first is
	// all on its way before it, the scene's nodes (of its voxels, the chunks
	// whose middle is within 48 of the player: a far one is seen to come)
	// and two ticks of Kit's own packets (the client's cover over the load
	// waits for it)
	void Module::whole_tick()
	{
		for(auto &pp : m_peers){
			int &n = pp.second.whole;
			if(n < 0 || !pp.second.player)
				continue;
			bool has = n > 0;
			if(!has)
				replicate::access(m_server, [&](replicate::Interface *irep){
					has = irep->peer_has_scene(pp.first, 48 * 48);
				});
			if(!has || ++n < 3)
				continue;
			n = -1;
			network::send(m_server, pp.first, "kit:whole", "");
		}
	}

	void Module::on_tick(const interface::TickEvent &event)
	{
		// [KIT_AGENTS] an agent idle so long leaves
		for(auto it = m_agents.begin(); it != m_agents.end();){
			const ss_ id = (it++)->first;
			if(interface::os::time_us() - m_agents[id].last_us > agent_idle_us())
				drop_agent(id, "idle");
		}
		send_due_states();
		if(!m_hosted || !m_box){
			save_authored(); // (tick_round()'s, with no box)
			return;
		}
		const int64_t tick_us = interface::os::time_us();
		m_box->poll();
		take_vouches();
		take_pub_jobs();
		camera_tick();
		view_tick();
		cell_jobs_tick();
		// [KIT_SESSIONS_1] Writes routed to owned voxels, by the session
		// whose scene it is; each round's tick in its own members
		std::deque<Write> all;
		{
			std::lock_guard<std::mutex> lock(m_writes_mutex);
			all.swap(m_writes);
		}
		std::map<uint64_t, std::deque<Write>> writes;
		for(Write &w : all)
			writes[session_of_ref(w.scene)].push_back(w);
		tick_round(writes[0]);
		sv_<uint64_t> ids;
		for(auto &s : m_sessions)
			ids.push_back(s.first);
		for(uint64_t id : ids){
			SessionScope sc(*this, id);
			tick_round(writes[id]);
			bench_stamp();
		}
		session_ops();
		playtest_tick();
		round_controls_tick();
		rules_watch();
		if(!m_watches.empty())
			watch_flush();
		// Sessions nobody is in end: a draft as its builder leaves, a game
		// session after SESSION_IDLE_US
		const int64_t now = interface::os::time_us();
		std::set<uint64_t> used;
		for(auto &ps : m_peer_session)
			if(!camera_peer(ps.first))
				used.insert(ps.second);
		for(uint64_t id : ids){
			auto si = m_sessions.find(id);
			if(si == m_sessions.end())
				continue;
			GameSession &gs = *si->second;
			if(used.count(id) || gs.bots){
				gs.empty_since = 0;
				continue;
			}
			if(!gs.empty_since)
				gs.empty_since = now;
			if(gs.draft || now - gs.empty_since > SESSION_IDLE_US)
				end_session(id, "nobody in it");
		}
		if(!m_drop_scenes.empty())
			drop_scenes();
		builds_tick(); // [KIT_BUILD_SLICED]
		meter_tick(tick_us);
		rec_tick(tick_us);
	}

	void Module::meter_tick(int64_t t0)
	{
		Meter &m = m_meter;
		const int64_t now = interface::os::time_us();
		const double pct = m.budget ? 100.0 * m.spent / m.budget : 0;
		m.spent = 0;
		if(!m_meter_on)
			return;
		if(!m.since)
			m.since = now;
		if(m.last){
			m.gap_sum += t0 - m.last;
			m.gap_max = std::max(m.gap_max, t0 - m.last);
			m.gaps++;
		}
		m.last = t0;
		m.n++;
		m.own_sum += now - t0;
		m.own_max = std::max(m.own_max, now - t0);
		m.pct_sum += pct;
		m.pct_max = std::max(m.pct_max, pct);
		if(now - m.since < COST_WINDOW_US)
			return;
		// ([KIT_ENT_PERF_2] the throttled ones now)
		size_t th = 0;
		for(auto &d : m_drives)
			th += d.second.th.cap ? 1 : 0;
		for(auto &b : m_bodies)
			th += b.second.th.cap ? 1 : 0;
		log_i(MODULE, "meter: %lld ticks in %.1f s, gap %.1f/%.1f ms, Kit's tick "
				"%.2f/%.2f ms, the box %.1f/%.1f %% of a tick's budget (mean/worst), "
				"%zu bodies, %zu drives, %zu peers, %zu throttled", (long long)m.n,
				(now - m.since) / 1e6, m.gaps ? m.gap_sum / 1e3 / m.gaps : 0.0,
				m.gap_max / 1e3, m.own_sum / 1e3 / m.n, m.own_max / 1e3,
				m.pct_sum / m.n, m.pct_max, m_bodies.size(), m_drives.size(),
				m_peers.size(), th);
		static const char *const names[PH_N] = {"sync_motions", "step_bodies", "minds",
				"step_drives", "send_tracks", "projectiles", "queue_rest", "fog"};
		ss_ ph;
		for(int k = 0; k < PH_N; k++){
			char b[64];
			snprintf(b, sizeof b, "%s%s %.2f", k ? ", " : "", names[k],
					m_phase_us[k] / 1e3 / m.n);
			ph += b;
			m_phase_us[k] = 0;
		}
		log_i(MODULE, "phases: ms a tick: %s", ph.c_str());
		m = Meter();
		m.since = now;
		m.last = t0;
	}

	ss_ Module::agent_session(const json::Value &a, bool &failed)
	{
		failed = true;
		storage::Store *st = rec_store();
		if(!st)
			return "No playtests: this game has no save";
		// (the live ones stored first: what is read is up to now)
		for(auto &r : m_recs)
			rec_flush(r.second);
		rec_load();
		const json::Value &sv = a.get("session"), &kv = a.get("kinds"),
				&tv = a.get("since");
		const ss_ player = jstr(a, "player");
		if(!sv.is_undefined() && !(sv.is_number() && sv.as_number() >= 1 &&
				sv.as_number() < 1e12))
			return "session: a session's number (get_session with none lists them)";
		if(!tv.is_undefined() && !(tv.is_number() && tv.as_number() >= 0))
			return "since: seconds from the session's start";
		static const std::set<ss_> KINDS = {"session", "pos", "event", "perf",
				"error", "mark"};
		std::set<ss_> kinds;
		for(unsigned i = 0; kv.is_array() && i < kv.size(); i++){
			if(!kv.at(i).is_string() || !KINDS.count(kv.at(i).as_string()))
				return "kinds: of session, pos, event, perf, error, mark";
			kinds.insert(kv.at(i).as_string());
		}
		if(!kv.is_undefined() && !kv.is_array())
			return "kinds: an array (of session, pos, event, perf, error, mark)";
		failed = false;
		if(sv.is_undefined()){
			// The recent ones, the newest first
			json::Value out = json::array();
			for(auto it = m_rec_bytes.rbegin(); it != m_rec_bytes.rend() &&
					out.size() < 30; ++it){
				ss_ hs;
				if(!st->get(rec_key("h", it->first), hs))
					continue;
				const json::Value h = json::load_string(hs.c_str());
				if(!player.empty() && jstr(h, "player") != player)
					continue;
				const int64_t len = json::jint(h, "length");
				ss_ sc;
				const json::Value &sl = h.get("scenes");
				for(unsigned i = 0; i < sl.size(); i++)
					sc += (i ? ", " : "")+(sl.at(i).as_string().empty() ? ss_("(main)") :
							sl.at(i).as_string());
				const int64_t marks = json::jint(h, "marks"),
						errors = json::jint(h, "errors");
				// [KIT_PLAYTEST_REC_2] the frames' cost beside the fps, the
				// time idle, the client's GPU and browser
				ss_ cost;
				if(h.get("draws").is_number()){
					const json::Value &rs = h.get("render");
					cost = " ("+itos(json::jint(h, "draws"))+" draws, "+
							itos(json::jint(h, "tris"))+" triangles, Kit "+
							ftos1(h.get("kit_ms").as_number())+" ms"+(rs.is_array() &&
							rs.size() == 2 ? ", "+itos((int64_t)rs.at(0u).as_number())+
							"x"+itos((int64_t)rs.at(1u).as_number()) : ss_())+")";
				}
				const json::Value &idle = h.get("idle_s");
				json::Value o = json::object();
				o.set("session", it->first);
				o.set("summary", jstr(h, "player")+", "+utc_text(json::jint(h,
						"start"))+", "+itos(len / 60)+" min "+itos(len % 60)+" s, "+
						(sc.empty() ? ss_("no scene") : "scenes "+sc)+", "+
						(h.get("fps").is_number() ? "median "+ftos1(h.get("fps").
						as_number())+" fps"+cost : ss_("no fps"))+", "+
						(idle.is_number() ? itos((int64_t)std::round(idle.as_number()))+
						" s idle, " : ss_())+itos(marks)+
						(marks == 1 ? " mark, " : " marks, ")+itos(errors)+
						(errors == 1 ? " error" : " errors")+(rec_live(it->first) ?
						" (live)" : "")+(h.get("os").is_string() ||
						h.get("renderer").is_string() ? "; "+jstr(h, "platform")+", "+
						rec_client_text(h) : ss_()));
				for(const char *k : {"platform", "input"})
					if(!jstr(h, k).empty())
						o.set(k, jstr(h, k));
				o.set("bytes", it->second);
				out.append(o);
			}
			json::Value r = json::object();
			r.set("sessions", out);
			r.set("store", "a game keeps "+itos(rec_cap() >> 10)+" KiB of these "
					"at most, the oldest dropped first, 7 days at most");
			return r.stringify();
		}
		const int64_t id = (int64_t)sv.as_number();
		ss_ hs;
		if(!st->get(rec_key("h", id), hs)){
			failed = true;
			return "No session "+itos(id)+" (get_session with none lists them)";
		}
		const double since = tv.is_number() ? tv.as_number() : -1;
		json::Value rows = json::array();
		static const size_t MAX_ROWS = 300, MAX_PICTURES = 4,
				MAX_TEXT = 60000;
		size_t text = 0;
		double more = -1;
		for(const ss_ &k : st->list(rec_key("r", id)+"/")){
			ss_ chunk;
			st->get(k, chunk);
			std::istringstream is(chunk);
			for(ss_ line; more < 0 && std::getline(is, line);){
				json::Value row = json::load_string(line.c_str());
				if(!row.is_object() || (!kinds.empty() &&
						!kinds.count(jstr(row, "kind"))) ||
						(since >= 0 && row.get("t").as_number() < since))
					continue;
				if(rows.size() >= MAX_ROWS || text + line.size() > MAX_TEXT){
					more = row.get("t").as_number();
					break;
				}
				const json::Value &pk = row.get("picture");
				if(jstr(row, "kind") == "mark" && pk.is_number()){
					ss_ png;
					if(m_mcp_pngs.size() < MAX_PICTURES && st->get(rec_key("p",
							id)+"/"+itos((int64_t)pk.as_number()), png)){
						m_mcp_pngs.push_back(png);
						row.set("image", (int64_t)m_mcp_pngs.size());
					} else {
						row.set("image", "not in this answer (4 a call: since "
								"its t for it)");
					}
				}
				text += line.size();
				rows.append(row);
			}
		}
		json::Value r = json::object();
		r.set("session", id);
		r.set("head", json::load_string(hs.c_str()));
		r.set("rows", rows);
		if(more >= 0)
			r.set("more", "rows from t "+ftos1(more)+" on: call again with that "
					"since");
		if(!m_mcp_pngs.empty())
			r.set("images", "a mark's image n is the answer's n-th picture after "
					"this text");
		return r.stringify();
	}

	// One round's tick (the default's or a session's, entered); a
	// session's has no copies or start of its own to write
	// simplified: each session runs its round with a tick's whole budget
	// (MAX_SESSIONS of them at most), not a share of one
	void Module::tick_round(std::deque<Write> &writes)
	{
		m_scan_gen++; // [KIT_ENT_PERF] (packets, edits between ticks)
		pause_tick(); // [KIT_PAUSE_ALONE]
		for(auto &w : m_worlds){
			WorldScope ws(m_w, &w.second);
			sky_relight_tick();
			hm_sections_tick();
		}
		// [KIT_CARRY_ATTACH]
		attach_tick();
		if(!m_active)
			flush_copies();
		// Writes into the start, made as their sections load: Running,
		// kept past the round's Stop
		for(size_t n = m_active ? 0 : m_start_writes.size(); n > 0; n--){
			Write w = m_start_writes.front();
			m_start_writes.pop_front();
			w.origin = 'k';
			if(!set_voxel(w))
				m_start_writes.push_back(w);
		}
		save_marks();
		// [KIT] stage 4h: the bodies step Stopped too, first, out of the
		// tick's budget
		const int64_t budget = m_box ? m_box->budget() / SLICE_DIV *
				TICK_SLICES : 0;
		int64_t spent;
		{ PhaseTimer t(*this, PH_SYNC); sync_motions(); }
		{ PhaseTimer t(*this, PH_BODIES); spent = step_bodies(budget); }
		{ PhaseTimer t(*this, PH_MINDS); spent += minds_tick(budget - spent); } // [KIT_CREATURES_8A]
		{ PhaseTimer t(*this, PH_DRIVES); spent += step_drives(budget - spent); }
		m_meter.spent += spent;
		m_meter.budget = budget;
		{ PhaseTimer t(*this, PH_FOG); fog_tick(); } // [KIT_RTS]
		{ PhaseTimer t(*this, PH_TRACKS); send_tracks(); }
		free_bodies_tick();
		own_tick(); // [KIT_AIRSHIPS]
		if(m_session.running)
			radars_tick();
		send_controls();
		send_player_params();
		send_ui_links();
		music_tick();
		voice_tick(); // [VOICE_CHAT]
		env_tick();
		lobby_out_tick();
		rec_round(); // [KIT_PLAYTEST_REC]
		whole_tick(); // [WEB_LOAD_TIDY]
		// simplified: the world's actions looked for once a second, not
		// as the instances and their parameters change; a change hook is
		// the upgrade if a world of thousands makes the scan a cost
		if(interface::os::time_us() - m_actions_at > 1000000){
			m_actions_at = interface::os::time_us();
			send_actions(-1);
		}
		if(!m_session.running){
			m_projectiles.clear(); // [KIT_TOOLS_2]
			m_fire_at.clear(); // [KIT_ENT_PERF]
			// Stopped: components do not run. A write routed to one is
			// made by no one
			for(const Write &w : writes)
				log_i(MODULE, "A write routed to (%i,%i,%i) by %s: the server "
						"is Stopped, its component does not run", w.p.getX(),
						w.p.getY(), w.p.getZ(), cs(w.by));
			save_runtime();
			save_authored();
			send_debug();
			return;
		}
		for(size_t n = m_pending_voxels.size(); n > 0; n--){
			Write w = m_pending_voxels.front();
			m_pending_voxels.pop_front();
			if(!set_voxel(w))
				m_pending_voxels.push_back(w);
		}
		// Writes routed to owned voxels: to the owner's on_voxel
		for(const Write &w : writes){
			bool owned = false;
			for(auto &p : m_entities){
				Entity &e = p.second;
				if(!e.has_pos || scene_of(e) != w.scene)
					continue;
				const auto cells = owned_cells(e);
				if(std::find(cells.begin(), cells.end(), w.p) == cells.end())
					continue;
				for(size_t i = 0; i < e.comps.size(); i++){
					if(!m_types[e.comps[i].type].owns_voxel)
						continue;
					owned = true;
					Run r;
					r.entity = e.id;
					r.comp = i;
					r.handler = "on_voxel";
					r.args.append(w.voxel);
					r.by = norm_by(w.by);
					r.args.append(r.by);
					queue_run(r);
				}
			}
			if(!owned)
				log_w(MODULE, "A write routed to (%i,%i,%i), which no entity "
						"owns now", w.p.getX(), w.p.getY(), w.p.getZ());
		}
		run_timers();
		// [KIT_TOOLS_2] reloads due, projectiles in flight
		reloads_tick();
		{ PhaseTimer t(*this, PH_SHOTS); projectiles_tick(); }
		actions_held();
		check_zones();
		check_regions();
		// The queue, in order, within the tick's budget
		const int64_t steps = spent;
		PhaseTimer queue_t(*this, PH_QUEUE);
		const std::set<ss_> maps_out = m_queue.empty() ? std::set<ss_>() :
				left_out_maps();
		while(!m_queue.empty() && spent < budget && m_box){
			const Run r = m_queue.front();
			m_queue.pop_front();
			m_of_report = r.of_report || r.handler == "on_report";
			if(!left_out(r.entity, maps_out))
				spent += run(r);
		}
		m_of_report = false;
		m_meter.spent += spent - steps;
		if(!m_queue.empty())
			log_v(MODULE, "%zu runs wait for the next tick", m_queue.size());
		else if(!m_kits_due.empty())
			kits_due();
		// [KIT_JOIN_ORIGIN_POSITION] the joins' runs done: placed
		if(m_queue.empty())
			for(auto &p : m_peers)
				p.second.spawning = p.second.joining = false;
		// [KIT_RTS] a team joined or left in them: the fog's filter at once
		if(m_fog_due.count(m_active)){
			PhaseTimer t(*this, PH_FOG);
			fog_tick();
		}
		// simplified: the runtime row is written after each tick that
		// changed it; a write per interval is the upgrade if a busy world
		// makes it a cost
		save_runtime();
		save_authored();
		save_marks();
		send_debug();
		send_costs(budget);
	}

	void Module::send_costs(int64_t tick_budget)
	{
		const int64_t now = interface::os::time_us();
		if(!m_cost_since)
			m_cost_since = now;
		m_cost_budget += tick_budget;
		if(now - m_cost_since < COST_WINDOW_US)
			return;
		const double whole = (double)std::max<int64_t>(1, m_cost_budget);
		m_cost_since = now;
		m_cost_budget = 0;
		json::Value ents = json::object(), types = json::object();
		std::map<ss_, std::pair<double, int>> by_type;
		for(auto &p : m_entities){
			double sum = 0;
			for(Instance &in : p.second.comps){
				const double pct = 100.0 * in.spent / whole;
				in.spent = 0;
				sum += pct;
				auto &bt = by_type[in.type];
				bt.first += pct;
				bt.second++;
			}
			if(sum > 0)
				ents.set(itos(p.first), std::round(sum * 1000) / 1000);
		}
		for(auto &t : by_type)
			types.set(t.first, std::round(t.second.first / t.second.second *
					1000) / 1000);
		m_costs = json::object();
		m_costs.set("entities", ents);
		m_costs.set("types", types);
		const ss_ data = m_costs.stringify();
		for(auto &p : m_peers){
			if(!p.second.editing)
				continue;
			network::send(m_server, p.first, "kit:costs", data);
		}
	}

	// [KIT_BODY_VARS] The state's `vars` the body's own (a step's change to them
	// undone; none: no key), state_json with it
	void Module::with_vars(Body &b)
	{
		if(!b.state.is_object() || (!b.vars.size() &&
				b.state.get("vars").is_undefined()))
			return;
		if(b.vars.size())
			b.state.set("vars", b.vars.deepcopy());
		else
			b.state.del_key("vars");
		b.state_json = json_exact(b.state);
	}

	// A movement type: its file's `movement` and a step
	bool Module::is_movement(const ss_ &type)
	{
		ss_ why;
		if(type.empty() || !load_type(type, why))
			return false;
		const Type &t = m_types[type];
		return t.decl.get("movement").is_object() && t.handlers.count("step");
	}

	// [KIT_PLANE] stage 4: a movement just put, stepped as a body starts: a batch
	// of inputs (forward, right, a jump) in an empty world, its root instance's
	// parameters. false and why when a step is past box.c's cap ("too slow") or
	// the batch past its budget; another error is the step's own (its body's in
	// play)
	// simplified: an empty world; a step slow only with much round it is stopped
	// in play (step_bodies)
	bool Module::steps_tried(const ss_ &name, ss_ &why)
	{
		ss_ o = "Sreturn {type=";
		lua_lit(json::Value(name), o);
		o += ",params=";
		lua_lit(params_of(name, root_instance(name)), o);
		o += ",state={pos={0,0,0},yaw=0},dt=1/60,sub=1,inputs={";
		for(int i = 0; i < BATCH; i++)
			o += ss_("{f=1,r=")+(i % 2 ? "1" : "0")+",yaw=0,jump="+(i == 4 ? "1" : "0")+
					",go=0,tx=0,ty=0,tz=0,speed=1},";
		o += "},world={}}";
		ss_ answer, err;
		bool runaway = false;
		if(box_call(o, answer, err, &runaway) ||
				(!runaway && err.find("too slow") == ss_::npos))
			return true;
		why = runaway ? "too slow: a batch of its steps past the box's budget" : err;
		return false;
	}

	// A value an edit or c:set_param sets: check_param's, and [KIT_PLANE] for
	// choices_from "movements" (kit/controls' movement) "none" or a type stepping
	// players (not a creature's, not a course's). Not checked at a load: a movement
	// gone would refuse the whole composition (the players then stand)
	ss_ Module::check_set_param(const json::Value &decl, const json::Value &v)
	{
		const ss_ bad = check_param(decl, v);
		if(!bad.empty() || jstr(decl, "choices_from") != "movements" ||
				v.as_string() == "none")
			return bad;
		const ss_ t = v.as_string();
		if(!is_movement(t))
			return "none or a movement (a type with `movement` and a step), not \""+
					t.substr(0, 64)+"\"";
		const json::Value &md = m_types[t].decl.get("movement");
		if(md.get("steered").is_true() || md.get("timed").is_true())
			return "a players' movement ("+t+" steps creatures or a course)";
		return "";
	}

	// [KIT_COMPONENTS] An entity's one movement (nullptr: none)
	const Instance* Module::movement_on(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(is_movement(in.type))
				return &in;
		return nullptr;
	}

	// [KIT_VEHICLE_MOVEMENTS] What a seat drives: the nearest of it and what it is
	// under with a movement, not a course's (nullptr: none)
	Entity* Module::vehicle_of(const Entity &seat)
	{
		auto it = m_entities.find(seat.id);
		for(int depth = 0; it != m_entities.end() && depth <= MAX_NEST + 2; depth++){
			if(const Instance *mv = movement_on(it->second))
				return m_types[mv->type].decl.get("movement").get("timed").is_true() ?
						nullptr : &it->second;
			it = m_entities.find(it->second.parent);
		}
		return nullptr;
	}

	// [KIT_SCENE_TREE] Where a scene's game-wide types are looked up: the
	// scene, each scene it is under (the nearest first), the app root (1)
	// last; "" or no such scene: the root alone
	sv_<uint64_t> Module::scene_chain(const ss_ &scene)
	{
		sv_<uint64_t> out;
		uint64_t id = scene_id(scene);
		for(int i = 0; id > 1 && i < 64; i++){
			auto it = m_entities.find(id);
			if(it == m_entities.end())
				break;
			if(it->second.kind == "scene")
				out.push_back(id);
			id = it->second.parent;
		}
		out.push_back(1);
		return out;
	}

	// [KIT_SCENE_TREE] The nearest instance of a type to a scene (kit/controls,
	// a movement's, kit/game_rules, a builder's root type): on an entity right
	// under the scene with no position (placed "on": "scene"), else under each
	// scene it is under, the app root's last; the first of them there.
	// nullptr: none. holder, comp: its entity and index
	const Instance* Module::scene_instance(const ss_ &type, const ss_ &scene,
			uint64_t *holder, size_t *comp)
	{
		// The nearest level first, each in id order
		for(uint64_t h : scene_chain(scene))
			for(uint64_t c : scene_loose(h)){
				auto it = m_entities.find(c);
				if(it == m_entities.end() || !it->second.kind.empty())
					continue;
				const Entity &e = it->second;
				for(size_t i = 0; i < e.comps.size(); i++)
					if(e.comps[i].type == type){
						if(holder)
							*holder = c;
						if(comp)
							*comp = i;
						return &e.comps[i];
					}
			}
		return nullptr;
	}

	// An instance's parameters over its type's defaults (nullptr: the
	// defaults), as the client gets them (JSON's own precision), so both
	// sides step with the same
	json::Value Module::params_of(const ss_ &type, const Instance *in)
	{
		json::Value out = json::object();
		const json::Value &pd = m_types[type].decl.get("params");
		if(pd.is_object())
			for(json::Iterator it(pd); it; ++it){
				const json::Value &v = in ? in->params.get(it.key()) :
						json::Value();
				out.set(it.key(), v.is_undefined() ? (*it).get("default") : v);
			}
		return json::load_string(out.stringify().c_str());
	}

	// [KIT_SCENE_TREE] scene's: its nearest kit/controls ("": the root's)
	// ([KIT_PLAYER_PARAMS] c:set_param's over its row's, everyone's and the
	// player's own)
	json::Value Module::controls_params(const ss_ &scene, uint64_t player)
	{
		ss_ why;
		if(!load_type("kit/controls", why))
			return json::object();
		uint64_t holder = 0;
		json::Value p = params_of("kit/controls", scene_instance("kit/controls",
				scene, &holder));
		play_over(p, holder, "kit/controls", player);
		return p;
	}

	// [KIT_PLANE] The plane's depth in a scene: the cell's middle (a whole z) of
	// the spawn, the last placed spawn type there that puts players (as a joining
	// player ends on the last placed), else the World's spawn. kit/controls'
	// plane "vertical" holds the bodies there (move.lua's W:hold, both sides); the
	// editor's front view places there.
	// simplified: one plane a scene; a team's pad at another depth has its players
	// put onto this one (zones of their own are [KIT_PLANE]'s later stage)
	// [KIT_TOP_DOWN] k: the axis (1: a level plane's y, the spawn cell's middle)
	double Module::plane_depth(const ss_ &scene, int k)
	{
		uint64_t best = 0;
		double z = 0;
		for(auto &p : m_entities){
			const Entity &e = p.second;
			ss_ es;
			if(p.first < best || !e.has_pos || !scene_of(e, &es) || es != scene)
				continue;
			for(const Instance &in : e.comps){
				const Type &t = m_types[in.type];
				if(t.spawn && (t.spawn_param.empty() ||
						in.params.get(t.spawn_param).is_true())){
					double w[3];
					world_of(e, w);
					best = p.first, z = w[k];
				}
			}
		}
		if(!best){
			double s[3];
			scene_spawn(scene, s[0], s[1], s[2]);
			z = s[k];
		}
		return std::floor(z + 0.5);
	}

	// The movement a body has: its seat's, else the controls' choice
	// ([KIT_PLAYER_PARAMS] player: their entity, their own parameters over)
	void Module::body_movement(Body &b, ss_ &type, json::Value &params,
			const ss_ &scene, uint64_t player)
	{
		body_movement_of(b, type, params, scene, player);
		// [KIT_ENVIRONMENT] the scene's gravity, times the movement's own
		const json::Value &g = params.get("gravity");
		const double f = env_gravity(scene);
		if(g.is_number() && f != 1)
			params.set("gravity", g.as_number() * f);
	}

	// [KIT_SCENE_TREE] A scene with no ground (its World "none":
	// [KIT_NO_WORLD]) and no spawner of players in it: a menu's or a hub's.
	// Its players are held where they are (no movement, as kit/controls'
	// "none"), not dropped into a fall that meets nothing; a spawner (a
	// level of polygons or objects) walks them as ever
	bool Module::scene_holds(const ss_ &scene)
	{
		const World *w = world_named(scene);
		if(!w || !w->world_scene || !w->wp.none())
			return false;
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos || !e.kind.empty())
				continue;
			bool spawns = false;
			for(const Instance &in : e.comps){
				const Type &t = m_types[in.type];
				spawns = spawns || (t.spawn && (t.spawn_param.empty() ||
						in.params.get(t.spawn_param).is_true()));
			}
			ss_ es;
			if(spawns && scene_of(e, &es) && es == scene)
				return false;
		}
		return true;
	}

	void Module::body_movement_of(Body &b, ss_ &type, json::Value &params,
			const ss_ &scene, uint64_t player)
	{
		// [KIT_TABLE_IN_WORLD] a chair's: none
		if(b.chair){
			type = "";
			params = json::object();
			return;
		}
		// [KIT_VEHICLE_MOVEMENTS] the vehicle's, a seat's or what it is on; play's
		// parameters over its own
		if(b.seat)
			if(Entity *v = vehicle_of(b.seat)){
				const Instance *in = movement_on(*v);
				type = in->type;
				ss_ sc;
				scene_of(*v, &sc);
				params = move_params(*v, *in, sc, false, player);
				b.ride = m_drives.count(v->id) ? v->id : 0;
				return;
			}
		b.ride = 0;
		// [KIT_SCENE_TREE] the nearest kit/controls' movement, its parameters
		// the nearest copy's of it ([KIT_RTS] none for a camera "rts";
		// [KIT_NO_BODY] body false the same: a camera alone)
		const json::Value cp = controls_params(scene, player);
		b.camera = jstr(cp, "camera") == "rts" || cp.get("body").is_false();
		type = scene_holds(scene) || b.camera ? ss_() :
				jstr(cp, "movement", "kit/walker");
		if(!is_movement(type)){
			type = "";
			params = json::object();
			return;
		}
		uint64_t holder = 0;
		params = params_of(type, scene_instance(type, scene, &holder));
		// [KIT_PLAYER_PARAMS] c:set_param's on the nearest copy: everyone's,
		// the player's own (kit/walker's gravity); the client predicts with
		// these ("kit:controls"' move.params), so both sides step alike
		play_over(params, holder, type, player);
		// [KIT_CTF] c:speed's factor (a seat's movement is the vehicle's own)
		const json::Value &sp = params.get("speed");
		if(b.speed != 1 && sp.is_number())
			params.set("speed", sp.as_number() * b.speed);
		params = json::load_string(params.stringify().c_str());
	}

	// The voxels' friction and surface ([KIT] stage 4g's properties: Kit's
	// set's and the builders' types), those other than friction 1 and no
	// surface
	json::Value Module::voxel_extra()
	{
		json::Value out = json::object();
		for(auto &r : m_registered){
			const world::Material &m = r.second;
			if(m.friction == 1 && m.surface.empty())
				continue;
			json::Value e = json::object();
			e.set("friction", m.friction);
			if(!m.surface.empty())
				e.set("surface", m.surface);
			out.set(r.first, e);
		}
		return out;
	}

	// What a peer's client controls with: the camera, the pointer, the
	// effects and the signals for them, the movement (its source, its
	// parameters, its body) and the seat
	json::Value Module::controls_for(size_t peer)
	{
		WorldScope ws(m_w, world_of_peer(peer));
		json::Value c = json::object();
		const Peer &pe = m_peers[peer];
		// [KIT_SCENE_TREE] their scene's nearest kit/controls
		// ([KIT_PLAYER_PARAMS] their own parameters over: their camera alone)
		json::Value p = controls_params(pe.scene, pe.player);
		// [KIT_TABLE_IN_WORLD] in a chair: its table framed whatever the game's
		// camera is, from the chair's side, the pointer a cursor, by kit/controls'
		// own frame (its blend, its margin; the player's own target of its input
		// frame over the table)
		auto bi = m_bodies.find(peer);
		uint64_t chair_view = 0;
		if(bi != m_bodies.end() && bi->second.chair){
			const uint64_t seat = bi->second.seat;
			double pitch = 45, w[3];
			chair_view = chair_frame(seat, &pitch);
			json::Value ch = json::object();
			c.set("seat", (int64_t)seat);
			if(chair_view){
				Turn wq;
				world_of(m_entities[seat], w, &wq);
				p = p.deepcopy();
				p.set("camera", ss_("top_down"));
				p.set("pointer", ss_("cursor"));
				p.set("frame", (int64_t)chair_view);
				p.set("frame_turn", false);
				p.set("ortho", false);
				p.set("angle", pitch);
				p.set("yaw", wq.yaw());
				ch.set("frame", (int64_t)chair_view);
			}
			if(const uint64_t t = table_of(seat))
				ch.set("at", (int64_t)t);
			c.set("chair", ch);
		}
		c.set("params", p);
		// The signals' state, those for everyone and this player's
		const Instance *ci = scene_instance("kit/controls", pe.scene);
		json::Value sig = json::object();
		if(ci && ci->state.is_object())
			for(json::Iterator it(ci->state); it; ++it){
				const ss_ by = jstr(*it, "by");
				if(jstr(p, "to") == "player" && !by.empty() && by != pe.name)
					continue;
				if(chair_view && it.key() == "camera")
					continue;
				if(chair_view && it.key() == "frame"){
					const ss_ me = itos(pe.player);
					const json::Value &own = (*it).get("targets").get(me);
					json::Value f = (*it).deepcopy(), t = json::object();
					if(!own.is_undefined())
						t.set(me, own);
					f.set("targets", t);
					sig.set(it.key(), f);
					continue;
				}
				sig.set(it.key(), *it);
			}
		c.set("signals", sig);
		// [KIT_RTS] the name of their team (kit/unit's team), "" none
		if(const uint64_t tm = team_of_player(pe.player))
			c.set("team", team_name(tm));
		// [KIT_RTS] under fog of war (its scene's kit/game_rules' fog, in a team,
		// not in the tools): the client darkens what its team's units do not see
		auto fpi = m_fog_peers.find(peer);
		if(fpi != m_fog_peers.end() && fpi->second.fogged &&
				!fpi->second.team.empty())
			c.set("fog", true);
		if(bi != m_bodies.end() && !bi->second.type.empty()){
			Body &b = bi->second;
			json::Value m = json::object();
			m.set("type", b.type);
			m.set("src", m_sources[b.type]);
			m.set("params", b.params);
			m.set("decl", m_types[b.type].decl.get("movement"));
			// [KIT_MOVE_DRAW] c:speed's factor: the prediction's i.speed
			m.set("speed", b.speed);
			c.set("move", m);
			c.set("seat", (int64_t)b.seat);
			// [KIT_PLANE] the z it is held at, the client predicting as the box steps
			if(!std::isnan(b.plane_z))
				c.set("plane", b.plane_z);
			if(!std::isnan(b.plane_z) && b.plane_h)
				c.set("horizontal", true);
			// [KIT_VEHICLE_MOVEMENTS] a steered vehicle ridden: its inputs, no steps
			if(b.ride)
				c.set("ride", (int64_t)b.ride);
			if(b.seat)
				if(Entity *v = vehicle_of(b.seat))
					c.set("vehicle", (int64_t)v->id);
		}
		// [KIT_VEHICLE_MOVEMENTS] the steered ones that are no free object (a
		// turret, a car on a deck): {id, links}, moved by the clients as objects are
		json::Value steered = json::array();
		for(auto &d : m_drives){
			auto ei = m_entities.find(d.first);
			if(m_free_objects.count(d.first) || ei == m_entities.end() ||
					d.second.scene != pe.scene || fog_hides(peer, d.first))
				continue;
			json::Value r = json::array();
			r.append((int64_t)d.first);
			r.append(links_of(ei->second));
			steered.append(r);
		}
		if(steered.size())
			c.set("steered", steered);
		c.set("voxels", voxel_extra());
		// [KIT_FREE_PREFAB] the free objects in its scene
		auto psi = m_host.scenes.find(pe.scene);
		json::Value objs = json::array();
		for(auto &f : m_free_objects){
			if(psi == m_host.scenes.end() || f.second.ref != psi->second ||
					fog_hides(peer, f.first))
				continue;
			json::Value r = json::array();
			r.append(f.second.boxes); // [KIT_AIRSHIPS] its boxes' name
			for(int k = 0; k < 6; k++)
				r.append(f.second.place[k]);
			r.append((int64_t)f.first);
			// [KIT_MOVING_OBJECTS] the node a client moves, what moves it
			r.append((int64_t)f.second.node);
			auto ei = m_entities.find(f.first);
			if(ei != m_entities.end())
				r.append(links_of(ei->second));
			objs.append(r);
		}
		if(objs.size())
			c.set("objects", objs);
		// (the peer's scene's own heightmap: [KIT_SCENE_PACKAGES] a track's
		// scene has one too)
		if(m_w->world_scene && m_w->wp.heightmap() && m_w == world_named(pe.scene))
			heightmap::access(m_server, [&](heightmap::Interface *ih){
				heightmap::Instance *map = ih->get_instance(m_w->world_scene);
				if(!map)
					return;
				json::Value hm = json::array();
				hm.append(map->samples_x());
				hm.append(map->samples_z());
				// [KIT_HM_ORIGIN] its sample (0, 0)'s world cell
				hm.append(hm_ox(map));
				hm.append(hm_oz(map));
				c.set("hm", hm);
			});
		// [KIT_NO_WORLD] no ground: the client's cells not loaded are air
		const World *pw = world_named(pe.scene);
		if(pw && pw->world_scene && pw->wp.none())
			c.set("void", true);
		// [KIT_PAUSE_ALONE] the scene paused: the prediction steps nothing
		if(paused(pe.scene) && !pe.editing)
			c.set("paused", true);
		return c;
	}

	bool Module::any_moving()
	{
		for(auto &f : m_free_objects){
			auto it = m_entities.find(f.first);
			if(it != m_entities.end() && moves(it->second))
				return true;
		}
		return false;
	}

	void Module::send_controls()
	{
		if(!m_host.controls)
			return;
		for(auto &p : m_peers){
			if(!p.second.player)
				continue;
			const ss_ s = controls_for(p.first).stringify();
			ss_ &sent = m_controls_sent[p.first];
			// [KIT_MOVING_OBJECTS] The shared time, with the rows and then once a
			// second while something moves: all a client needs to place what moves
			int64_t &clock_at = m_clock_sent[p.first];
			const int64_t real = interface::os::time_us();
			if(s != sent || (real - clock_at >= 1000000 && any_moving())){
				clock_at = real;
				char clk[64];
				// ([KIT_PAUSE_ALONE] its scene's, at rate 0 while paused)
				const ss_ &sn = p.second.scene;
				snprintf(clk, sizeof clk, "%.0f %.9g", motion_t(sn) * 1000,
						paused(sn) ? 0.0 : interface::os::game_rate());
				network::send(m_server, p.first, "kit:clock", clk);
			}
			if(s == sent)
				continue;
			sent = s;
			network::access(m_server, [&](network::Interface *inetwork){
				// [KIT_FREE_PREFAB] the boxes of a model it has not got
				auto psi = m_host.scenes.find(p.second.scene);
				std::set<ss_> &got = m_boxes_sent[p.first];
				for(auto &f : m_free_objects){
					const ss_ &name = f.second.boxes;
					if(psi == m_host.scenes.end() || f.second.ref != psi->second ||
							!got.insert(name).second)
						continue;
					json::Value b = json::array();
					for(float v : m_free_boxes[name])
						b.append((double)v);
					inetwork->send(p.first, "kit:object_boxes",
							name+" "+b.stringify());
				}
				inetwork->send(p.first, "kit:controls", s);
			});
		}
	}

	// [KIT_PLAYER_PARAMS] Each player's client told the UI fields that play's
	// parameters change for them (c:set_param's, everyone's and their own):
	// "kit:pparams" {"ui": {"<entity>": {field: value}}}, a UI type's `ui`
	// fields that are "param:<name>" (its first UI component's, as show_of()
	// has it), sent as it changes; ui.lua draws them over the show's.
	// simplified: the top level of `ui` alone ("param:" in its `when` stays the
	// row's); a client part's e.params (client_params) stay the rows'
	void Module::send_player_params()
	{
		for(auto &p : m_peers){
			Peer &pe = p.second;
			if(!pe.player || (m_play_params.empty() && m_player_params.empty() &&
					pe.pparams_sent.empty()))
				continue;
			std::set<uint64_t> ids;
			for(auto &pp : m_play_params)
				ids.insert(pp.first);
			auto mi = m_player_params.find(pe.player);
			if(mi != m_player_params.end())
				for(auto &v : mi->second.vals)
					ids.insert(v.first);
			json::Value ui = json::object();
			for(uint64_t id : ids){
				auto ei = m_entities.find(id);
				if(ei == m_entities.end())
					continue;
				for(const Instance &in : ei->second.comps){
					const json::Value &d = m_types[in.type].decl.get("ui");
					if(!d.is_object())
						continue;
					json::Value over = json::object(), out = json::object();
					play_over(over, id, in.type, pe.player);
					for(json::Iterator it(d); it; ++it)
						if((*it).is_string() &&
								(*it).as_string().compare(0, 6, "param:") == 0 &&
								!over.get((*it).as_string().substr(6)).is_undefined())
							out.set(it.key(), over.get((*it).as_string().substr(6)));
					if(out.size())
						ui.set(itos(id), out);
					break;
				}
			}
			const ss_ s = ui.size() ? ui.stringify() : ss_();
			if(s == pe.pparams_sent)
				continue;
			pe.pparams_sent = s;
			log_i(MODULE, "%s's own UI parameters: %s", cs(pe.name),
					s.empty() ? "none" : cs(s));
			json::Value m = json::object();
			m.set("ui", ui);
			network::send(m_server, p.first, "kit:pparams", m.stringify());
		}
	}

	// [KIT_UI_PRESS_LOCAL] What a press of each kit/ui_button (or cover) on a
	// player's screen does that their own client can do at once: "kit:ui_links"
	// {"<button>": [[output, to, what, input]...]}, sent as it changes, {} out
	// of play. what: "ui" (one of Kit's UI elements of `to` "player", and
	// `closes` as such a hide: with `at_once` alone, as it tells the client what
	// the button leads to; a cover's `tap_closes` without it, every tap on it
	// the same), else the type whose client part has on_input. Told only of the
	// buttons they see and of targets in their scene no fog hides, by their
	// ids: a to_name link's, a kit/gate's further on, and every other target's
	// effect is the server's alone. The buttons with any are looked for after
	// each edit (commit()) and once a second (as music_tick()'s: what a type
	// links or changes in play may be told that late), what a peer sees of them
	// each tick, and a peer's made only as either changes
	void Module::send_ui_links()
	{
		UiPresses &ps = m_ui_presses[m_active];
		const int64_t now = interface::os::time_us();
		if(!m_session.running){
			ps.scanned = 0;
		} else if(now - ps.scanned > 1000000){
			ps.scanned = now;
			sv_<UiPress> l;
			ss_ said;
			for(auto &e : m_entities)
				for(const Instance &in : e.second.comps)
					if(in.type == "kit/ui_button" || in.type == "kit/ui_panel")
						ui_press_of(e.second, in, l, said);
			if(said != ps.said){
				ps.said = said;
				ps.gen++;
				ps.l.swap(l);
			}
		}
		for(auto &p : m_peers){
			Peer &pe = p.second;
			if(!pe.player)
				continue;
			// (what is told, a character for each button and link)
			ss_ sees;
			auto here = [&](bool root, const ss_ &scene){
				return root || scene == pe.scene;
			};
			if(m_session.running && !pe.editing)
				for(const UiPress &b : ps.l){
					auto ei = m_entities.find(b.id);
					const bool on = ei != m_entities.end() &&
							here(b.root, b.scene) && ui_visible(b.id, pe.player) &&
							table_hears(p.first, ei->second);
					sees += on ? 'b' : '-';
					for(const UiPress::To &t : b.to)
						if(on)
							sees += here(t.root, t.scene) &&
									!fog_hides(p.first, t.id) ? 't' : '-';
				}
			const ss_ key = sees.find('t') == ss_::npos ? ss_() :
					itos(m_active)+" "+itos(ps.gen)+sees;
			if(key == pe.ui_links_sent)
				continue;
			pe.ui_links_sent = key;
			json::Value j = json::object();
			size_t at = 0;
			for(const UiPress &b : ps.l){
				if(key.empty() || sees[at++] != 'b')
					continue;
				json::Value l = json::array();
				for(const UiPress::To &t : b.to)
					if(sees[at++] == 't')
						l.append(t.said);
				if(l.size())
					j.set(itos(b.id), l);
			}
			network::send(m_server, p.first, "kit:ui_links", j.stringify());
		}
	}

	// A button's or a cover's own of send_ui_links(), if it has any, and as text
	void Module::ui_press_of(const Entity &e, const Instance &in, sv_<UiPress> &l,
			ss_ &said)
	{
		const bool cover = in.type == "kit/ui_panel";
		if(!in.disabled.empty() || (cover ? ui_kind(in) != "cover" :
				!jstr(in.params, "action").empty()))
			return;
		const bool at_once = in.params.get("at_once").is_true();
		UiPress b;
		b.id = e.id;
		b.root = root_ui(e);
		scene_of(e, &b.scene);
		auto add = [&](const ss_ &output, const Entity &to, const ss_ &what,
				const ss_ &input){
			UiPress::To t;
			t.id = to.id;
			t.root = root_ui(to);
			scene_of(to, &t.scene);
			t.said = json::array();
			t.said.append(output);
			t.said.append((int64_t)to.id);
			t.said.append(what);
			t.said.append(input);
			b.to.push_back(t);
			said += itos(b.id)+(b.root ? "/" : b.scene)+t.said.stringify()+
					(t.root ? "/" : t.scene)+"\n";
		};
		auto own_ui = [&](const Instance &t){
			return at_once && t.type.compare(0, 7, "kit/ui_") == 0 &&
					jstr(t.params, "to") == "player";
		};
		for(const Link &k : in.links){
			auto ti = m_entities.find(k.to);
			if(!k.name.empty() || ti == m_entities.end())
				continue;
			for(const Instance &t : ti->second.comps){
				const Type &tt = m_types[t.type];
				if(!t.disabled.empty() || !tt.inputs.count(k.input))
					continue;
				if(own_ui(t) && (k.input == "show" || k.input == "hide" ||
						k.input == "toggle"))
					add(k.output, ti->second, "ui", k.input);
				else if(tt.client_input)
					add(k.output, ti->second, t.type, k.input);
			}
		}
		if(cover && in.params.get("tap_closes").is_true() &&
				jstr(in.params, "to") == "player")
			add("pressed", e, "ui", "hide");
		auto pi = m_entities.find(cover ? 0 : panel_of(e));
		if(in.params.get("closes").is_true() && pi != m_entities.end())
			for(const Instance &t : pi->second.comps)
				if(t.type == "kit/ui_panel" && own_ui(t))
					add("pressed", pi->second, "ui", "hide");
		if(!b.to.empty())
			l.push_back(b);
	}

	const Instance* Module::music_of(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(in.type == "kit/music")
				return &in;
		return nullptr;
	}

	// A kit/music's state for a player: their own entry ("player:<id>")
	// over everyone's
	const json::Value& Module::music_state(const Instance &in, const char *own,
			const char *all, uint64_t player)
	{
		const json::Value &o = in.state.get(own);
		if(o.is_object()){
			const json::Value &v = o.get("player:"+itos(player));
			if(!v.is_undefined() && !v.is_null())
				return v;
		}
		return in.state.get(all);
	}

	// The kit/music on for a peer (0: none): the highest priority, then a
	// scene's over the root's, then the lowest id
	uint64_t Module::music_for(const Peer &p, const MusicSession &ms)
	{
		uint64_t best = 0;
		double best_pri = 0;
		bool best_own = false;
		for(uint64_t id : ms.ids){
			auto it = m_entities.find(id);
			if(it == m_entities.end())
				continue;
			const Instance *in = music_of(it->second);
			if(!in || !music_state(*in, "on", "playing", p.player).is_true() ||
					jstr(in->params, "song").empty())
				continue;
			ss_ scene;
			scene_of(it->second, &scene);
			const bool own = !scene.empty();
			if(own && scene != p.scene)
				continue;
			const double pri = row_num(in->params, "priority");
			if(!best || pri > best_pri || (pri == best_pri && own && !best_own)){
				best = id;
				best_pri = pri;
				best_own = own;
			}
		}
		return best;
	}

	void Module::voice_tick()
	{
		const int64_t now = interface::os::time_us();
		int64_t &at = m_voice_at[m_active];
		if(now - at < 100000)
			return;
		at = now;
		sv_<voice::Place> places;
		std::map<ss_, json::Value> rules;
		for(auto &pp : m_peers){
			const Peer &p = pp.second;
			if(p.still || p.name.empty() || !p.account.empty())
				continue;
			auto ri = rules.find(p.scene);
			if(ri == rules.end())
				ri = rules.emplace(p.scene, game_rules(p.scene)).first;
			voice::Place v;
			v.peer = pp.first;
			v.name = p.name;
			v.room = itos(m_active)+"/"+p.scene;
			for(int k = 0; k < 3; k++)
				v.pos[k] = p.pos[k];
			auto bi = m_bodies.find(pp.first);
			if(bi != m_bodies.end())
				v.yaw = bi->second.look_yaw;
			const uint64_t team = p.player ? team_of_player(p.player) : 0;
			v.team = team ? itos(team) : "";
			v.on = ri->second.get("voice").is_true();
			v.channel = jstr(ri->second, "voice_channel", "proximity");
			const json::Value &r = ri->second.get("voice_range");
			v.range = r.is_number() ? r.as_number() : 20;
			places.push_back(v);
		}
		voice::access(m_server, [&](voice::Interface *i){
			i->set_places(places);
		});
	}

	void Module::music_tick()
	{
		MusicSession &ms = m_music[m_active];
		const int64_t real = interface::os::time_us();
		if(real - ms.scanned > 1000000){
			ms.scanned = real;
			ms.ids.clear();
			for(auto &e : m_entities)
				if(music_of(e.second))
					ms.ids.push_back(e.first);
		}
		const double now = motion_t();
		std::set<uint64_t> heard;
		for(auto &pp : m_peers){
			Peer &p = pp.second;
			const uint64_t id = m_session.running && p.player ?
					music_for(p, ms) : 0;
			json::Value m = json::object();
			m.set("id", (int64_t)id);
			ss_ key, mood;
			if(id){
				heard.insert(id);
				const Instance &in = *music_of(m_entities[id]);
				const ss_ song = jstr(in.params, "song");
				const double t0 = ms.t0.emplace(id, now).first->second;
				char k[96];
				snprintf(k, sizeof k, "%llu:%zx:%.6f", (unsigned long long)id,
						std::hash<ss_>()(song), t0);
				key = k;
				const json::Value &mv = music_state(in, "moods", "mood",
						p.player);
				mood = mv.is_string() ? mv.as_string() : "";
				m.set("mood", mood);
				if(key != p.music_key){
					m.set("song", song);
					m.set("t0", t0);
					m.set("now", now);
				}
			}
			if(key == p.music_key && mood == p.music_mood)
				continue;
			p.music_key = key;
			p.music_mood = mood;
			network::send(m_server, pp.first, "kit:music", m.stringify());
		}
		// one nobody hears starts again when it next goes on
		for(auto it = ms.t0.begin(); it != ms.t0.end();){
			if(heard.count(it->first))
				++it;
			else
				it = ms.t0.erase(it);
		}
	}

	// What a player hears, for get_state: {entity, title, mood, bar} (null:
	// nothing)
	json::Value Module::music_heard(const Peer &p)
	{
		if(p.music_key.empty())
			return json::null();
		const uint64_t id = strtoull(p.music_key.c_str(), nullptr, 10);
		auto it = m_entities.find(id);
		auto &t0s = m_music[m_active].t0;
		if(it == m_entities.end() || !music_of(it->second) || !t0s.count(id))
			return json::null();
		auto song = interface::jam::parse(jstr(music_of(it->second)->params,
				"song"), nullptr);
		json::Value o = json::object();
		o.set("entity", (int64_t)id);
		o.set("mood", p.music_mood.empty() ? "all" : p.music_mood);
		if(song){
			o.set("title", interface::jam::info(*song).title);
			o.set("bar", (int64_t)interface::jam::bar_of(*song,
					(int64_t)((motion_t() - t0s[id]) * interface::jam::RATE)));
		}
		return o;
	}

	// Where a body's state puts a peer (the middle of the cell their feet
	// are in: x and z as they are, the feet + 0.5), and their entity
	void Module::body_moved(size_t peer, Body &b)
	{
		const json::Value &pos = b.state.get("pos");
		if(!pos.is_array() || pos.size() != 3)
			return;
		double v[3];
		for(unsigned k = 0; k < 3; k++){
			v[k] = pos.at(k).is_number() ? pos.at(k).as_number() : 0;
			if(!std::isfinite(v[k]))
				return;
		}
		// [KIT_VEHICLE_MOVEMENTS] a steered one's seat goes with it: the body is there
		if(b.ride){
			ride_moved(peer, b);
			return;
		}
		if(b.seat){
			if(Entity *ve = vehicle_of(b.seat)){
				Entity &e = *ve;
				// [KIT_NESTING] the body's place is the world's
				// simplified: a vehicle stays level in the world under a tilted
				// parent; a pose of its own comes with 4r6's movements
				double w[3];
				Turn wq;
				world_of(e, w, &wq);
				w[0] = v[0], w[1] = v[1] + 0.5, w[2] = v[2];
				const json::Value &yaw = b.state.get("yaw");
				if(yaw.is_number() && std::isfinite(yaw.as_number()))
					wq = Turn::of(yaw.as_number());
				Turn lq;
				to_local(e.parent, w, e.pos, &wq, &lq);
				lq.angles(e.yaw, e.pitch, e.roll);
				e.yaw = norm_yaw(e.yaw);
				e.pitch = norm_yaw(e.pitch);
				e.roll = norm_yaw(e.roll);
				place_nodes(e.id);
			}
		}
		Peer &p = m_peers[peer];
		p.pos[0] = v[0];
		p.pos[1] = v[1] + 0.5;
		p.pos[2] = v[2];
		// [KIT_MOVING_OBJECTS] On a moving deck: from its feet in the deck
		p.frame = 0;
		const json::Value &fr = b.state.get("frame"), &at = b.state.get("at");
		if(fr.is_number() && pos_ok(at)){
			auto di = m_entities.find((uint64_t)fr.as_number());
			if(di != m_entities.end() && moves(di->second)){
				AtRest rest(m_at_rest);
				double o[3], l[3] = {at.at(0u).as_number(), at.at(1u).as_number(),
						at.at(2u).as_number()};
				Turn q;
				world_of(di->second, o, &q);
				q.apply(l);
				for(int k = 0; k < 3; k++)
					p.frame_rest[k] = o[k] + l[k];
				p.frame_rest[1] += 0.5;
				p.frame = di->first;
			}
		}
		world_peer(peer, p.scene, p.pos[0], p.pos[1], p.pos[2]);
		place_player(p);
	}

	// [KIT_VEHICLE_MOVEMENTS] A rider where its seat is now; drawn by the clients on
	// the seat as it rests, carried by the vehicle's links (kit_frame, kit_rest)
	void Module::ride_moved(size_t peer, Body &b)
	{
		auto si = m_entities.find(b.seat);
		if(si == m_entities.end())
			return;
		Peer &p = m_peers[peer];
		double w[3];
		Turn q;
		world_of(si->second, w, &q);
		for(int k = 0; k < 3; k++)
			p.pos[k] = w[k];
		json::Value pos = json::array();
		pos.append(w[0]);
		pos.append(w[1] - 0.5);
		pos.append(w[2]);
		b.state.set("pos", pos);
		b.state.set("yaw", q.yaw());
		b.state.set("ride", (int64_t)b.ride);
		b.state_json = b.state.stringify();
		{
			AtRest rest(m_at_rest);
			world_of(si->second, p.frame_rest);
		}
		p.frame = b.ride;
		world_peer(peer, p.scene, p.pos[0], p.pos[1], p.pos[2]);
		place_player(p);
	}

	// A body put: its state new at the cell (its feet just over the cell's
	// bottom), the client told
	// look: the view's yaw set too, level (NaN: the view kept)
	void Module::put_body(size_t peer, Body &b, double x, double y, double z,
			double yaw, const json::Value *state,
			double look)
	{
		body_movement(b, b.type, b.params, m_peers[peer].scene,
				m_peers[peer].player);
		if(state){
			b.state = state->deepcopy();
		} else {
			b.state = json::object();
			json::Value pos = json::array();
			pos.append(x);
			pos.append(y - 0.45);
			pos.append(z);
			b.state.set("pos", pos);
			b.state.set("yaw", yaw);
			b.home[0] = x;
			b.home[1] = y;
			b.home[2] = z;
		}
		// [KIT_PLANE] onto the plane: its depth, no speed across (a rider is
		// where its seat is)
		// ([KIT_TOP_DOWN] a level one: its feet at the cell's bottom, no speed up;
		// [KIT_STUNTS] a movement.own_height there keeps the put's height)
		b.plane_z = plane_of(m_peers[peer].scene, &b.plane_h);
		auto ti = m_types.find(b.type);
		const bool own_height = b.plane_h && ti != m_types.end() &&
				ti->second.decl.get("movement").get("own_height").is_true();
		if(!std::isnan(b.plane_z) && !b.ride && !own_height &&
				b.state.get("pos").is_array() && b.state.get("pos").size() == 3){
			const unsigned k = b.plane_h ? 1 : 2;
			b.state["pos"].set_at(k, b.plane_h ? b.plane_z - 0.5 : b.plane_z);
			if(b.state.get("vel").is_array() && b.state.get("vel").size() == 3)
				b.state["vel"].set_at(k, 0.0);
		}
		with_vars(b); // [KIT_BODY_VARS] kept over a put
		b.state = json::load_string(b.state.stringify().c_str());
		b.state_json = b.state.stringify();
		b.put = true;
		b.inputs.clear();
		b.allowance = 0;
		b.last_us = interface::os::time_us();
		b.failed = false;
		b.th = Throttle();
		const int64_t n = ++b.puts;
		body_moved(peer, b);
		// The controls first: the client steps the put with the movement
		send_controls();
		network::send(m_server, peer, "kit:body", "{\"put\":"+itos(n)+",\"ack\":"+
				itos(b.ack)+(std::isnan(look) ? ss_() :
				",\"look\":"+json::Value(look).stringify())+
				",\"s\":"+b.state_json+"}");
	}

	void Module::put_player_u(size_t peer, double x, double y, double z,
			double look)
	{
		if(!m_host.controls || !m_peers.count(peer) || m_peers[peer].still)
			return;
		Body &b = m_bodies[peer];
		if(b.seat)
			unseat(peer, b, false);
		log_i(MODULE, "%s put at (%g, %g, %g)", cs(m_peers[peer].name), x, y,
				z);
		put_body(peer, b, x, y, z, std::isnan(look) ? 0 : look, nullptr, look);
	}

	// "kit:input": "<put>;<n> f r yaw jump go tx ty tz;..." (the inputs
	// after the last the client heard of, numbered on; put: the last put
	// it heard of, those of an earlier one dropped)
	// [KIT_SESSIONS_1] in the sender's session
	void Module::on_input(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		auto pi = m_peers.find(packet.sender);
		if(pi != m_peers.end() && pi->second.still)
			return;
		on_input_u(packet);
	}

	void Module::on_input_u(const network::Packet &packet)
	{
		auto bi = m_bodies.find(packet.sender);
		if(bi == m_bodies.end() || !bi->second.put ||
				packet.data.size() > 16384)
			return;
		Body &b = bi->second;
		const uint32_t last = b.inputs.empty() ? b.ack : b.inputs.back().first;
		const bool waiting = m_peers.count(packet.sender) &&
				out_of_play(m_peers[packet.sender].player);
		uint32_t at = last;
		const ss_ &d = packet.data;
		size_t i = d.find(';');
		if(i == ss_::npos || atoll(d.substr(0, i).c_str()) != b.puts)
			return;
		i++;
		while(i < d.size()){
			size_t e = d.find(';', i);
			if(e == ss_::npos)
				e = d.size();
			const ss_ one = d.substr(i, std::min<size_t>(e - i, 200));
			i = e + 1;
			unsigned n = 0;
			// [KIT_PLAYER_MODEL] then the pitch, the swings and the dig,
			// for the body others see (an older client sends none);
			// [KIT_MOVING_OBJECTS] then the time it was stepped at (ms)
			// [KIT_VEHICLE_MOVEMENTS] then down (0/1: an airship's descent)
			// [KIT_AUTO_JUMP] then auto (0/1: the walker's auto jump)
			double v[14] = {0};
			const int got = sscanf(one.c_str(), "%u %lf %lf %lf %lf %lf %lf "
					"%lf %lf %lf %lf %lf %lf %lf %lf", &n, &v[0], &v[1], &v[2], &v[3],
					&v[4], &v[5], &v[6], &v[7], &v[8], &v[9], &v[10], &v[11], &v[12],
					&v[13]);
			if(got != 9 && got != 12 && got != 13 && got != 14 && got != 15)
				continue;
			bool ok = n > at;
			for(int k = 0; k < 11; k++)
				ok = ok && std::isfinite(v[k]) && std::fabs(v[k]) <= MAX_COORD;
			if(!ok)
				continue;
			if(b.inputs.size() >= (size_t)MAX_INPUTS)
				break;
			at = n;
			// [KIT_CTF] a dead player waiting to respawn stays where they
			// fell: no walking, jumping or going (the view turns)
			// ([KIT_LOBBY_OUT_OF_PLAY] one in a lobby too; nor going down)
			if(waiting)
				v[0] = v[1] = v[3] = v[4] = v[12] = 0;
			ss_ o = "{f=";
			lua_lit(json::Value(std::max(-1.0, std::min(1.0, v[0]))), o);
			o += ",r=";
			lua_lit(json::Value(std::max(-1.0, std::min(1.0, v[1]))), o);
			o += ",yaw=";
			lua_lit(json::Value(v[2]), o);
			o += ",jump=";
			o += v[3] != 0 ? "1" : "0";
			o += ",go=";
			o += v[4] != 0 ? "1" : "0";
			o += ",tx=";
			lua_lit(json::Value(v[5]), o);
			o += ",ty=";
			lua_lit(json::Value(v[6]), o);
			o += ",tz=";
			lua_lit(json::Value(v[7]), o);
			if(got >= 14 && v[12] != 0)
				o += ",down=1";
			if(got == 15 && v[13] != 0)
				o += ",auto=1";
			// [KIT_CLIENT_REACT] (10) the step told (controls.lua's gather the same)
			if(waiting)
				o += ",out_of_play=true";
			// [KIT_MOVING_OBJECTS] Taken within reason of the round's time: the server
			// steps it against the pose the client stepped it against, so a late
			// input is no correction. simplified: a client can choose its pose within
			// the window (a second back, a quarter ahead); its worth is a deck's
			// fraction of a swing, the window narrower is the upgrade if it is ever
			// worth more
			if(got >= 13 && std::isfinite(v[11]) && v[11] != 0){
				const double t_now = motion_t(m_peers.count(packet.sender) ?
						m_peers[packet.sender].scene : ss_()) * 1000;
				o += ",t=";
				lua_lit(json::Value(std::floor(std::max(t_now - 1000,
						std::min(t_now + 250, v[11])))), o);
			}
			o += "}";
			b.inputs.push_back(std::make_pair(n, o));
			b.look_yaw = v[2];
			b.look_pitch = std::max(-90.0, std::min(90.0, v[8]));
			b.swings = v[9];
			b.dig = v[10];
		}
		set_pose(packet.sender, b);
	}

	// [KIT_PLANE] stage 4: the server's steps' s.events ({"name" | ["name",
	// value]...}): outputs of the movement's component (none placed: nowhere),
	// as by the body's player (box.c's "@events"; by: theirs, [KIT_BOT_DRIVE]
	// a bot's "bot:<id>")
	void Module::movement_events(const ss_ &type, const ss_ &by,
			const ss_ &scene, const json::Value &ev)
	{
		uint64_t id = 0;
		size_t comp = 0;
		if(!movement_root(type, scene, id, comp))
			return;
		Run r;
		r.entity = id;
		r.comp = comp;
		r.handler = "@events";
		r.by = by;
		r.args.append(ev);
		queue_run(r);
	}

	// [KIT_PLANE] stage 4: s.pose (16 numbers at most, set by the steps; [KIT_STUNTS]
	// 8 before), what the others' draw hook poses the body by: on the player's node
	// as "kit_mpose", set as it changes
	void Module::movement_pose(size_t peer, Body &b)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end() || !pi->second.player)
			return;
		auto ei = m_entities.find(pi->second.player);
		if(ei != m_entities.end()){
			movement_pose(ei->second, b.state, b.mpose_sent);
			public_vars(ei->second, b.vars, b.pub, b.mvars_sent);
		}
	}
	// (on an entity's node: a player's, [KIT_BOT_DRIVE] a driving bot's)
	void Module::movement_pose(const Entity &e, const json::Value &state, ss_ &mpose_sent)
	{
		const json::Value &ps = state.get("pose");
		ss_ pose;
		for(unsigned k = 0; ps.is_array() && k < ps.size() && k < 16; k++){
			char buf[32];
			snprintf(buf, sizeof buf, "%s%.4g", k ? " " : "", ps.at(k).is_number() ?
					ps.at(k).as_number() : 0.0);
			pose += buf;
		}
		if(!e.node)
			return;
		const ss_ sent = itos(e.node)+"|"+pose;
		if(sent == mpose_sent)
			return;
		mpose_sent = sent;
		main_context::access(m_server, scene_of(e),
				[&](magic::Scene *sc){
			magic::Node *n = sc->GetNode(e.node);
			if(n)
				n->SetVar(magic::StringHash("kit_mpose"),
						magic::Variant(pose.c_str()));
		});
	}

	// [KIT_PLAYER_MODEL] What others draw of a player's body that its
	// node's place does not say, on the node as "kit_pose": "<yaw> <pitch>
	// <swings> <flags> <held item>" (flags: 1 digging, 2 in a seat, 4 not
	// in play: waiting to respawn, [KIT_LOBBY_OUT_OF_PLAY] in a lobby), set
	// as it changes
	void Module::set_pose(size_t peer, Body &b)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end() || !pi->second.player)
			return;
		auto ei = m_entities.find(pi->second.player);
		if(ei == m_entities.end() || !ei->second.node)
			return;
		// ([KIT_CLIENT_REACT] (9) 8: out of play, the body kept drawn on its own
		// client, a kit/lobby's keep_own_body; hidden from the rest as 4 is)
		// ([KIT_RTS] 16: a camera alone, drawn by no client)
		// ([KIT_TABLE_IN_WORLD] 32: in a chair, drawn sitting)
		const int flags = (b.dig != 0 ? 1 : 0) | (b.chair ? 32 : b.seat ? 2 : 0) |
				(out_of_play(pi->second.player) ? 4 : 0) |
				(pi->second.lobby_out && pi->second.lobby_keep ? 8 : 0) |
				(b.camera ? 16 : 0);
		char buf[64];
		snprintf(buf, sizeof buf, "%.0f %.0f %.0f %d ", b.look_yaw,
				b.look_pitch, std::fmod(b.swings, 1000000), flags);
		const ss_ pose = buf + hands_of(pi->second.player);
		// (a node made again, at a scene's change, has none yet)
		const ss_ sent = itos(ei->second.node) + "|" + pose;
		if(sent == b.pose_sent)
			return;
		b.pose_sent = sent;
		main_context::access(m_server, scene_of(ei->second),
				[&](magic::Scene *sc){
			magic::Node *n = sc->GetNode(ei->second.node);
			if(n)
				n->SetVar(magic::StringHash("kit_pose"),
						magic::Variant(pose.c_str()));
		});
	}

	// [KIT_MOVING_OBJECTS] How fast what links_of() said can take a point at most rad
	// from the object: m/s
	double Module::motion_speed(const json::Value &links, double rad)
	{
		double v = 0;
		const double tau = 2 * 3.14159265358979323846, deg = tau / 360;
		for(unsigned i = 0; i < links.size(); i++){
			const json::Value &m = links.at(i).at(6u);
			// [KIT_VEHICLE_MOVEMENTS] a steered one's last batch's
			if(m.get("track").is_number()){
				auto di = m_drives.find((uint64_t)m.get("track").as_number());
				if(di != m_drives.end())
					v += di->second.speed + di->second.turn * deg * rad;
			}
			for(const char *k : {"wave_roll", "wave_pitch", "wave_yaw", "wave_heave"}){
				const double period = row_num(m, (ss_(k)+"_period").c_str());
				if(period > 0)
					v += std::fabs(row_num(m, k)) * tau / period *
							(ss_(k) == "wave_heave" ? 1 : deg * rad);
			}
			const json::Value &c = m.get("course");
			if(row_num(m, "course_time") > 0 && pos_ok(c))
				v += (std::fabs(c.at(0u).as_number()) + std::fabs(c.at(1u).as_number()) +
						std::fabs(c.at(2u).as_number())) / row_num(m, "course_time");
		}
		return v;
	}

	// [KIT_AIRSHIP_CORE_DEATH] How far a look's box reaches from its entity's place
	// at most (move.lua's M.look_box: its size, a state's scale, the offsets;
	// [KIT_SIDE_SCENERY] a polygon's, its farthest point and half its depth)
	double Module::look_reach(const json::Value &look)
	{
		if(jstr(look, "shape") == "polygon"){
			const json::Value &pts = look.get("points"), &d = look.get("depth");
			double r2 = 0;
			for(unsigned i = 0; pts.is_array() && i < pts.size(); i++){
				const json::Value &p = pts.at(i);
				if(p.is_array() && p.size() == 2 && p.at(0u).is_number() &&
						p.at(1u).is_number())
					r2 = std::max(r2, p.at(0u).as_number() * p.at(0u).as_number() +
							p.at(1u).as_number() * p.at(1u).as_number());
			}
			return std::sqrt(r2) + (d.is_number() ? std::min(64.0,
					std::fabs(d.as_number())) / 2 : 0.5);
		}
		auto vec = [](const json::Value &v, double s[3], double def, double lo,
				double hi){
			for(unsigned i = 0; i < 3; i++){
				double x = v.is_array() && i < v.size() && v.at(i).is_number() ?
						v.at(i).as_number() : def;
				s[i] = std::isfinite(x) ? std::max(lo, std::min(hi, x)) : def;
			}
		};
		double s[3], k[3], a[3], b[3];
		const json::Value &sz = look.get("size"), &wh = look.get("when");
		if(sz.is_array()){
			vec(sz, s, 1, 0.02, 64);
		} else {
			const double v = sz.is_number() && std::isfinite(sz.as_number()) ?
					sz.as_number() * 2 : 0.8;
			s[0] = s[1] = s[2] = std::min(128.0, std::fabs(v));
		}
		vec(wh.get("scale"), k, 1, 1, 64);
		vec(look.get("offset"), a, 0, -1e6, 1e6);
		vec(wh.get("offset"), b, 0, -1e6, 1e6);
		double d2 = 0, o2 = 0;
		for(int i = 0; i < 3; i++){
			d2 += s[i] * k[i] * s[i] * k[i];
			o2 += (std::fabs(a[i]) + std::fabs(b[i])) * (std::fabs(a[i]) + std::fabs(b[i]));
		}
		return std::sqrt(d2) / 2 + std::sqrt(o2);
	}

	// [KIT_ENT_PERF] Whether a step can meet a look, as move.lua's M.look_box and
	// M.look_poly have it: solid by its state (on: its when's solid, if it has
	// one, over its own), or a polygon's floor. One they make nothing of meets
	// nothing, sent or not
	bool Module::look_met(const json::Value &look, bool on)
	{
		bool solid = look.get("solid").is_true();
		const json::Value &wh = look.get("when");
		if(on && wh.is_object()){
			const json::Value &ws = wh.get("solid");
			if(!ws.is_undefined() && !ws.is_null())
				solid = ws.is_true();
		}
		if(jstr(look, "shape") != "polygon")
			return solid;
		const json::Value &pts = look.get("points");
		return (pts.is_array() || pts.is_object()) && (solid || look.get("floor").is_true());
	}

	// [KIT_ENT_PERF] Whether a look's declaration (decl) on an instance can make one
	// look_met() takes in some state: its solid, its when's or its floor true or a
	// parameter that is; anything else unusual counted as can
	bool Module::look_may_meet(const Instance &in, const json::Value &decl)
	{
		if(!decl.is_object())
			return true;
		auto may = [&](const json::Value &v){
			return v.is_true() || (v.is_string() && v.as_string().compare(0, 6, "param:") == 0 &&
					in.params.get(v.as_string().substr(6)).is_true());
		};
		const json::Value &wh = decl.get("when");
		return may(decl.get("solid")) || may(decl.get("floor")) || wh.is_string() ||
				(wh.is_object() && may(wh.get("solid")));
	}

	const sv_<Module::Solid>& Module::solids()
	{
		if(m_solids_gen == m_scan_gen)
			return m_solids;
		m_solids_gen = m_scan_gen;
		m_solids.clear();
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos || e.kind == "player" || under_piece(e))
				continue;
			bool may = false;
			for(const Instance &in : e.comps){
				auto ti = m_types.find(in.type);
				if(ti != m_types.end() && !ti->second.decl.get("look").is_undefined() &&
						look_may_meet(in, ti->second.decl.get("look")))
					may = true;
			}
			if(!may)
				continue;
			Solid s;
			s.id = e.id;
			s.ref = scene_of(e, &s.scene);
			s.parallax = under_parallax(e);
			for(size_t i = 0; i < e.comps.size(); i++){
				const json::Value &d = m_types[e.comps[i].type].decl.get("look");
				if(d.is_undefined())
					continue;
				s.poly = s.poly || jstr(d, "shape") == "polygon";
				s.looks.push_back(std::make_pair(i, look_of(e.comps[i], d)));
			}
			s.fixed = !moves(e);
			int depth = 0;
			for(auto pi = m_entities.find(e.parent); s.fixed && pi != m_entities.end() &&
					depth++ <= MAX_NEST + 2; pi = m_entities.find(pi->second.parent))
				s.fixed = pi->second.kind != "player";
			if(s.fixed)
				world_of(e, s.w, &s.wq);
			m_solids.push_back(std::move(s));
		}
		return m_solids;
	}
	// Where a Solid's entity is now (its world_of())
	void Module::solid_at(const Solid &s, const Entity &e, double w[3], Turn &wq)
	{
		if(!s.fixed)
			return world_of(e, w, &wq);
		for(int k = 0; k < 3; k++)
			w[k] = s.w[k];
		wq = s.wq;
	}

	// The world round a body for a step: its cells, the solid looks near
	// it and a heightmap's samples (move.lua's snapshot)
	void Module::snapshot(ss_ &o, const Peer &pe, const Body &b, const double pos[3],
			double r, double h, double reach)
	{
		const Entity *v = b.seat ? vehicle_of(b.seat) : nullptr;
		ss_ others;
		if(b.plane_h && !b.seat && m_types[b.type].decl.get("movement").get(
				"bodies").is_true())
			bodies_lit(others, pe.scene, &pe, 0, pos, r + reach);
		snapshot(o, pe.scene, b.state, v ? v->id : 0, pos, r, h, reach, b.plane_z,
				b.plane_h, others);
	}

	// [KIT_TOP_DOWN] (8) ",bodies={{x, z, r, vx, vz, by, y, h}...}": the other
	// players' bodies in the scene within reach (+ their r) of pos, in play and not
	// seated, for a movement that asks (movement.bodies; move.lua's W:circle);
	// not pe's nor the bot own's. [KIT_BOT_DRIVE] the driving bots' too.
	// [KIT_STUNTS] y, h: their feet's height and their body's (a level plane's
	// circle meets one only where they span its slice)
	void Module::bodies_lit(ss_ &o, const ss_ &scene, const Peer *pe, uint64_t own,
			const double pos[3], double reach)
	{
		o += ",bodies={";
		char buf[160];
		auto add = [&](const json::Value &sp, const json::Value &sv, const ss_ &type,
				const ss_ &by){
			if(!pos_ok(sp))
				return;
			const double x = sp.at(0u).as_number(), z = sp.at(2u).as_number();
			const double r = num(body_decl(type), "r", 0.45, 0.05, 8);
			if((x - pos[0]) * (x - pos[0]) + (z - pos[2]) * (z - pos[2]) >
					(reach + r) * (reach + r))
				return;
			auto vel = [&](unsigned k){
				return sv.is_array() && k < sv.size() && sv.at(k).is_number() &&
						std::isfinite(sv.at(k).as_number()) ? sv.at(k).as_number() : 0.0;
			};
			snprintf(buf, sizeof buf, "{%.17g,%.17g,%.17g,%.17g,%.17g,", x, z, r,
					vel(0), vel(2));
			o += buf;
			lua_lit(json::Value(by), o);
			snprintf(buf, sizeof buf, ",%.17g,%.17g},", sp.at(1u).as_number(),
					num(body_decl(type), "h", 1.7, 0.05, 16));
			o += buf;
		};
		for(auto &dp : m_drives)
			if(dp.second.car && dp.first != own && dp.second.scene == scene)
				add(dp.second.state.get("pos"), dp.second.state.get("vel"),
						dp.second.type, "bot:"+itos(dp.first));
		for(auto &bp : m_bodies){
			auto pi = m_peers.find(bp.first);
			const Body &ob = bp.second;
			if(pi == m_peers.end() || &pi->second == pe || pi->second.scene != scene ||
					ob.type.empty() || ob.seat || pi->second.editing ||
					out_of_play(pi->second.player))
				continue;
			add(ob.state.get("pos"), ob.state.get("vel"), ob.type,
					"player:"+itos(pi->second.player));
		}
		o += "}";
	}

	// [KIT_VEHICLE_MOVEMENTS] own: what is stepping (a vehicle), not met with what is
	// under it; the tracks of the scene's steered ones
	// [KIT_PLANE] plane: the z the body is held at (NaN: none; [KIT_TOP_DOWN] level:
	// a y, plane_of()'s)
	void Module::snapshot(ss_ &o, const ss_ &scene_name, const json::Value &state, uint64_t own,
			const double pos[3], double r, double h, double reach,
			double plane, bool level, const ss_ &bodies)
	{
		WorldScope ws(m_w, world_named(scene_name));
		auto si = m_host.scenes.find(scene_name);
		const main_context::SceneReference scene =
				si == m_host.scenes.end() ? nullptr : si->second;
		// As far as the batch may go (reach, m) and a cell more: the cells
		// past it read as air (a request's text is dear in the box)
		const int R = (int)std::ceil(r + reach) + 1, down = (int)std::ceil(reach) + 2;
		const int x0 = (int)std::floor(pos[0] + 0.5) - R,
				z0 = (int)std::floor(pos[2] + 0.5) - R,
				y0 = (int)std::floor(pos[1] + 0.5) - down;
		const int nx = 2 * R + 1, nz = 2 * R + 1,
				ny = down + (int)std::ceil(h + reach) + 2;
		ss_ cells((size_t)nx * ny * nz, '.');
		json::Value classes = json::array();
		std::map<uint32_t, char> cls;
		std::set<uint64_t> used; // the tracks the links below name
		const json::Value &extra = voxel_extra();
		// [KIT_NO_WORLD] no ground: a cell not loaded is air
		const char unknown = m_w->world_scene == scene && m_w->wp.none() ? '.' : '?';
		if(scene)
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				voxelworld::Instance *w = ivw->get_instance(scene);
				if(!w)
					return;
				interface::VoxelRegistry *reg = w->get_voxel_reg();
				const auto &fmt = reg->get_format();
				const interface::VoxelVolume vol = w->get_volume(pv::Region(
						pv::Vector3DInt32(x0, y0, z0), pv::Vector3DInt32(x0 + nx - 1,
						y0 + ny - 1, z0 + nz - 1)));
				for(int y = 0; y < ny; y++)
				for(int z = 0; z < nz; z++)
				for(int x = 0; x < nx; x++){
					const uint32_t word = vol.getVoxelAt(x0 + x, y0 + y,
							z0 + z).data;
					const uint32_t id = (uint32_t)fmt.id.get(word);
					// [KIT_VOXEL_FORMAT] a shape's class is its facing's too
					const uint32_t key = id | (fmt.param.bound() ?
							(fmt.param.get(word) & 0xff) << 16 : 0);
					char ch = '.';
					if(id == interface::VOXELTYPEID_UNDEFINED){
						ch = unknown;
					} else {
						auto c = cls.find(key);
						if(c != cls.end()){
							ch = c->second;
						} else {
							const interface::VoxelDefinition *def = reg->get(id);
							if(def && def->physically_solid && classes.size() < 190){
								const ss_ name = def->name.block_name;
								json::Value k = json::array();
								k.append(name);
								k.append(true);
								const json::Value &x = extra.get(
										world::material_of(name));
								k.append(x.get("friction").is_number() ?
										x.get("friction") : json::Value(1.0));
								k.append(jstr(x, "surface"));
								// Its boxes (the cell's -0.5...0.5), a
								// shape's by its param's variant
								const sv_<float> *bx = &def->collision_boxes;
								if(!def->variants.empty()){
									const size_t vi = def->variant_of_param[
											(key >> 16) & 0xff];
									if(vi < def->variants.size() &&
											!def->variants[vi].collision_boxes.empty())
										bx = &def->variants[vi].collision_boxes;
								}
								if(!bx->empty()){
									json::Value b = json::array();
									for(float f : *bx)
										b.append((double)f);
									k.append(b);
								}
								classes.append(k);
								ch = (char)(64 + classes.size());
							}
							cls[key] = ch;
						}
					}
					cells[x + (size_t)nx * (z + (size_t)nz * y)] = ch;
				}
			});
		o += "{x0="+itos(x0)+",y0="+itos(y0)+",z0="+itos(z0)+",nx="+itos(nx)+
				",ny="+itos(ny)+",nz="+itos(nz)+",cells=";
		lua_lit(json::Value(cells), o);
		o += ",classes=";
		lua_lit(classes, o);
		// The solid looks near it (the seat held none)
		o += ",looks={";
		// ([KIT_ENT_PERF] those that may meet: solids())
		for(const Solid &so : solids()){
			auto ei = m_entities.find(so.id);
			if(ei == m_entities.end() || so.ref != scene || !scene || so.parallax)
				continue;
			const Entity &e = ei->second;
			if(own && under_or(e, own))
				continue;
			// [KIT_NESTING] where it is in the world; what rides on the
			// vehicle stepping none either
			// [KIT_AIRSHIP_CORE_DEATH] each look as far as its own size reaches: an
			// island's edge is far from its middle (16x4x26: past 10 m from it
			// the body fell through). simplified: a look is met no further than
			// 64 m from its entity's place (a 64 m box's corner is 55 m out);
			// [KIT_SIDE_SCENERY] a polygon's (its type's look one) as far as
			// its points reach (look_reach)
			double w[3];
			Turn wq;
			solid_at(so, e, w, wq);
			const double near[3] = {std::fabs(w[0] - pos[0]) - R - 8,
					std::fabs(w[1] - pos[1]) - ny - 8, std::fabs(w[2] - pos[2]) - R - 8};
			const double far = std::max(near[0], std::max(near[1], near[2]));
			if(far > 64 && (!so.poly || far > MAX_POLYGON_EXTENT * 1.5 + 32))
				continue;
			// [KIT_MOVING_OBJECTS] one that moves: at rest, what moves it with it
			// ([KIT_SIDE_SCENERY] (8) one under a parallax layer never met:
			// not in solids())
			const json::Value links = so.fixed ? json::array() : links_of(e);
			if(links.size()){
				AtRest rest(m_at_rest);
				world_of(e, w, &wq);
			}
			for(const auto &sl : so.looks){
				const Instance &in = e.comps[sl.first];
				const json::Value &look = sl.second;
				const double lr = look_reach(look);
				if(near[0] > lr || near[1] > lr || near[2] > lr)
					continue;
				// [KIT_POLYGON_POINTS] a polygon no step meets (move.lua's
				// look_poly) left out, its points (up to 512) no text for the box
				// each step: neither solid nor a floor, or its depth along z and
				// that out of reach (a backdrop behind the side view's plane)
				if(jstr(look, "shape") == "polygon" && look.get("when").is_undefined() &&
						!links.size()){
					if(!look.get("solid").is_true() && !look.get("floor").is_true())
						break;
					double ax[3] = {0, 0, 1};
					wq.apply(ax);
					if(std::fabs(ax[2]) >= 1 - 1e-9 &&
							near[2] > num(look, "depth", 1, 0.02, 64) / 2)
						break;
				}
				const ss_ key = jstr(look, "state");
				const bool on = !key.empty() && in.state.get(key).is_true();
				// [KIT_ENT_PERF] one no step can meet left out: its text, and for
				// one that moves its re-posing at each input in the box (a unit's
				// parts with collision off: 17 kB a request at 25 movers)
				if(!look_met(look, on))
					break;
				o += "{";
				lua_lit(look, o);
				o += on ? ",true,{" : ",false,{";
				for(int k = 0; k < 3; k++){
					lua_lit(json::Value(w[k]), o);
					o += ',';
				}
				o += "},";
				double wy, wp, wr;
				wq.angles(wy, wp, wr);
				lua_lit(json::Value(wy), o);
				if(wp != 0 || wr != 0 || links.size()){
					o += ",";
					lua_lit(json::Value(wp), o);
					o += ",";
					lua_lit(json::Value(wr), o);
				}
				if(links.size()){
					o += ",";
					lua_lit(links, o);
					tracks_used(links, used);
				}
				o += "},";
				break;
			}
		}
		o += "}";
		// [KIT_MOVING_OBJECTS] The time a step with no stamp of its own goes by
		o += ",t=";
		lua_lit(json::Value(motion_t(scene_name)), o);
		// [KIT_FREE_PREFAB] The free objects' boxes near it
		o += ",turned={";
		for(auto &f : m_free_objects){
			if(f.second.ref != scene || f.first == own)
				continue;
			const std::array<double, 6> &wp = f.second.place;
			// [KIT_WALKER_FRAME] The feet in its frame
			double l[3] = {pos[0] - wp[0], pos[1] - wp[1], pos[2] - wp[2]};
			Turn::of(wp[3], wp[4], wp[5]).inverse().apply(l);
			double m = R + 2;
			const sv_<float> &bx = m_free_boxes[f.second.boxes];
			// [KIT_MOVING_OBJECTS] One moving: where it is now, as far again as it can
			// go by a stamp (on_input_u's window); one this body stands on: from the
			// feet there, whatever its pose
			auto fe = m_entities.find(f.first);
			json::Value links = json::array();
			if(fe != m_entities.end())
				links = links_of(fe->second);
			if(links.size()){
				const json::Value &st_at = state.get("at");
				const json::Value &st_fr = state.get("frame");
				if(st_fr.is_number() && (uint64_t)st_fr.as_number() == f.first &&
						pos_ok(st_at)){
					for(unsigned k = 0; k < 3; k++)
						l[k] = st_at.at(k).as_number();
				} else {
					double now[3];
					Turn nq;
					world_of(fe->second, now, &nq);
					for(int k = 0; k < 3; k++)
						l[k] = pos[k] - now[k];
					nq.inverse().apply(l);
					double far = 0;
					for(float c : bx)
						far = std::max(far, (double)std::fabs(c));
					m += 1.25 * motion_speed(links, far * std::sqrt(3.0));
				}
			}
			ss_ list;
			for(size_t i = 0; i + 6 <= bx.size(); i += 6){
				if(l[0] + m < bx[i] || l[0] - m > bx[i + 3] ||
						l[1] + h + m < bx[i + 1] || l[1] - m > bx[i + 4] ||
						l[2] + m < bx[i + 2] || l[2] - m > bx[i + 5])
					continue;
				for(size_t q = 0; q < 6; q++){
					lua_lit(json::Value((double)bx[i + q]), list);
					list += ',';
				}
			}
			if(list.empty())
				continue;
			o += "{";
			for(int k = 0; k < 6; k++){
				lua_lit(json::Value(wp[k]), o);
				o += ',';
			}
			o += "{"+list+"},"+itos(f.first);
			if(links.size()){
				o += ",";
				lua_lit(links, o);
				tracks_used(links, used);
			}
			o += "},";
		}
		o += "}";
		if(m_w->world_scene && m_w->wp.heightmap() && scene == m_w->world_scene)
			heightmap::access(m_server, [&](heightmap::Interface *ih){
				heightmap::Instance *map = ih->get_instance(m_w->world_scene);
				if(!map)
					return;
				// [KIT_HM_ORIGIN] world cells, the map from its origin
				const int ox = hm_ox(map), oz = hm_oz(map);
				const int hx0 = std::max(ox, x0), hz0 = std::max(oz, z0);
				const int hx1 = std::min(ox + map->samples_x() - 1, x0 + nx),
						hz1 = std::min(oz + map->samples_z() - 1, z0 + nz);
				if(hx1 < hx0 || hz1 < hz0)
					return;
				// [KIT_HM_FREE] the map's size: its edge is a wall
				o += ",hm={sx="+itos(map->samples_x())+",sz="+
						itos(map->samples_z())+",ox="+itos(ox)+",oz="+itos(oz)+
						",x0="+itos(hx0)+",z0="+
						itos(hz0)+",nx="+
						itos(hx1 - hx0 + 1)+",nz="+itos(hz1 - hz0 + 1)+",h={";
				char buf[32];
				for(int z = hz0; z <= hz1; z++)
					for(int x = hx0; x <= hx1; x++){
						snprintf(buf, sizeof buf, "%.9g,", map->height_at(x, z));
						o += buf;
					}
				o += "}}";
			});
		tracks_lit(o, scene_name, &used);
		if(!std::isnan(plane))
			o += ",plane="+json::Value(plane).stringify()+(level ? ",horizontal=true" :
					"");
		o += bodies; // ([KIT_TOP_DOWN] (8) bodies_lit()'s)
		o += "}";
	}

	// [KIT_VEHICLE_MOVEMENTS] ",tracks={[id]={{t, x, y, z, yaw, pitch, roll}...}}": the
	// keys of the steered ones in the scene, from TRACK_KEEP back (a stamp is a second
	// back at most). [KIT_CROWD_CHECK] used: only those a link sent names
	// (tracks_used()): every steered one's in every step's request made 50
	// driving bots' steps O(n^2), in the text and in the box's parse of it
	void Module::tracks_lit(ss_ &o, const ss_ &scene_name, const std::set<uint64_t> *used)
	{
		o += ",tracks={";
		const double from = (motion_t(scene_name) - 1.5) * 1000;
		char buf[48];
		for(auto &d : m_drives){
			if(d.second.scene != scene_name || d.second.keys.empty() ||
					(used && !used->count(d.first)))
				continue;
			o += "["+itos(d.first)+"]={";
			const auto &k = d.second.keys;
			size_t i = 0;
			while(i + 2 < k.size() && k[i + 1][0] < from)
				i++;
			for(; i < k.size(); i++){
				o += "{";
				for(int n = 0; n < 7; n++){
					snprintf(buf, sizeof buf, "%.17g,", k[i][n]);
					o += buf;
				}
				o += "},";
			}
			o += "},";
		}
		o += "}";
	}

	// The tracks links_of()'s motions name (move.lua's M.link_at reads them)
	void Module::tracks_used(const json::Value &links, std::set<uint64_t> &used)
	{
		for(unsigned i = 0; i < links.size(); i++){
			const json::Value &t = links.at(i).at(6u).get("track");
			if(t.is_number())
				used.insert((uint64_t)t.as_number());
		}
	}

	// Whether e is id or under it
	bool Module::under_or(const Entity &e, uint64_t id)
	{
		const Entity *at = &e;
		for(int depth = 0; at && depth <= MAX_NEST + 2; depth++){
			if(at->id == id)
				return true;
			auto it = m_entities.find(at->parent);
			at = it == m_entities.end() ? nullptr : &it->second;
		}
		return false;
	}
// vim: set noet ts=4 sw=4:
