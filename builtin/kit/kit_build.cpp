// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [KIT_CPP_SPLIT] Kit's building, out of kit.cpp: install, export and
// import; worlds, sky, regen, watches and heightmap edits; decor, the
// terrain brush and heightmap, regions, voxel edits, region and pattern
// ops, spawn points; spawns, prefabs, generators, builds and rebuild; the
// editor's side (send_state, on_edit_u, build_change). module.h declares
// these
#include "kit/module.h"

namespace kit {

	// A package's files installed: "ok <what was done>", or why not.
	// aitta: the one its client named it from; loopback_ok: that client
	// is on this machine
	ss_ Module::install_package(const ss_ &by, const json::Value &sig,
			sm_<ss_, ss_> &files, const ss_ &aitta, bool loopback_ok)
	{
		const json::Value m = json::load_string(files["meta.json"].c_str());
		ss_ why = interface::aitta::check_manifest(m);
		if(!why.empty())
			return "meta.json: "+why;
		if(interface::aitta::kind_of(m) != "kit")
			return "not a Kit package (\"kind\": \"kit\")";
		const ss_ key = jstr(sig, "key"),
				fp = interface::aitta::fingerprint(key);
		if(fp.empty())
			return "the signature's key is not a key";
		// [AITTA_KEY_IDENTITY] A package is its key's and its name: two
		// Aittas' "alice" are two, and nothing here pins an author's name
		// to a key. Its things are "<fp>/<n>"; author is what people read
		const ss_ author = jstr(m, "author"), name = fp+"/"+jstr(m, "name"),
				named = author+"/"+jstr(m, "name"),
				version = jstr(m, "version");
		auto old = m_packages.find(name);
		const ss_ old_version = old == m_packages.end() ? "" :
				jstr(old->second, "version");
		if(!old_version.empty() &&
				!interface::aitta::version_less(old_version, version)){
			// Not vouched yet: asked again (an Aitta unreached before)
			if(old->second.get("vouched").is_true() == false &&
					jstr(old->second, "aitta") == aitta)
				ask_vouch(name, loopback_ok);
			return "ok "+named+" "+old_version+" is installed already";
		}
		if(old_version.empty() && m_packages.size() >= MAX_PACKAGES)
			return "the save has "+itos(MAX_PACKAGES)+" packages";
		// Its dependencies, "author/name", the installed ones from its
		// Aitta (or as an older version of it resolved them): each its
		// "<fp>/<name>" in the row's "deps", and its author's names
		// resolved through it
		const json::Value &deps = m.get("dependencies");
		sm_<ss_, ss_> keys;
		keys[author] = fp;
		json::Value resolved = json::object();
		for(unsigned i = 0; i < deps.size(); i++){
			const ss_ dn = jstr(deps.at(i), "kit"),
					dv = jstr(deps.at(i), "version");
			const ss_ kept = old == m_packages.end() ? "" :
					jstr(old->second.get("deps"), dn.c_str());
			auto have = m_packages.find(kept);
			if(have == m_packages.end()){
				for(auto o = m_packages.begin(); o != m_packages.end(); ++o){
					const json::Value &om = o->second.get("manifest");
					if(jstr(om, "author")+"/"+jstr(om, "name") == dn &&
							jstr(o->second, "aitta") == aitta)
						have = o;
				}
			}
			if(have == m_packages.end() || interface::aitta::version_less(
					jstr(have->second, "version"), dv))
				return "it needs "+dn+" "+dv+" or newer from "+
						interface::aitta::aitta_host(aitta)+": install that first";
			const ss_ da = dn.substr(0, dn.find('/')),
					dfp = have->first.substr(0, have->first.find('/'));
			if(keys.count(da) && keys[da] != dfp)
				return "two of its packages' authors are "+da+", by two keys";
			keys[da] = dfp;
			resolved.set(dn, have->first);
		}
		// Its contents: types/<name>.lua (and <name>.client.lua),
		// <name>.prefab.json and <name>.voxel.json; textures/<file>.png
		json::Value types = json::object();
		sm_<ss_, json::Value> prefabs, voxels, items, sounds;
		for(auto &f : files){
			if(f.first.compare(0, 6, "types/") != 0)
				continue;
			const ss_ base = f.first.substr(6);
			ss_ n, kind;
			for(const char *suffix : {".client.lua", ".prefab.json",
					".voxel.json", ".item.json", ".sound.json", ".lua"}){
				const size_t sl = strlen(suffix);
				if(base.size() > sl && base.compare(base.size() - sl, sl,
						suffix) == 0){
					n = base.substr(0, base.size() - sl);
					kind = suffix;
					break;
				}
			}
			if(kind.empty())
				continue;
			if(!name_ok(n))
				return f.first+": a name is letters, digits and _";
			// [KIT_SOUNDS] its sounds, {"params": "blip1:..."}, "<fp>/<n>"
			if(kind == ".sound.json"){
				const ss_ params = jstr(json::load_string(f.second.c_str()),
						"params");
				if(!sound_params_ok(params))
					return f.first+": no blip1 \"params\"";
				ss_ row;
				if(m_store->get("sound:"+fp+"/"+n, row) && jstr(json::load_string(
						row.c_str()), "package") != name)
					return "the sound "+fp+"/"+n+" is a builder's here";
				json::Value r = json::object();
				r.set("params", params);
				sounds[fp+"/"+n] = r;
				continue;
			}
			if(kind == ".prefab.json" || kind == ".voxel.json" ||
					kind == ".item.json"){
				const json::Value j = json::load_string(f.second.c_str());
				if(!j.is_object())
					return f.first+": not a JSON object";
				// [KIT_API_1]
				if(kind == ".voxel.json" && !unknown_voxel_field(j).empty())
					return f.first+": "+newer_field("the voxel type "+fp+"/"+n,
							unknown_voxel_field(j));
				if(kind != ".prefab.json" && !format_ok(j, kind == ".voxel.json" ?
						"kit_voxel" : "kit_item"))
					return f.first+": its \"format\" is not "+(kind ==
							".voxel.json" ? "kit_voxel" : "kit_item");
				json::Value r = j.deepcopy();
				resolve_names(r, keys);
				(kind == ".prefab.json" ? prefabs : kind == ".voxel.json" ?
						voxels : items)[fp+"/"+n] = r;
				continue;
			}
			json::Value t = types.get(n).is_object() ? types.get(n) :
					json::object();
			t.set(kind == ".lua" ? "source" : "client", f.second);
			types.set(n, t);
		}
		// [KIT_MATERIAL_SETS] materials.json: a material set (terrain.h's
		// format) a World may be made of. Its own voxels are "<author>/<n>",
		// installed as its voxel types; "extends": kit/default (Kit's own)
		// or a set it depends on, the later set winning (world::merge_sets)
		json::Value set, base;
		std::set<ss_> set_voxels;
		const auto mj = files.find("materials.json");
		if(mj != files.end()){
			set = json::load_string(mj->second.c_str());
			if(!set.is_object() || jstr(set, "format") != "kit_materials")
				return "materials.json: not a kit_materials set";
			resolve_names(set, keys);
			set.set("author", fp);
			set.set("name", jstr(m, "name"));
			const ss_ ex = jstr(set, "extends");
			bool dep = ex.empty() || ex == "kit/default";
			for(json::Iterator it(resolved); it; ++it){
				auto d = m_packages.find((*it).as_string());
				dep = dep || (d != m_packages.end() && d->first == ex &&
						d->second.get("materials").is_object());
			}
			if(!dep || ex == name)
				return "materials.json: \"extends\" is kit/default or the set "
						"of a package it depends on";
			ss_ pin, bwhy;
			if(!ex.empty() && !material_json(ex, base, pin, bwhy))
				return "materials.json: "+bwhy;
			// Its voxels' tints named by a palette of it (or its base's)
			// made the palette, as a voxel type's row has it
			const json::Value pals = (ex.empty() ? set :
					world::merge_sets(base, set)).get("palettes");
			const json::Value &sv = set.get("voxels");
			for(json::Iterator it(sv); sv.is_object() && it; ++it){
				// resolve_names() leaves keys: "<author>/<n>" made "<fp>/<n>"
				const ss_ k = it.key().compare(0, author.size() + 1,
						author+"/") == 0 ? fp+it.key().substr(author.size()) :
						it.key();
				if(k.compare(0, fp.size() + 1, fp+"/") != 0 ||
						!name_ok(k.substr(fp.size() + 1)) || !(*it).is_object())
					return "materials.json: voxel "+it.key()+": its own, "+
							author+"/<letters, digits and _>";
				json::Value v = (*it).deepcopy();
				const json::Value &tn = v.get("tint");
				if(tn.is_string() && pals.get(tn.as_string()).is_array())
					v.set("tint", pals.get(tn.as_string()).deepcopy());
				if(voxels.count(k))
					return "materials.json: voxel "+k+" is in types/ too";
				voxels[k] = v;
				set_voxels.insert(k);
			}
		}
		for(json::Iterator it(types); it; ++it){
			const ss_ t = fp+"/"+it.key();
			if(jstr(*it, "source").empty())
				return "types/"+it.key()+".client.lua: no "+it.key()+".lua";
			auto pt = m_package_types.find(t);
			if(pt != m_package_types.end() && jstr(pt->second, "package") != name)
				return t+" is "+jstr(pt->second, "package")+"'s here";
		}
		// A newer version keeps the types the composition may use
		if(old != m_packages.end()){
			const json::Value &ot = old->second.get("types");
			for(json::Iterator it(ot); ot.is_object() && it; ++it)
				if(!types.get(it.key()).is_object())
					return version+" has no "+named.substr(0, named.find('/'))+
							"/"+it.key()+", which "+
							old_version+" had";
		}
		for(auto &p : prefabs){
			ss_ row;
			if(m_store->get("prefab:"+p.first, row) && jstr(json::load_string(
					row.c_str()), "package") != name)
				return "the prefab "+p.first+" is a builder's here";
		}
		for(auto &v : voxels){
			auto vt = m_voxel_types.find(v.first);
			if(vt != m_voxel_types.end() ? jstr(vt->second, "package") != name :
					m_registered.count(v.first) != 0)
				return "the voxel type "+v.first+" is another's here";
		}
		if(old != m_packages.end() && old->second.get("materials").is_object() &&
				!set.is_object())
			return version+" has no material set, which "+old_version+" had";
		// [KIT_PACKAGE_ITEMS] its item types, "<fp>/<n>", each sheet as a
		// builder's is checked; one of the project's own of that name kept
		for(auto &it : items){
			json::Value sheet;
			ss_ iwhy;
			if(!item_sheet(it.second, json::object(), sheet, iwhy))
				return "types/"+it.first.substr(fp.size() + 1)+".item.json: "+
						iwhy;
			if(!unknown_item_field(it.second, sheet).empty())
				return "types/"+it.first.substr(fp.size() + 1)+".item.json: "+
						newer_field("the item type "+it.first,
						unknown_item_field(it.second, sheet));
			ss_ row;
			if(m_store->get("item:"+it.first, row) && jstr(json::load_string(
					row.c_str()), "package") != name)
				return "the item type "+it.first+" is a builder's here";
			if(!m_item_types.count(it.first) &&
					m_item_types.size() >= MAX_ITEM_TYPES)
				return "the save has "+itos(MAX_ITEM_TYPES)+" item types";
			it.second = sheet;
		}
		size_t new_sounds = 0;
		for(auto &so : sounds)
			new_sounds += !m_sounds.count(so.first);
		if(m_sounds.size() + new_sounds > MAX_SOUNDS)
			return "the save has "+itos(MAX_SOUNDS)+" sounds";
		if(types.size() + prefabs.size() + voxels.size() + items.size() +
				sounds.size() == 0 && !set.is_object())
			return "no types, prefabs or voxel types in types/, and no "
					"materials.json";
		// The textures its voxel types wear, stored as an upload's: each
		// face's ([KIT_MATERIAL_SETS] a set's voxel's: top, side, bottom,
		// a season's)
		// [KIT_SET_ORPHAN_TEXTURES] decoded here, stored only once nothing
		// refuses the package
		const std::set<ss_> choices = texture_choices();
		sm_<ss_, ss_> pending_textures;
		auto take = [&](const ss_ &what, json::Value &o, const char *face){
			if(o.get(face).is_undefined())
				return ss_();
			const ss_ tex = jstr(o, face);
			if(tex.compare(0, 9, "textures/") == 0){
				auto f = files.find(tex);
				if(f == files.end())
					return what+": its texture "+tex+" is not in the archive";
				ss_ twhy;
				const ss_ served = store_texture(f->second, twhy,
						&pending_textures);
				if(served.empty())
					return tex+": "+twhy;
				o.set(face, served);
			} else if(!choices.count(tex) && !weave_texture_ok(tex)){
				return what+": no voxel or upload has the texture "+tex;
			}
			return ss_();
		};
		for(auto &it : items){
			const ss_ twhy = jstr(it.second, "icon").empty() ? ss_() :
					take(it.first, it.second, "icon");
			if(!twhy.empty())
				return twhy;
		}
		for(auto &v : voxels){
			for(const char *face : {"texture", "top", "side", "bottom"}){
				const ss_ twhy = take(v.first, v.second, face);
				if(!twhy.empty())
					return twhy;
			}
			if(v.second.get("seasons").is_object()){
				json::Value ss = v.second.get("seasons").deepcopy();
				for(json::Iterator it(v.second.get("seasons")); it; ++it){
					json::Value se = (*it).deepcopy();
					for(const char *face : {"texture", "top", "side", "bottom"}){
						const ss_ twhy = take(v.first, se, face);
						if(!twhy.empty())
							return twhy;
					}
					ss.set(it.key(), se);
				}
				v.second.set("seasons", ss);
			}
			world::Material mt;
			if(!mt.parse(v.second))
				return v.first+": not a texture, a kind, light 0...15, "
						"friction 0...10 and a surface tag";
		}
		// The set as a World would take it, its voxels with their textures
		// served; its biomes and structures named as types are
		if(set.is_object()){
			json::Value sv = json::object();
			for(const ss_ &k : set_voxels)
				sv.set(k, voxels[k].deepcopy());
			set.set("voxels", sv);
			world::MaterialSet ms;
			ss_ mwhy;
			if(!ms.parse(base.is_object() ? world::merge_sets(base, set) : set,
					mwhy))
				return "materials.json: "+mwhy;
			for(const char *k : {"biomes", "structures"})
				for(json::Iterator it(set.get(k)); set.get(k).is_object() && it;
						++it)
					if(!name_ok(it.key()))
						return "materials.json: "+ss_(k)+": "+it.key()+": a name "
								"is letters, digits and _";
			// [KIT_SET_UPGRADE_BREAKS] an upgrade a World made of it takes
			if(old != m_packages.end()){
				const ss_ bwhy = set_breaks(name, set);
				if(!bwhy.empty())
					return bwhy;
			}
		}
		// The types as the box takes them, then the prefabs on them; on a
		// refusal the old version's are put back
		std::set<ss_> names;
		for(json::Iterator it(types); it; ++it)
			names.insert(fp+"/"+it.key());
		json::Value row = json::object();
		row.set("version", version);
		row.set("key", key);
		row.set("aitta", aitta);
		row.set("local", loopback_ok);
		row.set("deps", resolved);
		// A vouch stands for its Aitta's key, which the id is
		row.set("vouched", old != m_packages.end() &&
				jstr(old->second, "aitta") == aitta &&
				old->second.get("vouched").is_true());
		row.set("sha256", jstr(sig, "sha256"));
		row.set("by", by);
		row.set("manifest", m);
		row.set("types", types);
		if(set.is_object())
			row.set("materials", set);
		json::Value was = old == m_packages.end() ? json::Value() : old->second;
		auto reload = [&](){
			for(const ss_ &t : names){
				m_types.erase(t);
				m_sources.erase(t);
			}
			m_types_gen++;
		};
		reload();
		add_package(name, row);
		for(const ss_ &t : names)
			if(!load_type(t, why))
				break;
		for(auto &p : prefabs){
			if(!why.empty())
				break;
			p.second.set("author", author);
			p.second.set("name", p.first.substr(fp.size() + 1));
			p.second.set("package", name);
			m_bad_prefabs.erase(p.first);
			ss_ pwhy;
			if(!check_prefab(p.second, pwhy))
				why = "the prefab "+p.first+": "+pwhy;
		}
		if(!why.empty()){
			reload();
			if(was.is_object()){
				add_package(name, was);
				ss_ ignore;
				for(const ss_ &t : names)
					load_type(t, ignore);
			} else {
				m_packages.erase(name);
				add_package(name, json::object());
				m_packages.erase(name);
			}
			return why;
		}
		for(auto &t : pending_textures){
			m_store->set("texture:"+t.first, t.second);
			serve_texture(t.first, t.second);
			log_i(MODULE, "Texture kit/up/%s.png (%zu bytes), %s's", cs(t.first),
					t.second.size(), cs(named));
		}
		json::Value pl = json::array(), vl = json::array();
		for(auto &p : prefabs){
			m_store->set("prefab:"+p.first, p.second.stringify());
			m_prefabs[p.first] = p.second;
			m_prefab_palette.insert(p.first);
			pl.append(p.first);
		}
		for(auto &v : voxels){
			v.second.set("format", ss_("kit_voxel"));
			v.second.set("author", author);
			v.second.set("name", v.first.substr(fp.size() + 1));
			v.second.set("package", name);
			m_store->set("voxel:"+v.first, v.second.stringify());
			m_voxel_types[v.first] = v.second;
			register_builder_voxel(v.first, v.second);
			vl.append(v.first);
		}
		json::Value il = json::array();
		for(auto &it : items){
			it.second.set("format", ss_("kit_item"));
			it.second.set("author", author);
			it.second.set("name", it.first.substr(fp.size() + 1));
			it.second.set("version", (int64_t)1);
			it.second.set("package", name);
			m_store->set("item:"+it.first, it.second.stringify());
			m_item_types[it.first] = it.second;
			il.append(it.first);
		}
		if(!items.empty())
			send_item_types(-1);
		json::Value sl = json::array();
		for(auto &so : sounds){
			so.second.set("author", author);
			so.second.set("name", so.first.substr(fp.size() + 1));
			so.second.set("version", (int64_t)1);
			so.second.set("package", name);
			m_store->set("sound:"+so.first, so.second.stringify());
			m_sounds[so.first] = so.second;
			sl.append(so.first);
		}
		if(!sounds.empty())
			send_sounds(-1);
		row.set("prefabs", pl);
		row.set("voxels", vl);
		row.set("items", il);
		row.set("sounds", sl);
		m_packages[name] = row;
		m_store->set("package:"+name, row.stringify());
		for(const ss_ &t : names)
			palette_add(t, false);
		// An upgrade: each authored instance of an older version of its
		// types made the new one's (entity_from_json() migrates it)
		// simplified: the authored ones; an entity made in play runs on
		// the new version with the parameters it was made with
		sv_<std::pair<uint64_t, json::Value>> change;
		for(auto &e : m_entities){
			if(!authored(e.second))
				continue;
			bool older = false;
			for(const Instance &in : e.second.comps)
				older = older || (names.count(in.type) &&
						in.version < m_types[in.type].version);
			if(older)
				change.push_back(std::make_pair(e.first, entity_json(e.second)));
		}
		if(!change.empty())
			commit(change, nullptr);
		ask_vouch(name, loopback_ok);
		const ss_ what = (old_version.empty() ? "installed "+named+" "+version :
				"upgraded "+named+" from "+old_version+" to "+version)+": "+
				itos(names.size())+" types, "+itos(prefabs.size())+
				" prefabs, "+itos(voxels.size())+" voxel types"+
				(items.empty() ? "" : ", "+itos(items.size())+" item types")+
				(sounds.empty() ? "" : ", "+itos(sounds.size())+" sounds")+
				(set.is_object() ? ", a material set" : "")+
				(change.empty() ? "" : ", "+itos(change.size())+
				" entities upgraded");
		log_i(MODULE, "%s %s (%s, from %s)", cs(by), cs(what), cs(name),
				cs(aitta));
		// [KIT_MATERIAL_SETS] a World made of its set (an upgrade) made again
		world_check(by);
		send_state_all();
		return "ok "+what;
	}

	// [KIT] stage 5: who made what the composition uses, for the credits:
	// each package its types and prefabs came in, and each other author
	// (Kit, the app's, a builder's prefabs), with what of theirs it uses
	json::Value Module::credits()
	{
		sm_<ss_, std::set<ss_>> uses; // "p<package>" or "a<author>": what
		auto by = [&](const ss_ &n, const ss_ &pkg, const ss_ &what){
			uses[pkg.empty() ? "a"+n.substr(0, n.find('/')) : "p"+pkg].insert(
					what);
		};
		for(auto &e : m_entities){
			if(!authored(e.second))
				continue;
			for(const Instance &in : e.second.comps){
				auto pt = m_package_types.find(in.type);
				by(in.type, pt == m_package_types.end() ? "" :
						jstr(pt->second, "package"), in.type);
			}
			const ss_ of = jstr(e.second.prefab, "of");
			const json::Value *pf = of.empty() ? nullptr : prefab(of);
			if(pf)
				by(of, jstr(*pf, "package"), "["+of+"]");
		}
		json::Value out = json::array();
		for(auto &u : uses){
			json::Value c = json::object();
			const ss_ n = u.first.substr(1);
			auto pk = m_packages.find(n);
			if(u.first[0] == 'p' && pk != m_packages.end()){
				const json::Value &mf = pk->second.get("manifest");
				// [AITTA_KEY_IDENTITY] The author as people read it: the
				// host where it is ambiguous or unverified
				const ss_ label = package_label(n);
				const size_t sp = label.find(' ');
				c.set("author", jstr(mf, "author")+(sp == ss_::npos ? "" :
						label.substr(sp)));
				c.set("package", jstr(mf, "author")+"/"+jstr(mf, "name"));
				c.set("id", n);
				c.set("aitta", interface::aitta::aitta_host(jstr(pk->second,
						"aitta")));
				c.set("verified", pk->second.get("vouched").is_true());
				c.set("version", jstr(pk->second, "version"));
				c.set("license_code", jstr(mf, "license_code"));
				c.set("license_media", jstr(mf, "license_media"));
			} else {
				// [KIT_CUSTOM_TYPES] "Built here by" them
				c.set("author", n == "local" ? ss_("this game's builders") : n);
				if(n == "kit" || n == m_author)
					c.set("of", ss_(n == "kit" ? "kit" : "app"));
			}
			json::Value w = json::array();
			for(const ss_ &x : u.second)
				w.append(x[0] == '[' ? "["+shown(x.substr(1, x.size() - 2))+
						"]" : shown(x));
			c.set("uses", w);
			out.append(c);
		}
		return out;
	}

	// {"op": "export"}: the builder's own prefabs and voxel types (under
	// their name, not a package's), and the custom types the prefabs use
	// (local/<n> made <author>/<n>), as a Kit package's files, answered with
	// "kit:export", {"author", "files": {path: text}, "hex": {path: bytes
	// as hex}, "dependencies": [{"kit", "version"}]}: the packages their
	// prefabs' types came in, at the versions here
	// simplified: a prefab of the app's own types installs where that app
	// is (the install's check of it says so elsewhere)
	void Module::export_package(size_t peer, const Peer &p,
			std::function<void(const ss_&)> refuse)
	{
		json::Value j;
		ss_ why;
		if(!prefab_export(p, "", j, why))
			return refuse(why);
		// [KIT_API_1] its text files (types, prefabs)
		sv_<std::pair<ss_, ss_>> files;
		for(json::Iterator it(j.get("files")); it; ++it)
			files.push_back({it.key(), (*it).as_string()});
		pub_warn_experimental(peer, p, files);
		network::send(m_server, peer, "kit:export", j.stringify());
	}

	// export_package()'s answer; as ([KIT_SERVER_PUBLISH]): the package's
	// author when another than the builder's (the server's), the builder's
	// own names made its
	bool Module::prefab_export(const Peer &p, const ss_ &as, json::Value &j,
			ss_ &why)
	{
		auto refuse = [&](const ss_ &s){
			why = s;
			return false;
		};
		const ss_ author = builder_author(author_of(p));
		if(author.empty())
			return refuse("a builder's prefabs are under their name, and it "
					"is \""+p.name.substr(0, 64)+"\"");
		json::Value files = json::object(), hex = json::object(),
				deps = json::array();
		std::set<ss_> dep_names, locals;
		sm_<ss_, json::Value> pfs;
		for(const ss_ &k : m_store->list("prefab:"+author+"/")){
			ss_ src;
			m_store->get(k, src);
			const json::Value pf = json::load_string(src.c_str());
			if(!pf.is_object() || !jstr(pf, "package").empty())
				continue;
			const json::Value &es = pf.get("entities");
			for(unsigned i = 0; i < es.size(); i++){
				const json::Value &cs_ = es.at(i).get("components");
				for(unsigned c = 0; c < cs_.size(); c++){
					auto pt = m_package_types.find(jstr(cs_.at(c), "type"));
					if(pt != m_package_types.end())
						dep_names.insert(jstr(pt->second, "package"));
					// [KIT_CUSTOM_TYPES] the project's own go along, its
					// author's from then on
					if(m_local_types.count(jstr(cs_.at(c), "type")))
						locals.insert(jstr(cs_.at(c), "type").substr(6));
				}
			}
			// [KIT_PREFAB_VOXELS] its voxels' packages too
			const json::Value &kinds = pf.get("voxels").get("kinds");
			for(unsigned i = 0; kinds.is_array() && i < kinds.size(); i++){
				auto vt = m_voxel_types.find(jstr_at(kinds.at(i), 0));
				if(vt != m_voxel_types.end() &&
						!jstr(vt->second, "package").empty())
					dep_names.insert(jstr(vt->second, "package"));
			}
			pfs[k.substr(8 + author.size())] = pf;
		}
		// [AITTA_KEY_IDENTITY] A package's file says names as its author
		// does, "<author>/<n>": each dependency's "<fp>/" made its
		// author's, which its manifest's dependencies resolve again
		sm_<ss_, ss_> authors;
		std::set<ss_> named;
		for(const ss_ &n : dep_names){
			const ss_ da = jstr(m_packages[n].get("manifest"), "author");
			if(named.count(da) && authors[n.substr(0, n.find('/'))] != da)
				return refuse("two packages your prefabs use are "+da+"'s, "
						"by two keys");
			authors[n.substr(0, n.find('/'))] = da;
			named.insert(da);
		}
		if(!locals.empty())
			authors["local"] = as.empty() ? author : as;
		if(!as.empty())
			authors[author] = as;
		for(const ss_ &n : locals){
			const json::Value &lt = m_local_types["local/"+n];
			files.set("types/"+n+".lua", jstr(lt, "source"));
			if(!jstr(lt, "client").empty())
				files.set("types/"+n+".client.lua", jstr(lt, "client"));
		}
		for(auto &pf : pfs){
			resolve_names(pf.second, authors);
			files.set("types/"+pf.first+".prefab.json", pf.second.stringify());
		}
		for(auto &v : m_voxel_types){
			if(v.first.compare(0, author.size() + 1, author+"/") != 0 ||
					!jstr(v.second, "package").empty())
				continue;
			json::Value row = v.second.deepcopy();
			const ss_ tex = jstr(row, "texture");
			ss_ png;
			if(tex.compare(0, 7, "kit/up/") == 0 && m_store->get("texture:"+
					tex.substr(7, tex.size() - 11), png)){
				static const char *H = "0123456789abcdef";
				ss_ h;
				for(unsigned char ch : png){
					h += H[ch >> 4];
					h += H[ch & 15];
				}
				const ss_ path = "textures/"+tex.substr(7);
				hex.set(path, h);
				row.set("texture", path);
			}
			files.set("types/"+v.first.substr(author.size() + 1)+
					".voxel.json", row.stringify());
		}
		// [KIT_PACKAGE_ITEMS] the builder's item types, what the prefabs'
		// givers and kits name (an uploaded icon in textures/, as a voxel
		// type's). simplified: all of them, not only those the prefabs name.
		for(const ss_ &k : m_store->list("item:"+author+"/")){
			ss_ src, png;
			m_store->get(k, src);
			json::Value row = json::load_string(src.c_str());
			if(!row.is_object() || !jstr(row, "package").empty())
				continue;
			for(const char *f : {"format", "author", "name", "version",
					"look_data"})
				row.del_key(f);
			const ss_ icon = jstr(row, "icon");
			if(icon.compare(0, 7, "kit/up/") == 0 && m_store->get("texture:"+
					icon.substr(7, icon.size() - 11), png)){
				static const char *H = "0123456789abcdef";
				ss_ h;
				for(unsigned char ch : png){
					h += H[ch >> 4];
					h += H[ch & 15];
				}
				hex.set("textures/"+icon.substr(7), h);
				row.set("icon", "textures/"+icon.substr(7));
			}
			files.set("types/"+k.substr(6 + author.size())+".item.json",
					row.stringify());
		}
		// [KIT_SOUNDS] the builder's sounds, types/<n>.sound.json
		// {"params"}. simplified: all of them, as the item types
		for(const ss_ &k : m_store->list("sound:"+author+"/")){
			ss_ src;
			m_store->get(k, src);
			const json::Value row = json::load_string(src.c_str());
			if(!row.is_object() || !jstr(row, "package").empty())
				continue;
			json::Value o = json::object();
			o.set("params", jstr(row, "params"));
			files.set("types/"+k.substr(7 + author.size())+".sound.json",
					o.stringify());
		}
		if(!files.size())
			return refuse("no prefabs, voxel or item types of "+author+
					"'s here");
		for(const ss_ &n : dep_names){
			const json::Value &dm = m_packages[n].get("manifest");
			json::Value dj = json::object();
			dj.set("kit", jstr(dm, "author")+"/"+jstr(dm, "name"));
			dj.set("version", jstr(m_packages[n], "version"));
			deps.append(dj);
		}
		j = json::object();
		j.set("author", as.empty() ? author : as);
		j.set("files", files);
		j.set("hex", hex);
		j.set("dependencies", deps);
		// [KIT_PREFAB_ROOT] Others' copies will name these: no renaming them
		for(auto &pf : pfs){
			const ss_ name = author+"/"+pf.first;
			const json::Value *row = prefab(name);
			if(!row)
				continue;
			json::Value marked = row->deepcopy();
			marked.set("published", true);
			m_store->set("prefab:"+name, marked.stringify());
			m_prefabs[name] = marked;
		}
		log_i(MODULE, "%s exports %zu files, %zu dependencies", cs(p.name),
				(size_t)files.size(), (size_t)deps.size());
		return true;
	}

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

	// The builders' rows (items.json, sounds.json, voxels.json,
	// prefabs.json, weaves.json: {"<author>/<n>": its row}, a package's left
	// out) and the uploads they wear, textures/<hash>.png; used: only those
	// of these store keys ("voxel:<author>/<n>")
	void Module::export_rows(sv_<std::pair<ss_, ss_>> &files,
			const std::set<ss_> *used)
	{
		ss_ worn;
		for(const char *kind : {"item", "sound", "voxel", "prefab", "weave"}){
			const ss_ pre = ss_(kind)+":";
			ss_ out;
			for(const ss_ &k : m_store->list(pre)){
				ss_ src;
				m_store->get(k, src);
				const json::Value row = json::load_string(src.c_str());
				if(!row.is_object() || !jstr(row, "package").empty() ||
						(used && !used->count(k)))
					continue;
				out += ss_(out.empty() ? "{\n" : ",\n")+"\t"+
						json::Value(k.substr(pre.size())).stringify()+": "+
						json_line(row);
				worn += src;
			}
			if(!out.empty())
				files.push_back({ss_(kind)+"s.json", out+"\n}\n"});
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

	// ---- [KIT_VOXEL_EDITS] The voxel edits manager (api.h's "edited" and
	// "regenerate"): the World's sections somebody wrote (voxelworld's
	// altered, set_writes_alter), each with how many of its cells differ
	// from what the generator makes there, and a regeneration that drops a
	// section's writes, the World generating it again; one undo.
	// simplified: a section not loaded (an infinite World's far one, the
	// voxel ground's under a heightmap surface) is listed with no count
	// and not regenerated: its cells unread, an undo would have nothing

	// A copy of the World's generator, to say what a section would be
	up_<world::Generator> Module::diff_generator()
	{
		up_<world::Generator> g(new world::Generator());
		g->p = m_w->gen_p;
		g->ids = m_w->gen_ids;
		g->max_top = m_w->gen_hi;
		g->h.reset(new world::Heights());
		g->h->p = m_w->gen_p;
		if(m_w->gen_voxels){
			valleys_query(*g->h);
			return g;
		}
		// [KIT_PROJECT_EXPORT] A heightmap's scene's all air, as
		// set_world_generator() makes it: its sea was a layer of edits in
		// every section written
		g->p.generator = "empty";
		g->p.border = "void";
		g->p.sea_level = INT_MIN / 2;
		g->p.caves = false;
		g->p.decorations = false;
		g->h->p = g->p;
		return g;
	}

	// A loaded, generated World section's cells that differ from the
	// generator's: how many, and (out) each one's id now
	bool Module::section_diff(voxelworld::Instance *w, world::Generator &g,
			const pv::Vector3DInt16 &s, size_t &n,
			std::map<std::tuple<int, int, int>, uint32_t> *out)
	{
		n = 0;
		if(!w->is_section_loaded(s) || !w->is_section_generated(s))
			return false;
		const pv::Region r = w->get_section_region_voxels(s);
		interface::VoxelVolume gen(r);
		g.generate(m_w->world_scene, s, gen);
		const interface::VoxelVolume now = w->get_volume(r);
		const uint32_t sm = state_mask(w->get_voxel_reg()->get_format());
		const pv::Vector3DInt32 lc = r.getLowerCorner(), uc = r.getUpperCorner();
		for(int y = lc.getY(); y <= uc.getY(); y++)
		for(int z = lc.getZ(); z <= uc.getZ(); z++)
		for(int x = lc.getX(); x <= uc.getX(); x++){
			const uint32_t a = now.getVoxelAt(x, y, z).data & sm;
			if(a == (gen.getVoxelAt(x, y, z).data & sm))
				continue;
			n++;
			if(out)
				out->emplace(std::make_tuple(x, y, z), a);
		}
		return true;
	}

	// "kit:edited" {"size": a section's side, "sections": [{"s": [x, y, z],
	// "cells": n (-1: not loaded), "owned": true (a component's voxels in
	// it: not regenerated)}], "more": n past MAX_EDITED_LISTED}
	void Module::send_edited(size_t peer)
	{
		json::Value list = json::array();
		size_t more = 0;
		// Made out here: its valleys query reaches luanti_mapgen, which
		// depends on voxelworld and so cannot be accessed from inside it
		up_<world::Generator> g;
		if(m_w->world_scene)
			g = diff_generator();
		if(m_w->world_scene)
			voxelworld::access(m_server, m_w->world_scene,
					[&](voxelworld::Instance *w){
				sv_<pv::Vector3DInt16> edited;
				// The index marks a section altered as it is saved
				w->save();
				for(const auto &s : w->section_stats())
					if(s.altered)
						edited.push_back(s.p);
				std::sort(edited.begin(), edited.end(), [](
						const pv::Vector3DInt16 &a, const pv::Vector3DInt16 &b){
					return std::make_tuple(a.getY(), a.getZ(), a.getX()) <
							std::make_tuple(b.getY(), b.getZ(), b.getX());
				});
				if(edited.size() > MAX_EDITED_LISTED){
					more = edited.size() - MAX_EDITED_LISTED;
					edited.resize(MAX_EDITED_LISTED);
				}
				const auto &owned = m_owned_sections[m_w->world_scene];
				for(const pv::Vector3DInt16 &s : edited){
					size_t n = 0;
					const bool counted = section_diff(w, *g, s, n);
					json::Value r = json::object();
					json::Value sp = json::array();
					sp.append((int64_t)s.getX());
					sp.append((int64_t)s.getY());
					sp.append((int64_t)s.getZ());
					r.set("s", sp);
					r.set("cells", counted ? (int64_t)n : (int64_t)-1);
					if(owned.count(std::make_tuple((int)s.getX(), (int)s.getY(),
							(int)s.getZ())))
						r.set("owned", true);
					list.append(r);
				}
			});
		json::Value j = json::object();
		j.set("size", (int64_t)m_w->section_size);
		j.set("sections", list);
		j.set("more", (int64_t)more);
		network::send(m_server, peer, "kit:edited", j.stringify());
	}

	// {"op": "regenerate", "s": [x, y, z]} one edited section, {"all":
	// true} every one that can be: Ended only (a Running round's copies of
	// the start would put its voxels back at End), or a persistent world
	void Module::regenerate_sections(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		if(!m_w->world_scene)
			return refuse("no World here");
		if(m_session.running && !m_host.persistent)
			return refuse("the game is Running: End it first");
		const bool all = j.get("all").is_true();
		std::tuple<int, int, int> one;
		if(!all){
			const json::Value &s = j.get("s");
			if(!s.is_array() || s.size() != 3)
				return refuse("s: a section's [x, y, z]");
			int c[3];
			for(unsigned k = 0; k < 3; k++){
				const json::Value &v = s.at(k);
				const int lo = k == 1 ? WORLD_SECTION_Y0 : -WORLD_SECTIONS_XZ,
						hi = k == 1 ? WORLD_SECTION_Y1 : WORLD_SECTIONS_XZ - 1;
				if(!v.is_number() || v.as_number() != std::floor(v.as_number())
						|| v.as_number() < lo || v.as_number() > hi)
					return refuse("s: a World section's whole numbers");
				c[k] = (int)v.as_number();
			}
			one = std::make_tuple(c[0], c[1], c[2]);
		}
		Change nc;
		nc.stroke = -2;
		size_t cells = 0, skipped = 0;
		ss_ why;
		// Made out here: its valleys query reaches luanti_mapgen, which
		// depends on voxelworld and so cannot be accessed from inside it
		up_<world::Generator> g = diff_generator();
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			std::set<std::tuple<int, int, int>> want;
			w->save();
			for(const auto &s : w->section_stats())
				if(s.altered)
					want.insert(std::make_tuple((int)s.p.getX(),
							(int)s.p.getY(), (int)s.p.getZ()));
			if(!all){
				if(!want.count(one)){
					why = "not an edited section of the World";
					return;
				}
				want = {one};
			}
			const auto &owned = m_owned_sections[m_w->world_scene];
			sv_<pv::Vector3DInt16> forget;
			for(const auto &k : want){
				const pv::Vector3DInt16 s(std::get<0>(k), std::get<1>(k),
						std::get<2>(k));
				size_t n = 0;
				std::map<std::tuple<int, int, int>, uint32_t> before;
				if(owned.count(k) || !section_diff(w, *g, s, n, &before)){
					if(!all)
						why = owned.count(k) ? "the section holds a component's "
								"voxels" : "the section is not loaded";
					skipped++;
					continue;
				}
				nc.cells.insert(before.begin(), before.end());
				cells += n;
				nc.regen.push_back(s);
				w->unload_section(s);
				forget.push_back(s);
			}
			w->forget_sections(forget);
		});
		if(!why.empty())
			return refuse(why);
		if(nc.regen.empty())
			return refuse("no edited section to regenerate ("+itos(skipped)+
					" not loaded or a component's)");
		std::deque<Change> &u = m_undo[p.name];
		u.push_back(nc);
		while(u.size() > UNDO_MAX)
			u.pop_front();
		m_w->world_regenerating = true;
		log_i(MODULE, "World by %s: %zu edited sections regenerated, %zu cells "
				"back to the generator's, %zu skipped (%zu to undo)", cs(p.name),
				nc.regen.size(), cells, skipped, u.size());
		history(p.name, "regenerated "+itos(nc.regen.size())+" edited sections");
		send_state(peer);
		send_edited(peer);
	}

	// [KIT_TRY_INPUTS] {"op": "try", "id": n, "input": i, "value": v}: the
	// inspector's Try, the input delivered to the entity as a link would,
	// by the builder; Running only (the editor runs the game first). Its
	// runs' emits are answered with "kit:tried". dry: checked only
	// (play_input's steps before they run)
	void Module::try_input(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse, bool dry)
	{
		ss_ why;
		Entity *e = entity_arg(j, "id", why);
		if(!e)
			return refuse(why);
		if(!m_session.running)
			return refuse("the game is Ended: Run it first");
		const ss_ input = jstr(j, "input");
		json::Value value = j.get("value");
		if(value.is_undefined())
			value = json::null();
		if(value.stringify().size() > MAX_TRY_VALUE)
			return refuse("value: longer than "+itos(MAX_TRY_VALUE)+" bytes");
		// [KIT_SIGNALS_LIVE] The scene the builder is in (or none: game-wide)
		ss_ scene;
		scene_of(*e, &scene);
		if(!scene.empty() && scene != p.scene)
			return refuse("entity "+itos(e->id)+" is in the scene "+scene);
		bool has = false, ok = false;
		ss_ type;
		for(const Instance &in : e->comps){
			const Type &t = m_types[in.type];
			if(!t.inputs.count(input))
				continue;
			has = true;
			type = t.in_types.at(input);
			ok = ok || signal_ok(type, value);
		}
		if(!has)
			return refuse("input: entity "+itos(e->id)+" has no input \""+
					input.substr(0, 32)+"\"");
		if(!ok)
			return refuse("value: its input "+input+" takes a "+type);
		// [KIT_AGENT_FEEDBACK_1117] 5: an agent's sender (as): "nobody" (a
		// link's from no player), "me" (its play_join body) or a player of
		// the round; none (the editor's Try): the builder
		ss_ by, as = "";
		const json::Value &av = j.get("as");
		if(av.is_undefined()){
			by = by_of(p.name);
		} else if(!av.is_string() || av.as_string().empty()){
			return refuse("as: \"nobody\", \"me\" or a player's name");
		} else if((as = av.as_string()) == "nobody"){
			by = "app";
		} else if(as == "me"){
			auto ci = m_peers.find(m_cam.peer);
			if(m_cam.play != author_of(p) || ci == m_peers.end() ||
					!ci->second.player)
				return refuse("as: \"me\" is your body: play_join first (in "
						"this session)");
			by = "player:"+itos(ci->second.player);
		} else {
			auto pl = m_players.find(as);
			if(pl == m_players.end() || !m_entities.count(pl->second))
				return refuse("as: no player named \""+cut_utf8(as, 64)+"\" in "
						"this round (\"nobody\", \"me\" or a player's name)");
			by = "player:"+itos(pl->second);
		}
		if(dry)
			return;
		const uint64_t id = e->id;
		const size_t before = m_queue.size();
		deliver(id, input, value, by, 0);
		for(size_t i = before; i < m_queue.size(); i++)
			m_queue[i].tried = peer + 1;
		log_i(MODULE, "%s tries entity %s's %s %s%s", cs(p.name), cs(itos(id)),
				cs(input), cs(value.stringify().substr(0, 64)), as.empty() ? "" :
				cs(" as "+as+" ("+by+")"));
		add_log(id, "tried: "+input+" by "+p.name+(as.empty() ? ss_() :
				" as "+as));
	}

	void Module::watch_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const json::Value &v = j.get("id");
		if(v.is_number() && v.as_number() == 0){
			if(m_watches.erase(peer))
				log_i(MODULE, "%s stops watching", cs(p.name));
			return;
		}
		ss_ why;
		Entity *e = entity_arg(j, "id", why);
		if(!e)
			return refuse(why);
		auto it = m_watches.find(peer);
		if(it != m_watches.end() && it->second.id == e->id &&
				it->second.session == m_active)
			return;
		SignalWatch &w = m_watches[peer];
		w = SignalWatch();
		w.session = m_active;
		w.id = e->id;
		log_i(MODULE, "%s watches entity %s", cs(p.name), cs(itos(e->id)));
	}

	// An emit, while somebody watches
	void Module::watch_fired(uint64_t id, size_t comp, const ss_ &output,
			const json::Value &value)
	{
		for(auto &o : m_watches){
			SignalWatch &w = o.second;
			if(w.id != id || w.session != m_active)
				continue;
			SignalWatch::Fired &f = w.fired[std::make_pair(comp, output)];
			f.n++;
			f.value = value.is_null() ? ss_() : value.is_string() ?
					value.as_string() : value.stringify();
			if(f.value.size() > WATCH_VALUE_BYTES){
				// Not ending inside a character
				size_t n = WATCH_VALUE_BYTES;
				while(n > 0 && (f.value[n] & 0xC0) == 0x80)
					n--;
				f.value.resize(n);
			}
		}
	}

	// What fired since the last time, and whether each may still watch
	void Module::watch_flush()
	{
		const int64_t now = interface::os::time_us();
		for(auto it = m_watches.begin(); it != m_watches.end();){
			const size_t peer = it->first;
			SignalWatch &w = it->second;
			if(now - w.sent < WATCH_EVERY_US){
				++it;
				continue;
			}
			if(session_of_peer(peer) != w.session){
				it = m_watches.erase(it);
				continue;
			}
			SessionScope sc(*this, w.session);
			auto pi = m_peers.find(peer);
			if(pi == m_peers.end()){
				it = m_watches.erase(it);
				continue;
			}
			WorldScope ws(m_w, world_named(pi->second.scene));
			if(!pi->second.editing || !can_edit(peer)){
				it = m_watches.erase(it);
				continue;
			}
			w.sent = now;
			if(!w.fired.empty()){
				json::Value fired = json::array();
				for(auto &f : w.fired){
					json::Value o = json::array();
					o.append((int64_t)f.first.first);
					o.append(f.first.second);
					o.append(f.second.value);
					o.append((int64_t)f.second.n);
					fired.append(o);
				}
				json::Value a = json::object();
				a.set("id", (int64_t)w.id);
				a.set("fired", fired);
				log_i(MODULE, "Fired for %s: entity %s: %s", cs(pi->second.name),
						cs(itos(w.id)), cs(fired.stringify().substr(0, 200)));
				network::send(m_server, peer, "kit:fired", a.stringify());
				w.fired.clear();
			}
			++it;
		}
	}

	void Module::hm_edits_load()
	{
		if(m_w->hm_edits_loaded)
			return;
		m_w->hm_edits_loaded = true;
		m_w->hm_edits.clear();
		const ss_ pre = world_row("hm_edit")+"/";
		const size_t rec = 6 + heightmap::MAX_MATERIALS;
		for(const ss_ &k : m_store->list(pre)){
			int cx = 0, cz = 0;
			ss_ v;
			if(sscanf(k.c_str() + pre.size(), "%d,%d", &cx, &cz) != 2 ||
					!m_store->get(k, v))
				continue;
			for(size_t i = 0; i + rec <= v.size(); i += rec){
				float h;
				memcpy(&h, v.data() + i + 2, 4);
				heightmap::Weights w;
				memcpy(w.data(), v.data() + i + 6, heightmap::MAX_MATERIALS);
				if(std::isfinite(h))
					m_w->hm_edits[std::make_pair(cx * HM_EDIT_CHUNK +
							(uint8_t)v[i], cz * HM_EDIT_CHUNK +
							(uint8_t)v[i + 1])] = std::make_pair(h, w);
			}
		}
		if(!m_w->hm_edits.empty())
			log_i(MODULE, "World: %zu edited heightmap samples in the save",
					m_w->hm_edits.size());
	}

	// The chunks of edits changed, to their rows (a chunk with none: gone)
	// simplified: the float as this machine has it (a save moved to a
	// big-endian one reads its edits wrong)
	void Module::hm_edits_save()
	{
		const int C = HM_EDIT_CHUNK;
		for(const auto &ch : m_w->hm_edits_dirty){
			ss_ v;
			for(int x = ch.first * C; x < ch.first * C + C; x++)
				for(auto it = m_w->hm_edits.lower_bound(std::make_pair(x,
						ch.second * C)); it != m_w->hm_edits.end() &&
						it->first.first == x && it->first.second <
						ch.second * C + C; ++it){
					char b[6 + heightmap::MAX_MATERIALS];
					b[0] = (char)(x - ch.first * C);
					b[1] = (char)(it->first.second - ch.second * C);
					memcpy(b + 2, &it->second.first, 4);
					memcpy(b + 6, it->second.second.data(),
							heightmap::MAX_MATERIALS);
					v.append(b, sizeof b);
				}
			const ss_ k = world_row("hm_edit")+"/"+itos(ch.first)+","+
					itos(ch.second);
			if(v.empty())
				m_store->remove(k);
			else
				m_store->set(k, v);
		}
		m_w->hm_edits_dirty.clear();
	}

	// A sample marked edited (with what it holds) or not, its mark as it
	// was kept in the change for an undo
	void Module::hm_mark(int x, int z, bool edited, float h,
			const heightmap::Weights &w, Change *c)
	{
		hm_edits_load();
		const std::pair<int, int> k(x, z);
		auto it = m_w->hm_edits.find(k);
		if(c && !c->hm_marks.count(k))
			c->hm_marks[k] = it == m_w->hm_edits.end() ? std::make_pair(false,
					std::make_pair(0.0f, heightmap::Weights{})) :
					std::make_pair(true, it->second);
		if(edited)
			m_w->hm_edits[k] = std::make_pair(h, w);
		else if(it != m_w->hm_edits.end())
			m_w->hm_edits.erase(it);
		m_w->hm_edits_dirty.insert(std::make_pair(floor_div(x, HM_EDIT_CHUNK),
				floor_div(z, HM_EDIT_CHUNK)));
	}

	// An unedited sample's height: the generator's, blended toward the
	// nearest edited sample within HM_BLEND (its difference from the
	// generator's there, fading with the distance). deltas: those
	// differences, kept over calls
	float Module::hm_blended(world::Heights &h, int x, int z,
			std::map<std::pair<int, int>, float> &deltas)
	{
		const float g = h.at((float)x, (float)z);
		double best = HM_BLEND + 1;
		float delta = 0;
		for(int dz = -HM_BLEND; dz <= HM_BLEND; dz++)
		for(int dx = -HM_BLEND; dx <= HM_BLEND; dx++){
			const std::pair<int, int> k(x + dx, z + dz);
			const double d = std::sqrt((double)(dx * dx + dz * dz));
			if(d >= best)
				continue;
			auto e = m_w->hm_edits.find(k);
			if(e == m_w->hm_edits.end())
				continue;
			auto dl = deltas.find(k);
			if(dl == deltas.end())
				dl = deltas.emplace(k, e->second.first - h.at((float)k.first,
						(float)k.second)).first;
			best = d;
			delta = dl->second;
		}
		return best > HM_BLEND ? g : g + delta * (float)(1 - best /
				(HM_BLEND + 1));
	}

	// The edited samples over a map just generated, and the generated ones
	// round them blended
	void Module::hm_overlay(heightmap::Instance *map, world::Heights &h)
	{
		hm_edits_load();
		// [KIT_HM_ORIGIN] the edits by world cell, the samples from the
		// map's origin
		const int sx = map->samples_x(), sz = map->samples_z(),
				ox = hm_ox(map), oz = hm_oz(map);
		auto on = [&](int x, int z){
			return x >= ox && z >= oz && x < ox + sx && z < oz + sz;
		};
		std::set<std::pair<int, int>> near;
		size_t n = 0;
		for(auto &e : m_w->hm_edits){
			const int x = e.first.first, z = e.first.second;
			if(!on(x, z))
				continue;
			map->set_height(x - ox, z - oz, e.second.first);
			map->set_weights(x - ox, z - oz, e.second.second);
			n++;
			for(int dz = -HM_BLEND; dz <= HM_BLEND; dz++)
			for(int dx = -HM_BLEND; dx <= HM_BLEND; dx++){
				const std::pair<int, int> k(x + dx, z + dz);
				if(on(k.first, k.second) && !m_w->hm_edits.count(k))
					near.insert(k);
			}
		}
		std::map<std::pair<int, int>, float> deltas;
		for(auto &q : near)
			map->set_height(q.first - ox, q.second - oz, hm_blended(h, q.first,
					q.second, deltas));
		if(!m_w->hm_edits.empty())
			log_i(MODULE, "World: %zu edited heightmap samples kept over the "
					"generated map, %zu blended round them, %zu off the map",
					n, near.size(), m_w->hm_edits.size() - n);
	}

	// ---- [KIT_HEIGHTMAP_REGEN_LOSS] The previous heightmap: before a
	// regeneration, the map's rows (store "heightmap", "<name>/...") copied
	// to "<name>~prev/...", its edits' rows to "hm_prev_edit/...", and the
	// row "hm_prev" its World's parameters and decorations; restoring swaps
	// them, so a restore is undone by another

	void Module::clear_rows(storage::Store *st, const ss_ &prefix)
	{
		st->batch([&](){
			for(const ss_ &k : st->list(prefix))
				st->remove(k);
		});
	}

	void Module::copy_rows(storage::Store *st, const ss_ &from, const ss_ &to)
	{
		st->batch([&](){
			for(const ss_ &k : st->list(to))
				st->remove(k);
			for(const ss_ &k : st->list(from)){
				ss_ v;
				if(st->get(k, v))
					st->set(to+k.substr(from.size()), v);
			}
		});
	}

	// The map's and the edits' rows as they are now
	void Module::hm_flush()
	{
		heightmap::access(m_server, [&](heightmap::Interface *ih){
			heightmap::Instance *map = ih->get_instance(m_w->world_scene);
			if(map)
				map->commit();
		});
		hm_edits_load();
		hm_edits_save();
		m_w->decor_dirty = true;
		save_decor();
	}

	void Module::hm_backup()
	{
		storage::Store *hs = m_host.save ? m_host.save->store("heightmap") :
				nullptr;
		if(!hs)
			return;
		hm_flush();
		const ss_ name = world_row("world");
		copy_rows(hs, name+"/", name+"~prev/");
		copy_rows(m_store, world_row("hm_edit")+"/",
				world_row("hm_prev_edit")+"/");
		json::Value meta = json::object();
		meta.set("params", m_w->world_applied);
		ss_ dec;
		m_store->get(world_row("decor"), dec);
		meta.set("decor", dec);
		m_store->set(world_row("hm_prev"), meta.stringify());
		log_i(MODULE, "World: the heightmap kept as the previous one (%zu "
				"edited samples)", m_w->hm_edits.size());
	}

	// The first World entity on the World's scene and its instance's index
	bool Module::world_entity(uint64_t &id, size_t &comp)
	{
		const uint64_t sid = scene_id(m_w->name);
		for(auto &p : m_entities){
			if(!sid || p.second.parent != sid || p.second.has_pos)
				continue;
			for(size_t i = 0; i < p.second.comps.size(); i++)
				if(m_types.count(p.second.comps[i].type) &&
						m_types[p.second.comps[i].type].world){
					id = p.first;
					comp = i;
					return true;
				}
		}
		return false;
	}

	// The previous heightmap back (swapped with this one): its samples,
	// edits, decorations and the World's parameters it was made by
	bool Module::hm_restore(const ss_ &by, ss_ &why)
	{
		storage::Store *hs = m_host.save ? m_host.save->store("heightmap") :
				nullptr;
		ss_ ms;
		uint64_t id = 0;
		size_t comp = 0;
		if(!hs || !m_w->world_scene || !m_store->get(world_row("hm_prev"), ms)){
			why = "no previous heightmap";
			return false;
		}
		if(m_session.running && !m_host.persistent){
			why = "the game is Running: End it first";
			return false;
		}
		if(!m_w->wp.heightmap()){
			why = "the World is voxels now: make its surface a heightmap first";
			return false;
		}
		const json::Value meta = json::load_string(ms.c_str());
		json::Value params = meta.get("params").deepcopy();
		world::Params pp;
		pp.from(params);
		if(!params.is_object() || !pp.heightmap() || !world_entity(id, comp)){
			why = "no heightmap World to restore";
			return false;
		}
		hm_flush();
		const ss_ name = world_row("world"), e = world_row("hm_edit")+"/",
				pe = world_row("hm_prev_edit")+"/", te = world_row("hm_tmp_edit")+"/";
		copy_rows(hs, name+"/", name+"~tmp/");
		copy_rows(hs, name+"~prev/", name+"/");
		copy_rows(hs, name+"~tmp/", name+"~prev/");
		clear_rows(hs, name+"~tmp/");
		copy_rows(m_store, e, te);
		copy_rows(m_store, pe, e);
		copy_rows(m_store, te, pe);
		clear_rows(m_store, te);
		ss_ dec;
		m_store->get(world_row("decor"), dec);
		m_store->set(world_row("decor"), jstr(meta, "decor"));
		json::Value now = json::object();
		now.set("params", m_w->world_applied);
		now.set("decor", dec);
		m_store->set(world_row("hm_prev"), now.stringify());
		// Made again from the save, as at a start (the map read, kept)
		decor_clear();
		m_w->decor_off.clear();
		heightmap::access(m_server, [&](heightmap::Interface *ih){
			ih->delete_instance(m_w->world_scene);
		});
		m_w->hm_edits_loaded = false;
		m_w->hm_edits.clear();
		m_w->hm_edits_dirty.clear();
		if(!apply_world(params, by, true, why))
			return false;
		// The World entity's parameters those it was made by
		auto it = m_entities.find(id);
		json::Value ej = entity_json(it->second);
		json::Value comps = ej.get("components").deepcopy();
		json::Value c0 = comps.at((unsigned)comp).deepcopy();
		params.del_key("materials_pin");
		c0.set("params", params);
		comps.set_at((unsigned)comp, c0);
		ej.set("components", comps);
		commit({std::make_pair(id, ej)}, nullptr);
		log_i(MODULE, "World by %s: the previous heightmap restored (%zu "
				"edited samples)", cs(by), m_w->hm_edits.size());
		history(by, "restored the previous heightmap");
		return true;
	}

	// {"op": "hm_regenerate"}: the heightmap generated anew, its
	// edited samples and a builder's decorations discarded (the map before
	// kept as the previous one: the undo restores it)
	void Module::regenerate_heightmap(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		(void)j;
		if(!m_w->world_scene || !m_w->wp.heightmap())
			return refuse("no heightmap World here");
		if(m_session.running && !m_host.persistent)
			return refuse("the game is Running: End it first");
		hm_backup();
		const size_t n = m_w->hm_edits.size();
		for(auto &e : m_w->hm_edits)
			m_w->hm_edits_dirty.insert(std::make_pair(floor_div(e.first.first,
					HM_EDIT_CHUNK), floor_div(e.first.second, HM_EDIT_CHUNK)));
		m_w->hm_edits.clear();
		hm_edits_save();
		for(auto &d : m_w->decor)
			d.second.hand = false;
		m_w->decor_off.clear();
		m_w->decor_dirty = true;
		save_decor();
		m_w->hm_force = true;
		ss_ why;
		const bool ok = apply_world(world_params(), p.name, false, why);
		m_w->hm_force = false;
		if(!ok)
			return refuse(why);
		std::deque<Change> &u = m_undo[p.name];
		Change nc;
		nc.hm_restore = true;
		u.push_back(nc);
		while(u.size() > UNDO_MAX)
			u.pop_front();
		log_i(MODULE, "World by %s: the heightmap generated anew, %zu edited "
				"samples discarded (%zu to undo)", cs(p.name), n, u.size());
		history(p.name, "generated the heightmap anew");
		send_state(peer);
	}

	// A heightmap surface: builtin/heightmap's map in the World's scene,
	// generated from the same heights unless the save had it as applied;
	// its grass, rock and sand the biome's top, stone and riverbed layers
	// [KIT_HEIGHTMAP_REGEN_LOSS] At a start (first) the save's map is kept
	// even where the World's parameters differ from those it was made by
	// (a warning): only a builder's change generates it again, and then
	// only its unedited samples (hm_overlay())
	int Module::hm_chunk(const world::Params &p)
	{
		int c = 4;
		while(c < 64 && c < std::min(p.width, p.depth))
			c *= 2;
		return c;
	}

	bool Module::apply_heightmap(const world::Params &p, world::Heights &h,
			const sv_<int> &layers, const world::Ids &ids, bool again,
			bool first, uint32_t &hash, ss_ &why)
	{
		bool generated = false;
		heightmap::Size size;
		// [KIT_NO_WORLD] chunks of 64, or a side under 64 the next power of
		// two (4 at least): a 192x8 World's map is 192x8, not 192x64
		size.chunk_size = hm_chunk(p);
		size.chunks_x = (p.width + size.chunk_size - 1) / size.chunk_size;
		size.chunks_z = (p.depth + size.chunk_size - 1) / size.chunk_size;
		size.cell_size = 1;
		size.base_y = -100;
		size.materials = 5;
		// [KIT_HM_ORIGIN] on the voxels' finite area (its corner x0(),
		// z0()), so a resize grows every side; a World from before at the
		// world's origin
		if(!m_w->hm_corner){
			size.origin_x = (float)p.x0();
			size.origin_z = (float)p.z0();
		}
		heightmap::access(m_server, [&](heightmap::Interface *ih){
			heightmap::Instance *map = ih->get_instance(m_w->world_scene);
			bool loaded = false;
			if(!map){
				map = ih->create_instance(m_w->world_scene, size);
				loaded = map->set_save(m_host.save, world_row("world"));
			}
			if(loaded && again && first)
				warn("the save's heightmap kept, though the World's "
						"parameters differ from those it was made by; a change "
						"of them generates its unedited samples again");
			if(!loaded || (again && !first)){
				generated = true;
				heightmap::GenerateParams gp;
				gp.seed = p.seed;
				// [KIT_CRAG_PLAYTEST_1] The ground's height itself: a flat
				// one at its level, a whole number (the editor's 1 grid),
				// not a voxel column's top (level + 0.5); a voxel built on
				// it is the cell its surface cuts through, half sunk
				gp.height_fn = [&](float x, float z){ return h.at(x, z); };
				// Sand (the riverbed's layer) where a voxel column's top
				// is under the sea or a beach over it, as the voxels have
				// it: a flat ground at the sea's level its top's
				gp.sand_below = p.sand_to() - 0.5f;
				map->generate(gp);
				if(layers != sv_<int>{0, 1, 2})
					for(int z = 0; z < map->samples_z(); z++)
					for(int x = 0; x < map->samples_x(); x++){
						const heightmap::Weights w = map->get_weights(x, z);
						heightmap::Weights o{};
						for(int k = 0; k < 3; k++)
							o[layers[k]] = (uint8_t)std::min(255,
									o[layers[k]] + w[k]);
						map->set_weights(x, z, o);
					}
				hm_overlay(map, h);
			}
			hash = map->content_hash();
			log_i(MODULE, "World: the heightmap from (%i,%i) to (%i,%i)",
					hm_ox(map), hm_oz(map), hm_ox(map) + map->samples_x() - 1,
					hm_oz(map) + map->samples_z() - 1);
		});
		decor_start(p, ids, generated);
		return why.empty();
	}

	// ---- [KIT] stage 4f: decorations on a heightmap surface, as voxel
	// objects ([VOXEL_OBJECTS]): a model a structure (its voxels Kit's),
	// an object a decoration, the list saved in the row "decor"

	// The scene's voxel objects, made at the first need
	voxel_objects::Instance* Module::decor_instance()
	{
		voxel_objects::Instance *vo = nullptr;
		voxel_objects::access(m_server, [&](voxel_objects::Interface *iv){
			vo = iv->get_instance(m_w->world_scene);
			if(!vo)
				vo = iv->create_instance(m_w->world_scene);
		});
		return vo;
	}

	// A structure's model, made once from the material set's voxels
	bool Module::decor_model(const ss_ &name)
	{
		if(m_w->decor_models.count(name))
			return true;
		auto si = m_w->materials.structures.find(name);
		if(si == m_w->materials.structures.end())
			return false;
		const world::Structure &st = si->second;
		sv_<interface::VoxelTypeId> ids;
		voxelworld::access(m_server, m_w->world_scene, [&](voxelworld::Instance *w){
			for(const ss_ &c : st.cells){
				interface::VoxelName n;
				n.block_name = c;
				const interface::VoxelDefinition *d = c.empty() ? nullptr :
						w->get_voxel_reg()->get(n);
				ids.push_back(d ? d->id : 0);
			}
		});
		voxel_objects::access(m_server, m_w->world_scene,
				[&](voxel_objects::Instance *vo){
			voxel_objects::Model *m = vo->get_model("kit_"+name);
			if(!m)
				m = vo->create_model("kit_"+name, st.sx, st.sy, st.sz);
			for(int y = 0; y < st.sy; y++)
			for(int z = 0; z < st.sz; z++)
			for(int x = 0; x < st.sx; x++)
				m->set_voxel(x, y, z, ids[((size_t)y * st.sz + z) * st.sx + x]);
		});
		m_w->decor_models.insert(name);
		return true;
	}

	// ---- [KIT_FREE_PREFAB] A prefab's copy as a free object: kit/prefab_copy's
	// mode "free". Its root's place and turn are the object's, no voxel of it is
	// in the world; its members are under the root as a stamped copy's. A model
	// per prefab and voxels_version in each scene with a copy of it, so a save
	// changes all of them. The objects follow the entities and prefabs here,
	// after whatever changed them. Not saved: the rows say it all

	bool Module::is_free(const Entity &e)
	{
		if(!is_root(e))
			return false;
		for(const Instance &in : e.comps)
			if(in.type == PREFAB_ROOT)
				return jstr(in.params, "mode") == "free";
		return false;
	}

	// A decoration's object: its structure's origin cell on (x, y, z),
	// turned by yaw about it
	void Module::decor_object(Decor &d)
	{
		if(!decor_model(d.structure))
			return;
		const world::Structure &st = m_w->materials.structures[d.structure];
		const magic::Quaternion q(0, d.yaw, 0);
		const magic::Vector3 pos = magic::Vector3(d.x, d.y, d.z) -
				q * magic::Vector3(st.ox + 0.5f, (float)st.oy, st.oz + 0.5f);
		voxel_objects::access(m_server, m_w->world_scene,
				[&](voxel_objects::Instance *vo){
			if(d.node)
				vo->remove_object(d.node);
			d.node = vo->create_object("kit_"+d.structure, pos, q);
		});
	}

	uint64_t Module::add_decor(const ss_ &structure, float x, float y, float z,
			float yaw)
	{
		Decor d;
		d.structure = structure;
		d.x = x, d.y = y, d.z = z, d.yaw = yaw;
		const uint64_t id = m_w->next_decor++;
		decor_object(d);
		m_w->decor[id] = d;
		m_w->decor_dirty = true;
		return id;
	}

	void Module::remove_decor(uint64_t id)
	{
		auto it = m_w->decor.find(id);
		if(it == m_w->decor.end())
			return;
		if(it->second.node)
			voxel_objects::access(m_server, m_w->world_scene,
					[&](voxel_objects::Instance *vo){
				vo->remove_object(it->second.node);
			});
		m_w->decor.erase(it);
		m_w->decor_dirty = true;
	}

	void Module::save_decor()
	{
		if(!m_w->decor_dirty)
			return;
		m_w->decor_dirty = false;
		json::Value a = json::array();
		auto put = [&](const Decor &d){
			json::Value r = json::array();
			r.append(d.structure);
			for(float v : {d.x, d.y, d.z, d.yaw})
				r.append((double)v);
			// [KIT_HEIGHTMAP_REGEN_LOSS] a builder's
			if(d.hand)
				r.append(true);
			a.append(r);
		};
		for(auto &d : m_w->decor)
			put(d.second);
		for(const Decor &d : m_w->decor_off)
			put(d);
		m_store->set(world_row("decor"), a.stringify());
	}

	// FNV-1a over the decorations, in their order: their structures' names
	// and their places in sixteenths
	uint32_t Module::decor_hash()
	{
		uint32_t h = 2166136261u;
		auto add = [&](uint8_t b){ h ^= b; h *= 16777619u; };
		for(auto &d : m_w->decor){
			for(char c : d.second.structure)
				add((uint8_t)c);
			for(float v : {d.second.x, d.second.y, d.second.z, d.second.yaw}){
				const int32_t i = (int32_t)std::floor(v * 16 + 0.5f);
				for(int k = 0; k < 4; k++)
					add((uint8_t)(i >> (k * 8)));
			}
		}
		return h;
	}

	// The decoration a heightmap's sample (x, z) carries by the biome's
	// scatter (a structure more than a cell, on dry ground not too steep):
	// "" none
	ss_ Module::decor_pick(heightmap::Instance *map, const world::BiomeIds &b,
			const sv_<world::StructIds> &structs, uint32_t seed, int x, int z,
			double mult, float &yaw)
	{
		// [KIT_HM_ORIGIN] (x, z) a world cell, its sample from the origin
		const int ox = hm_ox(map), oz = hm_oz(map);
		const float h = map->get_height(x - ox, z - oz);
		float steep = 0;
		for(int k = 0; k < 4; k++){
			const int nx = x - ox + (k == 0) - (k == 1),
					nz = z - oz + (k == 2) - (k == 3);
			if(nx >= 0 && nz >= 0 && nx < map->samples_x() &&
					nz < map->samples_z())
				steep = std::max(steep, std::fabs(map->get_height(nx, nz) - h));
		}
		int turns = 0;
		const int k = world::pick_surface(b, seed, x, z, (int)std::floor(h),
				m_w->wp, mult, turns);
		if(k < 0 || b.decors[k].on != 't' || steep > 0.8f)
			return "";
		const world::StructIds &s = structs[b.decors[k].s];
		if(s.sx * s.sy * s.sz <= 1)
			return "";
		// Any angle: an object turns freely
		yaw = (float)(world::hash_at(seed, x, 1, z, 99) % 360);
		return s.name;
	}

	// The decorations removed: their objects and the list (the row
	// "decor" is save_decor()'s)
	void Module::decor_clear()
	{
		for(auto &d : m_w->decor)
			if(d.second.node)
				voxel_objects::access(m_server, m_w->world_scene,
						[&](voxel_objects::Instance *vo){
					vo->remove_object(d.second.node);
				});
		m_w->decor.clear();
	}

	// The decorations at a start: generated with a generated map (the
	// biome's scatter over its samples), else the save's
	// [KIT_HEIGHTMAP_REGEN_LOSS] A generated map keeps a builder's
	// decorations (the row's, "hand"), each on the ground there, those off
	// the map kept aside
	void Module::decor_start(const world::Params &p, const world::Ids &ids,
			bool generated)
	{
		decor_clear();
		ss_ row;
		const bool had = m_store->get(world_row("decor"), row);
		const bool saved = !generated && had;
		struct New { ss_ s; float x, y, z, yaw; bool hand; };
		sv_<New> made;
		if(had){
			const json::Value a = json::load_string(row.c_str());
			for(unsigned i = 0; a.is_array() && i < a.size(); i++){
				const json::Value &r = a.at(i);
				const bool hand = r.size() == 6 && r.at(5).is_true();
				if(r.is_array() && (r.size() == 5 || r.size() == 6) &&
						r.at(0).is_string() && (saved || hand) &&
						m_w->materials.structures.count(r.at(0).as_string()))
					made.push_back({r.at(0).as_string(),
						(float)r.at(1).as_number(), (float)r.at(2).as_number(),
						(float)r.at(3).as_number(), (float)r.at(4).as_number(),
						hand});
			}
		}
		m_w->decor_off.clear();
		if(!saved && !p.with_decorations() && made.empty()){
			m_w->decor_dirty = true;
			save_decor();
			return;
		}
		if(!decor_instance())
			return;
		// Those off the map aside, the others on its ground (a generated
		// one's)
		heightmap::access(m_server, m_w->world_scene,
				[&](heightmap::Instance *map){
			sv_<New> on;
			const float ox = (float)hm_ox(map), oz = (float)hm_oz(map);
			for(New &n : made){
				if(n.x < ox - 0.5f || n.z < oz - 0.5f ||
						n.x > ox + map->samples_x() - 0.5f ||
						n.z > oz + map->samples_z() - 0.5f){
					if(n.hand){
						Decor d;
						d.structure = n.s;
						d.x = n.x, d.y = n.y, d.z = n.z, d.yaw = n.yaw;
						d.hand = true;
						m_w->decor_off.push_back(d);
					}
					continue;
				}
				if(!saved)
					n.y = decor_y(map, n.x, n.z);
				on.push_back(n);
			}
			made.swap(on);
		});
		if(saved){
		} else if(p.with_decorations()){
			// Not where a builder's stands
			std::set<std::pair<int, int>> taken;
			for(const New &n : made)
				for(int dz = -1; dz <= 1; dz++)
				for(int dx = -1; dx <= 1; dx++)
					taken.insert(std::make_pair((int)std::floor(n.x + 0.5f) + dx,
							(int)std::floor(n.z + 0.5f) + dz));
			heightmap::access(m_server, m_w->world_scene,
					[&](heightmap::Instance *map){
				// [KIT_HM_ORIGIN] by world cell
				const int ox = hm_ox(map), oz = hm_oz(map);
				for(int z = oz; z < oz + map->samples_z(); z++)
				for(int x = ox; x < ox + map->samples_x(); x++){
					if(taken.count(std::make_pair(x, z)))
						continue;
					// Not on the spawn (world_spawn: the middle)
					if(std::abs(x - ox - map->samples_x() / 2) <= 3 &&
							std::abs(z - oz - map->samples_z() / 2) <= 3)
						continue;
					float yaw = 0;
					const ss_ s = decor_pick(map, ids, ids.structs, p.seed, x, z,
							1, yaw);
					if(!s.empty())
						made.push_back({s, (float)x, decor_y(map, (float)x,
								(float)z), (float)z, yaw, false});
				}
			});
		}
		for(const New &n : made)
			m_w->decor[add_decor(n.s, n.x, n.y, n.z, n.yaw)].hand = n.hand;
		m_w->decor_dirty = true;
		save_decor();
		size_t hand = 0;
		for(auto &d : m_w->decor)
			hand += d.second.hand;
		log_i(MODULE, "World: %zu decorations on the heightmap (%s), %zu of "
				"them a builder's, %zu off the map", m_w->decor.size(),
				saved ? "the save's" : "generated", hand, m_w->decor_off.size());
	}

	// The decorations over a rectangle of samples back on the ground
	void Module::reseat_decor(int x0, int z0, int x1, int z1)
	{
		sv_<uint64_t> moved;
		heightmap::access(m_server, m_w->world_scene, [&](heightmap::Instance *map){
			for(auto &d : m_w->decor){
				if(d.second.x < x0 - 0.5f || d.second.x > x1 + 0.5f ||
						d.second.z < z0 - 0.5f || d.second.z > z1 + 0.5f)
					continue;
				const float y = decor_y(map, d.second.x, d.second.z);
				if(std::fabs(y - d.second.y) < 0.01f)
					continue;
				d.second.y = y;
				moved.push_back(d.first);
			}
		});
		for(uint64_t id : moved)
			decor_object(m_w->decor[id]);
		if(!moved.empty())
			m_w->decor_dirty = true;
	}

	// ---- [KIT] stage 4f: the terrain brushes (api.h's "terrain" op)

	// Kit's material set as the brushes see a world's voxels: every biome's
	// roles and decorations as ids, the kinds of cells
	bool Module::make_brush(voxelworld::Instance *w, world::Brush &br, ss_ &why)
	{
		interface::VoxelRegistry *reg = w->get_voxel_reg();
		auto id = [&](const ss_ &name) -> interface::VoxelTypeId {
			interface::VoxelName n;
			n.block_name = name;
			const interface::VoxelDefinition *d = reg->get(n);
			if(!d && why.empty())
				why = "voxel "+name+" is not registered";
			return d ? d->id : 0;
		};
		br.p = m_w->wp;
		br.air = id("air");
		for(auto &b : m_w->materials.biomes){
			world::BiomeIds bi;
			world::resolve_biome(m_w->materials, b.second, id, br.structs, bi);
			br.biomes.push_back(std::make_pair(b.first, bi));
			for(interface::VoxelTypeId v : {bi.top, bi.filler, bi.stone,
					bi.riverbed, bi.cave_floor, bi.cave_wall, bi.hard, bi.ore})
				if(v)
					br.ground.insert(v);
			for(interface::VoxelTypeId v : {bi.top, bi.filler, bi.riverbed})
				if(v)
					br.surface.insert(v);
			if(bi.water){
				br.water.insert(bi.water);
				br.soft.insert(bi.water);
			}
			if(b.first == m_w->wp.biome)
				br.world = bi;
		}
		br.soft.insert(br.air);
		for(auto &v : m_w->materials.voxels)
			if(v.second.kind == "plant")
				br.soft.insert(id(v.first));
		return why.empty();
	}

	// A column's cells from over its top down, as runs: "kit/grass 3,
	// kit/dirt 0..2, kit/stone -4..-1" (what a check reads)
	ss_ Module::describe_column(voxelworld::Instance *w, world::Brush &br, int x,
			int z, int hi, int lo)
	{
		ss_ out, run;
		int from = 0, to = 0;
		auto flush = [&](){
			if(run.empty())
				return;
			out += (out.empty() ? "" : ", ")+run+" "+(from == to ? itos(from) :
					itos(to)+".."+itos(from));
		};
		for(int y = hi; y >= lo; y--){
			interface::VoxelTypeId v = 0;
			ss_ name = "?";
			if(br.get(x, y, z, v)){
				const interface::VoxelDefinition *d = w->get_voxel_reg()->get(v);
				name = d ? d->name.block_name : "?";
			}
			if(name == run){
				to = y;
				continue;
			}
			flush();
			run = name, from = to = y;
		}
		flush();
		return out;
	}

	// One dab of a stroke (or a fill, or a look at a column). Everything
	// in it is checked here; the client is trusted with nothing
	void Module::terrain(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		if(!m_w->world_scene)
			return refuse("the app has no World");
		const ss_ tool = jstr(j, "tool");
		static const std::set<ss_> TOOLS = {"raise", "lower", "smooth",
			"flatten", "paint", "fill", "decorate", "dedecorate", "column",
			"reset", "seed"};
		if(!TOOLS.count(tool))
			return refuse("tool: raise, lower, smooth, flatten, paint, fill, "
					"decorate, dedecorate, reset, seed or column");
		// [KIT_AIRSHIPS_2] on a heightmap's World, "on": "voxels" works on
		// its voxels (a floating island) instead of the map; a seed is
		// always voxels
		const bool on_voxels = tool == "seed" || jstr(j, "on") == "voxels";
		if(tool == "reset" && on_voxels)
			return refuse("reset: a heightmap's samples");
		if(tool == "reset" && !m_w->wp.heightmap())
			return refuse("reset: a heightmap's (a voxel World's edited "
					"sections are generated again from their list)");
		auto num = [&](const char *k, double lo, double hi, double def,
				double &out) -> bool {
			const json::Value &v = j.get(k);
			if(v.is_undefined()){
				out = def;
				return true;
			}
			if(!v.is_number() || !std::isfinite(v.as_number()) ||
					v.as_number() < lo || v.as_number() > hi){
				refuse(ss_(k)+": a number "+ftos(lo)+" to "+ftos(hi));
				return false;
			}
			out = v.as_number();
			return true;
		};
		// [KIT_AGENT_NEXT_2] 4: a heightmap's rectangle at once (an agent's
		// edit_terrain), as the point and x1, z1
		const json::Value &aj = j.get("area");
		const bool area = !aj.is_undefined();
		double amount = 0;
		if(area){
			if(!m_w->wp.heightmap() || on_voxels || !(tool == "raise" ||
					tool == "lower" || tool == "flatten" || tool == "smooth"))
				return refuse("area: a heightmap's raise, lower, flatten or "
						"smooth (a voxel World: edit_voxels)");
			bool ok = aj.is_array() && aj.size() == 4;
			for(unsigned k = 0; ok && k < 4; k++)
				ok = aj.at(k).is_number() && std::fabs(aj.at(k).as_number()) <=
						MAX_COORD;
			if(!ok || std::fabs(aj.at(2u).as_number() - aj.at(0u).as_number()) >=
					MAX_AREA || std::fabs(aj.at(3u).as_number() -
					aj.at(1u).as_number()) >= MAX_AREA)
				return refuse("area: [x0, z0, x1, z1], "+itos(MAX_AREA)+
						" cells a side at most");
			if(!num("amount", 0, 64, 1, amount))
				return;
		}
		double x, y, z, x1, z1, size, strength, level, stroke;
		if(area){
			x = aj.at(0u).as_number(), z = aj.at(1u).as_number(), y = 0;
			x1 = aj.at(2u).as_number(), z1 = aj.at(3u).as_number();
		}
		if((!area && (!num("x", -MAX_COORD, MAX_COORD, NAN, x) ||
				!num("y", -MAX_COORD, MAX_COORD, NAN, y) ||
				!num("z", -MAX_COORD, MAX_COORD, NAN, z) ||
				!num("x1", -MAX_COORD, MAX_COORD, 0, x1) ||
				!num("z1", -MAX_COORD, MAX_COORD, 0, z1))) ||
				!num("size", 1, MAX_BRUSH, 3, size) ||
				!num("strength", 1, 5, 2, strength) ||
				!num("level", -MAX_COORD, MAX_COORD, 0, level) ||
				!num("stroke", 0, 9e15, -1, stroke))
			return;
		if(std::isnan(x) || std::isnan(y) || std::isnan(z))
			return refuse("x, y, z: the point");
		if(stroke >= 0 && stroke != std::floor(stroke))
			return refuse("stroke: a whole number");
		if(tool == "fill" && (std::fabs(x1 - x) >= MAX_FILL ||
				std::fabs(z1 - z) >= MAX_FILL))
			return refuse("fill: "+itos(MAX_FILL)+" cells a side at most");
		ss_ biome = jstr(j, "biome");
		if(biome.empty())
			biome = m_w->wp.biome;
		if(!m_w->materials.biomes.count(biome) && !(tool == "fill" &&
				biome == "water"))
			return refuse("biome: one of the material set's"+ss_(tool ==
					"fill" ? ", or water" : ""));
		// [KIT_SYMMETRY] a dab in the authored slice (a fill's both corners)
		{
			symmetry::Config cf;
			const Entity *sym = tool == "column" ? nullptr :
					sym_scene(m_w->world_scene, cf);
			const int cx = (int)std::floor(x + 0.5), cz = (int)std::floor(z + 0.5);
			if(sym && (!cf.editable(cx, cz) || ((tool == "fill" || area) &&
					!cf.editable((int)std::floor(x1 + 0.5), (int)std::floor(z1 + 0.5)))))
				return refuse("("+itos(cx)+","+itos(cz)+") is outside kit/symmetry "+
						itos(sym->id)+"'s authored slice "+cf.slice);
		}
		// The editor's undo: a stroke's dabs one change
		Change *c = nullptr;
		if(tool != "column"){
			std::deque<Change> &u = m_undo[p.name];
			if(stroke < 0 || u.empty() || u.back().stroke != (int64_t)stroke){
				Change nc;
				nc.stroke = stroke < 0 ? -2 : (int64_t)stroke;
				u.push_back(nc);
				while(u.size() > UNDO_MAX)
					u.pop_front();
			}
			c = &u.back();
		}
		const int r = (int)std::floor(size + 0.5);
		const double s = std::floor(strength + 0.5);
		ss_ what, why;
		if(m_w->wp.heightmap() && !on_voxels)
			what = terrain_heightmap(p, tool, x, y, z, x1, z1, r, s, level,
					biome, c, why, area, amount);
		else
			what = terrain_voxels(p, tool, x, y, z, x1, z1, r, s, level, biome,
					c, why);
		if(!why.empty())
			return refuse(why);
		save_decor();
		hm_edits_save();
		const size_t undo = m_undo[p.name].size();
		log_i(MODULE, "Terrain by %s: %s%s", cs(p.name), cs(what),
				c ? cs(", stroke "+itos((int64_t)stroke)+" ("+itos(undo)+
				" to undo)") : "");
		history(p.name, "terrain: "+tool);
		json::Value a = json::object();
		a.set("tool", tool);
		a.set("stroke", stroke);
		a.set("undo", (int64_t)undo);
		a.set("what", what);
		network::send(m_server, peer, "kit:terrain", a.stringify());
	}

	ss_ Module::terrain_voxels(Peer &p, const ss_ &tool, double fx, double fy,
			double fz, double fx1, double fz1, int r, double s, double level,
			const ss_ &biome, Change *c, ss_ &why)
	{
		const int cx = (int)std::floor(fx + 0.5), cy = (int)std::floor(fy + 0.5),
				cz = (int)std::floor(fz + 0.5);
		const int L = (int)std::floor(level + 0.5);
		ss_ what;
		// [KIT_DEDECORATE] the World's generator with its decorations and
		// without (made out here: diff_generator())
		up_<world::Generator> deco, bare;
		if(tool == "dedecorate"){
			deco = diff_generator();
			bare = diff_generator();
			bare->p.decorations = false;
		}
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			world::Brush br;
			if(!make_brush(w, br, why))
				return;
			// [KIT_AIRSHIPS_2] a heightmap's voxels have no sea
			if(m_w->wp.heightmap())
				br.p.sea_level = INT_MIN / 2;
			br.get = [&](int x, int y, int z, interface::VoxelTypeId &v){
				uint32_t id = 0;
				if(!voxel_id(w, pv::Vector3DInt32(x, y, z), id))
					return false;
				v = type_of(w, id);
				// [KIT_AIRSHIPS_2] (a heightmap's cell not loaded: air)
				if(!v)
					v = br.air;
				return true;
			};
			// [KIT_SYMMETRY] the dab's cells, written into the other slices after
			sv_<pv::Vector3DInt32> dab;
			br.set = [&](int x, int y, int z, interface::VoxelTypeId v){
				const pv::Vector3DInt32 q(x, y, z);
				uint32_t old = 0;
				if(!hm_section(w, q) || !voxel_id(w, q, old))
					return;
				if(c)
					c->cells.emplace(std::make_tuple(x, y, z), old);
				set_id(w, q, v);
				mark(w, m_w->world_scene, q, 'k', p.name);
				dab.push_back(q);
			};
			const world::BiomeIds *sel = &br.world;
			for(auto &b : br.biomes)
				if(b.first == biome)
					sel = &b.second;
			// The columns in the dab's circle, their tops near the point
			const int hi = cy + r + 6, lo = cy - r - 24;
			size_t columns = 0;
			std::map<std::pair<int, int>, int> tops;
			auto top = [&](int x, int z, int &t) -> bool {
				auto it = tops.find(std::make_pair(x, z));
				if(it != tops.end()){
					t = it->second;
					return it->second != INT_MIN;
				}
				const bool ok = br.top_of(x, z, hi, lo, t);
				tops[std::make_pair(x, z)] = ok ? t : INT_MIN;
				return ok;
			};
			auto circle = [&](std::function<void(int, int, double)> f){
				for(int dz = -r; dz <= r; dz++)
				for(int dx = -r; dx <= r; dx++){
					const double d = std::sqrt((double)(dx * dx + dz * dz));
					if(d <= r + 0.01)
						f(cx + dx, cz + dz, d);
				}
			};
			if(tool == "seed"){
				// [KIT_AIRSHIPS_2] an island's seed in the air: a ball of the
				// biome's ground (radius the size, 1 a single cell), its top
				// cells top, filler under them, stone deeper
				const int R = r - 1;
				for(int dz = -R; dz <= R; dz++)
				for(int dx = -R; dx <= R; dx++){
					int t = INT_MIN;
					for(int dy = R; dy >= -R; dy--){
						if(dx * dx + dy * dy + dz * dz > R * R + R)
							continue;
						const int x = cx + dx, y = cy + dy, z = cz + dz;
						interface::VoxelTypeId v = 0;
						if(!br.get(x, y, z, v) || !br.soft.count(v))
							continue;
						if(t == INT_MIN)
							t = y;
						br.put(x, y, z, y == t ? sel->top : y >= t -
								sel->filler_depth ? sel->filler : sel->stone);
					}
					columns += t != INT_MIN;
				}
			} else if(tool == "raise" || tool == "lower"){
				const int sign = tool == "raise" ? 1 : -1;
				circle([&](int x, int z, double d){
					int t;
					if(!top(x, z, t))
						return;
					const double f = 1 - (d / (r + 1)) * (d / (r + 1));
					const int a = std::max(1, (int)std::floor(s * f + 0.5));
					br.set_column(x, z, t, t + sign * a, br.biome_of(x, z, t));
					columns++;
				});
			} else if(tool == "smooth"){
				const double k = std::min(1.0, 0.3 + 0.2 * s);
				std::map<std::pair<int, int>, int> next;
				circle([&](int x, int z, double){
					int t;
					if(!top(x, z, t))
						return;
					double sum = 0;
					int n = 0;
					for(int dz = -2; dz <= 2; dz++)
					for(int dx = -2; dx <= 2; dx++){
						int u;
						if(top(x + dx, z + dz, u))
							sum += u, n++;
					}
					next[std::make_pair(x, z)] = t + (int)std::floor(
							(sum / n - t) * k + 0.5);
				});
				for(auto &q : next){
					const int t = tops[q.first];
					if(q.second != t)
						br.set_column(q.first.first, q.first.second, t, q.second,
								br.biome_of(q.first.first, q.first.second, t));
					columns++;
				}
			} else if(tool == "flatten"){
				const int step = std::max(1, (int)s);
				circle([&](int x, int z, double){
					int t;
					if(!top(x, z, t))
						return;
					const int t2 = t + std::max(-step, std::min(step, L - t));
					if(t2 != t)
						br.set_column(x, z, t, t2, br.biome_of(x, z, t));
					columns++;
				});
			} else if(tool == "paint"){
				circle([&](int x, int z, double){
					int t;
					if(!top(x, z, t))
						return;
					br.set_column(x, z, t, t, *sel);
					columns++;
				});
			} else if(tool == "decorate"){
				// In a cave (ground over the point): its floor's and wall's
				// decorations round the point; else the surface's
				bool roofed = false;
				for(int y = cy + 2; y <= cy + 32 && !roofed; y++)
					roofed = br.is_ground(cx, y, cz);
				const double mult = 2 * s;
				const uint32_t seed = m_w->wp.seed ^ world::BRUSH_SALT;
				if(roofed){
					for(int dy = -r; dy <= r; dy++)
					for(int dz = -r; dz <= r; dz++)
					for(int dx = -r; dx <= r; dx++){
						if(dx * dx + dy * dy + dz * dz > r * r)
							continue;
						const int x = cx + dx, y = cy + dy, z = cz + dz;
						interface::VoxelTypeId v = 0, up = 0;
						if(!br.get(x, y, z, v) || !br.ground.count(v) ||
								!br.get(x, y + 1, z, up))
							continue;
						if(up == br.air){
							const interface::VoxelTypeId put = world::pick_cave(
									*sel, br.structs, seed, x, y + 1, z, 'c', mult);
							if(put)
								br.put(x, y + 1, z, put);
							continue;
						}
						bool open = false;
						for(int k = 0; k < 5 && !open; k++){
							interface::VoxelTypeId nv = 0;
							open = br.get(x + (k == 0) - (k == 1), y - (k == 4),
									z + (k == 2) - (k == 3), nv) && nv == br.air;
						}
						if(open){
							const interface::VoxelTypeId put = world::pick_cave(
									*sel, br.structs, seed, x, y, z, 'v', mult);
							if(put)
								br.put(x, y, z, put);
						}
					}
					what = "decorate (a cave)";
				} else {
					circle([&](int x, int z, double){
						int t, turns = 0;
						if(!top(x, z, t))
							return;
						columns++;
						const int k = world::pick_surface(*sel, seed, x, z, t,
								m_w->wp, mult, turns);
						if(k >= 0)
							br.place(br.structs[sel->decors[k].s], turns, x, t + 1,
									z, sel->decors[k].on == 'w');
					});
				}
			} else if(tool == "dedecorate"){
				// [KIT_DEDECORATE] the brush's box generated twice, with the
				// World's decorations and without: a cell that still holds
				// what the decorated one has, where the bare one differs, gets
				// the bare one's; what a builder changed stays.
				// simplified: from 24 under the point to 16 over it (a tree's
				// crown, a cave's floor near it); a tree crossing the brush's
				// edge is cut there
				const int y0 = cy - r - 24, y1 = cy + r + 16;
				const pv::Region box(pv::Vector3DInt32(cx - r, y0, cz - r),
						pv::Vector3DInt32(cx + r, y1, cz + r));
				interface::VoxelVolume dv(box), bv(box);
				deco->generate(m_w->world_scene, pv::Vector3DInt16(0, 0, 0), dv);
				bare->generate(m_w->world_scene, pv::Vector3DInt16(0, 0, 0), bv);
				const uint32_t sm = state_mask(w->get_voxel_reg()->get_format());
				circle([&](int x, int z, double){
					columns++;
					for(int y = y0; y <= y1; y++){
						const uint32_t d = dv.getVoxelAt(x, y, z).data & sm,
								b = bv.getVoxelAt(x, y, z).data & sm;
						uint32_t now = 0;
						if(d != b && voxel_id(w, pv::Vector3DInt32(x, y, z), now) &&
								(now & sm) == d)
							br.put(x, y, z, type_of(w, b));
					}
				});
				// What it left unlike the undecorated ground (a check's: the
				// builder's cells alone)
				size_t unlike = 0;
				circle([&](int x, int z, double){
					for(int y = y0; y <= y1; y++){
						uint32_t now = 0;
						unlike += voxel_id(w, pv::Vector3DInt32(x, y, z), now) &&
								(now & sm) != (bv.getVoxelAt(x, y, z).data & sm);
					}
				});
				what = "dedecorate ("+itos(unlike)+" cells left unlike the "
						"undecorated ground)";
			} else if(tool == "fill"){
				const int x0 = std::min(cx, (int)std::floor(fx1 + 0.5)),
						x1 = std::max(cx, (int)std::floor(fx1 + 0.5)),
						z0 = std::min(cz, (int)std::floor(fz1 + 0.5)),
						z1 = std::max(cz, (int)std::floor(fz1 + 0.5));
				interface::VoxelTypeId water = br.world.water;
				for(auto &b : br.biomes)
					if(!water)
						water = b.second.water;
				if(biome == "water" && !water){
					why = "no biome of the material set has water";
					return;
				}
				for(int z = z0; z <= z1; z++)
				for(int x = x0; x <= x1; x++){
					int t;
					if(!br.top_of(x, z, L + 8, L - MAX_FILL, t) || t >= L)
						continue;
					columns++;
					if(biome != "water"){
						br.set_column(x, z, t, L, *sel);
						continue;
					}
					for(int y = t + 1; y <= L; y++){
						interface::VoxelTypeId v = 0;
						if(br.get(x, y, z, v) && br.soft.count(v) &&
								!br.water.count(v))
							br.put(x, y, z, water);
					}
				}
				what = "fill "+biome+" ("+itos(x0)+","+itos(z0)+") to ("+
						itos(x1)+","+itos(z1)+") up to "+itos(L)+": "+
						itos(columns)+" columns, "+itos(br.written)+" cells";
			}
			symmetry::Config cf;
			size_t images = 0;
			if(!dab.empty() && sym_scene(m_w->world_scene, cf))
				images = sym_write(w, m_w->world_scene, cf, dab, c ? &c->cells :
						nullptr, p.name);
			int t;
			const bool has = br.top_of(cx, cz, hi, lo, t);
			if(what.empty() || tool == "decorate" || tool == "dedecorate")
				what = (what.empty() ? tool : what)+" at ("+itos(cx)+","+
						itos(cy)+","+itos(cz)+") size "+itos(r)+" strength "+
						itos((int)s)+": "+itos(columns)+" columns, "+
						itos(br.written)+" cells";
			what += "; column ("+itos(cx)+","+itos(cz)+"): "+(has ?
					describe_column(w, br, cx, cz, t + 2, t - 6) : ss_("none"));
			if(images)
				what += "; "+itos(images)+" images";
		});
		return what;
	}

	ss_ Module::terrain_heightmap(Peer &p, const ss_ &tool, double fx, double fy,
			double fz, double fx1, double fz1, int r, double s, double level,
			const ss_ &biome, Change *c, ss_ &why, bool area,
			double amount)
	{
		(void)p;
		(void)fy;
		if(tool == "fill" && biome == "water"){
			why = "no water on a heightmap yet";
			return "";
		}
		const int cx = (int)std::floor(fx + 0.5), cz = (int)std::floor(fz + 0.5);
		const world::Biome &sel = m_w->materials.biomes[biome];
		ss_ what;
		size_t samples = 0, added = 0, images = 0;
		int bx0 = cx - r - 1, bz0 = cz - r - 1, bx1 = cx + r + 1,
				bz1 = cz + r + 1;
		sv_<std::pair<ss_, std::array<float, 4>>> decorate;
		world::BiomeIds bi;
		sv_<world::StructIds> structs;
		if(tool == "decorate")
			voxelworld::access(m_server, m_w->world_scene,
					[&](voxelworld::Instance *w){
				world::resolve_biome(m_w->materials, sel,
						[&](const ss_ &name) -> interface::VoxelTypeId {
					interface::VoxelName n;
					n.block_name = name;
					const interface::VoxelDefinition *d =
							w->get_voxel_reg()->get(n);
					return d ? d->id : 0;
				}, structs, bi);
			});
		heightmap::access(m_server, m_w->world_scene, [&](heightmap::Instance *map){
			// [KIT_HM_ORIGIN] world cells here, the map's samples from its
			// origin
			const int sx = map->samples_x(), sz = map->samples_z(),
					ox = hm_ox(map), oz = hm_oz(map);
			auto in = [&](int x, int z){
				return x >= ox && z >= oz && x < ox + sx && z < oz + sz;
			};
			auto HG = [&](int x, int z){ return map->get_height(x - ox, z - oz); };
			auto HS = [&](int x, int z, float h){
				map->set_height(x - ox, z - oz, h);
			};
			auto WG = [&](int x, int z){ return map->get_weights(x - ox, z - oz); };
			auto WS = [&](int x, int z, const heightmap::Weights &w){
				map->set_weights(x - ox, z - oz, w);
			};
			// [KIT_HEIGHTMAP_REGEN_LOSS] each sample written marked edited
			// after (reset's unmarked). [KIT_HM_EDIT_RUNNING_MARKS] A stroke
			// while Running is a live edit: End puts no heightmap back (Kit
			// keeps no copy of one), so the stroke and its marks both stay
			std::set<std::pair<int, int>> touched, wrote;
			auto keep = [&](int x, int z){
				if(c)
					c->samples.emplace(std::make_pair(x, z), std::make_pair(
							HG(x, z), WG(x, z)));
				if(tool != "reset")
					touched.insert(std::make_pair(x, z));
				wrote.insert(std::make_pair(x, z));
			};
			auto one_hot = [](int layer){
				heightmap::Weights w{};
				if(layer >= 0 && layer < heightmap::MAX_MATERIALS)
					w[layer] = 255;
				return w;
			};
			// The biome a sample is by its strongest layer (a biome whose
			// top is it), else the World's
			auto biome_of = [&](int x, int z) -> const world::Biome& {
				const heightmap::Weights w = WG(x, z);
				int best = 0;
				for(int k = 1; k < heightmap::MAX_MATERIALS; k++)
					if(w[k] > w[best])
						best = k;
				for(auto &b : m_w->materials.biomes)
					if(layer_of(b.second, "top") == best)
						return b.second;
				return m_w->materials.biomes[m_w->wp.biome];
			};
			// A sample's layer as its ground is: stone where steep, the
			// riverbed under the sea, else its biome's top
			auto relayer = [&](int x, int z, const world::Biome &b){
				const float h = HG(x, z);
				float steep = 0;
				for(int k = 0; k < 4; k++){
					const int nx = x + (k == 0) - (k == 1),
							nz = z + (k == 2) - (k == 3);
					if(in(nx, nz))
						steep = std::max(steep, std::fabs(HG(nx, nz) -
								h));
				}
				const int layer = steep > HM_ROCK_SLOPE ? layer_of(b, "stone") :
						h < m_w->wp.sand_to() ? layer_of(b, "riverbed") :
						layer_of(b, "top");
				const heightmap::Weights w = one_hot(layer);
				if(w != WG(x, z))
					WS(x, z, w);
			};
			std::map<std::pair<int, int>, float> next;
			// [KIT_AGENT_NEXT_2] an area: its rectangle, no falloff (d 0)
			const int ax0 = std::min(cx, (int)std::floor(fx1 + 0.5)),
					ax1 = std::max(cx, (int)std::floor(fx1 + 0.5)),
					az0 = std::min(cz, (int)std::floor(fz1 + 0.5)),
					az1 = std::max(cz, (int)std::floor(fz1 + 0.5));
			if(area)
				bx0 = ax0 - 1, bz0 = az0 - 1, bx1 = ax1 + 1, bz1 = az1 + 1;
			auto circle = [&](std::function<void(int, int, double)> f){
				for(int z = area ? az0 : cz - r; z <= (area ? az1 : cz + r); z++)
				for(int x = area ? ax0 : cx - r; x <= (area ? ax1 : cx + r); x++){
					const double d = area ? 0 : std::sqrt((double)((x - cx) *
							(x - cx) + (z - cz) * (z - cz)));
					if(d <= r + 0.01 && in(x, z))
						f(x, z, d);
				}
			};
			// (an area's amount, and its flatten to the level at once)
			const float step = area ? (tool == "flatten" ? 1e9f : (float)amount) :
					(float)(HM_STEP * s);
			if(tool == "raise" || tool == "lower"){
				circle([&](int x, int z, double d){
					const double f = 1 - (d / (r + 1)) * (d / (r + 1));
					next[std::make_pair(x, z)] = HG(x, z) +
							(tool == "raise" ? 1 : -1) * step * (float)f;
				});
			} else if(tool == "smooth"){
				const float k = (float)std::min(1.0, 0.25 * s);
				circle([&](int x, int z, double){
					float sum = 0;
					int n = 0;
					for(int dz = -1; dz <= 1; dz++)
					for(int dx = -1; dx <= 1; dx++)
						if(in(x + dx, z + dz))
							sum += HG(x + dx, z + dz), n++;
					const float h = HG(x, z);
					next[std::make_pair(x, z)] = h + (sum / n - h) * k;
				});
			} else if(tool == "flatten"){
				circle([&](int x, int z, double){
					const float h = HG(x, z);
					next[std::make_pair(x, z)] = h + std::max(-step,
							std::min(step, (float)level - h));
				});
			} else if(tool == "fill"){
				const int x0 = std::max(ox, std::min(cx, (int)std::floor(fx1 + 0.5))),
						x1 = std::min(ox + sx - 1, std::max(cx, (int)std::floor(fx1 + 0.5))),
						z0 = std::max(oz, std::min(cz, (int)std::floor(fz1 + 0.5))),
						z1 = std::min(oz + sz - 1, std::max(cz, (int)std::floor(fz1 + 0.5)));
				for(int z = z0; z <= z1; z++)
					for(int x = x0; x <= x1; x++)
						if(HG(x, z) < level)
							next[std::make_pair(x, z)] = (float)level;
				bx0 = x0 - 1, bz0 = z0 - 1, bx1 = x1 + 1, bz1 = z1 + 1;
				what = "fill "+biome+" ("+itos(x0)+","+itos(z0)+") to ("+
						itos(x1)+","+itos(z1)+") up to "+ftos(level);
			} else if(tool == "paint"){
				circle([&](int x, int z, double){
					keep(x, z);
					relayer(x, z, sel);
					samples++;
				});
			} else if(tool == "reset"){
				// [KIT_HEIGHTMAP_REGEN_LOSS] back to the generator's: unmarked,
				// the generator's height (blended toward the edited ones
				// near), the World's biome's layer by the ground's slope
				// simplified: the layer is the brushes' rule (stone where
				// steep, the riverbed under the sea, else the top), not the
				// generator's blend of them
				world::Heights gh;
				gh.p = m_w->wp;
				valleys_query(gh);
				std::set<std::pair<int, int>> cells, round;
				circle([&](int x, int z, double){
					cells.insert(std::make_pair(x, z));
				});
				for(auto &q : cells){
					keep(q.first, q.second);
					hm_mark(q.first, q.second, false, 0, heightmap::Weights{}, c);
					for(int dz = -HM_BLEND; dz <= HM_BLEND; dz++)
					for(int dx = -HM_BLEND; dx <= HM_BLEND; dx++)
						if(in(q.first + dx, q.second + dz) &&
								!m_w->hm_edits.count(std::make_pair(q.first + dx,
								q.second + dz)))
							round.insert(std::make_pair(q.first + dx,
									q.second + dz));
				}
				std::map<std::pair<int, int>, float> deltas;
				for(auto &q : round){
					keep(q.first, q.second);
					HS(q.first, q.second, hm_blended(gh, q.first,
							q.second, deltas));
				}
				for(auto &q : cells)
					relayer(q.first, q.second, m_w->materials.biomes[m_w->wp.biome]);
				samples = round.size();
				bx0 = cx - r - HM_BLEND - 1, bz0 = cz - r - HM_BLEND - 1;
				bx1 = cx + r + HM_BLEND + 1, bz1 = cz + r + HM_BLEND + 1;
			} else if(tool == "decorate"){
				circle([&](int x, int z, double){
					samples++;
					float yaw = 0;
					const ss_ st = decor_pick(map, bi, structs, m_w->wp.seed ^
							world::BRUSH_SALT, x, z, 2 * s, yaw);
					if(st.empty())
						return;
					for(auto &d : m_w->decor)
						if(std::fabs(d.second.x - x) < 1.5f &&
								std::fabs(d.second.z - z) < 1.5f)
							return;
					decorate.push_back(std::make_pair(st, std::array<float, 4>{{
							(float)x, decor_y(map, (float)x, (float)z), (float)z,
							yaw}}));
				});
			}
			// The heights, then the layers round them
			for(auto &q : next){
				keep(q.first.first, q.first.second);
				HS(q.first.first, q.first.second, q.second);
				samples++;
			}
			std::set<std::pair<int, int>> around;
			for(auto &q : next)
				for(int dz = -1; dz <= 1; dz++)
				for(int dx = -1; dx <= 1; dx++)
					if(in(q.first.first + dx, q.first.second + dz))
						around.insert(std::make_pair(q.first.first + dx,
								q.first.second + dz));
			for(auto &q : around){
				keep(q.first, q.second);
				relayer(q.first, q.second, tool == "fill" ? sel :
						biome_of(q.first, q.second));
			}
			for(auto &q : touched)
				hm_mark(q.first, q.second, true, HG(q.first,
						q.second), WG(q.first, q.second), c);
			// [KIT_SYMMETRY] each authored sample written into its images,
			// each one past a seam its source's again
			symmetry::Config cf;
			if(sym_scene(m_w->world_scene, cf)){
				auto put = [&](int tx, int tz, int fx, int fz){
					if(!in(tx, tz) || !in(fx, fz) || (HG(tx, tz) == HG(fx, fz) &&
							WG(tx, tz) == WG(fx, fz)))
						return;
					keep(tx, tz);
					HS(tx, tz, HG(fx, fz));
					WS(tx, tz, WG(fx, fz));
					hm_mark(tx, tz, true, HG(fx, fz), WG(fx, fz), c);
					images++;
					bx0 = std::min(bx0, tx - 1), bz0 = std::min(bz0, tz - 1);
					bx1 = std::max(bx1, tx + 1), bz1 = std::max(bz1, tz + 1);
				};
				const std::set<std::pair<int, int>> dab = wrote;
				for(auto &q : dab){
					int sx, sz;
					size_t i;
					if(!cf.editable(q.first, q.second)){
						if(cf.source(q.first, q.second, sx, sz, i) && i)
							put(q.first, q.second, sx, sz);
						continue;
					}
					for(i = 1; i < cf.maps.size(); i++){
						int x = q.first, z = q.second;
						cf.maps[i].apply(x, z);
						put(x, z, q.first, q.second);
					}
				}
			}
			if(what.empty() && area)
				what = tool+" ("+itos(ax0)+","+itos(az0)+") to ("+itos(ax1)+","+
						itos(az1)+")"+(tool == "flatten" ? " to "+dtos(level) :
						tool == "smooth" ? " strength "+itos((int)s) : " by "+
						dtos(amount));
			if(what.empty())
				what = tool+" at ("+itos(cx)+","+itos(cz)+") size "+itos(r)+
						" strength "+itos((int)s);
			if(in(cx, cz)){
				const heightmap::Weights w = WG(cx, cz);
				int best = 0;
				for(int k = 1; k < heightmap::MAX_MATERIALS; k++)
					if(w[k] > w[best])
						best = k;
				what += " on the heightmap: "+itos(samples)+" samples; ("+
						itos(cx)+","+itos(cz)+") at "+ftos(HG(cx,
						cz))+" layer "+itos(best);
			}
			what += ", map hash "+itos(map->content_hash());
			if(images)
				what += ", "+itos(images)+" images";
		});
		// [KIT_SYMMETRY] the decorations in the authored slice alone, and
		// their images
		symmetry::Config cf;
		const bool sym = sym_scene(m_w->world_scene, cf);
		for(auto &d : decorate){
			if(sym && !cf.in(d.second[0], d.second[2]))
				continue;
			const uint64_t id = add_decor(d.first, d.second[0], d.second[1],
					d.second[2], d.second[3]);
			m_w->decor[id].hand = true;
			if(c)
				c->decor.push_back(id);
			added++;
		}
		if(sym && added)
			added += sym_copy(m_w->world_scene, cf, true, c, p.name, true).decor;
		if(tool == "decorate")
			what += ", "+itos(added)+" decorations ("+itos(m_w->decor.size())+
					" in all, hash "+itos(decor_hash())+")";
		// [KIT_DEDECORATE] the decorations standing under the brush taken
		// away (the generator's and a builder's alike), put back by the undo
		if(tool == "dedecorate"){
			sv_<uint64_t> gone;
			for(auto &d : m_w->decor){
				const double dx = d.second.x - cx, dz = d.second.z - cz;
				if(dx * dx + dz * dz <= (r + 0.5) * (r + 0.5))
					gone.push_back(d.first);
			}
			for(uint64_t id : gone){
				if(c)
					c->decor_gone.push_back(m_w->decor[id]);
				remove_decor(id);
			}
			size_t removed = gone.size();
			if(sym && removed)
				removed += sym_copy(m_w->world_scene, cf, true, c, p.name,
						true).decor;
			what += ", "+itos(removed)+" decorations taken away ("+
					itos(m_w->decor.size())+" in all, hash "+itos(decor_hash())+")";
		}
		if(tool != "paint" && tool != "decorate" && tool != "dedecorate" &&
				tool != "column")
			reseat_decor(bx0, bz0, bx1, bz1);
		return what;
	}

	// ---- [KIT_AIRSHIPS_2] kit/terrain_region (types/terrain_region.lua): the
	// regions' voxels written into the World as they are placed and changed
	// while editing. Each World's row "regions" is what was written (each
	// region's corner and parameters): a change writes the difference, the
	// cells of a region gone or moved that still hold what it wrote back to
	// the World's generated ground, the new cells as the regions make them
	// (later ids over earlier), as edits (marked kept) into `back` (the
	// edit's undo), and kit/symmetry's images of them. A symmetry copy of a
	// region writes nothing (its source's cells are copied)


	// The regions' cells of a World's config (its "regions" row's array)
	bool Module::region_cells(voxelworld::Instance *w, const json::Value &cfg,
			std::unordered_map<int64_t, interface::VoxelTypeId> &out,
			ss_ &why)
	{
		interface::VoxelRegistry *reg = w->get_voxel_reg();
		auto id = [&](const ss_ &name) -> interface::VoxelTypeId {
			interface::VoxelName n;
			n.block_name = name;
			const interface::VoxelDefinition *d = reg->get(n);
			return d ? d->id : 0;
		};
		for(unsigned i = 0; i < cfg.size(); i++){
			const json::Value &r = cfg.at(i), &pa = r.get("params"),
					&o = r.get("o"), &n = r.get("n");
			world::Region rg;
			for(unsigned k = 0; k < 3; k++){
				rg.o[k] = o.at(k).is_number() ? (int)o.at(k).as_number() : 0;
				rg.n[k] = n.at(k).is_number() ? std::max(1, std::min(
						MAX_WORLD_REGION, (int)n.at(k).as_number())) : 1;
			}
			rg.sphere = jstr(pa, "shape") == "sphere";
			rg.decorate = !pa.get("decorations").is_boolean() ||
					pa.get("decorations").is_true();
			const ss_ biome = jstr(pa, "biome", m_w->wp.biome);
			auto bi = m_w->materials.biomes.find(biome);
			if(bi == m_w->materials.biomes.end()){
				why = "entity "+itos(json::jint(r, "id", 0))+": no biome \""+
						biome+"\" in the material set";
				continue;
			}
			world::resolve_biome(m_w->materials, bi->second, id, rg.ids.structs,
					rg.ids);
			rg.ids.air = id("air");
			const int64_t soil = json::jint(pa, "soil_depth", -1);
			if(soil >= 0)
				rg.ids.filler_depth = (int)std::min<int64_t>(soil, 16);
			if(!rg.ids.top || !rg.ids.filler || !rg.ids.stone){
				why = "biome "+biome+" has no top, filler or stone";
				continue;
			}
			world::Heights h;
			h.p.generator = jstr(pa, "generator", "noise");
			h.p.seed = (uint32_t)json::jint(pa, "seed", 0);
			rg.seed = h.p.seed;
			const int64_t lv = json::jint(pa, "level", -1);
			h.p.level = rg.o[1] + (lv < 0 ? rg.n[1] / 2 - 1 : (int)lv);
			h.p.height = (int)json::jint(pa, "height", 2);
			h.p.spread = std::max(1, (int)json::jint(pa, "spread", 12));
			valleys_query(h);
			if(h.p.generator == "valleys" && !h.valleys){
				why = "the valleys generator needs builtin/luanti_mapgen";
				continue;
			}
			rg.h = &h;
			rg.cells(out);
		}
		return why.empty();
	}

	// The World's regions as the entities have them now
	json::Value Module::regions_now()
	{
		json::Value out = json::array();
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos || copy_by(e) || scene_of(e) != m_w->world_scene)
				continue;
			for(const Instance &in : e.comps){
				const ss_ &pn = m_types[in.type].world_region;
				if(pn.empty())
					continue;
				int n[3];
				extent(in.params.get(pn), n, MAX_WORLD_REGION);
				const pv::Vector3DInt32 o = voxel_p(e);
				json::Value r = json::object(), oa = json::array(),
						na = json::array();
				oa.append((int64_t)o.getX());
				oa.append((int64_t)o.getY());
				oa.append((int64_t)o.getZ());
				for(int k = 0; k < 3; k++)
					na.append((int64_t)n[k]);
				r.set("id", (int64_t)e.id);
				r.set("o", oa);
				r.set("n", na);
				r.set("params", in.params.deepcopy());
				out.append(r);
			}
		}
		return out;
	}

	// Every World's regions written as they are now (Stopped or not, never
	// in a session: a round's World is its start's); back: the edit's undo
	void Module::regions_sync(Change *back, const ss_ &by)
	{
		if(!m_hosted || m_active)
			return;
		for(auto &wd : m_worlds){
			if(!wd.second.world_scene || !scene_id(wd.first))
				continue;
			WorldScope ws(m_w, &wd.second);
			region_sync_one(back, by);
		}
	}

	void Module::region_sync_one(Change *back, const ss_ &by)
	{
		const json::Value now = regions_now();
		ss_ row;
		json::Value was = json::array();
		if(m_store->get(world_row("regions"), row)){
			const json::Value r = json::load_string(row.c_str());
			if(r.is_array())
				was = r.deepcopy();
		}
		if(now.stringify() == was.stringify())
			return;
		const main_context::SceneReference ref = m_w->world_scene;
		size_t wrote = 0, cleared = 0, images = 0, kept = 0;
		ss_ why;
		// Made out here: its valleys query reaches luanti_mapgen, which
		// depends on voxelworld and so cannot be accessed from inside it
		up_<world::Generator> g = diff_generator();
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			std::unordered_map<int64_t, interface::VoxelTypeId> a, b;
			ss_ wwhy;
			region_cells(w, was, a, wwhy);
			region_cells(w, now, b, why);
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			// The generated ground, a section at a time
			std::map<std::tuple<int, int, int>, up_<interface::VoxelVolume>> gen;
			interface::VoxelName an;
			an.block_name = "air";
			const interface::VoxelDefinition *ad = w->get_voxel_reg()->get(an);
			const uint32_t air = ad ? ad->id : 0;
			// (a heightmap's voxels are all air: its generator's sea is not)
			auto base = [&](const pv::Vector3DInt32 &q) -> uint32_t {
				if(m_w->wp.heightmap())
					return air;
				const pv::Vector3DInt16 sp = section_of(w, q);
				auto &v = gen[std::make_tuple(sp.getX(), sp.getY(), sp.getZ())];
				if(!v){
					const pv::Region r = w->get_section_region_voxels(sp);
					v.reset(new interface::VoxelVolume(r));
					g->generate(ref, sp, *v);
				}
				return v->getVoxelAt(q.getX(), q.getY(), q.getZ()).data;
			};
			sv_<pv::Vector3DInt32> done;
			// [KIT_RTS] (4z37zzo) The sections not generated yet that the
			// regions reach: generated here (base()'s volume, as
			// put_sections does), as the generator's own arriving later
			// would write over the cells (inside its section its volume
			// wins). The cells go into the volume, written in after the
			// loops
			std::set<std::tuple<int, int, int>> fresh;
			auto put = [&](const pv::Vector3DInt32 &q, uint32_t v) -> bool {
				uint32_t old = 0;
				const pv::Vector3DInt16 sp = section_of(w, q);
				const auto sk = std::make_tuple(sp.getX(), sp.getY(), sp.getZ());
				const bool have = loaded(w, q);
				// (air where the generator makes air: nothing to write;
				// [KIT_RTS] (4z37zzo) an underground World's is ground)
				if(!have && (v == air || v == 0) && (base(q) == air ||
						base(q) == 0))
					return false;
				if(have && !fresh.count(sk) && voxel_id(w, q, old) && old == v)
					return false;
				if(sp.getY() < WORLD_SECTION_Y0 || sp.getY() > WORLD_SECTION_Y1)
					return false;
				if(!fresh.count(sk) && !m_w->wp.heightmap() &&
						!w->is_section_generated(sp)){
					base(q);
					w->load_section_no_generate(sp);
					if(w->is_section_loaded(sp)){
						w->set_section_generated(sp);
						fresh.insert(sk);
					}
				}
				if(fresh.count(sk)){
					interface::VoxelVolume &vol = *gen[sk];
					old = vol.getVoxelAt(q.getX(), q.getY(), q.getZ()).data;
					if(old == v)
						return false;
					if(back)
						back->cells.emplace(std::make_tuple(q.getX(), q.getY(),
								q.getZ()), old);
					vol.setVoxelAt(q.getX(), q.getY(), q.getZ(),
							interface::VoxelInstance(v));
					done.push_back(q);
					return true;
				}
				if(!hm_section(w, q) && !loaded(w, q))
					w->load_or_generate_section(sp);
				if(!voxel_id(w, q, old) || old == v)
					return false;
				if(back)
					back->cells.emplace(std::make_tuple(q.getX(), q.getY(),
							q.getZ()), old);
				set_id(w, q, v);
				mark(w, ref, q, 'k', by);
				done.push_back(q);
				return true;
			};
			int x, y, z;
			for(auto &c : a){
				if(b.count(c.first))
					continue;
				world::Region::unkey(c.first, x, y, z);
				const pv::Vector3DInt32 q(x, y, z);
				uint32_t cur = 0;
				if(!voxel_id(w, q, cur))
					continue;
				if(type_of(w, cur) != c.second && !(cur == 0 && c.second == air)){
					kept++;
					continue;
				}
				cleared += put(q, base(q));
			}
			for(auto &c : b){
				auto ai = a.find(c.first);
				if(ai != a.end() && ai->second == c.second)
					continue;
				world::Region::unkey(c.first, x, y, z);
				wrote += put(pv::Vector3DInt32(x, y, z), c.second);
			}
			// The fresh sections in: merged first, so that Kit's watch (a
			// Running round's) copies the section as the start has it at
			// the overwrite and not the empty one load_section_no_generate()
			// made (Stop put that back: the ground dug by the game came
			// back as air); the overwrite makes it edited (saved, kept)
			for(const auto &k : fresh){
				const pv::Vector3DInt16 sp(std::get<0>(k), std::get<1>(k),
						std::get<2>(k));
				const pv::Region r = w->get_section_region_voxels(sp);
				w->merge_volume(*gen[k], true, &r);
				w->set_volume(*gen[k], true);
				if(m_w->sky)
					w->relight_region_later(r);
			}
			for(const pv::Vector3DInt32 &q : done){
				const pv::Vector3DInt16 sp = section_of(w, q);
				if(fresh.count(std::make_tuple(sp.getX(), sp.getY(), sp.getZ())))
					mark(w, ref, q, 'k', by);
			}
			symmetry::Config cf;
			if(!done.empty() && sym_scene(ref, cf))
				images = sym_write(w, ref, cf, done, back ? &back->cells :
						nullptr, by);
		});
		if(!why.empty())
			warn("kit/terrain_region: "+why);
		m_store->set(world_row("regions"), now.stringify());
		if(back && (wrote || cleared)){
			back->stroke = -3;
			back->scene = ref;
		}
		log_i(MODULE, "World%s: kit/terrain_region: %u regions, %zu cells "
				"written, %zu cleared (%zu changed since kept)%s", cs(by.empty() ?
				ss_() : " by "+by), (unsigned)now.size(), wrote, cleared, kept,
				images ? cs(", "+itos(images)+" symmetry images") : "");
	}

	// An editor's undo of a terrain stroke: its cells, samples and
	// decorations as they were
	void Module::undo_terrain(const Change &c, const Peer &p)
	{
		WorldScope ws(m_w, world_at(c.scene));
		size_t cells = 0;
		if(!c.cells.empty())
			voxelworld::access(m_server, c.scene ? c.scene : m_w->world_scene,
					[&](voxelworld::Instance *w){
				for(auto &q : c.cells){
					const pv::Vector3DInt32 v(std::get<0>(q.first),
							std::get<1>(q.first), std::get<2>(q.first));
					// [KIT_AGENT_NEXT_2] one unloaded since (an agent's edit
					// where no player is): read back from the save
					if(!hm_section(w, v)){
						const pv::Vector3DInt16 sp = section_of(w, v);
						if(hm_world_of(w) || sp.getY() < WORLD_SECTION_Y0 ||
								sp.getY() > WORLD_SECTION_Y1)
							continue;
						w->load_or_generate_section(sp);
						if(!loaded(w, v) || !w->is_section_generated(sp))
							continue;
					}
					set_id(w, v, q.second);
					mark(w, c.scene ? c.scene : m_w->world_scene, v, 'k', p.name);
					cells++;
				}
			});
		int x0 = INT_MAX, z0 = INT_MAX, x1 = INT_MIN, z1 = INT_MIN;
		if(!c.samples.empty())
			heightmap::access(m_server, m_w->world_scene,
					[&](heightmap::Instance *map){
				// [KIT_HM_ORIGIN] kept by world cell; one the map no longer
				// holds (a resize since) is left
				const int ox = hm_ox(map), oz = hm_oz(map);
				for(auto &q : c.samples){
					const int sx = q.first.first - ox, sz = q.first.second - oz;
					if(sx < 0 || sz < 0 || sx >= map->samples_x() ||
							sz >= map->samples_z())
						continue;
					map->set_height(sx, sz, q.second.first);
					map->set_weights(sx, sz, q.second.second);
					x0 = std::min(x0, q.first.first);
					x1 = std::max(x1, q.first.first);
					z0 = std::min(z0, q.first.second);
					z1 = std::max(z1, q.first.second);
				}
			});
		// [KIT_HEIGHTMAP_REGEN_LOSS] the samples' edit marks as they were
		for(auto &q : c.hm_marks){
			if(q.second.first)
				m_w->hm_edits[q.first] = q.second.second;
			else
				m_w->hm_edits.erase(q.first);
			m_w->hm_edits_dirty.insert(std::make_pair(floor_div(q.first.first,
					HM_EDIT_CHUNK), floor_div(q.first.second, HM_EDIT_CHUNK)));
		}
		hm_edits_save();
		for(uint64_t id : c.decor)
			remove_decor(id);
		for(const Decor &d : c.decor_gone)
			m_w->decor[add_decor(d.structure, d.x, d.y, d.z, d.yaw)].hand = d.hand;
		if(!c.samples.empty())
			reseat_decor(x0, z0, x1, z1);
		save_decor();
		ss_ hash;
		if(m_w->wp.heightmap())
			heightmap::access(m_server, m_w->world_scene,
					[&](heightmap::Instance *map){
				hash = ", map hash "+itos(map->content_hash());
			});
		log_i(MODULE, "An undo by %s: %s, %zu cells, %zu samples "
				"and %zu decorations put back%s", cs(p.name), c.scene ?
				"a voxel edit" : !c.regen.empty() ? "a regeneration" :
				"a terrain stroke", cells,
				c.samples.size(), c.decor.size() + c.decor_gone.size(),
				cs(hash));
	}

	// [KIT_EDIT_VOXELS] A builder's place or dig in edit mode (api.h's
	// "set_voxel" op): the cell in their scene, through voxelworld's
	// routed write (an owned one goes to its owner), one undo.
	// simplified: a write routed to an owner is not undone (its owner
	// decided what it did)
	// [KIT_VOXEL_FORMAT] {"op": "voxel_info", "pos": [x, y, z]}: what a
	// cell of the builder's scene holds, logged -- its voxel, param (a
	// shape's facing), tint and sky light (a check's read-back)
	void Module::voxel_info(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const json::Value &pos = j.get("pos");
		if(!pos.is_array() || pos.size() != 3)
			return refuse("pos: [x, y, z]");
		int c[3];
		for(unsigned k = 0; k < 3; k++){
			const json::Value &v = pos.at(k);
			if(!v.is_number() || !std::isfinite(v.as_number()) ||
					std::fabs(v.as_number()) > MAX_COORD)
				return refuse("pos: numbers of at most "+ftos(MAX_COORD));
			c[k] = (int)std::floor(v.as_number());
		}
		auto si = m_host.scenes.find(p.scene);
		if(si == m_host.scenes.end())
			return refuse("not in a scene of the app's");
		ss_ what;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			const pv::Vector3DInt32 q(c[0], c[1], c[2]);
			if(!loaded(w, q))
				return;
			const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
			const uint32_t word = w->get_voxel(q, true).data;
			const interface::VoxelDefinition *d =
					w->get_voxel_reg()->get(f.id.get(word));
			// [KIT_SCENES_EMPTY_CELL] id 0 has no name: a section loaded
			// and not generated yet holds it
			what = (!d ? ss_("?") : d->name.block_name.empty() ?
					ss_("undefined") : d->name.block_name)+
					", param "+itos(f.param.bound() ? f.param.get(word) : 0)+
					", tint "+itos(f.tint.bound() ? f.tint.get(word) : 0)+
					", sky light "+itos(f.light_sky.bound() ?
					f.light_sky.get(word) : 0);
		});
		if(what.empty())
			return refuse("the cell's section is not loaded");
		// ([KIT_FREE_ROTATION] and the region deciding it)
		const Entity *re = nullptr;
		const Instance *rg = region_at(p.scene, c[0], c[1], c[2], &re);
		log_i(MODULE, "Voxel at (%i,%i,%i): %s%s", c[0], c[1], c[2], cs(what),
				rg ? cs(", region "+itos(re->id)) : "");
	}

	// [KIT_MOVING_OBJECTS] {"op": "body_ray", "pos": [x, y, z]}: what Bullet's bodies
	// in the builder's scene say straight down from there, and the motion's time,
	// logged (a check's read-back that the collision goes with a moving object)
	void Module::body_ray(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const json::Value &pos = j.get("pos");
		if(!pos_ok(pos))
			return refuse("pos: [x, y, z]");
		auto si = m_host.scenes.find(p.scene);
		if(si == m_host.scenes.end())
			return refuse("not in a scene of the app's");
		const double x = pos.at(0u).as_number(), y = pos.at(1u).as_number(),
				z = pos.at(2u).as_number();
		bool hit = false;
		float at = 0;
		voxel_objects::access(m_server, [&](voxel_objects::Interface *iv){
			voxel_objects::Instance *vo = iv->get_instance(si->second);
			hit = vo && vo->ray_down(magic::Vector3(x, y, z), 256, &at);
		});
		log_i(MODULE, "Bullet down from (%.3f,%.3f,%.3f) at %.3f: %s", x, y, z,
				motion_t(), hit ? cs(ftos(at)) : "nothing");
	}

	void Module::edit_voxel(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const json::Value &pos = j.get("pos");
		if(!pos.is_array() || pos.size() != 3)
			return refuse("pos: [x, y, z]");
		int c[3];
		for(unsigned k = 0; k < 3; k++){
			const json::Value &v = pos.at(k);
			if(!v.is_number() || !std::isfinite(v.as_number()) ||
					std::fabs(v.as_number()) > MAX_COORD ||
					v.as_number() != std::floor(v.as_number()))
				return refuse("pos: whole numbers of at most "+
						ftos(MAX_COORD));
			c[k] = (int)v.as_number();
		}
		const ss_ voxel = jstr(j, "voxel");
		// [KIT_VOXEL_FORMAT] a shape's facing (0..7) and a tint (0..15)
		const json::Value &pj = j.get("param"), &tj = j.get("tint");
		if(!pj.is_undefined() && !(pj.is_number() &&
				pj.as_number() >= 0 && pj.as_number() <= 255 &&
				pj.as_number() == std::floor(pj.as_number())))
			return refuse("param: a whole number 0..255");
		if(!tj.is_undefined() && !(tj.is_number() &&
				tj.as_number() >= 0 && tj.as_number() <= 15 &&
				tj.as_number() == std::floor(tj.as_number())))
			return refuse("tint: a whole number 0..15");
		const uint32_t param = pj.is_undefined() ? 0 : (uint32_t)pj.as_number();
		const uint32_t tint = tj.is_undefined() ? 0 : (uint32_t)tj.as_number();
		auto si = m_host.scenes.find(p.scene);
		if(si == m_host.scenes.end())
			return refuse("not in a scene of the app's");
		const pv::Vector3DInt32 q(c[0], c[1], c[2]);
		uint32_t old = 0;
		int r = -1;
		ss_ why;
		// [KIT_SYMMETRY] in the authored slice, written into the others too
		symmetry::Config cf;
		const Entity *sym = sym_scene(si->second, cf);
		if(sym && !cf.editable(c[0], c[2]))
			return refuse("("+itos(c[0])+","+itos(c[2])+") is outside kit/symmetry "+
					itos(sym->id)+"'s authored slice "+cf.slice);
		std::map<std::tuple<int, int, int>, uint32_t> images;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			interface::VoxelName n;
			n.block_name = voxel;
			const interface::VoxelDefinition *d = w->get_voxel_reg()->get(n);
			if(!d){
				why = "voxel: a registered voxel's name (air: a dig)";
				return;
			}
			if(!hm_section(w, q) || !voxel_id(w, q, old)){
				why = "the cell's section is not loaded";
				return;
			}
			const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
			if((param && !f.param.bound()) || (tint && !f.tint.bound())){
				why = "the scene's voxels take no param or tint";
				return;
			}
			const uint32_t word = kit::voxel_word(f, d->id, param, tint);
			r = w->routed_set_voxel(q, interface::VoxelInstance(word),
					"player:"+p.name);
			if(r == voxelworld::Instance::WRITTEN)
				mark(w, si->second, q, 'k', p.name);
			if(r == voxelworld::Instance::WRITTEN && sym)
				sym_write(w, si->second, cf, {q}, &images, p.name);
		});
		if(!why.empty())
			return refuse(why);
		if(r < 0)
			return refuse("the scene has no voxels");
		if(r == voxelworld::Instance::REFUSED)
			return refuse("an owned voxel whose owner takes no writes");
		const ss_ what = (voxel == "air" ? ss_("dug") : "placed "+voxel+
				(param || tint ? " (param "+itos(param)+", tint "+itos(tint)+
				")" : ss_("")))+" at ("+itos(c[0])+","+itos(c[1])+","+
				itos(c[2])+")";
		if(r == voxelworld::Instance::ROUTED){
			log_i(MODULE, "A voxel edit by %s: %s, routed to its owner",
					cs(p.name), cs(what));
			return;
		}
		std::deque<Change> &u = m_undo[p.name];
		Change nc;
		nc.stroke = -2;
		nc.scene = si->second;
		nc.cells[std::make_tuple(c[0], c[1], c[2])] = old;
		nc.cells.insert(images.begin(), images.end());
		u.push_back(nc);
		while(u.size() > UNDO_MAX)
			u.pop_front();
		log_i(MODULE, "A voxel edit by %s: %s%s (%zu to undo)", cs(p.name),
				cs(what), sym ? cs(", "+itos(images.size())+" images") : "",
				u.size());
		history(p.name, voxel == "air" ? ss_("dug voxels") : "placed "+voxel);
		send_state(peer);
	}

	void Module::region_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const int64_t t0 = interface::os::time_us();
		const ss_ action = jstr(j, "action");
		if(!std::set<ss_>{"fill", "hollow", "clear", "replace", "copy",
				"paste", "move"}.count(action))
			return refuse("action: fill, hollow, clear, replace, copy, paste "
					"or move");
		auto three = [&](const char *k, int out[3], bool size){
			const json::Value &v = j.get(k);
			for(unsigned i = 0; i < 3; i++){
				const double x = v.is_array() && v.size() == 3 &&
						v.at(i).is_number() ? v.at(i).as_number() : NAN;
				if(!(x == std::floor(x) && (size ? x >= 1 && x <= MAX_REGION_SIDE :
						std::fabs(x) <= MAX_COORD)))
					return false;
				out[i] = (int)x;
			}
			return true;
		};
		int o[3], n[3] = {1, 1, 1}, to[3] = {0, 0, 0};
		if(!three("at", o, false))
			return refuse("at: three whole numbers within "+itos((int)MAX_COORD));
		if(action != "paste" && !three("size", n, true))
			return refuse("size: three whole numbers 1..."+itos(MAX_REGION_SIDE));
		if(action == "move" && !three("to", to, false))
			return refuse("to: three whole numbers within "+itos((int)MAX_COORD));
		const json::Value &tj = j.get("turn");
		if(!tj.is_undefined() && !(tj.is_number() &&
				std::fabs(tj.as_number()) <= 3600 &&
				std::fmod(tj.as_number(), 90.0) == 0))
			return refuse("turn: a multiple of 90 degrees");
		const int k = tj.is_number() ? (((int)tj.as_number() / 90) % 4 + 4) % 4 : 0;
		auto si = m_host.scenes.find(p.scene);
		if(si == m_host.scenes.end())
			return refuse("not in a scene of the app's");
		const main_context::SceneReference ref = si->second;
		// The voxels written (paste's and move's): the clipboard's, or the box's
		json::Value vox;
		if(action == "paste"){
			auto ci = m_clipboard.find(p.name);
			if(ci == m_clipboard.end() || !ci->second.get("voxels").is_object())
				return refuse("nothing copied (action copy)");
			vox = ci->second.get("voxels").deepcopy();
		}
		if(!j.get("air").is_undefined() && !j.get("air").is_boolean())
			return refuse("air: true or false");
		// The box written (wo, wn): the box, or a paste's or move's turned,
		// its low corner then at at or to (base: where the copy's goes)
		int wo[3] = {o[0], o[1], o[2]}, wn[3] = {n[0], n[1], n[2]},
				base[3] = {0, 0, 0};
		if(vox.is_object() || action == "move"){
			json::Value b = vox.is_object() ? vox : json::object();
			if(!vox.is_object()){
				json::Value z = json::array(), s = json::array();
				for(int i = 0; i < 3; i++){
					z.append((int64_t)0);
					s.append((int64_t)n[i]);
				}
				b.set("at", z);
				b.set("size", s);
			}
			const int zero[3] = {0, 0, 0};
			int off[3];
			placed_box(b, zero, k, off, wn);
			for(int i = 0; i < 3; i++){
				wo[i] = action == "move" ? to[i] : o[i];
				base[i] = wo[i] - off[i];
			}
			// (a builder's own copy in the clipboard may be bigger)
			if((int64_t)wn[0] * wn[1] * wn[2] > MAX_REGION_CELLS)
				return refuse("the clipboard's box is over "+
						itos(MAX_REGION_CELLS)+" cells ("+itos(MAX_REGION_SIDE)+
						" a side): copy a smaller one");
		}
		// [KIT_SYMMETRY] in the authored slice (each box's corners), written
		// into the others after
		symmetry::Config cf;
		const Entity *sym = sym_scene(ref, cf);
		auto slice_ok = [&](const int a[3], const int s[3]){
			for(int c = 0; c < 4; c++)
				if(!cf.editable(a[0] + (c & 1 ? s[0] - 1 : 0),
						a[2] + (c & 2 ? s[2] - 1 : 0)))
					return false;
			return true;
		};
		if(sym && action != "copy" && (!slice_ok(wo, wn) ||
				(action == "move" && !slice_ok(o, n))))
			return refuse("the box is outside kit/symmetry "+itos(sym->id)+
					"'s authored slice "+cf.slice);
		Change nc;
		nc.stroke = -2;
		nc.scene = ref;
		ss_ why, voxel = jstr(j, "voxel");
		size_t written = 0, missing = 0, unknown = 0, waiting = 0;
		bool any = false;
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			any = true;
			// The sections loaded and generated first, as get_voxels loads
			// them (a heightmap's past its map stay out: their cells are
			// skipped)
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			const World *pw = world_named(p.scene);
			const bool may_load = !(pw && pw->world_scene && pw->wp.none());
			int loads = 0;
			auto load = [&](const int a[3], const int s[3]){
				for(int sy = div_floor(a[1], ss.getY()); sy <=
						div_floor(a[1] + s[1] - 1, ss.getY()); sy++)
				for(int sz = div_floor(a[2], ss.getZ()); sz <=
						div_floor(a[2] + s[2] - 1, ss.getZ()); sz++)
				for(int sx = div_floor(a[0], ss.getX()); sx <=
						div_floor(a[0] + s[0] - 1, ss.getX()); sx++){
					const pv::Vector3DInt16 sp(sx, sy, sz);
					if(sy < WORLD_SECTION_Y0 || sy > WORLD_SECTION_Y1)
						continue;
					const pv::Vector3DInt32 q(std::max(a[0], sx * ss.getX()),
							std::max(a[1], sy * ss.getY()),
							std::max(a[2], sz * ss.getZ()));
					if(!w->is_section_loaded(sp)){
						if(!may_load)
							continue;
						if(loads >= MAX_REGION_LOADS){
							waiting++;
							continue;
						}
						if(!hm_section(w, q) && !loaded(w, q) && !hm_world_of(w))
							w->load_or_generate_section(sp);
						if(!w->is_section_loaded(sp))
							continue;
						// (a generation on its way counted; one read back from
						// the save is there at once, the box's 16 at most)
						loads += !w->is_section_generated(sp);
					}
					if(!w->is_section_generated(sp))
						waiting++;
				}
			};
			load(o, n);
			if(action == "move" || action == "paste")
				load(wo, wn);
			if(waiting)
				return;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			auto word_of = [&](const ss_ &name, uint32_t &out){
				interface::VoxelName vn;
				vn.block_name = name;
				const interface::VoxelDefinition *d = reg->get(vn);
				const json::Value &pj = j.get("param"), &tn = j.get("tint");
				if(!d){
					why = "\""+name.substr(0, 130)+"\" is not one of the scene's voxels "
							"(list_voxel_types)";
					return false;
				}
				if((!pj.is_undefined() && !(pj.is_number() && pj.as_number() >= 0 &&
						pj.as_number() <= 255)) || (!tn.is_undefined() &&
						!(tn.is_number() && tn.as_number() >= 0 &&
						tn.as_number() <= 15))){
					why = "param: 0...255, tint: 0...15";
					return false;
				}
				out = (uint32_t)kit::voxel_word(f, d->id, pj.is_number() ?
						(uint32_t)pj.as_number() : 0, tn.is_number() ?
						(uint32_t)tn.as_number() : 0) & state_mask(f);
				return true;
			};
			auto put = [&](const pv::Vector3DInt32 &q, uint32_t word){
				uint32_t old = 0;
				if(!hm_section(w, q) || !voxel_id(w, q, old)){
					missing++;
					return;
				}
				if(old == word)
					return;
				nc.cells.emplace(std::make_tuple(q.getX(), q.getY(), q.getZ()), old);
				set_id(w, q, word);
				mark(w, ref, q, 'k', p.name);
				written++;
			};
			auto each = [&](std::function<void(const pv::Vector3DInt32&, bool)> fn){
				for(int y = 0; y < n[1]; y++)
				for(int z = 0; z < n[2]; z++)
				for(int x = 0; x < n[0]; x++)
					fn(pv::Vector3DInt32(o[0] + x, o[1] + y, o[2] + z), x == 0 ||
							y == 0 || z == 0 || x == n[0] - 1 || y == n[1] - 1 ||
							z == n[2] - 1);
			};
			uint32_t a = 0, b = 0;
			if(!word_of("air", a))
				return;
			if(action == "fill" || (action == "hollow" && !voxel.empty())){
				if(!word_of(voxel, b))
					return;
			} else if(action == "replace"){
				if(!word_of(voxel, b) || !word_of(jstr(j, "with"), a))
					return;
			}
			if(action == "fill")
				each([&](const pv::Vector3DInt32 &q, bool){ put(q, b); });
			else if(action == "clear")
				each([&](const pv::Vector3DInt32 &q, bool){ put(q, a); });
			else if(action == "hollow")
				each([&](const pv::Vector3DInt32 &q, bool shell){
					if(!shell)
						put(q, a);
					else if(!voxel.empty())
						put(q, b);
				});
			else if(action == "replace")
				each([&](const pv::Vector3DInt32 &q, bool){
					uint32_t old = 0;
					if(voxel_id(w, q, old) && type_of(w, old) == type_of(w, b))
						put(q, a);
				});
		});
		if(!any)
			return refuse("the scene has no voxels");
		if(waiting)
			return refuse(itos(waiting)+" sections of the box are being loaded "
					"(or generated; "+itos(MAX_REGION_LOADS)+" a call): call again "
					"in a moment; nothing changed");
		if(!why.empty())
			return refuse(why);
		if(action == "copy" || action == "move"){
			const json::Value v = read_voxels(ref, o, n, o, false, why);
			if(v.is_null())
				return refuse(why);
			if(action == "copy"){
				json::Value pf = json::object();
				pf.set("entities", json::array());
				pf.set("voxels", v);
				m_clipboard[p.name] = pf;
			}
			vox = v;
		}
		if(action == "move")
			clear_voxels(ref, o, n, nc, p.name, written, missing);
		if(vox.is_object() && action != "copy"){
			if(j.get("air").is_true())
				vox.set("air", true);
			write_voxels(vox, ref, base, k, nc, p.name, written, missing,
					unknown);
		}
		if(sym && !nc.cells.empty())
			voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
				sv_<pv::Vector3DInt32> wrote;
				for(auto &q : nc.cells)
					wrote.push_back(pv::Vector3DInt32(std::get<0>(q.first),
							std::get<1>(q.first), std::get<2>(q.first)));
				sym_write(w, ref, cf, wrote, &nc.cells, p.name);
			});
		auto list = [](const int v[3]){
			return "["+itos(v[0])+", "+itos(v[1])+", "+itos(v[2])+"]";
		};
		const int64_t cells = (int64_t)n[0] * n[1] * n[2];
		ss_ what = action == "copy" ? "copied the box "+list(n)+" at "+list(o)+
				" ("+itos(vox.get("kinds").size())+" kinds of cell): paste "
				"puts it" : action+(action == "fill" || action == "hollow" ?
				(voxel.empty() ? ss_() : " "+voxel) : action == "replace" ? " "+
				voxel+" with "+jstr(j, "with") : ss_())+" "+(action == "paste" ?
				"the copy "+list(wn)+" at "+list(wo) : "the box "+list(n)+" at "+
				list(o)+" ("+itos(cells)+" cells)")+(action == "move" ? " to "+
				list(wo) : ss_())+(k ? ", turned "+itos(k * 90) : ss_())+": "+
				itos(written)+" cells written"+(missing ? ", "+itos(missing)+
				" outside the World (past its map or height)" : ss_())+(unknown ?
				", "+itos(unknown)+" of voxels the scene does not have" : ss_());
		if(!nc.cells.empty()){
			std::deque<Change> &u = m_undo[p.name];
			u.push_back(nc);
			while(u.size() > UNDO_MAX)
				u.pop_front();
			what += ", one undo";
		}
		log_i(MODULE, "A voxel edit by %s: %s (%d ms)", cs(p.name), cs(what),
				(int)((interface::os::time_us() - t0) / 1000));
		m_edit_what = what;
		send_state(peer);
	}

	// [KIT_VOXEL_STATES] An editor's {"op": "pattern", "id", "comp",
	// "param" (a "voxels" parameter), "action": "capture" | "fill" |
	// "show", "voxel" (fill's)}: the box's voxels recorded in it, it made
	// one voxel throughout, or it written into the box. Each an edit,
	// undone as others
	void Module::pattern_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		Entity *e = nullptr;
		ss_ why;
		Instance *in = instance_arg(j, e, why);
		if(!in)
			return refuse(why);
		const ss_ param = jstr(j, "param"), action = jstr(j, "action");
		if(jstr(m_types[in->type].decl.get("params").get(param), "type") !=
				"voxels")
			return refuse(in->type+" has no voxel pattern \""+
					param.substr(0, 64)+"\"");
		pv::Vector3DInt32 o;
		int n[3];
		if(!voxel_box(*e, *in, o, n, &why))
			return refuse(why);
		const size_t total = (size_t)n[0] * n[1] * n[2];
		const ss_ who = itos(e->id)+"'s "+in->type+" "+param;
		if(action == "capture" || action == "fill"){
			sv_<ss_> cells;
			if(action == "capture"){
				cells = read_box(*e, o, n);
				for(const ss_ &c : cells)
					if(c.empty())
						return refuse("a cell of the box is not loaded");
			} else {
				const ss_ v = jstr(j, "voxel");
				bool known = false;
				voxelworld::access(m_server, scene_of(*e),
						[&](voxelworld::Instance *w){
					interface::VoxelName vn;
					vn.block_name = v;
					known = voxel_name_ok(v) && w->get_voxel_reg()->get(vn);
				});
				if(!known)
					return refuse("voxel: a registered voxel's name");
				cells.assign(total, v);
			}
			const ss_ text = encode_pattern(n, cells);
			Pattern check;
			if(!parse_pattern(text, check, why))
				return refuse("the box's voxels as a pattern: "+why);
			json::Value set = json::object();
			set.set("id", (int64_t)e->id);
			set.set("comp", (int64_t)(in - &e->comps[0]));
			set.set("param", param);
			set.set("value", text);
			sv_<std::pair<uint64_t, json::Value>> change;
			ss_ what;
			if(!build_change("set", set, p, change, what, why))
				return refuse(why);
			commit(change, &m_undo[p.name]);
			log_i(MODULE, "An edit by %s: %s %s, %zu cells in %zu voxels "
					"(%zu bytes)", cs(p.name), action == "capture" ?
					"captured" : "filled", cs(who), total, check.names.size(),
					text.size());
			world_check(p.name);
			return;
		}
		if(action != "show")
			return refuse("action: capture, fill or show");
		const ss_ text = jstr(in->params, param.c_str());
		Pattern pt;
		if(text.empty())
			return refuse(who+" is empty");
		if(!parse_pattern(text, pt, why))
			return refuse(who+": "+why);
		if(pt.n[0] != n[0] || pt.n[1] != n[1] || pt.n[2] != n[2])
			return refuse(who+" is of a box "+itos(pt.n[0])+"x"+
					itos(pt.n[1])+"x"+itos(pt.n[2])+", the box "+itos(n[0])+
					"x"+itos(n[1])+"x"+itos(n[2]));
		Change nc;
		nc.stroke = -2;
		nc.scene = scene_of(*e);
		// [KIT_SYMMETRY] a box in the authored slice, written into the others
		symmetry::Config cf;
		const Entity *sym = sym_scene(nc.scene, cf);
		if(sym && (!cf.editable(o.getX(), o.getZ()) || !cf.editable(o.getX() + n[0] -
				1, o.getZ()) || !cf.editable(o.getX(), o.getZ() + n[2] - 1) ||
				!cf.editable(o.getX() + n[0] - 1, o.getZ() + n[2] - 1)))
			return refuse(who+": its box is outside kit/symmetry "+itos(sym->id)+
					"'s authored slice "+cf.slice+" (its source's shows it)");
		voxelworld::access(m_server, nc.scene, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			sv_<uint32_t> ids;
			for(const ss_ &nm : pt.names){
				interface::VoxelName vn;
				vn.block_name = nm;
				const interface::VoxelDefinition *d = reg->get(vn);
				if(!d){
					why = "no voxel "+nm;
					return;
				}
				ids.push_back(d->id);
			}
			size_t i = 0;
			for(int y = 0; y < n[1]; y++)
				for(int z = 0; z < n[2]; z++)
					for(int x = 0; x < n[0]; x++, i++){
						const pv::Vector3DInt32 q = o + pv::Vector3DInt32(x, y, z);
						uint32_t old = 0;
						if(!hm_section(w, q) || !voxel_id(w, q, old)){
							why = "a cell of the box is not loaded";
							continue;
						}
						if(old == ids[pt.cells[i]])
							continue;
						nc.cells[std::make_tuple(q.getX(), q.getY(),
								q.getZ())] = old;
						set_id(w, q, ids[pt.cells[i]]);
						mark(w, nc.scene, q, 'k', p.name);
					}
			if(sym){
				sv_<pv::Vector3DInt32> wrote;
				for(auto &q : nc.cells)
					wrote.push_back(pv::Vector3DInt32(std::get<0>(q.first),
							std::get<1>(q.first), std::get<2>(q.first)));
				sym_write(w, nc.scene, cf, wrote, &nc.cells, p.name);
			}
		});
		if(!nc.cells.empty()){
			std::deque<Change> &u = m_undo[p.name];
			u.push_back(nc);
			while(u.size() > UNDO_MAX)
				u.pop_front();
		}
		log_i(MODULE, "An edit by %s: showed %s, %zu cells written%s",
				cs(p.name), cs(who), nc.cells.size(),
				why.empty() ? "" : cs(" ("+why+")"));
		send_state(peer);
	}

	// Where voxelworld keeps the World loaded: a finite map's sections
	// pinned, its whole; an infinite one, and a heightmap's voxels (air
	// over the terrain), round each player and the spawn
	void Module::world_load_points()
	{
		if(!m_w->world_scene)
			return;
		sv_<voxelworld::LoadPoint> pts;
		const int S = m_w->section_size;
		auto sec = [&](int v){ return v >= 0 ? v / S : -((-v + S - 1) / S); };
		const world::Params &p = m_w->wp;
		const bool lean = m_w->lean_world != nullptr;
		// [KIT_NO_WORLD] no ground: nothing loaded
		if(p.none()){
		} else if(p.heightmap() || !p.finite() || lean){
			// [KIT_HM_WALK] round the spawn and each player; a heightmap's
			// voxels are air built on over the terrain
			// [KIT_HM_FREE] A heightmap's: only the sections the save has
			// (what was built) loaded, none generated (-1): a body walks
			// over cells not loaded (move.lua's), and an edit generates
			// its own section (hm_section())
			// A session's finite map: only what the start (its source) or
			// its own save has, nothing generated
			const bool none = p.heightmap() || lean;
			const int hgen = none ? -1 : 1;
			double x = 0, y = 0, z = 0;
			world_spawn(x, y, z);
			pts.push_back(voxelworld::LoadPoint(pv::Vector3DInt32(
					none ? (int)x : 0, (int)y, none ? (int)z : 0),
					1, 1, hgen, hgen));
			const int gxz = none ? -1 : world::GEN_XZ;
			const int gy = none ? -1 : world::LOAD_Y;
			for(auto &wp : m_w->world_peers)
				pts.push_back(voxelworld::LoadPoint(pv::Vector3DInt32(
						wp.second[0], wp.second[1], wp.second[2]),
						world::LOAD_XZ, world::LOAD_Y, gxz, gy, wp.first));
		} else {
			// A finite voxel World: every section of the map
			const int m = p.border == "water" ? world::SEA_BORDER :
					p.border == "wall" ? 1 : 0;
			const int ylo = std::min(m_w->world_min, p.border == "water" ?
					p.sea_level - world::SEA_BED : INT_MAX) -
					(p.with_caves() && p.generator != "underground" ?
					world::CAVE_DEEP : 8);
			const int yhi = std::max(m_w->world_max + (p.border == "wall" ? 4 : 0),
					p.sea_level);
			for(int sx = sec(p.x0() - m); sx <= sec(p.x0() + p.width - 1 + m); sx++)
			for(int sz = sec(p.z0() - m); sz <= sec(p.z0() + p.depth - 1 + m); sz++)
			for(int sy = std::max(sec(ylo), (int)WORLD_SECTION_Y0);
					sy <= std::min(sec(yhi), (int)WORLD_SECTION_Y1); sy++)
				pts.push_back(voxelworld::LoadPoint(pv::Vector3DInt32(
						sx * S + S / 2, sy * S + S / 2, sz * S + S / 2), 0, 0, 0, 0));
		}
		voxelworld::access(m_server, m_w->world_scene,
				[&](voxelworld::Instance *w){
			w->set_load_points(pts);
		});
		log_v(MODULE, "World: %zu load points", pts.size());	}

	// An infinite World, or a heightmap's voxels, load round a player as
	// they go (the section they are in changed)
	void Module::world_peer(size_t peer, const ss_ &scene, double x, double y,
			double z)
	{
		// [KIT_SCENES] Gone from another scene's World: it loads round
		// them no more
		for(auto &w : m_worlds){
			if(w.first == scene || !w.second.world_peers.erase(peer))
				continue;
			WorldScope ws(m_w, &w.second);
			world_load_points();
		}
		WorldScope ws(m_w, world_named(scene));
		if(!m_w->world_scene || (m_w->wp.finite() && !m_w->wp.heightmap() &&
				!m_w->lean_world) || m_w->name != scene)
			return;
		const std::array<int32_t, 3> c = {{(int32_t)std::floor(x),
				(int32_t)std::floor(y), (int32_t)std::floor(z)}};
		auto it = m_w->world_peers.find(peer);
		const int S = m_w->section_size;
		if(it != m_w->world_peers.end()){
			bool same = true;
			for(int k = 0; k < 3; k++)
				same = same && std::floor(it->second[k] / (double)S) ==
						std::floor(c[k] / (double)S);
			if(same)
				return;
		}
		m_w->world_peers[peer] = c;
		world_load_points();
	}

	void Module::world_spawn(double &x, double &y, double &z)
	{
		x = 0.5;
		y = 1;
		z = 0.5;
		if(!m_w->world_scene)
			return;
		const world::Params &p = m_w->wp;
		if(p.heightmap()){
			heightmap::access(m_server, [&](heightmap::Interface *ih){
				heightmap::Instance *map = ih->get_instance(m_w->world_scene);
				if(!map)
					return;
				x = hm_ox(map) + map->samples_x() / 2 + 0.5;
				z = hm_oz(map) + map->samples_z() / 2 + 0.5;
				y = map->height_at((float)x, (float)z) + 0.5;
			});
			// [KIT_AIRSHIPS_2] on the highest voxel over it (a floating
			// island of kit/terrain_region's), not under it
			voxelworld::access(m_server, m_w->world_scene,
					[&](voxelworld::Instance *w){
				interface::VoxelName an;
				an.block_name = "air";
				const interface::VoxelDefinition *ad = w->get_voxel_reg()->get(an);
				const uint32_t air = ad ? ad->id : 0;
				const int lo = std::max((int)std::floor(y),
						WORLD_SECTION_Y0 * WORLD_SECTION);
				for(int vy = (WORLD_SECTION_Y1 + 1) * WORLD_SECTION - 1; vy >= lo; vy--){
					uint32_t v = 0;
					if(voxel_id(w, pv::Vector3DInt32((int)std::floor(x), vy,
							(int)std::floor(z)), v) && v &&
							type_of(w, v) != air){
						y = vy + 1;
						return;
					}
				}
			});
			return;
		}
		x = m_w->world_spawn[0] + 0.5;
		y = m_w->world_spawn[1];
		z = m_w->world_spawn[2] + 0.5;
	}

	// The valleys' surface for these heights (luanti_mapgen's; its
	// rivers' size 0: the valleys stay, no channel is cut)
	void Module::valleys_query(world::Heights &h)
	{
		if(h.p.generator != "valleys")
			return;
		luanti_mapgen::access(m_server, [&](luanti_mapgen::Interface *i){
			luanti_mapgen::Params lp;
			lp.mgname = "valleys";
			lp.seed = h.p.seed;
			lp.water_level = h.p.sea_level;
			lp.settings["mgvalleys_river_size"] = "0";
			// The ids every Luanti game has and the mapgen's aliases; no
			// node is placed
			lp.content_ids = {{"ignore", 0}, {"unknown", 1}, {"air", 2},
				{"mapgen_stone", 3}, {"mapgen_water_source", 4},
				{"mapgen_river_water_source", 5}};
			h.valleys.reset(i->create_surface_query(lp));
		});
	}

	// The spawn: the dry column nearest the middle (of the map, or the
	// origin's 128 x 128), on the water at the middle if there is none
	void Module::find_spawn(world::Heights &h, const world::Ids &ids)
	{
		const world::Params &p = h.p;
		m_w->world_spawn = {{0, p.generator == "empty" ? p.level : 1, 0}};
		if(p.generator == "empty")
			return;
		const int w = p.finite() ? std::min(p.width, 128) : 128;
		const int d = p.finite() ? std::min(p.depth, 128) : 128;
		sv_<int> tops;
		h.tops(-w / 2, -d / 2, w, d, tops);
		// [KIT] stage 4f: a column a decoration of more than a cell stands
		// over (a tree's trunk or leaves) is not one
		auto blocked = [&](int x, int z){
			if(!p.with_decorations())
				return false;
			const int R = ids.reach;
			bool hit = false;
			for(int az = z - R; az <= z + R && !hit; az++)
			for(int ax = x - R; ax <= x + R && !hit; ax++){
				if(ax < 0 || az < 0 || ax >= w || az >= d)
					continue;
				int turns = 0;
				const int k = world::pick_surface(ids, p.seed, ax - w / 2,
						az - d / 2, tops[(size_t)az * w + ax], p, 1,
						turns);
				if(k < 0)
					continue;
				const world::StructIds &s = ids.structs[ids.decors[k].s];
				if(s.sx * s.sy * s.sz <= 1)
					continue;
				s.each(turns, [&](int dx, int, int dz, interface::VoxelTypeId){
					hit = hit || (ax + dx == x && az + dz == z);
				});
			}
			return hit;
		};
		int64_t best = -1;
		for(int z = 0; z < d; z++)
			for(int x = 0; x < w; x++){
				const int t = tops[(size_t)z * w + x];
				const int64_t dx = x - w / 2, dz = z - d / 2,
						d2 = dx * dx + dz * dz;
				// [KIT_CAVE_MOUTHS] not into a cave's mouth
				if(t < p.sea_level || (best >= 0 && d2 >= best) ||
						blocked(x, z) || world::cave_mouth(p, (int)dx,
						(int)dz, t))
					continue;
				best = d2;
				m_w->world_spawn = {{(int)dx, t + 1, (int)dz}};
			}
		if(best < 0)
			m_w->world_spawn = {{0, std::max(tops[(size_t)(d / 2) * w + w / 2],
					p.sea_level) + 1, 0}};
	}

	// ---- Entities made and removed in play ([KIT] stage 4d)

	// The entities an instance reaches: its own, its links' ends, those its
	// entity parameters name, the copies it made, the player who set the
	// run off, every player for a type that reads them (`reads_players`), and
	// [KIT_PANEL_PARENT] the panel it is in
	std::set<uint64_t> Module::reach(const Entity &e, size_t comp, const ss_ &by)
	{
		std::set<uint64_t> r;
		r.insert(e.id);
		if(comp >= e.comps.size())
			return r;
		if(const uint64_t pn = panel_of(e))
			r.insert(pn);
		const Instance &in = e.comps[comp];
		for(const Link &l : in.links)
			r.insert(l.to);
		const json::Value &decl = m_types[in.type].decl.get("params");
		if(decl.is_object())
			for(json::Iterator it(decl); it; ++it){
				const json::Value &v = in.params.get(it.key());
				if(jstr(*it, "type") == "entity" && v.is_number() &&
						v.as_number() >= 2)
					r.insert((uint64_t)v.as_number());
			}
		for(auto &p : m_entities)
			if(p.second.made && p.second.maker == e.id &&
					p.second.maker_comp == comp)
				r.insert(p.first);
		const uint64_t pid = actor_id(by);
		if(pid)
			r.insert(pid);
		if(m_types[in.type].players){
			for(auto &p : m_players)
				r.insert(p.second);
			// [KIT_GUIDE_BOTS_2]
			for(auto &p : m_entities)
				if(p.second.has_pos && is_bot(p.second))
					r.insert(p.first);
		}
		if(m_types[in.type].teams)
			for(uint64_t tid : teams_of(e))
				r.insert(tid);
		// [CRAG_BEST_RESET]
		if(m_types[in.type].linked_in)
			for(auto &p : linked_in(e.id))
				r.insert(p.second.begin(), p.second.end());
		return r;
	}

	// [CRAG_BEST_RESET] The entities with a link to an entity, by the input
	// it goes to
	// ([KIT_SCENE_PACKAGES] and one by its name, which may reach it: a
	// hub's lobby linked to each track's run)
	sm_<ss_, std::set<uint64_t>> Module::linked_in(uint64_t id)
	{
		sm_<ss_, std::set<uint64_t>> r;
		auto self = m_entities.find(id);
		ss_ name;
		if(self != m_entities.end() && self->second.kind.empty() &&
				scene_of(self->second))
			name = self->second.name;
		for(auto &p : m_entities)
			for(const Instance &li : p.second.comps)
				for(const Link &l : li.links)
					if(l.to == id || (!name.empty() && l.name == name))
						r[l.input].insert(p.first);
		return r;
	}

	// [KIT_MINIGAMES_FIX] The teams a `reads_teams = true` type reads: those in
	// its scene, and of those the ones under its own parent when there are
	// any (a placed prefab's own)
	// [KIT_CTF] A `next_map` scene in its state (kit/arena's next round's,
	// of its `maps`): that scene's teams
	sv_<uint64_t> Module::teams_of(const Entity &e)
	{
		ss_ scene;
		scene_of(e, &scene);
		for(const Instance &in : e.comps)
			if(m_types[in.type].teams && m_host.scenes.count(
					jstr(in.state, "next_map")))
				scene = jstr(in.state, "next_map");
		// [KIT_MAP_ROTATION] Its round's: the map picked for it
		const GameSession *gs = active_session();
		if(gs && gs->maker == e.id && !gs->map.empty())
			scene = gs->map;
		sv_<uint64_t> all, sib;
		for(auto &p : m_entities){
			bool team = false;
			for(const Instance &ti : p.second.comps)
				team = team || m_types[ti.type].team;
			ss_ ts;
			if(!team || !scene_of(p.second, &ts) || ts != scene)
				continue;
			all.push_back(p.first);
			if(p.second.parent == e.parent)
				sib.push_back(p.first);
		}
		return sib.empty() ? all : sib;
	}

	// An entity and every entity under it, parents first; empty past
	// MAX_PREFAB of them
	// A copy an instance made, by its first entity: not under another of
	// its copies' entities, nor a prefab copy's later member
	bool Module::made_head(const Entity &x, uint64_t maker, size_t comp)
	{
		if(!x.made || x.maker != maker || x.maker_comp != comp)
			return false;
		auto par = m_entities.find(x.parent);
		if(par != m_entities.end() && par->second.made &&
				par->second.maker == maker && par->second.maker_comp == comp)
			return false;
		const int64_t copy = json::jint(x.prefab, "copy", 0);
		return !copy || copy == (int64_t)x.id;
	}

	sv_<uint64_t> Module::group_of(uint64_t id, size_t max)
	{
		sv_<uint64_t> g;
		if(!m_entities.count(id))
			return g;
		g.push_back(id);
		for(size_t i = 0; i < g.size(); i++){
			for(auto &p : m_entities)
				if(p.second.parent == g[i] && p.first != g[i])
					g.push_back(p.first);
			if(g.size() > max)
				return sv_<uint64_t>();
		}
		return g;
	}

	// What an instance may copy (c:spawn): a prefab its parameters name
	// ("prefab:<name>"), and an entity it reaches that is no scene, app or
	// player ("entity:<id>"), each with how many entities a copy makes
	std::map<ss_, size_t> Module::copy_sizes(const Entity &e, size_t comp)
	{
		std::map<ss_, size_t> out;
		if(comp >= e.comps.size())
			return out;
		const Instance &in = e.comps[comp];
		const json::Value &decl = m_types[in.type].decl.get("params");
		if(decl.is_object())
			for(json::Iterator it(decl); it; ++it){
				if(jstr(*it, "type") != "prefab")
					continue;
				const ss_ n = jstr(in.params, it.key().c_str());
				const json::Value *pf = n.empty() ? nullptr : prefab(n);
				// [KIT_AIRSHIPS] one with voxels: a free copy, its root first
				if(pf)
					out["prefab:"+n] = pf->get("entities").size() +
							(pf->get("voxels").is_object() ? 1 : 0);
			}
		for(uint64_t id : reach(e, comp, "")){
			auto it = m_entities.find(id);
			if(it == m_entities.end() || !it->second.kind.empty())
				continue;
			const size_t n = group_of(id).size();
			if(n)
				out["entity:"+itos(id)] = n;
		}
		return out;
	}

	size_t Module::made_count()
	{
		size_t n = 0;
		for(auto &p : m_entities)
			n += p.second.made ? 1 : 0;
		return n;
	}

	// [KIT_AIRSHIPS] A free copy's root row, as place_prefab's "free": kit/prefab_copy
	// and the prefab's "root" components ({"root": {"components": [{"type",
	// "params"}...]}}: what a copy's root carries, a movement, a hull), at base
	json::Value Module::free_root_row(const json::Value &pf, const ss_ &name, uint64_t id,
			uint64_t parent, const double base[3])
	{
		json::Value row = json::object(), comps = json::array(), comp = json::object(),
				ps = json::object(), pi = json::object(), pos = json::array();
		row.set("id", (int64_t)id);
		row.set("parent", (int64_t)parent);
		row.set("name", name.substr(name.find('/') + 1)+" "+itos(id));
		pi.set("of", name);
		pi.set("version", json::jint(pf, "version", 1));
		pi.set("voxels", voxels_version(pf));
		row.set("prefab", pi);
		for(int k = 0; k < 3; k++)
			pos.append(grid(base[k]));
		row.set("pos", pos);
		comp.set("type", PREFAB_ROOT);
		ps.set("mode", "free");
		comp.set("params", ps);
		comps.append(comp);
		root_components(pf, comps);
		row.set("components", comps);
		return row;
	}

	// The prefab's root components appended to a copy root's
	void Module::root_components(const json::Value &pf, json::Value &comps)
	{
		const json::Value &rc = pf.get("root").get("components");
		for(unsigned i = 0; i < rc.size(); i++){
			json::Value c = json::object();
			c.set("type", full_type(jstr(rc.at(i), "type")));
			c.set("params", rc.at(i).get("params").is_object() ?
					rc.at(i).get("params").deepcopy() : json::object());
			c.set("links", json::array());
			comps.append(c);
		}
	}

	// c:spawn {ref, pos, id}: a copy of a prefab or of an entity the
	// instance reaches (it and what is under it), in its scene at pos (its
	// own position if none), ids from id. Play state: a game change, or a
	// build of the player who set the run off for a type with `builds`
	// ("Always keep builds": the start's at once). Each instance's
	// on_start runs
	void Module::spawn(uint64_t maker, size_t comp, const ss_ &by, const json::Value &s)
	{
		Entity &e = m_entities[maker];
		const ss_ ref = jstr_at(s, 0);
		auto refuse = [&](const ss_ &why){
			log_w(MODULE, "Entity %s: a copy of %s refused: %s",
					cs(itos(maker)), cs(ref.substr(0, 140)), cs(why));
			add_log(maker, "a copy of "+ref.substr(0, 140)+" refused: "+why);
		};
		if(comp >= e.comps.size())
			return;
		const auto sizes = copy_sizes(e, comp);
		auto si = sizes.find(ref);
		if(si == sizes.end())
			return refuse("not one it reaches");
		if(made_count() + si->second > MAX_MADE ||
				m_entities.size() + si->second > MAX_ENTITIES)
			return refuse("the round has made "+itos(MAX_MADE)+" entities");
		json::Value pf;
		ss_ name;
		double base[3] = {0, 0, 0};
		if(ref.compare(0, 7, "prefab:") == 0){
			name = ref.substr(7);
			pf = prefab(name)->deepcopy();
		} else {
			const sv_<uint64_t> g = group_of(strtoull(ref.c_str() + 7,
					nullptr, 10));
			first_place(g, base);
			pf = group_prefab(g, base);
		}
		const json::Value &pos = s.at(1u);
		if(pos_ok(pos)){
			for(unsigned k = 0; k < 3; k++)
				base[k] = pos.at(k).as_number();
		} else if(e.has_pos){
			world_of(e, base);
		} else {
			return refuse("no position: its own, or pos");
		}
		ss_ scene;
		scene_of(e, &scene);
		const uint64_t sc = scene_entity(scene);
		if(!sc)
			return refuse("it is in no scene");
		const uint64_t first = s.at(2u).is_number() ?
				(uint64_t)std::max(0.0, s.at(2u).as_number()) : 0;
		if(first < m_next_id)
			return refuse("its ids are taken");
		sv_<json::Value> rows;
		// [KIT_AIRSHIPS] A prefab with voxels: a free copy as the editor's "Place
		// free" makes, its root (kit/prefab_copy free, the prefab's root components)
		// at pos and its members under it, its voxels a free object
		const bool free = !name.empty() && pf.get("voxels").is_object();
		if(free){
			rows.push_back(free_root_row(pf, name, first, sc, base));
			const double zero[3] = {0, 0, 0};
			instantiate(pf, "", first, zero, first + 1, rows);
		} else {
			instantiate(pf, name, sc, base, first, rows);
		}
		m_next_id = first + rows.size();
		const Type &t = m_types[e.comps[comp].type];
		const uint64_t pid = player_id(by);
		const char origin = t.builds && pid ? 'b' : 'g';
		const bool keep = origin == 'b' && always_keep();
		for(const json::Value &row : rows)
			m_pending_ids.insert((uint64_t)json::jint(row, "id", 0));
		sv_<uint64_t> made;
		for(const json::Value &row : rows){
			Entity n;
			ss_ why;
			if(!entity_from_json(row, n, why) || m_entities.count(n.id) ||
					(!m_entities.count(n.parent) &&
					!m_pending_ids.count(n.parent))){
				refuse("a member does not load: "+why);
				continue;
			}
			if(!keep){
				n.made = origin;
				n.made_by = origin == 'b' ? m_entities[pid].name : "";
				n.maker = maker;
				n.maker_comp = comp;
			}
			// [KIT_GUIDE_BOTS_2] a bot made: Kit's player types on it
			bot_player_types(n);
			m_entities[n.id] = n;
			scene_moved();
			made.push_back(n.id);
		}
		m_pending_ids.clear();
		for(uint64_t id : made){
			Entity &n = m_entities[id];
			// Its state its types' defaults, as a new entity's
			for(Instance &in : n.comps){
				in.state = json::object();
				state_defaults(in);
			}
			if(wants_node(n))
				make_node(n);
			for(size_t i = 0; i < n.comps.size(); i++){
				Run r;
				r.entity = id;
				r.comp = i;
				r.handler = "on_start";
				r.by = by;
				queue_run(r);
			}
		}
		if(keep)
			m_store->set("authored", authored_json().stringify());
		m_runtime_dirty = true;
		if(free)
			sync_free_objects();
		ss_ ids;
		for(uint64_t id : made)
			ids += (ids.empty() ? "" : ",")+itos(id);
		log_i(MODULE, "Entity %s made a copy of %s: %s (%s)", cs(itos(maker)),
				cs(ref), cs(ids), keep ? "a build, kept as made" :
				origin == 'b' ? cs("a build of "+m_entities[pid].name) :
				"a game change");
		add_log(maker, "made a copy of "+ref+": "+ids);
		if(!made.empty())
			for(auto &p : m_peers)
				if(p.second.editing)
					send_state(p.first);
	}

	// [KIT_GENERATORS] (4z37f) c:generate(id, params) in play: generator id
	// (one the instance reaches) built again live, params over its own (a
	// seed: a new layout each round): what it built (its authored children,
	// or an earlier live run's, with what is under them) out of the round
	// as c:remove takes them (an authored one back at Stop), the build's new
	// children made in play under it (gone at Stop); nothing saved.
	// simplified: a live build writes no voxels; a persistent world has no
	// rounds to undo it, so it is refused there
	void Module::live_generate(uint64_t maker, size_t comp, const ss_ &by,
			const json::Value &s)
	{
		const uint64_t id = s.at(0u).is_number() ?
				(uint64_t)std::max(0.0, s.at(0u).as_number()) : 0;
		auto refuse = [&](const ss_ &why){
			log_w(MODULE, "Entity %s: generate %s refused: %s", cs(itos(maker)),
					cs(itos(id)), cs(why));
			add_log(maker, "generate "+itos(id)+" refused: "+why);
		};
		auto mi = m_entities.find(maker);
		if(mi == m_entities.end() || comp >= mi->second.comps.size())
			return;
		if(!m_session.running || m_host.persistent)
			return refuse(m_host.persistent ? "a persistent world has no rounds" :
					"the round is not Running");
		auto gi = m_entities.find(id);
		if(gi == m_entities.end() || !reach(mi->second, comp, by).count(id))
			return refuse("not one it reaches");
		Entity g = gi->second;
		size_t ci = g.comps.size();
		for(size_t i = 0; i < g.comps.size() && ci == g.comps.size(); i++)
			if(m_types[g.comps[i].type].handlers.count("on_build"))
				ci = i;
		if(ci == g.comps.size())
			return refuse("it is not a generator");
		g.comps[ci].params = g.comps[ci].params.deepcopy();
		const json::Value ps = s.at(1u).is_object() ? s.at(1u) : json::object();
		for(json::Iterator it(ps); it; ++it){
			const json::Value &decl = m_types[g.comps[ci].type].decl.get("params").
					get(it.key());
			const ss_ bad = !decl.is_object() ? ss_("no parameter of it") :
					check_set_param(decl, *it);
			if(!bad.empty())
				return refuse(it.key().substr(0, 64)+": "+bad);
			g.comps[ci].params.set(it.key(), *it);
		}
		json::Value pf;
		ss_ why;
		const int64_t t0 = interface::os::time_us();
		m_build_log = json::array();
		// [KIT_BUILD_SLICED] across ticks: made as it ends (live_land())
		int64_t spent = 0;
		const int st = build_start(g, ci, pf, why, spent, true, "");
		if(st == 0){
			SlicedBuild &b = m_sliced.back();
			b.maker = maker;
			b.maker_comp = comp;
			b.maker_by = by;
			b.round = m_motion_base;
			log_i(MODULE, "Entity %s generates %s live: its build under way",
					cs(itos(maker)), cs(itos(id)));
			return;
		}
		live_built(maker, comp, by, id, ci, st > 0, pf, why, t0);
	}

	// live_generate()'s build ended (built: pf, else why)
	void Module::live_built(uint64_t maker, size_t comp, const ss_ &by, uint64_t id,
			size_t ci, bool built, json::Value &pf, const ss_ &why, int64_t t0)
	{
		auto refuse = [&](const ss_ &why){
			log_w(MODULE, "Entity %s: generate %s refused: %s", cs(itos(maker)),
					cs(itos(id)), cs(why));
			add_log(maker, "generate "+itos(id)+" refused: "+why);
		};
		auto mi = m_entities.find(maker);
		if(mi == m_entities.end() || comp >= mi->second.comps.size())
			return;
		GenRun &gr = m_gen_runs[id];
		gr = GenRun();
		gr.t = time(nullptr);
		gr.by = mi->second.name+" ("+itos(maker)+")";
		gr.live = true;
		gr.us = interface::os::time_us() - t0;
		gr.log = m_build_log;
		if(!built){
			gr.why = why;
			return refuse(why);
		}
		// The old ones, with what is under them
		sv_<uint64_t> old;
		std::set<uint64_t> seen;
		size_t made_old = 0;
		for(auto &x : m_entities)
			if((uint64_t)json::jint(x.second.built, "by", 0) == id)
				for(uint64_t y : group_of(x.first, MAX_ENTITIES))
					if(seen.insert(y).second){
						old.push_back(y);
						made_old += m_entities[y].made ? 1 : 0;
					}
		const size_t n_new = pf.get("entities").size();
		if(made_count() - made_old + n_new > MAX_MADE)
			return refuse("the round would have made more than "+itos(MAX_MADE)+
					" entities");
		for(uint64_t x : old)
			run_now(x, "on_remove", by);
		for(auto x = old.rbegin(); x != old.rend(); ++x){
			auto it = m_entities.find(*x);
			if(it == m_entities.end())
				continue;
			remove_node(it->second);
			it->second.node = 0;
			it->second.nodes.clear();
			if(!it->second.made){
				Removed rm;
				rm.e = it->second;
				m_removed[*x] = rm;
			}
			m_entities.erase(it);
			scene_moved();
		}
		const uint64_t first = m_next_id;
		sv_<json::Value> rows;
		const double zero[3] = {0, 0, 0};
		instantiate(pf, "", id, zero, first, rows);
		m_next_id = first + rows.size();
		const json::Value &self_links = pf.get("to_self");
		for(unsigned i = 0; i < self_links.size(); i++){
			const json::Value &sl = self_links.at(i);
			const size_t r = (size_t)sl.at(0u).as_number() - 1;
			const unsigned k = (unsigned)sl.at(1u).as_number();
			if(r >= rows.size())
				continue;
			json::Value cs_ = rows[r].get("components");
			json::Value cj = cs_.at(k), ls = cj.get("links"), lj = json::object();
			lj.set("output", sl.at(2u));
			lj.set("to", sl.at(4u));
			lj.set("input", sl.at(3u));
			ls.append(lj);
			cj.set("links", ls);
			cs_.set_at(k, cj);
			rows[r].set("components", cs_);
		}
		const json::Value &es = pf.get("entities");
		for(size_t i = 0; i < rows.size(); i++){
			json::Value bt = json::object();
			bt.set("by", (int64_t)id);
			bt.set("member", json::jint(es.at((unsigned)i), "id", 0));
			rows[i].set("built", bt);
			m_pending_ids.insert(first + i);
		}
		sv_<uint64_t> made;
		for(const json::Value &row : rows){
			Entity n;
			ss_ bad;
			if(!entity_from_json(row, n, bad) || m_entities.count(n.id)){
				refuse("a child does not load: "+bad);
				continue;
			}
			n.made = 'g';
			n.maker = id;
			n.maker_comp = ci;
			m_entities[n.id] = n;
			scene_moved();
			made.push_back(n.id);
		}
		m_pending_ids.clear();
		for(uint64_t x : made){
			Entity &n = m_entities[x];
			for(Instance &in : n.comps){
				in.state = json::object();
				state_defaults(in);
			}
			if(wants_node(n))
				make_node(n);
			for(size_t i = 0; i < n.comps.size(); i++){
				Run r;
				r.entity = x;
				r.comp = i;
				r.handler = "on_start";
				r.by = by;
				queue_run(r);
			}
		}
		gr.ok = true;
		gr.children = made.size();
		gr.gone = old.size();
		m_runtime_dirty = true;
		own_voxels();
		pick_provider();
		log_i(MODULE, "Entity %s generated %s live: %zu children (%zu gone), "
				"%.1f ms", cs(itos(maker)), cs(itos(id)), made.size(), old.size(),
				gr.us / 1000.0);
		add_log(maker, "generated "+itos(id)+": "+itos(made.size())+" children");
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// An entity's handler run at once (on_remove, before it goes), each of
	// its instances that has it
	void Module::run_now(uint64_t id, const char *handler, const ss_ &by)
	{
		for(size_t i = 0; ; i++){
			auto it = m_entities.find(id);
			if(it == m_entities.end() || i >= it->second.comps.size())
				return;
			if(!m_types[it->second.comps[i].type].handlers.count(handler))
				continue;
			Run r;
			r.entity = id;
			r.comp = i;
			r.handler = handler;
			r.by = by;
			run(r);
		}
	}

	// c:remove: an entity the instance reaches, with what is under it, out
	// of the round, each one's on_remove first. One made in play is gone;
	// an authored one comes back at Stop (a game change, or a build of the
	// player who set it off for a type with `builds`, which "Keep them"
	// takes out of the start)
	void Module::remove_entity(uint64_t maker, size_t comp, const ss_ &by, uint64_t id)
	{
		auto mi = m_entities.find(maker);
		const char *why = mi == m_entities.end() ? "its remover is gone" :
				!m_entities.count(id) ? "it is not there" :
				!m_entities[id].kind.empty() ? "a scene, app or player" :
				!reach(mi->second, comp, by).count(id) ? "not one it reaches" :
				nullptr;
		if(why){
			log_w(MODULE, "Entity %s: a removal of %s refused: %s",
					cs(itos(maker)), cs(itos(id)), why);
			if(mi != m_entities.end())
				add_log(maker, "remove "+itos(id)+" refused: "+why);
			return;
		}
		const uint64_t pid = player_id(by);
		const char origin = m_types[mi->second.comps[comp].type].builds &&
				pid ? 'b' : 'g';
		sv_<uint64_t> g = group_of(id, MAX_ENTITIES);
		// A prefab copy made in play goes whole, by its first member
		const Entity &target = m_entities[id];
		if(target.made && json::jint(target.prefab, "copy", 0) == (int64_t)id){
			sv_<uint64_t> others;
			for(auto &p : m_entities)
				if(p.first != id && p.second.made &&
						json::jint(p.second.prefab, "copy", 0) == (int64_t)id)
					others.push_back(p.first);
			for(uint64_t o : others)
				for(uint64_t x : group_of(o, MAX_ENTITIES))
					if(std::find(g.begin(), g.end(), x) == g.end())
						g.push_back(x);
		}
		if(m_remove_depth < MAX_REMOVE_DEPTH){
			m_remove_depth++;
			for(uint64_t x : g)
				run_now(x, "on_remove", by);
			m_remove_depth--;
		}
		size_t n = 0;
		bool authored_gone = false;
		sv_<uint64_t> bots;
		for(auto x = g.rbegin(); x != g.rend(); ++x){
			auto it = m_entities.find(*x);
			if(it == m_entities.end())
				continue;
			if(is_bot(it->second))
				bots.push_back(*x);
			remove_node(it->second);
			it->second.node = 0;
			it->second.nodes.clear();
			if(!it->second.made){
				if(m_host.persistent || (origin == 'b' && always_keep())){
					// A build kept as made (in a persistent world any
					// removal): out of the start too
					authored_gone = true;
				} else {
					Removed rm;
					rm.e = it->second;
					rm.origin = origin;
					rm.by = origin == 'b' ? m_entities[pid].name : "";
					m_removed[*x] = rm;
				}
			}
			m_entities.erase(it);
			scene_moved();
			n++;
		}
		for(uint64_t b : bots)
			drop_body_state("bot:"+itos(b));
		if(authored_gone)
			m_store->set("authored", authored_json().stringify());
		m_runtime_dirty = true;
		log_i(MODULE, "Entity %s removed %s (%zu entities, %s)",
				cs(itos(maker)), cs(itos(id)), n, origin == 'b' ?
				cs("a build of "+player_of(by)) : "a game change");
		if(m_entities.count(maker))
			add_log(maker, "removed "+itos(id));
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// ---- Prefabs ([KIT] stage 4d): api.h says what one is

	// A prefab by its name: the save's row (a builder's) over the file;
	// null when there is none or it does not read (logged once)
	const json::Value* Module::prefab(const ss_ &name)
	{
		auto it = m_prefabs.find(name);
		if(it != m_prefabs.end())
			return &it->second;
		const size_t slash = name.find('/');
		if(slash == ss_::npos || !name_ok(name.substr(0, slash)) ||
				!name_ok(name.substr(slash + 1)) || m_bad_prefabs.count(name) ||
				m_prefab_loading.count(name))
			return nullptr;
		ss_ src;
		if(!m_store || !m_store->get("prefab:"+name, src)){
			const ss_ dir = author_path(name.substr(0, slash));
			if(!dir.empty())
				src = read_file(dir+"/"+name.substr(slash + 1)+".prefab.json");
		}
		if(src.empty() || src.size() > MAX_TYPE_SOURCE)
			return nullptr;
		const json::Value j = json::load_string(src.c_str());
		ss_ why;
		m_prefab_loading.insert(name);
		const bool ok = check_prefab(j, why);
		m_prefab_loading.erase(name);
		if(!ok){
			log_w(MODULE, "Prefab %s does not load: %s", cs(name), cs(why));
			m_bad_prefabs.insert(name);
			return nullptr;
		}
		m_prefabs[name] = j;
		return &m_prefabs[name];
	}

	// A prefab's file as Kit takes it: its members, their parents earlier
	// members, their types, parameters and links as an authored entity's
	// ([KIT_GENERATORS] max: a generator's build's, its children and itself)
	bool Module::check_prefab(const json::Value &j, ss_ &why, size_t max)
	{
		if(!j.is_object() || jstr(j, "format") != "kit_prefab"){
			why = "not a JSON object of \"format\": \"kit_prefab\"";
			return false;
		}
		why = interface::aitta::kit_level_refusal(j);
		if(!why.empty())
			return false;
		const json::Value &v = j.get("version");
		if(!v.is_undefined() && (!v.is_number() || v.as_number() < 1 ||
				v.as_number() > 1e9 || v.as_number() != std::floor(
				v.as_number()))){
			why = "its version is a whole number from 1";
			return false;
		}
		// [KIT_PREFAB_VOXELS] its voxels, if any: then it may have no
		// entities
		const bool vox = !j.get("voxels").is_undefined();
		if(vox && !check_voxels(j.get("voxels"), why)){
			why = "voxels: "+why;
			return false;
		}
		// [KIT_AIRSHIPS] a free copy's root components: types that go on an
		// entity with others, their parameters theirs (no entity parameters)
		const json::Value &rt = j.get("root");
		if(!rt.is_undefined()){
			const json::Value &rc = rt.get("components");
			if(!vox || !rt.is_object() || !rc.is_array() || rc.size() > 8){
				why = "root: {\"components\": [...]} of at most 8, with voxels";
				return false;
			}
			for(unsigned k = 0; k < rc.size(); k++){
				const ss_ type = full_type(jstr(rc.at(k), "type"));
				if(!load_type(type, why) || m_types[type].player){
					why = "root: "+(why.empty() ? type+" is a player's" : why);
					return false;
				}
				const json::Value &ps = rc.at(k).get("params");
				const json::Value &decl = m_types[type].decl.get("params");
				if(ps.is_object())
					for(json::Iterator it(ps); it; ++it){
						const json::Value &d = decl.get(it.key());
						const ss_ bad = !d.is_object() ? "not a parameter of it" :
								jstr(d, "type") == "entity" ? "an entity parameter" :
								check_param(d, *it);
						if(!bad.empty()){
							why = "root: "+type+"'s "+it.key()+" is "+bad;
							return false;
						}
					}
			}
		}
		const json::Value &es = j.get("entities");
		if(!es.is_array() || es.size() < (vox ? 0 : 1) ||
				es.size() > max){
			why = (vox ? "0" : "1")+ss_(" to ")+itos(max)+" entities";
			return false;
		}
		std::set<int64_t> ids, placed;
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &e = es.at(i);
			const int64_t id = json::jint(e, "id", 0);
			const int64_t parent = json::jint(e, "parent", 0);
			// [KIT_NESTING] one with a place under the scene or a member
			// with a place
			if(parent && !e.get("pos").is_undefined() && ids.count(parent) &&
					!placed.count(parent)){
				why = "member "+itos(id)+" has a position, its parent none";
				return false;
			}
			if(!e.get("pos").is_undefined())
				placed.insert(id);
			if(id < 1 || id > (int64_t)max || ids.count(id)){
				why = "a member's id is 1..."+itos(max)+", once";
				return false;
			}
			if(parent && !ids.count(parent)){
				why = "member "+itos(id)+"'s parent is not an earlier member";
				return false;
			}
			// [KIT_GENERATORS] a generator's child: its generator an
			// earlier member
			const json::Value &bt = e.get("built");
			if(!bt.is_undefined() && (!bt.is_object() ||
					!ids.count(json::jint(bt, "by", 0)) ||
					json::jint(bt, "member", 0) < 1)){
				why = "member "+itos(id)+"'s built names no earlier member";
				return false;
			}
			if(!jstr(e, "kind").empty() || (!e.get("pos").is_undefined() &&
					!pos_ok(e.get("pos")))){
				why = "member "+itos(id)+" is not a plain entity with a position";
				return false;
			}
			// [KIT_PREFAB_ROOT] another prefab's copy among them
			const json::Value &ppf = e.get("prefab");
			if(!ppf.is_undefined() && (!ppf.is_object() ||
					jstr(ppf, "of").empty() || jstr(ppf, "of").size() > 200)){
				why = "member "+itos(id)+"'s prefab names none";
				return false;
			}
			ids.insert(id);
		}
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &e = es.at(i);
			const ss_ who = "member "+itos(json::jint(e, "id", 0));
			const json::Value &cs_ = e.get("components");
			if(!cs_.is_array() || cs_.size() > 16){
				why = who+": a list of at most 16 components";
				return false;
			}
			for(unsigned k = 0; k < cs_.size(); k++){
				const json::Value &c = cs_.at(k);
				const ss_ type = full_type(jstr(c, "type"));
				if(!load_type(type, why)){
					why = who+": "+why;
					return false;
				}
				if(m_types[type].player && !m_types[type].placeable){
					why = who+": "+type+" is a player's";
					return false;
				}
				const json::Value &decl = m_types[type].decl.get("params");
				// [KIT] stage 5: a member of an older version of its type
				// is checked as its copies will be made, migrated
				json::Value ps = c.get("params");
				const int64_t cv = file_version(j, c) ? file_version(j, c) :
						m_types[type].version;
				if(ps.is_object() && cv < m_types[type].version){
					ps = ps.deepcopy();
					migrate_params(type, cv, ps, "A prefab's "+who);
				}
				if(ps.is_object())
					for(json::Iterator it(ps); it; ++it){
						const json::Value &d = decl.get(it.key());
						ss_ bad;
						if(!d.is_object())
							bad = "not a parameter of it";
						else if(jstr(d, "type") == "entity")
							bad = (*it).is_number() && ((*it).as_number() == 0 ||
									ids.count((int64_t)(*it).as_number())) ? "" :
									"a member's id or 0";
						else
							bad = check_param(d, *it);
						if(!bad.empty()){
							why = who+": "+type+"'s "+it.key()+" is "+bad;
							return false;
						}
					}
				const json::Value &ls = c.get("links");
				for(unsigned m = 0; m < ls.size(); m++){
					const json::Value &l = ls.at(m);
					if(!m_types[type].outputs.count(jstr(l, "output")) ||
							!ids.count(json::jint(l, "to", 0)) ||
							!name_ok(jstr(l, "input"))){
						why = who+": a link from an output of "+type+" to a "
								"member's input";
						return false;
					}
				}
			}
		}
		return true;
	}

	// [KIT_PREFAB_VOXELS] A prefab's voxels: {"at": [x, y, z] (its box's
	// low corner from the prefab's base, whole numbers), "size": [x, y, z]
	// (1...MAX_PREFAB_BOX each), "air": true (its air cells replace what is
	// there; else they are skipped), "kinds": [[voxel name, param, tint]...]
	// (MAX_PREFAB_KINDS at most), "runs": [count, kind, count, kind...]
	// (the cells x fastest, then z, then y, every one)}
	bool Module::check_voxels(const json::Value &v, ss_ &why)
	{
		if(!v.is_object()){
			why = "an object";
			return false;
		}
		auto whole = [](const json::Value &n, double lo, double hi){
			return n.is_number() && n.as_number() >= lo &&
					n.as_number() <= hi && n.as_number() == std::floor(
					n.as_number());
		};
		const json::Value &at = v.get("at"), &size = v.get("size");
		if(!at.is_array() || at.size() != 3 || !size.is_array() ||
				size.size() != 3){
			why = "at and size: three numbers each";
			return false;
		}
		size_t total = 1;
		for(unsigned k = 0; k < 3; k++){
			if(!whole(at.at(k), -MAX_COORD, MAX_COORD) ||
					!whole(size.at(k), 1, MAX_PREFAB_BOX)){
				why = "at: whole numbers within "+itos((int)MAX_COORD)+
						", size: 1..."+itos(MAX_PREFAB_BOX)+" each";
				return false;
			}
			total *= (size_t)size.at(k).as_number();
		}
		if(!v.get("air").is_undefined() && !v.get("air").is_boolean()){
			why = "air: true or false";
			return false;
		}
		const json::Value &kinds = v.get("kinds"), &runs = v.get("runs");
		if(!kinds.is_array() || kinds.size() < 1 ||
				kinds.size() > MAX_PREFAB_KINDS){
			why = "kinds: 1 to "+itos(MAX_PREFAB_KINDS);
			return false;
		}
		for(unsigned i = 0; i < kinds.size(); i++){
			const json::Value &c = kinds.at(i);
			if(!c.is_array() || c.size() != 3 || !c.at(0u).is_string() ||
					!voxel_name_ok(c.at(0u).as_string()) ||
					!whole(c.at(1u), 0, 255) || !whole(c.at(2u), 0, 15)){
				why = "a kind is [a voxel's name, param 0..255, tint 0..15]";
				return false;
			}
		}
		if(!runs.is_array() || runs.size() % 2 != 0){
			why = "runs: [count, kind...]";
			return false;
		}
		size_t n = 0;
		for(unsigned i = 0; i < runs.size(); i += 2){
			if(!whole(runs.at(i), 1, (double)total) ||
					!whole(runs.at(i + 1), 0, kinds.size() - 1)){
				why = "runs: a count from 1 and a kind's index each";
				return false;
			}
			n += (size_t)runs.at(i).as_number();
			if(n > total)
				break;
		}
		if(n != total){
			why = "runs: "+itos(n)+" cells, the box has "+itos(total);
			return false;
		}
		return true;
	}

	// A cell of a prefab's box turned k quarter turns round y about its
	// base cell (a cell's middle is its whole coordinates; Urho3D's +z
	// towards +x, as move_group()'s): x, z from the base
	void Module::turn_cell(int &x, int &z, int k)
	{
		for(int i = 0; i < (k & 3); i++){
			const int nx = z, nz = -x;
			x = nx;
			z = nz;
		}
	}
	// An offset (a member's position) turned likewise
	void Module::turn_offset(double &x, double &z, int k)
	{
		for(int i = 0; i < (k & 3); i++){
			const double nx = z, nz = -x;
			x = nx;
			z = nz;
		}
	}

	// Whether a voxel's param is a shape's facing (terrain.h's shapes:
	// "<material>:<shape>")
	bool Module::is_shape(const ss_ &name)
	{
		const size_t colon = name.rfind(':');
		if(colon == ss_::npos)
			return false;
		for(const world::ShapeDef &d : world::shapes())
			if(name.compare(colon + 1, ss_::npos, d.name) == 0)
				return true;
		return false;
	}

	// [KIT_PREFAB_VOXELS] A box of a scene's voxels ([o, o + n)) as a
	// prefab's voxels, at from `base`; null with why if a cell of it is
	// not loaded or the scene has no voxels. [KIT_PREFAB_ROOT] k: the box
	// is the prefab's, whose copy stands turned k quarter turns about base:
	// the cells read there, a shape's facing turned back
	json::Value Module::read_voxels(main_context::SceneReference ref,
			const int o[3], const int n[3], const int base[3], bool air,
			ss_ &why, size_t *solid, int k)
	{
		json::Value out = json::null();
		bool any = false;
		// [KIT_NO_WORLD] no ground: no voxels, a cell not loaded is air
		bool none = false;
		for(auto &x : m_worlds)
			none = none || (x.second.world_scene == ref && x.second.wp.none());
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			any = true;
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			std::map<std::tuple<ss_, uint32_t, uint32_t>, size_t> index;
			json::Value kinds = json::array(), runs = json::array();
			int64_t last = -1, count = 0;
			size_t not_air = 0;
			for(int y = 0; y < n[1]; y++)
				for(int z = 0; z < n[2]; z++)
					for(int x = 0; x < n[0]; x++){
						int tx = o[0] + x - base[0], tz = o[2] + z - base[2];
						turn_cell(tx, tz, k);
						const pv::Vector3DInt32 q(base[0] + tx, o[1] + y,
								base[2] + tz);
						uint32_t word = 0;
						if(!voxel_id(w, q, word) && !none){
							why = "the cell ("+itos(q.getX())+","+itos(q.getY())+
									","+itos(q.getZ())+")'s section is not loaded";
							return;
						}
						const interface::VoxelDefinition *d =
								reg->get(f.id.get(word));
						// (id 0, a cell no generator wrote, has no name)
						const ss_ name = d && !d->name.block_name.empty() ?
								d->name.block_name : ss_("air");
						uint32_t pm = f.param.bound() ? f.param.get(word) : 0;
						if(k && is_shape(name))
							pm = (pm & 4) | ((pm + 4 - k) & 3);
						const uint32_t tn = f.tint.bound() ? f.tint.get(word) : 0;
						if(name != "air")
							not_air++;
						const auto key = std::make_tuple(name, pm, tn);
						auto it = index.find(key);
						if(it == index.end()){
							if(index.size() >= MAX_PREFAB_KINDS){
								why = "more than "+itos(MAX_PREFAB_KINDS)+
										" kinds of cell";
								return;
							}
							it = index.insert(std::make_pair(key,
									index.size())).first;
							json::Value c = json::array();
							c.append(name);
							c.append((int64_t)pm);
							c.append((int64_t)tn);
							kinds.append(c);
						}
						if((int64_t)it->second == last){
							count++;
							continue;
						}
						if(count){
							runs.append(count);
							runs.append(last);
						}
						last = (int64_t)it->second;
						count = 1;
					}
			if(count){
				runs.append(count);
				runs.append(last);
			}
			out = json::object();
			json::Value at = json::array(), size = json::array();
			for(int k = 0; k < 3; k++){
				at.append((int64_t)(o[k] - base[k]));
				size.append((int64_t)n[k]);
			}
			out.set("at", at);
			out.set("size", size);
			if(air)
				out.set("air", true);
			out.set("kinds", kinds);
			out.set("runs", runs);
			if(solid)
				*solid = not_air;
		});
		if(!any)
			why = "the scene has no voxels";
		if(!why.empty())
			return json::null();
		return out;
	}

	// [KIT_PREFAB_VOXELS] A prefab's voxels written in a scene, its base
	// cell at `base`, turned k quarter turns (a shape's facing too): its
	// air cells skipped unless it has "air"; each cell's old word in nc
	// (an undo's) the first time. Cells not loaded and voxels the scene
	// has not are skipped, counted
	void Module::write_voxels(const json::Value &vox, main_context::SceneReference ref,
			const int base[3], int k, Change &nc, const ss_ &who,
			size_t &written, size_t &missing, size_t &unknown)
	{
		const json::Value &at = vox.get("at"), &size = vox.get("size");
		const json::Value &kinds = vox.get("kinds"), &runs = vox.get("runs");
		const bool air = vox.get("air").is_true();
		int n[3], a[3];
		for(unsigned i = 0; i < 3; i++){
			n[i] = (int)size.at(i).as_number();
			a[i] = (int)at.at(i).as_number();
		}
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			// Each kind's word turned, or -1 (skipped)
			sv_<int64_t> words;
			sv_<bool> is_air;
			for(unsigned i = 0; i < kinds.size(); i++){
				const json::Value &c = kinds.at(i);
				const ss_ name = c.at(0u).as_string();
				interface::VoxelName vn;
				vn.block_name = name;
				const interface::VoxelDefinition *d = reg->get(vn);
				uint32_t pm = (uint32_t)c.at(1u).as_number();
				if(is_shape(name))
					pm = (pm & 4) | ((pm + k) & 3);
				words.push_back(d ? (int64_t)kit::voxel_word(f, d->id, pm,
						(uint32_t)c.at(2u).as_number()) : -1);
				is_air.push_back(name == "air");
			}
			size_t cell = 0;
			for(unsigned r = 0; r < runs.size(); r += 2){
				const size_t count = (size_t)runs.at(r).as_number();
				const size_t kind = (size_t)runs.at(r + 1).as_number();
				for(size_t c = 0; c < count; c++, cell++){
					if(is_air[kind] && !air)
						continue;
					if(words[kind] < 0){
						unknown++;
						continue;
					}
					int x = a[0] + (int)(cell % n[0]);
					int z = a[2] + (int)(cell / n[0] % n[2]);
					const int y = a[1] + (int)(cell / n[0] / n[2]);
					turn_cell(x, z, k);
					const pv::Vector3DInt32 q(base[0] + x, base[1] + y,
							base[2] + z);
					uint32_t old = 0;
					if(!hm_section(w, q) || !voxel_id(w, q, old)){
						missing++;
						continue;
					}
					const uint32_t word = (uint32_t)words[kind] &
							state_mask(f);
					if(old == word)
						continue;
					nc.cells.insert(std::make_pair(std::make_tuple(q.getX(),
							q.getY(), q.getZ()), old));
					set_id(w, q, word);
					mark(w, ref, q, 'k', who);
					written++;
				}
			}
		});
	}

	// [KIT_PREFAB_ROOT] All cells of a box air, terrain too; each cell's old
	// word in nc (an undo's) the first time; cells not loaded skipped, counted
	void Module::clear_voxels(main_context::SceneReference ref, const int o[3],
			const int n[3], Change &nc, const ss_ &who, size_t &cleared,
			size_t &missing)
	{
		voxelworld::access(m_server, ref, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const interface::VoxelFormat &f = reg->get_format();
			interface::VoxelName vn;
			vn.block_name = "air";
			const interface::VoxelDefinition *d = reg->get(vn);
			if(!d)
				return;
			const uint32_t word = (uint32_t)kit::voxel_word(f, d->id, 0, 0) &
					state_mask(f);
			for(int y = 0; y < n[1]; y++)
				for(int z = 0; z < n[2]; z++)
					for(int x = 0; x < n[0]; x++){
						const pv::Vector3DInt32 q(o[0] + x, o[1] + y, o[2] + z);
						uint32_t old = 0;
						if(!hm_section(w, q) || !voxel_id(w, q, old)){
							missing++;
							continue;
						}
						if(old == word)
							continue;
						nc.cells.insert(std::make_pair(std::make_tuple(q.getX(),
								q.getY(), q.getZ()), old));
						set_id(w, q, word);
						mark(w, ref, q, 'k', who);
						cleared++;
					}
		});
	}

	// [KIT_PREFAB_ROOT] The cells a prefab's voxels fill with its base at
	// base, turned k quarter turns: the low corner and the size
	void Module::placed_box(const json::Value &vx, const int base[3], int k,
			int o[3], int n[3])
	{
		int x0 = (int)vx.get("at").at(0u).as_number();
		int z0 = (int)vx.get("at").at(2u).as_number();
		int x1 = x0 + (int)vx.get("size").at(0u).as_number() - 1;
		int z1 = z0 + (int)vx.get("size").at(2u).as_number() - 1;
		turn_cell(x0, z0, k);
		turn_cell(x1, z1, k);
		o[0] = base[0] + std::min(x0, x1);
		o[1] = base[1] + (int)vx.get("at").at(1u).as_number();
		o[2] = base[2] + std::min(z0, z1);
		n[0] = std::abs(x1 - x0) + 1;
		n[1] = (int)vx.get("size").at(1u).as_number();
		n[2] = std::abs(z1 - z0) + 1;
	}

	// [KIT_PREFAB_ROOT] A root's base cell and quarter turns, the world's:
	// false with why where the turn is no multiple of 90 (voxels only turn
	// so) or it has no place
	bool Module::root_frame(const Entity &e, int base[3], int &k, ss_ &why)
	{
		if(!e.has_pos){
			why = "entity "+itos(e.id)+" has no place, so no voxels' box";
			return false;
		}
		double w[3], wy, wp, wr;
		Turn wq;
		world_of(e, w, &wq);
		wq.angles(wy, wp, wr);
		if(std::fmod(wy, 90.0) != 0 || wp != 0 || wr != 0){
			char deg[96];
			snprintf(deg, sizeof deg, wp != 0 || wr != 0 ?
					"yaw %g pitch %g roll %g" : "%g", wy, wp, wr);
			why = "entity "+itos(e.id)+" is turned "+deg+": voxels go "
					"by multiples of 90";
			return false;
		}
		k = ((int)std::floor(wy / 90 + 0.5) % 4 + 4) % 4;
		for(int i = 0; i < 3; i++)
			base[i] = (int)std::floor(w[i] + 0.5);
		return true;
	}

	// The placeable prefabs: Kit's and the app's files, the builders' rows
	void Module::load_prefab_palette()
	{
		std::set<ss_> names;
		for(const ss_ &author : {ss_("kit"), m_author}){
			const ss_ dir = author_path(author);
			if(dir.empty())
				continue;
			for(const auto &n : interface::fs::list_directory(dir)){
				const size_t dot = n.name.rfind(".prefab.json");
				if(!n.is_directory && dot != ss_::npos && dot + 12 ==
						n.name.size())
					names.insert(author+"/"+n.name.substr(0, dot));
			}
		}
		for(const ss_ &k : m_store->list("prefab:"))
			names.insert(k.substr(7));
		ss_ list;
		for(const ss_ &n : names)
			if(prefab(n)){
				m_prefab_palette.insert(n);
				list += (list.empty() ? "" : " ")+n;
			}
		log_i(MODULE, "Prefabs: %s", list.empty() ? "none" : cs(list));
	}

	// Entities as a prefab: members 1... in the order given (a parent
	// before its children), positions from `base` (the world's; [KIT_NESTING]
	// a member under a positioned member keeps its own, its parent's
	// frame's), links and entity parameters among them made the members',
	// others left out
	// Where a group's first member with a place is (base as it was: none)
	void Module::first_place(const sv_<uint64_t> &ids, double base[3])
	{
		for(uint64_t id : ids)
			if(m_entities[id].has_pos){
				world_of(m_entities[id], base);
				return;
			}
	}

	// [KIT_PREFAB_ROOT] frame: what those directly under it keep their own
	// places in, as a member's frame (a root's save); numbers: their ids in
	// the prefab
	json::Value Module::group_prefab(const sv_<uint64_t> &ids, const double base[3],
			uint64_t frame,
			const std::map<uint64_t, int64_t> *numbers)
	{
		std::map<uint64_t, int64_t> local;
		for(size_t i = 0; i < ids.size(); i++)
			local[ids[i]] = (int64_t)i + 1;
		if(numbers)
			local = *numbers;
		auto member = [&](uint64_t id) -> int64_t {
			auto it = local.find(id);
			return it == local.end() ? 0 : it->second;
		};
		json::Value es = json::array();
		for(uint64_t id : ids){
			const Entity &src = m_entities[id];
			json::Value j = json::object();
			j.set("id", member(id));
			j.set("parent", member(src.parent));
			j.set("name", src.name);
			// [KIT_AGENT_VISUALS]
			if(!src.comments.empty())
				j.set("comments", src.comments);
			// [KIT_PREFAB_ROOT] another prefab's copy among them: still one
			if(is_root(src))
				j.set("prefab", src.prefab);
			// [KIT_GENERATORS] a child of a generator among them: still its
			// (a copy's generator's), its overrides kept
			const bool built = !src.built.is_undefined() &&
					member((uint64_t)json::jint(src.built, "by", 0));
			if(built){
				json::Value bt = src.built.deepcopy();
				bt.set("by", member((uint64_t)json::jint(src.built, "by", 0)));
				j.set("built", bt);
			}
			if(src.has_pos){
				const bool framed = (member(src.parent) &&
						m_entities[src.parent].has_pos) ||
						(frame && src.parent == frame);
				double w[3], wy = src.yaw, wp = src.pitch, wr = src.roll;
				if(!framed){
					Turn wq;
					world_of(src, w, &wq);
					wq.angles(wy, wp, wr);
				}
				json::Value pos = json::array();
				for(int k = 0; k < 3; k++)
					pos.append(framed ? src.pos[k] : w[k] - base[k]);
				j.set("pos", pos);
				if(wy != 0)
					j.set("yaw", wy);
				if(wp != 0)
					j.set("pitch", wp);
				if(wr != 0)
					j.set("roll", wr);
			}
			json::Value comps = json::array();
			for(const Instance &in : src.comps){
				json::Value cj = json::object(), ls = json::array();
				cj.set("type", in.type);
				cj.set("version", in.version);
				json::Value params = in.params.deepcopy();
				const json::Value &decl = m_types[in.type].decl.get("params");
				if(decl.is_object())
					for(json::Iterator it(decl); it; ++it)
						if(jstr(*it, "type") == "entity"){
							const json::Value &v = in.params.get(it.key());
							params.set(it.key(), member(v.is_number() &&
									v.as_number() > 0 ? (uint64_t)v.as_number() :
									0));
						}
				cj.set("params", params);
				if(built && !in.overrides.empty()){
					json::Value ov = json::array();
					for(const ss_ &o : in.overrides)
						ov.append(o);
					cj.set("overrides", ov);
				}
				for(const Link &l : in.links){
					if(l.name.empty() && !member(l.to))
						continue;
					json::Value lj = json::object();
					lj.set("output", l.output);
					// [KIT_SCENE_PACKAGES] one by name stays so
					if(l.name.empty())
						lj.set("to", member(l.to));
					else
						lj.set("to_name", l.name);
					lj.set("input", l.input);
					if(l.visible)
						lj.set("visible", true);
					ls.append(lj);
				}
				cj.set("links", ls);
				comps.append(cj);
			}
			j.set("components", comps);
			es.append(j);
		}
		json::Value pf = json::object();
		pf.set("format", "kit_prefab");
		// [KIT_API_1]
		pf.set("kit", (int64_t)interface::aitta::KIT_FORMAT);
		pf.set("api", m_api);
		pf.set("version", (int64_t)1);
		pf.set("entities", es);
		return pf;
	}

	// A prefab's copy as entities' rows, ids from `first` in its order,
	// under `scene` (or their parent among them), positions from `base`,
	// links and entity parameters to the new ids. name: the prefab's (each
	// member remembers it), "" for an entity's copy. turn: quarter turns
	// round y about the base ([KIT_PREFAB_VOXELS]), each member's position
	// and yaw
	// fixed: each member's id given ([KIT_GENERATORS] a rebuild's)
	void Module::instantiate(const json::Value &pf, const ss_ &name, uint64_t scene,
			const double base[3], uint64_t first, sv_<json::Value> &out,
			int turn, const std::map<int64_t, uint64_t> *fixed)
	{
		const json::Value &es = pf.get("entities");
		std::map<int64_t, uint64_t> ids;
		for(unsigned i = 0; i < es.size(); i++)
			ids[json::jint(es.at(i), "id", 0)] = first + i;
		if(fixed)
			ids = *fixed;
		auto map = [&](const json::Value &v) -> int64_t {
			const int64_t l = v.is_number() ? (int64_t)v.as_number() : 0;
			auto it = ids.find(l);
			return it == ids.end() ? 0 : (int64_t)it->second;
		};
		// The new ids of the members with a place
		std::set<int64_t> positioned;
		for(unsigned i = 0; i < es.size(); i++)
			if(pos_ok(es.at(i).get("pos")))
				positioned.insert((int64_t)ids[json::jint(es.at(i), "id", 0)]);
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &m = es.at(i);
			const int64_t lid = json::jint(m, "id", 0);
			json::Value e = json::object();
			e.set("id", (int64_t)ids[lid]);
			const int64_t parent = map(m.get("parent"));
			e.set("parent", parent ? parent : (int64_t)scene);
			e.set("name", jstr(m, "name"));
			// [KIT_AGENT_VISUALS] (a member's follow the prefab's, as its name)
			if(m.get("comments").is_string())
				e.set("comments", m.get("comments"));
			const json::Value &bt = m.get("built");
			if(bt.is_object() && map(bt.get("by"))){
				json::Value b = bt.deepcopy();
				b.set("by", map(bt.get("by")));
				e.set("built", b);
			}
			if(m.get("prefab").is_object())
				e.set("prefab", m.get("prefab").deepcopy());
			// [KIT_NESTING] under a positioned member: its own place in its
			// parent's frame (a turn turns it with its parent)
			if(parent && pos_ok(m.get("pos")) && positioned.count(parent)){
				json::Value pos = json::array();
				for(unsigned k = 0; k < 3; k++)
					pos.append(grid(m.get("pos").at(k).as_number()));
				e.set("pos", pos);
				if(m.get("yaw").is_number())
					e.set("yaw", norm_yaw(m.get("yaw").as_number()));
				row_tilt(e, m);
			} else if(pos_ok(m.get("pos"))){
				json::Value pos = json::array();
				double off[3];
				for(unsigned k = 0; k < 3; k++)
					off[k] = m.get("pos").at(k).as_number();
				turn_offset(off[0], off[2], turn);
				for(unsigned k = 0; k < 3; k++)
					pos.append(grid(base[k] + off[k]));
				e.set("pos", pos);
				const double yaw = (m.get("yaw").is_number() ?
						m.get("yaw").as_number() : 0) + 90.0 * (turn & 3);
				if(m.get("yaw").is_number() || (turn & 3))
					e.set("yaw", norm_yaw(yaw));
				// (a yaw over the angles: the turn is round the world's y)
				row_tilt(e, m);
			}
			json::Value comps = json::array();
			const json::Value &cs_ = m.get("components");
			for(unsigned k = 0; k < cs_.size(); k++){
				const json::Value &c = cs_.at(k);
				const ss_ type = full_type(jstr(c, "type"));
				json::Value cj = json::object(), ls = json::array();
				cj.set("type", type);
				if(file_version(pf, c)) // [KIT_API_1]
					cj.set("version", file_version(pf, c));
				json::Value params = c.get("params").is_object() ?
						c.get("params").deepcopy() : json::object();
				const json::Value &decl = m_types[type].decl.get("params");
				if(decl.is_object())
					for(json::Iterator it(decl); it; ++it)
						if(jstr(*it, "type") == "entity" &&
								!params.get(it.key()).is_undefined())
							params.set(it.key(), map(params.get(it.key())));
				cj.set("params", params);
				if(bt.is_object() && c.get("overrides").is_array())
					cj.set("overrides", c.get("overrides"));
				const json::Value &links = c.get("links");
				for(unsigned l = 0; l < links.size(); l++){
					const int64_t to = map(links.at(l).get("to"));
					const ss_ to_name = jstr(links.at(l), "to_name");
					if(!to && to_name.empty())
						continue;
					json::Value lj = json::object();
					lj.set("output", jstr(links.at(l), "output"));
					if(to_name.empty())
						lj.set("to", to);
					else
						lj.set("to_name", to_name);
					lj.set("input", jstr(links.at(l), "input"));
					if(links.at(l).get("visible").is_boolean() &&
							links.at(l).get("visible").as_boolean())
						lj.set("visible", true);
					ls.append(lj);
				}
				cj.set("links", ls);
				comps.append(cj);
			}
			e.set("components", comps);
			if(!name.empty()){
				json::Value pi = json::object();
				pi.set("of", name);
				pi.set("version", json::jint(pf, "version", 1));
				pi.set("member", lid);
				pi.set("copy", (int64_t)first);
				e.set("prefab", pi);
			}
			out.push_back(e);
		}
	}

	// {"op": "place", "prefab": name, "pos": [x, y, z], "turn": degrees}:
	// a copy of the prefab in the editor's scene: [KIT_PREFAB_ROOT] its root
	// (kit/prefab_copy, a place only if the prefab has a positioned member or
	// voxels; turned, it is what turns), its members its built children, the
	// next ids. [KIT_PREFAB_VOXELS] "clipboard": true instead of a
	// prefab: the builder's copy (a paste, its members no prefab's);
	// turn: a multiple of 90, the copy turned round y about its base
	// (members, their yaws, its voxels and their shapes' facings); its
	// voxels written in on_edit() once the entities are in (m_paste), its
	// base the cell pos is in (a cell's middle its whole coordinates)
	bool Module::place_prefab(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		const bool paste = j.get("clipboard").is_true();
		const ss_ name = paste ? ss_() : jstr(j, "prefab");
		const json::Value *pf = nullptr;
		if(paste){
			auto ci = m_clipboard.find(p.name);
			if(ci == m_clipboard.end()){
				why = "nothing copied (the copy op)";
				return false;
			}
			pf = &ci->second;
		} else {
			pf = prefab(name);
		}
		if(!pf){
			why = "no prefab \""+name.substr(0, 130)+"\"";
			return false;
		}
		const json::Value &tj = j.get("turn");
		if(!tj.is_undefined() && !(tj.is_number() &&
				std::fabs(tj.as_number()) <= 3600 &&
				std::fmod(tj.as_number(), 90.0) == 0)){
			why = "turn: a multiple of 90 degrees";
			return false;
		}
		const int turn = tj.is_number() ?
				(((int)tj.as_number() / 90) % 4 + 4) % 4 : 0;
		// [KIT_FREE_PREFAB] "free": true: its voxels an object, none stamped
		const bool free = !paste && j.get("free").is_true();
		// [KIT_COMPONENT_ORDER] "detached": true: its entities plain ones, as a
		// paste's (the editor's for a stock prefab with no voxels)
		const bool detached = !paste && !free && j.get("detached").is_true();
		const bool vox = pf->get("voxels").is_object();
		if(!pos_ok(j.get("pos"))){
			why = "pos: three numbers within "+itos((int)MAX_COORD);
			return false;
		}
		const uint64_t scene = scene_entity(p.scene);
		if(!scene){
			why = "the editor is in no scene of the composition's";
			return false;
		}
		const size_t n = pf->get("entities").size() + 1;
		if(m_entities.size() + n > MAX_ENTITIES){
			why = "the composition has "+itos(MAX_ENTITIES)+" entities";
			return false;
		}
		double base[3];
		for(unsigned k = 0; k < 3; k++)
			base[k] = vox && !free ?
					std::floor(j.get("pos").at(k).as_number() + 0.5) :
					grid(j.get("pos").at(k).as_number());
		if(vox && !free){
			if(m_host.scenes.find(p.scene) == m_host.scenes.end()){
				why = "not in a scene of the app's";
				return false;
			}
			m_paste.vox = pf->get("voxels");
			for(int k = 0; k < 3; k++)
				m_paste.base[k] = (int)base[k];
			m_paste.turn = turn;
			m_paste.set = true;
		}
		// [KIT_NESTING] "parent": its members under that entity
		// ([KIT_PANEL_PARENT] a panel: a paste of UI elements only; a
		// prefab's copy has a root, which is none)
		uint64_t under = 0;
		bool all_ui = paste;
		const json::Value &ms = pf->get("entities");
		for(unsigned i = 0; all_ui && i < ms.size(); i++){
			if(json::jint(ms.at(i), "parent", 0))
				continue;
			const json::Value &cs_ = ms.at(i).get("components");
			bool ui = false;
			for(unsigned c = 0; c < cs_.size(); c++){
				const Type &t = m_types[full_type(jstr(cs_.at(c), "type"))];
				ui = ui || (t.no_position && t.decl.get("ui").is_object());
			}
			all_ui = ui;
		}
		if(!parent_arg(j, p, under, why, 1, all_ui))
			return false;
		if(!paste && !detached){
			const uint64_t id = m_next_id++;
			json::Value row = json::object(), comps = json::array(),
					comp = json::object(), pi = json::object();
			row.set("id", (int64_t)id);
			row.set("parent", (int64_t)(under ? under : scene));
			row.set("name", name.substr(name.find('/') + 1)+" "+itos(id));
			pi.set("of", name);
			pi.set("version", json::jint(*pf, "version", 1));
			if(vox)
				pi.set("voxels", voxels_version(*pf));
			row.set("prefab", pi);
			if(needs_place(*pf)){
				json::Value pos = json::array();
				for(int k = 0; k < 3; k++)
					pos.append(base[k]);
				row.set("pos", pos);
				if(turn)
					row.set("yaw", (double)(90 * turn));
				if(under)
					localize(row);
			}
			comp.set("type", PREFAB_ROOT);
			if(free){
				json::Value ps = json::object();
				ps.set("mode", "free");
				comp.set("params", ps);
			}
			comps.append(comp);
			// [KIT_AIRSHIPS] what a free copy's root carries
			if(free)
				root_components(*pf, comps);
			row.set("components", comps);
			Entity e;
			if(!entity_from_json(row, e, why))
				return false;
			change.push_back(std::make_pair(id, row));
			ss_ built;
			rebuild(e, *pf, change, built);
			what = "placed prefab "+name+" as "+itos(id)+"..."+
					itos(m_next_id - 1)+(turn ? ", turned "+itos(turn * 90) :
					ss_());
			return true;
		}
		sv_<json::Value> rows;
		instantiate(*pf, "", scene, base, m_next_id, rows, turn);
		for(json::Value &row : rows){
			const bool top = json::jint(row, "parent", 0) == (int64_t)scene;
			if(under && top){
				row.set("parent", (int64_t)under);
				localize(row);
			}
			// Named as a duplicate's are; a detached prefab's top ones as a
			// copy's root is
			const json::Value &cs_ = row.get("components");
			if(detached && top)
				row.set("name", name.substr(name.find('/') + 1)+" "+
						itos(json::jint(row, "id", 0)));
			else if(cs_.size())
				row.set("name", jstr(cs_.at(0), "type")+" "+
						itos(json::jint(row, "id", 0)));
			change.push_back(std::make_pair((uint64_t)json::jint(row, "id", 0),
					row));
		}
		what = ss_(detached ? "placed prefab "+name+" detached" :
				"pasted the copy")+(rows.empty() ? ss_() : " as "+
				itos(m_next_id)+"..."+itos(m_next_id + rows.size() - 1))+
				(turn ? ", turned "+itos(turn * 90) : ss_());
		m_next_id += rows.size();
		return true;
	}

	// [KIT_PREFAB_ROOT] Whether a copy of it has a place: a positioned member,
	// or voxels
	bool Module::needs_place(const json::Value &pf)
	{
		if(pf.get("voxels").is_object())
			return true;
		const json::Value &es = pf.get("entities");
		for(unsigned i = 0; i < es.size(); i++)
			if(!es.at(i).get("pos").is_undefined())
				return true;
		return false;
	}

	// [KIT_PREFAB_VOXELS] {"box": [x0, y0, z0, x1, y1, z1]} (cells, both
	// corners in it) as its low corner and size, MAX_PREFAB_BOX each way
	bool Module::box_arg(const json::Value &j, int o[3], int n[3], ss_ &why)
	{
		const json::Value &b = j.get("box");
		if(!b.is_array() || b.size() != 6){
			why = "box: [x0, y0, z0, x1, y1, z1]";
			return false;
		}
		int c[6];
		for(unsigned i = 0; i < 6; i++){
			const json::Value &v = b.at(i);
			if(!v.is_number() || std::fabs(v.as_number()) > MAX_COORD ||
					v.as_number() != std::floor(v.as_number())){
				why = "box: whole numbers within "+itos((int)MAX_COORD);
				return false;
			}
			c[i] = (int)v.as_number();
		}
		for(int k = 0; k < 3; k++){
			o[k] = std::min(c[k], c[k + 3]);
			n[k] = std::abs(c[k] - c[k + 3]) + 1;
			if(n[k] > MAX_PREFAB_BOX){
				why = "box: "+itos(MAX_PREFAB_BOX)+" cells each way at most";
				return false;
			}
		}
		return true;
	}

	// [KIT_PREFAB_VOXELS] Entities (ids) and a box of voxels (box, air) as
	// an unnamed prefab: its base the box's low corner (else the first
	// entity's position; a cell's corner with voxels), the entities a
	// parent before its children. false with why
	bool Module::group_with_voxels(const json::Value &j, const Peer &p,
			sv_<uint64_t> &group, json::Value &pf, ss_ &why)
	{
		const json::Value &ids = j.get("ids");
		const bool box = !j.get("box").is_undefined();
		if(!ids.is_undefined() && (!ids.is_array() ||
				ids.size() > MAX_PREFAB)){
			why = "ids: at most "+itos(MAX_PREFAB)+" entities";
			return false;
		}
		if(!box && (!ids.is_array() || ids.size() < 1)){
			why = "ids: 1 to "+itos(MAX_PREFAB)+" entities, or a box";
			return false;
		}
		for(unsigned i = 0; ids.is_array() && i < ids.size(); i++){
			json::Value a = json::object();
			a.set("id", ids.at(i));
			Entity *e = entity_arg(a, "id", why);
			if(!e)
				return false;
			if(!e->kind.empty()){
				why = "entity "+itos(e->id)+" is a "+e->kind;
				return false;
			}
			// [KIT_NESTING] with what is under it
			const sv_<uint64_t> sub = group_of(e->id);
			if(sub.empty()){
				why = "entity "+itos(e->id)+" has more than "+
						itos(MAX_PREFAB)+" entities under it";
				return false;
			}
			for(uint64_t x : sub)
				if(std::find(group.begin(), group.end(), x) == group.end())
					group.push_back(x);
		}
		if(group.size() > MAX_PREFAB){
			why = "more than "+itos(MAX_PREFAB)+" entities with those under "
					"them";
			return false;
		}
		std::sort(group.begin(), group.end(), [&](uint64_t a, uint64_t b){
			const int da = depth(a), db = depth(b);
			return da != db ? da < db : a < b;
		});
		int o[3] = {0, 0, 0}, n[3] = {0, 0, 0};
		if(box && !box_arg(j, o, n, why))
			return false;
		if(!j.get("air").is_undefined() && !j.get("air").is_boolean()){
			why = "air: true or false";
			return false;
		}
		double base[3] = {0, 0, 0};
		if(box){
			for(int k = 0; k < 3; k++)
				base[k] = o[k];
		} else {
			first_place(group, base);
		}
		pf = group_prefab(group, base);
		if(box){
			auto si = m_host.scenes.find(p.scene);
			if(si == m_host.scenes.end()){
				why = "not in a scene of the app's";
				return false;
			}
			const int b[3] = {o[0], o[1], o[2]};
			const json::Value v = read_voxels(si->second, o, n, b,
					j.get("air").is_true(), why);
			if(v.is_null())
				return false;
			pf.set("voxels", v);
		}
		if(pf.stringify().size() > MAX_TYPE_SOURCE){
			why = "it is past "+itos(MAX_TYPE_SOURCE)+" bytes as a prefab";
			return false;
		}
		return true;
	}

	// [KIT_PREFAB_VOXELS] {"op": "copy", "ids": [n...], "box": [x0, y0, z0,
	// x1, y1, z1], "air": bool}: the builder's copy (an unnamed prefab,
	// the server's: a paste is a place of it), entities, a box of voxels or
	// both
	void Module::copy_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		sv_<uint64_t> group;
		json::Value pf;
		ss_ why;
		if(!group_with_voxels(j, p, group, pf, why))
			return refuse(why);
		m_clipboard[p.name] = pf;
		const json::Value &v = pf.get("voxels");
		log_i(MODULE, "%s copied %zu entities and %s", cs(p.name),
				group.size(), v.is_object() ? cs("a box of "+
				v.get("size").stringify()+" voxels ("+
				itos(v.get("kinds").size())+" kinds)") : "no voxels");
		send_state(peer);
	}

	// The positional authored entities of `ids` (1 to MAX_PREFAB, none
	// twice), or false with why
	// ([KIT_PANEL_LEFTOVERS] positionless: one with no position too, a
	// player's or a bot's not)
	bool Module::group_arg(const json::Value &j, sv_<uint64_t> &group, ss_ &why,
			bool positionless)
	{
		const json::Value &ids = j.get("ids");
		if(!ids.is_array() || ids.size() < 1 || ids.size() > MAX_PREFAB){
			why = "ids: 1 to "+itos(MAX_PREFAB)+" entities";
			return false;
		}
		for(unsigned i = 0; i < ids.size(); i++){
			json::Value a = json::object();
			a.set("id", ids.at(i));
			Entity *e = entity_arg(a, "id", why);
			if(!e)
				return false;
			if(!e->kind.empty() || (!e->has_pos && !positionless)){
				why = "entity "+itos(e->id)+" has no position to move";
				return false;
			}
			if(std::find(group.begin(), group.end(), e->id) == group.end())
				group.push_back(e->id);
		}
		// [KIT_NESTING] one under another of them goes with it
		const std::set<uint64_t> all(group.begin(), group.end());
		group.erase(std::remove_if(group.begin(), group.end(),
				[&](uint64_t id){
			return under_one_of(id, all);
		}), group.end());
		return true;
	}

	// [KIT_NESTING] Whether an entity is under one of `ids` (at any depth)
	bool Module::under_one_of(uint64_t id, const std::set<uint64_t> &ids)
	{
		auto it = m_entities.find(id);
		for(int d = 0; it != m_entities.end() && d <= MAX_NEST + 2; d++){
			if(ids.count(it->second.parent))
				return true;
			if(it->second.parent == 1)
				break;
			it = m_entities.find(it->second.parent);
		}
		return false;
	}

	// [KIT] stage 4e2: {"op": "move", "ids": [n...], "by": [dx, dy, dz],
	// "turn": degrees, "axis": [x, y, z]}: entities moved together, one edit
	// (an editor's drag of its selection), turned about their middle (the mean
	// of their positions) round a line of the world (y unless axis says) and
	// each by as much. The turn is by, not to: quick presses all count
	bool Module::move_group(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		sv_<uint64_t> group;
		if(!group_arg(j, group, why))
			return false;
		const json::Value &by = j.get("by");
		if(!by.is_undefined() && !pos_ok(by)){
			why = "by: three numbers within "+itos((int)MAX_COORD);
			return false;
		}
		const json::Value &turn = j.get("turn");
		if(!turn.is_undefined() && (!turn.is_number() ||
				!std::isfinite(turn.as_number()))){
			why = "turn: a number of degrees";
			return false;
		}
		double axis[3] = {0, 1, 0};
		const json::Value &ax = j.get("axis");
		if(!ax.is_undefined()){
			double l = 0;
			if(pos_ok(ax))
				for(unsigned k = 0; k < 3; k++){
					axis[k] = ax.at(k).as_number();
					l += axis[k] * axis[k];
				}
			if(l < 1e-9){
				why = "axis: three numbers, not all 0";
				return false;
			}
			for(int k = 0; k < 3; k++)
				axis[k] /= std::sqrt(l);
		}
		double d[3] = {0, 0, 0}, mid[3] = {0, 0, 0};
		for(unsigned k = 0; by.is_array() && k < 3; k++)
			d[k] = by.at(k).as_number();
		// [KIT_NESTING] in the world (what is under them goes with them)
		struct At { double w[3]; Turn q; };
		sm_<uint64_t, At> at;
		for(uint64_t id : group){
			At &w = at[id];
			world_of(m_entities[id], w.w, &w.q);
			for(int k = 0; k < 3; k++)
				mid[k] += w.w[k] / group.size();
		}
		const double a = turn.is_number() ? turn.as_number() : 0;
		const Turn tq = Turn::around(axis, a);
		const bool only_turn = group.size() == 1 && d[0] == 0 && d[1] == 0 &&
				d[2] == 0;
		for(uint64_t id : group){
			const Entity &e = m_entities[id];
			const At &w = at[id];
			double np[3] = {w.w[0] - mid[0], w.w[1] - mid[1], w.w[2] - mid[2]};
			tq.apply(np);
			for(int k = 0; k < 3; k++)
				np[k] += mid[k] + d[k];
			for(int k = 0; k < 3; k++)
				if(std::fabs(np[k]) > MAX_COORD){
					why = "entity "+itos(id)+" would go past "+
							itos((int)MAX_COORD);
					return false;
				}
			json::Value after = entity_json(e), pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append(grid(np[k]));
			after.set("pos", pos);
			row_turn(after, tq * w.q);
			localize(after);
			if(a == 0)
				row_turn(after, e.yaw, e.pitch, e.roll);
			// One turning where it is stays where it is in its frame (off the
			// world's grid under a turned parent)
			if(only_turn){
				json::Value own = json::array();
				for(int k = 0; k < 3; k++)
					own.append(e.pos[k]);
				after.set("pos", own);
			}
			change.push_back(std::make_pair(id, after));
		}
		ss_ list;
		for(uint64_t id : group)
			list += (list.empty() ? "" : " ")+itos(id);
		json::Value bv = json::array();
		for(int k = 0; k < 3; k++)
			bv.append(d[k]);
		what = "moved "+list+" by "+bv.stringify()+(a != 0 ? ", turned "+
				json::Value(a).stringify() : ss_());
		return true;
	}

	// [KIT] stage 4e2: {"op": "duplicate", "ids": [n...], "by": [dx, dy,
	// dz]}: a copy of the entities that far off, their links and entity
	// parameters among them made the copies' (a prefab copy's copy is a
	// plain one); [KIT_PANEL_LEFTOVERS] one with no position (a panel)
	// too, its copy under the same parent
	bool Module::duplicate(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		sv_<uint64_t> tops;
		if(!group_arg(j, tops, why, true))
			return false;
		// [KIT_NESTING] each with what is under it, the copy beside it
		// (under its parent)
		std::sort(tops.begin(), tops.end());
		sv_<uint64_t> group;
		for(uint64_t id : tops)
			for(uint64_t x : group_of(id, MAX_ENTITIES))
				group.push_back(x);
		if(group.size() > MAX_PREFAB){
			why = "more than "+itos(MAX_PREFAB)+" entities with those under "
					"them";
			return false;
		}
		const json::Value &by = j.get("by");
		if(!pos_ok(by)){
			why = "by: three numbers within "+itos((int)MAX_COORD);
			return false;
		}
		if(m_entities.size() + group.size() > MAX_ENTITIES){
			why = "the composition has "+itos(MAX_ENTITIES)+" entities";
			return false;
		}
		const uint64_t scene = scene_entity(p.scene);
		if(!scene){
			why = "the editor is in no scene of the composition's";
			return false;
		}
		const Entity &first = m_entities[group[0]];
		double base[3];
		world_of(first, base);
		const json::Value pf = group_prefab(group, base);
		for(int k = 0; k < 3; k++)
			base[k] += by.at(k).as_number();
		sv_<json::Value> rows;
		instantiate(pf, "", scene, base, m_next_id, rows);
		for(size_t i = 0; i < rows.size(); i++){
			json::Value &row = rows[i];
			const uint64_t src_parent = m_entities[group[i]].parent;
			if(std::find(tops.begin(), tops.end(), group[i]) != tops.end() &&
					src_parent != scene){
				row.set("parent", (int64_t)src_parent);
				localize(row);
			}
			// Named as a placed one is
			const json::Value &cs_ = row.get("components");
			if(cs_.size())
				row.set("name", jstr(cs_.at(0), "type")+" "+
						itos(json::jint(row, "id", 0)));
			change.push_back(std::make_pair((uint64_t)json::jint(row, "id", 0),
					row));
		}
		what = "duplicated "+itos(group.size())+" as "+itos(m_next_id)+"..."+
				itos(m_next_id + rows.size() - 1);
		m_next_id += rows.size();
		return true;
	}

	// How deep an entity is under the root
	int Module::depth(uint64_t id)
	{
		int d = 0;
		for(auto it = m_entities.find(id); it != m_entities.end() && d < 64 &&
				it->second.parent && it->first != 1; d++)
			it = m_entities.find(it->second.parent);
		return d;
	}

	// [KIT_PREFAB_ROOT] The name a builder's prefabs are under: "" if none may
	// be, "kit" being Kit's
	ss_ Module::prefab_author(const Peer &p)
	{
		ss_ author = author_of(p).substr(0, 64);
		for(char &c : author)
			if(!isalnum((unsigned char)c))
				c = '_';
		return author == "kit" ? ss_() : author;
	}

	// [KIT_PREFAB_ROOT] An edit's root of a placed prefab
	Entity* Module::root_arg(const json::Value &j, const char *key, ss_ &why)
	{
		Entity *e = entity_arg(j, key, why);
		if(e && !is_root(*e)){
			why = "entity "+itos(e->id)+" is not a placed prefab's root";
			return nullptr;
		}
		return e;
	}

	// {"op": "save_prefab", "ids": [n...], "name": n}: those entities a
	// prefab "<the builder's name>/<n>" (a new version of it if it is
	// there), in the save, placeable from then on; those entities stay as
	// they are. [KIT_PREFAB_ROOT] {"op": "save_prefab", "root": id}: the
	// new version of that copy's prefab, of what is under it (by its own
	// member numbers, new ones next, in its frame) and, if the prefab has
	// voxels or "box" names one (the world's), that box as it stands, turned
	// back to the prefab's frame ("air" as given, else as it was); it is then
	// what the prefab says, overrides and moves no more. Whichever: every copy
	// follows (rebuilds()). A prefab that was deleted comes back so.
	bool Module::save_prefab(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why)
	{
		const ss_ author = prefab_author(p);
		if(author.empty()){
			why = "a builder's prefabs are under their name, and it is \""+
					p.name.substr(0, 64)+"\"";
			return false;
		}
		Entity *root = nullptr;
		ss_ short_name = jstr(j, "name");
		if(!j.get("root").is_undefined()){
			root = root_arg(j, "root", why);
			if(!root)
				return false;
			// [KIT_PREFAB_BENCH] not of a box its voxels are not in yet
			if(active_session() && active_session()->stamp.is_object()){
				why = "its voxels are still being laid out here: try again in a moment";
				return false;
			}
			const ss_ of = jstr(root->prefab, "of");
			if(of.compare(0, author.size() + 1, author+"/") != 0){
				why = of+" is "+(of.compare(0, 4, "kit/") == 0 ? ss_("Kit's") :
						"not yours")+": Make prefab makes one of your own of it";
				return false;
			}
			short_name = of.substr(author.size() + 1);
		}
		if(!name_ok(short_name)){
			why = "name: letters, digits and _";
			return false;
		}
		const ss_ name = author+"/"+short_name;
		m_bad_prefabs.erase(name);
		const json::Value *old = prefab(name);
		if(old && !jstr(*old, "package").empty()){
			why = name+" is the package "+jstr(*old, "package")+"'s";
			return false;
		}
		sv_<uint64_t> group;
		json::Value pf;
		if(root){
			group = group_of(root->id);
			if(group.empty()){
				why = "more than "+itos(MAX_PREFAB)+" entities under it";
				return false;
			}
			group.erase(group.begin());
			std::sort(group.begin(), group.end(), [&](uint64_t a, uint64_t b){
				const int da = depth(a), db = depth(b);
				return da != db ? da < db : a < b;
			});
			// Its members' numbers kept (what other copies know them by); a
			// new one's past any there was, or else the lowest free
			std::map<uint64_t, int64_t> numbers;
			std::set<int64_t> used;
			int64_t next = 1;
			for(uint64_t id : group){
				const json::Value &bt = m_entities[id].built;
				if((uint64_t)json::jint(bt, "by", 0) != root->id)
					continue;
				numbers[id] = json::jint(bt, "member", 0);
				used.insert(numbers[id]);
				next = std::max(next, numbers[id] + 1);
			}
			const json::Value empty = json::array();
			const json::Value &was = old ? old->get("entities") : empty;
			for(unsigned i = 0; i < was.size(); i++)
				next = std::max(next, json::jint(was.at(i), "id", 0) + 1);
			for(uint64_t id : group){
				if(numbers.count(id))
					continue;
				if(next > (int64_t)MAX_PREFAB)
					next = 1;
				while(used.count(next))
					next++;
				numbers[id] = next;
				used.insert(next++);
			}
			const double zero[3] = {0, 0, 0};
			pf = group_prefab(group, zero, root->id, &numbers);
			// [KIT_FREE_PREFAB] a free one has no voxels in the world to read:
			// the prefab's stay as they are
			const bool free = is_free(*root);
			const bool box = !free && !j.get("box").is_undefined();
			const json::Value none;
			const json::Value &ov = old ? old->get("voxels") : none;
			if(free && ov.is_object()){
				pf.set("voxels", ov);
			} else if(!free && (box || ov.is_object())){
				int base[3], k = 0, o[3], n[3];
				if(!root_frame(*root, base, k, why))
					return false;
				if(box){
					int wo[3], wn[3];
					if(!box_arg(j, wo, wn, why))
						return false;
					// Its corners in the prefab's frame
					int x0 = wo[0] - base[0], z0 = wo[2] - base[2];
					int x1 = x0 + wn[0] - 1, z1 = z0 + wn[2] - 1;
					turn_cell(x0, z0, 4 - k);
					turn_cell(x1, z1, 4 - k);
					o[0] = base[0] + std::min(x0, x1);
					o[1] = wo[1];
					o[2] = base[2] + std::min(z0, z1);
					n[0] = std::abs(x1 - x0) + 1;
					n[1] = wn[1];
					n[2] = std::abs(z1 - z0) + 1;
				} else {
					placed_box(ov, base, 0, o, n);
				}
				auto si = m_host.scenes.find(p.scene);
				if(si == m_host.scenes.end()){
					why = "not in a scene of the app's";
					return false;
				}
				const bool air = j.get("air").is_undefined() ?
						ov.get("air").is_true() : j.get("air").is_true();
				const json::Value v = read_voxels(si->second, o, n, base, air, why,
						nullptr, k);
				if(v.is_null())
					return false;
				pf.set("voxels", v);
			}
			if(pf.stringify().size() > MAX_TYPE_SOURCE){
				why = "it is past "+itos(MAX_TYPE_SOURCE)+" bytes as a prefab";
				return false;
			}
		// [KIT_PREFAB_VOXELS] "box" (and "air"): a box of voxels in it too;
		// "clipboard": true: the builder's copy named
		} else if(j.get("clipboard").is_true()){
			auto ci = m_clipboard.find(p.name);
			if(ci == m_clipboard.end()){
				why = "nothing copied (the copy op)";
				return false;
			}
			pf = ci->second.deepcopy();
			if(!j.get("air").is_undefined() && pf.get("voxels").is_object()){
				json::Value v = pf.get("voxels").deepcopy();
				v.set("air", j.get("air").is_true());
				pf.set("voxels", v);
			}
		} else if(!group_with_voxels(j, p, group, pf, why)){
			return false;
		}
		const int64_t version = old ? json::jint(*old, "version", 1) + 1 :
				root ? json::jint(root->prefab, "version", 0) + 1 : 1;
		pf.set("author", author);
		pf.set("name", short_name);
		pf.set("version", version);
		if(pf.get("voxels").is_object())
			pf.set("voxels_version", old && old->get("voxels").stringify() ==
					pf.get("voxels").stringify() ? voxels_version(*old) : version);
		if(old && old->get("published").is_true())
			pf.set("published", true);
		// [KIT_API_1] the old row's keys a newer Kit wrote
		if(old)
			put_rest(pf, rest_of(*old, {"format", "kit", "api", "author", "name",
					"group", "version", "entities", "root", "voxels",
					"voxels_version", "published"}));
		if(!check_prefab(pf, why))
			return false;
		// The copies that will follow, at their most
		size_t follow = 0;
		for(auto &x : m_entities)
			if(authored(x.second) && is_root(x.second) &&
					jstr(x.second.prefab, "of") == name)
				follow++;
		if(m_entities.size() + follow * pf.get("entities").size() >
				MAX_ENTITIES){
			why = "its "+itos(follow)+" copies would take the composition past "+
					itos(MAX_ENTITIES)+" entities";
			return false;
		}
		m_store->set("prefab:"+name, pf.stringify());
		m_prefabs[name] = pf;
		m_prefab_palette.insert(name);
		// [KIT_BROADCAST_SESSION] builders in every session see it in their
		// palette
		each_session([&]{
			for(auto &o : m_peers)
				if(o.second.editing)
					send_state(o.first);
		});
		// [KIT_TOOLS_2] an item type's look may be it
		for(auto &it : m_item_types)
			if(jstr(it.second, "look") == name){
				send_item_types(-1);
				break;
			}
		// [KIT_PREFAB_ROOT] The copy saved: what it is is what the prefab says
		if(root){
			std::set<uint64_t> in_group(group.begin(), group.end());
			const json::Value &ms = pf.get("entities");
			for(size_t i = 0; i < group.size(); i++){
				Entity copy = m_entities[group[i]];
				if(in_group.count((uint64_t)json::jint(copy.built, "by", 0)))
					continue;
				json::Value bt = json::object();
				bt.set("by", (int64_t)root->id);
				bt.set("member", json::jint(ms.at((unsigned)i), "id", 0));
				copy.built = bt;
				for(Instance &in : copy.comps)
					in.overrides.clear();
				change.push_back(std::make_pair(copy.id, entity_json(copy)));
			}
			Entity r = *root;
			r.prefab = root->prefab.deepcopy();
			r.prefab.set("of", name);
			r.prefab.set("version", version);
			if(pf.get("voxels").is_object())
				r.prefab.set("voxels", voxels_version(pf));
			change.push_back(std::make_pair(r.id, entity_json(r)));
		}
		m_follow = name;
		m_follow_source = root ? root->id : 0;
		if(active_session() && active_session()->bench)
			m_bench_saved = name;
		const json::Value &vx = pf.get("voxels");
		what = "saved prefab "+name+" version "+itos(version)+" of "+
				itos(pf.get("entities").size())+" entities"+(vx.is_object() ?
				" and a box of "+vx.get("size").stringify()+" voxels"+
				(vx.get("air").is_true() ? " (air replaces)" : "") : ss_());
		return true;
	}

	// [KIT_PREFAB_ROOT] {"op": "stamp", "id": root, "clear": bool, "from":
	// [x, y, z, yaw] (the world's), "merge": bool}: the prefab's voxels written
	// at the root's place and turn. clear: all cells of a box emptied first,
	// terrain too: the box at `from` (a move's, where it was), else the one it
	// is stamped in. merge: one undo with the root's move just before. Its
	// voxels are this version's on the root from then on
	bool Module::stamp(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = root_arg(j, "id", why);
		if(!e)
			return false;
		const ss_ of = jstr(e->prefab, "of");
		const json::Value *pf = prefab(of);
		if(!pf){
			why = "the prefab "+of+" is gone: nothing to stamp";
			return false;
		}
		const json::Value &vx = pf->get("voxels");
		if(!vx.is_object()){
			why = "the prefab "+of+" has no voxels";
			return false;
		}
		// [KIT_FREE_PREFAB] "only_clear": what a switch to free leaves, its
		// box emptied and nothing stamped; else a free one has no stamp
		const bool only_clear = j.get("only_clear").is_true();
		if(is_free(*e) && !only_clear){
			why = "entity "+itos(e->id)+" is a free object: nothing to stamp";
			return false;
		}
		ss_ scene;
		scene_of(*e, &scene);
		if(scene != p.scene || !m_host.scenes.count(p.scene)){
			why = "entity "+itos(e->id)+" is in another scene";
			return false;
		}
		int base[3], k = 0;
		if(!root_frame(*e, base, k, why))
			return false;
		m_paste.vox = vx;
		for(int i = 0; i < 3; i++)
			m_paste.base[i] = base[i];
		m_paste.turn = k;
		m_paste.set = true;
		m_paste.merge = j.get("merge").is_true();
		m_paste.clear = j.get("clear").is_true() || only_clear;
		m_paste.only_clear = only_clear;
		if(m_paste.clear){
			int cb[3] = {base[0], base[1], base[2]}, ck = k;
			const json::Value &from = j.get("from");
			if(!from.is_undefined()){
				if(!from.is_array() || from.size() != 4){
					why = "from: [x, y, z, yaw]";
					return false;
				}
				for(unsigned i = 0; i < 4; i++)
					if(!from.at(i).is_number() ||
							!std::isfinite(from.at(i).as_number()) ||
							std::fabs(from.at(i).as_number()) > MAX_COORD){
						why = "from: [x, y, z, yaw]";
						return false;
					}
				const double fy = from.at(3u).as_number();
				if(std::fmod(fy, 90.0) != 0){
					why = "from: a yaw of a multiple of 90";
					return false;
				}
				for(unsigned i = 0; i < 3; i++)
					cb[i] = (int)std::floor(from.at(i).as_number() + 0.5);
				ck = (((int)fy / 90) % 4 + 4) % 4;
			}
			placed_box(vx, cb, ck, m_paste.clear_at, m_paste.clear_size);
		}
		Entity copy = *e;
		copy.prefab = e->prefab.deepcopy();
		if(!only_clear)
			copy.prefab.set("voxels", voxels_version(*pf));
		change.push_back(std::make_pair(e->id, entity_json(copy)));
		what = (only_clear ? "cleared the stamp of " : "stamped ")+of+" on "+
				itos(e->id);
		return true;
	}

	// [KIT_PREFAB_ROOT] {"op": "prefab_detach", "id": root}: the root gone,
	// what is under it plain entities under its parent, where they are; the
	// voxels stay. (Links to the root: it has no inputs.)
	bool Module::detach_prefab(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = root_arg(j, "id", why);
		if(!e)
			return false;
		const uint64_t id = e->id, up = e->parent;
		const ss_ of = jstr(e->prefab, "of");
		size_t n = 0;
		for(auto &x : m_entities){
			if(!authored(x.second) || x.first == id)
				continue;
			const bool under = x.second.parent == id;
			const bool by = (uint64_t)json::jint(x.second.built, "by", 0) == id;
			if(!under && !by)
				continue;
			Entity copy = x.second;
			if(by){
				copy.built = json::Value();
				for(Instance &in : copy.comps)
					in.overrides.clear();
				n++;
			}
			json::Value row = entity_json(copy);
			if(under){
				row = world_row(copy);
				row.set("parent", (int64_t)up);
				localize(row);
			}
			change.push_back(std::make_pair(x.first, row));
		}
		change.push_back(std::make_pair(id, json::null()));
		what = "detached "+itos(n)+" entities from the copy "+itos(id)+" of "+of;
		return true;
	}

	// [KIT_PREFAB_ROOT] {"op": "prefab_reset", "id", "comp", "param"}: a copy's
	// member's parameter the prefab's again, no longer its own
	bool Module::reset_param(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = nullptr;
		Instance *in = instance_arg(j, e, why);
		if(!in)
			return false;
		const uint64_t by = (uint64_t)json::jint(e->built, "by", 0);
		// [KIT_SYMMETRY] a copy's: commit() gives it its source's again
		if(copy_by(*e)){
			const ss_ param = jstr(j, "param");
			if(!in->overrides.count(param)){
				why = "its "+param.substr(0, 64)+" is not its own";
				return false;
			}
			const json::Value row = entity_json(*e).deepcopy();
			json::Value cs_ = row.get("components");
			json::Value cj = cs_.at((unsigned)(in - &e->comps[0]));
			json::Value ov = json::array();
			for(const ss_ &o : in->overrides)
				if(o != param)
					ov.append(o);
			cj.set("overrides", ov);
			cs_.set_at((unsigned)(in - &e->comps[0]), cj);
			json::Value out = row;
			out.set("components", cs_);
			change.push_back(std::make_pair(e->id, out));
			what = "entity "+itos(e->id)+"'s "+param+" is its source's again";
			return true;
		}
		auto ri = m_entities.find(by);
		if(ri == m_entities.end() || !is_root(ri->second)){
			why = "entity "+itos(e->id)+" is not a prefab's member";
			return false;
		}
		const ss_ param = jstr(j, "param"), of = jstr(ri->second.prefab, "of");
		if(!in->overrides.count(param)){
			why = "its "+param.substr(0, 64)+" is not its own";
			return false;
		}
		const json::Value *pf = prefab(of);
		if(!pf){
			why = "the prefab "+of+" is gone: nothing to reset to";
			return false;
		}
		const size_t ci = in - &e->comps[0];
		const json::Value &ms = pf->get("entities");
		const int64_t lid = json::jint(e->built, "member", 0);
		json::Value decl = m_types[in->type].decl.get("params").get(param);
		json::Value v = decl.get("default");
		bool member = false;
		for(unsigned i = 0; i < ms.size(); i++){
			if(json::jint(ms.at(i), "id", 0) != lid)
				continue;
			const json::Value &cs_ = ms.at(i).get("components");
			if(ci < cs_.size() && full_type(jstr(cs_.at((unsigned)ci), "type")) ==
					in->type){
				member = true;
				const json::Value &pv = cs_.at((unsigned)ci).get("params").
						get(param);
				if(!pv.is_undefined())
					v = pv;
			}
		}
		if(!member){
			why = "the prefab "+of+" has no such member now";
			return false;
		}
		// An entity's: the member's number made this copy's
		if(jstr(decl, "type") == "entity"){
			int64_t to = 0;
			for(auto &x : m_entities)
				if((uint64_t)json::jint(x.second.built, "by", 0) == by &&
						v.is_number() && json::jint(x.second.built, "member", 0) ==
						(int64_t)v.as_number())
					to = (int64_t)x.first;
			v = json::Value(to);
		}
		const ss_ bad = check_param(decl, v);
		if(!bad.empty()){
			why = "the prefab's "+param+" is "+bad;
			return false;
		}
		Entity copy = *e;
		copy.comps[ci].params = in->params.deepcopy();
		copy.comps[ci].params.set(param, v);
		copy.comps[ci].overrides.erase(param);
		change.push_back(std::make_pair(e->id, entity_json(copy)));
		what = "reset "+itos(e->id)+"'s "+in->type+" "+param+" to the prefab's "+
				v.stringify();
		return true;
	}

	// [KIT_PREFAB_ROOT] A row of an entity or a prefab's member: what it names
	// of prefab `from` by `to`. Whether it named it
	bool Module::row_prefab_renamed(json::Value &row, const ss_ &from, const ss_ &to)
	{
		bool any = false;
		if(jstr(row.get("prefab"), "of") == from){
			json::Value pi = row.get("prefab").deepcopy();
			pi.set("of", to);
			row.set("prefab", pi);
			any = true;
		}
		const json::Value &cs0 = row.get("components");
		if(!cs0.is_array())
			return any;
		json::Value cs_ = cs0.deepcopy();
		bool in_params = false;
		for(unsigned c = 0; c < cs_.size(); c++){
			json::Value cj = cs_.at(c), ps = cj.get("params");
			auto t = m_types.find(full_type(jstr(cj, "type")));
			if(!ps.is_object() || t == m_types.end())
				continue;
			const json::Value &decl = t->second.decl.get("params");
			for(json::Iterator it(decl); decl.is_object() && it; ++it)
				if(jstr(*it, "type") == "prefab" && jstr(ps, it.key().c_str()) == from){
					ps.set(it.key(), to);
					in_params = true;
				}
			cj.set("params", ps);
			cs_.set_at(c, cj);
		}
		if(in_params)
			row.set("components", cs_);
		return any || in_params;
	}

	// [KIT_PREFAB_ROOT] What in a prefab or an entity's parameters names a
	// prefab, for a refusal; "" none
	ss_ Module::prefab_named_by(const ss_ &name)
	{
		for(const ss_ &k : m_store->list("prefab:")){
			if(k.substr(7) == name)
				continue;
			const json::Value *pf = prefab(k.substr(7));
			const json::Value empty = json::array();
			const json::Value &es = pf ? pf->get("entities") : empty;
			for(unsigned i = 0; i < es.size(); i++){
				json::Value row = es.at(i).deepcopy();
				row.del_key("prefab");
				if(row_prefab_renamed(row, name, name))
					return "the prefab "+k.substr(7);
			}
		}
		ss_ by;
		each_session([&]{
			for(auto &x : m_entities){
				if(!by.empty() || !authored(x.second))
					continue;
				json::Value row = entity_json(x.second);
				row.del_key("prefab");
				if(row_prefab_renamed(row, name, name))
					by = "entity "+itos(x.first);
			}
		});
		return by;
	}

	// [KIT_PREFAB_ROOT] A prefab that this builder may rename or delete, with
	// why not: their own, of a row, no package's
	const json::Value* Module::own_prefab(const Peer &p, const ss_ &name, ss_ &why)
	{
		const json::Value *pf = prefab(name);
		const ss_ author = prefab_author(p);
		ss_ row;
		if(!pf)
			why = "no prefab \""+name.substr(0, 130)+"\"";
		else if(!jstr(*pf, "package").empty())
			why = name+" is the package "+jstr(*pf, "package")+"'s";
		else if(name.compare(0, 4, "kit/") == 0)
			why = name+" is Kit's";
		else if(author.empty() || name.compare(0, author.size() + 1,
				author+"/") != 0 || !m_store->get("prefab:"+name, row))
			why = name+" is not yours";
		return why.empty() ? pf : nullptr;
	}

	// {"op": "prefab_rename", "name": "<author>/<n>", "to": m}: the prefab
	// under the other name, and what names it: its copies in every session,
	// their undo, other prefabs, parameters and item types' looks. Refused if
	// it went into a package (others' copies know it by its name)
	void Module::rename_prefab(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ name = jstr(j, "name"), to = jstr(j, "to");
		ss_ why;
		const json::Value *pf = own_prefab(p, name, why);
		if(!pf)
			return refuse(why);
		if(pf->get("published").is_true())
			return refuse(name+" is published in a package: its name stays");
		if(!name_ok(to))
			return refuse("to: letters, digits and _");
		const ss_ new_name = prefab_author(p)+"/"+to;
		m_bad_prefabs.erase(new_name);
		if(prefab(new_name))
			return refuse("there is a prefab "+new_name+" already");
		json::Value row = pf->deepcopy();
		row.set("name", to);
		m_store->remove("prefab:"+name);
		m_store->set("prefab:"+new_name, row.stringify());
		m_prefabs.erase(name);
		m_prefabs[new_name] = row;
		m_prefab_palette.erase(name);
		m_prefab_palette.insert(new_name);
		for(const ss_ &k : m_store->list("prefab:")){
			const json::Value *other = prefab(k.substr(7));
			if(!other)
				continue;
			json::Value o = other->deepcopy(), es = o.get("entities");
			bool any = false;
			for(unsigned i = 0; es.is_array() && i < es.size(); i++){
				json::Value m = es.at(i);
				if(row_prefab_renamed(m, name, new_name)){
					es.set_at(i, m);
					any = true;
				}
			}
			if(any){
				o.set("entities", es);
				m_store->set(k, o.stringify());
				m_prefabs[k.substr(7)] = o;
			}
		}
		size_t copies = 0;
		const ss_ short_old = name.substr(name.find('/') + 1);
		each_session([&]{
			sv_<std::pair<uint64_t, json::Value>> change;
			for(auto &x : m_entities){
				if(!authored(x.second))
					continue;
				json::Value r = entity_json(x.second);
				if(!row_prefab_renamed(r, name, new_name))
					continue;
				if(is_root(x.second)){
					copies++;
					// One still named as it was placed
					if(x.second.name == short_old+" "+itos(x.first))
						r.set("name", to+" "+itos(x.first));
				}
				change.push_back(std::make_pair(x.first, r));
			}
			if(!change.empty())
				commit(change, nullptr);
			for(auto &u : m_undo)
				for(Change &c : u.second)
					for(auto &b : c.before)
						if(b.second.is_object())
							row_prefab_renamed(b.second, name, new_name);
		});
		bool looks = false;
		for(auto &it : m_item_types)
			if(jstr(it.second, "look") == name){
				it.second.set("look", new_name);
				m_store->set("item:"+it.first, it.second.stringify());
				looks = true;
			}
		if(looks)
			send_item_types(-1);
		log_i(MODULE, "%s renamed the prefab %s to %s (%zu copies)", cs(p.name),
				cs(name), cs(new_name), copies);
		each_session([&]{
			sync_free_objects();
			for(auto &o : m_peers)
				if(o.second.editing)
					send_state(o.first);
		});
	}

	// {"op": "prefab_delete", "name": "<author>/<n>"}: the prefab gone. Copies
	// placed stay as they are, their "of" naming nothing: they follow nothing,
	// and a Save to prefab on one makes it again. What must find it (an item's
	// look, a parameter, another prefab's parameter) refuses it
	void Module::delete_prefab(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ name = jstr(j, "name");
		ss_ why;
		if(!own_prefab(p, name, why))
			return refuse(why);
		for(auto &it : m_item_types)
			if(jstr(it.second, "look") == name)
				return refuse(name+" is the look of the item "+it.first);
		const ss_ by = prefab_named_by(name);
		if(!by.empty())
			return refuse(by+" names "+name+" in a parameter");
		m_store->remove("prefab:"+name);
		m_prefabs.erase(name);
		m_prefab_palette.erase(name);
		m_bad_prefabs.erase(name);
		log_i(MODULE, "%s deleted the prefab %s", cs(p.name), cs(name));
		each_session([&]{
			sync_free_objects();
			for(auto &o : m_peers)
				if(o.second.editing)
					send_state(o.first);
		});
	}

	bool Module::is_generator(const Entity &e)
	{
		for(const Instance &in : e.comps)
			if(m_types[in.type].handlers.count("on_build"))
				return true;
		return false;
	}

	// The composition's generators (an authored entity with an on_build
	// type, not a copy's): {id, name, type, scene, children (built by it
	// now), comp (its index), building (a build under way), last: {time,
	// by, ok, children, kept, gone, ms, why | log, live}}
	json::Value Module::generators_json(const ss_ &only_scene)
	{
		json::Value out = json::array();
		std::map<uint64_t, size_t> kids;
		for(auto &x : m_entities)
			if(const int64_t by = json::jint(x.second.built, "by", 0))
				kids[(uint64_t)by]++;
		for(auto &x : m_entities){
			const Entity &e = x.second;
			ss_ sn;
			scene_of(e, &sn);
			if(!authored(e) || !is_generator(e) || copy_by(e) ||
					(only_scene != "*" && sn != only_scene))
				continue;
			json::Value g = json::object();
			g.set("id", (int64_t)e.id);
			g.set("name", e.name);
			for(size_t i = 0; i < e.comps.size(); i++)
				if(m_types[e.comps[i].type].handlers.count("on_build")){
					g.set("type", e.comps[i].type);
					g.set("comp", (int64_t)i);
					break;
				}
			g.set("scene", sn);
			g.set("children", (int64_t)kids[e.id]);
			// [KIT_BUILD_SLICED] its build under way (its children the last's)
			if(building(e.id))
				g.set("building", true);
			auto ri = m_gen_runs.find(e.id);
			if(ri != m_gen_runs.end()){
				const GenRun &r = ri->second;
				json::Value l = json::object();
				l.set("time", utc_text(r.t));
				l.set("by", r.by);
				l.set("ok", r.ok);
				if(r.ok){
					l.set("children", (int64_t)r.children);
					l.set("kept", (int64_t)r.kept);
					l.set("gone", (int64_t)r.gone);
				} else {
					l.set("why", r.why);
				}
				l.set("ms", (int64_t)(r.us / 1000));
				if(r.log.size())
					l.set("log", r.log);
				if(r.live)
					l.set("live", true);
				g.set("last", l);
			}
			out.append(g);
		}
		return out;
	}

	// A generator's build, run as the entity is after an edit (it may be
	// a new one, not in the tree yet): its children as a prefab's members
	// (their positions its frame's), checked as a prefab's, MAX_BUILT at
	// most, no generators, root, World or environment types among them;
	// metered as a handler's run
	bool Module::build_of(const Entity &e, size_t comp, json::Value &pf, ss_ &why,
			int64_t *spent_out)
	{
		Run r;
		r.entity = e.id;
		r.comp = comp;
		r.handler = "on_build";
		ss_ answer, error;
		bool runaway = false;
		int64_t spent = 0;
		// (4z37i) "kit:generating" {"on"} to those in its scene (every
		// scene's for one on the root) around the run: their client says
		// Generating... while it lasts past 0.3 s (ui.lua)
		ss_ gen_scene;
		scene_of(e, &gen_scene);
		generating(gen_scene, true);
		m_building = true;
		const bool called = box_call(request_of(e, e.comps[comp], r), answer,
				error, &runaway, &spent);
		m_building = false;
		generating(gen_scene, false);
		if(spent_out)
			*spent_out = spent;
		auto it = m_entities.find(e.id);
		if(it != m_entities.end() && comp < it->second.comps.size())
			it->second.comps[comp].spent += spent;
		if(!called){
			why = runaway ? "on_build ran past its budget" : "on_build: "+error;
			add_log(e.id, why);
			return false;
		}
		return build_answer(e, comp, answer, pf, why);
	}

	// (4z37i) "kit:generating" {"on"} to those in a scene ("": every
	// scene's, a generator on the root)
	void Module::generating(const ss_ &gen_scene, bool on)
	{
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &o : m_peers)
				if(gen_scene.empty() || o.second.scene == gen_scene)
					inetwork->send(o.first, "kit:generating",
							on ? "{\"on\": true}" : "{\"on\": false}");
		});
	}

	// on_build's answer as the build's children (build_of())
	bool Module::build_answer(const Entity &e, size_t comp, const ss_ &answer,
			json::Value &pf, ss_ &why)
	{
		const json::Value fx = json::load_string(answer.c_str());
		const json::Value &lines = fx.get("log");
		for(unsigned i = 0; i < lines.size(); i++)
			if(lines.at(i).is_string()){
				add_log(e.id, lines.at(i).as_string());
				m_build_log.append(lines.at(i));
			}
		const json::Value &b = fx.get("build");
		const json::Value &es = b.get("entities");
		pf = json::object();
		pf.set("format", "kit_prefab");
		pf.set("entities", es.is_array() ? es : json::array());
		if(!b.get("voxels").is_undefined())
			pf.set("voxels", b.get("voxels"));
		const size_t most = m_types[e.comps[comp].type].children;
		if(pf.get("entities").size() > most){
			why = "on_build makes "+itos(pf.get("entities").size())+
					" children, past "+itos(most);
			return false;
		}
		if(pf.get("entities").size() == 0 && pf.get("voxels").is_undefined())
			return true;
		// A link to 0 is to the generator itself, (4z37f) one with
		// "to_entity" to an entity of the composition's: aside ("to_self":
		// [[member, component, output, input, its entity]...]), its input
		// that entity's
		json::Value ms0 = pf.get("entities"), self_links = json::array();
		for(unsigned i = 0; i < ms0.size(); i++){
			json::Value m = ms0.at(i), cs_ = m.get("components");
			for(unsigned k = 0; cs_.is_array() && k < cs_.size(); k++){
				json::Value cj = cs_.at(k);
				const json::Value &ls = cj.get("links");
				json::Value keep = json::array();
				for(unsigned l = 0; l < ls.size(); l++){
					const int64_t out_id = json::jint(ls.at(l), "to_entity", 0);
					if(json::jint(ls.at(l), "to", -1) != 0 && !out_id){
						keep.append(ls.at(l));
						continue;
					}
					const ss_ input = jstr(ls.at(l), "input");
					auto oi = m_entities.find((uint64_t)out_id);
					const bool outside = out_id != 0;
					if(outside && (oi == m_entities.end() || out_id == (int64_t)e.id ||
							!authored(oi->second) || !oi->second.kind.empty())){
						why = "on_build: child "+itos(i + 1)+" links to entity "+
								itos(out_id)+", which is not an entity of the composition";
						return false;
					}
					bool ok = false;
					for(const Instance &in : outside ? oi->second.comps : e.comps)
						ok = ok || m_types[in.type].inputs.count(input);
					if(!ok){
						why = "on_build: child "+itos(i + 1)+" links to "+
								(outside ? "entity "+itos(out_id)+"'s " :
								ss_("the generator's "))+input.substr(0, 64)+
								", which it does not have";
						return false;
					}
					json::Value sl = json::array();
					sl.append(json::jint(m, "id", 0));
					sl.append((int64_t)k);
					sl.append(jstr(ls.at(l), "output"));
					sl.append(input);
					sl.append(outside ? out_id : (int64_t)e.id);
					self_links.append(std::move(sl));
				}
				cj.set("links", std::move(keep));
				cs_.set_at(k, std::move(cj));
			}
			m.set("components", std::move(cs_));
			ms0.set_at(i, std::move(m));
		}
		pf.set("entities", ms0);
		if(!check_prefab(pf, why, std::max(MAX_PREFAB, most))){
			why = "on_build: "+why;
			return false;
		}
		for(unsigned i = 0; i < self_links.size(); i++){
			const json::Value &sl = self_links.at(i);
			const json::Value &cs_ = ms0.at((unsigned)sl.at(0u).as_number() -
					1).get("components");
			const ss_ type = full_type(jstr(cs_.at((unsigned)sl.at(1u).
					as_number()), "type"));
			if(!m_types[type].outputs.count(sl.at(2u).as_string())){
				why = "on_build: a link from an output that "+type+" does not have";
				return false;
			}
		}
		pf.set("to_self", self_links);
		const json::Value &ms = pf.get("entities");
		// Its children's levels under it, the generator's own under the
		// root's with them MAX_NEST at most
		std::map<int64_t, int> level;
		const int at = depth(e.parent) + 1;
		for(unsigned i = 0; i < ms.size(); i++){
			const int64_t pm = json::jint(ms.at(i), "parent", 0);
			const int l = (pm ? level[pm] : 0) + 1;
			level[json::jint(ms.at(i), "id", 0)] = l;
			if(at + l > MAX_NEST){
				why = "on_build: its children nest past "+itos(MAX_NEST)+
						" levels";
				return false;
			}
		}
		for(unsigned i = 0; i < ms.size(); i++){
			const json::Value &cs_ = ms.at(i).get("components");
			for(unsigned k = 0; k < cs_.size(); k++){
				const Type &t = m_types[full_type(jstr(cs_.at(k), "type"))];
				if(t.handlers.count("on_build") || t.root || t.world ||
						t.environment){
					why = "on_build: child "+itos(i + 1)+" is a "+
							jstr(cs_.at(k), "type")+(t.handlers.count("on_build") ?
							": a generator builds no generators" :
							", which goes on the root or a scene");
					return false;
				}
			}
		}
		return true;
	}

	void Module::send_due_states()
	{
		const std::set<std::pair<uint64_t, size_t>> due = m_state_due;
		m_state_due.clear();
		for(auto &d : due){
			if(d.first && !m_sessions.count(d.first))
				continue;
			SessionScope sc(*this, d.first);
			auto pi = m_peers.find(d.second);
			if(pi != m_peers.end() && pi->second.editing)
				send_state(d.second);
		}
	}

	bool Module::building(uint64_t id)
	{
		for(const SlicedBuild &b : m_sliced)
			if(b.id == id)
				return true;
		return false;
	}

	// The box's coroutine of b gone
	void Module::build_drop_box(SlicedBuild &b)
	{
		if(m_box && b.box == m_box_n){
			ss_ a, e;
			box_call("X"+itos(b.n), a, e);
		}
		b.box = 0;
	}
	// b ended or dropped (not in m_sliced): Generating... off in its scene
	// unless another there goes on
	void Module::build_off(const SlicedBuild &b)
	{
		for(const SlicedBuild &o : m_sliced)
			if(o.session == b.session && o.scene == b.scene)
				return;
		if(b.session && !m_sessions.count(b.session))
			return;
		SessionScope sc(*this, b.session);
		generating(b.scene, false);
	}
	// Those matching f dropped
	void Module::build_cancel(const std::function<bool(const SlicedBuild&)> &f)
	{
		for(auto it = m_sliced.begin(); it != m_sliced.end();){
			if(!f(*it)){
				++it;
				continue;
			}
			SlicedBuild b = *it;
			it = m_sliced.erase(it);
			build_drop_box(b);
			build_off(b);
			log_i(MODULE, "Entity %s's build under way dropped", cs(itos(b.id)));
			if(b.mcp)
				mcp_answer(b.peer, b.what+"; "+itos(b.id)+"'s build under way "
						"dropped: an edit after it built it again or undid it", false);
		}
	}

	// One slice of b, in its session: 1 ended (b.answer), 0 under way, -1
	// failed (why)
	int Module::build_slice(SlicedBuild &b, ss_ &why)
	{
		if(!m_box){
			why = "on_build: no box";
			return -1;
		}
		const int64_t cap = BUILD_CAP * build_unit();
		ss_ req, ms = itos(box_interp() ? BUILD_SLICE_MS_INTERP :
				BUILD_SLICE_MS);
		if(b.box != m_box_n){
			// (again from its start in a new box)
			req = "B"+itos(b.n)+" "+ms;
			req += '\0';
			req += b.request;
			b.box = m_box_n;
		} else {
			req = "Y"+itos(b.n)+" "+ms;
		}
		ss_ answer, error;
		bool runaway = false, pending = false;
		int64_t spent = 0;
		const int64_t t0 = interface::os::time_us();
		m_building = true;
		m_build_left = std::max<int64_t>(1, cap - b.spent);
		const bool called = box_call(req, answer, error, &runaway, &spent,
				nullptr, &pending);
		m_building = false;
		m_build_left = 0;
		b.worst = std::max(b.worst, interface::os::time_us() - t0);
		b.spent += spent;
		b.slices++;
		b.tick = m_tick_n;
		m_meter.spent += spent;
		auto it = m_entities.find(b.id);
		if(it != m_entities.end() && b.comp < it->second.comps.size())
			it->second.comps[b.comp].spent += spent;
		if(called && !pending){
			b.answer = answer;
			return 1;
		}
		if(called && b.spent < cap)
			return 0;
		why = runaway || called ? "on_build ran past its budget" :
				"on_build: "+error;
		build_drop_box(b);
		add_log(b.id, why);
		return -1;
	}

	// e's build started, its first slice run: 1 ended (pf), 0 under way
	// (m_sliced's last), -1 refused (why); spent the slice's. One under way
	// of the same generator dropped (by's own edit's: its step joined)
	int Module::build_start(const Entity &e, size_t comp, json::Value &pf, ss_ &why,
			int64_t &spent, bool live, const ss_ &by)
	{
		uint64_t joins = 0;
		for(const SlicedBuild &o : m_sliced)
			if(o.id == e.id && o.live == live && o.bound && o.by == by)
				joins = o.step;
		build_cancel([&](const SlicedBuild &o){
			return o.id == e.id && o.live == live;
		});
		SlicedBuild b;
		b.n = ++m_sliced_n;
		b.id = e.id;
		b.comp = comp;
		b.session = m_active;
		b.key = build_key(e, comp);
		b.live = live;
		b.joins = joins;
		b.t0 = interface::os::time_us();
		Run r;
		r.entity = e.id;
		r.comp = comp;
		r.handler = "on_build";
		b.request = request_of(e, e.comps[comp], r).substr(1); // (its "R" off)
		scene_of(e, &b.scene);
		generating(b.scene, true);
		const int st = build_slice(b, why);
		spent = b.spent;
		if(st == 0){
			m_sliced.push_back(b);
			return 0;
		}
		build_off(b);
		if(st < 0)
			return -1;
		return build_answer(e, comp, b.answer, pf, why) ? 1 : -1;
	}

	// [KIT_BUILD_SLICED] The builds' slice this tick: one, the next in turn
	// (none that ran since the last tick)
	void Module::builds_tick()
	{
		const int64_t now = interface::os::time_us();
		const int64_t gap = m_tick_at ? now - m_tick_at : 0;
		m_tick_at = now;
		// (the gaps while it runs on, [KIT_EDIT_TICK] the edit's before its
		// first tick too)
		for(SlicedBuild &b : m_sliced)
			b.gap = std::max(b.gap, gap);
		const bool ran = !m_sliced.empty() && m_sliced.front().tick == m_tick_n;
		m_tick_n++;
		if(m_sliced.empty() || ran || !m_box)
			return;
		SlicedBuild b = m_sliced.front();
		m_sliced.pop_front();
		if(b.session && !m_sessions.count(b.session)){
			build_drop_box(b);
			return;
		}
		SessionScope sc(*this, b.session);
		ss_ why;
		const int64_t was = b.spent;
		const int st = build_slice(b, why);
		auto pi = m_peers.find(b.peer);
		if(!b.live && pi != m_peers.end())
			pi->second.build_tokens = std::max(-BUILD_BURST,
					pi->second.build_tokens - (double)(b.spent - was) / build_unit());
		if(st == 0){
			m_sliced.push_back(b);
			return;
		}
		build_off(b);
		build_land(b, st > 0, why);
		// [KIT_EDIT_TICK] (kit_generators_check: what the landing adds to its
		// tick)
		log_i(MODULE, "Entity %s's build landed: its last slice and its rows "
				"%.1f ms", cs(itos(b.id)), (interface::os::time_us() - now) / 1e3);
	}

	// b ended (ok: b.answer), in its session
	void Module::build_land(SlicedBuild &b, bool ok, ss_ why)
	{
		const int64_t us = interface::os::time_us() - b.t0;
		log_i(MODULE, "Entity %s's build %s: %lld slices, %lld ms, spent %lld M "
				"units, slices %.1f ms at most, the ticks' gap %.1f ms at most",
				cs(itos(b.id)), ok ? "ended" : "refused", (long long)b.slices,
				(long long)(us / 1000), (long long)(b.spent / 1000000),
				b.worst / 1e3, b.gap / 1e3);
		if(b.live)
			return live_land(b, ok, why);
		auto ei = m_entities.find(b.id);
		auto pi = m_peers.find(b.peer);
		const ss_ type = ei != m_entities.end() && b.comp <
				ei->second.comps.size() ? ei->second.comps[b.comp].type : "";
		if(!ok){
			why = "entity "+itos(b.id)+"'s "+type+": "+why;
			GenRun &gr = m_gen_runs[b.id];
			gr = GenRun();
			gr.t = time(nullptr);
			gr.by = b.by;
			gr.us = us;
			gr.why = why;
			bool undone = false;
			if(pi != m_peers.end()){
				undone = build_undo(b);
				const ss_ text = (b.op.empty() ? ss_("build") : b.op)+": "+why+
						(undone ? ss_() : ss_(" (the edit stays: more came after it)"));
				if(b.mcp)
					mcp_answer(b.peer, "Refused: "+text, true);
				else
					network::send(m_server, b.peer, "kit:edit_refused", text);
			}
			log_i(MODULE, "Entity %s's build refused: %s%s", cs(itos(b.id)),
					cs(why), undone ? "; its edit undone" : "");
			return;
		}
		ss_ dropped;
		if(ei == m_entities.end() || type.empty() ||
				build_key(ei->second, b.comp) != b.key)
			dropped = "the generator changed";
		else if(pi == m_peers.end() || session_of_peer(b.peer) != b.session)
			dropped = "its builder left";
		if(!dropped.empty()){
			log_i(MODULE, "Entity %s's build dropped: %s", cs(itos(b.id)),
					cs(dropped));
			add_log(b.id, "its build dropped: "+dropped);
			if(b.mcp)
				mcp_answer(b.peer, b.what+"; "+itos(b.id)+"'s build dropped: "+
						dropped, false);
			return;
		}
		// The op "build" again, its answer this one's: one undo with the edit
		json::Value j = json::object();
		j.set("op", "build");
		j.set("id", (int64_t)b.id);
		j.set("comp", (int64_t)b.comp);
		m_landing = &b;
		bool made;
		if(b.mcp){
			// (its agent's answer the edit's as one call's would have been)
			ss_ refused, warnings;
			m_edit_what.clear();
			made = agent_edit(b.peer, j, refused, warnings);
			mcp_answer(b.peer, made ? m_edit_what+warnings : "Refused: "+refused+
					warnings, !made);
		} else {
			on_edit(network::Packet(b.peer, "kit:edit", j.stringify()));
			made = !m_edit_what.empty();
		}
		m_landing = nullptr;
		// Its children refused (their checks): as one call's, the edit undone
		if(!made && build_undo(b))
			log_i(MODULE, "Entity %s's build refused as it ended; its edit undone",
					cs(itos(b.id)));
	}

	// b's edit undone, if it is still its builder's last undo
	bool Module::build_undo(const SlicedBuild &b)
	{
		auto pi = m_peers.find(b.peer);
		if(pi == m_peers.end() || !b.bound)
			return false;
		Peer &p = pi->second;
		std::deque<Change> &u = m_undo[p.name];
		if(u.empty() || u.back().serial != b.step)
			return false;
		const Change c = u.back();
		u.pop_back();
		WorldScope ws(m_w, world_named(p.scene));
		if(c.stroke == -3)
			undo_terrain(c, p);
		commit(c.before, nullptr);
		if(m_next_id == b.next1)
			m_next_id = b.next0;
		world_check(p.name);
		return true;
	}

	// A round's build ended: made, if the round is still the one it began in
	void Module::live_land(SlicedBuild &b, bool ok, const ss_ &why)
	{
		auto gi = m_entities.find(b.id);
		if(!m_session.running || m_motion_base != b.round ||
				gi == m_entities.end() || b.comp >= gi->second.comps.size() ||
				gi->second.comps[b.comp].type != b.key.substr(0, b.key.find('\n'))){
			log_i(MODULE, "Entity %s's live build of %s dropped: its round or "
					"the generator changed", cs(itos(b.maker)), cs(itos(b.id)));
			return;
		}
		json::Value pf;
		ss_ w = why;
		const bool built = ok && build_answer(gi->second, b.comp, b.answer, pf, w);
		live_built(b.maker, b.maker_comp, b.maker_by, b.id, b.comp, built, pf, w,
				b.t0);
	}

	// commit()'s undo step u.back(): a landing's joined with its edit's, a
	// build this edit started bound to it (one it replaced: joined with its)
	void Module::sliced_steps(std::deque<Change> &u)
	{
		if(!m_edit_peer || u.empty())
			return;
		auto join = [&](uint64_t step){
			if(!step || u.size() < 2 || u[u.size() - 2].serial != step)
				return;
			Change nc = std::move(u.back());
			u.pop_back();
			Change &was = u.back();
			// (an entity in both: the older's row, from before both)
			std::set<uint64_t> had;
			for(const auto &r : was.before)
				had.insert(r.first);
			for(auto &r : nc.before)
				if(!had.count(r.first))
					was.before.push_back(std::move(r));
			was.cells.insert(nc.cells.begin(), nc.cells.end());
			was.samples.insert(nc.samples.begin(), nc.samples.end());
			was.decor.insert(was.decor.end(), nc.decor.begin(), nc.decor.end());
			if(nc.stroke == -3){
				was.stroke = -3;
				if(!was.scene)
					was.scene = nc.scene;
			}
		};
		if(m_landing && m_landing->bound)
			join(m_landing->step);
		for(SlicedBuild &b : m_sliced){
			if(b.live || b.bound || b.peer != m_edit_peer)
				continue;
			join(b.joins);
			b.step = u.back().serial;
			b.bound = true;
			b.next0 = m_edit_next0;
			b.next1 = m_next_id;
		}
	}

	// The generator g (its row after the edit, n) built again into the
	// change: its old children replaced by pf's members, one with the
	// member's number, type and parent kept as it was (its id, links from
	// others to it and its own to others, what is under it by hand, its
	// overrides, and its place if a builder moved it), the rest gone (what
	// a builder put under one of those put under g, where it was) or new.
	// [KIT_PREFAB_ROOT] g a copy's root, pf its prefab: a member a generator
	// (or another copy's root) built is its builder's own affair while that
	// builder stays: no row of it here, it goes with that builder, and comes
	// new with a new one
	void Module::rebuild(const Entity &n, const json::Value &pf,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what)
	{
		const uint64_t g = n.id;
		const bool root = is_root(n);
		std::map<int64_t, uint64_t> old;
		for(auto &x : m_entities)
			if(authored(x.second) && (uint64_t)json::jint(x.second.built, "by",
					0) == g)
				old[json::jint(x.second.built, "member", 0)] = x.first;
		const json::Value &es = pf.get("entities");
		std::map<int64_t, uint64_t> ids;
		std::set<uint64_t> kept;
		std::set<unsigned> others;
		std::set<uint64_t> others_ids;
		for(unsigned i = 0; i < es.size(); i++){
			const json::Value &m = es.at(i);
			const int64_t lid = json::jint(m, "id", 0);
			const int64_t pm = json::jint(m, "parent", 0);
			const json::Value &mb = m.get("built");
			if(root && mb.is_object()){
				auto by = ids.find(json::jint(mb, "by", 0));
				if(by == ids.end() || !kept.count(by->second)){
					ids[lid] = m_next_id++;
					continue;
				}
				others.insert(i);
				for(auto &x : m_entities)
					if(authored(x.second) && (uint64_t)json::jint(x.second.built,
							"by", 0) == by->second && json::jint(x.second.built,
							"member", 0) == json::jint(mb, "member", 0)){
						ids[lid] = x.first;
						others_ids.insert(x.first);
					}
				continue;
			}
			const uint64_t want_parent = pm ? ids[pm] : g;
			auto o = old.find(lid);
			const Entity *oe = o == old.end() ? nullptr : &m_entities[o->second];
			const json::Value &cs_ = m.get("components");
			if(oe && oe->parent == want_parent && !oe->comps.empty() &&
					cs_.size() && oe->comps[0].type ==
					full_type(jstr(cs_.at(0u), "type"))){
				ids[lid] = oe->id;
				kept.insert(oe->id);
			} else {
				ids[lid] = m_next_id++;
			}
		}
		std::set<uint64_t> gone, was_built;
		for(auto &o : old){
			was_built.insert(o.second);
			if(!kept.count(o.second))
				gone.insert(o.second);
		}
		if(root)
			for(auto &x : m_entities)
				if(authored(x.second) && gone.count((uint64_t)json::jint(
						x.second.built, "by", 0))){
					gone.insert(x.first);
					was_built.insert(x.first);
				}
		// The rows this writes are this build's alone
		std::set<uint64_t> mine(gone.begin(), gone.end());
		for(auto &x : ids)
			if(x.second && !others_ids.count(x.second))
				mine.insert(x.second);
		const double zero[3] = {0, 0, 0};
		size_t overrides = 0;
		sv_<json::Value> rows;
		sv_<unsigned> row_member;
		{
			sv_<json::Value> all;
			instantiate(pf, "", g, zero, 0, all, 0, &ids);
			for(unsigned i = 0; i < all.size(); i++)
				if(!others.count(i)){
					rows.push_back(std::move(all[i]));
					row_member.push_back(i);
				}
		}
		const json::Value &self_links = pf.get("to_self");
		for(unsigned i = 0; i < self_links.size(); i++){
			const json::Value &sl = self_links.at(i);
			const size_t r = (size_t)sl.at(0u).as_number() - 1;
			const unsigned k = (unsigned)sl.at(1u).as_number();
			if(r >= rows.size())
				continue;
			json::Value cs_ = rows[r].get("components");
			json::Value cj = cs_.at(k), ls = cj.get("links"),
					lj = json::object();
			lj.set("output", sl.at(2u));
			lj.set("to", sl.size() > 4 ? sl.at(4u) : json::Value((int64_t)g));
			lj.set("input", sl.at(3u));
			ls.append(lj);
			cj.set("links", ls);
			cs_.set_at(k, cj);
			rows[r].set("components", cs_);
		}
		for(size_t i = 0; i < rows.size(); i++){
			json::Value &row = rows[i];
			const uint64_t id = (uint64_t)json::jint(row, "id", 0);
			json::Value bt = json::object();
			bt.set("by", (int64_t)g);
			bt.set("member", json::jint(es.at(row_member[i]), "id", 0));
			row.set("name", jstr(row, "name").substr(0, MAX_STRING));
			if(jstr(row, "name").empty()){
				const json::Value &cs_ = row.get("components");
				row.set("name", (cs_.size() ? jstr(cs_.at(0u), "type") :
						ss_("child"))+" "+itos(id));
			}
			// [KIT_PREFAB_ROOT] (new) with its builder, as the prefab has it
			if(root && es.at(row_member[i]).get("built").is_object())
				continue;
			if(!kept.count(id)){
				row.set("built", bt);
				continue;
			}
			// An old one: what the builder made of it kept
			const Entity &oe = m_entities[id];
			// ([KIT_PREFAB_ROOT] a member that is another prefab's copy follows
			// that prefab, not this one's idea of it)
			if(is_root(oe))
				row.set("prefab", oe.prefab);
			if(oe.built.get("moved").is_true()){
				bt.set("moved", true);
				json::Value pos = json::array();
				for(int k = 0; k < 3; k++)
					pos.append(oe.pos[k]);
				row.set("pos", pos);
				row.set("yaw", oe.yaw);
				row.set("pitch", oe.pitch);
				row.set("roll", oe.roll);
			}
			row.set("built", bt);
			json::Value cs_ = row.get("components");
			// [KIT_COMPONENTS] by its type: the prefab's may have gained or lost others
			for(unsigned c = 0; c < cs_.size(); c++){
				json::Value cj = cs_.at(c);
				auto oit = std::find_if(oe.comps.begin(), oe.comps.end(),
						[&](const Instance &x){
					return x.type == full_type(jstr(cj, "type"));
				});
				if(oit == oe.comps.end())
					continue;
				const Instance &oi = *oit;
				json::Value params = cj.get("params").is_object() ?
						cj.get("params") : json::object();
				json::Value ov = json::array();
				for(const ss_ &k : oi.overrides){
					params.set(k, oi.params.get(k));
					ov.append(k);
					overrides++;
				}
				cj.set("params", params);
				if(ov.size())
					cj.set("overrides", ov);
				json::Value ls = cj.get("links");
				for(const Link &l : oi.links){
					bool there = was_built.count(l.to) > 0;
					for(unsigned m = 0; !there && m < ls.size(); m++)
						there = jstr(ls.at(m), "output") == l.output &&
								(uint64_t)json::jint(ls.at(m), "to", 0) == l.to &&
								jstr(ls.at(m), "to_name") == l.name &&
								jstr(ls.at(m), "input") == l.input;
					if(there)
						continue;
					json::Value lj = json::object();
					lj.set("output", l.output);
					if(l.name.empty())
						lj.set("to", (int64_t)l.to);
					else
						lj.set("to_name", l.name);
					lj.set("input", l.input);
					if(l.visible)
						lj.set("visible", true);
					ls.append(lj);
				}
				cj.set("links", std::move(ls));
				cs_.set_at(c, std::move(cj));
			}
			row.set("components", std::move(cs_));
		}
		// What a builder put under one that goes: under g, where it was
		sv_<json::Value> moved;
		for(auto &x : m_entities){
			if(!gone.count(x.second.parent) || was_built.count(x.first) ||
					!authored(x.second))
				continue;
			json::Value row = world_row(x.second);
			row.set("parent", (int64_t)g);
			localize(row);
			moved.push_back(row);
			mine.insert(x.first);
		}
		// The edit's own rows of these give way to the build's; the links
		// to those that go, out of every other row
		auto strip = [&](json::Value &row){
			json::Value cs_ = row.get("components");
			bool any = false;
			for(unsigned c = 0; c < cs_.size(); c++){
				const json::Value &ls = cs_.at(c).get("links");
				json::Value keep = json::array();
				for(unsigned l = 0; l < ls.size(); l++)
					if(gone.count((uint64_t)json::jint(ls.at(l), "to", 0)))
						any = true;
					else
						keep.append(ls.at(l));
				json::Value cj = cs_.at(c);
				cj.set("links", keep);
				cs_.set_at(c, cj);
			}
			if(any)
				row.set("components", cs_);
			return any;
		};
		change.erase(std::remove_if(change.begin(), change.end(),
				[&](const std::pair<uint64_t, json::Value> &c){
			return mine.count(c.first) > 0;
		}), change.end());
		std::set<uint64_t> in_change;
		for(auto &c : change){
			in_change.insert(c.first);
			if(!c.second.is_null())
				strip(c.second);
		}
		for(auto &x : m_entities){
			if(mine.count(x.first) || in_change.count(x.first) ||
					!authored(x.second))
				continue;
			json::Value row = entity_json(x.second);
			if(strip(row))
				change.push_back(std::make_pair(x.first, row));
		}
		for(uint64_t id : gone)
			change.push_back(std::make_pair(id, json::null()));
		for(json::Value &row : rows){
			const uint64_t id = (uint64_t)json::jint(row, "id", 0);
			change.push_back(std::make_pair(id, std::move(row)));
		}
		for(json::Value &row : moved){
			const uint64_t id = (uint64_t)json::jint(row, "id", 0);
			change.push_back(std::make_pair(id, std::move(row)));
		}
		m_rb_rows = rows.size();
		m_rb_kept = kept.size();
		m_rb_gone = gone.size();
		what += ", built "+itos(g)+" again: "+itos(rows.size())+" children ("+
				itos(kept.size())+" kept, "+itos(rows.size() - kept.size())+
				" new, "+itos(gone.size())+" gone"+(overrides ? ", "+
				itos(overrides)+" overrides kept" : ss_())+")";
	}

	// The generators an edit's change touches, built again into it: one
	// placed (not a copy with its children) or with its parameters
	// changed. A child of one a builder moved or put elsewhere is marked
	// so first. false and why: a build refused (the edit with it)
	bool Module::rebuilds(sv_<std::pair<uint64_t, json::Value>> &change,
			Peer &p, ss_ &what, ss_ &why)
	{
		// ([KIT_GENERATORS] 4z37f: the op "build"'s, built whatever changed)
		const uint64_t force = m_force_build;
		m_force_build = 0;
		for(auto &c : change){
			if(c.second.is_null() || !c.second.get("built").is_object())
				continue;
			auto it = m_entities.find(c.first);
			// [KIT_SYMMETRY] a copy is its source's, not built
			if(it == m_entities.end() || copy_by(it->second))
				continue;
			const Entity &o = it->second;
			if((uint64_t)json::jint(c.second, "parent", 0) != o.parent){
				// Put under another: the builder's now
				c.second.del_key("built");
				continue;
			}
			const json::Value &pos = c.second.get("pos");
			bool moved = c.second.get("yaw").is_number() &&
					c.second.get("yaw").as_number() != o.yaw;
			moved = moved || row_num(c.second, "pitch") != o.pitch ||
					row_num(c.second, "roll") != o.roll;
			for(unsigned k = 0; pos_ok(pos) && k < 3; k++)
				moved = moved || pos.at(k).as_number() != o.pos[k];
			if(moved){
				json::Value bt = c.second.get("built").deepcopy();
				bt.set("moved", true);
				c.second.set("built", bt);
			}
		}
		// [KIT_PREFAB_ROOT] The prefab just saved: its other copies built
		// again, as a generator's children are (here, so that what the build
		// moves is no builder's moving)
		if(!m_follow.empty()){
			const ss_ name = m_follow;
			m_follow.clear();
			const json::Value *pf = prefab(name);
			sv_<uint64_t> roots;
			for(auto &x : m_entities)
				if(authored(x.second) && is_root(x.second) && x.first !=
						m_follow_source && jstr(x.second.prefab, "of") == name)
					roots.push_back(x.first);
			for(uint64_t id : roots){
				Entity e = m_entities[id];
				e.prefab = e.prefab.deepcopy();
				e.prefab.set("version", json::jint(*pf, "version", 1));
				// simplified: a copy that had no place gets the scene's origin
				// when its prefab comes to need one; moved from there by hand
				if(!e.has_pos && needs_place(*pf))
					e.has_pos = true;
				change.push_back(std::make_pair(id, entity_json(e)));
				rebuild(e, *pf, change, what);
			}
			if(!roots.empty())
				what += " ("+itos(roots.size())+" other copies follow it)";
		}
		sv_<std::pair<Entity, size_t>> gens;
		for(auto &c : change){
			if(c.second.is_null())
				continue;
			Entity n;
			ss_ bad;
			if(!entity_from_json(c.second, n, bad))
				continue;
			auto it = m_entities.find(n.id);
			if(it != m_entities.end() && copy_by(it->second))
				continue;
			for(size_t ci = 0; ci < n.comps.size(); ci++){
				if(!m_types[n.comps[ci].type].handlers.count("on_build"))
					continue;
				bool again;
				if(it == m_entities.end()){
					// A copy (a duplicate, a prefab's, a paste) has its own
					again = true;
					for(auto &x : change)
						if(!x.second.is_null() && (uint64_t)json::jint(
								x.second.get("built"), "by", 0) == n.id)
							again = false;
				} else {
					again = n.id == force || ci >= it->second.comps.size() ||
							it->second.comps[ci].type != n.comps[ci].type ||
							!(it->second.comps[ci].params ==
							n.comps[ci].params);
				}
				if(again){
					gens.push_back(std::make_pair(n, ci));
					break;
				}
			}
		}
		for(auto &gi : gens){
			const Entity &n = gi.first;
			const size_t ci = gi.second;
			json::Value pf;
			// [KIT_BUILD_SLICED] a sliced build's end: its answer (charged as
			// it ran)
			const SlicedBuild *land = m_landing && m_landing->id == n.id &&
					m_landing->comp == ci ? m_landing : nullptr;
			// The builder's allowance, charged what the build spent
			const int64_t t_us = interface::os::time_us();
			p.build_tokens = std::min(BUILD_BURST, p.build_tokens +
					(t_us - p.build_at) * 1e-6 * BUILD_RATE);
			p.build_at = t_us;
			if(!land && p.build_tokens < BUILD_MIN){
				why = "generators built too often: again in "+itos((int64_t)
						std::ceil((BUILD_MIN - p.build_tokens) / BUILD_RATE))+" s";
				log_i(MODULE, "Entity %s's build refused: %s", cs(itos(n.id)),
						cs(why));
				return false;
			}
			int64_t spent = 0;
			m_build_log = json::array();
			int st = 1;
			bool built;
			if(land){
				built = build_answer(n, ci, land->answer, pf, why);
				// (said as the edit's own, as one call's would have been)
				what = land->what;
			} else if(m_edit_peer && !m_build_sync){
				st = build_start(n, ci, pf, why, spent, false, p.name);
				built = st > 0;
			} else {
				built = build_of(n, ci, pf, why, &spent);
			}
			if(!land)
				p.build_tokens = std::max(-BUILD_BURST, p.build_tokens -
						std::max(BUILD_MIN, (double)spent / build_unit()));
			if(st == 0){
				// Under way: the edit made without its children's change
				SlicedBuild &b = m_sliced.back();
				b.peer = m_edit_peer;
				b.by = p.name;
				b.op = m_edit_op;
				b.what = what;
				what += ", "+itos(n.id)+"'s build under way";
				log_i(MODULE, "Entity %s's build under way", cs(itos(n.id)));
				continue;
			}
			// [KIT_GENERATORS] (4z37f) its last run
			GenRun &gr = m_gen_runs[n.id];
			gr = GenRun();
			gr.t = time(nullptr);
			gr.by = p.name;
			gr.us = interface::os::time_us() - (land ? land->t0 : t_us);
			gr.log = m_build_log;
			if(!built){
				why = "entity "+itos(n.id)+"'s "+n.comps[ci].type+": "+why;
				gr.why = why;
				log_i(MODULE, "Entity %s's build refused: %s", cs(itos(n.id)),
						cs(why));
				return false;
			}
			size_t now = 0;
			for(auto &x : m_entities)
				now += (uint64_t)json::jint(x.second.built, "by", 0) == n.id ?
						0 : 1;
			if(now + pf.get("entities").size() > MAX_ENTITIES){
				why = "the composition has "+itos(MAX_ENTITIES)+" entities";
				gr.why = why;
				return false;
			}
			rebuild(n, pf, change, what);
			gr.ok = true;
			gr.children = m_rb_rows;
			gr.kept = m_rb_kept;
			gr.gone = m_rb_gone;
			// Its voxels, with the edit's (one box an edit; simplified: what
			// an earlier build wrote stays where this one writes none)
			if(pf.get("voxels").is_object() && !m_paste.set){
				if(m_host.scenes.find(p.scene) == m_host.scenes.end()){
					what += ", its voxels not written (not in a scene of the "
							"app's)";
					continue;
				}
				double w[3];
				Turn wq;
				world_of(n, w, &wq);
				const double wy = wq.yaw();
				m_paste.vox = pf.get("voxels");
				for(int k = 0; k < 3; k++)
					m_paste.base[k] = (int)std::floor(w[k] + 0.5);
				m_paste.turn = ((int)std::floor(wy / 90 + 0.5) % 4 + 4) % 4;
				m_paste.set = true;
			}
		}
		return true;
	}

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
			// The admin's: who is here with an account, to make builders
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
			return publish(p, refuse);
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
			m_edit_what = "Undone: "+itos(c.before.size())+" entities put back, "+
					itos(u.size())+" more to undo";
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
		m_server->emit_event("kit:change_scene",
				new ChangeScene(peer, app_scene(scene, m_active), x, y, z, look));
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
	// under it), and the links to them from the other authored entities
	void Module::delete_change(uint64_t id,
			sv_<std::pair<uint64_t, json::Value>> &change)
	{
		const sv_<uint64_t> g = group_of(id, MAX_ENTITIES);
		const std::set<uint64_t> gone(g.begin(), g.end());
		for(uint64_t x : g)
			change.push_back(std::make_pair(x, json::null()));
		for(auto &o : m_entities){
			if(gone.count(o.first) || !authored(o.second))
				continue;
			bool links = false;
			for(const Instance &in : o.second.comps)
				for(const Link &l : in.links)
					links = links || gone.count(l.to);
			if(!links)
				continue;
			Entity copy = o.second;
			for(Instance &in : copy.comps)
				in.links.erase(std::remove_if(in.links.begin(),
						in.links.end(), [&](const Link &l){
					return gone.count(l.to) > 0;
				}), in.links.end());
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
			e.set("name", type+" "+itos(id));
			json::Value pos = json::array();
			for(unsigned k = 0; k < 3; k++)
				pos.append(grid(j.get("pos").at(k).as_number()));
			if(!app && !no_pos){
				e.set("pos", pos);
				// [KIT_TOP_DOWN] (4) "pitch": turned so in the world (a
				// kit/polygon drawn in the plan view lies flat, pitch 90)
				const json::Value &pt = j.get("pitch");
				if(pt.is_number() && std::isfinite(pt.as_number()))
					row_turn(e, 0, pt.as_number(), 0);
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

}
// vim: set noet ts=4 sw=4:
