// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [KIT] Workbench: the blank app that only hosts Kit and its editor. The
// world is Kit's World ([KIT] stage 4e, kit/terrain on the app root): by
// default a gentle grassland heightmap 64x64 for a project New made
// ([WB_NEW_PROJECT_GROUND]; [KIT_NO_WORLD] its kit/terrain an entity of
// composition_new.json's), a flat stone floor 64x64 round the origin,
// its top at y 0, for others (Kit's material set, biome "rock"; where a
// scene has no kit/terrain only in a project neither New nor a template
// made, Host::world_default), the
// players walking on it (Kit's
// controls, [KIT] stage 4h: kit/controls and kit/walker on the app root
// set them); its generator, size and surface
// the World's parameters in the editor. Kit's own components (its starter
// set, author "kit") to place, set and link in Kit's editor, and Kit's
// voxels (kit/stone...) and Workbench's own (glass, brick) to build with.
// Edit rights are Kit's: the server's admin
// (the launcher's own user) and the builders the admin makes. Those who
// have them also dig and place voxels in play (a write routed to an owner
// when a component owns the voxel), and so does anyone where a component
// grants it (Kit's can_dig/can_place: a dig zone); everyone else plays
// what was built. A player's dig or place is a build (Kit's
// player_wrote), which a builder's Stop discards unless kept. The server
// starts Running (Kit's, [KIT] stage 4c): the World is generated (merged,
// not play's), and a builder's Stop puts the start back, Play starts a
// round.
//
// [WORKBENCH_PROJECTS] A save is a project: the voxels, Kit's rows, a
// heightmap's map. Until one runs, a joining client gets builtin/world_menu
// (Manage, the projects: New, Rename, Delete, Open) and the launcher's own
// client or an admin picks one; the rest wait for it, a join logging in
// first (an admin's way to the list). The launch picks it: save= opens it,
// menu=projects shows Manage (project= selected), menu=new its New,
// menu=board the board games to pick from ([KIT_BOARD_START]). With
// none of them (a server no launcher started) the project that ran last
// opens again. BUILDAT_WORKBENCH_PROJECT=<name> opens it, made if it is not
// there (the checks; a server nobody sits at); with
// BUILDAT_WORKBENCH_FROM=<a .zip> made of that export, and
// BUILDAT_WORKBENCH_PLAY a round started and inputs sent to it
// (util/kit_corpus_check.sh). A project runs until the
// server stops, or until an admin switches or closes it.
//
// [WORKBENCH_SWITCH_PROJECT] An admin (world_menu's picker: the launcher's
// own client, an admin's account) has Games... in the pause menu: Manage
// over the running project, it marked. Play on another (New's too) and
// Close are skeldat's [SKELDAT_WORLD_ADMIN] reload: every client sent off
// with the goodbye that says the server goes on (a launcher rejoins at
// once), Kit and this module reloaded, the old instance's scenes saved and
// taken down once Kit is gone (its rows saved at its core:unload), the
// new one starting the picked project or, for a close, none (Manage to
// the picker, the wait to the rest, and no project reopened at a restart).
// Drafts and sessions go as at a server stop.
//
// [KIT_GAME_NOT_HOSTED] A game Kit does not load (a newer Buildat's, one
// whose parameter is gone since) is no game: the same reload as a close,
// the server up, Manage to an admin with why over it and to the rest "No
// game is loaded"; it stays the one that ran last, so a restart tries it
// again and comes to the same (a launch's save= too), and one made just
// now (New, a template, a file) is removed.
//
// [KIT_TEMPLATES] New's "Start from": Empty, ours (templates/ beside this
// module's directory), then those installed. A project from one has its
// composition as its first start (Kit's Host::composition_path), Stopped, the
// first builder in the tools.
//
// [KIT_PROJECT_EXPORT] A project is exported as a template (Kit's Host::
// project: the editor's Export this game, the agents' export_template),
// and New's "From a file..." makes one of such a file (a template's zip):
// the browser's picker on the web, natively <user>/exports. Manage's
// Copy... copies a project whole (its save); the agents' list_games,
// copy_game and rename_game are Manage's, an admin's (Host::projects).
//
// [KIT_AGENT_OPEN_GAME] open_game and new_game are Manage's Play and Create
// for an admin's agent, with no game open too: checked and, for a new one,
// made on Kit's thread (projects_op()), the switch itself this module's
// (main:agent_play), which reloads Kit only once Kit's thread is through
// with the call, its answer sent.
//
// [KIT_TEMPLATE_RESET] A game made from a template keeps it (world_menu's
// option "template", Start from's value) and the hash of its files
// (tree_hash(), store "workbench" "template_hash") at its making and at
// each reset. A builder (Kit's edit rights) in it is told of the template
// ("main:template"): Games...' right column has Reset types to template
// and Reset game to template, and where the installed template's hash is
// not the game's, a notice as the game opens, once per hash and builder
// (Not now remembers it: "template_seen/<account>"), with Reset types,
// Reset game and Not now. It names the template's types a builder edited
// here (their rows' "by" not "the template", the source not the installed
// one's): what Reset types loses. A game from before the record is up to
// date where its types are the installed template's, else told. Either
// reset ("main:template_reset") is a reload as a switch: the game, closed,
// copied into the trash first (storage's trash_copy(),
// <name>-<YYYY-MM-DD>_<n>; restored beside the game, it keeps that name),
// then Reset types (Kit's Host::reset_types: the template's types replace
// the game's of their names, the game's own kept) or Reset game (the save
// made again from the template, its options kept)
#include "core/log.h"
#include "core/json.h"
#include "accounts/api.h"
#include "chat/api.h"
#include "client_file/api.h"
#include "kit/api.h"
#include "main_context/api.h"
#include "network/api.h"
#include "replicate/api.h"
#include "storage/api.h"
#include "voxelworld/api.h"
#include "voxel_objects/api.h"
#include "heightmap/api.h"
#include "worldgen/api.h"
#include "world_menu/api.h"
#include "interface/aitta.h"
#include "interface/sha256.h"
#include "interface/fs.h"
#include "interface/zip.h"
#include "interface/server_config.h"
#include "interface/module.h"
#include "interface/server.h"
#include "interface/event.h"
#include "interface/voxel.h"
#include <algorithm>
#include <array>
#include <fstream>
#include <iterator>
#include <map>
#include <mutex>
#include <set>
#include <cmath>
#include <sstream>
#define MODULE "main"

namespace workbench {

namespace pv = PolyVox;
namespace magic = Urho3D;
using interface::Event;

// The cells a build may be at: Kit's World region (an infinite World
// reaches that far; voxelworld refuses a write where nothing is loaded)
static const int WORLD_XZ = kit::WORLD_SECTIONS_XZ * kit::WORLD_SECTION;
static const int WORLD_Y0 = kit::WORLD_SECTION_Y0 * kit::WORLD_SECTION,
		WORLD_Y1 = (kit::WORLD_SECTION_Y1 + 1) * kit::WORLD_SECTION - 1;
// Workbench's own voxels (its textures), Kit's materials as its material
// set's are (kit/terrain.h; [KIT_TINT_MATERIALS] their palettes, entry 0
// the texture's own look: the brick's mortar keeps its colour, masked by
// its alpha, and the glass is blended). Kit's material set's are Kit's
// (register_voxels), and the builders' theirs ([KIT] stage 4g); a builder
// places any of them, "air" a dig
static const char *OWN_VOXELS[] = {"glass", "brick"};
static const char *OWN_MATERIALS = R"({
	"workbench/glass": {"texture": "main/glass.png", "kind": "glass", "tint": [
		{"color": "#c4e4ee", "name": "clear"},
		{"color": "#f9801d", "name": "orange"},
		{"color": "#c74ebd", "name": "magenta"},
		{"color": "#3ab3da", "name": "light blue"},
		{"color": "#fed83d", "name": "yellow"},
		{"color": "#80c71f", "name": "lime"},
		{"color": "#f38baa", "name": "pink"},
		{"color": "#474f52", "name": "grey"},
		{"color": "#9d9d97", "name": "light grey"},
		{"color": "#169c9c", "name": "cyan"},
		{"color": "#8932b8", "name": "purple"},
		{"color": "#3c44aa", "name": "blue"},
		{"color": "#835432", "name": "brown"},
		{"color": "#5e7c16", "name": "green"},
		{"color": "#b02e26", "name": "red"},
		{"color": "#1d1d21", "name": "black"}]},
	"workbench/brick": {"texture": "main/brick.png", "tint": [
		{"color": "#a03c2d", "name": "clay red"},
		{"color": "#9f7f4c", "name": "yellow"},
		{"color": "#472e28", "name": "dark"},
		{"color": "#b2aea8", "name": "white-washed"},
		{"color": "#613f33", "name": "brown"},
		{"color": "#985933", "name": "orange"}]}
})";

struct Module: public interface::Module
{
	interface::Server *m_server;
	main_context::SceneReference m_scene = nullptr;
	// [KIT_SCENES] The composition's scenes by name ("world" m_scene; the
	// rest made as Kit asks), and the one each peer is in
	sm_<ss_, main_context::SceneReference> m_scenes;
	sm_<size_t, ss_> m_peer_scene;
	storage::Save *m_save = nullptr;
	ss_ m_project; // m_save's name
	sm_<size_t, ss_> m_names; // peer -> the name Kit knows them by
	// peer -> how many times the server has put them: a position the
	// client sent before it heard of the last is not taken (a teleport
	// would bounce back for a packet's time otherwise)
	// peer -> where Kit has them
	sm_<size_t, std::array<double, 3>> m_pos;
	// Peers logging in before they see Manage, peers shown Manage, peers
	// in the project (its client run)
	std::set<size_t> m_joining, m_waiting, m_in;
	// [WORKBENCH_SWITCH_PROJECT] A switch or a close under way: this
	// instance is reloaded, and takes its scenes down as it goes
	bool m_switching = false;
	// [KIT_GAME_NOT_HOSTED] Why the last game did not load (this instance
	// is the reload into no game): said to an admin over Manage
	ss_ m_failed;

	Module(interface::Server *server):
		interface::Module(MODULE), m_server(server)
	{}

	// [WORKBENCH_SWITCH_PROJECT] Kit is unloaded by now (it was asked
	// first), so nothing ticks on the scenes or writes to the save: each
	// scene's voxels saved and its instances gone (a heightmap's map saved
	// as it goes), then the saves closed; the generators went at
	// on_unload()
	~Module()
	{
		if(!m_switching)
			return;
		for(auto &s : m_scenes){
			main_context::SceneReference ref = s.second;
			heightmap::access(m_server, [&](heightmap::Interface *i){
				i->delete_instance(ref);
			});
			voxel_objects::access(m_server, [&](voxel_objects::Interface *i){
				if(i->get_instance(ref))
					i->delete_instance(ref);
			});
			voxelworld::access(m_server, [&](voxelworld::Interface *i){
				voxelworld::Instance *w = i->get_instance(ref);
				if(!w)
					return;
				w->commit();
				w->save();
				w->set_save(nullptr, "");
				i->delete_instance(ref);
			});
			main_context::access(m_server, [&](main_context::Interface *i){
				i->delete_scene(ref);
			});
		}
		storage::access(m_server, [&](storage::Interface *i){
			if(m_save)
				i->close(m_save);
			if(m_own)
				i->close(m_own);
		});
		log_i(MODULE, "workbench: the project \"%s\" closed for the switch",
				cs(m_project));
	}

	// The generators are Kit's (its code): gone while Kit is loaded, at
	// the reload's core:unload (Kit's comes first, so its rows are saved)
	void on_unload()
	{
		if(!m_switching)
			return;
		for(auto &s : m_scenes)
			worldgen::access(m_server, [&](worldgen::Interface *i){
				if(i->get_instance(s.second))
					i->delete_instance(s.second);
			});
	}

	void init()
	{
		sub(m_server, "core:start", &Module::on_start);
		sub(m_server, "core:continue", &Module::on_continue);
		sub(m_server, "core:unload", &Module::on_unload);
		sub(m_server, "world_menu:close", &Module::on_project_close);
		sub(m_server, "network:packet_received/main:projects",
				&Module::on_projects);
		sub(m_server, "client_file:files_transmitted", &Module::on_files);
		sub(m_server, "network:packet_received/main:build", &Module::on_build);
		sub(m_server, "network:client_disconnected", &Module::on_left);
		sub(m_server, "accounts:login", &Module::on_login);
		sub(m_server, "kit:spawn_player", &Module::on_spawn);
		sub(m_server, "kit:change_scene", &Module::on_change_scene);
		sub(m_server, "world_menu:play", &Module::on_project_play);
		sub(m_server, "main:agent_play", &Module::on_agent_play);
		sub(m_server, "world_menu:copy", &Module::on_project_copy);
		// [KIT_SERVER_PUBLISH] a template an admin installed through the
		// server: in Start from
		sub(m_server, "kit:templates_changed", &Module::configure_menu);
		sub(m_server, "network:packet_received/main:template_reset",
				&Module::on_template_reset);
	}

	void on_start()
	{
		main_context::access(m_server, [&](main_context::Interface *imc){
			m_scene = imc->create_scene();
		});
		// None in the web client's own server (accounts is native): the
		// one project, "world"
		if(!m_server->has_module("world_menu")){
			start_project("world", true);
			return;
		}
		// [KIT_INVITE_LINK] the menu's "Invite friends..."
		accounts::access(m_server, [&](accounts::Interface *a){
			a->set_invite_links(true);
			a->set_resume(true);
		});
		configure_menu();
		no_game();
		const char *env = getenv("BUILDAT_WORKBENCH_PROJECT");
		if(env && env[0]){
			// [KIT_API1_CORPUS] BUILDAT_WORKBENCH_FROM=<a template's or an
			// export's .zip, readable by the server>: the project, not there
			// yet, made of it as New's From a file... makes one.
			// BUILDAT_WORKBENCH_PLAY (set, maybe empty): once it is hosted,
			// a new round (Stop if Running, then Play, by "app"), and to
			// each "<entity> <input> [<JSON value>]" of it (";" between)
			// that input by app. Never set but by a check
			const char *from = getenv("BUILDAT_WORKBENCH_FROM");
			bool ok = false;
			if(from && from[0]){
				std::ifstream f(from, std::ios::binary);
				std::stringstream data;
				data<<f.rdbuf();
				storage::access(m_server, [&](storage::Interface *i){
					if(storage::Save *s = i->create(env))
						i->close(s);
				});
				const ss_ why = f ? unpack_import(env, data.str()) : "not read";
				if(!why.empty())
					log_w(MODULE, "workbench: %s: %s", from, cs(why));
				else
					ok = start_project(env, false, true, "file");
			} else if(const char *tm = getenv("BUILDAT_WORKBENCH_TEMPLATE")){
				// [KIT_TEMPLATE_RESET] made from that template (Start from's
				// value) when it is not there yet. Never set but by a check
				bool made = false;
				storage::access(m_server, [&](storage::Interface *i){
					storage::Save *s = i->open(env);
					if(!s && (s = i->create(env))){
						s->store("world_menu")->set("template", tm);
						made = true;
					}
					if(s)
						i->close(s);
				});
				ok = start_project(env, false, made, made ? tm : "");
			} else
				ok = start_project(env, true);
			if(!ok){
				m_server->shutdown(1, "workbench: no project");
				return;
			}
			const char *play = getenv("BUILDAT_WORKBENCH_PLAY");
			if(play)
				kit::access(m_server, [&](kit::Interface *k){
					if(k->running())
						k->set_running(false, "app");
					k->set_running(true, "app");
					std::stringstream all(play);
					ss_ one;
					while(std::getline(all, one, ';')){
						std::istringstream in(one);
						uint64_t id = 0;
						ss_ input, value;
						if(!(in>>id>>input))
							continue;
						std::getline(in>>std::ws, value);
						log_i(MODULE, "workbench: to entity %llu: %s %s",
								(unsigned long long)id, cs(input), cs(value));
						k->input(id, input, value);
					}
				});
			return;
		}
		const ss_ u = m_server->get_config().get<ss_>("untrusted_launch");
		bool refused = false;
		const ss_ save = interface::launch_param(u, "save", &refused);
		if(refused)
			log_w(MODULE, "workbench: the launch's save refused");
		// (one that did not load: the reload into no game is under way)
		if(!save.empty() && (start_project(save, false) || m_switching))
			return;
		const ss_ menu = interface::launch_param(u, "menu");
		const ss_ want = interface::launch_param(u, "project");
		world_menu::access(m_server, [&](world_menu::Interface *i){
			if(menu == "new")
				i->open_new();
			else if(menu == "board")
				i->open_quick();
			else if(!want.empty())
				i->select(want);
		});
		// No launcher: the project that ran last. [KIT_WORKBENCH_WEB_LOCAL]
		// In the page too (its launch is launcher=1): a reload goes on
		// where it was, and a switch is a reload there (index.html)
#ifdef BUILDAT_WEB_MODULE
		const bool again = menu.empty();
#else
		const bool again = u.empty();
#endif
		ss_ last;
		if(again && server_store() &&
				server_store()->get("running", last) && !last.empty() &&
				!start_project(last, false) && !m_switching)
			log_w(MODULE, "workbench: the project %s that ran last is gone",
					cs(last));
	}

	// [KIT_TEMPLATES] What New starts from, New's "Start from": Empty, ours
	// (templates/ beside this module: there with no Aitta) and then what is
	// installed (<user>/installed/<fp>/<name>/<newest version>, its manifest
	// and files checked as the install did, for a directory is a directory).
	// By the choice's value, its directory
	sm_<ss_, ss_> m_templates;
	// [KIT_BOARD_START] Of them, those played at once, their meta.json's
	// "board_game": the line under the title on the quick page
	std::set<ss_> m_board_games;
	// [KIT_AGENT_OPEN_GAME] The same choices for new_game (no file), read on
	// Kit's thread
	std::mutex m_offered_mutex;
	sv_<ss_> m_offered;
	void configure_menu()
	{
		std::vector<world_menu::Quick> quick;
		m_board_games.clear();
		world_menu::Field f{"template", "Start from", "", "", false};
		f.choices.push_back({"empty", "Empty"});
		f.notes["empty"] = "Ground to build on and nothing else.";
		m_templates.clear();
		auto add = [&](const ss_ &value, const ss_ &dir, const ss_ &who){
			json::json_error_t e;
			const json::Value m = json::load_file((dir+"/meta.json").c_str(), &e);
			if(interface::aitta::kind_of(m) != "template")
				return;
			ss_ why = interface::aitta::check_manifest(m);
			if(why.empty())
				why = interface::aitta::template_refusal(dir);
			if(!why.empty()){
				log_w(MODULE, "workbench: the template in %s: %s%s", cs(dir),
						cs(why), cs(interface::aitta::made_with(m)));
				return;
			}
			const ss_ title = m.get("title").as_string();
			f.choices.push_back({value, who == "" ? title :
					title+" ("+m.get("author").as_string()+who+")"});
			f.notes[value] = json::jstr(m, "description");
			m_templates[value] = dir;
			const ss_ line = json::jstr(m, "board_game");
			if(line.empty())
				return;
			m_board_games.insert(value);
			if(who.empty())
				quick.push_back({title, line, "main/board_"+value+".png",
						{{"template", value}}});
		};
		namespace fs = interface::fs;
		const ss_ ours = m_server->get_module_path(MODULE)+"/../templates";
		for(const auto &n : fs::list_directory(ours))
			if(n.is_directory)
				add(n.name, ours+"/"+n.name, "");
		const ss_ user = m_server->get_config().get<ss_>("user_path");
		const ss_ in = user+"/installed";
		for(const auto &k : fs::list_directory(in)){
			if(!k.is_directory || !interface::aitta::fingerprint_ok(k.name))
				continue;
			for(const auto &n : fs::list_directory(in+"/"+k.name)){
				ss_ best;
				for(const auto &v : fs::list_directory(in+"/"+k.name+"/"+n.name))
					if(v.is_directory && (best.empty() ||
							interface::aitta::version_less(best, v.name)))
						best = v.name;
				if(!best.empty())
					add(k.name+"/"+n.name, in+"/"+k.name+"/"+n.name+"/"+best,
							interface::aitta::installed_vouch(user, k.name).empty() ?
							", installed, unverified" : ", installed");
			}
		}
		{
			std::lock_guard<std::mutex> lock(m_offered_mutex);
			m_offered.clear();
			for(const auto &c : f.choices)
				m_offered.push_back(c.first);
		}
		// [KIT_PROJECT_EXPORT] a template's or an export's zip, picked
		f.choices.push_back({"file", "From a file..."});
		f.notes["file"] = "A template or an exported game (a .zip file), "
				"chosen when you press Create.";
		f.files["file"] = ".zip";
		std::sort(quick.begin(), quick.end(), [](const world_menu::Quick &a,
				const world_menu::Quick &b){ return a.title < b.title; });
		world_menu::access(m_server, [&](world_menu::Interface *i){
			i->configure({"Workbench", {f}, "game", true, "Make a board game",
					quick});
		});
	}

	// The save "_workbench" (the server's own, no project): store "server",
	// "running" the project that ran last
	storage::Save *m_own = nullptr;
	storage::Store* server_store()
	{
		if(!m_own)
			storage::access(m_server, [&](storage::Interface *i){
				m_own = i->open("_workbench");
				if(!m_own)
					m_own = i->create("_workbench");
			});
		return m_own ? m_own->store("server") : nullptr;
	}

	// A project picked or made in Manage; one that does not start is
	// Manage again
	void on_project_play(const world_menu::Play &event)
	{
		auto t = event.options.find("template");
		const ss_ from = t == event.options.end() ? "" : t->second;
		// [WORKBENCH_SWITCH_PROJECT] Picked over a running project
		if(m_save && (m_switching || !picker(event.peer) ||
				event.name == m_project)){
			log_w(MODULE, "workbench: a switch to \"%s\" by %s refused",
					cs(event.name), cs(m_names[event.peer]));
			return;
		}
		// [KIT_PROJECT_EXPORT] From a file: unpacked into the new project
		// and checked before anything opens it; refused, the project goes
		if(event.created && from == "file"){
			const ss_ why = unpack_import(event.name, event.file);
			if(!why.empty()){
				storage::access(m_server, [&](storage::Interface *i){
					i->remove(event.name);
				});
				log_w(MODULE, "workbench: the project \"%s\" from a file "
						"refused: %s", cs(event.name), cs(why));
				world_menu::access(m_server, [&](world_menu::Interface *i){
					i->tell(event.peer, "Not made from the file: "+why);
				});
				return;
			}
		}
		if(!go_to(m_names[event.peer], event, from) && !m_switching)
			world_menu::access(m_server, [&](world_menu::Interface *i){
				i->show(event.peer);
				i->tell(event.peer, m_failed);
			});
	}

	// Into the picked project, over the running one if there is one; false:
	// not started
	bool go_to(const ss_ &by, const world_menu::Play &p, const ss_ &from)
	{
		if(!m_save)
			return start_project(p.name, false, p.created, from);
		reload_for(by+" switches the project to "+p.name, "play\n"+p.name+
				"\n"+(p.created ? "1" : "0")+"\n"+from,
				"The server is switching to the game "+p.name,
				"The host is opening another game");
		return true;
	}

	// [KIT_AGENT_OPEN_GAME] projects_op()'s "open" and "new", the options
	// "by", "template" and "over", the game that ran then (a person's Play
	// or Close since goes before it)
	void on_agent_play(const world_menu::Play &event)
	{
		auto o = event.options;
		if(m_switching || o["over"] != (m_save ? m_project : ss_())){
			log_w(MODULE, "workbench: a switch to \"%s\" by %s dropped: "
					"another went before it", cs(event.name), cs(o["by"]));
			if(event.created)
				storage::access(m_server, [&](storage::Interface *i){
					i->remove(event.name);
				});
			return;
		}
		log_i(MODULE, "workbench: %s opens \"%s\"", cs(o["by"]),
				cs(event.name));
		go_to(o["by"], event, o["template"]);
	}

	// The game there called `name`, else one whose name differs only in
	// case (a file system may hold the two for one, Windows' and macOS'),
	// or ""
	// simplified: ASCII's case; the rest (Ä, ä) such a file system finds by
	// itself, a directory or a save there already
	ss_ same_name(storage::Interface *i, const ss_ &name)
	{
		auto low = [](ss_ s){
			for(char &c : s)
				if(c >= 'A' && c <= 'Z')
					c += 'a' - 'A';
			return s;
		};
		ss_ like;
		for(const storage::SaveInfo &info : i->list_unsized()){
			if(info.name == name)
				return name;
			if(low(info.name) == low(name))
				like = info.name;
		}
		return like;
	}

	static ss_ taken(const ss_ &name, const ss_ &by)
	{
		return "the name "+name+" is taken"+(by == name ? ss_() : " (by "+by+
				": names that differ only in case are one here)");
	}

	// [KIT_PROJECT_EXPORT] New's From a file...: the file unpacked into the
	// new project's <save>/import and checked as a template's install is
	// (its manifest and kind, aitta's template_refusal(): the sizes, regular
	// files, types and the caps of an export's files); its first start takes
	// it as its template (start_project()) and removes it. "" or why not
	ss_ unpack_import(const ss_ &name, const ss_ &file)
	{
		namespace fs = interface::fs;
		ss_ dir;
		storage::access(m_server, [&](storage::Interface *i){
			storage::Save *s = i->open(name);
			if(s){
				dir = s->path();
				i->close(s);
			}
		});
		if(dir.empty())
			return "there is no game "+name;
		const ss_ zip = dir+"/import.zip", to = dir+"/import";
		ss_ why;
		if(file.empty() || !fs::write_file(zip, file) ||
				!fs::create_directories(to))
			why = "not written into "+dir;
		try {
			if(why.empty()){
				interface::zip_extract(zip, to, 128 << 20);
				for(const ss_ &n : interface::aitta::dotted_root_names(zip))
					fs::remove_all(to+"/"+n);
			}
		} catch(std::exception &e){
			why = ss_("not a zip file it can read: ")+e.what();
		}
		json::json_error_t e;
		const json::Value m = why.empty() ?
				json::load_file((to+"/meta.json").c_str(), &e) : json::Value();
		if(why.empty())
			why = interface::aitta::check_manifest(m);
		if(why.empty() && interface::aitta::kind_of(m) != "template")
			why = "not a template: its meta.json names another kind";
		if(why.empty())
			why = interface::aitta::template_refusal(to);
		// [ALPHA_KIT_PACKAGES_PUBLIC] the version that made it, when another
		if(!why.empty() && m.is_object())
			why += interface::aitta::made_with(m);
		fs::remove_all(zip);
		if(!why.empty())
			fs::remove_all(to);
		else
			log_i(MODULE, "workbench: the project \"%s\" from a file (%zu "
					"bytes, \"%s\")", cs(name), file.size(),
					cs(json::jstr(m, "title")));
		return why;
	}

	// [KIT_PROJECT_EXPORT] Manage's Copy...: done and said over the menu
	void on_project_copy(const world_menu::Copy &event)
	{
		ss_ why = m_switching || !picker(event.peer) ? "a switch is under way, "
				"or you are not an admin" : "";
		const bool ok = why.empty() && copy_project(event.name, event.to, why);
		world_menu::access(m_server, [&](world_menu::Interface *i){
			if(ok)
				i->select(event.to);
			i->tell(event.peer, ok ? "Copied "+event.name+" as "+event.to :
					"Not copied: "+why);
		});
	}

	// A project copied whole as `to`: its save's database (VACUUM INTO),
	// the running one's voxels saved first. Kit's rows (a running one's
	// round and kept state too), the heightmap and the options go with it
	bool copy_project(const ss_ &name, const ss_ &to, ss_ &why)
	{
		if(m_save && name == m_project)
			for(auto &sc : m_scenes)
				voxelworld::access(m_server, sc.second,
						[&](voxelworld::Instance *w){
					w->commit();
					w->save();
				});
		storage::access(m_server, [&](storage::Interface *i){
			if(!i->valid_name(name) || name[0] == '_' || !i->valid_name(to) ||
					to[0] == '_'){
				why = "a game's name must be a valid directory name, not "
						"starting with _";
				return;
			}
			const ss_ by = same_name(i, to);
			if(!by.empty()){
				why = taken(to, by);
				return;
			}
			storage::Save *s = m_save && name == m_project ? m_save :
					i->open(name);
			if(!s){
				why = "there is no game "+name;
				return;
			}
			const ss_ from = s->path(), dir = from.substr(0,
					from.rfind('/'))+"/"+to;
			// (only a directory made here is removed again)
			if(interface::fs::path_exists(dir))
				why = "the name "+to+" is taken";
			else {
				why = !interface::fs::create_directories(dir) ? "cannot create "+
						dir : s->copy_to(dir+"/save.sqlite");
				if(!why.empty())
					interface::fs::remove_all(dir);
			}
			if(s != m_save)
				i->close(s);
		});
		if(why.empty())
			log_i(MODULE, "workbench: the project \"%s\" copied as \"%s\"",
					cs(name), cs(to));
		else
			log_w(MODULE, "workbench: a copy of \"%s\" as \"%s\" refused: %s",
					cs(name), cs(to), cs(why));
		return why.empty();
	}

	// [KIT_PROJECT_EXPORT] Kit's Host::projects, the agents' (an admin's),
	// on Kit's thread: never while start_project() sets m_save, m_project
	// and m_scenes (Interface::switching())
	bool projects_op(const ss_ &op, const json::Value &a, json::Value &out,
			ss_ &why)
	{
		const ss_ name = json::jstr(a, "name"), to = json::jstr(a, "to");
		if(op == "open" || op == "new")
			return agent_open(op == "new", name, json::jstr(a, "template"),
					json::jstr(a, "by"), out, why);
		if(op == "list"){
			out = json::array();
			storage::access(m_server, [&](storage::Interface *i){
				for(const storage::SaveInfo &info : i->list()){
					if(!i->valid_name(info.name) || info.name[0] == '_')
						continue;
					json::Value o = json::object();
					o.set("name", info.name);
					o.set("bytes", (int64_t)info.bytes);
					o.set("running", m_save && info.name == m_project);
					out.append(o);
				}
			});
			return true;
		}
		if(op == "copy"){
			if(!copy_project(name, to, why))
				return false;
			out = json::Value("Copied "+name+" as "+to);
			return true;
		}
		if(op != "rename"){
			why = "no such op";
			return false;
		}
		if(m_save && name == m_project){
			why = "the running game cannot be renamed";
			return false;
		}
		bool ok = false;
		storage::access(m_server, [&](storage::Interface *i){
			ok = i->valid_name(name) && i->valid_name(to) && name[0] != '_' &&
					to[0] != '_' && i->rename(name, to);
		});
		if(!ok){
			why = "not renamed: there is no game "+name+", or the name "+to+
					" is taken or empty";
			return false;
		}
		log_i(MODULE, "workbench: the project \"%s\" renamed \"%s\"",
				cs(name), cs(to));
		out = json::Value("Renamed "+name+" to "+to);
		return true;
	}

	std::function<bool(const ss_&, const json::Value&, json::Value&, ss_&)>
			agent_projects()
	{
		return [this](const ss_ &op, const json::Value &a, json::Value &out,
				ss_ &why){
			return projects_op(op, a, out, why);
		};
	}

	// [KIT_AGENT_OPEN_GAME] An agent's Play or Create, on Kit's thread: what
	// can be refused is refused here, a new one's save made as Create makes
	// it; the rest is on_agent_play()'s
	bool agent_open(bool make, const ss_ &name, ss_ from, const ss_ &by,
			json::Value &out, ss_ &why)
	{
		if(from.empty())
			from = "empty";
		if(m_switching){
			why = "the server is switching games already";
		} else if(!make && m_save && name == m_project){
			why = name+" is the running game already";
		} else if(make){
			std::lock_guard<std::mutex> lock(m_offered_mutex);
			ss_ all;
			bool found = false;
			for(const ss_ &t : m_offered){
				found = found || t == from;
				all += (all.empty() ? "" : ", ")+t;
			}
			if(!found)
				why = "there is no template "+from.substr(0, 100)+" (there are: "+
						all+")";
		}
		if(!why.empty())
			return false;
		storage::access(m_server, [&](storage::Interface *i){
			if(!i->valid_name(name) || name[0] == '_'){
				why = "a game's name must be a valid directory name, not "
						"starting with _";
				return;
			}
			const ss_ by = same_name(i, name);
			if(make && !by.empty())
				why = taken(name, by);
			else if(!make && by != name)
				why = "there is no game "+name+(by.empty() ? ss_() : ", but "+by)+
						" (list_games has them)";
			else if(make && i->room_bytes() <= 0)
				why = "the server's disk limit ("+itos(i->limit_bytes() /
						1000000)+" MB) is full: delete a game first";
			if(!why.empty())
				return;
			// One opened is tried here, before anybody is sent off for it.
			// (A full disk throws, and what is no save, or a newer Buildat's)
			storage::Save *s = nullptr;
			bool made = make;
			try {
				s = make ? i->create(name) : i->open(name);
				if(!s)
					why = make ? "the name "+name+" is taken" : name+" does not "
							"open: it was made with another release of this app";
				else if(make)
					s->store("world_menu")->set("template", from);
				made = made && s;
			} catch(std::exception &e){
				why = name+(make ? " could not be made: " : " does not open: ")+
						e.what();
			}
			if(s)
				i->close(s);
			// Only what this call made: create() gives none where one is
			if(made && !why.empty())
				i->remove(name);
		});
		if(!why.empty())
			return false;
		m_server->emit_event("main:agent_play", new world_menu::Play(0, name,
				make, {{"by", by}, {"template", make ? from : ss_()},
				{"over", m_save ? m_project : ss_()}}));
		out = json::Value((make ? "Made " : "Opening ")+name+(make ? ", and the "
				"server opens it" : ss_())+" now, which takes some seconds. Next, "
				"get_state: it waits for the game, and its save is then "+name);
		return true;
	}

	// [WORKBENCH_SWITCH_PROJECT] world_menu's picker
	bool picker(size_t peer)
	{
		bool ok = false;
		world_menu::access(m_server, [&](world_menu::Interface *i){
			ok = i->is_picker(peer);
		});
		return ok;
	}

	// Games...: Manage over the running project, to the picker only
	void on_projects(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		if(!m_save || m_switching || !m_in.count(peer) || !picker(peer)){
			log_w(MODULE, "workbench: %s's Projects... refused: not an "
					"admin", cs(m_names[peer]));
			return;
		}
		configure_menu();
		send_template(peer, false);
		world_menu::access(m_server, [&](world_menu::Interface *i){
			i->show_running(peer, m_project);
		});
	}

	// ---- [KIT_TEMPLATE_RESET] (the header's)

	// The running game's template: its value in Start from, "" for none
	// installed (or none at all)
	ss_ game_template(ss_ *dir = nullptr)
	{
		ss_ from;
		if(!m_save || !m_save->store("world_menu")->get("template", from))
			return "";
		auto it = m_templates.find(from);
		if(it == m_templates.end())
			return "";
		if(dir)
			*dir = it->second;
		return from;
	}

	static ss_ read_all(const ss_ &path)
	{
		std::ifstream f(path, std::ios::binary);
		return ss_((std::istreambuf_iterator<char>(f)),
				std::istreambuf_iterator<char>());
	}

	// A template's files hashed: each one's path, size and bytes, in order
	static ss_ tree_hash(const ss_ &dir)
	{
		ss_ all;
		std::function<void(const ss_&)> add = [&](const ss_ &rel){
			auto list = interface::fs::list_directory(dir+rel);
			std::sort(list.begin(), list.end(), [](const interface::fs::Node &a,
					const interface::fs::Node &b){ return a.name < b.name; });
			for(const auto &n : list){
				if(n.name == "." || n.name == "..")
					continue;
				if(n.is_directory){
					add(rel+"/"+n.name);
					continue;
				}
				const ss_ data = read_all(dir+rel+"/"+n.name);
				all += rel+"/"+n.name+'\0'+itos(data.size())+'\0'+data;
			}
		};
		add("");
		return interface::sha256::hex(interface::sha256::calculate(all));
	}

	// A template's types as Kit's import_local_types() reads them:
	// local/<name> -> its server part and client part
	static sm_<ss_, std::pair<ss_, ss_>> template_types(const ss_ &dir)
	{
		sm_<ss_, std::pair<ss_, ss_>> out;
		for(const auto &n : interface::fs::list_directory(dir+"/types")){
			const size_t dot = n.name.find('.');
			if(n.is_directory || dot == ss_::npos || n.name.substr(dot) != ".lua")
				continue;
			const ss_ stem = n.name.substr(0, dot);
			out["local/"+stem] = {read_all(dir+"/types/"+n.name),
					read_all(dir+"/types/"+stem+".client.lua")};
		}
		return out;
	}

	// {title, hash (the installed template's), changed (not the game's),
	// edited: [the template's types a builder changed here, by name]};
	// null for a game with no template installed
	json::Value template_state()
	{
		ss_ dir;
		if(game_template(&dir).empty())
			return json::null();
		const ss_ hash = tree_hash(dir);
		storage::Store *ws = m_save->store("workbench"),
				*ks = m_save->store("kit");
		json::Value edited = json::array();
		bool differ = false;
		for(const auto &t : template_types(dir)){
			ss_ row;
			const json::Value r = ks->get("type:"+t.first, row) ?
					json::load_string(row.c_str()) : json::Value();
			const bool same = r.is_object() &&
					json::jstr(r, "source") == t.second.first &&
					json::jstr(r, "client") == t.second.second;
			differ = differ || !same;
			if(!same && r.is_object() && json::jstr(r, "by") != "the template")
				edited.append(t.first.substr(6));
		}
		ss_ had;
		ws->get("template_hash", had);
		// A game from before the record: up to date where its types are
		// the template's. simplified: its composition is not compared (Kit
		// rewrites it); a later change of the template is told
		if(had.empty() && !differ){
			ws->set("template_hash", hash);
			had = hash;
		}
		json::json_error_t e;
		json::Value o = json::object();
		o.set("title", json::jstr(json::load_file((dir+"/meta.json").c_str(),
				&e), "title"));
		o.set("hash", hash);
		o.set("changed", had != hash);
		o.set("edited", edited);
		return o;
	}

	// The last reset's result, said to each builder coming in after it
	ss_ m_reset_said;
	std::set<ss_> m_reset_told;

	// To a builder: the template's state; `notice` as the game opens
	void send_template(size_t peer, bool notice)
	{
		bool can = false;
		kit::access(m_server, [&](kit::Interface *k){
			can = k->can_edit(peer);
		});
		if(!can || !m_save)
			return;
		json::Value o = template_state();
		const bool said = !m_reset_said.empty() &&
				m_reset_told.insert(m_names[peer]).second;
		if(o.is_null() && !said)
			return;
		if(o.is_null())
			o = json::object();
		ss_ seen;
		m_save->store("workbench")->get("template_seen/"+m_names[peer], seen);
		// [KIT_BOARD_START] the client's next steps
		ss_ from;
		m_save->store("world_menu")->get("template", from);
		o.set("board_game", m_board_games.count(from) != 0);
		ss_ made;
		m_save->store("workbench")->get("made", made);
		o.set("made", made);
		o.set("notice", notice && o.get("changed").is_true() &&
				seen != json::jstr(o, "hash"));
		if(said)
			o.set("said", m_reset_said);
		log_i(MODULE, "workbench: to %s, the template: %s", cs(m_names[peer]),
				cs(o.stringify()));
		network::send(m_server, peer, "main:template", o.stringify());
	}

	// "types", "game" or "later <hash>" (Not now) from a builder
	void on_template_reset(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		bool can = false;
		if(m_save && !m_switching && m_in.count(peer))
			kit::access(m_server, [&](kit::Interface *k){
				can = k->can_edit(peer);
			});
		const ss_ from = can ? game_template() : "";
		const ss_ &d = packet.data;
		if(from.empty() || (d != "types" && d != "game" &&
				d.compare(0, 6, "later ") != 0)){
			log_w(MODULE, "workbench: a template reset by %s refused: not a "
					"builder in a game from an installed template",
					cs(m_names[peer]));
			return;
		}
		if(d[0] == 'l'){
			m_save->store("workbench")->set("template_seen/"+m_names[peer],
					d.substr(6, 64));
			log_i(MODULE, "workbench: %s: not now (the template %s)",
					cs(m_names[peer]), cs(from));
			return;
		}
		reload_for(m_names[peer]+" resets the "+d+" of "+m_project+
				" to the template "+from, "reset_"+d+"\n"+m_project+"\n0\n"+from,
				"The game "+m_project+" is being reset to its template");
	}

	// The reload's: the backup, then the reset and the game started; false
	// as start_project(). No backup, no reset (the game starts as it was)
	bool reset_project(const ss_ &how, const ss_ &name, const ss_ &from)
	{
		const bool game = how == "reset_game";
		auto t = m_templates.find(from);
		ss_ entry;
		if(t != m_templates.end())
			storage::access(m_server, [&](storage::Interface *i){
				entry = i->trash_copy(name);
			});
		if(entry.empty()){
			m_reset_said = t == m_templates.end() ? "Not reset: the template "
					"is no longer installed" : "Not reset: the backup copy into "
					"the trash failed (the server's log says why)";
			log_w(MODULE, "workbench: %s: %s", cs(name), cs(m_reset_said));
			return start_project(name, false);
		}
		json::json_error_t e;
		m_reset_said = ss_(game ? "The game" : "The types")+" reset to the "
				"template "+json::jstr(json::load_file((t->second+"/meta.json").
				c_str(), &e), "title")+". The game as it was is in the trash as "+
				entry+".";
		log_i(MODULE, "workbench: %s: %s", cs(name), cs(m_reset_said));
		if(!game)
			return start_project(name, false, false, from, true);
		// Made again, its options (Start from) kept
		storage::access(m_server, [&](storage::Interface *i){
			sm_<ss_, ss_> options;
			if(storage::Save *s = i->open(name)){
				storage::Store *o = s->store("world_menu");
				for(const ss_ &k : o->list(""))
					o->get(k, options[k]);
				i->close(s);
			}
			i->remove(name);
			if(storage::Save *s = i->create(name)){
				for(const auto &kv : options)
					s->store("world_menu")->set(kv.first, kv.second);
				i->close(s);
			}
		});
		return start_project(name, false, true, from);
	}

	// Tells a peer in the project whether they have Games...
	void send_picker(size_t peer)
	{
		if(m_server->has_module("world_menu"))
			network::send(m_server, peer, "main:picker", picker(peer) ? "1" :
					"");
	}

	void on_project_close(const world_menu::Close &event)
	{
		if(!m_save || m_switching || !picker(event.peer)){
			log_w(MODULE, "workbench: a close by %s refused",
					cs(m_names[event.peer]));
			return;
		}
		reload_for(m_names[event.peer]+" closes the project "+m_project,
				"close", "The game "+m_project+" was closed");
	}

	// skeldat's reload_for: Kit's rows saved at its core:unload, this
	// instance's scenes at its destruction (~Module), the next instance
	// told what to start (on_continue). to_guests: the goodbye of those who
	// came by the invite link, where the other names a game they are not let
	// into ([TAB_HOST])
	void reload_for(const ss_ &line, const ss_ &data, const ss_ &goodbye,
			const ss_ &to_guests = "")
	{
		log_i(MODULE, "workbench: %s", cs(line));
		kit::access(m_server, [&](kit::Interface *k){
			m_switching = true;
			k->switching();
		});
		m_server->tmp_store_data("workbench:switch", data);
		auto bye = [&](accounts::Interface *a){
			network::access(m_server, [&](network::Interface *i){
				for(network::PeerInfo::Id p : i->list_peers()){
					i->send(p, "network:goodbye", "1"+(!to_guests.empty() &&
							a && a->is_guest(p) ? to_guests : goodbye));
					i->disconnect(p);
				}
			});
		};
		if(m_server->has_module("accounts"))
			accounts::access(m_server, bye);
		else
			bye(nullptr);
		m_server->reload_module("kit");
		m_server->reload_module(MODULE);
	}

	// The new instance: the switch's project, or none after a close.
	// simplified: a reload of this module alone (a source edit's, -R) has
	// no data and starts nothing: Kit still has the old instance's
	// scenes; a restart is the way
	void on_continue()
	{
		const ss_ sw = m_server->tmp_restore_data("workbench:switch");
		if(sw.empty()){
			log_w(MODULE, "workbench: reloaded alone: restart the server");
			return;
		}
		// [REJOIN_FAST_CLICK] skeldat's: a client back before the reload
		// tells again when its files are in, to this instance
		network::access(m_server, [&](network::Interface *i){
			for(network::PeerInfo::Id p : i->list_peers())
				i->send(p, "core:tell_after_all_files_transferred", "");
		});
		std::istringstream ss(sw);
		ss_ how, name, created, from;
		std::getline(ss, how);
		std::getline(ss, name);
		std::getline(ss, created);
		std::getline(ss, from);
		main_context::access(m_server, [&](main_context::Interface *imc){
			m_scene = imc->create_scene();
		});
		configure_menu();
		world_menu::access(m_server, [&](world_menu::Interface *i){
			i->set_running(false);
		});
		if(how == "play" && start_project(name, false, created == "1", from)){
			log_i(MODULE, "workbench: switched to \"%s\"", cs(name));
			return;
		}
		// [KIT_TEMPLATE_RESET]
		if(how.compare(0, 6, "reset_") == 0 && reset_project(how, name, from)){
			log_i(MODULE, "workbench: \"%s\" %s done", cs(name), cs(how));
			return;
		}
		// The switch's game did not load: this instance is reloaded again
		if(m_switching)
			return;
		// [KIT_GAME_NOT_HOSTED] (not_loaded()'s) the game that did not
		// load, said to an admin over Manage. One New, a template or a file
		// made just now goes; one from before stays the one that ran last
		if(how == "failed"){
			// "failed", the game, "1" when made just now, then why (from
			// the fourth line on)
			ss_ rest((std::istreambuf_iterator<char>(ss)),
					std::istreambuf_iterator<char>());
			m_failed = "The game "+name+" did not load: "+from+
					(rest.empty() ? "" : "\n"+rest);
		}
		no_game();
		if(how == "failed"){
			log_i(MODULE, "workbench: no game is loaded: %s", cs(m_failed));
			if(created != "1")
				return;
			storage::access(m_server, [&](storage::Interface *i){
				i->remove(name);
			});
		}
		log_i(MODULE, "workbench: no project runs: Manage");
		if(server_store())
			server_store()->remove("running");
	}

	// A scene's voxels: Kit's World's region, loaded only where Kit's load
	// points say, Kit's format, Workbench's voxels and Kit's -- the same in
	// every scene, in the same order ([KIT_SCENES]: one registry file
	// serves them all) -- and its save
	void setup_scene(main_context::SceneReference scene, const ss_ &save_name,
			kit::Interface *kit_in = nullptr)
	{
		const int XZ = kit::WORLD_SECTIONS_XZ;
		voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
			ivw->create_instance(scene, pv::Region(-XZ, kit::WORLD_SECTION_Y0,
					-XZ, XZ - 1, kit::WORLD_SECTION_Y1, XZ - 1), false, true);
		});
		interface::VoxelRegistry *reg = nullptr;
		voxelworld::access(m_server, scene, [&](voxelworld::Instance *w){
			w->set_load_points({});
			reg = w->get_voxel_reg();
			// [KIT_VOXEL_FORMAT] Kit's: id, param, tint, sky light
			reg->set_format(kit::voxel_format());
			interface::VoxelDefinition air;
			air.name.block_name = "air";
			air.fully_empty = true;
			reg->add_voxel(air);
		});
		// Workbench's own voxels, then Kit's (its material set's); the
		// registry is the world's and takes them from any thread
		auto reg_voxels = [&](kit::Interface *k){
			const json::Value own = json::load_string(OWN_MATERIALS);
			for(const char *v : OWN_VOXELS){
				const ss_ name = ss_("workbench/")+v;
				ss_ why;
				if(!k->register_material(reg, name, own.get(name.c_str()), &why))
					log_e(MODULE, "%s", cs(why));
			}
			k->register_voxels(reg);
		};
		if(kit_in)
			reg_voxels(kit_in);
		else
			kit::access(m_server, reg_voxels);
		voxelworld::access(m_server, scene, [&](voxelworld::Instance *w){
			w->set_save(m_save, save_name);
		});
	}

	// [KIT_SCENES] Kit's make_scene: a scene of the composition's, its
	// voxels saved as "scene_<name>"
	main_context::SceneReference make_scene(const ss_ &name,
			kit::Interface *k)
	{
		auto it = m_scenes.find(name);
		if(it != m_scenes.end())
			return it->second;
		// [KIT_SESSIONS_1] a session's: "<scene>~<id>"
		const size_t t = name.find('~');
		for(size_t i = 0; i < name.size(); i++)
			if(!isalnum((unsigned char)name[i]) && name[i] != '_' &&
					!(i == t && i > 0 && i + 1 < name.size() &&
					name.find_first_not_of("0123456789", t + 1) == ss_::npos))
				return nullptr;
		main_context::SceneReference ref = nullptr;
		main_context::access(m_server, [&](main_context::Interface *imc){
			ref = imc->create_scene();
		});
		setup_scene(ref, "scene_"+name, k);
		m_scenes[name] = ref;
		log_i(MODULE, "workbench: scene %s made", cs(name));
		return ref;
	}

	// [KIT_SESSIONS_1] Kit's drop_scene: a session's scene gone, its
	// voxels' rows with it (a scene from before a restart: the rows only)
	void drop_scene(const ss_ &name)
	{
		if(name.find('~') == ss_::npos)
			return;
		auto it = m_scenes.find(name);
		if(it != m_scenes.end()){
			main_context::SceneReference ref = it->second;
			for(auto &ps : m_peer_scene)
				if(ps.second == name){
					ps.second = "world";
					replicate::assign_scene_to_peer(m_server, m_scene, ps.first);
				}
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				voxelworld::Instance *w = ivw->get_instance(ref);
				if(w)
					w->set_save(nullptr, "");
				ivw->delete_instance(ref);
			});
			main_context::access(m_server, [&](main_context::Interface *imc){
				imc->delete_scene(ref);
			});
			m_scenes.erase(it);
		}
		storage::Store *st = m_save ? m_save->store("voxelworld") : nullptr;
		if(st)
			st->batch([&](){
				for(const ss_ &k : st->list("scene_"+name+"/"))
					st->remove(k);
			});
		log_i(MODULE, "workbench: scene %s dropped", cs(name));
	}

	// [KIT_SCENES] Kit sends a player to another scene: replicate's scene
	// theirs, Kit told, the body put
	void on_change_scene(const kit::ChangeScene &c)
	{
		auto it = m_scenes.find(c.scene);
		if(it == m_scenes.end() || !m_names.count(c.peer))
			return;
		// [KIT_CTF] Into another session ("<scene>~<id>"): Kit puts the
		// body as they join there, unless the join put them already (a
		// team's teleport), which a put here would undo
		auto session = [](const ss_ &s){
			const size_t t = s.find('~');
			return t == ss_::npos ? ss_() : s.substr(t + 1);
		};
		const bool joins = !m_peer_scene.count(c.peer) ||
				session(m_peer_scene[c.peer]) != session(c.scene);
		m_peer_scene[c.peer] = c.scene;
		replicate::assign_scene_to_peer(m_server, it->second, c.peer);
		log_i(MODULE, "workbench: %s to scene %s", cs(m_names[c.peer]),
				cs(c.scene));
		place(c.peer, c.x, c.y, c.z);
		if(!joins)
			kit::access(m_server, [&](kit::Interface *k){
				k->put_player(c.peer, c.x, c.y, c.z, c.yaw);
			});
	}

	// The scene a peer is in
	main_context::SceneReference scene_of(size_t peer)
	{
		auto it = m_peer_scene.find(peer);
		auto s = it == m_peer_scene.end() ? m_scenes.end() :
				m_scenes.find(it->second);
		return s == m_scenes.end() ? m_scene : s->second;
	}

	// The save `name` opened (made, when `create`) and Kit hosted in it.
	// [WB_NEW_PROJECT_GROUND] A project New made (`fresh`) starts on a
	// heightmap, the save's store "workbench" "ground" saying so from then
	// on; others (from before, BUILDAT_WORKBENCH_PROJECT's) on the stone
	// floor. BUILDAT_WORKBENCH_STONE=1: New's on stone too (the checks
	// built on it)
	// [KIT_TEMPLATES] `from`: a template of m_templates, the composition of a
	// fresh project, which opens in edit mode with what it says (the World its
	// own). [KIT_GAME_NOT_HOSTED] One Kit refuses (a newer Buildat's, a
	// parameter gone since): false, the reload into no game under way
	// (m_switching), but a check's BUILDAT_WORKBENCH_PROJECT's, which stops
	// the server
	// [KIT_TEMPLATE_RESET] reset_types: `from`'s types replace the game's
	bool start_project(const ss_ &name, bool create, bool fresh = false,
			const ss_ &from = "", bool reset_types = false)
	{
		if(m_save)
			return false;
		// [KIT_AGENT_OPEN_GAME] The agents wait for host() or no_game(): Kit's
		// thread reads what is set here (projects_op())
		kit::access(m_server, [&](kit::Interface *k){
			k->switching();
		});
		try {
			if(open_project(name, create, fresh, from, reset_types))
				return true;
		} catch(std::exception &e){
			// A save that is not one or a newer Buildat's, a full disk: no
			// reason to stop the server
			log_w(MODULE, "workbench: \"%s\" did not load: %s", cs(name),
					e.what());
			// (~Module takes it down, also where the save threw first)
			m_scenes["world"] = m_scene;
			return not_loaded(name, fresh, e.what());
		}
		if(m_switching)
			return false;
		m_failed = "The game "+name+" did not open: it is gone, or was made "
				"with another release of this app";
		no_game();
		return false;
	}

	void no_game()
	{
		// (within a sentence there, as host()'s)
		ss_ why = m_failed;
		if(!why.empty())
			why[0] = tolower((unsigned char)why[0]);
		kit::access(m_server, [&](kit::Interface *k){
			k->no_game(agent_projects(), why);
		});
	}

	// [KIT_GAME_NOT_HOSTED] No game: Kit and this module reloaded as at a
	// close (Kit's half-made state gone, the scenes and the save closed),
	// the next instance saying why (on_continue()). "running" stays: a
	// restart tries it again (a Buildat updated since opens it) and comes
	// to the same
	bool not_loaded(const ss_ &name, bool fresh, const ss_ &why)
	{
		// A check's project: nobody sits at its server
		const char *env = getenv("BUILDAT_WORKBENCH_PROJECT");
		if(env && name == env){
			m_server->shutdown(1, "workbench: Kit is not hosted");
			return true;
		}
		reload_for("the game "+name+" did not load", "failed\n"+name+"\n"+
				(fresh ? "1" : "0")+"\n"+why, "The game "+name+" did not load",
				"The host's game did not load");
		return false;
	}

	// start_project()'s; throws. False: no such project, or not_loaded()
	bool open_project(const ss_ &name, bool create, bool fresh,
			const ss_ &from, bool reset_types)
	{
		storage::access(m_server, [&](storage::Interface *i){
			if(!i->valid_name(name) || name[0] == '_')
				return;
			m_save = i->open(name);
			if(!m_save && create)
				m_save = i->create(name);
		});
		if(!m_save){
			log_w(MODULE, "workbench: no project \"%s\"", cs(name));
			return false;
		}
		log_i(MODULE, "workbench: the project \"%s\" opens", cs(name));
		m_project = name;
		// [WB_LAN_NAME] Announced to the LAN as the project, as vanilla's
		// world; a joiner there logs in
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				i->set_lan_name(name, true);
			});
		if(m_server->has_module("world_menu")){
			world_menu::access(m_server, [&](world_menu::Interface *i){
				i->set_running(true);
			});
			if(server_store())
				server_store()->set("running", name);
		}
		setup_scene(m_scene, "main");
		m_scenes["world"] = m_scene;
		kit::Host h;
		h.composition_path = m_server->get_module_path(MODULE)+
				"/composition.json";
		const auto tmpl = fresh ? m_templates.find(from) : m_templates.end();
		// [KIT_PROJECT_EXPORT] From a file: unpack_import()'s, in the save
		const bool board = fresh && m_board_games.count(from);
		const ss_ imported = fresh && from == "file" ? m_save->path()+"/import" :
				"";
		if(tmpl != m_templates.end() || !imported.empty()){
			const ss_ dir = imported.empty() ? tmpl->second : imported;
			h.composition_path = dir+"/composition.json";
			// [KIT_CUSTOM_TYPES] its own types the project's
			h.local_types_path = dir+"/types";
			h.opens_in_edit = true;
			h.opens_in_play = board;
			if(board) // (this one, not another of its name)
				m_save->store("workbench")->set("made", itos(time(nullptr)));
			log_i(MODULE, "workbench: the project from the template %s", cs(from));
		}
		const auto rt = reset_types ? m_templates.find(from) : m_templates.end();
		if(rt != m_templates.end()){
			h.local_types_path = rt->second+"/types";
			h.reset_types = true;
		}
		h.project = name;
		h.projects = agent_projects();
		h.save = m_save;
		h.scenes["world"] = m_scene;
		h.make_scene = [this](const ss_ &name, kit::Interface *k){
			return make_scene(name, k);
		};
		h.drop_scene = [this](const ss_ &name){
			drop_scene(name);
		};
		h.controls = true;
		// [KIT_AGENT_NEXT_1] the agents' server camera
		h.camera = true;
		// [KIT_CTF] A check's own component types (a directory), as the
		// app's; never set but by a check
		const char *types = getenv("BUILDAT_WORKBENCH_TYPES");
		if(types && types[0])
			h.types_path = types;
		// [KIT_MATERIAL_SETS] a World may be made of a set package
		h.material_sets = true;
		// The World: Workbench's floor, unless the composer says otherwise:
		// a new project's a gentle grassland heightmap, 64x64 (its least
		// side), the player at its middle (world_spawn); before, stone
		const char *stone = getenv("BUILDAT_WORKBENCH_STONE");
		ss_ ground;
		if(fresh && tmpl == m_templates.end() && imported.empty() &&
				!(stone && stone[0] == '1')){
			m_save->store("workbench")->set("ground", "heightmap");
			// [KIT_NO_WORLD] its World an entity of its own (kit/terrain, at
			// the defaults below): a scene without one has no ground
			h.composition_path = m_server->get_module_path(MODULE)+
					"/composition_new.json";
		}
		if(fresh && (tmpl != m_templates.end() || !imported.empty()))
			m_save->store("workbench")->set("ground", "template");
		m_save->store("workbench")->get("ground", ground);
		// [KIT_NO_WORLD] A project neither New nor a template made (the
		// checks' BUILDAT_WORKBENCH_PROJECT, BUILDAT_WORKBENCH_STONE's): the
		// stone floor where a scene has no kit/terrain, as before
		h.world_default = ground.empty();
		h.world_scene = "world";
		h.defaults = ground == "heightmap" ?
				"{\"kit/terrain\": {\"surface\": \"heightmap\", \"biome\": "
				"\"grassland\", \"generator\": \"noise\", \"level\": 4, "
				"\"height\": 3, \"width\": 64, \"depth\": 64, "
				"\"decorations\": false}}" :
				"{\"kit/terrain\": {\"biome\": \"rock\"}}";
		ss_ why;
		bool hosted = false;
		kit::access(m_server, [&](kit::Interface *k){
			hosted = k->host(h, why);
		});
		if(!hosted)
			return not_loaded(name, fresh, why);
		if(!imported.empty())
			interface::fs::remove_all(imported);
		if(board)
			kit::access(m_server, [&](kit::Interface *k){
				k->set_running(true, "app");
			});
		// [KIT_TEMPLATE_RESET] the template's hash, at its making and a reset
		if(tmpl != m_templates.end() || rt != m_templates.end())
			m_save->store("workbench")->set("template_hash", tree_hash(
					tmpl != m_templates.end() ? tmpl->second : rt->second));
		for(size_t peer : m_waiting)
			enter(peer);
		m_waiting.clear();
		return true;
	}

	void place(size_t peer, double x, double y, double z)
	{
		m_pos[peer] = {{x, y, z}};
		kit::access(m_server, [&](kit::Interface *k){
			k->set_peer(peer, m_names[peer], m_peer_scene.count(peer) ?
					m_peer_scene[peer] : ss_("world"), x, y, z);
		});
	}

	// After a login ([WB_LAN]: everyone's, the launcher's own user's by
	// join.lua without the dialog), the project if it runs; else Manage,
	// where an admin picks
	void on_files(const client_file::FilesTransmitted &event)
	{
		const size_t peer = event.recipient;
		// [WORKBENCH_SWITCH_PROJECT] A rejoin before the reload: the next
		// instance's (on_continue())
		if(m_switching)
			return;
		// None in the web client's own server (builtin/accounts is native)
		bool joined = !m_server->has_module("accounts");
		if(!joined)
			accounts::access(m_server, [&](accounts::Interface *a){
				joined = !a->name_of(peer).empty();
			});
		if(!joined){
			if(m_joining.insert(peer).second)
				network::send(m_server, peer, "core:run_script",
						"buildat.run_script_file(\"main/join.lua\")");
			return;
		}
		if(m_save)
			enter(peer);
		else
			manage(peer);
	}

	// [KIT_GAME_NOT_HOSTED] Over it, to an admin why the last game did not
	// load, to the rest that none is loaded (over their wait).
	// simplified: said once, with the list the join gets; the next list
	// (an admin's New and Back) has no note, the log keeps it
	void manage(size_t peer)
	{
		configure_menu();
		if(m_waiting.insert(peer).second)
			world_menu::access(m_server, [&](world_menu::Interface *i){
				i->tell(peer, i->is_picker(peer) ? m_failed :
						ss_("No game is loaded"));
			});
	}

	// Into the running project: its client once, the scene, the spawn
	void enter(size_t peer)
	{
		ss_ name;
		// None in the web client's own server (builtin/accounts is native)
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *a){
				name = a->name_of(peer);
			});
		if(m_in.insert(peer).second){
			network::send(m_server, peer, "core:run_script",
					"buildat.run_script_file(\"main/init.lua\")");
			// Logged in (join.lua's): the menu's accounts instance takes
			// the account's packets from here on; "" without accounts,
			// "guest" one by the invite link ([KIT_INVITE_LINK]), who has none
			bool guest = false;
			if(m_server->has_module("accounts"))
				accounts::access(m_server, [&](accounts::Interface *a){
					guest = a->is_guest(peer);
				});
			network::send(m_server, peer, "main:account", name.empty() ?
					"" : guest ? "guest" : "1");
			// [WB_EDITOR_VIEW_MEMORY] the editor's memory on the client
			// is keyed by the project
			network::send(m_server, peer, "main:project", m_project);
			send_picker(peer);
		}
		replicate::assign_scene_to_peer(m_server, m_scene, peer);
		m_peer_scene[peer] = "world";
		m_names[peer] = name.empty() ? "p"+itos(peer) : name;
		// [KIT_LOBBY] In builtin/chat (the menu's Chat, kit/ui_chat): its
		// lines had gone nowhere, nobody joined. [KIT_AGENT_NEXT_1] Not the
		// server's camera
		if(name != accounts::CAMERA_NAME)
			chat::access(m_server, [&](chat::Interface *c){
				c->join(peer, m_names[peer]);
			});
		spawn(peer);
		send_template(peer, true);
	}

	// The middle of the World, unless a spawner puts them elsewhere
	void spawn(size_t peer)
	{
		// [KIT_SCENES] the main scene's
		if(m_peer_scene.count(peer) && m_peer_scene[peer] != "world"){
			m_peer_scene[peer] = "world";
			replicate::assign_scene_to_peer(m_server, m_scene, peer);
		}
		double x = 0.5, y = 1, z = 0.5;
		kit::access(m_server, [&](kit::Interface *k){
			k->world_spawn(x, y, z);
		});
		// A peer's first placing: Kit puts their body there, or a spawner
		// elsewhere, which put_player() would undo
		const bool placed = m_pos.count(peer) != 0;
		place(peer, x, y, z);
		if(placed)
			kit::access(m_server, [&](kit::Interface *k){
				k->put_player(peer, x, y, z);
			});
	}

	// A round starts and no spawner places the player: the default
	void on_spawn(const kit::SpawnPlayer &s)
	{
		if(!m_names.count(s.peer))
			return;
		log_i(MODULE, "workbench: %s to the middle of the floor",
				cs(m_names[s.peer]));
		spawn(s.peer);
	}

	// Kit's edit rights follow the account: the admin's, a builder's
	void on_login(const accounts::Login &login)
	{
		if(m_switching)
			return;
		m_names[login.peer] = login.name;
		if(m_joining.erase(login.peer)){
			if(m_save)
				enter(login.peer);
			else
				manage(login.peer);
			return;
		}
		log_i(MODULE, "workbench: peer %zu is %s", (size_t)login.peer,
				cs(login.name));
		if(m_in.count(login.peer))
			send_picker(login.peer);
		// Kit knows them by the new name at once: what they do next is
		// theirs, not the old name's
		auto it = m_pos.find(login.peer);
		if(it != m_pos.end())
			place(login.peer, it->second[0], it->second[1], it->second[2]);
	}

	void on_left(const network::OldClient &old)
	{
		log_i(MODULE, "workbench: %s left", cs(m_names[old.info.id]));
		m_names.erase(old.info.id);
		m_pos.erase(old.info.id);
		m_joining.erase(old.info.id);
		m_waiting.erase(old.info.id);
		m_in.erase(old.info.id);
		m_peer_scene.erase(old.info.id);
	}

	// A builder's dig or place in play: {"p": [x, y, z], "voxel": name,
	// "param": a shape's facing, "tint": 0..15}, "air" a dig. Routed: a voxel a component owns goes to the component
	void on_build(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		const json::Value j = packet.data.size() < 256 ?
				json::load_string(packet.data.c_str()) : json::null();
		const json::Value &p = j.get("p");
		const ss_ voxel = json::jstr(j, "voxel");
		// [KIT_VOXEL_FORMAT] a shape's facing (0..7) and a tint (0..15)
		const int64_t param = json::jint(j, "param", 0),
				tint = json::jint(j, "tint", 0);
		bool ok = p.is_array() && p.size() == 3 && param >= 0 &&
				param < 256 && tint >= 0 && tint < 16;
		int c[3] = {0, 0, 0};
		for(unsigned k = 0; ok && k < 3; k++){
			const double lo = k == 1 ? WORLD_Y0 : -WORLD_XZ,
					hi = k == 1 ? WORLD_Y1 : WORLD_XZ - 1;
			ok = p.at(k).is_number() && p.at(k).as_number() >= lo &&
					p.at(k).as_number() <= hi;
			c[k] = ok ? (int)std::floor(p.at(k).as_number()) : 0;
		}
		bool placeable = false;
		voxelworld::access(m_server, scene_of(peer), [&](voxelworld::Instance *w){
			interface::VoxelName n;
			n.block_name = voxel;
			placeable = w->get_voxel_reg()->get(n) != nullptr;
		});
		if(!ok || !placeable){
			log_i(MODULE, "workbench: a build by peer %zu refused: not a "
					"cell of the world and a voxel to build with", peer);
			return;
		}
		bool can = false;
		ss_ why;
		kit::access(m_server, [&](kit::Interface *k){
			can = k->is_editing(peer) || (k->allows(peer, voxel == "air" ?
					"dig" : "place", c[0], c[1], c[2], &why) &&
					// [KIT_INVENTORY_PLAY] one of the held slot's
					(voxel == "air" || k->place_ready(peer, voxel, &why)));
		});
		if(!can){
			log_i(MODULE, "workbench: a build by %s refused: not in edit mode "
					"and not allowed at (%i,%i,%i): %s", cs(m_names[peer]), c[0],
					c[1], c[2], cs(why));
			// [KIT] stage 4j: told why (a region's rule, its hook's reason)
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(peer, "kit:warning", why);
			});
			return;
		}
		// [KIT_TOOLS_1] A dig takes its time by the voxel's material group
		// and the held item; the client asks again when Kit says
		ss_ was;
		if(voxel == "air"){
			voxelworld::access(m_server, scene_of(peer),
					[&](voxelworld::Instance *w){
				interface::VoxelRegistry *reg = w->get_voxel_reg();
				const interface::VoxelDefinition *def = reg->get(
						reg->get_format().id.get(w->get_voxel(
						pv::Vector3DInt32(c[0], c[1], c[2]), true).data));
				was = def ? def->name.block_name : "";
			});
			bool ready = true;
			kit::access(m_server, [&](kit::Interface *k){
				double wait = 0;
				ready = k->dig_ready(peer, c[0], c[1], c[2], was, &wait);
			});
			if(!ready)
				return;
		}
		bool written = false;
		voxelworld::access(m_server, scene_of(peer), [&](voxelworld::Instance *w){
			interface::VoxelName n;
			n.block_name = voxel;
			const auto r = w->routed_set_voxel(pv::Vector3DInt32(c[0], c[1],
					c[2]), interface::VoxelInstance(kit::voxel_word(
					w->get_voxel_reg()->get_format(), w->get_voxel_reg()->
					get(n)->id, (uint32_t)param, (uint32_t)tint)),
					"player:"+m_names[peer]);
			written = r == voxelworld::Instance::WRITTEN;
			log_i(MODULE, "workbench: %s %s (%i,%i,%i): %s", cs(m_names[peer]),
					voxel == "air" ? "dug" : cs("placed "+voxel), c[0], c[1],
					c[2], r == voxelworld::Instance::ROUTED ? "routed to its "
					"owner" : written ? "written" : "refused");
		});
		// The player's own: a build
		if(written)
			kit::access(m_server, [&](kit::Interface *k){
				k->player_wrote(peer, c[0], c[1], c[2]);
				if(voxel == "air")
					k->dug(peer, c[0], c[1], c[2], was);
				else
					k->placed(peer, c[0], c[1], c[2], voxel);
			});
	}
};

extern "C" {
	BUILDAT_EXPORT void* createModule_main(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
