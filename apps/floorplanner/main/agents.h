// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// The [FP_MCP] agents, included by main.cpp inside the Module struct
// ([FILE_SPLITS_1203]: moved out as it was).

	// ---- [FP_MCP] **Agents**: a user's own agentic tool works on the
	// plans their account may open, through MCP (POST /api/v1/mcp,
	// accounts/mcp.h, Kit's endpoint's plumbing), by an agent token of
	// theirs (My account, Connect an agent...) or a sign-in's (OAuth,
	// accounts/oauth.h). A plan's role decides, as for the user: a viewer's
	// agent reads, an editor's edits; the Host's reach to every plan only
	// with an admin token. An agent's edit goes through what a client's
	// does (on_batch()'s checks, apply()) and is shown at once to those in
	// the plan, said in its chat as the agent's. What the client derives
	// (the electrical design's conductors, groups, warnings and listing,
	// the rooms' areas) and its pictures come from the server's camera
	// (accounts/mcp.h), a client of the server's own running this app's
	// client Lua: started at an agent's first get_view or get_derived,
	// stopped unused for BUILDAT_CAMERA_IDLE_S (180), a viewer of the
	// plan it is put in, unseen by the people there.
	// simplified: the camera always, never a user's own client: a user's
	// window is never moved or redrawn for an agent; the cost is the
	// camera's start, some 5 to 20 s, at an agent's first picture
	accounts::mcp::Endpoint m_mcp;
	accounts::mcp::Waits m_mcp_waits;
	accounts::mcp::Camera m_cam = accounts::mcp::Camera(MODULE);
	// The camera's work, one at a time: an agent's call, by its wait's key
	struct CamJob
	{
		size_t key = 0;
		ss_ plan;
		json::Value q;
		bool sent = false;
		int64_t since = 0;
	};
	std::deque<CamJob> m_jobs;
	size_t m_next_job = 1;
	float m_cam_timer = 0;
	// [FP_MCP] An agent's own edits, to undo: each entity it changed as it
	// was and as the edit left it, by "<account>\n<token>\n<plan>", the last
	// 50; an account's at most AGENT_UNDO_BYTES (as stored), its newest edit
	// kept whatever its size. A token revoked or banned, its undo goes.
	struct AgentStep
	{
		int32_t id = 0;
		bool had = false, has = false;
		Entity before, after;
	};
	std::map<ss_, std::deque<sv_<AgentStep>>> m_agent_undo;
	// An account's agents' op_budget, by name: those below OPS_BURST
	std::map<ss_, double> m_agent_ops;

	static bool same_ent(const Entity &a, const Entity &b)
	{
		return a.type == b.type && a.ints == b.ints && a.strs == b.strs &&
				a.lists == b.lists;
	}

	static json::Value ent_json(const Entity &e)
	{
		json::Value o = json::object(), ints = json::object(),
				strs = json::object(), lists = json::object();
		o.set("id", (int64_t)e.id);
		o.set("type", e.type);
		for(auto &p : e.ints)
			ints.set(p.first, (int64_t)p.second);
		o.set("ints", ints);
		for(auto &p : e.strs)
			strs.set(p.first, p.second);
		if(!e.strs.empty())
			o.set("strs", strs);
		for(auto &p : e.lists){
			json::Value a = json::array();
			for(int32_t v : p.second)
				a.append((int64_t)v);
			lists.set(p.first, a);
		}
		if(!e.lists.empty())
			o.set("lists", lists);
		return o;
	}

	// The schema as the agent reads it: per type, ints {name: [min, max,
	// default, the type it refers to or null]}, strs {name: default},
	// lists {name: the type its ids are of, or null for plain numbers}
	static json::Value schema_json()
	{
		json::Value out = json::object();
		for(const TypeSchema &s : SCHEMA){
			json::Value t = json::object(), ints = json::object(),
					strs = json::object(), lists = json::object();
			for(const IntField &f : s.ints){
				json::Value a = json::array();
				a.append((int64_t)f.min);
				a.append((int64_t)f.max);
				a.append((int64_t)f.def);
				a.append(f.ref ? json::Value(f.ref) : json::null());
				ints.set(f.name, a);
			}
			for(const StrField &f : s.strs)
				strs.set(f.name, f.def);
			for(const ListField &f : s.lists)
				lists.set(f.name, f.ref ? json::Value(f.ref) : json::null());
			t.set("ints", ints);
			t.set("strs", strs);
			t.set("lists", lists);
			if(s.singleton)
				t.set("singleton", true);
			out.set(s.type, t);
		}
		return out;
	}

	// An entity's layout (its floor): its own, its node's, its box's; 0
	// for what is of the whole plan
	static int32_t layout_of(Plan &plan, const Entity &e)
	{
		auto ref = [&](int32_t id) -> const Entity* {
			auto it = plan.m_ents.find(id);
			return it == plan.m_ents.end() ? nullptr : &it->second;
		};
		auto in = [&](const Entity *x, const char *k) -> int32_t {
			if(!x)
				return 0;
			auto it = x->ints.find(k);
			return it == x->ints.end() ? 0 : it->second;
		};
		// (a wall's node a, a run's box a)
		if(e.type == "wall" || e.type == "erun")
			return in(ref(in(&e, "a")), "layout");
		if(e.type == "room"){
			auto l = e.lists.find("nodes");
			return l == e.lists.end() || l->second.empty() ? 0 :
					in(ref(l->second[0]), "layout");
		}
		if(e.type == "layout")
			return e.id;
		return in(&e, "layout");
	}

	// The plan an agent named, with its role there: nullptr and why not.
	// The same answer for a plan there is none of and one not open to it.
	Plan* agent_plan(const accounts::Interface::AgentToken &at,
			const json::Value &args, ss_ &role, ss_ &why)
	{
		const ss_ name = json::jstr(args, "plan");
		const bool exists = valid_plan_name(name) && plan_exists(name);
		// The Host's reach to every plan only by an admin token
		role = exists ? role_in(plan_meta(name), at.name,
				at.scope == "admin") : "";
		if(role.empty()){
			why = "No plan \""+name.substr(0, 40)+"\" open to "+at.name+
					" (list_plans lists them)";
			return nullptr;
		}
		Plan *plan = open_plan(name, false);
		if(!plan)
			why = "Could not open the plan "+name;
		return plan;
	}

	// ops in the client's own format: [{op, ent: {id, type, ints, strs,
	// lists}}]; "" or why not
	static ss_ parse_ops(const json::Value &a, sv_<Op> &ops)
	{
		if(!a.is_array() || a.size() == 0)
			return "ops: a list of {op, ent} (create, set or delete)";
		if(a.size() > MAX_OPS_PER_BATCH)
			return "Too many operations in one batch (2000 at most)";
		for(unsigned i = 0; i < a.size(); i++){
			const json::Value &o = a.at(i), &e = o.get("ent");
			const ss_ at = "ops["+itos(i)+"]";
			const ss_ k = json::jstr(o, "op");
			Op op;
			op.op = k == "create" ? 0 : k == "set" ? 1 : k == "delete" ? 2 : 9;
			if(op.op == 9)
				return at+".op: create, set or delete";
			if(!e.is_object() || !e.get("id").is_number())
				return at+".ent: an object with an id (a new one's negative)";
			const int64_t id = json::jint(e, "id");
			if(id < INT32_MIN || id > INT32_MAX)
				return at+".ent.id out of range";
			op.ent.id = (int32_t)id;
			op.ent.type = json::jstr(e, "type");
			if(op.op == 0 && op.ent.type.empty())
				return at+".ent.type: what a new one is (get_plan's schema)";
			const json::Value &ints = e.get("ints"), &strs = e.get("strs"),
					&lists = e.get("lists");
			if((!ints.is_undefined() && !ints.is_object()) ||
					(!strs.is_undefined() && !strs.is_object()) ||
					(!lists.is_undefined() && !lists.is_object()))
				return at+".ent: ints, strs and lists are objects";
			if(ints.is_object())
				for(json::Iterator it(ints); it; ++it){
					// (past int64's range jint() gives the default: refused)
					const int64_t v = json::jint(ints, it.ckey(), INT64_MAX);
					if(!(*it).is_number() || v < INT32_MIN || v > INT32_MAX)
						return at+".ent.ints."+it.key()+": a whole number";
					op.ent.ints[it.key()] = (int32_t)v;
				}
			if(strs.is_object())
				for(json::Iterator it(strs); it; ++it){
					if(!(*it).is_string())
						return at+".ent.strs."+it.key()+": a text";
					op.ent.strs[it.key()] = (*it).as_string();
				}
			if(lists.is_object())
				for(json::Iterator it(lists); it; ++it){
					const json::Value &l = *it;
					if(!l.is_array())
						return at+".ent.lists."+it.key()+": a list of numbers";
					sv_<int32_t> &out = op.ent.lists[it.key()];
					for(unsigned j = 0; j < l.size(); j++){
						if(!l.at(j).is_number())
							return at+".ent.lists."+it.key()+": a list of numbers";
						// (a NaN out too: its cast is undefined)
						const double d = l.at(j).as_number();
						if(!(d >= INT32_MIN && d <= INT32_MAX))
							return at+".ent.lists."+it.key()+" out of range";
						out.push_back((int32_t)d);
					}
				}
			ops.push_back(op);
		}
		return "";
	}

	// An agent's batch, through what on_batch() checks but the editing
	// switch (an agent has no window to switch in): "" or why not. only (an
	// undo's): the entities it may change, the edit's own; one more (a wall
	// someone drew since on the agent's node, which its delete would take)
	// and nothing is changed
	ss_ agent_apply(Plan &plan, const ss_ &who, const sv_<Op> &ops,
			std::map<int32_t, int32_t> &placeholders, sv_<AgentStep> *steps,
			const set_<int32_t> *only = nullptr)
	{
		ss_ why;
		if(ops.size() > MAX_OPS_PER_BATCH)
			return "Too many operations in one batch";
		if(!(why = locked_by_other(plan, ops, 0)).empty() ||
				!(why = grows_past_limit(plan, ops, 0)).empty())
			return why;
		set_<int32_t> changed, deleted;
		Plan::Journal before;
		why = plan.apply(ops, placeholders, changed, deleted, &before, only);
		if(!why.empty())
			return why;
		const ss_ made = after_edit(plan, -1, 0, who, ops, changed, deleted);
		log_i(MODULE, "An %s by %s's agent: %zu ops%s", steps ? "edit" :
				"undo", cs(who), ops.size(), cs(made));
		send_to_plan(plan.m_name, "fp:chat", pack("*** "+who+"'s agent "+
				(steps ? "edited (" : "undid (")+itos(ops.size())+
				(ops.size() == 1 ? " change)" : " changes)")));
		if(!steps)
			return "";
		set_<int32_t> all = changed;
		all.insert(deleted.begin(), deleted.end());
		for(int32_t id : all){
			AgentStep s;
			s.id = id;
			auto b = before.find(id);
			auto a = plan.m_ents.find(id);
			s.had = b != before.end() && b->second.first;
			s.has = a != plan.m_ents.end();
			if(s.had)
				s.before = b->second.second;
			if(s.has)
				s.after = a->second;
			if(s.had || s.has)
				steps->push_back(s);
		}
		return "";
	}

	// The agent's tools: name, what it is (the agent's documentation) and
	// its input's JSON schema
	struct FpTool { const char *name, *about, *schema; };
	static const sv_<FpTool>& fp_tools()
	{
		static const sv_<FpTool> t = {
			{"list_plans",
				"The floor plans your account may open: name, owner, your role "
				"(owner, admin, editor or viewer: an editor's, owner's or admin's "
				"agent edits, a viewer's reads), how many people are in each "
				"now, when it was last edited (unix seconds, 0 not known) and "
				"whether your account starred it as a favourite. Every other "
				"tool takes one of these names as `plan`.",
				R"({"type": "object", "properties": {}})"},
			{"get_plan",
				"A plan's entities as JSON: {plan, role, can_edit, entities: [{id, "
				"type, ints: {...}, strs: {...}, lists: {...}}], schema?}. "
				"Units: millimetres for every length and coordinate (x to the "
				"right and z up the plan view, which is north unless settings."
				"north turns it; y up); angles in millidegrees "
				"(yaw 0-359999, clockwise seen from above) unless the schema says "
				"otherwise. Types: settings (one: ceiling height, the plan "
				"view's cut, the Electrical view's el_* look; the operating "
				"conditions hv_*: hv_climate 0-3 Finnish zones I-IV, 4 Riga, 5 "
				"Warsaw, 6 Budapest, 7 Athens (its 12 monthly means in "
				"get_derived), hv_design_t and hv_indoor in tenths of a degree "
				"C, hv_people, hv_moisture g/h for the house, hv_air hundredths "
				"of 1/h, hv_recovery %, hv_q50 tenths of m3/(h m2), hv_b_crawl "
				"and hv_b_attic hundredths; en_psi_corner, _roof, _mid, "
				"_ground, _crawl, _open the thermal bridges' psi in thousandths "
				"of W/(m K) (an outer corner, the outer wall at a ceiling to "
				"the outside, at a floor between storeys, on ground, over a "
				"crawl space, round a window or door); qt_waste the material "
				"quantities' waste %), layout (a floor or "
				"a building: its own coordinates moved by x, y, z and turned by "
				"yaw; nodes, instances, boxes and pictures are a layout's, in its "
				"coordinates; its strs.group is the building; ground_nn, "
				"ground_pn, ground_pp, ground_np the ground's absolute Y at "
				"the building's box's corners -X-Z, +X-Z, +X+Z, -X+Z and "
				"foundation_drop the foundation's top that many mm below the "
				"lowest floor (the outer walls' outside faces down to it); "
				"the corners are the building's lowest floor's with a "
				"corner off 0 (else its lowest floor's), foundation_drop the "
				"lowest floor's with it off 0 (the editor sets it on the "
				"lowest floor); set them there, the other floors' 0), node (a corner: x, z), wall (between nodes a and "
				"b: thickness, justify, height 0 = full, materials; "
				"skirt_none_left/right and mould_none_left/right 1: no skirting "
				"or moulding on that face, mat_skirt_left/right and mat_mould_left/right a "
				"face's own, 0 its room's, skirt_trim_left/right and "
				"mould_trim_left/right a face's own trim, kind 12 below, 0 its "
				"room's; structure: a wall type, kind 10 below, "
				"0 undefined; with one the wall is the type's thickness, its own "
				"thickness kept for when it is undefined again; structure_flip 1: "
				"the type's inner (A) side on the wall's right of a->b, 0 its "
				"left; a framed type's studs from the wall's a end, frame_end "
				"0, or its b end, 1, their c/c grid moved frame_off mm from "
				"that end, a double framing's second row (side B's) frame_off2 "
				"mm further, 0 half the c/c; frame_inset_a and frame_inset_b put "
				"the framing's ends (its end studs' outer faces, plates and the "
				"grid's start) that many mm in from the wall's a and b nodes, "
				"negative out past them, 0 automatic (the core's end as the "
				"joins leave it); two that leave no room for the two end studs "
				"give the wall no framing; a double framing's end studs span "
				"the core), room (skirt_h, skirt_d, mat_skirt: a "
				"skirting board along its walls' faces, mould_h, mould_d, "
				"mat_mould: a moulding under its ceiling; skirt_trim, "
				"mould_trim: their cross-sections, trims (kind 12 below; 0 a "
				"box h x d): with a trim h and d unused, its outline their "
				"size; trim 0 and h 0: none; the material a face's own, the "
				"trim's, the room's; floor_type "
				"and ceiling_type: slab types, kind 11 below, 0 undefined; "
				"hv_heat 0 the plan's temperature, 1 its own hv_temp (tenths of "
				"a degree C), 2 unheated; hv_moist g/h and hv_flow l/s, -1 its "
				"share of the house's (the house's less the rooms' own, by "
				"floor area / volume); hv_guard: heated enough to keep RH "
				"under that %, 0 off; joist_dir: its ceiling type's framing's "
				"joists along x, 0, or z, 1, their c/c grid moved joist_off mm "
				"from the room's -z or -x edge; lists."
				"nodes, 3 or more, counter-clockwise; strs.name), definition (a "
				"shape: kind 0 box (round 0 a box, 1 a cylinder: upright, its "
				"footprint an ellipse w by d, h high; 2 a sphere: an ellipsoid "
				"w by h by d), 1 voxel volume, 2 opening, 3 door, 4 window, "
				"6 stairs (5 was the retired switch), 7 profile (an outline in "
				"lists.pts, x, y pairs in mm, 3 to 200 points, in its own frame: "
				"x across, y up from its instance's origin, x within -100 to 100 "
				"m and y within -20 to 20 m, at most 100 m wide and 20 m high; "
				"refused when it crosses itself or has no area; extruded d "
				"along its z about 0; w and h follow it), 8 curtain (a cloth "
				"hung across w, h high, folded d deep peak to peak in folds "
				"wave mm long; stack: each side's width slid open, 0 15 % of "
				"w; tie: the tie-back's height from its bottom, 0 a third of "
				"h; a fabric entry's mat, a glass entry's is sheer), 9 furniture "
				"(schematic boxes filling w, h, d by piece: 0 sofa, 1 table, 2 "
				"chair, 3 bed, 4 wardrobe, 5 shelf, 6 desk, 7 kitchen counter, "
				"8 WC, 9 bath; its back at -z; or strs.model, a model file of "
				"the plan's that the editor's Import model... made of a GLB, "
				"stretched to w, h, d, with ints.licence 0 the uploader's "
				"right, 1 CC0, 2 CC-BY by strs.author), 10 wall type (a "
				"wall's structure, never placed: strs.name; core 0 timber "
				"framed, 1 steel framed, 2 brick, 3 logs, core_w its width mm; "
				"framed: studs stud_w (across the wall, at most core_w; under "
				"it: double framing) x stud_h at cc mm, insul between them 0 "
				"none, 1 mineral wool, 2 cellulose, 3 EPS, 4 XPS, 5 closed cell "
				"spray foam, 6 open cell spray foam, 7 sawdust; steel: steel_t the studs' "
				"sheet in micrometres; brick: brick 0 clay brick, 1 lightweight "
				"AAC block, 2 sand-lime brick, 3 concrete block, core_cavity mm "
				"in its middle (0 solid, under core_w) filled with insul; "
				"lists.layers: 6 ints a layer, side (0 inner or A, 1 outer or "
				"B), kind (0 extra framing; 1 wood fibre board; 2 PE sheet; 3 "
				"plasterboard; 4 wood paneling; 5 log beams; 6 boards; 7 "
				"building paper; 8 corrugated cardboard; 9 sawdust; 10 "
				"cellulose; 11 gravel; 12 XPS; 13 concrete; 14 screed; 15 "
				"tiles; 16 waterproofing sheet; 17 OSB), thickness in micrometres, "
				"then for the framed kinds (0, 5) insul (the fill), its studs' "
				"or beams' cc and width mm (their depth the thickness), for "
				"the others 0, then the sheets' (1, 2, 7, 16) sd in mm (0 the "
				"kind's typical) else 0, then a slab type's heating in it (0 "
				"none, 1 electric cable, 2 water pipe; one layer at most) else "
				"0; each side's layers from the core outward; 32 at most, 2000 "
				"mm in all; a wall type with walls on it stays one), 11 slab "
				"type (a room's floor or ceiling, never placed: strs.name; "
				"lists.layers as a wall type's, all side 0, bottom up, no "
				"core; beyond: what is on its far side, 0 ground, 1 crawl "
				"space, 2 cold attic, 3 roof directly, 4 heated room, 5 "
				"unheated room; heat_t its heating layer's temperature C), 12 "
				"trim (a skirting's, a moulding's or a casing's cross-section, "
				"never placed: strs.name, mat (0: its room's or opening's), "
				"lists.pts an outline as a profile's (but at most 1000 mm in x "
				"and in y, within 1000 of 0, 0), x out from the face it is "
				"on, y along the face away from the edge it starts at: the "
				"floor, the ceiling, the opening; swept along it, mitred at "
				"corners; a new plan has five); "
				"w, h, d; "
				"a door's or a window's mat is its frame (a window's sashes "
				"too), a door's mat_leaf its leaf, "
				"mat_leaf_back the leaf's back (0 as mat_leaf), mat_trim and "
				"mat_trim_back the trim's front and back (0: its trim's mat "
				"when it has a trim with one, trim_out_prof's for a window's "
				"back, else as mat), the front "
				"the face the leaf swings to), "
				"a door's and a window's u_value its U in hundredths of W/(m2 "
				"K), a window's g_value its glazing's perpendicular g in hundredths, "
				"a door's and a window's install_gap the wall framing's rough "
				"opening this many mm off its frame (w x h) at the sides, above "
				"and under a window (default 10, 0 tight); a door's and a "
				"window's trim_prof (the trim, a window's room side's) and a "
				"window's trim_out_prof (its outer trim): trims, kind 12, "
				"swept round the opening mitred at 45 (0: boxes trim x "
				"trim_depth, trim_out x trim_out_depth); "
				"instance (a "
				"definition placed: x, "
				"z, yaw, offset from the floor; in a wall with host = the wall "
				"id, along = from its a end, sill; a lamp is a box, a profile, "
				"furniture, a curtain or voxels of a lamp material; a curtain's "
				"drape 0 closed, 1 slid open, 2 tied back), palette (a material: kind 4 is a lamp, 5 glass (frost 0-100: "
				"% of its object group's lit lamps' own glow it glows), 8 "
				"fabric; kind 11 an "
				"image, its picture strs.image (a file in the plan, \"\" none "
				"yet; pictures are chosen by a person in the planner, an agent "
				"may set one an entry of the plan already has), img_w x img_h "
				"its pixels, scale a tile's width in mm, offset_x and offset_y "
				"mm; 16 image entries a plan at most), ebox (an "
				"electrical box: on a wall's side 0 left / 1 right of a->b at "
				"along and height, or wall 0 off the walls at x, z, place 0 on "
				"the ceiling, 1 in the attic, 2 in the crawl space; role 0 "
				"junction, 1 switch, 2 outlet, 3 device, 4 ceiling, 5 equipment, "
				"6 board, 7 thermostat, 8 cabinet, 9 wall lamp (a ceiling box on "
				"a wall), 10 sensor (its sensor 0 temperature, 1 humidity, 2 "
				"presence, 3 door contact, 4 other; its signal 0 bus, 1 "
				"resistive (NTC, 2 wires), 2 4-20 mA (2 wires), 3 voltage "
				"(GND, 24V and count outputs); a bus sensor on a sensor bus "
				"circuit, another on a sensor circuit of its own to the "
				"cabinet; fed by a power circuit and/or a data circuit's RJ45 "
				"end too, or a data circuit passing through it as through a "
				"junction box); "
				"a ceiling or wall lamp box's lamp_sym its symbol, 0 "
				"the lamp point (valopiste), 1 the lamp (valaisin, seinävalaisin "
				"on a wall); an outlet's outlet 0 Schuko, 1 RJ45, 2 3-phase (5-pin, "
				"count 1) and count its sockets 1..8; an equipment box's "
				"strs.code up to 2 characters drawn in its symbol (\"PK\"); "
				"a cabinet's mains 1: mains powered, a 1-phase load as a Schuko "
				"outlet (PE, N, L to it; a cabinet's only) on one power circuit "
				"with a run to it: lists.supply [circuit id], empty the "
				"lowest-numbered (get_derived's box supply says which; a "
				"board's lists.supply is the circuit feeding it, empty a peer "
				"board); "
				"lists.controls1..24: the "
				"loads each switch gang controls; strs.signals: each output's "
				"kept signal name for the wires' labels between commas "
				"(\"M1,K3\"; empty: automatic A, B, ...; up to 8 characters, "
				"no parentheses, \"*\" or spaces; the same on every output of a "
				"control group); strs.label: what is written in the box "
				"(\"K1\"), drawn \"<circuits>-<label>\" (\"5-K1\"); "
				"a load's box's (ceiling, wall lamp, device, equipment, an "
				"outlet with outlet 0 or 2) "
				"lists.lamps: "
				"its lamp instances, which a switch box controlling it turns on "
				"and off in walking mode, with or without circuits and runs; "
				"unchecked 1: out of the cavity and circuit rules and warnings; "
				"a flush box's install_w, install_h, install_d: its hole along "
				"the wall (a ceiling box's x), up (z) and in from the face, mm, "
				"0 70, 70, 47, warned of on a stud or joist or deeper than the "
				"cavity behind its face, unless unchecked_mech 1 (an "
				"on-stud or on-joist install: those warnings only); "
				"size_w/h/d its look), "
				"circuit (of a board: number, "
				"kind 0 power 1 data 2 sensor, cond bits PE 1 N 2 L1 4 L2 8 L3 16, fuse A, "
				"section 1 1.5 mm2 2 2.5 3 6.0 4 CAT5E (data's), a sensor "
				"circuit's cable 4 CAT5E 5 J-Y(St)Y 2x2x0.8 6 alarm "
				"4x0.22+2x0.5, 7 8 9 300/500 V instrumentation 1x2 2x2 4x2 "
				"x0.75, 10 11 12 the same screened, 13 KNX bus cable (beside "
				"mains in a conduit only 7-13, in a junction box only 7-12, "
				"else warned; an erun's own cable 0 or 4-13 on a sensor run, "
				"0 or 4 on a data run, refused when set or the kind changed); "
				"strs.wires a sensor "
				"bus's conductors, empty "
				"GND,24V,RS485A,RS485B; a sensor circuit's runs a tree through "
				"junction, sensor, RJ45 and thermostat boxes from an automation "
				"cabinet or its board, a point-to-point one's far end there or "
				"at a thermostat), erun (a run of a circuit "
				"from box a to box b through lists.pts x, z pairs; route 0 wall "
				"cavity, 1 floor, 2 ceiling, 3 on a wall, 4 on the ceiling; "
				"unchecked 1: out of the route and circuit rules and warnings), "
				"image (a traced picture), viewport (a saved camera), objgroup "
				"(objects that move as one in the editor: lists.members, two or "
				"more instances not in a wall, of one layout, each in one group "
				"at most; create one to group, delete it to ungroup, its members "
				"stay; a member set alone on another layout or into a wall is "
				"refused: move the whole group, or ungroup it first). Filters: "
				"types (a list of type names), layout (a layout's id: its "
				"entities and those of the whole plan), ids. schema: true adds "
				"every type's fields: ints {name: [min, max, default, the type "
				"it refers to or null]}, strs {name: default}, lists {name: the "
				"type of its ids or null}; ask for it once before editing.",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"types": {"type": "array", "items": {"type": "string"}},
				"layout": {"type": "integer"}, "ids": {"type": "array", "items":
				{"type": "integer"}}, "schema": {"type": "boolean"}},
				"required": ["plan"]})"},
			{"edit",
				"Changes a plan: one batch of ops, all or nothing, checked as a "
				"user's own edit is (the fields' ranges, references, what a "
				"delete takes with it, locks of things someone is dragging, the "
				"owner's limits). Each op is {op: \"create\" | \"set\" | "
				"\"delete\", ent: {id, type, ints, strs, lists}}: create takes a "
				"new negative id (-1, -2, ...) other ops of the batch may refer "
				"to, its type, and the fields it does not want at their default "
				"(a node, instance, ebox or image needs ints.layout, a layout's "
				"id); set takes the id and only the fields it changes (a list is "
				"replaced whole); delete takes the id (a wall's delete takes the "
				"doors in it; a node's its walls; a box's its runs; an "
				"instance's its objgroup when one is left). Refused, "
				"nothing changes and the answer says why. Done, it says the new "
				"entities' ids by their negative ones, and those in the plan "
				"see it at once. Example: a 4 x 3 m room on layout 5: four nodes "
				"{op: \"create\", ent: {id: -1, type: \"node\", ints: {layout: 5, "
				"x: 0, z: 0}}} ... -4, four walls {op: \"create\", ent: {id: -5, "
				"type: \"wall\", ints: {a: -1, b: -2}}} ..., and {op: \"create\", "
				"ent: {id: -9, type: \"room\", strs: {name: \"Kitchen\"}, lists: "
				"{nodes: [-1, -2, -3, -4]}}}. An outlet box on wall 12, 500 mm "
				"from its a end: {op: \"create\", ent: {id: -1, type: \"ebox\", "
				"ints: {layout: 5, wall: 12, along: 500, height: 300, role: 2}}}; "
				"a circuit of board 30: {type: \"circuit\", ints: {board: 30, "
				"number: 3, fuse: 16, section: 2}}; a run: {type: \"erun\", ints: "
				"{circuit: -2, a: 30, b: -1, route: 0}}.",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"ops": {"type": "array", "items": {"type": "object"}}},
				"required": ["plan", "ops"]})"},
			{"undo",
				"Undoes this token's last edit in the plan (up to 50 back), if "
				"nothing it changed has been changed since by anyone and it "
				"would take nothing else with it (a wall drawn since on a node "
				"it made); refused otherwise, and then nothing changes.",
				R"({"type": "object", "properties": {"plan": {"type": "string"}},
				"required": ["plan"]})"},
			{"get_derived",
				"What the planner derives from a plan, as its own window shows "
				"it (the same code, run by the server's camera, a client of the "
				"server's own; its first call after a while starts it, 5 to 20 s, "
				"and may answer \"call again\"): {rooms: [{id, name, layout, "
				"area_m2, conditions: {temp_t, effective_t (the moisture "
				"guard's where higher), moisture_gh, moisture_own, flow_ls, "
				"flow_own, excess_gm3 (vapour excess), rh, at the climate's "
				"coldest month}}], conditions: {the plan's: climate, t and rh "
				"(12 monthly means), coldest_month, design_t, the house's "
				"moisture_gh and flow_ls, the rooms' own and the rest shared, "
				"...}, electrical: {runs: [{id, name, circuit, conductors "
				"(the label the plan shows, e.g. \"PE N L1 2T(A)\"), text, count, "
				"cable, buy_cable, section, conduit, length_mm}], boxes: [{id, "
				"name, inserts}], groups (the control groups: name, letter "
				"(its kept signal name, or an automatic one that may change), "
				"kept, circuit, chain, loads), group_legend (the legend's group "
				"lines: \"*\" on an automatic name), warnings: [{kind, id, "
				"text}], listing "
				"(To buy: [{kind, item, qty, unit, notes}]), listing_csv (the "
				"same CSV Electrical's To buy tab exports)}, structure: [{id (a "
				"wall with a structure), type, thickness_mm (the type's), label "
				"(what its values were read as: double framing, the timber "
				"fraction, ...)}], energy: {heat_loss_wk, design_w (at "
				"design_t, no heat recovery), annual_kwh (the heating need "
				"after gains, the monthly method), months: [{loss, internal, "
				"solar, eta, need} kWh], parts_wk and parts_kwh (walls, "
				"windows, doors, floors, ceilings, bridges, vent, leak), "
				"estimate (undefined walls or slabs counted at their kind's "
				"mean U), incomplete: {walls, floors, ceilings} (ids), "
				"missing, rooms: [{id, heat_loss_wk, design_w, design_t, "
				"parts_wk, counted}], types: [{id, u, upper_r, lower_r, "
				"reference}]}, condensation: [{kind, id (a wall or room), "
				"type, room, verdict (none, dries, accumulates), max_g_m2, "
				"mould_index}], quantities: {the Structure Quantities tab's: "
				"waste_pct, listing ([{kind, item, qty, unit, notes}], waste "
				"included but on the framing), listing_csv (the CSV its Export "
				"CSV saves), walls_untyped and rooms_untyped (ids), wall_types: "
				"[{id, name, rw_db (a rough airborne Rw, Sharp's method, no "
				"flanking), rw_how (how it was taken: the leaves, the cavity, "
				"the studs)}], walls: [{id (a wall with a structure), type, "
				"listing (that wall's alone, as listing; its sheets rounded "
				"up for it, so the walls' sheets can add up to more than the "
				"totals')}] only with walls (true: every wall with a structure, "
				"or a list of at most 200 wall ids; some 1 KB a wall)}; "
				"electrical.warnings has the walls' too, "
				"kind wall_surface (a face's material not the type's surface "
				"there), and the flush boxes', kind box_framing (its install "
				"outline on a stud, plate, header, sill or joist of its wall's "
				"type's or its ceiling's framing, or deeper than the cavity "
				"behind its face).",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"walls": {"oneOf": [{"type": "boolean"}, {"type": "array",
				"items": {"type": "integer"}, "maxItems": 200}]}},
				"required": ["plan"]})"},
			{"get_view",
				"A picture of a plan (PNG), drawn by the server's camera (a "
				"client of the server's own: no user's window is touched; its "
				"first call after a while starts it, 5 to 20 s, and may answer "
				"\"call again\"). view \"2d\": the plan view centred at cx, cz "
				"(mm) showing span mm from top to bottom (default: the whole "
				"floor; x grows to the right, z up the picture), electrical true for the Electrical view's layer, "
				"structure true for the Structure view (drawn as Floor's) with "
				"colour_by its Colour by: \"none\", \"u floor\", \"u ceiling\" "
				"(the walls and the rooms' floors or ceilings by their U against "
				"the reference: green at it, red at 3x), \"mould floor\", "
				"\"mould ceiling\" (by the worst mould index: green under 1, "
				"red at 3; undefined grey; the 2d view's only, not with "
				"electrical), and "
				"settings to override the View panel's for this picture: el_sym "
				"(symbol size in plan mm, 0 auto), el_text (label text mm), "
				"el_objects (0 normal, 1 dim, 2 faint, 3 hidden), el_walls (0-2), "
				"el_outline, el_labels (bits 1 conductors, 2 cable, 4 circuit, 8 "
				"length, 16 box height, 32 box name, 64 switch inserts, 128 "
				"legend, 256 box label), el_warn, el_cut (1: main board runs drawn as stubs at "
				"each end with arrowheads, 0 whole), el_one_size (1: a circuit's wire size said once, "
				"runs of another size each; 0 on every run), el_circuit (0 all, -1 power, "
				"-2 data, -3 sensor, n that "
				"circuit), el_exist (existing parts 0 as the rest, 1 grey, 2 "
				"hidden), el_framing (1: the walls' studs, the ceilings' joists "
				"and the flush boxes' install outlines), el_tube_col (1: 3D's runs "
				"in their circuits' colours). view \"3d\": a camera at pos [x, y, z] mm (y up from "
				"the floor), looking at look_at [x, y, z] or by yaw and pitch "
				"in degrees (pitch 90 straight down; default: from above the "
				"floor's middle); lit as the plan is (sun, windows, lamps): "
				"ceilings are not seen from above, and a room with no window "
				"or lamp is dark, so look into a room from inside it. "
				"layout: the floor (default the first). w, h: "
				"pixels, 64 to 1024 (800 x 600).",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"view": {"enum": ["2d", "3d"]}, "layout": {"type": "integer"},
				"w": {"type": "integer"}, "h": {"type": "integer"},
				"cx": {"type": "number"}, "cz": {"type": "number"},
				"span": {"type": "number"}, "electrical": {"type": "boolean"},
				"structure": {"type": "boolean"}, "colour_by": {"enum": ["none",
				"u floor", "u ceiling", "mould floor", "mould ceiling"]},
				"settings": {"type": "object"},
				"pos": {"type": "array", "items": {"type": "number"}},
				"look_at": {"type": "array", "items": {"type": "number"}},
				"yaw": {"type": "number"}, "pitch": {"type": "number"}},
				"required": ["plan"]})"},
			// [FP_FURNITURE_GLB]
			{"import_model",
				"Imports a GLB (base64 in glb; the request is 320 KiB at most, "
				"so the GLB some 230 KiB) as a furniture model of the plan: "
				"read and shrunk by the server as the editor's Import model... "
				"(50 000 triangles a model, 200 000 a plan, one texture at "
				"most 1024 px). Answers {file, tris, w, h, d} (the model's "
				"own size, mm); then edit a furniture definition (kind 9) "
				"with strs.model = file, and its w, h, d (it is stretched to "
				"them), ints.licence and strs.author.",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"glb": {"type": "string"}}, "required": ["plan", "glb"]})"},
			{"show",
				"Points your own clients that are in the plan at something: "
				"ids selected and the plan view moved to them, or the plan view "
				"centred at x, z (mm) on layout, span mm tall; text, a line "
				"shown to you there. Says how many of your clients it reached "
				"(0 when you have none in that plan).",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"ids": {"type": "array", "items": {"type": "integer"}},
				"layout": {"type": "integer"}, "x": {"type": "number"},
				"z": {"type": "number"}, "span": {"type": "number"},
				"text": {"type": "string"}}, "required": ["plan"]})"},
		};
		return t;
	}

	void on_http(const network::HttpRequest &r)
	{
		if(r.path != "/api/v1/mcp")
			return;
		if(!m_mcp.call){
			m_mcp.module = MODULE;
			m_mcp.server_name = "buildat-floorplanner";
			m_mcp.on_off = [](){};
			m_mcp.on_banned = [this](const ss_ &id){ drop_agent_undo(id); };
			m_mcp.instructions = [](const accounts::Interface::AgentToken &at){
				return "Buildat "+ss_(BUILDAT_VERSION)+" floor planner. You are "+
						at.name+"'s agent, with "+at.name+"'s roles in the plans: "
						"list_plans, then get_plan (schema: true once) to read one, "
						"edit to change it (all or nothing, as the user's own "
						"edit), undo for your last edit, get_derived for what the "
						"planner derives (areas, the electrical listing and "
						"warnings), get_view for a picture, show to point the "
						"user's own window at something. Lengths are millimetres.";
			};
			m_mcp.list = [](const accounts::Interface::AgentToken&,
					json::Value &list){
				for(const FpTool &t : fp_tools()){
					json::Value o = json::object();
					o.set("name", t.name);
					o.set("description", t.about);
					o.set("inputSchema", json::load_string(t.schema));
					list.append(o);
				}
			};
			m_mcp.has_tool = [](const ss_ &name){
				for(const FpTool &t : fp_tools())
					if(name == t.name)
						return true;
				return false;
			};
			m_mcp.call = [this](const accounts::Interface::AgentToken &at,
					const ss_ &name, const json::Value &args,
					accounts::mcp::Call &c){
				agent_call(at, name, args.is_object() ? args : json::object(), c);
			};
		}
		m_mcp.serve(m_server, r, m_mcp_waits);
	}

	void agent_call(const accounts::Interface::AgentToken &at, const ss_ &name,
			const json::Value &args, accounts::mcp::Call &c)
	{
		auto fail = [&](const ss_ &why){
			c.text = why;
			c.failed = true;
		};
		if(name == "list_plans"){
			json::Value list = json::array();
			for(const auto &r : plan_rows(at.name, at.scope == "admin")){
				json::Value o = json::object();
				o.set("name", r.first.name);
				o.set("owner", r.first.owner);
				o.set("role", r.first.role);
				o.set("here", (int64_t)r.first.here);
				o.set("edited", r.second);
				o.set("favourite", r.first.star == 2);
				list.append(o);
			}
			c.text = list.stringify();
			return;
		}
		ss_ role, why;
		Plan *plan = agent_plan(at, args, role, why);
		if(!plan)
			return fail(why);
		const ss_ undo_key = at.name+"\n"+at.id+"\n"+plan->m_name;
		if(name == "get_plan"){
			set_<ss_> types;
			set_<int32_t> ids;
			const json::Value &tl = args.get("types"), &il = args.get("ids");
			for(unsigned i = 0; tl.is_array() && i < tl.size(); i++)
				if(tl.at(i).is_string())
					types.insert(tl.at(i).as_string());
			for(unsigned i = 0; il.is_array() && i < il.size(); i++)
				if(il.at(i).is_number())
					ids.insert((int32_t)il.at(i).as_number());
			const int64_t layout = json::jint(args, "layout");
			json::Value out = json::object(), ents = json::array();
			out.set("plan", plan->m_name);
			out.set("role", role);
			out.set("can_edit", role_edits(role));
			for(auto &p : plan->m_ents){
				const Entity &e = p.second;
				if((!types.empty() && !types.count(e.type)) ||
						(!ids.empty() && !ids.count(e.id)))
					continue;
				if(layout){
					const int32_t l = layout_of(*plan, e);
					if(l && l != layout)
						continue;
				}
				ents.append(ent_json(e));
			}
			out.set("entities", ents);
			if(args.get("schema").is_true())
				out.set("schema", schema_json());
			c.text = out.stringify();
			return;
		}
		if(name == "edit" || name == "undo"){
			if(!role_edits(role))
				return fail("You are a viewer of the plan "+plan->m_name+
						": "+at.name+"'s agent cannot edit it");
			sv_<Op> ops;
			if(name == "edit"){
				why = parse_ops(args.get("ops"), ops);
				if(!why.empty())
					return fail(why);
			}
			auto &undo = m_agent_undo[undo_key];
			if(name == "undo"){
				if(undo.empty())
					return fail("Nothing of this token's to undo in "+
							plan->m_name);
				// Each as the edit left it, or the undo is not done
				for(const AgentStep &s : undo.back()){
					auto it = plan->m_ents.find(s.id);
					const bool has = it != plan->m_ents.end();
					if(has != s.has || (has && !same_ent(it->second, s.after))){
						undo.pop_back();
						return fail("Not undone: entity "+itos(s.id)+" has "
								"changed since your edit (someone else's edit, or "
								"a later one of yours undone first). Nothing "
								"changed; that edit is off the undo list.");
					}
				}
				// Back as it was: the deleted restored, the made deleted, the
				// changed set to what they were
				for(const AgentStep &s : undo.back()){
					Op op;
					op.ent.id = s.id;
					if(s.had && !s.has){
						op.op = 3;
						op.ent = s.before;
					} else if(!s.had){
						op.op = 2;
					} else {
						op.op = 1;
						op.ent.ints = s.before.ints;
						op.ent.strs = s.before.strs;
						op.ent.lists = s.before.lists;
					}
					ops.push_back(op);
				}
			}
			std::map<int32_t, int32_t> placeholders;
			sv_<AgentStep> steps;
			// An undo changes the edit's own entities and nothing more
			set_<int32_t> own;
			for(const Op &op : ops)
				own.insert(op.ent.id);
			auto budget = m_agent_ops.emplace(at.name, OPS_BURST).first;
			if(budget->second < ops.size())
				return fail("Too many operations; slow down");
			plan->m_check_work = 0;
			why = agent_apply(*plan, at.name, ops, placeholders,
					name == "edit" ? &steps : nullptr,
					name == "undo" ? &own : nullptr);
			budget->second -= ops.size() + plan->m_check_work / CHECK_WORK_AN_OP;
			if(!why.empty())
				return fail("Refused, nothing changed: "+why);
			if(name == "undo"){
				undo.pop_back();
				c.text = "Undone: "+itos(ops.size())+" entities as they were "
						"before your edit";
				return;
			}
			undo.push_back(steps);
			if(undo.size() > 50)
				undo.pop_front();
			// Past the account's AGENT_UNDO_BYTES, its other plans' and
			// tokens' go, then this one's oldest
			const ss_ mine = at.name+"\n";
			auto size = [](const sv_<AgentStep> &st){
				uint64_t n = 0;
				for(const AgentStep &s : st)
					n += Plan::ent_bytes(s.before) + Plan::ent_bytes(s.after);
				return n;
			};
			auto in = [&](std::map<ss_, std::deque<sv_<AgentStep>>>::iterator it){
				return it != m_agent_undo.end() &&
						it->first.compare(0, mine.size(), mine) == 0;
			};
			uint64_t total = 0;
			for(auto it = m_agent_undo.lower_bound(mine); in(it); ++it)
				for(const auto &st : it->second)
					total += size(st);
			for(auto it = m_agent_undo.lower_bound(mine);
					in(it) && total > AGENT_UNDO_BYTES;){
				if(it->first == undo_key){
					++it;
					continue;
				}
				for(const auto &st : it->second)
					total -= size(st);
				it = m_agent_undo.erase(it);
			}
			while(total > AGENT_UNDO_BYTES && undo.size() > 1){
				total -= size(undo.front());
				undo.pop_front();
			}
			json::Value out = json::object(), ph = json::object(),
					changed = json::array(), deleted = json::array();
			for(auto &p : placeholders)
				ph.set(itos(p.first), (int64_t)p.second);
			for(const AgentStep &s : steps)
				(s.has ? changed : deleted).append((int64_t)s.id);
			out.set("done", true);
			out.set("ids", ph);
			out.set("changed", changed);
			out.set("deleted", deleted);
			c.text = out.stringify();
			return;
		}
		if(name == "import_model"){
			// [FP_FURNITURE_GLB] As "fp:model" (main.cpp's begin_model()),
			// answered when the child is done (poll_model_jobs())
			if(!role_edits(role))
				return fail("You are a viewer of the plan "+plan->m_name+
						": "+at.name+"'s agent cannot edit it");
			const ss_ data = unbase64(json::jstr(args, "glb"));
			if(data.empty())
				return fail("glb: a GLB file's bytes in base64");
			auto budget = m_agent_ops.emplace(at.name, OPS_BURST).first;
			if(budget->second < 1000)
				return fail("Too many models; slow down");
			budget->second -= 1000;
			const size_t key = m_next_job++;
			why = begin_model(*plan, 0, key, data);
			if(!why.empty())
				return fail("Model refused: "+why);
			log_i(MODULE, "%s's agent sent a model of %zu bytes to %s; "
					"reading it", cs(at.name), data.size(), cs(plan->m_name));
			c.defer = key;
			c.late = "Still reading the model after 8 s: call again";
			return;
		}
		if(name == "show"){
			json::Value q = json::object();
			const json::Value &il = args.get("ids");
			json::Value ids = json::array();
			for(unsigned i = 0; il.is_array() && i < il.size() && i < 1000; i++)
				if(il.at(i).is_number())
					ids.append((int64_t)il.at(i).as_number());
			q.set("ids", ids);
			for(const char *k : {"layout", "x", "z", "span"})
				if(args.get(k).is_number())
					q.set(k, json::jint(args, k));
			const ss_ text = json::jstr(args, "text").substr(0, 300);
			q.set("text", at.name+"'s agent"+(text.empty() ? ss_() : ": "+text));
			int n = 0;
			for(auto &p : m_peers)
				if(p.second.name == at.name && p.second.plan == plan->m_name &&
						!p.second.camera){
					send(p.first, "fp:show", q.stringify());
					n++;
				}
			c.text = n == 0 ? "None of "+at.name+"'s clients is in the plan "+
					plan->m_name+": nothing shown" : "Shown in "+itos(n)+
					(n == 1 ? " client" : " clients");
			return;
		}
		// get_derived, get_view: the camera's
		json::Value q = args.deepcopy();
		q.set("kind", name == "get_view" ? "view" : "derived");
		// [FP_STRUCT_MCP] get_derived's per-wall listings: true or some
		// walls' ids (an answer of ~1 KB a wall)
		const json::Value &wv = args.get("walls");
		if(name == "get_derived" && !wv.is_undefined() && !wv.is_boolean()){
			bool ok = wv.is_array() && wv.size() <= 200;
			for(unsigned int i = 0; ok && i < wv.size(); i++)
				ok = wv.at(i).is_integer();
			if(!ok)
				return fail("walls: true or a list of at most 200 wall ids");
		}
		if(name == "get_view"){
			const int64_t w = json::jint(args, "w", 800), h = json::jint(args,
					"h", 600);
			if(w < 64 || h < 64 || w > 1024 || h > 1024)
				return fail("w and h: 64 to 1024 pixels");
			q.set("w", w);
			q.set("h", h);
			const ss_ v = json::jstr(args, "view", "2d");
			if(v != "2d" && v != "3d")
				return fail("view: \"2d\" or \"3d\"");
			q.set("view", v);
			// [FP_STRUCT_MCP] The Structure view and its Colour by, as its
			// dropdown's (the plan view's only)
			const json::Value &sv = args.get("structure"), &cv = args.get("colour_by");
			if(!sv.is_undefined() && !sv.is_boolean())
				return fail("structure: true or false");
			if(sv.is_true() && args.get("electrical").is_true())
				return fail("electrical and structure: one view at a time");
			const ss_ cb = cv.is_string() ? cv.as_string() : "none";
			if(!cv.is_undefined() && !cv.is_string())
				return fail("colour_by: a string");
			if(cb != "none" && cb != "u floor" && cb != "u ceiling" &&
					cb != "mould floor" && cb != "mould ceiling")
				return fail("colour_by: \"none\", \"u floor\", \"u ceiling\", "
						"\"mould floor\" or \"mould ceiling\"");
			if(cb != "none" && !(sv.is_true() && v == "2d"))
				return fail("colour_by: with structure true in the 2d view only");
			q.set("colour_by", cb);
			const json::Value &st = args.get("settings");
			json::Value set = json::object(), none = json::object();
			if(!st.is_undefined() && !st.is_object())
				return fail("settings: an object of the View panel's el_* "
						"fields");
			for(json::Iterator it(st.is_object() ? st : none); it; ++it){
				const IntField *f = nullptr;
				for(const IntField &ff : find_schema("settings")->ints)
					if(it.key() == ff.name && it.key().compare(0, 3, "el_") == 0)
						f = &ff;
				const int64_t val = json::jint(st, it.ckey(), INT64_MIN);
				if(!f || val < f->min || val > f->max)
					return fail("settings."+it.key()+": not a View panel field "
							"or out of its range (get_plan's schema: settings)");
				set.set(it.key(), val);
			}
			q.set("settings", set);
		}
		const ss_ cam_why = m_cam.start(m_server, true);
		if(!cam_why.empty())
			return fail("No server camera: "+cam_why);
		CamJob j;
		j.key = m_next_job++;
		j.plan = plan->m_name;
		q.set("key", (int64_t)j.key);
		j.q = q;
		j.since = interface::os::time_us();
		m_jobs.push_back(j);
		c.defer = j.key;
		c.late = m_cam.ready ? "Still drawing after 8 s: call again" :
				"The server's camera is starting (it was not running; its "
				"start takes 5 to 20 s): call again in 10 s";
	}

	// The camera's work and its life, each tick
	void agents_tick(float dtime)
	{
		m_cam.read_answers(m_server);
		m_mcp_waits.tick(m_server, "Still going after 8 s: call again");
		const int64_t now = interface::os::time_us();
		while(!m_jobs.empty()){
			CamJob &j = m_jobs.front();
			// Answered already (late, or its agent gone): dropped unless the
			// camera has it, which answers it into nothing
			if(!m_mcp_waits.count(j.key) && (!j.sent ||
					now - j.since > 20000000)){
				m_jobs.pop_front();
				continue;
			}
			if(!j.sent && !m_cam.running){
				m_mcp_waits.answer(m_server, j.key, "The server's camera did not "
						"start: "+(m_cam.failed.empty() ? ss_("it stopped") :
						m_cam.failed), true);
				m_jobs.pop_front();
				continue;
			}
			if(!j.sent && m_cam.ready && m_peers.count(m_cam.peer)){
				Plan *plan = open_plan(j.plan, false);
				if(!plan){
					m_mcp_waits.answer(m_server, j.key, "Could not open the plan "+
							j.plan, true);
					m_jobs.pop_front();
					continue;
				}
				m_cam.pace(false);
				if(m_peers[m_cam.peer].plan != j.plan)
					enter_plan(m_cam.peer, plan);
				j.sent = true;
				j.since = now;
				m_cam.used = now;
				send(m_cam.peer, "fp:agent", j.q.stringify());
			}
			break;
		}
		m_cam.pace(m_cam.ready && m_jobs.empty() && now - m_cam.used > 2000000);
		m_cam_timer += dtime;
		if(!m_cam.running || m_cam_timer < 1.0f)
			return;
		m_cam_timer = 0;
		const ss_ why = m_cam.allowed(m_server, true);
		if(!why.empty())
			m_cam.stop(m_server, why);
		else if(!m_cam.ready && now - m_cam.started > m_cam.JOIN_US)
			m_cam.stop(m_server, "not in "+itos(m_cam.JOIN_US / 1000000)+" s "
					"after its start");
		else if(m_cam.ready && m_jobs.empty() &&
				now - m_cam.used > m_cam.idle_us())
			m_cam.stop(m_server, "unused for "+itos(m_cam.idle_us() / 1000000)+
					" s");
	}

	// The camera's answer: "<key> <failed 0|1> <text's bytes>\n<text><PNG>"
	void on_agent_answer(const network::Packet &packet)
	{
		if(!m_cam.peer || packet.sender != m_cam.peer || m_jobs.empty() ||
				!m_jobs.front().sent)
			return;
		const ss_ &d = packet.data;
		const size_t nl = d.find('\n');
		unsigned long long key = 0, len = 0;
		int failed = 0;
		if(nl == ss_::npos || sscanf(d.substr(0, nl).c_str(), "%llu %d %llu",
				&key, &failed, &len) != 3 || key != m_jobs.front().key ||
				len > d.size() - nl - 1)
			return;
		sv_<ss_> pngs;
		if(d.size() > nl + 1 + len)
			pngs.push_back(d.substr(nl + 1 + len));
		m_mcp_waits.answer(m_server, key, d.substr(nl + 1, len), failed != 0,
				pngs);
		m_jobs.pop_front();
		m_cam.used = interface::os::time_us();
	}
// vim: set noet ts=4 sw=4:
