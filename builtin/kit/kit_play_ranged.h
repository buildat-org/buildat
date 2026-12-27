// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's play: ranged items ([KIT_TOOLS_2]), digging and placing;
// inventory play ([KIT_INVENTORY_PLAY]); input actions, orders, UI
// presses, join and leave.
// Included by kit_play.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// ---- [KIT_TOOLS_2] (stage 7c's second part) Ranged items: "kit:draw"
	// (a charge's draw begun), "kit:shoot" {dir} (a shot along the aim
	// from the eye), "kit:reload" (api.h). The server decides as a melee
	// hit's: Running, out of the tools, a ranged item held, its cooldown,
	// a reload not under way, the rounds (kit/equipment's on_tool: the
	// held instance's magazine, or its ammo item where it has none); a
	// hitscan's pellets hit what a ray from the eye meets first within
	// its range (a solid voxel stops it), a projectile flies (speed,
	// gravity, lifetime) and hits what its path meets; each hit through
	// strike() (Kit's rules, the modifiers, health).
	// simplified: no lag compensation (a hit lands where the target is
	// now on the server); add it if arenas play badly

	// Where a ray (d a unit vector) from o meets a solid voxel of the
	// scene: its distance, max if none within it. Steps of a tenth of a
	// metre (2000 at most). [KIT_STATIONS_LEFTOVERS] Water stops it too
	// (Kit's water kind: edge material 10, terrain.h); a cell not loaded
	// does not (controls.lua's impact marker reads both the same)
	double Module::ray_wall(main_context::SceneReference scene, const double o[3],
			const double d[3], double max)
	{
		double hit = max;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(scene);
			if(!w)
				return;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const auto &fmt = reg->get_format();
			const double step = std::max(0.1, max / 2000);
			for(double t = std::min(step, max); ; t = std::min(t + step, max)){
				const double p[3] = {o[0] + d[0] * t, o[1] + d[1] * t,
						o[2] + d[2] * t};
				const interface::VoxelDefinition *def = reg->get(
						(uint32_t)fmt.id.get(w->get_voxel(cell_of(p),
						true).data));
				if(def && (def->physically_solid || def->edge_material_id == 10)){
					hit = t;
					return;
				}
				if(t >= max)
					return;
			}
		});
		return hit;
	}

	// A ray's entry into a box (lo...hi) at t >= 0
	bool Module::ray_box(const double o[3], const double d[3],
			const double lo[3], const double hi[3], double &t)
	{
		double t0 = 0, t1 = 1e30;
		for(int k = 0; k < 3; k++){
			if(std::fabs(d[k]) < 1e-12){
				if(o[k] < lo[k] || o[k] > hi[k])
					return false;
				continue;
			}
			double a = (lo[k] - o[k]) / d[k], b = (hi[k] - o[k]) / d[k];
			if(a > b)
				std::swap(a, b);
			t0 = std::max(t0, a);
			t1 = std::min(t1, b);
			if(t0 > t1)
				return false;
		}
		t = t0;
		return true;
	}

	const sv_<Module::Healthy>& Module::healthy()
	{
		if(m_healthy_gen == m_scan_gen)
			return m_healthy;
		m_healthy_gen = m_scan_gen;
		m_healthy.clear();
		for(auto &p : m_entities){
			const Entity &e = p.second;
			bool health = false;
			for(const Instance &in : e.comps)
				health = health || m_types[in.type].health;
			if(!health || !e.has_pos)
				continue;
			Healthy h;
			h.id = e.id;
			world_of(e, h.w);
			m_healthy.push_back(h);
		}
		return m_healthy;
	}

	uint64_t Module::ray_target(const ss_ &scene, const double o[3],
			const double d[3], double max, uint64_t skip, double &t,
			bool &head, uint64_t ship)
	{
		uint64_t best = 0;
		// ([KIT_ENT_PERF] healthy(); one whose place as listed is further than
		// HEALTHY_SLACK from the ray's segment is not looked at. simplified: the
		// list's places are this tick's or the last's: a body past 120 m/s
		// between them is missed)
		static constexpr double HEALTHY_SLACK = 4 + 1.2;
		for(const Healthy &h : healthy()){
			if(h.id == skip)
				continue;
			double a = 0, q2 = 0;
			for(int k = 0; k < 3; k++)
				a += (h.w[k] - o[k]) * d[k];
			a = std::max(0.0, std::min(max, a));
			for(int k = 0; k < 3; k++)
				q2 += (h.w[k] - o[k] - d[k] * a) * (h.w[k] - o[k] - d[k] * a);
			if(q2 > HEALTHY_SLACK * HEALTHY_SLACK)
				continue;
			auto ei = m_entities.find(h.id);
			if(ei == m_entities.end())
				continue;
			const Entity &en = ei->second;
			bool health = false;
			for(const Instance &in : en.comps)
				health = health || (m_types[in.type].health &&
						in.disabled.empty());
			ss_ es;
			if(!health || !scene_of(en, &es) || es != scene)
				continue;
			if(ship && (en.kind == "player" || is_bot(en)) && aboard(h.id, ship))
				continue;
			// ([KIT_LOBBY_OUT_OF_PLAY] one in a lobby is passed through)
			if(en.kind == "player" && (lobby_out(h.id) || camera_only(h.id)))
				continue;
			double w[3], et = 0;
			world_of(en, w);
			const bool player = en.kind == "player";
			const double r = player ? 0.35 : 0.5;
			const double lo[3] = {w[0] - r, w[1] - (player ? 0.5 : r),
					w[2] - r};
			const double hi[3] = {w[0] + r, w[1] + (player ? 1.2 : r),
					w[2] + r};
			if(!ray_box(o, d, lo, hi, et) || et > max)
				continue;
			best = h.id;
			max = t = et;
			head = player && o[1] + d[1] * et > w[1] + 0.9;
		}
		return best;
	}

	// The aim d turned at random within spread (radians) off it
	void Module::spread_dir(const double d[3], double spread, double out[3])
	{
		static std::mt19937 rng(std::random_device{}());
		std::uniform_real_distribution<double> u(0, 1);
		const double a = spread * std::sqrt(u(rng)), phi = 2 * 3.14159265358979323846 * u(rng);
		// Two unit vectors across d
		double x[3] = {0, 1, 0};
		if(std::fabs(d[1]) > 0.9)
			x[0] = 1, x[1] = 0;
		double v1[3] = {d[1] * x[2] - d[2] * x[1], d[2] * x[0] - d[0] * x[2],
				d[0] * x[1] - d[1] * x[0]};
		const double l = std::sqrt(v1[0] * v1[0] + v1[1] * v1[1] +
				v1[2] * v1[2]);
		for(double &c : v1)
			c /= l;
		const double v2[3] = {d[1] * v1[2] - d[2] * v1[1],
				d[2] * v1[0] - d[0] * v1[2], d[0] * v1[1] - d[1] * v1[0]};
		for(int k = 0; k < 3; k++)
			out[k] = d[k] * std::cos(a) + (v1[k] * std::cos(phi) +
					v2[k] * std::sin(phi)) * std::sin(a);
	}

	json::Value Module::point(const double p[3])
	{
		json::Value v = json::array();
		for(int k = 0; k < 3; k++)
			v.append(p[k]);
		return v;
	}

	// A packet to every peer in a scene (shots and projectiles drawn)
	void Module::send_scene(const ss_ &scene, const char *name, const ss_ &data)
	{
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &p : m_peers)
				if(p.second.scene == scene)
					inetwork->send(p.first, name, data);
		});
	}

	// The held ranged item of a placed peer able to use it: its sheet
	// (null: refused, why)
	const json::Value* Module::ranged_held(size_t peer, ss_ &item, ss_ &why)
	{
		Peer &p = m_peers[peer];
		const json::Value *sheet = nullptr;
		item = hands_of(p.player, &sheet);
		if(!m_session.running)
			why = "the server is Stopped";
		else if(p.editing)
			why = "in edit mode";
		else if(!sheet || jstr(*sheet, "use") != "ranged")
			why = item.empty() ? "nothing in hand" : item+" is not a ranged item";
		else if(!has_item(p.name, item))
			why = "no "+item+" in their inventory";
		else
			return sheet;
		return nullptr;
	}

	// [KIT_SESSIONS_1] each in the sender's session
	void Module::on_draw(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		auto pi = m_peers.find(packet.sender);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		if(waiting_refused(pi->second, "draw"))
			return;
		ToolUse &tu = m_tool_use[packet.sender];
		tu.drawing = true;
		tu.draw_us = now_us();
	}

	void Module::on_shoot_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		if(waiting_refused(pi->second, "shoot"))
			return;
		const ss_ who = pi->second.name, scene = pi->second.scene;
		const uint64_t me = pi->second.player;
		auto refuse = [&](const ss_ &why){
			auto p = m_peers.find(peer);
			if(p != m_peers.end() && log_refusal(p->second, why))
				log_i(MODULE, "A shot by %s refused: %s", cs(who), cs(why));
		};
		ss_ item, why;
		const json::Value *sp = ranged_held(peer, item, why);
		if(!sp)
			return refuse(why);
		const json::Value sheet = sp->deepcopy();
		const json::Value j = json::load_string(packet.data.substr(0, 256).
				c_str());
		const json::Value &dv = j.get("dir");
		double dir[3], l = 0;
		for(unsigned k = 0; k < 3; k++){
			dir[k] = dv.is_array() && dv.at(k).is_number() ?
					dv.at(k).as_number() : NAN;
			l += dir[k] * dir[k];
		}
		l = std::sqrt(l);
		if(!std::isfinite(l) || l < 1e-6)
			return refuse("no aim");
		for(double &c : dir)
			c /= l;
		auto mi = m_entities.find(me);
		if(mi == m_entities.end() || !mi->second.has_pos)
			return refuse("not placed");
		ToolUse &tu = m_tool_use[peer];
		if(!tu.reloading.empty())
			return refuse("reloading");
		if(!cooled(peer, sheet, why))
			return refuse(why);
		// A charge: the share of its time drawn (a tenth at least) scales
		// the damage and a projectile's speed
		const double charge = sheet.get("charge").as_number();
		double f = 1;
		if(charge > 0)
			f = std::max(0.1, tu.drawing ? std::min(1.0,
					(now_us() - tu.draw_us) / (charge * 1e6)) : 0.0);
		tu.drawing = false;
		// The round: the held instance's magazine's, or an ammo item; the
		// wear
		json::Value shot = json::object();
		shot.set("rounds", (int64_t)1);
		shot.set("magazine", json::jint(sheet, "magazine", 0));
		shot.set("ammo", jstr(sheet, "ammo"));
		if(!tool_run(me, item, json::jint(sheet, "wear_shot", 1),
				json::jint(sheet, "uses", 0), "", shot, &why)){
			tell(peer, why);
			return refuse(why);
		}
		mi = m_entities.find(me);
		auto p2 = m_peers.find(peer);
		if(mi == m_entities.end() || p2 == m_peers.end())
			return;
		const main_context::SceneReference sref = scene_of(mi->second);
		// The eye: the body's bottom and 1.55 (Peer::pos its bottom and
		// 0.5)
		const double eye[3] = {p2->second.pos[0], p2->second.pos[1] + 1.05,
				p2->second.pos[2]};
		const bool projectile = jstr(sheet, "shot") == "projectile";
		const int64_t pellets = json::jint(sheet, "pellets", 1);
		const double spread = sheet.get("spread").as_number() * 3.14159265358979323846 / 180;
		const double damage = sheet.get("damage").as_number() * f;
		const double range = sheet.get("range").as_number();
		log_i(MODULE, "%s shoots %s: %s, %s pellet%s, charge %g, damage %g",
				cs(who), cs(item), projectile ? "a projectile" : "hitscan",
				cs(itos(pellets)), pellets > 1 ? "s" : "", f, damage);
		// [KIT_SOUNDS] its shot sound for the others (their client played it)
		play_item_sound(peer, item, "shot", true);
		json::Value ends = json::array();
		for(int64_t i = 0; i < pellets; i++){
			double d[3];
			spread_dir(dir, spread, d);
			if(projectile){
				if(!launch(peer, who, item, sheet, eye, d,
						sheet.get("speed").as_number() * f, damage, me, scene))
					break;
				continue;
			}
			const double wall = ray_wall(sref, eye, d, range);
			double t = 0;
			bool head = false;
			const uint64_t id = ray_target(scene, eye, d, wall, me, t, head);
			const double et = id ? t : wall;
			const double e[3] = {eye[0] + d[0] * et, eye[1] + d[1] * et,
					eye[2] + d[2] * et};
			json::Value end = point(e);
			end.append(id ? 2 : wall < range ? 1 : 0);
			ends.append(end);
			if(!id){
				log_i(MODULE, "%s's shot with %s misses: %s at %.2f m",
						cs(who), cs(item), wall < range ? "a wall" :
						"out of range", et);
				continue;
			}
			strike(peer, id, item, sheet, damage * (1 - sheet.get("falloff").
					as_number() * std::min(1.0, t / range)), head, d[0], d[2]);
			if(!m_peers.count(peer))
				return;
		}
		if(projectile)
			return;
		// Drawn by every client in the scene: a tracer, a splat
		json::Value sj = json::object();
		sj.set("by", (int64_t)me);
		sj.set("item", item);
		sj.set("color", jstr(sheet, "color"));
		sj.set("from", point(eye));
		sj.set("ends", ends);
		send_scene(scene, "kit:shot", sj.stringify());
	}

	// A projectile from `from` along d (a unit vector) at speed v, the sheet's
	// gravity, lifetime, colour and ([KIT_SHIP]) size; drawn by every client in
	// the scene. False: too many in flight
	bool Module::launch(size_t peer, const ss_ &who, const ss_ &item, const json::Value &sheet,
			const double from[3], const double d[3], double v, double damage,
			uint64_t me, const ss_ &scene)
	{
		// A round's projectiles at once: a ceiling on the ticks' work
		if(m_projectiles.size() >= MAX_PROJECTILES){
			log_i(MODULE, "%s's projectile not made: %s in flight",
					cs(who), cs(itos(MAX_PROJECTILES)));
			return false;
		}
		Projectile pr;
		pr.id = m_next_shot++;
		pr.peer = peer;
		pr.item = item;
		pr.sheet = sheet;
		for(int k = 0; k < 3; k++)
			pr.pos[k] = from[k], pr.vel[k] = d[k] * v;
		pr.damage = damage;
		pr.at_us = now_us();
		pr.until_us = pr.at_us + (int64_t)(sheet.get("lifetime").
				as_number() * 1e6);
		json::Value pj = json::object();
		pj.set("id", (int64_t)pr.id);
		pj.set("from", point(pr.pos));
		pj.set("vel", point(pr.vel));
		pj.set("gravity", sheet.get("gravity"));
		pj.set("life", sheet.get("lifetime"));
		pj.set("color", jstr(sheet, "color"));
		if(sheet.get("size").is_number())
			pj.set("size", sheet.get("size"));
		pj.set("by", (int64_t)me);
		m_projectiles.push_back(pr);
		send_scene(scene, "kit:projectile", pj.stringify());
		return true;
	}

	// [KIT_GUIDE_STATIONS] A gun's muzzle (kit/turret's: a metre out of its
	// front) and its facing, a unit vector, in the world
	void Module::muzzle_of(const Entity &e, double from[3], double d[3])
	{
		double w[3];
		Turn q;
		world_of(e, w, &q);
		d[0] = 0, d[1] = 0, d[2] = 1;
		q.apply(d);
		for(int k = 0; k < 3; k++)
			from[k] = w[k] + d[k];
	}

	// [KIT_SHIP] A turret's shot (kit/turret's s.shots went up): its holder's, a
	// cannonball from its front along its facing. [KIT_GUIDE_STATIONS] The
	// holder a bot (peer 0) or a peer
	void Module::drive_shot(size_t peer, uint64_t bot, const Entity &e,
			const json::Value &params)
	{
		auto pi = m_peers.find(peer);
		auto mi = bot ? m_entities.find(bot) : pi == m_peers.end() ?
				m_entities.end() : m_entities.find(pi->second.player);
		if(mi == m_entities.end() || !m_session.running)
			return;
		double from[3], d[3];
		muzzle_of(e, from, d);
		json::Value sheet = json::object();
		sheet.set("gravity", num(params, "shot_gravity", 9.8, 0, 100));
		sheet.set("lifetime", SHOT_LIFE);
		sheet.set("color", "#202020");
		sheet.set("size", 0.3);
		sheet.set("knockback", 0.0);
		sheet.set("crit", 1.0);
		const double v = num(params, "shot_speed", 40, 1, 200);
		const double damage = num(params, "shot_damage", 10, 0, 1000);
		const ss_ who = bot ? bot_name(mi->second) : pi->second.name;
		ss_ scene;
		if(bot)
			scene_of(mi->second, &scene);
		else
			scene = pi->second.scene;
		// ([KIT_AIRSHIPS_BOTS_2] from where: a check sees a ship move)
		log_i(MODULE, "%s fires entity %s's %s from (%.1f, %.1f, %.1f)", cs(who),
				cs(itos(e.id)), cs(movement_on(e) ? movement_on(e)->type : ss_()),
				from[0], from[1], from[2]);
		// [KIT_AIRSHIPS] not into its own ship: the free object it is under
		uint64_t ship = 0;
		for(auto si = m_entities.find(e.parent); si != m_entities.end() && !ship;
				si = m_entities.find(si->second.parent))
			if(m_free_objects.count(si->first))
				ship = si->first;
		if(launch(bot ? 0 : peer, who, "kit/turret", sheet, from, d, v, damage,
				mi->first, scene)){
			m_projectiles.back().ship = ship;
			m_projectiles.back().bot = bot;
		}
	}

	// ([KIT_ENT_PERF] and an entity's, c:fire's: the hit's unit its id)
	void Module::strike_as(const ss_ &name, const ss_ &by, uint64_t id, const ss_ &item,
			const json::Value &sheet, double amount, const double from[3], uint64_t unit)
	{
		if(!m_entities.count(id))
			return;
		json::Value hit = json::object();
		hit.set("amount", amount);
		hit.set("type", jstr(sheet, "damage_type", "normal"));
		hit.set("item", item);
		hit.set("crit", false);
		hit.set("from", point(from));
		if(unit)
			hit.set("unit", (int64_t)unit);
		log_i(MODULE, "%s hits entity %s with %s: %g %s", cs(name),
				cs(itos(id)), cs(item), amount, cs(jstr(hit, "type")));
		m_striking = item;
		apply_hit(id, hit, by);
		m_striking.clear();
	}

	void Module::fire_fx(const Entity &e, const ss_ &type, const ss_ &by, const json::Value &f)
	{
		const ss_ item = f.at(0u).is_string() ? f.at(0u).as_string() : ss_();
		auto ti = m_item_types.find(item);
		const json::Value &at = f.at(1u), &dir = f.at(2u), &off = f.at(3u);
		double from[3];
		world_of(e, from);
		for(unsigned k = 0; k < 3; k++)
			from[k] += pos_ok(off) ? off.at(k).as_number() : k == 1 ? 0.5 : 0;
		double d[3] = {0, 0, 0}, len = 0;
		for(unsigned k = 0; k < 3; k++){
			d[k] = pos_ok(at) ? at.at(k).as_number() - from[k] : pos_ok(dir) ?
					dir.at(k).as_number() : 0;
			len += d[k] * d[k];
		}
		len = std::sqrt(len);
		const char *why = !m_session.running ? "the server is Stopped" :
				!e.has_pos ? "its entity is not placed" :
				ti == m_item_types.end() ? "no such item" :
				jstr(ti->second, "use") != "ranged" || jstr(ti->second, "shot") != "projectile" ?
				"not a ranged item of shot \"projectile\"" :
				!(len > 1e-6) ? "no direction" : nullptr;
		const int64_t now = now_us();
		auto fi = m_fire_at.find(e.id);
		if(!why && fi != m_fire_at.end() && now < fi->second)
			return; // (its cooldown: quietly, as a held trigger)
		if(why){
			log_w(MODULE, "Entity %s's %s: fire %s refused: %s", cs(itos(e.id)), cs(type),
					cs(item), why);
			return;
		}
		const json::Value &sheet = ti->second;
		m_fire_at[e.id] = now + (int64_t)(sheet.get("cooldown").as_number() * 1e6);
		for(double &c : d)
			c /= len;
		ss_ scene;
		scene_of(e, &scene);
		const ss_ who = "Entity "+itos(e.id);
		const double spread = sheet.get("spread").as_number() * 3.14159265358979323846 / 180;
		for(int64_t i = 0; i < json::jint(sheet, "pellets", 1); i++){
			double pd[3];
			spread_dir(d, spread, pd);
			if(!launch(0, who, item, sheet, from, pd, sheet.get("speed").as_number(),
					sheet.get("damage").as_number(), e.id, scene))
				break;
			m_projectiles.back().unit = e.id;
			m_projectiles.back().by = by;
		}
	}

	// Each tick, Running: the projectiles step on the game's clock (a
	// twentieth of a second at most each step), each hitting what the
	// step's path meets first -- an entity with health (strike), a solid
	// voxel -- or gone at its lifetime; their shooter gone, they go
	void Module::projectiles_tick()
	{
		const int64_t now = now_us();
		for(size_t i = 0; i < m_projectiles.size(); ){
			Projectile pr = m_projectiles[i];
			auto pi = m_peers.find(pr.peer);
			// ([KIT_GUIDE_STATIONS] a bot's: the bot, its scene and name;
			// [KIT_ENT_PERF] an entity's (c:fire) so)
			const uint64_t owner = pr.unit ? pr.unit : pr.bot;
			auto mi = owner ? m_entities.find(owner) : pi == m_peers.end() ?
					m_entities.end() : m_entities.find(pi->second.player);
			bool ended = mi == m_entities.end() || (pr.bot && !is_bot(mi->second)),
					hit = false;
			ss_ scene;
			if(!ended && owner)
				scene_of(mi->second, &scene);
			else if(!ended)
				scene = pi->second.scene;
			// [KIT_PAUSE_ALONE] held where it is, its lifetime on by the pause
			if(!ended && paused(scene)){
				m_projectiles[i].until_us += now - pr.at_us;
				m_projectiles[i++].at_us = now;
				continue;
			}
			const ss_ name = ended ? ss_() : pr.unit ? "Entity "+itos(pr.unit) :
					pr.bot ? bot_name(mi->second) : pi->second.name;
			const main_context::SceneReference sref = ended ?
					main_context::SceneReference() : scene_of(mi->second);
			const uint64_t me = ended ? 0 : mi->first;
			const ss_ by = pr.unit ? pr.by : (pr.bot ? "bot:" : "player:")+itos(me);
			double left = (std::min(now, pr.until_us) - pr.at_us) / 1e6;
			while(!ended && left > 1e-6){
				const double dt = std::min(0.05, left);
				left -= dt;
				const double g = pr.sheet.get("gravity").as_number();
				const double np[3] = {pr.pos[0] + pr.vel[0] * dt,
						pr.pos[1] + pr.vel[1] * dt - 0.5 * g * dt * dt,
						pr.pos[2] + pr.vel[2] * dt};
				pr.vel[1] -= g * dt;
				double d[3] = {np[0] - pr.pos[0], np[1] - pr.pos[1],
						np[2] - pr.pos[2]};
				const double len = std::sqrt(d[0] * d[0] + d[1] * d[1] +
						d[2] * d[2]);
				if(len < 1e-9)
					continue;
				for(double &c : d)
					c /= len;
				const double wall = ray_wall(sref, pr.pos, d, len);
				double t = 0;
				bool head = false;
				uint64_t id = ray_target(scene, pr.pos, d, wall, me, t,
						head, pr.ship);
				// [KIT_AIRSHIPS] a ship's voxel before them
				double st = 0;
				int sc = -1;
				const uint64_t ship = ray_ship(sref, pr.pos, d, id ? t : std::min(wall, len),
						pr.ship, st, sc);
				if(ship)
					id = 0, t = st;
				const double go = id || ship ? t : wall;
				for(int k = 0; k < 3; k++)
					pr.pos[k] += d[k] * go;
				if(ship){
					const int S = OWN_SIDE;
					const OwnGrid &g = m_own[ship];
					log_i(MODULE, "%s's projectile %s hits entity %s's cell (%i,%i,%i)",
							cs(name), cs(itos(pr.id)), cs(itos(ship)),
							sc % S + g.a[0], sc / S % S + g.a[1], sc / (S * S) + g.a[2]);
					ship_damage(ship, {std::make_pair(sc, pr.damage)}, by,
							name+"'s shot");
					ended = hit = true;
				} else if(id){
					log_i(MODULE, "%s's projectile %s hits entity %s",
							cs(name), cs(itos(pr.id)), cs(itos(id)));
					if(pr.unit)
						strike_as(name, by, id, pr.item, pr.sheet, pr.damage, pr.pos, pr.unit);
					else if(pr.bot)
						bot_strike(pr.bot, id, pr.item, pr.sheet, pr.damage, pr.pos);
					else
						strike(pr.peer, id, pr.item, pr.sheet, pr.damage, head,
								d[0], d[2]);
					ended = hit = true;
				} else if(wall < len){
					log_i(MODULE, "%s's projectile %s lands at (%.2f, %.2f, "
							"%.2f)", cs(name), cs(itos(pr.id)),
							pr.pos[0], pr.pos[1], pr.pos[2]);
					ended = true;
				}
			}
			pr.at_us = std::min(now, pr.until_us);
			if(!ended && now >= pr.until_us){
				log_i(MODULE, "Projectile %s gone at its lifetime",
						cs(itos(pr.id)));
				ended = true;
			}
			if(!ended){
				m_projectiles[i++] = pr;
				continue;
			}
			json::Value ej = json::object();
			ej.set("id", (int64_t)pr.id);
			ej.set("at", point(pr.pos));
			ej.set("hit", hit);
			ej.set("color", jstr(pr.sheet, "color"));
			if(!scene.empty())
				send_scene(scene, "kit:projectile_end", ej.stringify());
			m_projectiles.erase(m_projectiles.begin() + i);
		}
	}

	// "kit:reload": the held ranged item's magazine filled after its
	// reload time (one round each time, one at a time), from its ammo
	// items if it takes any (kit/equipment's on_reload)
	void Module::on_reload(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		const size_t peer = packet.sender;
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		if(waiting_refused(pi->second, "reload"))
			return;
		Peer &p = pi->second;
		ss_ item, why;
		const json::Value *sheet = ranged_held(peer, item, why);
		if(sheet && json::jint(*sheet, "magazine", 0) <= 0)
			why = item+" has no magazine";
		ToolUse &tu = m_tool_use[peer];
		if(sheet && !tu.reloading.empty())
			why = "reloading already";
		if(!why.empty()){
			if(log_refusal(p, why))
				log_i(MODULE, "A reload by %s refused: %s", cs(p.name), cs(why));
			return;
		}
		const double time = sheet->get("reload").as_number();
		tu.reloading = item;
		tu.reload_us = now_us() + (int64_t)(time * 1e6);
		log_i(MODULE, "%s reloads %s: %g s", cs(p.name), cs(item), time);
		// [KIT_SOUNDS] its reload sound, theirs too (their client plays
		// none of its own: a refused reload makes no sound)
		play_item_sound(peer, item, "reload", false);
		json::Value rj = json::object();
		rj.set("item", item);
		rj.set("time", time);
		network::send(m_server, peer, "kit:reloading", rj.stringify());
	}

	// Each tick, Running: the reloads due (the hands still holding the
	// item): on_reload; one at a time, again while it says there is more
	void Module::reloads_tick()
	{
		const int64_t now = now_us();
		sv_<size_t> due;
		for(auto &p : m_peers){
			auto ti = m_tool_use.find(p.first);
			if(ti != m_tool_use.end() && !ti->second.reloading.empty() &&
					now >= ti->second.reload_us)
				due.push_back(p.first);
		}
		for(size_t peer : due){
			ToolUse &tu = m_tool_use[peer];
			const ss_ item = tu.reloading;
			tu.reloading.clear();
			Peer &p = m_peers[peer];
			const json::Value *sheet = nullptr;
			size_t comp = 0;
			if(hands_of(p.player, &sheet) != item || !sheet ||
					!equipment_of(p.player, &comp)){
				log_i(MODULE, "%s's reload of %s stops: not in hand",
						cs(p.name), cs(item));
				continue;
			}
			const bool one = jstr(*sheet, "reload_mode") == "one";
			const double time = sheet->get("reload").as_number();
			Run r;
			r.entity = p.player;
			r.comp = comp;
			r.handler = "on_reload";
			r.by = "player:"+itos(p.player);
			r.args.append(item);
			r.args.append(json::jint(*sheet, "magazine", 0));
			r.args.append(jstr(*sheet, "ammo"));
			r.args.append(one);
			run(r);
			const bool more = m_ret.is_array() && m_ret.at(0u).is_true();
			if(!m_tool_use.count(peer))
				continue;
			if(one && more){
				m_tool_use[peer].reloading = item;
				m_tool_use[peer].reload_us = now + (int64_t)(time * 1e6);
			}
		}
	}

	// A bare hand's speed for a material group (1 / the seconds a voxel
	// takes), also an item's for a group its sheet's dig leaves out; a
	// group not named here 1
	double Module::hand_speed(const ss_ &group)
	{
		static const std::map<ss_, double> speeds = {{"stone", 0.25},
				{"dirt", 1}, {"sand", 1.5}, {"wood", 0.5}, {"leaves", 4},
				{"plant", 50}};
		auto it = speeds.find(group);
		return it == speeds.end() ? 1 : it->second;
	}

	bool Module::dig_ready_u(size_t peer, int x, int y, int z, const ss_ &voxel,
			double *wait)
	{
		auto pi = m_peers.find(peer);
		const world::Material *m = material_named(voxel);
		if(!m_hosted || pi == m_peers.end() || !m || m->group.empty() ||
				pi->second.editing || !m_session.running ||
				!dig_by_tools(pi->second.scene))
			return true;
		const json::Value *sheet = nullptr;
		const ss_ item = hands_of(pi->second.player, &sheet);
		double speed = hand_speed(m->group);
		bool hand = true;
		if(sheet && has_item(pi->second.name, item)){
			const json::Value &s = sheet->get("dig").get(m->group.c_str());
			if(s.is_number())
				speed = s.as_number(), hand = false;
		}
		// [KIT_CTF] kit/game_rules' hand_level: a dig at a hand's speed
		// of a material above it refused
		if(hand && m->level > json::jint(game_rules(pi->second.scene),
				"hand_level", 15)){
			const ss_ why = "A hand does not dig "+voxel;
			if(log_refusal(pi->second, why)){
				log_i(MODULE, "A dig by %s refused: %s (level %i)",
						cs(pi->second.name), cs(why), m->level);
				network::send(m_server, peer, "kit:warning", why);
			}
			if(wait)
				*wait = 0;
			return false;
		}
		const int64_t need = (int64_t)(1e6 / speed), now = now_us();
		ToolUse &tu = m_tool_use[peer];
		const bool same = tu.digging && tu.dig[0] == x && tu.dig[1] == y &&
				tu.dig[2] == z;
		if(need <= 50000 || (same && now - tu.dig_us >= need)){
			tu.digging = false;
			return true;
		}
		if(!same){
			tu.digging = true;
			tu.dig[0] = x, tu.dig[1] = y, tu.dig[2] = z;
			tu.dig_us = now;
		}
		const double left = (need - (now - tu.dig_us)) / 1e6;
		if(wait)
			*wait = left;
		json::Value j = json::object(), c = json::array();
		c.append((int64_t)x);
		c.append((int64_t)y);
		c.append((int64_t)z);
		j.set("cell", c);
		// [KIT_TOOLS_1] the client waits on the wall clock: the game's
		// seconds at its rate (--sim-rate; 0, as fast as it goes: as they are)
		const double rate = interface::os::game_rate();
		j.set("wait", rate > 0 ? left / rate : left);
		j.set("time", need / 1e6);
		// [KIT_DIG_LOOK] the whole dig on the wall clock (the crack's, the
		// swing's)
		j.set("span", rate > 0 ? need / 1e6 / rate : need / 1e6);
		network::send(m_server, peer, "kit:digging", j.stringify());
		if(!same)
			log_i(MODULE, "%s digs %s (%s, level %i) with %s: %g s",
					cs(pi->second.name), cs(voxel), cs(m->group), m->level,
					item.empty() ? "a hand" : cs(item), need / 1e6);
		return false;
	}

	void Module::dug(size_t peer, int x, int y, int z, const ss_ &voxel)
	{
		SessionScope sc(*this, session_of_peer(peer));
		auto pi = m_peers.find(peer);
		const world::Material *m = material_named(voxel);
		voxel_sound(peer, x, y, z, m ? m->sound_dig : ss_(), voxel+"'s dig");
		voxel_event(peer, "dig", x, y, z, voxel);
		// [KIT_INVENTORY_PLAY] a voxel with no group (the app's own) drops
		// itself at any level
		if(!m_hosted || pi == m_peers.end() || voxel.empty() ||
				voxel == "air" || pi->second.editing || !m_session.running ||
				!pi->second.player || !dig_by_tools(pi->second.scene))
			return;
		const int mlevel = m && !m->group.empty() ? m->level : 0;
		const json::Value *sheet = nullptr;
		ss_ item = hands_of(pi->second.player, &sheet);
		if(!sheet || !has_item(pi->second.name, item))
			item.clear(), sheet = nullptr;
		const int64_t level = sheet ? json::jint(*sheet, "level", 0) : 0;
		// [KIT_CTF] its material's drop (none: itself)
		const ss_ what = m && !m->drop.empty() ? m->drop :
				world::material_of(voxel);
		const ss_ drop = level >= mlevel && item_ok(what) ? what : "";
		log_i(MODULE, "%s dug %s (level %i) with %s (level %s): %s",
				cs(pi->second.name), cs(voxel), mlevel, item.empty() ?
				"a hand" : cs(item), cs(itos(level)), drop.empty() ?
				"no drop" : cs("drops "+drop));
		tool_run(pi->second.player, item, sheet ? json::jint(*sheet,
				"wear_dig", 1) : 0, sheet ? json::jint(*sheet, "uses", 0) : 0,
				drop);
		json::Value c = json::array();
		c.append((int64_t)x);
		c.append((int64_t)y);
		c.append((int64_t)z);
		if(!item.empty())
			item_hooks(peer, item, "dig", c);
	}

	// [KIT_SOUNDS] A voxel type's dig or place sound at the cell's middle,
	// edit mode too
	void Module::voxel_sound(size_t peer, int x, int y, int z, const ss_ &name,
			const ss_ &why)
	{
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end())
			return;
		const double c[3] = {x + 0.5, y + 0.5, z + 0.5};
		play_sound(name, &pi->second.scene, c, why);
	}

	bool Module::place_ready(size_t peer, const ss_ &voxel, ss_ *why)
	{
		SessionScope sc(*this, session_of_peer(peer));
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || pi->second.editing ||
				!m_session.running || !inventory_mode(pi->second.scene))
			return true;
		const ss_ held = pi->second.player ? hands_of(pi->second.player) : "";
		if(!held.empty() && held == world::material_of(voxel) &&
				has_item(pi->second.name, held))
			return true;
		if(why)
			*why = held.empty() ? "Nothing in hand to place" :
					"Not in hand: "+world::material_of(voxel);
		return false;
	}

	void Module::placed(size_t peer, int x, int y, int z, const ss_ &voxel)
	{
		SessionScope sc(*this, session_of_peer(peer));
		const world::Material *mt = material_named(voxel);
		voxel_sound(peer, x, y, z, mt ? mt->sound_place : ss_(),
				voxel+"'s place");
		voxel_event(peer, "place", x, y, z, voxel);
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || pi->second.editing ||
				!m_session.running || !inventory_mode(pi->second.scene) ||
				!pi->second.player)
			return;
		const uint64_t pid = pi->second.player;
		const ss_ item = world::material_of(voxel);
		const Instance *eq = equipment_of(pid);
		const int64_t slot = eq ? json::jint(eq->state, "slot", 0) : 0;
		json::Value sl = slots_of(pid);
		const json::Value s = sl.at((unsigned)std::max<int64_t>(0, slot - 1));
		if(own_slots() && slot > 0 && slot_item(s) == item){
			json::Value one = json::object();
			if(slot_n(s) > 1){
				one.set("item", item);
				one.set("n", slot_n(s) - 1);
				json::Value inst = s.get("inst");
				if(inst.is_array() && inst.size() > 1){
					inst.del_at(0);
					one.set("inst", inst);
				}
			}
			sl.set_at((unsigned)slot - 1, one);
			set_slots(pid, sl);
		} else {
			// simplified: under a replacing provider (counts only, no held
			// slot) a place takes nothing; its own on_item may
			return;
		}
		log_i(MODULE, "%s placed %s at (%i,%i,%i): one taken from slot %s",
				cs(pi->second.name), cs(voxel), x, y, z, cs(itos(slot)));
	}

	// ---- [KIT_INVENTORY_PLAY] Inventory play: kit/game_rules' building
	// and inventory rules (its declared defaults without one on the root),
	// the slots of Kit's kit/inventory (its Lua's format: {item, n, inst},
	// {} an empty one; `items` the counts), the hands by slot, pickups,
	// chests, starting kits and the inventory at a death and at a round's
	// ends. Under a replacing provider or the app's own items: counts only,
	// none of the slot parts

	// [KIT_SCENE_TREE] scene's: its nearest kit/game_rules (the scene's own,
	// a scene's it is under, the root's last), whole; "" the root's.
	// simplified: the inventory's size and screen (slots, hotbar, stack,
	// full, drop_items, screen) are the root's whatever the scene: game-wide,
	// per group or track the chunk after [KIT_SCENE_TREE]'s to weigh
	json::Value Module::game_rules(const ss_ &scene)
	{
		static const char *GAME_WIDE[] = {"slots", "hotbar", "stack", "full",
				"drop_items", "screen"};
		json::Value r = json::object();
		auto ti = m_types.find("kit/game_rules");
		if(ti != m_types.end() && ti->second.decl.get("params").is_object())
			for(json::Iterator it(ti->second.decl.get("params")); it; ++it)
				r.set(it.key(), (*it).get("default"));
		const json::Value def = r.deepcopy();
		const Instance *root = root_instance("kit/game_rules"),
				*gr = scene.empty() ? root : scene_instance("kit/game_rules", scene);
		if(gr && gr->params.is_object())
			for(json::Iterator it(gr->params); it; ++it)
				r.set(it.key(), *it);
		if(gr != root)
			for(const char *k : GAME_WIDE){
				const json::Value &v = root ? root->params.get(k) : json::Value();
				r.set(k, v.is_undefined() ? def.get(k) : v);
			}
		return r;
	}

	// [KIT_HUD_STYLE] kit/game_rules' parameters of Kit's own HUD: the
	// root's, a scene's own kit/game_rules over them for that scene
	// ([KIT_SCENE_TREE] each scene's it is under before it, the outermost
	// first: each parameter the nearest copy's that sets it)
	json::Value Module::hud_rules(const ss_ &scene)
	{
		const json::Value r = game_rules();
		json::Value h = json::object();
		const auto is_hud = [](const ss_ &k) -> bool {
			for(const char *pre : {"health_", "hotbar_", "feed_", "hint_",
					"item_line_"})
				if(k.compare(0, strlen(pre), pre) == 0)
					return true;
			return false;
		};
		for(json::Iterator it(r); it; ++it)
			if(is_hud(it.key()))
				h.set(it.key(), *it);
		const sv_<uint64_t> chain = scene_chain(scene);
		for(size_t c = chain.size() - 1; c-- > 0;){
			for(uint64_t id : scene_loose(chain[c])){
				auto p = m_entities.find(id);
				if(p == m_entities.end())
					continue;
				for(const Instance &i : p->second.comps)
					if(i.type == "kit/game_rules" && i.params.is_object())
						for(json::Iterator it(i.params); it; ++it)
							if(is_hud(it.key()))
								h.set(it.key(), *it);
			}
		}
		return h;
	}

	// kit/inventory's params: the rules it stores by (game-wide: see
	// game_rules())
	json::Value Module::inv_params()
	{
		const json::Value r = game_rules();
		json::Value p = json::object(), st = json::object();
		for(const char *k : {"slots", "stack", "full"})
			p.set(k, r.get(k));
		for(auto &it : m_item_types)
			if(it.second.get("stack").is_number())
				st.set(it.first, it.second.get("stack"));
		p.set("stacks", st);
		return p;
	}

	// An item's stack size by the rules (unlimited slots: no limit)
	int64_t Module::stack_of(const json::Value &rules, const ss_ &item)
	{
		if(json::jint(rules, "slots", 0) <= 0)
			return MAX_ITEMS;
		auto it = m_item_types.find(item);
		const int64_t s = it != m_item_types.end() &&
				it->second.get("stack").is_number() ?
				json::jint(it->second, "stack", 1) :
				json::jint(rules, "stack", 99);
		return std::max<int64_t>(1, std::min(MAX_ITEMS, s));
	}

	// A player's slots (a copy; empty without Kit's own inventory)
	json::Value Module::slots_of(uint64_t pid)
	{
		const Instance *own = own_inventory(pid);
		const json::Value &s = own ? own->state.get("slots") :
				json::Value();
		return s.is_array() ? s : json::array();
	}

	// A list of slots made sound (each {item, n, inst} or {}), at most
	// `size` (0: any) of them, the trailing empties dropped; the counts
	json::Value Module::clean_slots(const json::Value &in, size_t size,
			json::Value *items)
	{
		json::Value out = json::array();
		if(items)
			*items = json::object();
		size_t last = 0;
		for(unsigned i = 0; i < in.size() && (!size || i < size) && i < 256;
				i++){
			const json::Value &s = in.at(i);
			const ss_ item = slot_item(s);
			const int64_t n = std::min(MAX_ITEMS, slot_n(s));
			if(item.empty() || !item_ok(item)){
				out.append(json::object());
				continue;
			}
			json::Value o = json::object();
			o.set("item", item);
			o.set("n", n);
			if(s.get("inst").is_array() && s.get("inst").size())
				o.set("inst", s.get("inst"));
			out.append(o);
			last = out.size();
			if(items)
				items->set(item, std::min<int64_t>(MAX_ITEMS,
						json::jint(*items, item.c_str(), 0) + n));
		}
		while(out.size() > last)
			out.del_at(out.size() - 1);
		return out;
	}

	// A player's slots set (Kit's own inventory): the counts with them,
	// their client told, the hands following the held slot
	void Module::set_slots(uint64_t pid, const json::Value &slots)
	{
		Instance *own = own_inventory(pid);
		auto ei = m_entities.find(pid);
		if(!own || ei == m_entities.end())
			return;
		json::Value items;
		own->state.set("slots", clean_slots(slots, 0, &items));
		own->state.set("items", items);
		m_runtime_dirty = true;
		got_items(ei->second, own->type, ei->second.name, items);
	}

	// Where a player is: their peer's scene and place (false: not placed)
	bool Module::player_at(uint64_t pid, ss_ &scene, double p[3])
	{
		const size_t peer = peer_of_player(pid);
		// [KIT_GUIDE_BOTS_2] a bot's place
		auto bi = peer ? m_entities.end() : m_entities.find(pid);
		if(bi != m_entities.end() && bi->second.has_pos && is_bot(bi->second)){
			scene_of(bi->second, &scene);
			world_of(bi->second, p);
			return true;
		}
		if(!peer)
			return false;
		scene = m_peers[peer].scene;
		for(int k = 0; k < 3; k++)
			p[k] = m_peers[peer].pos[k];
		return true;
	}

	// A pickup (kit/pickup) of n of an item made at a world point of a
	// scene, a game change gone at Stop
	void Module::make_pickup(const ss_ &scene, const double p[3], const ss_ &item,
			int64_t n, const json::Value &inst)
	{
		const uint64_t sc = scene_entity(scene);
		if(!sc || !m_types.count("kit/pickup") || n < 1 || !item_ok(item) ||
				made_count() >= MAX_MADE || m_entities.size() >= MAX_ENTITIES){
			log_w(MODULE, "A pickup of %s %s at (%.1f,%.1f,%.1f) not made: %s",
					cs(itos(n)), cs(item), p[0], p[1], p[2], !sc ? "no scene" :
					"the round has made its entities");
			return;
		}
		Entity e;
		e.id = m_next_id++;
		e.parent = sc;
		e.has_pos = true;
		for(int k = 0; k < 3; k++)
			e.pos[k] = std::floor(p[k] + 0.5);
		e.made = 'g';
		Instance in;
		in.type = "kit/pickup";
		fresh(in);
		in.params.set("item", item);
		in.params.set("count", std::min(MAX_ITEMS, n));
		if(inst.is_array())
			in.state.set("inst", inst);
		e.comps.push_back(in);
		m_entities[e.id] = e;
		scene_moved();
		make_node(m_entities[e.id]);
		Run r;
		r.entity = e.id;
		r.handler = "on_start";
		queue_run(r);
		m_runtime_dirty = true;
		log_i(MODULE, "A pickup of %s %s at (%g,%g,%g): entity %s",
				cs(itos(n)), cs(item), e.pos[0], e.pos[1], e.pos[2],
				cs(itos(e.id)));
	}

	// Each slot's stack a pickup where a player is (at most 64)
	void Module::drop_slots(uint64_t pid, const json::Value &slots,
			const double *at)
	{
		ss_ scene;
		double p[3];
		if(!player_at(pid, scene, p))
			return;
		if(at)
			for(int k = 0; k < 3; k++)
				p[k] = at[k];
		for(unsigned i = 0, made = 0; i < slots.size() && made < 64; i++)
			if(!slot_item(slots.at(i)).empty()){
				make_pickup(scene, p, slot_item(slots.at(i)),
						slot_n(slots.at(i)), slots.at(i).get("inst"));
				made++;
			}
	}

	// After an inventory change of Kit's own: what did not fit dropped as
	// a pickup where the player is (got_items: then the hands follow the
	// held slot, check_hands, and send_items sends the slots)
	void Module::slots_changed(const ss_ &who)
	{
		auto pl = m_players.find(who);
		Instance *own = pl == m_players.end() ? nullptr :
				own_inventory(pl->second);
		if(!own || !own_slots())
			return;
		const json::Value of = own->state.get("overflow");
		if(of.is_array() && of.size()){
			own->state.set("overflow", json::array());
			m_runtime_dirty = true;
			drop_slots(pl->second, of);
		}
	}

	// "kit:slots" {slots: [{item, n, wear, loaded}...], held, rules} to a
	// player's clients: their slots (the first instance's wear and rounds)
	// and the rules the hotbar, the screen and the HUD go by
	void Module::send_slots(const ss_ &who)
	{
		auto pl = m_players.find(who);
		json::Value j = json::object(), l = json::array();
		if(pl != m_players.end() && own_slots()){
			const json::Value s = slots_of(pl->second);
			for(unsigned i = 0; i < s.size(); i++){
				json::Value o = json::object();
				if(!slot_item(s.at(i)).empty()){
					o.set("item", slot_item(s.at(i)));
					o.set("n", slot_n(s.at(i)));
					const json::Value &d = s.at(i).get("inst").at(0u);
					for(const char *k : {"wear", "loaded"})
						if(d.get(k).is_number())
							o.set(k, d.get(k));
				}
				l.append(o);
			}
			const Instance *eq = equipment_of(pl->second);
			j.set("held", eq ? json::jint(eq->state, "slot", 0) : 0);
		}
		j.set("slots", l);
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &p : m_peers)
				if(p.second.name == who){
					// [KIT_SCENE_TREE] their scene's (the inventory's size and
					// screen the root's: game_rules())
					const json::Value r = game_rules(p.second.scene);
					json::Value rules = json::object();
					for(const char *k : {"building", "slots", "hotbar", "screen",
							"drop_items", "show_health", "dig", "place"})
						rules.set(k, r.get(k));
					rules.set("own", own_slots());
					rules.set("hud", hud_rules(p.second.scene));
					j.set("rules", rules);
					inetwork->send(p.first, "kit:slots", j.stringify());
				}
		});
	}

	void Module::rules_watch()
	{
		// (a scene's own kit/game_rules too: its HUD's override;
		// [KIT_SCENE_TREE] its rules)
		ss_ r = game_rules().stringify();
		for(auto &p : m_entities)
			if(p.second.kind == "scene")
				r += game_rules(p.second.name).stringify()+
						hud_rules(p.second.name).stringify();
		if(r == m_rules_sent)
			return;
		m_rules_sent = r;
		std::set<ss_> names;
		for(auto &p : m_peers)
			if(!p.second.name.empty())
				names.insert(p.second.name);
		for(const ss_ &n : names)
			send_slots(n);
	}

	// Moves n from one slot to another (the same list or two), by the
	// stack size: onto an empty slot or the same item's as far as it
	// fits; a whole stack onto another item's swaps them. The instances'
	// data goes with the first ones moved
	bool Module::move_slots(json::Value &a, unsigned ai, json::Value &b, unsigned bi,
			int64_t n, const json::Value &rules, bool same)
	{
		while(a.size() <= ai)
			a.append(json::object());
		while(b.size() <= bi)
			b.append(json::object());
		if(same && ai == bi)
			return false;
		json::Value from = a.at(ai), to = b.at(bi);
		const ss_ item = slot_item(from), there = slot_item(to);
		const int64_t have = slot_n(from);
		if(item.empty() || n < 1)
			return false;
		n = std::min(n, have);
		if(!there.empty() && there != item){
			if(n != have)
				return false;
			a.set_at(ai, to);
			b.set_at(bi, from);
			return true;
		}
		const int64_t st = stack_of(rules, item);
		n = std::min(n, st - slot_n(to));
		if(n < 1)
			return false;
		json::Value fi = from.get("inst").is_array() ? from.get("inst") :
				json::array();
		json::Value moved = json::array(), rest = json::array();
		for(unsigned i = 0; i < fi.size(); i++)
			((int64_t)i < n ? moved : rest).append(fi.at(i));
		if(!there.empty()){
			while((int64_t)moved.size() < n && to.get("inst").size())
				moved.append(json::object());
			const json::Value &ti = to.get("inst");
			for(unsigned i = 0; i < ti.size(); i++)
				moved.append(ti.at(i));
		}
		json::Value nt = json::object();
		nt.set("item", item);
		nt.set("n", slot_n(to) + n);
		if(moved.size())
			nt.set("inst", moved);
		json::Value nf = json::object();
		if(have > n){
			nf.set("item", item);
			nf.set("n", have - n);
			if(rest.size())
				nf.set("inst", rest);
		}
		a.set_at(ai, nf);
		b.set_at(bi, nt);
		return true;
	}

	Instance* Module::open_chest(size_t peer, Entity **ep)
	{
		auto oc = m_open_chest.find(peer);
		auto pi = m_peers.find(peer);
		if(oc == m_open_chest.end() || pi == m_peers.end())
			return nullptr;
		auto it = m_entities.find(oc->second);
		ss_ scene;
		double w[3], d2 = 0;
		if(it != m_entities.end() && it->second.has_pos){
			scene_of(it->second, &scene);
			world_of(it->second, w);
			for(int k = 0; k < 3; k++)
				d2 += (w[k] - pi->second.pos[k]) * (w[k] - pi->second.pos[k]);
		}
		if(it == m_entities.end() || scene != pi->second.scene ||
				d2 > m_host.use_range * m_host.use_range * 2.25){
			m_open_chest.erase(oc);
			return nullptr;
		}
		for(Instance &in : it->second.comps)
			if(!m_types[in.type].decl.get("container").is_undefined()){
				if(ep)
					*ep = &it->second;
				return &in;
			}
		m_open_chest.erase(oc);
		return nullptr;
	}

	// "kit:chest" {id, name, size, slots} to the peers with it open ({}
	// for one whose chest is gone)
	void Module::send_chest(size_t peer)
	{
		Entity *e = nullptr;
		Instance *in = open_chest(peer, &e);
		json::Value j = json::object();
		if(in){
			j.set("id", (int64_t)e->id);
			j.set("name", e->name.empty() ? in->type : e->name);
			j.set("size", (int64_t)chest_size(*in));
			json::Value l = json::array();
			const json::Value &s = in->state.get("slots");
			for(unsigned i = 0; i < s.size(); i++){
				json::Value o = json::object();
				if(!slot_item(s.at(i)).empty()){
					o.set("item", slot_item(s.at(i)));
					o.set("n", slot_n(s.at(i)));
				}
				l.append(o);
			}
			j.set("slots", l);
		}
		network::send(m_server, peer, "kit:chest", j.stringify());
	}

	// A container type's use: it opens on the user's screen
	void Module::chest_opened(size_t peer, uint64_t id)
	{
		if(!own_slots() || !game_rules().get("screen").is_true())
			return;
		m_open_chest[peer] = id;
		log_i(MODULE, "%s opens entity %s", cs(m_peers[peer].name),
				cs(itos(id)));
		send_chest(peer);
	}

	void Module::on_inv_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second) ||
				!pi->second.player || packet.data.size() > 512 ||
				!own_inventory(pi->second.player))
			return;
		if(waiting_refused(pi->second, "inventory move"))
			return;
		Peer &p = pi->second;
		const json::Value j = json::load_string(packet.data.c_str());
		const ss_ op = jstr(j, "op");
		const json::Value rules = game_rules();
		auto refuse = [&](const ss_ &why){
			if(log_refusal(p, "inv "+why))
				log_i(MODULE, "%s's inventory %s refused: %s", cs(p.name),
						cs(op.substr(0, 16)), cs(why));
		};
		if(op == "close"){
			m_open_chest.erase(peer);
			return;
		}
		if(!own_slots())
			return refuse("not Kit's own slots");
		if(!m_session.running)
			return refuse("the server is Stopped");
		const int64_t size = json::jint(rules, "slots", 0);
		auto slot_ok = [&](int64_t s, int64_t max){
			return s >= 1 && s <= (max > 0 ? max : 256);
		};
		if(op == "drop"){
			const int64_t s = json::jint(j, "slot", 0);
			if(!rules.get("drop_items").is_true())
				return refuse("dropping items is off");
			json::Value sl = slots_of(p.player);
			if(!slot_ok(s, size) || s > (int64_t)sl.size() ||
					slot_item(sl.at((unsigned)s - 1)).empty())
				return refuse("no such slot");
			const json::Value from = sl.at((unsigned)s - 1);
			const int64_t n = std::max<int64_t>(1, std::min(slot_n(from),
					json::jint(j, "n", 1)));
			json::Value one = json::array();
			one.append(json::object());
			move_slots(sl, (unsigned)s - 1, one, 0, n, json::object(), false);
			const json::Value &d = j.get("dir");
			double dx = d.at(0u).is_number() ? d.at(0u).as_number() : 0,
					dz = d.at(1u).is_number() ? d.at(1u).as_number() : 0;
			const double len = std::sqrt(dx * dx + dz * dz);
			dx = len > 1e-6 ? dx / len : 0;
			dz = len > 1e-6 ? dz / len : 0;
			double at[3] = {p.pos[0] + 2 * dx, p.pos[1], p.pos[2] + 2 * dz};
			log_i(MODULE, "%s drops %s %s", cs(p.name), cs(itos(n)),
					cs(slot_item(one.at(0u))));
			const uint64_t pid = p.player;
			set_slots(pid, sl);
			drop_slots(pid, one, at);
			return;
		}
		if(op != "move")
			return refuse("no such op");
		if(!rules.get("screen").is_true())
			return refuse("the inventory screen is off");
		const json::Value &f = j.get("from"), &t = j.get("to");
		const ss_ fw = jstr_at(f, 0), tw = jstr_at(t, 0);
		const int64_t fs = f.at(1u).is_number() ? (int64_t)f.at(1u).
				as_number() : 0, ts = t.at(1u).is_number() ? (int64_t)t.at(1u).
				as_number() : 0;
		const int64_t n = json::jint(j, "n", 0);
		Instance *chest = (fw == "c" || tw == "c") ? open_chest(peer) :
				nullptr;
		if((fw == "c" || tw == "c") && !chest)
			return refuse("no chest open");
		const int64_t cs_ = chest ? (int64_t)chest_size(*chest) : 0;
		if((fw != "p" && fw != "c") || (tw != "p" && tw != "c") ||
				!slot_ok(fs, fw == "p" ? size : cs_) ||
				!slot_ok(ts, tw == "p" ? size : cs_))
			return refuse("no such slot");
		json::Value mine = slots_of(p.player);
		json::Value theirs = chest && chest->state.get("slots").is_array() ?
				chest->state.get("slots") : json::array();
		json::Value &a = fw == "p" ? mine : theirs;
		json::Value &b = tw == "p" ? mine : theirs;
		// The chest's stacks by the same rules (its slots limited)
		json::Value cr = rules;
		if(!json::jint(cr, "slots", 0))
			cr.set("slots", (int64_t)cs_);
		if(!move_slots(a, (unsigned)fs - 1, b, (unsigned)ts - 1, n,
				fw == "c" || tw == "c" ? cr : rules, fw == tw))
			return refuse("nothing moves");
		log_i(MODULE, "%s moves %s from %s:%s to %s:%s", cs(p.name),
				cs(itos(n)), cs(fw), cs(itos(fs)), cs(tw), cs(itos(ts)));
		const uint64_t pid = p.player;
		if(fw == "c" || tw == "c"){
			chest->state.set("slots", clean_slots(theirs, (size_t)cs_));
			m_runtime_dirty = true;
			for(auto &oc : m_open_chest)
				if(open_chest(oc.first) == chest)
					send_chest(oc.first);
		}
		if(fw == "p" || tw == "p")
			set_slots(pid, mine);
	}

	// The hook for the rest: each instance with on_inventory(c, player,
	// when, kept, gone) in the player's scene, on the root or on their
	// entity -- when "death" or "round_end"; kept what the player will
	// have, gone what is dropped or lost -- returns them as it wants them
	// (nil: as they are)
	void Module::inventory_hooks(uint64_t pid, const ss_ &when, json::Value &kept,
			json::Value &gone)
	{
		ss_ scene;
		double p[3];
		const bool placed = player_at(pid, scene, p);
		sv_<std::pair<uint64_t, size_t>> list;
		for(auto &e : m_entities){
			ss_ es;
			const bool here = e.first == pid || (e.second.parent == 1 &&
					!e.second.has_pos) || (placed &&
					scene_of(e.second, &es) && es == scene);
			if(!here)
				continue;
			for(size_t i = 0; i < e.second.comps.size(); i++)
				if(m_types[e.second.comps[i].type].handlers.count(
						"on_inventory"))
					list.push_back(std::make_pair(e.first, i));
		}
		for(auto &x : list){
			if(!m_entities.count(x.first))
				continue;
			Run r;
			r.entity = x.first;
			r.comp = x.second;
			r.handler = "on_inventory";
			r.by = "player:"+itos(pid);
			r.args.append(r.by);
			r.args.append(when);
			r.args.append(kept);
			r.args.append(gone);
			m_ret = json::null();
			run(r);
			if(m_ret.is_array() && m_ret.at(0u).is_array()){
				kept = clean_slots(m_ret.at(0u), 256);
				gone = m_ret.at(1u).is_array() ? clean_slots(m_ret.at(1u),
						256) : json::array();
				log_i(MODULE, "Entity %s's on_inventory (%s) for %s: %s kept, "
						"%s gone", cs(itos(x.first)), cs(when), cs(itos(pid)),
						cs(itos(kept.size())), cs(itos(gone.size())));
			}
		}
	}

	// A player's death (kit/health's respawn), before they are put back:
	// kit/game_rules' on_death -- keep, drop (each stack a pickup where
	// they died) or lose --, through the hook; marked died for the round
	void Module::player_died(uint64_t pid)
	{
		Instance *own = own_inventory(pid);
		if(!own || !own_slots())
			return;
		own->state.set("died", true);
		// [KIT_SCENE_TREE] their scene's rules
		ss_ scene;
		double at[3];
		player_at(pid, scene, at);
		const ss_ rule = jstr(game_rules(scene), "on_death");
		json::Value kept = slots_of(pid), gone = json::array();
		if(rule == "drop" || rule == "lose")
			std::swap(kept, gone);
		inventory_hooks(pid, "death", kept, gone);
		log_i(MODULE, "%s died: on_death %s: %s stacks kept, %s %s",
				cs(m_entities[pid].name), cs(rule), cs(itos(kept.size())),
				cs(itos(gone.size())), rule == "drop" ? "dropped" : "lost");
		if(rule == "drop")
			drop_slots(pid, gone);
		set_slots(pid, kept);
	}

	// The starting kits (a type with on_give, kit/starting_kit) a player
	// goes through: at a round's start ("round": each kit) or a respawn
	// ("spawn": those whose `when` is spawn); in the player's scene or on
	// the root, one under a team its members' only. A kit's `clear`
	// empties the inventory first
	void Module::give_kits(uint64_t pid, bool respawn)
	{
		ss_ scene;
		double p[3];
		if(!own_inventory(pid) || !player_at(pid, scene, p))
			return;
		sv_<std::pair<uint64_t, size_t>> list;
		for(auto &e : m_entities){
			ss_ es;
			if(scene_of(e.second, &es) ? es != scene : e.second.parent != 1)
				continue;
			for(size_t i = 0; i < e.second.comps.size(); i++){
				const Instance &in = e.second.comps[i];
				if(!m_types[in.type].handlers.count("on_give") ||
						!in.disabled.empty() || (respawn &&
						jstr(in.params, "when") != "spawn"))
					continue;
				const uint64_t tid = team_over(e.second);
				if(tid && !in_team(pid, tid))
					continue;
				list.push_back(std::make_pair(e.first, i));
			}
		}
		for(auto &x : list){
			if(m_entities[x.first].comps[x.second].params.get("clear").
					is_true())
				set_slots(pid, json::array());
			Run r;
			r.entity = x.first;
			r.comp = x.second;
			r.handler = "on_give";
			r.by = "player:"+itos(pid);
			r.args.append(r.by);
			run(r);
		}
	}

	// In a round's tick, its queue run through
	void Module::kits_due()
	{
		sv_<uint64_t> due;
		for(auto it = m_kits_due.begin(); it != m_kits_due.end();)
			if(it->first == m_active){
				due.push_back(it->second);
				it = m_kits_due.erase(it);
			} else {
				++it;
			}
		for(uint64_t pid : due)
			give_kits(pid, false);
	}

	// kit/player_state's carry: the state keys that carry
	std::set<ss_> Module::carried_keys()
	{
		std::set<ss_> out;
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].between_plays){
					std::istringstream is(jstr(in.params, "carry"));
					ss_ k;
					while(is >> k)
						if(k.size() <= 64)
							out.insert(k);
					return out;
				}
		return out;
	}

	// A player entity's numbers in the carried keys, {type: {key: value}}
	json::Value Module::numbers_of(uint64_t pid, const std::set<ss_> &keys)
	{
		json::Value out = json::object();
		auto it = m_entities.find(pid);
		if(it == m_entities.end())
			return out;
		for(const Instance &in : it->second.comps)
			for(const ss_ &k : keys)
				if(in.state.get(k).is_number()){
					json::Value o = out.get(in.type).is_object() ?
							out.get(in.type) : json::object();
					o.set(k, in.state.get(k));
					out.set(in.type, o);
				}
		return out;
	}

	void Module::set_numbers(uint64_t pid, const json::Value &nums)
	{
		auto it = m_entities.find(pid);
		if(it == m_entities.end() || !nums.is_object())
			return;
		Entity &e = it->second;
		for(size_t i = 0; i < e.comps.size(); i++){
			const json::Value &o = nums.get(e.comps[i].type);
			if(!o.is_object())
				continue;
			for(json::Iterator k(o); k; ++k){
				e.comps[i].state.set(k.key(), *k);
				if(m_types[e.comps[i].type].shared.count(k.key()))
					replicate_state(e, i, k.key());
			}
			m_runtime_dirty = true;
		}
	}

	// A game session's maker's parameter (kit/arena's at_start, at_end):
	// read in the default round
	ss_ Module::maker_param(uint64_t session, const char *key, const ss_ &def)
	{
		auto si = m_sessions.find(session);
		if(si == m_sessions.end() || si->second->draft)
			return "";
		SessionScope sc(*this, 0);
		auto it = m_entities.find(si->second->maker);
		if(it == m_entities.end() || si->second->maker_comp >=
				it->second.comps.size())
			return def;
		const ss_ v = jstr(it->second.comps[si->second->maker_comp].params,
				key);
		return v.empty() ? def : v;
	}

	// ---- [KIT_INPUT_ACTIONS] Input as named actions: a type's `actions`
	// (api.h), each client's keys for them its own (the clients' key
	// store), a press reaching the instances that declare it

	bool Module::action_name_ok(const ss_ &n)
	{
		if(n.empty() || n.size() > 32)
			return false;
		for(char c : n)
			if(!isalnum((unsigned char)c) && c != '_')
				return false;
		return true;
	}

	// An instance's actions, {name, key, label}: its type's with
	// "param:<name>" that parameter's value; a bad name left out
	sv_<json::Value> Module::actions_of(const Instance &in)
	{
		sv_<json::Value> out;
		const json::Value &a = m_types[in.type].decl.get("actions");
		for(unsigned i = 0; i < a.size(); i++){
			json::Value o = json::object();
			for(const char *k : {"name", "key", "label"}){
				ss_ v = jstr(a.at(i), k);
				if(v.compare(0, 6, "param:") == 0)
					v = jstr(in.params, v.substr(6).c_str());
				o.set(k, v.substr(0, 64));
			}
			// ([KIT_SMALL_PIECES] its mouse button, load_type() checked)
			if(a.at(i).get("mouse").is_string())
				o.set("mouse", a.at(i).get("mouse"));
			if(action_name_ok(jstr(o, "name")))
				out.push_back(o);
		}
		return out;
	}

	// "kit:actions" [{name, key, label}...], the world's (the first
	// MAX_ACTIONS names): to a peer, or to all (-1) when it changed
	void Module::send_actions(int64_t peer)
	{
		json::Value l = json::array();
		std::set<ss_> names;
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				for(const json::Value &a : actions_of(in))
					if(names.size() < MAX_ACTIONS &&
							names.insert(jstr(a, "name")).second)
						l.append(a);
		const ss_ text = l.stringify();
		if(peer < 0 && text == m_actions_sent)
			return;
		m_action_names.swap(names);
		if(peer < 0){
			m_actions_sent = text;
			log_i(MODULE, "Actions: %s", cs(text));
		}
		network::access(m_server, [&](network::Interface *inetwork){
			if(peer >= 0){
				inetwork->send((size_t)peer, "kit:actions", text);
				return;
			}
			for(auto &p : m_peers)
				inetwork->send(p.first, "kit:actions", text);
		});
	}

	// on_action(c, name, phase, value, by) on each instance declaring the
	// action, in the player's scene or on the root: phase "pressed",
	// "released" or "held" (value: the seconds held)
	void Module::action_runs(size_t peer, const ss_ &name, const ss_ &phase,
			const json::Value &value)
	{
		const Peer &pe = m_peers[peer];
		const ss_ by = by_of(pe.name);
		for(auto &p : m_entities){
			const Entity &e = p.second;
			ss_ scene;
			if(scene_of(e, &scene) && scene != pe.scene)
				continue;
			for(size_t i = 0; i < e.comps.size(); i++){
				const Instance &in = e.comps[i];
				if(!m_types[in.type].handlers.count("on_action"))
					continue;
				bool has = false;
				for(const json::Value &a : actions_of(in))
					has = has || jstr(a, "name") == name;
				if(!has)
					continue;
				Run r;
				r.entity = p.first;
				r.comp = i;
				r.handler = "on_action";
				r.by = by;
				r.args.append(name);
				r.args.append(phase);
				r.args.append(value);
				r.args.append(by);
				queue_run(r);
			}
		}
	}

	void Module::on_action_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const ss_ d = packet.data.substr(0, 40);
		const size_t sp = d.find(' ');
		const ss_ name = d.substr(0, sp);
		const bool down = sp != ss_::npos && d.substr(sp + 1) == "1";
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || pi->second.name.empty() ||
				!act_allowed(pi->second))
			return;
		Peer &pe = pi->second;
		auto refuse = [&](const ss_ &why){
			if(log_refusal(pe, why))
				log_i(MODULE, "An action from peer %zu refused: %s", peer,
						cs(why));
		};
		// A release always lets go (Stopped, or the action gone meanwhile)
		auto h = pe.held.find(name);
		if(!down){
			if(h == pe.held.end())
				return;
			pe.held.erase(h);
			if(!m_session.running || !m_action_names.count(name))
				return;
		} else {
			if(h != pe.held.end())
				return;
			if(!m_session.running)
				return refuse("the server is Stopped");
			if(sp == ss_::npos || !action_name_ok(name) ||
					!m_action_names.count(name))
				return refuse("no such action");
			if(pe.editing)
				return refuse("in the tools");
			if(waiting_refused(pe, "action"))
				return;
			const int64_t t = now_us();
			pe.held[name] = std::make_pair(t, t);
		}
		log_i(MODULE, "Action %s %s by %s", cs(name),
				down ? "pressed" : "released", cs(pe.name));
		action_runs(peer, name, down ? "pressed" : "released", json::null());
	}

	// [KIT_RTS] Whether a player of team `team` (its name, "" none) commands an
	// entity: one of its types says unit = true, enabled, its team param "" or
	// that name
	bool Module::commands(const Entity &e, const ss_ &team)
	{
		for(const Instance &in : e.comps)
			if(m_types[in.type].unit && in.disabled.empty()){
				const ss_ t = jstr(in.params, "team");
				return t.empty() || t == team;
			}
		return false;
	}

	void Module::on_order_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || pi->second.name.empty() ||
				!pi->second.player || !act_allowed(pi->second))
			return;
		Peer &pe = pi->second;
		auto refuse = [&](const ss_ &why){
			if(log_refusal(pe, why))
				log_i(MODULE, "An order from %s refused: %s", cs(pe.name), cs(why));
		};
		if(!m_session.running)
			return refuse("the server is Stopped");
		if(pe.editing)
			return refuse("in the tools");
		if(waiting_refused(pe, "order"))
			return;
		const json::Value j = packet.data.size() < 8192 ?
				json::load_string(packet.data.c_str()) : json::null();
		const json::Value &ids = j.get("ids"), &at = j.get("at");
		double p[3] = {0, 0, 0};
		bool has_at = at.is_array() && at.size() == 3;
		for(unsigned k = 0; has_at && k < 3; k++){
			has_at = at.at(k).is_number() && std::fabs(at.at(k).as_number()) < 1e6;
			p[k] = has_at ? at.at(k).as_number() : 0;
		}
		const uint64_t target = j.get("target").is_number() ?
				(uint64_t)std::max(0.0, j.get("target").as_number()) : 0;
		if(!ids.is_array() || !ids.size() || ids.size() > ORDER_MAX ||
				has_at == (target != 0))
			return refuse("not {\"ids\": [...], \"at\": [x, y, z] | \"target\": id}");
		if(target){
			auto ti = m_entities.find(target);
			ss_ ts;
			// ([KIT_RTS] one the fog keeps from them is none to them)
			if(ti == m_entities.end() || !ti->second.has_pos ||
					!scene_of(ti->second, &ts) || ts != pe.scene ||
					fog_hides(peer, target))
				return refuse("no such target");
		}
		const ss_ team = team_name(team_of_player(pe.player));
		// The units: id, place
		sv_<std::pair<uint64_t, std::array<double, 3>>> units;
		std::set<uint64_t> seen;
		size_t refused = 0;
		for(unsigned i = 0; i < ids.size(); i++){
			const json::Value &v = ids.at(i);
			const uint64_t id = v.is_number() ? (uint64_t)std::max(0.0, v.as_number()) : 0;
			auto ei = m_entities.find(id);
			ss_ es;
			if(!seen.insert(id).second)
				continue;
			if(ei == m_entities.end() || !ei->second.has_pos ||
					!scene_of(ei->second, &es) || es != pe.scene ||
					!commands(ei->second, team)){
				refused++;
				continue;
			}
			std::array<double, 3> w;
			world_of(ei->second, w.data());
			units.push_back(std::make_pair(id, w));
		}
		if(refused)
			refuse(itos(refused)+" of "+itos(ids.size())+" not theirs to command");
		if(units.empty())
			return;
		const int n = (int)units.size();
		issue_order(units, has_at ? p : nullptr, target, by_of(pe.name));
		if(target)
			log_i(MODULE, "Order by %s: %d units at entity %s", cs(pe.name), n,
					cs(itos(target)));
		else
			log_i(MODULE, "Order by %s: %d units to %.2f,%.2f,%.2f", cs(pe.name), n,
					p[0], p[1], p[2]);
	}

	void Module::issue_order(sv_<std::pair<uint64_t, std::array<double, 3>>> units,
			const double *p, uint64_t target, const ss_ &by)
	{
		typedef std::pair<uint64_t, std::array<double, 3>> U;
		std::sort(units.begin(), units.end(), [](const U &a, const U &b){
			return a.second[2] != b.second[2] ? a.second[2] < b.second[2] :
					a.second[0] < b.second[0];
		});
		const int n = (int)units.size();
		const int cols = (int)std::ceil(std::sqrt((double)n));
		const int rows = (n + cols - 1) / cols;
		// The cells round the spots, as the pathfinder reads them
		creatures::Grid g;
		if(p && n){
			const int half = (int)std::ceil(cols * ORDER_SPACING / 2) + ORDER_SNAP + 1;
			g.x0 = (int)std::floor(p[0] + 0.5) - half;
			g.z0 = (int)std::floor(p[2] + 0.5) - half;
			g.y0 = (int)std::floor(p[1] + 0.5) - ORDER_SNAP - 4;
			g.nx = g.nz = 2 * half + 1;
			g.ny = 2 * ORDER_SNAP + 8;
			read_grid(scene_of(m_entities[units[0].first]), g, 0);
		}
		// A body's cell: not solid, the one over it neither, something not
		// air under it within 3 (UNKNOWN, not loaded, taken as standing)
		auto stands = [&](int x, int y, int z){
			if(g.at(x, y, z) == creatures::SOLID || g.at(x, y + 1, z) == creatures::SOLID)
				return false;
			for(int d = 1; d <= 3; d++)
				if(g.at(x, y - d, z) != creatures::AIR)
					return true;
			return false;
		};
		size_t moved = 0;
		for(int k = 0; k < n; k++){
			json::Value o = json::object();
			if(target){
				o.set("target", (int64_t)target);
			} else {
				double s[3] = {p[0] + (k % cols - (cols - 1) / 2.0) * ORDER_SPACING,
						p[1], p[2] + (k / cols - (rows - 1) / 2.0) * ORDER_SPACING};
				const int cx = (int)std::floor(s[0] + 0.5),
						cy = (int)std::floor(s[1] + 0.51), cz = (int)std::floor(s[2] + 0.5);
				if(!stands(cx, cy, cz)){
					bool found = false;
					for(int r = 1; r <= ORDER_SNAP && !found; r++)
					for(int dy = 0; dy <= 2 && !found; dy++)
					for(int dz = -r; dz <= r && !found; dz++)
					for(int dx = -r; dx <= r && !found; dx++){
						if(std::max(std::abs(dx), std::abs(dz)) != r)
							continue;
						for(int sy : {dy, -dy}){
							if(stands(cx + dx, cy + sy, cz + dz)){
								s[0] = cx + dx;
								s[1] = cy + sy - 0.5;
								s[2] = cz + dz;
								found = true;
								break;
							}
						}
					}
					if(!found)
						for(int i = 0; i < 3; i++)
							s[i] = p[i];
					moved++;
				}
				o.set("at", point(s));
				o.set("center", point(p));
			}
			o.set("k", (int64_t)(k + 1));
			o.set("n", (int64_t)n);
			const Entity &e = m_entities[units[k].first];
			for(size_t i = 0; i < e.comps.size(); i++){
				if(!m_types[e.comps[i].type].handlers.count("on_order") ||
						!e.comps[i].disabled.empty())
					continue;
				Run r;
				r.entity = e.id;
				r.comp = i;
				r.handler = "on_order";
				r.by = by;
				r.args.append(o);
				r.args.append(by);
				queue_run(r);
			}
		}
		if(moved)
			log_i(MODULE, "[KIT_RTS] An order's %zu spots moved out of walls or "
					"drops", moved);
	}

	// [KIT_RTS] (4z37zzo) c:order({id...}, {at = {x, y, z}} | {target = id})
	// from a reads_units type: its scene's units among the ids (any team's:
	// the game's own code), ordered as a player's kit:order does them
	// (issue_order), by the run's by
	void Module::order_fx(const Entity &e, const ss_ &by, const json::Value &o)
	{
		if(!o.is_array() || o.size() < 3)
			return;
		const json::Value &ids = o.at(0), &at = o.at(1);
		const uint64_t target = o.at(2).is_number() ?
				(uint64_t)std::max(0.0, o.at(2).as_number()) : 0;
		ss_ scene;
		if(!scene_of(e, &scene))
			return;
		double p[3] = {0, 0, 0};
		const bool has_at = at.is_array() && at.size() == 3;
		for(unsigned k = 0; has_at && k < 3; k++)
			p[k] = at.at(k).is_number() ? at.at(k).as_number() : 0;
		if(target){
			auto ti = m_entities.find(target);
			ss_ ts;
			if(ti == m_entities.end() || !ti->second.has_pos ||
					!scene_of(ti->second, &ts) || ts != scene){
				log_i(MODULE, "Entity %s's order: no target %s", cs(itos(e.id)),
						cs(itos(target)));
				return;
			}
		} else if(!has_at){
			return;
		}
		sv_<std::pair<uint64_t, std::array<double, 3>>> units;
		std::set<uint64_t> seen;
		for(unsigned i = 0; i < ids.size() && units.size() < ORDER_MAX; i++){
			const uint64_t id = ids.at(i).is_number() ?
					(uint64_t)std::max(0.0, ids.at(i).as_number()) : 0;
			auto ei = m_entities.find(id);
			ss_ es;
			if(!seen.insert(id).second || ei == m_entities.end() ||
					!ei->second.has_pos || !scene_of(ei->second, &es) ||
					es != scene || !is_unit(ei->second))
				continue;
			std::array<double, 3> w;
			world_of(ei->second, w.data());
			units.push_back(std::make_pair(id, w));
		}
		if(!units.empty())
			issue_order(units, target ? nullptr : p, target, by);
	}

	bool Module::is_unit(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(m_types[in.type].unit && in.disabled.empty())
				return true;
		return false;
	}

	// [KIT_RTS] (4z37zzo) c.units of a reads_units type: every unit in its
	// scene, {id, pos, team, types, health (its kit/health's share; none
	// without), moving (a way to walk), target (a senses type's state target,
	// 0 none)}, by id
	json::Value Module::units_lit(const Entity &self)
	{
		ss_ scene;
		json::Value out = json::array();
		if(!scene_of(self, &scene))
			return out;
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos)
				continue;
			const Instance *ui = nullptr;
			for(const Instance &in : e.comps)
				if(m_types[in.type].unit && in.disabled.empty())
					ui = &in;
			ss_ es;
			if(!ui || !scene_of(e, &es) || es != scene)
				continue;
			double w[3];
			world_of(e, w);
			json::Value j = json::object();
			j.set("id", (int64_t)e.id);
			j.set("name", e.name);
			j.set("pos", point(w));
			j.set("team", jstr(ui->params, "team"));
			json::Value types = json::array();
			int64_t target = 0;
			for(const Instance &in : e.comps){
				types.append(in.type);
				const Type &t = m_types[in.type];
				if(t.health){
					const double hp = row_num(in.state, "hp"), mx = row_num(in.state, "max");
					if(mx > 0)
						j.set("health", hp / mx);
				}
				if(t.decl.get("senses").is_true() && in.state.get("target").is_number())
					target = (int64_t)in.state.get("target").as_number();
			}
			j.set("types", types);
			j.set("target", target);
			auto di = m_drives.find(e.id);
			const bool moving = di != m_drives.end() &&
					di->second.state.get("path").is_array() &&
					di->second.state.get("path").size() > 0;
			j.set("moving", moving);
			out.append(j);
		}
		return out;
	}

	// (refused: why it was, for play_input's press)
	void Module::on_ui_press_u(const network::Packet &packet, ss_ *refused)
	{
		const size_t peer = packet.sender;
		ss_ d = packet.data.substr(0, 40);
		// [KIT_SCENE_PACKAGES] a list's row: "<id> 1|0 <row>" (from 1)
		int64_t row = 0;
		{
			const size_t s1 = d.find(' '), s2 = s1 == ss_::npos ? s1 :
					d.find(' ', s1 + 1);
			if(s2 != ss_::npos){
				const ss_ rs = d.substr(s2 + 1);
				if(rs.empty() || rs.size() > 4 ||
						rs.find_first_not_of("0123456789") != ss_::npos)
					row = -1;
				else
					row = std::atoi(rs.c_str());
				d = d.substr(0, s2);
			}
		}
		char *end = nullptr;
		const uint64_t id = strtoull(d.c_str(), &end, 10);
		const bool down = end && ss_(end) == " 1";
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || pi->second.name.empty() ||
				!pi->second.player || !act_allowed(pi->second)){
			if(refused)
				*refused = "no player placed, or too many acts a second";
			return;
		}
		Peer &pe = pi->second;
		auto refuse = [&](const ss_ &why){
			if(refused)
				*refused = why;
			if(log_refusal(pe, why))
				log_i(MODULE, "A UI press of %s from peer %zu refused: %s",
						cs(d), peer, cs(why));
		};
		if(!end || end == d.c_str() || (!down && ss_(end) != " 0") || row < 0)
			return refuse("not \"<id> 1|0[ <row>]\"");
		if(!down){
			if(!pe.ui_held.erase(id) || !m_session.running)
				return;
		} else {
			if(pe.ui_held.count(id))
				return;
			if(!m_session.running)
				return refuse("the server is Stopped");
			if(pe.editing)
				return refuse("in the tools");
		}
		auto it = m_entities.find(id);
		if(it == m_entities.end())
			return refuse("no such button");
		ss_ scene;
		scene_of(it->second, &scene);
		// ([KIT_SCENE_PACKAGES] a root UI element's in every scene)
		if(scene != pe.scene && !root_ui(it->second))
			return refuse("in another scene");
		size_t comp = 0;
		bool button = false, list = false;
		for(size_t i = 0; i < it->second.comps.size() && !button; i++){
			const Type &t = m_types[it->second.comps[i].type];
			comp = i;
			// [KIT_AIRSHIPS_2] a pause menu's item (kit/pause_menu_action);
			// [KIT_SCENE_PACKAGES] a list's row
			const ss_ kind = ui_kind(it->second.comps[i]);
			list = kind == "list";
			button = (kind == "button" || kind == "menu" || kind == "cover" || list) &&
					t.handlers.count("on_ui");
		}
		if(!button)
			return refuse("no such button");
		if(list != (row > 0))
			return refuse(list ? "a list's press names its row" :
					"a row of no list");
		if(down){
			if(!ui_visible(id, pe.player))
				return refuse("not on their screen");
			// [KIT_TABLE_IN_WORLD] a table's by its chairs
			if(!table_hears(peer, it->second)){
				tell(peer, "Take a chair first");
				return refuse("not sitting at its table");
			}
			if(pe.ui_held.size() >= 16)
				return refuse("too many held");
			pe.ui_held.insert(id);
		}
		log_i(MODULE, "UI button %s %s by %s%s", cs(itos(id)),
				down ? "pressed" : "released", cs(pe.name),
				row ? cs(", row "+itos(row)) : "");
		// [KIT_PLAYTEST_REC] a press, a pause menu action's as "menu"
		if(Rec *rc = down ? rec_of(peer) : nullptr){
			const ss_ kind = jstr(ui_of(it->second.comps[comp]), "kind");
			json::Value ev = json::object();
			ev.set("kind", "event");
			ev.set("what", kind == "menu" ? "menu" : "ui");
			ev.set("entity", (int64_t)id);
			ev.set("label", jstr(it->second.comps[comp].params, "label"));
			if(row)
				ev.set("row", row);
			rec_add(*rc, ev);
		}
		Run r;
		r.entity = id;
		r.comp = comp;
		r.handler = "on_ui";
		r.by = by_of(pe.name);
		r.args.append(down ? "pressed" : "released");
		r.args.append(r.by);
		if(row)
			r.args.append(row);
		queue_run(r);
	}

	void Module::on_ui_text_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const ss_ &d = packet.data;
		const size_t sp = d.find(' ');
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || pi->second.name.empty() ||
				!pi->second.player || !act_allowed(pi->second))
			return;
		Peer &pe = pi->second;
		auto refuse = [&](const ss_ &why){
			if(log_refusal(pe, why))
				log_i(MODULE, "A UI text of %s from peer %zu refused: %s",
						cs(d.substr(0, 32)), peer, cs(why));
		};
		char *end = nullptr;
		const uint64_t id = sp == ss_::npos || sp == 0 || sp > 20 ? 0 :
				strtoull(d.substr(0, sp).c_str(), &end, 10);
		if(!id || !end || *end)
			return refuse("not \"<id> <text>\"");
		if(!m_session.running)
			return refuse("the server is Stopped");
		if(pe.editing)
			return refuse("in the tools");
		auto it = m_entities.find(id);
		if(it == m_entities.end())
			return refuse("no such input");
		ss_ scene;
		scene_of(it->second, &scene);
		if(scene != pe.scene && !root_ui(it->second))
			return refuse("in another scene");
		size_t comp = 0;
		bool input = false, own = false;
		for(size_t i = 0; i < it->second.comps.size() && !input; i++){
			const Type &t = m_types[it->second.comps[i].type];
			comp = i;
			// [KIT_BOT_DIFFICULTY] or a type's own (`takes_text`: kit/bot's
			// dialog, its client part's), which checks who itself
			own = t.decl.get("takes_text").is_true();
			input = (own || jstr(t.decl.get("ui"), "kind") == "input") &&
					t.handlers.count("on_ui");
		}
		if(!input)
			return refuse("no such input");
		if(!own && !ui_visible(id, pe.player))
			return refuse("not on their screen");
		if(!table_hears(peer, it->second)){ // [KIT_TABLE_IN_WORLD]
			tell(peer, "Take a chair first");
			return refuse("not sitting at its table");
		}
		// simplified: bytes, not characters: a cut can split a UTF-8
		// character at the end (the type's own max_length counts
		// characters)
		ss_ text;
		for(size_t i = sp + 1; i < d.size() && text.size() < 200; i++)
			if((unsigned char)d[i] >= 0x20 && d[i] != 0x7f)
				text += d[i];
		log_i(MODULE, "UI input %s entered by %s (%zu bytes)", cs(itos(id)),
				cs(pe.name), text.size());
		Run r;
		r.entity = id;
		r.comp = comp;
		r.handler = "on_ui";
		r.by = by_of(pe.name);
		r.args.append("entered");
		r.args.append(r.by);
		r.args.append(text);
		queue_run(r);
	}

	// [KIT_REPORT] From a player of the running round whose scene has the
	// entity (its client part's; a root UI element's in every scene), to its
	// first type with a client part and on_report; the value JSON of
	// REPORT_MAX bytes at most, within the player's actions' rate
	// (act_allowed: ACTION_RATE, shared with uses); anything else dropped,
	// logged at verbose
	void Module::on_report_u(const network::Packet &packet)
	{
		const ss_ &d = packet.data;
		auto pi = m_peers.find(packet.sender);
		if(!m_hosted || pi == m_peers.end() || pi->second.name.empty() ||
				!pi->second.player)
			return;
		Peer &pe = pi->second;
		auto drop = [&](const char *why){
			log_v(MODULE, "A report of %s from %s dropped: %s",
					cs(d.substr(0, 20)), cs(pe.name), why);
		};
		const size_t sp = d.find(' ');
		char *end = nullptr;
		const uint64_t id = sp == ss_::npos || sp == 0 || sp > 20 ? 0 :
				strtoull(d.substr(0, sp).c_str(), &end, 10);
		if(!id || !end || *end)
			return drop("not \"<id> <value>\"");
		if(!m_session.running)
			return drop("the round is stopped");
		if(pe.editing)
			return drop("in the tools");
		if(d.size() - sp - 1 > REPORT_MAX)
			return drop("over 1 KB");
		auto it = m_entities.find(id);
		ss_ scene;
		if(it != m_entities.end())
			scene_of(it->second, &scene);
		if(it == m_entities.end() || (scene != pe.scene && !root_ui(it->second)))
			return drop("no such entity in their scene");
		if(!table_hears(packet.sender, it->second)) // [KIT_TABLE_IN_WORLD]
			return drop("not sitting at its table");
		size_t comp = it->second.comps.size();
		for(size_t i = 0; i < it->second.comps.size() && comp == it->second.comps.size(); i++){
			const Type &t = m_types[it->second.comps[i].type];
			if(!t.client.empty() && t.handlers.count("on_report"))
				comp = i;
		}
		if(comp == it->second.comps.size())
			return drop("no client part with on_report");
		if(!act_allowed(pe))
			return drop("too many a second");
		const json::Value v = json::load_string(d.c_str() + sp + 1);
		if(v.is_undefined())
			return drop("not JSON");
		Run r;
		r.entity = id;
		r.comp = comp;
		r.handler = "on_report";
		r.by = by_of(pe.name);
		r.args.append(r.by);
		r.args.append(v);
		queue_run(r);
	}

	// "held" every HELD_EVERY_US of game time while held (in play)
	void Module::actions_held()
	{
		const int64_t now = now_us();
		for(auto &pp : m_peers){
			Peer &pe = pp.second;
			auto ai = m_away.find(pp.first);
			if(ai != m_away.end() && !pe.away_told && m_session.running &&
					interface::os::time_us() - ai->second >= table_away_us()){
				pe.away_told = true;
				table_runs(pe, "on_away");
			}
			if(pp.second.editing || out_of_play(pp.second.player) ||
					paused(pp.second.scene)) // [KIT_PAUSE_ALONE]
				continue;
			for(auto &h : pp.second.held){
				if(now - h.second.second < HELD_EVERY_US)
					continue;
				h.second.second = now;
				action_runs(pp.first, h.first, "held",
						json::Value((now - h.second.first) * 1e-6));
			}
		}
	}

	void Module::on_joined(const network::NewClient &nc)
	{
		const ss_ &a = nc.info.address;
		ss_ host = a, port;
		interface::split_host_port(a, &host, &port, "0");
		if(!nc.info.web && interface::aitta::public_address(host, true) &&
				!interface::aitta::public_address(host, false))
			m_local_peers.insert(nc.info.id);
	}

	// [CLIENT_RESUME] **A player whose connection is lost and may come
	// back** (builtin/network/api.h): still a player, standing, whom what
	// comes can hit, with nothing held any more: their actions and buttons
	// let go, a vehicle not driven on. A table waits table_away_us() and
	// then takes them for away, as if they had left, until they are back
	void Module::on_client_away(const network::OldClient &old)
	{
		const size_t peer = old.info.id;
		m_away[peer] = interface::os::time_us();
		SessionScope sc(*this, session_of_peer(peer));
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return;
		Peer &pe = pi->second;
		const double tokens = pe.action_tokens;
		const int64_t tokens_at = pe.action_at;
		pe.action_tokens = ACTION_BURST; // (a release is refused without)
		const auto held = pe.held;
		for(auto &h : held)
			on_action_u(network::Packet(peer, "kit:action", h.first+" 0"));
		const auto ui_held = pe.ui_held;
		for(uint64_t id : ui_held)
			on_ui_press_u(network::Packet(peer, "kit:ui", itos(id)+" 0"));
		pe.action_tokens = tokens;
		pe.action_at = tokens_at;
		auto bi = m_bodies.find(peer);
		if(bi != m_bodies.end()){
			bi->second.inputs.clear();
			auto di = m_drives.find(bi->second.ride);
			if(bi->second.ride && di != m_drives.end())
				di->second.input.clear();
		}
		recheck_rights(); // the editors' list of people
	}

	void Module::on_client_back(const network::NewClient &nc)
	{
		m_away.erase(nc.info.id);
		m_local_peers.erase(nc.info.id);
		on_joined(nc); // where they are now
		SessionScope sc(*this, session_of_peer(nc.info.id));
		auto pi = m_peers.find(nc.info.id);
		if(pi == m_peers.end())
			return;
		Peer &pe = pi->second;
		if(pe.away_told)
			table_runs(pe, "on_join");
		pe.away_told = false;
		recheck_rights();
	}

	// The handler of each kit/table in the player's scene or the root, as
	// away_runs() and round_join() do all types'
	void Module::table_runs(const Peer &pe, const ss_ &handler)
	{
		auto me = m_entities.find(pe.player);
		ss_ scene, es;
		if(!m_session.running || me == m_entities.end() ||
				!scene_of(me->second, &scene))
			return;
		for(auto &p : m_entities){
			const bool root = p.second.parent == 1 && !p.second.has_pos &&
					p.second.kind.empty();
			if(!root && (!scene_of(p.second, &es) || es != scene))
				continue;
			for(size_t i = 0; i < p.second.comps.size(); i++){
				if(p.second.comps[i].type != "kit/table")
					continue;
				Run r;
				r.entity = p.first;
				r.comp = i;
				r.handler = handler;
				r.by = "player:"+itos(pe.player);
				r.args.append(r.by);
				queue_run(r);
			}
		}
	}

	void Module::on_left(const network::OldClient &old)
	{
		view_tick(old.info.id);
		rec_end(old.info.id); // [KIT_PLAYTEST_REC]
		if(old.info.id == m_cam.peer){
			log_i(MODULE, "The server's camera (peer %zu) left", m_cam.peer);
			m_cam.peer = 0;
			m_cam.ready = false;
			m_cam.ui_wh[0] = m_cam.ui_wh[1] = 0; // (a new one's own screen)
			play_wait_end("the server's camera left");
			while(!m_cam.parked.empty())
				body_drop(m_cam.parked.begin()->first);
			m_cam.body = 1;
			m_cam.you_sent = 0;
			m_cam.play.clear();
			m_cam.play_agent = 0;
		}
		m_local_peers.erase(old.info.id);
		m_away.erase(old.info.id);
		m_part_fails.erase(old.info.id);
		m_peer_logs.erase(old.info.id);
		m_edit_tokens.erase(old.info.id);
		m_watches.erase(old.info.id);
		m_pub_open.erase(old.info.id);
		// [KIT_SESSIONS_1] from their session's round; a guest's entity
		// in the default goes too
		const uint64_t id = session_of_peer(old.info.id);
		ss_ name;
		bool guest = false;
		{
			SessionScope sc(*this, id);
			auto pi = m_peers.find(old.info.id);
			if(pi != m_peers.end()){
				name = pi->second.name;
				guest = pi->second.guest;
				log_i(MODULE, "%s left the game", cs(name));
			}
			leave_round(old.info.id, true);
		}
		m_peer_session.erase(old.info.id);
		m_tools_back.erase(old.info.id);
		m_draft_parts.erase(old.info.id);
		if(id && guest)
			drop_guest(name);
	}

	// A peer out of the round entered: gone from the server, or
	// ([KIT_SESSIONS_1]) to another session's (a guest's entity kept)
	void Module::leave_round(size_t peer, bool gone)
	{
		if(gone)
			keep_spot(peer);
		const bool was_editing = m_peers.count(peer) && m_peers[peer].editing;
		const uint64_t player = m_peers.count(peer) ? m_peers[peer].player : 0;
		const bool guest = m_peers.count(peer) && m_peers[peer].guest;
		const ss_ name = m_peers.count(peer) ? m_peers[peer].name : "";
		auto bi = m_bodies.find(peer);
		if(bi != m_bodies.end() && bi->second.seat)
			unseat(peer, bi->second, false);
		m_bodies.erase(peer);
		m_controls_sent.erase(peer);
		m_clock_sent.erase(peer);
		m_boxes_sent.erase(peer);
		m_tool_use.erase(peer);
		m_open_chest.erase(peer);
		m_peers.erase(peer);
		fog_forget(peer); // [KIT_RTS]
		if(player)
			unplace_player(player);
		if(guest && gone)
			drop_guest(name);
		for(auto &w : m_worlds)
			if(w.second.world_peers.erase(peer)){
				WorldScope ws(m_w, &w.second);
				world_load_points();
			}
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
		if(was_editing)
			send_builders();
	}

	// [KIT_SESSIONS_1] The app's scene "<scene>~<id>" is session id's
	// scene: the peer's there once Kit moved them (move_peer()); a place
	// in another than their session's is from before the move
	void Module::set_peer(size_t peer, const ss_ &app_name, const ss_ &app_scene,
			double x, double y, double z)
	{
		// [KIT_AGENT_NEXT_1] the server's camera: still, or its agent's body
		const ss_ name = camera_name(peer, app_name);
		ss_ scene;
		const uint64_t id = split_scene(app_scene, scene);
		if(id != session_of_peer(peer)){
			log_v(MODULE, "Peer %zu placed in %s, not in their session %s's",
					peer, cs(app_scene), cs(itos(session_of_peer(peer))));
			return;
		}
		SessionScope sc(*this, id);
		const bool join = !m_peers.count(peer);
		// Left before the app put them in: on_left() has been
		if(join && !network::has_peer(m_server, peer)){
			log_i(MODULE, "%s left while joining: not put in", cs(name));
			return;
		}
		set_peer_u(peer, name, scene, x, y, z);
		// [KIT_TEMPLATE_ROUGH_EDGES] One joining a Stopped server: on its
		// scene's spawner of players, as Play puts them (a round's join does)
		double look = NAN;
		const bool spawned = join && m_hosted && !m_session.running &&
				stopped_spawn(name, scene, x, y, z, look);
		// A body first put where the app placed them, but for one the join
		// put already (a spawner's teleport)
		if(join && m_host.controls && (!m_bodies[peer].put || spawned))
			put_player_u(peer, x, y, z, look);
		else if(spawned)
			m_server->emit_event("kit:move_player",
					new MovePlayer(peer, x, y, z, look));
		// A draft's builder: their tools on there; and back in the default
		// as they were in the session ([KIT_DRAFT_LEAVE_PLAY])
		GameSession *s = active_session();
		Peer &p = m_peers[peer];
		const bool back = join && m_tools_back.erase(peer) > 0;
		if(join && ((s && s->draft && (p.name == s->by ||
				p.name+"'s agent" == s->by)) || back) &&
				can_edit(peer) && !p.editing){
			log_i(MODULE, "%s's tools on in session %s", cs(p.name),
					cs(itos(session_of_peer(peer))));
			tools(p, peer, true);
			send_state(peer);
			send_builders();
		}
	}

	// The last spawner of players in the scene (as a round's joins leave
	// one): its place and facing
	bool Module::stopped_spawn(const ss_ &who, const ss_ &scene, double &x, double &y,
			double &z, double &look)
	{
		const Entity *at = scene_spawner(scene, x, y, z, look);
		if(at)
			log_i(MODULE, "%s joins Stopped: put on spawner %s at (%g, %g, %g)",
					cs(who), cs(itos(at->id)), x, y, z);
		return at;
	}

	// The scene's last spawner of players: its place and facing
	const Entity* Module::scene_spawner(const ss_ &scene, double &x, double &y,
			double &z, double &look)
	{
		const Entity *at = nullptr;
		for(auto &p : m_entities){
			ss_ es;
			if(!scene_of(p.second, &es) || es != scene)
				continue;
			for(auto &in : p.second.comps){
				const Type &t = m_types[in.type];
				if(t.spawn && (t.spawn_param.empty() ||
						in.params.get(t.spawn_param).is_true()))
					at = &p.second;
			}
		}
		if(!at)
			return nullptr;
		double w[3];
		Turn q;
		world_of(*at, w, &q);
		x = w[0];
		y = w[1];
		z = w[2];
		look = norm_yaw(q.yaw());
		return at;
	}

	void Module::set_peer_u(size_t peer, const ss_ &name, const ss_ &scene,
			double x, double y, double z)
	{
		Peer &p = m_peers[peer];
		p.still = peer == m_cam.peer && m_cam.play.empty();
		const bool join = p.name != name || p.scene != scene;
		const bool moved_scene = !p.scene.empty() && p.scene != scene;
		// (a guest logging in stays where they are: their zones swap who)
		if(p.name.empty() || moved_scene)
			p.spawning = true;
		if(p.name != name){
			const bool was = p.editing;
			tools(p, peer, false);
			if(was)
				send_builders();
			// The admins' list of who is here
			for(auto &o : m_peers)
				if(o.second.editing && o.first != peer)
					send_state(o.first);
		}
		const bool renamed = p.name != name;
		const ss_ old_name = p.name;
		const bool was_guest = p.guest;
		p.name = name;
		p.scene = scene;
		// [KIT] stage 4h: a body put is where it is
		if(!m_host.controls || !m_bodies[peer].put){
			p.pos[0] = x;
			p.pos[1] = y;
			p.pos[2] = z;
		}
		// A guest: no account (where builtin/accounts is; without it
		// nobody is one), or guest<n>, never given twice ([KIT_TABLE_AWAY]:
		// gone for good as they leave). By an invite link: kept by its name
		if(renamed){
			const bool accs = m_server->has_module("accounts");
			p.guest = accs && account_of(peer).empty();
			if(accs && name.size() > 5 && name.compare(0, 5, "guest") == 0 &&
					name.find_first_not_of("0123456789", 5) == ss_::npos)
				accounts::access(m_server, [&](accounts::Interface *i){
					p.guest = i->is_guest(peer);
				});
		}
		world_peer(peer, scene, p.pos[0], p.pos[1], p.pos[2]);
		// [KIT_ENVIRONMENT] The new scene's environment and season
		if(moved_scene && m_hosted)
			send_env(peer);
		if(!m_hosted)
			return;
		// Their entity follows them ([KIT] stage 4d)
		const uint64_t was = p.player;
		p.player = name.empty() || p.still ? 0 : ensure_player(name);
		if(p.player)
			m_entities[p.player].guest = p.guest;
		if(was && was != p.player)
			unplace_player(was);
		if(renamed && was_guest)
			drop_guest(old_name);
		place_player(p);
		if(join){
			joined(peer);
			send_all_mine(peer);
			p.pparams_sent = p.ui_links_sent = "-"; // [KIT_PLAYER_PARAMS]
		}
		if(m_open_tools && can_edit_u(peer)){
			m_open_tools = false;
			if(m_store)
				m_store->set("open_tools", "");
			tools(p, peer, true);
			log_i(MODULE, "%s opens the template in edit mode", cs(p.name));
			// Where its players begin, not the World's middle: in a wall, maybe
			if(p.player)
				respawn_at(p.player, peer);
			send_state(peer);
			send_builders();
		}
	}

	// [KIT] 4d's answer (user, 2026-10-30): a guest's player entity is
	// dropped when they leave or log in, not kept in the runtime row
	void Module::drop_guest(const ss_ &name)
	{
		auto it = m_players.find(name);
		if(name.empty() || it == m_players.end())
			return;
		const uint64_t id = it->second;
		for(auto &p : m_peers)
			if(p.second.player == id)
				return;
		auto e = m_entities.find(id);
		if(e != m_entities.end()){
			remove_node(e->second);
			m_entities.erase(e);
			scene_moved();
		}
		m_players.erase(it);
		m_aside.del_key(name);
		m_spots.del_key(name);
		m_gone_guests["player:"+itos(id)] = name;
		drop_body_state("player:"+itos(id));
		// Written now: a shutdown can come before the next tick's save
		m_runtime_dirty = true;
		save_runtime();
		log_i(MODULE, "Guest %s's entity %s dropped", cs(name), cs(itos(id)));
	}

	ss_ Module::get_state(uint64_t entity, size_t component, const ss_ &key)
	{
		auto it = m_entities.find(entity);
		if(it == m_entities.end() || component >= it->second.comps.size())
			return "";
		const json::Value &v = it->second.comps[component].state.get(key);
		return v.is_undefined() ? "" : v.stringify();
	}
// vim: set noet ts=4 sw=4:
