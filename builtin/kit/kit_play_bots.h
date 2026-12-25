// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's play: drives and minds, creatures, bots ([KIT_GUIDE_BOTS]) and
// bots at a station ([KIT_GUIDE_STATIONS]).
// Included by kit_play.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// [KIT_VEHICLE_MOVEMENTS] Each drive stepped on to DRIVE_LEAD past the round's
	// time, one box call, a key at its end: what it spent
	int64_t Module::step_drives(int64_t budget)
	{
		int64_t spent = 0;
		// [KIT_GUIDE_STATIONS] the seats of bots gone (removed, a round over)
		for(auto it = m_bot_seats.begin(); it != m_bot_seats.end();){
			auto bi = m_entities.find(it->first);
			if(bi == m_entities.end() || !bi->second.has_pos || !is_bot(bi->second))
				it = m_bot_seats.erase(it);
			else
				++it;
		}
		// [KIT_BOT_DRIVE] (and the bodies of driving bots gone)
		for(auto it = m_bot_bodies.begin(); it != m_bot_bodies.end();)
			if(!is_bot_id(it->first))
				it = m_bot_bodies.erase(it);
			else
				++it;
		std::vector<uint64_t> unseat;
		// [KIT_LEFTOVERS_1116] each scene's plane (NaN: none), for creatures
		std::map<ss_, std::pair<double, bool>> planes;
		// [KIT_ENT_PERF] each scene's native units as the tick begins (native_path())
		std::map<ss_, sv_<NativeUnit>> natives;
		for(auto &dp : m_drives){
			const Drive &d = dp.second;
			const json::Value &sp = d.state.get("pos");
			if(!native(d) || !pos_ok(sp))
				continue;
			NativeUnit u;
			u.id = dp.first;
			for(unsigned k = 0; k < 3; k++)
				u.p[k] = sp.at(k).as_number();
			u.r = num(d.params, "width", 0.8, 0.1, 3) / 2;
			u.h = num(d.params, "height", 0.9, 0.1, 4);
			natives[d.scene].push_back(u);
		}
		// [KIT_ENT_PERF_2] from the one the last tick's budget ran out at, round:
		// the same first ones each tick starved the rest
		sv_<std::map<uint64_t, Drive>::iterator> order;
		order.reserve(m_drives.size());
		const auto from = m_drives.lower_bound(m_drive_from);
		for(auto it = from; it != m_drives.end(); ++it)
			order.push_back(it);
		for(auto it = m_drives.begin(); it != from; ++it)
			order.push_back(it);
		bool ran_out = false;
		for(auto dpi : order){
			auto &dp = *dpi;
			Drive &d = dp.second;
			auto ei = m_entities.find(dp.first);
			if(spent >= budget && !ran_out){
				ran_out = true;
				m_drive_from = dp.first;
			}
			// ([KIT_PAUSE_ALONE] its scene's time: none while paused)
			if(ei == m_entities.end() || d.failed || !m_box || spent >= budget ||
					paused(d.scene))
				continue;
			// [KIT_ENT_PERF_2] throttled: tried again after its wait
			if(d.th.skip > 0){
				d.th.skip--;
				continue;
			}
			const double now = motion_t(d.scene);
			const Entity &e = ei->second;
			const Instance *mv = movement_on(e);
			if(!mv)
				continue;
			// [KIT_GUIDE_STATIONS] a bot in a seat: where the seat is, not stepped;
			// out of a seat gone after the loop (bot_put erases its drive)
			if(d.bot && m_bot_seats.count(e.id)){
				if(!bot_in_seat(e, d, now))
					unseat.push_back(e.id);
				continue;
			}
			const double rate = num(d.params, "rate", 60, 10, 120), dt = 1 / rate;
			// [KIT_CREATURES_8A] far from players: asleep with its section.
			// [KIT_BOT_DRIVE] not a driving bot: the players' movement, which
			// steps as theirs does (a world of shapes loads no sections)
			if(d.creature && !d.car && !creature_awake(e, d, now))
				continue;
			if(d.t < now - 1)
				d.t = now - 1;
			const int n = std::min((int)std::floor((now + DRIVE_LEAD - d.t) * rate),
					d.th.cap ? d.th.cap : 2 * BATCH);
			if(n <= 0)
				continue;
			// The input: its holder's, else its own state's (signals)
			bool held = false;
			size_t holder = 0;
			for(auto &bp : m_bodies)
				if(!held && bp.second.ride == dp.first)
					held = true, holder = bp.first;
			// ([KIT_GUIDE_STATIONS] or a bot's: its c:drive)
			uint64_t holder_bot = 0;
			for(auto &bs : m_bot_seats){
				const Entity *v = held ? nullptr : vehicle_of(bs.second.seat);
				if(v && v->id == dp.first)
					held = true, holder_bot = bs.first;
			}
			ss_ in = !held ? ss_() : holder_bot ? m_bot_seats[holder_bot].input : d.input;
			const double shots = row_num(d.state, "shots");
			// [KIT_BOT_DRIVE] a driving bot's: its c:drive, as a player's keys
			BotBody *bb = d.car ? &m_bot_bodies[e.id] : nullptr;
			if(bb)
				in = bb->input;
			else if(!held){
				const json::Value &st = mv->state;
				in = "{f=";
				lua_lit(json::Value(std::max(-1.0, std::min(1.0, row_num(st, "throttle")))), in);
				in += ",r=";
				lua_lit(json::Value(std::max(-1.0, std::min(1.0, row_num(st, "steer")))), in);
				in += ",climb=";
				lua_lit(json::Value(std::max(-1.0, std::min(1.0, row_num(st, "climb")))), in);
				in += ",yaw=0,jump=0,go=0,tx=0,ty=0,tz=0}";
			}
			if(in.empty())
				in = "{f=0,r=0,yaw=0,jump=0,go=0,tx=0,ty=0,tz=0}";
			const json::Value bd = body_decl(d.type);
			double r = num(bd, "r", 0.45, 0.05, 8), h = num(bd, "h", 1.7, 0.05, 16);
			// [KIT_CREATURES_8A] a creature's body its parameters' (a driving
			// bot's its movement's)
			if(d.creature && !d.car){
				r = num(d.params, "width", 2 * r, 0.1, 3) / 2;
				h = num(d.params, "height", h, 0.1, 4);
			}
			double pos[3] = {0, 0, 0};
			const json::Value &sp = d.state.get("pos");
			for(unsigned k = 0; k < 3 && sp.is_array() && k < sp.size(); k++)
				pos[k] = sp.at(k).is_number() ? sp.at(k).as_number() : 0;
			// ([KIT_BODY_VARS] a driving bot's c:body_var's, as with_vars())
			if(bb && bb->vars.size())
				d.state.set("vars", bb->vars.deepcopy());
			else if(bb && !d.state.get("vars").is_undefined())
				d.state.del_key("vars");
			// [KIT_ENT_PERF] a native one's steps here (not held, on no deck)
			if(native(d) && !held && !d.deck)
				native_path(d, e, n, dt, natives[d.scene]);
			else {
				ss_ o = "Sreturn {type=";
				lua_lit(json::Value(d.type), o);
				o += ",params=";
				lua_lit(d.params, o);
				o += ",state=";
				lua_lit(d.state, o);
				o += ",dt=";
				lua_lit(json::Value(dt), o);
				o += ",sub="+itos((int64_t)num(d.params, "substeps", 1, 1, 8));
				o += ",inputs={";
				// [KIT_MOVE_DRAW] i.speed: a driving bot's c:speed factor, else 1
				ss_ spd = "1";
				if(bb){
					spd.clear();
					lua_lit(json::Value(bb->speed), spd);
				}
				for(int k = 0; k < n; k++)
					o += in.substr(0, in.size() - 1)+",t="+
							itos((int64_t)std::floor((d.t + k * dt) * 1000))+",speed="+spd+"},";
				o += "},world=";
				double v2 = 0;
				const json::Value &sv = d.state.get("vel");
				for(unsigned k = 0; k < 3 && sv.is_array() && k < sv.size(); k++)
					if(sv.at(k).is_number())
						v2 += sv.at(k).as_number() * sv.at(k).as_number();
				const double reach = std::min(16.0, (std::sqrt(v2) + 10) * n / rate);
				// [KIT_LEFTOVERS_1116] a creature (a bot too) held to kit/controls'
				// plane as the players' bodies are (move.lua's W:hold after each
				// step); a vehicle not
				double plane = NAN;
				bool level = false;
				if(d.creature){
					auto pi = planes.find(d.scene);
					if(pi == planes.end()){
						bool hz;
						const double pz = plane_of(d.scene, &hz);
						pi = planes.insert(std::make_pair(d.scene, std::make_pair(pz,
								hz))).first;
					}
					plane = pi->second.first;
					level = pi->second.second;
				}
				// [KIT_BOT_DRIVE] ([KIT_TOP_DOWN] (8)) a driving bot meets the others'
				// bodies as a player's does ([KIT_3D_GAINS_1] (4z38) a steered creature's
				// movement asking too: a barrel the cars knock about; they meet it not)
				ss_ others;
				if((bb || d.creature) && level &&
						m_types[d.type].decl.get("movement").get("bodies").is_true())
					bodies_lit(others, d.scene, 0, e.id, pos, r + reach);
				if(d.deck)
					deck_snapshot(o, d, e, pos, r, h, reach);
				else
					snapshot(o, d.scene, d.state, e.id, pos, r, h, reach, plane, level, others);
				o += "}";
				ss_ answer, why;
				bool runaway = false;
				int64_t used = 0;
				const bool ok = box_call(o, answer, why, &runaway, &used);
				spent += used;
				const int64_t slice = step_slice();
				// [KIT_ENT_PERF_2] past its budget or too slow: throttled
				if(!ok && (runaway || why.find("too slow") != ss_::npos)){
					const ss_ t = throttle_hit(d.th, n);
					log_w(MODULE, "Entity %s's %s: %s: %s", cs(itos(e.id)), cs(d.type),
							cs(why), cs(t));
					add_log(e.id, d.type+": "+why+": "+t);
					continue;
				}
				if(!ok){
					log_w(MODULE, "Entity %s's %s: %s", cs(itos(e.id)), cs(d.type), cs(why));
					d.failed = true;
					continue;
				}
				if(n > 1 && used * 4 > slice * 3){
					const ss_ t = throttle_hit(d.th, n);
					log_w(MODULE, "Entity %s's %s: near its budget (%lld of %lld): %s",
							cs(itos(e.id)), cs(d.type), (long long)used, (long long)slice,
							cs(t));
				} else if(throttle_ok(d.th, used, slice, 2 * BATCH)){
					log_i(MODULE, "Entity %s's %s: back to full steps", cs(itos(e.id)),
							cs(d.type));
				}
				d.state = json::load_string(answer.c_str());
			}
			d.t += n * dt;
			// [KIT_BOT_DRIVE] its steps' events as a player's (by "bot:<id>"),
			// its s.pose for the others' draw hook
			if(bb && d.state.is_object()){
				const json::Value ev = d.state.get("events");
				if(!ev.is_undefined())
					d.state.del_key("events");
				if(ev.is_array() && ev.size())
					movement_events(d.type, "bot:"+itos(e.id), d.scene, ev);
				movement_pose(e, d.state, d.mpose_sent);
				public_vars(e, bb->vars, bb->pub, bb->mvars_sent);
			}
			// [KIT_SHIP] a gun's shots (kit/turret's): its holder's, at most a few a tick
			if(held)
				for(int k = 0; k < 4 && k < row_num(d.state, "shots") - shots; k++)
					drive_shot(holder, holder_bot, e, d.params);
			const json::Value &np = d.state.get("pos");
			if(!pos_ok(np))
				continue;
			auto ang = [&](const char *k, double row){
				const json::Value &a = d.state.get(k);
				return a.is_number() && std::isfinite(a.as_number()) ? a.as_number() : row;
			};
			std::array<double, 7> key = {{std::floor(d.t * 1000),
					np.at(0u).as_number(), np.at(1u).as_number() + 0.5, np.at(2u).as_number(),
					ang("yaw", e.yaw), ang("pitch", e.pitch), ang("roll", e.roll)}};
			// [KIT_CREATURES_8A] the world's into its parent's frame (one at rest).
			// simplified: a turn about y only
			if(d.creature){
				const double w[3] = {key[1], key[2], key[3]};
				double l[3];
				to_local(e.parent, w, l);
				double o[3], py, pp, pr;
				Turn pq;
				frame_of(e.parent, o, pq);
				pq.angles(py, pp, pr);
				key = {{key[0], l[0], l[1], l[2], key[4] - py, 0, 0}};
				if(d.bot)
					bot_pose(e, d, key[4] + py);			}
			double flat = -1; // (along the ground)
			if(!d.keys.empty()){
				const std::array<double, 7> &l = d.keys.back();
				const double s = (key[0] - l[0]) / 1000;
				if(s > 0){
					const double dx = key[1] - l[1], dy = key[2] - l[2], dz = key[3] - l[3];
					flat = std::sqrt(dx * dx + dz * dz) / s;
					double dy2 = key[4] - l[4];
					dy2 -= 360 * std::floor((dy2 + 180) / 360);
					d.speed = std::sqrt(dx * dx + dy * dy + dz * dz) / s;
					d.turn = std::fabs(dy2) / s;
				}
			}
			// [KIT_AIRSHIPS] a ship's speed along the ground as it changes by half
			// a metre a second
			if(!d.parts.empty() && flat >= 0 && std::fabs(flat - d.logged_speed) >= 0.5){
				d.logged_speed = flat;
				log_i(MODULE, "[KIT_AIRSHIPS] entity %s flies at %.2f m/s",
						cs(itos(e.id)), flat);
			}
			add_key(d, key, now);
		}
		for(uint64_t id : unseat)
			bot_unseat(id, "the seat is gone");
		return spent;
	}

	// A creature's section loaded (awake) or not (asleep, d.t kept at now): the
	// changes logged; waking moves its timers on by the time it slept
	bool Module::creature_awake(const Entity &e, Drive &d, double now)
	{
		const json::Value &sp = d.state.get("pos");
		if(!pos_ok(sp))
			return true;
		const double w[3] = {sp.at(0u).as_number(), sp.at(1u).as_number() + 0.5,
				sp.at(2u).as_number()};
		const pv::Vector3DInt32 c = cell_of(w);
		bool loaded = true;
		if(const main_context::SceneReference ref = scene_of(e))
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				voxelworld::Instance *vw = ivw->get_instance(ref);
				if(!vw)
					return;
				const pv::Vector3DInt16 ss = vw->get_section_size_voxels();
				auto div = [](int32_t a, int b){
					return (int16_t)std::floor((double)a / b);
				};
				loaded = vw->is_section_loaded(pv::Vector3DInt16(div(c.getX(), ss.getX()),
						div(c.getY(), ss.getY()), div(c.getZ(), ss.getZ())));
			});
		if(!loaded){
			if(!d.asleep_us){
				d.asleep_us = now_us();
				log_i(MODULE, "[KIT_CREATURES_8A] Entity %s sleeps at (%.2f, %.2f, %.2f): "
						"its section is not loaded", cs(itos(e.id)), w[0], w[1], w[2]);
			}
			d.t = now;
			return false;
		}
		if(d.asleep_us){
			const int64_t slept = now_us() - d.asleep_us;
			for(Instance &in : m_entities[e.id].comps)
				for(Instance::Timer &t : in.timers)
					t.due_us += slept;
			d.asleep_us = 0;
			d.t = now;
			log_i(MODULE, "[KIT_CREATURES_8A] Entity %s wakes at (%.2f, %.2f, %.2f) "
					"after %.1f s", cs(itos(e.id)), w[0], w[1], w[2], slept * 1e-6);
		}
		return true;
	}

	// The scene's cells in a box as the pathfinder reads them
	void Module::read_grid(main_context::SceneReference ref, creatures::Grid &g, uint64_t self)
	{
		g.c.assign((size_t)g.nx * g.ny * g.nz, creatures::UNKNOWN);
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(ref);
			if(!w)
				return;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const auto &fmt = reg->get_format();
			const interface::VoxelVolume vol = w->get_volume(pv::Region(
					pv::Vector3DInt32(g.x0, g.y0, g.z0), pv::Vector3DInt32(g.x0 + g.nx - 1,
					g.y0 + g.ny - 1, g.z0 + g.nz - 1)));
			std::map<uint32_t, uint8_t> kind;
			for(int y = 0; y < g.ny; y++)
			for(int z = 0; z < g.nz; z++)
			for(int x = 0; x < g.nx; x++){
				const uint32_t id = (uint32_t)fmt.id.get(vol.getVoxelAt(g.x0 + x,
						g.y0 + y, g.z0 + z).data);
				auto k = kind.find(id);
				if(k == kind.end()){
					const interface::VoxelDefinition *def = reg->get(id);
					k = kind.emplace(id, id == interface::VOXELTYPEID_UNDEFINED ?
							creatures::UNKNOWN : def && def->physically_solid ?
							creatures::SOLID : creatures::AIR).first;
				}
				g.c[x + (size_t)g.nx * (z + (size_t)g.nz * y)] = k->second;
			}
		});
		grid_looks(ref, g, self);
	}

	// [KIT_GUIDE_BOTS] The solid looks in it (a kit/part's walls, a shut door or
	// gate: move.lua's M.look_box, its `when` by its state), each cell they
	// overlap by over a tenth solid. simplified: its own size and offset and a
	// when's solid only (no when offset or scale), turned by quarter turns of
	// yaw only; what moves (a link) is where it rests
	void Module::grid_looks(main_context::SceneReference ref, creatures::Grid &g, uint64_t self)
	{
		// ([KIT_ENT_PERF] those that may meet: solids(); a scan of every entity
		// was 5-6 ms a search at 1000 entities)
		for(const Solid &so : solids()){
			auto ei = m_entities.find(so.id);
			if(ei == m_entities.end() || so.id == self || so.ref != ref || so.parallax)
				continue;
			const Entity &e = ei->second;
			double w[3];
			Turn wq;
			solid_at(so, e, w, wq);
			// ([KIT_SIDE_SCENERY] a polygon's box as far as its points reach)
			const bool poly = so.poly;
			const double m = poly ? MAX_POLYGON_EXTENT + 8 : 40;
			if(w[0] < g.x0 - m || w[0] > g.x0 + g.nx + m || w[2] < g.z0 - m ||
					w[2] > g.z0 + g.nz + m)
				continue;
			for(const auto &sl : so.looks){
				const Instance &in = e.comps[sl.first];
				const json::Value &look = sl.second;
				const ss_ key = jstr(look, "state");
				const json::Value &wh = look.get("when");
				bool solid = look.get("solid").is_true();
				if(!key.empty() && in.state.get(key).is_true() && wh.is_object() &&
						wh.get("solid").is_boolean())
					solid = wh.get("solid").is_true();
				if(!solid)
					break;
				double s[3], off[3] = {0, 0, 0};
				auto num_at = [](const json::Value &a, int k, double dflt){
					return k < (int)a.size() && a.at((unsigned)k).is_number() ?
							a.at((unsigned)k).as_number() : dflt;
				};
				const json::Value &sz = look.get("size");
				for(int k = 0; k < 3; k++){
					s[k] = sz.is_array() ? num_at(sz, k, 1) : (sz.is_number() ?
							sz.as_number() : 0.4) * 2;
					s[k] = std::max(0.02, std::min(poly ? 2.0 * MAX_POLYGON_EXTENT :
							64.0, s[k]));
					if(look.get("offset").is_array())
						off[k] = num_at(look.get("offset"), k, 0);
				}
				double yaw, pitch, roll;
				wq.angles(yaw, pitch, roll);
				// [KIT_TOP_DOWN] (2) a polygon lying flat (pitch +-90; its box
				// polygon_box()'s): its own y along the world's z, its depth along y.
				// simplified: then by its yaw's quarter as any look
				// (angles() gives 0...360: -90 is 270)
				const bool up = std::fabs(pitch - 90) < 0.5;
				if(poly && (up || std::fabs(pitch - 270) < 0.5)){
					const double oy = off[1];
					std::swap(s[1], s[2]);
					off[1] = up ? -off[2] : off[2];
					off[2] = up ? oy : -oy;
				}
				const int quarter = ((int)std::lround(yaw / 90) % 4 + 4) % 4;
				if(quarter % 2){
					std::swap(s[0], s[2]);
					std::swap(off[0], off[2]);
				}
				int lo[3], hi[3];
				const int g0[3] = {g.x0, g.y0, g.z0}, gn[3] = {g.nx, g.ny, g.nz};
				for(int k = 0; k < 3; k++){
					const double c = w[k] + off[k];
					lo[k] = std::max(g0[k], (int)std::ceil(c - s[k] / 2 - 0.4));
					hi[k] = std::min(g0[k] + gn[k] - 1, (int)std::floor(c + s[k] / 2 + 0.4));
				}
				for(int y = lo[1]; y <= hi[1]; y++)
				for(int z = lo[2]; z <= hi[2]; z++)
				for(int x = lo[0]; x <= hi[0]; x++)
					g.c[(x - g.x0) + (size_t)g.nx * ((z - g.z0) + (size_t)g.nz * (y - g.y0))] =
							creatures::SOLID;
				break;
			}
		}
	}

	// Each creature's winning proposal and its way there; the nodes searched charged
	// to the tick's budget
	int64_t Module::minds_tick(int64_t budget)
	{
		if(!m_session.running){
			m_minds.clear();
			return 0;
		}
		for(auto it = m_minds.begin(); it != m_minds.end();)
			if(!m_entities.count(it->first))
				it = m_minds.erase(it);
			else
				++it;
		const int64_t now = now_us();
		int nodes = 0;
		for(auto &dp : m_drives){
			Drive &d = dp.second;
			auto ei = m_entities.find(dp.first);
			if(!d.creature || d.asleep_us || ei == m_entities.end() || paused(d.scene))
				continue;
			const Entity &e = ei->second;
			Mind &m = m_minds[e.id];
			ss_ win;
			const json::Value *g = nullptr;
			for(const Instance &in : e.comps){
				auto pi = m.props.find(in.type);
				if(in.disabled.empty() && pi != m.props.end()){
					win = in.type;
					g = &pi->second;
					break;
				}
			}
			const json::Value &path = d.state.get("path");
			const bool walking = path.is_array() && path.size() > 0;
			const json::Value &sp = d.state.get("pos");
			if(win != m.winner){
				log_i(MODULE, "[KIT_CREATURES_8A] Entity %s: %s", cs(itos(e.id)),
						win.empty() ? "no move proposed" : cs(win+"'s move wins"));
				m.winner = win;
				m.pathed_us = 0;
			}
			if(!g || !pos_ok(sp)){
				if(walking)
					d.state.set("path", json::array());
				m.walking = false;
				continue;
			}
			const json::Value &tv = g->get("to");
			const double to[3] = {tv.at(0u).as_number(), tv.at(1u).as_number(),
					tv.at(2u).as_number()};
			const double range = num(*g, "range", 0, 0, 64);
			const double feet[3] = {sp.at(0u).as_number(), sp.at(1u).as_number(),
					sp.at(2u).as_number()};
			auto flat = [](const double a[3], const double b[3]){
				return std::sqrt((a[0] - b[0]) * (a[0] - b[0]) + (a[2] - b[2]) * (a[2] - b[2]));
			};
			if(m.walking && !walking){
				const bool there = flat(feet, to) <= range + 0.75;
				m.arrived = there;
				log_i(MODULE, "[KIT_CREATURES_8A] Entity %s stopped at (%.2f, %.2f, %.2f)%s",
						cs(itos(e.id)), feet[0], feet[1], feet[2],
						there ? ": arrived" : ", short of its goal");
				// (its log too: where it stops, for its builders)
				char at[96];
				snprintf(at, sizeof at, "stopped at (%.2f, %.2f, %.2f)%s", feet[0],
						feet[1], feet[2], there ? ": arrived" : ", short of its goal");
				add_log(e.id, at);
			}
			m.walking = walking;
			bool again = !m.pathed_us || m.gen != d.gen;
			// ([KIT_RTS] (4z37zzo) a cell on counts: a digger's next slice)
			if(!again && flat(to, m.goal) > 0.9 && now - m.pathed_us > 500000)
				again = true;
			if(!again && !walking && !m.arrived && now - m.pathed_us > 1000000)
				again = true;
			if(!again || nodes >= PATH_NODES_TICK)
				continue;
			// The search: from its feet's cell towards the goal's, PATH_REACH at most
			const double jh = num(d.params, "jump_height", 1.25, 0, 10);
			creatures::Body b;
			b.half = num(d.params, "width", 0.8, 0.1, 3) > 1.05 ? 1 : 0;
			b.h = std::max(1, (int)std::ceil(num(d.params, "height", 0.9, 0.1, 4) - 0.01));
			b.jump = (int)std::floor(jh + 0.25);
			b.drop = 3;
			const creatures::Cell from = {{(int)std::floor(feet[0] + 0.5),
					(int)std::floor(feet[1] + 0.51), (int)std::floor(feet[2] + 0.5)}};
			creatures::Cell goal = {{(int)std::floor(to[0] + 0.5), (int)std::floor(to[1] + 0.5),
					(int)std::floor(to[2] + 0.5)}};
			const double gd = std::sqrt((double)(goal[0] - from[0]) * (goal[0] - from[0]) +
					(double)(goal[2] - from[2]) * (goal[2] - from[2]));
			if(gd > PATH_REACH)
				for(int k : {0, 2})
					goal[k] = from[k] + (int)std::round((goal[k] - from[k]) * PATH_REACH / gd);
			goal[1] = std::max(from[1] - 16, std::min(from[1] + 16, goal[1]));
			creatures::Grid grid;
			grid.x0 = std::min(from[0], goal[0]) - 10;
			grid.z0 = std::min(from[2], goal[2]) - 10;
			grid.y0 = std::min(from[1], goal[1]) - 6;
			grid.nx = std::abs(goal[0] - from[0]) + 21;
			grid.nz = std::abs(goal[2] - from[2]) + 21;
			grid.ny = std::abs(goal[1] - from[1]) + 12 + b.h;
			read_grid(scene_of(e), grid, e.id);
			std::vector<creatures::Cell> cells;
			int expanded = 0;
			const creatures::Cell start = creatures::ground_of(grid, b, from);
			const bool got = creatures::find_path(grid, b, start, goal, range,
					PATH_NODES_ONE, cells, expanded);
			nodes += expanded;
			json::Value wps = json::array();
			for(const creatures::Cell &c : creatures::corners(start, cells)){
				if(wps.size() >= PATH_WAYPOINTS)
					break;
				json::Value p = json::array();
				p.append((double)c[0]);
				p.append(c[1] - 0.5);
				p.append((double)c[2]);
				wps.append(p);
			}
			d.state.set("path", wps);
			d.state.set("speed_k", num(*g, "speed", 1, 0.1, 3));
			m.walking = wps.size() > 0;
			m.arrived = !m.walking && got;
			m.pathed_us = now;
			m.gen = d.gen;
			for(int k = 0; k < 3; k++)
				m.goal[k] = to[k];
			log_i(MODULE, "[KIT_CREATURES_8A] Entity %s: %s's way to (%.1f, %.1f, %.1f): "
					"%u waypoints, %d nodes%s", cs(itos(e.id)), cs(win), to[0], to[1], to[2],
					wps.size(), expanded, got ? "" : " (towards it)");
		}
		return budget * nodes / PATH_NODES_TICK;
	}

	void Module::native_path(Drive &d, const Entity &e, int n, double dt,
			const sv_<NativeUnit> &units)
	{
		static constexpr double PI = 3.14159265358979323846;
		json::Value &st = d.state;
		const json::Value &pv = st.get("pos");
		if(!pos_ok(pv))
			return;
		double p[3] = {pv.at(0u).as_number(), pv.at(1u).as_number(), pv.at(2u).as_number()};
		double v[3] = {0, 0, 0};
		const json::Value &vv = st.get("vel");
		for(unsigned k = 0; k < 3 && vv.is_array() && k < vv.size(); k++)
			if(vv.at(k).is_number() && std::isfinite(vv.at(k).as_number()))
				v[k] = vv.at(k).as_number();
		const double r = num(d.params, "width", 0.8, 0.1, 3) / 2,
				h = num(d.params, "height", 0.9, 0.1, 4),
				speed = num(d.params, "speed", 3, 0, 20) * num(st, "speed_k", 1, 0.1, 3),
				acc = num(d.params, "acceleration", 30, 1, 500),
				g = num(d.params, "gravity", 20, 0, 100),
				jump_v = std::sqrt(2 * g * num(d.params, "jump_height", 1.25, 0, 4));
		bool ground = st.get("ground").is_true();
		double yaw = row_num(st, "yaw");
		std::vector<std::array<double, 3>> path;
		const json::Value &pa = st.get("path");
		for(unsigned i = 0; pa.is_array() && i < pa.size(); i++)
			if(pos_ok(pa.at(i)) && pa.at(i).size() == 3)
				path.push_back({{pa.at(i).at(0u).as_number(), pa.at(i).at(1u).as_number(),
						pa.at(i).at(2u).as_number()}});
		const size_t path_n = path.size();
		// The cells round it: again past NEAR_US or 3 cells from their edge
		creatures::Grid &gr = d.near;
		const int cx = (int)std::floor(p[0] + 0.5), cy = (int)std::floor(p[1] + 0.5),
				cz = (int)std::floor(p[2] + 0.5);
		const int64_t now = now_us();
		if(!d.near_us || now - d.near_us > NEAR_US || cx < gr.x0 + 3 || cz < gr.z0 + 3 ||
				cx >= gr.x0 + gr.nx - 3 || cz >= gr.z0 + gr.nz - 3 || cy < gr.y0 + 3 ||
				cy + h + 3 >= gr.y0 + gr.ny){
			gr.x0 = cx - 8, gr.z0 = cz - 8, gr.y0 = cy - 5;
			gr.nx = gr.nz = 17;
			gr.ny = (int)std::ceil(h) + 11;
			read_grid(scene_of(e), gr, e.id);
			d.near_us = now;
		}
		// Its body at (x, y, z) in a cell that is not air (unknown: not loaded)
		auto blocked = [&](double x, double y, double z){
			const double E = 1e-4;
			for(int yy = (int)std::floor(y + 0.5 + E); yy <= (int)std::floor(y + h + 0.5 - E); yy++)
			for(int zz = (int)std::floor(z - r + 0.5 + E); zz <= (int)std::floor(z + r + 0.5 - E); zz++)
			for(int xx = (int)std::floor(x - r + 0.5 + E); xx <= (int)std::floor(x + r + 0.5 - E); xx++)
				if(gr.at(xx, yy, zz) != creatures::AIR)
					return true;
			return false;
		};
		for(int s = 0; s < n; s++){
			// Its way: kit/creature_walker's
			double wx = 0, wz = 0;
			bool jump = false;
			while(!path.empty()){
				const std::array<double, 3> &q = path.front();
				const double dx = q[0] - p[0], dz = q[2] - p[2];
				const double dd = std::sqrt(dx * dx + dz * dz);
				if(dd < 0.3 && p[1] > q[1] - 0.3){
					path.erase(path.begin());
					continue;
				}
				double sp = speed;
				if(path.size() == 1 && dd < sp * 0.25)
					sp = dd * 4;
				wx = dx / dd * sp, wz = dz / dd * sp;
				jump = q[1] > p[1] + 0.3 && dd < 1.5 && ground;
				yaw = std::fmod(std::atan2(dx, dz) * 180 / PI + 360, 360);
				break;
			}
			// Up to that at its acceleration
			const double ax = wx - v[0], az = wz - v[2], al = std::sqrt(ax * ax + az * az);
			const double f = al > acc * dt ? acc * dt / al : 1;
			v[0] += ax * f, v[2] += az * f;
			if(jump)
				v[1] = jump_v;
			v[1] = std::max(-50.0, v[1] - g * dt);
			// Out of the others' bodies, half the overlap a step (they do the rest)
			double push[2] = {0, 0};
			for(const NativeUnit &u : units){
				if(u.id == e.id || u.p[1] > p[1] + h || u.p[1] + u.h < p[1])
					continue;
				const double dx = p[0] - u.p[0], dz = p[2] - u.p[2], m = r + u.r;
				const double d2 = dx * dx + dz * dz;
				if(d2 >= m * m)
					continue;
				const double dl = std::sqrt(d2);
				const double o = (m - dl) * 0.5;
				if(dl > 1e-6)
					push[0] += dx / dl * o, push[1] += dz / dl * o;
				else
					push[0] += (e.id < u.id ? o : -o); // (on the same spot: apart along x)
			}
			// Along x, then z, stopped by a cell (a step up is a cell: a jump)
			for(int k : {0, 2}){
				const double to = p[k] + v[k] * dt + push[k / 2];
				double q[3] = {p[0], p[1], p[2]};
				q[k] = to;
				if(!blocked(q[0], q[1], q[2]))
					p[k] = to;
				else
					v[k] = 0;
			}
			// Along y: landing on a cell's top, a head against one
			const double ty = p[1] + v[1] * dt;
			if(!blocked(p[0], ty, p[2]))
				p[1] = ty;
			else if(v[1] < 0){
				const double top = std::floor(ty + 0.5) + 0.5;
				if(top > ty && top <= p[1] + 1e-6 && !blocked(p[0], top, p[2]))
					p[1] = top;
				v[1] = 0;
			} else
				v[1] = 0;
			ground = v[1] <= 0 && blocked(p[0], p[1] - 0.02, p[2]);
		}
		st.set("pos", point(p));
		st.set("vel", point(v));
		st.set("yaw", yaw);
		st.set("ground", ground);
		if(path.size() != path_n){
			json::Value np = json::array();
			for(const std::array<double, 3> &q : path)
				np.append(point(q.data()));
			st.set("path", np);
		}
	}

	// c:propose_move's goal checked: {to = {x, y, z}, range, speed}; false: taken back
	void Module::propose_fx(const Entity &e, const ss_ &type, const json::Value &g)
	{
		Mind &m = m_minds[e.id];
		if(!g.is_object()){
			m.props.erase(type);
			return;
		}
		const json::Value &to = g.get("to");
		if(!pos_ok(to) || to.size() != 3){
			log_w(MODULE, "Entity %s's %s: propose_move: to is {x, y, z}", cs(itos(e.id)),
					cs(type));
			return;
		}
		m.props[type] = g;
	}

	void Module::index_build()
	{
		const int64_t t = interface::os::time_us();
		if(t - m_index_us < 50000)
			return;
		m_index_us = t;
		m_index_items.clear();
		m_index.clear();
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos)
				continue;
			Indexed it;
			it.id = e.id;
			world_of(e, it.w);
			it.scene = scene_of(e);
			m_index[std::make_pair((int)std::floor(it.w[0] / INDEX_CELL),
					(int)std::floor(it.w[2] / INDEX_CELL))].push_back(m_index_items.size());
			m_index_items.push_back(it);
		}
	}
	// What is within range of e, the nearest first (16 at most): {id, pos, dist,
	// player, name, alive, types; sight: nothing solid between its eye and their
	// middle, for a type that says sight}
	json::Value Module::nearby_of(const Entity &e, double range, bool sight)
	{
		index_build();
		double w[3];
		world_of(e, w);
		const main_context::SceneReference ref = scene_of(e);
		sv_<std::pair<double, size_t>> found;
		const int r = (int)std::ceil(range / INDEX_CELL);
		const int cx = (int)std::floor(w[0] / INDEX_CELL), cz = (int)std::floor(w[2] / INDEX_CELL);
		for(int x = cx - r; x <= cx + r; x++)
		for(int z = cz - r; z <= cz + r; z++){
			auto it = m_index.find(std::make_pair(x, z));
			if(it == m_index.end())
				continue;
			for(size_t i : it->second){
				const Indexed &n = m_index_items[i];
				const double d = std::sqrt((n.w[0] - w[0]) * (n.w[0] - w[0]) +
						(n.w[1] - w[1]) * (n.w[1] - w[1]) + (n.w[2] - w[2]) * (n.w[2] - w[2]));
				if(n.id != e.id && n.scene == ref && d <= range)
					found.push_back(std::make_pair(d, i));
			}
		}
		std::sort(found.begin(), found.end());
		json::Value out = json::array();
		for(size_t k = 0; k < found.size() && k < 16; k++){
			const Indexed &n = m_index_items[found[k].second];
			auto ei = m_entities.find(n.id);
			if(ei == m_entities.end())
				continue;
			const Entity &t = ei->second;
			json::Value j = json::object();
			j.set("id", (int64_t)n.id);
			j.set("pos", point(n.w));
			j.set("dist", found[k].first);
			json::Value types = json::array();
			for(const Instance &in : t.comps)
				types.append(in.type);
			j.set("types", types);
			if(t.kind == "player"){
				j.set("player", true);
				j.set("name", t.name);
				j.set("alive", player_alive(t));
			}
			if(sight){
				const double eye[3] = {w[0], w[1] + 0.3, w[2]};
				const double mid[3] = {n.w[0], n.w[1] + (t.kind == "player" ? 0.9 : 0),
						n.w[2]};
				j.set("sight", ref && in_sight(ref, eye, mid));
			}
			out.append(j);
		}
		return out;
	}

	// [KIT_SPAWN_RULE] For a type with `spawn_spots = true` (kit/spawn_rule):
	// spots = {{x, y, z}...}, at most one a player of its scene (here, alive), a
	// cell's middle on a solid voxel with two free over it, radius / 2 to
	// radius from them across, 8 up to 16 down: the voxel one of `on_voxels` (names,
	// "," or " " between; none: any), the sky light in the cell over it within
	// light_min...light_max (the World's sky light off: 15), none of the kind
	// (copies of its prefab; apart_any: any creature) within `apart` m, nor
	// another spot; and far = {id...}, its copies with no such player within
	// `despawn` m (0: never).
	// simplified: a dozen random tries a player a call; no block light (the
	// voxels' own), no free objects' decks; the kind by the prefab only
	void Module::spawn_spots_lit(const Entity &e, const Instance &in, size_t ci,
			ss_ &o)
	{
		static std::mt19937 rng(std::random_device{}());
		std::uniform_real_distribution<double> u(0, 1);
		const json::Value &p = in.params;
		const ss_ prefab = jstr(p, "prefab");
		const double radius = num(p, "radius", 24, 4, 64);
		const double apart = num(p, "apart", 0, 0, 128);
		const double despawn = num(p, "despawn", 0, 0, 512);
		const int lmin = (int)num(p, "light_min", 0, 0, 15);
		const int lmax = (int)num(p, "light_max", 15, 0, 15);
		const bool any = p.get("apart_any").is_true();
		std::set<ss_> on;
		{
			ss_ s = jstr(p, "on_voxels");
			for(char &ch : s)
				if(ch == ',')
					ch = ' ';
			std::istringstream is(s);
			for(ss_ w; is >> w; )
				on.insert(w);
		}
		const main_context::SceneReference ref = scene_of(e);
		typedef std::array<double, 3> P;
		sv_<P> players, kind;
		json::Value far = json::array(), spots = json::array();
		for(auto &pl : m_players){
			auto it = m_entities.find(pl.second);
			if(it == m_entities.end() || !peer_of_player(pl.second) ||
					!player_alive(it->second) || scene_of(it->second) != ref)
				continue;
			P w;
			world_of(it->second, w.data());
			players.push_back(w);
		}
		for(auto &mp : m_entities){
			const Entity &m = mp.second;
			if(!m.has_pos || scene_of(m) != ref)
				continue;
			const bool mine = made_head(m, e.id, ci);
			auto di = m_drives.find(m.id);
			const bool of_kind = any ? di != m_drives.end() && di->second.creature :
					(mine || (m.made && !prefab.empty() &&
					jstr(m.prefab, "of") == prefab));
			if(!of_kind && !mine)
				continue;
			P w;
			world_of(m, w.data());
			if(of_kind)
				kind.push_back(w);
			if(!mine || despawn <= 0)
				continue;
			bool near = false;
			for(const P &q : players)
				near = near || (w[0] - q[0]) * (w[0] - q[0]) + (w[2] - q[2]) *
						(w[2] - q[2]) + (w[1] - q[1]) * (w[1] - q[1]) <= despawn * despawn;
			if(!near)
				far.append((int64_t)m.id);
		}
		World *wd = world_at(ref);
		const bool sky = wd && wd->sky;
		auto spaced = [&](const P &s){
			for(const P &k : kind)
				if((s[0] - k[0]) * (s[0] - k[0]) + (s[1] - k[1]) * (s[1] - k[1]) +
						(s[2] - k[2]) * (s[2] - k[2]) < apart * apart)
					return false;
			return true;
		};
		if(ref && !players.empty())
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
			// (0: not loaded, 1: free, 2: solid)
			auto cell = [&](int x, int y, int z, ss_ *name, int *light){
				const pv::Vector3DInt32 q(x, y, z);
				if(!loaded(w, q))
					return 0;
				const uint32_t word = w->get_voxel(q, true).data;
				const interface::VoxelDefinition *d =
						w->get_voxel_reg()->get(f.id.get(word));
				if(light)
					*light = !sky ? 15 : f.light_sky.bound() ?
							(int)f.light_sky.get(word) : 0;
				if(!d || d->name.block_name.empty())
					return 0; // (a section not generated yet)
				if(name)
					*name = d->name.block_name;
				return d->physically_solid ? 2 : 1;
			};
			for(const P &pp : players){
				for(int t = 0; t < 12; t++){
					const double a = u(rng) * 2 * 3.14159265358979323846;
					const double r = radius * (0.5 + 0.5 * u(rng));
					// (cells centred on whole numbers, as cell_of())
					const int x = (int)std::floor(pp[0] + std::sin(a) * r + 0.5);
					const int z = (int)std::floor(pp[2] + std::cos(a) * r + 0.5);
					const int y0 = (int)std::floor(pp[1] + 0.5);
					int above = 0, light = 0;
					bool found = false;
					for(int y = y0 + 8; y >= y0 - 16 && !found; y--){
						ss_ name;
						int l = 0;
						const int c = cell(x, y, z, &name, &l);
						if(c == 0){
							above = 0;
							continue;
						}
						if(c == 1){
							light = l; // (the one over the ground, at the end)
							above++;
							continue;
						}
						if(above >= 2 && (on.empty() || on.count(name)) &&
								light >= lmin && light <= lmax){
							const P s = {{(double)x, (double)y + 1, (double)z}};
							// (too near one: not the cave under it either)
							if(!spaced(s))
								break;
							kind.push_back(s);
							json::Value j = json::array();
							for(double v : s)
								j.append(v);
							spots.append(j);
							found = true;
						}
						// (a floor that does not do: on down, a cave's under it)
						above = 0;
					}
					if(found)
						break;
				}
			}
		});
		o += ",spots=";
		lua_lit(spots, o);
		o += ",far=";
		lua_lit(far, o);
	}

	// For a type with `creature = true`: its entity's senses' target ({id, pos,
	// dist, player}), its health's share and whether it walks a way now
	void Module::creature_lit(const Entity &e, ss_ &o)
	{
		double w[3];
		world_of(e, w);
		for(const Instance &in : e.comps){
			if(m_types[in.type].decl.get("senses").is_true()){
				const json::Value &tv = in.state.get("target");
				auto ti = tv.is_number() ? m_entities.find((uint64_t)tv.as_number()) :
						m_entities.end();
				if(ti != m_entities.end() && ti->second.has_pos){
					double tw[3];
					world_of(ti->second, tw);
					json::Value j = json::object();
					j.set("id", (int64_t)ti->first);
					j.set("pos", point(tw));
					j.set("dist", std::sqrt((tw[0] - w[0]) * (tw[0] - w[0]) +
							(tw[1] - w[1]) * (tw[1] - w[1]) + (tw[2] - w[2]) * (tw[2] - w[2])));
					j.set("player", ti->second.kind == "player");
					o += ",target=";
					lua_lit(j, o);
				}
			}
			if(m_types[in.type].health){
				const double hp = row_num(in.state, "hp"), mx = row_num(in.state, "max");
				if(mx > 0){
					o += ",health=";
					lua_lit(json::Value(hp / mx), o);
				}
			}
		}
		auto di = m_drives.find(e.id);
		if(di != m_drives.end()){
			const json::Value &p = di->second.state.get("path");
			if(p.is_array() && p.size())
				o += ",moving=true";
		}
	}

	// ---- [KIT_GUIDE_BOTS] Bots (kit_plan 4z7): an entity with a type saying
	// `bot = true` (kit/bot) on a creature movement. [KIT_GUIDE_BOTS_2] A bot
	// is a player whose input is a brain, not a client: "bot:<id>" where a
	// player is "player:<id>", c.player its id in its runs, in c.players
	// (`bot` true), in zones, teams, queues, sessions, carrying (c:attach),
	// health (Kit's player types put on it as it is made) and inventory. It
	// has no peer and no account: not in m_players, so nothing remembers it
	// (player_state, user_db), it has no edit or admin rights, publishes
	// nothing and has no chat name; what is sent to a player's client is
	// sent to no one for it.
	const Instance *Module::bot_comp(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(m_types[in.type].decl.get("bot").is_true())
				return &in;
		return nullptr;
	}

	// The bot a `by` names ("bot:<id>"), or none
	const Entity *Module::bot_of(const ss_ &by)
	{
		if(by.compare(0, 4, "bot:") != 0)
			return nullptr;
		auto it = m_entities.find(strtoull(by.c_str() + 4, nullptr, 10));
		return it != m_entities.end() && is_bot(it->second) ? &it->second : nullptr;
	}

	// [KIT_GUIDE_BOTS_2] The player or bot a `by` is (0: neither)
	uint64_t Module::actor_id(const ss_ &by)
	{
		if(const uint64_t pid = player_id(by))
			return pid;
		const Entity *b = bot_of(by);
		return b ? b->id : 0;
	}

	// Kit's player types (kit/inventory, kit/equipment, kit/health...) on a
	// bot that has not got them: as a player's entity carries them
	void Module::bot_player_types(Entity &e)
	{
		if(!is_bot(e))
			return;
		for(const ss_ &t : m_player_types){
			bool has = false;
			for(const Instance &in : e.comps)
				has = has || in.type == t;
			if(has)
				continue;
			Instance in;
			in.type = t;
			fresh(in);
			e.comps.push_back(in);
		}
	}

	// [KIT_BOT_DRIVE] A driving bot's movement (its kit/bot's `drive`): its
	// scene's players' (kit/controls'), "" for none or a bot that walks
	ss_ Module::bot_car(const Entity &e, const ss_ &scene)
	{
		const Instance *in = bot_comp(e);
		if(!in || !in->params.get("drive").is_true() || scene_holds(scene))
			return "";
		const ss_ t = jstr(controls_params(scene), "movement", "kit/walker");
		return is_movement(t) ? t : "";
	}

	// A bot put at a world place (yaw: NAN keeps its own), its walk begun
	// again from there
	void Module::bot_put(uint64_t id, const double w[3], double yaw)
	{
		auto it = m_entities.find(id);
		if(it == m_entities.end() || !it->second.has_pos)
			return;
		Entity &e = it->second;
		double l[3];
		to_local(e.parent, w, l);
		for(int k = 0; k < 3; k++)
			e.pos[k] = l[k];
		if(std::isfinite(yaw))
			e.yaw = yaw;
		m_drives.erase(id);
		// [KIT_GUIDE_STATIONS] out of its seat
		m_bot_seats.erase(id);
		m_runtime_dirty = true;
		place_nodes(id);
	}

	// The entity a bot carries (c:attach'd to it; 0: none)
	uint64_t Module::bot_carries(uint64_t bot)
	{
		for(auto &a : m_attached)
			if(a.second.player == bot)
				return a.first;
		return 0;
	}

	// The team the region at an entity's place is of (0: none)
	uint64_t Module::region_team(const Entity &at)
	{
		ss_ scene;
		double w[3];
		if(!scene_of(at, &scene))
			return 0;
		world_of(at, w);
		const pv::Vector3DInt32 c = cell_of(w);
		const Entity *on = nullptr;
		return region_at(scene, c.getX(), c.getY(), c.getZ(), &on) && on ?
				team_over(*on) : 0;
	}

	// [KIT_GUIDE_BOTS_2] A goal's target as an actor (a player or a bot at w)
	// has it: `pick` "entity" its `target` (followed as it moves), "own_team"
	// the actor's team, "their_team" the nearest other team of its scene
	const Entity *Module::goal_target(const Entity &g, const Instance &in,
			uint64_t actor, const double w[3])
	{
		const ss_ pick = jstr(in.params, "pick", "entity");
		// [KIT_GOAL_PRIORITIES] "nearest_item": the nearest kit/pickup of an
		// item with the tag `item_tag`; "nearest_opponent": the nearest
		// player or bot of another team (none: of none), alive.
		// [KIT_GUIDE_STATIONS] "nearest_health": the nearest thing a hit hurts
		// (kit/health, hp left) that is no player or bot (a mine, a target)
		if(pick == "nearest_item" || pick == "nearest_opponent" ||
				pick == "nearest_health"){
			const ss_ tag = jstr(in.params, "item_tag");
			const uint64_t own = team_of_player(actor);
			ss_ scene, ts;
			scene_of(g, &scene);
			const Entity *best = nullptr;
			double bd = 0;
			auto consider = [&](const Entity &t, const double tw[3]){
				const double d = (tw[0] - w[0]) * (tw[0] - w[0]) +
						(tw[2] - w[2]) * (tw[2] - w[2]);
				if(!best || d < bd)
					best = &t, bd = d;
			};
			auto opponent = [&](uint64_t id){
				return id != actor && !out_of_play(id) && !(own && in_team(id, own));
			};
			// (a player's place is their peer's)
			if(pick == "nearest_opponent")
				for(auto &pp : m_peers){
					auto pe = m_entities.find(pp.second.player);
					if(pp.second.player && pp.second.scene == scene &&
							pe != m_entities.end() && opponent(pp.second.player))
						consider(pe->second, pp.second.pos);
				}
			for(auto &p : m_entities){
				const Entity &t = p.second;
				if(!t.has_pos || t.id == actor || !scene_of(t, &ts) || ts != scene)
					continue;
				bool ok = false;
				if(pick == "nearest_item"){
					for(const Instance &ti : t.comps)
						ok = ok || (ti.type == "kit/pickup" && ti.disabled.empty() &&
								item_tagged(jstr(ti.params, "item"), tag));
				} else if(pick == "nearest_health"){
					for(const Instance &ti : t.comps)
						ok = ok || (ti.type == "kit/health" && ti.disabled.empty() &&
								t.kind != "player" && !is_bot(t) &&
								row_num(ti.state, "hp") > 0);
				} else {
					ok = is_bot(t) && opponent(t.id);
				}
				double tw[3];
				world_of(t, tw);
				if(ok)
					consider(t, tw);
			}
			return best;
		}
		if(pick == "own_team" || pick == "their_team"){
			const uint64_t own = team_of_player(actor);
			if(pick == "own_team"){
				auto it = m_entities.find(own);
				return own && it != m_entities.end() && it->second.has_pos ?
						&it->second : nullptr;
			}
			ss_ scene, ts;
			scene_of(g, &scene);
			const Entity *best = nullptr;
			double bd = 0;
			for(auto &p : m_entities){
				const Entity &t = p.second;
				bool team = false;
				for(const Instance &ti : t.comps)
					team = team || (m_types[ti.type].team && ti.disabled.empty());
				if(!team || !t.has_pos || t.id == own || !scene_of(t, &ts) ||
						ts != scene)
					continue;
				double tw[3];
				world_of(t, tw);
				const double d = (tw[0] - w[0]) * (tw[0] - w[0]) +
						(tw[2] - w[2]) * (tw[2] - w[2]);
				if(!best || d < bd)
					best = &t, bd = d;
			}
			return best;
		}
		const json::Value &rv = in.params.get("target");
		auto ti = rv.is_number() && rv.as_number() >= 2 ?
				m_entities.find((uint64_t)rv.as_number()) : m_entities.end();
		return ti != m_entities.end() && ti->second.has_pos ? &ti->second : nullptr;
	}

	// Whether an entity takes a use by a player or bot now: its type's
	// use_when state (a flag while it can be taken); none declared: always.
	// [KIT_USE_WHEN_PLAYER] a per_player one: their own, not false (none
	// yet: usable, as the client's pointer has it)
	bool Module::usable_now(const Entity &t, const Entity &who)
	{
		for(const Instance &in : t.comps){
			const json::Value &uw = m_types[in.type].decl.get("use_when");
			if(!uw.is_string() || !in.disabled.empty())
				continue;
			const json::Value &v = in.state.get(uw.as_string());
			if(m_types[in.type].per_player.count(uw.as_string()))
				return !v.is_object() || !v.get((is_bot(who) ? "bot:" :
						"player:")+itos(who.id)).is_false();
			return v.is_true();
		}
		return true;
	}

	// [KIT_GOAL_PRIORITIES] Whether an item type has a tag (its sheet's tags)
	bool Module::item_tagged(const ss_ &item, const ss_ &tag)
	{
		auto it = m_item_types.find(item);
		if(it == m_item_types.end())
			return false;
		const json::Value &tags = it->second.get("tags");
		for(unsigned i = 0; i < tags.size(); i++)
			if(tags.at(i).is_string() && tags.at(i).as_string() == tag)
				return true;
		return false;
	}

	// A goal's when_holding for a player or a bot: "" always; "none" no
	// item tagged "weapon"; else an item with that tag. A player holds what
	// is in their hands, a bot all it has (no hands to choose with). item:
	// the one that has it (a bot's first by name)
	bool Module::holds(uint64_t actor, const ss_ &when, ss_ *item)
	{
		if(when.empty())
			return true;
		const ss_ tag = when == "none" ? ss_("weapon") : when;
		ss_ got;
		auto ei = m_entities.find(actor);
		if(ei != m_entities.end() && is_bot(ei->second)){
			const Instance *inv = own_inventory(actor);
			const json::Value &items = inv ? inv->state.get("items") : json::Value();
			if(items.is_object())
				for(json::Iterator it(items); it && got.empty(); ++it)
					if((*it).is_number() && (*it).as_number() >= 1 &&
							item_tagged(it.key(), tag))
						got = it.key();
		} else {
			const ss_ h = hands_of(actor);
			if(!h.empty() && item_tagged(h, tag))
				got = h;
		}
		if(item)
			*item = got;
		return when == "none" ? got.empty() : !got.empty();
	}

	// Where a goal's target is: a player's entity at their peer's place
	// (Peer::pos, the feet + 0.5), anything else its own
	void Module::place_of(const Entity &t, double w[3])
	{
		const size_t pr = t.kind == "player" ? peer_of_player(t.id) : 0;
		if(!pr){
			world_of(t, w);
			return;
		}
		for(int k = 0; k < 3; k++)
			w[k] = m_peers[pr].pos[k] - (k == 1 ? 0.5 : 0);
	}

	// [KIT_GUIDE_STATIONS] A reach or an attack goal's via as a station for a
	// bot: a seat on or under a steered vehicle whose movement declares a
	// `station` (movement = {station = "helm" | "gun"}): {seat, vehicle,
	// does, held (the bot in it), at (the seat), dist, board (on a free
	// object: taken from anywhere, bot_seat()), pos (the vehicle), yaw
	// (its facing, degrees from +z toward +x), elev (its facing over level,
	// degrees), pitch (the movement's own: up negative), speed (m/s, its last
	// batch's), params (the movement's); a gun's muzzle and life (a shot's
	// seconds)}. 1: one; 0: no station (the goal as without); -1: one held by
	// another
	int Module::station_lit(const Entity &bot, const Instance &in, json::Value &out)
	{
		const json::Value &rv = in.params.get("via");
		auto si = rv.is_number() && rv.as_number() >= 2 ?
				m_entities.find((uint64_t)rv.as_number()) : m_entities.end();
		if(si == m_entities.end() || !si->second.has_pos || !has_seat(si->second))
			return 0;
		const Entity *ve = vehicle_of(si->second);
		auto di = ve ? m_drives.find(ve->id) : m_drives.end();
		const Instance *mv = ve ? movement_on(*ve) : nullptr;
		const ss_ does = mv ? jstr(m_types[mv->type].decl.get("movement"), "station") :
				ss_();
		if(di == m_drives.end() || does.empty())
			return 0;
		if(!vehicle_holder(ve, bot.id).empty())
			return -1;
		auto bs = m_bot_seats.find(bot.id);
		double b[3], at[3], from[3], d[3];
		world_of(bot, b);
		world_of(si->second, at);
		muzzle_of(*ve, from, d);
		out = json::object();
		out.set("seat", (int64_t)si->first);
		out.set("vehicle", (int64_t)ve->id);
		out.set("does", does);
		out.set("held", bs != m_bot_seats.end() && vehicle_of(bs->second.seat) == ve);
		out.set("board", free_root_of(si->first) != 0);
		out.set("at", point(at));
		out.set("dist", std::sqrt((at[0] - b[0]) * (at[0] - b[0]) +
				(at[1] - b[1]) * (at[1] - b[1]) + (at[2] - b[2]) * (at[2] - b[2])));
		double w[3];
		world_of(*ve, w);
		out.set("pos", point(w));
		const double deg = 180 / 3.14159265358979323846;
		out.set("yaw", std::atan2(d[0], d[2]) * deg);
		out.set("elev", std::atan2(d[1], std::sqrt(d[0] * d[0] + d[2] * d[2])) * deg);
		out.set("pitch", row_num(di->second.state, "pitch"));
		out.set("speed", di->second.speed);
		out.set("params", di->second.params);
		if(does == "gun"){
			out.set("muzzle", point(from));
			out.set("life", SHOT_LIFE);
		}
		return 1;
	}

	// [KIT_BOT_DRIVE] A driving bot's ",body={pos, vel, yaw, top}" (its drive's
	// state, the world's; top its movement's speed) and ",path={points =
	// {{x, y, z}...}}": its kit/bot's `path`, else its scene's first kit/path
	// (by id), the points in the world; none: no path.
	// simplified: the path's turn about y only
	void Module::bot_path_lit(const Entity &e, const Drive &d, ss_ &o)
	{
		json::Value b = json::object();
		for(const char *k : {"pos", "vel", "yaw"})
			if(!d.state.get(k).is_undefined())
				b.set(k, d.state.get(k));
		b.set("top", row_num(d.params, "speed"));
		o += ",body=";
		lua_lit(b, o);
		const Instance *bc = bot_comp(e);
		const double want = bc ? row_num(bc->params, "path") : 0;
		ss_ scene, ps;
		scene_of(e, &scene);
		for(auto &p : m_entities){
			const Entity &pe = p.second;
			if(!pe.has_pos || (want > 0 && (double)p.first != want))
				continue;
			const Instance *pin = nullptr;
			for(const Instance &in : pe.comps)
				if(in.type == "kit/path" && in.disabled.empty())
					pin = &in;
			if(!pin || !scene_of(pe, &ps) || ps != scene)
				continue;
			const json::Value pts = params_of("kit/path", pin).get("points");
			double w[3];
			Turn q;
			world_of(pe, w, &q);
			o += ",path={points={";
			char buf[100];
			for(unsigned i = 0; pts.is_array() && i < pts.size(); i++){
				const json::Value &pt = pts.at(i);
				if(!pt.is_array() || pt.size() < 2 || !pt.at(0u).is_number() ||
						!pt.at(1u).is_number())
					continue;
				double v[3] = {pt.at(0u).as_number(), 0, pt.at(1u).as_number()};
				q.apply(v);
				snprintf(buf, sizeof buf, "{%.6g,%.6g,%.6g},", w[0] + v[0], w[1] + v[1],
						w[2] + v[2]);
				o += buf;
			}
			o += "}}";
			return;
		}
	}

	// c.goal: the bot's goal, of those in its scene active for it, not for
	// players only, that it can act on now the one of the highest `priority`
	// (ties: the first by id): {id, kind, text, target, via, carry, item,
	// damage, reach, cooldown, at (where to go: the box's middle on its
	// floor, the target's or the via's place), dist}. Acting on: one whose
	// when_holding it holds (holds()), and then a use whose target takes a
	// use now (and with except_own_zone lies outside its team's region); a
	// place_item while it carries something, or ([KIT_GOAL_PRIORITIES]) with
	// a when_holding tag, has an item of it; an attack with a target; reach
	// and signal always. item: the held item of when_holding, its sheet's
	// damage, reach and cooldown with it. [KIT_GUIDE_STATIONS] station: a
	// reach's or an attack's via as station_lit() has it (one held by another:
	// not acted on); seat: the seat it holds
	void Module::bot_goal_lit(const Entity &e, ss_ &o)
	{
		// [KIT_GUIDE_STATIONS] its seat (c.seat)
		auto bs = m_bot_seats.find(e.id);
		if(bs != m_bot_seats.end())
			o += ",seat="+itos(bs->second.seat);
		// [KIT_BOT_DRIVE] a driving bot: no goals, its body and its path
		auto di = m_drives.find(e.id);
		if(di != m_drives.end() && di->second.car)
			return bot_path_lit(e, di->second, o);
		const ss_ key = "bot:"+itos(e.id);
		ss_ scene, gs;
		scene_of(e, &scene);
		double w[3];
		world_of(e, w);
		const uint64_t carry = bot_carries(e.id);
		const uint64_t own_team = team_of_player(e.id);
		json::Value best;
		double best_p = 0;
		for(auto &p : m_entities){
			const Entity &g = p.second;
			if(!g.has_pos)
				continue;
			for(const Instance &in : g.comps){
				if(in.type != "kit/goal" || !in.disabled.empty() ||
						jstr(in.params, "audience") == "players")
					continue;
				const double pri = num(in.params, "priority", 0, -100, 100);
				if(best.is_object() && pri <= best_p)
					continue;
				// goal.lua's active(): its own, else everyone's
				bool shown = in.state.get("shown").is_true();
				const json::Value &own = in.state.get("own");
				const json::Value &mine = own.is_object() ? own.get(key) : json::Value();
				if(mine.is_object() && mine.get("shown").is_boolean())
					shown = mine.get("shown").is_true();
				if(!shown)
					continue;
				scene_of(g, &gs);
				if(gs != scene)
					continue;
				const ss_ when = jstr(in.params, "when_holding");
				ss_ item;
				if(!holds(e.id, when, &item))
					continue;
				const ss_ kind = jstr(in.params, "kind");
				// [KIT_AIRSHIPS_BOTS_2] its team's ship crewed: what to do now
				if(kind == "crew"){
					json::Value j;
					if(!crew_lit(e, g, w, j))
						continue;
					best = j;
					best_p = pri;
					continue;
				}
				const Entity *t = goal_target(g, in, e.id, w);
				if(kind == "use" && (!t || !usable_now(*t, e) ||
						(in.params.get("except_own_zone").is_true() && own_team &&
						region_team(*t) == own_team)))
					continue;
				const bool by_item = kind == "place_item" && !item.empty();
				if(kind == "place_item" && (!t || (!carry && !by_item)))
					continue;
				if(kind == "attack" && !t)
					continue;
				// [KIT_GUIDE_STATIONS] a reach or an attack through a station
				json::Value station;
				if((kind == "reach" || kind == "attack") && station_lit(e, in, station) < 0)
					continue;
				json::Value j = json::object();
				if(station.is_object())
					j.set("station", station);
				j.set("id", (int64_t)g.id);
				j.set("kind", kind);
				j.set("text", jstr(in.params, "text"));
				if(carry && !by_item)
					j.set("carry", (int64_t)carry);
				if(!item.empty()){
					j.set("item", item);
					const json::Value &sh = m_item_types[item];
					for(const char *k : {"damage", "reach", "cooldown"})
						j.set(k, sh.get(k).is_number() ? sh.get(k).as_number() : 0.0);
				}
				double at[3];
				if(kind == "reach" && !t){
					int n[3];
					extent(in.params.get("size"), n, MAX_EXTENT);
					Turn q;
					box_frame(g, at, q);
					double mid[3] = {(n[0] - 1) / 2.0, 0, (n[2] - 1) / 2.0};
					q.apply(mid);
					for(int k = 0; k < 3; k++)
						at[k] += mid[k];
				} else if(kind == "signal"){
					const json::Value &rv = in.params.get("via");
					auto ti = rv.is_number() ? m_entities.find((uint64_t)rv.as_number()) :
							m_entities.end();
					if(ti == m_entities.end() || !ti->second.has_pos || ti->first == 0){
						world_of(g, at);
					} else {
						world_of(ti->second, at);
						j.set("via", (int64_t)ti->first);
					}
				} else {
					if(t)
						place_of(*t, at);
					else
						world_of(g, at);
					if(t)
						j.set("target", (int64_t)t->id);
				}
				j.set("at", point(at));
				j.set("dist", std::sqrt((at[0] - w[0]) * (at[0] - w[0]) +
						(at[1] - w[1]) * (at[1] - w[1]) + (at[2] - w[2]) * (at[2] - w[2])));
				best = j;
				best_p = pri;
			}
		}
		bot_foe_lit(e, w, scene, best);
		if(!best.is_object())
			return;
		o += ",goal=";
		lua_lit(best, o);
	}

	// [KIT_AIRSHIPS_BOTS_LEFTOVERS] A bot attacked in the last FOE_US (it or the
	// ship it crews hit, bot_attacked()): before any goal, an attack on its foe
	// (id -1, "fight back") through the gun of that ship if one is free.
	// [KIT_AIRSHIPS_BOTS_2] Hurt on foot (no ship): it walks to the foe and
	// hits them with its weapon (its first by name), else a hand; not while
	// seated, nor at a foe aboard a ship (out of reach).
	// simplified: the gun of the ship it was on, or its hands, no other
	// way (a ship's gun from the deck at a foe on foot is the upgrade)
	void Module::bot_foe_lit(const Entity &e, const double w[3], const ss_ &scene,
			json::Value &best)
	{
		auto fi = m_bot_foes.find(e.id);
		if(fi == m_bot_foes.end())
			return;
		const BotFoe f = fi->second;
		auto ti = m_entities.find(f.foe);
		ss_ ts;
		if(ti != m_entities.end() && ti->second.has_pos)
			scene_of(ti->second, &ts);
		if(now_us() - f.at_us > FOE_US || ts.empty() || ts != scene ||
				(f.ship && !m_entities.count(f.ship)) || !player_alive(ti->second)){
			log_i(MODULE, "%s stops fighting back", cs(bot_name(e)));
			m_bot_foes.erase(fi);
			return;
		}
		if(!f.ship){
			// [KIT_CTF_BOTS_FIX] nor while it carries something to place (a
			// flag): it carries it on, its foe after it
			if(m_bot_seats.count(e.id) || ship_of(f.foe) ||
					(jstr(best, "kind") == "place_item" && best.get("carry").is_number()))
				return;
			double at[3];
			place_of(ti->second, at);
			json::Value j = json::object();
			j.set("id", (int64_t)-1);
			j.set("kind", ss_("attack"));
			j.set("text", ss_("fight back"));
			j.set("target", (int64_t)f.foe);
			ss_ item;
			if(holds(e.id, "weapon", &item)){
				j.set("item", item);
				const json::Value &sh = m_item_types[item];
				for(const char *k : {"damage", "reach", "cooldown"})
					j.set(k, sh.get(k).is_number() ? sh.get(k).as_number() : 0.0);
			}
			j.set("at", point(at));
			j.set("dist", std::sqrt((at[0] - w[0]) * (at[0] - w[0]) +
					(at[1] - w[1]) * (at[1] - w[1]) + (at[2] - w[2]) * (at[2] - w[2])));
			best = j;
			return;
		}
		for(auto &p : m_entities){
			const Entity &s = p.second;
			if(!s.has_pos || !has_seat(s) || free_root_of(s.id) != f.ship)
				continue;
			Instance via;
			via.params.set("via", (int64_t)s.id);
			json::Value station;
			if(station_lit(e, via, station) < 1 || jstr(station, "does") != "gun")
				continue;
			double at[3];
			place_of(ti->second, at);
			// (a player's place is under its feet: its body's middle)
			if(ti->second.kind == "player")
				at[1] += 0.85;
			json::Value j = json::object();
			j.set("station", station);
			j.set("id", (int64_t)-1);
			j.set("kind", ss_("attack"));
			j.set("text", ss_("fight back"));
			j.set("target", (int64_t)f.foe);
			j.set("at", point(at));
			j.set("dist", std::sqrt((at[0] - w[0]) * (at[0] - w[0]) +
					(at[1] - w[1]) * (at[1] - w[1]) + (at[2] - w[2]) * (at[2] - w[2])));
			best = j;
			return;
		}
	}

	// Whether a player or a bot may build on a ship (its hull's `build`)
	bool Module::may_build(uint64_t who, const Entity &root)
	{
		const Instance *hull = hull_of(root);
		if(!hull)
			return false;
		const ss_ rule = jstr(hull->params, "build");
		const uint64_t owner = (uint64_t)std::max<int64_t>(0,
				json::jint(hull->state, "owner", 0));
		const uint64_t team = owner ? team_of_player(owner) : 0;
		return rule == "anyone" || (owner == who && (rule == "owner" || rule == "team")) ||
				(rule == "team" && team && in_team(who, team));
	}

	// Whether a prefab has a station of that kind (a part's turret: "gun")
	bool Module::prefab_station(const ss_ &name, const ss_ &does)
	{
		const json::Value *pf = prefab(name);
		const json::Value &es = pf ? pf->get("entities") : json::Value();
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &cs = es.at(i).get("components");
			for(unsigned k = 0; k < cs.size(); k++){
				auto ti = m_types.find(jstr(cs.at(k), "type"));
				if(ti != m_types.end() &&
						jstr(ti->second.decl.get("movement"), "station") == does)
					return true;
			}
		}
		return false;
	}

	bool Module::crew_lit(const Entity &bot, const Entity &g, const double w[3], json::Value &j)
	{
		const uint64_t team = team_of_player(bot.id);
		if(!team)
			return false;
		ss_ scene, ts;
		scene_of(bot, &scene);
		auto d2 = [](const double a[3], const double b[3]){
			return (a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]) +
					(a[2] - b[2]) * (a[2] - b[2]);
		};
		// The teams' places, for whose a shop is
		sv_<std::pair<uint64_t, std::array<double, 3>>> teams;
		for(auto &p : m_entities){
			bool is_team = false;
			for(const Instance &in : p.second.comps)
				is_team = is_team || (m_types[in.type].team && in.disabled.empty());
			if(!is_team || !p.second.has_pos || !scene_of(p.second, &ts) || ts != scene)
				continue;
			std::array<double, 3> tw;
			world_of(p.second, tw.data());
			teams.push_back({p.first, tw});
		}
		// The ships: its team's and the others'
		sv_<uint64_t> own, foes;
		for(auto &fo : m_free_objects){
			auto si = m_entities.find(fo.first);
			if(si == m_entities.end() || !si->second.has_pos ||
					!scene_of(si->second, &ts) || ts != scene)
				continue;
			const Instance *h = hull_of(si->second);
			const int64_t owner = h ? json::jint(h->state, "owner", 0) : 0;
			const uint64_t ot = owner > 0 ? team_of_player((uint64_t)owner) : 0;
			if(ot)
				(ot == team ? own : foes).push_back(fo.first);
		}
		const Instance *wl = wallet_of(bot.id);
		const int64_t money = wl ? json::jint(wl->state, "money", 0) : 0;
		const bool free = wl && wl->state.get("free").is_true();
		const ss_ part = wl ? jstr(wl->state, "part") : ss_();
		auto set_at = [&](const double at[3]){
			j.set("at", point(at));
			j.set("dist", std::sqrt(d2(at, w)));
		};
		auto use = [&](uint64_t id, const char *text, bool anywhere){
			j = json::object();
			j.set("id", (int64_t)g.id);
			j.set("kind", ss_("use"));
			j.set("text", ss_(text));
			j.set("target", (int64_t)id);
			double at[3];
			world_of(m_entities[id], at);
			set_at(at);
			// (a ship is boarded from anywhere, as bot_seat())
			if(anywhere)
				j.set("dist", 0.0);
			return true;
		};
		// Its team's shop of ships (gun false: the dearest it can pay) or of
		// guns (the cheapest); 0 none
		auto shop = [&](bool gun){
			uint64_t best = 0;
			double bp = 0;
			for(auto &p : m_entities){
				if(!p.second.has_pos || !scene_of(p.second, &ts) || ts != scene)
					continue;
				for(const Instance &in : p.second.comps){
					if(in.type != "kit/shop" || !in.disabled.empty() ||
							in.params.get("mount").is_true() != gun)
						continue;
					const double price = free ? 0 : num(in.params, "price", 20, 0, 100000);
					if(price > money || (gun && !prefab_station(jstr(in.params, "prefab"), "gun")))
						continue;
					double sw[3];
					world_of(p.second, sw);
					uint64_t near = 0;
					double nd = 0;
					for(auto &t : teams)
						if(!near || d2(t.second.data(), sw) < nd)
							near = t.first, nd = d2(t.second.data(), sw);
					if(near == team && (!best || (gun ? price < bp : price > bp)))
						best = p.first, bp = price;
				}
			}
			return best;
		};
		// The ship: the one it is seated on, else its team's nearest
		auto bs = m_bot_seats.find(bot.id);
		uint64_t ship = bs != m_bot_seats.end() ? free_root_of(bs->second.seat) : 0;
		if(std::find(own.begin(), own.end(), ship) == own.end())
			ship = 0;
		const bool kept = ship != 0;
		double bd = -1;
		for(uint64_t s : own){
			double o[3];
			world_of(m_entities[s], o);
			if(!kept && (bd < 0 || d2(o, w) < bd))
				ship = s, bd = d2(o, w);
		}
		double sw[3] = {0, 0, 0};
		if(ship)
			world_of(m_entities[ship], sw);
		if(!ship){
			const uint64_t sh = shop(false);
			return sh && use(sh, "buy a ship", false);
		}
		const Entity &se = m_entities[ship];
		const bool armable = may_build(bot.id, se);
		if(!part.empty() && armable)
			return use(ship, "put on the part", true);
		// Its stations: the helm, a gun (a free one first)
		json::Value helm, gun;
		int hr = 0, gr = 0;
		for(auto &p : m_entities){
			if(!p.second.has_pos || !has_seat(p.second) || free_root_of(p.first) != ship)
				continue;
			Instance via;
			via.params.set("via", (int64_t)p.first);
			json::Value st;
			const int r = station_lit(bot, via, st);
			const ss_ does = r > 0 ? jstr(st, "does") : ss_();
			if(r < 0){
				// (held by another: which it is, from the seat's vehicle)
				const Entity *ve = vehicle_of(p.second);
				const Instance *mv = ve ? movement_on(*ve) : nullptr;
				const ss_ d = mv ? jstr(m_types[mv->type].decl.get("movement"), "station") :
						ss_();
				if(d == "helm" && !hr)
					hr = -1;
				if(d == "gun" && !gr)
					gr = -1;
			} else if(does == "helm" && hr <= 0){
				helm = st, hr = 1;
			} else if(does == "gun" && gr <= 0){
				gun = st, gr = 1;
			}
		}
		if(!gr && armable){
			if(const uint64_t sh = shop(true))
				return use(sh, "buy a gun", false);
		}
		// The foe: the nearest other team's ship, else their team's place
		const Entity *foe = nullptr;
		double fd = 0;
		for(uint64_t s : foes){
			double o[3];
			world_of(m_entities[s], o);
			if(!foe || d2(o, sw) < fd)
				foe = &m_entities[s], fd = d2(o, sw);
		}
		double at[3] = {sw[0], sw[1], sw[2]};
		if(foe){
			world_of(*foe, at);
		} else {
			uint64_t near = 0;
			double nd = 0;
			for(auto &t : teams)
				if(t.first != team && (!near || d2(t.second.data(), sw) < nd))
					near = t.first, nd = d2(t.second.data(), sw), std::copy(t.second.begin(),
							t.second.end(), at);
		}
		const bool at_gun = gr > 0 && gun.get("held").is_true();
		const double range = CREW_RANGE * (at_gun ? 1.3 : 1);
		if(gr > 0 && (hr <= 0 || (foe && fd < range * range))){
			j = json::object();
			j.set("station", gun);
			j.set("id", (int64_t)g.id);
			j.set("kind", ss_("attack"));
			j.set("text", ss_("the gun"));
			if(foe)
				j.set("target", (int64_t)foe->id);
			else
				j.set("hold", true);
			set_at(at);
			return true;
		}
		if(hr > 0){
			j = json::object();
			j.set("station", helm);
			j.set("id", (int64_t)g.id);
			j.set("kind", ss_("reach"));
			j.set("text", ss_("the helm"));
			j.set("keep", CREW_KEEP);
			set_at(at);
			return true;
		}
		const uint64_t sh = shop(false);
		return sh && use(sh, "buy a ship", false);
	}

	// [KIT_AIRSHIPS_BOTS_2] A bot's part (its kit/wallet's, a shop's with mount)
	// put on a ship it may build on, from anywhere in its scene (as it boards):
	// on the empty cell over a voxel that is highest, then nearest the
	// middle across, then furthest along +z (a skiff's bow).
	// simplified: a fixed place, not one the bot chooses for a reason
	void Module::bot_mount(uint64_t bot, uint64_t id)
	{
		auto bi = m_entities.find(bot);
		auto ri = m_entities.find(id);
		Instance *wl = wallet_of(bot);
		const ss_ part = wl ? jstr(wl->state, "part") : ss_();
		if(bi == m_entities.end() || ri == m_entities.end() || part.empty())
			return;
		const ss_ name = bot_name(bi->second);
		ss_ why, scene, ss;
		scene_of(bi->second, &scene);
		scene_of(ri->second, &ss);
		OwnGrid *g = nullptr;
		if(ss != scene)
			why = "in another scene";
		else if(!may_build(bot, ri->second))
			why = "not its ship to build on";
		else
			g = own_of(ri->second, why);
		int best = -1;
		if(g){
			ship_mass(id, *g);
			const int S = OWN_SIDE, mid2 = g->lo[0] + g->hi[0];
			auto key = [&](int i){
				return std::make_tuple(i / S % S, -std::abs(2 * (i % S) - mid2), i / (S * S));
			};
			for(int i = S; i < S * S * S; i++)
				if(!g->v[i].id && g->v[i - S].id && !g->mounted_on.count(i) &&
						i / S % S && (best < 0 || key(i) > key(best)))
					best = i;
			if(best < 0)
				why = "no empty place on it";
		}
		if(best < 0 || !mount_part(ri->second, *g, best, part, "bot:"+itos(bot), why)){
			log_i(MODULE, "[KIT_AIRSHIPS_BOTS_2] %s's part %s on entity %s refused: %s",
					cs(name), cs(part), cs(itos(id)), cs(why));
			return;
		}
		wl->state.set("part", "");
		for(size_t k = 0; k < bi->second.comps.size(); k++)
			if(&bi->second.comps[k] == wl)
				replicate_state(bi->second, k, "part");
		log_i(MODULE, "%s puts %s on entity %s", cs(name), cs(part), cs(itos(id)));
	}

	// A bot's use of an entity: its usable parts' on_use and the world event
	// "use" (kit/goal's), as a player's (on_use_u) by "bot:<id>", within Kit's
	// use range (what it carries: anywhere). simplified: no who-may-use rule
	// (a region's, a part's own), no seat or chest; may_use() for a bot is
	// the upgrade
	void Module::bot_use(uint64_t bot, uint64_t id)
	{
		auto bi = m_entities.find(bot);
		auto it = m_entities.find(id);
		if(bi == m_entities.end() || it == m_entities.end() || !it->second.has_pos)
			return;
		ss_ scene, ts;
		scene_of(bi->second, &scene);
		scene_of(it->second, &ts);
		double a[3], b[3], d2 = 0;
		world_of(bi->second, a);
		world_of(it->second, b);
		for(int k = 0; k < 3; k++)
			d2 += (a[k] - b[k]) * (a[k] - b[k]);
		const ss_ name = bot_name(bi->second);
		// [KIT_GUIDE_STATIONS] a seat taken
		if(m_host.controls && has_seat(it->second))
			return bot_seat(bot, id);
		// [KIT_AIRSHIPS_BOTS_2] a ship part it holds put on a ship
		if(m_free_objects.count(id) && hull_of(it->second)){
			const Instance *wl = wallet_of(bot);
			if(wl && !jstr(wl->state, "part").empty())
				return bot_mount(bot, id);
		}
		if(ts != scene || (d2 > m_host.use_range * m_host.use_range &&
				bot_carries(bot) != id)){
			log_i(MODULE, "[KIT_GUIDE_BOTS] A use of entity %s by %s refused: %s",
					cs(itos(id)), cs(name), ts != scene ? "in another scene" : "out of range");
			return;
		}
		const ss_ by = "bot:"+itos(bot);
		bool any = false;
		const Entity &e = it->second;
		for(size_t i = 0; i < e.comps.size(); i++){
			if(!use_kind(e, e.comps[i]) || !m_types[e.comps[i].type].handlers.count("on_use"))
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
		if(!any){
			log_i(MODULE, "[KIT_GUIDE_BOTS] A use of entity %s by %s refused: "
					"nothing on it is usable", cs(itos(id)), cs(name));
			return;
		}
		log_i(MODULE, "Entity %s used by %s", cs(itos(id)), cs(name));
		json::Value ev = json::object();
		ev.set("kind", ss_("use"));
		ev.set("entity", (int64_t)id);
		fire_event(scene, ev, by);
	}

	void Module::bot_use_item(uint64_t bot, const ss_ &item)
	{
		auto bi = m_entities.find(bot);
		if(bi == m_entities.end() || !bi->second.has_pos)
			return;
		const ss_ name = bot_name(bi->second);
		auto ti = m_item_types.find(item);
		const Instance *inv = own_inventory(bot);
		const json::Value &n = inv ? inv->state.get("items").get(item.c_str()) :
				json::Value();
		const char *why = ti == m_item_types.end() || jstr(ti->second, "use") != "use" ?
				"not an item of use kind \"use\"" : !n.is_number() || n.as_number() < 1 ?
				"it has none" : !m_session.running ? "the server is Stopped" : nullptr;
		int64_t &at = m_bot_item_at[bot];
		if(!why && now_us() - at < 1000000)
			why = "too soon";
		if(why){
			log_i(MODULE, "[KIT_GOAL_PRIORITIES] %s's use of %s refused: %s", cs(name),
					cs(item), why);
			return;
		}
		at = now_us();
		ss_ scene;
		scene_of(bi->second, &scene);
		log_i(MODULE, "%s uses %s on entity 0", cs(name), cs(item));
		item_hooks_of(bot, "bot:"+itos(bot), scene, item, "use", json::Value((int64_t)0));
	}

	// ---- [KIT_GUIDE_STATIONS] A bot at a station: a seat (kit/seat) on or under
	// a steered vehicle, taken by its use as a player takes it; its inputs then
	// kit/bot's c:drive ({f, r, fire}), what the vehicle's movement does with a
	// holder's keys (kit/turret fires on fire); c:leave_seat(), a teleport or a
	// death take it out, back where it stood before it took the seat

	// The free object (a ship) an entity is under (0: none)
	uint64_t Module::free_root_of(uint64_t id)
	{
		for(auto pi = m_entities.find(id); pi != m_entities.end();
				pi = m_entities.find(pi->second.parent))
			if(m_free_objects.count(pi->first))
				return pi->first;
		return 0;
	}

	// [KIT_AIRSHIPS_BOTS_LEFTOVERS] Whether a player's or a bot's entity is
	// aboard a ship: in a seat under it, or (a player) on its deck
	bool Module::aboard(uint64_t id, uint64_t ship)
	{
		if(!ship)
			return false;
		auto bs = m_bot_seats.find(id);
		if(bs != m_bot_seats.end())
			return free_root_of(bs->second.seat) == ship;
		for(auto &p : m_peers){
			if(p.second.player != id)
				continue;
			if(p.second.frame && free_root_of(p.second.frame) == ship)
				return true;
			auto bi = m_bodies.find(p.first);
			return bi != m_bodies.end() && bi->second.seat &&
					free_root_of(bi->second.seat) == ship;
		}
		return false;
	}

	// [KIT_AIRSHIPS_BOTS_2] The ship a player or a bot is aboard (0: none),
	// as aboard() has it
	uint64_t Module::ship_of(uint64_t id)
	{
		auto bs = m_bot_seats.find(id);
		if(bs != m_bot_seats.end())
			return free_root_of(bs->second.seat);
		for(auto &p : m_peers){
			if(p.second.player != id)
				continue;
			if(const uint64_t s = p.second.frame ? free_root_of(p.second.frame) : 0)
				return s;
			auto bi = m_bodies.find(p.first);
			return bi != m_bodies.end() && bi->second.seat ?
					free_root_of(bi->second.seat) : 0;
		}
		return 0;
	}

	// A hit by `by` ("player:<entity>" or "bot:<id>") on a bot (bot) or on a
	// ship's cells (ship, bot 0: its crew of bots)
	void Module::bot_attacked(uint64_t bot, uint64_t ship, const ss_ &by)
	{
		const size_t c = by.find(':');
		const uint64_t foe = c == ss_::npos ? 0 : strtoull(by.c_str() + c + 1, nullptr, 10);
		if(!foe || !m_entities.count(foe))
			return;
		// ([KIT_AIRSHIPS_BOTS_2] s 0: on foot)
		auto mark = [&](uint64_t b, uint64_t s){
			if(b == foe || (s && aboard(foe, s)))
				return;
			BotFoe &f = m_bot_foes[b];
			if(f.foe != foe)
				log_i(MODULE, "%s is attacked by %s", cs(bot_name(m_entities[b])),
						cs(by_text(by)));
			f.foe = foe, f.ship = s, f.at_us = now_us();
		};
		if(bot){
			auto bs = m_bot_seats.find(bot);
			const uint64_t s = bs != m_bot_seats.end() ? free_root_of(bs->second.seat) : 0;
			auto fi = m_bot_foes.find(bot);
			mark(bot, s ? s : fi != m_bot_foes.end() ? fi->second.ship : 0);
			return;
		}
		sv_<uint64_t> crew;
		for(auto &bs : m_bot_seats)
			if(free_root_of(bs.second.seat) == ship)
				crew.push_back(bs.first);
		for(uint64_t b : crew)
			mark(b, ship);
	}

	// [KIT_CTF_BOTS_FIX] A player's or a bot's death ends the fights it was
	// in: its own fighting back and every bot's at it. (A respawn at once
	// left the foe alive, so bot_foe_lit's player_alive() never ended
	// one: each hit renewed it, and four bots with swords fought on with
	// the flag left at home)
	void Module::bot_foes_forget(uint64_t dead)
	{
		for(auto it = m_bot_foes.begin(); it != m_bot_foes.end();){
			if(it->first != dead && it->second.foe != dead){
				++it;
				continue;
			}
			auto bi = m_entities.find(it->first);
			if(bi != m_entities.end())
				log_i(MODULE, "%s stops fighting back", cs(bot_name(bi->second)));
			it = m_bot_foes.erase(it);
		}
	}

	// Who holds a vehicle, a player or a bot, but `bot` ("": nobody)
	ss_ Module::vehicle_holder(const Entity *ve, uint64_t bot)
	{
		for(auto &o : m_bodies)
			if(o.second.seat && vehicle_of(o.second.seat) == ve)
				return m_peers[o.first].name;
		for(auto &bs : m_bot_seats){
			auto bi = m_entities.find(bs.first);
			if(bs.first != bot && bi != m_entities.end() &&
					vehicle_of(bs.second.seat) == ve)
				return bot_name(bi->second);
		}
		return ss_();
	}

	// A bot's use of a seat: taken while its vehicle steps in play and nobody
	// holds it, within Kit's use range; one on a free object (a ship, whose
	// deck the pathfinder does not walk) from anywhere in its scene.
	// simplified: boarding a ship is a jump into the seat; paths over the
	// free objects' boxes are the upgrade
	void Module::bot_seat(uint64_t bot, uint64_t id)
	{
		auto bi = m_entities.find(bot);
		auto si = m_entities.find(id);
		if(bi == m_entities.end() || si == m_entities.end() || !si->second.has_pos)
			return;
		const Entity *ve = vehicle_of(si->second);
		ss_ why, scene, ss;
		scene_of(bi->second, &scene);
		scene_of(si->second, &ss);
		double a[3], b[3], d2 = 0;
		world_of(bi->second, a);
		world_of(si->second, b);
		for(int k = 0; k < 3; k++)
			d2 += (a[k] - b[k]) * (a[k] - b[k]);
		if(!ve || !m_drives.count(ve->id))
			why = "not a seat of something that moves in play";
		else if(ss != scene)
			why = "in another scene";
		else if(d2 > m_host.use_range * m_host.use_range && !free_root_of(id))
			why = "out of range";
		else if(!(why = vehicle_holder(ve, bot)).empty())
			why += " is in it already";
		const ss_ name = bot_name(bi->second);
		if(!why.empty()){
			log_i(MODULE, "[KIT_GUIDE_STATIONS] %s's use of the seat of entity %s "
					"refused: %s", cs(name), cs(itos(id)), cs(why));
			return;
		}
		auto it = m_bot_seats.find(bot);
		BotSeat &st = m_bot_seats[bot];
		if(it == m_bot_seats.end())
			for(int k = 0; k < 3; k++)
				st.from[k] = a[k];
		st.seat = id;
		st.input.clear();
		log_i(MODULE, "%s takes the seat of entity %s", cs(name), cs(itos(id)));
	}

	void Module::bot_unseat(uint64_t bot, const char *why)
	{
		auto it = m_bot_seats.find(bot);
		auto bi = m_entities.find(bot);
		if(it == m_bot_seats.end())
			return;
		const BotSeat st = it->second;
		m_bot_seats.erase(it);
		if(bi == m_entities.end())
			return;
		log_i(MODULE, "%s leaves the seat of entity %s: %s", cs(bot_name(bi->second)),
				cs(itos(st.seat)), why);
		bot_put(bot, st.from, NAN);
	}

	// c:drive (a bot's): its seat's input; false: out of it
	// ([KIT_BOT_DRIVE] a driving bot's: its own body's, fire the jump key)
	void Module::bot_drive(uint64_t bot, const json::Value &v)
	{
		auto it = m_bot_seats.find(bot);
		auto di = m_drives.find(bot);
		const bool car = it == m_bot_seats.end() && di != m_drives.end() && di->second.car;
		if(!car && it == m_bot_seats.end())
			return;
		if(!v.is_array()){
			if(!car)
				bot_unseat(bot, "c:leave_seat");
			return;
		}
		ss_ in = "{f=";
		lua_lit(json::Value(v.at(0u).is_number() ? v.at(0u).as_number() : 0.0), in);
		in += ",r=";
		lua_lit(json::Value(v.at(1u).is_number() ? v.at(1u).as_number() : 0.0), in);
		in += ",yaw=0,jump=";
		in += v.at(2u).is_true() ? "1" : "0";
		in += ",go=0,tx=0,ty=0,tz=0}";
		(car ? m_bot_bodies[bot].input : it->second.input) = in;
	}

	// Each tick (step_drives): a bot in a seat where the seat is, its keys
	// ahead as a creature's. false: its seat gone or no longer one, for
	// the caller to bot_unseat() once out of its m_drives loop
	bool Module::bot_in_seat(const Entity &e, Drive &d, double now)
	{
		const uint64_t seat = m_bot_seats[e.id].seat;
		auto si = m_entities.find(seat);
		const Entity *ve = si == m_entities.end() || !has_seat(si->second) ? nullptr :
				vehicle_of(si->second);
		if(!ve || !m_drives.count(ve->id))
			return false;
		double w[3];
		Turn q;
		world_of(si->second, w, &q);
		json::Value pos = json::array();
		pos.append(w[0]);
		pos.append(w[1] - 0.5);
		pos.append(w[2]);
		d.state.set("pos", pos);
		d.state.set("yaw", q.yaw());
		d.state.set("path", json::array());
		d.t = std::max(d.t, now + DRIVE_LEAD);
		double l[3], o[3], py, pp, pr;
		to_local(e.parent, w, l);
		Turn pq;
		frame_of(e.parent, o, pq);
		pq.angles(py, pp, pr);
		const std::array<double, 7> key = {{std::floor(d.t * 1000), l[0], l[1], l[2],
				q.yaw() - py, 0, 0}};
		add_key(d, key, now);
		d.speed = d.turn = 0;
		bot_pose(e, d, q.yaw());
		return true;
	}

	// [KIT_GUIDE_BOTS_2] c:teleport by a bot: it is put there, in its own scene
	// (simplified: not into another scene)
	void Module::bot_teleport(const Entity &e, const ss_ &type, const Entity &bot,
			const json::Value &pos, const json::Value &yaw,
			const json::Value &to_entity)
	{
		ss_ scene, bs;
		scene_of(e, &scene);
		scene_of(bot, &bs);
		double w[3] = {0, 0, 0};
		bool ok = pos_ok(pos);
		if(to_entity.is_number()){
			auto it = m_entities.find((uint64_t)to_entity.as_number());
			ss_ ts;
			ok = it != m_entities.end() && it->second.has_pos &&
					scene_of(it->second, &ts) && ts == bs;
			if(ok)
				world_of(it->second, w);
		} else if(ok){
			for(unsigned k = 0; k < 3; k++)
				w[k] = pos.at(k).as_number();
		}
		const ss_ name = bot_name(bot);
		if(!ok || bs != scene){
			log_w(MODULE, "Entity %s's %s: a teleport of %s refused: %s",
					cs(itos(e.id)), cs(type), cs(name), bs != scene ?
					"the bot is not in its scene" : "not a place in its scene");
			return;
		}
		log_i(MODULE, "Entity %s's %s teleports %s to (%g, %g, %g)",
				cs(itos(e.id)), cs(type), cs(name), w[0], w[1], w[2]);
		bot_put(bot.id, w, yaw.is_number() ? norm_yaw(yaw.as_number()) : NAN);
	}

	// A bot's respawn after its death: its team's pad, else the scene's
	// spawner of players, else where it is
	void Module::bot_respawn(uint64_t bot)
	{
		auto bi = m_entities.find(bot);
		if(bi == m_entities.end())
			return;
		ss_ scene;
		scene_of(bi->second, &scene);
		const Entity *pad = nullptr, *spawner = nullptr;
		for(auto &e : m_entities){
			ss_ es;
			if(!e.second.has_pos || !scene_of(e.second, &es) || es != scene)
				continue;
			for(const Instance &in : e.second.comps){
				const Type &ty = m_types[in.type];
				if(ty.team && in_team(bot, e.first))
					pad = &e.second;
				else if(ty.spawn && (ty.spawn_param.empty() ||
						in.params.get(ty.spawn_param).is_true()))
					spawner = &e.second;
			}
		}
		const Entity *at = pad ? pad : spawner;
		if(!at)
			return;
		double w[3];
		Turn wq;
		world_of(*at, w, &wq);
		log_i(MODULE, "%s respawns at entity %s", cs(bot_name(bi->second)),
				cs(itos(at->id)));
		bot_put(bot, w, wq.yaw());
	}

	void Module::bots_into(const sv_<uint64_t> &bots, uint64_t to)
	{
		if(m_active || !to || !m_sessions.count(to))
			return;
		for(uint64_t bid : bots){
			if(!bot_free(bid))
				continue;
			auto bi = m_entities.find(bid);
			Entity copy = bi->second;
			ss_ scene;
			scene_of(copy, &scene);
			// Waiting in the default
			{
				Entity &b = bi->second;
				remove_node(b);
				b.node = 0;
				b.has_pos = false;
				scene_moved();
				for(auto it = m_attached.begin(); it != m_attached.end();)
					it = it->second.player == bid ? m_attached.erase(it) : ++it;
				m_drives.erase(bid);
				m_bots_away[bid] = to;
				m_runtime_dirty = true;
			}
			GameSession &gs = *m_sessions[to];
			if(!gs.map.empty())
				scene = gs.map;
			SessionScope sc(*this, to);
			const uint64_t sid = scene_entity(scene);
			if(!sid)
				continue;
			Entity n;
			n.id = m_next_id++;
			n.parent = sid;
			n.name = copy.name;
			n.has_pos = true;
			scene_spawn(scene, n.pos[0], n.pos[1], n.pos[2]);
			n.yaw = copy.yaw;
			n.made = 'g';
			for(const Instance &ci : copy.comps){
				Instance in;
				in.type = ci.type;
				fresh(in);
				in.params = ci.params.deepcopy();
				// [KIT_BOT_DIFFICULTY] the bot's own state (its knobs; its
				// on_start resets the rest)
				if(m_types[ci.type].decl.get("bot").is_true())
					in.state = ci.state.deepcopy();
				n.comps.push_back(in);
			}
			bot_player_types(n);
			m_entities[n.id] = n;
			scene_moved();
			gs.bots++;
			bot_joins(n.id, scene);
			Entity &ne = m_entities[n.id];
			const ss_ by = "bot:"+itos(n.id);
			// and the maker's from another scene (an arena's map)
			auto me = m_entities.find(gs.maker);
			ss_ ms;
			if(me != m_entities.end() && scene_of(me->second, &ms) && ms != scene &&
					gs.maker_comp < me->second.comps.size()){
				Run r;
				r.entity = gs.maker;
				r.comp = gs.maker_comp;
				r.handler = "on_join";
				r.by = by;
				r.args.append(by);
				queue_run(r);
			}
			m_runtime_dirty = true;
			log_i(MODULE, "%s into session %s as %s (scene %s)",
					cs(bot_name(copy)), cs(itos(to)), cs(bot_name(ne)),
					cs(scene));
		}
	}

	// A bot just made: its node, its on_start runs and its join, as a
	// player's (round_join): the scene's on_join runs. Entered
	void Module::bot_joins(uint64_t id, const ss_ &scene)
	{
		Entity &ne = m_entities[id];
		if(wants_node(ne))
			make_node(ne);
		const ss_ by = "bot:"+itos(id);
		for(size_t i = 0; i < ne.comps.size(); i++){
			Run r;
			r.entity = id;
			r.comp = i;
			r.handler = "on_start";
			r.by = by;
			queue_run(r);
		}
		for(auto &p : m_entities){
			ss_ es;
			if(!scene_of(p.second, &es) || es != scene || p.first == id)
				continue;
			for(size_t i = 0; i < p.second.comps.size(); i++){
				if(!m_types[p.second.comps[i].type].handlers.count("on_join"))
					continue;
				Run r;
				r.entity = p.first;
				r.comp = i;
				r.handler = "on_join";
				r.by = by;
				r.args.append(by);
				queue_run(r);
			}
		}
		m_runtime_dirty = true;
	}

	// The bots a session had back in the default, as it ends
	void Module::bots_back(uint64_t from)
	{
		SessionScope sc(*this, 0);
		for(auto it = m_bots_away.begin(); it != m_bots_away.end();){
			if(it->second != from){
				++it;
				continue;
			}
			auto bi = m_entities.find(it->first);
			if(bi != m_entities.end()){
				Entity &b = bi->second;
				b.has_pos = true;
				scene_moved();
				if(wants_node(b))
					make_node(b);
				m_runtime_dirty = true;
				log_i(MODULE, "%s back from session %s", cs(bot_name(b)),
						cs(itos(from)));
			}
			it = m_bots_away.erase(it);
		}
	}

	// Its pose for players.lua (set_pose()'s): the way it faces
	void Module::bot_pose(const Entity &e, Drive &d, double yaw)
	{
		char buf[32];
		snprintf(buf, sizeof buf, "%.0f 0 0 0 ", yaw);
		const ss_ sent = itos(e.node)+"|"+buf;
		if(!e.node || sent == d.pose_sent)
			return;
		d.pose_sent = sent;
		main_context::access(m_server, scene_of(e), [&](magic::Scene *sc){
			magic::Node *n = sc->GetNode(e.node);
			if(n)
				n->SetVar(magic::StringHash("kit_pose"), magic::Variant(buf));
		});
	}

	// A drive under a moving free object (d.deck): its world the deck's boxes in its
	// parent's frame, nothing else (simplified: the world's voxels and other objects
	// are not met on a deck)
	void Module::deck_snapshot(ss_ &o, const Drive &d, const Entity &e, const double pos[3],
			double r, double h, double reach)
	{
		o += "{x0=0,y0=0,z0=0,nx=0,ny=0,nz=0,cells=\"\",classes={},looks={},t=";
		lua_lit(json::Value(motion_t(d.scene)), o);
		o += ",turned={";
		auto fi = m_free_objects.find(d.deck);
		if(fi != m_free_objects.end()){
			AtRest rest(m_at_rest);
			double od[3], op[3];
			Turn qd, qp;
			world_of(m_entities[d.deck], od, &qd);
			frame_of(e.parent, op, qp);
			double l[3] = {od[0] - op[0], od[1] - op[1], od[2] - op[2]};
			qp.inverse().apply(l);
			double a, b, c;
			(qp.inverse() * qd).angles(a, b, c);
			// The vehicle in the deck's frame, for the boxes near it
			double vl[3] = {pos[0] - l[0], pos[1] - l[1], pos[2] - l[2]};
			(qp.inverse() * qd).inverse().apply(vl);
			const double m = r + reach + 2;
			ss_ list;
			const sv_<float> &bx = m_free_boxes[fi->second.boxes];
			for(size_t i = 0; i + 6 <= bx.size(); i += 6){
				if(vl[0] + m < bx[i] || vl[0] - m > bx[i + 3] || vl[1] + h + m < bx[i + 1] ||
						vl[1] - m > bx[i + 4] || vl[2] + m < bx[i + 2] || vl[2] - m > bx[i + 5])
					continue;
				for(size_t q = 0; q < 6; q++){
					lua_lit(json::Value((double)bx[i + q]), list);
					list += ',';
				}
			}
			if(!list.empty()){
				o += "{";
				for(double x : {l[0], l[1], l[2], a, b, c}){
					lua_lit(json::Value(x), o);
					o += ',';
				}
				o += "{"+list+"},"+itos(d.deck)+"},";
			}
		}
		o += "}";
		tracks_lit(o, d.scene);
		o += "}";
	}

	// "kit:track": "<id> <gen> <t> <x> <y> <z> <yaw> <pitch> <roll> ...;..." the keys a
	// peer in the drive's scene has not had (a new gen: all of them, from the first)
	void Module::send_tracks()
	{
		for(auto &p : m_peers){
			if(!p.second.player)
				continue;
			auto &sent = m_track_sent[p.first];
			ss_ out;
			char buf[128];
			for(auto &dp : m_drives){
				const Drive &d = dp.second;
				// ([KIT_RTS] none of a unit the fog keeps from them)
				if(d.scene != p.second.scene || d.keys.empty() ||
						fog_hides(p.first, dp.first))
					continue;
				auto &s = sent[dp.first];
				const bool fresh = s.first != d.gen;
				if(!fresh && s.second >= d.keys.back()[0])
					continue;
				if(!out.empty())
					out += ";";
				out += itos(dp.first)+" "+itos(d.gen);
				for(const auto &k : d.keys){
					if(!fresh && k[0] <= s.second)
						continue;
					// ([KIT_ENT_PERF] as add_key() keeps them)
					snprintf(buf, sizeof buf, " %.0f %.3f %.3f %.3f", k[0], k[1], k[2], k[3]);
					out += buf;
					snprintf(buf, sizeof buf, " %.2f %.2f %.2f", k[4], k[5], k[6]);
					out += buf;
				}
				s = std::make_pair(d.gen, d.keys.back()[0]);
			}
			if(out.empty())
				continue;
			network::send(m_server, p.first, "kit:track", out);
		}
	}

	// Whether the fog keeps entity id from this peer now (one in the active
	// session; not worked out yet: every fogged entity)
	bool Module::fog_hides(size_t peer, uint64_t id) const
	{
		if(m_fog_peers.empty() && m_fog_ents.empty())
			return false;
		auto it = m_fog_peers.find(peer);
		if(it != m_fog_peers.end())
			return it->second.hidden.count(id) != 0;
		auto fe = m_fog_ents.find(m_active);
		return fe != m_fog_ents.end() && fe->second.count(id);
	}

	// Its first running unit instance (nullptr: none)
	const Instance* Module::unit_instance(const Entity &e) const
	{
		for(const Instance &in : e.comps){
			auto ti = m_types.find(in.type);
			if(ti != m_types.end() && ti->second.unit && in.disabled.empty())
				return &in;
		}
		return nullptr;
	}

	// How far it sees (m; 0 none): its types' `vision` parameters, the most
	double Module::vision_of(const Entity &e) const
	{
		double r = 0;
		for(const Instance &in : e.comps){
			auto ti = m_types.find(in.type);
			if(ti != m_types.end() && !ti->second.vision.empty() &&
					in.disabled.empty())
				r = std::max(r, num(in.params, ti->second.vision.c_str(), 0, 0,
						MAX_VISION));
		}
		return r;
	}

	// The fogged units it is or is under (a team param set), the nearest first
	sv_<const Entity*> Module::fog_units_over(const Entity &e) const
	{
		sv_<const Entity*> out;
		const Entity *at = &e;
		for(int depth = 0; at && depth <= MAX_NEST + 2; depth++){
			if(const Instance *ui = unit_instance(*at))
				if(!jstr(ui->params, "team").empty())
					out.push_back(at);
			auto it = m_entities.find(at->parent);
			at = it == m_entities.end() ? nullptr : &it->second;
		}
		return out;
	}

	// The filter on a scene, on or off
	void Module::fog_filter(main_context::SceneReference ref, bool on)
	{
		if(on == (m_fog_refs.count(ref) != 0))
			return;
		if(on)
			m_fog_refs.insert(ref);
		else
			m_fog_refs.erase(ref);
		std::function<bool(replicate::PeerId, uint)> f;
		if(on)
			f = [this, ref](replicate::PeerId peer, uint node){
				std::lock_guard<std::mutex> lock(m_fog_mutex);
				auto it = m_fog_nodes.find(peer);
				if(it != m_fog_nodes.end() && it->second.first == ref)
					return !it->second.second.count(node);
				auto r = m_fog_ref_nodes.find(ref);
				return r == m_fog_ref_nodes.end() || !r->second.count(node);
			};
		else {
			std::lock_guard<std::mutex> lock(m_fog_mutex);
			m_fog_ref_nodes.erase(ref);
		}
		replicate::access(m_server, [&](replicate::Interface *irep){
			irep->set_named_node_filter(ref, "kit_fog", f);
		});
		log_i(MODULE, "[KIT_RTS] fog of war %s on a scene", on ? "on" : "off");
	}

	// make_node()'s, in main_context as the node is made: a fogged entity kept
	// from the fogged peers of other teams until fog_tick() says (next tick)
	void Module::fog_new_node(const Entity &e, uint32_t node)
	{
		auto si = m_fog_scenes.find(m_active);
		if(si == m_fog_scenes.end() || si->second.empty())
			return;
		ss_ scene;
		const main_context::SceneReference ref = scene_of(e, &scene);
		if(!si->second.count(scene))
			return;
		std::set<ss_> teams;
		for(const Entity *u : fog_units_over(e))
			teams.insert(jstr(unit_instance(*u)->params, "team"));
		if(teams.empty())
			return;
		m_fog_ents[m_active].insert(e.id);
		std::lock_guard<std::mutex> lock(m_fog_mutex);
		m_fog_ref_nodes[ref].insert(node);
		for(auto &fp : m_fog_peers){
			FogPeer &f = fp.second;
			if(!f.fogged || f.scene != scene || !m_peers.count(fp.first) ||
					(teams.size() == 1 && teams.count(f.team)))
				continue;
			f.hidden.insert(e.id);
			m_fog_nodes[fp.first].second.insert(node);
		}
		m_fog_due.insert(m_active);
	}

	void Module::fog_tick()
	{
		const int64_t now = interface::os::time_us();
		int64_t &at = m_fog_at[m_active];
		if(!m_fog_due.count(m_active) && now - at < FOG_EVERY_US)
			return;
		m_fog_due.erase(m_active);
		at = now;
		// The scenes it is on in (their nearest kit/game_rules' fog)
		std::set<ss_> &on = m_fog_scenes[m_active];
		on.clear();
		for(auto &s : m_host.scenes){
			const bool f = game_rules(s.first).get("fog").is_true();
			if(f)
				on.insert(s.first);
			fog_filter(s.second, f);
		}
		bool any = !on.empty();
		for(auto &p : m_peers)
			any = any || m_fog_peers.count(p.first);
		if(!any){
			m_fog_ents.erase(m_active);
			return;
		}
		// The fogged units in those scenes: their team, place and sight; what
		// is under them ([KIT_NESTING]) and its scene
		struct U { uint64_t id; ss_ team, scene; double w[3]; double r; };
		sv_<U> units;
		std::map<uint64_t, std::pair<ss_, sv_<uint64_t>>> fogged;
		if(!on.empty())
			for(auto &p : m_entities){
				const Entity &e = p.second;
				const sv_<const Entity*> over = fog_units_over(e);
				ss_ scene;
				if(over.empty() || !scene_of(e, &scene) || !on.count(scene))
					continue;
				auto &fo = fogged[e.id];
				fo.first = scene;
				for(const Entity *o : over)
					fo.second.push_back(o->id);
				if(!e.has_pos || over[0] != &e)
					continue;
				U u;
				u.id = e.id;
				u.team = jstr(unit_instance(e)->params, "team");
				u.scene = scene;
				world_of(e, u.w);
				u.r = vision_of(e);
				units.push_back(u);
			}
		std::set<uint64_t> &ents = m_fog_ents[m_active];
		ents.clear();
		std::map<ss_, std::set<uint64_t>> fogged_in;
		for(auto &f : fogged){
			ents.insert(f.first);
			fogged_in[f.second.first].insert(f.first);
		}
		{
			std::map<main_context::SceneReference, std::unordered_set<uint32_t>> rn;
			for(auto &f : fogged){
				auto ei = m_entities.find(f.first);
				auto si = m_host.scenes.find(f.second.first);
				if(ei->second.node && si != m_host.scenes.end())
					rn[si->second].insert(ei->second.node);
			}
			std::lock_guard<std::mutex> lock(m_fog_mutex);
			for(const ss_ &s : on){
				auto si = m_host.scenes.find(s);
				if(si != m_host.scenes.end())
					m_fog_ref_nodes[si->second].swap(rn[si->second]);
			}
		}
		// Each peer's team: under the fog in a fog's scene, placed, not in the
		// tools, not the server's camera, in a team; held: in none yet, their
		// join's runs not done (they see none of the fogged)
		std::set<std::pair<ss_, ss_>> views; // (scene, team)
		std::map<size_t, ss_> who; // "" none: sees all
		std::set<size_t> held;
		for(auto &p : m_peers){
			const Peer &pe = p.second;
			const bool fs = on.count(pe.scene) && pe.player && !pe.editing &&
					!pe.still && p.first != m_cam.peer;
			const ss_ team = fs ? team_name(team_of_player(pe.player)) : ss_();
			who[p.first] = team;
			if(fs && team.empty() && pe.joining && m_session.running)
				held.insert(p.first);
			if(!team.empty())
				views.insert(std::make_pair(pe.scene, team));
		}
		// What each (scene, team) does not see of the units: another team's
		// beyond every sight of one of its own; and what is under those
		std::map<std::pair<ss_, ss_>, std::set<uint64_t>> hidden;
		for(const auto &v : views){
			std::set<uint64_t> unseen;
			for(const U &u : units){
				if(u.scene != v.first || u.team == v.second)
					continue;
				bool seen = false;
				for(const U &s : units){
					if(s.team != v.second || s.scene != v.first || s.r <= 0)
						continue;
					const double dx = s.w[0] - u.w[0], dy = s.w[1] - u.w[1],
							dz = s.w[2] - u.w[2];
					if(dx * dx + dy * dy + dz * dz <= s.r * s.r){
						seen = true;
						break;
					}
				}
				if(!seen)
					unseen.insert(u.id);
			}
			std::set<uint64_t> &out = hidden[v];
			if(!unseen.empty())
				for(auto &f : fogged)
					if(f.second.first == v.first)
						for(uint64_t o : f.second.second)
							if(unseen.count(o)){
								out.insert(f.first);
								break;
							}
		}
		// Each peer's change: their filter's nodes, replicate asked again about
		// those that changed, their per_player state of the ones seen again
		for(auto &p : m_peers){
			const size_t peer = p.first;
			const ss_ &team = who[peer];
			const bool in_fog = on.count(p.second.scene) != 0;
			auto fi = m_fog_peers.find(peer);
			if(!in_fog && fi == m_fog_peers.end())
				continue;
			FogPeer &f = m_fog_peers[peer];
			// (new: what the filter kept from them so far, every fogged one)
			if(fi == m_fog_peers.end())
				f.hidden = fogged_in[p.second.scene];
			std::set<uint64_t> now_hidden;
			const bool fogged = !team.empty() || held.count(peer);
			if(!team.empty())
				now_hidden = hidden[std::make_pair(p.second.scene, team)];
			else if(fogged)
				now_hidden = fogged_in[p.second.scene];
			const bool same = fi != m_fog_peers.end() &&
					f.fogged == fogged && f.scene == p.second.scene &&
					f.hidden == now_hidden;
			f.fogged = fogged;
			f.scene = p.second.scene;
			f.team = team;
			if(same)
				continue;
			sv_<uint64_t> changed, shown;
			std::set_symmetric_difference(f.hidden.begin(), f.hidden.end(),
					now_hidden.begin(), now_hidden.end(), std::back_inserter(changed));
			// (a track's keys go on from the last sent when seen again: the
			// client's are in time order, the hidden span a jump)
			for(uint64_t id : changed)
				if(!now_hidden.count(id))
					shown.push_back(id);
			f.hidden.swap(now_hidden);
			auto si = m_host.scenes.find(p.second.scene);
			const main_context::SceneReference ref =
					si == m_host.scenes.end() ? nullptr : si->second;
			std::unordered_set<uint32_t> hn;
			for(uint64_t id : f.hidden){
				auto ei = m_entities.find(id);
				if(ei != m_entities.end() && ei->second.node)
					hn.insert(ei->second.node);
			}
			sv_<uint> nodes;
			for(uint64_t id : changed){
				auto ei = m_entities.find(id);
				if(ei != m_entities.end() && ei->second.node)
					nodes.push_back(ei->second.node);
			}
			{
				std::lock_guard<std::mutex> lock(m_fog_mutex);
				auto &fn = m_fog_nodes[peer];
				fn.first = ref;
				fn.second.swap(hn);
			}
			if(ref && !nodes.empty())
				replicate::access(m_server, [&](replicate::Interface *irep){
					irep->refresh_peer_node_ids(ref, peer, nodes);
				});
			for(uint64_t id : shown){
				auto ei = m_entities.find(id);
				if(ei == m_entities.end())
					continue;
				for(size_t i = 0; i < ei->second.comps.size(); i++)
					for(const ss_ &k : m_types[ei->second.comps[i].type].per_player)
						send_mine(peer, ei->second, i, k);
			}
			log_v(MODULE, "[KIT_RTS] fog: peer %zu (team \"%s\"): %zu entities "
					"hidden, %zu changed", peer, cs(team), f.hidden.size(),
					changed.size());
			if(!in_fog && f.hidden.empty())
				fog_forget(peer);
		}
	}

	// [KIT_SURVIVAL_TUNING] Fall damage: a landing's speed (move.lua's
	// s.impact, taken here) as the height fallen (v^2 / 2g); past the
	// movement's fall_safe metres, fall_damage hit points a metre (0: none),
	// a hit of type "fall" while Running (not a builder in edit mode)
	void Module::fall_hurt(size_t peer, Body &b)
	{
		const double v = num(b.state, "impact", 0, 0, 1000);
		if(v <= 0)
			return;
		b.state.set("impact", 0);
		const double scale = num(b.params, "fall_damage", 0, 0, 1000);
		const double g = num(b.params, "gravity", 15, 0.01, 1000);
		const double fell = v * v / (2 * g);
		const double amount = std::floor((fell -
				num(b.params, "fall_safe", 3, 0, 1000)) * scale);
		const uint64_t player = m_peers[peer].player;
		if(amount < 1 || !running() || m_peers[peer].editing ||
				!m_entities.count(player))
			return;
		ss_ why;
		if(!takes_damage(player, why)){
			log_i(MODULE, "%s's fall of %.1f m: %s", cs(m_peers[peer].name),
					fell, cs(why));
			return;
		}
		json::Value hit = json::object();
		hit.set("amount", amount);
		hit.set("type", ss_("fall"));
		hit.set("item", ss_());
		hit.set("crit", false);
		log_i(MODULE, "%s fell %.1f m: %g damage", cs(m_peers[peer].name), fell,
				amount);
		apply_hit(player, hit, "");
	}

	// The bodies' inputs stepped, the clock's worth for each, within the
	// tick's budget: what it spent
	int64_t Module::step_bodies(int64_t budget)
	{
		int64_t spent = 0;
		const int64_t now = interface::os::time_us();
		// [KIT_PLANE] each scene's plane depth, once a tick ([KIT_SCENE_TREE]
		// NaN: its nearest kit/controls holds no plane)
		sm_<ss_, std::pair<double, bool>> depths;
		for(auto &bp : m_bodies){
			Body &b = bp.second;
			auto pi = m_peers.find(bp.first);
			if(!b.put || pi == m_peers.end())
				continue;
			// [KIT_PAUSE_ALONE] (its client steps nothing meanwhile)
			if(paused(pi->second.scene) && !pi->second.editing){
				b.last_us = now;
				continue;
			}
			// [KIT_COMPONENTS] An edit took the seat or the movement off (or the
			// entity away) under its holder
			if(b.seat){
				auto si = m_entities.find(b.seat);
				if(si == m_entities.end() || !(b.chair ? chair(si->second) :
						has_seat(si->second)))
					unseat(bp.first, b);
			}
			// An edit changed the movement or its parameters: put again where
			// it is, so the client steps on with the same
			ss_ type;
			json::Value params;
			const uint64_t ride = b.ride;
			body_movement(b, type, params, pi->second.scene, pi->second.player);
			// ([KIT_FRAME_HUD] a camera alone sends no steps, so its pose's
			// flag 16 (drawn by no client) is set here; one in a chair as well)
			if(b.camera || b.chair)
				set_pose(bp.first, b);
			const bool changed = params.stringify() != b.params.stringify();
			// [KIT_PLANE] The plane turned on or off, or its spawn moved: put again
			// onto it (a rider holds nothing: its vehicle steps here)
			// ([KIT_TOP_DOWN] or turned level or upright)
			auto di = depths.find(pi->second.scene);
			if(di == depths.end()){
				bool hz;
				const double pz = plane_of(pi->second.scene, &hz);
				di = depths.insert(std::make_pair(pi->second.scene,
						std::make_pair(pz, hz))).first;
			}
			const double pz = di->second.first;
			const bool hz = di->second.second;
			const bool plane_moved = std::isnan(pz) != std::isnan(b.plane_z) ||
					(!std::isnan(pz) && (pz != b.plane_z || hz != b.plane_h));
			if(plane_moved && b.ride)
				b.plane_z = pz, b.plane_h = hz;
			else if(plane_moved)
				log_i(MODULE, "%s's plane: %s", cs(pi->second.name), std::isnan(pz) ?
						"none" : cs((hz ? "y " : "z ")+json::Value(pz).stringify()));
			if(type != b.type || ride != b.ride || (changed && !b.ride) ||
					(plane_moved && !b.ride)){
				if(type == b.type && !type.empty() && (changed || ride != b.ride)){
					const json::Value &g = params.get("gravity");
					log_i(MODULE, "%s's movement %s changed: gravity %s",
							cs(pi->second.name), cs(type), cs(g.is_number() ?
							std::to_string(g.as_number()) : ss_("-")));
				}
				const json::Value st = b.state.deepcopy();
				put_body(bp.first, b, 0, 0, 0, 0, &st);
			} else if(changed){
				// [KIT_VEHICLE_MOVEMENTS] a rider's vehicle's parameters (c:set_param
				// while driving): it predicts nothing, so no put (that unseats)
				b.params = params;
			}
			if(b.type.empty())
				continue;
			// [KIT_VEHICLE_MOVEMENTS] A rider steps nothing: its inputs are the
			// vehicle's, it is where its seat is
			if(b.ride){
				if(b.inputs.empty())
					continue;
				auto di = m_drives.find(b.ride);
				if(di != m_drives.end()){
					ss_ in = b.inputs.back().second;
					// (its own time off: each step of the drive has its own)
					const size_t tp = in.find(",t=");
					if(tp != ss_::npos)
						in = in.substr(0, tp)+"}";
					// [KIT_SHIP] a press anywhere in the batch is the batch's (a
					// gun's trigger tapped between two ticks)
					const size_t jp = in.find(",jump=0,");
					for(auto &q : b.inputs)
						if(jp != ss_::npos && q.second.find(",jump=1,") != ss_::npos){
							in[jp + 6] = '1';
							break;
						}
					di->second.input = in;
				}
				b.ack = b.inputs.back().first;
				b.inputs.clear();
				ride_moved(bp.first, b);
				network::send(m_server, bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
						",\"s\":"+b.state_json+"}");
				continue;
			}
			const double rate = num(b.params, "rate", 60, 10, 120);
			// A twentieth over the clock: a client's that runs a little fast
			// is not held back
			b.allowance = std::min(rate * 0.5 + BATCH, b.allowance +
					(now - b.last_us) / 1e6 * rate * 1.05);
			b.last_us = now;
			bool stepped = false;
			// ([KIT_ENT_PERF_2] throttled, waiting: its inputs answered where it
			// stands)
			const bool waits = b.th.skip > 0;
			if(waits)
				b.th.skip--;
			if(waits && !b.inputs.empty()){
				b.ack = b.inputs.back().first;
				b.inputs.clear();
				network::send(m_server, bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
						",\"s\":"+b.state_json+"}");
			}
			while(!b.inputs.empty() && b.allowance >= 1 && spent < budget &&
					m_box){
				const json::Value bd = body_decl(b.type);
				const double r = num(bd, "r", 0.45, 0.05, 8),
						h = num(bd, "h", 1.7, 0.05, 16);
				double pos[3] = {0, 0, 0};
				const json::Value &sp = b.state.get("pos");
				for(unsigned k = 0; k < 3 && sp.is_array() && k < sp.size(); k++)
					pos[k] = sp.at(k).is_number() ? sp.at(k).as_number() : 0;
				ss_ o = "Sreturn {type=";
				lua_lit(json::Value(b.type), o);
				o += ",params=";
				lua_lit(b.params, o);
				o += ",state=";
				lua_lit(b.state, o);
				o += ",dt=";
				lua_lit(json::Value(1.0 / rate), o);
				o += ",sub="+itos((int64_t)num(b.params, "substeps", 1, 1, 8));
				o += ",inputs={";
				uint32_t last = b.ack;
				int n_in = 0;
				// [KIT_MOVE_DRAW] i.speed: c:speed's factor as it is now (the
				// client's prediction takes "kit:controls"' move.speed alike)
				ss_ spd;
				lua_lit(json::Value(b.speed), spd);
				const int cap = b.th.cap ? b.th.cap : BATCH;
				for(; n_in < cap && !b.inputs.empty() &&
						b.allowance >= 1; n_in++){
					const ss_ &in = b.inputs.front().second;
					o += in.substr(0, in.size() - 1)+",speed="+spd+"},";
					last = b.inputs.front().first;
					b.inputs.pop_front();
					b.allowance -= 1;
				}
				o += "},world=";
				// The speed now and what a batch may add to it
				double v2 = 0;
				const json::Value &sv = b.state.get("vel");
				for(unsigned k = 0; k < 3 && sv.is_array() && k < sv.size(); k++)
					if(sv.at(k).is_number())
						v2 += sv.at(k).as_number() * sv.at(k).as_number();
				const double reach = std::min(16.0, (std::sqrt(v2) + 10) *
						n_in / rate);
				snapshot(o, pi->second, b, pos, r, h, reach);
				o += "}";
				ss_ answer, why;
				bool runaway = false;
				int64_t used = 0;
				const bool ok = box_call(o, answer, why, &runaway, &used);
				spent += used;
				const int64_t slice = step_slice();
				if(!ok){
					// [KIT_PLANE] stage 4: a step past the box's cap (or the batch
					// past its budget), said in the Log of the movement's component:
					// [KIT_ENT_PERF_2] throttled, its inputs answered where it stands
					const bool slow = runaway || why.find("too slow") != ss_::npos;
					const ss_ t = slow ? throttle_hit(b.th, n_in) : ss_();
					if(!b.failed || slow){
						log_w(MODULE, "%s's body (%s): %s%s", cs(pi->second.name),
								cs(b.type), cs(why), cs(slow ? ": "+t : ss_()));
						rec_error(pi->first, slow ? "budget" : "movement", 0,
								b.type, "", why); // [KIT_PLAYTEST_REC]
						uint64_t id = 0;
						size_t comp = 0;
						if(slow && movement_root(b.type, pi->second.scene, id, comp))
							add_log(id, b.type+" too slow: "+pi->second.name+"'s body "+
									t+" ("+why+")");
					}
					b.failed = !slow;
					if(slow){
						b.ack = b.inputs.empty() ? last : b.inputs.back().first;
						network::send(m_server, bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
								",\"s\":"+b.state_json+"}");
					}
					b.inputs.clear();
					break;
				}
				if(n_in > 1 && used * 4 > slice * 3)
					log_w(MODULE, "%s's body (%s): near its budget (%lld of %lld): %s",
							cs(pi->second.name), cs(b.type), (long long)used,
							(long long)slice, cs(throttle_hit(b.th, n_in)));
				else if(throttle_ok(b.th, used, slice, BATCH))
					log_i(MODULE, "%s's body (%s): back to full steps",
							cs(pi->second.name), cs(b.type));
				b.ack = last;
				b.state = json::load_string(answer.c_str());
				b.state_json = answer;
				// [KIT_PLANE] stage 4: the steps' events, the movement's outputs
				if(b.state.is_object() && !b.state.get("events").is_undefined()){
					const json::Value ev = b.state.get("events");
					b.state.del_key("events");
					b.state_json = json_exact(b.state);
					if(ev.is_array() && ev.size() && m_session.running)
						movement_events(b.type, by_of(pi->second.name), pi->second.scene, ev);
				}
				with_vars(b);
				stepped = true;
				// ([KIT_ENT_PERF_2] throttled: one call a tick)
				if(b.th.cap)
					break;
			}
			if(!stepped)
				continue;
			movement_pose(bp.first, b);
			// Out of the World's region: back where it was put
			const json::Value &sp = b.state.get("pos");
			if(sp.is_array() && sp.size() == 3 && sp.at(1).is_number() &&
					sp.at(1).as_number() < WORLD_SECTION_Y0 * WORLD_SECTION - 8){
				log_i(MODULE, "%s fell out of the world", cs(pi->second.name));
				if(b.seat)
					unseat(bp.first, b, false);
				put_body(bp.first, b, b.home[0], b.home[1], b.home[2]);
				continue;
			}
			body_moved(bp.first, b);
			network::send(m_server, bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
					settle_json(b)+",\"s\":"+b.state_json+"}");
			// (last: a death in it may put the body back at a spawn)
			fall_hurt(bp.first, b);
		}
		return spent;
	}

	// [KIT_COMPONENTS] Whether a player can hold it: a seat and a movement on it
	// ([KIT_VEHICLE_MOVEMENTS] or on what it is under)
	bool Module::has_seat(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(m_types[in.type].decl.get("seat").is_true())
				return vehicle_of(e) != nullptr;
		return false;
	}

	bool Module::chair(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(m_types[in.type].decl.get("seat").is_true())
				return vehicle_of(e) == nullptr;
		return false;
	}

	uint64_t Module::table_over(uint64_t id, bool by_chairs_only)
	{
		auto it = m_entities.find(id);
		for(int depth = 0; it != m_entities.end() && it->first > 1 &&
				depth <= MAX_NEST + 2; depth++){
			for(const Instance &in : it->second.comps)
				if(by_chairs_only ? by_chairs(in) :
						m_types[in.type].handlers.count("on_sit") > 0)
					return it->first;
			it = m_entities.find(it->second.parent);
		}
		return 0;
	}

	bool Module::under(uint64_t id, uint64_t top)
	{
		auto it = m_entities.find(id);
		for(int depth = 0; top && it != m_entities.end() && depth <= MAX_NEST + 2;
				depth++){
			if(it->first == top)
				return true;
			it = m_entities.find(it->second.parent);
		}
		return false;
	}

	// The table a chair is under (0: none, or the chair gone)
	uint64_t Module::table_of(uint64_t seat)
	{
		auto it = m_entities.find(seat);
		return it == m_entities.end() ? 0 : table_over(it->second.parent, false);
	}

	// What a chair's view frames: its parameter frame, else its table (0: none,
	// a bench: the game's own camera), and how far down it looks
	uint64_t Module::chair_frame(uint64_t seat, double *pitch)
	{
		auto it = m_entities.find(seat);
		if(it == m_entities.end())
			return 0;
		uint64_t frame = 0;
		for(const Instance &in : it->second.comps){
			if(!m_types[in.type].decl.get("seat").is_true())
				continue;
			const json::Value &f = in.params.get("frame");
			if(f.is_number() && f.as_number() >= 2 &&
					m_entities.count((uint64_t)f.as_number()))
				frame = (uint64_t)f.as_number();
			if(pitch)
				*pitch = num(in.params, "pitch", 45, 0, 90);
			break;
		}
		return frame ? frame : table_over(it->second.parent, false);
	}

	// A click's reach by the chairs: 1 at the table the peer sits at (from any
	// distance: the view is the table's), -1 refused (why): not at theirs, or
	// at one that is its chairs' only and they stand; 0 the reach as ever
	int Module::chair_reach(size_t peer, const Entity &e, ss_ *why)
	{
		auto bi = m_bodies.find(peer);
		if(bi == m_bodies.end() || bi->second.camera)
			return 0;
		const uint64_t seat = bi->second.chair ? bi->second.seat : 0;
		if(const uint64_t fr = seat ? chair_frame(seat) : 0){
			if(under(e.id, fr) || under(e.id, table_of(seat)))
				return 1;
			*why = "Not at this table";
			return -1;
		}
		const uint64_t t = chair(e) ? 0 : table_over(e.id, true);
		if(!t || under(seat, t))
			return 0;
		*why = "Take a chair first";
		return -1;
	}

	// Whether a client part's report, or a UI element's press or text, to what
	// is at a table by its chairs is from one sitting there (or a camera alone)
	bool Module::table_hears(size_t peer, const Entity &e)
	{
		const uint64_t t = table_over(e.id, true);
		auto bi = m_bodies.find(peer);
		return !t || bi == m_bodies.end() || bi->second.camera ||
				(bi->second.chair && under(bi->second.seat, t));
	}

	// on_sit or on_rise (c, by, id: the chair) on the chair and what it is under
	// (now: at once, not queued)
	void Module::sit_runs(const char *handler, size_t peer, uint64_t id, bool now)
	{
		sv_<Run> runs;
		const ss_ by = by_of(m_peers[peer].name);
		auto it = m_entities.find(id);
		for(int depth = 0; m_session.running && it != m_entities.end() &&
				it->first > 1 && depth <= MAX_NEST + 2; depth++){
			for(size_t i = 0; i < it->second.comps.size(); i++){
				if(!m_types[it->second.comps[i].type].handlers.count(handler))
					continue;
				Run r;
				r.entity = it->first;
				r.comp = i;
				r.handler = handler;
				r.by = by;
				r.args.append(by);
				r.args.append((int64_t)id);
				if(now)
					runs.push_back(r);
				else
					queue_run(r);
			}
			it = m_entities.find(it->second.parent);
		}
		for(const Run &r : runs)
			run(r);
	}

	// Those on a chair that goes, or is moved from under what it is under (gone:
	// it or anything over it; null: every chair) stood up while it is still
	// there, on_rise run at once. The caller's entities may be gone after it
	void Module::rise_from(const std::set<uint64_t> *gone)
	{
		sv_<size_t> peers;
		for(auto &b : m_bodies){
			bool goes = b.second.chair && !gone;
			auto it = b.second.chair && gone ? m_entities.find(b.second.seat) :
					m_entities.end();
			for(int depth = 0; !goes && it != m_entities.end() &&
					depth <= MAX_NEST + 2; depth++){
				goes = gone->count(it->first) > 0;
				it = m_entities.find(it->second.parent);
			}
			if(goes)
				peers.push_back(b.first);
		}
		for(size_t peer : peers){
			auto bi = m_bodies.find(peer);
			if(bi != m_bodies.end() && bi->second.chair)
				unseat(peer, bi->second, true, true);
		}
	}

	// Into a chair: the body at it (its place the floor's cell, as a walker's),
	// drawn sitting; from another chair at once, the place they stood kept.
	// simplified: a chair moved under its sitter (a deck's) leaves them where it
	// was; ride_moved's frame would carry them
	void Module::sit(size_t peer, uint64_t id)
	{
		for(auto &o : m_bodies)
			if(o.second.seat == id && o.first != peer){
				log_i(MODULE, "Entity %s: %s sits there already", cs(itos(id)),
						cs(m_peers[o.first].name));
				tell(peer, m_peers[o.first].name+" sits there");
				return;
			}
		Body &b = m_bodies[peer];
		json::Value stood = b.stood;
		if(b.seat && !b.chair)
			unseat(peer, b);
		if(b.chair){
			unseat(peer, b, false);
		} else {
			stood = b.state.deepcopy();
			json::Value vel = json::array();
			for(int k = 0; k < 3; k++)
				vel.append(0.0);
			if(stood.get("vel").is_array())
				stood.set("vel", vel);
		}
		b.seat = id;
		b.chair = true;
		b.stood = stood;
		double w[3];
		Turn wq;
		world_of(m_entities[id], w, &wq);
		json::Value st = json::object(), pos = json::array();
		pos.append(w[0]);
		pos.append(w[1] - 0.5);
		pos.append(w[2]);
		st.set("pos", pos);
		st.set("yaw", wq.yaw());
		b.look_yaw = wq.yaw();
		b.look_pitch = b.dig = 0;
		log_i(MODULE, "%s sits down on entity %s", cs(m_peers[peer].name),
				cs(itos(id)));
		put_body(peer, b, 0, 0, 0, 0, &st);
		set_pose(peer, b);
		sit_runs("on_sit", peer, id);
	}

	// [KIT_USE_ACCESS] Whether a placed peer may use an instance by its
	// use parameter, and why not: all (or none set), owners or nobody.
	// simplified: owners are the owners of the region deciding its cell
	// (kit/region's owner: nobody, the builders or named players, a
	// set_owner's capture), none outside every region; an owner of its
	// own (a name per object) when one is asked for
	bool Module::may_use(size_t peer, const Entity &e, const Instance &in, ss_ *why)
	{
		const ss_ use = jstr(in.params, "use");
		if(use == "nobody"){
			*why = "Locked: used through its links only";
			return false;
		}
		if(use != "owners")
			return true;
		const pv::Vector3DInt32 c = voxel_p(e);
		const Entity *re = nullptr;
		ss_ scene;
		scene_of(e, &scene);
		const Instance *rg = region_at(scene, c.getX(), c.getY(), c.getZ(),
				&re);
		if(rg && owns(peer, rg->state.get("owners"), re))
			return true;
		*why = "Locked: its owners' only";
		return false;
	}

	void Module::seat(size_t peer, uint64_t id)
	{
		Body &b = m_bodies[peer];
		// [KIT_VEHICLE_MOVEMENTS] one holder a vehicle, whichever of its seats
		Entity *ve = vehicle_of(id);
		if(!ve)
			return sit(peer, id);
		Entity &e = *ve;
		for(auto &o : m_bodies)
			if(o.second.seat && vehicle_of(o.second.seat) == ve && o.first != peer){
				log_i(MODULE, "Entity %s: %s is in it already", cs(itos(id)),
						cs(m_peers[o.first].name));
				return;
			}
		// ([KIT_GUIDE_STATIONS] or a bot)
		for(auto &bs : m_bot_seats){
			auto bi = m_entities.find(bs.first);
			if(bi != m_entities.end() && vehicle_of(bs.second.seat) == ve){
				log_i(MODULE, "Entity %s: %s is in it already", cs(itos(id)),
						cs(bot_name(bi->second)));
				return;
			}
		}
		if(b.seat)
			unseat(peer, b, false);
		if(!m_seat_home.count(e.id) && !m_drives.count(e.id))
			m_seat_home[e.id] = home_of(e);
		b.seat = id;
		double w[3];
		Turn wq;
		world_of(m_drives.count(e.id) ? m_entities[id] : e, w, &wq);
		json::Value st = json::object(), pos = json::array();
		pos.append(w[0]);
		pos.append(w[1] - 0.5);
		pos.append(w[2]);
		st.set("pos", pos);
		st.set("yaw", wq.yaw());
		log_i(MODULE, "%s takes the seat of entity %s", cs(m_peers[peer].name),
				cs(itos(id)));
		put_body(peer, b, 0, 0, 0, 0, &st);
	}

	// A player's own target of kit/controls' frame let go as they leave the chair
	// it is on (or 0: a game's end there): else it hides what everyone's frames
	void Module::drop_frame(size_t peer, uint64_t chair)
	{
		uint64_t holder = 0;
		size_t comp = 0;
		if(!scene_instance("kit/controls", m_peers[peer].scene, &holder, &comp))
			return;
		json::Value &state = m_entities[holder].comps[comp].state;
		const ss_ me = itos(m_peers[peer].player);
		const json::Value &own = state.get("frame").get("targets").get(me);
		if(!own.is_number() || (own.as_number() != 0 && own.as_number() != chair))
			return;
		json::Value f = state.get("frame").deepcopy(), t = json::object();
		for(json::Iterator it(state.get("frame").get("targets")); it; ++it)
			if(it.key() != me)
				t.set(it.key(), *it);
		f.set("targets", t);
		state.set("frame", f);
		m_runtime_dirty = true;
	}

	// Out of the seat: beside it (its right, its left, behind, on it),
	// standing; put: the client told; now: a chair's on_rise at once
	void Module::unseat(size_t peer, Body &b, bool put, bool now)
	{
		const uint64_t id = b.seat, ride = b.ride;
		b.seat = 0;
		b.ride = 0;
		// [KIT_TABLE_IN_WORLD] up from a chair: where they stood
		if(b.chair){
			const json::Value stood = b.stood;
			b.chair = false;
			b.stood = json::Value();
			log_i(MODULE, "%s rises from entity %s", cs(m_peers[peer].name),
					cs(itos(id)));
			if(put)
				put_body(peer, b, 0, 0, 0, 0, &stood);
			set_pose(peer, b);
			drop_frame(peer, id);
			sit_runs("on_rise", peer, id, now);
			return;
		}
		log_i(MODULE, "%s leaves the seat of entity %s", cs(m_peers[peer].name),
				cs(itos(id)));
		// The drive's input let go
		auto di = m_drives.find(ride);
		if(di != m_drives.end())
			di->second.input.clear();
		Entity *ve = vehicle_of(id);
		if(!put || !ve)
			return;
		// [KIT_VEHICLE_MOVEMENTS] Off a steered one's seat: a metre to the seat's
		// right, standing in the frame of the free object it is on
		if(ride){
			const Entity &se = m_entities[id];
			uint64_t deck = 0;
			for(auto pi = m_entities.find(id); pi != m_entities.end() && !deck;
					pi = m_entities.find(pi->second.parent))
				if(m_free_objects.count(pi->first))
					deck = pi->first;
			double w[3];
			Turn q;
			world_of(se, w, &q);
			const double a = q.yaw() * 3.14159265358979323846 / 180;
			w[0] += std::cos(a);
			w[2] -= std::sin(a);
			json::Value st = json::object(), pos = json::array();
			pos.append(w[0]);
			pos.append(w[1] - 0.45);
			pos.append(w[2]);
			st.set("pos", pos);
			st.set("yaw", 0.0);
			if(deck){
				// The feet in the deck's frame: the deck's top under them
				double o[3], l[3];
				Turn dq;
				world_of(m_entities[deck], o, &dq);
				for(int k = 0; k < 3; k++)
					l[k] = w[k] - o[k];
				dq.inverse().apply(l);
				l[1] -= 0.45;
				json::Value at = json::array(), vel = json::array();
				for(int k = 0; k < 3; k++){
					at.append(l[k]);
					vel.append(0.0);
				}
				st.set("frame", (int64_t)deck);
				st.set("at", at);
				st.set("vel", vel);
				st.set("ground", true);
			}
			put_body(peer, b, 0, 0, 0, 0, &st);
			return;
		}
		const Entity &e = *ve;
		double w[3];
		Turn wq;
		world_of(e, w, &wq);
		const double a = wq.yaw() * 3.14159265358979323846 / 180;
		const Instance *mv = movement_on(e);
		const double d = (mv ? num(body_decl(mv->type), "r", 1, 0.05, 8) : 1) + 1;
		double x = w[0] + std::cos(a) * d, z = w[2] - std::sin(a) * d;
		const double y = std::floor(w[1] + 0.5);
		put_body(peer, b, x, y, z);
	}

	void Module::on_exit_u(const network::Packet &packet)
	{
		auto pi = m_peers.find(packet.sender);
		if(pi == m_peers.end() || !act_allowed(pi->second))
			return;
		auto bi = m_bodies.find(packet.sender);
		if(bi == m_bodies.end() || !bi->second.seat)
			return;
		unseat(packet.sender, bi->second);
	}

	// [KIT_PAUSE_ALONE] "kit:menu" "open" or "closed": the player's pause menu
	// (or a page of it) up or not. Any round's: the flag goes with them
	void Module::on_menu(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		auto pi = m_peers.find(packet.sender);
		const bool open = packet.data == "open";
		if(pi == m_peers.end() || pi->second.menu == open ||
				(!open && packet.data != "closed"))
			return;
		pi->second.menu = open;
		if(peer_logs(packet.sender))
			log_i(MODULE, "[KIT_PAUSE_ALONE] %s's pause menu %s",
					cs(pi->second.name), open ? "open" : "closed");
	}

	void Module::pause_tick()
	{
		if(!m_session.running){
			m_pauses.clear();
			return;
		}
		// (each scene's counting players and whether the last one's menu is up)
		std::map<ss_, std::pair<int, const Peer*>> in;
		for(auto &p : m_peers){
			const Peer &pe = p.second;
			auto bi = m_bodies.find(p.first);
			if(!pe.player || pe.still || pe.editing || bi == m_bodies.end() ||
					!bi->second.put)
				continue;
			auto &s = in[pe.scene];
			s.first++;
			s.second = &pe;
		}
		std::set<ss_> want;
		for(auto &s : in)
			if(s.second.first == 1 && s.second.second->menu &&
					game_rules(s.first).get("pause_alone").is_true())
				want.insert(s.first);
		const int64_t now = now_us();
		for(auto &ps : m_pauses){
			Pause &pa = ps.second;
			if(!pa.since || want.count(ps.first))
				continue;
			const int64_t d = now - pa.since;
			pa.lag += d;
			pa.since = 0;
			// Its timers on by the pause (a creature asleep: its wake's)
			for(auto &ep : m_entities){
				if(asleep(ep.first) || scene_name_of(ep.second) != ps.first)
					continue;
				for(Instance &i : ep.second.comps)
					for(Instance::Timer &t : i.timers)
						t.due_us += d;
			}
			const auto c = in.find(ps.first);
			log_i(MODULE, "[KIT_PAUSE_ALONE] Scene %s runs again after %.1f s (%s)",
					cs(ps.first), d * 1e-6, c == in.end() ? "nobody in it counts" :
					c->second.first > 1 ? "another player came in" : "the menu closed");
		}
		for(const ss_ &s : want){
			Pause &pa = m_pauses[s];
			if(pa.since)
				continue;
			pa.since = now;
			log_i(MODULE, "[KIT_PAUSE_ALONE] Scene %s paused: %s, alone in it, has "
					"the pause menu open", cs(s), cs(in[s].second->name));
		}
	}

	// Stop: everyone out of the seats, the vehicles (and what c:move moved,
	// [KIT_CTF]) back
	void Module::seats_home()
	{
		m_bot_seats.clear(); // [KIT_GUIDE_STATIONS]
		for(auto &bp : m_bodies){
			if(bp.second.seat)
				unseat(bp.first, bp.second);
			// [KIT_CTF] c:speed's factors gone, [KIT_BODY_VARS] c:body_var's
			bp.second.speed = 1;
			bp.second.vars = json::object();
			bp.second.pub = json::object();
			with_vars(bp.second);
			movement_pose(bp.first, bp.second);
		}
		for(auto &h : m_seat_home){
			auto it = m_entities.find(h.first);
			if(it == m_entities.end())
				continue;
			Entity &e = it->second;
			home_put(e, h.second);
			place_nodes(e.id);
		}
		m_seat_home.clear();
		m_play_params.clear();
		m_player_params.clear(); // [KIT_PLAYER_PARAMS]
		// [KIT_CARRY_ATTACH] nothing on a player past Stop
		sv_<uint64_t> on;
		for(auto &a : m_attached)
			on.push_back(a.first);
		for(uint64_t id : on)
			detach(id, "Stop");
	}
// vim: set noet ts=4 sw=4:
