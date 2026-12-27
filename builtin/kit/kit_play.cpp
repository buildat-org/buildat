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

	// A prefab's models' names up to the voxels_version
	static ss_ free_models_of(const ss_ &of)
	{
		uint32_t h = 2166136261u;
		for(char c : of)
			h = (h ^ (unsigned char)c) * 16777619u;
		char hex[16];
		snprintf(hex, sizeof hex, "%08x", h);
		return "kitfree_"+ss_(hex)+"_";
	}

	// [KIT_CHECKPOINT_WHOLE] A prefab's row put back, its versions going back
	// too: its models and their objects go, for sync_free_objects() to make
	// (a model is made once by its name)
	void Module::drop_free_models(const ss_ &of)
	{
		const ss_ pre = free_models_of(of);
		auto is = [&](const ss_ &m){
			return m.compare(0, pre.size(), pre) == 0;
		};
		for(auto it = m_free_objects.begin(); it != m_free_objects.end();)
			if(is(it->second.model))
				it = m_free_objects.erase(it);
			else
				++it;
		voxel_objects::access(m_server, [&](voxel_objects::Interface *iv){
			for(auto &sm : m_free_models)
				for(auto it = sm.second.begin(); it != sm.second.end();){
					if(!is(*it)){
						++it;
						continue;
					}
					// (its objects with it)
					if(iv->get_instance(sm.first))
						iv->get_instance(sm.first)->remove_model(*it);
					it = sm.second.erase(it);
				}
		});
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
			const ss_ shared = free_models_of(of)+itos(voxels_version(*pf));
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
			scene_moved();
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
		scene_moved();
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
			scene_moved();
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
			scene_moved();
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
			scene_moved();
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
		scene_moved();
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
		const bool piece = under_piece(e);
		for(const Instance &in : e.comps){
			const json::Value &d = m_types[in.type].decl;
			// [KIT_PIECES] its name is its spot's (a kind's: its pieces')
			if(in.type == "kit/spot" || in.type == "kit/piece")
				show.set("name", e.name);
			if(show.get("look").is_undefined() && !d.get("look").is_undefined()){
				json::Value l = look_of(in, d.get("look"));
				// [KIT_OWN_LOOK] hidden in play
				if(in.params.get("own_look").is_false())
					l.set("hidden", true);
				// [KIT_PIECES] a kind of piece: only its copies in play
				if(piece){
					l.set("hidden", true);
					l.set("kind", true);
					l.set("solid", false);
				}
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
			// ([KIT_BOARD_START] none while its `when`'s parameter is false)
			if(show.get("ui").is_undefined() && ui_of(in).is_object() &&
					!in.params.get(jstr(ui_of(in), "when").c_str()).is_false()){
				json::Value u = look_of(in, ui_of(in));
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
			// [KIT_TABLE_IN_WORLD] a chair ("used": by another type on it as
			// well, clicked with no body too); a table that is its chairs' only
			if(ty.decl.get("seat").is_true() && !vehicle_of(e)){
				bool used = false;
				for(const Instance &o : e.comps)
					used = used || (use_kind(e, o) &&
							!m_types[o.type].decl.get("seat").is_true());
				show.set("chair", used ? json::Value("used") : json::Value(true));
			}
			if(by_chairs(in))
				show.set("chairs", true);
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

	// [KIT_PIECES] Whether it is a kind of piece or under one: what is drawn is
	// the board's copies of it, in play never itself, and nothing meets it
	bool Module::under_piece(const Entity &e)
	{
		const Entity *at = &e;
		for(int i = 0; i < 16; i++){
			for(const Instance &in : at->comps)
				if(in.type == "kit/piece")
					return true;
			auto it = m_entities.find(at->parent);
			if(!at->parent || it == m_entities.end())
				return false;
			at = &it->second;
		}
		return false;
	}

	// [KIT_PIECES] Its kit/board, and the first of the game's own types on it
	// that says what may be done (spots_for, may_move), disabled too (then no
	// move may be made); null: none
	Instance* Module::board_of(Entity &e)
	{
		for(Instance &in : e.comps)
			if(in.type == BOARD_TYPE && in.disabled.empty())
				return &in;
		return nullptr;
	}
	Instance* Module::rules_of(Entity &e)
	{
		for(Instance &in : e.comps){
			const std::set<ss_> &h = m_types[in.type].handlers;
			if(h.count("spots_for") || h.count("may_move"))
				return &in;
		}
		return nullptr;
	}

	// [KIT_PIECES] What a board may lie on, c.board's tops: the upright boxes (turned
	// by whole quarters) that are its entity's look, its parent's and its children's,
	// {x0, z0, x1, z1, the top's height, own} in its frame. As the client's,
	// module.lua's M.board_tops
	void Module::board_tops(const Entity &e, ss_ &o)
	{
		using magic::Quaternion;
		using magic::Vector3;
		o += ",tops={";
		auto add = [&](const Entity &k, const Vector3 &at, Quaternion q, bool own){
			for(const Instance &in : k.comps){
				const json::Value &d = m_types[in.type].decl.get("look");
				if(d.is_undefined())
					continue;
				const json::Value l = look_of(in, d);
				auto v3 = [&](const char *key, float def){
					const json::Value &v = l.get(key);
					float r[3];
					for(unsigned i = 0; i < 3; i++)
						r[i] = v.is_array() && v.at(i).is_number() ? v.at(i).as_number() : def;
					return Vector3(r[0], r[1], r[2]);
				};
				const ss_ shape = jstr(l, "shape");
				if(!l.get("size").is_array() || (shape != "" && shape != "box"))
					return;
				const Vector3 r = v3("rotation", 0), size = v3("size", 1);
				q = q * Quaternion(r.x_, r.y_, r.z_);
				const Vector3 mid = at + q * v3("offset", 0);
				Vector3 half;
				for(int j = 0; j < 3; j++){
					const Vector3 u = (q * Vector3(j == 0, j == 1, j == 2)).Abs();
					for(float x : {u.x_, u.y_, u.z_})
						if(x >= 0.01f && x <= 0.99f)
							return;
					half += u * size.Data()[j] / 2;
				}
				o += "{";
				for(float x : {mid.x_ - half.x_, mid.z_ - half.z_, mid.x_ + half.x_,
						mid.z_ + half.z_, mid.y_ + half.y_}){
					lua_lit(json::Value((double)x), o);
					o += ",";
				}
				o += own ? "own=true}," : "},";
				return;
			}
		};
		auto turn = [](const Entity &k){ return Quaternion(k.pitch, k.yaw, k.roll); };
		auto place = [](const Entity &k){ return Vector3(k.pos[0], k.pos[1], k.pos[2]); };
		add(e, Vector3::ZERO, Quaternion::IDENTITY, true);
		auto up = m_entities.find(e.parent);
		if(up != m_entities.end() && up->second.has_pos){
			const Quaternion q = turn(e).Inverse();
			add(up->second, q * -place(e), q, false);
		}
		for(auto &p : m_entities){
			if(p.second.parent != e.id || !p.second.has_pos)
				continue;
			bool kind = false;
			for(const Instance &in : p.second.comps)
				kind = kind || in.type == "kit/piece" || in.type == "kit/spot";
			if(!kind)
				add(p.second, place(p.second), turn(p.second), false);
		}
		o += "}";
	}

	// [KIT_PIECES] A run's c.board (client_lua/board.lua's L.open): the board's
	// parameters and state, its children that are kinds, spots and chairs, its
	// kit/table's seated ones; and for kit/board's own run the game's rules
	void Module::board_lit(const Entity &e, const Instance &in, ss_ &o)
	{
		Entity &be = m_entities[e.id];
		const Instance *b = board_of(be);
		if(!b)
			return;
		o += ",board={params=";
		lua_lit(b->params, o);
		o += ",state={";
		for(const char *k : {"pieces", "faces", "stock", "marks", "labels", "hidden",
				"own_laid", "laid"}){
			o += ss_(k)+"=";
			lua_lit(b->state.get(k), o);
			o += ",";
		}
		o += "}";
		if(b->params.get("each_seat").is_true())
			board_tops(e, o);
		o += ",kids={";
		std::set<uint64_t> chairs;
		for(const Instance &ti : e.comps){
			const json::Value &l = ti.state.get("seats");
			for(unsigned i = 0; ti.type == "kit/table" && i < l.size(); i++)
				if(l.at(i).get("entity").is_number())
					chairs.insert(l.at(i).get("entity").as_number());
		}
		for(auto &p : m_entities){
			const Entity &k = p.second;
			if(k.parent != e.id || !k.has_pos)
				continue;
			const Instance *own = nullptr;
			for(const Instance &ki : k.comps)
				if(!own && (ki.type == "kit/piece" || ki.type == "kit/spot"))
					own = &ki;
			if(!own && !chairs.count(k.id))
				continue;
			o += "{id="+itos(k.id)+",name=";
			lua_lit(json::Value(k.name), o);
			o += ",pos=";
			lua_lit(point(k.pos), o);
			if(own){
				o += own->type == "kit/piece" ? ",piece=" : ",spot=";
				lua_lit(own->params, o);
			}
			o += "},";
		}
		o += "}";
		for(const Instance &ti : e.comps){
			if(ti.type != "kit/table")
				continue;
			o += ",phase=";
			lua_lit(ti.state.get("phase"), o);
			o += ",seats={";
			const json::Value &l = ti.state.get("seats");
			for(unsigned i = 0; i < l.size(); i++)
				if(l.at(i).get("seat").is_number() && l.at(i).get("seat").as_number() > 0){
					lua_lit(l.at(i), o);
					o += ",";
				}
			o += "}";
			break;
		}
		o += "}";
		const Instance *r = in.type == BOARD_TYPE ? rules_of(be) : nullptr;
		if(!r)
			return;
		o += ",rules={type=";
		lua_lit(json::Value(r->type), o);
		o += r->disabled.empty() ? "" : ",off=true";
		o += ",stuck="+ss_(m_types[r->type].inputs.count("stuck") ? "true" : "false");
		o += ",params=";
		lua_lit(r->params, o);
		o += ",state=";
		lua_lit(r->state, o);
		o += "}";
	}

	// [KIT_PIECES] An instance's state as an agent is told it: what is secret
	// said to be so
	json::Value Module::told_state(const Instance &in)
	{
		const std::set<ss_> &secret = m_types[in.type].secret;
		if(secret.empty())
			return in.state;
		json::Value st = json::object();
		for(json::Iterator it(in.state); it; ++it)
			st.set(it.key(), secret.count(it.key()) ? json::Value("(secret)") : *it);
		return st;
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
		network::send(m_server, peer, "kit:mine", m.stringify());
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
		network::send(m_server, peer, "kit:mine", m.stringify());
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

	// Its type's `ui`, or [KIT_TABLE_READY] that one's `instead` while the
	// parameter its `when` names is true
	const json::Value& Module::ui_of(const Instance &in)
	{
		const json::Value &d = m_types[in.type].decl.get("ui");
		const json::Value &o = d.get("instead");
		return o.is_object() && in.params.get(jstr(o, "when").c_str()).is_true() ?
				o : d;
	}

	ss_ Module::ui_kind(const Instance &in)
	{
		const json::Value &d = ui_of(in);
		const ss_ kind = jstr(d, "kind");
		return kind == "panel" && jstr(look_of(in, d), "screen") == "cover" ?
				"cover" : kind;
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
		// [KIT_PIECES] What a player's report set off goes before all else, in
		// its own order: the report and it are one step (a move and the turn's
		// end: a second report or the turn's limit in the same tick would else
		// come between). So these are always the queue's first ones
		auto at = m_queue.end();
		if(m_of_report)
			at = std::find_if_not(m_queue.begin(), m_queue.end(),
					[](const Run &q){ return q.of_report; });
		m_queue.insert(at, r)->of_report = m_of_report;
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
			const ss_ &by, int hops, uint64_t from, const ss_ &output,
			bool not_kit)
	{
		auto it = m_entities.find(to);
		if(it == m_entities.end())
			return;
		bool flowed = false;
		for(size_t i = 0; i < it->second.comps.size(); i++){
			const Instance &in = it->second.comps[i];
			const Type &t = m_types[in.type];
			// ([KIT_PIECES] kit/table's reach kit/board as a game's own type;
			// a board's own acts do not come back to it)
			if(!t.inputs.count(input) || (not_kit &&
					in.type.compare(0, 4, "kit/") == 0 &&
					!(in.type == BOARD_TYPE && output == "send" &&
					BOARD_HEARS.count(input))))
				continue;
			const ss_ &type = t.in_types.at(input);
			if(!signal_ok(type, value)){
				log_w(MODULE, "Entity %s's %s: its input %s takes a %s, not %s",
						cs(itos(to)), cs(in.type), cs(input), cs(type),
						cs(value.stringify().substr(0, 64)));
				add_log(to, "input "+input+" takes a "+type+", not "+
						value.stringify().substr(0, 64)+
						(value.is_object() ? " (a table: declare it \"any\")" : ""));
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
		network::send(m_server, peer, "kit:log", j.stringify());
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
		// (env_on() takes position-less entities only)
		for(uint64_t c : scene_loose(parent)){
			auto it = m_entities.find(c);
			const Instance *in = it == m_entities.end() ? nullptr :
					env_on(it->second);
			if(in){
				if(id)
					*id = c;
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
		network::send(m_server, peer, "kit:environment", s);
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
	#include "kit/kit_play_grants.h"

	#include "kit/kit_play_bots.h"

	#include "kit/kit_play_acts.h"

	#include "kit/kit_play_ranged.h"

}
// vim: set noet ts=4 sw=4:
