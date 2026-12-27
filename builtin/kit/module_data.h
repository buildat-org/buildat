// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's own header, what comes before struct Module: the limits, Link,
// Instance, Entity, Type, Peer, World and the other structures it
// holds, and the helpers they need. Included by module.h inside
// namespace kit ([FILE_SPLITS_1203]: moved out as it was).

// [KIT_WORKBENCH_WEB_LOCAL] A server in the page (util/web_server.cmake)
// reaches no Aitta: publishing as the server is refused with this, which
// the editor's Publish entries say (state no_publish)
#ifdef BUILDAT_WEB_MODULE
static const char *NO_PUBLISH = "A game running in the page cannot publish: "
		"use Export this game, and import the file on a server to publish it";
#else
static const char *NO_PUBLISH = nullptr;
#endif

// A signal passed along more links than this is a loop, and cut
static const int MAX_HOPS = 16;
static const size_t MAX_QUEUE = 4096;
// [KIT] stage 7b's first part: named timers an instance (c:after)
static const size_t MAX_TIMERS = 64;
// [KIT] stage 4l: the window costs are measured over
static const int64_t COST_WINDOW_US = 5000000;
// A run's slice of the box's meter is its budget() / this (about 5 ms of
// a plain loop); a tick works through TICK_SLICES of them at most
static const int64_t SLICE_DIV = 20;
static const int64_t TICK_SLICES = 4;
// [KIT_INPUT_ACTIONS] The actions a type declares, the actions in the
// world at once (the clients' key store's room), a client's acts a
// second (kit:action, kit:use and kit:exit together; [KIT_USE_FLOOD])
// and their burst, and how often "held" comes
static const size_t MAX_TYPE_ACTIONS = 8, MAX_ACTIONS = 16;
static const double ACTION_RATE = 20, ACTION_BURST = 40;
// [CLIENT_RESUME] A player with no connection is away to a kit/table after
// this long (time_us): a minute, or BUILDAT_AWAY_S (a check's)
static int64_t table_away_us()
{
	static const char *s = getenv("BUILDAT_AWAY_S");
	return (s && *s ? atoi(s) : 60) * (int64_t)1000000;
}
// [KIT_REPORT] kit.report's value's bytes at most (as JSON)
static const size_t REPORT_MAX = 1024;
// A builder's generator builds: their allowance in a build's call budgets
// (a build costs what its run spent, BUILD_MIN at least; [KIT_BUILD_SLICED]
// owed BUILD_BURST at most), BUILD_RATE a second coming back up to
// BUILD_BURST; an edit that would build with less is refused.
// simplified: a refusal, not a build deferred; the allowance a peer's, not
// a name's (a reconnect starts it full; a slow way round it)
static const double BUILD_RATE = 0.2, BUILD_BURST = 1, BUILD_MIN = 0.05;
// [KIT_INTERP_BUDGETS] In the interpreter a body's batch and a build get
// these times the engine's budget (box_call())
static const int64_t INTERP_STEP = 4, INTERP_BUILD = 16;
// [KIT_BUILD_SLICED] (kit_plan 4z37p) A generator's build in slices of this
// time each (the box's count hook yields it), a slice a tick, BUILD_CAP of
// a build's call budgets at most in all
static const int64_t BUILD_SLICE_MS = 10, BUILD_SLICE_MS_INTERP = 20;
static const int64_t BUILD_CAP = 10;
static const int64_t HELD_EVERY_US = 100000;
static const size_t MAX_TYPE_SOURCE = 256 << 10;
// [KIT_CUSTOM_TYPES] A project's own types (local/<name>): how many, each
// part's bytes (its declaration's too), and a "kit:type" packet's
// The game's own kinds, each a store row "<kind>:<author>/<n>", and the word for
// them: an export's and a checkpoint's (the uploads they wear, "texture:<hash>",
// are apart: named by their bytes and never deleted)
static const std::pair<const char*, const char*> OWN_KINDS[] = {{"type", "types"},
		{"item", "items"}, {"sound", "sounds"}, {"voxel", "voxel types"},
		{"prefab", "prefabs"}, {"weave", "recipe textures"}};
static const size_t MAX_LOCAL_TYPES = 64, MAX_LOCAL_SOURCE = 64 << 10,
		MAX_LOCAL_CLIENT = 32 << 10,
		MAX_TYPE_PACKET = MAX_LOCAL_SOURCE * 2 + MAX_LOCAL_CLIENT * 2 + 1024;
// A zone's or an owned volume's extent in cells, each way, and the cells
// a volume has at most
static const int MAX_EXTENT = 64;
static const int MAX_VOLUME = 64;
// [KIT_PLANE] stage 3: kit/polygon's points at most (its edit, 18 bytes a point
// written to the 1/16, a set's packet: MAX_SET_PACKET). [KIT_POLYGON_POINTS] 512:
// a skyline in one piece (its crossing check about 1 ms; a step's queries look at
// runs of its edges, move.lua's CHUNK)
static const size_t MAX_POLYGON_POINTS = 512;
// [KIT_SIDE_SCENERY] its points' reach from its place each way (512 wide: a
// skyline or a ridge in one piece); the other looks keep MAX_EXTENT
static const int MAX_POLYGON_EXTENT = 256;
// [KIT_CTF] A region's extent each way: the World's whole height, so a
// map-wide region and a column down to the World's bottom fit;
// [KIT_AIRSHIPS_2] the widest World's side (kit/terrain's width), so one
// covers a whole 1024 heightmap (the airships template's deadly ground)
static const int MAX_REGION_EXTENT = 2048;
// The cells a grants type's c:set_voxel sets at most (its box)
static const int MAX_SET_CELLS = 4096;
// [KIT_RTS] c:voxels_at's cells a call at most, and a world cell's farthest
// coordinate (c:set_voxels_at's; past it no cell)
static const int MAX_READ_CELLS = 4096, MAX_WORLD_CELL = 1 << 20;
// [KIT_CTF] c:explode: its radius in cells (a sphere of about 3050 cells
// at most), the reach of its kill and hurt radii, the entities told
// (on_blast), and Kit's blasts a second (a server's, every round's
// together) and their burst
static const double MAX_BLAST_RADIUS = 9, MAX_BLAST_REACH = 32;
static const size_t MAX_BLAST_TOLD = 64;
static const double EXPLODE_RATE = 4, EXPLODE_BURST = 16;
// [KIT_PARTICLES] c:effect: the particles of a burst, the colours and voxel
// materials it shares them between, how far from a player it is sent at
// most (m), and Kit's bursts a second (a server's, every round's together)
// and their burst
static const int MAX_EFFECT_PARTICLES = 256;
static const unsigned MAX_EFFECT_KINDS = 4;
static const double MAX_EFFECT_RANGE = 128;
static const double EFFECT_RATE = 240, EFFECT_BURST = 480;
// [KIT_VOXEL_STATES] A voxel_box's extent each way, a pattern parameter's
// bytes and the voxel names in it at most
static const int MAX_VOXEL_BOX = 16;
static const size_t MAX_PATTERN = 32768;
static const size_t MAX_PATTERN_NAMES = 256;
// The most of an item a player has (Kit's own counts, c:add)
static const int64_t MAX_ITEMS = 1000000;
// What an editor's packet may be and do
static const size_t MAX_EDIT_PACKET = 4096;
// [KIT_AGENT_VISUALS] An entity's comments at most, and an edit packet of
// them (JSON's escapes: a character at most six bytes, as \u001f is)
static const size_t MAX_COMMENTS = 4096;
static const size_t MAX_COMMENTS_PACKET = 6 * MAX_COMMENTS + 256;
// [JAM_EDITOR] A set of a song (jam's text, Brimstone's 7 KB): its newlines
// and quotes two bytes each in JSON
// simplified: a song of many other escapes (\u....) nears jam's 64 KB sooner
static const size_t MAX_SET_PACKET = 2 * interface::jam::MAX_TEXT + 256;
// [KIT_SIGNALS_LIVE] The most of a value a builder's test sends
static const size_t MAX_TRY_VALUE = 512;
// The most of an output's value a watcher is told, and how often
static const size_t WATCH_VALUE_BYTES = 64;
static const int64_t WATCH_EVERY_US = 200000;
static const size_t MAX_STRING = 256;
static const double MAX_COORD = 30000;
static const size_t MAX_ENTITIES = 4096;
// [KIT_NESTING] The levels of entities under entities a scene has at most
static const int MAX_NEST = 16;
// [KIT_PREFAB_ROOT] What a placed prefab's members are under
static const char *const PREFAB_ROOT = "kit/prefab_copy";
// [KIT_COMPONENTS] What moves a free object by a function of the round's time
static const char *const WAVE_TYPE = "kit/wave";
// [KIT_SYMMETRY]
static const char *const SYMMETRY_TYPE = "kit/symmetry";
// [KIT_VEHICLE_MOVEMENTS] A free object's course there and back, a movement
static const char *const COURSE_TYPE = "kit/course";
// [KIT_AIRSHIPS] Who builds on a free copy in play and what a voxel costs; the
// players' money for the round; a ship's core voxel (one a ship, stage 4's)
static const char *const HULL_TYPE = "kit/hull";
static const char *const WALLET_TYPE = "kit/wallet";
static const char *const CORE_VOXEL = "kit/core";
// [KIT_AIRSHIPS] stages 3-5: a ship's parts summed for its movement, its radar,
// the zone whose `deadly` loses a ship touching it
static const char *const ENGINE_TYPE = "kit/engine";
static const char *const RADAR_TYPE = "kit/radar";
static const char *const TRIGGER_TYPE = "kit/trigger_zone";
// [KIT_PIECES] kit/board, and what it hears of the kit/table beside it
static const char *const BOARD_TYPE = "kit/board";
static const std::set<ss_> BOARD_HEARS = {"began", "round", "turn", "timeout",
		"ended", "back", "all_done", "acts_again", "skipped"};
// [KIT_RACE_PIECES] its state `last` its scene's (share_checkpoints())
static const char *const CHECKPOINT_TYPE = "kit/checkpoint";
static const char *const LOBBY_TYPE = "kit/lobby"; // [KIT_LOBBY_OUT_OF_PLAY]
static const size_t MAX_LINKS = 64;
// [KIT_COMPONENTS] Components an entity has at most, by Add component
static const size_t MAX_COMPONENTS = 16;
// [KIT] stage 4g: the builders' voxel types and uploaded textures a save
// has at most, and what an upload may be
static const size_t MAX_VOXEL_TYPES = 256, MAX_TEXTURES = 256;
static const size_t MAX_ITEM_TYPES = 256; // [KIT_TOOLS_1]
// [KIT_SOUNDS] the sounds a save has at most, a sound's params' length
static const size_t MAX_SOUNDS = 256, MAX_SOUND = 2048;
// [KIT_TEXTURE_DESIGNER] the recipe textures a save names at most
static const size_t MAX_WEAVES = 256;
static const size_t MAX_PROJECTILES = 256; // [KIT_TOOLS_2] a round's
static const size_t MAX_TEXTURE_BYTES = 64 << 10;
static const uint32_t MAX_TEXTURE_SIDE = 128;
// An editor's undo goes back this many edits
static const size_t UNDO_MAX = 50;
// [KIT_VOXEL_EDITS] The edited sections "kit:edited" lists at most
static const size_t MAX_EDITED_LISTED = 256;
// [KIT] stage 4d: the entities play makes at most (copies), a prefab's
// members, the lines an entity's log keeps, the signals a tick shows the
// builders flowing
static const size_t MAX_MADE = 1024;
static const size_t MAX_PREFAB = 64;
// [KIT_GENERATORS] The children a generator's build makes at most: with
// the generator, a prefab's members; [KIT_GENERATORS] (4z37f) a type's
// `children` up to MAX_BUILT_MOST (a track's lap of road, walls and junk)
static const size_t MAX_BUILT = MAX_PREFAB - 1;
static const size_t MAX_BUILT_MOST = 1023;
// [KIT_PREFAB_VOXELS] A prefab's voxel box each way, and the kinds of cell
// (a voxel, its param and tint) in it at most
static const int MAX_PREFAB_BOX = 64;
static const size_t MAX_PREFAB_KINDS = 256;
static const size_t LOG_LINES = 50;
static const size_t MAX_FLOWS = 64;
// [KIT] stage 4f: a brush's radius at most, a fill's side and depth at most;
// on a heightmap a dab's step a strength (metres) and the slope (rise a
// metre) its ground turns stone over (builtin/heightmap's generation's)
static const int MAX_BRUSH = 12;
// [KIT_AIRSHIPS_2] a kit/terrain_region's side at most
static const int MAX_WORLD_REGION = 128;
static const int MAX_FILL = 64;
// [KIT_AGENT_NEXT_2] an edit_terrain area's side (65536 samples a call)
static const int MAX_AREA = 256;
static const double HM_STEP = 0.25;
static const float HM_ROCK_SLOPE = 0.35f;
// [KIT_HEIGHTMAP_REGEN_LOSS] The edited samples' rows' chunk side, and how
// far round an edited sample a generated one is blended toward it
static const int HM_EDIT_CHUNK = 64, HM_BLEND = 4;
// on_remove runs inside the run that removed: so deep at most
static const int MAX_REMOVE_DEPTH = 4;
// [KIT] stage 5: what a Kit package may be, packed and unpacked, and the
// packages a save has at most
static const size_t MAX_PACKAGE_BYTES = 1 << 20, MAX_PACKAGE_UNPACKED = 4 << 20;
// [KIT_SCENE_PACKAGES] A scene package's zip and its files unpacked (what
// template_refusal() lets through, with room for its composition)
static const size_t MAX_SCENE_BYTES = 40 << 20, MAX_SCENE_UNPACKED = 64 << 20;
static const size_t MAX_PACKAGES = 128;

struct Link
{
	ss_ output;
	uint64_t to = 0;
	ss_ input;
	// [KIT] stage 4l: its signals are drawn for players too, in play
	bool visible = false;
	// [KIT_SCENE_PACKAGES] a target by its name (to 0): the entity of that
	// name in the scene of the player who set the signal off ("to_name")
	ss_ name;
};

struct Instance
{
	ss_ type; // "<author>/<name>"
	int64_t version = 1; // authored: the type's version it was made with
	json::Value params = json::object(); // authored
	sv_<Link> links; // authored
	json::Value state = json::object(); // runtime
	ss_ disabled; // runtime: why, "" while it runs
	// runtime: its timers (c:after), each by its name and player ("" the
	// shared one), when due on the game's clock, and who set off the run
	// that set it ([KIT] stage 7b's first part: named, many an instance)
	struct Timer {
		ss_ name, player;
		int64_t due_us = 0;
		ss_ by;
	};
	sv_<Timer> timers;
	// runtime: the players in its zone, by their entity's id ([KIT] stage
	// 4d: saved, so a restart does not enter them again)
	std::set<ss_> inside;
	// authored: a prefab copy's parameters set on this copy, kept as the
	// prefab changes ([KIT] stage 4d)
	std::set<ss_> overrides;
	// authored ([KIT_API_1]): what a migrate (or an edited local/ type's
	// file) left out, {name: value}, kept for its builder (get_entity, the
	// builder op clear_old_params); undefined if none
	json::Value old_params;
	// authored: the keys a newer Kit wrote that this one does not read,
	// written back as they were; undefined if none
	json::Value rest;
	// runtime, not saved ([KIT] stage 4l): the meter it spent in this cost
	// window
	int64_t spent = 0;
};

struct Entity
{
	uint64_t id = 0, parent = 0;
	// "app", "scene", "player" (runtime, [KIT] stage 4d) or "" (an entity)
	ss_ name, kind;
	bool has_pos = false;
	double pos[3] = {0, 0, 0};
	// [KIT] stage 4e2: its turn round y, degrees 0...360 (its node's, its
	// look turning with it). [KIT_FREE_ROTATION] pitch and roll too, Urho3D's
	// Quaternion(pitch, yaw, roll) (roll first, then pitch, then yaw)
	double yaw = 0, pitch = 0, roll = 0;
	sv_<Instance> comps;
	uint32_t node = 0; // a positional one's node in its scene
	// [KIT_SCENE_PACKAGES] a UI element on the root: its node in each scene
	// (node 0), by the scene's name
	std::map<ss_, uint32_t> nodes;
	// [KIT_PREFAB_ROOT] authored: a placed prefab's root (kit/prefab_copy),
	// {"of", "version", "voxels" (the prefab's voxels_version this copy last
	// stamped, if it has any)}, its members its built children. Made in play
	// (c:spawn, no root): each member's {"of", "version", "member", "copy"
	// (the copy's first entity)}. Undefined if none
	json::Value prefab;
	// authored ([KIT_GENERATORS]): a generator's child, {"by" (its id),
	// "member" (its number in the build), "moved": true (put elsewhere by
	// a builder: a rebuild keeps its place)}; undefined if none
	json::Value built;
	// authored ([KIT_AGENT_VISUALS]): a builder's notes on it, as comments
	// in code are (MAX_COMMENTS bytes), in the editor state only: never sent
	// to a client that is not editing
	ss_ comments;
	// runtime ([KIT] stage 4d): made in play (0: authored), 'g' a game
	// change or 'b' a build by made_by (a player's name), and the instance
	// that made it
	char made = 0;
	ss_ made_by;
	uint64_t maker = 0;
	size_t maker_comp = 0;
	// runtime: a guest's player entity (an agent's play body too), left
	// out of the runtime row ([KIT_REPORT_1123]: one there at a stop came
	// back to the next of that name, its per_player entries with it)
	bool guest = false;
	// authored ([KIT_API_1]): the keys a newer Kit wrote that this one does
	// not read, written back as they were; undefined if none
	json::Value rest;
};

// [KIT_API_1] The keys of j not in known, undefined if none
static json::Value rest_of(const json::Value &j, const std::set<ss_> &known)
{
	json::Value r;
	for(json::Iterator it(j); j.is_object() && it; ++it){
		if(known.count(it.key()))
			continue;
		if(r.is_undefined())
			r = json::object();
		r.set(it.key(), (*it).deepcopy());
	}
	return r;
}
// Puts rest's keys into j where j has none of that name
static void put_rest(json::Value &j, const json::Value &rest)
{
	for(json::Iterator it(rest); rest.is_object() && it; ++it)
		if(j.get(it.key()).is_undefined())
			j.set(it.key(), *it);
}
static const std::set<ss_> ENTITY_KEYS = {"id", "parent", "name", "kind",
		"prefab", "built", "comments", "pos", "yaw", "pitch", "roll",
		"components"};
static const std::set<ss_> COMPONENT_KEYS = {"type", "version", "params",
		"old_params", "overrides", "links"};

// [KIT_DRAFT_TYPES] Whether two custom types' rows have the same files (not
// an object: no type)
static inline bool same_type(const json::Value &a, const json::Value &b)
{
	return a.is_object() == b.is_object() &&
			jstr(a, "source") == jstr(b, "source") &&
			jstr(a, "client") == jstr(b, "client");
}

struct Type
{
	json::Value decl;
	std::set<ss_> inputs, outputs, handlers, shared;
	// [KIT_UI_COMPONENTS] The state each player has their own of, {"player:
	// <id>": value} (per_player = true): each client is sent only theirs
	std::set<ss_> per_player;
	// [CRAG_BEST_RESET] The state play never resets (kept = true): Play, Stop,
	// a round and a restart keep it, the save's runtime row holds it (never
	// the start's); a builder's op clear_kept puts its defaults back
	std::set<ss_> kept;
	// [CRAG_BEST_RESET] It reads the entities linking to it (linked_in =
	// true: c.linked_in = {input = {id...}}), and reaches them
	bool linked_in = false;
	// [KIT_ZONE_SHAPES] Its file names params_of: its runs carry the same
	// entity's other components' parameters (c:params_of)
	bool params_of = false;
	// [KIT_PIECES] It is kit/board or its file names c.board: its runs carry
	// its entity's board (board_lit)
	bool board = false;
	// [KIT_PIECES] The state no client nor agent is told while Running (secret =
	// true): left out of get_state and of a start made of a round
	std::set<ss_> secret;
	// [KIT_SCENE_PACKAGES] It reads the listed scenes (listed = true:
	// c.listed, each scene with a kit/scene_info listing it)
	bool listed = false;
	// [KIT_TABLE] It reads its entity's children (reads_children = true:
	// c.children = {id...}, in id order), and reaches them
	bool reads_children = false;
	// [KIT] stage 4d: each signal's value's type ("any" where the file
	// gives none; "none": no value)
	sm_<ss_, ss_> in_types, out_types;
	// It reads every player entity (reads_players = true); it is on each player
	// entity, not placed (player = true)
	bool players = false, player = false;
	// [KIT_PARTICLES] The parameter saying which world event its on_event
	// takes (events = "<param>"; "": none)
	ss_ events;
	// [KIT_TOOLS_1] A player's type builders also place on entities
	// (placeable = true: kit/health); it is health (health = true: on_hit,
	// what a hit damages), equipment (equipment = true: the hands slot,
	// on_tool, the wear)
	bool placeable = false, health = false, equipment = false;
	// [KIT_MINIGAMES_1] It is a team (team = true: the Team interface, its
	// state members and score); it reads every team (reads_teams = true)
	bool team = false, teams = false;
	// [KIT_RTS] A unit a player commands (unit = true: its param team, the
	// orders' on_order; kit/unit); [KIT_RTS] (4z37zzo) it reads its scene's
	// units (reads_units = true: c.units, c:order)
	bool unit = false, units = false;
	// [KIT_RTS] Its number parameter that is how far a unit sees for its
	// team under fog of war (vision = "<param>"; "": none)
	ss_ vision;
	// [KIT_CTF] It reads its scene's regions (reads_regions = true:
	// c:region_at)
	bool regions = false;
	// Its client part, <name>.client.lua beside it ("" none)
	ss_ client;
	bool client_input = false; // [KIT_UI_PRESS_LOCAL] it names on_input
	bool usable = false, owns_voxel = false;
	// It provides the players' inventory (inventory = true)
	bool inventory = false;
	// [KIT] stage 4c: it places players at the round's start (spawn), it
	// says what players keep between plays (between_plays), it goes on the
	// app root (root)
	bool spawn = false, between_plays = false, root = false;
	// [KIT_NO_WORLD_TYPES]
	bool no_position = false;
	// [KIT] stage 4e: it is the World (kit/terrain; the first on the root)
	bool world = false;
	// [KIT_ENVIRONMENT] it is an environment (kit/environment: the root's
	// for every scene, a scene's own for it)
	bool environment = false;
	// [KIT_SINGLE] at most one a holder (single = true: the app root, a scene)
	bool single = false;
	ss_ spawn_param;
	// Its voxel writes are builds by the player who set the run off, not
	// game changes (builds = true)
	bool builds = false;
	int64_t version = 1;
	// [KIT_GENERATORS] (4z37f) the children its on_build makes at most
	size_t children = MAX_BUILT;
	// The position parameters that are its zone's, its owned volume's and
	// its grants' extent ("" for none)
	ss_ zone, volume, grants;
	// [KIT] stage 4j: the position parameter that is its region's extent
	// ("" none): it decides digging, placing, entering, pvp and damage in
	// it by its state's rules and owners
	ss_ region;
	// [KIT_VOXEL_STATES] The position parameter that is the box its
	// c:set_voxels writes in ("" none), and whether its runs read that
	// box's voxels (reads_voxels = true)
	ss_ voxel_box;
	bool reads_voxels = false;
	// [KIT_RTS] Its runs read and write the World's cells (world_voxels =
	// true: c:voxel_at, c:voxels_at, c:set_voxels_at)
	bool world_voxels = false;
	// [KIT_AIRSHIPS_2] The position parameter that is its kit/terrain_region
	// box ("" none): the World's voxels Kit generates in it
	ss_ world_region;
	// [KIT_SYMMETRY] Its parameters' kinds in space (api.h), as kit/symmetry's
	// copies take them: declared (space = {}) or of its boxes
	std::map<ss_, ss_> space;
};

// [KIT_VOXEL_STATES] A voxel pattern (a "voxels" parameter): a box's
// size, its voxel names and each cell's index in them, in box order (x
// fastest, then z, then y). Its text: "<sx> <sy> <sz>;<name> ...;<run>
// ..." with a run "<i>" or "<i>*<n>" (i from 0); "" is no pattern
struct Pattern
{
	int n[3] = {0, 0, 0};
	sv_<ss_> names;
	sv_<uint16_t> cells;
};

static bool voxel_name_ok(const ss_ &v)
{
	if(v.empty() || v.size() > 64)
		return false;
	for(char c : v)
		if(!isalnum((unsigned char)c) && c != '_' && c != ':' && c != '/')
			return false;
	return true;
}

// The pattern in `text`, or false and why
static bool parse_pattern(const ss_ &text, Pattern &out, ss_ &why)
{
	out = Pattern();
	if(text.size() > MAX_PATTERN){
		why = "a pattern of at most "+itos(MAX_PATTERN)+" bytes";
		return false;
	}
	const size_t a = text.find(';'), b = a == ss_::npos ? a :
			text.find(';', a + 1);
	if(b == ss_::npos){
		why = "a pattern: \"<sx> <sy> <sz>;<names>;<runs>\"";
		return false;
	}
	{
		std::istringstream is(text.substr(0, a));
		size_t total = 1;
		for(int k = 0; k < 3; k++){
			if(!(is >> out.n[k]) || out.n[k] < 1 || out.n[k] > MAX_VOXEL_BOX){
				why = "a pattern's size: three whole numbers 1..."+
						itos(MAX_VOXEL_BOX);
				return false;
			}
			total *= out.n[k];
		}
		out.cells.reserve(total);
	}
	{
		std::istringstream is(text.substr(a + 1, b - a - 1));
		ss_ v;
		while(is >> v){
			if(!voxel_name_ok(v) || out.names.size() >= MAX_PATTERN_NAMES){
				why = "a pattern's names: at most "+itos(MAX_PATTERN_NAMES)+
						" voxel names";
				return false;
			}
			out.names.push_back(v);
		}
	}
	const size_t total = (size_t)out.n[0] * out.n[1] * out.n[2];
	std::istringstream is(text.substr(b + 1));
	ss_ run;
	while(is >> run){
		const size_t star = run.find('*');
		char *end = nullptr;
		const long i = strtol(run.c_str(), &end, 10);
		long n = 1;
		if(star != ss_::npos)
			n = strtol(run.c_str() + star + 1, nullptr, 10);
		if(end == run.c_str() || (star == ss_::npos ? *end != 0 :
				end != run.c_str() + star) || i < 0 ||
				(size_t)i >= out.names.size() || n < 1 ||
				out.cells.size() + n > total){
			why = "a pattern's runs: \"<i>\" or \"<i>*<n>\", its cells "+
					itos(total);
			return false;
		}
		out.cells.insert(out.cells.end(), n, (uint16_t)i);
	}
	if(out.cells.size() != total){
		why = "a pattern of "+itos(total)+" cells has "+
				itos(out.cells.size());
		return false;
	}
	return true;
}

// A box's voxels (names in box order) as a pattern's text
static ss_ encode_pattern(const int n[3], const sv_<ss_> &cells)
{
	sv_<ss_> names;
	sm_<ss_, size_t> index;
	ss_ runs;
	for(size_t i = 0; i < cells.size();){
		auto it = index.find(cells[i]);
		if(it == index.end()){
			it = index.insert(std::make_pair(cells[i], names.size())).first;
			names.push_back(cells[i]);
		}
		size_t j = i + 1;
		while(j < cells.size() && cells[j] == cells[i])
			j++;
		runs += (runs.empty() ? "" : " ")+itos(it->second)+
				(j - i > 1 ? "*"+itos(j - i) : "");
		i = j;
	}
	ss_ o = itos(n[0])+" "+itos(n[1])+" "+itos(n[2])+";";
	for(size_t i = 0; i < names.size(); i++)
		o += (i ? " " : "")+names[i];
	return o+";"+runs;
}

struct Run
{
	uint64_t entity = 0;
	size_t comp = 0;
	ss_ handler;
	json::Value args = json::array();
	ss_ by = "app"; // who caused it, carried along the links
	int hops = 0;
	// [KIT_TRY_INPUTS] The peer + 1 of the builder whose Try it is (0:
	// none), told what it emits
	size_t tried = 0;
	// [KIT_PIECES] Set off by a player's report, itself or by what that set off
	bool of_report = false;
	// [KIT_AFTER_DRIFT] on_timer's: the timer's due time; set again in
	// its own handler, it counts from that, not from the tick it ran in
	int64_t timer_due = 0;
};

struct Write
{
	main_context::SceneReference scene = nullptr;
	pv::Vector3DInt32 p;
	ss_ voxel, by;
	// Its origin while Running ([KIT] stage 4c): 'g' a game change, 'b' a
	// build by the player in `by`, 'k' kept as it is made (by `by`)
	char origin = 'g';
};

struct Peer
{
	ss_ name, scene;
	int64_t vibrated = 0; // [KIT_SOUND_TO] when last, os::time_us()'s
	double pos[3] = {0, 0, 0};
	// [KIT_MOVING_OBJECTS] The moving object their body stands on (0: none) and
	// where they would be with it at rest: what their node says
	uint64_t frame = 0;
	double frame_rest[3] = {0, 0, 0};
	bool editing = false;
	// [KIT_JOIN_ORIGIN_POSITION] Joined, the join's runs (a spawner's
	// teleport) not done yet: in no zone, its place the app's
	bool spawning = false;
	// [KIT_RTS] Through round_join(), its runs (a team's join among them) not
	// done yet: under fog, while in no team, they see none of the fogged
	bool joining = false;
	// [KIT_LOBBY_OUT_OF_PLAY] In a kit/lobby's lobby or result (its
	// out_of_play on), not editing: lobby_out_tick()'s
	bool lobby_out = false;
	// [KIT_CLIENT_REACT] (9) and that lobby's keep_own_body on: their body
	// still drawn on their own client (set_pose()'s flag 8)
	bool lobby_keep = false;
	// The tools' colour (an index of COLORS, -1 while they are off), the
	// selected entity (0: none) and the cursor (null: none), which the
	// other builders see
	int color = -1;
	uint64_t sel = 0;
	json::Value cursor = json::null();
	// Their player entity ([KIT] stage 4d; 0 before they have a name)
	uint64_t player = 0;
	// [KIT] 4d's answer: no account (a guest, p1...): their entity goes
	// when they leave or log in
	bool guest = false;
	// [KIT] stage 4j: where they last stood that they may enter (a refused
	// region puts them back), and when they were last told why
	double ok_pos[3] = {0, 0, 0};
	bool has_ok = false;
	int64_t told_us = 0;
	// [WEB_LOAD_TIDY] Ticks since they have the whole scene; -1: "kit:whole"
	// was sent
	int whole = 0;
	// [KIT_INPUT_ACTIONS] The actions they hold: when pressed and when
	// "held" last came (game_us); their allowance of acts (time_us)
	std::map<ss_, std::pair<int64_t, int64_t>> held;
	// [CLIENT_RESUME] Whether the tables here were told that they are away
	// (m_away)
	bool away_told = false;
	double action_tokens = ACTION_BURST;
	int64_t action_at = 0;
	// Their generator builds' allowance (BUILD_RATE; time_us)
	double build_tokens = BUILD_BURST;
	int64_t build_at = 0;
	// [KIT_USE_FLOOD] The refusal last logged and when (time_us): the
	// same one again is logged once a second at most
	ss_ refused_why;
	int64_t refused_at = 0;
	// [KIT_UI_COMPONENTS] Their own of each per_player state as last sent
	// ("<entity>:<key>": JSON), and the UI buttons they hold
	std::map<ss_, ss_> mine_sent;
	std::set<uint64_t> ui_held;
	// [KIT_PLAYER_PARAMS] "kit:pparams" as last sent ("": none; "-" nothing
	// sent yet: a joining client is told, what it had from elsewhere dropped)
	ss_ pparams_sent = "-";
	// [KIT_UI_PRESS_LOCAL] what of its session's "kit:ui_links" they were told
	ss_ ui_links_sent = "-";
	// [KIT_EDIT_MODE_FPS] kit:edit_state's keys as last sent (JSON): one the
	// same again goes by name in "same", not again (about 100 KB a state
	// in edit mode, the types' declarations most of it)
	std::map<ss_, ss_> state_sent;
	// [KIT_AGENTS] An agent's: its account, whose name its prefabs and voxel
	// types are under ("" for everyone else: theirs are under `name`)
	ss_ account;
	// [KIT_AGENT_NEXT_1] The server's camera while it plays no body: no
	// entity, no round, no act of its own (act_allowed())
	bool still = false;
	// [KIT_PAUSE_ALONE] Their pause menu (or a page of it) up ("kit:menu")
	bool menu = false;
	// [MUSIC_SYNTH] The music last sent ("kit:music"): "<entity>:<the
	// song's hash>:<t0>" ("" none) and its mood
	ss_ music_key, music_mood;
};

// Whose name a peer's prefabs, voxel and item types are under
static const ss_ &author_of(const Peer &p)
{
	return p.account.empty() ? p.name : p.account;
}

// A builder's colour while their tools are on: the first one no other
// builder has
static const char *COLORS[] = {"#ff5a4a", "#4aa0ff", "#50d050", "#ffb030",
	"#c060ff", "#30d0d0", "#ff70c0", "#c0c040"};
static const int NUM_COLORS = sizeof COLORS / sizeof COLORS[0];

// [KIT] stage 4c: a cell play changed and who: a build ('b', kept only if a
// builder keeps it at Stop) or kept as it is made ('k': a live edit, or a
// build with "Always keep builds"), and the voxel it was given. A cell the
// game changed has none; a build whose voxel is another at Stop was
// changed by the game after (the last writer's). A game write leaves a 'k'
// mark: Stop writes the cell back as edited. [KIT_ROUND_START] A build over
// an edit keeps the edit under it (under_by, under_id), given back when the
// build is discarded or the game writes over it
struct Mark
{
	char kind = 'b';
	ss_ by;
	uint32_t id = 0;
	ss_ under_by; // empty: no edit under it
	uint32_t under_id = 0;
};

// A build Stop discarded: its cell and final voxel, until the next Play;
// or ([KIT] stage 4d) an entity a player made (`entity` its row) or removed
// (`removed`, `entity` the authored one)
struct Discarded
{
	ss_ scene;
	int p[3] = {0, 0, 0};
	uint32_t id = 0;
	ss_ by;
	json::Value entity;
	bool removed = false;
};

// [KIT] stage 4d: an authored entity play removed, back at Stop: a game
// change, or a build ('b') of a player's
struct Removed
{
	Entity e;
	char origin = 'g';
	ss_ by;
};

// [KIT] stage 4f: a decoration on a heightmap surface: a voxel object of
// its structure's model, turned about y (degrees)
struct Decor
{
	ss_ structure;
	float x = 0, y = 0, z = 0, yaw = 0;
	unsigned node = 0;
	// [KIT_HEIGHTMAP_REGEN_LOSS] put by a builder (the decorate brush): kept
	// over a regeneration, as the edited samples are
	bool hand = false;
};

// One edit: the entities it changed as they were before (null: not there),
// in the order an undo puts them back
struct Change
{
	sv_<std::pair<uint64_t, json::Value>> before;
	// [KIT] stage 4f: a terrain stroke (its id, -1: none), all its dabs one
	// change: the World's cells as they were before its first write to
	// each, a heightmap's samples likewise, and the decorations it put on
	// a heightmap (their ids in Kit's list)
	int64_t stroke = -1;
	std::map<std::tuple<int, int, int>, uint32_t> cells;
	std::map<std::pair<int, int>, std::pair<float, heightmap::Weights>>
			samples;
	sv_<uint64_t> decor;
	// [KIT_EDIT_VOXELS] a voxel edit's scene (the builder's), its cell in
	// cells; nullptr: the World's
	main_context::SceneReference scene = nullptr;
	// [KIT_VOXEL_EDITS] a regeneration's sections (the World's), their
	// cells that differed from the generator's in cells: undone once they
	// are generated again
	sv_<pv::Vector3DInt16> regen;
	// [KIT_HEIGHTMAP_REGEN_LOSS] a heightmap stroke's samples' edit marks
	// as they were (false: not edited), and a regeneration of all (its
	// undo the previous heightmap put back)
	std::map<std::pair<int, int>, std::pair<bool, std::pair<float,
			heightmap::Weights>>> hm_marks;
	bool hm_restore = false;
	// [KIT_PREFAB_VOXELS] stroke -3: a prefab's place, its entities in
	// before and its voxels' cells in cells (scene's), undone together
	// [KIT_SYMMETRY] the decorations it removed (kit/symmetry's copy over
	// the other slices), put back by its undo
	sv_<Decor> decor_gone;
	// [KIT_CUSTOM_TYPES] a custom type's put or delete: its name ("" none)
	// and its row before (not an object: there was none)
	ss_ local_type;
	json::Value local_before;
	// [KIT_DRAFT_TYPES] a publish's custom types, in the same undo as its
	// entities: each one's row before it (not an object: none)
	sv_<std::pair<ss_, json::Value>> types;
	// [CRAG_BEST_RESET] a clear_kept's instance (kept_id 0: none) and its
	// kept state before
	uint64_t kept_id = 0;
	size_t kept_comp = 0;
	json::Value kept_before;
	// [KIT_BUILD_SLICED] which commit() made it (a sliced build's landing
	// joins its edit's)
	uint64_t serial = 0;
};

// [KIT] stage 4e: a scene's World (terrain.h; [KIT_SCENES] one a scene):
// the parameters applied (its row) and parsed, the finite map's lowest and
// highest ground, the section each player is in (an infinite world loads
// round them), and the sections generated (logged as worldgen's queue
// empties)
struct World
{
	// The scene's name and its reference
	ss_ name;
	main_context::SceneReference world_scene = nullptr;
	// [KIT_HM_FREE] The World's voxels when it is a heightmap: a section
	// not loaded is air (never generated round a player); an edit
	// generates its own (hm_section())
	voxelworld::Instance *hm_world = nullptr;
	// A game session's finite map: loaded round its players and the
	// spawn, as an infinite World is; a section it does not hold stays
	// the start's alone (its SessionSource's), copied in for a player
	// near it or a write (lean_section())
	voxelworld::Instance *lean_world = nullptr;
	json::Value world_applied;
	world::Params wp;
	// [KIT_MATERIAL_SETS] the material set it is made of (its
	// "materials": the app's, or an installed package's)
	world::MaterialSet materials;
	int world_min = 0, world_max = 0;
	int section_size = 32;
	sm_<size_t, std::array<int32_t, 3>> world_peers;
	// Where players appear on a voxel World: the cell their feet go in
	std::array<int, 3> world_spawn = {{0, 1, 0}};
	size_t world_generated = 0, world_logged = 0;
	// A regeneration whose sections are not all generated again yet
	bool world_regenerating = false;
	// [KIT_SCENES_GENERATED] A World with no section in the save, its
	// first sections not all generated yet (a new scene's)
	bool world_first = false;
	// The loaded sections regenerate() unloaded: the load points bring them
	// back over the next passes, so an empty worldgen queue is not the end
	// until each is in again ([KIT_REGENERATED_EARLY])
	// simplified: one the load points no longer reach keeps the notice
	// back until the next regeneration
	sv_<pv::Vector3DInt16> regen_wait;
	// [KIT_VOXEL_EDITS] what the World's generator was made of, for a
	// copy that says what a section would be (generated())
	world::Params gen_p;
	world::Ids gen_ids;
	int gen_hi = 0;
	bool gen_voxels = false;
	// The decorations on a heightmap surface (its row "decor"), by id, and
	// the voxel objects' models made, by structure
	std::map<uint64_t, Decor> decor;
	uint64_t next_decor = 1;
	// [KIT_HEIGHTMAP_REGEN_LOSS] a builder's decorations off the map (it
	// was made smaller): kept in the save, back if it grows again
	sv_<Decor> decor_off;
	// The heightmap's samples the terrain tools wrote, by cell (the map is
	// from the origin, a sample a cell): their height and layers, kept
	// over every regeneration and resize (those off the map too), saved in
	// rows "hm_edit/<cx>,<cz>" by HM_EDIT_CHUNK cells; the chunks changed
	std::map<std::pair<int, int>, std::pair<float, heightmap::Weights>>
			hm_edits;
	std::set<std::pair<int, int>> hm_edits_dirty;
	bool hm_edits_loaded = false;
	// A regeneration of everything asked (regenerate_all()): apply_world
	// generates though nothing changed
	bool hm_force = false;
	// [KIT_HM_ORIGIN] The heightmap's sample (0, 0) at the world's origin
	// (a World saved before maps had an origin: kept where it was), not at
	// the map's corner (x0(), z0()), as the voxels' finite area
	bool hm_corner = false;
	bool decor_dirty = false;
	std::set<ss_> decor_models;
	// [KIT_VOXEL_FORMAT] its sky light (apply_sky()) and the loaded
	// sections' relight under way
	bool sky = false;
	size_t sky_relight = 0;
	size_t sky_left = 0;
	int64_t sky_relight_us = 0, sky_relight_t0 = 0, sky_relight_max_us = 0;
	// [KIT_HM_FREE] its heightmap's loaded sections, logged as they change
	size_t hm_loaded = 0;
	int hm_ticks = 0;
};

// [KIT_SCENES] The World the code at hand is about, for a scope: m_w set
// to w (null: left as it is) and put back after
struct WorldScope
{
	World *&ref;
	World *was;
	WorldScope(World *&ref, World *w): ref(ref), was(ref)
	{
		if(w)
			ref = w;
	}
	~WorldScope(){ ref = was; }
};

struct Module;

// voxelworld's side: a write to a position Kit owns, queued for Kit's
// thread (it comes on voxelworld's, under its lock)
struct Owner: public voxelworld::OwnerHandler
{
	main_context::SceneReference scene;
	std::mutex *mutex;
	std::deque<Write> *queue;
	void on_write(voxelworld::Instance *world, const pv::Vector3DInt32 &p,
			const interface::VoxelInstance &v, const voxelworld::Owned &owned,
			const ss_ &by)
	{
		Write w;
		w.scene = scene;
		w.p = p;
		const interface::VoxelDefinition *def =
				world->get_voxel_reg()->get(world->get_voxel_reg()->get_format().
				id.get(v.data));
		w.voxel = def ? def->name.block_name : "?";
		w.by = by;
		std::lock_guard<std::mutex> lock(*mutex);
		if(queue->size() < MAX_QUEUE)
			queue->push_back(w);
	}
};

// A section's copy for the store (its key, the copy), or
// ([KIT_ROUND_START]) a generator's merge into a copied section: its part
// of the merge's volume, to make into the copy too
struct Copy
{
	ss_ key, data;
	up_<interface::VoxelVolume> merge;
	bool has_owned = false;
	pv::Region owned;
	bool keep_standing = false;
};

// [KIT_SESSIONS_1] The start's copies of one scene's sections the default
// round wrote, as a session's source reads them on voxelworld's thread: the
// Watch's in flight (before Kit's next tick stores them), else the store's
// rows ("start:<scene>:x,y,z"); cleared as the copies go (Play, Stop, Save
// as start)
struct StartCopies
{
	std::mutex mutex;
	std::map<ss_, ss_> data;
	storage::Store *store = nullptr;
	void put(const ss_ &key, const ss_ &d)
	{
		std::lock_guard<std::mutex> lock(mutex);
		data[key] = d;
	}
	void clear()
	{
		std::lock_guard<std::mutex> lock(mutex);
		data.clear();
		kept.clear();
	}
	// The cells of a section kept as made (live edits, marks 'k') since
	// its copy, by its key
	std::map<ss_, sv_<pv::Vector3DInt32>> kept;
	void set_kept(const ss_ &key, const sv_<pv::Vector3DInt32> &cells)
	{
		std::lock_guard<std::mutex> lock(mutex);
		if(cells.empty())
			kept.erase(key);
		else
			kept[key] = cells;
	}
	sv_<pv::Vector3DInt32> kept_of(const ss_ &key)
	{
		std::lock_guard<std::mutex> lock(mutex);
		auto it = kept.find(key);
		return it == kept.end() ? sv_<pv::Vector3DInt32>() : it->second;
	}
	bool get(const ss_ &key, ss_ &out)
	{
		if(store && store->get(key, out))
			return true;
		std::lock_guard<std::mutex> lock(mutex);
		auto it = data.find(key);
		if(it == data.end())
			return false;
		out = it->second;
		return true;
	}
};

// [KIT_SESSIONS_1] A session's scene's voxels, copy-on-write over the
// start's (voxelworld's SectionSource): a section the default round wrote,
// its copy (the round's live edits over it); else the default's instance's
// own (loaded, or its save's); else none (the session's World generates
// it, as the start's would).
// simplified: read as the session first loads it; a live edit in the
// default since the session started is in a section it loads after
// (its entities are the start's as it started). A snapshot of the start
// at the session's start is the upgrade
struct SessionSource: public voxelworld::SectionSource
{
	ss_ scene;
	voxelworld::Instance *base = nullptr;
	sp_<StartCopies> copies;
	bool section(voxelworld::Instance *world, const pv::Vector3DInt16 &sp,
			interface::VoxelVolume &out)
	{
		ss_ data;
		const ss_ key = "start:"+scene+":"+itos(sp.getX())+","+
				itos(sp.getY())+","+itos(sp.getZ());
		if(copies && copies->get(key, data)){
			up_<interface::VoxelVolume> v = interface::deserialize_volume(data);
			if(v){
				out = *v;
				const sv_<pv::Vector3DInt32> kept = copies->kept_of(key);
				interface::VoxelVolume now(out.getEnclosingRegion());
				if(!kept.empty() && base && base->read_section(sp, now))
					for(const pv::Vector3DInt32 &p : kept)
						out.setVoxelAt(p, now.getVoxelAt(p));
				return true;
			}
		}
		return base && base->read_section(sp, out);
	}
};

// [KIT_SESSIONS_1] A session's store: an overlay over Kit's, its rows in
// memory (read through to the start's), so nothing a session does reaches
// the save; the builder's own server-wide rows (prefabs, voxel types,
// textures, packages) pass through
struct OverlayStore: public storage::Store
{
	storage::Store *base = nullptr;
	// key -> (there, value)
	std::map<ss_, std::pair<bool, ss_>> own;
	static bool through(const ss_ &key)
	{
		for(const char *pre : {"prefab:", "voxel:", "texture:", "package:"})
			if(key.compare(0, strlen(pre), pre) == 0)
				return true;
		return false;
	}
	bool get(const ss_ &key, ss_ &value_out)
	{
		auto it = own.find(key);
		if(it == own.end() || through(key))
			return base->get(key, value_out);
		if(!it->second.first)
			return false;
		value_out = it->second.second;
		return true;
	}
	void set(const ss_ &key, const ss_ &value)
	{
		if(through(key))
			return base->set(key, value);
		own[key] = std::make_pair(true, value);
	}
	void remove(const ss_ &key)
	{
		if(through(key))
			return base->remove(key);
		own[key] = std::make_pair(false, ss_());
	}
	sv_<ss_> list(const ss_ &prefix)
	{
		std::set<ss_> r;
		for(const ss_ &k : base->list(prefix))
			r.insert(k);
		for(auto it = own.lower_bound(prefix); it != own.end() &&
				it->first.compare(0, prefix.size(), prefix) == 0; ++it){
			if(through(it->first))
				continue;
			if(it->second.first)
				r.insert(it->first);
			else
				r.erase(it->first);
		}
		return sv_<ss_>(r.begin(), r.end());
	}
	void batch(std::function<void()> writes)
	{
		writes();
	}
};

// [KIT] stage 4c: voxelworld's side of the copy-on-write start. A section's
// voxels before the round first writes to it, queued for Kit's thread (it
// comes on voxelworld's, under its lock) as the store's key and the copy;
// then a merge into a copied one (`copied`, the copies' keys: the round's
// before this watch, and those it made), after its copy
struct Watch: public voxelworld::SectionWatch
{
	ss_ scene;
	std::mutex *mutex;
	std::deque<Copy> *queue;
	std::set<ss_> copied;
	// [KIT_SESSIONS_1] the sessions' view of the copies
	sp_<StartCopies> start;
	ss_ key_of(const pv::Vector3DInt16 &sp)
	{
		return "start:"+scene+":"+itos(sp.getX())+","+
				itos(sp.getY())+","+itos(sp.getZ());
	}
	void before_write(voxelworld::Instance *world,
			const pv::Vector3DInt16 &sp, const interface::VoxelVolume &before)
	{
		Copy c;
		c.key = key_of(sp);
		c.data = interface::serialize_volume_compressed(before);
		if(start)
			start->put(c.key, c.data);
		std::lock_guard<std::mutex> lock(*mutex);
		copied.insert(c.key);
		queue->push_back(std::move(c));
	}
	void merged(voxelworld::Instance *world, const pv::Vector3DInt16 &sp,
			const interface::VoxelVolume &volume, const pv::Region *owned,
			bool keep_standing)
	{
		Copy c;
		c.key = key_of(sp);
		{
			std::lock_guard<std::mutex> lock(*mutex);
			if(!copied.count(c.key))
				return;
		}
		// The merge's part in the section
		pv::Region r = volume.getEnclosingRegion();
		const pv::Vector3DInt16 ss = world->get_section_size_voxels();
		const pv::Vector3DInt32 sl(sp.getX() * ss.getX(),
				sp.getY() * ss.getY(), sp.getZ() * ss.getZ());
		r.cropTo(pv::Region(sl, sl + pv::Vector3DInt32(ss.getX() - 1,
				ss.getY() - 1, ss.getZ() - 1)));
		const pv::Vector3DInt32 lc = r.getLowerCorner();
		const pv::Vector3DInt32 uc = r.getUpperCorner();
		if(lc.getX() > uc.getX() || lc.getY() > uc.getY() ||
				lc.getZ() > uc.getZ())
			return;
		c.merge.reset(new interface::VoxelVolume(r, volume.planes()));
		const size_t n = (size_t)(uc.getX() - lc.getX() + 1);
		for(int z = lc.getZ(); z <= uc.getZ(); z++)
		for(int y = lc.getY(); y <= uc.getY(); y++)
			c.merge->copy_run_from(volume, lc.getX(), y, z, lc.getX(), y, z, n);
		c.has_owned = owned != nullptr;
		if(owned)
			c.owned = *owned;
		c.keep_standing = keep_standing;
		std::lock_guard<std::mutex> lock(*mutex);
		queue->push_back(std::move(c));
	}
};

// A JSON value as a Lua literal, for the box's requests (which it reads
// with an empty environment)
static void lua_lit(const json::Value &v, ss_ &o, int depth = 0)
{
	if(depth > 32){
		o += "nil";
		return;
	}
	switch(v.get_type()){
	case json::Value::T_BOOL:
		o += v.as_boolean() ? "true" : "false";
		return;
	case json::Value::T_INT:
		o += itos(v.as_integer());
		return;
	case json::Value::T_FLOAT: {
		const double d = v.as_real();
		if(d != d){
			o += "(0/0)";
		} else if(std::isinf(d)){
			o += d > 0 ? "(1/0)" : "(-1/0)";
		} else {
			char b[40];
			snprintf(b, sizeof b, "%.17g", d);
			o += b;
		}
		return; }
	case json::Value::T_STRING: {
		o += '"';
		for(unsigned char c : v.as_string()){
			if(c == '"' || c == '\\'){
				o += '\\';
				o += (char)c;
			} else if(c < 32 || c == 127){
				char b[8];
				snprintf(b, sizeof b, "\\%03d", c);
				o += b;
			} else {
				o += (char)c;
			}
		}
		o += '"';
		return; }
	case json::Value::T_ARRAY:
		o += '{';
		for(unsigned i = 0; i < v.size(); i++){
			lua_lit(v.at(i), o, depth + 1);
			o += ',';
		}
		o += '}';
		return;
	case json::Value::T_OBJECT:
		o += '{';
		for(json::Iterator it(v); it; ++it){
			o += '[';
			lua_lit(json::Value(it.key()), o, depth + 1);
			o += "]=";
			lua_lit(*it, o, depth + 1);
			o += ',';
		}
		o += '}';
		return;
	default:
		o += "nil";
	}
}

// [KIT_SAME_STATE] A JSON value with its numbers to the last bit (%.17g, as
// the box writes them): json::Value::stringify() has six digits, and a body's
// state sent so was never the one its client predicted
static void json_exact(const json::Value &v, ss_ &o)
{
	switch(v.get_type()){
	case json::Value::T_BOOL:
		o += v.as_boolean() ? "true" : "false";
		return;
	case json::Value::T_INT:
		o += itos(v.as_integer());
		return;
	case json::Value::T_FLOAT: {
		const double d = v.as_real();
		if(d != d || std::isinf(d)){
			o += "null";
		} else {
			char b[40];
			snprintf(b, sizeof b, "%.17g", d);
			o += b;
		}
		return; }
	case json::Value::T_STRING:
		o += v.stringify();
		return;
	case json::Value::T_ARRAY:
		o += '[';
		for(unsigned i = 0; i < v.size(); i++){
			if(i)
				o += ',';
			json_exact(v.at(i), o);
		}
		o += ']';
		return;
	case json::Value::T_OBJECT: {
		o += '{';
		bool first = true;
		for(json::Iterator it(v); it; ++it){
			if(!first)
				o += ',';
			first = false;
			o += json::Value(it.key()).stringify();
			o += ':';
			json_exact(*it, o);
		}
		o += '}';
		return; }
	default:
		o += "null";
	}
}
static ss_ json_exact(const json::Value &v)
{
	ss_ o;
	json_exact(v, o);
	return o;
}

static ss_ read_file(const ss_ &path)
{
	std::ifstream f(path, std::ios::binary);
	std::ostringstream os(std::ios::binary);
	os<<f.rdbuf();
	return os.str();
}

static bool name_ok(const ss_ &s)
{
	if(s.empty() || s.size() > 64)
		return false;
	for(char c : s)
		if(!isalnum((unsigned char)c) && c != '_')
			return false;
	return true;
}

// [KIT] stage 4d, typed signals: a value's type, as a signal declares it
static const char *SIGNAL_TYPES[] = {"any", "none", "number", "bool",
	"string", "entity", "position"};

// [KIT_TEXT_PLACEHOLDER] {<word>:...} in a text a client draws is Kit's
// (Kit API 1 reserves it): these words have a meaning (input.lua's
// {key:<action>}, ui.lua's {value:time}, {value:time1}, {value:int} and {value:name});
// any other is
// drawn as written, warned (placeholder_warnings()), and a later Kit may
// give it one
static const char *TEXT_PLACEHOLDERS[] = {"key", "value"};

// The words of the {<word>:...} in s that Kit has no meaning for, each once
static sv_<ss_> unknown_placeholders(const ss_ &s)
{
	sv_<ss_> out;
	for(size_t i = s.find('{'); i != ss_::npos; i = s.find('{', i + 1)){
		size_t j = i + 1;
		while(j < s.size() && (isalnum((unsigned char)s[j]) || s[j] == '_'))
			j++;
		if(j == i + 1 || j >= s.size() || s[j] != ':')
			continue;
		const ss_ w = s.substr(i + 1, j - i - 1);
		bool known = false;
		for(const char *k : TEXT_PLACEHOLDERS)
			known = known || w == k;
		if(!known && std::find(out.begin(), out.end(), w) == out.end())
			out.push_back(w);
	}
	return out;
}

// A type's inputs or outputs as its file gives them, {"a", b = "number"}
// (an array, or an object whose number keys are names of type "any"):
// the names, each one's type; the declaration's key made the array of the
// names and "<key>_types" an object of their types. "string:player" is a
// string, its label ("<key>_labels") what the editor calls it: a link looks
// at the type alone, so that a text element still takes a player's name
static bool signals(json::Value &decl, const char *key, std::set<ss_> &names,
		sm_<ss_, ss_> &types, ss_ &why)
{
	const json::Value &v = decl.get(key);
	json::Value list = json::array(), typed = json::object(),
			labels = json::object();
	auto add = [&](const ss_ &name, const ss_ &declared) -> bool {
		const size_t colon = declared.find(':');
		const ss_ type = declared.substr(0, colon);
		if(colon != ss_::npos){
			const ss_ label = declared.substr(colon + 1);
			if(type != "string" || !name_ok(label)){
				why = ss_(key)+": "+name+": only a string has a label, of "
						"letters, digits and _ (not \""+declared.substr(0, 32)+"\")";
				return false;
			}
			labels.set(name, label);
		}
		if(!name_ok(name)){
			why = ss_(key)+": a name is letters, digits and _: \""+
					name.substr(0, 64)+"\"";
			return false;
		}
		if(std::find_if(std::begin(SIGNAL_TYPES), std::end(SIGNAL_TYPES),
				[&](const char *t){ return type == t; }) ==
				std::end(SIGNAL_TYPES)){
			why = ss_(key)+": "+name+"'s type is one of any, none, number, "
					"bool, string, entity, position (not \""+type.substr(0, 32)+"\")";
			return false;
		}
		names.insert(name);
		types[name] = type;
		list.append(name);
		typed.set(name, type);
		return true;
	};
	if(v.is_array()){
		for(unsigned i = 0; i < v.size(); i++)
			if(v.at(i).is_string() && !add(v.at(i).as_string(), "any"))
				return false;
	} else if(v.is_object()){
		for(json::Iterator it(v); it; ++it){
			const bool index = !it.key().empty() && std::all_of(
					it.key().begin(), it.key().end(), ::isdigit);
			if(index && (*it).is_string()){
				if(!add((*it).as_string(), "any"))
					return false;
			} else if(!add(it.key(), (*it).is_string() ? (*it).as_string() :
					json::jstr(*it, "type"))){
				return false;
			}
		}
	} else if(!v.is_undefined()){
		why = ss_(key)+" is a list of names";
		return false;
	}
	decl.set(key, list);
	decl.set(ss_(key)+"_types", typed);
	decl.set(ss_(key)+"_labels", labels);
	return true;
}

// Whether a value is of a signal's type
static bool signal_ok(const ss_ &type, const json::Value &v)
{
	if(type == "number")
		return v.is_number() && std::isfinite(v.as_number());
	if(type == "bool")
		return v.is_boolean();
	if(type == "string")
		return v.is_string();
	if(type == "entity")
		return v.is_number() && v.as_number() >= 0 &&
				v.as_number() == std::floor(v.as_number());
	if(type == "position"){
		if(!v.is_array() || v.size() != 3)
			return false;
		for(unsigned k = 0; k < 3; k++)
			if(!v.at(k).is_number())
				return false;
		return true;
	}
	return true; // any, none
}

// Whether an output's values go to an input: either takes any, or the
// input takes none, or they are the same
static bool signals_meet(const ss_ &out, const ss_ &in)
{
	return out == "any" || in == "any" || in == "none" || out == in;
}
// vim: set noet ts=4 sw=4:
