// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [KIT] stage 2, the runtime: api.h says what it is. Here: the box (a
// wasm_engine::Engine running box/'s Lua), the entity tree with its
// instances, the queue of runs a tick works through within its budget,
// the save's two rows, the nodes that carry shared state to the clients,
// and the voxels the instances own.
// [KIT_CPP_SPLIT] This unit: the box, types, entity frames, motion and
// zones, symmetry, parameters, entity JSON and the save, hosting, the
// voxel registry and textures, local types, packages and vouches,
// publishing, request_of/run, rights and marks, session saves, play/stop,
// commit/apply, sessions and the bench. kit_play.cpp, kit_build.cpp and
// kit_agents.cpp hold the rest (meta.json's "sources"), module.h the
// struct
#include "kit/module.h"

namespace kit {

	Module::~Module()
	{
		if(m_early_box.valid())
			delete m_early_box.get().first;
		// [KIT_AGENT_NEXT_1] the camera ends with this instance
		if(m_cam.running)
			camera_say("stop");
		// [KIT_RTS] the fog's filters hold this
		if(!m_fog_refs.empty()) try {
			replicate::access(m_server, [&](replicate::Interface *irep){
				for(main_context::SceneReference ref : m_fog_refs)
					irep->set_named_node_filter(ref, "kit_fog", nullptr);
			});
		} catch(std::exception &e){
			log_w(MODULE, "The fog's filters not taken back: %s", e.what());
		}
		// [KIT_AGENTS]
		if(!m_agent_peers.empty()) try {
			network::access(m_server, [&](network::Interface *i){
				for(auto &a : m_agent_peers)
					i->remove_local_peer(a.first);
			});
		} catch(std::exception &e){
			log_w(MODULE, "The agents' peers not taken back: %s", e.what());
		}
		// The owner handlers hold pointers into this module. Nothing is
		// saved here: the runtime row is written after each tick that
		// changed it, and the app's save may be closed by now
		if(m_hosted) try {
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				for(auto &s : m_host.scenes){
					voxelworld::Instance *w = ivw->get_instance(s.second);
					if(w){
						w->set_owner_handler("kit", nullptr);
						w->set_section_watch(nullptr);
					}
				}
				// [KIT_SESSIONS_1] the sessions' scenes
				for(auto &r : m_ref_session){
					voxelworld::Instance *w = ivw->get_instance(r.first);
					if(w){
						w->set_owner_handler("kit", nullptr);
						w->set_section_source(nullptr);
					}
				}
			});
		} catch(std::exception &e){
			log_w(MODULE, "The voxel owners' handlers not taken back: %s",
					e.what());
		}
	}

	void Module::init()
	{
		// [KIT_WORKBENCH_WEB_LOCAL] Not in the page: a box's instance is
		// the JS of the thread that made it (src/wasm/engine.cpp, bw_new),
		// and there is no compile to wait on; start_box() makes it on
		// Kit's thread
#ifndef __EMSCRIPTEN__
		m_early_box = std::async(std::launch::async, [this](){
			ss_ why;
			interface::WasmBox *b = m_server->create_wasm_box(MODULE, "box",
					why);
			return std::make_pair(b, why);
		});
#endif
		m_not_hosted = m_server->tmp_restore_data("kit:not_hosted");
		sub(m_server, "core:tick", &Module::on_tick);
		// [KIT_SHUTDOWN_SAVE] Synchronous, every save still open: what
		// changed since the last tick (a mark, the runtime) was lost at a
		// stop before the next one
		sub(m_server, "core:shutdown", &Module::on_shutdown);
		sub(m_server, "core:save", &Module::on_shutdown);
		// [WORKBENCH_SWITCH_PROJECT] And before a reload (an app's switch):
		// the app closes its save after
		sub(m_server, "core:unload", &Module::on_shutdown);
		// [KIT_DIG_STOP_ORDER] A client's kit packets are handled once
		// every module has handled what the client sent before them: a dig
		// (the app's packet, its module's thread) sent just before a Stop
		// is a build the Stop sees. Both kinds, so they keep their order
		for(const ss_ kind : {"use", "edit"})
			sub<network::Packet>(m_server, "network:packet_received/kit:"+kind,
					[this, kind](const network::Packet &p){
				if(kind == "edit" && !edit_allowed(p.sender))
					return;
				m_server->emit_event_after_queued(interface::Event(
						"kit:"+kind+"_through", new network::Packet(p)));
			});
		sub(m_server, "network:packet_received/kit:texture",
				&Module::on_texture);
		// [KIT_AGENT_VISUALS] 2 an agent's picture (agent_view())
		sub(m_server, "network:packet_received/kit:view", &Module::on_view);
		// [KIT_AGENT_NEXT_1] the server's camera's word and its play's end
		sub(m_server, "network:packet_received/kit:camera_ready",
				&Module::on_camera_ready);
		sub(m_server, "network:packet_received/kit:play_done",
				&Module::on_play_done);
		// [KIT_CLIENT_REACT] (4)
		sub(m_server, "network:packet_received/kit:part_failed",
				&Module::on_part_failed);
		// [KIT_PLAYTEST_REC] a recorded client's perf and its marks
		sub(m_server, "network:packet_received/kit:rec", &Module::on_rec);
		sub(m_server, "network:packet_received/kit:mark", &Module::on_mark);
		sub(m_server, "network:packet_received/kit:package",
				&Module::on_package);
		// [KIT_SCENE_PACKAGES] a scene added from a file or an Aitta
		sub(m_server, "network:packet_received/kit:scene",
				&Module::on_scene);
		// [KIT_SERVER_PUBLISH] the Publishing page and the publish form
		sub(m_server, "network:packet_received/kit:publishing",
				&Module::on_publishing);
		// [KIT_CUSTOM_TYPES] a custom type's get, put or delete
		sub(m_server, "network:packet_received/kit:type", &Module::on_type);
		sub(m_server, "kit:use_through", &Module::on_use);
		sub(m_server, "kit:edit_through", &Module::on_edit);
		sub(m_server, "network:client_disconnected", &Module::on_left);
		sub(m_server, "network:client_connected", &Module::on_joined);
		// [KIT] stage 4h: a body's inputs, a seat left
		sub(m_server, "network:packet_received/kit:input", &Module::on_input);
		sub(m_server, "network:packet_received/kit:action", &Module::on_action);
		// [KIT_RTS] a player's order to their units
		sub(m_server, "network:packet_received/kit:order", &Module::on_order);
		sub(m_server, "network:packet_received/kit:ui", &Module::on_ui_press);
		sub(m_server, "network:packet_received/kit:ui_text", &Module::on_ui_text);
		sub(m_server, "network:packet_received/kit:exit", &Module::on_exit);
		sub(m_server, "network:packet_received/kit:menu", &Module::on_menu);
		// [KIT_AIRSHIPS] a place or dig on a free object
		sub(m_server, "network:packet_received/kit:obuild", &Module::on_obuild);
		// [KIT_TOOLS_1] the hands, a melee hit, an item's use
		sub(m_server, "network:packet_received/kit:hold", &Module::on_hold);
		sub(m_server, "network:packet_received/kit:inv", &Module::on_inv);
		sub(m_server, "network:packet_received/kit:hit", &Module::on_hit);
		sub(m_server, "network:packet_received/kit:item",
				&Module::on_item_use);
		// [KIT_TOOLS_2] a ranged item's draw, shot and reload
		sub(m_server, "network:packet_received/kit:draw", &Module::on_draw);
		sub(m_server, "network:packet_received/kit:shoot", &Module::on_shoot);
		sub(m_server, "network:packet_received/kit:reload",
				&Module::on_reload);
		sub(m_server, "accounts:privs", &Module::on_privs);
		sub(m_server, "network:http_request", &Module::on_http);
		sub(m_server, "accounts:agent_revoked", &Module::on_agent_revoked);
		sub(m_server, "accounts:deleted", &Module::on_account_deleted);
		sub(m_server, "voxelworld:section_loaded", &Module::on_section_loaded);
		sub(m_server, "worldgen:section_generated", &Module::on_generated);
		sub(m_server, "worldgen:queue_modified", &Module::on_gen_queue);
	}

	// ---- The box

	bool Module::start_box(ss_ &why)
	{
		// The new box is made before the old one goes: a compile of the
		// .wasm under way is then the new one's to wait on, not killed (and
		// waited for) with the old
		// "box", meta.json's "wasm_box"
		up_<interface::WasmBox> b;
		if(m_early_box.valid()){
			const int64_t t0 = interface::os::time_us();
			auto r = m_early_box.get();
			b.reset(r.first);
			why = r.second;
			log_i(MODULE, "The box made since the start: waited %.1f s for it",
					(interface::os::time_us() - t0) / 1e6);
		} else {
			b.reset(m_server->create_wasm_box(MODULE, "box", why));
		}
		m_box = std::move(b);
		m_box_n++;
		if(!m_box)
			return false;
		// [KIT_RTS] c:voxel_at, c:voxels_at (box.c's box_voxels)
		m_box->query = [this](const ss_ &in, ss_ &out){
			return world_voxels_query(in, out);
		};
		// The types again: a new box knows none. One that fails here
		// leaves no box (no restart inside a restart). [KIT] stage 4h: the
		// movement library first
		m_starting = true;
		{
			ss_ answer;
			const ss_ lib = read_file(m_server->get_module_path(MODULE)+
					"/client_lua/move.lua");
			if(lib.empty() || !box_call("L"+lib, answer, why)){
				why = "client_lua/move.lua: "+(lib.empty() ? ss_("none") : why);
				m_starting = false;
				m_box.reset();
				return false;
			}
			// [KIT_MAP_ROTATION_LEFTOVERS] math.random seeded by the clock
			if(!box_call("N"+std::to_string(interface::os::time_us()), answer, why))
				log_w(MODULE, "The box's random seed: %s", cs(why));
		}
		for(auto s = m_sources.begin(); s != m_sources.end();){
			ss_ answer;
			if(define(s->first, s->second, answer, why)){
				++s;
				continue;
			}
			m_starting = false;
			// [KIT_CUSTOM_TYPES] A custom type that loaded when put and not
			// now (its file is not the same each run): left out of the box
			// (its entities' runs fail), not the box. The box again if it
			// went (a runaway): each time one fewer
			if(s->first.compare(0, 6, "local/") == 0){
				log_w(MODULE, "%s left out of the new box: %s", cs(s->first),
						cs(why));
				s = m_sources.erase(s);
				if(!m_box)
					return start_box(why);
				m_starting = true;
				continue;
			}
			m_box.reset();
			return false;
		}
		m_starting = false;
		return true;
	}

	// One request: true and the answer, or false and the error.
	// *runaway: the meter stopped it (the box is a new one after that)
	// *in_provider: the meter stopped it in a call into the replacing
	// inventory provider (the box's last mark "P")
	bool Module::box_call(const ss_ &request, ss_ &answer, ss_ &error,
			bool *runaway, int64_t *spent,
			bool *in_provider, bool *pending)
	{
		if(pending)
			*pending = false;
		if(runaway)
			*runaway = false;
		if(in_provider)
			*in_provider = false;
		if(!m_box){
			error = "no box";
			return false;
		}
		m_box->poll();
		// A type's file (and the box's first making) runs with the whole
		// of a call's budget; a handler with its slice
		// [KIT] stage 4h: a body's batch of steps a quarter
		// [KIT_INTERP_SLICE] In the interpreter (the compile under way, a
		// cold cache) a handler's slice is a tick's: its units are a
		// sixteenth of the compiled engine's, and a handler fine there was
		// disabled for good here
		const bool interp = interp_box();
		// [KIT_GENERATORS] a build (in the editor, not a tick's) a call's
		// [KIT_INTERP_BUDGETS] In the interpreter a body's batch gets
		// INTERP_STEP of its quarter and a build INTERP_BUILD of the whole:
		// both were cut there and disabled for good (Brimstone's cars, the
		// Bone Yard). Measured (2026-11-20, this desk, Brimstone on
		// Workbench): a car's step request costs 20-25 M units an input
		// (rate 30, 4 substeps; 20-25 ms in the interpreter), 55-67 M with
		// two, so a full batch (BATCH 8, a server behind) is some 200 M:
		// past the quarter's 62.5 M (the interpreter passed it in a lap or
		// two), within 250 M. The Bone Yard's corners edit costs 2.5 G units
		// (108 ms compiled, of 4 G; 1.8-2.2 s in the interpreter), so a
		// build of the compiled engine's whole 4 G stalls the server some
		// 3 s there (the Windows box's CPU slower). INTERP_BUILD 16 is that
		// BUDGET in the interpreter's units: what builds compiled builds
		// there too. The builder's allowance (build_tokens: a build's units
		// over budget()) kept such stalls as rare in time as compiled
		// ones. [KIT_BUILD_SLICED] Builds run across ticks now (a slice a
		// tick, BUILD_CAP of these budgets in all: m_build_left what is left
		// of it, 0 for one call's), the allowance in this budget's units
		const int64_t slice = request[0] == 'D' || request[0] == 'L' ?
				m_box->budget() :
				m_building ? std::min(m_box->budget() * (interp ? INTERP_BUILD : 1),
						m_build_left > 0 ? m_build_left : INT64_MAX) :
				request[0] == 'S' ? step_slice() :
				m_box->budget() / SLICE_DIV * (interp ? TICK_SLICES : 1);
		m_box->set_call_budget(slice);
		m_box->input = request;
		m_box->output.clear();
		uint32_t r = 0;
		const auto t0 = std::chrono::steady_clock::now();
		const ss_ trap = m_box->call("box_call", &r);
		log_d(MODULE, "A %c call: %i ms, %s, spent %lli of %lli", request[0],
				(int)std::chrono::duration_cast<std::chrono::milliseconds>(
				std::chrono::steady_clock::now() - t0).count(),
				trap.empty() ? "ok" : cs(trap),
				(long long)(slice - m_box->meter_left()), (long long)slice);
		if(spent)
			*spent = slice - std::max<int64_t>(0, m_box->meter_left());
		ss_ out = m_box->output;
		if(!trap.empty()){
			const bool past = m_box->meter_left() < 0;
			if(in_provider)
				*in_provider = past && !out.empty() && out.back() == 'P';
			bool recovered = false;
			if(!past){
				m_box->input.clear();
				m_box->output.clear();
				const ss_ t2 = m_box->call("box_recover", &r);
				recovered = t2.empty() && r == 1;
				out = m_box->output;
			}
			if(!recovered){
				// The state inside is not to be trusted: a new box
				error = past ? "past its budget of "+itos(slice)+
						" (a loop that does not end?)" : "trap: "+trap;
				if(runaway)
					*runaway = past;
				ss_ why;
				if(m_starting){
					m_box.reset();
				} else if(!start_box(why)){
					log_e(MODULE, "The box could not be started again: %s",
							cs(why));
					m_box.reset();
				} else {
					log_w(MODULE, "A new box after: %s", cs(error));
				}
				return false;
			}
		}
		// The marks of calls into the inventory provider, ahead of it
		const size_t marks = out.find_first_not_of("Pp");
		out = marks == ss_::npos ? ss_() : out.substr(marks);
		// ([KIT_BUILD_SLICED] "Y": a build's slice, the build under way)
		if(!out.empty() && out[0] == 'Y' && pending){
			*pending = true;
			answer.clear();
			return true;
		}
		if(out.empty() || (out[0] != 'O' && out[0] != 'E')){
			error = "no answer";
			return false;
		}
		if(out[0] == 'E'){
			error = out.substr(1);
			return false;
		}
		answer = out.substr(1);
		return true;
	}

	bool Module::define(const ss_ &name, const ss_ &src, ss_ &decl_json, ss_ &why)
	{
		ss_ request = "D"+name;
		request += '\0';
		request += src;
		if(!box_call(request, decl_json, why)){
			why = name+": "+why;
			return false;
		}
		return true;
	}

	// The directory an author's types are in: "" for an author not here
	// (Kit's and the app's; other authors' are installed packages',
	// m_package_types)
	ss_ Module::author_path(const ss_ &author)
	{
		if(author == "kit")
			return m_kit_types;
		if(author == m_author)
			return m_host.types_path;
		return "";
	}

	// A bare type name (a save from before types had authors) as the
	// type it was: the app's own if it has one of the name, else Kit's
	// [KIT_WORLD_RENAME] kit/world and kit/world_region are kit/terrain
	// and kit/terrain_region now: a composition, prefab or save naming the
	// old ones reads as the new (an exception to Kit's no-compatibility
	// rule; load_composition() logs it)
	ss_ Module::full_type(const ss_ &type)
	{
		if(type == "kit/world" || type == "kit/world_region")
			return "kit/terrain"+type.substr(9);
		if(type.find('/') != ss_::npos || !name_ok(type))
			return type;
		if(!m_host.types_path.empty() &&
				interface::fs::path_exists(m_host.types_path+"/"+type+".lua"))
			return m_author+"/"+type;
		return full_type("kit/"+type);
	}

	// [KIT_API_1] (decision 4) The names a type table may hold: Kit's
	// (api.h's "Types"), a helper goes in a local. kit_plan 4z37j (3) C's
	// experimental too
	const std::set<ss_> &Module::type_fields()
	{
		static const std::set<ss_> F = {"about", "actions", "between_plays",
				"bot", "builds", "children", "client_params", "component",
				"container", "controls",
				"creature", "environment", "equipment", "events", "experimental",
				"gizmo", "grants", "health", "hud", "inputs", "inventory",
				"linked_in", "listed", "look", "marker", "movement", "nearby",
				"no_position", "outputs", "owns_voxel", "parallax", "params",
				"placeable", "player", "reads_players", "reads_regions",
				"reads_teams", "reads_units", "reads_voxels", "region", "right_use", "root",
				"seat", "senses", "sight", "single", "space", "spawn",
				"spawn_spots", "state", "takes_text", "team", "ui", "unit", "usable",
				"use_range", "use_when", "version", "vision", "volume", "voxel_box",
				"world", "world_region", "world_voxels", "zone"};
		return F;
	}
	// ... and the functions: its handlers
	const std::set<ss_> &Module::handler_names()
	{
		static const std::set<ss_> H = {"allow", "inventory_add",
				"inventory_count", "inventory_list", "inventory_take", "migrate",
				"modify_hit", "on_action", "on_away", "on_blast", "on_build",
				"on_daytime",
				"on_died", "on_enter", "on_event", "on_fall", "on_give", "on_hit",
				"on_input", "on_inventory", "on_item", "on_join", "on_leave",
				"on_order", "on_params", "on_reload", "on_remove", "on_session_end",
				"on_session_start", "on_start", "on_timer", "on_tool", "on_ui",
				"on_use", "on_voxel", "plan", "step"};
		return H;
	}
	// Why its table is not one Kit knows, each ("": it is): a field or a
	// function not Kit's, a parameter or state key in Kit's kit_ prefix
	sv_<ss_> Module::type_table_faults(const json::Value &decl,
			const std::set<ss_> &handlers)
	{
		sv_<ss_> out;
		for(json::Iterator it(decl); it; ++it){
			const ss_ &k = it.key();
			// (handlers and the signals' *_types and *_labels: Kit's own,
			// signal_names()')
			if(k == "handlers" || type_fields().count(k) || k == "inputs_types" ||
					k == "outputs_types" || k == "inputs_labels" ||
					k == "outputs_labels")
				continue;
			// [KIT_DEPRECATE] A dropped name says its replacement
			if(k == "players" || k == "teams" || k == "regions")
				out.push_back(k+": not a type field Kit knows; reads_"+k+
						" = true is the one");
			else
				out.push_back(k.substr(0, 64)+": not a type field Kit knows "
						"(a helper goes in a local)");
		}
		for(const ss_ &h : handlers)
			if(!handler_names().count(h))
				out.push_back(h.substr(0, 64)+": a function, and no handler Kit "
						"knows (a helper goes in a local)");
		for(const char *k : {"params", "state"})
			for(json::Iterator it(decl.get(k)); it; ++it)
				if(it.key().compare(0, 4, "kit_") == 0)
					out.push_back(ss_(k)+" "+it.key().substr(0, 64)+": names "
							"starting kit_ are Kit's");
		return out;
	}

	// strict: put by a builder (put_type, the editor), where
	// type_table_faults() refuse it; a load only warns of them
	bool Module::load_type(const ss_ &name, ss_ &why, bool strict)
	{
		if(m_types.count(name))
			return true;
		const size_t slash = name.find('/');
		const ss_ author = slash == ss_::npos ? "" : name.substr(0, slash);
		const ss_ short_name = slash == ss_::npos ? name : name.substr(slash + 1);
		if(!name_ok(author) || !name_ok(short_name)){
			why = "a type is <author>/<name>, each letters, digits and _: \""+
					name.substr(0, 64)+"\"";
			return false;
		}
		// [KIT] stage 5: an installed package's, else the author's files
		const ss_ dir = author_path(author);
		auto pt = m_package_types.find(name);
		// [KIT_CUSTOM_TYPES] or the project's own, its save's
		auto lt = author == "local" ? m_local_types.find(name) :
				m_local_types.end();
		const bool local = lt != m_local_types.end();
		if(dir.empty() && pt == m_package_types.end() && !local){
			why = "no component type "+name+" (no types of "+author+" here)";
			return false;
		}
		const bool pkg = pt != m_package_types.end();
		const ss_ path = local ? "the game's own" : pkg ? "package "+
				jstr(pt->second, "package") : dir+"/"+short_name+".lua";
		const ss_ src = local ? jstr(lt->second, "source") : pkg ?
				jstr(pt->second, "source") : read_file(path);
		if(src.empty() || src.size() > MAX_TYPE_SOURCE){
			why = "no component type "+name+" ("+path+")";
			return false;
		}
		ss_ decl_json;
		if(!define(name, src, decl_json, why))
			return false;
		if(local && decl_json.size() > MAX_LOCAL_SOURCE){
			why = name+": its declaration is past "+itos(MAX_LOCAL_SOURCE)+
					" bytes as JSON";
			return false;
		}
		m_sources[name] = src;
		Type t;
		t.decl = json::load_string(decl_json.c_str());
		auto names = [&](const char *key, std::set<ss_> &out){
			const json::Value &a = t.decl.get(key);
			for(unsigned i = 0; i < a.size(); i++)
				if(a.at(i).is_string())
					out.insert(a.at(i).as_string());
		};
		if(!signals(t.decl, "inputs", t.inputs, t.in_types, why) ||
				!signals(t.decl, "outputs", t.outputs, t.out_types, why)){
			why = name+": "+why;
			return false;
		}
		names("handlers", t.handlers);
		// [KIT_API_1] (decision 4) its table's names Kit's
		{
			const sv_<ss_> faults = type_table_faults(t.decl, t.handlers);
			if(strict && !faults.empty()){
				why = name+": "+faults[0]+(faults.size() > 1 ? " (and "+
						itos(faults.size() - 1)+" more)" : ss_());
				return false;
			}
			for(const ss_ &f : faults)
				log_w(MODULE, "Component type %s: %s", cs(name), cs(f));
		}
		t.players = t.decl.get("reads_players").is_true();
		t.player = t.decl.get("player").is_true();
		t.placeable = t.decl.get("placeable").is_true();
		t.health = t.decl.get("health").is_true();
		t.equipment = t.decl.get("equipment").is_true();
		t.team = t.decl.get("team").is_true();
		t.unit = t.decl.get("unit").is_true();
		t.units = t.decl.get("reads_units").is_true();
		// [KIT_RTS] its sight's parameter, a number one of its own
		t.vision = jstr(t.decl, "vision");
		if(!t.vision.empty() && jstr(t.decl.get("params").get(t.vision.c_str()), "type") !=
				"number"){
			log_w(MODULE, "Component type %s: vision \"%s\" is no number parameter "
					"of its own: it sees nothing", cs(name), cs(t.vision));
			t.vision.clear();
		}
		t.teams = t.decl.get("reads_teams").is_true();
		t.regions = t.decl.get("reads_regions").is_true();
		t.events = jstr(t.decl, "events");
		// Its client part, beside it
		const ss_ client = local ? jstr(lt->second, "client") : pkg ?
				jstr(pt->second, "client") :
				read_file(dir+"/"+short_name+".client.lua");
		if(client.size() > MAX_TYPE_SOURCE / 4){
			why = name+": its client part is past "+itos(MAX_TYPE_SOURCE / 4)+
					" bytes";
			return false;
		}
		t.client = client;
		const json::Value &st = t.decl.get("state");
		if(st.is_object())
			for(json::Iterator it(st); it; ++it){
				if((*it).get("kept").is_true()){
					if((*it).get("per_player").is_true()){
						why = name+": state "+it.key()+" is kept and per_player"
								" (kept state is the whole game's; key it by"
								" c:name(by))";
						return false;
					}
					t.kept.insert(it.key());
				}
				// [KIT_CLIENT_REACT] (7) per_player over shared: with both, the
				// whole table went to every client
				if((*it).get("per_player").is_true()){
					t.per_player.insert(it.key());
					t.shared.insert(it.key());
				} else if((*it).get("shared").is_true())
					t.shared.insert(it.key());
			}
		t.linked_in = t.decl.get("linked_in").is_true();
		t.params_of = src.find("params_of") != ss_::npos;
		t.listed = t.decl.get("listed").is_true();
		t.usable = t.decl.get("usable").is_true();
		// [KIT_PARAM_ABOUT] Kit's own parameters' line in about.params (the
		// inspector's tooltip)
		auto kit_param_about = [&](const char *k, const char *s){
			json::Value about = t.decl.get("about");
			if(!about.is_object())
				about = json::object();
			json::Value ps = about.get("params");
			if(!ps.is_object())
				ps = json::object();
			ps.set(k, s);
			about.set("params", ps);
			t.decl.set("about", about);
		};
		// [KIT_USE_ACCESS] Who may use it, the engine's on every usable type
		// (on_use() asks it): all, owners (of the region holding it) or
		// nobody (used through its links only)
		if(t.usable){
			json::Value ps = t.decl.get("params");
			if(!ps.is_object())
				ps = json::object();
			if(!ps.get("use").is_undefined()){
				why = name+": \"use\" is Kit's parameter on a usable type";
				return false;
			}
			json::Value u = json::object();
			u.set("type", "string");
			u.set("default", "all");
			json::Value ch = json::array();
			for(const char *c : {"all", "owners", "nobody"})
				ch.append(c);
			u.set("choices", ch);
			ps.set("use", u);
			t.decl.set("params", ps);
			kit_param_about("use", "Who may use it: everyone, the owners of the "
					"region holding it, or nobody (its links only).");
		}
		// [KIT_OWN_LOOK] Whether its own look shows in play, the engine's on
		// every type with a look (show_of() marks it hidden; the clients
		// draw it faded in edit mode). Off hides only the look: its
		// collision is its own (a mover's box still carries players while
		// solid), the entities under it are drawn as ever
		if(t.decl.get("look").is_object()){
			json::Value ps = t.decl.get("params");
			if(!ps.is_object())
				ps = json::object();
			if(!ps.get("own_look").is_undefined()){
				why = name+": \"own_look\" is Kit's parameter on a type with "
						"a look";
				return false;
			}
			json::Value o = json::object();
			o.set("type", "bool");
			o.set("default", true);
			o.set("cat", "look");
			ps.set("own_look", o);
			t.decl.set("params", ps);
			kit_param_about("own_look", "Off: its look is not drawn in play "
					"(faded in edit mode); its collision stays.");
		}
		// [KIT_ENT_PERF_2] Whether the clients draw its look and those of the
		// entities under it as one model moving as a whole (show_of()'s merge,
		// client_lua/merge.lua): a unit of parts, a draw where it was one a part
		if(t.decl.get("look").is_object()){
			json::Value ps = t.decl.get("params");
			if(!ps.is_object())
				ps = json::object();
			if(!ps.get("merge_parts").is_undefined()){
				why = name+": \"merge_parts\" is Kit's parameter on a type with "
						"a look";
				return false;
			}
			json::Value o = json::object();
			o.set("type", "bool");
			o.set("default", false);
			o.set("cat", "look");
			ps.set("merge_parts", o);
			t.decl.set("params", ps);
			kit_param_about("merge_parts", "On: its look and those under it drawn "
					"as one model (fewer draws); a part that changes is drawn apart "
					"till it is still again.");
		}
		// [KIT_PARAM_CATEGORIES] Which of the inspector's categories a
		// parameter is under. Another value does not stop the type: warned
		// of and treated as none (behaviour)
		json::Value cat_ps = t.decl.get("params");
		if(cat_ps.is_object()){
			std::vector<ss_> bad_cats;
			for(json::Iterator it(cat_ps); it; ++it){
				if(!(*it).is_object() || (*it).get("cat").is_undefined())
					continue;
				const json::Value &c = (*it).get("cat");
				if(!c.is_string() || (c.as_string() != "behaviour" &&
						c.as_string() != "hud" && c.as_string() != "look" &&
						c.as_string() != "physics" && c.as_string() != "advanced"))
					bad_cats.push_back(it.key());
			}
			for(const ss_ &k : bad_cats){
				log_w(MODULE, "%s: parameter %s: cat %s is none of behaviour, "
						"hud, look, physics, advanced: treated as behaviour",
						cs(name), cs(k), cs(cat_ps.get(k).get("cat").stringify()));
				json::Value p = cat_ps.get(k);
				p.set("cat", "behaviour");
				cat_ps.set(k, p);
			}
			if(!bad_cats.empty())
				t.decl.set("params", cat_ps);
		}
		t.owns_voxel = t.decl.get("owns_voxel").is_true();
		// [KIT_INPUT_ACTIONS] {{name =, key =, label =}...}: strings, each
		// a value or "param:<name>"
		const json::Value &acts = t.decl.get("actions");
		if(!acts.is_undefined()){
			bool ok = acts.is_array() && acts.size() <= MAX_TYPE_ACTIONS;
			for(unsigned i = 0; ok && i < acts.size(); i++){
				// ([KIT_SMALL_PIECES] mouse: a button doing it too)
				const json::Value &m = acts.at(i).get("mouse");
				ok = acts.at(i).is_object() && acts.at(i).get("name").is_string() &&
						(m.is_undefined() || (m.is_string() && (m.as_string() == "left" ||
						m.as_string() == "right" || m.as_string() == "middle")));
			}
			if(!ok){
				why = name+": actions is a list of at most "+
						itos(MAX_TYPE_ACTIONS)+" {name = , key = , label = , mouse = "
						"\"left\"|\"right\"|\"middle\"}";
				return false;
			}
		}
		// [KIT_SMALL_PIECES] client_params = {"name"...}: those parameters'
		// values in its client part (show_of()'s params), opted in
		{
			const json::Value &cp = t.decl.get("client_params");
			bool ok = cp.is_undefined() || (cp.is_array() && cp.size() <= 32);
			for(unsigned i = 0; ok && i < cp.size(); i++)
				ok = cp.at(i).is_string() &&
						!t.decl.get("params").get(cp.at(i).as_string()).is_undefined();
			if(!ok){
				why = name+": client_params is a list of at most 32 of its "
						"parameters' names";
				return false;
			}
		}
		const json::Value &ver = t.decl.get("version");
		if(!ver.is_undefined() && (!ver.is_number() ||
				ver.as_number() != std::floor(ver.as_number()) ||
				ver.as_number() < 1 || ver.as_number() > 1e9)){
			why = name+": its version is a whole number from 1";
			return false;
		}
		t.version = ver.is_number() ? (int64_t)ver.as_number() : 1;
		const json::Value &kids = t.decl.get("children");
		if(!kids.is_undefined() && (!kids.is_number() || kids.as_number() < 1 ||
				kids.as_number() > MAX_BUILT_MOST)){
			why = name+": its children is a number from 1 to "+itos(MAX_BUILT_MOST);
			return false;
		}
		t.children = kids.is_number() ? (size_t)kids.as_number() : MAX_BUILT;
		t.inventory = t.decl.get("inventory").is_true();
		// spawn = true, or ([KIT] stage 4d) the bool parameter whose value
		// says whether the instance places players
		t.spawn = t.decl.get("spawn").is_true() ||
				t.decl.get("spawn").is_string();
		if(t.decl.get("spawn").is_string()){
			t.spawn_param = t.decl.get("spawn").as_string();
			if(jstr(t.decl.get("params").get(t.spawn_param), "type") != "bool"){
				why = name+": its spawn names no bool parameter";
				return false;
			}
		}
		t.between_plays = t.decl.get("between_plays").is_true();
		t.root = t.decl.get("root").is_true();
		t.no_position = t.decl.get("no_position").is_true();
		t.world = t.decl.get("world").is_true();
		t.environment = t.decl.get("environment").is_true();
		t.single = t.decl.get("single").is_true();
		t.builds = t.decl.get("builds").is_true();
		for(const char *h : {"inventory_count", "inventory_add",
				"inventory_take", "inventory_list"})
			if(t.inventory && !t.handlers.count(h)){
				why = name+": an inventory provider has "+h;
				return false;
			}
		// The app's defaults for its parameters, over the type's own
		json::Value params = t.decl.get("params").deepcopy();
		const json::Value &defs = m_defaults.get(name);
		if(defs.is_object() && params.is_object())
			for(json::Iterator it(defs); it; ++it){
				const ss_ bad = !params.get(it.key()).is_object() ?
						"not a parameter of it" :
						check_param(params.get(it.key()), *it);
				if(!bad.empty()){
					log_w(MODULE, "The app's default for %s's %s left out: %s",
							cs(name), cs(it.key()), cs(bad));
					continue;
				}
				json::Value p = params.get(it.key());
				p.set("default", *it);
				params.set(it.key(), p);
				t.decl.set("params", params);
			}
		// zone, volume and grants name position parameters of the type's own
		for(auto k : {std::make_pair("zone", &t.zone),
				std::make_pair("volume", &t.volume),
				std::make_pair("grants", &t.grants),
				std::make_pair("region", &t.region),
				std::make_pair("voxel_box", &t.voxel_box),
				std::make_pair("world_region", &t.world_region)}){
			const ss_ pn = jstr(t.decl, k.first);
			if(pn.empty())
				continue;
			// [KIT_ZONE_SHAPES] zone = "look": the entity's look its zone
			if(k.second == &t.zone && pn == "look"){
				t.zone = pn;
				continue;
			}
			if(jstr(t.decl.get("params").get(pn), "type") != "position"){
				why = name+": its "+k.first+" names no position parameter";
				return false;
			}
			*k.second = pn;
		}
		// A grant's state is shown on the clients ([KIT] stage 4e2: where a
		// player may dig or place)
		if(!t.grants.empty()){
			t.shared.insert("dig");
			t.shared.insert("place");
		}
		// A region's too ([KIT] stage 4j: the clients say why before asking)
		if(!t.region.empty())
			for(const char *k : {"enabled", "owners", "rules", "size"})
				t.shared.insert(k);
		// A look's extent is a position parameter's too
		const ss_ lx = jstr(t.decl.get("look"), "extent");
		if(!lx.empty() && jstr(t.decl.get("params").get(lx), "type") !=
				"position"){
			why = name+": its look's extent names no position parameter";
			return false;
		}
		// [KIT_SYMMETRY] What its parameters are in space (api.h): declared,
		// and its boxes' by what they are
		{
			const json::Value &sp = t.decl.get("space");
			if(!sp.is_undefined() && !sp.is_object()){
				why = name+": space is {<param> = <kind>}";
				return false;
			}
			for(json::Iterator it(sp); it; ++it){
				const ss_ k = (*it).is_string() ? (*it).as_string() : "";
				const ss_ pt = jstr(t.decl.get("params").get(it.key()), "type");
				if(k != "world" && k != "offset" && k != "rotation" &&
						k != "mirror" && k != "box" && k != "cells"){
					why = name+": space's "+it.key()+": world, offset, rotation, "
							"mirror, box or cells";
					return false;
				}
				if(pt != (k == "mirror" ? "bool" : "position")){
					why = name+": space's "+it.key()+" names no "+(k == "mirror" ?
							"bool" : "position")+" parameter";
					return false;
				}
				t.space[it.key()] = k;
			}
			for(const ss_ &b : {t.zone == "look" ? ss_() : t.zone, t.region,
					t.grants, lx})
				if(!b.empty() && !t.space.count(b))
					t.space[b] = "box";
			for(const ss_ &b : {t.volume, t.voxel_box, t.world_region})
				if(!b.empty() && !t.space.count(b))
					t.space[b] = "cells";
		}
		t.reads_voxels = t.decl.get("reads_voxels").is_true();
		t.world_voxels = t.decl.get("world_voxels").is_true();
		if(t.reads_voxels && t.voxel_box.empty()){
			why = name+": reads_voxels reads its voxel_box, and it has none";
			return false;
		}
		if(!t.volume.empty() && !t.owns_voxel){
			why = name+": a volume is the voxels it owns (owns_voxel)";
			return false;
		}
		m_types[name] = t;
		m_types_gen++;
		log_i(MODULE, "Component type %s version %lli: inputs %zu, outputs "
				"%zu, %s%s%s", cs(name), (long long)t.version, t.inputs.size(),
				t.outputs.size(), t.usable ? "usable" : "not usable",
				t.owns_voxel ? ", owns its voxel" : "",
				t.inventory ? ", an inventory provider" : "");
		return true;
	}

	// ---- The tree

	// [KIT_NO_WORLD_TYPES] Whether all its types say no_position (api.h)
	bool Module::no_position(const Entity &e)
	{
		if(e.comps.empty() || !e.kind.empty())
			return false;
		for(const Instance &in : e.comps){
			// [KIT_PREFAB_ROOT] a copy's root has a place by its prefab: one
			// with none has no position as these have
			if(in.type == PREFAB_ROOT && !e.has_pos)
				continue;
			auto t = m_types.find(in.type);
			if(t == m_types.end() || !t->second.no_position)
				return false;
		}
		return true;
	}

	// [KIT_PANEL_PARENT] A UI element: no position and a `ui` (not a flag's or
	// an arena's, which stand in the world); is_panel: one of kind "panel",
	// which those under it are laid out in
	bool Module::is_ui_element(const Entity &e)
	{
		if(!no_position(e))
			return false;
		for(const Instance &in : e.comps)
			if(m_types[in.type].decl.get("ui").is_object())
				return true;
		return false;
	}
	bool Module::is_panel(const Entity &e)
	{
		if(!no_position(e))
			return false;
		for(const Instance &in : e.comps){
			const json::Value &d = m_types[in.type].decl.get("ui");
			if(d.is_object())
				return jstr(d, "kind") == "panel";
		}
		return false;
	}
	// The panel a UI element is in: its parent if one, 0 none.
	// [KIT_GUIDE_BOTS_2] Or the panel its `hud_panel` names (kit/goal's: a
	// goal has a place, so no panel is its parent)
	uint64_t Module::panel_of(const Entity &e)
	{
		auto it = m_entities.find(e.parent);
		if(it != m_entities.end() && is_panel(it->second))
			return e.parent;
		for(const Instance &in : e.comps){
			const json::Value &v = in.params.get("hud_panel");
			auto pi = v.is_number() ? m_entities.find((uint64_t)std::max(0.0,
					v.as_number())) : m_entities.end();
			if(pi != m_entities.end() && is_panel(pi->second))
				return pi->first;
		}
		return 0;
	}

	// [KIT_PREFAB_ROOT] Whether it is a placed prefab's root
	bool Module::is_root(const Entity &e)
	{
		if(!e.prefab.is_object())
			return false;
		for(const Instance &in : e.comps)
			if(in.type == PREFAB_ROOT)
				return true;
		return false;
	}

	// [KIT_COMPONENTS] Whether a type goes on an entity through the inspector's
	// Add component: one without a place (api.h)
	bool Module::addable(const ss_ &type)
	{
		const auto t = m_types.find(type);
		if(t == m_types.end())
			return false;
		const json::Value &c = t->second.decl.get("component");
		return c.is_boolean() ? c.as_boolean() : t->second.placeable ||
				(t->second.no_position && !t->second.decl.get("ui").is_object());
	}

	// [KIT_SCENE_PACKAGES] A UI element on the root (under the app, or under
	// a panel there): every scene's, a node in each (Entity::nodes) drawn
	// for the players there, pressed from any of them
	bool Module::root_ui(const Entity &e)
	{
		if(e.has_pos || !e.kind.empty() || !is_ui_element(e))
			return false;
		uint64_t id = e.parent;
		for(int i = 0; i < 16 && id; i++){
			if(id == 1)
				return true;
			auto it = m_entities.find(id);
			if(it == m_entities.end() || !is_panel(it->second))
				return false;
			id = it->second.parent;
		}
		return false;
	}

	// Each node an entity has (its scene's; a root UI element's in each)
	void Module::each_node(const Entity &e, const std::function<void(magic::Node*)> &f)
	{
		if(e.node){
			main_context::access(m_server, scene_of(e), [&](magic::Scene *sc){
				if(magic::Node *n = sc->GetNode(e.node))
					f(n);
			});
		}
		for(auto &sn : e.nodes){
			auto s = m_host.scenes.find(sn.first);
			if(s == m_host.scenes.end())
				continue;
			main_context::access(m_server, s->second, [&](magic::Scene *sc){
				if(magic::Node *n = sc->GetNode(sn.second))
					f(n);
			});
		}
	}

	main_context::SceneReference Module::scene_of(const Entity &e, ss_ *name)
	{
		uint64_t id = e.parent;
		for(int i = 0; i < 64 && id; i++){
			auto it = m_entities.find(id);
			if(it == m_entities.end())
				return nullptr;
			if(it->second.kind == "scene"){
				auto s = m_host.scenes.find(it->second.name);
				if(name)
					*name = it->second.name;
				return s == m_host.scenes.end() ? nullptr : s->second;
			}
			id = it->second.parent;
		}
		return nullptr;
	}

	// A row's turn, as kept: yaw always, the others when it has them
	void Module::row_turn(json::Value &row, double yaw, double pitch, double roll)
	{
		row.set("yaw", norm_yaw(yaw));
		if(pitch != 0 || row.get("pitch").is_number())
			row.set("pitch", norm_yaw(pitch));
		if(roll != 0 || row.get("roll").is_number())
			row.set("roll", norm_yaw(roll));
	}

	// The frame the entities under id are in: its place in the world,
	// moved by what its look carries (kit/mover's offset while out: they
	// go where it goes, at once, as its box does for the players); the
	// world's for a scene, the root or one with no position
	void Module::frame_of(uint64_t id, double o[3], Turn &q, int depth)
	{
		o[0] = o[1] = o[2] = 0;
		q = Turn();
		auto it = m_entities.find(id);
		if(it == m_entities.end() || !it->second.has_pos ||
				depth > MAX_NEST + 2)
			return;
		const Entity &e = it->second;
		world_of(e, o, &q, depth + 1);
		for(const Instance &in : e.comps){
			auto ti = m_types.find(in.type);
			if(ti == m_types.end())
				continue;
			const json::Value &d = ti->second.decl.get("look");
			const ss_ key = d.is_object() ? jstr(d, "state") : ss_();
			if(key.empty() || !in.state.get(key).is_true() ||
					!d.get("when").is_object() ||
					d.get("when").get("offset").is_undefined())
				continue;
			const json::Value off = look_of(in, d).get("when").get("offset");
			if(!pos_ok(off))
				continue;
			double v[3] = {off.at(0u).as_number(), off.at(1u).as_number(),
					off.at(2u).as_number()};
			q.apply(v);
			for(int k = 0; k < 3; k++)
				o[k] += v[k];
			break;
		}
	}

	// [KIT_MOVING_OBJECTS] A free object's motion: a function of the round's time
	// (motion_t()), so that the clients compute the same and no pose is sent. On each
	// side it is the object's place and turn over its row's; move.lua's M.link_at says
	// the same in the world, and that is the one a body steps with. Running only.
	// [KIT_COMPONENTS] kit/wave's parameters when this entity's object moves; nullptr:
	// it is where its row says
	// [KIT_VEHICLE_MOVEMENTS] Built each tick by sync_motions(): kit/wave's and
	// kit/course's parameters together, and a steered one's track
	const json::Value* Module::motion_of(const Entity &e)
	{
		if(!m_session.running)
			return nullptr;
		auto it = m_motions.find(e.id);
		return it == m_motions.end() ? nullptr : &it->second;
	}

	// A free root's wave and course, one table as move.lua's M.wave reads it (an
	// object; empty: neither moves it)
	json::Value Module::timed_motion(const Entity &e)
	{
		json::Value m = json::object();
		if(!is_root(e) || !m_free_objects.count(e.id))
			return m;
		for(const Instance &in : e.comps){
			const json::Value &p = in.params;
			if(in.type == WAVE_TYPE){
				bool any = false;
				for(const char *k : {"wave_roll", "wave_pitch", "wave_yaw", "wave_heave"})
					any = any || (row_num(p, k) != 0 &&
							row_num(p, (ss_(k)+"_period").c_str()) > 0);
				if(any)
					for(json::Iterator it(p); it; ++it)
						m.set(it.key(), *it);
			} else if(in.type == COURSE_TYPE){
				const json::Value &c = p.get("course");
				if(row_num(p, "course_time") > 0 && pos_ok(c) && (c.at(0u).as_number() != 0
						|| c.at(1u).as_number() != 0 || c.at(2u).as_number() != 0)){
					m.set("course", c);
					m.set("course_time", p.get("course_time"));
				}
			}
		}
		return m;
	}

	// What a call of n steps that ran past (or near) its budget does to t: what
	// it is now, for the log
	ss_ Module::throttle_hit(Throttle &t, int n)
	{
		t.calm = 0;
		if(n > 1){
			t.cap = std::max(1, n / 2);
		} else {
			t.cap = 1;
			t.wait = std::min(THROTTLE_WAIT_MAX, std::max(1, t.wait * 2));
			t.skip = t.wait;
		}
		return "throttled to "+itos(t.cap)+" step"+(t.cap > 1 ? "s" : "")+" a call"+
				(t.wait ? ", tried every "+itos(t.wait + 1)+" ticks" : ss_());
	}
	// A call that went through, `used` of its `slice`, `full` steps a call
	// unthrottled: whether t has just come back to full steps
	bool Module::throttle_ok(Throttle &t, int64_t used, int64_t slice, int full)
	{
		if(!t.cap)
			return false;
		if(used * 4 > slice){
			t.calm = 0;
			return false;
		}
		if(++t.calm < THROTTLE_CALM)
			return false;
		t.calm = 0;
		if(t.wait)
			t.wait /= 2;
		else
			t.cap *= 2;
		if(t.wait || t.cap < full)
			return false;
		t = Throttle();
		return true;
	}

	// [KIT_PLAYER_PARAMS] Play's values of entity id's component of a type over
	// p: c:set_param's for everyone, then the player's own (0: none)
	void Module::play_over(json::Value &p, uint64_t id, const ss_ &type, uint64_t player)
	{
		auto over = [&](const std::map<ss_, json::Value> &m){
			for(auto &kv : m)
				if(kv.first.size() > type.size() && kv.first[type.size()] == '|' &&
						kv.first.compare(0, type.size(), type) == 0)
					p.set(kv.first.substr(type.size() + 1), kv.second);
		};
		auto pp = m_play_params.find(id);
		if(pp != m_play_params.end())
			over(pp->second);
		auto pl = player ? m_player_params.find(player) : m_player_params.end();
		if(pl == m_player_params.end())
			return;
		auto vi = pl->second.vals.find(id);
		if(vi != pl->second.vals.end())
			over(vi->second);
	}

	void Module::add_key(Drive &d, std::array<double, 7> key, double now)
	{
		for(int k = 1; k < 7; k++){
			const double f = k < 4 ? 1000 : 100;
			key[k] = std::round(key[k] * f) / f + 0.0;
		}
		if(!d.keys.empty() && key[0] < d.keys.back()[0] + (d.keys.size() > 1 ?
				TRACK_SPACING : 1))
			return;
		d.keys.push_back(key);
		while(d.keys.size() > 2 && d.keys[1][0] < (now - TRACK_KEEP) * 1000)
			d.keys.pop_front();
	}

	// A track's pose at t (s); false: no key yet
	bool Module::track_at(const std::deque<std::array<double, 7>> &k, double t, double v[6])
	{
		if(k.empty())
			return false;
		const double ms = t * 1000;
		size_t lo = 0, hi = k.size() - 1;
		if(ms <= k[0][0]){
			for(int i = 0; i < 6; i++)
				v[i] = k[0][i + 1];
			return true;
		}
		while(lo < hi){
			const size_t mid = (lo + hi + 1) / 2;
			if(k[mid][0] <= ms)
				lo = mid;
			else
				hi = mid - 1;
		}
		const std::array<double, 7> *a = &k[lo], *b = nullptr;
		double u = 0;
		if(lo + 1 < k.size()){
			b = &k[lo + 1];
			u = (ms - (*a)[0]) / ((*b)[0] - (*a)[0]);
		} else if(lo > 0){
			b = &k[lo];
			a = &k[lo - 1];
			u = (std::min(ms, (*b)[0] + 500) - (*a)[0]) / ((*b)[0] - (*a)[0]);
		}
		for(int i = 0; i < 6; i++){
			if(!b){
				v[i] = (*a)[i + 1];
				continue;
			}
			double d = (*b)[i + 1] - (*a)[i + 1];
			if(i >= 3)
				d -= 360 * std::floor((d + 180) / 360);
			v[i] = (*a)[i + 1] + d * u;
		}
		return true;
	}

	// The motions of this tick: each free root's wave and course, each steered
	// movement's drive (made at its first tick in play, gone with it)
	void Module::sync_motions()
	{
		m_motions.clear();
		if(!m_session.running){
			m_drives.clear();
			m_bot_bodies.clear();
			return;
		}
		for(auto &f : m_free_objects){
			auto it = m_entities.find(f.first);
			if(it == m_entities.end())
				continue;
			json::Value m = timed_motion(it->second);
			if(m.size())
				m_motions[f.first] = m;
		}
		// Steered: a movement on a free root, or under what moves (a parent first)
		std::map<uint64_t, int> memo;
		std::function<bool(uint64_t, int)> moving = [&](uint64_t id, int depth) -> bool {
			auto it = m_entities.find(id);
			if(it == m_entities.end() || depth > MAX_NEST + 2)
				return false;
			auto mi = memo.find(id);
			if(mi != memo.end())
				return mi->second != 0;
			const Entity &e = it->second;
			// ([KIT_GUIDE_BOTS_2] a bot waiting for its round, unplaced, none)
			const bool steered = e.has_pos && steerable(e) && (m_free_objects.count(e.id) ||
					moving(e.parent, depth + 1) || creature_movement(e));
			const bool r = steered || m_motions.count(id) || moving(e.parent, depth + 1);
			memo[id] = steered ? 2 : r ? 1 : 0;
			return r;
		};
		for(auto &p : m_entities)
			moving(p.first, 0);
		for(auto it = m_drives.begin(); it != m_drives.end();){
			auto mi = memo.find(it->first);
			if(mi == memo.end() || mi->second != 2)
				it = m_drives.erase(it);
			else
				++it;
		}
		AtRest rest(m_at_rest);
		for(auto &mp : memo){
			if(mp.second != 2)
				continue;
			const Entity &e = m_entities[mp.first];
			Drive &d = m_drives[e.id];
			const Instance *mv = movement_on(e);
			if(!d.gen){
				d.gen = ++m_drive_gen;
				scene_of(e, &d.scene);
				d.t = motion_t(d.scene);
				json::Value pos = json::array();
				// [KIT_CREATURES_8A] a creature steps in the world
				double w[3] = {e.pos[0], e.pos[1], e.pos[2]};
				Turn wq = Turn::of(e);
				d.creature = creature_movement(e);
				d.bot = d.creature && is_bot(e);
				if(d.creature){
					AtRest rest(m_at_rest);
					world_of(e, w, &wq);
				}
				pos.append(w[0]);
				pos.append(w[1] - 0.5);
				pos.append(w[2]);
				d.state.set("pos", pos);
				d.state.set("yaw", d.creature ? wq.yaw() : e.yaw);
				add_key(d, {{std::floor(d.t * 1000), e.pos[0], e.pos[1], e.pos[2],
						e.yaw, e.pitch, e.roll}}, d.t);
				log_i(MODULE, "Entity %s's %s steps in play", cs(itos(e.id)),
						cs(mv->type));
			}
			d.type = mv->type;
			d.params = move_params(e, *mv, d.scene);
			// [KIT_BOT_DRIVE] a driving bot: the players' movement, as a body's
			// (body_movement()), c:speed's factor on it
			const ss_ car = d.bot ? bot_car(e, d.scene) : ss_();
			d.car = !car.empty();
			if(d.car){
				d.type = car;
				d.params = params_of(car, scene_instance(car, d.scene));
				const json::Value &g = d.params.get("gravity");
				const double gf = env_gravity(d.scene);
				const double sf = m_bot_bodies[e.id].speed;
				if(g.is_number() && gf != 1)
					d.params.set("gravity", g.as_number() * gf);
				if(sf != 1 && d.params.get("speed").is_number())
					d.params.set("speed", d.params.get("speed").as_number() * sf);
				d.params = json::load_string(d.params.stringify().c_str());
			}
			// [KIT_AIRSHIPS] a ship's parts summed for its movement
			if(hull_of(e) && m_free_objects.count(e.id)){
				const json::Value parts = ship_parts(e.id);
				d.params.set("parts", parts);
				const ss_ ps = parts.stringify();
				if(ps != d.parts){
					d.parts = ps;
					log_i(MODULE, "[KIT_AIRSHIPS] entity %s's parts: mass %g, thrust %g, "
							"lift %g, %i engines", cs(itos(e.id)), row_num(parts, "mass"),
							row_num(parts, "thrust"), row_num(parts, "lift"),
							(int)row_num(parts, "engines"));
				}
			}
			// On a free object's deck: the nearest moving free root it is under
			d.deck = 0;
			for(auto pi = m_entities.find(e.parent); pi != m_entities.end() &&
					!d.deck; pi = m_entities.find(pi->second.parent))
				if(m_free_objects.count(pi->first))
					d.deck = pi->first;
			json::Value m = m_free_objects.count(e.id) ? timed_motion(e) : json::object();
			m.set("track", (int64_t)e.id);
			double o[3], a, b, c;
			Turn pq;
			frame_of(e.parent, o, pq);
			pq.angles(a, b, c);
			json::Value fr = json::array();
			for(double x : {o[0], o[1], o[2], a, b, c})
				fr.append(x);
			m.set("frame", fr);
			m_motions[e.id] = m;
		}
	}

	// A movement's parameters, play's (c:set_param) over the row's, the scene's
	// gravity and sea level in ([KIT_PLAYER_PARAMS] a rider's own over play's)
	json::Value Module::move_params(const Entity &e, const Instance &in, const ss_ &scene,
			bool env, uint64_t player)
	{
		json::Value p = params_of(in.type, &in);
		play_over(p, e.id, in.type, player);
		// (a body's gravity is body_movement()'s)
		const json::Value &g = p.get("gravity");
		const double f = env ? env_gravity(scene) : 1;
		if(g.is_number() && f != 1)
			p.set("gravity", g.as_number() * f);
		if(p.get("water_level").is_number() && jstr(p, "water") == "world")
			if(World *w = world_named(scene))
				p.set("water_level", w->wp.sea_level + 0.5);
		return json::load_string(p.stringify().c_str());
	}

	// [KIT_PAUSE_ALONE] A scene's own clock: the round's less the time it was
	// paused (pause_tick()), so what it times stops while it is. Running only
	// (play() starts them all at the round's)
	int64_t Module::scene_lag(const ss_ &scene)
	{
		auto it = m_pauses.find(scene);
		if(it == m_pauses.end())
			return 0;
		return it->second.lag + (it->second.since ? now_us() - it->second.since : 0);
	}

	// The scene an entity is in: a player's their client's, else its scene
	// entity's ("": none)
	ss_ Module::scene_name_of(const Entity &e)
	{
		if(e.kind == "player")
			if(const size_t peer = peer_of_player(e.id))
				return m_peers[peer].scene;
		ss_ s;
		scene_of(e, &s);
		return s;
	}

	bool Module::in_paused(const Entity &e)
	{
		for(auto &p : m_pauses)
			if(p.second.since)
				return paused(scene_name_of(e));
		return false;
	}

	// v and q, an object's place and turn in its parent, as its motion has them at t
	void Module::moved_local(const json::Value &m, double t, double v[3], Turn &q)
	{
		// [KIT_VEHICLE_MOVEMENTS] a steered one's place and turn: its track's
		if(m.get("track").is_number()){
			auto di = m_drives.find((uint64_t)m.get("track").as_number());
			double k[6];
			if(di != m_drives.end() && track_at(di->second.keys, t, k)){
				v[0] = k[0], v[1] = k[1], v[2] = k[2];
				q = Turn::of(k[3], k[4], k[5]);
			}
		}
		const Turn wave = Turn::of(swing(m, "wave_yaw", t), swing(m, "wave_pitch", t),
				swing(m, "wave_roll", t));
		double add[3] = {0, swing(m, "wave_heave", t), 0};
		const double ct = row_num(m, "course_time");
		const json::Value &c = m.get("course");
		if(ct > 0 && pos_ok(c)){
			double u = t / ct;
			u -= 2 * std::floor(u / 2);
			u = u > 1 ? 2 - u : u;
			for(unsigned k = 0; k < 3; k++)
				add[k] += c.at(k).as_number() * u;
		}
		const json::Value &pv = m.get("pivot");
		if(pos_ok(pv)){
			double turned[3] = {pv.at(0u).as_number(), pv.at(1u).as_number(),
					pv.at(2u).as_number()};
			wave.apply(turned);
			for(unsigned k = 0; k < 3; k++)
				add[k] += pv.at(k).as_number() - turned[k];
		}
		q.apply(add);
		for(int k = 0; k < 3; k++)
			v[k] += add[k];
		q = q * wave;
	}

	// An entity's place and turn in the world, moved by its motion and its parents'
	void Module::world_of(const Entity &e, double w[3], Turn *wq,
			int depth)
	{
		double o[3];
		Turn pq;
		frame_of(e.parent, o, pq, depth);
		double v[3] = {e.pos[0], e.pos[1], e.pos[2]};
		Turn own = Turn::of(e);
		if(!m_at_rest)
			if(const json::Value *m = motion_of(e))
				moved_local(*m, motion_t(e), v, own);
		pq.apply(v);
		for(int k = 0; k < 3; k++)
			w[k] = o[k] + v[k];
		if(wq)
			*wq = pq * own;
	}

	// What moves it: its own object's motion and those of the objects it is under,
	// each {x, y, z, yaw, pitch, roll (at rest, in the world), parameters}, the nearest
	// first (move.lua's M.link_at; empty: nothing)
	json::Value Module::links_of(const Entity &e)
	{
		AtRest rest(m_at_rest);
		json::Value out = json::array();
		const Entity *at = &e;
		for(int depth = 0; at && depth <= MAX_NEST + 2; depth++){
			if(const json::Value *m = motion_of(*at)){
				double w[3], a, b, c;
				Turn q;
				world_of(*at, w, &q);
				q.angles(a, b, c);
				json::Value l = json::array();
				for(int k = 0; k < 3; k++)
					l.append(w[k]);
				l.append(a);
				l.append(b);
				l.append(c);
				l.append(*m);
				out.append(l);
			}
			auto it = m_entities.find(at->parent);
			at = it == m_entities.end() ? nullptr : &it->second;
		}
		return out;
	}

	bool Module::moves(const Entity &e)
	{
		const Entity *at = &e;
		for(int depth = 0; at && depth <= MAX_NEST + 2; depth++){
			if(motion_of(*at))
				return true;
			auto it = m_entities.find(at->parent);
			at = it == m_entities.end() ? nullptr : &it->second;
		}
		return false;
	}

	// A place and turn in the world as an entity under `parent` has them
	void Module::to_local(uint64_t parent, const double w[3], double l[3],
			const Turn *wq, Turn *lq)
	{
		double o[3];
		Turn pq;
		frame_of(parent, o, pq);
		for(int k = 0; k < 3; k++)
			l[k] = w[k] - o[k];
		const Turn inv = pq.inverse();
		inv.apply(l);
		if(wq && lq)
			*lq = inv * *wq;
	}

	// [KIT_FREE_ROTATION] Where a zone's or a region's box is: its corner
	// cell's middle and its turn. Level (no turn in the world) it stays on
	// voxel_p's cell
	void Module::box_frame(const Entity &e, double o[3], Turn &q)
	{
		world_of(e, o, &q);
		if(q.none())
			for(int k = 0; k < 3; k++)
				o[k] = std::floor(o[k]);
	}

	// Whether a point (a cell's middle is its whole coordinates) is in a box
	// of n cells from that corner, along its turned axes
	bool Module::box_holds(const double o[3], const Turn &q, const int n[3],
			const double p[3])
	{
		double l[3] = {p[0] - o[0], p[1] - o[1], p[2] - o[2]};
		q.inverse().apply(l);
		for(int k = 0; k < 3; k++){
			const double c = std::floor(l[k] + 0.5);
			if(c < 0 || c >= n[k])
				return false;
		}
		return true;
	}

	bool Module::in_outline(const sv_<double> &q, double x, double y)
	{
		bool inside = false;
		const size_t n = q.size() / 2;
		for(size_t i = 0, j = n - 1; i < n; j = i++)
			if((q[2 * i + 1] > y) != (q[2 * j + 1] > y) && x < q[2 * i] +
					(y - q[2 * i + 1]) * (q[2 * j] - q[2 * i]) /
					(q[2 * j + 1] - q[2 * i + 1]))
				inside = !inside;
		return inside;
	}

	// How far a point is from a zone's shape, squared (0: in it)
	double Module::zone_d2(const ZoneShape &z, const double p[3])
	{
		double l[3] = {p[0] - z.o[0], p[1] - z.o[1], p[2] - z.o[2]};
		z.q.inverse().apply(l);
		if(z.kind == 's'){
			const double d = std::sqrt(l[0] * l[0] + l[1] * l[1] + l[2] * l[2]) - z.r;
			return d > 0 ? d * d : 0;
		}
		if(z.kind != 'p'){
			double d2 = 0;
			for(int k = 0; k < 3; k++){
				const double d = l[k] < z.a[k] ? z.a[k] - l[k] : l[k] > z.b[k] ?
						l[k] - z.b[k] : 0;
				d2 += d * d;
			}
			return d2;
		}
		const double dz = std::max(0.0, std::fabs(l[2]) - z.r);
		if(in_outline(z.pts, l[0], l[1]))
			return dz * dz;
		double best = 1e300;
		const size_t n = z.pts.size() / 2;
		for(size_t i = 0, j = n - 1; i < n; j = i++){
			const double ax = z.pts[2 * j], ay = z.pts[2 * j + 1];
			const double ex = z.pts[2 * i] - ax, ey = z.pts[2 * i + 1] - ay;
			const double ll = ex * ex + ey * ey;
			double t = ll > 0 ? ((l[0] - ax) * ex + (l[1] - ay) * ey) / ll : 0;
			t = std::max(0.0, std::min(1.0, t));
			const double dx = ax + ex * t - l[0], dy = ay + ey * t - l[1];
			best = std::min(best, dx * dx + dy * dy);
		}
		return dz * dz + best;
	}

	// Whether a box in the world (a body's) overlaps a zone's shape. Boxes:
	// their faces' six axes (with the bounds the caller tested first).
	// simplified: no edge-against-edge axes (a box a hair off along a
	// diagonal may meet a turned one); a polygon turned off the world's x
	// and y meets the box round the body's box as it sees it
	bool Module::zone_box(const ZoneShape &z, const double lo[3], const double hi[3])
	{
		if(z.kind == 's'){
			double d2 = 0;
			for(int k = 0; k < 3; k++){
				const double c = std::max(lo[k], std::min(hi[k], z.o[k]));
				d2 += (c - z.o[k]) * (c - z.o[k]);
			}
			return d2 < z.r * z.r;
		}
		double la[3] = {1e300, 1e300, 1e300}, lb[3] = {-1e300, -1e300, -1e300};
		const Turn inv = z.q.inverse();
		for(int c = 0; c < 8; c++){
			double v[3];
			for(int k = 0; k < 3; k++)
				v[k] = ((c >> k & 1) ? hi[k] : lo[k]) - z.o[k];
			inv.apply(v);
			for(int k = 0; k < 3; k++)
				la[k] = std::min(la[k], v[k]), lb[k] = std::max(lb[k], v[k]);
		}
		if(z.kind != 'p'){
			for(int k = 0; k < 3; k++)
				if(lb[k] <= z.a[k] || la[k] >= z.b[k])
					return false;
			return true;
		}
		if(lb[2] <= -z.r || la[2] >= z.r)
			return false;
		// The rectangle and the outline: a point of it in the rectangle, the
		// rectangle's middle in it, or an edge through the rectangle
		const size_t n = z.pts.size() / 2;
		for(size_t i = 0; i < n; i++)
			if(z.pts[2 * i] > la[0] && z.pts[2 * i] < lb[0] &&
					z.pts[2 * i + 1] > la[1] && z.pts[2 * i + 1] < lb[1])
				return true;
		if(in_outline(z.pts, (la[0] + lb[0]) / 2, (la[1] + lb[1]) / 2))
			return true;
		for(size_t i = 0, j = n - 1; i < n; j = i++){
			const double ax = z.pts[2 * j], ay = z.pts[2 * j + 1];
			const double d[2] = {z.pts[2 * i] - ax, z.pts[2 * i + 1] - ay};
			const double s[2] = {ax, ay};
			double t0 = 0, t1 = 1;
			bool out = false;
			for(int k = 0; k < 2 && !out; k++){
				if(std::fabs(d[k]) < 1e-12){
					out = s[k] <= la[k] || s[k] >= lb[k];
					continue;
				}
				double u = (la[k] - s[k]) / d[k], w = (lb[k] - s[k]) / d[k];
				if(u > w)
					std::swap(u, w);
				t0 = std::max(t0, u);
				t1 = std::min(t1, w);
				out = t0 >= t1;
			}
			if(!out)
				return true;
		}
		return false;
	}

	// Whether a body meets a zone: its bounds first, then its spheres, its
	// box or its point (a point in a box of cells exactly as box_holds has it)
	bool Module::zone_meets(const ZoneShape &z, const BodyShape &s)
	{
		if(z.kind == 'c' && !s.box && s.spheres.empty())
			return box_holds(z.o, z.q, z.n, s.p);
		for(int k = 0; k < 3; k++)
			if(s.hi[k] < z.lo[k] || s.lo[k] > z.hi[k])
				return false;
		for(const auto &c : s.spheres){
			bool near = true;
			for(int k = 0; k < 3 && near; k++)
				near = c[k] + c[3] >= z.lo[k] && c[k] - c[3] <= z.hi[k];
			if(near && zone_d2(z, c.data()) < c[3] * c[3])
				return true;
		}
		if(!s.spheres.empty())
			return false;
		if(s.box)
			return zone_box(z, s.lo, s.hi);
		return zone_d2(z, s.p) <= 0;
	}

	// A row's "pos" and turn, given in the world, made its parent's
	// frame's (on the grid; nothing for a row under a scene)
	void Module::localize(json::Value &row)
	{
		const uint64_t parent = (uint64_t)json::jint(row, "parent", 0);
		auto pi = m_entities.find(parent);
		if(!pos_ok(row.get("pos")) || pi == m_entities.end() ||
				!pi->second.has_pos)
			return;
		double w[3], l[3];
		for(unsigned k = 0; k < 3; k++)
			w[k] = row.get("pos").at(k).as_number();
		const Turn wq = Turn::of(row_num(row, "yaw"), row_num(row, "pitch"),
				row_num(row, "roll"));
		Turn lq;
		to_local(parent, w, l, &wq, &lq);
		json::Value pos = json::array();
		for(int k = 0; k < 3; k++)
			pos.append(grid(l[k]));
		row.set("pos", pos);
		row_turn(row, lq);
	}

	// An authored row as the editors get it: its place and turn the
	// world's
	json::Value Module::world_row(const Entity &e)
	{
		json::Value j = entity_json(e);
		auto pi = m_entities.find(e.parent);
		if(!e.has_pos || pi == m_entities.end() || !pi->second.has_pos)
			return j;
		double w[3], a, b, c;
		Turn q;
		world_of(e, w, &q);
		q.angles(a, b, c);
		json::Value pos = json::array();
		for(int k = 0; k < 3; k++)
			pos.append(w[k]);
		j.set("pos", std::move(pos));
		j.set("yaw", a);
		j.del_key("pitch");
		j.del_key("roll");
		if(b != 0)
			j.set("pitch", b);
		if(c != 0)
			j.set("roll", c);
		return j;
	}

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
		const json::Value es = file_versions(c, c.get("entities"));
		m_pending_ids.clear();
		m_from_dig_zone.clear();
		for(unsigned i = 0; i < es.size(); i++)
			m_pending_ids.insert((uint64_t)json::jint(es.at(i), "id", 0));
		for(unsigned i = 0; i < es.size(); i++){
			Entity e;
			const bool ok = entity_from_json(es.at(i), e, why);
			if(ok && e.kind == "player")
				why = "entity "+itos(e.id)+": a player is not an authored entity";
			else if(ok && m_entities.count(e.id))
				why = "entity "+itos(e.id)+" twice";
			if(!ok || e.kind == "player" || m_entities.count(e.id)){
				m_pending_ids.clear();
				return false;
			}
			m_entities[e.id] = e;
		}
		m_pending_ids.clear();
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
				if(for_start && !m_types[in.type].kept.empty()){
					json::Value st = json::object();
					for(json::Iterator it(in.state); it; ++it)
						if(!m_types[in.type].kept.count(it.key()))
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

	// ---- Hosting

	bool Module::host(const Host &host, ss_ &why)
	{
		if(m_hosted){
			why = "Kit is hosted already";
			log_e(MODULE, "%s", cs(why));
			return false;
		}
		const bool ok = host_u(host, why);
		m_made_by.clear();
		m_not_hosted = ok ? "" : (host.project.empty() ? ss_("the game") :
				"the game "+host.project)+" did not load: "+why;
		// [KIT_GAME_NOT_HOSTED] for the next instance, the app's reload
		// into no game; taken by its init()
		m_server->tmp_store_data("kit:not_hosted", m_not_hosted);
		if(!ok)
			log_e(MODULE, "Not hosted: %s", cs(why));
		return ok;
	}

	// A type in the palette if it loads. The types on each player entity
	// ([KIT] stage 4d) are not placed: at the start (`starting`) they are
	// put on the players instead
	// simplified: a package's player type installed while the server runs
	// is on the players from the next start
	void Module::palette_add(const ss_ &t, bool starting)
	{
		ss_ why;
		if(!load_type(t, why)){
			log_w(MODULE, "Not in the palette: %s", cs(why));
			return;
		}
		const Type &ty = m_types[t];
		// [KIT_PREFAB_ROOT] the editor's place of a prefab makes these
		if(t == PREFAB_ROOT)
			return;
		if(ty.player){
			if(starting)
				m_player_types.push_back(t);
			if(ty.placeable){
				m_palette.insert(t);
				m_types_gen++;
			}
		} else if(ty.world && m_host.world_scene.empty()){
			// [KIT] stage 4e: no World where the app has none
		} else if(!m_host.controls && (ty.decl.get("controls").is_true() ||
				ty.decl.get("movement").is_object() || ty.decl.get("seat").is_true())){
			// [KIT] stage 4h: the controls, the movements and the seats where
			// the app has Kit's controls
		} else {
			m_palette.insert(t);
			m_types_gen++;
		}
	}

	bool Module::host_u(const Host &host, ss_ &why)
	{
		m_host = host;
		if(!host.save){
			why = "no save";
			return false;
		}
		m_store = host.save->store("kit");
		m_kit_store = m_store;
		m_kit_types = m_server->get_module_path(MODULE)+"/types";
		m_author = host.author;
		if(m_author.empty()){
			// The app's id, as an author's name has it
			m_author = m_server->get_app_id().substr(0, 64);
			for(char &c : m_author)
				if(!isalnum((unsigned char)c))
					c = '_';
		}
		if(!name_ok(m_author) || m_author == "kit" || m_author == "local"){
			why = "the app's author is letters, digits and _, not kit or "
					"local: \""+m_author.substr(0, 64)+"\"";
			return false;
		}
		if(!host.defaults.empty()){
			m_defaults = json::load_string(host.defaults.c_str());
			if(!m_defaults.is_object()){
				why = "the parameters' defaults are not a JSON object";
				return false;
			}
		}
		if(!start_box(why)){
			why = "no box: "+why;
			return false;
		}
		log_i(MODULE, "The box is up (%s)", cs(m_box->engine_name()));

		load_packages();
		// Authored: the save's, or the app's file the first time
		ss_ authored;
		bool first = false;
		// [KIT_API_1] a template's maker, for a refusal (a save's is not
		// kept: __save's version is the last to open it)
		ss_ by;
		if(!m_store->get("authored", authored)){
			authored = read_file(host.composition_path);
			if(authored.empty()){
				why = "no composition at "+host.composition_path;
				return false;
			}
			first = true;
			// [KIT_API_1] A newer Buildat's template refused before any of
			// it is stored: its levels, its edits' generators
			const ss_ dir = host.composition_path.substr(0,
					host.composition_path.rfind('/'));
			json::json_error_t merr;
			by = jstr(json::load_file((dir+"/meta.json").c_str(), &merr),
					"buildat_version");
			why = interface::aitta::kit_level_refusal(json::load_string(
					authored.c_str()), by);
			if(why.empty() && host.opens_in_edit)
				read_edits(dir, &why);
			if(!why.empty())
				return false;
			// [KIT_CUSTOM_TYPES] and its template's types
			if(!host.local_types_path.empty())
				import_local_types(host.local_types_path);
			m_made_by = by;
		} else if(storage::Store *s = host.save->store("__save")){
			// [KIT_GAME_NOT_HOSTED] the Buildat that opened the save before
			// this one (builtin/storage's "was")
			s->get("was", m_made_by);
		}
		// [KIT_TEMPLATE_RESET] a later start's from its template again
		if(!first && host.reset_types && !host.local_types_path.empty())
			import_local_types(host.local_types_path);
		load_local_types();
		// [KIT_PROJECT_EXPORT] A template's first start: the rest of an
		// export beside its composition, before the rows load
		// ([KIT_RTS] (4z37zzo) and before the composition: its params may
		// name the export's prefabs and items)
		json::Value edits;
		if(first && host.opens_in_edit){
			const ss_ dir = host.composition_path.substr(0,
					host.composition_path.rfind('/'));
			edits = import_export(dir);
			take_game(dir);
		}
		json::json_error_t err;
		err.line = -1;
		const json::Value c = json::load_string(authored.c_str(), &err);
		if(!c.is_object()){
			why = "the composition is not a JSON object";
			return false;
		}
		if(!load_composition(c, why, by))
			return false;
		single_warn();
		if(m_migrated)
			log_i(MODULE, "%zu bare type names made <author>/<name>",
					m_migrated);
		if(m_renamed)
			log_i(MODULE, "%zu kit/world or kit/world_region components made "
					"kit/terrain or kit/terrain_region", m_renamed);
		if(first || m_migrated || m_renamed || m_upgraded || !m_migrated_objects.empty())
			m_store->set("authored", authored_json().stringify());
		if(!m_migrated_objects.empty())
			m_runtime_dirty = true;
		clear_migrated();
		// The palette: every type of Kit's and of the app's that loads
		for(const ss_ &author : {ss_("kit"), m_author}){
			const ss_ dir = author_path(author);
			if(dir.empty())
				continue;
			for(const auto &n : interface::fs::list_directory(dir)){
				const size_t dot = n.name.rfind(".lua");
				// <name>.client.lua is a type's client part
				if(n.is_directory || dot == ss_::npos ||
						dot + 4 != n.name.size() ||
						n.name.find('.') != dot)
					continue;
				palette_add(author+"/"+n.name.substr(0, dot), true);
			}
		}
		// [KIT] stage 5: and the installed packages'
		for(const auto &pt : m_package_types)
			palette_add(pt.first, true);
		// [KIT_CUSTOM_TYPES] and the project's own
		for(const auto &lt : m_local_types)
			palette_add(lt.first, true);
		std::sort(m_player_types.begin(), m_player_types.end());
		ss_ names;
		for(const ss_ &t : m_palette)
			names += (names.empty() ? "" : " ")+t;
		log_i(MODULE, "The palette: %s", cs(names));
		names.clear();
		for(const ss_ &t : m_player_types)
			names += (names.empty() ? "" : " ")+t;
		log_i(MODULE, "On each player: %s", cs(names));
		load_prefab_palette();
		load_builder_voxels();
		load_items();
		load_sounds();
		if(!host_world(why))
			return false;
		if(edits.is_object())
			import_cells(edits);

		// The session ([KIT] stage 4c): Stopped or Running. A save from
		// before has no row; it ran its components, so it is Running, its
		// start its types' defaults. A fresh save is Running too: an empty
		// composition Running is the same as Stopped, and a builder's Stop
		// is what stops a server
		ss_ runtime, session, start, discarded;
		const bool had_runtime = m_store->get("runtime", runtime);
		json::Value old_aside;
		if(m_store->get("session", session)){
			const json::Value sj = json::load_string(session.c_str());
			// Before [KIT] stage 4d the players' kept items were here
			old_aside = sj.get("aside");
			m_session.running = sj.get("running").is_true();
			m_session.by = jstr(sj, "by");
			for(const char *k : {"round", "restore"}){
				const json::Value &a = sj.get(k);
				for(unsigned i = 0; i < a.size(); i++)
					if(a.at(i).is_string())
						(ss_(k) == "round" ? m_session.round :
								m_session.restore).insert(a.at(i).as_string());
			}
			// [KIT_WORKBENCH_WEB_LOCAL] Still to open the tools: no builder
			// came before a restart (a switch in the page reloads it)
			ss_ ot;
			m_open_tools = !m_session.running &&
					m_store->get("open_tools", ot) && ot == "1";
		} else {
			// [KIT_TEMPLATES] A template's first start: Stopped, the first
			// builder to come in the tools
			m_session.running = !(first && host.opens_in_edit);
			m_open_tools = !m_session.running;
			m_store->set("open_tools", m_open_tools ? "1" : "");
			log_i(MODULE, "%s", m_open_tools ? "A template: Stopped, in edit mode" :
					had_runtime ? "A save from before Play and "
					"Stop: Running, its start its types' defaults" :
					"A fresh save: Running");
			save_session();
		}
		if(m_store->get("start", start)){
			m_start = json::load_string(start.c_str());
			if(!m_start.is_object())
				m_start = json::object();
		}
		if(m_host.persistent){
			// [KIT] stage 6a2: the world as it stands is the game; a round
			// host's copies, marks and discarded builds dropped.
			// simplified: what a component makes (c:spawn) stays play-made
			// for good -- kept, its maker reaching it, the editor not
			// editing it; making it authored would cut its maker off
			size_t n = 0;
			m_store->batch([&](){
				for(const char *pre : {"start:", "marks:"})
					for(const ss_ &k : m_store->list(pre))
						m_store->remove(k), n++;
				m_store->remove("discarded");
			});
			if(n || !m_session.running || !m_session.restore.empty())
				log_i(MODULE, "Persistent: %zu copies and marks dropped, "
						"%zu sections not put back, Running", n,
						m_session.restore.size());
			m_session.running = true;
			m_session.restore.clear();
			save_session();
		}
		for(const ss_ &k : m_store->list("start:"))
			if(!m_session.restore.count(k))
				m_session.copied.insert(k);
		load_marks();
		for(auto &m : m_marks)
			kept_to_copies(m.first);
		if(m_store->get("discarded", discarded))
			discarded_from(json::load_string(discarded.c_str()));
		// Runtime: Running, the save's over each type's defaults; Stopped,
		// the start
		json::Value rt = had_runtime ?
				json::load_string(runtime.c_str()) : json::object();
		if(!rt.is_object())
			rt = json::object();
		// The players' entities ([KIT] stage 4d), and the round's own:
		// entities play made and removed
		load_players(rt, old_aside);
		const json::Value &np = rt.get("next_player");
		if(np.is_number() && np.as_number() > m_next_player &&
				np.as_number() < 9e15)
			m_next_player = (uint64_t)np.as_number();
		if(m_session.running)
			load_round(rt);
		// A round host's removed entities are gone in a persistent world
		if(m_host.persistent && !m_removed.empty()){
			m_removed.clear();
			m_store->set("authored", authored_json().stringify());
		}
		const json::Value &nid = rt.get("next_id");
		if(nid.is_number() && nid.as_number() > m_next_id &&
				nid.as_number() < 9e15)
			m_next_id = (uint64_t)nid.as_number();
		for(auto &p : m_entities){
			Entity &e = p.second;
			const json::Value &saved = rt.get(itos(e.id));
			for(size_t i = 0; i < e.comps.size(); i++){
				Instance &in = e.comps[i];
				if(!m_session.running){
					// [CRAG_BEST_RESET] the save's kept state, which to_start
					// keeps
					const json::Value &ks = saved.at((unsigned)i);
					if(full_type(jstr(ks, "type")) == in.type)
						for(const ss_ &k : m_types[in.type].kept)
							if(!ks.get("state").get(k).is_undefined())
								in.state.set(k, ks.get("state").get(k));
					to_start(e, i);
					continue;
				}
				state_defaults(in);
				const json::Value &s = saved.at((unsigned)i);
				if(full_type(jstr(s, "type")) == in.type){
					runtime_from(in, s);
					// Before [KIT] stage 4d a timer's player was a name
					for(Instance::Timer &t : in.timers)
						if(!player_id(t.by) && !player_of(t.by).empty())
							t.by = by_of(player_of(t.by));
					if(!in.disabled.empty())
						log_w(MODULE, "Entity %s's %s stays disabled: %s",
								cs(itos(e.id)), cs(in.type), cs(in.disabled));
				} else if(e.kind == "player"){
					// A player's type new to them: its defaults
				} else {
					// New: its start
					Run r;
					r.entity = e.id;
					r.comp = i;
					r.handler = "on_start";
					m_queue.push_back(r);
					m_runtime_dirty = true;
				}
			}
		}
		// Before [KIT] stage 4d Kit's counts were the runtime row's "items",
		// {name: {item: n}}: each player's own inventory now
		const json::Value &items = rt.get("items");
		if(m_session.running && items.is_object())
			for(json::Iterator it(items); it; ++it){
				Instance *in = own_inventory(ensure_player(it.key()));
				if(in && (*it).is_object()){
					in->state.set("items", (*it).deepcopy());
					log_i(MODULE, "%s's items %s are their own inventory's now",
							cs(it.key()), cs((*it).stringify()));
				}
				m_runtime_dirty = true;
			}
		// [KIT_REPORT_1123] per_player entries of bodies not here (a guest's
		// dropped, a bot gone, before they went with them): their ids are
		// handed out again. Other keys stay
		const size_t stale = drop_per_player([&](const ss_ &k){
			const size_t at = k.compare(0, 7, "player:") == 0 ? 7 :
					k.compare(0, 4, "bot:") == 0 ? 4 : 0;
			return at && k.size() > at && k.find_first_not_of("0123456789", at) ==
					ss_::npos && !actor_id(k);
		});
		if(stale)
			log_i(MODULE, "per_player state: %zu entries of bodies not here "
					"dropped", stale);

		// The nodes that carry the positional entities' shared state, and
		// the voxels they own
		for(auto &p : m_entities)
			if(wants_node(p.second))
				make_node(p.second);
		own_voxels();
		pick_provider();
		sync_free_objects();
		if(m_migrated)
			m_runtime_dirty = true;
		if(m_session.running)
			watch(true);
		log_i(MODULE, "The server is %s (by %s): %zu sections copied out, %zu "
				"to put back", m_session.running ? "Running" : "Stopped",
				m_session.by.empty() ? "no one" : cs(m_session.by),
				m_session.copied.size(), m_session.restore.size());
		sessions_from_save();
		m_hosted = true;
		// [KIT_AIRSHIPS_2] a kit/symmetry's copies where the build has none
		// yet (a template's), then the regions a template or another build
		// placed
		symmetries(nullptr);
		m_store->set("authored", authored_json().stringify());
		regions_sync(nullptr, "");
		size_t n = 0, es = 0;
		for(auto &p : m_entities)
			if(Module::authored(p.second)){
				es++;
				n += p.second.comps.size();
			}
		log_i(MODULE, "Hosted: %zu entities, %zu instances, %zu types%s; %zu "
				"players, %zu entities made in the round", es, n, m_types.size(),
				first ? " (the composition's first start)" : "",
				m_players.size(), m_entities.size() - es - m_players.size());
		return true;
	}

	// ---- The World ([KIT] stage 4e; terrain.h)

	// Kit's own material set's voxels, for an app that builds with them
	void Module::register_voxels(interface::VoxelRegistry *reg)
	{
		world::MaterialSet set;
		ss_ why;
		if(!set.parse(json::load_string(read_file(m_server->get_module_path(
				MODULE)+"/materials.json").c_str()), why)){
			log_e(MODULE, "Kit's materials.json: %s", cs(why));
			return;
		}
		ss_ glints, reliefs;
		for(auto &v : set.voxels){
			interface::VoxelName n;
			n.block_name = v.first;
			m_registered.emplace(v.first, v.second);
			float moving = 0, still = 0;
			v.second.glints(v.first, moving, still);
			if(moving > 0 || still > 0){
				char b[32];
				snprintf(b, sizeof b, " %.2f/%.2f", moving, still);
				glints += ss_(glints.empty() ? "" : ", ") + v.first + b;
			}
			const float rl = v.second.relief(v.first);
			if(rl < 1){
				char b[32];
				snprintf(b, sizeof b, " %.2f", rl);
				reliefs += ss_(reliefs.empty() ? "" : ", ") + v.first + b;
			}
			if(reg->has(n))
				continue;
			reg->add_voxel(v.second.definition(v.first));
		}
		// [KIT_SPOTS] the set's glints, moving/still
		log_i(MODULE, "Kit's materials' glints: %s", cs(glints));
		// [KIT_NORMALS] those not at full relief
		log_i(MODULE, "Kit's materials' relief: %s", cs(reliefs));
		// [KIT_VOXEL_FORMAT] the shapes of every solid cube there (Kit's,
		// and the app's own registered before); a material knows
		for(const interface::VoxelDefinition &d : reg->get_all()){
			const ss_ &name = d.name.block_name;
			if(d.id == interface::VOXELTYPEID_UNDEFINED || !d.physically_solid ||
					!d.shape.empty() || name.empty() ||
					world::material_of(name) != name)
				continue;
			auto it = m_registered.find(name);
			if(it != m_registered.end() ? !it->second.has_shapes() :
					d.alpha_masked || d.translucent)
				continue;
			register_shapes(reg, d);
		}
		// [KIT_SCENE_PACKAGES] and the builders' (register_builder_voxel()'s,
		// layer -1) for a scene made after the start: New scene's, an added
		// one's (its cells of them were lost)
		for(auto &r : m_registered){
			interface::VoxelName n;
			n.block_name = r.first;
			if(r.second.layer != -1 || reg->has(n))
				continue;
			reg->add_voxel(r.second.definition(r.first));
			if(r.second.has_shapes())
				register_shapes(reg, r.second.definition(r.first));
		}
	}

	// [KIT_TINT_MATERIALS] An app's own voxel as a material (terrain.h's
	// set's voxel: its palette, its kind), registered unless it is there
	bool Module::register_material(interface::VoxelRegistry *reg, const ss_ &name,
			const json::Value &material, ss_ *why)
	{
		world::Material m;
		if(name.empty() || world::material_of(name) != name ||
				!m.parse(material, &material.get("palettes"))){
			if(why)
				*why = "not a material: "+name;
			return false;
		}
		m_registered.emplace(name, m);
		interface::VoxelName n;
		n.block_name = name;
		if(!reg->has(n))
			reg->add_voxel(m.definition(name));
		return true;
	}

	// A cube's shape types where they are not yet
	void Module::register_shapes(interface::VoxelRegistry *reg,
			const interface::VoxelDefinition &cube)
	{
		if(!reg->get_format().param.bound())
			return;
		for(const interface::VoxelDefinition &sd :
				world::shape_definitions(cube)){
			if(!reg->has(sd.name))
				reg->add_voxel(sd);
		}
	}

	// ---- [KIT] stage 4g: voxel types made by builders (api.h)

	// A builder's name as an author: letters, digits and _ ("" for none
	// that may be one)
	ss_ Module::builder_author(const ss_ &name)
	{
		ss_ author = name.substr(0, 64);
		for(char &c : author)
			if(!isalnum((unsigned char)c))
				c = '_';
		// [AITTA_KEY_IDENTITY] A key's fingerprint's shape is a package's
		return author == "kit" || interface::aitta::fingerprint_ok(author) ?
				"" : author;
	}

	// The registries of the app's scenes that have voxels
	void Module::each_registry(std::function<void(interface::VoxelRegistry*)> f)
	{
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(auto &s : m_host.scenes){
				voxelworld::Instance *w = ivw->get_instance(s.second);
				if(w)
					f(w->get_voxel_reg());
			}
		});
	}

	// A builder's type registered where it is not yet (a new version of
	// one registered: at the next start)
	// simplified: a registry's definitions never change once added (its
	// rule), so a new version of a type is drawn at the next start
	void Module::register_builder_voxel(const ss_ &name, const json::Value &row)
	{
		world::Material m;
		if(!m.parse(row)){
			log_w(MODULE, "Voxel type %s: not a texture, a kind, light "
					"0...15, friction 0...10 and a surface tag; not "
					"registered", cs(name));
			return;
		}
		m.layer = -1;
		// simplified: the row's at once, though drawn so at the next start
		m_registered[name] = m;
		each_registry([&](interface::VoxelRegistry *reg){
			interface::VoxelName n;
			n.block_name = name;
			if(!reg->has(n))
				reg->add_voxel(m.definition(name));
			if(m.has_shapes())
				register_shapes(reg, m.definition(name));
		});
	}

	// A field of a voxel type's row world::Material::parse() does not read
	// (nor the row's own), "" none: a newer Kit's. simplified: the list is
	// parse()'s by hand; a field it gains goes here too
	ss_ Module::unknown_voxel_field(const json::Value &row)
	{
		static const std::set<ss_> KNOWN = {"format", "author", "name",
				"version", "package", "texture", "top", "side", "bottom", "kind",
				"heightmap", "solid", "transparent", "light", "friction",
				"blast_resist", "surface", "spots", "static_spots", "bumpiness",
				"translucency", "group", "sound_dig", "sound_place", "drop",
				"level", "seasons", "tint"};
		for(json::Iterator it(row); row.is_object() && it; ++it)
			if(!KNOWN.count(it.key()))
				return it.key();
		return "";
	}

	void Module::load_builder_voxels()
	{
		for(const ss_ &k : m_store->list("texture:")){
			ss_ png;
			if(m_store->get(k, png))
				serve_texture(k.substr(8), png);
		}
		m_weaves.clear();
		for(const ss_ &k : m_store->list("weave:")){
			ss_ row;
			if(m_store->get(k, row))
				m_weaves[k.substr(6)] = json::load_string(row.c_str());
		}
		for(const ss_ &k : m_store->list("voxel:")){
			ss_ row;
			if(!m_store->get(k, row))
				continue;
			const json::Value r = json::load_string(row.c_str());
			// [KIT_API_1] (the row kept: a newer Kit's save opens there)
			if(!format_ok(r, "kit_voxel")){
				log_w(MODULE, "The voxel type %s: not \"format\": \"kit_voxel\": "
						"not loaded", cs(k.substr(6)));
				continue;
			}
			if(!unknown_voxel_field(r).empty())
				log_w(MODULE, "%s", cs(newer_field("the voxel type "+k.substr(6),
						unknown_voxel_field(r))));
			m_voxel_types[k.substr(6)] = r;
			register_builder_voxel(k.substr(6), r);
		}
		log_i(MODULE, "Builders' voxel types: %zu, uploaded textures: %zu, "
				"recipe textures: %zu", m_voxel_types.size(), m_textures.size(),
				m_weaves.size());
	}

	void Module::serve_texture(const ss_ &hash, const ss_ &png)
	{
		const ss_ name = "kit/up/"+hash+".png";
		client_file::access(m_server, [&](client_file::Interface *i){
			i->add_file_content(name, png);
		});
		m_textures.insert(name);
	}

	// The textures a builder's type may wear: every registered voxel's, the
	// uploaded ones and the project's recipe textures (any weave1 name is
	// worn too: weave_texture_ok())
	std::set<ss_> Module::texture_choices()
	{
		std::set<ss_> out = m_textures;
		for(auto &w : m_weaves)
			out.insert(weave_texture(jstr(w.second, "recipe")));
		each_registry([&](interface::VoxelRegistry *reg){
			for(const auto &d : reg->get_all())
				for(const auto &t : d.textures)
					if(!t.resource_name.empty())
						out.insert(t.resource_name);
		});
		return out;
	}

	// The voxels to place, for the palette: each registered one but air,
	// a builder's with its properties
	json::Value Module::voxel_palette()
	{
		json::Value out = json::array();
		std::set<ss_> seen;
		each_registry([&](interface::VoxelRegistry *reg){
			for(const auto &d : reg->get_all()){
				const ss_ &n = d.name.block_name;
				// [KIT_VOXEL_FORMAT] a shape is its material's entry's
				if(d.fully_empty || world::material_of(n) != n ||
						!seen.insert(n).second)
					continue;
				auto it = m_voxel_types.find(n);
				auto mt = m_registered.find(n);
				json::Value v = it != m_voxel_types.end() ?
						it->second.deepcopy() : mt != m_registered.end() ?
						mt->second.properties() : json::object();
				// [KIT_TINT_PALETTE] a builder's type: its material's palette
				if(it != m_voxel_types.end() && v.get("tint_names").is_undefined()){
					world::Material m;
					if(m.parse(v)){
						const json::Value p = m.properties();
						v.set("tint", p.get("tint"));
						v.set("tint_names", p.get("tint_names"));
					}
				}
				v.set("name", n);
				// [KIT_MATERIAL_SETS] the World's set's, listed first
				if(m_w->materials.voxels.count(n))
					v.set("set", true);
				interface::VoxelName sn;
				sn.block_name = n+":"+world::shapes()[0].name;
				v.set("shapes", reg->has(sn));
				if(it == m_voxel_types.end() &&
						!d.textures[0].resource_name.empty())
					v.set("texture", d.textures[0].resource_name);
				out.append(v);
			}
		});
		return out;
	}

	// {"op": "voxel", "name", "texture", "kind", "solid", "transparent",
	// "light", "friction", "blast_resist", "surface", "group", "level", "sound_dig",
	// "sound_place", "drop", "translucency"}: the builder's voxel type "<their name>/<name>", or its
	// next version
	void Module::make_voxel(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ short_name = jstr(j, "name");
		const ss_ author = builder_author(author_of(p));
		if(!name_ok(short_name))
			return refuse("name: letters, digits and _");
		if(author.empty())
			return refuse("a builder's voxel types are under their name, "
					"and it is \""+p.name.substr(0, 64)+"\"");
		const ss_ name = author+"/"+short_name;
		json::Value row = json::object();
		row.set("format", ss_("kit_voxel"));
		row.set("author", author);
		row.set("name", short_name);
		// [KIT_TEXTURE_DESIGNER] a recipe's compact form is worn as its
		// texture's name; top and bottom, when given, over texture's
		auto face = [&](const char *f){
			const ss_ t = jstr(j, f);
			return weave_ok(t) ? weave_texture(t) : t;
		};
		const ss_ texture = face("texture");
		row.set("texture", texture);
		for(const char *f : {"top", "bottom"})
			if(!face(f).empty())
				row.set(f, face(f));
		row.set("kind", jstr(j, "kind", "solid"));
		row.set("solid", !j.get("solid").is_boolean() ||
				j.get("solid").is_true());
		row.set("transparent", j.get("transparent").is_true());
		row.set("light", j.get("light").is_number() ? j.get("light") :
				json::Value((int64_t)0));
		row.set("friction", j.get("friction").is_number() ?
				j.get("friction") : json::Value(1.0));
		// [KIT_CTF] the blast strength it stands (0: any blast's)
		row.set("blast_resist", j.get("blast_resist").is_number() ?
				j.get("blast_resist") : json::Value(0.0));
		row.set("surface", jstr(j, "surface"));
		// [KIT_TOOLS_1] its material group and level
		row.set("group", jstr(j, "group"));
		row.set("level", j.get("level").is_number() ? j.get("level") :
				json::Value((int64_t)0));
		// [KIT_SOUNDS] its dig's and place's sounds
		row.set("sound_dig", jstr(j, "sound_dig"));
		row.set("sound_place", jstr(j, "sound_place"));
		// [KIT_CTF] what its dig drops ("" itself)
		row.set("drop", jstr(j, "drop"));
		// [KIT_LEAF_TRANSLUCENCY] its light through (none: by kind)
		if(!j.get("translucency").is_undefined())
			row.set("translucency", j.get("translucency"));
		world::Material m;
		if(!m.parse(row) || m.light != row.get("light").as_number())
			return refuse("a texture, a kind (solid, leaves, plant, water), "
					"light (a whole number 0...15), friction 0...10, "
					"blast_resist 0...1000, a "
					"surface tag and a group (letters, digits and _), a "
					"level (a whole number 0...15), sounds' names, a "
					"drop's (<author>/<name>) and translucency 0...1");
		const std::set<ss_> choices = texture_choices();
		for(const char *f : {"texture", "top", "bottom"}){
			const ss_ t = jstr(row, f);
			if((f == ss_("texture") || !t.empty()) && !choices.count(t) &&
					!weave_texture_ok(t))
				return refuse(ss_(f)+": no voxel, upload or recipe has "+
						t.substr(0, 129));
		}
		auto old = m_voxel_types.find(name);
		if(old != m_voxel_types.end() && !jstr(old->second, "package").empty())
			return refuse(name+" is the package "+jstr(old->second, "package")+
					"'s");
		bool taken = false;
		each_registry([&](interface::VoxelRegistry *reg){
			interface::VoxelName n;
			n.block_name = name;
			taken = taken || reg->has(n);
		});
		if(old == m_voxel_types.end() && taken)
			return refuse(name+" is the app's or Kit's voxel");
		if(old == m_voxel_types.end() &&
				m_voxel_types.size() >= MAX_VOXEL_TYPES)
			return refuse("the save has "+itos(MAX_VOXEL_TYPES)+
					" builders' voxel types");
		const int64_t version = old == m_voxel_types.end() ? 1 :
				json::jint(old->second, "version", 1) + 1;
		row.set("version", version);
		m_store->set("voxel:"+name, row.stringify());
		m_voxel_types[name] = row;
		register_builder_voxel(name, row);
		log_i(MODULE, "%s made voxel type %s version %s (%s, %s%s%s, light "
				"%i, friction %g, surface \"%s\", group \"%s\" level %i)%s",
				cs(p.name), cs(name),
				cs(itos(version)), cs(texture), cs(m.kind),
				m.solid ? ", solid" : "", m.transparent ? ", transparent" : "",
				m.light, m.friction, cs(m.surface), cs(m.group), m.level,
				taken ? ": drawn so at the next start" : "");
		if(taken)
			for(auto &o : m_peers)
				if(o.second.name == p.name)
					network::access(m_server, [&](network::Interface *in){
						in->send(o.first, "kit:warning", "Voxel type "+name+
								" version "+itos(version)+" is drawn so at the "
								"next start");
					});
		send_state_all();
	}

	void Module::on_texture_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto refuse = [&](const ss_ &why){
			if(peer_logs(peer))
				log_i(MODULE, "A texture by peer %zu refused: %s", peer, cs(why));
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(peer, "kit:edit_refused", "texture: "+why);
			});
		};
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !pi->second.editing ||
				!can_edit(peer))
			return refuse("the tools on, with edit rights");
		ss_ why;
		const ss_ name = store_texture(packet.data, why);
		if(name.empty())
			return refuse(why);
		log_i(MODULE, "%s uploaded texture %s", cs(pi->second.name), cs(name));
		// The state first: the answer's name is in its textures
		send_state_all();
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:texture", name);
		});
	}

	// A texture's PNG checked, decoded and saved again as a PNG (a client
	// is sent only what decoded) in the row "texture:<hash>", and served:
	// its name ("kit/up/<hash>.png"), or "" and why not.
	// [KIT_SET_ORPHAN_TEXTURES] pending: only checked and decoded, put
	// there by hash, stored once the whole package is taken
	ss_ Module::store_texture(const ss_ &d, ss_ &why,
			sm_<ss_, ss_> *pending)
	{
		auto refuse = [&](const ss_ &s){
			why = s;
			return ss_();
		};
		// A PNG's signature and its IHDR's sides, before it is decoded
		auto be32 = [&](size_t at){
			return (uint32_t)(uint8_t)d[at] << 24 | (uint32_t)(uint8_t)d[at +
					1] << 16 | (uint32_t)(uint8_t)d[at + 2] << 8 |
					(uint8_t)d[at + 3];
		};
		const uint32_t w = d.size() >= 24 ? be32(16) : 0,
				h = d.size() >= 24 ? be32(20) : 0;
		if(d.size() > MAX_TEXTURE_BYTES || d.compare(0, 8,
				"\x89PNG\r\n\x1a\n", 8) != 0 || w != h || w < 8 ||
				w > MAX_TEXTURE_SIDE || (w & (w - 1)))
			return refuse("a PNG of at most "+itos(MAX_TEXTURE_BYTES >> 10)+
					" KiB, square, its side a power of two 8..."+
					itos(MAX_TEXTURE_SIDE));
		if(m_textures.size() + (pending ? pending->size() : 0) >= MAX_TEXTURES)
			return refuse("the save has "+itos(MAX_TEXTURES)+" textures");
		ss_ png;
		main_context::access(m_server, [&](main_context::Interface *imc){
			magic::Image img(imc->get_context());
			magic::MemoryBuffer in(d.data(), (unsigned)d.size());
			if(!img.Load(in) || img.IsCompressed() ||
					img.GetWidth() != (int)w || img.GetHeight() != (int)h)
				return;
			magic::VectorBuffer buf;
			if(img.Save(buf))
				png.assign((const char*)buf.GetData(), buf.GetSize());
		});
		if(png.empty())
			return refuse("not an image that decodes");
		const ss_ hash = interface::sha256::hex(
				interface::sha256::calculate(png)).substr(0, 16);
		if(pending){
			(*pending)[hash] = png;
			return "kit/up/"+hash+".png";
		}
		m_store->set("texture:"+hash, png);
		serve_texture(hash, png);
		log_i(MODULE, "Texture kit/up/%s.png (%ux%u, %zu bytes)", cs(hash), w,
				h, png.size());
		return "kit/up/"+hash+".png";
	}

	// ---- [KIT_CUSTOM_TYPES] The project's own types (api.h, "Custom
	// types"): local/<name>, Kit's store's rows type:local/<name>, put and
	// deleted by any builder ("kit:type", the agents' put_type and
	// delete_type), each an undo. They run as a package's types do: the
	// server part in the box, the client part in the clients' sandbox

	void Module::load_local_types()
	{
		for(const ss_ &k : m_kit_store->list("type:local/")){
			ss_ row;
			const ss_ name = k.substr(5);
			const json::Value r = m_kit_store->get(k, row) ?
					json::load_string(row.c_str()) : json::Value();
			if(!r.is_object() || !local_refusal(name, jstr(r, "source"),
					jstr(r, "client")).empty()){
				log_w(MODULE, "The custom type %s: not a type's row", cs(name));
				continue;
			}
			m_local_types[name] = r;
		}
		log_i(MODULE, "Custom types: %zu", m_local_types.size());
	}

	// [KIT_CUSTOM_TYPES] A fresh project's types from its template
	// (Host::local_types_path): <name>.lua and its <name>.client.lua
	void Module::import_local_types(const ss_ &dir)
	{
		for(const auto &n : interface::fs::list_directory(dir)){
			const size_t dot = n.name.find('.');
			if(n.is_directory || dot == ss_::npos ||
					n.name.substr(dot) != ".lua")
				continue;
			const ss_ name = "local/"+n.name.substr(0, dot);
			// Regular files only (file_size() is 0 for a link or anything
			// else, as aitta's template_refusal() says at pack and install)
			const ss_ cp = dir+"/"+n.name.substr(0, dot)+".client.lua";
			const bool has_client = interface::fs::path_exists(cp);
			if(interface::fs::file_size(dir+"/"+n.name) == 0 ||
					(has_client && interface::fs::file_size(cp) == 0)){
				log_w(MODULE, "The template's type %s: refused, not a regular "
						"file of some bytes (or its client part not)", cs(n.name));
				continue;
			}
			const ss_ src = read_file(dir+"/"+n.name);
			const ss_ client = has_client ? read_file(cp) : "";
			const ss_ why = local_refusal(name, src, client);
			if(!why.empty()){
				log_w(MODULE, "The template's type %s: %s", cs(n.name), cs(why));
				continue;
			}
			json::Value r = json::object();
			r.set("source", src);
			r.set("client", client);
			r.set("by", "the template");
			m_kit_store->set("type:"+name, r.stringify());
			log_i(MODULE, "The template's type %s (%zu bytes)", cs(name),
					src.size());
		}
	}

	// Why a custom type is not one to keep ("": it is)
	ss_ Module::local_refusal(const ss_ &name, const ss_ &source, const ss_ &client)
	{
		if(name.compare(0, 6, "local/") != 0 || !name_ok(name.substr(6)))
			return "a custom type is local/<name>, its name 1 to 64 letters, "
					"digits and _";
		if(source.empty() || source.size() > MAX_LOCAL_SOURCE)
			return "its server part: 1 to "+itos(MAX_LOCAL_SOURCE)+" bytes";
		if(client.size() > MAX_LOCAL_CLIENT)
			return "its client part: "+itos(MAX_LOCAL_CLIENT)+" bytes at most";
		for(const ss_ *s : {&source, &client}){
			if(!s->empty() && (*s)[0] == 27)
				return "a precompiled chunk is refused";
			if(s->find('\0') != ss_::npos)
				return "a 0 byte in its source";
		}
		if(!m_local_types.count(name) &&
				m_local_types.size() >= MAX_LOCAL_TYPES)
			return itos(MAX_LOCAL_TYPES)+" custom types at most";
		return "";
	}

	// Who may: a builder with the tools on, in the default round
	ss_ Module::local_rights(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(!m_hosted)
			return "Kit is not hosted";
		if(pi == m_peers.end() || !can_edit(peer))
			return "no edit rights here";
		if(!pi->second.editing)
			return "not in edit mode";
		return types_session();
	}

	// Why the session at hand changes no custom type ("" it may): the
	// game's, every session's ([KIT_ROOT_EDIT] a draft's change would be
	// the main round's at once)
	ss_ Module::types_session()
	{
		GameSession *gs = active_session();
		return !gs ? "" : gs->draft && !gs->bench ? "in a draft: custom types "
				"are the game's, a change goes live at once; leave the draft "
				"first" : "in a session: the game's types are the default round's";
	}

	// A type's files: a custom type's, Kit's own (examples) or an installed
	// package's; never the app's own (its logic may be private)
	bool Module::get_local(const ss_ &name, json::Value &out, ss_ &why)
	{
		auto lt = m_local_types.find(name);
		auto src = m_sources.find(name);
		if(lt == m_local_types.end() && (src == m_sources.end() ||
				(name.compare(0, 4, "kit/") != 0 &&
				!m_package_types.count(name)))){
			why = "no type "+name.substr(0, 80)+" (list_types names them)";
			return false;
		}
		auto ty = m_types.find(name);
		out.set("type", name);
		out.set("custom", lt != m_local_types.end());
		out.set("source", lt != m_local_types.end() ? jstr(lt->second,
				"source") : src->second);
		out.set("client", lt != m_local_types.end() ? jstr(lt->second,
				"client") : ty != m_types.end() ? ty->second.client : "");
		if(lt != m_local_types.end())
			out.set("by", jstr(lt->second, "by"));
		return true;
	}

	// Where a type is in use (""): an entity of any round's, the start, a
	// prefab, the controls' movement
	// simplified: a prefab or the start naming it as a string anywhere (a
	// parameter's value too) counts as a use
	ss_ Module::local_used(const ss_ &name)
	{
		ss_ where;
		each_session([&]{
			for(auto &e : m_entities)
				for(const Instance &in : e.second.comps)
					if(where.empty() && in.type == name)
						where = "entity "+itos(e.first)+" has it";
		});
		const ss_ q = "\""+name+"\"";
		if(where.empty() && m_start.stringify().find(q) != ss_::npos)
			where = "the round's start has it";
		for(auto &pf : m_prefabs)
			if(where.empty() && pf.second.stringify().find(q) != ss_::npos)
				where = "the prefab "+pf.first+" has it";
		// ([KIT_SCENE_TREE] a scene's kit/controls too)
		for(auto &e : m_entities)
			for(const Instance &in : e.second.comps)
				if(where.empty() && in.type == "kit/controls" &&
						jstr(in.params, "movement") == name)
					where = "kit/controls moves the players with it";
		return where;
	}

	// row: {"source", "client", "by"}, or not an object to take it away.
	// Installed at once, Running or not; refused, the version before
	// stays (its error in the Log of each entity it is on). what: the
	// edit's text
	ss_ Module::install_local(const ss_ &name, const json::Value &row, ss_ &what,
			bool strict)
	{
		auto old = m_local_types.find(name);
		const json::Value was = old == m_local_types.end() ? json::Value() :
				old->second;
		const int64_t old_version = m_types.count(name) ?
				m_types[name].version : 0;
		ss_ why;
		// The client part's syntax, compiled in the box (never run there)
		const ss_ client = row.is_object() ? jstr(row, "client") : "";
		if(!client.empty()){
			ss_ request = "C"+name+".client", answer;
			request += '\0';
			request += client;
			if(!box_call(request, answer, why))
				why = name+".client: "+why;
		}
		if(why.empty()){
			m_types.erase(name);
			m_types_gen++;
			m_sources.erase(name);
			if(row.is_object())
				m_local_types[name] = row;
			else
				m_local_types.erase(name);
			if(row.is_object() && (!load_type(name, why, strict) ||
					(is_movement(name) && !steps_tried(name, why)))){
				m_types.erase(name);
				m_types_gen++;
				m_sources.erase(name);
				m_local_types.erase(name);
				if(was.is_object()){
					m_local_types[name] = was;
					ss_ ignore;
					if(!load_type(name, ignore))
						log_w(MODULE, "%s as it was: %s", cs(name), cs(ignore));
				}
			}
		}
		if(!why.empty()){
			each_session([&]{
				for(auto &e : m_entities)
					for(const Instance &in : e.second.comps)
						if(in.type == name){
							add_log(e.first, name+" not reloaded, the version "
									"before runs: "+why);
							break;
						}
			});
			return why;
		}
		m_palette.erase(name);
		m_types_gen++;
		if(row.is_object()){
			m_kit_store->set("type:"+name, row.stringify());
			palette_add(name, false);
		} else {
			m_kit_store->remove("type:"+name);
			m_player_types.erase(std::remove(m_player_types.begin(),
					m_player_types.end(), name), m_player_types.end());
		}
		const size_t reloaded = row.is_object() ?
				local_reloaded(name, jstr(row, "by")) : 0;
		json::Value parts = json::object();
		parts.set(name, client);
		each_session([&]{
			network::access(m_server, [&](network::Interface *inetwork){
				for(auto &p : m_peers)
					inetwork->send(p.first, "kit:client_parts", parts.stringify());
			});
		});
		// A new version: its authored instances made the new one's
		// (entity_from_json() migrates them), as a package's upgrade
		sv_<std::pair<uint64_t, json::Value>> change;
		const int64_t version = m_types.count(name) ? m_types[name].version : 0;
		for(auto &e : m_entities){
			bool older = false;
			for(const Instance &in : e.second.comps)
				older = older || (in.type == name && in.version < version);
			if(older && authored(e.second))
				change.push_back(std::make_pair(e.first, entity_json(e.second)));
		}
		if(!change.empty())
			commit(change, nullptr);
		what = !row.is_object() ? "the type "+name+" deleted" :
				(was.is_object() ? "the type "+name+" changed" : "the type "+name+
				" put")+(version != old_version && old_version ? " (version "+
				itos(old_version)+" to "+itos(version)+")" : ss_())+": "+
				itos(jstr(row, "source").size())+" bytes"+(client.empty() ? ss_() :
				", its client part "+itos(client.size()))+(reloaded ? ", "+
				itos(reloaded)+" entities reloaded" : ss_());
		send_state_all();
		return "";
	}

	// The entities of a custom type just put, in every round: its new
	// handlers from their next run, their params and their state kept (the
	// new version's state keys added at their defaults), its errors
	// forgotten, its look drawn again; the players' bodies on it step
	// with it (step_bodies() and send_controls() see the new source)
	size_t Module::local_reloaded(const ss_ &name, const ss_ &by)
	{
		size_t n = 0;
		// Its params as the file has them: a new one at its default, one it
		// no longer has or takes dropped; links from outputs it has no more
		// gone
		auto as_file = [&](Instance &in){
			const json::Value &decl = m_types[name].decl.get("params");
			sv_<ss_> gone;
			for(json::Iterator it(in.params); it; ++it)
				if(!decl.get(it.key()).is_object() ||
						!check_param(decl.get(it.key()), *it).empty())
					gone.push_back(it.key());
			for(const ss_ &k : gone)
				in.params.del_key(k);
			if(decl.is_object())
				for(json::Iterator it(decl); it; ++it)
					if(in.params.get(it.key()).is_undefined())
						in.params.set(it.key(), (*it).get("default"));
			in.links.erase(std::remove_if(in.links.begin(),
					in.links.end(), [&](const Link &l){
				return !m_types[name].outputs.count(l.output);
			}), in.links.end());
		};
		each_session([&]{
			// [KIT_AGENT_FEEDBACK_1117] 3: those play removed (a gem taken)
			// too, or Stop puts them back without a param the type got
			for(auto &r : m_removed)
				for(Instance &in : r.second.e.comps)
					if(in.type == name)
						as_file(in);
			for(auto &ep : m_entities){
				Entity &e = ep.second;
				bool on = false;
				for(size_t i = 0; i < e.comps.size(); i++){
					Instance &in = e.comps[i];
					if(in.type != name)
						continue;
					on = true;
					Instance d = in;
					d.state = json::object();
					state_defaults(d);
					for(json::Iterator it(d.state); it; ++it)
						if(in.state.get(it.key()).is_undefined())
							in.state.set(it.key(), *it);
					as_file(in);
					in.disabled.clear();
					for(const ss_ &k : m_types[name].shared)
						replicate_state(e, i, k);
				}
				if(!on)
					continue;
				n++;
				add_log(e.id, name+" reloaded, "+by+"'s edit");
				if(has_node(e) && !wants_node(e)){
					remove_node(e);
					e.node = 0;
					e.nodes.clear();
				} else if(wants_node(e) && !has_node(e)){
					make_node(e);
				} else if(has_node(e)){
					const ss_ show = show_of(e).stringify();
					each_node(e, [&](magic::Node *nd){
						nd->SetVar(magic::StringHash("kit_show"),
								magic::Variant(show.c_str()));
					});
				}
			}
			for(auto &bp : m_bodies)
				if(bp.second.type == name)
					bp.second.failed = false, bp.second.th = Throttle();
			m_runtime_dirty = true;
		});
		return n;
	}

	// [KIT_AGENT_FEEDBACK_1117] 1: edit_type's edits ([{find, replace,
	// client}]) over a type's source and client part, in order, each find
	// there once at its turn: "" or why not
	ss_ Module::type_edits(const json::Value &edits, ss_ &source, ss_ &client)
	{
		if(!edits.is_array() || edits.size() < 1 || edits.size() > 32)
			return "edits: a list of 1 to 32 {find, replace, client}";
		for(unsigned i = 0; i < edits.size(); i++){
			const json::Value &e = edits.at(i);
			const ss_ at = "edits["+itos(i)+"]";
			if(!e.is_object() || !e.get("find").is_string() ||
					!e.get("replace").is_string() || jstr(e, "find").empty())
				return at+": {find (not \"\"), replace, client}";
			const bool cl = e.get("client").is_true();
			ss_ &s = cl ? client : source;
			const ss_ find = jstr(e, "find");
			const size_t k = s.find(find);
			if(k == ss_::npos || s.find(find, k + 1) != ss_::npos)
				return at+"'s find \""+cut_utf8(find, 80)+"\" is "+(k == ss_::npos ?
						"not" : "more than once")+" in the "+(cl ? "client part" :
						"source")+(i ? " (after the edits before it)" : "");
			s.replace(k, find.size(), jstr(e, "replace"));
		}
		return "";
	}

	// A put (client "" for none) or a delete (delete true) by builder p,
	// one undo: what it did or why not
	bool Module::put_local(Peer &p, const ss_ &name, bool del, const ss_ &source,
			const ss_ &client, ss_ &what, ss_ &why)
	{
		// A put that took long (a file that runs to the box's budget): the
		// builder's next ones wait a while, so a loop of them does not
		// hold the server
		// simplified: by the clock, the builder's name
		why = types_session();
		if(!why.empty())
			return false;
		const int64_t now = interface::os::time_us();
		auto slow = m_type_slow.find(p.name);
		if(slow != m_type_slow.end() && now < slow->second){
			why = "your last type took a long time to load: wait "+itos((slow->second -
					now) / 1000000 + 1)+" s";
			return false;
		}
		const bool had = m_local_types.count(name);
		json::Value row;
		if(del){
			if(!had){
				why = "no custom type "+name.substr(0, 80);
				return false;
			}
			why = local_used(name);
			if(!why.empty()){
				why = name+" is in use: "+why;
				return false;
			}
		} else {
			why = local_refusal(name, source, client);
			if(!why.empty())
				return false;
			row = json::object();
			row.set("source", source);
			row.set("client", client);
			row.set("by", p.name);
		}
		const json::Value before = had ? m_local_types[name] : json::Value();
		why = install_local(name, row, what, !del);
		// (a plain type loads in a few ms; a loop to the budget's end
		// takes about 100, the box's restart after it as much again)
		const int64_t took = interface::os::time_us() - now;
		if(took > 50000)
			m_type_slow[p.name] = interface::os::time_us() + 5 * took;
		if(!why.empty())
			return false;
		std::deque<Change> &u = m_undo[p.name];
		Change c;
		c.local_type = name;
		c.local_before = before;
		u.push_back(c);
		while(u.size() > UNDO_MAX)
			u.pop_front();
		log_i(MODULE, "An edit by %s: %s", cs(p.name), cs(what));
		m_edit_what = what;
		history(p.name, what);
		return true;
	}

	// Its undo: the row before put back, or none
	bool Module::undo_local(const Change &c, Peer &p, ss_ &why)
	{
		if(!c.local_before.is_object()){
			why = local_used(c.local_type);
			if(!why.empty()){
				why = c.local_type+" is in use: "+why;
				return false;
			}
		}
		ss_ what;
		why = install_local(c.local_type, c.local_before, what);
		if(!why.empty())
			return false;
		m_edit_what = "Undone: "+what+", "+itos(m_undo[p.name].size())+
				" more to undo";
		log_i(MODULE, "An undo by %s: %s", cs(p.name), cs(what));
		return true;
	}

	// "kit:type": {"op": "get"|"put"|"delete", "name", "source", "client"}
	// from a builder's editor (local_rights()); answered with "kit:type"
	// {"op", "name", "ok", "what" | "why"}, a get's with its files
	void Module::on_type(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		const size_t peer = packet.sender;
		const json::Value j = packet.data.size() <= MAX_TYPE_PACKET ?
				json::load_string(packet.data.c_str()) : json::null();
		const ss_ op = j.is_object() ? jstr(j, "op").substr(0, 16) : "";
		const ss_ name = j.is_object() ? local_name(jstr(j, "name")) : "";
		json::Value a = json::object();
		a.set("op", op);
		a.set("name", name);
		ss_ why = j.is_object() ? local_rights(peer) : "not a JSON object of "
				"at most "+itos(MAX_TYPE_PACKET)+" bytes";
		ss_ what;
		bool ok = false;
		if(why.empty()){
			Peer &p = m_peers[peer];
			if(op == "get")
				ok = get_local(name, a, why);
			else if(op == "put" || op == "delete")
				ok = put_local(p, name, op == "delete", jstr(j, "source"),
						jstr(j, "client"), what, why);
			else
				why = "op: get, put or delete";
		}
		a.set("ok", ok);
		if(!ok || op != "get")
			a.set(ok ? "what" : "why", ok ? what : why);
		if(ok || peer_logs(peer))
			log_i(MODULE, "A type %s (%s) by peer %zu %s%s", cs(op.empty() ? "?" :
					op), cs(name), peer, ok ? "done" : "refused: ", cs(ok ? "" : why));
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:type", a.stringify());
		});
	}

	// ---- Packages ([KIT] stage 5): api.h says what one is

	void Module::load_packages()
	{
		for(const ss_ &k : m_store->list("package:")){
			ss_ row;
			if(!m_store->get(k, row))
				continue;
			const json::Value r = json::load_string(row.c_str());
			if(r.is_object())
				add_package(k.substr(8), r);
		}
		log_i(MODULE, "Kit packages: %zu", m_packages.size());
		// [AITTA_KEY_IDENTITY] Those no Aitta vouched for yet, asked again
		for(auto &p : m_packages)
			ask_vouch(p.first, p.second.get("local").is_true());
	}

	void Module::add_package(const ss_ &name, const json::Value &r)
	{
		for(auto it = m_package_types.begin(); it != m_package_types.end();)
			if(jstr(it->second, "package") == name)
				it = m_package_types.erase(it);
			else
				++it;
		m_packages[name] = r;
		const ss_ author = name.substr(0, name.find('/'));
		const json::Value &ts = r.get("types");
		if(ts.is_object())
			for(json::Iterator it(ts); it; ++it){
				json::Value t = (*it).deepcopy();
				t.set("package", name);
				m_package_types[author+"/"+it.key()] = t;
			}
	}

	void Module::on_package_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto answer = [&](bool ok, const ss_ &s){
			if(ok || peer_logs(peer))
				log_i(MODULE, "A package by peer %zu %s: %s", peer,
						ok ? "taken" : "refused", cs(s));
			json::Value a = json::object();
			a.set("ok", ok);
			a.set(ok ? "what" : "why", s);
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(peer, "kit:package", a.stringify());
			});
		};
		auto pi = m_peers.find(peer);
		if(!m_hosted || pi == m_peers.end() || !pi->second.editing ||
				!can_edit(peer))
			return answer(false, "the tools on, with edit rights");
		const size_t za = packet.data.find('\0');
		const ss_ aitta = za == ss_::npos ? "" : packet.data.substr(0, za);
		const ss_ d = za == ss_::npos ? "" : packet.data.substr(za + 1);
		const size_t z = d.find('\0');
		bool plain = aitta.size() <= 200;
		for(char c : aitta)
			plain = plain && (unsigned char)c > 32 && c != 127;
		if(d.size() > MAX_PACKAGE_BYTES || z == ss_::npos || aitta.empty() ||
				!plain)
			return answer(false, "the Aitta, a 0 byte, a release's .sig, a 0 "
					"byte and its zip, "+itos(MAX_PACKAGE_BYTES >> 10)+
					" KiB at most");
		const ss_ why = take_package(pi->second.name,
				json::load_string(d.substr(0, z).c_str()), d.substr(z + 1), aitta,
				m_local_peers.count(peer) != 0);
		if(why.compare(0, 3, "ok ") == 0)
			return answer(true, why.substr(3));
		answer(false, why);
	}

	// A release's .sig and zip checked, unpacked and installed
	// (install_package()); [KIT_SERVER_PUBLISH] one the server fetched too
	ss_ Module::take_package(const ss_ &by, const json::Value &sig, const ss_ &zip,
			const ss_ &aitta, bool loopback_ok)
	{
		const ss_ sha = interface::sha256::hex(
				interface::sha256::calculate(zip));
		if(jstr(sig, "format") != interface::aitta::RELEASE_FORMAT ||
				jstr(sig, "sha256") != sha || !interface::aitta::verify(
				jstr(sig, "key"), zip, jstr(sig, "signature")))
			return "the signature does not match the archive";
		// Unpacked under the cache, read and thrown away
		const ss_ tmp = m_server->get_config().get<ss_>("cache_path")+
				"/kit_package_"+sha.substr(0, 16);
		sm_<ss_, ss_> files;
		ss_ why;
		try {
			interface::fs::create_directories(tmp+"/x");
			if(!interface::fs::write_file(tmp+"/p.zip", zip))
				throw Exception("cannot write "+tmp);
			interface::zip_extract(tmp+"/p.zip", tmp+"/x", MAX_PACKAGE_UNPACKED);
			for(const auto &e : interface::zip_list(tmp+"/p.zip"))
				if(!e.name.empty() && e.name.back() != '/')
					files[e.name] = read_file(tmp+"/x/"+e.name);
		} catch(std::exception &e){
			why = e.what();
		}
		interface::fs::remove_all(tmp);
		if(!why.empty())
			return "the archive: "+why;
		why = install_package(by, sig, files, aitta, loopback_ok);
		// [ALPHA_KIT_PACKAGES_PUBLIC] the version that made it, when another
		if(why.compare(0, 3, "ok ") != 0)
			why += interface::aitta::made_with(json::load_string(
					files["meta.json"].c_str()));
		return why;
	}

	// [AITTA_KEY_IDENTITY] What a package is called where people read
	// it: its author's name and its own, with its Aitta's host where
	// another installed package's author has that name under another key,
	// and " (unverified)" (and the host) where its Aitta did not vouch
	ss_ Module::package_label(const ss_ &id, const ss_ &what)
	{
		auto pk = m_packages.find(id);
		if(pk == m_packages.end())
			return what.empty() ? id : what;
		const json::Value &mf = pk->second.get("manifest");
		const ss_ author = jstr(mf, "author");
		bool shared = false;
		for(auto &o : m_packages)
			shared = shared || (o.first.substr(0, o.first.find('/')) !=
					id.substr(0, id.find('/')) &&
					jstr(o.second.get("manifest"), "author") == author);
		const bool vouched = pk->second.get("vouched").is_true();
		const ss_ host = interface::aitta::aitta_host(jstr(pk->second, "aitta"));
		return author+"/"+(what.empty() ? jstr(mf, "name") : what)+
				(shared || !vouched ? " @"+host : "")+
				(vouched ? "" : " (unverified)");
	}

	// A package's thing, "<fp>/<n>", as people read it ("alice/lamp");
	// anything else as it is
	ss_ Module::shown(const ss_ &n)
	{
		const size_t slash = n.find('/');
		if(slash == ss_::npos ||
				!interface::aitta::fingerprint_ok(n.substr(0, slash)))
			return n;
		const ss_ fp = n.substr(0, slash);
		for(auto &o : m_packages)
			if(o.first.compare(0, fp.size() + 1, fp+"/") == 0)
				return package_label(o.first, n.substr(slash + 1));
		return n;
	}

	void Module::ask_vouch(const ss_ &id, bool loopback_ok)
	{
		auto pk = m_packages.find(id);
		if(pk == m_packages.end() || pk->second.get("vouched").is_true())
			return;
		const int64_t now = interface::os::time_us();
		auto asked = m_vouch_asked.find(id);
		if(asked != m_vouch_asked.end() && (asked->second < 0 ||
				now - asked->second < VOUCH_AGAIN_US))
			return;
		const ss_ aitta = jstr(pk->second, "aitta"),
				key = jstr(pk->second, "key"),
				author = jstr(pk->second.get("manifest"), "author");
		if(!vouch_listed(aitta)){
			log_i(MODULE, "Package %s: unverified, kit_vouch does not "
					"ask %s", cs(id), cs(aitta));
			m_vouch_asked[id] = -1;
			return;
		}
		m_vouch_asked[id] = now;
		log_i(MODULE, "Package %s: asking %s whose key it is", cs(id),
				cs(aitta));
		vouch_thread(id, aitta, key, author, loopback_ok);
	}

	bool Module::vouch_listed(const ss_ &aitta)
	{
		// [KIT_SERVER_PUBLISH] one the admin listed, always
		if(!pub_listed(aitta).empty())
			return true;
		const ss_ allowed = m_server->get_config().get<ss_>("kit_vouch");
		bool listed = allowed.empty();
		if(allowed != "none"){
			std::istringstream list(allowed);
			ss_ a;
			while(std::getline(list, a, ','))
				listed = listed || a == aitta;
		}
		return listed;
	}

	// The vouch asked on a thread, its answer for take_vouches() under id
	void Module::vouch_thread(const ss_ &id, const ss_ &aitta, const ss_ &key,
			const ss_ &author, bool loopback_ok)
	{
		std::shared_ptr<VouchResults> results = m_vouches;
		// [KIT_SERVER_PUBLISH] one the admin listed asked as typed (LAN,
		// http)
		const ss_ listed = pub_listed(aitta);
		std::thread([=](){
			const ss_ why = !listed.empty() ? interface::aitta::listed_vouch(
					listed, key, author) : interface::aitta::vouch_guarded(aitta, key,
					author, loopback_ok);
			std::lock_guard<std::mutex> lock(results->m);
			results->r.push_back(std::make_pair(id, why));
		}).detach();
	}

	// The vouches answered: each package's row says it, and everyone's
	// labels follow
	void Module::take_vouches()
	{
		sv_<std::pair<ss_, ss_>> got;
		{
			std::lock_guard<std::mutex> lock(m_vouches->m);
			got.swap(m_vouches->r);
		}
		if(got.empty())
			return;
		for(auto &g : got){
			// [KIT_SCENE_PACKAGES] a scene's: said to whoever added it
			auto sv = m_scene_vouch.find(g.first);
			if(sv != m_scene_vouch.end()){
				const ss_ t = "The scene "+g.first.substr(6)+": "+(g.second.empty() ?
						"by "+sv->second.second+", its Aitta says" :
						"unverified, "+g.second.substr(0, 200));
				log_i(MODULE, "%s", cs(t));
				if(m_peers.count(sv->second.first))
					tell(sv->second.first, t);
				m_scene_vouch.erase(sv);
				continue;
			}
			auto pk = m_packages.find(g.first);
			if(pk == m_packages.end())
				continue;
			const ss_ host = interface::aitta::aitta_host(jstr(pk->second,
					"aitta"));
			if(g.second.empty()){
				pk->second.set("vouched", true);
				m_vouch_asked[g.first] = -1;
				log_i(MODULE, "Package %s: %s's on %s", cs(g.first),
						cs(jstr(pk->second.get("manifest"), "author")), cs(host));
			} else {
				log_i(MODULE, "Package %s: unverified by %s: %s", cs(g.first),
						cs(host), cs(g.second));
				// An answer that is not a vouch stands; an unreached
				// Aitta is asked again
				if(g.second.compare(0, 23, "the Aitta was not reach") != 0)
					m_vouch_asked[g.first] = -1;
			}
			m_store->set("package:"+g.first, pk->second.stringify());
		}
		send_state_all();
	}

	// [AITTA_KEY_IDENTITY] JSON from a package, every "<author>/<n>" of an
	// author in `keys` made "<fp>/<n>" (its own author's and its
	// dependencies')
	void Module::resolve_names(json::Value &v, const sm_<ss_, ss_> &keys)
	{
		if(v.is_string()){
			const ss_ s = v.as_string();
			const size_t slash = s.find('/');
			auto k = slash == ss_::npos ? keys.end() :
					keys.find(s.substr(0, slash));
			if(k != keys.end() && name_ok(s.substr(slash + 1)))
				v = json::Value((k->second+s.substr(slash)).c_str());
		} else if(v.is_array()){
			for(unsigned i = 0; i < v.size(); i++){
				json::Value e = v.at(i);
				resolve_names(e, keys);
				v.set_at(i, e);
			}
		} else if(v.is_object()){
			sv_<ss_> ks;
			for(json::Iterator it(v); it; ++it)
				ks.push_back(it.key());
			for(const ss_ &k : ks){
				json::Value e = v.get(k);
				resolve_names(e, keys);
				v.set(k, e);
			}
		}
	}

	void Module::pub_thread(std::function<std::function<void()>()> work)
	{
		sp_<PubJobs> jobs = m_pub_jobs;
		std::thread([jobs, work](){
			std::function<void()> f;
			try {
				f = work();
			} catch(std::exception &e){
				log_w(MODULE, "Publishing: %s", e.what());
			}
			std::lock_guard<std::mutex> lock(jobs->m);
			jobs->done.push_back(f);
		}).detach();
	}

	void Module::take_pub_jobs()
	{
		sv_<std::function<void()>> got;
		{
			std::lock_guard<std::mutex> lock(m_pub_jobs->m);
			got.swap(m_pub_jobs->done);
		}
		for(auto &f : got)
			if(f)
				f();
		// [KIT_AGENTS] a tool's answer that would come past the network's
		// ten seconds: said to be on its way
		m_mcp_waits.tick(m_server, "Still going after 8 s: list_aitta, "
				"get_state or publish_log says when it is done");
	}

	storage::Store* Module::pub_store()
	{
		if(!m_pub_save && m_server->has_module("storage"))
			storage::access(m_server, [&](storage::Interface *i){
				m_pub_save = i->open("_kit");
				if(!m_pub_save)
					m_pub_save = i->create("_kit");
			});
		return m_pub_save ? m_pub_save->store("publish") : nullptr;
	}

	ss_ Module::pub_get(const ss_ &key)
	{
		ss_ v;
		storage::Store *s = pub_store();
		if(s)
			s->get(key, v);
		return v;
	}

	// The server's key file's text; "" and why: none yet, others may read
	// it (POSIX), not a key
	ss_ Module::pub_key(ss_ &why)
	{
		const ss_ path = pub_key_path();
		why = "";
		if(path.empty()){
			why = "this server keeps no data of Kit's";
			return "";
		}
		if(!interface::fs::path_exists(path)){
			why = "the server has no publishing key: an admin makes it on the "
					"Publishing page (the Server window's Admin)";
			return "";
		}
#ifndef _WIN32
		struct stat st;
		if(lstat(path.c_str(), &st) != 0 || !S_ISREG(st.st_mode) ||
				(st.st_mode & 077)){
			why = "the server's key file is not a plain file only its owner "
					"reads: chmod 600 "+path;
			log_w(MODULE, "Publishing: %s", cs(why));
			return "";
		}
#endif
		const ss_ text = read_file(path);
		try {
			if(!interface::aitta::public_of(text).empty())
				return text;
		} catch(std::exception &){
		}
		why = "the server's key file "+path+" is not a key";
		return "";
	}

	bool Module::pub_name_ok(const ss_ &s)
	{
		if(s.empty() || s.size() > 40)
			return false;
		for(char c : s)
			if(!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_'))
				return false;
		return true;
	}

	// The key made: one per server, its author name with it ("" or why)
	ss_ Module::pub_keygen(const ss_ &author, const ss_ &by)
	{
		if(!pub_name_ok(author))
			return "the author name: 1 to 40 of a-z, 0-9 and _ (what the Aitta "
					"binds the key to)";
		const ss_ path = pub_key_path();
		if(path.empty())
			return "this server keeps no data of Kit's";
		if(interface::fs::path_exists(path))
			return "the server has its key already (one per server; its file "
					"is "+path+")";
		ss_ text, pub;
		interface::aitta::keygen(text, pub);
#ifndef _WIN32
		// Made closed to others (write_file()'s temporary and rename would
		// leave it the umask's), never over a file or a link there
		const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL |
				O_NOFOLLOW | O_CLOEXEC, 0600);
		bool ok = fd >= 0 && write(fd, text.data(), text.size()) ==
				(ssize_t)text.size() && fsync(fd) == 0;
		if(fd >= 0 && close(fd) != 0)
			ok = false;
#else
		// simplified: Windows keeps the user directory's ACL (the
		// user's own); a key there readable by others is the ACL's
		const bool ok = interface::fs::write_file(path, text);
#endif
		if(!ok){
			interface::fs::remove_all(path);
			return "cannot write "+path;
		}
		pub_store()->set("author", author);
		m_pub_bound.clear();
		log_i(MODULE, "Publishing: %s made the server's key, author %s, its "
				"public half %s", cs(by), cs(author), cs(pub));
		return "";
	}

	sv_<ss_> Module::pub_aittas()
	{
		sv_<ss_> out;
		const json::Value l = json::load_string(pub_get("aittas").c_str());
		for(unsigned i = 0; l.is_array() && i < l.size(); i++)
			if(l.at(i).is_string() && interface::aitta::listed_origin(
					l.at(i).as_string()) == l.at(i).as_string())
				out.push_back(l.at(i).as_string());
		return out;
	}

	// The listed Aitta an address names, as listed; "" for one not listed
	ss_ Module::pub_listed(const ss_ &aitta)
	{
		const ss_ o = interface::aitta::listed_origin(aitta);
		for(const ss_ &a : pub_aittas())
			if(!o.empty() && a == o)
				return a;
		return "";
	}

	// Whether peer may publish as the server: an admin's (the server's
	// own machine's too), or an account with "publisher"
	bool Module::may_publish(size_t peer, ss_ *account)
	{
		bool admin = false;
		const ss_ a = account_of(peer, &admin);
		if(account)
			*account = a;
		bool r = admin;
		if(!r && !a.empty() && m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				r = i->is_admin(a) || i->has_priv(a, "publisher");
			});
		return r;
	}

	// Each listed Aitta asked whether it binds the key to the author (again:
	// those asked before too); its answer to whoever has the page open
	void Module::pub_check(bool again)
	{
		const ss_ pub = pub_public(), author = pub_get("author");
		if(pub.empty())
			return;
		for(const ss_ &a : pub_aittas()){
			auto b = m_pub_bound.find(a);
			if(b != m_pub_bound.end() && (!again || b->second == "asking..."))
				continue;
			m_pub_bound[a] = "asking...";
			pub_thread([this, a, pub, author](){
				const ss_ why = interface::aitta::listed_vouch(a, pub, author);
				return std::function<void()>([this, a, pub, why](){
					if(pub != pub_public())
						return;
					m_pub_bound[a] = why;
					log_i(MODULE, "Publishing: %s %s", cs(a), why.empty() ?
							cs("binds the server's key to "+pub_get("author")) :
							cs(why));
					for(size_t p : m_pub_open)
						send_publishing(p);
				});
			});
		}
	}

	ss_ Module::pub_raise(const ss_ &v)
	{
		int n[3] = {0, 0, 0};
		if(sscanf(v.c_str(), "%d.%d.%d", &n[0], &n[1], &n[2]) != 3)
			return "1.0.0";
		return itos(n[0])+"."+itos(n[1])+"."+itos(n[2] + 1);
	}

	// The log's rows, the oldest first
	json::Value Module::pub_log()
	{
		json::Value out = json::array();
		storage::Store *s = pub_store();
		for(const ss_ &k : s ? s->list("log/") : sv_<ss_>()){
			ss_ v;
			s->get(k, v);
			const json::Value r = json::load_string(v.c_str());
			if(r.is_object())
				out.append(r);
		}
		return out;
	}

	// What the publish form and the Publishing page show: {author, key
	// (the public half), aittas: [{url, bound: "" or why}], default_aitta
	// (the official one's origin), bound (one
	// Aitta binds it), may, last: {name: the version last published}};
	// an admin's page also people: [{name, admin, builder, publisher}] and
	// the log
	void Module::send_publishing(size_t peer)
	{
		if(!m_peers.count(peer))
			return;
		bool admin = false;
		const ss_ you = account_of(peer, &admin);
		json::Value j = json::object(), as = json::array(),
				last = json::object();
		j.set("you", you.empty() ? m_peers[peer].name : you);
		j.set("author", pub_get("author"));
		j.set("key", pub_public());
		j.set("may", may_publish(peer));
		bool bound = false;
		for(const ss_ &a : pub_aittas()){
			json::Value o = json::object();
			auto b = m_pub_bound.find(a);
			o.set("url", a);
			o.set("bound", b == m_pub_bound.end() ? ss_("not asked") :
					b->second);
			bound = bound || (b != m_pub_bound.end() && b->second.empty());
			as.append(o);
		}
		j.set("aittas", as);
		// The page's Add offers it while the list lacks it (a check's
		// BUILDAT_AITTA_DEFAULT, as client/core/starport/init.lua's)
		const char *e = getenv("BUILDAT_AITTA_DEFAULT");
		const ss_ d = interface::aitta::listed_origin(e ? e : "");
		j.set("default_aitta", d.empty() ? ss_("https://aitta.buildat.org") : d);
		j.set("bound", bound);
		const json::Value log = pub_log();
		for(unsigned i = 0; i < log.size(); i++)
			last.set(jstr(log.at(i), "package").substr(
					jstr(log.at(i), "package").find('/') + 1),
					jstr(log.at(i), "version"));
		j.set("last", last);
		j.set("admin", admin);
		if(admin){
			json::Value people = json::array(), rows = json::array();
			accounts::access(m_server, [&](accounts::Interface *i){
				for(const ss_ &n : i->account_names()){
					const bool ad = i->is_admin(n), b = i->has_priv(n, "builder"),
							pu = i->has_priv(n, "publisher");
					if(!ad && !b && !pu)
						continue;
					json::Value o = json::object();
					o.set("name", n);
					o.set("admin", ad);
					o.set("builder", b);
					o.set("publisher", pu);
					people.append(o);
				}
			});
			for(unsigned i = log.size() > 50 ? log.size() - 50 : 0;
					i < log.size(); i++)
				rows.append(log.at(i));
			j.set("people", people);
			j.set("log", rows);
		}
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:publishing", j.stringify());
		});
	}

	// "kit:publishing" {"op"}: "get" the form's or page's (as
	// send_publishing()); an admin's: "keygen" {author}, "aittas" {list},
	// "publisher" {name, on}, "check" (each Aitta asked again), "close"
	void Module::on_publishing(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const json::Value j = json::load_string(packet.data.c_str());
		const ss_ op = jstr(j, "op");
		bool admin = false;
		const ss_ by = account_of(peer, &admin);
		ss_ why;
		if(!m_peers.count(peer) || !j.is_object())
			return;
		if(op == "close"){
			m_pub_open.erase(peer);
			return;
		}
		auto refuse = [&](const ss_ &s){
			why = s;
		};
		if(NO_PUBLISH)
			why = NO_PUBLISH;
		else if(op == "get" && !admin && !can_edit(peer))
			why = "the publish form is a builder's";
		else if(op != "get" && !admin)
			why = "the Publishing page is an admin's";
		// Install a template from an Aitta...: the list, an install
		else if(op == "templates"){
			json::Value t = json::object();
			t.set("kind", "template");
			aitta_list(peer, t, refuse);
		} else if(op == "install_template"){
			json::Value t = j.deepcopy();
			t.set("kind", "template");
			aitta_install(peer, m_peers[peer], t, refuse);
		} else if(op == "keygen")
			why = pub_keygen(jstr(j, "author"), by.empty() ? "the Host" : by);
		else if(op == "aittas"){
			json::Value l = json::array();
			const json::Value &in = j.get("list");
			std::set<ss_> had;
			for(unsigned i = 0; in.is_array() && i < in.size() && why.empty();
					i++){
				const ss_ a = in.at(i).is_string() ? in.at(i).as_string() : "";
				const ss_ o = interface::aitta::listed_origin(a);
				if(o.empty())
					why = "not an Aitta's address, http(s)://host[:port]: "+
							a.substr(0, 80);
				else if(!had.count(o) && had.size() >= 8)
					why = "8 Aittas at most";
				else if(had.insert(o).second)
					l.append(o);
			}
			if(why.empty()){
				pub_store()->set("aittas", l.stringify());
				log_i(MODULE, "Publishing: %s set the Aittas: %s", cs(by),
						cs(l.stringify()));
				// (the editors' New tabs go through the server from here)
				send_state_all();
			}
		} else if(op == "publisher"){
			accounts::access(m_server, [&](accounts::Interface *i){
				why = i->set_priv(jstr(j, "name"), "publisher",
						j.get("on").is_true(), by);
			});
			if(why.empty())
				log_i(MODULE, "Publishing: %s %s %s the right to publish as the "
						"server", cs(by), j.get("on").is_true() ? "gave" : "took",
						cs(jstr(j, "name").substr(0, 64)));
		} else if(op == "check"){
			pub_check(true);
		} else if(op != "get"){
			why = "no op \""+op.substr(0, 32)+"\"";
		}
		if(!why.empty()){
			if(peer_logs(peer))
				log_i(MODULE, "Publishing: %s by %s refused: %s",
						cs(op.substr(0, 32)), cs(by), cs(why));
			json::Value a = json::object();
			a.set("why", why);
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(peer, "kit:publishing_refused", a.stringify());
			});
			// (the page again after an admin's or a builder's refusal; a
			// player who is neither gets none)
			if(op == "get" || (!admin && !can_edit(peer)))
				return;
		}
		m_pub_open.insert(peer);
		pub_check(false);
		send_publishing(peer);
	}

	// [KIT_API_1] (kit_api1_review.md items 3, 4 and 10) What a game's own
	// type or client part may use that Kit API 1 does not promise: it may
	// change in any release (api.h's "Kit API 1"). get_guide, put_type's
	// text and api.h say "(experimental)" beside each; a whole type of
	// Kit's is marked by its own `experimental = true` (kit/path,
	// kit/parallax). A name ending in "(" is a call
	const char *const* Module::experimental_names()
	{
		static const char *const N[] = {
			// generators
			"on_build", "c:child", "c:link", "c:voxel_box", "c.entities",
			"c.move_lib", "c:generate",
			// driving bots
			"c:drive", "c.body", "c.path",
			// kit/bot's driving and asking (api.h's "Kit API 1"): matched in
			// the surface listing (util/api_names.py); a Lua file never names
			// them so, so the publish scan finds none (simplified: a
			// published game linking to ask is not warned; a driving bot is,
			// by pub_experimental's own test)
			"kit/bot param drive", "kit/bot param skill", "kit/bot input ask",
			// [VOICE_CHAT] voice chat (the same: pub_experimental's own test)
			"kit/game_rules param voice", "kit/game_rules param voice_channel",
			"kit/game_rules param voice_range",
			// a movement's touch bar
			"touch_axes",
			// outside the promise: the client's whole module, a movement's
			// internal w methods (move.lua's head)
			".internal", "w:pose_at(", "w:deck_velocity(", "w:height(",
			"w:ground_max(", "w:sweep(", "w:sweep_turned(", "w:sweep_polys(",
			"w:shed(", "w:blocked(", "w:pushed(", "w:slide(", "w:ray_objects(",
			"w:floor_at(", "w:hold(", "w:plane_edges(", "w:frame_world(",
			"w:walk_on(", "w:walk_flat(", nullptr};
		return N;
	}

	// The experimental parts of Kit a release's files use, as a warning
	// ("" none): the placed types marked experimental (any {"type": ...} in
	// its JSON files), a kit/bot that drives, and each Lua file naming one
	// of experimental_names() outside a comment. Publishing is not blocked.
	// simplified: a comment is "--" to the line's end (a string holding
	// "--" hides the rest of its line, a --[[ block's later lines are read
	// as code); a kit/bot_driver a spawner names is
	// not seen (Brimstone's generator says it anyway)
	ss_ Module::pub_experimental(const sv_<std::pair<ss_, ss_>> &files)
	{
		auto word = [](char c){
			return isalnum((unsigned char)c) || c == '_';
		};
		std::set<ss_> types;
		sm_<ss_, std::set<ss_>> by;
		std::function<void(const json::Value&)> walk =
				[&](const json::Value &v){
			if(v.is_object()){
				const ss_ t = jstr(v, "type");
				auto it = m_types.find(t);
				if(it != m_types.end() &&
						it->second.decl.get("experimental").is_true())
					types.insert(t);
				if(t == "kit/bot" && v.get("params").get("drive").is_true())
					types.insert("kit/bot's drive");
				if(t == "kit/game_rules" &&
						v.get("params").get("voice").is_true())
					types.insert("kit/game_rules' voice");
			}
			if(v.is_object() || v.is_array())
				for(json::Iterator it(v); it; ++it)
					walk(*it);
		};
		for(auto &f : files){
			const ss_ &n = f.first;
			if(n.size() > 5 && n.compare(n.size() - 5, 5, ".json") == 0){
				walk(json::load_string(f.second.c_str()));
				continue;
			}
			if(n.size() <= 4 || n.compare(n.size() - 4, 4, ".lua") != 0)
				continue;
			ss_ src;
			for(size_t at = 0; at < f.second.size();){
				size_t nl = f.second.find('\n', at);
				nl = nl == ss_::npos ? f.second.size() : nl;
				src += f.second.substr(at, std::min(f.second.find("--", at),
						nl) - at)+"\n";
				at = nl + 1;
			}
			for(const char *const *x = experimental_names(); *x; x++){
				const ss_ name = *x;
				for(size_t at = src.find(name); at != ss_::npos;
						at = src.find(name, at + 1)){
					const size_t end = at + name.size();
					if((at == 0 || !word(name[0]) || !word(src[at - 1])) &&
							(end >= src.size() || !word(name.back()) ||
							!word(src[end]))){
						by[name].insert(n);
						break;
					}
				}
			}
		}
		ss_ s;
		for(auto &b : by){
			ss_ in;
			for(const ss_ &n : b.second)
				in += (in.empty() ? "" : ", ")+n;
			s += (s.empty() ? "" : ", ")+b.first+" ("+in+")";
		}
		for(const ss_ &t : types)
			s += (s.empty() ? "" : ", ")+t;
		if(s.size() > 600)
			s = s.substr(0, 597)+"...";
		return s.empty() ? s : "Uses experimental parts of Kit, which may "
				"change in any release: "+s+".";
	}

	// The warning on a release made by the builder's own key (an export's
	// publish): logged, and to the builder's client as a kit:warning
	void Module::pub_warn_experimental(size_t peer, const Peer &p,
			const sv_<std::pair<ss_, ss_>> &files)
	{
		const ss_ w = pub_experimental(files);
		if(w.empty())
			return;
		log_i(MODULE, "%s publishes with the own key: %s", cs(p.name), cs(w));
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "kit:warning", w);
		});
	}

	// {"op": "server_publish", "what": "scene", "project" or "prefabs",
	// "scene" (none: the builder's), "name", "version" (none: the next of
	// the last published, else 1.0.0), "license", "description", "title"
	// (none: the scene's or project's), "aitta" (one listed)}: the release
	// made as `buildat aitta pack` makes one (its checks), signed with the
	// server's key and put on the Aitta on a thread; answered
	// "kit:server_publish" {ok, what or why, name, version, sha256, aitta}
	void Module::server_publish(size_t peer, Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		ss_ account, why;
		if(NO_PUBLISH)
			return refuse(NO_PUBLISH);
		if(!may_publish(peer, &account))
			return refuse(p.name+" may not publish as the server (the Host "
					"gives the right on the Publishing page)");
		if(m_mcp_waits.count(peer))
			return refuse("one at a time: the last is still going");
		if(pub_key(why).empty())
			return refuse(why);
		const ss_ author = pub_get("author"),
				aitta = pub_listed(jstr(j, "aitta"));
		if(aitta.empty())
			return refuse("the Aitta \""+jstr(j, "aitta").substr(0, 80)+"\" is "
					"not one the server publishes to (the Publishing page's list)");
		const ss_ what = jstr(j, "what");
		const ss_ kind = what == "scene" ? "scene" : what == "project" ?
				"template" : what == "prefabs" ? "kit" : "";
		if(kind.empty())
			return refuse("what: scene, project or prefabs");
		why = interface::aitta::publish_refusal(BUILDAT_VERSION, aitta, kind);
		if(!why.empty())
			return refuse(why);
		const ss_ name = jstr(j, "name"), licence = jstr(j, "license");
		if(!pub_name_ok(name))
			return refuse("name: 1 to 40 of a-z, 0-9 and _");
		bool lic_ok = false;
		for(const char *const *l = pub_licences(); *l; l++)
			lic_ok = lic_ok || licence == *l;
		if(!lic_ok)
			return refuse("license: CC0-1.0, CC-BY-4.0, CC-BY-SA-4.0, MIT or "
					"LicenseRef-All-rights-reserved");
		ss_ version = jstr(j, "version");
		if(version.empty()){
			const json::Value log = pub_log();
			for(unsigned i = 0; i < log.size(); i++)
				if(jstr(log.at(i), "package") == author+"/"+name)
					version = jstr(log.at(i), "version");
			version = version.empty() ? ss_("1.0.0") : pub_raise(version);
		}
		// Its files, as an export's
		sv_<std::pair<ss_, ss_>> files;
		json::Value deps = json::array();
		const ss_ scene = jstr(j, "scene").empty() ? p.scene :
				jstr(j, "scene").substr(0, 64);
		if(kind == "scene" ? !scene_files(author_of(p), scene, files, why) :
				kind == "template" ? !project_files(p, files, why) : false)
			return refuse(why);
		if(kind == "kit"){
			json::Value x;
			if(!prefab_export(p, author, x, why))
				return refuse(why);
			for(json::Iterator it(x.get("files")); it; ++it)
				files.push_back({it.key(), (*it).as_string()});
			for(json::Iterator it(x.get("hex")); it; ++it){
				const ss_ h = (*it).as_string();
				ss_ b;
				for(size_t i = 0; i + 1 < h.size(); i += 2)
					b += (char)std::stoi(h.substr(i, 2), nullptr, 16);
				files.push_back({it.key(), b});
			}
			deps = x.get("dependencies");
		}
		// [KIT_API_1] (item 10) in the answer, not blocking
		const ss_ exp = pub_experimental(files);
		json::Value m = json::object();
		for(auto it = files.begin(); it != files.end();){
			if(it->first == "meta.json")
				m = json::load_string(it->second.c_str());
			if(it->first == "meta.json" || it->first == "LICENSE")
				it = files.erase(it);
			else
				++it;
		}
		const ss_ title = !jstr(j, "title").empty() ?
				title_cut(jstr(j, "title")) : !jstr(m, "title").empty() ?
				jstr(m, "title") : name;
		json::Value by = json::object();
		by.set("account", account.empty() ? p.name : account);
		if(!account.empty() && m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				const sv_<ss_> ids = i->starport_ids(account);
				if(!ids.empty())
					by.set("starport_id", ids[0]);
			});
		m.set("kind", kind);
		m.set("author", author);
		m.set("name", name);
		m.set("title", title);
		m.set("version", version);
		m.set("engine_api", (int64_t)interface::aitta::ENGINE_API);
		m.set("kit_api", m_api); // [KIT_API_1]
		m.set("license_code", licence);
		m.set("license_media", licence);
		m.set("description", jstr(j, "description"));
		m.set("published_by", by);
		if(kind == "kit" && deps.size())
			m.set("dependencies", deps);
		const ss_ builder = jstr(by, "account");
		files.push_back({"meta.json", m.stringify()+"\n"});
		files.push_back({"LICENSE", title+", by "+builder+", published by "+
				author+" (the server's key) on "+interface::aitta::aitta_host(
				aitta)+".\n\n"+(licence == "LicenseRef-All-rights-reserved" ?
				ss_("All rights reserved.") : "Licensed under "+licence+
				" (https://spdx.org/licenses/"+licence+".html).")+"\n"});
		// Packed and signed as `buildat aitta pack` does (its checks, the
		// buildat_version), the key read from its file there
		const ss_ tmp = m_server->get_config().get<ss_>("cache_path")+
				"/kit_publish_"+itos(interface::os::time_us());
		ss_ zip, sig;
		try {
			for(auto &f : files){
				const ss_ path = tmp+"/pkg/"+f.first;
				interface::fs::create_directories(
						interface::fs::strip_file_name(path));
				if(!interface::fs::write_file(path, f.second))
					throw Exception("cannot write "+path);
			}
			const ss_ zp = interface::aitta::pack(tmp+"/pkg", pub_key_path(),
					tmp+"/out");
			zip = read_file(zp);
			sig = read_file(interface::fs::strip_file_extension(zp)+".sig");
		} catch(std::exception &e){
			why = e.what();
		}
		interface::fs::remove_all(tmp);
		// (the scratch directory's name left out)
		for(size_t at; (at = why.find(tmp+"/pkg/")) != ss_::npos;)
			why.erase(at, tmp.size() + 5);
		if(!why.empty() || zip.empty() || sig.empty())
			return refuse("not packed: "+(why.empty() ? ss_("no release") : why));
		json::Value row = json::object();
		row.set("time", (int64_t)(interface::os::time_us() / 1000000));
		row.set("builder", by);
		row.set("package", author+"/"+name);
		row.set("kind", kind);
		row.set("version", version);
		row.set("sha256", jstr(json::load_string(sig.c_str()), "sha256"));
		row.set("aitta", aitta);
		log_i(MODULE, "%s publishes %s/%s %s (%s, %zu bytes, sha256 %s) as the "
				"server to %s%s", cs(p.name), cs(author), cs(name), cs(version),
				cs(kind), zip.size(), cs(jstr(row, "sha256")), cs(aitta),
				cs(exp.empty() ? exp : ". "+exp));
		m_edit_what = "Publishing "+author+"/"+name+" "+version+" to "+aitta+
				"...";
		pub_wait(peer);
		pub_thread([this, peer, aitta, sig, zip, row, exp](){
			ss_ result, err;
			try {
				result = interface::aitta::upload(aitta, sig, zip);
			} catch(std::exception &e){
				err = e.what();
			}
			return std::function<void()>([this, peer, row, result, err, exp](){
				json::Value a = json::object();
				const ss_ id = jstr(row, "package")+" "+jstr(row, "version");
				a.set("ok", err.empty());
				for(const char *k : {"package", "version", "sha256", "aitta"})
					a.set(k, jstr(row, k));
				if(err.empty()){
					// (17 digits: in order as text)
					pub_store()->set("log/"+itos(interface::os::time_us() +
							(int64_t)10000000000000000LL), row.stringify());
					a.set("what", "Published "+id+" as the server on "+
							jstr(row, "aitta")+": "+result+(exp.empty() ? exp :
							". "+exp));
				} else {
					a.set("why", "Not published: "+err.substr(0, 300));
				}
				log_i(MODULE, "Publishing %s by %s: %s", cs(id),
						cs(jstr(row.get("builder"), "account")),
						cs(err.empty() ? result : err));
				pub_answer(peer, "kit:server_publish", a, err.empty() ?
						jstr(a, "what")+" (sha256 "+jstr(row, "sha256")+")" :
						jstr(a, "why"), !err.empty());
				for(size_t p : m_pub_open)
					send_publishing(p);
			});
		});
	}

	// A thread's end said: to an agent its tool's answer (text), to a
	// client the packet a
	void Module::pub_answer(size_t peer, const ss_ &packet, const json::Value &a,
			const ss_ &text, bool failed)
	{
		if(m_mcp_waits.count(peer))
			return mcp_answer(peer, text, failed);
		if(!m_peers.count(peer) || agent_of(peer))
			return;
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, packet, a.stringify());
		});
	}

	// A listed Aitta's list, its releases of a kind the newest each
	// (<fp>/<name>), not delisted and of this engine's API: {aitta, key,
	// author, name, version, title, description, game, sha256, review,
	// dependencies}. Blocking (a thread's)
	json::Value Module::pub_list(const ss_ &aitta, const ss_ &kind)
	{
		const json::Value v = json::load_string(interface::aitta::listed_get(
				aitta, "/api/v1/aitta/list", PUB_LIST_MAX, PUB_TIMEOUT_S).c_str());
		const json::Value &rs = v.get("releases");
		sm_<ss_, json::Value> newest;
		for(unsigned i = 0; rs.is_array() && i < rs.size(); i++){
			const json::Value &r = rs.at(i);
			const json::Value &m = r.get("manifest");
			const ss_ fp = interface::aitta::fingerprint(jstr(r, "key")),
					name = jstr(r, "name"), sha = jstr(r, "sha256");
			bool hex = sha.size() == 64;
			for(char c : sha)
				hex = hex && isxdigit((unsigned char)c);
			const int64_t api = json::jint(r, "engine_api", 0);
			if(fp.empty() || !pub_name_ok(name) || !hex || !m.is_object() ||
					jstr(m, "kind") != kind || r.get("delisted").is_true() ||
					api < interface::aitta::ENGINE_API_MIN ||
					api > interface::aitta::ENGINE_API ||
					json::jint(m, "kit_api", 1) > interface::aitta::KIT_API)
				continue;
			const ss_ key = fp+"/"+name;
			auto had = newest.find(key);
			if(had != newest.end() && !interface::aitta::version_less(
					jstr(had->second, "version"), jstr(r, "version")))
				continue;
			json::Value o = json::object();
			o.set("aitta", aitta);
			o.set("key", key);
			for(const char *k : {"author", "name", "version", "sha256",
					"review"})
				o.set(k, jstr(r, k).substr(0, 80));
			o.set("title", jstr(m, "title").substr(0, 40));
			o.set("description", jstr(m, "description").substr(0, 300));
			o.set("game", jstr(m, "game").substr(0, 81));
			o.set("buildat_version", jstr(m, "buildat_version").substr(0, 40));
			o.set("dependencies", m.get("dependencies").is_array() ?
					m.get("dependencies") : json::array());
			newest[key] = o;
		}
		json::Value out = json::array();
		for(auto &n : newest)
			out.append(n.second);
		return out;
	}

	// {"op": "aitta_list", "kind": "kit", "scene" or "template", "game"
	// (none: any)}: each listed Aitta's (pub_list()), on a thread:
	// "kit:aitta_list" {kind, items, failed: [an Aitta's why]}
	void Module::aitta_list(size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ kind = jstr(j, "kind"), game = jstr(j, "game");
		if(kind != "kit" && kind != "scene" && kind != "template")
			return refuse("kind: kit, scene or template");
		if(m_mcp_waits.count(peer))
			return refuse("one at a time: the last is still going");
		const sv_<ss_> aittas = pub_aittas();
		if(aittas.empty())
			return refuse("the server lists no Aittas (the Publishing page)");
		pub_wait(peer);
		pub_thread([this, peer, kind, game, aittas](){
			json::Value items = json::array(), failed = json::array();
			for(const ss_ &a : aittas){
				try {
					const json::Value l = pub_list(a, kind);
					for(unsigned i = 0; i < l.size(); i++)
						if(game.empty() || jstr(l.at(i), "game") == game)
							items.append(l.at(i));
				} catch(std::exception &e){
					failed.append(a+": "+ss_(e.what()).substr(0, 200));
				}
			}
			return std::function<void()>([this, peer, kind, items, failed](){
				json::Value a = json::object();
				a.set("kind", kind);
				a.set("items", items);
				a.set("failed", failed);
				log_i(MODULE, "The Aittas' %s packages for peer %zu: %zu (%zu "
						"Aittas failed)", cs(kind), peer, (size_t)items.size(),
						(size_t)failed.size());
				pub_answer(peer, "kit:aitta_list", a, a.stringify(), false);
			});
		});
	}

	// A release's .sig and zip off a listed Aitta, the zip max_bytes at
	// most. Blocking (a thread's)
	std::pair<ss_, ss_> Module::pub_fetch(const ss_ &aitta, const ss_ &sha,
			size_t max_bytes)
	{
		const ss_ base = "/api/v1/aitta/archive/"+sha;
		return std::make_pair(interface::aitta::listed_get(aitta, base+".sig",
				interface::aitta::VOUCH_MAX_BYTES, PUB_TIMEOUT_S),
				interface::aitta::listed_get(aitta, base+".zip", max_bytes,
				PUB_TIMEOUT_S));
	}

	// {"op": "aitta_install", "aitta" (a listed one), "key" (<fp>/<name>,
	// as aitta_list gives it), "kind"}: its newest release fetched by the
	// server on a thread and taken as the client's fetch of it is: a Kit
	// package (with the packages it depends on, 16 at most, from the same
	// Aitta) installed, a scene added (add_scene_data()); an admin's
	// template installed into <user>/installed (New's Start from), its
	// Aitta's vouch recorded. Answered "kit:aitta_install" {ok, what or
	// why}; a scene's "kit:scene" too, as an add from a file
	void Module::aitta_install(size_t peer, Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse)
	{
		const ss_ kind = jstr(j, "kind"), key = jstr(j, "key"),
				aitta = pub_listed(jstr(j, "aitta"));
		if(kind != "kit" && kind != "scene" && kind != "template")
			return refuse("kind: kit, scene or template");
		if(aitta.empty())
			return refuse("the Aitta \""+jstr(j, "aitta").substr(0, 80)+"\" is "
					"not one the server fetches from (the Publishing page's list)");
		bool admin = false;
		account_of(peer, &admin);
		if(kind == "template" && !admin)
			return refuse("only an admin installs a template (New's Start "
					"from list is the server's)");
		if(kind == "scene" && !m_host.make_scene)
			return refuse("the app makes no scenes");
		if(m_mcp_waits.count(peer))
			return refuse("one at a time: the last is still going");
		const ss_ user = m_server->get_config().get<ss_>("user_path"),
				cache = m_server->get_config().get<ss_>("cache_path");
		const ss_ by = p.name;
		// [KIT_SCENE_TREE] a scene's: the scene it goes under ("": the root)
		const ss_ parent = jstr(j, "parent").substr(0, 64);
		log_i(MODULE, "%s installs %s %s from %s", cs(by), cs(kind),
				cs(key.substr(0, 80)), cs(aitta));
		m_edit_what = "Fetching "+key.substr(0, 80)+" from "+aitta+"...";
		pub_wait(peer);
		pub_thread([this, peer, kind, key, aitta, user, cache, by, parent](){
			// Each release to take, those it depends on first
			sv_<std::pair<json::Value, std::pair<ss_, ss_>>> got;
			ss_ why, done;
			try {
				const json::Value l = pub_list(aitta, kind);
				std::function<void(const ss_&, const ss_&, int)> want =
						[&](const ss_ &k, const ss_ &min, int depth){
					// (a dependency by "<author>/<name>", on the same Aitta)
					json::Value r;
					for(unsigned i = 0; i < l.size(); i++)
						if(jstr(l.at(i), "key") == k || (depth > 0 &&
								jstr(l.at(i), "author")+"/"+jstr(l.at(i), "name") == k))
							r = l.at(i);
					if(!r.is_object())
						throw Exception(k.substr(0, 81)+" is not on "+aitta);
					if(!min.empty() && interface::aitta::version_less(
							jstr(r, "version"), min))
						throw Exception(k.substr(0, 81)+" "+min.substr(0, 40)+
								" or newer is not on "+aitta);
					for(auto &g : got)
						if(jstr(g.first, "key") == jstr(r, "key"))
							return;
					if(got.size() >= 16 || depth > 16)
						throw Exception("more than 16 packages to fetch");
					const json::Value ds = r.get("dependencies");
					for(unsigned i = 0; ds.is_array() && i < ds.size(); i++)
						want(jstr(ds.at(i), "kit"), jstr(ds.at(i), "version"),
								depth + 1);
					got.push_back({r, pub_fetch(aitta, jstr(r, "sha256"),
							kind == "kit" ? MAX_PACKAGE_BYTES : kind == "scene" ?
							MAX_SCENE_BYTES : PUB_TEMPLATE_MAX)});
				};
				want(key, "", 0);
				// A template into <user>/installed here, on the thread
				if(kind == "template"){
					const ss_ tmp = cache+"/kit_template_"+
							itos(interface::os::time_us());
					const ss_ zp = tmp+"/r.zip", sp = tmp+"/r.sig";
					interface::fs::create_directories(tmp);
					try {
						if(!interface::fs::write_file(zp, got[0].second.second) ||
								!interface::fs::write_file(sp, got[0].second.first))
							throw Exception("cannot write "+tmp);
						if(interface::aitta::release_kind(zp) != "template")
							throw Exception("not a template (its meta.json's kind)");
						const ss_ dir = interface::aitta::install(zp, sp, user,
								false, "", aitta);
						const ss_ pub = jstr(json::load_string(
								got[0].second.first.c_str()), "key");
						const ss_ vwhy = interface::aitta::listed_vouch(aitta, pub,
								jstr(got[0].first, "author"));
						if(vwhy.empty())
							interface::aitta::record_vouch(user,
									interface::aitta::fingerprint(pub), aitta,
									jstr(got[0].first, "author"));
						done = "the template "+jstr(got[0].first, "title")+" ("+
								jstr(got[0].first, "author")+"/"+
								jstr(got[0].first, "name")+" "+
								jstr(got[0].first, "version")+") in "+dir+(vwhy.empty() ?
								ss_(", its Aitta vouches") : ", unverified: "+vwhy);
					} catch(...){
						interface::fs::remove_all(tmp);
						throw;
					}
					interface::fs::remove_all(tmp);
				}
			} catch(std::exception &e){
				why = e.what();
			}
			return std::function<void()>([this, peer, kind, aitta, got, why,
					done, by, parent](){
				json::Value a = json::object();
				ss_ w = why, what = done;
				if(w.empty() && kind == "template"){
					// Workbench's New lists it
					m_server->emit_event(ss_("kit:templates_changed"));
				} else if(w.empty() && kind == "scene"){
					SessionScope sc(*this, session_of_peer(peer));
					json::Value s = json::object();
					const ss_ sig = got[0].second.first;
					w = add_scene_data(peer, aitta+ss_(1, '\0')+sig+ss_(1, '\0')+
							got[0].second.second, s, parent);
					what = jstr(s, "what");
					s.set("ok", w.empty());
					if(!w.empty())
						s.set("why", w);
					if(!agent_of(peer) && m_peers.count(peer))
						network::access(m_server, [&](network::Interface *inetwork){
							inetwork->send(peer, "kit:scene", s.stringify());
						});
				} else if(w.empty()){
					SessionScope sc(*this, session_of_peer(peer));
					for(auto &g : got){
						const ss_ r = take_package(by, json::load_string(
								g.second.first.c_str()), g.second.second, aitta, true);
						if(r.compare(0, 3, "ok ") != 0){
							w = jstr(g.first, "author")+"/"+jstr(g.first, "name")+": "+
									r;
							break;
						}
						what += (what.empty() ? "" : "; ")+r.substr(3);
					}
					if(!got.empty())
						send_state_all();
				}
				a.set("ok", w.empty());
				a.set(w.empty() ? "what" : "why", w.empty() ? what : w);
				log_i(MODULE, "An install from %s by %s %s: %s", cs(aitta), cs(by),
						w.empty() ? "done" : "refused", cs(w.empty() ? what : w));
				pub_answer(peer, "kit:aitta_install", a, w.empty() ? "Installed: "+
						what : "Refused: "+w, !w.empty());
			});
		});
	}

	// [KIT_AGENTS] publish_log: the log's rows (an admin token's)
	ss_ Module::agent_publish_log(size_t peer, bool &failed)
	{
		bool admin = false;
		account_of(peer, &admin);
		failed = !admin;
		return admin ? pub_log().stringify() : "Refused: the publishing log "
				"is an admin's (an admin token's)";
	}

	// [KIT_PROJECT_EXPORT] A template's first start: the rest of an export
	// from its directory (project_files()), each row checked as a builder's
	// own would be and left out where refused (logged): the textures
	// (stored as uploads, a row's name for one that comes out other renamed),
	// voxel types, item types, sounds and prefabs; each scene's heightmap
	// samples and decorations, rows the World takes as it starts. Its
	// edits.bin's, for import_cells() after
	json::Value Module::import_export(const ss_ &dir)
	{
		size_t textures = 0, took = 0, left = 0, kept = 0, samples = 0,
				decors = 0;
		import_rows(dir, false, textures, took, left, kept);
		const json::Value edits = read_edits(dir);
		import_hm(edits, samples, decors);
		// (a template with none of an export's files says nothing)
		bool any = false;
		for(const char *f : {"textures", "voxels.json", "items.json",
				"sounds.json", "prefabs.json", "weaves.json", "edits.bin"})
			any = any || interface::fs::path_exists(dir+"/"+f);
		if(any)
			log_i(MODULE, "The template's export: %zu textures, %zu rows (%zu "
					"left out), %zu heightmap samples, %zu decorations", textures,
					took, left, samples, decors);
		return edits;
	}

	ss_ Module::request_of(const Entity &e, const Instance &in, const Run &r)
	{
		ss_ o = "Rreturn {type=";
		lua_lit(json::Value(in.type), o);
		o += ",handler=";
		lua_lit(json::Value(r.handler), o);
		o += ",id="+itos(e.id);
		// [KIT_PANEL_PARENT]
		if(const uint64_t pn = panel_of(e))
			o += ",panel="+itos(pn);
		// [KIT_TOOLS_1] a player's entity (kit/health respawns them);
		// [KIT_GUIDE_BOTS_2] a bot's
		if(e.kind == "player" || is_bot(e))
			o += ",is_player=true";
		if(e.has_pos){
			// [KIT_NESTING] the world's
			double w[3];
			Turn wq;
			world_of(e, w, &wq);
			o += ",pos={";
			for(int k = 0; k < 3; k++){
				lua_lit(json::Value(w[k]), o);
				o += ',';
			}
			o += "},yaw=";
			lua_lit(json::Value(wq.yaw()), o);
		}
		o += ",params=";
		// [KIT_INVENTORY_PLAY] Kit's own inventory stores by the rules
		lua_lit(in.type == "kit/inventory" ? inv_params() : in.params, o);
		o += ",state=";
		lua_lit(in.state, o);
		o += ",args=";
		lua_lit(r.args, o);
		o += ",nargs="+itos(r.args.size());
		// [KIT_GENERATORS] (4z37f) a build's: its children's cap, and its
		// scene's entities (not its own children): {id, name, types, pos
		// (the world's), yaw}
		if(r.handler == "on_build"){
			o += ",max_children="+itos(m_types[in.type].children)+",entities={";
			ss_ gs;
			scene_of(e, &gs);
			size_t n = 0;
			for(auto &x : m_entities){
				ss_ xs;
				if(x.first == e.id || !authored(x.second) ||
						!x.second.kind.empty() || (uint64_t)json::jint(
						x.second.built, "by", 0) == e.id ||
						!scene_of(x.second, &xs) || xs != gs || ++n > MAX_BUILT_MOST)
					continue;
				json::Value ej = json::object(), ts = json::array();
				ej.set("id", (int64_t)x.first);
				ej.set("name", x.second.name);
				for(const Instance &xi : x.second.comps)
					ts.append(xi.type);
				ej.set("types", ts);
				if(x.second.has_pos){
					double w[3];
					Turn wq;
					world_of(x.second, w, &wq);
					json::Value pj = json::array();
					for(int k = 0; k < 3; k++)
						pj.append(w[k]);
					ej.set("pos", pj);
					ej.set("yaw", wq.yaw());
				}
				lua_lit(ej, o);
				o += ',';
			}
			o += "}";
		}
		// The player who set it off (their entity, their name), and their
		// inventory's provider: the replacing instance, or their entity's
		// own kit/inventory (itself, or its type, id, params and state)
		const uint64_t pid = player_id(r.by);
		json::Value names = json::object();
		// [KIT_GUIDE_BOTS] a bot's ("bot:<id>"); [KIT_GUIDE_BOTS_2] the
		// player of its runs, its own inventory
		const Entity *run_bot = bot_of(r.by);
		if(run_bot)
			names.set(r.by, bot_name(*run_bot));
		if(pid || run_bot){
			const uint64_t aid = pid ? pid : run_bot->id;
			if(pid)
				names.set(r.by, m_entities[pid].name);
			o += ",player_id="+itos(aid)+",player=";
			lua_lit(json::Value(r.by), o);
			uint64_t inv_id = 0;
			size_t inv_comp = 0;
			const Instance *pv_ = provider_for(aid, inv_id, inv_comp);
			if(app_items() && pid){
				// [KIT] stage 6a: the app's own, as Kit's counts are read
				o += ",items=";
				auto ai = m_app_items.find(m_entities[pid].name);
				lua_lit(ai == m_app_items.end() ? json::object() : ai->second, o);
			} else if(!pv_){
				o += ",items={}";
			} else if(pv_ == &in){
				o += ",inv_self=true";
			} else {
				o += ",inv={type=";
				lua_lit(json::Value(pv_->type), o);
				o += ",id="+itos(inv_id)+",params=";
				lua_lit(pv_->type == "kit/inventory" ? inv_params() :
						pv_->params, o);
				o += ",state=";
				lua_lit(pv_->state, o);
				o += "}";
			}
		} else if((r.handler == "on_leave" || r.handler == "on_away") &&
				r.by.compare(0, 7, "player:") == 0){
			// [KIT_GUEST_NO_LEAVE] A guest's entity dropped: who left it, by
			// the id they had (no inventory: it went with the entity)
			// ([KIT_SMALL_PIECES] on_away's too)
			names.set(r.by, player_of(r.by));
			o += ",player_id="+r.by.substr(7)+",player=";
			lua_lit(json::Value(r.by), o);
		}
		// [KIT] stage 4d: the copies it made, every player for a type that
		// reads them, the next ids and what each copy it may make makes
		const size_t ci = &in - &e.comps[0];
		o += ",made={";
		for(auto &p : m_entities)
			if(made_head(p.second, e.id, ci))
				o += itos(p.first)+",";
		o += "}";
		if(m_types[in.type].players){
			json::Value players = json::array();
			// [KIT_CTF] its scene: a player in another is `away`
			ss_ own_scene;
			scene_of(e, &own_scene);
			for(auto &pl : m_players){
				auto it = m_entities.find(pl.second);
				if(it == m_entities.end())
					continue;
				json::Value j = json::object(), st = json::object();
				j.set("id", (int64_t)pl.second);
				j.set("name", pl.first);
				j.set("here", it->second.has_pos);
				for(const Instance &pi : it->second.comps)
					st.set(pi.type, pi.state);
				j.set("state", st);
				// [KIT_CTF] where they are (the world's, their feet's cell's
				// middle), which way they look, alive
				if(it->second.has_pos){
					double w[3];
					world_of(it->second, w);
					json::Value pos = json::array();
					for(int k = 0; k < 3; k++)
						pos.append(w[k]);
					j.set("pos", pos);
					auto bi = m_bodies.find(peer_of_player(pl.second));
					j.set("yaw", bi != m_bodies.end() ? bi->second.look_yaw :
							it->second.yaw);
					// [KIT_MOVE_DRAW] the body's own heading: its movement state's
					// yaw (a car's nose, a bike's facing), else the entity's
					const json::Value &hy = bi != m_bodies.end() ?
							bi->second.state.get("yaw") : json::Value();
					j.set("heading", hy.is_number() && std::isfinite(hy.as_number()) ?
							hy.as_number() : it->second.yaw);
					ss_ ps;
					scene_of(it->second, &ps);
					if(!own_scene.empty() && ps != own_scene)
						j.set("away", true);
				}
				j.set("alive", player_alive(it->second));
				j.set("by", "player:"+itos(pl.second));
				// [KIT_AGENT_FEEDBACK_1117] the scene they are in (every
				// scene's players are listed: a scene's component filters)
				j.set("scene", actor_scene("player:"+itos(pl.second)));
				players.append(j);
				names.set("player:"+itos(pl.second), pl.first);
			}
			// [KIT_GUIDE_BOTS_2] the bots of the round, placed (one in a
			// round elsewhere is not here): `bot` true, `by` "bot:<id>"
			for(auto &bp : m_entities){
				const Entity &b = bp.second;
				if(!b.has_pos || !is_bot(b))
					continue;
				json::Value j = json::object(), st = json::object();
				j.set("id", (int64_t)b.id);
				j.set("name", bot_name(b));
				j.set("bot", true);
				j.set("by", "bot:"+itos(b.id));
				j.set("here", true);
				for(const Instance &pi : b.comps)
					st.set(pi.type, pi.state);
				j.set("state", st);
				double w[3];
				Turn wq;
				world_of(b, w, &wq);
				j.set("pos", point(w));
				j.set("yaw", wq.yaw());
				// ([KIT_MOVE_DRAW] a driving bot's its drive's state's)
				auto di = m_drives.find(b.id);
				const json::Value &hy = di != m_drives.end() ?
						di->second.state.get("yaw") : json::Value();
				j.set("heading", hy.is_number() && std::isfinite(hy.as_number()) ?
						hy.as_number() : wq.yaw());
				ss_ ps;
				scene_of(b, &ps);
				if(!own_scene.empty() && ps != own_scene)
					j.set("away", true);
				j.set("scene", ps);
				j.set("alive", player_alive(b));
				players.append(j);
				names.set("bot:"+itos(b.id), bot_name(b));
			}
			o += ",players=";
			lua_lit(players, o);
		}
		// [KIT_ZONE_SHAPES] c:params_of: {type = params} of its entity's
		// components, as each one's c.params; read at use, so always current
		if(m_types[in.type].params_of){
			o += ",siblings={";
			for(const Instance &si : e.comps){
				o += "[";
				lua_lit(json::Value(si.type), o);
				o += "]=";
				lua_lit(si.type == "kit/inventory" ? inv_params() : si.params, o);
				o += ",";
			}
			o += "}";
		}
		// [CRAG_BEST_RESET] {input = {id...}}
		if(m_types[in.type].linked_in){
			o += ",linked_in={";
			for(auto &p : linked_in(e.id)){
				o += "[";
				lua_lit(json::Value(p.first), o);
				o += "]={";
				for(uint64_t id : p.second)
					o += itos(id)+",";
				o += "},";
			}
			o += "}";
		}
		// [KIT_CREATURES_8A] what is near (a type's `nearby`: a range or
		// "param:<name>"), and a creature's own
		{
			const Type &ty = m_types[in.type];
			const json::Value &nb = ty.decl.get("nearby");
			const json::Value &rv = nb.is_string() && nb.as_string().compare(0, 6, "param:") == 0 ?
					in.params.get(nb.as_string().substr(6)) : nb;
			if(e.has_pos && rv.is_number() && rv.as_number() > 0){
				o += ",nearby=";
				lua_lit(nearby_of(e, std::min(64.0, rv.as_number()),
						ty.decl.get("sight").is_true()), o);
			}
			if(e.has_pos && ty.decl.get("creature").is_true())
				creature_lit(e, o);
			if(e.has_pos && ty.decl.get("bot").is_true())
				bot_goal_lit(e, o);
			if(ty.decl.get("spawn_spots").is_true() && r.handler == "on_timer")
				spawn_spots_lit(e, in, ci, o);
		}
		// [KIT_CTF] its scene's regions: {id, team, rules, o, n} (the
		// enabled ones; c:region_at picks the smallest holding a cell)
		if(m_types[in.type].regions){
			ss_ scene;
			scene_of(e, &scene);
			json::Value regions = json::array();
			for(auto &p : m_entities){
				const Entity &re = p.second;
				if(!re.has_pos)
					continue;
				for(const Instance &ri : re.comps){
					const Type &rt = m_types[ri.type];
					if(rt.region.empty() || !ri.disabled.empty() ||
							ri.state.get("enabled").is_false())
						continue;
					ss_ rs;
					scene_of(re, &rs);
					if(rs != scene)
						continue;
					int n[3];
					region_extent(ri, rt, n);
					double c[3];
					Turn rq;
					box_frame(re, c, rq);
					json::Value j = json::object(), o = json::array(),
							nn = json::array();
					for(int k = 0; k < 3; k++)
						o.append(c[k]);
					// [KIT_FREE_ROTATION] turned: o its corner cell's middle,
					// q its turn
					if(!rq.none()){
						json::Value q = json::array();
						for(double v : {rq.w, rq.x, rq.y, rq.z})
							q.append(v);
						j.set("q", q);
					}
					for(int k = 0; k < 3; k++)
						nn.append(n[k]);
					j.set("id", (int64_t)re.id);
					j.set("team", (int64_t)team_over(re));
					j.set("rules", ri.state.get("rules").is_object() ?
							ri.state.get("rules") : json::object());
					j.set("o", o);
					j.set("n", nn);
					regions.append(j);
				}
			}
			o += ",regions=";
			lua_lit(regions, o);
		}
		// [KIT_RTS] (4z37zzo) its scene's units
		if(m_types[in.type].units){
			o += ",units=";
			lua_lit(units_lit(e), o);
		}
		// [KIT_MINIGAMES_1] its teams, by id: {id, params, state}
		if(m_types[in.type].teams){
			json::Value teams = json::array();
			for(uint64_t tid : teams_of(e))
				for(const Instance &ti : m_entities[tid].comps)
					if(m_types[ti.type].team){
						json::Value j = json::object();
						j.set("id", (int64_t)tid);
						j.set("params", ti.params);
						j.set("state", ti.state);
						teams.append(j);
						break;
					}
			o += ",teams=";
			lua_lit(teams, o);
			// [KIT_MAP_ROTATION] the composition's scenes
			json::Value scenes = json::array();
			for(auto &sn : m_host.scenes)
				scenes.append(sn.first);
			o += ",scenes=";
			lua_lit(scenes, o);
		}
		// [KIT_VOXEL_STATES] its voxel box's size, and with reads_voxels
		// its voxels: their names and each cell's index in them (from 1; 0:
		// not loaded)
		{
			pv::Vector3DInt32 bo;
			int bn[3];
			if(voxel_box(e, in, bo, bn)){
				o += ",box={"+itos(bn[0])+","+itos(bn[1])+","+itos(bn[2])+"}";
				if(m_types[in.type].reads_voxels){
					const sv_<ss_> cells = read_box(e, bo, bn);
					sm_<ss_, size_t> index;
					ss_ ids;
					o += ",voxels={names={";
					for(const ss_ &c : cells){
						if(c.empty()){
							ids += "0,";
							continue;
						}
						auto it = index.find(c);
						if(it == index.end()){
							it = index.insert(std::make_pair(c,
									index.size() + 1)).first;
							lua_lit(json::Value(c), o);
							o += ",";
						}
						ids += itos(it->second)+",";
					}
					o += "},ids={"+ids+"}}";
				}
			}
		}
		// [KIT_RTS] c:voxel_at, c:voxels_at, c:set_voxels_at
		if(m_types[in.type].world_voxels)
			o += ",world_voxels=true";
		// [KIT_MINIGAMES_FIX] its own name (c:name(c.id)), and whether the
		// player who set it off is elsewhere than its scene
		if(!e.name.empty())
			names.set(itos(e.id), e.name);
		if(pid){
			ss_ scene;
			scene_of(e, &scene);
			if(!peer_of(player_of(r.by), scene))
				o += ",player_away=true";
			// [KIT_SCENE_PACKAGES] the scene they are in
			o += ",player_scene=";
			lua_lit(json::Value(actor_scene(r.by)), o);
		}
		// [KIT_SCENE_PACKAGES] the listed scenes (listed = true), by the
		// scene's id: {{scene, title, author}...}
		if(m_types[in.type].listed){
			o += ",listed=";
			lua_lit(listed_scenes(&e), o);
		}
		o += ",names=";
		lua_lit(names, o);
		// [KIT_SESSIONS_1] the session it runs in (0: the default);
		// [KIT_MINIGAMES_FIX] the entity whose run started it (0: none, a
		// draft's)
		o += ",session="+itos(m_active);
		// [KIT_RECORDS] c.now: the round's clock, the shared time the
		// clients have (kit:clock), in seconds ([KIT_PAUSE_ALONE] its scene's,
		// else that of the player who set it off)
		{
			char now[32];
			ss_ at = m_pauses.empty() ? ss_() : scene_name_of(e);
			if(at.empty() && !m_pauses.empty())
				at = actor_scene(r.by);
			snprintf(now, sizeof now, ",now=%.6f", motion_t(at));
			o += now;
		}
		if(GameSession *gs = active_session())
			o += ",session_maker="+itos(gs->maker)+",session_players="+
					itos(gs->start_players);
		// [KIT_LATE_JOIN] the game sessions it made (from the default
		// round): each one's players now, those its start took and its
		// clock (s)
		if(!m_active){
			o += ",sessions={";
			for(auto &s : m_sessions){
				const GameSession &gs = *s.second;
				if(gs.draft || gs.maker != e.id || gs.maker_comp != ci)
					continue;
				size_t n = 0;
				for(auto &ps : m_peer_session)
					n += ps.second == s.first;
				o += "["+itos(s.first)+"]={players="+itos(n)+",taken="+
						itos(gs.start_players)+",clock="+itos((interface::os::
						game_us() - gs.ctx.clock_base) / 1000000)+"},";
			}
			o += "}";
		}
		o += ",next_id="+itos(m_next_id)+",sizes={";
		for(const auto &s : copy_sizes(e, ci)){
			o += '[';
			lua_lit(json::Value(s.first), o);
			o += "]="+itos(s.second)+",";
		}
		o += "}}";
		return o;
	}

	// One run; what it spent of the meter
	int64_t Module::run(const Run &r)
	{
		m_scan_gen++; // [KIT_ENT_PERF] what it changes: the scans' lists made again
		auto it = m_entities.find(r.entity);
		if(it == m_entities.end() || r.comp >= it->second.comps.size())
			return 0;
		Entity &e = it->second;
		const ss_ type = e.comps[r.comp].type;
		// ([KIT_PLANE] stage 4: "@events", a movement's events, box.c's own)
		if(!e.comps[r.comp].disabled.empty() ||
				(!m_types[type].handlers.count(r.handler) && r.handler != "@events"))
			return 0;
		ss_ answer, error;
		bool runaway = false, in_provider = false;
		int64_t spent = 0;
		m_ret = json::null();
		const ss_ request = request_of(e, e.comps[r.comp], r);
		const uint64_t pid = player_id(r.by);
		// [KIT_GUIDE_BOTS_2] a bot's inventory and team as a player's
		const uint64_t aid = actor_id(r.by);
		uint64_t inv_id = 0;
		size_t inv_comp = 0;
		const bool called = box_call(request, answer, error, &runaway, &spent,
				&in_provider);
		{
			// Its cost ([KIT] stage 4l), to the instance that ran
			auto ci = m_entities.find(r.entity);
			if(ci != m_entities.end() && r.comp < ci->second.comps.size())
				ci->second.comps[r.comp].spent += spent;
		}
		if(!called){
			Instance *pv_ = provider_for(aid, inv_id, inv_comp);
			if(runaway && in_provider && pv_){
				// The inventory's provider ran past it: it is disabled, not
				// the caller; a replacing one's players have their own
				// inventories from then on
				pv_->disabled = "its inventory ran past its budget in entity "+
						itos(r.entity)+"'s "+r.handler;
				m_runtime_dirty = true;
				log_w(MODULE, "Entity %s's %s disabled: %s; the players' "
						"inventory is %s now", cs(itos(inv_id)), cs(pv_->type),
						cs(pv_->disabled), inv_id == aid ? "none" :
						"their entities' own");
				add_log(inv_id, "disabled: "+pv_->disabled);
			} else if(runaway){
				Instance &in = m_entities[r.entity].comps[r.comp];
				in.disabled = r.handler+" ran past its budget";
				m_runtime_dirty = true;
				log_w(MODULE, "Entity %s's %s disabled: %s", cs(itos(r.entity)),
						cs(type), cs(in.disabled));
				add_log(r.entity, "disabled: "+in.disabled);
			} else {
				log_w(MODULE, "Entity %s's %s, %s: %s", cs(itos(r.entity)),
						cs(type), cs(r.handler), cs(error));
				add_log(r.entity, r.handler+": "+error);
			}
			// [KIT_PLAYTEST_REC] to the round's recordings
			if(!m_recs.empty())
				rec_error(0, runaway ? "budget" : "type", r.entity, type,
						r.handler, runaway ? "ran past its budget" : error);
			return spent;
		}
		const json::Value fx = json::load_string(answer.c_str());
		if(fx.get("ret").is_array())
			m_ret = fx.get("ret");
		// [KIT_TOOLS_1] modify_hit's hit as it goes on
		if(fx.get("hit").is_object())
			m_hit_ret = fx.get("hit");
		Instance &in = e.comps[r.comp];
		const Type &t = m_types[type];
		const json::Value &lines = fx.get("log");
		for(unsigned i = 0; i < lines.size(); i++)
			if(lines.at(i).is_string())
				add_log(e.id, lines.at(i).as_string());
		const json::Value &sets = fx.get("set");
		for(unsigned i = 0; i < sets.size(); i++){
			const json::Value &kv = sets.at(i);
			if(!kv.at(0u).is_string())
				continue;
			const ss_ k = kv.at(0u).as_string();
			in.state.set(k, kv.at(1u));
			m_runtime_dirty = true;
			if(t.shared.count(k))
				replicate_state(e, r.comp, k);
			if(type == CHECKPOINT_TYPE && k == "last")
				share_checkpoints(e, in.state.get("last"));
			if(t.team && k == "members")
				m_fog_due.insert(m_active); // [KIT_RTS] after the queue
		}
		// [KIT_TEAM_JOIN_LEAVES_OTHERS] A team joined: the player out of the
		// scene's other teams (respawn_at takes the last one they are in)
		if(t.team && aid && r.handler == "on_input" &&
				jstr_at(r.args, 0) == "join" && in_team(aid, e.id))
			leave_teams(aid, e);
		const json::Value &emits = fx.get("emit");
		json::Value tried_out = json::array();
		for(unsigned i = 0; i < emits.size(); i++){
			const ss_ output = emits.at(i).at(0u).is_string() ?
					emits.at(i).at(0u).as_string() : ss_();
			if(!t.outputs.count(output)){
				log_w(MODULE, "Entity %s's %s emits %s, which it does not "
						"declare", cs(itos(e.id)), cs(type), cs(output));
				add_log(e.id, "emits "+output+", which it does not declare");
				continue;
			}
			// [KIT] stage 4d: the value as the output declares it
			const ss_ &ot = t.out_types.at(output);
			json::Value value = emits.at(i).at(1u);
			if(!signal_ok(ot, value)){
				log_w(MODULE, "Entity %s's %s emits %s %s, which is no %s: "
						"not sent", cs(itos(e.id)), cs(type), cs(output),
						cs(value.stringify().substr(0, 64)), cs(ot));
				add_log(e.id, "emits "+output+" "+value.stringify().substr(0,
						64)+", which is no "+ot+": not sent");
				continue;
			}
			if(ot == "none")
				value = json::null();
			// [KIT_GUIDE_BOTS_2] c:emit(output, value, by): as by a player or
			// bot it reaches (a flag's taker)
			ss_ eby = r.by;
			const json::Value &ev3 = emits.at(i).at(2u);
			if(ev3.is_string() && actor_id(ev3.as_string()) &&
					reach(e, r.comp, r.by).count(actor_id(ev3.as_string())))
				eby = ev3.as_string();
			if(!m_watches.empty())
				watch_fired(e.id, r.comp, output, value);
			if(m_cam.rec && m_active == m_cam.rec_session)
				play_fired(e, output, value, eby);
			if(m_test.on && m_active == m_test.session)
				playtest_fired(e, in, output, value, eby);
			if(!m_recs.empty())
				rec_emit(eby, e, output, value); // [KIT_PLAYTEST_REC]
			if(r.tried){
				json::Value o = json::array();
				o.append(output);
				o.append(value);
				tried_out.append(o);
			}
			for(const Link &l : in.links){
				if(l.output != output)
					continue;
				if(r.hops + 1 > MAX_HOPS){
					log_w(MODULE, "A signal loop cut: entity %s's %s -> entity "
							"%s's %s, past %i links", cs(itos(e.id)), cs(output),
							cs(itos(l.to)), cs(l.input), MAX_HOPS);
					add_log(e.id, "a signal loop cut at "+output+" -> "+
							itos(l.to)+"."+l.input);
					continue;
				}
				// [KIT_SCENE_PACKAGES] one by name: that entity in the scene
				// of the player who set it off, else dropped
				uint64_t to = l.to;
				if(!l.name.empty()){
					ss_ why;
					to = named_in_scene(l.name, eby, why);
					if(!to){
						log_w(MODULE, "Entity %s's %s -> \"%s\".%s dropped: %s",
								cs(itos(e.id)), cs(output), cs(l.name), cs(l.input),
								cs(why));
						add_log(e.id, output+" -> \""+l.name+"\"."+l.input+
								" dropped: "+why);
						continue;
					}
				}
				if(l.visible){
					ss_ scene;
					scene_of(e, &scene);
					auto pf = m_play_flows.find(scene);
					if(pf == m_play_flows.end())
						pf = m_play_flows.emplace(scene, json::array()).first;
					if(pf->second.size() < MAX_FLOWS){
						json::Value f = json::array();
						f.append((int64_t)e.id);
						f.append(output);
						f.append((int64_t)to);
						f.append(l.input);
						pf->second.append(f);
					}
				}
				const uint64_t from = e.id;
				const ss_ input = l.input;
				deliver(to, input, value, eby, r.hops + 1, from, output);
				// [KIT_SYMMETRY] from outside its group, to each copy too
				// (simplified: a scan of the entities each such signal)
				const uint64_t sid = sym_source(to);
				if(sid && sym_source(from) != sid && copy_by(from) != sid){
					sv_<uint64_t> copies;
					for(auto &x : m_entities)
						if(copy_by(x.second) == sid && (uint64_t)json::jint(
								x.second.built, "source", 0) == to)
							copies.push_back(x.first);
					for(uint64_t c : copies)
						deliver(c, input, value, eby, r.hops + 1, from, output);
				}
			}
		}
		// [KIT_TRY_INPUTS] The Try's answer: what it emitted, nothing too
		if(r.tried){
			json::Value a = json::object();
			a.set("id", (int64_t)r.entity);
			a.set("input", r.args.at(0u));
			a.set("emitted", tried_out);
			log_i(MODULE, "A try of entity %s's %s emitted %s", cs(itos(r.entity)),
					cs(r.args.at(0u).stringify()), cs(tried_out.stringify().
					substr(0, 200)));
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(r.tried - 1, "kit:tried", a.stringify());
			});
		}
		// The provider's state, changed by the inventory calls of this run
		Instance *pv_ = provider_for(aid, inv_id, inv_comp);
		const json::Value &inv_set = fx.get("inv_set");
		if(pv_ && pv_ != &in && inv_set.size()){
			Entity &pe = m_entities[inv_id];
			for(unsigned i = 0; i < inv_set.size(); i++){
				const json::Value &kv = inv_set.at(i);
				if(!kv.at(0u).is_string())
					continue;
				const ss_ k = kv.at(0u).as_string();
				pv_->state.set(k, kv.at(1u));
				m_runtime_dirty = true;
				if(m_types[pv_->type].shared.count(k))
					replicate_state(pe, inv_comp, k);
			}
		}
		const json::Value &voxel = fx.get("voxel");
		if(voxel.is_string() && !voxel.as_string().empty()){
			// The cells it owns, or a grants type's or a region's box
			// ([KIT_TRIGGER_DIG]: kit/region's dig_out), MAX_SET_CELLS at most
			sv_<pv::Vector3DInt32> cells = owned_cells(e);
			if(!t.owns_voxel && (!t.grants.empty() || !t.region.empty()) &&
					e.has_pos){
				int n[3];
				if(!t.region.empty())
					region_extent(in, t, n);
				else
					extent(in.params.get(t.grants), n);
				const pv::Vector3DInt32 o = voxel_p(e);
				double bo[3];
				Turn bq;
				box_frame(e, bo, bq);
				if(n[0] * n[1] * n[2] > MAX_SET_CELLS){
					log_w(MODULE, "Entity %s's %s sets %i cells, past %i",
							cs(itos(e.id)), cs(type), n[0] * n[1] * n[2],
							MAX_SET_CELLS);
				} else if(!t.region.empty() && !bq.none()){
					// [KIT_FREE_ROTATION] the world's cells with their middles in it
					double lo[3], hi[3];
					for(int k = 0; k < 3; k++)
						lo[k] = bo[k], hi[k] = bo[k];
					for(int c = 0; c < 8; c++){
						double v[3];
						for(int k = 0; k < 3; k++)
							v[k] = c >> k & 1 ? n[k] - 0.5 : -0.5;
						bq.apply(v);
						for(int k = 0; k < 3; k++){
							lo[k] = std::min(lo[k], bo[k] + v[k]);
							hi[k] = std::max(hi[k], bo[k] + v[k]);
						}
					}
					for(int x = std::floor(lo[0]); x <= std::ceil(hi[0]); x++)
						for(int y = std::floor(lo[1]); y <= std::ceil(hi[1]); y++)
							for(int z = std::floor(lo[2]); z <= std::ceil(hi[2]); z++){
								const double p[3] = {(double)x, (double)y, (double)z};
								if(box_holds(bo, bq, n, p))
									cells.push_back(pv::Vector3DInt32(x, y, z));
							}
				} else {
					for(int x = 0; x < n[0]; x++)
						for(int y = 0; y < n[1]; y++)
							for(int z = 0; z < n[2]; z++)
								cells.push_back(o + pv::Vector3DInt32(x, y, z));
				}
			}
			if(cells.empty()){
				log_w(MODULE, "Entity %s's %s sets a voxel it does not own",
						cs(itos(e.id)), cs(type));
			} else {
				for(const pv::Vector3DInt32 &p : cells){
					Write w;
					w.scene = scene_of(e);
					w.p = p;
					w.voxel = voxel.as_string();
					w.by = r.by;
					// A game change, or a build of the player who set it
					// off (the type's builds)
					w.origin = t.builds && pid ? 'b' : 'g';
					if(!set_voxel(w))
						m_pending_voxels.push_back(w);
				}
			}
		}
		// [KIT_SOUNDS] c:sound(name, {everywhere}): at the entity (none
		// placed, or everywhere: not positional), heard in its scene (one
		// with no scene: in every one)
		const json::Value &sounds = fx.get("sounds");
		for(unsigned i = 0; i < sounds.size(); i++){
			ss_ scene;
			const bool in_scene = scene_of(e, &scene) != nullptr ||
					!scene.empty();
			double w[3];
			const bool at = e.has_pos && !sounds.at(i).at(1u).is_true();
			if(at)
				world_of(e, w);
			// ([KIT_RTS] a positional one not to whom the fog keeps it from)
			play_sound(jstr_at(sounds.at(i), 0), in_scene ? &scene : nullptr,
					at ? w : nullptr, "entity "+itos(e.id)+"'s "+type, 0, e.id);
		}
		// [KIT_PARTICLES] c:effect, c:event
		const json::Value &effects = fx.get("effects");
		for(unsigned i = 0; i < effects.size(); i++)
			effect_fx(e, type, effects.at(i));
		const json::Value &events = fx.get("events");
		for(unsigned i = 0; i < events.size(); i++)
			event_fx(e, type, events.at(i), r.by);
		const json::Value &vx = fx.get("voxels");
		if(vx.is_array() && vx.size())
			set_voxels(e, in, vx, r.by, t.builds && pid ? 'b' : 'g');
		// [KIT_RTS] c:set_voxels_at
		const json::Value &vw = fx.get("voxels_at");
		if(vw.is_array() && vw.size() && t.world_voxels)
			set_voxels(e, in, vw, r.by, t.builds && pid ? 'b' : 'g', true);
		// c:after(seconds, name, {player = id}): {{name, seconds, player}}
		const json::Value &after = fx.get("after");
		for(unsigned i = 0; i < after.size(); i++){
			const json::Value &a = after.at(i);
			const ss_ name = a.at(0).is_string() ? a.at(0).as_string() : "";
			const double s = a.at(1).is_number() ? a.at(1).as_number() : -1;
			ss_ player;
			const json::Value &pl = a.at(2);
			if(pl.is_number() && pl.as_number() > 0)
				player = "player:" + itos((int64_t)pl.as_number());
			else if(pl.is_string())
				player = pl.as_string();
			if(!player.empty() && !player_id(player)){
				log_w(MODULE, "Entity %s's %s: after: %s is no player",
						cs(itos(e.id)), cs(type), cs(player));
				continue;
			}
			// The running timer set again: from its due time, so a chain
			// keeps its period (a tick late at most, not a tick each)
			const bool own = r.timer_due && r.handler == "on_timer" &&
					jstr_at(r.args, 0) == name && jstr_at(r.args, 1) == player;
			set_timer(e, in, name, player, s, r.by, own ? r.timer_due : 0);
		}
		const ss_ who = player_of(r.by);
		// [KIT_BODY_VARS] c:body_var (before a teleport: its put has them)
		const json::Value &bvars = fx.get("body_var");
		for(unsigned i = 0; i < bvars.size(); i++)
			body_var_fx(e, r.comp, r.by, bvars.at(i));
		const json::Value &tp = fx.get("teleport");
		if(tp.is_array()){
			// [KIT_GUIDE_BOTS_2] a bot's run: the bot
			if(const Entity *tb = bot_of(r.by))
				bot_teleport(e, type, *tb, tp, fx.get("teleport_yaw"),
						fx.get("teleport_entity"));
			else
				teleport(e, type, who, tp, fx.get("teleport_yaw"),
						fx.get("teleport_scene"), fx.get("teleport_entity"));
		}
		// [KIT_CTF] c:move (its own entity), c:speed (players it reaches)
		const json::Value &mv = fx.get("move");
		if(mv.is_array())
			move_fx(e, r.comp, mv, r.by);
		const json::Value &speeds = fx.get("speed");
		for(unsigned i = 0; i < speeds.size(); i++)
			speed_fx(e, r.comp, r.by, speeds.at(i));
		const json::Value &set_params = fx.get("set_param");
		for(unsigned i = 0; i < set_params.size(); i++)
			set_param_fx(e, r.comp, r.by, set_params.at(i));
		// [KIT_CREATURES_8A] c:propose_move
		const json::Value &pm = fx.get("propose");
		if(pm.is_object() || pm.is_false())
			propose_fx(e, type, pm);
		// [KIT_ENT_PERF] c:fire
		const json::Value &fires = fx.get("fire");
		for(unsigned i = 0; i < fires.size(); i++)
			fire_fx(e, type, r.by, fires.at(i));
		// [KIT_RTS] (4z37zzo) c:order (a reads_units type's)
		const json::Value &orders = fx.get("order");
		for(unsigned i = 0; i < orders.size() && m_types[type].units; i++)
			order_fx(e, r.by, orders.at(i));
		// [KIT_GUIDE_BOTS] c:use (a bot's)
		if(fx.get("use").is_number() && m_types[type].decl.get("bot").is_true())
			bot_use(e.id, (uint64_t)std::max(0.0, fx.get("use").as_number()));
		// [KIT_GOAL_PRIORITIES] c:use_item (a bot's)
		if(fx.get("use_item").is_string() && m_types[type].decl.get("bot").is_true())
			bot_use_item(e.id, fx.get("use_item").as_string());
		// [KIT_GUIDE_STATIONS] c:drive, c:leave_seat (a bot's)
		if((fx.get("drive").is_array() || fx.get("drive").is_false()) &&
				m_types[type].decl.get("bot").is_true())
			bot_drive(e.id, fx.get("drive"));
		// [KIT_CARRY_ATTACH] c:attach, c:detach
		const json::Value &att = fx.get("attach");
		if(att.is_array())
			attach_fx(e, r.comp, r.by, att);
		else if(att.is_false() && m_attached.count(e.id))
			detach(e.id, "c:detach");
		const json::Value &apps = fx.get("app");
		for(unsigned i = 0; i < apps.size(); i++)
			app_call(e, type, r.by, who, apps.at(i));
		const json::Value &sessions = fx.get("sessions");
		if(sessions.size())
			session_fx(e, r.comp, r, sessions);
		const json::Value &items = fx.get("items");
		if(!who.empty() && !items.is_undefined())
			got_items(e, type, who, items);
		// [KIT_CTF] a health's c:died(by, type) on a player's entity; a
		// component's c:respawn_waiting(), c:hurt() and c:explode() (each
		// running the targets' hooks now: what the caller's run() reads
		// kept)
		const json::Value &died = fx.get("died");
		const json::Value &hurts = fx.get("hurt");
		const json::Value &blasts = fx.get("explode");
		const bool actor = e.kind == "player" || is_bot(e);
		// ([KIT_RACE_PIECES] c:respawn_waiting(player): a list of ids)
		const json::Value &rw = fx.get("respawn_waiting");
		if((died.is_array() && actor) || rw.is_true() || rw.size() ||
				hurts.size() || blasts.size()){
			const json::Value ret = m_ret, hit_ret = m_hit_ret;
			const uint64_t self = e.id;
			if(died.is_array() && actor)
				player_death(self, r.by, name_ok(jstr_at(died, 1)) ?
						jstr_at(died, 1) : ss_("normal"));
			if(rw.is_true())
				log_i(MODULE, "Entity %s's %s respawns %i waiting players",
						cs(itos(self)), cs(type), respawn_waiting());
			for(unsigned i = 0; !rw.is_true() && i < rw.size(); i++){
				const uint64_t pid = rw.at(i).is_number() ?
						(uint64_t)rw.at(i).as_number() : 0;
				log_i(MODULE, "Entity %s's %s respawns waiting player %s: %s",
						cs(itos(self)), cs(type), cs(itos(pid)),
						pid && respawn_waiting(pid) ? "back" : "not waiting");
			}
			for(unsigned i = 0; i < hurts.size() && m_entities.count(self);
					i++)
				hurt(m_entities[self], type, hurts.at(i), r.by);
			for(unsigned i = 0; i < blasts.size() && m_entities.count(self);
					i++)
				explode(m_entities[self], type, blasts.at(i), r.by);
			m_ret = ret;
			m_hit_ret = hit_ret;
		}
		// [KIT] stage 4d: entities: copies made, signals sent, removals
		// (last: the instance itself may go)
		const uint64_t self = e.id;
		const size_t comp = r.comp;
		const json::Value &spawns = fx.get("spawn");
		for(unsigned i = 0; i < spawns.size(); i++)
			spawn(self, comp, r.by, spawns.at(i));
		// [KIT_GENERATORS] (4z37f)
		const json::Value &gens = fx.get("generate");
		for(unsigned i = 0; i < gens.size() && m_entities.count(self); i++)
			live_generate(self, comp, r.by, gens.at(i));
		const json::Value &sends = fx.get("send");
		if(sends.size()){
			const std::set<uint64_t> rch = reach(m_entities[self], comp, r.by);
			for(unsigned i = 0; i < sends.size(); i++){
				const json::Value &s = sends.at(i);
				const uint64_t to = s.at(0u).is_number() ?
						(uint64_t)std::max(0.0, s.at(0u).as_number()) : 0;
				const ss_ input = jstr_at(s, 1);
				if(!rch.count(to) || r.hops + 1 > MAX_HOPS){
					add_log(self, "send "+input+" to "+itos(to)+" refused: "+
							(rch.count(to) ? "past "+itos(MAX_HOPS)+" links" :
							"not one it reaches"));
					continue;
				}
				// [KIT_LOBBY] c:send(id, input, value, by): as by a player or
				// bot it reaches (kit/lobby's screens to each player's own)
				ss_ sby = r.by;
				const json::Value &sb = s.at(3u);
				if(sb.is_string() && actor_id(sb.as_string()) &&
						rch.count(actor_id(sb.as_string())))
					sby = sb.as_string();
				deliver(to, input, s.at(2u), sby, r.hops + 1, self, "send");
			}
		}
		const json::Value &removes = fx.get("remove");
		for(unsigned i = 0; i < removes.size(); i++)
			if(removes.at(i).is_number())
				remove_entity(self, comp, r.by,
						(uint64_t)std::max(0.0, removes.at(i).as_number()));
		if(spawns.size() || removes.size()){
			own_voxels();
			pick_provider();
		}
		return spent;
	}

	// ---- The editor (api.h: edit mode, the packet kit:edit)

	void Module::set_editor(const ss_ &player, bool can)
	{
		m_rights[player] = can;
		log_i(MODULE, "%s %s edit rights (the app's)", cs(player),
				can ? "has" : "has no");
		recheck_rights();
	}

	// The accounts' name of a peer and whether it is the server's admin
	// (the launcher's own user is): "" and false without builtin/accounts
	ss_ Module::account_of(size_t peer, bool *admin)
	{
		ss_ name;
		bool a = false;
		// [KIT_AGENT_NEXT_1] the server's camera: nobody's
		if(peer && peer == m_cam.peer){
			if(admin)
				*admin = false;
			return "";
		}
		// [KIT_AGENTS] an agent's: an admin with an admin token only
		if(const Agent *ag = agent_of(peer)){
			if(ag->scope == "admin")
				accounts::access(m_server, [&](accounts::Interface *i){
					a = i->is_admin(ag->account);
				});
			if(admin)
				*admin = a;
			return ag->account;
		}
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				name = i->name_of(peer);
				a = i->is_local(peer) || (!name.empty() && i->is_admin(name));
			});
		if(admin)
			*admin = a;
		return name;
	}

	bool Module::is_builder(const ss_ &account)
	{
		bool b = false;
		if(!account.empty() && m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				b = i->has_priv(account, "builder");
			});
		return b;
	}

	bool Module::can_edit_u(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return false;
		// [KIT_AGENTS] an agent's: its account's (an admin token or not)
		if(const Agent *ag = agent_of(peer))
			return can_edit_account(ag->account);
		auto o = m_rights.find(pi->second.name);
		if(o != m_rights.end())
			return o->second;
		bool admin = false;
		const ss_ name = account_of(peer, &admin);
		return admin || is_builder(name);
	}

	// By the account alone: an agent's, checked before it has a peer
	bool Module::can_edit_account(const ss_ &account)
	{
		auto o = m_rights.find(account);
		if(o != m_rights.end())
			return o->second;
		bool admin = false;
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				admin = i->is_admin(account);
			});
		return admin || is_builder(account);
	}

	// An editor who lost the rights leaves edit mode; the admins' lists
	// of who is a builder are sent again
	void Module::recheck_rights()
	{
		bool left = false;
		for(auto &p : m_peers){
			if(!p.second.editing)
				continue;
			if(!can_edit(p.first)){
				tools(p.second, p.first, false);
				left = true;
				log_i(MODULE, "%s left edit mode: no edit rights now",
						cs(p.second.name));
			}
			send_state(p.first);
		}
		if(left)
			send_builders();
	}

	void Module::on_privs_u(const accounts::Login &login)
	{
		recheck_rights();
		auto pi = m_peers.find(login.peer);
		if(pi != m_peers.end() && !pi->second.editing)
			send_state(login.peer);
	}

	// ---- Origins ([KIT] stage 4c): a round's builds, game changes and live
	// edits. A cell's mark is beside its section's copy; Stop reads them

	ss_ Module::scene_name(main_context::SceneReference ref)
	{
		for(auto &s : m_host.scenes)
			if(s.second == ref)
				return s.first;
		return "";
	}

	// [KIT_VOXEL_FORMAT] A voxel's state where its section is loaded: its
	// word less its light (id, param, tint), what undo, the round's copies
	// and the marks keep, so a shape's facing and a tint survive them
	uint32_t Module::state_mask(const interface::VoxelFormat &f)
	{
		uint32_t m = 0;
		f.id.set(m, 0xffffffff);
		if(f.param.bound() && f.param.plane == f.id.plane)
			f.param.set(m, 0xffffffff);
		if(f.tint.bound() && f.tint.plane == f.id.plane)
			f.tint.set(m, 0xffffffff);
		return m;
	}

	// (A heightmap's cell not loaded: 0, never written, air)
	bool Module::voxel_id(voxelworld::Instance *w, const pv::Vector3DInt32 &p,
			uint32_t &id)
	{
		if(!loaded(w, p)){
			if(!w || !hm_world_of(w))
				return false;
			id = 0;
			return true;
		}
		const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
		id = w->get_voxel(p, true).data & state_mask(f);
		return true;
	}

	// "<scene>:x,y,z", the section of a cell
	ss_ Module::section_key(const ss_ &scene, voxelworld::Instance *w,
			const pv::Vector3DInt32 &p)
	{
		const pv::Vector3DInt16 ss = w->get_section_size_voxels();
		return scene+":"+itos(div_floor(p.getX(), ss.getX()))+","+
				itos(div_floor(p.getY(), ss.getY()))+","+
				itos(div_floor(p.getZ(), ss.getZ()));
	}

	// "<scene>:x,y,z", the section of a cell of a Kit scene's World
	ss_ Module::cell_key(const ss_ &scene, int x, int y, int z)
	{
		const World *wd = world_named(scene);
		const int S = wd ? wd->section_size : 64;
		return scene+":"+itos(div_floor(x, S))+","+itos(div_floor(y, S))+
				","+itos(div_floor(z, S));
	}

	// A game session's room for a write to a section (its key): one it
	// wrote, or SESSION_MAX_WRITTEN not reached; `take` counts it in. The
	// default round and a draft have no bound
	bool Module::session_room(const ss_ &key, bool take)
	{
		GameSession *gs = active_session();
		if(!gs || gs->draft || gs->written.count(key))
			return true;
		if(gs->written.size() >= SESSION_MAX_WRITTEN)
			return false;
		if(take)
			gs->written.insert(key);
		return true;
	}

	// "Always keep builds": keep_builds of the first between_plays instance
	// (kit/player_state)
	bool Module::always_keep()
	{
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].between_plays)
					return in.params.get("keep_builds").is_true();
		return false;
	}

	// A cell the round wrote to, as written: origin 'g' a game change (a
	// build's mark there goes: the game wrote last; an edit's stays, and
	// one under the build is the mark again), 'b' a build by `who` (kept as
	// made with "Always keep builds"; over an edit, the edit kept under
	// it), 'k' kept as made. Running only: Stopped, every write is the
	// start's
	void Module::mark(voxelworld::Instance *w, main_context::SceneReference ref,
			const pv::Vector3DInt32 &p, char origin, const ss_ &who)
	{
		if(!m_session.running || m_host.persistent)
			return;
		const ss_ scene = scene_name(ref);
		if(scene.empty())
			return;
		const ss_ key = section_key(scene, w, p);
		const auto c = std::make_tuple(p.getX(), p.getY(), p.getZ());
		auto si = m_marks.find(key);
		Mark *old = nullptr;
		if(si != m_marks.end()){
			auto ci = si->second.find(c);
			if(ci != si->second.end())
				old = &ci->second;
		}
		if(origin == 'g' || who.empty()){
			if(!old || old->kind == 'k')
				return;
			if(old->under_by.empty()){
				si->second.erase(c);
			} else {
				old->kind = 'k';
				old->by = old->under_by;
				old->id = old->under_id;
				old->under_by.clear();
				old->under_id = 0;
			}
			m_marks_dirty.insert(key);
			return;
		}
		Mark m;
		if(!voxel_id(w, p, m.id))
			return;
		m.kind = origin == 'k' || always_keep() ? 'k' : 'b';
		m.by = who;
		if(m.kind == 'b' && old){
			m.under_by = old->kind == 'k' ? old->by : old->under_by;
			m.under_id = old->kind == 'k' ? old->id : old->under_id;
		}
		m_marks[key][c] = m;
		m_marks_dirty.insert(key);
	}

	void Module::player_wrote_u(size_t peer, int x, int y, int z, bool build)
	{
		auto pi = m_peers.find(peer);
		if(!m_hosted || !m_session.running || pi == m_peers.end())
			return;
		auto si = m_host.scenes.find(pi->second.scene);
		if(si == m_host.scenes.end())
			return;
		const char origin = pi->second.editing ? 'k' : build ? 'b' : 'g';
		session_room(cell_key(pi->second.scene, x, y, z), true);
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(si->second);
			if(w)
				mark(w, si->second, pv::Vector3DInt32(x, y, z), origin,
						pi->second.name);
		});
		log_v(MODULE, "(%i,%i,%i) by %s: %s", x, y, z, cs(pi->second.name),
				origin == 'k' ? "an edit" : origin == 'b' ? "a build" :
				"a game change");
	}

	void Module::save_marks()
	{
		if(m_marks_dirty.empty() || !m_store)
			return;
		m_store->batch([&](){
			for(const ss_ &key : m_marks_dirty){
				kept_to_copies(key);
				auto it = m_marks.find(key);
				if(it == m_marks.end() || it->second.empty()){
					m_store->remove("marks:"+key);
					if(it != m_marks.end())
						m_marks.erase(it);
					continue;
				}
				json::Value j = json::object();
				for(auto &c : it->second){
					json::Value a = json::array();
					a.append(ss_(1, c.second.kind));
					a.append(c.second.by);
					a.append((int64_t)c.second.id);
					if(!c.second.under_by.empty()){
						a.append(c.second.under_by);
						a.append((int64_t)c.second.under_id);
					}
					j.set(itos(std::get<0>(c.first))+","+
							itos(std::get<1>(c.first))+","+
							itos(std::get<2>(c.first)), a);
				}
				m_store->set("marks:"+key, j.stringify());
			}
		});
		m_marks_dirty.clear();
	}

	void Module::load_marks()
	{
		for(const ss_ &k : m_store->list("marks:")){
			ss_ v;
			if(!m_store->get(k, v))
				continue;
			const json::Value j = json::load_string(v.c_str());
			if(!j.is_object())
				continue;
			auto &cells = m_marks[k.substr(6)];
			for(json::Iterator it(j); it; ++it){
				int x = 0, y = 0, z = 0;
				if(sscanf(it.key().c_str(), "%d,%d,%d", &x, &y, &z) != 3 ||
						!(*it).at(1u).is_string() || !(*it).at(2u).is_number())
					continue;
				Mark m;
				m.kind = jstr_at((*it), 0) == "k" ? 'k' : 'b';
				m.by = (*it).at(1u).as_string();
				m.id = (uint32_t)(*it).at(2u).as_number();
				if(m.kind == 'b' && (*it).at(3u).is_string() &&
						(*it).at(4u).is_number()){
					m.under_by = (*it).at(3u).as_string();
					m.under_id = (uint32_t)(*it).at(4u).as_number();
				}
				cells[std::make_tuple(x, y, z)] = m;
			}
		}
	}

	json::Value Module::discarded_counts(const sv_<Discarded> &l)
	{
		json::Value n = json::object();
		for(const Discarded &d : l)
			n.set(d.by, n.get(d.by).is_number() ?
					(int64_t)n.get(d.by).as_number() + 1 : (int64_t)1);
		return n;
	}

	ss_ Module::counts_text(const json::Value &n)
	{
		ss_ s;
		for(json::Iterator it(n); it; ++it)
			s += (s.empty() ? "" : ", ")+it.key()+" "+(*it).stringify();
		return s;
	}

	void Module::save_discarded()
	{
		if(m_discarded.empty()){
			m_store->remove("discarded");
			return;
		}
		json::Value a = json::array();
		for(const Discarded &d : m_discarded){
			json::Value j = json::object(), p = json::array();
			j.set("by", d.by);
			if(!d.entity.is_undefined()){
				j.set("entity", d.entity);
				j.set("removed", d.removed);
				a.append(j);
				continue;
			}
			for(int k = 0; k < 3; k++)
				p.append((int64_t)d.p[k]);
			j.set("scene", d.scene);
			j.set("p", p);
			j.set("id", (int64_t)d.id);
			a.append(j);
		}
		m_store->set("discarded", a.stringify());
	}

	void Module::discarded_from(const json::Value &a)
	{
		for(unsigned i = 0; i < a.size(); i++){
			const json::Value &j = a.at(i);
			Discarded d;
			d.scene = jstr(j, "scene");
			d.by = jstr(j, "by");
			d.id = (uint32_t)json::jint(j, "id", 0);
			if(j.get("entity").is_object() && !d.by.empty()){
				d.entity = j.get("entity").deepcopy();
				d.removed = j.get("removed").is_true();
				m_discarded.push_back(d);
				continue;
			}
			if(!pos_ok(j.get("p")) || d.by.empty())
				continue;
			for(unsigned k = 0; k < 3; k++)
				d.p[k] = (int)j.get("p").at(k).as_number();
			m_discarded.push_back(d);
		}
	}

	// Cells put into the world as they were at Stop: how many could be
	// (a section not loaded is loaded for them, as a copy is)
	size_t Module::put_cells(const sv_<Discarded> &cells)
	{
		size_t n = 0;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(const Discarded &d : cells){
				if(!d.entity.is_undefined())
					continue;
				auto si = m_host.scenes.find(d.scene);
				voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
						ivw->get_instance(si->second);
				const pv::Vector3DInt32 p(d.p[0], d.p[1], d.p[2]);
				if(!w)
					continue;
				if(!hm_section(w, p)){
					const pv::Vector3DInt16 ss = w->get_section_size_voxels();
					w->load_section_no_generate(pv::Vector3DInt16(
							div_floor(p.getX(), ss.getX()),
							div_floor(p.getY(), ss.getY()),
							div_floor(p.getZ(), ss.getZ())));
				}
				if(!loaded(w, p))
					continue;
				set_id(w, p, d.id);
				n++;
			}
		});
		return n;
	}

	// At Stop, before the copies are put back: each edit ('k') as it was
	// made, into `kept`, and each build whose voxel is still what its mark
	// gave (else the game wrote it last) into m_discarded, the edit under
	// it into `kept`. The marks go
	// simplified: a marked cell in a section unloaded by now is dropped
	void Module::sort_marks(sv_<Discarded> &kept)
	{
		m_discarded.clear();
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(auto &sec : m_marks){
				const ss_ scene = sec.first.substr(0, sec.first.rfind(':'));
				auto si = m_host.scenes.find(scene);
				voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
						ivw->get_instance(si->second);
				for(auto &c : sec.second){
					Discarded d;
					d.scene = scene;
					d.p[0] = std::get<0>(c.first);
					d.p[1] = std::get<1>(c.first);
					d.p[2] = std::get<2>(c.first);
					d.by = c.second.by;
					if(!w)
						continue;
					if(c.second.kind == 'k'){
						d.id = c.second.id;
						kept.push_back(d);
						continue;
					}
					if(voxel_id(w, pv::Vector3DInt32(d.p[0], d.p[1],
							d.p[2]), d.id) && d.id == c.second.id)
						m_discarded.push_back(d);
					if(!c.second.under_by.empty()){
						d.by = c.second.under_by;
						d.id = c.second.under_id;
						kept.push_back(d);
					}
				}
			}
		});
		drop_marks();
	}

	void Module::drop_marks()
	{
		for(auto &sec : m_marks)
			m_marks_dirty.insert(sec.first);
		m_marks.clear();
		save_marks();
	}

	// The Stop notice: to each builder, and each player whose builds were
	// discarded, who built how many cells ("you" the one it is sent to)
	void Module::send_discarded()
	{
		const json::Value counts = discarded_counts();
		// The rights first: accounts is not reached from inside network
		sv_<std::pair<size_t, ss_>> out;
		for(auto &p : m_peers){
			const bool can = can_edit(p.first);
			if(!can && !counts.get(p.second.name).is_number())
				continue;
			json::Value j = json::object();
			j.set("counts", counts);
			j.set("you", p.second.name);
			j.set("can_keep", can);
			out.push_back(std::make_pair(p.first, j.stringify()));
		}
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &o : out)
				inetwork->send(o.first, "kit:discarded", o.second);
		});
	}

	// {"op": "keep", "names": [name...]}: Stopped, the builds the last Stop
	// discarded put into the start (all, or those players'), each cell its
	// voxel at Stop. Until the next Play
	void Module::keep(const Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		if(m_session.running)
			return refuse("the server is Running: End it first");
		if(m_discarded.empty())
			return refuse("no builds discarded since the last Run");
		const json::Value &names = j.get("names");
		std::set<ss_> chosen;
		for(unsigned i = 0; i < names.size(); i++)
			if(names.at(i).is_string())
				chosen.insert(names.at(i).as_string());
		sv_<Discarded> put, rest;
		for(const Discarded &d : m_discarded)
			(!names.is_array() || chosen.count(d.by) ? put : rest).push_back(d);
		if(put.empty())
			return refuse("no builds of those players discarded");
		const size_t n = put_cells(put);
		// [KIT] stage 4d: entities made put into the start, those removed
		// taken out of it
		sv_<std::pair<uint64_t, json::Value>> change;
		size_t made = 0, removed = 0;
		for(const Discarded &d : put){
			if(d.entity.is_undefined())
				continue;
			const uint64_t id = (uint64_t)json::jint(d.entity, "id", 0);
			auto it = m_entities.find(id);
			if(d.removed && it != m_entities.end() && authored(it->second)){
				delete_change(id, change);
				removed++;
			} else if(!d.removed && it == m_entities.end()){
				change.push_back(std::make_pair(id, d.entity));
				made++;
			}
		}
		if(!change.empty())
			commit(change, nullptr);
		m_discarded.swap(rest);
		save_discarded();
		log_i(MODULE, "%s keeps the builds of %s: %zu cells put into the start, "
				"%zu entities made, %zu removed (%zu discarded left)", cs(p.name),
				cs(counts_text(discarded_counts(put))), n, made, removed,
				m_discarded.size());
		history(p.name, "kept the builds of "+counts_text(discarded_counts(put)));
		for(auto &o : m_peers)
			send_state(o.first);
	}

	// {"op": "always_keep", "on": bool}: "Always keep builds", the
	// parameter keep_builds of the game-wide kit/player_state (the first
	// between_plays instance; one placed on the app root for it). An edit
	void Module::set_always_keep(Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		const bool on = j.get("on").is_true();
		sv_<std::pair<uint64_t, json::Value>> change;
		for(auto &e : m_entities){
			for(size_t i = 0; i < e.second.comps.size() && change.empty(); i++){
				const Instance &in = e.second.comps[i];
				if(!m_types[in.type].between_plays)
					continue;
				if(!m_types[in.type].decl.get("params").get("keep_builds").
						is_object())
					return refuse(in.type+" has no keep_builds");
				Entity copy = e.second;
				copy.comps[i].params.set("keep_builds", on);
				change.push_back(std::make_pair(e.first, entity_json(copy)));
			}
			if(!change.empty())
				break;
		}
		if(change.empty()){
			if(!on)
				return refuse("builds are not always kept");
			const ss_ type = "kit/player_state";
			if(!m_palette.count(type))
				return refuse("no "+type+" in the palette");
			if(m_entities.size() >= MAX_ENTITIES)
				return refuse("the composition has "+itos(MAX_ENTITIES)+
						" entities");
			const uint64_t id = m_next_id++;
			json::Value e = json::object(), comp = json::object(),
					comps = json::array(), params = json::object();
			e.set("id", (int64_t)id);
			e.set("parent", (int64_t)1);
			e.set("name", type+" "+itos(id));
			params.set("keep_builds", true);
			comp.set("type", type);
			comp.set("params", params);
			comps.append(comp);
			e.set("components", comps);
			change.push_back(std::make_pair(id, e));
		}
		commit(change, &m_undo[p.name]);
		log_i(MODULE, "An edit by %s: builds %s", cs(p.name), on ?
				"always kept" : "kept only by a builder's choice");
	}

	void Module::save_session()
	{
		json::Value j = json::object();
		j.set("running", m_session.running);
		j.set("by", m_session.by);
		json::Value round = json::array(), restore = json::array();
		for(const ss_ &n : m_session.round)
			round.append(n);
		for(const ss_ &k : m_session.restore)
			restore.append(k);
		j.set("round", round);
		j.set("restore", restore);
		m_store->set("session", j.stringify());
	}

	// One scene's watch; [KIT_SCENE_RUNNING_UNWATCHED] a scene made while
	// Running gets its own at once
	void Module::watch_scene(const ss_ &name, main_context::SceneReference ref,
			bool on)
	{
		on = on && !m_host.persistent;
		if(m_active)
			return;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(ref);
			if(!w)
				return;
			sp_<Watch> wt;
			if(on){
				wt = std::make_shared<Watch>();
				wt->scene = name;
				wt->mutex = &m_copies_mutex;
				wt->queue = &m_copies;
				wt->start = start_copies(name);
				wt->copied = m_session.copied;
				wt->copied.insert(m_session.restore.begin(),
						m_session.restore.end());
			}
			w->set_section_watch(wt);
		});
	}

	// The copies voxelworld made, kept in the store: a section's first
	// this round (one copied before a restart is not copied again)
	// simplified: a copy waits for Kit's next tick to reach the store, and
	// voxelworld's checkpoint could write the changed section first; a
	// crash between them loses that section's start
	// [KIT_ROUND_START] A generator's merge into a copied section is made
	// into the copy too, in the queue's order (after the copy)
	void Module::flush_copies()
	{
		std::deque<Copy> copies;
		{
			std::lock_guard<std::mutex> lock(m_copies_mutex);
			copies.swap(m_copies);
		}
		if(copies.empty() || !m_session.running)
			return;
		size_t n = 0, merges = 0;
		// The copies this flush stores, as data or, merged into, read
		sm_<ss_, ss_> out;
		sm_<ss_, up_<interface::VoxelVolume>> read;
		for(Copy &c : copies){
			if(!c.merge){
				if(m_session.copied.insert(c.key).second){
					out[c.key] = std::move(c.data);
					n++;
				}
				continue;
			}
			if(!m_session.copied.count(c.key) &&
					!m_session.restore.count(c.key))
				continue;
			up_<interface::VoxelVolume> &v = read[c.key];
			if(!v){
				ss_ data;
				auto it = out.find(c.key);
				if(it != out.end())
					data = it->second;
				else if(!m_store->get(c.key, data))
					continue;
				v = interface::deserialize_volume(data);
				if(!v)
					continue;
			}
			main_context::SceneReference scene = nullptr;
			pv::Vector3DInt16 sp;
			if(!parse_copy(c.key, scene, sp))
				continue;
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				voxelworld::Instance *w = ivw->get_instance(scene);
				if(w)
					w->merge_into_volume(*v, *c.merge,
							c.has_owned ? &c.owned : nullptr, c.keep_standing);
			});
			merges++;
		}
		for(auto &r : read)
			if(r.second)
				out[r.first] = interface::serialize_volume_compressed(
						*r.second);
		m_store->batch([&](){
			for(auto &o : out)
				m_store->set(o.first, o.second);
		});
		if(n)
			log_i(MODULE, "%zu sections copied out (%zu this round)", n,
					m_session.copied.size());
		if(merges)
			log_i(MODULE, "%zu generator merges made into the copies", merges);
	}

	// A copy's key, "start:<scene>:x,y,z", as its scene and section
	bool Module::parse_copy(const ss_ &key, main_context::SceneReference &scene,
			pv::Vector3DInt16 &sp)
	{
		const size_t c = key.rfind(':');
		if(key.compare(0, 6, "start:") != 0 || c == ss_::npos || c < 6)
			return false;
		auto it = m_host.scenes.find(key.substr(6, c - 6));
		int x = 0, y = 0, z = 0;
		if(it == m_host.scenes.end() ||
				sscanf(key.c_str() + c + 1, "%d,%d,%d", &x, &y, &z) != 3)
			return false;
		scene = it->second;
		sp = pv::Vector3DInt16(x, y, z);
		return true;
	}

	// A copy put back into its section, loaded for it if it is not: false
	// when it cannot be (outside a streaming world's range; it waits for
	// its load). One that does not read is dropped
	// simplified: the copy holds this run's voxel ids; an app that
	// registers its voxels in another order after a restart mid-round
	// gets other voxels back. The names' table with the copy is the upgrade
	bool Module::put_back(const ss_ &key)
	{
		main_context::SceneReference scene = nullptr;
		pv::Vector3DInt16 sp;
		ss_ data;
		if(!parse_copy(key, scene, sp) || !m_store->get(key, data)){
			log_w(MODULE, "The voxel copy %s is none of this app's: dropped",
					cs(key));
			return true;
		}
		up_<interface::VoxelVolume> v = interface::deserialize_volume(data);
		if(!v){
			log_w(MODULE, "The voxel copy %s does not read: dropped", cs(key));
			return true;
		}
		bool done = false;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(scene);
			if(!w){
				done = true;
				return;
			}
			if(!w->is_section_loaded(sp))
				w->load_section_no_generate(sp);
			done = w->put_section(sp, *v);
		});
		return done;
	}

	// A section that a Stop's copy waits for has loaded
	void Module::on_section_loaded(const voxelworld::SectionLoaded &ev)
	{
		if(!m_hosted || m_session.restore.empty())
			return;
		for(auto &s : m_host.scenes){
			if(s.second != ev.scene)
				continue;
			const ss_ key = "start:"+s.first+":"+itos(ev.section_p.getX())+
					","+itos(ev.section_p.getY())+","+
					itos(ev.section_p.getZ());
			if(!m_session.restore.count(key) || !put_back(key))
				return;
			m_session.restore.erase(key);
			// Running, it is this round's copy of the start
			if(m_session.running)
				m_session.copied.insert(key);
			else
				m_store->remove(key);
			save_session();
			log_i(MODULE, "The voxel copy %s put back as its section loaded",
					cs(key));
		}
	}

	// An instance's state at the start: the row "start"'s, over its
	// type's defaults (a key's `param`'s value if it has one); nothing
	// disabled. [CRAG_BEST_RESET] Its kept state stays as it is
	void Module::to_start(Entity &e, size_t i)
	{
		Instance &in = e.comps[i];
		json::Value kept = json::object();
		for(const ss_ &k : m_types[in.type].kept)
			if(!in.state.get(k).is_undefined())
				kept.set(k, in.state.get(k));
		in.state = json::object();
		state_defaults(in);
		in.timers.clear();
		in.inside.clear();
		const json::Value &s = m_start.get(itos(e.id)).at((unsigned)i);
		if(full_type(jstr(s, "type")) == in.type)
			runtime_from(in, s);
		for(json::Iterator it(kept); it; ++it)
			in.state.set(it.key(), *it);
		in.disabled.clear();
		for(const ss_ &k : m_types[in.type].shared)
			replicate_state(e, i, k);
	}

	// [CRAG_BEST_RESET] An instance's kept state set from values (a
	// clear_kept's defaults, its undo's state before), saved and logged
	void Module::set_kept(Entity &e, size_t i, const json::Value &values,
			const ss_ &how)
	{
		Instance &in = e.comps[i];
		for(const ss_ &k : m_types[in.type].kept){
			if(values.get(k).is_undefined())
				continue;
			in.state.set(k, values.get(k));
			if(m_types[in.type].shared.count(k))
				replicate_state(e, i, k);
		}
		m_runtime_dirty = true;
		log_i(MODULE, "Entity %s's %s: its kept state %s", cs(itos(e.id)),
				cs(in.type), cs(how));
		add_log(e.id, "kept state "+how);
	}

	// What players keep between plays: the first instance (by entity id)
	// of a between_plays type, its keep_inventory and keep_position
	void Module::between_plays(bool &keep_inventory, bool &keep_position)
	{
		keep_inventory = keep_position = false;
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].between_plays){
					keep_inventory = in.params.get("keep_inventory").is_true();
					keep_position = in.params.get("keep_position").is_true();
					return;
				}
	}

	// [KIT_PLAYER_PERSIST] kit/player_state's remember (the first one's)
	// simplified: [KIT_SCENE_TREE] kit/player_state is game-wide, the first
	// copy's wherever it is (not the nearest to a scene); per group the
	// chunk after its to weigh
	bool Module::remembers()
	{
		for(auto &p : m_entities)
			for(const Instance &in : p.second.comps)
				if(m_types[in.type].between_plays)
					return in.params.get("remember").is_true();
		return false;
	}

	// Where a player is kept for their return (leaving, the server's stop):
	// Running, the default session, a named player out of edit mode.
	// Their items and carried numbers need nothing: their entity keeps them
	// through the round (and through Stop with keep_inventory)
	void Module::keep_spot(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end() || m_active || !m_hosted || !m_session.running)
			return;
		const Peer &p = pi->second;
		if(!p.player || p.guest || p.editing || p.name.empty() || !remembers())
			return;
		json::Value s = json::object(), pos = json::array();
		for(int k = 0; k < 3; k++)
			pos.append(p.pos[k]);
		s.set("scene", p.scene);
		s.set("pos", pos);
		auto bi = m_bodies.find(peer);
		s.set("yaw", bi != m_bodies.end() ? bi->second.look_yaw : 0.0);
		m_spots.set(p.name, s);
		m_runtime_dirty = true;
		log_i(MODULE, "%s kept at (%g, %g, %g) in %s for their return",
				cs(p.name), p.pos[0], p.pos[1], p.pos[2], cs(p.scene));
	}

	// Whether a body fits at a place: its feet's cell and the one over it
	// not solid (a section not loaded is loaded for it)
	bool Module::standable(const ss_ &scene, double x, double y, double z)
	{
		auto si = m_host.scenes.find(scene);
		if(si == m_host.scenes.end())
			return false;
		const int cx = (int)std::floor(x + 0.5), cy = (int)std::floor(y + 0.5),
				cz = (int)std::floor(z + 0.5);
		bool clear = true;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			interface::VoxelRegistry *reg = w->get_voxel_reg();
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			for(int j = cy; j <= cy + 1; j++){
				const pv::Vector3DInt16 sp(floor_div(cx, ss.getX()),
						floor_div(j, ss.getY()), floor_div(cz, ss.getZ()));
				if(!w->is_section_loaded(sp))
					w->load_or_generate_section(sp);
				const interface::VoxelDefinition *d = reg->get((uint32_t)reg->
						get_format().id.get(w->get_voxel(pv::Vector3DInt32(cx, j,
						cz), true).data));
				if(d && d->physically_solid)
					clear = false;
			}
		});
		return clear;
	}

	// A returning player put where they were kept (true), the spot used up;
	// one built over goes to the spawn as before
	bool Module::put_back(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end() || m_active || !remembers())
			return false;
		const ss_ name = pi->second.name;
		const json::Value s = m_spots.get(name).deepcopy();
		if(!s.is_object())
			return false;
		m_spots.del_key(name);
		m_runtime_dirty = true;
		const ss_ scene = jstr(s, "scene");
		const json::Value &pos = s.get("pos");
		if(!pos_ok(pos) || !m_host.scenes.count(scene))
			return false;
		const double x = pos.at(0u).as_number(), y = pos.at(1u).as_number(),
				z = pos.at(2u).as_number();
		if(!standable(scene, x, y, z)){
			log_i(MODULE, "%s's kept place (%g, %g, %g) is built over: the "
					"spawn", cs(name), x, y, z);
			return false;
		}
		const double look = s.get("yaw").is_number() ?
				norm_yaw(s.get("yaw").as_number()) : NAN;
		log_i(MODULE, "%s back where they were at (%g, %g, %g) in %s facing %g",
				cs(name), x, y, z, cs(scene), look);
		to_scene(peer, scene == pi->second.scene ? "" : scene, x, y, z, look);
		return true;
	}

	// A player through the round's start, once a round: their entity at its
	// start (each player type's defaults: no items, no score), the items
	// they had at the last Stop with "keep inventory"; then, as each time
	// the app places them, on_join in their scene, a spawn type's placing
	// them. At Play, keep_position leaves them where they are, and no spawn
	// type in their scene is the app's default spawn
	void Module::round_join(size_t peer, bool at_play)
	{
		auto pi = m_peers.find(peer);
		// [KIT_AGENTS] an agent has no player
		if(pi == m_peers.end() || pi->second.name.empty() ||
				m_agent_peers.count(peer))
			return;
		const ss_ name = pi->second.name, scene = pi->second.scene;
		const uint64_t pid = ensure_player(name);
		pi->second.joining = true; // [KIT_RTS]
		bool keep_inventory = false, keep_position = false;
		between_plays(keep_inventory, keep_position);
		if(m_session.round.insert(name).second){
			Entity &pe = m_entities[pid];
			for(size_t i = 0; i < pe.comps.size(); i++)
				to_start(pe, i);
			Instance *own = own_inventory(pid);
			json::Value kept = m_aside.get(name).deepcopy();
			// [KIT_INVENTORY_PLAY] carried numbers; the slots with the items
			set_numbers(pid, kept.get("#numbers"));
			kept.del_key("#numbers");
			if(own && keep_inventory && kept.get("#slots").is_array()){
				json::Value items;
				own->state.set("slots", clean_slots(kept.get("#slots"), 0,
						&items));
				own->state.set("items", items);
			} else if(own && keep_inventory && kept.is_object() &&
					kept.size()){
				own->state.set("items", kept);
			}
			m_aside.del_key(name);
			// A game session's start: kit/arena's at_start, the numbers
			// carried in, the starting kits (after the round's joins:
			// a team's own)
			auto ci = m_carry_in.find(name);
			ss_ at_start = "kit";
			if(ci != m_carry_in.end()){
				at_start = ci->second.at_start;
				set_numbers(pid, ci->second.numbers);
				if(own && at_start == "keep"){
					json::Value items;
					own->state.set("slots", clean_slots(ci->second.slots, 0,
							&items));
					own->state.set("items", items);
				}
				m_carry_in.erase(ci);
			}
			if(at_start == "kit")
				m_kits_due.insert(std::make_pair(m_active, pid));
			m_runtime_dirty = true;
			save_session();
			log_i(MODULE, "%s goes through the round's start: inventory %s",
					cs(name), keep_inventory ? "kept" : "reset");
			// The app's inventory reset at Play only: one who joins a
			// round has the app's own, as the app keeps it
			if(app_items() && !keep_inventory && at_play)
				m_server->emit_event("kit:items", new ItemsChanged(name,
						json::object(), json::object(), true));
		}
		bool placed = false;
		// [KIT_PLAYER_PERSIST] one returning where they were: no spawn
		const bool back = !at_play && put_back(peer);
		for(auto &p : m_entities){
			ss_ es;
			// ([KIT_SCENE_PACKAGES] and the root's: a kit/lobby there)
			const bool root = p.second.parent == 1 && !p.second.has_pos &&
					p.second.kind.empty();
			if(!root && (!scene_of(p.second, &es) || es != scene))
				continue;
			for(size_t i = 0; i < p.second.comps.size(); i++){
				const Type &t = m_types[p.second.comps[i].type];
				const bool places = t.spawn && (t.spawn_param.empty() ||
						p.second.comps[i].params.get(t.spawn_param).is_true());
				if(!t.handlers.count("on_join") ||
						(places && ((at_play && keep_position) || back)))
					continue;
				placed = placed || places;
				Run r;
				r.entity = p.first;
				r.comp = i;
				r.handler = "on_join";
				r.by = "player:"+itos(pid);
				r.args.append(r.by);
				queue_run(r);
			}
		}
		// [KIT_CTF] The arena that made the game, in another scene, when
		// this is its `map`: its join (the teams)
		if(GameSession *gs = active_session()){
			auto me = m_entities.find(gs->maker);
			ss_ ms;
			if(me != m_entities.end() && scene_of(me->second, &ms) &&
					ms != scene && gs->maker_comp < me->second.comps.size() &&
					gs->map == scene){
				Run r;
				r.entity = gs->maker;
				r.comp = gs->maker_comp;
				r.handler = "on_join";
				r.by = "player:"+itos(pid);
				r.args.append(r.by);
				queue_run(r);
			}
		}
		// [KIT_TEMPLATE_ROUGH_EDGES] At Play, one a spawn type puts is in no
		// zone until its run did (an arena's pad they stood on at Play
		// counted them in, then out at once)
		if(at_play && placed){
			auto pp = m_peers.find(peer);
			if(pp != m_peers.end())
				pp->second.spawning = true;
		}
		if(at_play && !keep_position && !placed){
			log_i(MODULE, "%s to the app's default spawn", cs(name));
			m_server->emit_event("kit:spawn_player", new SpawnPlayer(peer));
		}
		send_items(name);
	}

	// Each player is told the server's state, and the app
	void Module::session_changed(bool saved, const ss_ &by)
	{
		if(!m_session.running)
			seats_home();
		for(auto &p : m_peers)
			send_state(p.first);
		m_server->emit_event("kit:session", new SessionChanged(
				m_session.running, saved, by));
	}

	// Play: a round from the start. Each instance's state from the start
	// and its on_start, voxels copied out as play writes to them, every
	// player there through the round's start
	void Module::play(const ss_ &by)
	{
		if(m_session.running)
			return;
		m_session.running = true;
		m_motion_base = now_us();
		m_pauses.clear(); // [KIT_PAUSE_ALONE]
		music_restart();
		// [KIT_VEHICLE_MOVEMENTS] steered from their rows again, play's parameters gone
		m_drives.clear();
		m_play_params.clear();
		m_player_params.clear(); // [KIT_PLAYER_PARAMS]
		m_bot_seats.clear(); // [KIT_GUIDE_STATIONS]
		m_bot_foes.clear(); // [KIT_AIRSHIPS_BOTS_LEFTOVERS]
		m_session.by = by;
		m_session.round.clear();
		// The last Stop's discarded builds are no longer to keep
		if(!m_discarded.empty())
			log_i(MODULE, "The builds of %s discarded for good",
					cs(counts_text(discarded_counts())));
		m_discarded.clear();
		save_discarded();
		drop_marks();
		{
			std::lock_guard<std::mutex> lock(m_copies_mutex);
			m_copies.clear();
		}
		clear_start_copies();
		watch(true);
		m_queue.clear();
		for(auto &pe : m_entities)
			for(size_t i = 0; i < pe.second.comps.size(); i++){
				to_start(pe.second, i);
				Run r;
				r.entity = pe.first;
				r.comp = i;
				r.handler = "on_start";
				queue_run(r);
			}
		m_runtime_dirty = true;
		settle_bodies();
		log_i(MODULE, "Play by %s: a round from the start (authored %s, "
				"start %s)", cs(by), cs(digest(authored_json())),
				cs(digest(m_start)));
		// [KIT_SYMMETRY] parity verified: each slice its source's image
		for(auto &pe : m_entities){
			symmetry::Config cf;
			ss_ why;
			if(!symmetry_in(pe.second) || !symmetry_in(pe.second)->params.get(
					"enabled").is_true() || !sym_config(pe.second, cf, why))
				continue;
			const SymCounts n = sym_copy(scene_of(pe.second), cf, false, nullptr, by);
			const ss_ ents = sym_parity_entities(pe.second, cf);
			log_i(MODULE, "kit/symmetry %s at Play: %s differ from their "
					"source's image%s%s", cs(itos(pe.first)), cs(n.text()),
					ents.empty() ? "" : "; ", cs(ents));
			if(n.cells || n.samples || n.decor || !ents.empty())
				warn("kit/symmetry "+itos(pe.first)+" at Play: "+n.text()+
						" differ from their source's image"+(ents.empty() ? "" :
						"; "+ents));
		}
		// [KIT_TEMPLATE_ROUGH_EDGES] A voxel parameter naming a voxel no
		// scene has (it draws grey, writes nothing): said, once a name
		// simplified: checked at Play only, not as it is set or loaded
		std::set<ss_> names;
		for(auto &pe : m_entities)
			for(const Instance &in : pe.second.comps){
				auto t = m_types.find(in.type);
				const json::Value &decl = t == m_types.end() ? json::Value() :
						t->second.decl.get("params");
				if(!decl.is_object())
					continue;
				for(json::Iterator it(decl); it; ++it){
					const ss_ v = in.params.get(it.key()).is_string() ?
							in.params.get(it.key()).as_string() : "";
					if(jstr(*it, "type") != "voxel" || v.empty() || v == "air" ||
							!names.insert(v).second)
						continue;
					bool known = false;
					each_registry([&](interface::VoxelRegistry *reg){
						interface::VoxelName n;
						n.block_name = v;
						known = known || reg->has(n);
					});
					if(!known)
						warn("entity "+itos(pe.first)+"'s "+in.type+" "+it.key()+
								": no voxel "+v+" (drawn grey)");
				}
			}
		// [KIT_TEXT_PLACEHOLDER] a text's {<word>:...} Kit does not know
		for(const ss_ &w : placeholder_warnings())
			warn(w);
		// Each player told first, then through the round's start
		session_changed(false, by);
		sv_<size_t> peers;
		for(auto &p : m_peers)
			peers.push_back(p.first);
		for(size_t peer : peers)
			round_join(peer, true);
		save_session();
		save_runtime();
	}

	// [KIT] stage 4d, the round's entities at Stop: those play made go,
	// the authored ones it removed come back. A player's builds among them
	// (a type with `builds`) are discarded, to keep until the next Play
	// (after sort_marks(), which starts the list)
	void Module::end_round_entities()
	{
		// [KIT_AIRSHIPS] the free copies' own voxels gone: their prefabs' again
		// (sync_free_objects() below)
		for(auto &o : m_own)
			m_free_boxes.erase(o.second.boxes);
		m_own.clear();
		sv_<uint64_t> made;
		for(auto &p : m_entities)
			if(p.second.made)
				made.push_back(p.first);
		for(uint64_t id : made){
			Entity &e = m_entities[id];
			if(e.made == 'b' && !e.made_by.empty()){
				Discarded d;
				d.by = e.made_by;
				d.entity = entity_json(e);
				m_discarded.push_back(d);
			}
			remove_node(e);
		}
		// ([KIT_AIRSHIPS] after every node: a made free copy's members are under
		// its root, their scene found through it)
		for(uint64_t id : made)
			m_entities.erase(id);
		for(auto &r : m_removed){
			if(r.second.origin == 'b' && !r.second.by.empty()){
				Discarded d;
				d.by = r.second.by;
				d.entity = entity_json(r.second.e);
				d.removed = true;
				m_discarded.push_back(d);
			}
			Entity &e = m_entities[r.first];
			e = r.second.e;
			e.node = 0;
			e.nodes.clear();
		}
		// [KIT_NESTING] once all are back: one under another is placed in
		// its frame
		for(auto &r : m_removed){
			Entity &e = m_entities[r.first];
			if(wants_node(e))
				make_node(e);
		}
		if(!made.empty() || !m_removed.empty())
			log_i(MODULE, "The round's entities: %zu made gone, %zu removed "
					"back", made.size(), m_removed.size());
		m_removed.clear();
		m_raw_made = json::array();
		sync_free_objects();
	}

	// Stop: play state thrown away. The sections play wrote to put back as
	// they were at Play, the entities it made gone and those it removed
	// back, each instance's state its start; the players' inventories
	// dropped, or put aside to give back at Play
	void Module::stop(const ss_ &by)
	{
		if(!m_session.running)
			return;
		watch(false);
		flush_copies();
		// The round's marked cells as they are now: the kept ones go back
		// in over the copies, the builds are discarded with them
		sv_<Discarded> kept;
		sort_marks(kept);
		end_round_entities();
		m_session.running = false;
		m_session.by = by;
		sv_<ss_> done;
		for(const ss_ &k : m_session.copied){
			if(put_back(k))
				done.push_back(k);
			else
				m_session.restore.insert(k);
		}
		const size_t kept_n = put_cells(kept);
		save_discarded();
		m_store->batch([&](){
			for(const ss_ &k : done)
				m_store->remove(k);
		});
		m_session.copied.clear();
		clear_start_copies();
		m_queue.clear();
		m_pending_voxels.clear();
		{
			std::lock_guard<std::mutex> lock(m_writes_mutex);
			m_writes.clear();
		}
		// What the players had, put aside with "keep inventory"
		bool keep_inventory = false, keep_position = false;
		between_plays(keep_inventory, keep_position);
		// [KIT_PLAYER_PERSIST] the places of those who left, as the others'
		if(!keep_position)
			m_spots = json::object();
		m_aside = json::object();
		// [KIT_INVENTORY_PLAY] the slots with them ("#slots"), and
		// kit/player_state's carried numbers ("#numbers")
		const std::set<ss_> carry = carried_keys();
		for(auto &p : m_players){
			const Instance *own = keep_inventory ? own_inventory(p.second) :
					nullptr;
			json::Value a = json::object();
			if(own && own->state.get("items").is_object() &&
					own->state.get("items").size()){
				a = own->state.get("items").deepcopy();
				if(own->state.get("slots").is_array())
					a.set("#slots", own->state.get("slots"));
			}
			const json::Value nums = numbers_of(p.second, carry);
			if(nums.size())
				a.set("#numbers", nums);
			if(a.size())
				m_aside.set(p.first, a);
		}
		for(auto &pe : m_entities)
			for(size_t i = 0; i < pe.second.comps.size(); i++)
				to_start(pe.second, i);
		for(auto &p : m_peers)
			send_items(p.second.name);
		m_session.round.clear();
		m_runtime_dirty = true;
		save_runtime();
		save_session();
		m_store->set("authored", authored_json().stringify());
		settle_bodies();
		log_i(MODULE, "Stop by %s: %zu sections put back (%zu wait for their "
				"load), each instance at its start, inventories %s (authored "
				"%s, start %s, runtime %s)", cs(by), done.size(),
				m_session.restore.size(), keep_inventory ? "put aside" :
				"dropped", cs(digest(authored_json())), cs(digest(m_start)),
				cs(digest(runtime_json(true))));
		log_i(MODULE, "Stop by %s: %zu kept cells (edits, builds always "
				"kept) put back in, %zu builds discarded%s%s", cs(by), kept_n,
				m_discarded.size(), m_discarded.empty() ? "" : ": ",
				cs(counts_text(discarded_counts())));
		own_voxels();
		pick_provider();
		session_changed(false, by);
		if(!m_discarded.empty())
			send_discarded();
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// Save as start: the play state is the start from now on. The copies
	// go (the sections as they stand are the start), the entities play
	// made are authored and those it removed gone ([KIT] stage 4d), each
	// instance's state now its start; the round goes on
	void Module::save_as_start(const ss_ &by)
	{
		if(!m_session.running)
			return;
		flush_copies();
		const size_t n = m_session.copied.size();
		m_store->batch([&](){
			for(const ss_ &k : m_session.copied)
				m_store->remove(k);
		});
		m_session.copied.clear();
		clear_start_copies();
		// The marks with them: the round's cells are the start's now
		drop_marks();
		watch(true);
		size_t made = 0;
		for(auto &p : m_entities)
			if(p.second.made){
				p.second.made = 0;
				p.second.made_by.clear();
				p.second.maker = 0;
				p.second.maker_comp = 0;
				made++;
			}
		const size_t removed = m_removed.size();
		m_removed.clear();
		// What play moved stays where it is: its start's place now
		m_seat_home.clear();
		m_store->set("authored", authored_json().stringify());
		m_start = runtime_json(true);
		m_store->set("start", m_start.stringify());
		m_runtime_dirty = true;
		save_session();
		log_i(MODULE, "Saved as the start by %s: %zu sections' copies dropped, "
				"%zu entities made authored, %zu removed gone, the start's "
				"state %s", cs(by), n, made, removed, cs(digest(m_start)));
		history(by, "saved the round as the start");
		pick_provider();
		session_changed(true, by);
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	void Module::set_running(bool running, const ss_ &by)
	{
		if(!m_hosted || m_host.persistent)
			return;
		if(running)
			play(by.empty() ? "app" : by);
		else
			stop(by.empty() ? "app" : by);
	}

	// The builders with the tools on: their colours, selections and
	// cursors, to each of them ("you" the one it is sent to)
	void Module::send_builders()
	{
		network::access(m_server, [&](network::Interface *inetwork){
			for(auto &to : m_peers){
				if(!to.second.editing)
					continue;
				json::Value a = json::array();
				for(auto &p : m_peers){
					if(!p.second.editing)
						continue;
					json::Value b = json::object();
					b.set("name", p.second.name);
					b.set("color", COLORS[std::max(0, p.second.color) %
							NUM_COLORS]);
					b.set("sel", (int64_t)p.second.sel);
					b.set("cursor", p.second.cursor);
					b.set("you", p.first == to.first);
					a.append(b);
				}
				inetwork->send(to.first, "kit:builders", a.stringify());
			}
		});
	}

	// A colour no other builder with the tools on has
	int Module::free_color(size_t peer)
	{
		for(int c = 0; c < NUM_COLORS; c++){
			bool used = false;
			for(auto &p : m_peers)
				used = used || (p.first != peer && p.second.editing &&
						p.second.color == c);
			if(!used)
				return c;
		}
		return (int)(peer % NUM_COLORS);
	}

	// A builder's tools on or off: nothing of their play resets
	void Module::tools(Peer &p, size_t peer, bool on)
	{
		p.editing = on;
		p.color = on ? (p.color >= 0 ? p.color : free_color(peer)) : -1;
		if(!on){
			p.sel = 0;
			p.cursor = json::null();
		}
	}

	// {"op": "focus", "sel": n, "cursor": [x, y, z]}: what the builder
	// has selected and their cursor
	void Module::focus(size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		Peer &p = m_peers[peer];
		const json::Value &sel = j.get("sel"), &c = j.get("cursor");
		uint64_t id = 0;
		if(sel.is_number() && sel.as_number() == std::floor(sel.as_number()) &&
				sel.as_number() >= 0 && sel.as_number() <= 9e15)
			id = (uint64_t)sel.as_number();
		else if(!sel.is_undefined() && !sel.is_null())
			return refuse("sel: an entity's id, or 0");
		if(id && !m_entities.count(id))
			return refuse("sel: no entity "+itos(id));
		json::Value cursor = json::null();
		if(!c.is_undefined() && !c.is_null()){
			if(!pos_ok(c))
				return refuse("cursor: three numbers within "+
						itos((int)MAX_COORD));
			cursor = json::array();
			for(unsigned k = 0; k < 3; k++)
				cursor.append(std::floor(c.at(k).as_number()));
		}
		const bool other = id != p.sel;
		if(other)
			log_i(MODULE, "%s selects %s", cs(p.name),
					id ? cs("entity "+itos(id)) : "nothing");
		p.sel = id;
		p.cursor = cursor;
		send_builders();
		// Its log, in the inspector ([KIT] stage 4d)
		if(other)
			send_log(peer);
	}

	// {"op": "builder", "name": n, "on": bool}: the admin grants or takes
	// an account's edit rights, kept in builtin/accounts
	void Module::grant(size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		bool admin = false;
		const ss_ by = account_of(peer, &admin);
		if(!admin)
			return refuse("only the server's admin makes builders");
		const ss_ name = jstr(j, "name").substr(0, 64);
		const bool on = j.get("on").is_true();
		// The launcher's own user may have no account: Kit checked it
		ss_ why;
		accounts::access(m_server, [&](accounts::Interface *i){
			why = i->set_priv(name, "builder", on, by);
		});
		if(!why.empty())
			return refuse(why);
		log_i(MODULE, "%s %s builder %s", agent_of(peer) ?
				cs(m_peers[peer].name) : by.empty() ? "The local user" : cs(by),
				on ? "made" : "took", cs(name));
		m_edit_what = name+(on ? " is a builder" : " is no longer a builder");
	}

	const Module::TypesSent &Module::types_strings()
	{
		TypesSent &c = m_types_sent;
		if(c.gen == m_types_gen && c.types_n == m_types.size() &&
				c.palette_n == m_palette.size())
			return c;
		json::Value pal = json::object();
		for(const ss_ &t : m_palette){
			const json::Value &d = m_types[t].decl;
			json::Value o = json::object();
			for(const char *k : {"params", "inputs", "outputs", "gizmo",
					"usable", "zone", "volume", "grants", "region", "voxel_box",
					"world_region", "version",
					"inventory", "root", "no_position", "inputs_types", "outputs_types",
					"inputs_labels", "outputs_labels", "player", "ui", "about", "seat",
					"movement", "world", "environment", "parallax", "single"})
				if(!d.get(k).is_undefined())
					o.set(k, d.get(k));
			if(addable(t))
				o.set("addable", true);
			// [CRAG_BEST_RESET] the inspector's Clear kept state
			if(!m_types[t].kept.empty())
				o.set("kept", true);
			pal.set(t, o);
		}
		// The composition's types that are not in the palette, too:
		// the inspector needs every instance's parameters and signals
		json::Value types = std::move(pal);
		for(auto &t : m_types)
			if(!m_palette.count(t.first)){
				json::Value o = json::object();
				for(const char *k : {"params", "inputs", "outputs", "gizmo",
						"zone", "volume", "grants", "region", "voxel_box", "world_region",
						"version", "inventory",
						"root", "no_position", "inputs_types", "outputs_types", "inputs_labels",
						"outputs_labels", "player", "ui", "about", "seat", "movement",
						"world", "environment", "parallax", "single"})
					if(!t.second.decl.get(k).is_undefined())
						o.set(k, t.second.decl.get(k));
				if(addable(t.first))
					o.set("addable", true);
				if(!t.second.kept.empty())
					o.set("kept", true);
				types.set(t.first, o);
			}
		// [KIT] stage 4h: the controls, the movements and the seats
		// after the objects
		json::Value names = json::array();
		for(int last = 0; last < 2; last++)
			for(const ss_ &t : m_palette){
				const json::Value &d = m_types[t].decl;
				// [KIT_COMPONENTS] (one that only goes on an entity: its inspector's)
				if(!d.get("component").is_true() && (d.get("controls").is_true() ||
						d.get("movement").is_object()) == (last == 1))
					names.append(t);
			}
		c.palette = names.stringify();
		c.types = types.stringify();
		c.gen = m_types_gen;
		c.types_n = m_types.size();
		c.palette_n = m_palette.size();
		return c;
	}

	// [KIT_COMPONENTS] {"op": "add_component", "id", "type"} and {"op":
	// "remove_component", "id", "comp"}: a component without a place on an entity, or
	// off it. A type once an entity, so (entity, type) names a component whatever is
	// added or removed beside it; a comp index is as the state last said.
	bool Module::component_change(const ss_ &op, const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why)
	{
		Entity *e = entity_arg(j, "id", why);
		if(!e)
			return false;
		if(!e->kind.empty()){
			why = "entity "+itos(e->id)+" is a "+e->kind;
			return false;
		}
		if(!e->built.is_undefined()){
			why = "entity "+itos(e->id)+" is built by "+itos((uint64_t)json::jint(
					e->built, "by", 0))+": its components are its prefab's or generator's";
			return false;
		}
		Entity copy = *e;
		// [KIT_COMPONENT_ORDER] {"op": "move_component", "id", "comp", "by": -1
		// or 1}: swapped with that neighbour, both without a place
		if(op == "move_component"){
			Entity *e2 = nullptr;
			Instance *in = instance_arg(j, e2, why);
			if(!in)
				return false;
			const json::Value &bj = j.get("by");
			const int by = bj.is_number() ? (int)bj.as_number() : 0;
			const size_t i = in - &e->comps[0];
			if((by != 1 && by != -1) || (by < 0 && i == 0) ||
					(by > 0 && i + 1 >= e->comps.size())){
				why = "by: -1 or 1, to a component beside it";
				return false;
			}
			const ss_ &nb = e->comps[i + by].type;
			if(!addable(in->type) || !addable(nb)){
				why = (addable(in->type) ? nb : in->type)+
						" has a place: it stays where it is";
				return false;
			}
			std::swap(copy.comps[i], copy.comps[i + by]);
			what = "moved "+in->type+(by < 0 ? " up" : " down")+" on "+
					itos(e->id);
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			return true;
		}
		if(op == "remove_component"){
			Entity *e2 = nullptr;
			Instance *in = instance_arg(j, e2, why);
			if(!in)
				return false;
			if(!addable(in->type)){
				why = in->type+" has a place: it is what the entity is";
				return false;
			}
			if(e->comps.size() < 2){
				why = "it is the entity's last component: delete the entity";
				return false;
			}
			what = "removed "+in->type+" from "+itos(e->id);
			copy.comps.erase(copy.comps.begin() + (in - &e->comps[0]));
			change.push_back(std::make_pair(e->id, entity_json(copy)));
			return true;
		}
		const ss_ type = jstr(j, "type");
		if(!m_palette.count(type) || !addable(type)){
			why = "no component \""+type.substr(0, 64)+"\" to add";
			return false;
		}
		if(e->comps.size() >= MAX_COMPONENTS){
			why = "an entity has "+itos(MAX_COMPONENTS)+" components at most";
			return false;
		}
		for(const Instance &in : e->comps)
			if(in.type == type){
				why = "entity "+itos(e->id)+" has a "+type;
				return false;
			}
		if(m_types[type].decl.get("component").is_true() && !e->has_pos){
			why = type+" needs a place: entity "+itos(e->id)+" has none";
			return false;
		}
		if(is_movement(type)){
			if(const Instance *mv = movement_on(*e)){
				why = "entity "+itos(e->id)+" has a movement: "+mv->type;
				return false;
			}
		}
		if((type == WAVE_TYPE || type == COURSE_TYPE) && !is_root(*e)){
			why = type+" goes on a placed prefab's root";
			return false;
		}
		Instance in;
		in.type = type;
		const json::Value &decl = m_types[type].decl.get("params");
		what = "added "+type+" to "+itos(e->id);
		if(decl.is_object())
			for(json::Iterator it(decl); it; ++it){
				// [KIT_WAVE_PIVOT_CENTER] a centre button's parameter starts there
				const bool c = jstr((*it), "button") == "center";
				in.params.set(it.key(), c ? centre_of(*e) : (*it).get("default"));
				if(c)
					what += ", its "+it.key()+" "+in.params.get(it.key()).stringify();
			}
		copy.comps.push_back(in);
		change.push_back(std::make_pair(e->id, entity_json(copy)));
		return true;
	}

	// The entities as the change has them, live: their nodes, runtime state
	// and owned voxels follow, the authored row is saved, and each editor
	// is sent the tree. undo: the editor's, which gets what puts it back.
	// Running, a deleted entity's on_remove runs first ([KIT] stage 4d)
	void Module::commit(const sv_<std::pair<uint64_t, json::Value>> &change_in,
			std::deque<Change> *undo)
	{
		// (change_in's rows in order, not copied)
		struct Row {
			uint64_t first;
			const json::Value &second;
		};
		sv_<Row> change;
		for(size_t i : order_of(change_in))
			change.push_back(Row{change_in[i].first, change_in[i].second});
		// [KIT_SESSIONS_1] a draft's, for its Publish
		if(in_draft())
			for(const auto &c : change)
				active_session()->touched.insert(c.first);
		Change back;
		for(const auto &c : change)
			if(!c.second.is_null())
				m_pending_ids.insert(c.first);
		for(const auto &c : change)
			if(c.second.is_null() && m_session.running &&
					m_entities.count(c.first))
				run_now(c.first, "on_remove", "app");
		// [KIT_COMPONENTS] and a removed component's
		for(const auto &c : change){
			auto ei = m_entities.find(c.first);
			if(c.second.is_null() || !m_session.running || ei == m_entities.end())
				continue;
			const json::Value &cs_ = c.second.get("components");
			for(size_t i = ei->second.comps.size(); i-- > 0;){
				const ss_ type = ei->second.comps[i].type;
				bool kept = false;
				for(unsigned k = 0; k < cs_.size() && !kept; k++)
					kept = full_type(jstr(cs_.at(k), "type")) == type;
				if(kept || !m_types[type].handlers.count("on_remove"))
					continue;
				Run r;
				r.entity = c.first;
				r.comp = i;
				r.handler = "on_remove";
				r.by = "app";
				run(r);
				ei = m_entities.find(c.first);
				if(ei == m_entities.end() || i > ei->second.comps.size())
					break;
			}
		}
		std::set<uint64_t> placed;
		m_place_batch = &placed;
		for(const auto &c : change){
			if(undo){
				auto it = m_entities.find(c.first);
				back.before.push_back(std::make_pair(c.first,
						it == m_entities.end() ? json::null() :
						entity_json(it->second)));
			}
			apply(c.first, c.second);
		}
		m_place_batch = nullptr;
		show_nodes(m_show_batch);
		m_show_batch.clear();
		place_nodes(placed);
		// [KIT_SYMMETRY] the copies as their sources are now, one undo (an
		// undo's rows have them already)
		if(undo)
			symmetries(&back.before);
		m_pending_ids.clear();
		// [KIT_AIRSHIPS_2] the regions' voxels, in the same undo
		regions_sync(undo ? &back : nullptr, "");
		if(undo){
			back.serial = ++m_change_serial;
			undo->push_back(std::move(back));
			sliced_steps(*undo); // [KIT_BUILD_SLICED]
			while(undo->size() > UNDO_MAX)
				undo->pop_front();
		}
		m_runtime_dirty = true;
		own_voxels();
		pick_provider();
		sync_free_objects();
		m_authored_dirty = true; // (save_authored())
		// [KIT_EDIT_TICK] a sliced build's landing: the editors' state the
		// next tick (send_due_states()), not in the landing's tick too
		ss_ authored;
		m_authored_share = &authored;
		for(auto &p : m_peers)
			if(p.second.editing && m_landing)
				m_state_due.insert(std::make_pair(m_active, p.first));
			else if(p.second.editing)
				send_state(p.first);
		m_authored_share = nullptr;
	}

	// [KIT_NESTING] A change in the order it applies in: the entities that
	// go first, those under others before them; then the rows, a parent's
	// before those under it (an undo's rows are its change's, in its order)
	sv_<std::pair<uint64_t, json::Value>> Module::ordered(
			const sv_<std::pair<uint64_t, json::Value>> &change)
	{
		sv_<std::pair<uint64_t, json::Value>> out;
		for(size_t i : order_of(change))
			out.push_back(change[i]);
		return out;
	}
	// (its order as indices into change: no copy of the rows)
	sv_<size_t> Module::order_of(const sv_<std::pair<uint64_t, json::Value>> &change)
	{
		sv_<size_t> out;
		sv_<size_t> gone;
		std::map<uint64_t, size_t> row;
		for(size_t i = 0; i < change.size(); i++)
			if(change[i].second.is_null())
				gone.push_back(i);
			else
				row[change[i].first] = i;
		std::stable_sort(gone.begin(), gone.end(), [&](size_t a, size_t b){
			return depth(change[a].first) > depth(change[b].first);
		});
		sv_<bool> done(change.size(), false);
		// [KIT_PREFAB_ROOT] a row coming out from under what goes (a Detach):
		// before it goes, its way up is how its node's scene is found
		std::set<uint64_t> going;
		for(size_t i : gone)
			going.insert(change[i].first);
		for(size_t i = 0; i < change.size(); i++){
			if(change[i].second.is_null())
				continue;
			auto ei = m_entities.find(change[i].first);
			if(ei != m_entities.end() && going.count(ei->second.parent)){
				done[i] = true;
				out.push_back(i);
			}
		}
		for(size_t i : gone)
			out.push_back(i);
		std::function<void(size_t, int)> put = [&](size_t i, int d){
			if(done[i])
				return;
			done[i] = true;
			auto pi = row.find((uint64_t)json::jint(change[i].second,
					"parent", 0));
			if(pi != row.end() && d < MAX_NEST + 2)
				put(pi->second, d + 1);
			out.push_back(i);
		};
		for(size_t i = 0; i < change.size(); i++)
			if(!change[i].second.is_null())
				put(i, 0);
		return out;
	}

	// (the caller sets node 0 and clears nodes for an entity it keeps)
	void Module::remove_node(const Entity &e)
	{
		if(!has_node(e))
			return;
		each_node(e, [&](magic::Node *n){
			n->Remove();
		});
	}

	// [KIT_COMPONENTS] What names an instance of `id` by its number, as an edit
	// moves them (same: each new number's old): the queued runs (one of an instance
	// gone, dropped), what it made and its sessions
	void Module::renumber(uint64_t id, const std::map<size_t, size_t> &same, size_t was)
	{
		std::map<size_t, size_t> to;
		bool moved = same.size() != was;
		for(auto &s : same){
			to[s.second] = s.first;
			moved = moved || s.first != s.second;
		}
		if(!moved)
			return;
		for(auto r = m_queue.begin(); r != m_queue.end();){
			if(r->entity == id && !to.count(r->comp)){
				r = m_queue.erase(r);
				continue;
			}
			if(r->entity == id)
				r->comp = to[r->comp];
			++r;
		}
		for(auto &p : m_entities)
			if(p.second.made && p.second.maker == id && to.count(p.second.maker_comp))
				p.second.maker_comp = to[p.second.maker_comp];
		for(auto &gs : m_sessions)
			if(gs.second->maker == id && to.count(gs.second->maker_comp))
				gs.second->maker_comp = to[gs.second->maker_comp];
	}

	void Module::apply(uint64_t id, const json::Value &after)
	{
		auto it = m_entities.find(id);
		if(after.is_null()){
			if(it != m_entities.end()){
				const bool bot = is_bot(it->second);
				remove_node(it->second);
				m_entities.erase(it);
				if(bot)
					drop_body_state("bot:"+itos(id));
			}
			return;
		}
		Entity n;
		ss_ why;
		if(!entity_from_json(after, n, why) || n.id != id ||
				!nest_ok(n, why) || (n.has_pos && !scene_of(n))){
			log_w(MODULE, "An edit of entity %s not made: %s", cs(itos(id)),
					why.empty() ? "no parent or scene" : cs(why));
			return;
		}
		// Links to what is no longer there (an undo past a delete of
		// someone else's) are left out
		for(Instance &in : n.comps)
			in.links.erase(std::remove_if(in.links.begin(), in.links.end(),
					[&](const Link &l){
				return l.name.empty() && !m_entities.count(l.to) &&
						!m_pending_ids.count(l.to);
			}), in.links.end());
		const bool had = it != m_entities.end();
		// An edit that puts one play moved elsewhere: that place is its
		// composition's, not the one before play moved it
		if(had)
			for(int k = 0; k < 3; k++)
				if(std::fabs(n.pos[k] - it->second.pos[k]) > 1e-6 ||
						std::fabs(n.yaw - it->second.yaw) > 1e-6 ||
						std::fabs(n.pitch - it->second.pitch) > 1e-6 ||
						std::fabs(n.roll - it->second.roll) > 1e-6)
					m_seat_home.erase(id);
		sv_<size_t> fresh;
		// Running, an instance whose parameters changed is told which, and
		// what each was ([KIT] stage 4d)
		sv_<std::pair<size_t, json::Value>> changed;
		// [KIT_COMPONENTS] The same instance is the same type's, wherever Remove or an
		// undo put it. What named it by its number goes with it
		std::map<size_t, size_t> same;
		std::set<size_t> taken;
		for(size_t i = 0; had && i < n.comps.size(); i++)
			for(size_t k = 0; k < it->second.comps.size(); k++)
				if(!taken.count(k) && it->second.comps[k].type == n.comps[i].type){
					taken.insert(k);
					same[i] = k;
					break;
				}
		renumber(id, same, had ? it->second.comps.size() : 0);
		for(size_t i = 0; i < n.comps.size(); i++){
			Instance &in = n.comps[i];
			if(same.count(i)){
				// The same instance: its runtime state goes on
				const Instance &was = it->second.comps[same[i]];
				in.state = was.state;
				in.disabled = was.disabled;
				in.timers = was.timers;
				in.inside = was.inside;
				json::Value old = json::object();
				for(json::Iterator pi(in.params); pi; ++pi)
					if(!(*pi == was.params.get(pi.key())))
						old.set(pi.key(), was.params.get(pi.key()));
				if(old.size())
					changed.push_back(std::make_pair(i, old));
				continue;
			}
			// simplified: a new instance (an undone delete's too) starts
			// with its type's defaults; the runtime state of a deleted one
			// is not kept for an undo
			state_defaults(in);
			fresh.push_back(i);
		}
		if(had){
			n.node = it->second.node;
			n.nodes = it->second.nodes;
			// ([KIT_SCENE_PACKAGES] a root UI element's in each scene)
			const bool ru = root_ui(n);
			if((n.node && (!wants_node(n) || ru ||
					scene_of(n) != scene_of(it->second))) ||
					(!n.nodes.empty() && !ru)){
				remove_node(it->second);
				n.node = 0;
				n.nodes.clear();
			}
		}
		// [KIT_ROOT_EDIT] Onto the app root or off it: what is under it has
		// its nodes where it is now (a panel's UI elements: in each scene)
		sv_<uint64_t> under;
		if(had && n.parent != it->second.parent){
			ss_ was, now;
			scene_of(it->second, &was);
			scene_of(n, &now);
			if(was != now)
				for(uint64_t c : group_of(id, m_entities.size()))
					if(c != id){
						Entity &ce = m_entities[c];
						remove_node(ce);
						ce.node = 0;
						ce.nodes.clear();
						under.push_back(c);
					}
		}
		m_entities[id] = std::move(n);
		Entity &e = m_entities[id];
		// Running, live: a new instance starts at once, and joins those in
		// its scene. Stopped, it is at its start
		ss_ scene;
		scene_of(e, &scene);
		// [KIT_COMPONENTS] on a node there already, shared state to tell
		for(size_t i : fresh)
			if(had)
				for(const ss_ &k : m_types[e.comps[i].type].shared)
					replicate_state(e, i, k);
		for(size_t i : m_session.running ? fresh : sv_<size_t>()){
			Run r;
			r.entity = id;
			r.comp = i;
			r.handler = "on_start";
			queue_run(r);
			// ([KIT_SCENE_PACKAGES] one on the root: every scene's players)
			const bool root = e.parent == 1 && !e.has_pos && e.kind.empty();
			if(!m_types[e.comps[i].type].handlers.count("on_join") ||
					(scene.empty() && !root))
				continue;
			for(auto &p : m_peers){
				if((!root && p.second.scene != scene) || !p.second.player)
					continue;
				r.handler = "on_join";
				r.by = "player:"+itos(p.second.player);
				r.args = json::array();
				r.args.append(r.by);
				queue_run(r);
			}
		}
		for(auto &c : changed){
			if(!m_session.running)
				break;
			Run r;
			r.entity = id;
			r.comp = c.first;
			r.handler = "on_params";
			r.args.append(c.second);
			queue_run(r);
		}
		if(wants_node(e) && !has_node(e)){
			make_node(e);
		} else if(has_node(e)){
			// A parameter its look is drawn from may have changed
			const ss_ show = show_of(e).stringify();
			const int pn = (int)parent_node_id(e);
			if(m_place_batch)
				m_show_batch.push_back(Show{id, show, pn});
			else
				show_nodes({Show{id, show, pn}});
		}
		for(uint64_t c : under)
			if(wants_node(m_entities[c]))
				make_node(m_entities[c]);
		// [KIT_NESTING] it and what is under it where it is now (commit()'s
		// all at once after)
		if(m_place_batch)
			m_place_batch->insert(id);
		else
			place_nodes(id);
	}

	void Module::show_nodes(const sv_<Show> &shows)
	{
		std::map<main_context::SceneReference, sv_<std::pair<uint32_t,
				const Show*>>> by;
		for(const Show &sh : shows){
			auto it = m_entities.find(sh.id);
			if(it == m_entities.end())
				continue;
			const Entity &e = it->second;
			if(e.node)
				by[scene_of(e)].push_back(std::make_pair(e.node, &sh));
			for(auto &sn : e.nodes){
				auto s = m_host.scenes.find(sn.first);
				if(s != m_host.scenes.end())
					by[s->second].push_back(std::make_pair(sn.second, &sh));
			}
		}
		for(auto &b : by)
			main_context::access(m_server, b.first, [&](magic::Scene *sc){
				for(auto &ns : b.second)
					if(magic::Node *n = sc->GetNode(ns.first)){
						n->SetVar(magic::StringHash("kit_show"),
								magic::Variant(ns.second->show.c_str()));
						n->SetVar(magic::StringHash("kit_parent"),
								magic::Variant(ns.second->parent));
					}
			});
	}

	void Module::swap_ctx(Ctx &c)
	{
		using std::swap;
		m_scan_gen++; // [KIT_ENT_PERF] another session's entities
		swap(m_entities, c.entities);
		swap(m_queue, c.queue);
		swap(m_peers, c.peers);
		swap(m_runtime_dirty, c.runtime_dirty);
		swap(m_authored_dirty, c.authored_dirty);
		swap(m_authored_at, c.authored_at);
		swap(m_pending_voxels, c.pending_voxels);
		swap(m_provider, c.provider);
		swap(m_provider_comp, c.provider_comp);
		swap(m_inv_refused, c.inv_refused);
		swap(m_undo, c.undo);
		swap(m_owned_sections, c.owned_sections);
		swap(m_session, c.session);
		swap(m_start, c.start);
		swap(m_marks, c.marks);
		swap(m_marks_dirty, c.marks_dirty);
		swap(m_discarded, c.discarded);
		swap(m_removed, c.removed);
		swap(m_raw_made, c.raw_made);
		swap(m_players, c.players);
		swap(m_aside, c.aside);
		swap(m_flows, c.flows);
		swap(m_play_flows, c.play_flows);
		swap(m_logs, c.logs);
		swap(m_log_dirty, c.log_dirty);
		swap(m_worlds, c.worlds);
		swap(m_w, c.w);
		swap(m_host.scenes, c.scenes);
		swap(m_store, c.store);
		swap(m_arrive, c.arrive);
		swap(m_env_clock, c.env_clock);
		swap(m_env_sent, c.env_sent);
		swap(m_season_sent, c.season_sent);
		swap(m_cost_since, c.cost_since);
		swap(m_cost_budget, c.cost_budget);
		swap(m_costs, c.costs);
		swap(m_bodies, c.bodies);
		swap(m_controls_sent, c.controls_sent);
		swap(m_free_objects, c.free_objects);
		swap(m_own, c.own);
		swap(m_radar_at, c.radar_at);
		swap(m_free_models, c.free_models);
		swap(m_boxes_sent, c.boxes_sent);
		swap(m_seat_home, c.seat_home);
		swap(m_drives, c.drives);
		swap(m_minds, c.minds);
		swap(m_bot_seats, c.bot_seats);
		swap(m_motions, c.motions);
		swap(m_track_sent, c.track_sent);
		swap(m_play_params, c.play_params);
		swap(m_player_params, c.player_params);
		swap(m_attached, c.attached);
		swap(m_action_names, c.action_names);
		swap(m_actions_sent, c.actions_sent);
		swap(m_actions_at, c.actions_at);
		swap(m_scene_pos, c.scene_pos);
		swap(m_clock_base, c.clock_base);
		swap(m_motion_base, c.motion_base);
		swap(m_pauses, c.pauses);
		swap(m_projectiles, c.projectiles);
	}

	// The members the session's (0: the default round's) from here on
	void Module::enter_session(uint64_t id)
	{
		if(id && !m_sessions.count(id))
			id = 0;
		if(id == m_active)
			return;
		swap_ctx(stash_of(m_active));
		swap_ctx(stash_of(id));
		m_active = id;
	}

	// [KIT_BROADCAST_SESSION] f in the default session's scope and then in
	// each other's: m_peers is a session's, so what is the whole server's
	// (item types, voxel types, textures, packages, prefabs) is sent so
	void Module::each_session(const std::function<void()> &f)
	{
		sv_<uint64_t> ids = {0};
		for(auto &s : m_sessions)
			ids.push_back(s.first);
		for(uint64_t id : ids){
			SessionScope sc(*this, id);
			f();
		}
	}

	// The editor state to every session's peers: the server's palette,
	// voxel types, textures or packages changed
	void Module::send_state_all()
	{
		each_session([&]{
			for(auto &o : m_peers)
				send_state(o.first);
		});
	}

	// The app's scene name as a session's (0 for none) and Kit's name
	uint64_t Module::split_scene(const ss_ &app, ss_ &scene)
	{
		const size_t t = app.rfind('~');
		scene = app;
		if(t == ss_::npos)
			return 0;
		const ss_ n = app.substr(t + 1);
		if(n.empty() || n.size() > 15 ||
				n.find_first_not_of("0123456789") != ss_::npos)
			return 0;
		scene = app.substr(0, t);
		return std::stoull(n);
	}

	sp_<StartCopies> Module::start_copies(const ss_ &scene)
	{
		sp_<StartCopies> &c = m_start_copies[scene];
		if(!c){
			c = std::make_shared<StartCopies>();
			c->store = m_kit_store;
		}
		return c;
	}

	// A section's live edits kept (marks 'k'), which the start's copy has
	// not before a Stop: the sessions' source reads them from the default's
	// voxels
	void Module::kept_to_copies(const ss_ &key)
	{
		if(m_active)
			return;
		sv_<pv::Vector3DInt32> cells;
		auto it = m_marks.find(key);
		if(it != m_marks.end())
			for(auto &c : it->second)
				if(c.second.kind == 'k')
					cells.push_back(pv::Vector3DInt32(std::get<0>(c.first),
							std::get<1>(c.first), std::get<2>(c.first)));
		start_copies(key.substr(0, key.find(':')))->set_kept("start:"+key,
				cells);
	}

	// The row "sessions": the next id and the app's scenes the live ones
	// have (and ended ones' not dropped yet), which a restart drops
	// (sessions are not saved), and the live ones' makers [id, entity,
	// comp], told on_session_end at the restart
	void Module::save_sessions()
	{
		json::Value live = json::array(), makers = json::array();
		for(auto &s : m_sessions){
			for(const ss_ &n : s.second->app_scenes)
				live.append(n);
			if(s.second->maker){
				json::Value m = json::array();
				m.append((int64_t)s.first);
				m.append((int64_t)s.second->maker);
				m.append((int64_t)s.second->maker_comp);
				makers.append(m);
			}
		}
		// and those of ended ones not dropped yet
		for(auto &d : m_drop_scenes)
			live.append(d.second);
		json::Value j = json::object();
		j.set("next", (int64_t)m_next_session);
		j.set("live", live);
		j.set("makers", makers);
		m_kit_store->set("sessions", j.stringify());
	}

	void Module::sessions_from_save()
	{
		ss_ row;
		if(!m_kit_store->get("sessions", row))
			return;
		const json::Value j = json::load_string(row.c_str());
		const int64_t next = json::jint(j, "next", 1);
		if(next > 0 && next < (int64_t)1e15)
			m_next_session = (uint64_t)next;
		const json::Value &live = j.get("live");
		size_t n = 0;
		for(unsigned i = 0; i < live.size(); i++)
			if(live.at(i).is_string() && m_host.drop_scene){
				m_host.drop_scene(live.at(i).as_string());
				n++;
			}
		if(n)
			log_i(MODULE, "Sessions: %zu scenes of sessions before the "
					"restart dropped", n);
		// Their makers told they ended (an arena back to its lobby)
		const json::Value &makers = j.get("makers");
		for(unsigned i = 0; i < makers.size(); i++){
			const json::Value &m = makers.at(i);
			const json::Value &e = m.at(1u), &c = m.at(2u), &id = m.at(0u);
			if(!id.is_number() || !e.is_number() || !c.is_number() ||
					!m_entities.count((uint64_t)e.as_number()))
				continue;
			Run r;
			r.entity = (uint64_t)e.as_number();
			r.comp = (size_t)std::max(0.0, c.as_number());
			r.handler = "on_session_end";
			r.args.append((int64_t)id.as_number());
			json::Value o = json::object();
			o.set("stopped", true);
			o.set("ended", "the server restarted");
			r.args.append(o);
			queue_run(r);
			log_i(MODULE, "Session %s ended by the restart",
					cs(itos((int64_t)id.as_number())));
		}
		save_sessions();
	}

	// [KIT_SESSIONS_1] One of the session's scenes as the app made it: its
	// voxels the start's, copy-on-write (SessionSource), its registry the
	// default scene's order (the copies' ids are the default's), its save
	// only what the session changed
	void Module::session_scene(const ss_ &name, main_context::SceneReference ref)
	{
		GameSession *s = active_session();
		s->app_scenes.insert(app_scene(name, m_active));
		m_ref_session[ref] = m_active;
		save_sessions();
		// [KIT_PREFAB_BENCH] a bench's: no source, the voxels' ids its builder's
		// scene's
		auto bi = m_default_ctx.scenes.find(s->bench ? s->back_scene : name);
		const main_context::SceneReference base =
				bi == m_default_ctx.scenes.end() ? nullptr : bi->second;
		sp_<SessionSource> src = std::make_shared<SessionSource>();
		src->scene = name;
		src->copies = start_copies(name);
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			voxelworld::Instance *w = ivw->get_instance(ref);
			voxelworld::Instance *b = base ? ivw->get_instance(base) : nullptr;
			if(!w)
				return;
			if(b){
				interface::VoxelRegistry *reg = w->get_voxel_reg();
				size_t off = 0;
				for(const interface::VoxelDefinition &d :
						b->get_voxel_reg()->get_all()){
					if(d.id == interface::VOXELTYPEID_UNDEFINED)
						continue;
					// By id: a name looked up that is not there is a warning
					const interface::VoxelDefinition *have = reg->get(d.id);
					if(have)
						off += !(have->name == d.name);
					else
						off += reg->add_voxel(d) != d.id;
				}
				if(off)
					log_w(MODULE, "Session %s: %zu voxel ids of scene %s "
							"not the default's: its voxels read wrong",
							cs(itos(m_active)), off, cs(name));
			}
			src->base = b;
			// [KIT_SESSION_UNDRAWN_HOLD] A sourced section is about 8 ms
			// with its commit (the copy by rows): 6 a pass costs what the
			// default's 2 did at 30 ms, and the far side of a 320-wide map
			// was in 3-4 s after the start at 2
			if(!s->bench){
				w->set_section_source(src);
				w->set_stream_budget(6);
			}
			w->set_writes_alter(true);
			w->set_save_unaltered(false);
		});
	}

	// A session from the start ([KIT_SESSIONS_1]): the composition's
	// entities at their start (the row "start" over the types' defaults),
	// each scene's World as the default's, its on_start runs. 0 with why
	// when refused. Made at the top (the default round entered)
	uint64_t Module::make_session(bool draft, const ss_ &by, uint64_t maker,
			size_t comp, ss_ &why, const json::Value *bench,
			const ss_ &back_scene)
	{
		if(!m_host.make_scene || !m_host.drop_scene){
			why = "the app makes no scenes for sessions";
			return 0;
		}
		if(m_host.persistent){
			why = "the world is persistent: no sessions";
			return 0;
		}
		if(m_sessions.size() >= MAX_SESSIONS){
			why = itos(MAX_SESSIONS)+" sessions at most";
			return 0;
		}
		// A copy: the session's entities are its own
		const json::Value c = bench ? *bench : json::load_string(
				authored_json().stringify().c_str());
		const uint64_t id = m_next_session++;
		up_<GameSession> s(new GameSession());
		s->id = id;
		s->draft = draft;
		s->by = by;
		s->maker = maker;
		s->maker_comp = comp;
		s->store.reset(new OverlayStore());
		s->store->base = m_kit_store;
		s->ctx.store = s->store.get();
		s->ctx.w = &m_none;
		s->ctx.clock_base = interface::os::game_us();
		// [KIT_PREFAB_BENCH] a bench's components do not run
		s->bench = bench != nullptr;
		s->back_scene = back_scene;
		s->ctx.session.running = !bench;
		s->ctx.session.by = by;
		s->ctx.start = m_start.deepcopy();
		m_sessions[id] = std::move(s);
		save_sessions();
		bool ok = false;
		{
			SessionScope sc(*this, id);
			ok = session_load(c, why);
		}
		if(!ok){
			end_session(id, "", false);
			return 0;
		}
		log_i(MODULE, "Session %s (%s) by %s: %zu entities from the start",
				cs(itos(id)), bench ? "a bench" : draft ? "a draft" : "a game",
				cs(by),
				stash_of(id).entities.size());
		return id;
	}

	bool Module::session_load(const json::Value &c, ss_ &why)
	{
		const uint64_t next = m_next_id;
		const bool bench = active_session()->bench;
		for(auto &sc : m_default_ctx.scenes)
			if((!bench || sc.first == m_host.world_scene) &&
					!m_host.scenes.count(sc.first) && !make_scene(sc.first, why))
				return false;
		// [KIT_PREFAB_BENCH] its World its own, not the save's row
		if(bench)
			m_store->remove("world");
		if(!load_composition(c, why))
			return false;
		m_next_id = std::max(m_next_id, next);
		if(!host_world(why))
			return false;
		for(auto &pe : m_entities)
			for(size_t i = 0; !bench && i < pe.second.comps.size(); i++){
				to_start(pe.second, i);
				Run r;
				r.entity = pe.first;
				r.comp = i;
				r.handler = "on_start";
				queue_run(r);
			}
		for(auto &p : m_entities)
			if(wants_node(p.second))
				make_node(p.second);
		own_voxels();
		pick_provider();
		sync_free_objects();
		m_runtime_dirty = true;
		return true;
	}

	// A peer out of its round (as a leave, their entity there kept) and the
	// app told to take them to the scene of that name in session `to` (0:
	// the default; there at the scene's spawn), where set_peer() joins them
	// to its round. At the top
	void Module::move_peer(size_t peer, uint64_t to)
	{
		// [KIT_AGENT_NEXT_1] 2: an agent's at once (no client places it)
		if(m_agent_peers.count(peer))
			return agent_move(peer, to);
		const uint64_t from = session_of_peer(peer);
		if(from == to || (to && !m_sessions.count(to)))
			return;
		ss_ scene;
		double pos[3] = {0.5, 1, 0.5};
		round_ends(peer, from, to);
		{
			SessionScope sc(*this, from);
			auto pi = m_peers.find(peer);
			if(pi == m_peers.end())
				return;
			scene = pi->second.scene;
			for(int k = 0; k < 3; k++)
				pos[k] = pi->second.pos[k];
			if(!to && pi->second.editing)
				m_tools_back.insert(peer);
			// [KIT_CTF] Waiting to respawn (on_signal) there, they wait no
			// more: back in that round later, they are alive at their max
			const uint64_t pid = pi->second.player;
			if(pid && player_waiting(pid)){
				set_health(pid, "waiting", false);
				const double max = health_max(pid);
				if(max > 0)
					set_health(pid, "hp", max);
				log_i(MODULE, "%s waits to respawn no more: moved out of "
						"session %s", cs(pi->second.name), cs(itos(from)));
			}
			leave_round(peer, false);
		}
		if(to)
			m_peer_session[peer] = to;
		else
			m_peer_session.erase(peer);
		// [KIT_CTF] a session's map (kit/arena's): into the game in that scene, and
		// back out in the arena's own
		auto msi = m_sessions.find(to ? to : from);
		const ss_ map = msi == m_sessions.end() ? "" : msi->second->map;
		if(!map.empty()){
			if(to)
				scene = map;
			else if(m_sessions.count(from)){
				SessionScope sc(*this, 0);
				auto me = m_entities.find(m_sessions[from]->maker);
				if(me != m_entities.end())
					scene_of(me->second, &scene);
			}
		}
		{
			SessionScope sc(*this, to);
			if(!m_host.scenes.count(scene))
				scene = m_host.world_scene.empty() ?
						m_host.scenes.begin()->first : m_host.world_scene;
			if(!to || !map.empty())
				scene_spawn(scene, pos[0], pos[1], pos[2]);
			// [KIT_PREFAB_BENCH] Into one: where its copy is seen from; out:
			// where they came from
			auto bi = m_sessions.find(to ? to : from);
			if(bi != m_sessions.end() && bi->second->bench){
				const GameSession &b = *bi->second;
				if(to || m_host.scenes.count(b.back_scene)){
					scene = to ? scene : b.back_scene;
					for(int k = 0; k < 3; k++)
						pos[k] = to ? b.at[k] : b.back_pos[k];
				}
			}
		}
		log_i(MODULE, "Peer %zu from session %s to session %s (scene %s)",
				peer, cs(itos(from)), cs(itos(to)), cs(app_scene(scene, to)));
		m_server->emit_event("kit:change_scene", new ChangeScene(peer,
				app_scene(scene, to), pos[0], pos[1], pos[2]));
	}

	// [KIT_INVENTORY_PLAY] A player into a game session from the default
	// round: their slots and carried numbers for its start (round_join
	// takes them by kit/arena's at_start: keep, clear or the kit); back
	// out: the round's inventory by its at_end -- "before" (the default:
	// what they had before it), keep, clear, or "living" (the round's if
	// they did not die in it) -- through the hook ("round_end": kept, gone),
	// and the numbers back. Drafts carry nothing
	void Module::round_ends(size_t peer, uint64_t from, uint64_t to)
	{
		ss_ name;
		{
			// m_peers is a session's: the peer is in `from`'s
			SessionScope sc(*this, from);
			auto pi = m_peers.find(peer);
			if(pi != m_peers.end())
				name = pi->second.name;
		}
		if(name.empty())
			return;
		const std::set<ss_> carry = carried_keys();
		if(!from && to){
			const ss_ at_start = maker_param(to, "at_start", "kit");
			if(at_start.empty())
				return;
			auto pl = m_players.find(name);
			Carry c;
			c.at_start = at_start;
			if(pl != m_players.end()){
				c.slots = slots_of(pl->second);
				c.numbers = numbers_of(pl->second, carry);
			}
			m_carry_in[name] = c;
			return;
		}
		if(!from || to)
			return;
		const ss_ at_end = maker_param(from, "at_end", "before");
		if(at_end.empty())
			return;
		json::Value before = json::array();
		{
			auto pl = m_players.find(name);
			if(pl != m_players.end())
				before = slots_of(pl->second);
		}
		json::Value kept, gone, nums = json::object();
		{
			SessionScope sc(*this, from);
			const uint64_t pid = m_peers[peer].player;
			const Instance *own = pid ? own_inventory(pid) : nullptr;
			if(!own || !own_slots())
				return;
			const json::Value round = slots_of(pid);
			const bool died = own->state.get("died").is_true();
			const bool keep = at_end == "keep" || (at_end == "living" &&
					!died);
			kept = at_end == "before" ? before : keep ? round : json::array();
			gone = keep ? json::array() : round;
			inventory_hooks(pid, "round_end", kept, gone);
			nums = numbers_of(pid, carry);
			log_i(MODULE, "%s's round ends (at_end %s%s): %s stacks kept, %s "
					"gone", cs(name), cs(at_end), died ? ", died in it" : "",
					cs(itos(kept.size())), cs(itos(gone.size())));
		}
		auto pl = m_players.find(name);
		if(pl == m_players.end() || !own_inventory(pl->second))
			return;
		set_numbers(pl->second, nums);
		set_slots(pl->second, kept);
	}

	// A session ended: its players back in the default round, its scenes
	// dropped once they are out, its maker told (on_session_end). At the top
	void Module::end_session(uint64_t id, const ss_ &by, bool tell,
			const json::Value &result)
	{
		auto it = m_sessions.find(id);
		if(it == m_sessions.end())
			return;
		sv_<size_t> peers;
		for(auto &ps : m_peer_session)
			if(ps.second == id)
				peers.push_back(ps.first);
		for(size_t peer : peers)
			move_peer(peer, 0);
		bots_back(id);
		{
			SessionScope sc(*this, id);
			m_queue.clear();
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				for(auto &s : m_host.scenes){
					voxelworld::Instance *w = ivw->get_instance(s.second);
					if(w){
						w->set_owner_handler("kit", nullptr);
						w->set_section_source(nullptr);
						w->set_load_points({});
					}
				}
			});
			for(auto &s : m_host.scenes){
				worldgen::access(m_server, [&](worldgen::Interface *i){
					if(i->get_instance(s.second))
						i->delete_instance(s.second);
				});
				heightmap::access(m_server, [&](heightmap::Interface *ih){
					if(ih->get_instance(s.second))
						ih->delete_instance(s.second);
				});
				if(m_server->has_module("voxel_objects"))
					voxel_objects::access(m_server, [&](
							voxel_objects::Interface *io){
						if(io->get_instance(s.second))
							io->delete_instance(s.second);
					});
				m_ref_session.erase(s.second);
			}
		}
		GameSession &s = *it->second;
		for(const ss_ &n : s.app_scenes)
			m_drop_scenes.push_back(std::make_pair(
					interface::os::time_us() + 2000000, n));
		const uint64_t maker = s.maker;
		const size_t comp = s.maker_comp;
		log_i(MODULE, "Session %s ended%s", cs(itos(id)),
				by.empty() ? "" : cs(" by "+by));
		m_sessions.erase(it);
		save_sessions();
		if(tell && maker && m_entities.count(maker)){
			Run r;
			r.entity = maker;
			r.comp = comp;
			r.handler = "on_session_end";
			r.args.append((int64_t)id);
			r.args.append(result);
			queue_run(r);
		}
		for(auto &p : m_peers)
			if(p.second.editing)
				send_state(p.first);
	}

	// The app's scenes of ended sessions, once their players are out
	void Module::drop_scenes()
	{
		const int64_t now = interface::os::time_us();
		for(size_t i = 0; i < m_drop_scenes.size();){
			if(m_drop_scenes[i].first > now){
				i++;
				continue;
			}
			const ss_ n = m_drop_scenes[i].second;
			m_drop_scenes.erase(m_drop_scenes.begin() + i);
			m_host.drop_scene(n);
			log_i(MODULE, "Session scene %s dropped", cs(n));
		}
		save_sessions();
	}

	// [KIT_MAP_ROTATION] Whether an entity is in a map its session was not
	// picked for: the map's whole content is the copy's, as the start is, and
	// none of it runs (its timers would reach the arena's "win").
	// simplified: the map's scene is still made per session, its entities
	// still loaded; loading only the picked map would make many maps cheaper
	bool Module::left_out(uint64_t entity, const std::set<ss_> &maps)
	{
		if(maps.empty())
			return false;
		auto it = m_entities.find(entity);
		ss_ scene;
		return it != m_entities.end() && scene_of(it->second, &scene) &&
				maps.count(scene);
	}

	// [KIT_MAP_ROTATION_LEFTOVERS] (3) What runs nothing in this round: a
	// session's left-out maps; in the default round every kit/arena's maps
	// (arena.lua's maps_of(): scene names, "*" its listed scenes) less its own
	// scene, so a map runs only in a round on it.
	// simplified: made each tick with runs queued (a scan of the entities);
	// kept until an edit or Play is the upgrade if a big world makes it a cost
	std::set<ss_> Module::left_out_maps()
	{
		if(const GameSession *gs = active_session())
			return gs->left_out;
		std::set<ss_> out;
		if(m_active)
			return out;
		for(auto &p : m_entities){
			for(const Instance &in : p.second.comps){
				if(in.type != "kit/arena")
					continue;
				std::set<ss_> maps;
				const ss_ v = jstr(in.params, "maps") + " ";
				ss_ w;
				for(char ch : v){
					if(isalnum((unsigned char)ch) || ch == '_' || ch == '*'){
						w += ch;
						continue;
					}
					if(w == "*"){
						const json::Value l = listed_scenes(&p.second);
						for(unsigned i = 0; i < l.size(); i++)
							maps.insert(jstr(l.at(i), "scene"));
					} else if(m_host.scenes.count(w)){
						maps.insert(w);
					}
					w.clear();
				}
				ss_ own;
				scene_of(p.second, &own);
				maps.erase(own);
				out.insert(maps.begin(), maps.end());
			}
		}
		return out;
	}

	// What the tick's runs asked of sessions, at the top
	void Module::session_ops()
	{
		while(!m_session_ops.empty()){
			const SessionOp o = m_session_ops.front();
			m_session_ops.pop_front();
			if(o.op == "start"){
				ss_ why;
				const uint64_t id = make_session(false, o.by, o.maker, o.comp,
						why);
				if(!id){
					log_i(MODULE, "Entity %s's session refused: %s",
							cs(itos(o.maker)), cs(why));
					add_log(o.maker, "session refused: "+why);
					continue;
				}
				add_log(o.maker, "session "+itos(id)+" started");
				// (counted first: a move runs its join); the bots it takes
				// too, or each one's join is late (a tie at random)
				size_t taken = 0;
				for(size_t peer : o.peers)
					taken += !session_of_peer(peer);
				for(uint64_t b : o.bots)
					taken += bot_free(b);
				m_sessions[id]->start_players = taken;
				// [KIT_MAP_ROTATION] the map asked for; of the others never
				// the arena's own scene
				GameSession &gs = *m_sessions[id];
				gs.map = o.map;
				if(!m_host.scenes.count(gs.map))
					gs.map.clear();
				gs.left_out = o.left_out;
				gs.left_out.erase(gs.map);
				auto me = m_entities.find(o.maker);
				ss_ own;
				if(me != m_entities.end() && scene_of(me->second, &own))
					gs.left_out.erase(own);
				if(!gs.map.empty())
					log_i(MODULE, "Session %s on the map %s", cs(itos(id)),
							cs(gs.map));
				for(size_t peer : o.peers)
					if(!session_of_peer(peer))
						move_peer(peer, id);
				bots_into(o.bots, id);
				Run r;
				r.entity = o.maker;
				r.comp = o.comp;
				r.handler = "on_session_start";
				r.args.append((int64_t)id);
				queue_run(r);
			} else if(o.op == "move"){
				for(size_t peer : o.peers)
					if(session_of_peer(peer) == o.from)
						move_peer(peer, o.target);
				if(!o.from)
					bots_into(o.bots, o.target);
			} else if(o.op == "end"){
				end_session(o.target, o.by, true, o.result);
			}
		}
	}

	// A run's c:session_start(players), c:session_move(player, id),
	// c:session_end(id): the players it reaches (in its zone, the run's,
	// any for a type with `reads_players`), the sessions it made; none from a
	// session but its own end and moves back
	void Module::session_fx(const Entity &e, size_t comp, const Run &r,
			const json::Value &ops)
	{
		const Instance &in = e.comps[comp];
		const bool any = m_types[in.type].players;
		const uint64_t run_player = actor_id(r.by);
		auto may = [&](uint64_t pid){
			return pid && (any || pid == run_player ||
					in.inside.count(itos(pid)) || in.inside.count("bot:"+itos(pid)));
		};
		auto peer_of_player = [&](uint64_t pid, size_t &peer){
			for(auto &p : m_peers)
				if(p.second.player == pid){
					peer = p.first;
					return true;
				}
			return false;
		};
		auto made_by = [&](uint64_t id){
			auto it = m_sessions.find(id);
			return it != m_sessions.end() && it->second->maker == e.id &&
					it->second->maker_comp == comp;
		};
		for(unsigned i = 0; i < ops.size() && i < 8; i++){
			const json::Value &o = ops.at(i);
			const ss_ op = jstr_at(o, 0);
			SessionOp so;
			so.op = op;
			so.from = m_active;
			so.maker = e.id;
			so.comp = comp;
			so.by = r.by;
			ss_ why;
			if(op == "start"){
				if(m_active)
					why = "no session from inside one";
				const json::Value &l = o.at(1u);
				std::set<uint64_t> want;
				if(l.is_array()){
					for(unsigned k = 0; k < l.size() && k < 64; k++)
						if(l.at(k).is_number())
							want.insert((uint64_t)std::max(0.0,
									l.at(k).as_number()));
				} else {
					for(const ss_ &x : in.inside)
						want.insert(std::stoull(x));
					if(run_player)
						want.insert(run_player);
				}
				for(uint64_t pid : want){
					size_t peer = 0;
					if(!may(pid))
						why = "player "+itos(pid)+" is not one it reaches";
					else if(peer_of_player(pid, peer))
						so.peers.push_back(peer);
					else if(is_bot_id(pid))
						so.bots.push_back(pid);
				}
				// [KIT_MAP_ROTATION]
				so.map = jstr_at(o, 2);
				if(!so.map.empty() && !m_host.scenes.count(so.map))
					why = "no scene "+so.map.substr(0, 32);
				const json::Value &others = o.at(3u);
				for(unsigned k = 0; others.is_array() && k < others.size() &&
						k < 64; k++)
					so.left_out.insert(jstr_at(others, k));
			} else if(op == "move"){
				const uint64_t pid = o.at(1u).is_number() ?
						(uint64_t)std::max(0.0, o.at(1u).as_number()) : 0;
				so.target = o.at(2u).is_number() ?
						(uint64_t)std::max(0.0, o.at(2u).as_number()) : 0;
				size_t peer = 0;
				// [KIT_GUIDE_BOTS_2] a bot from the default
				if(may(pid) && !m_active && is_bot_id(pid))
					so.bots.push_back(pid);
				else if(!may(pid) || !peer_of_player(pid, peer))
					why = "player "+itos(pid)+" is not one it reaches here";
				else if(m_active ? so.target != 0 : !made_by(so.target))
					why = "session "+itos(so.target)+" is not one it made";
				if(peer)
					so.peers.push_back(peer);
			} else if(op == "end"){
				so.target = o.at(1u).is_number() ?
						(uint64_t)std::max(0.0, o.at(1u).as_number()) : 0;
				if(m_active ? so.target != m_active : !made_by(so.target))
					why = "session "+itos(so.target)+" is none it made";
				// [KIT_MINIGAMES_1] its result for the maker, 4 KiB at most
				const json::Value &res = o.at(2u);
				if(!res.is_undefined() && !res.is_null() &&
						res.stringify().size() > 4096)
					why = "a result past 4096 bytes";
				else if(!res.is_undefined())
					so.result = res.deepcopy();
			} else {
				why = "no session op "+op.substr(0, 16);
			}
			if(!why.empty()){
				add_log(e.id, "session_"+op.substr(0, 16)+" refused: "+why);
				continue;
			}
			m_session_ops.push_back(so);
		}
	}

	// The rounds' sessions' stats ({"op": "sessions"}): each one's kind,
	// players, clock, entities, runtime and voxel sections
	json::Value Module::session_stats()
	{
		json::Value a = json::array();
		sv_<uint64_t> ids = {0};
		for(auto &s : m_sessions)
			ids.push_back(s.first);
		size_t default_loaded = 0;
		for(uint64_t id : ids){
			SessionScope sc(*this, id);
			json::Value j = json::object();
			GameSession *gs = active_session();
			j.set("id", (int64_t)id);
			j.set("kind", ss_(!gs ? "default" : gs->bench ? "bench" :
					gs->draft ? "draft" : "game"));
			j.set("by", gs ? gs->by : m_session.by);
			json::Value pl = json::array();
			for(auto &p : m_peers)
				pl.append(p.second.name);
			j.set("players", pl);
			j.set("clock", (int64_t)(now_us() / 1000000));
			j.set("entities", (int64_t)m_entities.size());
			j.set("runtime", digest(runtime_json()));
			size_t loaded = 0, sourced = 0, saved = 0, altered = 0, all = 0;
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				for(auto &s : m_host.scenes){
					voxelworld::Instance *w = ivw->get_instance(s.second);
					if(!w)
						continue;
					// A session's: what it changed written (its own)
					if(id)
						w->save();
					size_t l = 0, a = 0;
					sourced += w->sourced_sections(&l, &a);
					loaded += l;
					all += a;
					for(const auto &st : w->section_stats()){
						saved++;
						altered += st.altered;
					}
				}
			});
			j.set("sourced", (int64_t)sourced);
			j.set("sourced_loaded", (int64_t)loaded);
			j.set("sections", (int64_t)saved);
			j.set("altered", (int64_t)altered);
			// Its sections in memory; a session's: those it wrote, and
			// those of the default's it holds no copy of
			j.set("loaded", (int64_t)all);
			if(!id)
				default_loaded = all;
			if(gs){
				j.set("written", (int64_t)gs->written.size());
				j.set("shared", (int64_t)(default_loaded > all ?
						default_loaded - all : 0));
			}
			a.append(j);
		}
		return a;
	}

	// A builder's private draft ([KIT_SESSIONS_1]): a session of the start
	// for them alone, their tools on in it
	void Module::make_draft(Peer &p, size_t peer,
			const std::function<void(const ss_&)> &refuse)
	{
		if(m_active)
			return refuse("in a session already");
		// [KIT_AGENT_NEXT_1] 2: a builder whose agent has a draft goes into
		// it, to see it (Leave draft takes them back alone)
		for(auto &s : m_sessions)
			if(s.second->draft && !s.second->bench && !m_agent_peers.count(peer)
					&& s.second->by == p.name+"'s agent"){
				log_i(MODULE, "%s goes into their agent's draft %s", cs(p.name),
						cs(itos(s.first)));
				return move_peer(peer, s.first);
			}
		ss_ why;
		const uint64_t id = make_session(true, p.name, 0, 0, why);
		if(!id)
			return refuse(why);
		move_peer(peer, id);
	}

	// [KIT_PREFAB_BENCH] {"op": "prefab_bench", "prefab": name}: a clean place
	// to edit a prefab of the builder's own. A session of its own (so its own
	// entities, undo, peers and voxels, and nothing saved; a restart drops it):
	// an empty infinite World of their scene's look, the components not running,
	// one copy at the origin, its voxels laid out as their sections load. Its
	// Save is the root's save_prefab; the project's copies follow it
	// (bench_follow()). {"op": "leave_draft"} ends it, as does leaving.
	// One a builder, for them alone; MAX_SESSIONS with the others
	void Module::prefab_bench(Peer &p, size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse)
	{
		if(m_active)
			return refuse("in a session already");
		const ss_ name = jstr(j, "prefab");
		const json::Value *pf = prefab(name);
		if(!pf)
			return refuse("no prefab \""+name.substr(0, 130)+"\"");
		const ss_ author = prefab_author(p);
		if(author.empty() || name.compare(0, author.size() + 1, author+"/") != 0
				|| !jstr(*pf, "package").empty())
			return refuse(name+" is not yours: Make prefab makes one of your "
					"own of it");
		const uint64_t from = scene_id(p.scene);
		if(!from || m_host.world_scene.empty() || !world_named(p.scene))
			return refuse("not in a scene with a World");
		json::Value looks;
		{
			WorldScope ws(m_w, world_named(p.scene));
			looks = world_params();
		}
		const uint64_t sid = m_next_id;
		m_next_id += 2;
		json::Value es = json::array(), sc = json::object(), wo = json::object(),
				comps = json::array(), comp = json::object(),
				params = json::object();
		sc.set("id", (int64_t)sid);
		sc.set("parent", (int64_t)1);
		sc.set("name", m_host.world_scene);
		sc.set("kind", "scene");
		es.append(sc);
		for(const char *k : {"biome", "materials", "sky_light"})
			if(!looks.get(k).is_undefined())
				params.set(k, looks.get(k));
		params.set("generator", "empty");
		params.set("size", "infinite");
		params.set("surface", "voxels");
		params.set("decorations", false);
		params.set("caves", false);
		comp.set("type", "kit/terrain");
		comp.set("params", params);
		comps.append(comp);
		wo.set("id", (int64_t)(sid + 1));
		wo.set("parent", (int64_t)sid);
		wo.set("name", "World");
		wo.set("components", comps);
		es.append(wo);
		// Its environment too: the same light
		for(auto &pe : m_entities){
			if(pe.second.parent != from || pe.second.has_pos)
				continue;
			bool env = false;
			for(const Instance &i : pe.second.comps)
				env = env || i.type == "kit/environment";
			if(!env)
				continue;
			Entity c = pe.second;
			c.id = m_next_id++;
			c.parent = sid;
			for(Instance &i : c.comps)
				i.links.clear();
			es.append(entity_json(c));
		}
		json::Value all = json::object();
		all.set("entities", es);
		all.set("next_id", (int64_t)m_next_id);
		ss_ why;
		const uint64_t id = make_session(true, p.name, 0, 0, why, &all, p.scene);
		if(!id)
			return refuse(why);
		GameSession &gs = *m_sessions[id];
		gs.prefab = name;
		for(int k = 0; k < 3; k++)
			gs.back_pos[k] = p.pos[k];
		const json::Value &vx = pf->get("voxels");
		gs.at[0] = 0.5;
		gs.at[1] = 2;
		gs.at[2] = -7.5;
		if(vx.is_object()){
			const json::Value &a = vx.get("at"), &n = vx.get("size");
			json::Value box = json::array();
			for(unsigned k = 0; k < 3; k++)
				box.append(a.at(k));
			for(unsigned k = 0; k < 3; k++)
				box.append(a.at(k).as_number() + n.at(k).as_number() - 1);
			gs.box = box;
			gs.stamp = vx.deepcopy();
			gs.at[0] = a.at(0u).as_number() + n.at(0u).as_number() / 2;
			gs.at[1] = a.at(1u).as_number() + n.at(1u).as_number() + 2;
			gs.at[2] = a.at(2u).as_number() - 8;
		}
		bool ok = false;
		{
			SessionScope scope(*this, id);
			Peer t;
			t.name = p.name;
			t.scene = m_host.world_scene;
			json::Value a = json::object(), pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append((int64_t)0);
			a.set("prefab", name);
			a.set("pos", pos);
			sv_<std::pair<uint64_t, json::Value>> change;
			ss_ what;
			m_paste = VoxelPaste();
			ok = place_prefab(a, t, change, what, why);
			m_paste.set = false;
			if(ok){
				gs.root = change[0].first;
				// A prefab with no place too: the box's frame is the root's
				if(change[0].second.get("pos").is_undefined())
					change[0].second.set("pos", pos);
				// ([KIT_BUILD_SLICED] its builds one call each: no undo)
				m_build_sync++;
				ok = rebuilds(change, t, what, why);
				m_build_sync--;
			}
			if(ok)
				commit(change, nullptr);
		}
		if(!ok){
			end_session(id, "", false);
			return refuse(why);
		}
		log_i(MODULE, "%s edits the prefab %s in session %s", cs(p.name), cs(name),
				cs(itos(id)));
		move_peer(peer, id);
	}

	// The bench's copy's voxels, as their sections are there; a Save waits for
	// them, or it would lose those not laid out. Entered
	void Module::bench_stamp()
	{
		GameSession *gs = active_session();
		const int64_t now = interface::os::time_us();
		if(!gs || !gs->stamp.is_object() || now < gs->stamp_next)
			return;
		gs->stamp_next = now + 500000;
		auto si = m_host.scenes.find(m_host.world_scene);
		if(si == m_host.scenes.end())
			return;
		Change nc;
		const int base[3] = {0, 0, 0};
		size_t written = 0, missing = 0, unknown = 0;
		write_voxels(gs->stamp, si->second, base, 0, nc, gs->by, written, missing,
				unknown);
		gs->stamped += written;
		if(missing)
			return;
		gs->stamp = json::null();
		log_i(MODULE, "The prefab %s's voxels laid out in session %s: %zu",
				cs(gs->prefab), cs(itos(m_active)), gs->stamped);
		for(auto &o : m_peers)
			send_state(o.first);
		// A Save drops what the scene has no voxel for: said now
		if(unknown)
			warn("the prefab "+gs->prefab+" has "+itos(unknown)+" voxels of types "
					"this scene does not have: not shown, and a Save drops them");
	}

	// A save in a bench: its own round's copies followed in rebuilds(); the
	// project's follow here. No undo: the temporary scene's history stays its
	// own, and the project's has nothing of it.
	// simplified: others' drafts' copies do not follow (as a save from a draft)
	void Module::bench_follow(Peer &p)
	{
		const ss_ name = m_bench_saved;
		m_bench_saved.clear();
		SessionScope sc(*this, 0);
		sv_<std::pair<uint64_t, json::Value>> change;
		ss_ what, why;
		m_follow = name;
		m_follow_source = 0;
		// ([KIT_BUILD_SLICED] its builds one call each: no undo)
		m_build_sync++;
		const bool ok = rebuilds(change, p, what, why) &&
				single_check(change, why);
		m_build_sync--;
		if(!ok){
			m_follow.clear();
			log_w(MODULE, "The copies of %s do not follow: %s", cs(name), cs(why));
			return;
		}
		if(change.empty())
			return;
		commit(change, nullptr);
		world_check(p.name);
		log_i(MODULE, "The project's copies of %s follow:%s", cs(name), cs(what));
	}

	// [KIT_BUILDER_ROUND_CONTROLS] A builder's "End all rounds": every game
	// session (no draft, no bench) ended as an "end" of its own, its
	// players and bots back in the default round
	void Module::end_rounds(const Peer &p, const std::function<void(const ss_&)> &refuse)
	{
		size_t n = 0;
		for(auto &s : m_sessions){
			if(s.second->draft || s.second->bench)
				continue;
			SessionOp so;
			so.op = "end";
			so.target = s.first;
			so.by = p.name;
			m_session_ops.push_back(so);
			n++;
		}
		if(!n)
			return refuse("no round is running");
		log_i(MODULE, "%s ends all rounds (%zu)", cs(p.name), n);
	}

	// [KIT_BUILDER_ROUND_CONTROLS] A builder's "Remove all bots": every bot
	// made in play (a spawner's copy, a round's copy of one), in the default
	// and in each game session, gone with what is under it. An authored bot
	// stays. simplified: no on_remove runs (a bot's types have none)
	void Module::remove_bots(const Peer &p, const std::function<void(const ss_&)> &refuse)
	{
		sv_<uint64_t> sids = {0};
		for(auto &s : m_sessions)
			if(!s.second->draft && !s.second->bench)
				sids.push_back(s.first);
		size_t n = 0;
		for(uint64_t sid : sids){
			SessionScope sc(*this, sid);
			sv_<uint64_t> bots;
			for(auto &e : m_entities)
				if(e.second.made && is_bot(e.second))
					bots.push_back(e.first);
			for(uint64_t bid : bots){
				remove_bot(bid);
				if(!sid)
					m_bots_away.erase(bid);
			}
			if(GameSession *gs = active_session())
				gs->bots -= std::min(gs->bots, bots.size());
			if(!bots.empty())
				m_runtime_dirty = true;
			n += bots.size();
		}
		if(!n)
			return refuse("no bots made in play");
		log_i(MODULE, "%s removed all bots (%zu)", cs(p.name), n);
	}

	void Module::round_controls_tick()
	{
		const int64_t now = interface::os::time_us();
		if(now - m_rc_at < 500000)
			return;
		m_rc_at = now;
		bool rounds = false, bots = false;
		sv_<uint64_t> sids = {0};
		for(auto &s : m_sessions)
			if(!s.second->draft && !s.second->bench){
				rounds = true;
				sids.push_back(s.first);
			}
		for(uint64_t sid : sids){
			SessionScope sc(*this, sid);
			for(auto &e : m_entities)
				if(e.second.made && is_bot(e.second)){
					bots = true;
					break;
				}
			if(bots)
				break;
		}
		if(rounds == m_rc_rounds && bots == m_rc_bots)
			return;
		m_rc_rounds = rounds;
		m_rc_bots = bots;
		each_session([&]{
			for(auto &o : m_peers)
				if(can_edit(o.first))
					send_state(o.first);
		});
	}

	// A bot gone with what is under it, what it carried and drove let go
	void Module::remove_bot(uint64_t bid)
	{
		for(uint64_t x : group_of(bid, MAX_ENTITIES)){
			auto it = m_entities.find(x);
			if(it == m_entities.end())
				continue;
			remove_node(it->second);
			m_entities.erase(it);
		}
		for(auto it = m_attached.begin(); it != m_attached.end();)
			it = it->second.player == bid ? m_attached.erase(it) : ++it;
		m_drives.erase(bid);
		drop_body_state("bot:"+itos(bid));
	}

	// Publish: the entities the draft's edits changed, as the draft has
	// them, into the default's composition (one edit, one undo), and the
	// cells its builds and edits wrote into the start, as live edits. The
	// draft goes on, its edits published
	void Module::publish(Peer &p, const std::function<void(const ss_&)> &refuse)
	{
		GameSession *s = active_session();
		if(!s || !s->draft)
			return refuse("not in a draft");
		const ss_ name = p.name;
		sv_<std::pair<uint64_t, json::Value>> change;
		for(uint64_t id : s->touched){
			auto it = m_entities.find(id);
			change.push_back(std::make_pair(id, it == m_entities.end() ||
					!authored(it->second) ? json::null() :
					entity_json(it->second)));
		}
		sv_<Write> cells;
		size_t unknown = 0;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			for(auto &sec : m_marks){
				const ss_ scene = sec.first.substr(0, sec.first.find(':'));
				auto si = m_host.scenes.find(scene);
				auto di = m_default_ctx.scenes.find(scene);
				voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
						ivw->get_instance(si->second);
				if(!w || di == m_default_ctx.scenes.end()){
					unknown += sec.second.size();
					continue;
				}
				for(auto &c : sec.second){
					Write wr;
					wr.scene = di->second;
					wr.p = pv::Vector3DInt32(std::get<0>(c.first),
							std::get<1>(c.first), std::get<2>(c.first));
					const interface::VoxelDefinition *d = w->get_voxel_reg()->
							get(w->get_voxel_reg()->get_format().id.get(
							w->get_voxel(wr.p).data));
					if(!d){
						unknown++;
						continue;
					}
					wr.voxel = d->name.block_name;
					wr.by = name;
					wr.origin = 'k';
					cells.push_back(wr);
				}
			}
		});
		for(auto &sec : m_marks)
			m_marks_dirty.insert(sec.first);
		m_marks.clear();
		s->touched.clear();
		const uint64_t id = m_active;
		SessionScope sc(*this, 0);
		// simplified: the draft's entity as it has it, over what the default
		// made of it meanwhile (no merge)
		if(!change.empty()){
			commit(change, &m_undo[name]);
			world_check(name);
		}
		for(const Write &w : cells)
			m_start_writes.push_back(w);
		log_i(MODULE, "%s publishes draft %s: %zu entities, %zu cells%s",
				cs(name), cs(itos(id)), change.size(), cells.size(),
				unknown ? cs(", "+itos(unknown)+" not read") : "");
		history(name, "published draft "+itos(id)+": "+itos(change.size())+
				" entities, "+itos(cells.size())+" cells");
	}

extern "C" {
	BUILDAT_EXPORT void* createModule_kit(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
