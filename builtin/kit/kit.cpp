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
			// (left, the next instance would be told of them, as new ones)
			while(!m_mcp_waits.empty())
				mcp_answer(m_mcp_waits.begin()->first, "Cut off: the server went "
						"on to another game, or stops", true);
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
		const ss_ sw = m_server->tmp_restore_data("kit:switching");
		m_switching = !sw.empty();
		m_switched_from = sw.substr(m_switching ? 1 : 0);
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
		// [KIT_CHECKPOINT_WHOLE] the editor's Checkpoints window
		sub(m_server, "network:packet_received/kit:checkpoints",
				&Module::on_checkpoints);
		sub(m_server, "kit:use_through", &Module::on_use);
		sub(m_server, "kit:edit_through", &Module::on_edit);
		sub(m_server, "network:client_disconnected", &Module::on_left);
		sub(m_server, "network:client_away", &Module::on_client_away);
		sub(m_server, "network:client_back", &Module::on_client_back);
		sub(m_server, "network:client_connected", &Module::on_joined);
		// [KIT] stage 4h: a body's inputs, a seat left
		sub(m_server, "network:packet_received/kit:input", &Module::on_input);
		sub(m_server, "network:packet_received/kit:action", &Module::on_action);
		// [KIT_RTS] a player's order to their units
		sub(m_server, "network:packet_received/kit:order", &Module::on_order);
		sub(m_server, "network:packet_received/kit:ui", &Module::on_ui_press);
		sub(m_server, "network:packet_received/kit:ui_text", &Module::on_ui_text);
		sub(m_server, "network:packet_received/kit:report", &Module::on_report);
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
		// [KIT_INVITE_LINK] a guest's name is free again: their entity and
		// its state go, or the next of the name had their seat.
		// simplified: in the project that is open; another of the server's
		// keeps what it has by the name. The names gone kept in the server's
		// store and dropped as a project loads, if that matters
		sub<accounts::Login>(m_server, "accounts:guest_gone",
				[this](const accounts::Login &l){
			each_session([&]{ drop_guest(l.name); });
		});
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
		m_box_n = ++m_box_last;
		if(!m_box)
			return false;
		// [KIT_RTS] c:voxel_at, c:voxels_at (box.c's box_voxels)
		m_box->query = [this](const ss_ &in, ss_ &out){
			// [KIT_PIECES] a board's shuffle: a number of the system's random
			// source, 0 to n - 1 (math.random's can be worked out from the
			// ones seen)
			if(in.compare(0, 5, "dice ") == 0){
				static std::random_device rd;
				const int n = std::max(1, atoi(in.c_str() + 5));
				out = itos(std::uniform_int_distribution<int>(0, n - 1)(rd));
				return true;
			}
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
			// [KIT_PIECES] c.board's library
			const ss_ board = read_file(m_server->get_module_path(MODULE)+
					"/client_lua/board.lua");
			if(board.empty() || !box_call("P"+board, answer, why)){
				why = "client_lua/board.lua: "+(board.empty() ? ss_("none") : why);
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
		const int64_t slice = request[0] == 'D' || request[0] == 'L' || request[0] == 'P' ?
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
				"placeable", "player", "reads_children", "reads_players", "reads_regions",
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
				"may_move", "modify_hit", "on_action", "on_away", "on_blast", "on_build",
				"on_daytime",
				"on_died", "on_enter", "on_event", "on_fall", "on_give", "on_hit",
				"on_input", "on_inventory", "on_item", "on_join", "on_leave",
				"on_order", "on_params", "on_reload", "on_remove", "on_report",
				"on_rise", "on_session_end",
				"on_session_start", "on_sit", "on_start", "on_timer", "on_tool", "on_ui",
				"on_use", "on_voxel", "plan", "spots_for", "step"};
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
		for(json::Iterator it(decl.get("params")); it; ++it)
			if(jstr(*it, "type").empty())
				out.push_back("params "+it.key().substr(0, 64)+": it has no type "
						"({type = \"number\", default = 1})");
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
		t.client_input = client.find("on_input") != ss_::npos;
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
				if((*it).get("secret").is_true())
					t.secret.insert(it.key());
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
		t.board = name == BOARD_TYPE || src.find("c.board") != ss_::npos;
		t.listed = t.decl.get("listed").is_true();
		t.reads_children = t.decl.get("reads_children").is_true();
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
						c.as_string() != "main" && c.as_string() != "hud" && c.as_string() != "look" &&
						c.as_string() != "physics" && c.as_string() != "advanced"))
					bad_cats.push_back(it.key());
			}
			for(const ss_ &k : bad_cats){
				log_w(MODULE, "%s: parameter %s: cat %s is none of behaviour, "
						"main, hud, look, physics, advanced: treated as behaviour",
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

	#include "kit/kit_symmetry_copies.h"

	#include "kit/kit_entity_json.h"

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
		else
			switch_done();
		return ok;
	}

	void Module::no_game(const decltype(Host::projects) &projects,
			const ss_ &why)
	{
		m_host.projects = projects;
		if(!why.empty())
			m_not_hosted = why;
		switch_done();
	}

	void Module::switch_done()
	{
		if(!m_switching)
			return;
		m_switching = false;
		network::access(m_server, [&](network::Interface *i){
			i->http_again("/api/v1/mcp");
		});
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
			m_open_tools = !m_session.running && !host.opens_in_play;
			m_store->set("open_tools", m_open_tools ? "1" : "");
			log_i(MODULE, "%s", m_open_tools ? "A template: Stopped, in edit mode" :
					!m_session.running ? "A template: to be played at once" :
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
		m_voxel_types.clear();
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
					network::send(m_server, o.first, "kit:warning", "Voxel type "+name+
							" version "+itos(version)+" is drawn so at the "
							"next start");
		send_state_all();
	}

	void Module::on_texture_u(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		auto refuse = [&](const ss_ &why){
			if(peer_logs(peer))
				log_i(MODULE, "A texture by peer %zu refused: %s", peer, cs(why));
			network::send(m_server, peer, "kit:edit_refused", "texture: "+why);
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
		network::send(m_server, peer, "kit:texture", name);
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
	// (cap false: how many there would be is the caller's)
	ss_ Module::local_refusal(const ss_ &name, const ss_ &source, const ss_ &client,
			bool cap)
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
		if(cap && !m_local_types.count(name) &&
				m_local_types.size() >= MAX_LOCAL_TYPES)
			return itos(MAX_LOCAL_TYPES)+" custom types at most";
		return "";
	}

	// Who may: a builder with the tools on ("": may)
	ss_ Module::tools_rights(size_t peer)
	{
		auto pi = m_peers.find(peer);
		if(!m_hosted)
			return "Kit is not hosted";
		if(pi == m_peers.end() || !can_edit(peer))
			return "no edit rights here";
		if(!pi->second.editing)
			return "not in edit mode";
		return "";
	}

	// and in the default round
	ss_ Module::local_rights(size_t peer)
	{
		const ss_ why = tools_rights(peer);
		return why.empty() ? types_session() : why;
	}

	// Why the session at hand changes no custom type ("" it may: the default
	// round the game's, [KIT_DRAFT_TYPES] a draft its own)
	ss_ Module::types_session()
	{
		GameSession *gs = active_session();
		return !gs || (gs->draft && !gs->bench) ? "" :
				"in a session: the game's types are the default round's";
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

	// Where a type is in use (""): an entity of any round's ([KIT_DRAFT_TYPES]
	// not a draft's that changed it; in a draft: the draft's only), the start,
	// a prefab, the controls' movement
	// simplified: a prefab or the start naming it as a string anywhere (a
	// parameter's value too) counts as a use
	// (change: as it will be with these rows in the round at hand)
	ss_ Module::local_used(const ss_ &name, const EntityRows &change)
	{
		ss_ where;
		const uint64_t of = m_active;
		std::set<uint64_t> anew;
		for(auto &c : change)
			anew.insert(c.first);
		each_session([&]{
			const GameSession *gs = active_session();
			if(of ? m_active != of : gs && gs->own_types &&
					gs->own_types->base.count(name))
				return;
			for(auto &e : m_entities)
				for(const Instance &in : e.second.comps)
					if(where.empty() && in.type == name && !(m_active == of &&
							anew.count(e.first)))
						where = "entity "+itos(e.first)+" has it";
		});
		const ss_ q = "\""+name+"\"";
		for(auto &c : change)
			if(where.empty() && c.second.stringify().find(q) != ss_::npos)
				where = "entity "+itos(c.first)+" has it";
		if(where.empty() && m_start.stringify().find(q) != ss_::npos)
			where = "the round's start has it";
		for(auto &pf : m_prefabs)
			if(where.empty() && pf.second.stringify().find(q) != ss_::npos)
				where = "the prefab "+pf.first+" has it";
		// ([KIT_SCENE_TREE] a scene's kit/controls too)
		for(auto &e : m_entities)
			for(const Instance &in : e.second.comps)
				if(where.empty() && in.type == "kit/controls" &&
						jstr(in.params, "movement") == name && !anew.count(e.first))
					where = "kit/controls moves the players with it";
		return where;
	}

	// row: {"source", "client", "by"}, or not an object to take it away.
	// The type itself in the row's place, tried ("": it loads; else why,
	// the one before back; check: back whatever it says); nothing else told of
	// it: local_swapped() after
	ss_ Module::swap_local(const ss_ &name, const json::Value &row, bool strict,
			bool check)
	{
		auto old = m_local_types.find(name);
		const json::Value was = old == m_local_types.end() ? json::Value() :
				old->second;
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
					(is_movement(name) && !steps_tried(name, why)) || check)){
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
		return why;
	}

	// row: swap_local()'s. Installed at once, Running or not; refused, the
	// version before stays (its error in the Log of each entity it is on).
	// what: the edit's text. check ([KIT_TYPE_EDITOR]): tried as a put is and
	// the version before put back whatever it says, nothing logged or saved
	ss_ Module::install_local(const ss_ &name, const json::Value &row, ss_ &what,
			bool strict, bool check)
	{
		// [KIT_DRAFT_TYPES] in a draft: in its own types (a check too: the
		// game's would start anew in the box the game runs in)
		GameSession *gs = active_session();
		ss_ why;
		if(gs && !own_types_make(why))
			return why;
		const bool had = m_local_types.count(name);
		const json::Value before = had ? m_local_types[name] : json::Value();
		const int64_t old_version = m_types.count(name) ?
				m_types[name].version : 0;
		why = swap_local(name, row, strict, check);
		if(check)
			return why;
		if(!why.empty()){
			each_type_session([&]{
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
		json::Value put = row;
		if(gs){
			auto &base = gs->own_types->base;
			base.insert(std::make_pair(name, before));
			auto gi = m_game_types.local_types.find(name);
			const json::Value game = gi == m_game_types.local_types.end() ?
					json::Value() : gi->second;
			// (as the draft had it before its first change, an undo's, and
			// the game's another since: the game's present one, or, deleted
			// there and in use here, from here on one the draft added)
			if(same_type(put, base[name]) && !same_type(put, game)){
				if(!game.is_object() && !local_used(name).empty())
					base[name] = json::Value();
				else if((why = swap_local(name, game, false)).empty())
					put = game;
				else
					log_w(MODULE, "Draft %s keeps its %s: %s",
							cs(itos(m_active)), cs(name), cs(why));
			}
			// (the game's again: it follows the game's as before)
			if(same_type(put, game))
				base.erase(name);
		}
		const size_t reloaded = local_swapped(name, put);
		const int64_t version = m_types.count(name) ? m_types[name].version : 0;
		const ss_ client = put.is_object() ? jstr(put, "client") : "";
		what = !put.is_object() ? "the type "+name+" deleted" :
				(had ? "the type "+name+" changed" : "the type "+name+
				" put")+(version != old_version && old_version ? " (version "+
				itos(old_version)+" to "+itos(version)+")" : ss_())+": "+
				itos(jstr(put, "source").size())+" bytes"+(client.empty() ? ss_() :
				", its client part "+itos(client.size()))+(reloaded ? ", "+
				itos(reloaded)+" entities reloaded" : ss_());
		if(gs)
			what += same_type(put, row) ? ", in this draft only" :
					", as the game has it now";
		return "";
	}

	// The rest of a swap_local() that took: the row kept, the palette, the
	// entities on it, the clients' part (the caller sends the state). How
	// many entities were reloaded. [KIT_DRAFT_TYPES] a draft's own: not in the
	// save, and the draft's entities and clients only; the game's: into the own
	// types of each draft that has not changed it too
	size_t Module::local_swapped(const ss_ &name, const json::Value &row)
	{
		const ss_ client = row.is_object() ? jstr(row, "client") : "";
		m_palette.erase(name);
		m_types_gen++;
		if(!m_types_of){
			m_type_writes.push_back({name, row});
			if(!m_type_writes_held)
				write_types(!row.is_object());
		}
		if(row.is_object()){
			palette_add(name, false);
		} else {
			m_player_types.erase(std::remove(m_player_types.begin(),
					m_player_types.end(), name), m_player_types.end());
		}
		size_t reloaded = row.is_object() ?
				local_reloaded(name, jstr(row, "by")) : 0;
		// (with its shared states: the clients' new part waits for them)
		json::Value part = json::object(), keys = json::array();
		if(m_types.count(name))
			for(const ss_ &k : m_types[name].shared)
				keys.append(k);
		part.set("src", client);
		part.set("shared", keys);
		json::Value parts = json::object();
		parts.set(name, part);
		each_type_session([&]{
			network::access(m_server, [&](network::Interface *inetwork){
				for(auto &p : m_peers)
					inetwork->send(p.first, "kit:client_parts", parts.stringify());
			});
		});
		const int64_t t0 = interface::os::time_us();
		if(!m_types_of)
			each_other_types([&]{
				if(active_session()->own_types->base.count(name))
					return;
				const ss_ why = swap_local(name, row, false);
				if(why.empty())
					reloaded += local_swapped(name, row);
				else
					log_w(MODULE, "Draft %s keeps its %s: %s",
							cs(itos(m_active)), cs(name), cs(why));
			});
		m_follow_us += interface::os::time_us() - t0;
		return reloaded;
	}

	// [KIT_DRAFT_TYPES] The types' rows in the save as local_swapped() left
	// them, with (composition) the entities that are on them or no longer: one
	// transaction, or a server killed in between has a composition on a type
	// that is gone, which does not load
	void Module::write_types(bool composition)
	{
		m_type_writes_held = false;
		m_kit_store->batch([&]{
			for(auto &t : m_type_writes)
				if(t.second.is_object())
					m_kit_store->set("type:"+t.first, t.second.stringify());
				else
					m_kit_store->remove("type:"+t.first);
			if(composition)
				save_authored(true);
		});
		m_type_writes.clear();
	}

	// The composition's entities on one of these types, as the save has them
	std::map<uint64_t, json::Value> Module::rows_on(const std::set<ss_> &types)
	{
		std::map<uint64_t, json::Value> out;
		for(auto &e : m_entities)
			for(const Instance &in : e.second.comps)
				if(types.count(in.type) && authored(e.second))
					out[e.first] = entity_json(e.second);
		return out;
	}

	// was (rows_on() before a type's put) into a change's undo, those the
	// put made other: a parameter the new file does not take is there
	// simplified: not one play has removed
	void Module::undo_rows(const std::map<uint64_t, json::Value> &was,
			const std::set<ss_> &types, EntityRows &before)
	{
		std::map<uint64_t, json::Value> now = rows_on(types);
		for(auto &w : was){
			if(now.count(w.first) && now[w.first].stringify() == w.second.stringify())
				continue;
			auto b = std::find_if(before.begin(), before.end(),
					[&](const EntityRows::value_type &r){ return r.first == w.first; });
			if(b != before.end())
				b->second = w.second;
			else
				before.push_back(w);
		}
	}

	// The entities of a custom type just put, in every round on it: its new
	// handlers from their next run, their params and their state kept (the
	// new version's state keys added at their defaults), its errors
	// forgotten, its look drawn again; the players' bodies on it step
	// with it (step_bodies() and send_controls() see the new source)
	size_t Module::local_reloaded(const ss_ &name, const ss_ &by)
	{
		size_t n = 0;
		// Its params as the file has them: an older version's migrated, as a
		// package's upgrade; a new one at its default, one it no longer has or
		// takes dropped; links from outputs it has no more gone
		auto as_file = [&](Instance &in, uint64_t id){
			const json::Value &decl = m_types[name].decl.get("params");
			if(in.version < m_types[name].version){
				json::Value dropped = json::object();
				migrate_params(name, in.version, in.params, "Entity "+itos(id),
						&dropped);
				for(json::Iterator it(dropped); it; ++it){
					if(in.old_params.is_undefined())
						in.old_params = json::object();
					in.old_params.set(it.key(), (*it).at(0));
				}
				in.version = m_types[name].version;
			}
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
		each_type_session([&]{
			// [KIT_AGENT_FEEDBACK_1117] 3: those play removed (a gem taken)
			// too, or Stop puts them back without a param the type got
			for(auto &r : m_removed)
				for(Instance &in : r.second.e.comps)
					if(in.type == name)
						as_file(in, r.first);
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
					as_file(in, e.id);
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
			m_runtime_dirty = m_authored_dirty = true;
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
	// one undo: what it did or why not. check: a put only tried
	bool Module::put_local(Peer &p, const ss_ &name, bool del, const ss_ &source,
			const ss_ &client, ss_ &what, ss_ &why, bool check, bool *code)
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
			if(code)
				*code = true;
			why = local_refusal(name, source, client);
			if(!why.empty())
				return false;
			row = json::object();
			row.set("source", source);
			row.set("client", client);
			row.set("by", p.name);
		}
		const json::Value before = had ? m_local_types[name] : json::Value();
		// [KIT_DRAFT_TYPES] a draft's box of its own is not the type's time;
		// one more for the same account waits, so a loop of drafts does not
		// hold the server either
		GameSession *gs = active_session();
		if(gs && !gs->own_types){
			int64_t &next = m_own_box_next[author_of(p)];
			if(now < next){
				if(code)
					*code = false;
				why = "a draft of yours got types of its own a moment ago, which "
						"takes the server a while: wait "+itos((next - now) /
						1000000 + 1)+" s";
				return false;
			}
			const bool made = own_types_make(why);
			const int64_t t = interface::os::time_us();
			next = t + std::max<int64_t>(3000000, 20 * (t - now));
			if(!made)
				return false;
		}
		const std::map<uint64_t, json::Value> rows = rows_on({name});
		const int64_t t0 = interface::os::time_us();
		m_follow_us = 0;
		why = install_local(name, row, what, !del, check);
		// (a plain type loads in a few ms; a loop to the budget's end
		// takes about 100, the box's restart after it as much again; not
		// counted: the same in the drafts that follow the game's)
		const int64_t took = interface::os::time_us() - t0 - m_follow_us;
		if(took > 50000)
			m_type_slow[p.name] = interface::os::time_us() + 5 * took;
		if(!why.empty())
			return false;
		if(check){
			what = "no errors in "+name+", nothing saved";
			return true;
		}
		// (after the time above: it waits for the voxel world, busy while a
		// draft's copy is made)
		send_state_all();
		std::deque<Change> &u = m_undo[p.name];
		Change c;
		c.local_type = name;
		c.local_before = before;
		undo_rows(rows, {name}, c.before);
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
		// (what the put's file did not take of its entities; not onto the
		// game's newer one)
		auto lt = m_local_types.find(c.local_type);
		if(!c.before.empty() && lt != m_local_types.end() &&
				same_type(c.local_before, lt->second))
			commit(c.before, nullptr);
		send_state_all();
		m_edit_what = "Undone: "+what+", "+itos(m_undo[p.name].size())+
				" more to undo";
		log_i(MODULE, "An undo by %s: %s", cs(p.name), cs(what));
		return true;
	}

	// [KIT_DRAFT_TYPES] Of a publish's (or its undo's) types, those with a row
	// put in the game's: each tried before anything is told of one, so all or
	// none (why). was: the rows before; change: the entities' that go with them.
	// The save waits for types_out()
	bool Module::types_in(const TypeRows &types, const EntityRows &change,
			TypeRows &was, ss_ &why)
	{
		if(types.empty())
			return true;
		// How many it leaves, those types_out() takes away gone
		size_t n = m_local_types.size();
		for(auto &t : types){
			const bool there = m_local_types.count(t.first);
			if(t.second.is_object())
				n += !there;
			else if(there && local_used(t.first, change).empty())
				n--;
		}
		if(n > MAX_LOCAL_TYPES && n > m_local_types.size()){
			why = "it would make "+itos(n)+" custom types, "+
					itos(MAX_LOCAL_TYPES)+" at most (nothing changed)";
			return false;
		}
		for(auto &t : types){
			if(!t.second.is_object())
				continue;
			auto lt = m_local_types.find(t.first);
			const json::Value old = lt == m_local_types.end() ? json::Value() :
					lt->second;
			why = local_refusal(t.first, jstr(t.second, "source"),
					jstr(t.second, "client"), false);
			if(why.empty())
				why = swap_local(t.first, t.second, false);
			if(!why.empty()){
				why = "the type "+t.first+" does not load: "+why+" (nothing "
						"changed)";
				while(!was.empty()){
					const ss_ e = swap_local(was.back().first, was.back().second,
							false);
					if(!e.empty())
						log_w(MODULE, "%s as it was: %s", cs(was.back().first),
								cs(e));
					was.pop_back();
				}
				return false;
			}
			was.push_back({t.first, old});
		}
		m_type_writes_held = true;
		for(auto &t : types)
			if(t.second.is_object())
				local_swapped(t.first, t.second);
		return true;
	}

	// and those without one deleted, after the entities: one still in use
	// kept and named ("": none was); all of it into the save
	ss_ Module::types_out(const TypeRows &types, TypeRows &was)
	{
		ss_ kept;
		if(types.empty())
			return kept;
		for(auto &t : types){
			auto lt = m_local_types.find(t.first);
			if(t.second.is_object() || lt == m_local_types.end())
				continue;
			const ss_ used = local_used(t.first);
			if(!used.empty()){
				kept += (kept.empty() ? "" : "; ")+t.first+" is not deleted: "+used;
				continue;
			}
			was.push_back({t.first, lt->second});
			swap_local(t.first, json::Value(), false);
			local_swapped(t.first, json::Value());
		}
		write_types(true);
		return kept;
	}

	// "kit:type": {"op": "get"|"put"|"check"|"delete"|"guide", "name",
	// "source", "client"}
	// from a builder's editor (local_rights()); answered with "kit:type"
	// {"op", "name", "ok", "what" | "why"}, a get's with its files, a
	// guide's with its texts (type_guide()); code true: why is about the files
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
		bool ok = false, code = false;
		if(why.empty()){
			Peer &p = m_peers[peer];
			if(op == "get")
				ok = get_local(name, a, why);
			else if(op == "put" || op == "check" || op == "delete")
				ok = put_local(p, name, op == "delete", jstr(j, "source"),
						jstr(j, "client"), what, why, op == "check", &code);
			else if((ok = op == "guide"))
				type_guide(a);
			else
				why = "op: get, put, check, delete or guide";
		}
		a.set("ok", ok);
		if(!ok || (op != "get" && op != "guide"))
			a.set(ok ? "what" : "why", ok ? what : why);
		if(!ok && code)
			a.set("code", true);
		if(ok || peer_logs(peer))
			log_i(MODULE, "A type %s (%s) by peer %zu %s%s", cs(op.empty() ? "?" :
					op), cs(name), peer, ok ? "done" : "refused: ", cs(ok ? "" : why));
		network::send(m_server, peer, "kit:type", a.stringify());
	}

	#include "kit/kit_packages.h"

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
		// [KIT_INVITE_LINK] a guest's never, whatever an app or a list says
		// of the name
		bool guest = false;
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				guest = i->is_guest(peer);
			});
		if(guest)
			return false;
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

	#include "kit/kit_origins.h"

extern "C" {
	BUILDAT_EXPORT void* createModule_kit(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
