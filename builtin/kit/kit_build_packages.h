// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's building: the project as a template ([KIT_PROJECT_EXPORT]);
// scene packages, exported and imported ([KIT_SCENE_PACKAGES]); the
// World's parameters, materials, apply_world, the sky and regenerate.
// Included by kit_build.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

	// ---- [KIT_PROJECT_EXPORT] The project as a template (kit_plan 4z17):
	// its start (what Stop goes back to) in the template package's format,
	// unsigned. project_files() makes it:
	//   meta.json: kind template, its title the project's (Host::project),
	//   its author the builder's account, all rights reserved (LICENSE says
	//   so: nothing licenses a project until its author does);
	//   composition.json: load_composition()'s form, an entity a line by id,
	//   each param only where it is not its type's default or the app gives
	//   one (Host::defaults: another project's may differ), a version only
	//   where it is not the type's;
	//   types/<n>.lua and <n>.client.lua: the custom types;
	//   items.json, sounds.json, voxels.json, prefabs.json: {"<author>/<n>":
	//   its row}, the builders' (a package's left out);
	//   textures/<hash>.png: the uploads those rows wear;
	//   edits.bin: zlib's of {"format": "kit_world_edits", "generator":
	//   world::VERSION, "materials": heightmap::MAX_MATERIALS, "scenes":
	//   {"<scene>": {"names": [voxel...], "cells": [x, y, z, its name's index, the rest of its word (param,
	//   tint)...], "hm": [x, z, the height's float's bits, weights...],
	//   "decor": [the builders' decorations, the row's]}}}: each World's
	//   cells that differ from its generator's (in the sections written,
	//   the start's copy of one the round wrote), its heightmap's edited
	//   samples. A template's first start takes them all back
	//   (import_export(), import_cells()).
	// simplified: the composition's params only, no round state, kept state
	// or the instance states Save as start keeps; a project using a
	// package's or the app's own types is refused (a template has Kit's and
	// its own); a cell of a voxel the importing server lacks (a package's)
	// is left out there

	// A JSON value on one line, ", " and ": " between, an entity's keys in
	// the hand-written templates' order (the rest sorted)
	ss_ Module::json_line(const json::Value &v)
	{
		static const char *FIRST[] = {"id", "parent", "name", "kind", "type",
				"version", "prefab", "built", "pos", "yaw", "pitch", "roll",
				"params", "overrides", "output", "to", "input", "visible",
				"components", "links"};
		if(v.is_array()){
			ss_ s = "[";
			for(unsigned i = 0; i < v.size(); i++)
				s += (i ? ", " : "")+json_line(v.at(i));
			return s+"]";
		}
		if(!v.is_object())
			return v.stringify();
		ss_ s;
		std::set<ss_> done;
		auto put = [&](const ss_ &k){
			s += (s.empty() ? "" : ", ")+json::Value(k).stringify()+": "+
					json_line(v.get(k));
			done.insert(k);
		};
		for(const char *k : FIRST)
			if(!v.get(k).is_undefined())
				put(k);
		for(json::Iterator it(v); it; ++it)
			if(!done.count(it.key()))
				put(it.key());
		return "{"+s+"}";
	}

	// [KIT_AGENT_VISUALS] base64's bytes (whitespace skipped, "=" only at the
	// end); false: not base64
	bool Module::unbase64(const ss_ &s, ss_ &out)
	{
		out.clear();
		uint32_t n = 0;
		int bits = 0;
		size_t pad = 0;
		for(char c : s){
			if(c == ' ' || c == '\n' || c == '\r' || c == '\t')
				continue;
			const int v = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ?
					c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52 : c == '+' ?
					62 : c == '/' ? 63 : -1;
			if(c == '=' && ++pad <= 2)
				continue;
			if(v < 0 || pad)
				return false;
			n = (n << 6 | (uint32_t)v) & 0xffffff;
			bits += 6;
			if(bits >= 8){
				bits -= 8;
				out += (char)(n >> bits & 255);
			}
		}
		// (a lone sixth bit group is no byte)
		return bits < 6;
	}

	// A package's names: a-z, 0-9 and _, 40 at most
	ss_ Module::plain_id(const ss_ &s, const char *def)
	{
		ss_ o;
		for(char c : s)
			if(o.size() < 40)
				o += isalnum((unsigned char)c) ?
						(char)tolower((unsigned char)c) : '_';
		return o.find_first_not_of('_') == ss_::npos ? ss_(def) : o;
	}

	// simplified: cut at 40 bytes on a character's start, the last whole
	// one dropped with a cut one
	ss_ Module::title_cut(ss_ title)
	{
		if(title.size() > 40){
			title.resize(40);
			while(!title.empty() && ((uint8_t)title.back() & 0xc0) == 0x80)
				title.pop_back();
			if(!title.empty() && (uint8_t)title.back() >= 0xc0)
				title.pop_back();
		}
		return title;
	}

	// [KIT_SCENE_PACKAGES] The game the project is of, "<author>/<name>"
	// (an export's meta.json's "game"): its template's, which its first
	// start took (the row "game": the template's meta.json's game, else its
	// author/name), else the project's own as its export names it.
	// simplified: a project no template made is its first exporting
	// builder's (keep: an export, which stores it); before that each builder
	// is shown their own (author: the builder's author_of())
	ss_ Module::game_of(const ss_ &author, bool keep)
	{
		ss_ g;
		if(m_kit_store && m_kit_store->get("game", g) && !g.empty())
			return g;
		g = plain_id(author, "builder")+"/"+plain_id(m_host.project,
				"game");
		if(keep && m_kit_store)
			m_kit_store->set("game", g);
		return g;
	}

	// A template's first start: the game of the template it was made from
	void Module::take_game(const ss_ &dir)
	{
		json::json_error_t e;
		const json::Value m = json::load_file((dir+"/meta.json").c_str(), &e);
		ss_ g = jstr(m, "game");
		const size_t sl = g.find('/');
		if(sl == ss_::npos || plain_id(g.substr(0, sl), "") != g.substr(0, sl) ||
				plain_id(g.substr(sl + 1), "") != g.substr(sl + 1))
			g = jstr(m, "author").empty() || jstr(m, "name").empty() ? "" :
					plain_id(jstr(m, "author"), "builder")+"/"+
					plain_id(jstr(m, "name"), "game");
		if(g.empty())
			return;
		m_kit_store->set("game", g);
		log_i(MODULE, "The project's game: %s (its template's)", cs(g));
	}

	// An export's meta.json and LICENSE, all rights reserved; what: "The
	// Workbench game <title>" or so
	void Module::export_head(sv_<std::pair<ss_, ss_>> &files, const ss_ &kind,
			const ss_ &author, const ss_ &name, const ss_ &title, const ss_ &what,
			const ss_ &game)
	{
		const std::pair<const char*, json::Value> meta[] = {
			{"kind", kind}, {"author", author}, {"name", name}, {"title", title},
			{"version", "1.0.0"},
			{"engine_api", (int64_t)interface::aitta::ENGINE_API},
			// [KIT_API_1] the game's script level (check_manifest's gate)
			{"kit_api", m_api},
			{"license_code", "LicenseRef-All-rights-reserved"},
			{"license_media", "LicenseRef-All-rights-reserved"},
			{"description", what+", exported by "+author+"."},
			{"game", game},
			// [ALPHA_KIT_PACKAGES_PUBLIC] (aitta's made_with())
			{"buildat_version", BUILDAT_VERSION}};
		ss_ mj = "{\n";
		for(const auto &m : meta)
			mj += ss_(mj.size() > 2 ? ",\n" : "")+"\t\""+m.first+"\": "+
					m.second.stringify();
		files.push_back({"meta.json", mj+"\n}\n"});
		files.push_back({"LICENSE", what+", by "+author+". All rights reserved."
				"\n\nExported with no licence of its own: its author gives one by "
				"putting it here\nand in meta.json's license_code and "
				"license_media.\n"});
	}

	bool Module::project_files(const Peer &p, sv_<std::pair<ss_, ss_>> &files,
			ss_ &why)
	{
		if(m_host.project.empty()){
			why = "this app names no game to export";
			return false;
		}
		const ss_ title = title_cut(m_host.project);
		const ss_ author = plain_id(author_of(p), "builder");
		export_head(files, "template", author, plain_id(m_host.project,
				"game"), title, "The Workbench game "+title,
				game_of(author_of(p), true));
		// The composition ([KIT_API_1] its format and the game's level first)
		ss_ comp = "{\n"+levels_text(true)+"\t\"entities\": [\n";
		if(!export_entities(authored_json(false).get("entities"), comp, why))
			return false;
		int64_t next = m_next_id;
		std::set<uint64_t> scenes;
		for(auto &sc : m_entities)
			if(sc.second.kind == "scene")
				scenes.insert(sc.first);
		world_stand_in(scenes, next, comp);
		files.push_back({"composition.json", comp+"\t],\n\t\"next_id\": "+
				json::Value(next).stringify()+"\n}\n"});
		for(auto &lt : m_local_types){
			const ss_ n = lt.first.substr(6);
			files.push_back({"types/"+n+".lua", jstr(lt.second, "source")});
			if(!jstr(lt.second, "client").empty())
				files.push_back({"types/"+n+".client.lua",
						jstr(lt.second, "client")});
		}
		export_rows(files, nullptr);
		// Each World's edits
		json::Value scenes_j = json::object();
		size_t cells_n = 0, samples_n = 0;
		for(auto &wp : m_worlds){
			json::Value o;
			if(world_edits(wp.second, o, cells_n, samples_n))
				scenes_j.set(wp.second.name, o);
		}
		edits_file(files, scenes_j);
		if(!export_caps(files, why))
			return false;
		log_i(MODULE, "%s exports the project %s: %zu files, %zu cells, %zu "
				"heightmap samples", cs(p.name), cs(m_host.project), files.size(),
				cells_n, samples_n);
		return true;
	}

	// [KIT_API_1] An export's composition's first lines: "kit" and "api"
	// (rest: and the composition's keys a newer Kit wrote)
	ss_ Module::levels_text(bool rest)
	{
		ss_ s = "\t\"kit\": "+itos(interface::aitta::KIT_FORMAT)+",\n\t\"api\": "+
				itos(m_api)+",\n";
		for(json::Iterator it(m_comp_rest); rest && m_comp_rest.is_object() &&
				it; ++it)
			s += "\t"+json::Value(it.key()).stringify()+": "+json_line(*it)+
					",\n";
		return s;
	}

	// The composition's lines, an entity a line (load_composition()'s form):
	// each param only where it is not its type's default or the app gives one
	// (Host::defaults: another project's may differ), each one's version
	// ([KIT_API_1]: a type bumped later migrates it). Refused: a type not
	// Kit's or the project's own
	bool Module::export_entities(const json::Value &es, ss_ &comp, ss_ &why)
	{
		for(unsigned i = 0; i < es.size(); i++){
			json::Value e = es.at(i).deepcopy(), comps = json::array();
			const json::Value &was = es.at(i).get("components");
			for(unsigned k = 0; k < was.size(); k++){
				json::Value cj = was.at(k).deepcopy();
				const ss_ type = jstr(cj, "type");
				if(type.compare(0, 4, "kit/") != 0 &&
						type.compare(0, 6, "local/") != 0){
					why = "entity "+itos(json::jint(e, "id", 0))+" is of "+type+
							": an export has Kit's types and the game's own only";
					return false;
				}
				const Type &t = m_types[type];
				const json::Value &decl = t.decl.get("params"),
						&app = m_defaults.get(type), &ps = cj.get("params");
				json::Value kept = json::object();
				for(json::Iterator it(ps); ps.is_object() && it; ++it)
					if(!(*it == decl.get(it.key()).get("default")) ||
							!app.get(it.key()).is_undefined())
						kept.set(it.key(), *it);
				if(kept.size())
					cj.set("params", kept);
				else
					cj.del_key("params");
				if(!cj.get("links").size())
					cj.del_key("links");
				comps.append(cj);
			}
			if(comps.size())
				e.set("components", comps);
			else
				e.del_key("components");
			comp += "\t\t"+json_line(e)+(i + 1 < es.size() ? "," : "")+"\n";
		}
		return true;
	}

	// A scene of these the app's default World stood in for
	// (Host::world_default: a Workbench project from before New's heightmap)
	// gets it as an entity, which a template's has to have
	void Module::world_stand_in(const std::set<uint64_t> &scenes, int64_t &next,
			ss_ &comp)
	{
		for(auto &sc : m_entities){
			if(!m_host.world_default || !scenes.count(sc.first))
				continue;
			bool has = false;
			for(auto &c : m_entities)
				for(const Instance &in : c.second.comps)
					has = has || (c.second.parent == sc.first && !c.second.has_pos &&
							m_types.count(in.type) && m_types[in.type].world);
			if(has)
				continue;
			json::Value e = json::object(), cj = json::object(),
					comps = json::array();
			e.set("id", next++);
			e.set("parent", (int64_t)sc.first);
			e.set("name", "World");
			cj.set("type", "kit/terrain");
			std::string tw;
			if(load_type("kit/terrain", tw))
				cj.set("version", m_types["kit/terrain"].version);
			if(m_defaults.get("kit/terrain").size())
				cj.set("params", m_defaults.get("kit/terrain"));
			comps.append(cj);
			e.set("components", comps);
			comp.insert(comp.size() - 1, ",");
			comp += "\t\t"+json_line(e)+"\n";
		}
	}

	// The game's own rows as the store has them (OWN_KINDS, a package's left
	// out), by key: "type:local/<n>", "item:<author>/<n>"...
	std::map<ss_, ss_> Module::own_rows()
	{
		std::map<ss_, ss_> r;
		for(const auto &kind : OWN_KINDS)
			for(const ss_ &k : m_store->list(ss_(kind.first)+":")){
				ss_ src;
				if(!m_store->get(k, src))
					continue;
				const json::Value row = json::load_string(src.c_str());
				if(row.is_object() && jstr(row, "package").empty())
					r[k] = src;
			}
		return r;
	}

	// The builders' rows (items.json, sounds.json, voxels.json,
	// prefabs.json, weaves.json: {"<author>/<n>": its row}, a package's left
	// out) and the uploads they wear, textures/<hash>.png; used: only those
	// of these store keys ("voxel:<author>/<n>")
	void Module::export_rows(sv_<std::pair<ss_, ss_>> &files,
			const std::set<ss_> *used)
	{
		ss_ worn;
		const std::map<ss_, ss_> own = own_rows();
		for(const auto &kind : OWN_KINDS){
			const ss_ pre = ss_(kind.first)+":";
			ss_ out;
			for(auto it = own.lower_bound(pre); pre != "type:" &&
					it != own.end() && it->first.compare(0, pre.size(), pre) == 0;
					++it){
				if(used && !used->count(it->first))
					continue;
				out += ss_(out.empty() ? "{\n" : ",\n")+"\t"+
						json::Value(it->first.substr(pre.size())).stringify()+": "+
						json_line(json::load_string(it->second.c_str()));
				worn += it->second;
			}
			if(!out.empty())
				files.push_back({ss_(kind.first)+"s.json", out+"\n}\n"});
		}
		std::set<ss_> hashes;
		for(size_t at = worn.find("kit/up/"); at != ss_::npos;
				at = worn.find("kit/up/", at + 7))
			hashes.insert(worn.substr(at + 7, 16));
		for(const ss_ &h : hashes){
			ss_ png;
			if(m_store->get("texture:"+h, png))
				files.push_back({"textures/"+h+".png", png});
		}
	}

	// The current World's heightmap's edited samples and its builders'
	// decorations as edits.bin has them; the samples' count
	size_t Module::hm_decor_edits(json::Value &hm, json::Value &decor)
	{
		hm_edits_load();
		for(auto &e : m_w->hm_edits){
			uint32_t bits;
			memcpy(&bits, &e.second.first, 4);
			for(int64_t v : {(int64_t)e.first.first, (int64_t)e.first.second,
					(int64_t)bits})
				hm.append(v);
			for(uint8_t c : e.second.second)
				hm.append((int64_t)c);
		}
		ss_ row;
		const json::Value dj = m_store->get(world_row("decor"), row) ?
				json::load_string(row.c_str()) : json::array();
		for(unsigned i = 0; dj.is_array() && i < dj.size(); i++)
			if(dj.at(i).size() == 6 && dj.at(i).at(5).is_true())
				decor.append(dj.at(i));
		return m_w->hm_edits.size();
	}

	// A World's edits as edits.bin has them: its cells that differ from its
	// generator's, its heightmap's edited samples and its builders'
	// decorations (false: none)
	bool Module::world_edits(World &wd, json::Value &o, size_t &cells_n,
			size_t &samples_n)
	{
		if(!wd.world_scene || wd.name.find('~') != ss_::npos)
			return false;
		WorldScope ws(m_w, &wd);
		json::Value names = json::array(), cells = json::array(),
				hm = json::array(), decor = json::array();
		// Made out here: its valleys query reaches luanti_mapgen, which
		// depends on voxelworld and so cannot be accessed from inside it
		up_<world::Generator> g = diff_generator();
		SessionSource src;
		src.scene = wd.name;
		if(m_session.running && !m_host.persistent)
			src.copies = start_copies(wd.name);
		voxelworld::access(m_server, wd.world_scene,
				[&](voxelworld::Instance *w){
			// The index marks a section altered as it is saved
			w->save();
			src.base = w;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			const uint32_t sm = state_mask(f);
			std::map<uint32_t, int64_t> index;
			for(const auto &s : w->section_stats()){
				if(!s.altered)
					continue;
				const pv::Region r = w->get_section_region_voxels(s.p);
				interface::VoxelVolume now(r), gen(r);
				if(!src.section(w, s.p, now))
					continue;
				g->generate(wd.world_scene, s.p, gen);
				const pv::Vector3DInt32 lc = r.getLowerCorner(),
						uc = r.getUpperCorner();
				for(int y = lc.getY(); y <= uc.getY(); y++)
				for(int z = lc.getZ(); z <= uc.getZ(); z++)
				for(int x = lc.getX(); x <= uc.getX(); x++){
					const uint32_t a = now.getVoxelAt(x, y, z).data & sm;
					if(a == (gen.getVoxelAt(x, y, z).data & sm))
						continue;
					const uint32_t id = f.id.get(a);
					auto in = index.find(id);
					if(in == index.end()){
						const interface::VoxelDefinition *d = reg->get(
								(interface::VoxelTypeId)id);
						if(!d)
							continue;
						in = index.emplace(id, (int64_t)names.size()).first;
						names.append(d->name.block_name);
					}
					uint32_t rest = a;
					f.id.set(rest, 0);
					for(int64_t v : {(int64_t)x, (int64_t)y, (int64_t)z,
							in->second, (int64_t)rest})
						cells.append(v);
					cells_n++;
				}
			}
		});
		samples_n += hm_decor_edits(hm, decor);
		if(!cells.size() && !hm.size() && !decor.size())
			return false;
		o = json::object();
		o.set("names", names);
		o.set("cells", cells);
		o.set("hm", hm);
		o.set("decor", decor);
		return true;
	}

	// edits.bin of these {"<scene>": world_edits()'s} (none: no file)
	void Module::edits_file(sv_<std::pair<ss_, ss_>> &files,
			const json::Value &scenes)
	{
		if(!scenes.size())
			return;
		json::Value b = json::object();
		b.set("format", "kit_world_edits");
		// [KIT_API_1] the generators' version its cells differ from
		b.set("generator", (int64_t)world::VERSION);
		b.set("materials", (int64_t)heightmap::MAX_MATERIALS);
		b.set("scenes", scenes);
		std::ostringstream os(std::ios::binary);
		interface::compress_zlib(b.stringify(), os);
		files.push_back({"edits.bin", os.str()});
	}

	// What a template's install takes (aitta's template_refusal())
	bool Module::export_caps(const sv_<std::pair<ss_, ss_>> &files, ss_ &why)
	{
		for(auto &f : files)
			if(f.second.size() > (size_t)(f.first == "edits.bin" ? 16 : 4) << 20){
				why = f.first+" would pass "+(f.first == "edits.bin" ? "16" : "4")+
						" MiB, which an import refuses";
				return false;
			}
		return true;
	}

	// ---- [KIT_SCENE_PACKAGES] A scene exported and added to a project
	// (kit_plan 4z20 (4), (5)). A scene package is project_files()'s form
	// cut to one scene, scene_files() makes it:
	//   meta.json: kind scene, its title the scene's (a component's "title"
	//   on the scene, else its name), "game" the project's (game_of());
	//   composition.json: {"scene": its name, "entities": the scene entity
	//   and those under it by id, "outside": {"<id>": "<name>"}}: each entity
	//   outside it that a link or an entity parameter names, by its name
	//   ("": it has none);
	//   [KIT_SCENE_TREE] the scenes under it are among those under it, each
	//   with its own World; the scene entity's parent 1 (the root), its
	//   rules from above (root types it has from the scenes it is under or
	//   the root, kit/player_state's and a World's left out) on an entity
	//   of their own on it, "Rules from above" (an import keeps each only
	//   where the game has none above where it goes);
	//   types/: the custom types it names;
	//   items.json, sounds.json, voxels.json, prefabs.json: the builders'
	//   rows it names (its entities, its World's voxels, the rows so named,
	//   as "<author>/<n>" in quotes), the uploads they wear;
	//   edits.bin: its World's, under its name (and each scene's under it,
	//   under that one's).
	// import_scene() adds one as a new scene. scene_files() and
	// add_scene_data() need no editor: `author` is whose name the package
	// is under (a builder's author_of(), or another's as the server
	// publishes), add_scene_data() takes a zip or a fetched release.
	// simplified: a name in a custom type's file counts only in double quotes

	// A type's parameters of type "entity"
	sv_<ss_> Module::entity_params(const ss_ &type)
	{
		sv_<ss_> o;
		auto t = m_types.find(type);
		if(t == m_types.end())
			return o;
		const json::Value &decl = t->second.decl.get("params");
		for(json::Iterator it(decl); decl.is_object() && it; ++it)
			if(jstr(*it, "type") == "entity")
				o.push_back(it.key());
		return o;
	}

	bool Module::scene_files(const ss_ &author_in, const ss_ &scene,
			sv_<std::pair<ss_, ss_>> &files, ss_ &why)
	{
		if(m_host.project.empty()){
			why = "this app names no game to export";
			return false;
		}
		const uint64_t sid = scene_id(scene);
		if(!sid){
			why = "no scene "+scene.substr(0, 64);
			return false;
		}
		json::Value all = authored_json(false).get("entities");
		std::map<uint64_t, uint64_t> up;
		std::map<uint64_t, ss_> names;
		for(unsigned i = 0; i < all.size(); i++){
			const uint64_t id = (uint64_t)json::jint(all.at(i), "id", 0);
			up[id] = (uint64_t)json::jint(all.at(i), "parent", 1);
			names[id] = jstr(all.at(i), "name");
		}
		// ([KIT_SCENE_TREE] the scenes under it and theirs too)
		auto inside = [&](uint64_t id){
			for(int d = 0; d <= 64 && id > 1; d++){
				if(id == sid)
					return true;
				auto it = up.find(id);
				if(it == up.end())
					return false;
				id = it->second;
			}
			return false;
		};
		json::Value es = json::array(), outside = json::object();
		auto named = [&](uint64_t to){
			if(to > 1 && !inside(to))
				outside.set(itos(to), names.count(to) ? names[to] : ss_());
		};
		// [KIT_SCENE_TREE] the rules it has from above (the scenes it is under,
		// the root), on an entity of its own where it has none: the nearest
		// copy of each root type but a World's and kit/player_state (game-wide)
		int64_t next = m_next_id;
		const sv_<uint64_t> chain = scene_chain(scene);
		std::set<ss_> types_above;
		for(auto &x : m_entities)
			if(!x.second.has_pos && x.second.kind.empty() && x.second.parent !=
					sid && std::count(chain.begin(), chain.end(), x.second.parent))
				for(const Instance &in : x.second.comps)
					types_above.insert(in.type);
		json::Value carried = json::array();
		for(const ss_ &t : types_above){
			const Type &ty = m_types[t];
			uint64_t holder = 0;
			size_t ci = 0;
			if(!ty.root || ty.world || ty.between_plays ||
					!scene_instance(t, scene, &holder, &ci) ||
					m_entities[holder].parent == sid)
				continue;
			for(unsigned i = 0; i < all.size(); i++){
				if((uint64_t)json::jint(all.at(i), "id", 0) != holder ||
						ci >= all.at(i).get("components").size())
					continue;
				json::Value cj = all.at(i).get("components").at((unsigned)ci).
						deepcopy();
				// [KIT_ENV_INHERIT] an environment as the scene has it, each
				// parameter its own
				if(ty.environment){
					const json::Value v = env_merged(scene);
					json::Value ov = json::array();
					for(json::Iterator it(v); it; ++it)
						ov.append(it.key());
					cj.set("params", v);
					cj.set("overrides", ov);
				}
				carried.append(cj);
			}
		}
		ss_ text, title;
		if(carried.size()){
			json::Value ce = json::object();
			ce.set("id", next++);
			ce.set("parent", (int64_t)sid);
			ce.set("name", "Rules from above");
			ce.set("components", carried);
			all.append(ce);
			up[(uint64_t)json::jint(ce, "id", 0)] = sid;
		}
		for(unsigned i = 0; i < all.size(); i++){
			const uint64_t id = (uint64_t)json::jint(all.at(i), "id", 0);
			if(!inside(id))
				continue;
			// (its top on the root in the package)
			json::Value e = id == sid ? all.at(i).deepcopy() : all.at(i);
			if(id == sid)
				e.set("parent", (int64_t)1);
			es.append(e);
			text += e.stringify();
			const json::Value &comps = e.get("components");
			for(unsigned c = 0; c < comps.size(); c++){
				const json::Value &ls = comps.at(c).get("links"),
						&ps = comps.at(c).get("params");
				for(unsigned l = 0; l < ls.size(); l++)
					named((uint64_t)json::jint(ls.at(l), "to", 0));
				for(const ss_ &k : entity_params(jstr(comps.at(c), "type")))
					if(ps.get(k).is_number())
						named((uint64_t)ps.get(k).as_number());
				// Its title ([KIT_SCENE_PACKAGES] (1)'s scene_info, or any): on
				// the scene or an entity right on it with no place
				const uint64_t at = (uint64_t)json::jint(e, "parent", 1);
				if(title.empty() && (id == sid || (at == sid &&
						e.get("pos").is_undefined())))
					title = jstr(ps, "title");
			}
		}
		title = title_cut(title.empty() ? scene : title);
		// Its World's edits, which name voxels too ([KIT_SCENE_TREE] and
		// those of the scenes under it)
		json::Value scenes_j = json::object();
		size_t cells_n = 0, samples_n = 0;
		std::set<uint64_t> scene_ids;
		for(unsigned i = 0; i < es.size(); i++){
			if(jstr(es.at(i), "kind") != "scene")
				continue;
			scene_ids.insert((uint64_t)json::jint(es.at(i), "id", 0));
			const ss_ sn = jstr(es.at(i), "name");
			World *wd = world_named(sn);
			json::Value o;
			if(wd && world_edits(*wd, o, cells_n, samples_n)){
				scenes_j.set(sn, o);
				text += o.get("names").stringify();
			}
		}
		// The rows and custom types it names, and what those name
		std::map<ss_, std::pair<ss_, ss_>> rows; // key: its name, its text
		for(const char *kind : {"item", "sound", "voxel", "prefab"})
			for(const ss_ &k : m_store->list(ss_(kind)+":")){
				ss_ src;
				m_store->get(k, src);
				rows[k] = std::make_pair(k.substr(strlen(kind) + 1), src);
			}
		// [KIT_TEXTURE_DESIGNER] a recipe texture by the name a voxel wears
		for(auto &w : m_weaves)
			rows["weave:"+w.first] = std::make_pair(weave_texture(jstr(w.second,
					"recipe")), w.second.stringify());
		for(auto &lt : m_local_types)
			rows["type:"+lt.first] = std::make_pair(lt.first,
					jstr(lt.second, "source")+jstr(lt.second, "client"));
		std::set<ss_> used;
		for(bool more = true; more;){
			more = false;
			for(auto &r : rows)
				if(!used.count(r.first) && text.find("\""+r.second.first+"\"") !=
						ss_::npos){
					used.insert(r.first);
					text += r.second.second;
					more = true;
				}
		}
		const ss_ author = plain_id(author_in, "builder");
		export_head(files, "scene", author, plain_id(scene, "scene"), title,
				"The scene "+scene+" of the Workbench game "+
				title_cut(m_host.project), game_of(author_in, true));
		ss_ comp = "{\n"+levels_text()+"\t\"scene\": "+
				json::Value(scene).stringify()+",\n\t\"entities\": [\n";
		if(!export_entities(es, comp, why))
			return false;
		world_stand_in(scene_ids, next, comp);
		files.push_back({"composition.json", comp+"\t],\n\t\"outside\": "+
				json_line(outside)+"\n}\n"});
		for(auto &lt : m_local_types){
			if(!used.count("type:"+lt.first))
				continue;
			const ss_ n = lt.first.substr(6);
			files.push_back({"types/"+n+".lua", jstr(lt.second, "source")});
			if(!jstr(lt.second, "client").empty())
				files.push_back({"types/"+n+".client.lua",
						jstr(lt.second, "client")});
		}
		export_rows(files, &used);
		edits_file(files, scenes_j);
		if(!export_caps(files, why))
			return false;
		log_i(MODULE, "%s exports the scene %s: %zu files, %zu entities (%zu "
				"named outside it), %zu cells, %zu heightmap samples", cs(author_in),
				cs(scene), files.size(), (size_t)es.size(), (size_t)outside.size(),
				cells_n, samples_n);
		return true;
	}

	// {"op": "export_scene", "scene" (none: the builder's), "publish": true or
	// not}: "kit:scene_export", the file's name ("<scene>.scene.zip"), a 0
	// byte and the zip; publish: "kit:scene_publish", {name, author, title,
	// game, files: {path: text}, hex: {path: its bytes as hex}}, meta.json
	// left out, for Aitta's publish screen (kit_publish's kind "scene")
	void Module::export_scene(size_t peer, const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ scene = jstr(j, "scene").empty() ? p.scene :
				jstr(j, "scene").substr(0, 64);
		sv_<std::pair<ss_, ss_>> files;
		ss_ why;
		if(!scene_files(author_of(p), scene, files, why))
			return refuse(why);
		if(!j.get("publish").is_true()){
			const ss_ zip = interface::aitta::zip_files(files);
			network::send(m_server, peer, "kit:scene_export", scene+".scene.zip"+
					ss_(1, '\0')+zip);
			return;
		}
		pub_warn_experimental(peer, p, files);
		json::Value a = json::object(), t = json::object(), h = json::object();
		static const char *H = "0123456789abcdef";
		for(auto &f : files){
			if(f.first == "meta.json"){
				const json::Value m = json::load_string(f.second.c_str());
				for(const char *k : {"name", "author", "title", "game"})
					a.set(k, jstr(m, k));
				continue;
			}
			if(f.first != "edits.bin" && f.first.compare(0, 9, "textures/") != 0){
				t.set(f.first, f.second);
				continue;
			}
			ss_ x;
			for(unsigned char ch : f.second){
				x += H[ch >> 4];
				x += H[ch & 15];
			}
			h.set(f.first, x);
		}
		a.set("files", t);
		a.set("hex", h);
		network::send(m_server, peer, "kit:scene_publish", a.stringify());
	}

	void Module::on_scene_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		json::Value a = json::object();
		const ss_ why = add_scene_data(peer, packet.data, a);
		if(why.empty() || peer_logs(peer))
			log_i(MODULE, "A scene by peer %zu %s: %s", peer, why.empty() ?
					"added" : "refused", cs(why.empty() ? jstr(a, "what") : why));
		a.set("ok", why.empty());
		if(!why.empty())
			a.set("why", why);
		network::send(m_server, peer, "kit:scene", a.stringify());
	}

	// "kit:scene"'s data (a zip, or <aitta>\0<sig>\0<zip>: a release the
	// client fetched, or the server for a builder) added by the builder at
	// peer; a: the answer's fields. "" when added. [KIT_SCENE_TREE] parent:
	// the scene it goes under ("": the root); the packet's data may begin
	// \1<parent>\0 for it. dup: a copy of this game's own scene
	// (duplicate_scene())
	ss_ Module::add_scene_data(size_t peer, const ss_ &d_in, json::Value &a,
			ss_ parent, bool dup)
	{
		ss_ d = d_in;
		if(!d.empty() && d[0] == '\1'){
			const size_t z = d.find('\0');
			if(z == ss_::npos || z > 65)
				return "\\1, a scene's name, a 0 byte, then the package";
			parent = d.substr(1, z - 1);
			d = d.substr(z + 1);
		}
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !pi->second.editing ||
				!can_edit(peer))
			return "the tools on, with edit rights";
		if(active_session())
			return "in a session: the game's scenes are the default round's";
		// [KIT_SCENE_ADD_LIVE] Running too: it goes in unlisted
		// (import_scene())
		if(!m_host.make_scene)
			return "the app makes no scenes";
		if(d.size() > MAX_SCENE_BYTES)
			return "past "+itos(MAX_SCENE_BYTES >> 20)+" MiB";
		ss_ zip = d, aitta;
		json::Value sig;
		if(d.compare(0, 2, "PK") != 0){
			const size_t za = d.find('\0'),
					z = za == ss_::npos ? za : d.find('\0', za + 1);
			aitta = za == ss_::npos ? "" : d.substr(0, za);
			bool plain = !aitta.empty() && aitta.size() <= 200;
			for(char c : aitta)
				plain = plain && (unsigned char)c > 32 && c != 127;
			if(z == ss_::npos || !plain)
				return "a scene package's zip, or the Aitta, a 0 byte, a "
						"release's .sig, a 0 byte and its zip";
			sig = json::load_string(d.substr(za + 1, z - za - 1).c_str());
			zip = d.substr(z + 1);
			if(jstr(sig, "format") != interface::aitta::RELEASE_FORMAT ||
					jstr(sig, "sha256") != interface::sha256::hex(
					interface::sha256::calculate(zip)) ||
					!interface::aitta::verify(jstr(sig, "key"), zip,
					jstr(sig, "signature")))
				return "the signature does not match the archive";
			if(interface::aitta::fingerprint(jstr(sig, "key")).empty())
				return "the signature's key is not a key";
		}
		// Unpacked under the cache, read and thrown away
		const ss_ tmp = m_server->get_config().get<ss_>("cache_path")+
				"/kit_scene_"+interface::sha256::hex(
				interface::sha256::calculate(zip)).substr(0, 16);
		ss_ why;
		try {
			interface::fs::create_directories(tmp+"/x");
			if(!interface::fs::write_file(tmp+"/p.zip", zip))
				throw Exception("cannot write "+tmp);
			interface::zip_extract(tmp+"/p.zip", tmp+"/x", MAX_SCENE_UNPACKED);
			// Its files: a template's (template_refusal() checks them)
			for(const auto &e : interface::zip_list(tmp+"/p.zip")){
				const ss_ &n = e.name;
				const size_t sl = n.find('/');
				const ss_ top = n.substr(0, sl);
				if(sl != ss_::npos ? top != "types" && top != "textures" :
						n != "meta.json" && n != "composition.json" &&
						n != "items.json" && n != "sounds.json" &&
						n != "voxels.json" && n != "prefabs.json" &&
						n != "weaves.json" &&
						n != "edits.bin" && n.compare(0, 7, "LICENSE") != 0 &&
						n.compare(0, 7, "LICENCE") != 0)
					throw Exception("not a scene package's file: "+n.substr(0, 80));
			}
		} catch(std::exception &e){
			why = ss_("the archive: ")+e.what();
		}
		if(why.empty()){
			why = import_scene(pi->second, peer, tmp+"/x", aitta, sig, a,
					parent, dup);
			// [ALPHA_KIT_PACKAGES_PUBLIC] the version that made it, when
			// another
			json::json_error_t e;
			if(!why.empty())
				why += interface::aitta::made_with(json::load_file(
						(tmp+"/x/meta.json").c_str(), &e));
		}
		interface::fs::remove_all(tmp);
		return why;
	}

	// [KIT_SCENE_DUPLICATE] (kit_plan 4z37u) A scene copied beside itself,
	// under the scene it is under: scene_files()'s package added back as
	// import_scene() adds one (the next free name, world_2; new ids; its
	// World's edits; one undo), as a copy (its dup); scene "": the
	// builder's. a: kit:scene's answer
	// simplified: through a zip, so a scene past an import's caps (its
	// package's MiB, composition.json's 4, edits.bin's 16) is refused as its
	// export would be; a copy straight from the entities and the World's
	// rows is the upgrade
	ss_ Module::duplicate_scene(size_t peer, ss_ scene, json::Value &a)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return "the app has not placed the player";
		if(scene.empty())
			scene = pi->second.scene;
		sv_<std::pair<ss_, ss_>> files;
		ss_ why;
		if(!scene_files(author_of(pi->second), scene, files, why))
			return why;
		const sv_<uint64_t> chain = scene_chain(scene);
		return add_scene_data(peer, interface::aitta::zip_files(files), a,
				chain.size() > 2 ? m_entities[chain[1]].name : "", true);
	}

	// A scene package unpacked in dir, added as a new scene: its name the
	// next free one of its own (track, track_2, ...); its entities new ids,
	// each link and entity parameter onto one outside it made the entity of
	// that name here (the first by id), none: left out and listed in a's
	// "dropped"; its custom types the project lacks added, one it has kept
	// as the project's ("kept", the difference logged); its rows checked as
	// a template's (import_rows()), one of a key the project has kept as the
	// project's (named at the end of what where it differs, the builder's
	// line and an agent's answer); its World's edits put in. One undo takes its entities away
	// (its World, rows and types stay, as New scene's World). "" when added
	// simplified: a refusal after its types went in leaves them (the
	// builder deletes them in the types' window); a check of its entities
	// against the types before any goes in is the upgrade
	// [KIT_SCENE_DUPLICATE] dup: the package a copy of this game's scene
	// (its composition's "scene"): a link or entity parameter onto an
	// entity outside it stays onto that one (not by name); an entity outside
	// whose scene list (a choices_from "scene_list" parameter: kit/arena's
	// maps) names the scene gets the copy in it too, and each of its links
	// into the scene one into the copy's entity as well; the copy's own
	// kit/scene_info title gets its name after it. All in the one undo
	ss_ Module::import_scene(Peer &p, size_t peer, const ss_ &dir, const ss_ &aitta,
			const json::Value &sig, json::Value &a, const ss_ &parent,
			bool dup)
	{
		json::json_error_t err;
		const json::Value m = json::load_file((dir+"/meta.json").c_str(), &err);
		ss_ why = interface::aitta::check_manifest(m);
		if(!why.empty())
			return "meta.json: "+why;
		if(interface::aitta::kind_of(m) != "scene")
			return "not a scene package (\"kind\": \"scene\")";
		why = interface::aitta::template_refusal(dir);
		if(!why.empty())
			return why;
		if(interface::fs::file_size(dir+"/composition.json") > 4 << 20)
			return "composition.json: past 4 MiB";
		const json::Value c = json::load_file((dir+"/composition.json").c_str(),
				&err);
		// [KIT_API_1] (add_scene_data() names its maker)
		why = interface::aitta::kit_level_refusal(c);
		if(!why.empty())
			return why;
		read_edits(dir, &why); // [KIT_API_1] its edits' generators this build's
		if(!why.empty())
			return why;
		const json::Value es = file_versions(c, c.get("entities")),
				&outside = c.get("outside");
		// Its scene entity on the root, each other one under it
		// ([KIT_SCENE_TREE] the scenes under it too)
		std::map<uint64_t, uint64_t> up;
		std::map<uint64_t, ss_> scene_was;
		uint64_t sid = 0;
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &e = es.at(i);
			const int64_t id = json::jint(e, "id", 0);
			if(!e.is_object() || id < 2 || id > (int64_t)9e15 ||
					up.count((uint64_t)id))
				return "composition.json: entity "+itos(i)+": no id of 2 or more, "
						"or one taken";
			up[(uint64_t)id] = (uint64_t)json::jint(e, "parent", 1);
			if(jstr(e, "kind") == "player")
				return "composition.json: entity "+itos(id)+" is a player's";
			if(jstr(e, "kind") != "scene")
				continue;
			if(scene_was.size() >= 64)
				return "composition.json: more than 64 scenes";
			scene_was[(uint64_t)id] = jstr(e, "name");
			if(json::jint(e, "parent", 1) != 1)
				continue;
			if(sid)
				return "composition.json: one scene entity on the root";
			sid = (uint64_t)id;
		}
		if(!sid)
			return "composition.json: no scene entity on the root";
		for(auto &u : up){
			uint64_t at = u.first;
			for(int k = 0; at != sid && k <= 64 && up.count(at); k++)
				at = up[at];
			if(at != sid)
				return "composition.json: entity "+itos(u.first)+" is not under "
						"its scene";
		}
		if(m_entities.size() + up.size() > MAX_ENTITIES)
			return "the composition would pass "+itos(MAX_ENTITIES)+" entities";
		// [KIT_SCENE_TREE] under the scene asked for (none: the root)
		const uint64_t under = parent.empty() ? 1 : scene_id(parent);
		if(!under)
			return "no scene "+parent.substr(0, 64)+" to add it under";
		// Its name, the next free one: no scene, World or World's rows of it
		// ([KIT_SCENE_TREE] each of its scenes')
		std::map<uint64_t, ss_> scene_name;
		std::set<ss_> taken;
		for(auto &sw : scene_was){
			ss_ base = sw.first == sid ? jstr(c, "scene") : sw.second;
			if(!name_ok(base) || base.size() > 32)
				base = sw.first == sid ? jstr(m, "name") : "scene";
			base = base.substr(0, 28);
			ss_ name, row;
			for(int n = 1; n < 1000 && name.empty(); n++){
				const ss_ s = n == 1 ? base : base+"_"+itos(n);
				if(!taken.count(s) && !scene_id(s) && !m_host.scenes.count(s) &&
						!m_worlds.count(s) && s != m_host.world_scene &&
						!m_store->get("world:"+s, row) &&
						!m_store->get("decor:"+s, row) &&
						!m_store->get("regions:"+s, row) &&
						m_store->list("hm_edit:"+s+"/").empty())
					name = s;
			}
			if(name.empty())
				return "no free name of "+base;
			taken.insert(name);
			scene_name[sw.first] = name;
		}
		const ss_ name = scene_name[sid];
		// Its custom types
		json::Value kept = json::array(), dropped = json::array();
		size_t added = 0;
		for(const auto &n : interface::fs::list_directory(dir+"/types")){
			const size_t dot = n.name.find('.');
			if(dot == ss_::npos || n.name.substr(dot) != ".lua")
				continue;
			const ss_ t = "local/"+n.name.substr(0, dot),
					cp = dir+"/types/"+n.name.substr(0, dot)+".client.lua";
			const ss_ src = read_file(dir+"/types/"+n.name),
					client = interface::fs::path_exists(cp) ? read_file(cp) : "";
			auto lt = m_local_types.find(t);
			if(lt != m_local_types.end()){
				if(jstr(lt->second, "source") != src ||
						jstr(lt->second, "client") != client){
					log_i(MODULE, "The scene %s's %s differs from the project's "
							"(%zu bytes, the project's %zu): the project's kept",
							cs(name), cs(t), src.size(),
							jstr(lt->second, "source").size());
					kept.append(t);
				}
				continue;
			}
			why = local_refusal(t, src, client);
			if(why.empty()){
				json::Value r = json::object();
				r.set("source", src);
				r.set("client", client);
				r.set("by", "the scene "+name);
				ss_ what;
				why = install_local(t, r, what);
			}
			if(!why.empty())
				return "its type "+t+": "+why;
			send_state_all();
			added++;
		}
		// Its rows, loaded
		size_t textures = 0, took = 0, left = 0, rows_kept = 0;
		std::set<ss_> differ;
		import_rows(dir, true, textures, took, left, rows_kept, &differ);
		if(took){
			load_builder_voxels();
			load_items();
			send_item_types(-1);
			load_sounds();
			send_sounds(-1);
			load_prefab_palette();
		}
		// Its entities, new ids (not taken if refused)
		const uint64_t next0 = m_next_id;
		std::map<uint64_t, uint64_t> ids;
		for(unsigned i = 0; i < es.size(); i++)
			ids[(uint64_t)json::jint(es.at(i), "id", 0)] = m_next_id++;
		auto onto = [&](uint64_t to, const ss_ &label){
			if(to <= 1 || ids.count(to))
				return to <= 1 ? to : ids[to];
			auto ex = m_entities.find(to);
			if(dup && ex != m_entities.end() && authored(ex->second))
				return to;
			const ss_ n = jstr(outside, itos(to).c_str());
			for(auto &e : m_entities)
				if(!n.empty() && e.second.name == n && authored(e.second))
					return e.first;
			dropped.append(label+" "+(n.empty() ? "entity "+itos(to) : n));
			return (uint64_t)0;
		};
		sv_<std::pair<uint64_t, json::Value>> change;
		for(unsigned i = 0; i < es.size(); i++){
			json::Value e = es.at(i).deepcopy();
			const uint64_t was = (uint64_t)json::jint(e, "id", 0);
			const ss_ en = jstr(e, "name").empty() ? "entity "+itos(was) :
					jstr(e, "name");
			e.set("id", (int64_t)ids[was]);
			e.set("parent", (int64_t)(was == sid ? under : ids[up[was]]));
			if(scene_name.count(was))
				e.set("name", scene_name[was]);
			const json::Value &bt = e.get("built");
			if(bt.is_object() && ids.count((uint64_t)json::jint(bt, "by", 0))){
				json::Value b = bt.deepcopy();
				b.set("by", (int64_t)ids[(uint64_t)json::jint(bt, "by", 0)]);
				e.set("built", b);
			} else {
				e.del_key("built");
			}
			json::Value comps = e.get("components").is_array() ?
					e.get("components").deepcopy() : json::array();
			// [KIT_SCENE_TREE] Its rules from above (scene_files()) only where
			// the game has none above where it goes: the game's own kept, as
			// its types are
			if(up[was] == sid && en == "Rules from above" &&
					!e.get("pos").is_array() && jstr(e, "kind").empty()){
				json::Value own = json::array();
				for(unsigned k = 0; k < comps.size(); k++){
					const ss_ t = full_type(jstr(comps.at(k), "type"));
					if(!scene_instance(t, parent))
						own.append(comps.at(k));
					else
						log_i(MODULE, "The scene %s's %s from above: the game's own "
								"kept", cs(name), cs(t));
				}
				if(!own.size())
					continue;
				comps = own;
			}
			for(unsigned k = 0; k < comps.size(); k++){
				json::Value cj = comps.at(k), ls = json::array(),
						ps = cj.get("params").is_object() ?
						cj.get("params").deepcopy() : json::object();
				const json::Value &was_ls = cj.get("links");
				for(unsigned l = 0; l < was_ls.size(); l++){
					json::Value lj = was_ls.at(l).deepcopy();
					// (one by name alone, "to_name": as it is)
					if(!json::jint(lj, "to", 0) && !jstr(lj, "to_name").empty()){
						ls.append(lj);
						continue;
					}
					const uint64_t to = onto((uint64_t)json::jint(lj, "to", 0),
							en+"'s link "+jstr(lj, "output").substr(0, 64)+" to");
					if(!to)
						continue;
					lj.set("to", (int64_t)to);
					ls.append(lj);
				}
				for(const ss_ &pk : entity_params(full_type(jstr(cj, "type")))){
					const json::Value &v = ps.get(pk);
					if(v.is_number() && v.as_number() >= 1 && v.as_number() < 9e15)
						ps.set(pk, (int64_t)onto((uint64_t)v.as_number(),
								en+"'s "+pk+","));
				}
				cj.set("links", ls);
				cj.set("params", ps);
				comps.set_at(k, cj);
			}
			// [KIT_SCENE_DUPLICATE] the copy's title its own in a scene list
			for(unsigned k = 0; dup && up[was] == sid && !e.get("pos").is_array() &&
					k < comps.size(); k++){
				json::Value cj = comps.at(k), ps = cj.get("params");
				if(full_type(jstr(cj, "type")) != "kit/scene_info" ||
						jstr(ps, "title").empty())
					continue;
				ps.set("title", jstr(ps, "title")+" ("+name+")");
				cj.set("params", ps);
				comps.set_at(k, cj);
			}
			e.set("components", comps);
			change.push_back(std::make_pair(ids[was], e));
		}
		// [KIT_SCENE_DUPLICATE] the scene lists naming it
		const ss_ orig = jstr(c, "scene");
		for(auto &x : m_entities){
			if(!dup)
				break;
			bool lists = false;
			for(const Instance &in : x.second.comps){
				auto ty = m_types.find(in.type);
				const json::Value &decl = ty == m_types.end() ? json::Value() :
						ty->second.decl.get("params");
				for(json::Iterator it(decl); decl.is_object() && it; ++it)
					lists = lists || jstr(*it, "choices_from") == "scene_list";
			}
			if(!lists || !authored(x.second))
				continue;
			// (entity_json()'s parts are the entity's own)
			json::Value e = entity_json(x.second).deepcopy(),
					comps = e.get("components");
			bool changed = false;
			for(unsigned k = 0; k < comps.size(); k++){
				json::Value cj = comps.at(k), ps = cj.get("params");
				auto ty = m_types.find(jstr(cj, "type"));
				if(ty == m_types.end())
					continue;
				const json::Value &decl = ty->second.decl.get("params");
				bool named = false;
				for(json::Iterator it(decl); decl.is_object() && it; ++it){
					if(jstr(*it, "choices_from") != "scene_list" ||
							!ps.get(it.key()).is_string())
						continue;
					const ss_ v = ps.get(it.key()).as_string();
					bool has = false;
					for(size_t i = 0; i <= v.size() && !has;){
						size_t e2 = v.find_first_of(", ", i);
						e2 = e2 == ss_::npos ? v.size() : e2;
						has = v.substr(i, e2 - i) == orig;
						i = e2 + 1;
					}
					if(!has)
						continue;
					ps.set(it.key(), v+", "+name);
					named = true;
				}
				if(!named)
					continue;
				json::Value ls = cj.get("links");
				for(unsigned l = 0, n = ls.size(); l < n; l++){
					const uint64_t to = (uint64_t)json::jint(ls.at(l), "to", 0);
					if(!ids.count(to))
						continue;
					json::Value lj = ls.at(l).deepcopy();
					lj.set("to", (int64_t)ids[to]);
					ls.append(lj);
				}
				cj.set("params", ps);
				cj.set("links", ls);
				comps.set_at(k, cj);
				changed = true;
			}
			if(!changed)
				continue;
			e.set("components", comps);
			change.push_back(std::make_pair(x.first, e));
		}
		// [KIT_SCENE_ADD_LIVE] Running: in unlisted (its kit/scene_info's
		// listed off), for its builder to try and then list
		bool unlisted = false;
		std::set<int64_t> new_scenes;
		for(auto &sn : scene_name)
			new_scenes.insert((int64_t)ids[sn.first]);
		for(auto &ch : change){
			if(!m_session.running || !new_scenes.count(json::jint(ch.second,
					"parent", 0)))
				continue;
			json::Value comps = ch.second.get("components");
			for(unsigned k = 0; comps.is_array() && k < comps.size(); k++){
				json::Value cj = comps.at(k);
				if(full_type(jstr(cj, "type")) != "kit/scene_info")
					continue;
				json::Value ps = cj.get("params");
				const bool was_listed = !ps.get("listed").is_boolean() ||
						ps.get("listed").is_true();
				ps.set("listed", false);
				cj.set("params", ps);
				comps.set_at(k, cj);
				unlisted = unlisted || was_listed;
			}
			ch.second.set("components", comps);
		}
		// [KIT_SINGLE] (a new scene's own are its; a package with two of one)
		if(!single_check(change, why)){
			m_next_id = next0;
			return why;
		}
		// Each as Kit takes it, before any goes in
		for(auto &ch : change)
			m_pending_ids.insert(ch.first);
		for(auto &ch : change){
			Entity n;
			if(!entity_from_json(ch.second, n, why))
				break;
		}
		m_pending_ids.clear();
		for(auto &sn : scene_name)
			if(why.empty() && !m_host.scenes.count(sn.second))
				make_scene(sn.second, why);
		if(!why.empty()){
			m_next_id = next0;
			return why;
		}
		// Its World's edits, under its name: the heightmap's and the
		// decorations' rows before its World starts, the cells after
		// ([KIT_SCENE_TREE] each scene's, from its name in the package; the
		// top's the package's "scene")
		const json::Value edits = read_edits(dir);
		json::Value ed = json::object(), sc = json::object();
		for(auto &sn : scene_name){
			const ss_ from = sn.first == sid ? jstr(c, "scene") :
					scene_was[sn.first];
			if(edits.get("scenes").get(from).is_object())
				sc.set(sn.second, edits.get("scenes").get(from));
		}
		ed.set("materials", edits.get("materials"));
		ed.set("scenes", sc);
		size_t samples = 0, decors = 0;
		import_hm(ed, samples, decors);
		commit(change, &m_undo[p.name]);
		for(auto &sn : scene_name){
			ss_ hwhy;
			if(!m_worlds.count(sn.second) && !m_host.world_scene.empty() &&
					!host_world_of(sn.second, hwhy))
				warn("scene "+sn.second+": "+hwhy);
		}
		// [KIT_SCENE_ADD_LIVE] Running: its sections over ticks, the round's
		// own ticks between
		import_cells(ed, m_session.running);
		world_check(p.name);
		ss_ what = "the scene "+name+(scene_name.size() > 1 ? " (and "+
				itos(scene_name.size() - 1)+" under it)" : ss_())+
				(under > 1 ? " under "+parent : ss_())+(dup ? " (a copy of "+orig :
				" ("+jstr(m, "author")+"/"+jstr(m, "name")+" "+jstr(m, "version"))+
				(aitta.empty() ? ss_() : " from "+
				interface::aitta::aitta_host(aitta))+"): "+
				itos(change.size())+" entities, "+itos(dropped.size())+
				" links or entity parameters left out, "+itos(added)+
				" types added, "+itos(kept.size())+" kept as the game's, "+
				itos(took)+" rows ("+itos(rows_kept)+" kept as the game's, "+
				itos(left)+" refused), "+itos(textures)+" textures, "+
				itos(samples)+" heightmap samples, "+itos(decors)+" decorations";
		// The rows kept as the game's that differ from the scene's, for the
		// builder to edit: the first 5 named
		if(!differ.empty()){
			what += "; "+itos(differ.size())+(differ.size() == 1 ? " differs" :
					" differ")+" from the game's:";
			size_t i = 0;
			for(const ss_ &k : differ)
				if(i++ < 5)
					what += (i > 1 ? ", " : " ")+k.substr(0, 129);
			if(differ.size() > 5)
				what += " and "+itos(differ.size() - 5)+" more";
		}
		log_i(MODULE, "%s adds %s%s", cs(p.name), cs(what), unlisted ?
				" (Running: unlisted)" : "");
		for(unsigned i = 0; i < dropped.size(); i++)
			log_i(MODULE, "The scene %s: left out: %s", cs(name),
					cs(dropped.at(i).as_string()));
		m_edit_what = "Added "+what;
		history(p.name, m_edit_what);
		a.set("what", what);
		a.set("scene", name);
		json::Value names_j = json::array();
		for(auto &sn : scene_name)
			names_j.append(sn.second);
		a.set("scenes", names_j);
		a.set("unlisted", unlisted);
		a.set("game", jstr(m, "game"));
		a.set("dropped", dropped);
		a.set("kept", kept);
		// The key its Aitta says is its author's, asked on a thread
		if(!aitta.empty()){
			const ss_ id = "scene:"+name;
			if(vouch_listed(aitta)){
				m_scene_vouch[id] = std::make_pair(peer, jstr(m, "author")+"@"+
						interface::aitta::aitta_host(aitta));
				vouch_thread(id, aitta, jstr(sig, "key"), jstr(m, "author"),
						m_local_peers.count(peer) != 0);
			} else {
				log_i(MODULE, "The scene %s: unverified, kit_vouch does not ask "
						"%s", cs(name), cs(aitta));
			}
		}
		go_to_scene(p, peer, name);
		return "";
	}

	// {"op": "export_project"}: "kit:project_export", the file's name
	// ("<project>.template.zip"), a 0 byte and the zip
	void Module::export_project(size_t peer, const Peer &p,
			std::function<void(const ss_&)> refuse)
	{
		sv_<std::pair<ss_, ss_>> files;
		ss_ why;
		if(!project_files(p, files, why))
			return refuse(why);
		const ss_ zip = interface::aitta::zip_files(files);
		network::send(m_server, peer, "kit:project_export", m_host.project+
				".template.zip"+ss_(1, '\0')+zip);
	}

	// An export's rows (import_export()'s); a row of a key the project has
	// stays the project's, the export's left out (counted in kept; one that
	// differs, its version aside, logged and its key put in differ). keep: a
	// scene's ([KIT_SCENE_PACKAGES]), for the log's words
	void Module::import_rows(const ss_ &dir, bool keep, size_t &textures,
			size_t &took, size_t &left, size_t &kept,
			std::set<ss_> *differ)
	{
		const char *from = keep ? "scene" : "template";
		sv_<std::pair<ss_, ss_>> renamed;
		for(const auto &n : interface::fs::list_directory(dir+"/textures")){
			ss_ why;
			const ss_ name = n.is_directory ? ss_() :
					store_texture(read_file(dir+"/textures/"+n.name), why);
			if(name.empty()){
				log_w(MODULE, "The %s's texture %s: %s", from, cs(n.name), cs(why));
				continue;
			}
			textures++;
			if(name != "kit/up/"+n.name)
				renamed.push_back({"kit/up/"+n.name, name});
		}
		auto rows = [&](const char *file){
			ss_ s = read_file(dir+"/"+file);
			for(auto &r : renamed)
				for(size_t at = s.find(r.first); at != ss_::npos;
						at = s.find(r.first, at + r.second.size()))
					s.replace(at, r.first.size(), r.second);
			const json::Value j = json::load_string(s.c_str());
			return j.is_object() ? j : json::object();
		};
		// "<author>/<n>": a builder's (not Kit's, local or a package's key)
		auto own = [](const ss_ &k){
			const size_t sl = k.find('/');
			const ss_ a = sl == ss_::npos ? ss_() : k.substr(0, sl);
			return name_ok(a) && name_ok(k.substr(sl + 1)) && a != "local" &&
					builder_author(a) == a;
		};
		const std::set<ss_> choices = texture_choices();
		auto worn = [&](const json::Value &r, std::initializer_list<const char*>
				faces){
			for(const char *f : faces)
				if(r.get(f).is_string() && !r.get(f).as_string().empty() &&
						!choices.count(r.get(f).as_string()) &&
						!weave_texture_ok(r.get(f).as_string()))
					return false;
			return true;
		};
		auto take = [&](const ss_ &what, const ss_ &key, const ss_ &why,
				const json::Value &row){
			if(!why.empty()){
				log_w(MODULE, "The %s's %s %s: %s", from, cs(what),
						cs(key.substr(0, 129)), cs(why));
				left++;
				return;
			}
			// [KIT_SCENE_ADD_LIVE] Nothing the project has is replaced, a
			// template's either (its first start has none of them)
			ss_ had;
			if(m_store->get(what+":"+key, had)){
				// (a row that differs only by its version is the same)
				json::Value h = json::load_string(had.c_str()), r = row.deepcopy();
				for(json::Value *v : {&h, &r}){
					v->del_key("version");
					v->del_key("package");
				}
				// simplified: a differing type keeps the game's look, named
				// for the builder to edit; renaming the scene's type and
				// remapping its cells is the upgrade, if collisions show up
				if(h.stringify() != r.stringify()){
					log_i(MODULE, "The %s's %s %s differs from the project's (%zu "
							"bytes, the project's %zu): the project's kept", from,
							cs(what), cs(key.substr(0, 129)), row.stringify().size(),
							had.size());
					if(differ)
						differ->insert(key);
				}
				kept++;
				return;
			}
			m_store->set(what+":"+key, row.stringify());
			took++;
		};
		size_t n = m_store->list("voxel:").size();
		const json::Value vs = rows("voxels.json");
		for(json::Iterator it(vs); it; ++it){
			world::Material m;
			json::Value r = (*it).is_object() ? (*it).deepcopy() : json::object();
			r.del_key("package");
			// The game's own type first (m_registered has it too): kept by
			// take(), not refused as the app's or Kit's
			ss_ had;
			const bool game = m_store->get("voxel:"+it.key(), had);
			const ss_ why = !own(it.key()) ? "not a builder's <author>/<name>" :
					game ? "" :
					m_registered.count(it.key()) ? "the app's or Kit's voxel" :
					!format_ok(r, "kit_voxel") ? "not \"format\": \"kit_voxel\"" :
					!unknown_voxel_field(r).empty() ? newer_field("the voxel type "+
					it.key(), unknown_voxel_field(r)) :
					!m.parse(r) ? "not a voxel type's row" :
					!worn(r, {"texture", "top", "side", "bottom"}) ?
					"a texture no voxel or upload has" : n >= MAX_VOXEL_TYPES ?
					"past "+itos(MAX_VOXEL_TYPES)+" voxel types" : "";
			n += why.empty() && !game;
			take("voxel", it.key(), why, r);
		}
		n = m_store->list("item:").size();
		const json::Value is = rows("items.json");
		for(json::Iterator it(is); it; ++it){
			json::Value r = (*it).is_object() ? (*it).deepcopy() : json::object(),
					sheet;
			ss_ why = !own(it.key()) ? "not a builder's <author>/<name>" :
					!format_ok(r, "kit_item") ? "not \"format\": \"kit_item\"" : "";
			for(const char *f : {"format", "author", "name", "version",
					"look_data", "package"})
				r.del_key(f);
			if(why.empty() && !item_sheet(r, json::object(), sheet, why) &&
					why.empty())
				why = "not an item type's row";
			if(why.empty() && !unknown_item_field(r, sheet).empty())
				why = newer_field("the item type "+it.key(),
						unknown_item_field(r, sheet));
			if(why.empty() && !worn(sheet, {"icon"}))
				why = "an icon no voxel or upload has";
			if(why.empty() && n >= MAX_ITEM_TYPES)
				why = "past "+itos(MAX_ITEM_TYPES)+" item types";
			if(why.empty()){
				const size_t sl = it.key().find('/');
				sheet.set("format", "kit_item");
				sheet.set("author", it.key().substr(0, sl));
				sheet.set("name", it.key().substr(sl + 1));
				sheet.set("version", std::max<int64_t>(1, json::jint(*it,
						"version", 1)));
				n++;
			}
			take("item", it.key(), why, sheet);
		}
		n = m_store->list("sound:").size();
		const json::Value ss = rows("sounds.json");
		for(json::Iterator it(ss); it; ++it){
			const ss_ params = jstr(*it, "params");
			const ss_ why = !own(it.key()) ? "not a builder's <author>/<name>" :
					!sound_params_ok(params) ? "no blip1 params" :
					n >= MAX_SOUNDS ? "past "+itos(MAX_SOUNDS)+" sounds" : "";
			json::Value r = json::object();
			const size_t sl = it.key().find('/');
			r.set("params", params);
			r.set("author", it.key().substr(0, sl));
			r.set("name", it.key().substr(sl + 1));
			r.set("version", std::max<int64_t>(1, json::jint(*it, "version", 1)));
			n += why.empty();
			take("sound", it.key(), why, r);
		}
		// [KIT_TEXTURE_DESIGNER] the recipe textures
		n = m_store->list("weave:").size();
		const json::Value ws = rows("weaves.json");
		for(json::Iterator it(ws); it; ++it){
			const ss_ recipe = jstr(*it, "recipe");
			const ss_ why = !own(it.key()) ? "not a builder's <author>/<name>" :
					!weave_ok(recipe) ? "no weave1 recipe" :
					n >= MAX_WEAVES ? "past "+itos(MAX_WEAVES)+" recipe textures" : "";
			json::Value r = json::object();
			const size_t sl = it.key().find('/');
			r.set("recipe", recipe);
			r.set("author", it.key().substr(0, sl));
			r.set("name", it.key().substr(sl + 1));
			r.set("version", std::max<int64_t>(1, json::jint(*it, "version", 1)));
			n += why.empty();
			take("weave", it.key(), why, r);
		}
		const json::Value ps = rows("prefabs.json");
		for(json::Iterator it(ps); it; ++it){
			json::Value r = (*it).is_object() ? (*it).deepcopy() : json::object();
			r.del_key("package");
			ss_ why = !own(it.key()) ? "not a builder's <author>/<name>" : "";
			if(why.empty()){
				const size_t sl = it.key().find('/');
				r.set("author", it.key().substr(0, sl));
				r.set("name", it.key().substr(sl + 1));
				if(!check_prefab(r, why) && why.empty())
					why = "not a prefab";
			}
			take("prefab", it.key(), why, r);
		}
	}

	// [KIT_API_1] "" if this build's generators made what an edits.bin's
	// cells differ from (none: a file from before, taken as this build's)
	ss_ Module::edits_refusal(const json::Value &edits)
	{
		const json::Value &g = edits.get("generator");
		if(g.is_undefined() || json::jint(edits, "generator", -1) ==
				world::VERSION)
			return "";
		return "its edits were made over the terrain generators' version "+
				itos(json::jint(edits, "generator", -1))+", this Buildat's is "+
				itos(world::VERSION)+" (made with "+(json::jint(edits, "generator",
				-1) > world::VERSION ? "a newer" : "an older")+" Buildat): not "
				"taken";
	}

	// An export's edits.bin (undefined: none or not one, logged; why: a
	// refusal's, edits_refusal()'s)
	json::Value Module::read_edits(const ss_ &dir, ss_ *why)
	{
		json::Value edits;
		const ss_ z = read_file(dir+"/edits.bin");
		try {
			std::istringstream is(z, std::ios::binary);
			std::ostringstream os(std::ios::binary);
			if(!z.empty())
				interface::decompress_zlib(is, os, 64 << 20);
			edits = json::load_string(os.str().c_str());
		} catch(std::exception &e){
			log_w(MODULE, "The template's edits.bin: %s", e.what());
		}
		if(!z.empty() && (jstr(edits, "format") != "kit_world_edits" ||
				!edits.get("scenes").is_object())){
			log_w(MODULE, "The template's edits.bin: not kit_world_edits");
			edits = json::Value();
		}
		if(!edits_refusal(edits).empty()){
			log_w(MODULE, "The template's edits.bin: %s",
					cs(edits_refusal(edits)));
			if(why)
				*why = "edits.bin: "+edits_refusal(edits);
			edits = json::Value();
		}
		return edits;
	}

	// read_edits()'s heightmap samples and decorations into each scene's
	// rows, which its World takes as it starts
	void Module::import_hm(const json::Value &edits, size_t &samples, size_t &decors)
	{
		const json::Value &sc = edits.get("scenes");
		const int M = heightmap::MAX_MATERIALS, C = HM_EDIT_CHUNK;
		// [KIT_API_1] each sample's weights the file's count, this build's
		// padded with 0 or cut
		const int64_t FM = json::jint(edits, "materials", 0);
		if(FM < 1 || FM > 64){
			if(sc.is_object() && sc.size())
				log_w(MODULE, "edits.bin's heightmap: no \"materials\" of 1...64: "
						"its samples left out");
			return;
		}
		for(json::Iterator it(sc); sc.is_object() && it; ++it){
			if(!name_ok(it.key()))
				continue;
			const ss_ at = it.key() == m_host.world_scene ? "" : ":"+it.key();
			const json::Value &hm = (*it).get("hm");
			std::map<std::pair<int, int>, ss_> chunks;
			for(unsigned i = 0; hm.is_array() && i + 3 + FM <= hm.size();
					i += 3 + FM){
				int64_t v[3 + heightmap::MAX_MATERIALS] = {0};
				bool ok = true;
				for(int k = 0; k < 3 + std::min<int>(M, FM); k++){
					const json::Value &x = hm.at(i + k);
					ok = ok && x.is_number() && x.as_number() == std::floor(
							x.as_number()) && std::fabs(x.as_number()) < 5e9;
					v[k] = ok ? (int64_t)x.as_number() : 0;
					ok = ok && (k < 2 ? std::fabs((double)v[k]) <= MAX_COORD :
							k == 2 ? v[k] >= 0 && v[k] <= 0xffffffffLL :
							v[k] >= 0 && v[k] <= 255);
				}
				float h = 0;
				const uint32_t bits = (uint32_t)v[2];
				memcpy(&h, &bits, 4);
				if(!ok || !std::isfinite(h) || std::fabs(h) > MAX_COORD)
					continue;
				const int x = (int)v[0], zz = (int)v[1];
				const std::pair<int, int> ch(floor_div(x, C), floor_div(zz, C));
				char b[6 + heightmap::MAX_MATERIALS];
				b[0] = (char)(x - ch.first * C);
				b[1] = (char)(zz - ch.second * C);
				memcpy(b + 2, &h, 4);
				for(int k = 0; k < M; k++)
					b[6 + k] = (char)v[3 + k];
				chunks[ch].append(b, sizeof b);
				samples++;
			}
			for(auto &c : chunks)
				m_store->set("hm_edit"+at+"/"+itos(c.first.first)+","+
						itos(c.first.second), c.second);
			const json::Value &dj = (*it).get("decor");
			json::Value decor = json::array();
			for(unsigned i = 0; dj.is_array() && i < dj.size(); i++){
				const json::Value &r = dj.at(i);
				bool ok = r.is_array() && r.size() == 6 && r.at(0).is_string() &&
						r.at(0).as_string().size() <= 129 && r.at(5).is_true();
				for(unsigned k = 1; ok && k < 5; k++)
					ok = r.at(k).is_number() && std::fabs(r.at(k).as_number()) <=
							MAX_COORD;
				if(ok)
					decor.append(r);
			}
			if(decor.size())
				m_store->set("decor"+at, decor.stringify());
			decors += decor.size();
		}
	}

	size_t Module::cell_jobs_of(const ss_ &scene)
	{
		size_t n = 0;
		for(const CellJob &c : m_cell_jobs)
			n += c.scene == scene;
		return n;
	}

	// Each section generated and its cells put over it (its World's
	// diff_generator(), as an export compared them)
	void Module::put_sections(World *wd, const sv_<CellJob> &jobs)
	{
		WorldScope ws(m_w, wd);
		up_<world::Generator> g = diff_generator();
		voxelworld::access(m_server, wd->world_scene,
				[&](voxelworld::Instance *w){
			for(const CellJob &s : jobs){
				const pv::Vector3DInt16 sp(std::get<0>(s.section),
						std::get<1>(s.section), std::get<2>(s.section));
				const pv::Region r = w->get_section_region_voxels(sp);
				interface::VoxelVolume vol(r);
				g->generate(wd->world_scene, sp, vol);
				for(auto &c : s.cells)
					vol.setVoxelAt((int)c[0], (int)c[1], (int)c[2],
							interface::VoxelInstance((uint32_t)c[3]));
				w->set_section_generated(sp);
				w->set_volume(vol, true);
				if(wd->sky)
					w->relight_region_later(r);
			}
		});
	}

	void Module::cell_jobs_tick()
	{
		for(size_t n = 0; n < CELL_JOBS_PER_TICK && !m_cell_jobs.empty(); n++){
			const CellJob job = m_cell_jobs.front();
			m_cell_jobs.pop_front();
			World *wd = world_named(job.scene);
			if(wd && wd->world_scene)
				put_sections(wd, {job});
			if(!cell_jobs_of(job.scene))
				log_i(MODULE, "World %s: ready, its edited sections in",
						cs(job.scene));
		}
	}

	// later ([KIT_SCENE_ADD_LIVE]): the sections queued for
	// cell_jobs_tick(), not put in now
	void Module::import_cells(const json::Value &edits, bool later)
	{
		const json::Value &sc = edits.get("scenes");
		for(json::Iterator it(sc); sc.is_object() && it; ++it){
			World *wd = world_named(it.key());
			if(!wd || !wd->world_scene)
				continue;
			size_t put = 0, left = 0;
			CellsBy by;
			if(!edit_cells(wd, *it, by, put, left))
				continue;
			sv_<CellJob> jobs;
			for(auto &s : by)
				jobs.push_back({it.key(), s.first, s.second});
			if(later)
				m_cell_jobs.insert(m_cell_jobs.end(), jobs.begin(), jobs.end());
			else
				put_sections(wd, jobs);
			log_i(MODULE, "World %s: the template's %zu edited cells in %zu "
					"sections (%zu left out)%s", cs(it.key()), put, by.size(), left,
					later && !jobs.empty() ? ", put in over ticks" : "");
		}
	}

	bool Module::edit_cells(World *wd, const json::Value &sj, CellsBy &by, size_t &put,
			size_t &left)
	{
		const json::Value &names = sj.get("names"), &cells = sj.get("cells");
		if(!names.is_array() || !cells.is_array())
			return false;
		voxelworld::access(m_server, wd->world_scene,
				[&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			const uint32_t sm = state_mask(f);
			sv_<int64_t> ids;
			for(unsigned i = 0; i < names.size(); i++){
				interface::VoxelName vn;
				vn.block_name = names.at(i).is_string() ?
						names.at(i).as_string() : "";
				const interface::VoxelDefinition *d = reg->get(vn);
				ids.push_back(d ? (int64_t)d->id : -1);
			}
			const int S = wd->section_size;
			for(unsigned i = 0; i + 5 <= cells.size(); i += 5){
				int64_t c[5];
				bool ok = true;
				for(unsigned k = 0; k < 5; k++){
					const json::Value &x = cells.at(i + k);
					ok = ok && x.is_number() && std::fabs(x.as_number()) < 5e9;
					c[k] = ok ? (int64_t)x.as_number() : 0;
				}
				const int sx = floor_div((int)c[0], S), sy = floor_div((int)c[1],
						S), sz = floor_div((int)c[2], S);
				ok = ok && c[3] >= 0 && c[3] < (int64_t)ids.size() &&
						ids[c[3]] >= 0 && c[4] >= 0 && c[4] <= 0xffffffffLL &&
						std::fabs((double)c[0]) <= MAX_COORD &&
						std::fabs((double)c[1]) <= MAX_COORD &&
						std::fabs((double)c[2]) <= MAX_COORD &&
						sx >= -WORLD_SECTIONS_XZ && sx < WORLD_SECTIONS_XZ &&
						sz >= -WORLD_SECTIONS_XZ && sz < WORLD_SECTIONS_XZ &&
						sy >= WORLD_SECTION_Y0 && sy <= WORLD_SECTION_Y1;
				if(!ok){
					left++;
					continue;
				}
				uint32_t word = (uint32_t)c[4] & sm;
				f.id.set(word, (uint32_t)ids[c[3]]);
				by[std::make_tuple(sx, sy, sz)].push_back({{c[0], c[1], c[2],
						(int64_t)word}});
				put++;
			}
		});
		return true;
	}

	// The World's parameters: the first World on the current World's
	// scene ([KIT_SCENES]; before, on the root), over its type's defaults
	// (the app's among them); none: the defaults, [KIT_NO_WORLD] their
	// surface "none" (no ground) unless the app's defaults are a World
	json::Value Module::world_params()
	{
		json::Value out = json::object();
		ss_ type;
		const Instance *in = nullptr;
		const uint64_t sid = scene_id(m_w->name);
		for(auto &p : m_entities){
			if(!sid || p.second.parent != sid || p.second.has_pos || in)
				continue;
			for(const Instance &i : p.second.comps)
				if(m_types.count(i.type) && m_types[i.type].world){
					in = &i;
					break;
				}
		}
		type = in ? in->type : ss_("kit/terrain");
		if(!m_types.count(type))
			return out;
		const json::Value &pd = m_types[type].decl.get("params");
		if(pd.is_object())
			for(json::Iterator it(pd); it; ++it){
				const json::Value &v = in ? in->params.get(it.key()) :
						json::Value();
				out.set(it.key(), v.is_undefined() ? (*it).get("default") : v);
			}
		if(!in && !m_host.world_default)
			out.set("surface", "none");
		// [KIT_MATERIAL_SETS] A package's set pinned by its version (and
		// its bases'): an upgrade is a change of the World's, applied as
		// one (sections nobody wrote generated again)
		const ss_ set = jstr(out, "materials");
		if(!set.empty()){
			json::Value j;
			ss_ pin, why;
			material_json(set, j, pin, why);
			out.set("materials_pin", pin);
		}
		return out;
	}

	// A builder is told: the World's refusals and seams
	void Module::warn(const ss_ &text)
	{
		log_w(MODULE, "World: %s", cs(text));
		sv_<size_t> to;
		for(auto &p : m_peers)
			if(can_edit(p.first))
				to.push_back(p.first);
		network::access(m_server, [&](network::Interface *inetwork){
			for(size_t peer : to)
				inetwork->send(peer, "kit:warning", "World: "+text);
		});
	}

	// [KIT_SCENES] The app asked for a scene of this name (Host::make_scene)
	bool Module::make_scene(const ss_ &name, ss_ &why)
	{
		if(!m_host.make_scene){
			why = "scene "+name+": the app has none of that name";
			return false;
		}
		// [KIT_SESSIONS_1] a session's, "<name>~<id>" to the app
		main_context::SceneReference ref = m_host.make_scene(
				app_scene(name, m_active), this);
		if(!ref){
			why = "scene "+name+": the app made none";
			return false;
		}
		m_host.scenes[name] = ref;
		if(m_active)
			session_scene(name, ref);
		else if(m_session.running)
			watch_scene(name, ref, true);
		root_ui_into(name, ref);
		log_i(MODULE, "Scene %s made by the app", cs(name));
		return true;
	}

	// [KIT_SCENES] The scene entity of this name (0: none)
	uint64_t Module::scene_id(const ss_ &name)
	{
		if(name.empty())
			return 0;
		const auto &by = scene_index().by_name;
		auto it = by.find(name);
		return it == by.end() ? 0 : it->second;
	}

	// [KIT_ENT_PERF] Made again when m_scan_gen moves or after scene_moved()
	const Module::SceneIndex& Module::scene_index()
	{
		if(m_scene_gen == m_scan_gen)
			return m_scene_index;
		m_scene_gen = m_scan_gen;
		m_scene_index.by_name.clear();
		m_scene_index.loose.clear();
		for(auto &p : m_entities){
			const Entity &e = p.second;
			// (the first in id order kept, as the scan found it)
			if(e.kind == "scene" && !e.name.empty())
				m_scene_index.by_name.emplace(e.name, p.first);
			if(!e.has_pos)
				m_scene_index.loose[e.parent].push_back(p.first);
		}
		return m_scene_index;
	}

	const sv_<uint64_t>& Module::scene_loose(uint64_t parent)
	{
		static const sv_<uint64_t> none;
		const auto &l = scene_index().loose;
		auto it = l.find(parent);
		return it == l.end() ? none : it->second;
	}

	World *Module::world_at(main_context::SceneReference ref)
	{
		if(!ref)
			return nullptr;
		for(auto &w : m_worlds)
			if(w.second.world_scene == ref)
				return &w.second;
		return nullptr;
	}

	// [KIT_SCENES] A World on the root (before every scene owned its own)
	// moved onto the main scene
	bool Module::migrate_root_world()
	{
		const uint64_t main = scene_id(m_host.world_scene);
		if(!main)
			return false;
		bool moved = false;
		for(auto &p : m_entities){
			Entity &e = p.second;
			if(e.parent != 1 || e.has_pos)
				continue;
			for(const Instance &i : e.comps)
				if(m_types.count(i.type) && m_types[i.type].world){
					e.parent = main;
					scene_moved();
					moved = true;
					log_i(MODULE, "World: entity %llu moved from the root onto "
							"the scene %s", (unsigned long long)e.id,
							cs(m_host.world_scene));
					break;
				}
		}
		return moved;
	}

	// [KIT_MATERIAL_SETS] A material set as JSON (terrain.h's format): ""
	// the app's (Host::materials, else Kit's own), "kit/default" Kit's own,
	// else an installed package's ("<fp>/<name>"), the sets it extends
	// under it (world::merge_sets). pin: the packages and their versions,
	// what the World's row keeps
	bool Module::material_json(const ss_ &id, json::Value &out, ss_ &pin, ss_ &why,
			int depth)
	{
		if(id.empty() || id == "kit/default"){
			const ss_ ms = !id.empty() || m_host.materials.empty() ?
					read_file(m_server->get_module_path(MODULE)+
					"/materials.json") : m_host.materials;
			out = json::load_string(ms.c_str());
			return true;
		}
		auto pk = m_packages.find(id);
		// [KIT_SET_UPGRADE_BREAKS] an upgrade's set tried in its place
		auto tr = m_set_trial.find(id);
		const json::Value set = tr != m_set_trial.end() ? tr->second :
				pk == m_packages.end() ? json::Value() :
				pk->second.get("materials");
		if(!set.is_object()){
			why = "no material set "+shown(id)+" is installed";
			return false;
		}
		// A dependency loop (an upgrade may make one) ends here
		if(depth >= 8){
			why = shown(id)+" extends sets 8 deep (a loop?)";
			return false;
		}
		pin = id+" "+jstr(pk->second, "version")+(pin.empty() ? "" :
				" < "+pin);
		const ss_ base = jstr(set, "extends");
		if(base.empty()){
			out = set;
			return true;
		}
		json::Value b;
		if(!material_json(base, b, pin, why, depth + 1))
			return false;
		out = world::merge_sets(b, set);
		return true;
	}

	// [KIT_SET_UPGRADE_BREAKS] Why package id's set `set` in place of its
	// installed one would break a World made of it ("": none would)
	ss_ Module::set_breaks(const ss_ &id, const json::Value &set)
	{
		ss_ out;
		for(auto &w : m_worlds){
			if(!out.empty() || !w.second.world_scene || !scene_id(w.first))
				continue;
			WorldScope ws(m_w, &w.second);
			const json::Value params = world_params();
			const ss_ uses = jstr(params, "materials_pin");
			if(!(uses.compare(0, id.size() + 1, id+" ") == 0 ||
					uses.find(" < "+id+" ") != ss_::npos))
				continue;
			m_set_trial[id] = set;
			world::MaterialSet ms;
			ss_ pin, why;
			world::Params p;
			p.from(params);
			if(material_set(jstr(params, "materials"), ms, pin, why))
				why = set_refusal(p, ms);
			m_set_trial.clear();
			if(!why.empty())
				out = "it would break the World of scene "+w.first+": "+why;
		}
		return out;
	}

	bool Module::material_set(const ss_ &id, world::MaterialSet &out, ss_ &pin,
			ss_ &why)
	{
		json::Value j;
		if(!id.empty() && !m_host.material_sets){
			why = "this app binds its own materials (no material set packages)";
			return false;
		}
		if(!material_json(id, j, pin, why))
			return false;
		out = world::MaterialSet();
		if(!out.parse(j, why))
			return false;
		if(!id.empty())
			out.name = shown(id);
		return true;
	}

	bool Module::host_world(ss_ &why)
	{
		if(m_host.world_scene.empty())
			return true;
		if(!m_host.scenes.count(m_host.world_scene)){
			why = "the World's scene "+m_host.world_scene+" is not one of the app's";
			return false;
		}
		world::MaterialSet app;
		ss_ mwhy, pin;
		if(!material_set("", app, pin, mwhy)){
			why = "the material set: "+mwhy;
			return false;
		}
		if(migrate_root_world())
			m_store->set("authored", authored_json().stringify());
		// The main scene's first, so that a refusal elsewhere is told in it
		if(!host_world_of(m_host.world_scene, why))
			return false;
		for(auto &e : m_entities)
			if(e.second.kind == "scene" && e.second.name != m_host.world_scene)
				if(!host_world_of(e.second.name, why))
					return false;
		m_w = &m_worlds[m_host.world_scene];
		return true;
	}

	// One scene's World made and applied (hosting, a new scene)
	bool Module::host_world_of(const ss_ &name, ss_ &why)
	{
		auto si = m_host.scenes.find(name);
		if(si == m_host.scenes.end()){
			why = "scene "+name+": the app has none of that name";
			return false;
		}
		World &wd = m_worlds[name];
		wd.name = name;
		wd.world_scene = si->second;
		WorldScope ws(m_w, &wd);
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			m_w->section_size = w->get_section_size_voxels().getX();
		});
		ss_ row;
		if(m_store->get(world_row("world"), row)){
			const json::Value r = json::load_string(row.c_str());
			m_w->world_applied = r.get("params").deepcopy();
			world::Params was;
			was.from(m_w->world_applied);
			// [KIT_HM_ORIGIN] a heightmap World saved before maps had an
			// origin keeps its map at the world's origin (the row says so
			// from its next write on)
			const json::Value &an = r.get("hm_anchor");
			m_w->hm_corner = an.is_string() ? an.as_string() == "corner" :
					was.heightmap();
			const int64_t v = json::jint(r, "version", 0);
			if(!was.finite() && !was.heightmap() &&
					v != world::generator_version(was.generator)){
				why = "the save's infinite world is the "+was.generator+
						" generator's version "+itos(v)+", this build's is "+
						itos(world::generator_version(was.generator));
				return false;
			}
			m_w->wp = was;
		}
		ss_ awhy;
		if(!apply_world(world_params(), "", true, awhy)){
			// The save's own World again, else nothing generated
			warn("not applied: "+awhy);
			if(m_w->world_applied.is_object() &&
					!apply_world(m_w->world_applied, "", true, awhy)){
				why = "the World: "+awhy;
				return false;
			}
		}
		return true;
	}

	// The World's parameters changed (an edit, an undo): applied (true: one
	// was)
	bool Module::world_check(const ss_ &by)
	{
		bool any = false;
		// [KIT_SCENES] each scene's
		for(auto &w : m_worlds){
			if(!scene_id(w.first))
				continue;
			WorldScope ws(m_w, &w.second);
			any = world_check_one(by) || any;
		}
		return any;
	}

	bool Module::world_check_one(const ss_ &by)
	{
		if(!m_w->world_scene)
			return false;
		const json::Value p = world_params();
		if(p.stringify() == m_w->world_applied.stringify())
			return false;
		ss_ why;
		if(!apply_world(p, by, false, why))
			warn("not applied: "+why);
		return true;
	}

	// Why a World of these parameters cannot be made of the set ("": it
	// can): its biome, the roles its generator needs, a heightmap's layers
	ss_ Module::set_refusal(const world::Params &p, const world::MaterialSet &ms)
	{
		auto bi = ms.biomes.find(p.biome);
		if(bi == ms.biomes.end())
			return "no biome \""+p.biome+"\" in the material set "+ms.name;
		const world::Biome &b = bi->second;
		// The roles the generator needs, each a voxel by its biome
		sv_<ss_> need;
		// [KIT_RTS] underground: its soil and rock (hard, ore and
		// cave_floor stone where the biome has none)
		if(p.generator == "underground")
			need = {"filler", "stone"};
		else if(p.generator != "empty")
			need = {"top", "filler", "stone", "riverbed"};
		if(p.generator == "underground" && p.border == "water")
			need.push_back("riverbed");
		if(p.generator == "noise" || p.generator == "valleys" ||
				p.border == "water" || (p.generator == "flat" &&
				p.sea_level > p.level))
			need.push_back("water");
		if(p.border == "wall")
			need.push_back("stone");
		for(const ss_ &r : need)
			if(ms.resolve(b, r).empty())
				return "the "+p.generator+" generator needs the role "+r+
						", which biome "+p.biome+" has none of (material set "+
						ms.name+")";
		if(p.heightmap())
			for(const char *r : {"top", "stone", "riverbed"}){
				const ss_ v = ms.resolve(b, r);
				auto m = ms.voxels.find(v);
				if(m == ms.voxels.end() || m->second.layer < 0)
					return v+" ("+r+") has no heightmap layer";
			}
		return "";
	}

	sp_<const world::Flatten> Module::flatten_boxes(const world::Params &p)
	{
		AtRest rest(m_at_rest);
		sp_<world::Flatten> f = std::make_shared<world::Flatten>();
		for(auto &it : m_entities){
			const Entity &e = it.second;
			ZoneShape z;
			if(e.made || !e.kind.empty() || !e.has_pos ||
					scene_of(e) != m_w->world_scene || !look_zone(e, z))
				continue;
			if(z.lo[1] > p.level + FLAT_BAND || z.hi[1] < p.level - FLAT_BAND)
				continue;
			f->add((float)z.lo[0], (float)z.lo[2], (float)z.hi[0],
					(float)z.hi[2]);
		}
		if(f->boxes.empty())
			return nullptr;
		log_i(MODULE, "World: the noise flat round %zu parts", f->boxes.size());
		return f;
	}

	bool Module::apply_world(const json::Value &params, const ss_ &by, bool first,
			ss_ &why)
	{
		world::Params p;
		p.from(params);
		// [KIT_MATERIAL_SETS] its material set, the one world_params() pinned
		world::MaterialSet ms;
		ss_ pin;
		const ss_ set_id = jstr(params, "materials");
		bool fell_back = false;
		if(!material_set(set_id, ms, pin, why)){
			// [KIT_SET_MISSING_NO_HOST] Hosting, a set not here (or broken):
			// the app's, the biome its first where it has not that one; the
			// ground as the save has it (nothing generated again), so it is
			// the set's again once it is installed
			if(!first || set_id.empty())
				return false;
			fell_back = true;
			warn("material set "+shown(set_id)+": "+why+"; the app's set "
					"used until it is installed");
			why.clear();
			if(!material_set("", ms, pin, why))
				return false;
			if(!ms.biomes.count(p.biome) && !ms.biomes.empty()){
				warn("no biome \""+p.biome+"\" in the app's set; "+
						ms.biomes.begin()->first+" used");
				p.biome = ms.biomes.begin()->first;
			}
		}
		why = set_refusal(p, ms);
		if(!why.empty())
			return false;
		const world::Biome &b = ms.biomes.find(p.biome)->second;
		if(p.heightmap() && !p.finite()){
			why = "a heightmap surface is finite only";
			return false;
		}
		if(!p.heightmap() && p.finite() && (p.width > world::MAX_FINITE_VOXELS
				|| p.depth > world::MAX_FINITE_VOXELS)){
			why = "a finite voxel map is "+itos(world::MAX_FINITE_VOXELS)+
					" cells a side at most";
			return false;
		}
		if(p.generator == "valleys" && !m_server->has_module("luanti_mapgen")){
			why = "the valleys generator needs builtin/luanti_mapgen, which "
					"this server does not have";
			return false;
		}
		// The surface or a heightmap's size changed: the heightmap there
		// goes (below, once nothing refuses), the new ground replacing it
		const bool had = m_w->world_applied.is_object();
		const bool reshape = !first && had && (p.heightmap() != m_w->wp.heightmap()
				|| (p.heightmap() && (p.width != m_w->wp.width ||
				p.depth != m_w->wp.depth)));
		// [KIT_VOXEL_FORMAT] the sky light alone changed generates nothing
		const bool again = had && !fell_back && (m_w->hm_force ||
				ground_key(params) != ground_key(m_w->world_applied));
		world::Ids ids;
		ids.filler_depth = b.filler_depth;
		sv_<int> layers;
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			auto id = [&](const ss_ &name) -> interface::VoxelTypeId {
				interface::VoxelName n;
				n.block_name = name;
				const interface::VoxelDefinition *d = reg->get(n);
				if(!d && why.empty())
					why = "voxel "+name+" is not registered";
				return d ? d->id : 0;
			};
			ids.air = id("air");
			if(p.generator == "empty")
				return;
			// The roles, the decorations' structures ([KIT] stage 4f)
			world::resolve_biome(ms, b, id, ids.structs, ids);
			// [KIT_SOIL_DEPTH] the World's own (-1: the biome's)
			const int64_t soil = json::jint(params, "soil_depth", -1);
			if(soil >= 0)
				ids.filler_depth = (int)std::min<int64_t>(soil, 16);
			if(!ids.water)
				ids.water = ids.air;
		});
		if(!why.empty())
			return false;
		if(p.heightmap())
			for(const char *r : {"top", "stone", "riverbed"})
				layers.push_back(ms.voxels.find(ms.resolve(b, r))->second.layer);
		if(p.generator == "noise" && p.flatten)
			p.flat = flatten_boxes(p);
		up_<world::Heights> h(new world::Heights());
		h->p = p;
		valleys_query(*h);
		// The map's ground (finite), or the origin's (infinite): its
		// lowest and highest, and its hash, which a check compares
		const int fx = p.finite() ? p.x0() : -32, fz = p.finite() ? p.z0() : -32;
		const int fw = p.finite() ? p.width : 64, fd = p.finite() ? p.depth : 64;
		sv_<int> tops;
		h->tops(fx, fz, fw, fd, tops);
		int lo = INT_MAX, hi = INT_MIN;
		for(int t : tops)
			lo = std::min(lo, t), hi = std::max(hi, t);
		if(p.generator == "empty")
			lo = hi = p.level - 1;
		// [KIT_RTS] the underground's ground down to its floor's top
		if(p.generator == "underground")
			lo = p.level - p.height;
		uint32_t hash = world::hash_ints(tops);
		if(!p.heightmap())
			find_spawn(*h, ids);
		// The decorations over the same ground: how many, their hash
		size_t dn = 0, dwet = 0;
		uint32_t dh = 0;
		if(p.with_decorations() && !p.heightmap())
			world::scatter_hash(p, ids, tops, fx, fz, fw, fd, dn, dh, &dwet);
		// And its caves, sampled every fourth column each way: a check sees
		// that they are there and the same by the seed
		ss_ caves;
		if(p.with_caves() && !p.heightmap() && p.generator != "underground"){
			size_t n = 0, of = 0;
			for(int z = 0; z < fd; z += 4)
				for(int x = 0; x < fw; x += 4){
					const int t = tops[(size_t)z * fw + x];
					for(int y = t - world::CAVE_DEEP; y <= t - world::CAVE_TOP;
							y++, of++)
						n += world::cave_at(p.seed, fx + x, y, fz + z, t);
				}
			// [KIT_CAVE_MOUTHS] the columns open to the sky (every one), the
			// first of them, and those under the sea a tunnel reaches the
			// top of, kept shut
			size_t mouths = 0, shut = 0;
			ss_ first;
			for(int z = 0; z < fd; z++)
				for(int x = 0; x < fw; x++){
					const int t = tops[(size_t)z * fw + x];
					if(world::cave_mouth(p, fx + x, fz + z, t)){
						if(!mouths++)
							first = ", the first at ("+itos(fx + x)+","+
									itos(fz + z)+") top "+itos(t);
					} else if(!world::cave_opens(p, t) && world::cave_at(
							p.seed, fx + x, t, fz + z, t, true)){
						shut++;
					}
				}
			caves = " ("+itos(n)+" of "+itos(of)+" sampled cells; "+
					itos(mouths)+" mouths"+first+", "+itos(shut)+
					" under the sea kept shut)";
		}
		// [KIT_HEIGHTMAP_REGEN_LOSS] A heightmap about to be generated again
		// or replaced kept as the previous one (regenerate_heightmap() kept
		// it already, its edits with it)
		if(!first && had && m_w->wp.heightmap() && (again || reshape) &&
				!m_w->hm_force)
			hm_backup();
		// From here the World is made of the set (decorations' structures);
		// the old one back if the heightmap refuses
		world::MaterialSet was_set = m_w->materials;
		m_w->materials = ms;
		if(reshape && m_w->wp.heightmap()){
			// [KIT_HEIGHTMAP_REGEN_LOSS] a builder's decorations kept aside
			for(auto &d : m_w->decor)
				if(d.second.hand){
					Decor o = d.second;
					o.node = 0;
					m_w->decor_off.push_back(o);
				}
			decor_clear();
			m_w->decor_dirty = true;
			save_decor();
			heightmap::access(m_server, [&](heightmap::Interface *ih){
				ih->delete_instance(m_w->world_scene);
			});
		}
		if(p.heightmap()){
			if(!apply_heightmap(p, *h, layers, ids, again, first, hash, why)){
				m_w->materials = was_set;
				return false;
			}
			dn = m_w->decor.size();
			dh = decor_hash();
			set_world_generator(p, ids, nullptr, lo, hi);
			// The voxel ground it replaces: unloaded and forgotten (the
			// edited sections stay in the save, unloaded)
			if(reshape && !m_w->wp.heightmap()){
				// (not told; [KIT_REGEN_ANSWER_LOST] one under way still is)
				const bool was = m_w->world_regenerating;
				regenerate(by, false);
				m_w->world_regenerating = was;
			}
		} else {
			set_world_generator(p, ids, std::move(h), lo, hi);
			if(again)
				regenerate(by);
		}
		m_w->wp = p;
		m_w->world_min = lo;
		m_w->world_max = hi;
		m_w->world_applied = params.deepcopy();
		apply_sky(params.get("sky_light").is_true() && !p.heightmap(), by);
		json::Value row = json::object();
		row.set("params", m_w->world_applied);
		row.set("version", (int64_t)world::generator_version(p.generator));
		row.set("hm_anchor", ss_(m_w->hm_corner ? "corner" : "centre"));
		m_store->set(world_row("world"), row.stringify());
		world_load_points();
		log_i(MODULE, "World%s: %s %s, seed %u, biome %s, %s, %s; ground %i "
				"to %i, heights hash %08x%s; version %i%s%s, decorations %zu "
				"(hash %08x, %zu under the water); materials %s",
				by.empty() ? "" : cs(" by "+by),
				cs(p.generator), cs(p.size == "finite" ? itos(p.width)+"x"+
				itos(p.depth) : ss_("infinite")), p.seed, cs(p.biome),
				cs(p.heightmap() ? ss_("a heightmap") : p.none() ? "no ground" :
				"voxels"),
				cs("border "+p.border), lo, hi, hash,
				first ? (again ? ", the save's was another" : "") : "",
				world::generator_version(p.generator),
				p.with_caves() && !p.heightmap() ? ", caves" : "",
				cs(caves), dn, dh, dwet, cs(ms.name));
		// [KIT_SYMMETRY] a heightmap generated again: its authored slice
		// copied over the others (a voxel World's in on_gen_queue)
		symmetry::Config scf;
		if(p.heightmap() && !first && sym_scene(m_w->world_scene, scf))
			log_i(MODULE, "kit/symmetry: the slice %s copied over the others after "
					"the heightmap's generation: %s", cs(scf.slice), cs(sym_copy(
					m_w->world_scene, scf, true, nullptr, by.empty() ? "kit" : by).text()));
		if(first && !p.heightmap())
			voxelworld::access(m_server, m_w->world_scene,
					[&](voxelworld::Instance *w){
				size_t n = 0, edited = 0;
				for(const auto &s : w->section_stats())
					n++, edited += s.altered;
				log_i(MODULE, "World: the save holds %zu sections (%zu "
						"edited)", n, edited);
				m_w->world_first = n == 0;
			});
		// [KIT_HM_VOXELS] the voxels built over a heightmap
		if(first && p.heightmap())
			voxelworld::access(m_server, m_w->world_scene,
					[&](voxelworld::Instance *w){
				size_t n = 0;
				for(const auto &s : w->section_stats())
					n += s.altered;
				log_i(MODULE, "World: %zu edited voxel sections over the "
						"heightmap", n);
			});
		return true;
	}

	// The World's parameters but its sky light, which generates nothing
	ss_ Module::ground_key(const json::Value &params)
	{
		if(!params.is_object())
			return params.stringify();
		json::Value c = params.deepcopy();
		c.del_key("sky_light");
		// [KIT_TERRAIN_PLAY_RULES] who may build generates nothing
		c.del_key("dig");
		c.del_key("place");
		// [KIT_SOIL_DEPTH] the biome's (-1), the key from before it
		if(json::jint(c, "soil_depth", -1) < 0)
			c.del_key("soil_depth");
		// [KIT_TERRAIN_FLATTEN] on (the default), or not noise: the key from
		// before it
		if(!c.get("flatten").is_false() || json::jstr(c, "generator") != "noise")
			c.del_key("flatten");
		// [KIT_HEIGHTMAP_REGEN_LOSS] The app's own set ("") is the key
		// from before [KIT_MATERIAL_SETS]: no "materials", no pin
		if(json::jstr(c, "materials").empty())
			c.del_key("materials");
		if(json::jstr(c, "materials_pin").empty())
			c.del_key("materials_pin");
		return c.stringify();
	}

	// [KIT_VOXEL_FORMAT] The World's sky light, per World: on, voxelworld
	// keeps the light_sky bits up to date (each write floods; the sections
	// loaded now are relit at once) and the clients mesh with it ("kit:sky");
	// off, nothing is computed and the bits are left as they are (relit
	// when it is on again). A heightmap's world has none (its ground is no
	// voxels). simplified: per World, not per scene -- a peer in another
	// scene is told the World's
	void Module::apply_sky(bool on, const ss_ &by)
	{
		if(on == m_w->sky)
			return;
		bool bound = false;
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			bound = w->get_voxel_reg()->get_format().light_sky.bound();
		});
		if(on && !bound){
			warn("sky light: the app's voxel format has no light_sky "
					"(kit::voxel_format() has)");
			return;
		}
		m_w->sky = on;
		const int64_t t0 = interface::os::time_us();
		size_t n = 0;
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			w->set_light_maintained(voxelworld::Instance::LIGHT_SKY, on);
			if(!on)
				return;
			for(const pv::Vector3DInt16 &sp : w->get_loaded_sections()){
				w->relight_region_later(w->get_section_region_voxels(sp));
				n++;
			}
		});
		m_w->sky_relight = m_w->sky_left = n;
		m_w->sky_relight_us = m_w->sky_relight_max_us = 0;
		m_w->sky_relight_t0 = t0;
		log_i(MODULE, "World%s: sky light %s (%zu loaded sections to relight)",
				by.empty() ? "" : cs(" by "+by), on ? "on" : "off", n);
		send_sky(-1);
	}

	void Module::sky_relight_tick()
	{
		if(!m_w->sky_relight || !m_w->world_scene)
			return;
		const int64_t t0 = interface::os::time_us();
		size_t left = 0;
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			left = w->relight_stale(SKY_RELIGHT_BUDGET_US);
			// Committed as each section is done, not each tick
			if(left != m_w->sky_left)
				w->commit();
		});
		m_w->sky_left = left;
		const int64_t took = interface::os::time_us() - t0;
		m_w->sky_relight_us += took;
		m_w->sky_relight_max_us = std::max(m_w->sky_relight_max_us, took);
		if(left)
			return;
		log_i(MODULE, "World: sky light: %zu sections relit, %.1f ms of "
				"ticks (at most %.1f in one) over %.1f s", m_w->sky_relight,
				m_w->sky_relight_us / 1000.0, m_w->sky_relight_max_us / 1000.0,
				(interface::os::time_us() - m_w->sky_relight_t0) / 1e6);
		m_w->sky_relight = 0;
		send_sky(-1, true);
	}

	// "kit:sky" {"on": bool, "relit": true once the loaded sections are} to
	// a peer (-1: all of them)
	void Module::send_sky(int64_t peer, bool relit)
	{
		// [KIT_SCENES] A peer's own scene's; all: the current World's
		// scene's peers
		json::Value j = json::object();
		j.set("on", peer >= 0 ? world_of_peer((size_t)peer)->sky : m_w->sky);
		if(relit)
			j.set("relit", true);
		network::access(m_server, [&](network::Interface *inetwork){
			if(peer >= 0){
				inetwork->send((size_t)peer, "kit:sky", j.stringify());
				return;
			}
			for(auto &p : m_peers)
				if(world_of_peer(p.first) == m_w)
					inetwork->send(p.first, "kit:sky", j.stringify());
		});
	}

	// The voxels' generator, and voxelworld told what to keep: a section
	// any write but the generator's changed is edited; an infinite world
	// saves only those
	void Module::set_world_generator(const world::Params &p, const world::Ids &ids,
			up_<world::Heights> h, int lo, int hi)
	{
		world::Generator *g = new world::Generator();
		g->p = p;
		g->ids = ids;
		// What generated() makes its own of
		m_w->gen_p = p;
		m_w->gen_ids = ids;
		m_w->gen_hi = hi;
		m_w->gen_voxels = h != nullptr;
		if(!h){
			// A heightmap's scene: no voxels, all air: neither the World's
			// sea (an empty map's columns are all under it: water up to
			// sea_level over the voxel map's square, round the origin and
			// not the heightmap's) nor its border, caves or decorations
			// ([KIT_HM_NO_SEA])
			g->p.generator = "empty";
			g->p.border = "void";
			g->p.sea_level = INT_MIN / 2;
			g->p.caves = false;
			g->p.decorations = false;
			h.reset(new world::Heights());
			h->p = g->p;
		}
		g->h = std::move(h);
		g->max_top = hi;
		worldgen::access(m_server, [&](worldgen::Interface *i){
			if(!i->get_instance(m_w->world_scene))
				i->create_instance(m_w->world_scene);
			worldgen::Instance *wi = i->get_instance(m_w->world_scene);
			wi->set_generator(g);
			wi->enable();
		});
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			w->set_writes_alter(true);
			// [KIT_HM_VOXELS] a heightmap's air sections: only the
			// edited ones saved
			// [KIT_SESSIONS_1] a session's: only what it changed
			w->set_save_unaltered(!m_active && p.finite() && !p.heightmap() &&
					!p.none());
			m_w->hm_world = p.heightmap() ? w : nullptr;
			m_w->lean_world = m_active && !in_draft() && p.finite() &&
					!p.heightmap() && !p.none() ? w : nullptr;
		});
	}

	// Every section nobody edited generated again (unloaded and forgotten:
	// the load points bring them back); the edited ones stay, and those
	// beside a regenerated one are the seams
	void Module::regenerate(const ss_ &by, bool seams_named)
	{
		size_t again = 0;
		std::set<std::tuple<int, int, int>> edited, redo;
		sv_<pv::Vector3DInt16> wait;
		// [KIT_SYMMETRY] a section with no authored cell is all copies: it is
		// generated again, and copied over again after
		symmetry::Config cf;
		const bool sym = sym_scene(m_w->world_scene, cf) != nullptr;
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			// The edited ones into the save, so its index says them all
			w->save();
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			auto copies = [&](const pv::Vector3DInt16 &p){
				for(int z = 0; z < ss.getZ(); z++)
					for(int x = 0; x < ss.getX(); x++)
						if(cf.editable(p.getX() * ss.getX() + x, p.getZ() * ss.getZ() + z))
							return false;
				return true;
			};
			sv_<pv::Vector3DInt16> forget;
			for(const auto &s : w->section_stats()){
				const auto k = std::make_tuple(s.p.getX(), s.p.getY(), s.p.getZ());
				if(s.altered && !(sym && copies(s.p)))
					edited.insert(k);
				else
					forget.push_back(s.p);
			}
			for(const pv::Vector3DInt16 &s : w->get_loaded_sections()){
				const auto k = std::make_tuple(s.getX(), s.getY(), s.getZ());
				if(edited.count(k))
					continue;
				w->unload_section(s);
				forget.push_back(s);
				wait.push_back(s);
			}
			for(const pv::Vector3DInt16 &s : forget)
				redo.insert(std::make_tuple(s.getX(), s.getY(), s.getZ()));
			w->forget_sections(forget);
			again = redo.size();
		});
		ss_ seams;
		size_t n = 0;
		for(const auto &e : edited){
			bool beside = false;
			for(int dx = -1; dx <= 1 && !beside; dx++)
			for(int dy = -1; dy <= 1 && !beside; dy++)
			for(int dz = -1; dz <= 1 && !beside; dz++)
				beside = redo.count(std::make_tuple(std::get<0>(e) + dx,
						std::get<1>(e) + dy, std::get<2>(e) + dz)) > 0;
			if(!beside)
				continue;
			if(n++ < 8)
				seams += ss_(seams.empty() ? "" : " ")+"("+
						itos(std::get<0>(e))+","+itos(std::get<1>(e))+","+
						itos(std::get<2>(e))+")";
		}
		log_i(MODULE, "World%s: %zu sections generated again, %zu edited kept",
				by.empty() ? "" : cs(" by "+by), again, edited.size());
		// [KIT_REGEN_ANSWER_LOST] one under way still is: this one's sections
		// join its wait (kit:regenerated once all are in)
		m_w->world_regenerating = m_w->world_regenerating || again > 0;
		m_w->regen_wait.insert(m_w->regen_wait.end(), wait.begin(), wait.end());
		if(n && seams_named)
			warn(itos(n)+" edited sections kept, seams where they meet the "
					"new ground: "+seams+(n > 8 ? " ..." : ""));
	}
// vim: set noet ts=4 sw=4:
