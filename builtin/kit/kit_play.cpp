// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [KIT_CPP_SPLIT] Kit's play, out of kit.cpp: free objects, own grids
// and ships; players, nodes and replication; fx and env; the items'
// providers, rights and teams, voxel writes, timers, zones, on_tick and
// its meter; rounds, bodies, controls, music and input; drives and
// snapshots; creatures and bots; fog; seats; items, sounds, weaves,
// combat, inventory and actions; orders, UI presses, join and leave.
// module.h declares these
#include "kit/module.h"

namespace kit {

	void Module::free_boxes(FreeCells &g, sv_<float> &out)
	{
		auto put = [&](int x0, int y0, int z0, int x1, int y1, int z1){
			out.push_back(g.a[0] + x0 - 0.5f);
			out.push_back(g.a[1] + y0 - 0.5f);
			out.push_back(g.a[2] + z0 - 0.5f);
			out.push_back(g.a[0] + x1 + 0.5f);
			out.push_back(g.a[1] + y1 + 0.5f);
			out.push_back(g.a[2] + z1 + 0.5f);
		};
		for(int y = 0; y < g.n[1]; y++)
		for(int z = 0; z < g.n[2]; z++)
		for(int x = 0; x < g.n[0]; x++){
			if(g.at(x, y, z) != 1)
				continue;
			int x1 = x, z1 = z, y1 = y;
			while(x1 + 1 < g.n[0] && g.at(x1 + 1, y, z) == 1)
				x1++;
			auto row = [&](int zz, int yy){
				for(int i = x; i <= x1; i++)
					if(g.at(i, yy, zz) != 1)
						return false;
				return true;
			};
			while(z1 + 1 < g.n[2] && row(z1 + 1, y))
				z1++;
			auto plane = [&](int yy){
				for(int k = z; k <= z1; k++)
					if(!row(k, yy))
						return false;
				return true;
			};
			while(y1 + 1 < g.n[1] && plane(y1 + 1))
				y1++;
			for(int j = y; j <= y1; j++)
			for(int k = z; k <= z1; k++)
			for(int i = x; i <= x1; i++)
				g.at(i, j, k) = 2;
			put(x, y, z, x1, y1, z1);
		}
	}

	// The prefab's voxels as a model of the scene's (its registry's ids; a
	// voxel it has not is empty), made once. A shape's own boxes for the bodies,
	// as a world cell's
	void Module::free_model(voxel_objects::Instance *vo, main_context::SceneReference ref,
			const ss_ &model, const json::Value &vx)
	{
		if(vo->get_model(model))
			return;
		const json::Value &kinds = vx.get("kinds"), &runs = vx.get("runs");
		FreeCells g;
		for(unsigned k = 0; k < 3; k++){
			g.n[k] = (int)vx.get("size").at(k).as_number();
			g.a[k] = (int)vx.get("at").at(k).as_number();
		}
		g.solid.assign((size_t)g.n[0] * g.n[1] * g.n[2], 0);
		struct Kind
		{
			interface::VoxelTypeId id = 0;
			uint8_t param = 0, tint = 0;
			bool solid = false;
			sv_<float> shape;
		};
		sv_<Kind> ks;
		size_t unknown = 0;
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			for(unsigned i = 0; i < kinds.size(); i++){
				const json::Value &c = kinds.at(i);
				Kind k;
				interface::VoxelName vn;
				vn.block_name = c.at(0u).as_string();
				k.param = (uint8_t)c.at(1u).as_number();
				k.tint = (uint8_t)c.at(2u).as_number();
				const interface::VoxelDefinition *d = w->get_voxel_reg()->get(vn);
				if(d && vn.block_name != "air"){
					k.id = d->id;
					k.solid = d->physically_solid;
					k.shape = d->collision_boxes;
					const size_t vi = d->variant_of_param[k.param];
					if(vi < d->variants.size() &&
							!d->variants[vi].collision_boxes.empty())
						k.shape = d->variants[vi].collision_boxes;
				} else if(!d){
					unknown++;
				}
				ks.push_back(k);
			}
		});
		sv_<float> boxes;
		voxel_objects::Model *m = vo->create_model(model, g.n[0], g.n[1], g.n[2]);
		size_t cell = 0;
		for(unsigned r = 0; r + 1 < runs.size(); r += 2){
			const size_t count = (size_t)runs.at(r).as_number();
			const Kind &k = ks[(size_t)runs.at(r + 1).as_number()];
			for(size_t c = 0; c < count; c++, cell++){
				if(!k.id)
					continue;
				const int x = (int)(cell % g.n[0]);
				const int z = (int)(cell / g.n[0] % g.n[2]);
				const int y = (int)(cell / g.n[0] / g.n[2]);
				m->set_voxel_state(x, y, z, k.id, k.param, k.tint);
				if(!k.solid)
					continue;
				if(k.shape.empty()){
					g.at(x, y, z) = 1;
					continue;
				}
				for(size_t b = 0; b + 6 <= k.shape.size(); b += 6)
					for(size_t q = 0; q < 6; q++)
						boxes.push_back(k.shape[b + q] +
								g.a[q % 3] + (q % 3 == 0 ? x : q % 3 == 1 ? y : z));
			}
		}
		free_boxes(g, boxes);
		if(boxes.size() > MAX_FREE_BOXES * 6){
			log_w(MODULE, "The free object %s has %zu boxes: its whole box is "
					"what bodies meet", cs(model), boxes.size() / 6);
			boxes = {g.a[0] - 0.5f, g.a[1] - 0.5f, g.a[2] - 0.5f,
					g.a[0] + g.n[0] - 0.5f, g.a[1] + g.n[1] - 0.5f,
					g.a[2] + g.n[2] - 0.5f};
		}
		m_free_boxes[model] = boxes;
		vo->commit();
		log_i(MODULE, "A free object's model %s: %ix%ix%i, %zu boxes%s", cs(model),
				g.n[0], g.n[1], g.n[2], boxes.size() / 6, unknown ?
				", voxels the scene has not left out" : "");
	}

	void Module::sync_free_objects()
	{
		voxel_objects::Interface *iv = nullptr;
		voxel_objects::access(m_server, [&](voxel_objects::Interface *i){ iv = i; });
		if(!iv)
			return;
		// [KIT_MOVING_OBJECTS] The rows, the nodes: at rest (free_bodies_tick()
		// moves the collision)
		AtRest rest(m_at_rest);
		std::set<uint64_t> wanted;
		std::map<main_context::SceneReference, std::set<ss_>> used;
		for(auto &x : m_entities){
			const Entity &e = x.second;
			// [KIT_AIRSHIPS] a copy made in play (c:spawn of a prefab with voxels) too
			if(e.kind == "player" || !e.has_pos || !is_free(e))
				continue;
			const ss_ of = jstr(e.prefab, "of");
			const json::Value *pf = prefab(of);
			main_context::SceneReference ref = scene_of(e);
			if(!pf || !ref || !pf->get("voxels").is_object())
				continue;
			bool has_world = false;
			voxelworld::access(m_server, [&](voxelworld::Interface *w){
				has_world = w->get_instance(ref) != nullptr;
			});
			if(!has_world)
				continue;
			voxel_objects::Instance *vo = iv->get_instance(ref);
			if(!vo)
				vo = iv->create_instance(ref);
			uint32_t h = 2166136261u;
			for(char c : of)
				h = (h ^ (unsigned char)c) * 16777619u;
			char hex[16];
			snprintf(hex, sizeof hex, "%08x", h);
			const ss_ shared = "kitfree_"+ss_(hex)+"_"+itos(voxels_version(*pf));
			const json::Value &vx = pf->get("voxels");
			double w[3], wy, wp, wr;
			Turn wq;
			world_of(e, w, &wq);
			wq.angles(wy, wp, wr);
			const magic::Quaternion q = wq.q();
			double corner[3] = {vx.get("at").at(0u).as_number() - 0.5,
					vx.get("at").at(1u).as_number() - 0.5,
					vx.get("at").at(2u).as_number() - 0.5};
			// [KIT_AIRSHIPS] its own voxels once their model is made
			ss_ model = shared, boxes = shared;
			auto oi = m_own.find(e.id);
			if(oi != m_own.end() && oi->second.made){
				model = own_model(e.id);
				boxes = oi->second.boxes;
				for(int k = 0; k < 3; k++)
					corner[k] = oi->second.a[k] - 0.5;
			} else {
				free_model(vo, ref, shared, vx);
			}
			const double corner0[3] = {corner[0], corner[1], corner[2]};
			wq.apply(corner);
			const magic::Vector3 pos(w[0] + corner[0], w[1] + corner[1],
					w[2] + corner[2]);
			auto it = m_free_objects.find(e.id);
			if(it != m_free_objects.end() && (it->second.ref != ref ||
					it->second.model != model)){
				if(iv->get_instance(it->second.ref))
					iv->get_instance(it->second.ref)->remove_object(it->second.node);
				m_free_objects.erase(it);
				it = m_free_objects.end();
			}
			const std::array<double, 6> place = {{w[0], w[1], w[2], wy, wp, wr}};
			if(it == m_free_objects.end()){
				FreeObject o;
				o.ref = ref;
				o.model = model;
				o.boxes = boxes;
				o.node = vo->create_object(model, pos, q);
				o.place = place;
				std::copy(corner0, corner0 + 3, o.corner);
				m_free_objects[e.id] = o;
				log_i(MODULE, "The free object of %s: entity %s, model %s, at "
						"%.3f,%.3f,%.3f yaw %.3f pitch %.3f roll %.3f, node at "
						"%.4f,%.4f,%.4f turn %.5f,%.5f,%.5f,%.5f", cs(of),
						cs(itos(e.id)), cs(model), w[0], w[1], w[2], wy, wp, wr,
						pos.x_, pos.y_, pos.z_, q.w_, q.x_, q.y_, q.z_);
			} else if(it->second.place != place){
				it->second.place = place;
				std::copy(corner0, corner0 + 3, it->second.corner);
				const uint node = it->second.node;
				main_context::access(m_server, ref, [&](magic::Scene *sc){
					magic::Node *n = sc->GetNode(node);
					if(n){
						n->SetPosition(pos);
						n->SetRotation(q);
					}
				});
				log_i(MODULE, "The free object of entity %s moved to %.3f,%.3f,%.3f "
						"yaw %.3f pitch %.3f roll %.3f, node at %.4f,%.4f,%.4f turn "
						"%.5f,%.5f,%.5f,%.5f", cs(itos(e.id)), w[0], w[1], w[2], wy,
						wp, wr, pos.x_, pos.y_, pos.z_, q.w_, q.x_, q.y_, q.z_);
			}
			m_free_objects[e.id].boxes = boxes;
			wanted.insert(e.id);
			used[ref].insert(model);
			m_free_models[ref].insert(model);
		}
		for(auto it = m_free_objects.begin(); it != m_free_objects.end();){
			if(wanted.count(it->first)){
				++it;
				continue;
			}
			if(iv->get_instance(it->second.ref))
				iv->get_instance(it->second.ref)->remove_object(it->second.node);
			log_i(MODULE, "The free object of entity %s is gone", cs(itos(it->first)));
			it = m_free_objects.erase(it);
		}
		// [KIT_AIRSHIPS] the own voxels of what is no free object any more
		for(auto it = m_own.begin(); it != m_own.end();){
			if(wanted.count(it->first)){
				++it;
				continue;
			}
			m_free_boxes.erase(it->second.boxes);
			it = m_own.erase(it);
		}
		// The versions nothing shows any more
		for(auto &sm : m_free_models){
			for(auto it = sm.second.begin(); it != sm.second.end();){
				if(used[sm.first].count(*it)){
					++it;
					continue;
				}
				if(iv->get_instance(sm.first))
					iv->get_instance(sm.first)->remove_model(*it);
				log_i(MODULE, "A free object's model %s is no longer in use", cs(*it));
				it = sm.second.erase(it);
			}
		}
	}

	// [KIT_MOVING_OBJECTS] Each tick the collision of what moves follows, its node
	// staying where its row says; back there when it stops moving
	void Module::free_bodies_tick()
	{
		for(auto &f : m_free_objects){
			auto it = m_entities.find(f.first);
			if(it == m_entities.end())
				continue;
			const bool moving = moves(it->second);
			if(!moving && !f.second.body_moved)
				continue;
			f.second.body_moved = moving;
			double w[3];
			Turn q;
			world_of(it->second, w, &q);
			double c[3] = {f.second.corner[0], f.second.corner[1], f.second.corner[2]};
			q.apply(c);
			voxel_objects::access(m_server, f.second.ref,
					[&](voxel_objects::Instance *vo){
				vo->set_body_pose(f.second.node, magic::Vector3(w[0] + c[0],
						w[1] + c[1], w[2] + c[2]), q.q());
			});
		}
	}

	// A voxel's solid shape as an object's boxes take it: solid, and its boxes
	// about the cell's middle (none: the whole cell)
	void Module::cell_shape(interface::VoxelRegistry *reg, interface::VoxelTypeId id,
			uint8_t param, bool &solid, sv_<float> &shape)
	{
		solid = false;
		shape.clear();
		const interface::VoxelDefinition *d = id ? reg->get(id) : nullptr;
		if(!d)
			return;
		solid = d->physically_solid;
		shape = d->collision_boxes;
		const size_t vi = d->variant_of_param[param];
		if(vi < d->variants.size() && !d->variants[vi].collision_boxes.empty())
			shape = d->variants[vi].collision_boxes;
	}

	// The copy's prefab's cells in a new grid, its box in the cube's middle;
	// false: a prefab larger than the cube
	bool Module::own_grid(const Entity &e, OwnGrid &g, ss_ &why)
	{
		const json::Value *pf = prefab(jstr(e.prefab, "of"));
		if(!pf || !pf->get("voxels").is_object()){
			why = "It has no voxels";
			return false;
		}
		const json::Value &vx = pf->get("voxels");
		int n[3];
		for(unsigned k = 0; k < 3; k++){
			n[k] = (int)vx.get("size").at(k).as_number();
			if(n[k] > OWN_SIDE){
				why = "Larger than "+itos(OWN_SIDE)+" voxels a side: not built on";
				return false;
			}
			g.a[k] = (int)vx.get("at").at(k).as_number() - (OWN_SIDE - n[k]) / 2;
		}
		const int o[3] = {(OWN_SIDE - n[0]) / 2, (OWN_SIDE - n[1]) / 2,
				(OWN_SIDE - n[2]) / 2};
		g.v.assign((size_t)OWN_SIDE * OWN_SIDE * OWN_SIDE, OwnCell());
		const json::Value &kinds = vx.get("kinds"), &runs = vx.get("runs");
		sv_<OwnCell> ks;
		interface::VoxelTypeId core = 0;
		voxelworld::access(m_server, scene_of(e), [&](voxelworld::Instance *w){
			for(unsigned i = 0; i < kinds.size(); i++){
				const json::Value &c = kinds.at(i);
				interface::VoxelName vn;
				vn.block_name = c.at(0u).as_string();
				const interface::VoxelDefinition *d = w->get_voxel_reg()->get(vn);
				OwnCell k;
				if(d && vn.block_name != "air"){
					k.id = d->id;
					k.param = (uint8_t)c.at(1u).as_number();
					k.tint = (uint8_t)c.at(2u).as_number();
				}
				ks.push_back(k);
			}
			interface::VoxelName cn;
			cn.block_name = CORE_VOXEL;
			const interface::VoxelDefinition *d = w->get_voxel_reg()->get(cn);
			core = d ? d->id : 0;
		});
		size_t cell = 0;
		for(unsigned r = 0; r + 1 < runs.size(); r += 2){
			const size_t count = (size_t)runs.at(r).as_number();
			const size_t ki = (size_t)runs.at(r + 1).as_number();
			for(size_t c = 0; c < count; c++, cell++){
				if(ki >= ks.size() || !ks[ki].id)
					continue;
				const int x = (int)(cell % n[0]) + o[0];
				const int z = (int)(cell / n[0] % n[2]) + o[2];
				const int y = (int)(cell / n[0] / n[2]) + o[1];
				const int i = x + OWN_SIDE * (y + OWN_SIDE * z);
				g.v[i] = ks[ki];
				if(core && ks[ki].id == core && g.core < 0)
					g.core = i;
			}
		}
		return true;
	}

	// Its model and boxes made again from the grid: the model's changed cells
	// (all of them the first time), the boxes under a new name
	void Module::own_rebuild(uint64_t id, OwnGrid &g)
	{
		auto fi = m_free_objects.find(id);
		if(fi == m_free_objects.end())
			return;
		const int64_t t0 = interface::os::time_us();
		const main_context::SceneReference ref = fi->second.ref;
		const ss_ model = own_model(id);
		const int S = OWN_SIDE;
		size_t written = 0;
		interface::VoxelRegistry *reg = nullptr;
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			reg = w->get_voxel_reg();
		});
		if(!reg)
			return;
		voxel_objects::access(m_server, ref, [&](voxel_objects::Instance *vo){
			voxel_objects::Model *m = vo->get_model(model);
			auto put = [&](int i){
				const OwnCell &c = g.v[i];
				m->set_voxel_state(i % S, i / S % S, i / (S * S), c.id, c.param, c.tint);
				written++;
			};
			if(!m){
				m = vo->create_model(model, S, S, S);
				for(int i = 0; i < S * S * S; i++)
					if(g.v[i].id)
						put(i);
			} else {
				for(int i : g.changed)
					put(i);
			}
			vo->commit();
		});
		const int64_t t1 = interface::os::time_us();
		FreeCells c;
		for(int k = 0; k < 3; k++){
			c.n[k] = S;
			c.a[k] = g.a[k];
		}
		c.solid.assign((size_t)S * S * S, 0);
		sv_<float> boxes, shape;
		size_t voxels = 0;
		for(int i = 0; i < S * S * S; i++){
			const OwnCell &v = g.v[i];
			if(!v.id)
				continue;
			voxels++;
			bool solid;
			cell_shape(reg, v.id, v.param, solid, shape);
			if(!solid)
				continue;
			const int x = i % S, y = i / S % S, z = i / (S * S);
			if(shape.empty()){
				c.at(x, y, z) = 1;
				continue;
			}
			for(size_t b = 0; b + 6 <= shape.size(); b += 6)
				for(size_t q = 0; q < 6; q++)
					boxes.push_back(shape[b + q] + g.a[q % 3] +
							(q % 3 == 0 ? x : q % 3 == 1 ? y : z));
		}
		free_boxes(c, boxes);
		if(boxes.size() > MAX_FREE_BOXES * 6)
			boxes = {g.a[0] - 0.5f, g.a[1] - 0.5f, g.a[2] - 0.5f,
					g.a[0] + S - 0.5f, g.a[1] + S - 0.5f, g.a[2] + S - 0.5f};
		m_free_boxes.erase(g.boxes);
		g.boxes = model+"."+itos(++g.rev);
		m_free_boxes[g.boxes] = boxes;
		const size_t changed = g.made ? g.changed.size() : voxels;
		const double waited = (t0 - g.since) / 1000.0;
		g.made = true;
		g.dirty = false;
		g.changed.clear();
		sync_free_objects();
		log_i(MODULE, "[KIT_AIRSHIPS] entity %s's own voxels rebuilt (rev %i): %zu "
				"changed, %zu voxels, %zu written, %zu boxes; model %.1f ms, boxes %.1f "
				"ms; waited %.0f ms", cs(itos(id)), g.rev, changed, voxels, written,
				boxes.size() / 6, (t1 - t0) / 1000.0,
				(interface::os::time_us() - t1) / 1000.0, waited);
	}

	void Module::own_tick()
	{
		const int64_t now = interface::os::time_us();
		if(now - m_own_rebuilt_at < OWN_REBUILD_GAP)
			return;
		OwnGrid *best = nullptr;
		uint64_t best_id = 0;
		for(auto &o : m_own)
			if(o.second.dirty && (!best || o.second.since < best->since))
				best = &o.second, best_id = o.first;
		if(!best)
			return;
		m_own_rebuilt_at = now;
		own_rebuild(best_id, *best);
	}

	// The kit/hull on a free copy's root: who builds on it, what a voxel costs
	const Instance* Module::hull_of(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(in.type == HULL_TYPE)
				return &in;
		return nullptr;
	}

	// [KIT_RTS] A team entity's name (its team type's name param)
	ss_ Module::team_name(uint64_t team)
	{
		auto it = m_entities.find(team);
		if(it != m_entities.end())
			for(const Instance &in : it->second.comps)
				if(m_types[in.type].team)
					return jstr(in.params, "name");
		return "";
	}

	// The team a player is in (0: none)
	uint64_t Module::team_of_player(uint64_t player)
	{
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].team && in_team(player, p.first))
					return p.first;
		return 0;
	}

	// The player's kit/wallet (nullptr: none)
	Instance* Module::wallet_of(uint64_t player)
	{
		auto it = m_entities.find(player);
		if(it == m_entities.end())
			return nullptr;
		for(Instance &in : it->second.comps)
			if(in.type == WALLET_TYPE)
				return &in;
		return nullptr;
	}

	void Module::on_obuild_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !act_allowed(pi->second))
			return;
		auto refuse = [&](const ss_ &why){
			auto p = m_peers.find(peer);
			if(p == m_peers.end())
				return;
			tell(peer, why);
			if(log_refusal(p->second, why))
				log_i(MODULE, "[KIT_AIRSHIPS] a build on an object by %s refused: %s",
						cs(p->second.name), cs(why));
		};
		if(waiting_refused(pi->second, "build"))
			return;
		if(!m_session.running)
			return refuse("The game is not running");
		const json::Value j = packet.data.size() < 512 ?
				json::load_string(packet.data.c_str()) : json::null();
		const json::Value &cj = j.get("cell");
		const ss_ voxel = jstr(j, "voxel");
		const int64_t param = json::jint(j, "param", 0), tint = json::jint(j, "tint", 0);
		bool ok = j.get("id").is_number() && cj.is_array() && cj.size() == 3 &&
				param >= 0 && param < 256 && tint >= 0 && tint < 16 && !voxel.empty();
		int cell[3] = {0, 0, 0};
		for(unsigned k = 0; ok && k < 3; k++){
			ok = cj.at(k).is_number() && std::fabs(cj.at(k).as_number()) < 1000;
			cell[k] = ok ? (int)std::floor(cj.at(k).as_number() + 0.5) : 0;
		}
		if(!ok)
			return refuse("Not a build");
		const uint64_t id = (uint64_t)std::max(0.0, j.get("id").as_number());
		auto ei = m_entities.find(id);
		auto fi = m_free_objects.find(id);
		if(ei == m_entities.end() || fi == m_free_objects.end())
			return refuse("Nothing to build on");
		const Entity &e = ei->second;
		ss_ scene;
		scene_of(e, &scene);
		if(scene != pi->second.scene)
			return refuse("In another scene");
		// Within reach: the cell where the object is now (a use's range and the
		// cube's half, as a client aims from its eye at a moving deck)
		double w[3];
		Turn q;
		world_of(e, w, &q);
		double cw[3] = {(double)cell[0], (double)cell[1], (double)cell[2]};
		q.apply(cw);
		double d2 = 0;
		for(int k = 0; k < 3; k++){
			cw[k] += w[k];
			d2 += (cw[k] - pi->second.pos[k]) * (cw[k] - pi->second.pos[k]);
		}
		const double reach = m_host.use_range + 4;
		if(d2 > reach * reach)
			return refuse("Too far away");
		const bool dig = voxel == "air";
		const Instance *hull = hull_of(e);
		const uint64_t me = pi->second.player;
		if(!pi->second.editing){
			if(!hull)
				return refuse("Protected: nobody builds on this");
			const ss_ rule = jstr(hull->params, "build");
			const uint64_t owner = (uint64_t)std::max<int64_t>(0,
					json::jint(hull->state, "owner", 0));
			const bool mine = me && owner == me;
			const uint64_t team = owner ? team_of_player(owner) : 0;
			if(!(rule == "anyone" || (rule == "owner" && mine) ||
					(rule == "team" && (mine || (team && in_team(me, team))))))
				return refuse(rule == "nobody" ? "Protected: nobody builds on this" :
						rule == "team" ? "Not your team's" : "Not yours");
			const json::Value r = game_rules(pi->second.scene);
			if(!r.get(dig ? "dig" : "place").is_true())
				return refuse(dig ? "No digging in this game" : "No placing in this game");
		}
		interface::VoxelTypeId vid = 0, core = 0;
		bool placeable = false;
		voxelworld::access(m_server, scene_of(e), [&](voxelworld::Instance *vw){
			interface::VoxelName n;
			n.block_name = voxel;
			const interface::VoxelDefinition *d = vw->get_voxel_reg()->get(n);
			placeable = d != nullptr;
			vid = d && !dig ? d->id : 0;
			n.block_name = CORE_VOXEL;
			d = vw->get_voxel_reg()->get(n);
			core = d ? d->id : 0;
		});
		if(!placeable)
			return refuse("Not a voxel to build with");
		ss_ gwhy;
		OwnGrid *gp = own_of(e, gwhy);
		if(!gp)
			return refuse(gwhy);
		OwnGrid &g = *gp;
		int l[3];
		for(int k = 0; k < 3; k++){
			l[k] = cell[k] - g.a[k];
			if(l[k] < 0 || l[k] >= OWN_SIDE)
				return refuse("A ship is "+itos(OWN_SIDE)+" voxels a side at most");
		}
		const int i = l[0] + OWN_SIDE * (l[1] + OWN_SIDE * l[2]);
		OwnCell &c = g.v[i];
		// [KIT_AIRSHIPS] stage 3: a part held (a kit/shop's with mount) goes on
		// that face instead of a voxel
		Instance *hw = !dig && !pi->second.editing && hull ? wallet_of(me) : nullptr;
		if(hw && !jstr(hw->state, "part").empty()){
			if(c.id)
				return refuse("Taken");
			ss_ why;
			if(!mount_part(e, g, i, jstr(hw->state, "part"), "player:"+itos(me), why))
				return refuse(why);
			hw->state.set("part", "");
			auto pe = m_entities.find(me);
			for(size_t k = 0; pe != m_entities.end() && k < pe->second.comps.size(); k++)
				if(&pe->second.comps[k] == hw)
					replicate_state(pe->second, k, "part");
			m_runtime_dirty = true;
			return;
		}
		ss_ was;
		if(dig){
			if(!c.id)
				return refuse("Nothing there to dig");
			if(i == g.core)
				return refuse("The core stays");
			voxelworld::access(m_server, scene_of(e), [&](voxelworld::Instance *vw){
				const interface::VoxelDefinition *d = vw->get_voxel_reg()->get(c.id);
				was = d ? d->name.block_name : "";
			});
		} else {
			if(c.id)
				return refuse("Taken");
			if(core && vid == core)
				return refuse("One core per ship: it comes with the ship");
			ss_ why;
			if(!place_ready(peer, voxel, &why))
				return refuse(why);
		}
		// The cost of a placed voxel, from the placer's wallet;
		// [KIT_AIRSHIPS_2] none while it is `free` (a kit/shop's
		// free_outside_rounds, out of a round)
		Instance *wl = wallet_of(me);
		const int64_t cost = hull && !dig && !pi->second.editing &&
				!(wl && wl->state.get("free").is_true()) ?
				json::jint(hull->params, "cost", 0) : 0;
		if(cost > 0){
			const int64_t money = wl ? json::jint(wl->state, "money", 0) : 0;
			if(!wl || money < cost)
				return refuse("Not enough money: a voxel costs "+itos(cost)+
						", you have "+itos(money));
			wl->state.set("money", money - cost);
			auto pe = m_entities.find(me);
			for(size_t k = 0; pe != m_entities.end() && k < pe->second.comps.size(); k++)
				if(&pe->second.comps[k] == wl)
					replicate_state(pe->second, k, "money");
			m_runtime_dirty = true;
		}
		c.id = vid;
		c.param = dig ? 0 : (uint8_t)param;
		c.tint = dig ? 0 : (uint8_t)tint;
		g.changed.insert(i);
		g.mass = -1;
		g.hurt.erase(i);
		if(!g.dirty){
			g.dirty = true;
			g.since = interface::os::time_us();
		}
		// [KIT_AIRSHIPS] what was mounted on a dug voxel drops, and what it held to
		// the core is debris
		if(dig){
			drop_mounts(id, g, {i}, "player:"+itos(me));
			ship_destroy(id, g, {}, "player:"+itos(me), pi->second.name+"'s dig");
		}
		const pv::Vector3DInt32 at((int)std::floor(cw[0] + 0.5),
				(int)std::floor(cw[1] + 0.5), (int)std::floor(cw[2] + 0.5));
		log_i(MODULE, "[KIT_AIRSHIPS] %s %s entity %s's cell (%i,%i,%i)%s; "
				"the object at %.2f,%.2f,%.2f", cs(pi->second.name), dig ?
				cs("dug "+was+" from") : cs("placed "+voxel+" on"), cs(itos(id)),
				cell[0], cell[1], cell[2], cost > 0 ? cs(" for "+itos(cost)) : "",
				w[0], w[1], w[2]);
		if(dig)
			dug(peer, at.getX(), at.getY(), at.getZ(), was);
		else
			placed(peer, at.getX(), at.getY(), at.getZ(), voxel);
	}

	// ---- [KIT_AIRSHIPS] Stages 3 to 5 (kit_plan 4s): parts, damage, death by touch

	// A free copy's own grid, its prefab's cells copied the first time (a build,
	// a hit, its parts summed): nullptr if it can't have one (why)
	Module::OwnGrid* Module::own_of(const Entity &e, ss_ &why)
	{
		auto oi = m_own.find(e.id);
		if(oi != m_own.end())
			return &oi->second;
		OwnGrid g;
		if(!own_grid(e, g, why))
			return nullptr;
		log_i(MODULE, "[KIT_AIRSHIPS] entity %s's voxels copied from its prefab %s "
				"(its own from now on)", cs(itos(e.id)), cs(jstr(e.prefab, "of")));
		return &m_own.emplace(e.id, std::move(g)).first->second;
	}

	// Which of its components is its kit/hull
	size_t Module::hull_comp(const Entity &e)
	{
		for(size_t k = 0; k < e.comps.size(); k++)
			if(e.comps[k].type == HULL_TYPE)
				return k;
		return 0;
	}

	interface::VoxelRegistry* Module::registry_of(const Entity &e)
	{
		interface::VoxelRegistry *reg = nullptr;
		voxelworld::access(m_server, scene_of(e), [&](voxelworld::Instance *w){
			reg = w->get_voxel_reg();
		});
		return reg;
	}

	// A ship voxel's mass and toughness (the damage that destroys it) by its
	// material's group: stone is the armour.
	// simplified: by group, not numbers of a material's own; a materials.json
	// field each is the upgrade
	void Module::ship_cell_stats(interface::VoxelRegistry *reg, interface::VoxelTypeId id,
			double &mass, double &tough)
	{
		mass = 1;
		tough = 10;
		const interface::VoxelDefinition *d = reg && id ? reg->get(id) : nullptr;
		const world::Material *m = d ? material_named(d->name.block_name) : nullptr;
		const ss_ g = m ? m->group : ss_();
		if(g == "stone")
			mass = 3, tough = 30;
		else if(g == "dirt" || g == "sand")
			mass = 2, tough = 5;
		else if(g == "leaves" || g == "plant")
			mass = 0.2, tough = 2;
	}

	// Its voxels' mass, summed again after a change, with the box they fill
	double Module::ship_mass(uint64_t id, OwnGrid &g)
	{
		if(g.mass >= 0)
			return g.mass;
		auto ei = m_entities.find(id);
		interface::VoxelRegistry *reg = ei == m_entities.end() ? nullptr :
				registry_of(ei->second);
		const int S = OWN_SIDE;
		g.mass = 0;
		for(int k = 0; k < 3; k++)
			g.lo[k] = S, g.hi[k] = -1;
		std::map<interface::VoxelTypeId, double> masses;
		for(int i = 0; i < S * S * S; i++){
			const interface::VoxelTypeId v = g.v[i].id;
			if(!v)
				continue;
			auto mi = masses.find(v);
			if(mi == masses.end()){
				double m, t;
				ship_cell_stats(reg, v, m, t);
				mi = masses.emplace(v, m).first;
			}
			g.mass += mi->second;
			const int c[3] = {i % S, i / S % S, i / (S * S)};
			for(int k = 0; k < 3; k++)
				g.lo[k] = std::min(g.lo[k], c[k]), g.hi[k] = std::max(g.hi[k], c[k]);
		}
		return g.mass;
	}

	// [KIT_AIRSHIPS] stage 3: the query over a ship's parts its movement reads (p.parts
	// in airship.lua): its voxels' mass by material, its engines' (kit/engine
	// anywhere under it) thrust and lift summed.
	// simplified: the server's only; a drive is stepped here, its rider
	// predicting nothing (4r6), so the client needs none of it
	json::Value Module::ship_parts(uint64_t id)
	{
		json::Value p = json::object();
		auto ei = m_entities.find(id);
		ss_ why;
		OwnGrid *g = ei == m_entities.end() ? nullptr : own_of(ei->second, why);
		if(g)
			p.set("mass", ship_mass(id, *g));
		double thrust = 0, lift = 0;
		int64_t engines = 0;
		for(auto &x : m_entities){
			if(x.first == id || !under_or(x.second, id))
				continue;
			for(const Instance &in : x.second.comps)
				if(in.type == ENGINE_TYPE && in.disabled.empty()){
					const json::Value ps = params_of(in.type, &in);
					thrust += row_num(ps, "thrust");
					lift += row_num(ps, "lift");
					engines++;
				}
		}
		p.set("thrust", thrust);
		p.set("lift", lift);
		p.set("engines", engines);
		return p;
	}

	// A part (a prefab without voxels: kit/airship_engine...) put on a ship's
	// empty cell i, on the face of a voxel beside it (the one under it first):
	// made in play under the ship's root, the hull's, mounted on that voxel
	bool Module::mount_part(const Entity &root, OwnGrid &g, int i, const ss_ &name,
			const ss_ &by, ss_ &why)
	{
		const json::Value *pf = prefab(name);
		if(!pf || pf->get("voxels").is_object() || pf->get("entities").size() < 1 ||
				pf->get("entities").size() > 8){
			why = "Not a part to put on a ship: "+name;
			return false;
		}
		const int S = OWN_SIDE;
		const int x = i % S, y = i / S % S, z = i / (S * S);
		static const int off[6][3] = {{0, -1, 0}, {0, 1, 0}, {-1, 0, 0}, {1, 0, 0},
				{0, 0, -1}, {0, 0, 1}};
		int on = -1;
		for(const auto &o : off){
			const int nx = x + o[0], ny = y + o[1], nz = z + o[2];
			if(nx < 0 || ny < 0 || nz < 0 || nx >= S || ny >= S || nz >= S)
				continue;
			const int j = nx + S * (ny + S * nz);
			if(g.v[j].id){
				on = j;
				break;
			}
		}
		if(on < 0){
			why = "A part goes on a face of the ship";
			return false;
		}
		const size_t n = pf->get("entities").size();
		if(made_count() + n > MAX_MADE || m_entities.size() + n > MAX_ENTITIES){
			why = "The round has made "+itos(MAX_MADE)+" entities";
			return false;
		}
		const double base[3] = {(double)(x + g.a[0]), (double)(y + g.a[1]),
				(double)(z + g.a[2])};
		sv_<json::Value> rows;
		const uint64_t first = m_next_id;
		instantiate(*pf, name, root.id, base, first, rows);
		m_next_id = first + rows.size();
		const size_t hc = hull_comp(root);
		for(const json::Value &row : rows)
			m_pending_ids.insert((uint64_t)json::jint(row, "id", 0));
		sv_<uint64_t> made;
		for(const json::Value &row : rows){
			Entity e;
			ss_ bad;
			if(!entity_from_json(row, e, bad) || m_entities.count(e.id)){
				log_w(MODULE, "[KIT_AIRSHIPS] a member of %s does not load: %s",
						cs(name), cs(bad));
				continue;
			}
			e.made = 'g';
			e.maker = root.id;
			e.maker_comp = hc;
			m_entities[e.id] = e;
			made.push_back(e.id);
		}
		m_pending_ids.clear();
		for(uint64_t id : made){
			Entity &e = m_entities[id];
			for(Instance &in : e.comps){
				in.state = json::object();
				state_defaults(in);
			}
			if(wants_node(e))
				make_node(e);
			for(size_t k = 0; k < e.comps.size(); k++){
				Run r;
				r.entity = id;
				r.comp = k;
				r.handler = "on_start";
				r.by = by;
				queue_run(r);
			}
		}
		if(made.empty()){
			why = "Not a part to put on a ship: "+name;
			return false;
		}
		g.mounts[on].push_back(made[0]);
		g.mounted_on[i] = on;
		m_runtime_dirty = true;
		log_i(MODULE, "[KIT_AIRSHIPS] %s mounted %s on entity %s's cell (%i,%i,%i) on "
				"(%i,%i,%i) as %s", player_id(by) ? cs(m_entities[player_id(by)].name) :
				cs(by), cs(name), cs(itos(root.id)),
				x + g.a[0], y + g.a[1], z + g.a[2], on % S + g.a[0], on / S % S + g.a[1],
				on / (S * S) + g.a[2], cs(itos(made[0])));
		return true;
	}

	// What is mounted on those cells drops (simplified: removed, not a falling
	// object)
	void Module::drop_mounts(uint64_t root, OwnGrid &g, const sv_<int> &cells, const ss_ &by)
	{
		sv_<uint64_t> ids;
		for(int c : cells){
			auto it = g.mounts.find(c);
			if(it == g.mounts.end())
				continue;
			ids.insert(ids.end(), it->second.begin(), it->second.end());
			g.mounts.erase(it);
			for(auto mo = g.mounted_on.begin(); mo != g.mounted_on.end();)
				mo = mo->second == c ? g.mounted_on.erase(mo) : std::next(mo);
		}
		auto ri = m_entities.find(root);
		if(ids.empty() || ri == m_entities.end())
			return;
		const size_t hc = hull_comp(ri->second);
		const Instance *hull = hull_of(ri->second);
		const uint64_t owner = hull ? (uint64_t)std::max<int64_t>(0,
				json::jint(hull->state, "owner", 0)) : 0;
		const uint64_t shooter = player_id(by);
		for(uint64_t id : ids){
			if(!m_entities.count(id))
				continue;
			log_i(MODULE, "[KIT_AIRSHIPS] entity %s, mounted on entity %s, drops "
					"with its voxel", cs(itos(id)), cs(itos(root)));
			// (the owner and who did it told)
			const ss_ note = "A part dropped: "+m_entities[id].name;
			remove_entity(root, hc, by, id);
			if(owner)
				deliver(owner, "note", json::Value(note), "app", 0);
			if(shooter && shooter != owner)
				deliver(shooter, "note", json::Value(note), "app", 0);
		}
	}

	// [KIT_AIRSHIPS] stage 4: damage on a ship's cells ({cell, amount}...), what a
	// shot or a blast did: a cell past its toughness destroyed, the core hit the
	// ship lost
	void Module::ship_damage(uint64_t root, const sv_<std::pair<int, double>> &hits,
			const ss_ &by, const ss_ &what)
	{
		auto ei = m_entities.find(root);
		ss_ why;
		OwnGrid *g = ei == m_entities.end() ? nullptr : own_of(ei->second, why);
		if(!g)
			return;
		bot_attacked(0, root, by);
		interface::VoxelRegistry *reg = registry_of(ei->second);
		sv_<int> gone;
		for(auto &h : hits){
			const int i = h.first;
			if(i < 0 || i >= (int)g->v.size() || !g->v[i].id)
				continue;
			if(i == g->core)
				return ship_lost(root, by, what+" hit its core");
			double mass, tough;
			ship_cell_stats(reg, g->v[i].id, mass, tough);
			double &hurt = g->hurt[i];
			hurt += h.second;
			const int S = OWN_SIDE;
			log_i(MODULE, "[KIT_AIRSHIPS] entity %s's cell (%i,%i,%i) takes %g from %s: "
					"%g of %g", cs(itos(root)), i % S + g->a[0], i / S % S + g->a[1],
					i / (S * S) + g->a[2], h.second, cs(what), hurt, tough);
			if(hurt >= tough)
				gone.push_back(i);
		}
		if(!gone.empty())
			ship_destroy(root, *g, gone, by, what);
	}

	// Those cells gone (what each was kept for a repair), then what no longer
	// connects to the core (6 ways, from it) as debris: gone too, with what is
	// mounted on all of them; the model and boxes made again in the budget.
	// simplified: debris is removed, not a falling free object (the upgrade:
	// a free object of its cells, falling until it lands, then gone)
	void Module::ship_destroy(uint64_t root, OwnGrid &g, const sv_<int> &gone, const ss_ &by,
			const ss_ &what)
	{
		const int S = OWN_SIDE;
		sv_<int> all;
		auto take = [&](int i){
			if(!g.v[i].id)
				return;
			if(!g.lost.count(i))
				g.lost[i] = g.v[i];
			g.v[i] = OwnCell();
			g.hurt.erase(i);
			g.changed.insert(i);
			all.push_back(i);
		};
		for(int i : gone)
			take(i);
		const size_t destroyed = all.size();
		if(g.core >= 0 && g.v[g.core].id){
			sv_<char> seen(g.v.size(), 0);
			sv_<int> q = {g.core};
			seen[g.core] = 1;
			while(!q.empty()){
				const int i = q.back();
				q.pop_back();
				const int c[3] = {i % S, i / S % S, i / (S * S)};
				for(int k = 0; k < 6; k++){
					int n[3] = {c[0], c[1], c[2]};
					n[k / 2] += k % 2 ? 1 : -1;
					if(n[k / 2] < 0 || n[k / 2] >= S)
						continue;
					const int j = n[0] + S * (n[1] + S * n[2]);
					if(!seen[j] && g.v[j].id){
						seen[j] = 1;
						q.push_back(j);
					}
				}
			}
			for(int i = 0; i < S * S * S; i++)
				if(g.v[i].id && !seen[i])
					take(i);
		}
		if(all.empty())
			return;
		g.mass = -1;
		if(!g.dirty){
			g.dirty = true;
			g.since = interface::os::time_us();
		}
		log_i(MODULE, "[KIT_AIRSHIPS] entity %s: %zu voxels destroyed by %s, %zu cut "
				"off from the core (debris)", cs(itos(root)), destroyed, cs(what),
				all.size() - destroyed);
		drop_mounts(root, g, all, by);
	}

	// A ship lost (its core hit, a deadly zone touched): its root and all under it
	// gone, its owner told, the shop that sold it ("lost") told
	void Module::ship_lost(uint64_t root, const ss_ &by, const ss_ &why)
	{
		auto ei = m_entities.find(root);
		if(ei == m_entities.end() || !hull_of(ei->second))
			return;
		const Entity &e = ei->second;
		const Instance *hull = hull_of(e);
		const uint64_t owner = (uint64_t)std::max<int64_t>(0,
				json::jint(hull->state, "owner", 0));
		const uint64_t maker = e.made ? e.maker : 0;
		const size_t hc = hull_comp(e);
		log_i(MODULE, "[KIT_AIRSHIPS] entity %s is lost: %s", cs(itos(root)), cs(why));
		if(owner)
			deliver(owner, "note", json::Value("Your ship was lost: "+why), "app", 0);
		if(maker && maker != root)
			deliver(maker, "lost", json::Value((int64_t)root), by, 0);
		remove_entity(root, hc, by, root);
		sync_free_objects();
	}

	// The nearest ship cell (a free object with kit/hull, not skip) along a ray (d
	// a unit vector) from o within max, in steps of 5 cm: its root (0: none), t its
	// distance, cell its index
	uint64_t Module::ray_ship(main_context::SceneReference sref, const double o[3],
			const double d[3], double max, uint64_t skip, double &t, int &cell)
	{
		uint64_t best = 0;
		const int S = OWN_SIDE;
		for(auto &f : m_free_objects){
			if(f.first == skip || f.second.ref != sref)
				continue;
			auto ei = m_entities.find(f.first);
			ss_ why;
			OwnGrid *g = ei == m_entities.end() || !hull_of(ei->second) ? nullptr :
					own_of(ei->second, why);
			if(!g)
				continue;
			ship_mass(f.first, *g);
			if(g->hi[0] < g->lo[0])
				continue;
			double w[3];
			Turn q;
			world_of(ei->second, w, &q);
			double lo[3] = {o[0] - w[0], o[1] - w[1], o[2] - w[2]};
			double ld[3] = {d[0], d[1], d[2]};
			q.inverse().apply(lo);
			q.inverse().apply(ld);
			double blo[3], bhi[3], t0 = 0;
			for(int k = 0; k < 3; k++){
				blo[k] = g->lo[k] + g->a[k] - 0.5;
				bhi[k] = g->hi[k] + g->a[k] + 0.5;
			}
			// (and its mounted parts' cells)
			for(auto &mo : g->mounted_on){
				const int c[3] = {mo.first % S, mo.first / S % S, mo.first / (S * S)};
				for(int k = 0; k < 3; k++){
					blo[k] = std::min(blo[k], c[k] + g->a[k] - 0.5);
					bhi[k] = std::max(bhi[k], c[k] + g->a[k] + 0.5);
				}
			}
			if(!ray_box(lo, ld, blo, bhi, t0) || t0 > max)
				continue;
			for(double s = t0; s <= max && s <= t0 + 2 * S; s += 0.05){
				int c[3];
				bool in = true;
				for(int k = 0; k < 3; k++){
					c[k] = (int)std::floor(lo[k] + ld[k] * s + 0.5) - g->a[k];
					in = in && c[k] >= 0 && c[k] < S;
				}
				if(!in)
					continue;
				int i = c[0] + S * (c[1] + S * c[2]);
				// (a mounted part: the voxel it is on takes the hit)
				auto mo = g->v[i].id ? g->mounted_on.end() : g->mounted_on.find(i);
				if(!g->v[i].id && mo == g->mounted_on.end())
					continue;
				if(mo != g->mounted_on.end())
					i = mo->second;
				best = f.first;
				max = t = s;
				cell = i;
				break;
			}
		}
		return best;
	}

	void Module::ships_blast(main_context::SceneReference sref, const double at[3],
			double radius, double power, const ss_ &by, const ss_ &who)
	{
		if(radius <= 0)
			return;
		const int S = OWN_SIDE;
		std::map<uint64_t, sv_<std::pair<int, double>>> hits;
		for(auto &f : m_free_objects){
			if(f.second.ref != sref)
				continue;
			auto ei = m_entities.find(f.first);
			ss_ why;
			OwnGrid *g = ei == m_entities.end() || !hull_of(ei->second) ? nullptr :
					own_of(ei->second, why);
			if(!g)
				continue;
			double w[3];
			Turn q;
			world_of(ei->second, w, &q);
			double l[3] = {at[0] - w[0], at[1] - w[1], at[2] - w[2]};
			q.inverse().apply(l);
			int lo[3], hi[3];
			for(int k = 0; k < 3; k++){
				lo[k] = std::max(0, (int)std::floor(l[k] - radius) - g->a[k]);
				hi[k] = std::min(S - 1, (int)std::ceil(l[k] + radius) - g->a[k]);
			}
			for(int z = lo[2]; z <= hi[2]; z++)
				for(int y = lo[1]; y <= hi[1]; y++)
					for(int x = lo[0]; x <= hi[0]; x++){
						const int i = x + S * (y + S * z);
						if(!g->v[i].id)
							continue;
						const double dx = x + g->a[0] - l[0], dy = y + g->a[1] - l[1],
								dz = z + g->a[2] - l[2];
						const double dist = std::sqrt(dx * dx + dy * dy + dz * dz);
						if(dist <= radius)
							hits[f.first].push_back(std::make_pair(i,
									power * (1 - dist / radius) * BLAST_SHIP_DAMAGE));
					}
		}
		for(auto &h : hits)
			ship_damage(h.first, h.second, by, who+"'s blast");
	}

	// [KIT_AIRSHIPS] stage 3: each radar's contacts, twice a second: the other ships
	// in its scene within its range, nearest first (5 at most), off its ship's
	// heading
	void Module::radars_tick()
	{
		const int64_t now = interface::os::time_us();
		if(now - m_radar_at < 500000)
			return;
		m_radar_at = now;
		struct Ship
		{
			uint64_t id;
			ss_ scene;
			double w[3];
		};
		sv_<Ship> ships;
		for(auto &f : m_free_objects){
			auto ei = m_entities.find(f.first);
			if(ei == m_entities.end() || !hull_of(ei->second))
				continue;
			Ship s;
			s.id = f.first;
			scene_of(ei->second, &s.scene);
			world_of(ei->second, s.w);
			ships.push_back(s);
		}
		for(auto &p : m_entities){
			Entity &e = p.second;
			for(size_t k = 0; k < e.comps.size(); k++){
				if(e.comps[k].type != RADAR_TYPE || !e.comps[k].disabled.empty())
					continue;
				// Its ship: the nearest free object it is under
				uint64_t mine = 0;
				for(auto pi = m_entities.find(e.parent); pi != m_entities.end() && !mine;
						pi = m_entities.find(pi->second.parent))
					if(m_free_objects.count(pi->first))
						mine = pi->first;
				ss_ scene;
				scene_of(e, &scene);
				double w[3];
				Turn q;
				if(mine)
					world_of(m_entities[mine], w, &q);
				else
					world_of(e, w, &q);
				const double range = num(params_of(RADAR_TYPE, &e.comps[k]), "range",
						150, 1, 1000);
				sv_<std::pair<double, ss_>> list;
				for(const Ship &s : ships){
					if(s.id == mine || s.scene != scene)
						continue;
					double l[3] = {s.w[0] - w[0], s.w[1] - w[1], s.w[2] - w[2]};
					const double dist = std::sqrt(l[0] * l[0] + l[1] * l[1] + l[2] * l[2]);
					if(dist > range)
						continue;
					q.inverse().apply(l);
					const double b = std::atan2(l[0], l[2]) * 180 / 3.14159265358979323846;
					const Instance *h = hull_of(m_entities[s.id]);
					const uint64_t owner = h ? (uint64_t)std::max<int64_t>(0,
							json::jint(h->state, "owner", 0)) : 0;
					auto oe = m_entities.find(owner);
					char buf[160];
					snprintf(buf, sizeof buf, "%s: %.0f m, %.0f %s, %.0f %s",
							owner && oe != m_entities.end() ? cs(oe->second.name+"'s ship") :
							cs("ship "+itos(s.id)), dist, std::fabs(b),
							b >= 0 ? "right" : "left", std::fabs(l[1]), l[1] >= 0 ?
							"up" : "down");
					list.push_back(std::make_pair(dist, ss_(buf)));
				}
				std::sort(list.begin(), list.end());
				ss_ text;
				for(size_t n = 0; n < list.size() && n < 5; n++)
					text += (n ? "\n" : "")+list[n].second;
				const ss_ was = jstr(e.comps[k].state, "contacts");
				if(was == text)
					continue;
				const size_t before = was.empty() ? 0 :
						std::count(was.begin(), was.end(), '\n') + 1;
				e.comps[k].state.set("contacts", text);
				replicate_state(e, k, "contacts");
				m_runtime_dirty = true;
				if(before != std::min<size_t>(list.size(), 5))
					log_i(MODULE, "[KIT_AIRSHIPS] entity %s's radar: %zu ships: %s",
							cs(itos(e.id)), std::min<size_t>(list.size(), 5),
							cs(text.empty() ? ss_("none") : text.substr(0, text.find('\n'))));
			}
		}
	}

	// [KIT_AIRSHIPS] stage 4: a repair (kit/wallet's "repair"): each ship the player
	// owns has its destroyed voxels back, as they were, where nothing is now.
	// simplified: what dropped with them (mounted parts) does not come back
	void Module::repair_ships(uint64_t player)
	{
		for(auto &o : m_own){
			auto ei = m_entities.find(o.first);
			const Instance *h = ei == m_entities.end() ? nullptr : hull_of(ei->second);
			if(!h || json::jint(h->state, "owner", 0) != (int64_t)player)
				continue;
			OwnGrid &g = o.second;
			size_t back = 0;
			for(auto it = g.lost.begin(); it != g.lost.end();){
				if(!g.v[it->first].id){
					g.v[it->first] = it->second;
					g.changed.insert(it->first);
					back++;
				}
				it = g.lost.erase(it);
			}
			g.hurt.clear();
			if(!back)
				continue;
			g.mass = -1;
			if(!g.dirty){
				g.dirty = true;
				g.since = interface::os::time_us();
			}
			auto pe = m_entities.find(player);
			log_i(MODULE, "[KIT_AIRSHIPS] entity %s repaired: %zu voxels back (for %s)",
					cs(itos(o.first)), back, pe == m_entities.end() ? "?" :
					cs(pe->second.name));
		}
	}

	void Module::on_generated(const worldgen::SectionGenerated &e)
	{
		WorldScope ws(m_w, world_at(e.scene));
		if(e.scene == m_w->world_scene && m_w->world_scene)
			m_w->world_generated++;
		// [KIT_SKY_LIGHT_CAVES] The generator writes no light, and a write
		// without any keeps what was there: a section generated under the
		// sky light (a World loaded with it on, one walked into, one
		// generated again) was dark for good, or wore its old ground's
		// light (caves turned on after the sky: lit as the rock was).
		// Relit as apply_sky() relights the loaded ones
		if(!m_w->sky || e.scene != m_w->world_scene || !m_w->world_scene)
			return;
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			w->relight_region_later(w->get_section_region_voxels(e.section_p));
		});
		if(!m_w->sky_relight){
			m_w->sky_relight_us = m_w->sky_relight_max_us = 0;
			m_w->sky_relight_t0 = interface::os::time_us();
		}
		m_w->sky_relight++;
	}

	void Module::on_gen_queue(const worldgen::QueueModifiedEvent &e)
	{
		WorldScope ws(m_w, world_at(e.scene));
		if(e.scene != m_w->world_scene || !m_w->world_scene || e.queue_size ||
				m_w->world_generated == m_w->world_logged)
			return;
		// The event's queue size is the one when it was emitted: a
		// regeneration queued since, or a section still being generated,
		// is not done ([KIT_REGENERATED_EARLY]: a brush right after "World:
		// generated again" found no ground)
		size_t pending = 0;
		worldgen::access(m_server, [&](worldgen::Interface *i){
			worldgen::Instance *wi = i->get_instance(m_w->world_scene);
			pending = wi ? wi->get_num_sections_pending() : 0;
		});
		if(pending)
			return;
		bool back = true;
		if(!m_w->regen_wait.empty())
			voxelworld::access(m_server, m_w->world_scene,
					[&](voxelworld::Instance *w){
				for(const pv::Vector3DInt16 &sp : m_w->regen_wait)
					if(!w->is_section_loaded(sp) ||
							!w->is_section_generated(sp)){
						back = false;
						break;
					}
			});
		// [KIT_SCENES_EMPTY_CELL] A new World's queue drains between the
		// streamer's batches: told "generated" after its first two
		// sections, a builder read the cell they stood by as id 0. The
		// section at each load point (the spawn, each player) is in first.
		// simplified: the point's own section, not all of its generate
		// radius
		if(back && m_w->world_first)
			voxelworld::access(m_server, m_w->world_scene,
					[&](voxelworld::Instance *w){
				const pv::Vector3DInt16 ss = w->get_section_size_voxels();
				auto div = [](int32_t a, int b){
					return (int16_t)std::floor((double)a / b);
				};
				for(const voxelworld::LoadPoint &lp : w->get_load_points()){
					if(lp.generate_xz < 0 || lp.generate_y < 0 || lp.hold_only)
						continue;
					const pv::Vector3DInt16 sp(div(lp.p.getX(), ss.getX()),
							div(lp.p.getY(), ss.getY()),
							div(lp.p.getZ(), ss.getZ()));
					// One out of the World's region is never generated
					if(sp.getY() < WORLD_SECTION_Y0 ||
							sp.getY() > WORLD_SECTION_Y1 ||
							std::abs(sp.getX()) >= WORLD_SECTIONS_XZ ||
							std::abs(sp.getZ()) >= WORLD_SECTIONS_XZ)
						continue;
					if(!w->is_section_loaded(sp) ||
							!w->is_section_generated(sp)){
						back = false;
						break;
					}
				}
			});
		if(!back)
			return;
		m_w->regen_wait.clear();
		m_w->world_logged = m_w->world_generated;
		log_i(MODULE, "World: %zu sections generated since the start",
				m_w->world_generated);
		// [KIT_SCENES_GENERATED] The builders in a new World's scene told
		// its ground is in: what they read of it after is the generator's
		if(m_w->world_first){
			m_w->world_first = false;
			sv_<size_t> in;
			for(auto &p : m_peers)
				if(can_edit(p.first) && p.second.scene == m_w->name)
					in.push_back(p.first);
			network::access(m_server, [&](network::Interface *inetwork){
				for(size_t peer : in)
					inetwork->send(peer, "kit:generated", m_w->name);
			});
		}
		// [KIT_SYMMETRY] the authored slice copied over the ground generated
		// (sections loaded for the first time or a regeneration's; no undo:
		// a regeneration's undo is its own)
		symmetry::Config cf;
		if(const Entity *s = sym_scene(m_w->world_scene, cf))
			log_i(MODULE, "kit/symmetry %s: the slice %s copied over the others "
					"after %s: %s", cs(itos(s->id)), cs(cf.slice),
					m_w->world_regenerating ? "the regeneration" : "a generation",
					cs(sym_copy(m_w->world_scene, cf, true, nullptr, "kit").text()));
		// Builders told the regeneration is done: what they read of the
		// ground after it is the new ground's
		if(!m_w->world_regenerating)
			return;
		m_w->world_regenerating = false;
		sv_<size_t> to;
		for(auto &p : m_peers)
			if(can_edit(p.first))
				to.push_back(p.first);
		network::access(m_server, [&](network::Interface *inetwork){
			for(size_t peer : to)
				inetwork->send(peer, "kit:regenerated", "");
		});
	}

	// ---- Players as entities ([KIT] stage 4d)

	// An instance as new: its type's parameters and state at their defaults
	void Module::fresh(Instance &in)
	{
		const json::Value &decl = m_types[in.type].decl;
		in.version = m_types[in.type].version;
		const json::Value &pd = decl.get("params");
		if(pd.is_object())
			for(json::Iterator it(pd); it; ++it)
				in.params.set(it.key(), (*it).get("default"));
		state_defaults(in);
	}

	// Its state's keys at their defaults: a key's `param`'s value if it has
	// one ([KIT_HUD_BAR_START] a ui_bar placed in a Running game its start,
	// not 0)
	void Module::state_defaults(Instance &in)
	{
		const json::Value &sd = m_types[in.type].decl.get("state");
		if(sd.is_object())
			for(json::Iterator it(sd); it; ++it){
				const json::Value &pv = in.params.get(jstr(*it, "param"));
				in.state.set(it.key(), (*it).get("param").is_string() &&
						!pv.is_undefined() ? pv : (*it).get("default"));
			}
	}

	// A player's entity, made the first time they are seen: kind "player",
	// under the root until the app places them, each player type's
	// instance on it. Its id is theirs from then on (`by` is
	// "player:<id>"), kept in the runtime row
	uint64_t Module::ensure_player(const ss_ &name)
	{
		auto it = m_players.find(name);
		if(it != m_players.end() && m_entities.count(it->second))
			return it->second;
		Entity e;
		e.id = it != m_players.end() ? it->second : m_next_player++;
		e.parent = 1;
		e.kind = "player";
		e.name = name;
		for(const ss_ &t : m_player_types){
			Instance in;
			in.type = t;
			fresh(in);
			e.comps.push_back(in);
		}
		m_entities[e.id] = e;
		m_players[name] = e.id;
		m_runtime_dirty = true;
		if(m_hosted)
			log_i(MODULE, "%s is entity %s", cs(name), cs(itos(e.id)));
		return e.id;
	}

	// The players' entities from the runtime row; from before [KIT] stage
	// 4d, the session's "aside" (each player's items kept between plays)
	void Module::load_players(const json::Value &rt, const json::Value &old_aside)
	{
		const json::Value &pl = rt.get("players");
		if(pl.is_object())
			for(json::Iterator it(pl); it; ++it){
				const uint64_t id = (uint64_t)json::jint(*it, "id", 0);
				if(id < 2 || id > 9e15 || m_entities.count(id) ||
						it.key().empty()){
					log_w(MODULE, "Player %s's entity %s is not one: dropped",
							cs(it.key()), cs(itos(id)));
					continue;
				}
				m_players[it.key()] = id;
				ensure_player(it.key());
				m_next_player = std::max(m_next_player, id + 1);
				if((*it).get("aside").is_object())
					m_aside.set(it.key(), (*it).get("aside").deepcopy());
				if(!m_active && (*it).get("spot").is_object())
					m_spots.set(it.key(), (*it).get("spot").deepcopy());
			}
		if(old_aside.is_object())
			for(json::Iterator it(old_aside); it; ++it){
				ensure_player(it.key());
				m_aside.set(it.key(), (*it).deepcopy());
			}
	}

	// The round's entities from the runtime row (Running): those play
	// made, and the authored ones it removed
	void Module::load_round(const json::Value &rt)
	{
		const json::Value &made = rt.get("made");
		m_raw_made = json::array();
		for(unsigned i = 0; i < made.size(); i++)
			m_pending_ids.insert((uint64_t)json::jint(made.at(i).get("entity"),
					"id", 0));
		for(unsigned i = 0; i < made.size(); i++){
			const json::Value &m = made.at(i);
			Entity e;
			ss_ why;
			// [KIT_API_1] one this Kit does not read kept as it is
			const int64_t rid = json::jint(m.get("entity"), "id", 0);
			const bool read = entity_from_json(m.get("entity"), e, why);
			if(!read && rid >= 2 &&
					rid < (int64_t)9e15 && !m_entities.count((uint64_t)rid)){
				log_w(MODULE, "An entity the round made is kept as it was (not "
						"read: %s)", cs(why));
				m_raw_made.append(m.deepcopy());
				m_next_id = std::max(m_next_id, (uint64_t)rid + 1);
				continue;
			}
			if(!read || e.kind != "" ||
					m_entities.count(e.id) || !m_entities.count(e.parent)){
				log_w(MODULE, "An entity the round made is dropped: %s",
						why.empty() ? cs(m.get("entity").stringify().substr(0,
						100)) : cs(why));
				continue;
			}
			e.made = jstr(m, "origin") == "b" ? 'b' : 'g';
			e.made_by = jstr(m, "by");
			e.maker = (uint64_t)std::max(0.0, m.get("maker").at(0u).is_number() ?
					m.get("maker").at(0u).as_number() : 0.0);
			e.maker_comp = (size_t)std::max(0.0, m.get("maker").at(1u).
					is_number() ? m.get("maker").at(1u).as_number() : 0.0);
			m_next_id = std::max(m_next_id, e.id + 1);
			m_entities[e.id] = e;
		}
		m_pending_ids.clear();
		const json::Value &removed = rt.get("removed");
		for(unsigned i = 0; i < removed.size(); i++){
			const json::Value &r = removed.at(i);
			auto it = m_entities.find((uint64_t)json::jint(r.get("entity"),
					"id", 0));
			if(it == m_entities.end() || !authored(it->second) ||
					!it->second.kind.empty())
				continue;
			Removed rm;
			rm.e = it->second;
			rm.origin = jstr(r, "origin") == "b" ? 'b' : 'g';
			rm.by = jstr(r, "by");
			m_removed[it->first] = rm;
			m_entities.erase(it);
		}
		if(made.size() || removed.size())
			log_i(MODULE, "The round's entities: %u made, %zu removed",
					made.size(), m_removed.size());
	}

	// The player entity `by` is ("player:<id>"), or 0
	uint64_t Module::player_id(const ss_ &by)
	{
		if(by.compare(0, 7, "player:") != 0 || by.size() == 7 ||
				by.find_first_not_of("0123456789", 7) != ss_::npos)
			return 0;
		auto it = m_entities.find(strtoull(by.c_str() + 7, nullptr, 10));
		return it != m_entities.end() && it->second.kind == "player" ?
				it->first : 0;
	}

	// The player's name `by` is: their entity's; "player:<name>" from
	// before [KIT] stage 4d its name; "" for no player
	ss_ Module::player_of(const ss_ &by)
	{
		const uint64_t id = player_id(by);
		if(id)
			return m_entities[id].name;
		// A guest's dropped entity still has its name (their zone's
		// on_leave runs after)
		auto g = m_gone_guests.find(by);
		if(g != m_gone_guests.end())
			return g->second;
		return by.compare(0, 7, "player:") == 0 ? by.substr(7) : "";
	}

	// A player entity's own inventory: its type with the inventory's
	// handlers (Kit's kit/inventory)
	Instance* Module::own_inventory(uint64_t player)
	{
		auto it = m_entities.find(player);
		if(it == m_entities.end())
			return nullptr;
		for(Instance &in : it->second.comps)
			if(m_types[in.type].handlers.count("inventory_list"))
				return &in;
		return nullptr;
	}

	// The scene entity of a scene's name (0: none)
	uint64_t Module::scene_entity(const ss_ &scene)
	{
		for(auto &e : m_entities)
			if(e.second.kind == "scene" && e.second.name == scene)
				return e.first;
		return 0;
	}

	// A placed player's entity where the app puts them: in their scene,
	// its node there carrying its shared state (a score)
	void Module::place_player(Peer &p)
	{
		if(p.name.empty() || p.still)
			return;
		const uint64_t id = ensure_player(p.name);
		Entity &e = m_entities[id];
		const uint64_t scene = scene_entity(p.scene);
		if(!scene)
			return;
		// [KIT_SMALL_PIECES] out of the scene they were in
		if(e.has_pos && e.parent != scene)
			away_runs(e);
		if(e.parent != scene || !e.has_pos){
			remove_node(e);
			e.node = 0;
			e.parent = scene;
			e.has_pos = true;
		}
		for(int k = 0; k < 3; k++)
			e.pos[k] = p.pos[k];
		if(!e.node){
			make_node(e);
			return;
		}
		main_context::access(m_server, scene_of(e), [&](magic::Scene *sc){
			magic::Node *n = sc->GetNode(e.node);
			if(!n)
				return;
			// [KIT_MOVING_OBJECTS] on a moving deck: the place with the deck at rest
			// and which deck, so that one standing still sends nothing and the clients
			// draw it on the deck they draw. In a variable: a client smooths a node's
			// position towards what it is sent, and it moves this one from the rest itself
			if(p.frame){
				char rest[96];
				snprintf(rest, sizeof rest, "%.5f %.5f %.5f", p.frame_rest[0],
						p.frame_rest[1], p.frame_rest[2]);
				n->SetVar(magic::StringHash("kit_rest"), magic::Variant(magic::String(rest)));
			} else {
				n->SetPosition(magic::Vector3(e.pos[0], e.pos[1], e.pos[2]));
			}
			const magic::Variant &was = n->GetVar(magic::StringHash("kit_frame"));
			if(was.IsEmpty() ? p.frame != 0 : (uint64_t)was.GetInt() != p.frame)
				n->SetVar(magic::StringHash("kit_frame"), magic::Variant((int)p.frame));
		});
	}

	// A player gone (or by another name): their entity stays, unplaced
	void Module::unplace_player(uint64_t id)
	{
		auto it = m_entities.find(id);
		if(it == m_entities.end() || it->second.kind != "player")
			return;
		for(auto &p : m_peers)
			if(p.second.player == id)
				return;
		if(it->second.has_pos)
			away_runs(it->second);
		remove_node(it->second);
		it->second.node = 0;
		it->second.has_pos = false;
		it->second.parent = 1;
	}

	// [KIT_SMALL_PIECES] on_away(c, by): a placed player out of their scene
	// (gone from the game, to another scene or session, or by another name),
	// while Running, on each `reads_players` instance there with it and on
	// the root's (with no position: each scene they leave, as their on_join
	// each they come into); before the entity moves, so once a leave
	void Module::away_runs(const Entity &pe)
	{
		ss_ scene;
		if(!m_session.running || !scene_of(pe, &scene))
			return;
		for(auto &p : m_entities){
			ss_ es;
			const bool root = p.second.parent == 1 && !p.second.has_pos &&
					p.second.kind.empty();
			if(!root && (!scene_of(p.second, &es) || es != scene))
				continue;
			for(size_t i = 0; i < p.second.comps.size(); i++){
				const Type &t = m_types[p.second.comps[i].type];
				if(!t.players || !t.handlers.count("on_away"))
					continue;
				Run r;
				r.entity = p.first;
				r.comp = i;
				r.handler = "on_away";
				r.by = "player:"+itos(pe.id);
				r.args.append(r.by);
				queue_run(r);
			}
		}
	}

	// The cells migrated objects owned: their owner entries emptied (by
	// own_voxels(), which empties the sections it owned in) and their voxels
	// cleared, written into the start
	void Module::clear_migrated()
	{
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(const Migrated &m : m_migrated_objects){
				auto it = m_entities.find(m.id);
				main_context::SceneReference sc = it == m_entities.end() ?
						nullptr : scene_of(it->second);
				voxelworld::Instance *w = sc ? ivw->get_instance(sc) : nullptr;
				if(!w)
					continue;
				const pv::Vector3DInt16 ss = w->get_section_size_voxels();
				for(const pv::Vector3DInt32 &p : m.cells){
					m_owned_sections[sc].insert(std::make_tuple(
							div_floor(p.getX(), ss.getX()),
							div_floor(p.getY(), ss.getY()),
							div_floor(p.getZ(), ss.getZ())));
					Write wr;
					wr.scene = sc;
					wr.p = p;
					wr.voxel = m.air;
					wr.by = "kit";
					m_start_writes.push_back(wr);
				}
			}
		});
		m_migrated_objects.clear();
	}

	// A look as the clients get it: the type's, its extent (a position
	// parameter: the cells from its own up and on) made a size (its sides,
	// the z side its depth when it has one) and an offset of its middle
	// from the entity's position
	json::Value Module::look_of(const Instance &in, const json::Value &decl)
	{
		json::Value l = decl.deepcopy();
		// [KIT] stage 4d: "param:<name>" anywhere in it (its `when` too) is
		// that parameter's value (kit/part's size, colour, rotation...)
		std::function<void(json::Value&, int)> params =
				[&](json::Value &o, int depth){
			if(!o.is_object() || depth > 2)
				return;
			sv_<std::pair<ss_, json::Value>> set;
			for(json::Iterator it(o); it; ++it){
				if((*it).is_object()){
					// (a copy, set back: its `when` substituted too)
					json::Value sub = (*it).deepcopy();
					params(sub, depth + 1);
					set.push_back(std::make_pair(it.key(), sub));
				} else if((*it).is_string() &&
						(*it).as_string().compare(0, 6, "param:") == 0){
					const json::Value &v = in.params.get((*it).as_string().
							substr(6));
					set.push_back(std::make_pair(it.key(), v.is_undefined() ?
							json::null() : v));
				}
			}
			for(auto &s : set)
				o.set(s.first, s.second);
		};
		params(l, 0);
		if(jstr(l, "shape") == "polygon")
			polygon_box(l);
		const ss_ ext = jstr(decl, "extent");
		if(ext.empty())
			return l;
		int n[3];
		extent(in.params.get(ext), n);
		const json::Value &d = decl.get("depth");
		const bool depth = d.is_number() && d.as_number() > 0 &&
				d.as_number() <= MAX_EXTENT;
		json::Value size = json::array(), off = json::array();
		size.append((double)n[0]);
		size.append((double)n[1]);
		size.append(depth ? d.as_number() : (double)n[2]);
		off.append((n[0] - 1) / 2.0);
		off.append((n[1] - 1) / 2.0);
		off.append(depth ? 0.0 : (n[2] - 1) / 2.0);
		l.set("size", size);
		l.set("offset", off);
		l.del_key("extent");
		l.del_key("depth");
		return l;
	}

	// [KIT_FLAG_CLICK_RANGE] A type's own `use_range` ("param:<name>"): its
	// parameter's value, -1 with none
	double Module::use_range_of(const Instance &in)
	{
		const json::Value &u = m_types[in.type].decl.get("use_range");
		if(!u.is_string() || u.as_string().compare(0, 6, "param:") != 0)
			return -1;
		const json::Value &v = in.params.get(u.as_string().substr(6));
		return v.is_number() ? v.as_number() : -1;
	}

	// What its types show every client: the first look and hud
	json::Value Module::show_of(const Entity &e)
	{
		json::Value show = json::object(), parts = json::array(),
				zones = json::array();
		bool look_zone_sent = false;
		std::set<ss_> shared;
		for(const Instance &in : e.comps){
			const json::Value &d = m_types[in.type].decl;
			if(show.get("look").is_undefined() && !d.get("look").is_undefined()){
				json::Value l = look_of(in, d.get("look"));
				// [KIT_OWN_LOOK] hidden in play
				if(in.params.get("own_look").is_false())
					l.set("hidden", true);
				show.set("look", l);
				// [KIT_ENT_PERF_2] its parts drawn as one (client_lua/merge.lua)
				if(in.params.get("merge_parts").is_true())
					show.set("merge", true);
			}
			if(show.get("hud").is_undefined() && !d.get("hud").is_undefined())
				show.set("hud", d.get("hud"));
			// [KIT_CTF] its world marker, "param:<name>" as a look's
			if(show.get("marker").is_undefined() && d.get("marker").is_object())
				show.set("marker", look_of(in, d.get("marker")));
			// [KIT_SIDE_SCENERY] (8) a parallax layer's follow, follow_y and
			// repeat ("param:<name>" as a look's): what is under it drawn so
			// (module.lua's parallax pass)
			if(show.get("parallax").is_undefined() && d.get("parallax").is_object())
				show.set("parallax", look_of(in, d.get("parallax")));
			// [KIT_FLAG_RIGHT_CLICK] the shared state naming the player
			// whose right click uses it
			if(show.get("right_use").is_undefined() &&
					d.get("right_use").is_string())
				show.set("right_use", d.get("right_use"));
			// [KIT_FLAG_CLICK_RANGE] where and when a client's pointer shows
			// it as usable
			if(use_range_of(in) >= 0)
				show.set("use_range", use_range_of(in));
			if(show.get("use_when").is_undefined() &&
					d.get("use_when").is_string())
				show.set("use_when", d.get("use_when"));
			// [KIT_UI_COMPONENTS] Its UI, "param:<name>" as a look's
			if(show.get("ui").is_undefined() && d.get("ui").is_object()){
				json::Value u = look_of(in, d.get("ui"));
				u.set("comp", (int64_t)(&in - &e.comps[0]));
				// [KIT_PANEL_PARENT] (no parents in a player's state)
				if(const uint64_t pn = panel_of(e))
					u.set("panel", (int64_t)pn);
				show.set("ui", u);
			}
			// [KIT] stage 4e2: what a click would do, shown on it: it is
			// used (a client's use reaches it), it grants digging or placing
			// in its box (its state's dig and place, shared)
			const Type &ty = m_types[in.type];
			// [KIT_PLAYER_MODEL] a team's colour, its members' (its state's
			// members, shared) tint on their bodies
			if(ty.team && show.get("team_color").is_undefined())
				show.set("team_color", jstr(in.params, "color"));
			// [KIT_RTS] a unit: whose it is (its team's name; "": anyone's),
			// for a client's selection
			if(ty.unit && in.disabled.empty() && show.get("unit").is_undefined()){
				json::Value u = json::object();
				u.set("team", jstr(in.params, "team"));
				// how far it sees under fog of war (its own team's darkening)
				const double r = vision_of(e);
				if(r > 0)
					u.set("sight", r);
				show.set("unit", u);
			}
			// (a seat: taken by a use, [KIT] stage 4h)
			// ([KIT_USE_ACCESS] "locked": its use is nobody's, a click
			// told so)
			if(use_kind(e, in)){
				if(jstr(in.params, "use") != "nobody")
					show.set("usable", true);
				else if(!show.get("usable").is_true())
					show.set("usable", ss_("locked"));
			}
			// [KIT] stage 4j: a region's extent by its parameter (its state's
			// size while resized), and its border drawn in play
			if(!ty.region.empty() && show.get("region").is_undefined()){
				int n[3];
				extent(in.params.get(ty.region), n, MAX_REGION_EXTENT);
				json::Value g = json::array();
				for(int k = 0; k < 3; k++)
					g.append(n[k]);
				show.set("region", g);
				if(in.params.get("show_border").is_true())
					show.set("border", true);
			}
			if(!ty.grants.empty() && show.get("grants").is_undefined()){
				int n[3];
				extent(in.params.get(ty.grants), n);
				json::Value g = json::array();
				for(int k = 0; k < 3; k++)
					g.append(n[k]);
				show.set("grants", g);
			}
			// The types whose client part runs for it ([KIT] stage 4d), and
			// the state they see
			if(!m_types[in.type].client.empty())
				parts.append(in.type);
			// [KIT_SMALL_PIECES] the parameters its type lets its client part
			// read (client_params), the first type's of a name
			// simplified: one table for the entity, all its parts see it
			const json::Value &cp = d.get("client_params");
			for(unsigned i = 0; i < cp.size(); i++){
				const ss_ k = cp.at(i).as_string();
				json::Value ps = show.get("params").is_object() ?
						show.get("params") : json::object();
				if(ps.get(k).is_undefined() && !in.params.get(k).is_undefined()){
					ps.set(k, in.params.get(k));
					show.set("params", ps);
				}
			}
			// [KIT_CLIENT_REACT] (1) its zones, for its client parts' on_enter
			// (module.lua's update_zones meets them as zone_shape() has them):
			// a position parameter's cells or "look" (the look is above), 4
			// at most
			if(!ty.zone.empty() && zones.size() < 4){
				if(ty.zone != "look"){
					int n[3];
					const bool deadly = in.type == TRIGGER_TYPE &&
							in.params.get("deadly").is_true();
					extent(in.params.get(ty.zone), n, deadly ? MAX_REGION_EXTENT :
							MAX_EXTENT);
					json::Value g = json::array();
					for(int k = 0; k < 3; k++)
						g.append(n[k]);
					zones.append(g);
				} else if(!look_zone_sent){
					zones.append("look");
					look_zone_sent = true;
				}
			}
			for(const ss_ &k : m_types[in.type].shared)
				if(!m_types[in.type].per_player.count(k))
					shared.insert(k);
			// [KIT] stage 4l: its links shown in play, [to id, ...]
			for(const Link &l : in.links)
				if(l.visible && l.name.empty()){
					if(show.get("links").is_undefined())
						show.set("links", json::array());
					json::Value ls = show.get("links");
					ls.append((int64_t)l.to);
					show.set("links", ls);
				}
		}
		if(parts.size()){
			json::Value keys = json::array();
			for(const ss_ &k : shared)
				keys.append(k);
			show.set("client", parts);
			show.set("shared", keys);
			if(zones.size())
				show.set("zones", zones);
		}
		if(e.kind == "player"){
			show.set("player", true);
			// [KIT_SPECTATE] whom a spectator watches
			show.set("player_name", e.name);
		}
		// [KIT_GUIDE_BOTS] a bot is drawn as a player (players.lua)
		if(is_bot(e)){
			show.set("player", true);
			show.set("bot", true);
			show.set("player_name", bot_name(e));
		}
		// [KIT_TOOLS_1] a hit reaches it (hands.lua's pick)
		for(const Instance &in : e.comps)
			if(m_types[in.type].health && in.disabled.empty())
				show.set("health", true);
		// [KIT_RTS_PLAYTEST_1] a unit's name (the selection window's) and
		// whether it moves (a movement on it; box select leaves the rest,
		// buildings, out)
		if(show.get("unit").is_object()){
			json::Value u = show.get("unit");
			u.set("name", e.name);
			for(const Instance &in : e.comps)
				if(in.disabled.empty() &&
						m_types[in.type].decl.get("movement").is_object())
					u.set("moves", true);
			show.set("unit", u);
		}
		return show;
	}

	// [KIT_SIDE_SCENERY] (8) Whether it is under a parallax layer (a type
	// with `parallax`, kit/parallax): drawn offset by the clients' cameras,
	// so never met (the collision snapshot and the bots' grid leave it out)
	bool Module::under_parallax(const Entity &e)
	{
		uint64_t id = e.parent;
		for(int i = 0; i < 16 && id; i++){
			auto it = m_entities.find(id);
			if(it == m_entities.end())
				return false;
			for(const Instance &in : it->second.comps)
				if(m_types[in.type].decl.get("parallax").is_object())
					return true;
			id = it->second.parent;
		}
		return false;
	}

	// [KIT_SCENE_PACKAGES] A root UI element's node in one scene
	void Module::root_node_in(Entity &e, const ss_ &name,
			main_context::SceneReference ref, const ss_ &show)
	{
		if(e.nodes.count(name))
			return;
		main_context::access(m_server, ref, [&](magic::Scene *scene){
			magic::Node *n = scene->CreateChild(("kit:"+itos(e.id)).c_str());
			n->SetVar(magic::StringHash("kit_id"), magic::Variant((int)e.id));
			n->SetVar(magic::StringHash("kit_parent"), magic::Variant(0));
			n->SetVar(magic::StringHash("kit_show"), magic::Variant(show.c_str()));
			e.nodes[name] = n->GetID();
		});
	}

	// [KIT_SCENE_PACKAGES] A scene made later (a new one, a session's): the
	// root UI elements' nodes in it too (one of a scene of that name before
	// it went no longer there)
	void Module::root_ui_into(const ss_ &name, main_context::SceneReference ref)
	{
		for(auto &p : m_entities){
			Entity &e = p.second;
			if(!root_ui(e))
				continue;
			e.nodes.erase(name);
			root_node_in(e, name, ref, show_of(e).stringify());
			for(size_t i = 0; i < e.comps.size(); i++)
				for(const ss_ &k : m_types[e.comps[i].type].shared)
					replicate_state(e, i, k);
		}
	}

	void Module::make_node(Entity &e)
	{
		const json::Value show = show_of(e);
		if(root_ui(e)){
			const ss_ s = show.stringify();
			for(auto &sc : m_host.scenes)
				root_node_in(e, sc.first, sc.second, s);
			for(size_t i = 0; i < e.comps.size(); i++)
				for(const ss_ &k : m_types[e.comps[i].type].shared)
					replicate_state(e, i, k);
			return;
		}
		main_context::SceneReference ref = scene_of(e);
		double w[3];
		Turn wq;
		{
			AtRest rest(m_at_rest);
			world_of(e, w, &wq);
		}
		main_context::access(m_server, ref, [&](magic::Scene *scene){
			magic::Node *n = scene->CreateChild(("kit:"+itos(e.id)).c_str());
			n->SetPosition(magic::Vector3(w[0], w[1], w[2]));
			n->SetRotation(wq.q());
			n->SetVar(magic::StringHash("kit_id"), magic::Variant((int)e.id));
			n->SetVar(magic::StringHash("kit_parent"),
					magic::Variant((int)parent_node_id(e)));
			n->SetVar(magic::StringHash("kit_show"),
					magic::Variant(show.stringify().c_str()));
			e.node = n->GetID();
			fog_new_node(e, e.node); // [KIT_RTS] (before replicate sees it)
		});
		for(size_t i = 0; i < e.comps.size(); i++)
			for(const ss_ &k : m_types[e.comps[i].type].shared)
				replicate_state(e, i, k);
	}

	void Module::replicate_state(const Entity &e, size_t comp, const ss_ &key)
	{
		if(!has_node(e))
			return;
		if(m_types[e.comps[comp].type].per_player.count(key)){
			for(auto &p : m_peers)
				send_mine(p.first, e, comp, key);
			return;
		}
		const ss_ v = e.comps[comp].state.get(key).stringify();
		each_node(e, [&](magic::Node *n){
			n->SetVar(magic::StringHash(("kit:"+key).c_str()),
					magic::Variant(v.c_str()));
		});
		// [KIT_NESTING] the state that moves its look (kit/mover's out)
		// moves what is under it
		const json::Value &look = m_types[e.comps[comp].type].decl.get("look");
		if(look.is_object() && jstr(look, "state") == key &&
				look.get("when").is_object() &&
				!look.get("when").get("offset").is_undefined())
			place_nodes(e.id);
	}

	// [KIT_UI_COMPONENTS] A per_player state's value for a peer placed in
	// the entity's scene: their own ({"player:<id>": v}'s; null: none),
	// into the batch or sent as "kit:mine" {"list": [{"id", "key",
	// "value"}]} when it is not what they were sent last
	void Module::send_mine(size_t peer, const Entity &e, size_t comp, const ss_ &key,
			json::Value *batch)
	{
		auto pi = m_peers.find(peer);
		// ([KIT_RTS] none while the fog keeps it from them: fog_tick() sends
		// what changed as it is seen again)
		if(pi == m_peers.end() || !pi->second.player || !has_node(e) ||
				fog_hides(peer, e.id))
			return;
		ss_ scene;
		scene_of(e, &scene);
		// ([KIT_SCENE_PACKAGES] a root UI element's in every scene)
		if(e.nodes.empty() && scene != pi->second.scene)
			return;
		const json::Value &all = e.comps[comp].state.get(key);
		json::Value v = all.is_object() ?
				all.get("player:"+itos(pi->second.player)) : json::null();
		if(v.is_undefined())
			v = json::null();
		const ss_ text = v.stringify(), k = itos(e.id)+":"+key;
		auto &sent = pi->second.mine_sent;
		auto it = sent.find(k);
		if(it == sent.end() ? v.is_null() : it->second == text)
			return;
		sent[k] = text;
		json::Value o = json::object();
		o.set("id", (int64_t)e.id);
		o.set("key", key);
		o.set("value", v);
		if(batch){
			batch->append(o);
			return;
		}
		json::Value m = json::object(), l = json::array();
		l.append(o);
		m.set("list", l);
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:mine", m.stringify());
		});
	}

	// All of a peer's own, as they come into a scene or as another player:
	// "kit:mine" {"all": true, "list"} (what they had before dropped)
	void Module::send_all_mine(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return;
		pi->second.mine_sent.clear();
		json::Value l = json::array();
		for(auto &p : m_entities)
			for(size_t i = 0; i < p.second.comps.size(); i++)
				for(const ss_ &k : m_types[p.second.comps[i].type].per_player)
					send_mine(peer, p.second, i, k, &l);
		json::Value m = json::object();
		m.set("all", true);
		m.set("list", l);
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:mine", m.stringify());
		});
	}

	// [KIT_REPORT_1123] The per_player entries whose key `gone` says goes
	// out of every component's (a body or bot gone: its "player:<id>" or
	// "bot:<id>"), sent as a change is; the count
	size_t Module::drop_per_player(const std::function<bool(const ss_&)> &gone)
	{
		size_t n = 0;
		for(auto &p : m_entities)
			for(size_t i = 0; i < p.second.comps.size(); i++){
				Instance &in = p.second.comps[i];
				for(const ss_ &k : m_types[in.type].per_player){
					const json::Value &all = in.state.get(k);
					if(!all.is_object())
						continue;
					sv_<ss_> drop;
					for(json::Iterator it(all); it; ++it)
						if(gone(it.key()))
							drop.push_back(it.key());
					if(drop.empty())
						continue;
					json::Value v = all.deepcopy();
					for(const ss_ &b : drop)
						v.del_key(b);
					in.state.set(k, std::move(v));
					n += drop.size();
					m_runtime_dirty = true;
					replicate_state(p.second, i, k);
				}
			}
		return n;
	}

	// [KIT_UI_COMPONENTS] Whether a UI entity (a type with `ui`) is up for
	// a player (their entity): its state `shown`, everyone's, under their
	// own ("own": {"player:<id>": {shown}}), and its panel's (its parent,
	// if a panel) the same way
	bool Module::ui_visible(uint64_t id, uint64_t player, int depth)
	{
		auto it = m_entities.find(id);
		if(it == m_entities.end() || depth > 8)
			return false;
		for(const Instance &in : it->second.comps){
			const json::Value &d = m_types[in.type].decl.get("ui");
			if(!d.is_object())
				continue;
			bool shown = in.state.get("shown").is_true();
			const json::Value &own = in.state.get("own");
			if(own.is_object()){
				const json::Value &o = own.get("player:"+itos(player));
				if(o.is_object() && o.get("shown").is_boolean())
					shown = o.get("shown").is_true();
			}
			if(!shown)
				return false;
			const uint64_t pid = panel_of(it->second);
			return !pid || ui_visible(pid, player, depth + 1);
		}
		return false;
	}

	void Module::own_voxels()
	{
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(auto &s : m_host.scenes){
				voxelworld::Instance *w = ivw->get_instance(s.second);
				if(!w)
					continue;
				auto owner = std::make_shared<Owner>();
				owner->scene = s.second;
				owner->mutex = &m_writes_mutex;
				owner->queue = &m_writes;
				w->set_owner_handler("kit", owner);
				// Each section's "kit" entries, replaced: loaded or not
				const pv::Vector3DInt16 ss = w->get_section_size_voxels();
				std::map<std::tuple<int, int, int>, voxelworld::OwnedList> by;
				for(auto &p : m_entities){
					const Entity &e = p.second;
					if(!e.has_pos || scene_of(e) != s.second)
						continue;
					for(const pv::Vector3DInt32 &v : owned_cells(e)){
						auto div = [](int32_t a, int b){
							return (int)std::floor((double)a / b);
						};
						by[std::make_tuple(div(v.getX(), ss.getX()),
								div(v.getY(), ss.getY()), div(v.getZ(),
								ss.getZ()))].push_back(std::make_pair(v,
								itos(e.id)));
					}
				}
				// And emptied where an entity owned and owns no more
				for(const auto &k : m_owned_sections[s.second])
					by[k];
				m_owned_sections[s.second].clear();
				for(auto &b : by){
					w->set_section_owned(pv::Vector3DInt16(
							std::get<0>(b.first), std::get<1>(b.first),
							std::get<2>(b.first)), "kit", b.second);
					if(!b.second.empty())
						m_owned_sections[s.second].insert(b.first);
				}
			}
		});
	}

	// ---- Runs

	void Module::queue_run(const Run &r)
	{
		if(m_queue.size() >= MAX_QUEUE){
			log_w(MODULE, "The queue is full: %s on entity %s dropped",
					cs(r.handler), cs(itos(r.entity)));
			return;
		}
		m_queue.push_back(r);
	}

	// [KIT_SCENE_PACKAGES] The scenes a kit/scene_info (on the scene, as a
	// kit/environment is) lists, by the scene's id: {{scene, title (the
	// scene's name where it gives none), author}...}. [KIT_SCENE_TREE] of: an
	// entity whose list it is (a kit/ui_scene_list's, a kit/arena's): those
	// right under its scene (on the root: right under the root), where none
	// are every one.
	// simplified: right under, not deeper: a hub's list names its groups,
	// each group's its tracks; a list across the tree is the game's own
	json::Value Module::listed_scenes(const Entity *of)
	{
		if(of){
			ss_ own;
			scene_of(*of, &own);
			const uint64_t up = own.empty() ? 1 : scene_id(own);
			json::Value r = json::array();
			const json::Value all = listed_scenes();
			for(unsigned i = 0; i < all.size(); i++){
				auto s = m_entities.find(scene_id(jstr(all.at(i), "scene")));
				if(s != m_entities.end() && s->second.parent == up)
					r.append(all.at(i));
			}
			return r.size() ? r : all;
		}
		json::Value r = json::array();
		for(auto &x : m_entities){
			const Entity &s = x.second;
			if(s.kind != "scene" || !m_host.scenes.count(s.name))
				continue;
			for(auto &y : m_entities){
				const Entity &i = y.second;
				if(i.parent != s.id || i.has_pos)
					continue;
				const Instance *in = nullptr;
				for(const Instance &c : i.comps)
					if(c.type == "kit/scene_info")
						in = &c;
				if(!in || !in->params.get("listed").is_true())
					continue;
				json::Value j = json::object();
				const ss_ title = jstr(in->params, "title");
				j.set("scene", s.name);
				j.set("title", title.empty() ? s.name : title);
				j.set("author", jstr(in->params, "author"));
				r.append(j);
				break;
			}
		}
		return r;
	}

	// [KIT_SCENE_PACKAGES] The scene a player or bot (a `by`) is in now ("":
	// neither, or nowhere)
	ss_ Module::actor_scene(const ss_ &by)
	{
		ss_ scene;
		const uint64_t pid = player_id(by);
		const size_t peer = pid ? peer_of_player(pid) : 0;
		if(peer)
			return m_peers[peer].scene;
		const uint64_t aid = actor_id(by);
		auto it = aid ? m_entities.find(aid) : m_entities.end();
		if(it != m_entities.end())
			scene_of(it->second, &scene);
		return scene;
	}

	// [KIT_SCENE_PACKAGES] A link's target by name: the entity of that name
	// in the scene of the player (or bot) `by` is, the lowest id of several;
	// 0 and why without one.
	// simplified: a scan of the entities each such signal; an index of names
	// by scene is the upgrade if a game sends them often
	uint64_t Module::named_in_scene(const ss_ &name, const ss_ &by, ss_ &why)
	{
		if(!actor_id(by)){
			why = "no player set it off";
			return 0;
		}
		const ss_ scene = actor_scene(by);
		if(scene.empty()){
			why = "the player is in no scene";
			return 0;
		}
		for(auto &x : m_entities){
			ss_ s;
			if(x.second.name == name && x.second.kind.empty() &&
					scene_of(x.second, &s) && s == scene)
				return x.first;
		}
		why = "no \""+name+"\" in the scene "+scene;
		return 0;
	}

	// An input to an entity: each of its instances that has it, the value
	// as the input declares it ([KIT] stage 4d). from and output: the
	// link's other end, the builders shown it passing
	void Module::deliver(uint64_t to, const ss_ &input, const json::Value &value,
			const ss_ &by, int hops, uint64_t from, const ss_ &output)
	{
		auto it = m_entities.find(to);
		if(it == m_entities.end())
			return;
		bool flowed = false;
		for(size_t i = 0; i < it->second.comps.size(); i++){
			const Instance &in = it->second.comps[i];
			const Type &t = m_types[in.type];
			if(!t.inputs.count(input))
				continue;
			const ss_ &type = t.in_types.at(input);
			if(!signal_ok(type, value)){
				log_w(MODULE, "Entity %s's %s: its input %s takes a %s, not %s",
						cs(itos(to)), cs(in.type), cs(input), cs(type),
						cs(value.stringify().substr(0, 64)));
				add_log(to, "input "+input+" takes a "+type+", not "+
						value.stringify().substr(0, 64));
				continue;
			}
			// [KIT_AIRSHIPS] a wallet's repair is Kit's: its player's ships
			if(in.type == WALLET_TYPE && input == "repair")
				repair_ships(to);
			if(from && !flowed && m_flows.size() < MAX_FLOWS){
				json::Value f = json::array();
				f.append((int64_t)from);
				f.append(output);
				f.append((int64_t)to);
				f.append(input);
				m_flows.append(f);
				flowed = true;
			}
			Run r;
			r.entity = to;
			r.comp = i;
			r.handler = "on_input";
			r.args.append(input);
			r.args.append(type == "none" ? json::null() : value);
			r.args.append(by);
			r.by = by;
			r.hops = hops;
			queue_run(r);
		}
	}

	void Module::on_part_failed(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto &rate = m_part_fails[peer];
		const int64_t now = interface::os::time_us();
		if(now - rate.first > 60000000)
			rate = {now, 0};
		if(++rate.second > PART_FAILS_A_MINUTE)
			return;
		SessionScope sc(*this, session_of_peer(peer));
		const json::Value j = packet.data.size() <= 2048 ?
				json::load_string(packet.data.c_str()) : json::null();
		auto pi = m_peers.find(peer);
		const json::Value &iv = j.is_object() ? j.get("id") : json::null();
		auto e = iv.is_number() && iv.as_number() >= 0 && iv.as_number() < 9e15 ?
				m_entities.find((uint64_t)iv.as_number()) : m_entities.end();
		const ss_ type = j.is_object() ? jstr(j, "type") : "";
		bool has = false;
		if(e != m_entities.end())
			for(const Instance &in : e->second.comps)
				has = has || in.type == type;
		ss_ handler = j.is_object() ? jstr(j, "handler").substr(0, 16) : "";
		if(pi == m_peers.end() || !has ||
				handler.find_first_not_of("abcdefghijklmnopqrstuvwxyz_") !=
				ss_::npos){
			log_v(MODULE, "A client part's failure from peer %zu not taken",
					peer);
			return;
		}
		ss_ err = cut_utf8(jstr(j, "error"), 300);
		for(char &c : err)
			if((unsigned char)c < 32)
				c = ' ';
		// (the camera still: before it plays, drawing for get_view)
		const ss_ line = "the client part of "+type+": "+handler+" failed on "+
				(pi->second.name == accounts::CAMERA_NAME ? ss_("the server's "
				"camera") : pi->second.name+"'s client")+": "+err;
		log_i(MODULE, "Entity %s: %s", cs(itos(e->first)), cs(line));
		add_log(e->first, line);
		rec_error(peer, "client_part", e->first, type, handler, err);
	}

	bool Module::peer_logs(size_t peer)
	{
		PeerLog &l = m_peer_logs[peer];
		const int64_t now = interface::os::time_us();
		if(now - l.since >= 1000000){
			if(l.dropped)
				log_i(MODULE, "Peer %zu: %zu more lines in a second not logged",
						peer, l.dropped);
			l.since = now;
			l.n = 0;
			l.dropped = 0;
		}
		if(l.n < PEER_LOGS){
			l.n++;
			return true;
		}
		l.dropped++;
		return false;
	}

	bool Module::edit_allowed(size_t peer)
	{
		const int64_t now = interface::os::time_us();
		auto it = m_edit_tokens.find(peer);
		if(it == m_edit_tokens.end())
			it = m_edit_tokens.insert(std::make_pair(peer,
					std::make_pair(EDIT_BURST, now))).first;
		auto &b = it->second;
		b.first = std::min(EDIT_BURST, b.first + (now - b.second) * 1e-6 *
				EDIT_RATE);
		b.second = now;
		if(b.first < 1)
			return false;
		b.first -= 1;
		return true;
	}

	// The log of the entity a builder has selected, to them: whole as they
	// select it, then as it grows
	void Module::send_log(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end() || !pi->second.editing || !pi->second.sel)
			return;
		json::Value j = json::object(), lines = json::array();
		j.set("id", (int64_t)pi->second.sel);
		for(const ss_ &l : m_logs[pi->second.sel])
			lines.append(l);
		j.set("lines", lines);
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:log", j.stringify());
		});
	}

	// At a tick's end: the builders are sent the signals that passed along
	// links (their lines light up), and their selection's new log lines
	void Module::send_debug()
	{
		sv_<size_t> editors;
		for(auto &p : m_peers)
			if(p.second.editing)
				editors.push_back(p.first);
		if(!editors.empty() && m_flows.size()){
			const ss_ data = m_flows.stringify();
			network::access(m_server, [&](network::Interface *inetwork){
				for(size_t peer : editors)
					inetwork->send(peer, "kit:flow", data);
			});
		}
		m_flows = json::array();
		for(auto &sf : m_play_flows){
			if(!sf.second.size())
				continue;
			const ss_ data = sf.second.stringify();
			network::access(m_server, [&](network::Interface *inetwork){
				for(auto &p : m_peers)
					if(!p.second.editing && p.second.scene == sf.first)
						inetwork->send(p.first, "kit:flow", data);
			});
		}
		m_play_flows.clear();
		for(size_t peer : editors)
			if(m_log_dirty.count(m_peers[peer].sel))
				send_log(peer);
		m_log_dirty.clear();
	}
	// The peer a player's name is, in a scene (0: none)
	size_t Module::peer_of(const ss_ &name, const ss_ &scene)
	{
		for(auto &p : m_peers)
			if(p.second.name == name && p.second.scene == scene)
				return p.first;
		return 0;
	}

	// c:teleport(pos[, {yaw, scene, entity}]): the player who set the run
	// off, in the entity's scene, moved by the app, with a yaw looking that
	// way level ([KIT_SPAWNER_PLAYERS]). A component moves no one else.
	// [KIT_SCENES] `scene`: to pos in another scene of the composition (the
	// app moving them there); `entity`: to that entity's place, in its
	// scene, arriving there silently (its zone not entered)
	void Module::teleport(const Entity &e, const ss_ &type, const ss_ &who,
			const json::Value &pos, const json::Value &yaw,
			const json::Value &to_scene_v,
			const json::Value &to_entity)
	{
		ss_ scene;
		// [KIT_SCENE_PACKAGES] from the root (a kit/lobby there): the player
		// wherever they are
		const bool root = !scene_of(e, &scene) && e.parent == 1;
		if(root && !who.empty())
			for(auto &p : m_peers)
				if(p.second.name == who)
					scene = p.second.scene;
		const size_t peer = who.empty() ? 0 : peer_of(who, scene);
		ss_ target = to_scene_v.is_string() ? to_scene_v.as_string() : scene;
		double x = 0, y = 0, z = 0;
		const Entity *te = nullptr;
		// [KIT_SCENE_PACKAGES] a scene and no place: onto its spawner of
		// players (its last, as a join's), else its World's spawn
		bool onto_spawn = false;
		double spawn_look = NAN;
		if(to_scene_v.is_string() && !pos_ok(pos) && !to_entity.is_number() &&
				m_host.scenes.count(target)){
			if(!scene_spawner(target, x, y, z, spawn_look))
				scene_spawn(target, x, y, z);
			onto_spawn = true;
		}
		if(to_entity.is_number()){
			auto it = m_entities.find((uint64_t)to_entity.as_number());
			if(it != m_entities.end() && it->second.has_pos &&
					it->second.kind.empty()){
				te = &it->second;
				ss_ ts;
				if(scene_of(*te, &ts)){
					target = ts;
					double w[3];
					world_of(*te, w);
					x = w[0];
					y = w[1];
					z = w[2];
				} else {
					te = nullptr;
				}
			}
		} else if(pos_ok(pos)){
			x = pos.at(0u).as_number();
			y = pos.at(1u).as_number();
			z = pos.at(2u).as_number();
		}
		const bool other = target != scene;
		const char *why = !m_host.moves_players && !m_host.controls ?
				"the app moves no players" :
				who.empty() ? "no player set it off" :
				!peer ? "the player is not in its scene" :
				to_entity.is_number() && !te ? "the target is not a placed entity" :
				!to_entity.is_number() && !pos_ok(pos) && !onto_spawn ?
						"not a position" :
				other && !m_host.scenes.count(target) ?
						"no scene of that name" :
				other && !m_host.make_scene ?
						"the app moves no one between scenes" : nullptr;
		if(why){
			log_w(MODULE, "Entity %s's %s: a teleport refused: %s",
					cs(itos(e.id)), cs(type), why);
			add_log(e.id, ss_("a teleport refused: ")+why);
			return;
		}
		// [KIT_TEMPLATE_CLEANUP] onto a spawner of players with no yaw given:
		// facing its way, as a join there does (Crag Trial's start)
		if(te && !yaw.is_number())
			for(auto &in : te->comps){
				const Type &t = m_types[in.type];
				if(t.spawn && (t.spawn_param.empty() ||
						in.params.get(t.spawn_param).is_true())){
					double w[3];
					Turn q;
					world_of(*te, w, &q);
					spawn_look = norm_yaw(q.yaw());
				}
			}
		const double look = yaw.is_number() && std::isfinite(yaw.as_number()) ?
				norm_yaw(yaw.as_number()) : spawn_look;
		const ss_ in = other ? " in the scene "+target : "";
		if(std::isnan(look))
			log_i(MODULE, "Entity %s's %s teleports %s to (%g, %g, %g)%s",
					cs(itos(e.id)), cs(type), cs(who), x, y, z, cs(in));
		else
			log_i(MODULE, "Entity %s's %s teleports %s to (%g, %g, %g)%s "
					"facing %g", cs(itos(e.id)), cs(type), cs(who), x, y, z,
					cs(in), look);
		if(te)
			m_arrive[who] = std::make_pair(te->id,
					now_us() + 10000000);
		to_scene(peer, other ? target : "", x, y, z, look);
	}

	// [KIT_CTF] c:move(pos, {fall}): the entity itself to a place in the
	// world (and what is under it with it), back where it was at Stop; with
	// fall, onto the first solid below there (fall_to), on_fall(c, pos)
	// after (pos where it landed; nil: nothing below, it stayed). A
	// player's entity (c:teleport moves them) or one owning voxels is
	// refused
	void Module::move_fx(Entity &e, size_t comp, const json::Value &m, const ss_ &by)
	{
		const uint64_t id = e.id;
		const ss_ type = comp < e.comps.size() ? e.comps[comp].type : "";
		double w[3];
		for(unsigned k = 0; k < 3; k++)
			w[k] = m.at(k).is_number() ? m.at(k).as_number() : 0;
		ss_ why;
		if(!e.has_pos || e.kind == "player")
			why = "it has no place of its own to move";
		else if(!owned_cells(e).empty())
			why = "it owns voxels";
		for(int k = 0; k < 3 && why.empty(); k++)
			if(!std::isfinite(w[k]) || std::fabs(w[k]) > MAX_COORD)
				why = "past the world's coordinates";
		if(!why.empty()){
			log_w(MODULE, "Entity %s's %s: a move refused: %s", cs(itos(id)),
					cs(type), cs(why));
			add_log(id, "a move refused: "+why);
			return;
		}
		const bool fall = m.at(3u).is_true();
		const bool landed = !fall || fall_to(e, w);
		if(landed){
			if(!m_seat_home.count(id))
				m_seat_home[id] = home_of(e);
			double l[3];
			to_local(e.parent, w, l);
			for(int k = 0; k < 3; k++)
				e.pos[k] = l[k];
			place_nodes(id);
			log_i(MODULE, "Entity %s's %s moves to (%g, %g, %g)", cs(itos(id)),
					cs(type), w[0], w[1], w[2]);
		} else {
			log_i(MODULE, "Entity %s's %s: nothing to fall onto below (%g, "
					"%g, %g)", cs(itos(id)), cs(type), w[0], w[1], w[2]);
		}
		if(!fall || !m_types[type].handlers.count("on_fall"))
			return;
		Run r;
		r.entity = id;
		r.comp = comp;
		r.handler = "on_fall";
		r.by = by;
		if(landed){
			json::Value p = json::array();
			for(int k = 0; k < 3; k++)
				p.append(w[k]);
			r.args.append(p);
		} else {
			r.args.append(json::null());
		}
		queue_run(r);
	}

	// [KIT_CTF] A point dropped onto the first solid voxel below its cell
	// (or a heightmap's ground over it): w[1] the middle of the cell over
	// it (the ground + 0.5). A cell not loaded counts as solid, as
	// move.lua's; false: nothing down to the World's bottom
	bool Module::fall_to(const Entity &e, double w[3])
	{
		ss_ scene;
		main_context::SceneReference sr = scene_of(e, &scene);
		const int x = (int)std::floor(w[0] + 0.5),
				z = (int)std::floor(w[2] + 0.5),
				bottom = WORLD_SECTION_Y0 * WORLD_SECTION;
		bool found = false;
		double y = 0;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *vw = sr ? ivw->get_instance(sr) : nullptr;
			if(!vw)
				return;
			interface::VoxelRegistry *reg = vw->get_voxel_reg();
			const auto &fmt = reg->get_format();
			const pv::Vector3DInt16 ss = vw->get_section_size_voxels();
			auto div = [](int a, int b){ return a >= 0 ? a / b : -((-a + b - 1) / b); };
			for(int j = (int)std::floor(w[1] + 0.5) - 1; j >= bottom; j--){
				const pv::Vector3DInt16 sp(div(x, ss.getX()), div(j, ss.getY()),
						div(z, ss.getZ()));
				bool solid = !vw->is_section_loaded(sp);
				if(!solid){
					const interface::VoxelDefinition *d = reg->get((uint32_t)
							fmt.id.get(vw->get_voxel(pv::Vector3DInt32(x, j, z),
							true).data));
					solid = d && d->physically_solid;
				}
				if(solid){
					found = true;
					y = j + 1;
					break;
				}
			}
		});
		// The World's heightmap ground, where it is over the voxels found
		World *wd = world_at(sr);
		WorldScope ws(m_w, wd);
		if(wd && m_w->world_scene && sr == m_w->world_scene &&
				m_w->wp.heightmap())
			heightmap::access(m_server, [&](heightmap::Interface *ih){
				heightmap::Instance *map = ih->get_instance(m_w->world_scene);
				if(!map)
					return;
				const double g = map->height_at((float)w[0], (float)w[2]) + 0.5;
				if(g <= w[1] && (!found || g > y)){
					found = true;
					y = g;
				}
			});
		if(found)
			w[1] = y;
		return found;
	}

	// [KIT_CTF] c:speed(player, factor): the player's movement's `speed`
	// times factor (0...10) from now on, on the server's steps and their
	// client's prediction (controls_for sends the parameters), until the
	// next call, their body's going (a leave, another session) or Stop. A
	// player it reaches: the run's, or any for a type with `reads_players`
	void Module::speed_fx(const Entity &e, size_t comp, const ss_ &by,
			const json::Value &s)
	{
		const json::Value &who = s.at(0u);
		const uint64_t pid = who.is_string() ? player_id(who.as_string()) :
				who.is_number() && who.as_number() > 0 ?
				(uint64_t)who.as_number() : 0;
		const double f = s.at(1u).is_number() ? s.at(1u).as_number() : 1;
		// [KIT_BOT_DRIVE] a driving bot's (sync_motions() puts it on its car)
		if(const Entity *bot = who.is_string() ? bot_of(who.as_string()) : nullptr){
			if(!reach(e, comp, by).count(bot->id) || !(f >= 0 && f <= 10))
				return add_log(e.id, "speed "+who.as_string()+" refused: "+
						(f >= 0 && f <= 10 ? "not a player it reaches" : "a factor from 0 to 10"));
			if(m_bot_bodies[bot->id].speed != f)
				log_i(MODULE, "%s's speed x%g", cs(bot_name(*bot)), f);
			m_bot_bodies[bot->id].speed = f;
			return;
		}
		auto pi = m_entities.find(pid);
		ss_ why;
		if(pi == m_entities.end() || pi->second.kind != "player")
			why = "no player";
		else if(!reach(e, comp, by).count(pid))
			why = "not a player it reaches";
		else if(!(f >= 0 && f <= 10))
			why = "a factor from 0 to 10";
		const size_t peer = why.empty() ? peer_of_player(pid) : 0;
		if(why.empty() && (!peer || !m_host.controls))
			why = "they are not here";
		if(!why.empty()){
			add_log(e.id, "speed "+itos(pid)+" refused: "+why);
			return;
		}
		Body &b = m_bodies[peer];
		if(b.speed != f)
			log_i(MODULE, "%s's speed x%g", cs(pi->second.name), f);
		b.speed = f;
	}

	void Module::body_var_fx(const Entity &e, size_t comp, const ss_ &by,
			const json::Value &s)
	{
		const json::Value &who = s.at(0u), &k = s.at(1u), &v = s.at(2u);
		const uint64_t pid = who.is_string() ? player_id(who.as_string()) :
				who.is_number() && who.as_number() > 0 ?
				(uint64_t)who.as_number() : 0;
		const ss_ key = k.is_string() ? k.as_string() : ss_();
		bool key_ok = !key.empty() && key.size() <= 32 &&
				!(key[0] >= '0' && key[0] <= '9');
		for(char ch : key)
			key_ok = key_ok && (ch == '_' || (ch >= 'a' && ch <= 'z') ||
					(ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9'));
		const bool clear = v.is_undefined() || v.is_null();
		const bool pub = !clear && s.at(3u).is_true();
		auto pi = m_entities.find(pid);
		// [KIT_BOT_DRIVE] a driving bot's (step_drives() puts them in its state)
		const Entity *bot = who.is_string() ? bot_of(who.as_string()) : nullptr;
		ss_ why;
		if(!key_ok)
			why = "a key of 1 to 32 letters, digits or _";
		else if(!clear && !(v.is_true() || v.is_false() ||
				(v.is_number() && std::isfinite(v.as_number())) ||
				(v.is_string() && v.as_string().size() <= 64)))
			why = "a value is a number, a boolean or a string of at most 64 bytes";
		else if(!bot && (pi == m_entities.end() || pi->second.kind != "player"))
			why = "no player";
		else if(!reach(e, comp, by).count(bot ? bot->id : pid))
			why = "not a player it reaches";
		const size_t peer = why.empty() && !bot ? peer_of_player(pid) : 0;
		if(why.empty() && !bot && (!peer || !m_host.controls))
			why = "they are not here";
		Body *b = why.empty() && !bot ? &m_bodies[peer] : nullptr;
		json::Value *vars = b ? &b->vars : why.empty() && bot ?
				&m_bot_bodies[bot->id].vars : nullptr;
		if(vars && !clear && vars->get(key).is_undefined() &&
				vars->size() >= MAX_BODY_VARS)
			why = itos(MAX_BODY_VARS)+" keys per body at most";
		if(!why.empty()){
			add_log(e.id, "body_var "+(who.is_string() ? who.as_string().substr(0, 64) :
					itos(pid))+" "+key.substr(0, 32)+" refused: "+why);
			return;
		}
		json::Value &pubs = b ? b->pub : m_bot_bodies[bot->id].pub;
		const json::Value &was = vars->get(key);
		if((clear ? was.is_undefined() :
				(!was.is_undefined() && was.stringify() == v.stringify())) &&
				pubs.get(key).is_true() == pub)
			return;
		if(clear)
			vars->del_key(key);
		else
			vars->set(key, v.deepcopy());
		if(pub)
			pubs.set(key, true);
		else if(!pubs.get(key).is_undefined())
			pubs.del_key(key);
		log_i(MODULE, "%s's body var %s = %s%s", cs(bot ? bot_name(*bot) : pi->second.name),
				cs(key), cs(clear ? ss_("nil") : v.stringify()), pub ? " (public)" : "");
		if(b)
			with_vars(*b);
		if(bot)
			public_vars(*bot, *vars, pubs, m_bot_bodies[bot->id].mvars_sent);
		else
			public_vars(pi->second, *vars, pubs, b->mvars_sent);
	}

	// [KIT_MOVE_DRAW] A body's public vars (c:body_var's {public = true}) on its
	// entity's node as "kit_mvars" (JSON, "" none) as they change: replicated to
	// the clients that have the node once a change (a node var goes when it is
	// set), a client that comes later gets it with the node. Every client's draw
	// reads them (players.lua's hooked()). Called on a change and with each pose
	// (a node made anew: another scene)
	void Module::public_vars(const Entity &e, const json::Value &vars, const json::Value &pub,
			ss_ &sent)
	{
		if(!e.node)
			return;
		json::Value o = json::object();
		for(json::Iterator it(pub); it; ++it)
			if(!vars.get(it.key()).is_undefined())
				o.set(it.key(), vars.get(it.key()));
		const ss_ js = o.size() ? o.stringify() : ss_();
		const ss_ now = itos(e.node)+"|"+js;
		if(now == sent)
			return;
		sent = now;
		log_i(MODULE, "Entity %s's public body vars: %s", cs(itos(e.id)),
				js.empty() ? "none" : cs(js));
		main_context::access(m_server, scene_of(e),
				[&](magic::Scene *sc){
			magic::Node *n = sc->GetNode(e.node);
			if(n)
				n->SetVar(magic::StringHash("kit_mvars"), magic::Variant(js.c_str()));
		});
	}

	// [KIT_VEHICLE_MOVEMENTS] c:set_param(id, type, param, value): a parameter of an
	// entity's component it reaches, from now until Stop (play's; the row keeps its
	// own). Checked as an edit's. A movement's go into its next step: a steered one's
	// next batch, a body's next input (its client told, kit:controls)
	// ([KIT_PLAYER_PARAMS] the players' bodies' movement and kit/controls too,
	// and a UI type's `ui` fields; {player = by}: player_param())
	// simplified: movements, kit/controls and `ui` read them (play_over()); the
	// other types' c.params stay their rows' (a handler's c.params would take
	// play_over() for the run's by)
	void Module::set_param_fx(const Entity &e, size_t comp, const ss_ &by, const json::Value &s)
	{
		const uint64_t id = s.at(0u).is_number() ? (uint64_t)s.at(0u).as_number() : 0;
		const ss_ type = s.at(1u).is_string() ? s.at(1u).as_string() : ss_();
		const ss_ param = s.at(2u).is_string() ? s.at(2u).as_string() : ss_();
		auto ti = m_entities.find(id);
		ss_ why;
		const Instance *in = nullptr;
		if(ti == m_entities.end() || !reach(e, comp, by).count(id))
			why = "not an entity it reaches";
		else
			for(const Instance &x : ti->second.comps)
				if(x.type == type)
					in = &x;
		const json::Value &decl = in ? m_types[type].decl.get("params").get(param) :
				json::Value();
		if(why.empty() && !in)
			why = "it has no "+type.substr(0, 64);
		else if(why.empty() && !decl.is_object())
			why = type+" has no parameter "+param.substr(0, 64);
		// [KIT_PLAYER_PARAMS] value null (nil): play's gone, the row's again
		const json::Value &v = s.at(3u);
		const bool gone = v.is_null() || v.is_undefined();
		if(why.empty() && !gone){
			const ss_ bad = check_set_param(decl, v);
			if(!bad.empty())
				why = param+" is "+bad;
		}
		// [KIT_PLAYER_PARAMS] {player = by}: a player it reaches, their own
		const json::Value &who = s.at(4u);
		uint64_t pid = 0;
		if(why.empty() && !who.is_null() && !who.is_undefined()){
			pid = who.is_string() ? actor_id(who.as_string()) :
					who.is_number() && who.as_number() > 0 ?
					(uint64_t)who.as_number() : 0;
			auto pi = m_entities.find(pid);
			if(pi == m_entities.end() || pi->second.kind != "player")
				why = "a player's own is a player's (\"player:<id>\" or an id)";
			else if(!reach(e, comp, by).count(pid))
				why = "not a player it reaches";
			// simplified: one plane a scene (plane_of()); a player's own would
			// need their body held at a depth of their own
			else if(type == "kit/controls" && param == "plane")
				why = "kit/controls' plane is the scene's, not a player's own";
		}
		if(why.empty() && pid){
			player_param(e, id, type, param, v, pid);
			return;
		}
		if(!why.empty()){
			add_log(e.id, "set_param refused: "+why);
			log_i(MODULE, "Entity %s: set_param refused: %s", cs(itos(e.id)), cs(why));
			return;
		}
		if(gone){
			auto pp = m_play_params.find(id);
			if(pp != m_play_params.end() && pp->second.erase(type+"|"+param))
				log_i(MODULE, "Entity %s's %s %s back to its own in play", cs(itos(id)),
						cs(type), cs(param));
			if(pp != m_play_params.end() && pp->second.empty())
				m_play_params.erase(pp);
			return;
		}
		m_play_params[id][type+"|"+param] = v;
		log_i(MODULE, "Entity %s's %s %s set to %s in play", cs(itos(id)), cs(type),
				cs(param), cs(v.stringify()));
	}

	// [KIT_PLAYER_PARAMS] c:set_param(id, type, param, value, {player = by}):
	// that player's own value (null: gone), checked as set_param_fx() does. Read
	// for them alone wherever the parameter is read for a player: their
	// kit/controls (controls_for()), their body's movement (body_movement(): the
	// server's steps and their prediction), a UI type's `ui` (their client's,
	// send_player_params()). A change counts toward PLAYER_PARAM_RATE a second
	// (the same value again is free), PLAYER_PARAM_MAX values a player
	void Module::player_param(const Entity &e, uint64_t id, const ss_ &type,
			const ss_ &param, const json::Value &v, uint64_t pid)
	{
		const bool gone = v.is_null() || v.is_undefined();
		PlayerParams &pp = m_player_params[pid];
		auto &vals = pp.vals[id];
		const ss_ key = type+"|"+param;
		auto it = vals.find(key);
		if(gone ? it == vals.end() : it != vals.end() &&
				it->second.stringify() == v.stringify()){
			if(vals.empty())
				pp.vals.erase(id);
			return;
		}
		const ss_ who = m_entities[pid].name;
		const int64_t sec = interface::os::time_us() / 1000000;
		if(pp.sec != sec)
			pp.sec = sec, pp.n = 0;
		ss_ why;
		if(pp.n >= PLAYER_PARAM_RATE)
			why = "past "+itos(PLAYER_PARAM_RATE)+" changes a second for "+who;
		else if(!gone && it == vals.end() && pp.count >= PLAYER_PARAM_MAX)
			why = "past "+itos((int64_t)PLAYER_PARAM_MAX)+" values for "+who;
		if(!why.empty()){
			// (logged once a second: a flood logs no flood)
			if(pp.refused_sec != sec){
				pp.refused_sec = sec;
				add_log(e.id, "set_param refused: "+why);
				log_i(MODULE, "Entity %s: set_param refused: %s", cs(itos(e.id)),
						cs(why));
			}
			if(vals.empty())
				pp.vals.erase(id);
			return;
		}
		pp.n++;
		if(gone){
			vals.erase(it);
			pp.count--;
			if(vals.empty())
				pp.vals.erase(id);
			log_i(MODULE, "Entity %s's %s %s back for %s in play", cs(itos(id)),
					cs(type), cs(param), cs(who));
			return;
		}
		if(it == vals.end())
			pp.count++;
		vals[key] = v;
		log_i(MODULE, "Entity %s's %s %s set to %s for %s in play", cs(itos(id)),
				cs(type), cs(param), cs(v.stringify()), cs(who));
	}

	void Module::attach_fx(Entity &e, size_t comp, const ss_ &by, const json::Value &a)
	{
		const json::Value &who = a.at(0u);
		const uint64_t pid = who.is_string() ? actor_id(who.as_string()) :
				who.is_number() && who.as_number() > 0 ?
				(uint64_t)who.as_number() : 0;
		const ss_ bone = jstr_at(a, 1);
		auto pi = m_entities.find(pid);
		ss_ why, es, ps;
		// ([KIT_GUIDE_BOTS_2] or a bot)
		if(pi == m_entities.end() || (pi->second.kind != "player" &&
				!is_bot(pi->second)) || !pi->second.has_pos)
			why = "no placed player";
		else if(!reach(e, comp, by).count(pid))
			why = "not a player it reaches";
		else if(!e.has_pos || e.kind == "player")
			why = "it has no place of its own";
		else if(!owned_cells(e).empty())
			why = "it owns voxels";
		else if(!scene_of(e, &es) || !scene_of(pi->second, &ps) || es != ps)
			why = "the player is in another scene";
		else if(bone != "" && bone != "head" && bone != "body" && bone != "hand")
			why = "a bone: head, body, hand or none";
		Attach at;
		for(int k = 0; k < 3 && why.empty(); k++){
			const json::Value &v = a.at(2 + k);
			at.off[k] = v.is_number() ? v.as_number() : 0;
			if(!std::isfinite(at.off[k]) || std::fabs(at.off[k]) > 16)
				why = "an offset of 16 m at most";
		}
		if(!why.empty()){
			add_log(e.id, "attach to "+itos(pid)+" refused: "+why);
			log_w(MODULE, "Entity %s: an attach refused: %s", cs(itos(e.id)),
					cs(why));
			return;
		}
		at.player = pid;
		at.bone = bone;
		if(!m_seat_home.count(e.id))
			m_seat_home[e.id] = home_of(e);
		m_attached[e.id] = at;
		log_i(MODULE, "Entity %s attached to %s (%s, %g, %g, %g)",
				cs(itos(e.id)), cs(is_bot(pi->second) ? bot_name(pi->second) :
				pi->second.name), bone.empty() ? "feet" :
				cs(bone), at.off[0], at.off[1], at.off[2]);
		attach_tick(e.id);
	}

	void Module::detach(uint64_t id, const ss_ &why)
	{
		auto ai = m_attached.find(id);
		if(ai == m_attached.end())
			return;
		m_attached.erase(ai);
		auto ei = m_entities.find(id);
		if(ei != m_entities.end() && ei->second.node)
			main_context::access(m_server, scene_of(ei->second),
					[&](magic::Scene *sc){
				magic::Node *n = sc->GetNode(ei->second.node);
				if(n)
					n->SetVar(magic::StringHash("kit_attach"),
							magic::Variant(""));
			});
		log_i(MODULE, "Entity %s detached (%s)", cs(itos(id)), cs(why));
	}

	// Each attached entity's place kept on its player's (only = one now):
	// the bone's rough height over the feet, the offset turned by the
	// view's yaw; the client's node told once it is there
	void Module::attach_tick(uint64_t only)
	{
		const int64_t now = interface::os::time_us();
		sv_<std::pair<uint64_t, ss_>> gone;
		for(auto &ap : m_attached){
			if(only && ap.first != only)
				continue;
			Attach &a = ap.second;
			auto ei = m_entities.find(ap.first);
			auto pi = m_entities.find(a.player);
			ss_ es, ps;
			if(ei == m_entities.end() || !ei->second.has_pos){
				gone.push_back({ap.first, "it is gone"});
				continue;
			}
			if(pi == m_entities.end() || !pi->second.has_pos ||
					!scene_of(ei->second, &es) || !scene_of(pi->second, &ps) ||
					es != ps){
				gone.push_back({ap.first, "its player is gone"});
				continue;
			}
			Entity &e = ei->second;
			if(e.node && a.told != e.node){
				a.told = e.node;
				char buf[160];
				snprintf(buf, sizeof buf, "%llu %s %g %g %g",
						(unsigned long long)a.player, a.bone.empty() ? "-" :
						a.bone.c_str(), a.off[0], a.off[1], a.off[2]);
				main_context::access(m_server, scene_of(e), [&](magic::Scene *sc){
					magic::Node *n = sc->GetNode(e.node);
					if(n)
						n->SetVar(magic::StringHash("kit_attach"),
								magic::Variant(buf));
				});
			}
			if(!only && now - a.at_us < ATTACH_US)
				continue;
			a.at_us = now;
			double yaw = 0;
			const size_t peer = peer_of_player(a.player);
			auto bi = peer ? m_bodies.find(peer) : m_bodies.end();
			if(bi != m_bodies.end())
				yaw = bi->second.look_yaw * 0.017453292519943295;
			// The bone's place on the body (simplified: its rest, the
			// model's; players.lua draws it posed)
			double b[3] = {0, 0, 0};
			if(a.bone == "head")
				b[1] = 1.3;
			else if(a.bone == "body")
				b[1] = 1.0;
			else if(a.bone == "hand")
				b[0] = 0.3, b[1] = 0.8;
			const double lx = b[0] + a.off[0], lz = b[2] + a.off[2];
			// (the player's entity's place is its feet's cell's middle;
			// [KIT_GUIDE_BOTS_2] a bot's in the world, its yaw its own)
			double pw[3] = {pi->second.pos[0], pi->second.pos[1], pi->second.pos[2]};
			if(pi->second.kind != "player"){
				Turn bq;
				world_of(pi->second, pw, &bq);
				yaw = bq.yaw() * 0.017453292519943295;
			}
			double w[3] = {pw[0] + lx * std::cos(yaw) +
					lz * std::sin(yaw), pw[1] - 0.5 + b[1] + a.off[1],
					pw[2] - lx * std::sin(yaw) + lz * std::cos(yaw)};
			double l[3];
			to_local(e.parent, w, l);
			if(std::fabs(l[0] - e.pos[0]) + std::fabs(l[1] - e.pos[1]) +
					std::fabs(l[2] - e.pos[2]) < 0.01)
				continue;
			for(int k = 0; k < 3; k++)
				e.pos[k] = l[k];
			place_nodes(e.id);
		}
		for(auto &g : gone)
			detach(g.first, g.second);
	}

	// ---- [KIT_ENVIRONMENT] The environment: a scene's own kit/environment
	// (on its scene entity, no position), else the root's; its parameters
	// over the type's defaults and what its signals set (state.set). Kit
	// keeps its clock (the time of day going at day_minutes a day) and
	// tells the clients in the scene ("kit:environment") as it changes;
	// the season's voxel textures go as a registry ("kit:season")

	// The environment instance on an entity (nullptr: none)
	const Instance* Module::env_on(const Entity &e)
	{
		if(e.has_pos || !e.kind.empty())
			return nullptr;
		for(const Instance &i : e.comps)
			if(m_types.count(i.type) && m_types[i.type].environment &&
					i.disabled.empty())
				return &i;
		return nullptr;
	}

	// The environment on an entity's children: the root's (1) or a
	// scene's; its entity's id in *id
	const Instance* Module::env_at(uint64_t parent, uint64_t *id)
	{
		if(!parent)
			return nullptr;
		for(auto &p : m_entities){
			if(p.second.parent != parent)
				continue;
			const Instance *in = env_on(p.second);
			if(in){
				if(id)
					*id = p.first;
				return in;
			}
		}
		return nullptr;
	}

	// A scene's: its own, else the root's; from says which ([KIT_SCENE_TREE]
	// a scene's it is under before the root's, the nearest first: "scene")
	const Instance* Module::env_of(const ss_ &scene, uint64_t *id,
			const char **from)
	{
		for(uint64_t h : scene_chain(scene))
			if(const Instance *in = env_at(h, id)){
				if(from)
					*from = h == 1 ? "root" : "scene";
				return in;
			}
		if(from)
			*from = "root";
		return nullptr;
	}

	json::Value Module::env_values(const Instance &in)
	{
		json::Value v = params_of(in.type, &in);
		const json::Value &set = in.state.get("set");
		if(set.is_object())
			for(json::Iterator it(set); it; ++it)
				if(v.get(it.key()).is_number() ? (*it).is_number() :
						v.get(it.key()).is_boolean() ? (*it).is_boolean() :
						v.get(it.key()).is_string() && (*it).is_string())
					v.set(it.key(), *it);
		return v;
	}

	// [KIT_ENV_INHERIT] A scene's environment's values: each parameter the
	// nearest environment's from the scene up that has it as its own, else
	// the type's default; undefined with none. clock: the entity whose
	// clock it runs on, the nearest with the time or day_minutes its own
	json::Value Module::env_merged(const ss_ &scene, uint64_t *clock)
	{
		uint64_t ck = 0;
		const Instance *nearest = env_of(scene, &ck);
		if(!nearest)
			return json::Value();
		json::Value v = params_of(nearest->type, nullptr);
		const sv_<uint64_t> chain = scene_chain(scene);
		for(size_t i = chain.size(); i-- > 0;){
			uint64_t id = 0;
			const Instance *in = env_at(chain[i], &id);
			if(!in)
				continue;
			const json::Value own = env_values(*in);
			for(json::Iterator it(own); it; ++it)
				if(!v.get(it.key()).is_undefined() &&
						env_own(chain[i], *in, it.key()))
					v.set(it.key(), *it);
			if(env_own(chain[i], *in, "time") ||
					env_own(chain[i], *in, "day_minutes"))
				ck = id;
		}
		if(clock)
			*clock = ck;
		return v;
	}

	// [KIT_ENV_INHERIT] A scene's environment entity's parameters it has
	// from above, {name: value} (empty: the root's, or all its own)
	json::Value Module::env_inherited(const Entity &e, const Instance &in)
	{
		json::Value out = json::object();
		auto s = m_entities.find(e.parent);
		if(e.parent == 1 || s == m_entities.end() || s->second.kind != "scene" ||
				env_on(e) != &in)
			return out;
		const json::Value v = env_merged(s->second.name);
		for(json::Iterator it(v); it; ++it)
			if(!env_own(e.parent, in, it.key()))
				out.set(it.key(), *it);
		return out;
	}

	// [KIT_LIGHTING_SCENE] A scene's lighting: the nearest environment's
	// from the scene up that says other than inherit; inherit on the root's
	// is fast_physical, no environment on the root cartoon.
	// [KIT_ENV_INHERIT] a scene's counts where it is its own
	ss_ Module::env_lighting(const ss_ &scene)
	{
		for(uint64_t h : scene_chain(scene)){
			const Instance *in = env_at(h);
			const json::Value l = in && env_own(h, *in, "lighting") ?
					env_values(*in).get("lighting") : json::Value();
			if(l.is_string() && l.as_string() != "inherit")
				return l.as_string();
			if(h == 1)
				return in ? "fast_physical" : "cartoon";
		}
		return "cartoon";
	}

	// ([KIT_ENV_INHERIT] v a scene's merged values, id the entity whose
	// clock: the time as v has it, set_time's count as id's has it)
	Module::EnvClock& Module::env_clock(uint64_t id, const json::Value &v)
	{
		EnvClock &c = m_env_clock[id];
		const int64_t now = now_us();
		auto e = m_entities.find(id);
		const Instance *in = e == m_entities.end() ? nullptr : env_on(e->second);
		const ss_ seq = v.get("time").stringify()+"|"+(in ?
				in->state.get("time_set").stringify() : ss_());
		const double minutes = std::max(0.0, env_num(v, "day_minutes", 0));
		if(seq != c.seq){
			c.seq = seq;
			c.base = std::fmod(std::max(0.0, env_num(v, "time", 15)), 24.0);
			c.at = now;
			c.minutes = minutes;
			c.last = -1;
		} else if(minutes != c.minutes){
			c.base = env_hours(c, now);
			c.at = now;
			c.minutes = minutes;
		}
		return c;
	}

	double Module::env_hours(const EnvClock &c, int64_t now)
	{
		if(c.minutes <= 0)
			return c.base;
		const double h = c.base + (double)(now - c.at) / 1e6 / 60.0 /
				c.minutes * 24.0;
		return std::fmod(h, 24.0);
	}

	// What the clients of a scene are told: {"on"} with none, else the
	// values, "from" (root or scene) and the time now
	json::Value Module::env_json(const ss_ &scene, ss_ *key)
	{
		json::Value j = json::object();
		uint64_t id = 0;
		const char *from = "root";
		const Instance *in = env_of(scene, &id, &from);
		j.set("on", in != nullptr);
		if(!in){
			if(key)
				*key = j.stringify();
			return j;
		}
		uint64_t clock = id;
		const json::Value v = env_merged(scene, &clock);
		for(json::Iterator it(v); it; ++it)
			j.set(it.key(), *it);
		j.set("from", from);
		j.set("entity", (int64_t)id);
		j.set("lighting", env_lighting(scene));
		// and the voxel types that give light ({name: 1..15}), which
		// physical draws
		json::Value lamps = json::object();
		for(auto &m : m_registered)
			if(m.second.light > 0)
				lamps.set(m.first, (int64_t)std::min(15, m.second.light));
		j.set("lamps", lamps);
		EnvClock &c = env_clock(clock, v);
		if(key)
			*key = j.stringify()+"|"+itos(c.at)+"|"+std::to_string(c.base);
		j.set("time", env_hours(c, now_us()));
		return j;
	}

	void Module::send_env(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return;
		const ss_ s = env_json(pi->second.scene).stringify();
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:environment", s);
		});
		send_season(pi->second.scene, (int64_t)peer);
	}

	// Each tick: a scene's environment changed is told to its peers; the
	// clocks' dawn (6) and dusk (18) run on_daytime, Running
	void Module::env_tick()
	{
		for(auto &sc : m_host.scenes){
			const ss_ &scene = sc.first;
			if(!scene_id(scene))
				continue;
			ss_ key;
			const json::Value j = env_json(scene, &key);
			ss_ &sent = m_env_sent[scene];
			if(key != sent){
				sent = key;
				const ss_ s = j.stringify();
				log_i(MODULE, "Environment of the scene %s: %s", cs(scene),
						cs(s.substr(0, 400)));
				network::access(m_server, [&](network::Interface *inetwork){
					for(auto &p : m_peers)
						if(p.second.scene == scene)
							inetwork->send(p.first, "kit:environment", s);
				});
			}
			send_season(scene, -1);
		}
		const int64_t now = now_us();
		for(auto &c : m_env_clock){
			auto e = m_entities.find(c.first);
			const Instance *in = e == m_entities.end() ? nullptr :
					env_on(e->second);
			if(!in)
				continue;
			const double h = env_hours(c.second, now);
			const double was = c.second.last;
			c.second.last = h;
			if(was < 0 || c.second.minutes <= 0 || !m_session.running)
				continue;
			for(double mark : {6.0, 18.0}){
				const bool passed = was <= h ? (was < mark && h >= mark) :
						(was < mark || h >= mark);
				if(!passed)
					continue;
				Run r;
				r.entity = c.first;
				r.comp = in - &e->second.comps[0];
				r.handler = "on_daytime";
				r.args.append(mark == 6.0 ? "dawn" : "dusk");
				queue_run(r);
			}
		}
	}

	// The season's registry to a scene's peers (-1: those not told it
	// yet) or one peer: the base registry with the season textures of the
	// materials that have them; "" swaps back
	void Module::send_season(const ss_ &scene, int64_t peer)
	{
		const ss_ season = jstr(env_merged(scene), "season");
		if(peer < 0 && m_season_sent[scene] == season)
			return;
		if(peer < 0)
			m_season_sent[scene] = season;
		auto si = m_host.scenes.find(scene);
		if(si == m_host.scenes.end() || !si->second)
			return;
		size_t count = 0;
		sv_<interface::VoxelDefinition> defs;
		interface::VoxelFormat format;
		interface::VoxelSelector look;
		bool have = false;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *r = w->get_voxel_reg();
			if(!r)
				return;
			count = r->get_count();
			have = true;
			std::pair<size_t, ss_> &c = m_season_regs[scene+"\n"+season];
			if(c.first == count && count)
				return;
			defs = r->get_all();
			format = r->get_format();
			look = r->get_look_selector();
		});
		if(!have)
			return;
		std::pair<size_t, ss_> &c = m_season_regs[scene+"\n"+season];
		if(c.first != count || !count){
			size_t swapped = 0;
			for(interface::VoxelDefinition &d : defs){
				const ss_ &n = d.name.block_name;
				auto mi = m_registered.find(n.substr(0, n.find(':')));
				if(mi == m_registered.end())
					continue;
				auto se = mi->second.seasons.find(season);
				if(se == mi->second.seasons.end())
					continue;
				for(int f = 0; f < 6; f++)
					d.textures[f].resource_name = se->second[f == 0 ? 0 :
							f == 1 ? 2 : 1];
				swapped++;
			}
			ss_ data;
			if(swapped){
				up_<interface::VoxelRegistry> reg(
						interface::createVoxelRegistry());
				reg->set_format(format);
				reg->add_voxels(defs);
				reg->set_look_selector(look);
				data = reg->serialize();
			}
			c = std::make_pair(count, data);
			log_i(MODULE, "Season %s of the scene %s: %zu voxel types' "
					"textures swapped", cs(season.empty() ? "none" : season),
					cs(scene), swapped);
		}
		const ss_ msg = season+"\n"+c.second;
		network::access(m_server, [&](network::Interface *inetwork){
			if(peer >= 0){
				inetwork->send((size_t)peer, "kit:season", msg);
				return;
			}
			for(auto &p : m_peers)
				if(p.second.scene == scene)
					inetwork->send(p.first, "kit:season", msg);
		});
	}

	// ---- The players' inventory: count, add, take and list (api.h), Kit's
	// own counts (m_items) unless one component replaces them

	// The replacing provider: the first authored instance (by entity id)
	// whose type has inventory = true; another is refused, logged once
	void Module::pick_provider()
	{
		const uint64_t was = m_provider;
		const size_t was_comp = m_provider_comp;
		m_provider = 0;
		m_provider_comp = 0;
		for(auto &p : m_entities){
			if(!authored(p.second))
				continue;
			for(size_t i = 0; i < p.second.comps.size(); i++){
				const Instance &in = p.second.comps[i];
				if(!m_types[in.type].inventory)
					continue;
				if(!m_provider){
					m_provider = p.first;
					m_provider_comp = i;
					continue;
				}
				const ss_ k = itos(p.first)+"/"+itos(i)+"/"+in.type;
				if(m_inv_refused.insert(k).second)
					log_w(MODULE, "Entity %s's %s would provide the players' "
							"inventory, which entity %s's %s does: refused (one "
							"replacing provider at a time)", cs(itos(p.first)),
							cs(in.type), cs(itos(m_provider)), cs(m_entities[
							m_provider].comps[m_provider_comp].type));
			}
		}
		if(m_provider != was || m_provider_comp != was_comp)
			log_i(MODULE, "The players' inventory: %s", m_provider ?
					cs("entity "+itos(m_provider)+"'s "+m_entities[m_provider].
					comps[m_provider_comp].type) : "each player entity's own");
	}

	// The replacing provider's instance, running (not disabled), or null
	Instance* Module::provider()
	{
		auto it = m_entities.find(m_provider);
		if(it == m_entities.end() || m_provider_comp >= it->second.comps.size())
			return nullptr;
		Instance &in = it->second.comps[m_provider_comp];
		return in.disabled.empty() ? &in : nullptr;
	}

	// A player's inventory ([KIT] stage 4d): the replacing provider, else
	// their entity's own (Kit's kit/inventory), running; null for neither.
	// id and comp: whose
	Instance* Module::provider_for(uint64_t player, uint64_t &id, size_t &comp)
	{
		Instance *pv = provider();
		if(pv){
			id = m_provider;
			comp = m_provider_comp;
			return pv;
		}
		Instance *own = player ? own_inventory(player) : nullptr;
		if(!own || !own->disabled.empty())
			return nullptr;
		id = player;
		comp = own - &m_entities[player].comps[0];
		return own;
	}

	// A run's inventory calls done: the player's items as the provider
	// lists them now, sent to their client
	void Module::got_items(const Entity &e, const ss_ &type, const ss_ &who,
			const json::Value &items)
	{
		json::Value mine = json::object();
		if(items.is_object())
			for(json::Iterator it(items); it; ++it){
				const double n = (*it).is_number() ? (*it).as_number() : 0;
				if(item_ok(it.key()) && n >= 1 && n <= MAX_ITEMS &&
						n == std::floor(n))
					mine.set(it.key(), (int64_t)n);
			}
		log_i(MODULE, "Entity %s's %s: %s has %s", cs(itos(e.id)), cs(type),
				cs(who), cs(mine.stringify()));
		// [KIT_TOOLS_1] what the hands may hold
		m_items_seen[who] = mine;
		check_hands(who, mine);
		// [KIT_INVENTORY_PLAY] what did not fit dropped, the slots sent
		slots_changed(who);
		if(app_items()){
			json::Value &had = m_app_items[who];
			if(!had.is_object())
				had = json::object();
			m_server->emit_event("kit:items", new ItemsChanged(who,
					had.deepcopy(), mine.deepcopy(), false));
			had = mine;
			return;
		}
		send_items(who, mine);
	}

	void Module::set_items(const ss_ &player, const json::Value &items)
	{
		json::Value mine = json::object();
		if(items.is_object())
			for(json::Iterator it(items); it; ++it){
				const double n = (*it).is_number() ? (*it).as_number() : 0;
				if(item_ok(it.key()) && n >= 1 && n == std::floor(n))
					mine.set(it.key(), (int64_t)std::min<double>(n, MAX_ITEMS));
			}
		m_app_items[player] = mine;
	}

	// c:app(what, value) ([KIT] stage 6a): the app's own types' calls into
	// its native code, the event kit:app; another author's refused
	void Module::app_call(const Entity &e, const ss_ &type, const ss_ &by,
			const ss_ &who, const json::Value &call)
	{
		const ss_ what = jstr_at(call, 0);
		if(type.compare(0, m_author.size() + 1, m_author+"/") != 0){
			log_w(MODULE, "Entity %s's %s: c:app(%s) refused: not one of the "
					"app's own types", cs(itos(e.id)), cs(type), cs(what));
			add_log(e.id, "app "+what+" refused: not one of the app's types");
			return;
		}
		AppCall *a = new AppCall();
		a->entity = e.id;
		a->type = type;
		a->what = what;
		a->value = call.at(1u).deepcopy();
		a->by = by;
		a->name = who;
		scene_of(e, &a->scene);
		a->has_pos = e.has_pos;
		double w[3] = {0, 0, 0};
		if(e.has_pos)
			world_of(e, w);
		a->x = w[0], a->y = w[1], a->z = w[2];
		log_i(MODULE, "Entity %s's %s: app %s %s", cs(itos(e.id)), cs(type),
				cs(what), cs(a->value.stringify().substr(0, 64)));
		m_server->emit_event("kit:app", a);
	}

	// A player's items to their client: as given, or their entity's own
	// inventory's ("items" of Kit's kit/inventory)
	// simplified: under a replacing provider a client is sent its list
	// only after a run that touched it, not as it joins
	void Module::send_items(const ss_ &who, json::Value mine)
	{
		if(mine.is_undefined()){
			auto it = m_players.find(who);
			const Instance *own = it == m_players.end() ? nullptr :
					own_inventory(it->second);
			mine = own ? own->state.get("items") : json::object();
		}
		const ss_ data = mine.is_object() ? mine.stringify() : "{}";
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &p : m_peers)
				if(p.second.name == who)
					inetwork->send(p.first, "kit:items", data);
		});
		// [KIT_INVENTORY_PLAY]
		send_slots(who);
	}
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
					queue_run(r);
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
	void Module::joined(size_t peer)
	{
		const Peer &p = m_peers[peer];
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
		// [KIT_AGENT_NEXT_1] the server's camera: it says when it is in
		if(peer == m_cam.peer)
			you.set("camera", true);
		for(auto &t : m_types)
			if(!t.second.client.empty())
				parts.set(t.first, t.second.client);
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:client_parts", parts.stringify());
			inetwork->send(peer, "kit:you", you.stringify());
		});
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
			if(ps.first != m_cam.peer)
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
		music_tick();
		voice_tick(); // [VOICE_CHAT]
		env_tick();
		lobby_out_tick();
		rec_round(); // [KIT_PLAYTEST_REC]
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
			if(!left_out(r.entity, maps_out))
				spent += run(r);
		}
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
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(p.first, "kit:costs", data);
			});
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
		const sv_<uint64_t> chain = scene_chain(scene);
		const Instance *best = nullptr;
		size_t rank = chain.size();
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(e.has_pos || !e.kind.empty())
				continue;
			size_t r = 0;
			while(r < rank && chain[r] != e.parent)
				r++;
			if(r >= rank)
				continue;
			for(size_t i = 0; i < e.comps.size(); i++)
				if(e.comps[i].type == type){
					best = &e.comps[i];
					rank = r;
					if(holder)
						*holder = p.first;
					if(comp)
						*comp = i;
					break;
				}
		}
		return best;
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
		// the nearest copy's of it ([KIT_RTS] none for a camera "rts")
		const json::Value cp = controls_params(scene, player);
		b.camera = jstr(cp, "camera") == "rts";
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
		const json::Value p = controls_params(pe.scene, pe.player);
		c.set("params", p);
		// The signals' state, those for everyone and this player's
		const Instance *ci = scene_instance("kit/controls", pe.scene);
		json::Value sig = json::object();
		if(ci && ci->state.is_object())
			for(json::Iterator it(ci->state); it; ++it){
				const ss_ by = jstr(*it, "by");
				if(jstr(p, "to") == "player" && !by.empty() && by != pe.name)
					continue;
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
		auto bi = m_bodies.find(peer);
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
				network::access(m_server, [&](network::Interface *inetwork){
					inetwork->send(p.first, "kit:clock", clk);
				});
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
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(p.first, "kit:pparams", m.stringify());
			});
		}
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
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(pp.first, "kit:music", m.stringify());
			});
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
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:body", "{\"put\":"+itos(n)+",\"ack\":"+
					itos(b.ack)+(std::isnan(look) ? ss_() :
					",\"look\":"+json::Value(look).stringify())+
					",\"s\":"+b.state_json+"}");
		});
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
		const int flags = (b.dig != 0 ? 1 : 0) | (b.seat ? 2 : 0) |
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
			if(!e.has_pos || e.kind == "player")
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

	// Whether an entity takes a use now: its type's use_when state (a flag
	// while it can be taken); none declared: always
	bool Module::usable_now(const Entity &t)
	{
		for(const Instance &in : t.comps){
			const json::Value &uw = m_types[in.type].decl.get("use_when");
			if(uw.is_string() && in.disabled.empty())
				return in.state.get(uw.as_string()).is_true();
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
				if(kind == "use" && (!t || !usable_now(*t) ||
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
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(p.first, "kit:track", out);
			});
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
				if(si == m_entities.end() || !has_seat(si->second))
					unseat(bp.first, b);
			}
			// An edit changed the movement or its parameters: put again where
			// it is, so the client steps on with the same
			ss_ type;
			json::Value params;
			const uint64_t ride = b.ride;
			body_movement(b, type, params, pi->second.scene, pi->second.player);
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
				network::access(m_server, [&](network::Interface *inetwork){
					inetwork->send(bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
							",\"s\":"+b.state_json+"}");
				});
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
				network::access(m_server, [&](network::Interface *inetwork){
					inetwork->send(bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
							",\"s\":"+b.state_json+"}");
				});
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
						network::access(m_server, [&](network::Interface *inetwork){
							inetwork->send(bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
									",\"s\":"+b.state_json+"}");
						});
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
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(bp.first, "kit:body", "{\"ack\":"+itos(b.ack)+
						settle_json(b)+",\"s\":"+b.state_json+"}");
			});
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
			return;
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

	// Out of the seat: beside it (its right, its left, behind, on it),
	// standing; put: the client told
	void Module::unseat(size_t peer, Body &b, bool put)
	{
		const uint64_t id = b.seat, ride = b.ride;
		b.seat = 0;
		b.ride = 0;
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
		// [KIT_NESTING] where it is in the world
		double w[3], d2 = 0;
		world_of(e, w);
		for(int k = 0; k < 3; k++)
			d2 += (w[k] - pi->second.pos[k]) * (w[k] - pi->second.pos[k]);
		if(d2 > m_host.use_range * m_host.use_range)
			return refuse("out of range");
		// [KIT_USE_ACCESS] The region's use rule for the player first (its
		// allow hook may run and change the tree: the entity again), then
		// each part's own use; a refusal told
		ss_ why;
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
			// [KIT] stage 4h: a seat taken
			if(!seated && m_host.controls && m_types[in.type].decl.get("seat").
					is_true() && vehicle_of(e2) && m_bodies[peer].put &&
					m_bodies[peer].seat != id){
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
		static const char *const PATTERNS[] = {"none", "bricks", "tiles",
			"planks", "cobbles", "stripes"};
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
		if(!ok || size > 2 || pattern > 5)
			return false;
		if(t){
			*t = json::object();
			t->set("v", (int64_t)1);
			t->set("size", (int64_t)16 << size);
			t->set("pattern", ss_(PATTERNS[pattern]));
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
		static const sv_<ss_> PATTERNS = {"none", "bricks", "tiles", "planks",
			"cobbles", "stripes"};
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
	// client played it already). why: the trigger, for the log
	void Module::play_sound(const ss_ &name, const ss_ *scene, const double *at,
			const ss_ &why, size_t except, uint64_t from)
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
						!(at && fog_hides(o.first, from))){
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
				network::access(m_server, [&](network::Interface *inetwork){
					inetwork->send(ap, "kit:effect_arc", a.stringify());
				});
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
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(peer, "kit:hit_landed", hl.stringify());
			});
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
			if(d2 > m_host.use_range * m_host.use_range)
				id = 0;
		}
		ss_ why;
		if(!cooled(peer, *sheet, why))
			return refuse(why);
		log_i(MODULE, "%s uses %s on entity %s", cs(p.name), cs(item),
				cs(itos(id)));
		item_hooks(peer, item, "use", json::Value((int64_t)id));
	}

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
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:reloading", rj.stringify());
		});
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
				network::access(m_server, [&](network::Interface *inetwork){
					inetwork->send(peer, "kit:warning", why);
				});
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
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:digging", j.stringify());
		});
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
			const uint64_t sc = chain[c];
			for(auto &p : m_entities){
				if(p.second.parent != sc || p.second.has_pos)
					continue;
				for(const Instance &i : p.second.comps)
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
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:chest", j.stringify());
		});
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
			const ss_ kind = jstr(t.decl.get("ui"), "kind");
			list = kind == "list";
			button = (kind == "button" || kind == "menu" || list) &&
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
			if(pe.ui_held.size() >= 16)
				return refuse("too many held");
			pe.ui_held.insert(id);
		}
		log_i(MODULE, "UI button %s %s by %s%s", cs(itos(id)),
				down ? "pressed" : "released", cs(pe.name),
				row ? cs(", row "+itos(row)) : "");
		// [KIT_PLAYTEST_REC] a press, a pause menu action's as "menu"
		if(Rec *rc = down ? rec_of(peer) : nullptr){
			const ss_ kind = jstr(m_types[it->second.comps[comp].type].decl.get(
					"ui"), "kind");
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

	// "held" every HELD_EVERY_US of game time while held (in play)
	void Module::actions_held()
	{
		const int64_t now = now_us();
		for(auto &pp : m_peers){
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

	void Module::on_left(const network::OldClient &old)
	{
		view_tick(old.info.id);
		rec_end(old.info.id); // [KIT_PLAYTEST_REC]
		if(old.info.id == m_cam.peer){
			log_i(MODULE, "The server's camera (peer %zu) left", m_cam.peer);
			m_cam.peer = 0;
			m_cam.ready = false;
			play_wait_end("the server's camera left");
			m_cam.play.clear();
			m_cam.play_agent = 0;
		}
		m_local_peers.erase(old.info.id);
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
			}
			leave_round(old.info.id, true);
		}
		m_peer_session.erase(old.info.id);
		m_tools_back.erase(old.info.id);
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
		// nobody is one)
		if(renamed)
			p.guest = m_server->has_module("accounts") &&
					account_of(peer).empty();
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
			p.pparams_sent = "-"; // [KIT_PLAYER_PARAMS]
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
		}
		m_players.erase(it);
		m_aside.del_key(name);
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

}
// vim: set noet ts=4 sw=4:
