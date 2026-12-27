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
		// [KIT_DRAFT_TYPES]
		each_other_types([&]{
			ss_ ignore;
			reload();
			for(const ss_ &t : names)
				if(load_type(t, ignore))
					palette_add(t, false);
		});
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

	#include "kit/kit_build_packages.h"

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
		// ([KIT_AGENT_SECOND_PLAYER] body: the agent's body n, as "me")
		ss_ by, as = "";
		json::Value av = j.get("as");
		const int body = body_arg(j, why);
		if(!why.empty())
			return refuse(why);
		if(!j.get("body").is_undefined()){
			if(av.is_string() && av.as_string() != "me" &&
					av.as_string() != "nobody")
				return refuse("as: \"me\" with a body, or a player's name without");
			av = "me";
		}
		if(av.is_undefined()){
			by = by_of(p.name);
		} else if(!av.is_string() || av.as_string().empty()){
			return refuse("as: \"nobody\", \"me\" or a player's name");
		} else if((as = av.as_string()) == "nobody"){
			by = "app";
		} else if(as == "me"){
			auto ci = m_peers.find(body_peer(body));
			if(m_cam.play != author_of(p) || ci == m_peers.end() ||
					!ci->second.player)
				return refuse("as: \"me\" is your body"+(body > 1 ? " (body "+
						itos(body)+")" : ss_())+": play_join first (in this "
						"session)");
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
		if(as == "me")
			m_cam.used = interface::os::time_us(); // (its bodies: not idle)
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

	#include "kit/kit_build_prefabs.h"

	#include "kit/kit_build_edit.h"

}
// vim: set noet ts=4 sw=4:
