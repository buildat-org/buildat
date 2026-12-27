// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's building: each entity's log (debugging for novices); the
// editor's side: send_state, on_edit_u, the scenes' changes and
// build_change.
// Included by kit_build.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// ---- Debugging for novices ([KIT] stage 4d): each entity's log

	void Module::add_log(uint64_t id, const ss_ &line)
	{
		if(!id)
			return;
		// The game clock's minutes and seconds
		char t[32];
		const double sec = std::fmod(now_us() / 1e6, 3600);
		snprintf(t, sizeof t, "%02d:%04.1f ", (int)(sec / 60),
				std::fmod(sec, 60));
		std::deque<ss_> &l = m_logs[id];
		l.push_back(t+line.substr(0, 200));
		while(l.size() > LOG_LINES)
			l.pop_front();
		m_log_dirty.insert(id);
	}

	// What an editor's client shows: the palette and the authored tree, or
	// that it is not editing
	void Module::send_state(size_t peer)
	{
		// [KIT_AGENTS] an agent reads what it asks for (agent_state())
		if(m_agent_peers.count(peer))
			return;
		WorldScope ws(m_w, world_of_peer(peer));
		auto pi = m_peers.find(peer);
		json::Value j = json::object();
		// (keys given as their strings already)
		std::map<ss_, ss_> pre;
		const bool editing = pi != m_peers.end() && pi->second.editing;
		j.set("editing", editing);
		j.set("can_edit", can_edit(peer));
		j.set("running", m_session.running);
		j.set("by", m_session.by);
		j.set("persistent", m_host.persistent);
		// (4z37i) round_controls_tick()'s
		j.set("rounds", m_rc_rounds);
		j.set("bots", m_rc_bots);
		// The builds the last Stop discarded, until the next Play, and
		// whether builds are always kept
		j.set("discarded", discarded_counts());
		j.set("always_keep", always_keep());
		// [KIT_SCENES] The composition's scenes and theirs, and whether
		// new ones can be made
		// ([KIT_SCENE_TREE] each before those under it; scene_tree: {name,
		// id, up, depth} each)
		json::Value scenes = json::array();
		const json::Value tree = scene_tree();
		for(unsigned i = 0; i < tree.size(); i++)
			scenes.append(tree.at(i).get("name"));
		j.set("scenes", scenes);
		j.set("scene_tree", tree);
		// [KIT_SCENE_ADD_LIVE] the listed ones, and the World's own (it stays)
		if(editing){
			json::Value ls = json::array();
			const json::Value l = listed_scenes();
			for(unsigned i = 0; i < l.size(); i++)
				ls.append(jstr(l.at(i), "scene"));
			j.set("listed", ls);
			j.set("world_scene", m_host.world_scene);
			// [KIT_SERVER_PUBLISH] the palette's installs through the server
			// when it lists Aittas
			j.set("server_aittas", (int64_t)pub_aittas().size());
			if(NO_PUBLISH)
				j.set("no_publish", NO_PUBLISH);
		}
		j.set("scene", pi != m_peers.end() ? pi->second.scene : ss_());
		// [KIT_PLANE] the depth of its scene's plane (the editor's Front view's) and
		// how far in front of it the view begins (kit/controls' side_clip)
		if(editing){
			j.set("plane_depth", plane_depth(pi->second.scene));
			j.set("plane_clip", controls_params(pi->second.scene).get(
					"side_clip"));
			// ([KIT_TOP_DOWN] (4) a level plane's y: the plan view draws a
			// polygon there)
			bool h = false;
			const double py = plane_of(pi->second.scene, &h);
			if(h)
				j.set("plane_y", py);
		}
		j.set("can_make_scenes", (bool)m_host.make_scene);
		// [KIT_SESSIONS_1] the session they are in: {id, kind, by, clock}
		{
			GameSession *gs = active_session();
			json::Value sj = json::object();
			sj.set("id", (int64_t)m_active);
			sj.set("kind", ss_(!gs ? "default" : gs->bench ? "bench" :
					gs->draft ? "draft" : "game"));
			sj.set("by", gs ? gs->by : ss_());
			if(gs && gs->bench){
				sj.set("prefab", gs->prefab);
				sj.set("root", (int64_t)gs->root);
				sj.set("box", gs->box);
				sj.set("ready", !gs->stamp.is_object());
			}
			sj.set("clock", (int64_t)(now_us() / 1000000));
			sj.set("can", (bool)m_host.drop_scene && !m_host.persistent);
			j.set("session", sj);
		}
		// [KIT] stage 5: the credits, everyone's
		j.set("credits", credits());
		// [KIT_TERRAIN_PLAY_RULES] the World's dig and place (terrain_rule())
		// and a finite map's area, for the client's M.allows()
		{
			json::Value tr = json::object();
			const bool w = m_w->world_applied.is_object();
			for(const char *a : {"dig", "place"}){
				const json::Value &v = w ? m_w->world_applied.get(a) :
						json::Value();
				tr.set(a, !w ? ss_("none") : v.is_string() ? v.as_string() :
						ss_("all"));
			}
			if(m_w->wp.finite()){
				json::Value box = json::array();
				for(int v : {m_w->wp.x0(), m_w->wp.z0(), m_w->wp.width,
						m_w->wp.depth})
					box.append((int64_t)v);
				tr.set("map", box);
			}
			j.set("terrain_rules", tr);
		}
		if(editing){
			// The installed packages' versions, by name
			json::Value pk = json::object();
			// [AITTA_KEY_IDENTITY] and each package's thing ("<fp>/<n>")
			// as people read it, by name
			json::Value shown_as = json::object();
			for(auto &k : m_packages){
				pk.set(k.first, jstr(k.second, "version"));
				shown_as.set(k.first, package_label(k.first));
				for(const char *what : {"prefabs", "voxels"}){
					const json::Value &l = k.second.get(what);
					for(unsigned i = 0; l.is_array() && i < l.size(); i++)
						shown_as.set(l.at(i).as_string(),
								shown(l.at(i).as_string()));
				}
				const json::Value &ts = k.second.get("types");
				for(json::Iterator it(ts); ts.is_object() && it; ++it){
					const ss_ t = k.first.substr(0, k.first.find('/'))+"/"+
							it.key();
					shown_as.set(t, shown(t));
				}
			}
			j.set("packages", pk);
			j.set("names", shown_as);
			// [KIT_PROJECT_EXPORT] Export this game... under its name
			j.set("project", m_host.project);
			// [KIT_SCENE_PACKAGES] the game its scene packages are for
			if(!m_host.project.empty())
				j.set("game", game_of(author_of(pi->second)));
			// [KIT_EDIT_TICK] the palette's and the types' strings, every
			// editor's the same; the composition's once for the editors an
			// edit's commit() sends to
			const TypesSent &tsent = types_strings();
			pre["palette"] = tsent.palette;
			pre["types"] = tsent.types;
			if(!m_authored_share || m_authored_share->empty()){
				ss_ a = authored_json(true).stringify();
				if(m_authored_share)
					*m_authored_share = a;
				pre["authored"] = std::move(a);
			} else {
				pre["authored"] = *m_authored_share;
			}
			// [KIT] stage 4d: the round's own entities (made in play) and
			// the players here, shown and selected, not edited; the prefabs
			json::Value made = json::array(), pfs = json::array();
			for(auto &e : m_entities){
				if(authored(e.second) || (e.second.kind == "player" &&
						!e.second.has_pos))
					continue;
				json::Value mj = world_row(e.second);
				if(e.second.made){
					mj.set("made", ss_(1, e.second.made));
					mj.set("made_by", e.second.made_by);
					mj.set("maker", (int64_t)e.second.maker);
				}
				made.append(mj);
			}
			j.set("made", made);
			// [KIT_HUD_WALK_ONLY] those holding a UI component
			json::Value pfs_ui = json::array();
			for(const ss_ &n : m_prefab_palette){
				pfs.append(n);
				const json::Value *pf = prefab(n);
				bool ui = false;
				for(unsigned i = 0; pf && i < pf->get("entities").size(); i++){
					const json::Value &es = pf->get("entities");
					const json::Value &cs_ = es.at(i).get("components");
					for(unsigned c = 0; c < cs_.size(); c++){
						ui = ui || jstr(cs_.at(c), "type").rfind("kit/ui_", 0) == 0;
					}
				}
				if(ui)
					pfs_ui.append(n);
			}
			j.set("prefabs", pfs);
			j.set("prefabs_ui", pfs_ui);
			// [KIT_PREFAB_ROOT] What the inspector and the palette's menu say
			// of each: its versions, its voxels' box, its copies here, and
			// whether this builder may rename or delete it
			{
				std::map<ss_, int64_t> copies;
				for(auto &e : m_entities)
					if(authored(e.second) && is_root(e.second))
						copies[jstr(e.second.prefab, "of")]++;
				std::map<ss_, int64_t> frees;
				for(auto &e : m_entities)
					if(authored(e.second) && is_free(e.second))
						frees[jstr(e.second.prefab, "of")]++;
				const ss_ author = prefab_author(pi->second);
				json::Value info = json::object();
				for(const ss_ &n : m_prefab_palette){
					const json::Value *pf = prefab(n);
					if(!pf)
						continue;
					json::Value o = json::object();
					o.set("version", json::jint(*pf, "version", 1));
					o.set("copies", copies[n]);
					o.set("free", frees[n]);
					// [KIT_PALETTE_SECTIONS] its palette section
					if(pf->get("group").is_string())
						o.set("group", pf->get("group"));
					const json::Value &vx = pf->get("voxels");
					if(vx.is_object()){
						o.set("voxels", voxels_version(*pf));
						o.set("at", vx.get("at"));
						o.set("size", vx.get("size"));
					}
					if(!author.empty() && jstr(*pf, "package").empty() &&
							n.compare(0, author.size() + 1, author+"/") == 0)
						o.set("own", true);
					info.set(n, o);
				}
				j.set("prefabs_info", info);
				// [KIT_FREE_PREFAB] each free copy's object's node
				json::Value fo = json::object();
				for(auto &f : m_free_objects)
					fo.set(itos(f.first), (int64_t)f.second.node);
				j.set("free_objects", fo);
			}
			// [KIT_PREFAB_VOXELS] the builder's copy: its entities and
			// its box's size ([0, 0, 0]: none), from its base
			auto ci = m_clipboard.find(pi->second.name);
			if(ci != m_clipboard.end()){
				json::Value cb = json::object();
				cb.set("entities", (int64_t)ci->second.get("entities").size());
				const json::Value &v = ci->second.get("voxels");
				cb.set("size", v.is_object() ? v.get("size") :
						json::load_string("[0, 0, 0]"));
				if(v.is_object())
					cb.set("at", v.get("at"));
				j.set("clipboard", cb);
			}
			// [KIT] stage 4g: the voxels to place and the textures a
			// builder's type may wear
			j.set("voxels", voxel_palette());
			json::Value ts = json::array();
			for(const ss_ &t : texture_choices())
				ts.append(t);
			j.set("textures", ts);
			// [KIT_TEXTURE_DESIGNER] the recipe textures by name
			json::Value wv = json::object();
			for(auto &w : m_weaves)
				wv.set(w.first, w.second);
			j.set("weaves", wv);
			// [KIT] stage 4f: what the terrain brushes choose from
			if(m_w->world_scene){
				json::Value t = json::object(), bs = json::array();
				for(auto &b : m_w->materials.biomes)
					bs.append(b.first);
				t.set("biomes", bs);
				t.set("biome", m_w->wp.biome);
				t.set("surface", m_w->wp.surface);
				// [KIT_HEIGHTMAP_REGEN_LOSS] its edited samples, a previous map
				if(m_w->wp.heightmap()){
					hm_edits_load();
					t.set("edited_samples", (int64_t)m_w->hm_edits.size());
					ss_ prev;
					t.set("previous", m_store->get(world_row("hm_prev"), prev));
				}
				// [KIT_MATERIAL_SETS] the sets a World may be made of:
				// [label, id], the app's ("") first
				json::Value sets = json::array();
				sets.append(json::load_string("[\"the app's\", \"\"]"));
				for(auto &pk : m_packages)
					if(m_host.material_sets &&
							pk.second.get("materials").is_object()){
						json::Value e = json::array();
						e.append(package_label(pk.first));
						e.append(pk.first);
						sets.append(e);
					}
				t.set("material_sets", sets);
				j.set("terrain", t);
			}
			j.set("undo", (int64_t)m_undo[pi->second.name].size());
			j.set("symmetry", sym_state(pi->second.scene));
			// [KIT_GENERATORS] (4z37f) the editor's list
			j.set("generators", generators_json());
			// The admin's: who is here, to make builders of those with an
			// account; "guest" for one without
			bool admin = false;
			account_of(peer, &admin);
			j.set("admin", admin);
			if(admin){
				json::Value people = json::array();
				for(auto &o : m_peers){
					bool o_admin = false;
					const ss_ n = account_of(o.first, &o_admin);
					if(o.first == peer || n.empty() || m_agent_peers.count(o.first))
						continue;
					json::Value r = json::object();
					r.set("name", n);
					r.set("admin", o_admin);
					r.set("builder", is_builder(n));
					r.set("away", m_away.count(o.first) != 0);
					accounts::access(m_server, [&](accounts::Interface *i){
						r.set("guest", i->is_guest(o.first));
					});
					people.append(r);
				}
				j.set("people", people);
			}
		}
		// [KIT_EDIT_MODE_FPS] What is as last sent goes by name only
		// (the packet made of the keys' strings: each stringified once)
		ss_ data;
		if(pi != m_peers.end()){
			std::map<ss_, ss_> &was = pi->second.state_sent;
			std::map<ss_, ss_> now;
			json::Value same = json::array();
			data = "{";
			auto add = [&](const ss_ &k, ss_ &&v){
				auto wi = was.find(k);
				if(wi != was.end() && wi->second == v)
					same.append(k);
				else
					data += json::Value(k).stringify()+":"+v+",";
				now[k] = std::move(v);
			};
			for(json::Iterator it(j); it; ++it)
				add(it.key(), it.value().stringify());
			for(auto &k : pre)
				add(k.first, std::move(k.second));
			was = std::move(now);
			data += "\"same\":"+same.stringify()+"}";
		} else {
			data = j.stringify();
		}
		network::send(m_server, peer, "kit:edit_state", data);
	}

	// [KIT_SESSIONS_1] in the sender's session
	void Module::on_edit(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		// [KIT_AGENT_FEEDBACK_1117] 11: what it did, its text kept
		auto pi = m_peers.find(packet.sender);
		const ss_ who = pi == m_peers.end() ? ss_() : pi->second.name;
		m_edit_what.clear();
		// [KIT_BUILD_SLICED] its builds across ticks; those it started and
		// did not make (refused after them) dropped
		const size_t was_peer = m_edit_peer;
		m_edit_peer = packet.sender;
		on_edit_u(packet);
		build_cancel([&](const SlicedBuild &b){
			return !b.live && !b.bound && b.peer == packet.sender;
		});
		m_edit_peer = was_peer;
		if(!m_edit_what.empty() && !who.empty())
			history(who, m_edit_what);
	}

	void Module::on_edit_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		// ([KIT_AGENT_VISUALS] comments' are longer, [JAM_EDITOR] a set's too,
		// [KIT_POLYGON_POINTS] and a place's: a polygon drawn of 512 points)
		json::Value j = packet.data.size() <= MAX_SET_PACKET ?
				json::load_string(packet.data.c_str()) : json::null();
		if(packet.data.size() > MAX_EDIT_PACKET && !(j.is_object() &&
				((jstr(j, "op") == "comments" && packet.data.size() <=
				MAX_COMMENTS_PACKET) || jstr(j, "op") == "set" ||
				jstr(j, "op") == "place")))
			j = json::null();
		const ss_ op = j.is_object() ? jstr(j, "op").substr(0, 16) : "";
		m_edit_op = op;
		auto refuse = [&](const ss_ &why){
			if(peer_logs(peer))
				log_i(MODULE, "An edit (%s) by peer %zu refused: %s",
						op.empty() ? "?" : cs(op), peer, cs(why));
			network::send(m_server, peer, "kit:edit_refused", (op.empty() ? "?" :
					op)+": "+why);
		};
		if(!m_hosted)
			return refuse("Kit is not hosted");
		if(!j.is_object())
			return refuse("not a JSON object of at most "+
					itos(MAX_EDIT_PACKET)+" bytes");
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return refuse("the app has not placed the player");
		Peer &p = pi->second;
		// [KIT_EDIT_MODE_FPS] The whole state again: a client that lacks a
		// key sent as the same (its Kit loaded again)
		if(op == "state"){
			p.state_sent.clear();
			return send_state(peer);
		}
		// [KIT_SCENES] The World of the scene the editor is in
		WorldScope ws(m_w, world_named(p.scene));
		// Rights each packet: a revoked editor's next edit is refused
		if(!can_edit(peer)){
			if(p.editing){
				p.editing = false;
				send_state(peer);
			}
			return refuse("no edit rights here");
		}
		if(op == "builder")
			return grant(peer, j, refuse);
		// [KIT_SESSIONS_1] The sessions (stats in the log), a builder's
		// draft; in a game session the tools edit nothing, in a draft
		// nothing of the default round's
		if(op == "sessions"){
			log_i(MODULE, "Sessions: %s", cs(session_stats().stringify()));
			return;
		}
		// [KIT_BUILDER_ROUND_CONTROLS] From anywhere, the tools on or not
		if(op == "end_rounds")
			return end_rounds(p, refuse);
		if(op == "remove_bots")
			return remove_bots(p, refuse);
		GameSession *gs = active_session();
		if(gs && !gs->draft && op != "voxel_info" && op != "body_ray" && op != "mode" &&
				op != "focus" && op != "try" && op != "watch")
			return refuse("in a game session: the tools edit nothing here");
		if(gs && (op == "play" || op == "stop" || op == "save_start" ||
				op == "keep" || op == "always_keep" || op == "terrain" ||
				op == "voxel" || op == "item" || op == "sound" ||
				op == "sound_delete" || op == "regenerate" ||
				op == "prefab_rename" || op == "prefab_delete" ||
				op == "hm_regenerate" ||
				op == "hm_restore" || op == "new_scene" ||
				op == "remove_scene" || op == "export" ||
				op == "export_project" || op == "export_scene" ||
				op == "draft" || op == "prefab_bench" ||
				(gs->bench && op == "publish")))
			return refuse(gs->bench ? "editing a prefab: the game's; Close it "
					"first" : op == "new_scene" || op == "remove_scene" ?
					"in a draft: scenes are the game's, a scene made or removed "
					"is the main round's at once; leave the draft first" :
					"in a draft: the default round's");
		if(op == "draft")
			return make_draft(p, peer, refuse);
		if(op == "publish")
			return publish(p, j.get("anyway").is_true(), refuse);
		if(op == "leave_draft"){
			if(!gs)
				return refuse("not in a draft");
			SessionOp so;
			so.op = "end";
			so.target = m_active;
			so.by = p.name;
			// [KIT_AGENT_NEXT_1] 2: one in their agent's draft leaves it alone
			if(gs->by != p.name){
				so.op = "move";
				so.from = m_active;
				so.target = 0;
				so.peers.push_back(peer);
			}
			m_session_ops.push_back(so);
			return;
		}
		// In play too: it reads
		if(op == "voxel_info")
			return voxel_info(p, j, refuse);
		if(op == "body_ray")
			return body_ray(p, j, refuse);
		if(op == "mode"){
			tools(p, peer, j.get("on").is_true());
			log_i(MODULE, "%s %s edit mode", cs(p.name),
					p.editing ? "is in" : "left");
			send_state(peer);
			send_builders();
			return;
		}
		// The server's state: a builder's, the tools on or not
		if(m_host.persistent && (op == "play" || op == "stop" ||
				op == "save_start" || op == "keep" || op == "always_keep"))
			return refuse("the world is persistent: no rounds");
		if(op == "play" || op == "stop" || op == "save_start"){
			if(op == "play" && m_session.running)
				return refuse("the server is Running");
			if(op != "play" && !m_session.running)
				return refuse("the server is Ended");
			if(op == "play")
				play(p.name);
			else if(op == "stop")
				stop(p.name);
			else
				save_as_start(p.name);
			return;
		}
		// The builds Stop discarded: a builder's, the tools on or not (the
		// Stop notice offers it)
		if(op == "keep")
			return keep(p, j, refuse);
		if(op == "always_keep")
			return set_always_keep(p, j, refuse);
		// (4z37i) The game's start as a file: Workbench's Games list's too,
		// the tools on or not
		if(op == "export_project")
			return export_project(peer, p, refuse);
		if(!p.editing)
			return refuse("not in edit mode");
		if(op == "focus")
			return focus(peer, j, refuse);
		if(op == "prefab_bench")
			return prefab_bench(p, peer, j, refuse);
		if(op == "scene")
			return switch_scene(p, peer, j, refuse);
		// [KIT_WALK_HERE] {"op": "walk_here", "pos": [x, y, z]}: the
		// builder's body put there (its feet; the client turns its view)
		if(op == "walk_here"){
			const json::Value &ps = j.get("pos");
			if(!pos_ok(ps))
				return refuse("pos: three numbers within "+
						itos((int)MAX_COORD));
			log_i(MODULE, "%s walks here: (%g, %g, %g)", cs(p.name),
					ps.at(0u).as_number(), ps.at(1u).as_number(),
					ps.at(2u).as_number());
			return to_scene(peer, "", ps.at(0u).as_number(),
					ps.at(1u).as_number(), ps.at(2u).as_number());
		}
		// [KIT_NO_WORLD] no ground, no voxels to write
		// simplified: a prefab's or stamp's voxels are left out silently (no
		// section is loaded to take them: hm_section())
		if(op == "terrain" || op == "set_voxel" || op == "pattern" ||
				op == "regenerate" || op == "region"){
			const World *pw = world_named(p.scene);
			if(pw && pw->world_scene && pw->wp.none())
				return refuse("this scene has no voxels: its kit/terrain's "
						"surface is none (or it has no kit/terrain)");
		}
		if(op == "terrain")
			return terrain(p, peer, j, refuse);
		if(op == "voxel")
			return make_voxel(p, j, refuse);
		if(op == "item")
			return make_item(p, j, refuse);
		if(op == "sound")
			return make_sound(p, j, refuse);
		if(op == "sound_delete")
			return delete_sound(p, j, refuse);
		if(op == "weave")
			return make_weave(p, j, refuse);
		if(op == "weave_delete")
			return delete_weave(p, j, refuse);
		if(op == "set_voxel")
			return edit_voxel(p, peer, j, refuse);
		if(op == "region")
			return region_op(p, peer, j, refuse);
		if(op == "edited")
			return send_edited(peer);
		if(op == "regenerate")
			return regenerate_sections(p, peer, j, refuse);
		if(op == "hm_regenerate")
			return regenerate_heightmap(p, peer, j, refuse);
		if(op == "hm_restore"){
			ss_ why;
			if(!hm_restore(p.name, why))
				return refuse(why);
			send_state(peer);
			return;
		}
		if(op == "try")
			return try_input(p, peer, j, refuse);
		if(op == "watch")
			return watch_op(p, peer, j, refuse);
		if(op == "pattern")
			return pattern_op(p, peer, j, refuse);
		if(op == "copy")
			return copy_op(p, peer, j, refuse);
		if(op == "export")
			return export_package(peer, p, refuse);
		if(op == "export_scene")
			return export_scene(peer, p, j, refuse);
		// [KIT_SCENE_DUPLICATE] {"op": "duplicate_scene", "name"}: the Scenes
		// window's Duplicate, answered as a scene added from a file
		// ("kit:scene"); import_scene()'s history line its only one
		if(op == "duplicate_scene"){
			json::Value a = json::object();
			const ss_ why = duplicate_scene(peer, jstr(j, "name").substr(0, 64),
					a);
			m_edit_what.clear();
			if(!why.empty())
				return refuse(why);
			a.set("ok", true);
			network::send(m_server, peer, "kit:scene", a.stringify());
			return;
		}
		// [KIT_SERVER_PUBLISH]
		if(op == "server_publish")
			return server_publish(peer, p, j, refuse);
		if(op == "aitta_list")
			return aitta_list(peer, j, refuse);
		if(op == "aitta_install")
			return aitta_install(peer, p, j, refuse);
		// [KIT_ITEMS_TAB]
		if(op == "item_delete")
			return delete_item(p, j, refuse);
		// [KIT_PREFAB_ROOT] (no undo: the server's, as a voxel type's)
		if(op == "prefab_rename")
			return rename_prefab(p, j, refuse);
		if(op == "prefab_delete")
			return delete_prefab(p, j, refuse);
		if(op == "give")
			return give_me(p, j, refuse);
		if(op == "restart"){
			Entity *e = nullptr;
			ss_ why;
			Instance *in = instance_arg(j, e, why);
			if(!in)
				return refuse(why);
			if(!m_session.running)
				return refuse("the server is Ended: it is at its start");
			const size_t ci = in - &e->comps[0];
			const uint64_t id = e->id;
			const ss_ type = in->type;
			// Its on_remove first ([KIT] stage 4d): what it made in the
			// round, it may take back
			Run r;
			r.entity = id;
			r.comp = ci;
			r.handler = "on_remove";
			r.by = by_of(p.name);
			run(r);
			auto it = m_entities.find(id);
			if(it == m_entities.end() || ci >= it->second.comps.size())
				return;
			to_start(it->second, ci);
			r.handler = "on_start";
			queue_run(r);
			m_runtime_dirty = true;
			pick_provider();
			log_i(MODULE, "%s restarts entity %s's %s from the start",
					cs(p.name), cs(itos(id)), cs(type));
			add_log(id, "restarted by "+p.name);
			return;
		}
		if(op == "clear_kept"){
			Entity *e = nullptr;
			ss_ why;
			Instance *in = instance_arg(j, e, why);
			if(!in)
				return refuse(why);
			if(m_types[in->type].kept.empty())
				return refuse(in->type+" has no kept state");
			Change c;
			c.kept_id = e->id;
			c.kept_comp = in - &e->comps[0];
			c.kept_before = json::object();
			json::Value after = json::object();
			ss_ how = "cleared by "+p.name, what = in->type+"'s kept state";
			// [KIT_REPORT_1122B] one key (a player's name in kit/records'
			// bests) out of each kept value that is a table, the rest kept
			const json::Value &kv = j.get("key");
			if(!kv.is_undefined()){
				if(!kv.is_string() || kv.as_string().empty())
					return refuse("key: a string");
				const ss_ &key = kv.as_string();
				for(const ss_ &k : m_types[in->type].kept){
					const json::Value &v = in->state.get(k);
					if(!v.is_object() || v.get(key).is_undefined())
						continue;
					c.kept_before.set(k, v);
					json::Value w = v;
					w.del_key(key);
					after.set(k, std::move(w));
				}
				if(!after.size())
					return refuse("no kept entry "+key+" in "+in->type);
				how = "entry "+key+" "+how;
				what = key+" from "+what;
			} else {
				Instance d;
				d.type = in->type;
				d.params = in->params;
				state_defaults(d);
				after = d.state;
				for(const ss_ &k : m_types[in->type].kept)
					if(!in->state.get(k).is_undefined())
						c.kept_before.set(k, in->state.get(k));
			}
			set_kept(*e, c.kept_comp, after, how);
			std::deque<Change> &u = m_undo[p.name];
			u.push_back(c);
			while(u.size() > UNDO_MAX)
				u.pop_front();
			m_edit_what = "Cleared "+what;
			send_state(peer);
			return;
		}
		sv_<std::pair<uint64_t, json::Value>> change;
		ss_ why, what;
		if(op == "undo"){
			std::deque<Change> &u = m_undo[p.name];
			if(u.empty())
				return refuse("nothing of "+p.name+"'s to undo");
			// A regeneration's: once its sections are there again
			bool back = true;
			if(!u.back().regen.empty())
				voxelworld::access(m_server, m_w->world_scene,
						[&](voxelworld::Instance *w){
					for(const pv::Vector3DInt16 &s : u.back().regen)
						back = back && w->is_section_loaded(s) &&
								w->is_section_generated(s);
				});
			if(!back)
				return refuse("the regenerated sections are not generated "
						"again yet");
			const Change c = u.back();
			u.pop_back();
			// [KIT_CUSTOM_TYPES] a custom type's put or delete: the version
			// before back (kept to undo if refused)
			if(!c.local_type.empty()){
				if(!undo_local(c, p, why)){
					m_undo[p.name].push_back(c);
					return refuse(why);
				}
				return;
			}
			// [CRAG_BEST_RESET] a clear_kept's: the kept state before back
			if(c.kept_id){
				auto it = m_entities.find(c.kept_id);
				if(it == m_entities.end() ||
						c.kept_comp >= it->second.comps.size())
					return refuse("entity "+itos(c.kept_id)+"'s component is "
							"gone");
				set_kept(it->second, c.kept_comp, c.kept_before,
						"put back by "+p.name+"'s undo");
				m_edit_what = "Undone: a kept state's clear, "+itos(u.size())+
						" more to undo";
				send_state(peer);
				return;
			}
			// [KIT_HEIGHTMAP_REGEN_LOSS] a regeneration of all: the
			// heightmap before it back
			if(c.hm_restore){
				WorldScope ws(m_w, world_at(c.scene));
				if(!hm_restore(p.name, why))
					return refuse(why);
				send_state(peer);
				return;
			}
			if(c.stroke != -1 && c.stroke != -3){
				undo_terrain(c, p);
				m_edit_what = "Undone: a voxel or terrain edit, "+itos(u.size())+
						" more to undo";
				send_state(peer);
				return;
			}
			// [KIT_SCENE_ADD_LIVE] an added scene's taken away as Remove
			// scene's is
			why = scene_busy(c.before, p.name);
			if(!why.empty()){
				m_undo[p.name].push_back(c);
				return refuse("the undo takes a scene away: "+why);
			}
			// [KIT_DRAFT_TYPES] a publish's types: back before the entities
			TypeRows ignore;
			if(!types_in(c.types, c.before, ignore, why)){
				m_undo[p.name].push_back(c);
				return refuse(why);
			}
			// [KIT_PREFAB_VOXELS] a prefab's place: its voxels too
			if(c.stroke == -3)
				undo_terrain(c, p);
			// [KIT_BUILD_SLICED] its build under way dropped
			build_cancel([&](const SlicedBuild &b){
				return b.bound && b.step == c.serial;
			});
			commit(c.before, nullptr);
			log_i(MODULE, "An undo by %s: %zu entities put back (%zu more "
					"to undo)", cs(p.name), c.before.size(), u.size());
			const ss_ kept = types_out(c.types, ignore);
			if(!kept.empty())
				tell(peer, kept);
			if(!c.types.empty())
				send_state_all();
			m_edit_what = "Undone: "+itos(c.before.size())+" entities "+
					(c.types.empty() ? "" : "and "+itos(c.types.size())+" custom "
					"types ")+"put back, "+itos(u.size())+" more to undo";
			world_check(p.name);
			return;
		}
		m_paste = VoxelPaste();
		m_bench_saved.clear();
		const uint64_t next0 = m_next_id;
		m_edit_next0 = next0;
		uint64_t single = 0;
		if(!build_change(op, j, p, change, what, why) ||
				!rebuilds(change, p, what, why) || !sym_check(change, why) ||
				!single_check(change, why, &single)){
			m_paste.set = false;
			m_follow.clear();
			// [KIT_GENERATORS] a build refused: its ids not taken
			m_next_id = next0;
			// [KIT_SINGLE] the editor's place of one its holder has: that
			// one selected instead (an agent's refused)
			if(single && op == "place" && !agent_of(peer)){
				log_i(MODULE, "An edit (place) by peer %zu refused: %s; entity "
						"%s selected", peer, cs(why), cs(itos(single)));
				json::Value s = json::object();
				s.set("id", (int64_t)single);
				s.set("text", "place: "+why);
				network::send(m_server, peer, "kit:single", s.stringify());
				return;
			}
			return refuse(why);
		}
		if(in_draft())
			for(const auto &c : change){
				const int k = world_or_env(c.first, c.second);
				if(!k || (k == 3 && !active_session()->bench))
					continue;
				m_next_id = next0;
				return refuse(active_session()->bench ? "editing a prefab: "
						"the World and the environment are the game's" :
						k == 1 ? "in a draft: the World is the default round's "
						"(leave the draft to change it)" : "in a draft: the app "
						"root's environment is the default round's; a scene's own "
						"(a kit/environment placed on the scene: on \"scene\") "
						"is the draft's");
			}
		two_way_returns(change, what);
		// [KIT_SYMMETRY] a place's voxels in the authored slice (its sides:
		// the slice and the map are convex), copied into the others after
		symmetry::Config scf;
		auto ssi = m_host.scenes.find(p.scene);
		const Entity *ssym = ssi == m_host.scenes.end() ? nullptr :
				sym_scene(ssi->second, scf);
		if(ssym && m_paste.set){
			auto box_ok = [&](const int o[3], const int n[3]){
				for(int k = 0; k < 4; k++)
					if(!scf.editable(o[0] + (k & 1 ? n[0] - 1 : 0),
							o[2] + (k & 2 ? n[2] - 1 : 0)))
						return false;
				return true;
			};
			int o[3], n[3];
			bool ok = true;
			if(!m_paste.only_clear && m_paste.vox.is_object()){
				placed_box(m_paste.vox, m_paste.base, m_paste.turn, o, n);
				ok = box_ok(o, n);
			}
			if(m_paste.clear)
				ok = ok && box_ok(m_paste.clear_at, m_paste.clear_size);
			if(!ok){
				m_paste.set = false;
				m_follow.clear();
				m_next_id = next0;
				return refuse("its voxels go outside kit/symmetry "+itos(ssym->id)+
						"'s authored slice "+scf.slice);
			}
		}
		// Turned on or changed: its slices' voxels copied after
		std::map<uint64_t, ss_> sym_was;
		for(auto &e : m_entities)
			if(const Instance *si = symmetry_in(e.second))
				sym_was[e.first] = si->params.get("enabled").is_true() ?
						si->params.stringify() : "";
		std::deque<Change> &u = m_undo[p.name];
		commit(change, &u);
		for(auto &e : m_entities){
			const Instance *si = symmetry_in(e.second);
			symmetry::Config cf;
			ss_ cwhy;
			if(!si || !si->params.get("enabled").is_true() || sym_was[e.first] ==
					si->params.stringify() || u.empty() ||
					!sym_config(e.second, cf, cwhy))
				continue;
			Change &nc = u.back();
			nc.stroke = -3;
			nc.scene = scene_of(e.second);
			const SymCounts n = sym_copy(nc.scene, cf, true, &nc, p.name);
			what += ", the slice "+cf.slice+" copied over the others: "+n.text();
			ss_ warnings = sym_parity_entities(e.second, cf);
			if(!warnings.empty())
				warn("kit/symmetry "+itos(e.first)+": "+warnings);
		}
		// [KIT_PREFAB_VOXELS] a place's voxels, with its entities one undo
		if(m_paste.set){
			m_paste.set = false;
			auto si = m_host.scenes.find(p.scene);
			Change &nc = u.back();
			nc.stroke = -3;
			nc.scene = si->second;
			size_t written = 0, missing = 0, unknown = 0, cleared = 0;
			if(m_paste.clear)
				clear_voxels(nc.scene, m_paste.clear_at, m_paste.clear_size, nc,
						p.name, cleared, missing);
			if(!m_paste.only_clear)
				write_voxels(m_paste.vox, nc.scene, m_paste.base, m_paste.turn,
						nc, p.name, written, missing, unknown);
			if(ssym){
				sv_<pv::Vector3DInt32> wrote;
				for(auto &q : nc.cells)
					wrote.push_back(pv::Vector3DInt32(std::get<0>(q.first),
							std::get<1>(q.first), std::get<2>(q.first)));
				size_t images = 0;
				voxelworld::access(m_server, nc.scene, [&](voxelworld::Instance *w){
					images = sym_write(w, nc.scene, scf, wrote, &nc.cells, p.name);
				});
				what += ", "+itos(images)+" images";
			}
			what += ", "+(m_paste.clear ? itos(cleared)+" voxels cleared, " :
					ss_())+itos(written)+" voxels written"+(missing ? ", "+
					itos(missing)+" not loaded" : ss_())+(unknown ? ", "+
					itos(unknown)+" of voxels the scene does not have" : ss_());
			// [KIT_PREFAB_ROOT] with the root's move just before: one undo,
			// its own rows first so that the move's older ones are put last
			if(m_paste.merge && u.size() >= 2){
				Change &was = u[u.size() - 2];
				bool moved = false;
				for(const auto &b : was.before)
					moved = moved || b.first == (uint64_t)json::jint(j, "id", 0);
				if(moved && was.stroke == -1 && was.regen.empty()){
					was.stroke = -3;
					was.scene = nc.scene;
					was.cells = nc.cells;
					was.before.insert(was.before.begin(), nc.before.begin(),
							nc.before.end());
					u.pop_back();
					what += ", one undo with the move";
					send_state(peer); // commit() sent the count before this
				}
			}
		}
		log_i(MODULE, "An edit by %s: %s", cs(p.name), cs(what));
		m_edit_what = what;
		// [KIT_SIDE_SCENERY] (3) what it left where the side view never draws:
		// the builder's notification, the agent's answer
		const ss_ clipped = side_clip_note(change);
		if(!clipped.empty()){
			log_i(MODULE, "%s: %s", cs(p.name), cs(clipped));
			tell(peer, clipped);
		}
		// [KIT_TEXT_PLACEHOLDER] a text's {<word>:...} Kit does not know
		{
			std::set<uint64_t> ids;
			for(const auto &c : change)
				ids.insert(c.first);
			for(const ss_ &w : placeholder_warnings(&ids)){
				log_w(MODULE, "%s's edit: %s", cs(p.name), cs(w));
				tell(peer, w);
			}
		}
		// (commit() sent the state before the World changed: its surface,
		// [KIT_NO_WORLD]'s none, the editor's tools go by)
		if(world_check(p.name))
			for(auto &o : m_peers)
				send_state(o.first);
		if(!m_bench_saved.empty())
			bench_follow(p);
		// [KIT_FREE_PREFAB] every session's objects are the prefab's new model
		if(op == "save_prefab")
			each_session([&]{ sync_free_objects(); });
		// [KIT_SCENES] a new scene: its World, and its maker taken there
		if(op == "new_scene"){
			const ss_ name = jstr(j, "name");
			ss_ hwhy;
			if(!m_worlds.count(name) && !m_host.world_scene.empty() &&
					!host_world_of(name, hwhy))
				warn("scene "+name+": "+hwhy);
			go_to_scene(p, peer, name);
		}
		// [KIT_ROOT_EDIT] An agent whose scene went (it has no body there:
		// scene_busy() passes it): its edits in the game's first scene
		if(op == "remove_scene"){
			const json::Value tree = scene_tree();
			const ss_ first = !m_host.world_scene.empty() ? m_host.world_scene :
					tree.size() ? jstr(tree.at(0), "name") : "";
			for(auto &ap : m_agent_peers){
				auto pi = m_peers.find(ap.first);
				if(pi == m_peers.end() || scene_entity(pi->second.scene))
					continue;
				go_to_scene(pi->second, ap.first, first);
				if(ap.first == peer)
					m_edit_what += "; your edits go to the scene "+first+" now";
			}
		}
	}

	// [KIT_SESSIONS_1] Whether an entity changed is (or becomes) a World's
	// or an environment's: 0 neither, 1 a World's, 2 the app root's
	// environment, 3 a scene's ([KIT_SIDE_SCENERY] (2): a draft may hold
	// that one, its state being the session's as its entities are)
	int Module::world_or_env(uint64_t id, const json::Value &after)
	{
		int k = 0;
		bool root = after.is_object() && json::jint(after, "parent", 0) == 1;
		auto is = [&](const ss_ &t){
			auto ti = m_types.find(t);
			if(ti != m_types.end() && ti->second.world)
				k = 1;
			else if(!k && (t == "kit/environment" ||
					(ti != m_types.end() && ti->second.environment)))
				k = 2;
		};
		auto it = m_entities.find(id);
		if(it != m_entities.end()){
			root = root || it->second.parent == 1;
			for(const Instance &in : it->second.comps)
				is(in.type);
		}
		const json::Value &cs = after.get("components");
		for(unsigned i = 0; cs.is_array() && i < cs.size(); i++)
			is(full_type(jstr(cs.at(i), "type")));
		return k == 2 && !root ? 3 : k;
	}

	// [KIT_SCENES] A two-way teleporter in a change, onto an entity: that
	// entity teleports back (a teleporter put on it, or its own one with no
	// target given this one), in the same undo
	void Module::two_way_returns(sv_<std::pair<uint64_t, json::Value>> &change,
			ss_ &what)
	{
		const size_t n = change.size();
		for(size_t ci = 0; ci < n; ci++){
			const uint64_t id = change[ci].first;
			if(!change[ci].second.is_object())
				continue;
			Entity e;
			ss_ why;
			if(!entity_from_json(change[ci].second, e, why))
				continue;
			for(const Instance &in : e.comps){
				const json::Value &tv = in.params.get("target");
				if(in.type != "kit/teleporter" ||
						!in.params.get("two_way").is_true() ||
						!tv.is_number() || tv.as_number() < 2)
					continue;
				const uint64_t tid = (uint64_t)tv.as_number();
				auto ti = m_entities.find(tid);
				bool in_change = false;
				for(auto &c : change)
					in_change = in_change || c.first == tid;
				if(tid == id || in_change || ti == m_entities.end() ||
						!ti->second.has_pos || !ti->second.kind.empty())
					continue;
				Entity t = ti->second;
				Instance *back = nullptr;
				for(Instance &ti2 : t.comps)
					if(ti2.type == "kit/teleporter")
						back = &ti2;
				if(back){
					const json::Value &bt = back->params.get("target");
					if((bt.is_number() && bt.as_number() != 0) ||
							jstr(back->params, "scene") != "")
						continue;
					back->params.set("target", (int64_t)id);
				} else {
					Instance r = in;
					r.links.clear();
					r.overrides.clear();
					r.params = in.params.deepcopy();
					r.params.set("target", (int64_t)id);
					r.params.set("two_way", false);
					r.params.set("scene", "");
					t.comps.push_back(r);
				}
				change.push_back(std::make_pair(tid, entity_json(t)));
				what += ", a teleporter back on entity "+itos(tid);
			}
		}
	}

	// [KIT_SCENES] A scene of the composition, a name of letters, digits
	// and _: its entity, and its World the current scene's copied ("copy")
	// or none ([KIT_NO_WORLD]; the World type's defaults where the app says
	// so, Host::world_default); the app makes it
	// (Host::make_scene). simplified: an undo takes the entities back, the
	// app's scene stays (empty, unused)
	bool Module::new_scene_change(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		const ss_ name = jstr(j, "name");
		if(!m_host.make_scene){
			why = "the app makes no scenes";
			return false;
		}
		if(name.empty() || name.size() > 32 || !name_ok(name)){
			why = "a scene's name is 1 to 32 letters, digits and _";
			return false;
		}
		if(scene_id(name)){
			why = "there is a scene "+name+" already";
			return false;
		}
		// [KIT_SCENE_TREE] "parent": under that scene ("" or none: the root)
		const ss_ up = jstr(j, "parent").substr(0, 64);
		const uint64_t up_id = up.empty() ? 1 : scene_id(up);
		if(!up_id){
			why = "parent: no scene "+up;
			return false;
		}
		if(!m_host.scenes.count(name) && !make_scene(name, why))
			return false;
		const uint64_t sid = m_next_id++;
		json::Value e = json::object();
		e.set("id", (int64_t)sid);
		e.set("parent", (int64_t)up_id);
		e.set("name", name);
		e.set("kind", "scene");
		change.push_back(std::make_pair(sid, e));
		what = "made the scene "+name+(up.empty() ? ss_() : " under "+up);
		if(!j.get("copy").is_true() || m_host.world_scene.empty())
			return true;
		// The current scene's World entity, copied
		const uint64_t cur = scene_id(p.scene);
		for(auto &pe : m_entities){
			const Entity &we = pe.second;
			if(!cur || we.parent != cur || we.has_pos)
				continue;
			bool is_world = false;
			for(const Instance &i : we.comps)
				is_world = is_world || (m_types.count(i.type) &&
						m_types[i.type].world);
			if(!is_world)
				continue;
			Entity c = we;
			c.id = m_next_id++;
			c.parent = sid;
			c.prefab = json::Value();
			for(Instance &i : c.comps)
				i.links.clear();
			change.push_back(std::make_pair(c.id, entity_json(c)));
			what += ", its World "+p.scene+"'s copied";
			break;
		}
		return true;
	}

	// [KIT_SCENE_TREE] {"op": "parent", "id": a scene's entity, "parent": a
	// scene's (0: the root)}: the scene (and what is under it) under that
	// one; not under itself or a scene under it
	bool Module::scene_parent_change(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		auto si = m_entities.find((uint64_t)json::jint(j, "id", 0));
		const int64_t to_id = json::jint(j, "parent", 0);
		const uint64_t to = to_id <= 1 ? 1 : (uint64_t)to_id;
		auto ti = m_entities.find(to);
		if(si == m_entities.end() || si->second.kind != "scene"){
			why = "id: no scene";
			return false;
		}
		const Entity &s = si->second;
		if(to != 1 && (ti == m_entities.end() || ti->second.kind != "scene")){
			why = "parent: entity "+itos(to)+" is not a scene (a scene goes under "
					"the root or a scene)";
			return false;
		}
		for(uint64_t id = to; id > 1;){
			auto it = m_entities.find(id);
			if(id == s.id){
				why = "parent: "+(to == s.id ? ss_("the scene itself") :
						"a scene under "+s.name);
				return false;
			}
			if(it == m_entities.end())
				break;
			id = it->second.parent;
		}
		if(to == s.parent){
			why = "the scene "+s.name+" is under "+(to == 1 ? ss_("the root") :
					ti->second.name)+" already";
			return false;
		}
		json::Value after = entity_json(s);
		after.set("parent", (int64_t)to);
		change.push_back(std::make_pair(s.id, after));
		what = "put the scene "+s.name+" under "+(to == 1 ? ss_("the root") :
				"the scene "+ti->second.name);
		return true;
	}

	// [KIT_SCENE_TREE] The scenes as a tree, each before those under it (by
	// id among siblings): [{name, id, up (the scene it is under, "" the
	// root), depth}]
	json::Value Module::scene_tree()
	{
		json::Value out = json::array();
		std::function<void(uint64_t, const ss_&, int)> under =
				[&](uint64_t parent, const ss_ &up, int depth){
			for(auto &e : m_entities){
				if(e.second.kind != "scene" || e.second.parent != parent ||
						depth > 64)
					continue;
				json::Value s = json::object();
				s.set("name", e.second.name);
				s.set("id", (int64_t)e.first);
				s.set("up", up);
				s.set("depth", (int64_t)depth);
				out.append(s);
				under(e.first, e.second.name, depth + 1);
			}
		};
		under(1, "", 0);
		return out;
	}

	// [KIT_SCENE_ADD_LIVE] Why a change taking a scene away is refused: the
	// players in it (its sessions' copies too) other than `by`, or `by`
	// there; "" none
	ss_ Module::scene_busy(const sv_<std::pair<uint64_t, json::Value>> &change,
			const ss_ &by)
	{
		for(const auto &c : change){
			auto e = m_entities.find(c.first);
			if(!c.second.is_null() || e == m_entities.end() ||
					e->second.kind != "scene")
				continue;
			const ss_ &n = e->second.name;
			size_t on = 0;
			bool self = false;
			for(auto &p : m_peers){
				const ss_ &s = p.second.scene;
				// (an agent has no body: its edits' scene only; [KIT_ROOT_EDIT]
				// nor the server's camera playing no one)
				if((s != n && s.compare(0, n.size() + 1, n+"~") != 0) ||
						m_agent_peers.count(p.first) || (p.first == m_cam.peer &&
						m_cam.play.empty()))
					continue;
				if(p.second.name == by)
					self = true;
				else
					on++;
			}
			if(on)
				return itos(on)+(on == 1 ? " player" : " players")+" on it: "
						"unlist it; they leave as they finish";
			if(self)
				return "you are in the scene "+n+": go to another first";
		}
		return "";
	}

	// [KIT_SCENE_ADD_LIVE] {"op": "remove_scene", "name"}: a scene and all
	// under it taken away, one undo (its World, rows and types stay, as an
	// added one's undo leaves them); the World's own scene stays
	bool Module::remove_scene_change(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		const ss_ name = jstr(j, "name").substr(0, 64);
		const uint64_t sid = scene_id(name);
		if(!sid){
			why = "no scene "+name;
			return false;
		}
		if(name == m_host.world_scene){
			why = "the scene "+name+" is the game's first: it stays";
			return false;
		}
		// [KIT_SCENE_TREE] not with scenes under it
		ss_ under;
		for(auto &e : m_entities)
			if(e.second.kind == "scene" && e.second.parent == sid)
				under += (under.empty() ? "" : ", ")+e.second.name;
		if(!under.empty()){
			why = "the scene "+name+" has scenes under it ("+under.substr(0, 200)+
					"): remove them or put them elsewhere first";
			return false;
		}
		delete_change(sid, change);
		if(change.empty()){
			why = "the scene "+name+" has past "+itos(MAX_ENTITIES)+" entities";
			return false;
		}
		why = scene_busy(change, p.name);
		if(!why.empty())
			return false;
		what = "removed the scene "+name+" ("+itos(change.size())+
				" entities changed)";
		return true;
	}

	// A builder to another scene of the composition: where they last were
	// in it, else its World's spawn
	void Module::go_to_scene(Peer &p, size_t peer, const ss_ &name)
	{
		// [KIT_AGENTS] an agent has no body: the scene its edits are in
		if(m_agent_peers.count(peer)){
			log_i(MODULE, "%s goes to the scene %s", cs(p.name), cs(name));
			p.scene = name;
			return;
		}
		m_scene_pos[std::make_pair(p.name, p.scene)] =
				{{p.pos[0], p.pos[1], p.pos[2]}};
		auto it = m_scene_pos.find(std::make_pair(p.name, name));
		double x = 0.5, y = 1, z = 0.5;
		if(it != m_scene_pos.end()){
			x = it->second[0];
			y = it->second[1];
			z = it->second[2];
		} else {
			scene_spawn(name, x, y, z);
		}
		to_scene(peer, name, x, y, z);
	}

	// A player put at x, y, z of a scene: their own, put now; another,
	// by the app (kit:change_scene)
	void Module::to_scene(size_t peer, const ss_ &scene, double x, double y,
			double z, double look)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return;
		if(scene.empty() || scene == pi->second.scene){
			if(m_host.controls)
				put_player(peer, x, y, z, look);
			else
				m_server->emit_event("kit:move_player",
						new MovePlayer(peer, x, y, z, look));
			return;
		}
		log_i(MODULE, "%s goes to the scene %s at (%g, %g, %g)",
				cs(pi->second.name), cs(scene), x, y, z);
		change_scene(new ChangeScene(peer, app_scene(scene, m_active), x, y, z,
				look));
	}

	void Module::switch_scene(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ name = jstr(j, "name");
		if(!scene_id(name) || !m_host.scenes.count(name))
			return refuse("no scene "+name.substr(0, 64));
		if(name == p.scene)
			return refuse("already in the scene "+name);
		if(!m_host.make_scene)
			return refuse("the app moves no one between scenes");
		go_to_scene(p, peer, name);
	}

	// An id in a client's packet: a whole number of an entity that is there
	Entity* Module::entity_arg(const json::Value &j, const char *key, ss_ &why)
	{
		const json::Value &v = j.get(key);
		if(!v.is_number() || v.as_number() != std::floor(v.as_number()) ||
				v.as_number() < 2 || v.as_number() > 9e15){
			why = ss_(key)+": an entity's id";
			return nullptr;
		}
		auto it = m_entities.find((uint64_t)v.as_number());
		if(it == m_entities.end()){
			why = ss_(key)+": no entity "+v.stringify()+(m_removed.count(
					(uint64_t)v.as_number()) ? " in the round (play removed "
					"it; it is back at End)" : "");
			return nullptr;
		}
		// Edits are the composition's ([KIT] stage 4d)
		if(!authored(it->second)){
			why = ss_(key)+": entity "+v.stringify()+" is "+(it->second.made ?
					"made in play" : "a player's")+", not the composition's";
			return nullptr;
		}
		return &it->second;
	}

	// An instance of an entity in a client's packet: "id" and "comp"
	Instance* Module::instance_arg(const json::Value &j, Entity *&e, ss_ &why)
	{
		e = entity_arg(j, "id", why);
		if(!e)
			return nullptr;
		const json::Value &v = j.get("comp");
		if(!v.is_number() || v.as_number() != std::floor(v.as_number()) ||
				v.as_number() < 0 || v.as_number() >= e->comps.size()){
			why = "comp: entity "+itos(e->id)+" has "+itos(e->comps.size())+
					" components";
			return nullptr;
		}
		return &e->comps[(size_t)v.as_number()];
	}

	// [KIT_NESTING] An edit's "parent" (optional; 0 or none: the scene):
	// a positioned authored entity of the editor's scene, room under it
	// for `height` levels more; [KIT_PANEL_PARENT] or a panel, for a
	// `ui_child` only (the panel has no position, a UI element no use for
	// one). [KIT_AGENT_VISUALS] The editor's scene's own entity is 0 too.
	// [KIT_ROOT_EDIT] root_ok: "root" (or 1) is the app root, parent 1.
	// false with why
	bool Module::parent_arg(const json::Value &j, const Peer &p, uint64_t &parent,
			ss_ &why, int height, bool ui_child, bool root_ok)
	{
		parent = 0;
		const json::Value &v = j.get("parent");
		if(v.is_undefined() || (v.is_number() && (v.as_number() == 0 ||
				v.as_number() == (double)scene_entity(p.scene))))
			return true;
		if((v.is_string() && v.as_string() == "root") ||
				(v.is_number() && v.as_number() == 1)){
			parent = 1;
			if(!root_ok)
				why = "parent: a prefab's copy goes in a scene, not on the app root";
			return root_ok;
		}
		Entity *e = entity_arg(j, "parent", why);
		if(!e)
			return false;
		ss_ scene;
		scene_of(*e, &scene);
		const bool panel = is_panel(*e);
		if(panel && !ui_child){
			why = "parent: only a UI element goes under the panel "+itos(e->id);
			return false;
		}
		if((!e->has_pos && !panel) || !e->kind.empty()){
			why = "parent: entity "+itos(e->id)+" has no position";
			return false;
		}
		// ([KIT_SCENE_PACKAGES] a root panel, every scene's, from any)
		if(scene != p.scene && !(panel && root_ui(*e))){
			why = "parent: entity "+itos(e->id)+" is in another scene";
			return false;
		}
		if(depth(e->id) - depth(scene_entity(scene)) + height > MAX_NEST){
			why = "parent: entity "+itos(e->id)+" is "+itos(MAX_NEST)+
					" levels deep";
			return false;
		}
		parent = e->id;
		return true;
	}

	// How many levels an entity and those under it are
	int Module::height_of(uint64_t id, int d)
	{
		int h = 1;
		if(d > MAX_NEST + 2)
			return h;
		for(auto &o : m_entities)
			if(o.second.parent == id && o.first != id)
				h = std::max(h, 1 + height_of(o.first, d + 1));
		return h;
	}

	// [KIT_ROOT_EDIT] Why an entity (and what is under it) may not be on the
	// app root, "" if it may: the root's are every scene's and have no
	// position (a game-wide lobby, its screens, a root type); a World is
	// its scene's
	ss_ Module::off_root(const Entity &e)
	{
		for(const Instance &in : e.comps){
			auto t = m_types.find(in.type);
			if(t != m_types.end() && t->second.world)
				return in.type+" is a World: its scene's";
		}
		if(e.has_pos || (!no_position(e) && !root_type(e)))
			return "entity "+itos(e.id)+" has a position: the app root holds "
					"what has none (a kit/lobby, a kit/ui_panel with what is in "
					"it, a root type)";
		return "";
	}

	// [KIT_NESTING] {"op": "parent", "id": n, "parent": m (0: the scene)}:
	// the entity (and what is under it) under m, where it is in the world
	// kept; m not it nor under it. [KIT_ROOT_EDIT] m "root" (or 1): onto
	// the app root, one with no position; one there is the editor's from
	// any scene, 0 putting it into the editor's
	bool Module::parent_change(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		Entity *e = entity_arg(j, "id", why);
		if(!e)
			return false;
		// ([KIT_ROOT_EDIT] a root type's too: the root or a scene)
		const bool rt = root_type(*e) && !no_position(*e) && !e->has_pos;
		if((!e->has_pos && !no_position(*e) && !rt) || !e->kind.empty()){
			why = "entity "+itos(e->id)+" has no position";
			return false;
		}
		ss_ scene;
		scene_of(*e, &scene);
		if(scene != p.scene && !on_root(*e)){
			why = "entity "+itos(e->id)+" is in another scene";
			return false;
		}
		uint64_t parent = 0;
		if(!parent_arg(j, p, parent, why, height_of(e->id), is_ui_element(*e),
				true))
			return false;
		if(parent == 1)
			why = off_root(*e);
		else if(rt && parent)
			why = "parent: entity "+itos(e->id)+" is of a root type: it goes on "
					"the app root or on a scene (0)";
		if(!why.empty())
			return false;
		if(parent == e->id || under_one_of(parent, {e->id})){
			why = "parent: entity "+itos(parent)+" is "+(parent == e->id ?
					"itself" : "under it");
			return false;
		}
		const uint64_t to = parent ? parent : scene_entity(p.scene);
		if(!to){
			why = "the editor is in no scene of the composition's";
			return false;
		}
		if(to == e->parent){
			why = "entity "+itos(e->id)+" is "+(to == 1 ? ss_("on the app root") :
					"under "+itos(to))+" already";
			return false;
		}
		json::Value after = entity_json(*e);
		after.set("parent", (int64_t)to);
		if(e->has_pos){
			double w[3];
			Turn wq;
			world_of(*e, w, &wq);
			json::Value pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append(grid(w[k]));
			after.set("pos", pos);
			row_turn(after, wq);
			localize(after);
		}
		change.push_back(std::make_pair(e->id, after));
		what = "put "+itos(e->id)+(parent == 1 ? ss_(" on the app root") :
				" under "+(parent ? itos(parent) : "the scene "+p.scene));
		return true;
	}

	// An entity's delete as a change: it gone ([KIT_NESTING] and what is
	// under it), and the links to them from the other authored entities, and
	// the parameters naming them 0 (a kit/controls' frame: the game's next
	// load was refused)
	void Module::delete_change(uint64_t id,
			sv_<std::pair<uint64_t, json::Value>> &change)
	{
		const sv_<uint64_t> g = group_of(id, MAX_ENTITIES);
		const std::set<uint64_t> gone(g.begin(), g.end());
		for(uint64_t x : g)
			change.push_back(std::make_pair(x, json::null()));
		sm_<ss_, sv_<ss_>> params; // (each type's that name an entity)
		for(auto &o : m_entities){
			if(gone.count(o.first) || !authored(o.second))
				continue;
			bool named = false;
			for(const Instance &in : o.second.comps){
				for(const Link &l : in.links)
					named = named || gone.count(l.to);
				if(!params.count(in.type))
					params[in.type] = entity_params(in.type);
				for(const ss_ &k : params[in.type])
					named = named || gone.count(
							(uint64_t)json::jint(in.params, k.c_str(), 0));
			}
			if(!named)
				continue;
			Entity copy = o.second;
			for(Instance &in : copy.comps){
				in.links.erase(std::remove_if(in.links.begin(),
						in.links.end(), [&](const Link &l){
					return gone.count(l.to) > 0;
				}), in.links.end());
				in.params = in.params.deepcopy(); // (the entity's own else)
				for(const ss_ &k : params[in.type])
					if(gone.count((uint64_t)json::jint(in.params, k.c_str(), 0)))
						in.params.set(k, 0);
			}
			change.push_back(std::make_pair(o.first, entity_json(copy)));
		}
	}

	// What an editor's op changes: each entity after it (null: gone).
	// Everything in it is checked here; the client is trusted with nothing
	bool Module::build_change(const ss_ &op, const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		if(op == "place" && (!j.get("prefab").is_undefined() ||
				j.get("clipboard").is_true()))
			return place_prefab(j, p, change, what, why);
		if(op == "new_scene")
			return new_scene_change(j, p, change, what, why);
		if(op == "remove_scene")
			return remove_scene_change(j, p, change, what, why);
		// [KIT_SCENE_ADD_LIVE] {"op": "list_scene", "name", "on"}: its
		// kit/scene_info's listed set, as the inspector's set
		if(op == "list_scene"){
			const ss_ name = jstr(j, "name").substr(0, 64);
			const uint64_t sid = scene_id(name);
			for(auto &x : m_entities){
				if(!sid || x.second.parent != sid || x.second.has_pos)
					continue;
				for(size_t i = 0; i < x.second.comps.size(); i++){
					if(x.second.comps[i].type != "kit/scene_info")
						continue;
					json::Value s = json::object();
					s.set("id", (int64_t)x.first);
					s.set("comp", (int64_t)i);
					s.set("param", "listed");
					s.set("value", j.get("on").is_true());
					return build_change("set", s, p, change, what, why);
				}
			}
			why = sid ? "the scene "+name+" has no kit/scene_info (Game): add "
					"one to it" : "no scene "+name;
			return false;
		}
		if(op == "save_prefab")
			return save_prefab(j, p, change, what, why);
		// [KIT_PREFAB_ROOT] (and prefab_rename, prefab_delete: on_edit_u())
		if(op == "stamp")
			return stamp(j, p, change, what, why);
		if(op == "prefab_detach")
			return detach_prefab(j, change, what, why);
		if(op == "prefab_reset")
			return reset_param(j, change, what, why);
		if(op == "place"){
			const ss_ type = jstr(j, "type");
			if(!m_palette.count(type)){
				why = "no type \""+type.substr(0, 64)+"\" in the palette";
				return false;
			}
			if(m_types[type].decl.get("component").is_true()){
				why = type+" has no place: add it to an entity";
				return false;
			}
			if(!pos_ok(j.get("pos"))){
				why = "pos: three numbers within "+itos((int)MAX_COORD);
				return false;
			}
			const ss_ name = jstr(j, "name");
			if(name.size() > 64 || std::any_of(name.begin(), name.end(),
					[](unsigned char c){ return c < 32 || c == 127; })){
				why = "name: one line of 64 bytes at most";
				return false;
			}
			if(m_entities.size() >= MAX_ENTITIES){
				why = "the composition has "+itos(MAX_ENTITIES)+" entities";
				return false;
			}
			// In the scene the app placed the editor in, or a game-wide
			// type (root) on the app root, no position. [KIT_SCENES] A
			// World on the scene itself, no position (each scene's own),
			// and a root type asked "on": "scene" (an environment of the
			// scene's own)
			// [KIT_ENVIRONMENT] an environment on the root, the scene's
			// own once the root has one. [KIT_SIDE_SCENERY] (1) In a game
			// of more than one scene the scene's own (placed while editing
			// one scene, it darkened the others' sky), and in a draft (2):
			// the root's is the default round's there; "on" or parent "root"
			// the root's
			const json::Value &pv = j.get("parent");
			const bool ask_root = jstr(j, "on") == "root" || (pv.is_string() &&
					pv.as_string() == "root") || (pv.is_number() &&
					pv.as_number() == 1);
			size_t scenes = 0;
			for(auto &e : m_entities)
				scenes += e.second.kind == "scene";
			const bool env = m_types[type].environment;
			const bool on_scene = m_types[type].world ||
					(m_types[type].root && jstr(j, "on") == "scene") ||
					(env && !ask_root && (env_at(1) || scenes > 1 ||
					(in_draft() && !active_session()->bench)));
			const bool root = m_types[type].root;
			// [KIT_NO_WORLD_TYPES] The scene's, or under that entity, no position
			const bool no_pos = m_types[type].no_position;
			// [KIT_NESTING] "parent": under that entity, pos the world's
			// (a type the root or the scene has, as ever). [KIT_ROOT_EDIT]
			// "root": one with no position on the app root, every scene's
			uint64_t under = 0;
			if(!root && !on_scene && !parent_arg(j, p, under, why, 1,
					no_pos && m_types[type].decl.get("ui").is_object(), true))
				return false;
			if(under == 1 && !no_pos){
				why = type+" has a position: the app root holds what has none "
						"(a kit/lobby, a kit/ui_panel with what is in it, a root type)";
				return false;
			}
			const bool app = root || under == 1;
			uint64_t scene = 0;
			for(auto &e : m_entities)
				if(e.second.kind == "scene" && e.second.name == p.scene)
					scene = e.first;
			if(!scene && (!app || on_scene)){
				why = "the editor is in no scene of the composition's";
				return false;
			}
			const uint64_t id = m_next_id++;
			json::Value e = json::object();
			e.set("id", (int64_t)id);
			e.set("parent", (int64_t)(on_scene ? scene : app ? 1 :
					under ? under : scene));
			e.set("name", name.empty() ? type+" "+itos(id) : name);
			json::Value pos = json::array();
			for(unsigned k = 0; k < 3; k++)
				pos.append(grid(j.get("pos").at(k).as_number()));
			if(!app && !no_pos){
				e.set("pos", pos);
				// [KIT_TOP_DOWN] (4) "pitch": turned so in the world (a
				// kit/polygon drawn in the plan view lies flat, pitch 90)
				const json::Value &pt = j.get("pitch"), &yw = j.get("yaw");
				if((pt.is_number() || yw.is_number()) && std::isfinite(
						pt.as_number()) && std::isfinite(yw.as_number()))
					row_turn(e, yw.as_number(), pt.as_number(), 0);
				localize(e);
			}
			json::Value comp = json::object();
			comp.set("type", type);
			// [KIT_ITEMS_TAB] "params": set at the place (an item dragged
			// in: a kit/pickup of it), each checked as "set" checks it
			const json::Value &ps = j.get("params");
			if(ps.is_object()){
				json::Value own = json::object(), ov = json::array();
				for(json::Iterator it(ps); it; ++it){
					const json::Value &decl = m_types[type].decl.
							get("params").get(it.key());
					const ss_ bad = decl.is_object() ?
							check_param(decl, *it) : "not a parameter of it";
					if(!bad.empty()){
						why = type+"'s "+it.key().substr(0, 64)+" is "+bad;
						return false;
					}
					own.set(it.key(), *it);
					// [KIT_ENV_INHERIT] a scene's environment's own
					if(env && on_scene)
						ov.append(it.key());
				}
				comp.set("params", own);
				if(ov.size())
					comp.set("overrides", ov);
			}
			json::Value comps = json::array();
			comps.append(comp);
			e.set("components", comps);
			change.push_back(std::make_pair(id, e));
			what = "placed "+type+" "+itos(id)+(on_scene ? " on the scene "+
					p.scene : app ? ss_(" on the app root") : no_pos ?
					ss_(", no position") : " at "+pos.stringify())+
					(under > 1 ? " under "+itos(under) :
					ss_())+(ps.is_object() ? " with "+
					comp.get("params").stringify() : ss_())+
					(!env ? ss_() : on_scene ? " (this scene's own environment: "
					"each parameter not set on it from above, the app root's)" :
					" (every scene's environment but those with their own)");
			return true;
		}
		if(op == "move" && !j.get("ids").is_undefined())
			return move_group(j, change, what, why);
		if(op == "move"){
			Entity *e = entity_arg(j, "id", why);
			if(!e)
				return false;
			if(!e->has_pos || !e->kind.empty()){
				why = "entity "+itos(e->id)+" has no position to move";
				return false;
			}
			if(!pos_ok(j.get("pos"))){
				why = "pos: three numbers within "+itos((int)MAX_COORD);
				return false;
			}
			const json::Value &yaw = j.get("yaw");
			const char *angles[] = {"yaw", "pitch", "roll"};
			bool turned = false;
			for(const char *k : angles){
				const json::Value &v = j.get(k);
				if(!v.is_undefined() && (!v.is_number() ||
						!std::isfinite(v.as_number()))){
					why = ss_(k)+": a number of degrees";
					return false;
				}
				turned = turned || !v.is_undefined();
			}
			json::Value after = entity_json(*e);
			json::Value pos = json::array();
			for(unsigned k = 0; k < 3; k++)
				pos.append(grid(j.get("pos").at(k).as_number()));
			after.set("pos", pos);
			// [KIT_NESTING] pos and turn the world's: its parent's frame's
			// kept (what is under it goes with it). An angle left out: as it
			// is in the world
			double w[3], wa[3];
			Turn wq;
			world_of(*e, w, &wq);
			wq.angles(wa[0], wa[1], wa[2]);
			for(int k = 0; k < 3; k++)
				if(j.get(angles[k]).is_number())
					wa[k] = j.get(angles[k]).as_number();
			row_turn(after, wa[0], wa[1], wa[2]);
			localize(after);
			if(!turned)
				row_turn(after, e->yaw, e->pitch, e->roll);
			change.push_back(std::make_pair(e->id, after));
			what = "moved "+itos(e->id)+" to "+pos.stringify()+
					(yaw.is_number() ? ", turned to "+
					json::Value(norm_yaw(yaw.as_number())).stringify() : ss_());
			for(const char *k : {"pitch", "roll"})
				if(j.get(k).is_number())
					what += ", "+ss_(k)+" "+json::Value(
							norm_yaw(j.get(k).as_number())).stringify();
			return true;
		}
		// [KIT_SIGNALS_VIEW] {"op": "rename", "id", "name"}: the name a builder
		// reads it by, kept as the rest of the row is; "" back to its type's
		// and id. A scene's name is what it is found by: not that
		if(op == "rename"){
			Entity *e = entity_arg(j, "id", why);
			if(!e)
				return false;
			if(!e->kind.empty()){
				why = "entity "+itos(e->id)+" is a "+e->kind;
				return false;
			}
			ss_ name;
			for(char c : jstr(j, "name"))
				if((unsigned char)c >= 32 && c != 127)
					name += c;
			if(name.size() > 64){
				// (not left in the middle of a UTF-8 sequence)
				size_t end = 64;
				while(end > 0 && ((unsigned char)name[end] & 0xc0) == 0x80)
					end--;
				name = name.substr(0, end);
			}
			if(name.empty())
				name = (e->comps.empty() ? ss_("entity") : e->comps[0].type)+" "+
						itos(e->id);
			Entity copy = *e;
			copy.name = name;
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			what = "renamed "+itos(e->id)+" to "+name;
			return true;
		}
		// [KIT_AGENT_VISUALS] {"op": "comments", "id", "text"}: an entity's
		// comments (a scene's too), "" none, MAX_COMMENTS bytes at most
		if(op == "comments"){
			Entity *e = entity_arg(j, "id", why);
			if(!e)
				return false;
			if(!j.get("text").is_string()){
				why = "text: a string";
				return false;
			}
			const ss_ text = clean_comments(j.get("text").as_string());
			if(text.size() > MAX_COMMENTS){
				why = "text: "+itos(MAX_COMMENTS)+" bytes at most, it is "+
						itos(text.size());
				return false;
			}
			if(text == e->comments){
				why = "entity "+itos(e->id)+" has those comments already";
				return false;
			}
			Entity copy = *e;
			copy.comments = text;
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			what = text.empty() ? "cleared "+itos(e->id)+"'s comments" :
					"set "+itos(e->id)+"'s comments ("+itos(text.size())+
					" bytes)";
			return true;
		}
		// [KIT_API_1] {"op": "clear_old_params", "id", "comp"}: what a
		// migrate left out of that component, gone
		if(op == "clear_old_params"){
			Entity *e = nullptr;
			Instance *in = instance_arg(j, e, why);
			if(!in)
				return false;
			if(in->old_params.is_undefined()){
				why = "entity "+itos(e->id)+"'s "+in->type+" has no old_params";
				return false;
			}
			Entity copy = *e;
			copy.comps[in - &e->comps[0]].old_params = json::Value();
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			what = "cleared "+itos(e->id)+"'s "+in->type+"'s old_params";
			return true;
		}
		if(op == "add_component" || op == "remove_component" ||
				op == "move_component")
			return component_change(op, j, change, what, why);
		if(op == "duplicate")
			return duplicate(j, p, change, what, why);
		if(op == "parent"){
			// [KIT_SCENE_TREE] a scene: under the root or another scene
			auto si = m_entities.find((uint64_t)json::jint(j, "id", 0));
			if(si != m_entities.end() && si->second.kind == "scene")
				return scene_parent_change(j, change, what, why);
			return parent_change(j, p, change, what, why);
		}
		if(op == "delete"){
			Entity *e = entity_arg(j, "id", why);
			if(!e)
				return false;
			if(!e->kind.empty()){
				why = "entity "+itos(e->id)+" is a "+e->kind;
				return false;
			}
			for(auto &o : m_entities)
				if(o.second.parent == e->id && !authored(o.second)){
					why = "entity "+itos(e->id)+" has entities of play's or "
							"a player under it";
					return false;
				}
			delete_change(e->id, change);
			size_t under = 0;
			for(auto &c : change)
				under += c.second.is_null() && c.first != e->id ? 1 : 0;
			what = "deleted "+itos(e->id)+(under ? " and "+itos(under)+
					" under it" : "")+(change.size() > under + 1 ? ", "+
					itos(change.size() - under - 1)+" links' ends" : "");
			return true;
		}
		// [KIT_GENERATORS] (4z37f) {"op": "build", "id", "comp", "params"}: a
		// generator run (the editor's Run, run_generator): its parameters set
		// first if given, each checked, then built again whether they changed
		// or not (rebuilds()): one change, one undo
		if(op == "build"){
			Entity *e = nullptr;
			Instance *in = instance_arg(j, e, why);
			if(!in)
				return false;
			if(!m_types[in->type].handlers.count("on_build")){
				why = "entity "+itos(e->id)+"'s "+in->type+" is not a generator "
						"(no on_build)";
				return false;
			}
			const json::Value &ps = j.get("params");
			if(!ps.is_undefined() && !ps.is_object() && !(ps.is_array() &&
					!ps.size())){
				why = "params: an object of its parameters' values";
				return false;
			}
			const size_t ci = in - &e->comps[0];
			Entity copy = *e;
			copy.comps[ci].params = copy.comps[ci].params.deepcopy();
			what = "ran "+itos(e->id)+"'s "+in->type;
			const json::Value pobj = ps.is_object() ? ps : json::object();
			for(json::Iterator it(pobj); it; ++it){
				const json::Value &decl = m_types[in->type].decl.get("params").
						get(it.key());
				const ss_ bad = !decl.is_object() ? ss_("no parameter of it") :
						check_set_param(decl, *it);
				if(!bad.empty()){
					why = in->type+"'s "+it.key().substr(0, 64)+": "+bad;
					return false;
				}
				copy.comps[ci].params.set(it.key(), *it);
				what += ", "+it.key()+" "+cut_utf8((*it).stringify(), 60);
			}
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			m_force_build = e->id;
			return true;
		}
		if(op == "set"){
			Entity *e = nullptr;
			Instance *in = instance_arg(j, e, why);
			if(!in)
				return false;
			// [KIT_ENV_INHERIT] a scene's environment: what is set on it its
			// own (its overrides), the rest the one's above; "inherit": true
			// makes param the one's above again (its value the default)
			const bool env_scene = e->parent != 1 && env_on(*e) == in;
			if(j.get("inherit").is_true()){
				const ss_ param = jstr(j, "param");
				if(!env_scene){
					why = "inherit: only a scene's kit/environment has its "
							"parameters from above";
					return false;
				}
				if(!in->overrides.count(param)){
					why = "its "+param.substr(0, 64)+" is not its own: it is "
							"the one's above already";
					return false;
				}
				const size_t ci = in - &e->comps[0];
				Entity copy = *e;
				copy.comps[ci].params = copy.comps[ci].params.deepcopy();
				copy.comps[ci].params.set(param, m_types[in->type].decl.
						get("params").get(param).get("default"));
				copy.comps[ci].overrides.erase(param);
				change.push_back(std::make_pair(e->id, entity_json(copy)));
				what = "entity "+itos(e->id)+"'s "+in->type+" "+param+
						" is the one's above again";
				return true;
			}
			// [KIT_AGENT_VISUALS] "params": {name: value, ...}, several of the
			// component's at once: each checked first, one change
			const json::Value &many = j.get("params");
			if(!many.is_undefined() && (!many.is_object() || !many.size() ||
					!j.get("param").is_undefined())){
				why = "params: an object of at least one parameter's value, "
						"without param";
				return false;
			}
			sv_<std::pair<ss_, json::Value>> sets;
			if(many.is_object())
				for(json::Iterator it(many); it; ++it)
					sets.push_back(std::make_pair(it.key(), *it));
			else
				sets.push_back(std::make_pair(jstr(j, "param"), j.get("value")));
			const size_t ci = in - &e->comps[0];
			Entity copy = *e;
			// (its own params: a copy of the Value shares them with e's, and
			// the undo's before-row had the new value)
			copy.comps[ci].params = copy.comps[ci].params.deepcopy();
			for(auto &s : sets){
				const ss_ &param = s.first;
				const json::Value &decl = m_types[in->type].decl.get("params").
						get(param);
				if(param.empty() || !decl.is_object()){
					why = in->type+" has no parameter \""+param.substr(0, 64)+"\"";
					return false;
				}
				// [KIT_WAVE_PIVOT_CENTER] "center": true sets a centre button's
				// parameter to the object's centre
				const bool centre = !many.is_object() && j.get("center").is_true();
				if(centre && jstr(decl, "button") != "center"){
					why = in->type+"'s "+param+" has no centre";
					return false;
				}
				const json::Value value = centre ? centre_of(*e) : s.second;
				const ss_ bad = check_set_param(decl, value);
				if(!bad.empty()){
					why = in->type+"'s "+param+" is "+bad;
					return false;
				}
				// [KIT_SCENE_ADD_LIVE] A scene added Running is listed once its
				// World has its sections
				auto se = m_entities.find(e->parent);
				if(in->type == "kit/scene_info" && param == "listed" &&
						value.is_true() && se != m_entities.end() &&
						se->second.kind == "scene" && cell_jobs_of(se->second.name)){
					why = "the scene "+se->second.name+"'s World is not ready yet ("+
							itos(cell_jobs_of(se->second.name))+" sections to go): "
							"list it then";
					return false;
				}
				copy.comps[ci].params.set(param, value);
				// A prefab copy's own value from now on, kept as the prefab
				// changes ([KIT_GENERATORS] a generator's child's, as it builds
				// again; [KIT_PREFAB_ROOT] a copy's members are its root's
				// children so). [KIT_ENV_INHERIT] a scene's environment's own
				if(!copy.built.is_undefined() || env_scene)
					copy.comps[ci].overrides.insert(param);
				what += (what.empty() ? "set "+itos(e->id)+"'s "+in->type+" " :
						ss_(", "))+param+" to "+value.stringify();
			}
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			return true;
		}
		// [KIT] stage 4l {"op": "link_visible", "id", "output", "to", "input",
		// "visible": bool}
		if(op == "link_visible"){
			Entity *e = nullptr;
			Instance *in = instance_arg(j, e, why);
			if(!in)
				return false;
			const ss_ output = jstr(j, "output"), input = jstr(j, "input");
			const uint64_t to = (uint64_t)json::jint(j, "to", 0);
			const bool vis = j.get("visible").is_boolean() &&
					j.get("visible").as_boolean();
			const size_t ci = in - &e->comps[0];
			Entity copy = *e;
			bool found = false;
			// ([KIT_SCENE_PACKAGES] one by name: its "to_name")
			const ss_ to_name = jstr(j, "to_name");
			for(Link &l : copy.comps[ci].links)
				if(l.output == output && l.to == to && l.name == to_name &&
						l.input == input){
					l.visible = vis;
					found = true;
				}
			if(!found){
				why = "no such link";
				return false;
			}
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			what = ss_(vis ? "showed " : "hid ")+itos(e->id)+"."+output+
					" -> "+itos(to)+"."+input+" in play";
			return true;
		}
		if(op == "link" || op == "unlink"){
			Entity *e = nullptr;
			Instance *in = instance_arg(j, e, why);
			if(!in)
				return false;
			Link l;
			l.output = jstr(j, "output");
			l.input = jstr(j, "input");
			if(!m_types[in->type].outputs.count(l.output)){
				why = in->type+" has no output \""+l.output.substr(0, 64)+"\"";
				return false;
			}
			// [KIT_SCENE_PACKAGES] "to_name": by name, resolved at each signal
			// in the scene of the player who set it off; refused unless an
			// entity of that name in some scene takes the input
			l.name = jstr(j, "to_name");
			sv_<const Entity*> targets;
			if(!l.name.empty()){
				if(l.name.size() > 64){
					why = "to_name: a name of 64 bytes at most";
					return false;
				}
				for(auto &x : m_entities){
					ss_ s;
					if(x.second.name == l.name && x.second.kind.empty() &&
							scene_of(x.second, &s))
						targets.push_back(&x.second);
				}
				if(targets.empty() && op == "link"){
					why = "no entity in a scene is named \""+l.name+"\"";
					return false;
				}
			} else {
				Entity *to = entity_arg(j, "to", why);
				if(!to)
					return false;
				l.to = to->id;
				targets.push_back(to);
			}
			bool has_input = false;
			ss_ in_type;
			for(const Entity *te : targets)
				for(const Instance &ti : te->comps)
					if(m_types[ti.type].inputs.count(l.input) && !has_input){
						has_input = true;
						in_type = m_types[ti.type].in_types.at(l.input);
					}
			if(!has_input && op == "link"){
				why = (l.name.empty() ? "entity "+itos(l.to) : "no entity named \""+
						l.name+"\"")+" has no input \""+l.input.substr(0, 64)+"\"";
				return false;
			}
			// Typed signals ([KIT] stage 4d): the output's values the input's
			const ss_ &out_type = m_types[in->type].out_types.at(l.output);
			if(op == "link" && !signals_meet(out_type, in_type)){
				why = l.output+" sends a "+out_type+", "+l.input+" takes a "+
						in_type;
				return false;
			}
			auto same = [&](const Link &o){
				return o.output == l.output && o.to == l.to && o.name == l.name &&
						o.input == l.input;
			};
			const bool there = std::any_of(in->links.begin(), in->links.end(),
					same);
			const size_t ci = in - &e->comps[0];
			Entity copy = *e;
			sv_<Link> &links = copy.comps[ci].links;
			if(op == "link"){
				if(there){
					why = "that link is there";
					return false;
				}
				if(links.size() >= MAX_LINKS){
					why = "an instance has "+itos(MAX_LINKS)+" links at most";
					return false;
				}
				links.push_back(l);
			} else {
				if(!there){
					why = "no such link";
					return false;
				}
				links.erase(std::remove_if(links.begin(), links.end(), same),
						links.end());
			}
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			what = op+"ed "+itos(e->id)+"."+l.output+" -> "+(l.name.empty() ?
					itos(l.to) : "\""+l.name+"\" in the player's scene")+"."+
					l.input;
			return true;
		}
		why = "no op \""+op+"\"";
		return false;
	}

	// [KIT_WAVE_PIVOT_CENTER] A placed prefab's centre in its root's frame: the middle
	// of its voxels' box (cells' middles at at...at+size-1); none: its root's place
	json::Value Module::centre_of(const Entity &e)
	{
		json::Value c = json::array();
		const json::Value *pf = e.prefab.is_object() ? prefab(jstr(e.prefab, "of")) :
				nullptr;
		const json::Value &vx = pf ? pf->get("voxels") : json::Value();
		const bool ok = vx.is_object() && pos_ok(vx.get("at")) && pos_ok(vx.get("size"));
		for(unsigned k = 0; k < 3; k++)
			c.append(ok ? vx.get("at").at(k).as_number() +
					(vx.get("size").at(k).as_number() - 1) / 2 : 0.0);
		return c;
	}
// vim: set noet ts=4 sw=4:
