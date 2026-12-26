// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's runtime: an entity's place in the tree; the voxels an
// instance owns and their queries; parameters, their checks and
// migrations; an entity as JSON, the composition and the save.
// Included by kit.cpp inside namespace kit ([FILE_SPLITS_1203]: moved
// out as it was).

	// Whether an entity's place in the tree may be: under one that is
	// there; one with a position under a scene or a positioned entity (no
	// player); no loop, MAX_NEST levels under its scene at most. Its own
	// id may be in the tree already (an edit of it)
	bool Module::nest_ok(const Entity &n, ss_ &why)
	{
		auto pi = m_entities.find(n.parent);
		if(n.id == 1)
			return true;
		if(pi == m_entities.end()){
			why = "entity "+itos(n.id)+": no parent "+itos(n.parent);
			return false;
		}
		if(n.has_pos && pi->second.kind != "scene" && (!pi->second.has_pos ||
				!pi->second.kind.empty())){
			why = "entity "+itos(n.id)+"'s parent "+itos(n.parent)+
					" is not a scene and has no position";
			return false;
		}
		// [KIT_SCENE_TREE] a scene under the root or a scene
		if(n.kind == "scene" && n.parent != 1 && pi->second.kind != "scene"){
			why = "the scene "+n.name+"'s parent "+itos(n.parent)+" is not a scene";
			return false;
		}
		// (MAX_NEST levels under its scene; [KIT_SCENE_TREE] the scenes over
		// it each a level, 64 in all)
		uint64_t id = n.parent;
		bool scene = n.kind == "scene";
		for(int i = 0, levels = 0; id != 1; i++){
			auto it = m_entities.find(id);
			if(id == n.id || it == m_entities.end() || i > 64 ||
					(!scene && levels > MAX_NEST + 2)){
				why = "entity "+itos(n.id)+"'s parent "+itos(n.parent)+
						(id == n.id ? " is under it" : it == m_entities.end() ?
						" is not under the root" : " is too deep");
				return false;
			}
			scene = scene || it->second.kind == "scene";
			levels++;
			id = it->second.parent;
		}
		return true;
	}

	// [KIT_EDIT_TICK] (what is under each found once, each scene's nodes
	// set in one access: a scan of every entity and an access for each node
	// were most of placing a big generator's children)
	void Module::place_nodes(const std::set<uint64_t> &ids)
	{
		std::map<uint64_t, sv_<uint64_t>> under;
		for(auto &p : m_entities)
			if(p.second.has_pos && p.first != p.second.parent)
				under[p.second.parent].push_back(p.first);
		struct Place {
			uint32_t node;
			magic::Vector3 pos;
			magic::Quaternion rot;
		};
		std::map<main_context::SceneReference, sv_<Place>> places;
		std::set<uint64_t> done;
		std::function<void(uint64_t, int)> place = [&](uint64_t id, int depth){
			auto it = m_entities.find(id);
			if(it == m_entities.end() || !done.insert(id).second)
				return;
			Entity &e = it->second;
			if(e.node){
				double w[3];
				Turn q;
				{
					// [KIT_MOVING_OBJECTS] a client moves it from there
					AtRest rest(m_at_rest);
					world_of(e, w, &q);
				}
				places[scene_of(e)].push_back(Place{e.node,
						magic::Vector3(w[0], w[1], w[2]), q.q()});
			}
			if(depth > MAX_NEST || e.kind == "player")
				return;
			auto u = under.find(id);
			for(size_t i = 0; u != under.end() && i < u->second.size(); i++)
				place(u->second[i], depth + 1);
		};
		for(uint64_t id : ids)
			place(id, 0);
		for(auto &ps : places)
			main_context::access(m_server, ps.first, [&](magic::Scene *sc){
				for(const Place &pl : ps.second){
					magic::Node *n = sc->GetNode(pl.node);
					if(n){
						n->SetPosition(pl.pos);
						n->SetRotation(pl.rot);
					}
				}
			});
	}

	// The cell an entity is in, the world's
	pv::Vector3DInt32 Module::voxel_p(const Entity &e)
	{
		double w[3];
		world_of(e, w);
		return pv::Vector3DInt32((int32_t)std::floor(w[0]),
				(int32_t)std::floor(w[1]), (int32_t)std::floor(w[2]));
	}

	// An extent parameter's cells each way: whole numbers, 1...max
	void Module::extent(const json::Value &v, int out[3],
			int max)
	{
		for(unsigned k = 0; k < 3; k++){
			const double d = v.at(k).is_number() ? v.at(k).as_number() : 1;
			out[k] = (int)std::max(1.0, std::min((double)max,
					std::floor(d)));
		}
	}

	// [KIT_VOXEL_STATES] An instance's voxel_box: its first cell and its
	// extent; false if its type has none, the entity no place, or a side
	// is past MAX_VOXEL_BOX (why)
	bool Module::voxel_box(const Entity &e, const Instance &in, pv::Vector3DInt32 &o,
			int n[3], ss_ *why)
	{
		const Type &t = m_types[in.type];
		if(t.voxel_box.empty() || !e.has_pos){
			if(why)
				*why = in.type+" has no voxel box";
			return false;
		}
		extent(in.params.get(t.voxel_box), n);
		for(int k = 0; k < 3; k++)
			if(n[k] > MAX_VOXEL_BOX){
				if(why)
					*why = "its box is past "+itos(MAX_VOXEL_BOX)+
							" cells a side";
				return false;
			}
		o = voxel_p(e);
		return true;
	}

	// The box's voxels' names in box order (x fastest, then z, then y),
	// "" where its section is not loaded, "air" where never written
	sv_<ss_> Module::read_box(const Entity &e, const pv::Vector3DInt32 &o,
			const int n[3])
	{
		sv_<ss_> out((size_t)n[0] * n[1] * n[2]);
		voxelworld::access(m_server, scene_of(e), [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			size_t i = 0;
			for(int y = 0; y < n[1]; y++)
				for(int z = 0; z < n[2]; z++)
					for(int x = 0; x < n[0]; x++, i++){
						uint32_t id = 0;
						if(!voxel_id(w, o + pv::Vector3DInt32(x, y, z), id))
							continue;
						// 0: a cell never written (no generator's), air
						if(id == 0){
							out[i] = "air";
							continue;
						}
						const interface::VoxelDefinition *d = reg->get(type_of(w, id));
						if(d)
							out[i] = d->name.block_name;
					}
		});
		return out;
	}

	// [KIT_RTS] box.c's box_voxels (WasmBox::query): "<id> <x0> <y0> <z0>
	// <sx> <sy> <sz>", the box of the World's cells from (x0, y0, z0) as the
	// entity's scene has them (read_box()), the entity one of whose types
	// says world_voxels, MAX_READ_CELLS at most; out: the names, each
	// ending in '\n', a '\0', each cell's index in them (from 1; 0 not
	// loaded) as 2 bytes little-endian, x fastest, then z, then y
	bool Module::world_voxels_query(const ss_ &in, ss_ &out)
	{
		double q[7];
		if(sscanf(in.c_str(), "%lf %lf %lf %lf %lf %lf %lf", &q[0], &q[1],
				&q[2], &q[3], &q[4], &q[5], &q[6]) != 7)
			return false;
		for(double v : q)
			if(!std::isfinite(v) || std::fabs(v) > MAX_WORLD_CELL)
				return false;
		auto it = m_entities.find((uint64_t)std::max(0.0, q[0]));
		if(it == m_entities.end())
			return false;
		bool may = false;
		for(const Instance &c : it->second.comps)
			may = may || m_types[c.type].world_voxels;
		const int n[3] = {(int)q[4], (int)q[5], (int)q[6]};
		if(!may || n[0] < 1 || n[1] < 1 || n[2] < 1 ||
				(int64_t)n[0] * n[1] * n[2] > MAX_READ_CELLS)
			return false;
		const sv_<ss_> cells = read_box(it->second,
				pv::Vector3DInt32((int)q[1], (int)q[2], (int)q[3]), n);
		sm_<ss_, size_t> index;
		ss_ ids;
		for(const ss_ &c : cells){
			size_t i = 0;
			if(!c.empty()){
				auto ix = index.find(c);
				if(ix == index.end()){
					ix = index.insert(std::make_pair(c, index.size() + 1)).first;
					out += c+"\n";
				}
				i = ix->second;
			}
			ids += (char)(i & 0xff);
			ids += (char)(i >> 8);
		}
		out += '\0';
		out += ids;
		return true;
	}

	// The cells an entity owns: its own, or its owning instance's volume
	// (from its cell up and on, the volume's extent; simplified: one past
	// MAX_VOLUME cells is its own cell alone)
	sv_<pv::Vector3DInt32> Module::owned_cells(const Entity &e)
	{
		sv_<pv::Vector3DInt32> out;
		if(!e.has_pos)
			return out;
		const pv::Vector3DInt32 o = voxel_p(e);
		for(const Instance &in : e.comps){
			const Type &t = m_types[in.type];
			if(!t.owns_voxel)
				continue;
			int n[3] = {1, 1, 1};
			if(!t.volume.empty())
				extent(in.params.get(t.volume), n);
			if(n[0] * n[1] * n[2] > MAX_VOLUME)
				n[0] = n[1] = n[2] = 1;
			for(int x = 0; x < n[0]; x++)
				for(int y = 0; y < n[1]; y++)
					for(int z = 0; z < n[2]; z++)
						out.push_back(o + pv::Vector3DInt32(x, y, z));
			break;
		}
		return out;
	}

	// A parameter's value as its declaration types it: "" when it is one,
	// else what it should be. The composition's, the save's and an
	// editor's values all pass here
	ss_ Module::check_param(const json::Value &decl, const json::Value &v)
	{
		const ss_ t = jstr(decl, "type");
		// A parameter of a few choices ([KIT] stage 4d): one of them
		const json::Value &ch = decl.get("choices");
		if(ch.is_array()){
			for(unsigned i = 0; i < ch.size(); i++)
				if(ch.at(i).stringify() == v.stringify())
					return "";
			return "one of "+ch.stringify().substr(0, 200);
		}
		if(t == "prefab"){
			// "": none
			if(!v.is_string() || v.as_string().size() > 130)
				return "a prefab's name";
			if(!v.as_string().empty() && !prefab(v.as_string()))
				return "a prefab there is (no \""+v.as_string()+"\")";
			return "";
		}
		if(t == "number"){
			if(!v.is_number() || !std::isfinite(v.as_number()))
				return "a number";
			const json::Value &lo = decl.get("min"), &hi = decl.get("max");
			if(lo.is_number() && v.as_number() < lo.as_number())
				return "at least "+lo.stringify();
			if(hi.is_number() && v.as_number() > hi.as_number())
				return "at most "+hi.stringify();
			return "";
		}
		if(t == "bool")
			return v.is_boolean() ? "" : "true or false";
		if(t == "song"){
			// [MUSIC_SYNTH] jam's text ("": none), its error by line
			if(!v.is_string())
				return "a song's text";
			ss_ why;
			if(!v.as_string().empty() &&
					!interface::jam::parse(v.as_string(), &why))
				return why;
			return "";
		}
		if(t == "string"){
			if(!v.is_string() || v.as_string().size() > MAX_STRING)
				return "a string of at most "+itos(MAX_STRING)+" bytes";
			for(unsigned char c : v.as_string())
				if(c < 32 || c == 127)
					return "a line of text";
			return "";
		}
		if(t == "voxel"){
			// "": none (a type's own default the app or the composer fills)
			if(!v.is_string() || v.as_string().size() > 64)
				return "a voxel's name";
			for(char c : v.as_string())
				if(!isalnum((unsigned char)c) && c != '_' && c != ':' &&
						c != '/')
					return "a voxel's name (letters, digits, _, : and /)";
			return "";
		}
		if(t == "sound"){
			// [KIT_SOUNDS] a project's sound's name ("": none; one not here
			// plays nothing)
			if(!v.is_string() || v.as_string().size() > 129 ||
					(!v.as_string().empty() && (!item_ok(v.as_string()) ||
					v.as_string().find('/') == ss_::npos)))
				return "a sound's name, <author>/<name>";
			return "";
		}
		if(t == "voxels"){
			// [KIT_VOXEL_STATES] a pattern ("": none); not an inspector
			// field (Capture and Fill set it)
			if(!v.is_string())
				return "a voxel pattern";
			Pattern pt;
			ss_ why;
			if(!v.as_string().empty() && !parse_pattern(v.as_string(), pt, why))
				return why;
			return "";
		}
		if(t == "entity"){
			// 0: none
			if(!v.is_number() || v.as_number() != std::floor(v.as_number()) ||
					v.as_number() < 0 || v.as_number() > 9e15 ||
					(v.as_number() != 0 &&
					!m_entities.count((uint64_t)v.as_number()) &&
					!m_pending_ids.count((uint64_t)v.as_number())))
				return "an entity's id";
			return "";
		}
		if(t == "position")
			return pos_ok(v) ? "" : "a position, three numbers";
		if(t == "points")
			return points_ok(v, decl.get("values"), decl.get("crossing").is_true());
		return "a type of parameter Kit has (\""+t.substr(0, 32)+"\" is none)";
	}

	// [KIT_PLANE] stage 3: kit/polygon's outline ("points": [[x, y]...] in its own x
	// and y): "" when it is a simple polygon of 3...MAX_POLYGON_POINTS points within
	// MAX_POLYGON_EXTENT of its place ([KIT_SIDE_SCENERY]), else what it should
	// be. Every pair of edges is checked (512 points: 130816 pairs, about 1 ms).
	// [KIT_GENERATORS] (4z37f) a parameter's `values` = {{name, min, max,
	// default}...}: a point's further numbers after its x and y, in that
	// order (a track's corner's radius), each within its min and max.
	// [KIT_STUNTS] crossing (the parameter's `crossing` = true): its edges may
	// cross and its area be 0 (a loop round a figure eight)
	ss_ Module::points_ok(const json::Value &v, const json::Value &values, bool crossing)
	{
		const unsigned nv = values.is_array() ? values.size() : 0;
		ss_ names;
		for(unsigned k = 0; k < nv; k++)
			names += ", "+jstr(values.at(k), "name");
		const ss_ what = "a polygon: 3 to "+itos(MAX_POLYGON_POINTS)+
				" points [x, y"+names+"] within "+itos(MAX_POLYGON_EXTENT)+
				" of its place";
		if(!v.is_array() || v.size() < 3 || v.size() > MAX_POLYGON_POINTS)
			return what;
		const size_t n = v.size();
		sv_<double> x(n), y(n);
		for(unsigned i = 0; i < n; i++){
			const json::Value &p = v.at(i);
			if(!p.is_array() || p.size() != 2 + nv || !p.at(0u).is_number() ||
					!p.at(1u).is_number())
				return what;
			for(unsigned k = 0; k < nv; k++){
				const json::Value &d = values.at(k), &pv = p.at(2 + k);
				const json::Value &lo = d.get("min"), &hi = d.get("max");
				if(!pv.is_number() || !std::isfinite(pv.as_number()) ||
						(lo.is_number() && pv.as_number() < lo.as_number()) ||
						(hi.is_number() && pv.as_number() > hi.as_number()))
					return what+" (point "+itos(i + 1)+"'s "+jstr(d, "name")+": a number"+
							(lo.is_number() ? " from "+lo.stringify() : ss_())+
							(hi.is_number() ? " to "+hi.stringify() : ss_())+")";
			}
			x[i] = p.at(0u).as_number();
			y[i] = p.at(1u).as_number();
			if(!std::isfinite(x[i]) || !std::isfinite(y[i]) ||
					std::fabs(x[i]) > MAX_POLYGON_EXTENT ||
					std::fabs(y[i]) > MAX_POLYGON_EXTENT)
				return what;
		}
		auto cross = [&](size_t o, size_t a, size_t b){
			return (x[a] - x[o]) * (y[b] - y[o]) - (y[a] - y[o]) * (x[b] - x[o]);
		};
		// (c on segment ab, given they are on one line)
		auto on = [&](size_t a, size_t b, size_t c){
			return std::min(x[a], x[b]) <= x[c] && x[c] <= std::max(x[a], x[b]) &&
					std::min(y[a], y[b]) <= y[c] && y[c] <= std::max(y[a], y[b]);
		};
		double area = 0;
		for(size_t i = 0; i < n; i++){
			const size_t j = (i + 1) % n;
			if(x[i] == x[j] && y[i] == y[j])
				return "a polygon with no point twice in a row";
			area += x[i] * y[j] - x[j] * y[i];
		}
		if(crossing)
			return "";
		if(area == 0)
			return "a polygon with an area";
		for(size_t i = 0; i < n; i++){
			const size_t i2 = (i + 1) % n;
			for(size_t j = i + 1; j < n; j++){
				const size_t j2 = (j + 1) % n;
				if(j == i2 || j2 == i){
					// Neighbours meet at their point alone: not folded back
					const size_t a = j == i2 ? i : j, m = j == i2 ? i2 : i,
							b = j == i2 ? j2 : i2;
					if(n > 3 && cross(m, a, b) == 0 &&
							(x[a] - x[m]) * (x[b] - x[m]) + (y[a] - y[m]) * (y[b] - y[m]) > 0)
						return "a polygon whose edges do not cross (edges "+
								itos(i + 1)+" and "+itos(j + 1)+" fold back)";
					continue;
				}
				const double d1 = cross(i, i2, j), d2 = cross(i, i2, j2),
						d3 = cross(j, j2, i), d4 = cross(j, j2, i2);
				if((((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
						((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) ||
						(d1 == 0 && on(i, i2, j)) || (d2 == 0 && on(i, i2, j2)) ||
						(d3 == 0 && on(j, j2, i)) || (d4 == 0 && on(j, j2, i2)))
					return "a polygon whose edges do not cross (edges "+itos(i + 1)+
							" and "+itos(j + 1)+" meet)";
			}
		}
		return "";
	}

	// [KIT_PLANE] stage 3: a polygon look's box round its points (size, offset), as
	// a box look's: its reach and the inspector's outline, its depth the z side
	void Module::polygon_box(json::Value &l)
	{
		const json::Value &pts = l.get("points");
		double lo[2] = {0, 0}, hi[2] = {0, 0};
		for(unsigned i = 0; pts.is_array() && i < pts.size(); i++)
			for(unsigned k = 0; k < 2; k++){
				const json::Value &c = pts.at(i).is_array() && pts.at(i).size() > k ?
						pts.at(i).at(k) : json::Value(0.0);
				const double v = c.is_number() ? c.as_number() : 0;
				lo[k] = i == 0 || v < lo[k] ? v : lo[k];
				hi[k] = i == 0 || v > hi[k] ? v : hi[k];
			}
		const double d = l.get("depth").is_number() ? l.get("depth").as_number() : 1;
		json::Value size = json::array(), off = json::array();
		size.append(std::max(0.02, hi[0] - lo[0]));
		size.append(std::max(0.02, hi[1] - lo[1]));
		size.append(d);
		off.append((lo[0] + hi[0]) / 2);
		off.append((lo[1] + hi[1]) / 2);
		off.append(0.0);
		l.set("size", size);
		l.set("offset", off);
	}

	// A turn as kept: 0...360, on a 1/16 degree's grid
	double Module::norm_yaw(double a)
	{
		if(!std::isfinite(a))
			return 0;
		a = std::fmod(a, 360.0);
		if(a < 0)
			a += 360;
		a = std::round(a * 16) / 16;
		return a >= 360 ? 0 : a;
	}

	bool Module::pos_ok(const json::Value &p)
	{
		if(!p.is_array() || p.size() != 3)
			return false;
		for(unsigned k = 0; k < 3; k++)
			if(!p.at(k).is_number() || !std::isfinite(p.at(k).as_number()) ||
					std::fabs(p.at(k).as_number()) > MAX_COORD)
				return false;
		return true;
	}

	// [KIT] stage 4c: Kit's door, key door, gate, button and lever were the
	// voxels they owned (version 1); they are objects now, their look and
	// collision on the clients. An instance of before has its voxels'
	// parameters dropped and its type's version, and the cells it owned are
	// cleared once the tree is read (their owner entries, and their voxel
	// made its "open" one, air by default). True if it was one
	// [KIT] stage 5: an older version's parameters (from) as the type's
	// version takes them: through its migrate(params, from) where it has
	// one, then those it does not declare or whose value it refuses left
	// out, each logged (a migrate that fails leaves the parameters as
	// they were for that). [KIT_API_1] dropped: those left out, {name:
	// [value, why]}
	void Module::migrate_params(const ss_ &type, int64_t from, json::Value &params,
			const ss_ &who, json::Value *dropped)
	{
		const Type &t = m_types[type];
		if(t.handlers.count("migrate")){
			ss_ o = "Mreturn {type=";
			lua_lit(json::Value(type), o);
			o += ",from=";
			lua_lit(json::Value(from), o);
			o += ",params=";
			lua_lit(params, o);
			o += "}";
			ss_ answer, err;
			if(box_call(o, answer, err)){
				const json::Value p = json::load_string(answer.c_str());
				params = p.is_object() ? p : json::object();
				log_i(MODULE, "%s: %s's migrate from version %lli: %s",
						cs(who), cs(type), (long long)from,
						cs(params.stringify().substr(0, 200)));
			} else {
				log_w(MODULE, "%s: %s's migrate from version %lli failed: %s",
						cs(who), cs(type), (long long)from, cs(err));
			}
		}
		const json::Value &decl = t.decl.get("params");
		json::Value kept = json::object();
		for(json::Iterator it(params); it; ++it){
			const json::Value &d = decl.get(it.key());
			const ss_ bad = !d.is_object() ? "not a parameter of it" :
					jstr(d, "type") == "entity" ? "" : check_param(d, *it);
			if(bad.empty())
				kept.set(it.key(), *it);
			else {
				log_w(MODULE, "%s: %s's %s of version %lli left out: %s",
						cs(who), cs(type), cs(it.key()), (long long)from, cs(bad));
				if(dropped){
					json::Value d = json::array();
					d.append(*it);
					d.append(bad);
					dropped->set(it.key(), d);
				}
			}
		}
		params = kept;
	}

	bool Module::migrate_object(const Entity &e, Instance &in, const json::Value &pj)
	{
		static const char *OLD[] = {"closed", "open", "up", "down",
				"off_voxel", "on_voxel"};
		const ss_ &t = in.type;
		const bool sized = t == "kit/door" || t == "kit/key_door" ||
				t == "kit/gate";
		if(!sized && t != "kit/button" && t != "kit/lever")
			return false;
		bool old = in.version < 2;
		for(const char *k : OLD)
			old = old || !pj.get(k).is_undefined();
		if(!old)
			return false;
		Migrated m;
		m.id = e.id;
		m.air = jstr(pj, "open").empty() ? "air" : jstr(pj, "open");
		if(e.has_pos){
			int n[3] = {1, 1, 1};
			if(sized){
				json::Value size = pj.get("size");
				if(!pos_ok(size)){
					size = json::array();
					for(int k : {t == "kit/gate" ? 3 : 1, t == "kit/gate" ? 3 : 2, 1})
						size.append((int64_t)k);
				}
				extent(size, n);
			}
			if(n[0] * n[1] * n[2] > MAX_VOLUME)
				n[0] = n[1] = n[2] = 1;
			const pv::Vector3DInt32 o = voxel_p(e);
			for(int x = 0; x < n[0]; x++)
				for(int y = 0; y < n[1]; y++)
					for(int z = 0; z < n[2]; z++)
						m.cells.push_back(o + pv::Vector3DInt32(x, y, z));
		}
		in.version = m_types[t].version;
		m_migrated_objects.push_back(m);
		log_i(MODULE, "Entity %s's %s is an object now: its voxels' parameters "
				"dropped, its %zu owned cells to be cleared to %s", cs(itos(e.id)),
				cs(t), m.cells.size(), cs(m.air));
		return true;
	}

	// An entity as the authored row has it (the parent and the links not
	// checked against the tree here)
	bool Module::entity_from_json(const json::Value &j, Entity &e, ss_ &why)
	{
		e.id = (uint64_t)json::jint(j, "id", 0);
		e.parent = (uint64_t)json::jint(j, "parent", 1);
		e.name = jstr(j, "name");
		e.kind = jstr(j, "kind");
		if(e.id < 2){
			why = "an entity's id is 2 or more: "+j.stringify().substr(0, 200);
			return false;
		}
		if(e.kind != "" && e.kind != "scene" && e.kind != "player"){
			why = "entity "+itos(e.id)+": no kind \""+e.kind+"\"";
			return false;
		}
		const json::Value &pf = j.get("prefab");
		if(pf.is_object() && !jstr(pf, "of").empty())
			e.prefab = pf.deepcopy();
		const json::Value &bt = j.get("built");
		if(bt.is_object() && json::jint(bt, "by", 0) > 1 &&
				json::jint(bt, "member", 0) > 0)
			e.built = bt.deepcopy();
		// [KIT_AGENT_VISUALS] (a file's or package's over the cap: cut)
		e.comments = clean_comments(jstr(j, "comments"));
		if(e.comments.size() > MAX_COMMENTS)
			e.comments = cut_utf8(e.comments, MAX_COMMENTS);
		const json::Value &p = j.get("pos");
		if(!p.is_undefined()){
			if(!pos_ok(p)){
				why = "entity "+itos(e.id)+": a position is three numbers";
				return false;
			}
			e.has_pos = true;
			for(unsigned k = 0; k < 3; k++)
				e.pos[k] = p.at(k).as_number();
		}
		if(j.get("yaw").is_number())
			e.yaw = norm_yaw(j.get("yaw").as_number());
		if(j.get("pitch").is_number())
			e.pitch = norm_yaw(j.get("pitch").as_number());
		if(j.get("roll").is_number())
			e.roll = norm_yaw(j.get("roll").as_number());
		e.rest = rest_of(j, ENTITY_KEYS); // [KIT_API_1]
		const json::Value &cs_ = j.get("components");
		for(unsigned k = 0; k < cs_.size(); k++){
			const json::Value &cj = cs_.at(k);
			Instance in;
			in.rest = rest_of(cj, COMPONENT_KEYS);
			in.type = full_type(jstr(cj, "type"));
			if(in.type != jstr(cj, "type") && in.type.compare(0, 11,
					"kit/terrain") == 0)
				m_renamed++;
			else if(in.type != jstr(cj, "type")){
				log_i(MODULE, "Entity %s's type %s is %s now", cs(itos(e.id)),
						cs(jstr(cj, "type")), cs(in.type));
				m_migrated++;
			}
			// [KIT] stage 4j: a dig zone is a region with only dig and place,
			// for everyone; its inputs on, off and dig are enable, disable
			// and dig_out (load_composition() moves the links to it)
			json::Value dz;
			if(in.type == "kit/dig_zone"){
				const json::Value &op = cj.get("params");
				dz = json::object();
				if(pos_ok(op.get("size")))
					dz.set("size", op.get("size"));
				const bool dig = !op.get("dig").is_boolean() ||
						op.get("dig").as_boolean();
				const bool place = op.get("place").is_true();
				dz.set("dig", dig ? "all" : "none");
				dz.set("place", place ? "all" : "none");
				in.type = "kit/region";
				m_from_dig_zone.insert(e.id);
				log_i(MODULE, "Entity %s's kit/dig_zone is a kit/region now "
						"(dig %s, place %s, for everyone)", cs(itos(e.id)),
						dig ? "yes" : "no", place ? "yes" : "no");
				m_migrated++;
			}
			if(!load_type(in.type, why))
				return false;
			const Type &t = m_types[in.type];
			const bool lenient = in.type.compare(0, 6, "local/") == 0;
			// The version it was made with; the type's own for a new one
			const json::Value &ver = cj.get("version");
			in.version = ver.is_number() && ver.as_number() >= 1 &&
					ver.as_number() <= 1e9 ? (int64_t)ver.as_number() : t.version;
			json::Value pj = dz.is_object() ? dz : cj.get("params");
			if(dz.is_object())
				in.version = t.version;
			// A starter door, gate, button or lever of before is an object
			const bool object = migrate_object(e, in, pj);
			// [KIT] stage 5: an instance of an older version is upgraded to
			// the type's, its parameters through the type's migrate
			// [KIT_API_1] what it left out kept, as old_params
			const json::Value &op = cj.get("old_params");
			if(op.is_object() && op.size())
				in.old_params = op.deepcopy();
			auto keep_old = [&](const ss_ &k, const json::Value &v,
					const ss_ &bad, int64_t ver){
				if(in.old_params.is_undefined())
					in.old_params = json::object();
				in.old_params.set(k, v);
				add_log(e.id, "kept as old_params: "+k+" ("+(bad ==
						"not a parameter of it" ? ss_("no longer a parameter") :
						"its value "+bad.substr(0, 60)+": not taken")+" of "+
						in.type+" v"+itos(ver)+")");
			};
			if(!object && in.version < t.version){
				pj = pj.is_object() ? pj.deepcopy() : json::object();
				json::Value dropped = json::object();
				migrate_params(in.type, in.version, pj, "Entity "+itos(e.id),
						&dropped);
				for(json::Iterator it(dropped); it; ++it)
					keep_old(it.key(), (*it).at(0), (*it).at(1).as_string(),
							t.version);
				log_i(MODULE, "Entity %s's %s upgraded from version %lli to "
						"%lli", cs(itos(e.id)), cs(in.type), (long long)in.version,
						(long long)t.version);
				in.version = t.version;
				m_upgraded++;
			}
			// [KIT_API_1] A newer version's instance is a newer Kit's (or
			// package's): refused. simplified: a local/ type's file put back
			// to an older one runs on the file's
			if(in.version != t.version && !lenient){
				why = "entity "+itos(e.id)+": "+interface::aitta::kit_newer(
						in.type+" version "+itos(in.version), "has "+in.type+
						" version "+itos(t.version));
				return false;
			}
			if(in.version != t.version)
				log_w(MODULE, "Entity %s's %s is of version %lli, its file "
						"%lli: run on the file's", cs(itos(e.id)), cs(in.type),
						(long long)in.version, (long long)t.version);
			// The parameters the type declares, its defaults under the
			// instance's
			const json::Value &decl = t.decl.get("params");
			if(decl.is_object())
				for(json::Iterator it(decl); it; ++it)
					in.params.set(it.key(), (*it).get("default"));
			if(pj.is_object())
				for(json::Iterator it(pj); it; ++it){
					// (use: Kit's, gone with a type no longer usable; own_look
					// and merge_parts with one that has no look)
					if((object || it.key() == "use" ||
							it.key() == "own_look" || it.key() == "merge_parts") &&
							!decl.get(it.key()).is_object())
						continue;
					// A game's saved one naming an entity deleted since (before
					// delete_change() cleared them): none, not a game that
					// does not open
					const int64_t to = m_loading && jstr(decl.get(it.key()),
							"type") == "entity" ? json::jint(pj, it.key().c_str(), 0) : 0;
					if(to > 1 && !m_entities.count((uint64_t)to) &&
							!m_pending_ids.count((uint64_t)to)){
						log_w(MODULE, "Entity %s: %s's %s was entity %s, which is "
								"not there: none", cs(itos(e.id)), cs(in.type),
								cs(it.key()), cs(itos(to)));
						in.params.set(it.key(), 0);
						continue;
					}
					const ss_ bad = !decl.get(it.key()).is_object() ? "" :
							check_param(decl.get(it.key()), *it);
					// [KIT_CUSTOM_TYPES] A custom type's file edited under
					// what was placed: what it no longer takes is dropped, not
					// the project
					if(lenient && (!decl.get(it.key()).is_object() || !bad.empty())){
						log_w(MODULE, "Entity %s: %s's %s kept as old_params (its "
								"file has %s)", cs(itos(e.id)), cs(in.type),
								cs(it.key()),
								bad.empty() ? "no such parameter" : cs("it "+bad));
						keep_old(it.key(), *it, bad.empty() ?
								ss_("not a parameter of it") : bad, t.version);
						continue;
					}
					if(!decl.get(it.key()).is_object()){
						// [KIT_GAME_NOT_HOSTED] An older Buildat's: a parameter
						// gone since; a newer one's (or by one not known): a
						// parameter to come
						const ss_ what = in.type+"'s "+it.key().substr(0, 64),
								&by = m_made_by;
						why = "entity "+itos(e.id)+": "+in.type+
								" has no parameter "+it.key().substr(0, 64);
						if(by.empty() || interface::aitta::version_less(
								BUILDAT_VERSION, by))
							why += " ("+interface::aitta::kit_newer(what,
									"has no such parameter", by)+")";
						else if(by != BUILDAT_VERSION)
							why += " (This game was made with an older Buildat ("+
									by.substr(0, 40)+"): "+what+" is gone in this "
									"one ("+BUILDAT_VERSION+"), which cannot open it.)";
						return false;
					}
					if(!bad.empty()){
						why = "entity "+itos(e.id)+": "+in.type+"'s "+
								it.key()+" is "+bad;
						return false;
					}
					in.params.set(it.key(), *it);
				}
			const json::Value &ov = cj.get("overrides");
			for(unsigned m = 0; m < ov.size(); m++)
				if(ov.at(m).is_string() && decl.get(ov.at(m).as_string()).
						is_object())
					in.overrides.insert(ov.at(m).as_string());
			// [KIT_REPORT_1122] A scene's environment of before alpha.64 has
			// no own-param list: each param other than the default its own (an
			// inherited one holds the default), so it looks as it did
			if(t.environment && e.parent != 1 && !e.has_pos && e.kind.empty() &&
					decl.is_object()){
				ss_ made;
				for(json::Iterator it(decl); it; ++it){
					const json::Value &v = in.params.get(it.key()),
							&d = (*it).get("default");
					if(in.overrides.count(it.key()) || (v.is_number() &&
							d.is_number() ? v.as_number() == d.as_number() :
							v.stringify() == d.stringify()))
						continue;
					in.overrides.insert(it.key());
					made += (made.empty() ? "" : ", ")+it.key();
				}
				if(!made.empty()){
					log_i(MODULE, "Entity %s's %s: %s its own (set before its "
							"own-param list)", cs(itos(e.id)), cs(in.type), cs(made));
					m_upgraded++;
				}
			}
			const json::Value &ls = cj.get("links");
			for(unsigned m = 0; m < ls.size(); m++){
				Link l;
				l.output = jstr(ls.at(m), "output");
				l.to = (uint64_t)json::jint(ls.at(m), "to", 0);
				l.input = jstr(ls.at(m), "input");
				l.visible = ls.at(m).get("visible").is_boolean() &&
						ls.at(m).get("visible").as_boolean();
				// [KIT_SCENE_PACKAGES] by name (MAX_NAME as an entity's)
				l.name = jstr(ls.at(m), "to_name").substr(0, 64);
				if(!l.name.empty())
					l.to = 0;
				if(!t.outputs.count(l.output) && lenient){
					log_w(MODULE, "Entity %s: %s's link from %s dropped (no "
							"such output in its file)", cs(itos(e.id)), cs(in.type),
							cs(l.output.substr(0, 64)));
					continue;
				}
				if(!t.outputs.count(l.output)){
					why = "entity "+itos(e.id)+": "+in.type+
							" has no output "+l.output;
					return false;
				}
				in.links.push_back(l);
			}
			e.comps.push_back(in);
		}
		// [KIT_NO_WORLD_TYPES] A position it was given goes (an old save's, a
		// prefab's)
		if(no_position(e)){
			e.has_pos = false;
			e.pos[0] = e.pos[1] = e.pos[2] = e.yaw = e.pitch = e.roll = 0;
		}
		// [KIT_TEMPLATE_ROUGH_EDGES] The World has no position: one given
		// (a hand-written composition's) goes, said
		for(const Instance &in : e.comps)
			if(e.has_pos && e.kind.empty() && m_types[in.type].world){
				log_w(MODULE, "Entity %s's %s has a position: dropped (the World "
						"has none)", cs(itos(e.id)), cs(in.type));
				e.has_pos = false;
				e.pos[0] = e.pos[1] = e.pos[2] = e.yaw = e.pitch = e.roll = 0;
			}
		return true;
	}

	// [KIT_AGENT_VISUALS] Comments as kept: no control characters but
	// newlines and tabs ("\r\n" a newline)
	ss_ Module::clean_comments(const ss_ &s)
	{
		ss_ o;
		for(char c : s)
			if((unsigned char)c >= 32 ? c != 127 : c == '\n' || c == '\t')
				o += c;
		return o;
	}

	// At most n bytes, not cut inside a UTF-8 sequence
	ss_ Module::cut_utf8(const ss_ &s, size_t n)
	{
		if(s.size() <= n)
			return s;
		while(n > 0 && ((unsigned char)s[n] & 0xc0) == 0x80)
			n--;
		return s.substr(0, n);
	}

	json::Value Module::entity_json(const Entity &e)
	{
		json::Value j = json::object();
		j.set("id", (int64_t)e.id);
		j.set("parent", (int64_t)e.parent);
		j.set("name", e.name);
		if(!e.kind.empty())
			j.set("kind", e.kind);
		if(!e.prefab.is_undefined())
			j.set("prefab", e.prefab);
		if(!e.built.is_undefined())
			j.set("built", e.built);
		if(!e.comments.empty())
			j.set("comments", e.comments);
		if(e.has_pos){
			json::Value pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append(e.pos[k]);
			j.set("pos", std::move(pos));
			if(e.yaw != 0)
				j.set("yaw", e.yaw);
			if(e.pitch != 0)
				j.set("pitch", e.pitch);
			if(e.roll != 0)
				j.set("roll", e.roll);
		}
		json::Value comps = json::array();
		for(const Instance &in : e.comps){
			json::Value cj = json::object();
			cj.set("type", in.type);
			cj.set("version", in.version);
			cj.set("params", in.params);
			if(!in.old_params.is_undefined())
				cj.set("old_params", in.old_params);
			if(!in.overrides.empty()){
				json::Value ov = json::array();
				for(const ss_ &o : in.overrides)
					ov.append(o);
				cj.set("overrides", std::move(ov));
			}
			json::Value ls = json::array();
			for(const Link &l : in.links){
				json::Value lj = json::object();
				lj.set("output", l.output);
				if(l.name.empty())
					lj.set("to", (int64_t)l.to);
				else
					lj.set("to_name", l.name);
				lj.set("input", l.input);
				if(l.visible)
					lj.set("visible", true);
				ls.append(std::move(lj));
			}
			cj.set("links", std::move(ls));
			put_rest(cj, in.rest);
			comps.append(std::move(cj));
		}
		j.set("components", std::move(comps));
		put_rest(j, e.rest);
		return j;
	}

	// [KIT_API_1] A component's version in a file (a composition, a
	// prefab): its own; none, in a file of "kit" 1 or more 1 (Kit writes
	// each one's since), in one from before the type's current (Kit left
	// that out then); 0: the type's current, for entity_from_json()
	// [KIT_API_1] (4z37j (3) B) Kit's types bumped since files had a "kit"
	// level: the version a file from before left out (its writer did where
	// it was the type's then); 0 for the rest (today's is that one)
	// simplified: a bare type name read as Kit's
	int64_t Module::legacy_version(ss_ type)
	{
		static const sm_<ss_, int64_t> V = {{"kit/effect", 1},
				{"kit/symmetry", 1}, {"kit/spawn_rule", 1},
				{"kit/voxel_replace", 1}, {"kit/voxel_states", 1}};
		if(type.find('/') == ss_::npos)
			type = "kit/"+type;
		auto it = V.find(type);
		return it == V.end() ? 0 : it->second;
	}
	int64_t Module::file_version(const json::Value &file, const json::Value &c)
	{
		const json::Value &v = c.get("version");
		if(v.is_number())
			return (int64_t)v.as_number();
		return json::jint(file, "kit", 0) >= 1 ? 1 :
				legacy_version(jstr(c, "type"));
	}
	// The file's entities with file_version()'s, each component's
	json::Value Module::file_versions(const json::Value &file,
			const json::Value &es)
	{
		if(!es.is_array())
			return es;
		json::Value out = es.deepcopy();
		for(unsigned i = 0; i < out.size(); i++){
			if(!out.at(i).get("components").is_array())
				continue;
			json::Value &cs = out[i]["components"];
			for(unsigned k = 0; k < cs.size(); k++){
				const int64_t v = cs.at(k).is_object() ?
						file_version(file, cs.at(k)) : 0;
				if(v && cs.at(k).get("version").is_undefined())
					cs[k].set("version", v);
			}
		}
		return out;
	}

	// by: the Buildat that wrote it, if known (a template's meta.json's)
	bool Module::load_composition(const json::Value &c, ss_ &why, const ss_ &by)
	{
		why = interface::aitta::kit_level_refusal(c, by);
		if(!why.empty())
			return false;
		m_api = std::max<int64_t>(1, json::jint(c, "api", 1));
		m_comp_rest = rest_of(c, {"kit", "api", "entities", "next_id", "scene",
				"outside"});
		Entity root;
		root.id = 1;
		root.kind = "app";
		root.name = "app";
		m_entities[1] = root;
		scene_moved();
		const json::Value es = file_versions(c, c.get("entities"));
		m_pending_ids.clear();
		m_from_dig_zone.clear();
		for(unsigned i = 0; i < es.size(); i++)
			m_pending_ids.insert((uint64_t)json::jint(es.at(i), "id", 0));
		m_loading = true;
		for(unsigned i = 0; i < es.size(); i++){
			Entity e;
			const bool ok = entity_from_json(es.at(i), e, why);
			if(ok && e.kind == "player")
				why = "entity "+itos(e.id)+": a player is not an authored entity";
			else if(ok && m_entities.count(e.id))
				why = "entity "+itos(e.id)+" twice";
			if(!ok || e.kind == "player" || m_entities.count(e.id)){
				m_pending_ids.clear();
				m_loading = false;
				return false;
			}
			m_entities[e.id] = e;
			scene_moved();
		}
		m_pending_ids.clear();
		m_loading = false;
		m_next_id = std::max<uint64_t>((uint64_t)json::jint(c, "next_id", 2), 2);
		for(auto &p : m_entities){
			Entity &e = p.second;
			// [KIT_NESTING] under one that is there, a positioned one under
			// a scene or a positioned entity, no loop
			if(!nest_ok(e, why))
				return false;
			m_next_id = std::max(m_next_id, e.id + 1);
			if(e.kind == "scene" && !m_host.scenes.count(e.name) &&
					!make_scene(e.name, why))
				return false;
			if(e.has_pos && !scene_of(e)){
				why = "entity "+itos(e.id)+" has a position and no scene";
				return false;
			}
			for(Instance &in : e.comps)
				for(Link &l : in.links){
					// A dig zone's inputs, a region's now ([KIT] stage 4j)
					if(m_from_dig_zone.count(l.to))
						l.input = l.input == "on" ? "enable" : l.input == "off" ?
								"disable" : l.input == "dig" ? "dig_out" : l.input;
					if(l.name.empty() && !m_entities.count(l.to)){
						why = "entity "+itos(e.id)+": a link to "+itos(l.to)+
								", which is not there";
						return false;
					}
				}
		}
		return true;
	}

	void Module::home_put(Entity &e, const std::array<double, 6> &h)
	{
		for(int k = 0; k < 3; k++)
			e.pos[k] = h[k];
		e.yaw = h[3];
		e.pitch = h[4];
		e.roll = h[5];
	}

	// The composition: the authored entities, those play removed too.
	// world: [KIT_NESTING] each one's place and turn the world's (the
	// editors'), else its parent's frame's (the save's)
	json::Value Module::authored_json(bool world)
	{
		std::map<uint64_t, const Entity*> all;
		for(auto &p : m_entities)
			if(p.first != 1 && authored(p.second))
				all[p.first] = &p.second;
		for(auto &r : m_removed)
			all[r.first] = &r.second.e;
		json::Value c = json::object();
		// [KIT_API_1] its format and the game's level
		c.set("kit", (int64_t)interface::aitta::KIT_FORMAT);
		c.set("api", m_api);
		json::Value es = json::array();
		for(auto &p : all){
			// What play moved (c:move, a vehicle) at its place before:
			// the round's place is never the composition's
			// simplified: one under a moved one is placed (world) in the
			// moved one's frame
			// (a copy only for one moved: a deep copy of each was half the
			// time)
			auto h = m_seat_home.find(p.first);
			if(h == m_seat_home.end()){
				es.append(world ? world_row(*p.second) : entity_json(*p.second));
				continue;
			}
			Entity e = *p.second;
			home_put(e, h->second);
			es.append(world ? world_row(e) : entity_json(e));
		}
		c.set("entities", std::move(es));
		c.set("next_id", (int64_t)m_next_id);
		put_rest(c, m_comp_rest);
		return c;
	}

	// {"<id>": [{"type", "state", "disabled", "timers": [{"name",
	//  "player", "s", "by"}] (before stage 7b: "timer": s, "timer_by"),
	//  "inside": [id...]}, ...]}, and ([KIT] stage 4d) unless it is for the
	// start, the round's entities: "made": [{"entity", "origin", "by",
	// "maker": [id, comp]}], "removed": [{"entity", "origin", "by"}], the
	// players {name: {"id", "aside"}} and "next_id"
	json::Value Module::runtime_json(bool for_start)
	{
		json::Value r = json::object();
		const int64_t now = now_us();
		json::Value made = json::array();
		for(auto &p : m_entities){
			if(p.second.comps.empty() || (for_start && !authored(p.second)) ||
					p.second.guest)
				continue;
			json::Value a = json::array();
			for(const Instance &in : p.second.comps){
				json::Value j = json::object();
				j.set("type", in.type);
				j.set("state", in.state);
				// [CRAG_BEST_RESET] never the start's
				// ([KIT_PIECES] nor what is secret: the start is the builders')
				const Type &ty = m_types[in.type];
				if(for_start && (!ty.kept.empty() || !ty.secret.empty())){
					json::Value st = json::object();
					for(json::Iterator it(in.state); it; ++it)
						if(!ty.kept.count(it.key()) && !ty.secret.count(it.key()))
							st.set(it.key(), *it);
					j.set("state", st);
				}
				if(!in.disabled.empty())
					j.set("disabled", in.disabled);
				if(!in.timers.empty()){
					json::Value ts = json::array();
					for(const Instance::Timer &t : in.timers){
						json::Value tj = json::object();
						tj.set("name", t.name);
						if(!t.player.empty())
							tj.set("player", t.player);
						tj.set("s", std::max<int64_t>(0, t.due_us - now) / 1e6);
						tj.set("by", t.by);
						ts.append(tj);
					}
					j.set("timers", ts);
				}
				if(!in.inside.empty() && !for_start){
					json::Value ins = json::array();
					for(const ss_ &x : in.inside)
						ins.append(x);
					j.set("inside", ins);
				}
				a.append(j);
			}
			r.set(itos(p.first), a);
			if(p.second.made){
				json::Value m = json::object(), mk = json::array();
				m.set("entity", entity_json(p.second));
				m.set("origin", ss_(1, p.second.made));
				m.set("by", p.second.made_by);
				mk.append((int64_t)p.second.maker);
				mk.append((int64_t)p.second.maker_comp);
				m.set("maker", mk);
				made.append(m);
			}
		}
		if(for_start)
			return r;
		for(unsigned i = 0; i < m_raw_made.size(); i++)
			made.append(m_raw_made.at(i));
		json::Value removed = json::array();
		for(auto &rm : m_removed){
			json::Value m = json::object();
			m.set("entity", entity_json(rm.second.e));
			m.set("origin", ss_(1, rm.second.origin));
			m.set("by", rm.second.by);
			removed.append(m);
		}
		json::Value players = json::object();
		for(auto &p : m_players){
			auto e = m_entities.find(p.second);
			if(e != m_entities.end() && e->second.guest)
				continue;
			json::Value j = json::object();
			j.set("id", (int64_t)p.second);
			if(m_aside.get(p.first).is_object())
				j.set("aside", m_aside.get(p.first));
			if(!m_active && m_spots.get(p.first).is_object())
				j.set("spot", m_spots.get(p.first));
			players.set(p.first, j);
		}
		r.set("made", made);
		r.set("removed", removed);
		r.set("players", players);
		r.set("next_id", (int64_t)m_next_id);
		// (a body's id is never handed out again: per_player state is keyed
		// by it)
		r.set("next_player", (int64_t)m_next_player);
		return r;
	}

	// An instance's runtime from a runtime row's entry for it
	void Module::runtime_from(Instance &in, const json::Value &s)
	{
		const json::Value &st = s.get("state");
		if(st.is_object())
			for(json::Iterator it(st); it; ++it)
				in.state.set(it.key(), *it);
		in.disabled = jstr(s, "disabled");
		const int64_t now = now_us();
		in.timers.clear();
		const json::Value &t = s.get("timer");
		if(t.is_number() && t.as_number() >= 0){
			Instance::Timer tm;
			tm.due_us = now + (int64_t)(t.as_number() * 1e6);
			tm.by = jstr(s, "timer_by");
			in.timers.push_back(tm);
		}
		const json::Value &ts = s.get("timers");
		for(unsigned i = 0; i < ts.size() && in.timers.size() < MAX_TIMERS;
				i++){
			const json::Value &tj = ts.at(i);
			const json::Value &left = tj.get("s");
			if(!tj.is_object() || !left.is_number() || left.as_number() < 0)
				continue;
			Instance::Timer tm;
			tm.name = jstr(tj, "name");
			tm.player = jstr(tj, "player");
			tm.due_us = now + (int64_t)(left.as_number() * 1e6);
			tm.by = jstr(tj, "by");
			in.timers.push_back(tm);
		}
		in.inside.clear();
		const json::Value &ins = s.get("inside");
		for(unsigned i = 0; i < ins.size(); i++)
			if(ins.at(i).is_string())
				in.inside.insert(ins.at(i).as_string());
	}

	void Module::on_shutdown()
	{
		// [KIT_SERVER_PUBLISH]
		if(m_pub_save)
			storage::access(m_server, [&](storage::Interface *i){
				i->close(m_pub_save);
			});
		m_pub_save = nullptr;
		// [KIT_AGENT_OPEN_GAME] for the next instance (its init())
		if(m_switching)
			m_server->tmp_store_data("kit:switching", "1"+m_switched_from);
		if(!m_hosted)
			return;
		// [KIT_PLAYTEST_REC] the recordings so far (a stop leaves them
		// without an end row)
		for(auto &r : m_recs)
			rec_flush(r.second);
		size_t n = 0;
		// [KIT_PLAYER_PERSIST] where the players still here are
		for(auto &p : m_peers)
			keep_spot(p.first);
		auto save = [&](){
			n += m_runtime_dirty + m_authored_dirty + m_marks_dirty.size();
			save_runtime();
			save_authored(true);
			save_marks();
		};
		save();
		sv_<uint64_t> ids;
		for(auto &s : m_sessions)
			ids.push_back(s.first);
		for(uint64_t id : ids){
			SessionScope sc(*this, id);
			save();
		}
		if(n)
			log_i(MODULE, "Kit: saved at the stop: %zu rows changed since the"
					" last tick (the runtime, the composition, marks)", n);
	}

	void Module::save_authored(bool now)
	{
		const int64_t t = interface::os::time_us();
		if(!m_store || !m_authored_dirty || (!now && t - m_authored_at <
				AUTHORED_SAVE_US))
			return;
		m_store->set("authored", authored_json().stringify());
		m_authored_dirty = false;
		m_authored_at = t;
	}

	void Module::save_runtime()
	{
		if(!m_store || !m_runtime_dirty)
			return;
		m_store->set("runtime", runtime_json().stringify());
		m_runtime_dirty = false;
		log_v(MODULE, "Runtime state saved");
	}
// vim: set noet ts=4 sw=4:
