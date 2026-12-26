// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's play: clients' acts and items; sounds and weaves; held items;
// world events and effects ([KIT_PARTICLES]); health, death and
// respawn, hurts, blasts and melee hits ([KIT_CTF]).
// Included by kit_play.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// ---- Clients act

	// [KIT_USE_FLOOD] A placed peer's act (kit:action, kit:use, kit:exit)
	// taken from their allowance: ACTION_RATE a second, ACTION_BURST at
	// once; false: dropped, unsaid
	bool Module::act_allowed(Peer &pe)
	{
		if(pe.still)
			return false;
		const int64_t now = interface::os::time_us();
		pe.action_tokens = std::min(ACTION_BURST, pe.action_tokens +
				(now - pe.action_at) * 1e-6 * ACTION_RATE);
		pe.action_at = now;
		if(pe.action_tokens < 1)
			return false;
		pe.action_tokens -= 1;
		return true;
	}

	// [KIT_CTF] A dead player waiting to respawn acts on nothing: refused
	// (logged as other refusals)
	// ([KIT_LOBBY_OUT_OF_PLAY] nor one in a lobby: "out of play")
	bool Module::waiting_refused(Peer &pe, const char *what)
	{
		if(!out_of_play(pe.player))
			return false;
		const char *state = player_waiting(pe.player) ? "waiting to respawn" :
				"out of play";
		if(log_refusal(pe, ss_(state)+": "+what))
			log_i(MODULE, "%s's %s refused: %s", cs(pe.name), what, state);
		return true;
	}

	// Whether a refusal is logged: not the same one again within a second
	bool Module::log_refusal(Peer &pe, const ss_ &why)
	{
		const int64_t now = interface::os::time_us();
		if(why == pe.refused_why && now - pe.refused_at < 1000000)
			return false;
		pe.refused_why = why;
		pe.refused_at = now;
		return true;
	}

	void Module::on_use_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const ss_ data = packet.data.substr(0, 32);
		char *end = nullptr;
		const uint64_t id = strtoull(data.c_str(), &end, 10);
		// Unplaced or not hosted: dropped unsaid (nobody to bound it by)
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		if(waiting_refused(pi->second, "use"))
			return;
		auto refuse = [&](const ss_ &why){
			auto p = m_peers.find(peer);
			if(p != m_peers.end() && log_refusal(p->second, why))
				log_i(MODULE, "A use of entity %s by peer %zu refused: %s",
						cs(data), peer, cs(why));
		};
		if(!m_session.running)
			return refuse("the server is Stopped");
		if(data.empty() || !end || *end)
			return refuse("not an entity's id");
		auto it = m_entities.find(id);
		if(it == m_entities.end() || !it->second.has_pos)
			return refuse("no such object");
		Entity &e = it->second;
		ss_ scene;
		scene_of(e, &scene);
		if(scene != pi->second.scene)
			return refuse("in another scene");
		// [KIT_NESTING] where it is in the world ([KIT_NO_BODY] kit/controls'
		// body false has no reach: from anywhere)
		double w[3], d2 = 0;
		world_of(e, w);
		for(int k = 0; k < 3; k++)
			d2 += (w[k] - pi->second.pos[k]) * (w[k] - pi->second.pos[k]);
		if(controls_params(scene, pi->second.player).get("body").is_false())
			d2 = 0;
		// [KIT_TABLE_IN_WORLD] from a chair: what is at its table, that alone
		ss_ why;
		const int reach = chair_reach(peer, e, &why);
		if(reach < 0){
			tell(peer, why);
			return refuse(why);
		}
		if(reach > 0)
			d2 = 0;
		if(d2 > m_host.use_range * m_host.use_range)
			return refuse("out of range");
		// [KIT_USE_ACCESS] The region's use rule for the player first (its
		// allow hook may run and change the tree: the entity again), then
		// each part's own use; a refusal told
		const pv::Vector3DInt32 c = voxel_p(e);
		if(!allows(peer, "use", c.getX(), c.getY(), c.getZ(), &why)){
			tell(peer, why);
			return refuse(why);
		}
		it = m_entities.find(id);
		if(it == m_entities.end() || m_peers.find(peer) == m_peers.end())
			return refuse("no such object");
		Entity &e2 = it->second;
		const ss_ by = by_of(m_peers[peer].name);
		bool any = false, seated = false;
		for(size_t i = 0; i < e2.comps.size(); i++){
			const Instance &in = e2.comps[i];
			if(!use_kind(e2, in))
				continue;
			if(!may_use(peer, e2, in, &why))
				continue;
			// [KIT_FLAG_CLICK_RANGE] Not what they carry: its place is
			// up to ATTACH_US behind them
			const double ur = use_range_of(in);
			auto ca = m_attached.find(id);
			if(ur >= 0 && d2 > ur * ur && (ca == m_attached.end() ||
					ca->second.player != player_id(by))){
				why = "Too far away";
				continue;
			}
			// [KIT] stage 4h: a seat taken ([KIT_NO_BODY] not by a camera alone);
			// [KIT_TABLE_IN_WORLD] or a chair
			if(!seated && m_host.controls && m_types[in.type].decl.get("seat").
					is_true() && m_bodies[peer].put &&
					!m_bodies[peer].camera && m_bodies[peer].seat != id){
				seat(peer, id);
				seated = any = true;
			}
			// [KIT_INVENTORY_PLAY] a chest opens on the user's screen
			if(!m_types[in.type].decl.get("container").is_undefined())
				chest_opened(peer, id);
			if(!m_types[in.type].handlers.count("on_use"))
				continue;
			any = true;
			Run r;
			r.entity = id;
			r.comp = i;
			r.handler = "on_use";
			r.by = by;
			r.args.append(r.by);
			queue_run(r);
		}
		if(!any && !why.empty()){
			tell(peer, why);
			return refuse(why);
		}
		if(!any)
			return refuse("nothing on it is usable");
		log_i(MODULE, "Entity %s used by %s", cs(itos(id)),
				cs(m_peers[peer].name));
		// [KIT_GOALS] a use, as a world event: kit/goal's "use" is done by it
		json::Value ev = json::object();
		ev.set("kind", ss_("use"));
		ev.set("entity", (int64_t)id);
		ev.set("player", (int64_t)player_id(by));
		fire_event(scene, ev, by);
	}

	// An item: letters, digits and _, or an item type's "<author>/<name>"
	bool Module::item_ok(const ss_ &s)
	{
		const size_t sl = s.find('/');
		if(sl == ss_::npos)
			return name_ok(s);
		return name_ok(s.substr(0, sl)) && name_ok(s.substr(sl + 1));
	}

	// [KIT_API_1] A field of an item type's row (j) its sheet (item_sheet()'s
	// of it) does not have, nor the row's own: "" none, else a newer Kit's
	ss_ Module::unknown_item_field(const json::Value &j, const json::Value &sheet)
	{
		static const std::set<ss_> ROW = {"format", "author", "name",
				"version", "package", "preset", "look_data"};
		for(json::Iterator it(j); j.is_object() && it; ++it)
			if(sheet.get(it.key()).is_undefined() && !ROW.count(it.key()))
				return it.key();
		return "";
	}

	// An item type's sheet from what a builder or a file gives (j), over
	// base (a preset's; null: the defaults): each field checked, those it
	// does not know left out. One flat sheet for every use kind; 7c-2's
	// ranged, loading and look go beside these
	bool Module::item_sheet(const json::Value &j, const json::Value &base,
			json::Value &out, ss_ &why)
	{
		struct Field { const char *name; double lo, hi, def; bool whole; };
		static const Field NUMBERS[] = {
			{"stack", 1, 999, 1, true},
			// timing: a cooldown (s); auto repeats while held; burst
			// (7c-2's ranged) shots a press; charge (s, a bow's draw)
			{"cooldown", 0, 60, 0.5, false},
			{"burst", 1, 20, 3, true},
			{"charge", 0, 10, 0, false},
			// damage: the amount, a critical (melee: falling) multiplier,
			// the share lost at the full reach, knockback (m/s)
			{"damage", 0, 1000000, 1, false},
			{"crit", 1, 100, 1, false},
			{"falloff", 0, 1, 0, false},
			{"knockback", 0, 50, 0, false},
			// melee: how far it hits (m, from the eye to the body)
			{"reach", 0.5, 16, 3, false},
			// digging: the level it drops voxels of (dig: speed a group)
			{"level", 0, 15, 0, true},
			// wear: uses until it breaks (0: never), a use's cost by action
			{"uses", 0, 1000000, 0, true},
			{"wear_dig", 0, 1000, 1, true},
			{"wear_hit", 0, 1000, 1, true},
			{"wear_shot", 0, 1000, 1, true},
			// [KIT_TOOLS_2] ranged: a projectile's speed (m/s), gravity
			// (m/s/s) and lifetime (s); the spread (degrees off the aim,
			// each pellet), pellets a shot, range (m: a hitscan's reach,
			// its falloff's full distance), recoil (degrees the view kicks
			// up, the client's)
			{"speed", 1, 500, 40, false},
			{"gravity", 0, 100, 9.81, false},
			{"lifetime", 0.1, 30, 5, false},
			{"spread", 0, 45, 0, false},
			{"pellets", 1, 32, 1, true},
			{"range", 1, 1000, 50, false},
			{"recoil", 0, 45, 0, false},
			// loading: rounds a magazine (0: none, a shot takes an ammo
			// item if it has one), the reload's time (s; one round's, one
			// at a time)
			{"magazine", 0, 1000, 0, true},
			{"reload", 0, 60, 1, false},
		};
		auto field = [&](const char *k) -> const json::Value& {
			const json::Value &v = j.get(k);
			return v.is_undefined() ? base.get(k) : v;
		};
		out = json::object();
		for(const Field &f : NUMBERS){
			const json::Value &v = field(f.name);
			if(v.is_undefined() || v.is_null()){
				out.set(f.name, f.whole ? json::Value((int64_t)f.def) :
						json::Value(f.def));
				continue;
			}
			const double x = v.is_number() ? v.as_number() : NAN;
			if(!std::isfinite(x) || x < f.lo || x > f.hi ||
					(f.whole && x != std::floor(x))){
				why = ss_(f.name)+": "+(f.whole ? "a whole number " :
						"a number ")+dtos(f.lo)+"..."+dtos(f.hi);
				return false;
			}
			out.set(f.name, f.whole ? json::Value((int64_t)x) :
					json::Value(x));
		}
		auto choice = [&](const char *k, const char *def,
				std::initializer_list<const char*> cs) -> bool {
			const json::Value &v = field(k);
			const ss_ s = v.is_string() ? v.as_string() : def;
			for(const char *c : cs)
				if(s == c){
					out.set(k, s);
					return true;
				}
			why = ss_(k)+": one of";
			for(const char *c : cs)
				why += ss_(" ")+c;
			return false;
		};
		// The use kind: none (an item to carry: a key, a material), melee
		// (it hits), use (on_item hooks only: a wand); 7c-2 adds ranged
		// [KIT_TOOLS_2] ranged: it shoots, hitscan (a ray from the eye) or
		// a projectile; a reload fills the whole magazine or one round
		if(!choice("use", "none", {"none", "melee", "use", "ranged"}) ||
				!choice("mode", "single", {"single", "auto", "burst"}) ||
				!choice("shot", "hitscan", {"hitscan", "projectile"}) ||
				!choice("reload_mode", "whole", {"whole", "one"}))
			return false;
		auto text = [&](const char *k, const char *def,
				bool (*ok)(const ss_&)) -> bool {
			const json::Value &v = field(k);
			const ss_ s = v.is_string() ? v.as_string() : def;
			if(!s.empty() && !ok(s)){
				why = ss_(k)+": \""+s.substr(0, 64)+"\" is not a name";
				return false;
			}
			out.set(k, s);
			return true;
		};
		// The damage's type ("normal": armour, stage 9, tells them apart),
		// the item that mends it, the preset it was made from; the icon (a
		// texture's name, checked by the caller) and the look (7c-2: a
		// prefab, its parts or voxels; kept, not drawn yet)
		// [KIT_SOUNDS] its sounds by action, a project's sound's name each
		for(const char *k : {"sound_swing", "sound_shot", "sound_hit",
				"sound_reload", "sound_break"})
			if(!text(k, "", item_ok))
				return false;
		if(!text("damage_type", "normal", name_ok) ||
				!text("repair", "", item_ok) || !text("preset", "", item_ok) ||
				!text("look", "", item_ok) || !text("ammo", "", item_ok))
			return false;
		// [KIT_TOOLS_2] its colour ("#rrggbb": a shot's, a splat's, the
		// default look's) and the grip: where the look is in first person
		// (metres right, up and ahead of the eye)
		const json::Value &col = field("color");
		const ss_ cs_ = col.is_string() ? col.as_string() : "#c0c0c0";
		if(cs_.size() != 7 || cs_[0] != '#' ||
				cs_.find_first_not_of("0123456789abcdefABCDEF", 1) != ss_::npos){
			why = "color: \"#rrggbb\"";
			return false;
		}
		out.set("color", cs_);
		const json::Value &gr = field("grip");
		json::Value grip = json::array();
		for(unsigned i = 0; i < 3; i++){
			const double def[3] = {0.13, -0.11, 0.22};
			const double x = gr.is_array() && gr.at(i).is_number() ?
					gr.at(i).as_number() : gr.is_undefined() || gr.is_null() ?
					def[i] : NAN;
			if(!(x >= -1 && x <= 1)){
				why = "grip: [right, up, ahead], each -1...1 (m)";
				return false;
			}
			grip.append(x);
		}
		out.set("grip", grip);
		const json::Value &ic = field("icon");
		out.set("icon", ic.is_string() ? ic.as_string().substr(0, 128) : ss_());
		// [KIT_GOAL_PRIORITIES] its tags (["weapon", "blade"] or "weapon,
		// blade"): what a goal's when_holding and pick "nearest_item" ask for
		const json::Value &tv = field("tags");
		sv_<ss_> tl;
		if(tv.is_string()){
			std::istringstream is(tv.as_string());
			ss_ t;
			while(std::getline(is, t, ','))
				if(std::istringstream(t) >> t)
					tl.push_back(t);
		} else if(tv.is_array()){
			for(unsigned i = 0; i < tv.size(); i++)
				tl.push_back(tv.at(i).is_string() ? tv.at(i).as_string() : ss_());
		} else if(!tv.is_undefined() && !tv.is_null()){
			why = "tags: [\"name\", ...] or \"name, ...\"";
			return false;
		}
		json::Value tags = json::array();
		for(const ss_ &t : tl){
			if(!name_ok(t) || tags.size() >= 8){
				why = "tags: 8 names at most (\""+t.substr(0, 32)+"\")";
				return false;
			}
			tags.append(t);
		}
		out.set("tags", tags);
		if(out.get("damage_type").as_string().empty())
			out.set("damage_type", ss_("normal"));
		// Digging: its speed a material group, {group: speed} or the text
		// "stone 4, wood 2"; a hand's is 1 for every group
		json::Value dig = json::object();
		const json::Value &d = field("dig");
		if(d.is_string()){
			std::istringstream is(d.as_string());
			ss_ part;
			while(std::getline(is, part, ',')){
				std::istringstream ps(part);
				ss_ g;
				double sp = NAN;
				if(!(ps >> g))
					continue;
				if(!(ps >> sp)){
					why = "dig: \"group speed, ...\" (\""+part.substr(0, 32)+
							"\")";
					return false;
				}
				dig.set(g, sp);
			}
		} else if(d.is_object()){
			dig = d.deepcopy();
		} else if(!d.is_undefined() && !d.is_null()){
			why = "dig: {group: speed} or \"group speed, ...\"";
			return false;
		}
		size_t n = 0;
		for(json::Iterator it(dig); it; ++it){
			const double sp = (*it).is_number() ? (*it).as_number() : NAN;
			if(!name_ok(it.key()) || it.key().size() > 32 || !(sp >= 0.01) ||
					sp > 1000 || ++n > 16){
				why = "dig: up to 16 groups (letters, digits and _), each "
						"a speed 0.01...1000";
				return false;
			}
		}
		out.set("dig", dig);
		return true;
	}

	// Kit's item types (the presets: kit/sword, kit/pickaxe) and the
	// save's builders'
	void Module::load_items()
	{
		m_item_types.clear();
		const ss_ dir = author_path("kit");
		for(const auto &n : interface::fs::list_directory(dir)){
			const size_t dot = n.name.rfind(".item.json");
			if(n.is_directory || dot == ss_::npos || dot + 10 != n.name.size())
				continue;
			const ss_ name = "kit/"+n.name.substr(0, dot);
			json::Value sheet;
			ss_ why;
			const json::Value j = json::load_string(read_file(dir+"/"+
					n.name).c_str());
			if(!j.is_object() || !item_sheet(j, json::object(), sheet, why)){
				log_w(MODULE, "Item type %s: %s", cs(name), why.empty() ?
						"not a JSON object" : cs(why));
				continue;
			}
			sheet.set("version", j.get("version").is_number() ?
					j.get("version") : json::Value((int64_t)1));
			m_item_types[name] = sheet;
		}
		for(const ss_ &k : m_store->list("item:")){
			ss_ row;
			if(!m_store->get(k, row))
				continue;
			const json::Value r = json::load_string(row.c_str());
			// [KIT_API_1] (the row kept: a newer Kit's save opens there)
			json::Value sheet;
			ss_ why;
			if(!format_ok(r, "kit_item")){
				log_w(MODULE, "The item type %s: not \"format\": \"kit_item\": "
						"not loaded", cs(k.substr(5)));
				continue;
			}
			if(item_sheet(r, json::object(), sheet, why) &&
					!unknown_item_field(r, sheet).empty())
				log_w(MODULE, "%s", cs(newer_field("the item type "+k.substr(5),
						unknown_item_field(r, sheet))));
			m_item_types[k.substr(5)] = r;
		}
		std::set<ss_> sorted;
		for(auto &it : m_item_types)
			sorted.insert(it.first);
		ss_ names;
		for(const ss_ &n : sorted)
			names += (names.empty() ? "" : " ")+n;
		log_i(MODULE, "Item types: %s", names.empty() ? "none" : cs(names));
	}

	// [KIT_TOOLS_2] An item type's look, a prefab of parts and voxels (4i's)
	// as the client draws it in first person: {parts: [{pos, size,
	// rotation, color, shape, material, voxel}], voxels: the prefab's};
	// null: no such prefab (the default look is drawn).
	// simplified: a member's place adds its parents' places, not their
	// turns; a part's own rotation is kept
	json::Value Module::look_data(const ss_ &name)
	{
		const json::Value *pf = prefab(name);
		if(!pf)
			return json::null();
		json::Value out = json::object(), parts = json::array();
		std::map<int64_t, std::array<double, 3>> at;
		const json::Value &es = pf->get("entities");
		for(unsigned i = 0; es.is_array() && i < es.size(); i++){
			const json::Value &e = es.at(i);
			std::array<double, 3> p = {0, 0, 0};
			auto pa = at.find(json::jint(e, "parent", 0));
			for(unsigned k = 0; k < 3; k++)
				p[k] = (pa == at.end() ? 0 : pa->second[k]) +
						(e.get("pos").at(k).is_number() ?
						e.get("pos").at(k).as_number() : 0);
			at[json::jint(e, "id", 0)] = p;
			const json::Value &cs_ = e.get("components");
			for(unsigned c = 0; cs_.is_array() && c < cs_.size(); c++){
				if(jstr(cs_.at(c), "type") != "kit/part")
					continue;
				json::Value part = cs_.at(c).get("params").is_object() ?
						cs_.at(c).get("params").deepcopy() : json::object();
				part.set("pos", point(p.data()));
				parts.append(part);
			}
		}
		out.set("parts", parts);
		if(pf->get("voxels").is_object())
			out.set("voxels", pf->get("voxels"));
		return out;
	}

	// "kit:item_types" {name: sheet}: to a peer of this session, or every
	// one of every session (-1)
	void Module::send_item_types(int64_t peer)
	{
		json::Value all = json::object();
		for(auto &it : m_item_types){
			// [KIT_TOOLS_2] its look's prefab with it, as drawn
			json::Value sheet = it.second.deepcopy();
			const ss_ look = jstr(sheet, "look");
			if(!look.empty())
				sheet.set("look_data", look_data(look));
			all.set(it.first, sheet);
		}
		const ss_ data = all.stringify();
		auto send = [&]{
			network::access(m_server, [&](network::Interface *inetwork){
				for(auto &p : m_peers)
					if(peer < 0 || (size_t)peer == p.first)
						inetwork->send(p.first, "kit:item_types", data);
			});
		};
		if(peer < 0)
			each_session(send);
		else
			send();
	}

	// [KIT_ITEMS_TAB] {"op": "item_delete", "name"}: a builder's item type
	// gone (the project's own: Kit's and a package's are not); what holds
	// it keeps the name, an item of no type
	void Module::delete_item(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		if(active_session())
			return refuse("in a draft: the default round's");
		const ss_ name = jstr(j, "name");
		ss_ row;
		if(!item_ok(name) || !m_store->get("item:"+name, row) ||
				!jstr(json::load_string(row.c_str()), "package").empty())
			return refuse("no item type of the game's own named "+
					name.substr(0, 129));
		m_store->remove("item:"+name);
		m_item_types.erase(name);
		log_i(MODULE, "%s deleted item type %s", cs(p.name), cs(name));
		send_item_types(-1);
	}

	// [KIT_ITEMS_TAB] {"op": "give", "item"}: one of an item to the
	// builder's own player in play, as a dig's drop goes (kit/equipment's
	// on_tool: the slots, a full inventory's rule)
	void Module::give_me(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ item = jstr(j, "item");
		if(!item_ok(item))
			return refuse("give: an item's name");
		if(!m_session.running || !p.player || !equipment_of(p.player))
			return refuse("give: in play, to a player with kit/equipment");
		tool_run(p.player, "", 0, 0, item);
		log_i(MODULE, "%s gives themselves %s", cs(p.name), cs(item));
	}

	// {"op": "item", "name": n, "preset": an item type, and the sheet's
	// fields}: the builder's item type "<their name>/<n>" (the row
	// "item:<their name>/<n>", its version counted up by each), the
	// preset's sheet under the fields given
	void Module::make_item(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ short_name = jstr(j, "name");
		const ss_ author = builder_author(author_of(p));
		if(!name_ok(short_name))
			return refuse("name: letters, digits and _");
		if(author.empty())
			return refuse("a builder's item types are under their name, "
					"and it is \""+p.name.substr(0, 64)+"\"");
		const ss_ name = author+"/"+short_name;
		const ss_ preset = jstr(j, "preset");
		json::Value base = json::object();
		if(!preset.empty()){
			auto pt = m_item_types.find(preset);
			if(pt == m_item_types.end())
				return refuse("preset: no item type "+preset.substr(0, 129));
			base = pt->second.deepcopy();
			base.set("preset", preset);
		}
		json::Value row;
		ss_ why;
		if(!item_sheet(j, base, row, why))
			return refuse(why);
		const ss_ icon = jstr(row, "icon");
		// simplified: a recipe texture as an icon is drawn where a voxel
		// type wears it (clients make them from the voxel registry's names);
		// one no type wears draws nothing. Clients making every weave row's
		// at join would lift it
		if(!icon.empty() && !texture_choices().count(icon))
			return refuse("icon: no voxel or upload has "+icon);
		auto old = m_item_types.find(name);
		if(old == m_item_types.end() && m_item_types.size() >= MAX_ITEM_TYPES)
			return refuse("the save has "+itos(MAX_ITEM_TYPES)+" item types");
		const int64_t version = old == m_item_types.end() ? 1 :
				json::jint(old->second, "version", 1) + 1;
		row.set("format", ss_("kit_item"));
		row.set("author", author);
		row.set("name", short_name);
		row.set("version", version);
		m_store->set("item:"+name, row.stringify());
		m_item_types[name] = row;
		log_i(MODULE, "%s made item type %s version %s: %s", cs(p.name),
				cs(name), cs(itos(version)), cs(row.stringify()));
		send_item_types(-1);
	}

	// ---- [KIT_SOUNDS] The project's sounds: named blip sounds (blip1's
	// compact form, extensions/blip: data, not audio), Kit's own
	// (sounds.json: kit/click...) and the builders' (rows
	// "sound:<author>/<name>", a package's too), to every session's peers
	// as "kit:sounds" {name: {params, author, version}}; a trigger plays one
	// by name, "kit:sound" {name, at: [x, y, z] | null} to the peers in its
	// scene

	bool Module::sound_params_ok(const ss_ &s)
	{
		if(s.size() < 7 || s.size() > MAX_SOUND || s.compare(0, 6, "blip1:"))
			return false;
		for(size_t i = 6; i < s.size(); i++)
			if(!isalnum((unsigned char)s[i]) && !strchr("-_+", s[i]))
				return false;
		return true;
	}

	void Module::load_sounds()
	{
		m_sounds.clear();
		const json::Value own = json::load_string(read_file(
				m_server->get_module_path(MODULE)+"/sounds.json").c_str());
		if(jstr(own, "format") != "kit_sounds") // [KIT_API_1]
			log_w(MODULE, "sounds.json: not \"format\": \"kit_sounds\"");
		for(json::Iterator it(own.get("sounds")); jstr(own, "format") ==
				"kit_sounds" && own.get("sounds").is_object() && it; ++it){
			json::Value r = json::object();
			r.set("params", jstr(*it, "params"));
			r.set("author", ss_("kit"));
			r.set("name", it.key());
			r.set("version", (int64_t)1);
			if(sound_params_ok(jstr(r, "params")) && name_ok(it.key()))
				m_sounds["kit/"+it.key()] = r;
			else
				log_w(MODULE, "Kit's sound %s: not blip1 params", cs(it.key()));
		}
		for(const ss_ &k : m_store->list("sound:")){
			ss_ row;
			if(m_store->get(k, row))
				m_sounds[k.substr(6)] = json::load_string(row.c_str());
		}
		log_i(MODULE, "Sounds: %zu", m_sounds.size());
	}

	// "kit:sounds" to a peer of this session, or every one of every
	// session (-1)
	void Module::send_sounds(int64_t peer)
	{
		json::Value all = json::object();
		for(auto &it : m_sounds)
			all.set(it.first, it.second);
		const ss_ data = all.stringify();
		auto send = [&]{
			network::access(m_server, [&](network::Interface *inetwork){
				for(auto &p : m_peers)
					if(peer < 0 || (size_t)peer == p.first)
						inetwork->send(p.first, "kit:sounds", data);
			});
		};
		if(peer < 0)
			each_session(send);
		else
			send();
	}

	// {"op": "sound", "name": n, "params": "blip1:..."}: a builder's sound
	// made ("<their name>/<n>") or one of the project's changed (n its
	// whole name, a builder's or a package's not; Kit's are copied, not
	// changed); {"op": "sound_delete", "name": whole name}
	void Module::make_sound(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		ss_ name = jstr(j, "name");
		const ss_ params = jstr(j, "params");
		if(!sound_params_ok(params))
			return refuse("params: blip1's compact form, \"blip1:...\", "
					"at most "+itos(MAX_SOUND)+" characters");
		auto old = m_sounds.find(name);
		if(old == m_sounds.end()){
			const ss_ author = builder_author(author_of(p));
			if(!name_ok(name))
				return refuse("name: letters, digits and _ (or a sound's "
						"whole name)");
			if(author.empty())
				return refuse("a builder's sounds are under their name, and "
						"it is \""+p.name.substr(0, 64)+"\"");
			name = author+"/"+name;
			old = m_sounds.find(name);
		}
		if(old != m_sounds.end() && (jstr(old->second, "author") == "kit" ||
				!jstr(old->second, "package").empty()))
			return refuse(name+" is "+(jstr(old->second, "author") == "kit" ?
					ss_("Kit's") : "a package's")+": copy it as new");
		if(old == m_sounds.end() && m_sounds.size() >= MAX_SOUNDS)
			return refuse("the save has "+itos(MAX_SOUNDS)+" sounds");
		json::Value row = json::object();
		row.set("params", params);
		row.set("author", name.substr(0, name.find('/')));
		row.set("name", name.substr(name.find('/') + 1));
		row.set("version", old == m_sounds.end() ? (int64_t)1 :
				json::jint(old->second, "version", 1) + 1);
		m_store->set("sound:"+name, row.stringify());
		m_sounds[name] = row;
		log_i(MODULE, "%s made sound %s version %s: %s", cs(p.name), cs(name),
				cs(itos(json::jint(row, "version", 1))), cs(params));
		m_edit_what = "made sound "+name+" version "+itos(json::jint(row,
				"version", 1));
		send_sounds(-1);
	}

	void Module::delete_sound(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ name = jstr(j, "name");
		auto it = m_sounds.find(name);
		if(it == m_sounds.end())
			return refuse("no sound "+name.substr(0, 129));
		if(jstr(it->second, "author") == "kit" ||
				!jstr(it->second, "package").empty())
			return refuse(name+" is "+(jstr(it->second, "author") == "kit" ?
					ss_("Kit's") : "a package's"));
		// simplified: what names it (a parameter, an item type) keeps the
		// name and plays nothing; made again under it, it plays again
		m_store->remove("sound:"+name);
		m_sounds.erase(it);
		log_i(MODULE, "%s deleted sound %s", cs(p.name), cs(name));
		m_edit_what = "deleted sound "+name;
		send_sounds(-1);
	}

	const sv_<Module::WeaveParam> &Module::weave_params()
	{
		static const sv_<WeaveParam> t = {
			{"grain", 0, 1, 0.3, false}, {"octaves", 1, 4, 3, true},
			{"contrast", 0, 1, 0.2, false}, {"balance", 0, 1, 0.5, false},
			{"stretch", -1, 1, 0, false}, {"ridge", 0, 1, 0, false},
			{"relief", 0, 1, 0.3, false}, {"count", 1, 16, 4, true},
			{"gap", 0, 1, 0.3, false}, {"offset", 0, 1, 0.5, false},
			{"jitter", 0, 1, 0.3, false}, {"variation", 0, 1, 0.3, false},
			{"bevel", 0, 1, 0.4, false}, {"speckle", 0, 1, 0, false},
			{"levels", 0, 16, 6, true},
		};
		return t;
	}

	// weave1's compact form read as weave_gen.lua's unpack() reads it, into
	// t (its table form; null: only checked)
	bool Module::weave_unpack(const ss_ &s, json::Value *t)
	{
		if(s.size() != 7 + 53 || s.compare(0, 7, "weave1:") != 0)
			return false;
		size_t at = 7;
		bool ok = true;
		auto get = [&](int n){
			int64_t v = 0;
			while(n-- > 0){
				const char *c = strchr(weave_b32(), s[at++]);
				ok = ok && c && *c;
				v = v * 32 + (c ? c - weave_b32() : 0);
			}
			return v;
		};
		const int64_t size = get(1), pattern = get(1), seed = get(4);
		if(!ok || size > 2 || pattern >= (int64_t)weave_patterns().size())
			return false;
		if(t){
			*t = json::object();
			t->set("v", (int64_t)1);
			t->set("size", (int64_t)16 << size);
			t->set("pattern", weave_patterns()[pattern]);
			t->set("seed", seed);
		}
		for(const ss_ &c : weave_colors()){
			const int64_t v = get(5);
			if(!ok || v > 0xffffff)
				return false;
			char hex[8];
			snprintf(hex, sizeof hex, "#%06x", (unsigned)v);
			if(t)
				t->set(c, ss_(hex));
		}
		for(const WeaveParam &wp : weave_params()){
			const int64_t q = get(wp.whole ? 1 : 2);
			if(!ok || (wp.whole ? q > wp.hi - wp.lo : wp.lo < 0 && q > 1022))
				return false;
			// (4 decimals: each reads back as the same step)
			const double x = wp.whole ? q + wp.lo : wp.lo < 0 ?
					(q - 511) / 511.0 : q / 1023.0;
			if(t)
				t->set(wp.name, wp.whole ? json::Value((int64_t)x) :
						json::Value(std::round(x * 1e4) / 1e4));
		}
		return true;
	}

	// A table form packed as weave_gen.lua's params() packs it: the fields
	// given over the defaults, numbers clamped, a whole one rounded
	bool Module::weave_pack(const json::Value &t, ss_ &out, ss_ &why)
	{
		const sv_<ss_> &PATTERNS = weave_patterns();
		int64_t size = 0, pattern = 0, seed = 0;
		sm_<ss_, int64_t> colors = {{"color_a", 0x808080},
			{"color_b", 0x606060}, {"gap_color", 0x404040},
			{"speckle_color", 0x202020}};
		sm_<ss_, double> v;
		for(const WeaveParam &wp : weave_params())
			v[wp.name] = wp.def;
		for(json::Iterator it(t); t.is_object() && it; ++it){
			const ss_ k = it.key();
			const json::Value &x = *it;
			if(k == "v"){
				if(!x.is_number() || x.as_number() != 1)
					return why = "v: 1 (weave1)", false;
			} else if(k == "size"){
				const double n = x.is_number() ? x.as_number() : 0;
				size = n == 16 ? 0 : n == 32 ? 1 : n == 64 ? 2 : -1;
				if(size < 0)
					return why = "size: 16, 32 or 64", false;
			} else if(k == "pattern"){
				auto f = std::find(PATTERNS.begin(), PATTERNS.end(),
						x.is_string() ? x.as_string() : ss_());
				if(f == PATTERNS.end())
					return why = "pattern: none, bricks, tiles, planks, "
							"cobbles or stripes", false;
				pattern = f - PATTERNS.begin();
			} else if(k == "seed"){
				const double n = x.is_number() ? x.as_number() : -1;
				if(n < 0 || n > 1048575 || n != std::floor(n))
					return why = "seed: a whole number 0...1048575", false;
				seed = (int64_t)n;
			} else if(colors.count(k)){
				const ss_ s = x.is_string() ? x.as_string() : ss_();
				if(s.size() != 7 || s[0] != '#' || s.find_first_not_of(
						"0123456789abcdefABCDEF", 1) != ss_::npos)
					return why = k+": \"#rrggbb\"", false;
				colors[k] = std::stoll(s.substr(1), nullptr, 16);
			} else if(v.count(k)){
				if(!x.is_number() || x.as_number() != x.as_number())
					return why = k+": a number", false;
				v[k] = x.as_number();
			} else {
				return why = "no parameter "+k.substr(0, 64), false;
			}
		}
		if(!t.is_object())
			return why = "a table", false;
		auto put = [&](int64_t n, int chars){
			ss_ d(chars, '0');
			for(int i = chars - 1; i >= 0; i--, n /= 32)
				d[i] = weave_b32()[n % 32];
			out += d;
		};
		out = "weave1:";
		put(size, 1);
		put(pattern, 1);
		put(seed, 4);
		for(const ss_ &c : weave_colors())
			put(colors[c], 5);
		for(const WeaveParam &wp : weave_params()){
			const double x = std::min(wp.hi, std::max(wp.lo, v[wp.name]));
			put(wp.whole ? (int64_t)std::floor(x + 0.5) - (int64_t)wp.lo :
					wp.lo < 0 ? (int64_t)std::floor(x * 511 + 0.5) + 511 :
					(int64_t)std::floor(x * 1023 + 0.5), wp.whole ? 1 : 2);
		}
		return true;
	}

	// {"op": "weave", "name": n, "recipe": "weave1:..."}: a builder's
	// recipe texture made ("<their name>/<n>", or n a whole name of theirs:
	// its next version); {"op": "weave_delete", "name": whole name}. The
	// project's, so not in a draft
	void Module::make_weave(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		if(active_session())
			return refuse("in a draft: the default round's");
		const ss_ recipe = jstr(j, "recipe");
		if(!weave_ok(recipe))
			return refuse("recipe: weave1's compact form, \"weave1:\" and 53 "
					"characters of 0-9 a-v");
		const ss_ author = builder_author(author_of(p));
		ss_ name = jstr(j, "name");
		if(name.compare(0, author.size() + 1, author+"/") == 0)
			name = name.substr(author.size() + 1);
		if(!name_ok(name))
			return refuse("name: letters, digits and _");
		if(author.empty())
			return refuse("a builder's textures are under their name, and it "
					"is \""+p.name.substr(0, 64)+"\"");
		name = author+"/"+name;
		auto old = m_weaves.find(name);
		if(old == m_weaves.end() && m_weaves.size() >= MAX_WEAVES)
			return refuse("the save has "+itos(MAX_WEAVES)+" recipe textures");
		json::Value row = json::object();
		row.set("recipe", recipe);
		row.set("author", author);
		row.set("name", name.substr(author.size() + 1));
		row.set("version", old == m_weaves.end() ? (int64_t)1 :
				json::jint(old->second, "version", 1) + 1);
		m_store->set("weave:"+name, row.stringify());
		m_weaves[name] = row;
		log_i(MODULE, "%s made texture %s version %s: %s", cs(p.name), cs(name),
				cs(itos(json::jint(row, "version", 1))), cs(recipe));
		m_edit_what = "made texture "+name+" version "+itos(json::jint(row,
				"version", 1));
		send_state_all();
	}

	void Module::delete_weave(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		if(active_session())
			return refuse("in a draft: the default round's");
		const ss_ name = jstr(j, "name");
		if(!m_weaves.count(name))
			return refuse("no texture "+name.substr(0, 129));
		// simplified: a voxel type wearing it keeps it (its name is the
		// recipe); only the name is gone
		m_store->remove("weave:"+name);
		m_weaves.erase(name);
		log_i(MODULE, "%s deleted texture %s", cs(p.name), cs(name));
		m_edit_what = "deleted texture "+name;
		send_state_all();
	}

	// A sound played (its name; "" or one not here: nothing) for the peers
	// of this session in `scene` (null: in any): at a place (positional),
	// or at == null for each where they are; except a peer (0 none: its
	// client played it already), or for one alone (only). why: the
	// trigger, for the log
	void Module::play_sound(const ss_ &name, const ss_ *scene, const double *at,
			const ss_ &why, size_t except, uint64_t from, size_t only)
	{
		if(name.empty())
			return;
		if(!m_sounds.count(name)){
			log_i(MODULE, "Sound %s (%s): no such sound", cs(name), cs(why));
			return;
		}
		json::Value j = json::object();
		j.set("name", name);
		j.set("at", at ? point(at) : json::null());
		const ss_ data = j.stringify();
		size_t n = 0;
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &o : m_peers)
				if((!scene || o.second.scene == *scene) && o.first != except &&
						(!only || o.first == only) && !(at && fog_hides(o.first, from))){
					inetwork->send(o.first, "kit:sound", data);
					n++;
				}
		});
		char where[96] = "everywhere";
		if(at)
			snprintf(where, sizeof where, "at (%.1f,%.1f,%.1f)", at[0], at[1],
					at[2]);
		log_i(MODULE, "Sound %s (%s) %s to %zu peers", cs(name), cs(why),
				where, n);
	}

	// [KIT_SOUND_TO] c:vibrate: a player's client told to vibrate, on and
	// off for these milliseconds in turn; 5 of 400 at most, a player's
	// 0.25 s apart (the client caps it too, buildat.vibrate)
	void Module::vibrate_player(const ss_ &by, const json::Value &ms, const ss_ &why)
	{
		const uint64_t player = player_id(by);
		auto pi = player ? m_peers.find(peer_of_player(player)) : m_peers.end();
		if(pi == m_peers.end())
			return;
		const int64_t now = interface::os::time_us();
		if(now - pi->second.vibrated < 250000){
			log_v(MODULE, "Vibration (%s) for %s: too soon after the last",
					cs(why), cs(pi->second.name));
			return;
		}
		json::Value l = json::array();
		for(unsigned i = 0; i < ms.size() && i < 5; i++){
			const double v = ms.at(i).is_number() ? ms.at(i).as_number() : 0;
			l.append((int64_t)(v > 0 ? std::min(v, 400.0) : 0));
		}
		if(!l.size())
			return;
		pi->second.vibrated = now;
		const ss_ data = l.stringify();
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(pi->first, "kit:vibrate", data);
		});
		log_i(MODULE, "Vibration (%s) for %s: %s", cs(why),
				cs(pi->second.name), cs(data));
	}

	// A peer's own place (its body's middle) and the item's sound there
	void Module::play_item_sound(size_t peer, const ss_ &item, const char *action,
			bool except_them)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return;
		play_sound(item_sound(item, action), &pi->second.scene,
				pi->second.pos, item+"'s "+action, except_them ? peer : 0);
	}

	// A player's equipment (kit/equipment on their entity): its instance
	// and index, null for none (or disabled)
	Instance* Module::equipment_of(uint64_t player, size_t *comp)
	{
		auto it = m_entities.find(player);
		if(it == m_entities.end())
			return nullptr;
		for(size_t i = 0; i < it->second.comps.size(); i++){
			Instance &in = it->second.comps[i];
			if(m_types[in.type].equipment && in.disabled.empty()){
				if(comp)
					*comp = i;
				return &in;
			}
		}
		return nullptr;
	}

	// What a player holds ("" a hand) and its sheet (null: no item type)
	ss_ Module::hands_of(uint64_t player, const json::Value **sheet)
	{
		const Instance *eq = equipment_of(player);
		const ss_ item = eq ? jstr(eq->state, "hands") : ss_();
		if(sheet){
			auto it = m_item_types.find(item);
			*sheet = it == m_item_types.end() ? nullptr : &it->second;
		}
		return item;
	}

	// Whether a player has an item (Kit's kit/inventory's state, the app's
	// list, or a replacing provider's as a run last listed it)
	bool Module::has_item(const ss_ &who, const ss_ &item)
	{
		const json::Value *list = nullptr;
		if(app_items()){
			auto ai = m_app_items.find(who);
			list = ai == m_app_items.end() ? nullptr : &ai->second;
		} else if(provider()){
			auto si = m_items_seen.find(who);
			list = si == m_items_seen.end() ? nullptr : &si->second;
		} else {
			auto pl = m_players.find(who);
			const Instance *own = pl == m_players.end() ? nullptr :
					own_inventory(pl->second);
			list = own ? &own->state.get("items") : nullptr;
		}
		return list && list->get(item.c_str()).is_number() &&
				list->get(item.c_str()).as_number() >= 1;
	}

	// The hands emptied when what they held is gone from the list
	void Module::check_hands(const ss_ &who, const json::Value &items)
	{
		auto pl = m_players.find(who);
		size_t comp = 0;
		Instance *eq = pl == m_players.end() ? nullptr :
				equipment_of(pl->second, &comp);
		const ss_ item = eq ? jstr(eq->state, "hands") : ss_();
		// [KIT_INVENTORY_PLAY] The hands hold a slot: what is in it now
		const int64_t slot = eq ? json::jint(eq->state, "slot", 0) : 0;
		if(eq && slot > 0 && own_slots()){
			const json::Value sl = slots_of(pl->second);
			const ss_ now = slot_item(sl.at((unsigned)slot - 1));
			if(now == item)
				return;
			set_hands(pl->second, comp, now);
			log_i(MODULE, "%s's slot %s holds %s: in hand", cs(who),
					cs(itos(slot)), now.empty() ? "nothing" : cs(now));
			if(!now.empty())
				tool_run(pl->second, now, 0, 0, "");
			return;
		}
		if(item.empty() || (items.get(item.c_str()).is_number() &&
				items.get(item.c_str()).as_number() >= 1))
			return;
		set_hands(pl->second, comp, "");
		log_i(MODULE, "%s has no %s: the hands empty", cs(who), cs(item));
	}

	// slot: the inventory's slot they hold (-1: as it was)
	void Module::set_hands(uint64_t player, size_t comp, const ss_ &item,
			int64_t slot)
	{
		Entity &e = m_entities[player];
		e.comps[comp].state.set("hands", item);
		m_runtime_dirty = true;
		replicate_state(e, comp, "hands");
		if(slot >= 0){
			e.comps[comp].state.set("slot", slot);
			replicate_state(e, comp, "slot");
		}
	}

	void Module::on_hold_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const ss_ item = packet.data.substr(0, 130);
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		if(waiting_refused(pi->second, "hold"))
			return;
		Peer &p = pi->second;
		size_t comp = 0;
		if(!p.player || !equipment_of(p.player, &comp))
			return;
		// [KIT_INVENTORY_PLAY] "#<n>": the slot n (from 1; empty: a hand);
		// an item: its first slot
		if(own_slots()){
			const json::Value sl = slots_of(p.player);
			int64_t slot = 0;
			if(!item.empty() && item[0] == '#'){
				slot = atoll(item.c_str() + 1);
				if(slot < 1 || slot > 256)
					return;
			} else {
				for(unsigned i = 0; i < sl.size() && !item.empty(); i++)
					if(slot_item(sl.at(i)) == item){
						slot = i + 1;
						break;
					}
			}
			const ss_ now = slot ? slot_item(sl.at((unsigned)slot - 1)) : "";
			if(!item.empty() && item[0] != '#' && !slot){
				if(log_refusal(p, "hold "+item))
					log_i(MODULE, "%s may not hold %s: not one of their items",
							cs(p.name), cs(item.substr(0, 64)));
				return;
			}
			set_hands(p.player, comp, now, slot);
			log_i(MODULE, "%s holds %s (slot %s)", cs(p.name), now.empty() ?
					"nothing" : cs(now), cs(itos(slot)));
			send_slots(p.name);
			tool_run(p.player, now, 0, 0, "");
			return;
		}
		if(!item.empty() && (!item_ok(item) || !has_item(p.name, item))){
			if(log_refusal(p, "hold "+item))
				log_i(MODULE, "%s may not hold %s: not one of their items",
						cs(p.name), cs(item.substr(0, 64)));
			return;
		}
		set_hands(p.player, comp, item);
		log_i(MODULE, "%s holds %s", cs(p.name), item.empty() ? "nothing" :
				cs(item));
		// [KIT_TOOLS_2] its instance's wear and rounds to the client
		tool_run(p.player, item, 0, 0, "");
	}

	// Whether nothing solid of the scene's voxels is between two points
	// (each tenth of a metre)
	bool Module::in_sight(main_context::SceneReference scene, const double a[3],
			const double b[3])
	{
		bool clear = true;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(scene);
			if(!w)
				return;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const auto &fmt = reg->get_format();
			const double d = std::sqrt((b[0] - a[0]) * (b[0] - a[0]) +
					(b[1] - a[1]) * (b[1] - a[1]) + (b[2] - a[2]) * (b[2] - a[2]));
			const int n = std::min(400, (int)std::ceil(d / 0.1));
			for(int i = 1; i < n && clear; i++){
				const double t = (double)i / n, p[3] = {a[0] + (b[0] - a[0]) * t,
						a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t};
				const uint32_t id = (uint32_t)fmt.id.get(w->get_voxel(
						cell_of(p), true).data);
				const interface::VoxelDefinition *def = reg->get(id);
				clear = !def || !def->physically_solid;
			}
		});
		return clear;
	}

	// [KIT_CTF] Whether a player is alive (c.players' alive): placed, not
	// waiting to respawn and their health's hp above 0 where they have one
	bool Module::player_alive(const Entity &pe)
	{
		if(!pe.has_pos)
			return false;
		for(const Instance &in : pe.comps)
			if(m_types[in.type].health){
				const json::Value &hp = in.state.get("hp");
				return !in.state.get("waiting").is_true() &&
						(!hp.is_number() || hp.as_number() > 0);
			}
		return true;
	}

	// The placed peer of a player's entity in this round (0: none)
	size_t Module::peer_of_player(uint64_t player)
	{
		for(auto &p : m_peers)
			if(p.second.player == player)
				return p.first;
		return 0;
	}

	// Whether Kit's rules let a hit by a placed peer reach an entity, and
	// why not: the game's peaceful (kit/game_rules: players take no
	// damage), the region holding the target -- its pvp rule for the
	// attacker against a player, its damage rule for the player hit (an
	// entity: for the attacker) -- and a team's friendly fire (kit/team's
	// friendly_fire, off by default: its members do not hurt each other)
	bool Module::hit_allowed(size_t peer, const Entity &t, ss_ &why)
	{
		double w[3];
		world_of(t, w);
		const pv::Vector3DInt32 c = cell_of(w);
		// ([KIT_GUIDE_BOTS_2] a bot as a player)
		if(t.kind != "player" && !is_bot(t))
			return allows(peer, "damage", c.getX(), c.getY(), c.getZ(), &why);
		if(lobby_out(t.id) || camera_only(t.id)){
			why = "Out of play";
			return false;
		}
		// [KIT_SCENE_TREE] the target's scene's rules
		ss_ ts;
		scene_of(t, &ts);
		if(game_rules(ts).get("peaceful").is_true()){
			why = "Peaceful: players take no damage";
			return false;
		}
		if(!allows(peer, "pvp", c.getX(), c.getY(), c.getZ(), &why))
			return false;
		const size_t tp = peer_of_player(t.id);
		if(tp && !allows(tp, "damage", c.getX(), c.getY(), c.getZ(), &why))
			return false;
		return !spared(m_peers[peer].player, t.id, why);
	}

	// Whether a team spares a player from another's hit: both its members
	// and its friendly_fire off (kit/team's default)
	bool Module::spared(uint64_t me, uint64_t target, ss_ &why)
	{
		for(auto &e : m_entities)
			for(const Instance &in : e.second.comps)
				if(m_types[in.type].team && in_team(me, e.first) &&
						in_team(target, e.first) &&
						!in.params.get("friendly_fire").is_true()){
					why = "Friendly fire is off in team "+jstr(in.params, "name");
					return true;
				}
		return false;
	}

	// ---- [KIT_PARTICLES] World events and effects (api.h)

	// A world event ({kind, pos, ...}) to on_event(c, ev, by) of the
	// instances asking for its kind (their `events` parameter) in the scene
	// and with no place on the root. Queued: it runs in this tick
	void Module::fire_event(const ss_ &scene, const json::Value &ev, const ss_ &by)
	{
		const ss_ kind = jstr(ev, "kind");
		for(auto &e : m_entities){
			ss_ es;
			if(!(e.second.parent == 1 && !e.second.has_pos) &&
					!(e.second.has_pos && e.second.kind != "player" &&
					scene_of(e.second, &es) && es == scene))
				continue;
			for(size_t i = 0; i < e.second.comps.size(); i++){
				const Instance &in = e.second.comps[i];
				const Type &t = m_types[in.type];
				if(t.events.empty() || !t.handlers.count("on_event") ||
						jstr(in.params, t.events.c_str()) != kind)
					continue;
				Run r;
				r.entity = e.first;
				r.comp = i;
				r.handler = "on_event";
				r.by = by;
				r.args.append(ev);
				r.args.append(by);
				queue_run(r);
			}
		}
	}

	// A player's dig or place, as world events
	void Module::voxel_event(size_t peer, const char *kind, int x, int y, int z,
			const ss_ &voxel)
	{
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || pi->second.editing ||
				!m_session.running)
			return;
		const double c[3] = {(double)x, (double)y, (double)z};
		json::Value ev = json::object();
		ev.set("kind", kind);
		ev.set("pos", point(c));
		json::Value vs = json::array();
		vs.append(world::material_of(voxel));
		ev.set("voxels", vs);
		ev.set("player", (int64_t)pi->second.player);
		fire_event(pi->second.scene, ev, pi->second.player ?
				"player:"+itos(pi->second.player) : ss_("app"));
	}

	// A hit that came to something (apply_hit), as a world event: where it
	// landed, how much of the target's health (share, 0...1), and with a
	// hit.from the way its spray goes (dir): towards it, or with hit.away
	// away from it
	void Module::hit_event(uint64_t target, const json::Value &hit, double amount,
			const ss_ &by)
	{
		auto it = m_entities.find(target);
		if(it == m_entities.end())
			return;
		double w[3];
		ss_ scene;
		const size_t peer = it->second.kind == "player" ?
				peer_of_player(target) : 0;
		if(peer){
			const Peer &p = m_peers[peer];
			w[0] = p.pos[0], w[1] = p.pos[1] + 0.4, w[2] = p.pos[2];
			scene = p.scene;
		} else if(it->second.has_pos && scene_of(it->second, &scene)){
			world_of(it->second, w);
		} else {
			return;
		}
		json::Value ev = json::object();
		ev.set("kind", "hit");
		ev.set("pos", point(w));
		ev.set("amount", amount);
		const double max = health_max(target);
		ev.set("share", max > 0 ? std::min(1.0, amount / max) : 1.0);
		ev.set("type", jstr(hit, "type"));
		if(peer)
			ev.set("player", (int64_t)target);
		const json::Value &from = hit.get("from");
		if(from.size() == 3 && from.at(0u).is_number() &&
				from.at(1u).is_number() && from.at(2u).is_number()){
			double d[3], l = 0;
			for(unsigned k = 0; k < 3; k++){
				d[k] = from.at(k).as_number() - w[k];
				if(hit.get("away").is_true())
					d[k] = -d[k];
				l += d[k] * d[k];
			}
			l = std::sqrt(l);
			if(l > 1e-3){
				for(double &v : d)
					v /= l;
				ev.set("dir", point(d));
			}
			ev.set("from", from);
		}
		fire_event(scene, ev, by);
	}

	// c:event(kind): a type's own world event, not one of Kit's
	void Module::event_fx(const Entity &e, const ss_ &ctype, const json::Value &x,
			const ss_ &by)
	{
		const ss_ kind = jstr_at(x, 0);
		ss_ scene;
		if(!name_ok(kind) || kind == "dig" || kind == "place" ||
				kind == "hit" || kind == "blast" || kind == "respawn" ||
				!scene_of(e, &scene)){
			log_w(MODULE, "Entity %s's %s: event %s refused",
					cs(itos(e.id)), cs(ctype), cs(kind));
			return;
		}
		double w[3] = {0, 0, 0};
		if(e.has_pos)
			world_of(e, w);
		json::Value ev = json::object();
		ev.set("kind", kind);
		ev.set("pos", point(w));
		const uint64_t pid = player_id(by);
		if(pid)
			ev.set("player", (int64_t)pid);
		fire_event(scene, ev, by);
	}

	// c:effect{...}, its fields as kit/effect's parameters (api.h): each
	// clamped here, for it comes from a composition, and sent to the
	// players of the scene near enough; the arc to its player alone
	void Module::effect_fx(const Entity &e, const ss_ &ctype, const json::Value &x)
	{
		const ss_ who = "Entity "+itos(e.id)+"'s "+ctype;
		const int64_t now = interface::os::time_us();
		m_effect_tokens = std::min(EFFECT_BURST, m_effect_tokens +
				(now - m_effect_at) * 1e-6 * EFFECT_RATE);
		m_effect_at = now;
		if(m_effect_tokens < 1){
			log_v(MODULE, "%s: effect refused: past %g bursts a second",
					cs(who), EFFECT_RATE);
			return;
		}
		m_effect_tokens -= 1;
		if(!x.is_object())
			return;
		auto num = [&](const char *k, double def, double lo, double hi){
			const json::Value &v = x.get(k);
			const double d = v.is_number() ? v.as_number() : def;
			return std::isfinite(d) ? std::max(lo, std::min(hi, d)) : def;
		};
		auto vec = [&](const char *k, double out[3], double lim){
			const json::Value &v = x.get(k);
			if(v.size() != 3)
				return false;
			for(unsigned i = 0; i < 3; i++){
				const json::Value &n = v.at(i);
				if(!n.is_number() || !std::isfinite(n.as_number()) ||
						std::fabs(n.as_number()) > lim)
					return false;
				out[i] = n.as_number();
			}
			return true;
		};
		auto color_ok = [](const ss_ &c){
			if(c.size() != 7 && c.size() != 9)
				return false;
			for(size_t i = 1; i < c.size(); i++)
				if(!isxdigit((unsigned char)c[i]))
					return false;
			return c[0] == '#';
		};
		// Where: an entity's (the clients follow its look), the point, its own
		double at[3], off[3] = {0, 0, 0};
		ss_ scene;
		const Entity *on = &e;
		const json::Value &ent = x.get("entity");
		if(ent.is_number() && ent.as_number() > 0){
			auto f = m_entities.find((uint64_t)ent.as_number());
			if(f == m_entities.end() || !f->second.has_pos)
				return;
			on = &f->second;
		}
		const bool in_scene = scene_of(*on, &scene) != nullptr ||
				!scene.empty();
		if(on != &e || !vec("at", at, MAX_COORD)){
			if(!on->has_pos){
				log_i(MODULE, "%s: effect: no place to be at", cs(who));
				return;
			}
			world_of(*on, at);
		}
		vec("offset", off, 16);
		for(int k = 0; k < 3; k++)
			at[k] += off[k];
		json::Value j = json::object();
		j.set("at", point(at));
		if(on != &e){
			j.set("entity", (int64_t)on->id);
			j.set("offset", point(off));
		}
		// The particles
		int count = (int)num("count", 0, 0, MAX_EFFECT_PARTICLES);
		ss_ shape = jstr(x, "shape", "square");
		if(shape != "square" && shape != "round" && shape != "ring" &&
				shape != "voxel")
			shape = "square";
		json::Value colors = json::array(), voxels = json::array();
		const json::Value &cl = x.get("colors");
		for(unsigned i = 0; i < cl.size() && i < MAX_EFFECT_KINDS; i++)
			if(cl.at(i).is_string() && color_ok(cl.at(i).as_string()))
				colors.append(cl.at(i));
		if(shape == "voxel"){
			const json::Value &vl = x.get("voxels");
			for(unsigned i = 0; i < vl.size() && i < MAX_EFFECT_KINDS; i++)
				if(vl.at(i).is_string() && material_named(vl.at(i).as_string()))
					voxels.append(vl.at(i));
			if(!voxels.size())
				count = 0;
		}
		if(count > 0){
			j.set("count", (int64_t)count);
			j.set("shape", shape);
			j.set("colors", colors);
			j.set("voxels", voxels);
			double dir[3] = {0, 1, 0};
			vec("dir", dir, 1e6);
			const double l = std::sqrt(dir[0] * dir[0] + dir[1] * dir[1] +
					dir[2] * dir[2]);
			if(l > 1e-6){
				for(double &v : dir)
					v /= l;
			} else {
				dir[0] = dir[2] = 0, dir[1] = 1;
			}
			j.set("dir", point(dir));
			j.set("spread", num("spread", 180, 0, 180));
			const double smin = num("speed_min", 1, 0, 60);
			j.set("speed_min", smin);
			j.set("speed_max", num("speed_max", smin, smin, 60));
			j.set("gravity", num("gravity", 0, -50, 50));
			j.set("drag", num("drag", 0, 0, 20));
			const double tmin = num("ttl_min", 1, 0.05, 10);
			j.set("ttl_min", tmin);
			j.set("ttl_max", num("ttl_max", tmin, tmin, 10));
			const double zmin = num("size_min", 0.1, 0.01, 8);
			j.set("size_min", zmin);
			j.set("size_max", num("size_max", zmin, zmin, 8));
			j.set("grow", num("grow", 0, -20, 100));
			j.set("fade", num("fade", 0.3, 0, 1));
			j.set("box", num("box", 0, 0, 16));
			j.set("spin", num("spin", 0, 0, 1440));
			j.set("land", x.get("land").is_true());
		}
		// The light, without a shadow ever
		const double ltime = num("light_time", 0, 0, 2);
		const ss_ lc = jstr(x, "light_color");
		if(ltime > 0 && color_ok(lc)){
			j.set("light_color", lc);
			j.set("light_time", ltime);
			j.set("light_range", num("light_range", 8, 0.5, 40));
			j.set("light_brightness", num("light_brightness", 2, 0, 8));
		}
		// The tint on a player's body, the arc on their screen
		const json::Value &pl = x.get("player");
		const uint64_t player = pl.is_number() && pl.as_number() > 0 ?
				(uint64_t)pl.as_number() : 0;
		const double ftime = num("flash_time", 0, 0, 2);
		const ss_ fc = jstr(x, "flash_color");
		if(player && ftime > 0 && color_ok(fc)){
			j.set("flash_player", (int64_t)player);
			j.set("flash_color", fc);
			j.set("flash_time", ftime);
		}
		const double atime = num("arc_time", 0, 0, 10);
		const ss_ ac = jstr(x, "arc_color");
		double from[3];
		if(player && atime > 0 && color_ok(ac) &&
				vec("arc_from", from, MAX_COORD)){
			const size_t ap = peer_of_player(player);
			if(ap){
				json::Value a = json::object();
				a.set("from", point(from));
				a.set("color", ac);
				a.set("time", atime);
				network::send(m_server, ap, "kit:effect_arc", a.stringify());
				log_v(MODULE, "%s: a hit's arc to player %s", cs(who),
						cs(itos(player)));
			}
		}
		if(j.get("count").is_undefined() &&
				j.get("light_color").is_undefined() &&
				j.get("flash_color").is_undefined())
			return;
		const ss_ data = j.stringify();
		size_t n = 0;
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &p : m_peers){
				// ([KIT_RTS] none at an entity the fog keeps from them)
				if((in_scene && p.second.scene != scene) || fog_hides(p.first, e.id) ||
						fog_hides(p.first, on->id))
					continue;
				const double dx = p.second.pos[0] - at[0], dy = p.second.pos[1] -
						at[1], dz = p.second.pos[2] - at[2];
				if(dx * dx + dy * dy + dz * dz >
						MAX_EFFECT_RANGE * MAX_EFFECT_RANGE)
					continue;
				inetwork->send(p.first, "kit:effect", data);
				n++;
			}
		});
		log_v(MODULE, "%s: an effect of %i %s at (%.1f,%.1f,%.1f) to %zu peers",
				cs(who), count, cs(shape), at[0], at[1], at[2], n);
	}

	// A hit on an entity: its components' modify_hit hooks in their order,
	// each given the hit ({amount, type, item, crit}) and returning it as
	// it goes on (nil: as it was; an amount of 0 ends it: armour, a
	// shield, an effect's resistance, stage 9's), then its health's on_hit.
	// What it came to (0: nothing)
	double Module::apply_hit(uint64_t target, json::Value hit, const ss_ &by)
	{
		for(size_t i = 0; ; i++){
			auto it = m_entities.find(target);
			if(it == m_entities.end() || i >= it->second.comps.size())
				break;
			if(!m_types[it->second.comps[i].type].handlers.count("modify_hit"))
				continue;
			Run r;
			r.entity = target;
			r.comp = i;
			r.handler = "modify_hit";
			r.by = by;
			r.args.append(hit);
			r.args.append(by);
			m_hit_ret = json::Value();
			run(r);
			if(!m_hit_ret.is_object())
				continue;
			const json::Value &a = m_hit_ret.get("amount");
			if(a.is_number() && std::isfinite(a.as_number()))
				hit.set("amount", std::max(0.0, a.as_number()));
			const ss_ ty = jstr(m_hit_ret, "type");
			if(name_ok(ty))
				hit.set("type", ty);
		}
		const double amount = hit.get("amount").as_number();
		auto it = m_entities.find(target);
		if(it == m_entities.end())
			return 0;
		if(amount <= 0){
			log_i(MODULE, "A hit on entity %s by %s comes to nothing",
					cs(itos(target)), cs(by_text(by)));
			return 0;
		}
		if(is_bot(it->second))
			bot_attacked(target, 0, by);
		for(size_t i = 0; i < it->second.comps.size(); i++){
			const Instance &in = it->second.comps[i];
			if(!m_types[in.type].health || !in.disabled.empty())
				continue;
			Run r;
			r.entity = target;
			r.comp = i;
			r.handler = "on_hit";
			r.by = by;
			r.args.append(hit);
			r.args.append(by);
			run(r);
			hit_event(target, hit, amount, by);
			return amount;
		}
		return 0;
	}

	// ---- [KIT_CTF] Death and respawn, hurts and blasts

	// A player's health: the first enabled instance of a `health` type on
	// their entity (nullptr: none)
	Instance *Module::health_of(uint64_t player, size_t *comp)
	{
		auto it = m_entities.find(player);
		if(it == m_entities.end())
			return nullptr;
		for(size_t i = 0; i < it->second.comps.size(); i++){
			Instance &in = it->second.comps[i];
			if(m_types[in.type].health && in.disabled.empty()){
				if(comp)
					*comp = i;
				return &in;
			}
		}
		return nullptr;
	}

	// A player's health state set by Kit (its "waiting", its "hp")
	void Module::set_health(uint64_t player, const ss_ &key, const json::Value &v)
	{
		size_t comp = 0;
		Instance *h = health_of(player, &comp);
		if(!h)
			return;
		h->state.set(key, v);
		m_runtime_dirty = true;
		if(m_types[h->type].shared.count(key))
			replicate_state(m_entities[player], comp, key);
	}

	// Each round's tick: every placed player's lobby_out from the kit/lobby
	// instances' per-player states ("lobby" and "over" out, where its
	// out_of_play is on), logged as it changes; none while Stopped
	void Module::lobby_out_tick()
	{
		// ([KIT_CLIENT_REACT] (9) keep: those of a lobby with keep_own_body)
		std::set<ss_> out, keep;
		for(auto &e : m_entities)
			for(const Instance &in : e.second.comps){
				const json::Value &st = in.state.get("states");
				if(in.type != LOBBY_TYPE || !in.disabled.empty() ||
						in.params.get("out_of_play").is_false() || !st.is_object())
					continue;
				for(json::Iterator it(st); it; ++it)
					if((*it).is_string() && ((*it).as_string() == "lobby" ||
							(*it).as_string() == "over")){
						out.insert(it.key());
						if(in.params.get("keep_own_body").is_true())
							keep.insert(it.key());
					}
			}
		for(auto &pp : m_peers){
			Peer &p = pp.second;
			const bool o = m_session.running && p.player && !p.editing &&
					out.count("player:"+itos(p.player));
			const bool k = o && keep.count("player:"+itos(p.player));
			if(o == p.lobby_out && k == p.lobby_keep)
				continue;
			p.lobby_out = o;
			p.lobby_keep = k;
			log_i(MODULE, "%s is %s", cs(p.name), !o ? "in play" : k ?
					"out of play (a lobby), their own body kept" :
					"out of play (a lobby)");
		}
	}

	// The most health a player has (their health's max)
	double Module::health_max(uint64_t player)
	{
		const Instance *h = health_of(player);
		if(!h)
			return 0;
		const json::Value &m = h->state.get("max").is_number() ?
				h->state.get("max") : h->params.get("max");
		return m.is_number() ? m.as_number() : 0;
	}

	// A player back from a death: not waiting, their health at its max, at
	// their spawn (their team's pad...), through the kits
	void Module::revive(uint64_t player)
	{
		set_health(player, "waiting", false);
		const double max = health_max(player);
		if(max > 0)
			set_health(player, "hp", max);
		const size_t peer = peer_of_player(player);
		if(peer)
			respawn_at(player, peer);
		else if(is_bot_id(player))
			bot_respawn(player);
		give_kits(player, true);
	}

	// A player's death (their health's c:died(by, type)): on_died(c,
	// player, by, type) of every instance in their scene, on the root and
	// on their entity; their inventory by on_death; then by kit/game_rules'
	// respawn: "at_once" back at their spawn, "on_signal" waiting (no
	// actions, the body still) until a c:respawn_waiting() (game_rules'
	// input "respawn")
	void Module::player_death(uint64_t player, const ss_ &by, const ss_ &type)
	{
		auto pe = m_entities.find(player);
		if(pe == m_entities.end() || player_waiting(player))
			return;
		const size_t peer = peer_of_player(player);
		ss_ scene = peer ? m_peers[peer].scene : ss_();
		// [KIT_GUIDE_BOTS_2] a bot's scene
		if(!peer && is_bot(pe->second))
			scene_of(pe->second, &scene);
		for(auto &e : m_entities){
			ss_ es;
			const bool here = e.first == player || (e.second.parent == 1 &&
					!e.second.has_pos) || (!scene.empty() &&
					e.second.kind != "player" &&
					scene_of(e.second, &es) && es == scene);
			if(!here)
				continue;
			for(size_t i = 0; i < e.second.comps.size(); i++){
				if(!m_types[e.second.comps[i].type].handlers.count("on_died"))
					continue;
				Run r;
				r.entity = e.first;
				r.comp = i;
				r.handler = "on_died";
				r.by = by;
				r.args.append((int64_t)player);
				r.args.append(by);
				r.args.append(type);
				queue_run(r);
			}
		}
		player_died(player);
		bot_foes_forget(player);
		const uint64_t bid = actor_id(by);
		const ss_ bn = !bid || !m_entities.count(bid) ? by :
				is_bot(m_entities[bid]) ? bot_name(m_entities[bid]) : m_entities[bid].name;
		const ss_ vname = is_bot(pe->second) ? bot_name(pe->second) : pe->second.name;
		// [KIT_AGENT_NEXT_1] 3b
		if(m_test.on && m_active == m_test.session && m_test.bots.count(player))
			playtest_death(player, bid && bid != player ? bn : by, type);
		// [KIT_HIT_FEEDBACK] the kill message to the session's players: who
		// (a player, else none), whom, with what (the hit's item; none: its
		// damage type)
		{
			json::Value km = json::object();
			km.set("victim", vname);
			km.set("by", bid && bid != player ? bn : ss_());
			km.set("item", bid ? m_striking : ss_());
			km.set("type", type);
			const ss_ data = km.stringify();
			log_i(MODULE, "Kill message: %s", cs(data));
			network::access(m_server, [&](network::Interface *inetwork){
				for(auto &p : m_peers)
					inetwork->send(p.first, "kit:kill", data);
			});
		}
		if(jstr(game_rules(scene), "respawn") == "on_signal"){
			set_health(player, "waiting", true);
			log_i(MODULE, "%s died (%s by %s): waiting to respawn",
					cs(vname), cs(type), cs(bn));
			return;
		}
		log_i(MODULE, "%s died (%s by %s): respawns at once",
				cs(vname), cs(type), cs(bn));
		revive(player);
	}

	// [KIT_RACE_PIECES] kit/checkpoint's progress, each player's last one
	// passed (its per_player state `last`), is its scene's: a run's set of it
	// copied to every other kit/checkpoint there, so each reads the same.
	// simplified: one course a scene; one spawned in play starts empty until
	// the next set
	void Module::share_checkpoints(const Entity &from, const json::Value &last)
	{
		ss_ scene, s;
		scene_of(from, &scene);
		for(auto &p : m_entities)
			for(Instance &ci : p.second.comps)
				if(ci.type == CHECKPOINT_TYPE && p.first != from.id &&
						scene_of(p.second, &s) && s == scene)
					ci.state.set("last", last.deepcopy());
	}

	// c:respawn_waiting(): every player of the round waiting to respawn
	// back at their spawn ([KIT_BOT_DRIVE] a bot too); how many.
	// [KIT_RACE_PIECES] only: that player alone
	int Module::respawn_waiting(uint64_t only)
	{
		sv_<uint64_t> list;
		for(auto &e : m_entities)
			if((!only || e.first == only) && (e.second.kind == "player" ||
					(e.second.has_pos && is_bot(e.second))) &&
					player_waiting(e.first))
				list.push_back(e.first);
		for(uint64_t id : list)
			revive(id);
		return (int)list.size();
	}

	// Whether Kit lets a player take damage that is no player's hit (a
	// component's c:hurt, a blast), and why not: waiting to respawn, the
	// game's peaceful, the region at them (its damage rule for them)
	bool Module::takes_damage(uint64_t player, ss_ &why)
	{
		if(out_of_play(player)){
			why = player_waiting(player) ? "waiting to respawn" : "out of play";
			return false;
		}
		// [KIT_SCENE_TREE] their scene's rules
		const size_t tp = peer_of_player(player);
		ss_ ps;
		auto pe = m_entities.find(player);
		if(tp)
			ps = m_peers[tp].scene;
		else if(pe != m_entities.end())
			scene_of(pe->second, &ps);
		if(game_rules(ps).get("peaceful").is_true()){
			why = "Peaceful: players take no damage";
			return false;
		}
		if(!tp)
			return true;
		const pv::Vector3DInt32 c = cell_of(m_peers[tp].pos);
		return allows(tp, "damage", c.getX(), c.getY(), c.getZ(), &why);
	}

	// c:hurt(player, amount | {amount, fraction, type}): a player of the
	// round hurt by a component, through their modifiers and health as a
	// hit (type "hurt" by default); fraction: of their health's max
	void Module::hurt(const Entity &e, const ss_ &ctype, const json::Value &h,
			const ss_ &by)
	{
		const json::Value &pv = h.at(0u);
		const uint64_t id = pv.is_number() && pv.as_number() > 0 ?
				(uint64_t)pv.as_number() : 0;
		auto it = m_entities.find(id);
		const ss_ who = "Entity "+itos(e.id)+"'s "+ctype;
		// ([KIT_GOAL_PRIORITIES] a bot too: kit/bot's attack)
		if(it == m_entities.end() || (it->second.kind != "player" &&
				!is_bot_id(id))){
			log_w(MODULE, "%s: hurt: %s is no player", cs(who), cs(itos(id)));
			return;
		}
		const ss_ tname = is_bot(it->second) ? bot_name(it->second) : it->second.name;
		const json::Value &a = h.at(1u);
		const json::Value &f = h.at(2u);
		double amount = a.is_number() ? a.as_number() : 0;
		if(f.is_number())
			amount = f.as_number() * health_max(id);
		if(!std::isfinite(amount) || amount <= 0)
			return;
		ss_ why;
		if(!takes_damage(id, why)){
			log_i(MODULE, "%s: hurt of %s refused: %s", cs(who),
					cs(tname), cs(why));
			return;
		}
		json::Value hit = json::object();
		hit.set("amount", amount);
		hit.set("type", name_ok(jstr_at(h, 3)) ? jstr_at(h, 3) : ss_("hurt"));
		hit.set("item", ss_());
		hit.set("crit", false);
		log_i(MODULE, "%s hurts %s: %g %s", cs(who), cs(tname),
				amount, cs(jstr(hit, "type")));
		apply_hit(id, hit, by);
	}

	// c:explode{at, radius, power, kill, hurt, share, friendly_fire, type}
	// ({x, y, z, radius, power, kill, hurt, share, friendly_fire, type}
	// here): a blast at a world point of the entity's scene. Each cell
	// within radius whose voxel's blast_resist is below the strength
	// there (power, falling to 0 at radius) goes to air, a game change,
	// but for those a region forbids digging to any player (its dig rule
	// not "all"); the players within kill are hit for their health's max,
	// those within hurt for share of it, as a hit of type `type` (Kit's
	// takes_damage; friendly_fire false: a team's friendly_fire spares the
	// members of the team of the player who set it off); on_blast(c, pos,
	// by) of the entities within radius. Kit's blasts a second
	// (EXPLODE_RATE) are limited
	void Module::explode(const Entity &e, const ss_ &ctype, const json::Value &x,
			const ss_ &by)
	{
		const ss_ who = "Entity "+itos(e.id)+"'s "+ctype;
		const int64_t now = interface::os::time_us();
		m_blast_tokens = std::min(EXPLODE_BURST, m_blast_tokens +
				(now - m_blast_at) * 1e-6 * EXPLODE_RATE);
		m_blast_at = now;
		if(m_blast_tokens < 1){
			log_w(MODULE, "%s: explode refused: past %g blasts a second",
					cs(who), EXPLODE_RATE);
			add_log(e.id, "explode refused: past the blasts a second");
			return;
		}
		m_blast_tokens -= 1;
		ss_ scene;
		main_context::SceneReference sref = scene_of(e, &scene);
		if(!sref){
			log_w(MODULE, "%s: explode: not in a scene", cs(who));
			return;
		}
		double at[3];
		for(unsigned k = 0; k < 3; k++){
			const json::Value &v = x.at(k);
			at[k] = v.is_number() ? v.as_number() : 0;
			if(!std::isfinite(at[k]) || std::fabs(at[k]) > MAX_COORD)
				return;
		}
		auto arg = [&](unsigned i, double def, double hi){
			const json::Value &v = x.at(i);
			const double d = v.is_number() ? v.as_number() : def;
			return std::isfinite(d) ? std::max(0.0, std::min(hi, d)) : def;
		};
		const double radius = arg(3, 0, MAX_BLAST_RADIUS);
		const double power = arg(4, 1, 1000);
		const double kill = arg(5, radius, MAX_BLAST_REACH);
		const double hurt_r = arg(6, 0, MAX_BLAST_REACH);
		const double share = arg(7, 0.5, 1);
		const bool ff = !x.at(8u).is_false();
		const ss_ htype = name_ok(jstr_at(x, 9)) ? jstr_at(x, 9) :
				ss_("blast");
		// The cells: those in the sphere, by their voxel's resistance
		sv_<pv::Vector3DInt32> cells;
		// [KIT_PARTICLES] (the blast event's voxels: the commonest of those
		// it may carve)
		std::map<ss_, int> blown;
		const int r = (int)std::ceil(radius);
		const pv::Vector3DInt32 c0 = cell_of(at);
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(sref);
			if(!w || radius <= 0)
				return;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const auto &fmt = reg->get_format();
			for(int dx = -r; dx <= r; dx++)
				for(int dy = -r; dy <= r; dy++)
					for(int dz = -r; dz <= r; dz++){
						const pv::Vector3DInt32 q = c0 +
								pv::Vector3DInt32(dx, dy, dz);
						const double ex = q.getX() - at[0], ey = q.getY() -
								at[1], ez = q.getZ() - at[2];
						const double d = std::sqrt(ex * ex + ey * ey + ez * ez);
						if(d > radius || !loaded(w, q))
							continue;
						const uint32_t id = (uint32_t)fmt.id.get(
								w->get_voxel(q, true).data);
						if(id <= 1)
							continue;
						const interface::VoxelDefinition *def = reg->get(id);
						if(!def)
							continue;
						auto mi = m_registered.find(world::material_of(
								def->name.block_name));
						const double resist = mi == m_registered.end() ? 0 :
								mi->second.blast_resist;
						if(resist > 0 && resist >= power * (1 - d / radius))
							continue;
						cells.push_back(q);
						blown[world::material_of(def->name.block_name)]++;
					}
		});
		size_t kept = 0, carved = 0;
		for(const pv::Vector3DInt32 &q : cells){
			const Entity *re = nullptr;
			const Instance *rg = region_at(scene, q.getX(), q.getY(),
					q.getZ(), &re);
			if(rg){
				const json::Value &rule = rg->state.get("rules").get("dig");
				const ss_ dig = rule.is_string() ? rule.as_string() :
						jstr(rg->params, "dig", "none");
				if(dig != "all"){
					kept++;
					continue;
				}
			}
			Write w;
			w.scene = sref;
			w.p = q;
			w.voxel = "air";
			w.by = by;
			w.origin = 'g';
			if(!set_voxel(w))
				m_pending_voxels.push_back(w);
			carved++;
		}
		log_i(MODULE, "%s explodes at (%.2f,%.2f,%.2f) radius %g power %g: "
				"%zu cells to air, %zu protected", cs(who), at[0], at[1], at[2],
				radius, power, carved, kept);
		// [KIT_AIRSHIPS] stage 4: the ships' voxels near it
		ships_blast(sref, at, radius, power, by, who);
		// [KIT_PARTICLES] The blast as a world event
		{
			sv_<std::pair<int, ss_>> most;
			for(auto &b : blown)
				most.push_back(std::make_pair(-b.second, b.first));
			std::sort(most.begin(), most.end());
			json::Value vs = json::array();
			for(size_t i = 0; i < most.size() && i < MAX_EFFECT_KINDS; i++)
				vs.append(most[i].second);
			json::Value ev = json::object();
			ev.set("kind", "blast");
			ev.set("pos", point(at));
			ev.set("radius", radius);
			ev.set("voxels", vs);
			ev.set("cells", (int64_t)carved);
			fire_event(scene, ev, by);
		}
		// The players: their bodies' middle (Peer::pos is the bottom + 0.5)
		const uint64_t me = actor_id(by);
		sv_<std::pair<uint64_t, double>> hits;
		auto within = [&](uint64_t id, const double mid[3]){
			const double dx = mid[0] - at[0], dy = mid[1] - at[1], dz = mid[2] - at[2];
			const double d = std::sqrt(dx * dx + dy * dy + dz * dz);
			const double f = d <= kill ? 1 : d <= hurt_r ? share : 0;
			if(f > 0)
				hits.push_back(std::make_pair(id, f));
		};
		for(auto &p : m_peers){
			if(!p.second.player || p.second.scene != scene)
				continue;
			const double mid[3] = {p.second.pos[0], p.second.pos[1] + 0.4,
					p.second.pos[2]};
			within(p.second.player, mid);
		}
		// [KIT_GOAL_PRIORITIES] the bots (their feet + 0.9)
		for(auto &p : m_entities){
			ss_ bs;
			if(!p.second.has_pos || !is_bot(p.second) || !scene_of(p.second, &bs) ||
					bs != scene)
				continue;
			double mid[3];
			world_of(p.second, mid);
			mid[1] += 0.9;
			within(p.first, mid);
		}
		for(auto &h : hits){
			auto pe = m_entities.find(h.first);
			if(pe == m_entities.end())
				continue;
			ss_ why;
			if(!takes_damage(h.first, why) || (!ff && me && me != h.first &&
					spared(me, h.first, why))){
				log_i(MODULE, "%s's blast spares %s: %s", cs(who),
						cs(is_bot(pe->second) ? bot_name(pe->second) : pe->second.name), cs(why));
				continue;
			}
			json::Value hit = json::object();
			hit.set("amount", h.second * health_max(h.first));
			hit.set("type", htype);
			hit.set("item", ss_());
			hit.set("crit", false);
			hit.set("from", point(at));
			hit.set("away", true);
			log_i(MODULE, "%s's blast hits %s: %g %s", cs(who),
					cs(is_bot(pe->second) ? bot_name(pe->second) : pe->second.name),
					hit.get("amount").as_number(),
					cs(htype));
			apply_hit(h.first, hit, by);
		}
		// on_blast(c, pos, by) of the entities within radius
		json::Value pos = json::array();
		for(int k = 0; k < 3; k++)
			pos.append(at[k]);
		size_t told = 0;
		for(auto &o : m_entities){
			ss_ os;
			if(o.first == e.id || !o.second.has_pos || o.second.kind ==
					"player" || !scene_of(o.second, &os) || os != scene)
				continue;
			double w[3];
			world_of(o.second, w);
			const double dx = w[0] - at[0], dy = w[1] - at[1],
					dz = w[2] - at[2];
			if(dx * dx + dy * dy + dz * dz > radius * radius)
				continue;
			for(size_t i = 0; i < o.second.comps.size() &&
					told < MAX_BLAST_TOLD; i++){
				if(!m_types[o.second.comps[i].type].handlers.count("on_blast"))
					continue;
				Run rr;
				rr.entity = o.first;
				rr.comp = i;
				rr.handler = "on_blast";
				rr.by = by;
				rr.args.append(pos);
				rr.args.append(by);
				queue_run(rr);
				told++;
			}
		}
	}

	void Module::respawn_at(uint64_t player, size_t peer)
	{
		const ss_ scene = m_peers[peer].scene;
		const Entity *pad = nullptr, *spawner = nullptr;
		for(auto &e : m_entities){
			ss_ es;
			if(!e.second.has_pos || !scene_of(e.second, &es) || es != scene)
				continue;
			for(const Instance &in : e.second.comps){
				const Type &ty = m_types[in.type];
				if(ty.team && in_team(player, e.first))
					pad = &e.second;
				else if(ty.spawn && (ty.spawn_param.empty() ||
						in.params.get(ty.spawn_param).is_true()))
					spawner = &e.second;
			}
		}
		const Entity *at = pad ? pad : spawner;
		const ss_ who = m_peers[peer].name;
		if(!at){
			log_i(MODULE, "%s respawns at the app's spawn", cs(who));
			m_server->emit_event("kit:spawn_player", new SpawnPlayer(peer));
			return;
		}
		double w[3];
		Turn wq;
		world_of(*at, w, &wq);
		log_i(MODULE, "%s respawns at entity %s", cs(who), cs(itos(at->id)));
		to_scene(peer, "", w[0], w[1], w[2], wq.yaw());
		// [KIT_PARTICLES] simplified: not at the app's own spawn, above, whose
		// place the app decides later
		json::Value ev = json::object();
		ev.set("kind", "respawn");
		ev.set("pos", point(w));
		ev.set("player", (int64_t)player);
		fire_event(scene, ev, "player:"+itos(player));
	}

	// A player's knockback: their body's speed added to, away along the
	// hit's direction (dx, dz, level) and a little up, put again so the
	// client steps from it
	void Module::knock(size_t peer, double dx, double dz, double k)
	{
		auto bi = m_bodies.find(peer);
		if(!m_host.controls || bi == m_bodies.end() || !bi->second.put ||
				bi->second.seat || k <= 0)
			return;
		Body &b = bi->second;
		json::Value st = b.state.deepcopy();
		json::Value v = json::array();
		const json::Value &ov = st.get("vel");
		const double add[3] = {dx * k, k * 0.4, dz * k};
		// [KIT_WALKER_FRAME] On an object its velocity is the object's: move.lua
		// takes the world's knock out of the frame
		const bool framed = st.get("frame").is_number();
		for(unsigned i = 0; i < 3; i++)
			v.append(framed ? add[i] : (ov.is_array() && ov.at(i).is_number() ?
					ov.at(i).as_number() : 0) + add[i]);
		st.set(framed ? "push" : "vel", v);
		st.set("ground", false);
		log_i(MODULE, "%s knocked back (%.2f, %.2f, %.2f)",
				cs(m_peers[peer].name), add[0], add[1], add[2]);
		put_body(peer, b, 0, 0, 0, 0, &st);
	}

	// The item's wear and a drop, by kit/equipment's on_tool on the
	// player's entity, their run: cost of the held item's uses (it breaks
	// at 0, one taken), drop added. [KIT_TOOLS_2] The wear is the held
	// instance's (the first of the item in the inventory); shot (an
	// object: {rounds, magazine, ammo}) takes a shot's rounds from its
	// magazine, or its ammo item where it has none. Run with only the
	// item it says the instance (equipment's "held", the client's). False:
	// refused (why: no rounds)
	bool Module::tool_run(uint64_t player, const ss_ &item, int64_t cost,
			int64_t uses, const ss_ &drop, const json::Value &shot, ss_ *why)
	{
		size_t comp = 0;
		if(!equipment_of(player, &comp) || (drop.empty() && item.empty()))
			return true;
		Run r;
		r.entity = player;
		r.comp = comp;
		r.handler = "on_tool";
		r.by = "player:"+itos(player);
		r.args.append(item);
		r.args.append(cost);
		r.args.append(uses);
		r.args.append(drop.empty() ? json::null() : json::Value(drop));
		r.args.append(shot.is_object() ? shot : json::null());
		run(r);
		if(m_ret.is_array() && m_ret.at(0u).is_boolean() &&
				!m_ret.at(0u).as_boolean()){
			if(why)
				*why = jstr_at(m_ret, 1);
			return false;
		}
		// [KIT_SOUNDS] equipment's on_tool says "broke" (true, "broke"):
		// the item's break sound where its holder is
		if(m_ret.is_array() && jstr_at(m_ret, 1) == "broke")
			play_item_sound(peer_of_player(player), item, "break", false);
		return true;
	}

	// ([KIT_GOAL_PRIORITIES] a bot's too: bot_use_item)
	void Module::item_hooks_of(uint64_t actor, const ss_ &by, const ss_ &scene,
			const ss_ &item, const ss_ &action, const json::Value &target)
	{
		for(auto &e : m_entities){
			ss_ es;
			const bool here = e.first == actor || (e.second.parent == 1 &&
					!e.second.has_pos) || (
					e.second.kind != "player" && scene_of(e.second, &es) &&
					es == scene);
			if(!here)
				continue;
			for(size_t i = 0; i < e.second.comps.size(); i++){
				if(!m_types[e.second.comps[i].type].handlers.count("on_item"))
					continue;
				Run r;
				r.entity = e.first;
				r.comp = i;
				r.handler = "on_item";
				r.by = by;
				r.args.append(item);
				r.args.append(action);
				r.args.append(target);
				r.args.append(by);
				queue_run(r);
			}
		}
	}

	// A placed peer's use of their hands now (a hit, an item's use): past
	// its cooldown (the game's clock), taken; false: refused, why
	bool Module::cooled(size_t peer, const json::Value &sheet, ss_ &why)
	{
		ToolUse &tu = m_tool_use[peer];
		const int64_t now = now_us();
		const double cd = sheet.get("cooldown").as_number();
		if(tu.used && now >= tu.used_us && now - tu.used_us < cd * 1e6){
			why = "cooling down";
			return false;
		}
		tu.used = true;
		tu.used_us = now;
		return true;
	}

	void Module::on_hit_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const ss_ data = packet.data.substr(0, 32);
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		if(waiting_refused(pi->second, "hit"))
			return;
		auto refuse = [&](const ss_ &why){
			auto p = m_peers.find(peer);
			if(p != m_peers.end() && log_refusal(p->second, why))
				log_i(MODULE, "A hit on entity %s by %s refused: %s", cs(data),
						cs(p->second.name), cs(why));
		};
		Peer &p = pi->second;
		if(!m_session.running)
			return refuse("the server is Stopped");
		if(p.editing)
			return refuse("in edit mode");
		char *end = nullptr;
		const uint64_t id = strtoull(data.c_str(), &end, 10);
		if(data.empty() || !end || *end)
			return refuse("not an entity's id");
		auto it = m_entities.find(id);
		if(it == m_entities.end() || !it->second.has_pos || id == p.player)
			return refuse("no such target");
		bool health = false;
		for(const Instance &in : it->second.comps)
			health = health || (m_types[in.type].health && in.disabled.empty());
		ss_ scene;
		scene_of(it->second, &scene);
		if(!health || scene != p.scene)
			return refuse(!health ? "it has no health" : "in another scene");
		const json::Value *sheet = nullptr;
		const ss_ item = hands_of(p.player, &sheet);
		if(!sheet || jstr(*sheet, "use") != "melee")
			return refuse(item.empty() ? "nothing in hand" : item+
					" is not a melee item");
		if(!has_item(p.name, item))
			return refuse("no "+item+" in their inventory");
		// From the eye (the body's bottom and 1.55; Peer::pos is its
		// bottom and 0.5) to the target's middle (a player's body's: its
		// node's 0.35 up), less the body's half width
		const bool player = it->second.kind == "player";
		double t[3];
		world_of(it->second, t);
		if(player)
			t[1] += 0.35;
		const double eye[3] = {p.pos[0], p.pos[1] + 1.05, p.pos[2]};
		const double dx = t[0] - eye[0], dy = t[1] - eye[1], dz = t[2] - eye[2];
		const double d = std::max(0.0, std::sqrt(dx * dx + dy * dy + dz * dz) -
				(player ? 0.45 : 0.5));
		const double reach = sheet->get("reach").as_number();
		if(d > reach + 0.25)
			return refuse("out of reach ("+dtos(d)+" m)");
		if(!in_sight(scene_of(it->second), eye, t))
			return refuse("not in sight");
		ss_ why;
		if(!cooled(peer, *sheet, why))
			return refuse(why);
		if(!hit_allowed(peer, it->second, why)){
			tell(peer, why);
			return refuse(why);
		}
		// The hit: the amount less the falloff at its distance, a critical
		// one falling (the attacker's body going down in the air)
		double amount = sheet->get("damage").as_number() *
				(1 - sheet->get("falloff").as_number() * std::min(1.0, d / reach));
		bool crit = false;
		auto bi = m_bodies.find(peer);
		if(bi != m_bodies.end()){
			const json::Value &v = bi->second.state.get("vel");
			crit = !bi->second.state.get("ground").is_true() && v.is_array() &&
					v.at(1u).is_number() && v.at(1u).as_number() < -1;
		}
		// [KIT_SOUNDS] the swing's sound for the others (the client played
		// it; a swing at nothing is its client's alone)
		play_item_sound(peer, item, "swing", true);
		// The hit; then the item worn (it may break)
		const json::Value sh = sheet->deepcopy();
		const uint64_t me = p.player;
		strike(peer, id, item, sh, amount, crit, dx, dz, true);
		tool_run(me, item, json::jint(sh, "wear_hit", 1),
				json::jint(sh, "uses", 0), "");
	}

	// [KIT_TOOLS_2] A hit Kit's rules allow landing (a melee hit's, a
	// shot's): logged, the target's modifiers and health, knockback on a
	// player (away along dx, dz, or where the attacker looks when on
	// top), the hooks' "hit". allowed: Kit's rules asked already; else
	// asked here (refused: logged and told)
	void Module::strike(size_t peer, uint64_t id, const ss_ &item,
			const json::Value &sheet, double amount, bool crit, double dx,
			double dz, bool allowed)
	{
		auto it = m_entities.find(id);
		auto pi = m_peers.find(peer);
		if(it == m_entities.end() || pi == m_peers.end())
			return;
		Peer &p = pi->second;
		ss_ why;
		if(!allowed && !hit_allowed(peer, it->second, why)){
			tell(peer, why);
			if(log_refusal(p, why))
				log_i(MODULE, "A hit on entity %s by %s refused: %s",
						cs(itos(id)), cs(p.name), cs(why));
			return;
		}
		if(crit)
			amount *= sheet.get("crit").as_number();
		json::Value hit = json::object();
		hit.set("amount", amount);
		hit.set("type", jstr(sheet, "damage_type", "normal"));
		hit.set("item", item);
		hit.set("crit", crit);
		// [KIT_PARTICLES] (their body's middle, as hit_event's target's)
		const double hf[3] = {p.pos[0], p.pos[1] + 0.4, p.pos[2]};
		hit.set("from", point(hf));
		const ss_ by = "player:"+itos(p.player);
		log_i(MODULE, "%s hits entity %s with %s: %g %s%s", cs(p.name),
				cs(itos(id)), cs(item), amount, cs(jstr(hit, "type")),
				crit ? " (critical)" : "");
		const double k = sheet.get("knockback").as_number();
		// [KIT_SOUNDS] the item's hit sound where the target is
		{
			double tw[3];
			world_of(it->second, tw);
			play_sound(jstr(sheet, "sound_hit"), &p.scene, tw, item+"'s hit");
		}
		// Not after a respawn (a put since)
		const size_t tp = it->second.kind == "player" ? peer_of_player(id) : 0;
		const int64_t puts = m_bodies.count(tp) ? m_bodies[tp].puts : -1;
		m_striking = item;
		const double came = apply_hit(id, hit, by);
		m_striking.clear();
		// [KIT_HIT_FEEDBACK] the attacker told it landed (the crosshair's
		// hit marker)
		if(came > 0 && m_peers.count(peer)){
			json::Value hl = json::object();
			hl.set("id", (int64_t)id);
			hl.set("amount", came);
			network::send(m_server, peer, "kit:hit_landed", hl.stringify());
		}
		if(came > 0 && tp && m_bodies.count(tp) && m_bodies[tp].puts == puts &&
				!out_of_play(id)){
			// Away from the attacker, or where they look when on top
			double kx = dx, kz = dz;
			double l = std::sqrt(kx * kx + kz * kz);
			if(l < 0.2){
				const double a = m_bodies.count(peer) ?
						m_bodies[peer].look_yaw * 0.017453292519943295 : 0;
				kx = std::sin(a), kz = std::cos(a), l = 1;
			}
			knock(tp, kx / l, kz / l, k);
		}
		if(m_peers.count(peer))
			item_hooks(peer, item, "hit", json::Value((int64_t)id));
	}

	void Module::on_item_use_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const ss_ data = packet.data.substr(0, 32);
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		if(waiting_refused(pi->second, "item use"))
			return;
		Peer &p = pi->second;
		auto refuse = [&](const ss_ &why){
			if(log_refusal(p, why))
				log_i(MODULE, "An item's use by %s refused: %s", cs(p.name),
						cs(why));
		};
		if(!m_session.running || p.editing)
			return refuse(p.editing ? "in edit mode" : "the server is Stopped");
		const json::Value *sheet = nullptr;
		const ss_ item = hands_of(p.player, &sheet);
		if(!sheet || jstr(*sheet, "use") != "use" || !has_item(p.name, item))
			return refuse("no item of use kind \"use\" in hand");
		uint64_t id = strtoull(data.c_str(), nullptr, 10);
		auto it = m_entities.find(id);
		ss_ scene;
		double w[3], d2 = 0;
		if(id && (it == m_entities.end() || !it->second.has_pos ||
				!scene_of(it->second, &scene) || scene != p.scene))
			id = 0;
		if(id){
			world_of(it->second, w);
			for(int k = 0; k < 3; k++)
				d2 += (w[k] - p.pos[k]) * (w[k] - p.pos[k]);
			// [KIT_TABLE_IN_WORLD] as a use: from a chair what is at its table
			ss_ no;
			const int reach = chair_reach(peer, it->second, &no);
			if(reach < 0 || (!reach && d2 > m_host.use_range * m_host.use_range))
				id = 0;
		}
		ss_ why;
		if(!cooled(peer, *sheet, why))
			return refuse(why);
		log_i(MODULE, "%s uses %s on entity %s", cs(p.name), cs(item),
				cs(itos(id)));
		item_hooks(peer, item, "use", json::Value((int64_t)id));
	}
// vim: set noet ts=4 sw=4:
