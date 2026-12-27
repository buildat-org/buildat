// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [KIT_CPP_SPLIT] Kit's own header: what kit.cpp has before struct
// Module, and the struct with its members and its functions'
// declarations, for kit.cpp and kit_agents.cpp, which define them
// (Module::f). A body of at most 3 lines stays in-class.
#pragma once
#include "kit/api.h"
#include "accounts/api.h"
#include "chat/api.h"
#include "accounts/mcp.h"
#include "main_context/api.h"
#include "network/api.h"
#include "replicate/api.h"
#include "storage/api.h"
#include "voxelworld/api.h"
#include "interface/wasm_box.h"
#include "core/log.h"
#include "core/json.h"
#include "core/version.h"
#include "interface/fs.h"
#include "interface/module.h"
#include "interface/server.h"
#include "interface/event.h"
#include "interface/voxel.h"
#include "interface/voxel_selector.h"
#include "interface/sha256.h"
#include "interface/os.h"
#include "interface/aitta.h"
#include "interface/address.h"
#include "interface/zip.h"
#include "interface/compress.h"
#include "interface/jam.h"
#include "kit/terrain.h"
#include "kit/symmetry.h"
#include "kit/creatures.h"
#include "voxel_objects/api.h"
#include "client_file/api.h"
#include "voice/api.h"
#include <Scene.h>
#include <Image.h>
#include <MemoryBuffer.h>
#include <VectorBuffer.h>
#include <Node.h>
#include <array>
#include <chrono>
#include <cmath>
#include <deque>
#include <fstream>
#include <mutex>
#include <future>
#include <algorithm>
#include <random>
#include <set>
#include <sstream>
#include <thread>
#include <unordered_set>
#ifndef _WIN32
	// [KIT_SERVER_PUBLISH] the server's key file's mode
	#include <fcntl.h>
	#include <sys/stat.h>
	#include <unistd.h>
#else
	// [WIN_KIT_BUILD] camera_say()'s write and camera_read()'s read (mingw's;
	// there no camera_launcher is given, so they are never called)
	#include <io.h>
#endif
#define MODULE "kit"

namespace kit {

namespace pv = PolyVox;
namespace magic = Urho3D;
using interface::Event;
using json::jstr;

#include "kit/module_data.h"

struct Module: public interface::Module, public Interface
{
	interface::Server *m_server;
	bool m_hosted = false;
	// [KIT_GAME_NOT_HOSTED] Why the app's last game did not load, kept
	// over the app's reload into no game (host()): what the agents are told
	ss_ m_not_hosted;
	// [KIT_AGENT_OPEN_GAME] The app goes on to another game (Interface::
	// switching(), Host::projects' "open"): an agent's request is left
	// waiting at the network, over the reload too, until host() or no_game()
	// has it told again; one past the network's 10 s gets its 503
	bool m_switching = false;
	// The game it goes on from ("": none); the request on_http() handles
	// waited meanwhile: written for that game, so only ANY_GAME's tools run
	ss_ m_switched_from;
	bool m_mcp_held = false;
	void switch_done();
	void no_game(const decltype(Host::projects) &projects, const ss_ &why);
	void switching()
	{
		if(m_switching)
			return;
		m_switching = true;
		m_switched_from = m_host.project;
	}
	// The Buildat that made the composition being loaded, if known (a
	// template's meta.json, a save's version before this one's): whether a
	// parameter this Kit does not know is one gone since or a newer one
	ss_ m_made_by;
	Host m_host;
	storage::Store *m_store = nullptr;
	up_<interface::WasmBox> m_box;
	// [SK_KIT_START_STALL] The first box, made from init() on a thread of
	// its own: its box/ built to a .wasm on a cold cache took 5.9 s, which
	// an app hosting Kit late (skeldat, once its world is in) waited out
	// on its tick with every player behind it. start_box() takes it.
	std::future<std::pair<interface::WasmBox*, ss_>> m_early_box;
	bool m_starting = false;
	sm_<ss_, ss_> m_sources; // the types' Lua, by name
	sm_<ss_, Type> m_types;
	std::map<uint64_t, Entity> m_entities;
	uint64_t m_next_id = 2;
	// Players' entities have their own range, so a join does not move the
	// ids authoring gives out next
	// simplified: authored ids are not kept below it (a million entities)
	static const uint64_t FIRST_PLAYER = 1000000;
	uint64_t m_next_player = FIRST_PLAYER;
	std::deque<Run> m_queue;
	bool m_of_report = false; // the run going on is a report's or set off by one
	sm_<size_t, Peer> m_peers;
	bool m_runtime_dirty = false;
	// [KIT_EDIT_TICK] The composition's row to write (save_authored()), and
	// when it was last written
	bool m_authored_dirty = false;
	int64_t m_authored_at = 0;
	// Writes routed to owned voxels, from voxelworld's thread
	std::mutex m_writes_mutex;
	std::deque<Write> m_writes;
	// Voxels an instance set whose section was not loaded: tried each tick
	std::deque<Write> m_pending_voxels;
	// [KIT_CTF] c:explode's allowance (EXPLODE_RATE), time_us
	double m_blast_tokens = EXPLODE_BURST;
	int64_t m_blast_at = 0;
	// [KIT_PARTICLES] c:effect's allowance (EFFECT_RATE), time_us
	double m_effect_tokens = EFFECT_BURST;
	int64_t m_effect_at = 0;
	// The editor: edit rights the app gave or took (set_editor) over the
	// accounts' default, the types an editor places (each of Kit's
	// and the app's that loads), each editor's undo, and the sections Kit owns
	// positions in, each scene's
	std::map<ss_, bool> m_rights;
	// The replacing inventory provider (an entity's id and its instance; 0:
	// none: each player entity's own), and those refused as a second
	uint64_t m_provider = 0;
	size_t m_provider_comp = 0;
	std::set<ss_> m_inv_refused;
	// Types are "<author>/<name>": Kit's own in builtin/kit/types/ (author
	// "kit"), the app's in Host::types_path under its author
	ss_ m_kit_types, m_author;
	// [KIT] stage 5: the Kit packages installed (rows
	// "package:<fp>/<name>", [AITTA_KEY_IDENTITY]), by id, and their
	// component types, {"source", "client", "package"} by type
	sm_<ss_, json::Value> m_packages;
	// [AITTA_KEY_IDENTITY] The vouches asked of the Aittas the installing
	// clients named, each a GET on a thread of its own: the package's id
	// and when (once per package and key; one unreached is asked again
	// after VOUCH_AGAIN_US), their answers ("" or why not) as they come
	struct VouchResults {
		std::mutex m;
		sv_<std::pair<ss_, ss_>> r;
	};
	std::shared_ptr<VouchResults> m_vouches =
			std::make_shared<VouchResults>();
	sm_<ss_, int64_t> m_vouch_asked;
	// [KIT_SCENE_PACKAGES] a scene's vouch asked: "scene:<name>", the peer
	// that added it and "<author>@<host>"
	sm_<ss_, std::pair<size_t, ss_>> m_scene_vouch;
	// The peers on this machine (a loopback address): the Aitta they name
	// may be on its loopback too
	std::set<size_t> m_local_peers;
	// [CLIENT_RESUME] The peers whose client has no connection, since when
	// (time_us): here, as a Peer is made anew at each scene and session
	std::map<size_t, int64_t> m_away;
	sm_<ss_, json::Value> m_package_types;
	// [KIT_CUSTOM_TYPES] The project's own types, {"source", "client",
	// "by"} by local/<name>: Kit's store's type:<name> rows
	sm_<ss_, json::Value> m_local_types;
	// [KIT_SET_UPGRADE_BREAKS] set_breaks()'s set, by package, while it tries
	sm_<ss_, json::Value> m_set_trial;
	// The app's defaults for parameters, {type: {param: value}}
	json::Value m_defaults = json::object();
	std::set<ss_> m_palette;
	// Bare type names made <author>/<name> as the composition was read
	size_t m_migrated = 0;
	// [KIT_WORLD_RENAME] kit/world(_region) components read as
	// kit/terrain(_region)
	size_t m_renamed = 0;
	// [KIT] stage 4j: the entities a load made regions of dig zones
	std::set<uint64_t> m_from_dig_zone;
	// A handler's answer (what it returned: [value, reason]), the last run's
	json::Value m_ret = json::null();
	// Instances of Kit's own types made their file's version
	size_t m_upgraded = 0;
	sm_<ss_, std::deque<Change>> m_undo;
	std::map<main_context::SceneReference,
			std::set<std::tuple<int, int, int>>> m_owned_sections;
	// [KIT] stage 4c: the server Stopped or Running, one session (stage 7
	// adds more). The save's row "session" is it, "start" each instance's
	// state at the start ({"<id>": [{type, state, timer, timer_by}]}; none:
	// its type's defaults), and "start:<scene>:x,y,z" the voxel copies
	struct Session
	{
		bool running = false;
		ss_ by; // who started the round
		// The players who went through this round's start
		std::set<ss_> round;
		// The sections copied out this round, and copies that wait for
		// their section to load to be put back (a Stop's), as store keys
		std::set<ss_> copied, restore;
	} m_session;
	json::Value m_start = json::object();
	// Copies from voxelworld's thread (Watch)
	std::mutex m_copies_mutex;
	std::deque<Copy> m_copies;
	// The origins of the round's changed cells ("<scene>:x,y,z" a section,
	// its cells; saved as "marks:<scene>:x,y,z" beside its copy), the
	// sections changed since the last save, and the builds the last Stop
	// discarded (the row "discarded")
	std::map<ss_, std::map<std::tuple<int, int, int>, Mark>> m_marks;
	std::set<ss_> m_marks_dirty;
	sv_<Discarded> m_discarded;
	// Writes into the start (a migrated door's voxels cleared), tried each
	// tick until their section is loaded
	std::deque<Write> m_start_writes;
	// Migrated objects: their entity, cells that were owned and the voxel
	// that clears them ([KIT] stage 4c, the starter objects)
	struct Migrated
	{
		uint64_t id;
		sv_<pv::Vector3DInt32> cells;
		ss_ air;
	};
	sv_<Migrated> m_migrated_objects;
	// [KIT] stage 4d: authored entities play removed, back at Stop
	std::map<uint64_t, Removed> m_removed;
	// [KIT_API_1] The runtime row's made entries this Kit could not read (a
	// newer Kit's), written back as they were; gone at Stop as the made
	// ones. simplified: a save-as-start leaves them round-made
	json::Value m_raw_made = json::array();
	// The players' entities by name (kept: a player's id is stable), and
	// what each keeps between plays ("keep inventory": their items)
	std::map<ss_, uint64_t> m_players;
	json::Value m_aside = json::object();
	// [KIT_PLAYER_PERSIST] kit/player_state's remember: where each player
	// was as they left or the server stopped, {name: {"scene", "pos",
	// "yaw"}}, the default session's (the runtime row's players' "spot")
	json::Value m_spots = json::object();
	// The types each player entity carries (`player = true`), Kit's own
	// inventory and score among them
	// simplified: [KIT_SCENE_TREE] game-wide, the same in every scene (a
	// player has one health, inventory, equipment, score wherever they
	// are); per group the chunk after its to weigh
	sv_<ss_> m_player_types;
	// Prefabs by "<author>/<name>", as read, and those placeable
	sm_<ss_, json::Value> m_prefabs;
	std::set<ss_> m_prefab_palette;
	// [KIT_PREFAB_VOXELS] Each builder's copy: an unnamed prefab ("copy"),
	// and a place's voxels, written once its entities are in (on_edit())
	sm_<ss_, json::Value> m_clipboard;
	struct VoxelPaste
	{
		json::Value vox;
		int base[3] = {0, 0, 0};
		int turn = 0;
		bool set = false;
		// [KIT_PREFAB_ROOT] a stamp's: this box's cells emptied first, and
		// the undo the same as the move just before it
		bool clear = false, merge = false;
		int clear_at[3] = {0, 0, 0}, clear_size[3] = {0, 0, 0};
		// [KIT_FREE_PREFAB] the box emptied, nothing written
		bool only_clear = false;
	} m_paste;
	// [KIT_FREE_PREFAB] (sync_free_objects()) by root; each scene's models made;
	// each model's boxes in its object's frame, x0 y0 z0 x1 y1 z1 each, for the
	// bodies; what each peer has been sent of those. simplified: a model's boxes
	// stay here once made, a few KB a saved version until the server stops;
	// erasing them with the last scene's model is the upgrade
	struct FreeObject
	{
		main_context::SceneReference ref = nullptr;
		ss_ model;
		uint node = 0;
		// x y z yaw pitch roll
		std::array<double, 6> place = {{0, 0, 0, 0, 0, 0}};
		// [KIT_MOVING_OBJECTS] the node from the root, in its frame; the body is off
		// its node
		double corner[3] = {0, 0, 0};
		bool body_moved = false;
		// [KIT_AIRSHIPS] its boxes' name in m_free_boxes: the model's, or its own
		// voxels' (a new name each rebuild, so a client is sent them again)
		ss_ boxes;
	};
	std::map<uint64_t, FreeObject> m_free_objects;
	// [KIT_AIRSHIPS] A free copy's own voxels in play (own_build()): its prefab's
	// cells copied into a cube of OWN_SIDE about the prefab's box once a player
	// changes one, shown by a model of its own ("kitown_<id>") with boxes of its own,
	// made again at most once in OWN_REBUILD_GAP for all copies together. Play
	// state: gone at Stop, the copy showing its prefab's model again
	static const int OWN_SIDE = 32;
	struct OwnCell
	{
		interface::VoxelTypeId id = 0;
		uint8_t param = 0, tint = 0;
	};
	struct OwnGrid
	{
		int a[3] = {0, 0, 0}; // the entity frame's cell at the cube's (0, 0, 0)
		sv_<OwnCell> v; // x + OWN_SIDE * (y + OWN_SIDE * z)
		std::set<int> changed; // since its model last took them
		bool made = false; // its model and boxes exist
		bool dirty = false;
		int64_t since = 0; // the first change waiting, us
		int rev = 0;
		ss_ boxes;
		// The core (kit/core): the cell connection is reckoned from (stage 4);
		// -1: none
		int core = -1;
		// [KIT_AIRSHIPS] stage 3: its voxels' mass (-1: to be summed again); the
		// parts mounted on each cell (their first entity's ids). Stage 4: the
		// damage each cell has taken, and what each destroyed cell was (a repair
		// puts it back)
		double mass = -1;
		int lo[3] = {0, 0, 0}, hi[3] = {-1, -1, -1}; // its voxels' cells, with mass
		std::map<int, sv_<uint64_t>> mounts;
		std::map<int, int> mounted_on; // a part's cell: the voxel it is on (a shot there hits that)
		std::map<int, double> hurt;
		std::map<int, OwnCell> lost;
	};
	std::map<uint64_t, OwnGrid> m_own;
	// [KIT_AIRSHIPS] stage 3: the radars' contacts last made (us)
	int64_t m_radar_at = 0;
	// Not a session's: one budget for every ship of the server
	int64_t m_own_rebuilt_at = 0;
	std::map<main_context::SceneReference, std::set<ss_>> m_free_models;
	sm_<ss_, sv_<float>> m_free_boxes;
	sm_<size_t, std::set<ss_>> m_boxes_sent;
	// [KIT_PREFAB_ROOT] a save's: the copies of this prefab but that one
	// are built again (rebuilds())
	ss_ m_follow;
	uint64_t m_follow_source = 0;
	// [KIT_PREFAB_BENCH] The prefab this edit saved in a bench
	ss_ m_bench_saved;
	// [KIT_GENERATORS] a build's call under way (box_call(): its budget)
	bool m_building = false;
	// [KIT_BUILD_SLICED] a sliced build's units left of its BUILD_CAP (0:
	// one call's), and the box's number (start_box(), m_box_last the last
	// one's: a new box knows no build under way)
	int64_t m_build_left = 0;
	uint64_t m_box_n = 0, m_box_last = 0;
	// Those that did not load (logged once), and those loading now (a
	// prefab naming itself is none)
	std::set<ss_> m_bad_prefabs, m_prefab_loading;
	// Signals passed along links this tick, for the builders' link lines
	json::Value m_flows = json::array();
	// [KIT] stage 4l: the signals along links shown in play, by scene; its
	// players not editing are sent them
	std::map<ss_, json::Value> m_play_flows;
	// Each entity's log (its c:log lines and Kit's about it), not saved,
	// and those with new lines this tick
	std::map<uint64_t, std::deque<ss_>> m_logs;
	std::set<uint64_t> m_log_dirty;
	int m_remove_depth = 0;
	// Ids of entities being made together (a composition, a prefab's
	// copy), which an entity parameter may name before they are there
	std::set<uint64_t> m_pending_ids;
	bool m_loading = false; // in load_composition()'s reading of its entities
	// [KIT_SCENES] Each scene's World, by the scene's name, and the one the
	// code at hand is about (m_w; use_world()). A scene not the app's World
	// scene's kind (Host::world_scene "": none) has m_none's
	std::map<ss_, World> m_worlds;
	World m_none;
	World *m_w = &m_none;
	// Guests' dropped entities' names by their `by`, for this run
	// simplified: kept for the run (a name each guest that came)
	sm_<ss_, ss_> m_gone_guests;
	// [KIT] stage 4g: the builders' voxel types (rows "voxel:<name>") by
	// name, and the uploaded textures' served names (rows
	// "texture:<hash>")
	sm_<ss_, json::Value> m_voxel_types;
	// [KIT] stage 6a (Host::app_items): each player's inventory as the app
	// last gave it (set_items), by name
	sm_<ss_, json::Value> m_app_items;
	std::set<ss_> m_textures;
	// [KIT_TEXTURE_DESIGNER] the project's recipe textures (rows
	// "weave:<author>/<name>") by name, {recipe, author, name, version}
	sm_<ss_, json::Value> m_weaves;
	// The properties of what register_voxels() and a builder's type
	// registered, by name (voxel_type())
	sm_<ss_, world::Material> m_registered;
	Module(interface::Server *server):
		interface::Module(MODULE),
		m_server(server)
	{}
	~Module();
	void init();

	void* get_interface()
	{
		return dynamic_cast<Interface*>(this);
	}
	bool start_box(ss_ &why);

	bool interp_box() const
	{
		return m_box && m_box->engine_name().compare(0, 11, "interpreter") == 0;
	}
	// A step request's slice of the meter (box_call's)
	int64_t step_slice() const
	{
		return m_box ? m_box->budget() / 4 * (interp_box() ? INTERP_STEP : 1) : 0;
	}
	bool box_call(const ss_ &request, ss_ &answer, ss_ &error,
			bool *runaway = nullptr, int64_t *spent = nullptr,
			bool *in_provider = nullptr, bool *pending = nullptr);
	bool define(const ss_ &name, const ss_ &src, ss_ &decl_json, ss_ &why);
	ss_ author_path(const ss_ &author);
	ss_ full_type(const ss_ &type);
	static const std::set<ss_> &type_fields();
	static const std::set<ss_> &handler_names();
	static sv_<ss_> type_table_faults(const json::Value &decl,
			const std::set<ss_> &handlers);
	bool load_type(const ss_ &name, ss_ &why, bool strict = false);
	bool no_position(const Entity &e);
	bool is_ui_element(const Entity &e);
	bool is_panel(const Entity &e);
	uint64_t panel_of(const Entity &e);
	static bool is_root(const Entity &e);
	bool addable(const ss_ &type);

	// Whether it has a node: one with no position's is its shared state's and
	// its HUD element's alone, nothing drawn in the world
	bool wants_node(const Entity &e)
	{
		return e.has_pos || (no_position(e) && scene_of(e)) || root_ui(e);
	}
	bool root_ui(const Entity &e);

	static bool has_node(const Entity &e)
	{
		return e.node || !e.nodes.empty();
	}
	void each_node(const Entity &e, const std::function<void(magic::Node*)> &f);
	main_context::SceneReference scene_of(const Entity &e, ss_ *name = nullptr);

	// ---- [KIT_NESTING] Children for places: an entity under a positioned
	// one has its position and yaw in its parent's frame, moving and turning
	// with it; under a scene, the world's. Its node is its scene's child
	// all the same, at its place in the world, with "kit_parent" its
	// parent's id (0: none).
	// simplified: replicate's nodes flat, each placed in the world (the
	// clients' code reads node.position as the world's); a parent's move
	// places each node under it again, a scan of the entities a level

	// [KIT_FREE_ROTATION] A turn as a quaternion, in doubles: world poses are
	// composed in these, rows keep the angles
	struct Turn
	{
		double w = 1, x = 0, y = 0, z = 0;
		Turn(){}
		Turn(double w, double x, double y, double z): w(w), x(x), y(y), z(z){}
		// Degrees, as magic::Quaternion(pitch, yaw, roll)
		static Turn of(double yaw, double pitch = 0, double roll = 0)
		{
			if(yaw == 0 && pitch == 0 && roll == 0)
				return Turn();
			const double k = 3.14159265358979323846 / 360;
			const double sy = std::sin(yaw * k), cy = std::cos(yaw * k);
			const double sx = std::sin(pitch * k), cx = std::cos(pitch * k);
			const double sz = std::sin(roll * k), cz = std::cos(roll * k);
			return Turn(cy * cx * cz + sy * sx * sz, cy * sx * cz + sy * cx * sz,
					sy * cx * cz - cy * sx * sz, cy * cx * sz - sy * sx * cz);
		}
		static Turn of(const Entity &e)
		{
			return of(e.yaw, e.pitch, e.roll);
		}
		// Round an axis of length 1
		static Turn around(const double a[3], double degrees)
		{
			const double r = degrees * 3.14159265358979323846 / 360;
			const double sn = std::sin(r);
			return Turn(std::cos(r), a[0] * sn, a[1] * sn, a[2] * sn);
		}
		// This one after b (a parent's * a child's)
		Turn operator*(const Turn &b) const
		{
			return Turn(w * b.w - x * b.x - y * b.y - z * b.z,
					w * b.x + x * b.w + y * b.z - z * b.y,
					w * b.y - x * b.z + y * b.w + z * b.x,
					w * b.z + x * b.y - y * b.x + z * b.w);
		}
		Turn inverse() const
		{
			return Turn(w, -x, -y, -z);
		}
		bool none() const
		{
			return std::fabs(x) + std::fabs(y) + std::fabs(z) < 1e-9;
		}
		void apply(double v[3]) const
		{
			if(x == 0 && y == 0 && z == 0)
				return;
			const double tx = 2 * (y * v[2] - z * v[1]);
			const double ty = 2 * (z * v[0] - x * v[2]);
			const double tz = 2 * (x * v[1] - y * v[0]);
			v[0] += w * tx + y * tz - z * ty;
			v[1] += w * ty + z * tx - x * tz;
			v[2] += w * tz + x * ty - y * tx;
		}
		// Its angles, each 0...360 and to a millionth of a degree (what a yaw
		// of 90 is tested by). At a pitch of 90 all of it is yaw
		void angles(double &yaw, double &pitch, double &roll) const
		{
			const double d = 180 / 3.14159265358979323846;
			const double check = 2 * (w * x - y * z);
			if(std::fabs(check) > 1 - 1e-10){
				pitch = check > 0 ? 90 : -90;
				yaw = 2 * std::atan2(y, w) * d;
				roll = 0;
			} else {
				pitch = std::asin(check) * d;
				yaw = std::atan2(2 * (x * z + w * y), 1 - 2 * (x * x + y * y)) * d;
				roll = std::atan2(2 * (x * y + w * z), 1 - 2 * (x * x + z * z)) * d;
			}
			for(double *a : {&yaw, &pitch, &roll}){
				*a = std::fmod(std::round(*a * 1e6) / 1e6, 360.0) + 0.0;
				if(*a < 0)
					*a += 360;
			}
		}
		// The way it faces on the level: what a spawn looks along
		double yaw() const
		{
			double a, b, c;
			angles(a, b, c);
			return a;
		}
		magic::Quaternion q() const
		{
			return magic::Quaternion((float)w, (float)x, (float)y, (float)z);
		}
	};

	// A row's pitch and roll taken from another's
	static void row_tilt(json::Value &row, const json::Value &from)
	{
		for(const char *k : {"pitch", "roll"})
			if(from.get(k).is_number())
				row.set(k, norm_yaw(from.get(k).as_number()));
	}
	static void row_turn(json::Value &row, double yaw, double pitch, double roll);
	static void row_turn(json::Value &row, const Turn &q)
	{
		double a, b, c;
		q.angles(a, b, c);
		row_turn(row, a, b, c);
	}
	static double row_num(const json::Value &row, const char *k)
	{
		const json::Value &v = row.get(k);
		return v.is_number() && std::isfinite(v.as_number()) ? v.as_number() : 0;
	}
	void frame_of(uint64_t id, double o[3], Turn &q, int depth = 0);
	const json::Value* motion_of(const Entity &e);
	json::Value timed_motion(const Entity &e);

	// ---- [KIT_VEHICLE_MOVEMENTS] Steered movements. A movement on a free object's
	// root, or on an entity under one that moves (a turret, a car on a deck), is
	// stepped here, not by its holder's body: its input from the seat's holder (their
	// inputs as they come), else its instance's `throttle` and `steer` state (signals,
	// an NPC's), stepped ahead of the round's time by DRIVE_LEAD. Each batch ends in a
	// key {t ms, x, y, z, yaw, pitch, roll} (its place in its parent's frame), sent to
	// every client in its scene ("kit:track"); the pose at a time is the keys'
	// (move.lua's M.track_at, track_at() here: between two, or on from the last), so a
	// passenger's step and the server's of it pose the deck alike while the keys came
	// before the stamp. kit/wave goes on top as on any free object.
	// simplified: the holder's input takes effect as it comes, a network's delay and
	// DRIVE_LEAD after it was pressed; a stamped input applied at its stamp plus a
	// fixed delay is the upgrade if a driver's timing ever matters
	static constexpr double DRIVE_LEAD = 0.1; // s
	static constexpr double TRACK_KEEP = 3; // s of keys kept
	// [KIT_ENT_PERF_2] (kit_plan 4z37zzm) A drive's or a body's steps past their
	// box budget (a call stopped by the meter, a step "too slow", or a call over
	// three quarters of its slice) are throttled, not stopped for good: its steps
	// a call halved (cap), and at one a call tried again only every `wait` ticks
	// (doubling to THROTTLE_WAIT_MAX); THROTTLE_CALM cheap calls in a row (a
	// quarter of the slice at most) double it back, the wait first. Its time: a
	// drive catches up as far as its cap lets it and loses what falls over a
	// second behind (slowed, step_drives); a body's inputs meanwhile are answered
	// where it stands (its client set back). Logged as it changes ("throttled
	// to", "back to full steps"); the meter counts the throttled ones. The
	// tick's own budget still caps them all (step_drives starts where the last
	// tick's ran out)
	static constexpr int THROTTLE_WAIT_MAX = 300, THROTTLE_CALM = 10;
	struct Throttle
	{
		int cap = 0; // steps a call at most (0: not throttled)
		int wait = 0, skip = 0; // ticks between tries at one a call, left now
		int calm = 0; // cheap calls in a row
	};
	static ss_ throttle_hit(Throttle &t, int n);
	static bool throttle_ok(Throttle &t, int64_t used, int64_t slice, int full);
	struct Drive
	{
		int64_t gen = 0;
		ss_ type, scene;
		json::Value params = json::object();
		json::Value state = json::object();
		double t = 0; // stepped to, the round's time (s)
		std::deque<std::array<double, 7>> keys;
		ss_ input; // the holder's last, fields of a Lua table
		bool held = false;
		bool failed = false;
		uint64_t deck = 0; // under a moving free object: steps on its boxes, in its frame
		double speed = 0, turn = 0; // m/s, degrees/s: the last batch's
		// [KIT_AIRSHIPS] a ship's: its parts as last logged, its speed as last logged
		ss_ parts;
		double logged_speed = -1;
		// [KIT_CREATURES_8A] a creature's (movement = {steered = true}): its state's
		// pos and yaw the world's, its keys its parent's frame's; asleep while its
		// section is not loaded, since then (us)
		bool creature = false;
		int64_t asleep_us = 0;
		// [KIT_GUIDE_BOTS] a bot's: drawn as a player, its pose as last set
		bool bot = false;
		ss_ pose_sent;
		// [KIT_BOT_DRIVE] a driving bot's: the players' movement (bot_car()),
		// s.pose last set on its node ("kit_mpose")
		bool car = false;
		ss_ mpose_sent;
		// [KIT_ENT_PERF] a native "path" movement's (native_path()): the cells
		// round it as last read, when (us)
		creatures::Grid near;
		int64_t near_us = 0;
		Throttle th; // [KIT_ENT_PERF_2]
	};
	std::map<uint64_t, Drive> m_drives;
	int64_t m_drive_gen = 0;
	uint64_t m_drive_from = 0; // [KIT_ENT_PERF_2] the drive a tick starts at
	// [KIT_GUIDE_STATIONS] The bots in seats (by the bot): the seat, its input
	// there (a holder's fields, kit/bot's c:drive), where it stood before
	struct BotSeat
	{
		uint64_t seat = 0;
		ss_ input;
		double from[3] = {0, 0, 0};
	};
	std::map<uint64_t, BotSeat> m_bot_seats;
	// [KIT_BOT_DRIVE] A driving bot's (kit/bot `drive`) as a player's Body has
	// them: its c:drive input, c:body_var's vars and c:speed's factor; kept
	// over a put (its drive is not), gone with the bot or at Stop
	struct BotBody
	{
		ss_ input;
		json::Value vars = json::object();
		double speed = 1;
		// [KIT_MOVE_DRAW] as a Body's
		json::Value pub = json::object();
		ss_ mvars_sent;
	};
	std::map<uint64_t, BotBody> m_bot_bodies;
	std::map<uint64_t, json::Value> m_motions;
	// What each peer has of each track: its gen, its last key's time
	std::map<size_t, std::map<uint64_t, std::pair<int64_t, double>>> m_track_sent;
	// [KIT_VEHICLE_MOVEMENTS] c:set_param's: entity, type, parameter, value; play's
	std::map<uint64_t, std::map<ss_, json::Value>> m_play_params;
	// [KIT_PLAYER_PARAMS] c:set_param's {player = by}: each player's own (by
	// their entity), over play's for them alone: entity, "type|param", value;
	// their changes this second (PLAYER_PARAM_RATE), a refusal logged once a
	// second. Gone at Stop, as play's
	struct PlayerParams
	{
		std::map<uint64_t, std::map<ss_, json::Value>> vals;
		size_t count = 0;
		int64_t sec = 0, refused_sec = 0;
		int n = 0;
	};
	std::map<uint64_t, PlayerParams> m_player_params;
	static const int PLAYER_PARAM_RATE = 20; // changes a player and second
	static const size_t PLAYER_PARAM_MAX = 256;
	void play_over(json::Value &p, uint64_t id, const ss_ &type, uint64_t player);

	// [KIT_ENT_PERF] A drive's key (its time a whole ms) kept as kit:track sends it:
	// a mm, a hundredth of a degree (the clients' keys the server's, a deck's pose
	// the same at both ends), and TRACK_SPACING ms after the last at least (both
	// ends interpolate between them; 30 keys a second at %.17g were 2 kB/s a unit
	// a client). The first is kept, a later one not after the last ignored; those
	// past TRACK_KEEP go (two stay)
	static constexpr double TRACK_SPACING = 100;
	static void add_key(Drive &d, std::array<double, 7> key, double now);
	static bool track_at(const std::deque<std::array<double, 7>> &k, double t, double v[6]);
	void sync_motions();

	// [KIT_CREATURES_8A] A creature's movement (kit/creature_walker): stepped here
	// wherever it is, its way the pathfinder's
	bool creature_movement(const Entity &e)
	{
		const Instance *mv = movement_on(e);
		return mv && m_types[mv->type].decl.get("movement").get("steered").is_true();
	}

	// A movement's type stepped here: one with a step and a body, not kit/course
	// (a function of time)
	bool steerable(const Entity &e)
	{
		const Instance *mv = movement_on(e);
		return mv && !m_types[mv->type].decl.get("movement").get("timed").is_true();
	}
	json::Value move_params(const Entity &e, const Instance &in, const ss_ &scene,
			bool env = true, uint64_t player = 0);

	double motion_t()
	{
		if(!m_motion_base)
			m_motion_base = now_us();
		return (now_us() - m_motion_base) / 1e6;
	}
	int64_t scene_lag(const ss_ &scene);
	double motion_t(const ss_ &scene)
	{
		return motion_t() - scene_lag(scene) / 1e6;
	}
	bool paused(const ss_ &scene)
	{
		auto it = m_pauses.find(scene);
		return it != m_pauses.end() && it->second.since;
	}
	ss_ scene_name_of(const Entity &e);
	// An entity's clock (no scene paused yet this round: the round's)
	double motion_t(const Entity &e)
	{
		return m_pauses.empty() ? motion_t() : motion_t(scene_name_of(e));
	}
	bool in_paused(const Entity &e);

	static double swing(const json::Value &m, const char *k, double t)
	{
		const double period = row_num(m, (ss_(k)+"_period").c_str());
		return period > 0 ? row_num(m, k) * std::sin(2 *
				3.14159265358979323846 * t / period) : 0;
	}
	void moved_local(const json::Value &m, double t, double v[3], Turn &q);

	// While alive, world_of() says where things are at rest: what the replicated
	// nodes say and the rows' places. The clients turn the rest into now themselves
	struct AtRest
	{
		bool &flag;
		const bool was;
		AtRest(bool &f): flag(f), was(f){ flag = true; }
		~AtRest(){ flag = was; }
	};
	void world_of(const Entity &e, double w[3], Turn *wq = nullptr,
			int depth = 0);
	json::Value links_of(const Entity &e);
	bool moves(const Entity &e);
	void to_local(uint64_t parent, const double w[3], double l[3],
			const Turn *wq = nullptr, Turn *lq = nullptr);
	void box_frame(const Entity &e, double o[3], Turn &q);
	static bool box_holds(const double o[3], const Turn &q, const int n[3],
			const double p[3]);

	// [KIT_ZONE_SHAPES] A zone's shape in the world: a box of cells (a
	// position parameter's, as box_holds meets it: 'c'), or (zone = "look")
	// its entity's look: a turned box ('b'), a sphere ('s') or a polygon's
	// outline over its depth ('p')
	struct ZoneShape
	{
		char kind = 'c';
		// cells: the corner cell's middle; a box's or a sphere's middle; a
		// polygon's place
		double o[3] = {0, 0, 0};
		Turn q;
		int n[3] = {1, 1, 1};
		// its own box from o along q's axes (a polygon's points' and depth's)
		double a[3] = {0, 0, 0}, b[3] = {0, 0, 0};
		double r = 0; // a sphere's radius, a polygon's half depth
		sv_<double> pts; // a polygon's x, y... in its own frame
		double lo[3] = {0, 0, 0}, hi[3] = {0, 0, 0}; // its bounds in the world
		void bound()
		{
			for(int k = 0; k < 3; k++)
				lo[k] = 1e300, hi[k] = -1e300;
			for(int c = 0; c < 8; c++){
				double v[3];
				for(int k = 0; k < 3; k++)
					v[k] = (c >> k & 1) ? b[k] : a[k];
				q.apply(v);
				for(int k = 0; k < 3; k++)
					lo[k] = std::min(lo[k], v[k] + o[k]),
					hi[k] = std::max(hi[k], v[k] + o[k]);
			}
		}
		const char *name() const
		{
			return kind == 'c' ? "cells" : kind == 'b' ? "box" : kind == 's' ?
					"sphere" : "polygon";
		}
	};

	// [KIT_ZONE_SHAPES] A body as the zones meet it: its point (Peer::pos, as
	// before), its movement's spheres or its body's box, in the world
	struct BodyShape
	{
		double p[3] = {0, 0, 0};
		sv_<std::array<double, 4>> spheres;
		bool box = false;
		double lo[3] = {0, 0, 0}, hi[3] = {0, 0, 0};
	};
	static bool in_outline(const sv_<double> &q, double x, double y);
	static double zone_d2(const ZoneShape &z, const double p[3]);
	static bool zone_box(const ZoneShape &z, const double lo[3], const double hi[3]);
	static bool zone_meets(const ZoneShape &z, const BodyShape &s);
	void localize(json::Value &row);
	json::Value world_row(const Entity &e);
	static const Instance *symmetry_in(const Entity &e);
	uint64_t copy_by(const Entity &e);
	uint64_t copy_by(uint64_t id)
	{
		auto it = m_entities.find(id);
		return it == m_entities.end() ? 0 : copy_by(it->second);
	}
	uint64_t sym_source(uint64_t id);
	bool sym_config(const Entity &s, symmetry::Config &c, ss_ &why);
	void sym_image(const Entity &e, const symmetry::Map &m, double w[3],
			Turn &q, sv_<json::Value> &params);
	void symmetries(sv_<std::pair<uint64_t, json::Value>> *before);
	bool sym_check(sv_<std::pair<uint64_t, json::Value>> &change, ss_ &why);

	// ---- [KIT_SINGLE] A type with `single = true` (api.h): at most one
	// instance a holder, the app root or a scene (the nearest scene above
	// the entity, else the root). The authored entities' single instances
	// as an edit leaves them (change: its rows over the entities; empty:
	// as they are), by (type, holder), each (entity id, whether it arrived
	// there: new, from another holder or the type newly on it)
	typedef std::map<std::pair<ss_, uint64_t>,
			sv_<std::pair<uint64_t, bool>>> Singles;
	Singles singles(const sv_<std::pair<uint64_t, json::Value>> &change);
	ss_ holder_text(uint64_t h, const sv_<std::pair<uint64_t, json::Value>>
			&change = {});
	bool single_check(const sv_<std::pair<uint64_t, json::Value>> &change,
			ss_ &why, uint64_t *existing = nullptr);
	void single_warn();
	const Entity *sym_scene(main_context::SceneReference ref,
			symmetry::Config &c);
	static uint32_t sym_word(voxelworld::Instance *w, uint32_t word,
			const symmetry::Map &m);
	size_t sym_write(voxelworld::Instance *w, main_context::SceneReference ref,
			const symmetry::Config &c, const sv_<pv::Vector3DInt32> &wrote,
			std::map<std::tuple<int, int, int>, uint32_t> *before,
			const ss_ &who);

	// What the copy over the other slices writes (or, `write` false, would):
	// each loaded cell of them its source's image; on a heightmap each
	// sample and the decorations (those outside the authored slice gone,
	// each authored one's images put). The old ones into c (an undo's)
	struct SymCounts
	{
		size_t cells = 0, samples = 0, decor = 0;
		ss_ text() const
		{
			return itos(cells)+" cells, "+itos(samples)+" samples, "+
					itos(decor)+" decorations";
		}
	};
	SymCounts sym_copy(main_context::SceneReference ref,
			const symmetry::Config &cf, bool write, Change *c, const ss_ &who,
			bool decor_only = false);
	ss_ sym_parity_entities(const Entity &s, const symmetry::Config &cf);
	json::Value sym_state(const ss_ &scene);
	bool nest_ok(const Entity &n, ss_ &why);

	// An entity's node at its place in the world, and those under it
	void place_nodes(uint64_t id)
	{
		place_nodes(std::set<uint64_t>{id});
	}
	void place_nodes(const std::set<uint64_t> &ids);
	pv::Vector3DInt32 voxel_p(const Entity &e);
	static void extent(const json::Value &v, int out[3],
			int max = MAX_EXTENT);
	bool voxel_box(const Entity &e, const Instance &in, pv::Vector3DInt32 &o,
			int n[3], ss_ *why = nullptr);
	sv_<ss_> read_box(const Entity &e, const pv::Vector3DInt32 &o,
			const int n[3]);
	bool world_voxels_query(const ss_ &in, ss_ &out);
	sv_<pv::Vector3DInt32> owned_cells(const Entity &e);
	ss_ check_param(const json::Value &decl, const json::Value &v);
	static ss_ points_ok(const json::Value &v, const json::Value &values =
			json::Value(), bool crossing = false);
	static void polygon_box(json::Value &l);

	// An editor's coordinate: on a 1/16 cell's grid ([KIT] stage 4d: off
	// the voxels' own, kit/part's)
	static double grid(double v)
	{
		return std::round(v * 16) / 16;
	}
	static double norm_yaw(double a);
	static bool pos_ok(const json::Value &p);
	void migrate_params(const ss_ &type, int64_t from, json::Value &params,
			const ss_ &who, json::Value *dropped = nullptr);
	bool migrate_object(const Entity &e, Instance &in, const json::Value &pj);
	bool entity_from_json(const json::Value &j, Entity &e, ss_ &why);
	static ss_ clean_comments(const ss_ &s);
	static ss_ cut_utf8(const ss_ &s, size_t n);
	json::Value entity_json(const Entity &e);

	// [KIT_TEMPLATES] Host::opens_in_edit's first builder is yet to come
	bool m_open_tools = false;

	// [KIT_API_1] The game's script level, its composition's "api" (none:
	// from before, 1): what its own types are written for. Saving never
	// raises it
	int64_t m_api = interface::aitta::KIT_API;
	// [KIT_API_1] The composition's keys a newer Kit wrote (rest_of()'s),
	// written back
	json::Value m_comp_rest;
	static int64_t legacy_version(ss_ type);
	static int64_t file_version(const json::Value &file, const json::Value &c);
	static json::Value file_versions(const json::Value &file,
			const json::Value &es);
	bool load_composition(const json::Value &c, ss_ &why, const ss_ &by = "");

	// Whether an entity is the composition's: not made in play, no player
	static bool authored(const Entity &e)
	{
		return !e.made && e.kind != "player";
	}

	// What play moved goes back to: its row's place and turn
	static std::array<double, 6> home_of(const Entity &e)
	{
		return {{e.pos[0], e.pos[1], e.pos[2], e.yaw, e.pitch, e.roll}};
	}
	static void home_put(Entity &e, const std::array<double, 6> &h);
	json::Value authored_json(bool world = false);
	json::Value runtime_json(bool for_start = false);
	void runtime_from(Instance &in, const json::Value &s);
	void on_shutdown();

	// [KIT_EDIT_TICK] The composition's row, which commit() leaves to the
	// next tick (a big composition's took a quarter of an edit's tick), at
	// most every AUTHORED_SAVE_US: an edit's in the save a tick to a second
	// later. now: whatever the time (the stop)
	static const int64_t AUTHORED_SAVE_US = 1000000;
	void save_authored(bool now = false);
	void save_runtime();
	bool host(const Host &host, ss_ &why);
	void palette_add(const ss_ &t, bool starting);
	bool host_u(const Host &host, ss_ &why);
	void register_voxels(interface::VoxelRegistry *reg);
	bool register_material(interface::VoxelRegistry *reg, const ss_ &name,
			const json::Value &material, ss_ *why);
	void register_shapes(interface::VoxelRegistry *reg,
			const interface::VoxelDefinition &cube);

	json::Value voxel_type(const ss_ &name)
	{
		auto it = m_registered.find(world::material_of(name));
		return it == m_registered.end() ? json::Value() :
				it->second.properties();
	}
	static ss_ builder_author(const ss_ &name);
	void each_registry(std::function<void(interface::VoxelRegistry*)> f);
	void register_builder_voxel(const ss_ &name, const json::Value &row);

	// The save's: the uploaded textures served, the builders' types
	// registered, before a section is loaded (the save's names then
	// resolve to them)
	// [KIT_API_1] A row's "format" this Kit reads ("" none: one from
	// before)
	static bool format_ok(const json::Value &row, const char *format)
	{
		const json::Value &f = row.get("format");
		return f.is_undefined() || (f.is_string() && f.as_string() == format);
	}
	static ss_ unknown_voxel_field(const json::Value &row);
	// What a file's unknown behaviour field is refused as (what: "the voxel
	// type x/y", the field)
	static ss_ newer_field(const ss_ &what, const ss_ &field)
	{
		return what+" has a field this Buildat does not know, "+
				field.substr(0, 64)+": "+interface::aitta::kit_newer(what+"'s "+
				field.substr(0, 64), "does not read it");
	}
	void load_builder_voxels();
	void serve_texture(const ss_ &hash, const ss_ &png);
	std::set<ss_> texture_choices();
	json::Value voxel_palette();
	void make_voxel(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);

	// "kit:texture" (a PNG's bytes): a builder with the tools on uploads a
	// texture for their voxel types; answered with "kit:texture" (its
	// name, "kit/up/<hash>.png") or "kit:edit_refused". Decoded here and
	// saved again as a PNG: a client is sent only what decoded
	// [KIT_SESSIONS_1] in the sender's session
	void on_texture(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_texture_u(packet);
	}
	void on_texture_u(const network::Packet &packet);
	ss_ store_texture(const ss_ &d, ss_ &why,
			sm_<ss_, ss_> *pending = nullptr);
	void load_local_types();
	void import_local_types(const ss_ &dir);

	// "bike" is local/bike
	static ss_ local_name(const ss_ &s)
	{
		return s.find('/') == ss_::npos ? "local/"+s.substr(0, 80) :
				s.substr(0, 80);
	}
	ss_ local_refusal(const ss_ &name, const ss_ &source, const ss_ &client,
			bool cap = true);
	ss_ tools_rights(size_t peer);
	ss_ local_rights(size_t peer);
	ss_ types_session();
	bool get_local(const ss_ &name, json::Value &out, ss_ &why);
	typedef sv_<std::pair<uint64_t, json::Value>> EntityRows;
	ss_ local_used(const ss_ &name, const EntityRows &change = EntityRows());
	ss_ install_local(const ss_ &name, const json::Value &row, ss_ &what,
			bool strict = false, bool check = false);
	ss_ swap_local(const ss_ &name, const json::Value &row, bool strict,
			bool check = false);
	size_t local_swapped(const ss_ &name, const json::Value &row);
	size_t local_reloaded(const ss_ &name, const ss_ &by);
	static ss_ type_edits(const json::Value &edits, ss_ &source, ss_ &client);
	// (code: set once why is about the files, not who or when)
	bool put_local(Peer &p, const ss_ &name, bool del, const ss_ &source,
			const ss_ &client, ss_ &what, ss_ &why, bool check = false,
			bool *code = nullptr);
	sm_<ss_, int64_t> m_type_slow;
	// [KIT_DRAFT_TYPES] when an account's next draft may get types of its own,
	// and what the last put cost in the drafts that follow the game's
	sm_<ss_, int64_t> m_own_box_next;
	int64_t m_follow_us = 0;
	bool undo_local(const Change &c, Peer &p, ss_ &why);
	typedef sv_<std::pair<ss_, json::Value>> TypeRows;
	bool types_in(const TypeRows &types, const EntityRows &change, TypeRows &was,
			ss_ &why);
	ss_ types_out(const TypeRows &types, TypeRows &was);
	// (held: local_swapped()'s rows wait for write_types())
	TypeRows m_type_writes;
	bool m_type_writes_held = false;
	void write_types(bool composition);
	std::map<uint64_t, json::Value> rows_on(const std::set<ss_> &types);
	void undo_rows(const std::map<uint64_t, json::Value> &was,
			const std::set<ss_> &types, EntityRows &before);
	void on_type(const network::Packet &packet);
	void load_packages();
	void add_package(const ss_ &name, const json::Value &r);

	// "kit:package" (the Aitta it came from, a 0 byte, a release's .sig,
	// a 0 byte and its zip, as the Aitta serves them): a builder with the
	// tools on installs a Kit package, or a newer version of one. Answered
	// with "kit:package", {"ok": true, "what"} or {"ok": false, "why"}
	// [KIT_SESSIONS_1] in the sender's session
	void on_package(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_package_u(packet);
	}
	void on_package_u(const network::Packet &packet);
	ss_ take_package(const ss_ &by, const json::Value &sig, const ss_ &zip,
			const ss_ &aitta, bool loopback_ok);
	ss_ package_label(const ss_ &id, const ss_ &what = "");
	ss_ shown(const ss_ &n);

	// [AITTA_KEY_IDENTITY] The vouch for a package, asked of the Aitta its
	// installing client named, on a thread (vouch_guarded() narrows where
	// it goes); once per package and key, again after VOUCH_AGAIN_US where
	// it was not reached. The server's "kit_vouch" setting: "" asks any
	// Aitta a client names, "none" none, else the Aittas (origins) it
	// lists, comma-separated
	static const int64_t VOUCH_AGAIN_US = 60 * 1000000LL;
	void ask_vouch(const ss_ &id, bool loopback_ok);
	bool vouch_listed(const ss_ &aitta);
	void vouch_thread(const ss_ &id, const ss_ &aitta, const ss_ &key,
			const ss_ &author, bool loopback_ok);
	void take_vouches();
	static void resolve_names(json::Value &v, const sm_<ss_, ss_> &keys);
	ss_ install_package(const ss_ &by, const json::Value &sig,
			sm_<ss_, ss_> &files, const ss_ &aitta, bool loopback_ok);
	json::Value credits();
	void export_package(size_t peer, const Peer &p,
			std::function<void(const ss_&)> refuse);
	bool prefab_export(const Peer &p, const ss_ &as, json::Value &j,
			ss_ &why);
	static ss_ json_line(const json::Value &v);

	static ss_ base64(const ss_ &d)
	{
		return accounts::mcp::base64(d);
	}
	static bool unbase64(const ss_ &s, ss_ &out);
	static ss_ plain_id(const ss_ &s, const char *def);
	static ss_ title_cut(ss_ title);
	ss_ game_of(const ss_ &author, bool keep = false);
	void take_game(const ss_ &dir);
	void export_head(sv_<std::pair<ss_, ss_>> &files, const ss_ &kind,
			const ss_ &author, const ss_ &name, const ss_ &title, const ss_ &what,
			const ss_ &game);
	bool project_files(const Peer &p, sv_<std::pair<ss_, ss_>> &files,
			ss_ &why);
	ss_ levels_text(bool rest = false);
	bool export_entities(const json::Value &es, ss_ &comp, ss_ &why);
	void world_stand_in(const std::set<uint64_t> &scenes, int64_t &next,
			ss_ &comp);
	std::map<ss_, ss_> own_rows();
	void export_rows(sv_<std::pair<ss_, ss_>> &files,
			const std::set<ss_> *used);
	size_t hm_decor_edits(json::Value &hm, json::Value &decor);
	bool world_edits(World &wd, json::Value &o, size_t &cells_n,
			size_t &samples_n);
	static void edits_file(sv_<std::pair<ss_, ss_>> &files,
			const json::Value &scenes);
	static bool export_caps(const sv_<std::pair<ss_, ss_>> &files, ss_ &why);
	sv_<ss_> entity_params(const ss_ &type);
	bool scene_files(const ss_ &author_in, const ss_ &scene,
			sv_<std::pair<ss_, ss_>> &files, ss_ &why);
	void export_scene(size_t peer, const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);

	// "kit:scene": a scene package's zip (a file the builder picked), or the
	// Aitta it came from, a 0 byte, its release's .sig, a 0 byte and its zip
	// (the palette's New tab, the signature checked as a Kit package's): a
	// builder with the tools on adds its scene to the project, Stopped
	// (import_scene()). Answered with "kit:scene", {"ok": true, "what",
	// "scene", "game", "dropped": [what was left out], "kept": [its types
	// the project's own were kept over]} or {"ok": false, "why"}
	void on_scene(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_scene_u(packet);
	}
	void on_scene_u(const network::Packet &packet);
	ss_ add_scene_data(size_t peer, const ss_ &d_in, json::Value &a,
			ss_ parent = "", bool dup = false);
	ss_ duplicate_scene(size_t peer, ss_ scene, json::Value &a);
	ss_ import_scene(Peer &p, size_t peer, const ss_ &dir, const ss_ &aitta,
			const json::Value &sig, json::Value &a, const ss_ &parent,
			bool dup = false);
	void export_project(size_t peer, const Peer &p,
			std::function<void(const ss_&)> refuse);

	// ---- [KIT_SERVER_PUBLISH] Publishing as the server, and installing
	// through it (kit_plan 4z20 (10)). The server has one key, which an
	// admin makes on the Publishing page (Workbench's Server window,
	// Admin): in Kit's own save "_kit" (its directory's publish.key, made
	// 0600 and refused when others may read it; never in a log, a packet
	// or an export), whose store "publish" has "author" (the name the
	// Aittas bind the key to), "aittas" (the admin's list, trusted as
	// typed: the Aittas the server publishes to and fetches from, no
	// other) and "log/<time>", a row a release ({time, builder, package,
	// version, sha256, aitta}). Who may publish: an admin, and an account
	// with the privilege "publisher" (accounts' set_priv), checked here at
	// each publish. A release is the server's (its author, its key), its
	// meta.json's published_by the builder's account (and Starport ID),
	// its LICENSE naming the builder as the work's author. Each network
	// step on a thread (pub_thread()), its end on Kit's (take_pub_jobs()).
	// simplified: detached threads, as the vouch's: a module unloaded
	// while one runs (hot reload, off by default) leaves it running
	struct PubJobs {
		std::mutex m;
		sv_<std::function<void()>> done;
	};
	sp_<PubJobs> m_pub_jobs = std::make_shared<PubJobs>();
	storage::Save *m_pub_save = nullptr;
	// Each listed Aitta's word on the key: "" bound to the author, else why
	// not ("asking..." while asked)
	sm_<ss_, ss_> m_pub_bound;
	// Who has the Publishing page or a publish form open (told again as
	// the Aittas answer)
	std::set<size_t> m_pub_open;
	static const size_t PUB_LIST_MAX = 8 << 20, PUB_TEMPLATE_MAX = 64 << 20;
	static const long PUB_TIMEOUT_S = 20;
	void pub_thread(std::function<std::function<void()>()> work);
	void take_pub_jobs();
	storage::Store* pub_store();
	ss_ pub_get(const ss_ &key);

	ss_ pub_key_path()
	{
		return pub_store() ? m_pub_save->path()+"/publish.key" : ss_();
	}
	ss_ pub_key(ss_ &why);

	ss_ pub_public()
	{
		ss_ why;
		const ss_ k = pub_key(why);
		return k.empty() ? ss_() : interface::aitta::public_of(k);
	}
	static bool pub_name_ok(const ss_ &s);
	ss_ pub_keygen(const ss_ &author, const ss_ &by);
	sv_<ss_> pub_aittas();
	ss_ pub_listed(const ss_ &aitta);
	bool may_publish(size_t peer, ss_ *account = nullptr);
	void pub_check(bool again);
	static ss_ pub_raise(const ss_ &v);
	json::Value pub_log();
	void send_publishing(size_t peer);
	void on_publishing(const network::Packet &packet);

	static const char *const* pub_licences()
	{
		static const char *const L[] = {"CC0-1.0", "CC-BY-4.0", "CC-BY-SA-4.0",
				"MIT", "LicenseRef-All-rights-reserved", nullptr};
		return L;
	}
	static const char *const* experimental_names();
	ss_ pub_experimental(const sv_<std::pair<ss_, ss_>> &files);
	void pub_warn_experimental(size_t peer, const Peer &p,
			const sv_<std::pair<ss_, ss_>> &files);
	void server_publish(size_t peer, Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);

	// [KIT_AGENTS] A tool whose answer comes from a thread: the HTTP
	// request it came in, answered by mcp_answer() (on_http() keeps it when
	// m_mcp_defer is set; late, said past 8 s, empty: a publish's)
	accounts::mcp::Waits m_mcp_waits;
	size_t m_mcp_defer = 0;
	ss_ m_mcp_late;

	void pub_wait(size_t peer)
	{
		if(agent_of(peer))
			m_mcp_defer = peer;
	}

	// [KIT_AGENT_VISUALS] with pngs: the text and the pictures (get_view)
	void mcp_answer(size_t peer, const ss_ &text, bool failed,
			const sv_<ss_> &pngs = sv_<ss_>())
	{
		m_mcp_waits.answer(m_server, peer, text, failed, pngs);
	}
	void pub_answer(size_t peer, const ss_ &packet, const json::Value &a,
			const ss_ &text, bool failed);
	static json::Value pub_list(const ss_ &aitta, const ss_ &kind);
	void aitta_list(size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	static std::pair<ss_, ss_> pub_fetch(const ss_ &aitta, const ss_ &sha,
			size_t max_bytes);
	void aitta_install(size_t peer, Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	ss_ agent_publish_log(size_t peer, bool &failed);
	json::Value import_export(const ss_ &dir);
	void import_rows(const ss_ &dir, bool keep, size_t &textures,
			size_t &took, size_t &left, size_t &kept,
			std::set<ss_> *differ = nullptr);
	static ss_ edits_refusal(const json::Value &edits);
	json::Value read_edits(const ss_ &dir, ss_ *why = nullptr);
	void import_hm(const json::Value &edits, size_t &samples, size_t &decors);

	// [KIT_PROJECT_EXPORT] edits.bin's cells into their Worlds, the World
	// started: each section the generator's, the cells over it, generated
	// (no generator over it after) and written (altered: the export's again)
	// [KIT_SCENE_ADD_LIVE] Sections import_cells() puts in a few a tick:
	// each generated, its cells over it
	struct CellJob {
		ss_ scene;
		std::tuple<int, int, int> section;
		sv_<std::array<int64_t, 4>> cells;
	};
	std::deque<CellJob> m_cell_jobs;
	static const size_t CELL_JOBS_PER_TICK = 2;
	size_t cell_jobs_of(const ss_ &scene);
	void put_sections(World *wd, const sv_<CellJob> &jobs);
	void cell_jobs_tick();
	void import_cells(const json::Value &edits, bool later = false);

	// A scene's edits.bin cells ({names, cells}) by section, as words of
	// this World's (false: none to read); put: those taken, left: refused
	typedef std::map<std::tuple<int, int, int>, sv_<std::array<int64_t, 4>>>
			CellsBy;
	bool edit_cells(World *wd, const json::Value &sj, CellsBy &by, size_t &put,
			size_t &left);
	json::Value world_params();
	void warn(const ss_ &text);
	bool make_scene(const ss_ &name, ss_ &why);
	uint64_t scene_id(const ss_ &name);
	// [KIT_ENT_PERF] The scenes by name (the first in id order) and each
	// entity's children with no position (in id order): scene_id's,
	// env_at's, scene_instance's and hud_rules' lookups. Made once a
	// m_scan_gen (a tick, a run, a session) and again after an entity is
	// added, removed or moved under another outside those (scene_moved()).
	// Each was a scan of every entity, 4 us at 1000 entities, and a steered
	// entity's or a body's movement made about 6 of them a tick
	struct SceneIndex
	{
		sm_<ss_, uint64_t> by_name;
		sm_<uint64_t, sv_<uint64_t>> loose;
	};
	SceneIndex m_scene_index;
	uint64_t m_scene_gen = 0;
	const SceneIndex& scene_index();
	void scene_moved(){ m_scene_gen = 0; }
	// (read while nothing adds, removes or moves an entity)
	const sv_<uint64_t>& scene_loose(uint64_t parent);

	World *world_named(const ss_ &scene)
	{
		auto it = m_worlds.find(scene);
		return it == m_worlds.end() ? nullptr : &it->second;
	}
	World *world_at(main_context::SceneReference ref);

	// A peer's scene's World, the main one's for a peer not placed
	World *world_of_peer(size_t peer)
	{
		auto it = m_peers.find(peer);
		World *w = it == m_peers.end() ? nullptr : world_named(it->second.scene);
		return w ? w : m_w;
	}

	// The save's row of the current World: the main scene's by its old
	// name, another's with ":<scene>"
	ss_ world_row(const ss_ &base)
	{
		return m_w->name == m_host.world_scene || m_w->name.empty() ? base :
				base+":"+m_w->name;
	}
	bool migrate_root_world();
	bool material_json(const ss_ &id, json::Value &out, ss_ &pin, ss_ &why,
			int depth = 0);
	ss_ set_breaks(const ss_ &id, const json::Value &set);
	bool material_set(const ss_ &id, world::MaterialSet &out, ss_ &pin,
			ss_ &why);
	bool host_world(ss_ &why);
	bool host_world_of(const ss_ &name, ss_ &why);
	bool world_check(const ss_ &by);
	bool world_check_one(const ss_ &by);
	static ss_ set_refusal(const world::Params &p, const world::MaterialSet &ms);

	// [KIT_TERRAIN_FLATTEN] The parts a noise ground flattens round: the
	// authored entities of the World's scene with a look (look_zone(), at
	// rest) whose box reaches within FLAT_BAND of the flat level; their
	// boxes on x and z.
	// simplified: taken as the World generates (its parameters changed, a
	// start, a regeneration): a part placed or moved later is flattened
	// round at the next. A box is its look's world bounds (a turned wall's
	// is wider than the wall); voxel objects and prefabs' voxels are not parts
	static constexpr double FLAT_BAND = 3;
	sp_<const world::Flatten> flatten_boxes(const world::Params &p);
	bool apply_world(const json::Value &params, const ss_ &by, bool first,
			ss_ &why);
	static ss_ ground_key(const json::Value &params);
	void apply_sky(bool on, const ss_ &by);

	// The loaded sections' relight, a slice a tick (a section is a quarter
	// of a million voxels: 8 of them at once were a 2.5 s step); each
	// commit sends what is done. Until then a section wears its old light
	// (none: dark until it is relit)
	static constexpr int64_t SKY_RELIGHT_BUDGET_US = 20000;
	void sky_relight_tick();
	void send_sky(int64_t peer, bool relit = false);
	void set_world_generator(const world::Params &p, const world::Ids &ids,
			up_<world::Heights> h, int lo, int hi);
	void regenerate(const ss_ &by, bool seams_named = true);
	up_<world::Generator> diff_generator();
	bool section_diff(voxelworld::Instance *w, world::Generator &g,
			const pv::Vector3DInt16 &s, size_t &n,
			std::map<std::tuple<int, int, int>, uint32_t> *out = nullptr);
	void send_edited(size_t peer);
	void regenerate_sections(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void try_input(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse, bool dry = false);

	// [KIT_SIGNALS_LIVE] {"op": "watch", "id": n}: this builder is shown what
	// entity n's outputs emit in their session ("kit:fired", at most every
	// WATCH_EVERY_US); 0 stops. Nothing is kept or done while nobody watches.
	// simplified: an output's last value of the period, from any player; a
	// per-player view of it is the upgrade
	struct SignalWatch {
		struct Fired {
			ss_ value;
			int n = 0;
		};
		uint64_t session = 0;
		uint64_t id = 0;
		std::map<std::pair<size_t, ss_>, Fired> fired;
		int64_t sent = 0;
	};
	std::map<size_t, SignalWatch> m_watches;
	void watch_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void watch_fired(uint64_t id, size_t comp, const ss_ &output,
			const json::Value &value);
	void watch_flush();

	// [KIT_HM_ORIGIN] A heightmap's sample (0, 0) as a world cell
	static int hm_ox(heightmap::Instance *map)
	{
		return (int)std::floor(map->get_size().origin_x + 0.5f);
	}
	static int hm_oz(heightmap::Instance *map)
	{
		return (int)std::floor(map->get_size().origin_z + 0.5f);
	}

	// ---- [KIT_HEIGHTMAP_REGEN_LOSS] A heightmap's edited samples
	// (World::hm_edits): the terrain tools mark what they write, a
	// regeneration generates the rest and puts them back over it, the
	// generated ones within HM_BLEND of them blended toward them

	static int floor_div(int a, int b)
	{
		return a >= 0 ? a / b : -((-a - 1) / b) - 1;
	}
	void hm_edits_load();
	void hm_edits_save();
	void hm_mark(int x, int z, bool edited, float h,
			const heightmap::Weights &w, Change *c);
	float hm_blended(world::Heights &h, int x, int z,
			std::map<std::pair<int, int>, float> &deltas);
	void hm_overlay(heightmap::Instance *map, world::Heights &h);
	static void clear_rows(storage::Store *st, const ss_ &prefix);
	static void copy_rows(storage::Store *st, const ss_ &from, const ss_ &to);
	void hm_flush();
	void hm_backup();
	bool world_entity(uint64_t &id, size_t &comp);
	bool hm_restore(const ss_ &by, ss_ &why);
	void regenerate_heightmap(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	static int hm_chunk(const world::Params &p);
	bool apply_heightmap(const world::Params &p, world::Heights &h,
			const sv_<int> &layers, const world::Ids &ids, bool again,
			bool first, uint32_t &hash, ss_ &why);
	voxel_objects::Instance* decor_instance();
	bool decor_model(const ss_ &name);
	static bool is_free(const Entity &e);

	// The solid cells merged along x, z, then y, in the object's frame (a
	// cell's middle its whole coordinates). simplified: past MAX_FREE_BOXES the
	// model's whole box, a warning said; a sweep through a grid in the object's
	// frame is the upgrade
	static const size_t MAX_FREE_BOXES = 4096;
	struct FreeCells
	{
		int n[3], a[3];
		sv_<char> solid;
		char& at(int x, int y, int z)
		{
			return solid[(size_t)x + (size_t)n[0] * ((size_t)z + (size_t)n[2] * y)];
		}
	};
	static void free_boxes(FreeCells &g, sv_<float> &out);
	void drop_free_models(const ss_ &of);
	void free_model(voxel_objects::Instance *vo, main_context::SceneReference ref,
			const ss_ &model, const json::Value &vx);
	void sync_free_objects();
	void free_bodies_tick();

	// ---- [KIT_AIRSHIPS] Voxels on a free object in play (kit_plan 4s stage 1)

	static ss_ own_model(uint64_t id)
	{
		return "kitown_"+itos(id);
	}
	static void cell_shape(interface::VoxelRegistry *reg, interface::VoxelTypeId id,
			uint8_t param, bool &solid, sv_<float> &shape);
	bool own_grid(const Entity &e, OwnGrid &g, ss_ &why);
	void own_rebuild(uint64_t id, OwnGrid &g);

	// Each tick: the copy waiting longest made again, at most one in OWN_REBUILD_GAP
	// for all of them (the budget: about one collision and mesh rebuild a second
	// shared by every ship, kit_plan 4s). simplified: a fixed gap, not a measured
	// cost; a cost per rebuild against a time budget is the upgrade if ships get
	// dear
	static constexpr int64_t OWN_REBUILD_GAP = 500000;
	void own_tick();
	const Instance* hull_of(const Entity &e);
	ss_ team_name(uint64_t team);
	uint64_t team_of_player(uint64_t player);
	Instance* wallet_of(uint64_t player);

	// "kit:obuild" {"id", "cell": [x, y, z] (the entity's frame: a cell's middle
	// its whole coordinates), "voxel" (a name, "air" digs), "param", "tint"}: a
	// placed peer's place or dig on a free object, its kit/hull's rules first.
	// Refused: told why
	void on_obuild(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_obuild_u(packet);
	}
	void on_obuild_u(const network::Packet &packet);
	OwnGrid* own_of(const Entity &e, ss_ &why);
	size_t hull_comp(const Entity &e);
	interface::VoxelRegistry* registry_of(const Entity &e);
	void ship_cell_stats(interface::VoxelRegistry *reg, interface::VoxelTypeId id,
			double &mass, double &tough);
	double ship_mass(uint64_t id, OwnGrid &g);
	json::Value ship_parts(uint64_t id);
	bool mount_part(const Entity &root, OwnGrid &g, int i, const ss_ &name,
			const ss_ &by, ss_ &why);
	void drop_mounts(uint64_t root, OwnGrid &g, const sv_<int> &cells, const ss_ &by);
	void ship_damage(uint64_t root, const sv_<std::pair<int, double>> &hits,
			const ss_ &by, const ss_ &what);
	void ship_destroy(uint64_t root, OwnGrid &g, const sv_<int> &gone, const ss_ &by,
			const ss_ &what);
	void ship_lost(uint64_t root, const ss_ &by, const ss_ &why);
	uint64_t ray_ship(main_context::SceneReference sref, const double o[3],
			const double d[3], double max, uint64_t skip, double &t, int &cell);

	// A blast's damage on the ships near it: a cell within radius takes power *
	// (1 - distance / radius) * BLAST_SHIP_DAMAGE (a blast of power 1 at its
	// middle a shot's 10)
	static constexpr double BLAST_SHIP_DAMAGE = 10;
	void ships_blast(main_context::SceneReference sref, const double at[3],
			double radius, double power, const ss_ &by, const ss_ &who);
	void radars_tick();
	void repair_ships(uint64_t player);
	void decor_object(Decor &d);

	// Where a decoration stands on the map: a little into the ground, so
	// a slope shows no gap under it
	float decor_y(heightmap::Instance *map, float x, float z)
	{
		return map->height_at(x, z) - 0.35f;
	}
	uint64_t add_decor(const ss_ &structure, float x, float y, float z,
			float yaw);
	void remove_decor(uint64_t id);
	void save_decor();
	uint32_t decor_hash();
	ss_ decor_pick(heightmap::Instance *map, const world::BiomeIds &b,
			const sv_<world::StructIds> &structs, uint32_t seed, int x, int z,
			double mult, float &yaw);
	void decor_clear();
	void decor_start(const world::Params &p, const world::Ids &ids,
			bool generated);
	void reseat_decor(int x0, int z0, int x1, int z1);
	bool make_brush(voxelworld::Instance *w, world::Brush &br, ss_ &why);
	ss_ describe_column(voxelworld::Instance *w, world::Brush &br, int x,
			int z, int hi, int lo);
	void terrain(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	ss_ terrain_voxels(Peer &p, const ss_ &tool, double fx, double fy,
			double fz, double fx1, double fz1, int r, double s, double level,
			const ss_ &biome, Change *c, ss_ &why);

	// The heightmap's layer each biome role's voxel is (-1: none)
	int layer_of(const world::Biome &b, const char *role)
	{
		auto m = m_w->materials.voxels.find(m_w->materials.resolve(b, role));
		return m == m_w->materials.voxels.end() ? -1 : m->second.layer;
	}
	ss_ terrain_heightmap(Peer &p, const ss_ &tool, double fx, double fy,
			double fz, double fx1, double fz1, int r, double s, double level,
			const ss_ &biome, Change *c, ss_ &why, bool area = false,
			double amount = 0);
	bool region_cells(voxelworld::Instance *w, const json::Value &cfg,
			std::unordered_map<int64_t, interface::VoxelTypeId> &out,
			ss_ &why);
	json::Value regions_now();
	void regions_sync(Change *back, const ss_ &by);
	void region_sync_one(Change *back, const ss_ &by);
	void undo_terrain(const Change &c, const Peer &p);
	void voxel_info(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void body_ray(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void edit_voxel(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);

	// [KIT_AGENT_NEXT_2] 4: a box of voxels at once (an agent's edit_voxels),
	// {"op": "region", "action", "at", "size", ...}: fill (voxel, param,
	// tint), hollow (its shell voxel, else the shell as it is; the inside
	// air), clear, replace (voxel's cells with `with`), copy (into the
	// builder's clipboard, voxels only), paste (the clipboard's low corner
	// at `at`, turned `turn` degrees about it; air: its air cells too) and
	// move (to `to`, likewise; the box cleared first). The sections it
	// touches are loaded first, MAX_REGION_LOADS a call as get_voxels
	// loads them: while one is generated, nothing is written. One undo;
	// cells past a heightmap's map skipped, counted.
	// simplified: written straight as a prefab's voxels are (set_id): an
	// owned voxel's owner is not asked
	// 32 a side: a call's stall ~30-55 ms, its undo entry ~2 MB (64: ~200-430
	// ms and ~17 MB, a stack of them near a GB)
	static const int MAX_REGION_SIDE = 32;
	static const int64_t MAX_REGION_CELLS = (int64_t)MAX_REGION_SIDE *
			MAX_REGION_SIDE * MAX_REGION_SIDE;
	static const int MAX_REGION_LOADS = 8;
	void region_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void pattern_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void world_load_points();
	void world_peer(size_t peer, const ss_ &scene, double x, double y,
			double z);

	void scene_spawn(const ss_ &scene, double &x, double &y, double &z)
	{
		WorldScope ws(m_w, scene.empty() ? nullptr : world_named(scene));
		world_spawn(x, y, z);
	}
	void world_spawn(double &x, double &y, double &z);
	void valleys_query(world::Heights &h);
	void find_spawn(world::Heights &h, const world::Ids &ids);
	void on_generated(const worldgen::SectionGenerated &e);
	void on_gen_queue(const worldgen::QueueModifiedEvent &e);
	void fresh(Instance &in);
	void state_defaults(Instance &in);
	uint64_t ensure_player(const ss_ &name);
	void load_players(const json::Value &rt, const json::Value &old_aside);
	void load_round(const json::Value &rt);
	uint64_t player_id(const ss_ &by);
	ss_ player_of(const ss_ &by);

	// A player's `by`: "player:<their entity's id>"
	ss_ by_of(const ss_ &name)
	{
		return "player:"+itos(ensure_player(name));
	}

	// A `by` as the app gives it ("player:<name>", as a routed voxel write
	// carries it) as Kit's: "player:<id>"
	ss_ norm_by(const ss_ &by)
	{
		if(player_id(by) || by.compare(0, 7, "player:") != 0 || by.size() == 7)
			return by;
		return by_of(by.substr(7));
	}

	// `by` as a log says it: "player:7 (kitboss)"
	ss_ by_text(const ss_ &by)
	{
		const uint64_t id = player_id(by);
		return id ? by+" ("+m_entities[id].name+")" : by;
	}
	Instance* own_inventory(uint64_t player);
	uint64_t scene_entity(const ss_ &scene);
	void place_player(Peer &p);
	void unplace_player(uint64_t id);
	void away_runs(const Entity &pe);
	void clear_migrated();

	static int div_floor(int32_t a, int b)
	{
		return (int)std::floor((double)a / b);
	}
	json::Value look_of(const Instance &in, const json::Value &decl);
	double use_range_of(const Instance &in);
	json::Value show_of(const Entity &e);
	bool under_parallax(const Entity &e);
	bool under_piece(const Entity &e);
	Instance* board_of(Entity &e);
	Instance* rules_of(Entity &e);
	void board_tops(const Entity &e, ss_ &o);
	void board_lit(const Entity &e, const Instance &in, ss_ &o);
	json::Value told_state(const Instance &in);

	// [KIT_NESTING] The entity a positioned one is under (0: a scene)
	uint64_t parent_node_id(const Entity &e)
	{
		auto it = m_entities.find(e.parent);
		return it != m_entities.end() && it->second.has_pos ? e.parent : 0;
	}
	void root_node_in(Entity &e, const ss_ &name,
			main_context::SceneReference ref, const ss_ &show);
	void root_ui_into(const ss_ &name, main_context::SceneReference ref);
	void make_node(Entity &e);
	void replicate_state(const Entity &e, size_t comp, const ss_ &key);
	void send_mine(size_t peer, const Entity &e, size_t comp, const ss_ &key,
			json::Value *batch = nullptr);
	void send_all_mine(size_t peer);
	size_t drop_per_player(const std::function<bool(const ss_&)> &gone);
	void drop_body_state(const ss_ &by)
	{
		drop_per_player([&](const ss_ &k){ return k == by; });
	}
	const json::Value& ui_of(const Instance &in);
	// Its kind ("": none); "cover" for a panel of `screen` "cover"
	// ([KIT_UI_COVER]: pressed as a button is)
	ss_ ui_kind(const Instance &in);
	bool ui_visible(uint64_t id, uint64_t player, int depth = 0);
	void own_voxels();
	void queue_run(const Run &r);
	json::Value listed_scenes(const Entity *of = nullptr);
	ss_ actor_scene(const ss_ &by);
	uint64_t named_in_scene(const ss_ &name, const ss_ &by, ss_ &why);
	void deliver(uint64_t to, const ss_ &input, const json::Value &value,
			const ss_ &by, int hops, uint64_t from = 0, const ss_ &output = "",
			bool not_kit = false);
	ss_ request_of(const Entity &e, const Instance &in, const Run &r);
	int64_t run(const Run &r);
	std::set<uint64_t> reach(const Entity &e, size_t comp, const ss_ &by);
	sm_<ss_, std::set<uint64_t>> linked_in(uint64_t id);
	sv_<uint64_t> teams_of(const Entity &e);
	bool made_head(const Entity &x, uint64_t maker, size_t comp);
	sv_<uint64_t> group_of(uint64_t id, size_t max = MAX_PREFAB);
	std::map<ss_, size_t> copy_sizes(const Entity &e, size_t comp);
	size_t made_count();
	json::Value free_root_row(const json::Value &pf, const ss_ &name, uint64_t id,
			uint64_t parent, const double base[3]);
	void root_components(const json::Value &pf, json::Value &comps);
	void spawn(uint64_t maker, size_t comp, const ss_ &by, const json::Value &s);
	void live_generate(uint64_t maker, size_t comp, const ss_ &by,
			const json::Value &s);
	void live_built(uint64_t maker, size_t comp, const ss_ &by, uint64_t id,
			size_t ci, bool built, json::Value &pf, const ss_ &why, int64_t t0);
	void run_now(uint64_t id, const char *handler, const ss_ &by);
	void remove_entity(uint64_t maker, size_t comp, const ss_ &by, uint64_t id);
	const json::Value* prefab(const ss_ &name);
	bool check_prefab(const json::Value &j, ss_ &why, size_t max = MAX_PREFAB);
	static bool check_voxels(const json::Value &v, ss_ &why);
	static void turn_cell(int &x, int &z, int k);
	static void turn_offset(double &x, double &z, int k);
	static bool is_shape(const ss_ &name);
	json::Value read_voxels(main_context::SceneReference ref,
			const int o[3], const int n[3], const int base[3], bool air,
			ss_ &why, size_t *solid = nullptr, int k = 0);
	void write_voxels(const json::Value &vox, main_context::SceneReference ref,
			const int base[3], int k, Change &nc, const ss_ &who,
			size_t &written, size_t &missing, size_t &unknown);
	void clear_voxels(main_context::SceneReference ref, const int o[3],
			const int n[3], Change &nc, const ss_ &who, size_t &cleared,
			size_t &missing);
	static void placed_box(const json::Value &vx, const int base[3], int k,
			int o[3], int n[3]);
	bool root_frame(const Entity &e, int base[3], int &k, ss_ &why);
	void load_prefab_palette();
	void first_place(const sv_<uint64_t> &ids, double base[3]);
	json::Value group_prefab(const sv_<uint64_t> &ids, const double base[3],
			uint64_t frame = 0,
			const std::map<uint64_t, int64_t> *numbers = nullptr);
	void instantiate(const json::Value &pf, const ss_ &name, uint64_t scene,
			const double base[3], uint64_t first, sv_<json::Value> &out,
			int turn = 0, const std::map<int64_t, uint64_t> *fixed = nullptr);
	bool place_prefab(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why);
	static bool needs_place(const json::Value &pf);

	// [KIT_PREFAB_ROOT] The version a prefab's voxels last changed in
	static int64_t voxels_version(const json::Value &pf)
	{
		return json::jint(pf, "voxels_version", json::jint(pf, "version", 1));
	}
	bool box_arg(const json::Value &j, int o[3], int n[3], ss_ &why);
	bool group_with_voxels(const json::Value &j, const Peer &p,
			sv_<uint64_t> &group, json::Value &pf, ss_ &why);
	void copy_op(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	bool group_arg(const json::Value &j, sv_<uint64_t> &group, ss_ &why,
			bool positionless = false);
	bool under_one_of(uint64_t id, const std::set<uint64_t> &ids);
	bool move_group(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why);
	bool duplicate(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why);
	int depth(uint64_t id);
	static ss_ prefab_author(const Peer &p);
	Entity* root_arg(const json::Value &j, const char *key, ss_ &why);
	bool save_prefab(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why);
	bool stamp(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why);
	bool detach_prefab(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why);
	bool reset_param(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why);
	bool row_prefab_renamed(json::Value &row, const ss_ &from, const ss_ &to);
	ss_ prefab_named_by(const ss_ &name);
	const json::Value* own_prefab(const Peer &p, const ss_ &name, ss_ &why);
	void rename_prefab(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void delete_prefab(Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	// ---- [KIT_GENERATORS] Generators: a type with on_build makes its own
	// children from its parameters, in the editor (api.h)

	// (4z37f) Each generator's last run (get_state's and the editor's
	// generators): when, by whom, its children (kept, gone), its log or why
	// it was refused; live: a round's c:generate.
	// simplified: in memory, gone at a restart
	struct GenRun
	{
		int64_t t = 0, us = 0;
		ss_ by, why;
		bool ok = false, live = false;
		size_t children = 0, kept = 0, gone = 0;
		json::Value log;
	};
	std::map<uint64_t, GenRun> m_gen_runs;
	uint64_t m_force_build = 0;
	size_t m_rb_rows = 0, m_rb_kept = 0, m_rb_gone = 0;
	json::Value m_build_log = json::array();
	bool is_generator(const Entity &e);
	json::Value generators_json(const ss_ &only_scene = "*");
	bool build_of(const Entity &e, size_t comp, json::Value &pf, ss_ &why,
			int64_t *spent_out = nullptr);
	void generating(const ss_ &gen_scene, bool on);
	bool build_answer(const Entity &e, size_t comp, const ss_ &answer,
			json::Value &pf, ss_ &why);

	// ---- [KIT_BUILD_SLICED] (kit_plan 4z37p) A generator's build across
	// ticks: on_build in a coroutine of the box's ("B"), its count hook
	// yielding it after BUILD_SLICE_MS. The first slice runs at once: a
	// build that ends there is as it always was (the edit with it, or
	// refused). One that does not goes on a slice a tick (builds_tick(), the
	// builds under way in turn, one a tick), its children applied at once as
	// it ends, never half of them:
	// - an edit's: the edit is made at once, the generator's children as they
	//   were ("Generating..." in its scene); as the build ends, the op
	//   "build" again with its answer (m_landing), one undo with the edit
	//   (sliced_steps()). Refused (on_build's error, BUILD_CAP), the edit is
	//   undone if it is still its builder's last, and the builder told. An
	//   edit building the same generator again drops the one under way, the
	//   two edits one undo; an undo of the edit drops it;
	// - a round's (c:generate): made as it ends, if the round is that one.
	// Each builder's allowance charged a slice at a time.
	// simplified: one build's slice a tick, whoever's; a round's live build
	// lands that many ticks later
	struct SlicedBuild
	{
		uint64_t n = 0, id = 0, session = 0, box = 0;
		size_t comp = 0;
		// its type and parameters as built, its request, its scene
		ss_ key, request, scene, answer;
		int64_t spent = 0, t0 = 0, slices = 0, tick = 0, gap = 0, worst = 0;
		// An edit's: its builder, op, what it said, undo step (bound by
		// commit()), the step of the build it replaced (joined), the ids
		// before and after; mcp: its agent's answer waits for it
		size_t peer = 0;
		ss_ by, op, what;
		bool bound = false, mcp = false;
		uint64_t step = 0, joins = 0, next0 = 0, next1 = 0;
		// A round's: its maker, the c:generate's, the round (its start)
		bool live = false;
		uint64_t maker = 0;
		size_t maker_comp = 0;
		ss_ maker_by;
		int64_t round = 0;
	};
	std::deque<SlicedBuild> m_sliced;
	uint64_t m_sliced_n = 0, m_change_serial = 0;
	int64_t m_tick_n = 0, m_tick_at = 0;
	// The edit under way (on_edit()): its peer (0: none; a build outside an
	// edit is one call, as one with m_build_sync), op and next id before it
	size_t m_edit_peer = 0;
	ss_ m_edit_op;
	uint64_t m_edit_next0 = 0;
	int m_build_sync = 0;
	const SlicedBuild *m_landing = nullptr;
	// [KIT_EDIT_TICK] The editors whose state is to send, by session
	std::set<std::pair<uint64_t, size_t>> m_state_due;
	void send_due_states();

	ss_ build_key(const Entity &e, size_t comp)
	{
		return e.comps[comp].type+"\n"+e.comps[comp].params.stringify();
	}
	bool box_interp()
	{
		return m_box && m_box->engine_name().compare(0, 11, "interpreter") == 0;
	}
	// A build's call budget (the allowance's unit)
	int64_t build_unit()
	{
		return m_box ? std::max<int64_t>(1, m_box->budget() *
				(box_interp() ? INTERP_BUILD : 1)) : 1;
	}
	bool building(uint64_t id);
	void build_drop_box(SlicedBuild &b);
	void build_off(const SlicedBuild &b);
	void build_cancel(const std::function<bool(const SlicedBuild&)> &f);
	int build_slice(SlicedBuild &b, ss_ &why);
	int build_start(const Entity &e, size_t comp, json::Value &pf, ss_ &why,
			int64_t &spent, bool live, const ss_ &by);
	void builds_tick();
	void build_land(SlicedBuild &b, bool ok, ss_ why);
	bool build_undo(const SlicedBuild &b);
	void live_land(SlicedBuild &b, bool ok, const ss_ &why);
	void sliced_steps(std::deque<Change> &u);
	void rebuild(const Entity &n, const json::Value &pf,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what);
	bool rebuilds(sv_<std::pair<uint64_t, json::Value>> &change,
			Peer &p, ss_ &what, ss_ &why);
	void add_log(uint64_t id, const ss_ &line);

	// [KIT_CLIENT_REACT] (4) A client part's handler failed on a client
	// (module.lua's call(), the first failure of that part on that entity
	// there): "kit:part_failed" {id, type, handler, error} into the entity's
	// log (get_log, a builder's editor Log), saying whose client.
	// PART_FAILS_A_MINUTE a client at most, the rest dropped
	static const int PART_FAILS_A_MINUTE = 10;
	std::map<size_t, std::pair<int64_t, int>> m_part_fails;
	void on_part_failed(const network::Packet &packet);

	// [SECURITY_RUN_8] A line a peer's packet logs before any budget of
	// theirs is spent (a refusal of rights, the pause menu's flag), any
	// peer's, logged in or not: PEER_LOGS a second a peer, the rest counted
	// and their number logged at the first line of a later second.
	// simplified: a peer that stops sending leaves its last count unsaid
	static const int PEER_LOGS = 20;
	struct PeerLog {
		int64_t since = 0;
		int n = 0;
		size_t dropped = 0;
	};
	std::map<size_t, PeerLog> m_peer_logs;
	bool peer_logs(size_t peer);
	// [SECURITY_RUN_8] A peer's kit:edit packets, any peer's (an editor's
	// client sends a few a second, a drag 30): EDIT_RATE a second, EDIT_BURST
	// at once, the excess dropped unsaid before it is read. An agent's edits
	// (agent_edit()) are not packets
	static constexpr double EDIT_RATE = 100, EDIT_BURST = 200;
	std::map<size_t, std::pair<double, int64_t>> m_edit_tokens;
	bool edit_allowed(size_t peer);
	void send_log(size_t peer);
	void send_debug();
	size_t peer_of(const ss_ &name, const ss_ &scene);
	void teleport(const Entity &e, const ss_ &type, const ss_ &who,
			const json::Value &pos, const json::Value &yaw,
			const json::Value &to_scene_v = json::Value(),
			const json::Value &to_entity = json::Value());
	void move_fx(Entity &e, size_t comp, const json::Value &m, const ss_ &by);
	bool fall_to(const Entity &e, double w[3]);
	void speed_fx(const Entity &e, size_t comp, const ss_ &by,
			const json::Value &s);

	// [KIT_BODY_VARS] c:body_var(player, key, value): a value in the body's state
	// (s.vars.<key>) from now on, so a movement's step reads it on the server and
	// in the client's prediction alike: it goes with each state the server sends
	// (kit:body), the client's steps since re-stepped with it. Until another
	// call (nil clears), Stop or the body's going; kept over a put. A player it
	// reaches, as c:speed's. Bounded: MAX_BODY_VARS keys of 1 to 32 letters,
	// digits or _ (not a digit first), each a number, a boolean or a string of
	// at most 64 bytes. s is {player, key[, value[, public]]}: [KIT_MOVE_DRAW]
	// c:body_var(by, key, value, {public = true}) also in every client's draw
	// (s.vars, other players' too: public_vars()); each call says it again
	static const size_t MAX_BODY_VARS = 16;
	void body_var_fx(const Entity &e, size_t comp, const ss_ &by,
			const json::Value &s);
	void public_vars(const Entity &e, const json::Value &vars, const json::Value &pub,
			ss_ &sent);
	void set_param_fx(const Entity &e, size_t comp, const ss_ &by, const json::Value &s);
	void player_param(const Entity &e, uint64_t id, const ss_ &type,
			const ss_ &param, const json::Value &v, uint64_t pid);

	// [KIT_CARRY_ATTACH] c:attach(player, {bone, offset}): its own entity
	// on a player it reaches, in its scene: drawn by every client at the
	// player's drawn body (the node's "kit_attach": "<player> <bone> <x>
	// <y> <z>"), its place (c.pos, for logic) the server's, ATTACH_US
	// apart (attach_tick()). Not a player's entity, nor one owning voxels.
	// Until c:detach(), Stop, either going, or the player leaving the
	// scene; where it was at Stop it is again (as c:move's)
	static const int64_t ATTACH_US = 200000;
	void attach_fx(Entity &e, size_t comp, const ss_ &by, const json::Value &a);
	void detach(uint64_t id, const ss_ &why);
	void attach_tick(uint64_t only = 0);

	// [KIT_SCENES] A player teleported onto an entity, by name: its id and
	// until when (game µs) stepping into its zone is no entering
	std::map<ss_, std::pair<uint64_t, int64_t>> m_arrive;
	const Instance* env_on(const Entity &e);
	const Instance* env_at(uint64_t parent, uint64_t *id = nullptr);
	const Instance* env_of(const ss_ &scene, uint64_t *id = nullptr,
			const char **from = nullptr);
	json::Value env_values(const Instance &in);

	// [KIT_ENV_INHERIT] Whether an environment's parameter is its own: the
	// root's all, a scene's those set on it (its overrides) or by a signal
	// (state.set); the rest the one's above
	static bool env_own(uint64_t holder, const Instance &in, const ss_ &k)
	{
		return holder == 1 || in.overrides.count(k) ||
				!in.state.get("set").get(k).is_undefined();
	}
	json::Value env_merged(const ss_ &scene, uint64_t *clock = nullptr);
	json::Value env_inherited(const Entity &e, const Instance &in);
	ss_ env_lighting(const ss_ &scene);

	double env_gravity(const ss_ &scene)
	{
		const json::Value g = env_merged(scene).get("gravity");
		return g.is_number() && std::isfinite(g.as_number()) ?
				std::max(0.0, std::min(10.0, g.as_number())) : 1;
	}

	// An environment's clock: from `base` hours at `at` (game µs), a day
	// each `minutes`; started again as set_time's count or the time
	// parameter changes
	struct EnvClock
	{
		ss_ seq;
		double base = 12, minutes = 0, last = -1;
		int64_t at = 0;
	};
	std::map<uint64_t, EnvClock> m_env_clock;
	sm_<ss_, ss_> m_env_sent, m_season_sent;
	// A scene's season registry, by scene and season: the base registry's
	// count it was made of, and it serialized ("": nothing to swap)
	std::map<ss_, std::pair<size_t, ss_>> m_season_regs;

	static double env_num(const json::Value &v, const char *k, double def)
	{
		const json::Value &x = v.get(k);
		return x.is_number() && std::isfinite(x.as_number()) ?
				x.as_number() : def;
	}
	EnvClock& env_clock(uint64_t id, const json::Value &v);
	static double env_hours(const EnvClock &c, int64_t now);
	json::Value env_json(const ss_ &scene, ss_ *key = nullptr);
	void send_env(size_t peer);
	void env_tick();
	void send_season(const ss_ &scene, int64_t peer);
	void pick_provider();
	Instance* provider();
	Instance* provider_for(uint64_t player, uint64_t &id, size_t &comp);
	void got_items(const Entity &e, const ss_ &type, const ss_ &who,
			const json::Value &items);

	// [KIT] stage 6a: the app's own inventory is the players' (Host::
	// app_items), unless a component replaces it
	bool app_items()
	{
		return m_host.app_items && !m_provider;
	}
	void set_items(const ss_ &player, const json::Value &items);
	void app_call(const Entity &e, const ss_ &type, const ss_ &by,
			const ss_ &who, const json::Value &call);
	void send_items(const ss_ &who, json::Value mine = json::Value());
	bool granted(size_t peer, const char *key, int x, int y, int z);

	bool can_dig(size_t peer, int x, int y, int z)
	{
		SessionScope sc(*this, session_of_peer(peer));
		return can_dig_u(peer, x, y, z);
	}

	bool can_dig_u(size_t peer, int x, int y, int z)
	{
		return allows(peer, "dig", x, y, z, nullptr);
	}

	uint64_t region_of(size_t peer, int x, int y, int z)
	{
		SessionScope sc(*this, session_of_peer(peer));
		return region_of_u(peer, x, y, z);
	}
	uint64_t region_of_u(size_t peer, int x, int y, int z);

	bool can_place(size_t peer, int x, int y, int z)
	{
		SessionScope sc(*this, session_of_peer(peer));
		return can_place_u(peer, x, y, z);
	}

	bool can_place_u(size_t peer, int x, int y, int z)
	{
		return allows(peer, "place", x, y, z, nullptr);
	}

	// ---- [KIT] stage 4j: regions

	// A region's extent: its state's size while a signal resized it, else
	// its parameter's
	void region_extent(const Instance &in, const Type &t, int n[3])
	{
		const json::Value &sz = in.state.get("size");
		extent(pos_ok(sz) ? sz : in.params.get(t.region), n,
				MAX_REGION_EXTENT);
	}
	const Instance *region_at(const ss_ &scene, int x, int y, int z,
			const Entity **on);
	bool owns(size_t peer, const json::Value &owners,
			const Entity *re = nullptr);
	uint64_t team_over(const Entity &e);
	void leave_teams(uint64_t player, const Entity &joined);
	bool in_team(uint64_t player, uint64_t team);
	static const char *refusal(const ss_ &action);
	bool allows(size_t peer, const ss_ &action, int x, int y, int z, ss_ *why);
	bool allows_u(size_t peer, const ss_ &action, int x, int y, int z, ss_ *why);
	ss_ terrain_rule(const ss_ &scene, const ss_ &action, int x, int z);
	bool terrain_allows(size_t peer, const ss_ &action, int x, int y, int z);
	bool player_placed(const ss_ &scene, int x, int y, int z);
	void check_regions();

	// A line shown to a peer ("kit:warning", a notification)
	void tell(size_t peer, const ss_ &text)
	{
		network::send(m_server, peer, "kit:warning", text);
	}
	void hm_sections_tick();
	World *hm_world_of(voxelworld::Instance *w);
	bool hm_section(voxelworld::Instance *w, const pv::Vector3DInt32 &p);
	bool lean_section(voxelworld::Instance *w, const pv::Vector3DInt32 &p);

	static pv::Vector3DInt16 section_of(voxelworld::Instance *w,
			const pv::Vector3DInt32 &p)
	{
		const pv::Vector3DInt16 ss = w->get_section_size_voxels();
		return pv::Vector3DInt16(div_floor(p.getX(), ss.getX()),
				div_floor(p.getY(), ss.getY()), div_floor(p.getZ(), ss.getZ()));
	}
	static bool loaded(voxelworld::Instance *world, const pv::Vector3DInt32 &p);
	void set_voxels(const Entity &e, const Instance &in, const json::Value &vx,
			const ss_ &by, char origin, bool world = false);
	bool set_voxel(const Write &w);
	void set_timer(const Entity &e, Instance &in, const ss_ &name,
			const ss_ &player, double s, const ss_ &by, int64_t from = 0);
	void run_timers();
	bool look_zone(const Entity &e, ZoneShape &z);

	// [KIT_ZONE_SHAPES] A movement's s.spheres: {x, y, z, r} from the feet
	// (s.pos) along the world's axes, MAX_BODY_SPHERES at most (the rest
	// dropped), each within 16 m of the feet, r 0.01 to 8; a bad one dropped
	static const unsigned MAX_BODY_SPHERES = 8;
	static void body_spheres(const json::Value &v, sv_<std::array<double, 4>> &out);
	BodyShape body_shape(size_t peer, const Peer &p);
	bool zone_shape(const Entity &e, const Instance &in, ZoneShape &z);
	json::Value zone_json(const Entity &e, const Instance &in);
	void check_zones();
	void via_holder(const Instance &in, std::set<ss_> &now);
	void ships_in_box(uint64_t zone, const ss_ &scene, const double o[3], const Turn &q,
			const int n[3], sv_<std::pair<uint64_t, uint64_t>> &out);
	void joined(size_t peer, bool again = false);
	void on_tick(const interface::TickEvent &event);

	// [KIT_CROWD_CHECK] BUILDAT_KIT_METER=1: a line every 5 s of the ticks'
	// gaps, Kit's own time in a tick and the box's meter spent of a tick's
	// budget (the rounds' together, so over 100 % with sessions), each mean
	// and worst, and the bodies and drives stepped (util/kit_crowd_check.sh)
	struct Meter {
		int64_t spent = 0, budget = 0, since = 0, last = 0, n = 0, gaps = 0;
		int64_t gap_sum = 0, gap_max = 0, own_sum = 0, own_max = 0;
		double pct_sum = 0, pct_max = 0;
	} m_meter;
	const bool m_meter_on = getenv("BUILDAT_KIT_METER") &&
			getenv("BUILDAT_KIT_METER")[0] == '1';
	// [KIT_ENT_PERF] the tick's phases on the meter's "phases:" line: wall ms a
	// tick each (the player's own steps step_bodies, the drives' step_drives)
	enum Phase { PH_SYNC, PH_BODIES, PH_MINDS, PH_DRIVES, PH_TRACKS, PH_SHOTS,
		PH_QUEUE, PH_FOG, PH_N };
	int64_t m_phase_us[PH_N] = {};
	struct PhaseTimer
	{
		int64_t *at;
		int64_t t0;
		PhaseTimer(Module &m, Phase p): at(m.m_meter_on ? &m.m_phase_us[p] : nullptr),
				t0(at ? interface::os::time_us() : 0){}
		~PhaseTimer(){ if(at) *at += interface::os::time_us() - t0; }
	};
	void meter_tick(int64_t t0);

	// ---- [KIT_PLAYTEST_REC] **Playtest recording for agents**: the play of
	// a player with edit rights (not an agent's, the server's camera's or a
	// bot's) recorded as one timeline a connection, typed rows {t (seconds
	// from its start), kind, ...}:
	//   session  start (player, scene), client (platform, screen, input:
	//            the client's word; [KIT_PLAYTEST_REC_2] its GPU, OS, browser
	//            and the settings a frame's cost follows), end
	//   pos      the body's position, speed and scene, 1 Hz (a body that
	//            stays: every 10 s)
	//   event    emit (an output emitted by them), ui and menu (a kit/ui
	//            button's or a pause menu action's press), scene (a switch),
	//            edit (into the tools or out: no pos rows while in them)
	//   perf     the client's every 5 s: median and 5th-percentile fps, the
	//            worst frame (ms, where), with the server's tick gaps over the
	//            last 5 s; [KIT_PLAYTEST_REC_2] draw calls, triangles, Kit's
	//            Lua ms a frame, the 3D's size, and the seconds at the idle
	//            rate (buildat.idle_rate()), which the figures leave out
	//   error    client_part (theirs), type (a handler of their session's
	//            failing), budget (one past the box's), movement (their body's)
	//   mark     their note, where, and the picture their client drew then
	// A later kind is another row. Kept in the game's save, store "playtest":
	// "h/<id>" a session's head (its summary's fields), "r/<id>/<n>" its rows
	// as JSON lines a flush (every 10 s and at its end), "p/<id>/<k>" a mark's
	// PNG. REC_CAP bytes a game (BUILDAT_KIT_REC_CAP), the oldest sessions
	// dropped first; none past 7 days. get_session reads them.
	// simplified: rights are looked at as the recording starts (one that
	// loses them is recorded to the end); an emit or error again within its
	// window adds to its row's n; the server's stalls are its tick gaps (a
	// span of its own, not the client's exact 5 s)
	static constexpr int64_t REC_CAP = 1 << 20, REC_DAYS_S = 7 * 24 * 3600;
	static constexpr size_t REC_PICTURE_MAX = 256 * 1024;
	struct Rec {
		int64_t id = 0, t0 = 0, sampled = 0, written = 0, flushed = 0;
		int64_t perf_at = 0, mark_at = 0;
		ss_ player, by, scene;
		uint64_t session = 0;
		double pos[3] = {0, 0, 0};
		bool has_pos = false, full = false, editing = false;
		sv_<json::Value> rows; // not stored yet
		std::map<ss_, std::pair<size_t, int64_t>> merge; // key: row, time_us
		int64_t chunks = 0, pictures = 0;
		json::Value head = json::object();
		std::set<ss_> scenes;
		sv_<double> fps;
		// [KIT_PLAYTEST_REC_2] the perf rows' draw calls, triangles and Kit
		// ms (their medians the head's), the idle seconds summed
		sv_<double> draws, tris, kit_ms;
		double idle_s = 0;
		bool idle_known = false; // (a client that leaves idle frames out)
	};
	std::map<size_t, Rec> m_recs; // by peer
	std::map<size_t, int64_t> m_rec_later; // not recorded: looked at again then
	std::map<int64_t, int64_t> m_rec_bytes; // stored sessions' bytes, by id
	bool m_rec_loaded = false;
	int64_t m_rec_next = 1, m_rec_flush_at = 0;
	// The tick gaps: this span's and the last span's (ms)
	int64_t m_rec_gap_last = 0, m_rec_gap_since = 0, m_rec_gap_n = 0;
	double m_rec_gap_sum = 0, m_rec_gap_max = 0, m_rec_gap_mean_was = 0,
			m_rec_gap_max_was = 0;

	storage::Store* rec_store()
	{
		return m_hosted && m_host.save ? m_host.save->store("playtest") : nullptr;
	}
	static int64_t rec_cap()
	{
		const char *e = getenv("BUILDAT_KIT_REC_CAP");
		const int64_t c = e ? atoll(e) : 0;
		return c > 0 ? c : (int64_t)REC_CAP;
	}
	static ss_ rec_key(const char *what, int64_t id)
	{
		char b[32];
		snprintf(b, sizeof b, "%s/%08lld", what, (long long)id);
		return b;
	}
	void rec_load();
	void rec_drop(int64_t id, const char *why);
	bool rec_live(int64_t id);
	void rec_trim();

	double rec_t(const Rec &r)
	{
		return round1((interface::os::time_us() - r.t0) / 1e6);
	}
	void rec_add(Rec &r, json::Value row, const ss_ &key = "",
			int64_t window_us = 0);
	void rec_flush(Rec &r);
	bool rec_body(size_t peer, double pos[3], ss_ &scene);
	void rec_round();
	void whole_tick();
	void rec_tick(int64_t t0);
	void rec_end(size_t peer);
	static ss_ rec_client_text(const json::Value &h);

	Rec* rec_of(size_t peer)
	{
		auto ri = m_recs.find(peer);
		return ri == m_recs.end() ? nullptr : &ri->second;
	}
	void rec_emit(const ss_ &by, const Entity &e, const ss_ &output,
			const json::Value &value);
	void rec_error(size_t peer, const ss_ &what, uint64_t entity,
			const ss_ &type, const ss_ &handler, const ss_ &error);
	void on_rec(const network::Packet &packet);
	void on_mark(const network::Packet &packet);

	// get_session {player, session, kinds, since}
	sv_<ss_> m_mcp_pngs;
	ss_ agent_session(const json::Value &a, bool &failed);
	void tick_round(std::deque<Write> &writes);

	// ---- Costs ([KIT] stage 4l): what each instance spent of the meter,
	// over COST_WINDOW_US, as a share of Kit's budget for that time (a
	// tick's budget times the ticks); sent to the builders ("kit:costs"
	// {"entities": {id: percent}, "types": {type: the average of its
	// instances}}): the inspector shows the selected entity's, the palette
	// an armed type's. simplified: the runs only, not a body's steps
	int64_t m_cost_since = 0;
	int64_t m_cost_budget = 0;
	json::Value m_costs = json::object();
	void send_costs(int64_t tick_budget);

	// ---- [KIT] stage 4h: the players' controls (Host::controls). Each
	// placed player has a body that a movement type steps (kit/walker; a
	// seat's own while they hold it: kit/car, kit/ball): `movement` says
	// its body, `step(s, i, dt, w, p)` its steps, in the box on this side
	// and in the client's own Lua for its prediction, both with
	// client_lua/move.lua's world. The client sends its inputs numbered
	// ("kit:input"), each one step at the movement's rate; the server steps
	// those it gets, no more than the clock allows, within the tick's
	// budget, and answers the state after the last ("kit:body", the input
	// it ends with); the client takes it and steps again those it sent
	// since (hillclimb's prediction). A put ("kit:body" with put) starts
	// it over. The camera, the pointer, the effects and the movement each
	// player has come in "kit:controls" (controls_for()), sent again as
	// they change.
	struct Body
	{
		bool put = false;
		ss_ type; // the movement stepping it now
		json::Value params = json::object();
		json::Value state = json::object();
		ss_ state_json = "{}";
		uint32_t ack = 0; // the last input stepped
		std::deque<std::pair<uint32_t, ss_>> inputs; // each a Lua literal
		double allowance = 0;
		int64_t last_us = 0;
		int64_t puts = 0;
		double home[3] = {0, 0, 0}; // the last put's cell
		uint64_t seat = 0; // the seat held (an entity, 0: none)
		// [KIT_VEHICLE_MOVEMENTS] the steered vehicle it rides (0: none; a seat on
		// one that is not steered here moves it by this body's steps)
		uint64_t ride = 0;
		bool failed = false; // a step's error logged
		// [KIT_ENT_PERF_2] its steps past the box's budget: throttled (was
		// [KIT_PLANE] stage 4's stop till a put or the type's next version)
		Throttle th;
		// [KIT_PLANE] stage 4: s.pose last set on the player's node ("kit_mpose")
		ss_ mpose_sent;
		// [KIT_TOOLS_1] the last input's yaw (degrees from +z toward +x):
		// a hit's knockback where nothing else gives its direction
		double look_yaw = 0;
		// [KIT_CTF] c:speed's factor on the movement's `speed`
		double speed = 1;
		// [KIT_BODY_VARS] c:body_var's values: the state's `vars` (with_vars())
		json::Value vars = json::object();
		// [KIT_MOVE_DRAW] the keys set {public = true} (key: true), every
		// client's draw's s.vars; on the player's node as "kit_mvars" as last set
		json::Value pub = json::object();
		ss_ mvars_sent;
		// [KIT_PLAYER_MODEL] the last input's view pitch (degrees, down
		// positive), the client's count of its swings and its digging (1)
		// or not; the pose last set on the player's node
		double look_pitch = 0, swings = 0, dig = 0;
		ss_ pose_sent;
		// [KIT_PUT_COUNTED_CORRECTION] Play and Stop move what is under a body
		// before its client hears of it: the acks until then say "settle", a
		// difference the client takes without counting a correction.
		// simplified: a fixed time (SETTLE_US); a tick the client acknowledges
		// would end it exactly
		int64_t settle_until = 0;
		// [KIT_PLANE] the z it is held at (plane_depth(); NaN: kit/controls'
		// plane is none); [KIT_TOP_DOWN] plane_h: a level plane's y (plane_of())
		double plane_z = NAN;
		bool plane_h = false;
		// [KIT_RTS] kit/controls' camera "rts": a camera alone, no body (no
		// movement stepped, not drawn, not hit, in no zone)
		bool camera = false;
		// [KIT_TABLE_IN_WORLD] in a chair (chair()): seat is it, no movement
		// stepped; stood: the state they sat down from, put back as they rise
		bool chair = false;
		json::Value stood;
	};
	static constexpr int64_t SETTLE_US = 500000;
	// [KIT_RTS] Whether a player is a camera alone (Body::camera)
	bool camera_only(uint64_t player)
	{
		const size_t p = player ? peer_of_player(player) : 0;
		auto bi = p ? m_bodies.find(p) : m_bodies.end();
		return bi != m_bodies.end() && bi->second.camera;
	}
	void with_vars(Body &b);
	ss_ settle_json(const Body &b) const
	{
		return interface::os::time_us() < b.settle_until ? ",\"settle\":true" : "";
	}
	void settle_bodies()
	{
		for(auto &bp : m_bodies)
			bp.second.settle_until = interface::os::time_us() + SETTLE_US;
	}
	std::map<size_t, Body> m_bodies;
	sm_<size_t, ss_> m_controls_sent;
	// [KIT_MOVING_OBJECTS] when each peer last got the shared time (time_us)
	sm_<size_t, int64_t> m_clock_sent;
	// Vehicles moved in play, where they were: back at Stop
	std::map<uint64_t, std::array<double, 6>> m_seat_home;
	// [KIT_CARRY_ATTACH] Entities on players (c:attach): the player, the
	// bone ("" the feet, "head", "body", "hand"), the offset (m, in the
	// body's turn), the node told and when it was last placed
	struct Attach
	{
		uint64_t player = 0;
		ss_ bone;
		double off[3] = {0, 0, 0};
		uint32_t told = 0;
		int64_t at_us = 0;
	};
	std::map<uint64_t, Attach> m_attached;

	static const int MAX_INPUTS = 120; // queued, a body
	static const int BATCH = 8;
	bool is_movement(const ss_ &type);
	bool steps_tried(const ss_ &name, ss_ &why);
	ss_ check_set_param(const json::Value &decl, const json::Value &v);
	const Instance* movement_on(const Entity &e);
	Entity* vehicle_of(const Entity &seat);
	Entity* vehicle_of(uint64_t seat)
	{
		auto it = m_entities.find(seat);
		return it == m_entities.end() ? nullptr : vehicle_of(it->second);
	}

	// The first instance of a type on the app root (nullptr: none)
	const Instance* root_instance(const ss_ &type)
	{
		return scene_instance(type, "");
	}
	sv_<uint64_t> scene_chain(const ss_ &scene);
	const Instance* scene_instance(const ss_ &type, const ss_ &scene,
			uint64_t *holder = nullptr, size_t *comp = nullptr);
	json::Value params_of(const ss_ &type, const Instance *in);
	json::Value controls_params(const ss_ &scene = "", uint64_t player = 0);
	double plane_depth(const ss_ &scene, int k = 2);

	// [KIT_TOP_DOWN] kit/controls' plane in a scene: the coordinate it holds
	// (vertical: plane_depth()'s z; horizontal: the spawn cell's middle y, the
	// feet held at that cell's bottom), NaN: none; *h: level
	double plane_of(const ss_ &scene, bool *h)
	{
		const ss_ p = jstr(controls_params(scene), "plane");
		*h = p == "horizontal";
		return p == "vertical" || *h ? plane_depth(scene, *h ? 1 : 2) : NAN;
	}
	void body_movement(Body &b, ss_ &type, json::Value &params,
			const ss_ &scene, uint64_t player);
	bool scene_holds(const ss_ &scene);
	void body_movement_of(Body &b, ss_ &type, json::Value &params,
			const ss_ &scene, uint64_t player);

	static double num(const json::Value &v, const char *k, double def,
			double lo, double hi)
	{
		const json::Value &x = v.get(k);
		const double d = x.is_number() ? x.as_number() : def;
		return std::isfinite(d) ? std::max(lo, std::min(hi, d)) : def;
	}

	// The movement's body: {r, h, eye}
	json::Value body_decl(const ss_ &type)
	{
		const json::Value &m = m_types[type].decl.get("movement");
		return m.get("body").is_object() ? m.get("body") : json::object();
	}
	json::Value voxel_extra();
	json::Value controls_for(size_t peer);
	bool any_moving();
	void send_controls();
	void send_player_params();
	// [KIT_UI_PRESS_LOCAL] A session's buttons (covers) of send_ui_links(), what
	// each does at once; said: them as text, gen: another as that changes
	struct UiPress
	{
		struct To
		{
			uint64_t id = 0;
			ss_ scene;
			bool root = false;
			json::Value said;
		};
		uint64_t id = 0;
		ss_ scene;
		bool root = false;
		sv_<To> to;
	};
	struct UiPresses
	{
		int64_t scanned = 0;
		uint64_t gen = 0;
		ss_ said;
		sv_<UiPress> l;
	};
	std::map<uint64_t, UiPresses> m_ui_presses;
	void send_ui_links();
	void ui_press_of(const Entity &e, const Instance &in, sv_<UiPress> &l,
			ss_ &said);

	// ---- [MUSIC_SYNTH] kit/music: each player's song, played by their client
	// (client_lua/music.lua) from the audio thread

	// A round's kit/music entities (looked for once a second) and when each
	// went on (motion_t()), by the session
	struct MusicSession
	{
		int64_t scanned = 0;
		sv_<uint64_t> ids;
		std::map<uint64_t, double> t0;
	};
	std::map<uint64_t, MusicSession> m_music;
	static const Instance* music_of(const Entity &e);
	static const json::Value& music_state(const Instance &in, const char *own,
			const char *all, uint64_t player);
	uint64_t music_for(const Peer &p, const MusicSession &ms);

	// Each player's music, sent as "kit:music" {"id", "song", "t0", "now",
	// "mood"} when it changes (only {"id", "mood"} for a mood; {"id": 0}:
	// none). An entity's t0 is when it went on for anyone, on the round's
	// clock, so everyone hearing it hears the same bar; nothing plays while
	// the round is not Running
	// [VOICE_CHAT] This session's players placed for builtin/voice ten times
	// a second: their scene's kit/game_rules voice, voice_channel and
	// voice_range, where they are and look, their team. A room is a scene of
	// a session: the scene hears only itself. The server's camera and the
	// agents are in none.
	std::map<uint64_t, int64_t> m_voice_at;
	void voice_tick();
	void music_tick();

	// A round's start: every song from its start again
	void music_restart()
	{
		m_music[m_active].t0.clear();
		for(auto &p : m_peers)
			p.second.music_key.clear();
	}
	json::Value music_heard(const Peer &p);
	void body_moved(size_t peer, Body &b);
	void ride_moved(size_t peer, Body &b);
	void put_body(size_t peer, Body &b, double x, double y, double z,
			double yaw = 0, const json::Value *state = nullptr,
			double look = NAN);

	void put_player(size_t peer, double x, double y, double z,
			double look = NAN) override
	{
		SessionScope sc(*this, session_of_peer(peer));
		put_player_u(peer, x, y, z, look);
	}
	void put_player_u(size_t peer, double x, double y, double z,
			double look);
	void on_input(const network::Packet &packet);
	void on_input_u(const network::Packet &packet);

	// [KIT_PLANE] stage 4: the movement's component on the app root (where
	// root_instance() has its parameters from): its entity and index
	// ([KIT_SCENE_TREE] the scene's nearest copy, where the body's parameters
	// are from)
	bool movement_root(const ss_ &type, const ss_ &scene, uint64_t &id,
			size_t &comp)
	{
		return scene_instance(type, scene, &id, &comp) != nullptr;
	}
	void movement_events(const ss_ &type, const ss_ &by,
			const ss_ &scene, const json::Value &ev);
	void movement_pose(size_t peer, Body &b);
	void movement_pose(const Entity &e, const json::Value &state, ss_ &mpose_sent);
	void set_pose(size_t peer, Body &b);
	double motion_speed(const json::Value &links, double rad);
	static double look_reach(const json::Value &look);
	static bool look_met(const json::Value &look, bool on);
	static bool look_may_meet(const Instance &in, const json::Value &decl);

	// [KIT_ENT_PERF] The entities a step or the pathfinder may meet, made once and
	// read by every drive's and body's snapshot and each search's grid_looks: the
	// placed ones, no player, with a look that may meet (look_may_meet), each with
	// its looks (look_of, in its components' order), its scene, and where it is if
	// nothing in a tick moves it (fixed: no motion on it or above it, no player
	// above it). Made again after a run (it may change any of it), in each tick and
	// session (m_scan_gen). A scan of every entity for each drive was 0.3 ms a
	// drive at 500 entities; the looks of a unit's parts with collision off are
	// none of these
	struct Solid
	{
		uint64_t id = 0;
		ss_ scene;
		main_context::SceneReference ref = nullptr;
		bool fixed = false, poly = false, parallax = false;
		double w[3] = {0, 0, 0};
		Turn wq;
		sv_<std::pair<size_t, json::Value>> looks;
	};
	sv_<Solid> m_solids;
	uint64_t m_scan_gen = 1, m_solids_gen = 0;
	const sv_<Solid>& solids();
	void solid_at(const Solid &s, const Entity &e, double w[3], Turn &wq);
	void snapshot(ss_ &o, const Peer &pe, const Body &b, const double pos[3],
			double r, double h, double reach);
	void bodies_lit(ss_ &o, const ss_ &scene, const Peer *pe, uint64_t own,
			const double pos[3], double reach);
	void snapshot(ss_ &o, const ss_ &scene_name, const json::Value &state, uint64_t own,
			const double pos[3], double r, double h, double reach,
			double plane = NAN, bool level = false, const ss_ &bodies = "");
	void tracks_lit(ss_ &o, const ss_ &scene_name, const std::set<uint64_t> *used = nullptr);
	static void tracks_used(const json::Value &links, std::set<uint64_t> &used);
	bool under_or(const Entity &e, uint64_t id);
	int64_t step_drives(int64_t budget);

	// ---- [KIT_CREATURES_8A] Creatures (kit_plan stage 8, slice 8a). A creature is an
	// entity whose movement says `steered = true` (kit/creature_walker): a drive
	// wherever it is, its way the pathfinder's (creatures.h). Its behaviours (kit/wander,
	// kit/follow, kit/flee, kit/attack, a builder's) propose where to go,
	// c:propose_move{to = {x, y, z}, range = m, speed = factor} (nil takes it back); the
	// first enabled one in the entity's order of components that proposes wins. Its way
	// there is found here, again as the goal moves a metre (0.5 s apart at most) or
	// when it stopped short, and given to its step as the state's `path` (feet points
	// in the world), which the step walks and empties. Far from players it sleeps: its
	// section not loaded, it neither steps nor runs its timers, and goes on where it
	// was when the section is back, its timers as far from due as they were.
	// simplified: sleep only (no keep running or coarse); paths over the grid's
	// cells, walk and jump (no swim, fly, climb); a node budget a tick, a search past
	// it waits for the next tick
	static constexpr int PATH_NODES_ONE = 4000; // a search's at most
	static constexpr int PATH_NODES_TICK = 8000; // the tick's for all of them
	static constexpr int PATH_REACH = 40; // cells a search goes (a goal further: towards it)
	static constexpr size_t PATH_WAYPOINTS = 64;
	struct Mind
	{
		std::map<ss_, json::Value> props; // by type (a type once an entity)
		ss_ winner;
		double goal[3] = {0, 0, 0};
		int64_t pathed_us = 0, gen = 0;
		bool walking = false, arrived = false;
	};
	std::map<uint64_t, Mind> m_minds;
	bool creature_awake(const Entity &e, Drive &d, double now);
	bool asleep(uint64_t id)
	{
		auto it = m_drives.find(id);
		return it != m_drives.end() && it->second.asleep_us;
	}
	void read_grid(main_context::SceneReference ref, creatures::Grid &g, uint64_t self);
	void grid_looks(main_context::SceneReference ref, creatures::Grid &g, uint64_t self);
	int64_t minds_tick(int64_t budget);

	// [KIT_ENT_PERF] A movement saying `native = "path"` (kit/unit_walker), stepped
	// here with no box call: kit/creature_walker's step done in C++. Towards the
	// state's path at speed (times speed_k), up to it at `acceleration`; a jump
	// (jump_height) where the next point is higher, `gravity`; its body (width x
	// height) against the cells round it (read_grid(): the voxels and the solid
	// looks), and pushed out of the other native units' bodies (units: {id, x, y,
	// z, r, h} of its scene, as the tick began).
	// simplified: cells as whole boxes (a slab is a cell: no step_height or
	// slope_limit), no swim or kit/controls plane, the cells read again every
	// NEAR_US or as it nears their edge (a door shut since is met late),
	// separation by position against every unit of the scene (O(n^2): a grid of
	// buckets past a few hundred)
	static constexpr int64_t NEAR_US = 500000;
	bool native(const Drive &d)
	{
		return d.creature && !d.car &&
				jstr(m_types[d.type].decl.get("movement"), "native") == "path";
	}
	struct NativeUnit
	{
		uint64_t id;
		double p[3], r, h;
	};
	void native_path(Drive &d, const Entity &e, int n, double dt,
			const sv_<NativeUnit> &units);
	void propose_fx(const Entity &e, const ss_ &type, const json::Value &g);

	// [KIT_CREATURES_8A] Spatial queries: the placed entities and players by their
	// place in the world, in columns of INDEX_CELL m, made again at most every 50 ms
	// (a tick's) as one is asked
	static constexpr double INDEX_CELL = 16;
	struct Indexed
	{
		uint64_t id;
		double w[3];
		main_context::SceneReference scene;
	};
	sv_<Indexed> m_index_items;
	std::map<std::pair<int, int>, sv_<size_t>> m_index;
	int64_t m_index_us = 0;
	void index_build();
	json::Value nearby_of(const Entity &e, double range, bool sight);
	void spawn_spots_lit(const Entity &e, const Instance &in, size_t ci,
			ss_ &o);
	void creature_lit(const Entity &e, ss_ &o);
	const Instance *bot_comp(const Entity &e);
	bool is_bot(const Entity &e){ return bot_comp(e) != nullptr; }
	bool is_bot_id(uint64_t id)
	{
		auto it = m_entities.find(id);
		return it != m_entities.end() && it->second.has_pos && is_bot(it->second);
	}

	ss_ bot_own_name(const Entity &e)
	{
		const Instance *in = bot_comp(e);
		const ss_ n = in ? jstr(in->params, "name") : ss_();
		return n.empty() ? ss_("Bot") : n;
	}
	ss_ bot_name(const Entity &e){ return bot_own_name(e)+" "+itos(e.id); }
	const Entity *bot_of(const ss_ &by);
	uint64_t actor_id(const ss_ &by);
	void bot_player_types(Entity &e);
	ss_ bot_car(const Entity &e, const ss_ &scene);
	void bot_put(uint64_t id, const double w[3], double yaw);
	uint64_t bot_carries(uint64_t bot);
	uint64_t region_team(const Entity &at);
	const Entity *goal_target(const Entity &g, const Instance &in,
			uint64_t actor, const double w[3]);
	bool usable_now(const Entity &t, const Entity &who);
	bool item_tagged(const ss_ &item, const ss_ &tag);
	bool holds(uint64_t actor, const ss_ &when, ss_ *item = nullptr);
	void place_of(const Entity &t, double w[3]);
	int station_lit(const Entity &bot, const Instance &in, json::Value &out);
	void bot_path_lit(const Entity &e, const Drive &d, ss_ &o);
	void bot_goal_lit(const Entity &e, ss_ &o);
	void bot_foe_lit(const Entity &e, const double w[3], const ss_ &scene,
			json::Value &best);

	// ---- [KIT_AIRSHIPS_BOTS_2] Kind "crew" (kit/goal, bots only): its team's ship
	// (a free object whose kit/hull's owner is of its team) bought, armed and
	// crewed, fought with against the other teams' ships. One step at a time,
	// as c.goal of a kind kit/bot knows:
	//   a part held and a ship it may build on: "use" the ship (bot_mount())
	//   no ship: "use" its team's shop of ships (the dearest it can pay)
	//   a ship with no gun it may arm: "use" its team's shop of guns
	//   the gun, its helm held by another or, alone, the foe within CREW_RANGE:
	//     "attack" through it (no foe ship: aimed at their team, `hold` fire)
	//   the helm: "reach" through it toward the nearest foe ship (else their
	//     team), stopping CREW_KEEP from it (`keep`)
	//   both held by others: another ship bought if it can, else nothing.
	// A shop is its team's when that team (kit/team) is the nearest one to it.
	// simplified: a priority list, not a plan; the helm steers level (no
	// climb); a lone bot leaves the helm for the gun (the ship coasting); two
	// bots of a team that buy at once may buy two ships; out of money (a lost
	// ship) it has nothing to do. Picks for review: the two ranges.
	static constexpr double CREW_RANGE = 35; // m (pick)
	static constexpr double CREW_KEEP = 25;
	bool may_build(uint64_t who, const Entity &root);
	bool prefab_station(const ss_ &name, const ss_ &does);
	bool crew_lit(const Entity &bot, const Entity &g, const double w[3], json::Value &j);
	void bot_mount(uint64_t bot, uint64_t id);
	void bot_use(uint64_t bot, uint64_t id);

	// [KIT_GOAL_PRIORITIES] A bot's use of an item it has of use kind "use"
	// (kit/bot's c:use_item, a place_item goal's): the item hooks as a
	// player's click of it on nothing (kit/placer's), at most once a second.
	// simplified: no item cooldown of its own (a second for all), no target
	std::map<uint64_t, int64_t> m_bot_item_at;
	void bot_use_item(uint64_t bot, const ss_ &item);
	uint64_t free_root_of(uint64_t id);
	bool aboard(uint64_t id, uint64_t ship);
	uint64_t ship_of(uint64_t id);

	// [KIT_AIRSHIPS_BOTS_LEFTOVERS] Who last hurt a bot or the ship it crews
	// (by its entity), that ship and when (now_us): for FOE_US it fights back
	// from that ship's gun (bot_foe_lit)
	struct BotFoe
	{
		uint64_t foe = 0, ship = 0;
		int64_t at_us = 0;
	};
	std::map<uint64_t, BotFoe> m_bot_foes;
	static constexpr int64_t FOE_US = 30000000;
	void bot_attacked(uint64_t bot, uint64_t ship, const ss_ &by);
	void bot_foes_forget(uint64_t dead);
	ss_ vehicle_holder(const Entity *ve, uint64_t bot = 0);
	void bot_seat(uint64_t bot, uint64_t id);
	void bot_unseat(uint64_t bot, const char *why);
	void bot_drive(uint64_t bot, const json::Value &v);
	bool bot_in_seat(const Entity &e, Drive &d, double now);
	void bot_teleport(const Entity &e, const ss_ &type, const Entity &bot,
			const json::Value &pos, const json::Value &yaw,
			const json::Value &to_entity);
	void bot_respawn(uint64_t bot);

	// [KIT_GUIDE_BOTS_2] The bots in a round started (c:session_start) or
	// joined (c:session_move) from the default: each one waits in the default
	// (no place: drawn nowhere, in no zone) while its copy plays in the
	// session -- made at the round's map's spawn, joining it as a player does
	// (the scene's on_join and the maker's: its team, put on its pad) -- and
	// is back where it was when the session ends. simplified: a copy with the
	// bot's types and parameters (their state new but the bot type's, which
	// holds kit/bot's knobs: its inventory empty), by a
	// new id and so a new name; a restart while away leaves it waiting
	// (sessions are not saved)
	std::map<uint64_t, uint64_t> m_bots_away; // the default's bot -> session

	// A bot bots_into() takes: placed in the default, not away already
	bool bot_free(uint64_t bid)
	{
		auto bi = m_entities.find(bid);
		return bi != m_entities.end() && bi->second.has_pos &&
				is_bot(bi->second) && !m_bots_away.count(bid);
	}
	void bots_into(const sv_<uint64_t> &bots, uint64_t to);
	void bot_joins(uint64_t id, const ss_ &scene);
	void bots_back(uint64_t from);
	void bot_pose(const Entity &e, Drive &d, double yaw);
	void deck_snapshot(ss_ &o, const Drive &d, const Entity &e, const double pos[3],
			double r, double h, double reach);
	void send_tracks();

	// ---- [KIT_RTS] Fog of war (kit/game_rules' fog; api.h's [KIT_RTS]): in
	// a scene with it on, a unit (`unit = true`, its team param a kit/team's
	// name) and what is under it are not sent to a peer of another team while
	// none of that team's units sees it (a sphere of its `vision` parameter's
	// metres round each). Worked out FOG_EVERY_US apart, and on the next tick
	// for a unit made (fog_new_node() keeps it back meanwhile). replicate's
	// filter answers from m_fog_nodes, under m_fog_mutex, on its own thread: a
	// peer not worked out yet (just joined) gets none of the scene's fogged
	// entities, nor one in no team while its join's runs wait (Peer::joining:
	// a team's join in on_join comes before they see all as a spectator). A
	// team's members changed: worked out again after the tick's queue.
	// simplified: a team joined later than the join's runs (a c:after, a
	// lobby's button) follows a spectator's view of all; a hold until the
	// scene says who plays is the upgrade
	// simplified: a sphere through rock, no line of sight (a voxel walk from
	// each unit at a low rate is the upgrade); O(seers x units) with squared
	// distances (a grid bucket is the upgrade past a few hundred units)
	static constexpr int64_t FOG_EVERY_US = 200000;
	static constexpr double MAX_VISION = 64;
	struct FogPeer
	{
		// Under fog (in a team, placed, not in the tools; or held, team ""), in
		// which scene, their team's name; the entities not sent to them
		bool fogged = false;
		ss_ scene, team;
		std::set<uint64_t> hidden;
	};
	// By peer (the server's, not a session's: a peer is in one session); one
	// for each peer in a fog's scene
	std::map<size_t, FogPeer> m_fog_peers;
	// m_fog_mutex's: by peer, its scene and the nodes kept from it there; by
	// scene, its fogged entities' nodes (what a peer not worked out does not
	// get)
	std::mutex m_fog_mutex;
	std::map<size_t, std::pair<main_context::SceneReference,
			std::unordered_set<uint32_t>>> m_fog_nodes;
	std::map<main_context::SceneReference, std::unordered_set<uint32_t>>
			m_fog_ref_nodes;
	// The scenes whose filter is set; by session the fog's scenes, their
	// fogged entities, when it was last worked out and whether a unit made
	// wants it again
	std::set<main_context::SceneReference> m_fog_refs;
	std::map<uint64_t, std::set<ss_>> m_fog_scenes;
	std::map<uint64_t, std::set<uint64_t>> m_fog_ents;
	std::map<uint64_t, int64_t> m_fog_at;
	std::set<uint64_t> m_fog_due;
	bool fog_hides(size_t peer, uint64_t id) const;
	const Instance* unit_instance(const Entity &e) const;
	double vision_of(const Entity &e) const;
	sv_<const Entity*> fog_units_over(const Entity &e) const;
	void fog_filter(main_context::SceneReference ref, bool on);
	void fog_new_node(const Entity &e, uint32_t node);
	void fog_tick();

	// A peer out of a session (gone, or to another): nothing of theirs kept
	void fog_forget(size_t peer)
	{
		m_fog_peers.erase(peer);
		std::lock_guard<std::mutex> lock(m_fog_mutex);
		m_fog_nodes.erase(peer);
	}
	void fall_hurt(size_t peer, Body &b);
	int64_t step_bodies(int64_t budget);

	// Possession: a seat (a type with `seat = true` and a movement) used
	// takes the player's controls until they leave it ("kit:exit")
	// What a use reaches on it: an on_use, or a seat ([KIT] stage 4h)
	bool use_kind(const Entity &e, const Instance &in)
	{
		const Type &ty = m_types[in.type];
		return ty.usable && (ty.handlers.count("on_use") || (m_host.controls &&
				ty.decl.get("seat").is_true()));
	}
	bool has_seat(const Entity &e);
	// [KIT_TABLE_IN_WORLD] A chair: a seat with no movement on it or on what it
	// is under. A table: the nearest entity a chair is under with a type hearing
	// on_sit (kit/table), 0 none; by_chairs: one whose parameter who is
	// "chairs", it and what is under it only for those sitting at it
	bool chair(const Entity &e);
	bool by_chairs(const Instance &in)
	{
		return m_types[in.type].handlers.count("on_sit") &&
				jstr(in.params, "who") == "chairs";
	}
	uint64_t table_over(uint64_t id, bool by_chairs_only);
	uint64_t table_of(uint64_t seat);
	uint64_t chair_frame(uint64_t seat, double *pitch = nullptr);
	bool under(uint64_t id, uint64_t top);
	int chair_reach(size_t peer, const Entity &e, ss_ *why);
	bool table_hears(size_t peer, const Entity &e);
	void sit(size_t peer, uint64_t id);
	void sit_runs(const char *handler, size_t peer, uint64_t id, bool now = false);
	void rise_from(const std::set<uint64_t> *gone);
	void drop_frame(size_t peer, uint64_t chair);
	bool may_use(size_t peer, const Entity &e, const Instance &in, ss_ *why);
	void seat(size_t peer, uint64_t id);
	void unseat(size_t peer, Body &b, bool put = true, bool now = false);

	// [KIT_SESSIONS_1] in the sender's session
	void on_exit(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_exit_u(packet);
	}
	void on_exit_u(const network::Packet &packet);
	void on_menu(const network::Packet &packet);

	// [KIT_PAUSE_ALONE] Running, a scene pauses while the one player who
	// counts in it has the pause menu open, by kit/game_rules' pause_alone
	// (the scene's): its bodies, drives, creatures, projectiles, held actions
	// and timers stop, and its clock (scene_lag(): c.now, the clients'
	// kit:clock, what moves by it). Counting: placed, in play, not the
	// server's camera nor editing. A second one coming in wakes it, the menu
	// staying open. The day's clock and the music go on (the round's).
	// simplified: a timer's time left as saved meanwhile counts the pause
	// (a restart mid-pause cuts it short); an action held through it
	// counts it in its "held" time
	struct Pause
	{
		int64_t since = 0; // now_us() as it paused (0: running)
		int64_t lag = 0; // its pauses' sum before
	};
	std::map<ss_, Pause> m_pauses;
	void pause_tick();
	void seats_home();
	static bool act_allowed(Peer &pe);
	bool waiting_refused(Peer &pe, const char *what);
	static bool log_refusal(Peer &pe, const ss_ &why);

	// [KIT_SESSIONS_1] in the sender's session
	void on_use(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_use_u(packet);
	}
	void on_use_u(const network::Packet &packet);

	// ---- [KIT_TOOLS_1] (stage 7c's first part) Tools and weapons: item
	// types, the hands slot (kit/equipment), the hit through health's
	// modifiers (kit/health), melee, digging by a voxel's material group and
	// level, wear (api.h)

	// The item types by name: Kit's (types/<name>.item.json, the presets)
	// and the builders' (the rows "item:<author>/<name>")
	sm_<ss_, json::Value> m_item_types;
	// [KIT_SOUNDS] the project's sounds by name, {params, author, name,
	// version, package}
	sm_<ss_, json::Value> m_sounds;
	// Each placed peer's last hit or item use (the game's clock) and the
	// dig under way: its cell and when it started
	struct ToolUse
	{
		bool used = false;
		int64_t used_us = 0;
		bool digging = false;
		int dig[3] = {0, 0, 0};
		int64_t dig_us = 0;
		// [KIT_TOOLS_2] a charge's draw begun ("kit:draw") and when; a
		// reload under way: the item and when its round is in
		bool drawing = false;
		int64_t draw_us = 0;
		ss_ reloading;
		int64_t reload_us = 0;
	};
	std::map<size_t, ToolUse> m_tool_use;
	// [KIT_TOOLS_2] A projectile in flight: the server's own (no entity
	// row: not saved, gone at Stop), stepped each tick on the game's clock
	struct Projectile
	{
		uint64_t id = 0;
		size_t peer = 0; // whose shot (gone with them)
		ss_ item;
		json::Value sheet;
		double pos[3] = {0, 0, 0}, vel[3] = {0, 0, 0};
		double damage = 0;
		int64_t at_us = 0, until_us = 0;
		// [KIT_AIRSHIPS] the ship it was fired from (a turret's): not hit by it
		uint64_t ship = 0;
		// [KIT_GUIDE_STATIONS] a bot's (its seat's gun; peer 0): the bot
		uint64_t bot = 0;
		// [KIT_ENT_PERF] an entity's (c:fire; peer 0): it, its run's by
		uint64_t unit = 0;
		ss_ by;
	};
	std::vector<Projectile> m_projectiles;
	uint64_t m_next_shot = 1;
	// The items each player had as a run last listed them (a replacing
	// provider's: Kit reads its own kit/inventory's state)
	sm_<ss_, json::Value> m_items_seen;
	// modify_hit's answer (run()'s fx.hit)
	json::Value m_hit_ret;
	// [KIT_HIT_FEEDBACK] the item of the player's hit being applied (a
	// death's kill message names it)
	ss_ m_striking;
	static bool item_ok(const ss_ &s);
	static ss_ unknown_item_field(const json::Value &j, const json::Value &sheet);
	static bool item_sheet(const json::Value &j, const json::Value &base,
			json::Value &out, ss_ &why);

	static ss_ dtos(double v)
	{
		char b[32];
		snprintf(b, sizeof b, "%g", v);
		return b;
	}
	void load_items();
	json::Value look_data(const ss_ &name);
	void send_item_types(int64_t peer);
	void delete_item(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void give_me(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void make_item(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	static bool sound_params_ok(const ss_ &s);
	void load_sounds();
	void send_sounds(int64_t peer);
	void make_sound(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void delete_sound(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);

	// ---- [KIT_TEXTURE_DESIGNER] The project's recipe textures: weave1
	// recipes (extensions/weave; data, not pixels: a client makes the pixels
	// from the texture's name, which is the recipe), the builders' rows
	// "weave:<author>/<name>" {recipe, author, name, version}, in the
	// builders' state as "weaves". A voxel type wears one by its texture
	// name, weave_texture(); any well-formed one is worn, named here or not

	// weave1's parameters as weave_gen.lua's G.PARAMS has them, in the
	// compact form's order
	struct WeaveParam
	{
		const char *name;
		double lo, hi, def;
		bool whole;
	};
	static const sv_<WeaveParam> &weave_params();
	static const char *weave_b32() { return "0123456789abcdefghijklmnopqrstuv"; }
	static const sv_<ss_> &weave_colors()
	{
		static const sv_<ss_> c = {"color_a", "color_b", "gap_color",
			"speckle_color"};
		return c;
	}
	// weave_gen.lua's patterns, by their number in the compact form
	static const sv_<ss_> &weave_patterns()
	{
		static const sv_<ss_> c = {"none", "bricks", "tiles", "planks",
			"cobbles", "stripes"};
		return c;
	}
	static bool weave_unpack(const ss_ &s, json::Value *t);
	static bool weave_ok(const ss_ &s)
	{
		return weave_unpack(s, nullptr);
	}
	static bool weave_pack(const json::Value &t, ss_ &out, ss_ &why);

	// The texture a recipe is worn as, and whether a name is one
	static ss_ weave_texture(const ss_ &recipe)
	{
		return "generated/weave/weave1/"+recipe.substr(std::min<size_t>(7,
				recipe.size()));
	}
	static bool weave_texture_ok(const ss_ &name)
	{
		return name.compare(0, 23, "generated/weave/weave1/") == 0 &&
				weave_ok("weave1:"+name.substr(23));
	}
	void make_weave(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void delete_weave(const Peer &p, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	void play_sound(const ss_ &name, const ss_ *scene, const double *at,
			const ss_ &why, size_t except = 0, uint64_t from = 0,
			size_t only = 0);
	void vibrate_player(const ss_ &by, const json::Value &ms, const ss_ &why);

	// An item type's sound for an action ("swing", "shot", "hit",
	// "reload", "break"; its sheet's sound_<action>)
	ss_ item_sound(const ss_ &item, const char *action)
	{
		auto it = m_item_types.find(item);
		return it == m_item_types.end() ? ss_() :
				jstr(it->second, (ss_("sound_")+action).c_str());
	}
	void play_item_sound(size_t peer, const ss_ &item, const char *action,
			bool except_them);
	Instance* equipment_of(uint64_t player, size_t *comp = nullptr);
	ss_ hands_of(uint64_t player, const json::Value **sheet = nullptr);
	bool has_item(const ss_ &who, const ss_ &item);
	void check_hands(const ss_ &who, const json::Value &items);
	void set_hands(uint64_t player, size_t comp, const ss_ &item,
			int64_t slot = -1);

	// "kit:hold" <item>: a placed peer's hands take one of their items
	// ("": a hand)
	// [KIT_SESSIONS_1] in the sender's session
	void on_hold(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_hold_u(packet);
	}
	void on_hold_u(const network::Packet &packet);

	// The cell a world point is in
	static pv::Vector3DInt32 cell_of(const double w[3])
	{
		return pv::Vector3DInt32((int)std::floor(w[0] + 0.5),
				(int)std::floor(w[1] + 0.5), (int)std::floor(w[2] + 0.5));
	}
	bool in_sight(main_context::SceneReference scene, const double a[3],
			const double b[3]);
	bool player_alive(const Entity &pe);
	size_t peer_of_player(uint64_t player);
	bool hit_allowed(size_t peer, const Entity &t, ss_ &why);
	bool spared(uint64_t me, uint64_t target, ss_ &why);
	void fire_event(const ss_ &scene, const json::Value &ev, const ss_ &by);
	void voxel_event(size_t peer, const char *kind, int x, int y, int z,
			const ss_ &voxel);
	void hit_event(uint64_t target, const json::Value &hit, double amount,
			const ss_ &by);
	void event_fx(const Entity &e, const ss_ &ctype, const json::Value &x,
			const ss_ &by);
	void effect_fx(const Entity &e, const ss_ &ctype, const json::Value &x);
	double apply_hit(uint64_t target, json::Value hit, const ss_ &by);
	Instance *health_of(uint64_t player, size_t *comp = nullptr);
	void set_health(uint64_t player, const ss_ &key, const json::Value &v);

	// Whether a player is dead and waiting to respawn (kit/game_rules'
	// respawn "on_signal"): their health's state "waiting"
	bool player_waiting(uint64_t player)
	{
		const Instance *h = player ? health_of(player) : nullptr;
		return h && h->state.get("waiting").is_true();
	}

	// [KIT_LOBBY_OUT_OF_PLAY] Whether a player is in a kit/lobby's lobby or
	// result (Peer::lobby_out): their body hidden, not hit, in no zone
	bool lobby_out(uint64_t player)
	{
		const size_t p = player ? peer_of_player(player) : 0;
		return p && m_peers[p].lobby_out;
	}

	// Out of play as a dead player waiting to respawn is, or in a lobby:
	// no walking, no actions, the client spectating
	bool out_of_play(uint64_t player)
	{
		return player_waiting(player) || lobby_out(player);
	}
	void lobby_out_tick();
	double health_max(uint64_t player);
	void revive(uint64_t player);
	void player_death(uint64_t player, const ss_ &by, const ss_ &type);
	void share_checkpoints(const Entity &from, const json::Value &last);
	int respawn_waiting(uint64_t only = 0);
	bool takes_damage(uint64_t player, ss_ &why);
	void hurt(const Entity &e, const ss_ &ctype, const json::Value &h,
			const ss_ &by);
	void explode(const Entity &e, const ss_ &ctype, const json::Value &x,
			const ss_ &by);
	void respawn_at(uint64_t player, size_t peer);
	void knock(size_t peer, double dx, double dz, double k);
	bool tool_run(uint64_t player, const ss_ &item, int64_t cost,
			int64_t uses, const ss_ &drop, const json::Value &shot =
			json::Value(), ss_ *why = nullptr);

	// The hooks for the rest ([KIT_TOOLS_1]): on_item(c, item, action,
	// target, by) of each instance in the player's scene, on the root and
	// on their entity, after what the item did -- "hit" (target the
	// entity), "dig" (the cell {x, y, z}) or "use" (a use kind "use"
	// item's click: the entity pointed at, 0 none)
	void item_hooks(size_t peer, const ss_ &item, const ss_ &action,
			const json::Value &target)
	{
		const Peer &p = m_peers[peer];
		item_hooks_of(p.player, "player:"+itos(p.player), p.scene, item, action,
				target);
	}
	void item_hooks_of(uint64_t actor, const ss_ &by, const ss_ &scene,
			const ss_ &item, const ss_ &action, const json::Value &target);
	bool cooled(size_t peer, const json::Value &sheet, ss_ &why);

	// "kit:hit" <id>: a placed peer's melee hit with what they hold, on an
	// entity with health (a player, or one placed with kit/health). The
	// client has played the swing; the server decides: Running, out of
	// the tools, a melee item held, its cooldown, the target in the
	// peer's scene within its reach and in sight; then Kit's rules, the
	// item's wear, the target's modifiers and health, knockback, the hooks
	// [KIT_SESSIONS_1] in the sender's session
	void on_hit(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_hit_u(packet);
	}
	void on_hit_u(const network::Packet &packet);
	void strike(size_t peer, uint64_t id, const ss_ &item,
			const json::Value &sheet, double amount, bool crit, double dx,
			double dz, bool allowed = false);

	// "kit:item" <id>: a placed peer's click with a use kind "use" item
	// (a wand): its cooldown, then the hooks' "use" with the entity
	// pointed at (0: none; one in their scene within use range)
	// [KIT_SESSIONS_1] in the sender's session
	void on_item_use(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_item_use_u(packet);
	}
	void on_item_use_u(const network::Packet &packet);
	double ray_wall(main_context::SceneReference scene, const double o[3],
			const double d[3], double max);
	static bool ray_box(const double o[3], const double d[3],
			const double lo[3], const double hi[3], double &t);

	// The nearest entity with health in the scene along a ray (d a unit
	// vector) from o within max, skip not: a player's body a box 0.7 wide
	// from its node's 0.5 down to 1.2 up (its head the top 0.3), another's
	// a cell round it. 0 for none; t its distance, head a player's head.
	// [KIT_AIRSHIPS_BOTS_LEFTOVERS] ship: a shot from that ship's gun passes
	// its crew (aboard())
	// [KIT_ENT_PERF] The placed entities with a health type ({id, where}), made once
	// (m_scan_gen: again after a run, in each tick and session); ray_target's. Its
	// scan of every entity was 43 us a ray at 1000 entities
	struct Healthy
	{
		uint64_t id;
		double w[3];
	};
	sv_<Healthy> m_healthy;
	uint64_t m_healthy_gen = 0;
	const sv_<Healthy>& healthy();
	uint64_t ray_target(const ss_ &scene, const double o[3],
			const double d[3], double max, uint64_t skip, double &t,
			bool &head, uint64_t ship = 0);
	static void spread_dir(const double d[3], double spread, double out[3]);
	static json::Value point(const double p[3]);
	void send_scene(const ss_ &scene, const char *name, const ss_ &data);
	const json::Value* ranged_held(size_t peer, ss_ &item, ss_ &why);
	void on_draw(const network::Packet &packet);

	void on_shoot(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_shoot_u(packet);
	}
	void on_shoot_u(const network::Packet &packet);
	bool launch(size_t peer, const ss_ &who, const ss_ &item, const json::Value &sheet,
			const double from[3], const double d[3], double v, double damage,
			uint64_t me, const ss_ &scene);

	static constexpr double SHOT_LIFE = 4;
	void muzzle_of(const Entity &e, double from[3], double d[3]);
	void drive_shot(size_t peer, uint64_t bot, const Entity &e,
			const json::Value &params);

	// [KIT_GUIDE_STATIONS] A bot's projectile on what has health: a hit as a
	// player's strike. simplified: no hit rules (a region's damage) and no
	// knockback, as kit/bot's attack
	void bot_strike(uint64_t bot, uint64_t id, const ss_ &item,
			const json::Value &sheet, double amount, const double from[3])
	{
		auto bi = m_entities.find(bot);
		if(bi != m_entities.end())
			strike_as(bot_name(bi->second), "bot:"+itos(bot), id, item, sheet, amount, from);
	}
	void strike_as(const ss_ &name, const ss_ &by, uint64_t id, const ss_ &item,
			const json::Value &sheet, double amount, const double from[3], uint64_t unit = 0);

	// [KIT_ENT_PERF] c:fire{item, at | dir, from}: a shot of a ranged item of
	// shot "projectile" (its sheet's speed, damage, gravity, lifetime, pellets
	// and spread) from the entity's place (and `from`, {0, 0.5, 0} by default,
	// off it along the world's axes), towards `at` or along `dir`; at most one a
	// cooldown (the item's) an entity. It hits as a bot's does (strike_as: no
	// knockback or hit rules), the hit's `unit` the shooter's id, its by the
	// run's; the shooter is not hit by its own. Running only.
	// simplified: projectiles only (a hitscan item refused), no magazine, ammo or
	// wear; the shooter gone, its shots go with it
	std::map<uint64_t, int64_t> m_fire_at;
	void fire_fx(const Entity &e, const ss_ &type, const ss_ &by, const json::Value &f);
	void projectiles_tick();
	void on_reload(const network::Packet &packet);
	void reloads_tick();


	// The material of a voxel by name (Kit's set's, a builder's), null for
	// another's (the app's own)
	const world::Material* material_named(const ss_ &voxel)
	{
		auto it = m_registered.find(world::material_of(voxel));
		return it == m_registered.end() ? nullptr : &it->second;
	}

	bool dig_ready(size_t peer, int x, int y, int z, const ss_ &voxel,
			double *wait) override
	{
		SessionScope sc(*this, session_of_peer(peer));
		return dig_ready_u(peer, x, y, z, voxel, wait);
	}

	// [KIT_DEFAULT_GROUPS] Digging by tools: [KIT_INVENTORY_PLAY]
	// kit/game_rules' building "inventory" (the default; "creative": every
	// voxel digs at once and drops nothing, as before groups)
	bool dig_by_tools(const ss_ &scene)
	{
		return inventory_mode(scene);
	}
	static double hand_speed(const ss_ &group);
	bool dig_ready_u(size_t peer, int x, int y, int z, const ss_ &voxel,
			double *wait);
	void dug(size_t peer, int x, int y, int z, const ss_ &voxel) override;
	void voxel_sound(size_t peer, int x, int y, int z, const ss_ &name,
			const ss_ &why);
	bool place_ready(size_t peer, const ss_ &voxel, ss_ *why) override;
	void placed(size_t peer, int x, int y, int z, const ss_ &voxel) override;
	json::Value game_rules(const ss_ &scene = "");
	json::Value hud_rules(const ss_ &scene);

	// [KIT_SCENE_TREE] scene's (kit/game_rules' building)
	bool inventory_mode(const ss_ &scene)
	{
		return jstr(game_rules(scene), "building") != "creative";
	}

	// Kit's own slots in play (not under a replacing provider or the app's
	// items)
	bool own_slots()
	{
		return !provider() && !app_items();
	}
	json::Value inv_params();
	int64_t stack_of(const json::Value &rules, const ss_ &item);

	static int64_t slot_n(const json::Value &s)
	{
		return s.is_object() ? json::jint(s, "n", 0) : 0;
	}

	static ss_ slot_item(const json::Value &s)
	{
		return slot_n(s) > 0 ? jstr(s, "item") : ss_();
	}
	json::Value slots_of(uint64_t pid);
	static json::Value clean_slots(const json::Value &in, size_t size,
			json::Value *items = nullptr);
	void set_slots(uint64_t pid, const json::Value &slots);
	bool player_at(uint64_t pid, ss_ &scene, double p[3]);
	void make_pickup(const ss_ &scene, const double p[3], const ss_ &item,
			int64_t n, const json::Value &inst);
	void drop_slots(uint64_t pid, const json::Value &slots,
			const double *at = nullptr);
	void slots_changed(const ss_ &who);
	void send_slots(const ss_ &who);

	// The rules as last sent: a change (an edit of kit/game_rules) sends
	// every player's slots again
	ss_ m_rules_sent;
	void rules_watch();
	bool move_slots(json::Value &a, unsigned ai, json::Value &b, unsigned bi,
			int64_t n, const json::Value &rules, bool same);

	// The chest a peer has open: its entity, while it is there, in their
	// scene and in reach (0: none)
	sm_<size_t, uint64_t> m_open_chest;
	Instance* open_chest(size_t peer, Entity **ep = nullptr);

	size_t chest_size(const Instance &in)
	{
		const ss_ p = jstr(m_types[in.type].decl, "container");
		return (size_t)std::max<int64_t>(1, std::min<int64_t>(54,
				json::jint(in.params, p.c_str(), 27)));
	}
	void send_chest(size_t peer);
	void chest_opened(size_t peer, uint64_t id);

	// "kit:inv" {op, ...} from a placed peer ([KIT_SESSIONS_1] in their
	// session): "move" {from: [where, slot], to: [where, slot], n} (where
	// "p" their own, "c" their open chest; slots from 1), "drop" {slot, n,
	// dir: [x, z]} (a pickup two metres along dir), "close" (the chest)
	void on_inv(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_inv_u(packet);
	}
	void on_inv_u(const network::Packet &packet);
	void inventory_hooks(uint64_t pid, const ss_ &when, json::Value &kept,
			json::Value &gone);
	void player_died(uint64_t pid);
	void give_kits(uint64_t pid, bool respawn);

	// ---- The round's ends ([KIT_INVENTORY_PLAY]; kit/arena's at_start
	// and at_end, kit/player_state's carry): what goes into a game session
	// and back, by the player's name
	struct Carry {
		json::Value slots = json::array();
		json::Value numbers = json::object(); // {type: {key: value}}
		ss_ at_start = "kit";
	};
	sm_<ss_, Carry> m_carry_in;
	// The players whose round's starting kits wait for its joins: {session,
	// player entity}
	std::set<std::pair<uint64_t, uint64_t>> m_kits_due;
	void kits_due();
	std::set<ss_> carried_keys();
	json::Value numbers_of(uint64_t pid, const std::set<ss_> &keys);
	void set_numbers(uint64_t pid, const json::Value &nums);
	ss_ maker_param(uint64_t session, const char *key, const ss_ &def);
	static bool action_name_ok(const ss_ &n);
	sv_<json::Value> actions_of(const Instance &in);

	std::set<ss_> m_action_names;
	ss_ m_actions_sent;
	int64_t m_actions_at = 0;
	void send_actions(int64_t peer);
	void action_runs(size_t peer, const ss_ &name, const ss_ &phase,
			const json::Value &value);

	// "kit:action" "<name> 1" pressed, "<name> 0" released: from a peer
	// the app placed, in play (not in the tools), an action the world
	// declares, within ACTION_RATE a second
	// [KIT_SESSIONS_1] in the sender's session
	void on_action(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_action_u(packet);
	}
	void on_action_u(const network::Packet &packet);
	bool commands(const Entity &e, const ss_ &team);

	// [KIT_RTS] "kit:order" {"ids": [id...], "at": [x, y, z]} or {"ids",
	// "target": id}: a placed peer's order in play (not in the tools, within
	// the acts' allowance) to ORDER_MAX units at most, each one they command
	// (commands()) in their scene, the others left out; on_order(c, order, by)
	// on each instance of theirs that has it. order: {at = its own spot, in a
	// square ORDER_SPACING m apart about the point (the units sorted by z then
	// x, as the spots), center = the point, k = its place in the order (from
	// 1), n = how many} or {target = id, k, n} (an entity with a place in that
	// scene); the spots out of walls (issue_order())
	static constexpr size_t ORDER_MAX = 256;
	static constexpr double ORDER_SPACING = 1.5;
	void on_order(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_order_u(packet);
	}
	void on_order_u(const network::Packet &packet);

	// [KIT_RTS] An order's runs: on_order(c, order, by) on each unit's
	// instances that have it, their spots laid out about p (nullptr: a
	// target's order). (4z37zzo) A spot whose cell a body cannot stand in (a
	// wall, the air over a drop) moves to the nearest that it can within
	// ORDER_SNAP cells (the pathfinder's cells: the voxels and the solid
	// looks), else to the point itself
	static constexpr int ORDER_SNAP = 3;
	void issue_order(sv_<std::pair<uint64_t, std::array<double, 3>>> units,
			const double *p, uint64_t target, const ss_ &by);
	void order_fx(const Entity &e, const ss_ &by, const json::Value &o);
	bool is_unit(const Entity &e);
	json::Value units_lit(const Entity &self);

	// [KIT_UI_COMPONENTS] "kit:ui" "<id> 1" pressed, "<id> 0" released:
	// a UI button (a `ui` of kind "button" with on_ui) on a player's screen,
	// from a peer the app placed, in play, in the button's scene, while it
	// is up for them (ui_visible), within the acts' allowance
	// (act_allowed, kit:action's); on_ui(c, phase, by) on it. A release
	// lets go of a press only
	// [KIT_SESSIONS_1] in the sender's session
	void on_ui_press(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_ui_press_u(packet);
	}
	void on_ui_press_u(const network::Packet &packet, ss_ *refused = nullptr);

	// [KIT_TEXT_INPUT] "kit:ui_text" "<id> <text>": a line a player
	// entered in a UI text input (a `ui` of kind "input" with on_ui) on
	// their screen, checked as a press is; on_ui(c, "entered", by, text),
	// the text without control characters, 200 bytes at most (the type cuts
	// it to its own max_length)
	void on_ui_text(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_ui_text_u(packet);
	}
	void on_ui_text_u(const network::Packet &packet);
	// [KIT_REPORT] "kit:report" "<id> <json>": a client part's
	// kit.report(value) to its type's on_report(c, by, value)
	void on_report(const network::Packet &packet)
	{
		SessionScope sc(*this, session_of_peer(packet.sender));
		on_report_u(packet);
	}
	void on_report_u(const network::Packet &packet);
	void actions_held();
	void on_joined(const network::NewClient &nc);
	void on_left(const network::OldClient &old);
	void on_client_away(const network::OldClient &old);
	void on_client_back(const network::NewClient &nc);
	void table_runs(const Peer &pe, const ss_ &handler);
	void leave_round(size_t peer, bool gone);
	void set_peer(size_t peer, const ss_ &app_name, const ss_ &app_scene,
			double x, double y, double z);
	bool stopped_spawn(const ss_ &who, const ss_ &scene, double &x, double &y,
			double &z, double &look);
	const Entity* scene_spawner(const ss_ &scene, double &x, double &y,
			double &z, double &look);
	void set_peer_u(size_t peer, const ss_ &name, const ss_ &scene,
			double x, double y, double z);
	void drop_guest(const ss_ &name);

	void input(uint64_t entity, const ss_ &input, const ss_ &value)
	{
		deliver(entity, input, value.empty() ? json::null() :
				json::load_string(value.c_str()), "app", 0);
	}
	ss_ get_state(uint64_t entity, size_t component, const ss_ &key);

	#include "kit/module_agents.h"

	// ---- Edit and play ([KIT] stage 4c): the server Stopped or Running

	static ss_ digest(const json::Value &v)
	{
		return interface::sha256::hex(interface::sha256::calculate(
				v.stringify())).substr(0, 16);
	}
	void save_session();

	// voxelworld's section watch on, each scene's (a new round of copies:
	// every section copied again at its next write), or off. Never on in
	// a persistent world: nothing to put back
	void watch(bool on)
	{
		for(auto &s : m_host.scenes)
			watch_scene(s.first, s.second, on);
	}
	void watch_scene(const ss_ &name, main_context::SceneReference ref,
			bool on);
	void flush_copies();
	bool parse_copy(const ss_ &key, main_context::SceneReference &scene,
			pv::Vector3DInt16 &sp);
	bool put_back(const ss_ &key);
	void on_section_loaded(const voxelworld::SectionLoaded &ev);
	void to_start(Entity &e, size_t i);
	void set_kept(Entity &e, size_t i, const json::Value &values,
			const ss_ &how);
	void between_plays(bool &keep_inventory, bool &keep_position);
	bool remembers();
	void keep_spot(size_t peer);
	bool standable(const ss_ &scene, double x, double y, double z);
	bool put_back(size_t peer);
	void round_join(size_t peer, bool at_play);
	void session_changed(bool saved, const ss_ &by);
	void play(const ss_ &by);
	void end_round_entities();
	void stop(const ss_ &by);
	void save_as_start(const ss_ &by);
	bool running()
	{
		return m_session.running;
	}
	void set_running(bool running, const ss_ &by);
	void send_builders();
	int free_color(size_t peer);
	void tools(Peer &p, size_t peer, bool on);
	void focus(size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse);
	void grant(size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse);

	// [KIT_EDIT_TICK] send_state()'s palette and types, the same for every
	// editor (a Bone Yard edit's send built them again: a quarter of it),
	// made again only when a type is loaded or dropped or the palette
	// changes (m_types_gen), or m_types' size does (an m_types[] that
	// added one)
	struct TypesSent {
		uint64_t gen = ~(uint64_t)0;
		size_t types_n = 0, palette_n = 0;
		ss_ palette, types;
	} m_types_sent;
	uint64_t m_types_gen = 0;
	const TypesSent &types_strings();
	// (commit()'s, while it sends to its editors)
	ss_ *m_authored_share = nullptr;
	void send_state(size_t peer);
	void on_edit(const network::Packet &packet);
	void on_edit_u(const network::Packet &packet);
	int world_or_env(uint64_t id, const json::Value &after);
	void two_way_returns(sv_<std::pair<uint64_t, json::Value>> &change,
			ss_ &what);
	bool new_scene_change(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why);
	bool scene_parent_change(const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why);
	json::Value scene_tree();
	ss_ scene_busy(const sv_<std::pair<uint64_t, json::Value>> &change,
			const ss_ &by);
	bool remove_scene_change(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why);

	// [KIT_SCENES] Where each player last was in each scene, by name and
	// scene: a builder going back to one comes back there
	std::map<std::pair<ss_, ss_>, std::array<double, 3>> m_scene_pos;
	void go_to_scene(Peer &p, size_t peer, const ss_ &name);
	void to_scene(size_t peer, const ss_ &scene, double x, double y,
			double z, double look = NAN);
	void switch_scene(Peer &p, size_t peer, const json::Value &j,
			std::function<void(const ss_&)> refuse);
	Entity* entity_arg(const json::Value &j, const char *key, ss_ &why);
	Instance* instance_arg(const json::Value &j, Entity *&e, ss_ &why);
	bool parent_arg(const json::Value &j, const Peer &p, uint64_t &parent,
			ss_ &why, int height = 1, bool ui_child = false, bool root_ok = false);
	int height_of(uint64_t id, int d = 0);
	ss_ off_root(const Entity &e);
	bool root_type(const Entity &e)
	{
		return !e.comps.empty() && m_types[e.comps[0].type].root;
	}
	// [KIT_ROOT_EDIT] Whether it is the app root's: in no scene
	bool on_root(const Entity &e)
	{
		ss_ scene;
		scene_of(e, &scene);
		return e.kind.empty() && scene.empty();
	}
	bool parent_change(const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what,
			ss_ &why);
	void delete_change(uint64_t id,
			sv_<std::pair<uint64_t, json::Value>> &change);
	bool build_change(const ss_ &op, const json::Value &j, const Peer &p,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why);
	json::Value centre_of(const Entity &e);
	bool component_change(const ss_ &op, const json::Value &j,
			sv_<std::pair<uint64_t, json::Value>> &change, ss_ &what, ss_ &why);
	void commit(const sv_<std::pair<uint64_t, json::Value>> &change_in,
			std::deque<Change> *undo);
	sv_<std::pair<uint64_t, json::Value>> ordered(
			const sv_<std::pair<uint64_t, json::Value>> &change);
	sv_<size_t> order_of(const sv_<std::pair<uint64_t, json::Value>> &change);
	void remove_node(const Entity &e);
	void renumber(uint64_t id, const std::map<size_t, size_t> &same, size_t was);
	void apply(uint64_t id, const json::Value &after);
	// [KIT_EDIT_TICK] commit()'s nodes placed and their looks set after its
	// rows, each scene's in one access
	std::set<uint64_t> *m_place_batch = nullptr;
	struct Show {
		uint64_t id;
		ss_ show;
		int parent;
	};
	sv_<Show> m_show_batch;
	void show_nodes(const sv_<Show> &shows);

	// ---- [KIT_SESSIONS_1] Sessions (api.h): game sessions and builders'
	// private drafts beside the default round, each a round of its own from
	// the start in the app's scenes "<scene>~<id>". The members a round has
	// of its own are swapped in as the code at hand is about one
	// (enter_session(); SessionScope): the rest (types, palette, prefabs,
	// packages, rights, ids) are the server's

	static const size_t MAX_SESSIONS = 8;
	// The sections a game session writes, its own beside the start's
	// (each a copy of up to ~100 KB in memory): a write into one more is
	// refused
	static const size_t SESSION_MAX_WRITTEN = 256;
	static const int64_t SESSION_IDLE_US = 60000000;

	struct Ctx
	{
		std::map<uint64_t, Entity> entities;
		std::deque<Run> queue;
		sm_<size_t, Peer> peers;
		bool runtime_dirty = false;
		bool authored_dirty = false;
		int64_t authored_at = 0;
		std::deque<Write> pending_voxels;
		uint64_t provider = 0;
		size_t provider_comp = 0;
		std::set<ss_> inv_refused;
		sm_<ss_, std::deque<Change>> undo;
		std::map<main_context::SceneReference,
				std::set<std::tuple<int, int, int>>> owned_sections;
		Session session;
		json::Value start = json::object();
		std::map<ss_, std::map<std::tuple<int, int, int>, Mark>> marks;
		std::set<ss_> marks_dirty;
		sv_<Discarded> discarded;
		std::map<uint64_t, Removed> removed;
		json::Value raw_made = json::array();
		std::map<ss_, uint64_t> players;
		json::Value aside = json::object();
		json::Value flows = json::array();
		std::map<ss_, json::Value> play_flows;
		std::map<uint64_t, std::deque<ss_>> logs;
		std::set<uint64_t> log_dirty;
		std::map<ss_, World> worlds;
		World *w = nullptr;
		sm_<ss_, main_context::SceneReference> scenes;
		storage::Store *store = nullptr;
		std::map<ss_, std::pair<uint64_t, int64_t>> arrive;
		std::map<uint64_t, EnvClock> env_clock;
		sm_<ss_, ss_> env_sent, season_sent;
		int64_t cost_since = 0, cost_budget = 0;
		json::Value costs = json::object();
		std::map<size_t, Body> bodies;
		sm_<size_t, ss_> controls_sent;
		std::map<uint64_t, std::array<double, 6>> seat_home;
		// [KIT_VEHICLE_MOVEMENTS]
		std::map<uint64_t, Drive> drives;
		std::map<uint64_t, Mind> minds; // [KIT_GUIDE_BOTS_2] a round's creatures
		std::map<uint64_t, BotSeat> bot_seats; // [KIT_GUIDE_STATIONS]
		std::map<uint64_t, json::Value> motions;
		std::map<size_t, std::map<uint64_t, std::pair<int64_t, double>>> track_sent;
		std::map<uint64_t, std::map<ss_, json::Value>> play_params;
		std::map<uint64_t, PlayerParams> player_params; // [KIT_PLAYER_PARAMS]
		std::map<uint64_t, Attach> attached;
		std::set<ss_> action_names;
		ss_ actions_sent;
		int64_t actions_at = 0;
		std::map<std::pair<ss_, ss_>, std::array<double, 3>> scene_pos;
		std::vector<Projectile> projectiles; // [KIT_TOOLS_2]
		std::map<uint64_t, FreeObject> free_objects;
		std::map<uint64_t, OwnGrid> own;
		int64_t radar_at = 0;
		std::map<main_context::SceneReference, std::set<ss_>> free_models;
		sm_<size_t, std::set<ss_>> boxes_sent;
		int64_t clock_base = 0;
		int64_t motion_base = 0;
		std::map<ss_, Pause> pauses; // [KIT_PAUSE_ALONE]
	};
	void swap_ctx(Ctx &c);

	// [KIT_DRAFT_TYPES] What a session's types are: the game's, or a draft's
	// own from its first type edit on (GameSession::own_types). The table at
	// hand is in the members, as the round's are; each has a box of its own
	struct TypeTable
	{
		sm_<ss_, ss_> sources;
		sm_<ss_, Type> types;
		sm_<ss_, json::Value> local_types;
		std::set<ss_> palette;
		sv_<ss_> player_types;
		TypesSent types_sent;
		uint64_t types_gen = 0;
		up_<interface::WasmBox> box;
		uint64_t box_n = 0;
		// (not a member's, here at all times) The custom types a draft
		// changed: the game's row as it was then (not an object: none).
		// The others follow the game's (local_swapped())
		sm_<ss_, json::Value> base;
	};
	void swap_types(TypeTable &t);

	struct GameSession
	{
		uint64_t id = 0;
		bool draft = false;
		ss_ by; // who made it: a builder's name (a draft), a run's by
		// The instance that made it (0: none), told on_session_end
		uint64_t maker = 0;
		size_t maker_comp = 0;
		Ctx ctx;
		up_<OverlayStore> store;
		up_<TypeTable> own_types; // null: the game's
		// A draft's: the entities its edits changed (Publish's)
		std::set<uint64_t> touched;
		// The app's scenes made for it, by their names
		std::set<ss_> app_scenes;
		// Since when nobody is in it (time_us; 0: someone is)
		int64_t empty_since = 0;
		// The sections its players and entities wrote ("<scene>:x,y,z")
		std::set<ss_> written;
		// [KIT_LATE_JOIN] The players its start took in, bots too
		size_t start_players = 0;
		// [KIT_GUIDE_BOTS_2] The bots' copies made in it (one keeps it used)
		size_t bots = 0;
		// [KIT_CTF] The scene its round is played in ("": the maker's own);
		// [KIT_MAP_ROTATION] the rotation's other maps: their entities do
		// not run in it
		ss_ map;
		std::set<ss_> left_out;
		// [KIT_PREFAB_BENCH] A prefab's temporary scene (prefab_bench()): which
		// prefab, its copy's root, its box of voxels ([x0, y0, z0, x1, y1, z1]
		// or null) and where its builder came from. stamp: its voxels until
		// they are laid out (null then), retried at stamp_next (time_us)
		bool bench = false;
		ss_ prefab;
		uint64_t root = 0;
		json::Value box = json::null();
		ss_ back_scene;
		double back_pos[3] = {0, 0, 0};
		double at[3] = {0, 0, 0};
		json::Value stamp = json::null();
		int64_t stamp_next = 0;
		size_t stamped = 0;
	};
	std::map<uint64_t, up_<GameSession>> m_sessions;
	// The default round's members while a session is entered
	Ctx m_default_ctx;
	uint64_t m_active = 0;
	// The game's types while a draft's own are in the members (m_types_of's)
	TypeTable m_game_types;
	uint64_t m_types_of = 0;
	// The custom types a peer on their way out of a draft has the client
	// parts of (joined())
	std::map<size_t, std::set<ss_>> m_draft_parts;
	uint64_t m_next_session = 1;
	// The peers in a session (none: the default)
	std::map<size_t, uint64_t> m_peer_session;
	// [KIT_DRAFT_LEAVE_PLAY] The builders moved back to the default with
	// their tools on: on again there as they join
	std::set<size_t> m_tools_back;
	std::map<main_context::SceneReference, uint64_t> m_ref_session;
	// The app's scenes of ended sessions, dropped once their players are
	// out (time_us)
	sv_<std::pair<int64_t, ss_>> m_drop_scenes;
	// What runs asked (c:session_start/move/end), done after the tick's
	// rounds
	struct SessionOp
	{
		ss_ op;
		uint64_t from = 0, maker = 0, target = 0;
		size_t comp = 0;
		ss_ by;
		sv_<size_t> peers;
		// [KIT_GUIDE_BOTS_2] the bots it takes (the default's ids)
		sv_<uint64_t> bots;
		// [KIT_MINIGAMES_1] an end's result, on_session_end's third
		json::Value result = json::null();
		// [KIT_MAP_ROTATION] a start's map and the rotation's others
		ss_ map;
		std::set<ss_> left_out;
	};
	std::deque<SessionOp> m_session_ops;
	// The round's clock: game time since its start (the default's: the
	// server's)
	int64_t m_clock_base = 0;
	// [KIT_MOVING_OBJECTS] now_us() where a motion's time begins: at Play, the wave
	// from where its row says
	int64_t m_motion_base = 0;
	bool m_at_rest = false;
	// Kit's own store (a session's m_store is its overlay)
	storage::Store *m_kit_store = nullptr;
	// The start's voxel copies the sessions read, by scene
	sm_<ss_, sp_<StartCopies>> m_start_copies;

	int64_t now_us()
	{
		return interface::os::game_us() - m_clock_base;
	}

	Ctx& stash_of(uint64_t id)
	{
		return id ? m_sessions[id]->ctx : m_default_ctx;
	}
	void enter_session(uint64_t id);

	struct SessionScope
	{
		Module &m;
		uint64_t was;
		SessionScope(Module &m, uint64_t id): m(m), was(m.m_active)
		{
			m.enter_session(id);
		}
		~SessionScope(){ m.enter_session(was); }
	};
	void each_session(const std::function<void()> &f);
	void each_type_session(const std::function<void()> &f);
	void each_other_types(const std::function<void()> &f);
	bool own_types_make(ss_ &why);
	void own_types_drop();
	sv_<ss_> type_changes(const GameSession &gs);
	json::Value type_clashes(const GameSession &gs);
	void send_state_all();

	uint64_t session_of_peer(size_t peer)
	{
		auto it = m_peer_session.find(peer);
		return it == m_peer_session.end() ? 0 : it->second;
	}

	uint64_t session_of_ref(main_context::SceneReference ref)
	{
		auto it = m_ref_session.find(ref);
		return it == m_ref_session.end() ? 0 : it->second;
	}

	GameSession* active_session()
	{
		auto it = m_sessions.find(m_active);
		return it == m_sessions.end() ? nullptr : it->second.get();
	}

	bool in_draft()
	{
		GameSession *s = active_session();
		return s && s->draft;
	}

	// A scene of Kit's as the app has it in session `id`
	static ss_ app_scene(const ss_ &scene, uint64_t id)
	{
		return id ? scene+"~"+itos(id) : scene;
	}
	static uint64_t split_scene(const ss_ &app, ss_ &scene);
	sp_<StartCopies> start_copies(const ss_ &scene);

	void clear_start_copies()
	{
		for(auto &c : m_start_copies)
			c.second->clear();
	}
	void kept_to_copies(const ss_ &key);
	void save_sessions();
	void sessions_from_save();
	void session_scene(const ss_ &name, main_context::SceneReference ref);
	uint64_t make_session(bool draft, const ss_ &by, uint64_t maker,
			size_t comp, ss_ &why, const json::Value *bench = nullptr,
			const ss_ &back_scene = "");
	bool session_load(const json::Value &c, ss_ &why);
	void move_peer(size_t peer, uint64_t to);
	void round_ends(size_t peer, uint64_t from, uint64_t to);
	void end_session(uint64_t id, const ss_ &by, bool tell = true,
			const json::Value &result = json::null());
	void drop_scenes();
	bool left_out(uint64_t entity, const std::set<ss_> &maps);
	std::set<ss_> left_out_maps();
	void session_ops();
	void session_fx(const Entity &e, size_t comp, const Run &r,
			const json::Value &ops);
	json::Value session_stats();
	void make_draft(Peer &p, size_t peer,
			const std::function<void(const ss_&)> &refuse);
	void prefab_bench(Peer &p, size_t peer, const json::Value &j,
			const std::function<void(const ss_&)> &refuse);
	void bench_stamp();
	void bench_follow(Peer &p);
	void end_rounds(const Peer &p, const std::function<void(const ss_&)> &refuse);
	void remove_bots(const Peer &p, const std::function<void(const ss_&)> &refuse);

	// (4z37i) Whether End all rounds and Remove all bots have anything to
	// do (a game session; a bot made in play in the default or one), in the
	// editor state ("rounds", "bots"), sent to the builders as either turns.
	// simplified: reckoned twice a second (a walk of each round's entities),
	// not at each session's start and end and each bot's making and removal
	bool m_rc_rounds = false, m_rc_bots = false;
	int64_t m_rc_at = 0;
	void round_controls_tick();
	void remove_bot(uint64_t bid);
	void publish(Peer &p, bool anyway,
			const std::function<void(const ss_&)> &refuse);
};

}
// vim: set noet ts=4 sw=4:
