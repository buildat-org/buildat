// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's runtime: kit/symmetry's copies of its sources, and an edit's
// voxels, samples and decorations written into each slice
// ([KIT_SYMMETRY]); single types ([KIT_SINGLE]).
// Included by kit.cpp inside namespace kit ([FILE_SPLITS_1203]: moved
// out as it was).

	// ---- [KIT_SYMMETRY] kit/symmetry (api.h): its sources' copies are
	// entities commit() keeps as their sources are, each under its source's
	// parent's copy (or the kit/symmetry), {"by", "member" (source * 8 +
	// slice), "source", "slice"} its built

	const Instance *Module::symmetry_in(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(in.type == SYMMETRY_TYPE)
				return &in;
		return nullptr;
	}

	// The kit/symmetry a copy is of (0: it is none)
	uint64_t Module::copy_by(const Entity &e)
	{
		if(!e.built.is_object() || !e.built.get("slice").is_number())
			return 0;
		const uint64_t by = (uint64_t)json::jint(e.built, "by", 0);
		auto it = m_entities.find(by);
		return it != m_entities.end() && symmetry_in(it->second) ? by : 0;
	}

	// The kit/symmetry, on, an entity is a source of (0: none; a copy is
	// none's)
	uint64_t Module::sym_source(uint64_t id)
	{
		auto it = m_entities.find(id);
		if(it == m_entities.end() || copy_by(it->second))
			return 0;
		for(int i = 0; i <= MAX_NEST + 2; i++){
			it = m_entities.find(it->second.parent);
			if(it == m_entities.end() || it->first == 1)
				return 0;
			if(const Instance *in = symmetry_in(it->second))
				return in->params.get("enabled").is_true() ? it->first : 0;
		}
		return 0;
	}

	// Its slices on its scene's World
	bool Module::sym_config(const Entity &s, symmetry::Config &c, ss_ &why)
	{
		const Instance *in = symmetry_in(s);
		ss_ scene;
		scene_of(s, &scene);
		const World *w = world_named(scene);
		if(!in || !w){
			why = "kit/symmetry: its scene has no World";
			return false;
		}
		const json::Value &p = in->params;
		return symmetry::make(jstr(p, "slices"), jstr(p, "angle"),
				jstr(p, "mode"), jstr(p, "slice"), w->wp.finite(), w->wp.x0(),
				w->wp.z0(), w->wp.width, w->wp.depth, c, why);
	}

	// A source's image by m: its place and turn in the world, its
	// instances' parameters (their space, api.h). simplified: a mirror's
	// image is turned from the source flipped along its x (z for a type
	// with a mirror of its own, kit/door's), its look not flipped; the
	// first box or cells parameter alone places it
	void Module::sym_image(const Entity &e, const symmetry::Map &m, double w[3],
			Turn &q, sv_<json::Value> &params)
	{
		AtRest rest(m_at_rest);
		Turn sq;
		world_of(e, w, &sq);
		const int det = m.det();
		int fx = 1, fz = 1;
		const Instance *box_in = nullptr, *cells_in = nullptr;
		ss_ box_p, cells_p;
		bool own_mirror = false;
		for(const Instance &in : e.comps)
			for(auto &s : m_types[in.type].space){
				own_mirror = own_mirror || s.second == "mirror";
				if(s.second == "box" && !box_in){
					box_in = &in;
					box_p = s.first;
				}
				if(s.second == "cells" && !cells_in){
					cells_in = &in;
					cells_p = s.first;
				}
			}
		if(det < 0)
			(own_mirror ? fz : fx) = -1;
		const pv::Vector3DInt32 cell((int32_t)std::floor(w[0]),
				(int32_t)std::floor(w[1]), (int32_t)std::floor(w[2]));
		// A level box is on its corner cell (box_frame())
		if(box_in && sq.none()){
			w[0] = cell.getX();
			w[2] = cell.getZ();
		}
		m.apply(w[0], w[2]);
		// The turn seen in the mirror, then the turn m with the flip is
		const Turn c(sq.w, det * (m.a * sq.x + m.b * sq.z), det * sq.y,
				det * (m.c * sq.x + m.d * sq.z));
		q = c * Turn::of(std::atan2((double)m.b * fz, (double)m.d * fz) * 180 /
				3.14159265358979323846);
		// Flipped, a box from its corner reaches the other way
		if(det < 0 && box_in){
			int n[3];
			extent(box_in->params.get(box_p), n);
			double s[3] = {fx < 0 ? -(n[0] - 1.0) : 0, 0, fz < 0 ?
					-(n[2] - 1.0) : 0};
			q.apply(s);
			for(int k = 0; k < 3; k++)
				w[k] += s[k];
		}
		// A box of the world's cells: its image's lowest corner
		int cn[3] = {1, 1, 1}, lo[2] = {0, 0};
		if(cells_in){
			extent(cells_in->params.get(cells_p), cn);
			for(int k = 0; k < 4; k++){
				int x = cell.getX() + (k & 1 ? cn[0] - 1 : 0),
						z = cell.getZ() + (k & 2 ? cn[2] - 1 : 0);
				m.apply(x, z);
				lo[0] = k ? std::min(lo[0], x) : x;
				lo[1] = k ? std::min(lo[1], z) : z;
			}
			w[0] = lo[0];
			w[2] = lo[1];
		}
		for(int k = 0; k < 3; k++)
			w[k] += 0.0;
		params.clear();
		for(const Instance &in : e.comps){
			json::Value p = in.params.deepcopy();
			const Type &t = m_types[in.type];
			auto vec = [&](const ss_ &k, double v[3]){
				const json::Value &x = p.get(k);
				if(!pos_ok(x))
					return false;
				for(unsigned i = 0; i < 3; i++)
					v[i] = x.at(i).as_number();
				return true;
			};
			auto put = [&](const ss_ &k, const double v[3]){
				json::Value a = json::array();
				for(int i = 0; i < 3; i++)
					a.append(v[i] + 0.0);
				p.set(k, a);
			};
			for(auto &s : t.space){
				double v[3];
				if(s.second == "mirror"){
					if(det < 0)
						p.set(s.first, !p.get(s.first).is_true());
					continue;
				}
				if(!vec(s.first, v))
					continue;
				if(s.second == "world"){
					m.apply(v[0], v[2]);
				} else if(s.second == "offset" && det < 0){
					v[0] *= fx;
					v[2] *= fz;
				} else if(s.second == "rotation" && det < 0){
					const Turn r = Turn::of(v[1], v[0], v[2]);
					Turn(r.w, -fx * r.x, -r.y, -fz * r.z).angles(v[1], v[0], v[2]);
				} else if(s.second == "cells" && m.swaps()){
					std::swap(v[0], v[2]);
				} else {
					continue;
				}
				put(s.first, v);
			}
			// A pattern of the box's cells, each where its cell's image is
			if(&in == cells_in){
				const json::Value &decl = t.decl.get("params");
				for(json::Iterator it(decl); decl.is_object() && it; ++it){
					Pattern pt;
					ss_ why;
					if(jstr(*it, "type") != "voxels" || !p.get(it.key()).is_string() ||
							!parse_pattern(p.get(it.key()).as_string(), pt, why) ||
							pt.n[0] != cn[0] || pt.n[1] != cn[1] || pt.n[2] != cn[2])
						continue;
					int nn[3] = {cn[0], cn[1], cn[2]};
					if(m.swaps())
						std::swap(nn[0], nn[2]);
					sv_<ss_> cells(pt.cells.size());
					size_t i = 0;
					for(int y = 0; y < cn[1]; y++)
						for(int z = 0; z < cn[2]; z++)
							for(int x = 0; x < cn[0]; x++, i++){
								int gx = cell.getX() + x, gz = cell.getZ() + z;
								m.apply(gx, gz);
								cells[(size_t)(gx - lo[0]) + nn[0] * ((size_t)(gz - lo[1]) +
										(size_t)nn[2] * y)] = pt.names[pt.cells[i]];
							}
					p.set(it.key(), encode_pattern(nn, cells));
				}
			}
			params.push_back(p);
		}
	}

	// Each on kit/symmetry's copies made as its sources are now (and those
	// of one gone or off gone), the rows they were in `before`
	void Module::symmetries(sv_<std::pair<uint64_t, json::Value>> *before)
	{
		std::map<uint64_t, sv_<uint64_t>> kids;
		sv_<uint64_t> syms;
		std::map<std::pair<uint64_t, int64_t>, uint64_t> have;
		sv_<uint64_t> stray;
		for(auto &p : m_entities){
			if(p.first != 1)
				kids[p.second.parent].push_back(p.first);
			if(symmetry_in(p.second))
				syms.push_back(p.first);
			const json::Value &bt = p.second.built;
			if(!bt.is_object() || !bt.get("slice").is_number())
				continue;
			const auto key = std::make_pair((uint64_t)json::jint(bt, "by", 0),
					json::jint(bt, "member", 0));
			if(!copy_by(p.second) || have.count(key))
				stray.push_back(p.first);
			else
				have[key] = p.first;
		}
		sv_<std::pair<uint64_t, json::Value>> out;
		std::set<std::pair<uint64_t, int64_t>> wanted;
		for(uint64_t sid : syms){
			const Entity &s = m_entities[sid];
			symmetry::Config c;
			ss_ why;
			if(!symmetry_in(s)->params.get("enabled").is_true())
				continue;
			if(!sym_config(s, c, why)){
				log_w(MODULE, "Entity %s's kit/symmetry copies nothing: %s",
						cs(itos(sid)), cs(why));
				continue;
			}
			// Its sources, those under others after them
			sv_<uint64_t> src = kids[sid];
			for(size_t i = 0; i < src.size(); i++){
				if(copy_by(src[i])){
					src.erase(src.begin() + i--);
					continue;
				}
				for(uint64_t k : kids[src[i]])
					src.push_back(k);
			}
			struct Img {
				uint64_t src = 0;
				size_t i = 0;
				double w[3] = {0, 0, 0};
				Turn q;
				sv_<json::Value> params;
			};
			// Each source's copy in each slice (itself where its image is it)
			std::map<std::pair<uint64_t, size_t>, uint64_t> copy;
			std::map<uint64_t, std::pair<std::array<double, 3>, Turn>> pose;
			sv_<Img> imgs;
			for(size_t i = 1; i < c.maps.size(); i++)
				for(uint64_t x : src){
					const Entity &e = m_entities[x];
					Img im;
					im.src = x;
					im.i = i;
					sym_image(e, c.maps[i], im.w, im.q, im.params);
					if(e.has_pos){
						AtRest rest(m_at_rest);
						double sw[3];
						Turn sq;
						world_of(e, sw, &sq);
						bool same = std::fabs(std::fabs(sq.w * im.q.w + sq.x * im.q.x +
								sq.y * im.q.y + sq.z * im.q.z) - 1) < 1e-9;
						for(int k = 0; k < 3; k++)
							same = same && std::fabs(sw[k] - im.w[k]) < 1e-6;
						for(size_t k = 0; k < e.comps.size() && same; k++)
							same = e.comps[k].params.stringify() ==
									im.params[k].stringify();
						if(same){
							copy[std::make_pair(x, i)] = x;
							continue;
						}
					}
					const int64_t member = (int64_t)x * 8 + (int64_t)i;
					wanted.insert(std::make_pair(sid, member));
					auto h = have.find(std::make_pair(sid, member));
					const uint64_t id = h != have.end() ? h->second : m_next_id++;
					copy[std::make_pair(x, i)] = id;
					pose[id] = std::make_pair(std::array<double, 3>{{im.w[0],
							im.w[1], im.w[2]}}, im.q);
					imgs.push_back(im);
				}
			for(const Img &im : imgs){
				const Entity &e = m_entities[im.src];
				const uint64_t id = copy[std::make_pair(im.src, im.i)];
				json::Value row = entity_json(e).deepcopy();
				row.set("id", (int64_t)id);
				row.del_key("prefab");
				auto pc = copy.find(std::make_pair(e.parent, im.i));
				const uint64_t parent = pc != copy.end() ? pc->second : e.parent;
				row.set("parent", (int64_t)parent);
				row.set("name", e.name+" (copy "+itos(im.i)+")");
				json::Value bt = json::object();
				bt.set("by", (int64_t)sid);
				bt.set("member", (int64_t)im.src * 8 + (int64_t)im.i);
				bt.set("source", (int64_t)im.src);
				bt.set("slice", (int64_t)im.i);
				row.set("built", bt);
				if(e.has_pos){
					double o[3], l[3];
					Turn pq;
					auto pp = pose.find(parent);
					if(pp != pose.end()){
						for(int k = 0; k < 3; k++)
							o[k] = pp->second.first[k];
						pq = pp->second.second;
					} else {
						AtRest rest(m_at_rest);
						frame_of(parent, o, pq);
					}
					for(int k = 0; k < 3; k++)
						l[k] = im.w[k] - o[k];
					pq.inverse().apply(l);
					json::Value pos = json::array();
					for(int k = 0; k < 3; k++)
						pos.append(grid(l[k]) + 0.0);
					row.set("pos", pos);
					row.del_key("pitch");
					row.del_key("roll");
					row_turn(row, pq.inverse() * im.q);
				}
				auto ex = m_entities.find(id);
				json::Value cs_ = json::array();
				for(size_t k = 0; k < e.comps.size(); k++){
					const Instance &in = e.comps[k];
					json::Value cj = row.get("components").at((unsigned)k).deepcopy();
					json::Value p = im.params[k];
					// Its entities and links: the same slice's copies of
					// sources, the others the same
					const json::Value &decl = m_types[in.type].decl.get("params");
					for(json::Iterator it(decl); decl.is_object() && it; ++it){
						if(jstr(*it, "type") != "entity" || !p.get(it.key()).is_number())
							continue;
						auto to = copy.find(std::make_pair((uint64_t)
								p.get(it.key()).as_number(), im.i));
						if(to != copy.end())
							p.set(it.key(), (int64_t)to->second);
					}
					json::Value ls = json::array();
					const json::Value &was = cj.get("links");
					for(unsigned m = 0; m < was.size(); m++){
						json::Value l = was.at(m).deepcopy();
						auto to = copy.find(std::make_pair((uint64_t)json::jint(l,
								"to", 0), im.i));
						if(to != copy.end())
							l.set("to", (int64_t)to->second);
						ls.append(l);
					}
					cj.set("links", ls);
					// What a builder set on this copy stays its own
					cj.del_key("overrides");
					if(ex != m_entities.end())
						for(const Instance &xin : ex->second.comps){
							if(xin.type != in.type || xin.overrides.empty())
								continue;
							json::Value ov = json::array();
							for(const ss_ &o : xin.overrides){
								p.set(o, xin.params.get(o));
								ov.append(o);
							}
							cj.set("overrides", ov);
						}
					cj.set("params", p);
					cs_.append(cj);
				}
				row.set("components", cs_);
				// (compared as entity_json writes it: the row's keys are in
				// another order, which made every edit make every copy again)
				Entity ne;
				ss_ nwhy;
				if(ex == m_entities.end() || !entity_from_json(row, ne, nwhy) ||
						entity_json(ex->second).stringify() !=
						entity_json(ne).stringify()){
					out.push_back(std::make_pair(id, row));
					double a, b, cr;
					im.q.angles(a, b, cr);
					log_v(MODULE, "kit/symmetry %s: copy %s of %s, slice %zu: at "
							"%.4f,%.4f,%.4f turned %.4f,%.4f,%.4f: %s", cs(itos(sid)),
							cs(itos(id)), cs(itos(im.src)), im.i, im.w[0], im.w[1],
							im.w[2], a, b, cr, cs(cs_.stringify()));
				}
			}
		}
		for(auto &h : have)
			if(!wanted.count(h.first))
				out.push_back(std::make_pair(h.second, json::null()));
		for(uint64_t id : stray)
			out.push_back(std::make_pair(id, json::null()));
		if(out.empty())
			return;
		for(auto &o : out)
			if(!o.second.is_null())
				m_pending_ids.insert(o.first);
		size_t made = 0, gone = 0;
		std::set<uint64_t> had;
		if(before)
			for(auto &b : *before)
				had.insert(b.first);
		for(auto &o : ordered(out)){
			auto it = m_entities.find(o.first);
			if(before && had.insert(o.first).second)
				before->push_back(std::make_pair(o.first, it == m_entities.end() ?
						json::null() : entity_json(it->second)));
			// One under a copy gone is gone with it
			if(o.second.is_null() && it == m_entities.end())
				continue;
			apply(o.first, o.second);
			(o.second.is_null() ? gone : made)++;
		}
		log_i(MODULE, "kit/symmetry: %zu copies made or changed, %zu gone",
				made, gone);
	}

	// Whether an edit may be: a copy changes only by what a builder sets
	// on it (an override; its source's edits make the rest) and goes only
	// with its kit/symmetry, nothing goes under a copy or links to one
	// newly, a source of an on kit/symmetry stays in its authored slice
	// (kit/wave none); a kit/symmetry stands at its World's middle (put
	// there), level, under its scene, one a scene
	bool Module::sym_check(sv_<std::pair<uint64_t, json::Value>> &change, ss_ &why)
	{
		std::set<uint64_t> gone;
		std::map<uint64_t, json::Value> rows;
		for(auto &c : change)
			if(c.second.is_null())
				gone.insert(c.first);
		auto bare = [](const json::Value &r0){
			json::Value r = r0.deepcopy();
			r.del_key("built");
			json::Value cs_ = json::array();
			const json::Value &was = r.get("components");
			for(unsigned k = 0; k < was.size(); k++){
				json::Value cj = was.at(k).deepcopy();
				cj.del_key("params");
				cj.del_key("overrides");
				cj.del_key("version");
				cs_.append(cj);
			}
			r.set("components", cs_);
			return r.stringify();
		};
		auto has_sym = [&](const json::Value &row, bool *on){
			const json::Value &cs_ = row.get("components");
			for(unsigned k = 0; k < cs_.size(); k++)
				if(full_type(jstr(cs_.at(k), "type")) == SYMMETRY_TYPE){
					if(on)
						*on = cs_.at(k).get("params").get("enabled").is_true();
					return true;
				}
			return false;
		};
		for(auto &c : change){
			auto ei = m_entities.find(c.first);
			const uint64_t by = ei == m_entities.end() ? 0 : copy_by(ei->second);
			if(by){
				if(c.second.is_null() ? !gone.count(by) :
						bare(c.second) != bare(entity_json(ei->second))){
					why = "entity "+itos(c.first)+" is kit/symmetry "+itos(by)+
							"'s copy of entity "+itos((uint64_t)json::jint(
							ei->second.built, "source", 0))+": edit its source "
							"(only parameters set on a copy are its own)";
					return false;
				}
				if(!c.second.is_null())
					rows[c.first] = c.second;
				continue;
			}
			if(c.second.is_null())
				continue;
			json::Value &row = c.second;
			// A copy's duplicate is no copy
			if(row.get("built").is_object() && row.get("built").get("slice").
					is_number())
				row.del_key("built");
			const uint64_t parent = (uint64_t)json::jint(row, "parent", 1);
			if(copy_by(parent)){
				why = "entity "+itos(parent)+" is a kit/symmetry copy: nothing "
						"goes under it (put it under the source)";
				return false;
			}
			const json::Value &cs_ = row.get("components");
			for(unsigned k = 0; k < cs_.size(); k++){
				const json::Value &ls = cs_.at(k).get("links");
				for(unsigned m = 0; m < ls.size(); m++){
					const uint64_t to = (uint64_t)json::jint(ls.at(m), "to", 0);
					if(!copy_by(to))
						continue;
					bool had = false;
					if(ei != m_entities.end())
						for(const Instance &in : ei->second.comps)
							for(const Link &l : in.links)
								had = had || l.to == to;
					if(!had){
						why = "entity "+itos(to)+" is a kit/symmetry copy: link "
								"to its source (a link from outside reaches each "
								"copy)";
						return false;
					}
				}
			}
			bool on = false;
			if(has_sym(row, &on)){
				// [KIT_PARAM_AUDIT] slices or angle set with the slice as it
				// was: the slice fitted to them (refused, the inspector could
				// never go from halves to quadrants: each takes the other's)
				json::Value cs2 = row.get("components").deepcopy();
				for(unsigned k = 0; k < cs2.size(); k++){
					if(full_type(jstr(cs2.at(k), "type")) != SYMMETRY_TYPE)
						continue;
					json::Value cj = cs2.at(k).deepcopy();
					json::Value pj = cj.get("params").deepcopy();
					const Instance *was = ei == m_entities.end() ? nullptr :
							symmetry_in(ei->second);
					const ss_ slice = jstr(pj, "slice");
					const ss_ fit = symmetry::fit_slice(jstr(pj, "slices"),
							jstr(pj, "angle"), slice);
					if(was && fit != slice && jstr(was->params, "slice") == slice){
						pj.set("slice", json::Value(fit));
						cj.set("params", pj);
						cs2.set_at(k, cj);
						row.set("components", cs2);
					}
					break;
				}
				json::Value pos = json::array();
				pos.append(0.0);
				pos.append(pos_ok(row.get("pos")) ? row.get("pos").at(1u) :
						json::Value(0.0));
				pos.append(0.0);
				row.set("pos", pos);
				row.set("yaw", 0.0);
				row.del_key("pitch");
				row.del_key("roll");
				auto pi = m_entities.find(parent);
				if(pi == m_entities.end() || pi->second.kind != "scene"){
					why = "kit/symmetry goes right under its scene";
					return false;
				}
				// (one per scene: its single, single_check())
				Entity n;
				symmetry::Config cf;
				if(on && (!entity_from_json(row, n, why) || !sym_config(n, cf,
						why)))
					return false;
			}
			rows[c.first] = row;
		}
		// The sources as the edit leaves them: each row's under an on
		// kit/symmetry, and those under them
		auto parent_of = [&](uint64_t id) -> uint64_t {
			auto r = rows.find(id);
			if(r != rows.end())
				return (uint64_t)json::jint(r->second, "parent", 1);
			auto it = m_entities.find(id);
			return it == m_entities.end() ? 0 : it->second.parent;
		};
		std::map<uint64_t, sv_<uint64_t>> kids;
		for(auto &p : m_entities)
			if(p.first != 1 && !rows.count(p.first) && !gone.count(p.first))
				kids[p.second.parent].push_back(p.first);
		for(auto &r : rows)
			kids[parent_of(r.first)].push_back(r.first);
		sv_<uint64_t> look;
		for(auto &r : rows)
			look.push_back(r.first);
		std::set<uint64_t> seen;
		for(size_t i = 0; i < look.size(); i++)
			if(seen.insert(look[i]).second)
				for(uint64_t k : kids[look[i]])
					look.push_back(k);
		// A place in the world as the edit leaves it (simplified: a look's
		// offset, a mover's out, left out)
		std::function<bool(uint64_t, double *, Turn &, int)> at =
				[&](uint64_t id, double *w, Turn &q, int d){
			double v[3] = {0, 0, 0};
			Turn own;
			auto r = rows.find(id);
			if(r != rows.end()){
				const json::Value &p = r->second.get("pos");
				if(!pos_ok(p))
					return false;
				for(unsigned k = 0; k < 3; k++)
					v[k] = p.at(k).as_number();
				own = Turn::of(row_num(r->second, "yaw"), row_num(r->second,
						"pitch"), row_num(r->second, "roll"));
			} else {
				auto it = m_entities.find(id);
				if(it == m_entities.end() || !it->second.has_pos)
					return false;
				for(int k = 0; k < 3; k++)
					v[k] = it->second.pos[k];
				own = Turn::of(it->second);
			}
			double o[3] = {0, 0, 0};
			Turn pq;
			if(d < MAX_NEST + 2)
				at(parent_of(id), o, pq, d + 1);
			pq.apply(v);
			for(int k = 0; k < 3; k++)
				w[k] = o[k] + v[k];
			q = pq * own;
			return true;
		};
		std::map<uint64_t, std::pair<bool, symmetry::Config>> cfgs;
		for(uint64_t id : seen){
			// Its kit/symmetry, if on
			uint64_t sid = 0, a = id;
			bool is_copy = copy_by(id) != 0;
			for(int i = 0; i <= MAX_NEST + 2 && a > 1 && !sid; i++){
				a = parent_of(a);
				auto r = rows.find(a);
				auto it = m_entities.find(a);
				if(r != rows.end() ? has_sym(r->second, nullptr) :
						it != m_entities.end() && symmetry_in(it->second))
					sid = a;
			}
			if(!sid || is_copy || gone.count(id))
				continue;
			if(!cfgs.count(sid)){
				auto r = rows.find(sid);
				Entity n;
				bool on = false;
				ss_ w2;
				if(r != rows.end()){
					has_sym(r->second, &on);
					if(on && !entity_from_json(r->second, n, w2))
						on = false;
				} else {
					n = m_entities[sid];
					on = symmetry_in(n)->params.get("enabled").is_true();
				}
				symmetry::Config cf;
				cfgs[sid] = std::make_pair(on && sym_config(n, cf, w2), cf);
			}
			const auto &cf = cfgs[sid];
			if(!cf.first)
				continue;
			auto r = rows.find(id);
			const json::Value row = r != rows.end() ? r->second :
					entity_json(m_entities[id]);
			const json::Value &cs_ = row.get("components");
			for(unsigned k = 0; k < cs_.size(); k++)
				if(full_type(jstr(cs_.at(k), "type")) == WAVE_TYPE){
					why = "entity "+itos(id)+": a moving object (kit/wave) is "
							"not copied by kit/symmetry "+itos(sid)+": put it "
							"outside it";
					return false;
				}
			double w[3];
			Turn q;
			if(at(id, w, q, 0) && !cf.second.in(w[0], w[2])){
				char b[64];
				snprintf(b, sizeof b, "%g, %g", w[0], w[2]);
				why = "entity "+itos(id)+" at "+b+" is outside kit/symmetry "+
						itos(sid)+"'s authored slice "+cf.second.slice;
				return false;
			}
		}
		return true;
	}

	Module::Singles Module::singles(const sv_<std::pair<uint64_t, json::Value>> &change)
	{
		Singles out;
		std::set<ss_> types;
		for(auto &t : m_types)
			if(t.second.single)
				types.insert(t.first);
		if(types.empty())
			return out;
		std::map<uint64_t, const json::Value*> rows;
		for(auto &c : change)
			rows[c.first] = &c.second;
		// Its holder, the edit's rows read (now) or the entities alone
		auto holder = [&](uint64_t id, bool now) -> uint64_t {
			for(int i = 0; i < 128 && id > 1; i++){
				auto r = now ? rows.find(id) : rows.end();
				auto it = m_entities.find(id);
				const json::Value *row = r != rows.end() ? r->second : nullptr;
				if(row ? row->is_null() : it == m_entities.end())
					return 1;
				if(i && (row ? jstr(*row, "kind") : it->second.kind) == "scene")
					return id;
				id = row ? (uint64_t)json::jint(*row, "parent", 1) :
						it->second.parent;
			}
			return 1;
		};
		auto had = [&](uint64_t id, const ss_ &t){
			size_t n = 0;
			auto it = m_entities.find(id);
			if(it != m_entities.end())
				for(const Instance &in : it->second.comps)
					n += in.type == t;
			return n;
		};
		for(auto &p : m_entities){
			if(rows.count(p.first) || !authored(p.second) ||
					!p.second.kind.empty())
				continue;
			const uint64_t h = holder(p.first, true);
			for(const Instance &in : p.second.comps)
				if(types.count(in.type))
					out[std::make_pair(in.type, h)].push_back(
							std::make_pair(p.first, holder(p.first, false) != h));
		}
		for(auto &r : rows){
			auto it = m_entities.find(r.first);
			if(!r.second->is_object() || !jstr(*r.second, "kind").empty() ||
					(it != m_entities.end() && !authored(it->second)))
				continue;
			const json::Value &cs_ = r.second->get("components");
			const uint64_t h = holder(r.first, true);
			const bool moved = it == m_entities.end() ||
					holder(r.first, false) != h;
			std::map<ss_, size_t> n;
			for(unsigned k = 0; k < cs_.size(); k++){
				const ss_ t = full_type(jstr(cs_.at(k), "type"));
				if(types.count(t))
					out[std::make_pair(t, h)].push_back(std::make_pair(r.first,
							moved || ++n[t] > had(r.first, t)));
			}
		}
		return out;
	}

	// A holder as a refusal names it: "the app root", "scene <name>"
	ss_ Module::holder_text(uint64_t h, const sv_<std::pair<uint64_t, json::Value>>
			&change)
	{
		if(h <= 1)
			return "the app root";
		for(auto &c : change)
			if(c.first == h && c.second.is_object())
				return "scene "+jstr(c.second, "name");
		auto it = m_entities.find(h);
		return "scene "+(it == m_entities.end() ? itos(h) : it->second.name);
	}

	// Whether an edit leaves a single type's second instance where one
	// arrived ("scene world has kit/environment 12 already: one per
	// scene"); *existing: that one (the one there before the edit)
	bool Module::single_check(const sv_<std::pair<uint64_t, json::Value>> &change,
			ss_ &why, uint64_t *existing)
	{
		// (none new, moved or with a single type: nothing arrives; a set
		// or a voxel's edit scans nothing)
		bool may = false;
		for(auto &c : change){
			auto it = m_entities.find(c.first);
			if(!c.second.is_object())
				continue;
			may = may || it == m_entities.end() || it->second.parent !=
					(uint64_t)json::jint(c.second, "parent", 1);
			const json::Value &cs_ = c.second.get("components");
			for(unsigned k = 0; !may && k < cs_.size(); k++){
				auto ti = m_types.find(full_type(jstr(cs_.at(k), "type")));
				may = ti != m_types.end() && ti->second.single;
			}
		}
		if(!may)
			return true;
		for(auto &g : singles(change)){
			if(g.second.size() < 2)
				continue;
			// The first that arrived, the first that was there (none: another)
			const std::pair<uint64_t, bool> *in = nullptr, *was = nullptr;
			for(auto &x : g.second){
				if(x.second && !in)
					in = &x;
				if(!x.second && !was)
					was = &x;
			}
			if(!in)
				continue;
			for(auto &x : g.second)
				if(!was && x.first != in->first)
					was = &x;
			const uint64_t id = (was ? was : in)->first;
			why = holder_text(g.first.second, change)+" has "+g.first.first+" "+
					itos(id)+" already: "+(g.first.second <= 1 ?
					"one on the app root" : "one per scene");
			if(existing)
				*existing = id;
			return false;
		}
		return true;
	}

	// The single types' duplicates the entities have (a save of a Buildat
	// before [KIT_SINGLE], or a type made single since): each logged, the
	// first (by id) the one Kit uses
	void Module::single_warn()
	{
		for(auto &g : singles({})){
			if(g.second.size() < 2)
				continue;
			ss_ ids;
			for(size_t k = 1; k < g.second.size(); k++)
				ids += (k > 1 ? ", " : "")+itos(g.second[k].first);
			log_w(MODULE, "%s has %s %s and %s: one %s, %s ignored",
					cs(holder_text(g.first.second)), cs(g.first.first),
					cs(itos(g.second[0].first)), cs(ids),
					g.first.second <= 1 ? "on the app root" : "per scene",
					g.second.size() > 2 ? "those" : "that");
		}
	}

	// ---- [KIT_SYMMETRY] The voxels, the samples and the decorations
	// (api.h): a builder's edit in the authored slice written into each
	// other slice too, one undo; elsewhere refused, and what a brush
	// writes past a seam cut (put back as its source's image is). The
	// whole authored slice copied over the others as it is turned on and
	// after each regeneration; at Play only compared

	// The on kit/symmetry of a scene's World and its slices (nullptr: none)
	const Entity *Module::sym_scene(main_context::SceneReference ref,
			symmetry::Config &c)
	{
		if(!ref)
			return nullptr;
		for(auto &p : m_entities){
			const Instance *in = symmetry_in(p.second);
			ss_ why;
			if(in && in->params.get("enabled").is_true() && scene_of(p.second) == ref &&
					sym_config(p.second, c, why))
				return &p.second;
		}
		return nullptr;
	}

	// A cell's state as its image by m: a shape's facing turned
	uint32_t Module::sym_word(voxelworld::Instance *w, uint32_t word,
			const symmetry::Map &m)
	{
		const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
		if(!f.param.bound())
			return word;
		const interface::VoxelDefinition *d = w->get_voxel_reg()->get(
				f.id.get(word));
		const ss_ name = d ? d->name.block_name : ss_();
		if(!is_shape(name))
			return word;
		const size_t colon = name.rfind(':');
		const bool corner = name.compare(colon + 1, ss_::npos, "inner_stair") == 0 ||
				name.compare(colon + 1, ss_::npos, "outer_stair") == 0;
		f.param.set(word, symmetry::facing(f.param.get(word), m, corner));
		return word;
	}

	// The cells an edit wrote (in w, a scene's): each authored one's
	// images written as it is, each one past a seam its source's image (or
	// as it was, `before`'s, with none); the cells' old states into
	// `before` (the edit's undo) the first time. The images written
	size_t Module::sym_write(voxelworld::Instance *w, main_context::SceneReference ref,
			const symmetry::Config &c, const sv_<pv::Vector3DInt32> &wrote,
			std::map<std::tuple<int, int, int>, uint32_t> *before,
			const ss_ &who)
	{
		size_t n = 0;
		auto put = [&](const pv::Vector3DInt32 &q, uint32_t word){
			uint32_t old = 0;
			if(!hm_section(w, q) || !voxel_id(w, q, old) || old == word)
				return;
			if(before)
				before->emplace(std::make_tuple(q.getX(), q.getY(), q.getZ()), old);
			set_id(w, q, word);
			mark(w, ref, q, 'k', who);
			n++;
		};
		sv_<pv::Vector3DInt32> cut;
		for(const pv::Vector3DInt32 &p : wrote){
			if(!c.editable(p.getX(), p.getZ())){
				cut.push_back(p);
				continue;
			}
			uint32_t word = 0;
			if(!voxel_id(w, p, word))
				continue;
			for(size_t i = 1; i < c.maps.size(); i++){
				int x = p.getX(), z = p.getZ();
				c.maps[i].apply(x, z);
				if(x != p.getX() || z != p.getZ())
					put(pv::Vector3DInt32(x, p.getY(), z), sym_word(w, word,
							c.maps[i]));
			}
		}
		for(const pv::Vector3DInt32 &p : cut){
			int sx, sz;
			size_t i;
			uint32_t word = 0;
			if(c.source(p.getX(), p.getZ(), sx, sz, i)){
				if(i && voxel_id(w, pv::Vector3DInt32(sx, p.getY(), sz), word))
					put(p, sym_word(w, word, c.maps[i]));
			} else if(before){
				auto b = before->find(std::make_tuple(p.getX(), p.getY(), p.getZ()));
				if(b != before->end() && voxel_id(w, p, word) && word != b->second){
					set_id(w, p, b->second);
					mark(w, ref, p, 'k', who);
				}
			}
		}
		return n;
	}

	Module::SymCounts Module::sym_copy(main_context::SceneReference ref,
			const symmetry::Config &cf, bool write, Change *c, const ss_ &who,
			bool decor_only)
	{
		WorldScope ws(m_w, world_at(ref));
		SymCounts n;
		if(!decor_only)
			voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			for(const pv::Vector3DInt16 &s : w->get_loaded_sections())
				for(int y = 0; y < ss.getY(); y++)
					for(int z = 0; z < ss.getZ(); z++)
						for(int x = 0; x < ss.getX(); x++){
							const pv::Vector3DInt32 p(s.getX() * ss.getX() + x,
									s.getY() * ss.getY() + y, s.getZ() * ss.getZ() + z);
							int sx, sz;
							size_t i;
							uint32_t src = 0, cur = 0;
							if(!cf.in_map(p.getX(), p.getZ()) || !cf.source(p.getX(),
									p.getZ(), sx, sz, i) || !i || !voxel_id(w,
									pv::Vector3DInt32(sx, p.getY(), sz), src) ||
									!voxel_id(w, p, cur))
								continue;
							const uint32_t want = sym_word(w, src, cf.maps[i]);
							if(want == cur)
								continue;
							n.cells++;
							if(!write)
								continue;
							if(c)
								c->cells.emplace(std::make_tuple(p.getX(), p.getY(),
										p.getZ()), cur);
							set_id(w, p, want);
							mark(w, ref, p, 'k', who);
						}
		});
		if(!m_w || !m_w->wp.heightmap())
			return n;
		if(!decor_only)
			heightmap::access(m_server, m_w->world_scene, [&](heightmap::Instance *map){
			const int ox = hm_ox(map), oz = hm_oz(map);
			for(int z = oz; z < oz + map->samples_z(); z++)
				for(int x = ox; x < ox + map->samples_x(); x++){
					int sx, sz;
					size_t i;
					if(!cf.in_map(x, z) || !cf.source(x, z, sx, sz, i) || !i ||
							sx < ox || sz < oz || sx >= ox + map->samples_x() ||
							sz >= oz + map->samples_z())
						continue;
					const float h = map->get_height(sx - ox, sz - oz);
					const heightmap::Weights wt = map->get_weights(sx - ox, sz - oz);
					if(h == map->get_height(x - ox, z - oz) &&
							wt == map->get_weights(x - ox, z - oz))
						continue;
					n.samples++;
					if(!write)
						continue;
					if(c)
						c->samples.emplace(std::make_pair(x, z), std::make_pair(
								map->get_height(x - ox, z - oz),
								map->get_weights(x - ox, z - oz)));
					map->set_height(x - ox, z - oz, h);
					map->set_weights(x - ox, z - oz, wt);
					hm_mark(x, z, true, h, wt, c);
				}
		});
		// The decorations: an authored one's images where none is
		auto same = [](const Decor &a, const Decor &b){
			return a.structure == b.structure && std::fabs(a.x - b.x) < 0.01f &&
					std::fabs(a.z - b.z) < 0.01f && std::fabs(a.yaw - b.yaw) < 0.01f;
		};
		sv_<Decor> want;
		for(auto &d : m_w->decor){
			if(!cf.in(d.second.x, d.second.z))
				continue;
			for(size_t i = 1; i < cf.maps.size(); i++){
				Decor im = d.second;
				im.node = 0;
				cf.maps[i].apply(im.x, im.z);
				const symmetry::Map &m = cf.maps[i];
				const Turn q = Turn::of(d.second.yaw);
				im.yaw = (float)(Turn(q.w, 0, m.det() * q.y, 0) * Turn::of(
						std::atan2((double)m.b, (double)m.d) * 180 /
						3.14159265358979323846)).yaw();
				if(!same(im, d.second))
					want.push_back(im);
			}
		}
		sv_<uint64_t> gone;
		std::set<size_t> there;
		for(auto &d : m_w->decor){
			if(cf.in(d.second.x, d.second.z))
				continue;
			bool kept = false;
			for(size_t k = 0; k < want.size() && !kept; k++)
				if(!there.count(k) && same(want[k], d.second)){
					there.insert(k);
					kept = true;
				}
			if(!kept)
				gone.push_back(d.first);
		}
		n.decor = gone.size() + want.size() - there.size();
		if(!write)
			return n;
		for(uint64_t id : gone){
			if(c)
				c->decor_gone.push_back(m_w->decor[id]);
			remove_decor(id);
		}
		for(size_t k = 0; k < want.size(); k++){
			if(there.count(k))
				continue;
			const uint64_t id = add_decor(want[k].structure, want[k].x, want[k].y,
					want[k].z, want[k].yaw);
			m_w->decor[id].hand = want[k].hand;
			if(c)
				c->decor.push_back(id);
		}
		save_decor();
		hm_edits_save();
		return n;
	}

	// The entities of its scene outside it, in the other slices: single,
	// unlike the slices (a warning's text; "": none)
	ss_ Module::sym_parity_entities(const Entity &s, const symmetry::Config &cf)
	{
		const main_context::SceneReference ref = scene_of(s);
		size_t n = 0;
		ss_ ids;
		AtRest rest(m_at_rest);
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos || !e.kind.empty() || copy_by(e) || sym_source(p.first) ||
					p.first == s.id || scene_of(e) != ref)
				continue;
			double w[3];
			world_of(e, w);
			if(cf.in(w[0], w[2]))
				continue;
			if(n++ < 8)
				ids += (ids.empty() ? "" : ", ")+itos(p.first);
		}
		return n ? itos(n)+" entities outside it in the other slices, not copied ("+
				ids+(n > 8 ? ", ..." : "")+")" : ss_();
	}

	// The editor's view of its scene's kit/symmetry ([KIT_SYMMETRY] stage 3):
	// {id, on, why (what its slices can't be), slice, maps [[a, b, c, d]],
	// planes [[a, b]] (the authored slice: a x + b z >= 0), x0, z0, width,
	// depth, parity (the entities outside it in the other slices)}
	json::Value Module::sym_state(const ss_ &scene)
	{
		json::Value a = json::array();
		auto si = m_host.scenes.find(scene);
		if(si == m_host.scenes.end())
			return a;
		for(auto &p : m_entities){
			const Instance *in = symmetry_in(p.second);
			if(!in || scene_of(p.second) != si->second)
				continue;
			json::Value o = json::object();
			o.set("id", (int64_t)p.first);
			const bool on = in->params.get("enabled").is_true();
			o.set("on", on);
			symmetry::Config c;
			ss_ why;
			if(!sym_config(p.second, c, why)){
				o.set("why", why);
				a.append(o);
				continue;
			}
			o.set("slice", c.slice);
			json::Value maps = json::array(), planes = json::array();
			for(const symmetry::Map &m : c.maps){
				json::Value v = json::array();
				for(int k : {m.a, m.b, m.c, m.d})
					v.append((int64_t)k);
				maps.append(v);
			}
			for(auto &pl : c.planes()){
				json::Value v = json::array();
				v.append((int64_t)pl.first);
				v.append((int64_t)pl.second);
				planes.append(v);
			}
			o.set("maps", maps);
			o.set("planes", planes);
			o.set("x0", (int64_t)c.x0);
			o.set("z0", (int64_t)c.z0);
			o.set("width", (int64_t)c.width);
			o.set("depth", (int64_t)c.depth);
			if(on)
				o.set("parity", sym_parity_entities(p.second, c));
			a.append(o);
		}
		return a;
	}
// vim: set noet ts=4 sw=4:
